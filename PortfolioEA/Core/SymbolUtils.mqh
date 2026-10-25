//+------------------------------------------------------------------+
//| SymbolUtils.mqh                                                  |
//| Index-point <-> price conversion, shared verbatim across every    |
//| strategy engine (both source EAs -- ORB_Scalper_v2.mq5 and        |
//| NAS100_VWAP_Pullback_EA.mq5 -- carry an IDENTICAL private copy of |
//| this exact function; consolidated here rather than duplicated).   |
//+------------------------------------------------------------------+
#ifndef __PORTFOLIO_SYMBOLUTILS_MQH__
#define __PORTFOLIO_SYMBOLUTILS_MQH__

//+------------------------------------------------------------------+
//| 1 "index point" == 1.0 raw price unit (NOT SYMBOL_POINT) -- matches |
//| trader convention for index CFDs/futures (Entry=20000, TP=40      |
//| points -> Target=20040). Never a fixed digit multiplier; the      |
//| resulting distance is snapped to the broker's actual tick size so |
//| the order is always valid.                                        |
//+------------------------------------------------------------------+
double IndexPointsToPrice(const string symbol, const double indexPoints)
{
   double tickSize = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tickSize <= 0.0) tickSize = SymbolInfoDouble(symbol, SYMBOL_POINT);
   if(tickSize <= 0.0) return 0.0;
   double rawDistance = indexPoints * 1.0;
   double ticks = MathRound(rawDistance / tickSize);
   return ticks * tickSize;
}

//+------------------------------------------------------------------+
//| Ports SmashDay's IsMarketOpen(): true only during a real quoted     |
//| trading session for `symbol` right now (not disabled, and the       |
//| current time falls inside one of the symbol's own session windows). |
//| Guards pending-stop submission against placing orders while the     |
//| market is closed (weekend/holiday).                                 |
//+------------------------------------------------------------------+
bool IsMarketOpenForSymbol(const string symbol)
{
   if((ENUM_SYMBOL_TRADE_MODE)SymbolInfoInteger(symbol, SYMBOL_TRADE_MODE) == SYMBOL_TRADE_MODE_DISABLED) return false;
   MqlDateTime dt; TimeToStruct(TimeCurrent(), dt);
   ENUM_DAY_OF_WEEK dow = (ENUM_DAY_OF_WEEK)dt.day_of_week;
   int tod = dt.hour * 3600 + dt.min * 60 + dt.sec;
   datetime f, t;
   for(uint s = 0; SymbolInfoSessionTrade(symbol, dow, s, f, t); s++)
      if(tod >= (int)f && tod < (int)t) return true;
   return false;
}

//+------------------------------------------------------------------+
//| Ported from ORB_Scalper_v2.mq5's GetFillingMode(): detect which     |
//| order-filling mode `symbol` actually accepts. Needed for the raw     |
//| TRADE_ACTION_DEAL close in PositionUtils.mqh's ClosePositionByTicket |
//| (CTrade normally handles this internally via SetTypeFillingBySymbol, |
//| but a raw OrderSend outside any engine's own CTrade instance --      |
//| RiskManager's emergency flatten-all -- needs it set explicitly).     |
//+------------------------------------------------------------------+
ENUM_ORDER_TYPE_FILLING GetFillingModeForSymbol(const string symbol)
{
   long fillFlags = (long)SymbolInfoInteger(symbol, SYMBOL_FILLING_MODE);
   if((fillFlags & SYMBOL_FILLING_IOC) != 0) return ORDER_FILLING_IOC;
   if((fillFlags & SYMBOL_FILLING_FOK) != 0) return ORDER_FILLING_FOK;
   if((fillFlags & 4) != 0) return ORDER_FILLING_RETURN;
   return ORDER_FILLING_IOC;
}

#endif // __PORTFOLIO_SYMBOLUTILS_MQH__
