//+------------------------------------------------------------------+
//| Types.mqh                                                        |
//| Shared enums and structs for the Portfolio EA. No strategy logic |
//| lives here -- this file only defines the vocabulary the rest of  |
//| the EA is built from.                                            |
//+------------------------------------------------------------------+
#ifndef __PORTFOLIO_TYPES_MQH__
#define __PORTFOLIO_TYPES_MQH__

//--- Top-level strategy selection (user-facing; NOT strategy-defining) --
enum EStrategyMode
{
   MODE_ORB_ONLY   = 0,   // Run exactly one ORB trial variant
   MODE_VWAP_ONLY  = 1,   // Run the VWAP Pullback strategy
   MODE_PORTFOLIO  = 2    // Run the selected ORB trial + VWAP Pullback together
};

enum EOrbVariant
{
   ORB_TRIAL_39 = 0,   // Trial 39 (SL 50 / TP 1.2R / max 4 trades/day)
   ORB_TRIAL_16 = 1,   // Trial 16 (SL 90 / TP 65 fixed / max 2 trades/day)
   ORB_TRIAL_6  = 2    // Trial 6  (SL 50 / TP 0.8R / max 4 trades/day)
};

//--- Portfolio-level position-sizing mode (shared by every engine) -----
enum ERiskMode
{
   RISK_FIXED_LOTS      = 0,   // Trade a fixed lot size regardless of stop distance
   RISK_FIXED_DOLLAR    = 1,   // Size so a stop-out loses a fixed dollar amount
   RISK_PERCENT_EQUITY  = 2    // Size so a stop-out loses a fixed % of current equity
};

//--- ORB breakout SL/TP modes (mirrors ORBScalperStrategy's sl_mode/tp_mode) --
enum EOrbSlMode
{
   ORB_SL_FIXED_POINTS = 0,   // Stop is a fixed index-point distance from entry
   ORB_SL_RANGE_EDGE   = 1    // Stop is the opposite edge of the Opening Range (+/- buffer)
};

enum EOrbTpMode
{
   ORB_TP_FIXED_POINTS = 0,   // Target is a fixed index-point distance from entry
   ORB_TP_RISK_REWARD  = 1    // Target is the SL distance x a risk:reward multiple
};

//--- One broker-time session table (start/end minutes-of-day) ----------
struct SSessionTimes
{
   int openMin;         // session/OR-window open, minutes since broker midnight
   int cutoffMin;        // no new entries at/after this minute
   int forceCloseMin;    // force-close all positions at/after this minute (if enabled)
};

//--- Hardcoded, fully-populated ORB trial configuration -----------------
//  Every field here is the validated ORBScalperStrategy behavior for one
//  specific finalized trial. NOTHING in this struct is exposed as an
//  MQL5 `input` -- see Strategies/ORB_TrialParams.mqh.
struct SOrbTrialParams
{
   string      label;                  // "Trial39" / "Trial16" / "Trial6"
   ulong       magic;

   // -- session / opening range (NYSE 09:30 ET cash session; broker-time
   //    literals are a best-effort ET+8h derivation -- see SessionUtils.mqh
   //    header comment. VERIFY against your broker before live use.) --
   SSessionTimes summerSession;
   SSessionTimes winterSession;
   int         orDurationMinutes;

   // -- breakout detection (validated Python behavior: close-beyond-OR-edge
   //    only, NO candle-color confirmation) --
   ENUM_TIMEFRAMES breakoutTf;
   double      breakoutBeyondPoints;

   // -- stop loss / take profit --
   EOrbSlMode  slMode;
   double      fixedSlPoints;
   double      slBufferPoints;         // only used when slMode == ORB_SL_RANGE_EDGE
   EOrbTpMode  tpMode;
   double      fixedTpPoints;
   double      tpRiskReward;           // only used when tpMode == ORB_TP_RISK_REWARD

   // -- daily risk controls --
   int         maxTradesPerDay;
   int         maxLossesPerDay;

   bool        forceCloseEnabled;    // force_close_enabled default True in ORBScalperStrategy.param_space()

   string      comment;
};

//--- Hardcoded VWAP Pullback configuration (single variant) -------------
struct SVwapParams
{
   ulong  magic;
   SSessionTimes summerSession;         // marketOpen / lastEntry / forceClose (broker time)
   int    summerNoTradeBeforeMin;
   SSessionTimes winterSession;
   int    winterNoTradeBeforeMin;

   double trendThresholdPct;
   int    stopLossPoints;
   int    longTakeProfitPoints;
   int    shortTakeProfitPoints;
   int    maxTradesPerDay;
   int    maxLossesPerDay;

   string comment;
};

#endif // __PORTFOLIO_TYPES_MQH__
