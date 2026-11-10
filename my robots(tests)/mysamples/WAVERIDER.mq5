//+------------------------------------------------------------------+
//|                                            WaveRider_EA.mq5       |
//|   Mean-reversion scalper - built line-for-line from the           |
//|   "Wayward Trading Bot" YouTube transcript.                       |
//|   Intended pair/TF per author: USDJPY M5.                         |
//|                                                                    |
//|   STRATEGY (exactly as described):                                 |
//|    - Bollinger Bands measure the stretch; RSI confirms exhaustion. |
//|    - Signal is evaluated INTRABAR on the current forming candle    |
//|      (his CopyBuffer calls use shift 0), on every tick:            |
//|        candle size > ATR(1000) x ATR multiplier                    |
//|        BUY : bid < lower band AND RSI < 50 - filter (i.e. < 20)    |
//|        SELL: ask > upper band AND RSI > 50 + filter (i.e. > 80)    |
//|    - Entry via STOP ORDER in the bounce direction at               |
//|      ATR x OrderDistance from price - only enters once the         |
//|      reversal has started.                                         |
//|    - SL = ATR x SL multiplier. TP = middle band AT PLACEMENT       |
//|      (TP is never changed afterwards - order modifies keep it).    |
//|    - Pending order TRAILS the price to keep the ATR distance if    |
//|      price keeps running away; SL recalculated on each move.       |
//|    - Open position SL trails at ATR x Trail multiplier, but ONLY   |
//|      once the new SL is beyond the open price (profit territory).  |
//|    - One order/position at a time. Spread and hours filters.       |
//|    - Outside trading hours: pending orders are DELETED (his        |
//|      CloseAllOrders only removes orders, NOT open positions -      |
//|      reproduced exactly).                                          |
//|                                                                    |
//|   TRANSCRIPT GAPS - documented assumptions (all inputs):           |
//|    - BB period/deviation never spoken  -> 20 / 2.0                 |
//|    - RSI period never spoken           -> 14                       |
//|    - SL ATR default                    -> 1.0 (his worked example)  |
//|    - Order distance ATR default        -> 0.2 ("20% of the ATR")   |
//|    - Higher TF input exists in his code but its confluence logic   |
//|      is in a later video -> input present, UNUSED, marked.         |
//|    - Panel/gradient are cosmetic only  -> omitted.                 |
//+------------------------------------------------------------------+
#property copyright "Built for Elyse - strategy credit: Wayward Trading Bot (YouTube)"
#property version   "1.00"
#property strict

#include <Trade/Trade.mqh>

CTrade        trade;
CPositionInfo positionInfo;
COrderInfo    orderInfo;

//--- hour dropdown enum (as in the video)
enum ENUM_HOUR
{
   H_INACTIVE = 0,   // Inactive
   H01=1,  H02=2,  H03=3,  H04=4,  H05=5,  H06=6,  H07=7,  H08=8,
   H09=9,  H10=10, H11=11, H12=12, H13=13, H14=14, H15=15, H16=16,
   H17=17, H18=18, H19=19, H20=20, H21=21, H22=22, H23=23
};
//--- lot sizing enum (as in the video)
enum ENUM_LOT_TYPE
{
   LOT_FIXED       = 0,  // Fixed lots
   LOT_PCT_BALANCE = 1,  // Percentage of balance
   LOT_PCT_EQUITY  = 2,  // Percentage of equity
   LOT_PCT_MARGIN  = 3   // Percentage of free margin
};

//--- Inputs ---------------------------------------------------------
input group "=== General ==="
input long            InpMagic       = 777001;        // Magic number
input ENUM_TIMEFRAMES InpTimeframe   = PERIOD_M5;     // Timeframe
input ENUM_TIMEFRAMES InpHigherTF    = PERIOD_H1;     // Higher timeframe (UNUSED - confluence was next video)
input ENUM_HOUR       InpStartHour   = H_INACTIVE;    // Start hour
input ENUM_HOUR       InpEndHour     = H_INACTIVE;    // End hour

input group "=== Indicators ==="
input int                InpBBPeriod    = 20;           // Bollinger period       [ASSUMED - not spoken]
input double             InpBBDev       = 2.0;          // Bollinger deviation     [ASSUMED - not spoken]
input int                InpRSIPeriod   = 14;           // RSI period              [ASSUMED - not spoken]
input int                InpRSIFilter   = 30;           // RSI filter (50 +/- X -> 20/80)
input ENUM_APPLIED_PRICE InpAppliedPrice= PRICE_CLOSE;  // Applied price (BB & RSI)
input int                InpATRPeriod   = 1000;         // ATR period (smoothed, per video)

input group "=== Trade management ==="
input double InpATRMultiplier = 1.0;    // Min candle size (x ATR)
input double InpSL_ATR        = 1.0;    // Stop loss (x ATR)          [default = his example]
input double InpTrail_ATR     = 0.2;    // Trailing stop (x ATR)
input double InpOrderDist_ATR = 0.2;    // Stop-order distance (x ATR)
input int    InpMaxSpread     = 10;     // Max spread (points)
input int    InpSlippage      = 10;     // Max slippage (points)

input group "=== Money management ==="
input ENUM_LOT_TYPE InpLotType = LOT_PCT_BALANCE; // Lot sizing method
input double        InpRiskValue = 1.0;           // Lot size: risk % or fixed lots

//--- Globals --------------------------------------------------------
int    handleBB  = INVALID_HANDLE;
int    handleRSI = INVALID_HANDLE;
int    handleATR = INVALID_HANDLE;
double indicatorBuffer[];
double bollLower = 0, bollMain = 0, bollUpper = 0;
double rsiValue  = 0, atrValue = 0;

//+------------------------------------------------------------------+
int OnInit()
{
   trade.SetExpertMagicNumber((ulong)InpMagic);
   trade.SetDeviationInPoints(InpSlippage);
   ChartSetInteger(0, CHART_SHOW_GRID, false);

   handleBB  = iBands(_Symbol, InpTimeframe, InpBBPeriod, 0, InpBBDev, InpAppliedPrice);
   handleRSI = iRSI  (_Symbol, InpTimeframe, InpRSIPeriod, InpAppliedPrice);
   handleATR = iATR  (_Symbol, InpTimeframe, InpATRPeriod);
   if(handleBB==INVALID_HANDLE || handleRSI==INVALID_HANDLE || handleATR==INVALID_HANDLE)
   { Print("Indicator handle creation failed"); return INIT_FAILED; }

   return INIT_SUCCEEDED;
}
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   if(handleBB !=INVALID_HANDLE) IndicatorRelease(handleBB);
   if(handleRSI!=INVALID_HANDLE) IndicatorRelease(handleRSI);
   if(handleATR!=INVALID_HANDLE) IndicatorRelease(handleATR);
}
//+------------------------------------------------------------------+
void OnTick()
{
   int tradeSignal = 0;
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);

   //--- indicator values, all from the CURRENT forming candle (shift 0) - per transcript
   if(CopyBuffer(handleBB, 0, 0, 1, indicatorBuffer) < 1) return;
   bollMain  = indicatorBuffer[0];
   if(CopyBuffer(handleBB, 1, 0, 1, indicatorBuffer) < 1) return;
   bollUpper = indicatorBuffer[0];
   if(CopyBuffer(handleBB, 2, 0, 1, indicatorBuffer) < 1) return;
   bollLower = indicatorBuffer[0];
   if(CopyBuffer(handleRSI, 0, 0, 1, indicatorBuffer) < 1) return;
   rsiValue  = indicatorBuffer[0];
   if(CopyBuffer(handleATR, 0, 0, 1, indicatorBuffer) < 1) return;
   atrValue  = indicatorBuffer[0];

   //--- current candle info (shift 0) - per transcript
   double candleHigh = iHigh(_Symbol, InpTimeframe, 0);
   double candleLow  = iLow (_Symbol, InpTimeframe, 0);
   double candleSize = candleHigh - candleLow;

   //--- signal
   if(candleSize > atrValue * InpATRMultiplier)
   {
      if(bid < bollLower && rsiValue < 50 - InpRSIFilter)
         tradeSignal = -1;                                  // buy signal
      else if(ask > bollUpper && rsiValue > 50 + InpRSIFilter)
         tradeSignal = 1;                                   // sell signal
   }

   //--- manage existing orders/positions; function also returns their count
   int orderPositionsTotal = OrderPositionModify(ask, bid);

   //--- send order when flat, signalled, and inside trading hours
   if(orderPositionsTotal == 0 && tradeSignal != 0 && IsTradingTime())
      SendOrder(tradeSignal, ask, bid, bollMain);
}
//+------------------------------------------------------------------+
//| Trade-related functions                                           |
//+------------------------------------------------------------------+
void SendOrder(int tradeSignal, double ask, double bid, double bollMean)
{
   double entry = 0, stopLoss = 0;
   double slDistance = atrValue * InpSL_ATR;
   double lots = CalcLots(slDistance);

   int dg = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);

   if(tradeSignal < 0)                                   // buy stop above price
   {
      entry    = NormalizeDouble(ask + atrValue * InpOrderDist_ATR, dg);
      stopLoss = NormalizeDouble(entry - slDistance, dg);
      if(ask - bid < InpMaxSpread * _Point)
         trade.BuyStop(lots, entry, _Symbol, stopLoss,
                       NormalizeDouble(bollMean, dg), ORDER_TIME_GTC, 0, "WaveRider buy");
   }
   else if(tradeSignal > 0)                              // sell stop below price
   {
      entry    = NormalizeDouble(bid - atrValue * InpOrderDist_ATR, dg);
      stopLoss = NormalizeDouble(entry + slDistance, dg);
      if(ask - bid < InpMaxSpread * _Point)
         trade.SellStop(lots, entry, _Symbol, stopLoss,
                        NormalizeDouble(bollMean, dg), ORDER_TIME_GTC, 0, "WaveRider sell");
   }
}
//+------------------------------------------------------------------+
//| Trail open-position SLs (only in profit) and trail pending stop  |
//| orders with the price. Returns count of our orders + positions.  |
//+------------------------------------------------------------------+
int OrderPositionModify(double ask, double bid)
{
   double currentSL = 0, newSL = 0, currentOrderPrice = 0, entry = 0;
   int    orderPositionsTotal = 0;
   int    dg = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);

   double trailingDist = atrValue * InpTrail_ATR;
   double minStopDist  = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   if(trailingDist < minStopDist) trailingDist = minStopDist;

   double orderDist = atrValue * InpOrderDist_ATR;
   double slDist    = atrValue * InpSL_ATR;

   //--- open positions: trail SL once in profit
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(!positionInfo.SelectByIndex(i)) continue;
      if(positionInfo.Symbol() != _Symbol || positionInfo.Magic() != InpMagic) continue;
      ulong  ticket    = positionInfo.Ticket();
      double openPrice = positionInfo.PriceOpen();
      orderPositionsTotal++;

      if(positionInfo.PositionType() == POSITION_TYPE_BUY)
      {
         currentSL = positionInfo.StopLoss();
         newSL     = NormalizeDouble(bid - trailingDist, dg);
         if(newSL > currentSL && newSL > openPrice)
            trade.PositionModify(ticket, newSL, positionInfo.TakeProfit());
      }
      else if(positionInfo.PositionType() == POSITION_TYPE_SELL)
      {
         currentSL = positionInfo.StopLoss();
         newSL     = NormalizeDouble(ask + trailingDist, dg);
         if((newSL < currentSL || currentSL <= 0) && newSL < openPrice)
            trade.PositionModify(ticket, newSL, positionInfo.TakeProfit());
      }
   }

   //--- pending stop orders: trail with price to keep the ATR distance
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      if(!orderInfo.SelectByIndex(i)) continue;
      if(orderInfo.Symbol() != _Symbol || orderInfo.Magic() != InpMagic) continue;
      ulong ticket = orderInfo.Ticket();
      orderPositionsTotal++;

      if(orderInfo.OrderType() == ORDER_TYPE_BUY_STOP)
      {
         currentOrderPrice = orderInfo.PriceOpen();
         entry = NormalizeDouble(ask + orderDist, dg);
         if(entry < currentOrderPrice)                    // price fell - pull the order down
         {
            newSL = NormalizeDouble(entry - slDist, dg);
            trade.OrderModify(ticket, entry, newSL, orderInfo.TakeProfit(),
                              ORDER_TIME_GTC, 0);
         }
      }
      else if(orderInfo.OrderType() == ORDER_TYPE_SELL_STOP)
      {
         currentOrderPrice = orderInfo.PriceOpen();
         entry = NormalizeDouble(bid - orderDist, dg);
         if(entry > currentOrderPrice)                    // price rose - pull the order up
         {
            newSL = NormalizeDouble(entry + slDist, dg);
            trade.OrderModify(ticket, entry, newSL, orderInfo.TakeProfit(),
                              ORDER_TIME_GTC, 0);
         }
      }
   }
   return orderPositionsTotal;
}
//+------------------------------------------------------------------+
//| Helper functions                                                  |
//+------------------------------------------------------------------+
bool IsNewBar()   // (kept from the video's helper set; signal itself is per-tick)
{
   static datetime previousTime = 0;
   datetime currentTime = iTime(_Symbol, InpTimeframe, 0);
   if(previousTime != currentTime)
   {
      previousTime = currentTime;
      return true;
   }
   return false;
}
bool IsBacktestNotVisual()
{
   return ((MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE))
           || MQLInfoInteger(MQL_OPTIMIZATION));
}
bool IsTradingTime()
{
   MqlDateTime time;
   TimeToStruct(TimeCurrent(), time);
   int hourNow = time.hour;

   if(hourNow < (int)InpStartHour)
   {
      CloseAllOrders();
      return false;
   }
   if(hourNow > (int)InpEndHour && (int)InpEndHour != 0)
   {
      CloseAllOrders();
      return false;
   }
   return true;
}
void CloseAllOrders()   // deletes PENDING orders only - exactly as in the video
{
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      if(!orderInfo.SelectByIndex(i)) continue;
      if(orderInfo.Symbol() == _Symbol && orderInfo.Magic() == InpMagic)
         trade.OrderDelete(orderInfo.Ticket());
   }
}
double CalcLots(double slDistance)
{
   double lots = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);

   double balance    = AccountInfoDouble(ACCOUNT_BALANCE);
   double equity     = AccountInfoDouble(ACCOUNT_EQUITY);
   double freeMargin = AccountInfoDouble(ACCOUNT_MARGIN_FREE);
   double risk = 0;

   switch(InpLotType)
   {
      case LOT_FIXED:
         lots = InpRiskValue;
         return NormalizeDouble(MathMin(MathMax(lots, SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN)),
                                        SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MAX)), 2);
      case LOT_PCT_BALANCE: risk = balance    * InpRiskValue / 100.0; break;
      case LOT_PCT_EQUITY:  risk = equity     * InpRiskValue / 100.0; break;
      case LOT_PCT_MARGIN:  risk = freeMargin * InpRiskValue / 100.0; break;
   }

   double tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   double tickVal  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double lotStep  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(tickSize <= 0 || tickVal <= 0 || lotStep <= 0 || slDistance <= 0) return lots;

   double moneyPerLotStep = slDistance / tickSize * tickVal * lotStep;
   if(moneyPerLotStep <= 0) return lots;

   lots = MathFloor(risk / moneyPerLotStep) * lotStep;

   double volMin   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double volMax   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double volLimit = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_LIMIT);

   if(volLimit != 0) lots = MathMin(lots, volLimit);
   if(volMax   != 0) lots = MathMin(lots, volMax);
   if(volMin   != 0) lots = MathMax(lots, volMin);

   return NormalizeDouble(lots, 2);
}
//+------------------------------------------------------------------+