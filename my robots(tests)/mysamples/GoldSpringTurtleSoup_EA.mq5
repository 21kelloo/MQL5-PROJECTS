//+------------------------------------------------------------------+
//|                                      GoldSpringTurtleSoup_EA.mq5  |
//|   False-breakdown reversal (Wyckoff Spring / Turtle Soup)        |
//|   Mechanical 4H Gold strategy from M. Conti / R. Villar transcript|
//|                                                                  |
//|   PATTERN (evaluated on closed bars 1,2,3 where 1 = last closed):|
//|     bar 3 = reference candle (we only care about its LOW)        |
//|     bar 2 = breakout candle: its LOW breaks below ref low        |
//|     bar 1 = confirmation candle: BULLISH and closes ABOVE ref low|
//|   ENTRY : Buy Stop at HIGH of bar 1 (confirmation candle)        |
//|   SL    : low of the range (spike low of bars 2 & 1)             |
//|   TP    : 1 : 1 reward-to-risk (configurable)                    |
//|   CANCEL: if pending unfilled and price retests the range low,   |
//|           delete the order and wait for a new pattern            |
//+------------------------------------------------------------------+
#property copyright "Generated for Elyse"
#property version   "1.00"
#property strict

#include <Trade/Trade.mqh>
#include <Trade/PositionInfo.mqh>
#include <Trade/OrderInfo.mqh>

//--- risk sizing mode
enum ENUM_RISK_MODE
  {
   RISK_FIXED_DOLLAR   = 0,   // Fixed dollar risk per trade
   RISK_PERCENT_EQUITY = 1    // Fixed % of equity per trade
  };

//============================ INPUTS =================================
input group "=== Strategy / Pattern ==="
input ENUM_TIMEFRAMES InpTimeframe        = PERIOD_H4;  // Working timeframe
input double          InpRR               = 1.0;        // Reward : Risk ratio
input bool            InpBreakoutBearish  = false;      // Require breakout candle to be bearish
input bool            InpRequireCloseBelow= false;      // Require breakout candle to CLOSE below ref low

input group "=== Money Management ==="
input ENUM_RISK_MODE InpRiskMode          = RISK_FIXED_DOLLAR; // Risk mode
input double          InpFixedDollar       = 100.0;     // Risk per trade ($)  [Fixed dollar mode]
input double          InpRiskPercent       = 1.0;       // Risk per trade (%)  [Percent equity mode]

input group "=== Order Handling ==="
input bool            InpCancelOnRangeTest = true;      // Cancel pending if price retests range low
input int             InpExpiryBars        = 0;         // Pending order expiry in bars (0 = off)
input bool            InpOneTradeAtTime    = true;      // Only one position/pending at a time

input group "=== Day Filter (broker/server day) ==="
input bool            InpTradeMon          = true;      // Trade Monday
input bool            InpTradeTue          = true;      // Trade Tuesday
input bool            InpTradeWed          = true;      // Trade Wednesday
input bool            InpTradeThu          = true;      // Trade Thursday
input bool            InpTradeFri          = true;      // Trade Friday

input group "=== Misc ==="
input long            InpMagic             = 990011;    // Magic number
input ulong           InpSlippage          = 30;        // Max deviation (points)
input string          InpComment           = "GoldSpring"; // Order comment

//============================ GLOBALS ===============================
CTrade        trade;
CPositionInfo posInfo;
COrderInfo    ordInfo;
datetime      g_lastBarTime = 0;

//+------------------------------------------------------------------+
int OnInit()
  {
   if(InpRR <= 0.0)
     { Print("InpRR must be > 0"); return(INIT_PARAMETERS_INCORRECT); }
   if(InpRiskMode==RISK_FIXED_DOLLAR && InpFixedDollar<=0.0)
     { Print("InpFixedDollar must be > 0"); return(INIT_PARAMETERS_INCORRECT); }
   if(InpRiskMode==RISK_PERCENT_EQUITY && InpRiskPercent<=0.0)
     { Print("InpRiskPercent must be > 0"); return(INIT_PARAMETERS_INCORRECT); }

   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(InpSlippage);
   trade.SetTypeFillingBySymbol(_Symbol);

   // Suppress firing on the bar already in progress at attach time
   g_lastBarTime = iTime(_Symbol, InpTimeframe, 0);

   PrintFormat("GoldSpringTurtleSoup EA initialised on %s %s",
               _Symbol, EnumToString(InpTimeframe));
   return(INIT_SUCCEEDED);
  }

//+------------------------------------------------------------------+
void OnDeinit(const int reason) { }

//+------------------------------------------------------------------+
void OnTick()
  {
   // Pending-order maintenance must run every tick (retest is intrabar)
   ManagePending();

   // Act once per completed bar
   datetime t = iTime(_Symbol, InpTimeframe, 0);
   if(t == g_lastBarTime)
      return;
   g_lastBarTime = t;

   if(Bars(_Symbol, InpTimeframe) < 5)
      return;

   TryPlaceOrder();
  }

//+------------------------------------------------------------------+
//| Is trading allowed on the current (server) day?                  |
//+------------------------------------------------------------------+
bool DayAllowed()
  {
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   switch(dt.day_of_week)
     {
      case 1: return(InpTradeMon);
      case 2: return(InpTradeTue);
      case 3: return(InpTradeWed);
      case 4: return(InpTradeThu);
      case 5: return(InpTradeFri);
      default: return(false);  // Saturday / Sunday
     }
  }

//+------------------------------------------------------------------+
//| Do we already hold a position or pending order (our magic)?      |
//+------------------------------------------------------------------+
bool HaveActiveTrade()
  {
   for(int i = PositionsTotal()-1; i >= 0; i--)
      if(posInfo.SelectByIndex(i)
         && posInfo.Symbol()==_Symbol
         && posInfo.Magic()==InpMagic)
         return(true);

   for(int i = OrdersTotal()-1; i >= 0; i--)
      if(ordInfo.SelectByIndex(i)
         && ordInfo.Symbol()==_Symbol
         && ordInfo.Magic()==InpMagic)
         return(true);

   return(false);
  }

//+------------------------------------------------------------------+
//| Maintain pending orders: cancel on range retest / expiry         |
//+------------------------------------------------------------------+
void ManagePending()
  {
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);

   for(int i = OrdersTotal()-1; i >= 0; i--)
     {
      if(!ordInfo.SelectByIndex(i))                continue;
      if(ordInfo.Symbol()  != _Symbol)             continue;
      if(ordInfo.Magic()   != InpMagic)            continue;
      if(ordInfo.OrderType()!= ORDER_TYPE_BUY_STOP)continue;

      // (1) Retest of the range low -> the order's SL holds the range low
      if(InpCancelOnRangeTest)
        {
         double rangeLow = ordInfo.StopLoss();
         if(rangeLow > 0.0 && bid <= rangeLow)
           {
            if(trade.OrderDelete(ordInfo.Ticket()))
               PrintFormat("Pending #%I64u cancelled: range low %.*f retested",
                           ordInfo.Ticket(), _Digits, rangeLow);
            continue;
           }
        }

      // (2) Optional time-based expiry
      if(InpExpiryBars > 0)
        {
         long secs   = PeriodSeconds(InpTimeframe);
         long elapsed= (long)(TimeCurrent() - ordInfo.TimeSetup());
         if(secs > 0 && elapsed >= secs * InpExpiryBars)
           {
            if(trade.OrderDelete(ordInfo.Ticket()))
               PrintFormat("Pending #%I64u cancelled: expired after %d bars",
                           ordInfo.Ticket(), InpExpiryBars);
           }
        }
     }
  }

//+------------------------------------------------------------------+
//| Evaluate the pattern on closed bars and place a Buy Stop         |
//+------------------------------------------------------------------+
void TryPlaceOrder()
  {
   if(InpOneTradeAtTime && HaveActiveTrade())
      return;
   if(!DayAllowed())
      return;

   // bar 3 = reference, bar 2 = breakout, bar 1 = confirmation (last closed)
   double refLow   = iLow (_Symbol, InpTimeframe, 3);

   double brkLow   = iLow (_Symbol, InpTimeframe, 2);
   double brkOpen  = iOpen(_Symbol, InpTimeframe, 2);
   double brkClose = iClose(_Symbol, InpTimeframe, 2);

   double cnfHigh  = iHigh(_Symbol, InpTimeframe, 1);
   double cnfLow   = iLow (_Symbol, InpTimeframe, 1);
   double cnfOpen  = iOpen(_Symbol, InpTimeframe, 1);
   double cnfClose = iClose(_Symbol, InpTimeframe, 1);

   // --- breakout candle must break BELOW the reference low
   if(!(brkLow < refLow))
      return;
   if(InpBreakoutBearish && !(brkClose < brkOpen))
      return;
   if(InpRequireCloseBelow && !(brkClose < refLow))
      return;

   // --- confirmation candle must be BULLISH and CLOSE above the ref low
   if(!(cnfClose > cnfOpen))
      return;
   if(!(cnfClose > refLow))
      return;

   // --- build the trade
   double entry    = cnfHigh;                       // buy stop at confirmation high
   double rangeLow = MathMin(brkLow, cnfLow);       // spike / range low
   double risk     = entry - rangeLow;
   if(risk <= 0.0)
      return;

   double sl = rangeLow;
   double tp = entry + InpRR * risk;

   entry = NormalizeDouble(entry, _Digits);
   sl    = NormalizeDouble(sl,    _Digits);
   tp    = NormalizeDouble(tp,    _Digits);

   // --- validate as a genuine Buy Stop (must sit above ask + stops level)
   double ask        = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   long   stopsLevel = (long)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   double minDist    = stopsLevel * _Point;
   if(entry <= ask + minDist)
     {
      // breakout high already taken out (or too close) -> we missed it
      return;
     }

   double lots = CalcLots(entry, sl);
   if(lots <= 0.0)
     {
      Print("Lot size resolved to 0 - check risk inputs / symbol specs.");
      return;
     }

   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(InpSlippage);

   if(!trade.BuyStop(lots, entry, _Symbol, sl, tp, ORDER_TIME_GTC, 0, InpComment))
      PrintFormat("BuyStop failed: %d - %s",
                  trade.ResultRetcode(), trade.ResultRetcodeDescription());
   else
      PrintFormat("BuyStop placed: %.2f lots @ %.*f  SL %.*f  TP %.*f  (risk %.2f)",
                  lots, _Digits, entry, _Digits, sl, _Digits, tp, RiskMoney());
  }

//+------------------------------------------------------------------+
//| Desired risk amount in account currency for this trade           |
//+------------------------------------------------------------------+
double RiskMoney()
  {
   if(InpRiskMode == RISK_FIXED_DOLLAR)
      return(InpFixedDollar);
   return(AccountInfoDouble(ACCOUNT_EQUITY) * InpRiskPercent / 100.0);
  }

//+------------------------------------------------------------------+
//| Position size from stop distance and chosen risk mode            |
//+------------------------------------------------------------------+
double CalcLots(double entry, double sl)
  {
   double riskMoney = RiskMoney();
   double stopDist  = MathAbs(entry - sl);
   if(stopDist <= 0.0 || riskMoney <= 0.0)
      return(0.0);

   double tickSize  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   if(tickSize <= 0.0 || tickValue <= 0.0)
      return(0.0);

   // Money lost on 1.0 lot if the stop is hit
   double moneyPerLot = (stopDist / tickSize) * tickValue;
   if(moneyPerLot <= 0.0)
      return(0.0);

   double lots = riskMoney / moneyPerLot;

   // Normalise to broker volume constraints
   double minLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double step   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);

   if(step > 0.0)
      lots = MathFloor(lots / step) * step;

   lots = MathMax(minLot, MathMin(maxLot, lots));

   // Round to the step's decimal precision to avoid float artefacts
   int volDigits = 0;
   if(step > 0.0)
     {
      double s = step;
      while(s < 1.0 && volDigits < 8) { s *= 10.0; volDigits++; }
     }
   lots = NormalizeDouble(lots, volDigits);

   // If even the minimum lot exceeds desired risk, warn (caller still trades min)
   if(lots > 0.0 && (lots * moneyPerLot) > riskMoney * 1.5)
      PrintFormat("Note: min lot risks %.2f vs target %.2f (stop too tight for risk).",
                  lots * moneyPerLot, riskMoney);

   return(lots);
  }
//+------------------------------------------------------------------+