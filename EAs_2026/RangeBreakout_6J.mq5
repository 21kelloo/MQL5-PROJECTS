//+------------------------------------------------------------------+
//| RangeBreakout_6J.mq5                                              |
//| v1.00 -- MQL5 port of the Pine script "6J Breakout Range Strategy"|
//|                                                                    |
//| The Pine script measures time in "minutes after the start of the  |
//| trading day". On CME (6J yen futures) the day starts at 17:00     |
//| Chicago = 18:00 New York. This EA uses the same clock:            |
//|   range  : 300 - 600 min after day start = 23:00 - 04:00 New York |
//|            (the Tokyo session)                                    |
//|   close  : 1140 min after day start      = 13:00 New York         |
//| Daylight saving is handled (server clock -> New York time).       |
//|                                                                    |
//| Rules (exactly as the Pine script):                               |
//|  1) Range high / low of all bars inside the range window          |
//|  2) When the window ends: Buy Stop at the high (+offset) and      |
//|     Sell Stop at the low (-offset). If price is already beyond    |
//|     one side, that side is entered at market instead.             |
//|  3) Stop loss = range size x 1.0 from the entry level             |
//|     NO take profit -- the trade runs until its stop or the close  |
//|  4) When one side fills, the other is cancelled (OCO)             |
//|  5) 13:00 New York: cancel orders, close everything               |
//|  One setup per day.                                               |
//|                                                                    |
//| 6J is JPY/USD (the inverse of USDJPY). The breakout is traded in  |
//| both directions, so it runs on USDJPY unchanged. Attach to the    |
//| symbol you want to test (USDJPY, or any other symbol).            |
//+------------------------------------------------------------------+
#property copyright "Elyse"
#property version   "1.00"
#property description "6J range breakout: Tokyo-session range, stop orders both sides, close 13:00 New York"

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
input group "RANGE WINDOW (minutes after the CME day start, 18:00 New York)"
input int    InpRangeStartMin = 300;          // Range start (300 = 23:00 NY)
input int    InpRangeEndMin   = 600;          // Range end (600 = 04:00 NY)
input int    InpCloseMin      = 1140;         // Auto close (1140 = 13:00 NY)
input string InpDayStartNY    = "18:00";      // CME day start (New York time)

input group "STOPS / ENTRIES"
input int    InpOffsetPts     = 0;            // Entry offset beyond the range (points)
input double InpSLRange       = 1.0;          // Stop loss = range size x
input bool   InpMarketIfBeyond= true;         // Enter at market if price is already beyond a side
input double InpMaxSpreadPts  = 0.0;          // Skip the day if spread > this many points when placing (0 = off)

input group "SERVER CLOCK"
input EServerDST InpServerDST = SDST_US;      // Broker server daylight-saving rule
input int        InpServerGMT = 2;            // Server GMT offset in winter

input group "RISK"
input ERiskMode InpRiskMode     = RISK_PERCENT; // Risk mode
input double InpRiskPct         = 0.5;        // % mode: risk per trade
input double InpRiskCash        = 300.0;      // Cash mode: risk per trade (Pine default $300)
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
CTrade g_trade;
bool   g_isTester = false, g_isOptim = false, g_panel = false;
double g_point; int g_digits;
int    g_dayStart;                            // minutes of day, NY
long   g_day = -1;                            // session day key
bool   g_placed = false, g_closed = false;
string g_status = "starting";
double g_hi = 0, g_lo = 0;
long   g_offHour = -1;
int    g_offSec = 0;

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
// minutes since the CME day start, and the session day it belongs to
int  SessMin(const datetime ny) { return (TOD(ny) - g_dayStart + 1440) % 1440; }
long SessDay(const datetime ny) { return ((long)ny - (long)g_dayStart * 60 + 86400) / 86400; }
void VLog(const string m) { if(InpVerbose) Print(m); }

//+------------------------------------------------------------------+
//| trading helpers                                                  |
//+------------------------------------------------------------------+
double NormPrice(const double price)
{
   double ts = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(ts <= 0.0) ts = g_point;
   return NormalizeDouble(MathRound(price / ts) * ts, g_digits);
}
double LossMoney(const bool isBuy, const double lots, const double entry, const double sl)
{
   if(sl <= 0.0 || (isBuy && sl >= entry) || (!isBuy && sl <= entry)) return 0.0;
   double pr = 0.0;
   if(OrderCalcProfit(isBuy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, lots, entry, sl, pr)) return MathAbs(pr);
   double tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE), ts = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tv <= 0.0 || ts <= 0.0) return 0.0;
   return MathAbs(entry - sl) / ts * tv * lots;
}
double CalcLots(const bool isBuy, const double entry, const double sl, double &riskMoney)
{
   riskMoney = 0.0;
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   double perLot = LossMoney(isBuy, 1.0, entry, sl);
   if(perLot <= 0.0 || bal <= 0.0) return 0.0;
   double mn = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN), mx = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double st = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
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
   if(lots < mn) lots = mn;                               // Pine: "Min Contracts" = 1 -> never below the minimum
   if(lots > mx) lots = mx;
   lots = NormalizeDouble(lots, vd);
   riskMoney = lots * perLot;
   if(InpMaxRiskTradePct > 0.0 && riskMoney / bal * 100.0 > InpMaxRiskTradePct + 1e-9)
   { VLog(StringFormat("trade would risk %.2f%%: skipped", riskMoney / bal * 100.0)); riskMoney = 0.0; return 0.0; }
   return lots;
}
void DeletePending(const int typeFilter, const string why)
{
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong tk = OrderGetTicket(i);
      if(tk == 0 || OrderGetInteger(ORDER_MAGIC) != (long)InpMagic || OrderGetString(ORDER_SYMBOL) != _Symbol) continue;
      if(typeFilter >= 0 && OrderGetInteger(ORDER_TYPE) != typeFilter) continue;
      if(!g_trade.OrderDelete(tk)) PrintFormat("delete order (%s) failed: %u", why, g_trade.ResultRetcode());
   }
}
bool HasPosition()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk != 0 && PositionGetInteger(POSITION_MAGIC) == (long)InpMagic && PositionGetString(POSITION_SYMBOL) == _Symbol) return true;
   }
   return false;
}
void CloseAll(const string why)
{
   DeletePending(-1, why);
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || PositionGetInteger(POSITION_MAGIC) != (long)InpMagic || PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      g_trade.SetTypeFillingBySymbol(_Symbol);
      if(!g_trade.PositionClose(tk, (ulong)InpSlippagePts)) PrintFormat("close (%s) failed: %u", why, g_trade.ResultRetcode());
      else VLog("closed: " + why);
   }
}

//+------------------------------------------------------------------+
//| place the day's orders when the range window ends                |
//+------------------------------------------------------------------+
void PlaceOrders(const datetime nowSrv)
{
   // range window in server time
   datetime ny = ToNY(nowSrv);
   int sm = SessMin(ny);
   datetime sessStartNY = ny - sm * 60 - (datetime)((long)ny % 60);
   datetime fromNY = sessStartNY + InpRangeStartMin * 60, toNY = sessStartNY + InpRangeEndMin * 60;
   int off = NYOffset(nowSrv);
   MqlRates r[];
   int n = CopyRates(_Symbol, PERIOD_M1, fromNY - off, toNY - off - 1, r);
   int need = MathMax(10, (InpRangeEndMin - InpRangeStartMin) / 4);
   if(n < need) { g_status = "not enough bars in the range window today"; return; }
   double hi = r[0].high, lo = r[0].low;
   for(int i = 1; i < n; i++) { if(r[i].high > hi) hi = r[i].high; if(r[i].low < lo) lo = r[i].low; }
   g_hi = hi; g_lo = lo;
   double size = hi - lo;
   if(size <= 0.0) { g_status = "flat range"; return; }

   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID), ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   if(bid <= 0.0 || ask <= 0.0) { g_status = "no price"; return; }
   if(InpMaxSpreadPts > 0.0 && (ask - bid) > InpMaxSpreadPts * g_point) { g_status = "spread too wide: no trade today"; return; }

   double off_ = InpOffsetPts * g_point, slD = size * InpSLRange;
   double buyE = NormPrice(hi + off_), sellE = NormPrice(lo - off_);
   double buySL = NormPrice(buyE - slD), sellSL = NormPrice(sellE + slD);
   double minD = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * g_point;
   bool beyondUp = (ask >= buyE), beyondDn = (bid <= sellE);

   double rb = 0, rs = 0;
   double lb = CalcLots(true, buyE, buySL, rb), ls = CalcLots(false, sellE, sellSL, rs);
   g_trade.SetTypeFillingBySymbol(_Symbol);

   // long side
   if(lb > 0.0)
   {
      string c = StringFormat("R6J r=%.2f", rb);
      if(beyondUp && !beyondDn)
      {
         if(InpMarketIfBeyond && buySL < bid - minD) g_trade.Buy(lb, _Symbol, 0.0, buySL, 0.0, c);
      }
      else if(!beyondUp && buyE > ask + minD) g_trade.BuyStop(lb, buyE, _Symbol, buySL, 0.0, ORDER_TIME_GTC, 0, c);
   }
   // short side
   if(ls > 0.0)
   {
      string c = StringFormat("R6J r=%.2f", rs);
      if(beyondDn && !beyondUp)
      {
         if(InpMarketIfBeyond && sellSL > ask + minD) g_trade.Sell(ls, _Symbol, 0.0, sellSL, 0.0, c);
      }
      else if(!beyondDn && sellE < bid - minD) g_trade.SellStop(ls, sellE, _Symbol, sellSL, 0.0, ORDER_TIME_GTC, 0, c);
   }
   g_status = StringFormat("orders placed: range %.3f - %.3f (%.0f points)", lo, hi, size / g_point);
   VLog(g_status);
}

//+------------------------------------------------------------------+
//| events                                                           |
//+------------------------------------------------------------------+
void OnTick()
{
   datetime srv = TimeCurrent();
   datetime ny  = ToNY(srv);
   long sd = SessDay(ny);
   int  sm = SessMin(ny);
   if(sd != g_day)
   {
      if(HasPosition() || OrdersTotal() > 0) CloseAll("new session (left over)");
      g_day = sd; g_placed = false; g_closed = false; g_hi = 0; g_lo = 0; g_status = "waiting for the range window";
   }
   if(!g_closed && sm >= InpCloseMin)
   {
      g_closed = true;
      CloseAll("auto close");
      g_status = "day closed";
      return;
   }
   if(!g_placed && !g_closed && sm >= InpRangeEndMin)
   {
      g_placed = true;
      PlaceOrders(srv);
   }
   if(g_panel && sm % 5 == 0)
      Comment(StringFormat("6J Range Breakout v1.00 (%s)\nNew York %s\nRange %s\nStatus: %s", _Symbol,
              TimeToString(ny, TIME_DATE | TIME_MINUTES),
              g_hi > 0 ? StringFormat("%.3f - %.3f", g_lo, g_hi) : "-", g_status));
}

// OCO: when one side fills, cancel the other side
void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &request, const MqlTradeResult &result)
{
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD || !HistoryDealSelect(trans.deal)) return;
   if(HistoryDealGetInteger(trans.deal, DEAL_MAGIC) != (long)InpMagic) return;
   if(HistoryDealGetString(trans.deal, DEAL_SYMBOL) != _Symbol) return;
   if(HistoryDealGetInteger(trans.deal, DEAL_ENTRY) != DEAL_ENTRY_IN) return;
   bool isBuy = (HistoryDealGetInteger(trans.deal, DEAL_TYPE) == DEAL_TYPE_BUY);
   DeletePending(isBuy ? (int)ORDER_TYPE_SELL_STOP : (int)ORDER_TYPE_BUY_STOP, "OCO");
   g_status = isBuy ? "long: broke the range high" : "short: broke the range low";
}

void Report()
{
   if(!HistorySelect(0, TimeCurrent() + 86400)) return;
   int nd = HistoryDealsTotal();
   long     pid[];
   double   net[];
   double   risk[];
   int      pside[];
   int      preason[];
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
         ArrayResize(preason, m); ArrayResize(pin, m); ArrayResize(pout, m);
         pid[k] = id; net[k] = 0; risk[k] = 0; pout[k] = 0; preason[k] = -1;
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
   for(int side = 1; side >= -1; side -= 2)
   {
      int n = 0, w = 0, nR = 0, nSL = 0; double gw = 0, gl = 0, sR = 0;
      for(int k = 0; k < m; k++)
      {
         if(pout[k] == 0 || pside[k] != side) continue;
         n++;
         if(net[k] > 0) { w++; gw += net[k]; } else gl -= net[k];
         if(risk[k] > 0) { sR += net[k] / risk[k]; nR++; }
         if(preason[k] == DEAL_REASON_SL) nSL++;
      }
      if(n == 0) continue;
      PrintFormat("%s %-5s trades %5d  win %5.1f%%  PF %5.2f  net %10.2f  avg R %+.3f  | stop %d, auto close %d",
                  _Symbol, side > 0 ? "long" : "short", n, 100.0 * w / n, gl > 0 ? gw / gl : 0.0, gw - gl,
                  nR > 0 ? sR / nR : 0.0, nSL, n - nSL);
   }
   Print("===========================================================");
   if(!InpWriteTradeCSV) return;
   int fh = FileOpen("Range6J_trades.csv", FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(fh == INVALID_HANDLE) return;
   FileWriteString(fh, "symbol,side,open,close,net,risk,R,exit\r\n");
   for(int k = 0; k < m; k++)
   {
      if(pout[k] == 0) continue;
      FileWriteString(fh, StringFormat("%s,%s,%s,%s,%.2f,%.2f,%.4f,%s\r\n", _Symbol, pside[k] > 0 ? "buy" : "sell",
                      TimeToString(pin[k], TIME_DATE | TIME_SECONDS), TimeToString(pout[k], TIME_DATE | TIME_SECONDS),
                      net[k], risk[k], risk[k] > 0 ? net[k] / risk[k] : 0.0, preason[k] == DEAL_REASON_SL ? "stop" : "close"));
   }
   FileClose(fh);
   Print("Every trade written to Common\\Files\\Range6J_trades.csv");
}

int OnInit()
{
   ChartSetInteger(0, CHART_SHOW_GRID, false);
   g_isTester = (bool)MQLInfoInteger(MQL_TESTER);
   g_isOptim  = (bool)MQLInfoInteger(MQL_OPTIMIZATION);
   g_panel    = InpShowPanel && (!g_isTester || (bool)MQLInfoInteger(MQL_VISUAL_MODE));
   g_point    = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   g_digits   = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   g_dayStart = ParseHHMM(InpDayStartNY);
   if(g_dayStart < 0) { Print("Day start time is not valid. Use HH:MM."); return INIT_PARAMETERS_INCORRECT; }
   if(!(InpRangeStartMin >= 0 && InpRangeStartMin < InpRangeEndMin && InpRangeEndMin < InpCloseMin && InpCloseMin < 1440))
   { Print("Minutes must be in order: range start < range end < auto close < 1440."); return INIT_PARAMETERS_INCORRECT; }
   if(InpSLRange <= 0.0 || InpOffsetPts < 0) { Print("Stop multiplier must be above 0 and offset 0 or more."); return INIT_PARAMETERS_INCORRECT; }
   if((InpRiskMode == RISK_PERCENT && InpRiskPct <= 0) || (InpRiskMode == RISK_CASH && InpRiskCash <= 0) || (InpRiskMode == RISK_LOT && InpFixedLot <= 0))
   { Print("The risk amount for the chosen risk mode must be above 0."); return INIT_PARAMETERS_INCORRECT; }

   g_trade.SetExpertMagicNumber(InpMagic);
   g_trade.SetDeviationInPoints((ulong)InpSlippagePts);
   g_trade.LogLevel(InpVerbose ? LOG_LEVEL_ALL : LOG_LEVEL_ERRORS);

   if(!g_isOptim)
   {
      datetime now = TimeCurrent(), ny = ToNY(now);
      int a = (g_dayStart + InpRangeStartMin) % 1440, b = (g_dayStart + InpRangeEndMin) % 1440, c = (g_dayStart + InpCloseMin) % 1440;
      PrintFormat("6J range breakout on %s: range %02d:%02d-%02d:%02d NY, auto close %02d:%02d NY | server %s = New York %s",
                  _Symbol, a / 60, a % 60, b / 60, b % 60, c / 60, c % 60,
                  TimeToString(now, TIME_DATE | TIME_MINUTES), TimeToString(ny, TIME_DATE | TIME_MINUTES));
   }
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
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
