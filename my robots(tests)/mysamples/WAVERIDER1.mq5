//+------------------------------------------------------------------+
//|                                            WaveRider_EA.mq5       |
//|   Mean-reversion scalper - built line-for-line from the           |
//|   "Wayward Trading Bot" YouTube transcript, parts 1 and 2.        |
//|   Intended pair/TF per author: USDJPY M5.                         |
//|                                                                    |
//|   PART 1 recap: BB + RSI exhaustion signal on the forming candle, |
//|   stop-order entry trailing with ATR distance, fixed SL/TP set    |
//|   at placement, profit-only SL trailing on open positions.        |
//|                                                                    |
//|   PART 2 additions (this file):                                    |
//|    1. Higher-timeframe Bollinger confluence - signal only fires    |
//|       if price has also broken the HTF band, not just the entry   |
//|       TF band.                                                     |
//|    2. HTF sanity-check warning drawn on chart if InpHigherTF is    |
//|       not actually higher than InpTimeframe.                       |
//|    3. Spike filter - pauses new entries for N seconds if tick-to-  |
//|       tick bid move exceeds ATR x multiplier.                      |
//|    4. Prop-firm drawdown/profit gate - daily/weekly/monthly/all-   |
//|       time drawdown caps and a profit target, each disabling new   |
//|       entries (and flushing pending orders) when breached. Open    |
//|       positions are left alone, exactly as in part 1's hours       |
//|       filter behavior.                                             |
//|    5. Chart visuals: HTF candles + BB lines painted on the current |
//|       chart, gradient background, spread label, optional          |
//|       Fibonacci (drawn but NOT used in signal logic - author is    |
//|       explicit that this is cosmetic / reserved for a future       |
//|       video).                                                      |
//|    6. Prop-firm dashboard panel (see Panel_WaveRider.mqh - that    |
//|       file is a RECONSTRUCTION, the original was never fully       |
//|       shown in the transcript; see its header for details).        |
//|                                                                    |
//|   TRANSCRIPT GAPS - documented assumptions (all inputs):           |
//|    - HTF BB period/deviation never spoken separately -> default    |
//|      to same values as the entry-TF BB (20 / 2.0)                  |
//|    - Spike filter pause duration default -> 60s (not spoken)       |
//|    - Fractal lookback for Fibonacci highs/lows -> 50 (video shows  |
//|      this being typed but the exact number said varies; 50 used   |
//|      as a round, sensible default)                                 |
//|    - HTF gap multiplier for chart placement -> 2.0 (cosmetic only) |
//|    - Panel layout/object names -> entirely reconstructed, see      |
//|      Panel_WaveRider.mqh header                                    |
//|    - Prop-firm challenge-start "day of week" is informational      |
//|      only in the transcript (used for the panel label), not tied   |
//|      to the weekly reset math, which runs on a rolling 7-day timer |
//|      from EA start - reproduced that way here                      |
//+------------------------------------------------------------------+
#property copyright "Built for Elyse - strategy credit: Wayward Trading Bot (YouTube)"
#property version   "2.00"
#property strict

#include <Trade/Trade.mqh>
#include "Panel_WaveRider.mqh"

CTrade          trade;
CPositionInfo   positionInfo;
COrderInfo      orderInfo;
CPropFirmPanel  panel;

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
input ENUM_TIMEFRAMES InpHigherTF    = PERIOD_H1;     // Higher timeframe
input ENUM_HOUR       InpStartHour   = H_INACTIVE;    // Start hour
input ENUM_HOUR       InpEndHour     = H_INACTIVE;    // End hour

input group "=== Indicators ==="
input int                InpBBPeriod    = 20;           // Bollinger period       [ASSUMED - not spoken]
input double             InpBBDev       = 2.0;          // Bollinger deviation     [ASSUMED - not spoken]
input int                InpRSIPeriod   = 14;           // RSI period              [ASSUMED - not spoken]
input int                InpRSIFilter   = 30;           // RSI filter (50 +/- X -> 20/80)
input ENUM_APPLIED_PRICE InpAppliedPrice= PRICE_CLOSE;  // Applied price (BB & RSI)
input int                InpATRPeriod   = 1000;         // ATR period (smoothed, per video)

input group "=== HTF Confluence ==="
input bool   InpUseHTFConfluence = true;   // Require HTF Bollinger break too
input int    InpHTFBBPeriod      = 20;     // HTF Bollinger period   [ASSUMED = same as entry TF]
input double InpHTFBBDev         = 2.0;    // HTF Bollinger deviation [ASSUMED = same as entry TF]

input group "=== Spike Filter ==="
input bool   InpUseSpikeFilter  = true;    // Pause entries after a price spike
input double InpSpikeATR        = 0.5;     // Spike threshold (x ATR)
input int    InpSpikePauseSec   = 60;      // Pause duration after spike, seconds [ASSUMED]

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

input group "=== Prop Firm Rules ==="
input double   InpInitialBalance = 0;   // Initial balance (0 = use account balance)
input double   InpProfitTarget   = 0;   // Profit target %, all-time (0 = disabled)
input double   InpMaxDD_Day      = 0;   // Max daily drawdown %   (0 = disabled)
input double   InpMaxDD_Week     = 0;   // Max weekly drawdown %  (0 = disabled)
input double   InpMaxDD_Month    = 0;   // Max monthly drawdown % (0 = disabled)
input double   InpMaxDD_Total    = 0;   // Max all-time drawdown % (0 = disabled)
input datetime InpChallengeStart = 0;   // Challenge start (0 = EA start time) [informational]

input group "=== HTF Visual Settings ==="
input bool   InpShowHTFBars       = true;    // Draw last 3 HTF candles on chart
input bool   InpShowGradient      = true;    // Draw background gradient
input bool   InpShowSpreadLabel   = true;    // Show spread indicator
input bool   InpShowFibonacci     = false;   // Show Fibonacci (cosmetic - NOT used in signal logic)
input int    InpFractalBars       = 50;      // Bars left/right for fractal high/low [ASSUMED]
input double InpHTFGapMultiplier  = 2.0;     // Gap multiplier for HTF bar placement [ASSUMED]
input color  InpGradientColorEnd  = clrBlue; // Gradient end color
input int    InpGradientLines     = 40;      // Number of gradient bands

//--- Globals: core indicators (part 1) --------------------------------
int    handleBB  = INVALID_HANDLE;
int    handleRSI = INVALID_HANDLE;
int    handleATR = INVALID_HANDLE;
double indicatorBuffer[];
double bollLower = 0, bollMain = 0, bollUpper = 0;
double rsiValue  = 0, atrValue = 0;

//--- Globals: HTF confluence (part 2) ---------------------------------
int    handleHTFBB = INVALID_HANDLE;
double htfBollUpper = 0, htfBollLower = 0;

//--- Globals: spike filter ---------------------------------------------
double   previousTickBid = 0;
datetime spikePauseUntil = 0;

//--- Globals: prop-firm tracking ---------------------------------------
double   gInitialBalance = 0;
double   gProfitTarget   = 0;
double   gMaxDD_Day = 0, gMaxDD_Week = 0, gMaxDD_Month = 0, gMaxDD_Total = 0;
double   gBeginDayBalance = 0, gBeginWeekBalance = 0, gBeginMonthBalance = 0;
double   gEquityHigh_Day = 0, gEquityHigh_Week = 0, gEquityHigh_Month = 0, gEquityHigh_Total = 0;
double   gDD_Day = 0, gDD_Week = 0, gDD_Month = 0, gDD_Total = 0;
double   gProfit_Day = 0, gProfit_Week = 0, gProfit_Month = 0, gProfit_Total = 0;
bool     gTradingEnabled = true;
string   gTradingEnabledComment = "";
datetime gChallengeStart = 0;
string   gChallengeStartDayStr = "";

//--- Globals: visuals ----------------------------------------------------
color    gGradientStart = clrBlack;
datetime gPrevHighTime = 0, gPrevLowTime = 0;
double   gPrevHigh = 0, gPrevLow = 0;
color    gFiboColor = clrYellow;

//+------------------------------------------------------------------+
int OnInit()
{
   trade.SetExpertMagicNumber((ulong)InpMagic);
   trade.SetDeviationInPoints(InpSlippage);
   ChartSetInteger(0, CHART_SHOW_GRID, false);

   handleBB  = iBands(_Symbol, InpTimeframe, InpBBPeriod, 0, InpBBDev, InpAppliedPrice);
   handleRSI = iRSI  (_Symbol, InpTimeframe, InpRSIPeriod, InpAppliedPrice);
   handleATR = iATR  (_Symbol, InpTimeframe, InpATRPeriod);
   handleHTFBB = iBands(_Symbol, InpHigherTF, InpHTFBBPeriod, 0, InpHTFBBDev, InpAppliedPrice);
   if(handleBB==INVALID_HANDLE || handleRSI==INVALID_HANDLE || handleATR==INVALID_HANDLE
      || handleHTFBB==INVALID_HANDLE)
   { Print("Indicator handle creation failed"); return INIT_FAILED; }

   CheckHigherTimeframeWarning();

   //--- prop-firm input validation / defaults (0 = disabled)
   if(InpInitialBalance == 0)
   {
      gInitialBalance = AccountInfoDouble(ACCOUNT_BALANCE);
      Print("WaveRider: no initial balance set - using current account balance ", gInitialBalance);
   }
   else
      gInitialBalance = InpInitialBalance;

   if(InpProfitTarget == 0)
   {
      gProfitTarget = DBL_MAX;
      Print("WaveRider: no profit target set - unlimited target");
   }
   else
      gProfitTarget = InpProfitTarget;

   if(InpMaxDD_Day == 0)
   { gMaxDD_Day = DBL_MAX; Print("WaveRider: no daily max drawdown set - unlimited"); }
   else gMaxDD_Day = InpMaxDD_Day;

   if(InpMaxDD_Week == 0)
   { gMaxDD_Week = DBL_MAX; Print("WaveRider: no weekly max drawdown set - unlimited"); }
   else gMaxDD_Week = InpMaxDD_Week;

   if(InpMaxDD_Month == 0)
   { gMaxDD_Month = DBL_MAX; Print("WaveRider: no monthly max drawdown set - unlimited"); }
   else gMaxDD_Month = InpMaxDD_Month;

   if(InpMaxDD_Total == 0)
   { gMaxDD_Total = DBL_MAX; Print("WaveRider: no all-time max drawdown set - unlimited"); }
   else gMaxDD_Total = InpMaxDD_Total;

   gBeginDayBalance   = AccountInfoDouble(ACCOUNT_BALANCE);
   gBeginWeekBalance  = AccountInfoDouble(ACCOUNT_BALANCE);
   gBeginMonthBalance = AccountInfoDouble(ACCOUNT_BALANCE);
   gEquityHigh_Day = gEquityHigh_Week = gEquityHigh_Month = gEquityHigh_Total = AccountInfoDouble(ACCOUNT_EQUITY);

   gChallengeStart = (InpChallengeStart == 0) ? TimeCurrent() : InpChallengeStart;
   MqlDateTime cst;
   TimeToStruct(gChallengeStart, cst);
   gChallengeStartDayStr = EnumToString((ENUM_DAY_OF_WEEK)cst.day_of_week);

   panel.OnInit(gInitialBalance, gProfitTarget, gMaxDD_Day, gMaxDD_Week, gMaxDD_Month, gMaxDD_Total,
                gChallengeStartDayStr);

   if(!IsBacktestNotVisual())
   {
      UpdateVisuals();
      DrawPaddingRectangles();
   }
   TesterHideIndicators(true);

   return INIT_SUCCEEDED;
}
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   if(handleBB    != INVALID_HANDLE) IndicatorRelease(handleBB);
   if(handleRSI   != INVALID_HANDLE) IndicatorRelease(handleRSI);
   if(handleATR   != INVALID_HANDLE) IndicatorRelease(handleATR);
   if(handleHTFBB != INVALID_HANDLE) IndicatorRelease(handleHTFBB);
   panel.Destroy();
   ObjectsDeleteAll(0, 0, -1);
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

   //--- HTF Bollinger values (part 2)
   if(CopyBuffer(handleHTFBB, 1, 0, 1, indicatorBuffer) < 1) return;
   htfBollUpper = indicatorBuffer[0];
   if(CopyBuffer(handleHTFBB, 2, 0, 1, indicatorBuffer) < 1) return;
   htfBollLower = indicatorBuffer[0];

   //--- current candle info (shift 0) - per transcript
   double candleHigh = iHigh(_Symbol, InpTimeframe, 0);
   double candleLow  = iLow (_Symbol, InpTimeframe, 0);
   double candleSize = candleHigh - candleLow;

   //--- signal, now with optional HTF confluence
   if(candleSize > atrValue * InpATRMultiplier)
   {
      bool buyCond  = (bid < bollLower) && (!InpUseHTFConfluence || bid < htfBollLower);
      bool sellCond = (ask > bollUpper) && (!InpUseHTFConfluence || ask > htfBollUpper);

      if(buyCond && rsiValue < 50 - InpRSIFilter)
         tradeSignal = -1;                                  // buy signal
      else if(sellCond && rsiValue > 50 + InpRSIFilter)
         tradeSignal = 1;                                   // sell signal
   }

   //--- manage existing orders/positions; function also returns their count
   int orderPositionsTotal = OrderPositionModify(ask, bid);

   //--- spike filter (part 2) - pause new entries after a sudden tick jump
   if(InpUseSpikeFilter)
   {
      if(previousTickBid != 0 && MathAbs(bid - previousTickBid) > atrValue * InpSpikeATR)
         spikePauseUntil = TimeCurrent() + InpSpikePauseSec;
      previousTickBid = bid;
      if(TimeCurrent() < spikePauseUntil)
      {
         if(InpShowSpreadLabel && !IsBacktestNotVisual()) UpdateSpreadIndicator();
         return;
      }
   }

   //--- prop-firm gate (part 2)
   gTradingEnabled = IsTradingAllowedPropFirmValues();
   if(!gTradingEnabled)
      CloseAllOrders();   // pending orders only - open positions untouched, same as the hours filter

   //--- send order when flat, signalled, inside trading hours, and prop-firm rules allow it
   if(orderPositionsTotal == 0 && tradeSignal != 0 && IsTradingTime() && gTradingEnabled)
      SendOrder(tradeSignal, ask, bid, bollMain);

   //--- spread label updates every tick, visual test only
   if(InpShowSpreadLabel && !IsBacktestNotVisual())
      UpdateSpreadIndicator();

   //--- everything below only runs once per new bar
   if(!IsNewBar()) return;

   UpdateInitialBalances();
   UpdatePropFirmValues();

   if(!IsBacktestNotVisual())
   {
      UpdateVisuals();
      panel.Update(AccountInfoDouble(ACCOUNT_EQUITY),
                   gProfit_Day, gProfit_Week, gProfit_Month, gProfit_Total,
                   gDD_Day, gDD_Week, gDD_Month, gDD_Total,
                   gMaxDD_Day, gMaxDD_Week, gMaxDD_Month, gMaxDD_Total,
                   gTradingEnabled, gTradingEnabledComment);
   }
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
//| Helper functions - part 1                                         |
//+------------------------------------------------------------------+
bool IsNewBar()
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
//| Helper functions - part 2: HTF warning                            |
//+------------------------------------------------------------------+
void CheckHigherTimeframeWarning()
{
   string name = "WR_HTF_Warning";
   if(InpHigherTF <= InpTimeframe)
   {
      long w = 0, h = 0;
      ChartGetInteger(0, CHART_WIDTH_IN_PIXELS, 0, w);
      ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS, 0, h);

      if(ObjectFind(0, name) < 0)
      {
         ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
         ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
         ObjectSetInteger(0, name, OBJPROP_ANCHOR, ANCHOR_CENTER);
      }
      ObjectSetInteger(0, name, OBJPROP_XDISTANCE, (int)(w / 2));
      ObjectSetInteger(0, name, OBJPROP_YDISTANCE, (int)(h / 2));
      ObjectSetString(0, name, OBJPROP_TEXT, "Higher timeframe is not higher than the current chart");
      ObjectSetInteger(0, name, OBJPROP_FONTSIZE, 15);
      ObjectSetString(0, name, OBJPROP_FONT, "Arial Bold");
      ObjectSetInteger(0, name, OBJPROP_COLOR, clrRed);
   }
   else
   {
      if(ObjectFind(0, name) >= 0) ObjectDelete(0, name);
   }
}
//+------------------------------------------------------------------+
//| Helper functions - part 2: spike / prop-firm gate                 |
//+------------------------------------------------------------------+
void UpdateInitialBalances()
{
   static datetime previousCheckDay = 0;
   static datetime weekPeriodEnd    = 0;
   static datetime monthPeriodEnd   = 0;

   MqlDateTime now;
   TimeToStruct(TimeCurrent(), now);
   datetime dayStart = TimeCurrent() - (now.hour * 3600 + now.min * 60 + now.sec);

   if(previousCheckDay == 0) previousCheckDay = dayStart;
   if(weekPeriodEnd == 0)    weekPeriodEnd    = TimeCurrent() + 7  * 24 * 3600;
   if(monthPeriodEnd == 0)   monthPeriodEnd   = TimeCurrent() + 30 * 24 * 3600;

   if(dayStart != previousCheckDay)
   {
      gBeginDayBalance = AccountInfoDouble(ACCOUNT_BALANCE);
      gEquityHigh_Day  = gBeginDayBalance;
      gDD_Day = 0; gProfit_Day = 0;
      previousCheckDay = dayStart;
   }

   if(TimeCurrent() > weekPeriodEnd)
   {
      gBeginWeekBalance = AccountInfoDouble(ACCOUNT_BALANCE);
      gEquityHigh_Week  = gBeginWeekBalance;
      gDD_Week = 0; gProfit_Week = 0;
      weekPeriodEnd += 7 * 24 * 3600;
   }

   if(TimeCurrent() > monthPeriodEnd)
   {
      gBeginMonthBalance = AccountInfoDouble(ACCOUNT_BALANCE);
      gEquityHigh_Month  = gBeginMonthBalance;
      gDD_Month = 0; gProfit_Month = 0;
      monthPeriodEnd += 30 * 24 * 3600;
   }
}

void UpdatePropFirmValues()
{
   double equity = AccountInfoDouble(ACCOUNT_EQUITY);

   if(gBeginDayBalance != 0)
   {
      gProfit_Day = (equity - gBeginDayBalance) / gBeginDayBalance * 100.0;
      if(equity > gEquityHigh_Day) gEquityHigh_Day = equity;
      double dd = (equity - gEquityHigh_Day) / gEquityHigh_Day * 100.0;
      if(dd < gDD_Day) gDD_Day = dd;
   }

   if(gBeginWeekBalance != 0)
   {
      gProfit_Week = (equity - gBeginWeekBalance) / gBeginWeekBalance * 100.0;
      if(equity > gEquityHigh_Week) gEquityHigh_Week = equity;
      double dd = (equity - gEquityHigh_Week) / gEquityHigh_Week * 100.0;
      if(dd < gDD_Week) gDD_Week = dd;
   }

   if(gBeginMonthBalance != 0)
   {
      gProfit_Month = (equity - gBeginMonthBalance) / gBeginMonthBalance * 100.0;
      if(equity > gEquityHigh_Month) gEquityHigh_Month = equity;
      double dd = (equity - gEquityHigh_Month) / gEquityHigh_Month * 100.0;
      if(dd < gDD_Month) gDD_Month = dd;
   }

   if(gInitialBalance != 0)
   {
      gProfit_Total = (equity - gInitialBalance) / gInitialBalance * 100.0;
      if(equity > gEquityHigh_Total) gEquityHigh_Total = equity;
      double dd = (equity - gEquityHigh_Total) / gEquityHigh_Total * 100.0;
      if(dd < gDD_Total) gDD_Total = dd;
   }
}

bool IsTradingAllowedPropFirmValues()
{
   if(gDD_Day < -gMaxDD_Day)
   {
      if(gTradingEnabledComment != "printed")
      {
         gTradingEnabledComment = "printed";
         Print("WaveRider: trading disabled - max daily drawdown exceeded");
      }
      return false;
   }
   if(gDD_Week < -gMaxDD_Week)
   {
      if(gTradingEnabledComment != "printed")
      {
         gTradingEnabledComment = "printed";
         Print("WaveRider: trading disabled - max weekly drawdown exceeded");
      }
      return false;
   }
   if(gDD_Month < -gMaxDD_Month)
   {
      if(gTradingEnabledComment != "printed")
      {
         gTradingEnabledComment = "printed";
         Print("WaveRider: trading disabled - max monthly drawdown exceeded");
      }
      return false;
   }
   if(gDD_Total < -gMaxDD_Total)
   {
      if(gTradingEnabledComment != "printed")
      {
         gTradingEnabledComment = "printed";
         Print("WaveRider: trading disabled - max all-time drawdown exceeded");
      }
      return false;
   }
   if(gProfit_Total >= gProfitTarget)
   {
      if(gTradingEnabledComment != "printed")
      {
         gTradingEnabledComment = "printed";
         Print("WaveRider: trading disabled - profit target achieved");
      }
      return false;
   }

   if(gTradingEnabledComment != "")
   {
      Print("WaveRider: trading enabled again");
      gTradingEnabledComment = "";
   }
   return true;
}
//+------------------------------------------------------------------+
//| Helper functions - part 2: visuals                                 |
//+------------------------------------------------------------------+
void UpdateVisuals()
{
   if(InpShowHTFBars || InpShowFibonacci)
      DrawHigherTimeframeData();

   datetime ltfStart = iTime(_Symbol, InpTimeframe, 0) + 5;
   datetime ltfEnd   = iTime(_Symbol, InpTimeframe, 0) + PeriodSeconds(InpTimeframe) * 5;
   DrawReversalLines("LTF", bollUpper, bollLower, ltfStart, ltfEnd);

   if(InpUseHTFConfluence || InpHigherTF > InpTimeframe)
   {
      int gap = (int)InpHTFGapMultiplier;
      datetime htfStart = iTime(_Symbol, InpTimeframe, 0) + PeriodSeconds(InpTimeframe) * gap;
      datetime htfEnd   = iTime(_Symbol, InpTimeframe, 0)
                          + PeriodSeconds(InpTimeframe) * gap
                          + PeriodSeconds(InpTimeframe) * 3;
      DrawReversalLines("HTF", htfBollUpper, htfBollLower, htfStart, htfEnd);
   }

   if(InpShowGradient) DrawPaddingRectangles();
}

void DrawReversalLines(string name, double upperLevel, double lowerLevel, datetime start, datetime end)
{
   string upperName = name + "_upper";
   string lowerName = name + "_lower";

   if(ObjectFind(0, upperName) < 0)
   {
      ObjectCreate(0, upperName, OBJ_TREND, 0, start, upperLevel, end, upperLevel);
      ObjectSetInteger(0, upperName, OBJPROP_COLOR, clrRed);
      ObjectSetInteger(0, upperName, OBJPROP_WIDTH, 1);
      ObjectSetInteger(0, upperName, OBJPROP_RAY, false);
      ObjectSetInteger(0, upperName, OBJPROP_SELECTABLE, false);
   }
   else
   {
      ObjectMove(0, upperName, 0, start, upperLevel);
      ObjectMove(0, upperName, 1, end, upperLevel);
   }

   if(ObjectFind(0, lowerName) < 0)
   {
      ObjectCreate(0, lowerName, OBJ_TREND, 0, start, lowerLevel, end, lowerLevel);
      ObjectSetInteger(0, lowerName, OBJPROP_COLOR, clrLime);
      ObjectSetInteger(0, lowerName, OBJPROP_WIDTH, 1);
      ObjectSetInteger(0, lowerName, OBJPROP_RAY, false);
      ObjectSetInteger(0, lowerName, OBJPROP_SELECTABLE, false);
   }
   else
   {
      ObjectMove(0, lowerName, 0, start, lowerLevel);
      ObjectMove(0, lowerName, 1, end, lowerLevel);
   }

   string upperLbl = upperName + "_lbl";
   string lowerLbl = lowerName + "_lbl";
   if(ObjectFind(0, upperLbl) < 0)
   {
      ObjectCreate(0, upperLbl, OBJ_TEXT, 0, start, upperLevel);
      ObjectSetString(0, upperLbl, OBJPROP_TEXT, upperName);
      ObjectSetInteger(0, upperLbl, OBJPROP_COLOR, clrRed);
      ObjectSetString(0, upperLbl, OBJPROP_FONT, "Arial");
      ObjectSetInteger(0, upperLbl, OBJPROP_FONTSIZE, 8);
   }
   else
      ObjectMove(0, upperLbl, 0, start, upperLevel);

   if(ObjectFind(0, lowerLbl) < 0)
   {
      ObjectCreate(0, lowerLbl, OBJ_TEXT, 0, start, lowerLevel);
      ObjectSetString(0, lowerLbl, OBJPROP_TEXT, lowerName);
      ObjectSetInteger(0, lowerLbl, OBJPROP_COLOR, clrLime);
      ObjectSetString(0, lowerLbl, OBJPROP_FONT, "Arial");
      ObjectSetInteger(0, lowerLbl, OBJPROP_FONTSIZE, 8);
   }
   else
      ObjectMove(0, lowerLbl, 0, start, lowerLevel);
}

void DrawHigherTimeframeBar(string name, datetime start, datetime end,
                             double closeP, double openP, double lowP, double highP, color clr)
{
   string body = "body_" + name;
   if(ObjectFind(0, body) < 0)
   {
      ObjectCreate(0, body, OBJ_RECTANGLE, 0, start, closeP, end, openP);
      ObjectSetInteger(0, body, OBJPROP_FILL, true);
   }
   else
   {
      ObjectMove(0, body, 0, start, closeP);
      ObjectMove(0, body, 1, end, openP);
   }
   ObjectSetInteger(0, body, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, body, OBJPROP_BACK, true);

   datetime midTime = start + (datetime)((end - start) / 2);
   string wick = "wick_" + name;
   if(ObjectFind(0, wick) < 0)
   {
      ObjectCreate(0, wick, OBJ_TREND, 0, midTime, highP, midTime, lowP);
      ObjectSetInteger(0, wick, OBJPROP_WIDTH, 2);
      ObjectSetInteger(0, wick, OBJPROP_RAY, false);
   }
   else
   {
      ObjectMove(0, wick, 0, midTime, highP);
      ObjectMove(0, wick, 1, midTime, lowP);
   }
   ObjectSetInteger(0, wick, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, wick, OBJPROP_BACK, true);
}

void DrawHigherTimeframeData()
{
   if(InpTimeframe >= InpHigherTF) return;

   double htfHigh[3], htfLow[3], htfClose[3], htfOpen[3];
   if(CopyHigh (_Symbol, InpHigherTF, 0, 3, htfHigh)  < 3) return;
   if(CopyLow  (_Symbol, InpHigherTF, 0, 3, htfLow)   < 3) return;
   if(CopyClose(_Symbol, InpHigherTF, 0, 3, htfClose) < 3) return;
   if(CopyOpen (_Symbol, InpHigherTF, 0, 3, htfOpen)  < 3) return;

   datetime currentTime = iTime(_Symbol, InpTimeframe, 0);
   int candleWidth = PeriodSeconds(InpTimeframe) * 2;
   int spacing     = 1;
   int initialGap  = (int)(PeriodSeconds(InpTimeframe) * InpHTFGapMultiplier);

   if(InpShowHTFBars)
   {
      for(int i = 0; i < 3; i++)
      {
         datetime boxStart = currentTime + initialGap + candleWidth + spacing * i;
         datetime boxEnd    = boxStart + candleWidth;
         color barColor = (htfClose[i] > htfOpen[i]) ? clrLime : clrRed;
         DrawHigherTimeframeBar("HFT_" + IntegerToString(i), boxStart, boxEnd,
                                htfClose[i], htfOpen[i], htfLow[i], htfHigh[i], barColor);
      }
   }

   if(InpShowFibonacci)
   {
      double high = FindHigh();
      double low  = FindLow();
      if(gPrevHigh > 0 && gPrevLow > 0)
         DrawFibonacciLevels();
   }

   ChartRedraw(0);
}

double FindHigh()
{
   double highestHigh = 0;
   for(int i = 0; i < 200; i++)
   {
      double h = iHigh(_Symbol, InpTimeframe, i);
      if(i > InpFractalBars && h == iHighest(_Symbol, InpTimeframe, MODE_HIGH, InpFractalBars * 2 + 1, i - InpFractalBars))
      {
         if(h > highestHigh)
         {
            gPrevHighTime = iTime(_Symbol, InpTimeframe, i);
            return h;
         }
      }
      else if(h > highestHigh)
         highestHigh = h;
   }
   return highestHigh;
}

double FindLow()
{
   double lowestLow = DBL_MAX;
   for(int i = 0; i < 200; i++)
   {
      double l = iLow(_Symbol, InpTimeframe, i);
      if(i > InpFractalBars && l == iLowest(_Symbol, InpTimeframe, MODE_LOW, InpFractalBars * 2 + 1, i - InpFractalBars))
      {
         gPrevLowTime = iTime(_Symbol, InpTimeframe, i);
         return l;
      }
      else if(l < lowestLow)
         lowestLow = l;
   }
   return -1;
}

void DrawFibonacciLevels()
{
   datetime currentTime = iTime(_Symbol, InpTimeframe, 0);
   string name = "WR_Fibo";

   if(ObjectFind(0, name) < 0)
   {
      ObjectCreate(0, name, OBJ_FIBO, 0, 0, 0, 0, 0);
      ObjectSetInteger(0, name, OBJPROP_COLOR, gFiboColor);
      ObjectSetInteger(0, name, OBJPROP_RAY, false);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   }

   if(gPrevHighTime < gPrevLowTime)
   {
      ObjectMove(0, name, 0, gPrevHighTime, gPrevHigh);
      ObjectMove(0, name, 1, currentTime, gPrevLow);
   }
   else
   {
      ObjectMove(0, name, 0, gPrevLowTime, gPrevLow);
      ObjectMove(0, name, 1, currentTime, gPrevHigh);
   }
}

color CalculateGradientColor(color colorStart, color colorEnd, int steps, int step)
{
   int startR = colorStart & 0xFF;
   int startG = (colorStart >> 8)  & 0xFF;
   int startB = (colorStart >> 16) & 0xFF;
   int endR   = colorEnd & 0xFF;
   int endG   = (colorEnd >> 8)  & 0xFF;
   int endB   = (colorEnd >> 16) & 0xFF;

   int r = startR + (int)((double)(endR - startR) / steps * step);
   int g = startG + (int)((double)(endG - startG) / steps * step);
   int b = startB + (int)((double)(endB - startB) / steps * step);

   return (color)(r | (g << 8) | (b << 16));
}

void DrawPaddingRectangles()
{
   if(MQLInfoInteger(MQL_OPTIMIZATION)) return;

   long chartWidth = 0, chartHeight = 0;
   ChartGetInteger(0, CHART_WIDTH_IN_PIXELS, 0, chartWidth);
   ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS, 0, chartHeight);

   double lineHeight = (double)chartHeight / (InpGradientLines + 1);

   for(int i = 0; i < InpGradientLines; i++)
   {
      string name = "PaddingRect_" + IntegerToString(i);
      color bandColor = CalculateGradientColor(gGradientStart, InpGradientColorEnd, InpGradientLines, i);

      if(ObjectFind(0, name) < 0)
         ObjectCreate(0, name, OBJ_RECTANGLE_LABEL, 0, 0, 0);

      ObjectSetInteger(0, name, OBJPROP_XDISTANCE, 0);
      ObjectSetInteger(0, name, OBJPROP_YDISTANCE, (int)(i * lineHeight));
      ObjectSetInteger(0, name, OBJPROP_XSIZE, (int)chartWidth);
      ObjectSetInteger(0, name, OBJPROP_YSIZE, (int)lineHeight + 1);
      ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, name, OBJPROP_BACK, true);
      ObjectSetInteger(0, name, OBJPROP_COLOR, bandColor);
      ObjectSetInteger(0, name, OBJPROP_BGCOLOR, bandColor);
      ObjectSetInteger(0, name, OBJPROP_FILL, true);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
      ObjectSetInteger(0, name, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   }
   ChartRedraw(0);
}

void UpdateSpreadIndicator()
{
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   string text = "Spread: " + DoubleToString((ask - bid) / _Point, 1) + " pips";
   double textPrice = bid - 10 * _Point;
   string name = "WR_SpreadIndicator";

   if(ObjectFind(0, name) < 0)
   {
      ObjectCreate(0, name, OBJ_TEXT, 0, iTime(_Symbol, InpTimeframe, 0), textPrice);
      ObjectSetInteger(0, name, OBJPROP_FONTSIZE, 10);
      ObjectSetInteger(0, name, OBJPROP_COLOR, clrWhite);
   }
   else
   {
      ObjectMove(0, name, 0, iTime(_Symbol, InpTimeframe, 0) + PeriodSeconds(InpTimeframe), textPrice);
   }
   ObjectSetString(0, name, OBJPROP_TEXT, text);
}
//+------------------------------------------------------------------+
void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
{
   static datetime lastRedraw = 0;
   panel.OnChartEvent(id, lparam, dparam, sparam);

   if(id == CHARTEVENT_CHART_CHANGE && TimeCurrent() > lastRedraw + 0.3)
   {
      lastRedraw = TimeCurrent();
      ChartSetInteger(0, CHART_SHIFT, true);
      if(InpShowGradient) DrawPaddingRectangles();
   }
}
//+------------------------------------------------------------------+