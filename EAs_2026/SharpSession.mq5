//+------------------------------------------------------------------+
//|                                                 SharpSession.mq5 |
//|  Harry Sharp "Story / Zone / Strat" session breakout, mechanised |
//|                                                                  |
//|  Long rules (short = mirror):                                    |
//|  1 Bias: previous D1 candle bullish AND the H4 candle that       |
//|    closed just before the session window bullish (mixed = none)  |
//|  2 Only inside the session window (default NY open hour)         |
//|  3 Range = N bars before the breakout bar, >= 2 bearish bars,    |
//|    range level = highest BODY (max(open,close))                  |
//|  4 Breakout bar: bullish, closes above the range level, previous |
//|    bar closed at/below it, size <= 50% of range height,          |
//|    body >= 50% of its size                                       |
//|  5 Trigger: a later bar first trades >= wick*ATR below its own   |
//|    open (bottom wick) -> buy stop at the breakout bar high.      |
//|    Unfilled stop is removed at each new bar (needs a new wick).  |
//|    A bar closing back at/below the range level cancels setup.    |
//|  6 SL = breakout bar low. TP = 1R (or BE at 1R, TP 2R).          |
//|    Hard time exit. One trade per session.                        |
//+------------------------------------------------------------------+
#property copyright "Elyse"
#property version   "1.00"
#property description "SHARP SESSION - mechanised Harry Sharp NY-open breakout (NAS100 M5)"

#include <Trade\Trade.mqh>
CTrade trade;

enum ENUM_RISK_MODE { RISK_PERCENT = 0,  // % of equity
                      RISK_CASH    = 1,  // fixed cash per trade
                      RISK_LOT     = 2 };// fixed lot
enum ENUM_EXIT_MODE { EXIT_TP1R    = 0,  // TP at 1R (Harry's base)
                      EXIT_BE_TP2R = 1 };// BE at 1R, TP at 2R
enum ENUM_BIAS_MODE { BIAS_WITH    = 0,  // trade with D1+H4 bias
                      BIAS_OFF     = 1 };// both directions, no bias

input group "=== Signal ==="
input ENUM_TIMEFRAMES InpTF          = PERIOD_M5;  // Signal timeframe
input ENUM_BIAS_MODE  InpBias        = BIAS_WITH;  // Bias filter
input int             InpRangeBars   = 6;          // Range bars before breakout
input int             InpMinOpposite = 2;          // Min opposite candles in range
input double          InpMaxSizeFrac = 0.5;        // Max breakout size / range height
input double          InpMinBodyFrac = 0.5;        // Min body / breakout size
input double          InpWickATR     = 0.2;        // Bottom/top wick needed (x ATR)
input int             InpATRPeriod   = 14;         // ATR period (simple TR average)
input double          InpMinRSpreads = 3.0;        // Min stop distance (x spread)
input bool            InpLongs       = true;       // Allow longs
input bool            InpShorts      = true;       // Allow shorts

input group "=== Session (SERVER time, NY+7 broker) ==="
input string          InpWinStart    = "16:30";    // Window start (9:30 NY)
input string          InpWinEnd      = "17:30";    // Window end, no new entries (10:30 NY)
input string          InpExitTime    = "19:00";    // Hard exit (12:00 NY)

input group "=== Exits ==="
input ENUM_EXIT_MODE  InpExit        = EXIT_TP1R;  // Exit mode
input double          InpTP1R        = 1.0;        // TP (R) in TP1R mode
input double          InpTP2R        = 2.0;        // TP (R) in BE mode
input double          InpBETrigR     = 1.0;        // Move SL to BE at (R)

input group "=== Risk ==="
input ENUM_RISK_MODE  InpRiskMode    = RISK_PERCENT; // Risk mode
input double          InpRiskPct     = 0.5;        // Risk % of equity
input double          InpRiskCash    = 50.0;       // Risk cash per trade
input double          InpFixedLot    = 0.10;       // Fixed lot
input int             InpMaxSpreadPts= 0;          // Max spread in points (0 = off)
input ulong           InpMagic       = 730930;     // Magic number

input group "=== Visuals ==="
input bool            InpDraw        = true;       // Draw ranges, levels, trades
input color           InpColLong     = clrDodgerBlue;
input color           InpColShort    = clrOrangeRed;

//--- state
struct SSetup
  {
   bool     active;
   int      dir;        // 1 long, -1 short
   double   rangeLvl;   // body level of the range (invalidation)
   double   entry;      // breakout bar high (long) / low (short)
   double   stop;       // breakout bar low (long) / high (short)
   double   wmin;       // wick needed
   datetime rStart;     // first range bar time
   datetime bTime;      // breakout bar time
   string   tag;
  };
SSetup   S;
int      g_startM, g_endM, g_exitM, g_tfMin;
datetime g_lastBar   = 0;
datetime g_sessDay   = 0;
bool     g_sessDone  = false;
bool     g_biasReady = false;
int      g_biasDir   = 0;
bool     g_armed     = false;
double   g_barOpen   = 0;
double   g_fillStop  = 0;
ulong    g_posTicket = 0;
double   g_tradeR    = 0;
int      g_tradeDir  = 0;
bool     g_beDone    = false;
datetime g_inTime    = 0;
double   g_inPrice   = 0;

//+------------------------------------------------------------------+
int ParseHM(string s)
  {
   string p[];
   if(StringSplit(s, ':', p) != 2) return -1;
   int h = (int)StringToInteger(p[0]), m = (int)StringToInteger(p[1]);
   if(h < 0 || h > 23 || m < 0 || m > 59) return -1;
   return h * 60 + m;
  }
int MinOfDay(datetime t)      { return (int)(((long)t % 86400) / 60); }
datetime DayOf(datetime t)    { return (datetime)((long)t - ((long)t % 86400)); }

//+------------------------------------------------------------------+
int OnInit()
  {
   ChartSetInteger(0, CHART_SHOW_GRID, false);
   g_startM = ParseHM(InpWinStart);
   g_endM   = ParseHM(InpWinEnd);
   g_exitM  = ParseHM(InpExitTime);
   if(g_startM < 0 || g_endM < 0 || g_exitM < 0 || !(g_startM < g_endM && g_endM <= g_exitM))
     {
      Print("SharpSession: bad session times (need start < end <= exit, same server day)");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(InpRangeBars < 2 || InpATRPeriod < 1)
      return INIT_PARAMETERS_INCORRECT;
   g_tfMin = PeriodSeconds(InpTF) / 60;
   trade.SetExpertMagicNumber(InpMagic);
   trade.SetTypeFillingBySymbol(_Symbol);
   trade.SetDeviationInPoints(20);
   S.active = false;
   Print("SharpSession 1.0 | ", _Symbol, " ", EnumToString(InpTF), " | window ", InpWinStart, "-", InpWinEnd,
         " exit ", InpExitTime, " | bias ", (InpBias == BIAS_WITH ? "D1+H4" : "off"),
         " | exit ", (InpExit == EXIT_TP1R ? "TP1R" : "BE+TP2R"));
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   if(reason != REASON_CHARTCHANGE && !MQLInfoInteger(MQL_TESTER))
      ObjectsDeleteAll(0, "HS_");
  }

//+------------------------------------------------------------------+
bool HavePosition(ulong &ticket, double &open, double &sl, double &tp, int &dir)
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      ticket = t;
      open = PositionGetDouble(POSITION_PRICE_OPEN);
      sl   = PositionGetDouble(POSITION_SL);
      tp   = PositionGetDouble(POSITION_TP);
      dir  = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? 1 : -1;
      return true;
     }
   return false;
  }

bool HavePending()
  {
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong t = OrderGetTicket(i);
      if(t == 0) continue;
      if(OrderGetString(ORDER_SYMBOL) == _Symbol && (ulong)OrderGetInteger(ORDER_MAGIC) == InpMagic)
         return true;
     }
   return false;
  }

void DeletePending()
  {
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong t = OrderGetTicket(i);
      if(t == 0) continue;
      if(OrderGetString(ORDER_SYMBOL) == _Symbol && (ulong)OrderGetInteger(ORDER_MAGIC) == InpMagic)
         trade.OrderDelete(t);
     }
  }

void CloseAll()
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) == _Symbol && (ulong)PositionGetInteger(POSITION_MAGIC) == InpMagic)
         trade.PositionClose(t);
     }
  }

//+------------------------------------------------------------------+
double NormLots(double lots)
  {
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double mn   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double mx   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   if(step <= 0) step = 0.01;
   lots = MathFloor(lots / step + 1e-9) * step;
   if(lots < mn) return 0.0;
   if(lots > mx) lots = mx;
   return NormalizeDouble(lots, 8);
  }

double LotsFor(int dir, double entry, double sl)
  {
   if(InpRiskMode == RISK_LOT) return NormLots(InpFixedLot);
   double money = (InpRiskMode == RISK_PERCENT) ? AccountInfoDouble(ACCOUNT_EQUITY) * InpRiskPct / 100.0 : InpRiskCash;
   double loss1 = 0;
   if(!OrderCalcProfit(dir == 1 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, 1.0, entry, sl, loss1)) return 0.0;
   loss1 = MathAbs(loss1);
   if(loss1 <= 0) return 0.0;
   double lots = NormLots(money / loss1);
   if(lots <= 0) Print("SharpSession: risk too small for min lot, trade skipped");
   return lots;
  }

//+------------------------------------------------------------------+
bool ComputeBias()
  {
   g_biasReady = true;
   g_biasDir   = 0;
   double dO = iOpen(_Symbol, PERIOD_D1, 1), dC = iClose(_Symbol, PERIOD_D1, 1);
   if(dO == 0 || dC == 0) return false;
   int dDir = (dC > dO) ? 1 : (dC < dO ? -1 : 0);
   datetime ws  = g_sessDay + g_startM * 60;
   datetime h4t = (datetime)((long)ws - ((long)ws % 14400) - 14400);
   int sh = iBarShift(_Symbol, PERIOD_H4, h4t, true);
   if(sh < 0) return false;
   double hO = iOpen(_Symbol, PERIOD_H4, sh), hC = iClose(_Symbol, PERIOD_H4, sh);
   int hDir = (hC > hO) ? 1 : (hC < hO ? -1 : 0);
   if(dDir != 0 && dDir == hDir) g_biasDir = dDir;
   return true;
  }

//+------------------------------------------------------------------+
//| evaluate the bar that just closed (shift 1) as a breakout bar    |
//+------------------------------------------------------------------+
void CheckBreakout()
  {
   int N = InpRangeBars, P = InpATRPeriod;
   int need = MathMax(N, P + 1) + 2;
   MqlRates r[];
   ArraySetAsSeries(r, true);
   if(CopyRates(_Symbol, InpTF, 1, need, r) < need) return;   // r[0] = breakout bar
   datetime bT = r[0].time;
   if(DayOf(bT) != g_sessDay) return;
   int bm = MinOfDay(bT);
   if(bm < g_startM || bm + g_tfMin > g_endM) return;
   if(r[N].time < bT - (datetime)((N + 30) * g_tfMin * 60)) return;     // data gap

   // ATR known before breakout bar opened: simple mean of TR over r[1..P]
   double sum = 0;
   for(int i = 1; i <= P; i++)
     {
      double pc = r[i + 1].close;
      sum += MathMax(r[i].high - r[i].low, MathMax(MathAbs(r[i].high - pc), MathAbs(r[i].low - pc)));
     }
   double atr = sum / P;
   if(atr <= 0) return;

   double size = r[0].high - r[0].low;
   double hi = r[1].high, lo = r[1].low, top = -DBL_MAX, bot = DBL_MAX;
   int bears = 0, bulls = 0;
   for(int i = 1; i <= N; i++)
     {
      hi  = MathMax(hi, r[i].high);
      lo  = MathMin(lo, r[i].low);
      top = MathMax(top, MathMax(r[i].open, r[i].close));
      bot = MathMin(bot, MathMin(r[i].open, r[i].close));
      if(r[i].close < r[i].open) bears++;
      if(r[i].close > r[i].open) bulls++;
     }
   double rh = hi - lo;
   if(size <= 0 || rh <= 0) return;
   if(MathAbs(r[0].close - r[0].open) < InpMinBodyFrac * size) return;
   if(size > InpMaxSizeFrac * rh) return;

   int dirs[2]; int nd = 0;
   if(InpBias == BIAS_WITH)
     {
      if(g_biasDir == 0) return;
      dirs[nd++] = g_biasDir;
     }
   else { dirs[nd++] = 1; dirs[nd++] = -1; }

   for(int k = 0; k < nd; k++)
     {
      int d = dirs[k];
      if(d == 1 && !InpLongs) continue;
      if(d == -1 && !InpShorts) continue;
      if(d == 1)
        {
         if(!(r[0].close > r[0].open && r[0].close > top && r[1].close <= top)) continue;
         if(bears < InpMinOpposite) continue;
         S.rangeLvl = top; S.entry = r[0].high; S.stop = r[0].low;
        }
      else
        {
         if(!(r[0].close < r[0].open && r[0].close < bot && r[1].close >= bot)) continue;
         if(bulls < InpMinOpposite) continue;
         S.rangeLvl = bot; S.entry = r[0].low; S.stop = r[0].high;
        }
      double spread = SymbolInfoDouble(_Symbol, SYMBOL_ASK) - SymbolInfoDouble(_Symbol, SYMBOL_BID);
      if(MathAbs(S.entry - S.stop) < InpMinRSpreads * spread) return;
      S.dir    = d;
      S.wmin   = InpWickATR * atr;
      S.rStart = r[N].time;
      S.bTime  = bT;
      S.tag    = "HS_" + TimeToString(bT, TIME_DATE | TIME_MINUTES);
      S.active = true;
      if(InpDraw) DrawSetup(hi, lo);
      return;
     }
  }

//+------------------------------------------------------------------+
void TryEntry()
  {
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   if(!g_armed)
     {
      if(S.dir == 1  && g_barOpen - bid >= S.wmin) g_armed = true;
      if(S.dir == -1 && bid - g_barOpen >= S.wmin) g_armed = true;
      if(!g_armed) return;
     }
   if(HavePending()) return;
   if(InpMaxSpreadPts > 0 && (ask - bid) / _Point > InpMaxSpreadPts) return;

   double stopsLvl = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   double rr = (InpExit == EXIT_TP1R) ? InpTP1R : InpTP2R;
   int dg = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   double sl = NormalizeDouble(S.stop, dg);
   bool ok = false;

   if(S.dir == 1)
     {
      if(ask >= S.entry)                       // already through the level: market
        {
         double R = ask - sl; if(R <= 0) return;
         double lots = LotsFor(1, ask, sl); if(lots <= 0) { S.active = false; return; }
         ok = trade.Buy(lots, _Symbol, 0, sl, NormalizeDouble(ask + rr * R, dg), "SharpSession L");
        }
      else if(S.entry - ask >= stopsLvl)
        {
         double R = S.entry - sl;
         double lots = LotsFor(1, S.entry, sl); if(lots <= 0) { S.active = false; return; }
         ok = trade.BuyStop(lots, NormalizeDouble(S.entry, dg), _Symbol, sl, NormalizeDouble(S.entry + rr * R, dg),
                            ORDER_TIME_GTC, 0, "SharpSession L");
        }
     }
   else
     {
      if(bid <= S.entry)
        {
         double R = sl - bid; if(R <= 0) return;
         double lots = LotsFor(-1, bid, sl); if(lots <= 0) { S.active = false; return; }
         ok = trade.Sell(lots, _Symbol, 0, sl, NormalizeDouble(bid - rr * R, dg), "SharpSession S");
        }
      else if(bid - S.entry >= stopsLvl)
        {
         double R = sl - S.entry;
         double lots = LotsFor(-1, S.entry, sl); if(lots <= 0) { S.active = false; return; }
         ok = trade.SellStop(lots, NormalizeDouble(S.entry, dg), _Symbol, sl, NormalizeDouble(S.entry - rr * R, dg),
                             ORDER_TIME_GTC, 0, "SharpSession S");
        }
     }
   if(ok) g_fillStop = sl;
  }

//+------------------------------------------------------------------+
void ManagePosition()
  {
   ulong t; double open, sl, tp; int dir;
   if(!HavePosition(t, open, sl, tp, dir)) return;
   int dg = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   if(t != g_posTicket)                     // new fill
     {
      g_posTicket = t; g_sessDone = true; S.active = false; g_beDone = false;
      DeletePending();
      double st = (g_fillStop > 0) ? g_fillStop : sl;
      g_tradeR = MathAbs(open - st); g_tradeDir = dir;
      double rr = (InpExit == EXIT_TP1R) ? InpTP1R : InpTP2R;
      double ntp = NormalizeDouble(open + dir * rr * g_tradeR, dg);
      if(g_tradeR > 0 && MathAbs(ntp - tp) > _Point) trade.PositionModify(t, sl, ntp);   // re-base TP on real fill
     }
   if(InpExit == EXIT_BE_TP2R && !g_beDone && g_tradeR > 0)
     {
      double px = (dir == 1) ? SymbolInfoDouble(_Symbol, SYMBOL_BID) : SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      if((px - open) * dir >= InpBETrigR * g_tradeR)
        {
         if(trade.PositionModify(t, NormalizeDouble(open, dg), tp)) g_beDone = true;
        }
     }
  }

//+------------------------------------------------------------------+
void OnTick()
  {
   datetime now = TimeCurrent();
   datetime day = DayOf(now);
   int m = MinOfDay(now);
   if(day != g_sessDay)
     {
      g_sessDay = day; g_sessDone = false; S.active = false; g_biasReady = false; g_armed = false;
      DeletePending();
     }

   ManagePosition();

   if(m >= g_exitM)
     {
      CloseAll(); DeletePending(); S.active = false;
      return;
     }

   datetime bt = iTime(_Symbol, InpTF, 0);
   if(bt != g_lastBar && bt != 0)
     {
      g_lastBar = bt;
      DeletePending();                       // unfilled stop needs a fresh wick on the new bar
      g_armed   = false;
      g_barOpen = iOpen(_Symbol, InpTF, 0);
      if(!g_sessDone)
        {
         if(S.active)
           {
            double c1 = iClose(_Symbol, InpTF, 1);
            if((S.dir == 1 && c1 <= S.rangeLvl) || (S.dir == -1 && c1 >= S.rangeLvl))
              {
               S.active = false;
               if(InpDraw) ObjectSetInteger(0, S.tag + "_lvl", OBJPROP_COLOR, clrGray);
              }
           }
         else if(m >= g_startM && m <= g_endM)
           {
            if(!g_biasReady) ComputeBias();
            CheckBreakout();
           }
        }
     }

   if(m >= g_endM)
     {
      if(S.active) { S.active = false; DeletePending(); }
      return;
     }
   if(S.active && !g_sessDone && m >= g_startM) TryEntry();
  }

//+------------------------------------------------------------------+
//| visuals                                                          |
//+------------------------------------------------------------------+
void DrawSetup(double hi, double lo)
  {
   color c = (S.dir == 1) ? InpColLong : InpColShort;
   string n = S.tag + "_box";
   datetime t2 = S.bTime + g_tfMin * 60;
   ObjectCreate(0, n, OBJ_RECTANGLE, 0, S.rStart, hi, S.bTime, lo);
   ObjectSetInteger(0, n, OBJPROP_COLOR, c);
   ObjectSetInteger(0, n, OBJPROP_STYLE, STYLE_DOT);
   ObjectSetInteger(0, n, OBJPROP_FILL, false);
   ObjectSetInteger(0, n, OBJPROP_BACK, true);
   n = S.tag + "_lvl";
   ObjectCreate(0, n, OBJ_TREND, 0, S.bTime, S.entry, t2 + 6 * g_tfMin * 60, S.entry);
   ObjectSetInteger(0, n, OBJPROP_COLOR, c);
   ObjectSetInteger(0, n, OBJPROP_WIDTH, 2);
   ObjectSetInteger(0, n, OBJPROP_RAY_RIGHT, false);
   n = S.tag + "_sl";
   ObjectCreate(0, n, OBJ_TREND, 0, S.bTime, S.stop, t2 + 6 * g_tfMin * 60, S.stop);
   ObjectSetInteger(0, n, OBJPROP_COLOR, clrRed);
   ObjectSetInteger(0, n, OBJPROP_STYLE, STYLE_DASH);
   ObjectSetInteger(0, n, OBJPROP_RAY_RIGHT, false);
  }

void OnTradeTransaction(const MqlTradeTransaction &tr, const MqlTradeRequest &rq, const MqlTradeResult &rs)
  {
   if(!InpDraw || tr.type != TRADE_TRANSACTION_DEAL_ADD) return;
   if(!HistoryDealSelect(tr.deal)) return;
   if((ulong)HistoryDealGetInteger(tr.deal, DEAL_MAGIC) != InpMagic) return;
   if(HistoryDealGetString(tr.deal, DEAL_SYMBOL) != _Symbol) return;
   long     entry = HistoryDealGetInteger(tr.deal, DEAL_ENTRY);
   long     type  = HistoryDealGetInteger(tr.deal, DEAL_TYPE);
   double   px    = HistoryDealGetDouble(tr.deal, DEAL_PRICE);
   datetime tm    = (datetime)HistoryDealGetInteger(tr.deal, DEAL_TIME);
   string   n     = "HS_deal_" + IntegerToString((long)tr.deal);
   if(entry == DEAL_ENTRY_IN)
     {
      ObjectCreate(0, n, OBJ_ARROW, 0, tm, px);
      ObjectSetInteger(0, n, OBJPROP_ARROWCODE, type == DEAL_TYPE_BUY ? 233 : 234);
      ObjectSetInteger(0, n, OBJPROP_COLOR, type == DEAL_TYPE_BUY ? InpColLong : InpColShort);
      ObjectSetInteger(0, n, OBJPROP_ANCHOR, type == DEAL_TYPE_BUY ? ANCHOR_TOP : ANCHOR_BOTTOM);
      g_inTime = tm; g_inPrice = px;
     }
   else if(entry == DEAL_ENTRY_OUT || entry == DEAL_ENTRY_OUT_BY)
     {
      double pl = HistoryDealGetDouble(tr.deal, DEAL_PROFIT) + HistoryDealGetDouble(tr.deal, DEAL_SWAP)
                  + HistoryDealGetDouble(tr.deal, DEAL_COMMISSION);
      color c = (pl >= 0) ? clrLimeGreen : clrRed;
      ObjectCreate(0, n, OBJ_ARROW, 0, tm, px);
      ObjectSetInteger(0, n, OBJPROP_ARROWCODE, 251);
      ObjectSetInteger(0, n, OBJPROP_COLOR, c);
      if(g_inTime > 0)
        {
         string l = n + "_path";
         ObjectCreate(0, l, OBJ_TREND, 0, g_inTime, g_inPrice, tm, px);
         ObjectSetInteger(0, l, OBJPROP_COLOR, c);
         ObjectSetInteger(0, l, OBJPROP_STYLE, STYLE_DOT);
         ObjectSetInteger(0, l, OBJPROP_RAY_RIGHT, false);
        }
      g_inTime = 0;
     }
  }
//+------------------------------------------------------------------+
