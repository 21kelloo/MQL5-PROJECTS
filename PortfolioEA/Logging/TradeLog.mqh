//+------------------------------------------------------------------+
//| TradeLog.mqh                                                     |
//| Every trade event is tagged with its owning strategy, e.g.        |
//| "[ORB-Trial39] BUY opened", "[VWAP] SELL opened", so later log     |
//| analysis can filter by strategy trivially.                        |
//+------------------------------------------------------------------+
#ifndef __PORTFOLIO_TRADELOG_MQH__
#define __PORTFOLIO_TRADELOG_MQH__

input bool InpVerboseLogging = false;   // false = trade events only; true = also filter-reject/debug detail

void LogTrade(const string tag, const string msg)
{
   PrintFormat("[%s] %s", tag, msg);
}

void LogDebug(const string tag, const string msg)
{
   if(InpVerboseLogging && !(bool)MQLInfoInteger(MQL_OPTIMIZATION))
      PrintFormat("[%s] %s", tag, msg);
}

#endif // __PORTFOLIO_TRADELOG_MQH__
