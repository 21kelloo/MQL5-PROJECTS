//+------------------------------------------------------------------+
//| QS_SwingMR.mq5                                                    |
//| v1.00 -- four published daily swing strategies (Quantified        |
//|          Strategies), coded to their rules, on US500 / USTEC /    |
//|          DE40. Every strategy and every market can be switched.   |
//|                                                                    |
//| All four buy "at the close" of the CASH session, so the EA builds |
//| its own daily candles from M5 bars of the cash session:           |
//|   US500 / USTEC : 09:30 - 16:00 New York                          |
//|   DE40          : 09:00 - 17:30 Frankfurt                         |
//| and decides 5 minutes before the cash close (today's candle uses  |
//| the live price as its close).                                     |
//|                                                                    |
//| 1) N-DAY LOW : close below the lowest close of the previous 20    |
//|                days AND close above the 200-day average -> buy.   |
//| 2) STOCHASTIC: slow %K(7,3) below 25 -> buy.                      |
//| 3) CCI       : CCI(17) below -180 -> buy.                         |
//|    Exit 1-3  : close above yesterday's high.                      |
//| 4) PULLBACK  : close above the 200-day average, below the 20-day  |
//|                average, and RSI(5) below 45 -> buy.               |
//|    Exit      : RSI(5) above 65.                                   |
//|                                                                    |
//| Long only, one position per strategy per market. Trades are held  |
//| overnight and over weekends (swing). Disaster stop 2 x ATR(14) of |
//| the cash-session candles (the published tests had no stop; the    |
//| stop lets the trade be sized by risk like the rest of the         |
//| portfolio). Comments carry the money at risk ("STO_US500 r=..."). |
//+------------------------------------------------------------------+
#property copyright "Elyse"
#property version   "1.00"
#property description "N-Day Low, Stochastic, CCI and Pullback daily swing strategies on US500, USTEC, DE40"

#include <Trade\Trade.mqh>

enum ERiskMode { RISK_PERCENT = 0,  // % of equity per trade
                 RISK_CASH    = 1,  // Fixed cash per trade
                 RISK_LOT     = 2   // Fixed lot per trade
               };
enum EServerDST{ SDST_US = 0,       // Server follows US daylight saving (GMT+2/+3)
                 SDST_EU = 1,       // Server follows EU daylight saving
                 SDST_NONE = 2      // Server has no daylight saving
               };
enum EZone     { ZONE_NY = 0,       // New York time
                 ZONE_FRA = 1       // Frankfurt time
               };

//--------------------------------------------------------------------
input group "========== STRATEGIES ON / OFF =========="
input bool   InpUseNDL = true;                // 1. N-Day Low
input bool   InpUseSTO = true;                // 2. Stochastic %K(7,3) < 25
input bool   InpUseCCI = true;                // 3. CCI(17) < -180
input bool   InpUsePB  = true;                // 4. Pullback (RSI 5)

input group "========== MARKETS =========="
input bool   InpM1_On    = true;              // Market 1 on
input string InpM1_Sym   = "US500";           // Market 1 symbol
input EZone  InpM1_Zone  = ZONE_NY;           // Market 1 time zone
input string InpM1_Open  = "09:30";           // Market 1 cash open (local)
input string InpM1_Close = "16:00";           // Market 1 cash close (local)
input bool   InpM2_On    = true;              // Market 2 on
input string InpM2_Sym   = "USTEC";           // Market 2 symbol
input EZone  InpM2_Zone  = ZONE_NY;           // Market 2 time zone
input string InpM2_Open  = "09:30";           // Market 2 cash open (local)
input string InpM2_Close = "16:00";           // Market 2 cash close (local)
input bool   InpM3_On    = true;              // Market 3 on
input string InpM3_Sym   = "DE40";            // Market 3 symbol (GER40 / DAX40 tried too)
input EZone  InpM3_Zone  = ZONE_FRA;          // Market 3 time zone
input string InpM3_Open  = "09:00";           // Market 3 cash open (local)
input string InpM3_Close = "17:30";           // Market 3 cash close (local)
input int    InpDecideMin = 5;                // Decide this many minutes before the cash close
input int    InpWindowMin = 10;               // Keep trying this many minutes after that

input group "========== STRATEGY SETTINGS (published defaults) =========="
input int    InpNDL_Days   = 20;              // N-Day Low: lowest close of the last N days
input int    InpTrendMA    = 200;             // N-Day Low / Pullback: trend average (days)
input int    InpSTO_K      = 7;               // Stochastic %K period
input int    InpSTO_Slow   = 3;               // Stochastic slowing
input double InpSTO_Level  = 25.0;            // Stochastic: buy below
input int    InpCCI_Period = 17;              // CCI period
input double InpCCI_Level  = -180.0;          // CCI: buy below
input int    InpPB_FastMA  = 20;              // Pullback: close below this average
input int    InpPB_RSI     = 5;               // Pullback: RSI period
input double InpPB_RSIIn   = 45.0;            // Pullback: buy when RSI below
input double InpPB_RSIOut  = 65.0;            // Pullback: exit when RSI above
input int    InpATRPeriod  = 14;              // Disaster stop: ATR period (cash-session candles)
input double InpStopATR    = 2.0;             // Disaster stop: x ATR below entry (0 = no stop, lot mode only)

input group "========== SERVER CLOCK =========="
input EServerDST InpServerDST = SDST_US;      // Broker server daylight-saving rule
input int        InpServerGMT = 2;            // Server GMT offset in winter

input group "========== RISK =========="
input ERiskMode InpRiskMode    = RISK_CASH;   // Risk mode
input double InpRiskCash       = 1000.0;      // Cash mode: risk per trade
input double InpRiskPct        = 0.5;         // % mode: risk per trade (of equity)
input double InpFixedLot       = 0.10;        // Lot mode: lots per trade
input double InpMaxRiskTradePct= 0.0;         // Skip a trade risking more than this % of equity (0 = off)
input double InpNDL_Mult       = 1.0;         // Risk multiplier: N-Day Low
input double InpSTO_Mult       = 1.0;         // Risk multiplier: Stochastic
input double InpCCI_Mult       = 1.0;         // Risk multiplier: CCI
input double InpPB_Mult        = 1.0;         // Risk multiplier: Pullback
input int    InpSlippagePts    = 30;          // Max slippage (points)
input long   InpMagicBase      = 991000;      // Magic = base + 10 x strategy + market

input group "========== VISUALS =========="
input bool   InpDraw           = true;        // Draw entries / exits with the indicator values
input bool   InpShowPanel      = true;        // Dashboard
input bool   InpVerbose        = false;       // Print every decision

//--------------------------------------------------------------------
#define NS 4
#define NM 3
string SN[NS] = {"NDL", "STO", "CCI", "PB"};
string SL_[NS] = {"N-Day Low", "Stochastic", "CCI(17)", "Pullback"};

struct SSess { datetime day; double o, h, l, c; };

class CMarket
{
public:
   string   sym;
   bool     on;
   int      zone, openMin, closeMin;
   SSess    bars[];
   datetime lastBuilt;      // local midnight of the last completed session in the cache (0 = none)
   long     doneDay;
   string   status;
   CMarket() { sym = ""; on = false; zone = 0; openMin = 0; closeMin = 0; lastBuilt = 0; doneDay = -1; status = "starting"; }
};

CMarket  g_mk[NM];
CTrade   g_tr;
bool     g_tester = false, g_draw = false, g_panel = false;
datetime g_lastPanel = 0;
const string PFX = "QS_";

struct SStats { int n, w, streak, maxStreak; double sumR, gw, gl, peak, dd; };
SStats g_st[NS];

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
datetime SrvToUTC(const datetime srv)
{
   datetime approx = srv - InpServerGMT * 3600;
   int dst = (InpServerDST == SDST_US) ? (USDST(approx) ? 1 : 0) : (InpServerDST == SDST_EU) ? (EUDST(approx) ? 1 : 0) : 0;
   return srv - (InpServerGMT + dst) * 3600;
}
datetime ToZone(const datetime srv, const int zone)
{
   datetime u = SrvToUTC(srv);
   if(zone == ZONE_NY) return u + (-5 + (USDST(u) ? 1 : 0)) * 3600;
   return u + (1 + (EUDST(u) ? 1 : 0)) * 3600;
}
datetime ZoneToSrv(const datetime loc, const int zone)
{
   long off = (long)ToZone(loc, zone) - (long)loc;           // first guess
   datetime s = (datetime)((long)loc - off);
   off = (long)ToZone(s, zone) - (long)s;                     // refine
   return (datetime)((long)loc - off);
}
int TOD(const datetime t) { return (int)(((long)t % 86400) / 60); }
void VLog(const string m) { if(InpVerbose) Print(m); }

//+------------------------------------------------------------------+
//| symbol / risk                                                    |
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
double LossMoney(const string s, const double lots, const double entry, const double sl)
{
   if(sl <= 0.0 || sl >= entry) return 0.0;
   double pr = 0.0;
   if(OrderCalcProfit(ORDER_TYPE_BUY, s, lots, entry, sl, pr)) return MathAbs(pr);
   double tv = SymbolInfoDouble(s, SYMBOL_TRADE_TICK_VALUE), ts = SymbolInfoDouble(s, SYMBOL_TRADE_TICK_SIZE);
   if(tv <= 0.0 || ts <= 0.0) return 0.0;
   return MathAbs(entry - sl) / ts * tv * lots;
}
double Mult(const int k) { return k == 0 ? InpNDL_Mult : k == 1 ? InpSTO_Mult : k == 2 ? InpCCI_Mult : InpPB_Mult; }
double CalcLots(const string s, const double entry, const double sl, const double mult, const string tag, double &risk)
{
   risk = 0.0;
   if(mult <= 0.0) return 0.0;
   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   double mn = SymbolInfoDouble(s, SYMBOL_VOLUME_MIN), mx = SymbolInfoDouble(s, SYMBOL_VOLUME_MAX);
   double st = SymbolInfoDouble(s, SYMBOL_VOLUME_STEP);
   if(st <= 0.0) st = 0.01;
   int vd = (int)MathMax(0, MathCeil(-MathLog10(st) - 1e-9));
   double lots;
   if(InpRiskMode == RISK_LOT) lots = MathFloor(InpFixedLot * mult / st + 1e-9) * st;
   else
   {
      double perLot = LossMoney(s, 1.0, entry, sl);
      if(perLot <= 0.0 || eq <= 0.0) return 0.0;
      double target = ((InpRiskMode == RISK_PERCENT) ? eq * InpRiskPct / 100.0 : InpRiskCash) * mult;
      lots = MathFloor(target / perLot / st + 1e-9) * st;
   }
   if(lots < mn) lots = mn;
   if(lots > mx) lots = mx;
   lots = NormalizeDouble(lots, vd);
   risk = LossMoney(s, lots, entry, sl);
   if(InpMaxRiskTradePct > 0.0 && eq > 0.0 && risk / eq * 100.0 > InpMaxRiskTradePct + 1e-9)
   { PrintFormat("[%s] skipped: %.2f lots would risk %.2f%%", tag, lots, risk / eq * 100.0); risk = 0.0; return 0.0; }
   return lots;
}
long  Magic(const int k, const int m) { return InpMagicBase + 10 * k + m; }
ulong FindPos(const string s, const long magic)
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk != 0 && PositionGetInteger(POSITION_MAGIC) == magic && PositionGetString(POSITION_SYMBOL) == s) return tk;
   }
   return 0;
}

//+------------------------------------------------------------------+
//| drawing / panel                                                  |
//+------------------------------------------------------------------+
#define CLR_LONG   C'38,166,154'
#define CLR_SHORT  C'239,83,80'
#define CLR_TEXT   C'220,224,232'
#define CLR_MUTED  C'130,138,152'
#define CLR_ACC    C'255,183,77'
void DArrow(const string sym, const string n, const datetime t, const double p, const int code, const color c, const ENUM_ARROW_ANCHOR a)
{
   if(!g_draw || sym != _Symbol) return;
   if(ObjectFind(0, n) < 0 && !ObjectCreate(0, n, OBJ_ARROW, 0, t, p)) return;
   ObjectSetInteger(0, n, OBJPROP_ARROWCODE, code); ObjectSetInteger(0, n, OBJPROP_ANCHOR, a);
   ObjectSetInteger(0, n, OBJPROP_WIDTH, 2);        ObjectSetInteger(0, n, OBJPROP_COLOR, c);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false); ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
}
void DText(const string sym, const string n, const datetime t, const double p, const string txt, const color c, const ENUM_ANCHOR_POINT a)
{
   if(!g_draw || sym != _Symbol) return;
   if(ObjectFind(0, n) < 0 && !ObjectCreate(0, n, OBJ_TEXT, 0, t, p)) return;
   ObjectSetString(0, n, OBJPROP_TEXT, txt); ObjectSetString(0, n, OBJPROP_FONT, "Segoe UI Semibold");
   ObjectSetInteger(0, n, OBJPROP_FONTSIZE, 8); ObjectSetInteger(0, n, OBJPROP_ANCHOR, a);
   ObjectSetInteger(0, n, OBJPROP_COLOR, c); ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false); ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
}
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
   return StringFormat("%d trades  win %.0f%%  %+.1fR  PF %.2f  DD %.1fR", s.n, 100.0 * s.w / s.n, s.sumR, s.gl > 0 ? s.gw / s.gl : 0.0, s.dd);
}
void Panel()
{
   if(!g_panel) return;
   datetime now = TimeCurrent();
   if(now == g_lastPanel) return;
   g_lastPanel = now;
   int x = 12, y = 22, w = 470;
   PRect(PFX + "p_bg", x, y, w, 228, C'18,22,30', C'52,60,74');
   PRect(PFX + "p_tt", x, y, w, 24, CLR_ACC, CLR_ACC);
   PText(PFX + "p_t", x + 10, y + 5, "QS SWING MEAN-REVERSION  v1.00", C'18,22,30', 9, "Segoe UI Semibold");
   int yy = y + 32;
   bool use[NS]; use[0] = InpUseNDL; use[1] = InpUseSTO; use[2] = InpUseCCI; use[3] = InpUsePB;
   for(int k = 0; k < NS; k++)
   {
      PText(PFX + "p_s" + (string)k, x + 12, yy, StringFormat("%-11s %s", SL_[k], use[k] ? StatLine(k) : "[OFF]"), use[k] ? CLR_TEXT : CLR_MUTED, 8); yy += 16;
   }
   yy += 6;
   for(int m = 0; m < NM; m++)
   {
      string op = "";
      for(int k = 0; k < NS; k++) if(g_mk[m].on && FindPos(g_mk[m].sym, Magic(k, m)) > 0) op += SN[k] + " ";
      PText(PFX + "p_m" + (string)m, x + 12, yy, StringFormat("%-7s %s", g_mk[m].sym, g_mk[m].on ? g_mk[m].status : "[OFF]"), g_mk[m].on ? CLR_TEXT : CLR_MUTED, 8); yy += 14;
      PText(PFX + "p_o" + (string)m, x + 24, yy, op == "" ? "no open trades" : "open: " + op, CLR_ACC, 8); yy += 18;
   }
}

//+------------------------------------------------------------------+
//| cash-session daily candles                                       |
//+------------------------------------------------------------------+
bool BuildSess(CMarket &mk, const datetime dayLoc, SSess &s, const datetime upToSrv)
{
   datetime a = ZoneToSrv((datetime)((long)dayLoc + (long)mk.openMin * 60), mk.zone);
   datetime b = ZoneToSrv((datetime)((long)dayLoc + (long)mk.closeMin * 60), mk.zone) - 1;
   if(upToSrv > 0 && upToSrv < b) b = upToSrv;
   if(b <= a) return false;
   MqlRates r[];
   int n = CopyRates(mk.sym, PERIOD_M5, a, b, r);
   int need = MathMax(6, (mk.closeMin - mk.openMin) / 10);
   if(upToSrv > 0) need = MathMax(6, (int)(((long)b - (long)a) / 600));
   if(n < need) return false;
   s.day = dayLoc; s.o = r[0].open; s.h = r[0].high; s.l = r[0].low; s.c = r[n - 1].close;
   for(int i = 1; i < n; i++) { s.h = MathMax(s.h, r[i].high); s.l = MathMin(s.l, r[i].low); }
   return true;
}
// append every completed session from the last cached one up to (not incl.) todayLoc
void FillCache(CMarket &mk, const datetime todayLoc)
{
   datetime d = (mk.lastBuilt > 0) ? (datetime)((long)mk.lastBuilt + 86400) : (datetime)((long)todayLoc - 420L * 86400);
   for(; d < todayLoc; d = (datetime)((long)d + 86400))
   {
      int dw = DOW(d);
      if(dw == 0 || dw == 6) continue;
      SSess s;
      if(BuildSess(mk, d, s, 0))
      {
         int n = ArraySize(mk.bars); ArrayResize(mk.bars, n + 1, 512); mk.bars[n] = s;
      }
      mk.lastBuilt = d;
   }
}

//+------------------------------------------------------------------+
//| indicators on the session series (index n-1 = today)             |
//+------------------------------------------------------------------+
double SMA(const double &x[], const int n, const int p) { double s = 0; for(int i = n - p; i < n; i++) s += x[i]; return s / p; }
double RSIw(const double &c[], const int n, const int p, double &prevOut)
{
   double ag = 0, al = 0;
   int st = MathMax(1, n - 250);
   for(int i = st; i < st + p; i++) { double d = c[i] - c[i - 1]; if(d > 0) ag += d; else al -= d; }
   ag /= p; al /= p;
   double rsi = al == 0 ? 100 : 100 - 100 / (1 + ag / al), prev = rsi;
   for(int i = st + p; i < n; i++)
   {
      double d = c[i] - c[i - 1];
      ag = (ag * (p - 1) + MathMax(d, 0)) / p; al = (al * (p - 1) + MathMax(-d, 0)) / p;
      prev = rsi; rsi = al == 0 ? 100 : 100 - 100 / (1 + ag / al);
   }
   prevOut = prev;
   return rsi;
}
double SlowK(const double &h[], const double &l[], const double &c[], const int n, const int k, const int slow)
{
   double s = 0;
   for(int j = n - slow; j < n; j++)
   {
      double hh = h[j], ll = l[j];
      for(int i = j - k + 1; i <= j; i++) { hh = MathMax(hh, h[i]); ll = MathMin(ll, l[i]); }
      s += (hh - ll > 0) ? 100.0 * (c[j] - ll) / (hh - ll) : 50.0;
   }
   return s / slow;
}
double CCI(const double &h[], const double &l[], const double &c[], const int n, const int p)
{
   double tp[]; ArrayResize(tp, p);
   double m = 0;
   for(int i = 0; i < p; i++) { int j = n - p + i; tp[i] = (h[j] + l[j] + c[j]) / 3.0; m += tp[i]; }
   m /= p;
   double md = 0;
   for(int i = 0; i < p; i++) md += MathAbs(tp[i] - m);
   md /= p;
   return md > 0 ? (tp[p - 1] - m) / (0.015 * md) : 0.0;
}
double ATR(const double &h[], const double &l[], const double &c[], const int n, const int p)
{
   double s = 0;
   for(int i = n - p; i < n; i++) s += MathMax(h[i], c[i - 1]) - MathMin(l[i], c[i - 1]);
   return s / p;
}

//+------------------------------------------------------------------+
//| daily decision for one market                                    |
//+------------------------------------------------------------------+
void Decide(const int m, const datetime now, const datetime todayLoc)
{
   CMarket *mk = GetPointer(g_mk[m]);
   FillCache(g_mk[m], todayLoc);
   SSess today;
   if(!BuildSess(g_mk[m], todayLoc, today, now)) { mk.status = "no cash session today (holiday?)"; return; }
   double bid = SymBid(mk.sym), ask = SymAsk(mk.sym);
   if(bid <= 0.0 || ask <= 0.0) { mk.status = "no price"; return; }
   today.c = bid; today.h = MathMax(today.h, bid); today.l = MathMin(today.l, bid);

   int nb = ArraySize(mk.bars);
   int need = MathMax(InpTrendMA, 30) + 2;
   if(nb + 1 < need) { mk.status = StringFormat("building history: %d / %d sessions", nb + 1, need); return; }
   int n = MathMin(nb, 300) + 1;
   double H[], L[], C[];
   ArrayResize(H, n); ArrayResize(L, n); ArrayResize(C, n);
   for(int i = 0; i < n - 1; i++) { SSess s = mk.bars[nb - (n - 1) + i]; H[i] = s.h; L[i] = s.l; C[i] = s.c; }
   H[n - 1] = today.h; L[n - 1] = today.l; C[n - 1] = today.c;

   double c = C[n - 1], yh = H[n - 2];
   double maT = SMA(C, n, InpTrendMA), maF = SMA(C, n, InpPB_FastMA);
   double rp; double rsi = RSIw(C, n, InpPB_RSI, rp);
   double k  = SlowK(H, L, C, n, InpSTO_K, InpSTO_Slow);
   double cci = CCI(H, L, C, n, InpCCI_Period);
   double atr = ATR(H, L, C, n, InpATRPeriod);
   double lowest = C[n - 2];
   for(int i = n - 1 - InpNDL_Days; i < n - 1; i++) lowest = MathMin(lowest, C[i]);
   mk.status = StringFormat("close %s  MA200 %s  %%K %.0f  CCI %.0f  RSI5 %.0f", DoubleToString(c, SymDg(mk.sym)),
                            DoubleToString(maT, SymDg(mk.sym)), k, cci, rsi);

   bool use[NS]; use[0] = InpUseNDL; use[1] = InpUseSTO; use[2] = InpUseCCI; use[3] = InpUsePB;
   bool sig[NS], ex[NS];
   sig[0] = (c < lowest) && (c > maT);
   sig[1] = (k < InpSTO_Level);
   sig[2] = (cci < InpCCI_Level);
   sig[3] = (c > maT) && (c < maF) && (rsi < InpPB_RSIIn);
   ex[0] = ex[1] = ex[2] = (c > yh);
   ex[3] = (rsi > InpPB_RSIOut);
   string val[NS];
   val[0] = StringFormat("close below %d-day low, above MA%d", InpNDL_Days, InpTrendMA);
   val[1] = StringFormat("%%K %.1f < %.0f", k, InpSTO_Level);
   val[2] = StringFormat("CCI %.0f < %.0f", cci, InpCCI_Level);
   val[3] = StringFormat("RSI5 %.1f < %.0f, below MA%d", rsi, InpPB_RSIIn, InpPB_FastMA);

   for(int s = 0; s < NS; s++)
   {
      long mg = Magic(s, m);
      ulong tk = FindPos(mk.sym, mg);
      string tag = SN[s] + "_" + mk.sym;
      if(tk > 0)
      {
         if(ex[s])
         {
            g_tr.SetExpertMagicNumber((ulong)mg);
            if(g_tr.PositionClose(tk)) VLog(StringFormat("[%s] exit at %s", tag, DoubleToString(bid, SymDg(mk.sym))));
            else PrintFormat("[%s] exit FAILED: %u", tag, g_tr.ResultRetcode());
         }
         continue;                                            // never re-enter on the exit day
      }
      if(!use[s] || !sig[s]) continue;
      double sl = (InpStopATR > 0.0) ? NormP(mk.sym, ask - InpStopATR * atr) : 0.0;
      if(InpStopATR > 0.0 && sl >= bid - MinDist(mk.sym)) continue;
      if(InpStopATR <= 0.0 && InpRiskMode != RISK_LOT) { Print("No stop: use lot mode."); continue; }
      double risk;
      double lots = CalcLots(mk.sym, ask, sl, Mult(s), tag, risk);
      if(lots <= 0.0) continue;
      g_tr.SetExpertMagicNumber((ulong)mg);
      g_tr.SetTypeFillingBySymbol(mk.sym);
      if(g_tr.Buy(lots, mk.sym, 0.0, sl, 0.0, StringFormat("%s r=%.2f", tag, risk)))
      {
         DArrow(mk.sym, PFX + tag + (string)(long)now, now, today.l, 233, CLR_LONG, ANCHOR_TOP);
         DText(mk.sym, PFX + tag + "t" + (string)(long)now, now, today.l, SN[s] + ": " + val[s], CLR_ACC, ANCHOR_UPPER);
         VLog(StringFormat("[%s] BUY %.2f lots, %s, stop %s", tag, lots, val[s], DoubleToString(sl, SymDg(mk.sym))));
      }
      else PrintFormat("[%s] buy FAILED: %u (%s)", tag, g_tr.ResultRetcode(), g_tr.ResultRetcodeDescription());
   }
}

//+------------------------------------------------------------------+
//| events                                                           |
//+------------------------------------------------------------------+
void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &request, const MqlTradeResult &result)
{
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD || !HistoryDealSelect(trans.deal)) return;
   long mg = HistoryDealGetInteger(trans.deal, DEAL_MAGIC);
   if(mg < InpMagicBase || mg >= InpMagicBase + 10 * NS) return;
   if(HistoryDealGetInteger(trans.deal, DEAL_ENTRY) != DEAL_ENTRY_OUT) return;
   int k = (int)((mg - InpMagicBase) / 10);
   long pid = HistoryDealGetInteger(trans.deal, DEAL_POSITION_ID);
   double net = HistoryDealGetDouble(trans.deal, DEAL_PROFIT) + HistoryDealGetDouble(trans.deal, DEAL_SWAP) + HistoryDealGetDouble(trans.deal, DEAL_COMMISSION);
   double risk = 0.0;
   string sym = HistoryDealGetString(trans.deal, DEAL_SYMBOL);
   double xp = HistoryDealGetDouble(trans.deal, DEAL_PRICE);
   datetime xt = (datetime)HistoryDealGetInteger(trans.deal, DEAL_TIME);
   if(HistorySelectByPosition(pid))
      for(int i = 0; i < HistoryDealsTotal(); i++)
      {
         ulong d = HistoryDealGetTicket(i);
         if(d == 0 || HistoryDealGetInteger(d, DEAL_ENTRY) != DEAL_ENTRY_IN) continue;
         net += HistoryDealGetDouble(d, DEAL_COMMISSION);
         string cm = HistoryDealGetString(d, DEAL_COMMENT);
         int p = StringFind(cm, "r=");
         if(p >= 0) risk = StringToDouble(StringSubstr(cm, p + 2));
      }
   if(risk > 0.0 && k >= 0 && k < NS)
   {
      double R = net / risk;
      AddStat(k, R);
      DArrow(sym, PFX + "x" + (string)pid, xt, xp, 251, R >= 0 ? CLR_LONG : CLR_SHORT, ANCHOR_BOTTOM);
      DText(sym, PFX + "xt" + (string)pid, xt, xp, StringFormat("  %s %+.2fR", SN[k], R), R >= 0 ? CLR_LONG : CLR_SHORT, ANCHOR_LEFT);
   }
}

bool SetupMarket(const int m, const bool on, const string sym, const int zone, const string op, const string cl)
{
   g_mk[m].on = false;
   g_mk[m].zone = zone; g_mk[m].openMin = ParseHHMM(op); g_mk[m].closeMin = ParseHHMM(cl);
   if(!on) { g_mk[m].sym = sym; return true; }
   if(g_mk[m].openMin < 0 || g_mk[m].closeMin <= g_mk[m].openMin) { PrintFormat("Market %d: invalid session times.", m + 1); return false; }
   string s = sym;
   if(!SymbolSelect(s, true))
   {
      string alt[] = {"GER40", "DAX40", "DE40", "GER30", "US500", "SP500", "SPX500", "USTEC", "NAS100", "US100"};
      s = "";
      // only aliases of the same family
      bool dax = (StringFind(sym, "40") >= 0 || StringFind(sym, "DAX") >= 0 || StringFind(sym, "30") >= 0);
      bool spx = (StringFind(sym, "500") >= 0);
      for(int i = 0; i < ArraySize(alt); i++)
      {
         bool ad = (StringFind(alt[i], "40") >= 0 || StringFind(alt[i], "30") >= 0), as = (StringFind(alt[i], "500") >= 0);
         bool fam = dax ? ad : spx ? as : (!ad && !as);
         if(fam && SymbolSelect(alt[i], true)) { s = alt[i]; break; }
      }
      if(s == "") { PrintFormat("Market %d: symbol '%s' not found - switched off.", m + 1, sym); g_mk[m].sym = sym; return true; }
   }
   g_mk[m].sym = s; g_mk[m].on = true; g_mk[m].status = "waiting for the cash close";
   PrintFormat("Market %d: %s, session %s-%s %s time", m + 1, s, op, cl, zone == ZONE_NY ? "New York" : "Frankfurt");
   return true;
}
int OnInit()
{
   ChartSetInteger(0, CHART_SHOW_GRID, false);
   g_tester = (bool)MQLInfoInteger(MQL_TESTER);
   bool visual = (bool)MQLInfoInteger(MQL_VISUAL_MODE), optim = (bool)MQLInfoInteger(MQL_OPTIMIZATION);
   g_draw  = InpDraw && !optim && (!g_tester || visual);
   g_panel = InpShowPanel && !optim && (!g_tester || visual);
   if(!SetupMarket(0, InpM1_On, InpM1_Sym, InpM1_Zone, InpM1_Open, InpM1_Close)) return INIT_PARAMETERS_INCORRECT;
   if(!SetupMarket(1, InpM2_On, InpM2_Sym, InpM2_Zone, InpM2_Open, InpM2_Close)) return INIT_PARAMETERS_INCORRECT;
   if(!SetupMarket(2, InpM3_On, InpM3_Sym, InpM3_Zone, InpM3_Open, InpM3_Close)) return INIT_PARAMETERS_INCORRECT;
   if(!g_mk[0].on && !g_mk[1].on && !g_mk[2].on) { Print("No market switched on / found."); return INIT_PARAMETERS_INCORRECT; }
   if(InpTrendMA < 2 || InpNDL_Days < 2 || InpSTO_K < 2 || InpSTO_Slow < 1 || InpCCI_Period < 2 || InpPB_RSI < 2 || InpATRPeriod < 2)
   { Print("A period input is out of range."); return INIT_PARAMETERS_INCORRECT; }
   g_tr.SetDeviationInPoints((ulong)InpSlippagePts);
   for(int k = 0; k < NS; k++) ZeroMemory(g_st[k]);
   if(AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING) Print("WARNING: this EA expects a hedging account.");
   if(!g_tester) EventSetTimer(1);
   PrintFormat("QS_SwingMR v1.00 | NDL %s STO %s CCI %s PB %s | risk mode %d (cash %.0f, %.2f%%) | stop %.1f x ATR",
               InpUseNDL ? "on" : "off", InpUseSTO ? "on" : "off", InpUseCCI ? "on" : "off", InpUsePB ? "on" : "off",
               (int)InpRiskMode, InpRiskCash, InpRiskPct, InpStopATR);
   Panel();
   return INIT_SUCCEEDED;
}
void OnDeinit(const int reason)
{
   EventKillTimer();
   for(int k = 0; k < NS; k++) PrintFormat("RESULT %s: %s", SL_[k], StatLine(k));
   if(!g_tester) ObjectsDeleteAll(0, PFX + "p_");
}
void OnTick()
{
   datetime now = TimeCurrent();
   for(int m = 0; m < NM; m++)
   {
      if(!g_mk[m].on) continue;
      datetime loc = ToZone(now, g_mk[m].zone);
      int dw = DOW(loc);
      if(dw == 0 || dw == 6) continue;
      long day = (long)loc / 86400;
      if(day == g_mk[m].doneDay) continue;
      int tm = TOD(loc), dec = g_mk[m].closeMin - InpDecideMin;
      if(tm < dec) continue;
      g_mk[m].doneDay = day;                                  // one decision per day (also if late or failed)
      if(tm > dec + InpWindowMin) { g_mk[m].status = "decision window missed today"; continue; }
      Decide(m, now, (datetime)(day * 86400));
   }
   Panel();
}
void OnTimer() { OnTick(); }
double OnTester() { double s = 0; for(int k = 0; k < NS; k++) s += g_st[k].sumR; return s; }
//+------------------------------------------------------------------+
