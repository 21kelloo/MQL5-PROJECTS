//+------------------------------------------------------------------+
//|                                                 PivotLadder.mq5 |
//|                                                           Elyse |
//|  Daily pivot "ladder" breakout. Old daily turning points form    |
//|  rungs above and below price. A candle CLOSE through a rung      |
//|  (wicks don't count) opens a market trade at the next bar.       |
//|  Each rung is traded once, positions may stack in a trend,       |
//|  every trade has its own volatility stop, fixed R target and     |
//|  break-even. Optional "nearest levels" mode (LD01 reel).         |
//|  Single symbol: attach one chart per market.                     |
//+------------------------------------------------------------------+
#property copyright "Elyse"
#property version   "1.20"
#property description "Pivot Ladder - daily pivot close-through breakout, one trade per rung"

#include <Trade\Trade.mqh>
CTrade trade;

enum ELevelMode { LEVELS_LADDER = 0, LEVELS_NEAREST = 1 };
enum EStopMode  { STOP_ATR = 0, STOP_PCT = 1, STOP_CANDLE = 2 };
enum EBufUnit   { BUF_PIPS = 0, BUF_POINTS = 1, BUF_ATR = 2 };
enum ERiskMode  { RISK_PERCENT = 0, RISK_FIXED_CASH = 1, RISK_FIXED_LOT = 2 };
enum EDirMode   { DIR_BOTH = 0, DIR_LONG_ONLY = 1, DIR_SHORT_ONLY = 2 };

//==================================================================
// INPUTS
//==================================================================
input group "=== Levels (the ladder) ==="
input ELevelMode InpLevelMode    = LEVELS_LADDER; // Ladder = every rung, Nearest = only the N nearest each side
input int        InpPivotLeft    = 2;     // Pivot: days on the left that must be lower/higher
input int        InpPivotRight   = 2;     // Pivot: days on the right (confirmation delay)
input int        InpLookbackDays = 250;   // How far back to collect rungs (days)
input int        InpNearestN     = 3;     // Nearest mode: rungs kept above and below price
input double     InpMergeATR     = 0.25;  // Merge rungs closer than this x daily ATR

input group "=== Entry ==="
input ENUM_TIMEFRAMES InpSignalTF      = PERIOD_H1; // Signal candle timeframe (close through a rung)
input EDirMode        InpDir           = DIR_BOTH;  // Directions
input int             InpMaxPerBar     = 1;         // Max new trades from one signal candle
input int             InpMaxStackDir   = 4;         // Max open positions per direction (stacking cap)
input int             InpMaxNewPerDay  = 3;         // Max new trades per day (0 = no limit)
input bool            InpConsumeOnSkip = true;      // A rung crossed while blocked is also used up
input double          InpMaxSpreadATR  = 0.05;      // Max spread, fraction of daily ATR (0 = off)
input bool            InpTradeMon      = true;      // Trade Monday
input bool            InpTradeTue      = true;      // Trade Tuesday
input bool            InpTradeWed      = true;      // Trade Wednesday
input bool            InpTradeThu      = true;      // Trade Thursday
input bool            InpTradeFri      = true;      // Trade Friday

input group "=== Stop / target / break-even ==="
input EStopMode InpStopMode    = STOP_ATR; // Stop type
input int       InpATRPeriod   = 14;       // Daily ATR period
input double    InpStopATR     = 0.5;      // ATR stop: x daily ATR
input double    InpStopPct     = 1.0;      // % stop: % of entry price
input double    InpCandleBuf   = 10.0;     // Candle stop: buffer beyond the breakout candle's low/high
input EBufUnit  InpCandleBufU  = BUF_PIPS; // Candle stop: buffer unit (pips for FX, points or x daily ATR for indices)
input double    InpCandleMinATR= 0.10;     // Candle stop: minimum stop, x daily ATR (stops tiny-candle huge lots)
input double    InpCandleMaxATR= 0.0;      // Candle stop: skip the trade if the stop is wider than x daily ATR (0 = off)
input double    InpRR          = 2.0;      // Target = RR x stop (0 = no target)
input double    InpBETriggerR  = 1.0;      // Move to break-even at this profit in R (0 = off)
input double    InpBELockR     = 0.1;      // Break-even lock in R (covers spread/commission)
input double    InpMaxHoldDays = 0;        // Close after this many days (0 = off)

input group "=== Risk ==="
input ERiskMode InpRiskMode     = RISK_PERCENT; // Risk mode
input double    InpRiskPct      = 0.5;          // Risk % of equity per trade
input double    InpRiskCash     = 1000.0;       // Fixed cash risk per trade
input double    InpFixedLots    = 0.10;         // Fixed lots
input double    InpMinLotTol    = 1.5;          // Allow the min lot if it risks <= this x target risk, else skip

input group "=== General ==="
input long   InpMagic    = 880011;  // Magic number
input string InpComment  = "PL";    // Comment prefix (rung price + r= risk are appended)
input int    InpSlippage = 20;      // Max slippage (points)

input group "=== Visuals ==="
input bool  InpDrawRungs   = true;          // Draw the ladder
input bool  InpDrawTrades  = true;          // Draw entry -> exit lines
input bool  InpShowDash    = true;          // Dashboard
input color InpRungColor   = clrSilver;     // Rung colour
input color InpActiveColor = clrGold;       // Active rung colour (nearest mode)
input color InpUsedColor   = C'70,70,70';   // Used rung colour
input color InpWinColor    = clrLime;       // Winning trade colour
input color InpLossColor   = clrTomato;     // Losing trade colour

//==================================================================
// GLOBALS
//==================================================================
struct SRung { double px; datetime t; bool isHigh; };
SRung    g_r[];
int      g_n = 0;
double   g_used[];            // prices of rungs already used
int      g_nUsed = 0;

int      g_atrH = INVALID_HANDLE;
double   g_atr = 0.0;         // last closed daily ATR
double   g_point, g_tick;
int      g_digits;
datetime g_lastD1 = 0, g_lastSig = 0;
bool     g_hedging = true;
bool     g_drawOK = true;
uint     g_lastDash = 0;
string   g_lastMsg = "";

#define SLCACHE 256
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
      case 5: return InpTradeFri;
   }
   return false;
}

double MergeDist()
{
   double d = InpMergeATR * g_atr;
   return MathMax(d, g_tick);
}

bool IsUsed(double px)
{
   double tol = MathMax(MergeDist() * 0.5, g_tick);
   for(int i = 0; i < g_nUsed; i++) if(MathAbs(g_used[i] - px) < tol) return true;
   return false;
}

void MarkUsed(double px)
{
   if(IsUsed(px)) return;
   ArrayResize(g_used, g_nUsed + 1, 64);
   g_used[g_nUsed++] = px;
}

// money lost if `lots` entered at `entry` are stopped at `sl`
double LossAtStop(bool buy, double lots, double entry, double sl)
{
   if(sl <= 0.0 || lots <= 0.0) return 0.0;
   double pr = 0.0;
   if(OrderCalcProfit(buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, lots, entry, sl, pr)) return MathAbs(pr);
   double tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   if(tv <= 0.0 || g_tick <= 0.0) return 0.0;
   return MathAbs(entry - sl) / g_tick * tv * lots;
}

bool RefreshATR()
{
   double b[];
   if(CopyBuffer(g_atrH, 0, 1, 1, b) != 1) return false;
   if(b[0] <= 0.0) return false;
   g_atr = b[0];
   return true;
}

int CountPos(ENUM_POSITION_TYPE type)
{
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == type) n++;
   }
   return n;
}

int EntriesToday()
{
   datetime now = TimeCurrent();
   datetime day = now - (now % 86400);
   if(!HistorySelect(day, now + 60)) return 0;
   int n = 0;
   for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
   {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0) continue;
      if(HistoryDealGetString(d, DEAL_SYMBOL) != _Symbol) continue;
      if(HistoryDealGetInteger(d, DEAL_MAGIC) != InpMagic) continue;
      if(HistoryDealGetInteger(d, DEAL_ENTRY) == DEAL_ENTRY_IN) n++;
   }
   return n;
}

// rung price from a comment like "PL 1.23456 r=1000.00"
bool ParseRung(string cmt, double &px)
{
   string pre = InpComment + " ";
   if(StringFind(cmt, pre) != 0) return false;
   string rest = StringSubstr(cmt, StringLen(pre));
   int sp = StringFind(rest, " ");
   string num = (sp > 0) ? StringSubstr(rest, 0, sp) : rest;
   px = StringToDouble(num);
   return (px > 0.0);
}

// initial stop of a position = SL of the order that opened it
double InitialSL(ulong posId, double fallback)
{
   for(int i = 0; i < SLCACHE; i++) if(g_slId[i] == posId) return g_slPx[i];
   if(HistoryOrderSelect(posId))
   {
      double s = HistoryOrderGetDouble(posId, ORDER_SL);
      if(s > 0.0)
      {
         g_slId[g_slNext] = posId; g_slPx[g_slNext] = s;     // cache only a real read
         g_slNext = (g_slNext + 1) % SLCACHE;
         return s;
      }
   }
   return fallback;
}

//==================================================================
// LADDER
//==================================================================
void SortRungs()
{
   for(int i = 1; i < g_n; i++)
   {
      SRung k = g_r[i];
      int j = i - 1;
      while(j >= 0 && g_r[j].px > k.px) { g_r[j + 1] = g_r[j]; j--; }
      g_r[j + 1] = k;
   }
}

void BuildLadder()
{
   int L = MathMax(1, InpPivotLeft), R = MathMax(1, InpPivotRight);
   int need = InpLookbackDays + L + R + 2;
   MqlRates d[];
   ArraySetAsSeries(d, true);
   int got = CopyRates(_Symbol, PERIOD_D1, 1, need, d);     // closed days only; d[0] = yesterday
   g_n = 0;
   ArrayResize(g_r, 0, 256);
   if(got < L + R + 2) return;

   for(int i = R; i + L < got && i < InpLookbackDays; i++)
   {
      bool hi = true, lo = true;
      for(int k = 1; k <= R && (hi || lo); k++)
      {
         if(d[i - k].high >= d[i].high) hi = false;
         if(d[i - k].low  <= d[i].low)  lo = false;
      }
      for(int k = 1; k <= L && (hi || lo); k++)
      {
         if(d[i + k].high >= d[i].high) hi = false;
         if(d[i + k].low  <= d[i].low)  lo = false;
      }
      if(hi) { ArrayResize(g_r, g_n + 1, 256); g_r[g_n].px = d[i].high; g_r[g_n].t = d[i].time; g_r[g_n].isHigh = true;  g_n++; }
      if(lo) { ArrayResize(g_r, g_n + 1, 256); g_r[g_n].px = d[i].low;  g_r[g_n].t = d[i].time; g_r[g_n].isHigh = false; g_n++; }
   }
   SortRungs();

   // merge rungs that sit on top of each other - keep the most recent pivot
   double md = MergeDist();
   int w = 0;
   for(int i = 0; i < g_n; i++)
   {
      if(w > 0 && g_r[i].px - g_r[w - 1].px < md)
      {
         if(g_r[i].t > g_r[w - 1].t) g_r[w - 1] = g_r[i];
         continue;
      }
      g_r[w++] = g_r[i];
   }
   g_n = w;
   ArrayResize(g_r, g_n);
}

// in nearest mode only the N nearest unused rungs each side of `ref` are active
bool IsActive(int idx, double ref)
{
   if(IsUsed(g_r[idx].px)) return false;
   if(InpLevelMode == LEVELS_LADDER) return true;
   int rank = 0;
   if(g_r[idx].px > ref)
   {
      for(int i = 0; i < g_n; i++)
         if(g_r[i].px > ref && g_r[i].px < g_r[idx].px && !IsUsed(g_r[i].px)) rank++;
   }
   else
   {
      for(int i = 0; i < g_n; i++)
         if(g_r[i].px <= ref && g_r[i].px > g_r[idx].px && !IsUsed(g_r[i].px)) rank++;
   }
   return rank < InpNearestN;
}

void DrawLadder()
{
   if(!InpDrawRungs || !g_drawOK) return;
   ObjectsDeleteAll(0, "PL_R_");
   double ref = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   for(int i = 0; i < g_n; i++)
   {
      string n = "PL_R_" + IntegerToString(i);
      if(!ObjectCreate(0, n, OBJ_TREND, 0, g_r[i].t, g_r[i].px, g_r[i].t + 86400, g_r[i].px)) continue;
      bool used = IsUsed(g_r[i].px);
      color c = used ? InpUsedColor : ((InpLevelMode == LEVELS_NEAREST && IsActive(i, ref)) ? InpActiveColor : InpRungColor);
      ObjectSetInteger(0, n, OBJPROP_COLOR, c);
      ObjectSetInteger(0, n, OBJPROP_STYLE, used ? STYLE_DOT : STYLE_SOLID);
      ObjectSetInteger(0, n, OBJPROP_WIDTH, 1);
      ObjectSetInteger(0, n, OBJPROP_RAY_RIGHT, true);
      ObjectSetInteger(0, n, OBJPROP_BACK, true);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
      ObjectSetString(0, n, OBJPROP_TOOLTIP, (g_r[i].isHigh ? "Pivot high " : "Pivot low ") +
                      TimeToString(g_r[i].t, TIME_DATE) + "  " + DoubleToString(g_r[i].px, g_digits));
   }
}

//==================================================================
// ENTRY
//==================================================================
string StopText()
{
   if(InpStopMode == STOP_ATR) return StringFormat("%.2f x D1 ATR", InpStopATR);
   if(InpStopMode == STOP_PCT) return StringFormat("%.2f%% of price", InpStopPct);
   string u = (InpCandleBufU == BUF_PIPS) ? " pips" : (InpCandleBufU == BUF_POINTS ? " pts" : " x ATR");
   return "candle +" + DoubleToString(InpCandleBuf, 2) + u;
}

double PipSize()
{
   // FX: 1 pip = 10 points on 3/5-digit quotes (EURUSD 0.0001, GBPJPY 0.01). Other symbols: 1 pip = 1 point.
   return (g_digits == 3 || g_digits == 5) ? 10.0 * g_point : g_point;
}

double CandleBuffer()
{
   if(InpCandleBufU == BUF_PIPS)   return InpCandleBuf * PipSize();
   if(InpCandleBufU == BUF_POINTS) return InpCandleBuf * g_point;
   return InpCandleBuf * g_atr;
}

// Stop distance from `entry`. Returns 0 if the trade must be skipped.
double StopDistance(bool buy, double entry)
{
   double minD = 2.0 * (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * g_point;
   double d;
   if(InpStopMode == STOP_ATR)      d = InpStopATR * g_atr;
   else if(InpStopMode == STOP_PCT) d = InpStopPct / 100.0 * entry;
   else
   {
      // beyond the breakout (signal) candle + buffer
      double hi = iHigh(_Symbol, InpSignalTF, 1), lo = iLow(_Symbol, InpSignalTF, 1);
      if(hi <= 0.0 || lo <= 0.0) return 0.0;
      double slPx = buy ? lo - CandleBuffer() : hi + CandleBuffer();
      d = buy ? entry - slPx : slPx - entry;
      if(d <= 0.0) { g_lastMsg = "skip: price already beyond the candle stop"; return 0.0; }
      d = MathMax(d, InpCandleMinATR * g_atr);
      if(InpCandleMaxATR > 0.0 && d > InpCandleMaxATR * g_atr) { g_lastMsg = "skip: candle stop wider than max"; return 0.0; }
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

bool OpenTrade(bool buy, double rungPx)
{
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK), bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double entry = buy ? ask : bid;
   double sd = StopDistance(buy, entry);
   if(sd <= 0.0) return false;
   double sl = buy ? NormPrice(entry - sd) : NormPrice(entry + sd);
   double tp = (InpRR > 0.0) ? (buy ? NormPrice(entry + InpRR * sd) : NormPrice(entry - InpRR * sd)) : 0.0;
   double risk = 0.0;
   double lots = CalcLots(buy, entry, sl, risk);
   if(lots <= 0.0) return false;

   double margin = 0.0;
   if(OrderCalcMargin(buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, lots, entry, margin) &&
      AccountInfoDouble(ACCOUNT_MARGIN_FREE) < margin)
   { g_lastMsg = "skip: not enough margin"; return false; }

   string cmt = StringFormat("%s %s r=%.2f", InpComment, DoubleToString(rungPx, g_digits), risk);
   if(StringLen(cmt) > 31) cmt = StringSubstr(cmt, 0, 31);
   bool ok = buy ? trade.Buy(lots, _Symbol, 0.0, sl, tp, cmt) : trade.Sell(lots, _Symbol, 0.0, sl, tp, cmt);
   if(!ok || trade.ResultDeal() == 0)
   {
      Print("[PL] ", (buy ? "Buy" : "Sell"), " failed ret=", trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());
      return false;
   }
   g_lastMsg = StringFormat("%s %.2f lots, rung %s", buy ? "BUY" : "SELL", lots, DoubleToString(rungPx, g_digits));
   return true;
}

void CheckSignals()
{
   double c1 = iClose(_Symbol, InpSignalTF, 1);
   double c2 = iClose(_Symbol, InpSignalTF, 2);
   if(c1 <= 0.0 || c2 <= 0.0 || c1 == c2 || g_n == 0) return;
   bool up = (c1 > c2);

   // rungs crossed by this close, nearest to the previous close first
   int idx[];
   int m = 0;
   for(int i = 0; i < g_n; i++)
   {
      double p = g_r[i].px;
      bool crossed = up ? (c2 <= p && c1 > p) : (c2 >= p && c1 < p);
      if(!crossed || !IsActive(i, c2)) continue;
      ArrayResize(idx, m + 1, 16);
      idx[m++] = i;
   }
   if(m == 0) return;
   if(!up)   // walk downward for sells
      for(int a = 0; a < m / 2; a++) { int tmp = idx[a]; idx[a] = idx[m - 1 - a]; idx[m - 1 - a] = tmp; }

   bool dirOK = up ? (InpDir != DIR_SHORT_ONLY) : (InpDir != DIR_LONG_ONLY);
   ENUM_POSITION_TYPE same = up ? POSITION_TYPE_BUY : POSITION_TYPE_SELL;
   ENUM_POSITION_TYPE opp  = up ? POSITION_TYPE_SELL : POSITION_TYPE_BUY;
   double spread = SymbolInfoDouble(_Symbol, SYMBOL_ASK) - SymbolInfoDouble(_Symbol, SYMBOL_BID);
   bool spreadOK = (InpMaxSpreadATR <= 0.0) || (spread <= InpMaxSpreadATR * g_atr);
   bool dayOK = DayAllowed(TimeCurrent());
   bool nettingOK = g_hedging || CountPos(opp) == 0;

   int opened = 0;
   for(int j = 0; j < m; j++)
   {
      double p = g_r[idx[j]].px;
      bool blocked = !dirOK || !spreadOK || !dayOK || !nettingOK
                     || opened >= InpMaxPerBar
                     || CountPos(same) >= InpMaxStackDir
                     || (InpMaxNewPerDay > 0 && EntriesToday() >= InpMaxNewPerDay);
      if(blocked)
      {
         if(InpConsumeOnSkip) MarkUsed(p);
         continue;
      }
      MarkUsed(p);
      if(OpenTrade(up, p)) opened++;
   }
   DrawLadder();
}

//==================================================================
// MANAGEMENT: break-even and max hold
//==================================================================
int g_beCount = 0;

void MarkBE(ulong ticket, double px)
{
   g_beCount++;
   g_lastMsg = StringFormat("BE #%I64u -> %s", ticket, DoubleToString(px, g_digits));
   Print("[BE] #", ticket, " stop moved to ", DoubleToString(px, g_digits));
   if(!g_drawOK) return;
   string n = "PL_BE_" + IntegerToString((long)ticket);
   if(ObjectFind(0, n) >= 0) return;
   if(ObjectCreate(0, n, OBJ_ARROW, 0, TimeCurrent(), px))
   {
      ObjectSetInteger(0, n, OBJPROP_ARROWCODE, 4);          // small diamond
      ObjectSetInteger(0, n, OBJPROP_COLOR, clrYellow);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
      ObjectSetString(0, n, OBJPROP_TOOLTIP, "Break-even " + DoubleToString(px, g_digits));
   }
}
void Manage()
{
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID), ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double stops = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * g_point;
   double freeze = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL) * g_point;
   double half = g_tick * 0.5;
   datetime now = TimeCurrent();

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
      datetime ot = (datetime)PositionGetInteger(POSITION_TIME);

      if(InpMaxHoldDays > 0 && now - ot >= (long)(InpMaxHoldDays * 86400.0))
      {
         trade.PositionClose(t);
         continue;
      }
      if(InpBETriggerR <= 0.0) continue;

      // 1R = distance from entry to the ORIGINAL stop. If the order history can't be read,
      // derive it from the fixed target (target = RR x stop), which never moves.
      double isl = InitialSL((ulong)PositionGetInteger(POSITION_IDENTIFIER), 0.0);
      double rd  = (isl > 0.0) ? MathAbs(open - isl) : 0.0;
      if(rd < g_tick && tp > 0.0 && InpRR > 0.0) rd = MathAbs(tp - open) / InpRR;
      if(rd < g_tick) continue;
      if(buy)
      {
         double nsl = NormPrice(open + InpBELockR * rd);
         if(bid - open >= InpBETriggerR * rd && (sl == 0.0 || sl < nsl - half) &&
            nsl < bid - stops && (freeze <= 0.0 || bid - sl > freeze))
         {
            if(trade.PositionModify(t, nsl, tp)) MarkBE(t, nsl);
            else Print("[BE] #", t, " modify failed ret=", trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());
         }
      }
      else
      {
         double nsl = NormPrice(open - InpBELockR * rd);
         if(open - ask >= InpBETriggerR * rd && (sl == 0.0 || sl > nsl + half) &&
            nsl > ask + stops && (freeze <= 0.0 || sl - ask > freeze))
         {
            if(trade.PositionModify(t, nsl, tp)) MarkBE(t, nsl);
            else Print("[BE] #", t, " modify failed ret=", trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());
         }
      }
   }
}

//==================================================================
// DASHBOARD
//==================================================================
void DLabel(int row, string text, color c)
{
   string n = "PL_D_" + IntegerToString(row);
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

void UpdateDashboard()
{
   if(!InpShowDash || !g_drawOK) return;
   uint now = GetTickCount();
   if(now - g_lastDash < 1000) return;
   g_lastDash = now;

   string bg = "PL_D_BG";
   if(ObjectFind(0, bg) < 0)
   {
      ObjectCreate(0, bg, OBJ_RECTANGLE_LABEL, 0, 0, 0);
      ObjectSetInteger(0, bg, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, bg, OBJPROP_XDISTANCE, 6);
      ObjectSetInteger(0, bg, OBJPROP_YDISTANCE, 18);
      ObjectSetInteger(0, bg, OBJPROP_XSIZE, 360);
      ObjectSetInteger(0, bg, OBJPROP_YSIZE, 9 * 17 + 14);
      ObjectSetInteger(0, bg, OBJPROP_BGCOLOR, C'18,22,30');
      ObjectSetInteger(0, bg, OBJPROP_BORDER_TYPE, BORDER_FLAT);
      ObjectSetInteger(0, bg, OBJPROP_COLOR, C'60,70,90');
      ObjectSetInteger(0, bg, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, bg, OBJPROP_HIDDEN, true);
   }

   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   int above = 0, below = 0;
   double nUp = 0.0, nDn = 0.0;
   for(int i = 0; i < g_n; i++)
   {
      if(IsUsed(g_r[i].px)) continue;
      if(g_r[i].px > bid) { above++; if(nUp == 0.0 || g_r[i].px < nUp) nUp = g_r[i].px; }
      else                { below++; if(g_r[i].px > nDn) nDn = g_r[i].px; }
   }
   string risk = (InpRiskMode == RISK_PERCENT) ? StringFormat("%.2f%% equity", InpRiskPct)
               : (InpRiskMode == RISK_FIXED_CASH ? StringFormat("%.2f cash", InpRiskCash) : StringFormat("%.2f lots", InpFixedLots));

   DLabel(0, "PIVOT LADDER  |  " + _Symbol + "  " + (InpLevelMode == LEVELS_LADDER ? "Ladder" : "Nearest " + IntegerToString(InpNearestN)), clrGold);
   DLabel(1, StringFormat("Rungs free: %d above / %d below   used: %d", above, below, g_nUsed), clrWhite);
   DLabel(2, "Next up: " + (nUp > 0 ? DoubleToString(nUp, g_digits) : "-") + "   Next down: " + (nDn > 0 ? DoubleToString(nDn, g_digits) : "-"), clrSilver);
   DLabel(3, StringFormat("Daily ATR: %s   stop %s", DoubleToString(g_atr, g_digits),
          StopText()), clrSilver);
   DLabel(4, StringFormat("Open buys %d / sells %d   (cap %d per side)", CountPos(POSITION_TYPE_BUY), CountPos(POSITION_TYPE_SELL), InpMaxStackDir), clrSilver);
   DLabel(5, StringFormat("Trades today: %d / %d", EntriesToday(), InpMaxNewPerDay), clrSilver);
   DLabel(6, "Risk: " + risk + StringFormat("   target %.1fR  BE %.1fR (%d moved)", InpRR, InpBETriggerR, g_beCount), clrWhite);
   DLabel(7, "Last: " + (g_lastMsg == "" ? "-" : g_lastMsg), clrGray);
   DLabel(8, "Server " + TimeToString(TimeCurrent(), TIME_DATE | TIME_MINUTES), clrGray);
   ChartRedraw(0);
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
   double eP = 0.0; datetime eT = 0; string eC = "";
   for(int i = 0; i < HistoryDealsTotal(); i++)
   {
      ulong dd = HistoryDealGetTicket(i);
      if(dd == 0) continue;
      if(HistoryDealGetInteger(dd, DEAL_ENTRY) == DEAL_ENTRY_IN)
      {
         if(HistoryDealGetInteger(dd, DEAL_MAGIC) != InpMagic) return;
         eP = HistoryDealGetDouble(dd, DEAL_PRICE);
         eT = (datetime)HistoryDealGetInteger(dd, DEAL_TIME);
         eC = HistoryDealGetString(dd, DEAL_COMMENT);
         break;
      }
   }
   if(eT == 0) return;
   string n = "PL_T_" + IntegerToString(posId) + "_" + IntegerToString((long)d);
   if(ObjectCreate(0, n, OBJ_TREND, 0, eT, eP, xT, xPx))
   {
      ObjectSetInteger(0, n, OBJPROP_COLOR, pnl >= 0.0 ? InpWinColor : InpLossColor);
      ObjectSetInteger(0, n, OBJPROP_STYLE, STYLE_DOT);
      ObjectSetInteger(0, n, OBJPROP_WIDTH, 2);
      ObjectSetInteger(0, n, OBJPROP_RAY_RIGHT, false);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
      ObjectSetString(0, n, OBJPROP_TOOLTIP, StringFormat("%s -> %s  P/L %.2f", eC, cmt, pnl));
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
   g_hedging = (AccountInfoInteger(ACCOUNT_MARGIN_MODE) == ACCOUNT_MARGIN_MODE_RETAIL_HEDGING);
   g_drawOK  = !(MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE));

   if(InpSignalTF != PERIOD_CURRENT && PeriodSeconds(InpSignalTF) >= PeriodSeconds(PERIOD_D1))
   { Print("Signal timeframe must be below D1 (the levels are daily)."); return INIT_PARAMETERS_INCORRECT; }
   if(InpLevelMode == LEVELS_NEAREST && InpNearestN < 1)
   { Print("NearestN must be >= 1"); return INIT_PARAMETERS_INCORRECT; }

   g_atrH = iATR(_Symbol, PERIOD_D1, InpATRPeriod);
   if(g_atrH == INVALID_HANDLE) { Print("ATR handle failed"); return INIT_FAILED; }

   trade.SetExpertMagicNumber((ulong)InpMagic);
   trade.SetDeviationInPoints((ulong)InpSlippage);
   trade.SetTypeFillingBySymbol(_Symbol);

   ArrayInitialize(g_slId, 0);
   ArrayInitialize(g_slPx, 0.0);
   g_nUsed = 0;
   ArrayResize(g_used, 0, 64);

   // rebuild "used" rungs from this EA's trades (survives restarts)
   datetime now = TimeCurrent();
   if(HistorySelect((datetime)((long)now - (long)(InpLookbackDays + 10) * 86400), now + 60))
   {
      for(int i = 0; i < HistoryDealsTotal(); i++)
      {
         ulong d = HistoryDealGetTicket(i);
         if(d == 0) continue;
         if(HistoryDealGetString(d, DEAL_SYMBOL) != _Symbol) continue;
         if(HistoryDealGetInteger(d, DEAL_MAGIC) != InpMagic) continue;
         if(HistoryDealGetInteger(d, DEAL_ENTRY) != DEAL_ENTRY_IN) continue;
         double px;
         if(ParseRung(HistoryDealGetString(d, DEAL_COMMENT), px)) { ArrayResize(g_used, g_nUsed + 1, 64); g_used[g_nUsed++] = px; }
      }
   }
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol || PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      double px;
      if(ParseRung(PositionGetString(POSITION_COMMENT), px)) MarkUsed(px);
   }

   g_lastD1 = 0;
   g_lastSig = iTime(_Symbol, InpSignalTF, 0);   // never act on a candle that closed before attaching
   PrintFormat("Pivot Ladder started on %s | %s mode | pivots %d/%d over %d days | signal %s | stop %s | target %.1fR | BE %.1fR",
               _Symbol, InpLevelMode == LEVELS_LADDER ? "ladder" : "nearest", InpPivotLeft, InpPivotRight, InpLookbackDays,
               EnumToString(InpSignalTF), StopText(),
               InpRR, InpBETriggerR);
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   ObjectsDeleteAll(0, "PL_D_");
   ObjectsDeleteAll(0, "PL_R_");
   if(g_atrH != INVALID_HANDLE) IndicatorRelease(g_atrH);
}

void OnTick()
{
   // daily: refresh ATR and rebuild the ladder
   datetime d1 = iTime(_Symbol, PERIOD_D1, 0);
   if(d1 != 0 && d1 != g_lastD1)
   {
      if(RefreshATR())
      {
         g_lastD1 = d1;
         BuildLadder();
         DrawLadder();
      }
   }

   Manage();

   // signal: once per closed candle on the signal timeframe
   datetime sb = iTime(_Symbol, InpSignalTF, 0);
   if(sb != 0 && sb != g_lastSig && g_atr > 0.0)
   {
      g_lastSig = sb;
      CheckSignals();
   }
   UpdateDashboard();
}
//+------------------------------------------------------------------+
