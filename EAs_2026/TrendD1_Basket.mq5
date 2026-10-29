//+------------------------------------------------------------------+
//| TrendD1_Basket.mq5                                                |
//| v1.00 -- slow daily trend-following on a basket of up to 7 pairs  |
//|                                                                    |
//| RULES (daily bars; broker server must close the day at New York   |
//| 17:00, i.e. GMT+2 / GMT+3, so there are 5 daily bars a week)      |
//|   Long entry : yesterday's close > highest high of the 55 days    |
//|                before it -> buy at today's open                   |
//|   Short entry: yesterday's close < lowest low of the 55 days      |
//|                before it -> sell at today's open                  |
//|   Filter     : (optional) longs only if SMA50 > SMA200, shorts    |
//|                only if SMA50 < SMA200                             |
//|   Stop       : 2 x ATR(20) from entry (real server-side stop)     |
//|   Trailing   : 3 x ATR(20) from the highest close since entry     |
//|                (lowest close for shorts); only ever tightens      |
//|   Exit       : close below the lowest low of the last 20 days     |
//|                (above the highest high for shorts) -> exit at     |
//|                the next open                                      |
//|   One trade per pair at a time.                                   |
//|                                                                    |
//| "Today's open" = InpActMinutes after the daily bar opens (default |
//| 60 min = server 01:00), to stay clear of the rollover spread.     |
//|                                                                    |
//| RISK MODES: % of balance, fixed cash per trade, or fixed lot.     |
//| Extra limits: per-trade risk cap, total open risk cap, max trades,|
//| max trades leaning the same way on one currency (e.g. 4 yen       |
//| crosses all short JPY = one big bet).                             |
//|                                                                    |
//| SPEED: everything runs once per pair per day; between days the    |
//| EA only compares the clock once a minute. Stops are server-side.  |
//+------------------------------------------------------------------+
#property copyright "Elyse"
#property version   "1.00"
#property description "Daily Donchian trend-following basket (USDJPY, GBPJPY, AUDUSD, EURUSD, USDCAD, EURJPY, AUDJPY)"

#include <Trade\Trade.mqh>

enum ERiskMode
{
   RISK_PERCENT = 0, // % of balance per trade
   RISK_CASH    = 1, // Fixed cash per trade
   RISK_LOT     = 2  // Fixed lot per trade
};

enum ESideMode
{
   SIDE_BOTH  = 0, // Longs and shorts
   SIDE_LONG  = 1, // Longs only
   SIDE_SHORT = 2  // Shorts only
};

//--------------------------------------------------------------------
input group "PAIRS (turn each on or off; names can be changed)"
input string InpSuffix      = "";        // Symbol suffix, e.g. ".r" (blank = none)
input bool   InpUse1        = true;      // Pair 1 on
input string InpSym1        = "USDJPY";  // Pair 1
input bool   InpUse2        = true;      // Pair 2 on
input string InpSym2        = "GBPJPY";  // Pair 2
input bool   InpUse3        = true;      // Pair 3 on
input string InpSym3        = "AUDUSD";  // Pair 3
input bool   InpUse4        = true;      // Pair 4 on
input string InpSym4        = "EURUSD";  // Pair 4
input bool   InpUse5        = true;      // Pair 5 on
input string InpSym5        = "USDCAD";  // Pair 5
input bool   InpUse6        = true;      // Pair 6 on
input string InpSym6        = "EURJPY";  // Pair 6
input bool   InpUse7        = true;      // Pair 7 on
input string InpSym7        = "AUDJPY";  // Pair 7

input group "SIGNAL (daily bars)"
input int       InpEntryDays   = 55;     // Breakout: highest high / lowest low of N days
input int       InpExitDays    = 20;     // Exit: lowest low / highest high of N days
input bool      InpUseMAFilter = false;  // Trend filter: SMA fast vs SMA slow
input int       InpMAFast      = 50;     // Fast SMA (days)
input int       InpMASlow      = 200;    // Slow SMA (days)
input int       InpATRPeriod   = 20;     // ATR period (days)
input double    InpInitATR     = 2.0;    // Initial stop (x ATR)
input double    InpTrailATR    = 3.0;    // Trailing stop from best close (x ATR)
input ESideMode InpSides       = SIDE_BOTH; // Directions traded

input group "EXECUTION"
input int    InpActMinutes  = 60;        // Act this many minutes after the daily open (server)
input double InpMaxSpreadPips = 5.0;     // Max spread to enter (pips, 0 = off)
input int    InpEntryWindowMin = 360;    // Keep retrying a too-wide-spread entry for this many minutes
input int    InpSlippagePts = 20;        // Max slippage (points)
input ulong  InpMagic       = 26101602;  // Magic number

input group "RISK"
input ERiskMode InpRiskMode    = RISK_PERCENT; // Risk mode
input double InpRiskPct        = 0.5;    // % mode: risk per trade (% of balance)
input double InpRiskCash       = 50.0;   // Cash mode: risk per trade (account currency)
input double InpFixedLot       = 0.01;   // Lot mode: lots per trade
input double InpMaxRiskTradePct= 1.0;    // Skip a trade that would risk more than this % (0 = off)
input double InpMaxOpenRiskPct = 0.0;    // Max total open risk % (0 = off)
input int    InpMaxOpenTrades  = 7;      // Max open trades (all pairs)
input int    InpMaxPerCcy      = 0;      // Max trades leaning the same way on one currency (0 = off)

input group "OPTIMISATION AND OUTPUT"
input int    InpMinTradesScore = 50;     // Custom score is 0 below this many trades
input bool   InpWriteTradeCSV  = true;   // Single tests: write trades to Common\Files\TrendD1_trades.csv
input bool   InpShowPanel      = true;   // Status panel (live / visual test)
input bool   InpVerbose        = false;  // Print every decision

//--------------------------------------------------------------------
#define NP 7

struct SPair
{
   string name, sym, ccy1, ccy2;
   bool   on;
   double pip, point;
   int    digits;
   int    hATR, hMAf, hMAs;
   long   mgmtDay;      // day key when the open trade was last managed
   long   entryDay;     // day key when the entry check finished
   string status;
};

SPair  g_p[NP];
CTrade g_trade;
bool   g_isTester = false, g_isOptim = false, g_panel = false;
datetime g_nextCheck = 0;

//+------------------------------------------------------------------+
//| helpers                                                          |
//+------------------------------------------------------------------+
int  TOD(const datetime t)    { return (int)(((long)t % 86400) / 60); }
long DayKey(const datetime t) { return (long)t / 86400; }
void VLog(const string m)     { if(InpVerbose) Print(m); }

double NormPrice(const SPair &p, const double price)
{
   double ts = SymbolInfoDouble(p.sym, SYMBOL_TRADE_TICK_SIZE);
   if(ts <= 0.0) ts = p.point;
   return NormalizeDouble(MathRound(price / ts) * ts, p.digits);
}

bool Buf1(const int handle, double &val)
{
   double a[];
   if(CopyBuffer(handle, 0, 1, 1, a) != 1) return false;
   val = a[0];
   return (val != EMPTY_VALUE && MathIsValidNumber(val));
}

double LossMoney(const string sym, const bool isBuy, const double lots, const double entry, const double sl)
{
   if(sl <= 0.0) return 0.0;
   if(isBuy && sl >= entry)  return 0.0;
   if(!isBuy && sl <= entry) return 0.0;
   double pr = 0.0;
   if(OrderCalcProfit(isBuy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, sym, lots, entry, sl, pr))
      return MathAbs(pr);
   double tv = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_VALUE);
   double ts = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
   if(tv <= 0.0 || ts <= 0.0) return 0.0;
   return MathAbs(entry - sl) / ts * tv * lots;
}

ulong FindPosition(const string sym)
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      if(PositionGetInteger(POSITION_MAGIC) != (long)InpMagic) continue;
      if(PositionGetString(POSITION_SYMBOL) != sym) continue;
      return tk;
   }
   return 0;
}

int CountOpen()
{
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk != 0 && PositionGetInteger(POSITION_MAGIC) == (long)InpMagic) n++;
   }
   return n;
}

double OpenRiskMoney()
{
   double sum = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || PositionGetInteger(POSITION_MAGIC) != (long)InpMagic) continue;
      bool isBuy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      sum += LossMoney(PositionGetString(POSITION_SYMBOL), isBuy, PositionGetDouble(POSITION_VOLUME),
                       PositionGetDouble(POSITION_PRICE_OPEN), PositionGetDouble(POSITION_SL));
   }
   return sum;
}

// net count of open trades leaning on currency c: +1 long c, -1 short c
int CcyLean(const string c)
{
   int lean = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || PositionGetInteger(POSITION_MAGIC) != (long)InpMagic) continue;
      string s = PositionGetString(POSITION_SYMBOL);
      int dir = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? 1 : -1;
      string b = SymbolInfoString(s, SYMBOL_CURRENCY_BASE);
      string q = SymbolInfoString(s, SYMBOL_CURRENCY_PROFIT);
      StringToUpper(b); StringToUpper(q);
      if(b == c) lean += dir;
      if(q == c) lean -= dir;
   }
   return lean;
}

bool ClosePos(const ulong ticket, const string sym, const string why)
{
   g_trade.SetTypeFillingBySymbol(sym);
   bool ok = g_trade.PositionClose(ticket, (ulong)InpSlippagePts);
   uint rc = g_trade.ResultRetcode();
   if(!ok || (rc != TRADE_RETCODE_DONE && rc != TRADE_RETCODE_PLACED))
   {
      PrintFormat("[%s] close (%s) failed: retcode %u %s", sym, why, rc, g_trade.ResultRetcodeDescription());
      return false;
   }
   VLog(StringFormat("[%s] closed: %s", sym, why));
   return true;
}

//+------------------------------------------------------------------+
//| lot size for the chosen risk mode                                |
//+------------------------------------------------------------------+
double CalcLots(const SPair &p, const bool isBuy, const double entry, const double sl, double &riskMoney)
{
   riskMoney = 0.0;
   double bal    = AccountInfoDouble(ACCOUNT_BALANCE);
   double perLot = LossMoney(p.sym, isBuy, 1.0, entry, sl);
   if(perLot <= 0.0 || bal <= 0.0) return 0.0;

   double mn = SymbolInfoDouble(p.sym, SYMBOL_VOLUME_MIN);
   double mx = SymbolInfoDouble(p.sym, SYMBOL_VOLUME_MAX);
   double st = SymbolInfoDouble(p.sym, SYMBOL_VOLUME_STEP);
   if(st <= 0.0) st = 0.01;
   int vd = (int)MathMax(0, MathCeil(-MathLog10(st) - 1e-9));

   double lots;
   if(InpRiskMode == RISK_LOT)
      lots = MathFloor(InpFixedLot / st + 1e-9) * st;
   else
   {
      double target = (InpRiskMode == RISK_PERCENT) ? bal * InpRiskPct / 100.0 : InpRiskCash;
      if(target <= 0.0) return 0.0;
      lots = MathFloor(target / perLot / st + 1e-9) * st;
   }
   if(lots < mn) lots = mn;                        // checked against the cap below
   if(lots > mx) lots = mx;
   lots = NormalizeDouble(lots, vd);

   riskMoney = lots * perLot;
   double riskPct = riskMoney / bal * 100.0;
   if(InpMaxRiskTradePct > 0.0 && riskPct > InpMaxRiskTradePct + 1e-9)
   {
      VLog(StringFormat("[%s] trade would risk %.2f%% > cap %.2f%%: skipped", p.sym, riskPct, InpMaxRiskTradePct));
      riskMoney = 0.0;
      return 0.0;
   }
   return lots;
}

//+------------------------------------------------------------------+
//| daily work for one pair                                          |
//+------------------------------------------------------------------+
// highest high / lowest low over shifts [from .. from+n-1]
bool RangeHL(const string sym, const int from, const int n, double &hh, double &ll)
{
   double h[], l[];
   if(CopyHigh(sym, PERIOD_D1, from, n, h) != n) return false;
   if(CopyLow(sym, PERIOD_D1, from, n, l) != n) return false;
   hh = h[ArrayMaximum(h)];
   ll = l[ArrayMinimum(l)];
   return true;
}

// trail and channel exit for an open trade. returns true if the trade is still open
bool ManageTrade(SPair &p, const ulong ticket, const double atr, const double c1)
{
   if(!PositionSelectByTicket(ticket)) return false;
   bool     isBuy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
   double   sl    = PositionGetDouble(POSITION_SL);
   double   tp    = PositionGetDouble(POSITION_TP);
   datetime ot    = (datetime)PositionGetInteger(POSITION_TIME);

   // 1) channel exit on yesterday's close
   double hh, ll;
   if(RangeHL(p.sym, 2, InpExitDays, hh, ll))
   {
      if(isBuy && c1 < ll)  { ClosePos(ticket, p.sym, StringFormat("close below %d-day low", InpExitDays));  return false; }
      if(!isBuy && c1 > hh) { ClosePos(ticket, p.sym, StringFormat("close above %d-day high", InpExitDays)); return false; }
   }

   // 2) trailing stop from the best close since the entry day (completed bars only)
   int sh = iBarShift(p.sym, PERIOD_D1, ot, false);           // bar that contains the entry
   if(sh < 1) return true;                                     // opened today: nothing to trail yet
   double c[];
   if(CopyClose(p.sym, PERIOD_D1, 1, sh, c) != sh) return true;
   double best = isBuy ? c[ArrayMaximum(c)] : c[ArrayMinimum(c)];
   double newSL = NormPrice(p, isBuy ? best - InpTrailATR * atr : best + InpTrailATR * atr);

   double bid  = SymbolInfoDouble(p.sym, SYMBOL_BID);
   double ask  = SymbolInfoDouble(p.sym, SYMBOL_ASK);
   double minD = MathMax((double)SymbolInfoInteger(p.sym, SYMBOL_TRADE_STOPS_LEVEL),
                         (double)SymbolInfoInteger(p.sym, SYMBOL_TRADE_FREEZE_LEVEL)) * p.point;
   if(isBuy)
   {
      if(newSL <= sl + p.point * 0.5) return true;           // only tighten
      if(newSL >= bid - minD)                                  // price already through the new stop
      { ClosePos(ticket, p.sym, "price below trailing stop"); return false; }
   }
   else
   {
      if(sl > 0.0 && newSL >= sl - p.point * 0.5) return true;
      if(newSL <= ask + minD)
      { ClosePos(ticket, p.sym, "price above trailing stop"); return false; }
   }
   if(g_trade.PositionModify(ticket, newSL, tp))
      VLog(StringFormat("[%s] trailing stop -> %.5f", p.sym, newSL));
   else
      PrintFormat("[%s] trailing stop move failed: retcode %u %s", p.sym, g_trade.ResultRetcode(), g_trade.ResultRetcodeDescription());
   return true;
}

// returns true when the entry check for today is finished (traded, no signal, or blocked);
// false = try again later today (spread too wide)
bool TryEntry(SPair &p, const double atr, const double c1)
{
   double hh, ll;
   if(!RangeHL(p.sym, 2, InpEntryDays, hh, ll)) { p.status = "not enough history"; return true; }

   bool longSig  = (c1 > hh) && InpSides != SIDE_SHORT;
   bool shortSig = (c1 < ll) && InpSides != SIDE_LONG;
   if(!longSig && !shortSig) { p.status = "no breakout"; return true; }

   if(InpUseMAFilter)
   {
      double f, s;
      if(!Buf1(p.hMAf, f) || !Buf1(p.hMAs, s)) { p.status = "MA not ready"; return true; }
      if(longSig && f <= s)  { p.status = "long blocked by MA filter";  return true; }
      if(shortSig && f >= s) { p.status = "short blocked by MA filter"; return true; }
   }
   bool isBuy = longSig;

   if(CountOpen() >= InpMaxOpenTrades) { p.status = "max open trades"; return true; }
   if(InpMaxPerCcy > 0)
   {
      int dir = isBuy ? 1 : -1;
      int b0 = CcyLean(p.ccy1), q0 = CcyLean(p.ccy2);
      int b1 = b0 + dir,       q1 = q0 - dir;
      if((MathAbs(b1) > InpMaxPerCcy && MathAbs(b1) > MathAbs(b0)) ||
         (MathAbs(q1) > InpMaxPerCcy && MathAbs(q1) > MathAbs(q0)))
      { p.status = "currency limit"; VLog(StringFormat("[%s] skipped: too many trades on %s/%s", p.sym, p.ccy1, p.ccy2)); return true; }
   }

   double bid = SymbolInfoDouble(p.sym, SYMBOL_BID);
   double ask = SymbolInfoDouble(p.sym, SYMBOL_ASK);
   if(bid <= 0.0 || ask <= 0.0) return false;
   if(InpMaxSpreadPips > 0.0 && (ask - bid) > InpMaxSpreadPips * p.pip + p.point * 0.01)
   {
      p.status = StringFormat("spread %.1f too wide, retrying", (ask - bid) / p.pip);
      return false;
   }

   double entry = isBuy ? ask : bid;
   double sl    = NormPrice(p, isBuy ? entry - InpInitATR * atr : entry + InpInitATR * atr);
   double minD  = (double)SymbolInfoInteger(p.sym, SYMBOL_TRADE_STOPS_LEVEL) * p.point;
   if(MathAbs(entry - sl) <= minD) { p.status = "stop too close"; return true; }

   double riskMoney = 0.0;
   double lots = CalcLots(p, isBuy, entry, sl, riskMoney);
   if(lots <= 0.0) { p.status = "lot size / risk cap"; return true; }

   if(InpMaxOpenRiskPct > 0.0)
   {
      double cap = AccountInfoDouble(ACCOUNT_BALANCE) * InpMaxOpenRiskPct / 100.0;
      if(OpenRiskMoney() + riskMoney > cap + 1e-6) { p.status = "open-risk cap"; return true; }
   }

   string cmt = StringFormat("TD1 r=%.2f", riskMoney);
   g_trade.SetTypeFillingBySymbol(p.sym);
   bool ok = isBuy ? g_trade.Buy(lots, p.sym, 0.0, sl, 0.0, cmt) : g_trade.Sell(lots, p.sym, 0.0, sl, 0.0, cmt);
   uint rc = g_trade.ResultRetcode();
   if(ok && (rc == TRADE_RETCODE_DONE || rc == TRADE_RETCODE_PLACED))
   {
      p.status = isBuy ? "bought breakout" : "sold breakout";
      VLog(StringFormat("[%s] %s %.2f lots @%.5f SL %.5f ATR %.5f risk %.2f", p.sym, isBuy ? "BUY" : "SELL",
                        lots, entry, sl, atr, riskMoney));
      return true;
   }
   PrintFormat("[%s] order failed: retcode %u %s", p.sym, rc, g_trade.ResultRetcodeDescription());
   return true;                                               // do not hammer the server; next signal tomorrow
}

void DailyWork(SPair &p, const datetime now)
{
   datetime d0 = iTime(p.sym, PERIOD_D1, 0);
   if(d0 <= 0 || DayKey(d0) != DayKey(now)) return;           // today's daily bar not formed yet on this pair
   long dk = DayKey(d0);
   if(p.mgmtDay == dk && p.entryDay == dk) return;

   double atr;
   if(!Buf1(p.hATR, atr) || atr <= 0.0) { p.status = "ATR not ready"; return; }
   double c1 = iClose(p.sym, PERIOD_D1, 1);
   if(c1 <= 0.0) return;

   ulong ticket = FindPosition(p.sym);
   if(p.mgmtDay != dk)
   {
      p.mgmtDay = dk;
      if(ticket != 0 && ManageTrade(p, ticket, atr, c1)) { p.status = "in trade"; p.entryDay = dk; return; }
      ticket = 0;
   }
   if(p.entryDay == dk) return;
   if(ticket == 0) ticket = FindPosition(p.sym);
   if(ticket != 0) { p.entryDay = dk; p.status = "in trade"; return; }

   bool finished = TryEntry(p, atr, c1);
   if(finished || TOD(now) > InpActMinutes + InpEntryWindowMin)
   {
      if(!finished) p.status = "spread stayed too wide: no entry today";
      p.entryDay = dk;
   }
}

void Process()
{
   datetime now = TimeCurrent();
   if(now <= 0 || now < g_nextCheck) return;
   g_nextCheck = (datetime)((long)now + 60 - (long)now % 60); // at most once per minute
   if(TOD(now) < InpActMinutes) return;
   MqlDateTime d; TimeToStruct(now, d);
   if(d.day_of_week == 0 || d.day_of_week == 6) return;
   for(int i = 0; i < NP; i++)
      if(g_p[i].on) DailyWork(g_p[i], now);
}

void DrawPanel()
{
   string mode = (InpRiskMode == RISK_PERCENT) ? StringFormat("%.2f%% of balance", InpRiskPct)
               : (InpRiskMode == RISK_CASH)    ? StringFormat("%.2f cash", InpRiskCash)
                                               : StringFormat("%.2f lots", InpFixedLot);
   string s = StringFormat("Trend D1 basket v1.00\nBreakout %d / exit %d days, stop %.1f ATR, trail %.1f ATR%s\nRisk %s   open trades %d   open risk %.2f%%\n",
                           InpEntryDays, InpExitDays, InpInitATR, InpTrailATR, InpUseMAFilter ? ", MA filter on" : "",
                           mode, CountOpen(), OpenRiskMoney() / MathMax(AccountInfoDouble(ACCOUNT_BALANCE), 1.0) * 100.0);
   for(int i = 0; i < NP; i++)
      s += StringFormat("%-8s %s\n", g_p[i].name, g_p[i].on ? g_p[i].status : "off");
   Comment(s);
}

//+------------------------------------------------------------------+
//| results by pair at the end of a single test                      |
//+------------------------------------------------------------------+
void Report()
{
   if(!HistorySelect(0, TimeCurrent() + 86400)) return;
   int nd = HistoryDealsTotal();
   long     pid[];
   double   net[];
   double   swp[];
   double   risk[];
   int      pidx[];
   int      pside[];
   int      preason[];
   datetime pin[];
   datetime pout[];
   string   psym[];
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
         ArrayResize(pid, m); ArrayResize(net, m); ArrayResize(swp, m); ArrayResize(risk, m); ArrayResize(pidx, m);
         ArrayResize(pside, m); ArrayResize(preason, m); ArrayResize(pin, m); ArrayResize(pout, m); ArrayResize(psym, m);
         pid[k] = id; net[k] = 0; swp[k] = 0; risk[k] = 0; pout[k] = 0; preason[k] = -1;
         psym[k] = HistoryDealGetString(d, DEAL_SYMBOL);
         pside[k] = (type == DEAL_TYPE_BUY) ? 1 : -1;
         pin[k] = (datetime)HistoryDealGetInteger(d, DEAL_TIME);
         pidx[k] = -1;
         for(int q = 0; q < NP; q++) if(g_p[q].on && g_p[q].sym == psym[k]) pidx[k] = q;
      }
      double sw = HistoryDealGetDouble(d, DEAL_SWAP);
      net[k] += HistoryDealGetDouble(d, DEAL_PROFIT) + sw + HistoryDealGetDouble(d, DEAL_COMMISSION);
      swp[k] += sw;
      if(HistoryDealGetInteger(d, DEAL_ENTRY) == DEAL_ENTRY_IN)
      {
         string c = HistoryDealGetString(d, DEAL_COMMENT);
         int at = StringFind(c, "r=");
         if(at >= 0) risk[k] = StringToDouble(StringSubstr(c, at + 2));
      }
      else
      {
         pout[k] = (datetime)HistoryDealGetInteger(d, DEAL_TIME);
         preason[k] = (int)HistoryDealGetInteger(d, DEAL_REASON);
      }
   }

   Print("================ Trend D1 results by pair ================");
   for(int q = 0; q < NP; q++)
   {
      if(!g_p[q].on) continue;
      int n = 0, w = 0, nR = 0; double gw = 0, gl = 0, sR = 0, sw = 0, days = 0;
      for(int k = 0; k < m; k++)
      {
         if(pidx[k] != q || pout[k] == 0) continue;
         n++; sw += swp[k]; days += (double)(pout[k] - pin[k]) / 86400.0;
         if(net[k] > 0) { w++; gw += net[k]; } else gl -= net[k];
         if(risk[k] > 0) { sR += net[k] / risk[k]; nR++; }
      }
      PrintFormat("%-8s trades %4d  win %5.1f%%  PF %5.2f  net %10.2f  avg R %+.3f  swap %9.2f  avg hold %.0f days",
                  g_p[q].sym, n, n > 0 ? 100.0 * w / n : 0.0, gl > 0 ? gw / gl : 0.0, gw - gl,
                  nR > 0 ? sR / nR : 0.0, sw, n > 0 ? days / n : 0.0);
   }
   Print("==========================================================");

   if(!InpWriteTradeCSV) return;
   int fh = FileOpen("TrendD1_trades.csv", FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(fh == INVALID_HANDLE) return;
   FileWriteString(fh, "symbol,side,open,close,net,swap,risk,R,exit\r\n");
   for(int k = 0; k < m; k++)
   {
      if(pout[k] == 0) continue;
      string ex = (preason[k] == DEAL_REASON_SL) ? "stop" : "other";
      FileWriteString(fh, StringFormat("%s,%s,%s,%s,%.2f,%.2f,%.2f,%.4f,%s\r\n", psym[k], pside[k] > 0 ? "buy" : "sell",
                      TimeToString(pin[k], TIME_DATE | TIME_SECONDS), TimeToString(pout[k], TIME_DATE | TIME_SECONDS),
                      net[k], swp[k], risk[k], risk[k] > 0 ? net[k] / risk[k] : 0.0, ex));
   }
   FileClose(fh);
   Print("Every trade written to Common\\Files\\TrendD1_trades.csv");
}

//+------------------------------------------------------------------+
//| init / events                                                    |
//+------------------------------------------------------------------+
bool InitPair(SPair &p, const bool on, const string name)
{
   p.name = name; p.sym = name + InpSuffix; p.on = on && StringLen(name) > 0;
   p.hATR = p.hMAf = p.hMAs = INVALID_HANDLE;
   p.mgmtDay = -1; p.entryDay = -1;
   p.status = p.on ? "waiting for the day" : "off";
   if(!p.on) return true;

   if(!SymbolSelect(p.sym, true))
   { PrintFormat("Symbol %s not found. Check the suffix or switch this pair off.", p.sym); return false; }
   p.digits = (int)SymbolInfoInteger(p.sym, SYMBOL_DIGITS);
   p.point  = SymbolInfoDouble(p.sym, SYMBOL_POINT);
   p.pip    = (p.digits == 3 || p.digits == 5) ? p.point * 10.0 : p.point;
   p.ccy1   = SymbolInfoString(p.sym, SYMBOL_CURRENCY_BASE);
   p.ccy2   = SymbolInfoString(p.sym, SYMBOL_CURRENCY_PROFIT);
   StringToUpper(p.ccy1); StringToUpper(p.ccy2);

   p.hATR = iATR(p.sym, PERIOD_D1, InpATRPeriod);
   if(p.hATR == INVALID_HANDLE) { PrintFormat("%s: ATR failed (%d)", p.sym, GetLastError()); return false; }
   if(InpUseMAFilter)
   {
      p.hMAf = iMA(p.sym, PERIOD_D1, InpMAFast, 0, MODE_SMA, PRICE_CLOSE);
      p.hMAs = iMA(p.sym, PERIOD_D1, InpMASlow, 0, MODE_SMA, PRICE_CLOSE);
      if(p.hMAf == INVALID_HANDLE || p.hMAs == INVALID_HANDLE) { PrintFormat("%s: MA failed (%d)", p.sym, GetLastError()); return false; }
   }

   // warn if the broker has Sunday daily bars (rules assume 5 bars a week)
   MqlRates r[];
   int n = CopyRates(p.sym, PERIOD_D1, 1, 300, r);
   int sundays = 0;
   for(int i = 0; i < n; i++) { MqlDateTime d; TimeToStruct(r[i].time, d); if(d.day_of_week == 0) sundays++; }
   if(sundays > 0)
      PrintFormat("WARNING %s: %d Sunday daily bars found. This broker's day does not end at the New York close, so the 55/20-day counts will be off.", p.sym, sundays);
   return true;
}

int OnInit()
{
   ChartSetInteger(0, CHART_SHOW_GRID, false);
   g_isTester = (bool)MQLInfoInteger(MQL_TESTER);
   g_isOptim  = (bool)MQLInfoInteger(MQL_OPTIMIZATION);
   g_panel    = InpShowPanel && (!g_isTester || (bool)MQLInfoInteger(MQL_VISUAL_MODE));

   if(InpEntryDays < 2 || InpExitDays < 2 || InpATRPeriod < 1 || InpInitATR <= 0 || InpTrailATR <= 0 ||
      InpMAFast < 1 || InpMASlow <= InpMAFast || InpActMinutes < 0 || InpActMinutes > 1380 || InpMaxOpenTrades < 1)
   { Print("A signal or execution input is out of range."); return INIT_PARAMETERS_INCORRECT; }
   if((InpRiskMode == RISK_PERCENT && InpRiskPct <= 0) || (InpRiskMode == RISK_CASH && InpRiskCash <= 0) ||
      (InpRiskMode == RISK_LOT && InpFixedLot <= 0))
   { Print("The risk amount for the chosen risk mode must be above 0."); return INIT_PARAMETERS_INCORRECT; }

   bool ok = true;
   if(!InitPair(g_p[0], InpUse1, InpSym1)) ok = false;
   if(!InitPair(g_p[1], InpUse2, InpSym2)) ok = false;
   if(!InitPair(g_p[2], InpUse3, InpSym3)) ok = false;
   if(!InitPair(g_p[3], InpUse4, InpSym4)) ok = false;
   if(!InitPair(g_p[4], InpUse5, InpSym5)) ok = false;
   if(!InitPair(g_p[5], InpUse6, InpSym6)) ok = false;
   if(!InitPair(g_p[6], InpUse7, InpSym7)) ok = false;
   if(!ok) return INIT_FAILED;
   int nOn = 0;
   for(int i = 0; i < NP; i++) if(g_p[i].on) nOn++;
   if(nOn == 0) { Print("All pairs are switched off."); return INIT_PARAMETERS_INCORRECT; }

   g_trade.SetExpertMagicNumber(InpMagic);
   g_trade.SetDeviationInPoints((ulong)InpSlippagePts);
   g_trade.SetAsyncMode(false);
   g_trade.LogLevel(InpVerbose ? LOG_LEVEL_ALL : LOG_LEVEL_ERRORS);

   EventSetTimer(60);
   if(!g_isOptim)
      PrintFormat("Trend D1 started: %d pairs | breakout %d, exit %d, stop %.1f ATR, trail %.1f ATR, MA filter %s | acting %d min after the daily open",
                  nOn, InpEntryDays, InpExitDays, InpInitATR, InpTrailATR, InpUseMAFilter ? "on" : "off", InpActMinutes);
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   if(g_isTester && !g_isOptim) Report();
   for(int i = 0; i < NP; i++)
   {
      if(g_p[i].hATR != INVALID_HANDLE) IndicatorRelease(g_p[i].hATR);
      if(g_p[i].hMAf != INVALID_HANDLE) IndicatorRelease(g_p[i].hMAf);
      if(g_p[i].hMAs != INVALID_HANDLE) IndicatorRelease(g_p[i].hMAs);
   }
   Comment("");
}

void OnTick()  { Process(); }
void OnTimer() { g_nextCheck = 0; Process(); if(g_panel) DrawPanel(); }

// Custom score: net profit / max equity drawdown (money)
double OnTester()
{
   if(TesterStatistics(STAT_TRADES) < InpMinTradesScore) return 0.0;
   double dd = TesterStatistics(STAT_EQUITY_DD);
   if(dd <= 0.0) dd = 1.0;
   return TesterStatistics(STAT_PROFIT) / dd;
}
//+------------------------------------------------------------------+
