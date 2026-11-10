//+------------------------------------------------------------------+

//| LiquidityHunterDaily.mq5                                         |

//| Inputs use LH_ prefix to match LhDailyStrategy.mqh (portfolio). |

//+------------------------------------------------------------------+

#property copyright "Copyright 2024, MetaQuotes Ltd."

#property link      "https://www.mql5.com"

#property version   "1.00"

#property description "Daily Breakout EA; LH_* inputs align with Portfolio_OR_LH.mq5."



enum ENUM_TRAIL_MODE { TRAIL_POINTS = 0, TRAIL_ATR = 1 };

enum ENUM_TRAIL_START_MODE { TRAIL_START_BY_R = 0, TRAIL_START_BY_POINTS = 1 };



input group "=== Trading Settings ==="

input int    LH_MagicNumber = 123456;

input double LH_RiskPercent = 0.0;

input bool   LH_UseEquityForRisk = true;

input double LH_RiskAmount = 1000.0;

input double LH_StopLossPips = 1000.0;

input double LH_TakeProfitPips = 2000.0;

input int    LH_MaxOpenPositions = 2;



input group "=== Trading Time Settings ==="

input bool LH_TradeMonday = true;

input bool LH_TradeTuesday = true;

input bool LH_TradeWednesday = true;

input bool LH_TradeThursday = true;

input bool LH_TradeFriday = true;

input bool LH_TradeSaturday = false;

input bool LH_TradeSunday = false;



input group "=== Trailing Stop ==="

input bool   LH_Use_Trailing = true;

input bool   LH_Trail_Buy_Positions = true;

input ENUM_TRAIL_MODE LH_Trail_Mode = TRAIL_POINTS;

input ENUM_TRAIL_START_MODE LH_Trail_Start_Mode = TRAIL_START_BY_POINTS;

input double LH_Trail_Start_R = 0.15;

input int    LH_Trail_Start_Points = 200;

input int    LH_Trail_Points = 30;

input int    LH_Trail_ATR_Period = 14;

input double LH_Trail_ATR_Mult = 1.0;

input ENUM_TIMEFRAMES LH_Trail_ATR_TF = PERIOD_H1;

input int    LH_MinTrailHoldSeconds = 0;



input group "=== Risk Management ==="

input double LH_DailyDrawdownLimit = 20000.0;

input double LH_WeeklyDrawdownLimit = 40000.0;

input int    LH_MinPositionHoldTime = 0;



input group "=== Visualization Settings ==="

input bool   LH_ShowHighLowLines = false;

input color  LH_PreviousDayHighColor = clrRed;

input color  LH_PreviousDayLowColor = clrBlue;

input color  LH_StopLevelColor = clrGray;

input color  LH_TakeProfitColor = clrSkyBlue;

input int    LH_LineWidth = 2;



#include "../range breakout/LhDailyStrategy.mqh"



int OnInit()

{

   g_LhPortfolioRiskOn = false;

   if(StringLen(g_LhChartSymbol) < 1)

      g_LhChartSymbol = _Symbol;

   if(StringLen(g_LhObjPrefix) < 1)

      g_LhObjPrefix = "LH_";

   return Lh_OnInit();

}



void OnDeinit(const int reason) { Lh_OnDeinit(reason); }

void OnTick() { Lh_OnTick(); }



void OnTradeTransaction(const MqlTradeTransaction &trans,

                        const MqlTradeRequest &request,

                        const MqlTradeResult &result)

{

   Lh_OnTradeTransaction(trans, request, result);

}

