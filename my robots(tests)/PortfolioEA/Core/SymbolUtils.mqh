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

#endif // __PORTFOLIO_SYMBOLUTILS_MQH__
