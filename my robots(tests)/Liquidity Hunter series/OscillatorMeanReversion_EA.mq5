//+------------------------------------------------------------------+
//| OscillatorMeanReversion_EA.mq5                                   |
//| RSI mean reversion: buy oversold (default 20), sell overbought   |
//| (default 80); exit longs when RSI >= midpoint, shorts when RSI  |
//| <= midpoint (default 50). Pyramids: one add per bar while signal |
//| stays valid. Hard SL: fixed points or ATR×mult. Tick velocity     |
//| buckets per Tick_Vel_Bar_TF (ring buffer sized for lookback).    |
//| Optional tick acceleration: enter only if Δticks (last vs prev     |
//| closed bar) <= −X (clear slowdown). X=0 → same as “not rising”.   |
//| Gold M1: try Tick_Accel_Min_Tick_Drop 5–15. Uses velocity buckets. |
//+------------------------------------------------------------------+
#property copyright "Liquidity Hunter Series"
#property version   "5.12"
#property strict
#include <Trade/Trade.mqh>
#include <Trade/PositionInfo.mqh>

enum ENUM_RISK_MODE
{
   RISK_FIXED_LOT    = 0,
   RISK_PERCENT      = 1,
   RISK_FIXED_DOLLAR = 2
};

enum ENUM_ATR_FILTER_MODE
{
   ATR_FILTER_OFF      = 0,
   ATR_FILTER_VHFT     = 1,
   ATR_FILTER_LOW_VOL  = 2
};

enum ENUM_TICK_FILTER_MODE
{
   TICK_FILTER_OFF     = 0,
   TICK_FILTER_VHFT    = 1,
   TICK_FILTER_LOW     = 2
};

enum ENUM_STOPLOSS_MODE
{
   SL_NONE            = 0,
   SL_FIXED_POINTS    = 1,
   SL_ATR_MULTIPLIER  = 2
};

#define TICKVEL_RING_SIZE 256

CTrade trade;
CPositionInfo positionInfo;

input group "=== General ==="
input ulong   Magic_Number      = 94001;
input string  Trade_Comment     = "OscMR";
input ENUM_TIMEFRAMES Signal_TF = PERIOD_CURRENT;

input group "=== RSI (entry & exit) ==="
input int     RSI_Period           = 14;
input int     RSI_Oversold_Entry   = 20;
input int     RSI_Overbought_Entry = 80;
input int     RSI_Exit_Midpoint    = 50;

input group "=== ATR filter (pick ONE mode) ==="
input ENUM_ATR_FILTER_MODE ATR_Filter_Mode = ATR_FILTER_OFF;
input ENUM_TIMEFRAMES Vol_TF     = PERIOD_M1;
input int     ATR_Period         = 14;
input int     ATR_Base_Period    = 100;
input double  ATR_Min_Multiplier = 1.5;
input double  ATR_Low_Max_Ratio  = 0.85;

input group "=== Tick velocity filter (pick ONE mode) ==="
input ENUM_TICK_FILTER_MODE Tick_Filter_Mode = TICK_FILTER_OFF;
input ENUM_TIMEFRAMES Tick_Vel_Bar_TF = PERIOD_M1;
input int     Tick_Vel_Lookback  = 20;
input double  Tick_Vel_High_Mult = 1.2;
input double  Tick_Vel_Low_Mult  = 0.85;
input bool    Use_Tick_Acceleration_Filter = true;
input int     Tick_Accel_Min_Tick_Drop = 10;
// require Δ = lastBarTicks − prevBarTicks <= −Tick_Accel_Min_Tick_Drop (e.g. 10 ⇒ at least 10 fewer ticks). 0 = old delta<=0

input group "=== Hard stop loss (broker); TP still RSI midpoint ==="
input ENUM_STOPLOSS_MODE StopLoss_Mode = SL_FIXED_POINTS;
input int     SL_Fixed_Points   = 200;
input double  SL_ATR_Mult       = 1.5;

input group "=== Optional: Low ADX (range / weak trend) ==="
input bool    Use_Low_ADX_Filter = false;
input int     ADX_Period        = 14;
input double  ADX_Max           = 25.0;

input group "=== Optional: Trend EMA (regime) ==="
input bool    Use_Trend_EMA_Filter = false;
input ENUM_TIMEFRAMES Trend_EMA_TF = PERIOD_CURRENT;
input int     Trend_EMA_Period  = 200;
input bool    Long_Only_If_Close_Above_EMA = true;
input bool    Short_Only_If_Close_Below_EMA = true;

input group "=== Optional: Time stop & max loss ==="
input bool    Use_Time_Stop     = false;
input int     Max_Bars_In_Trade = 30;
input bool    Use_Max_Loss_Close = false;
input double  Max_Loss_Money    = 200.0;

input group "=== Optional: Time & spread ==="
input bool    Use_Time_Filter   = false;
input int     Start_Hour        = 8;
input int     End_Hour          = 20;
input bool    Use_Spread_Filter = false;
input int     Max_Spread_Points = 50;

input group "=== Risk (virtual points for % and $) ==="
input ENUM_RISK_MODE Risk_Mode  = RISK_FIXED_LOT;
input double  Fixed_Lot         = 0.01;
input double  Risk_Percent      = 1.0;
input bool    Risk_Percent_Use_Balance = true;
input double  Fixed_Risk_Dollars = 100.0;
input int     Virtual_Risk_Points = 100;
input double  Min_Lot           = 0.01;
input double  Max_Lot           = 10.0;
input int     Max_Open_Positions = 50;

input group "=== Execution ==="
input int     Max_Slippage_Points = 20;
input bool    Enable_Debug_Logs = true;

int g_rsi = INVALID_HANDLE;
int g_atr = INVALID_HANDLE;
int g_adx = INVALID_HANDLE;
int g_ema = INVALID_HANDLE;

datetime g_lastBarTime = 0;
datetime g_tickVel_barTime = 0;
int      g_tickVel_ticks = 0;
int      g_tickVel_counts[TICKVEL_RING_SIZE];
int      g_tickVel_idx = 0;
int      g_tickVel_total = 0;

void DebugPrint(string s)
{
   if(Enable_Debug_Logs) Print("[OscMR] ", s);
}

bool IsTradingTime()
{
   if(!Use_Time_Filter) return true;
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   int h = dt.hour;
   if(Start_Hour <= End_Hour) return (h >= Start_Hour && h < End_Hour);
   return (h >= Start_Hour || h < End_Hour);
}

bool IsNewBarSignal()
{
   datetime t = iTime(_Symbol, Signal_TF, 0);
   if(t != g_lastBarTime) { g_lastBarTime = t; return true; }
   return false;
}

bool GetATRBaseline(double &atr_now, double &atr_base)
{
   if(g_atr == INVALID_HANDLE) return false;
   double nowBuf[1];
   if(CopyBuffer(g_atr, 0, 0, 1, nowBuf) != 1) return false;
   atr_now = nowBuf[0];
   int len = MathMin(ATR_Base_Period, 500);
   double atr_hist[500];
   int copied = CopyBuffer(g_atr, 0, 0, len, atr_hist);
   if(copied <= 0) return false;
   double sum = 0.0;
   for(int i = 0; i < copied; i++) sum += atr_hist[i];
   atr_base = sum / (double)copied;
   return (atr_base > 0.0);
}

bool PassATRFilter()
{
   if(ATR_Filter_Mode == ATR_FILTER_OFF) return true;
   if(g_atr == INVALID_HANDLE) return false;
   double atr_now = 0, atr_base = 0;
   if(!GetATRBaseline(atr_now, atr_base)) return false;
   if(ATR_Filter_Mode == ATR_FILTER_VHFT)
      return (atr_now >= atr_base * ATR_Min_Multiplier);
   if(ATR_Filter_Mode == ATR_FILTER_LOW_VOL)
      return (atr_now <= atr_base * ATR_Low_Max_Ratio);
   return true;
}

void UpdateTickVelocity()
{
   if(Tick_Filter_Mode == TICK_FILTER_OFF && !Use_Tick_Acceleration_Filter) return;
   datetime barTime = iTime(_Symbol, Tick_Vel_Bar_TF, 0);
   if(barTime == 0) return;
   if(barTime != g_tickVel_barTime)
   {
      if(g_tickVel_barTime != 0)
      {
         g_tickVel_counts[g_tickVel_idx] = g_tickVel_ticks;
         g_tickVel_idx = (g_tickVel_idx + 1) % TICKVEL_RING_SIZE;
         if(g_tickVel_total < TICKVEL_RING_SIZE) g_tickVel_total++;
      }
      g_tickVel_barTime = barTime;
      g_tickVel_ticks = 0;
   }
   g_tickVel_ticks++;
}

bool PassTickFilter()
{
   if(Tick_Filter_Mode == TICK_FILTER_OFF) return true;
   int needWarmup = MathMin(MathMax(3, Tick_Vel_Lookback / 4), Tick_Vel_Lookback);
   if(g_tickVel_total < needWarmup) return true;
   int cnt = MathMin(MathMin(g_tickVel_total, Tick_Vel_Lookback), TICKVEL_RING_SIZE - 1);
   if(cnt < 1) return true;
   double sum = 0.0;
   for(int i = 0; i < cnt; i++)
   {
      int idx = (g_tickVel_idx - 1 - i + TICKVEL_RING_SIZE * 2) % TICKVEL_RING_SIZE;
      sum += (double)g_tickVel_counts[idx];
   }
   double avg = sum / (double)cnt;
   if(avg <= 0.0) return true;
   int lastIdx = (g_tickVel_idx - 1 + TICKVEL_RING_SIZE) % TICKVEL_RING_SIZE;
   int lastTicks = g_tickVel_counts[lastIdx];
   if(Tick_Filter_Mode == TICK_FILTER_VHFT)
      return ((double)lastTicks >= avg * Tick_Vel_High_Mult);
   if(Tick_Filter_Mode == TICK_FILTER_LOW)
      return ((double)lastTicks <= avg * Tick_Vel_Low_Mult);
   return true;
}

bool PassTickAcceleration()
{
   if(!Use_Tick_Acceleration_Filter) return true;
   if(g_tickVel_total < 2) return true;
   int lastIdx = (g_tickVel_idx - 1 + TICKVEL_RING_SIZE) % TICKVEL_RING_SIZE;
   int prevIdx = (g_tickVel_idx - 2 + TICKVEL_RING_SIZE) % TICKVEL_RING_SIZE;
   int lastTicks = g_tickVel_counts[lastIdx];
   int prevTicks = g_tickVel_counts[prevIdx];
   int delta = lastTicks - prevTicks;
   int needDrop = MathMax(0, Tick_Accel_Min_Tick_Drop);
   return (delta <= -needDrop);
}

bool PassEntryFilters()
{
   return PassATRFilter() && PassTickFilter() && PassTickAcceleration() && PassLowADX();
}

bool PassLowADX()
{
   if(!Use_Low_ADX_Filter || g_adx == INVALID_HANDLE) return true;
   double adxMain[1];
   if(CopyBuffer(g_adx, 0, 1, 1, adxMain) != 1) return false;
   return (adxMain[0] < ADX_Max);
}

bool PassTrendForLong()
{
   if(!Use_Trend_EMA_Filter || !Long_Only_If_Close_Above_EMA || g_ema == INVALID_HANDLE) return true;
   double ema[1], c[1];
   if(CopyBuffer(g_ema, 0, 1, 1, ema) != 1) return false;
   if(CopyClose(_Symbol, Trend_EMA_TF, 1, 1, c) != 1) return false;
   return (c[0] > ema[0]);
}

bool PassTrendForShort()
{
   if(!Use_Trend_EMA_Filter || !Short_Only_If_Close_Below_EMA || g_ema == INVALID_HANDLE) return true;
   double ema[1], c[1];
   if(CopyBuffer(g_ema, 0, 1, 1, ema) != 1) return false;
   if(CopyClose(_Symbol, Trend_EMA_TF, 1, 1, c) != 1) return false;
   return (c[0] < ema[0]);
}

double GetSpreadPoints()
{
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   return (_Point > 0) ? (ask - bid) / _Point : 0;
}

bool CheckSpread()
{
   if(!Use_Spread_Filter || Max_Spread_Points <= 0) return true;
   return GetSpreadPoints() <= Max_Spread_Points;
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

int PositionTypeDir()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(!positionInfo.SelectByIndex(i)) continue;
      if(positionInfo.Symbol() != _Symbol || positionInfo.Magic() != (long)Magic_Number) continue;
      if(positionInfo.PositionType() == POSITION_TYPE_BUY) return 1;
      if(positionInfo.PositionType() == POSITION_TYPE_SELL) return -1;
   }
   return 0;
}

double PositionFloatingProfit()
{
   double p = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(!positionInfo.SelectByIndex(i)) continue;
      if(positionInfo.Symbol() != _Symbol || positionInfo.Magic() != (long)Magic_Number) continue;
      p += positionInfo.Profit() + positionInfo.Swap() + positionInfo.Commission();
   }
   return p;
}

void CloseAll()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(!positionInfo.SelectByIndex(i)) continue;
      if(positionInfo.Symbol() != _Symbol || positionInfo.Magic() != (long)Magic_Number) continue;
      trade.PositionClose(positionInfo.Ticket());
   }
}

bool GetRSI(double &r1, double &r2)
{
   double b[2];
   if(CopyBuffer(g_rsi, 0, 1, 2, b) < 2) return false;
   r2 = b[0];
   r1 = b[1];
   return true;
}

bool EntryBuySetup(double r1)
{
   return (r1 <= RSI_Oversold_Entry);
}

bool EntrySellSetup(double r1)
{
   return (r1 >= RSI_Overbought_Entry);
}

void ApplyRSIMidpointExit(double r1)
{
   ulong tickets[];
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(!positionInfo.SelectByIndex(i)) continue;
      if(positionInfo.Symbol() != _Symbol || positionInfo.Magic() != (long)Magic_Number) continue;
      ENUM_POSITION_TYPE t = positionInfo.PositionType();
      bool closeBuy  = (t == POSITION_TYPE_BUY && r1 >= RSI_Exit_Midpoint);
      bool closeSell = (t == POSITION_TYPE_SELL && r1 <= RSI_Exit_Midpoint);
      if(closeBuy || closeSell)
      {
         ArrayResize(tickets, n + 1);
         tickets[n++] = positionInfo.Ticket();
      }
   }
   for(int j = 0; j < n; j++)
      trade.PositionClose(tickets[j]);
   if(n > 0)
      DebugPrint("Exit at RSI midpoint " + IntegerToString(RSI_Exit_Midpoint) + " (r=" + DoubleToString(r1, 2) + ") n=" + IntegerToString(n));
}

bool TimeStopTriggered()
{
   if(!Use_Time_Stop || Max_Bars_In_Trade <= 0) return false;
   datetime op = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(!positionInfo.SelectByIndex(i)) continue;
      if(positionInfo.Symbol() != _Symbol || positionInfo.Magic() != (long)Magic_Number) continue;
      op = (datetime)positionInfo.Time();
      break;
   }
   if(op == 0) return false;
   int bars = iBarShift(_Symbol, Signal_TF, op);
   if(bars < 0) return false;
   return (bars >= Max_Bars_In_Trade);
}

bool RawStopPoints(int &pts)
{
   pts = 0;
   if(StopLoss_Mode == SL_NONE) return false;
   if(StopLoss_Mode == SL_FIXED_POINTS)
   {
      pts = SL_Fixed_Points;
      return (pts > 0);
   }
   if(StopLoss_Mode == SL_ATR_MULTIPLIER)
   {
      if(g_atr == INVALID_HANDLE || SL_ATR_Mult <= 0.0) return false;
      double a[1];
      if(CopyBuffer(g_atr, 0, 1, 1, a) != 1) return false;
      if(_Point <= 0.0) return false;
      pts = (int)MathRound(a[0] * SL_ATR_Mult / _Point);
      return (pts > 0);
   }
   return false;
}

bool EffectiveStopPoints(int &pts)
{
   if(!RawStopPoints(pts)) return false;
   long lvl = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   if(pts < (int)lvl) pts = (int)lvl;
   return (pts > 0);
}

double RiskDistanceForLots()
{
   if(StopLoss_Mode == SL_NONE)
      return Virtual_Risk_Points * _Point;
   int pts = 0;
   if(!EffectiveStopPoints(pts))
      return Virtual_Risk_Points * _Point;
   return pts * _Point;
}

bool BuildOrderStops(const bool isBuy, double &sl, double &tp)
{
   sl = 0.0;
   tp = 0.0;
   if(StopLoss_Mode == SL_NONE) return true;
   int pts = 0;
   if(!EffectiveStopPoints(pts)) return false;
   int dg = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   long lvl = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   double minDist = (double)lvl * _Point;
   if(isBuy)
   {
      sl = NormalizeDouble(ask - pts * _Point, dg);
      if(ask - sl + 1e-12 < minDist)
         sl = NormalizeDouble(ask - minDist, dg);
   }
   else
   {
      sl = NormalizeDouble(bid + pts * _Point, dg);
      if(sl - bid + 1e-12 < minDist)
         sl = NormalizeDouble(bid + minDist, dg);
   }
   return true;
}

double CalculateLots()
{
   double dist = RiskDistanceForLots();
   if(dist <= 0) return Fixed_Lot;
   double tickVal = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tickVal <= 0 || tickSize <= 0) return Fixed_Lot;

   if(Risk_Mode == RISK_FIXED_LOT)
      return MathMax(Min_Lot, MathMin(Max_Lot, Fixed_Lot));

   double lots = Fixed_Lot;
   if(Risk_Mode == RISK_PERCENT)
   {
      double base = Risk_Percent_Use_Balance ? AccountInfoDouble(ACCOUNT_BALANCE) : AccountInfoDouble(ACCOUNT_EQUITY);
      double riskMoney = base * Risk_Percent / 100.0;
      lots = riskMoney / (dist * tickVal / tickSize);
   }
   else if(Risk_Mode == RISK_FIXED_DOLLAR)
      lots = Fixed_Risk_Dollars / (dist * tickVal / tickSize);

   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(step > 0) lots = MathFloor(lots / step) * step;
   return MathMax(Min_Lot, MathMin(Max_Lot, lots));
}

int OnInit()
{
   trade.SetExpertMagicNumber(Magic_Number);
   trade.SetDeviationInPoints(Max_Slippage_Points);
   trade.SetTypeFilling(ORDER_FILLING_FOK);

   g_rsi = iRSI(_Symbol, Signal_TF, RSI_Period, PRICE_CLOSE);
   g_atr = iATR(_Symbol, Vol_TF, ATR_Period);
   g_adx = iADX(_Symbol, Signal_TF, ADX_Period);
   g_ema = Use_Trend_EMA_Filter ? iMA(_Symbol, Trend_EMA_TF, Trend_EMA_Period, 0, MODE_EMA, PRICE_CLOSE) : INVALID_HANDLE;

   if(g_rsi == INVALID_HANDLE)
   {
      Print("OscMR: failed RSI handle");
      return INIT_FAILED;
   }
   if(ATR_Filter_Mode != ATR_FILTER_OFF && g_atr == INVALID_HANDLE) return INIT_FAILED;
   if(Use_Low_ADX_Filter && g_adx == INVALID_HANDLE) return INIT_FAILED;
   if(Use_Trend_EMA_Filter && g_ema == INVALID_HANDLE) return INIT_FAILED;

   if(RSI_Oversold_Entry >= RSI_Exit_Midpoint || RSI_Overbought_Entry <= RSI_Exit_Midpoint)
      Print("OscMR: warning — oversold entry should be below midpoint; overbought above midpoint.");
   if(StopLoss_Mode == SL_FIXED_POINTS && SL_Fixed_Points <= 0)
      Print("OscMR: warning — SL_Fixed_Points should be > 0 for fixed SL mode.");
   if(StopLoss_Mode == SL_ATR_MULTIPLIER && SL_ATR_Mult <= 0.0)
      Print("OscMR: warning — SL_ATR_Mult should be > 0 for ATR SL mode.");
   if(Tick_Vel_Lookback > TICKVEL_RING_SIZE)
      Print("OscMR: warning — Tick_Vel_Lookback capped by internal ring (", TICKVEL_RING_SIZE, ").");

   g_lastBarTime = 0;
   g_tickVel_barTime = 0;
   g_tickVel_ticks = 0;
   g_tickVel_idx = 0;
   g_tickVel_total = 0;

   Print("OscMR v5.12 RSI-only. Entry ", RSI_Oversold_Entry, "/", RSI_Overbought_Entry, " exit RSI ", RSI_Exit_Midpoint,
         " SL_mode=", StopLoss_Mode, " TickVelBarTF=", (int)Tick_Vel_Bar_TF,
         " TickAccelΔ<=−", MathMax(0, Tick_Accel_Min_Tick_Drop), " on=", Use_Tick_Acceleration_Filter,
         " MaxPos=", Max_Open_Positions);
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   if(g_rsi != INVALID_HANDLE) IndicatorRelease(g_rsi);
   if(g_atr != INVALID_HANDLE) IndicatorRelease(g_atr);
   if(g_adx != INVALID_HANDLE) IndicatorRelease(g_adx);
   if(g_ema != INVALID_HANDLE) IndicatorRelease(g_ema);
}

void OnTick()
{
   UpdateTickVelocity();

   if(CountPositions() > 0 && Use_Max_Loss_Close && Max_Loss_Money > 0.0)
   {
      double fp = PositionFloatingProfit();
      if(fp <= -Max_Loss_Money)
      {
         DebugPrint("Close — max loss reached: " + DoubleToString(fp, 2));
         CloseAll();
         return;
      }
   }

   if(!IsNewBarSignal())
      return;

   double r1, r2;
   if(!GetRSI(r1, r2))
      return;

   int posDir = PositionTypeDir();

   if(posDir != 0 && Use_Time_Stop && TimeStopTriggered())
   {
      DebugPrint("Close — time stop (bars >= " + IntegerToString(Max_Bars_In_Trade) + ")");
      CloseAll();
      posDir = 0;
   }

   ApplyRSIMidpointExit(r1);
   posDir = PositionTypeDir();

   if(CountPositions() >= Max_Open_Positions)
      return;

   if(!CheckSpread() || !IsTradingTime())
      return;

   if(!PassEntryFilters())
      return;

   double lots = CalculateLots();
   if(lots < Min_Lot)
      return;

   if(EntryBuySetup(r1) && PassTrendForLong() && posDir >= 0)
   {
      double sl = 0, tp = 0;
      if(BuildOrderStops(true, sl, tp))
      {
         if(trade.Buy(lots, _Symbol, 0, sl, tp, Trade_Comment))
            DebugPrint("BUY lots=" + DoubleToString(lots, 2) + " RSI=" + DoubleToString(r1, 2) + " SL=" + DoubleToString(sl, (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS)));
      }
      else
         DebugPrint("Skip BUY — could not set SL (mode / ATR / broker stops level)");
   }
   else if(EntrySellSetup(r1) && PassTrendForShort() && posDir <= 0)
   {
      double sl = 0, tp = 0;
      if(BuildOrderStops(false, sl, tp))
      {
         if(trade.Sell(lots, _Symbol, 0, sl, tp, Trade_Comment))
            DebugPrint("SELL lots=" + DoubleToString(lots, 2) + " RSI=" + DoubleToString(r1, 2) + " SL=" + DoubleToString(sl, (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS)));
      }
      else
         DebugPrint("Skip SELL — could not set SL (mode / ATR / broker stops level)");
   }
}
