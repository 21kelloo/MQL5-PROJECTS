//+------------------------------------------------------------------+
//|                                                     FlashORB.mq5 |
//|  "Flash Trigger ORB", fixed version                              |
//|                                                                  |
//|  1 Range = high/low of the 9:30 NY candle (DST-correct, via the  |
//|    server-NY offset; Vantage-type servers are NY+7 all year)     |
//|  2 First closed bar above range high -> BUY at next bar open,    |
//|    SL = range low.  Below range low -> SELL, SL = range high.    |
//|  3 TP = signal close +/- RR x (signal close - SL)  (as original) |
//|  4 One trade per day, no new entries after the flat time         |
//|  5 Flat at 16:00 NY (fixes the original EOD that never fired)    |
//+------------------------------------------------------------------+
#property copyright "Elyse"
#property version   "1.00"
#property description "FLASH ORB - 9:30 NY candle breakout, DST-correct, flat 16:00 NY"

#include <Trade\Trade.mqh>
CTrade trade;

enum ENUM_RISK_MODE { RISK_PERCENT = 0,  // % of equity
                      RISK_CASH    = 1,  // fixed cash per trade
                      RISK_LOT     = 2 };// fixed lot

input group "=== Range candle ==="
input ENUM_TIMEFRAMES InpTF         = PERIOD_M15; // Range / signal timeframe
input int             InpNYHour     = 9;          // Range candle hour (NY time)
input int             InpNYMinute   = 30;         // Range candle minute (NY time)
input int             InpServerNY   = 7;          // Server time minus NY time (hours)

input group "=== Trade ==="
input double          InpRR         = 3.0;        // Risk:Reward
input int             InpFlatNYHour = 16;         // Flat + stop entries at (NY hour)
input int             InpFlatNYMin  = 0;          // Flat + stop entries at (NY minute)
input bool            InpLongs      = true;       // Allow longs
input bool            InpShorts     = true;       // Allow shorts
input bool            InpTradeMon   = true;
input bool            InpTradeTue   = true;
input bool            InpTradeWed   = true;
input bool            InpTradeThu   = true;
input bool            InpTradeFri   = true;

input group "=== Risk ==="
input ENUM_RISK_MODE  InpRiskMode   = RISK_PERCENT; // Risk mode
input double          InpRiskPct    = 0.5;        // Risk % of equity
input double          InpRiskCash   = 100.0;      // Risk cash per trade
input double          InpFixedLot   = 0.10;       // Fixed lot
input int             InpMaxSpreadPts = 0;        // Max spread in points (0 = off)
input ulong           InpMagic      = 930160;     // Magic number

input group "=== Visuals ==="
input bool            InpDraw       = true;       // Draw range, entries, exits
input color           InpColHigh    = clrLimeGreen;
input color           InpColLow     = clrOrangeRed;

//--- state
datetime g_day        = 0;     // current NY trading day (server midnight of NY date)
bool     g_rangeOK    = false;
bool     g_traded     = false;
double   g_hi = 0, g_lo = 0;
datetime g_rangeTime  = 0;
datetime g_lastBar    = 0;
int      g_rangeM, g_flatM;
datetime g_inTime     = 0;
double   g_inPrice    = 0;

//+------------------------------------------------------------------+
datetime NYTime(datetime server) { return (datetime)((long)server - (long)InpServerNY * 3600); }
int      MinOfDay(datetime t)    { return (int)(((long)t % 86400) / 60); }
datetime DayOf(datetime t)       { return (datetime)((long)t - ((long)t % 86400)); }

bool DayAllowed(datetime ny)
  {
   MqlDateTime s; TimeToStruct(ny, s);
   switch(s.day_of_week)
     {
      case 1: return InpTradeMon;
      case 2: return InpTradeTue;
      case 3: return InpTradeWed;
      case 4: return InpTradeThu;
      case 5: return InpTradeFri;
     }
   return false;
  }

//+------------------------------------------------------------------+
int OnInit()
  {
   ChartSetInteger(0, CHART_SHOW_GRID, false);
   if(InpNYHour < 0 || InpNYHour > 23 || InpNYMinute < 0 || InpNYMinute > 59 || InpRR <= 0)
      return INIT_PARAMETERS_INCORRECT;
   int tfMin = PeriodSeconds(InpTF) / 60;
   if(tfMin <= 0 || (InpNYHour * 60 + InpNYMinute) % tfMin != 0)
     {
      Print("FlashORB: the range candle time must sit on a ", tfMin, "-minute boundary");
      return INIT_PARAMETERS_INCORRECT;
     }
   g_rangeM = InpNYHour * 60 + InpNYMinute;
   g_flatM  = InpFlatNYHour * 60 + InpFlatNYMin;
   if(g_flatM <= g_rangeM + tfMin)
     {
      Print("FlashORB: flat time must be after the range candle closes");
      return INIT_PARAMETERS_INCORRECT;
     }
   trade.SetExpertMagicNumber(InpMagic);
   trade.SetTypeFillingBySymbol(_Symbol);
   trade.SetDeviationInPoints(30);
   Print("FlashORB 1.0 | ", _Symbol, " ", EnumToString(InpTF), " | range candle ",
         StringFormat("%02d:%02d", InpNYHour, InpNYMinute), " NY (server ", StringFormat("%+d", InpServerNY),
         "h) | RR ", DoubleToString(InpRR, 2), " | flat ", StringFormat("%02d:%02d", InpFlatNYHour, InpFlatNYMin), " NY");
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   if(reason != REASON_CHARTCHANGE && !MQLInfoInteger(MQL_TESTER))
      ObjectsDeleteAll(0, "FO_");
  }

//+------------------------------------------------------------------+
bool HavePosition()
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) == _Symbol && (ulong)PositionGetInteger(POSITION_MAGIC) == InpMagic)
         return true;
     }
   return false;
  }

void CloseAll()
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) == _Symbol && (ulong)PositionGetInteger(POSITION_MAGIC) == InpMagic)
         trade.PositionClose(t);
     }
  }

double NormLots(double lots)
  {
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double mn   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double mx   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   if(step <= 0) step = 0.01;
   lots = MathFloor(lots / step + 1e-9) * step;
   if(lots < mn) return 0.0;
   if(lots > mx) lots = mx;
   return NormalizeDouble(lots, 8);
  }

double LotsFor(int dir, double entry, double sl)
  {
   if(InpRiskMode == RISK_LOT) return NormLots(InpFixedLot);
   double money = (InpRiskMode == RISK_PERCENT) ? AccountInfoDouble(ACCOUNT_EQUITY) * InpRiskPct / 100.0 : InpRiskCash;
   double loss1 = 0;
   if(!OrderCalcProfit(dir == 1 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, 1.0, entry, sl, loss1)) return 0.0;
   loss1 = MathAbs(loss1);
   if(loss1 <= 0) return 0.0;
   double lots = NormLots(money / loss1);
   if(lots <= 0) Print("FlashORB: risk too small for min lot, trade skipped");
   return lots;
  }

//+------------------------------------------------------------------+
void OnTick()
  {
   datetime now = TimeCurrent();
   datetime ny  = NYTime(now);
   datetime nyDay = DayOf(ny);
   int nyM = MinOfDay(ny);

   if(nyDay != g_day)
     {
      g_day = nyDay; g_rangeOK = false; g_traded = false;
     }

   // flat time
   if(nyM >= g_flatM)
     {
      if(HavePosition()) CloseAll();
      return;
     }

   datetime bt = iTime(_Symbol, InpTF, 0);
   if(bt == 0 || bt == g_lastBar) return;
   g_lastBar = bt;

   // the bar that just closed
   MqlRates r[];
   ArraySetAsSeries(r, true);
   if(CopyRates(_Symbol, InpTF, 1, 1, r) < 1) return;
   datetime cNY = NYTime(r[0].time);
   if(DayOf(cNY) != g_day) return;
   int cM = MinOfDay(cNY);

   // 1 range candle just closed
   if(!g_rangeOK)
     {
      if(cM == g_rangeM && DayAllowed(cNY))
        {
         g_hi = r[0].high; g_lo = r[0].low; g_rangeOK = true; g_rangeTime = r[0].time;
         if(InpDraw) DrawRange();
        }
      return;
     }
   if(g_traded || HavePosition() || cM < g_rangeM) return;

   // 2 breakout close -> market order now (= next bar open)
   int dir = 0;
   if(r[0].close > g_hi && InpLongs)  dir = 1;
   if(r[0].close < g_lo && InpShorts) dir = -1;
   if(dir == 0) return;

   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   if(InpMaxSpreadPts > 0 && (ask - bid) / _Point > InpMaxSpreadPts) return;   // retry next bar
   int dg = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   double sl = NormalizeDouble(dir == 1 ? g_lo : g_hi, dg);
   double dist = (dir == 1) ? r[0].close - sl : sl - r[0].close;
   double tp = NormalizeDouble(r[0].close + dir * InpRR * dist, dg);
   g_traded = true;                                   // one attempt per day
   if(dist <= 0) return;
   if((dir == 1 && bid <= sl) || (dir == -1 && ask >= sl)) return;           // gapped through stop
   double lots = LotsFor(dir, dir == 1 ? ask : bid, sl);
   if(lots <= 0) return;
   bool ok = (dir == 1) ? trade.Buy(lots, _Symbol, 0, sl, tp, "FlashORB L")
                        : trade.Sell(lots, _Symbol, 0, sl, tp, "FlashORB S");
   if(!ok) Print("FlashORB: order failed ", trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());
  }

//+------------------------------------------------------------------+
//| visuals                                                          |
//+------------------------------------------------------------------+
void DrawRange()
  {
   string tag = "FO_" + TimeToString(g_rangeTime, TIME_DATE);
   datetime t2 = g_rangeTime + (datetime)(6 * PeriodSeconds(InpTF));
   string n = tag + "_hi";
   ObjectCreate(0, n, OBJ_TREND, 0, g_rangeTime, g_hi, t2, g_hi);
   ObjectSetInteger(0, n, OBJPROP_COLOR, InpColHigh);
   ObjectSetInteger(0, n, OBJPROP_WIDTH, 2);
   ObjectSetInteger(0, n, OBJPROP_RAY_RIGHT, false);
   n = tag + "_lo";
   ObjectCreate(0, n, OBJ_TREND, 0, g_rangeTime, g_lo, t2, g_lo);
   ObjectSetInteger(0, n, OBJPROP_COLOR, InpColLow);
   ObjectSetInteger(0, n, OBJPROP_WIDTH, 2);
   ObjectSetInteger(0, n, OBJPROP_RAY_RIGHT, false);
  }

void OnTradeTransaction(const MqlTradeTransaction &tr, const MqlTradeRequest &rq, const MqlTradeResult &res)
  {
   if(!InpDraw || tr.type != TRADE_TRANSACTION_DEAL_ADD) return;
   if(!HistoryDealSelect(tr.deal)) return;
   if((ulong)HistoryDealGetInteger(tr.deal, DEAL_MAGIC) != InpMagic) return;
   if(HistoryDealGetString(tr.deal, DEAL_SYMBOL) != _Symbol) return;
   long     entry = HistoryDealGetInteger(tr.deal, DEAL_ENTRY);
   long     type  = HistoryDealGetInteger(tr.deal, DEAL_TYPE);
   double   px    = HistoryDealGetDouble(tr.deal, DEAL_PRICE);
   datetime tm    = (datetime)HistoryDealGetInteger(tr.deal, DEAL_TIME);
   string   n     = "FO_deal_" + IntegerToString((long)tr.deal);
   if(entry == DEAL_ENTRY_IN)
     {
      ObjectCreate(0, n, OBJ_ARROW, 0, tm, px);
      ObjectSetInteger(0, n, OBJPROP_ARROWCODE, type == DEAL_TYPE_BUY ? 233 : 234);
      ObjectSetInteger(0, n, OBJPROP_COLOR, type == DEAL_TYPE_BUY ? clrDodgerBlue : clrOrangeRed);
      ObjectSetInteger(0, n, OBJPROP_ANCHOR, type == DEAL_TYPE_BUY ? ANCHOR_TOP : ANCHOR_BOTTOM);
      g_inTime = tm; g_inPrice = px;
     }
   else if(entry == DEAL_ENTRY_OUT || entry == DEAL_ENTRY_OUT_BY)
     {
      double pl = HistoryDealGetDouble(tr.deal, DEAL_PROFIT) + HistoryDealGetDouble(tr.deal, DEAL_SWAP)
                  + HistoryDealGetDouble(tr.deal, DEAL_COMMISSION);
      color c = (pl >= 0) ? clrLimeGreen : clrRed;
      ObjectCreate(0, n, OBJ_ARROW, 0, tm, px);
      ObjectSetInteger(0, n, OBJPROP_ARROWCODE, 251);
      ObjectSetInteger(0, n, OBJPROP_COLOR, c);
      if(g_inTime > 0)
        {
         string l = n + "_path";
         ObjectCreate(0, l, OBJ_TREND, 0, g_inTime, g_inPrice, tm, px);
         ObjectSetInteger(0, l, OBJPROP_COLOR, c);
         ObjectSetInteger(0, l, OBJPROP_STYLE, STYLE_DOT);
         ObjectSetInteger(0, l, OBJPROP_RAY_RIGHT, false);
        }
      g_inTime = 0;
     }
  }
//+------------------------------------------------------------------+
