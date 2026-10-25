//+------------------------------------------------------------------+
//| RiskManager.mqh                                                  |
//| Portfolio-level safety gate -- separate from, and never touching, |
//| any strategy's signal logic. Every engine calls                   |
//| RiskManager.AllowNewTrade(...) immediately before opening a        |
//| position; a "no" simply skips that entry, exactly as if the        |
//| market had not offered a valid trade this bar. Nothing here can    |
//| change WHAT a strategy would have done, only WHETHER it is allowed |
//| to execute right now -- with ONE exception: the optional flatten    |
//| below actively CLOSES positions, because blocking new entries       |
//| alone does not stop an already-open position from bleeding PAST a   |
//| loss limit while price keeps moving against it.                     |
//|                                                                      |
//| Two DISTINCT limit types, each available in BOTH $ and % (whichever  |
//| of a pair is nonzero and triggers first wins -- set either, both,    |
//| or neither):                                                          |
//|   DAILY LOSS LIMIT   -- resets every session day; blocks new entries  |
//|                          for the REST OF THAT DAY only.                |
//|   MAX TOTAL DRAWDOWN -- STATIC, measured from the account's starting   |
//|                          equity the moment this EA was attached (NOT    |
//|                          a trailing peak -- profit built up since then  |
//|                          does not raise the floor); NEVER auto-resets   |
//|                          once breached (mirrors a real prop-firm         |
//|                          evaluation: breaching the overall max-DD rule   |
//|                          ends the account, not just the day) --          |
//|                          clearing it requires removing/re-attaching       |
//|                          the EA (or toggling InpTradingEnabled).          |
//+------------------------------------------------------------------+
#ifndef __PORTFOLIO_RISKMANAGER_MQH__
#define __PORTFOLIO_RISKMANAGER_MQH__

#include "..\Core\PositionUtils.mqh"
#include "..\Core\SessionUtils.mqh"
#include "..\Logging\TradeLog.mqh"

class CRiskManager
{
private:
   ulong    m_magics[];

   bool     m_tradingEnabled;
   int      m_maxOpenPositions;
   double   m_maxPortfolioRiskPct;      // % of equity allowed as SUM of open-position risk

   double   m_maxDailyLossPct;          // resets daily -- % of day-start equity (0 = no cap)
   double   m_maxDailyLossMoney;        // resets daily -- $ amount (0 = no cap)
   double   m_maxTotalDrawdownPct;      // NEVER resets -- % below STATIC starting equity (0 = no cap)
   double   m_maxTotalDrawdownMoney;    // NEVER resets -- $ amount below STATIC starting equity (0 = no cap)

   int      m_maxTradesPerDayPortfolio;
   bool     m_flattenOnLimitBreach;     // optional: also FORCE-CLOSE everything the instant EITHER limit above is breached
   int      m_deviationPoints;          // slippage allowance for the emergency flatten's market close

   int      m_dayKey;
   double   m_dayStartEquity;
   int      m_tradesToday;
   bool     m_dailyLossBlocked;
   bool     m_flattenedToday;

   double   m_baselineEquity;           // captured ONCE at Init(), never updated -- the STATIC floor reference
   bool     m_maxDrawdownBreached;      // PERMANENT once true (see header note)
   bool     m_flattenedForMaxDrawdown;

public:
   // No symbol parameter -- this EA now trades multiple symbols at once
   // (NAS100/USTEC for ORB+VWAP, gold for SmashDay+GoldSpring). Position/
   // exposure aggregation reads each position's OWN symbol directly; see
   // Core/PositionUtils.mqh's CountPositionsAcrossMagics/
   // SumOpenRiskAcrossMagics.
   void Init(const ulong &magics[],
             const bool tradingEnabled, const int maxOpenPositions,
             const double maxPortfolioRiskPct,
             const double maxDailyLossPct, const double maxDailyLossMoney,
             const double maxTotalDrawdownPct, const double maxTotalDrawdownMoney,
             const int maxTradesPerDayPortfolio,
             const bool flattenOnLimitBreach, const int deviationPoints)
   {
      ArrayResize(m_magics, ArraySize(magics));
      ArrayCopy(m_magics, magics);

      m_tradingEnabled            = tradingEnabled;
      m_maxOpenPositions          = maxOpenPositions;
      m_maxPortfolioRiskPct       = maxPortfolioRiskPct;
      m_maxDailyLossPct           = maxDailyLossPct;
      m_maxDailyLossMoney         = maxDailyLossMoney;
      m_maxTotalDrawdownPct       = maxTotalDrawdownPct;
      m_maxTotalDrawdownMoney     = maxTotalDrawdownMoney;
      m_maxTradesPerDayPortfolio  = maxTradesPerDayPortfolio;
      m_flattenOnLimitBreach      = flattenOnLimitBreach;
      m_deviationPoints           = deviationPoints;

      m_dayKey = 0;
      m_dayStartEquity = 0.0;
      m_tradesToday = 0;
      m_dailyLossBlocked = false;
      m_flattenedToday = false;

      m_baselineEquity = AccountInfoDouble(ACCOUNT_EQUITY);   // fixed forever from here -- see header note
      m_maxDrawdownBreached = false;
      m_flattenedForMaxDrawdown = false;
   }

   // Call once per tick, before any strategy's own logic runs.
   void OnTick()
   {
      int todayKey = DateKeyFromBroker(TimeCurrent());
      if(todayKey != m_dayKey)
      {
         m_dayKey = todayKey;
         m_dayStartEquity = AccountInfoDouble(ACCOUNT_EQUITY);
         m_tradesToday = 0;
         m_dailyLossBlocked = false;
         m_flattenedToday = false;
      }

      double eq = AccountInfoDouble(ACCOUNT_EQUITY);

      // -- Daily loss limit (resets every day) --
      if(m_dayStartEquity > 0.0)
      {
         if(m_maxDailyLossPct > 0.0)
         {
            double ddPct = (eq - m_dayStartEquity) / m_dayStartEquity * 100.0;
            if(ddPct <= -MathAbs(m_maxDailyLossPct)) m_dailyLossBlocked = true;
         }
         if(m_maxDailyLossMoney > 0.0)
         {
            if(eq - m_dayStartEquity <= -MathAbs(m_maxDailyLossMoney)) m_dailyLossBlocked = true;
         }
      }
      if(m_dailyLossBlocked && m_flattenOnLimitBreach && !m_flattenedToday)
      {
         m_flattenedToday = true;
         int closed = 0, cancelled = 0;
         FlattenAllForMagics(m_magics, m_deviationPoints, closed, cancelled);
         LogTrade("RiskManager", StringFormat(
            "DAILY LOSS LIMIT BREACHED -- flattened %d position(s), cancelled %d pending order(s). Trading resumes next session day.",
            closed, cancelled));
      }

      // -- Max total drawdown (STATIC from starting equity, NEVER auto-resets) --
      if(!m_maxDrawdownBreached)
      {
         if(m_maxTotalDrawdownPct > 0.0 && m_baselineEquity > 0.0)
         {
            double ddPct = (eq - m_baselineEquity) / m_baselineEquity * 100.0;
            if(ddPct <= -MathAbs(m_maxTotalDrawdownPct)) m_maxDrawdownBreached = true;
         }
         if(m_maxTotalDrawdownMoney > 0.0)
         {
            if(eq - m_baselineEquity <= -MathAbs(m_maxTotalDrawdownMoney)) m_maxDrawdownBreached = true;
         }
         if(m_maxDrawdownBreached)
            LogTrade("RiskManager", StringFormat(
               "MAX TOTAL DRAWDOWN BREACHED (starting equity %.2f -> now %.2f) -- ALL new trading permanently blocked until this EA is removed/re-attached.",
               m_baselineEquity, eq));
      }
      if(m_maxDrawdownBreached && m_flattenOnLimitBreach && !m_flattenedForMaxDrawdown)
      {
         m_flattenedForMaxDrawdown = true;
         int closed = 0, cancelled = 0;
         FlattenAllForMagics(m_magics, m_deviationPoints, closed, cancelled);
         LogTrade("RiskManager", StringFormat(
            "MAX TOTAL DRAWDOWN flatten -- closed %d position(s), cancelled %d pending order(s).", closed, cancelled));
      }
   }

   // proposedRiskMoney: the $ this NEW trade would lose if its stop is
   // hit (slDist * moneyPerPoint * lots), so the portfolio exposure cap
   // accounts for the trade about to be opened, not just existing ones.
   bool AllowNewTrade(const double proposedRiskMoney, string &blockReasonOut)
   {
      blockReasonOut = "";
      if(!m_tradingEnabled)                     { blockReasonOut = "Trading disabled (kill switch)"; return false; }
      if(m_maxDrawdownBreached)                  { blockReasonOut = "Max total drawdown breached (permanent block)"; return false; }
      if(m_dailyLossBlocked)                      { blockReasonOut = "Daily loss limit reached"; return false; }
      if(m_maxTradesPerDayPortfolio > 0 && m_tradesToday >= m_maxTradesPerDayPortfolio)
                                                  { blockReasonOut = "Portfolio max trades/day reached"; return false; }

      int openCount = CountPositionsAcrossMagics(m_magics);
      if(m_maxOpenPositions > 0 && openCount >= m_maxOpenPositions)
                                                  { blockReasonOut = "Portfolio max open positions reached"; return false; }

      if(m_maxPortfolioRiskPct > 0.0)
      {
         double equity = AccountInfoDouble(ACCOUNT_EQUITY);
         double existingRisk = SumOpenRiskAcrossMagics(m_magics);
         double totalRiskPct = (equity > 0.0) ? (existingRisk + proposedRiskMoney) / equity * 100.0 : 0.0;
         if(totalRiskPct > m_maxPortfolioRiskPct)
                                                  { blockReasonOut = "Portfolio max risk % exceeded"; return false; }
      }

      return true;
   }

   // Called by an engine right after it successfully opens a position.
   void RegisterTradeOpened() { m_tradesToday++; }

   int    TradesToday()          const { return m_tradesToday; }
   bool   DailyLossBlocked()     const { return m_dailyLossBlocked; }
   bool   MaxDrawdownBreached()  const { return m_maxDrawdownBreached; }
   bool   TradingEnabled()       const { return m_tradingEnabled; }
   double DayStartEquity()       const { return m_dayStartEquity; }
   double BaselineEquity()       const { return m_baselineEquity; }
};

#endif // __PORTFOLIO_RISKMANAGER_MQH__
