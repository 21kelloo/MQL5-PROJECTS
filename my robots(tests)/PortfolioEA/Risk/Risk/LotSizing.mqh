//+------------------------------------------------------------------+
//| LotSizing.mqh                                                    |
//| Shared position-sizing utility. Generalizes the near-identical    |
//| CalcLotSize() duplicated in both source EAs into ONE function used |
//| by every strategy engine, driven by the portfolio-level risk       |
//| settings (see Risk/RiskManager.mqh) rather than a per-strategy     |
//| input -- this is the "risk/lot-size can change without touching   |
//| strategy logic" separation the spec calls for. Each engine still   |
//| computes its OWN stop-loss DISTANCE from its own (hardcoded)       |
//| stop logic; only the money-to-lots conversion is shared.           |
//+------------------------------------------------------------------+
#ifndef __PORTFOLIO_LOTSIZING_MQH__
#define __PORTFOLIO_LOTSIZING_MQH__

#include "..\Core\Types.mqh"

//+------------------------------------------------------------------+
//| slDistIndexPts: stop-loss distance in INDEX POINTS (== raw price   |
//| units, this project's convention -- see SymbolUtils.mqh). Returns  |
//| a lot size normalized to the symbol's volume step/min/max and      |
//| clamped so the required margin does not exceed free margin.        |
//+------------------------------------------------------------------+
double CalcLotSize(const string symbol, const ERiskMode riskMode,
                    const double fixedLots, const double fixedDollarRisk, const double riskPercent,
                    const double slDistIndexPts)
{
   double lots = fixedLots;

   if(riskMode != RISK_FIXED_LOTS)
   {
      double tickValue = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_VALUE);
      double tickSize  = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_SIZE);
      if(tickSize <= 0.0) tickSize = SymbolInfoDouble(symbol, SYMBOL_POINT);
      if(tickValue <= 0.0 || tickSize <= 0.0 || slDistIndexPts <= 0.0)
         return 0.0;

      double moneyPerIndexPointPerLot = tickValue / tickSize;
      double riskMoney = (riskMode == RISK_FIXED_DOLLAR)
                          ? fixedDollarRisk
                          : AccountInfoDouble(ACCOUNT_EQUITY) * riskPercent / 100.0;

      double denom = slDistIndexPts * moneyPerIndexPointPerLot;
      lots = (denom > 0.0) ? (riskMoney / denom) : fixedLots;
   }

   double minLot  = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MIN);
   double maxLot  = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MAX);
   double lotStep = SymbolInfoDouble(symbol, SYMBOL_VOLUME_STEP);
   if(lotStep <= 0.0) lotStep = 0.01;

   lots = MathFloor(lots / lotStep) * lotStep;
   lots = MathMax(lots, minLot);
   lots = MathMin(lots, maxLot);
   if(lots <= 0.0) return 0.0;

   // Margin guard: never size a position the account can't actually
   // afford (ported from ORB_Scalper_v2.mq5's CalcLotSize).
   double ask = SymbolInfoDouble(symbol, SYMBOL_ASK);
   double margin = 0.0;
   if(ask > 0.0 && OrderCalcMargin(ORDER_TYPE_BUY, symbol, lots, ask, margin))
   {
      double freeMargin = AccountInfoDouble(ACCOUNT_MARGIN_FREE);
      if(margin > freeMargin && margin > 0.0)
      {
         lots = MathFloor(freeMargin / margin * lots / lotStep) * lotStep;
         lots = MathMax(lots, minLot);
      }
   }

   return NormalizeDouble(lots, 2);
}

#endif // __PORTFOLIO_LOTSIZING_MQH__
