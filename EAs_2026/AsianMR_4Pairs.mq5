//+------------------------------------------------------------------+
//| AsianMR_4Pairs.mq5                                                |
//| v1.00 -- Asian-session mean reversion, M15, up to 4 FX pairs      |
//|                                                                    |
//| Idea: between the Tokyo open and the Frankfurt open, EURUSD,       |
//| GBPUSD, AUDUSD and EURGBP tend to swing around their short-term    |
//| average. When an M15 bar closes outside the Bollinger band, trade  |
//| back towards the average.                                          |
//|                                                                    |
//| RULES (all times are BROKER SERVER time, GMT+2 / GMT+3 on the US   |
//| daylight-saving schedule, so New York 17:00 = server 00:00)        |
//|   Entries   : signal bars that close 01:30 .. 07:30                |
//|   Flat by   : 08:45 (before Frankfurt 09:00)                       |
//|   Sell      : M15 close above upper band (SMA 20, 2.0 st.dev.)     |
//|   Buy       : M15 close below lower band                           |
//|   Filter    : ADX(14) on the signal bar below 20                   |
//|   Filter    : spread at or below the pair's cap (pips)             |
//|   Stop      : 1.5 x ATR(14) from entry                             |
//|   Target    : the band middle (SMA), moved to the new SMA on every |
//|               new M15 bar; if price is already past it the trade   |
//|               is closed at market                                  |
//|   Limit     : 1 trade per pair per session                         |
//|   Optional  : skip the session after an unusually wide New York    |
//|               session (range > 1.5 x its 20-day average)           |
//|   Optional  : skip days with high-impact news (calendar live,      |
//|               or a CSV file for backtests)                         |
//|                                                                    |
//| SPEED: all logic runs once per new M15 bar per pair, and is        |
//| skipped completely outside 01:30 - 08:45. Stops and targets are    |
//| real server-side SL/TP, so the tester fills them on every pair's   |
//| own ticks. OnTick does almost nothing on most ticks.               |
//|                                                                    |
//| MULTI-PAIR BACKTEST: attach to any of the four pairs (EURUSD M15   |
//| recommended). The tester loads the other pairs' ticks itself and   |
//| fills their SL/TP on their own prices. A 15-second timer makes     |
//| sure every pair's new bar is handled even if the chart pair is     |
//| quiet.                                                             |
//+------------------------------------------------------------------+
#property copyright "Elyse"
#property version   "1.00"
#property description "Asian-session mean reversion (M15) on EURUSD, GBPUSD, AUDUSD, EURGBP"

#include <Trade\Trade.mqh>

enum ENewsMode
{
   NEWS_OFF      = 0, // Off
   NEWS_CALENDAR = 1, // MT5 calendar (live/demo only)
   NEWS_FILE     = 2  // CSV file in Common\Files (works in backtests)
};

//--------------------------------------------------------------------
input group "PAIRS (turn each pair on or off)"
input string InpSuffix          = "";        // Symbol suffix, e.g. ".r" or "m" (blank = none)
input bool   InpUseEURUSD       = true;      // Trade EURUSD
input double InpSpreadEURUSD    = 1.0;       // EURUSD max spread (pips)
input bool   InpUseGBPUSD       = true;      // Trade GBPUSD
input double InpSpreadGBPUSD    = 1.5;       // GBPUSD max spread (pips)
input bool   InpUseAUDUSD       = true;      // Trade AUDUSD
input double InpSpreadAUDUSD    = 1.5;       // AUDUSD max spread (pips)
input bool   InpUseEURGBP       = true;      // Trade EURGBP
input double InpSpreadEURGBP    = 1.0;       // EURGBP max spread (pips)

input group "SESSION (broker server time, HH:MM)"
input string InpEntryStart      = "01:30";   // First signal-bar close allowed
input string InpEntryEnd        = "07:30";   // Last signal-bar close allowed
input string InpCloseTime       = "08:45";   // Close all trades at
input bool   InpSkipHolidays    = true;      // Skip 24 Dec - 2 Jan

input group "SIGNAL (M15)"
input int    InpMAPeriod        = 20;        // Band average length (bars)
input double InpBandDev         = 2.0;       // Band width (standard deviations)
input int    InpADXPeriod       = 14;        // ADX period
input double InpADXMax          = 20.0;      // Only trade if ADX is below
input int    InpATRPeriod       = 14;        // ATR period
input double InpStopATR         = 1.5;       // Stop distance (x ATR)
input double InpMinRewardSpread = 2.0;       // Skip if distance to target < this x spread
input int    InpMaxTradesSession= 1;         // Max trades per pair per session

input group "OPTIONAL: SKIP AFTER A WIDE NEW YORK SESSION"
input bool   InpUseNYFilter     = false;     // Use the New York range filter
input string InpNYStart         = "15:00";   // New York session start (server)
input string InpNYEnd           = "23:59";   // New York session end (server)
input double InpNYMult          = 1.5;       // Skip if NY range > this x average
input int    InpNYLookback      = 20;        // Average over this many sessions

input group "OPTIONAL: NEWS FILTER"
input ENewsMode InpNewsMode     = NEWS_OFF;  // News filter
input string InpNewsFile        = "AsianMR_news.csv"; // CSV in Common\Files: "2024.02.15 02:30,AUD"
input string InpNewsExtraCcy    = "";        // Extra currencies that block ALL pairs, e.g. "JPY,CNY"
input int    InpNewsBufferMin   = 30;        // Event counts if within this many minutes before the window

input group "RISK"
input double InpRiskPct         = 0.5;       // Risk per trade (% of balance)
input double InpMaxRiskTradePct = 1.0;       // Skip trade if min lot would risk more than this % (0 = off)
input double InpMaxOpenRiskPct  = 0.0;       // Max risk of all open trades % (0 = off; 1.8 for Goat Guard)
input int    InpMaxOpenTrades   = 4;         // Max open trades at once (all pairs)
input ulong  InpMagic           = 26101601;  // Magic number
input int    InpSlippagePts     = 10;        // Max slippage (points)

input group "OPTIMISATION AND OUTPUT"
input int    InpMinTradesScore  = 100;       // Custom score is 0 below this many trades
input bool   InpWriteTradeCSV   = true;      // Single tests: write every trade to Common\Files\AsianMR_trades.csv
input bool   InpShowPanel       = true;      // Show status panel (live / visual test)
input bool   InpVerbose         = false;     // Print every decision to the log (slow in tests)

//--------------------------------------------------------------------
#define NPAIRS 4

struct SPair
{
   string   name;       // base name, e.g. EURUSD
   string   sym;        // broker symbol (name + suffix)
   bool     on;
   double   maxSpreadPips;
   double   pip;
   double   point;
   int      digits;
   string   ccy1, ccy2;
   int      hBB, hADX, hATR;
   bool     done;       // handled the current M15 boundary
   long     tradeDay;   // day key of the last session it traded
   int      tradesToday;
   long     nyDay;      bool nyBlock;
   long     newsDay;    bool newsBlock;
   string   status;     // panel text
};

SPair    g_p[NPAIRS];
CTrade   g_trade;
int      g_start, g_end, g_close, g_nyStart, g_nyEnd;   // minutes of day
datetime g_boundary = 0;
bool     g_allDone  = false;
bool     g_isTester = false, g_isOptim = false, g_panel = false;
ENewsMode g_newsMode = NEWS_OFF;
datetime g_newsT[];
string   g_newsC[];
string   g_extraCcy[];

//+------------------------------------------------------------------+
//| helpers                                                          |
//+------------------------------------------------------------------+
int ParseHHMM(const string s)
{
   string t = s;
   StringTrimLeft(t); StringTrimRight(t);
   string parts[];
   if(StringSplit(t, ':', parts) != 2) return -1;
   int h = (int)StringToInteger(parts[0]);
   int m = (int)StringToInteger(parts[1]);
   if(h < 0 || h > 23 || m < 0 || m > 59) return -1;
   return h * 60 + m;
}

int  TOD(const datetime t)    { return (int)(((long)t % 86400) / 60); }
long DayKey(const datetime t) { return (long)t / 86400; }

void VLog(const string msg)
{
   if(InpVerbose) Print(msg);
}

bool IsHoliday(const datetime t)
{
   if(!InpSkipHolidays) return false;
   MqlDateTime d; TimeToStruct(t, d);
   return (d.mon == 12 && d.day >= 24) || (d.mon == 1 && d.day <= 2);
}

bool IsWeekday(const datetime t)
{
   MqlDateTime d; TimeToStruct(t, d);
   return d.day_of_week >= 1 && d.day_of_week <= 5;
}

double NormPrice(const SPair &p, const double price)
{
   double ts = SymbolInfoDouble(p.sym, SYMBOL_TRADE_TICK_SIZE);
   if(ts <= 0.0) ts = p.point;
   return NormalizeDouble(MathRound(price / ts) * ts, p.digits);
}

// one value from an indicator buffer at bar 1 (the bar that just closed)
bool Buf1(const int handle, const int buffer, double &val)
{
   double a[];
   if(CopyBuffer(handle, buffer, 1, 1, a) != 1) return false;
   val = a[0];
   return (val != EMPTY_VALUE && MathIsValidNumber(val));
}

// money lost if a position of `lots` is closed at `sl`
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

// this EA's position on a symbol (ticket, or 0 if none)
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
      if(tk == 0) continue;
      if(PositionGetInteger(POSITION_MAGIC) == (long)InpMagic) n++;
   }
   return n;
}

double OpenRiskMoney()
{
   double sum = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      if(PositionGetInteger(POSITION_MAGIC) != (long)InpMagic) continue;
      bool isBuy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      sum += LossMoney(PositionGetString(POSITION_SYMBOL), isBuy,
                       PositionGetDouble(POSITION_VOLUME),
                       PositionGetDouble(POSITION_PRICE_OPEN),
                       PositionGetDouble(POSITION_SL));
   }
   return sum;
}

bool ClosePos(const ulong ticket, const string sym, const string why)
{
   g_trade.SetTypeFillingBySymbol(sym);
   bool ok = g_trade.PositionClose(ticket, (ulong)InpSlippagePts);
   if(!ok || (g_trade.ResultRetcode() != TRADE_RETCODE_DONE && g_trade.ResultRetcode() != TRADE_RETCODE_PLACED))
   {
      PrintFormat("[%s] close (%s) failed: retcode %u %s", sym, why, g_trade.ResultRetcode(), g_trade.ResultRetcodeDescription());
      return false;
   }
   VLog(StringFormat("[%s] closed: %s", sym, why));
   return true;
}

//+------------------------------------------------------------------+
//| news                                                             |
//+------------------------------------------------------------------+
void LoadNewsFile()
{
   ArrayResize(g_newsT, 0);
   ArrayResize(g_newsC, 0);
   int fh = FileOpen(InpNewsFile, FILE_READ | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(fh == INVALID_HANDLE)
   {
      PrintFormat("News file '%s' not found in Common\\Files (error %d). News filter is OFF.", InpNewsFile, GetLastError());
      g_newsMode = NEWS_OFF;
      return;
   }
   int n = 0;
   while(!FileIsEnding(fh))
   {
      string line = FileReadString(fh);
      StringTrimLeft(line); StringTrimRight(line);
      if(line == "") continue;
      string parts[];
      if(StringSplit(line, ',', parts) < 2) continue;
      StringTrimLeft(parts[0]); StringTrimRight(parts[0]);
      StringTrimLeft(parts[1]); StringTrimRight(parts[1]);
      datetime t = StringToTime(parts[0]);
      if(t <= 0) continue;                                    // header or bad line
      string c = parts[1];
      StringToUpper(c);
      ArrayResize(g_newsT, n + 1);
      ArrayResize(g_newsC, n + 1);
      g_newsT[n] = t; g_newsC[n] = c; n++;
   }
   FileClose(fh);
   PrintFormat("News file loaded: %d events.", n);
   if(n == 0) g_newsMode = NEWS_OFF;
}

bool CcyMatters(const SPair &p, const string c)
{
   if(c == p.ccy1 || c == p.ccy2) return true;
   for(int i = 0; i < ArraySize(g_extraCcy); i++)
      if(c == g_extraCcy[i]) return true;
   return false;
}

bool NewsBlocks(SPair &p, const datetime dayStart)
{
   if(g_newsMode == NEWS_OFF) return false;
   long dk = DayKey(dayStart);
   if(p.newsDay == dk) return p.newsBlock;
   p.newsDay = dk; p.newsBlock = false;
   datetime from = dayStart + g_start * 60 - InpNewsBufferMin * 60;
   datetime to   = dayStart + g_close * 60;

   if(g_newsMode == NEWS_FILE)
   {
      for(int i = 0; i < ArraySize(g_newsT); i++)
         if(g_newsT[i] >= from && g_newsT[i] <= to && CcyMatters(p, g_newsC[i]))
         { p.newsBlock = true; break; }
   }
   else // NEWS_CALENDAR (live only)
   {
      string list[];
      int nl = 2 + ArraySize(g_extraCcy);
      ArrayResize(list, nl);
      list[0] = p.ccy1; list[1] = p.ccy2;
      for(int i = 0; i < ArraySize(g_extraCcy); i++) list[2 + i] = g_extraCcy[i];
      for(int k = 0; k < nl && !p.newsBlock; k++)
      {
         MqlCalendarValue vals[];
         if(!CalendarValueHistory(vals, from, to, NULL, list[k])) continue;
         for(int j = 0; j < ArraySize(vals); j++)
         {
            MqlCalendarEvent ev;
            if(CalendarEventById(vals[j].event_id, ev) && ev.importance == CALENDAR_IMPORTANCE_HIGH)
            { p.newsBlock = true; break; }
         }
      }
   }
   if(p.newsBlock) VLog(StringFormat("[%s] high-impact news in today's window: skipping session", p.sym));
   return p.newsBlock;
}

//+------------------------------------------------------------------+
//| New York range filter (computed once per pair per day)          |
//+------------------------------------------------------------------+
bool NYBlocks(SPair &p, const datetime dayStart)
{
   if(!InpUseNYFilter) return false;
   long dk = DayKey(dayStart);
   if(p.nyDay == dk) return p.nyBlock;
   p.nyDay = dk; p.nyBlock = false;

   MqlRates r[];
   datetime from = (datetime)((long)dayStart - (long)(InpNYLookback * 2 + 14) * 86400);
   int n = CopyRates(p.sym, PERIOD_H1, from, dayStart - 1, r);
   if(n <= 0) return false;

   double hi[], lo[];
   long   dkey[];
   int    m = 0;
   for(int i = 0; i < n; i++)
   {
      int tod = TOD(r[i].time);
      if(tod < g_nyStart || tod >= g_nyEnd) continue;
      long k = DayKey(r[i].time);
      if(m == 0 || dkey[m - 1] != k)
      {
         ArrayResize(hi, m + 1); ArrayResize(lo, m + 1); ArrayResize(dkey, m + 1);
         dkey[m] = k; hi[m] = r[i].high; lo[m] = r[i].low; m++;
      }
      else
      {
         if(r[i].high > hi[m - 1]) hi[m - 1] = r[i].high;
         if(r[i].low  < lo[m - 1]) lo[m - 1] = r[i].low;
      }
   }
   if(m < InpNYLookback + 1) return false;                  // not enough history yet
   double last = hi[m - 1] - lo[m - 1];
   double sum  = 0.0;
   for(int i = m - 1 - InpNYLookback; i < m - 1; i++) sum += hi[i] - lo[i];
   double avg = sum / InpNYLookback;
   p.nyBlock = (avg > 0.0 && last > InpNYMult * avg);
   if(p.nyBlock) VLog(StringFormat("[%s] previous NY range %.1f pips > %.1f x avg %.1f: skipping session",
                                   p.sym, last / p.pip, InpNYMult, avg / p.pip));
   return p.nyBlock;
}

//+------------------------------------------------------------------+
//| lot size                                                         |
//+------------------------------------------------------------------+
double CalcLots(const SPair &p, const bool isBuy, const double entry, const double sl, double &riskMoney)
{
   riskMoney = 0.0;
   double bal    = AccountInfoDouble(ACCOUNT_BALANCE);
   double target = bal * InpRiskPct / 100.0;
   double perLot = LossMoney(p.sym, isBuy, 1.0, entry, sl);
   if(perLot <= 0.0 || target <= 0.0) return 0.0;

   double mn = SymbolInfoDouble(p.sym, SYMBOL_VOLUME_MIN);
   double mx = SymbolInfoDouble(p.sym, SYMBOL_VOLUME_MAX);
   double st = SymbolInfoDouble(p.sym, SYMBOL_VOLUME_STEP);
   if(st <= 0.0) st = 0.01;

   double lots = MathFloor(target / perLot / st + 1e-9) * st;
   if(lots < mn)
   {
      double minRiskPct = mn * perLot / bal * 100.0;
      if(InpMaxRiskTradePct > 0.0 && minRiskPct > InpMaxRiskTradePct)
      {
         VLog(StringFormat("[%s] min lot would risk %.2f%% > cap %.2f%%: skipped", p.sym, minRiskPct, InpMaxRiskTradePct));
         return 0.0;
      }
      lots = mn;
   }
   if(lots > mx) lots = mx;
   int volDigits = (int)MathMax(0, MathCeil(-MathLog10(st) - 1e-9));
   lots = NormalizeDouble(lots, volDigits);
   riskMoney = lots * perLot;
   return lots;
}

//+------------------------------------------------------------------+
//| manage an open position on a new bar: move target to new SMA    |
//+------------------------------------------------------------------+
void ManagePosition(SPair &p, const ulong ticket, const double mid)
{
   if(!PositionSelectByTicket(ticket)) return;
   bool   isBuy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
   double sl    = PositionGetDouble(POSITION_SL);
   double tp    = PositionGetDouble(POSITION_TP);
   double bid   = SymbolInfoDouble(p.sym, SYMBOL_BID);
   double ask   = SymbolInfoDouble(p.sym, SYMBOL_ASK);
   double newTP = NormPrice(p, mid);
   double minD  = (double)SymbolInfoInteger(p.sym, SYMBOL_TRADE_STOPS_LEVEL) * p.point;

   if(isBuy)
   {
      if(bid >= newTP) { ClosePos(ticket, p.sym, "price at/above the average"); return; }
      if(newTP - bid < minD) return;                           // too close to move; keep old target
   }
   else
   {
      if(ask <= newTP) { ClosePos(ticket, p.sym, "price at/below the average"); return; }
      if(ask - newTP < minD) return;
   }
   if(MathAbs(newTP - tp) < p.point * 0.5) return;           // unchanged
   if(!g_trade.PositionModify(ticket, sl, newTP))
      PrintFormat("[%s] target move failed: retcode %u %s", p.sym, g_trade.ResultRetcode(), g_trade.ResultRetcodeDescription());
}

//+------------------------------------------------------------------+
//| work for one pair on a new M15 bar                               |
//+------------------------------------------------------------------+
void OnNewBar(SPair &p, const datetime barOpen)
{
   int    tod      = TOD(barOpen);             // = close time of the signal bar
   ulong  ticket   = FindPosition(p.sym);
   bool   inWindow = (tod >= g_start && tod <= g_end);

   // nothing to do outside the session unless a trade is open
   if(ticket == 0 && !inWindow) { p.status = "outside session"; return; }

   // the signal bar must be the bar right before this one (no gaps)
   if(iTime(p.sym, PERIOD_M15, 1) != barOpen - 900) { p.status = "data gap"; return; }

   double mid, up, dn;
   if(!Buf1(p.hBB, 0, mid) || !Buf1(p.hBB, 1, up) || !Buf1(p.hBB, 2, dn)) { p.status = "bands not ready"; return; }

   if(ticket != 0)
   {
      ManagePosition(p, ticket, mid);
      p.status = "in trade";
      return;
   }

   // ---------------- entry checks ----------------
   datetime dayStart = (datetime)((long)barOpen - (long)barOpen % 86400);
   long     dk       = DayKey(barOpen);
   if(p.tradeDay != dk) { p.tradeDay = dk; p.tradesToday = 0; }
   if(p.tradesToday >= InpMaxTradesSession) { p.status = "session done"; return; }
   if(!IsWeekday(barOpen) || IsHoliday(barOpen)) { p.status = "holiday"; return; }
   if(NewsBlocks(p, dayStart)) { p.status = "news day"; return; }
   if(NYBlocks(p, dayStart))   { p.status = "wide NY session"; return; }

   double c1 = iClose(p.sym, PERIOD_M15, 1);
   if(c1 <= 0.0) return;
   bool sellSig = (c1 > up);
   bool buySig  = (c1 < dn);
   if(!sellSig && !buySig) { p.status = "waiting"; return; }

   double adx, atr;
   if(!Buf1(p.hADX, 0, adx) || !Buf1(p.hATR, 0, atr) || atr <= 0.0) { p.status = "ADX/ATR not ready"; return; }
   if(adx >= InpADXMax) { p.status = StringFormat("ADX %.1f too high", adx); VLog(StringFormat("[%s] signal skipped: ADX %.1f", p.sym, adx)); return; }

   double bid = SymbolInfoDouble(p.sym, SYMBOL_BID);
   double ask = SymbolInfoDouble(p.sym, SYMBOL_ASK);
   if(bid <= 0.0 || ask <= 0.0) return;
   double spread = ask - bid;
   if(spread > p.maxSpreadPips * p.pip + p.point * 0.01)
   {
      p.status = StringFormat("spread %.1f too wide", spread / p.pip);
      VLog(StringFormat("[%s] signal skipped: spread %.2f pips > %.2f", p.sym, spread / p.pip, p.maxSpreadPips));
      return;
   }

   bool   isBuy = buySig;
   double entry = isBuy ? ask : bid;
   double sl    = NormPrice(p, isBuy ? entry - InpStopATR * atr : entry + InpStopATR * atr);
   double tp    = NormPrice(p, mid);
   double minD  = (double)SymbolInfoInteger(p.sym, SYMBOL_TRADE_STOPS_LEVEL) * p.point;
   double reward = isBuy ? tp - entry : entry - tp;
   double needR  = MathMax(InpMinRewardSpread * spread, minD);
   if(reward <= 0.0 || reward < needR)
   {
      p.status = "target too close";
      VLog(StringFormat("[%s] signal skipped: target only %.1f pips away", p.sym, reward / p.pip));
      return;
   }
   if(MathAbs(entry - sl) < minD) { p.status = "stop too close"; return; }

   if(CountOpen() >= InpMaxOpenTrades) { p.status = "max open trades"; return; }

   double riskMoney = 0.0;
   double lots = CalcLots(p, isBuy, entry, sl, riskMoney);
   if(lots <= 0.0) { p.status = "lot size failed / risk cap"; return; }

   if(InpMaxOpenRiskPct > 0.0)
   {
      double cap = AccountInfoDouble(ACCOUNT_BALANCE) * InpMaxOpenRiskPct / 100.0;
      if(OpenRiskMoney() + riskMoney > cap + 1e-6)
      {
         p.status = "open-risk cap";
         VLog(StringFormat("[%s] signal skipped: open-risk cap", p.sym));
         return;
      }
   }

   string cmt = StringFormat("AMR r=%.2f", riskMoney);     // risk money kept for R calculation
   g_trade.SetTypeFillingBySymbol(p.sym);
   bool ok = isBuy ? g_trade.Buy(lots, p.sym, 0.0, sl, tp, cmt)
                   : g_trade.Sell(lots, p.sym, 0.0, sl, tp, cmt);
   uint rc = g_trade.ResultRetcode();
   if(ok && (rc == TRADE_RETCODE_DONE || rc == TRADE_RETCODE_PLACED))
   {
      p.tradesToday++;
      p.status = isBuy ? "bought" : "sold";
      VLog(StringFormat("[%s] %s %.2f lots @%.5f SL %.5f TP %.5f ADX %.1f spread %.1f risk %.2f",
                        p.sym, isBuy ? "BUY" : "SELL", lots, entry, sl, tp, adx, spread / p.pip, riskMoney));
   }
   else
      PrintFormat("[%s] order failed: retcode %u %s", p.sym, rc, g_trade.ResultRetcodeDescription());
}

//+------------------------------------------------------------------+
//| main loop (OnTick + OnTimer)                                    |
//+------------------------------------------------------------------+
void CloseOutsideSession(const int tod)
{
   if(tod >= g_start && tod < g_close) return;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      if(PositionGetInteger(POSITION_MAGIC) != (long)InpMagic) continue;
      ClosePos(tk, PositionGetString(POSITION_SYMBOL), "session close time");
   }
}

void Process()
{
   datetime now = TimeCurrent();
   if(now <= 0) return;
   if(PositionsTotal() > 0) CloseOutsideSession(TOD(now));

   datetime cur = (datetime)((long)now - (long)now % 900);  // current M15 boundary
   if(cur != g_boundary)
   {
      g_boundary = cur;
      g_allDone  = false;
      for(int i = 0; i < NPAIRS; i++) g_p[i].done = !g_p[i].on;
   }
   if(g_allDone) return;

   bool all = true;
   for(int i = 0; i < NPAIRS; i++)
   {
      if(g_p[i].done) continue;
      datetime t0 = iTime(g_p[i].sym, PERIOD_M15, 0);
      if(t0 == cur)
      {
         OnNewBar(g_p[i], cur);
         g_p[i].done = true;
      }
      else all = false;                                      // that pair has no tick in the new bar yet
   }
   g_allDone = all;
}

void DrawPanel()
{
   string s = "Asian MR 4 pairs  v1.00\n";
   s += StringFormat("Entries %s-%s   flat %s (server)\n", InpEntryStart, InpEntryEnd, InpCloseTime);
   s += StringFormat("Risk %.2f%%   open trades %d", InpRiskPct, CountOpen());
   if(InpMaxOpenRiskPct > 0.0)
      s += StringFormat("   open risk %.2f%% / %.2f%%", OpenRiskMoney() / AccountInfoDouble(ACCOUNT_BALANCE) * 100.0, InpMaxOpenRiskPct);
   s += "\n";
   for(int i = 0; i < NPAIRS; i++)
   {
      if(!g_p[i].on) { s += StringFormat("%-8s off\n", g_p[i].name); continue; }
      double sp = (SymbolInfoDouble(g_p[i].sym, SYMBOL_ASK) - SymbolInfoDouble(g_p[i].sym, SYMBOL_BID)) / g_p[i].pip;
      s += StringFormat("%-8s spread %.1f/%.1f   %s\n", g_p[i].name, sp, g_p[i].maxSpreadPips, g_p[i].status);
   }
   Comment(s);
}

//+------------------------------------------------------------------+
//| per-pair results at the end of a single test                     |
//+------------------------------------------------------------------+
void Report()
{
   if(!HistorySelect(0, TimeCurrent() + 86400)) return;
   int nd = HistoryDealsTotal();
   // aggregate deals by position id
   long   pid[];  double net[]; double risk[]; int pidx[];
   string psym[]; int pside[]; datetime pin[]; datetime pout[]; int preason[];
   int m = 0;
   for(int i = 0; i < nd; i++)
   {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0) continue;
      if(HistoryDealGetInteger(d, DEAL_MAGIC) != (long)InpMagic) continue;
      long type = HistoryDealGetInteger(d, DEAL_TYPE);
      if(type != DEAL_TYPE_BUY && type != DEAL_TYPE_SELL) continue;
      long id = HistoryDealGetInteger(d, DEAL_POSITION_ID);
      int k = -1;
      for(int j = m - 1; j >= 0 && j >= m - 50; j--) if(pid[j] == id) { k = j; break; }
      if(k < 0)
      {
         k = m; m++;
         ArrayResize(pid, m); ArrayResize(net, m); ArrayResize(risk, m); ArrayResize(pidx, m);
         ArrayResize(psym, m); ArrayResize(pside, m); ArrayResize(pin, m); ArrayResize(pout, m); ArrayResize(preason, m);
         pid[k] = id; net[k] = 0.0; risk[k] = 0.0; psym[k] = HistoryDealGetString(d, DEAL_SYMBOL);
         pside[k] = (type == DEAL_TYPE_BUY) ? 1 : -1; pin[k] = (datetime)HistoryDealGetInteger(d, DEAL_TIME);
         pout[k] = 0; preason[k] = -1;
         pidx[k] = -1;
         for(int q = 0; q < NPAIRS; q++) if(g_p[q].sym == psym[k]) pidx[k] = q;
      }
      net[k] += HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_SWAP) + HistoryDealGetDouble(d, DEAL_COMMISSION);
      long entry = HistoryDealGetInteger(d, DEAL_ENTRY);
      if(entry == DEAL_ENTRY_IN)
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

   int fh = INVALID_HANDLE;
   if(InpWriteTradeCSV)
   {
      fh = FileOpen("AsianMR_trades.csv", FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
      if(fh != INVALID_HANDLE)
         FileWriteString(fh, "symbol,side,open,close,net,risk,R,exit\r\n");
   }

   Print("================ Asian MR results by pair ================");
   for(int q = 0; q < NPAIRS; q++)
   {
      if(!g_p[q].on) continue;
      int n = 0, w = 0; double gw = 0, gl = 0, sR = 0; int nR = 0, nTP = 0, nSL = 0, nTime = 0;
      for(int k = 0; k < m; k++)
      {
         if(pidx[k] != q || pout[k] == 0) continue;
         n++;
         if(net[k] > 0) { w++; gw += net[k]; } else gl -= net[k];
         if(risk[k] > 0) { sR += net[k] / risk[k]; nR++; }
         if(preason[k] == DEAL_REASON_TP) nTP++;
         else if(preason[k] == DEAL_REASON_SL) nSL++;
         else nTime++;
      }
      PrintFormat("%-8s trades %5d  win %5.1f%%  PF %5.2f  net %10.2f  avg R %+.3f  | exits: target %d, stop %d, other %d",
                  g_p[q].sym, n, n > 0 ? 100.0 * w / n : 0.0, gl > 0 ? gw / gl : 0.0, gw - gl,
                  nR > 0 ? sR / nR : 0.0, nTP, nSL, nTime);
   }
   Print("==========================================================");

   if(fh != INVALID_HANDLE)
   {
      for(int k = 0; k < m; k++)
      {
         if(pout[k] == 0) continue;
         string ex = (preason[k] == DEAL_REASON_TP) ? "target" : (preason[k] == DEAL_REASON_SL) ? "stop" : "other";
         double R = risk[k] > 0 ? net[k] / risk[k] : 0.0;
         FileWriteString(fh, StringFormat("%s,%s,%s,%s,%.2f,%.2f,%.4f,%s\r\n", psym[k], pside[k] > 0 ? "buy" : "sell",
                         TimeToString(pin[k], TIME_DATE | TIME_SECONDS), TimeToString(pout[k], TIME_DATE | TIME_SECONDS),
                         net[k], risk[k], R, ex));
      }
      FileClose(fh);
      Print("Every trade written to Common\\Files\\AsianMR_trades.csv");
   }
}

//+------------------------------------------------------------------+
//| init / deinit / events                                           |
//+------------------------------------------------------------------+
bool InitPair(SPair &p, const string name, const bool on, const double spr)
{
   p.name = name; p.sym = name + InpSuffix; p.on = on; p.maxSpreadPips = spr;
   p.hBB = p.hADX = p.hATR = INVALID_HANDLE;
   p.done = true; p.tradeDay = -1; p.tradesToday = 0;
   p.nyDay = -1; p.nyBlock = false; p.newsDay = -1; p.newsBlock = false;
   p.status = on ? "starting" : "off";
   if(!on) return true;

   if(!SymbolSelect(p.sym, true))
   {
      PrintFormat("Symbol %s not found. Check the suffix input, or switch this pair off.", p.sym);
      return false;
   }
   p.digits = (int)SymbolInfoInteger(p.sym, SYMBOL_DIGITS);
   p.point  = SymbolInfoDouble(p.sym, SYMBOL_POINT);
   p.pip    = (p.digits == 3 || p.digits == 5) ? p.point * 10.0 : p.point;
   p.ccy1   = SymbolInfoString(p.sym, SYMBOL_CURRENCY_BASE);
   p.ccy2   = SymbolInfoString(p.sym, SYMBOL_CURRENCY_PROFIT);
   StringToUpper(p.ccy1); StringToUpper(p.ccy2);
   if(spr <= 0.0) { PrintFormat("%s: max spread must be above 0.", p.sym); return false; }

   p.hBB  = iBands(p.sym, PERIOD_M15, InpMAPeriod, 0, InpBandDev, PRICE_CLOSE);
   p.hADX = iADX(p.sym, PERIOD_M15, InpADXPeriod);
   p.hATR = iATR(p.sym, PERIOD_M15, InpATRPeriod);
   if(p.hBB == INVALID_HANDLE || p.hADX == INVALID_HANDLE || p.hATR == INVALID_HANDLE)
   {
      PrintFormat("%s: indicator creation failed (error %d).", p.sym, GetLastError());
      return false;
   }
   return true;
}

int OnInit()
{
   ChartSetInteger(0, CHART_SHOW_GRID, false);

   g_isTester = (bool)MQLInfoInteger(MQL_TESTER);
   g_isOptim  = (bool)MQLInfoInteger(MQL_OPTIMIZATION);
   g_panel    = InpShowPanel && (!g_isTester || (bool)MQLInfoInteger(MQL_VISUAL_MODE));

   g_start   = ParseHHMM(InpEntryStart);
   g_end     = ParseHHMM(InpEntryEnd);
   g_close   = ParseHHMM(InpCloseTime);
   g_nyStart = ParseHHMM(InpNYStart);
   g_nyEnd   = ParseHHMM(InpNYEnd);
   if(g_start < 0 || g_end < 0 || g_close < 0 || g_nyStart < 0 || g_nyEnd < 0)
   { Print("A time input is not valid. Use HH:MM, e.g. 01:30."); return INIT_PARAMETERS_INCORRECT; }
   if(!(g_start < g_end && g_end < g_close))
   { Print("Times must be in order: entry start < entry end < close time (all on the same server day)."); return INIT_PARAMETERS_INCORRECT; }
   if(g_nyEnd <= g_nyStart) { Print("NY end must be after NY start."); return INIT_PARAMETERS_INCORRECT; }
   if(InpNYEnd == "23:59") g_nyEnd = 24 * 60;                 // include the last hour bar
   if(InpMAPeriod < 2 || InpBandDev <= 0 || InpADXPeriod < 2 || InpATRPeriod < 1 || InpStopATR <= 0 ||
      InpRiskPct <= 0 || InpMaxTradesSession < 1 || InpMaxOpenTrades < 1 || InpNYLookback < 2)
   { Print("A signal or risk input is out of range."); return INIT_PARAMETERS_INCORRECT; }

   bool ok = true;
   if(!InitPair(g_p[0], "EURUSD", InpUseEURUSD, InpSpreadEURUSD)) ok = false;
   if(!InitPair(g_p[1], "GBPUSD", InpUseGBPUSD, InpSpreadGBPUSD)) ok = false;
   if(!InitPair(g_p[2], "AUDUSD", InpUseAUDUSD, InpSpreadAUDUSD)) ok = false;
   if(!InitPair(g_p[3], "EURGBP", InpUseEURGBP, InpSpreadEURGBP)) ok = false;
   if(!ok) return INIT_FAILED;

   int nOn = 0;
   for(int i = 0; i < NPAIRS; i++) if(g_p[i].on) nOn++;
   if(nOn == 0) { Print("All pairs are switched off."); return INIT_PARAMETERS_INCORRECT; }

   // news
   g_newsMode = InpNewsMode;
   ArrayResize(g_extraCcy, 0);
   if(StringLen(InpNewsExtraCcy) > 0)
   {
      string tmp[];
      int k = StringSplit(InpNewsExtraCcy, ',', tmp);
      int n = 0;
      for(int i = 0; i < k; i++)
      {
         string c = tmp[i]; StringTrimLeft(c); StringTrimRight(c); StringToUpper(c);
         if(c == "") continue;
         ArrayResize(g_extraCcy, n + 1); g_extraCcy[n++] = c;
      }
   }
   if(g_newsMode == NEWS_CALENDAR && g_isTester)
   {
      Print("The MT5 calendar does not work in the strategy tester. News filter is OFF for this test (use the CSV option).");
      g_newsMode = NEWS_OFF;
   }
   if(g_newsMode == NEWS_FILE) LoadNewsFile();

   g_trade.SetExpertMagicNumber(InpMagic);
   g_trade.SetDeviationInPoints((ulong)InpSlippagePts);
   g_trade.SetAsyncMode(false);
   g_trade.LogLevel(InpVerbose ? LOG_LEVEL_ALL : LOG_LEVEL_ERRORS);

   EventSetTimer(g_isTester ? 15 : 5);

   if(!g_isOptim)
   {
      string list = "";
      for(int i = 0; i < NPAIRS; i++) if(g_p[i].on) list += g_p[i].sym + " ";
      PrintFormat("Asian MR started. Pairs: %s| entries %s-%s, close %s (server) | bands %d / %.2f, ADX < %.1f, stop %.2f x ATR | risk %.2f%%",
                  list, InpEntryStart, InpEntryEnd, InpCloseTime, InpMAPeriod, InpBandDev, InpADXMax, InpStopATR, InpRiskPct);
   }
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   if(g_isTester && !g_isOptim) Report();
   for(int i = 0; i < NPAIRS; i++)
   {
      if(g_p[i].hBB  != INVALID_HANDLE) IndicatorRelease(g_p[i].hBB);
      if(g_p[i].hADX != INVALID_HANDLE) IndicatorRelease(g_p[i].hADX);
      if(g_p[i].hATR != INVALID_HANDLE) IndicatorRelease(g_p[i].hATR);
   }
   Comment("");
}

void OnTick()  { Process(); }
void OnTimer() { Process(); if(g_panel) DrawPanel(); }

// Custom optimisation score: net profit / maximum equity drawdown (money)
double OnTester()
{
   double trades = TesterStatistics(STAT_TRADES);
   if(trades < InpMinTradesScore) return 0.0;
   double profit = TesterStatistics(STAT_PROFIT);
   double dd     = TesterStatistics(STAT_EQUITY_DD);
   if(dd <= 0.0) dd = 1.0;
   return profit / dd;
}
//+------------------------------------------------------------------+
