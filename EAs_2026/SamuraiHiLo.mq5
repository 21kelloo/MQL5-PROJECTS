//+------------------------------------------------------------------+
//|                                                  SamuraiHiLo.mq5 |
//|  GBPJPY High/Low "squeeze" breakout (Toby's HiLo EA, tested)     |
//|                                                                  |
//|  1 Channel = highest high / lowest low of the last 40 CLOSED     |
//|    H2 bars                                                       |
//|  2 Trade only while the channel is NARROW: width <= 150 pips     |
//|  3 Flat: buy stop at channel high, sell stop at channel low      |
//|    (market order if price is already beyond a side). First fill  |
//|    cancels the other side.                                       |
//|  4 Exit: price trailing stop 45 pips from the start, no TP.      |
//|  5 One position at a time; after an exit, wait for the next M15  |
//|    bar before re-arming.                                         |
//+------------------------------------------------------------------+
#property copyright "Elyse"
#property version   "1.00"
#property description "SAMURAI HiLo - GBPJPY H2 40-bar squeeze breakout with 45-pip trailing stop"

#include <Trade\Trade.mqh>
CTrade trade;

enum ENUM_RISK_MODE { RISK_PERCENT = 0,  // % of equity
                      RISK_CASH    = 1,  // fixed cash per trade
                      RISK_LOT     = 2 };// fixed lot
enum ENUM_DIR_MODE  { DIR_BOTH = 0, DIR_LONG = 1, DIR_SHORT = 2 };

input group "=== Channel ==="
input ENUM_TIMEFRAMES InpChanTF       = PERIOD_H2;  // Channel timeframe
input int             InpBars         = 40;         // Channel length (closed bars)
input double          InpMaxWidthPips = 150.0;      // Trade only if channel width <= (pips, 0 = off)
input ENUM_DIR_MODE   InpDir          = DIR_BOTH;   // Directions

input group "=== Exit ==="
input double          InpTrailPips    = 45.0;       // Trailing stop distance (pips), also initial SL
input ENUM_TIMEFRAMES InpRearmTF      = PERIOD_M15; // After an exit, wait for a new bar of this TF

input group "=== Risk ==="
input ENUM_RISK_MODE  InpRiskMode     = RISK_PERCENT; // Risk mode
input double          InpRiskPct      = 0.5;        // Risk % of equity (on the initial stop)
input double          InpRiskCash     = 100.0;      // Risk cash per trade
input double          InpFixedLot     = 0.10;       // Fixed lot
input double          InpMaxSpreadPips= 6.0;        // Max spread to arm / enter (pips, 0 = off)
input ulong           InpMagic        = 240240;     // Magic number

input group "=== Visuals ==="
input bool            InpDraw         = true;       // Draw channel and trades

//--- state
double   g_pip      = 0;
datetime g_chanBar  = 0;
double   g_hh = 0, g_ll = 0;
bool     g_chanOK   = false;
datetime g_rearmAt  = 0;
ulong    g_posTicket= 0;
datetime g_inTime   = 0;
double   g_inPrice  = 0;

//+------------------------------------------------------------------+
int OnInit()
  {
   ChartSetInteger(0, CHART_SHOW_GRID, false);
   if(InpBars < 2 || InpTrailPips <= 0) return INIT_PARAMETERS_INCORRECT;
   int dg = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   g_pip = (dg == 3 || dg == 5) ? 10 * _Point : _Point;
   trade.SetExpertMagicNumber(InpMagic);
   trade.SetTypeFillingBySymbol(_Symbol);
   trade.SetDeviationInPoints(30);
   Print("SamuraiHiLo 1.0 | ", _Symbol, " | channel ", InpBars, " x ", EnumToString(InpChanTF),
         " | max width ", DoubleToString(InpMaxWidthPips, 0), " pips | trail ", DoubleToString(InpTrailPips, 0),
         " pips | pip = ", DoubleToString(g_pip, dg));
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   if(reason != REASON_CHARTCHANGE && !MQLInfoInteger(MQL_TESTER))
      ObjectsDeleteAll(0, "SH_");
  }

//+------------------------------------------------------------------+
bool GetPosition(ulong &ticket, int &dir, double &sl)
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol || (ulong)PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      ticket = t;
      dir = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? 1 : -1;
      sl = PositionGetDouble(POSITION_SL);
      return true;
     }
   return false;
  }

ulong FindPending(ENUM_ORDER_TYPE type, double &price)
  {
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong t = OrderGetTicket(i);
      if(t == 0) continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol || (ulong)OrderGetInteger(ORDER_MAGIC) != InpMagic) continue;
      if((ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE) != type) continue;
      price = OrderGetDouble(ORDER_PRICE_OPEN);
      return t;
     }
   return 0;
  }

void DeletePending()
  {
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong t = OrderGetTicket(i);
      if(t == 0) continue;
      if(OrderGetString(ORDER_SYMBOL) == _Symbol && (ulong)OrderGetInteger(ORDER_MAGIC) == InpMagic)
         trade.OrderDelete(t);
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
   if(lots <= 0) Print("SamuraiHiLo: risk too small for min lot, skipped");
   return lots;
  }

//+------------------------------------------------------------------+
//| channel from the last InpBars CLOSED bars (shift 1..InpBars)     |
//+------------------------------------------------------------------+
void UpdateChannel()
  {
   datetime bt = iTime(_Symbol, InpChanTF, 0);
   if(bt == 0 || bt == g_chanBar) return;
   int hi = iHighest(_Symbol, InpChanTF, MODE_HIGH, InpBars, 1);
   int lo = iLowest(_Symbol, InpChanTF, MODE_LOW, InpBars, 1);
   if(hi < 0 || lo < 0) { g_chanOK = false; return; }
   g_chanBar = bt;
   g_hh = iHigh(_Symbol, InpChanTF, hi);
   g_ll = iLow(_Symbol, InpChanTF, lo);
   double w = (g_hh - g_ll) / g_pip;
   g_chanOK = (InpMaxWidthPips <= 0 || w <= InpMaxWidthPips);
   if(InpDraw) DrawChannel(bt);
  }

//+------------------------------------------------------------------+
void ManageTrail(ulong t, int dir, double sl)
  {
   int dg = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   double trail = InpTrailPips * g_pip;
   double stopsLvl = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   if(dir == 1)
     {
      double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
      double nsl = NormalizeDouble(bid - trail, dg);
      if((sl == 0 || nsl > sl + _Point) && bid - nsl >= stopsLvl) trade.PositionModify(t, nsl, 0);
     }
   else
     {
      double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      double nsl = NormalizeDouble(ask + trail, dg);
      if((sl == 0 || nsl < sl - _Point) && nsl - ask >= stopsLvl) trade.PositionModify(t, nsl, 0);
     }
  }

void ArmOrders()
  {
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   if(InpMaxSpreadPips > 0 && (ask - bid) / g_pip > InpMaxSpreadPips) return;
   int dg = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   double trail = InpTrailPips * g_pip;
   double stopsLvl = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   bool longs  = (InpDir != DIR_SHORT);
   bool shorts = (InpDir != DIR_LONG);
   double hh = NormalizeDouble(g_hh, dg), ll = NormalizeDouble(g_ll, dg);

   // already beyond a side -> market (as in the test)
   if(longs && ask >= hh)
     {
      double sl = NormalizeDouble(ask - trail, dg);
      double lots = LotsFor(1, ask, sl);
      if(lots > 0) { DeletePending(); trade.Buy(lots, _Symbol, 0, sl, 0, "Samurai L"); }
      return;
     }
   if(shorts && bid <= ll)
     {
      double sl = NormalizeDouble(bid + trail, dg);
      double lots = LotsFor(-1, bid, sl);
      if(lots > 0) { DeletePending(); trade.Sell(lots, _Symbol, 0, sl, 0, "Samurai S"); }
      return;
     }

   double p;
   // buy stop
   ulong bs = FindPending(ORDER_TYPE_BUY_STOP, p);
   if(longs && hh - ask >= stopsLvl)
     {
      double sl = NormalizeDouble(hh - trail, dg);
      if(bs == 0)
        {
         double lots = LotsFor(1, hh, sl);
         if(lots > 0) trade.BuyStop(lots, hh, _Symbol, sl, 0, ORDER_TIME_GTC, 0, "Samurai L");
        }
      else if(MathAbs(p - hh) > _Point / 2) trade.OrderModify(bs, hh, sl, 0, ORDER_TIME_GTC, 0);
     }
   // sell stop
   ulong ss = FindPending(ORDER_TYPE_SELL_STOP, p);
   if(shorts && bid - ll >= stopsLvl)
     {
      double sl = NormalizeDouble(ll + trail, dg);
      if(ss == 0)
        {
         double lots = LotsFor(-1, ll, sl);
         if(lots > 0) trade.SellStop(lots, ll, _Symbol, sl, 0, ORDER_TIME_GTC, 0, "Samurai S");
        }
      else if(MathAbs(p - ll) > _Point / 2) trade.OrderModify(ss, ll, sl, 0, ORDER_TIME_GTC, 0);
     }
  }

//+------------------------------------------------------------------+
void OnTick()
  {
   UpdateChannel();

   ulong t; int dir; double sl;
   if(GetPosition(t, dir, sl))
     {
      if(t != g_posTicket) { g_posTicket = t; DeletePending(); }   // fill: cancel the other side
      ManageTrail(t, dir, sl);
      return;
     }
   if(g_posTicket != 0)                      // position just closed
     {
      g_posTicket = 0;
      g_rearmAt = iTime(_Symbol, InpRearmTF, 0) + (datetime)PeriodSeconds(InpRearmTF);
     }
   if(TimeCurrent() < g_rearmAt) return;

   if(!g_chanOK) { DeletePending(); return; }
   ArmOrders();
  }

//+------------------------------------------------------------------+
//| visuals                                                          |
//+------------------------------------------------------------------+
void DrawChannel(datetime bt)
  {
   datetime t2 = bt + (datetime)PeriodSeconds(InpChanTF);
   color c = g_chanOK ? clrDodgerBlue : clrDimGray;
   string n = "SH_ch_" + IntegerToString((long)bt);
   ObjectCreate(0, n + "_h", OBJ_TREND, 0, bt, g_hh, t2, g_hh);
   ObjectSetInteger(0, n + "_h", OBJPROP_COLOR, c);
   ObjectSetInteger(0, n + "_h", OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, n + "_h", OBJPROP_WIDTH, 2);
   ObjectCreate(0, n + "_l", OBJ_TREND, 0, bt, g_ll, t2, g_ll);
   ObjectSetInteger(0, n + "_l", OBJPROP_COLOR, c);
   ObjectSetInteger(0, n + "_l", OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, n + "_l", OBJPROP_WIDTH, 2);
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
   string   n     = "SH_deal_" + IntegerToString((long)tr.deal);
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
