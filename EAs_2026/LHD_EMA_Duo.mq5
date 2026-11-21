//+------------------------------------------------------------------+
//| LHD_EMA_Duo.mq5                                                   |
//| v1.00 -- daily-level breakout with a D1 EMA200 direction filter,  |
//|          two symbols (USTEC + gold), as tested in                 |
//|          research/lhd_ustec (variant B, chosen on 2013/2008-2019, |
//|          passed once on 2020-2026).                               |
//|                                                                    |
//| Each server day (Mon-Fri), when the slot has nothing active       |
//| (no position, no pending order):                                  |
//|  - buy stop at yesterday's high + offset, only if yesterday's     |
//|    close > its EMA200 (D1) and ask < that level;                  |
//|  - sell stop at yesterday's low - offset, only if yesterday's     |
//|    close < its EMA200 and bid > that level.                       |
//|  - Stop distance: % of yesterday's mid price, or x ATR(14, D1,    |
//|    Wilder). Target = RR x stop distance. Optional trailing:       |
//|    once 1 R in profit, the stop trails 1 R behind the best price  |
//|    of closed M1 bars.                                             |
//|  - No OCO: both stops can fill. Pendings stay until filled, the   |
//|    Friday 18:00-19:00 cleanup or the Monday cleanup (as the       |
//|    original LH code). Positions are held until SL / TP.           |
//| Tested settings (server time New York + 7, e.g. Tickmill/Vantage):|
//|  USTEC: stop 0.5 % of price, TP 3 R, no trailing.                 |
//|  XAUUSD: stop 0.5 x ATR(14), TP 3 R + trailing.                   |
//+------------------------------------------------------------------+
#property copyright "Elyse"
#property version   "1.00"
#property description "Daily high/low breakout with D1 EMA200 filter, USTEC + XAUUSD (tested settings)"

#include <Trade\Trade.mqh>

enum ERiskMode { RISK_PERCENT = 0,  // % of equity per trade
                 RISK_CASH    = 1,  // Fixed cash per trade
                 RISK_LOT     = 2   // Fixed lot per trade
               };
enum EStopMode { STOP_PCT = 0,      // % of price
                 STOP_ATR = 1       // x ATR(14, D1)
               };
enum EMinLot   { MINLOT_SKIP = 0,   // Skip the trade (keeps the risk as set)
                 MINLOT_USE  = 1    // Use the minimum lot (risks more than set)
               };

input group "========== SLOT 1 (USTEC) =========="
input bool      InpS1_On        = true;              // Trade slot 1
input string    InpS1_Symbol    = "USTEC";           // Symbol (exact Market Watch name)
input string    InpS1_Alt       = "NAS100,US100,USTEC.x,NAS100.x,US100.cash,USTECH"; // Other names to try
input EStopMode InpS1_StopMode  = STOP_PCT;          // Stop distance type
input double    InpS1_StopVal   = 0.5;               // Stop: % of price, or x ATR
input double    InpS1_RR        = 3.0;               // Take profit, x stop distance
input bool      InpS1_Trail     = false;             // Trailing stop (start at 1 R, trail 1 R)
input bool      InpS1_EMAFilter = true;              // D1 EMA200 direction filter
input double    InpS1_Offset    = 0.10;              // Entry offset beyond the level (price units)
input double    InpS1_RiskMult  = 1.0;               // Risk multiplier
input long      InpS1_Magic     = 26112101;          // Magic number

input group "========== SLOT 2 (GOLD) =========="
input bool      InpS2_On        = true;              // Trade slot 2
input string    InpS2_Symbol    = "XAUUSD";          // Symbol (exact Market Watch name)
input string    InpS2_Alt       = "XAUUSD.x,GOLD,XAUUSD.cash,XAUUSDm,XAUUSD+";  // Other names to try
input EStopMode InpS2_StopMode  = STOP_ATR;          // Stop distance type
input double    InpS2_StopVal   = 0.5;               // Stop: % of price, or x ATR
input double    InpS2_RR        = 3.0;               // Take profit, x stop distance
input bool      InpS2_Trail     = true;              // Trailing stop (start at 1 R, trail 1 R)
input bool      InpS2_EMAFilter = true;              // D1 EMA200 direction filter
input double    InpS2_Offset    = 0.10;              // Entry offset beyond the level (price units)
input double    InpS2_RiskMult  = 1.0;               // Risk multiplier
input long      InpS2_Magic     = 26112102;          // Magic number

input group "========== COMMON =========="
input int       InpEMAPeriod    = 200;               // EMA period (D1 closes)
input int       InpATRPeriod    = 14;                // ATR period (D1, Wilder)
input int       InpFriCleanFrom = 18;                // Friday: delete pendings from this server hour
input int       InpFriCleanTo   = 19;                // ... until this server hour

input group "========== RISK (per trade) =========="
input ERiskMode InpRiskMode     = RISK_PERCENT;      // Risk mode
input double    InpRiskPct      = 0.5;               // % mode: risk per trade (of equity)
input double    InpRiskCash     = 100.0;             // Cash mode: risk per trade
input double    InpFixedLot     = 0.10;              // Lot mode: lots per trade
input EMinLot   InpMinLotRule   = MINLOT_SKIP;       // When the risk needs less than the minimum lot
input double    InpMaxRiskTradePct = 0.0;            // Skip a trade risking more than this % of equity (0 = off)
input int       InpSlippagePts  = 30;                // Max slippage (points)

input group "========== VISUALS =========="
input bool      InpShowPanel    = true;              // Status panel
input bool      InpVerbose      = false;             // Print every decision

#define CLR_TEXT   C'220,224,232'
#define CLR_MUTED  C'130,138,152'
#define CLR_ACC    C'255,183,77'
const string PFX = "LHE_";
bool g_tester = false;

//+------------------------------------------------------------------+
//| helpers (same as RangeBreakout_Duo)                              |
//+------------------------------------------------------------------+
void VLog(const string m) { if(InpVerbose) Print(m); }
int ParseHHMM(const string s)
{
   string t = s; StringTrimLeft(t); StringTrimRight(t);
   string p[];
   if(StringSplit(t, ':', p) != 2) return -1;
   int h = (int)StringToInteger(p[0]), m = (int)StringToInteger(p[1]);
   if(h < 0 || h > 23 || m < 0 || m > 59) return -1;
   return h * 60 + m;
}
string HHMM(const int m) { return StringFormat("%02d:%02d", m / 60, m % 60); }
int    DOW(const datetime t) { MqlDateTime s; TimeToStruct(t, s); return s.day_of_week; }
int    TOD(const datetime t) { return (int)(((long)t % 86400) / 60); }
long   DayNo(const datetime t) { return (long)t / 86400; }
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
string ResolveSym(const string want, const string altCsv)
{
   if(want != "" && SymbolSelect(want, true)) return want;
   string a[]; int n = StringSplit(altCsv, ',', a);
   for(int i = 0; i < n; i++)
   {
      string s = a[i]; StringTrimLeft(s); StringTrimRight(s);
      if(s != "" && SymbolSelect(s, true)) return s;
   }
   return "";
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
// lots for one trade; 0 = do not trade. riskMoney = money lost at the stop with those lots
double CalcLots(const string s, const bool isBuy, const double entry, const double sl, const double mult,
                const string tag, double &riskMoney)
{
   riskMoney = 0.0;
   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   double perLot = LossMoney(s, isBuy, 1.0, entry, sl);
   if(perLot <= 0.0 || eq <= 0.0 || mult <= 0.0) return 0.0;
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
   if(lots < mn - 1e-9)
   {
      if(InpMinLotRule == MINLOT_SKIP)
      {
         PrintFormat("[%s] skipped: the risk needs %.4f lots, under the %.2f minimum (min-lot rule = skip)", tag, lots, mn);
         return 0.0;
      }
      lots = mn;
   }
   if(lots > mx) lots = mx;
   lots = NormalizeDouble(lots, vd);
   riskMoney = lots * perLot;
   if(InpMaxRiskTradePct > 0.0 && riskMoney / eq * 100.0 > InpMaxRiskTradePct + 1e-9)
   {
      PrintFormat("[%s] skipped: %.2f lots would risk %.2f%% (cap %.2f%%)", tag, lots, riskMoney / eq * 100.0, InpMaxRiskTradePct);
      riskMoney = 0.0; return 0.0;
   }
   return lots;
}

//+------------------------------------------------------------------+
//| drawing (only on the chart's own symbol)                         |
//+------------------------------------------------------------------+
void ObjBase(const string n, const color c)
{
   ObjectSetInteger(0, n, OBJPROP_COLOR, c);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
}
void DSeg(const string n, const datetime t1, const double p1, const datetime t2, const double p2, const color c)
{
   if(ObjectFind(0, n) < 0) { if(!ObjectCreate(0, n, OBJ_TREND, 0, t1, p1, t2, p2)) return; }
   else { ObjectMove(0, n, 0, t1, p1); ObjectMove(0, n, 1, t2, p2); }
   ObjectSetInteger(0, n, OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, n, OBJPROP_STYLE, STYLE_DASH);
   ObjectSetInteger(0, n, OBJPROP_WIDTH, 1);
   ObjBase(n, c);
}
void DBox(const string n, const datetime t1, const double p1, const datetime t2, const double p2, const color c)
{
   if(ObjectFind(0, n) < 0 && !ObjectCreate(0, n, OBJ_RECTANGLE, 0, t1, p1, t2, p2)) return;
   ObjectSetInteger(0, n, OBJPROP_FILL, true);
   ObjectSetInteger(0, n, OBJPROP_BACK, true);
   ObjBase(n, c);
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
void PText(const string n, const int x, const int y, const string txt, const color c, const int size)
{
   if(ObjectFind(0, n) < 0) ObjectCreate(0, n, OBJ_LABEL, 0, 0, 0);
   ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, x); ObjectSetInteger(0, n, OBJPROP_YDISTANCE, y);
   ObjectSetString(0, n, OBJPROP_TEXT, txt);     ObjectSetString(0, n, OBJPROP_FONT, "Consolas");
   ObjectSetInteger(0, n, OBJPROP_FONTSIZE, size); ObjectSetInteger(0, n, OBJPROP_COLOR, c);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false); ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
}


//+------------------------------------------------------------------+
//| D1 reference values of the last closed day                       |
//+------------------------------------------------------------------+
// yesterday's high/low/close, Wilder ATR and EMA of D1 closes (both from the oldest available D1 bar,
// like the research code); false if not enough history
bool DailyRef(const string s, double &h, double &l, double &c, double &atr, double &ema, bool &emaReady)
{
   MqlRates d[];
   ArraySetAsSeries(d, false);
   int got = CopyRates(s, PERIOD_D1, 1, 3000, d);              // closed days, oldest first
   if(got < InpATRPeriod + 2) return false;
   h = d[got - 1].high; l = d[got - 1].low; c = d[got - 1].close;
   // Wilder ATR: seed = first TR, then a = a + (tr - a) / n   (pandas ewm alpha=1/n, adjust=False)
   double a = d[0].high - d[0].low;
   for(int i = 1; i < got; i++)
   {
      double pc = d[i - 1].close;
      double tr = MathMax(d[i].high - d[i].low, MathMax(MathAbs(d[i].high - pc), MathAbs(d[i].low - pc)));
      a += (tr - a) / InpATRPeriod;
   }
   atr = a;
   double k = 2.0 / (InpEMAPeriod + 1.0), e = d[0].close;
   for(int i = 1; i < got; i++) e += k * (d[i].close - e);
   ema = e;
   emaReady = (got >= InpEMAPeriod + 100);                   // research needed ~300 days of warm-up
   return true;
}

//+------------------------------------------------------------------+
//| one symbol = one slot                                            |
//+------------------------------------------------------------------+
class CSlot
{
public:
   bool      on;
   int       id;
   string    sym, tag, status;
   EStopMode smode;
   double    sval, rr, off, mult;
   bool      trail, emaF;
   long      magic;
   CTrade    tr;
   long      day;
   bool      placed;
   datetime  lastM1;
   int       n, w; double sumR, gw, gl, peak, dd;

   CSlot() { on = false; sym = ""; day = -1; placed = true; lastM1 = 0; status = "off";
             n = 0; w = 0; sumR = 0; gw = 0; gl = 0; peak = 0; dd = 0; }

   bool Init(const int k, const bool use, const string want, const string alt, const EStopMode sm, const double sv,
             const double r, const bool trl, const bool ef, const double of, const double rm, const long mg)
   {
      id = k; on = use; tag = StringFormat("S%d", k);
      if(!on) return true;
      sym = ResolveSym(want, alt);
      if(sym == "") { PrintFormat("[%s] symbol '%s' not found (also tried: %s).", tag, want, alt); return false; }
      if(sv <= 0.0 || r <= 0.0) { PrintFormat("[%s] stop value and RR must be > 0.", tag); return false; }
      smode = sm; sval = sv; rr = r; trail = trl; emaF = ef; off = MathMax(0.0, of); mult = rm; magic = mg;
      tag = StringFormat("S%d %s", k, sym);
      tr.SetExpertMagicNumber((ulong)magic); tr.SetDeviationInPoints((ulong)InpSlippagePts); tr.SetTypeFillingBySymbol(sym);
      status = "waiting for the next day";
      return true;
   }

   int CountPos()
   {
      int c = 0;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong tk = PositionGetTicket(i);
         if(tk != 0 && PositionGetInteger(POSITION_MAGIC) == magic && PositionGetString(POSITION_SYMBOL) == sym) c++;
      }
      return c;
   }
   int CountOrd()
   {
      int c = 0;
      for(int i = OrdersTotal() - 1; i >= 0; i--)
      {
         ulong tk = OrderGetTicket(i);
         if(tk != 0 && OrderGetInteger(ORDER_MAGIC) == magic && OrderGetString(ORDER_SYMBOL) == sym) c++;
      }
      return c;
   }
   void DeletePendings(const string why)
   {
      for(int i = OrdersTotal() - 1; i >= 0; i--)
      {
         ulong tk = OrderGetTicket(i);
         if(tk == 0 || OrderGetInteger(ORDER_MAGIC) != magic || OrderGetString(ORDER_SYMBOL) != sym) continue;
         if(!tr.OrderDelete(tk)) PrintFormat("[%s] delete #%I64u (%s) failed: %u", tag, tk, why, tr.ResultRetcode());
         else VLog("[" + tag + "] pending deleted: " + why);
      }
   }

   bool PlaceStop(const bool buy, const double lv, const double d)
   {
      double sl = NormP(sym, buy ? lv - d : lv + d), tp = NormP(sym, buy ? lv + rr * d : lv - rr * d);
      double risk;
      double lots = CalcLots(sym, buy, lv, sl, mult, tag, risk);
      if(lots <= 0.0) return false;
      // comment: risk money and the stop distance (needed for trailing)
      string cm = StringFormat("LHE%d r=%.2f d=%s", id, risk, DoubleToString(d, SymDg(sym)));
      bool ok = buy ? tr.BuyStop(lots, lv, sym, sl, tp, ORDER_TIME_GTC, 0, cm)
                    : tr.SellStop(lots, lv, sym, sl, tp, ORDER_TIME_GTC, 0, cm);
      if(!ok) PrintFormat("[%s] %s stop FAILED: %u (%s)", tag, buy ? "buy" : "sell", tr.ResultRetcode(), tr.ResultRetcodeDescription());
      else VLog(StringFormat("[%s] %s stop %.2f lots @ %s sl %s tp %s", tag, buy ? "buy" : "sell", lots,
                             DoubleToString(lv, SymDg(sym)), DoubleToString(sl, SymDg(sym)), DoubleToString(tp, SymDg(sym))));
      return ok;
   }

   void TryPlace()
   {
      double h, l, c, atr, ema; bool emaReady;
      if(!DailyRef(sym, h, l, c, atr, ema, emaReady)) { status = "waiting for D1 history"; return; }
      bool okL = true, okS = true;
      if(emaF)
      {
         if(!emaReady) { placed = true; status = "no trade: not enough D1 bars for the EMA"; return; }
         okL = (c > ema); okS = (c < ema);
      }
      double d = (smode == STOP_PCT) ? sval / 100.0 * (h + l) / 2.0 : sval * atr;
      if(!(d > 0.0)) { placed = true; status = "no trade: stop distance 0"; return; }
      double ask = SymAsk(sym), bid = SymBid(sym), minD = MinDist(sym);
      if(ask <= 0.0 || bid <= 0.0) return;                               // no quote yet: try again
      double bLv = NormP(sym, h + off), sLv = NormP(sym, l - off);
      bool any = false;
      if(okL && ask < bLv && bLv > ask + minD) any = PlaceStop(true, bLv, d) || any;
      if(okS && bid > sLv && sLv < bid - minD) any = PlaceStop(false, sLv, d) || any;
      placed = true;
      status = StringFormat("%s  ref H %s / L %s  EMA %s  stop %s", any ? "orders placed" : "nothing placed",
                            DoubleToString(h, SymDg(sym)), DoubleToString(l, SymDg(sym)),
                            emaF ? (okL ? "up -> longs" : okS ? "down -> shorts" : "flat") : "off", DoubleToString(d, SymDg(sym)));
   }

   // trailing on closed M1 bars: once 1 R in profit, SL = best price - 1 R (long) / + 1 R (short)
   void Trail()
   {
      if(!trail) return;
      datetime m1 = iTime(sym, PERIOD_M1, 0);
      if(m1 == 0 || m1 == lastM1) return;
      lastM1 = m1;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong tk = PositionGetTicket(i);
         if(tk == 0 || PositionGetInteger(POSITION_MAGIC) != magic || PositionGetString(POSITION_SYMBOL) != sym) continue;
         string cm = PositionGetString(POSITION_COMMENT);
         int p = StringFind(cm, "d=");
         if(p < 0) continue;
         double d = StringToDouble(StringSubstr(cm, p + 2));
         if(d <= 0.0) continue;
         bool buy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
         double ent = PositionGetDouble(POSITION_PRICE_OPEN), sl = PositionGetDouble(POSITION_SL), tp = PositionGetDouble(POSITION_TP);
         datetime ot = (datetime)PositionGetInteger(POSITION_TIME);
         MqlRates r[];
         int got = CopyRates(sym, PERIOD_M1, ot - ot % 60, m1 - 1, r);     // closed M1 bars from the entry bar on
         if(got <= 0) continue;
         double best = ent, pt = SymPt(sym);
         for(int q = 0; q < got; q++)
         {
            if(buy) best = MathMax(best, r[q].high);
            else    best = MathMin(best, r[q].low + r[q].spread * pt);      // ask low ~ bid low + spread
         }
         double nsl;
         if(buy)
         {
            if(best - ent < d) continue;
            nsl = NormP(sym, best - d);
            if(nsl <= sl + pt / 2 || nsl >= SymBid(sym) - MinDist(sym)) continue;
         }
         else
         {
            if(ent - best < d) continue;
            nsl = NormP(sym, best + d);
            if((sl > 0.0 && nsl >= sl - pt / 2) || nsl <= SymAsk(sym) + MinDist(sym)) continue;
         }
         if(!tr.PositionModify(tk, nsl, tp)) PrintFormat("[%s] trail #%I64u failed: %u", tag, tk, tr.ResultRetcode());
      }
   }

   void Process()
   {
      if(!on) return;
      datetime now = TimeCurrent();
      long d = DayNo(now);
      int dow = DOW(now), hr = (int)((long)now % 86400 / 3600);
      bool friWin = (dow == 5 && hr >= InpFriCleanFrom && hr < InpFriCleanTo);
      if(d != day)
      {
         day = d; placed = false;
         if(dow == 1 && CountOrd() > 0) DeletePendings("Monday cleanup");
      }
      if(dow == 0 || dow == 6) { status = "weekend"; return; }
      if(friWin && CountOrd() > 0) DeletePendings("Friday cleanup");
      Trail();
      if(placed || friWin) return;
      if(CountPos() > 0 || CountOrd() > 0) { status = "active: new levels wait until nothing is open or pending"; return; }
      TryPlace();
   }

   void AddStat(const double R)
   {
      n++; sumR += R;
      if(R > 0) { w++; gw += R; } else gl -= R;
      peak = MathMax(peak, sumR); dd = MathMax(dd, peak - sumR);
   }
   string StatLine()
   {
      if(n == 0) return "no closed trades yet";
      return StringFormat("%d trades  win %.0f%%  %+.1fR  PF %.2f  DD %.1fR", n, 100.0 * w / n, sumR, gl > 0 ? gw / gl : 0.0, dd);
   }
};

CSlot g_s[2];

void Panel()
{
   if(!InpShowPanel || (g_tester && !MQLInfoInteger(MQL_VISUAL_MODE))) return;
   int x = 12, y = 24, wdt = 520, row = 16;
   PRect(PFX + "bg", x, y, wdt, 30 + 6 * row + 12, C'18,22,30', C'52,62,80');
   PText(PFX + "t0", x + 10, y + 8, "LHD EMA DUO   server " + TimeToString(TimeCurrent(), TIME_MINUTES), CLR_ACC, 10);
   int yy = y + 30;
   for(int k = 0; k < 2; k++)
   {
      string head = g_s[k].on ? StringFormat("%s  stop %s %.2f  TP %.1fR  trail %s  EMA %s", g_s[k].tag,
                                             g_s[k].smode == STOP_PCT ? "%" : "xATR", g_s[k].sval, g_s[k].rr,
                                             g_s[k].trail ? "on" : "off", g_s[k].emaF ? "on" : "off")
                              : StringFormat("S%d  off", k + 1);
      PText(PFX + "h" + (string)k, x + 10, yy, head, g_s[k].on ? CLR_TEXT : CLR_MUTED, 9); yy += row;
      PText(PFX + "s" + (string)k, x + 22, yy, g_s[k].on ? g_s[k].status : "", CLR_MUTED, 8); yy += row;
      PText(PFX + "r" + (string)k, x + 22, yy, g_s[k].on ? g_s[k].StatLine() : "", CLR_MUTED, 8); yy += row + 2;
   }
   ChartRedraw(0);
}

int OnInit()
{
   ChartSetInteger(0, CHART_SHOW_GRID, false);
   g_tester = (bool)MQLInfoInteger(MQL_TESTER);
   if(!InpS1_On && !InpS2_On) { Print("Both slots are switched off."); return INIT_PARAMETERS_INCORRECT; }
   if(InpEMAPeriod < 2 || InpATRPeriod < 2) { Print("EMA / ATR periods must be >= 2."); return INIT_PARAMETERS_INCORRECT; }
   if(!g_s[0].Init(1, InpS1_On, InpS1_Symbol, InpS1_Alt, InpS1_StopMode, InpS1_StopVal, InpS1_RR, InpS1_Trail,
                   InpS1_EMAFilter, InpS1_Offset, InpS1_RiskMult, InpS1_Magic)) return INIT_PARAMETERS_INCORRECT;
   if(!g_s[1].Init(2, InpS2_On, InpS2_Symbol, InpS2_Alt, InpS2_StopMode, InpS2_StopVal, InpS2_RR, InpS2_Trail,
                   InpS2_EMAFilter, InpS2_Offset, InpS2_RiskMult, InpS2_Magic)) return INIT_PARAMETERS_INCORRECT;
   if(InpS1_On && InpS2_On && InpS1_Magic == InpS2_Magic) { Print("Slots need different magic numbers."); return INIT_PARAMETERS_INCORRECT; }
   for(int k = 0; k < 2; k++)
      if(g_s[k].on)
      {
         iTime(g_s[k].sym, PERIOD_D1, 0); iTime(g_s[k].sym, PERIOD_M1, 0);           // start history download
         PrintFormat("[%s] stop %s %.2f, TP %.1f R, trailing %s, EMA%d filter %s, magic %I64d", g_s[k].tag,
                     g_s[k].smode == STOP_PCT ? "% of price" : "x ATR", g_s[k].sval, g_s[k].rr,
                     g_s[k].trail ? "on" : "off", InpEMAPeriod, g_s[k].emaF ? "on" : "off", g_s[k].magic);
      }
   EventSetTimer(1);
   Panel();
   return INIT_SUCCEEDED;
}
void OnDeinit(const int reason) { EventKillTimer(); ObjectsDeleteAll(0, PFX); }
void OnTick()  { g_s[0].Process(); g_s[1].Process(); Panel(); }
void OnTimer() { g_s[0].Process(); g_s[1].Process(); Panel(); }

// R statistics when a trade closes (risk money from the entry comment)
void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &request, const MqlTradeResult &result)
{
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD || !HistoryDealSelect(trans.deal)) return;
   if(HistoryDealGetInteger(trans.deal, DEAL_ENTRY) != DEAL_ENTRY_OUT) return;
   long mg = HistoryDealGetInteger(trans.deal, DEAL_MAGIC); string sy = HistoryDealGetString(trans.deal, DEAL_SYMBOL);
   int k = -1;
   for(int i = 0; i < 2; i++) if(g_s[i].on && mg == g_s[i].magic && sy == g_s[i].sym) k = i;
   if(k < 0) return;
   long pid = HistoryDealGetInteger(trans.deal, DEAL_POSITION_ID);
   double net = HistoryDealGetDouble(trans.deal, DEAL_PROFIT) + HistoryDealGetDouble(trans.deal, DEAL_SWAP)
              + HistoryDealGetDouble(trans.deal, DEAL_COMMISSION), risk = 0.0;
   if(HistorySelectByPosition(pid))
      for(int i = 0; i < HistoryDealsTotal(); i++)
      {
         ulong dl = HistoryDealGetTicket(i);
         if(dl == 0 || HistoryDealGetInteger(dl, DEAL_ENTRY) != DEAL_ENTRY_IN) continue;
         net += HistoryDealGetDouble(dl, DEAL_COMMISSION);
         string cm = HistoryDealGetString(dl, DEAL_COMMENT);
         int p = StringFind(cm, "r=");
         if(p >= 0) risk = StringToDouble(StringSubstr(cm, p + 2));
      }
   if(risk > 0.0) g_s[k].AddStat(net / risk);
}
//+------------------------------------------------------------------+
