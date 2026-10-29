//+------------------------------------------------------------------+
//|                                                   BBSqueeze.mq5 |
//|                                                           Elyse |
//|  Bollinger Band squeeze breakout:                               |
//|   1) bands pinch tighter than usual for a run of candles         |
//|   2) a candle CLOSES outside the bands (wicks don't count)       |
//|   3) close above upper = buy, below lower = sell, market order   |
//|   4) fixed stop, target = multiple of the stop                   |
//|   5) time exit if neither is hit                                 |
//|   6) one position at a time                                      |
//|  Single symbol: attach one chart per market.                     |
//+------------------------------------------------------------------+
#property copyright "Elyse"
#property version   "1.00"
#property description "BB Squeeze - squeeze then close outside the bands, fixed R target, time exit"

#include <Trade\Trade.mqh>
CTrade trade;

enum ESqzMode  { SQZ_PERCENTILE = 0,  // Band width in the lowest X% of the lookback
                 SQZ_KELTNER    = 1 };// Bollinger Bands inside the Keltner Channel (TTM style)
enum EStopMode { STOP_ATR = 0, STOP_POINTS = 1, STOP_PCT = 2, STOP_CANDLE = 3, STOP_MIDBAND = 4 };
enum EBufUnit  { BUF_PIPS = 0, BUF_POINTS = 1, BUF_ATR = 2 };
enum ERiskMode { RISK_PERCENT = 0, RISK_FIXED_CASH = 1, RISK_FIXED_LOT = 2 };
enum EDirMode  { DIR_BOTH = 0, DIR_LONG_ONLY = 1, DIR_SHORT_ONLY = 2 };

//==================================================================
// INPUTS
//==================================================================
input group "=== Bands ==="
input ENUM_TIMEFRAMES InpTF       = PERIOD_M15;  // Signal timeframe
input int             InpBBPeriod = 20;          // Bollinger period
input double          InpBBDev    = 2.0;         // Bollinger deviations

input group "=== Squeeze ==="
input ESqzMode InpSqzMode     = SQZ_PERCENTILE; // Squeeze definition
input int      InpSqzLookback = 100;            // Percentile: compare band width with the last N bars
input double   InpSqzPct      = 20.0;           // Percentile: width must be in the lowest X%
input int      InpKCPeriod    = 20;             // Keltner: EMA / ATR period
input double   InpKCMult      = 1.5;            // Keltner: ATR multiple
input int      InpSqzMinBars  = 6;              // Squeeze must last at least N candles in a row
input int      InpSqzWindow   = 3;              // Breakout must come within N candles of the squeeze

input group "=== Entry ==="
input EDirMode InpDir          = DIR_BOTH; // Directions
input int      InpStartHour    = 0;        // Trade from hour (server time)
input int      InpEndHour      = 24;       // Trade until hour (server time, 24 = end of day)
input int      InpFriCutoff    = 20;       // No new trades on Friday from this hour (24 = off)
input double   InpMaxSpreadStop= 0.20;     // Max spread as a fraction of the stop distance (0 = off)
input bool     InpTradeMon     = true;     // Trade Monday
input bool     InpTradeTue     = true;     // Trade Tuesday
input bool     InpTradeWed     = true;     // Trade Wednesday
input bool     InpTradeThu     = true;     // Trade Thursday
input bool     InpTradeFri     = true;     // Trade Friday

input group "=== Stop / target / time exit ==="
input EStopMode InpStopMode   = STOP_ATR;  // Stop type
input int       InpATRPeriod  = 14;        // ATR period (signal timeframe)
input double    InpStopATR    = 1.5;       // ATR stop: x ATR
input double    InpStopPoints = 200;       // Points stop: distance in points
input double    InpStopPct    = 0.3;       // % stop: % of entry price
input double    InpCandleBuf  = 10.0;      // Candle stop: buffer beyond the breakout candle
input EBufUnit  InpCandleBufU = BUF_PIPS;  // Candle stop: buffer unit
input double    InpMinStopATR = 0.3;       // Candle / mid-band stop: minimum stop, x ATR
input double    InpRR         = 2.0;       // Target = RR x stop (0 = no target)
input int       InpMaxBars    = 24;        // Time exit after N candles (0 = off)
input double    InpBETriggerR = 0.0;       // Break-even at this profit in R (0 = off)
input double    InpBELockR    = 0.1;       // Break-even lock in R

input group "=== Risk ==="
input ERiskMode InpRiskMode  = RISK_PERCENT; // Risk mode
input double    InpRiskPct   = 0.5;          // Risk % of equity per trade
input double    InpRiskCash  = 1000.0;       // Fixed cash risk per trade
input double    InpFixedLots = 0.10;         // Fixed lots
input double    InpMinLotTol = 1.5;          // Allow the min lot if it risks <= this x target risk, else skip

input group "=== General ==="
input long   InpMagic    = 880021;  // Magic number
input string InpComment  = "BBS";   // Comment prefix (r= risk is appended)
input int    InpSlippage = 20;      // Max slippage (points)

input group "=== Visuals ==="
input bool  InpShowBands  = true;        // Show the Bollinger Bands on the chart
input bool  InpMarkSqueeze= true;        // Mark squeeze candles
input bool  InpDrawTrades = true;        // Draw entry -> exit lines
input bool  InpShowDash   = true;        // Dashboard
input color InpSqzColor   = clrGold;     // Squeeze marker colour
input color InpWinColor   = clrLime;     // Winning trade colour
input color InpLossColor  = clrTomato;   // Losing trade colour

//==================================================================
// GLOBALS
//==================================================================
int      g_bbH = INVALID_HANDLE, g_atrH = INVALID_HANDLE, g_kcMaH = INVALID_HANDLE, g_kcAtrH = INVALID_HANDLE;
double   g_point, g_tick;
int      g_digits;
datetime g_lastBar = 0;
bool     g_drawOK = true;
uint     g_lastDash = 0;
string   g_lastMsg = "";
bool     g_sqzNow = false;
int      g_sqzRun = 0;
int      g_beCount = 0;

#define SLCACHE 64
ulong  g_slId[SLCACHE];
double g_slPx[SLCACHE];
int    g_slNext = 0;

//==================================================================
// HELPERS
//==================================================================
double NormPrice(double p)
{
   if(g_tick <= 0.0) return NormalizeDouble(p, g_digits);
   return NormalizeDouble(MathRound(p / g_tick) * g_tick, g_digits);
}

int VolDigits()
{
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   int d = 0;
   while(d < 8 && MathAbs(step * MathPow(10, d) - MathRound(step * MathPow(10, d))) > 1e-9) d++;
   return d;
}

bool DayAllowed(datetime t)
{
   MqlDateTime dt; TimeToStruct(t, dt);
   switch(dt.day_of_week)
   {
      case 1: return InpTradeMon;
      case 2: return InpTradeTue;
      case 3: return InpTradeWed;
      case 4: return InpTradeThu;
      case 5: return InpTradeFri && dt.hour < InpFriCutoff;
   }
   return false;
}

bool HourAllowed(datetime t)
{
   MqlDateTime dt; TimeToStruct(t, dt);
   if(InpStartHour <= InpEndHour) return (dt.hour >= InpStartHour && dt.hour < InpEndHour);
   return (dt.hour >= InpStartHour || dt.hour < InpEndHour);      // overnight window
}

double PipSize() { return (g_digits == 3 || g_digits == 5) ? 10.0 * g_point : g_point; }

double LossAtStop(bool buy, double lots, double entry, double sl)
{
   if(sl <= 0.0 || lots <= 0.0) return 0.0;
   double pr = 0.0;
   if(OrderCalcProfit(buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, lots, entry, sl, pr)) return MathAbs(pr);
   double tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   if(tv <= 0.0 || g_tick <= 0.0) return 0.0;
   return MathAbs(entry - sl) / g_tick * tv * lots;
}

int CountPos()
{
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      n++;
   }
   return n;
}

double Buf(int handle, int buffer, int shift)
{
   double b[];
   if(CopyBuffer(handle, buffer, shift, 1, b) != 1) return 0.0;
   return b[0];
}

double InitialSL(ulong posId)
{
   for(int i = 0; i < SLCACHE; i++) if(g_slId[i] == posId) return g_slPx[i];
   if(HistoryOrderSelect(posId))
   {
      double s = HistoryOrderGetDouble(posId, ORDER_SL);
      if(s > 0.0)
      {
         g_slId[g_slNext] = posId; g_slPx[g_slNext] = s;
         g_slNext = (g_slNext + 1) % SLCACHE;
         return s;
      }
   }
   return 0.0;
}

//==================================================================
// SQUEEZE
// sq[i] = true when bar (shift 1+i) is in a squeeze
//==================================================================
bool LoadSqueeze(int count, bool &sq[])
{
   ArrayResize(sq, count);
   ArrayInitialize(sq, false);
   double up[], lo[], mid[];
   ArraySetAsSeries(up, true); ArraySetAsSeries(lo, true); ArraySetAsSeries(mid, true);

   if(InpSqzMode == SQZ_PERCENTILE)
   {
      int need = count + InpSqzLookback;
      if(CopyBuffer(g_bbH, 1, 1, need, up)  != need) return false;
      if(CopyBuffer(g_bbH, 2, 1, need, lo)  != need) return false;
      if(CopyBuffer(g_bbH, 0, 1, need, mid) != need) return false;
      double bw[];
      ArrayResize(bw, need);
      for(int i = 0; i < need; i++) bw[i] = (mid[i] > 0.0) ? (up[i] - lo[i]) / mid[i] : 0.0;
      for(int i = 0; i < count; i++)
      {
         int below = 0;
         for(int k = i; k < i + InpSqzLookback; k++) if(bw[k] < bw[i]) below++;
         sq[i] = (100.0 * below / InpSqzLookback) <= InpSqzPct;
      }
      return true;
   }

   // Keltner: bands inside EMA +/- mult x ATR
   double ema[], atr[];
   ArraySetAsSeries(ema, true); ArraySetAsSeries(atr, true);
   if(CopyBuffer(g_bbH, 1, 1, count, up)     != count) return false;
   if(CopyBuffer(g_bbH, 2, 1, count, lo)     != count) return false;
   if(CopyBuffer(g_kcMaH, 0, 1, count, ema)  != count) return false;
   if(CopyBuffer(g_kcAtrH, 0, 1, count, atr) != count) return false;
   for(int i = 0; i < count; i++)
      sq[i] = (up[i] < ema[i] + InpKCMult * atr[i]) && (lo[i] > ema[i] - InpKCMult * atr[i]);
   return true;
}

// Valid if a run of >= MinBars squeeze candles ended within Window candles before the breakout candle.
bool SqueezeBeforeBreakout(int &runLen)
{
   runLen = 0;
   int count = InpSqzWindow + InpSqzMinBars + 2;
   bool sq[];
   if(!LoadSqueeze(count, sq)) return false;
   // sq[0] = breakout candle (shift 1); look at shifts 2 .. 1+Window for the end of a squeeze run
   for(int j = 1; j <= InpSqzWindow && j < count; j++)
   {
      if(!sq[j]) continue;
      int run = 0;
      for(int k = j; k < count && sq[k]; k++) run++;
      runLen = run;
      return run >= InpSqzMinBars;
   }
   return false;
}

void MarkSqueezeBar()
{
   if(!InpMarkSqueeze || !g_drawOK) return;
   bool sq[];
   if(!LoadSqueeze(1, sq) || !sq[0]) return;
   datetime t = iTime(_Symbol, InpTF, 1);
   string n = "BBS_Q_" + IntegerToString((long)t);
   if(ObjectFind(0, n) >= 0) return;
   double mid = Buf(g_bbH, 0, 1);
   if(mid <= 0.0) return;
   if(ObjectCreate(0, n, OBJ_ARROW, 0, t, mid))
   {
      ObjectSetInteger(0, n, OBJPROP_ARROWCODE, 159);   // small dot on the middle band
      ObjectSetInteger(0, n, OBJPROP_COLOR, InpSqzColor);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
   }
}

//==================================================================
// ENTRY
//==================================================================
double CandleBuffer(double atr)
{
   if(InpCandleBufU == BUF_PIPS)   return InpCandleBuf * PipSize();
   if(InpCandleBufU == BUF_POINTS) return InpCandleBuf * g_point;
   return InpCandleBuf * atr;
}

// stop distance from entry, 0 = skip
double StopDistance(bool buy, double entry, double atr)
{
   double minD = 2.0 * (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * g_point;
   double d = 0.0;
   switch(InpStopMode)
   {
      case STOP_ATR:    d = InpStopATR * atr; break;
      case STOP_POINTS: d = InpStopPoints * g_point; break;
      case STOP_PCT:    d = InpStopPct / 100.0 * entry; break;
      case STOP_CANDLE:
      {
         double hi = iHigh(_Symbol, InpTF, 1), lo = iLow(_Symbol, InpTF, 1);
         if(hi <= 0.0 || lo <= 0.0) return 0.0;
         double px = buy ? lo - CandleBuffer(atr) : hi + CandleBuffer(atr);
         d = buy ? entry - px : px - entry;
         if(d <= 0.0) { g_lastMsg = "skip: price beyond the candle stop"; return 0.0; }
         d = MathMax(d, InpMinStopATR * atr);
         break;
      }
      case STOP_MIDBAND:
      {
         double mid = Buf(g_bbH, 0, 1);
         if(mid <= 0.0) return 0.0;
         d = buy ? entry - mid : mid - entry;
         if(d <= 0.0) { g_lastMsg = "skip: price back through the middle band"; return 0.0; }
         d = MathMax(d, InpMinStopATR * atr);
         break;
      }
   }
   return MathMax(d, minD);
}

double CalcLots(bool buy, double entry, double sl, double &riskMoney)
{
   double minV = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxV = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(step <= 0.0) step = 0.01;
   double lots;
   if(InpRiskMode == RISK_FIXED_LOT)
      lots = InpFixedLots;
   else
   {
      double target = (InpRiskMode == RISK_PERCENT) ? AccountInfoDouble(ACCOUNT_EQUITY) * InpRiskPct / 100.0 : InpRiskCash;
      double perLot = LossAtStop(buy, 1.0, entry, sl);
      if(perLot <= 0.0 || target <= 0.0) return 0.0;
      lots = MathFloor(target / perLot / step + 1e-7) * step;
      if(lots < minV)
      {
         if(perLot * minV <= target * InpMinLotTol) lots = minV;
         else { g_lastMsg = "skip: min lot risks too much"; return 0.0; }
      }
   }
   if(maxV > 0.0 && lots > maxV) lots = maxV;
   lots = MathFloor(lots / step + 1e-7) * step;
   if(lots < minV) lots = minV;
   lots = NormalizeDouble(lots, VolDigits());
   riskMoney = LossAtStop(buy, lots, entry, sl);
   return lots;
}

void CheckSignal()
{
   double up1 = Buf(g_bbH, 1, 1), lo1 = Buf(g_bbH, 2, 1);
   double up2 = Buf(g_bbH, 1, 2), lo2 = Buf(g_bbH, 2, 2);
   double c1 = iClose(_Symbol, InpTF, 1), c2 = iClose(_Symbol, InpTF, 2);
   if(up1 <= 0.0 || lo1 <= 0.0 || up2 <= 0.0 || lo2 <= 0.0 || c1 <= 0.0 || c2 <= 0.0) return;

   // the FIRST close outside the bands (previous close was inside)
   bool buy  = (c1 > up1) && (c2 <= up2);
   bool sell = (c1 < lo1) && (c2 >= lo2);
   if(!buy && !sell) return;
   if(buy  && InpDir == DIR_SHORT_ONLY) return;
   if(sell && InpDir == DIR_LONG_ONLY)  return;

   int run = 0;
   if(!SqueezeBeforeBreakout(run)) return;

   datetime now = TimeCurrent();
   if(!DayAllowed(now) || !HourAllowed(now)) { g_lastMsg = "signal outside trading hours"; return; }
   if(CountPos() > 0) { g_lastMsg = "signal skipped: position already open"; return; }

   double atr = Buf(g_atrH, 0, 1);
   if(atr <= 0.0) return;
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK), bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double entry = buy ? ask : bid;
   double sd = StopDistance(buy, entry, atr);
   if(sd <= 0.0) return;
   if(InpMaxSpreadStop > 0.0 && (ask - bid) > InpMaxSpreadStop * sd) { g_lastMsg = "skip: spread too wide"; return; }

   double sl = buy ? NormPrice(entry - sd) : NormPrice(entry + sd);
   double tp = (InpRR > 0.0) ? (buy ? NormPrice(entry + InpRR * sd) : NormPrice(entry - InpRR * sd)) : 0.0;
   double risk = 0.0;
   double lots = CalcLots(buy, entry, sl, risk);
   if(lots <= 0.0) return;

   double margin = 0.0;
   if(OrderCalcMargin(buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, lots, entry, margin) &&
      AccountInfoDouble(ACCOUNT_MARGIN_FREE) < margin)
   { g_lastMsg = "skip: not enough margin"; return; }

   string cmt = StringFormat("%s r=%.2f", InpComment, risk);
   bool ok = buy ? trade.Buy(lots, _Symbol, 0.0, sl, tp, cmt) : trade.Sell(lots, _Symbol, 0.0, sl, tp, cmt);
   if(!ok || trade.ResultDeal() == 0)
   {
      Print("[BBS] ", (buy ? "Buy" : "Sell"), " failed ret=", trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());
      return;
   }
   g_lastMsg = StringFormat("%s %.2f lots after a %d-candle squeeze", buy ? "BUY" : "SELL", lots, run);
}

//==================================================================
// MANAGEMENT: time exit + optional break-even
//==================================================================
void ManageTime()
{
   if(InpMaxBars <= 0) return;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      datetime ot = (datetime)PositionGetInteger(POSITION_TIME);
      int bars = iBarShift(_Symbol, InpTF, ot, false);    // closed candles since the entry candle opened
      if(bars >= InpMaxBars)
      {
         if(trade.PositionClose(t)) g_lastMsg = StringFormat("time exit after %d candles", bars);
         else Print("[BBS] time exit failed ret=", trade.ResultRetcode());
      }
   }
}

void ManageBE()
{
   if(InpBETriggerR <= 0.0) return;
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID), ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double stops = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * g_point;
   double half = g_tick * 0.5;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      bool   buy  = ((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      double open = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl   = PositionGetDouble(POSITION_SL);
      double tp   = PositionGetDouble(POSITION_TP);
      double isl  = InitialSL((ulong)PositionGetInteger(POSITION_IDENTIFIER));
      double rd   = (isl > 0.0) ? MathAbs(open - isl) : 0.0;
      if(rd < g_tick && tp > 0.0 && InpRR > 0.0) rd = MathAbs(tp - open) / InpRR;
      if(rd < g_tick) continue;
      double nsl = buy ? NormPrice(open + InpBELockR * rd) : NormPrice(open - InpBELockR * rd);
      bool trig = buy ? (bid - open >= InpBETriggerR * rd) : (open - ask >= InpBETriggerR * rd);
      bool need = buy ? (sl < nsl - half) : (sl == 0.0 || sl > nsl + half);
      bool legal = buy ? (nsl < bid - stops) : (nsl > ask + stops);
      if(trig && need && legal)
      {
         if(trade.PositionModify(t, nsl, tp)) { g_beCount++; g_lastMsg = "break-even set"; }
         else Print("[BBS] BE modify failed ret=", trade.ResultRetcode());
      }
   }
}

//==================================================================
// DASHBOARD
//==================================================================
void DLabel(int row, string text, color c)
{
   string n = "BBS_D_" + IntegerToString(row);
   if(ObjectFind(0, n) < 0)
   {
      ObjectCreate(0, n, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, n, OBJPROP_XDISTANCE, 16);
      ObjectSetInteger(0, n, OBJPROP_YDISTANCE, 26 + row * 17);
      ObjectSetString(0, n, OBJPROP_FONT, "Consolas");
      ObjectSetInteger(0, n, OBJPROP_FONTSIZE, 9);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
   }
   ObjectSetString(0, n, OBJPROP_TEXT, text);
   ObjectSetInteger(0, n, OBJPROP_COLOR, c);
}

string StopText()
{
   switch(InpStopMode)
   {
      case STOP_ATR:     return StringFormat("%.2f x ATR", InpStopATR);
      case STOP_POINTS:  return StringFormat("%.0f points", InpStopPoints);
      case STOP_PCT:     return StringFormat("%.2f%% of price", InpStopPct);
      case STOP_CANDLE:  return "candle + " + DoubleToString(InpCandleBuf, 2) +
                                (InpCandleBufU == BUF_PIPS ? " pips" : (InpCandleBufU == BUF_POINTS ? " pts" : " x ATR"));
      case STOP_MIDBAND: return "middle band";
   }
   return "?";
}

void UpdateDashboard()
{
   if(!InpShowDash || !g_drawOK) return;
   uint now = GetTickCount();
   if(now - g_lastDash < 1000) return;
   g_lastDash = now;

   string bg = "BBS_D_BG";
   if(ObjectFind(0, bg) < 0)
   {
      ObjectCreate(0, bg, OBJ_RECTANGLE_LABEL, 0, 0, 0);
      ObjectSetInteger(0, bg, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, bg, OBJPROP_XDISTANCE, 6);
      ObjectSetInteger(0, bg, OBJPROP_YDISTANCE, 18);
      ObjectSetInteger(0, bg, OBJPROP_XSIZE, 360);
      ObjectSetInteger(0, bg, OBJPROP_YSIZE, 8 * 17 + 14);
      ObjectSetInteger(0, bg, OBJPROP_BGCOLOR, C'18,22,30');
      ObjectSetInteger(0, bg, OBJPROP_BORDER_TYPE, BORDER_FLAT);
      ObjectSetInteger(0, bg, OBJPROP_COLOR, C'60,70,90');
      ObjectSetInteger(0, bg, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, bg, OBJPROP_HIDDEN, true);
   }
   string risk = (InpRiskMode == RISK_PERCENT) ? StringFormat("%.2f%% equity", InpRiskPct)
               : (InpRiskMode == RISK_FIXED_CASH ? StringFormat("%.2f cash", InpRiskCash) : StringFormat("%.2f lots", InpFixedLots));
   DLabel(0, "BB SQUEEZE  |  " + _Symbol + "  " + EnumToString(InpTF), clrGold);
   DLabel(1, StringFormat("Bands %d / %.1f   squeeze: %s", InpBBPeriod, InpBBDev,
          InpSqzMode == SQZ_PERCENTILE ? StringFormat("lowest %.0f%% of %d", InpSqzPct, InpSqzLookback)
                                       : StringFormat("inside KC %.1f", InpKCMult)), clrWhite);
   DLabel(2, StringFormat("Now: %s  (run %d candles, need %d)", g_sqzNow ? "SQUEEZE" : "normal", g_sqzRun, InpSqzMinBars),
          g_sqzNow ? clrGold : clrSilver);
   DLabel(3, "Stop: " + StopText() + (InpRR > 0.0 ? StringFormat("   target %.1fR", InpRR) : "   no target"), clrSilver);
   DLabel(4, InpMaxBars > 0 ? StringFormat("Time exit: %d candles", InpMaxBars) : "Time exit: off", clrSilver);
   DLabel(5, "Risk: " + risk + StringFormat("   open: %d", CountPos()), clrWhite);
   DLabel(6, "Last: " + (g_lastMsg == "" ? "-" : g_lastMsg), clrGray);
   DLabel(7, "Server " + TimeToString(TimeCurrent(), TIME_DATE | TIME_MINUTES), clrGray);
   ChartRedraw(0);
}

void UpdateSqueezeState()
{
   bool sq[];
   int count = MathMax(InpSqzMinBars + 2, 10);
   g_sqzNow = false; g_sqzRun = 0;
   if(!LoadSqueeze(count, sq)) return;
   g_sqzNow = sq[0];
   for(int k = 0; k < count && sq[k]; k++) g_sqzRun++;
}

//==================================================================
// TRADE DRAWING
//==================================================================
void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &request, const MqlTradeResult &result)
{
   if(!InpDrawTrades || !g_drawOK) return;
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD) return;
   ulong d = trans.deal;
   if(d == 0 || !HistoryDealSelect(d)) return;
   if(HistoryDealGetString(d, DEAL_SYMBOL) != _Symbol) return;
   if(HistoryDealGetInteger(d, DEAL_ENTRY) != DEAL_ENTRY_OUT) return;
   long     posId = HistoryDealGetInteger(d, DEAL_POSITION_ID);
   double   xPx   = HistoryDealGetDouble(d, DEAL_PRICE);
   datetime xT    = (datetime)HistoryDealGetInteger(d, DEAL_TIME);
   double   pnl   = HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_COMMISSION) + HistoryDealGetDouble(d, DEAL_SWAP);
   string   cmt   = HistoryDealGetString(d, DEAL_COMMENT);
   if(!HistorySelectByPosition(posId)) return;
   double eP = 0.0; datetime eT = 0;
   for(int i = 0; i < HistoryDealsTotal(); i++)
   {
      ulong dd = HistoryDealGetTicket(i);
      if(dd == 0) continue;
      if(HistoryDealGetInteger(dd, DEAL_ENTRY) == DEAL_ENTRY_IN)
      {
         if(HistoryDealGetInteger(dd, DEAL_MAGIC) != InpMagic) return;
         eP = HistoryDealGetDouble(dd, DEAL_PRICE);
         eT = (datetime)HistoryDealGetInteger(dd, DEAL_TIME);
         break;
      }
   }
   if(eT == 0) return;
   string n = "BBS_T_" + IntegerToString(posId) + "_" + IntegerToString((long)d);
   if(ObjectCreate(0, n, OBJ_TREND, 0, eT, eP, xT, xPx))
   {
      ObjectSetInteger(0, n, OBJPROP_COLOR, pnl >= 0.0 ? InpWinColor : InpLossColor);
      ObjectSetInteger(0, n, OBJPROP_STYLE, STYLE_DOT);
      ObjectSetInteger(0, n, OBJPROP_WIDTH, 2);
      ObjectSetInteger(0, n, OBJPROP_RAY_RIGHT, false);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
      ObjectSetString(0, n, OBJPROP_TOOLTIP, StringFormat("%s  P/L %.2f", cmt, pnl));
   }
}

//==================================================================
// INIT / DEINIT / TICK
//==================================================================
int OnInit()
{
   ChartSetInteger(0, CHART_SHOW_GRID, false);

   g_point  = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   g_tick   = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(g_tick <= 0.0) g_tick = g_point;
   g_digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   g_drawOK = !(MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE));

   if(InpBBPeriod < 2 || InpBBDev <= 0.0 || InpSqzMinBars < 1 || InpSqzWindow < 1 ||
      InpSqzLookback < 10 || InpSqzPct <= 0.0 || InpSqzPct > 100.0 || InpKCPeriod < 2 || InpKCMult <= 0.0)
   { Print("A band / squeeze input is out of range."); return INIT_PARAMETERS_INCORRECT; }
   if(InpRR <= 0.0 && InpMaxBars <= 0)
      Print("NOTE: no target and no time exit - trades close only at the stop.");

   g_bbH  = iBands(_Symbol, InpTF, InpBBPeriod, 0, InpBBDev, PRICE_CLOSE);
   g_atrH = iATR(_Symbol, InpTF, InpATRPeriod);
   if(g_bbH == INVALID_HANDLE || g_atrH == INVALID_HANDLE) { Print("Indicator handles failed"); return INIT_FAILED; }
   if(InpSqzMode == SQZ_KELTNER)
   {
      g_kcMaH  = iMA(_Symbol, InpTF, InpKCPeriod, 0, MODE_EMA, PRICE_CLOSE);
      g_kcAtrH = iATR(_Symbol, InpTF, InpKCPeriod);
      if(g_kcMaH == INVALID_HANDLE || g_kcAtrH == INVALID_HANDLE) { Print("Keltner handles failed"); return INIT_FAILED; }
   }
   if(InpShowBands && !MQLInfoInteger(MQL_TESTER) && (InpTF == PERIOD_CURRENT || (ENUM_TIMEFRAMES)Period() == InpTF))
      ChartIndicatorAdd(0, 0, g_bbH);

   trade.SetExpertMagicNumber((ulong)InpMagic);
   trade.SetDeviationInPoints((ulong)InpSlippage);
   trade.SetTypeFillingBySymbol(_Symbol);
   ArrayInitialize(g_slId, 0);
   ArrayInitialize(g_slPx, 0.0);

   g_lastBar = iTime(_Symbol, InpTF, 0);   // never act on a candle that closed before attaching
   PrintFormat("BB Squeeze started on %s %s | bands %d/%.1f | squeeze %s, >= %d candles | stop %s | target %s | time exit %d",
               _Symbol, EnumToString(InpTF), InpBBPeriod, InpBBDev,
               InpSqzMode == SQZ_PERCENTILE ? StringFormat("lowest %.0f%% of %d", InpSqzPct, InpSqzLookback) : "inside Keltner",
               InpSqzMinBars, StopText(), InpRR > 0.0 ? StringFormat("%.1fR", InpRR) : "none", InpMaxBars);
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   ObjectsDeleteAll(0, "BBS_D_");
   if(g_bbH    != INVALID_HANDLE) IndicatorRelease(g_bbH);
   if(g_atrH   != INVALID_HANDLE) IndicatorRelease(g_atrH);
   if(g_kcMaH  != INVALID_HANDLE) IndicatorRelease(g_kcMaH);
   if(g_kcAtrH != INVALID_HANDLE) IndicatorRelease(g_kcAtrH);
}

void OnTick()
{
   ManageBE();

   datetime b0 = iTime(_Symbol, InpTF, 0);
   if(b0 != 0 && b0 != g_lastBar)
   {
      g_lastBar = b0;
      ManageTime();          // time exit first, so a new signal on the same candle can be taken
      MarkSqueezeBar();
      UpdateSqueezeState();
      CheckSignal();
   }
   UpdateDashboard();
}
//+------------------------------------------------------------------+
