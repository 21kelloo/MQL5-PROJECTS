//+------------------------------------------------------------------+
//| EMA Crossover EA (rebuilt)                                       |
//| Entry: Compare EMA VALUES (numbers).                              |
//|   BUY  = Short-period EMA (lower value, e.g. 9) crosses above    |
//|          Long-period EMA (higher value, e.g. 21) and closes above.|
//|   SELL = Short-period EMA crosses below Long-period EMA          |
//|          and closes below it.                                    |
//| Filters: ATR, time, days. SL: swing or fixed. Exit: opposite cross or PDH/PDL |
//+------------------------------------------------------------------+
#property copyright "Liquidity Hunter Series"
#property version   "2.00"
#property strict
#include <Trade/Trade.mqh>
#include <Trade/PositionInfo.mqh>

enum ENUM_SL_MODE      { SL_SWING = 0, SL_FIXED = 1 };
enum ENUM_EXIT_MODE    { EXIT_CROSSOVER = 0, EXIT_PDH_PDL = 1 };
enum ENUM_TRAIL_MODE   { TRAIL_POINTS = 0, TRAIL_ATR = 1 };

CTrade trade;
CPositionInfo positionInfo;

//--- Inputs
input group "=== General ==="
input ulong   Magic_Number   = 93010;
input string  Trade_Comment  = "EMA_Cross";

input group "=== EMA (compare values: short = lower number, long = higher number) ==="
input ENUM_TIMEFRAMES Signal_TF    = PERIOD_CURRENT;  // Timeframe for signals
input int     Short_EMA_Period    = 9;               // Short EMA period (lower value, e.g. 9)
input int     Long_EMA_Period    = 21;               // Long EMA period (higher value, e.g. 21)
input bool    Show_EMA_Lines     = true;
input color   Short_EMA_Color    = clrLime;           // Low-value EMA (e.g. 9) - different color from Long
input color   Long_EMA_Color     = clrDodgerBlue;     // High-value EMA (e.g. 21) - different color from Short
input bool    Invert_Signals     = true;              // true = reverse BUY/SELL (use if EA sells on bullish cross)

input group "=== Trading Hours (server time) ==="
input bool    Use_Time_Filter    = true;
input int     Start_Hour         = 8;
input int     Start_Minute       = 0;
input int     End_Hour           = 20;
input int     End_Minute         = 0;

input group "=== Trading Days ==="
input bool    Trade_Monday       = true;
input bool    Trade_Tuesday      = true;
input bool    Trade_Wednesday    = true;
input bool    Trade_Thursday     = true;
input bool    Trade_Friday       = true;
input bool    Trade_Saturday     = false;
input bool    Trade_Sunday       = false;

input group "=== Volatility Filter (ATR) ==="
input bool    Use_Volatility_Filter = true;
input ENUM_TIMEFRAMES Vol_TF     = PERIOD_M1;
input int     ATR_Period         = 14;
input double  ATR_Min_Multiplier = 1.5;
input int     ATR_Base_Period    = 100;

input group "=== Tick Velocity Filter ==="
input bool    Use_Tick_Velocity_Filter = false;
input int     Tick_Vel_Lookback  = 20;
input double  Tick_Vel_Multiplier= 1.2;

input group "=== Stop Loss ==="
input ENUM_SL_MODE   SL_Mode             = SL_SWING;
input int     Swing_Lookback_Bars        = 20;
input int     Swing_SL_Buffer_Points     = 10;
input int     Fixed_SL_Points            = 100;

input group "=== Exit ==="
input ENUM_EXIT_MODE Exit_Mode           = EXIT_CROSSOVER;
input int     Min_Bars_Before_Exit       = 2;
input int     PDH_PDL_Buffer_Points      = 5;

input group "=== Trailing Stop ==="
input bool    Use_Trailing_Stop   = false;            // Enable trailing stop
input ENUM_TRAIL_MODE Trailing_Mode = TRAIL_POINTS;   // ATR or fixed points
input int     Start_Trailing_Points = 50;             // Start trailing when profit >= this (points)
input int     Trailing_Points     = 30;               // Distance (points) when Trailing_Mode = Points
input double  Trailing_ATR_Mult   = 1.5;              // Distance = ATR * this when Trailing_Mode = ATR
input int     Step_Trailing_Points= 10;               // Move SL only if improvement >= this (points)

input group "=== Spread Filter ==="
input bool    Use_Spread_Filter  = true;             // Block entry when spread too high
input int     Max_Spread_Points   = 50;               // Max spread (points). 0 = ignore when filter on

input group "=== Trend Filter ==="
input bool    Use_Trend_Filter    = false;             // Only BUY above trend MA, only SELL below
input int     Trend_MA_Period     = 50;               // Trend EMA period
input ENUM_TIMEFRAMES Trend_TF   = PERIOD_CURRENT;    // Trend MA timeframe (often same as Signal_TF)

input group "=== Risk ==="
input bool    Use_Risk_Percent   = true;
input double  Risk_Percent       = 1.0;
input double  Fixed_Lot          = 0.01;
input double  Min_Lot            = 0.01;
input double  Max_Lot            = 10.0;
input int     Max_Open_Positions = 1;

input group "=== Execution ==="
input int     Max_Slippage_Points= 20;
input bool    Enable_Debug_Logs  = true;
input int     Debug_Throttle_Sec  = 5;

//--- Handles
int g_shortEMA   = INVALID_HANDLE;
int g_longEMA    = INVALID_HANDLE;
int g_trendEMA   = INVALID_HANDLE;
int g_atr_handle = INVALID_HANDLE;

datetime g_lastBarTime = 0;
datetime g_tickVel_barTime = 0;
int      g_tickVel_ticks = 0;
int      g_tickVel_counts[64];
int      g_tickVel_idx = 0;
int      g_tickVel_total = 0;
int      g_currentPosition = 0;

static string   g_lastDebugMsg = "";
static datetime g_lastDebugTime = 0;

void DebugLog(string msg, bool forcePrint = false)
{
   if(!Enable_Debug_Logs && !forcePrint) return;
   if(Debug_Throttle_Sec > 0 && msg == g_lastDebugMsg && (TimeCurrent() - g_lastDebugTime) < Debug_Throttle_Sec) return;
   g_lastDebugMsg = msg;
   g_lastDebugTime = TimeCurrent();
   Print("[EMA_Cross] ", msg);
}

bool IsTradingTime()
{
   if(!Use_Time_Filter) return true;
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   int currMins = dt.hour * 60 + dt.min;
   int startMins = MathMax(0, MathMin(Start_Hour, 23)) * 60 + MathMax(0, MathMin(Start_Minute, 59));
   int endMins   = MathMax(0, MathMin(End_Hour, 23)) * 60 + MathMax(0, MathMin(End_Minute, 59));
   if(startMins == endMins) return true;
   if(startMins < endMins) return (currMins >= startMins && currMins < endMins);
   return (currMins >= startMins || currMins < endMins);
}

bool IsTradingDay()
{
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   if(dt.day_of_week == 0) return Trade_Sunday;
   if(dt.day_of_week == 1) return Trade_Monday;
   if(dt.day_of_week == 2) return Trade_Tuesday;
   if(dt.day_of_week == 3) return Trade_Wednesday;
   if(dt.day_of_week == 4) return Trade_Thursday;
   if(dt.day_of_week == 5) return Trade_Friday;
   if(dt.day_of_week == 6) return Trade_Saturday;
   return false;
}

bool IsNewBar()
{
   datetime t = iTime(_Symbol, Signal_TF, 0);
   if(t != g_lastBarTime) { g_lastBarTime = t; return true; }
   return false;
}

bool IsVolatilityEnough()
{
   if(!Use_Volatility_Filter) return true;
   if(g_atr_handle == INVALID_HANDLE) return false;
   double atr_now[1];
   if(CopyBuffer(g_atr_handle, 0, 0, 1, atr_now) != 1) return false;
   int len = MathMin(ATR_Base_Period, 500);
   double atr_hist[500];
   int copied = CopyBuffer(g_atr_handle, 0, 0, len, atr_hist);
   if(copied <= 0) return false;
   double sum = 0.0;
   for(int i = 0; i < copied; i++) sum += atr_hist[i];
   double atr_base = sum / (double)copied;
   return (atr_base > 0.0 && atr_now[0] >= atr_base * ATR_Min_Multiplier);
}

void UpdateTickVelocity()
{
   if(!Use_Tick_Velocity_Filter) return;
   datetime barTime = iTime(_Symbol, PERIOD_CURRENT, 0);
   if(barTime != g_tickVel_barTime)
   {
      if(g_tickVel_barTime != 0)
      {
         g_tickVel_counts[g_tickVel_idx] = g_tickVel_ticks;
         g_tickVel_idx = (g_tickVel_idx + 1) % 64;
         if(g_tickVel_total < 64) g_tickVel_total++;
      }
      g_tickVel_barTime = barTime;
      g_tickVel_ticks = 0;
   }
   g_tickVel_ticks++;
}

bool IsTickVelocityEnough()
{
   if(!Use_Tick_Velocity_Filter) return true;
   if(g_tickVel_total < MathMin(Tick_Vel_Lookback, 3)) return true;
   int cnt = MathMin(g_tickVel_total, Tick_Vel_Lookback);
   double sum = 0.0;
   for(int i = 0; i < cnt; i++)
   {
      int idx = (g_tickVel_idx - 1 - i + 128) % 64;
      sum += (double)g_tickVel_counts[idx];
   }
   double avg = sum / (double)cnt;
   if(avg <= 0.0) return true;
   int lastIdx = (g_tickVel_idx - 1 + 64) % 64;
   return (g_tickVel_counts[lastIdx] >= avg * Tick_Vel_Multiplier);
}

double GetSpreadPoints()
{
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   return (_Point > 0) ? (ask - bid) / _Point : 0;
}
bool CheckSpread()
{
   if(!Use_Spread_Filter) return true;
   if(Max_Spread_Points <= 0) return true;
   return (GetSpreadPoints() <= Max_Spread_Points);
}

//+------------------------------------------------------------------+
//| Trend filter: BUY only when price above trend MA, SELL only below. |
//+------------------------------------------------------------------+
bool IsTrendOK(int signal)
{
   if(!Use_Trend_Filter || g_trendEMA == INVALID_HANDLE) return true;
   double trendMa[1];
   if(CopyBuffer(g_trendEMA, 0, 1, 1, trendMa) != 1) return false;
   double close1 = iClose(_Symbol, Trend_TF, 1);
   if(signal == 1)  return (close1 > trendMa[0]);  // BUY only above trend
   if(signal == -1) return (close1 < trendMa[0]);  // SELL only below trend
   return true;
}

//+------------------------------------------------------------------+
//| Entry: compare EMA VALUES (numbers).                              |
//| Bar indexing: CopyBuffer(0, 1, 2, arr) => arr[0]=previous bar,   |
//|               arr[1]=last closed bar (chronological: past to future). |
//| BUY  = Short EMA (lower period) crosses above Long EMA (higher    |
//|        period) and closes above it: short[1] > long[1], short[0]<=long[0]. |
//| SELL = Short EMA crosses below Long EMA and closes below:         |
//|        short[1] < long[1], short[0] >= long[0].                   |
//+------------------------------------------------------------------+
int GetCrossoverSignal()
{
   double shortVal[2], longVal[2];
   if(CopyBuffer(g_shortEMA, 0, 1, 2, shortVal) < 2) return 0;
   if(CopyBuffer(g_longEMA,  0, 1, 2, longVal)  < 2) return 0;
   // Index 0 = previous bar, index 1 = last closed bar
   double shortPrev = shortVal[0], shortLast = shortVal[1];
   double longPrev  = longVal[0],  longLast  = longVal[1];

   // BUY: short EMA crosses above long EMA and closes above it (short value > long value on last closed bar)
   bool shortClosesAboveLong = (shortPrev <= longPrev) && (shortLast > longLast);
   // SELL: short EMA crosses below long EMA and closes below it (short value < long value on last closed bar)
   bool shortClosesBelowLong = (shortPrev >= longPrev) && (shortLast < longLast);

   if(Enable_Debug_Logs && (shortClosesAboveLong || shortClosesBelowLong))
      Print("EMA values: Short_prev=", shortPrev, " Long_prev=", longPrev, " Short_last=", shortLast, " Long_last=", longLast,
            " => ", shortClosesAboveLong ? "BUY (short closed above long)" : "SELL (short closed below long)");

   if(shortClosesAboveLong) return 1;   // BUY
   if(shortClosesBelowLong) return -1;  // SELL
   return 0;
}

//+------------------------------------------------------------------+
//| Exit: opposite crossover (same value comparison).                 |
//+------------------------------------------------------------------+
bool IsOppositeCrossover(int positionSide)
{
   double shortVal[2], longVal[2];
   if(CopyBuffer(g_shortEMA, 0, 1, 2, shortVal) < 2) return false;
   if(CopyBuffer(g_longEMA,  0, 1, 2, longVal)  < 2) return false;
   double shortPrev = shortVal[0], shortLast = shortVal[1];
   double longPrev = longVal[0], longLast = longVal[1];
   if(positionSide == 1)   // long -> exit when short closes below long
      return (shortPrev >= longPrev) && (shortLast < longLast);
   if(positionSide == -1)  // short -> exit when short closes above long
      return (shortPrev <= longPrev) && (shortLast > longLast);
   return false;
}

void DrawEMALines()
{
   if(!Show_EMA_Lines || g_shortEMA == INVALID_HANDLE || g_longEMA == INVALID_HANDLE) return;
   int bars = 60;
   double shortBuf[60], longBuf[60];
   if(CopyBuffer(g_shortEMA, 0, 0, bars, shortBuf) < bars || CopyBuffer(g_longEMA, 0, 0, bars, longBuf) < bars) return;
   string prefix = "EC_" + IntegerToString(Magic_Number) + "_";
   for(int b = 1; b < bars; b++)
   {
      datetime t0 = iTime(_Symbol, Signal_TF, b - 1);
      datetime t1 = iTime(_Symbol, Signal_TF, b);
      if(t0 == 0 || t1 == 0) continue;
      int idx0 = 59 - (b - 1), idx1 = 59 - b;
      ObjectCreate(0, prefix + "S" + IntegerToString(b), OBJ_TREND, 0, t1, shortBuf[idx1], t0, shortBuf[idx0]);
      ObjectSetInteger(0, prefix + "S" + IntegerToString(b), OBJPROP_COLOR, Short_EMA_Color);
      ObjectSetInteger(0, prefix + "S" + IntegerToString(b), OBJPROP_WIDTH, 2);
      ObjectSetInteger(0, prefix + "S" + IntegerToString(b), OBJPROP_RAY_RIGHT, false);
      ObjectSetInteger(0, prefix + "S" + IntegerToString(b), OBJPROP_RAY_LEFT, false);
      ObjectCreate(0, prefix + "L" + IntegerToString(b), OBJ_TREND, 0, t1, longBuf[idx1], t0, longBuf[idx0]);
      ObjectSetInteger(0, prefix + "L" + IntegerToString(b), OBJPROP_COLOR, Long_EMA_Color);
      ObjectSetInteger(0, prefix + "L" + IntegerToString(b), OBJPROP_WIDTH, 2);
      ObjectSetInteger(0, prefix + "L" + IntegerToString(b), OBJPROP_RAY_RIGHT, false);
      ObjectSetInteger(0, prefix + "L" + IntegerToString(b), OBJPROP_RAY_LEFT, false);
   }
   datetime t0 = iTime(_Symbol, Signal_TF, 0);
   if(t0 != 0)
   {
      ObjectCreate(0, prefix + "LblShort", OBJ_TEXT, 0, t0, shortBuf[59]);
      ObjectSetString(0, prefix + "LblShort", OBJPROP_TEXT, " Short " + IntegerToString(Short_EMA_Period) + " ");
      ObjectSetInteger(0, prefix + "LblShort", OBJPROP_COLOR, Short_EMA_Color);
      ObjectCreate(0, prefix + "LblLong", OBJ_TEXT, 0, t0, longBuf[59]);
      ObjectSetString(0, prefix + "LblLong", OBJPROP_TEXT, " Long " + IntegerToString(Long_EMA_Period) + " ");
      ObjectSetInteger(0, prefix + "LblLong", OBJPROP_COLOR, Long_EMA_Color);
   }
}

bool GetRecentHighLow(int lookback, double &recent_high, double &recent_low)
{
   int shift_start = 2, shift_end = shift_start + lookback - 1;
   if(shift_end < shift_start) return false;
   recent_high = iHigh(_Symbol, Signal_TF, shift_start);
   recent_low  = iLow(_Symbol, Signal_TF, shift_start);
   for(int i = shift_start + 1; i <= shift_end; i++)
   {
      recent_high = MathMax(recent_high, iHigh(_Symbol, Signal_TF, i));
      recent_low  = MathMin(recent_low,  iLow(_Symbol, Signal_TF, i));
   }
   return true;
}

bool GetStopLoss(int signal, double entryPrice, double &sl)
{
   if(SL_Mode == SL_FIXED)
   {
      if(signal == 1) sl = entryPrice - Fixed_SL_Points * _Point;
      else            sl = entryPrice + Fixed_SL_Points * _Point;
      return true;
   }
   int lookback = MathMax(2, Swing_Lookback_Bars);
   double recent_high = 0, recent_low = 0;
   if(!GetRecentHighLow(lookback, recent_high, recent_low)) return false;
   double buffer = Swing_SL_Buffer_Points * _Point;
   if(signal == 1) sl = recent_low - buffer;
   else            sl = recent_high + buffer;
   return true;
}

bool GetTakeProfitPDHPDL(int signal, double &tp)
{
   double pdh = iHigh(_Symbol, PERIOD_D1, 1);
   double pdl = iLow(_Symbol, PERIOD_D1, 1);
   double buf = PDH_PDL_Buffer_Points * _Point;
   if(signal == 1) tp = pdh - buf;
   else            tp = pdl + buf;
   return (tp > 0);
}

int CountPositions()
{
   int c = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(!positionInfo.SelectByIndex(i)) continue;
      if(positionInfo.Symbol() != _Symbol || positionInfo.Magic() != (long)Magic_Number) continue;
      c++;
   }
   return c;
}

int GetPositionDirection()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(!positionInfo.SelectByIndex(i)) continue;
      if(positionInfo.Symbol() != _Symbol || positionInfo.Magic() != (long)Magic_Number) continue;
      if(positionInfo.PositionType() == POSITION_TYPE_BUY)  return 1;
      if(positionInfo.PositionType() == POSITION_TYPE_SELL) return -1;
   }
   return 0;
}

void CloseAllPositions()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(!positionInfo.SelectByIndex(i)) continue;
      if(positionInfo.Symbol() != _Symbol || positionInfo.Magic() != (long)Magic_Number) continue;
      trade.PositionClose(positionInfo.Ticket());
   }
   g_currentPosition = 0;
}

double CalculateLot(double slDistancePrice)
{
   if(slDistancePrice <= 0) return Fixed_Lot;
   double riskMoney = 0;
   if(Use_Risk_Percent) riskMoney = AccountInfoDouble(ACCOUNT_BALANCE) * Risk_Percent / 100.0;
   else                 return MathMax(Min_Lot, MathMin(Max_Lot, Fixed_Lot));
   double tickVal = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tickVal <= 0 || tickSize <= 0) return Min_Lot;
   double lots = riskMoney / (slDistancePrice * tickVal / tickSize);
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   lots = MathFloor(lots / step) * step;
   return MathMax(Min_Lot, MathMin(Max_Lot, lots));
}

void CheckPDHPDLExit()
{
   if(Exit_Mode != EXIT_PDH_PDL) return;
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double pdh = iHigh(_Symbol, PERIOD_D1, 1);
   double pdl = iLow(_Symbol, PERIOD_D1, 1);
   double buf = PDH_PDL_Buffer_Points * _Point;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(!positionInfo.SelectByIndex(i)) continue;
      if(positionInfo.Symbol() != _Symbol || positionInfo.Magic() != (long)Magic_Number) continue;
      if(positionInfo.PositionType() == POSITION_TYPE_BUY  && bid >= pdh - buf) trade.PositionClose(positionInfo.Ticket());
      else if(positionInfo.PositionType() == POSITION_TYPE_SELL && ask <= pdl + buf) trade.PositionClose(positionInfo.Ticket());
   }
}

//+------------------------------------------------------------------+
//| Trailing stop: ATR or points. Start when profit >= Start_Trailing_Points. |
//| Move SL only when improvement >= Step_Trailing_Points.           |
//+------------------------------------------------------------------+
void ManageTrailingStops()
{
   if(!Use_Trailing_Stop || _Point <= 0) return;
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double trailDist = 0.0;
   if(Trailing_Mode == TRAIL_ATR && g_atr_handle != INVALID_HANDLE)
   {
      double atr[1];
      if(CopyBuffer(g_atr_handle, 0, 0, 1, atr) != 1 || atr[0] <= 0) return;
      trailDist = atr[0] * Trailing_ATR_Mult;
   }
   else if(Trailing_Mode == TRAIL_POINTS)
      trailDist = Trailing_Points * _Point;
   else
      return;
   if(trailDist <= 0) return;

   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   double stepDist = Step_Trailing_Points * _Point;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(!positionInfo.SelectByIndex(i)) continue;
      if(positionInfo.Symbol() != _Symbol || positionInfo.Magic() != (long)Magic_Number) continue;

      double openPrice = positionInfo.PriceOpen();
      double currentSL = positionInfo.StopLoss();
      ulong ticket = positionInfo.Ticket();

      if(positionInfo.PositionType() == POSITION_TYPE_BUY)
      {
         double profitPoints = (bid - openPrice) / _Point;
         if(profitPoints < Start_Trailing_Points) continue;
         double newSL = bid - trailDist;
         newSL = NormalizeDouble(newSL, digits);
         if(newSL <= currentSL) continue;
         if(currentSL > 0 && (newSL - currentSL) < stepDist) continue;
         if(bid - newSL < _Point) continue;
         trade.PositionModify(ticket, newSL, positionInfo.TakeProfit());
      }
      else if(positionInfo.PositionType() == POSITION_TYPE_SELL)
      {
         double profitPoints = (openPrice - ask) / _Point;
         if(profitPoints < Start_Trailing_Points) continue;
         double newSL = ask + trailDist;
         newSL = NormalizeDouble(newSL, digits);
         if(currentSL > 0 && newSL >= currentSL) continue;
         if(currentSL > 0 && (currentSL - newSL) < stepDist) continue;
         if(newSL - ask < _Point) continue;
         trade.PositionModify(ticket, newSL, positionInfo.TakeProfit());
      }
   }
}

int OnInit()
{
   trade.SetExpertMagicNumber(Magic_Number);
   trade.SetDeviationInPoints(Max_Slippage_Points);
   trade.SetTypeFilling(ORDER_FILLING_FOK);

   g_shortEMA   = iMA(_Symbol, Signal_TF, Short_EMA_Period, 0, MODE_EMA, PRICE_CLOSE);
   g_longEMA    = iMA(_Symbol, Signal_TF, Long_EMA_Period,  0, MODE_EMA, PRICE_CLOSE);
   g_trendEMA   = Use_Trend_Filter ? iMA(_Symbol, Trend_TF, Trend_MA_Period, 0, MODE_EMA, PRICE_CLOSE) : INVALID_HANDLE;
   g_atr_handle = iATR(_Symbol, Vol_TF, ATR_Period);

   if(g_shortEMA == INVALID_HANDLE || g_longEMA == INVALID_HANDLE)
   {
      Print("EMA Crossover EA: Failed to create EMA handles. Short=", Short_EMA_Period, " Long=", Long_EMA_Period);
      return INIT_FAILED;
   }
   if(Use_Volatility_Filter && g_atr_handle == INVALID_HANDLE)
   {
      Print("EMA Crossover EA: Failed to create ATR handle");
      return INIT_FAILED;
   }
   if(Use_Trend_Filter && g_trendEMA == INVALID_HANDLE)
   {
      Print("EMA Crossover EA: Failed to create Trend MA handle");
      return INIT_FAILED;
   }

   g_lastBarTime = 0;
   g_tickVel_barTime = 0;
   g_tickVel_ticks = 0;
   g_tickVel_idx = 0;
   g_tickVel_total = 0;
   g_currentPosition = GetPositionDirection();

   Print("EMA Crossover EA v2: Short EMA=", Short_EMA_Period, " (lower value), Long EMA=", Long_EMA_Period,
         " (higher value). BUY=short closes above long, SELL=short closes below long.");
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   string prefix = "EC_" + IntegerToString(Magic_Number) + "_";
   for(int i = 1; i < 60; i++)
   {
      ObjectDelete(0, prefix + "S" + IntegerToString(i));
      ObjectDelete(0, prefix + "L" + IntegerToString(i));
   }
   ObjectDelete(0, prefix + "LblShort");
   ObjectDelete(0, prefix + "LblLong");
   if(g_shortEMA != INVALID_HANDLE)   IndicatorRelease(g_shortEMA);
   if(g_longEMA != INVALID_HANDLE)    IndicatorRelease(g_longEMA);
   if(g_trendEMA != INVALID_HANDLE)   IndicatorRelease(g_trendEMA);
   if(g_atr_handle != INVALID_HANDLE) IndicatorRelease(g_atr_handle);
   g_shortEMA = g_longEMA = g_trendEMA = g_atr_handle = INVALID_HANDLE;
   Print("EMA Crossover EA deinitialized. Reason: ", reason);
}

void OnTick()
{
   UpdateTickVelocity();
   g_currentPosition = GetPositionDirection();
   CheckPDHPDLExit();
   ManageTrailingStops();
   if(Show_EMA_Lines) DrawEMALines();

   if(!IsNewBar())
   {
      DebugLog("No new bar yet (signal TF) - skip");
      return;
   }

   if(Enable_Debug_Logs)
   {
      int sig = GetCrossoverSignal();
      string st = "Bar | Day=" + (IsTradingDay() ? "Y" : "N") + " Time=" + (IsTradingTime() ? "Y" : "N") +
                  " Spread=" + DoubleToString(GetSpreadPoints(), 0) + " SpreadOK=" + (CheckSpread() ? "Y" : "N") +
                  " ATR=" + (IsVolatilityEnough() ? "Y" : "N") + " Pos=" + IntegerToString(CountPositions()) +
                  " Signal=" + (sig == 1 ? "BUY" : (sig == -1 ? "SELL" : "none"));
      DebugLog(st, true);
   }

   if(g_currentPosition != 0 && Exit_Mode == EXIT_CROSSOVER)
   {
      if(IsOppositeCrossover(g_currentPosition))
      {
         bool allowExit = true;
         if(Min_Bars_Before_Exit > 0)
         {
            datetime posOpenTime = 0;
            for(int i = PositionsTotal() - 1; i >= 0; i--)
            {
               if(!positionInfo.SelectByIndex(i)) continue;
               if(positionInfo.Symbol() != _Symbol || positionInfo.Magic() != (long)Magic_Number) continue;
               posOpenTime = (datetime)positionInfo.Time();
               break;
            }
            int barsSinceOpen = (posOpenTime > 0) ? iBarShift(_Symbol, Signal_TF, posOpenTime) : 0;
            allowExit = (barsSinceOpen >= Min_Bars_Before_Exit);
         }
         if(allowExit)
         {
            DebugLog("Opposite crossover: closing position", true);
            CloseAllPositions();
            g_currentPosition = 0;
            return;
         }
      }
   }

   int signal = GetCrossoverSignal();
   if(Invert_Signals && signal != 0) signal = -signal;  // Reverse: BUY<->SELL (fix wrong direction)
   string signalStr = (signal == 1 ? "BUY" : (signal == -1 ? "SELL" : "none"));

   if(!IsTradingDay())  { DebugLog("Blocked: outside trading days [Signal: " + signalStr + "]"); return; }
   if(!IsTradingTime()) { DebugLog("Blocked: outside trading hours [Signal: " + signalStr + "]"); return; }
   if(!CheckSpread())   { DebugLog("Blocked: spread filter (current " + DoubleToString(GetSpreadPoints(), 1) + " > " + IntegerToString(Max_Spread_Points) + " pts) [Signal: " + signalStr + "]"); return; }
   if(!IsTrendOK(signal)) { DebugLog("Blocked: trend filter (BUY need close above trend MA, SELL need close below) [Signal: " + signalStr + "]"); return; }
   if(!IsVolatilityEnough()) { DebugLog("Blocked: ATR filter [Signal: " + signalStr + "]"); return; }
   if(!IsTickVelocityEnough()) { DebugLog("Blocked: tick velocity [Signal: " + signalStr + "]"); return; }
   if(CountPositions() >= Max_Open_Positions) { DebugLog("Blocked: max positions [Signal: " + signalStr + "]"); return; }

   if(signal == 0)
   {
      if(Enable_Debug_Logs)
      {
         double s[2], l[2];
         if(CopyBuffer(g_shortEMA, 0, 1, 2, s) >= 2 && CopyBuffer(g_longEMA, 0, 1, 2, l) >= 2)
            DebugLog("No cross: last closed Short=" + DoubleToString(s[1], 5) + " Long=" + DoubleToString(l[1], 5) +
                     " prev Short=" + DoubleToString(s[0], 5) + " Long=" + DoubleToString(l[0], 5));
      }
      return;
   }

   if(g_currentPosition == signal)
   {
      DebugLog("Blocked: already in same direction [Signal: " + signalStr + "]");
      return;
   }

   double entryPrice = (signal == 1) ? SymbolInfoDouble(_Symbol, SYMBOL_ASK) : SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double sl = 0, tp = 0;
   if(!GetStopLoss(signal, entryPrice, sl)) { DebugLog("Blocked: GetStopLoss failed"); return; }
   if(Exit_Mode == EXIT_PDH_PDL) GetTakeProfitPDHPDL(signal, tp);

   double slDist = MathAbs(entryPrice - sl);
   if(slDist <= 0) { DebugLog("Blocked: invalid SL distance"); return; }
   double lots = CalculateLot(slDist);
   if(lots < Min_Lot) { DebugLog("Blocked: lot < Min_Lot"); return; }

   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   sl = NormalizeDouble(sl, digits);
   if(tp > 0) tp = NormalizeDouble(tp, digits);

   bool ok = false;
   if(signal == 1)
      ok = trade.Buy(lots, _Symbol, 0, sl, tp, Trade_Comment);
   else
      ok = trade.Sell(lots, _Symbol, 0, sl, tp, Trade_Comment);

   if(ok)
   {
      g_currentPosition = signal;
      double fillPrice = (signal == 1) ? SymbolInfoDouble(_Symbol, SYMBOL_ASK) : SymbolInfoDouble(_Symbol, SYMBOL_BID);
      DebugLog((signal == 1 ? "BUY" : "SELL") + " opened @ " + DoubleToString(fillPrice, digits) + " SL=" + DoubleToString(sl, digits) + " lots=" + DoubleToString(lots, 2), true);
   }
   else
      DebugLog("Order REJECTED: " + IntegerToString((int)trade.ResultRetcode()) + " " + trade.ResultRetcodeDescription(), true);
}
