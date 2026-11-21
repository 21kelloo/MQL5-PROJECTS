//+------------------------------------------------------------------+
//| PortfolioReporter.mq5                                             |
//| v1.00 -- sends this account's live state to the Portfolio Monitor |
//|          website. It NEVER trades and cannot receive commands.    |
//|                                                                    |
//| Sends (HTTPS POST <ServerURL>/api/ingest, JSON):                  |
//|  - account: balance, equity, margin, floating, day-start values,  |
//|    currency + USD rate (USC cent accounts = 0.01), prop limits    |
//|  - all open positions (with money at risk to the stop loss)       |
//|  - all pending orders                                             |
//|  - new deals (with DEAL_REASON, so manual trades are visible)     |
//|  - on the first run: the deal history of the last BackfillDays    |
//|    and a balance curve rebuilt from it                            |
//| All times are converted from server time to UTC.                 |
//|                                                                    |
//| Setup: Tools > Options > Expert Advisors > tick "Allow WebRequest |
//| for listed URL" and add your site, e.g. https://xxx.vercel.app    |
//| Attach to ONE chart per terminal/account (any symbol).            |
//+------------------------------------------------------------------+
#property copyright "Elyse"
#property version   "1.00"
#property description "Reports account, positions, orders and deals to the Portfolio Monitor website (read-only, never trades)"

input group "========== CONNECTION =========="
input string InpServerURL     = "http://localhost:3000";  // Website address (no trailing slash)
input string InpApiKey        = "change-me-long-random-string"; // Same value as INGEST_KEY on the website
input int    InpPushSeconds   = 5;                        // Send a snapshot every N seconds (and at once after a trade)
input int    InpBackfillDays  = 90;                       // First run: send this many days of history

input group "========== HOW THE ACCOUNT IS SHOWN =========="
input string InpLabel         = "";                       // Name on the website ("" = account name)
input string InpGroup         = "SAPSAN";                 // Accounts in the same group are checked for missed signals
input double InpUsdRate       = 0.0;                      // USD per 1 account-currency unit (0 = auto: USD 1, USC 0.01, else FX rate)

input group "========== PROP RULES (0 = not a prop account) =========="
input double InpPropStartBalance = 0.0;                   // Initial account size of the challenge / funded account
input double InpPropDailyLossPct = 0.0;                   // Max daily loss, % of the initial size
input double InpPropMaxDDPct     = 0.0;                   // Max overall loss, % of the initial size
input bool   InpPropTrailingDD   = false;                 // Overall loss trails the equity peak (true) or is static (false)
input double InpPropTargetPct    = 0.0;                   // Profit target % (0 = none, e.g. funded account)

#define EA_VERSION "PortfolioReporter 1.00"

string   g_url;
bool     g_disabled = false, g_urlWarned = false, g_pushNow = true;
datetime g_lastPush = 0, g_lastErrPrint = 0;
long     g_gmtOff = 0;                       // server - UTC, seconds
string   g_gvAck, g_gvDse, g_gvDseDay;

//+------------------------------------------------------------------+
//| JSON helpers                                                     |
//+------------------------------------------------------------------+
string JStr(const string s)
{
   string o = "\"";
   int n = StringLen(s);
   for(int i = 0; i < n; i++)
   {
      ushort c = StringGetCharacter(s, i);
      if(c == '"')       o += "\\\"";
      else if(c == '\\') o += "\\\\";
      else if(c == '\n') o += "\\n";
      else if(c == '\r') o += "\\r";
      else if(c == '\t') o += "\\t";
      else if(c < 32)    o += " ";
      else               o += ShortToString(c);
   }
   return o + "\"";
}
string JNum(const double v, const int d = 6)
{
   if(!MathIsValidNumber(v)) return "0";
   string s = DoubleToString(v, d);
   if(StringFind(s, ".") >= 0)
   {
      int n = StringLen(s);
      while(n > 0 && StringGetCharacter(s, n - 1) == '0') n--;
      if(n > 0 && StringGetCharacter(s, n - 1) == '.') n--;
      s = StringSubstr(s, 0, n);
   }
   return (s == "" || s == "-0") ? "0" : s;
}
string JInt(const long v) { return IntegerToString(v); }
string JBool(const bool v) { return v ? "true" : "false"; }
long   Utc(const datetime t) { return (t <= 0) ? 0 : (long)t - g_gmtOff; }

//+------------------------------------------------------------------+
//| account helpers                                                  |
//+------------------------------------------------------------------+
void UpdateGmtOffset()
{
   datetime srv = TimeTradeServer(), gmt = TimeGMT();
   if(srv <= 0 || gmt <= 0) return;
   long off = (long)srv - (long)gmt;
   g_gmtOff = (long)MathRound(off / 900.0) * 900;          // round to 15 min
}

double UsdRateRaw()
{
   if(InpUsdRate > 0.0) return InpUsdRate;
   string cur = AccountInfoString(ACCOUNT_CURRENCY);
   if(cur == "USD") return 1.0;
   if(cur == "USC" || cur == "USc" || cur == "UScent") return 0.01;
   // other currencies: try XXXUSD, then USDXXX (with or without a broker suffix)
   string cand[];
   ArrayResize(cand, 2); cand[0] = cur + "USD"; cand[1] = "USD" + cur;
   for(int k = 0; k < 2; k++)
   {
      for(int i = 0; i < SymbolsTotal(false); i++)
      {
         string s = SymbolName(i, false);
         if(StringFind(s, cand[k]) != 0) continue;
         SymbolSelect(s, true);
         double b = SymbolInfoDouble(s, SYMBOL_BID);
         if(b > 0.0) return (k == 0) ? b : 1.0 / b;
      }
   }
   return 1.0;
}

double UsdRate()
{
   static double v = 0.0; static datetime at = 0;
   if(v <= 0.0 || TimeLocal() - at > 60) { v = UsdRateRaw(); at = TimeLocal(); }
   return v;
}

datetime DayStart() { datetime t = TimeTradeServer(); return t - (t % 86400); }

// balance at the start of the server day = balance - today's closed P&L - today's deposits/withdrawals
double DayStartBalance()
{
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   if(!HistorySelect(DayStart(), TimeTradeServer() + 3600)) return bal;
   double today = 0.0;
   for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
   {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0) continue;
      today += HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_COMMISSION)
             + HistoryDealGetDouble(d, DEAL_SWAP) + HistoryDealGetDouble(d, DEAL_FEE);
   }
   return bal - today;
}

// equity at the start of the server day: remembered at the first update of each day
double DayStartEquity(const double dsb)
{
   double day = (double)(long)DayStart();
   if(GlobalVariableCheck(g_gvDseDay) && GlobalVariableGet(g_gvDseDay) == day && GlobalVariableCheck(g_gvDse))
      return GlobalVariableGet(g_gvDse);
   // first update today: if the EA starts mid-day we only know the day-start balance
   double v = (TimeTradeServer() - DayStart() < 300) ? AccountInfoDouble(ACCOUNT_EQUITY) : dsb;
   GlobalVariableSet(g_gvDse, v); GlobalVariableSet(g_gvDseDay, day);
   return v;
}

//+------------------------------------------------------------------+
//| payload parts                                                    |
//+------------------------------------------------------------------+
string AccountJson()
{
   double dsb = DayStartBalance();
   string label = (InpLabel != "") ? InpLabel : AccountInfoString(ACCOUNT_NAME);
   string j = "{";
   j += "\"login\":" + JInt(AccountInfoInteger(ACCOUNT_LOGIN));
   j += ",\"server\":" + JStr(AccountInfoString(ACCOUNT_SERVER));
   j += ",\"name\":" + JStr(AccountInfoString(ACCOUNT_NAME));
   j += ",\"label\":" + JStr(label);
   j += ",\"group\":" + JStr(InpGroup);
   j += ",\"company\":" + JStr(AccountInfoString(ACCOUNT_COMPANY));
   j += ",\"currency\":" + JStr(AccountInfoString(ACCOUNT_CURRENCY));
   j += ",\"usd_rate\":" + JNum(UsdRate(), 8);
   j += ",\"leverage\":" + JInt(AccountInfoInteger(ACCOUNT_LEVERAGE));
   j += ",\"is_real\":" + JBool(AccountInfoInteger(ACCOUNT_TRADE_MODE) == ACCOUNT_TRADE_MODE_REAL);
   j += ",\"balance\":" + JNum(AccountInfoDouble(ACCOUNT_BALANCE), 2);
   j += ",\"equity\":" + JNum(AccountInfoDouble(ACCOUNT_EQUITY), 2);
   j += ",\"margin\":" + JNum(AccountInfoDouble(ACCOUNT_MARGIN), 2);
   j += ",\"free_margin\":" + JNum(AccountInfoDouble(ACCOUNT_MARGIN_FREE), 2);
   j += ",\"floating\":" + JNum(AccountInfoDouble(ACCOUNT_PROFIT), 2);
   j += ",\"day_start_balance\":" + JNum(dsb, 2);
   j += ",\"day_start_equity\":" + JNum(DayStartEquity(dsb), 2);
   j += ",\"server_time\":" + JStr(TimeToString(TimeTradeServer(), TIME_DATE | TIME_SECONDS));
   j += ",\"ea_version\":" + JStr(EA_VERSION);
   j += ",\"prop\":{\"start_balance\":" + JNum(InpPropStartBalance, 2) + ",\"daily_loss_pct\":" + JNum(InpPropDailyLossPct, 3)
      + ",\"max_dd_pct\":" + JNum(InpPropMaxDDPct, 3) + ",\"dd_trailing\":" + JBool(InpPropTrailingDD)
      + ",\"target_pct\":" + JNum(InpPropTargetPct, 3) + "}";
   return j + "}";
}

// money lost if the stop loss is hit (0 = no stop, or the stop already locks a profit)
double PositionRisk(const string sym, const bool buy, const double vol, const double open, const double sl)
{
   if(sl <= 0.0) return 0.0;
   if((buy && sl >= open) || (!buy && sl <= open)) return 0.0;
   double pr = 0.0;
   if(OrderCalcProfit(buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, sym, vol, open, sl, pr)) return MathAbs(pr);
   double tv = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_VALUE), ts = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
   return (tv > 0.0 && ts > 0.0) ? MathAbs(open - sl) / ts * tv * vol : 0.0;
}

string PositionsJson()
{
   string j = "[";
   int n = 0;
   for(int i = 0; i < PositionsTotal() && n < 500; i++)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      string sym = PositionGetString(POSITION_SYMBOL);
      bool buy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      double vol = PositionGetDouble(POSITION_VOLUME), op = PositionGetDouble(POSITION_PRICE_OPEN), sl = PositionGetDouble(POSITION_SL);
      int dg = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
      if(n > 0) j += ",";
      j += "{\"ticket\":" + JInt((long)tk) + ",\"symbol\":" + JStr(sym) + ",\"type\":" + JInt(buy ? 0 : 1)
         + ",\"volume\":" + JNum(vol, 3) + ",\"price_open\":" + JNum(op, dg) + ",\"sl\":" + JNum(sl, dg)
         + ",\"tp\":" + JNum(PositionGetDouble(POSITION_TP), dg) + ",\"price_current\":" + JNum(PositionGetDouble(POSITION_PRICE_CURRENT), dg)
         + ",\"profit\":" + JNum(PositionGetDouble(POSITION_PROFIT), 2) + ",\"swap\":" + JNum(PositionGetDouble(POSITION_SWAP), 2)
         + ",\"risk\":" + JNum(PositionRisk(sym, buy, vol, op, sl), 2) + ",\"magic\":" + JInt(PositionGetInteger(POSITION_MAGIC))
         + ",\"comment\":" + JStr(PositionGetString(POSITION_COMMENT)) + ",\"time_open\":" + JInt(Utc((datetime)PositionGetInteger(POSITION_TIME))) + "}";
      n++;
   }
   return j + "]";
}

string OrdersJson()
{
   string j = "[";
   int n = 0;
   for(int i = 0; i < OrdersTotal() && n < 500; i++)
   {
      ulong tk = OrderGetTicket(i);
      if(tk == 0) continue;
      string sym = OrderGetString(ORDER_SYMBOL);
      int dg = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
      if(n > 0) j += ",";
      j += "{\"ticket\":" + JInt((long)tk) + ",\"symbol\":" + JStr(sym) + ",\"type\":" + JInt(OrderGetInteger(ORDER_TYPE))
         + ",\"volume\":" + JNum(OrderGetDouble(ORDER_VOLUME_CURRENT), 2) + ",\"price\":" + JNum(OrderGetDouble(ORDER_PRICE_OPEN), dg)
         + ",\"sl\":" + JNum(OrderGetDouble(ORDER_SL), dg) + ",\"tp\":" + JNum(OrderGetDouble(ORDER_TP), dg)
         + ",\"magic\":" + JInt(OrderGetInteger(ORDER_MAGIC)) + ",\"comment\":" + JStr(OrderGetString(ORDER_COMMENT))
         + ",\"time_setup\":" + JInt(Utc((datetime)OrderGetInteger(ORDER_TIME_SETUP))) + "}";
      n++;
   }
   return j + "]";
}

// deals from 'from' (server time), oldest first, at most maxN; newest = time of the newest deal included.
// withHistory: also a balance curve over the whole window (start balance = now - everything since 'from').
string DealsJson(const datetime from, const int maxN, datetime &newest, int &count, string &histJson, const bool withHistory)
{
   newest = 0; count = 0; histJson = "";
   if(!HistorySelect(from, TimeTradeServer() + 3600)) return "[]";
   int total = HistoryDealsTotal();
   string j = "[";
   for(int i = 0; i < total && count < maxN; i++)
   {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0) continue;
      datetime t = (datetime)HistoryDealGetInteger(d, DEAL_TIME);
      string sym = HistoryDealGetString(d, DEAL_SYMBOL);
      int dg = (sym != "") ? (int)SymbolInfoInteger(sym, SYMBOL_DIGITS) : 5;
      if(count > 0) j += ",";
      j += "{\"ticket\":" + JInt((long)d) + ",\"order\":" + JInt(HistoryDealGetInteger(d, DEAL_ORDER))
         + ",\"position_id\":" + JInt(HistoryDealGetInteger(d, DEAL_POSITION_ID)) + ",\"time\":" + JInt(Utc(t))
         + ",\"symbol\":" + JStr(sym) + ",\"type\":" + JInt(HistoryDealGetInteger(d, DEAL_TYPE))
         + ",\"entry\":" + JInt(HistoryDealGetInteger(d, DEAL_ENTRY)) + ",\"volume\":" + JNum(HistoryDealGetDouble(d, DEAL_VOLUME), 3)
         + ",\"price\":" + JNum(HistoryDealGetDouble(d, DEAL_PRICE), dg) + ",\"profit\":" + JNum(HistoryDealGetDouble(d, DEAL_PROFIT), 2)
         + ",\"commission\":" + JNum(HistoryDealGetDouble(d, DEAL_COMMISSION), 2) + ",\"swap\":" + JNum(HistoryDealGetDouble(d, DEAL_SWAP), 2)
         + ",\"fee\":" + JNum(HistoryDealGetDouble(d, DEAL_FEE), 2)
         + ",\"magic\":" + JInt(HistoryDealGetInteger(d, DEAL_MAGIC)) + ",\"comment\":" + JStr(HistoryDealGetString(d, DEAL_COMMENT))
         + ",\"reason\":" + JInt(HistoryDealGetInteger(d, DEAL_REASON)) + "}";
      count++;
      if(t > newest) newest = t;
   }
   if(withHistory && total > 0)
   {
      double sum = 0.0;
      for(int i = 0; i < total; i++)
      {
         ulong d = HistoryDealGetTicket(i);
         if(d == 0) continue;
         sum += HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_COMMISSION) + HistoryDealGetDouble(d, DEAL_SWAP) + HistoryDealGetDouble(d, DEAL_FEE);
      }
      double bal = AccountInfoDouble(ACCOUNT_BALANCE) - sum;   // balance just before the window
      int first = (int)MathMax(0, total - 5000), hp = 0;
      histJson = "[";
      for(int i = 0; i < total; i++)
      {
         ulong d = HistoryDealGetTicket(i);
         if(d == 0) continue;
         bal += HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_COMMISSION) + HistoryDealGetDouble(d, DEAL_SWAP) + HistoryDealGetDouble(d, DEAL_FEE);
         if(i < first) continue;
         histJson += (hp > 0 ? "," : "") + "{\"t\":" + JInt(Utc((datetime)HistoryDealGetInteger(d, DEAL_TIME))) + ",\"balance\":" + JNum(bal, 2) + "}";
         hp++;
      }
      histJson += "]";
   }
   return j + "]";
}

//+------------------------------------------------------------------+
//| sending                                                          |
//+------------------------------------------------------------------+
bool Post(const string json, string &reply)
{
   char data[], res[];
   string resHeaders;
   int n = StringToCharArray(json, data, 0, WHOLE_ARRAY, CP_UTF8);
   if(n > 0) ArrayResize(data, n - 1);                     // drop the trailing \0
   string headers = "Content-Type: application/json\r\nAuthorization: Bearer " + InpApiKey + "\r\n";
   ResetLastError();
   int code = WebRequest("POST", g_url, headers, 8000, data, res, resHeaders);
   reply = CharArrayToString(res, 0, WHOLE_ARRAY, CP_UTF8);
   if(code == -1)
   {
      int e = GetLastError();
      if(e == 4014 && !g_urlWarned)
      {
         g_urlWarned = true;
         Alert("PortfolioReporter: add ", InpServerURL, " under Tools > Options > Expert Advisors > Allow WebRequest for listed URL");
      }
      if(TimeLocal() - g_lastErrPrint > 60) { PrintFormat("[Reporter] WebRequest failed, error %d", e); g_lastErrPrint = TimeLocal(); }
      return false;
   }
   if(code != 200)
   {
      if(TimeLocal() - g_lastErrPrint > 60) { PrintFormat("[Reporter] server answered %d: %s", code, StringSubstr(reply, 0, 200)); g_lastErrPrint = TimeLocal(); }
      return false;
   }
   return true;
}

void Push()
{
   UpdateGmtOffset();
   bool first = !GlobalVariableCheck(g_gvAck);
   datetime from = first ? TimeTradeServer() - InpBackfillDays * 86400
                         : (datetime)((long)GlobalVariableGet(g_gvAck) - 60);   // small overlap; the server ignores duplicates
   datetime newest; int cnt; string hist;
   string deals = DealsJson(from, 800, newest, cnt, hist, first);
   string body = "{\"account\":" + AccountJson() + ",\"positions\":" + PositionsJson() + ",\"orders\":" + OrdersJson()
               + ",\"deals\":" + deals + (first && hist != "" ? ",\"equity_history\":" + hist : "") + "}";
   string reply;
   if(!Post(body, reply)) return;
   g_lastPush = TimeLocal(); g_pushNow = false;
   if(cnt > 0 && newest > 0) GlobalVariableSet(g_gvAck, (double)(long)newest);
   else if(first) GlobalVariableSet(g_gvAck, (double)(long)TimeTradeServer());
   if(first) PrintFormat("[Reporter] first upload done: %d deals since %s", cnt, TimeToString(from));
   if(cnt >= 800) g_pushNow = true;                        // more history waiting: send the next batch right away
}

//+------------------------------------------------------------------+
//| events                                                           |
//+------------------------------------------------------------------+
int OnInit()
{
   ChartSetInteger(0, CHART_SHOW_GRID, false);
   if(MQLInfoInteger(MQL_TESTER)) { Print("[Reporter] does nothing in the strategy tester."); g_disabled = true; return INIT_SUCCEEDED; }
   string base = InpServerURL;
   while(StringLen(base) > 0 && StringGetCharacter(base, StringLen(base) - 1) == '/') base = StringSubstr(base, 0, StringLen(base) - 1);
   if(base == "" || InpApiKey == "") { Print("[Reporter] set ServerURL and ApiKey."); return INIT_PARAMETERS_INCORRECT; }
   g_url = base + "/api/ingest";
   string id = IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN));
   g_gvAck = "PR_ACK_" + id; g_gvDse = "PR_DSE_" + id; g_gvDseDay = "PR_DSED_" + id;
   EventSetTimer(1);
   PrintFormat("[Reporter] %s -> %s every %d s, label '%s', group '%s'", id, g_url, InpPushSeconds,
               InpLabel != "" ? InpLabel : AccountInfoString(ACCOUNT_NAME), InpGroup);
   return INIT_SUCCEEDED;
}
void OnDeinit(const int reason) { EventKillTimer(); }
void OnTimer()
{
   if(g_disabled) return;
   if(g_pushNow || TimeLocal() - g_lastPush >= MathMax(2, InpPushSeconds)) Push();
}
void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &request, const MqlTradeResult &result)
{
   if(trans.type == TRADE_TRANSACTION_DEAL_ADD || trans.type == TRADE_TRANSACTION_ORDER_ADD ||
      trans.type == TRADE_TRANSACTION_ORDER_DELETE || trans.type == TRADE_TRANSACTION_POSITION) g_pushNow = true;
}
void OnTick() {}
//+------------------------------------------------------------------+
