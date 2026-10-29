//+------------------------------------------------------------------+
//| NasMom_GoldVWAP.mq5                                               |
//| v1.00 -- two candidate strategies in one EA, each switchable      |
//|                                                                    |
//| 1) NASDAQ 5-MINUTE MOMENTUM  (USTEC, M5)                          |
//|    9:35 New York: the first 5-minute candle (9:30-9:35) closes.  |
//|    Close above EMA(12) -> buy, below -> sell. One trade a day.   |
//|    Stop 0.6% from entry. No target.                               |
//|    When the trade has earned +1R, a trailing stop follows        |
//|    6 x ATR(14, M5) behind the best price since entry             |
//|    (highest high for longs, lowest low for shorts).              |
//|    It only ever moves in the trade's favour. Trades can run days.|
//|                                                                    |
//| 2) GOLD RSI VWAP  (XAUUSD, H1, long only)                          |
//|    VWAP rebuilt every day from 17:00 New York (tick volume).      |
//|    RSI(14) is calculated on the VWAP line.                        |
//|    RSI was below 18 and closes back above 18 -> buy at market.    |
//|    Stop under the lowest low of the last 5 bars (5 hours).        |
//|    Target = 0.5 x risk.                                           |
//|                                                                    |
//| Visual: open a visual test on USTEC M5 (strategy 1) or            |
//| XAUUSD H1 (strategy 2) to see every signal candle, entry, stop,  |
//| target, trailing-stop step and exit with its result in R.         |
//| Put DailyVWAP.mq5 and VWAP_RSI.mq5 in MQL5\Indicators to see the |
//| VWAP line and the RSI-on-VWAP window.                             |
//+------------------------------------------------------------------+
#property copyright "Elyse"
#property version   "1.00"
#property description "Nasdaq 5-min momentum + Gold RSI-on-VWAP, switchable, fully drawn on the chart"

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
input group "========== STRATEGIES ON / OFF =========="
input bool   InpUseNM          = true;        // 1. Nasdaq 5-min momentum
input bool   InpUseGV          = true;        // 2. Gold RSI VWAP

input group "========== 1. NASDAQ 5-MIN MOMENTUM (M5) =========="
input string InpNM_Symbol      = "USTEC";     // Symbol
input EDir   InpNM_Dir         = DIR_BOTH;    // Directions
input string InpNM_OpenNY      = "09:30";     // First candle start (New York) - signal at its close (+5 min)
input int    InpNM_EMAPeriod   = 12;          // EMA period (M5 closes)
input double InpNM_StopPct     = 0.6;         // Stop loss, % of entry price
input double InpNM_TrailStartR = 1.0;         // Trail starts once the trade has earned this many R
input int    InpNM_ATRPeriod   = 14;          // ATR period (M5)
input double InpNM_TrailATR    = 6.0;         // Trail distance, x ATR behind the best price
input int    InpNM_WindowMin   = 10;          // Minutes after 9:35 to keep trying the entry
input bool   InpNM_OnePosition = true;        // Skip the day's signal while an older trade is still open
input long   InpNM_Magic       = 880011;

input group "========== 2. GOLD RSI VWAP (long only) =========="
input string          InpGV_Symbol    = "XAUUSD"; // Symbol
input ENUM_TIMEFRAMES InpGV_TF        = PERIOD_H1;// Bar timeframe
input string          InpGV_DayStartNY= "17:00";  // VWAP reset (New York time)
input int             InpGV_RSIPeriod = 14;       // RSI period (on the VWAP line)
input double          InpGV_Level     = 18.0;     // Buy when RSI crosses back above this
input int             InpGV_StopBars  = 5;        // Stop under the lowest low of the last N bars
input int             InpGV_StopBufPts= 0;        // Extra stop buffer below that low (points)
input double          InpGV_TP_R      = 0.5;      // Target = this x risk
input bool            InpGV_OnePosition = true;   // Only one gold trade at a time
input int             InpGV_Lookback  = 400;      // Bars used to rebuild VWAP + RSI (warm-up)
input long            InpGV_Magic     = 880021;

input group "========== SERVER CLOCK =========="
input EServerDST InpServerDST  = SDST_US;     // Broker server daylight-saving rule
input int        InpServerGMT  = 2;           // Server GMT offset in winter

input group "========== RISK =========="
input ERiskMode InpRiskMode    = RISK_PERCENT;// Risk mode
input double InpRiskPct        = 0.5;         // % mode: risk per trade (of equity)
input double InpRiskCash       = 100.0;       // Cash mode: risk per trade
input double InpFixedLot       = 0.10;        // Lot mode: lots per trade
input double InpMaxRiskTradePct= 0.0;         // Skip a trade risking more than this % (0 = off; the minimum lot can force more)
input double InpNM_RiskMult    = 1.0;         // Risk multiplier: Nasdaq
input double InpGV_RiskMult    = 1.0;         // Risk multiplier: Gold
input int    InpSlippagePts    = 30;          // Max slippage (points)

input group "========== VISUALS =========="
input bool   InpDraw           = true;        // Draw signals, stops, trail and exits (live + visual test)
input bool   InpShowPanel      = true;        // Dashboard
input bool   InpShowIndicators = true;        // Show EMA / VWAP / RSI-on-VWAP
input bool   InpDarkChart      = true;        // Dark chart colours
input bool   InpVerbose        = false;       // Print every decision

//--------------------------------------------------------------------
CTrade   g_tNM, g_tGV;
bool     g_tester = false, g_visual = false, g_draw = false, g_panel = false;
string   g_nmSym = "", g_gvSym = "";
int      g_nmOpen = 570, g_gvDayStart = 1020;
int      g_hEMA = INVALID_HANDLE, g_hATR = INVALID_HANDLE;
int      g_hVWAPind = INVALID_HANDLE, g_hRSIind = INVALID_HANDLE;
datetime g_nmLastBar = 0, g_gvLastBar = 0;
long     g_nmDoneDay = -1;
int      g_nmTries = 0;
string   g_nmStatus = "waiting for 9:35 New York", g_gvStatus = "waiting for the next bar";
double   g_gvRSI = EMPTY_VALUE, g_gvVWAP = 0.0;
long     g_offHour = -1;
int      g_offSec = 0;
datetime g_lastPanel = 0;
const string PFX = "NG_";

struct STrail { ulong ticket; double best; datetime lastBar; double lastSL; datetime lastSLTime; bool trailed; };
STrail g_tr[];

struct SStats { int n, w, streak, maxStreak; double sumR, gw, gl, peak, dd; };
SStats g_st[2];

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
// VWAP day key: days start at InpGV_DayStartNY (New York)
long GV_DayKey(const datetime srv) { return ((long)ToNY(srv) - (long)g_gvDayStart * 60 + 86400) / 86400; }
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
bool OpenedToday(const string s, const long magic, const long nyDay)
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || PositionGetInteger(POSITION_MAGIC) != magic || PositionGetString(POSITION_SYMBOL) != s) continue;
      if((long)ToNY((datetime)PositionGetInteger(POSITION_TIME)) / 86400 == nyDay) return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| drawing                                                          |
//+------------------------------------------------------------------+
#define CLR_LONG   C'38,166,154'
#define CLR_SHORT  C'239,83,80'
#define CLR_SL     C'239,83,80'
#define CLR_TP     C'38,166,154'
#define CLR_TRAIL  C'255,183,77'
#define CLR_TEXT   C'220,224,232'
#define CLR_MUTED  C'130,138,152'
#define CLR_BOX_L  C'22,72,70'
#define CLR_BOX_S  C'84,36,40'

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
//| open a trade (shared)                                            |
//+------------------------------------------------------------------+
ulong OpenTrade(CTrade &tr, const string sym, const bool buy, double sl, double tp, const double mult,
                const string tag, const string cmtPfx, double &riskMoney)
{
   riskMoney = 0.0;
   double ask = SymAsk(sym), bid = SymBid(sym);
   if(ask <= 0.0 || bid <= 0.0) return 0;
   double entry = buy ? ask : bid, minD = MinDist(sym);
   sl = NormP(sym, sl);
   tp = (tp > 0.0) ? NormP(sym, tp) : 0.0;
   if(buy  && (sl >= bid - minD || (tp > 0.0 && tp <= ask + minD))) { PrintFormat("[%s] skipped: stop/target too close to price", tag); return 0; }
   if(!buy && (sl <= ask + minD || (tp > 0.0 && tp >= bid - minD))) { PrintFormat("[%s] skipped: stop/target too close to price", tag); return 0; }
   double lots = CalcLots(sym, buy, entry, sl, mult, tag, riskMoney);
   if(lots <= 0.0) return 0;
   string cm = StringFormat("%s r=%.2f", cmtPfx, riskMoney);
   bool ok = buy ? tr.Buy(lots, sym, 0.0, sl, tp, cm) : tr.Sell(lots, sym, 0.0, sl, tp, cm);
   if(!ok)
   {
      PrintFormat("[%s] order FAILED: retcode %u (%s)", tag, tr.ResultRetcode(), tr.ResultRetcodeDescription());
      return 0;
   }
   ulong tk = tr.ResultOrder();                       // hedging account: position ticket = order ticket
   double px = tr.ResultPrice(); if(px <= 0.0) px = entry;
   datetime now = TimeCurrent();
   string n = PFX + tag + "_" + (string)tk;
   DArrow(sym, n + "_in", now, px, buy ? 233 : 234, buy ? CLR_LONG : CLR_SHORT, buy ? ANCHOR_TOP : ANCHOR_BOTTOM);
   DSeg(sym, n + "_sl0", now, sl, now + 3600, sl, CLR_SL, STYLE_DASH, 1);
   if(tp > 0.0) DSeg(sym, n + "_tp", now, tp, now + 3600, tp, CLR_TP, STYLE_DASH, 1);
   PrintFormat("[%s] %s %.2f lots %s @ %s  SL %s  TP %s  risk %.2f", tag, buy ? "BUY" : "SELL", lots, sym,
               DoubleToString(px, SymDg(sym)), DoubleToString(sl, SymDg(sym)),
               tp > 0.0 ? DoubleToString(tp, SymDg(sym)) : "none", riskMoney);
   return tk;
}

//+------------------------------------------------------------------+
//| 1. NASDAQ 5-MIN MOMENTUM                                         |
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
// best price since entry, from the M5 bars (used for new or restarted trades)
double BestSince(const bool buy, const datetime opened, const datetime upTo)
{
   MqlRates r[];
   datetime from = iTime(g_nmSym, PERIOD_M5, iBarShift(g_nmSym, PERIOD_M5, opened, false));
   int n = CopyRates(g_nmSym, PERIOD_M5, from, upTo, r);
   double b = PositionGetDouble(POSITION_PRICE_OPEN);
   for(int i = 0; i < n; i++)
   {
      if(r[i].time > upTo) break;
      if(buy) b = MathMax(b, r[i].high); else b = MathMin(b, r[i].low);
   }
   return b;
}

void NM_Trail()
{
   double atr[1];
   if(CopyBuffer(g_hATR, 0, 1, 1, atr) != 1 || atr[0] <= 0.0) return;
   MqlRates b1[];
   if(CopyRates(g_nmSym, PERIOD_M5, 1, 1, b1) != 1) return;
   datetime now = TimeCurrent();
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || PositionGetInteger(POSITION_MAGIC) != InpNM_Magic || PositionGetString(POSITION_SYMBOL) != g_nmSym) continue;
      bool   buy   = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      double entry = PositionGetDouble(POSITION_PRICE_OPEN), sl = PositionGetDouble(POSITION_SL);
      datetime opened = (datetime)PositionGetInteger(POSITION_TIME);
      int k = TrailIdx(tk);
      if(k < 0)
      {
         k = ArraySize(g_tr); ArrayResize(g_tr, k + 1);
         g_tr[k].ticket = tk; g_tr[k].best = BestSince(buy, opened, b1[0].time);
         g_tr[k].lastBar = b1[0].time; g_tr[k].lastSL = sl; g_tr[k].lastSLTime = opened;
         g_tr[k].trailed = (MathAbs(sl - NormP(g_nmSym, buy ? entry * (1.0 - InpNM_StopPct / 100.0) : entry * (1.0 + InpNM_StopPct / 100.0))) > SymPt(g_nmSym) * 2.0);
      }
      else if(b1[0].time > g_tr[k].lastBar)
      {
         if(b1[0].time + 300 > opened)                // bar overlaps the trade
            g_tr[k].best = buy ? MathMax(g_tr[k].best, b1[0].high) : MathMin(g_tr[k].best, b1[0].low);
         g_tr[k].lastBar = b1[0].time;
      }
      double R = entry * InpNM_StopPct / 100.0;
      bool active = buy ? (g_tr[k].best - entry >= InpNM_TrailStartR * R) : (entry - g_tr[k].best >= InpNM_TrailStartR * R);
      if(!active) continue;
      double cand = NormP(g_nmSym, buy ? g_tr[k].best - InpNM_TrailATR * atr[0] : g_tr[k].best + InpNM_TrailATR * atr[0]);
      double pt = SymPt(g_nmSym), minD = MinDist(g_nmSym);
      double bid = SymBid(g_nmSym), ask = SymAsk(g_nmSym);
      bool better = buy ? (cand > sl + pt * 0.5) : (sl <= 0.0 || cand < sl - pt * 0.5);
      bool legal  = buy ? (cand < bid - minD) : (cand > ask + minD);
      if(!better || !legal) continue;
      double tp = PositionGetDouble(POSITION_TP);
      if(g_tNM.PositionModify(tk, cand, tp))
      {
         string n = PFX + "NM_" + (string)tk;
         DSeg(g_nmSym, n + StringFormat("_t%I64d", (long)now), g_tr[k].lastSLTime, g_tr[k].lastSL, now, g_tr[k].lastSL,
              g_tr[k].trailed ? CLR_TRAIL : CLR_SL, STYLE_SOLID, 2);
         if(ObjectFind(0, n + "_sl0") >= 0) ObjectDelete(0, n + "_sl0");
         g_tr[k].lastSL = cand; g_tr[k].lastSLTime = now; g_tr[k].trailed = true;
         VLog(StringFormat("[Nasdaq] trail #%I64u -> %s (best %s, ATR %.1f)", tk, DoubleToString(cand, SymDg(g_nmSym)),
                           DoubleToString(g_tr[k].best, SymDg(g_nmSym)), atr[0]));
      }
   }
}

void NM_Process()
{
   if(!InpUseNM) return;
   datetime now = TimeCurrent();
   datetime b0 = iTime(g_nmSym, PERIOD_M5, 0);
   if(b0 != 0 && b0 != g_nmLastBar) { g_nmLastBar = b0; if(CountPos(g_nmSym, InpNM_Magic) > 0) NM_Trail(); }

   datetime ny = ToNY(now);
   int dow = DOW(ny);
   if(dow == 0 || dow == 6) { g_nmStatus = "weekend"; return; }
   long day = (long)ny / 86400;
   if(day == g_nmDoneDay) return;
   int m = TOD(ny), sig = g_nmOpen + 5;
   if(m < sig) { g_nmStatus = StringFormat("waiting for %02d:%02d New York", sig / 60, sig % 60); g_nmTries = 0; return; }
   if(m > sig + InpNM_WindowMin) { g_nmDoneDay = day; g_nmStatus = "entry window missed today"; return; }

   datetime srvBar = (datetime)((long)now - ((long)ny % 86400 - (long)g_nmOpen * 60));
   int sh = iBarShift(g_nmSym, PERIOD_M5, srvBar, true);
   if(sh < 0) { g_nmDoneDay = day; g_nmStatus = "no 9:30 candle today (holiday)"; return; }
   if(sh == 0) return;                                         // 9:35 bar not started yet on this symbol
   MqlRates c[];
   double ema[1];
   if(CopyRates(g_nmSym, PERIOD_M5, sh, 1, c) != 1 || CopyBuffer(g_hEMA, 0, sh, 1, ema) != 1) return;

   bool up = c[0].close > ema[0], dn = c[0].close < ema[0];
   string n = PFX + "NM_sig_" + (string)day;
   color bx = up ? CLR_BOX_L : dn ? CLR_BOX_S : CLR_MUTED;
   DBox(g_nmSym, n + "_box", c[0].time, c[0].high, c[0].time + 300, c[0].low, bx);
   DText(g_nmSym, n + "_txt", c[0].time, up ? c[0].high : c[0].low,
         StringFormat("%s  close %s %s EMA%d %s", up ? "LONG" : dn ? "SHORT" : "FLAT",
                      DoubleToString(c[0].close, SymDg(g_nmSym)), up ? ">" : dn ? "<" : "=", InpNM_EMAPeriod,
                      DoubleToString(ema[0], SymDg(g_nmSym))),
         up ? CLR_LONG : dn ? CLR_SHORT : CLR_MUTED, 8, up ? ANCHOR_LEFT_LOWER : ANCHOR_LEFT_UPPER);

   if((!up && !dn) || (up && InpNM_Dir == DIR_SHORT) || (dn && InpNM_Dir == DIR_LONG))
   { g_nmDoneDay = day; g_nmStatus = "no trade today (direction filter / flat)"; return; }
   if(OpenedToday(g_nmSym, InpNM_Magic, day)) { g_nmDoneDay = day; g_nmStatus = "already traded today"; return; }
   if(InpNM_OnePosition && CountPos(g_nmSym, InpNM_Magic) > 0)
   { g_nmDoneDay = day; g_nmStatus = "signal skipped: older trade still running"; return; }

   bool buy = up;
   double px = buy ? SymAsk(g_nmSym) : SymBid(g_nmSym);
   double sl = buy ? px * (1.0 - InpNM_StopPct / 100.0) : px * (1.0 + InpNM_StopPct / 100.0);
   double risk;
   ulong tk = OpenTrade(g_tNM, g_nmSym, buy, sl, 0.0, InpNM_RiskMult, "NM", "NM", risk);
   if(tk > 0)
   {
      g_nmDoneDay = day;
      g_nmStatus = StringFormat("%s opened, trail starts at +%.1fR", buy ? "LONG" : "SHORT", InpNM_TrailStartR);
      int k = ArraySize(g_tr); ArrayResize(g_tr, k + 1);
      g_tr[k].ticket = tk; g_tr[k].best = px; g_tr[k].lastBar = c[0].time;
      g_tr[k].lastSL = NormP(g_nmSym, sl); g_tr[k].lastSLTime = now; g_tr[k].trailed = false;
   }
   else if(++g_nmTries >= 5) { g_nmDoneDay = day; g_nmStatus = "entry failed (see Journal)"; }
}

//+------------------------------------------------------------------+
//| 2. GOLD RSI VWAP                                                 |
//+------------------------------------------------------------------+
// rebuilds the daily VWAP and RSI(VWAP) over the last closed bars
bool GV_Calc(double &rsiNow, double &rsiPrev, double &vwapNow)
{
   MqlRates r[];
   int n = CopyRates(g_gvSym, InpGV_TF, 1, InpGV_Lookback, r);    // oldest first, closed bars only
   int p = InpGV_RSIPeriod;
   if(n < p * 3 + 2) return false;
   double vw[]; ArrayResize(vw, n);
   long prev = -1; double cpv = 0.0, cv = 0.0;
   for(int i = 0; i < n; i++)
   {
      long key = GV_DayKey(r[i].time);
      if(key != prev) { cpv = 0.0; cv = 0.0; prev = key; }
      double v = (double)MathMax(r[i].tick_volume, (long)1);
      cpv += (r[i].high + r[i].low + r[i].close) / 3.0 * v; cv += v;
      vw[i] = cpv / cv;
   }
   double ag = 0.0, al = 0.0;
   for(int i = 1; i <= p; i++) { double d = vw[i] - vw[i - 1]; if(d > 0) ag += d; else al -= d; }
   ag /= p; al /= p;
   double rsi = (al == 0.0) ? 100.0 : 100.0 - 100.0 / (1.0 + ag / al), last = rsi;
   for(int i = p + 1; i < n; i++)
   {
      double d = vw[i] - vw[i - 1];
      ag = (ag * (p - 1) + MathMax(d, 0.0)) / p;
      al = (al * (p - 1) + MathMax(-d, 0.0)) / p;
      last = rsi;
      rsi = (al == 0.0) ? 100.0 : 100.0 - 100.0 / (1.0 + ag / al);
   }
   rsiNow = rsi; rsiPrev = last; vwapNow = vw[n - 1];
   return true;
}

void GV_Process()
{
   if(!InpUseGV) return;
   datetime b0 = iTime(g_gvSym, InpGV_TF, 0);
   if(b0 == 0 || b0 == g_gvLastBar) return;
   double rn, rp, vw;
   if(!GV_Calc(rn, rp, vw)) return;                              // retry on the next tick
   g_gvLastBar = b0; g_gvRSI = rn; g_gvVWAP = vw;
   if(!(rp < InpGV_Level && rn >= InpGV_Level)) { g_gvStatus = StringFormat("RSI(VWAP) %.1f - no signal", rn); return; }

   datetime t1 = iTime(g_gvSym, InpGV_TF, 1);
   double l1 = iLow(g_gvSym, InpGV_TF, 1);
   string n = PFX + "GV_sig_" + (string)(long)t1;
   DArrow(g_gvSym, n + "_a", t1, l1, 217, CLR_LONG, ANCHOR_TOP);
   DText(g_gvSym, n + "_t", t1, l1, StringFormat("RSI(VWAP) %.1f > %.0f", rn, InpGV_Level), CLR_LONG, 8, ANCHOR_UPPER);

   if(InpGV_OnePosition && CountPos(g_gvSym, InpGV_Magic) > 0) { g_gvStatus = "signal skipped: a gold trade is open"; return; }
   int li = iLowest(g_gvSym, InpGV_TF, MODE_LOW, InpGV_StopBars, 1);
   if(li < 0) return;
   double low = iLow(g_gvSym, InpGV_TF, li);
   double ask = SymAsk(g_gvSym);
   double sl = low - InpGV_StopBufPts * SymPt(g_gvSym);
   double tp = ask + InpGV_TP_R * (ask - sl);
   double risk;
   ulong tk = OpenTrade(g_tGV, g_gvSym, true, sl, tp, InpGV_RiskMult, "GV", "GV", risk);
   g_gvStatus = (tk > 0) ? StringFormat("LONG opened at RSI %.1f", rn) : "signal, but no trade (see Journal)";
}

//+------------------------------------------------------------------+
//| exits: draw + stats                                              |
//+------------------------------------------------------------------+
void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &request, const MqlTradeResult &result)
{
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD || !HistoryDealSelect(trans.deal)) return;
   long mg = HistoryDealGetInteger(trans.deal, DEAL_MAGIC);
   if(mg != InpNM_Magic && mg != InpGV_Magic) return;
   if(HistoryDealGetInteger(trans.deal, DEAL_ENTRY) != DEAL_ENTRY_OUT) return;
   string   sym   = HistoryDealGetString(trans.deal, DEAL_SYMBOL);
   long     pid   = HistoryDealGetInteger(trans.deal, DEAL_POSITION_ID);
   double   xpx   = HistoryDealGetDouble(trans.deal, DEAL_PRICE);
   datetime xt    = (datetime)HistoryDealGetInteger(trans.deal, DEAL_TIME);
   double   net   = HistoryDealGetDouble(trans.deal, DEAL_PROFIT) + HistoryDealGetDouble(trans.deal, DEAL_SWAP)
                  + HistoryDealGetDouble(trans.deal, DEAL_COMMISSION);
   string   why   = HistoryDealGetString(trans.deal, DEAL_COMMENT);
   // entry deal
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
   int s = (mg == InpNM_Magic) ? 0 : 1;
   if(risk > 0.0) AddStat(s, R);
   string tag = (s == 0) ? "NM" : "GV";
   string n = PFX + tag + "_" + (string)pid;
   // final stop / target segments end at the exit
   if(s == 0)
   {
      int k = TrailIdx((ulong)pid);
      if(k >= 0)
      {
         DSeg(sym, n + StringFormat("_t%I64d", (long)xt), g_tr[k].lastSLTime, g_tr[k].lastSL, xt, g_tr[k].lastSL,
              g_tr[k].trailed ? CLR_TRAIL : CLR_SL, STYLE_SOLID, 2);
         TrailRemove((ulong)pid);
      }
      if(ObjectFind(0, n + "_sl0") >= 0) ObjectDelete(0, n + "_sl0");
   }
   else if(CanDraw(sym))
   {
      if(ObjectFind(0, n + "_sl0") >= 0) ObjectMove(0, n + "_sl0", 1, xt, ObjectGetDouble(0, n + "_sl0", OBJPROP_PRICE, 0));
      if(ObjectFind(0, n + "_tp")  >= 0) ObjectMove(0, n + "_tp",  1, xt, ObjectGetDouble(0, n + "_tp",  OBJPROP_PRICE, 0));
   }
   color rc = (net >= 0.0) ? CLR_LONG : CLR_SHORT;
   if(et > 0) DSeg(sym, n + "_path", et, epx, xt, xpx, rc, STYLE_DOT, 1);
   DArrow(sym, n + "_out", xt, xpx, 251, rc, buy ? ANCHOR_BOTTOM : ANCHOR_TOP);
   DText(sym, n + "_res", xt, xpx, StringFormat("  %+.2fR%s", R, why != "" ? "  (" + why + ")" : ""), rc, 8, ANCHOR_LEFT);
   VLog(StringFormat("[%s] closed #%I64d %+.2fR (%s)", tag, pid, R, why));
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
   int x = 12, y = 22, w = 430;
   PRect(PFX + "p_bg", x, y, w, 196, C'18,22,30', C'52,60,74');
   PRect(PFX + "p_tt", x, y, w, 24, C'255,183,77', C'255,183,77');
   PText(PFX + "p_t", x + 10, y + 5, "NASDAQ MOMENTUM + GOLD RSI-VWAP   v1.00", C'18,22,30', 9, "Segoe UI Semibold");
   PText(PFX + "p_ny", x + 12, y + 32, "New York  " + TimeToString(ToNY(now), TIME_DATE | TIME_MINUTES), CLR_MUTED, 8);
   int yy = y + 52;
   PText(PFX + "p_1", x + 12, yy, StringFormat("1  NASDAQ 5-MIN  %s  [%s]", g_nmSym, InpUseNM ? "ON" : "OFF"), InpUseNM ? CLR_TEXT : CLR_MUTED, 9, "Segoe UI Semibold"); yy += 17;
   PText(PFX + "p_1s", x + 24, yy, InpUseNM ? g_nmStatus : "switched off", CLR_MUTED, 8); yy += 14;
   PText(PFX + "p_1o", x + 24, yy, InpUseNM ? OpenInfo(g_nmSym, InpNM_Magic) : "-", CLR_TRAIL, 8); yy += 14;
   PText(PFX + "p_1r", x + 24, yy, StatLine(0), CLR_TEXT, 8); yy += 22;
   PText(PFX + "p_2", x + 12, yy, StringFormat("2  GOLD RSI-VWAP  %s  [%s]", g_gvSym, InpUseGV ? "ON" : "OFF"), InpUseGV ? CLR_TEXT : CLR_MUTED, 9, "Segoe UI Semibold"); yy += 17;
   PText(PFX + "p_2s", x + 24, yy, InpUseGV ? g_gvStatus : "switched off", CLR_MUTED, 8); yy += 14;
   PText(PFX + "p_2o", x + 24, yy, InpUseGV ? OpenInfo(g_gvSym, InpGV_Magic) : "-", CLR_TRAIL, 8); yy += 14;
   PText(PFX + "p_2r", x + 24, yy, StatLine(1), CLR_TEXT, 8);
}

//+------------------------------------------------------------------+
//| events                                                           |
//+------------------------------------------------------------------+
bool SelectSym(const string s, const string tag)
{
   if(s == "" || !SymbolSelect(s, true)) { PrintFormat("[%s] symbol '%s' not found - check the exact name in Market Watch", tag, s); return false; }
   return true;
}
int OnInit()
{
   ChartSetInteger(0, CHART_SHOW_GRID, false);
   g_tester = (bool)MQLInfoInteger(MQL_TESTER);
   g_visual = (bool)MQLInfoInteger(MQL_VISUAL_MODE);
   bool optim = (bool)MQLInfoInteger(MQL_OPTIMIZATION);
   g_draw  = InpDraw && !optim && (!g_tester || g_visual);
   g_panel = InpShowPanel && !optim && (!g_tester || g_visual);
   if(!InpUseNM && !InpUseGV) { Print("Both strategies are switched off."); return INIT_PARAMETERS_INCORRECT; }
   g_nmOpen = ParseHHMM(InpNM_OpenNY); g_gvDayStart = ParseHHMM(InpGV_DayStartNY);
   if(g_nmOpen < 0 || g_gvDayStart < 0) { Print("Invalid HH:MM time input."); return INIT_PARAMETERS_INCORRECT; }
   if(InpNM_StopPct <= 0.0 || InpNM_TrailATR <= 0.0 || InpGV_TP_R <= 0.0 || InpGV_StopBars < 1 || InpGV_RSIPeriod < 2)
   { Print("A stop / target / period input is out of range."); return INIT_PARAMETERS_INCORRECT; }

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

   if(InpUseNM)
   {
      g_nmSym = InpNM_Symbol;
      if(!SelectSym(g_nmSym, "Nasdaq")) return INIT_PARAMETERS_INCORRECT;
      g_hEMA = iMA(g_nmSym, PERIOD_M5, InpNM_EMAPeriod, 0, MODE_EMA, PRICE_CLOSE);
      g_hATR = iATR(g_nmSym, PERIOD_M5, InpNM_ATRPeriod);
      if(g_hEMA == INVALID_HANDLE || g_hATR == INVALID_HANDLE) { Print("Nasdaq indicator handles failed."); return INIT_FAILED; }
      g_tNM.SetExpertMagicNumber((ulong)InpNM_Magic); g_tNM.SetDeviationInPoints((ulong)InpSlippagePts);
      g_tNM.SetTypeFillingBySymbol(g_nmSym);
      if(InpShowIndicators && !g_tester && g_nmSym == _Symbol) ChartIndicatorAdd(0, 0, g_hEMA);
   }
   if(InpUseGV)
   {
      g_gvSym = InpGV_Symbol;
      if(!SelectSym(g_gvSym, "Gold")) return INIT_PARAMETERS_INCORRECT;
      g_tGV.SetExpertMagicNumber((ulong)InpGV_Magic); g_tGV.SetDeviationInPoints((ulong)InpSlippagePts);
      g_tGV.SetTypeFillingBySymbol(g_gvSym);
      if(InpShowIndicators && g_draw && g_gvSym == _Symbol)
      {
         // server hour of the VWAP reset (NY-close broker: 17:00 NY = 00:00 server)
         int offH = NYOffset(TimeCurrent()) / 3600;
         int resetSrvMin = ((g_gvDayStart - offH * 60) % 1440 + 1440) % 1440;
         g_hVWAPind = iCustom(g_gvSym, InpGV_TF, "DailyVWAP", resetSrvMin);
         g_hRSIind  = iCustom(g_gvSym, InpGV_TF, "VWAP_RSI", resetSrvMin, InpGV_RSIPeriod, InpGV_Level);
         if(g_hVWAPind == INVALID_HANDLE || g_hRSIind == INVALID_HANDLE)
            Print("Note: put DailyVWAP.mq5 and VWAP_RSI.mq5 in MQL5\\Indicators to see the VWAP line and RSI window (trading is not affected).");
         else if(!g_tester)
         {
            ChartIndicatorAdd(0, 0, g_hVWAPind);
            ChartIndicatorAdd(0, (int)ChartGetInteger(0, CHART_WINDOWS_TOTAL), g_hRSIind);
         }
      }
   }
   if(AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING)
      Print("WARNING: this EA expects a hedging account.");
   ZeroMemory(g_st[0]); ZeroMemory(g_st[1]);
   if(!g_tester) EventSetTimer(1);
   PrintFormat("NasMom_GoldVWAP v1.00 | Nasdaq %s (%s) | Gold %s (%s) | risk mode %d, %.2f%% / %.2f / %.2f lots | NY offset now %+d h",
               InpUseNM ? "ON" : "off", InpNM_Symbol, InpUseGV ? "ON" : "off", InpGV_Symbol, (int)InpRiskMode,
               InpRiskPct, InpRiskCash, InpFixedLot, NYOffset(TimeCurrent()) / 3600);
   Panel();
   return INIT_SUCCEEDED;
}
void OnDeinit(const int reason)
{
   EventKillTimer();
   string nm[2] = {"Nasdaq 5-min momentum", "Gold RSI VWAP"};
   for(int k = 0; k < 2; k++) PrintFormat("RESULT %s: %s", nm[k], StatLine(k));
   if(g_hEMA != INVALID_HANDLE) IndicatorRelease(g_hEMA);
   if(g_hATR != INVALID_HANDLE) IndicatorRelease(g_hATR);
   if(g_hVWAPind != INVALID_HANDLE) IndicatorRelease(g_hVWAPind);
   if(g_hRSIind  != INVALID_HANDLE) IndicatorRelease(g_hRSIind);
   if(!g_tester) ObjectsDeleteAll(0, PFX + "p_");
}
void OnTick()
{
   NM_Process();
   GV_Process();
   Panel();
}
void OnTimer() { OnTick(); }
double OnTester()
{
   return g_st[0].sumR + g_st[1].sumR;                      // total R (both strategies)
}
//+------------------------------------------------------------------+
