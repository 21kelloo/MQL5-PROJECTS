//+------------------------------------------------------------------+
//| IBS_MultiMarket.mq5                                               |
//| v1.00 -- Internal Bar Strength mean reversion, up to 7 markets    |
//|                                                                    |
//| IBS = (Close - Low) / (High - Low) of the session so far.          |
//| 0 = closed at the low, 1 = closed at the high.                     |
//|                                                                    |
//| RULES (checked once a day per market, a few minutes before its    |
//| session close = the "decision time")                              |
//|   Long entry : IBS <= 0.20  (optional: price above the 200-day SMA)|
//|   Long exit  : IBS >= 0.80, or price above the previous session's |
//|                high, or held 5 sessions -- whichever comes first   |
//|   Short side : mirror image (IBS >= 0.80 in, IBS <= 0.20 out,     |
//|                price below previous low). Default: FX both sides, |
//|                indices long only.                                 |
//|   Stop       : 2 x ATR(14, daily), only as a disaster stop        |
//|                                                                    |
//| SESSIONS (server time in normal weeks; the EA shifts US / EU      |
//| index times automatically in the weeks when US and EU daylight-   |
//| saving dates differ)                                              |
//|   FX        : 00:00 -> decide 23:40                               |
//|   US index  : 16:30 -> decide 22:55  (cash session 9:30-16:00 NY) |
//|   EU index  : 10:00 -> decide 18:25  (Xetra 9:00-17:30 Frankfurt) |
//|                                                                    |
//| RISK MODES: % of balance, fixed cash, or fixed lot.               |
//| SPEED: runs once per market per day; between decisions the EA     |
//| only looks at the clock once a minute.                            |
//+------------------------------------------------------------------+
#property copyright "Elyse"
#property version   "1.00"
#property description "Internal Bar Strength (IBS) mean reversion on FX pairs and stock indices"

#include <Trade\Trade.mqh>

enum EAsset    { ASSET_FX = 0,      // FX pair
                 ASSET_US_INDEX = 1, // US index (US500, USTEC, US30)
                 ASSET_EU_INDEX = 2  // European index (GER40)
               };
enum ESideMode { SIDE_BOTH = 0,     // Longs and shorts
                 SIDE_LONG = 1,     // Longs only
                 SIDE_SHORT = 2     // Shorts only
               };
enum ERiskMode { RISK_PERCENT = 0,  // % of balance per trade
                 RISK_CASH = 1,     // Fixed cash per trade
                 RISK_LOT = 2       // Fixed lot per trade
               };
enum EServerDST{ SDST_US = 0,       // Server follows US daylight saving (GMT+2/+3, NY close = 00:00)
                 SDST_EU = 1,       // Server follows EU daylight saving
                 SDST_NONE = 2      // Server has no daylight saving
               };

//--------------------------------------------------------------------
input group "MARKETS (turn each on or off; names and types can be changed)"
input string InpSuffix = "";                  // Symbol suffix, e.g. ".r" (blank = none)
input bool   InpUse1  = true;            // Market 1 on
input string InpSym1  = "EURUSD";   // Market 1 symbol
input EAsset InpType1 = ASSET_FX;       // Market 1 type
input bool   InpUse2  = true;            // Market 2 on
input string InpSym2  = "GBPUSD";   // Market 2 symbol
input EAsset InpType2 = ASSET_FX;       // Market 2 type
input bool   InpUse3  = true;            // Market 3 on
input string InpSym3  = "AUDUSD";   // Market 3 symbol
input EAsset InpType3 = ASSET_FX;       // Market 3 type
input bool   InpUse4  = true;            // Market 4 on
input string InpSym4  = "USDJPY";   // Market 4 symbol
input EAsset InpType4 = ASSET_FX;       // Market 4 type
input bool   InpUse5  = true;            // Market 5 on
input string InpSym5  = "US500";    // Market 5 symbol
input EAsset InpType5 = ASSET_US_INDEX; // Market 5 type
input bool   InpUse6  = true;            // Market 6 on
input string InpSym6  = "USTEC";    // Market 6 symbol
input EAsset InpType6 = ASSET_US_INDEX; // Market 6 type
input bool   InpUse7  = true;            // Market 7 on
input string InpSym7  = "GER40";    // Market 7 symbol
input EAsset InpType7 = ASSET_EU_INDEX; // Market 7 type

input group "SERVER CLOCK"
input EServerDST InpServerDST   = SDST_US;    // Broker server daylight-saving rule
input int        InpServerGMT   = 2;          // Server GMT offset in winter

input group "SESSIONS (server time, normal weeks)"
input string InpFXStart     = "00:00";        // FX: session start
input string InpFXDecide    = "23:40";        // FX: decision time
input string InpUSStart     = "16:30";        // US index: session start
input string InpUSDecide    = "22:55";        // US index: decision time
input string InpEUStart     = "10:00";        // EU index: session start
input string InpEUDecide    = "18:25";        // EU index: decision time
input int    InpActWindow   = 15;             // Minutes after the decision time to keep trying

input group "SIGNAL"
input double    InpEntryIBS     = 0.20;       // Long entry: IBS at or below
input double    InpExitIBS      = 0.80;       // Long exit: IBS at or above
input bool      InpExitPrevHigh = true;       // Also exit above previous session high (below low for shorts)
input int       InpMaxHold      = 5;          // Max sessions in a trade
input bool      InpUseMAFilter  = false;      // Trend filter: longs above SMA, shorts below
input int       InpMAPeriod     = 200;        // Trend filter SMA (days)
input ESideMode InpFXSides      = SIDE_BOTH;  // FX directions
input ESideMode InpIndexSides   = SIDE_LONG;  // Index directions
input int       InpATRPeriod    = 14;         // ATR period (days)
input double    InpStopATR      = 2.0;        // Disaster stop (x daily ATR)
input double    InpMaxSpreadATR = 0.05;       // Max spread to enter (fraction of daily ATR, 0 = off)

input group "RISK"
input ERiskMode InpRiskMode     = RISK_PERCENT; // Risk mode
input double InpRiskPct         = 0.5;        // % mode: risk per trade
input double InpRiskCash        = 50.0;       // Cash mode: risk per trade
input double InpFixedLot        = 0.01;       // Lot mode: lots per trade
input double InpMaxRiskTradePct = 1.0;        // Skip a trade risking more than this % (0 = off)
input double InpMaxOpenRiskPct  = 0.0;        // Max total open risk % (0 = off)
input int    InpMaxOpenTrades   = 7;          // Max open trades
input ulong  InpMagic           = 26101703;   // Magic number
input int    InpSlippagePts     = 20;         // Max slippage (points)

input group "OPTIMISATION AND OUTPUT"
input int    InpMinTradesScore  = 100;        // Custom score is 0 below this many trades
input bool   InpWriteTradeCSV   = true;       // Single tests: write trades to Common\Files\IBS_trades.csv
input bool   InpShowPanel       = true;       // Status panel (live / visual test)
input bool   InpVerbose         = false;      // Print every decision

//--------------------------------------------------------------------
#define NM 7

struct SMkt
{
   string name, sym;
   bool   on;
   EAsset type;
   double point;
   int    digits;
   int    hATR, hMA;
   long   mgmtDay, entryDay;
   long   cacheDay;     // day the session times below belong to
   int    cStart, cDecide;
   double lastIBS;
   string status;
};

SMkt   g_m[NM];
CTrade g_trade;
bool   g_isTester = false, g_isOptim = false, g_panel = false;
datetime g_nextCheck = 0;
int    g_fxS, g_fxD, g_usS, g_usD, g_euS, g_euD;

//+------------------------------------------------------------------+
//| time helpers                                                     |
//+------------------------------------------------------------------+
int  TOD(const datetime t)    { return (int)(((long)t % 86400) / 60); }
long DayKey(const datetime t) { return (long)t / 86400; }
datetime DayStart(const datetime t) { return (datetime)((long)t - (long)t % 86400); }
void VLog(const string m)     { if(InpVerbose) Print(m); }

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
   MqlDateTime s; ZeroMemory(s);
   s.year = y; s.mon = mo; s.day = d;
   return StructToTime(s);
}
int DOW(const datetime t) { MqlDateTime s; TimeToStruct(t, s); return s.day_of_week; }

datetime NthSunday(const int y, const int mo, const int n)
{
   datetime first = MakeDate(y, mo, 1);
   int d = 1 + (7 - DOW(first)) % 7;
   return MakeDate(y, mo, d + 7 * (n - 1));
}
datetime LastSunday(const int y, const int mo)
{
   datetime nextFirst = (mo == 12) ? MakeDate(y + 1, 1, 1) : MakeDate(y, mo + 1, 1);
   datetime last = nextFirst - 86400;
   return last - DOW(last) * 86400;
}
bool USDST(const datetime utc)
{
   MqlDateTime s; TimeToStruct(utc, s);
   datetime a = NthSunday(s.year, 3, 2) + 7 * 3600;     // 2nd Sunday March 07:00 UTC
   datetime b = NthSunday(s.year, 11, 1) + 6 * 3600;    // 1st Sunday November 06:00 UTC
   return utc >= a && utc < b;
}
bool EUDST(const datetime utc)
{
   MqlDateTime s; TimeToStruct(utc, s);
   datetime a = LastSunday(s.year, 3) + 3600;           // last Sunday March 01:00 UTC
   datetime b = LastSunday(s.year, 10) + 3600;          // last Sunday October 01:00 UTC
   return utc >= a && utc < b;
}
int ServerDSTOn(const datetime utc)
{
   if(InpServerDST == SDST_US) return USDST(utc) ? 1 : 0;
   if(InpServerDST == SDST_EU) return EUDST(utc) ? 1 : 0;
   return 0;
}
// minutes to add to a session's normal server time on this day
int SessionShift(const EAsset type, const datetime serverDay)
{
   if(type == ASSET_FX) return 0;
   datetime utc = serverDay + 12 * 3600 - InpServerGMT * 3600;   // midday, far from any switch hour
   int srv  = ServerDSTOn(utc);
   int home = (type == ASSET_US_INDEX) ? (USDST(utc) ? 1 : 0) : (EUDST(utc) ? 1 : 0);
   return (srv - home) * 60;
}
void SessionTimes(const SMkt &m, const datetime serverDay, int &start, int &decide)
{
   int sh = SessionShift(m.type, serverDay);
   if(m.type == ASSET_FX)            { start = g_fxS; decide = g_fxD; }
   else if(m.type == ASSET_US_INDEX) { start = g_usS + sh; decide = g_usD + sh; }
   else                              { start = g_euS + sh; decide = g_euD + sh; }
}

//+------------------------------------------------------------------+
//| trading helpers                                                  |
//+------------------------------------------------------------------+
double NormPrice(const SMkt &m, const double price)
{
   double ts = SymbolInfoDouble(m.sym, SYMBOL_TRADE_TICK_SIZE);
   if(ts <= 0.0) ts = m.point;
   return NormalizeDouble(MathRound(price / ts) * ts, m.digits);
}
bool Buf1(const int h, double &v)
{
   double a[];
   if(CopyBuffer(h, 0, 1, 1, a) != 1) return false;
   v = a[0];
   return (v != EMPTY_VALUE && MathIsValidNumber(v));
}
double LossMoney(const string sym, const bool isBuy, const double lots, const double entry, const double sl)
{
   if(sl <= 0.0) return 0.0;
   if(isBuy && sl >= entry) return 0.0;
   if(!isBuy && sl <= entry) return 0.0;
   double pr = 0.0;
   if(OrderCalcProfit(isBuy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, sym, lots, entry, sl, pr)) return MathAbs(pr);
   double tv = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_VALUE), ts = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
   if(tv <= 0.0 || ts <= 0.0) return 0.0;
   return MathAbs(entry - sl) / ts * tv * lots;
}
ulong FindPosition(const string sym)
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      if(PositionGetInteger(POSITION_MAGIC) == (long)InpMagic && PositionGetString(POSITION_SYMBOL) == sym) return tk;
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
   double s = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || PositionGetInteger(POSITION_MAGIC) != (long)InpMagic) continue;
      bool b = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      s += LossMoney(PositionGetString(POSITION_SYMBOL), b, PositionGetDouble(POSITION_VOLUME),
                     PositionGetDouble(POSITION_PRICE_OPEN), PositionGetDouble(POSITION_SL));
   }
   return s;
}
bool ClosePos(const ulong ticket, const string sym, const string why)
{
   g_trade.SetTypeFillingBySymbol(sym);
   bool ok = g_trade.PositionClose(ticket, (ulong)InpSlippagePts);
   uint rc = g_trade.ResultRetcode();
   if(!ok || (rc != TRADE_RETCODE_DONE && rc != TRADE_RETCODE_PLACED))
   { PrintFormat("[%s] close (%s) failed: retcode %u %s", sym, why, rc, g_trade.ResultRetcodeDescription()); return false; }
   VLog(StringFormat("[%s] closed: %s", sym, why));
   return true;
}
double CalcLots(const SMkt &m, const bool isBuy, const double entry, const double sl, double &riskMoney)
{
   riskMoney = 0.0;
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   double perLot = LossMoney(m.sym, isBuy, 1.0, entry, sl);
   if(perLot <= 0.0 || bal <= 0.0) return 0.0;
   double mn = SymbolInfoDouble(m.sym, SYMBOL_VOLUME_MIN), mx = SymbolInfoDouble(m.sym, SYMBOL_VOLUME_MAX);
   double st = SymbolInfoDouble(m.sym, SYMBOL_VOLUME_STEP);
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
   double pct = riskMoney / bal * 100.0;
   if(InpMaxRiskTradePct > 0.0 && pct > InpMaxRiskTradePct + 1e-9)
   {
      VLog(StringFormat("[%s] trade would risk %.2f%% > cap %.2f%%: skipped", m.sym, pct, InpMaxRiskTradePct));
      riskMoney = 0.0; return 0.0;
   }
   return lots;
}

//+------------------------------------------------------------------+
//| session high / low from M5 bars                                  |
//+------------------------------------------------------------------+
// high/low of M5 bars opening in [day+start, day+end). returns number of bars
int SessionHL(const SMkt &m, const datetime day, const int start, const int end, double &hh, double &ll)
{
   MqlRates r[];
   datetime from = day + start * 60, to = day + end * 60 - 1;
   if(to <= from) return 0;
   int n = CopyRates(m.sym, PERIOD_M5, from, to, r);
   if(n <= 0) return 0;
   hh = r[0].high; ll = r[0].low;
   for(int i = 1; i < n; i++) { if(r[i].high > hh) hh = r[i].high; if(r[i].low < ll) ll = r[i].low; }
   return n;
}
int MinBars(const int start, const int end) { return MathMax(3, (end - start) / 10); }   // half the M5 bars

// previous trading session's high/low (searches back up to 10 days)
bool PrevSessionHL(const SMkt &m, const datetime today, double &hh, double &ll)
{
   for(int k = 1; k <= 10; k++)
   {
      datetime d = today - k * 86400;
      int w = DOW(d);
      if(w == 0 || w == 6) continue;
      int s, e; SessionTimes(m, d, s, e);
      if(SessionHL(m, d, s, e, hh, ll) >= MinBars(s, e)) return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| daily decision for one market                                    |
//+------------------------------------------------------------------+
void Decide(SMkt &m, const datetime now)
{
   datetime day = DayStart(now);
   long dk = DayKey(now);
   if(m.mgmtDay == dk && m.entryDay == dk) return;

   if(m.cacheDay != dk) { SessionTimes(m, day, m.cStart, m.cDecide); m.cacheDay = dk; }
   int start = m.cStart, decide = m.cDecide;
   int tod = TOD(now);
   if(tod < decide) return;
   if(tod > decide + InpActWindow)
   {
      if(m.entryDay != dk && m.mgmtDay == dk) m.status = "spread stayed too wide: no entry today";
      m.mgmtDay = dk; m.entryDay = dk;
      return;
   }

   double hh, ll;
   if(SessionHL(m, day, start, decide, hh, ll) < MinBars(start, decide))
   { m.mgmtDay = dk; m.entryDay = dk; m.status = "no session today"; return; }
   double bid = SymbolInfoDouble(m.sym, SYMBOL_BID), ask = SymbolInfoDouble(m.sym, SYMBOL_ASK);
   if(bid <= 0.0 || ask <= 0.0) return;
   double c = bid;
   if(c > hh) hh = c;
   if(c < ll) ll = c;
   if(hh - ll <= 0.0) { m.mgmtDay = dk; m.entryDay = dk; m.status = "flat session"; return; }
   double ibs = (c - ll) / (hh - ll);
   m.lastIBS = ibs;

   double ph = 0.0, pl = 0.0;
   bool havePrev = PrevSessionHL(m, day, ph, pl);

   // ---- exits ----
   ulong ticket = FindPosition(m.sym);
   if(m.mgmtDay != dk)
   {
      m.mgmtDay = dk;
      if(ticket != 0 && PositionSelectByTicket(ticket))
      {
         bool isBuy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
         int held = iBarShift(m.sym, PERIOD_D1, (datetime)PositionGetInteger(POSITION_TIME), false);
         string why = "";
         if(isBuy)
         {
            if(ibs >= InpExitIBS) why = StringFormat("IBS %.2f >= %.2f", ibs, InpExitIBS);
            else if(InpExitPrevHigh && havePrev && c > ph) why = "above previous session high";
         }
         else
         {
            if(ibs <= 1.0 - InpExitIBS) why = StringFormat("IBS %.2f <= %.2f", ibs, 1.0 - InpExitIBS);
            else if(InpExitPrevHigh && havePrev && c < pl) why = "below previous session low";
         }
         if(why == "" && held >= InpMaxHold) why = StringFormat("held %d sessions", held);
         if(why != "") { if(ClosePos(ticket, m.sym, why)) ticket = 0; }
         m.status = (ticket != 0) ? StringFormat("in trade, IBS %.2f", ibs) : "closed: " + why;
      }
   }
   if(m.entryDay == dk) return;
   if(ticket == 0) ticket = FindPosition(m.sym);
   if(ticket != 0) { m.entryDay = dk; return; }

   // ---- entry ----
   ESideMode sides = (m.type == ASSET_FX) ? InpFXSides : InpIndexSides;
   bool longSig  = (sides != SIDE_SHORT) && ibs <= InpEntryIBS;
   bool shortSig = (sides != SIDE_LONG)  && ibs >= 1.0 - InpEntryIBS;
   if(!longSig && !shortSig) { m.entryDay = dk; m.status = StringFormat("no signal, IBS %.2f", ibs); return; }
   if(InpUseMAFilter)
   {
      double ma;
      if(!Buf1(m.hMA, ma)) { m.entryDay = dk; m.status = "SMA not ready"; return; }
      if(longSig && c <= ma)  { m.entryDay = dk; m.status = "long blocked: below SMA";  return; }
      if(shortSig && c >= ma) { m.entryDay = dk; m.status = "short blocked: above SMA"; return; }
   }
   bool isBuy = longSig;

   double atr;
   if(!Buf1(m.hATR, atr) || atr <= 0.0) { m.entryDay = dk; m.status = "ATR not ready"; return; }
   if(InpMaxSpreadATR > 0.0 && (ask - bid) > InpMaxSpreadATR * atr)
   { m.status = "spread too wide, retrying"; return; }        // try again next minute
   if(CountOpen() >= InpMaxOpenTrades) { m.entryDay = dk; m.status = "max open trades"; return; }

   double entry = isBuy ? ask : bid;
   double sl    = NormPrice(m, isBuy ? entry - InpStopATR * atr : entry + InpStopATR * atr);
   double minD  = (double)SymbolInfoInteger(m.sym, SYMBOL_TRADE_STOPS_LEVEL) * m.point;
   if(MathAbs(entry - sl) <= minD) { m.entryDay = dk; m.status = "stop too close"; return; }

   double riskMoney = 0.0;
   double lots = CalcLots(m, isBuy, entry, sl, riskMoney);
   if(lots <= 0.0) { m.entryDay = dk; m.status = "lot size / risk cap"; return; }
   if(InpMaxOpenRiskPct > 0.0 &&
      OpenRiskMoney() + riskMoney > AccountInfoDouble(ACCOUNT_BALANCE) * InpMaxOpenRiskPct / 100.0 + 1e-6)
   { m.entryDay = dk; m.status = "open-risk cap"; return; }

   m.entryDay = dk;
   string cmt = StringFormat("IBS%.2f r=%.2f", ibs, riskMoney);
   g_trade.SetTypeFillingBySymbol(m.sym);
   bool ok = isBuy ? g_trade.Buy(lots, m.sym, 0.0, sl, 0.0, cmt) : g_trade.Sell(lots, m.sym, 0.0, sl, 0.0, cmt);
   uint rc = g_trade.ResultRetcode();
   if(ok && (rc == TRADE_RETCODE_DONE || rc == TRADE_RETCODE_PLACED))
   {
      m.status = StringFormat("%s at IBS %.2f", isBuy ? "bought" : "sold", ibs);
      VLog(StringFormat("[%s] %s %.2f lots @%.5f IBS %.2f SL %.5f risk %.2f", m.sym, isBuy ? "BUY" : "SELL", lots, entry, ibs, sl, riskMoney));
   }
   else PrintFormat("[%s] order failed: retcode %u %s", m.sym, rc, g_trade.ResultRetcodeDescription());
}

void Process()
{
   datetime now = TimeCurrent();
   if(now <= 0 || now < g_nextCheck) return;
   g_nextCheck = (datetime)((long)now + 60 - (long)now % 60);
   int w = DOW(now);
   if(w == 0 || w == 6) return;
   for(int i = 0; i < NM; i++) if(g_m[i].on) Decide(g_m[i], now);
}

void DrawPanel()
{
   string mode = (InpRiskMode == RISK_PERCENT) ? StringFormat("%.2f%% of balance", InpRiskPct)
               : (InpRiskMode == RISK_CASH) ? StringFormat("%.2f cash", InpRiskCash) : StringFormat("%.2f lots", InpFixedLot);
   string s = StringFormat("IBS multi-market v1.00\nEntry IBS <= %.2f, exit >= %.2f, max %d sessions%s\nRisk %s   open trades %d\n",
                           InpEntryIBS, InpExitIBS, InpMaxHold, InpUseMAFilter ? ", SMA filter on" : "", mode, CountOpen());
   datetime now = TimeCurrent();
   for(int i = 0; i < NM; i++)
   {
      if(!g_m[i].on) { s += StringFormat("%-8s off\n", g_m[i].name); continue; }
      int st, de; SessionTimes(g_m[i], DayStart(now), st, de);
      s += StringFormat("%-8s decide %02d:%02d   %s\n", g_m[i].name, de / 60, de % 60, g_m[i].status);
   }
   Comment(s);
}

//+------------------------------------------------------------------+
//| results by market at the end of a single test                    |
//+------------------------------------------------------------------+
void Report()
{
   if(!HistorySelect(0, TimeCurrent() + 86400)) return;
   int nd = HistoryDealsTotal();
   long     pid[];
   double   net[];
   double   risk[];
   double   ibsIn[];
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
         ArrayResize(pid, m); ArrayResize(net, m); ArrayResize(risk, m); ArrayResize(ibsIn, m); ArrayResize(pidx, m);
         ArrayResize(pside, m); ArrayResize(preason, m); ArrayResize(pin, m); ArrayResize(pout, m); ArrayResize(psym, m);
         pid[k] = id; net[k] = 0; risk[k] = 0; ibsIn[k] = -1; pout[k] = 0; preason[k] = -1;
         psym[k] = HistoryDealGetString(d, DEAL_SYMBOL);
         pside[k] = (type == DEAL_TYPE_BUY) ? 1 : -1;
         pin[k] = (datetime)HistoryDealGetInteger(d, DEAL_TIME);
         pidx[k] = -1;
         for(int q = 0; q < NM; q++) if(g_m[q].on && g_m[q].sym == psym[k]) pidx[k] = q;
      }
      net[k] += HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_SWAP) + HistoryDealGetDouble(d, DEAL_COMMISSION);
      if(HistoryDealGetInteger(d, DEAL_ENTRY) == DEAL_ENTRY_IN)
      {
         string c = HistoryDealGetString(d, DEAL_COMMENT);
         int at = StringFind(c, "r=");
         if(at >= 0) risk[k] = StringToDouble(StringSubstr(c, at + 2));
         if(StringFind(c, "IBS") == 0) ibsIn[k] = StringToDouble(StringSubstr(c, 3, 4));
      }
      else
      {
         pout[k] = (datetime)HistoryDealGetInteger(d, DEAL_TIME);
         preason[k] = (int)HistoryDealGetInteger(d, DEAL_REASON);
      }
   }
   Print("================ IBS results by market ================");
   for(int q = 0; q < NM; q++)
   {
      if(!g_m[q].on) continue;
      for(int side = 1; side >= -1; side -= 2)
      {
         int n = 0, w = 0, nR = 0, nStop = 0; double gw = 0, gl = 0, sR = 0;
         for(int k = 0; k < m; k++)
         {
            if(pidx[k] != q || pout[k] == 0 || pside[k] != side) continue;
            n++;
            if(net[k] > 0) { w++; gw += net[k]; } else gl -= net[k];
            if(risk[k] > 0) { sR += net[k] / risk[k]; nR++; }
            if(preason[k] == DEAL_REASON_SL) nStop++;
         }
         if(n == 0) continue;
         PrintFormat("%-8s %-5s trades %5d  win %5.1f%%  PF %5.2f  net %10.2f  avg R %+.3f  stopped %d",
                     g_m[q].sym, side > 0 ? "long" : "short", n, 100.0 * w / n, gl > 0 ? gw / gl : 0.0, gw - gl,
                     nR > 0 ? sR / nR : 0.0, nStop);
      }
   }
   Print("=======================================================");
   if(!InpWriteTradeCSV) return;
   int fh = FileOpen("IBS_trades.csv", FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(fh == INVALID_HANDLE) return;
   FileWriteString(fh, "symbol,side,open,close,net,risk,R,ibs_in,exit\r\n");
   for(int k = 0; k < m; k++)
   {
      if(pout[k] == 0) continue;
      FileWriteString(fh, StringFormat("%s,%s,%s,%s,%.2f,%.2f,%.4f,%.2f,%s\r\n", psym[k], pside[k] > 0 ? "buy" : "sell",
                      TimeToString(pin[k], TIME_DATE | TIME_SECONDS), TimeToString(pout[k], TIME_DATE | TIME_SECONDS),
                      net[k], risk[k], risk[k] > 0 ? net[k] / risk[k] : 0.0, ibsIn[k],
                      preason[k] == DEAL_REASON_SL ? "stop" : "rule"));
   }
   FileClose(fh);
   Print("Every trade written to Common\\Files\\IBS_trades.csv");
}

//+------------------------------------------------------------------+
//| init / events                                                    |
//+------------------------------------------------------------------+
//+------------------------------------------------------------------+
//| find the broker's name for a market                              |
//+------------------------------------------------------------------+
// other common broker names for the same market
string Aliases(const string name)
{
   string u = name; StringToUpper(u);
   if(u == "US500" || u == "SP500" || u == "SPX500" || u == "US500CASH") return "US500,SP500,SPX500,US500Cash,USA500,SPX";
   if(u == "USTEC" || u == "NAS100" || u == "US100" || u == "USTECH") return "USTEC,NAS100,US100,NDX100,USTECH,NQ100,USTECHCash";
   if(u == "US30" || u == "DJ30" || u == "WS30") return "US30,DJ30,WS30,DOW30,US30Cash";
   if(u == "GER40" || u == "DE40" || u == "DAX40" || u == "GER30" || u == "DE30") return "GER40,DE40,DAX40,GER30,DE30,DAX,GERMANY40";
   return name;
}
bool SymExists(const string s)
{
   bool custom = false;
   return (StringLen(s) > 0 && SymbolExist(s, custom));
}
string ResolveSymbol(const string name)
{
   string list[];
   int n = StringSplit(Aliases(name), ',', list);
   // 1) exact names with and without the suffix
   for(int i = 0; i < n; i++)
   {
      if(StringLen(InpSuffix) > 0 && SymExists(list[i] + InpSuffix)) return list[i] + InpSuffix;
      if(SymExists(list[i])) return list[i];
   }
   // 2) any server symbol that starts with one of the names (e.g. "DE40.cash", "EURUSDm")
   int total = SymbolsTotal(false);
   for(int i = 0; i < n; i++)
   {
      string want = list[i]; StringToUpper(want);
      for(int k = 0; k < total; k++)
      {
         string s = SymbolName(k, false), su = s;
         StringToUpper(su);
         if(StringFind(su, want) == 0 && StringLen(su) <= StringLen(want) + 6) return s;
      }
   }
   return "";
}

bool InitMkt(SMkt &m, const bool on, const string name, const EAsset type)
{
   m.name = name; m.sym = name + InpSuffix; m.on = on && StringLen(name) > 0; m.type = type;
   m.hATR = m.hMA = INVALID_HANDLE; m.mgmtDay = -1; m.entryDay = -1; m.lastIBS = -1;
   m.cacheDay = -1; m.cStart = 0; m.cDecide = 0;
   m.status = m.on ? "waiting for decision time" : "off";
   if(!m.on) return true;
   string found = ResolveSymbol(name);
   if(found == "")
   {
      PrintFormat("WARNING: no symbol found for '%s' (also tried the usual broker names). This market is switched OFF for this run. "
                  "Type the exact Market Watch name in the inputs to use it.", name);
      m.on = false; m.status = "not found on this broker";
      return true;
   }
   m.sym = found;
   if(!SymbolSelect(m.sym, true)) { PrintFormat("WARNING: %s could not be selected. Switched OFF.", m.sym); m.on = false; return true; }
   if(m.sym != name + InpSuffix) PrintFormat("'%s' mapped to this broker's symbol '%s'.", name, m.sym);
   m.digits = (int)SymbolInfoInteger(m.sym, SYMBOL_DIGITS);
   m.point  = SymbolInfoDouble(m.sym, SYMBOL_POINT);
   m.hATR   = iATR(m.sym, PERIOD_D1, InpATRPeriod);
   if(m.hATR == INVALID_HANDLE) { PrintFormat("%s: ATR failed (%d)", m.sym, GetLastError()); return false; }
   if(InpUseMAFilter)
   {
      m.hMA = iMA(m.sym, PERIOD_D1, InpMAPeriod, 0, MODE_SMA, PRICE_CLOSE);
      if(m.hMA == INVALID_HANDLE) { PrintFormat("%s: SMA failed (%d)", m.sym, GetLastError()); return false; }
   }
   return true;
}

int OnInit()
{
   ChartSetInteger(0, CHART_SHOW_GRID, false);
   g_isTester = (bool)MQLInfoInteger(MQL_TESTER);
   g_isOptim  = (bool)MQLInfoInteger(MQL_OPTIMIZATION);
   g_panel    = InpShowPanel && (!g_isTester || (bool)MQLInfoInteger(MQL_VISUAL_MODE));

   g_fxS = ParseHHMM(InpFXStart); g_fxD = ParseHHMM(InpFXDecide);
   g_usS = ParseHHMM(InpUSStart); g_usD = ParseHHMM(InpUSDecide);
   g_euS = ParseHHMM(InpEUStart); g_euD = ParseHHMM(InpEUDecide);
   if(g_fxS < 0 || g_fxD < 0 || g_usS < 0 || g_usD < 0 || g_euS < 0 || g_euD < 0)
   { Print("A session time is not valid. Use HH:MM."); return INIT_PARAMETERS_INCORRECT; }
   if(g_fxS >= g_fxD || g_usS >= g_usD || g_euS >= g_euD)
   { Print("Each session start must be before its decision time (same server day)."); return INIT_PARAMETERS_INCORRECT; }
   if(g_fxD + InpActWindow > 1439 || g_usD + InpActWindow > 1439 || g_euD + 60 + InpActWindow > 1439)
   { Print("Decision time + retry window must stay before midnight (EU index: allow +60 min for daylight-saving weeks)."); return INIT_PARAMETERS_INCORRECT; }
   if(InpEntryIBS <= 0.0 || InpEntryIBS >= 0.5 || InpExitIBS <= 0.5 || InpExitIBS >= 1.0 || InpMaxHold < 1 ||
      InpStopATR <= 0.0 || InpATRPeriod < 1 || InpMAPeriod < 2 || InpMaxOpenTrades < 1 || InpActWindow < 1)
   { Print("A signal input is out of range (entry IBS 0-0.5, exit IBS 0.5-1)."); return INIT_PARAMETERS_INCORRECT; }
   if((InpRiskMode == RISK_PERCENT && InpRiskPct <= 0) || (InpRiskMode == RISK_CASH && InpRiskCash <= 0) ||
      (InpRiskMode == RISK_LOT && InpFixedLot <= 0))
   { Print("The risk amount for the chosen risk mode must be above 0."); return INIT_PARAMETERS_INCORRECT; }

   bool ok = true;
   if(!InitMkt(g_m[0], InpUse1, InpSym1, InpType1)) ok = false;
   if(!InitMkt(g_m[1], InpUse2, InpSym2, InpType2)) ok = false;
   if(!InitMkt(g_m[2], InpUse3, InpSym3, InpType3)) ok = false;
   if(!InitMkt(g_m[3], InpUse4, InpSym4, InpType4)) ok = false;
   if(!InitMkt(g_m[4], InpUse5, InpSym5, InpType5)) ok = false;
   if(!InitMkt(g_m[5], InpUse6, InpSym6, InpType6)) ok = false;
   if(!InitMkt(g_m[6], InpUse7, InpSym7, InpType7)) ok = false;
   if(!ok) return INIT_FAILED;
   int nOn = 0;
   for(int i = 0; i < NM; i++) if(g_m[i].on) nOn++;
   if(nOn == 0) { Print("No market could be used (all off or not found on this broker)."); return INIT_PARAMETERS_INCORRECT; }

   g_trade.SetExpertMagicNumber(InpMagic);
   g_trade.SetDeviationInPoints((ulong)InpSlippagePts);
   g_trade.SetAsyncMode(false);
   g_trade.LogLevel(InpVerbose ? LOG_LEVEL_ALL : LOG_LEVEL_ERRORS);
   EventSetTimer(60);

   if(!g_isOptim)
   {
      PrintFormat("IBS started: %d markets | entry IBS <= %.2f, exit >= %.2f, max hold %d, SMA filter %s, stop %.1f ATR",
                  nOn, InpEntryIBS, InpExitIBS, InpMaxHold, InpUseMAFilter ? "on" : "off", InpStopATR);
      datetime today = DayStart(TimeCurrent());
      for(int i = 0; i < NM; i++)
      {
         if(!g_m[i].on) continue;
         int s, d; SessionTimes(g_m[i], today, s, d);
         PrintFormat("  %-8s session %02d:%02d - decide %02d:%02d server today", g_m[i].sym, s / 60, s % 60, d / 60, d % 60);
      }
   }
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   if(g_isTester && !g_isOptim) Report();
   for(int i = 0; i < NM; i++)
   {
      if(g_m[i].hATR != INVALID_HANDLE) IndicatorRelease(g_m[i].hATR);
      if(g_m[i].hMA  != INVALID_HANDLE) IndicatorRelease(g_m[i].hMA);
   }
   Comment("");
}

void OnTick()  { Process(); }
void OnTimer() { g_nextCheck = 0; Process(); if(g_panel) DrawPanel(); }

double OnTester()
{
   if(TesterStatistics(STAT_TRADES) < InpMinTradesScore) return 0.0;
   double dd = TesterStatistics(STAT_EQUITY_DD);
   if(dd <= 0.0) dd = 1.0;
   return TesterStatistics(STAT_PROFIT) / dd;
}
//+------------------------------------------------------------------+
