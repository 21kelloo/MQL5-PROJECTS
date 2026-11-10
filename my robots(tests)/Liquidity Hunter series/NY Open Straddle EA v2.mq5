//+------------------------------------------------------------------+
//| NY Open Straddle EA v2 (Broker Time Based)                       |
//| v2: Trade management upgrade - Breakeven, per-mode trailing,     |
//|     Points-to-ATR intelligent switch for large index trends      |
//| Places a Buy Stop + Sell Stop straddle at precise broker time,   |
//| with OCO logic, expiration cleanup, spread-based distances.      |
//+------------------------------------------------------------------+
#property copyright "Liquidity Hunter Series"
#property link      ""
#property version   "2.01"
#property strict
#include <Trade/Trade.mqh>

//--- Enums (before inputs)
enum ENUM_TRAIL_MODE { TRAIL_ATR = 0, TRAIL_POINTS = 1, TRAIL_SUPERTREND = 2, TRAIL_CANDLE = 3 };

CTrade trade;

//+------------------------------------------------------------------+
//| Input Parameters                                                  |
//+------------------------------------------------------------------+
input group "=== General Settings ==="
input ulong  MagicNumber       = 93001;
input string TradeComment       = "NY_Straddle";

input group "=== Entry Timing (Broker Server Time) ==="
input int    EntryHour          = 16;          // Hour to place straddle
input int    EntryMinute        = 29;          // Minute to place straddle
input int    EntrySecond        = 58;          // Second to begin (window = this second and next)

input group "=== Trading Days (Broker Server Time) ==="
input bool   Trade_Monday       = true;        // Trade on Monday
input bool   Trade_Tuesday      = true;        // Trade on Tuesday
input bool   Trade_Wednesday    = true;        // Trade on Wednesday
input bool   Trade_Thursday     = true;        // Trade on Thursday
input bool   Trade_Friday       = true;        // Trade on Friday
input bool   Trade_Saturday     = false;       // Trade on Saturday
input bool   Trade_Sunday       = false;       // Trade on Sunday

input group "=== Trade Settings ==="
input double LotSize            = 0.01;        // Fixed lot size
input double RiskPercent        = 0.0;         // Risk % of balance (0 = use fixed lot)
input double SpreadMultiplier   = 3.0;         // Entry distance = spread * this
input double RR                 = 2.0;         // Reward-to-risk ratio for TP
input int    MaxAllowedSpread   = 50;          // Max spread in points (0 = no filter)
input int    Slippage           = 10;          // Max slippage in points
input int    ExpirationSeconds  = 60;          // Delete untriggered orders after N seconds
input int    MinHoldingTimeSeconds = 60;       // Min seconds before breakeven/trailing can modify SL (0=no delay)

input group "=== Breakeven Protection (independent of trailing) ==="
input bool   Use_Breakeven             = true;     // Protect capital at breakeven - does NOT activate trailing
input double Breakeven_R               = 1.0;      // Move SL to breakeven when profit >= this R
input int    Breakeven_Buffer_Points   = 50;       // BUY: entry+buffer, SELL: entry-buffer

input group "=== Trailing Stop (replaces TP - lets massive moves run) ==="
input bool   Use_Trailing               = true;     // Use trailing instead of TP (0=use TP at RR)
input double Trail_Start_R              = 2.0;      // Start Points/Candle trailing after this R
input ENUM_TRAIL_MODE Trail_Mode        = TRAIL_POINTS; // ATR, Points, Supertrend, or Candle
input int    Trail_Points               = 900;      // Trail distance pts (Points mode, 800-1000 for indices)
input int    Trail_ATR_Period           = 7;        // ATR period (ATR mode, faster for indices)
input double Trail_ATR_Mult             = 0.8;      // Trail distance = ATR * this (ATR mode)
input double ATR_Trail_Start_R          = 0.8;      // Start ATR trailing after this R
input int    Supertrend_Period          = 7;        // Supertrend ATR period
input double Supertrend_Mult            = 1.8;      // Supertrend multiplier
input double Supertrend_Trail_Start_R   = 1.0;      // Start Supertrend trailing after this R

input group "=== Intelligent Switch (Points -> ATR, only when Trail_Mode=Points) ==="
input bool   Use_PointsToATR_Switch     = false;    // Switch to ATR when conditions met for large trends
input double Switch_Min_Profit_R        = 4.0;      // Condition A: switch if profit >= this R
input double Switch_ATR_Expansion_Min_R = 3.0;      // Condition B: min profit R when ATR expansion
input int    ATR_Expansion_Baseline_Bars= 20;       // Bars for baseline ATR average
input double ATR_Expansion_Threshold    = 1.2;      // Current ATR > threshold * baseline = expansion

input group "=== Dashboard ==="
input bool   ShowDashboard      = true;        // Show info panel on chart

//+------------------------------------------------------------------+
//| Global State                                                      |
//+------------------------------------------------------------------+
ulong    g_buyStopTicket       = 0;
ulong    g_sellStopTicket      = 0;
bool     g_ordersPlacedToday   = false;
datetime g_lastTradeDate       = 0;
datetime g_pendingPlacedTime   = 0;
datetime g_lastProcessedSecond = 0;

// Trailing and switch state
int      g_atrHandle           = INVALID_HANDLE;
ulong    g_switchedToATRTicket = 0;             // When Points->ATR switch: ticket that has switched

//+------------------------------------------------------------------+
//| NormalizePrice - rounds to tick size for broker compatibility      |
//+------------------------------------------------------------------+
double NormalizePrice(double price)
{
   double tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   if(tickSize <= 0.0)
      return NormalizeDouble(price, digits);
   return NormalizeDouble(MathRound(price / tickSize) * tickSize, digits);
}

//+------------------------------------------------------------------+
//| NormalizeVolume - clamp and step-align lot size                    |
//+------------------------------------------------------------------+
double NormalizeVolume(double vol)
{
   double minv = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxv = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(step <= 0.0) step = 0.01;
   vol = MathFloor(vol / step) * step;
   if(vol < minv) vol = minv;
   if(vol > maxv) vol = maxv;
   return NormalizeDouble(vol, 8);
}

//+------------------------------------------------------------------+
//| CalculateLot - risk-based or fixed                                |
//+------------------------------------------------------------------+
double CalculateLot(double slDistancePoints)
{
   if(RiskPercent <= 0.0 || slDistancePoints <= 0.0)
      return NormalizeVolume(LotSize);

   double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double tickSize  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tickSize <= 0.0 || tickValue <= 0.0)
      return NormalizeVolume(LotSize);

   double valuePerPoint = tickValue / tickSize * _Point;
   if(valuePerPoint <= 0.0)
      return NormalizeVolume(LotSize);

   double balance   = AccountInfoDouble(ACCOUNT_BALANCE);
   double riskMoney = balance * (RiskPercent / 100.0);
   double lots      = riskMoney / (slDistancePoints * valuePerPoint);

   return NormalizeVolume(lots);
}

//+------------------------------------------------------------------+
//| GetSpreadPoints                                                   |
//+------------------------------------------------------------------+
double GetSpreadPoints()
{
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   if(_Point <= 0.0) return 0.0;
   return (ask - bid) / _Point;
}

//+------------------------------------------------------------------+
//| GetMinStopDistancePoints - broker minimum for stops/pendings      |
//+------------------------------------------------------------------+
double GetMinStopDistancePoints()
{
   long stopsLevel  = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   long freezeLevel = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL);
   return (double)MathMax(stopsLevel, freezeLevel);
}

//+------------------------------------------------------------------+
//| PendingOrderExists - true if ticket is still a live pending order |
//+------------------------------------------------------------------+
bool PendingOrderExists(ulong ticket)
{
   if(ticket == 0) return false;
   return OrderSelect(ticket);
}

//+------------------------------------------------------------------+
//| CancelPending - delete a pending order and zero the ticket        |
//+------------------------------------------------------------------+
void CancelPending(ulong &ticket)
{
   if(ticket == 0) return;
   if(OrderSelect(ticket))
   {
      if(trade.OrderDelete(ticket))
         Print("[NYStraddle] Deleted pending order #", ticket);
      else
         Print("[NYStraddle] Failed to delete order #", ticket,
               " err=", trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());
   }
   ticket = 0;
}

//+------------------------------------------------------------------+
//| HasOpenPosition - check if EA already has a live position         |
//+------------------------------------------------------------------+
bool HasOpenPosition()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(!PositionSelectByTicket(ticket)) continue;
      if(PositionGetInteger(POSITION_MAGIC) != (long)MagicNumber) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| CountPendingOrders - count live pendings for this EA/symbol       |
//+------------------------------------------------------------------+
int CountPendingOrders()
{
   int count = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0) continue;
      if(!OrderSelect(ticket)) continue;
      if(OrderGetInteger(ORDER_MAGIC) != (long)MagicNumber) continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol) continue;
      count++;
   }
   return count;
}

//+------------------------------------------------------------------+
//| DailyReset - detect new trading day and reset state               |
//+------------------------------------------------------------------+
void DailyReset()
{
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   datetime today = StringToTime(IntegerToString(dt.year) + "." +
                                 IntegerToString(dt.mon)  + "." +
                                 IntegerToString(dt.day));

   if(today != g_lastTradeDate)
   {
      g_lastTradeDate       = today;
      g_ordersPlacedToday   = false;
      g_buyStopTicket       = 0;
      g_sellStopTicket      = 0;
      g_pendingPlacedTime   = 0;
      g_lastProcessedSecond = 0;
      g_switchedToATRTicket = 0;
      Print("[NYStraddle] === New trading day: ", TimeToString(today, TIME_DATE), " ===");
   }
}

//+------------------------------------------------------------------+
//| EnforceNoOrphanPendingOrders - When we have a position (one side  |
//| triggered), delete ALL pending orders for this EA/symbol.         |
//| Catches: EA restart, OrderDelete failures, lost ticket refs.      |
//+------------------------------------------------------------------+
void EnforceNoOrphanPendingOrders()
{
   if(!HasOpenPosition()) return;

   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0) continue;
      if(!OrderSelect(ticket)) continue;
      if(OrderGetInteger(ORDER_MAGIC) != (long)MagicNumber) continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol) continue;

      if(trade.OrderDelete(ticket))
         Print("[NYStraddle] Enforce: deleted orphan pending #", ticket);
      else
         Print("[NYStraddle] Enforce: failed to delete #", ticket,
               " err=", trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());

      if(ticket == g_buyStopTicket)  g_buyStopTicket = 0;
      if(ticket == g_sellStopTicket) g_sellStopTicket = 0;
   }
}

//+------------------------------------------------------------------+
//| ManagePendingOrders - OCO logic + expiration cleanup              |
//+------------------------------------------------------------------+
void ManagePendingOrders()
{
   if(g_buyStopTicket == 0 && g_sellStopTicket == 0)
      return;

   bool buyExists  = PendingOrderExists(g_buyStopTicket);
   bool sellExists = PendingOrderExists(g_sellStopTicket);

   // --- OCO: one side triggered, delete the other ---
   if(!buyExists && sellExists)
   {
      Print("[NYStraddle] Buy Stop #", g_buyStopTicket, " triggered -> deleting Sell Stop #", g_sellStopTicket);
      g_buyStopTicket = 0;
      CancelPending(g_sellStopTicket);
      return;
   }
   if(!sellExists && buyExists)
   {
      Print("[NYStraddle] Sell Stop #", g_sellStopTicket, " triggered -> deleting Buy Stop #", g_buyStopTicket);
      g_sellStopTicket = 0;
      CancelPending(g_buyStopTicket);
      return;
   }

   // Both gone (both filled or externally deleted)
   if(!buyExists && !sellExists)
   {
      g_buyStopTicket  = 0;
      g_sellStopTicket = 0;
      return;
   }

   // --- Expiration: both still pending past timeout ---
   if(g_pendingPlacedTime > 0 && ExpirationSeconds > 0)
   {
      if((TimeCurrent() - g_pendingPlacedTime) > ExpirationSeconds)
      {
         Print("[NYStraddle] Expiration (", ExpirationSeconds, "s) reached -> deleting both pending orders");
         CancelPending(g_buyStopTicket);
         CancelPending(g_sellStopTicket);
      }
   }
}

//+------------------------------------------------------------------+
//| BREAKEVEN MODULE - Independent of trailing; only protects capital |
//| When profit >= Breakeven_R, moves SL to Entry +/- Buffer.         |
//| Does NOT activate trailing. Works with or without trailing.       |
//+------------------------------------------------------------------+
void ApplyBreakeven()
{
   if(!Use_Breakeven || !HasOpenPosition()) return;
   if(_Point <= 0.0) return;

   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   long stopsLevel = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   double minDist = (double)MathMax(stopsLevel, 1) * _Point;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(!PositionSelectByTicket(ticket)) continue;
      if(PositionGetInteger(POSITION_MAGIC) != (long)MagicNumber) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;

      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl        = PositionGetDouble(POSITION_SL);
      double tp        = PositionGetDouble(POSITION_TP);
      long   posType   = PositionGetInteger(POSITION_TYPE);
      datetime openTime = (datetime)PositionGetInteger(POSITION_TIME);

      if(MinHoldingTimeSeconds > 0 && (TimeCurrent() - openTime) < MinHoldingTimeSeconds) continue;

      // R = initial risk in points (entry to original SL)
      double slDistPoints = 0.0;
      if(posType == POSITION_TYPE_BUY && sl > 0.0)
         slDistPoints = (openPrice - sl) / _Point;
      else if(posType == POSITION_TYPE_SELL && sl > 0.0)
         slDistPoints = (sl - openPrice) / _Point;
      if(slDistPoints <= 0.0) continue;

      double profitPoints = 0.0;
      if(posType == POSITION_TYPE_BUY) profitPoints = (bid - openPrice) / _Point;
      else profitPoints = (openPrice - ask) / _Point;

      double profitR = profitPoints / slDistPoints;
      if(profitR < Breakeven_R) continue;

      // Target SL: BUY = entry + buffer, SELL = entry - buffer
      double newSL = 0.0;
      if(posType == POSITION_TYPE_BUY)
         newSL = NormalizePrice(openPrice + Breakeven_Buffer_Points * _Point);
      else
         newSL = NormalizePrice(openPrice - Breakeven_Buffer_Points * _Point);

      // Only modify if better: BUY needs higher SL, SELL needs lower SL
      bool valid = false;
      if(posType == POSITION_TYPE_BUY)
         valid = (newSL > sl || sl <= 0) && newSL < bid - minDist;
      else
         valid = (sl <= 0 || newSL < sl) && newSL > ask + minDist;
      if(!valid) continue;

      if(trade.PositionModify(ticket, newSL, tp))
         Print("[NYStraddle] Breakeven #", ticket, " newSL=", newSL);
   }
}

//+------------------------------------------------------------------+
//| IsATRExpansionDetected - Current ATR > baseline * threshold       |
//+------------------------------------------------------------------+
bool IsATRExpansionDetected()
{
   if(g_atrHandle == INVALID_HANDLE) return false;
   int n = MathMin(ATR_Expansion_Baseline_Bars, 100);
   double buf[];
   if(CopyBuffer(g_atrHandle, 0, 1, n, buf) < n) return false;

   double sum = 0.0;
   for(int j = 0; j < n; j++) sum += buf[j];
   double baseline = sum / (double)n;
   if(baseline <= 0.0) return false;

   double currentATR = buf[0];  // bar 1 = most recent closed
   return (currentATR > baseline * ATR_Expansion_Threshold);
}

//+------------------------------------------------------------------+
//| GetSupertrendLevel - returns Supertrend level for bar (buy: lower band, sell: upper band)|
//+------------------------------------------------------------------+
double GetSupertrendLevel(int bar, bool isBuy)
{
   if(g_atrHandle == INVALID_HANDLE) return 0.0;
   double atrBuf[1];
   if(CopyBuffer(g_atrHandle, 0, bar, 1, atrBuf) != 1) return 0.0;
   double atr = atrBuf[0];
   if(atr <= 0.0) return 0.0;

   MqlRates r[2];
   if(CopyRates(_Symbol, PERIOD_CURRENT, bar, 2, r) < 2) return 0.0;
   double hl2 = (r[0].high + r[0].low) / 2.0;
   double upper = hl2 + Supertrend_Mult * atr;
   double lower = hl2 - Supertrend_Mult * atr;
   return isBuy ? lower : upper;
}

//+------------------------------------------------------------------+
//| ManageTrailingStops - R-based trailing with per-mode activation   |
//| Per-mode start R: Points/Candle=Trail_Start_R, ATR=ATR_Trail_Start_R, Supertrend=Supertrend_Trail_Start_R |
//| Intelligent switch: when Trail_Mode==Points and Use_PointsToATR_Switch, |
//| switch to ATR once Condition A (profit>=4R) or B (ATR expansion + profit>=3R) |
//+------------------------------------------------------------------+
void ManageTrailingStops()
{
   if(!Use_Trailing) return;
   if(!HasOpenPosition())
   {
      g_switchedToATRTicket = 0;  // Clear switch state when no positions
      return;
   }
   if(_Point <= 0.0) return;

   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   long stopsLevel = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   double minDist = (double)MathMax(stopsLevel, 1) * _Point;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(!PositionSelectByTicket(ticket)) continue;
      if(PositionGetInteger(POSITION_MAGIC) != (long)MagicNumber) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;

      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl        = PositionGetDouble(POSITION_SL);
      double tp        = PositionGetDouble(POSITION_TP);
      long   posType   = PositionGetInteger(POSITION_TYPE);
      datetime openTime = (datetime)PositionGetInteger(POSITION_TIME);

      if(MinHoldingTimeSeconds > 0 && (TimeCurrent() - openTime) < MinHoldingTimeSeconds) continue;

      // R = distance from entry to SL (in points)
      double slDistPoints = 0.0;
      if(posType == POSITION_TYPE_BUY && sl > 0.0)
         slDistPoints = (openPrice - sl) / _Point;
      else if(posType == POSITION_TYPE_SELL && sl > 0.0)
         slDistPoints = (sl - openPrice) / _Point;
      if(slDistPoints <= 0.0) slDistPoints = 50.0;

      double profitPoints = 0.0;
      if(posType == POSITION_TYPE_BUY) profitPoints = (bid - openPrice) / _Point;
      else profitPoints = (openPrice - ask) / _Point;

      double profitR = profitPoints / slDistPoints;

      // --- Effective trail mode: Points or switched ATR ---
      ENUM_TRAIL_MODE effectiveMode = Trail_Mode;
      if(Trail_Mode == TRAIL_POINTS && Use_PointsToATR_Switch && ticket == g_switchedToATRTicket)
         effectiveMode = TRAIL_ATR;

      // --- Per-mode activation R ---
      double requiredR = Trail_Start_R;
      if(effectiveMode == TRAIL_ATR)
         requiredR = ATR_Trail_Start_R;
      else if(effectiveMode == TRAIL_SUPERTREND)
         requiredR = Supertrend_Trail_Start_R;
      else
         requiredR = Trail_Start_R;

      if(profitR < requiredR) continue;

      // --- Intelligent switch: Points -> ATR (only when Trail_Mode == Points) ---
      if(Trail_Mode == TRAIL_POINTS && Use_PointsToATR_Switch && g_switchedToATRTicket != ticket)
      {
         bool shouldSwitch = false;
         if(profitR >= Switch_Min_Profit_R)
            shouldSwitch = true;   // Condition A
         else if(IsATRExpansionDetected() && profitR >= Switch_ATR_Expansion_Min_R)
            shouldSwitch = true;   // Condition B

         if(shouldSwitch)
         {
            g_switchedToATRTicket = ticket;
            effectiveMode = TRAIL_ATR;
            requiredR = ATR_Trail_Start_R;
            if(profitR < requiredR) continue;
            Print("[NYStraddle] Switched #", ticket, " to ATR trailing at ", DoubleToString(profitR, 2), "R");
         }
      }

      double newSL = 0.0;

      if(effectiveMode == TRAIL_ATR)
      {
         if(g_atrHandle == INVALID_HANDLE) continue;
         double atrBuf[1];
         if(CopyBuffer(g_atrHandle, 0, 0, 1, atrBuf) != 1) continue;
         double trailDist = atrBuf[0] * Trail_ATR_Mult;
         if(posType == POSITION_TYPE_BUY)
            newSL = NormalizePrice(bid - trailDist);
         else
            newSL = NormalizePrice(ask + trailDist);
      }
      else if(effectiveMode == TRAIL_POINTS)
      {
         if(posType == POSITION_TYPE_BUY)
            newSL = NormalizePrice(bid - Trail_Points * _Point);
         else
            newSL = NormalizePrice(ask + Trail_Points * _Point);
      }
      else if(effectiveMode == TRAIL_SUPERTREND)
      {
         double st = GetSupertrendLevel(1, posType == POSITION_TYPE_BUY);
         if(st <= 0.0) continue;
         newSL = NormalizePrice(st);
      }
      else if(effectiveMode == TRAIL_CANDLE)
      {
         MqlRates r[2];
         if(CopyRates(_Symbol, PERIOD_CURRENT, 1, 2, r) < 2) continue;
         if(posType == POSITION_TYPE_BUY)
            newSL = NormalizePrice(r[0].low);
         else
            newSL = NormalizePrice(r[0].high);
      }

      if(newSL <= 0.0) continue;

      bool valid = false;
      if(posType == POSITION_TYPE_BUY)
         valid = (newSL > sl || sl <= 0) && newSL < bid - minDist;
      else
         valid = (sl <= 0 || newSL < sl) && newSL > ask + minDist;
      if(!valid) continue;

      if(trade.PositionModify(ticket, newSL, tp))
         Print("[NYStraddle] Trail #", ticket, " newSL=", newSL, " R=", DoubleToString(profitR, 2));
   }
}

//+------------------------------------------------------------------+
//| IsEntryWindow - true if broker time is in the placement window    |
//+------------------------------------------------------------------+
bool IsEntryWindow()
{
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);

   // Trading days: 0=Sun, 1=Mon, 2=Tue, 3=Wed, 4=Thu, 5=Fri, 6=Sat
   bool dayOk = false;
   if(dt.day_of_week == 0) dayOk = Trade_Sunday;
   else if(dt.day_of_week == 1) dayOk = Trade_Monday;
   else if(dt.day_of_week == 2) dayOk = Trade_Tuesday;
   else if(dt.day_of_week == 3) dayOk = Trade_Wednesday;
   else if(dt.day_of_week == 4) dayOk = Trade_Thursday;
   else if(dt.day_of_week == 5) dayOk = Trade_Friday;
   else if(dt.day_of_week == 6) dayOk = Trade_Saturday;
   if(!dayOk) return false;

   if(dt.hour != EntryHour)   return false;
   if(dt.min  != EntryMinute) return false;
   if(dt.sec < EntrySecond || dt.sec > EntrySecond + 1) return false;

   return true;
}

//+------------------------------------------------------------------+
//| PlaceStraddle - core entry: place Buy Stop + Sell Stop            |
//+------------------------------------------------------------------+
void PlaceStraddle()
{
   datetime now = TimeCurrent();
   if(now == g_lastProcessedSecond) return;
   g_lastProcessedSecond = now;

   if(g_ordersPlacedToday)
   {
      Print("[NYStraddle] Straddle already placed today, skipping");
      return;
   }

   if(HasOpenPosition())
   {
      Print("[NYStraddle] Position already open, skipping straddle");
      return;
   }

   double spreadPoints = GetSpreadPoints();
   if(MaxAllowedSpread > 0 && spreadPoints > MaxAllowedSpread)
   {
      Print("[NYStraddle] Spread too high: ", DoubleToString(spreadPoints, 1),
            " > max ", MaxAllowedSpread, " -> no trade");
      return;
   }

   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   Print("[NYStraddle] Entry window hit | Bid=", bid, " Ask=", ask,
         " Spread=", DoubleToString(spreadPoints, 1), " pts");

   double entryDistPoints = spreadPoints * SpreadMultiplier;
   double minDist = GetMinStopDistancePoints();
   if(entryDistPoints < minDist)
   {
      Print("[NYStraddle] EntryDistance ", DoubleToString(entryDistPoints, 1),
            " < broker min ", DoubleToString(minDist, 1), " -> clamped");
      entryDistPoints = minDist;
   }

   double slDistPoints = entryDistPoints;
   double tpDistPoints = Use_Trailing ? 0.0 : (entryDistPoints * RR);
   if(slDistPoints < minDist) slDistPoints = minDist;

   double buyPrice = NormalizePrice(ask + entryDistPoints * _Point);
   double buySL    = NormalizePrice(buyPrice - slDistPoints * _Point);
   double buyTP    = (tpDistPoints > 0) ? NormalizePrice(buyPrice + tpDistPoints * _Point) : 0.0;

   double sellPrice = NormalizePrice(bid - entryDistPoints * _Point);
   double sellSL    = NormalizePrice(sellPrice + slDistPoints * _Point);
   double sellTP    = (tpDistPoints > 0) ? NormalizePrice(sellPrice - tpDistPoints * _Point) : 0.0;

   double lots = CalculateLot(slDistPoints);
   if(lots <= 0.0)
   {
      Print("[NYStraddle] Lot calculation returned 0, aborting");
      return;
   }

   trade.SetExpertMagicNumber(MagicNumber);
   trade.SetDeviationInPoints(Slippage);

   Print("[NYStraddle] Placing straddle | EntryDist=", DoubleToString(entryDistPoints, 1),
         " SL=", DoubleToString(slDistPoints, 1),
         (Use_Trailing ? " TP=0 (trailing)" : " TP=" + DoubleToString(tpDistPoints, 1)),
         " Lots=", DoubleToString(lots, 2));

   bool buyOk = trade.BuyStop(lots, buyPrice, _Symbol, buySL, buyTP,
                              ORDER_TIME_GTC, 0, TradeComment);
   if(buyOk)
   {
      g_buyStopTicket = trade.ResultOrder();
      Print("[NYStraddle] Buy Stop placed #", g_buyStopTicket,
            " price=", buyPrice, " sl=", buySL, " tp=", buyTP);
   }
   else
   {
      Print("[NYStraddle] Buy Stop FAILED: ", trade.ResultRetcode(),
            " ", trade.ResultRetcodeDescription(),
            " | price=", buyPrice, " sl=", buySL, " tp=", buyTP,
            " | stops_level=", SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL));
   }

   bool sellOk = trade.SellStop(lots, sellPrice, _Symbol, sellSL, sellTP,
                                ORDER_TIME_GTC, 0, TradeComment);
   if(sellOk)
   {
      g_sellStopTicket = trade.ResultOrder();
      Print("[NYStraddle] Sell Stop placed #", g_sellStopTicket,
            " price=", sellPrice, " sl=", sellSL, " tp=", sellTP);
   }
   else
   {
      Print("[NYStraddle] Sell Stop FAILED: ", trade.ResultRetcode(),
            " ", trade.ResultRetcodeDescription(),
            " | price=", sellPrice, " sl=", sellSL, " tp=", sellTP,
            " | stops_level=", SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL));
   }

   if(buyOk || sellOk)
   {
      g_ordersPlacedToday = true;
      g_pendingPlacedTime = TimeCurrent();
      Print("[NYStraddle] Straddle active, expiration in ", ExpirationSeconds, " seconds");
   }
}

//+------------------------------------------------------------------+
//| Dashboard - on-chart info panel                                   |
//+------------------------------------------------------------------+
void CreateDashboard()
{
   if(!ShowDashboard) return;

   string prefix = "NYS2_";
   int x = 10, y = 30, lineH = 18;

   ObjectCreate(0, prefix + "BG", OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, prefix + "BG", OBJPROP_XDISTANCE, x - 5);
   ObjectSetInteger(0, prefix + "BG", OBJPROP_YDISTANCE, y - 5);
   ObjectSetInteger(0, prefix + "BG", OBJPROP_XSIZE, 280);
   ObjectSetInteger(0, prefix + "BG", OBJPROP_YSIZE, 11 * lineH + 10);
   ObjectSetInteger(0, prefix + "BG", OBJPROP_BGCOLOR, C'25,25,35');
   ObjectSetInteger(0, prefix + "BG", OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, prefix + "BG", OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, prefix + "BG", OBJPROP_BACK, false);

   for(int i = 0; i < 10; i++)
   {
      string name = prefix + "L" + IntegerToString(i);
      ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
      ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y + i * lineH);
      ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, name, OBJPROP_COLOR, (i == 0) ? C'100,149,237' : clrWhite);
      ObjectSetInteger(0, name, OBJPROP_FONTSIZE, (i == 0) ? 10 : 8);
      ObjectSetString(0, name, OBJPROP_FONT, "Consolas");
      ObjectSetString(0, name, OBJPROP_TEXT, "-");
   }
}

void UpdateDashboard()
{
   if(!ShowDashboard) return;

   string prefix = "NYS2_";
   color green = C'50,205,50';
   color red   = C'255,99,71';

   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   string timeStr = StringFormat("%02d:%02d:%02d", dt.hour, dt.min, dt.sec);

   int currentSec   = dt.hour * 3600 + dt.min * 60 + dt.sec;
   int entrySec     = EntryHour * 3600 + EntryMinute * 60 + EntrySecond;
   int secsToEntry  = entrySec - currentSec;
   string countdownStr;
   if(g_ordersPlacedToday)
      countdownStr = "DONE";
   else if(secsToEntry <= 0)
      countdownStr = "PASSED";
   else
      countdownStr = IntegerToString(secsToEntry) + "s";

   string status;
   color statusColor;
   if(HasOpenPosition())
   {
      status = "IN TRADE";
      statusColor = green;
   }
   else if(g_buyStopTicket != 0 || g_sellStopTicket != 0)
   {
      status = "PENDING";
      statusColor = C'255,215,0';
   }
   else if(g_ordersPlacedToday)
   {
      status = "DONE TODAY";
      statusColor = C'150,150,150';
   }
   else
   {
      status = "WAITING";
      statusColor = clrWhite;
   }

   double spread = GetSpreadPoints();
   bool spreadOk = (MaxAllowedSpread <= 0 || spread <= MaxAllowedSpread);

   string trailInfo = Use_Trailing ? "ON" : "OFF (TP)";
   if(Use_Trailing)
   {
      trailInfo += " ";
      if(Trail_Mode == TRAIL_ATR) trailInfo += "ATR";
      else if(Trail_Mode == TRAIL_POINTS)
      {
         trailInfo += g_switchedToATRTicket != 0 ? "Points->ATR" : "Points";
         if(Use_PointsToATR_Switch) trailInfo += " [Switch]";
      }
      else if(Trail_Mode == TRAIL_SUPERTREND) trailInfo += "ST";
      else trailInfo += "Candle";
   }

   string lines[10];
   lines[0] = "=== NY Open Straddle EA v2 ===";
   lines[1] = "Server Time: " + timeStr;
   lines[2] = "Entry At: " + StringFormat("%02d:%02d:%02d", EntryHour, EntryMinute, EntrySecond)
               + "  In: " + countdownStr;
   lines[3] = "Status: " + status;
   lines[4] = "Spread: " + DoubleToString(spread, 1) + " pts " + (spreadOk ? "(OK)" : "(HIGH)");
   lines[5] = "Buy#: " + (g_buyStopTicket > 0 ? IntegerToString(g_buyStopTicket) : "---");
   lines[6] = "Sell#: " + (g_sellStopTicket > 0 ? IntegerToString(g_sellStopTicket) : "---");
   lines[7] = "Lot: " + DoubleToString(LotSize, 2) + "  RR: " + DoubleToString(RR, 1)
               + "  Mult: " + DoubleToString(SpreadMultiplier, 1);
   lines[8] = "BE: " + (Use_Breakeven ? "ON" : "OFF") + "  Trail: " + trailInfo;
   string daysStr = "";
   if(Trade_Monday) daysStr += "Mon ";
   if(Trade_Tuesday) daysStr += "Tue ";
   if(Trade_Wednesday) daysStr += "Wed ";
   if(Trade_Thursday) daysStr += "Thu ";
   if(Trade_Friday) daysStr += "Fri ";
   if(Trade_Saturday) daysStr += "Sat ";
   if(Trade_Sunday) daysStr += "Sun ";
   if(StringLen(daysStr) == 0) daysStr = "None ";
   StringTrimRight(daysStr);
   lines[9] = "Hold: " + IntegerToString(MinHoldingTimeSeconds) + "s  Days: " + daysStr;

   color colors[10];
   colors[0] = C'100,149,237';
   colors[1] = clrWhite;
   colors[2] = clrWhite;
   colors[3] = statusColor;
   colors[4] = spreadOk ? green : red;
   colors[5] = clrWhite;
   colors[6] = clrWhite;
   colors[7] = C'180,180,180';
   colors[8] = Use_Trailing ? green : C'150,150,150';
   colors[9] = C'180,180,180';

   for(int i = 0; i < 10; i++)
   {
      string name = prefix + "L" + IntegerToString(i);
      ObjectSetString(0, name, OBJPROP_TEXT, lines[i]);
      ObjectSetInteger(0, name, OBJPROP_COLOR, colors[i]);
   }
   ChartRedraw(0);
}

void DeleteDashboard()
{
   string prefix = "NYS2_";
   ObjectDelete(0, prefix + "BG");
   for(int i = 0; i < 10; i++)
      ObjectDelete(0, prefix + "L" + IntegerToString(i));
}

//+------------------------------------------------------------------+
//| OnInit                                                            |
//+------------------------------------------------------------------+
int OnInit()
{
   bool needATR = Use_Trailing && (Trail_Mode == TRAIL_ATR || Trail_Mode == TRAIL_SUPERTREND ||
                                   (Trail_Mode == TRAIL_POINTS && Use_PointsToATR_Switch));

   if(needATR)
   {
      int atrPeriod = (Trail_Mode == TRAIL_ATR || (Trail_Mode == TRAIL_POINTS && Use_PointsToATR_Switch))
                      ? Trail_ATR_Period : Supertrend_Period;
      g_atrHandle = iATR(_Symbol, PERIOD_CURRENT, atrPeriod);
      if(g_atrHandle == INVALID_HANDLE)
         Print("[NYStraddle] Warning: ATR init failed for trailing");
   }

   long fillMode = SymbolInfoInteger(_Symbol, SYMBOL_FILLING_MODE);
   if((fillMode & SYMBOL_FILLING_IOC) != 0)
      trade.SetTypeFilling(ORDER_FILLING_IOC);
   else if((fillMode & SYMBOL_FILLING_FOK) != 0)
      trade.SetTypeFilling(ORDER_FILLING_FOK);
   else
      trade.SetTypeFilling(ORDER_FILLING_RETURN);

   trade.SetExpertMagicNumber(MagicNumber);
   trade.SetDeviationInPoints(Slippage);

   g_buyStopTicket       = 0;
   g_sellStopTicket      = 0;
   g_ordersPlacedToday   = false;
   g_lastTradeDate       = 0;
   g_pendingPlacedTime   = 0;
   g_lastProcessedSecond = 0;
   g_switchedToATRTicket = 0;

   CreateDashboard();

   string daysInit = "";
   if(Trade_Monday) daysInit += (StringLen(daysInit)>0 ? "," : "") + "Mon";
   if(Trade_Tuesday) daysInit += (StringLen(daysInit)>0 ? "," : "") + "Tue";
   if(Trade_Wednesday) daysInit += (StringLen(daysInit)>0 ? "," : "") + "Wed";
   if(Trade_Thursday) daysInit += (StringLen(daysInit)>0 ? "," : "") + "Thu";
   if(Trade_Friday) daysInit += (StringLen(daysInit)>0 ? "," : "") + "Fri";
   if(Trade_Saturday) daysInit += (StringLen(daysInit)>0 ? "," : "") + "Sat";
   if(Trade_Sunday) daysInit += (StringLen(daysInit)>0 ? "," : "") + "Sun";
   if(StringLen(daysInit) == 0) daysInit = "None";
   Print("[NYStraddle v2] Initialized on ", _Symbol,
         " | Entry: ", StringFormat("%02d:%02d:%02d", EntryHour, EntryMinute, EntrySecond),
         " | Days: ", daysInit, " | Hold: ", MinHoldingTimeSeconds, "s",
         " | BE=", Use_Breakeven ? "ON" : "OFF",
         " | Trail=", Use_Trailing ? "ON" : "OFF",
         " | Switch=", (Trail_Mode == TRAIL_POINTS && Use_PointsToATR_Switch) ? "ON" : "OFF");

   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| OnDeinit                                                          |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   DeleteDashboard();
   if(g_atrHandle != INVALID_HANDLE)
   {
      IndicatorRelease(g_atrHandle);
      g_atrHandle = INVALID_HANDLE;
   }
   Print("[NYStraddle] Deinitialized, reason=", reason);
}

//+------------------------------------------------------------------+
//| OnTick - main execution loop                                      |
//+------------------------------------------------------------------+
void OnTick()
{
   DailyReset();

   EnforceNoOrphanPendingOrders();

   ApplyBreakeven();

   ManageTrailingStops();

   ManagePendingOrders();

   UpdateDashboard();

   if(!IsEntryWindow()) return;

   PlaceStraddle();
}
//+------------------------------------------------------------------+
