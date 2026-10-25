//+------------------------------------------------------------------+
//| ORB_Engine.mqh                                                   |
//| ONE reusable ORB engine class, driven entirely by a hardcoded      |
//| SOrbTrialParams struct (see ORB_TrialParams.mqh) -- Trial39/16/6   |
//| are three independent INSTANCES of this same class, not three      |
//| copy-pasted files, so the logic can never drift between them.      |
//|                                                                    |
//| Ports the COMPLETE VALIDATED quant_research/strategies/orb_scalper |
//| .py (ORBScalperStrategy) -- every parameter in its param_space(),  |
//| not just the 6 keys run_orb_is_oos.py swept for Trial 39/16/6.     |
//| Per the user's explicit decision, this is the Python research       |
//| strategy's OWN behavior, not the raw ORB_Scalper_v2.mq5 EA's (see   |
//| PortfolioEA_README.md for why the two differ). The one piece        |
//| reused directly from ORB_Scalper_v2.mq5 is the Opening-Range         |
//| bar-scan mechanism (ComputeOpeningRange), numerically identical to   |
//| the Python engine's M1 accumulation for a session-aligned duration   |
//| -- a safe substitution, not a behavior change.                       |
//+------------------------------------------------------------------+
#ifndef __PORTFOLIO_ORB_ENGINE_MQH__
#define __PORTFOLIO_ORB_ENGINE_MQH__

#include <Trade\Trade.mqh>
#include "..\Core\Types.mqh"
#include "..\Core\SymbolUtils.mqh"
#include "..\Core\SessionUtils.mqh"
#include "..\Core\PositionUtils.mqh"
#include "..\Core\Indicators.mqh"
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
   bool     m_dailyBlocked;           // set by stop_after_mode
   bool     m_volatilityBlockedToday;

   // -- breakout_trigger_mode == next_bar_confirm pending state --
   bool     m_pendingActive;
   int      m_pendingDir;

   // -- multi-day rolling state (NOT reset daily) --
   double   m_orRangeHistory[];
   double   m_volumeHistory[];
   bool     m_hasVolumeAvgBefore;
   double   m_volumeAvgBefore;
   bool     m_hasLastBreakoutVolume;
   double   m_lastBreakoutVolume;
   CEma       m_ema;
   CWilderAtr m_atr;

   // -- open-position management state --
   datetime m_positionEntryTime;
   double   m_positionEntryPrice;
   bool     m_breakevenDone;
   bool     m_trailingActive;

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
      m_dailyBlocked = false;
      m_volatilityBlockedToday = false;
      m_pendingActive = false; m_pendingDir = 0;
      m_lastProcessedBarTime = 0;
      m_positionEntryTime = 0; m_positionEntryPrice = 0.0;
      m_breakevenDone = false; m_trailingActive = false;
      // m_orRangeHistory / m_volumeHistory / m_ema / m_atr intentionally
      // NOT reset here -- multi-day rolling windows (ports orb_scalper.py's
      // _perform_daily_reset exactly: those are explicitly not touched).
      LogDebug(m_p.label, StringFormat("New session day key=%d season=%s", todayKey, SeasonTag()));
   }

   // Ports _on_or_computed(): fires exactly once per day, the moment the
   // Opening Range finishes computing.
   void OnOrComputed()
   {
      double todayRange = m_orHigh - m_orLow;
      int lookback = m_p.volatilityLookbackDays;
      int n = ArraySize(m_orRangeHistory);
      int start = (lookback > 0 && n > lookback) ? (n - lookback) : 0;
      double sum = 0.0; int cnt = 0;
      for(int i = start; i < n; i++) { sum += m_orRangeHistory[i]; cnt++; }
      double avg = (cnt > 0) ? sum / cnt : 0.0;

      m_volatilityBlockedToday = (m_p.useVolatilityFilter && avg > 0.0 && todayRange > avg * m_p.volatilityMaxMultiplier);

      ArrayResize(m_orRangeHistory, n + 1);
      m_orRangeHistory[n] = todayRange;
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
      OnOrComputed();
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

   // -- Rolling filter state (EMA/ATR/volume) -- ports _update_rolling_filters().
   // Runs UNCONDITIONALLY on every breakout_tf bar close (before the OR/
   // position guards), exactly matching the Python ordering.
   void UpdateRollingFilters()
   {
      double h = iHigh(m_symbol, m_p.breakoutTf, 1);
      double l = iLow(m_symbol, m_p.breakoutTf, 1);
      double c = iClose(m_symbol, m_p.breakoutTf, 1);
      if(h <= 0.0 || l <= 0.0 || c <= 0.0) return;

      m_ema.Update(c);
      m_atr.Update(h, l, c);

      double v = (double)iVolume(m_symbol, m_p.breakoutTf, 1);
      int n = ArraySize(m_volumeHistory);
      if(n > 0)
      {
         double sum = 0.0; for(int i = 0; i < n; i++) sum += m_volumeHistory[i];
         m_volumeAvgBefore = sum / n; m_hasVolumeAvgBefore = true;
      }
      else { m_hasVolumeAvgBefore = false; m_volumeAvgBefore = 0.0; }

      m_lastBreakoutVolume = v; m_hasLastBreakoutVolume = true;
      ArrayResize(m_volumeHistory, n + 1);
      m_volumeHistory[n] = v;
      int maxlen = m_p.volumeLookbackBars;
      if(maxlen > 0 && ArraySize(m_volumeHistory) > maxlen)
         ArrayRemove(m_volumeHistory, 0, 1);
   }

   // -- Entry filters -- each independently toggleable, all OFF for Trial 39/16/6 --
   bool TrendFilterOk(const int dir)
   {
      if(!m_p.useTrendFilter) return true;
      double c1 = iClose(m_symbol, m_p.breakoutTf, 1);
      double cN = iClose(m_symbol, m_p.breakoutTf, 1 + m_p.trendLookbackBars);
      if(c1 <= 0.0 || cN <= 0.0) return true;
      double pct = (c1 - cN) / cN * 100.0;
      return (dir > 0) ? (pct >= m_p.trendThresholdPct) : (pct <= -m_p.trendThresholdPct);
   }

   bool EmaFilterOk(const int dir)
   {
      if(!m_p.useEmaFilter) return true;
      if(!m_ema.HasValue()) return true;
      double c1 = iClose(m_symbol, m_p.breakoutTf, 1);
      if(c1 <= 0.0) return true;
      return (dir > 0) ? (c1 > m_ema.Value()) : (c1 < m_ema.Value());
   }

   // Session-anchored VWAP on the breakout timeframe, recomputed from
   // scratch (ports _session_vwap() -- distinct from, and unrelated to,
   // the separate VWAP Pullback strategy).
   double SessionVwapOnBreakoutTf()
   {
      SSessionTimes s = ActiveSession();
      datetime sessionOpen = GetTodayTimeAt(s.openMin);
      int shifts[]; ArrayResize(shifts, 0);
      const int maxBars = 5000;
      for(int i = 1; i <= maxBars; i++)
      {
         datetime bt = iTime(m_symbol, m_p.breakoutTf, i);
         if(bt <= 0) break;
         if(bt < sessionOpen) break;
         int n = ArraySize(shifts); ArrayResize(shifts, n + 1); shifts[n] = i;
      }
      double sumPV = 0.0, sumV = 0.0;
      for(int k = ArraySize(shifts) - 1; k >= 0; k--)
      {
         int i = shifts[k];
         double h = iHigh(m_symbol, m_p.breakoutTf, i), l = iLow(m_symbol, m_p.breakoutTf, i), c = iClose(m_symbol, m_p.breakoutTf, i);
         double vol = (double)iVolume(m_symbol, m_p.breakoutTf, i);
         double tp = (h + l + c) / 3.0;
         sumPV += tp * vol; sumV += vol;
      }
      return (sumV > 0.0) ? sumPV / sumV : 0.0;
   }

   bool VwapFilterOk(const int dir)
   {
      if(!m_p.useVwapFilter) return true;
      double v = SessionVwapOnBreakoutTf();
      double ref = iClose(m_symbol, m_p.breakoutTf, 1);
      if(v <= 0.0 || ref <= 0.0) return true;
      return (dir > 0) ? (ref > v) : (ref < v);
   }

   bool AtrFilterOk()
   {
      if(!m_p.useAtrFilter) return true;
      if(!m_atr.HasValue()) return true;
      return m_atr.Value() >= m_p.atrMinPoints;
   }

   bool VolatilityFilterOk()
   {
      if(!m_p.useVolatilityFilter) return true;
      return !m_volatilityBlockedToday;
   }

   bool VolumeFilterOk()
   {
      if(!m_p.useVolumeFilter) return true;
      if(!m_hasLastBreakoutVolume || !m_hasVolumeAvgBefore || m_volumeAvgBefore <= 0.0) return true;
      return m_lastBreakoutVolume >= m_volumeAvgBefore * m_p.volumeMinMultiplier;
   }

   bool DayOfWeekFilterOk()
   {
      if(!m_p.useDayOfWeekFilter) return true;
      MqlDateTime dt; TimeToStruct(TimeCurrent(), dt);
      return m_p.allowedWeekday[dt.day_of_week];
   }
   // News filter: reserved integration point, no news feed wired into this
   // EA -- always passes (an honest no-op, matching the Python source).

   bool DailyRiskBlocked()
   {
      if(m_dailyBlocked) return true;
      if(m_p.dailyProfitTarget > 0.0 && m_dailyRealizedPnl >= m_p.dailyProfitTarget) return true;
      if(m_p.dailyLossLimit > 0.0 && m_dailyRealizedPnl <= -m_p.dailyLossLimit) return true;
      return false;
   }

   // -- Entry gating -- ports _is_entry_allowed() COMPLETE (filters, direction_mode, daily risk) --
   bool IsEntryAllowed(const int dir, string &reasonOut)
   {
      if(PositionExistsForMagic(m_symbol, m_p.magic))       { reasonOut = "Position already open"; return false; }
      if(!m_orComputed)                                     { reasonOut = "OR not yet computed"; return false; }

      SSessionTimes s = ActiveSession();
      int orEndMin = s.openMin + m_p.orDurationMinutes;
      int nowMin = CurrentMinutesOfDay();
      if(nowMin < orEndMin || nowMin >= s.cutoffMin)         { reasonOut = "Outside entry window"; return false; }

      if(m_tradesToday >= m_p.maxTradesPerDay)                { reasonOut = "Max trades/day reached"; return false; }
      if(m_lossesToday >= m_p.maxLossesPerDay)                { reasonOut = "Max losses/day reached"; return false; }
      if(DailyRiskBlocked())                                   { reasonOut = "Daily profit target/loss limit"; return false; }

      if(m_p.directionMode == ORB_DIR_LONG  && dir < 0)          { reasonOut = "Direction mode blocks SHORT"; return false; }
      if(m_p.directionMode == ORB_DIR_SHORT && dir > 0)          { reasonOut = "Direction mode blocks LONG"; return false; }

      if(!TrendFilterOk(dir))       { reasonOut = "Trend filter"; return false; }
      if(!EmaFilterOk(dir))         { reasonOut = "EMA filter"; return false; }
      if(!VwapFilterOk(dir))        { reasonOut = "VWAP filter"; return false; }
      if(!AtrFilterOk())            { reasonOut = "ATR filter"; return false; }
      if(!VolatilityFilterOk())     { reasonOut = "Volatility filter"; return false; }
      if(!VolumeFilterOk())         { reasonOut = "Volume filter"; return false; }
      if(!DayOfWeekFilterOk())      { reasonOut = "Day-of-week filter"; return false; }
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
      if(!IsEntryAllowed(dir, reason)) { LogDebug(m_p.label, "Entry skipped: " + reason); return; }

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
         m_positionEntryTime = TimeCurrent();
         m_positionEntryPrice = entryPrice;
         m_breakevenDone = false;
         m_trailingActive = false;
         LogTrade(m_p.label, StringFormat("%s opened: lots=%.2f entry=%.5f SL=%.5f TP=%.5f (trades today %d/%d)",
                  (dir > 0 ? "BUY" : "SELL"), lots, entryPrice, sl, tp, m_tradesToday, m_p.maxTradesPerDay));
      }
      else
         LogTrade(m_p.label, "Entry FAILED: " + m_trade.ResultRetcodeDescription());
   }

   // -- Breakout trigger -- ports _process_breakout_bar_close() COMPLETE
   //    (close / touch / next_bar_confirm) --
   void ProcessBreakoutBarClose()
   {
      UpdateRollingFilters();   // unconditional -- mirrors the Python ordering exactly

      if(!m_orComputed || PositionExistsForMagic(m_symbol, m_p.magic)) return;

      double beyond = IndexPointsToPrice(m_symbol, m_p.breakoutBeyondPoints);

      // Resolve a previously-armed next_bar_confirm signal first. Note:
      // the guard above (position open / OR not computed) can defer this
      // resolution to a LATER bar's close, exactly like the Python source
      // (the pending check sits after that same guard there too).
      if(m_p.triggerMode == ORB_TRIGGER_NEXT_BAR_CONFIRM && m_pendingActive)
      {
         int pendingDir = m_pendingDir;
         m_pendingActive = false;
         double closeConfirm = iClose(m_symbol, m_p.breakoutTf, 1);
         if(closeConfirm <= 0.0) return;
         if(pendingDir > 0 && closeConfirm > (m_orHigh + beyond))       TryEnterTrade(1);
         else if(pendingDir < 0 && closeConfirm < (m_orLow - beyond))   TryEnterTrade(-1);
         return;
      }

      double close1 = iClose(m_symbol, m_p.breakoutTf, 1);
      double high1  = iHigh(m_symbol, m_p.breakoutTf, 1);
      double low1   = iLow(m_symbol, m_p.breakoutTf, 1);
      if(close1 <= 0.0 || high1 <= 0.0 || low1 <= 0.0) return;

      bool longBreak, shortBreak;
      if(m_p.triggerMode == ORB_TRIGGER_TOUCH)
      {
         // Closed-bar high/low beyond the OR edge -- this framework's M1
         // clock is not a true tick simulation, so this reads the CLOSED
         // bar's high/low, matching the validated engine's own documented
         // approximation exactly.
         longBreak  = high1 > (m_orHigh + beyond);
         shortBreak = low1  < (m_orLow  - beyond);
      }
      else   // ORB_TRIGGER_CLOSE, and the initial arm-check for NEXT_BAR_CONFIRM
      {
         longBreak  = close1 > (m_orHigh + beyond);
         shortBreak = close1 < (m_orLow  - beyond);
      }

      int dir = 0;
      if(longBreak && !shortBreak)       dir = 1;
      else if(shortBreak && !longBreak)  dir = -1;
      if(dir == 0) return;

      if(m_p.triggerMode == ORB_TRIGGER_NEXT_BAR_CONFIRM)
      {
         m_pendingActive = true;
         m_pendingDir = dir;
         return;
      }

      TryEnterTrade(dir);
   }

   // -- Open-position management -- ports _manage_open_position() COMPLETE
   //    (time-stop, breakeven, trailing fixed/ATR). Runs every tick a
   //    position is open, exactly like the Python source. --
   void ManageOpenPosition()
   {
      ulong ticket = GetPositionTicketForMagic(m_symbol, m_p.magic);
      if(ticket == 0 || !PositionSelectByTicket(ticket)) return;

      bool isLong = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      double openPx = PositionGetDouble(POSITION_PRICE_OPEN);
      double curSl = PositionGetDouble(POSITION_SL);
      double curTp = PositionGetDouble(POSITION_TP);
      double price = isLong ? SymbolInfoDouble(m_symbol, SYMBOL_BID) : SymbolInfoDouble(m_symbol, SYMBOL_ASK);
      double sign = isLong ? 1.0 : -1.0;
      double profitPts = (price - openPx) * sign;
      int dg = (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS);

      if(m_p.timeStopMinutes > 0 && m_positionEntryTime > 0)
      {
         double elapsedMin = (double)(TimeCurrent() - m_positionEntryTime) / 60.0;
         if(elapsedMin >= m_p.timeStopMinutes)
         {
            if(m_trade.PositionClose(ticket))
               LogTrade(m_p.label, "Time-stop closed.");
            return;
         }
      }

      if(m_p.breakevenEnabled && !m_breakevenDone && profitPts >= m_p.breakevenTriggerPoints)
      {
         double buf = IndexPointsToPrice(m_symbol, m_p.breakevenBufferPoints);
         double newSl = NormalizeDouble(openPx + buf * sign, dg);
         if(ModifyPositionSlTp(m_symbol, ticket, newSl, curTp))
         {
            m_breakevenDone = true;
            curSl = newSl;
            LogDebug(m_p.label, "Breakeven applied.");
         }
      }

      if(m_p.trailingEnabled)
      {
         double offset = 0.0; bool haveOffset = false;
         if(m_p.trailingMode == ORB_TRAIL_ATR)
         {
            if(m_atr.HasValue() && m_atr.Value() > 0.0) { offset = m_p.trailingAtrMult * m_atr.Value(); haveOffset = true; }
         }
         else
         {
            offset = IndexPointsToPrice(m_symbol, m_p.trailingDistancePoints);
            haveOffset = (offset > 0.0);
         }

         if(haveOffset && offset > 0.0)
         {
            if(!m_trailingActive && profitPts >= m_p.trailingTriggerPoints) m_trailingActive = true;
            if(m_trailingActive)
            {
               double newSl = NormalizeDouble(price - offset * sign, dg);
               if((isLong && newSl > curSl) || (!isLong && newSl < curSl))
                  ModifyPositionSlTp(m_symbol, ticket, newSl, curTp);
            }
         }
      }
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
      m_dailyBlocked = false; m_volatilityBlockedToday = false;
      m_pendingActive = false; m_pendingDir = 0;
      m_lastProcessedBarTime = 0;
      m_positionEntryTime = 0; m_positionEntryPrice = 0.0;
      m_breakevenDone = false; m_trailingActive = false;

      ArrayResize(m_orRangeHistory, 0);
      ArrayResize(m_volumeHistory, 0);
      m_hasVolumeAvgBefore = false; m_volumeAvgBefore = 0.0;
      m_hasLastBreakoutVolume = false; m_lastBreakoutVolume = 0.0;
      m_ema.Init(m_p.emaPeriod);
      m_atr.Init(m_p.atrPeriod);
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

      ManageOpenPosition();
      CheckForceClose();
   }

   // Called by the EA's OnTradeTransaction dispatcher for deals matching m_p.magic.
   void OnDealClosed(const double netProfit)
   {
      m_dailyRealizedPnl += netProfit;
      if(netProfit < 0.0) m_lossesToday++;
      // consecutive_loss_reset: not part of ORBScalperStrategy.param_space()
      // (confirmed absent -- always unreachable/False), so no reset-on-win
      // branch here; matches the validated Python source exactly.

      switch(m_p.stopAfterMode)
      {
         case ORB_STOP_AFTER_FIRST_WINNER: if(netProfit > 0.0) m_dailyBlocked = true; break;
         case ORB_STOP_AFTER_FIRST_LOSER:  if(netProfit < 0.0) m_dailyBlocked = true; break;
         case ORB_STOP_AFTER_N_TRADES:     if(m_tradesToday >= m_p.stopAfterN) m_dailyBlocked = true; break;
         default: break;
      }

      m_positionEntryTime = 0;
      m_positionEntryPrice = 0.0;
      m_breakevenDone = false;
      m_trailingActive = false;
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
   bool     HasOpenPosition()      { return PositionExistsForMagic(m_symbol, m_p.magic); }
   double   OpenFloatingPnl()
   {
      ulong ticket = GetPositionTicketForMagic(m_symbol, m_p.magic);
      if(ticket == 0 || !PositionSelectByTicket(ticket)) return 0.0;
      return PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
   }
};

#endif // __PORTFOLIO_ORB_ENGINE_MQH__
