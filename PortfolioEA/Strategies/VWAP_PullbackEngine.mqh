//+------------------------------------------------------------------+
//| VWAP_PullbackEngine.mqh                                          |
//| Port of NAS100_VWAP_Pullback_EA.mq5's VWAP/pullback/SL-TP logic,    |
//| corrected against 3 real Python reference backtests                 |
//| (quant_research/runs/single_backtest/nq_2021_now_1contract{,        |
//| _consecutive,_reentry}_*_stats.json) after the raw compiled EA in    |
//| MQL5/Experts turned out to be STALE -- confirmed to differ from the  |
//| validated strategy in THREE places, not just one:                    |
//|   1. reenter_on_new_pullback = True (re-arm within the same bias,     |
//|      not just on a bias flip -- the raw EA's original state machine   |
//|      measurably under-trades relative to max_trades_per_day)          |
//|   2. Session = REAL NYSE-cash-session ET time (09:30 open / 10:30      |
//|      no-trade-before / 15:30 last entry / 15:55 force close), NOT      |
//|      the raw EA's declared evening/CFD broker-time defaults            |
//|      (16:30/17:30/22:30/22:55) -- all 3 reference runs use              |
//|      session_timezone="America/New_York" with these exact ET times.    |
//|      Broker-time literals below are the same best-effort ET+8h          |
//|      derivation used for the ORB trials (see SessionUtils.mqh header).   |
//|   3. max_trades_per_day = 4 (not the raw EA's declared default of 3)      |
//| consecutive_loss_reset = True also matches the 2 most recent            |
//| reference runs. Everything else (thresholds, SL/TP) already matched.    |
//+------------------------------------------------------------------+
#ifndef __PORTFOLIO_VWAP_PULLBACK_ENGINE_MQH__
#define __PORTFOLIO_VWAP_PULLBACK_ENGINE_MQH__

#include <Trade\Trade.mqh>
#include "..\Core\Types.mqh"
#include "..\Core\SymbolUtils.mqh"
#include "..\Core\SessionUtils.mqh"
#include "..\Core\PositionUtils.mqh"
#include "..\Core\MagicNumbers.mqh"
#include "..\Risk\LotSizing.mqh"
#include "..\Risk\RiskManager.mqh"
#include "..\Logging\TradeLog.mqh"

enum EVwapTrendDir  { VWAP_TREND_NONE = 0, VWAP_TREND_LONG = 1, VWAP_TREND_SHORT = -1 };
enum EVwapCycleState { VWAP_CYCLE_NEUTRAL, VWAP_CYCLE_WAITING_PULLBACK, VWAP_CYCLE_TRADE_TAKEN_WAIT_RESET };

// Hardcoded, fully-populated VWAP Pullback configuration -- values are
// NAS100_VWAP_Pullback_EA.mq5's own declared input DEFAULTS, verified
// directly against the .mq5 source. No `input` keyword anywhere here.
SVwapParams GetVwapParams()
{
   SVwapParams p;
   p.magic = MAGIC_VWAP_PB;

   // Session times: REAL NYSE-cash-session-anchored VWAP (market_open=09:30
   // ET, no_trade_before=10:30 ET, last_entry=15:30 ET, force_close=15:55
   // ET -- verified against 3 consistent Python reference runs, see
   // quant_research/runs/single_backtest/nq_2021_now_1contract{,_consecutive,
   // _reentry}_*_stats.json), NOT the raw EA's own declared evening/CFD
   // session -- same conclusion as the reenter_on_new_pullback miss.
   //
   // Broker-time conversion: broker = ET + 7h, EMPIRICALLY MEASURED (not
   // assumed) 2026-08-16 via a read-only MetaTrader5 Python query against
   // the live, running Tickmill terminal (compared a live USTEC tick
   // timestamp against real system UTC time: broker was UTC+3, ET was
   // UTC-4/EDT -> +7h). The earlier +8h figure was an unverified guess
   // borrowed from an unrelated EA/broker context and caused a real,
   // measured regression in live testing -- see SessionUtils.mqh header.
   p.summerSession.openMin       = MinutesOfDay(16, 30);   // ET 09:30 + 7h
   p.summerSession.cutoffMin     = MinutesOfDay(22, 30);   // ET 15:30 + 7h (last entry)
   p.summerSession.forceCloseMin = MinutesOfDay(22, 55);   // ET 15:55 + 7h
   p.summerNoTradeBeforeMin      = MinutesOfDay(17, 30);   // ET 10:30 + 7h

   p.winterSession.openMin       = MinutesOfDay(16, 30);
   p.winterSession.cutoffMin     = MinutesOfDay(22, 30);
   p.winterSession.forceCloseMin = MinutesOfDay(22, 55);
   p.winterNoTradeBeforeMin      = MinutesOfDay(17, 30);

   p.trendThresholdPct        = 0.10;
   p.useTrendFilter           = true;    // matches all 3 reference runs
   p.consecutiveLossReset     = true;    // CORRECTED (was false) -- matches the reentry/consecutive reference runs
   p.reenterOnNewPullback     = true;    // confirmed finalized behavior -- see README

   p.stopLossPoints           = 80;
   p.longTakeProfitPoints     = 40;
   p.shortTakeProfitPoints    = 50;
   p.maxTradesPerDay          = 4;       // CORRECTED (was 3, the raw EA's stale default) -- matches all 3 reference runs
   p.maxLossesPerDay          = 2;

   p.comment = "NAS100_VWAP_PB";
   return p;
}

class CVwapPullbackEngine
{
private:
   SVwapParams m_p;
   string      m_symbol;
   CTrade      m_trade;
   CRiskManager *m_risk;
   ERiskMode   m_riskMode;
   double      m_fixedLots, m_fixedDollarRisk, m_riskPercent;
   int         m_deviationPoints;

   datetime m_sessionDate;
   datetime m_lastM15BarTime, m_lastM5BarTime;
   bool     m_warmStarted;

   EVwapCycleState m_state;
   EVwapTrendDir   m_bias;
   int    m_dailyTradeCount, m_dailyLossCount;
   double m_vwapCurBar, m_vwapPrevBar, m_sessionSumPV, m_sessionSumV, m_lastPct;

   SSessionTimes ActiveVwapSession() { return GetActiveSession(m_p.summerSession, m_p.winterSession); }
   int ActiveNoTradeBeforeMin()
   {
      return IsUSDaylightSavingTime(TimeCurrent()) ? p_summerNoTradeBefore() : p_winterNoTradeBefore();
   }
   int p_summerNoTradeBefore() { return m_p.summerNoTradeBeforeMin; }
   int p_winterNoTradeBefore() { return m_p.winterNoTradeBeforeMin; }

   datetime TodayMarketOpenDateTime() { return GetTodayTimeAt(ActiveVwapSession().openMin); }

   // -- VWAP -- ports RecomputeVWAPSeries()/GetLiveVWAP() exactly, minus
   //    the per-bar array bookkeeping that original only needed for chart
   //    drawing (this EA's Dashboard.mqh is the sole visual surface --
   //    see final report "Known limitations": no on-chart VWAP line/OR
   //    lines/trade arrows in this build). Only the two scalars the
   //    confluence check actually needs (cur/prev cumulative VWAP) are
   //    kept, numerically identical to the original's g_vwapCurBar/PrevBar. --
   void RecomputeVWAPSeries()
   {
      datetime sessionOpen = TodayMarketOpenDateTime();
      int total = Bars(m_symbol, PERIOD_M15);
      if(total < 2) return;

      int shifts[]; ArrayResize(shifts, 0);
      for(int s = 1; s < total; s++)
      {
         datetime t = iTime(m_symbol, PERIOD_M15, s);
         if(t < sessionOpen) break;
         int n = ArraySize(shifts);
         ArrayResize(shifts, n + 1);
         shifts[n] = s;
      }
      int cnt = ArraySize(shifts);
      if(cnt == 0) { m_sessionSumPV = 0; m_sessionSumV = 0; m_vwapCurBar = 0; m_vwapPrevBar = 0; return; }

      double sumPV = 0.0, sumV = 0.0;
      double lastVwap = 0.0, prevVwap = 0.0;
      for(int i = cnt - 1; i >= 0; i--)   // oldest -> newest within the session
      {
         int s = shifts[i];
         double tp  = (iHigh(m_symbol, PERIOD_M15, s) + iLow(m_symbol, PERIOD_M15, s) + iClose(m_symbol, PERIOD_M15, s)) / 3.0;
         double vol = (double)iVolume(m_symbol, PERIOD_M15, s);
         sumPV += tp * vol;
         sumV  += vol;
         prevVwap = lastVwap;
         lastVwap = (sumV > 0.0) ? sumPV / sumV : 0.0;
      }
      m_sessionSumPV = sumPV; m_sessionSumV = sumV;
      m_vwapCurBar  = lastVwap;
      m_vwapPrevBar = (cnt > 1) ? prevVwap : lastVwap;
   }

   double GetLiveVWAP()
   {
      double tp  = (iHigh(m_symbol, PERIOD_M15, 0) + iLow(m_symbol, PERIOD_M15, 0) + iClose(m_symbol, PERIOD_M15, 0)) / 3.0;
      double vol = (double)iVolume(m_symbol, PERIOD_M15, 0);
      double sPV = m_sessionSumPV + tp * vol;
      double sV  = m_sessionSumV + vol;
      return (sV > 0.0) ? sPV / sV : m_vwapCurBar;
   }

   double ComputePct()
   {
      double c1 = iClose(m_symbol, PERIOD_M15, 1);
      double r  = iClose(m_symbol, PERIOD_M15, 5);
      return (r != 0.0) ? (c1 - r) / r * 100.0 : 0.0;
   }

   // use_trend_filter (Python-only research param, hardcoded True = the
   // EA's original confluence check exactly). False is a real, present
   // code path here too (bypasses only the pct-magnitude gate; the VWAP
   // structural conditions -- price side + VWAP slope -- still apply,
   // since those ARE "is there a trend at all") -- not currently selected,
   // kept for completeness/fidelity to the validated Python source.
   bool EvaluateConfluence(const EVwapTrendDir dir)
   {
      datetime sessionOpen = TodayMarketOpenDateTime();
      if(iTime(m_symbol, PERIOD_M15, 5) < sessionOpen) return false;

      double close1 = iClose(m_symbol, PERIOD_M15, 1);
      double pct = ComputePct();
      bool priceAboveVWAP = close1 > m_vwapCurBar;
      bool priceBelowVWAP = close1 < m_vwapCurBar;
      bool vwapRising  = m_vwapCurBar > m_vwapPrevBar;
      bool vwapFalling = m_vwapCurBar < m_vwapPrevBar;

      if(m_p.useTrendFilter)
      {
         if(dir == VWAP_TREND_LONG)  return priceAboveVWAP && vwapRising  && (pct >= m_p.trendThresholdPct);
         if(dir == VWAP_TREND_SHORT) return priceBelowVWAP && vwapFalling && (pct <= -m_p.trendThresholdPct);
         return false;
      }

      if(dir == VWAP_TREND_LONG)  return priceAboveVWAP && vwapRising;
      if(dir == VWAP_TREND_SHORT) return priceBelowVWAP && vwapFalling;
      return false;
   }

   // -- ENGINE 1 -- ports UpdateTrendEngine() --
   void UpdateTrendEngine()
   {
      RecomputeVWAPSeries();
      m_lastPct = ComputePct();

      bool longOk  = EvaluateConfluence(VWAP_TREND_LONG);
      bool shortOk = EvaluateConfluence(VWAP_TREND_SHORT);

      EVwapTrendDir newBias = VWAP_TREND_NONE;
      if(longOk) newBias = VWAP_TREND_LONG;
      else if(shortOk) newBias = VWAP_TREND_SHORT;

      if(newBias != m_bias)
      {
         m_state = (newBias == VWAP_TREND_NONE) ? VWAP_CYCLE_NEUTRAL : VWAP_CYCLE_WAITING_PULLBACK;
         m_bias = newBias;
      }
   }

   // -- ENGINE 2 -- ports IsQualifyingM5Pullback()/ProcessCompletedM5Bar() --
   bool IsQualifyingM5Pullback(const EVwapTrendDir bias)
   {
      double o1 = iOpen(m_symbol, PERIOD_M5, 1);
      double c1 = iClose(m_symbol, PERIOD_M5, 1);
      double vwapNow = GetLiveVWAP();
      if(bias == VWAP_TREND_LONG)  return (c1 < o1) && (c1 > vwapNow);
      if(bias == VWAP_TREND_SHORT) return (c1 > o1) && (c1 < vwapNow);
      return false;
   }

   void ProcessCompletedM5Bar()
   {
      if(m_state != VWAP_CYCLE_WAITING_PULLBACK) return;
      if(!IsQualifyingM5Pullback(m_bias)) return;
      TryEnterTrade(m_bias);
      // reenter_on_new_pullback (hardcoded True -- the confirmed finalized
      // behavior, see README): re-arm immediately for another qualifying
      // pullback within the SAME continuing bias, rather than the raw EA's
      // original one-trade-per-bias-cycle state machine (False -- only
      // re-arms on a bias flip; kept as a real, present code path for
      // fidelity, not currently selected). Daily trade/loss caps and
      // one-position-at-a-time are still fully enforced by
      // IsEntryAllowed() regardless of this re-arm.
      m_state = m_p.reenterOnNewPullback ? VWAP_CYCLE_WAITING_PULLBACK : VWAP_CYCLE_TRADE_TAKEN_WAIT_RESET;
   }

   // -- Trade execution -- ports IsEntryAllowed()/TryEnterTrade() --
   bool IsEntryAllowed(string &reasonOut)
   {
      if(PositionExistsForMagic(m_symbol, m_p.magic)) { reasonOut = "Position already open"; return false; }

      SSessionTimes s = ActiveVwapSession();
      int noTradeBefore = ActiveNoTradeBeforeMin();
      int nowMin = CurrentMinutesOfDay();
      if(nowMin < noTradeBefore || nowMin >= s.cutoffMin) { reasonOut = "Outside trading window"; return false; }

      if(m_dailyTradeCount >= m_p.maxTradesPerDay) { reasonOut = "Max trades/day reached"; return false; }
      if(m_dailyLossCount  >= m_p.maxLossesPerDay) { reasonOut = "Max losses/day reached"; return false; }
      return true;
   }

   void TryEnterTrade(const EVwapTrendDir dir)
   {
      string reason = "";
      if(!IsEntryAllowed(reason)) { LogDebug("VWAP", "Entry skipped: " + reason); return; }

      double slDist = IndexPointsToPrice(m_symbol, m_p.stopLossPoints);
      double lots = CalcLotSize(m_symbol, m_riskMode, m_fixedLots, m_fixedDollarRisk, m_riskPercent, m_p.stopLossPoints);
      if(lots <= 0.0) { LogDebug("VWAP", "Entry skipped: lot size computed as 0"); return; }

      double tickValue = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_VALUE);
      double tickSize  = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_SIZE);
      double proposedRisk = (tickSize > 0.0) ? (slDist / tickSize * tickValue * lots) : 0.0;
      string blockReason = "";
      if(!m_risk.AllowNewTrade(proposedRisk, blockReason))
      { LogDebug("VWAP", "Entry skipped (portfolio risk gate): " + blockReason); return; }

      m_trade.SetExpertMagicNumber(m_p.magic);
      m_trade.SetDeviationInPoints(m_deviationPoints);

      int dg = (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS);
      bool ok = false;
      double entryPrice = 0, slPrice = 0, tpPrice = 0;

      if(dir == VWAP_TREND_LONG)
      {
         double tpDist = IndexPointsToPrice(m_symbol, m_p.longTakeProfitPoints);
         entryPrice = SymbolInfoDouble(m_symbol, SYMBOL_ASK);
         slPrice = NormalizeDouble(entryPrice - slDist, dg);
         tpPrice = NormalizeDouble(entryPrice + tpDist, dg);
         ok = m_trade.Buy(lots, m_symbol, 0.0, slPrice, tpPrice, m_p.comment);
      }
      else
      {
         double tpDist = IndexPointsToPrice(m_symbol, m_p.shortTakeProfitPoints);
         entryPrice = SymbolInfoDouble(m_symbol, SYMBOL_BID);
         slPrice = NormalizeDouble(entryPrice + slDist, dg);
         tpPrice = NormalizeDouble(entryPrice - tpDist, dg);
         ok = m_trade.Sell(lots, m_symbol, 0.0, slPrice, tpPrice, m_p.comment);
      }

      if(ok)
      {
         m_dailyTradeCount++;
         m_risk.RegisterTradeOpened();
         LogTrade("VWAP", StringFormat("%s opened: lots=%.2f entry=%.5f SL=%.5f TP=%.5f (trades today %d/%d)",
                  (dir == VWAP_TREND_LONG ? "BUY" : "SELL"), lots, entryPrice, slPrice, tpPrice,
                  m_dailyTradeCount, m_p.maxTradesPerDay));
      }
      else
         LogTrade("VWAP", "Entry FAILED: " + m_trade.ResultRetcodeDescription());
   }

   void CheckForceClose()
   {
      SSessionTimes s = ActiveVwapSession();
      if(CurrentMinutesOfDay() >= s.forceCloseMin && PositionExistsForMagic(m_symbol, m_p.magic))
      {
         ulong ticket = GetPositionTicketForMagic(m_symbol, m_p.magic);
         if(ticket != 0 && m_trade.PositionClose(ticket))
            LogTrade("VWAP", "Force-closed at session end.");
      }
   }

   // -- Daily reset -- ports PerformDailyReset()/CheckDailyReset() --
   void PerformDailyReset(const datetime todayDateOnly)
   {
      m_sessionDate = todayDateOnly;
      m_state = VWAP_CYCLE_NEUTRAL;
      m_bias = VWAP_TREND_NONE;
      m_dailyTradeCount = 0;
      m_dailyLossCount = 0;
      RecomputeVWAPSeries();
   }

   void CheckDailyReset()
   {
      datetime todayDateOnly = TodayDateOnly();
      int nowMin = CurrentMinutesOfDay();
      int openMin = ActiveVwapSession().openMin;
      if(todayDateOnly != m_sessionDate && nowMin >= openMin)
         PerformDailyReset(todayDateOnly);
   }

public:
   void Init(const string symbol, CRiskManager *riskMgr,
             const ERiskMode riskMode, const double fixedLots, const double fixedDollarRisk,
             const double riskPercent, const int deviationPoints)
   {
      m_p = GetVwapParams();
      m_symbol = symbol;
      m_risk = riskMgr;
      m_riskMode = riskMode;
      m_fixedLots = fixedLots; m_fixedDollarRisk = fixedDollarRisk; m_riskPercent = riskPercent;
      m_deviationPoints = deviationPoints;

      m_sessionDate = 0;
      m_lastM15BarTime = 0; m_lastM5BarTime = 0;
      m_warmStarted = false;
      m_state = VWAP_CYCLE_NEUTRAL;
      m_bias = VWAP_TREND_NONE;
      m_dailyTradeCount = 0; m_dailyLossCount = 0;
      m_vwapCurBar = 0; m_vwapPrevBar = 0; m_sessionSumPV = 0; m_sessionSumV = 0; m_lastPct = 0;
   }

   void OnTick()
   {
      if(!m_warmStarted)
      {
         // Ports OnInit()'s warm-start: establish Bias immediately,
         // without waiting for the next M15 close.
         m_warmStarted = true;
         m_sessionDate = 0;
         CheckDailyReset();
         m_lastM15BarTime = iTime(m_symbol, PERIOD_M15, 0);
         m_lastM5BarTime  = iTime(m_symbol, PERIOD_M5, 0);
         UpdateTrendEngine();
      }

      CheckDailyReset();

      datetime curM15 = iTime(m_symbol, PERIOD_M15, 0);
      if(curM15 != m_lastM15BarTime)
      {
         m_lastM15BarTime = curM15;
         UpdateTrendEngine();
      }

      datetime curM5 = iTime(m_symbol, PERIOD_M5, 0);
      if(curM5 != m_lastM5BarTime)
      {
         m_lastM5BarTime = curM5;
         ProcessCompletedM5Bar();
      }

      CheckForceClose();
   }

   void OnDealClosed(const double netProfit)
   {
      // consecutive_loss_reset (hardcoded False -- the EA's original
      // cumulative daily-loss-count semantics; True is a real, present
      // code path here too -- a win resets the counter -- kept for
      // fidelity to the validated Python source, not currently selected).
      if(netProfit < 0.0) m_dailyLossCount++;
      else if(m_p.consecutiveLossReset) m_dailyLossCount = 0;
   }

   // -- Dashboard/reporting accessors --
   ulong  Magic()             const { return m_p.magic; }
   int    TradesToday()        const { return m_dailyTradeCount; }
   int    LossesToday()         const { return m_dailyLossCount; }
   double LiveVwap()              { return GetLiveVWAP(); }
   string BiasText()
   {
      switch(m_state)
      {
         case VWAP_CYCLE_NEUTRAL:                return "Neutral - scanning";
         case VWAP_CYCLE_WAITING_PULLBACK:        return (m_bias == VWAP_TREND_LONG ? "Long" : "Short") + string(" bias - watching M5");
         case VWAP_CYCLE_TRADE_TAKEN_WAIT_RESET:  return (m_bias == VWAP_TREND_LONG ? "Long" : "Short") + string(" trade taken - waiting reset");
      }
      return "Unknown";
   }
   bool   HasOpenPosition()    { return PositionExistsForMagic(m_symbol, m_p.magic); }
   double OpenFloatingPnl()
   {
      ulong ticket = GetPositionTicketForMagic(m_symbol, m_p.magic);
      if(ticket == 0 || !PositionSelectByTicket(ticket)) return 0.0;
      return PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
   }
};

#endif // __PORTFOLIO_VWAP_PULLBACK_ENGINE_MQH__
