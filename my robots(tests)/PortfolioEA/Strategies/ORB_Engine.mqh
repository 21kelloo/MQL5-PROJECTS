//+------------------------------------------------------------------+
//| ORB_Engine.mqh                                                   |
//| ONE reusable ORB engine class, driven entirely by a hardcoded      |
//| SOrbTrialParams struct (see ORB_TrialParams.mqh) -- Trial39/16/6   |
//| are three independent INSTANCES of this same class, not three      |
//| copy-pasted files, so the logic can never drift between them.      |
//|                                                                    |
//| Ports the VALIDATED quant_research/strategies/orb_scalper.py       |
//| (ORBScalperStrategy) behavior -- per the user's explicit decision, |
//| NOT the raw ORB_Scalper_v2.mq5 EA's behavior (see the plan doc /   |
//| final report for why the two differ and are not interchangeable). |
//| The one piece reused directly from ORB_Scalper_v2.mq5 is the      |
//| Opening-Range bar-scan mechanism (ComputeOpeningRange), which is   |
//| numerically identical to the Python engine's M1-accumulation for   |
//| a session-aligned or_duration -- a safe, EA-idiomatic substitution,|
//| not a behavior change.                                             |
//|                                                                    |
//| SCOPE NOTE (see final report "Known limitations"): ORBScalperStrategy |
//| is a much larger research framework (optional trend/EMA/VWAP/ATR/  |
//| volatility/volume/day-of-week filters, breakeven, trailing,        |
//| time-stop, daily profit-target/loss-limit, stop-after-mode, and     |
//| "touch"/"next_bar_confirm" trigger modes). ALL of these sit at      |
//| their OFF/disabled/no-op default for Trial 39, 16 AND 6 (verified   |
//| directly against run_orb_is_oos.py's fixed_params={} and            |
//| ORBScalperStrategy.param_space() defaults) -- so none of that       |
//| machinery is reachable by any of the three finalized trials, and    |
//| is deliberately NOT implemented here rather than built as dead      |
//| code. Only the ACTIVE behavior is ported: close-only breakout       |
//| trigger, fixed-points SL, fixed-points/risk:reward TP, numeric      |
//| max-trades/losses-per-day, and force-close at session end.          |
//+------------------------------------------------------------------+
#ifndef __PORTFOLIO_ORB_ENGINE_MQH__
#define __PORTFOLIO_ORB_ENGINE_MQH__

#include <Trade\Trade.mqh>
#include "..\Core\Types.mqh"
#include "..\Core\SymbolUtils.mqh"
#include "..\Core\SessionUtils.mqh"
#include "..\Core\PositionUtils.mqh"
#include "..\Risk\LotSizing.mqh"
#include "..\Risk\RiskManager.mqh"
#include "..\Logging\TradeLog.mqh"

class COrbEngine
{
private:
   SOrbTrialParams m_p;
   string          m_symbol;
   CTrade          m_trade;
   CRiskManager   *m_risk;         // shared, portfolio-level -- NOT owned by this engine
   ERiskMode       m_riskMode;
   double          m_fixedLots, m_fixedDollarRisk, m_riskPercent;
   int             m_deviationPoints;

   // -- per-day state --
   int      m_sessionDateKey;
   double   m_orHigh, m_orLow;
   int      m_orYmd;
   bool     m_orComputed;
   datetime m_orStartBrk, m_orEndBrk;
   int      m_tradesToday, m_lossesToday;
   double   m_dailyRealizedPnl;

   // -- breakout-bar new-bar detector --
   datetime m_lastProcessedBarTime;

   SSessionTimes ActiveSession() { return GetActiveSession(m_p.summerSession, m_p.winterSession); }

   void ResetIfNewDay()
   {
      int todayKey = DateKeyFromBroker(TimeCurrent());
      if(todayKey == m_sessionDateKey) return;

      m_sessionDateKey   = todayKey;
      m_orHigh = 0.0; m_orLow = 0.0; m_orYmd = 0; m_orComputed = false;
      m_orStartBrk = 0; m_orEndBrk = 0;
      m_tradesToday = 0; m_lossesToday = 0;
      m_dailyRealizedPnl = 0.0;
      m_lastProcessedBarTime = 0;
      LogDebug(m_p.label, StringFormat("New session day key=%d season=%s", todayKey, SeasonTag()));
   }

   // Reused mechanism from ORB_Scalper_v2.mq5::ComputeOpeningRange() --
   // scans the breakout timeframe's own bars once the window has closed
   // (numerically identical to the validated engine's M1 accumulation
   // for a session-aligned or_duration_minutes).
   bool ComputeOpeningRange()
   {
      int todayKey = DateKeyFromBroker(TimeCurrent());
      if(m_orComputed && m_orYmd == todayKey) return true;

      SSessionTimes s = ActiveSession();
      datetime orStartBrk = GetTodayTimeAt(s.openMin);
      datetime orEndBrk   = orStartBrk + m_p.orDurationMinutes * 60;
      m_orStartBrk = orStartBrk; m_orEndBrk = orEndBrk;

      double hi = -DBL_MAX, lo = DBL_MAX;
      bool found = false;
      const int maxBars = 5000;
      for(int i = 1; i <= maxBars; i++)
      {
         datetime bt = iTime(m_symbol, m_p.breakoutTf, i);
         if(bt <= 0) break;
         if(bt < orStartBrk) break;
         if(bt >= orEndBrk) continue;

         double h = iHigh(m_symbol, m_p.breakoutTf, i);
         double l = iLow(m_symbol, m_p.breakoutTf, i);
         if(h <= 0.0 || l <= 0.0) continue;
         if(h > hi) hi = h;
         if(l < lo) lo = l;
         found = true;
      }
      if(!found) return false;

      int dg = (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS);
      m_orHigh = NormalizeDouble(hi, dg);
      m_orLow  = NormalizeDouble(lo, dg);
      m_orYmd  = todayKey;
      m_orComputed = true;
      LogDebug(m_p.label, StringFormat("OR computed: High=%.5f Low=%.5f RangeIdxPts=%.1f",
               m_orHigh, m_orLow, m_orHigh - m_orLow));
      return true;
   }

   bool IsAfterOrWindow()
   {
      SSessionTimes s = ActiveSession();
      int orEndMin = s.openMin + m_p.orDurationMinutes;
      return CurrentMinutesOfDay() >= orEndMin;
   }

   // -- Entry gating -- ports _is_entry_allowed() (active checks only) --
   bool IsEntryAllowed(string &reasonOut)
   {
      if(PositionExistsForMagic(m_symbol, m_p.magic))       { reasonOut = "Position already open"; return false; }
      if(!m_orComputed)                                     { reasonOut = "OR not yet computed"; return false; }

      SSessionTimes s = ActiveSession();
      int orEndMin = s.openMin + m_p.orDurationMinutes;
      int nowMin = CurrentMinutesOfDay();
      if(nowMin < orEndMin || nowMin >= s.cutoffMin)         { reasonOut = "Outside entry window"; return false; }

      if(m_tradesToday >= m_p.maxTradesPerDay)                { reasonOut = "Max trades/day reached"; return false; }
      if(m_lossesToday >= m_p.maxLossesPerDay)                { reasonOut = "Max losses/day reached"; return false; }
      return true;
   }

   // -- SL/TP -- ports _calc_sl()/_calc_tp() (both real modes) --
   bool CalcSlTp(const int dir, const double entryPrice, double &slOut, double &tpOut, double &slDistOut)
   {
      int dg = (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS);
      double slDist;

      if(m_p.slMode == ORB_SL_RANGE_EDGE)
      {
         double buf = IndexPointsToPrice(m_symbol, m_p.slBufferPoints);
         slOut = (dir > 0) ? NormalizeDouble(m_orLow - buf, dg) : NormalizeDouble(m_orHigh + buf, dg);
         slDist = MathAbs(entryPrice - slOut);
      }
      else // ORB_SL_FIXED_POINTS
      {
         slDist = IndexPointsToPrice(m_symbol, m_p.fixedSlPoints);
         slOut = (dir > 0) ? NormalizeDouble(entryPrice - slDist, dg) : NormalizeDouble(entryPrice + slDist, dg);
      }
      slDistOut = slDist;
      if(slDist <= 0.0) return false;

      double tpDist;
      if(m_p.tpMode == ORB_TP_RISK_REWARD)
         tpDist = slDist * m_p.tpRiskReward;
      else // ORB_TP_FIXED_POINTS
         tpDist = IndexPointsToPrice(m_symbol, m_p.fixedTpPoints);

      tpOut = (dir > 0) ? NormalizeDouble(entryPrice + tpDist, dg) : NormalizeDouble(entryPrice - tpDist, dg);
      return true;
   }

   void TryEnterTrade(const int dir)
   {
      string reason = "";
      if(!IsEntryAllowed(reason)) { LogDebug(m_p.label, "Entry skipped: " + reason); return; }

      double entryPrice = (dir > 0) ? SymbolInfoDouble(m_symbol, SYMBOL_ASK) : SymbolInfoDouble(m_symbol, SYMBOL_BID);
      if(entryPrice <= 0.0) return;

      double sl, tp, slDist;
      if(!CalcSlTp(dir, entryPrice, sl, tp, slDist)) return;

      double lots = CalcLotSize(m_symbol, m_riskMode, m_fixedLots, m_fixedDollarRisk, m_riskPercent, slDist);
      if(lots <= 0.0) { LogDebug(m_p.label, "Entry skipped: lot size computed as 0"); return; }

      double tickValue = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_VALUE);
      double tickSize  = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_SIZE);
      double proposedRisk = (tickSize > 0.0) ? (slDist / tickSize * tickValue * lots) : 0.0;

      string blockReason = "";
      if(!m_risk.AllowNewTrade(proposedRisk, blockReason))
      { LogDebug(m_p.label, "Entry skipped (portfolio risk gate): " + blockReason); return; }

      m_trade.SetExpertMagicNumber(m_p.magic);
      m_trade.SetDeviationInPoints(m_deviationPoints);

      bool ok = (dir > 0)
                ? m_trade.Buy(lots, m_symbol, 0.0, sl, tp, m_p.comment)
                : m_trade.Sell(lots, m_symbol, 0.0, sl, tp, m_p.comment);

      if(ok)
      {
         m_tradesToday++;
         m_risk.RegisterTradeOpened();
         LogTrade(m_p.label, StringFormat("%s opened: lots=%.2f entry=%.5f SL=%.5f TP=%.5f (trades today %d/%d)",
                  (dir > 0 ? "BUY" : "SELL"), lots, entryPrice, sl, tp, m_tradesToday, m_p.maxTradesPerDay));
      }
      else
         LogTrade(m_p.label, "Entry FAILED: " + m_trade.ResultRetcodeDescription());
   }

   // -- Breakout trigger -- ports _process_breakout_bar_close(), mode="close" only --
   void ProcessBreakoutBarClose()
   {
      if(!m_orComputed || PositionExistsForMagic(m_symbol, m_p.magic)) return;

      double close1 = iClose(m_symbol, m_p.breakoutTf, 1);
      if(close1 <= 0.0) return;

      double beyond = IndexPointsToPrice(m_symbol, m_p.breakoutBeyondPoints);
      bool longBreak  = close1 > (m_orHigh + beyond);
      bool shortBreak = close1 < (m_orLow  - beyond);

      if(longBreak && !shortBreak)       TryEnterTrade(1);
      else if(shortBreak && !longBreak)  TryEnterTrade(-1);
   }

   void CheckForceClose()
   {
      if(!m_p.forceCloseEnabled) return;
      SSessionTimes s = ActiveSession();
      if(CurrentMinutesOfDay() >= s.forceCloseMin && PositionExistsForMagic(m_symbol, m_p.magic))
      {
         ulong ticket = GetPositionTicketForMagic(m_symbol, m_p.magic);
         if(ticket != 0 && m_trade.PositionClose(ticket))
            LogTrade(m_p.label, "Force-closed at session end.");
      }
   }

public:
   void Init(const SOrbTrialParams &params, const string symbol, CRiskManager *riskMgr,
             const ERiskMode riskMode, const double fixedLots, const double fixedDollarRisk,
             const double riskPercent, const int deviationPoints)
   {
      m_p = params;
      m_symbol = symbol;
      m_risk = riskMgr;
      m_riskMode = riskMode;
      m_fixedLots = fixedLots; m_fixedDollarRisk = fixedDollarRisk; m_riskPercent = riskPercent;
      m_deviationPoints = deviationPoints;

      m_sessionDateKey = 0;
      m_orHigh = 0.0; m_orLow = 0.0; m_orYmd = 0; m_orComputed = false;
      m_tradesToday = 0; m_lossesToday = 0; m_dailyRealizedPnl = 0.0;
      m_lastProcessedBarTime = 0;
   }

   void OnTick()
   {
      ResetIfNewDay();
      if(IsAfterOrWindow()) ComputeOpeningRange();

      datetime curBarTime = iTime(m_symbol, m_p.breakoutTf, 0);
      if(curBarTime != m_lastProcessedBarTime)
      {
         m_lastProcessedBarTime = curBarTime;
         ProcessBreakoutBarClose();
      }

      CheckForceClose();
   }

   // Called by the EA's OnTradeTransaction dispatcher for deals matching m_p.magic.
   void OnDealClosed(const double netProfit)
   {
      m_dailyRealizedPnl += netProfit;
      if(netProfit < 0.0) m_lossesToday++;
   }

   // -- Dashboard/reporting accessors --
   string   Label()          const { return m_p.label; }
   ulong    Magic()           const { return m_p.magic; }
   bool     OrComputed()       const { return m_orComputed; }
   double   OrHigh()            const { return m_orHigh; }
   double   OrLow()              const { return m_orLow; }
   int      TradesToday()         const { return m_tradesToday; }
   int      LossesToday()          const { return m_lossesToday; }
   double   DailyRealizedPnl()      const { return m_dailyRealizedPnl; }
   bool     HasOpenPosition()        { return PositionExistsForMagic(m_symbol, m_p.magic); }
   double   OpenFloatingPnl()
   {
      ulong ticket = GetPositionTicketForMagic(m_symbol, m_p.magic);
      if(ticket == 0 || !PositionSelectByTicket(ticket)) return 0.0;
      return PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
   }
};

#endif // __PORTFOLIO_ORB_ENGINE_MQH__
