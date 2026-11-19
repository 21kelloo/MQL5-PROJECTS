//+------------------------------------------------------------------+
//| RangeBreakout_Duo.mq5                                             |
//| v1.00 -- the DE40 range breakout, standalone, for two symbols.    |
//|          Each symbol has its own range start, range end (order    |
//|          time) and close time, all in broker SERVER time.         |
//|                                                                    |
//| Rules per symbol (defaults = the posted DE40 rules for slot 1):   |
//|  - Range = highest high / lowest low of the M1 bars from range    |
//|    start to range end.                                            |
//|  - At range end: buy stop at the range high, sell stop at the     |
//|    range low (+/- optional offset). If price is already beyond a  |
//|    side, optionally enter at market.                              |
//|  - Stop loss = opposite side of the range (or the midpoint).      |
//|    Take profit = optional R multiple (0 = none, hold to close).   |
//|  - One fills -> the other is cancelled. One trade per day.        |
//|  - Close time: close the position and cancel unfilled orders.     |
//| Slot 2 default times are a placeholder (09:30-10:30 New York on a |
//| NY+7 server, close 15:45 NY) - they were NOT tested. Set your own.|
//+------------------------------------------------------------------+
#property copyright "Elyse"
#property version   "1.00"
#property description "Range breakout for two symbols, each with its own range start / end / close time (server time)"

#include <Trade\Trade.mqh>

enum ERiskMode { RISK_PERCENT = 0,  // % of equity per trade
                 RISK_CASH    = 1,  // Fixed cash per trade
                 RISK_LOT     = 2   // Fixed lot per trade
               };
enum EDir      { DIR_BOTH = 0,      // Long and short
                 DIR_LONG = 1,      // Long only
                 DIR_SHORT = 2      // Short only
               };
enum ESLMode   { SL_OPPOSITE = 0,   // Opposite side of the range
                 SL_MID      = 1    // Middle of the range
               };
enum EMinLot   { MINLOT_SKIP = 0,   // Skip the trade (keeps the risk as set)
                 MINLOT_USE  = 1    // Use the minimum lot (risks more than set)
               };

//--------------------------------------------------------------------
input group "========== SLOT 1 =========="
input bool   InpS1_On          = true;               // Trade slot 1
input string InpS1_Symbol      = "GER40";            // Symbol (exact Market Watch name)
input string InpS1_Alt         = "DE40,DAX40,GER40.x,DE40.x,GER40.cash,GER30"; // Other names to try if not found
input string InpS1_RangeStart  = "08:00";            // Range start (server time, HH:MM)
input string InpS1_RangeEnd    = "11:00";            // Range end = order time (server time)
input string InpS1_CloseTime   = "18:00";            // Close everything (server time)
input EDir   InpS1_Dir         = DIR_BOTH;           // Directions
input ESLMode InpS1_SL         = SL_OPPOSITE;        // Stop loss
input double InpS1_TP_RR       = 0.0;                // Take profit, x stop distance (0 = none, hold to close time)
input int    InpS1_OffsetPts   = 0;                  // Entry offset beyond the range (points)
input bool   InpS1_MarketIfBeyond = true;            // Enter at market if price is already beyond a side
input int    InpS1_MaxSpreadPts = 0;                 // Do not place orders if spread > this (points, 0 = off)
input double InpS1_RiskMult    = 1.0;                // Risk multiplier (x the risk below)
input long   InpS1_Magic       = 26111901;           // Magic number

input group "========== SLOT 2 =========="
input bool   InpS2_On          = true;               // Trade slot 2
input string InpS2_Symbol      = "USTEC";            // Symbol (exact Market Watch name)
input string InpS2_Alt         = "NAS100,US100,USTEC.x,NAS100.x,US100.cash,USTECH"; // Other names to try if not found
input string InpS2_RangeStart  = "16:30";            // Range start (server time, HH:MM)
input string InpS2_RangeEnd    = "17:30";            // Range end = order time (server time)
input string InpS2_CloseTime   = "22:45";            // Close everything (server time)
input EDir   InpS2_Dir         = DIR_BOTH;           // Directions
input ESLMode InpS2_SL         = SL_OPPOSITE;        // Stop loss
input double InpS2_TP_RR       = 0.0;                // Take profit, x stop distance (0 = none, hold to close time)
input int    InpS2_OffsetPts   = 0;                  // Entry offset beyond the range (points)
input bool   InpS2_MarketIfBeyond = true;            // Enter at market if price is already beyond a side
input int    InpS2_MaxSpreadPts = 0;                 // Do not place orders if spread > this (points, 0 = off)
input double InpS2_RiskMult    = 1.0;                // Risk multiplier (x the risk below)
input long   InpS2_Magic       = 26111902;           // Magic number

input group "========== COMMON =========="
input int    InpMaxLateMin     = 60;                 // Place orders at most this many minutes after range end (0 = until close time)

input group "========== RISK (per trade) =========="
input ERiskMode InpRiskMode    = RISK_PERCENT;       // Risk mode
input double InpRiskPct        = 0.5;                // % mode: risk per trade (of equity)
input double InpRiskCash       = 100.0;              // Cash mode: risk per trade
input double InpFixedLot       = 0.10;               // Lot mode: lots per trade
input EMinLot InpMinLotRule    = MINLOT_SKIP;        // When the risk needs less than the minimum lot
input double InpMaxRiskTradePct= 0.0;                // Skip a trade risking more than this % of equity (0 = off)
input int    InpSlippagePts    = 30;                 // Max slippage (points)

input group "========== VISUALS =========="
input bool   InpDraw           = true;               // Draw the range and order levels (chart symbol only)
input bool   InpShowPanel      = true;               // Status panel
input bool   InpVerbose        = false;              // Print every decision

//--------------------------------------------------------------------
#define CLR_LONG   C'38,166,154'
#define CLR_SHORT  C'239,83,80'
#define CLR_BOX    C'40,52,72'
#define CLR_TEXT   C'220,224,232'
#define CLR_MUTED  C'130,138,152'
#define CLR_ACC    C'255,183,77'
const string PFX = "RBD_";
bool g_tester = false;

//+------------------------------------------------------------------+
//| helpers                                                          |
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
//| one symbol = one slot                                            |
//+------------------------------------------------------------------+
class CSlot
{
public:
   bool     on;
   int      id;
   string   sym, tag;
   int      tStart, tEnd, tClose;            // minutes after server midnight
   EDir     dir;
   ESLMode  slMode;
   double   tpRR, mult;
   int      offPts, maxSpr;
   bool     mktBeyond;
   long     magic;
   CTrade   tr;
   // day state
   long     day;
   bool     placed, closed;
   double   hi, lo;
   string   status;
   // stats (R per closed trade)
   int      n, w; double sumR, gw, gl, peak, dd;

   CSlot() { on = false; sym = ""; day = -1; placed = false; closed = false; hi = 0; lo = 0; status = "off";
             n = 0; w = 0; sumR = 0; gw = 0; gl = 0; peak = 0; dd = 0; }

   bool Init(const int k, const bool use, const string want, const string alt, const string s0, const string s1,
             const string s2, const EDir d, const ESLMode slm, const double rr, const int off, const bool mb,
             const int spr, const double rm, const long mg)
   {
      id = k; on = use; tag = StringFormat("S%d", k);
      if(!on) { status = "off"; return true; }
      sym = ResolveSym(want, alt);
      tStart = ParseHHMM(s0); tEnd = ParseHHMM(s1); tClose = ParseHHMM(s2);
      if(sym == "") { PrintFormat("[%s] symbol '%s' not found (also tried: %s).", tag, want, alt); return false; }
      if(tStart < 0 || tEnd < 0 || tClose < 0 || !(tStart < tEnd && tEnd < tClose))
      { PrintFormat("[%s] times must be HH:MM with range start < range end < close time (same server day).", tag); return false; }
      dir = d; slMode = slm; tpRR = MathMax(0.0, rr); offPts = MathMax(0, off); mktBeyond = mb; maxSpr = MathMax(0, spr);
      mult = rm; magic = mg; tag = StringFormat("S%d %s", k, sym);
      tr.SetExpertMagicNumber((ulong)magic); tr.SetDeviationInPoints((ulong)InpSlippagePts); tr.SetTypeFillingBySymbol(sym);
      status = "waiting for the range";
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
   // -1 = all pending orders of this slot, else only that order type
   void DeleteOrders(const int typeFilter)
   {
      for(int i = OrdersTotal() - 1; i >= 0; i--)
      {
         ulong tk = OrderGetTicket(i);
         if(tk == 0 || OrderGetInteger(ORDER_MAGIC) != magic || OrderGetString(ORDER_SYMBOL) != sym) continue;
         if(typeFilter >= 0 && OrderGetInteger(ORDER_TYPE) != typeFilter) continue;
         if(!tr.OrderDelete(tk)) PrintFormat("[%s] delete order #%I64u failed: %u", tag, tk, tr.ResultRetcode());
      }
   }
   void CloseAll(const string why)
   {
      DeleteOrders(-1);
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong tk = PositionGetTicket(i);
         if(tk == 0 || PositionGetInteger(POSITION_MAGIC) != magic || PositionGetString(POSITION_SYMBOL) != sym) continue;
         if(!tr.PositionClose(tk)) PrintFormat("[%s] close (%s) failed: %u", tag, why, tr.ResultRetcode());
         else VLog("[" + tag + "] closed: " + why);
      }
   }
   // a trade of this slot already opened today (restart safety: one trade per day)
   bool TradedToday(const datetime d0)
   {
      if(!HistorySelect(d0, TimeCurrent() + 60)) return false;
      for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
      {
         ulong dl = HistoryDealGetTicket(i);
         if(dl == 0) continue;
         if(HistoryDealGetInteger(dl, DEAL_MAGIC) == magic && HistoryDealGetString(dl, DEAL_SYMBOL) == sym &&
            HistoryDealGetInteger(dl, DEAL_ENTRY) == DEAL_ENTRY_IN) return true;
      }
      return false;
   }

   bool PlaceStop(const bool buy, const double entry, const double sl, const double tp)
   {
      double risk;
      double lots = CalcLots(sym, buy, entry, sl, mult, tag, risk);
      if(lots <= 0.0) return false;
      string cm = StringFormat("%s r=%.2f", tag, risk);
      bool ok = buy ? tr.BuyStop(lots, entry, sym, sl, tp, ORDER_TIME_GTC, 0, cm)
                    : tr.SellStop(lots, entry, sym, sl, tp, ORDER_TIME_GTC, 0, cm);
      if(!ok) PrintFormat("[%s] %s stop FAILED: %u (%s)", tag, buy ? "buy" : "sell", tr.ResultRetcode(), tr.ResultRetcodeDescription());
      else VLog(StringFormat("[%s] %s stop %.2f lots @ %s sl %s tp %s", tag, buy ? "buy" : "sell", lots,
                             DoubleToString(entry, SymDg(sym)), DoubleToString(sl, SymDg(sym)), DoubleToString(tp, SymDg(sym))));
      return ok;
   }
   bool OpenMarket(const bool buy, const double slIn)
   {
      double ask = SymAsk(sym), bid = SymBid(sym);
      if(ask <= 0.0 || bid <= 0.0) return false;
      double entry = buy ? ask : bid, minD = MinDist(sym);
      double sl = NormP(sym, slIn);
      // keep the planned R multiple from the actual entry
      double tp = 0.0;
      if(tpRR > 0.0) tp = NormP(sym, buy ? entry + (entry - sl) * tpRR : entry - (sl - entry) * tpRR);
      if(buy  && (sl >= bid - minD || (tp > 0.0 && tp <= ask + minD))) { PrintFormat("[%s] market buy skipped: price beyond stop/target", tag); return false; }
      if(!buy && (sl <= ask + minD || (tp > 0.0 && tp >= bid - minD))) { PrintFormat("[%s] market sell skipped: price beyond stop/target", tag); return false; }
      double risk;
      double lots = CalcLots(sym, buy, entry, sl, mult, tag, risk);
      if(lots <= 0.0) return false;
      string cm = StringFormat("%s r=%.2f", tag, risk);
      bool ok = buy ? tr.Buy(lots, sym, 0.0, sl, tp, cm) : tr.Sell(lots, sym, 0.0, sl, tp, cm);
      if(!ok) PrintFormat("[%s] market %s FAILED: %u (%s)", tag, buy ? "buy" : "sell", tr.ResultRetcode(), tr.ResultRetcodeDescription());
      return ok;
   }

   void Process()
   {
      if(!on) return;
      datetime now = TimeCurrent();
      long     d   = DayNo(now);
      datetime d0  = (datetime)(d * 86400);
      int      m   = TOD(now);
      int      dow = DOW(now);

      if(d != day)
      {
         if(CountPos() > 0 || CountOrd() > 0) CloseAll("left over from an earlier day");
         day = d; placed = false; closed = false; hi = 0.0; lo = 0.0;
         status = "waiting for the range " + HHMM(tStart) + "-" + HHMM(tEnd);
      }
      if(dow == 0 || dow == 6) { status = "weekend"; return; }

      // one trade per day: once a position exists, remove the other order
      if(CountPos() > 0 && CountOrd() > 0) DeleteOrders(-1);

      if(!closed && m >= tClose)
      {
         closed = true;
         if(CountPos() > 0 || CountOrd() > 0) CloseAll("close time " + HHMM(tClose));
         status = "day closed at " + HHMM(tClose);
         return;
      }
      if(placed || closed || m < tEnd) return;
      placed = true;                                                    // decide once per day

      if(InpMaxLateMin > 0 && m > tEnd + InpMaxLateMin) { status = "no trade: started too late after range end"; return; }
      if(CountPos() > 0 || CountOrd() > 0 || TradedToday(d0)) { status = "already traded / orders already placed today"; return; }

      MqlRates r[];
      datetime from = (datetime)((long)d0 + (long)tStart * 60), to = (datetime)((long)d0 + (long)tEnd * 60 - 1);
      int got = CopyRates(sym, PERIOD_M1, from, to, r);
      int need = MathMax(5, (tEnd - tStart) / 2);
      if(got < need) { status = StringFormat("no trade: only %d M1 bars in the range (need %d)", got, need); return; }
      double h = -DBL_MAX, l = DBL_MAX;
      for(int i = 0; i < got; i++) { h = MathMax(h, r[i].high); l = MathMin(l, r[i].low); }
      if(h - l <= 0.0) { status = "no trade: flat range"; return; }
      hi = h; lo = l;

      double pt = SymPt(sym);
      if(maxSpr > 0 && SymbolInfoInteger(sym, SYMBOL_SPREAD) > maxSpr)
      { status = StringFormat("no trade: spread %d > %d points", (int)SymbolInfoInteger(sym, SYMBOL_SPREAD), maxSpr); return; }

      double off = offPts * pt, mid = (hi + lo) / 2.0, minD = MinDist(sym);
      double buyE  = NormP(sym, hi + off), sellE = NormP(sym, lo - off);
      double buySL = NormP(sym, slMode == SL_OPPOSITE ? lo - off : mid);
      double sellSL= NormP(sym, slMode == SL_OPPOSITE ? hi + off : mid);
      double buyTP = (tpRR > 0.0) ? NormP(sym, buyE + (buyE - buySL) * tpRR) : 0.0;
      double sellTP= (tpRR > 0.0) ? NormP(sym, sellE - (sellSL - sellE) * tpRR) : 0.0;
      bool wantL = (dir != DIR_SHORT), wantS = (dir != DIR_LONG);
      double ask = SymAsk(sym), bid = SymBid(sym);
      bool up = (ask >= buyE), dn = (bid <= sellE);

      if(InpDraw && sym == _Symbol)
      {
         string sfx = (string)day + "_" + (string)id;
         datetime tc = (datetime)((long)d0 + (long)tClose * 60);
         DBox(PFX + "box" + sfx, from, hi, to, lo, CLR_BOX);
         if(wantL) DSeg(PFX + "hi" + sfx, to, buyE, tc, buyE, CLR_LONG);
         if(wantS) DSeg(PFX + "lo" + sfx, to, sellE, tc, sellE, CLR_SHORT);
      }

      if(up && dn) { status = "no trade: price beyond both sides"; return; }
      bool any = false;
      if(wantL)
      {
         if(up) { if(mktBeyond) any = OpenMarket(true, buySL) || any; }
         else if(buyE > ask + minD) any = PlaceStop(true, buyE, buySL, buyTP) || any;
      }
      if(wantS)
      {
         if(dn) { if(mktBeyond) any = OpenMarket(false, sellSL) || any; }
         else if(!(up && wantL) && sellE < bid - minD)   // as the original: no sell stop when price is above the high
            any = PlaceStop(false, sellE, sellSL, sellTP) || any;
      }
      status = StringFormat("range %s - %s (%.0f pts), %s", DoubleToString(lo, SymDg(sym)), DoubleToString(hi, SymDg(sym)),
                            (hi - lo) / pt, any ? "orders placed" : "nothing placed (see log)");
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

//+------------------------------------------------------------------+
//| panel                                                            |
//+------------------------------------------------------------------+
void Panel()
{
   if(!InpShowPanel || (g_tester && !MQLInfoInteger(MQL_VISUAL_MODE))) return;
   int x = 12, y = 24, wdt = 470, row = 16;
   PRect(PFX + "bg", x, y, wdt, 30 + 4 * row * 2, C'18,22,30', C'52,62,80');
   PText(PFX + "t0", x + 10, y + 8, "RANGE BREAKOUT DUO   server " + TimeToString(TimeCurrent(), TIME_MINUTES), CLR_ACC, 10);
   int yy = y + 30;
   for(int k = 0; k < 2; k++)
   {
      string head = g_s[k].on ? StringFormat("%s  %s-%s  close %s", g_s[k].tag, HHMM(g_s[k].tStart), HHMM(g_s[k].tEnd), HHMM(g_s[k].tClose))
                              : StringFormat("S%d  off", k + 1);
      PText(PFX + "h" + (string)k, x + 10, yy, head, g_s[k].on ? CLR_TEXT : CLR_MUTED, 9);  yy += row;
      PText(PFX + "s" + (string)k, x + 22, yy, g_s[k].status, CLR_MUTED, 8);                 yy += row;
      PText(PFX + "r" + (string)k, x + 22, yy, g_s[k].on ? g_s[k].StatLine() : "", CLR_MUTED, 8); yy += row + 6;
   }
   ChartRedraw(0);
}

//+------------------------------------------------------------------+
//| events                                                           |
//+------------------------------------------------------------------+
int OnInit()
{
   ChartSetInteger(0, CHART_SHOW_GRID, false);
   g_tester = (bool)MQLInfoInteger(MQL_TESTER);
   if(!InpS1_On && !InpS2_On) { Print("Both slots are switched off."); return INIT_PARAMETERS_INCORRECT; }
   if(!g_s[0].Init(1, InpS1_On, InpS1_Symbol, InpS1_Alt, InpS1_RangeStart, InpS1_RangeEnd, InpS1_CloseTime, InpS1_Dir,
                   InpS1_SL, InpS1_TP_RR, InpS1_OffsetPts, InpS1_MarketIfBeyond, InpS1_MaxSpreadPts, InpS1_RiskMult, InpS1_Magic))
      return INIT_PARAMETERS_INCORRECT;
   if(!g_s[1].Init(2, InpS2_On, InpS2_Symbol, InpS2_Alt, InpS2_RangeStart, InpS2_RangeEnd, InpS2_CloseTime, InpS2_Dir,
                   InpS2_SL, InpS2_TP_RR, InpS2_OffsetPts, InpS2_MarketIfBeyond, InpS2_MaxSpreadPts, InpS2_RiskMult, InpS2_Magic))
      return INIT_PARAMETERS_INCORRECT;
   if(InpS1_On && InpS2_On && InpS1_Magic == InpS2_Magic) { Print("Slot 1 and slot 2 need different magic numbers."); return INIT_PARAMETERS_INCORRECT; }
   EventSetTimer(1);
   for(int k = 0; k < 2; k++)
      if(g_s[k].on) PrintFormat("[%s] range %s-%s server, close %s, SL %s, TP %s, magic %I64d", g_s[k].tag,
                                HHMM(g_s[k].tStart), HHMM(g_s[k].tEnd), HHMM(g_s[k].tClose),
                                g_s[k].slMode == SL_OPPOSITE ? "opposite side" : "midpoint",
                                g_s[k].tpRR > 0 ? StringFormat("%.2fR", g_s[k].tpRR) : "none", g_s[k].magic);
   Panel();
   return INIT_SUCCEEDED;
}
void OnDeinit(const int reason)
{
   EventKillTimer();
   ObjectsDeleteAll(0, PFX);
}
void OnTick()  { g_s[0].Process(); g_s[1].Process(); Panel(); }
void OnTimer() { g_s[0].Process(); g_s[1].Process(); Panel(); }

// cancel the other side when one fills; R stats when a trade closes
void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &request, const MqlTradeResult &result)
{
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD || !HistoryDealSelect(trans.deal)) return;
   long   mg  = HistoryDealGetInteger(trans.deal, DEAL_MAGIC);
   string sy  = HistoryDealGetString(trans.deal, DEAL_SYMBOL);
   int k = -1;
   for(int i = 0; i < 2; i++) if(g_s[i].on && mg == g_s[i].magic && sy == g_s[i].sym) k = i;
   if(k < 0) return;
   long entry = HistoryDealGetInteger(trans.deal, DEAL_ENTRY);
   if(entry == DEAL_ENTRY_IN)
   {
      bool isBuy = (HistoryDealGetInteger(trans.deal, DEAL_TYPE) == DEAL_TYPE_BUY);
      g_s[k].DeleteOrders(isBuy ? (int)ORDER_TYPE_SELL_STOP : (int)ORDER_TYPE_BUY_STOP);
      return;
   }
   if(entry != DEAL_ENTRY_OUT) return;
   long   pid  = HistoryDealGetInteger(trans.deal, DEAL_POSITION_ID);
   double net  = HistoryDealGetDouble(trans.deal, DEAL_PROFIT) + HistoryDealGetDouble(trans.deal, DEAL_SWAP)
               + HistoryDealGetDouble(trans.deal, DEAL_COMMISSION);
   double risk = 0.0;
   if(HistorySelectByPosition(pid))
   {
      for(int i = 0; i < HistoryDealsTotal(); i++)
      {
         ulong dl = HistoryDealGetTicket(i);
         if(dl == 0 || HistoryDealGetInteger(dl, DEAL_ENTRY) != DEAL_ENTRY_IN) continue;
         net += HistoryDealGetDouble(dl, DEAL_COMMISSION);
         string cm = HistoryDealGetString(dl, DEAL_COMMENT);
         int p = StringFind(cm, "r=");
         if(p >= 0) risk = StringToDouble(StringSubstr(cm, p + 2));
      }
   }
   if(risk > 0.0) g_s[k].AddStat(net / risk);
}
//+------------------------------------------------------------------+
