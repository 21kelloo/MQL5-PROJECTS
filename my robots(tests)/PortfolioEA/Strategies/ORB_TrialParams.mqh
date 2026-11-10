//+------------------------------------------------------------------+
//| ORB_TrialParams.mqh                                              |
//| Hardcoded, fully-populated parameter sets for the three finalized |
//| ORB trials. NOTHING here is an `input` -- these are plain factory  |
//| functions returning const-filled structs, so there is no Inputs    |
//| dialog field, no .set file entry, and no way to accidentally        |
//| change a tested value.                                              |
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
   s.openMin       = MinutesOfDay(17, 30);   // ET 09:30 + 8h
   s.cutoffMin     = MinutesOfDay(23, 30);   // ET 15:30 + 8h
   s.forceCloseMin = MinutesOfDay(23, 55);   // ET 15:55 + 8h
   return s;
}

SOrbTrialParams GetOrbTrial39Params()
{
   SOrbTrialParams p;
   p.label = "ORB-Trial39";
   p.magic = MAGIC_ORB_TRIAL39;

   p.summerSession = __OrbBrokerSession();
   p.winterSession = __OrbBrokerSession();
   p.orDurationMinutes = 15;

   p.breakoutTf = PERIOD_M5;
   p.breakoutBeyondPoints = 0.0;

   p.slMode = ORB_SL_FIXED_POINTS;
   p.fixedSlPoints = 50;
   p.slBufferPoints = 0.0;
   p.tpMode = ORB_TP_RISK_REWARD;
   p.fixedTpPoints = 95;      // unused while tpMode == ORB_TP_RISK_REWARD; kept for fidelity/completeness
   p.tpRiskReward = 1.2;

   p.maxTradesPerDay = 4;
   p.maxLossesPerDay = 2;
   p.forceCloseEnabled = true;

   p.comment = "ORB_TRIAL39";
   return p;
}

SOrbTrialParams GetOrbTrial16Params()
{
   SOrbTrialParams p;
   p.label = "ORB-Trial16";
   p.magic = MAGIC_ORB_TRIAL16;

   p.summerSession = __OrbBrokerSession();
   p.winterSession = __OrbBrokerSession();
   p.orDurationMinutes = 15;

   p.breakoutTf = PERIOD_M5;
   p.breakoutBeyondPoints = 0.0;

   p.slMode = ORB_SL_FIXED_POINTS;
   p.fixedSlPoints = 90;
   p.slBufferPoints = 0.0;
   p.tpMode = ORB_TP_FIXED_POINTS;
   p.fixedTpPoints = 65;
   p.tpRiskReward = 0.2;      // unused while tpMode == ORB_TP_FIXED_POINTS; kept for fidelity/completeness

   p.maxTradesPerDay = 2;
   p.maxLossesPerDay = 2;
   p.forceCloseEnabled = true;

   p.comment = "ORB_TRIAL16";
   return p;
}

SOrbTrialParams GetOrbTrial6Params()
{
   SOrbTrialParams p;
   p.label = "ORB-Trial6";
   p.magic = MAGIC_ORB_TRIAL6;

   p.summerSession = __OrbBrokerSession();
   p.winterSession = __OrbBrokerSession();
   p.orDurationMinutes = 15;

   p.breakoutTf = PERIOD_M5;
   p.breakoutBeyondPoints = 0.0;

   p.slMode = ORB_SL_FIXED_POINTS;
   p.fixedSlPoints = 50;
   p.slBufferPoints = 0.0;
   p.tpMode = ORB_TP_RISK_REWARD;
   p.fixedTpPoints = 100;     // unused while tpMode == ORB_TP_RISK_REWARD; kept for fidelity/completeness
   p.tpRiskReward = 0.8;

   p.maxTradesPerDay = 4;
   p.maxLossesPerDay = 2;
   p.forceCloseEnabled = true;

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
