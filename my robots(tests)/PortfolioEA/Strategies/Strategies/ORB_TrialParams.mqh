//+------------------------------------------------------------------+
//| ORB_TrialParams.mqh                                              |
//| Hardcoded, fully-populated parameter sets for the three finalized |
//| ORB trials -- EVERY key in ORBScalperStrategy.param_space(), not   |
//| just the 6 keys run_orb_is_oos.py swept. NOTHING here is an        |
//| `input` -- these are plain factory functions returning const-filled|
//| structs, so there is no Inputs dialog field, no .set file entry,    |
//| and no way to accidentally change a tested value.                   |
//|                                                                      |
//| Values verified directly against:                                   |
//|   quant_research/runs/orb_is_oos/oos_equity_curves_12finalists_     |
//|     partial/trial{39,16,6}.json  (the 6 optimized keys)             |
//|   quant_research/strategies/orb_scalper.py ORBScalperStrategy.      |
//|     param_space() defaults  (every OTHER key -- run_orb_is_oos.py's |
//|     fixed_params={} means every non-swept key stayed at its class   |
//|     default for all 3 trials)                                       |
//|                                                                      |
//| Symbol/period the trials were validated on: NQ.c.0 (Databento        |
//| GLBX.MDP3_continuous_ohlcv-1m), OOS window 2025-01-01 -> 2026-08-09. |
//|                                                                      |
//| Session broker-time literals: see SessionUtils.mqh's header comment |
//| -- a best-effort ET+8h derivation, NOT independently verified        |
//| against a live broker feed. Verify before live/demo use.             |
//+------------------------------------------------------------------+
#ifndef __PORTFOLIO_ORB_TRIALPARAMS_MQH__
#define __PORTFOLIO_ORB_TRIALPARAMS_MQH__

#include "..\Core\Types.mqh"
#include "..\Core\SessionUtils.mqh"
#include "..\Core\MagicNumbers.mqh"

// Shared by all 3 trials: NYSE 09:30 ET Opening Range session, validated
// Python defaults (or_start_time=09:30, last_entry_time=15:30,
// force_close_time=15:55), broker-time via ET+8h best-effort derivation.
// Same table used for both Summer/Winter slots -- see SessionUtils.mqh
// header for why a real Summer/Winter split isn't derivable from source
// alone (broker DST transition dates are broker-specific, unknown here).
SSessionTimes __OrbBrokerSession()
{
   SSessionTimes s;
   // Broker = ET + 7h, EMPIRICALLY MEASURED (not assumed) 2026-08-16 by
   // comparing a live USTEC tick timestamp against real system UTC time
   // via a read-only MetaTrader5 Python query against the running Tickmill
   // terminal: broker was UTC+3 at that moment; ET was UTC-4 (EDT) ->
   // offset = 7h, not the earlier incorrect +8h guess (borrowed from an
   // unrelated EA/broker context, which caused a real, measured regression
   // in live testing). Still assumes the offset holds across DST season
   // (broker follows EU-style DST, ET follows US-style DST -- the two
   // shift by the same 1h in the same direction on slightly different
   // calendar dates, netting a normally-constant relative offset except
   // for the few-week windows where the two transition dates diverge).
   s.openMin       = MinutesOfDay(16, 30);   // ET 09:30 + 7h
   s.cutoffMin     = MinutesOfDay(22, 30);   // ET 15:30 + 7h
   s.forceCloseMin = MinutesOfDay(22, 55);   // ET 15:55 + 7h
   return s;
}

// Every ORBScalperStrategy.param_space() key EXCEPT the 6 optimized ones,
// at its class default -- identical for Trial 39/16/6 (run_orb_is_oos.py's
// fixed_params={} means these were never touched by the optimizer).
void __ApplyOrbCommonDefaults(SOrbTrialParams &p)
{
   p.summerSession = __OrbBrokerSession();
   p.winterSession = __OrbBrokerSession();
   p.orDurationMinutes = 15;
   p.forceCloseEnabled = true;

   p.breakoutTf = PERIOD_M5;
   p.directionMode = ORB_DIR_BOTH;
   p.triggerMode = ORB_TRIGGER_CLOSE;
   p.breakoutBeyondPoints = 0.0;

   p.useTrendFilter = false;      p.trendLookbackBars = 20;   p.trendThresholdPct = 0.10;
   p.useEmaFilter = false;        p.emaPeriod = 20;
   p.useVwapFilter = false;
   p.useAtrFilter = false;        p.atrPeriod = 14;            p.atrMinPoints = 0.0;
   p.useVolatilityFilter = false; p.volatilityLookbackDays = 20; p.volatilityMaxMultiplier = 1.8;
   p.useVolumeFilter = false;     p.volumeLookbackBars = 20;     p.volumeMinMultiplier = 1.0;
   p.useDayOfWeekFilter = false;
   for(int d = 0; d < 7; d++) p.allowedWeekday[d] = (d >= 1 && d <= 5);   // Mon-Fri (Python default "0,1,2,3,4")
   p.useNewsFilter = false;

   p.slBufferPoints = 0.0;    // only used by ORB_SL_RANGE_EDGE (unused by all 3 trials)

   p.dailyProfitTarget = 0.0;
   p.dailyLossLimit = 0.0;
   p.stopAfterMode = ORB_STOP_AFTER_NONE;
   p.stopAfterN = 1;

   p.breakevenEnabled = false; p.breakevenTriggerPoints = 20; p.breakevenBufferPoints = 0.0;
   p.trailingEnabled = false;  p.trailingMode = ORB_TRAIL_FIXED;
   p.trailingTriggerPoints = 30; p.trailingDistancePoints = 20; p.trailingAtrMult = 2.0;
   p.timeStopMinutes = 0;
}

SOrbTrialParams GetOrbTrial39Params()
{
   SOrbTrialParams p;
   __ApplyOrbCommonDefaults(p);
   p.label = "ORB-Trial39";
   p.magic = MAGIC_ORB_TRIAL39;

   p.slMode = ORB_SL_FIXED_POINTS;
   p.fixedSlPoints = 50;
   p.tpMode = ORB_TP_RISK_REWARD;
   p.fixedTpPoints = 95;      // unused while tpMode == ORB_TP_RISK_REWARD; kept for fidelity/completeness
   p.tpRiskReward = 1.2;

   p.maxTradesPerDay = 4;
   p.maxLossesPerDay = 2;

   p.comment = "ORB_TRIAL39";
   return p;
}

SOrbTrialParams GetOrbTrial16Params()
{
   SOrbTrialParams p;
   __ApplyOrbCommonDefaults(p);
   p.label = "ORB-Trial16";
   p.magic = MAGIC_ORB_TRIAL16;

   p.slMode = ORB_SL_FIXED_POINTS;
   p.fixedSlPoints = 90;
   p.tpMode = ORB_TP_FIXED_POINTS;
   p.fixedTpPoints = 65;
   p.tpRiskReward = 0.2;      // unused while tpMode == ORB_TP_FIXED_POINTS; kept for fidelity/completeness

   p.maxTradesPerDay = 2;
   p.maxLossesPerDay = 2;

   p.comment = "ORB_TRIAL16";
   return p;
}

SOrbTrialParams GetOrbTrial6Params()
{
   SOrbTrialParams p;
   __ApplyOrbCommonDefaults(p);
   p.label = "ORB-Trial6";
   p.magic = MAGIC_ORB_TRIAL6;

   p.slMode = ORB_SL_FIXED_POINTS;
   p.fixedSlPoints = 50;
   p.tpMode = ORB_TP_RISK_REWARD;
   p.fixedTpPoints = 100;     // unused while tpMode == ORB_TP_RISK_REWARD; kept for fidelity/completeness
   p.tpRiskReward = 0.8;

   p.maxTradesPerDay = 4;
   p.maxLossesPerDay = 2;

   p.comment = "ORB_TRIAL6";
   return p;
}

SOrbTrialParams GetOrbParamsForVariant(const EOrbVariant v)
{
   switch(v)
   {
      case ORB_TRIAL_39: return GetOrbTrial39Params();
      case ORB_TRIAL_16: return GetOrbTrial16Params();
      case ORB_TRIAL_6:  return GetOrbTrial6Params();
      default:           return GetOrbTrial39Params();
   }
}

#endif // __PORTFOLIO_ORB_TRIALPARAMS_MQH__
