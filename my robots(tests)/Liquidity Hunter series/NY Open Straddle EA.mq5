//+------------------------------------------------------------------+
//| NY Open Straddle EA (Broker Time Based)                          |
//| Places a Buy Stop + Sell Stop straddle at a precise broker time, |
//| with OCO logic, expiration cleanup, and spread-based distances.  |
//+------------------------------------------------------------------+
#property copyright "Liquidity Hunter Series"
#property link      ""
#property version   "1.11"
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

input group "=== Trade Settings ==="
input double LotSize            = 0.01;        // Fixed lot size
input double RiskPercent        = 0.0;         // Risk % of balance (0 = use fixed lot)
input double SpreadMultiplier   = 3.0;         // Entry distance = spread * this
input double RR                 = 2.0;         // Reward-to-risk ratio for TP
input int    MaxAllowedSpread   = 50;          // Max spread in points (0 = no filter)
input int    Slippage           = 10;          // Max slippage in points
input int    ExpirationSeconds  = 60;          // Delete untriggered orders after N seconds

input group "=== Trailing Stop (replaces TP - lets massive moves run) ==="
input bool   Use_Trailing               = true;     // Use trailing instead of TP (0=use TP at RR)
input double Trail_Start_R              = 2.0;      // Start trailing after X * R profit (e.g. 2R or 0.5R)
input ENUM_TRAIL_MODE Trail_Mode        = TRAIL_ATR; // ATR, Points, Supertrend, or Candle
input int    Trail_ATR_Period           = 14;       // ATR period (ATR mode)
input double Trail_ATR_Mult             = 1.5;      // Trail distance = ATR * this (ATR mode)
input int    Trail_Points               = 30;       // Trail distance in points (Points mode)
input int    Supertrend_Period          = 10;       // Supertrend ATR period
input double Supertrend_Mult            = 3.0;      // Supertrend multiplier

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

// Trailing
int      g_atrHandle           = INVALID_HANDLE;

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
      Print("[NYStraddle] === New trading day: ", TimeToString(today, TIME_DATE), " ===");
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
//| ManageTrailingStops - R-based trailing (ATR, Points, Supertrend, Candle) |
//+------------------------------------------------------------------+
void ManageTrailingStops()
{
   if(!Use_Trailing || !HasOpenPosition()) return;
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
      if(profitR < Trail_Start_R) continue;

      double newSL = 0.0;

      if(Trail_Mode == TRAIL_ATR)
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
      else if(Trail_Mode == TRAIL_POINTS)
      {
         if(posType == POSITION_TYPE_BUY)
            newSL = NormalizePrice(bid - Trail_Points * _Point);
         else
            newSL = NormalizePrice(ask + Trail_Points * _Point);
      }
      else if(Trail_Mode == TRAIL_SUPERTREND)
      {
         double st = GetSupertrendLevel(1, posType == POSITION_TYPE_BUY);
         if(st <= 0.0) continue;
         newSL = NormalizePrice(st);
      }
      else if(Trail_Mode == TRAIL_CANDLE)
      {
         MqlRates r[2];
         if(CopyRates(_Symbol, PERIOD_CURRENT, 1, 2, r) < 2) continue;
         // Buy: prev candle low; Sell: prev candle high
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
   // Duplicate-execution guard: only once per second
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

   // --- Spread filter ---
   double spreadPoints = GetSpreadPoints();
   if(MaxAllowedSpread > 0 && spreadPoints > MaxAllowedSpread)
   {
      Print("[NYStraddle] Spread too high: ", DoubleToString(spreadPoints, 1),
            " > max ", MaxAllowedSpread, " -> no trade");
      return;
   }

   // --- Capture prices ---
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   Print("[NYStraddle] Entry window hit | Bid=", bid, " Ask=", ask,
         " Spread=", DoubleToString(spreadPoints, 1), " pts");

   // --- Calculate distances ---
   double entryDistPoints = spreadPoints * SpreadMultiplier;

   // Clamp to broker minimum stop distance
   double minDist = GetMinStopDistancePoints();
   if(entryDistPoints < minDist)
   {
      Print("[NYStraddle] EntryDistance ", DoubleToString(entryDistPoints, 1),
            " < broker min ", DoubleToString(minDist, 1), " -> clamped");
      entryDistPoints = minDist;
   }

   // SL = 1x entry distance, TP = RR * entry distance (or 0 if trailing)
   double slDistPoints = entryDistPoints;
   double tpDistPoints = Use_Trailing ? 0.0 : (entryDistPoints * RR);

   // Ensure SL also respects broker minimum
   if(slDistPoints < minDist)
      slDistPoints = minDist;

   // --- Buy Stop ---
   double buyPrice = NormalizePrice(ask + entryDistPoints * _Point);
   double buySL    = NormalizePrice(buyPrice - slDistPoints * _Point);
   double buyTP    = (tpDistPoints > 0) ? NormalizePrice(buyPrice + tpDistPoints * _Point) : 0.0;

   // --- Sell Stop ---
   double sellPrice = NormalizePrice(bid - entryDistPoints * _Point);
   double sellSL    = NormalizePrice(sellPrice + slDistPoints * _Point);
   double sellTP    = (tpDistPoints > 0) ? NormalizePrice(sellPrice - tpDistPoints * _Point) : 0.0;

   // --- Lot size ---
   double lots = CalculateLot(slDistPoints);
   if(lots <= 0.0)
   {
      Print("[NYStraddle] Lot calculation returned 0, aborting");
      return;
   }

   // --- Configure trade object ---
   trade.SetExpertMagicNumber(MagicNumber);
   trade.SetDeviationInPoints(Slippage);

   Print("[NYStraddle] Placing straddle | EntryDist=", DoubleToString(entryDistPoints, 1),
         " SL=", DoubleToString(slDistPoints, 1),
         (Use_Trailing ? " TP=0 (trailing)" : " TP=" + DoubleToString(tpDistPoints, 1)),
         " Lots=", DoubleToString(lots, 2));

   // --- Place Buy Stop ---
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

   // --- Place Sell Stop ---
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

   // --- Record state ---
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

   string prefix = "NYS_";
   int x = 10, y = 30, lineH = 18;

   ObjectCreate(0, prefix + "BG", OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, prefix + "BG", OBJPROP_XDISTANCE, x - 5);
   ObjectSetInteger(0, prefix + "BG", OBJPROP_YDISTANCE, y - 5);
   ObjectSetInteger(0, prefix + "BG", OBJPROP_XSIZE, 260);
   ObjectSetInteger(0, prefix + "BG", OBJPROP_YSIZE, 10 * lineH + 10);
   ObjectSetInteger(0, prefix + "BG", OBJPROP_BGCOLOR, C'25,25,35');
   ObjectSetInteger(0, prefix + "BG", OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, prefix + "BG", OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, prefix + "BG", OBJPROP_BACK, false);

   for(int i = 0; i < 9; i++)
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

   string prefix = "NYS_";
   color green = C'50,205,50';
   color red   = C'255,99,71';

   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   string timeStr = StringFormat("%02d:%02d:%02d", dt.hour, dt.min, dt.sec);

   // Time remaining to entry window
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

   string lines[9];
   lines[0] = "=== NY Open Straddle EA ===";
   lines[1] = "Server Time: " + timeStr;
   lines[2] = "Entry At: " + StringFormat("%02d:%02d:%02d", EntryHour, EntryMinute, EntrySecond)
               + "  In: " + countdownStr;
   lines[3] = "Status: " + status;
   lines[4] = "Spread: " + DoubleToString(spread, 1) + " pts " + (spreadOk ? "(OK)" : "(HIGH)");
   lines[5] = "Buy#: " + (g_buyStopTicket > 0 ? IntegerToString(g_buyStopTicket) : "---");
   lines[6] = "Sell#: " + (g_sellStopTicket > 0 ? IntegerToString(g_sellStopTicket) : "---");
   lines[7] = "Lot: " + DoubleToString(LotSize, 2) + "  RR: " + DoubleToString(RR, 1)
               + "  Mult: " + DoubleToString(SpreadMultiplier, 1);
   lines[8] = "Trail: " + (Use_Trailing ? "ON @" + DoubleToString(Trail_Start_R, 1) + "R" : "OFF (TP)");

   color colors[9];
   colors[0] = C'100,149,237';
   colors[1] = clrWhite;
   colors[2] = clrWhite;
   colors[3] = statusColor;
   colors[4] = spreadOk ? green : red;
   colors[5] = clrWhite;
   colors[6] = clrWhite;
   colors[7] = C'180,180,180';
   colors[8] = Use_Trailing ? green : C'150,150,150';

   for(int i = 0; i < 9; i++)
   {
      string name = prefix + "L" + IntegerToString(i);
      ObjectSetString(0, name, OBJPROP_TEXT, lines[i]);
      ObjectSetInteger(0, name, OBJPROP_COLOR, colors[i]);
   }
   ChartRedraw(0);
}

void DeleteDashboard()
{
   string prefix = "NYS_";
   ObjectDelete(0, prefix + "BG");
   for(int i = 0; i < 9; i++)
      ObjectDelete(0, prefix + "L" + IntegerToString(i));
}

//+------------------------------------------------------------------+
//| OnInit                                                            |
//+------------------------------------------------------------------+
int OnInit()
{
   if(Use_Trailing && (Trail_Mode == TRAIL_ATR || Trail_Mode == TRAIL_SUPERTREND))
   {
      int atrPeriod = (Trail_Mode == TRAIL_ATR) ? Trail_ATR_Period : Supertrend_Period;
      g_atrHandle = iATR(_Symbol, PERIOD_CURRENT, atrPeriod);
      if(g_atrHandle == INVALID_HANDLE)
         Print("[NYStraddle] Warning: ATR init failed for trailing");
   }

   // Auto-detect fill mode for broker compatibility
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

   CreateDashboard();

   Print("[NYStraddle] Initialized on ", _Symbol,
         " | Entry window: ", StringFormat("%02d:%02d:%02d", EntryHour, EntryMinute, EntrySecond),
         " | Lot=", LotSize, " Risk%=", RiskPercent,
         " | SpreadMult=", SpreadMultiplier, " RR=", RR,
         " | MaxSpread=", MaxAllowedSpread, " Expiry=", ExpirationSeconds, "s");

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
   // Step 1: Daily reset at midnight broker time
   DailyReset();

   // Step 2: Trailing stops (when in trade, replaces TP)
   ManageTrailingStops();

   // Step 3: Manage existing pending orders (OCO + expiration)
   ManagePendingOrders();

   // Step 4: Update dashboard
   UpdateDashboard();

   // Step 5: Check if we are in the entry window
   if(!IsEntryWindow()) return;

   // Step 6: Place the straddle (guards inside prevent duplicates)
   PlaceStraddle();
}
//+------------------------------------------------------------------+
