//+------------------------------------------------------------------+
//|                                            TwinRange_USDJPY.mq5  |
//|  TWIN RANGE - two USDJPY range breakouts side by side            |
//|                                                                  |
//|  A = SAPSAN Range6J  : range 02:40-07:40 Vantage time (100-400),|
//|                        close 20:00 (Friday 19:55)                |
//|  B = early range     : range 01:00-06:00 Vantage time,           |
//|      (influencer)      close 21:00                               |
//|                                                                  |
//|  Same rules for both (copied from SAPSAN Range6J):               |
//|   - at the range end: buy stop at range high, sell stop at low   |
//|   - stop = range size x SL multiplier from the entry (1.0 =      |
//|     other side of the range), no target                          |
//|   - first fill cancels the other order, close all at close time  |
//|   - price already beyond a side -> market order (optional)       |
//|   - restart-safe: never closes or repeats today's trade          |
//|  Each version has its own on/off switch, magic, risk multiplier  |
//|  and trade comment (A_ / B_) so results can be split.            |
//|  Times are minutes after the 17:00 US Central day start          |
//|  (= 01:00 on a Vantage NY+7 server), so they mean the same       |
//|  market hour on every broker once the time zone is set.          |
//+------------------------------------------------------------------+
#property copyright "Elyse"
#property version   "1.01"
#property description "TWIN RANGE USDJPY - A: SAPSAN Range6J (100-400) vs B: early range (01-06), each switchable"

#include <Trade\Trade.mqh>

enum ENUM_RISK_MODE { RISK_PERCENT = 0,   // % of equity
                      RISK_CASH    = 1,   // fixed cash per trade
                      RISK_LOT     = 2 }; // fixed lot
enum ENUM_TZ_MODE   { TZ_US_DST = 0,      // US summer time (Vantage, NY+7 servers)
                      TZ_EU_DST = 1,      // EU/UK summer time
                      TZ_NO_DST = 2 };    // no summer time

input group "=== Time zone ==="
input int            InpTZServerUTC   = 2;          // Server UTC offset in WINTER (Vantage 2, BrightFunded 0)
input ENUM_TZ_MODE   InpTZMode        = TZ_US_DST;  // Server summer-time rule
input bool           InpTZFailOnBad   = true;       // Live: refuse to start if settings != real server clock
input string         InpDayStartCT    = "17:00";    // Session day start (US Central)

input group "=== Version A: SAPSAN Range6J ==="
input bool           InpA_Enable      = true;       // A: enable
input int            InpA_RangeStart  = 100;        // A: range start (min after day start; 100 = 02:40 Vantage)
input int            InpA_RangeEnd    = 400;        // A: range end   (400 = 07:40 Vantage)
input int            InpA_CloseMin    = 1140;       // A: auto close  (1140 = 20:00 Vantage)
input int            InpA_FriCloseMin = 1135;       // A: Friday close (1135 = 19:55 Vantage)
input double         InpA_RiskMult    = 1.0;        // A: risk multiplier
input ulong          InpA_Magic       = 771031;     // A: magic

input group "=== Version B: early range (influencer) ==="
input bool           InpB_Enable      = true;       // B: enable
input int            InpB_RangeStart  = 0;          // B: range start (0 = 01:00 Vantage)
input int            InpB_RangeEnd    = 300;        // B: range end   (300 = 06:00 Vantage)
input int            InpB_CloseMin    = 1200;       // B: auto close  (1200 = 21:00 Vantage)
input int            InpB_FriCloseMin = 1200;       // B: Friday close
input double         InpB_RiskMult    = 1.0;        // B: risk multiplier
input ulong          InpB_Magic       = 771033;     // B: magic

input group "=== Shared rules ==="
input double         InpSLRange       = 1.0;        // Stop = range size x this, from the entry
input int            InpOffsetPts     = 0;          // Entry offset beyond the range (points)
input bool           InpMarketIfBeyond= true;       // Price already beyond a side -> market order
input int            InpMaxLateMin    = 30;         // Skip the day if orders would be placed > N min late (0 = off)

input group "=== Risk ==="
input ENUM_RISK_MODE InpRiskMode      = RISK_PERCENT; // Risk mode
input double         InpRiskPct       = 0.5;        // Risk % of equity
input double         InpRiskCash      = 100.0;      // Risk cash per trade
input double         InpFixedLot      = 0.10;       // Fixed lot
input int            InpMaxSpreadPts  = 0;          // Max spread to place orders (points, 0 = off)

input group "=== Visuals ==="
input bool           InpDraw          = true;       // Draw ranges and trades
input bool           InpPanel         = true;       // Show the comparison panel
input color          InpColA          = clrDodgerBlue;
input color          InpColB          = clrOrange;

//+------------------------------------------------------------------+
//| time zone (server -> UTC -> US Central)                          |
//+------------------------------------------------------------------+
int      g_dayStartMin = 1020;
string   g_sym;

datetime MakeDate(int y, int m, int d)
{
   MqlDateTime s; ZeroMemory(s); s.year = y; s.mon = m; s.day = d;
   return StructToTime(s);
}
int DowOf(datetime t) { MqlDateTime s; TimeToStruct(t, s); return s.day_of_week; }
int YearOf(datetime t) { MqlDateTime s; TimeToStruct(t, s); return s.year; }

datetime NthSunday(int y, int m, int n)          // 00:00 of the n-th Sunday
{
   datetime d1 = MakeDate(y, m, 1);
   int first = 1 + (7 - DowOf(d1)) % 7;
   return MakeDate(y, m, first + 7 * (n - 1));
}
datetime LastSunday(int y, int m)
{
   datetime nxt  = (m == 12) ? MakeDate(y + 1, 1, 1) : MakeDate(y, m + 1, 1);
   datetime last = nxt - 86400;
   return last - DowOf(last) * 86400;
}
bool UsDstUTC(datetime utc)                       // 2nd Sun Mar 08:00 UTC .. 1st Sun Nov 06:00 UTC
{
   int y = YearOf(utc);
   datetime a = NthSunday(y, 3, 2) + 8 * 3600, b = NthSunday(y, 11, 1) + 6 * 3600;
   return (utc >= a && utc < b);
}
bool EuDstUTC(datetime utc)                       // last Sun Mar 01:00 UTC .. last Sun Oct 01:00 UTC
{
   int y = YearOf(utc);
   datetime a = LastSunday(y, 3) + 3600, b = LastSunday(y, 10) + 3600;
   return (utc >= a && utc < b);
}
int ServerOffsetSec(datetime srv)
{
   datetime approx = (datetime)((long)srv - (long)InpTZServerUTC * 3600);
   int dst = 0;
   if(InpTZMode == TZ_US_DST && UsDstUTC(approx)) dst = 1;
   if(InpTZMode == TZ_EU_DST && EuDstUTC(approx)) dst = 1;
   return (InpTZServerUTC + dst) * 3600;
}
datetime ServerToCT(datetime srv)
{
   datetime utc = (datetime)((long)srv - ServerOffsetSec(srv));
   return (datetime)((long)utc - 6 * 3600 + (UsDstUTC(utc) ? 3600 : 0));
}
int  CTMinutes(datetime srv) { return (int)(((long)ServerToCT(srv) % 86400) / 60); }

bool ParseHHMM(string s, int &mins)
{
   string p[];
   if(StringSplit(s, ':', p) != 2) return false;
   int h = (int)StringToInteger(p[0]), m = (int)StringToInteger(p[1]);
   if(h < 0 || h > 23 || m < 0 || m > 59) return false;
   mins = h * 60 + m;
   return true;
}

//+------------------------------------------------------------------+
//| shared helpers                                                   |
//+------------------------------------------------------------------+
double NormLots(double lots)
{
   double step = SymbolInfoDouble(g_sym, SYMBOL_VOLUME_STEP);
   double mn   = SymbolInfoDouble(g_sym, SYMBOL_VOLUME_MIN);
   double mx   = SymbolInfoDouble(g_sym, SYMBOL_VOLUME_MAX);
   if(step <= 0) step = 0.01;
   lots = MathFloor(lots / step + 1e-9) * step;
   if(lots < mn) return 0.0;
   if(lots > mx) lots = mx;
   return NormalizeDouble(lots, 8);
}

double LotsFor(bool buy, double entry, double sl, double mult, string name)
{
   if(InpRiskMode == RISK_LOT) return NormLots(InpFixedLot * mult);
   double money = (InpRiskMode == RISK_PERCENT) ? AccountInfoDouble(ACCOUNT_EQUITY) * InpRiskPct / 100.0 : InpRiskCash;
   money *= mult;
   double loss1 = 0;
   if(!OrderCalcProfit(buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, g_sym, 1.0, entry, sl, loss1)) return 0.0;
   loss1 = MathAbs(loss1);
   if(loss1 <= 0) return 0.0;
   double lots = NormLots(money / loss1);
   if(lots <= 0) PrintFormat("[%s] risk too small for the minimum lot - skipped", name);
   return lots;
}

bool MarginOK(bool buy, double lots, double price, string name)
{
   double m = 0;
   if(!OrderCalcMargin(buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, g_sym, lots, price, m)) return true;
   if(m <= AccountInfoDouble(ACCOUNT_MARGIN_FREE)) return true;
   PrintFormat("[%s] not enough free margin (%.2f needed) - skipped", name, m);
   return false;
}

bool SpreadOK()
{
   if(InpMaxSpreadPts <= 0) return true;
   return (SymbolInfoInteger(g_sym, SYMBOL_SPREAD) <= InpMaxSpreadPts);
}

//+------------------------------------------------------------------+
//| one range version                                                |
//+------------------------------------------------------------------+
class CRangeVersion
{
public:
   string  m_name, m_tag;
   bool    m_enabled;
   ulong   m_magic;
   int     m_rs, m_re, m_close, m_friClose;
   double  m_mult;
   color   m_col;
   CTrade  m_trade;
   long    m_day;
   bool    m_placed, m_closed;
   double  m_hi, m_lo;
   string  m_status;
   // stats
   int     m_n, m_wins;
   double  m_pl, m_gw, m_gl;

   int  SessMin(datetime srv) { return (CTMinutes(srv) - g_dayStartMin + 1440) % 1440; }
   long SessDay(datetime srv) { return ((long)ServerToCT(srv) - (long)g_dayStartMin * 60 + 86400) / 86400; }

   bool Init(string name, string tag, bool en, ulong magic, int rs, int re, int cl, int fcl, double mult, color col)
   {
      m_name = name; m_tag = tag; m_enabled = en; m_magic = magic;
      m_rs = rs; m_re = re; m_close = cl; m_friClose = fcl; m_mult = mult; m_col = col;
      m_day = -1; m_placed = false; m_closed = false; m_hi = 0; m_lo = 0; m_status = en ? "waiting" : "OFF";
      m_n = 0; m_wins = 0; m_pl = 0; m_gw = 0; m_gl = 0;
      m_trade.SetExpertMagicNumber(m_magic);
      m_trade.SetTypeFillingBySymbol(g_sym);
      m_trade.SetDeviationInPoints(30);
      if(!m_enabled) return true;
      if(!(m_rs >= 0 && m_rs < m_re && m_re < m_close && m_close < 1440))
      { PrintFormat("[%s] minutes must be in order: range start < range end < close < 1440", m_name); return false; }
      if(!(m_friClose > m_re && m_friClose <= m_close))
      { PrintFormat("[%s] Friday close must be after the range end and not after the normal close", m_name); return false; }
      if(m_mult <= 0) { PrintFormat("[%s] risk multiplier must be > 0", m_name); return false; }
      return true;
   }

   int CountPositions()
   {
      int c = 0;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong tk = PositionGetTicket(i); if(tk == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) == g_sym && (ulong)PositionGetInteger(POSITION_MAGIC) == m_magic) c++;
      }
      return c;
   }
   int CountPending()
   {
      int c = 0;
      for(int i = OrdersTotal() - 1; i >= 0; i--)
      {
         ulong tk = OrderGetTicket(i); if(tk == 0) continue;
         if(OrderGetString(ORDER_SYMBOL) == g_sym && (ulong)OrderGetInteger(ORDER_MAGIC) == m_magic) c++;
      }
      return c;
   }
   bool HasActive() { return CountPositions() > 0 || CountPending() > 0; }

   void DeletePending()
   {
      for(int i = OrdersTotal() - 1; i >= 0; i--)
      {
         ulong tk = OrderGetTicket(i); if(tk == 0) continue;
         if(OrderGetString(ORDER_SYMBOL) == g_sym && (ulong)OrderGetInteger(ORDER_MAGIC) == m_magic) m_trade.OrderDelete(tk);
      }
   }
   void CloseAll(string why)
   {
      DeletePending();
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong tk = PositionGetTicket(i); if(tk == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) != g_sym || (ulong)PositionGetInteger(POSITION_MAGIC) != m_magic) continue;
         if(m_trade.PositionClose(tk)) PrintFormat("[%s] closed: %s", m_name, why);
         else PrintFormat("[%s] close (%s) FAILED #%I64u retcode=%u", m_name, why, tk, m_trade.ResultRetcode());
      }
   }
   // only what belongs to an EARLIER session: a restart never closes today's trade
   void CloseStale(long curDay)
   {
      for(int i = OrdersTotal() - 1; i >= 0; i--)
      {
         ulong tk = OrderGetTicket(i); if(tk == 0) continue;
         if(OrderGetString(ORDER_SYMBOL) != g_sym || (ulong)OrderGetInteger(ORDER_MAGIC) != m_magic) continue;
         if(SessDay((datetime)OrderGetInteger(ORDER_TIME_SETUP)) >= curDay) continue;
         m_trade.OrderDelete(tk);
      }
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong tk = PositionGetTicket(i); if(tk == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) != g_sym || (ulong)PositionGetInteger(POSITION_MAGIC) != m_magic) continue;
         if(SessDay((datetime)PositionGetInteger(POSITION_TIME)) >= curDay) continue;
         if(m_trade.PositionClose(tk)) PrintFormat("[%s] closed: left over from an earlier session", m_name);
      }
   }
   void OnFill(bool isBuy)                                   // OCO
   {
      for(int i = OrdersTotal() - 1; i >= 0; i--)
      {
         ulong tk = OrderGetTicket(i); if(tk == 0) continue;
         if(OrderGetString(ORDER_SYMBOL) != g_sym || (ulong)OrderGetInteger(ORDER_MAGIC) != m_magic) continue;
         long ty = OrderGetInteger(ORDER_TYPE);
         if((isBuy && ty == ORDER_TYPE_SELL_STOP) || (!isBuy && ty == ORDER_TYPE_BUY_STOP)) m_trade.OrderDelete(tk);
      }
   }

   string RComment(double lots, double e, double sl)
   {
      double loss = 0;
      bool buy = (sl < e);
      OrderCalcProfit(buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, g_sym, lots, e, sl, loss);
      return m_tag + " r=" + DoubleToString(MathAbs(loss), 2);
   }

   void OpenMarket(bool buy, double sl)
   {
      double px = buy ? SymbolInfoDouble(g_sym, SYMBOL_ASK) : SymbolInfoDouble(g_sym, SYMBOL_BID);
      double lots = LotsFor(buy, px, sl, m_mult, m_name);
      if(lots <= 0 || !MarginOK(buy, lots, px, m_name)) return;
      bool ok = buy ? m_trade.Buy(lots, g_sym, 0, sl, 0, RComment(lots, px, sl))
                    : m_trade.Sell(lots, g_sym, 0, sl, 0, RComment(lots, px, sl));
      if(ok) PrintFormat("[%s] %s at market (price already beyond the range): %.2f lots SL %s", m_name, buy ? "BUY" : "SELL",
                         lots, DoubleToString(sl, (int)SymbolInfoInteger(g_sym, SYMBOL_DIGITS)));
      else PrintFormat("[%s] market order failed retcode=%u", m_name, m_trade.ResultRetcode());
   }

   void Place(datetime now, int sm)
   {
      datetime sessStart = (datetime)((long)now - (long)sm * 60 - (long)now % 60);
      datetime from = (datetime)((long)sessStart + (long)m_rs * 60);
      datetime to   = (datetime)((long)sessStart + (long)m_re * 60 - 1);
      MqlRates r[];
      int n = CopyRates(g_sym, PERIOD_M5, from, to, r);
      int need = MathMax(6, (m_re - m_rs) / 10);
      if(n < need) { PrintFormat("[%s] no trade: only %d M5 bars in the range window", m_name, n); m_status = "no data"; return; }
      double hi = r[0].high, lo = r[0].low;
      for(int i = 1; i < n; i++) { if(r[i].high > hi) hi = r[i].high; if(r[i].low < lo) lo = r[i].low; }
      m_hi = hi; m_lo = lo;
      double size = hi - lo;
      if(size <= 0.0) return;
      if(InpDraw) DrawRange(from, to, hi, lo);

      double ask = SymbolInfoDouble(g_sym, SYMBOL_ASK), bid = SymbolInfoDouble(g_sym, SYMBOL_BID);
      if(ask <= 0.0 || bid <= 0.0) return;
      if(!SpreadOK()) { PrintFormat("[%s] spread too wide - no orders today", m_name); m_status = "spread"; return; }
      int    dg   = (int)SymbolInfoInteger(g_sym, SYMBOL_DIGITS);
      double pt   = SymbolInfoDouble(g_sym, SYMBOL_POINT);
      double minD = (double)SymbolInfoInteger(g_sym, SYMBOL_TRADE_STOPS_LEVEL) * pt;
      double off  = InpOffsetPts * pt, slD = size * InpSLRange;
      double buyE = NormalizeDouble(hi + off, dg), sellE = NormalizeDouble(lo - off, dg);
      double buySL = NormalizeDouble(buyE - slD, dg), sellSL = NormalizeDouble(sellE + slD, dg);
      bool   up = (ask >= buyE), dn = (bid <= sellE);
      PrintFormat("[%s] range %s - %s (%.0f pts)", m_name, DoubleToString(lo, dg), DoubleToString(hi, dg), size / pt);

      if(up && !dn)
      {
         if(InpMarketIfBeyond && buySL < bid - minD) OpenMarket(true, buySL);
      }
      else if(!up && buyE > ask + minD)
      {
         double lots = LotsFor(true, buyE, buySL, m_mult, m_name);
         if(lots > 0.0 && MarginOK(true, lots, buyE, m_name))
         {
            if(!m_trade.BuyStop(lots, buyE, g_sym, buySL, 0.0, ORDER_TIME_GTC, 0, RComment(lots, buyE, buySL)))
               PrintFormat("[%s] buy stop failed retcode=%u", m_name, m_trade.ResultRetcode());
         }
      }
      if(dn && !up)
      {
         if(InpMarketIfBeyond && sellSL > ask + minD) OpenMarket(false, sellSL);
      }
      else if(!dn && sellE < bid - minD)
      {
         double lots = LotsFor(false, sellE, sellSL, m_mult, m_name);
         if(lots > 0.0 && MarginOK(false, lots, sellE, m_name))
         {
            if(!m_trade.SellStop(lots, sellE, g_sym, sellSL, 0.0, ORDER_TIME_GTC, 0, RComment(lots, sellE, sellSL)))
               PrintFormat("[%s] sell stop failed retcode=%u", m_name, m_trade.ResultRetcode());
         }
      }
   }

   void Process()
   {
      if(!m_enabled) { m_status = "OFF"; return; }
      datetime now = TimeCurrent();
      long sd = SessDay(now);
      int  sm = SessMin(now);
      if(sd != m_day)
      {
         CloseStale(sd);
         m_day = sd; m_placed = false; m_closed = false; m_hi = 0.0; m_lo = 0.0;
      }
      if(CountPositions() > 0 && CountPending() > 0)          // OCO safety net
      {
         for(int i = PositionsTotal() - 1; i >= 0; i--)
         {
            ulong tk = PositionGetTicket(i); if(tk == 0) continue;
            if(PositionGetString(POSITION_SYMBOL) == g_sym && (ulong)PositionGetInteger(POSITION_MAGIC) == m_magic)
            { OnFill(PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY); break; }
         }
      }
      if(CountPositions() > 0)    m_status = "IN TRADE";
      else if(CountPending() > 0) m_status = "orders resting";
      else if(m_closed)           m_status = "day closed";
      else                        m_status = (sm < m_re) ? "building range" : "waiting";

      // Friday closes a few minutes early (US-holiday Fridays end early)
      MqlDateTime ct; TimeToStruct(ServerToCT(now), ct);
      int closeMin = (ct.day_of_week == 5) ? m_friClose : m_close;
      if(!m_closed && sm >= closeMin) { m_closed = true; CloseAll(ct.day_of_week == 5 ? "Friday auto close" : "auto close"); return; }
      if(!m_placed && !m_closed && sm >= m_re)
      {
         m_placed = true;
         if(HasActive())
            PrintFormat("[%s] today's orders / trade already exist (restart) - managing them", m_name);
         else if(InpMaxLateMin > 0 && sm > m_re + InpMaxLateMin)
            PrintFormat("[%s] missed today's order time by %d min - no trade today", m_name, sm - m_re);
         else Place(now, sm);
      }
   }

   void DrawRange(datetime from, datetime to, double hi, double lo)
   {
      string n = "TR_" + m_tag + TimeToString(from, TIME_DATE);
      ObjectDelete(0, n);
      ObjectCreate(0, n, OBJ_RECTANGLE, 0, from, hi, to, lo);
      ObjectSetInteger(0, n, OBJPROP_COLOR, m_col);
      ObjectSetInteger(0, n, OBJPROP_STYLE, STYLE_DOT);
      ObjectSetInteger(0, n, OBJPROP_FILL, false);
      ObjectSetInteger(0, n, OBJPROP_BACK, true);
      ObjectSetString(0, n, OBJPROP_TOOLTIP, m_name + " range");
   }

   void AddDeal(double pl)
   {
      m_n++; m_pl += pl;
      if(pl > 0) { m_wins++; m_gw += pl; } else m_gl += -pl;
   }

   string PanelLine()
   {
      double pf = (m_gl > 0) ? m_gw / m_gl : 0.0;
      string pfs = (m_gl > 0) ? DoubleToString(pf, 2) : "-";
      double wr = (m_n > 0) ? 100.0 * m_wins / m_n : 0.0;
      int dg = (int)SymbolInfoInteger(g_sym, SYMBOL_DIGITS);
      string rng = (m_hi > 0) ? DoubleToString(m_lo, dg) + " - " + DoubleToString(m_hi, dg) : "-";
      return StringFormat("%s  [%s]\n   range today: %s\n   trades %d | win %.0f%% | PF %s | P/L %s\n",
                          m_name, m_status, rng, m_n, wr, pfs, DoubleToString(m_pl, 2));
   }
};

CRangeVersion A, B;
datetime g_inTime[2];
double   g_inPrice[2];
datetime g_lastPanel = 0;

//+------------------------------------------------------------------+
bool CheckTZ()
{
   if(MQLInfoInteger(MQL_TESTER)) return true;
   long live = (long)MathRound(((double)TimeTradeServer() - (double)TimeGMT()) / 3600.0);
   long cfg  = ServerOffsetSec(TimeCurrent()) / 3600;
   PrintFormat("[TZ] live server clock = UTC%+d, settings give UTC%+d", (int)live, (int)cfg);
   if(live == cfg) return true;
   PrintFormat("[TZ] *** MISMATCH *** set InpTZServerUTC / InpTZMode so the settings give UTC%+d now.", (int)live);
   return !InpTZFailOnBad;
}

void LoadHistory()
{
   if(!HistorySelect(0, TimeCurrent() + 60)) return;
   for(int i = 0; i < HistoryDealsTotal(); i++)
   {
      ulong d = HistoryDealGetTicket(i); if(d == 0) continue;
      if(HistoryDealGetString(d, DEAL_SYMBOL) != g_sym) continue;
      long en = HistoryDealGetInteger(d, DEAL_ENTRY);
      if(en != DEAL_ENTRY_OUT && en != DEAL_ENTRY_OUT_BY) continue;
      ulong mg = (ulong)HistoryDealGetInteger(d, DEAL_MAGIC);
      double pl = HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_SWAP) + HistoryDealGetDouble(d, DEAL_COMMISSION);
      if(mg == InpA_Magic) A.AddDeal(pl);
      if(mg == InpB_Magic) B.AddDeal(pl);
   }
}

int OnInit()
{
   ChartSetInteger(0, CHART_SHOW_GRID, false);
   g_sym = _Symbol;
   if(StringFind(g_sym, "JPY") < 0) Print("TwinRange: WARNING - attach this EA to the USDJPY chart.");
   if(!ParseHHMM(InpDayStartCT, g_dayStartMin)) { Print("TwinRange: invalid day start (HH:MM)"); return INIT_PARAMETERS_INCORRECT; }
   if(InpSLRange <= 0 || InpOffsetPts < 0 || InpMaxLateMin < 0) return INIT_PARAMETERS_INCORRECT;
   if(InpA_Enable && InpB_Enable && InpA_Magic == InpB_Magic) { Print("TwinRange: A and B need different magic numbers"); return INIT_PARAMETERS_INCORRECT; }
   if(!A.Init("A  SAPSAN Range6J", "A_", InpA_Enable, InpA_Magic, InpA_RangeStart, InpA_RangeEnd, InpA_CloseMin, InpA_FriCloseMin, InpA_RiskMult, InpColA))
      return INIT_PARAMETERS_INCORRECT;
   if(!B.Init("B  Early range", "B_", InpB_Enable, InpB_Magic, InpB_RangeStart, InpB_RangeEnd, InpB_CloseMin, InpB_FriCloseMin, InpB_RiskMult, InpColB))
      return INIT_PARAMETERS_INCORRECT;
   if(!CheckTZ()) return INIT_FAILED;
   LoadHistory();
   PrintFormat("TwinRange 1.01 | %s | A %s (%d-%d, close %d) | B %s (%d-%d, close %d) | risk %s",
               g_sym, InpA_Enable ? "ON" : "OFF", InpA_RangeStart, InpA_RangeEnd, InpA_CloseMin,
               InpB_Enable ? "ON" : "OFF", InpB_RangeStart, InpB_RangeEnd, InpB_CloseMin,
               InpRiskMode == RISK_PERCENT ? DoubleToString(InpRiskPct, 2) + "%" :
               InpRiskMode == RISK_CASH ? DoubleToString(InpRiskCash, 2) + " cash" : DoubleToString(InpFixedLot, 2) + " lot");
   g_inTime[0] = g_inTime[1] = 0;
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   Comment("");
   if(reason != REASON_CHARTCHANGE && !MQLInfoInteger(MQL_TESTER)) ObjectsDeleteAll(0, "TR_");
}

void OnTick()
{
   A.Process();
   B.Process();
   if(InpPanel && TimeCurrent() - g_lastPanel >= 1)
   {
      g_lastPanel = TimeCurrent();
      Comment("TWIN RANGE  USDJPY\n\n" + A.PanelLine() + "\n" + B.PanelLine());
   }
}

void OnTradeTransaction(const MqlTradeTransaction &tr, const MqlTradeRequest &rq, const MqlTradeResult &res)
{
   if(tr.type != TRADE_TRANSACTION_DEAL_ADD) return;
   if(!HistoryDealSelect(tr.deal)) return;
   if(HistoryDealGetString(tr.deal, DEAL_SYMBOL) != g_sym) return;
   ulong mg = (ulong)HistoryDealGetInteger(tr.deal, DEAL_MAGIC);
   int k = (mg == InpA_Magic) ? 0 : (mg == InpB_Magic ? 1 : -1);
   if(k < 0) return;
   long   en = HistoryDealGetInteger(tr.deal, DEAL_ENTRY);
   long   ty = HistoryDealGetInteger(tr.deal, DEAL_TYPE);
   double px = HistoryDealGetDouble(tr.deal, DEAL_PRICE);
   datetime tm = (datetime)HistoryDealGetInteger(tr.deal, DEAL_TIME);
   color  vc = (k == 0) ? InpColA : InpColB;
   string n  = "TR_deal_" + IntegerToString((long)tr.deal);
   if(en == DEAL_ENTRY_IN)
   {
      if(k == 0) A.OnFill(ty == DEAL_TYPE_BUY); else B.OnFill(ty == DEAL_TYPE_BUY);   // OCO
      if(InpDraw)
      {
         ObjectCreate(0, n, OBJ_ARROW, 0, tm, px);
         ObjectSetInteger(0, n, OBJPROP_ARROWCODE, ty == DEAL_TYPE_BUY ? 233 : 234);
         ObjectSetInteger(0, n, OBJPROP_COLOR, vc);
         ObjectSetInteger(0, n, OBJPROP_ANCHOR, ty == DEAL_TYPE_BUY ? ANCHOR_TOP : ANCHOR_BOTTOM);
      }
      g_inTime[k] = tm; g_inPrice[k] = px;
   }
   else if(en == DEAL_ENTRY_OUT || en == DEAL_ENTRY_OUT_BY)
   {
      double pl = HistoryDealGetDouble(tr.deal, DEAL_PROFIT) + HistoryDealGetDouble(tr.deal, DEAL_SWAP)
                  + HistoryDealGetDouble(tr.deal, DEAL_COMMISSION);
      if(k == 0) A.AddDeal(pl); else B.AddDeal(pl);
      if(InpDraw)
      {
         color c = (pl >= 0) ? clrLimeGreen : clrRed;
         ObjectCreate(0, n, OBJ_ARROW, 0, tm, px);
         ObjectSetInteger(0, n, OBJPROP_ARROWCODE, 251);
         ObjectSetInteger(0, n, OBJPROP_COLOR, c);
         if(g_inTime[k] > 0)
         {
            string l = n + "_path";
            ObjectCreate(0, l, OBJ_TREND, 0, g_inTime[k], g_inPrice[k], tm, px);
            ObjectSetInteger(0, l, OBJPROP_COLOR, c);
            ObjectSetInteger(0, l, OBJPROP_STYLE, STYLE_DOT);
            ObjectSetInteger(0, l, OBJPROP_RAY_RIGHT, false);
         }
      }
      g_inTime[k] = 0;
   }
}
//+------------------------------------------------------------------+
