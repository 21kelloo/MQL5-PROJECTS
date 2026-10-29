//+------------------------------------------------------------------+
//| SpecialORB_Fade.mq5                                               |
//| v1.00 -- MQL5 port of the Pine script "SPECIAL ORB"               |
//|          (Range Failed-Breakout Fade)                             |
//|                                                                    |
//| All times are NEW YORK time. The EA converts the broker server    |
//| clock itself (US + EU daylight saving handled).                   |
//|                                                                    |
//| 1) Range  : high / low of the bars opening 08:12 .. 09:11 NY      |
//|             (start inclusive, end exclusive)                      |
//| 2) Short  : after the range is locked, price goes ABOVE the high  |
//|             (a wick is enough), then a bar CLOSES back inside the |
//|             range -> sell at market                               |
//| 3) Long   : price goes BELOW the low, then a bar closes back      |
//|             inside -> buy at market                               |
//|             (the same bar can sweep and close inside)             |
//|             A bar that sweeps BOTH sides cancels the setup.       |
//| 4) Stop   : ATR(14) x 1.8 on the signal timeframe, from entry     |
//| 5) Target : ATR x 0.3 (default) | other side of range | stop x N  |
//| 6) Limits : max 1 trade a day, no entries after 15:00 NY,         |
//|             everything closed at 15:55 NY                         |
//|                                                                    |
//| Works on the CHART symbol (run it on USTEC, then on US500).       |
//| Speed: logic runs once per new bar of the signal timeframe and    |
//| is skipped outside 08:00 - 16:00 NY. SL/TP are server-side.       |
//+------------------------------------------------------------------+
#property copyright "Elyse"
#property version   "1.00"
#property description "SPECIAL ORB: fade a failed breakout of the 08:12-09:12 New York range"

#include <Trade\Trade.mqh>

enum ETPMode   { TP_RANGE = 0,      // Other side of range
                 TP_STOPMULT = 1,   // Stop distance x multiplier
                 TP_ATR = 2         // ATR x multiplier
               };
enum ESideMode { SIDE_BOTH = 0,     // Longs and shorts
                 SIDE_LONG = 1,     // Longs only
                 SIDE_SHORT = 2     // Shorts only
               };
enum ERiskMode { RISK_PERCENT = 0,  // % of balance per trade
                 RISK_CASH = 1,     // Fixed cash per trade
                 RISK_LOT = 2       // Fixed lot per trade
               };
enum EServerDST{ SDST_US = 0,       // Server follows US daylight saving (GMT+2/+3)
                 SDST_EU = 1,       // Server follows EU daylight saving
                 SDST_NONE = 2      // Server has no daylight saving
               };

//--------------------------------------------------------------------
input group "RANGE (New York time)"
input string          InpRangeStart   = "08:12";   // Range start (inclusive)
input string          InpRangeEnd     = "09:12";   // Range end (exclusive) = first possible trade bar
input ENUM_TIMEFRAMES InpTF           = PERIOD_M1; // Signal timeframe (the Pine default is 1-minute)

input group "ENTRY"
input bool      InpRequireCloseOut = false;        // Require a CLOSE outside first (off = a wick is enough)
input int       InpMaxTradesDay    = 1;            // Max trades per day
input ESideMode InpSides           = SIDE_BOTH;    // Directions

input group "STOP / TARGET"
input int     InpATRPeriod  = 14;                  // ATR length (signal timeframe)
input double  InpSLATR      = 1.8;                 // Stop = ATR x
input ETPMode InpTPMode     = TP_ATR;              // Take-profit mode
input double  InpTPStopMult = 2.0;                 // Stop-multiple mode: TP = stop x
input double  InpTPATR      = 0.3;                 // ATR mode: TP = ATR x

input group "SESSION (New York time)"
input string InpNoEntryAfter = "15:00";            // No entries after
input bool   InpUseEOD       = true;               // Force end-of-day close
input string InpEODTime      = "15:55";            // End-of-day close

input group "SERVER CLOCK"
input EServerDST InpServerDST = SDST_US;           // Broker server daylight-saving rule
input int        InpServerGMT = 2;                 // Server GMT offset in winter

input group "RISK"
input ERiskMode InpRiskMode     = RISK_PERCENT;    // Risk mode
input double InpRiskPct         = 0.5;             // % mode: risk per trade
input double InpRiskCash        = 100.0;           // Cash mode: risk per trade
input double InpFixedLot        = 1.0;             // Lot mode: lots per trade
input double InpMaxRiskTradePct = 0.0;             // Skip a trade risking more than this % (0 = off)
input double InpMaxSpreadPts    = 0.0;             // Skip entry if spread > this many points (0 = off)
input ulong  InpMagic           = 26101901;        // Magic number
input int    InpSlippagePts     = 50;              // Max slippage (points)

input group "OUTPUT"
input int    InpMinTradesScore  = 100;             // Custom score is 0 below this many trades
input bool   InpWriteTradeCSV   = true;            // Single tests: write trades to Common\Files\SpecialORB_trades.csv
input bool   InpShowPanel       = true;            // Status panel (live / visual test)
input bool   InpVerbose         = false;           // Print every decision

//--------------------------------------------------------------------
CTrade   g_trade;
int      g_hATR = INVALID_HANDLE;
int      g_rS, g_rE, g_cut, g_eod;                 // minutes of day, NY
datetime g_lastBar = 0;
bool     g_isTester = false, g_isOptim = false, g_panel = false;
double   g_point; int g_digits;

// day state (NY day)
long   g_day = -1;
double g_hi = 0.0, g_lo = 0.0;
bool   g_building = false, g_ready = false;
int    g_trades = 0, g_pending = 0;
string g_status = "starting";

// NY offset cache (per server hour)
long   g_offHour = -1;
int    g_offSec  = 0;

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
datetime MakeDate(const int y, const int mo, const int d)
{
   MqlDateTime s; ZeroMemory(s); s.year = y; s.mon = mo; s.day = d;
   return StructToTime(s);
}
int DOW(const datetime t) { MqlDateTime s; TimeToStruct(t, s); return s.day_of_week; }
datetime NthSunday(const int y, const int mo, const int n)
{
   datetime first = MakeDate(y, mo, 1);
   return MakeDate(y, mo, 1 + (7 - DOW(first)) % 7 + 7 * (n - 1));
}
datetime LastSunday(const int y, const int mo)
{
   datetime nf = (mo == 12) ? MakeDate(y + 1, 1, 1) : MakeDate(y, mo + 1, 1);
   datetime last = nf - 86400;
   return last - DOW(last) * 86400;
}
bool USDST(const datetime utc)
{
   MqlDateTime s; TimeToStruct(utc, s);
   return utc >= NthSunday(s.year, 3, 2) + 7 * 3600 && utc < NthSunday(s.year, 11, 1) + 6 * 3600;
}
bool EUDST(const datetime utc)
{
   MqlDateTime s; TimeToStruct(utc, s);
   return utc >= LastSunday(s.year, 3) + 3600 && utc < LastSunday(s.year, 10) + 3600;
}
// seconds to ADD to server time to get New York time
int NYOffset(const datetime srv)
{
   long hk = (long)srv / 3600;
   if(hk == g_offHour) return g_offSec;
   datetime approx = srv - InpServerGMT * 3600;
   int srvDst = (InpServerDST == SDST_US) ? (USDST(approx) ? 1 : 0)
              : (InpServerDST == SDST_EU) ? (EUDST(approx) ? 1 : 0) : 0;
   datetime utc = srv - (InpServerGMT + srvDst) * 3600;
   int nyOff = -5 + (USDST(utc) ? 1 : 0);
   g_offHour = hk;
   g_offSec  = (nyOff - InpServerGMT - srvDst) * 3600;
   return g_offSec;
}
datetime ToNY(const datetime srv) { return srv + NYOffset(srv); }
int  TOD(const datetime t)    { return (int)(((long)t % 86400) / 60); }
long DayKey(const datetime t) { return (long)t / 86400; }
void VLog(const string m)     { if(InpVerbose) Print(m); }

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
ulong FindPosition()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      if(PositionGetInteger(POSITION_MAGIC) == (long)InpMagic && PositionGetString(POSITION_SYMBOL) == _Symbol) return tk;
   }
   return 0;
}
bool ClosePos(const ulong ticket, const string why)
{
   g_trade.SetTypeFillingBySymbol(_Symbol);
   bool ok = g_trade.PositionClose(ticket, (ulong)InpSlippagePts);
   uint rc = g_trade.ResultRetcode();
   if(!ok || (rc != TRADE_RETCODE_DONE && rc != TRADE_RETCODE_PLACED))
   { PrintFormat("close (%s) failed: retcode %u %s", why, rc, g_trade.ResultRetcodeDescription()); return false; }
   VLog("closed: " + why);
   return true;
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
   if(lots < mn) lots = mn;
   if(lots > mx) lots = mx;
   lots = NormalizeDouble(lots, vd);
   riskMoney = lots * perLot;
   if(InpMaxRiskTradePct > 0.0 && riskMoney / bal * 100.0 > InpMaxRiskTradePct + 1e-9)
   { VLog(StringFormat("trade would risk %.2f%%: skipped", riskMoney / bal * 100.0)); riskMoney = 0.0; return 0.0; }
   return lots;
}

//+------------------------------------------------------------------+
//| one closed bar of the signal timeframe                           |
//+------------------------------------------------------------------+
void ResetDay(const long dk)
{
   g_day = dk; g_hi = 0.0; g_lo = 0.0; g_building = false; g_ready = false;
   g_trades = 0; g_pending = 0; g_status = "new day: waiting for the range";
}

void OnBar()
{
   MqlRates r[];
   if(CopyRates(_Symbol, InpTF, 1, 1, r) != 1) return;
   datetime ny = ToNY(r[0].time);
   long     dk = DayKey(ny);
   int      tm = TOD(ny);
   if(dk != g_day) ResetDay(dk);

   // 1) build the range
   if(tm >= g_rS && tm < g_rE)
   {
      if(!g_building) { g_building = true; g_hi = r[0].high; g_lo = r[0].low; }
      else { if(r[0].high > g_hi) g_hi = r[0].high; if(r[0].low < g_lo) g_lo = r[0].low; }
      g_status = StringFormat("building range %.2f - %.2f", g_lo, g_hi);
      return;
   }
   if(tm < g_rE) return;                                   // before the range
   if(!g_ready)
   {
      if(!g_building) { g_status = "no bars in the range window today"; return; }
      g_ready = true; g_pending = 0;
      VLog(StringFormat("range locked %.2f - %.2f (%.1f pts)", g_lo, g_hi, (g_hi - g_lo) / g_point));
   }
   if(g_hi <= g_lo) return;

   ulong ticket = FindPosition();
   bool  flat   = (ticket == 0);

   // 2) arm the fade (only while flat), Pine logic
   if(flat)
   {
      if(InpRequireCloseOut)
      {
         bool cA = r[0].close > g_hi, cB = r[0].close < g_lo;
         if(cA && !cB) g_pending = -1;
         else if(cB && !cA) g_pending = 1;
      }
      else
      {
         bool sH = r[0].high > g_hi, sL = r[0].low < g_lo;
         if(sH && !sL) g_pending = -1;
         else if(sL && !sH) g_pending = 1;
         else if(sH && sL) g_pending = 0;
      }
   }

   // 3) trigger: close back inside the range
   if(!flat || g_pending == 0) return;
   if(g_trades >= InpMaxTradesDay) { g_status = "day done"; return; }
   if(tm >= g_cut) { g_status = "past entry cut-off"; return; }
   if(InpUseEOD && tm >= g_eod) return;
   bool inside = (r[0].close < g_hi && r[0].close > g_lo);
   if(!inside) { g_status = (g_pending > 0) ? "broke low, waiting for a close inside" : "broke high, waiting for a close inside"; return; }

   bool isBuy = (g_pending == 1);
   if(isBuy && InpSides == SIDE_SHORT) return;
   if(!isBuy && InpSides == SIDE_LONG) return;

   double a[];
   if(CopyBuffer(g_hATR, 0, 1, 1, a) != 1 || a[0] <= 0.0) return;
   double atr = a[0], slD = atr * InpSLATR;
   if(slD <= 0.0) return;

   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID), ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   if(bid <= 0.0 || ask <= 0.0) return;
   if(InpMaxSpreadPts > 0.0 && (ask - bid) > InpMaxSpreadPts * g_point + g_point * 0.01)
   { g_status = "spread too wide"; VLog("signal skipped: spread"); return; }

   double entry = isBuy ? ask : bid;
   double tpD;
   if(InpTPMode == TP_RANGE)         tpD = isBuy ? g_hi - entry : entry - g_lo;
   else if(InpTPMode == TP_STOPMULT) tpD = slD * InpTPStopMult;
   else                              tpD = atr * InpTPATR;
   if(tpD <= 0.0) { g_status = "target not beyond entry"; return; }       // Pine: TP must be past the price

   double sl = NormPrice(isBuy ? entry - slD : entry + slD);
   double tp = NormPrice(isBuy ? entry + tpD : entry - tpD);
   double minD = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * g_point;
   if(MathAbs(entry - sl) <= minD || MathAbs(tp - entry) <= minD) { g_status = "stop/target too close"; return; }

   double riskMoney = 0.0;
   double lots = CalcLots(isBuy, entry, sl, riskMoney);
   if(lots <= 0.0) { g_status = "lot size / risk cap"; return; }

   string cmt = StringFormat("SORB r=%.2f", riskMoney);
   g_trade.SetTypeFillingBySymbol(_Symbol);
   bool ok = isBuy ? g_trade.Buy(lots, _Symbol, 0.0, sl, tp, cmt) : g_trade.Sell(lots, _Symbol, 0.0, sl, tp, cmt);
   uint rc = g_trade.ResultRetcode();
   if(ok && (rc == TRADE_RETCODE_DONE || rc == TRADE_RETCODE_PLACED))
   {
      g_trades++; g_pending = 0;
      g_status = isBuy ? "faded the low: long" : "faded the high: short";
      VLog(StringFormat("%s %.2f lots @%.2f SL %.2f TP %.2f | range %.2f-%.2f ATR %.2f", isBuy ? "BUY" : "SELL",
                        lots, entry, sl, tp, g_lo, g_hi, atr));
   }
   else PrintFormat("order failed: retcode %u %s", rc, g_trade.ResultRetcodeDescription());
}

//+------------------------------------------------------------------+
//| events                                                           |
//+------------------------------------------------------------------+
void OnTick()
{
   datetime now = TimeCurrent();
   if(InpUseEOD && PositionsTotal() > 0)
   {
      int tm = TOD(ToNY(now));
      if(tm >= g_eod || tm < g_rS)                             // also catches a trade left over from a missed close
      {
         ulong tk = FindPosition();
         if(tk != 0) ClosePos(tk, "end-of-day close");
      }
   }
   datetime b0 = iTime(_Symbol, InpTF, 0);
   if(b0 == 0 || b0 == g_lastBar) return;
   g_lastBar = b0;
   int tmNow = TOD(ToNY(b0));
   if(tmNow < g_rS - 1 || tmNow > g_eod + 5) return;         // nothing to do outside the session
   OnBar();
   if(g_panel)
      Comment(StringFormat("SPECIAL ORB v1.00  (%s)\nRange %s-%s NY: %s\nTrades today %d / %d\nStatus: %s",
                           _Symbol, InpRangeStart, InpRangeEnd,
                           g_ready ? StringFormat("%.2f - %.2f", g_lo, g_hi) : (g_building ? "building" : "-"),
                           g_trades, InpMaxTradesDay, g_status));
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
         pside[k] = (type == DEAL_TYPE_BUY) ? 1 : -1;
         pin[k] = (datetime)HistoryDealGetInteger(d, DEAL_TIME);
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
   Print("================ SPECIAL ORB results ================");
   for(int side = 1; side >= -1; side -= 2)
   {
      int n = 0, w = 0, nR = 0, nTP = 0, nSL = 0; double gw = 0, gl = 0, sR = 0;
      for(int k = 0; k < m; k++)
      {
         if(pout[k] == 0 || pside[k] != side) continue;
         n++;
         if(net[k] > 0) { w++; gw += net[k]; } else gl -= net[k];
         if(risk[k] > 0) { sR += net[k] / risk[k]; nR++; }
         if(preason[k] == DEAL_REASON_TP) nTP++; else if(preason[k] == DEAL_REASON_SL) nSL++;
      }
      if(n == 0) continue;
      PrintFormat("%s %-5s trades %5d  win %5.1f%%  PF %5.2f  net %10.2f  avg R %+.3f  | target %d, stop %d, end-of-day %d",
                  _Symbol, side > 0 ? "long" : "short", n, 100.0 * w / n, gl > 0 ? gw / gl : 0.0, gw - gl,
                  nR > 0 ? sR / nR : 0.0, nTP, nSL, n - nTP - nSL);
   }
   Print("=====================================================");
   if(!InpWriteTradeCSV) return;
   int fh = FileOpen("SpecialORB_trades.csv", FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(fh == INVALID_HANDLE) return;
   FileWriteString(fh, "symbol,side,open,close,net,risk,R,exit\r\n");
   for(int k = 0; k < m; k++)
   {
      if(pout[k] == 0) continue;
      string ex = (preason[k] == DEAL_REASON_TP) ? "target" : (preason[k] == DEAL_REASON_SL) ? "stop" : "eod";
      FileWriteString(fh, StringFormat("%s,%s,%s,%s,%.2f,%.2f,%.4f,%s\r\n", _Symbol, pside[k] > 0 ? "buy" : "sell",
                      TimeToString(pin[k], TIME_DATE | TIME_SECONDS), TimeToString(pout[k], TIME_DATE | TIME_SECONDS),
                      net[k], risk[k], risk[k] > 0 ? net[k] / risk[k] : 0.0, ex));
   }
   FileClose(fh);
   Print("Every trade written to Common\\Files\\SpecialORB_trades.csv");
}

int OnInit()
{
   ChartSetInteger(0, CHART_SHOW_GRID, false);
   g_isTester = (bool)MQLInfoInteger(MQL_TESTER);
   g_isOptim  = (bool)MQLInfoInteger(MQL_OPTIMIZATION);
   g_panel    = InpShowPanel && (!g_isTester || (bool)MQLInfoInteger(MQL_VISUAL_MODE));
   g_point    = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   g_digits   = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);

   g_rS = ParseHHMM(InpRangeStart); g_rE = ParseHHMM(InpRangeEnd);
   g_cut = ParseHHMM(InpNoEntryAfter); g_eod = ParseHHMM(InpEODTime);
   if(g_rS < 0 || g_rE < 0 || g_cut < 0 || g_eod < 0) { Print("A time input is not valid. Use HH:MM."); return INIT_PARAMETERS_INCORRECT; }
   if(!(g_rS < g_rE && g_rE <= g_cut && g_cut <= g_eod)) { Print("Times must be in order: range start < range end <= no-entry time <= end-of-day close."); return INIT_PARAMETERS_INCORRECT; }
   if(InpATRPeriod < 1 || InpSLATR <= 0 || InpTPStopMult <= 0 || InpTPATR <= 0 || InpMaxTradesDay < 1)
   { Print("A stop/target input is out of range."); return INIT_PARAMETERS_INCORRECT; }
   if((InpRiskMode == RISK_PERCENT && InpRiskPct <= 0) || (InpRiskMode == RISK_CASH && InpRiskCash <= 0) || (InpRiskMode == RISK_LOT && InpFixedLot <= 0))
   { Print("The risk amount for the chosen risk mode must be above 0."); return INIT_PARAMETERS_INCORRECT; }
   if(PeriodSeconds(InpTF) > 3600) { Print("Use a signal timeframe of H1 or lower."); return INIT_PARAMETERS_INCORRECT; }

   g_hATR = iATR(_Symbol, InpTF, InpATRPeriod);
   if(g_hATR == INVALID_HANDLE) { PrintFormat("ATR failed (%d)", GetLastError()); return INIT_FAILED; }

   g_trade.SetExpertMagicNumber(InpMagic);
   g_trade.SetDeviationInPoints((ulong)InpSlippagePts);
   g_trade.LogLevel(InpVerbose ? LOG_LEVEL_ALL : LOG_LEVEL_ERRORS);

   if(!g_isOptim)
   {
      datetime now = TimeCurrent();
      PrintFormat("SPECIAL ORB on %s: range %s-%s NY, SL %.1f ATR, TP mode %d, max %d trade(s)/day | server %s = New York %s",
                  _Symbol, InpRangeStart, InpRangeEnd, InpSLATR, (int)InpTPMode, InpMaxTradesDay,
                  TimeToString(now, TIME_DATE | TIME_MINUTES), TimeToString(ToNY(now), TIME_DATE | TIME_MINUTES));
   }
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   if(g_isTester && !g_isOptim) Report();
   if(g_hATR != INVALID_HANDLE) IndicatorRelease(g_hATR);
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
