//+------------------------------------------------------------------+
//| RangeBreakout_6J.mq5                                              |
//| v2.00 -- 6J range breakout, two symbols from one chart            |
//|                                                                    |
//| Time is measured in "minutes after the start of the trading day". |
//| On CME the day starts at 17:00 Chicago = 18:00 New York.          |
//|   range  : InpSx_RangeStart - InpSx_RangeEnd minutes after 18:00  |
//|            (100 - 400 = 19:40 - 00:40 New York)                   |
//|   close  : 1140 min after day start = 13:00 New York              |
//| Daylight saving is handled (server clock -> New York time).       |
//|                                                                    |
//| Rules (per symbol, one setup per day):                            |
//|  1) Range high / low of all M1 bars inside the range window       |
//|  2) When the window ends: Buy Stop at the high (+offset) and      |
//|     Sell Stop at the low (-offset). If price is already beyond    |
//|     one side, that side is entered at market instead.             |
//|  3) Stop loss  = range size x InpSLRange from the entry level     |
//|     Take profit = stop distance x InpTP_RR  (0 = no take profit,  |
//|     the trade runs until its stop or the auto close, as in v1)    |
//|  4) When one side fills, the other is cancelled (OCO)             |
//|  5) Optional trend filter: EMA (default 200) on a higher          |
//|     timeframe (default H4), last CLOSED bar. Close above the EMA  |
//|     = only the buy side is placed; below = only the sell side.    |
//|  6) Auto close time: cancel orders, close everything              |
//|                                                                    |
//| v2.00 changes                                                     |
//|  - Trades two symbols (default USDJPY + XAUUSD) from ONE chart.   |
//|    Each symbol has its own on/off, range window, offset and       |
//|    spread filter. Attach to a chart of either symbol.             |
//|  - Fixed take profit as a multiple of the stop (R:R).             |
//|  - Optional EMA trend filter on a configurable timeframe.         |
//|  - Results report + CSV split by symbol.                          |
//|  - Restart-safe: a restart never closes today's trade or places   |
//|    a second set of orders, and orders are not placed more than    |
//|    InpMaxLateMin minutes after the range end (no late catch-up).  |
//+------------------------------------------------------------------+
#property copyright "Elyse"
#property version   "2.00"
#property description "6J range breakout on two symbols: range stop orders both sides, R:R take profit, optional HTF EMA trend filter"

#include <Trade\Trade.mqh>

enum ERiskMode { RISK_PERCENT = 0,  // % of balance per trade
                 RISK_CASH = 1,     // Fixed cash per trade
                 RISK_LOT = 2       // Fixed lot per trade
               };
enum EServerDST{ SDST_US = 0,       // Server follows US daylight saving (GMT+2/+3)
                 SDST_EU = 1,       // Server follows EU daylight saving
                 SDST_NONE = 2      // Server has no daylight saving
               };

//--------------------------------------------------------------------
input group "SYMBOL 1 (minutes after the CME day start, 18:00 New York)"
input bool   InpS1_Enable     = true;         // Trade symbol 1
input string InpS1_Symbol     = "USDJPY";     // Symbol 1 name (exactly as in Market Watch)
input int    InpS1_RangeStart = 100;          // Range start (100 = 19:40 NY)
input int    InpS1_RangeEnd   = 400;          // Range end = order time (400 = 00:40 NY)
input int    InpS1_OffsetPts  = 0;            // Entry offset beyond the range (points)
input double InpS1_MaxSpread  = 0.0;          // Skip the day if spread > this many points (0 = off)

input group "SYMBOL 2 (minutes after the CME day start, 18:00 New York)"
input bool   InpS2_Enable     = true;         // Trade symbol 2
input string InpS2_Symbol     = "XAUUSD";     // Symbol 2 name (exactly as in Market Watch)
input int    InpS2_RangeStart = 100;          // Range start (100 = 19:40 NY)
input int    InpS2_RangeEnd   = 400;          // Range end = order time (400 = 00:40 NY)
input int    InpS2_OffsetPts  = 0;            // Entry offset beyond the range (points)
input double InpS2_MaxSpread  = 0.0;          // Skip the day if spread > this many points (0 = off)

input group "SESSION (both symbols)"
input int    InpCloseMin      = 1140;         // Auto close (1140 = 13:00 NY)
input string InpDayStartNY    = "18:00";      // CME day start (New York time)

input group "STOPS / TARGET"
input double InpSLRange       = 1.0;          // Stop loss = range size x
input double InpTP_RR         = 2.0;          // Take profit = stop distance x this (0 = no TP, hold to auto close)
input bool   InpMarketIfBeyond= true;         // Enter at market if price is already beyond a side
input int    InpMaxLateMin    = 30;           // Do not place orders more than this many minutes after range end (0 = no limit)

input group "TREND FILTER (optional)"
input bool            InpUseTrend    = false;      // Use the EMA trend filter
input ENUM_TIMEFRAMES InpTrendTF     = PERIOD_H4;  // Trend timeframe
input int             InpTrendEMA    = 200;        // EMA period
input bool            InpTrendSkipIfNA = true;     // No trade that day if the EMA is not ready (else trade both sides)

input group "SERVER CLOCK"
input EServerDST InpServerDST = SDST_US;      // Broker server daylight-saving rule
input int        InpServerGMT = 2;            // Server GMT offset in winter

input group "RISK (per trade, each symbol)"
input ERiskMode InpRiskMode     = RISK_PERCENT; // Risk mode
input double InpRiskPct         = 0.5;        // % mode: risk per trade
input double InpRiskCash        = 300.0;      // Cash mode: risk per trade
input double InpFixedLot        = 0.10;       // Lot mode: lots per trade
input double InpMaxRiskTradePct = 0.0;        // Skip a trade risking more than this % (0 = off)
input ulong  InpMagic           = 26101903;   // Magic number
input int    InpSlippagePts     = 30;         // Max slippage (points)

input group "OUTPUT"
input int    InpMinTradesScore  = 100;        // Custom score is 0 below this many trades
input bool   InpWriteTradeCSV   = true;       // Single tests: write trades to Common\Files\Range6J_trades.csv
input bool   InpShowPanel       = true;       // Status panel (live / visual test)
input bool   InpVerbose         = false;      // Print every decision

//--------------------------------------------------------------------
struct SymState
{
   string   name;
   bool     on;
   int      rStart, rEnd, offPts;
   double   maxSpread;
   double   point;
   int      digits;
   int      emaHandle;
   bool     placed;
   double   hi, lo;
   string   status;
};

CTrade   g_trade;
SymState g_s[2];
bool     g_isTester = false, g_isOptim = false, g_panel = false;
int      g_dayStart;                          // minutes of day, NY
long     g_day = -1;                          // session day key
bool     g_closed = false;
long     g_offHour = -1;
int      g_offSec = 0;
datetime g_lastPanel = 0;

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
int  SessMin(const datetime ny) { return (TOD(ny) - g_dayStart + 1440) % 1440; }
long SessDay(const datetime ny) { return ((long)ny - (long)g_dayStart * 60 + 86400) / 86400; }
void VLog(const string m) { if(InpVerbose) Print(m); }
string NYClock(const int sessMin) { int a = (g_dayStart + sessMin) % 1440; return StringFormat("%02d:%02d", a / 60, a % 60); }

//+------------------------------------------------------------------+
//| trading helpers (all symbol-aware)                               |
//+------------------------------------------------------------------+
int FindSym(const string sym)
{
   for(int i = 0; i < 2; i++) if(g_s[i].on && g_s[i].name == sym) return i;
   return -1;
}
double NormPrice(const SymState &s, const double price)
{
   double ts = SymbolInfoDouble(s.name, SYMBOL_TRADE_TICK_SIZE);
   if(ts <= 0.0) ts = s.point;
   return NormalizeDouble(MathRound(price / ts) * ts, s.digits);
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
double CalcLots(const string sym, const bool isBuy, const double entry, const double sl, double &riskMoney)
{
   riskMoney = 0.0;
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   double perLot = LossMoney(sym, isBuy, 1.0, entry, sl);
   if(perLot <= 0.0 || bal <= 0.0) return 0.0;
   double mn = SymbolInfoDouble(sym, SYMBOL_VOLUME_MIN), mx = SymbolInfoDouble(sym, SYMBOL_VOLUME_MAX);
   double st = SymbolInfoDouble(sym, SYMBOL_VOLUME_STEP);
   if(st <= 0.0) st = 0.01;
   int vd = (int)MathMax(0, MathCeil(-MathLog10(st) - 1e-9));
   double lots;
   if(InpRiskMode == RISK_LOT) lots = MathFloor(InpFixedLot / st + 1e-9) * st;
   else
   {
      double target = (InpRiskMode == RISK_PERCENT) ? bal * InpRiskPct / 100.0 : InpRiskCash;
      if(target <= 0.0) return 0.0;
      lots = MathFloor(target / perLot / st + 1e-9) * st;
   }
   if(lots < mn) lots = mn;                               // never below the broker minimum
   if(lots > mx) lots = mx;
   lots = NormalizeDouble(lots, vd);
   riskMoney = lots * perLot;
   if(InpMaxRiskTradePct > 0.0 && riskMoney / bal * 100.0 > InpMaxRiskTradePct + 1e-9)
   { VLog(StringFormat("%s: trade would risk %.2f%%: skipped", sym, riskMoney / bal * 100.0)); riskMoney = 0.0; return 0.0; }
   return lots;
}
void DeletePending(const string sym, const int typeFilter, const string why)
{
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong tk = OrderGetTicket(i);
      if(tk == 0 || OrderGetInteger(ORDER_MAGIC) != (long)InpMagic || OrderGetString(ORDER_SYMBOL) != sym) continue;
      if(typeFilter >= 0 && OrderGetInteger(ORDER_TYPE) != typeFilter) continue;
      if(!g_trade.OrderDelete(tk)) PrintFormat("%s: delete order (%s) failed: %u", sym, why, g_trade.ResultRetcode());
   }
}
bool HasExposure(const string sym)
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk != 0 && PositionGetInteger(POSITION_MAGIC) == (long)InpMagic && PositionGetString(POSITION_SYMBOL) == sym) return true;
   }
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong tk = OrderGetTicket(i);
      if(tk != 0 && OrderGetInteger(ORDER_MAGIC) == (long)InpMagic && OrderGetString(ORDER_SYMBOL) == sym) return true;
   }
   return false;
}
// close / delete only what was opened in an EARLIER session (safe after a restart)
void CloseStale(const string sym, const long curDay)
{
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong tk = OrderGetTicket(i);
      if(tk == 0 || OrderGetInteger(ORDER_MAGIC) != (long)InpMagic || OrderGetString(ORDER_SYMBOL) != sym) continue;
      if(SessDay(ToNY((datetime)OrderGetInteger(ORDER_TIME_SETUP))) >= curDay) continue;
      if(!g_trade.OrderDelete(tk)) PrintFormat("%s: delete old order failed: %u", sym, g_trade.ResultRetcode());
   }
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || PositionGetInteger(POSITION_MAGIC) != (long)InpMagic || PositionGetString(POSITION_SYMBOL) != sym) continue;
      if(SessDay(ToNY((datetime)PositionGetInteger(POSITION_TIME))) >= curDay) continue;
      g_trade.SetTypeFillingBySymbol(sym);
      if(!g_trade.PositionClose(tk, (ulong)InpSlippagePts)) PrintFormat("%s: close old position failed: %u", sym, g_trade.ResultRetcode());
      else VLog(sym + " closed: left over from an earlier session");
   }
}
void CloseSymbol(const string sym, const string why)
{
   DeletePending(sym, -1, why);
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || PositionGetInteger(POSITION_MAGIC) != (long)InpMagic || PositionGetString(POSITION_SYMBOL) != sym) continue;
      g_trade.SetTypeFillingBySymbol(sym);
      if(!g_trade.PositionClose(tk, (ulong)InpSlippagePts)) PrintFormat("%s: close (%s) failed: %u", sym, why, g_trade.ResultRetcode());
      else VLog(sym + " closed: " + why);
   }
}

//+------------------------------------------------------------------+
//| trend filter: +1 = longs only, -1 = shorts only, 0 = both,       |
//| 2 = not ready (skip the day)                                     |
//+------------------------------------------------------------------+
int TrendBias(const SymState &s)
{
   if(!InpUseTrend) return 0;
   double ema[1], cl[1];
   if(s.emaHandle == INVALID_HANDLE
      || CopyBuffer(s.emaHandle, 0, 1, 1, ema) != 1
      || CopyClose(s.name, InpTrendTF, 1, 1, cl) != 1
      || ema[0] <= 0.0)
      return InpTrendSkipIfNA ? 2 : 0;
   if(cl[0] > ema[0]) return 1;
   if(cl[0] < ema[0]) return -1;
   return 0;
}

//+------------------------------------------------------------------+
//| place the day's orders for one symbol when its range ends        |
//+------------------------------------------------------------------+
void PlaceOrders(SymState &s, const datetime nowSrv)
{
   datetime ny = ToNY(nowSrv);
   int sm = SessMin(ny);
   datetime sessStartNY = ny - sm * 60 - (datetime)((long)ny % 60);
   datetime fromNY = sessStartNY + s.rStart * 60, toNY = sessStartNY + s.rEnd * 60;
   int off = NYOffset(nowSrv);
   MqlRates r[];
   int n = CopyRates(s.name, PERIOD_M1, fromNY - off, toNY - off - 1, r);
   int need = MathMax(10, (s.rEnd - s.rStart) / 4);
   if(n < need) { s.status = StringFormat("not enough bars in the range today (%d)", n); return; }
   double hi = r[0].high, lo = r[0].low;
   for(int i = 1; i < n; i++) { if(r[i].high > hi) hi = r[i].high; if(r[i].low < lo) lo = r[i].low; }
   s.hi = hi; s.lo = lo;
   double size = hi - lo;
   if(size <= 0.0) { s.status = "flat range"; return; }

   int bias = TrendBias(s);
   if(bias == 2) { s.status = "trend EMA not ready: no trade today"; return; }
   bool allowBuy = (bias >= 0), allowSell = (bias <= 0);

   double bid = SymbolInfoDouble(s.name, SYMBOL_BID), ask = SymbolInfoDouble(s.name, SYMBOL_ASK);
   if(bid <= 0.0 || ask <= 0.0) { s.status = "no price"; return; }
   if(s.maxSpread > 0.0 && (ask - bid) > s.maxSpread * s.point) { s.status = "spread too wide: no trade today"; return; }

   double off_ = s.offPts * s.point, slD = size * InpSLRange;
   double buyE = NormPrice(s, hi + off_), sellE = NormPrice(s, lo - off_);
   double buySL = NormPrice(s, buyE - slD), sellSL = NormPrice(s, sellE + slD);
   double buyTP = 0.0, sellTP = 0.0;
   if(InpTP_RR > 0.0) { buyTP = NormPrice(s, buyE + slD * InpTP_RR); sellTP = NormPrice(s, sellE - slD * InpTP_RR); }
   double minD = (double)SymbolInfoInteger(s.name, SYMBOL_TRADE_STOPS_LEVEL) * s.point;
   bool beyondUp = (ask >= buyE), beyondDn = (bid <= sellE);

   double rb = 0, rs = 0;
   double lb = allowBuy  ? CalcLots(s.name, true,  buyE,  buySL,  rb) : 0.0;
   double ls = allowSell ? CalcLots(s.name, false, sellE, sellSL, rs) : 0.0;
   g_trade.SetTypeFillingBySymbol(s.name);
   string placed = "";

   // long side
   if(lb > 0.0)
   {
      string c = StringFormat("R6J r=%.2f", rb);
      if(beyondUp && !beyondDn)
      {
         // at market: TP is measured from the actual fill price so the R:R stays the same
         double tp = 0.0;
         if(InpTP_RR > 0.0) tp = NormPrice(s, ask + (ask - buySL) * InpTP_RR);
         if(InpMarketIfBeyond && buySL < bid - minD && (tp == 0.0 || tp > ask + minD))
         { if(g_trade.Buy(lb, s.name, 0.0, buySL, tp, c)) placed += " buy@market"; }
      }
      else if(!beyondUp && buyE > ask + minD)
      { if(g_trade.BuyStop(lb, buyE, s.name, buySL, buyTP, ORDER_TIME_GTC, 0, c)) placed += " buystop"; }
   }
   // short side
   if(ls > 0.0)
   {
      string c = StringFormat("R6J r=%.2f", rs);
      if(beyondDn && !beyondUp)
      {
         double tp = 0.0;
         if(InpTP_RR > 0.0) tp = NormPrice(s, bid - (sellSL - bid) * InpTP_RR);
         if(InpMarketIfBeyond && sellSL > ask + minD && (tp == 0.0 || tp < bid - minD))
         { if(g_trade.Sell(ls, s.name, 0.0, sellSL, tp, c)) placed += " sell@market"; }
      }
      else if(!beyondDn && sellE < bid - minD)
      { if(g_trade.SellStop(ls, sellE, s.name, sellSL, sellTP, ORDER_TIME_GTC, 0, c)) placed += " sellstop"; }
   }
   string trend = !InpUseTrend ? "" : (bias > 0 ? " | trend up: longs only" : (bias < 0 ? " | trend down: shorts only" : " | trend flat"));
   s.status = StringFormat("range %s - %s (%.0f pts):%s%s",
                           DoubleToString(lo, s.digits), DoubleToString(hi, s.digits), size / s.point,
                           placed == "" ? " no order" : placed, trend);
   VLog(s.name + " " + s.status);
}

//+------------------------------------------------------------------+
//| main loop (runs on ticks, and on a timer when live)              |
//+------------------------------------------------------------------+
void Process()
{
   datetime srv = TimeCurrent();
   if(srv <= 0) return;
   datetime ny  = ToNY(srv);
   long sd = SessDay(ny);
   int  sm = SessMin(ny);

   if(sd != g_day)
   {
      for(int i = 0; i < 2; i++)
      {
         if(!g_s[i].on) continue;
         CloseStale(g_s[i].name, sd);            // never touches today's trades (restart-safe)
         g_s[i].placed = false; g_s[i].hi = 0; g_s[i].lo = 0;
         g_s[i].status = "waiting for the range (" + NYClock(g_s[i].rStart) + "-" + NYClock(g_s[i].rEnd) + " NY)";
      }
      g_day = sd; g_closed = false;
   }
   if(!g_closed && sm >= InpCloseMin)
   {
      g_closed = true;
      for(int i = 0; i < 2; i++)
         if(g_s[i].on) { CloseSymbol(g_s[i].name, "auto close"); g_s[i].status = "day closed"; }
      return;
   }
   if(!g_closed)
      for(int i = 0; i < 2; i++)
         if(g_s[i].on && !g_s[i].placed && sm >= g_s[i].rEnd)
         {
            g_s[i].placed = true;
            if(HasExposure(g_s[i].name))
               g_s[i].status = "today's orders / trade already exist (restart): managing them";
            else if(InpMaxLateMin > 0 && sm > g_s[i].rEnd + InpMaxLateMin)
               g_s[i].status = StringFormat("missed today's order time by %d min: no trade today", sm - g_s[i].rEnd);
            else
               PlaceOrders(g_s[i], srv);
         }

   if(g_panel && srv - g_lastPanel >= 5)
   {
      g_lastPanel = srv;
      string txt = StringFormat("6J Range Breakout v2.00\nNew York %s   |   TP %s   |   trend filter %s\n",
                                TimeToString(ny, TIME_DATE | TIME_MINUTES),
                                InpTP_RR > 0 ? StringFormat("%.2fR", InpTP_RR) : "off (auto close)",
                                InpUseTrend ? StringFormat("EMA%d %s", InpTrendEMA, EnumToString(InpTrendTF)) : "off");
      for(int i = 0; i < 2; i++)
         if(g_s[i].on) txt += StringFormat("\n%s: %s", g_s[i].name, g_s[i].status);
      Comment(txt);
   }
}

void OnTick()  { Process(); }
void OnTimer() { Process(); }

// OCO: when one side fills, cancel the other side of the same symbol
void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &request, const MqlTradeResult &result)
{
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD || !HistoryDealSelect(trans.deal)) return;
   if(HistoryDealGetInteger(trans.deal, DEAL_MAGIC) != (long)InpMagic) return;
   if(HistoryDealGetInteger(trans.deal, DEAL_ENTRY) != DEAL_ENTRY_IN) return;
   string sym = HistoryDealGetString(trans.deal, DEAL_SYMBOL);
   int k = FindSym(sym);
   if(k < 0) return;
   bool isBuy = (HistoryDealGetInteger(trans.deal, DEAL_TYPE) == DEAL_TYPE_BUY);
   DeletePending(sym, isBuy ? (int)ORDER_TYPE_SELL_STOP : (int)ORDER_TYPE_BUY_STOP, "OCO");
   g_s[k].status = isBuy ? "long: broke the range high" : "short: broke the range low";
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
   int      pside[];
   int      preason[];
   string   psym[];
   datetime pin[];
   datetime pout[];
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
         ArrayResize(pid, m); ArrayResize(net, m); ArrayResize(risk, m); ArrayResize(pside, m);
         ArrayResize(preason, m); ArrayResize(psym, m); ArrayResize(pin, m); ArrayResize(pout, m);
         pid[k] = id; net[k] = 0; risk[k] = 0; pout[k] = 0; preason[k] = -1;
         psym[k] = HistoryDealGetString(d, DEAL_SYMBOL);
         pside[k] = (type == DEAL_TYPE_BUY) ? 1 : -1; pin[k] = (datetime)HistoryDealGetInteger(d, DEAL_TIME);
      }
      net[k] += HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_SWAP) + HistoryDealGetDouble(d, DEAL_COMMISSION);
      if(HistoryDealGetInteger(d, DEAL_ENTRY) == DEAL_ENTRY_IN)
      {
         string c = HistoryDealGetString(d, DEAL_COMMENT);
         int at = StringFind(c, "r=");
         if(at >= 0) risk[k] = StringToDouble(StringSubstr(c, at + 2));
      }
      else { pout[k] = (datetime)HistoryDealGetInteger(d, DEAL_TIME); preason[k] = (int)HistoryDealGetInteger(d, DEAL_REASON); }
   }
   Print("================ 6J range breakout results ================");
   for(int si = 0; si < 2; si++)
   {
      if(!g_s[si].on) continue;
      for(int side = 1; side >= -1; side -= 2)
      {
         int n = 0, w = 0, nR = 0, nSL = 0, nTP = 0; double gw = 0, gl = 0, sR = 0;
         for(int k = 0; k < m; k++)
         {
            if(pout[k] == 0 || pside[k] != side || psym[k] != g_s[si].name) continue;
            n++;
            if(net[k] > 0) { w++; gw += net[k]; } else gl -= net[k];
            if(risk[k] > 0) { sR += net[k] / risk[k]; nR++; }
            if(preason[k] == DEAL_REASON_SL) nSL++;
            else if(preason[k] == DEAL_REASON_TP) nTP++;
         }
         if(n == 0) continue;
         PrintFormat("%-8s %-5s trades %5d  win %5.1f%%  PF %5.2f  net %10.2f  avg R %+.3f  | stop %d, target %d, auto close %d",
                     g_s[si].name, side > 0 ? "long" : "short", n, 100.0 * w / n, gl > 0 ? gw / gl : 0.0, gw - gl,
                     nR > 0 ? sR / nR : 0.0, nSL, nTP, n - nSL - nTP);
      }
   }
   Print("===========================================================");
   if(!InpWriteTradeCSV) return;
   int fh = FileOpen("Range6J_trades.csv", FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(fh == INVALID_HANDLE) return;
   FileWriteString(fh, "symbol,side,open,close,net,risk,R,exit\r\n");
   for(int k = 0; k < m; k++)
   {
      if(pout[k] == 0) continue;
      string ex = preason[k] == DEAL_REASON_SL ? "stop" : (preason[k] == DEAL_REASON_TP ? "target" : "close");
      FileWriteString(fh, StringFormat("%s,%s,%s,%s,%.2f,%.2f,%.4f,%s\r\n", psym[k], pside[k] > 0 ? "buy" : "sell",
                      TimeToString(pin[k], TIME_DATE | TIME_SECONDS), TimeToString(pout[k], TIME_DATE | TIME_SECONDS),
                      net[k], risk[k], risk[k] > 0 ? net[k] / risk[k] : 0.0, ex));
   }
   FileClose(fh);
   Print("Every trade written to Common\\Files\\Range6J_trades.csv");
}

//+------------------------------------------------------------------+
//| init                                                             |
//+------------------------------------------------------------------+
bool SetupSymbol(const int i, const bool en, const string nm, const int rs, const int re, const int offPts, const double maxSp)
{
   SymState s;
   s.on = en; s.name = nm; StringTrimLeft(s.name); StringTrimRight(s.name);
   s.rStart = rs; s.rEnd = re; s.offPts = offPts; s.maxSpread = maxSp;
   s.point = 0; s.digits = 0; s.emaHandle = INVALID_HANDLE;
   s.placed = false; s.hi = 0; s.lo = 0; s.status = "starting";
   if(s.on)
   {
      if(s.name == "") { PrintFormat("Symbol %d is switched on but has no name.", i + 1); return false; }
      if(!SymbolSelect(s.name, true)) { PrintFormat("Symbol %d '%s' was not found. Check the exact name in Market Watch.", i + 1, s.name); return false; }
      if(!(rs >= 0 && rs < re && re < InpCloseMin))
      { PrintFormat("Symbol %d: minutes must be in order: range start < range end < auto close.", i + 1); return false; }
      if(offPts < 0) { PrintFormat("Symbol %d: offset must be 0 or more.", i + 1); return false; }
      s.point  = SymbolInfoDouble(s.name, SYMBOL_POINT);
      s.digits = (int)SymbolInfoInteger(s.name, SYMBOL_DIGITS);
      if(InpUseTrend)
      {
         s.emaHandle = iMA(s.name, InpTrendTF, InpTrendEMA, 0, MODE_EMA, PRICE_CLOSE);
         if(s.emaHandle == INVALID_HANDLE) { PrintFormat("Symbol %d: could not create the EMA.", i + 1); return false; }
      }
   }
   g_s[i] = s;
   return true;
}

int OnInit()
{
   ChartSetInteger(0, CHART_SHOW_GRID, false);
   g_isTester = (bool)MQLInfoInteger(MQL_TESTER);
   g_isOptim  = (bool)MQLInfoInteger(MQL_OPTIMIZATION);
   g_panel    = InpShowPanel && (!g_isTester || (bool)MQLInfoInteger(MQL_VISUAL_MODE));
   g_dayStart = ParseHHMM(InpDayStartNY);
   if(g_dayStart < 0) { Print("Day start time is not valid. Use HH:MM."); return INIT_PARAMETERS_INCORRECT; }
   if(!(InpCloseMin > 0 && InpCloseMin < 1440)) { Print("Auto close must be between 1 and 1439 minutes."); return INIT_PARAMETERS_INCORRECT; }
   if(InpSLRange <= 0.0) { Print("Stop multiplier must be above 0."); return INIT_PARAMETERS_INCORRECT; }
   if(InpTP_RR < 0.0) { Print("Take profit R:R must be 0 (off) or above."); return INIT_PARAMETERS_INCORRECT; }
   if(InpUseTrend && InpTrendEMA < 2) { Print("EMA period must be 2 or more."); return INIT_PARAMETERS_INCORRECT; }
   if(InpMaxLateMin < 0) { Print("Max late minutes must be 0 or more."); return INIT_PARAMETERS_INCORRECT; }
   if((InpRiskMode == RISK_PERCENT && InpRiskPct <= 0) || (InpRiskMode == RISK_CASH && InpRiskCash <= 0) || (InpRiskMode == RISK_LOT && InpFixedLot <= 0))
   { Print("The risk amount for the chosen risk mode must be above 0."); return INIT_PARAMETERS_INCORRECT; }

   if(!SetupSymbol(0, InpS1_Enable, InpS1_Symbol, InpS1_RangeStart, InpS1_RangeEnd, InpS1_OffsetPts, InpS1_MaxSpread)) return INIT_PARAMETERS_INCORRECT;
   if(!SetupSymbol(1, InpS2_Enable, InpS2_Symbol, InpS2_RangeStart, InpS2_RangeEnd, InpS2_OffsetPts, InpS2_MaxSpread)) return INIT_PARAMETERS_INCORRECT;
   if(!g_s[0].on && !g_s[1].on) { Print("Both symbols are switched off."); return INIT_PARAMETERS_INCORRECT; }
   if(g_s[0].on && g_s[1].on && g_s[0].name == g_s[1].name) { Print("Symbol 1 and symbol 2 are the same. Switch one off or change it."); return INIT_PARAMETERS_INCORRECT; }

   g_trade.SetExpertMagicNumber(InpMagic);
   g_trade.SetDeviationInPoints((ulong)InpSlippagePts);
   g_trade.LogLevel(InpVerbose ? LOG_LEVEL_ALL : LOG_LEVEL_ERRORS);

   // live: a 1-second timer keeps the second symbol on schedule even when the chart symbol is quiet.
   // tester: ticks of all used symbols drive the EA (a timer would only slow optimisation down).
   if(!g_isTester) EventSetTimer(1);

   if(!g_isOptim)
   {
      datetime now = TimeCurrent(), ny = ToNY(now);
      for(int i = 0; i < 2; i++)
         if(g_s[i].on)
            PrintFormat("6J range breakout: %s range %s-%s NY, auto close %s NY",
                        g_s[i].name, NYClock(g_s[i].rStart), NYClock(g_s[i].rEnd), NYClock(InpCloseMin));
      PrintFormat("TP %s | trend filter %s | server %s = New York %s",
                  InpTP_RR > 0 ? StringFormat("%.2fR", InpTP_RR) : "off",
                  InpUseTrend ? StringFormat("EMA%d %s", InpTrendEMA, EnumToString(InpTrendTF)) : "off",
                  TimeToString(now, TIME_DATE | TIME_MINUTES), TimeToString(ny, TIME_DATE | TIME_MINUTES));
      if(FindSym(_Symbol) < 0)
         PrintFormat("Note: this chart (%s) is not one of the traded symbols. That works live (timer), but in the Strategy Tester attach it to %s.",
                     _Symbol, g_s[0].on ? g_s[0].name : g_s[1].name);
   }
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   for(int i = 0; i < 2; i++) if(g_s[i].emaHandle != INVALID_HANDLE) IndicatorRelease(g_s[i].emaHandle);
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
