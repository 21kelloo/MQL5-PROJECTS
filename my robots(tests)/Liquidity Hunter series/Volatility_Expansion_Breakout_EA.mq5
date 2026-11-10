//+------------------------------------------------------------------+
//| Volatility_Expansion_Breakout_EA.mq5                             |
//| Prop-firm style: consolidation -> volatility expansion -> breakout |
//| Modular, configurable, supports multiple risk/SL/trailing systems |
//+------------------------------------------------------------------+
#property copyright "Liquidity Hunter Series"
#property link      ""
#property version   "1.00"
#property strict
#include <Trade/Trade.mqh>

//--- Enums
enum ENUM_RISK_MODEL
{
   RISK_FIXED_LOT,
   RISK_FIXED_AMOUNT,
   RISK_PERCENT
};

enum ENUM_STOP_LOSS_TYPE
{
   SL_ATR,
   SL_FIXED_POINTS,
   SL_SWING
};

enum ENUM_TRAILING_TYPE
{
   TRAIL_CANDLE,
   TRAIL_ATR,
   TRAIL_STRUCTURE,
   TRAIL_FIXED_POINTS
};

//--- Inputs
input group "=== General ==="
input ulong  Magic_Number     = 95001;
input string Trade_Comment    = "VolBreakout";

input group "=== Volatility System ==="
input int    ATR_Period       = 14;           // ATR period
input int    Baseline_ATR_Bars = 100;         // Bars for baseline ATR (excl. current bar)
input double Volatility_Multiplier = 1.3;     // ATR must be >= baseline * this (lower=looser)

input group "=== Consolidation Detection ==="
input int    Consolidation_Lookback = 12;     // Bars to check consolidation (lower=looser)
input double Max_Range_ATR_Mult    = 1.5;     // Range must be <= baseline ATR * this (higher=looser)

input group "=== Swing Detection ==="
input int    Swing_Lookback_Bars = 10;        // Bars for swing high/low
input double Offset_Points      = 10.0;       // Offset from swing (points)
input double Offset_ATR_Mult    = 0.0;        // Extra offset in ATR (0=use points only)

input group "=== Risk Model ==="
input ENUM_RISK_MODEL Risk_Model = RISK_PERCENT;
input double Fixed_Lot           = 0.01;      // Fixed lot size
input double Risk_Amount         = 100.0;     // Fixed $ risk per trade
input double Risk_Percent        = 1.0;       // % risk per trade
input double Max_Lots            = 10.0;      // Max lot cap

input group "=== Stop Loss ==="
input ENUM_STOP_LOSS_TYPE SL_Type = SL_ATR;
input double SL_ATR_Mult         = 2.0;       // ATR-based: SL = ATR * this
input int    SL_Fixed_Points     = 500;       // Fixed points SL
input int    Swing_SL_Extra_Bars = 2;         // Swing-based: extra bars beyond swing

input group "=== Trailing Stop ==="
input ENUM_TRAILING_TYPE Trail_Type = TRAIL_CANDLE;
input bool   Use_Trailing_Stop     = true;    // Enable trailing
input int    Trail_Start_Points   = 100;      // Start trailing after X points profit
input int    Trail_Step_Points    = 50;       // Fixed trail step (Trail_FixPoints)
input double Trail_ATR_Mult      = 1.5;       // ATR trail distance
input int    Trail_Swing_Bars    = 5;         // Structure trail lookback

input group "=== Optional: Tick Velocity ==="
input bool   Use_Tick_Velocity   = false;     // Enable tick velocity filter
input double Tick_Vel_Mult      = 1.2;        // Current >= Avg * this
input int    Tick_Vel_Lookback  = 20;         // Bars for avg tick count

input group "=== Optional: RSI Direction ==="
input bool   Use_RSI_Filter     = false;      // Enable RSI bias filter
input int    RSI_Period         = 14;
input double RSI_Buy_Threshold  = 55.0;       // Buy only if RSI > this
input double RSI_Sell_Threshold = 45.0;       // Sell only if RSI < this

input group "=== Risk Protection ==="
input int    Max_Spread_Points   = 50;        // Max spread (0=ignore)
input int    Max_Trades_Per_Day  = 10;        // Max trades per day (0=unlimited)
input double Daily_Loss_Limit_Pct = 5.0;      // Stop if daily loss % (0=ignore)
input double Max_ATR_Mult        = 0.0;       // Max ATR mult vs baseline (0=ignore)

input group "=== Optional: Time Filter ==="
input bool   Use_Time_Filter    = false;      // Enable session filter
input int    Start_Hour         = 8;          // Start hour (broker time)
input int    End_Hour           = 20;         // End hour (broker time)

input group "=== Execution ==="
input int    Max_Slippage       = 10;         // Max slippage (points)
input int    Order_Retry_Count  = 3;          // Retries on failure
input int    Order_Retry_Delay  = 500;        // Ms between retries

input group "=== Dashboard ==="
input bool   Show_Dashboard     = true;       // Show info panel
input bool   Enable_Debug       = true;       // Debug logs (Experts tab)

//--- Globals
CTrade trade;
int    g_atrHandle   = INVALID_HANDLE;
int    g_rsiHandle   = INVALID_HANDLE;
ulong  g_buyTicket   = 0;
ulong  g_sellTicket  = 0;
double g_rangeHigh   = 0.0;
double g_rangeLow    = 0.0;
bool   g_wasConsolidating = false;
int    g_dailyTrades = 0;
double g_dailyStartBalance = 0.0;
datetime g_lastDay   = 0;
datetime g_lastBarTime = 0;   // Throttle: place breakout only on new bar
datetime g_lastDebugBar = 0;  // Throttle debug to once per bar

//+------------------------------------------------------------------+
//| Debug log (throttled: once per bar)                               |
//+------------------------------------------------------------------+
void DebugLog(string msg)
{
   if(!Enable_Debug) return;
   datetime barTime = iTime(_Symbol, PERIOD_CURRENT, 1);
   if(barTime == g_lastDebugBar) return;
   g_lastDebugBar = barTime;
   Print("[VolBreakout] ", msg);
}

void DebugLogForce(string msg)
{
   if(!Enable_Debug) return;
   Print("[VolBreakout] ", msg);
}

//+------------------------------------------------------------------+
//| Normalize price                                                   |
//+------------------------------------------------------------------+
double NormalizePrice(double price)
{
   double tick = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   if(tick <= 0.0) return NormalizeDouble(price, digits);
   return NormalizeDouble(MathRound(price / tick) * tick, digits);
}

//+------------------------------------------------------------------+
//| Normalize volume                                                  |
//+------------------------------------------------------------------+
double NormalizeVolume(double vol)
{
   double minV = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxV = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(step <= 0.0) step = 0.01;
   vol = MathFloor(vol / step) * step;
   if(vol < minV) vol = minV;
   if(vol > maxV) vol = maxV;
   return NormalizeDouble(vol, 8);
}

//+------------------------------------------------------------------+
//| Get min stop distance (broker)                                    |
//+------------------------------------------------------------------+
double GetMinStopDistance()
{
   long lvl = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   return (double)MathMax(lvl, 1);
}

//+------------------------------------------------------------------+
//| VOLATILITY ANALYSIS                                               |
//| Returns current ATR, baseline ATR. Baseline excludes current bar. |
//+------------------------------------------------------------------+
bool GetVolatility(double &currentATR, double &baselineATR)
{
   if(g_atrHandle == INVALID_HANDLE) return false;
   double buf[];
   ArraySetAsSeries(buf, true);
   int need = Baseline_ATR_Bars + 2;
   if(CopyBuffer(g_atrHandle, 0, 1, need, buf) < need) return false;
   currentATR = buf[0];
   double sum = 0.0;
   for(int i = 1; i < need - 1; i++)
      sum += buf[i];
   baselineATR = sum / (need - 2);
   return (baselineATR > 0.0 && currentATR > 0.0);
}

//+------------------------------------------------------------------+
//| Volatility expansion: currentATR >= baseline * multiplier         |
//+------------------------------------------------------------------+
bool IsVolatilityExpanded(double currentATR, double baselineATR)
{
   if(baselineATR <= 0.0) return false;
   return (currentATR >= baselineATR * Volatility_Multiplier);
}

//+------------------------------------------------------------------+
//| CONSOLIDATION DETECTION                                           |
//| Stores range high/low in globals.                                 |
//+------------------------------------------------------------------+
bool IsConsolidating(double baselineATR)
{
   if(baselineATR <= 0.0) return false;
   int shift = 1;
   double hh = 0.0, ll = DBL_MAX;
   for(int i = 0; i < Consolidation_Lookback; i++)
   {
      double high = iHigh(_Symbol, PERIOD_CURRENT, shift + i);
      double low  = iLow(_Symbol, PERIOD_CURRENT, shift + i);
      if(high > hh) hh = high;
      if(low < ll)  ll = low;
   }
   double range = hh - ll;
   double maxRange = baselineATR * Max_Range_ATR_Mult;
   if(range <= maxRange)
   {
      g_rangeHigh = hh;
      g_rangeLow  = ll;
      return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| SWING DETECTION                                                   |
//| Returns swing high and swing low.                                 |
//+------------------------------------------------------------------+
void GetSwingLevels(double &swingHigh, double &swingLow, double atr)
{
   swingHigh = 0.0;
   swingLow  = DBL_MAX;
   for(int i = 1; i <= Swing_Lookback_Bars; i++)
   {
      double h = iHigh(_Symbol, PERIOD_CURRENT, i);
      double l = iLow(_Symbol, PERIOD_CURRENT, i);
      if(h > swingHigh) swingHigh = h;
      if(l < swingLow)  swingLow  = l;
   }
   double offsetPts = Offset_Points * _Point;
   if(Offset_ATR_Mult > 0.0 && atr > 0.0)
      offsetPts += atr * Offset_ATR_Mult;
   swingHigh += offsetPts;
   swingLow  -= offsetPts;
}

//+------------------------------------------------------------------+
//| TICK VELOCITY FILTER (optional - stub; full impl needs tick store)|
//+------------------------------------------------------------------+
bool PassesTickVelocityFilter()
{
   if(!Use_Tick_Velocity) return true;
   return true;  // Full impl: compare current ticks/bar vs average
}

//+------------------------------------------------------------------+
//| RSI DIRECTIONAL BIAS                                              |
//+------------------------------------------------------------------+
int GetRSIDirection()
{
   if(!Use_RSI_Filter || g_rsiHandle == INVALID_HANDLE) return 0;
   double rsi[1];
   if(CopyBuffer(g_rsiHandle, 0, 1, 1, rsi) != 1) return 0;
   if(rsi[0] > RSI_Buy_Threshold)  return 1;   // Bias buy
   if(rsi[0] < RSI_Sell_Threshold) return -1;  // Bias sell
   return 0; // Neutral - allow both
}

//+------------------------------------------------------------------+
//| POSITION SIZING                                                   |
//+------------------------------------------------------------------+
double CalculateLotSize(double slDistancePoints)
{
   if(slDistancePoints <= 0.0) return NormalizeVolume(Fixed_Lot);
   if(Risk_Model == RISK_FIXED_LOT) return NormalizeVolume(Fixed_Lot);

   double balance = AccountInfoDouble(ACCOUNT_BALANCE);
   double riskMoney = 0.0;
   if(Risk_Model == RISK_PERCENT)
      riskMoney = balance * (Risk_Percent / 100.0);
   else
      riskMoney = Risk_Amount;

   double tickVal = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double tickSz  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tickSz <= 0.0) return NormalizeVolume(Fixed_Lot);
   double vpp = (tickVal / tickSz) * _Point;
   if(vpp <= 0.0) return NormalizeVolume(Fixed_Lot);
   double lots = riskMoney / (slDistancePoints * vpp);
   lots = NormalizeVolume(lots);
   if(lots > Max_Lots) lots = NormalizeVolume(Max_Lots);
   if(lots < SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN))
      lots = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   return lots;
}

//+------------------------------------------------------------------+
//| STOP LOSS CALCULATION                                             |
//+------------------------------------------------------------------+
double GetStopLossPoints(double entryPrice, int direction, double atr,
                         double swingHigh, double swingLow)
{
   double slDist = 0.0;
   double minDist = GetMinStopDistance();

   if(SL_Type == SL_ATR && atr > 0.0)
      slDist = (atr * SL_ATR_Mult) / _Point;
   else if(SL_Type == SL_FIXED_POINTS)
      slDist = (double)SL_Fixed_Points;
   else if(SL_Type == SL_SWING)
   {
      double extH = 0.0, extL = DBL_MAX;
      for(int i = 1; i <= Swing_Lookback_Bars + Swing_SL_Extra_Bars; i++)
      {
         double h = iHigh(_Symbol, PERIOD_CURRENT, i);
         double l = iLow(_Symbol, PERIOD_CURRENT, i);
         if(h > extH) extH = h;
         if(l < extL) extL = l;
      }
      if(direction == 1)
         slDist = (entryPrice - extL) / _Point;
      else
         slDist = (extH - entryPrice) / _Point;
   }

   if(slDist < minDist) slDist = minDist;
   return slDist;
}

//+------------------------------------------------------------------+
//| TRAILING STOP LOGIC                                               |
//+------------------------------------------------------------------+
void ManageTrailingStop()
{
   if(!Use_Trailing_Stop) return;
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double atr = 0.0;
   if(g_atrHandle != INVALID_HANDLE)
   {
      double buf[1];
      if(CopyBuffer(g_atrHandle, 0, 1, 1, buf) == 1) atr = buf[0];
   }

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(!PositionSelectByTicket(ticket)) continue;
      if(PositionGetInteger(POSITION_MAGIC) != (long)Magic_Number) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;

      long   type = PositionGetInteger(POSITION_TYPE);
      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl = PositionGetDouble(POSITION_SL);
      double tp = PositionGetDouble(POSITION_TP);
      double profitPts = 0.0;

      if(type == POSITION_TYPE_BUY)
      {
         profitPts = (bid - openPrice) / _Point;
         if(profitPts < Trail_Start_Points) continue;

         double newSL = 0.0;
         if(Trail_Type == TRAIL_CANDLE)
            newSL = iLow(_Symbol, PERIOD_CURRENT, 1);
         else if(Trail_Type == TRAIL_ATR && atr > 0.0)
            newSL = bid - atr * Trail_ATR_Mult;
         else if(Trail_Type == TRAIL_STRUCTURE)
         {
            double ll = DBL_MAX;
            for(int j = 1; j <= Trail_Swing_Bars; j++)
            {
               double l = iLow(_Symbol, PERIOD_CURRENT, j);
               if(l < ll) ll = l;
            }
            newSL = ll;
         }
         else
            newSL = bid - Trail_Step_Points * _Point;

         newSL = NormalizePrice(newSL);
         if(newSL > sl && newSL < bid)
            trade.PositionModify(ticket, newSL, tp);
      }
      else if(type == POSITION_TYPE_SELL)
      {
         profitPts = (openPrice - ask) / _Point;
         if(profitPts < Trail_Start_Points) continue;

         double newSL = 0.0;
         if(Trail_Type == TRAIL_CANDLE)
            newSL = iHigh(_Symbol, PERIOD_CURRENT, 1);
         else if(Trail_Type == TRAIL_ATR && atr > 0.0)
            newSL = ask + atr * Trail_ATR_Mult;
         else if(Trail_Type == TRAIL_STRUCTURE)
         {
            double hh = 0.0;
            for(int j = 1; j <= Trail_Swing_Bars; j++)
            {
               double h = iHigh(_Symbol, PERIOD_CURRENT, j);
               if(h > hh) hh = h;
            }
            newSL = hh;
         }
         else
            newSL = ask + Trail_Step_Points * _Point;

         newSL = NormalizePrice(newSL);
         if((sl <= 0 || newSL < sl) && newSL > ask)
            trade.PositionModify(ticket, newSL, tp);
      }
   }
}

//+------------------------------------------------------------------+
//| ORDER MANAGEMENT                                                  |
//+------------------------------------------------------------------+
int CountPositions()
{
   int c = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(!PositionSelectByTicket(PositionGetTicket(i))) continue;
      if(PositionGetInteger(POSITION_MAGIC) == (long)Magic_Number &&
         PositionGetString(POSITION_SYMBOL) == _Symbol)
         c++;
   }
   return c;
}

bool PendingExists(ulong ticket)
{
   if(ticket == 0) return false;
   return OrderSelect(ticket);
}

void CancelPending(ulong &ticket)
{
   if(ticket == 0) return;
   if(OrderSelect(ticket))
   {
      trade.OrderDelete(ticket);
   }
   ticket = 0;
}

void CancelOppositePending(int filledDirection)
{
   if(filledDirection == 1)  CancelPending(g_sellTicket);
   if(filledDirection == -1) CancelPending(g_buyTicket);
}

//+------------------------------------------------------------------+
//| RISK CONTROL                                                      |
//+------------------------------------------------------------------+
bool CheckSpread()
{
   if(Max_Spread_Points <= 0) return true;
   double spread = (SymbolInfoDouble(_Symbol, SYMBOL_ASK) - SymbolInfoDouble(_Symbol, SYMBOL_BID)) / _Point;
   return (spread <= Max_Spread_Points);
}

void UpdateDailyReset()
{
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   datetime today = StringToTime(StringFormat("%04d.%02d.%02d", dt.year, dt.mon, dt.day));
   if(today != g_lastDay)
   {
      g_lastDay = today;
      g_dailyTrades = 0;
      g_dailyStartBalance = AccountInfoDouble(ACCOUNT_BALANCE);
   }
}

bool CheckDailyLimits()
{
   if(Max_Trades_Per_Day > 0 && g_dailyTrades >= Max_Trades_Per_Day) return false;
   if(Daily_Loss_Limit_Pct > 0.0 && g_dailyStartBalance > 0.0)
   {
      double bal = AccountInfoDouble(ACCOUNT_BALANCE);
      double lossPct = ((g_dailyStartBalance - bal) / g_dailyStartBalance) * 100.0;
      if(lossPct >= Daily_Loss_Limit_Pct) return false;
   }
   return true;
}

//+------------------------------------------------------------------+
//| TIME FILTER                                                       |
//+------------------------------------------------------------------+
bool IsWithinTradingHours()
{
   if(!Use_Time_Filter) return true;
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   int h = dt.hour;
   if(Start_Hour <= End_Hour)
      return (h >= Start_Hour && h < End_Hour);
   return (h >= Start_Hour || h < End_Hour);
}

//+------------------------------------------------------------------+
//| Place order with retry                                            |
//+------------------------------------------------------------------+
bool PlaceBuyStop(double lots, double price, double sl, double tp)
{
   price = NormalizePrice(price);
   sl = NormalizePrice(sl);
   tp = NormalizePrice(tp);
   double minDist = GetMinStopDistance() * _Point;
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   if(price - ask < minDist) return false;

   trade.SetExpertMagicNumber(Magic_Number);
   trade.SetDeviationInPoints(Max_Slippage);

   for(int r = 0; r < Order_Retry_Count; r++)
   {
      if(trade.BuyStop(lots, price, _Symbol, sl, tp, ORDER_TIME_GTC, 0, Trade_Comment))
      {
         g_buyTicket = trade.ResultOrder();
         return true;
      }
      Sleep(Order_Retry_Delay);
   }
   Print("[VolBreakout] BuyStop failed: ", trade.ResultRetcode());
   return false;
}

bool PlaceSellStop(double lots, double price, double sl, double tp)
{
   price = NormalizePrice(price);
   sl = NormalizePrice(sl);
   tp = NormalizePrice(tp);
   double minDist = GetMinStopDistance() * _Point;
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   if(bid - price < minDist) return false;

   trade.SetExpertMagicNumber(Magic_Number);
   trade.SetDeviationInPoints(Max_Slippage);

   for(int r = 0; r < Order_Retry_Count; r++)
   {
      if(trade.SellStop(lots, price, _Symbol, sl, tp, ORDER_TIME_GTC, 0, Trade_Comment))
      {
         g_sellTicket = trade.ResultOrder();
         return true;
      }
      Sleep(Order_Retry_Delay);
   }
   Print("[VolBreakout] SellStop failed: ", trade.ResultRetcode());
   return false;
}

//+------------------------------------------------------------------+
//| Breakout placement logic (only on new bar to prevent duplicates)  |
//+------------------------------------------------------------------+
void TryPlaceBreakoutOrders()
{
   datetime barTime = iTime(_Symbol, PERIOD_CURRENT, 1);
   if(barTime == g_lastBarTime) return;
   g_lastBarTime = barTime;

   int pos = CountPositions();
   if(pos >= 1) { DebugLog("Skip: position open (count=" + IntegerToString(pos) + ")"); return; }

   if(!CheckSpread()) { DebugLog("Skip: spread too high"); return; }
   if(!IsWithinTradingHours()) { DebugLog("Skip: outside trading hours"); return; }
   if(!CheckDailyLimits()) { DebugLog("Skip: daily limits (trades=" + IntegerToString(g_dailyTrades) + " or loss limit)"); return; }
   if(!PassesTickVelocityFilter()) { DebugLog("Skip: tick velocity filter"); return; }

   double curATR, baseATR;
   if(!GetVolatility(curATR, baseATR)) { DebugLog("Skip: GetVolatility failed"); return; }

   if(Max_ATR_Mult > 0.0 && curATR > baseATR * Max_ATR_Mult)
      { DebugLog("Skip: ATR too high (cur=" + DoubleToString(curATR/_Point,1) + " max=" + DoubleToString(baseATR*Max_ATR_Mult/_Point,1) + ")"); return; }

   bool expanding = IsVolatilityExpanded(curATR, baseATR);
   bool consolidating = IsConsolidating(baseATR);

   double rangeVal = 0.0, maxRangeVal = baseATR * Max_Range_ATR_Mult;
   if(Consolidation_Lookback >= 1)
   {
      double hh = 0.0, ll = DBL_MAX;
      for(int i = 1; i <= Consolidation_Lookback; i++)
      {
         double h = iHigh(_Symbol, PERIOD_CURRENT, i);
         double l = iLow(_Symbol, PERIOD_CURRENT, i);
         if(h > hh) hh = h;
         if(l < ll) ll = l;
      }
      rangeVal = hh - ll;
   }
   DebugLog("ATR cur=" + DoubleToString(curATR/_Point,1) + " base=" + DoubleToString(baseATR/_Point,1) +
            " range=" + DoubleToString(rangeVal/_Point,0) + " max=" + DoubleToString(maxRangeVal/_Point,0) +
            " expand=" + (expanding?"Y":"N") + " consolid=" + (consolidating?"Y":"N") + " wasConsolid=" + (g_wasConsolidating?"Y":"N"));

   if(consolidating)
      g_wasConsolidating = true;

   if(!expanding) { DebugLog("Skip: no volatility expansion"); return; }
   if(!g_wasConsolidating) { DebugLog("Skip: was not consolidating (need consolidation first)"); return; }

   double swingH, swingL;
   GetSwingLevels(swingH, swingL, curATR);
   int rsiDir = GetRSIDirection();

   double slBuyPts  = GetStopLossPoints(swingH, 1, curATR, swingH, swingL);
   double slSellPts = GetStopLossPoints(swingL, -1, curATR, swingH, swingL);
   double lotsBuy   = CalculateLotSize(slBuyPts);
   double lotsSell  = CalculateLotSize(slSellPts);

   double slBuy  = NormalizePrice(swingH - slBuyPts * _Point);
   double slSell = NormalizePrice(swingL + slSellPts * _Point);

   DebugLogForce("TRY PLACE | swingH=" + DoubleToString(swingH,5) + " swingL=" + DoubleToString(swingL,5) +
                 " lotsB=" + DoubleToString(lotsBuy,2) + " lotsS=" + DoubleToString(lotsSell,2) +
                 " rsiDir=" + IntegerToString(rsiDir));

   if(rsiDir == -1) { if(!PlaceSellStop(lotsSell, swingL, slSell, 0)) { DebugLogForce("PlaceSellStop failed"); return; } }
   else if(rsiDir == 1) { if(!PlaceBuyStop(lotsBuy, swingH, slBuy, 0)) { DebugLogForce("PlaceBuyStop failed"); return; } }
   else
   {
      if(!PlaceBuyStop(lotsBuy, swingH, slBuy, 0)) { DebugLogForce("PlaceBuyStop failed"); return; }
      if(!PlaceSellStop(lotsSell, swingL, slSell, 0)) { DebugLogForce("PlaceSellStop failed"); return; }
   }
   g_dailyTrades++;
   g_wasConsolidating = false;
   DebugLogForce("Orders placed OK | Buy#" + IntegerToString(g_buyTicket) + " Sell#" + IntegerToString(g_sellTicket));
}

//+------------------------------------------------------------------+
//| Check if one pending filled -> cancel opposite                    |
//+------------------------------------------------------------------+
void CheckPendingFillAndCancelOpposite()
{
   bool buyExists  = PendingExists(g_buyTicket);
   bool sellExists = PendingExists(g_sellTicket);
   if(!buyExists)  g_buyTicket  = 0;  // Order filled or deleted
   if(!sellExists) g_sellTicket = 0;
   if(!buyExists && sellExists) CancelPending(g_sellTicket);
   if(!sellExists && buyExists) CancelPending(g_buyTicket);
}

//+------------------------------------------------------------------+
//| Simple dashboard                                                  |
//+------------------------------------------------------------------+
void UpdateDashboard()
{
   if(!Show_Dashboard) return;
   static datetime lastUpd = 0;
   if(TimeCurrent() - lastUpd < 2) return;
   lastUpd = TimeCurrent();

   double curATR = 0.0, baseATR = 0.0;
   GetVolatility(curATR, baseATR);
   double spread = (SymbolInfoDouble(_Symbol, SYMBOL_ASK) - SymbolInfoDouble(_Symbol, SYMBOL_BID)) / _Point;
   int pos = CountPositions();
   string s = StringFormat("VolBreakout | ATR: %.2f | Base: %.2f | Spread: %.0f | Pos: %d | Consolid: %s",
         curATR/_Point, baseATR/_Point, spread, pos, g_wasConsolidating ? "Y" : "N");
   Comment(s);
}

//+------------------------------------------------------------------+
//| OnInit                                                            |
//+------------------------------------------------------------------+
int OnInit()
{
   trade.SetExpertMagicNumber(Magic_Number);
   trade.SetDeviationInPoints(Max_Slippage);

   long fillMode = SymbolInfoInteger(_Symbol, SYMBOL_FILLING_MODE);
   if((fillMode & SYMBOL_FILLING_IOC) != 0) trade.SetTypeFilling(ORDER_FILLING_IOC);
   else if((fillMode & SYMBOL_FILLING_FOK) != 0) trade.SetTypeFilling(ORDER_FILLING_FOK);
   else trade.SetTypeFilling(ORDER_FILLING_RETURN);

   g_atrHandle = iATR(_Symbol, PERIOD_CURRENT, ATR_Period);
   if(g_atrHandle == INVALID_HANDLE) { Print("ATR init failed"); return INIT_FAILED; }

   if(Use_RSI_Filter)
   {
      g_rsiHandle = iRSI(_Symbol, PERIOD_CURRENT, RSI_Period, PRICE_CLOSE);
      if(g_rsiHandle == INVALID_HANDLE) Print("RSI init failed");
   }

   g_buyTicket = g_sellTicket = 0;
   g_wasConsolidating = false;
   g_rangeHigh = g_rangeLow = 0.0;
   g_lastDay = 0;
   g_dailyTrades = 0;
   g_dailyStartBalance = AccountInfoDouble(ACCOUNT_BALANCE);

   Print("[VolBreakout] EA initialized | ATR=", ATR_Period, " | VolMult=", Volatility_Multiplier,
         " | SwingBars=", Swing_Lookback_Bars);
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| OnDeinit                                                          |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   Comment("");
   CancelPending(g_buyTicket);
   CancelPending(g_sellTicket);
   if(g_atrHandle != INVALID_HANDLE) IndicatorRelease(g_atrHandle);
   if(g_rsiHandle != INVALID_HANDLE) IndicatorRelease(g_rsiHandle);
   Print("[VolBreakout] Deinit, reason=", reason);
}

//+------------------------------------------------------------------+
//| OnTick                                                            |
//+------------------------------------------------------------------+
void OnTick()
{
   UpdateDailyReset();
   UpdateDashboard();
   ManageTrailingStop();
   CheckPendingFillAndCancelOpposite();

   if(CountPositions() >= 1) return;
   if(g_buyTicket != 0 || g_sellTicket != 0) return;

   TryPlaceBreakoutOrders();
}
//+------------------------------------------------------------------+
