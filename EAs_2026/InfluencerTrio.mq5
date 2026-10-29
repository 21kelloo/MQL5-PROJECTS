//+------------------------------------------------------------------+
//| InfluencerTrio.mq5                                                |
//| v1.00 -- three published strategies, coded exactly to the rules  |
//|          posted, each switchable on/off                           |
//|                                                                    |
//| 1) DONCHIAN CHANNEL BREAKOUT -- XAUUSD                             |
//|    Channel = highest high / lowest low of the last 175 closed H1  |
//|    bars. Midpoint = (high + low) / 2.                             |
//|    M1 close above the upper band -> buy at market.                |
//|    M1 close below the lower band -> sell at market.               |
//|    Stop 0.5%, target 1% from entry.                               |
//|    Trailing stop arms at +0.5% profit and follows 0.1% behind     |
//|    price. One trade per breakout: a side re-enables only after an |
//|    M1 close back through the midpoint.                            |
//|                                                                    |
//| 2) RANGE BREAKOUT -- DE40                                          |
//|    High/low of 08:00-11:00 broker server time (UTC+2/+3).         |
//|    11:00: buy stop at the range high, sell stop at the range low. |
//|    Stop = the opposite side of the range. No target.              |
//|    One fills -> the other is cancelled. One trade per day.        |
//|    18:00: close everything, cancel unfilled orders.               |
//|                                                                    |
//| 3) ATR CANDLE BREAKOUT -- XAUUSD                                   |
//|    Every H1 close: range > 2.5 x ATR(200) qualifies.              |
//|    Close in the upper 25% of the range -> buy, lower 25% -> sell, |
//|    at market. Stop 0.5%, target 3.5% from the candle close.       |
//|                                                                    |
//| Risk: fixed cash (the posted $100), % of equity or fixed lot.     |
//| Order comments carry the money at risk ("DC r=100.00").           |
//| Test each one on its own chart: XAUUSD M1 (1), DE40 M5 (2),       |
//| XAUUSD H1 (3).                                                    |
//+------------------------------------------------------------------+
#property copyright "Elyse"
#property version   "1.00"
#property description "Donchian XAUUSD + Range breakout DE40 + ATR candle XAUUSD, switchable"

#include <Trade\Trade.mqh>

enum ERiskMode { RISK_PERCENT = 0,  // % of equity per trade
                 RISK_CASH    = 1,  // Fixed cash per trade
                 RISK_LOT     = 2   // Fixed lot per trade
               };
enum EDir      { DIR_BOTH = 0,      // Long and short
                 DIR_LONG = 1,      // Long only
                 DIR_SHORT = 2      // Short only
               };

//--------------------------------------------------------------------
input group "========== STRATEGIES ON / OFF =========="
input bool   InpUseDC = true;                 // 1. Donchian channel breakout (XAUUSD)
input bool   InpUseRB = true;                 // 2. Range breakout (DE40)
input bool   InpUseAC = true;                 // 3. ATR candle breakout (XAUUSD)

input group "========== 1. DONCHIAN CHANNEL BREAKOUT =========="
input string          InpDC_Symbol    = "XAUUSD";  // Symbol
input ENUM_TIMEFRAMES InpDC_ChanTF    = PERIOD_H1; // Channel timeframe
input int             InpDC_Bars      = 175;       // Channel length (closed bars)
input ENUM_TIMEFRAMES InpDC_SigTF     = PERIOD_M1; // Signal timeframe (close beyond the band)
input EDir            InpDC_Dir       = DIR_BOTH;  // Directions
input double          InpDC_SLPct     = 0.5;       // Stop loss, % from entry
input double          InpDC_TPPct     = 1.0;       // Take profit, % from entry
input double          InpDC_TrailArmPct = 0.5;     // Trailing stop arms at this % profit (0 = no trail)
input double          InpDC_TrailPct  = 0.1;       // Trailing distance, % of price
input long            InpDC_Magic     = 990101;

input group "========== 2. RANGE BREAKOUT (server time) =========="
input string InpRB_Symbol      = "DE40";      // Symbol (GER40 / DAX40 / DE40 are tried automatically)
input string InpRB_RangeStart  = "08:00";     // Range start (server time)
input string InpRB_RangeEnd    = "11:00";     // Range end = order time (server time)
input string InpRB_CloseTime   = "18:00";     // Close everything (server time)
input int    InpRB_OffsetPts   = 0;           // Entry offset beyond the range (points)
input bool   InpRB_MarketIfBeyond = true;     // Enter at market if price is already beyond a side at 11:00
input long   InpRB_Magic       = 990102;

input group "========== 3. ATR CANDLE BREAKOUT =========="
input string          InpAC_Symbol    = "XAUUSD";  // Symbol
input ENUM_TIMEFRAMES InpAC_TF        = PERIOD_H1; // Candle timeframe
input int             InpAC_ATRPeriod = 200;       // ATR period
input double          InpAC_RangeMult = 2.5;       // Candle range must exceed this x ATR
input double          InpAC_ZonePct   = 25.0;      // Close must be in the outer % of the range
input double          InpAC_SLPct     = 0.5;       // Stop loss, % from the candle close
input double          InpAC_TPPct     = 3.5;       // Take profit, % from the candle close
input bool            InpAC_OnePosition = false;   // Only one ATR-candle trade at a time (rules do not say)
input long            InpAC_Magic     = 990103;

input group "========== RISK =========="
input ERiskMode InpRiskMode    = RISK_CASH;   // Risk mode
input double InpRiskCash       = 100.0;       // Cash mode: risk per trade (posted: $100)
input double InpRiskPct        = 0.5;         // % mode: risk per trade (of equity)
input double InpFixedLot       = 0.10;        // Lot mode: lots per trade
input double InpMaxRiskTradePct= 0.0;         // Skip a trade risking more than this % of equity (0 = off)
input int    InpSlippagePts    = 30;          // Max slippage (points)

input group "========== VISUALS =========="
input bool   InpDraw           = true;        // Draw ranges, bands and signals (live + visual test)
input bool   InpShowPanel      = true;        // Dashboard
input bool   InpVerbose        = false;       // Print every decision

//--------------------------------------------------------------------
CTrade   g_tDC, g_tRB, g_tAC;
string   g_dcSym = "", g_rbSym = "", g_acSym = "";
bool     g_tester = false, g_draw = false, g_panel = false;
int      g_hACatr = INVALID_HANDLE;
// Donchian
datetime g_dcLastBar = 0;
bool     g_dcArmL = true, g_dcArmS = true;
double   g_dcUp = 0.0, g_dcLo = 0.0, g_dcMid = 0.0;
string   g_dcStatus = "starting";
// Range
int      g_rbStart = 480, g_rbEnd = 660, g_rbClose = 1080;
long     g_rbDay = -1;
bool     g_rbPlaced = false, g_rbClosed = false;
double   g_rbHi = 0.0, g_rbLo = 0.0;
string   g_rbStatus = "starting";
// ATR candle
datetime g_acLastBar = 0;
string   g_acStatus = "waiting for the next H1 close";
datetime g_lastPanel = 0;
const string PFX = "IT_";

struct SStats { int n, w, streak, maxStreak; double sumR, gw, gl, peak, dd; };
SStats g_st[3];

//+------------------------------------------------------------------+
//| helpers                                                          |
//+------------------------------------------------------------------+
void   VLog(const string m) { if(InpVerbose) Print(m); }
int ParseHHMM(const string s)
{
   string t = s; StringTrimLeft(t); StringTrimRight(t);
   string p[];
   if(StringSplit(t, ':', p) != 2) return -1;
   int h = (int)StringToInteger(p[0]), m = (int)StringToInteger(p[1]);
   if(h < 0 || h > 23 || m < 0 || m > 59) return -1;
   return h * 60 + m;
}
int    DOW(const datetime t) { MqlDateTime s; TimeToStruct(t, s); return s.day_of_week; }
int    TOD(const datetime t) { return (int)(((long)t % 86400) / 60); }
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
// first name that exists on this broker
string ResolveSym(const string want, const string &alts[])
{
   if(want != "" && SymbolSelect(want, true)) return want;
   for(int i = 0; i < ArraySize(alts); i++) if(SymbolSelect(alts[i], true)) return alts[i];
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
double CalcLots(const string s, const bool isBuy, const double entry, const double sl, const string tag, double &riskMoney)
{
   riskMoney = 0.0;
   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   double perLot = LossMoney(s, isBuy, 1.0, entry, sl);
   if(perLot <= 0.0 || eq <= 0.0) return 0.0;
   double mn = SymbolInfoDouble(s, SYMBOL_VOLUME_MIN), mx = SymbolInfoDouble(s, SYMBOL_VOLUME_MAX);
   double st = SymbolInfoDouble(s, SYMBOL_VOLUME_STEP);
   if(st <= 0.0) st = 0.01;
   int vd = (int)MathMax(0, MathCeil(-MathLog10(st) - 1e-9));
   double lots;
   if(InpRiskMode == RISK_LOT) lots = MathFloor(InpFixedLot / st + 1e-9) * st;
   else
   {
      double target = (InpRiskMode == RISK_PERCENT) ? eq * InpRiskPct / 100.0 : InpRiskCash;
      if(target <= 0.0) return 0.0;
      lots = MathFloor(target / perLot / st + 1e-9) * st;
   }
   if(lots < mn) lots = mn;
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
int CountOrd(const string s, const long magic)
{
   int n = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong tk = OrderGetTicket(i);
      if(tk != 0 && OrderGetInteger(ORDER_MAGIC) == magic && OrderGetString(ORDER_SYMBOL) == s) n++;
   }
   return n;
}

//+------------------------------------------------------------------+
//| drawing                                                          |
//+------------------------------------------------------------------+
#define CLR_LONG   C'38,166,154'
#define CLR_SHORT  C'239,83,80'
#define CLR_BAND   C'100,181,246'
#define CLR_BOX    C'40,52,72'
#define CLR_TEXT   C'220,224,232'
#define CLR_MUTED  C'130,138,152'
#define CLR_ACC    C'255,183,77'

bool CanDraw(const string sym) { return g_draw && sym == _Symbol; }
void ObjBase(const string n, const color c)
{
   ObjectSetInteger(0, n, OBJPROP_COLOR, c);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
}
void DSeg(const string sym, const string n, const datetime t1, const double p1, const datetime t2, const double p2,
          const color c, const ENUM_LINE_STYLE st, const int w)
{
   if(!CanDraw(sym)) return;
   if(ObjectFind(0, n) < 0) { if(!ObjectCreate(0, n, OBJ_TREND, 0, t1, p1, t2, p2)) return; }
   else { ObjectMove(0, n, 0, t1, p1); ObjectMove(0, n, 1, t2, p2); }
   ObjectSetInteger(0, n, OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, n, OBJPROP_STYLE, st);
   ObjectSetInteger(0, n, OBJPROP_WIDTH, w);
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
void DArrow(const string sym, const string n, const datetime t, const double p, const int code, const color c, const ENUM_ARROW_ANCHOR a)
{
   if(!CanDraw(sym)) return;
   if(ObjectFind(0, n) < 0 && !ObjectCreate(0, n, OBJ_ARROW, 0, t, p)) return;
   ObjectSetInteger(0, n, OBJPROP_ARROWCODE, code);
   ObjectSetInteger(0, n, OBJPROP_ANCHOR, a);
   ObjectSetInteger(0, n, OBJPROP_WIDTH, 2);
   ObjBase(n, c);
}
void DText(const string sym, const string n, const datetime t, const double p, const string txt, const color c, const ENUM_ANCHOR_POINT a)
{
   if(!CanDraw(sym)) return;
   if(ObjectFind(0, n) < 0 && !ObjectCreate(0, n, OBJ_TEXT, 0, t, p)) return;
   ObjectSetString(0, n, OBJPROP_TEXT, txt);
   ObjectSetString(0, n, OBJPROP_FONT, "Segoe UI Semibold");
   ObjectSetInteger(0, n, OBJPROP_FONTSIZE, 8);
   ObjectSetInteger(0, n, OBJPROP_ANCHOR, a);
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
   return StringFormat("%d trades  win %.0f%%  %+.1fR  PF %.2f  DD %.1fR  L-streak %d",
                       s.n, 100.0 * s.w / s.n, s.sumR, s.gl > 0 ? s.gw / s.gl : 0.0, s.dd, s.maxStreak);
}

//+------------------------------------------------------------------+
//| market order with risk sizing                                    |
//+------------------------------------------------------------------+
bool OpenMarket(CTrade &tr, const string sym, const bool buy, double sl, double tp, const string tag)
{
   double ask = SymAsk(sym), bid = SymBid(sym);
   if(ask <= 0.0 || bid <= 0.0) return false;
   double entry = buy ? ask : bid, minD = MinDist(sym);
   sl = NormP(sym, sl);
   tp = (tp > 0.0) ? NormP(sym, tp) : 0.0;
   if(buy  && (sl >= bid - minD || (tp > 0.0 && tp <= ask + minD))) { PrintFormat("[%s] skipped: price already beyond stop/target", tag); return false; }
   if(!buy && (sl <= ask + minD || (tp > 0.0 && tp >= bid - minD))) { PrintFormat("[%s] skipped: price already beyond stop/target", tag); return false; }
   double risk;
   double lots = CalcLots(sym, buy, entry, sl, tag, risk);
   if(lots <= 0.0) return false;
   string cm = StringFormat("%s r=%.2f", tag, risk);
   bool ok = buy ? tr.Buy(lots, sym, 0.0, sl, tp, cm) : tr.Sell(lots, sym, 0.0, sl, tp, cm);
   if(!ok) { PrintFormat("[%s] order FAILED: %u (%s)", tag, tr.ResultRetcode(), tr.ResultRetcodeDescription()); return false; }
   VLog(StringFormat("[%s] %s %.2f lots @ %s SL %s TP %s risk %.2f", tag, buy ? "BUY" : "SELL", lots,
                     DoubleToString(entry, SymDg(sym)), DoubleToString(sl, SymDg(sym)), DoubleToString(tp, SymDg(sym)), risk));
   return true;
}

//+------------------------------------------------------------------+
//| 1. DONCHIAN CHANNEL BREAKOUT                                     |
//+------------------------------------------------------------------+
void DC_Trail()
{
   if(InpDC_TrailArmPct <= 0.0 || InpDC_TrailPct <= 0.0) return;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || PositionGetInteger(POSITION_MAGIC) != InpDC_Magic || PositionGetString(POSITION_SYMBOL) != g_dcSym) continue;
      bool   buy   = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      double entry = PositionGetDouble(POSITION_PRICE_OPEN), sl = PositionGetDouble(POSITION_SL), tp = PositionGetDouble(POSITION_TP);
      double bid = SymBid(g_dcSym), ask = SymAsk(g_dcSym);
      double px  = buy ? bid : ask;
      // armed once price reached +0.5%, or once the stop is already past entry (trail running)
      bool armed = buy ? ((px - entry) / entry * 100.0 >= InpDC_TrailArmPct || (sl > entry))
                       : ((entry - px) / entry * 100.0 >= InpDC_TrailArmPct || (sl > 0.0 && sl < entry));
      if(!armed) continue;
      double cand = NormP(g_dcSym, buy ? px * (1.0 - InpDC_TrailPct / 100.0) : px * (1.0 + InpDC_TrailPct / 100.0));
      double step = MathMax(SymPt(g_dcSym), px * 0.00002);              // ignore moves under 0.002% (fewer modifications)
      double minD = MinDist(g_dcSym);
      bool better = buy ? (cand > sl + step) : (sl <= 0.0 || cand < sl - step);
      bool legal  = buy ? (cand < bid - minD) : (cand > ask + minD);
      if(better && legal && !g_tDC.PositionModify(tk, cand, tp))
         VLog(StringFormat("[DC] trail modify failed %u", g_tDC.ResultRetcode()));
   }
}

void DC_Process()
{
   if(!InpUseDC) return;
   if(CountPos(g_dcSym, InpDC_Magic) > 0) DC_Trail();                 // every tick
   datetime b0 = iTime(g_dcSym, InpDC_SigTF, 0);
   if(b0 == 0 || b0 == g_dcLastBar) return;
   int hi = iHighest(g_dcSym, InpDC_ChanTF, MODE_HIGH, InpDC_Bars, 1);
   int lo = iLowest (g_dcSym, InpDC_ChanTF, MODE_LOW,  InpDC_Bars, 1);
   if(hi < 0 || lo < 0) return;                                       // history not ready - retry next tick
   double c1 = iClose(g_dcSym, InpDC_SigTF, 1);
   if(c1 <= 0.0) return;
   g_dcLastBar = b0;
   g_dcUp  = iHigh(g_dcSym, InpDC_ChanTF, hi);
   g_dcLo  = iLow (g_dcSym, InpDC_ChanTF, lo);
   g_dcMid = (g_dcUp + g_dcLo) / 2.0;

   // re-enable a side after a close back through the midpoint
   if(!g_dcArmL && c1 < g_dcMid) { g_dcArmL = true; VLog("[DC] long side re-enabled"); }
   if(!g_dcArmS && c1 > g_dcMid) { g_dcArmS = true; VLog("[DC] short side re-enabled"); }
   g_dcStatus = StringFormat("band %s / %s  mid %s  L %s  S %s", DoubleToString(g_dcLo, SymDg(g_dcSym)), DoubleToString(g_dcUp, SymDg(g_dcSym)),
                             DoubleToString(g_dcMid, SymDg(g_dcSym)), g_dcArmL ? "armed" : "off", g_dcArmS ? "armed" : "off");

   datetime t1 = iTime(g_dcSym, InpDC_SigTF, 1);
   if(c1 > g_dcUp && g_dcArmL && InpDC_Dir != DIR_SHORT)
   {
      double px = SymAsk(g_dcSym);
      if(OpenMarket(g_tDC, g_dcSym, true, px * (1.0 - InpDC_SLPct / 100.0), px * (1.0 + InpDC_TPPct / 100.0), "DC"))
      {
         g_dcArmL = false;
         DSeg(g_dcSym, PFX + "DC_up" + (string)(long)t1, t1 - PeriodSeconds(InpDC_ChanTF) * 6, g_dcUp, t1, g_dcUp, CLR_BAND, STYLE_SOLID, 2);
         DSeg(g_dcSym, PFX + "DC_mid" + (string)(long)t1, t1 - PeriodSeconds(InpDC_ChanTF) * 6, g_dcMid, t1, g_dcMid, CLR_MUTED, STYLE_DOT, 1);
         DText(g_dcSym, PFX + "DC_tx" + (string)(long)t1, t1, g_dcUp, "Donchian break UP", CLR_LONG, ANCHOR_RIGHT_LOWER);
      }
   }
   else if(c1 < g_dcLo && g_dcArmS && InpDC_Dir != DIR_LONG)
   {
      double px = SymBid(g_dcSym);
      if(OpenMarket(g_tDC, g_dcSym, false, px * (1.0 + InpDC_SLPct / 100.0), px * (1.0 - InpDC_TPPct / 100.0), "DC"))
      {
         g_dcArmS = false;
         DSeg(g_dcSym, PFX + "DC_lo" + (string)(long)t1, t1 - PeriodSeconds(InpDC_ChanTF) * 6, g_dcLo, t1, g_dcLo, CLR_BAND, STYLE_SOLID, 2);
         DSeg(g_dcSym, PFX + "DC_mid" + (string)(long)t1, t1 - PeriodSeconds(InpDC_ChanTF) * 6, g_dcMid, t1, g_dcMid, CLR_MUTED, STYLE_DOT, 1);
         DText(g_dcSym, PFX + "DC_tx" + (string)(long)t1, t1, g_dcLo, "Donchian break DOWN", CLR_SHORT, ANCHOR_RIGHT_UPPER);
      }
   }
}

//+------------------------------------------------------------------+
//| 2. RANGE BREAKOUT (DE40)                                         |
//+------------------------------------------------------------------+
void RB_DeleteOrders(const int typeFilter)
{
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong tk = OrderGetTicket(i);
      if(tk == 0 || OrderGetInteger(ORDER_MAGIC) != InpRB_Magic || OrderGetString(ORDER_SYMBOL) != g_rbSym) continue;
      if(typeFilter >= 0 && OrderGetInteger(ORDER_TYPE) != typeFilter) continue;
      if(!g_tRB.OrderDelete(tk)) PrintFormat("[RB] delete order failed: %u", g_tRB.ResultRetcode());
   }
}
void RB_CloseAll(const string why)
{
   RB_DeleteOrders(-1);
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || PositionGetInteger(POSITION_MAGIC) != InpRB_Magic || PositionGetString(POSITION_SYMBOL) != g_rbSym) continue;
      if(!g_tRB.PositionClose(tk)) PrintFormat("[RB] close (%s) failed: %u", why, g_tRB.ResultRetcode());
      else VLog("[RB] closed: " + why);
   }
}
bool RB_PlaceStop(const bool buy, const double entry, const double sl)
{
   double risk;
   double lots = CalcLots(g_rbSym, buy, entry, sl, "RB", risk);
   if(lots <= 0.0) return false;
   string cm = StringFormat("RB r=%.2f", risk);
   bool ok = buy ? g_tRB.BuyStop(lots, entry, g_rbSym, sl, 0.0, ORDER_TIME_GTC, 0, cm)
                 : g_tRB.SellStop(lots, entry, g_rbSym, sl, 0.0, ORDER_TIME_GTC, 0, cm);
   if(!ok) PrintFormat("[RB] %s stop FAILED: %u (%s)", buy ? "buy" : "sell", g_tRB.ResultRetcode(), g_tRB.ResultRetcodeDescription());
   return ok;
}
void RB_Process()
{
   if(!InpUseRB) return;
   datetime now = TimeCurrent();
   long day = (long)now / 86400;
   int  m   = TOD(now);
   if(day != g_rbDay)
   {
      if(CountPos(g_rbSym, InpRB_Magic) > 0 || CountOrd(g_rbSym, InpRB_Magic) > 0) RB_CloseAll("left over from yesterday");
      g_rbDay = day; g_rbPlaced = false; g_rbClosed = false; g_rbHi = 0.0; g_rbLo = 0.0;
      g_rbStatus = "waiting for the range";
   }
   int dow = DOW(now);
   if(dow == 0 || dow == 6) { g_rbStatus = "weekend"; return; }
   // OCO safety net (the main OCO is in OnTradeTransaction)
   if(CountPos(g_rbSym, InpRB_Magic) > 0 && CountOrd(g_rbSym, InpRB_Magic) > 0) RB_DeleteOrders(-1);

   if(!g_rbClosed && m >= g_rbClose)
   {
      g_rbClosed = true;
      RB_CloseAll("18:00 close");
      g_rbStatus = "day closed";
      return;
   }
   if(g_rbPlaced || g_rbClosed || m < g_rbEnd) return;
   g_rbPlaced = true;

   datetime d0 = (datetime)(day * 86400);
   datetime from = (datetime)((long)d0 + (long)g_rbStart * 60), to = (datetime)((long)d0 + (long)g_rbEnd * 60 - 1);
   MqlRates r[];
   int n = CopyRates(g_rbSym, PERIOD_M5, from, to, r);
   int need = MathMax(6, (g_rbEnd - g_rbStart) / 10);
   if(n < need) { g_rbStatus = StringFormat("no trade: only %d M5 bars in the range", n); return; }
   double hi = r[0].high, lo = r[0].low;
   for(int i = 1; i < n; i++) { hi = MathMax(hi, r[i].high); lo = MathMin(lo, r[i].low); }
   if(hi - lo <= 0.0) { g_rbStatus = "flat range"; return; }
   g_rbHi = hi; g_rbLo = lo;
   double pt = SymPt(g_rbSym), off = InpRB_OffsetPts * pt, minD = MinDist(g_rbSym);
   double buyE = NormP(g_rbSym, hi + off), sellE = NormP(g_rbSym, lo - off);
   double buySL = NormP(g_rbSym, lo - off), sellSL = NormP(g_rbSym, hi + off);   // stop = the opposite side
   double ask = SymAsk(g_rbSym), bid = SymBid(g_rbSym);
   bool up = (ask >= buyE), dn = (bid <= sellE);

   DBox(g_rbSym, PFX + "RB_box" + (string)day, from, hi, to, lo, CLR_BOX);
   DSeg(g_rbSym, PFX + "RB_hi" + (string)day, to, hi, (datetime)((long)d0 + (long)g_rbClose * 60), hi, CLR_LONG, STYLE_DASH, 1);
   DSeg(g_rbSym, PFX + "RB_lo" + (string)day, to, lo, (datetime)((long)d0 + (long)g_rbClose * 60), lo, CLR_SHORT, STYLE_DASH, 1);
   DText(g_rbSym, PFX + "RB_tx" + (string)day, from, hi, StringFormat("range %.1f pts", (hi - lo) / pt), CLR_MUTED, ANCHOR_LEFT_LOWER);

   if(up && dn) { g_rbStatus = "price beyond both sides - no trade"; return; }
   bool any = false;
   if(up)        { if(InpRB_MarketIfBeyond) any = OpenMarket(g_tRB, g_rbSym, true, buySL, 0.0, "RB"); }
   else if(buyE > ask + minD) any = RB_PlaceStop(true, buyE, buySL) || any;
   if(dn)        { if(InpRB_MarketIfBeyond) any = OpenMarket(g_tRB, g_rbSym, false, sellSL, 0.0, "RB") || any; }
   else if(!up && sellE < bid - minD) any = RB_PlaceStop(false, sellE, sellSL) || any;
   g_rbStatus = StringFormat("range %s - %s, %s", DoubleToString(lo, SymDg(g_rbSym)), DoubleToString(hi, SymDg(g_rbSym)),
                             any ? "orders placed" : "no orders (see Journal)");
}

//+------------------------------------------------------------------+
//| 3. ATR CANDLE BREAKOUT                                           |
//+------------------------------------------------------------------+
void AC_Process()
{
   if(!InpUseAC) return;
   datetime b0 = iTime(g_acSym, InpAC_TF, 0);
   if(b0 == 0 || b0 == g_acLastBar) return;
   double atr[1];
   MqlRates c[];
   if(CopyBuffer(g_hACatr, 0, 1, 1, atr) != 1 || CopyRates(g_acSym, InpAC_TF, 1, 1, c) != 1) return;   // retry next tick
   g_acLastBar = b0;
   double rng = c[0].high - c[0].low;
   if(atr[0] <= 0.0 || rng <= InpAC_RangeMult * atr[0])
   { g_acStatus = StringFormat("last candle %.2f x ATR - no signal", atr[0] > 0.0 ? rng / atr[0] : 0.0); return; }
   double pos = (c[0].close - c[0].low) / rng;
   bool buy  = pos >= 1.0 - InpAC_ZonePct / 100.0;
   bool sell = pos <= InpAC_ZonePct / 100.0;
   if(!buy && !sell) { g_acStatus = StringFormat("big candle (%.1f x ATR) but closed mid-range (%.0f%%)", rng / atr[0], pos * 100.0); return; }
   DArrow(g_acSym, PFX + "AC_" + (string)(long)c[0].time, c[0].time, buy ? c[0].low : c[0].high, buy ? 233 : 234,
          buy ? CLR_LONG : CLR_SHORT, buy ? ANCHOR_TOP : ANCHOR_BOTTOM);
   DText(g_acSym, PFX + "ACt_" + (string)(long)c[0].time, c[0].time, buy ? c[0].low : c[0].high,
         StringFormat("%.1f x ATR, close at %.0f%%", rng / atr[0], pos * 100.0), CLR_ACC, buy ? ANCHOR_UPPER : ANCHOR_LOWER);
   if(InpAC_OnePosition && CountPos(g_acSym, InpAC_Magic) > 0) { g_acStatus = "signal skipped: a trade is open"; return; }
   double cl = c[0].close;
   bool ok = buy ? OpenMarket(g_tAC, g_acSym, true,  cl * (1.0 - InpAC_SLPct / 100.0), cl * (1.0 + InpAC_TPPct / 100.0), "AC")
                 : OpenMarket(g_tAC, g_acSym, false, cl * (1.0 + InpAC_SLPct / 100.0), cl * (1.0 - InpAC_TPPct / 100.0), "AC");
   g_acStatus = StringFormat("%s signal (%.1f x ATR) %s", buy ? "BUY" : "SELL", rng / atr[0], ok ? "opened" : "not opened (see Journal)");
}

//+------------------------------------------------------------------+
//| OCO + stats                                                      |
//+------------------------------------------------------------------+
void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &request, const MqlTradeResult &result)
{
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD || !HistoryDealSelect(trans.deal)) return;
   long mg = HistoryDealGetInteger(trans.deal, DEAL_MAGIC);
   int k = (mg == InpDC_Magic) ? 0 : (mg == InpRB_Magic) ? 1 : (mg == InpAC_Magic) ? 2 : -1;
   if(k < 0) return;
   long entry = HistoryDealGetInteger(trans.deal, DEAL_ENTRY);
   if(entry == DEAL_ENTRY_IN)
   {
      if(k == 1)                                                        // range breakout OCO
      {
         bool isBuy = (HistoryDealGetInteger(trans.deal, DEAL_TYPE) == DEAL_TYPE_BUY);
         RB_DeleteOrders(isBuy ? (int)ORDER_TYPE_SELL_STOP : (int)ORDER_TYPE_BUY_STOP);
      }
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
         ulong d = HistoryDealGetTicket(i);
         if(d == 0 || HistoryDealGetInteger(d, DEAL_ENTRY) != DEAL_ENTRY_IN) continue;
         net += HistoryDealGetDouble(d, DEAL_COMMISSION);
         string cm = HistoryDealGetString(d, DEAL_COMMENT);
         int p = StringFind(cm, "r=");
         if(p >= 0) risk = StringToDouble(StringSubstr(cm, p + 2));
      }
   }
   if(risk > 0.0) AddStat(k, net / risk);
}

//+------------------------------------------------------------------+
//| dashboard                                                        |
//+------------------------------------------------------------------+
void Panel()
{
   if(!g_panel) return;
   datetime now = TimeCurrent();
   if(now == g_lastPanel) return;
   g_lastPanel = now;
   int x = 12, y = 22, w = 470;
   PRect(PFX + "p_bg", x, y, w, 196, C'18,22,30', C'52,60,74');
   PRect(PFX + "p_tt", x, y, w, 24, CLR_ACC, CLR_ACC);
   PText(PFX + "p_t", x + 10, y + 5, "INFLUENCER TRIO  v1.00", C'18,22,30', 9, "Segoe UI Semibold");
   PText(PFX + "p_s", x + 12, y + 30, "Server " + TimeToString(now, TIME_DATE | TIME_MINUTES), CLR_MUTED, 8);
   string nm[3];
   nm[0] = "1  DONCHIAN " + g_dcSym; nm[1] = "2  RANGE BREAKOUT " + g_rbSym; nm[2] = "3  ATR CANDLE " + g_acSym;
   bool   on[3];
   on[0] = InpUseDC; on[1] = InpUseRB; on[2] = InpUseAC;
   string st[3];
   st[0] = g_dcStatus; st[1] = g_rbStatus; st[2] = g_acStatus;
   int yy = y + 48;
   for(int k = 0; k < 3; k++)
   {
      PText(PFX + "p_n" + (string)k, x + 12, yy, nm[k] + (on[k] ? "" : "  [OFF]"), on[k] ? CLR_TEXT : CLR_MUTED, 9, "Segoe UI Semibold"); yy += 16;
      PText(PFX + "p_x" + (string)k, x + 24, yy, on[k] ? st[k] : "switched off", CLR_MUTED, 8); yy += 13;
      PText(PFX + "p_r" + (string)k, x + 24, yy, StatLine(k), CLR_TEXT, 8); yy += 20;
   }
}

//+------------------------------------------------------------------+
//| events                                                           |
//+------------------------------------------------------------------+
int OnInit()
{
   ChartSetInteger(0, CHART_SHOW_GRID, false);
   g_tester = (bool)MQLInfoInteger(MQL_TESTER);
   bool visual = (bool)MQLInfoInteger(MQL_VISUAL_MODE), optim = (bool)MQLInfoInteger(MQL_OPTIMIZATION);
   g_draw  = InpDraw && !optim && (!g_tester || visual);
   g_panel = InpShowPanel && !optim && (!g_tester || visual);
   if(!InpUseDC && !InpUseRB && !InpUseAC) { Print("All strategies are switched off."); return INIT_PARAMETERS_INCORRECT; }
   if(InpUseDC)
   {
      string a[] = {"XAUUSD", "GOLD", "XAUUSD.m", "XAUUSDm"};
      g_dcSym = ResolveSym(InpDC_Symbol, a);
      if(g_dcSym == "" || InpDC_Bars < 2 || InpDC_SLPct <= 0.0 || InpDC_TPPct <= 0.0)
      { Print("[DC] symbol not found or input out of range."); return INIT_PARAMETERS_INCORRECT; }
      g_tDC.SetExpertMagicNumber((ulong)InpDC_Magic); g_tDC.SetDeviationInPoints((ulong)InpSlippagePts); g_tDC.SetTypeFillingBySymbol(g_dcSym);
   }
   if(InpUseRB)
   {
      string a[] = {"DE40", "GER40", "DAX40", "GER30", "DE30", "DAX", "GERMANY40"};
      g_rbSym = ResolveSym(InpRB_Symbol, a);
      g_rbStart = ParseHHMM(InpRB_RangeStart); g_rbEnd = ParseHHMM(InpRB_RangeEnd); g_rbClose = ParseHHMM(InpRB_CloseTime);
      if(g_rbSym == "" || g_rbStart < 0 || g_rbEnd <= g_rbStart || g_rbClose <= g_rbEnd)
      { Print("[RB] symbol not found or times not in order (start < end < close)."); return INIT_PARAMETERS_INCORRECT; }
      g_tRB.SetExpertMagicNumber((ulong)InpRB_Magic); g_tRB.SetDeviationInPoints((ulong)InpSlippagePts); g_tRB.SetTypeFillingBySymbol(g_rbSym);
   }
   if(InpUseAC)
   {
      string a[] = {"XAUUSD", "GOLD", "XAUUSD.m", "XAUUSDm"};
      g_acSym = ResolveSym(InpAC_Symbol, a);
      if(g_acSym == "" || InpAC_ATRPeriod < 1 || InpAC_SLPct <= 0.0 || InpAC_TPPct <= 0.0 || InpAC_ZonePct <= 0.0 || InpAC_ZonePct >= 50.0)
      { Print("[AC] symbol not found or input out of range."); return INIT_PARAMETERS_INCORRECT; }
      g_hACatr = iATR(g_acSym, InpAC_TF, InpAC_ATRPeriod);
      if(g_hACatr == INVALID_HANDLE) { Print("[AC] ATR handle failed."); return INIT_FAILED; }
      g_tAC.SetExpertMagicNumber((ulong)InpAC_Magic); g_tAC.SetDeviationInPoints((ulong)InpSlippagePts); g_tAC.SetTypeFillingBySymbol(g_acSym);
   }
   if(AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING) Print("WARNING: this EA expects a hedging account.");
   for(int k = 0; k < 3; k++) ZeroMemory(g_st[k]);
   if(!g_tester) EventSetTimer(1);
   PrintFormat("InfluencerTrio v1.00 | Donchian %s (%s) | Range %s (%s) | ATR candle %s (%s) | risk mode %d (cash %.2f, %.2f%%, %.2f lots)",
               InpUseDC ? "ON" : "off", g_dcSym, InpUseRB ? "ON" : "off", g_rbSym, InpUseAC ? "ON" : "off", g_acSym,
               (int)InpRiskMode, InpRiskCash, InpRiskPct, InpFixedLot);
   Panel();
   return INIT_SUCCEEDED;
}
void OnDeinit(const int reason)
{
   EventKillTimer();
   string nm[3] = {"Donchian XAUUSD", "Range breakout DE40", "ATR candle XAUUSD"};
   for(int k = 0; k < 3; k++) PrintFormat("RESULT %s: %s", nm[k], StatLine(k));
   if(g_hACatr != INVALID_HANDLE) IndicatorRelease(g_hACatr);
   if(!g_tester) ObjectsDeleteAll(0, PFX + "p_");
}
void OnTick()
{
   DC_Process();
   RB_Process();
   AC_Process();
   Panel();
}
void OnTimer() { OnTick(); }
double OnTester() { return g_st[0].sumR + g_st[1].sumR + g_st[2].sumR; }
//+------------------------------------------------------------------+
