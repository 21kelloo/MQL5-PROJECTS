//+------------------------------------------------------------------+
//| LondonBreakout_FX.mq5                                             |
//| v1.00 -- NexGenAlgo System 146 "London Breakout", up to 7 pairs   |
//|                                                                    |
//| All rule times are GMT (UTC). The EA converts the server clock.   |
//|  1) Asian range : high / low of the M15 bars 00:00 - 06:00 GMT    |
//|  2) Range filter: trade only if the range is 15 - 40 pips         |
//|  3) At 07:00 GMT: Buy Stop = high + 5 pips, Sell Stop = low - 5   |
//|  4) Stop        : buy -> Asian low, sell -> Asian high, but never |
//|                   more than 20 pips from entry                    |
//|  5) Targets     : the trade is split in two halves                |
//|                   half A takes profit at 1R (TP1)                 |
//|                   half B targets 2R (or the range width); when    |
//|                   half A hits TP1, half B's stop moves to entry   |
//|  6) OCO         : when one side fills, the other side is deleted  |
//|                   unfilled orders are deleted at 09:00 GMT        |
//|                   open trades are closed at 11:00 GMT             |
//|  7) Filters     : skip Mondays and Fridays (inputs), optional     |
//|                   news filter (calendar live / CSV in backtests)  |
//|                                                                    |
//| Multi-pair backtest: attach to EURUSD (any timeframe). The tester |
//| fills every pair's orders on its own ticks; OCO and break-even    |
//| run in OnTradeTransaction, so they react at once on every pair.   |
//+------------------------------------------------------------------+
#property copyright "Elyse"
#property version   "1.00"
#property description "London Breakout (Asian range, pending stops at 07:00 GMT) on up to 7 FX pairs"

#include <Trade\Trade.mqh>

enum ETP2Mode  { TP2_RR = 0,        // R multiple
                 TP2_RANGE = 1      // Asian range width from entry
               };
enum ERiskMode { RISK_PERCENT = 0,  // % of balance per setup
                 RISK_CASH = 1,     // Fixed cash per setup
                 RISK_LOT = 2       // Fixed lot per setup (split in two halves)
               };
enum EServerDST{ SDST_US = 0,       // Server follows US daylight saving (GMT+2/+3)
                 SDST_EU = 1,       // Server follows EU daylight saving
                 SDST_NONE = 2      // Server has no daylight saving
               };
enum ENewsMode { NEWS_OFF = 0,      // Off
                 NEWS_CALENDAR = 1, // MT5 calendar (live/demo only)
                 NEWS_FILE = 2      // CSV file in Common\Files (backtests)
               };

//--------------------------------------------------------------------
input group "PAIRS (turn each on or off; names can be changed)"
input string InpSuffix = "";              // Symbol suffix (blank = none)
input bool   InpUse1 = true;              // Pair 1 on
input string InpSym1 = "EURUSD";          // Pair 1
input bool   InpUse2 = true;              // Pair 2 on
input string InpSym2 = "GBPUSD";          // Pair 2
input bool   InpUse3 = true;              // Pair 3 on
input string InpSym3 = "USDJPY";          // Pair 3
input bool   InpUse4 = true;              // Pair 4 on
input string InpSym4 = "AUDUSD";          // Pair 4
input bool   InpUse5 = true;              // Pair 5 on
input string InpSym5 = "USDCAD";          // Pair 5
input bool   InpUse6 = true;              // Pair 6 on
input string InpSym6 = "USDCHF";          // Pair 6
input bool   InpUse7 = true;              // Pair 7 on
input string InpSym7 = "NZDUSD";          // Pair 7

input group "SESSION (GMT)"
input string InpRangeStart  = "00:00";    // Asian range start
input string InpRangeEnd    = "06:00";    // Asian range end
input string InpPlaceTime   = "07:00";    // Place the pending orders at
input string InpExpiryTime  = "09:00";    // Delete unfilled orders at
input string InpCloseTime   = "11:00";    // Close open trades at
input bool   InpSkipMonday  = true;       // Skip Mondays
input bool   InpSkipFriday  = true;       // Skip Fridays

input group "RULES (pips)"
input double   InpMinRange    = 15.0;     // Min Asian range
input double   InpMaxRange    = 40.0;     // Max Asian range
input double   InpBuffer      = 5.0;      // Entry buffer beyond the range
input double   InpMaxStop     = 20.0;     // Max stop distance from entry (0 = always the range edge)
input double   InpTP1R        = 1.0;      // Half A target (R)
input ETP2Mode InpTP2Mode     = TP2_RR;   // Half B target mode
input double   InpTP2R        = 2.0;      // Half B target (R) in R mode
input bool     InpMoveBE      = true;     // Move half B to break-even when half A hits TP1
input double   InpMaxSpread   = 3.0;      // Max spread when placing orders (pips, 0 = off)

input group "NEWS FILTER"
input ENewsMode InpNewsMode   = NEWS_OFF;           // News filter
input string    InpNewsFile   = "London_news.csv";  // CSV in Common\Files: "2024.02.15 07:30,GBP" (GMT)
input string    InpNewsFrom   = "07:00";            // Block if high-impact news between (GMT)
input string    InpNewsTo     = "08:00";            // ... and (GMT)

input group "SERVER CLOCK"
input EServerDST InpServerDST = SDST_US;  // Broker server daylight-saving rule
input int        InpServerGMT = 2;        // Server GMT offset in winter

input group "RISK"
input ERiskMode InpRiskMode     = RISK_PERCENT; // Risk mode
input double InpRiskPct         = 0.5;    // % mode: risk per setup (both halves together)
input double InpRiskCash        = 50.0;   // Cash mode: risk per setup
input double InpFixedLot        = 0.10;   // Lot mode: lots per setup
input double InpMaxOpenRiskPct  = 0.0;    // Max total open + pending risk % (0 = off)
input ulong  InpMagic           = 26101902; // Magic number
input int    InpSlippagePts     = 20;     // Max slippage (points)

input group "OUTPUT"
input int    InpMinTradesScore  = 100;    // Custom score is 0 below this many trades
input bool   InpWriteTradeCSV   = true;   // Single tests: write trades to Common\Files\London_trades.csv
input bool   InpShowPanel       = true;   // Status panel (live / visual test)
input bool   InpVerbose         = false;  // Print every decision

//--------------------------------------------------------------------
#define NP 7
struct SPair
{
   string name, sym, ccy1, ccy2, status;
   bool   on;
   double pip, point;
   int    digits;
   long   placedDay;      // UTC day key when orders were handled
};
SPair  g_p[NP];
CTrade g_trade;
bool   g_isTester = false, g_isOptim = false, g_panel = false;
int    g_rS, g_rE, g_place, g_exp, g_close, g_nF, g_nT;
ENewsMode g_newsMode = NEWS_OFF;
datetime g_newsT[];
string   g_newsC[];
long     g_offHour = -1;
int      g_offSec = 0;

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
// seconds to SUBTRACT from server time to get UTC (cached per server hour)
int ServerOffset(const datetime srv)
{
   long hk = (long)srv / 3600;
   if(hk == g_offHour) return g_offSec;
   datetime approx = srv - InpServerGMT * 3600;
   int dst = (InpServerDST == SDST_US) ? (USDST(approx) ? 1 : 0) : (InpServerDST == SDST_EU) ? (EUDST(approx) ? 1 : 0) : 0;
   g_offHour = hk; g_offSec = (InpServerGMT + dst) * 3600;
   return g_offSec;
}
datetime ToUTC(const datetime srv) { return srv - ServerOffset(srv); }
int  TOD(const datetime t)    { return (int)(((long)t % 86400) / 60); }
long DayKey(const datetime t) { return (long)t / 86400; }
void VLog(const string m)     { if(InpVerbose) Print(m); }

//+------------------------------------------------------------------+
//| helpers                                                          |
//+------------------------------------------------------------------+
double NormPrice(const SPair &p, const double price)
{
   double ts = SymbolInfoDouble(p.sym, SYMBOL_TRADE_TICK_SIZE);
   if(ts <= 0.0) ts = p.point;
   return NormalizeDouble(MathRound(price / ts) * ts, p.digits);
}
double LossMoney(const string sym, const bool isBuy, const double lots, const double entry, const double sl)
{
   if(sl <= 0.0 || (isBuy && sl >= entry) || (!isBuy && sl <= entry)) return 0.0;
   double pr = 0.0;
   if(OrderCalcProfit(isBuy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, sym, lots, entry, sl, pr)) return MathAbs(pr);
   double tv = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_VALUE), ts = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
   if(tv <= 0.0 || ts <= 0.0) return 0.0;
   return MathAbs(entry - sl) / ts * tv * lots;
}
int PairIndex(const string sym) { for(int i = 0; i < NP; i++) if(g_p[i].on && g_p[i].sym == sym) return i; return -1; }

// risk of open positions + pending orders of this EA (money)
double BookRisk()
{
   double s = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || PositionGetInteger(POSITION_MAGIC) != (long)InpMagic) continue;
      bool b = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      s += LossMoney(PositionGetString(POSITION_SYMBOL), b, PositionGetDouble(POSITION_VOLUME), PositionGetDouble(POSITION_PRICE_OPEN), PositionGetDouble(POSITION_SL));
   }
   // pending: count only one side per symbol (OCO), i.e. the larger of buy/sell
   for(int k = 0; k < NP; k++)
   {
      if(!g_p[k].on) continue;
      double rb = 0.0, rs = 0.0;
      for(int i = OrdersTotal() - 1; i >= 0; i--)
      {
         ulong tk = OrderGetTicket(i);
         if(tk == 0 || OrderGetInteger(ORDER_MAGIC) != (long)InpMagic || OrderGetString(ORDER_SYMBOL) != g_p[k].sym) continue;
         long ty = OrderGetInteger(ORDER_TYPE);
         double r = LossMoney(g_p[k].sym, ty == ORDER_TYPE_BUY_STOP, OrderGetDouble(ORDER_VOLUME_CURRENT), OrderGetDouble(ORDER_PRICE_OPEN), OrderGetDouble(ORDER_SL));
         if(ty == ORDER_TYPE_BUY_STOP) rb += r; else if(ty == ORDER_TYPE_SELL_STOP) rs += r;
      }
      s += MathMax(rb, rs);
   }
   return s;
}

void DeletePending(const string sym, const int typeFilter /* -1 all */, const string why)
{
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong tk = OrderGetTicket(i);
      if(tk == 0 || OrderGetInteger(ORDER_MAGIC) != (long)InpMagic || OrderGetString(ORDER_SYMBOL) != sym) continue;
      long ty = OrderGetInteger(ORDER_TYPE);
      if(typeFilter >= 0 && ty != typeFilter) continue;
      if(!g_trade.OrderDelete(tk)) PrintFormat("[%s] delete order %I64u (%s) failed: %u", sym, tk, why, g_trade.ResultRetcode());
      else VLog(StringFormat("[%s] pending order deleted: %s", sym, why));
   }
}
void ClosePositions(const string sym, const string why)
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || PositionGetInteger(POSITION_MAGIC) != (long)InpMagic || PositionGetString(POSITION_SYMBOL) != sym) continue;
      g_trade.SetTypeFillingBySymbol(sym);
      if(!g_trade.PositionClose(tk, (ulong)InpSlippagePts)) PrintFormat("[%s] close (%s) failed: %u", sym, why, g_trade.ResultRetcode());
      else VLog(StringFormat("[%s] closed: %s", sym, why));
   }
}

//+------------------------------------------------------------------+
//| news                                                             |
//+------------------------------------------------------------------+
void LoadNewsFile()
{
   ArrayResize(g_newsT, 0); ArrayResize(g_newsC, 0);
   int fh = FileOpen(InpNewsFile, FILE_READ | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(fh == INVALID_HANDLE) { PrintFormat("News file '%s' not found in Common\\Files. News filter OFF.", InpNewsFile); g_newsMode = NEWS_OFF; return; }
   int n = 0;
   while(!FileIsEnding(fh))
   {
      string line = FileReadString(fh); StringTrimLeft(line); StringTrimRight(line);
      string parts[];
      if(line == "" || StringSplit(line, ',', parts) < 2) continue;
      StringTrimLeft(parts[0]); StringTrimRight(parts[0]); StringTrimLeft(parts[1]); StringTrimRight(parts[1]);
      datetime t = StringToTime(parts[0]);
      if(t <= 0) continue;
      string c = parts[1]; StringToUpper(c);
      ArrayResize(g_newsT, n + 1); ArrayResize(g_newsC, n + 1); g_newsT[n] = t; g_newsC[n] = c; n++;
   }
   FileClose(fh);
   PrintFormat("News file loaded: %d events (times must be GMT).", n);
   if(n == 0) g_newsMode = NEWS_OFF;
}
bool NewsBlocks(const SPair &p, const datetime utcDay)
{
   if(g_newsMode == NEWS_OFF) return false;
   datetime from = utcDay + g_nF * 60, to = utcDay + g_nT * 60;
   if(g_newsMode == NEWS_FILE)
   {
      for(int i = 0; i < ArraySize(g_newsT); i++)
         if(g_newsT[i] >= from && g_newsT[i] <= to && (g_newsC[i] == p.ccy1 || g_newsC[i] == p.ccy2)) return true;
      return false;
   }
   // calendar times are server time
   int off = ServerOffset(TimeCurrent());
   string cc[2]; cc[0] = p.ccy1; cc[1] = p.ccy2;
   for(int k = 0; k < 2; k++)
   {
      MqlCalendarValue v[];
      if(!CalendarValueHistory(v, from + off, to + off, NULL, cc[k])) continue;
      for(int j = 0; j < ArraySize(v); j++)
      {
         MqlCalendarEvent ev;
         if(CalendarEventById(v[j].event_id, ev) && ev.importance == CALENDAR_IMPORTANCE_HIGH) return true;
      }
   }
   return false;
}

//+------------------------------------------------------------------+
//| place the two pending orders for one pair                        |
//+------------------------------------------------------------------+
bool SendHalf(const SPair &p, const bool isBuy, const double lots, const double price, const double sl, const double tp, const string tag, const double risk)
{
   string cmt = StringFormat("LB%s r=%.2f", tag, risk);
   g_trade.SetTypeFillingBySymbol(p.sym);
   bool ok = isBuy ? g_trade.BuyStop(lots, price, p.sym, sl, tp, ORDER_TIME_GTC, 0, cmt)
                   : g_trade.SellStop(lots, price, p.sym, sl, tp, ORDER_TIME_GTC, 0, cmt);
   uint rc = g_trade.ResultRetcode();
   if(!ok || (rc != TRADE_RETCODE_DONE && rc != TRADE_RETCODE_PLACED))
   { PrintFormat("[%s] %s stop failed: retcode %u %s", p.sym, isBuy ? "buy" : "sell", rc, g_trade.ResultRetcodeDescription()); return false; }
   return true;
}

void PlaceSide(SPair &p, const bool isBuy, const double hi, const double lo, const double baseRisk)
{
   double bid = SymbolInfoDouble(p.sym, SYMBOL_BID), ask = SymbolInfoDouble(p.sym, SYMBOL_ASK);
   double minD = (double)SymbolInfoInteger(p.sym, SYMBOL_TRADE_STOPS_LEVEL) * p.point;
   double entry = NormPrice(p, isBuy ? hi + InpBuffer * p.pip : lo - InpBuffer * p.pip);
   if(isBuy ? (entry <= ask + minD) : (entry >= bid - minD)) { VLog(StringFormat("[%s] %s side skipped: price already beyond the entry", p.sym, isBuy ? "buy" : "sell")); return; }

   double sl = isBuy ? lo : hi;
   double dist = MathAbs(entry - sl);
   if(InpMaxStop > 0.0 && dist > InpMaxStop * p.pip) { dist = InpMaxStop * p.pip; sl = isBuy ? entry - dist : entry + dist; }
   sl = NormPrice(p, sl);
   dist = MathAbs(entry - sl);
   if(dist <= minD) return;

   double tp1 = NormPrice(p, isBuy ? entry + InpTP1R * dist : entry - InpTP1R * dist);
   double tp2d = (InpTP2Mode == TP2_RR) ? InpTP2R * dist : (hi - lo);
   double tp2 = NormPrice(p, isBuy ? entry + tp2d : entry - tp2d);

   // lots for the whole setup, then split in two halves
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   double perLot = LossMoney(p.sym, isBuy, 1.0, entry, sl);
   if(perLot <= 0.0) return;
   double st = SymbolInfoDouble(p.sym, SYMBOL_VOLUME_STEP), mn = SymbolInfoDouble(p.sym, SYMBOL_VOLUME_MIN), mx = SymbolInfoDouble(p.sym, SYMBOL_VOLUME_MAX);
   if(st <= 0.0) st = 0.01;
   int vd = (int)MathMax(0, MathCeil(-MathLog10(st) - 1e-9));
   double total = (InpRiskMode == RISK_LOT) ? InpFixedLot
                : ((InpRiskMode == RISK_PERCENT) ? bal * InpRiskPct / 100.0 : InpRiskCash) / perLot;
   double half = MathFloor(total / 2.0 / st + 1e-9) * st;
   if(half < mn) { VLog(StringFormat("[%s] setup too small to split in two halves: skipped", p.sym)); return; }
   if(half > mx) half = mx;
   half = NormalizeDouble(half, vd);
   double risk = 2.0 * half * perLot;

   // OCO: only one side of this pair can fill, so each side is checked against the book on its own
   if(InpMaxOpenRiskPct > 0.0 && baseRisk + risk > bal * InpMaxOpenRiskPct / 100.0 + 1e-6)
   { VLog(StringFormat("[%s] %s side skipped: open-risk cap", p.sym, isBuy ? "buy" : "sell")); return; }

   SendHalf(p, isBuy, half, entry, sl, tp1, "A", half * perLot);
   SendHalf(p, isBuy, half, entry, sl, tp2, "B", half * perLot);
   VLog(StringFormat("[%s] %s stop %.5f SL %.5f TP1 %.5f TP2 %.5f lots 2x%.2f risk %.2f", p.sym, isBuy ? "BUY" : "SELL", entry, sl, tp1, tp2, half, risk));
}

void PlacePair(SPair &p, const datetime utcDay)
{
   int w = DOW(utcDay);
   if(w == 0 || w == 6) { p.status = "weekend"; return; }
   if(InpSkipMonday && w == 1) { p.status = "Monday: skipped"; return; }
   if(InpSkipFriday && w == 5) { p.status = "Friday: skipped"; return; }
   if(NewsBlocks(p, utcDay)) { p.status = "news: skipped"; return; }

   // Asian range from M15 bars (server time window)
   int off = ServerOffset(TimeCurrent());
   datetime from = utcDay + g_rS * 60 + off, to = utcDay + g_rE * 60 + off - 1;
   MqlRates r[];
   int n = CopyRates(p.sym, PERIOD_M15, from, to, r);
   int need = MathMax(4, (g_rE - g_rS) / 15 / 2);
   if(n < need) { p.status = "no Asian data today"; return; }
   double hi = r[0].high, lo = r[0].low;
   for(int i = 1; i < n; i++) { if(r[i].high > hi) hi = r[i].high; if(r[i].low < lo) lo = r[i].low; }
   double rp = (hi - lo) / p.pip;
   if(rp < InpMinRange || rp > InpMaxRange) { p.status = StringFormat("range %.1f pips: outside %.0f-%.0f", rp, InpMinRange, InpMaxRange); return; }

   double bid = SymbolInfoDouble(p.sym, SYMBOL_BID), ask = SymbolInfoDouble(p.sym, SYMBOL_ASK);
   if(InpMaxSpread > 0.0 && (ask - bid) > InpMaxSpread * p.pip) { p.status = "spread too wide"; return; }

   double base = (InpMaxOpenRiskPct > 0.0) ? BookRisk() : 0.0;   // risk already on the book (other pairs)
   PlaceSide(p, true, hi, lo, base);
   PlaceSide(p, false, hi, lo, base);
   p.status = StringFormat("orders placed, range %.1f pips", rp);
}

//+------------------------------------------------------------------+
//| main loop                                                        |
//+------------------------------------------------------------------+
void Process()
{
   datetime srv = TimeCurrent();
   if(srv <= 0) return;
   datetime utc = ToUTC(srv);
   int tm = TOD(utc);
   long dk = DayKey(utc);
   datetime utcDay = (datetime)(dk * 86400);

   for(int i = 0; i < NP; i++)
   {
      if(!g_p[i].on) continue;
      if(tm >= g_exp && OrdersTotal() > 0) DeletePending(g_p[i].sym, -1, "expiry time");
      if(tm >= g_close && PositionsTotal() > 0) ClosePositions(g_p[i].sym, "session close time");
      if(tm >= g_place && tm < g_exp && g_p[i].placedDay != dk)
      {
         g_p[i].placedDay = dk;
         PlacePair(g_p[i], utcDay);
      }
   }
}

void OnTick()  { Process(); }
void OnTimer()
{
   Process();
   if(!g_panel) return;
   string s = "London Breakout v1.00\n";
   for(int i = 0; i < NP; i++) s += StringFormat("%-8s %s\n", g_p[i].name, g_p[i].on ? g_p[i].status : "off");
   Comment(s);
}

// OCO + break-even, reacts to every fill on every pair
void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &request, const MqlTradeResult &result)
{
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD) return;
   if(!HistoryDealSelect(trans.deal)) return;
   if(HistoryDealGetInteger(trans.deal, DEAL_MAGIC) != (long)InpMagic) return;
   string sym = HistoryDealGetString(trans.deal, DEAL_SYMBOL);
   long entry = HistoryDealGetInteger(trans.deal, DEAL_ENTRY);
   long type  = HistoryDealGetInteger(trans.deal, DEAL_TYPE);
   if(entry == DEAL_ENTRY_IN)
   {
      // one side filled: delete the opposite stop orders
      DeletePending(sym, (type == DEAL_TYPE_BUY) ? (int)ORDER_TYPE_SELL_STOP : (int)ORDER_TYPE_BUY_STOP, "OCO");
      return;
   }
   if(entry == DEAL_ENTRY_OUT && InpMoveBE && HistoryDealGetInteger(trans.deal, DEAL_REASON) == DEAL_REASON_TP)
   {
      // half A took profit: move the remaining half to break-even
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong tk = PositionGetTicket(i);
         if(tk == 0 || PositionGetInteger(POSITION_MAGIC) != (long)InpMagic || PositionGetString(POSITION_SYMBOL) != sym) continue;
         double op = PositionGetDouble(POSITION_PRICE_OPEN), sl = PositionGetDouble(POSITION_SL), tp = PositionGetDouble(POSITION_TP);
         bool isBuy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
         if(isBuy ? (sl >= op) : (sl > 0.0 && sl <= op)) continue;   // already at or past break-even
         double bid = SymbolInfoDouble(sym, SYMBOL_BID), ask = SymbolInfoDouble(sym, SYMBOL_ASK);
         if(isBuy ? (bid <= op) : (ask >= op)) continue;             // price back at entry: leave the stop
         if(!g_trade.PositionModify(tk, op, tp)) PrintFormat("[%s] break-even move failed: %u", sym, g_trade.ResultRetcode());
         else VLog(StringFormat("[%s] half B stop moved to break-even", sym));
      }
   }
}

//+------------------------------------------------------------------+
//| report                                                           |
//+------------------------------------------------------------------+
void Report()
{
   if(!HistorySelect(0, TimeCurrent() + 86400)) return;
   int nd = HistoryDealsTotal();
   long     pid[];
   double   net[];
   double   risk[];
   int      pidx[];
   int      pside[];
   int      preason[];
   datetime pin[];
   datetime pout[];
   string   psym[];
   string   ptag[];
   int m = 0;
   for(int i = 0; i < nd; i++)
   {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0 || HistoryDealGetInteger(d, DEAL_MAGIC) != (long)InpMagic) continue;
      long type = HistoryDealGetInteger(d, DEAL_TYPE);
      if(type != DEAL_TYPE_BUY && type != DEAL_TYPE_SELL) continue;
      long id = HistoryDealGetInteger(d, DEAL_POSITION_ID);
      int k = -1;
      for(int j = m - 1; j >= 0; j--) if(pid[j] == id) { k = j; break; }
      if(k < 0)
      {
         k = m; m++;
         ArrayResize(pid, m); ArrayResize(net, m); ArrayResize(risk, m); ArrayResize(pidx, m); ArrayResize(pside, m);
         ArrayResize(preason, m); ArrayResize(pin, m); ArrayResize(pout, m); ArrayResize(psym, m); ArrayResize(ptag, m);
         pid[k] = id; net[k] = 0; risk[k] = 0; pout[k] = 0; preason[k] = -1; ptag[k] = "?";
         psym[k] = HistoryDealGetString(d, DEAL_SYMBOL); pidx[k] = PairIndex(psym[k]);
         pside[k] = (type == DEAL_TYPE_BUY) ? 1 : -1; pin[k] = (datetime)HistoryDealGetInteger(d, DEAL_TIME);
      }
      net[k] += HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_SWAP) + HistoryDealGetDouble(d, DEAL_COMMISSION);
      if(HistoryDealGetInteger(d, DEAL_ENTRY) == DEAL_ENTRY_IN)
      {
         string c = HistoryDealGetString(d, DEAL_COMMENT);
         int at = StringFind(c, "r=");
         if(at >= 0) risk[k] = StringToDouble(StringSubstr(c, at + 2));
         if(StringFind(c, "LBA") == 0) ptag[k] = "A"; else if(StringFind(c, "LBB") == 0) ptag[k] = "B";
      }
      else { pout[k] = (datetime)HistoryDealGetInteger(d, DEAL_TIME); preason[k] = (int)HistoryDealGetInteger(d, DEAL_REASON); }
   }
   Print("================ London Breakout results by pair (each half counted) ================");
   for(int q = 0; q < NP; q++)
   {
      if(!g_p[q].on) continue;
      int n = 0, w = 0, nTP = 0, nSL = 0, nR = 0; double gw = 0, gl = 0, sR = 0;
      for(int k = 0; k < m; k++)
      {
         if(pidx[k] != q || pout[k] == 0) continue;
         n++;
         if(net[k] > 0) { w++; gw += net[k]; } else gl -= net[k];
         if(risk[k] > 0) { sR += net[k] / risk[k]; nR++; }
         if(preason[k] == DEAL_REASON_TP) nTP++; else if(preason[k] == DEAL_REASON_SL) nSL++;
      }
      if(n == 0) { PrintFormat("%-8s no trades", g_p[q].sym); continue; }
      PrintFormat("%-8s halves %5d  win %5.1f%%  PF %5.2f  net %10.2f  avg R %+.3f  | target %d, stop %d, time %d",
                  g_p[q].sym, n, 100.0 * w / n, gl > 0 ? gw / gl : 0.0, gw - gl, nR > 0 ? sR / nR : 0.0, nTP, nSL, n - nTP - nSL);
   }
   Print("=====================================================================================");
   if(!InpWriteTradeCSV) return;
   int fh = FileOpen("London_trades.csv", FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(fh == INVALID_HANDLE) return;
   FileWriteString(fh, "symbol,half,side,open,close,net,risk,R,exit\r\n");
   for(int k = 0; k < m; k++)
   {
      if(pout[k] == 0) continue;
      string ex = (preason[k] == DEAL_REASON_TP) ? "target" : (preason[k] == DEAL_REASON_SL) ? "stop" : "time";
      FileWriteString(fh, StringFormat("%s,%s,%s,%s,%s,%.2f,%.2f,%.4f,%s\r\n", psym[k], ptag[k], pside[k] > 0 ? "buy" : "sell",
                      TimeToString(pin[k], TIME_DATE | TIME_SECONDS), TimeToString(pout[k], TIME_DATE | TIME_SECONDS),
                      net[k], risk[k], risk[k] > 0 ? net[k] / risk[k] : 0.0, ex));
   }
   FileClose(fh);
   Print("Every trade written to Common\\Files\\London_trades.csv");
}

//+------------------------------------------------------------------+
//| init                                                             |
//+------------------------------------------------------------------+
bool InitPair(SPair &p, const bool on, const string name)
{
   p.name = name; p.sym = name + InpSuffix; p.on = on && StringLen(name) > 0; p.placedDay = -1;
   p.status = p.on ? "waiting for 07:00 GMT" : "off";
   if(!p.on) return true;
   if(!SymbolSelect(p.sym, true))
   {
      PrintFormat("WARNING: %s not found on this broker. Switched OFF (fix the name or suffix to use it).", p.sym);
      p.on = false; p.status = "not found"; return true;
   }
   p.digits = (int)SymbolInfoInteger(p.sym, SYMBOL_DIGITS);
   p.point  = SymbolInfoDouble(p.sym, SYMBOL_POINT);
   p.pip    = (p.digits == 3 || p.digits == 5) ? p.point * 10.0 : p.point;
   p.ccy1   = SymbolInfoString(p.sym, SYMBOL_CURRENCY_BASE);   StringToUpper(p.ccy1);
   p.ccy2   = SymbolInfoString(p.sym, SYMBOL_CURRENCY_PROFIT); StringToUpper(p.ccy2);
   return true;
}

int OnInit()
{
   ChartSetInteger(0, CHART_SHOW_GRID, false);
   g_isTester = (bool)MQLInfoInteger(MQL_TESTER);
   g_isOptim  = (bool)MQLInfoInteger(MQL_OPTIMIZATION);
   g_panel    = InpShowPanel && (!g_isTester || (bool)MQLInfoInteger(MQL_VISUAL_MODE));

   g_rS = ParseHHMM(InpRangeStart); g_rE = ParseHHMM(InpRangeEnd); g_place = ParseHHMM(InpPlaceTime);
   g_exp = ParseHHMM(InpExpiryTime); g_close = ParseHHMM(InpCloseTime);
   g_nF = ParseHHMM(InpNewsFrom); g_nT = ParseHHMM(InpNewsTo);
   if(g_rS < 0 || g_rE < 0 || g_place < 0 || g_exp < 0 || g_close < 0 || g_nF < 0 || g_nT < 0)
   { Print("A time input is not valid. Use HH:MM (GMT)."); return INIT_PARAMETERS_INCORRECT; }
   if(!(g_rS < g_rE && g_rE <= g_place && g_place < g_exp && g_exp <= g_close))
   { Print("Times must be in order: range start < range end <= place < expiry <= close (same GMT day)."); return INIT_PARAMETERS_INCORRECT; }
   if(InpMinRange < 0 || InpMaxRange <= InpMinRange || InpBuffer < 0 || InpTP1R <= 0 || InpTP2R <= 0)
   { Print("A rule input is out of range."); return INIT_PARAMETERS_INCORRECT; }
   if((InpRiskMode == RISK_PERCENT && InpRiskPct <= 0) || (InpRiskMode == RISK_CASH && InpRiskCash <= 0) || (InpRiskMode == RISK_LOT && InpFixedLot <= 0))
   { Print("The risk amount for the chosen risk mode must be above 0."); return INIT_PARAMETERS_INCORRECT; }

   InitPair(g_p[0], InpUse1, InpSym1); InitPair(g_p[1], InpUse2, InpSym2); InitPair(g_p[2], InpUse3, InpSym3);
   InitPair(g_p[3], InpUse4, InpSym4); InitPair(g_p[4], InpUse5, InpSym5); InitPair(g_p[5], InpUse6, InpSym6);
   InitPair(g_p[6], InpUse7, InpSym7);
   int nOn = 0;
   for(int i = 0; i < NP; i++) if(g_p[i].on) nOn++;
   if(nOn == 0) { Print("No pair could be used (all off or not found)."); return INIT_PARAMETERS_INCORRECT; }

   g_newsMode = InpNewsMode;
   if(g_newsMode == NEWS_CALENDAR && g_isTester) { Print("The MT5 calendar does not work in the tester: news filter OFF (use the CSV option)."); g_newsMode = NEWS_OFF; }
   if(g_newsMode == NEWS_FILE) LoadNewsFile();

   g_trade.SetExpertMagicNumber(InpMagic);
   g_trade.SetDeviationInPoints((ulong)InpSlippagePts);
   g_trade.LogLevel(InpVerbose ? LOG_LEVEL_ALL : LOG_LEVEL_ERRORS);
   EventSetTimer(g_isTester ? 30 : 5);

   if(!g_isOptim)
   {
      datetime now = TimeCurrent();
      PrintFormat("London Breakout: %d pairs | range %s-%s GMT, orders %s, expiry %s, close %s GMT | server %s = GMT %s",
                  nOn, InpRangeStart, InpRangeEnd, InpPlaceTime, InpExpiryTime, InpCloseTime,
                  TimeToString(now, TIME_DATE | TIME_MINUTES), TimeToString(ToUTC(now), TIME_DATE | TIME_MINUTES));
   }
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   if(g_isTester && !g_isOptim) Report();
   Comment("");
}

double OnTester()
{
   if(TesterStatistics(STAT_TRADES) < InpMinTradesScore) return 0.0;
   double dd = TesterStatistics(STAT_EQUITY_DD);
   if(dd <= 0.0) dd = 1.0;
   return TesterStatistics(STAT_PROFIT) / dd;
}
//+------------------------------------------------------------------+
