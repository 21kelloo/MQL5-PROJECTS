//+------------------------------------------------------------------+
//| WPR_ATH_Combo.mq5                                                 |
//| v1.00 -- two strategies in one EA, each with its own switch,      |
//|          symbol, timeframe and magic number                       |
//|                                                                    |
//| MODULE 1: Williams %R Long (port of the Rust "WprLong")           |
//|   Entry : %R closes below -90 -> buy at the next bar's open.      |
//|           After any trade, no new long until %R has first gone    |
//|           back up to -90 (a fresh oversold is required).          |
//|   Exit  : mode 0 = close above the previous bar's high            |
//|           mode 1 = %R closes at or above -30                      |
//|           mode 2 = whichever comes first (default)                |
//|   Stop  : the original has no stop. A disaster stop of            |
//|           3 x ATR(14) is added so % / cash sizing can work        |
//|           (set it to 0 for no stop + fixed lot, exactly as the    |
//|           original).                                              |
//|                                                                    |
//| MODULE 2: ATH Breakout (port of the Pine "ATH Breakout")          |
//|   Track : running all-time high of the chart history             |
//|           (or a rolling N-bar high)                               |
//|   Entry : a bar CLOSES above the prior ATH -> buy at market       |
//|   Day   : max 1 trade per New York day; if the day opens already  |
//|           above the prior ATH, the whole day is skipped           |
//|   Stop  : ATR(14) x 1.1, target 0.8R (server-side SL/TP)          |
//|                                                                    |
//| Both modules are long only, like the originals.                   |
//| Each module trades its own symbol, so you can run them alone or   |
//| together (e.g. %R on US500 D1 and ATH on USTEC M15).              |
//+------------------------------------------------------------------+
#property copyright "Elyse"
#property version   "1.00"
#property description "Williams %R long + ATH breakout, separately or together"

#include <Trade\Trade.mqh>

enum ERiskMode { RISK_PERCENT = 0,  // % of balance per trade
                 RISK_CASH = 1,     // Fixed cash per trade
                 RISK_LOT = 2       // Fixed lot per trade
               };
enum EWprExit  { WEXIT_PRIORHIGH = 0, // Close above prior bar high
                 WEXIT_WPR = 1,       // %R at or above exit level
                 WEXIT_BOTH = 2       // Whichever comes first
               };
enum EServerDST{ SDST_US = 0,       // Server follows US daylight saving (GMT+2/+3)
                 SDST_EU = 1,       // Server follows EU daylight saving
                 SDST_NONE = 2      // Server has no daylight saving
               };

//--------------------------------------------------------------------
input group "MODULE 1: WILLIAMS %R LONG"
input bool            InpW_On        = true;        // Williams %R on
input string          InpW_Sym       = "US500";     // Symbol
input ENUM_TIMEFRAMES InpW_TF        = PERIOD_D1;   // Timeframe
input int             InpW_Period    = 14;          // %R period
input double          InpW_Entry     = -90.0;       // Entry: %R closes below
input double          InpW_ExitLvl   = -30.0;       // Exit: %R at or above
input EWprExit        InpW_ExitMode  = WEXIT_BOTH;  // Exit mode
input double          InpW_StopATR   = 3.0;         // Disaster stop (x ATR14, 0 = no stop: uses fixed lot)

input group "MODULE 2: ATH BREAKOUT"
input bool            InpA_On        = true;        // ATH breakout on
input string          InpA_Sym       = "USTEC";     // Symbol
input ENUM_TIMEFRAMES InpA_TF        = PERIOD_M15;  // Timeframe
input int             InpA_Lookback  = 0;           // Lookback bars (0 = all-time high of the history)
input bool            InpA_PriorBelow= true;        // Only the first close above (prior bar not above)
input int             InpA_ATRLen    = 14;          // ATR length
input double          InpA_ATRMult   = 1.1;         // Stop = ATR x
input double          InpA_RR        = 0.8;         // Target = risk x
input bool            InpA_GapSkip   = true;        // Skip the day if it opens above the prior ATH

input group "SERVER CLOCK (for the New York day of the ATH module)"
input EServerDST InpServerDST = SDST_US;            // Broker server daylight-saving rule
input int        InpServerGMT = 2;                  // Server GMT offset in winter

input group "RISK (both modules)"
input ERiskMode InpRiskMode     = RISK_PERCENT;     // Risk mode
input double InpRiskPct         = 0.5;              // % mode: risk per trade
input double InpRiskCash        = 100.0;            // Cash mode: risk per trade
input double InpFixedLot        = 1.0;              // Lot mode: lots per trade
input double InpMaxRiskTradePct = 0.0;              // Skip a trade risking more than this % (0 = off)
input ulong  InpMagic           = 26101910;         // Magic (Williams %R = this, ATH = this + 1)
input int    InpSlippagePts     = 50;               // Max slippage (points)

input group "OUTPUT"
input int    InpMinTradesScore  = 50;               // Custom score is 0 below this many trades
input bool   InpWriteTradeCSV   = true;             // Single tests: write trades to Common\Files\WPR_ATH_trades.csv
input bool   InpShowPanel       = true;             // Status panel (live / visual test)
input bool   InpVerbose         = false;            // Print every decision

//--------------------------------------------------------------------
CTrade g_trade;
bool   g_isTester = false, g_isOptim = false, g_panel = false;
long   g_offHour = -1;
int    g_offSec = 0;

// Williams %R state
bool     w_on = false;
string   w_sym, w_status = "off";
int      w_hWPR = INVALID_HANDLE, w_hATR = INVALID_HANDLE;
datetime w_last = 0;
bool     w_wait = false;

// ATH state
bool     a_on = false;
string   a_sym, a_status = "off";
int      a_hATR = INVALID_HANDLE;
datetime a_last = 0;
double   a_ath = 0.0;                 // running high including the last processed bar
long     a_day = -1;
bool     a_traded = false, a_gapSkip = false;

//+------------------------------------------------------------------+
//| time (New York day for the ATH module)                           |
//+------------------------------------------------------------------+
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
long NYDay(const datetime srv) { return ((long)srv + NYOffset(srv)) / 86400; }
void VLog(const string m) { if(InpVerbose) Print(m); }

//+------------------------------------------------------------------+
//| trading helpers                                                  |
//+------------------------------------------------------------------+
double NormPrice(const string sym, const double price)
{
   double ts = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
   if(ts <= 0.0) ts = SymbolInfoDouble(sym, SYMBOL_POINT);
   return NormalizeDouble(MathRound(price / ts) * ts, (int)SymbolInfoInteger(sym, SYMBOL_DIGITS));
}
double LossMoney(const string sym, const double lots, const double entry, const double sl)
{
   if(sl <= 0.0 || sl >= entry) return 0.0;                 // long only
   double pr = 0.0;
   if(OrderCalcProfit(ORDER_TYPE_BUY, sym, lots, entry, sl, pr)) return MathAbs(pr);
   double tv = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_VALUE), ts = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
   if(tv <= 0.0 || ts <= 0.0) return 0.0;
   return (entry - sl) / ts * tv * lots;
}
double CalcLots(const string sym, const double entry, const double sl, double &riskMoney)
{
   riskMoney = 0.0;
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   double mn = SymbolInfoDouble(sym, SYMBOL_VOLUME_MIN), mx = SymbolInfoDouble(sym, SYMBOL_VOLUME_MAX);
   double st = SymbolInfoDouble(sym, SYMBOL_VOLUME_STEP);
   if(st <= 0.0) st = 0.01;
   int vd = (int)MathMax(0, MathCeil(-MathLog10(st) - 1e-9));
   double perLot = LossMoney(sym, 1.0, entry, sl);
   double lots;
   if(InpRiskMode == RISK_LOT || perLot <= 0.0) lots = MathFloor(InpFixedLot / st + 1e-9) * st;   // no stop -> fixed lot
   else
   {
      double target = (InpRiskMode == RISK_PERCENT) ? bal * InpRiskPct / 100.0 : InpRiskCash;
      lots = MathFloor(target / perLot / st + 1e-9) * st;
   }
   if(lots < mn) lots = mn;
   if(lots > mx) lots = mx;
   lots = NormalizeDouble(lots, vd);
   riskMoney = lots * perLot;
   if(InpMaxRiskTradePct > 0.0 && bal > 0.0 && riskMoney / bal * 100.0 > InpMaxRiskTradePct + 1e-9)
   { VLog(StringFormat("[%s] trade would risk %.2f%%: skipped", sym, riskMoney / bal * 100.0)); riskMoney = 0.0; return 0.0; }
   return lots;
}
ulong FindPos(const string sym, const ulong magic)
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk != 0 && PositionGetInteger(POSITION_MAGIC) == (long)magic && PositionGetString(POSITION_SYMBOL) == sym) return tk;
   }
   return 0;
}
bool OpenLong(const string sym, const ulong magic, const double sl, const double tp, const string tag)
{
   double ask = SymbolInfoDouble(sym, SYMBOL_ASK);
   if(ask <= 0.0) return false;
   double risk = 0.0;
   double lots = CalcLots(sym, ask, sl, risk);
   if(lots <= 0.0) return false;
   g_trade.SetExpertMagicNumber(magic);
   g_trade.SetTypeFillingBySymbol(sym);
   string cmt = StringFormat("%s r=%.2f", tag, risk);
   bool ok = g_trade.Buy(lots, sym, 0.0, sl, tp, cmt);
   uint rc = g_trade.ResultRetcode();
   if(!ok || (rc != TRADE_RETCODE_DONE && rc != TRADE_RETCODE_PLACED))
   { PrintFormat("[%s] %s buy failed: retcode %u %s", sym, tag, rc, g_trade.ResultRetcodeDescription()); return false; }
   VLog(StringFormat("[%s] %s BUY %.2f lots @%.2f SL %.2f TP %.2f risk %.2f", sym, tag, lots, ask, sl, tp, risk));
   return true;
}
bool ClosePos(const ulong tk, const string sym, const ulong magic, const string why)
{
   g_trade.SetExpertMagicNumber(magic);
   g_trade.SetTypeFillingBySymbol(sym);
   bool ok = g_trade.PositionClose(tk, (ulong)InpSlippagePts);
   if(!ok) PrintFormat("[%s] close (%s) failed: %u", sym, why, g_trade.ResultRetcode());
   else VLog(StringFormat("[%s] closed: %s", sym, why));
   return ok;
}

//+------------------------------------------------------------------+
//| MODULE 1: Williams %R long, on each new bar                      |
//+------------------------------------------------------------------+
void WprBar()
{
   double v[];
   if(CopyBuffer(w_hWPR, 0, 1, 1, v) != 1) return;
   double wpr = v[0];
   if(wpr == EMPTY_VALUE || !MathIsValidNumber(wpr)) return;
   double c1 = iClose(w_sym, InpW_TF, 1), h2 = iHigh(w_sym, InpW_TF, 2);
   if(c1 <= 0.0 || h2 <= 0.0) return;

   ulong tk = FindPos(w_sym, InpMagic);
   bool inLong = (tk != 0), flat = (tk == 0);

   if(inLong) w_wait = true;                                 // block re-entry until %R leaves oversold
   if(w_wait && wpr >= InpW_Entry) w_wait = false;

   bool longSig  = flat && !w_wait && wpr < InpW_Entry;
   bool usePrior = (InpW_ExitMode == WEXIT_PRIORHIGH || InpW_ExitMode == WEXIT_BOTH);
   bool useWpr   = (InpW_ExitMode == WEXIT_WPR || InpW_ExitMode == WEXIT_BOTH);
   bool exitPrior = inLong && usePrior && c1 > h2;
   bool exitWpr   = inLong && useWpr && wpr >= InpW_ExitLvl;

   if(longSig)
   {
      double sl = 0.0;
      if(InpW_StopATR > 0.0)
      {
         double a[];
         if(CopyBuffer(w_hATR, 0, 1, 1, a) != 1 || a[0] <= 0.0) return;
         sl = NormPrice(w_sym, SymbolInfoDouble(w_sym, SYMBOL_ASK) - InpW_StopATR * a[0]);
      }
      if(OpenLong(w_sym, InpMagic, sl, 0.0, "WPR")) w_status = StringFormat("long, %%R %.1f", wpr);
      w_wait = true;
   }
   if(exitPrior || exitWpr)
   {
      string why = (exitPrior && exitWpr) ? "both exits" : exitPrior ? "close above prior high" : StringFormat("%%R %.1f >= %.1f", wpr, InpW_ExitLvl);
      if(ClosePos(tk, w_sym, InpMagic, why)) w_status = "closed: " + why;
      w_wait = true;
   }
   if(!longSig && !exitPrior && !exitWpr) w_status = StringFormat("%s, %%R %.1f%s", inLong ? "in trade" : "flat", wpr, w_wait && !inLong ? " (waiting for a fresh oversold)" : "");
}

//+------------------------------------------------------------------+
//| MODULE 2: ATH breakout, on each new bar                          |
//+------------------------------------------------------------------+
double AthPrior()
{
   // highest high BEFORE the bar that just closed (Pine: ath[1])
   if(InpA_Lookback > 0)
   {
      int idx = iHighest(a_sym, InpA_TF, MODE_HIGH, InpA_Lookback, 2);
      return (idx >= 0) ? iHigh(a_sym, InpA_TF, idx) : 0.0;
   }
   return a_ath;
}
void AthBar()
{
   MqlRates r[];
   if(CopyRates(a_sym, InpA_TF, 1, 1, r) != 1) return;
   double prior = AthPrior();
   long dk = NYDay(r[0].time);
   if(dk != a_day)
   {
      a_day = dk; a_traded = false;
      a_gapSkip = InpA_GapSkip && prior > 0.0 && r[0].open > prior;   // first bar of the day opened above the prior ATH
   }
   if(prior > 0.0)
   {
      bool closeAbove = r[0].close > prior;
      double c2 = iClose(a_sym, InpA_TF, 2);
      bool first = closeAbove && (c2 <= 0.0 || c2 <= prior);
      bool breakout = InpA_PriorBelow ? first : closeAbove;
      if(breakout && !a_traded && !a_gapSkip && FindPos(a_sym, InpMagic + 1) == 0)
      {
         double a[];
         if(CopyBuffer(a_hATR, 0, 1, 1, a) == 1 && a[0] > 0.0)
         {
            double ask  = SymbolInfoDouble(a_sym, SYMBOL_ASK);
            double pt   = SymbolInfoDouble(a_sym, SYMBOL_POINT);
            double stop = MathMin(r[0].close - a[0] * InpA_ATRMult, ask - pt);
            double risk = ask - stop;
            double sl = NormPrice(a_sym, stop), tp = NormPrice(a_sym, ask + risk * InpA_RR);
            if(risk > 0.0 && OpenLong(a_sym, InpMagic + 1, sl, tp, "ATH"))
            { a_traded = true; a_status = StringFormat("long breakout above %.2f", prior); }
         }
      }
   }
   // update the running all-time high with the bar that just closed
   if(r[0].high > a_ath) a_ath = r[0].high;
   if(!a_traded) a_status = a_gapSkip ? "gap above ATH: day skipped" : StringFormat("ATH %.2f", (InpA_Lookback > 0) ? AthPrior() : a_ath);
}

//+------------------------------------------------------------------+
//| events                                                           |
//+------------------------------------------------------------------+
void Process()
{
   if(w_on)
   {
      datetime t0 = iTime(w_sym, InpW_TF, 0);
      if(t0 > 0 && t0 != w_last) { w_last = t0; WprBar(); }
   }
   if(a_on)
   {
      datetime t0 = iTime(a_sym, InpA_TF, 0);
      if(t0 > 0 && t0 != a_last) { a_last = t0; AthBar(); }
   }
}
void OnTick()  { Process(); }
void OnTimer()
{
   Process();
   if(g_panel)
      Comment(StringFormat("Williams %%R + ATH v1.00\n%%R  (%s): %s\nATH (%s): %s", w_on ? w_sym : "off", w_status, a_on ? a_sym : "off", a_status));
}

void Report()
{
   if(!HistorySelect(0, TimeCurrent() + 86400)) return;
   int nd = HistoryDealsTotal();
   long     pid[];
   long     pmag[];
   double   net[];
   double   risk[];
   int      preason[];
   datetime pin[];
   datetime pout[];
   string   psym[];
   int m = 0;
   for(int i = 0; i < nd; i++)
   {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0) continue;
      long mg = HistoryDealGetInteger(d, DEAL_MAGIC);
      if(mg != (long)InpMagic && mg != (long)InpMagic + 1) continue;
      long type = HistoryDealGetInteger(d, DEAL_TYPE);
      if(type != DEAL_TYPE_BUY && type != DEAL_TYPE_SELL) continue;
      long id = HistoryDealGetInteger(d, DEAL_POSITION_ID);
      int k = -1;
      for(int j = m - 1; j >= 0; j--) if(pid[j] == id) { k = j; break; }
      if(k < 0)
      {
         k = m; m++;
         ArrayResize(pid, m); ArrayResize(pmag, m); ArrayResize(net, m); ArrayResize(risk, m); ArrayResize(preason, m);
         ArrayResize(pin, m); ArrayResize(pout, m); ArrayResize(psym, m);
         pid[k] = id; pmag[k] = mg; net[k] = 0; risk[k] = 0; pout[k] = 0; preason[k] = -1;
         psym[k] = HistoryDealGetString(d, DEAL_SYMBOL); pin[k] = (datetime)HistoryDealGetInteger(d, DEAL_TIME);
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
   Print("================ Williams %R + ATH results ================");
   for(int mod = 0; mod < 2; mod++)
   {
      int n = 0, w = 0, nR = 0, nTP = 0, nSL = 0; double gw = 0, gl = 0, sR = 0;
      for(int k = 0; k < m; k++)
      {
         if(pout[k] == 0 || pmag[k] != (long)InpMagic + mod) continue;
         n++;
         if(net[k] > 0) { w++; gw += net[k]; } else gl -= net[k];
         if(risk[k] > 0) { sR += net[k] / risk[k]; nR++; }
         if(preason[k] == DEAL_REASON_TP) nTP++; else if(preason[k] == DEAL_REASON_SL) nSL++;
      }
      if(n == 0) { PrintFormat("%s: no trades", mod == 0 ? "Williams %R" : "ATH breakout"); continue; }
      PrintFormat("%-12s trades %5d  win %5.1f%%  PF %5.2f  net %10.2f  avg R %+.3f  | target %d, stop %d, rule exit %d",
                  mod == 0 ? "Williams %R" : "ATH breakout", n, 100.0 * w / n, gl > 0 ? gw / gl : 0.0, gw - gl,
                  nR > 0 ? sR / nR : 0.0, nTP, nSL, n - nTP - nSL);
   }
   Print("==========================================================");
   if(!InpWriteTradeCSV) return;
   int fh = FileOpen("WPR_ATH_trades.csv", FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(fh == INVALID_HANDLE) return;
   FileWriteString(fh, "module,symbol,open,close,net,risk,R,exit\r\n");
   for(int k = 0; k < m; k++)
   {
      if(pout[k] == 0) continue;
      string ex = (preason[k] == DEAL_REASON_TP) ? "target" : (preason[k] == DEAL_REASON_SL) ? "stop" : "rule";
      FileWriteString(fh, StringFormat("%s,%s,%s,%s,%.2f,%.2f,%.4f,%s\r\n", pmag[k] == (long)InpMagic ? "WPR" : "ATH", psym[k],
                      TimeToString(pin[k], TIME_DATE | TIME_SECONDS), TimeToString(pout[k], TIME_DATE | TIME_SECONDS),
                      net[k], risk[k], risk[k] > 0 ? net[k] / risk[k] : 0.0, ex));
   }
   FileClose(fh);
   Print("Every trade written to Common\\Files\\WPR_ATH_trades.csv");
}

int OnInit()
{
   ChartSetInteger(0, CHART_SHOW_GRID, false);
   g_isTester = (bool)MQLInfoInteger(MQL_TESTER);
   g_isOptim  = (bool)MQLInfoInteger(MQL_OPTIMIZATION);
   g_panel    = InpShowPanel && (!g_isTester || (bool)MQLInfoInteger(MQL_VISUAL_MODE));

   if((InpRiskMode == RISK_PERCENT && InpRiskPct <= 0) || (InpRiskMode == RISK_CASH && InpRiskCash <= 0) || InpFixedLot <= 0)
   { Print("The risk amount must be above 0 (fixed lot is also used when a module has no stop)."); return INIT_PARAMETERS_INCORRECT; }

   // module 1
   w_on = InpW_On;
   if(w_on)
   {
      w_sym = InpW_Sym;
      if(InpW_Period < 1 || InpW_Entry > 0 || InpW_Entry < -100 || InpW_ExitLvl > 0 || InpW_ExitLvl < -100 || InpW_StopATR < 0)
      { Print("Williams %R inputs out of range (levels are between -100 and 0)."); return INIT_PARAMETERS_INCORRECT; }
      if(!SymbolSelect(w_sym, true)) { PrintFormat("WARNING: %s not found. Williams %%R module switched OFF.", w_sym); w_on = false; }
      else
      {
         w_hWPR = iWPR(w_sym, InpW_TF, InpW_Period);
         w_hATR = iATR(w_sym, InpW_TF, 14);
         if(w_hWPR == INVALID_HANDLE || w_hATR == INVALID_HANDLE) { Print("Williams %R indicator failed."); return INIT_FAILED; }
         w_status = "waiting for a bar";
      }
   }
   // module 2
   a_on = InpA_On;
   if(a_on)
   {
      a_sym = InpA_Sym;
      if(InpA_Lookback < 0 || InpA_ATRLen < 1 || InpA_ATRMult <= 0 || InpA_RR <= 0) { Print("ATH inputs out of range."); return INIT_PARAMETERS_INCORRECT; }
      if(!SymbolSelect(a_sym, true)) { PrintFormat("WARNING: %s not found. ATH module switched OFF.", a_sym); a_on = false; }
      else
      {
         a_hATR = iATR(a_sym, InpA_TF, InpA_ATRLen);
         if(a_hATR == INVALID_HANDLE) { Print("ATH ATR failed."); return INIT_FAILED; }
         // seed the all-time high with the history before the current bar
         int bars = Bars(a_sym, InpA_TF);
         if(bars > 2)
         {
            int idx = iHighest(a_sym, InpA_TF, MODE_HIGH, bars - 2, 2);
            if(idx >= 0) a_ath = iHigh(a_sym, InpA_TF, idx);
         }
         a_status = StringFormat("ATH %.2f", a_ath);
      }
   }
   if(!w_on && !a_on) { Print("Both modules are off (or their symbols were not found)."); return INIT_PARAMETERS_INCORRECT; }
   if(w_on && a_on && w_sym == a_sym) Print("Note: both modules trade the same symbol; they are kept apart by their magic numbers.");

   g_trade.SetDeviationInPoints((ulong)InpSlippagePts);
   g_trade.LogLevel(InpVerbose ? LOG_LEVEL_ALL : LOG_LEVEL_ERRORS);
   EventSetTimer(g_isTester ? 60 : 5);
   if(!g_isOptim)
      PrintFormat("Williams %%R + ATH started | %%R: %s | ATH: %s (seed ATH %.2f)",
                  w_on ? w_sym + " " + EnumToString(InpW_TF) : "off", a_on ? a_sym + " " + EnumToString(InpA_TF) : "off", a_ath);
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   if(g_isTester && !g_isOptim) Report();
   if(w_hWPR != INVALID_HANDLE) IndicatorRelease(w_hWPR);
   if(w_hATR != INVALID_HANDLE) IndicatorRelease(w_hATR);
   if(a_hATR != INVALID_HANDLE) IndicatorRelease(a_hATR);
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
