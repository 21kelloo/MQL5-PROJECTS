//+------------------------------------------------------------------+
//| CE50_NQ.mq5                                                       |
//| v1.00 -- "CE 50% model" on Nasdaq (USTEC / NAS100), standalone    |
//|                                                                    |
//| Rules (coded exactly as tested in research/nq_ce50, Nov 2026):    |
//|  1. Range   = high and low of the M1 bars 8:30-9:29 New York.     |
//|  2. Midpoint= 50% of that range.                                   |
//|  3. Signal  = the first 3-minute candle after 9:30 (M1 bars        |
//|               9:30, 9:31, 9:32). Close above the midpoint -> BUY, |
//|               below -> SELL, exactly on it -> no trade.            |
//|  4. Entry   = market, at the start of 9:33 New York. 1 trade/day. |
//|  5. Stop    = other side of the range (range low for buys, range  |
//|               high for sells). 1R = entry to this stop.           |
//|  6. Trail   = to each 15-minute swing confirmed after entry:      |
//|               a swing low is an M15 bar whose low is below the    |
//|               lows of the N bars on each side (N = swing width,   |
//|               default 1). Known once the N bars after it closed.  |
//|               The stop only ever moves in the trade's favour.     |
//|  7. Exit    = 16:00 New York (or the stop).                        |
//|                                                                    |
//| Works on any chart timeframe: it reads M1 and M15 bars itself.     |
//| Time is converted to New York from the server clock inputs        |
//| (Vantage: GMT+2 winter, US daylight saving = New York + 7 h).      |
//| BrightFunded / other servers: set their winter GMT offset and     |
//| DST rule, then check the "New York" time on the panel.             |
//|                                                                    |
//| Backtest: USTEC, any timeframe, "Every tick based on real ticks". |
//| Research reference (Dukascopy bid/ask, 2021-2026): about 34%     |
//| winners, PF ~1.18, ~+26R/year, max DD ~27R.                        |
//+------------------------------------------------------------------+
#property copyright "Elyse"
#property version   "1.00"
#property description "CE 50% model: 8:30-9:30 NY range midpoint, first 3-min candle after 9:30, stop other side, M15 swing trail, exit 16:00 NY"

#include <Trade\Trade.mqh>

enum ERiskMode { RISK_PERCENT = 0,  // % of equity per trade
                 RISK_CASH    = 1,  // Fixed cash per trade
                 RISK_LOT     = 2   // Fixed lot per trade
               };
enum EServerDST{ SDST_US = 0,       // Server follows US daylight saving (GMT+2/+3)
                 SDST_EU = 1,       // Server follows EU daylight saving
                 SDST_NONE = 2      // Server has no daylight saving
               };
enum EDir      { DIR_BOTH = 0,      // Long and short
                 DIR_LONG = 1,      // Long only
                 DIR_SHORT = 2      // Short only
               };

//--------------------------------------------------------------------
input group "========== CE 50% MODEL (NASDAQ) =========="
input string InpCE_Symbol      = "USTEC";     // Symbol
input EDir   InpCE_Dir         = DIR_BOTH;    // Directions
input string InpCE_RangeStart  = "08:30";     // Range start (New York)
input string InpCE_RangeEnd    = "09:30";     // Range end (New York) = signal candle start
input int    InpCE_SignalMin   = 3;           // Signal candle length (minutes)
input string InpCE_ExitNY      = "16:00";     // Time exit (New York)
input int    InpCE_SwingWidth  = 1;           // M15 swing width for the trail (bars each side; 0 = no trail)
input int    InpCE_MinRangeBars= 50;          // Skip the day if the range has fewer M1 bars than this
input int    InpCE_WindowMin   = 3;           // Minutes after the signal to keep trying the entry
input int    InpCE_MaxSpreadPts= 0;           // Skip the entry if the spread is above this (points; 0 = off)
input long   InpCE_Magic       = 880050;

input group "========== SERVER CLOCK =========="
input EServerDST InpServerDST  = SDST_US;     // Broker server daylight-saving rule
input int        InpServerGMT  = 2;           // Server GMT offset in winter

input group "========== RISK =========="
input ERiskMode InpRiskMode    = RISK_PERCENT;// Risk mode
input double InpRiskPct        = 0.5;         // % mode: risk per trade (of equity)
input double InpRiskCash       = 100.0;       // Cash mode: risk per trade
input double InpFixedLot       = 0.10;        // Lot mode: lots per trade
input double InpMaxRiskTradePct= 0.0;         // Skip a trade risking more than this % (0 = off; the minimum lot can force more)
input double InpCE_RiskMult    = 1.0;         // Risk multiplier
input int    InpSlippagePts    = 30;          // Max slippage (points)

input group "========== VISUALS =========="
input bool   InpDraw           = true;        // Draw range, midpoint, signal, stops, trail and exits (live + visual test)
input bool   InpShowPanel      = true;        // Dashboard
input bool   InpDarkChart      = true;        // Dark chart colours
input bool   InpVerbose        = false;       // Print every decision

//--------------------------------------------------------------------
CTrade   g_tCE;
bool     g_tester = false, g_visual = false, g_draw = false, g_panel = false;
string   g_sym = "";
int      g_rStart = 510, g_rEnd = 570, g_exit = 960;
long     g_doneDay = -1;
int      g_tries = 0;
string   g_status = "waiting for the 8:30-9:30 New York range";
string   g_rangeTxt = "";
datetime g_lastM15 = 0;
long     g_offHour = -1;
int      g_offSec = 0;
datetime g_lastPanel = 0;
const string PFX = "CE_";

struct STrail { ulong ticket; double want; double lastSL; datetime lastSLTime; bool trailed; };
STrail g_tr[];

struct SStats { int n, w, streak, maxStreak; double sumR, gw, gl, peak, dd; };
SStats g_st[1];

//+------------------------------------------------------------------+
//| time                                                             |
//+------------------------------------------------------------------+
int ParseHHMM(const string s)
{
   string t = s; StringTrimLeft(t); StringTrimRight(t);
   string p[];
   if(StringSplit(t, ':', p) != 2) return -1;
   int h = (int)StringToInteger(p[0]), m = (int)StringToInteger(p[1]);
   if(h < 0 || h > 23 || m < 0 || m > 59) return -1;
   return h * 60 + m;
}
datetime MakeDate(const int y, const int mo, const int d) { MqlDateTime s; ZeroMemory(s); s.year = y; s.mon = mo; s.day = d; return StructToTime(s); }
int DOW(const datetime t) { MqlDateTime s; TimeToStruct(t, s); return s.day_of_week; }
datetime NthSunday(const int y, const int mo, const int n) { datetime f = MakeDate(y, mo, 1); return MakeDate(y, mo, 1 + (7 - DOW(f)) % 7 + 7 * (n - 1)); }
datetime LastSunday(const int y, const int mo)
{
   datetime nf = (mo == 12) ? MakeDate(y + 1, 1, 1) : MakeDate(y, mo + 1, 1);
   datetime last = nf - 86400;
   return last - DOW(last) * 86400;
}
bool USDST(const datetime utc) { MqlDateTime s; TimeToStruct(utc, s); return utc >= NthSunday(s.year, 3, 2) + 7 * 3600 && utc < NthSunday(s.year, 11, 1) + 6 * 3600; }
bool EUDST(const datetime utc) { MqlDateTime s; TimeToStruct(utc, s); return utc >= LastSunday(s.year, 3) + 3600 && utc < LastSunday(s.year, 10) + 3600; }
// seconds to ADD to server time to get New York time (cached per server hour)
int NYOffset(const datetime srv)
{
   long hk = (long)srv / 3600;
   if(hk == g_offHour) return g_offSec;
   datetime approx = srv - InpServerGMT * 3600;
   int srvDst = (InpServerDST == SDST_US) ? (USDST(approx) ? 1 : 0) : (InpServerDST == SDST_EU) ? (EUDST(approx) ? 1 : 0) : 0;
   datetime utc = srv - (InpServerGMT + srvDst) * 3600;
   int ny = -5 + (USDST(utc) ? 1 : 0);
   g_offHour = hk; g_offSec = (ny - InpServerGMT - srvDst) * 3600;
   return g_offSec;
}
datetime ToNY(const datetime srv) { return srv + NYOffset(srv); }
int  TOD(const datetime t) { return (int)(((long)t % 86400) / 60); }
// server time of a New York clock time (minutes after midnight) on the New York day of srvRef
datetime SrvAtNY(const datetime srvRef, const int nyMin)
{
   datetime ny = ToNY(srvRef);
   return (datetime)((long)srvRef - (long)ny % 86400 + (long)nyMin * 60);
}
void VLog(const string m) { if(InpVerbose) Print(m); }

//+------------------------------------------------------------------+
//| symbol / risk helpers                                            |
//+------------------------------------------------------------------+
double SymPt(const string s)  { return SymbolInfoDouble(s, SYMBOL_POINT); }
int    SymDg(const string s)  { return (int)SymbolInfoInteger(s, SYMBOL_DIGITS); }
double SymAsk(const string s) { return SymbolInfoDouble(s, SYMBOL_ASK); }
double SymBid(const string s) { return SymbolInfoDouble(s, SYMBOL_BID); }
double MinDist(const string s)
{
   long lvl = MathMax(SymbolInfoInteger(s, SYMBOL_TRADE_STOPS_LEVEL), SymbolInfoInteger(s, SYMBOL_TRADE_FREEZE_LEVEL));
   return (double)lvl * SymPt(s);
}
double NormP(const string s, const double p)
{
   double ts = SymbolInfoDouble(s, SYMBOL_TRADE_TICK_SIZE);
   if(ts <= 0.0) ts = SymPt(s);
   return NormalizeDouble(MathRound(p / ts) * ts, SymDg(s));
}
double LossMoney(const string s, const bool isBuy, const double lots, const double entry, const double sl)
{
   if(sl <= 0.0 || (isBuy && sl >= entry) || (!isBuy && sl <= entry)) return 0.0;
   double pr = 0.0;
   if(OrderCalcProfit(isBuy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, s, lots, entry, sl, pr)) return MathAbs(pr);
   double tv = SymbolInfoDouble(s, SYMBOL_TRADE_TICK_VALUE), ts = SymbolInfoDouble(s, SYMBOL_TRADE_TICK_SIZE);
   if(tv <= 0.0 || ts <= 0.0) return 0.0;
   return MathAbs(entry - sl) / ts * tv * lots;
}
double CalcLots(const string s, const bool isBuy, const double entry, const double sl, const double mult, const string tag, double &riskMoney)
{
   riskMoney = 0.0;
   if(mult <= 0.0) { VLog(tag + ": risk multiplier is 0 - no trade"); return 0.0; }
   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   double perLot = LossMoney(s, isBuy, 1.0, entry, sl);
   if(perLot <= 0.0 || eq <= 0.0) return 0.0;
   double mn = SymbolInfoDouble(s, SYMBOL_VOLUME_MIN), mx = SymbolInfoDouble(s, SYMBOL_VOLUME_MAX);
   double st = SymbolInfoDouble(s, SYMBOL_VOLUME_STEP);
   if(st <= 0.0) st = 0.01;
   int vd = (int)MathMax(0, MathCeil(-MathLog10(st) - 1e-9));
   double lots;
   if(InpRiskMode == RISK_LOT) lots = MathFloor(InpFixedLot * mult / st + 1e-9) * st;
   else
   {
      double target = ((InpRiskMode == RISK_PERCENT) ? eq * InpRiskPct / 100.0 : InpRiskCash) * mult;
      if(target <= 0.0) return 0.0;
      lots = MathFloor(target / perLot / st + 1e-9) * st;
   }
   if(lots < mn) lots = mn;
   if(lots > mx) lots = mx;
   lots = NormalizeDouble(lots, vd);
   riskMoney = lots * perLot;
   if(InpMaxRiskTradePct > 0.0 && riskMoney / eq * 100.0 > InpMaxRiskTradePct + 1e-9)
   {
      PrintFormat("[%s] trade skipped: %.2f lots would risk %.2f%% (cap %.2f%%)", tag, lots, riskMoney / eq * 100.0, InpMaxRiskTradePct);
      riskMoney = 0.0; return 0.0;
   }
   return lots;
}
int CountPos(const string s, const long magic)
{
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk != 0 && PositionGetInteger(POSITION_MAGIC) == magic && PositionGetString(POSITION_SYMBOL) == s) n++;
   }
   return n;
}
// was a trade already opened on this New York day (open now, or opened and closed)?
bool OpenedToday(const string s, const long magic, const long nyDay)
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || PositionGetInteger(POSITION_MAGIC) != magic || PositionGetString(POSITION_SYMBOL) != s) continue;
      if((long)ToNY((datetime)PositionGetInteger(POSITION_TIME)) / 86400 == nyDay) return true;
   }
   datetime now = TimeCurrent();
   if(HistorySelect(now - 2 * 86400, now + 60))
   {
      for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
      {
         ulong d = HistoryDealGetTicket(i);
         if(d == 0 || HistoryDealGetInteger(d, DEAL_MAGIC) != magic || HistoryDealGetString(d, DEAL_SYMBOL) != s) continue;
         if(HistoryDealGetInteger(d, DEAL_ENTRY) != DEAL_ENTRY_IN) continue;
         if((long)ToNY((datetime)HistoryDealGetInteger(d, DEAL_TIME)) / 86400 == nyDay) return true;
      }
   }
   return false;
}

//+------------------------------------------------------------------+
//| drawing                                                          |
//+------------------------------------------------------------------+
#define CLR_LONG   C'38,166,154'
#define CLR_SHORT  C'239,83,80'
#define CLR_SL     C'239,83,80'
#define CLR_TRAIL  C'255,183,77'
#define CLR_TEXT   C'220,224,232'
#define CLR_MUTED  C'130,138,152'
#define CLR_RANGE  C'40,52,72'
#define CLR_MID    C'120,160,220'

bool CanDraw(const string sym) { return g_draw && sym == _Symbol; }

void ObjBase(const string n, const color c)
{
   ObjectSetInteger(0, n, OBJPROP_COLOR, c);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
}
void DArrow(const string sym, const string n, const datetime t, const double p, const int code, const color c, const ENUM_ARROW_ANCHOR a)
{
   if(!CanDraw(sym)) return;
   if(ObjectFind(0, n) < 0 && !ObjectCreate(0, n, OBJ_ARROW, 0, t, p)) return;
   ObjectSetInteger(0, n, OBJPROP_ARROWCODE, code);
   ObjectSetInteger(0, n, OBJPROP_ANCHOR, a);
   ObjectSetInteger(0, n, OBJPROP_WIDTH, 2);
   ObjBase(n, c);
}
void DSeg(const string sym, const string n, const datetime t1, const double p1, const datetime t2, const double p2,
          const color c, const ENUM_LINE_STYLE st, const int w)
{
   if(!CanDraw(sym)) return;
   if(ObjectFind(0, n) < 0) { if(!ObjectCreate(0, n, OBJ_TREND, 0, t1, p1, t2, p2)) return; }
   else { ObjectMove(0, n, 0, t1, p1); ObjectMove(0, n, 1, t2, p2); }
   ObjectSetInteger(0, n, OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, n, OBJPROP_RAY_LEFT, false);
   ObjectSetInteger(0, n, OBJPROP_STYLE, st);
   ObjectSetInteger(0, n, OBJPROP_WIDTH, w);
   ObjBase(n, c);
}
void DText(const string sym, const string n, const datetime t, const double p, const string txt, const color c,
           const int size, const ENUM_ANCHOR_POINT a)
{
   if(!CanDraw(sym)) return;
   if(ObjectFind(0, n) < 0 && !ObjectCreate(0, n, OBJ_TEXT, 0, t, p)) return;
   ObjectSetString(0, n, OBJPROP_TEXT, txt);
   ObjectSetString(0, n, OBJPROP_FONT, "Segoe UI Semibold");
   ObjectSetInteger(0, n, OBJPROP_FONTSIZE, size);
   ObjectSetInteger(0, n, OBJPROP_ANCHOR, a);
   ObjBase(n, c);
}
void DBox(const string sym, const string n, const datetime t1, const double p1, const datetime t2, const double p2, const color c)
{
   if(!CanDraw(sym)) return;
   if(ObjectFind(0, n) < 0 && !ObjectCreate(0, n, OBJ_RECTANGLE, 0, t1, p1, t2, p2)) return;
   ObjectSetInteger(0, n, OBJPROP_FILL, true);
   ObjectSetInteger(0, n, OBJPROP_BACK, true);
   ObjBase(n, c);
}
// panel
void PRect(const string n, const int x, const int y, const int w, const int h, const color bg, const color bd)
{
   if(ObjectFind(0, n) < 0) ObjectCreate(0, n, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, x); ObjectSetInteger(0, n, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, n, OBJPROP_XSIZE, w);     ObjectSetInteger(0, n, OBJPROP_YSIZE, h);
   ObjectSetInteger(0, n, OBJPROP_BGCOLOR, bg);  ObjectSetInteger(0, n, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, n, OBJPROP_COLOR, bd);    ObjectSetInteger(0, n, OBJPROP_BACK, false);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false); ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
}
void PText(const string n, const int x, const int y, const string txt, const color c, const int size, const string font = "Consolas")
{
   if(ObjectFind(0, n) < 0) ObjectCreate(0, n, OBJ_LABEL, 0, 0, 0);
   ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, x); ObjectSetInteger(0, n, OBJPROP_YDISTANCE, y);
   ObjectSetString(0, n, OBJPROP_TEXT, txt);     ObjectSetString(0, n, OBJPROP_FONT, font);
   ObjectSetInteger(0, n, OBJPROP_FONTSIZE, size); ObjectSetInteger(0, n, OBJPROP_COLOR, c);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false); ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
}

//+------------------------------------------------------------------+
//| stats                                                            |
//+------------------------------------------------------------------+
void AddStat(const int k, const double R)
{
   g_st[k].n++; g_st[k].sumR += R;
   if(R > 0) { g_st[k].w++; g_st[k].gw += R; g_st[k].streak = 0; }
   else { g_st[k].gl -= R; g_st[k].streak++; g_st[k].maxStreak = MathMax(g_st[k].maxStreak, g_st[k].streak); }
   g_st[k].peak = MathMax(g_st[k].peak, g_st[k].sumR);
   g_st[k].dd = MathMax(g_st[k].dd, g_st[k].peak - g_st[k].sumR);
}
string StatLine(const int k)
{
   SStats s = g_st[k];
   if(s.n == 0) return "no closed trades yet";
   return StringFormat("%d trades  win %.0f%%  %+.1fR  PF %.2f  DD %.1fR  max L-streak %d",
                       s.n, 100.0 * s.w / s.n, s.sumR, s.gl > 0 ? s.gw / s.gl : 0.0, s.dd, s.maxStreak);
}

//+------------------------------------------------------------------+
//| open a trade                                                     |
//+------------------------------------------------------------------+
ulong OpenTrade(CTrade &tr, const string sym, const bool buy, double sl, const double mult,
                const string tag, double &riskMoney)
{
   riskMoney = 0.0;
   double ask = SymAsk(sym), bid = SymBid(sym);
   if(ask <= 0.0 || bid <= 0.0) return 0;
   double entry = buy ? ask : bid, minD = MinDist(sym);
   sl = NormP(sym, sl);
   if(buy  && sl >= bid - minD) { PrintFormat("[%s] skipped: price is already at/below the range low (stop)", tag); return 0; }
   if(!buy && sl <= ask + minD) { PrintFormat("[%s] skipped: price is already at/above the range high (stop)", tag); return 0; }
   double lots = CalcLots(sym, buy, entry, sl, mult, tag, riskMoney);
   if(lots <= 0.0) return 0;
   string cm = StringFormat("CE50 r=%.2f", riskMoney);
   bool ok = buy ? tr.Buy(lots, sym, 0.0, sl, 0.0, cm) : tr.Sell(lots, sym, 0.0, sl, 0.0, cm);
   if(!ok)
   {
      PrintFormat("[%s] order FAILED: retcode %u (%s)", tag, tr.ResultRetcode(), tr.ResultRetcodeDescription());
      return 0;
   }
   ulong tk = tr.ResultOrder();                       // hedging account: position ticket = order ticket
   double px = tr.ResultPrice(); if(px <= 0.0) px = entry;
   datetime now = TimeCurrent();
   string n = PFX + (string)tk;
   DArrow(sym, n + "_in", now, px, buy ? 233 : 234, buy ? CLR_LONG : CLR_SHORT, buy ? ANCHOR_TOP : ANCHOR_BOTTOM);
   DSeg(sym, n + "_sl0", now, sl, now + 3600, sl, CLR_SL, STYLE_DASH, 1);
   DSeg(sym, n + "_be", now, px, now + 3600, px, CLR_MUTED, STYLE_DOT, 1);
   PrintFormat("[%s] %s %.2f lots %s @ %s  SL %s (%.1f pts = 1R)  risk %.2f", tag, buy ? "BUY" : "SELL", lots, sym,
               DoubleToString(px, SymDg(sym)), DoubleToString(sl, SymDg(sym)), MathAbs(px - sl), riskMoney);
   return tk;
}

//+------------------------------------------------------------------+
//| trailing to M15 swings + time exit                               |
//+------------------------------------------------------------------+
int TrailIdx(const ulong tk)
{
   for(int i = 0; i < ArraySize(g_tr); i++) if(g_tr[i].ticket == tk) return i;
   return -1;
}
void TrailRemove(const ulong tk)
{
   int i = TrailIdx(tk); if(i < 0) return;
   int n = ArraySize(g_tr);
   g_tr[i] = g_tr[n - 1];
   ArrayResize(g_tr, n - 1);
}
// best swing level confirmed after the entry (0 = none). Swings come from M15 bars of the
// trade's New York day, starting at the range start (8:30), using only closed bars.
double SwingLevel(const bool buy, const datetime opened, const datetime now)
{
   int w = InpCE_SwingWidth;
   if(w <= 0) return 0.0;
   MqlRates r[];
   datetime from = SrvAtNY(opened, g_rStart);
   int n = CopyRates(g_sym, PERIOD_M15, from, now, r);
   if(n <= 0) return 0.0;
   while(n > 0 && r[n - 1].time + 900 > now) n--;              // drop the bar still forming
   double best = 0.0;
   for(int k = w; k <= n - 1 - w; k++)
   {
      datetime conf = r[k + w].time + 900;                       // known once the w-th following bar has closed
      if(conf <= opened) continue;                               // only swings confirmed after the entry
      bool swing = true;
      for(int j = 1; j <= w && swing; j++)
      {
         if(buy)  swing = (r[k].low  < r[k - j].low)  && (r[k].low  < r[k + j].low);
         else     swing = (r[k].high > r[k - j].high) && (r[k].high > r[k + j].high);
      }
      if(!swing) continue;
      if(buy)  best = (best == 0.0) ? r[k].low  : MathMax(best, r[k].low);
      else     best = (best == 0.0) ? r[k].high : MathMin(best, r[k].high);
   }
   return best;
}
void CE_Manage(const bool newM15)
{
   datetime now = TimeCurrent();
   datetime ny  = ToNY(now);
   long nyDay = (long)ny / 86400;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || PositionGetInteger(POSITION_MAGIC) != InpCE_Magic || PositionGetString(POSITION_SYMBOL) != g_sym) continue;
      bool     buy    = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      double   sl     = PositionGetDouble(POSITION_SL);
      datetime opened = (datetime)PositionGetInteger(POSITION_TIME);
      long     openDay= (long)ToNY(opened) / 86400;

      // 1) time exit: 16:00 New York on the entry day, or any later day (early-close days, restarts)
      if(nyDay > openDay || TOD(ny) >= g_exit)
      {
         if(g_tCE.PositionClose(tk)) VLog(StringFormat("[CE50] time exit #%I64u", tk));
         else PrintFormat("[CE50] time exit FAILED #%I64u: %u (%s)", tk, g_tCE.ResultRetcode(), g_tCE.ResultRetcodeDescription());
         continue;
      }

      // 2) trailing stop to M15 swings
      int k = TrailIdx(tk);
      if(k < 0)
      {
         k = ArraySize(g_tr); ArrayResize(g_tr, k + 1);
         g_tr[k].ticket = tk; g_tr[k].want = 0.0; g_tr[k].lastSL = sl; g_tr[k].lastSLTime = opened; g_tr[k].trailed = false;
         g_tr[k].want = SwingLevel(buy, opened, now);
      }
      else if(newM15) g_tr[k].want = SwingLevel(buy, opened, now);
      double want = g_tr[k].want;
      if(want <= 0.0) continue;
      want = NormP(g_sym, want);
      double pt = SymPt(g_sym), minD = MinDist(g_sym), bid = SymBid(g_sym), ask = SymAsk(g_sym);
      bool better = buy ? (want > sl + pt * 0.5) : (sl <= 0.0 || want < sl - pt * 0.5);
      if(!better) continue;
      bool crossed = buy ? (bid <= want) : (ask >= want);
      if(crossed)                                                 // price is already through the new stop: exit now
      {
         if(g_tCE.PositionClose(tk)) VLog(StringFormat("[CE50] swing stop %s already crossed - closed #%I64u", DoubleToString(want, SymDg(g_sym)), tk));
         continue;
      }
      bool legal = buy ? (want < bid - minD) : (want > ask + minD);
      if(!legal) continue;                                        // too close for the broker: try again next tick
      if(g_tCE.PositionModify(tk, want, 0.0))
      {
         string n = PFX + (string)tk;
         DSeg(g_sym, n + StringFormat("_t%I64d", (long)now), g_tr[k].lastSLTime, g_tr[k].lastSL, now, g_tr[k].lastSL,
              g_tr[k].trailed ? CLR_TRAIL : CLR_SL, STYLE_SOLID, 2);
         if(ObjectFind(0, n + "_sl0") >= 0) ObjectDelete(0, n + "_sl0");
         g_tr[k].lastSL = want; g_tr[k].lastSLTime = now; g_tr[k].trailed = true;
         VLog(StringFormat("[CE50] trail #%I64u -> %s (M15 swing)", tk, DoubleToString(want, SymDg(g_sym))));
      }
   }
}

//+------------------------------------------------------------------+
//| entry                                                            |
//+------------------------------------------------------------------+
void CE_Process()
{
   datetime now = TimeCurrent();
   datetime m15 = iTime(g_sym, PERIOD_M15, 0);
   bool newM15 = (m15 != 0 && m15 != g_lastM15);
   if(newM15) g_lastM15 = m15;
   if(CountPos(g_sym, InpCE_Magic) > 0) CE_Manage(newM15);

   datetime ny = ToNY(now);
   int dow = DOW(ny);
   if(dow == 0 || dow == 6) { g_status = "weekend"; return; }
   long day = (long)ny / 86400;
   if(day == g_doneDay) return;
   int m = TOD(ny), sig = g_rEnd + InpCE_SignalMin;
   if(m < sig) { g_status = StringFormat("waiting for %02d:%02d New York", sig / 60, sig % 60); g_tries = 0; return; }
   if(m > sig + InpCE_WindowMin) { g_doneDay = day; g_status = "entry window missed today"; return; }

   // range: M1 bars 8:30 .. 9:29 New York
   datetime sR0 = SrvAtNY(now, g_rStart), sR1 = SrvAtNY(now, g_rEnd) - 60;
   MqlRates rr[];
   int nr = CopyRates(g_sym, PERIOD_M1, sR0, sR1, rr);
   if(nr < InpCE_MinRangeBars) { g_doneDay = day; g_status = StringFormat("no trade: only %d range bars (holiday / data gap)", MathMax(nr, 0)); return; }
   double hi = rr[0].high, lo = rr[0].low;
   for(int i = 1; i < nr; i++) { hi = MathMax(hi, rr[i].high); lo = MathMin(lo, rr[i].low); }
   double mid = (hi + lo) / 2.0;

   // signal candle: the M1 bars 9:30 .. 9:32 New York (one 3-minute candle)
   datetime sS0 = SrvAtNY(now, g_rEnd), sS1 = SrvAtNY(now, sig) - 60;
   MqlRates rs[];
   int ns = CopyRates(g_sym, PERIOD_M1, sS0, sS1, rs);
   if(ns < InpCE_SignalMin || rs[ns - 1].time != sS1)
   {
      if(m > sig) { g_doneDay = day; g_status = "no trade: signal candle incomplete (data gap)"; }
      return;                                                    // bar not in yet at the very first tick: retry
   }
   double sc = rs[ns - 1].close, sh = rs[0].high, sl3 = rs[0].low;
   for(int i = 1; i < ns; i++) { sh = MathMax(sh, rs[i].high); sl3 = MathMin(sl3, rs[i].low); }

   g_rangeTxt = StringFormat("range %s - %s  mid %s  (%.1f pts)", DoubleToString(lo, SymDg(g_sym)), DoubleToString(hi, SymDg(g_sym)),
                             DoubleToString(mid, SymDg(g_sym)), hi - lo);
   bool up = sc > mid, dn = sc < mid;
   string n = PFX + "d" + (string)day;
   datetime tExit = SrvAtNY(now, g_exit);
   DBox(g_sym, n + "_rng", sR0, hi, sR1 + 60, lo, CLR_RANGE);
   DSeg(g_sym, n + "_mid", sR0, mid, tExit, mid, CLR_MID, STYLE_DOT, 1);
   DBox(g_sym, n + "_sig", sS0, sh, sS1 + 60, sl3, up ? CLR_LONG : dn ? CLR_SHORT : CLR_MUTED);
   DText(g_sym, n + "_txt", sS0, up ? sh : sl3,
         StringFormat("  %s  3-min close %s %s mid %s", up ? "LONG" : dn ? "SHORT" : "FLAT", DoubleToString(sc, SymDg(g_sym)),
                      up ? ">" : dn ? "<" : "=", DoubleToString(mid, SymDg(g_sym))),
         up ? CLR_LONG : dn ? CLR_SHORT : CLR_MUTED, 8, up ? ANCHOR_LEFT_LOWER : ANCHOR_LEFT_UPPER);

   if((!up && !dn) || (up && InpCE_Dir == DIR_SHORT) || (dn && InpCE_Dir == DIR_LONG))
   { g_doneDay = day; g_status = "no trade today (on the midpoint / direction filter)"; return; }
   if(OpenedToday(g_sym, InpCE_Magic, day)) { g_doneDay = day; g_status = "already traded today"; return; }
   if(CountPos(g_sym, InpCE_Magic) > 0) { g_doneDay = day; g_status = "signal skipped: a trade is still open"; return; }
   if(InpCE_MaxSpreadPts > 0)
   {
      long spr = SymbolInfoInteger(g_sym, SYMBOL_SPREAD);
      if(spr > InpCE_MaxSpreadPts) { g_status = StringFormat("waiting: spread %d > %d points", (int)spr, InpCE_MaxSpreadPts); return; }
   }

   double risk;
   ulong tk = OpenTrade(g_tCE, g_sym, up, up ? lo : hi, InpCE_RiskMult, "CE50", risk);
   if(tk > 0)
   {
      g_doneDay = day;
      g_status = StringFormat("%s opened, stop at range %s", up ? "LONG" : "SHORT", up ? "low" : "high");
      int k = ArraySize(g_tr); ArrayResize(g_tr, k + 1);
      g_tr[k].ticket = tk; g_tr[k].want = 0.0; g_tr[k].lastSL = NormP(g_sym, up ? lo : hi); g_tr[k].lastSLTime = now; g_tr[k].trailed = false;
   }
   else if(++g_tries >= 5) { g_doneDay = day; g_status = "entry failed (see Journal)"; }
}

//+------------------------------------------------------------------+
//| exits: draw + stats                                              |
//+------------------------------------------------------------------+
void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &request, const MqlTradeResult &result)
{
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD || !HistoryDealSelect(trans.deal)) return;
   if(HistoryDealGetInteger(trans.deal, DEAL_MAGIC) != InpCE_Magic) return;
   if(HistoryDealGetInteger(trans.deal, DEAL_ENTRY) != DEAL_ENTRY_OUT) return;
   string   sym   = HistoryDealGetString(trans.deal, DEAL_SYMBOL);
   long     pid   = HistoryDealGetInteger(trans.deal, DEAL_POSITION_ID);
   double   xpx   = HistoryDealGetDouble(trans.deal, DEAL_PRICE);
   datetime xt    = (datetime)HistoryDealGetInteger(trans.deal, DEAL_TIME);
   double   net   = HistoryDealGetDouble(trans.deal, DEAL_PROFIT) + HistoryDealGetDouble(trans.deal, DEAL_SWAP)
                  + HistoryDealGetDouble(trans.deal, DEAL_COMMISSION);
   string   why   = HistoryDealGetString(trans.deal, DEAL_COMMENT);
   double epx = 0.0, risk = 0.0; datetime et = 0; bool buy = true;
   if(HistorySelectByPosition(pid))
   {
      for(int i = 0; i < HistoryDealsTotal(); i++)
      {
         ulong d = HistoryDealGetTicket(i);
         if(d == 0 || HistoryDealGetInteger(d, DEAL_ENTRY) != DEAL_ENTRY_IN) continue;
         epx = HistoryDealGetDouble(d, DEAL_PRICE); et = (datetime)HistoryDealGetInteger(d, DEAL_TIME);
         buy = (HistoryDealGetInteger(d, DEAL_TYPE) == DEAL_TYPE_BUY);
         net += HistoryDealGetDouble(d, DEAL_COMMISSION);
         string cm = HistoryDealGetString(d, DEAL_COMMENT);
         int k = StringFind(cm, "r=");
         if(k >= 0) risk = StringToDouble(StringSubstr(cm, k + 2));
      }
   }
   double R = (risk > 0.0) ? net / risk : 0.0;
   if(risk > 0.0) AddStat(0, R);
   string n = PFX + (string)pid;
   int k = TrailIdx((ulong)pid);
   if(k >= 0)
   {
      DSeg(sym, n + StringFormat("_t%I64d", (long)xt), g_tr[k].lastSLTime, g_tr[k].lastSL, xt, g_tr[k].lastSL,
           g_tr[k].trailed ? CLR_TRAIL : CLR_SL, STYLE_SOLID, 2);
      TrailRemove((ulong)pid);
   }
   if(ObjectFind(0, n + "_sl0") >= 0) ObjectDelete(0, n + "_sl0");
   if(CanDraw(sym) && ObjectFind(0, n + "_be") >= 0) ObjectMove(0, n + "_be", 1, xt, ObjectGetDouble(0, n + "_be", OBJPROP_PRICE, 0));
   color rc = (net >= 0.0) ? CLR_LONG : CLR_SHORT;
   if(et > 0) DSeg(sym, n + "_path", et, epx, xt, xpx, rc, STYLE_DOT, 1);
   DArrow(sym, n + "_out", xt, xpx, 251, rc, buy ? ANCHOR_BOTTOM : ANCHOR_TOP);
   DText(sym, n + "_res", xt, xpx, StringFormat("  %+.2fR%s", R, why != "" ? "  (" + why + ")" : ""), rc, 8, ANCHOR_LEFT);
   VLog(StringFormat("[CE50] closed #%I64d %+.2fR (%s)", pid, R, why));
}

//+------------------------------------------------------------------+
//| dashboard                                                        |
//+------------------------------------------------------------------+
string OpenInfo(const string sym, const long magic)
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || PositionGetInteger(POSITION_MAGIC) != magic || PositionGetString(POSITION_SYMBOL) != sym) continue;
      string cm = PositionGetString(POSITION_COMMENT);
      int k = StringFind(cm, "r=");
      double risk = (k >= 0) ? StringToDouble(StringSubstr(cm, k + 2)) : 0.0;
      double pl = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      return StringFormat("open %s  %+.2fR  SL %s", PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? "LONG" : "SHORT",
                          risk > 0.0 ? pl / risk : 0.0, DoubleToString(PositionGetDouble(POSITION_SL), SymDg(sym)));
   }
   return "flat";
}
void Panel()
{
   if(!g_panel) return;
   datetime now = TimeCurrent();
   if(now == g_lastPanel) return;
   g_lastPanel = now;
   int x = 12, y = 22, w = 440;
   PRect(PFX + "p_bg", x, y, w, 147, C'18,22,30', C'52,60,74');
   PRect(PFX + "p_tt", x, y, w, 24, C'120,160,220', C'120,160,220');
   PText(PFX + "p_t", x + 10, y + 5, "CE 50% MODEL  (NASDAQ)   v1.00", C'18,22,30', 9, "Segoe UI Semibold");
   PText(PFX + "p_ny", x + 12, y + 32, "New York  " + TimeToString(ToNY(now), TIME_DATE | TIME_MINUTES) + "   " + g_sym, CLR_MUTED, 8);
   int yy = y + 50;
   PText(PFX + "p_1s", x + 12, yy, g_status, CLR_TEXT, 8); yy += 15;
   PText(PFX + "p_1g", x + 12, yy, g_rangeTxt == "" ? "range: after 9:33 New York" : g_rangeTxt, CLR_MID, 8); yy += 15;
   PText(PFX + "p_1o", x + 12, yy, OpenInfo(g_sym, InpCE_Magic), CLR_TRAIL, 8); yy += 15;
   PText(PFX + "p_1m", x + 12, yy, InpCE_SwingWidth > 0 ? StringFormat("Trail: M15 swings, width %d   exit %s NY", InpCE_SwingWidth, InpCE_ExitNY)
                                                         : StringFormat("Trail: off   exit %s NY", InpCE_ExitNY), CLR_MUTED, 8); yy += 15;
   PText(PFX + "p_1r", x + 12, yy, StatLine(0), CLR_TEXT, 8);
}

//+------------------------------------------------------------------+
//| events                                                           |
//+------------------------------------------------------------------+
int OnInit()
{
   ChartSetInteger(0, CHART_SHOW_GRID, false);
   g_tester = (bool)MQLInfoInteger(MQL_TESTER);
   g_visual = (bool)MQLInfoInteger(MQL_VISUAL_MODE);
   bool optim = (bool)MQLInfoInteger(MQL_OPTIMIZATION);
   g_draw  = InpDraw && !optim && (!g_tester || g_visual);
   g_panel = InpShowPanel && !optim && (!g_tester || g_visual);
   g_rStart = ParseHHMM(InpCE_RangeStart);
   g_rEnd   = ParseHHMM(InpCE_RangeEnd);
   g_exit   = ParseHHMM(InpCE_ExitNY);
   if(g_rStart < 0 || g_rEnd < 0 || g_exit < 0) { Print("Invalid HH:MM time input."); return INIT_PARAMETERS_INCORRECT; }
   if(g_rEnd <= g_rStart || g_exit <= g_rEnd + InpCE_SignalMin)
   { Print("Times must run range start < range end < exit."); return INIT_PARAMETERS_INCORRECT; }
   if(InpCE_SignalMin < 1 || InpCE_SwingWidth < 0 || InpCE_MinRangeBars < 1 || InpCE_WindowMin < 0)
   { Print("A signal / swing / bar-count input is out of range."); return INIT_PARAMETERS_INCORRECT; }

   if(InpDarkChart && !optim)
   {
      ChartSetInteger(0, CHART_COLOR_BACKGROUND, C'14,17,23');
      ChartSetInteger(0, CHART_COLOR_FOREGROUND, C'150,158,172');
      ChartSetInteger(0, CHART_COLOR_CHART_UP,   C'38,166,154');
      ChartSetInteger(0, CHART_COLOR_CANDLE_BULL,C'38,166,154');
      ChartSetInteger(0, CHART_COLOR_CHART_DOWN, C'239,83,80');
      ChartSetInteger(0, CHART_COLOR_CANDLE_BEAR,C'239,83,80');
      ChartSetInteger(0, CHART_COLOR_CHART_LINE, C'150,158,172');
      ChartSetInteger(0, CHART_SHOW_GRID, false);
   }

   g_sym = InpCE_Symbol;
   if(g_sym == "" || !SymbolSelect(g_sym, true))
   { PrintFormat("[CE50] symbol '%s' not found - check the exact name in Market Watch", g_sym); return INIT_PARAMETERS_INCORRECT; }
   g_tCE.SetExpertMagicNumber((ulong)InpCE_Magic); g_tCE.SetDeviationInPoints((ulong)InpSlippagePts);
   g_tCE.SetTypeFillingBySymbol(g_sym);
   if(AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING)
      Print("WARNING: this EA expects a hedging account.");
   ZeroMemory(g_st[0]);
   if(!g_tester) EventSetTimer(1);
   PrintFormat("CE50_NQ v1.00 | %s | range %s-%s NY, %d-min signal, exit %s NY | trail width %d | risk mode %d, %.2f%% / %.2f / %.2f lots x%.2f | NY offset now %+d h",
               g_sym, InpCE_RangeStart, InpCE_RangeEnd, InpCE_SignalMin, InpCE_ExitNY, InpCE_SwingWidth,
               (int)InpRiskMode, InpRiskPct, InpRiskCash, InpFixedLot, InpCE_RiskMult, NYOffset(TimeCurrent()) / 3600);
   Panel();
   return INIT_SUCCEEDED;
}
void OnDeinit(const int reason)
{
   EventKillTimer();
   PrintFormat("RESULT CE 50%% model: %s", StatLine(0));
   if(!g_tester) ObjectsDeleteAll(0, PFX + "p_");
}
void OnTick()
{
   CE_Process();
   Panel();
}
void OnTimer() { OnTick(); }
double OnTester()
{
   return g_st[0].sumR;                                    // total R
}
//+------------------------------------------------------------------+
