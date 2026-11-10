//+------------------------------------------------------------------+
//| OscMR_Pro.mq5                                                    |
//| Merged: ChatGPT "Pro" (EMA + low ADX + RSI + Stoch cross + SL/TP)|
//| Fixes: correct CopyBuffer bar order, magic-safe positions,       |
//|        market orders (price=0), lot caps, OnDeinit.             |
//| Optional: triple RSI+Stoch+CCI, RSI-only, ATR/tick filters.      |
//+------------------------------------------------------------------+
#property copyright "Liquidity Hunter Series"
#property version   "1.00"
#property strict
#include <Trade/Trade.mqh>
#include <Trade/PositionInfo.mqh>

enum ENUM_RISK_MODE
{
   RISK_FIXED_LOT     = 0,
   RISK_PERCENT       = 1,
   RISK_FIXED_DOLLAR  = 2
};

enum ENUM_ENTRY_STYLE
{
   ENTRY_PRO          = 0,
   ENTRY_TRIPLE       = 1,
   ENTRY_RSI_ONLY     = 2
};

enum ENUM_ATR_FILTER_MODE
{
   ATR_FILTER_OFF     = 0,
   ATR_FILTER_VHFT    = 1,
   ATR_FILTER_LOW_VOL = 2
};

enum ENUM_TICK_FILTER_MODE
{
   TICK_FILTER_OFF    = 0,
   TICK_FILTER_VHFT   = 1,
   TICK_FILTER_LOW    = 2
};

CTrade trade;
CPositionInfo positionInfo;

input group "=== General ==="
input ulong   Magic_Number       = 94100;
input string  Trade_Comment      = "OscMR_Pro";
input ENUM_TIMEFRAMES Signal_TF  = PERIOD_CURRENT;

input group "=== SL / TP (real broker) ==="
input int     SL_Points          = 200;
input double  RR                 = 1.5;
input bool    Use_TakeProfit     = true;

input group "=== Risk & lot ==="
input ENUM_RISK_MODE Risk_Mode   = RISK_PERCENT;
input double  Risk_Percent       = 1.0;
input bool    Risk_Use_Balance   = true;
input double  Fixed_Lot          = 0.01;
input double  Fixed_Risk_Dollars = 100.0;
input double  Min_Lot            = 0.01;
input double  Max_Lot            = 10.0;
input int     Max_Open_Positions = 1;

input group "=== Entry style ==="
input ENUM_ENTRY_STYLE Entry_Style = ENTRY_PRO;

input group "=== PRO mode: RSI + Stoch cross + regime ==="
input int     RSI_Period         = 14;
input int     RSI_Buy_Level      = 25;
input int     RSI_Sell_Level     = 75;
input int     Stoch_K            = 14;
input int     Stoch_D            = 3;
input int     Stoch_Slowing      = 3;
input bool    Use_EMA_Filter     = true;
input int     EMA_Period         = 200;
input ENUM_TIMEFRAMES EMA_TF     = PERIOD_CURRENT;
input bool    Use_ADX_Filter     = true;
input int     ADX_Period         = 14;
input double  ADX_Max            = 20.0;

input group "=== TRIPLE mode extras (RSI+Stoch+CCI) ==="
input int     Stoch_Oversold     = 20;
input int     Stoch_Overbought   = 80;
input int     CCI_Period         = 14;
input int     CCI_Oversold       = -100;
input int     CCI_Overbought     = 100;
input bool    Require_RSI_Turn   = true;
input bool    Require_Stoch_Cross = true;
input bool    Require_CCI_Turn   = true;

input group "=== Optional: ATR filter ==="
input ENUM_ATR_FILTER_MODE ATR_Filter_Mode = ATR_FILTER_OFF;
input ENUM_TIMEFRAMES Vol_TF     = PERIOD_M1;
input int     ATR_Period         = 14;
input int     ATR_Base_Period    = 100;
input double  ATR_Min_Mult       = 1.5;
input double  ATR_Low_Ratio      = 0.85;

input group "=== Optional: Tick velocity ==="
input ENUM_TICK_FILTER_MODE Tick_Filter_Mode = TICK_FILTER_OFF;
input int     Tick_Lookback      = 20;
input double  Tick_High_Mult     = 1.2;
input double  Tick_Low_Mult      = 0.85;

input group "=== Optional: Time & spread ==="
input bool    Use_Time_Filter    = false;
input int     Start_Hour         = 8;
input int     End_Hour           = 20;
input bool    Use_Spread_Filter = false;
input int     Max_Spread_Points  = 50;

input group "=== Execution ==="
input int     Max_Slippage_Points = 20;
input bool    Enable_Debug_Logs  = true;

int g_rsi = INVALID_HANDLE;
int g_stoch = INVALID_HANDLE;
int g_cci = INVALID_HANDLE;
int g_ema = INVALID_HANDLE;
int g_adx = INVALID_HANDLE;
int g_atr = INVALID_HANDLE;

datetime g_lastBar = 0;
datetime g_tickBar = 0;
int g_tickCnt = 0;
int g_tickHist[64];
int g_tickIdx = 0;
int g_tickTot = 0;

void Dbg(string s)
{
   if(Enable_Debug_Logs) Print("[OscMR_Pro] ", s);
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

double SpreadPts()
{
   double a = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double b = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   return (_Point > 0) ? (a - b) / _Point : 0;
}

bool PassSpread()
{
   if(!Use_Spread_Filter || Max_Spread_Points <= 0) return true;
   return SpreadPts() <= Max_Spread_Points;
}

bool NewBar()
{
   datetime t = iTime(_Symbol, Signal_TF, 0);
   if(t != g_lastBar) { g_lastBar = t; return true; }
   return false;
}

void UpdateTicks()
{
   if(Tick_Filter_Mode == TICK_FILTER_OFF) return;
   datetime bt = iTime(_Symbol, PERIOD_CURRENT, 0);
   if(bt != g_tickBar)
   {
      if(g_tickBar != 0)
      {
         g_tickHist[g_tickIdx] = g_tickCnt;
         g_tickIdx = (g_tickIdx + 1) % 64;
         if(g_tickTot < 64) g_tickTot++;
      }
      g_tickBar = bt;
      g_tickCnt = 0;
   }
   g_tickCnt++;
}

bool PassTick()
{
   if(Tick_Filter_Mode == TICK_FILTER_OFF) return true;
   if(g_tickTot < MathMin(Tick_Lookback, 3)) return true;
   int n = MathMin(g_tickTot, Tick_Lookback);
   double s = 0;
   for(int i = 0; i < n; i++)
      s += (double)g_tickHist[(g_tickIdx - 1 - i + 128) % 64];
   double avg = s / (double)n;
   if(avg <= 0) return true;
   int last = g_tickHist[(g_tickIdx - 1 + 64) % 64];
   if(Tick_Filter_Mode == TICK_FILTER_VHFT) return (last >= avg * Tick_High_Mult);
   if(Tick_Filter_Mode == TICK_FILTER_LOW) return (last <= avg * Tick_Low_Mult);
   return true;
}

bool PassATR()
{
   if(ATR_Filter_Mode == ATR_FILTER_OFF || g_atr == INVALID_HANDLE) return true;
   double nowB[1];
   if(CopyBuffer(g_atr, 0, 0, 1, nowB) != 1) return false;
   int len = MathMin(ATR_Base_Period, 500);
   double h[500];
   int c = CopyBuffer(g_atr, 0, 0, len, h);
   if(c < 10) return false;
   double sum = 0;
   for(int i = 0; i < c; i++) sum += h[i];
   double baseA = sum / (double)c;
   if(baseA <= 0) return false;
   if(ATR_Filter_Mode == ATR_FILTER_VHFT) return (nowB[0] >= baseA * ATR_Min_Mult);
   if(ATR_Filter_Mode == ATR_FILTER_LOW_VOL) return (nowB[0] <= baseA * ATR_Low_Ratio);
   return true;
}

int CountOurPositions()
{
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(!positionInfo.SelectByIndex(i)) continue;
      if(positionInfo.Symbol() != _Symbol || positionInfo.Magic() != (long)Magic_Number) continue;
      n++;
   }
   return n;
}

// CopyBuffer(start=1,count=2): [0]=shift 2 (older), [1]=shift 1 (last closed)
bool BufRSI(double &last, double &prev)
{
   double b[2];
   if(CopyBuffer(g_rsi, 0, 1, 2, b) < 2) return false;
   prev = b[0];
   last = b[1];
   return true;
}

bool BufStoch(double &kLast, double &dLast, double &kPrev, double &dPrev)
{
   double k[2], d[2];
   if(CopyBuffer(g_stoch, 0, 1, 2, k) < 2) return false;
   if(CopyBuffer(g_stoch, 1, 1, 2, d) < 2) return false;
   kPrev = k[0];
   dPrev = d[0];
   kLast = k[1];
   dLast = d[1];
   return true;
}

bool BufCCI(double &last, double &prev)
{
   double b[2];
   if(CopyBuffer(g_cci, 0, 1, 2, b) < 2) return false;
   prev = b[0];
   last = b[1];
   return true;
}

bool RegimeOK_Long()
{
   double c[1];
   if(CopyClose(_Symbol, Signal_TF, 1, 1, c) != 1) return false;
   if(Use_EMA_Filter && g_ema != INVALID_HANDLE)
   {
      double e[1];
      if(CopyBuffer(g_ema, 0, 1, 1, e) != 1) return false;
      if(c[0] <= e[0]) return false;
   }
   if(Use_ADX_Filter && g_adx != INVALID_HANDLE)
   {
      double ax[1];
      if(CopyBuffer(g_adx, 0, 1, 1, ax) != 1) return false;
      if(ax[0] >= ADX_Max) return false;
   }
   return true;
}

bool RegimeOK_Short()
{
   double c[1];
   if(CopyClose(_Symbol, Signal_TF, 1, 1, c) != 1) return false;
   if(Use_EMA_Filter && g_ema != INVALID_HANDLE)
   {
      double e[1];
      if(CopyBuffer(g_ema, 0, 1, 1, e) != 1) return false;
      if(c[0] >= e[0]) return false;
   }
   if(Use_ADX_Filter && g_adx != INVALID_HANDLE)
   {
      double ax[1];
      if(CopyBuffer(g_adx, 0, 1, 1, ax) != 1) return false;
      if(ax[0] >= ADX_Max) return false;
   }
   return true;
}

bool SignalBuy_PRO()
{
   if(!RegimeOK_Long()) return false;
   double rLast, rPrev;
   if(!BufRSI(rLast, rPrev)) return false;
   if(rLast >= RSI_Buy_Level) return false;
   double kL, dL, kP, dP;
   if(!BufStoch(kL, dL, kP, dP)) return false;
   return (kL > dL && kP <= dP);
}

bool SignalSell_PRO()
{
   if(!RegimeOK_Short()) return false;
   double rLast, rPrev;
   if(!BufRSI(rLast, rPrev)) return false;
   if(rLast <= RSI_Sell_Level) return false;
   double kL, dL, kP, dP;
   if(!BufStoch(kL, dL, kP, dP)) return false;
   return (kL < dL && kP >= dP);
}

bool SignalBuy_TRIPLE()
{
   if(!RegimeOK_Long()) return false;
   double r1, r2, k1, d1, k2, d2, c1, c2;
   if(!BufRSI(r1, r2)) return false;
   if(r1 >= RSI_Buy_Level) return false;
   bool rsiOk = Require_RSI_Turn ? (r1 > r2) : true;
   if(!rsiOk) return false;
   if(!BufStoch(k1, d1, k2, d2)) return false;
   if(k1 > Stoch_Oversold) return false;
   bool stOk = Require_Stoch_Cross ? (k1 > d1 && k2 <= d2) : ((k1 > k2) && (k1 > d1));
   if(!stOk) return false;
   if(!BufCCI(c1, c2)) return false;
   if(c1 > CCI_Oversold) return false;
   bool cciOk = Require_CCI_Turn ? (c1 > c2) : true;
   return cciOk;
}

bool SignalSell_TRIPLE()
{
   if(!RegimeOK_Short()) return false;
   double r1, r2, k1, d1, k2, d2, c1, c2;
   if(!BufRSI(r1, r2)) return false;
   if(r1 <= RSI_Sell_Level) return false;
   bool rsiOk = Require_RSI_Turn ? (r1 < r2) : true;
   if(!rsiOk) return false;
   if(!BufStoch(k1, d1, k2, d2)) return false;
   if(k1 < Stoch_Overbought) return false;
   bool stOk = Require_Stoch_Cross ? (k1 < d1 && k2 >= d2) : ((k1 < k2) && (k1 < d1));
   if(!stOk) return false;
   if(!BufCCI(c1, c2)) return false;
   if(c1 < CCI_Overbought) return false;
   bool cciOk = Require_CCI_Turn ? (c1 < c2) : true;
   return cciOk;
}

bool SignalBuy_RSI_ONLY()
{
   if(!RegimeOK_Long()) return false;
   double r1, r2;
   if(!BufRSI(r1, r2)) return false;
   return (r1 < RSI_Buy_Level && r1 > r2);
}

bool SignalSell_RSI_ONLY()
{
   if(!RegimeOK_Short()) return false;
   double r1, r2;
   if(!BufRSI(r1, r2)) return false;
   return (r1 > RSI_Sell_Level && r1 < r2);
}

bool SignalBuy()
{
   if(Entry_Style == ENTRY_PRO) return SignalBuy_PRO();
   if(Entry_Style == ENTRY_TRIPLE) return SignalBuy_TRIPLE();
   return SignalBuy_RSI_ONLY();
}

bool SignalSell()
{
   if(Entry_Style == ENTRY_PRO) return SignalSell_PRO();
   if(Entry_Style == ENTRY_TRIPLE) return SignalSell_TRIPLE();
   return SignalSell_RSI_ONLY();
}

double ComputeLots()
{
   double dist = SL_Points * _Point;
   if(dist <= 0) return Fixed_Lot;
   double tickVal = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tickVal <= 0 || tickSize <= 0) return Fixed_Lot;

   if(Risk_Mode == RISK_FIXED_LOT)
      return MathMax(Min_Lot, MathMin(Max_Lot, Fixed_Lot));

   double base = Risk_Use_Balance ? AccountInfoDouble(ACCOUNT_BALANCE) : AccountInfoDouble(ACCOUNT_EQUITY);
   double riskMoney = 0;
   if(Risk_Mode == RISK_PERCENT) riskMoney = base * Risk_Percent / 100.0;
   else if(Risk_Mode == RISK_FIXED_DOLLAR) riskMoney = Fixed_Risk_Dollars;

   double lots = riskMoney / (dist * tickVal / tickSize);
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(step > 0) lots = MathFloor(lots / step) * step;
   return MathMax(Min_Lot, MathMin(Max_Lot, lots));
}

bool OpenBuy()
{
   double lot = ComputeLots();
   if(lot < Min_Lot) return false;
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double sl = ask - SL_Points * _Point;
   double tp = 0;
   if(Use_TakeProfit && RR > 0) tp = ask + SL_Points * RR * _Point;
   int dg = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   sl = NormalizeDouble(sl, dg);
   if(tp > 0) tp = NormalizeDouble(tp, dg);
   if(!trade.Buy(lot, _Symbol, 0, sl, tp, Trade_Comment))
   {
      Dbg("Buy fail " + IntegerToString(trade.ResultRetcode()));
      return false;
   }
   return true;
}

bool OpenSell()
{
   double lot = ComputeLots();
   if(lot < Min_Lot) return false;
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double sl = bid + SL_Points * _Point;
   double tp = 0;
   if(Use_TakeProfit && RR > 0) tp = bid - SL_Points * RR * _Point;
   int dg = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   sl = NormalizeDouble(sl, dg);
   if(tp > 0) tp = NormalizeDouble(tp, dg);
   if(!trade.Sell(lot, _Symbol, 0, sl, tp, Trade_Comment))
   {
      Dbg("Sell fail " + IntegerToString(trade.ResultRetcode()));
      return false;
   }
   return true;
}

int OnInit()
{
   trade.SetExpertMagicNumber(Magic_Number);
   trade.SetDeviationInPoints(Max_Slippage_Points);
   trade.SetTypeFilling(ORDER_FILLING_FOK);

   g_rsi = iRSI(_Symbol, Signal_TF, RSI_Period, PRICE_CLOSE);
   g_stoch = iStochastic(_Symbol, Signal_TF, Stoch_K, Stoch_D, Stoch_Slowing, MODE_SMA, STO_LOWHIGH);
   g_ema = Use_EMA_Filter ? iMA(_Symbol, EMA_TF, EMA_Period, 0, MODE_EMA, PRICE_CLOSE) : INVALID_HANDLE;
   g_adx = Use_ADX_Filter ? iADX(_Symbol, Signal_TF, ADX_Period) : INVALID_HANDLE;
   g_atr = (ATR_Filter_Mode != ATR_FILTER_OFF) ? iATR(_Symbol, Vol_TF, ATR_Period) : INVALID_HANDLE;
   g_cci = iCCI(_Symbol, Signal_TF, CCI_Period, PRICE_TYPICAL);

   if(g_rsi == INVALID_HANDLE || g_stoch == INVALID_HANDLE || g_cci == INVALID_HANDLE)
   {
      Print("OscMR_Pro: RSI/Stoch/CCI failed");
      return INIT_FAILED;
   }
   if(Use_EMA_Filter && g_ema == INVALID_HANDLE) return INIT_FAILED;
   if(Use_ADX_Filter && g_adx == INVALID_HANDLE) return INIT_FAILED;
   if(ATR_Filter_Mode != ATR_FILTER_OFF && g_atr == INVALID_HANDLE) return INIT_FAILED;

   if(SL_Points <= 0)
   {
      Print("OscMR_Pro: SL_Points must be > 0");
      return INIT_FAILED;
   }

   g_lastBar = 0;
   Dbg("Init OK Entry=" + IntegerToString(Entry_Style) + " SLpts=" + IntegerToString(SL_Points));
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   if(g_rsi != INVALID_HANDLE) IndicatorRelease(g_rsi);
   if(g_stoch != INVALID_HANDLE) IndicatorRelease(g_stoch);
   if(g_cci != INVALID_HANDLE) IndicatorRelease(g_cci);
   if(g_ema != INVALID_HANDLE) IndicatorRelease(g_ema);
   if(g_adx != INVALID_HANDLE) IndicatorRelease(g_adx);
   if(g_atr != INVALID_HANDLE) IndicatorRelease(g_atr);
}

void OnTick()
{
   UpdateTicks();

   if(!NewBar()) return;

   if(CountOurPositions() >= Max_Open_Positions) return;
   if(!IsTradingTime() || !PassSpread()) return;
   if(!PassATR() || !PassTick()) return;

   if(SignalBuy())
   {
      if(OpenBuy()) Dbg("BUY opened");
   }
   else if(SignalSell())
   {
      if(OpenSell()) Dbg("SELL opened");
   }
}
