//+------------------------------------------------------------------+
//| Gold_NAS100_Quad_EA.mq5                                           |
//| v4.40  -- ten strategies, one risk engine                         |
//|                                                                    |
//| INDEX strategies (always the CHART symbol -- attach to NAS100):    |
//|   1. VaultBreak - noise-area breakout              (M30, long)    |
//|   2. NightORB   - overnight-bias opening range     (M15, L+S)     |
//|                                                                    |
//| GOLD strategies (their own symbol input, default XAUUSD):          |
//|   3. RangeNAS   - server-time range breakout, NAS100 (SAPSAN 1.30) |
//|   4. GoldSpring - Turtle Soup false-breakout       (H4)           |
//|                                                                    |
//| NEW in v4.20 (their own symbol inputs):                            |
//|   5. IBS        - Internal Bar Strength, US500 + USTEC (daily)    |
//|   6. Range6J    - early Tokyo-range breakout, USDJPY + XAUUSD     |
//|                                                                    |
//| NEW in v4.30:                                                      |
//|   7. NasMom     - Nasdaq 5-minute momentum, long only (M5)        |
//|                                                                    |
//| NEW in v4.40:                                                      |
//|   8. RangeDE40  - 08:00-11:00 server-time range breakout, DE40    |
//|   9. Donchian   - 175 x H1 channel breakout on M1 closes, XAUUSD  |
//|  10. ATRCandle  - H1 candle > 2.5 x ATR(200) breakout, XAUUSD     |
//|                                                                    |
//| SAPSAN 1.20:                                                       |
//|  11. (CE50 removed in SAPSAN 1.20)                                 |
//|  12. LiqHunter  - Gold X9 nine-preset swing engine, XAUUSD        |
//|                                                                    |
//| The M1 VWAP-pullback strategy has been REMOVED.                    |
//|                                                                    |
//| All index strategy times are US CENTRAL. The EA converts the       |
//| broker server clock itself and verifies it at startup.             |
//+------------------------------------------------------------------+
//
//  BACKTESTING NOTE -- READ THIS
//  -----------------------------
//  MT5's tester drives everything from the ONE symbol under test. A
//  strategy running on any other symbol is evaluated against the wrong
//  tick stream, so its results are not trustworthy.
//
//  So: test the index pair on a NAS100 chart with the gold pair
//  disabled, and test the gold pair on a XAUUSD chart with the index
//  pair disabled. Run all four together only in LIVE or on DEMO, where
//  every symbol gets its own real tick feed. The EA prints a warning
//  when it detects a tester run with both pairs enabled.
//
//  CHANGELOG SAPSAN 1.20 -> 1.30
//  - [N8] Strategy 3 (empty since 1.20): RangeNAS, the RangeDE40 rules on NAS100 with its own symbol,
//    range start / range end / close time (reference NY+7 clock, like RangeDE40), magic 770052,
//    risk multiplier InpRN_RiskMult. Extra inputs: stop at the opposite side or the range middle,
//    optional target in R, directions. Off by default. Defaults = the tested RB-on-NAS100 times
//    (08:00-11:00, close 18:00; research/rb_on_nas: 2020-26 PF 1.11, 2013-19 PF 0.78).
//    RangeDE40 and RangeNAS now share one class; RangeDE40 trades exactly as before.
//
//  CHANGELOG SAPSAN 1.10 -> 1.20
//  - REMOVED SmashDay (strategy 3) and CE50 (strategy 11): code, inputs, dashboard rows.
//  - [L1] Strategy 12: Liquidity Hunter, the Gold X9 nine-preset engine of Liquidity Hunter V4.0
//    (same swing finder, stop orders, % stops, break-even, trailing, salvage; tested on Dukascopy
//    gold 2008-2026 in research/goldx9_presets). Only SAPSAN's own risk setting is used: all nine
//    together risk InpLH_RiskMult x the base risk (2.5 default), split by weight over the strategies
//    that are on (S1-S8 = 1, S9 = 0.5). Own open-risk cap InpLH_CapX (x LH's total risk, 2.5).
//    InpLH_MinLot: skip an order whose share is below the minimum lot (default) or use the minimum.
//    Magic InpLH_Magic + 1..9 (770101-770109). Exempt from the global spread filter and the Friday
//    close (tested without both). Runs its management with the master switch off too.
//
//  CHANGELOG SAPSAN 1.02 -> 1.10
//  - [N7] Strategy 11: CE50 (Nasdaq "CE 50% model"), same rules as the tested
//    standalone CE50_NQ v1.00. Range = 8:30-9:30 NY (7:30-8:30 CT) high/low, midpoint
//    50%. First 3-minute candle after 9:30 NY closes above the midpoint -> buy, below
//    -> sell (long + short), market at 9:33 NY. Stop = other side of the range, trailed
//    to M15 swings confirmed after entry. Out at 16:00 NY (15:00 CT). One trade a day.
//    Own inputs (group 11), magic 770081, risk multiplier InpCE_RiskMult (0.5 default).
//    Off by default: with CE50 switched off, 1.10 trades exactly like 1.02.
//  - CE50 is exempt from the global spread filter and the Friday close (it is flat by
//    16:00 NY every day), and appears in the dashboard's Nasdaq card.
//
//  CHANGELOG SAPSAN 1.0 -> 1.02
//  - [F1.01] RangeDE40 restart bug: on an EA restart (re-attach, settings change,
//    terminal restart) the day reset CLOSED today's open RB trade as "left over" and
//    re-entered at market (seen live 6 Nov 2026 13:44:41). Now only positions/orders
//    from an earlier day are closed, and a strategy that already traded today does
//    not place again after a restart.
//  - [T1.02] REFERENCE CLOCK (NY+7, the backtest broker's clock). RangeDE40 times and
//    GoldSpring's H4 candles + weekday filter now follow it on ANY broker: on a server
//    that is 2 h behind (BrightFunded) GoldSpring rebuilds H4 candles from H1 so they
//    match Vantage's candles exactly. Live time-zone check now compares the settings
//    with the real server clock (TimeTradeServer vs TimeGMT), so it works for non-NY-
//    close brokers too. On a NY+7 broker (Vantage) nothing changes.
//  - [D1.01] Dashboard in high quality: anti-aliased rounded cards, pills, bars and
//    dots (own coverage-based renderer, no jagged corners) and automatic high-DPI
//    scaling from the screen DPI (new input InpDashScale, 0 = auto). Layout unchanged.
//
//  CHANGELOG v4.42 -> SAPSAN 1.0
//  - Renamed to SAPSAN. New dashboard drawn on one canvas: status pill, equity and
//    today cards, open-risk and daily-loss bars, strategies grouped by market with
//    state pills, weights and open P/L, spread check, minimise/expand button.
//  - New inputs: InpDashAccent, InpDashStartMin. NO trading logic changed.
//
//  CHANGELOG v4.41 -> v4.42
//  - [6J] Range6J now trades TWO symbols with the same rules:
//         USDJPY (InpRJ_*, magic 770031, comment RJ_v4) and XAUUSD
//         (InpRG_*, magic 770032, comment RG_v4, risk x0.5 by default).
//         New default range 100 -> 400 min after 17:00 CT
//         (18:40 -> 23:40 CT = 19:40 -> 00:40 NY), as tested 2020-2026
//         (USDJPY PF 1.32 / gold PF 1.34 out-of-sample 2025-26).
//         USDJPY stop = range size; Gold selects opposite range edge or entry-price %.
//         No target, close 12:00 CT, OCO, one setup a day.
//  - [6J] Friday close moves to 11:55 CT (InpRJ_FriCloseMin): US-holiday
//         Fridays end at 12:00 CT, so the old close never fired and the
//         trade was held over the weekend.
//  - [6J] Restart-safe: a restart no longer closes today's trade or places
//         a second set of orders, and orders are never placed more than
//         InpRJ_MaxLateMin (30) minutes after the range end.
//
//  CHANGELOG v4.40 -> v4.41
//  - [F1] Lot sizing uses OrderCalcProfit (true money at the stop) instead
//         of the tick-value formula. Fixes DE40 trades risking ~11% more
//         than set in the tester (EUR not converted). USD symbols unchanged.
//
//  CHANGELOG v4.30 -> v4.40
//  ------------------------
//  - [N4] Strategy 8: RangeDE40 (same rules as the tested InfluencerTrio
//         EA). High/low of 08:00-11:00 server time; 11:00 buy stop at the
//         high, sell stop at the low, stop = opposite side, no target,
//         OCO, one trade a day, everything closed at 18:00 server time.
//  - [N5] Strategy 9: Donchian. Channel = highest high / lowest low of
//         the last 175 closed H1 bars. M1 close above / below -> market
//         entry. Stop 0.5%, target 1%. Trailing stop arms at +0.5% and
//         follows 0.1% behind price. A side re-enables only after an M1
//         close back through the channel midpoint.
//  - [N6] Strategy 10: ATRCandle. H1 candle range > 2.5 x ATR(200) and
//         close in the outer 25% -> market entry in its direction. Stop
//         0.5%, target 3.5% from the candle close. NEW: max open trades
//         cap (default 3) - the tested version stacked up to 8.
//  - Donchian and ATRCandle are part of the optional Friday close
//    "gold" group. RangeDE40 always closes at 18:00 by itself.
//  With strategies 8-10 switched off, v4.40 trades exactly like v4.30.
//
//  CHANGELOG v4.20 -> v4.30
//  ------------------------
//  - [N3] Strategy 7: NasMom, same rules as the tested NasMomentum_5m
//         v1.10 EA. 08:30 CT (9:30 NY) M5 candle closes: close above
//         EMA(12) -> buy (long only by default; shorts had no edge).
//         Stop 0.6% of entry, no target. Trailing stop 6 x ATR(14, M5)
//         behind the best price since entry, starting once the trade
//         is +0.5R, and (mode "profit only") only placed once it sits
//         at or beyond the entry price. One entry a day; an older
//         trade may still be running (as tested).
//  - [N3] InpFC_NasMom: the optional Friday close can include NasMom.
//  - GoldSpring defaults set to the best tested settings (shorts off,
//    no expiry, max 1 pending, no Friday entries: +110R on 947 trades).
//  With NasMom switched off, v4.30 trades exactly like v4.20.
//
//  CHANGELOG v4.10 -> v4.20
//  ------------------------
//  - [N1] Strategy 5: IBS (Internal Bar Strength), same rules as the
//         tested IBS_MultiMarket EA. Once a day, just before the US
//         cash close (14:55 CT), on each of its two symbols:
//         IBS = (price - session low) / (session high - session low),
//         session = 08:30 CT -> decision time.
//         Long  if IBS <= 0.10 and price above the 200-day SMA.
//         Short if IBS >= 0.90 and price below the 200-day SMA.
//         Exit when IBS >= 0.70 (<= 0.30 for shorts), or price beyond
//         the previous session high (low), or after 5 sessions.
//         Disaster stop 2 x daily ATR(14). Holds overnight/weekends.
//  - [N2] Strategy 6: Range6J, same rules as the tested
//         RangeBreakout_6J EA. CME day starts 17:00 CT. Range = bars
//         22:00 -> 03:00 CT (300-600 min; v4.42 default 100-400 and a
//         second symbol, gold). At 03:00 CT: buy stop at the
//         range high, sell stop at the range low (market order if price
//         is already beyond a side). Stop = range size. No target.
//         One side fills -> the other is cancelled (OCO). Everything
//         closed at 12:00 CT. One setup per day.
//  - [R1] Per-strategy risk multiplier (e.g. SmashDay 0.5 = half risk).
//         Default 1.0 everywhere = same as v4.10.
//  - [R2] Max risk per trade (% of equity): a trade whose lot size
//         (after rounding to the broker's minimum lot) would risk more
//         is SKIPPED instead of opened. Default 0 = off.
//  - [R3] Max total open risk (% of equity): open positions + resting
//         stop orders. A new entry that would push it over the cap is
//         skipped. Use ~1.8 on Goat Funded accounts (Goat Guard).
//         Default 0 = off.
//  With every new input at its default and strategies 5-6 switched
//  off, v4.20 trades exactly like v4.10.
//
//  CHANGELOG v4.00 -> v4.10
//  ------------------------
//  - [W1] Optional FRIDAY HARD CLOSE (InpFC_Enable, default OFF so the
//         EA behaves exactly like v4.00 until you switch it on).
//         A set number of minutes (default 30) before each symbol's
//         Friday market close it closes this EA's open positions,
//         deletes its pending orders, and blocks new entries until the
//         market reopens. The close time comes from the symbol's own
//         trading sessions (or a manual server time), separately for
//         the index and gold symbols. Only Friday's regular close is
//         known -- broker holiday early closes are NOT detected.
//         In the tester (and live with InpTimerSeconds = 0) a 60s/30s
//         timer runs ONLY this close, because the EA gets ticks for the
//         chart symbol only and USTEC closes before gold on Friday.
//
//  CHANGELOG v3.00 -> v4.00
//  ------------------------
//  - REMOVED the M1 VWAP + ADX strategy entirely.
//  - RESTORED SmashDay and GoldSpring, on their own symbol input.
//  - [G1] Both gold strategies now respect SYMBOL_TRADE_FREEZE_LEVEL,
//         not just SYMBOL_TRADE_STOPS_LEVEL. Inside the freeze band a
//         broker refuses modification AND deletion, which previously
//         stalled SmashDay's whole cycle: a failed cancel returned early,
//         so the new-bar stamp never advanced and setups were skipped.
//  - [G2] GoldSpring can no longer stack unlimited pending orders.
//         Expiry now defaults to 2 bars and InpGS_MaxPending caps the
//         queue. Previously GTC orders with no expiry accumulated one
//         per qualifying H4 bar and could all fill together.
//  - [G3] Free-margin pre-check before placing gold stop orders, so a
//         doomed order fails here with a reason instead of at fill time
//         with retcode 10019.
//  - [G4] SmashDay gap handling is now an input. Previously a setup was
//         silently discarded if price gapped through the trigger before
//         the order went in -- often the strongest breakouts.
//  - [G5] GoldSpring's reference extreme is now a lookback, not a single
//         bar. Default 1 preserves the old behaviour exactly; set it to
//         20 for a classic Turtle Soup sweep of a real swing extreme.
//  All v3.00 performance work is retained -- see the [P#] tags.
//
#property copyright "Built for Elyse"
#property version   "1.30"
#property description "SAPSAN 1.30 - gold, NAS100, USDJPY and DAX multi-strategy portfolio + Liquidity Hunter"
#property strict

#include <Trade\Trade.mqh>
#include <Canvas\Canvas.mqh>

//====================================================================
//  ENUMS
//====================================================================
enum ERiskMode    { RISK_FIXED_LOT=0, RISK_FIXED_DOLLAR=1, RISK_PERCENT_EQUITY=2 };
enum EDirMode     { DIR_BOTH=0, DIR_LONG_ONLY=1, DIR_SHORT_ONLY=2 };
enum ENMTrail     { NMTRAIL_PROFIT_ONLY=0,   // Trail only once the trailing stop is in profit
                    NMTRAIL_BE_THEN=1,       // At the start level jump to break-even (+lock), then trail
                    NMTRAIL_ANYWHERE=2       // Trail may sit in the loss zone
                  };
enum EDebugMode   { DEBUG_OFF=0, DEBUG_ERRORS=1, DEBUG_NORMAL=2, DEBUG_VERBOSE=3 };
enum ETZMode      { TZ_US_DST=0, TZ_EU_DST=1, TZ_FIXED=2 };
enum ESessTF      { SESSTF_AUTO=0, SESSTF_H1=1, SESSTF_M15=2, SESSTF_M5=3 };
enum EGapMode     { GAP_SKIP=0, GAP_MARKET=1 };
enum ERGStopMode  { RG_SL_OPPOSITE_RANGE=0, RG_SL_PRICE_PERCENT=1 };
enum EFCSource    { FC_SRC_SESSIONS=0,   // Symbol trading sessions (automatic)
                    FC_SRC_MANUAL=1 };   // Manual server time
enum ELHMinLot    { LHMIN_SKIP=0,        // Skip the order (keeps the risk as set)
                    LHMIN_USE=1 };       // Use the minimum lot (risks more than the share)
enum EStratStatus { STAT_DISABLED, STAT_WAITING, STAT_MONITORING, STAT_SIGNAL,
                    STAT_BLOCKED, STAT_ACTIVE, STAT_COOLDOWN, STAT_ERROR };

struct SPosState { ulong ticket; bool isLong; double entry; double riskDist; bool be; };

//====================================================================
//  INPUTS
//====================================================================
input group "========== GENERAL =========="
input bool       InpEnableEA     = true;          // Master on/off
input EDebugMode InpDebugMode    = DEBUG_NORMAL;  // Use DEBUG_OFF for the fastest backtests
input int        InpMaxOpenPos   = 0;             // Max open positions across all strategies (0 = no cap)
input int        InpSlippagePts  = 30;            // Max deviation, broker points
input int        InpTimerSeconds = 1;             // Live evaluation interval, seconds (0 = ticks only)

input group "========== RISK MANAGEMENT =========="
input ERiskMode InpRiskMode        = RISK_FIXED_LOT;  // Index spec uses fixed contracts
input double    InpFixedLot        = 0.10;            // RiskMode = Fixed Lot
input double    InpFixedDollarRisk = 1000.0;          // RiskMode = Fixed $ Risk
input double    InpRiskPercent     = 1.0;             // RiskMode = % of Equity
input double    InpRiskTolerancePct = 50.0;           // Maximum risk above target risk (50 = 1.5x; negative = off)
input int       InpMinRiskPts      = 20;              // Reject entries with a stop tighter than this (0 = off)
input double    InpMaxRiskTradePct = 0.0;             // [R2] Skip a trade that would risk more than this % of equity (0 = off)
input double    InpMaxOpenRiskPct  = 0.0;             // [R3] Max total open risk, % of equity (0 = off; ~1.8 for Goat Guard)
input double    InpVB_RiskMult     = 1.0;             // [R1] Risk multiplier: Vault Break
input double    InpNO_RiskMult     = 1.0;             // [R1] Risk multiplier: Overnight ORB
input double    InpGS_RiskMult     = 1.0;             // [R1] Risk multiplier: GoldSpring
input double    InpIB_RiskMult     = 1.0;             // [R1] Risk multiplier: IBS
input double    InpNM_RiskMult     = 1.0;             // [R1] Risk multiplier: NasMom (0.5 recommended to start)
input double    InpRB_RiskMult     = 1.0;             // [R1] Risk multiplier: RangeDE40
input double    InpRN_RiskMult     = 1.0;             // [R1] Risk multiplier: RangeNAS (strategy 3)
input double    InpDC_RiskMult     = 1.0;             // [R1] Risk multiplier: Donchian
input double    InpAC_RiskMult     = 1.0;             // [R1] Risk multiplier: ATRCandle (0.5 recommended)

input group "========== FILTERS / PROTECTION =========="
input bool   InpUseSpreadFilter      = true;
input int    InpMaxSpreadPts         = 40;      // Max spread, broker points
input bool   InpUseDailyLossLimit    = false;
input double InpDailyLossLimitPct    = 3.0;     // % of today's starting equity
input bool   InpUseDailyProfitTarget = false;
input double InpDailyProfitTargetPct = 3.0;     // % of today's starting equity
input bool   InpUsePropFirm          = false;
input bool   InpPF_ManualStartBal    = false;   // false = auto-capture on first ever run
input double InpPF_StartBalance      = 10000.0; // Used only when the above is true
input double InpPF_MaxDrawdownPct    = 10.0;    // Max drawdown from the reference (0 = off)
input bool   InpPF_FlattenOnBreach   = true;
input bool   InpUseCashTarget        = false;
input double InpCashTarget           = 500.0;

input group "========== TIME ZONE (index strategy times are US CENTRAL) =========="
input ETZMode InpTZMode        = TZ_US_DST;  // Broker server clock behaviour
input int     InpTZServerUTC   = 2;          // Broker server UTC offset in WINTER (GMT+2/+3 broker = 2)
input bool    InpTZSelfCheck   = true;
input bool    InpTZFailOnBadTZ = true;       // Refuse to start if verification fails

input group "========== SHARED SESSION / ATR (index only) =========="
input string  InpAnchor    = "00:00";      // Session anchor, CT (session open price + VWAP start)
input string  InpSessStart = "00:00";      // ATR session START, CT
input string  InpSessEnd   = "16:00";      // ATR session END, CT
input int     InpATRPeriod = 14;           // Wilder ATR period over CT sessions
input int     InpATRSMA    = 15;           // SMA of that ATR over this many sessions
input ESessTF InpSessTF    = SESSTF_AUTO;  // Bars used to rebuild sessions (AUTO = coarsest exact fit)

input group "========== 1. VAULT BREAK (chart symbol, M30, long) =========="
input bool            InpVB_Enable    = true;
input ENUM_TIMEFRAMES InpVB_Timeframe = PERIOD_M30;
input string          InpVB_Start     = "10:00";   // Entry window start (CT)
input string          InpVB_End       = "14:30";   // Entry window end AND time exit (CT)
input double          InpVB_NoiseMult = 0.30;      // Noise-up = session open + mult x ATR average
input bool            InpVB_UseVWAP   = true;      // Require close above VWAP
input double          InpVB_TP        = 40.0;      // Take profit, INDEX POINTS
input double          InpVB_SL        = 75.0;      // Stop loss, INDEX POINTS
input int             InpVB_MaxTrades = 3;         // Max trades per day
input long            InpVB_Magic     = 770011;

input group "========== 2. OVERNIGHT BIAS ORB (chart symbol, M15, L+S) =========="
input bool            InpNO_Enable     = true;
input ENUM_TIMEFRAMES InpNO_Timeframe  = PERIOD_M15;
input string          InpNO_ONStart    = "23:00";   // Overnight range start (CT, previous day)
input string          InpNO_ONEnd      = "08:30";   // Overnight range end = cash open (CT)
input int             InpNO_ORMinutes  = 15;        // Opening range length, minutes
input double          InpNO_BiasFrac   = 0.3333;    // Top/bottom fraction that sets the bias
input string          InpNO_Exit       = "14:30";   // Time exit (CT)
input int             InpNO_ADXPeriod  = 14;
input double          InpNO_ADXMin     = 20.0;
input double          InpNO_SLMult     = 0.30;      // SL distance = mult x ATR average
input double          InpNO_RR         = 3.0;       // TP = RR x SL distance
input bool            InpNO_AllowLong  = true;
input bool            InpNO_AllowShort = true;
input int             InpNO_MaxTrades  = 1;         // Max trades per day
input long            InpNO_Magic      = 770013;

input group "========== 3. RANGE NAS (server-time range breakout, NAS100) =========="
input bool     InpRN_Enable      = false;          // [N8] RangeNAS on
input string   InpRN_Symbol      = "NAS100";       // Symbol (USTEC / US100 / NAS100 tried automatically)
input string   InpRN_RangeStart  = "08:00";        // Range start (server time, NY+7 clock)
input string   InpRN_RangeEnd    = "11:00";        // Range end = order time (server time)
input string   InpRN_CloseTime   = "18:00";        // Close everything (server time)
input bool     InpRN_SLMid       = false;          // Stop at the range middle (false = opposite side)
input double   InpRN_TP_RR       = 0.0;            // Take profit, x stop distance (0 = none, hold to close time)
input EDirMode InpRN_Dir         = DIR_BOTH;       // Directions
input int      InpRN_OffsetPts   = 0;              // Entry offset beyond the range (points)
input bool     InpRN_MarketIfBeyond = true;        // Enter at market if price is already beyond a side
input long     InpRN_Magic       = 770052;

input group "========== 4. GOLDSPRING (gold symbol, Turtle Soup) =========="
input bool            InpGS_Enable            = true;
input string          InpGS_Symbol            = "XAUUSD";  // Exact broker name -- check Market Watch
input ENUM_TIMEFRAMES InpGS_Timeframe         = PERIOD_H4;
input bool            InpGS_EnableLongs       = true;
input bool            InpGS_EnableShorts      = false;
input double          InpGS_RR                = 1.0;
input int             InpGS_RefBars           = 1;         // [G5] bars in the reference extreme (1 = old behaviour, 20 = classic)
input bool            InpGS_BreakoutInDir     = false;
input bool            InpGS_RequireCloseBeyond= false;
input bool            InpGS_CancelOnRetest    = true;
input int             InpGS_ExpiryBars        = 0;         // [G2] 0 = never expire (NOT recommended)
input int             InpGS_MaxPending        = 1;         // [G2] cap on simultaneous resting orders (0 = no cap)
input bool            InpGS_OneTradeAtTime    = false;
input bool            InpGS_TradeMon          = true;
input bool            InpGS_TradeTue          = true;
input bool            InpGS_TradeWed          = true;
input bool            InpGS_TradeThu          = true;
input bool            InpGS_TradeFri          = false;
input long            InpGS_Magic             = 990011;

input group "========== 5. IBS (US indices, daily mean reversion) =========="
input bool     InpIB_Enable      = false;          // [N1] IBS on
input string   InpIB_Symbol1     = "US500";        // Symbol 1 (blank = not used)
input string   InpIB_Symbol2     = "USTEC";        // Symbol 2 (blank = not used)
input string   InpIB_SessStart   = "08:30";        // Session start (CT) = US cash open
input string   InpIB_Decide      = "14:55";        // Decision time (CT) = just before the US cash close
input int      InpIB_Window      = 15;             // Minutes after the decision time to keep trying
input double   InpIB_EntryIBS    = 0.10;           // Long entry: IBS at or below (short: 1 - this)
input double   InpIB_ExitIBS     = 0.70;           // Long exit: IBS at or above (short: 1 - this)
input bool     InpIB_ExitPrev    = true;           // Also exit beyond the previous session high/low
input int      InpIB_MaxHold     = 5;              // Max sessions in a trade
input bool     InpIB_UseMA       = true;           // Trend filter: longs above SMA, shorts below
input int      InpIB_MAPeriod    = 200;            // Trend filter SMA (days)
input EDirMode InpIB_Dir         = DIR_BOTH;       // Directions
input int      InpIB_ATRPeriod   = 14;             // Daily ATR period
input double   InpIB_StopATR     = 2.0;            // Disaster stop (x daily ATR)
input double   InpIB_MaxSpreadATR= 0.05;           // Max spread to enter (fraction of daily ATR, 0 = off)
input long     InpIB_Magic       = 770021;

input group "========== 6. RANGE 6J (USDJPY + XAUUSD, early Tokyo-range breakout) =========="
input string   InpRJ_DayStart    = "17:00";        // CME day start (CT) - both symbols
input int      InpRJ_CloseMin    = 1140;           // Auto close (1140 = 12:00 CT = 13:00 NY) - both symbols
input int      InpRJ_FriCloseMin = 1135;           // [v4.42] Friday auto close (1135 = 11:55 CT) - beats holiday early closes
input int      InpRJ_MaxLateMin  = 30;             // [v4.42] No orders more than this many minutes after range end (0 = no limit)
input double   InpRJ_SLRange     = 1.0;            // USDJPY stop = range size x (Gold has its own stop mode)
input bool     InpRJ_MarketIfBeyond = true;        // Enter at market if price is already beyond a side
input bool     InpRJ_Enable      = true;           // [N2] Range6J USDJPY on
input string   InpRJ_Symbol      = "USDJPY";       // USDJPY: symbol
input int      InpRJ_RangeStart  = 100;            // USDJPY: range start, minutes after the day start (100 = 18:40 CT = 19:40 NY)
input int      InpRJ_RangeEnd    = 400;            // USDJPY: range end = order time (400 = 23:40 CT = 00:40 NY)
input int      InpRJ_OffsetPts   = 0;              // USDJPY: entry offset beyond the range (points)
input long     InpRJ_Magic       = 770031;         // USDJPY: magic
input double   InpRJ_RiskMult    = 1.0;            // USDJPY: risk multiplier (x base risk)
input bool     InpRG_Enable      = true;           // [v4.42] Range6J GOLD on
input string   InpRG_Symbol      = "XAUUSD";       // Gold: symbol
input int      InpRG_RangeStart  = 100;            // Gold: range start (100 = 19:40 NY)
input int      InpRG_RangeEnd    = 400;            // Gold: range end = order time (400 = 00:40 NY)
input int      InpRG_OffsetPts   = 0;              // Gold: entry offset beyond the range (points)
input ERGStopMode InpRG_SLMode   = RG_SL_OPPOSITE_RANGE; // Gold only: stop at opposite range edge or % of entry
input double   InpRG_SLPricePct  = 1.0;             // Gold only: stop distance as % of entry price
input long     InpRG_Magic       = 770032;         // Gold: magic
input double   InpRG_RiskMult    = 0.5;            // Gold: risk multiplier (x base risk, 0.5 tested best)

input group "========== 7. NASMOM (Nasdaq 5-min momentum, M5) =========="
input bool     InpNM_Enable      = false;          // [N3] NasMom on
input string   InpNM_Symbol      = "USTEC";        // Symbol
input EDirMode InpNM_Dir         = DIR_LONG_ONLY;  // Directions (shorts had no edge in testing)
input string   InpNM_OpenCT      = "08:30";        // First 5-min candle start (CT) = 9:30 New York
input int      InpNM_EMAPeriod   = 12;             // EMA period (M5 closes)
input double   InpNM_StopPct     = 0.6;            // Stop loss, % of entry price
input double   InpNM_TrailStartR = 0.5;            // Trail starts once the trade has earned this many R
input int      InpNM_ATRPeriod   = 14;             // ATR period (M5)
input double   InpNM_TrailATR    = 6.0;            // Trail distance, x ATR behind the best price
input ENMTrail InpNM_TrailMode   = NMTRAIL_PROFIT_ONLY; // Where the trailing stop may sit
input double   InpNM_LockR       = 0.0;            // Profit the trailing stop must lock in at least (R)
input int      InpNM_WindowMin   = 10;             // Minutes after 08:35 CT to keep trying the entry
input bool     InpNM_OnePosition = false;          // Skip the day's signal while an older trade is still open
input long     InpNM_Magic       = 770041;

input group "========== 8. RANGE DE40 (server-time range breakout) =========="
input bool     InpRB_Enable      = false;          // [N4] RangeDE40 on
input string   InpRB_Symbol      = "DE40";         // Symbol (GER40 / DAX40 / DE40 tried automatically)
input string   InpRB_RangeStart  = "08:00";        // Range start (server time)
input string   InpRB_RangeEnd    = "11:00";        // Range end = order time (server time)
input string   InpRB_CloseTime   = "18:00";        // Close everything (server time)
input int      InpRB_OffsetPts   = 0;              // Entry offset beyond the range (points)
input bool     InpRB_MarketIfBeyond = true;        // Enter at market if price is already beyond a side
input long     InpRB_Magic       = 770051;

input group "========== 9. DONCHIAN (XAUUSD channel breakout) =========="
input bool            InpDC_Enable      = false;      // [N5] Donchian on
input string          InpDC_Symbol      = "XAUUSD";   // Symbol
input ENUM_TIMEFRAMES InpDC_ChanTF      = PERIOD_H1;  // Channel timeframe
input int             InpDC_Bars        = 175;        // Channel length (closed bars)
input ENUM_TIMEFRAMES InpDC_SigTF       = PERIOD_M1;  // Signal timeframe
input EDirMode        InpDC_Dir         = DIR_BOTH;   // Directions
input double          InpDC_SLPct       = 0.5;        // Stop, % from entry
input double          InpDC_TPPct       = 1.0;        // Target, % from entry
input double          InpDC_TrailArmPct = 0.5;        // Trailing stop arms at this % profit (0 = off)
input double          InpDC_TrailPct    = 0.1;        // Trailing distance, % of price
input long            InpDC_Magic       = 770061;

input group "========== 10. ATR CANDLE (XAUUSD big-candle breakout) =========="
input bool            InpAC_Enable      = false;      // [N6] ATRCandle on
input string          InpAC_Symbol      = "XAUUSD";   // Symbol
input ENUM_TIMEFRAMES InpAC_TF          = PERIOD_H1;  // Candle timeframe
input int             InpAC_ATRPeriod   = 200;        // ATR period
input double          InpAC_RangeMult   = 2.5;        // Candle range must exceed this x ATR
input double          InpAC_ZonePct     = 25.0;       // Close in the outer % of the range
input double          InpAC_SLPct       = 0.5;        // Stop, % from the candle close
input double          InpAC_TPPct       = 3.5;        // Target, % from the candle close
input int             InpAC_MaxOpen     = 3;          // Max ATRCandle trades open at once (0 = no cap)
input long            InpAC_Magic       = 770071;

input group "========== 12. LIQUIDITY HUNTER (gold, Gold X9 nine presets) =========="
input bool      InpLH_Enable       = true;          // [L1] Liquidity Hunter on
input string    InpLH_Symbol       = "XAUUSD";      // Symbol (exact broker name)
input double    InpLH_RiskMult     = 2.5;           // Risk of ALL nine together, x base risk (split by weight)
input double    InpLH_CapX         = 2.5;           // Max LH open risk, x its total risk (2.5 = tested, 0 = off)
input ELHMinLot InpLH_MinLot       = LHMIN_SKIP;    // When a strategy's share is below the minimum lot
input EDirMode  InpLH_Dir          = DIR_BOTH;      // Directions (tested both)
input int       InpLH_MaxSpreadPts = 0;             // Max spread to place orders, points (0 = off, as tested)
input double    InpLH_FracMinPct   = 0.02;          // Min distance price -> swing (% of price)
input double    InpLH_DupDist      = 0.05;          // Duplicate order distance (price units)
input bool      InpLH_BlockSameLvl = false;         // Also block a level that already has an open position
input int       InpLH_DaySwitchMin = 30;            // No new orders this many minutes either side of midnight (NY+7 clock)
input long      InpLH_Magic        = 770100;        // Base magic (strategy k = base + k)

input group "---------- 12.1 Liquidity Hunter strategy 1 (D1, 3/25) ----------"
input bool            InpLH1_On         = true;          // Run this strategy
input ENUM_TIMEFRAMES InpLH1_TF         = PERIOD_D1;     // Fractal timeframe
input ENUM_TIMEFRAMES InpLH1_Rescan     = PERIOD_M15;    // Rescan timeframe
input ENUM_TIMEFRAMES InpLH1_ExitTF     = PERIOD_M1;     // Exit management timeframe (CURRENT = every tick)
input int             InpLH1_Right      = 3;             // Fractal bars right
input int             InpLH1_Left       = 25;            // Fractal bars left
input int             InpLH1_Search     = 200;           // Max bars to search for a swing (not in video)
input int             InpLH1_MaxPend    = 5;             // Max pending orders per side
input double          InpLH1_ExpiryH    = 35;            // Pending expiry hours (EA-managed, 0 = never)
input int             InpLH1_MaxPos     = 10;            // Max open positions per side
input double          InpLH1_BuyOff     = -0.14;         // Buy entry offset (% , negative = below the high)
input double          InpLH1_SellOff    = -0.14;         // Sell entry offset (% , negative = above the low) (not in video: = buy offset)
input double          InpLH1_SL         = 3.0;           // Stop loss (% of price)
input double          InpLH1_TP         = 0.75;          // Take profit (% of price)
input double          InpLH1_TrailDist  = 0.2;           // Trailing distance (% , 0 = off) (not in video: S9 value)
input double          InpLH1_TrailStart = 0.2;           // Trailing starts at profit (%) (not in video: S9 value)
input double          InpLH1_TrailMax   = 1.0;           // Stop trailing once SL is this far in profit (%) (not in video: S9 value)
input double          InpLH1_SalvTrig   = 0.8;           // Salvage trigger: loss (%)
input double          InpLH1_SalvExit   = 0.15;          // Salvage TP distance from price (% , 0 = off) (not in video: S9 value)
input double          InpLH1_BETrig     = 0.45;          // Break-even trigger (% , 0 = off)
input double          InpLH1_BELock     = 0.025;         // Break-even lock (%) (not in video: S9 value)
input double          InpLH1_MyWeight   = 1.0;           // Weight in the LH risk split

input group "---------- 12.2 Liquidity Hunter strategy 2 (D1, 3/15) ----------"
input bool            InpLH2_On         = true;          // Run this strategy
input ENUM_TIMEFRAMES InpLH2_TF         = PERIOD_D1;     // Fractal timeframe
input ENUM_TIMEFRAMES InpLH2_Rescan     = PERIOD_M15;    // Rescan timeframe
input ENUM_TIMEFRAMES InpLH2_ExitTF     = PERIOD_M1;     // Exit management timeframe (CURRENT = every tick)
input int             InpLH2_Right      = 3;             // Fractal bars right
input int             InpLH2_Left       = 15;            // Fractal bars left
input int             InpLH2_Search     = 200;           // Max bars to search for a swing (not in video)
input int             InpLH2_MaxPend    = 5;             // Max pending orders per side (not in video)
input double          InpLH2_ExpiryH    = 35;            // Pending expiry hours (EA-managed, 0 = never) (not in video)
input int             InpLH2_MaxPos     = 10;            // Max open positions per side
input double          InpLH2_BuyOff     = -0.085;        // Buy entry offset (% , negative = below the high)
input double          InpLH2_SellOff    = -0.085;        // Sell entry offset (% , negative = above the low) (not in video: = buy offset)
input double          InpLH2_SL         = 0.5;           // Stop loss (% of price)
input double          InpLH2_TP         = 2.0;           // Take profit (% of price)
input double          InpLH2_TrailDist  = 0.2;           // Trailing distance (% , 0 = off) (not in video: S9 value)
input double          InpLH2_TrailStart = 0.2;           // Trailing starts at profit (%) (not in video: S9 value)
input double          InpLH2_TrailMax   = 1.0;           // Stop trailing once SL is this far in profit (%) (not in video: S9 value)
input double          InpLH2_SalvTrig   = 0.8;           // Salvage trigger: loss (%)
input double          InpLH2_SalvExit   = 0.15;          // Salvage TP distance from price (% , 0 = off) (not in video: S9 value)
input double          InpLH2_BETrig     = 0.25;          // Break-even trigger (% , 0 = off)
input double          InpLH2_BELock     = 0.025;         // Break-even lock (%) (not in video: S9 value)
input double          InpLH2_MyWeight   = 1.0;           // Weight in the LH risk split

input group "---------- 12.3 Liquidity Hunter strategy 3 (D1, 2/7) ----------"
input bool            InpLH3_On         = true;          // Run this strategy
input ENUM_TIMEFRAMES InpLH3_TF         = PERIOD_D1;     // Fractal timeframe
input ENUM_TIMEFRAMES InpLH3_Rescan     = PERIOD_H1;     // Rescan timeframe
input ENUM_TIMEFRAMES InpLH3_ExitTF     = PERIOD_M1;     // Exit management timeframe (CURRENT = every tick) (not in video)
input int             InpLH3_Right      = 2;             // Fractal bars right
input int             InpLH3_Left       = 7;             // Fractal bars left
input int             InpLH3_Search     = 20;            // Max bars to search for a swing
input int             InpLH3_MaxPend    = 5;             // Max pending orders per side (not in video)
input double          InpLH3_ExpiryH    = 35;            // Pending expiry hours (EA-managed, 0 = never) (not in video)
input int             InpLH3_MaxPos     = 10;            // Max open positions per side (not in video)
input double          InpLH3_BuyOff     = -0.065;        // Buy entry offset (% , negative = below the high)
input double          InpLH3_SellOff    = -0.065;        // Sell entry offset (% , negative = above the low) (not in video: = buy offset)
input double          InpLH3_SL         = 0.3;           // Stop loss (% of price)
input double          InpLH3_TP         = 1.65;          // Take profit (% of price)
input double          InpLH3_TrailDist  = 0.2;           // Trailing distance (% , 0 = off) (not in video: S9 value)
input double          InpLH3_TrailStart = 0.2;           // Trailing starts at profit (%) (not in video: S9 value)
input double          InpLH3_TrailMax   = 1.0;           // Stop trailing once SL is this far in profit (%) (not in video: S9 value)
input double          InpLH3_SalvTrig   = 0.5;           // Salvage trigger: loss (%)
input double          InpLH3_SalvExit   = 0.15;          // Salvage TP distance from price (% , 0 = off) (not in video: S9 value)
input double          InpLH3_BETrig     = 0.2;           // Break-even trigger (% , 0 = off)
input double          InpLH3_BELock     = 0.025;         // Break-even lock (%) (not in video: S9 value)
input double          InpLH3_MyWeight   = 1.0;           // Weight in the LH risk split

input group "---------- 12.4 Liquidity Hunter strategy 4 (H4, 8/12) ----------"
input bool            InpLH4_On         = true;          // Run this strategy
input ENUM_TIMEFRAMES InpLH4_TF         = PERIOD_H4;     // Fractal timeframe
input ENUM_TIMEFRAMES InpLH4_Rescan     = PERIOD_M15;    // Rescan timeframe (not in video)
input ENUM_TIMEFRAMES InpLH4_ExitTF     = PERIOD_M5;     // Exit management timeframe (CURRENT = every tick)
input int             InpLH4_Right      = 8;             // Fractal bars right
input int             InpLH4_Left       = 12;            // Fractal bars left
input int             InpLH4_Search     = 100;           // Max bars to search for a swing
input int             InpLH4_MaxPend    = 5;             // Max pending orders per side (not in video)
input double          InpLH4_ExpiryH    = 35;            // Pending expiry hours (EA-managed, 0 = never) (not in video)
input int             InpLH4_MaxPos     = 10;            // Max open positions per side
input double          InpLH4_BuyOff     = -0.025;        // Buy entry offset (% , negative = below the high)
input double          InpLH4_SellOff    = -0.025;        // Sell entry offset (% , negative = above the low) (not in video: = buy offset)
input double          InpLH4_SL         = 0.44;          // Stop loss (% of price)
input double          InpLH4_TP         = 3.1;           // Take profit (% of price)
input double          InpLH4_TrailDist  = 0.2;           // Trailing distance (% , 0 = off) (not in video: S9 value)
input double          InpLH4_TrailStart = 0.2;           // Trailing starts at profit (%) (not in video: S9 value)
input double          InpLH4_TrailMax   = 1.0;           // Stop trailing once SL is this far in profit (%) (not in video: S9 value)
input double          InpLH4_SalvTrig   = 0.9;           // Salvage trigger: loss (%)
input double          InpLH4_SalvExit   = 0.15;          // Salvage TP distance from price (% , 0 = off) (not in video: S9 value)
input double          InpLH4_BETrig     = 0.33;          // Break-even trigger (% , 0 = off)
input double          InpLH4_BELock     = 0.025;         // Break-even lock (%) (not in video: S9 value)
input double          InpLH4_MyWeight   = 1.0;           // Weight in the LH risk split

input group "---------- 12.5 Liquidity Hunter strategy 5 (H1, 19/30) ----------"
input bool            InpLH5_On         = true;          // Run this strategy
input ENUM_TIMEFRAMES InpLH5_TF         = PERIOD_H1;     // Fractal timeframe
input ENUM_TIMEFRAMES InpLH5_Rescan     = PERIOD_M15;    // Rescan timeframe
input ENUM_TIMEFRAMES InpLH5_ExitTF     = PERIOD_M1;     // Exit management timeframe (CURRENT = every tick) (not in video)
input int             InpLH5_Right      = 19;            // Fractal bars right
input int             InpLH5_Left       = 30;            // Fractal bars left
input int             InpLH5_Search     = 200;           // Max bars to search for a swing (not in video)
input int             InpLH5_MaxPend    = 1;             // Max pending orders per side (not in video)
input double          InpLH5_ExpiryH    = 15;            // Pending expiry hours (EA-managed, 0 = never) (not in video)
input int             InpLH5_MaxPos     = 10;            // Max open positions per side (not in video)
input double          InpLH5_BuyOff     = -0.045;        // Buy entry offset (% , negative = below the high)
input double          InpLH5_SellOff    = -0.045;        // Sell entry offset (% , negative = above the low) (not in video: = buy offset)
input double          InpLH5_SL         = 2.0;           // Stop loss (% of price)
input double          InpLH5_TP         = 0.35;          // Take profit (% of price)
input double          InpLH5_TrailDist  = 0.2;           // Trailing distance (% , 0 = off) (not in video: S9 value)
input double          InpLH5_TrailStart = 0.2;           // Trailing starts at profit (%) (not in video: S9 value)
input double          InpLH5_TrailMax   = 1.0;           // Stop trailing once SL is this far in profit (%) (not in video: S9 value)
input double          InpLH5_SalvTrig   = 0.7;           // Salvage trigger: loss (%)
input double          InpLH5_SalvExit   = 0.15;          // Salvage TP distance from price (% , 0 = off) (not in video: S9 value)
input double          InpLH5_BETrig     = 0.1;           // Break-even trigger (% , 0 = off)
input double          InpLH5_BELock     = 0.025;         // Break-even lock (%) (not in video: S9 value)
input double          InpLH5_MyWeight   = 1.0;           // Weight in the LH risk split

input group "---------- 12.6 Liquidity Hunter strategy 6 (H1, 25/25) ----------"
input bool            InpLH6_On         = true;          // Run this strategy
input ENUM_TIMEFRAMES InpLH6_TF         = PERIOD_H1;     // Fractal timeframe
input ENUM_TIMEFRAMES InpLH6_Rescan     = PERIOD_M5;     // Rescan timeframe
input ENUM_TIMEFRAMES InpLH6_ExitTF     = PERIOD_M1;     // Exit management timeframe (CURRENT = every tick) (not in video)
input int             InpLH6_Right      = 25;            // Fractal bars right
input int             InpLH6_Left       = 25;            // Fractal bars left
input int             InpLH6_Search     = 200;           // Max bars to search for a swing (not in video)
input int             InpLH6_MaxPend    = 1;             // Max pending orders per side (not in video)
input double          InpLH6_ExpiryH    = 15;            // Pending expiry hours (EA-managed, 0 = never) (not in video)
input int             InpLH6_MaxPos     = 10;            // Max open positions per side (not in video)
input double          InpLH6_BuyOff     = -0.06;         // Buy entry offset (% , negative = below the high)
input double          InpLH6_SellOff    = -0.06;         // Sell entry offset (% , negative = above the low) (not in video: = buy offset)
input double          InpLH6_SL         = 4.2;           // Stop loss (% of price)
input double          InpLH6_TP         = 0.33;          // Take profit (% of price)
input double          InpLH6_TrailDist  = 0.2;           // Trailing distance (% , 0 = off) (not in video: S9 value)
input double          InpLH6_TrailStart = 0.2;           // Trailing starts at profit (%) (not in video: S9 value)
input double          InpLH6_TrailMax   = 1.0;           // Stop trailing once SL is this far in profit (%) (not in video: S9 value)
input double          InpLH6_SalvTrig   = 0.8;           // Salvage trigger: loss (%)
input double          InpLH6_SalvExit   = 0.15;          // Salvage TP distance from price (% , 0 = off) (not in video: S9 value)
input double          InpLH6_BETrig     = 0.15;          // Break-even trigger (% , 0 = off)
input double          InpLH6_BELock     = 0.025;         // Break-even lock (%) (not in video: S9 value)
input double          InpLH6_MyWeight   = 1.0;           // Weight in the LH risk split

input group "---------- 12.7 Liquidity Hunter strategy 7 (H1, 23/25) ----------"
input bool            InpLH7_On         = true;          // Run this strategy
input ENUM_TIMEFRAMES InpLH7_TF         = PERIOD_H1;     // Fractal timeframe
input ENUM_TIMEFRAMES InpLH7_Rescan     = PERIOD_M5;     // Rescan timeframe
input ENUM_TIMEFRAMES InpLH7_ExitTF     = PERIOD_M5;     // Exit management timeframe (CURRENT = every tick)
input int             InpLH7_Right      = 23;            // Fractal bars right
input int             InpLH7_Left       = 25;            // Fractal bars left
input int             InpLH7_Search     = 200;           // Max bars to search for a swing (not in video)
input int             InpLH7_MaxPend    = 1;             // Max pending orders per side (not in video)
input double          InpLH7_ExpiryH    = 15;            // Pending expiry hours (EA-managed, 0 = never) (not in video)
input int             InpLH7_MaxPos     = 10;            // Max open positions per side (not in video)
input double          InpLH7_BuyOff     = -0.055;        // Buy entry offset (% , negative = below the high)
input double          InpLH7_SellOff    = -0.055;        // Sell entry offset (% , negative = above the low) (not in video: = buy offset)
input double          InpLH7_SL         = 0.87;          // Stop loss (% of price)
input double          InpLH7_TP         = 0.56;          // Take profit (% of price)
input double          InpLH7_TrailDist  = 0.2;           // Trailing distance (% , 0 = off) (not in video: S9 value)
input double          InpLH7_TrailStart = 0.2;           // Trailing starts at profit (%) (not in video: S9 value)
input double          InpLH7_TrailMax   = 1.0;           // Stop trailing once SL is this far in profit (%) (not in video: S9 value)
input double          InpLH7_SalvTrig   = 1.1;           // Salvage trigger: loss (%)
input double          InpLH7_SalvExit   = 0.15;          // Salvage TP distance from price (% , 0 = off) (not in video: S9 value)
input double          InpLH7_BETrig     = 0.13;          // Break-even trigger (% , 0 = off)
input double          InpLH7_BELock     = 0.025;         // Break-even lock (%) (not in video: S9 value)
input double          InpLH7_MyWeight   = 1.0;           // Weight in the LH risk split

input group "---------- 12.8 Liquidity Hunter strategy 8 (H1, 20/25) ----------"
input bool            InpLH8_On         = true;          // Run this strategy
input ENUM_TIMEFRAMES InpLH8_TF         = PERIOD_H1;     // Fractal timeframe
input ENUM_TIMEFRAMES InpLH8_Rescan     = PERIOD_M15;    // Rescan timeframe
input ENUM_TIMEFRAMES InpLH8_ExitTF     = PERIOD_M1;     // Exit management timeframe (CURRENT = every tick)
input int             InpLH8_Right      = 20;            // Fractal bars right
input int             InpLH8_Left       = 25;            // Fractal bars left
input int             InpLH8_Search     = 200;           // Max bars to search for a swing (not in video)
input int             InpLH8_MaxPend    = 1;             // Max pending orders per side (not in video)
input double          InpLH8_ExpiryH    = 15;            // Pending expiry hours (EA-managed, 0 = never) (not in video)
input int             InpLH8_MaxPos     = 10;            // Max open positions per side (not in video)
input double          InpLH8_BuyOff     = -0.06;         // Buy entry offset (% , negative = below the high)
input double          InpLH8_SellOff    = -0.06;         // Sell entry offset (% , negative = above the low) (not in video: = buy offset)
input double          InpLH8_SL         = 0.68;          // Stop loss (% of price)
input double          InpLH8_TP         = 0.43;          // Take profit (% of price)
input double          InpLH8_TrailDist  = 0.2;           // Trailing distance (% , 0 = off) (not in video: S9 value)
input double          InpLH8_TrailStart = 0.2;           // Trailing starts at profit (%) (not in video: S9 value)
input double          InpLH8_TrailMax   = 1.0;           // Stop trailing once SL is this far in profit (%) (not in video: S9 value)
input double          InpLH8_SalvTrig   = 0.7;           // Salvage trigger: loss (%)
input double          InpLH8_SalvExit   = 0.15;          // Salvage TP distance from price (% , 0 = off) (not in video: S9 value)
input double          InpLH8_BETrig     = 0.1;           // Break-even trigger (% , 0 = off)
input double          InpLH8_BELock     = 0.025;         // Break-even lock (%) (not in video: S9 value)
input double          InpLH8_MyWeight   = 1.0;           // Weight in the LH risk split

input group "---------- 12.9 Liquidity Hunter strategy 9 (H1, 5/5) ----------"
input bool            InpLH9_On         = true;          // Run this strategy
input ENUM_TIMEFRAMES InpLH9_TF         = PERIOD_H1;     // Fractal timeframe
input ENUM_TIMEFRAMES InpLH9_Rescan     = PERIOD_M15;    // Rescan timeframe
input ENUM_TIMEFRAMES InpLH9_ExitTF     = PERIOD_M1;     // Exit management timeframe (CURRENT = every tick)
input int             InpLH9_Right      = 5;             // Fractal bars right
input int             InpLH9_Left       = 5;             // Fractal bars left
input int             InpLH9_Search     = 200;           // Max bars to search for a swing
input int             InpLH9_MaxPend    = 1;             // Max pending orders per side
input double          InpLH9_ExpiryH    = 15;            // Pending expiry hours (EA-managed, 0 = never)
input int             InpLH9_MaxPos     = 10;            // Max open positions per side
input double          InpLH9_BuyOff     = -0.08;         // Buy entry offset (% , negative = below the high)
input double          InpLH9_SellOff    = -0.08;         // Sell entry offset (% , negative = above the low)
input double          InpLH9_SL         = 2.0;           // Stop loss (% of price)
input double          InpLH9_TP         = 0.7;           // Take profit (% of price)
input double          InpLH9_TrailDist  = 0.2;           // Trailing distance (% , 0 = off)
input double          InpLH9_TrailStart = 0.2;           // Trailing starts at profit (%)
input double          InpLH9_TrailMax   = 1.0;           // Stop trailing once SL is this far in profit (%)
input double          InpLH9_SalvTrig   = 1.0;           // Salvage trigger: loss (%)
input double          InpLH9_SalvExit   = 0.15;          // Salvage TP distance from price (% , 0 = off)
input double          InpLH9_BETrig     = 0.1;           // Break-even trigger (% , 0 = off)
input double          InpLH9_BELock     = 0.025;         // Break-even lock (%)
input double          InpLH9_MyWeight   = 0.5;           // Weight in the LH risk split (half: riskiest)

input group "========== FRIDAY HARD CLOSE (optional) =========="
input bool      InpFC_Enable        = false;             // Close everything before the weekend (OFF = v4.00 behaviour)
input int       InpFC_MinutesBefore = 30;                // Minutes before the Friday market close
input bool      InpFC_Gold          = true;              // Apply to GoldSpring + Donchian + ATRCandle
input bool      InpFC_Index         = true;              // Apply to VaultBreak + NightORB
input bool      InpFC_NasMom        = true;              // Apply to NasMom (v4.30)
input bool      InpFC_DeletePending = true;              // Also delete this EA's pending orders
input bool      InpFC_BlockEntries  = true;              // Block new entries from then until the market reopens
input EFCSource InpFC_CloseSource   = FC_SRC_SESSIONS;   // Where the Friday close time comes from
input string    InpFC_ManualClose   = "23:55";           // Friday close, SERVER time (manual source, or fallback)

input group "========== DASHBOARD =========="
input bool             InpShowDash   = true;   // Automatically disabled in non-visual tester runs
input ENUM_BASE_CORNER InpDashCorner = CORNER_LEFT_UPPER;
input int              InpDashX      = 12;
input int              InpDashY      = 22;
input color            InpDashAccent = C'45,212,191';   // Dashboard accent colour
input bool             InpDashStartMin = false;          // Start the dashboard minimised
input double           InpDashScale  = 0.0;              // Dashboard scale (0 = auto from screen DPI; e.g. 1.25, 1.5, 2)
input bool             InpClampStops = true;   // Clamp SL/TP to the broker stops level instead of skipping

//====================================================================
//  GLOBAL STATE
//====================================================================
string   g_sym;                      // chart symbol -- the index strategies
bool     g_dashOn = false;
bool     g_busy   = false;
datetime g_lastPassSecond = 0;
datetime g_stampVB = 0, g_stampNO = 0, g_stampGS = 0;
double   g_lhShare[9];               // [L1] Liquidity Hunter: each strategy's share of its total risk

double   g_dayStartEquity  = 0.0;
double   g_dayStartBalance = 0.0;
int      g_dayStamp        = 0;
bool     g_dailyLocked     = false;
string   g_dailyLockReason = "";

double   g_pfStartBalance = 0.0;
bool     g_pfLocked       = false;
string   g_pfLockReason   = "";

int      g_anchorMin, g_sessStartMin, g_sessEndMin;
ENUM_TIMEFRAMES g_sessTF = PERIOD_H1;

string GVPrefix() { return "GNQUAD_" + IntegerToString((long)AccountInfoInteger(ACCOUNT_LOGIN)) + "_"; }

void DLog(EDebugMode lvl, string tag, string msg)
{
   if((int)InpDebugMode < (int)lvl) return;
   PrintFormat("[%s] %s", tag, msg);
}

//====================================================================
//  TIME CONVERSION  -- [P3] cached
//
//  Two separate clocks, never to be conflated: the BROKER's clock (may
//  follow US DST, EU DST, or nothing) and US Central (always US DST).
//  Boundary timestamps are derived once per calendar year; the resulting
//  offset is cached per hour. A DST transition can only land on an hour
//  boundary, so hour-granularity caching is exact, not approximate.
//====================================================================
#define DSTCACHE 4
struct SDstYear { int year; datetime usStart, usEnd, euStart, euEnd; };
SDstYear g_dstCache[DSTCACHE];
int      g_dstCount = 0;

datetime TZ_NthSunday(int year, int mon, int nth)
{
   MqlDateTime s; ZeroMemory(s);
   s.year = year; s.mon = mon; s.day = 1;
   datetime first = StructToTime(s);
   MqlDateTime f; TimeToStruct(first, f);
   int firstSun = 1 + ((7 - f.day_of_week) % 7);
   int d;
   if(nth > 0) d = firstSun + (nth - 1) * 7;
   else { d = firstSun; while(d + 7 <= 31) d += 7; }
   s.day = d;
   return StructToTime(s);
}

int TZ_YearSlot(int year)
{
   for(int i = 0; i < g_dstCount; i++) if(g_dstCache[i].year == year) return i;
   int slot = (g_dstCount < DSTCACHE) ? g_dstCount++ : (year % DSTCACHE);
   g_dstCache[slot].year    = year;
   g_dstCache[slot].usStart = TZ_NthSunday(year, 3, 2)   + 8 * 3600;
   g_dstCache[slot].usEnd   = TZ_NthSunday(year, 11, 1)  + 7 * 3600;
   g_dstCache[slot].euStart = TZ_NthSunday(year, 3, -1)  + 3600;
   g_dstCache[slot].euEnd   = TZ_NthSunday(year, 10, -1) + 3600;
   return slot;
}

bool TZ_IsUSDST(datetime utc)
{
   MqlDateTime s; TimeToStruct(utc, s);
   int i = TZ_YearSlot(s.year);
   return (utc >= g_dstCache[i].usStart && utc < g_dstCache[i].usEnd);
}

bool TZ_IsEUDST(datetime utc)
{
   MqlDateTime s; TimeToStruct(utc, s);
   int i = TZ_YearSlot(s.year);
   return (utc >= g_dstCache[i].euStart && utc < g_dstCache[i].euEnd);
}

// Two-pass so the offset is self-consistent. A single-pass guess using
// the winter offset flips its own answer in the final hour before the
// autumn fall-back and returns a timestamp one hour late.
datetime TZ_ServerToUTC_Raw(datetime t)
{
   long std = InpTZServerUTC;
   if(InpTZMode == TZ_FIXED) return (datetime)((long)t - std * 3600);
   long off = 0;
   for(int pass = 0; pass < 2; pass++)
   {
      datetime u = (datetime)((long)t - (std + off) * 3600);
      bool dst = (InpTZMode == TZ_US_DST) ? TZ_IsUSDST(u) : TZ_IsEUDST(u);
      long newOff = dst ? 1 : 0;
      if(newOff == off) return u;
      off = newOff;
   }
   return (datetime)((long)t - (std + off) * 3600);
}

long g_ctOffHour = LONG_MIN, g_ctOffSecs = 0;

long TZ_CTOffsetSeconds(datetime t)
{
   long hr = (long)t / 3600;
   if(hr == g_ctOffHour) return g_ctOffSecs;
   datetime u  = TZ_ServerToUTC_Raw(t);
   datetime ct = (datetime)((long)u - 6 * 3600 + (TZ_IsUSDST(u) ? 3600 : 0));
   g_ctOffHour = hr;
   g_ctOffSecs = (long)t - (long)ct;
   return g_ctOffSecs;
}

datetime TZ_ServerToCT(datetime t) { return (datetime)((long)t - TZ_CTOffsetSeconds(t)); }

int      CT_Minutes(datetime srv)  { long ct = (long)TZ_ServerToCT(srv); return (int)((ct % 86400) / 60); }
long     CT_DayId(datetime srv)    { return (long)TZ_ServerToCT(srv) / 86400; }
datetime CT_DayStart(datetime srv) { long ct = (long)TZ_ServerToCT(srv); return (datetime)((long)srv - (ct % 86400)); }

// [T1.02] REFERENCE CLOCK = New York + 7h (= Central + 8h), the server clock of the backtest broker
// (Vantage / GMT+2/+3 type). Server-time settings (RangeDE40 times) and GoldSpring's H4 candles are
// read on this clock, so a broker with another server clock (e.g. BrightFunded, 2h behind) trades
// exactly like the backtest. On a NY+7 broker RefShift() is 0 and nothing changes.
datetime RefTime(datetime srv)  { return (datetime)((long)TZ_ServerToCT(srv) + 8 * 3600); }
long     RefShift(datetime srv) { return (long)RefTime(srv) - (long)srv; }

bool TZ_Verify()
{
   MqlDateTime d; TimeToStruct(TimeCurrent(), d);
   MqlDateTime w; ZeroMemory(w); w.year = d.year; w.mon = 1; w.day = 15; w.hour = 12;
   MqlDateTime s; ZeroMemory(s); s.year = d.year; s.mon = 7; s.day = 15; s.hour = 12;
   datetime winter = StructToTime(w), summer = StructToTime(s);

   double offW = (double)TZ_CTOffsetSeconds(winter) / 3600.0;
   double offS = (double)TZ_CTOffsetSeconds(summer) / 3600.0;

   PrintFormat("[TZ] server->Central offset:  winter=%.1fh  summer=%.1fh   (mode=%d, winter UTC offset=%d)",
               offW, offS, (int)InpTZMode, InpTZServerUTC);
   PrintFormat("[TZ] server %s  ==  Central %s",
               TimeToString(TimeCurrent(), TIME_DATE|TIME_MINUTES),
               TimeToString(TZ_ServerToCT(TimeCurrent()), TIME_DATE|TIME_MINUTES));

   if(MathAbs(offW - offS) > 0.01)
      PrintFormat("[TZ] NOTE: the offset CHANGES between seasons (%.1f vs %.1f). Correct for a broker that does NOT "
                  "follow US DST; wrong for a NY-close broker. Confirm this matches yours.", offW, offS);

   // [T1.02] live account: compare the settings with the real server clock (works for ANY broker)
   if(!MQLInfoInteger(MQL_TESTER))
   {
      long live = (long)MathRound(((double)TimeTradeServer() - (double)TimeGMT()) / 3600.0);
      long cfg  = (long)MathRound(((double)TimeCurrent() - (double)TZ_ServerToUTC_Raw(TimeCurrent())) / 3600.0);
      PrintFormat("[TZ] live server clock = UTC%+d, settings give UTC%+d", (int)live, (int)cfg);
      if(live != cfg)
      {
         PrintFormat("[TZ] *** MISMATCH *** set InpTZServerUTC / InpTZMode so the settings give UTC%+d now.", (int)live);
         return false;
      }
      PrintFormat("[TZ] PASS - live clock matches. Reference clock (NY+7) = server %+d h.", (int)(RefShift(TimeCurrent()) / 3600));
      return true;
   }

   datetime d1 = iTime(g_sym, PERIOD_D1, 1);
   if(d1 <= 0) { Print("[TZ] No daily bar yet - alignment check skipped."); return true; }

   int ctMin = CT_Minutes(d1);
   PrintFormat("[TZ] Broker daily bar opens at %02d:%02d Central.", ctMin / 60, ctMin % 60);
   if(ctMin == 16 * 60) { Print("[TZ] PASS - daily bar alignment confirms the configuration."); return true; }

   PrintFormat("[TZ] *** MISMATCH *** A NY-close broker's daily bar must open at 16:00 Central; yours opens at "
               "%02d:%02d, so every index session time is shifted by %d minutes. Adjust InpTZServerUTC / InpTZMode "
               "until this reads 16:00.", ctMin / 60, ctMin % 60, ctMin - 16 * 60);
   return false;
}

//====================================================================
//  PER-SYMBOL HELPERS
//====================================================================
bool ParseHHMM(string s, int &minutes)
{
   string p[];
   StringTrimLeft(s); StringTrimRight(s);
   if(StringSplit(s, ':', p) != 2) return false;
   int h = (int)StringToInteger(p[0]);
   int m = (int)StringToInteger(p[1]);
   if(h < 0 || h > 24 || m < 0 || m > 59) return false;
   minutes = h * 60 + m;
   return true;
}

double SymPoint(string s)  { return SymbolInfoDouble(s, SYMBOL_POINT); }
int    SymDigits(string s) { return (int)SymbolInfoInteger(s, SYMBOL_DIGITS); }
double SymAsk(string s)    { return SymbolInfoDouble(s, SYMBOL_ASK); }
double SymBid(string s)    { return SymbolInfoDouble(s, SYMBOL_BID); }

// [G1] Freeze level matters as much as stops level: inside the freeze
// band the broker refuses BOTH modification and deletion.
double SymMinStopDist(string s)
{
   long lvl = MathMax(SymbolInfoInteger(s, SYMBOL_TRADE_STOPS_LEVEL),
                      SymbolInfoInteger(s, SYMBOL_TRADE_FREEZE_LEVEL));
   return (double)lvl * SymPoint(s);
}

bool ResolveSymbol(string want, string tag)
{
   if(want == "") { PrintFormat("[%s] SYMBOL ERROR: empty symbol string.", tag); return false; }
   if(!SymbolSelect(want, true))
   {
      PrintFormat("[%s] SYMBOL ERROR: '%s' could not be selected. Check the exact name in Market Watch "
                  "(Vantage often uses a suffix, e.g. 'XAUUSD.m' / 'NAS100-ECN').", tag, want);
      return false;
   }
   PrintFormat("[%s] Symbol OK: %s | digits=%d point=%.5f tickValue=%.5f stops=%d freeze=%d",
               tag, want, (int)SymbolInfoInteger(want, SYMBOL_DIGITS), SymbolInfoDouble(want, SYMBOL_POINT),
               SymbolInfoDouble(want, SYMBOL_TRADE_TICK_VALUE),
               (int)SymbolInfoInteger(want, SYMBOL_TRADE_STOPS_LEVEL),
               (int)SymbolInfoInteger(want, SYMBOL_TRADE_FREEZE_LEVEL));
   return true;
}

bool IsOurMagic(long m)
{
   return (m == InpVB_Magic || m == InpNO_Magic || m == InpGS_Magic ||
           m == InpIB_Magic || m == InpRJ_Magic || m == InpRG_Magic || m == InpNM_Magic ||
           m == InpRB_Magic || m == InpRN_Magic || m == InpDC_Magic || m == InpAC_Magic ||
           (m > InpLH_Magic && m <= InpLH_Magic + 9));
}

int TotalOpenPositions()
{
   if(PositionsTotal() == 0) return 0;
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i); if(t == 0) continue;
      if(IsOurMagic(PositionGetInteger(POSITION_MAGIC))) n++;
   }
   return n;
}

//====================================================================
//  RISK ENGINE
//====================================================================
double NormLot(string sym, double lots)
{
   double mn = SymbolInfoDouble(sym, SYMBOL_VOLUME_MIN);
   double mx = SymbolInfoDouble(sym, SYMBOL_VOLUME_MAX);
   double st = SymbolInfoDouble(sym, SYMBOL_VOLUME_STEP);
   if(st <= 0.0) st = 0.01;
   lots = MathFloor(lots / st) * st;
   return MathMin(MathMax(lots, mn), mx);
}

// [R1] per-strategy risk multiplier
double RiskMult(string tag)
{
   if(tag == "VaultBrk")   return InpVB_RiskMult;
   if(tag == "NightORB")   return InpNO_RiskMult;
   if(tag == "GoldSpring") return InpGS_RiskMult;
   if(StringFind(tag, "IBS") == 0) return InpIB_RiskMult;
   if(tag == "Range6J")    return InpRJ_RiskMult;
   if(tag == "6J_Gold")    return InpRG_RiskMult;
   if(tag == "NasMom")     return InpNM_RiskMult;
   if(tag == "RangeDE40")  return InpRB_RiskMult;
   if(tag == "RangeNAS")   return InpRN_RiskMult;
   if(tag == "Donchian")   return InpDC_RiskMult;
   if(tag == "ATRCandle")  return InpAC_RiskMult;
   if(tag == "LiqHunter")  return InpLH_RiskMult;
   if(StringFind(tag, "LH_S") == 0)                      // [L1] one LH strategy: its share of LH's total risk
   {
      int k = (int)StringToInteger(StringSubstr(tag, 4)) - 1;
      return (k >= 0 && k < 9) ? InpLH_RiskMult * g_lhShare[k] : 0.0;
   }
   return 1.0;
}

// money lost if `lots` of `sym` entered at `entry` are stopped at `sl`
double LossAtStop(string sym, bool buy, double lots, double entry, double sl)
{
   if(sl <= 0.0 || lots <= 0.0) return 0.0;
   if(buy && sl >= entry) return 0.0;
   if(!buy && sl <= entry) return 0.0;
   double pr = 0.0;
   if(OrderCalcProfit(buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, sym, lots, entry, sl, pr)) return MathAbs(pr);
   double tv = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_VALUE), ts = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
   if(tv <= 0.0 || ts <= 0.0) return 0.0;
   return MathAbs(entry - sl) / ts * tv * lots;
}

// [R3] risk of all open positions + resting stop orders of this EA (Liquidity Hunter's resting orders excluded: own cap).
// Range6J (USDJPY + gold), RangeDE40 and RangeNAS OCO pairs can never both fill, so only the larger side counts.
double OpenRiskMoney(bool skipRJPending = false)
{
   double sum = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i); if(t == 0) continue;
      if(!IsOurMagic(PositionGetInteger(POSITION_MAGIC))) continue;
      bool buy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      sum += LossAtStop(PositionGetString(POSITION_SYMBOL), buy, PositionGetDouble(POSITION_VOLUME),
                        PositionGetDouble(POSITION_PRICE_OPEN), PositionGetDouble(POSITION_SL));
   }
   double rjBuy = 0.0, rjSell = 0.0, rbBuy = 0.0, rbSell = 0.0, rgBuy = 0.0, rgSell = 0.0, rnBuy = 0.0, rnSell = 0.0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong t = OrderGetTicket(i); if(t == 0) continue;
      long mg = OrderGetInteger(ORDER_MAGIC);
      if(!IsOurMagic(mg)) continue;
      long ty = OrderGetInteger(ORDER_TYPE);
      bool buy = (ty == ORDER_TYPE_BUY_STOP || ty == ORDER_TYPE_BUY_LIMIT || ty == ORDER_TYPE_BUY_STOP_LIMIT);
      double r = LossAtStop(OrderGetString(ORDER_SYMBOL), buy, OrderGetDouble(ORDER_VOLUME_CURRENT),
                            OrderGetDouble(ORDER_PRICE_OPEN), OrderGetDouble(ORDER_SL));
      if(mg > InpLH_Magic && mg <= InpLH_Magic + 9) continue;   // [L1] LH resting orders: LH has its own cap (InpLH_CapX)
      if(mg == InpRJ_Magic) { if(skipRJPending) continue; if(buy) rjBuy += r; else rjSell += r; }
      else if(mg == InpRB_Magic) { if(skipRJPending) continue; if(buy) rbBuy += r; else rbSell += r; }
      else if(mg == InpRG_Magic) { if(skipRJPending) continue; if(buy) rgBuy += r; else rgSell += r; }
      else if(mg == InpRN_Magic) { if(skipRJPending) continue; if(buy) rnBuy += r; else rnSell += r; }
      else sum += r;
   }
   return sum + MathMax(rjBuy, rjSell) + MathMax(rbBuy, rbSell) + MathMax(rgBuy, rgSell) + MathMax(rnBuy, rnSell);
}

double CalcLots(string sym, double entry, double sl, string tag)
{
   double slDist = MathAbs(entry - sl);
   double mult   = MathMax(0.0, RiskMult(tag));
   if(mult <= 0.0) { DLog(DEBUG_NORMAL, tag, "Entry skipped: risk multiplier is 0."); return 0.0; }

   double lots;
   double targetRiskMoney = 0.0;
   bool buy = (sl < entry);
   if(InpRiskMode == RISK_FIXED_LOT) lots = NormLot(sym, InpFixedLot * mult);
   else
   {
      if(slDist <= 0.0) { DLog(DEBUG_ERRORS, tag, "Lot calc FAILED: stop distance is zero."); return 0.0; }

      double pt = SymPoint(sym);
      if(InpMinRiskPts > 0 && slDist < InpMinRiskPts * pt)
      {
         DLog(DEBUG_NORMAL, tag, StringFormat("Entry REJECTED: stop distance %.1f pts is under the %d-point minimum.",
                                              slDist / pt, InpMinRiskPts));
         return 0.0;
      }

      double riskMoney = ((InpRiskMode == RISK_FIXED_DOLLAR)
                           ? InpFixedDollarRisk
                           : AccountInfoDouble(ACCOUNT_EQUITY) * InpRiskPercent / 100.0) * mult;
      if(riskMoney <= 0.0) { DLog(DEBUG_ERRORS, tag, "Lot calc FAILED: risk amount <= 0."); return 0.0; }
      targetRiskMoney = riskMoney;

      double tickVal  = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_VALUE);
      double tickSize = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
      if(tickVal <= 0.0 || tickSize <= 0.0)
      { DLog(DEBUG_ERRORS, tag, "Lot calc FAILED: invalid tick value/size for " + sym + "."); return 0.0; }

      // v4.41: money per lot from the broker's own profit calculation (handles EUR/JPY-quoted symbols
      // correctly; the tick-value formula sized DE40 ~11% too big in the tester). Tick value is the fallback.
      double moneyPerLot = LossAtStop(sym, sl < entry, 1.0, entry, sl);
      if(moneyPerLot <= 0.0) moneyPerLot = (slDist / tickSize) * tickVal;
      if(moneyPerLot <= 0.0) { DLog(DEBUG_ERRORS, tag, "Lot calc FAILED: money-per-lot <= 0."); return 0.0; }

      lots = NormLot(sym, riskMoney / moneyPerLot);
      if(lots <= 0.0)
      {
         PrintFormat("[%s] Lot calculation failed on %s: risk=%.2f stopDist=%.5f min=%.2f max=%.2f step=%.2f",
                     tag, sym, riskMoney, slDist, SymbolInfoDouble(sym, SYMBOL_VOLUME_MIN),
                     SymbolInfoDouble(sym, SYMBOL_VOLUME_MAX), SymbolInfoDouble(sym, SYMBOL_VOLUME_STEP));
         return 0.0;
      }
   }

   // The target in fixed-lot mode is the risk of the requested lot size before
   // broker minimum-volume rounding. This lets the tolerance reject a minimum
   // lot that would exceed the configured risk by too much.
   if(InpRiskMode == RISK_FIXED_LOT && slDist > 0.0)
      targetRiskMoney = LossAtStop(sym, buy, InpFixedLot * mult, entry, sl);

   // [R2] / [R3] risk caps (need a stop to measure the risk)
   if((InpRiskTolerancePct >= 0.0 || InpMaxRiskTradePct > 0.0 || InpMaxOpenRiskPct > 0.0) && slDist > 0.0)
   {
      double eq  = AccountInfoDouble(ACCOUNT_EQUITY);
      double r   = LossAtStop(sym, buy, lots, entry, sl);
      double allowedRisk = targetRiskMoney * (1.0 + MathMax(0.0, InpRiskTolerancePct) / 100.0);
      if(InpRiskTolerancePct >= 0.0 && targetRiskMoney > 0.0 && r > allowedRisk + 1e-6)
      {
         DLog(DEBUG_NORMAL, tag, StringFormat("Entry SKIPPED: %.2f lots would risk %.2f, above the %.2f maximum (target %.2f + %.1f%% tolerance).",
                                              lots, r, allowedRisk, targetRiskMoney, MathMax(0.0, InpRiskTolerancePct)));
         return 0.0;
      }
      if(InpMaxRiskTradePct > 0.0 && eq > 0.0 && r > eq * InpMaxRiskTradePct / 100.0 + 1e-6)
      {
         DLog(DEBUG_NORMAL, tag, StringFormat("Entry SKIPPED: %.2f lots would risk %.2f%% (cap %.2f%%) - the minimum lot is too big for this stop.",
                                              lots, r / eq * 100.0, InpMaxRiskTradePct));
         return 0.0;
      }
      if(InpMaxOpenRiskPct > 0.0 && eq > 0.0)
      {
         double open = OpenRiskMoney(tag == "Range6J" || tag == "6J_Gold" || tag == "RangeDE40" || tag == "RangeNAS");   // the other OCO order is never both filled
         if(open + r > eq * InpMaxOpenRiskPct / 100.0 + 1e-6)
         {
            DLog(DEBUG_NORMAL, tag, StringFormat("Entry SKIPPED: open risk %.2f%% + this trade %.2f%% > cap %.2f%%.",
                                                 open / eq * 100.0, r / eq * 100.0, InpMaxOpenRiskPct));
            return 0.0;
         }
      }
   }
   return lots;
}

// [G3] shared free-margin pre-check
bool MarginOK(string sym, bool buy, double lots, double price, string tag)
{
   double margin;
   if(!OrderCalcMargin(buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, sym, lots, price, margin)) return true;
   if(margin <= AccountInfoDouble(ACCOUNT_MARGIN_FREE)) return true;
   DLog(DEBUG_ERRORS, tag, StringFormat("Entry skipped: free margin %.2f is short of the %.2f required.",
                                        AccountInfoDouble(ACCOUNT_MARGIN_FREE), margin));
   return false;
}

bool SpreadOK(string sym, string tag)
{
   if(!InpUseSpreadFilter) return true;
   if(StringFind(tag, "IBS") == 0 || tag == "Range6J" || tag == "6J_Gold" || tag == "NasMom" ||
      tag == "RangeDE40" || tag == "RangeNAS" || tag == "Donchian" || tag == "ATRCandle" || StringFind(tag, "LH_") == 0) return true;   // tested without the global spread filter
   long sp = SymbolInfoInteger(sym, SYMBOL_SPREAD);
   if(sp > InpMaxSpreadPts)
   {
      DLog(DEBUG_NORMAL, tag, StringFormat("Entry BLOCKED: spread %d > max %d pts", (int)sp, InpMaxSpreadPts));
      return false;
   }
   return true;
}

//====================================================================
//  [W1] FRIDAY HARD CLOSE
//  Close times are seconds after Friday 00:00 SERVER time. A value
//  above 86400 means the Friday session runs past midnight.
//====================================================================
int g_fcCloseIdx = -1, g_fcCloseGS = -1;
int g_fcManualSecs = -1;
bool g_timerFCOnly = false;   // timer exists only to run the Friday close (tester, or live with no timer)
string g_fcSrcIdx = "", g_fcSrcGS = "";

int FC_SessionCloseSecs(string sym)
{
   if(sym == "") return -1;
   long best = -1;
   datetime from = 0, to = 0;
   for(uint i = 0; i < 16; i++)
   {
      if(!SymbolInfoSessionTrade(sym, FRIDAY, i, from, to)) break;
      long f = (long)from, t = (long)to;
      if(t == f) continue;
      if(t < f) t += 86400;                 // session runs past midnight
      if(t > best) best = t;
   }
   return (int)best;
}

int FC_ResolveClose(string sym, string &src)
{
   if(InpFC_CloseSource == FC_SRC_SESSIONS)
   {
      int secs = FC_SessionCloseSecs(sym);
      if(secs > 0) { src = "symbol sessions"; return secs; }
      src = "manual (no session data)";
      return g_fcManualSecs;
   }
   src = "manual";
   return g_fcManualSecs;
}

string FC_SecsText(int secs)
{
   if(secs < 0) return "n/a";
   int s = secs % 86400;
   string t = StringFormat("%02d:%02d", s / 3600, (s % 3600) / 60);
   if(secs >= 86400) t += " Sat";
   return t;
}

int FC_CloseSecsFor(string sym)
{
   if(sym == g_sym        && g_fcCloseIdx > 0) return g_fcCloseIdx;
   if(sym == InpGS_Symbol && g_fcCloseGS  > 0) return g_fcCloseGS;
   return g_fcManualSecs;
}

// True from (Friday close - N minutes) until the end of Sunday, server time.
bool FC_InWindow(string sym)
{
   int closeSecs = FC_CloseSecsFor(sym);
   if(closeSecs <= 0) return false;
   datetime now = TimeCurrent();
   MqlDateTime dt; TimeToStruct(now, dt);
   int back;
   if(dt.day_of_week == 5)      back = 0;
   else if(dt.day_of_week == 6) back = 1;
   else if(dt.day_of_week == 0) back = 2;
   else return false;
   long fridayStart = (long)now - (long)(dt.hour * 3600 + dt.min * 60 + dt.sec) - (long)back * 86400;
   long windowStart = fridayStart + closeSecs - (long)InpFC_MinutesBefore * 60;
   return ((long)now >= windowStart);
}

bool FC_IsGoldMagic(long m)  { return (m == InpGS_Magic || m == InpDC_Magic || m == InpAC_Magic); }
bool FC_IsIndexMagic(long m) { return (m == InpVB_Magic || m == InpNO_Magic); }

bool FC_AppliesToMagic(long m)
{
   return (InpFC_Gold && FC_IsGoldMagic(m)) || (InpFC_Index && FC_IsIndexMagic(m)) || (InpFC_NasMom && m == InpNM_Magic);
}

bool FC_BlocksEntry(string sym, string tag)
{
   if(!InpFC_Enable || !InpFC_BlockEntries) return false;
   bool isGold  = (tag == "GoldSpring" || tag == "Donchian" || tag == "ATRCandle");
   if(tag == "RangeDE40") return false;                     // closes at 18:00 by itself
   if(tag == "RangeNAS")  return false;                     // [N8] closes at its own close time
   if(StringFind(tag, "LH_") == 0) return false;            // [L1] Liquidity Hunter: tested holding over weekends
   bool isIndex = (tag == "VaultBrk" || tag == "NightORB");
   if(tag == "NasMom") return (InpFC_NasMom && FC_InWindow(sym));
   if(!isGold && !isIndex) { isGold = (sym == InpGS_Symbol); isIndex = (sym == g_sym); }
   if(!((isGold && InpFC_Gold) || (isIndex && InpFC_Index))) return false;
   return FC_InWindow(sym);
}

// Runs every pass (even with the master switch off) so nothing is left
// open into the weekend. Failed closes/deletes are retried next pass.
void FC_Process()
{
   if(!InpFC_Enable) return;
   int closed = 0, deleted = 0, failed = 0;
   string where = "";

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i); if(t == 0) continue;
      long mg = PositionGetInteger(POSITION_MAGIC);
      if(!IsOurMagic(mg) || !FC_AppliesToMagic(mg)) continue;
      string sym = PositionGetString(POSITION_SYMBOL);
      if(!FC_InWindow(sym)) continue;
      CTrade tr; tr.SetExpertMagicNumber((ulong)mg); tr.SetDeviationInPoints(InpSlippagePts);
      if(tr.PositionClose(t)) { closed++; if(StringFind(where, sym) < 0) where += (where == "" ? "" : ", ") + sym; }
      else { failed++; PrintFormat("[FridayClose] Close FAILED #%I64u on %s: retcode=%u (%s) - will retry",
                                   t, sym, tr.ResultRetcode(), tr.ResultRetcodeDescription()); }
   }

   if(InpFC_DeletePending)
   {
      for(int i = OrdersTotal() - 1; i >= 0; i--)
      {
         ulong t = OrderGetTicket(i); if(t == 0) continue;
         long mg = OrderGetInteger(ORDER_MAGIC);
         if(!IsOurMagic(mg) || !FC_AppliesToMagic(mg)) continue;
         string sym = OrderGetString(ORDER_SYMBOL);
         if(!FC_InWindow(sym)) continue;
         CTrade tr;
         if(tr.OrderDelete(t)) deleted++;
         else { failed++; PrintFormat("[FridayClose] Delete FAILED #%I64u on %s: retcode=%u (%s) - will retry",
                                      t, sym, tr.ResultRetcode(), tr.ResultRetcodeDescription()); }
      }
   }

   if(closed > 0 || deleted > 0)
      PrintFormat("[FridayClose] %d minutes before the weekend close: closed %d position(s)%s, deleted %d pending order(s).",
                  InpFC_MinutesBefore, closed, where == "" ? "" : " on " + where, deleted);
}

bool CanEnter(string sym, string tag)
{
   if(!InpEnableEA)  return false;
   if(g_dailyLocked) { DLog(DEBUG_NORMAL, tag, "Entry BLOCKED: daily lock (" + g_dailyLockReason + ")."); return false; }
   if(g_pfLocked)    { DLog(DEBUG_NORMAL, tag, "Entry BLOCKED: prop lock (" + g_pfLockReason + ")."); return false; }
   if(FC_BlocksEntry(sym, tag)) { DLog(DEBUG_VERBOSE, tag, "Entry BLOCKED: Friday hard close window."); return false; }
   if(!SpreadOK(sym, tag)) return false;
   if(InpMaxOpenPos > 0 && TotalOpenPositions() >= InpMaxOpenPos)
   { DLog(DEBUG_NORMAL, tag, "Entry BLOCKED: max open positions reached."); return false; }
   return true;
}

//====================================================================
//  DAILY / PROP-FIRM STATE
//====================================================================
void FlattenEverything()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i); if(t == 0) continue;
      if(!IsOurMagic(PositionGetInteger(POSITION_MAGIC))) continue;
      CTrade tr; tr.SetDeviationInPoints(InpSlippagePts); tr.PositionClose(t);
   }
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong t = OrderGetTicket(i); if(t == 0) continue;
      if(!IsOurMagic(OrderGetInteger(ORDER_MAGIC))) continue;
      CTrade tr; tr.OrderDelete(t);
   }
}

void InitPersistentState()
{
   string pfx = GVPrefix();

   if(GlobalVariableCheck(pfx + "PFStartBal"))
      g_pfStartBalance = GlobalVariableGet(pfx + "PFStartBal");
   else
   {
      g_pfStartBalance = InpPF_ManualStartBal ? InpPF_StartBalance : AccountInfoDouble(ACCOUNT_BALANCE);
      GlobalVariableSet(pfx + "PFStartBal", g_pfStartBalance);
      DLog(DEBUG_NORMAL, "PropFirm", StringFormat("Balance reference captured: %.2f (once only -- delete the Global "
                                                  "Variable '%sPFStartBal' to recapture).", g_pfStartBalance, pfx));
   }
   if(g_pfStartBalance <= 0.0)
      PrintFormat("[PropFirm] WARNING: balance reference is %.2f, which is invalid. Guard disabled.", g_pfStartBalance);

   g_pfLocked = GlobalVariableCheck(pfx + "PFLocked") && (GlobalVariableGet(pfx + "PFLocked") > 0.5);
   if(g_pfLocked) g_pfLockReason = "restored from a previous session";

   if(GlobalVariableCheck(pfx + "DayStamp"))
   {
      g_dayStamp        = (int)GlobalVariableGet(pfx + "DayStamp");
      g_dayStartEquity  = GlobalVariableGet(pfx + "DayStartEq");
      g_dayStartBalance = GlobalVariableGet(pfx + "DayStartBal");
      g_dailyLocked     = GlobalVariableCheck(pfx + "DayLocked") && (GlobalVariableGet(pfx + "DayLocked") > 0.5);
      if(g_dailyLocked) g_dailyLockReason = "restored from a previous session";
   }
}

void SaveDailyState()
{
   string pfx = GVPrefix();
   GlobalVariableSet(pfx + "DayStamp",    (double)g_dayStamp);
   GlobalVariableSet(pfx + "DayStartEq",  g_dayStartEquity);
   GlobalVariableSet(pfx + "DayStartBal", g_dayStartBalance);
   GlobalVariableSet(pfx + "DayLocked",   g_dailyLocked ? 1.0 : 0.0);
}

void UpdateDayState()
{
   MqlDateTime dt; TimeToStruct(TimeCurrent(), dt);
   int stamp = dt.year * 10000 + dt.mon * 100 + dt.day;
   if(stamp == g_dayStamp) return;
   g_dayStamp        = stamp;
   g_dayStartEquity  = AccountInfoDouble(ACCOUNT_EQUITY);
   g_dayStartBalance = AccountInfoDouble(ACCOUNT_BALANCE);
   g_dailyLocked     = false;
   g_dailyLockReason = "";
   SaveDailyState();
   DLog(DEBUG_NORMAL, "Daily", StringFormat("New broker day. Start equity=%.2f balance=%.2f", g_dayStartEquity, g_dayStartBalance));
}

void CheckDailyLimits()
{
   if(g_dailyLocked || g_dayStartEquity <= 0.0) return;
   if(!InpUseDailyLossLimit && !InpUseDailyProfitTarget) return;
   double eq = AccountInfoDouble(ACCOUNT_EQUITY);

   if(InpUseDailyLossLimit)
   {
      double lossPct = (g_dayStartEquity - eq) / g_dayStartEquity * 100.0;
      if(lossPct >= InpDailyLossLimitPct)
      {
         g_dailyLocked = true;
         g_dailyLockReason = StringFormat("daily loss %.1f%%", InpDailyLossLimitPct);
         SaveDailyState();
         PrintFormat("[Daily] LOSS LIMIT: %.2f%% >= %.2f%% (equity %.2f, day start %.2f). No new trades today.",
                     lossPct, InpDailyLossLimitPct, eq, g_dayStartEquity);
         return;
      }
   }
   if(InpUseDailyProfitTarget)
   {
      double gainPct = (eq - g_dayStartEquity) / g_dayStartEquity * 100.0;
      if(gainPct >= InpDailyProfitTargetPct)
      {
         g_dailyLocked = true;
         g_dailyLockReason = StringFormat("daily target %.1f%%", InpDailyProfitTargetPct);
         SaveDailyState();
         PrintFormat("[Daily] PROFIT TARGET: %.2f%% >= %.2f%%. No new trades today.", gainPct, InpDailyProfitTargetPct);
      }
   }
}

void CheckPropFirm()
{
   if(!InpUsePropFirm || g_pfLocked || g_pfStartBalance <= 0.0) return;
   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   string pfx = GVPrefix();

   if(InpPF_MaxDrawdownPct > 0.0)
   {
      double dd = (g_pfStartBalance - eq) / g_pfStartBalance * 100.0;
      if(dd >= InpPF_MaxDrawdownPct)
      {
         g_pfLocked = true;
         g_pfLockReason = StringFormat("max drawdown %.1f%% breached", InpPF_MaxDrawdownPct);
         GlobalVariableSet(pfx + "PFLocked", 1.0);
         PrintFormat("[PropFirm] MAX DRAWDOWN BREACHED: %.2f%% >= %.2f%% (equity %.2f, reference %.2f).",
                     dd, InpPF_MaxDrawdownPct, eq, g_pfStartBalance);
         if(InpPF_FlattenOnBreach) { FlattenEverything(); Print("[PropFirm] Everything flattened."); }
         return;
      }
   }
   if(InpUseCashTarget && InpCashTarget > 0.0)
   {
      double gain = eq - g_pfStartBalance;
      if(gain >= InpCashTarget)
      {
         g_pfLocked = true;
         g_pfLockReason = StringFormat("cash target $%.0f reached", InpCashTarget);
         GlobalVariableSet(pfx + "PFLocked", 1.0);
         PrintFormat("[PropFirm] CASH TARGET: gain %.2f >= %.2f. New trades blocked.", gain, InpCashTarget);
      }
   }
}

//====================================================================
//  [P1] INCREMENTAL VWAP  (index only)
//====================================================================
class CVwapAccum
{
   string   m_sym;
   long     m_day;
   datetime m_lastBar;
   double   m_pv, m_v;
public:
   void Init(string sym) { m_sym = sym; Reset(); }
   void Reset() { m_day = -1; m_lastBar = 0; m_pv = 0.0; m_v = 0.0; }

   double Value(datetime anchorServer, datetime uptoInclusive, long dayId)
   {
      if(dayId != m_day) { m_day = dayId; m_lastBar = 0; m_pv = 0.0; m_v = 0.0; }
      datetime from = (m_lastBar == 0) ? anchorServer : m_lastBar + 60;
      if(uptoInclusive >= from)
      {
         MqlRates r[];
         int n = CopyRates(m_sym, PERIOD_M1, from, uptoInclusive, r);
         if(n > 0)
         {
            for(int i = 0; i < n; i++)
            {
               double tp  = (r[i].high + r[i].low + r[i].close) / 3.0;
               double vol = (double)r[i].tick_volume;
               if(r[i].real_volume > 0) vol = (double)r[i].real_volume;
               if(vol <= 0.0) vol = 1.0;
               m_pv += tp * vol;
               m_v  += vol;
            }
            m_lastBar = r[n - 1].time;
         }
      }
      return (m_v > 0.0) ? m_pv / m_v : 0.0;
   }
};

//====================================================================
//  [P2] CT-SESSION ATR  (index only)
//
//  The spec measures each session's true range from 00:00 to 16:00
//  CENTRAL, Wilder-smooths over 14 sessions, then takes a simple
//  15-period average. iATR(PERIOD_D1) cannot express this: on a NY-close
//  broker the daily bar runs 16:00 -> 16:00 CT, folding in the evening
//  and Asian hours the spec excludes, which inflates the ATR.
//
//  The session high/low is identical whether rebuilt from H1, M15 or M5
//  bars as long as the boundaries are whole multiples of that timeframe.
//  With 00:00/16:00 that is H1 -- 12x less data than M5.
//====================================================================
#define ATR_WARMUP 40

ENUM_TIMEFRAMES PickSessionTF(int startMin, int endMin)
{
   if(InpSessTF == SESSTF_H1)  return PERIOD_H1;
   if(InpSessTF == SESSTF_M15) return PERIOD_M15;
   if(InpSessTF == SESSTF_M5)  return PERIOD_M5;
   if(startMin % 60 == 0 && endMin % 60 == 0) return PERIOD_H1;
   if(startMin % 15 == 0 && endMin % 15 == 0) return PERIOD_M15;
   return PERIOD_M5;
}

class CSessionATR
{
   string m_sym;
   int    m_period, m_smaLen, m_startMin, m_endMin;
   long   m_cachedDay;
   double m_cachedVal;
   bool   m_warned;
public:
   void Init(string sym, int period, int smaLen, int startMin, int endMin)
   {
      m_sym = sym; m_period = period; m_smaLen = smaLen;
      m_startMin = startMin; m_endMin = endMin;
      m_cachedDay = -1; m_cachedVal = 0.0; m_warned = false;
   }

   double Value(datetime refServerTime, string tag)
   {
      long today = CT_DayId(refServerTime);
      if(today == m_cachedDay && m_cachedVal > 0.0) return m_cachedVal;

      int need = m_period + m_smaLen + 1;
      int want = need + ATR_WARMUP;
      int calDays = (int)MathCeil(want * 1.5) + 10;

      datetime to   = CT_DayStart(refServerTime);
      datetime from = to - (datetime)((long)calDays * 86400);

      MqlRates r[];
      int n = CopyRates(m_sym, g_sessTF, from, to - 1, r);
      if(n <= 0)
      {
         if(!m_warned)
         {
            PrintFormat("[%s] SESSION ATR: CopyRates(%s) returned %d (error %d). About %d calendar days of history "
                        "are needed on %s.", tag, EnumToString(g_sessTF), n, GetLastError(), calDays, m_sym);
            m_warned = true;
         }
         return 0.0;
      }

      double hi[], lo[], cl[];
      ArrayResize(hi, calDays + 2); ArrayResize(lo, calDays + 2); ArrayResize(cl, calDays + 2);
      int  cnt = 0;
      long curDay = LONG_MIN;

      for(int i = 0; i < n; i++)
      {
         long ctSec    = (long)TZ_ServerToCT(r[i].time);
         int  minOfDay = (int)((ctSec % 86400) / 60);
         if(minOfDay < m_startMin || minOfDay >= m_endMin) continue;

         long dayId = ctSec / 86400;
         if(dayId != curDay)
         {
            if(cnt >= ArraySize(hi)) break;
            curDay = dayId;
            hi[cnt] = r[i].high; lo[cnt] = r[i].low;
            cnt++;
         }
         else
         {
            if(r[i].high > hi[cnt-1]) hi[cnt-1] = r[i].high;
            if(r[i].low  < lo[cnt-1]) lo[cnt-1] = r[i].low;
         }
         cl[cnt-1] = r[i].close;
      }

      if(cnt < need)
      {
         if(!m_warned)
         {
            PrintFormat("[%s] SESSION ATR: only %d complete CT sessions reconstructed, need %d. Load more %s history "
                        "on %s.", tag, cnt, need, EnumToString(g_sessTF), m_sym);
            m_warned = true;
         }
         return 0.0;
      }

      double prevAtr = 0.0, sumSeed = 0.0;
      double atrTail[]; ArrayResize(atrTail, m_smaLen); ArrayInitialize(atrTail, 0.0);
      int tailFilled = 0, tailPos = 0;

      for(int i = 1; i < cnt; i++)
      {
         double pc = cl[i-1];
         double tr = MathMax(hi[i] - lo[i], MathMax(MathAbs(hi[i] - pc), MathAbs(pc - lo[i])));

         if(i <= m_period) { sumSeed += tr; if(i == m_period) prevAtr = sumSeed / (double)m_period; }
         else prevAtr = (prevAtr * (m_period - 1) + tr) / (double)m_period;

         if(i >= m_period)
         {
            atrTail[tailPos] = prevAtr;
            tailPos = (tailPos + 1) % m_smaLen;
            if(tailFilled < m_smaLen) tailFilled++;
         }
      }

      if(tailFilled <= 0) return 0.0;
      double sum = 0.0;
      for(int i = 0; i < tailFilled; i++) sum += atrTail[i];
      double val = sum / (double)tailFilled;
      if(val <= 0.0) return 0.0;

      m_cachedDay = today;
      m_cachedVal = val;
      DLog(DEBUG_NORMAL, tag, StringFormat("Session ATR %.2f  (%d sessions from %s bars, %02d:%02d-%02d:%02d CT)",
                                           val, cnt, EnumToString(g_sessTF),
                                           m_startMin/60, m_startMin%60, m_endMin/60, m_endMin%60));
      return val;
   }
};

//====================================================================
//  DATA HELPERS
//====================================================================
bool GetRange(string sym, ENUM_TIMEFRAMES tf, datetime from, datetime to, double &hi, double &lo, string tag)
{
   MqlRates r[];
   int n = CopyRates(sym, tf, from, to, r);
   if(n <= 0)
   {
      DLog(DEBUG_NORMAL, tag, StringFormat("HISTORY GAP: no %s bars between %s and %s (CopyRates=%d, error %d).",
                                           EnumToString(tf), TimeToString(from, TIME_DATE|TIME_MINUTES),
                                           TimeToString(to, TIME_DATE|TIME_MINUTES), n, GetLastError()));
      return false;
   }
   hi = r[0].high; lo = r[0].low;
   for(int i = 1; i < n; i++)
   {
      if(r[i].high > hi) hi = r[i].high;
      if(r[i].low  < lo) lo = r[i].low;
   }
   return true;
}

bool GetFirstBar(string sym, ENUM_TIMEFRAMES tf, datetime from, datetime to, MqlRates &out, string tag)
{
   MqlRates r[];
   int n = CopyRates(sym, tf, from, to, r);
   if(n <= 0)
   {
      DLog(DEBUG_NORMAL, tag, StringFormat("HISTORY GAP: no %s bar between %s and %s (CopyRates=%d, error %d).",
                                           EnumToString(tf), TimeToString(from, TIME_DATE|TIME_MINUTES),
                                           TimeToString(to, TIME_DATE|TIME_MINUTES), n, GetLastError()));
      return false;
   }
   int k = 0;
   for(int i = 1; i < n; i++) if(r[i].time < r[k].time) k = i;
   out = r[k];
   return true;
}

bool ADXOk(int h, double minAdx, bool needNotInc)
{
   if(h == INVALID_HANDLE) return false;
   double b[]; ArraySetAsSeries(b, true);
   if(CopyBuffer(h, 0, 1, 2, b) < 2) return false;
   if(b[0] <= minAdx) return false;
   if(needNotInc && b[0] > b[1]) return false;
   return true;
}

//====================================================================
//  STRATEGY BASE
//====================================================================
class CStratBase
{
protected:
   string          m_sym;
   long            m_magic;
   ENUM_TIMEFRAMES m_tf;
   string          m_comment, m_name;
   bool            m_enabled;
   CTrade          m_trade;
   EStratStatus    m_status;
   string          m_statusMsg;
   datetime        m_lastBar;
   int             m_hADX, m_hATR;
   int             m_entriesToday;    // [P5] replaces the deal-history scan
   long            m_counterDay;

   void BaseInit(string sym, long magic, ENUM_TIMEFRAMES tf, string comment, string name, bool enabled)
   {
      m_sym = sym; m_magic = magic; m_tf = tf; m_comment = comment; m_name = name; m_enabled = enabled;
      m_trade.SetExpertMagicNumber((ulong)magic);
      m_trade.SetDeviationInPoints(InpSlippagePts);
      if(sym != "") m_trade.SetTypeFillingBySymbol(sym);
      m_status = enabled ? STAT_WAITING : STAT_DISABLED;
      m_statusMsg = "";
      m_lastBar = 0; m_hADX = INVALID_HANDLE; m_hATR = INVALID_HANDLE;
      m_entriesToday = 0; m_counterDay = -1;
   }

   bool NewBar()
   {
      datetime t = iTime(m_sym, m_tf, 0);
      if(t == 0 || t == m_lastBar) return false;
      m_lastBar = t;
      return true;
   }

   int CountPositions()
   {
      if(PositionsTotal() == 0) return 0;
      int n = 0;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong tk = PositionGetTicket(i); if(tk == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) == m_sym && PositionGetInteger(POSITION_MAGIC) == m_magic) n++;
      }
      return n;
   }

   int CountPending()
   {
      if(OrdersTotal() == 0) return 0;
      int n = 0;
      for(int i = OrdersTotal() - 1; i >= 0; i--)
      {
         ulong tk = OrderGetTicket(i); if(tk == 0) continue;
         if(OrderGetString(ORDER_SYMBOL) == m_sym && OrderGetInteger(ORDER_MAGIC) == m_magic) n++;
      }
      return n;
   }

   bool HasActive() { return (CountPositions() > 0 || CountPending() > 0); }

   void DeleteMyPendings()
   {
      if(OrdersTotal() == 0) return;
      for(int i = OrdersTotal() - 1; i >= 0; i--)
      {
         ulong tk = OrderGetTicket(i); if(tk == 0) continue;
         if(OrderGetString(ORDER_SYMBOL) == m_sym && OrderGetInteger(ORDER_MAGIC) == m_magic) m_trade.OrderDelete(tk);
      }
   }

   void RollDay(long dayId)
   {
      if(dayId == m_counterDay) return;
      m_counterDay = dayId;
      m_entriesToday = 0;
   }

   void TimeExit(int exitMin)
   {
      if(PositionsTotal() == 0) return;
      datetime now = TimeCurrent();
      int  ctMin = CT_Minutes(now);
      long dayId = CT_DayId(now);
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong tk = PositionGetTicket(i); if(tk == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) != m_sym || PositionGetInteger(POSITION_MAGIC) != m_magic) continue;
         datetime opened = (datetime)PositionGetInteger(POSITION_TIME);
         if(ctMin >= exitMin || CT_DayId(opened) != dayId)
         {
            if(m_trade.PositionClose(tk)) DLog(DEBUG_NORMAL, m_name, StringFormat("Time exit: closed #%I64u", tk));
            else PrintFormat("[%s] Time exit FAILED #%I64u retcode=%u", m_name, tk, m_trade.ResultRetcode());
         }
      }
   }

   bool AdjustStops(bool buy, double &sl, double &tp, double ask, double bid, double minDist, string tag)
   {
      double oSL = sl, oTP = tp;
      if(buy)
      {
         if(sl > bid - minDist) { if(!InpClampStops) return false; sl = bid - minDist; }
         if(tp > 0.0 && tp < ask + minDist) { if(!InpClampStops) return false; tp = ask + minDist; }
      }
      else
      {
         if(sl < ask + minDist) { if(!InpClampStops) return false; sl = ask + minDist; }
         if(tp > 0.0 && tp > bid - minDist) { if(!InpClampStops) return false; tp = bid - minDist; }
      }
      if(MathAbs(sl - oSL) > 1e-10 || MathAbs(tp - oTP) > 1e-10)
         DLog(DEBUG_VERBOSE, tag, StringFormat("Stops clamped: SL %.2f->%.2f  TP %.2f->%.2f", oSL, sl, oTP, tp));
      return true;
   }

   bool OpenMarket(bool buy, double sl, double tp, string tag)
   {
      double ask = SymAsk(m_sym), bid = SymBid(m_sym);
      if(ask <= 0.0 || bid <= 0.0) return false;
      double price = buy ? ask : bid;

      if(!AdjustStops(buy, sl, tp, ask, bid, SymMinStopDist(m_sym), tag)) return false;
      int dg = SymDigits(m_sym);
      sl = NormalizeDouble(sl, dg);
      tp = (tp > 0.0) ? NormalizeDouble(tp, dg) : 0.0;

      double lots = CalcLots(m_sym, price, sl, tag);
      if(lots <= 0.0) return false;
      if(!CanEnter(m_sym, tag)) { m_status = STAT_BLOCKED; m_statusMsg = "gate"; return false; }
      if(!MarginOK(m_sym, buy, lots, price, tag)) return false;

      string cm = RComment(lots, price, sl);
      bool ok = buy ? m_trade.Buy (lots, m_sym, 0.0, sl, tp, cm)
                    : m_trade.Sell(lots, m_sym, 0.0, sl, tp, cm);
      if(ok)
      {
         m_entriesToday++;
         PrintFormat("[%s] %s %s: %.2f lots  SL %.2f  TP %.2f", tag, m_sym, buy ? "BUY" : "SELL", lots, sl, tp);
      }
      else LogFail(tag);
      return ok;
   }

   // v4.20: order comment carries the money at risk ("VB_v4 r=52.10") for trade-by-trade analysis
   string RComment(double lots, double entry, double sl)
   {
      double r = LossAtStop(m_sym, sl < entry, lots, entry, sl);
      return (r > 0.0) ? StringFormat("%s r=%.2f", m_comment, r) : m_comment;
   }

   void LogFail(string tag)
   {
      PrintFormat("[%s] TRADE FAILED on %s: retcode=%u (%s) comment='%s' price=%.5f",
                  tag, m_sym, m_trade.ResultRetcode(), m_trade.ResultRetcodeDescription(),
                  m_trade.ResultComment(), m_trade.ResultPrice());
   }

public:
   void SetStatus(EStratStatus s, string msg = "") { m_status = s; m_statusMsg = msg; }
   EStratStatus Status() const { return m_status; }
   string Name()         { return m_name; }
   string Sym()          { return m_sym; }
   bool   IsEnabled()    { return m_enabled; }
   int    EntriesToday() { return m_entriesToday; }

   string StatusText() const
   {
      switch(m_status)
      {
         case STAT_DISABLED:   return "DISABLED";
         case STAT_WAITING:    return "WAITING";
         case STAT_MONITORING: return "MONITORING";
         case STAT_SIGNAL:     return "SIGNAL " + m_statusMsg;
         case STAT_BLOCKED:    return "BLOCKED: " + m_statusMsg;
         case STAT_ACTIVE:     return "TRADE ACTIVE";
         case STAT_COOLDOWN:   return "COOLDOWN";
         case STAT_ERROR:      return "ERROR: " + m_statusMsg;
      }
      return "?";
   }

   virtual double OpenPL()
   {
      if(PositionsTotal() == 0) return 0.0;
      double p = 0.0;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong tk = PositionGetTicket(i); if(tk == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) == m_sym && PositionGetInteger(POSITION_MAGIC) == m_magic)
            p += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      }
      return p;
   }

   void Deinit()
   {
      if(m_hADX != INVALID_HANDLE) IndicatorRelease(m_hADX);
      if(m_hATR != INVALID_HANDLE) IndicatorRelease(m_hATR);
   }
};

//====================================================================
//  1. VAULT BREAK  (chart symbol, M30, long only)
//====================================================================
class CVaultBreak : public CStratBase
{
   int         m_startMin, m_endMin;
   long        m_day;
   double      m_noiseUp;
   CSessionATR m_atr;
   CVwapAccum  m_vwap;

   bool EnsureLevels(datetime t0)
   {
      long id = CT_DayId(t0);
      if(id == m_day) return true;
      datetime anchor = CT_DayStart(t0) + (datetime)(g_anchorMin * 60);
      MqlRates b;
      if(!GetFirstBar(m_sym, PERIOD_M1, anchor, anchor + 3600, b, "VaultBrk")) return false;
      double atr = m_atr.Value(t0, "VaultBrk");
      if(atr <= 0.0) return false;
      m_noiseUp = b.open + InpVB_NoiseMult * atr;
      m_day = id;
      DLog(DEBUG_NORMAL, "VaultBrk", StringFormat("Session open %.2f | ATR avg %.2f | NoiseUp %.2f", b.open, atr, m_noiseUp));
      return true;
   }

public:
   bool Init()
   {
      BaseInit(g_sym, InpVB_Magic, InpVB_Timeframe, "VB_v4", "VaultBrk", InpVB_Enable);
      m_day = -1; m_noiseUp = 0.0;
      if(!ParseHHMM(InpVB_Start, m_startMin) || !ParseHHMM(InpVB_End, m_endMin))
      { Print("[VaultBrk] Invalid time input - use HH:MM."); return false; }
      if(!m_enabled) return true;
      m_lastBar = iTime(m_sym, m_tf, 0);
      m_atr.Init(m_sym, InpATRPeriod, InpATRSMA, g_sessStartMin, g_sessEndMin);
      m_vwap.Init(m_sym);
      return true;
   }

   void ManageExits() { if(m_enabled) TimeExit(m_endMin); }

   void Process()
   {
      if(!m_enabled) { if(g_dashOn) SetStatus(STAT_DISABLED); return; }

      if(g_dashOn)
      {
         int m = CT_Minutes(TimeCurrent());
         if(CountPositions() > 0) SetStatus(STAT_ACTIVE);
         else if(m < m_startMin || m >= m_endMin) SetStatus(STAT_WAITING);
         else SetStatus(STAT_MONITORING);
      }

      if(!NewBar()) return;
      OnNewBar();
   }

   void OnNewBar()
   {
      datetime t0 = iTime(m_sym, m_tf, 0);
      long dayId  = CT_DayId(t0);
      RollDay(dayId);

      int m = CT_Minutes(t0);
      if(m < m_startMin || m >= m_endMin) return;
      if(m_entriesToday >= InpVB_MaxTrades) return;
      if(CountPositions() > 0) return;
      if(!EnsureLevels(t0)) return;

      double c1 = iClose(m_sym, m_tf, 1);
      if(c1 <= m_noiseUp) return;

      if(InpVB_UseVWAP)
      {
         datetime anchor = CT_DayStart(t0) + (datetime)(g_anchorMin * 60);
         double v = m_vwap.Value(anchor, t0 - 60, dayId);
         if(v <= 0.0 || c1 <= v) { DLog(DEBUG_VERBOSE, "VaultBrk", "No signal: close not above VWAP."); return; }
      }

      double ask = SymAsk(m_sym);
      OpenMarket(true, ask - InpVB_SL, ask + InpVB_TP, "VaultBrk");
   }
};

//====================================================================
//  2. OVERNIGHT BIAS ORB  (chart symbol, M15, long + short)
//====================================================================
class CNightOrb : public CStratBase
{
   int         m_onStartMin, m_onEndMin, m_orEndMin, m_exitMin;
   long        m_day;
   bool        m_biasDone, m_orValid;
   int         m_bias;
   double      m_orHigh, m_orLow;
   CSessionATR m_atr;

   bool ComputeBias(datetime dayStart)
   {
      datetime from  = (m_onStartMin > m_onEndMin) ? dayStart - (datetime)((1440 - m_onStartMin) * 60)
                                                   : dayStart + (datetime)(m_onStartMin * 60);
      datetime openT = dayStart + (datetime)(m_onEndMin * 60);

      double hi, lo;
      if(!GetRange(m_sym, m_tf, from, openT - 1, hi, lo, "NightORB")) return false;
      MqlRates ob;
      if(!GetFirstBar(m_sym, m_tf, openT, openT + 3600, ob, "NightORB")) return false;

      double rng = hi - lo;
      m_bias = 0;
      if(rng > 0.0)
      {
         double pos = (ob.open - lo) / rng;
         if(pos >= 1.0 - InpNO_BiasFrac)  m_bias = +1;
         else if(pos <= InpNO_BiasFrac)   m_bias = -1;
      }
      DLog(DEBUG_NORMAL, "NightORB", StringFormat("Overnight %.2f-%.2f | open %.2f | bias %s", lo, hi, ob.open,
                                                  m_bias > 0 ? "LONG" : (m_bias < 0 ? "SHORT" : "NONE (middle third)")));
      return true;
   }

public:
   bool Init()
   {
      BaseInit(g_sym, InpNO_Magic, InpNO_Timeframe, "NO_v4", "NightORB", InpNO_Enable);
      m_day = -1; m_biasDone = false; m_orValid = false; m_bias = 0; m_orHigh = 0.0; m_orLow = 0.0;
      if(!ParseHHMM(InpNO_ONStart, m_onStartMin) || !ParseHHMM(InpNO_ONEnd, m_onEndMin) ||
         !ParseHHMM(InpNO_Exit, m_exitMin))
      { Print("[NightORB] Invalid time input - use HH:MM."); return false; }
      m_orEndMin = m_onEndMin + InpNO_ORMinutes;
      if(!m_enabled) return true;
      m_lastBar = iTime(m_sym, m_tf, 0);
      m_hADX = iADX(m_sym, m_tf, InpNO_ADXPeriod);
      if(m_hADX == INVALID_HANDLE) { Print("[NightORB] Failed to create the ADX handle."); return false; }
      m_atr.Init(m_sym, InpATRPeriod, InpATRSMA, g_sessStartMin, g_sessEndMin);
      return true;
   }

   void ManageExits() { if(m_enabled) TimeExit(m_exitMin); }

   void Process()
   {
      if(!m_enabled) { if(g_dashOn) SetStatus(STAT_DISABLED); return; }

      if(g_dashOn)
      {
         int m = CT_Minutes(TimeCurrent());
         if(CountPositions() > 0) SetStatus(STAT_ACTIVE);
         else if(m_biasDone && m_bias == 0 && CT_DayId(TimeCurrent()) == m_day) SetStatus(STAT_COOLDOWN, "no bias today");
         else if(m < m_orEndMin || m >= m_exitMin) SetStatus(STAT_WAITING);
         else SetStatus(STAT_MONITORING);
      }

      if(!NewBar()) return;
      OnNewBar();
   }

   void OnNewBar()
   {
      datetime t0 = iTime(m_sym, m_tf, 0);
      long dayId  = CT_DayId(t0);
      if(dayId != m_day)
      {
         m_day = dayId;
         m_biasDone = false; m_bias = 0; m_orValid = false; m_orHigh = 0.0; m_orLow = 0.0;
         RollDay(dayId);
      }

      int m = CT_Minutes(t0);
      if(m < m_onEndMin) return;
      datetime dayStart = CT_DayStart(t0);

      if(!m_biasDone)
         if(ComputeBias(dayStart)) m_biasDone = true;

      if(!m_biasDone || m_bias == 0) return;

      if(!m_orValid && m >= m_orEndMin)
      {
         double hi, lo;
         datetime a = dayStart + (datetime)(m_onEndMin * 60);
         if(GetRange(m_sym, m_tf, a, dayStart + (datetime)(m_orEndMin * 60) - 1, hi, lo, "NightORB"))
         {
            m_orHigh = hi; m_orLow = lo; m_orValid = true;
            DLog(DEBUG_NORMAL, "NightORB", StringFormat("Opening range: high %.2f low %.2f", hi, lo));
         }
      }
      if(!m_orValid) return;
      if(m >= m_exitMin) return;
      if(m_entriesToday >= InpNO_MaxTrades) return;
      if(CountPositions() > 0) return;
      if(CT_Minutes(iTime(m_sym, m_tf, 1)) < m_orEndMin) return;

      double c1 = iClose(m_sym, m_tf, 1);
      bool goLong  = (m_bias > 0 && InpNO_AllowLong  && c1 > m_orHigh);
      bool goShort = (m_bias < 0 && InpNO_AllowShort && c1 < m_orLow);
      if(!goLong && !goShort) return;
      if(!ADXOk(m_hADX, InpNO_ADXMin, false)) return;

      double atr = m_atr.Value(t0, "NightORB");
      if(atr <= 0.0) return;
      double dist = InpNO_SLMult * atr;

      if(goLong)  { double ask = SymAsk(m_sym); OpenMarket(true,  ask - dist, ask + dist * InpNO_RR, "NightORB"); }
      else        { double bid = SymBid(m_sym); OpenMarket(false, bid + dist, bid - dist * InpNO_RR, "NightORB"); }
   }
};

//====================================================================
//  4. GOLDSPRING  (gold symbol, Turtle Soup false-breakout reversal)
//====================================================================
class CGoldSpring : public CStratBase
{
   bool m_long, m_short; double m_rr;
   bool m_brkInDir, m_reqBeyond, m_cancelRetest, m_oneTrade;
   int  m_expiryBars, m_refBars;
   bool m_mon, m_tue, m_wed, m_thu, m_fri;
   // [T1.02] candles aligned to the reference clock (NY+7) when the server clock is shifted
   bool     m_custom;
   long     m_lastKey;
   MqlRates m_cb[];                       // series order: 0 = forming, 1 = last closed, ...
   bool     m_warned;

   bool CustomPossible() { long t = PeriodSeconds(m_tf); return (t >= 7200 && t < 86400 && t % 3600 == 0); }

   bool BuildBars()
   {
      long tfs = PeriodSeconds(m_tf), sh = RefShift(TimeCurrent());
      int  per = (int)(tfs / 3600);
      int  need = per * (m_refBars + 10) + 72;
      MqlRates h1[];
      ArraySetAsSeries(h1, false);
      int n = CopyRates(m_sym, PERIOD_H1, 0, need, h1);
      if(n <= 0) return false;
      MqlRates tmp[]; ArrayResize(tmp, n);
      int cnt = 0; long cur = LONG_MIN;
      for(int i = 0; i < n; i++)
      {
         long key = ((long)h1[i].time + sh) / tfs;
         if(cnt == 0 || key != cur)
         {
            tmp[cnt] = h1[i]; tmp[cnt].time = (datetime)(key * tfs - sh); cur = key; cnt++;
         }
         else
         {
            int k = cnt - 1;
            tmp[k].high  = MathMax(tmp[k].high, h1[i].high);
            tmp[k].low   = MathMin(tmp[k].low,  h1[i].low);
            tmp[k].close = h1[i].close;
            tmp[k].tick_volume += h1[i].tick_volume;
         }
      }
      ArrayResize(m_cb, cnt);
      for(int k = 0; k < cnt; k++) m_cb[k] = tmp[cnt - 1 - k];
      return cnt > 0;
   }

   double BO(int i) { if(!m_custom) return iOpen(m_sym, m_tf, i);  return (i < ArraySize(m_cb)) ? m_cb[i].open  : 0.0; }
   double BH(int i) { if(!m_custom) return iHigh(m_sym, m_tf, i);  return (i < ArraySize(m_cb)) ? m_cb[i].high  : 0.0; }
   double BL(int i) { if(!m_custom) return iLow(m_sym, m_tf, i);   return (i < ArraySize(m_cb)) ? m_cb[i].low   : 0.0; }
   double BC(int i) { if(!m_custom) return iClose(m_sym, m_tf, i); return (i < ArraySize(m_cb)) ? m_cb[i].close : 0.0; }

   bool CandleNewBar()
   {
      long tfs = PeriodSeconds(m_tf), sh = RefShift(TimeCurrent());
      bool want = (sh % tfs != 0);
      if(want && !CustomPossible())
      {
         if(!m_warned) { PrintFormat("[GoldSpring] WARNING: server clock is %+d h from NY+7 and %s candles cannot be rebuilt; using broker candles.",
                                     (int)(sh / 3600), EnumToString(m_tf)); m_warned = true; }
         want = false;
      }
      if(want != m_custom)
      {
         m_custom = want; m_lastKey = LONG_MIN;
         PrintFormat("[GoldSpring] %s candles: %s", EnumToString(m_tf),
                     m_custom ? StringFormat("rebuilt from H1 on the NY+7 clock (server %+d h)", (int)(sh / 3600)) : "broker candles");
      }
      if(!m_custom) return NewBar();
      long key = ((long)TimeCurrent() + sh) / tfs;
      if(key == m_lastKey) return false;
      if(!BuildBars()) return false;
      m_lastKey = key;
      return true;
   }

public:
   bool Init()
   {
      BaseInit(InpGS_Symbol, InpGS_Magic, InpGS_Timeframe, "GS_v4", "GoldSpring", InpGS_Enable);
      m_custom = false; m_lastKey = LONG_MIN; m_warned = false;
      m_long = InpGS_EnableLongs; m_short = InpGS_EnableShorts; m_rr = InpGS_RR;
      m_brkInDir = InpGS_BreakoutInDir; m_reqBeyond = InpGS_RequireCloseBeyond;
      m_cancelRetest = InpGS_CancelOnRetest; m_expiryBars = InpGS_ExpiryBars;
      m_oneTrade = InpGS_OneTradeAtTime;
      m_refBars = MathMax(1, InpGS_RefBars);
      m_mon = InpGS_TradeMon; m_tue = InpGS_TradeTue; m_wed = InpGS_TradeWed;
      m_thu = InpGS_TradeThu; m_fri = InpGS_TradeFri;
      if(!m_enabled) return true;
      if(!ResolveSymbol(m_sym, "GoldSpring")) return false;
      m_lastBar = iTime(m_sym, m_tf, 0);
      if(m_expiryBars <= 0)
         Print("[GoldSpring] WARNING: InpGS_ExpiryBars is 0, so pending orders never expire. Combined with a "
               "MaxPending cap of 0 this lets stale orders accumulate indefinitely.");
      return true;
   }

   bool DayAllowed()
   {
      MqlDateTime dt; TimeToStruct(RefTime(TimeCurrent()), dt);      // [T1.02] weekday on the NY+7 clock
      switch(dt.day_of_week)
      {
         case 1: return m_mon; case 2: return m_tue; case 3: return m_wed;
         case 4: return m_thu; case 5: return m_fri;
      }
      return false;
   }

   void Process()
   {
      if(!m_enabled) { if(g_dashOn) SetStatus(STAT_DISABLED); return; }
      ManagePending();

      if(g_dashOn)
      {
         if(HasActive())        SetStatus(STAT_ACTIVE);
         else if(!DayAllowed()) SetStatus(STAT_COOLDOWN, "weekday off");
         else                   SetStatus(STAT_MONITORING);
      }

      if(!CandleNewBar()) return;
      if(m_custom ? (ArraySize(m_cb) < m_refBars + 4) : (Bars(m_sym, m_tf) < m_refBars + 4)) return;
      if(m_long)  TryLong();
      if(m_short) TryShort();
   }

   void ManagePending()
   {
      if(OrdersTotal() == 0) return;
      double bid = SymBid(m_sym), ask = SymAsk(m_sym);
      for(int i = OrdersTotal() - 1; i >= 0; i--)
      {
         ulong tk = OrderGetTicket(i); if(tk == 0) continue;
         if(OrderGetString(ORDER_SYMBOL) != m_sym || OrderGetInteger(ORDER_MAGIC) != m_magic) continue;
         ENUM_ORDER_TYPE ot = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
         bool bs = (ot == ORDER_TYPE_BUY_STOP), ss = (ot == ORDER_TYPE_SELL_STOP);
         if(!bs && !ss) continue;

         if(m_cancelRetest)
         {
            double lvl = OrderGetDouble(ORDER_SL);
            bool re = (bs && lvl > 0.0 && bid <= lvl) || (ss && lvl > 0.0 && ask >= lvl);
            if(re)
            {
               DLog(DEBUG_NORMAL, "GoldSpring", StringFormat("Cancelling pending #%I64u - retest.", tk));
               m_trade.OrderDelete(tk);
               continue;
            }
         }
         if(m_expiryBars > 0)
         {
            long secs = PeriodSeconds(m_tf);
            long el = (long)(TimeCurrent() - (datetime)OrderGetInteger(ORDER_TIME_SETUP));
            if(secs > 0 && el >= secs * m_expiryBars)
            {
               DLog(DEBUG_NORMAL, "GoldSpring", StringFormat("Cancelling pending #%I64u - expired.", tk));
               m_trade.OrderDelete(tk);
            }
         }
      }
   }

   // [G2] cap the queue of resting orders
   bool PendingRoomLeft()
   {
      if(InpGS_MaxPending <= 0) return true;
      if(CountPending() < InpGS_MaxPending) return true;
      DLog(DEBUG_VERBOSE, "GoldSpring", StringFormat("Setup skipped: %d pending order(s) already resting (cap %d).",
                                                     CountPending(), InpGS_MaxPending));
      return false;
   }

   // [G5] reference extreme over m_refBars bars ending at bar 3
   double RefLow()
   {
      double v = BL(3);
      for(int b = 4; b < 3 + m_refBars; b++) { double l = BL(b); if(l < v) v = l; }
      return v;
   }
   double RefHigh()
   {
      double v = BH(3);
      for(int b = 4; b < 3 + m_refBars; b++) { double h = BH(b); if(h > v) v = h; }
      return v;
   }

   void TryLong()
   {
      if(m_oneTrade && HasActive()) return;
      if(!DayAllowed()) return;
      if(!PendingRoomLeft()) return;

      double refLow = RefLow();
      double bL = BL(2), bO = BO(2), bC = BC(2);
      double cH = BH(1), cL = BL(1), cO = BO(1), cC = BC(1);

      if(!(bL < refLow)) return;
      if(m_brkInDir  && !(bC < bO))     return;
      if(m_reqBeyond && !(bC < refLow)) return;
      if(!(cC > cO))     return;
      if(!(cC > refLow)) return;

      double entry = cH, rangeLow = MathMin(bL, cL), risk = entry - rangeLow;
      if(risk <= 0.0) { DLog(DEBUG_ERRORS, "GoldSpring", "Long rejected: degenerate risk distance."); return; }

      int dg = SymDigits(m_sym);
      double sl = NormalizeDouble(rangeLow, dg);
      double tp = NormalizeDouble(entry + m_rr * risk, dg);
      entry = NormalizeDouble(entry, dg);

      double ask = SymAsk(m_sym);
      if(ask <= 0.0) return;
      if(entry <= ask + SymMinStopDist(m_sym))      // [G1]
      { DLog(DEBUG_NORMAL, "GoldSpring", "Long rejected: entry too close to ask."); return; }

      double lots = CalcLots(m_sym, entry, sl, "GoldSpring");
      if(lots <= 0.0) return;
      if(!CanEnter(m_sym, "GoldSpring")) { if(g_dashOn) SetStatus(STAT_BLOCKED, "gate"); return; }
      if(!MarginOK(m_sym, true, lots, entry, "GoldSpring")) return;   // [G3]

      if(m_trade.BuyStop(lots, entry, m_sym, sl, tp, ORDER_TIME_GTC, 0, RComment(lots, entry, sl)))
      {
         m_entriesToday++;
         PrintFormat("[GoldSpring] Buy stop on %s: %.2f lots @ %.2f SL %.2f TP %.2f", m_sym, lots, entry, sl, tp);
      }
      else LogFail("GoldSpring");
   }

   void TryShort()
   {
      if(m_oneTrade && HasActive()) return;
      if(!DayAllowed()) return;
      if(!PendingRoomLeft()) return;

      double refHigh = RefHigh();
      double bH = BH(2), bO = BO(2), bC = BC(2);
      double cH = BH(1), cL = BL(1), cO = BO(1), cC = BC(1);

      if(!(bH > refHigh)) return;
      if(m_brkInDir  && !(bC > bO))      return;
      if(m_reqBeyond && !(bC > refHigh)) return;
      if(!(cC < cO))      return;
      if(!(cC < refHigh)) return;

      double entry = cL, rangeHigh = MathMax(bH, cH), risk = rangeHigh - entry;
      if(risk <= 0.0) { DLog(DEBUG_ERRORS, "GoldSpring", "Short rejected: degenerate risk distance."); return; }

      int dg = SymDigits(m_sym);
      double sl = NormalizeDouble(rangeHigh, dg);
      double tp = NormalizeDouble(entry - m_rr * risk, dg);
      entry = NormalizeDouble(entry, dg);

      double bid = SymBid(m_sym);
      if(bid <= 0.0) return;
      if(entry >= bid - SymMinStopDist(m_sym))      // [G1]
      { DLog(DEBUG_NORMAL, "GoldSpring", "Short rejected: entry too close to bid."); return; }

      double lots = CalcLots(m_sym, entry, sl, "GoldSpring");
      if(lots <= 0.0) return;
      if(!CanEnter(m_sym, "GoldSpring")) { if(g_dashOn) SetStatus(STAT_BLOCKED, "gate"); return; }
      if(!MarginOK(m_sym, false, lots, entry, "GoldSpring")) return;   // [G3]

      if(m_trade.SellStop(lots, entry, m_sym, sl, tp, ORDER_TIME_GTC, 0, RComment(lots, entry, sl)))
      {
         m_entriesToday++;
         PrintFormat("[GoldSpring] Sell stop on %s: %.2f lots @ %.2f SL %.2f TP %.2f", m_sym, lots, entry, sl, tp);
      }
      else LogFail("GoldSpring");
   }
};

//====================================================================
//  5. IBS  (US indices, once a day before the US cash close)  [N1]
//====================================================================
class CIBS : public CStratBase
{
   int  m_hMA;
   int  m_sMin, m_dMin;
   long m_mgmtDay, m_entryDay;

   // high/low of the M5 bars from the session start to the decision time
   int SessHL(datetime dayStart, double &hh, double &ll)
   {
      MqlRates r[];
      datetime from = (datetime)((long)dayStart + (long)m_sMin * 60);
      datetime to   = (datetime)((long)dayStart + (long)m_dMin * 60 - 1);
      int n = CopyRates(m_sym, PERIOD_M5, from, to, r);
      if(n <= 0) return 0;
      hh = r[0].high; ll = r[0].low;
      for(int i = 1; i < n; i++) { if(r[i].high > hh) hh = r[i].high; if(r[i].low < ll) ll = r[i].low; }
      return n;
   }
   int MinBars() { return MathMax(3, (m_dMin - m_sMin) / 10); }

   bool PrevHL(datetime dayStart, double &hh, double &ll)
   {
      for(int k = 1; k <= 10; k++)
      {
         datetime d = CT_DayStart((datetime)((long)dayStart - (long)k * 86400 + 12 * 3600));
         MqlDateTime c; TimeToStruct(TZ_ServerToCT((datetime)((long)d + 12 * 3600)), c);
         if(c.day_of_week == 0 || c.day_of_week == 6) continue;
         if(SessHL(d, hh, ll) >= MinBars()) return true;
      }
      return false;
   }
   bool Buf1(int h, double &v)
   {
      double a[];
      if(h == INVALID_HANDLE || CopyBuffer(h, 0, 1, 1, a) != 1) return false;
      v = a[0];
      return (v != EMPTY_VALUE && MathIsValidNumber(v));
   }

public:
   bool Init(string sym, string name)
   {
      BaseInit(sym, InpIB_Magic, PERIOD_D1, "IB_v4", name, InpIB_Enable && sym != "");
      m_hMA = INVALID_HANDLE; m_mgmtDay = -1; m_entryDay = -1;
      if(!ParseHHMM(InpIB_SessStart, m_sMin) || !ParseHHMM(InpIB_Decide, m_dMin) || m_sMin >= m_dMin)
      { Print("[IBS] Invalid session/decision time (HH:MM, start before decision)."); return false; }
      if(!m_enabled) return true;
      if(InpIB_EntryIBS <= 0.0 || InpIB_EntryIBS >= 0.5 || InpIB_ExitIBS <= 0.5 || InpIB_ExitIBS >= 1.0 ||
         InpIB_MaxHold < 1 || InpIB_StopATR <= 0.0)
      { Print("[IBS] Signal input out of range (entry 0-0.5, exit 0.5-1)."); return false; }
      if(!ResolveSymbol(m_sym, name)) return false;
      m_hATR = iATR(m_sym, PERIOD_D1, InpIB_ATRPeriod);
      if(m_hATR == INVALID_HANDLE) { Print("[IBS] ATR handle failed."); return false; }
      if(InpIB_UseMA)
      {
         m_hMA = iMA(m_sym, PERIOD_D1, InpIB_MAPeriod, 0, MODE_SMA, PRICE_CLOSE);
         if(m_hMA == INVALID_HANDLE) { Print("[IBS] SMA handle failed."); return false; }
      }
      return true;
   }

   void Release() { Deinit(); if(m_hMA != INVALID_HANDLE) IndicatorRelease(m_hMA); m_hMA = INVALID_HANDLE; }

   void Process()
   {
      if(!m_enabled) { if(g_dashOn) SetStatus(STAT_DISABLED); return; }
      datetime now = TimeCurrent();
      MqlDateTime c; TimeToStruct(TZ_ServerToCT(now), c);
      if(c.day_of_week == 0 || c.day_of_week == 6) return;
      int  tm  = CT_Minutes(now);
      long day = CT_DayId(now);
      RollDay(day);
      if(g_dashOn)
      {
         if(CountPositions() > 0) SetStatus(STAT_ACTIVE);
         else SetStatus(tm < m_dMin ? STAT_WAITING : STAT_MONITORING);
      }
      if(tm < m_dMin) return;
      if(m_mgmtDay == day && m_entryDay == day) return;
      if(tm > m_dMin + InpIB_Window) { m_mgmtDay = day; m_entryDay = day; return; }

      datetime ds = CT_DayStart(now);
      double hh = 0.0, ll = 0.0;
      if(SessHL(ds, hh, ll) < MinBars()) { m_mgmtDay = day; m_entryDay = day; return; }   // holiday / no session
      double bid = SymBid(m_sym), ask = SymAsk(m_sym);
      if(bid <= 0.0 || ask <= 0.0) return;
      double cl = bid;
      if(cl > hh) hh = cl;
      if(cl < ll) ll = cl;
      if(hh - ll <= 0.0) { m_mgmtDay = day; m_entryDay = day; return; }
      double ibs = (cl - ll) / (hh - ll);
      double ph = 0.0, pl = 0.0;
      bool havePrev = PrevHL(ds, ph, pl);

      // ---- exits (once a day) ----
      if(m_mgmtDay != day)
      {
         m_mgmtDay = day;
         for(int i = PositionsTotal() - 1; i >= 0; i--)
         {
            ulong tk = PositionGetTicket(i); if(tk == 0) continue;
            if(PositionGetString(POSITION_SYMBOL) != m_sym || PositionGetInteger(POSITION_MAGIC) != m_magic) continue;
            bool isBuy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
            int  held  = iBarShift(m_sym, PERIOD_D1, (datetime)PositionGetInteger(POSITION_TIME), false);
            string why = "";
            if(isBuy)
            {
               if(ibs >= InpIB_ExitIBS) why = StringFormat("IBS %.2f", ibs);
               else if(InpIB_ExitPrev && havePrev && cl > ph) why = "above previous session high";
            }
            else
            {
               if(ibs <= 1.0 - InpIB_ExitIBS) why = StringFormat("IBS %.2f", ibs);
               else if(InpIB_ExitPrev && havePrev && cl < pl) why = "below previous session low";
            }
            if(why == "" && held >= InpIB_MaxHold) why = StringFormat("held %d sessions", held);
            if(why != "")
            {
               if(m_trade.PositionClose(tk)) DLog(DEBUG_NORMAL, m_name, "Exit: " + why);
               else PrintFormat("[%s] exit FAILED #%I64u retcode=%u", m_name, tk, m_trade.ResultRetcode());
            }
         }
      }
      if(m_entryDay == day) return;
      if(CountPositions() > 0) { m_entryDay = day; return; }

      // ---- entry ----
      bool longSig  = (InpIB_Dir != DIR_SHORT_ONLY) && ibs <= InpIB_EntryIBS;
      bool shortSig = (InpIB_Dir != DIR_LONG_ONLY)  && ibs >= 1.0 - InpIB_EntryIBS;
      if(!longSig && !shortSig) { m_entryDay = day; return; }
      if(InpIB_UseMA)
      {
         double ma;
         if(!Buf1(m_hMA, ma)) { m_entryDay = day; return; }
         if(longSig && cl <= ma)  { m_entryDay = day; return; }
         if(shortSig && cl >= ma) { m_entryDay = day; return; }
      }
      double atr;
      if(!Buf1(m_hATR, atr) || atr <= 0.0) { m_entryDay = day; return; }
      if(InpIB_MaxSpreadATR > 0.0 && (ask - bid) > InpIB_MaxSpreadATR * atr) return;   // retry next tick inside the window
      m_entryDay = day;
      bool isBuy = longSig;
      double sl = isBuy ? ask - InpIB_StopATR * atr : bid + InpIB_StopATR * atr;
      if(OpenMarket(isBuy, sl, 0.0, m_name))
         DLog(DEBUG_NORMAL, m_name, StringFormat("%s at IBS %.2f", isBuy ? "Long" : "Short", ibs));
   }
};

//====================================================================
//  6. RANGE 6J  (USDJPY, Tokyo-range breakout, flat by 12:00 CT)  [N2]
//====================================================================
class CRange6J : public CStratBase
{
   int    m_dayStart;
   long   m_day;
   bool   m_placed, m_closed;
   double m_hi, m_lo;
   // [v4.42] per-instance settings; only the gold instance uses the gold stop-mode inputs
   int    m_rs, m_re, m_off;
   bool   m_goldStopMode;

   int  SessMin(datetime srv) { return (CT_Minutes(srv) - m_dayStart + 1440) % 1440; }
   long SessDay(datetime srv) { return ((long)TZ_ServerToCT(srv) - (long)m_dayStart * 60 + 86400) / 86400; }

   void CloseAll(string why)
   {
      DeleteMyPendings();
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong tk = PositionGetTicket(i); if(tk == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) != m_sym || PositionGetInteger(POSITION_MAGIC) != m_magic) continue;
         if(m_trade.PositionClose(tk)) DLog(DEBUG_NORMAL, m_name, "Closed: " + why);
         else PrintFormat("[%s] close (%s) FAILED #%I64u retcode=%u", m_name, why, tk, m_trade.ResultRetcode());
      }
   }

   // [v4.42] close / delete only what belongs to an EARLIER session.
   // A restart (or VPS reboot) therefore never closes today's trade.
   void CloseStale(long curDay)
   {
      for(int i = OrdersTotal() - 1; i >= 0; i--)
      {
         ulong tk = OrderGetTicket(i); if(tk == 0) continue;
         if(OrderGetString(ORDER_SYMBOL) != m_sym || OrderGetInteger(ORDER_MAGIC) != m_magic) continue;
         if(SessDay((datetime)OrderGetInteger(ORDER_TIME_SETUP)) >= curDay) continue;
         if(!m_trade.OrderDelete(tk)) PrintFormat("[%s] delete old order FAILED #%I64u", m_name, tk);
      }
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong tk = PositionGetTicket(i); if(tk == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) != m_sym || PositionGetInteger(POSITION_MAGIC) != m_magic) continue;
         if(SessDay((datetime)PositionGetInteger(POSITION_TIME)) >= curDay) continue;
         if(m_trade.PositionClose(tk)) DLog(DEBUG_NORMAL, m_name, "Closed: left over from an earlier session");
         else PrintFormat("[%s] close old position FAILED #%I64u retcode=%u", m_name, tk, m_trade.ResultRetcode());
      }
   }

   void Place(datetime now, int sm)
   {
      datetime sessStart = (datetime)((long)now - (long)sm * 60 - (long)now % 60);
      datetime from = (datetime)((long)sessStart + (long)m_rs * 60);
      datetime to   = (datetime)((long)sessStart + (long)m_re * 60 - 1);
      MqlRates r[];
      int n = CopyRates(m_sym, PERIOD_M5, from, to, r);
      int need = MathMax(6, (m_re - m_rs) / 10);
      if(n < need) { DLog(DEBUG_NORMAL, m_name, StringFormat("No trade: only %d M5 bars in the range window.", n)); return; }
      double hi = r[0].high, lo = r[0].low;
      for(int i = 1; i < n; i++) { if(r[i].high > hi) hi = r[i].high; if(r[i].low < lo) lo = r[i].low; }
      m_hi = hi; m_lo = lo;
      double size = hi - lo;
      if(size <= 0.0) return;

      double ask = SymAsk(m_sym), bid = SymBid(m_sym);
      if(ask <= 0.0 || bid <= 0.0) return;
      int    dg   = SymDigits(m_sym);
      double pt   = SymPoint(m_sym), minD = SymMinStopDist(m_sym);
      double off  = m_off * pt;
      double buyE = NormalizeDouble(hi + off, dg), sellE = NormalizeDouble(lo - off, dg);
      double buySL, sellSL;
      if(m_goldStopMode && InpRG_SLMode == RG_SL_PRICE_PERCENT)
      {
         buySL  = NormalizeDouble(buyE  * (1.0 - InpRG_SLPricePct / 100.0), dg);
         sellSL = NormalizeDouble(sellE * (1.0 + InpRG_SLPricePct / 100.0), dg);
      }
      else if(m_goldStopMode)
      {
         buySL = NormalizeDouble(lo, dg);
         sellSL = NormalizeDouble(hi, dg);
      }
      else
      {
         double slD = size * InpRJ_SLRange;
         buySL  = NormalizeDouble(buyE - slD, dg);
         sellSL = NormalizeDouble(sellE + slD, dg);
      }
      bool   up = (ask >= buyE), dn = (bid <= sellE);
      DLog(DEBUG_NORMAL, m_name, StringFormat("Range %s - %s (%.0f pts)", DoubleToString(lo, dg), DoubleToString(hi, dg), size / pt));

      // long side
      if(up && !dn)
      {
         if(InpRJ_MarketIfBeyond && buySL < bid - minD) OpenMarket(true, buySL, 0.0, m_name);
      }
      else if(!up && buyE > ask + minD)
      {
         double lots = CalcLots(m_sym, buyE, buySL, m_name);
         if(lots > 0.0 && CanEnter(m_sym, m_name) && MarginOK(m_sym, true, lots, buyE, m_name))
         {
            if(m_trade.BuyStop(lots, buyE, m_sym, buySL, 0.0, ORDER_TIME_GTC, 0, RComment(lots, buyE, buySL)))
               PrintFormat("[%s] Buy stop on %s: %.2f lots @ %s SL %s", m_name, m_sym, lots, DoubleToString(buyE, dg), DoubleToString(buySL, dg));
            else LogFail(m_name);
         }
      }
      // short side
      if(dn && !up)
      {
         if(InpRJ_MarketIfBeyond && sellSL > ask + minD) OpenMarket(false, sellSL, 0.0, m_name);
      }
      else if(!dn && sellE < bid - minD)
      {
         double lots = CalcLots(m_sym, sellE, sellSL, m_name);
         if(lots > 0.0 && CanEnter(m_sym, m_name) && MarginOK(m_sym, false, lots, sellE, m_name))
         {
            if(m_trade.SellStop(lots, sellE, m_sym, sellSL, 0.0, ORDER_TIME_GTC, 0, RComment(lots, sellE, sellSL)))
               PrintFormat("[%s] Sell stop on %s: %.2f lots @ %s SL %s", m_name, m_sym, lots, DoubleToString(sellE, dg), DoubleToString(sellSL, dg));
            else LogFail(m_name);
         }
      }
   }

public:
   bool Init(string sym, long magic, string comment, string name, bool enabled, int rangeStart, int rangeEnd, int offsetPts, bool goldStopMode)
   {
      BaseInit(sym, magic, PERIOD_M5, comment, name, enabled);
      m_day = -1; m_placed = false; m_closed = false; m_hi = 0.0; m_lo = 0.0;
      m_rs = rangeStart; m_re = rangeEnd; m_off = offsetPts;
      m_goldStopMode = goldStopMode;
      if(!ParseHHMM(InpRJ_DayStart, m_dayStart)) { PrintFormat("[%s] Invalid day start (HH:MM CT).", name); return false; }
      if(!m_enabled) return true;
      if(!(m_rs >= 0 && m_rs < m_re && m_re < InpRJ_CloseMin && InpRJ_CloseMin < 1440))
      { PrintFormat("[%s] Minutes must be in order: range start < range end < auto close < 1440.", name); return false; }
      if(!(InpRJ_FriCloseMin > m_re && InpRJ_FriCloseMin <= InpRJ_CloseMin))
      { PrintFormat("[%s] Friday close must be after the range end and not after the normal auto close.", name); return false; }
      if((!m_goldStopMode && InpRJ_SLRange <= 0.0) ||
         (m_goldStopMode && InpRG_SLMode == RG_SL_PRICE_PERCENT && InpRG_SLPricePct <= 0.0) ||
         m_off < 0 || InpRJ_MaxLateMin < 0)
      { PrintFormat("[%s] Stop setting must be valid, offset and max-late >= 0.", name); return false; }
      if(!ResolveSymbol(m_sym, name)) return false;
      return true;
   }

   // OCO: one side filled -> delete the other side (called from OnTradeTransaction)
   void OnFill(bool isBuy)
   {
      if(OrdersTotal() == 0) return;
      for(int i = OrdersTotal() - 1; i >= 0; i--)
      {
         ulong tk = OrderGetTicket(i); if(tk == 0) continue;
         if(OrderGetString(ORDER_SYMBOL) != m_sym || OrderGetInteger(ORDER_MAGIC) != m_magic) continue;
         long ty = OrderGetInteger(ORDER_TYPE);
         if((isBuy && ty == ORDER_TYPE_SELL_STOP) || (!isBuy && ty == ORDER_TYPE_BUY_STOP)) m_trade.OrderDelete(tk);
      }
   }

   void Process()
   {
      if(!m_enabled) { if(g_dashOn) SetStatus(STAT_DISABLED); return; }
      datetime now = TimeCurrent();
      long sd = SessDay(now);
      int  sm = SessMin(now);
      if(sd != m_day)
      {
         CloseStale(sd);                                             // [v4.42] restart-safe
         m_day = sd; m_placed = false; m_closed = false; m_hi = 0.0; m_lo = 0.0;
         RollDay(sd);
      }
      if(CountPositions() > 0 && CountPending() > 0)                  // OCO safety net
      {
         int dir = 0;
         for(int i = PositionsTotal() - 1; i >= 0; i--)
         {
            ulong tk = PositionGetTicket(i); if(tk == 0) continue;
            if(PositionGetString(POSITION_SYMBOL) == m_sym && PositionGetInteger(POSITION_MAGIC) == m_magic)
               dir = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? 1 : -1;
         }
         if(dir != 0) OnFill(dir > 0);
      }
      if(g_dashOn)
      {
         if(CountPositions() > 0) SetStatus(STAT_ACTIVE);
         else if(CountPending() > 0) SetStatus(STAT_SIGNAL, "orders resting");
         else if(m_closed) SetStatus(STAT_COOLDOWN, "day closed");
         else SetStatus(sm < m_re ? STAT_WAITING : STAT_MONITORING);
      }
      // [v4.42] Friday closes a few minutes early: US-holiday Fridays end at 12:00 CT,
      // so a 12:00 CT close never fires and the trade would be held over the weekend.
      MqlDateTime ct; TimeToStruct(TZ_ServerToCT(now), ct);
      int closeMin = (ct.day_of_week == 5) ? InpRJ_FriCloseMin : InpRJ_CloseMin;
      if(!m_closed && sm >= closeMin) { m_closed = true; CloseAll(ct.day_of_week == 5 ? "Friday auto close" : "auto close"); return; }
      if(!m_placed && !m_closed && sm >= m_re)
      {
         m_placed = true;
         if(HasActive())
            DLog(DEBUG_NORMAL, m_name, "Today's orders / trade already exist (restart) - managing them.");
         else if(InpRJ_MaxLateMin > 0 && sm > m_re + InpRJ_MaxLateMin)
            DLog(DEBUG_NORMAL, m_name, StringFormat("Missed today's order time by %d min - no trade today (no late catch-up).", sm - m_re));
         else if(InpEnableEA) Place(now, sm);
      }
   }
};

//====================================================================
//  7. NASMOM  (Nasdaq 5-minute momentum, long only)  [N3]
//====================================================================
struct SNMTrail { ulong ticket; double best; datetime lastBar; };

class CNasMom : public CStratBase
{
   int      m_hEMA;
   int      m_open;
   long     m_doneDay;
   int      m_tries;
   datetime m_lastM5;
   SNMTrail m_tr[];

   int TIdx(ulong tk) { for(int i = 0; i < ArraySize(m_tr); i++) if(m_tr[i].ticket == tk) return i; return -1; }
   void TClean()
   {
      for(int i = ArraySize(m_tr) - 1; i >= 0; i--)
         if(!PositionSelectByTicket(m_tr[i].ticket))
         { int n = ArraySize(m_tr); m_tr[i] = m_tr[n - 1]; ArrayResize(m_tr, n - 1); }
   }
   bool OpenedToday(long ctDay)
   {
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong tk = PositionGetTicket(i); if(tk == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) != m_sym || PositionGetInteger(POSITION_MAGIC) != m_magic) continue;
         if(CT_DayId((datetime)PositionGetInteger(POSITION_TIME)) == ctDay) return true;
      }
      return false;
   }
   // best price since entry from the M5 bars (new or restarted trades)
   double BestSince(bool buy, double entry, datetime opened, datetime upTo)
   {
      MqlRates r[];
      int sh = iBarShift(m_sym, PERIOD_M5, opened, false);
      datetime from = iTime(m_sym, PERIOD_M5, MathMax(sh, 0));
      int n = CopyRates(m_sym, PERIOD_M5, from, upTo, r);
      double b = entry;
      for(int i = 0; i < n; i++) { if(r[i].time > upTo) break; b = buy ? MathMax(b, r[i].high) : MathMin(b, r[i].low); }
      return b;
   }

public:
   bool Init()
   {
      BaseInit(InpNM_Symbol, InpNM_Magic, PERIOD_M5, "NM_v4", "NasMom", InpNM_Enable);
      m_hEMA = INVALID_HANDLE; m_doneDay = -1; m_tries = 0; m_lastM5 = 0; ArrayResize(m_tr, 0);
      if(!ParseHHMM(InpNM_OpenCT, m_open)) { Print("[NasMom] Invalid open time (HH:MM CT)."); return false; }
      if(!m_enabled) return true;
      if(InpNM_StopPct <= 0.0 || InpNM_TrailATR <= 0.0 || InpNM_EMAPeriod < 1 || InpNM_ATRPeriod < 1 || InpNM_LockR < 0.0)
      { Print("[NasMom] A stop / trail / period input is out of range."); return false; }
      if(!ResolveSymbol(m_sym, "NasMom")) return false;
      m_hEMA = iMA(m_sym, PERIOD_M5, InpNM_EMAPeriod, 0, MODE_EMA, PRICE_CLOSE);
      m_hATR = iATR(m_sym, PERIOD_M5, InpNM_ATRPeriod);
      if(m_hEMA == INVALID_HANDLE || m_hATR == INVALID_HANDLE) { Print("[NasMom] Indicator handles failed."); return false; }
      return true;
   }
   void Release() { Deinit(); if(m_hEMA != INVALID_HANDLE) IndicatorRelease(m_hEMA); m_hEMA = INVALID_HANDLE; }

   // trailing stop on each new M5 bar - runs even with the master switch off
   void Manage()
   {
      if(!m_enabled) return;
      datetime b0 = iTime(m_sym, PERIOD_M5, 0);
      if(b0 == 0 || b0 == m_lastM5) return;
      m_lastM5 = b0;
      if(CountPositions() == 0) { if(ArraySize(m_tr) > 0) ArrayResize(m_tr, 0); return; }
      TClean();
      double atr[1];
      if(CopyBuffer(m_hATR, 0, 1, 1, atr) != 1 || atr[0] <= 0.0) return;
      MqlRates b1[];
      if(CopyRates(m_sym, PERIOD_M5, 1, 1, b1) != 1) return;
      double pt = SymPoint(m_sym), minD = SymMinStopDist(m_sym);
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong tk = PositionGetTicket(i); if(tk == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) != m_sym || PositionGetInteger(POSITION_MAGIC) != m_magic) continue;
         bool     buy    = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
         double   entry  = PositionGetDouble(POSITION_PRICE_OPEN), sl = PositionGetDouble(POSITION_SL);
         datetime opened = (datetime)PositionGetInteger(POSITION_TIME);
         int k = TIdx(tk);
         if(k < 0)
         {
            k = ArraySize(m_tr); ArrayResize(m_tr, k + 1);
            m_tr[k].ticket = tk; m_tr[k].best = BestSince(buy, entry, opened, b1[0].time); m_tr[k].lastBar = b1[0].time;
         }
         else if(b1[0].time > m_tr[k].lastBar)
         {
            if((long)b1[0].time + 300 > (long)opened)
               m_tr[k].best = buy ? MathMax(m_tr[k].best, b1[0].high) : MathMin(m_tr[k].best, b1[0].low);
            m_tr[k].lastBar = b1[0].time;
         }
         double R = entry * InpNM_StopPct / 100.0;
         bool active = buy ? (m_tr[k].best - entry >= InpNM_TrailStartR * R) : (entry - m_tr[k].best >= InpNM_TrailStartR * R);
         if(!active) continue;
         int dg = SymDigits(m_sym);
         double cand   = NormalizeDouble(buy ? m_tr[k].best - InpNM_TrailATR * atr[0] : m_tr[k].best + InpNM_TrailATR * atr[0], dg);
         double lockPx = NormalizeDouble(buy ? entry + InpNM_LockR * R : entry - InpNM_LockR * R, dg);
         if(InpNM_TrailMode == NMTRAIL_PROFIT_ONLY)
         {
            if(buy ? (cand < lockPx) : (cand > lockPx)) continue;     // still in the loss zone: keep the original stop
         }
         else if(InpNM_TrailMode == NMTRAIL_BE_THEN)
            cand = buy ? MathMax(cand, lockPx) : MathMin(cand, lockPx);
         double bid = SymBid(m_sym), ask = SymAsk(m_sym);
         bool better = buy ? (cand > sl + pt * 0.5) : (sl <= 0.0 || cand < sl - pt * 0.5);
         bool legal  = buy ? (cand < bid - minD) : (cand > ask + minD);
         if(!better || !legal) continue;
         if(m_trade.PositionModify(tk, cand, PositionGetDouble(POSITION_TP)))
            DLog(DEBUG_VERBOSE, m_name, StringFormat("Trail #%I64u -> %.2f (best %.2f, ATR %.2f)", tk, cand, m_tr[k].best, atr[0]));
         else PrintFormat("[%s] trail modify FAILED #%I64u retcode=%u", m_name, tk, m_trade.ResultRetcode());
      }
   }

   void Process()
   {
      if(!m_enabled) { if(g_dashOn) SetStatus(STAT_DISABLED); return; }
      datetime now = TimeCurrent();
      datetime ct  = TZ_ServerToCT(now);
      MqlDateTime c; TimeToStruct(ct, c);
      long day = CT_DayId(now);
      RollDay(day);
      if(g_dashOn) SetStatus(CountPositions() > 0 ? STAT_ACTIVE : (m_doneDay == day ? STAT_COOLDOWN : STAT_WAITING));
      if(c.day_of_week == 0 || c.day_of_week == 6) return;
      if(day == m_doneDay) return;
      int tm = CT_Minutes(now), sig = m_open + 5;
      if(tm < sig) { m_tries = 0; return; }
      if(tm > sig + InpNM_WindowMin) { m_doneDay = day; return; }
      datetime srvBar = (datetime)((long)now - ((long)ct % 86400 - (long)m_open * 60));
      int sh = iBarShift(m_sym, PERIOD_M5, srvBar, true);
      if(sh < 0) { m_doneDay = day; DLog(DEBUG_NORMAL, m_name, "No 08:30 CT candle today (holiday)."); return; }
      if(sh == 0) return;                                    // the next candle has not started yet
      MqlRates r[]; double ema[1];
      if(CopyRates(m_sym, PERIOD_M5, sh, 1, r) != 1 || CopyBuffer(m_hEMA, 0, sh, 1, ema) != 1) return;
      bool up = r[0].close > ema[0], dn = r[0].close < ema[0];
      if((!up && !dn) || (up && InpNM_Dir == DIR_SHORT_ONLY) || (dn && InpNM_Dir == DIR_LONG_ONLY)) { m_doneDay = day; return; }
      if(OpenedToday(day)) { m_doneDay = day; return; }
      if(InpNM_OnePosition && CountPositions() > 0) { m_doneDay = day; return; }
      bool   buy = up;
      double px  = buy ? SymAsk(m_sym) : SymBid(m_sym);
      if(px <= 0.0) return;
      double sl  = buy ? px * (1.0 - InpNM_StopPct / 100.0) : px * (1.0 + InpNM_StopPct / 100.0);
      if(OpenMarket(buy, sl, 0.0, m_name))
      {
         m_doneDay = day;
         DLog(DEBUG_NORMAL, m_name, StringFormat("%s: 08:30 candle close %.2f vs EMA%d %.2f", buy ? "LONG" : "SHORT", r[0].close, InpNM_EMAPeriod, ema[0]));
      }
      else if(++m_tries >= 5) m_doneDay = day;
   }
};

//====================================================================
//  8. RANGE DE40  (server-time range breakout, flat by 18:00)  [N4]
//  3. RANGE NAS   (same class, own symbol / times / magic)      [N8] SAPSAN 1.30
//====================================================================
class CRangeDE40 : public CStratBase
{
   int    m_start, m_end, m_close;
   long   m_day;
   bool   m_placed, m_closed;
   // [N8] per-instance settings (RangeDE40 keeps its old fixed behaviour: offset/market inputs, opposite-side SL, no TP, both sides)
   int    m_offPts;
   bool   m_mktBeyond, m_slMid;
   double m_tpRR;
   EDirMode m_dir;

   void CloseAll(string why)
   {
      DeleteMyPendings();
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong tk = PositionGetTicket(i); if(tk == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) != m_sym || PositionGetInteger(POSITION_MAGIC) != m_magic) continue;
         if(m_trade.PositionClose(tk)) DLog(DEBUG_NORMAL, m_name, "Closed: " + why);
         else PrintFormat("[%s] close (%s) FAILED #%I64u retcode=%u", m_name, why, tk, m_trade.ResultRetcode());
      }
   }
   bool PlaceStop(bool buy, double entry, double sl, double tp)
   {
      double lots = CalcLots(m_sym, entry, sl, m_name);
      if(lots <= 0.0 || !CanEnter(m_sym, m_name) || !MarginOK(m_sym, buy, lots, entry, m_name)) return false;
      bool ok = buy ? m_trade.BuyStop(lots, entry, m_sym, sl, tp, ORDER_TIME_GTC, 0, RComment(lots, entry, sl))
                    : m_trade.SellStop(lots, entry, m_sym, sl, tp, ORDER_TIME_GTC, 0, RComment(lots, entry, sl));
      if(!ok) LogFail(m_name);
      return ok;
   }
   // [F1.01] close / delete only what was opened before today (server day)
   void CloseOld(long day)
   {
      for(int i = OrdersTotal() - 1; i >= 0; i--)
      {
         ulong tk = OrderGetTicket(i); if(tk == 0) continue;
         if(OrderGetString(ORDER_SYMBOL) != m_sym || OrderGetInteger(ORDER_MAGIC) != m_magic) continue;
         if((long)RefTime((datetime)OrderGetInteger(ORDER_TIME_SETUP)) / 86400 >= day) continue;
         if(!m_trade.OrderDelete(tk)) PrintFormat("[%s] delete old order FAILED #%I64u", m_name, tk);
      }
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong tk = PositionGetTicket(i); if(tk == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) != m_sym || PositionGetInteger(POSITION_MAGIC) != m_magic) continue;
         if((long)RefTime((datetime)PositionGetInteger(POSITION_TIME)) / 86400 >= day) continue;
         if(m_trade.PositionClose(tk)) DLog(DEBUG_NORMAL, m_name, "Closed: left over from the previous day");
         else PrintFormat("[%s] close old position FAILED #%I64u retcode=%u", m_name, tk, m_trade.ResultRetcode());
      }
   }
   // [F1.01] true if this strategy already placed or filled an order today (survives EA restarts)
   bool TradedToday(long day)
   {
      for(int i = OrdersTotal() - 1; i >= 0; i--)
      {
         ulong tk = OrderGetTicket(i); if(tk == 0) continue;
         if(OrderGetString(ORDER_SYMBOL) == m_sym && OrderGetInteger(ORDER_MAGIC) == m_magic
            && (long)RefTime((datetime)OrderGetInteger(ORDER_TIME_SETUP)) / 86400 >= day) return true;
      }
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong tk = PositionGetTicket(i); if(tk == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) == m_sym && PositionGetInteger(POSITION_MAGIC) == m_magic
            && (long)RefTime((datetime)PositionGetInteger(POSITION_TIME)) / 86400 >= day) return true;
      }
      datetime d0 = (datetime)(day * 86400 - RefShift(TimeCurrent()) - 3600);
      if(!HistorySelect(d0, TimeCurrent() + 60)) return false;
      for(int i = HistoryOrdersTotal() - 1; i >= 0; i--)
      {
         ulong tk = HistoryOrderGetTicket(i); if(tk == 0) continue;
         if(HistoryOrderGetString(tk, ORDER_SYMBOL) == m_sym && HistoryOrderGetInteger(tk, ORDER_MAGIC) == m_magic
            && (long)RefTime((datetime)HistoryOrderGetInteger(tk, ORDER_TIME_SETUP)) / 86400 >= day) return true;
      }
      return false;
   }
   void Place(datetime now)
   {
      long sh = RefShift(now);                                       // [T1.02] reference-clock range -> server time
      long d0 = (((long)now + sh) / 86400) * 86400 - sh;
      datetime from = (datetime)(d0 + (long)m_start * 60), to = (datetime)(d0 + (long)m_end * 60 - 1);
      MqlRates r[];
      int n = CopyRates(m_sym, PERIOD_M5, from, to, r);
      int need = MathMax(6, (m_end - m_start) / 10);
      if(n < need) { DLog(DEBUG_NORMAL, m_name, StringFormat("No trade: only %d M5 bars in the range.", n)); return; }
      double hi = r[0].high, lo = r[0].low;
      for(int i = 1; i < n; i++) { hi = MathMax(hi, r[i].high); lo = MathMin(lo, r[i].low); }
      if(hi - lo <= 0.0) return;
      int dg = SymDigits(m_sym);
      double pt = SymPoint(m_sym), off = m_offPts * pt, minD = SymMinStopDist(m_sym);
      double mid = (hi + lo) / 2.0;
      double buyE = NormalizeDouble(hi + off, dg), sellE = NormalizeDouble(lo - off, dg);
      double buySL = NormalizeDouble(m_slMid ? mid : lo - off, dg), sellSL = NormalizeDouble(m_slMid ? mid : hi + off, dg);   // stop = opposite side (or [N8] midpoint)
      double buyTP = (m_tpRR > 0.0) ? NormalizeDouble(buyE + (buyE - buySL) * m_tpRR, dg) : 0.0;     // [N8] optional target in R
      double sellTP = (m_tpRR > 0.0) ? NormalizeDouble(sellE - (sellSL - sellE) * m_tpRR, dg) : 0.0;
      bool wantL = (m_dir != DIR_SHORT_ONLY), wantS = (m_dir != DIR_LONG_ONLY);
      double ask = SymAsk(m_sym), bid = SymBid(m_sym);
      if(ask <= 0.0 || bid <= 0.0) return;
      bool up = (ask >= buyE), dn = (bid <= sellE);
      DLog(DEBUG_NORMAL, m_name, StringFormat("Range %.1f - %.1f (%.0f pts)", lo, hi, (hi - lo) / pt));
      if(up && dn) return;
      if(wantL)
      {
         if(up)  { if(m_mktBeyond) OpenMarket(true, buySL, (m_tpRR > 0.0) ? NormalizeDouble(ask + (ask - buySL) * m_tpRR, dg) : 0.0, m_name); }
         else if(buyE > ask + minD) PlaceStop(true, buyE, buySL, buyTP);
      }
      if(wantS)
      {
         if(dn)  { if(m_mktBeyond) OpenMarket(false, sellSL, (m_tpRR > 0.0) ? NormalizeDouble(bid - (sellSL - bid) * m_tpRR, dg) : 0.0, m_name); }
         else if(!(up && wantL) && sellE < bid - minD) PlaceStop(false, sellE, sellSL, sellTP);
      }
   }

public:
   // [N8] one class, two instances: RangeDE40 (strategy 8) and RangeNAS (strategy 3)
   bool Init(string want, string altCsv, long magic, string comment, string name, bool enabled,
             string rs, string re, string rc, int offPts, bool mktBeyond, bool slMid, double tpRR, EDirMode dir)
   {
      string sym = want;
      if(enabled && !SymbolSelect(sym, true))
      {
         string alt[]; int na = StringSplit(altCsv, ',', alt);
         sym = "";
         for(int i = 0; i < na; i++)
         {
            string a = alt[i]; StringTrimLeft(a); StringTrimRight(a);
            if(a != "" && SymbolSelect(a, true)) { sym = a; break; }
         }
         if(sym == "") { PrintFormat("[%s] SYMBOL ERROR: '%s' and its usual aliases not found.", name, want); return false; }
      }
      BaseInit(sym, magic, PERIOD_M5, comment, name, enabled);
      m_day = -1; m_placed = false; m_closed = false;
      m_offPts = MathMax(0, offPts); m_mktBeyond = mktBeyond; m_slMid = slMid; m_tpRR = MathMax(0.0, tpRR); m_dir = dir;
      if(!ParseHHMM(rs, m_start) || !ParseHHMM(re, m_end) || !ParseHHMM(rc, m_close))
      { PrintFormat("[%s] Invalid HH:MM time.", name); return false; }
      if(!m_enabled) return true;
      if(!(m_start < m_end && m_end < m_close)) { PrintFormat("[%s] Times must be in order: start < end < close.", name); return false; }
      if(!ResolveSymbol(m_sym, name)) return false;
      return true;
   }
   void OnFill(bool isBuy)
   {
      for(int i = OrdersTotal() - 1; i >= 0; i--)
      {
         ulong tk = OrderGetTicket(i); if(tk == 0) continue;
         if(OrderGetString(ORDER_SYMBOL) != m_sym || OrderGetInteger(ORDER_MAGIC) != m_magic) continue;
         long ty = OrderGetInteger(ORDER_TYPE);
         if((isBuy && ty == ORDER_TYPE_SELL_STOP) || (!isBuy && ty == ORDER_TYPE_BUY_STOP)) m_trade.OrderDelete(tk);
      }
   }
   void Process()
   {
      if(!m_enabled) { if(g_dashOn) SetStatus(STAT_DISABLED); return; }
      datetime now = TimeCurrent();
      datetime ref = RefTime(now);                                   // [T1.02] times are on the NY+7 clock
      long day = (long)ref / 86400;
      int  tm  = (int)(((long)ref % 86400) / 60);
      if(day != m_day)
      {
         // [F1.01] only close/delete what was opened on an EARLIER day; after an EA restart
         // (re-attach, settings change, terminal restart) today's trade is kept and not re-entered
         m_placed = TradedToday(day);          // check BEFORE closing leftovers (that close order is dated today)
         CloseOld(day);
         m_day = day; m_closed = false;
         RollDay(day);
      }
      if(CountPositions() > 0 && CountPending() > 0)                   // OCO safety net
      {
         for(int i = PositionsTotal() - 1; i >= 0; i--)
         {
            ulong tk = PositionGetTicket(i); if(tk == 0) continue;
            if(PositionGetString(POSITION_SYMBOL) == m_sym && PositionGetInteger(POSITION_MAGIC) == m_magic)
            { OnFill(PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY); break; }
         }
      }
      if(g_dashOn)
      {
         if(CountPositions() > 0) SetStatus(STAT_ACTIVE);
         else if(CountPending() > 0) SetStatus(STAT_SIGNAL, "orders resting");
         else if(m_closed) SetStatus(STAT_COOLDOWN, "day closed");
         else SetStatus(tm < m_end ? STAT_WAITING : STAT_MONITORING);
      }
      MqlDateTime c; TimeToStruct(ref, c);
      if(c.day_of_week == 0 || c.day_of_week == 6) return;
      if(!m_closed && tm >= m_close) { m_closed = true; CloseAll(StringFormat("%02d:%02d close", m_close / 60, m_close % 60)); return; }
      if(!m_placed && !m_closed && tm >= m_end)
      {
         m_placed = true;
         if(InpEnableEA) Place(now);
      }
   }
};

//====================================================================
//  9. DONCHIAN  (XAUUSD channel breakout on M1 closes)  [N5]
//====================================================================
class CDonchian : public CStratBase
{
   bool     m_armL, m_armS;
   datetime m_lastSig;

public:
   bool Init()
   {
      BaseInit(InpDC_Symbol, InpDC_Magic, InpDC_SigTF, "DC_v4", "Donchian", InpDC_Enable);
      m_armL = true; m_armS = true; m_lastSig = 0;
      if(!m_enabled) return true;
      if(InpDC_Bars < 2 || InpDC_SLPct <= 0.0 || InpDC_TPPct <= 0.0 || InpDC_TrailPct < 0.0)
      { Print("[Donchian] Input out of range."); return false; }
      if(!ResolveSymbol(m_sym, "Donchian")) return false;
      return true;
   }
   // trailing stop: runs every pass, even with the master switch off
   void Manage()
   {
      if(!m_enabled || InpDC_TrailArmPct <= 0.0 || InpDC_TrailPct <= 0.0) return;
      if(CountPositions() == 0) return;
      double bid = SymBid(m_sym), ask = SymAsk(m_sym);
      if(bid <= 0.0 || ask <= 0.0) return;
      double minD = SymMinStopDist(m_sym), pt = SymPoint(m_sym);
      int dg = SymDigits(m_sym);
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong tk = PositionGetTicket(i); if(tk == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) != m_sym || PositionGetInteger(POSITION_MAGIC) != m_magic) continue;
         bool   buy   = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
         double entry = PositionGetDouble(POSITION_PRICE_OPEN), sl = PositionGetDouble(POSITION_SL), tp = PositionGetDouble(POSITION_TP);
         double px    = buy ? bid : ask;
         bool armed = buy ? ((px - entry) / entry * 100.0 >= InpDC_TrailArmPct || sl > entry)
                          : ((entry - px) / entry * 100.0 >= InpDC_TrailArmPct || (sl > 0.0 && sl < entry));
         if(!armed) continue;
         double cand = NormalizeDouble(buy ? px * (1.0 - InpDC_TrailPct / 100.0) : px * (1.0 + InpDC_TrailPct / 100.0), dg);
         double step = MathMax(pt, px * 0.00002);
         bool better = buy ? (cand > sl + step) : (sl <= 0.0 || cand < sl - step);
         bool legal  = buy ? (cand < bid - minD) : (cand > ask + minD);
         if(better && legal && !m_trade.PositionModify(tk, cand, tp))
            DLog(DEBUG_VERBOSE, m_name, StringFormat("Trail modify failed retcode=%u", m_trade.ResultRetcode()));
      }
   }
   void Process()
   {
      if(!m_enabled) { if(g_dashOn) SetStatus(STAT_DISABLED); return; }
      RollDay(CT_DayId(TimeCurrent()));
      if(g_dashOn) SetStatus(CountPositions() > 0 ? STAT_ACTIVE : STAT_MONITORING,
                             StringFormat("L %s / S %s", m_armL ? "armed" : "off", m_armS ? "armed" : "off"));
      datetime b0 = iTime(m_sym, InpDC_SigTF, 0);
      if(b0 == 0 || b0 == m_lastSig) return;
      int hi = iHighest(m_sym, InpDC_ChanTF, MODE_HIGH, InpDC_Bars, 1);
      int lo = iLowest (m_sym, InpDC_ChanTF, MODE_LOW,  InpDC_Bars, 1);
      double c1 = iClose(m_sym, InpDC_SigTF, 1);
      if(hi < 0 || lo < 0 || c1 <= 0.0) return;                         // history not ready: retry
      m_lastSig = b0;
      double up = iHigh(m_sym, InpDC_ChanTF, hi), dn = iLow(m_sym, InpDC_ChanTF, lo), mid = (up + dn) / 2.0;
      if(!m_armL && c1 < mid) m_armL = true;                             // re-enable after a close back through the midpoint
      if(!m_armS && c1 > mid) m_armS = true;
      if(c1 > up && m_armL && InpDC_Dir != DIR_SHORT_ONLY)
      {
         double px = SymAsk(m_sym);
         if(OpenMarket(true, px * (1.0 - InpDC_SLPct / 100.0), px * (1.0 + InpDC_TPPct / 100.0), m_name)) m_armL = false;
      }
      else if(c1 < dn && m_armS && InpDC_Dir != DIR_LONG_ONLY)
      {
         double px = SymBid(m_sym);
         if(OpenMarket(false, px * (1.0 + InpDC_SLPct / 100.0), px * (1.0 - InpDC_TPPct / 100.0), m_name)) m_armS = false;
      }
   }
};

//====================================================================
//  10. ATR CANDLE  (XAUUSD H1 big-candle breakout)  [N6]
//====================================================================
class CATRCandle : public CStratBase
{
public:
   bool Init()
   {
      BaseInit(InpAC_Symbol, InpAC_Magic, InpAC_TF, "AC_v4", "ATRCandle", InpAC_Enable);
      if(!m_enabled) return true;
      if(InpAC_ATRPeriod < 1 || InpAC_SLPct <= 0.0 || InpAC_TPPct <= 0.0 || InpAC_ZonePct <= 0.0 || InpAC_ZonePct >= 50.0 || InpAC_MaxOpen < 0)
      { Print("[ATRCandle] Input out of range."); return false; }
      if(!ResolveSymbol(m_sym, "ATRCandle")) return false;
      m_hATR = iATR(m_sym, InpAC_TF, InpAC_ATRPeriod);
      if(m_hATR == INVALID_HANDLE) { Print("[ATRCandle] ATR handle failed."); return false; }
      return true;
   }
   void Process()
   {
      if(!m_enabled) { if(g_dashOn) SetStatus(STAT_DISABLED); return; }
      RollDay(CT_DayId(TimeCurrent()));
      if(g_dashOn) SetStatus(CountPositions() > 0 ? STAT_ACTIVE : STAT_MONITORING, StringFormat("%d open", CountPositions()));
      if(!NewBar()) return;
      double atr[1]; MqlRates c[];
      if(CopyBuffer(m_hATR, 0, 1, 1, atr) != 1 || CopyRates(m_sym, InpAC_TF, 1, 1, c) != 1) { m_lastBar = 0; return; }   // retry
      double rng = c[0].high - c[0].low;
      if(atr[0] <= 0.0 || rng <= InpAC_RangeMult * atr[0]) return;
      double pos = (c[0].close - c[0].low) / rng;
      bool buy = pos >= 1.0 - InpAC_ZonePct / 100.0, sell = pos <= InpAC_ZonePct / 100.0;
      if(!buy && !sell) return;
      if(InpAC_MaxOpen > 0 && CountPositions() >= InpAC_MaxOpen)
      { DLog(DEBUG_NORMAL, m_name, StringFormat("Signal skipped: %d trades already open (cap %d).", CountPositions(), InpAC_MaxOpen)); return; }
      double cl = c[0].close;
      if(buy) OpenMarket(true,  cl * (1.0 - InpAC_SLPct / 100.0), cl * (1.0 + InpAC_TPPct / 100.0), m_name);
      else    OpenMarket(false, cl * (1.0 + InpAC_SLPct / 100.0), cl * (1.0 - InpAC_TPPct / 100.0), m_name);
   }
};

//====================================================================
//  12. LIQUIDITY HUNTER  (gold, Gold X9 nine presets)  -- SAPSAN 1.20
//  Same engine as Liquidity Hunter V4.0 (tested on Dukascopy gold
//  2008-2026, research/goldx9_presets): each strategy places stop
//  orders at the newest unbroken fractal swing of its timeframe,
//  stops/targets in % of price, break-even + lock, trailing, salvage.
//  Risk = SAPSAN's own risk setting x InpLH_RiskMult for all nine
//  together, split by the strategy weights over the strategies that
//  are switched on (default S1-S8 = 1, S9 = 0.5). Own open-risk cap
//  (InpLH_CapX x that total). Magic = InpLH_Magic + 1 .. + 9.
//  Exempt from the global spread filter and the Friday close (tested
//  without both). Uses the broker's own D1/H4/H1 bars and the
//  reference clock (NY+7) for the midnight buffer.
//====================================================================
#define LH_N     9
#define LH_CACHE 512

struct SLHPreset
{
   bool            on;
   ENUM_TIMEFRAMES tf, rescan, exitTf;
   int             fr, fl, search, maxPend, maxPos;
   double          expiryH, buyOff, sellOff, sl, tp, trD, trS, trM, svT, svX, beT, beL, w;
};

class CLiquidityHunter : public CStratBase
{
   SLHPreset m_p[LH_N];
   long      m_mg[LH_N];
   datetime  m_lastResc[LH_N], m_lastExit[LH_N];
   double    m_pt, m_tick, m_stops, m_freeze, m_fracMin;
   int       m_dg;
   ulong     m_reqId[LH_CACHE];
   double    m_reqPx[LH_CACHE];
   int       m_reqNext;
   ulong     m_fixId[LH_CACHE];
   int       m_fixNext;
   int       m_lastPosCnt;
   datetime  m_lastCapM1, m_lastSkipMsg, m_lastCapMsg;

   double NP(double p) { return NormalizeDouble(MathRound(p / m_tick) * m_tick, m_dg); }
   int    K(long magic) { long k = magic - InpLH_Magic - 1; return (k >= 0 && k < LH_N) ? (int)k : -1; }
   string Tag(int k)    { return "LH_S" + IntegerToString(k + 1); }
   bool   BuysOK()      { return InpLH_Dir != DIR_SHORT_ONLY; }
   bool   SellsOK()     { return InpLH_Dir != DIR_LONG_ONLY; }

   //--- requested (pending) price of the order that opened a position
   double RequestedPrice(ulong posId, double fallback)
   {
      for(int i = 0; i < LH_CACHE; i++) if(m_reqId[i] == posId) return m_reqPx[i];
      double px = fallback;
      if(HistoryOrderSelect(posId))
      {
         double p = HistoryOrderGetDouble(posId, ORDER_PRICE_OPEN);
         if(p > 0.0) px = p;
      }
      m_reqId[m_reqNext] = posId; m_reqPx[m_reqNext] = px;
      m_reqNext = (m_reqNext + 1) % LH_CACHE;
      return px;
   }
   bool AlreadyFixed(ulong posId)
   {
      for(int i = 0; i < LH_CACHE; i++) if(m_fixId[i] == posId) return true;
      return false;
   }
   void MarkFixed(ulong posId) { m_fixId[m_fixNext] = posId; m_fixNext = (m_fixNext + 1) % LH_CACHE; }

   void RefreshContext()
   {
      m_stops  = (double)SymbolInfoInteger(m_sym, SYMBOL_TRADE_STOPS_LEVEL)  * m_pt;
      m_freeze = (double)SymbolInfoInteger(m_sym, SYMBOL_TRADE_FREEZE_LEVEL) * m_pt;
      m_fracMin = InpLH_FracMinPct / 100.0 * SymBid(m_sym);
      if(m_fracMin < 2.0 * m_stops) m_fracMin = 2.0 * m_stops;
   }

   int CountPos(int k, ENUM_POSITION_TYPE type)
   {
      int n = 0;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong t = PositionGetTicket(i); if(t == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) != m_sym || PositionGetInteger(POSITION_MAGIC) != m_mg[k]) continue;
         if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == type) n++;
      }
      return n;
   }
   int CountPend(int k, ENUM_ORDER_TYPE type)
   {
      int n = 0;
      for(int i = OrdersTotal() - 1; i >= 0; i--)
      {
         ulong t = OrderGetTicket(i); if(t == 0) continue;
         if(OrderGetString(ORDER_SYMBOL) != m_sym || OrderGetInteger(ORDER_MAGIC) != m_mg[k]) continue;
         if((ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE) == type) n++;
      }
      return n;
   }
   void DeletePend(int k, ENUM_ORDER_TYPE type)
   {
      for(int i = OrdersTotal() - 1; i >= 0; i--)
      {
         ulong t = OrderGetTicket(i); if(t == 0) continue;
         if(OrderGetString(ORDER_SYMBOL) != m_sym || OrderGetInteger(ORDER_MAGIC) != m_mg[k]) continue;
         if((ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE) == type) m_trade.OrderDelete(t);
      }
   }

   //--- EA-managed expiry of pending orders
   void VirtualExpiry()
   {
      datetime now = TimeCurrent();
      for(int i = OrdersTotal() - 1; i >= 0; i--)
      {
         ulong t = OrderGetTicket(i); if(t == 0) continue;
         if(OrderGetString(ORDER_SYMBOL) != m_sym) continue;
         int k = K(OrderGetInteger(ORDER_MAGIC)); if(k < 0) continue;
         if(m_p[k].expiryH <= 0.0) continue;
         datetime setup = (datetime)OrderGetInteger(ORDER_TIME_SETUP);
         if(now >= setup + (long)(m_p[k].expiryH * 3600.0)) m_trade.OrderDelete(t);
      }
   }

   //--- open risk of LH positions, in units of LH's whole risk (1.0 = all nine together)
   double OpenUnits()
   {
      double u = 0.0;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong t = PositionGetTicket(i); if(t == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) != m_sym) continue;
         int k = K(PositionGetInteger(POSITION_MAGIC)); if(k < 0) continue;
         bool   buy  = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
         double open = PositionGetDouble(POSITION_PRICE_OPEN), sl = PositionGetDouble(POSITION_SL);
         if(sl <= 0.0) continue;
         double ref  = RequestedPrice((ulong)PositionGetInteger(POSITION_IDENTIFIER), open);
         double r1   = m_p[k].sl / 100.0 * ref;
         double d    = buy ? (open - sl) : (sl - open);
         if(d > 0.0 && r1 > 0.0) u += g_lhShare[k] * d / r1;
      }
      return u;
   }
   double OrderUnits(int k, double entry, double sl)
   {
      double r1 = m_p[k].sl / 100.0 * entry;
      return (r1 > 0.0) ? g_lhShare[k] * MathAbs(entry - sl) / r1 : 0.0;
   }
   void CapSweep()
   {
      if(InpLH_CapX <= 0.0) return;
      double open = OpenUnits();
      for(int i = OrdersTotal() - 1; i >= 0; i--)
      {
         ulong t = OrderGetTicket(i); if(t == 0) continue;
         if(OrderGetString(ORDER_SYMBOL) != m_sym) continue;
         int k = K(OrderGetInteger(ORDER_MAGIC)); if(k < 0) continue;
         double u = OrderUnits(k, OrderGetDouble(ORDER_PRICE_OPEN), OrderGetDouble(ORDER_SL));
         if(open + u > InpLH_CapX + 1e-9 && m_trade.OrderDelete(t))
            DLog(DEBUG_NORMAL, Tag(k), StringFormat("Pending #%I64u removed: LH open risk would pass the cap (x%.2f).", t, InpLH_CapX));
      }
   }

   //--- lots: SAPSAN's risk engine (CalcLots: risk mode, caps) with this strategy's share; min-lot rule first
   double Lots(int k, bool buy, double entry, double sl)
   {
      string tag  = Tag(k);
      double mult = RiskMult(tag);
      if(mult <= 0.0) return 0.0;
      double minV = SymbolInfoDouble(m_sym, SYMBOL_VOLUME_MIN), raw;
      if(InpRiskMode == RISK_FIXED_LOT) raw = InpFixedLot * mult;
      else
      {
         double money  = ((InpRiskMode == RISK_FIXED_DOLLAR) ? InpFixedDollarRisk
                                                              : AccountInfoDouble(ACCOUNT_EQUITY) * InpRiskPercent / 100.0) * mult;
         double perLot = LossAtStop(m_sym, buy, 1.0, entry, sl);
         if(perLot <= 0.0 || money <= 0.0) return 0.0;
         raw = money / perLot;
      }
      if(raw < minV - 1e-9 && InpLH_MinLot == LHMIN_SKIP)
      {
         if(TimeCurrent() - m_lastSkipMsg >= 3600)
         {
            m_lastSkipMsg = TimeCurrent();
            DLog(DEBUG_NORMAL, tag, StringFormat("Order skipped: its share needs %.4f lots, under the %.2f minimum "
                                                 "(InpLH_MinLot = skip).", raw, minV));
         }
         return 0.0;
      }
      return CalcLots(m_sym, entry, sl, tag);
   }

   //--- swing engine: duplicate check
   bool Duplicate(int k, bool isBuy, double entry)
   {
      ENUM_ORDER_TYPE ot = isBuy ? ORDER_TYPE_BUY_STOP : ORDER_TYPE_SELL_STOP;
      for(int i = OrdersTotal() - 1; i >= 0; i--)
      {
         ulong t = OrderGetTicket(i); if(t == 0) continue;
         if(OrderGetString(ORDER_SYMBOL) != m_sym || OrderGetInteger(ORDER_MAGIC) != m_mg[k]) continue;
         if((ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE) != ot) continue;
         if(MathAbs(OrderGetDouble(ORDER_PRICE_OPEN) - entry) < InpLH_DupDist) return true;
      }
      if(InpLH_BlockSameLvl)
      {
         ENUM_POSITION_TYPE pt = isBuy ? POSITION_TYPE_BUY : POSITION_TYPE_SELL;
         for(int i = PositionsTotal() - 1; i >= 0; i--)
         {
            ulong t = PositionGetTicket(i); if(t == 0) continue;
            if(PositionGetString(POSITION_SYMBOL) != m_sym || PositionGetInteger(POSITION_MAGIC) != m_mg[k]) continue;
            if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) != pt) continue;
            double req = RequestedPrice((ulong)PositionGetInteger(POSITION_IDENTIFIER), PositionGetDouble(POSITION_PRICE_OPEN));
            if(MathAbs(req - entry) < InpLH_DupDist) return true;
         }
      }
      return false;
   }

   //--- newest fractal (right/left bars) that is unbroken, far enough from price and not already ordered
   double FindSwing(int k, bool findHigh)
   {
      int fr = m_p[k].fr, fl = m_p[k].fl;
      int need = m_p[k].search + fl + 2;
      MqlRates r[];
      ArraySetAsSeries(r, true);
      int got = CopyRates(m_sym, m_p[k].tf, 0, need, r);
      if(got < fr + fl + 2) return 0.0;
      double ask = SymAsk(m_sym), bid = SymBid(m_sym);
      double bOff = m_p[k].buyOff / 100.0 * bid, sOff = m_p[k].sellOff / 100.0 * bid;
      double hiSince = r[0].high, loSince = r[0].low;
      for(int b = 1; b <= fr; b++) { hiSince = MathMax(hiSince, r[b].high); loSince = MathMin(loSince, r[b].low); }
      for(int bar = fr + 1; bar < m_p[k].search && bar + fl < got; bar++)
      {
         double p = findHigh ? r[bar].high : r[bar].low;
         bool ok = true;
         for(int j = 1; j <= fr && ok; j++)
            if(findHigh ? (r[bar - j].high > p) : (r[bar - j].low < p)) ok = false;
         for(int j = 1; j <= fl && ok; j++)
            if(findHigh ? (r[bar + j].high > p) : (r[bar + j].low < p)) ok = false;
         if(ok)
         {
            if(findHigh) ok = (p > ask + m_fracMin) && (p >= hiSince);
            else         ok = (p < bid - m_fracMin) && (p <= loSince);
         }
         if(ok)
         {
            double sw    = NP(p);
            double entry = findHigh ? NP(sw + bOff) : NP(sw - sOff);
            if(!Duplicate(k, findHigh, entry)) return sw;
         }
         hiSince = MathMax(hiSince, r[bar].high);
         loSince = MathMin(loSince, r[bar].low);
      }
      return 0.0;
   }

   //--- place one stop order (or replace the worst one at the pending limit)
   bool PlaceEntry(int k, bool isBuy)
   {
      double swing = FindSwing(k, isBuy);
      if(swing <= 0.0) return false;
      long   mg   = m_mg[k];
      string tag  = Tag(k);
      ENUM_ORDER_TYPE ot = isBuy ? ORDER_TYPE_BUY_STOP : ORDER_TYPE_SELL_STOP;
      double bid  = SymBid(m_sym), ask = SymAsk(m_sym);
      double entry = isBuy ? NP(swing + m_p[k].buyOff / 100.0 * bid) : NP(swing - m_p[k].sellOff / 100.0 * bid);
      double half = m_tick * 0.5;

      for(int i = OrdersTotal() - 1; i >= 0; i--)                     // a better order already exists
      {
         ulong t = OrderGetTicket(i); if(t == 0) continue;
         if(OrderGetString(ORDER_SYMBOL) != m_sym || OrderGetInteger(ORDER_MAGIC) != mg) continue;
         if((ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE) != ot) continue;
         double op = OrderGetDouble(ORDER_PRICE_OPEN);
         if(isBuy  && op <= entry + half) return false;
         if(!isBuy && op >= entry - half) return false;
      }
      ulong replaceT = 0;
      if(CountPend(k, ot) >= m_p[k].maxPend)                          // at the limit: replace the worst if better
      {
         double worst = isBuy ? -DBL_MAX : DBL_MAX;
         for(int i = OrdersTotal() - 1; i >= 0; i--)
         {
            ulong t = OrderGetTicket(i); if(t == 0) continue;
            if(OrderGetString(ORDER_SYMBOL) != m_sym || OrderGetInteger(ORDER_MAGIC) != mg) continue;
            if((ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE) != ot) continue;
            double op = OrderGetDouble(ORDER_PRICE_OPEN);
            if(isBuy  && op > worst) { worst = op; replaceT = t; }
            if(!isBuy && op < worst) { worst = op; replaceT = t; }
         }
         if(replaceT == 0) return false;
         if(isBuy  && entry >= worst - half) return false;
         if(!isBuy && entry <= worst + half) return false;
      }
      double lvl = MathMax(m_stops, m_freeze);
      if(isBuy  && !(ask < entry - lvl)) return false;
      if(!isBuy && !(bid > entry + lvl)) return false;

      double slD = m_p[k].sl / 100.0 * entry, tpD = m_p[k].tp / 100.0 * entry;
      if(slD < 2.0 * m_stops) slD = 2.0 * m_stops;
      if(tpD < 2.0 * m_stops) tpD = 2.0 * m_stops;
      double sl = isBuy ? NP(entry - slD) : NP(entry + slD);
      double tp = isBuy ? NP(entry + tpD) : NP(entry - tpD);

      if(InpLH_CapX > 0.0 && OpenUnits() + OrderUnits(k, entry, sl) > InpLH_CapX + 1e-9)
      {
         if(TimeCurrent() - m_lastCapMsg >= 3600)
         { m_lastCapMsg = TimeCurrent(); DLog(DEBUG_NORMAL, tag, StringFormat("Order skipped: LH open risk would pass the cap (x%.2f).", InpLH_CapX)); }
         return false;
      }
      if(!CanEnter(m_sym, tag)) return false;
      if(InpLH_MaxSpreadPts > 0 && SymbolInfoInteger(m_sym, SYMBOL_SPREAD) > InpLH_MaxSpreadPts) return false;
      double lots = Lots(k, isBuy, entry, sl);
      if(lots <= 0.0) return false;
      if(!MarginOK(m_sym, isBuy, lots, isBuy ? ask : bid, tag)) return false;
      long lim = AccountInfoInteger(ACCOUNT_LIMIT_ORDERS);
      if(lim > 0 && PositionsTotal() + OrdersTotal() >= lim && replaceT == 0) return false;

      if(replaceT != 0 && !m_trade.OrderDelete(replaceT)) return false;   // only now remove the replaced order

      double r = LossAtStop(m_sym, isBuy, lots, entry, sl);
      string cm = (r > 0.0) ? StringFormat("%s r=%.2f", tag, r) : tag;
      m_trade.SetExpertMagicNumber((ulong)mg);
      bool ok = isBuy ? m_trade.BuyStop (lots, entry, m_sym, sl, tp, ORDER_TIME_GTC, 0, cm)
                      : m_trade.SellStop(lots, entry, m_sym, sl, tp, ORDER_TIME_GTC, 0, cm);
      m_trade.SetExpertMagicNumber((ulong)m_magic);
      if(ok && m_trade.ResultOrder() > 0)
      {
         DLog(DEBUG_VERBOSE, tag, StringFormat("%s %.2f lots @ %.2f  SL %.2f  TP %.2f  (swing %.2f)",
                                               isBuy ? "BuyStop" : "SellStop", lots, entry, sl, tp, swing));
         return true;
      }
      PrintFormat("[%s] %s FAILED @%.2f retcode=%u (%s)", tag, isBuy ? "BuyStop" : "SellStop", entry,
                  m_trade.ResultRetcode(), m_trade.ResultRetcodeDescription());
      return false;
   }

   void ProcessEntries(int k)
   {
      if(BuysOK())
      {
         if(CountPos(k, POSITION_TYPE_BUY) < m_p[k].maxPos) PlaceEntry(k, true);
         else DeletePend(k, ORDER_TYPE_BUY_STOP);
      }
      if(SellsOK())
      {
         if(CountPos(k, POSITION_TYPE_SELL) < m_p[k].maxPos) PlaceEntry(k, false);
         else DeletePend(k, ORDER_TYPE_SELL_STOP);
      }
   }

   void TrimPending(int k, bool isBuy)
   {
      ENUM_ORDER_TYPE ot = isBuy ? ORDER_TYPE_BUY_STOP : ORDER_TYPE_SELL_STOP;
      int guard = 0;
      while(CountPend(k, ot) > m_p[k].maxPend && guard++ < 50)
      {
         double worst = isBuy ? -DBL_MAX : DBL_MAX;
         ulong  worstT = 0;
         for(int i = OrdersTotal() - 1; i >= 0; i--)
         {
            ulong t = OrderGetTicket(i); if(t == 0) continue;
            if(OrderGetString(ORDER_SYMBOL) != m_sym || OrderGetInteger(ORDER_MAGIC) != m_mg[k]) continue;
            if((ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE) != ot) continue;
            double op = OrderGetDouble(ORDER_PRICE_OPEN);
            if(isBuy  && op > worst) { worst = op; worstT = t; }
            if(!isBuy && op < worst) { worst = op; worstT = t; }
         }
         if(worstT == 0 || !m_trade.OrderDelete(worstT)) break;
      }
   }

   bool ModifyPos(ulong ticket, double sl, double tp, string tag)
   {
      if(m_trade.PositionModify(ticket, sl, tp)) return true;
      PrintFormat("[%s] Modify #%I64u FAILED retcode=%u (%s)", tag, ticket, m_trade.ResultRetcode(), m_trade.ResultRetcodeDescription());
      return false;
   }

   //--- SL/TP repair, slippage repair, trailing, salvage, break-even (distances in % of the requested entry)
   void ManagePos(int k, bool isBuy)
   {
      double half = m_tick * 0.5;
      string tag  = Tag(k);
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong ticket = PositionGetTicket(i); if(ticket == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) != m_sym || PositionGetInteger(POSITION_MAGIC) != m_mg[k]) continue;
         ENUM_POSITION_TYPE pt = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
         if(isBuy  && pt != POSITION_TYPE_BUY)  continue;
         if(!isBuy && pt != POSITION_TYPE_SELL) continue;

         ulong  posId = (ulong)PositionGetInteger(POSITION_IDENTIFIER);
         double open  = PositionGetDouble(POSITION_PRICE_OPEN);
         double sl    = PositionGetDouble(POSITION_SL);
         double tp    = PositionGetDouble(POSITION_TP);
         double ref   = RequestedPrice(posId, open);
         double bid   = SymBid(m_sym), ask = SymAsk(m_sym);

         double slD  = m_p[k].sl  / 100.0 * ref, tpD  = m_p[k].tp  / 100.0 * ref;
         double trD  = m_p[k].trD / 100.0 * ref, trSt = m_p[k].trS / 100.0 * ref, trMx = m_p[k].trM / 100.0 * ref;
         double svT  = m_p[k].svT / 100.0 * ref, svX  = m_p[k].svX / 100.0 * ref;
         double beT  = m_p[k].beT / 100.0 * ref, beL  = m_p[k].beL / 100.0 * ref;
         if(slD < 2.0 * m_stops) slD = 2.0 * m_stops;
         if(tpD < 2.0 * m_stops) tpD = 2.0 * m_stops;
         if(trD > 0.0 && trD < MathMax(m_stops, m_freeze)) trD = MathMax(m_stops, m_freeze);

         // 1) missing SL / TP
         if(sl == 0.0 || tp == 0.0)
         {
            if(sl == 0.0) sl = isBuy ? NP(open - slD) : NP(open + slD);
            if(tp == 0.0) tp = isBuy ? NP(open + tpD) : NP(open - tpD);
            ModifyPos(ticket, sl, tp, tag);
         }
         // 2) one-time slippage repair: keep the intended distances from the real fill
         if(!AlreadyFixed(posId))
         {
            MarkFixed(posId);
            bool fresh = (TimeCurrent() - (datetime)PositionGetInteger(POSITION_TIME) <= 600);
            double wantSL = isBuy ? NP(open - slD) : NP(open + slD);
            double wantTP = isBuy ? NP(open + tpD) : NP(open - tpD);
            bool slWorse = isBuy ? (sl < wantSL - half) : (sl > wantSL + half);
            bool tpWorse = isBuy ? (tp < wantTP - half) : (tp > wantTP + half);
            if(fresh && (slWorse || tpWorse))
            {
               double nsl = slWorse ? wantSL : sl, ntp = tpWorse ? wantTP : tp;
               bool valid = isBuy ? (nsl < bid - m_stops && ntp > bid + m_stops) : (nsl > ask + m_stops && ntp < ask - m_stops);
               if(valid && ModifyPos(ticket, nsl, ntp, tag)) { sl = nsl; tp = ntp; }
            }
         }
         // 3) price already beyond the stop but the broker has not closed it
         if(sl > 0.0 && ((isBuy && bid <= sl - m_tick) || (!isBuy && ask >= sl + m_tick)))
         {
            m_trade.PositionClose(ticket);
            continue;
         }
         bool slFrozen = (m_freeze > 0.0) && (isBuy ? (bid - sl <= m_freeze) : (sl - ask <= m_freeze));
         bool tpFrozen = (m_freeze > 0.0) && (isBuy ? (tp - bid <= m_freeze) : (ask - tp <= m_freeze));
         // 4) trailing (from TrailStart profit, stops once the SL is TrailMax in profit)
         if(trD > 0.0 && !slFrozen)
         {
            if(isBuy && bid > open + trSt && sl < open + trMx)
            {
               double nsl = NP(bid - trD);
               if(nsl > sl + half && nsl < bid - m_stops && ModifyPos(ticket, nsl, tp, tag)) sl = nsl;
            }
            else if(!isBuy && ask < open - trSt && sl > open - trMx)
            {
               double nsl = NP(ask + trD);
               if(nsl < sl - half && nsl > ask + m_stops && ModifyPos(ticket, nsl, tp, tag)) sl = nsl;
            }
         }
         // 5) salvage: deep in loss -> pull the TP toward price so a small bounce closes it
         if(svX > 0.0 && !tpFrozen)
         {
            if(isBuy && ask < ref - svT && ask < tp - svX)
            {
               double ntp = NP(ask + svX);
               if(ntp < tp - half && ntp > bid + m_stops && ModifyPos(ticket, sl, ntp, tag)) tp = ntp;
            }
            else if(!isBuy && bid > ref + svT && bid > tp + svX)
            {
               double ntp = NP(bid - svX);
               if(ntp > tp + half && ntp < ask - m_stops && ModifyPos(ticket, sl, ntp, tag)) tp = ntp;
            }
         }
         // 6) break-even + lock
         slFrozen = (m_freeze > 0.0) && (isBuy ? (bid - sl <= m_freeze) : (sl - ask <= m_freeze));
         if(beT > 0.0 && !slFrozen)
         {
            if(isBuy && bid > open + beT && sl < open + beL - half)
            {
               double nsl = NP(open + beL);
               if(nsl < bid - m_stops && ModifyPos(ticket, nsl, tp, tag)) sl = nsl;
            }
            else if(!isBuy && ask < open - beT && sl > open - beL + half)
            {
               double nsl = NP(open - beL);
               if(nsl > ask + m_stops && ModifyPos(ticket, nsl, tp, tag)) sl = nsl;
            }
         }
      }
   }

   int CountAll(bool positions)
   {
      int n = 0;
      if(positions)
      {
         for(int i = PositionsTotal() - 1; i >= 0; i--)
         {
            ulong t = PositionGetTicket(i); if(t == 0) continue;
            if(PositionGetString(POSITION_SYMBOL) == m_sym && K(PositionGetInteger(POSITION_MAGIC)) >= 0) n++;
         }
      }
      else
      {
         for(int i = OrdersTotal() - 1; i >= 0; i--)
         {
            ulong t = OrderGetTicket(i); if(t == 0) continue;
            if(OrderGetString(ORDER_SYMBOL) == m_sym && K(OrderGetInteger(ORDER_MAGIC)) >= 0) n++;
         }
      }
      return n;
   }

public:
   bool Init()
   {
      BaseInit(InpLH_Symbol, InpLH_Magic, PERIOD_M1, "LH", "LiqHunter", InpLH_Enable);
      for(int k = 0; k < LH_N; k++) { g_lhShare[k] = 0.0; m_mg[k] = InpLH_Magic + k + 1; m_lastResc[k] = 0; m_lastExit[k] = 0; }
      ArrayInitialize(m_reqId, 0); ArrayInitialize(m_reqPx, 0.0); ArrayInitialize(m_fixId, 0);
      m_reqNext = 0; m_fixNext = 0; m_lastPosCnt = -1; m_lastCapM1 = 0; m_lastSkipMsg = 0; m_lastCapMsg = 0;
      if(!m_enabled) return true;
      if(!ResolveSymbol(m_sym, "LiqHunter")) return false;
      m_pt   = SymPoint(m_sym);
      m_tick = SymbolInfoDouble(m_sym, SYMBOL_TRADE_TICK_SIZE);
      if(m_tick <= 0.0) m_tick = m_pt;
      m_dg   = SymDigits(m_sym);

      m_p[0].on = InpLH1_On; m_p[0].tf = InpLH1_TF; m_p[0].rescan = InpLH1_Rescan; m_p[0].exitTf = InpLH1_ExitTF;
      m_p[0].fr = InpLH1_Right; m_p[0].fl = InpLH1_Left; m_p[0].search = InpLH1_Search; m_p[0].maxPend = InpLH1_MaxPend;
      m_p[0].expiryH = InpLH1_ExpiryH; m_p[0].maxPos = InpLH1_MaxPos; m_p[0].buyOff = InpLH1_BuyOff;
      m_p[0].sellOff = InpLH1_SellOff; m_p[0].sl = InpLH1_SL; m_p[0].tp = InpLH1_TP; m_p[0].trD = InpLH1_TrailDist;
      m_p[0].trS = InpLH1_TrailStart; m_p[0].trM = InpLH1_TrailMax; m_p[0].svT = InpLH1_SalvTrig;
      m_p[0].svX = InpLH1_SalvExit; m_p[0].beT = InpLH1_BETrig; m_p[0].beL = InpLH1_BELock; m_p[0].w = InpLH1_MyWeight;
      m_p[1].on = InpLH2_On; m_p[1].tf = InpLH2_TF; m_p[1].rescan = InpLH2_Rescan; m_p[1].exitTf = InpLH2_ExitTF;
      m_p[1].fr = InpLH2_Right; m_p[1].fl = InpLH2_Left; m_p[1].search = InpLH2_Search; m_p[1].maxPend = InpLH2_MaxPend;
      m_p[1].expiryH = InpLH2_ExpiryH; m_p[1].maxPos = InpLH2_MaxPos; m_p[1].buyOff = InpLH2_BuyOff;
      m_p[1].sellOff = InpLH2_SellOff; m_p[1].sl = InpLH2_SL; m_p[1].tp = InpLH2_TP; m_p[1].trD = InpLH2_TrailDist;
      m_p[1].trS = InpLH2_TrailStart; m_p[1].trM = InpLH2_TrailMax; m_p[1].svT = InpLH2_SalvTrig;
      m_p[1].svX = InpLH2_SalvExit; m_p[1].beT = InpLH2_BETrig; m_p[1].beL = InpLH2_BELock; m_p[1].w = InpLH2_MyWeight;
      m_p[2].on = InpLH3_On; m_p[2].tf = InpLH3_TF; m_p[2].rescan = InpLH3_Rescan; m_p[2].exitTf = InpLH3_ExitTF;
      m_p[2].fr = InpLH3_Right; m_p[2].fl = InpLH3_Left; m_p[2].search = InpLH3_Search; m_p[2].maxPend = InpLH3_MaxPend;
      m_p[2].expiryH = InpLH3_ExpiryH; m_p[2].maxPos = InpLH3_MaxPos; m_p[2].buyOff = InpLH3_BuyOff;
      m_p[2].sellOff = InpLH3_SellOff; m_p[2].sl = InpLH3_SL; m_p[2].tp = InpLH3_TP; m_p[2].trD = InpLH3_TrailDist;
      m_p[2].trS = InpLH3_TrailStart; m_p[2].trM = InpLH3_TrailMax; m_p[2].svT = InpLH3_SalvTrig;
      m_p[2].svX = InpLH3_SalvExit; m_p[2].beT = InpLH3_BETrig; m_p[2].beL = InpLH3_BELock; m_p[2].w = InpLH3_MyWeight;
      m_p[3].on = InpLH4_On; m_p[3].tf = InpLH4_TF; m_p[3].rescan = InpLH4_Rescan; m_p[3].exitTf = InpLH4_ExitTF;
      m_p[3].fr = InpLH4_Right; m_p[3].fl = InpLH4_Left; m_p[3].search = InpLH4_Search; m_p[3].maxPend = InpLH4_MaxPend;
      m_p[3].expiryH = InpLH4_ExpiryH; m_p[3].maxPos = InpLH4_MaxPos; m_p[3].buyOff = InpLH4_BuyOff;
      m_p[3].sellOff = InpLH4_SellOff; m_p[3].sl = InpLH4_SL; m_p[3].tp = InpLH4_TP; m_p[3].trD = InpLH4_TrailDist;
      m_p[3].trS = InpLH4_TrailStart; m_p[3].trM = InpLH4_TrailMax; m_p[3].svT = InpLH4_SalvTrig;
      m_p[3].svX = InpLH4_SalvExit; m_p[3].beT = InpLH4_BETrig; m_p[3].beL = InpLH4_BELock; m_p[3].w = InpLH4_MyWeight;
      m_p[4].on = InpLH5_On; m_p[4].tf = InpLH5_TF; m_p[4].rescan = InpLH5_Rescan; m_p[4].exitTf = InpLH5_ExitTF;
      m_p[4].fr = InpLH5_Right; m_p[4].fl = InpLH5_Left; m_p[4].search = InpLH5_Search; m_p[4].maxPend = InpLH5_MaxPend;
      m_p[4].expiryH = InpLH5_ExpiryH; m_p[4].maxPos = InpLH5_MaxPos; m_p[4].buyOff = InpLH5_BuyOff;
      m_p[4].sellOff = InpLH5_SellOff; m_p[4].sl = InpLH5_SL; m_p[4].tp = InpLH5_TP; m_p[4].trD = InpLH5_TrailDist;
      m_p[4].trS = InpLH5_TrailStart; m_p[4].trM = InpLH5_TrailMax; m_p[4].svT = InpLH5_SalvTrig;
      m_p[4].svX = InpLH5_SalvExit; m_p[4].beT = InpLH5_BETrig; m_p[4].beL = InpLH5_BELock; m_p[4].w = InpLH5_MyWeight;
      m_p[5].on = InpLH6_On; m_p[5].tf = InpLH6_TF; m_p[5].rescan = InpLH6_Rescan; m_p[5].exitTf = InpLH6_ExitTF;
      m_p[5].fr = InpLH6_Right; m_p[5].fl = InpLH6_Left; m_p[5].search = InpLH6_Search; m_p[5].maxPend = InpLH6_MaxPend;
      m_p[5].expiryH = InpLH6_ExpiryH; m_p[5].maxPos = InpLH6_MaxPos; m_p[5].buyOff = InpLH6_BuyOff;
      m_p[5].sellOff = InpLH6_SellOff; m_p[5].sl = InpLH6_SL; m_p[5].tp = InpLH6_TP; m_p[5].trD = InpLH6_TrailDist;
      m_p[5].trS = InpLH6_TrailStart; m_p[5].trM = InpLH6_TrailMax; m_p[5].svT = InpLH6_SalvTrig;
      m_p[5].svX = InpLH6_SalvExit; m_p[5].beT = InpLH6_BETrig; m_p[5].beL = InpLH6_BELock; m_p[5].w = InpLH6_MyWeight;
      m_p[6].on = InpLH7_On; m_p[6].tf = InpLH7_TF; m_p[6].rescan = InpLH7_Rescan; m_p[6].exitTf = InpLH7_ExitTF;
      m_p[6].fr = InpLH7_Right; m_p[6].fl = InpLH7_Left; m_p[6].search = InpLH7_Search; m_p[6].maxPend = InpLH7_MaxPend;
      m_p[6].expiryH = InpLH7_ExpiryH; m_p[6].maxPos = InpLH7_MaxPos; m_p[6].buyOff = InpLH7_BuyOff;
      m_p[6].sellOff = InpLH7_SellOff; m_p[6].sl = InpLH7_SL; m_p[6].tp = InpLH7_TP; m_p[6].trD = InpLH7_TrailDist;
      m_p[6].trS = InpLH7_TrailStart; m_p[6].trM = InpLH7_TrailMax; m_p[6].svT = InpLH7_SalvTrig;
      m_p[6].svX = InpLH7_SalvExit; m_p[6].beT = InpLH7_BETrig; m_p[6].beL = InpLH7_BELock; m_p[6].w = InpLH7_MyWeight;
      m_p[7].on = InpLH8_On; m_p[7].tf = InpLH8_TF; m_p[7].rescan = InpLH8_Rescan; m_p[7].exitTf = InpLH8_ExitTF;
      m_p[7].fr = InpLH8_Right; m_p[7].fl = InpLH8_Left; m_p[7].search = InpLH8_Search; m_p[7].maxPend = InpLH8_MaxPend;
      m_p[7].expiryH = InpLH8_ExpiryH; m_p[7].maxPos = InpLH8_MaxPos; m_p[7].buyOff = InpLH8_BuyOff;
      m_p[7].sellOff = InpLH8_SellOff; m_p[7].sl = InpLH8_SL; m_p[7].tp = InpLH8_TP; m_p[7].trD = InpLH8_TrailDist;
      m_p[7].trS = InpLH8_TrailStart; m_p[7].trM = InpLH8_TrailMax; m_p[7].svT = InpLH8_SalvTrig;
      m_p[7].svX = InpLH8_SalvExit; m_p[7].beT = InpLH8_BETrig; m_p[7].beL = InpLH8_BELock; m_p[7].w = InpLH8_MyWeight;
      m_p[8].on = InpLH9_On; m_p[8].tf = InpLH9_TF; m_p[8].rescan = InpLH9_Rescan; m_p[8].exitTf = InpLH9_ExitTF;
      m_p[8].fr = InpLH9_Right; m_p[8].fl = InpLH9_Left; m_p[8].search = InpLH9_Search; m_p[8].maxPend = InpLH9_MaxPend;
      m_p[8].expiryH = InpLH9_ExpiryH; m_p[8].maxPos = InpLH9_MaxPos; m_p[8].buyOff = InpLH9_BuyOff;
      m_p[8].sellOff = InpLH9_SellOff; m_p[8].sl = InpLH9_SL; m_p[8].tp = InpLH9_TP; m_p[8].trD = InpLH9_TrailDist;
      m_p[8].trS = InpLH9_TrailStart; m_p[8].trM = InpLH9_TrailMax; m_p[8].svT = InpLH9_SalvTrig;
      m_p[8].svX = InpLH9_SalvExit; m_p[8].beT = InpLH9_BETrig; m_p[8].beL = InpLH9_BELock; m_p[8].w = InpLH9_MyWeight;
      double sumW = 0.0;
      int    nOn  = 0;
      for(int k = 0; k < LH_N; k++)
      {
         m_p[k].fr = MathMax(1, m_p[k].fr);
         m_p[k].fl = MathMax(1, m_p[k].fl);
         m_p[k].search = MathMax(m_p[k].fr + 2, m_p[k].search);
         if(m_p[k].sl <= 0.0 || m_p[k].tp <= 0.0) { PrintFormat("[LiqHunter] Strategy %d: SL and TP must be above 0.", k + 1); return false; }
         if(m_p[k].maxPend < 1 || m_p[k].maxPos < 1) { PrintFormat("[LiqHunter] Strategy %d: MaxPend and MaxPos must be at least 1.", k + 1); return false; }
         if(m_p[k].beT > 0.0 && m_p[k].beL >= m_p[k].beT) m_p[k].beL = m_p[k].beT / 2.0;
         if(m_p[k].on) { sumW += MathMax(0.0, m_p[k].w); nOn++; }
      }
      if(nOn == 0 || sumW <= 0.0) { Print("[LiqHunter] No strategy switched on (or all weights 0)."); return false; }
      for(int k = 0; k < LH_N; k++) g_lhShare[k] = m_p[k].on ? MathMax(0.0, m_p[k].w) / sumW : 0.0;
      RefreshContext();
      return true;
   }

   // management: runs every pass, also with the master switch off
   void Manage()
   {
      if(!m_enabled) return;
      RefreshContext();
      VirtualExpiry();
      for(int k = 0; k < LH_N; k++)
      {
         bool run = false;
         if(m_p[k].exitTf == PERIOD_CURRENT) run = true;
         else
         {
            datetime b = iTime(m_sym, m_p[k].exitTf, 0);
            if(b != 0 && b != m_lastExit[k]) { m_lastExit[k] = b; run = true; }
         }
         if(run) { ManagePos(k, true); ManagePos(k, false); }
      }
      int pos = CountAll(true);
      datetime m1 = iTime(m_sym, PERIOD_M1, 0);
      if(pos != m_lastPosCnt || m1 != m_lastCapM1) { m_lastPosCnt = pos; m_lastCapM1 = m1; CapSweep(); }
      if(pos > 0) SetStatus(STAT_ACTIVE, StringFormat("%d open", pos));
      else if(CountAll(false) > 0) SetStatus(STAT_MONITORING, "orders");
      else SetStatus(STAT_WAITING);
   }

   // entries: only with the master switch on
   void Process()
   {
      if(!m_enabled) return;
      RollDay(CT_DayId(TimeCurrent()));
      if(g_dailyLocked || g_pfLocked) { SetStatus(STAT_BLOCKED, g_pfLocked ? "prop lock" : "daily lock"); return; }
      datetime ref = RefTime(TimeCurrent());
      MqlDateTime d; TimeToStruct(ref, d);
      if(d.day_of_week < 1 || d.day_of_week > 5) return;
      int mins = (int)(((long)ref % 86400) / 60);
      if(InpLH_DaySwitchMin > 0 && (mins < InpLH_DaySwitchMin || mins >= 1440 - InpLH_DaySwitchMin)) return;
      for(int k = 0; k < LH_N; k++)
      {
         if(!m_p[k].on) continue;
         TrimPending(k, true);
         TrimPending(k, false);
         datetime rb = iTime(m_sym, m_p[k].rescan, 0);
         if(rb == 0 || rb == m_lastResc[k]) continue;
         m_lastResc[k] = rb;
         for(int j = 0; j < m_p[k].maxPend; j++) ProcessEntries(k);
      }
   }

   void OnFill() { m_entriesToday++; }

   virtual double OpenPL()
   {
      double p = 0.0;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong t = PositionGetTicket(i); if(t == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) == m_sym && K(PositionGetInteger(POSITION_MAGIC)) >= 0)
            p += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      }
      return p;
   }

   // startup report: each strategy's share and what one order would risk right now
   void Report()
   {
      if(!m_enabled) { Print("SAPSAN 1.20 | Liquidity Hunter = off"); return; }
      double eq = AccountInfoDouble(ACCOUNT_EQUITY), bid = SymBid(m_sym);
      PrintFormat("SAPSAN 1.20 | Liquidity Hunter on %s | x%.2f base risk for all nine | cap x%.2f | min lot rule %s | magic %I64d+1..9",
                  m_sym, InpLH_RiskMult, InpLH_CapX, InpLH_MinLot == LHMIN_SKIP ? "skip" : "use min lot", InpLH_Magic);
      for(int k = 0; k < LH_N; k++)
      {
         if(!m_p[k].on) { PrintFormat("  LH S%d off", k + 1); continue; }
         double sl = NP(bid - m_p[k].sl / 100.0 * bid);
         double lots = Lots(k, true, bid, sl);
         double r = (lots > 0.0) ? LossAtStop(m_sym, true, lots, bid, sl) : 0.0;
         PrintFormat("  LH S%d %s %d/%d  SL %.2f%%  share %.3f  -> now %.2f lots = %.2f %s (%.3f%% of equity)%s", k + 1,
                     EnumToString(m_p[k].tf), m_p[k].fr, m_p[k].fl, m_p[k].sl, g_lhShare[k], lots, r,
                     AccountInfoString(ACCOUNT_CURRENCY), eq > 0.0 ? r / eq * 100.0 : 0.0, lots <= 0.0 ? "  (SKIPPED: below the minimum lot)" : "");
      }
   }
};

//====================================================================
//  INSTANCES
//====================================================================
CVaultBreak g_vb;
CNightOrb   g_no;
CGoldSpring g_gs;
CIBS        g_ib1, g_ib2;
CRange6J    g_rj, g_rg;   // [v4.42] USDJPY + gold
CNasMom     g_nm;
CRangeDE40  g_rb;
CRangeDE40  g_rn;     // [N8] strategy 3 RangeNAS
CDonchian   g_dc;
CATRCandle  g_ac;
CLiquidityHunter g_lh;  // [L1] SAPSAN 1.20

//====================================================================
//  DASHBOARD  (SAPSAN 1.01)  -- drawn on one CCanvas bitmap.
//  Skipped in non-visual tester runs. Click the - / + button to
//  minimise / expand. Read-only: it never touches orders.
//====================================================================
#define DASH_NAME "DB_canvas"
#define DASH_W    420

#define DB_BG    C'18,23,33'
#define DB_BORD  C'34,42,55'
#define DB_CARD  C'23,29,41'
#define DB_CBRD  C'35,43,57'
#define DB_HEAD  C'26,33,48'
#define DB_LINE  C'30,37,50'
#define DB_TRACK C'14,19,28'
#define DB_TXT   C'230,234,242'
#define DB_TXT2  C'197,205,218'
#define DB_MUT   C'142,152,170'
#define DB_DIM   C'110,118,134'
#define DB_GRN   C'74,222,128'
#define DB_RED   C'248,113,113'
#define DB_AMB   C'245,181,68'
#define DB_BLU   C'124,184,255'

CCanvas  g_cv;
bool     g_cvOK     = false;
bool     g_dashMin  = false;
datetime g_dashLast = 0;
int      g_dashW    = 0, g_dashH = 0;
int      g_btnX     = 0, g_btnY  = 0;

uint DbA(const color c) { return ColorToARGB(c, 255); }

//--- [D1.01] high-quality rendering: everything is laid out in LOGICAL units and
//    scaled to physical pixels (auto from screen DPI), shapes are anti-aliased.
double g_ds = 1.0;                                   // logical -> pixel scale
void   DbInitScale()
{
   double s = InpDashScale;
   if(s <= 0.0)
   {
      int dpi = TerminalInfoInteger(TERMINAL_SCREEN_DPI);
      s = (dpi > 0) ? dpi / 96.0 : 1.0;
   }
   g_ds = MathMax(0.75, MathMin(3.0, s));
}
int    DbS(double v) { return (int)MathRound(v * g_ds); }

// alpha-blend one pixel (straight ARGB) with coverage 0..1
void DbBlend(int x, int y, uint c, double cov)
{
   if(cov <= 0.0 || x < 0 || y < 0 || x >= g_dashW || y >= g_dashH) return;
   if(cov > 1.0) cov = 1.0;
   double sa = ((c >> 24) & 0xFF) / 255.0 * cov;
   if(sa >= 0.999) { g_cv.PixelSet(x, y, c | 0xFF000000); return; }
   uint   d  = g_cv.PixelGet(x, y);
   double da = ((d >> 24) & 0xFF) / 255.0;
   double oa = sa + da * (1.0 - sa);
   if(oa <= 0.0) return;
   double k  = da * (1.0 - sa);
   int r = (int)MathRound((((c >> 16) & 0xFF) * sa + ((d >> 16) & 0xFF) * k) / oa);
   int g = (int)MathRound((((c >> 8)  & 0xFF) * sa + ((d >> 8)  & 0xFF) * k) / oa);
   int b = (int)MathRound((( c        & 0xFF) * sa + ( d        & 0xFF) * k) / oa);
   int a = (int)MathRound(oa * 255.0);
   if(r > 255) r = 255;
   if(g > 255) g = 255;
   if(b > 255) b = 255;
   if(a > 255) a = 255;
   g_cv.PixelSet(x, y, ((uint)a << 24) | ((uint)r << 16) | ((uint)g << 8) | (uint)b);
}

// anti-aliased filled rounded rectangle in PIXELS
void DbRoundPx(int x, int y, int w, int h, double r, uint c)
{
   if(w <= 0 || h <= 0) return;
   double rmax = MathMin(w, h) / 2.0;
   if(r > rmax) r = rmax;
   if(r < 0.5) { g_cv.FillRectangle(x, y, x + w - 1, y + h - 1, c); return; }
   int ri = (int)MathCeil(r);
   if(w - 2 * ri > 0) g_cv.FillRectangle(x + ri, y, x + w - 1 - ri, y + h - 1, c);
   if(h - 2 * ri > 0)
   {
      g_cv.FillRectangle(x, y + ri, x + ri - 1, y + h - 1 - ri, c);
      g_cv.FillRectangle(x + w - ri, y + ri, x + w - 1, y + h - 1 - ri, c);
   }
   for(int yy = 0; yy < h; yy++)
   {
      if(yy >= ri && yy < h - ri) continue;
      for(int xx = 0; xx < w; xx++)
      {
         if(xx >= ri && xx < w - ri) continue;
         double pcx = xx + 0.5, pcy = yy + 0.5;
         double cx  = (pcx < r) ? r : ((pcx > w - r) ? w - r : pcx);
         double cy  = (pcy < r) ? r : ((pcy > h - r) ? h - r : pcy);
         double dx  = pcx - cx, dy = pcy - cy;
         double dd  = MathSqrt(dx * dx + dy * dy);
         DbBlend(x + xx, y + yy, c, r - dd + 0.5);
      }
   }
}

// anti-aliased filled circle in PIXELS (float centre / radius)
void DbCirclePx(double cx, double cy, double r, uint c)
{
   int x0 = (int)MathFloor(cx - r - 1), x1 = (int)MathCeil(cx + r + 1);
   int y0 = (int)MathFloor(cy - r - 1), y1 = (int)MathCeil(cy + r + 1);
   for(int yy = y0; yy <= y1; yy++)
      for(int xx = x0; xx <= x1; xx++)
      {
         double dx = xx + 0.5 - cx, dy = yy + 0.5 - cy;
         DbBlend(xx, yy, c, r - MathSqrt(dx * dx + dy * dy) + 0.5);
      }
}

// logical-unit wrappers
void DbFillRound(int x, int y, int w, int h, int r, uint c)
{
   int px = DbS(x), py = DbS(y);
   DbRoundPx(px, py, DbS(x + w) - px, DbS(y + h) - py, r * g_ds, c);
}

void DbRect(int x1, int y1, int x2, int y2, uint c)          // inclusive logical corners
{
   int px1 = DbS(x1), py1 = DbS(y1), px2 = DbS(x2 + 1) - 1, py2 = DbS(y2 + 1) - 1;
   if(px2 < px1) px2 = px1;
   if(py2 < py1) py2 = py1;
   g_cv.FillRectangle(px1, py1, px2, py2, c);
}

void DbDot(int x, int y, double r, color c)                  // centred on logical pixel (x, y)
{
   DbCirclePx((x + 0.5) * g_ds, (y + 0.5) * g_ds, r * g_ds, DbA(c));
}

void DbCard(int x, int y, int w, int h, int r, color bg, color border)
{
   int px = DbS(x), py = DbS(y), pw = DbS(x + w) - px, ph = DbS(y + h) - py;
   int bw = MathMax(1, (int)MathRound(g_ds));
   double rr = r * g_ds;
   DbRoundPx(px, py, pw, ph, rr, DbA(border));
   DbRoundPx(px + bw, py + bw, pw - 2 * bw, ph - 2 * bw, MathMax(0.0, rr - bw), DbA(bg));
}

void DbText(int x, int y, string s, color c, string font, int size, uint weight, uint align)
{
   g_cv.FontSet(font, MathMax(6, DbS(size)), weight);
   g_cv.TextOut(DbS(x), DbS(y), s, DbA(c), align);
}

int DbTextW(string s, string font, int size, uint weight)    // width in LOGICAL units
{
   g_cv.FontSet(font, MathMax(6, DbS(size)), weight);
   return (int)MathCeil(g_cv.TextWidth(s) / g_ds);
}

// 12,345.67 style
string DbNum(double v, int dg = 2)
{
   string s   = DoubleToString(MathAbs(v), dg);
   int    dot = StringFind(s, ".");
   string ip  = (dot >= 0) ? StringSubstr(s, 0, dot) : s;
   string fp  = (dot >= 0) ? StringSubstr(s, dot) : "";
   string out = "";
   int    n   = StringLen(ip);
   for(int i = 0; i < n; i++)
   {
      out += StringSubstr(ip, i, 1);
      int left = n - 1 - i;
      if(left > 0 && left % 3 == 0) out += ",";
   }
   return ((v < 0.0) ? "-" : "") + out + fp;
}

string DbSigned(double v) { return ((v > 0.0) ? "+" : "") + DbNum(v); }

int DbPillW(string txt, int size) { return DbTextW(txt, "Segoe UI", size, FW_SEMIBOLD) + 24; }

// pill centred vertically on yMid; returns its width
int DbPill(int x, int yMid, string txt, color fg, color bg, color bd, int size)
{
   int w = DbPillW(txt, size);
   int h = size + 9;
   int y = yMid - h / 2;
   DbCard(x, y, w, h, h / 2, bg, bd);
   DbDot(x + 10, yMid, 3.0, fg);
   DbText(x + 17, yMid, txt, fg, "Segoe UI", size, FW_SEMIBOLD, TA_LEFT | TA_VCENTER);
   return w;
}

void DbBar(int x, int y, int w, int h, double frac, color fill)
{
   DbCard(x, y, w, h, h / 2, DB_TRACK, DB_CBRD);
   if(frac < 0.0) frac = 0.0;
   if(frac > 1.0) frac = 1.0;
   int px = DbS(x), py = DbS(y), pw = DbS(x + w) - px, ph = DbS(y + h) - py;
   int bw = MathMax(1, (int)MathRound(g_ds));
   int fw = (int)MathRound((pw - 2 * bw) * frac);
   if(fw <= 0) return;
   DbRoundPx(px + bw, py + bw, fw, ph - 2 * bw, (ph - 2 * bw) / 2.0, DbA(fill));
}

void DbButton(int x, int y, bool plus)
{
   DbCard(x, y, 28, 28, 8, DB_HEAD, C'40,49,66');
   uint c = DbA(DB_TXT2);
   DbRect(x + 9, y + 13, x + 18, y + 14, c);
   if(plus) DbRect(x + 13, y + 9, x + 14, y + 18, c);
   g_btnX = DbS(x); g_btnY = DbS(y);                          // stored in PIXELS for the click test
}

void DbStatusStyle(EStratStatus st, color &fg, color &bg, color &bd, string &lab)
{
   switch(st)
   {
      case STAT_ACTIVE:     fg = InpDashAccent; bg = C'15,42,39';  bd = C'29,74,68';  lab = "IN TRADE";   return;
      case STAT_MONITORING: fg = DB_BLU;        bg = C'19,36,61';  bd = C'30,58,97';  lab = "MONITORING"; return;
      case STAT_SIGNAL:     fg = DB_AMB;        bg = C'46,36,16';  bd = C'74,58,22';  lab = "SIGNAL";     return;
      case STAT_COOLDOWN:   fg = DB_AMB;        bg = C'46,36,16';  bd = C'74,58,22';  lab = "COOLDOWN";   return;
      case STAT_BLOCKED:    fg = DB_RED;        bg = C'50,20,22';  bd = C'90,32,36';  lab = "BLOCKED";    return;
      case STAT_ERROR:      fg = DB_RED;        bg = C'50,20,22';  bd = C'90,32,36';  lab = "ERROR";      return;
      case STAT_DISABLED:   fg = DB_MUT;        bg = C'26,31,41';  bd = C'38,45,58';  lab = "OFF";        return;
   }
   fg = DB_TXT2; bg = C'34,42,56'; bd = C'46,55,71'; lab = "WAITING";
}

string DbPretty(string n)
{
   if(n == "VaultBrk")  return "VaultBreak";
   if(n == "6J_Gold")   return "Range6J Gold";
   if(n == "ATRCandle") return "ATR Candle";
   if(n == "LiqHunter") return "Liquidity Hunter";
   return n;
}

void DbRow(int x0, int w, int y, CStratBase &s)
{
   bool en = s.IsEnabled();
   DbRect(x0 + 1, y, x0 + w - 2, y, DbA(DB_LINE));
   int mid = y + 15;
   DbText(x0 + 12, mid, DbPretty(s.Name()), en ? DB_TXT : DB_DIM, "Segoe UI", 13, 0, TA_LEFT | TA_VCENTER);
   string wt = en ? StringFormat("x%.1f", RiskMult(s.Name())) : "-";
   DbText(x0 + 176, mid, wt, DB_MUT, "Consolas", 12, 0, TA_RIGHT | TA_VCENTER);
   color fg, bg, bd; string lab;
   DbStatusStyle(s.Status(), fg, bg, bd, lab);
   DbPill(x0 + 188, mid, lab, fg, bg, bd, 10);
   double pl = s.OpenPL();
   color  pc = (pl > 0.0) ? DB_GRN : ((pl < 0.0) ? DB_RED : (en ? DB_TXT2 : DB_DIM));
   DbText(x0 + w - 12, mid, DbSigned(pl), pc, "Consolas", 12, 0, TA_RIGHT | TA_VCENTER);
}

int DbGroup(int x0, int w, int y, string title, string syms, CStratBase &a, CStratBase &b, CStratBase &c,
            CStratBase &d, CStratBase &e, int rows)
{
   int h = 28 + rows * 30;
   DbCard(x0, y, w, h, 10, DB_CARD, DB_CBRD);
   DbFillRound(x0 + 1, y + 1, w - 2, 27, 9, DbA(DB_HEAD));
   DbRect(x0 + 1, y + 14, x0 + w - 2, y + 27, DbA(DB_HEAD));
   DbText(x0 + 12, y + 14, title, DB_TXT, "Segoe UI", 12, FW_SEMIBOLD, TA_LEFT | TA_VCENTER);
   DbText(x0 + w - 12, y + 14, syms, DB_MUT, "Consolas", 11, 0, TA_RIGHT | TA_VCENTER);
   int yy = y + 28;
   if(rows > 0) { DbRow(x0, w, yy, a); yy += 30; }
   if(rows > 1) { DbRow(x0, w, yy, b); yy += 30; }
   if(rows > 2) { DbRow(x0, w, yy, c); yy += 30; }
   if(rows > 3) { DbRow(x0, w, yy, d); yy += 30; }
   if(rows > 4) { DbRow(x0, w, yy, e); yy += 30; }
   return h;
}

bool DashEnsure(int lw, int lh)                                // logical size in, pixels on the chart
{
   if(!g_cvOK) DbInitScale();
   int w = DbS(lw), h = DbS(lh);
   if(!g_cvOK)
   {
      if(!g_cv.CreateBitmapLabel(DASH_NAME, 0, 0, w, h, COLOR_FORMAT_ARGB_NORMALIZE))
      {
         Print("Dashboard: canvas could not be created (", GetLastError(), ").");
         return false;
      }
      ENUM_ANCHOR_POINT an = ANCHOR_LEFT_UPPER;
      if(InpDashCorner == CORNER_RIGHT_UPPER)      an = ANCHOR_RIGHT_UPPER;
      else if(InpDashCorner == CORNER_LEFT_LOWER)  an = ANCHOR_LEFT_LOWER;
      else if(InpDashCorner == CORNER_RIGHT_LOWER) an = ANCHOR_RIGHT_LOWER;
      ObjectSetInteger(0, DASH_NAME, OBJPROP_CORNER,     InpDashCorner);
      ObjectSetInteger(0, DASH_NAME, OBJPROP_ANCHOR,     an);
      ObjectSetInteger(0, DASH_NAME, OBJPROP_XDISTANCE,  InpDashX);
      ObjectSetInteger(0, DASH_NAME, OBJPROP_YDISTANCE,  InpDashY);
      ObjectSetInteger(0, DASH_NAME, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, DASH_NAME, OBJPROP_HIDDEN,     true);
      ObjectSetInteger(0, DASH_NAME, OBJPROP_BACK,       false);
      ObjectSetInteger(0, DASH_NAME, OBJPROP_ZORDER,     100);
      g_cvOK = true; g_dashW = w; g_dashH = h;
      return true;
   }
   if(w != g_dashW || h != g_dashH)
   {
      if(!g_cv.Resize(w, h)) return false;
      ObjectSetInteger(0, DASH_NAME, OBJPROP_XSIZE, w);
      ObjectSetInteger(0, DASH_NAME, OBJPROP_YSIZE, h);
      g_dashW = w; g_dashH = h;
   }
   return true;
}

void DashDestroy()
{
   if(g_cvOK) { g_cv.Destroy(); g_cvOK = false; }
   g_dashW = 0; g_dashH = 0;
}

string DbRiskText(double eq)
{
   string cur = AccountInfoString(ACCOUNT_CURRENCY);
   if(InpRiskMode == RISK_FIXED_LOT)    return StringFormat("fixed %.2f lots", InpFixedLot);
   if(InpRiskMode == RISK_FIXED_DOLLAR) return "fixed " + DbNum(InpFixedDollarRisk, 0) + " " + cur;
   return StringFormat("%.2f%% equity", InpRiskPercent) + "  ~" + DbNum(eq * InpRiskPercent / 100.0, 0) + " " + cur;
}

void DbAddSpread(string sym, string &list)
{
   if(sym == "" || StringFind(list, sym) >= 0) return;
   long sp = SymbolInfoInteger(sym, SYMBOL_SPREAD);
   if(sp > InpMaxSpreadPts) list += (list == "" ? "" : ", ") + sym;
}

void UpdateDashboard()
{
   if(!g_dashOn) return;
   datetime nowL = TimeLocal();
   if(nowL == g_dashLast) return;              // at most one redraw per second
   g_dashLast = nowL;

   double eq      = AccountInfoDouble(ACCOUNT_EQUITY);
   double eqd     = MathMax(eq, 1.0);
   double dayPL   = eq - g_dayStartEquity;
   double dayPct  = (g_dayStartEquity > 0.0) ? dayPL / g_dayStartEquity * 100.0 : 0.0;
   string cur     = AccountInfoString(ACCOUNT_CURRENCY);
   double orPct   = OpenRiskMoney() / eqd * 100.0;
   double cap     = InpMaxOpenRiskPct;
   bool   locked  = (g_pfLocked || g_dailyLocked);

   // strategy counts
   int on = 0, inTrade = 0, off = 0, entries = 0;
   CStratBase *all[13];
   all[0] = GetPointer(g_vb);  all[1] = GetPointer(g_no);  all[2]  = GetPointer(g_lh); all[3]  = GetPointer(g_gs);
   all[4] = GetPointer(g_ib1); all[5] = GetPointer(g_ib2); all[6]  = GetPointer(g_rj); all[7]  = GetPointer(g_nm);
   all[8] = GetPointer(g_rb);  all[9] = GetPointer(g_dc);  all[10] = GetPointer(g_ac); all[11] = GetPointer(g_rg);
   all[12] = GetPointer(g_rn);
   string spreadHigh = "";
   for(int i = 0; i < 13; i++)
   {
      if(all[i].IsEnabled()) { on++; if(InpUseSpreadFilter && i != 2) DbAddSpread(all[i].Sym(), spreadHigh); }   // LH: no spread filter
      else off++;
      if(all[i].Status() == STAT_ACTIVE) inTrade++;
      entries += all[i].EntriesToday();
   }

   // overall status
   string stTxt = "TRADING"; color stFg = InpDashAccent, stBg = C'15,42,39', stBd = C'29,74,68';
   bool fcWin = InpFC_Enable && ((InpFC_Gold && FC_InWindow(InpGS_Symbol)) || (InpFC_Index && FC_InWindow(g_sym)));
   if(locked)            { stTxt = "LOCKED";    stFg = DB_RED; stBg = C'50,20,22'; stBd = C'90,32,36'; }
   else if(!InpEnableEA) { stTxt = "PAUSED";    stFg = DB_AMB; stBg = C'46,36,16'; stBd = C'74,58,22'; }
   else if(fcWin)        { stTxt = "FRI CLOSE"; stFg = DB_AMB; stBg = C'46,36,16'; stBd = C'74,58,22'; }

   int W = DASH_W;

   //------------------------------------------------ minimised bar
   if(g_dashMin)
   {
      int H = 64;
      if(!DashEnsure(W, H)) return;
      g_cv.Erase(0);
      DbCard(0, 0, W, H, 14, DB_BG, DB_BORD);
      DbDot(20, 32, 5.0, stFg);
      DbText(34, 12, DbNum(eq) + " " + cur, DB_TXT, "Consolas", 16, FW_BOLD, TA_LEFT | TA_TOP);
      DbText(34, 36, "Today " + DbSigned(dayPL) + "  |  " + (string)inTrade + " in trade", DB_MUT, "Consolas", 11, 0, TA_LEFT | TA_TOP);
      DbText(250, 14, StringFormat("Risk %.2f / %.2f%%", orPct, cap), DB_TXT2, "Consolas", 11, 0, TA_LEFT | TA_TOP);
      DbBar(250, 34, 110, 7, cap > 0.0 ? orPct / cap : orPct / 5.0, orPct > cap * 0.8 && cap > 0.0 ? DB_AMB : InpDashAccent);
      DbButton(W - 44, 18, true);
      g_cv.Update(true);
      return;
   }

   //------------------------------------------------ expanded panel
   int H = 852;                                   // [N8] 1.30: Nasdaq card 5 rows (+ RangeNAS), LH in the Gold card
   if(!DashEnsure(W, H)) return;
   g_cv.Erase(0);
   DbCard(0, 0, W, H, 14, DB_BG, DB_BORD);
   int x0 = 16, cw = W - 32;

   // header
   DbText(x0, 12, "SAPSAN", DB_TXT, "Segoe UI", 19, FW_BOLD, TA_LEFT | TA_TOP);
   DbText(x0, 38, "GOLD  |  NAS100  |  USDJPY  |  DAX  PORTFOLIO", DB_MUT, "Segoe UI", 11, FW_SEMIBOLD, TA_LEFT | TA_TOP);
   datetime srv = TimeCurrent();
   string fcTxt = InpFC_Enable ? "Fri close ON" : "Fri close OFF";
   DbText(x0, 56, "CT " + TimeToString(TZ_ServerToCT(srv), TIME_DATE | TIME_MINUTES) + "   Srv " + TimeToString(srv, TIME_MINUTES) + "   " + fcTxt,
          DB_MUT, "Consolas", 11, 0, TA_LEFT | TA_TOP);
   int bx = W - 16 - 28;
   DbButton(bx, 14, false);
   int pw = DbPillW(stTxt, 11);
   DbPill(bx - 8 - pw, 28, stTxt, stFg, stBg, stBd, 11);

   // KPI cards
   int y = 80, kw = (cw - 10) / 2;
   DbCard(x0, y, kw, 74, 10, DB_CARD, DB_CBRD);
   DbText(x0 + 12, y + 10, "EQUITY", DB_MUT, "Segoe UI", 11, FW_SEMIBOLD, TA_LEFT | TA_TOP);
   DbText(x0 + 12, y + 28, DbNum(eq), DB_TXT, "Consolas", 19, FW_BOLD, TA_LEFT | TA_TOP);
   string eqSub = (cur == "USC") ? ("USC  |  ~$" + DbNum(eq / 100.0)) : cur;
   DbText(x0 + 12, y + 54, eqSub, DB_MUT, "Consolas", 11, 0, TA_LEFT | TA_TOP);

   int x1 = x0 + kw + 10;
   DbCard(x1, y, kw, 74, 10, DB_CARD, DB_CBRD);
   DbText(x1 + 12, y + 10, "TODAY", DB_MUT, "Segoe UI", 11, FW_SEMIBOLD, TA_LEFT | TA_TOP);
   color dc = (dayPL > 0.0) ? DB_GRN : ((dayPL < 0.0) ? DB_RED : DB_TXT);
   DbText(x1 + 12, y + 28, DbSigned(dayPL), dc, "Consolas", 19, FW_BOLD, TA_LEFT | TA_TOP);
   DbText(x1 + 12, y + 54, StringFormat("%+.2f%%  |  %d entries", dayPct, entries), DB_MUT, "Consolas", 11, 0, TA_LEFT | TA_TOP);

   // risk card
   y = 164;
   DbCard(x0, y, cw, 124, 10, DB_CARD, DB_CBRD);
   DbText(x0 + 12, y + 12, "RISK", DB_MUT, "Segoe UI", 11, FW_SEMIBOLD, TA_LEFT | TA_TOP);
   DbText(x0 + cw - 12, y + 12, DbRiskText(eq), DB_TXT, "Consolas", 12, 0, TA_RIGHT | TA_TOP);

   DbText(x0 + 12, y + 36, "Open risk", DB_TXT2, "Segoe UI", 12, 0, TA_LEFT | TA_TOP);
   DbText(x0 + cw - 12, y + 36, cap > 0.0 ? StringFormat("%.2f%% / cap %.2f%%", orPct, cap) : StringFormat("%.2f%% / no cap", orPct),
          DB_TXT2, "Consolas", 12, 0, TA_RIGHT | TA_TOP);
   DbBar(x0 + 12, y + 54, cw - 24, 8, cap > 0.0 ? orPct / cap : orPct / 5.0, (cap > 0.0 && orPct > cap * 0.8) ? DB_AMB : InpDashAccent);

   double used = (g_dayStartEquity > 0.0) ? MathMax(0.0, (g_dayStartEquity - eq) / g_dayStartEquity * 100.0) : 0.0;
   DbText(x0 + 12, y + 70, "Daily loss used", DB_TXT2, "Segoe UI", 12, 0, TA_LEFT | TA_TOP);
   DbText(x0 + cw - 12, y + 70, InpUseDailyLossLimit ? StringFormat("%.2f%% / limit %.2f%%", used, InpDailyLossLimitPct) : StringFormat("%.2f%% / limit OFF", used),
          DB_TXT2, "Consolas", 12, 0, TA_RIGHT | TA_TOP);
   DbBar(x0 + 12, y + 88, cw - 24, 8, InpUseDailyLossLimit && InpDailyLossLimitPct > 0.0 ? used / InpDailyLossLimitPct : 0.0, DB_AMB);

   string lockTxt = g_pfLocked ? ("PROP LOCK: " + g_pfLockReason)
                  : g_dailyLocked ? ("DAILY LOCK: " + g_dailyLockReason) : "No locks active";
   color lockClr = locked ? DB_RED : InpDashAccent;
   DbDot(x0 + 16, y + 110, 4.0, lockClr);
   DbText(x0 + 26, y + 110, lockTxt, lockClr, "Segoe UI", 12, 0, TA_LEFT | TA_VCENTER);

   // strategies
   y = 300;
   DbText(x0 + 2, y, "STRATEGIES", DB_MUT, "Segoe UI", 11, FW_SEMIBOLD, TA_LEFT | TA_TOP);
   DbText(x0 + cw - 2, y, StringFormat("%d on  |  %d in trade  |  %d off", on, inTrade, off), DB_MUT, "Consolas", 11, 0, TA_RIGHT | TA_TOP);
   y = 320;
   y += DbGroup(x0, cw, y, "Gold", g_rg.Sym(), g_rg, g_dc, g_ac, g_gs, g_lh, 5) + 8;
   y += DbGroup(x0, cw, y, "Nasdaq", g_vb.Sym(), g_vb, g_no, g_ib2, g_nm, g_rn, 5) + 8;   // [N8] + RangeNAS
   y += DbGroup(x0, cw, y, "Other markets", g_rj.Sym() + " | " + g_ib1.Sym() + " | " + g_rb.Sym(), g_rj, g_ib1, g_rb, g_rb, g_rb, 3);

   // footer
   y += 12;
   DbRect(x0, y, x0 + cw - 1, y, DbA(DB_BORD));
   string spTxt = !InpUseSpreadFilter ? "Spread filter OFF" : (spreadHigh == "" ? "Spreads OK" : "Spread high: " + spreadHigh);
   DbText(x0, y + 10, spTxt, spreadHigh == "" ? DB_MUT : DB_AMB, "Consolas", 11, 0, TA_LEFT | TA_TOP);
   DbText(x0 + cw, y + 10, "Updated " + TimeToString(nowL, TIME_SECONDS), DB_MUT, "Consolas", 11, 0, TA_RIGHT | TA_TOP);

   g_cv.Update(true);
}

void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
{
   if(!g_dashOn || !g_cvOK) return;
   if(id != CHARTEVENT_OBJECT_CLICK || sparam != DASH_NAME) return;
   int cw = (int)ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
   int ch = (int)ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS, 0);
   int ox = InpDashX, oy = InpDashY;
   if(InpDashCorner == CORNER_RIGHT_UPPER || InpDashCorner == CORNER_RIGHT_LOWER) ox = cw - InpDashX - g_dashW;
   if(InpDashCorner == CORNER_LEFT_LOWER  || InpDashCorner == CORNER_RIGHT_LOWER) oy = ch - InpDashY - g_dashH;
   int lx = (int)lparam - ox, ly = (int)dparam - oy;
   int bs = DbS(28), pad = DbS(4);
   if(lx >= g_btnX - pad && lx <= g_btnX + bs + pad && ly >= g_btnY - pad && ly <= g_btnY + bs + pad)
   {
      g_dashMin  = !g_dashMin;
      g_dashLast = 0;
      UpdateDashboard();
      ChartRedraw(0);
   }
}

//====================================================================
//  ORCHESTRATION
//====================================================================
void ProcessAll()
{
   if(g_busy) return;

   // [P6] Collapse repeat ticks inside the same server second. A new bar
   // on any watched timeframe always gets through.
   datetime now = TimeCurrent();
   datetime bVB = InpVB_Enable ? iTime(g_sym, InpVB_Timeframe, 0) : 0;
   datetime bNO = InpNO_Enable ? iTime(g_sym, InpNO_Timeframe, 0) : 0;
   datetime bGS = InpGS_Enable ? iTime(InpGS_Symbol, InpGS_Timeframe, 0) : 0;

   bool newBarAny = (bVB != g_stampVB) || (bNO != g_stampNO) || (bGS != g_stampGS);
   if(!newBarAny && now == g_lastPassSecond) return;

   g_stampVB = bVB; g_stampNO = bNO; g_stampGS = bGS;
   g_lastPassSecond = now;

   g_busy = true;

   UpdateDayState();
   CheckDailyLimits();
   CheckPropFirm();
   FC_Process();                                   // [W1] optional Friday hard close

   // Index time exits always run, even with the master switch off, so a
   // live index trade is never stranded past its exit time.
   if(PositionsTotal() > 0) { g_vb.ManageExits(); g_no.ManageExits(); }
   g_nm.Manage();                                  // [N3] NasMom trailing stop (runs with the master switch off too)
   g_dc.Manage();                                  // [N5] Donchian trailing stop
   g_lh.Manage();                                  // [L1] Liquidity Hunter expiry, SL/TP care, trailing, salvage, BE, cap (runs with the master switch off too)

   if(InpEnableEA)
   {
      g_vb.Process();
      g_no.Process();
      g_gs.Process();
      g_ib1.Process();
      g_ib2.Process();
      g_nm.Process();
      g_dc.Process();
      g_ac.Process();
      g_lh.Process();
   }
   g_rb.Process();          // runs with the master switch off too, so its 18:00 close always happens
   g_rn.Process();          // [N8] same for RangeNAS
   g_rj.Process();          // runs with the master switch off too, so its 12:00 CT close always happens
   g_rg.Process();          // [v4.42] gold 6J, same

   if(g_dashOn) UpdateDashboard();

   g_busy = false;
}

int OnInit()
{
   ChartSetInteger(0, CHART_SHOW_GRID, false);

   g_sym = _Symbol;
   if(!SymbolSelect(g_sym, true)) { Print("FATAL: could not select the chart symbol."); return INIT_FAILED; }

   if(!ParseHHMM(InpAnchor, g_anchorMin) || !ParseHHMM(InpSessStart, g_sessStartMin) || !ParseHHMM(InpSessEnd, g_sessEndMin))
   { Print("FATAL: a shared time input is not valid HH:MM."); return INIT_PARAMETERS_INCORRECT; }
   if(g_sessEndMin <= g_sessStartMin)
   { Print("FATAL: the ATR session end must be after its start."); return INIT_PARAMETERS_INCORRECT; }

   g_sessTF = PickSessionTF(g_sessStartMin, g_sessEndMin);
   g_dashOn = InpShowDash && (!(bool)MQLInfoInteger(MQL_TESTER) || (bool)MQLInfoInteger(MQL_VISUAL_MODE));
   g_dashMin = InpDashStartMin;

   InitPersistentState();

   if(!g_vb.Init()) { Print("FATAL: VaultBreak init failed."); return INIT_PARAMETERS_INCORRECT; }
   if(!g_no.Init()) { Print("FATAL: NightORB init failed.");   return INIT_PARAMETERS_INCORRECT; }
   if(!g_gs.Init()) { Print("FATAL: GoldSpring init failed."); return INIT_PARAMETERS_INCORRECT; }
   if(!g_ib1.Init(InpIB_Symbol1, "IBS " + InpIB_Symbol1)) { Print("FATAL: IBS (symbol 1) init failed."); return INIT_PARAMETERS_INCORRECT; }
   if(!g_ib2.Init(InpIB_Symbol2, "IBS " + InpIB_Symbol2)) { Print("FATAL: IBS (symbol 2) init failed."); return INIT_PARAMETERS_INCORRECT; }
   if(InpIB_Enable && InpIB_Symbol1 != "" && InpIB_Symbol1 == InpIB_Symbol2)
   { Print("FATAL: IBS symbol 1 and symbol 2 are the same."); return INIT_PARAMETERS_INCORRECT; }
   if(!g_rj.Init(InpRJ_Symbol, InpRJ_Magic, "RJ_v4", "Range6J", InpRJ_Enable, InpRJ_RangeStart, InpRJ_RangeEnd, InpRJ_OffsetPts, false))
   { Print("FATAL: Range6J USDJPY init failed."); return INIT_PARAMETERS_INCORRECT; }
   if(!g_rg.Init(InpRG_Symbol, InpRG_Magic, "RG_v4", "6J_Gold", InpRG_Enable, InpRG_RangeStart, InpRG_RangeEnd, InpRG_OffsetPts, true))
   { Print("FATAL: Range6J GOLD init failed."); return INIT_PARAMETERS_INCORRECT; }
   if(InpRJ_Enable && InpRG_Enable && InpRJ_Symbol == InpRG_Symbol)
   { Print("FATAL: Range6J USDJPY and GOLD use the same symbol."); return INIT_PARAMETERS_INCORRECT; }
   if(InpRJ_Magic == InpRG_Magic)
   { Print("FATAL: Range6J USDJPY and GOLD need different magic numbers."); return INIT_PARAMETERS_INCORRECT; }
   if(!g_nm.Init()) { Print("FATAL: NasMom init failed."); return INIT_PARAMETERS_INCORRECT; }
   if(!g_rb.Init(InpRB_Symbol, "DE40,GER40,DAX40,GER30,DE30,DAX,GERMANY40", InpRB_Magic, "RB_v4", "RangeDE40", InpRB_Enable,
                 InpRB_RangeStart, InpRB_RangeEnd, InpRB_CloseTime, InpRB_OffsetPts, InpRB_MarketIfBeyond, false, 0.0, DIR_BOTH))
   { Print("FATAL: RangeDE40 init failed."); return INIT_PARAMETERS_INCORRECT; }
   if(!g_rn.Init(InpRN_Symbol, "NAS100,USTEC,US100,NAS100.x,USTEC.x,US100.cash,NAS100.cash,USTECH", InpRN_Magic, "RN_v1", "RangeNAS", InpRN_Enable,
                 InpRN_RangeStart, InpRN_RangeEnd, InpRN_CloseTime, InpRN_OffsetPts, InpRN_MarketIfBeyond, InpRN_SLMid, InpRN_TP_RR, InpRN_Dir))
   { Print("FATAL: RangeNAS init failed."); return INIT_PARAMETERS_INCORRECT; }
   if(InpRN_Magic == InpRB_Magic) { Print("FATAL: RangeNAS and RangeDE40 need different magic numbers."); return INIT_PARAMETERS_INCORRECT; }
   if(!g_dc.Init()) { Print("FATAL: Donchian init failed."); return INIT_PARAMETERS_INCORRECT; }
   if(!g_ac.Init()) { Print("FATAL: ATRCandle init failed."); return INIT_PARAMETERS_INCORRECT; }
   if(!g_lh.Init()) { Print("FATAL: Liquidity Hunter init failed."); return INIT_PARAMETERS_INCORRECT; }
   {
      long others[11] = {0};
      others[0] = InpVB_Magic; others[1] = InpNO_Magic; others[2] = InpGS_Magic; others[3] = InpIB_Magic; others[4] = InpRJ_Magic;
      others[5] = InpRG_Magic; others[6] = InpNM_Magic; others[7] = InpRB_Magic; others[8] = InpDC_Magic; others[9] = InpAC_Magic; others[10] = InpRN_Magic;
      for(int i = 0; i < 11; i++)
         if(others[i] > InpLH_Magic && others[i] <= InpLH_Magic + 9)
         { Print("FATAL: a Liquidity Hunter magic number (InpLH_Magic + 1..9) is used by another strategy."); return INIT_PARAMETERS_INCORRECT; }
   }

   // [W1] Friday hard close
   if(InpFC_Enable)
   {
      if(InpFC_MinutesBefore < 1 || InpFC_MinutesBefore > 600)
      { Print("FATAL: InpFC_MinutesBefore must be between 1 and 600."); return INIT_PARAMETERS_INCORRECT; }
      int mm;
      if(ParseHHMM(InpFC_ManualClose, mm)) g_fcManualSecs = mm * 60;
      else if(InpFC_CloseSource == FC_SRC_MANUAL)
      { Print("FATAL: InpFC_ManualClose is not valid HH:MM."); return INIT_PARAMETERS_INCORRECT; }

      if(InpFC_Index && (InpVB_Enable || InpNO_Enable)) g_fcCloseIdx = FC_ResolveClose(g_sym, g_fcSrcIdx);
      if(InpFC_Gold && InpGS_Enable) g_fcCloseGS = FC_ResolveClose(InpGS_Symbol, g_fcSrcGS);

      if(InpFC_Index && (InpVB_Enable || InpNO_Enable))
      {
         if(g_fcCloseIdx <= 0) { PrintFormat("FATAL: no Friday close time for %s. Set InpFC_ManualClose.", g_sym); return INIT_PARAMETERS_INCORRECT; }
         PrintFormat("[FridayClose] %s: market closes Fri %s server (%s) -> flat at %s",
                     g_sym, FC_SecsText(g_fcCloseIdx), g_fcSrcIdx, FC_SecsText(g_fcCloseIdx - InpFC_MinutesBefore * 60));
      }
      if(InpFC_Gold && InpGS_Enable)
      {
         if(g_fcCloseGS <= 0) { PrintFormat("FATAL: no Friday close time for %s. Set InpFC_ManualClose.", InpGS_Symbol); return INIT_PARAMETERS_INCORRECT; }
         PrintFormat("[FridayClose] %s (GoldSpring): market closes Fri %s server (%s) -> flat at %s",
                     InpGS_Symbol, FC_SecsText(g_fcCloseGS), g_fcSrcGS, FC_SecsText(g_fcCloseGS - InpFC_MinutesBefore * 60));
      }
   }

   UpdateDayState();

   if(InpTZSelfCheck && !TZ_Verify() && InpTZFailOnBadTZ)
   {
      Print("FATAL: time-zone verification failed. Fix InpTZServerUTC / InpTZMode, or set InpTZFailOnBadTZ=false "
            "to override (not recommended - every index session boundary would be shifted).");
      return INIT_PARAMETERS_INCORRECT;
   }

   if((ENUM_ACCOUNT_MARGIN_MODE)AccountInfoInteger(ACCOUNT_MARGIN_MODE) == ACCOUNT_MARGIN_MODE_RETAIL_NETTING)
      Print("WARNING: NETTING account. The gold strategies (Range6J Gold, Donchian, ATRCandle, GoldSpring, Liquidity "
            "Hunter) share a symbol, so their positions will merge into one net position and each will see a distorted "
            "view of its own exposure. Use a HEDGING account.");

   // Tester sanity warning: strategies on a non-chart symbol are driven by
   // the wrong tick stream.
   if((bool)MQLInfoInteger(MQL_TESTER))
   {
      bool indexOn = InpVB_Enable || InpNO_Enable;
      bool goldOn  = InpGS_Enable || InpLH_Enable;
      bool goldIsChart = (InpGS_Symbol == g_sym || InpLH_Symbol == g_sym);
      if(indexOn && goldOn && !goldIsChart)
         Print("*** TESTER NOTE *** Strategies on other symbols than the chart are checked on the chart symbol's "
               "ticks. Their own stops/targets are still filled on their own prices. Use a chart symbol that trades "
               "almost 24h (USTEC) so nothing waits long for a tick.");
   }

   g_lh.Report();
   PrintFormat("SAPSAN 1.20 | Range6J USDJPY=%s (%s, %d-%d, x%.2f) | Range6J GOLD=%s (%s, %d-%d, x%.2f) | close %d, Friday %d, max late %d min",
               InpRJ_Enable ? "on" : "off", InpRJ_Symbol, InpRJ_RangeStart, InpRJ_RangeEnd, InpRJ_RiskMult,
               InpRG_Enable ? "on" : "off", InpRG_Symbol, InpRG_RangeStart, InpRG_RangeEnd, InpRG_RiskMult,
               InpRJ_CloseMin, InpRJ_FriCloseMin, InpRJ_MaxLateMin);
   PrintFormat("SAPSAN 1.30 | RangeNAS=%s (%s, %s-%s, close %s, SL %s, TP %.2fR, dir %d, x%.2f)",
               InpRN_Enable ? "on" : "off", g_rn.Sym(), InpRN_RangeStart, InpRN_RangeEnd, InpRN_CloseTime,
               InpRN_SLMid ? "middle" : "opposite side", InpRN_TP_RR, (int)InpRN_Dir, InpRN_RiskMult);
   PrintFormat("v4.40 | RangeDE40=%s (%s, x%.2f) | Donchian=%s (%s, x%.2f) | ATRCandle=%s (%s, x%.2f, max %d open)",
               InpRB_Enable ? "on" : "off", InpRB_Symbol, InpRB_RiskMult, InpDC_Enable ? "on" : "off", InpDC_Symbol, InpDC_RiskMult,
               InpAC_Enable ? "on" : "off", InpAC_Symbol, InpAC_RiskMult, InpAC_MaxOpen);
   PrintFormat("v4.30 | NasMom=%s (%s, dir %d, trail mode %d, start %.2fR, x%.2f risk)", InpNM_Enable ? "on" : "off", InpNM_Symbol,
               (int)InpNM_Dir, (int)InpNM_TrailMode, InpNM_TrailStartR, InpNM_RiskMult);
   PrintFormat("v4.20 extra | IBS=%s (%s, %s) | Range6J=%s (%s) | risk caps: per trade %.2f%%, open %.2f%% | multipliers VB %.2f NO %.2f GS %.2f IBS %.2f 6J %.2f",
               InpIB_Enable ? "on" : "off", InpIB_Symbol1, InpIB_Symbol2, InpRJ_Enable ? "on" : "off", InpRJ_Symbol,
               InpMaxRiskTradePct, InpMaxOpenRiskPct, InpVB_RiskMult, InpNO_RiskMult, InpGS_RiskMult,
               InpIB_RiskMult, InpRJ_RiskMult);
   PrintFormat("SAPSAN 1.20 | index on %s: VB=%s NO=%s | gold: GS=%s(%s) LH=%s(%s) | session ATR from %s | dash %s",
               g_sym, InpVB_Enable ? "on" : "off", InpNO_Enable ? "on" : "off",
               InpGS_Symbol, InpGS_Enable ? "on" : "off",
               InpLH_Symbol, InpLH_Enable ? "on" : "off",
               EnumToString(g_sessTF), g_dashOn ? "on" : "off (tester)");
   PrintFormat("Risk: %s | anchor %s CT | ATR session %s-%s CT (Wilder %d, SMA %d) | GoldSpring ref %d bar(s), expiry %d, max pending %d",
               InpRiskMode == RISK_FIXED_LOT ? StringFormat("%.2f lots", InpFixedLot)
               : (InpRiskMode == RISK_FIXED_DOLLAR ? StringFormat("$%.0f per trade", InpFixedDollarRisk)
                                                   : StringFormat("%.2f%% of equity", InpRiskPercent)),
               InpAnchor, InpSessStart, InpSessEnd, InpATRPeriod, InpATRSMA,
               MathMax(1, InpGS_RefBars), InpGS_ExpiryBars, InpGS_MaxPending);

   bool isTester = (bool)MQLInfoInteger(MQL_TESTER);
   if(InpTimerSeconds > 0 && !isTester) EventSetTimer(InpTimerSeconds);
   else if(InpFC_Enable)
   {
      // [W1] The EA only receives ticks for the CHART symbol. If that symbol
      // closes before gold on Friday (e.g. USTEC chart), the gold close
      // would never fire. This timer runs ONLY the Friday close, so the
      // strategies themselves behave exactly as they do with it switched off.
      g_timerFCOnly = true;
      EventSetTimer(isTester ? 60 : 30);
   }
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   g_vb.Deinit(); g_no.Deinit(); g_gs.Deinit(); g_lh.Deinit();
   g_ib1.Release(); g_ib2.Release(); g_rj.Deinit(); g_rg.Deinit(); g_nm.Release();
   g_rb.Deinit(); g_rn.Deinit(); g_dc.Deinit(); g_ac.Deinit();
   DashDestroy();
   ObjectsDeleteAll(0, "DB_");
}

void OnTick()  { ProcessAll(); }

// [N2] Range6J OCO: as soon as one side fills, delete the other side
void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &request, const MqlTradeResult &result)
{
   if((!InpRJ_Enable && !InpRG_Enable && !InpRB_Enable && !InpRN_Enable && !InpLH_Enable) || trans.type != TRADE_TRANSACTION_DEAL_ADD) return;
   if(!HistoryDealSelect(trans.deal)) return;
   if(HistoryDealGetInteger(trans.deal, DEAL_ENTRY) != DEAL_ENTRY_IN) return;
   long mg = HistoryDealGetInteger(trans.deal, DEAL_MAGIC);
   bool isBuy = (HistoryDealGetInteger(trans.deal, DEAL_TYPE) == DEAL_TYPE_BUY);
   if(mg > InpLH_Magic && mg <= InpLH_Magic + 9) g_lh.OnFill();       // [L1] counts LH fills for the dashboard
   else if(mg == InpRJ_Magic) g_rj.OnFill(isBuy);
   else if(mg == InpRG_Magic) g_rg.OnFill(isBuy);
   else if(mg == InpRB_Magic) g_rb.OnFill(isBuy);
   else if(mg == InpRN_Magic) g_rn.OnFill(isBuy);
}
void OnTimer()
{
   if(g_timerFCOnly) { if(!g_busy) { g_busy = true; FC_Process(); g_busy = false; } return; }
   ProcessAll();
}
//+------------------------------------------------------------------+
