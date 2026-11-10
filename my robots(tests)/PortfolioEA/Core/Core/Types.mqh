//+------------------------------------------------------------------+
//| Types.mqh                                                        |
//| Shared enums and structs for the Portfolio EA. No strategy logic |
//| lives here -- this file only defines the vocabulary the rest of  |
//| the EA is built from.                                            |
//|                                                                    |
//| SOrbTrialParams mirrors EVERY key in                               |
//| quant_research/strategies/orb_scalper.py's ORBScalperStrategy.     |
//| param_space() -- not just the 6 keys run_orb_is_oos.py swept.      |
//| Trial 39/16/6 happen to leave most of these at their OFF/default    |
//| value, but the field (and the engine logic behind it) is fully      |
//| present, so nothing from the validated Python strategy is silently  |
//| dropped -- confirmed necessary after the VWAP reenter_on_new_pullback|
//| miss (see PortfolioEA_README.md).                                    |
//+------------------------------------------------------------------+
#ifndef __PORTFOLIO_TYPES_MQH__
#define __PORTFOLIO_TYPES_MQH__

// Strategy selection is 4 independent enable booleans (InpEnableOrb/Vwap/
// SmashDay/GoldSpring, declared directly in PortfolioEA.mq5) rather than a
// single mode enum -- with 4 independent strategy families any combination
// is valid, and an enum would have to enumerate all 16 combinations.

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

enum EOrbDirectionMode
{
   ORB_DIR_BOTH  = 0,
   ORB_DIR_LONG  = 1,
   ORB_DIR_SHORT = 2
};

// Mirrors breakout_trigger_mode. "next_bar_confirm": OR edge broken on bar N
// arms a pending direction; bar N+1 must close beyond (edge +/- beyond) in
// the SAME direction to actually enter -- ports _process_breakout_bar_close's
// pending-state branch exactly.
enum EOrbTriggerMode
{
   ORB_TRIGGER_CLOSE            = 0,   // close beyond OR edge (the only mode Trial 39/16/6 use)
   ORB_TRIGGER_TOUCH            = 1,   // closed bar's high/low wicks beyond OR edge
   ORB_TRIGGER_NEXT_BAR_CONFIRM = 2    // break arms; NEXT bar's close must confirm beyond edge
};

enum EOrbTrailingMode
{
   ORB_TRAIL_FIXED = 0,   // fixed index-point distance behind price
   ORB_TRAIL_ATR   = 1    // ATR x multiple behind price
};

enum EOrbStopAfterMode
{
   ORB_STOP_AFTER_NONE         = 0,   // no same-day stop-trading-after-N-outcome rule
   ORB_STOP_AFTER_FIRST_WINNER = 1,   // stop for the day after the first winning trade
   ORB_STOP_AFTER_FIRST_LOSER  = 2,   // stop for the day after the first losing trade
   ORB_STOP_AFTER_N_TRADES     = 3    // stop for the day after stopAfterN trades taken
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
   bool        forceCloseEnabled;

   // -- breakout detection --
   ENUM_TIMEFRAMES  breakoutTf;
   EOrbDirectionMode directionMode;
   EOrbTriggerMode   triggerMode;
   double      breakoutBeyondPoints;

   // -- entry filters (all independently toggleable, OFF for Trial 39/16/6) --
   bool   useTrendFilter;      int trendLookbackBars;      double trendThresholdPct;
   bool   useEmaFilter;        int emaPeriod;
   bool   useVwapFilter;       // session VWAP filter on the breakout timeframe (distinct from the VWAP Pullback strategy)
   bool   useAtrFilter;        int atrPeriod;               double atrMinPoints;
   bool   useVolatilityFilter; int volatilityLookbackDays;   double volatilityMaxMultiplier;
   bool   useVolumeFilter;     int volumeLookbackBars;        double volumeMinMultiplier;
   bool   useDayOfWeekFilter;  bool allowedWeekday[7];         // index = MQL5 day_of_week (0=Sunday)
   bool   useNewsFilter;       // reserved integration point; always passes (no news feed wired in -- honest no-op, matches Python)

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
   double      dailyProfitTarget;      // 0 = disabled
   double      dailyLossLimit;         // 0 = disabled
   EOrbStopAfterMode stopAfterMode;
   int         stopAfterN;

   // -- trade management --
   bool   breakevenEnabled;    int breakevenTriggerPoints;  double breakevenBufferPoints;
   bool   trailingEnabled;     EOrbTrailingMode trailingMode; int trailingTriggerPoints;
   int    trailingDistancePoints; double trailingAtrMult;
   int    timeStopMinutes;     // 0 = disabled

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
   bool   useTrendFilter;             // Python-only research param; True reproduces the EA's confluence check exactly
   bool   consecutiveLossReset;        // Python-only research param; False = EA's original cumulative daily-loss count
   bool   reenterOnNewPullback;         // confirmed finalized behavior = True (see README)

   int    stopLossPoints;
   int    longTakeProfitPoints;
   int    shortTakeProfitPoints;
   int    maxTradesPerDay;
   int    maxLossesPerDay;

   string comment;
};

enum ETradeDirMode { DIR_MODE_BOTH = 0, DIR_MODE_LONG = 1, DIR_MODE_SHORT = 2 };

//--- Hardcoded SmashDay configuration -- ported from PORTIFOLIO 2.9
//    NEWLY.mq5's CSmashDay. Symbol is NOT here (user-editable input,
//    not a strategy-defining parameter -- see README).
struct SSmashDayParams
{
   ulong  magic;
   ENUM_TIMEFRAMES timeframe;
   double reward;               // TP = entry +/- reward x prior-bar range
   bool   useStopReverse;
   ETradeDirMode tradeDir;
   bool   useBreakeven;      double beActivateRR;   double beLockRR;
   bool   useAtrTrail;       int    atrPeriod;      int    hhvPeriod;   double atrMult;
   bool   disableTpWithAtr;
   int    maxSpreadPts;
   string comment;
};

//--- Hardcoded GoldSpring Turtle Soup configuration -- ported from
//    PORTIFOLIO 2.9 NEWLY.mq5's CGoldSpring. Symbol is NOT here (same
//    reasoning as SmashDay).
struct SGoldSpringParams
{
   ulong  magic;
   ENUM_TIMEFRAMES timeframe;
   bool   enableLongs;
   bool   enableShorts;
   double rr;                   // TP = entry +/- rr x risk
   bool   breakoutInDir;        // require the breakout bar's own color to match the break direction
   bool   requireCloseBeyond;   // require the breakout bar to CLOSE beyond the level, not just wick
   bool   cancelOnRetest;
   int    expiryBars;           // 0 = no pending-order expiry
   bool   oneTradeAtTime;
   bool   allowedWeekday[7];    // index = MQL5 day_of_week (0=Sunday)
   string comment;
};

#endif // __PORTFOLIO_TYPES_MQH__
