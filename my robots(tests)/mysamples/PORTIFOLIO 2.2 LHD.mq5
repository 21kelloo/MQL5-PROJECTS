//+------------------------------------------------------------------+
//|                                                   Portfolio_EA.mq5 |
//|   Multi-strategy portfolio EA (v2.12)                             |
//|                                                                    |
//|   CHANGES v2.17:                                                   |
//|     - NEW: margin-aware lot sizing, shared by ALL strategies. The    |
//|       core CalcLots() (used by SmashDay/GoldSpring/ORB/MR/LH) now     |
//|       checks the ASSET SPECIFICATION (contract size/margin via       |
//|       OrderCalcMargin) against ACTUAL FREE MARGIN right now, via      |
//|       ClampToAvailableMargin(). If the risk-based lot needs more      |
//|       margin than InpMarginSafetyPct (default 90%) of free margin,    |
//|       the lot size is stepped down until it fits - "not enough        |
//|       money" is now prevented before the order is sent, not just      |
//|       discovered as a broker rejection afterward. If even the         |
//|       broker minimum lot doesn't fit, the entry is blocked (logged)   |
//|       rather than sent to fail.                                       |
//|     - LH per-asset lot sizing SPLIT: InpLH_UseFixedLots (shared) is   |
//|       replaced by InpLHA_UseFixedLots / InpLHB_UseFixedLots (one      |
//|       toggle per asset). Per Elyse's request: Asset A (gold) default  |
//|       UNCHANGED at fixed lots (InpLHA_UseFixedLots=true); Asset B      |
//|       (NAS100) now DEFAULTS TO the shared, margin-aware risk sizer    |
//|       (InpLHB_UseFixedLots=false) - same InpFixedDollar/InpRiskPercent |
//|       risk amount as every other strategy, with the new margin       |
//|       clamp preventing the oversized-lot "not enough money" issue.    |
//|                                                                      |
//|   CHANGES v2.16:                                                   |
//|     - FIX: LiquidityHunter (strategies 5&6) now has its OWN lot      |
//|       sizing, independent of the shared portfolio risk sizer.        |
//|       Previously LH shared CalcLots() with SmashDay/GoldSpring/ORB   |
//|       - since LH's SL points are on a different scale than the       |
//|       other strategies, the shared risk formula could compute a lot  |
//|       size too large for available margin, producing "not enough    |
//|       money" order failures specifically on LH.                      |
//|     - NEW: InpLH_UseFixedLots (default true) + InpLHA_FixedLots /    |
//|       InpLHB_FixedLots - each LH asset gets its own fixed lot value, |
//|       set independently since gold and NAS100 (or whatever you       |
//|       configure) have very different margin/contract requirements.   |
//|       Set InpLH_UseFixedLots=false to revert to shared risk sizing.  |
//|                                                                      |
//|   CHANGES v2.15:                                                   |
//|     - NEW: comprehensive debugging system answering "why didn't a    |
//|       trade happen" and "why hasn't my stop order activated":       |
//|         * Every shared-guard block (portfolio DD-lock, spread cap,   |
//|           lot cap) now prints the SPECIFIC reason via PF_CanEnter -  |
//|           previously these failed completely silently for every     |
//|           strategy, which was very likely the actual cause of        |
//|           "trades not being placed with no visible reason".          |
//|         * Every order send (BuyStop/SellStop/Buy/Sell) across all    |
//|           six strategies now logs success (ticket) or failure        |
//|           (broker retcode + a plain-English hint - e.g. "Invalid      |
//|           stops", "Not enough money", "AutoTrading disabled").        |
//|         * Every pending-order cancellation logs WHY (Friday/Monday   |
//|           cleanup, cancel-on-retest, expiry, EA removal) - so a       |
//|           stop order that vanishes always has a paper trail.          |
//|         * A periodic heartbeat (InpDebugHeartbeatMin, default 15)     |
//|           dumps every strategy's enabled/position/pending state       |
//|           PLUS every live pending order's exact distance-to-trigger  |
//|           in points - this is the direct answer to "why hasn't my    |
//|           stop order activated": either it shows the order sitting    |
//|           there with a real remaining distance (price hasn't reached |
//|           it - not a bug), or the order is simply absent (check the  |
//|           cancellation log lines above the heartbeat for why/when).   |
//|       All of this is gated behind InpDebugMode (default ON) and       |
//|       sub-toggles (InpDebugOrderResults/InpDebugBlocks/               |
//|       InpDebugHeartbeat) so it can be silenced once you've diagnosed  |
//|       the issue, without touching any trading logic - zero behavior   |
//|       change to entries/exits/sizing, purely additive logging.        |
//|                                                                      |
//|   CHANGES v2.14:                                                   |
//|     - NEW strategies 5 & 6: LiquidityHunter weekly-accumulation      |
//|       breakout (Mon=last Friday D1 H/L, Tue-Fri=prior day D1 H/L,   |
//|       pendings held to Friday cleanup window), ported from the      |
//|       standalone LiquidityHunter_Portfolio_v6 EA. Two asset slots    |
//|       (A default XAUUSD+, B default NAS100 - the pair that tested   |
//|       cleanly uncorrelated against GoldSpring/ORB: 0.19 and -0.01    |
//|       monthly correlation respectively over the same 55-month        |
//|       window). Each asset has its own SL points (own price scale);   |
//|       Take Profit is derived per-asset as SL x a SHARED InpLH_RRR    |
//|       ratio (default 3.0) - same "same RRR, own SL/TP points"        |
//|       design as the standalone v6.                                   |
//|     - LiquidityHunter reuses the EXISTING shared portfolio           |
//|       infrastructure rather than its own risk system: CalcLots()     |
//|       (shared InpRiskMode/InpFixedDollar/InpRiskPercent),            |
//|       EntryAllowed() (shared MaxTotalLots cap + spread guard), and   |
//|       the portfolio's daily/weekly drawdown lock and profit-target   |
//|       lock-in (both equity-based, so they cover LH automatically     |
//|       with no extra wiring needed).                                  |
//|     - Regime-based trail/fixed SL pairing, optional ATR SL/TP,       |
//|       optional ATR or points trailing, and Friday cleanup all        |
//|       carried over unchanged from the standalone v6 build.           |
//|                                                                      |
//|   CHANGES v2.13:                                                   |
//|     - ORB/Fabio: two new OPTIONAL adaptive filters, ported from     |
//|       the standalone Fabio EA (built on WW3/WW4/WW5 backtest         |
//|       findings): min breakout-candle penetration (skip shallow      |
//|       breaks) and adaptive max-range (skip when today's OR range    |
//|       exceeds a multiplier of its own rolling average). Both off    |
//|       by default - existing behavior unchanged unless enabled.       |
//|                                                                    |
//|   CHANGES v2.12:                                                   |
//|     - Daily profit target (lock-in): optional flatten-all + lock   |
//|       until next day when the day's equity gain reaches a % of     |
//|       start-of-day equity (default 3%) and/or a $ amount. Shares   |
//|       the DD engine's lock, dashboard shows LOCKED with reason.    |
//|                                                                    |
//|   CHANGES v2.11:                                                   |
//|     - MeanRev: currency-based stop loss (InpMR_StopLossMoney),      |
//|       default $5000 = ~3x avg winner from Jan25-Jul26 backtest.     |
//|     - Defaults synced to Elyse's PORTIFOLIOOOO set file             |
//|       (fixed $1000 risk, XAUUSD+ SD/GS on H4, ORB NAS100 M5         |
//|        overnight-hold, MR VWAP-band 5 lots).                        |
//|                                                                    |
//|   CHANGES v2.10:                                                   |
//|     - REMOVED: VWAP Trend Trading strategy (module 4)              |
//|     - ADDED:   ORB/Fabio hard-close toggle (InpFB_UseHardClose).   |
//|               false = positions run overnight until SL/TP.         |
//|               Init refuses hard-close-off + TP mode NONE combo     |
//|               (position could then only ever exit at SL).          |
//|                                                                    |
//|   Strategies (each on its own symbol, one chart attachment):      |
//|     1. SmashDay              - Larry Williams breakout + SAR        |
//|     2. GoldSpring Turtle Soup- false-breakout reversal             |
//|     3. ORB (Fabio)           - opening-range breakout              |
//|     4. Mean Reversion Bands  - long-only band fade (BB or VWAP)    |
//|                                                                    |
//|   PORTFOLIO GUARDS (apply to every strategy):                     |
//|     - Max total open lots (blocks new entries over the cap)        |
//|     - Spread guard (blocks entries when spread is too wide)        |
//|     - Daily drawdown: start-of-day AND intraday(trailing), $ + %,  |
//|       flatten everything and lock until next day when breached.    |
//|     - On-chart dashboard.                                          |
//|                                                                    |
//|   SmashDay/GoldSpring/Fabio use the SHARED risk sizer.            |
//|   MeanReversion uses FIXED lots (its exits are dynamic).           |
//|   Backtest single strategies individually; the tester is single-  |
//|   symbol. Run the portfolio live/demo on one chart.               |
//+------------------------------------------------------------------+
#property copyright "Built for Elyse"
#property version   "2.17"
#property strict

#include <Trade/Trade.mqh>
#include <Trade/OrderInfo.mqh>

//==================================================================
//  ENUMS
//==================================================================
enum ENUM_PF_RISK { PF_RISK_FIXED_DOLLAR=0, PF_RISK_PERCENT_EQUITY=1 };
enum ENUM_PF_DIR  { PF_DIR_BOTH=0, PF_DIR_LONG=1, PF_DIR_SHORT=2 };
enum ENUM_FB_SL   { FB_SL_OR_EDGE=0, FB_SL_FIXED_PTS=1, FB_SL_BREAKOUT_CANDLE=2 };
enum ENUM_FB_ORSL { FB_ORSL_OPPOSITE=0, FB_ORSL_MID=1 };
enum ENUM_FB_TP   { FB_TP_NONE=0, FB_TP_RISK_REWARD=1, FB_TP_FIXED_PTS=2 };
enum ENUM_MR_MODE { MR_BB=0, MR_VWAP=1 };
enum ENUM_LH_SLTP  { LH_SLTP_FIXED_POINTS=0, LH_SLTP_ATR=1 };
enum ENUM_LH_TRAIL_MODE  { LH_TRAIL_POINTS=0, LH_TRAIL_ATR=1 };
enum ENUM_LH_TRAIL_START { LH_TRAIL_START_R=0, LH_TRAIL_START_POINTS=1 };
enum ENUM_LH_REGIME { LH_REGIME_CHOP=0, LH_REGIME_UP=1, LH_REGIME_DOWN=2 };

struct SDPos { ulong ticket; bool isLong; double entry; double riskDist; bool be; };

//==================================================================
//  INPUTS
//==================================================================
input group "============  SHARED RISK (SmashDay/GoldSpring/Fabio/LH)  ============"
input ENUM_PF_RISK InpRiskMode      = PF_RISK_FIXED_DOLLAR;   // Risk mode
input double       InpFixedDollar   = 1000.0;                 // Fixed $ risk per trade
input double       InpRiskPercent   = 1.0;                    // Risk % of equity per trade
input double       InpMarginSafetyPct = 90.0;                 // [v2.17] Use at most this % of free margin per trade (auto-shrinks lot size if the risk-based lot needs more)

input group "============  PROP GUARDS  ============"
input double InpMaxTotalLots      = 0.0;   // Max total open lots (0 = off) - blocks new entries over cap
input int    InpGuardMaxSpreadPts = 0;     // Block entries if spread over this (points, 0 = off)

input group "============  DAILY DRAWDOWN  ============"
input bool   InpUseDD_StartDay = false;    // Limit loss from START-OF-DAY equity
input double InpDD_StartMoney   = 0.0;      //    max loss $  (0 = off)
input double InpDD_StartPct     = 0.0;      //    max loss %  (0 = off)
input bool   InpUseDD_Intraday = false;    // Limit loss from the DAY'S PEAK equity (trailing)
input double InpDD_IntraMoney   = 0.0;      //    max loss $  (0 = off)
input double InpDD_IntraPct     = 0.0;      //    max loss %  (0 = off)

input group "============  DAILY PROFIT TARGET (lock-in)  ============"
input bool   InpUseDailyProfitTarget = false; // Flatten all + lock when day profit target is hit
input double InpDailyProfitPct       = 3.0;   //    target %  of start-of-day equity (0 = off)
input double InpDailyProfitMoney     = 0.0;   //    target $  (0 = off; if both set, first hit wins)

input group "============  DASHBOARD  ============"
input bool             InpShowDash   = false;             // Show dashboard
input ENUM_BASE_CORNER InpDashCorner = CORNER_LEFT_UPPER; // Corner
input int              InpDashX      = 12;                // X offset (px)
input int              InpDashY      = 22;                // Y offset (px)

input group "------------  1) SMASHDAY (breakout)  ------------"
input bool            InpSD_Enable        = true;
input string          InpSD_Symbol        = "XAUUSD+";
input ENUM_TIMEFRAMES InpSD_Timeframe     = PERIOD_H4;
input double          InpSD_Reward        = 2.0;
input bool            InpSD_UseStopReverse= true;
input ENUM_PF_DIR     InpSD_TradeDir      = PF_DIR_BOTH;
input bool            InpSD_UseBreakeven  = false;
input double          InpSD_BEActivateRR  = 0.5;
input double          InpSD_BELockRR      = 0.25;
input bool            InpSD_UseATRTrail   = false;
input int             InpSD_ATRPeriod     = 4;
input int             InpSD_HHVPeriod     = 14;
input double          InpSD_ATRMult       = 2.5;
input bool            InpSD_DisableTPWithATR = false;
input int             InpSD_MaxSpreadPts  = 30;
input long            InpSD_Magic         = 20240626;

input group "------------  2) GOLDSPRING (turtle soup)  ------------"
input bool            InpGS_Enable        = true;
input string          InpGS_Symbol        = "XAUUSD+";
input ENUM_TIMEFRAMES InpGS_Timeframe     = PERIOD_H4;
input bool            InpGS_EnableLongs   = true;
input bool            InpGS_EnableShorts  = true;
input double          InpGS_RR            = 1.0;
input bool            InpGS_BreakoutInDir = false;
input bool            InpGS_RequireCloseBeyond = false;
input bool            InpGS_CancelOnRetest= true;
input int             InpGS_ExpiryBars    = 0;
input bool            InpGS_OneTradeAtTime= false;
input bool            InpGS_TradeMon      = true;
input bool            InpGS_TradeTue      = true;
input bool            InpGS_TradeWed      = true;
input bool            InpGS_TradeThu      = true;
input bool            InpGS_TradeFri      = true;
input long            InpGS_Magic         = 990011;

input group "------------  3) ORB / FABIO (opening range)  ------------"
input bool            InpFB_Enable        = true;
input string          InpFB_Symbol        = "NAS100";
input int             InpFB_OrStartHourGMT   = 16;
input int             InpFB_OrStartMinGMT    = 30;
input int             InpFB_OrDurationMin    = 30;
input int             InpFB_BrokerUtcOffset  = 0;   // *** set to YOUR broker offset ***
input int             InpFB_CutoffHourGMT    = 18;
input int             InpFB_CutoffMinGMT     = 0;
input bool            InpFB_UseHardClose     = false; // Hard close (false = run overnight to SL/TP)
input int             InpFB_HardCloseHourGMT = 22;
input int             InpFB_HardCloseMinGMT  = 55;
input ENUM_TIMEFRAMES InpFB_BreakoutTf       = PERIOD_M5;
input int             InpFB_BeyondPts        = 200;
input ENUM_PF_DIR     InpFB_DirFilter        = PF_DIR_BOTH;
input bool            InpFB_UseSpreadFilter  = true;
input int             InpFB_MaxSpreadPts     = 100;
input ENUM_FB_SL      InpFB_SlMode           = FB_SL_OR_EDGE;
input ENUM_FB_ORSL    InpFB_OrSlPlace        = FB_ORSL_OPPOSITE;
input int             InpFB_SlBufferPts      = 10;
input int             InpFB_FixedSlPts       = 500;
input bool            InpFB_UseBoCandleBuffer= true;
input int             InpFB_BoCandleBufferPts= 20;
input ENUM_FB_TP      InpFB_TpMode           = FB_TP_RISK_REWARD;
input double          InpFB_TpRR             = 0.8;
input int             InpFB_FixedTpPts       = 5000;
input double          InpFB_MaxDailyLossPct  = 4.0;
input int             InpFB_MaxTradesPerDay  = 1;
input bool            InpFB_UseTrailing      = false;
input int             InpFB_TrailStartPts    = 4000;
input int             InpFB_TrailStepPts     = 1000;
input bool            InpFB_ShowObjects      = true;
input long            InpFB_Magic            = 29042802;

input group "------------  3b) ORB adaptive filters (v2.13 - optional)  ------------"
input bool            InpFB_UseMinPenetrationFilter = false;  // Require min breakout-candle penetration
input int             InpFB_MinPenetrationPts       = 1000;   // Min penetration (broker points)
input bool            InpFB_UseMaxRangeFilter       = false;  // Skip when today's OR range is abnormally large
input double          InpFB_MaxRangeAvgMultiplier   = 1.8;    // Skip if range > multiplier x rolling average range
input int             InpFB_RangeAvgLookbackDays    = 20;     // Rolling average window (days)

input group "------------  4) MEAN REVERSION BANDS (long only)  ------------"
input bool            InpMR_Enable    = true;
input string          InpMR_Symbol    = "NAS100";
input ENUM_TIMEFRAMES InpMR_Timeframe = PERIOD_H4;
input ENUM_MR_MODE    InpMR_Mode      = MR_VWAP;  // BB or rolling VWAP bands
input int             InpMR_BBPeriod  = 20;
input double          InpMR_BBDev     = 2.0;
input int             InpMR_VwapPeriod= 20;
input double          InpMR_VwapDev   = 2.0;
input bool            InpMR_UseRealVol= false;
input double          InpMR_FixedLots = 5.0;
input int             InpMR_StopLossPts = 0;      // optional protective SL (points, 0 = off)
input double          InpMR_StopLossMoney = 5000.0; // Stop loss in currency ($, 0 = off) ~3x avg winner
input bool            InpMR_Draw      = true;
input color           InpMR_MidColor  = clrDodgerBlue;
input color           InpMR_BandColor = clrGray;
input long            InpMR_Magic     = 660099;

input group "------------  5&6) LIQUIDITY HUNTER (weekly breakout, shared RRR)  ------------"
input bool             InpLH_Enable        = true;         // Master switch for both LH slots
input double           InpLH_RRR           = 3.0;           // Shared TP = each asset's own SL points x this

input group "=== [v2.17] LH sizing - per-asset choice: fixed lot, or margin-aware shared risk ==="
input ENUM_LH_SLTP     InpLH_SLTP_Mode     = LH_SLTP_FIXED_POINTS; // Fixed points or ATR-based SL/TP
input int              InpLH_SLTP_ATRPeriod= 14;
input ENUM_TIMEFRAMES  InpLH_SLTP_ATR_TF   = PERIOD_D1;
input double           InpLH_SL_ATRMult    = 2.0;
input double           InpLH_TP_ATRMult    = 3.0;
input bool             InpLH_UseTrailing   = false;
input ENUM_LH_TRAIL_MODE  InpLH_TrailMode     = LH_TRAIL_POINTS;
input ENUM_LH_TRAIL_START InpLH_TrailStartMode= LH_TRAIL_START_R;
input double           InpLH_TrailStartR   = 1.0;
input int              InpLH_TrailStartPts = 500;
input int              InpLH_TrailPts      = 500;
input int              InpLH_TrailATRPeriod= 14;
input double           InpLH_TrailATRMult  = 1.0;
input ENUM_TIMEFRAMES  InpLH_TrailATR_TF   = PERIOD_H1;
input int              InpLH_MinTrailHoldSec = 60;
input bool             InpLH_UseRegimeExits= true;          // H1 regime picks trail(with-trend) vs fixed(counter-trend)
input ENUM_TIMEFRAMES  InpLH_RegimeTF      = PERIOD_H1;
input int              InpLH_RegimeEMAFast = 20;
input int              InpLH_RegimeEMASlow = 50;
input int              InpLH_RegimeRSIPeriod = 14;
input double           InpLH_RegimeRSINeutralLow  = 45.0;
input double           InpLH_RegimeRSINeutralHigh = 55.0;
input int              InpLH_RegimeMinEMASepPts   = 50;
input bool             InpLH_RegimeUseADX  = true;
input int              InpLH_RegimeADXPeriod = 14;
input double           InpLH_RegimeADXChopMax = 22.0;
input bool             InpLH_CancelFridayWindow = true;     // Delete pendings Fri cleanup window
input int              InpLH_FridayCleanStartH  = 18;
input int              InpLH_FridayCleanEndH    = 19;
input bool             InpLH_CleanupMondayBeforePlace = true;

input group "------------  5) LiquidityHunter Asset A  ------------"
input bool   InpLHA_Enable      = true;
input string InpLHA_Symbol      = "XAUUSD+";
input double InpLHA_StopLossPts = 1000.0;    // this asset's own SL, in points
input bool   InpLHA_UseFixedLots = true;      // [v2.17] true=fixed lot below; false=margin-aware shared risk (same as other strategies)
input double InpLHA_FixedLots   = 0.10;      // this asset's OWN fixed lot size (used when InpLHA_UseFixedLots=true)
input long   InpLHA_Magic       = 810051;

input group "------------  6) LiquidityHunter Asset B  ------------"
input bool   InpLHB_Enable      = true;
input string InpLHB_Symbol      = "NAS100";
input double InpLHB_StopLossPts = 1000.0;    // this asset's own SL, in points
input bool   InpLHB_UseFixedLots = false;     // [v2.17] false (default, per request): NAS100 uses margin-aware SHARED risk sizing
input double InpLHB_FixedLots   = 0.10;      // this asset's OWN fixed lot size (only used if InpLHB_UseFixedLots=true)
input long   InpLHB_Magic       = 810052;

input group "============  GENERAL  ============"
input int   InpSlippagePts = 30;      // Max deviation (points)
input bool  InpUseTimer    = true;    // Drive all symbols via 1s timer (recommended)

input group "============  DEBUG / DIAGNOSTICS (v2.15)  ============"
input bool InpDebugMode         = true;   // Master switch - print WHY entries/cancellations happen (or don't)
input bool InpDebugOrderResults = true;   // Log every order send result (ticket or retcode+description)
input bool InpDebugBlocks       = true;   // Log every time a strategy is blocked from entering, and why
input bool InpDebugHeartbeat    = true;   // Periodic status snapshot of every strategy + every pending order
input int  InpDebugHeartbeatMin = 15;     // Heartbeat interval, minutes

//==================================================================
//  PORTFOLIO-WIDE STATE + GUARDS
//==================================================================
double   g_dayStartEquity = 0.0;
double   g_dayStartBalance= 0.0;
double   g_dayPeakEquity  = 0.0;
int      g_dayStamp       = 0;
bool     g_ddLocked       = false;
string   g_ddReason       = "";
bool     g_busy           = false;

double PF_RiskMoney()
{
   if(InpRiskMode == PF_RISK_FIXED_DOLLAR) return InpFixedDollar;
   return AccountInfoDouble(ACCOUNT_EQUITY) * InpRiskPercent / 100.0;
}
double PF_TotalOpenLots()
{
   double v = 0.0;
   for(int i = PositionsTotal()-1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      v += PositionGetDouble(POSITION_VOLUME);
   }
   return v;
}
bool PF_SpreadOK(string sym)
{
   if(InpGuardMaxSpreadPts <= 0) return true;
   return ((double)SymbolInfoInteger(sym, SYMBOL_SPREAD) <= InpGuardMaxSpreadPts);
}
bool PF_LotOK(double lots)
{
   if(InpMaxTotalLots <= 0) return true;
   return (PF_TotalOpenLots() + lots <= InpMaxTotalLots + 1e-8);
}

//==================================================================
//  [v2.15] DEBUGGING / DIAGNOSTICS
//  One place that explains every "why didn't this trade happen"
//  question: entry blocks, order results, cancellations, and a
//  periodic heartbeat listing every pending order's distance to
//  its trigger price (so you can see a stop that simply hasn't
//  been reached yet vs. one that silently disappeared).
//==================================================================
datetime g_lastHeartbeat = 0;

void DBG(string tag, string msg)
{
   if(!InpDebugMode) return;
   PrintFormat("[DBG %s] [%s] %s", TimeToString(TimeCurrent(), TIME_DATE|TIME_SECONDS), tag, msg);
}

// [v2.15] Verbose entry guard - same logic as before, but tells you
// EXACTLY which shared guard blocked the trade when one does. This
// runs for every strategy (SmashDay/GoldSpring/ORB/MR/LH-A/LH-B),
// since they all call this single function via EntryAllowed().
bool PF_CanEnter(string sym, double lots, string context = "")
{
   if(g_ddLocked)
   {
      if(InpDebugBlocks) DBG(context, StringFormat("BLOCKED - portfolio drawdown/profit lock is ACTIVE (reason: %s)", g_ddReason));
      return false;
   }
   if(!PF_SpreadOK(sym))
   {
      if(InpDebugBlocks)
      {
         double sp = (double)SymbolInfoInteger(sym, SYMBOL_SPREAD);
         DBG(context, StringFormat("BLOCKED - spread %.0f pts > cap %d pts on %s", sp, InpGuardMaxSpreadPts, sym));
      }
      return false;
   }
   if(!PF_LotOK(lots))
   {
      if(InpDebugBlocks)
         DBG(context, StringFormat("BLOCKED - portfolio open lots %.2f + new %.2f would exceed cap %.2f",
             PF_TotalOpenLots(), lots, InpMaxTotalLots));
      return false;
   }
   return true;
}

// Human-readable retcode lookup for the handful that show up most often
string PF_RetcodeHint(uint rc)
{
   switch(rc)
   {
      case 10004: return "Requote";
      case 10006: return "Request rejected";
      case 10013: return "Invalid request";
      case 10014: return "Invalid volume (check broker min/max/step)";
      case 10015: return "Invalid price";
      case 10016: return "Invalid stops (SL/TP too close to price - check SYMBOL_TRADE_STOPS_LEVEL)";
      case 10018: return "Market closed";
      case 10019: return "Not enough money";
      case 10021: return "No quotes to process request";
      case 10027: return "AutoTrading disabled by client terminal (check the AutoTrading button)";
      case 10028: return "AutoTrading disabled by server";
      case 10030: return "Invalid order filling type (try a different ORDER_FILLING mode for this symbol)";
      default: return "(see MQL5 retcode docs for " + IntegerToString((int)rc) + ")";
   }
}
// Call right after ANY m_trade.BuyStop/SellStop/Buy/Sell - logs success with
// ticket, or failure with the broker's own retcode PLUS a plain-English hint.
void PF_LogOrderResult(CTrade &trade, string context, bool sentOk)
{
   if(!InpDebugOrderResults) return;
   uint rc = trade.ResultRetcode();
   if(sentOk && (rc == TRADE_RETCODE_DONE || rc == TRADE_RETCODE_PLACED))
      DBG(context, StringFormat("ORDER OK - ticket=%d retcode=%d (%s)",
          (int)trade.ResultOrder(), rc, trade.ResultRetcodeDescription()));
   else
      DBG(context, StringFormat("ORDER FAILED - retcode=%d (%s) -> %s",
          rc, trade.ResultRetcodeDescription(), PF_RetcodeHint(rc)));
}
// Call whenever pending orders are being deleted, so a disappearing stop
// always has a printed reason next to it in the log.
void PF_LogCancel(string context, string reason, int countBefore, int countAfter)
{
   if(!InpDebugMode) return;
   if(countBefore != countAfter)
      DBG(context, StringFormat("Cancelled %d pending order(s) - reason: %s", countBefore - countAfter, reason));
}

// [v2.15 NOTE] PF_HeartbeatDump() and PF_MaybeHeartbeat() are defined further
// down, right after the strategy instances (g_sd, g_gs, g_fb, g_mr, g_lhA,
// g_lhB) are declared, since the heartbeat reports on all of them directly.
void PF_Seg(string name, datetime t1, double p1, datetime t2, double p2, color clr, int width, int style)
{
   if(ObjectFind(0, name) >= 0) return;
   ObjectCreate(0, name, OBJ_TREND, 0, t1, p1, t2, p2);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, width);
   ObjectSetInteger(0, name, OBJPROP_STYLE, style);
   ObjectSetInteger(0, name, OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_BACK, false);
}

//==================================================================
//  BASE STRATEGY CLASS
//==================================================================
class CStrategyBase
{
protected:
   string          m_sym;
   long            m_magic;
   ENUM_TIMEFRAMES m_tf;
   string          m_comment;
   string          m_name;
   bool            m_enabled;
   CTrade          m_trade;
public:
   void BaseInit(string sym, long magic, ENUM_TIMEFRAMES tf, string comment, string name, bool enabled)
   {
      m_sym=sym; m_magic=magic; m_tf=tf; m_comment=comment; m_name=name; m_enabled=enabled;
      m_trade.SetExpertMagicNumber((ulong)magic);
      m_trade.SetDeviationInPoints(InpSlippagePts);
      if(m_sym != "") { SymbolSelect(m_sym, true); m_trade.SetTypeFillingBySymbol(m_sym); }
   }
   bool   Active()    { return (m_enabled && m_sym != ""); }
   bool   IsEnabled() { return m_enabled; }
   string Name()      { return m_name; }
   string Sym()       { return m_sym; }

   double Pip()
   {
      int d=(int)SymbolInfoInteger(m_sym,SYMBOL_DIGITS);
      double pt=SymbolInfoDouble(m_sym,SYMBOL_POINT);
      return (d==3||d==5)? pt*10.0 : pt;
   }
   double Point_() { return SymbolInfoDouble(m_sym, SYMBOL_POINT); }
   int    Digits_(){ return (int)SymbolInfoInteger(m_sym, SYMBOL_DIGITS); }

   double NormLot(double lots)
   {
      double mn=SymbolInfoDouble(m_sym,SYMBOL_VOLUME_MIN);
      double mx=SymbolInfoDouble(m_sym,SYMBOL_VOLUME_MAX);
      double st=SymbolInfoDouble(m_sym,SYMBOL_VOLUME_STEP);
      if(st<=0) st=0.01;
      lots=MathFloor(lots/st)*st;
      return MathMin(MathMax(lots,mn),mx);
   }
   double CalcLots(double entry, double sl)
   {
      double slDist=MathAbs(entry-sl);
      double riskMoney=PF_RiskMoney();
      if(slDist<=0||riskMoney<=0) return 0;
      double tickVal=SymbolInfoDouble(m_sym,SYMBOL_TRADE_TICK_VALUE);
      double tickSize=SymbolInfoDouble(m_sym,SYMBOL_TRADE_TICK_SIZE);
      if(tickVal<=0||tickSize<=0) return 0;
      double moneyPerLot=(slDist/tickSize)*tickVal;
      if(moneyPerLot<=0) return 0;
      double lots = NormLot(riskMoney/moneyPerLot);
      return ClampToAvailableMargin(lots);   // [v2.17]
   }
   // [v2.17] Shared by every strategy: checks the ASSET SPECIFICATION
   // (contract size/margin via OrderCalcMargin) against ACTUAL AVAILABLE
   // MARGIN right now, and shrinks the risk-based lot size step by step
   // until it fits inside InpMarginSafetyPct of free margin - so "not
   // enough money" errors are prevented before the order is even sent,
   // instead of discovered as a broker rejection after the fact.
   double ClampToAvailableMargin(double lots)
   {
      if(lots<=0) return lots;
      double minLot=SymbolInfoDouble(m_sym,SYMBOL_VOLUME_MIN);
      double lotStep=SymbolInfoDouble(m_sym,SYMBOL_VOLUME_STEP);
      if(lotStep<=0) lotStep=0.01;
      double price=SymbolInfoDouble(m_sym,SYMBOL_ASK);
      if(price<=0) return lots;

      double freeMargin=AccountInfoDouble(ACCOUNT_MARGIN_FREE);
      double marginBudget=freeMargin*(InpMarginSafetyPct/100.0);
      double origLots=lots;

      double neededMargin=0.0;
      if(!OrderCalcMargin(ORDER_TYPE_BUY, m_sym, lots, price, neededMargin))
         return lots;   // can't compute (rare) - leave sizing as-is rather than guess

      int guard=0;
      while(neededMargin>marginBudget && lots>minLot+1e-8 && guard<5000)
      {
         lots=NormalizeDouble(lots-lotStep,2);
         if(lots<minLot) lots=minLot;
         if(!OrderCalcMargin(ORDER_TYPE_BUY, m_sym, lots, price, neededMargin)) break;
         guard++;
         if(lots<=minLot) break;
      }
      if(neededMargin>marginBudget)
      {
         DBG(m_name+"/"+m_sym, StringFormat(
             "Margin clamp: even the broker MINIMUM lot (%.2f) needs $%.2f margin, over budget $%.2f (free=$%.2f x %.0f%%) - blocking this entry",
             minLot, neededMargin, marginBudget, freeMargin, InpMarginSafetyPct));
         return 0;   // not even the minimum lot fits - block rather than risk a rejected/partial order
      }
      if(lots < origLots - 1e-8)
         DBG(m_name+"/"+m_sym, StringFormat(
             "Margin clamp: reduced lot from %.2f to %.2f (risk-based size needed more margin than available)", origLots, lots));
      return lots;
   }
   bool EntryAllowed(double lots){ return PF_CanEnter(m_sym, lots, m_name + "/" + m_sym); }

   bool IsMarketOpen()
   {
      if((ENUM_SYMBOL_TRADE_MODE)SymbolInfoInteger(m_sym,SYMBOL_TRADE_MODE)==SYMBOL_TRADE_MODE_DISABLED) return false;
      datetime now=TimeCurrent(); MqlDateTime dt; TimeToStruct(now,dt);
      ENUM_DAY_OF_WEEK dow=(ENUM_DAY_OF_WEEK)dt.day_of_week;
      int tod=dt.hour*3600+dt.min*60+dt.sec;
      datetime f,t;
      for(uint s=0; SymbolInfoSessionTrade(m_sym,dow,s,f,t); s++)
         if(tod>=(int)f && tod<(int)t) return true;
      return false;
   }
   int CountPositions()
   {
      int n=0;
      for(int i=PositionsTotal()-1;i>=0;i--){ ulong tk=PositionGetTicket(i); if(tk==0)continue;
         if(PositionGetString(POSITION_SYMBOL)==m_sym && PositionGetInteger(POSITION_MAGIC)==m_magic) n++; }
      return n;
   }
   int CountPending()
   {
      int n=0;
      for(int i=OrdersTotal()-1;i>=0;i--){ ulong tk=OrderGetTicket(i); if(tk==0)continue;
         if(OrderGetString(ORDER_SYMBOL)==m_sym && OrderGetInteger(ORDER_MAGIC)==m_magic) n++; }
      return n;
   }
   bool HasActive(){ return (CountPositions()>0 || CountPending()>0); }
   int PosDir()
   {
      for(int i=PositionsTotal()-1;i>=0;i--){ ulong tk=PositionGetTicket(i); if(tk==0)continue;
         if(PositionGetString(POSITION_SYMBOL)==m_sym && PositionGetInteger(POSITION_MAGIC)==m_magic)
            return (PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY)?+1:-1; }
      return 0;
   }
   double OpenPL()
   {
      double p=0.0;
      for(int i=PositionsTotal()-1;i>=0;i--){ ulong tk=PositionGetTicket(i); if(tk==0)continue;
         if(PositionGetString(POSITION_SYMBOL)==m_sym && PositionGetInteger(POSITION_MAGIC)==m_magic)
            p+=PositionGetDouble(POSITION_PROFIT)+PositionGetDouble(POSITION_SWAP); }
      return p;
   }
   double OpenVol()
   {
      double v=0.0;
      for(int i=PositionsTotal()-1;i>=0;i--){ ulong tk=PositionGetTicket(i); if(tk==0)continue;
         if(PositionGetString(POSITION_SYMBOL)==m_sym && PositionGetInteger(POSITION_MAGIC)==m_magic)
            v+=PositionGetDouble(POSITION_VOLUME); }
      return v;
   }
   void DeleteMyPendings(string reason = "manual/unspecified")
   {
      int before = CountPending();
      for(int i=OrdersTotal()-1;i>=0;i--){ ulong tk=OrderGetTicket(i); if(tk==0)continue;
         if(OrderGetString(ORDER_SYMBOL)==m_sym && OrderGetInteger(ORDER_MAGIC)==m_magic) m_trade.OrderDelete(tk); }
      PF_LogCancel(m_name + "/" + m_sym, reason, before, CountPending());
   }
   void CloseMyPositions()
   {
      for(int i=PositionsTotal()-1;i>=0;i--){ ulong tk=PositionGetTicket(i); if(tk==0)continue;
         if(PositionGetString(POSITION_SYMBOL)==m_sym && PositionGetInteger(POSITION_MAGIC)==m_magic) m_trade.PositionClose(tk); }
   }
   void Flatten(){ DeleteMyPendings(); CloseMyPositions(); }
};

//==================================================================
//  STRATEGY 1 : SMASHDAY (breakout + SAR + BE + ATR trail)
//==================================================================
class CSmashDay : public CStrategyBase
{
   double        m_reward; bool m_sar; ENUM_PF_DIR m_dir;
   bool          m_useBE; double m_beAct, m_beLock;
   bool          m_useATR; int m_atrP, m_hhvP; double m_atrMult; bool m_disableTPwithATR;
   int           m_maxSpread;
   datetime      m_lastBar; int m_lastEntryDir; int m_atrHandle;
   bool          m_setupActive, m_setupBuy; double m_sE,m_sSL,m_sTP,m_sVol;
   bool          m_cancelPending;
   SDPos         m_pos[];
public:
   void Init()
   {
      BaseInit(InpSD_Symbol, InpSD_Magic, InpSD_Timeframe, "PF_SmashDay", "SmashDay", InpSD_Enable);
      m_reward=InpSD_Reward; m_sar=InpSD_UseStopReverse; m_dir=InpSD_TradeDir;
      m_useBE=InpSD_UseBreakeven; m_beAct=InpSD_BEActivateRR; m_beLock=InpSD_BELockRR;
      m_useATR=InpSD_UseATRTrail; m_atrP=InpSD_ATRPeriod; m_hhvP=InpSD_HHVPeriod; m_atrMult=InpSD_ATRMult;
      m_disableTPwithATR=InpSD_DisableTPWithATR; m_maxSpread=InpSD_MaxSpreadPts;
      m_lastBar=(m_sym!="")? iTime(m_sym,m_tf,0):0; m_lastEntryDir=0; m_atrHandle=INVALID_HANDLE;
      m_setupActive=false; m_cancelPending=false; ArrayResize(m_pos,0);
      if(m_enabled && m_useATR && m_sym!="") m_atrHandle=iATR(m_sym,m_tf,m_atrP);
   }
   void Deinit(){ if(m_atrHandle!=INVALID_HANDLE) IndicatorRelease(m_atrHandle); }

   void Process()
   {
      if(!Active()) return;
      if(m_sar) CloseOppositeIfReversed();
      Sync();
      if(m_useBE) ApplyBE();
      if(m_useATR) ApplyATR();
      if(m_cancelPending){ if(!TryCancelAll()) return; m_cancelPending=false; }
      if(m_setupActive) TrySubmit();
      datetime t=iTime(m_sym,m_tf,0);
      if(t==m_lastBar) return;
      m_lastBar=t; OnNewBar();
   }
   double CalcTP(bool isLong,double entry,double range)
   {
      if(m_reward<=0) return 0;
      if(m_useATR && m_disableTPwithATR) return 0;
      return isLong? entry+m_reward*range : entry-m_reward*range;
   }
   void OnNewBar()
   {
      if(Bars(m_sym,m_tf)<3) return;
      m_cancelPending=true; m_setupActive=false;
      double sH=iHigh(m_sym,m_tf,1), sL=iLow(m_sym,m_tf,1), sC=iClose(m_sym,m_tf,1);
      double yH=iHigh(m_sym,m_tf,2), yL=iLow(m_sym,m_tf,2);
      if(sH<=sL||sH<=0) return;
      bool longS=(sC<yL), shortS=(sC>yH); double range=sH-sL;
      int pDir; double pVol; GetPos(pDir,pVol);
      if(longS && m_dir!=PF_DIR_SHORT)
      {
         if(pDir!=+1 && !(pDir==-1 && !m_sar))
         { double e=sH,sl=sL,tp=CalcTP(true,e,range); double v=CalcVol(+1,pDir,pVol,e,sl);
           if(v>0) Store(true,e,sl,tp,v); }
      }
      else if(shortS && m_dir!=PF_DIR_LONG)
      {
         if(pDir!=-1 && !(pDir==+1 && !m_sar))
         { double e=sL,sl=sH,tp=CalcTP(false,e,range); double v=CalcVol(-1,pDir,pVol,e,sl);
           if(v>0) Store(false,e,sl,tp,v); }
      }
   }
   void Store(bool buy,double e,double sl,double tp,double v)
   { m_setupActive=true; m_setupBuy=buy; m_sE=e; m_sSL=sl; m_sTP=tp; m_sVol=v; }

   void TrySubmit()
   {
      if(!IsMarketOpen()) return;
      if(CountPending()>0) return;
      if(!EntryAllowed(m_sVol)) return;                       // GLOBAL GUARD
      double ask=SymbolInfoDouble(m_sym,SYMBOL_ASK), bid=SymbolInfoDouble(m_sym,SYMBOL_BID);
      double pt=Point_(); int dg=Digits_();
      double minDist=(double)SymbolInfoInteger(m_sym,SYMBOL_TRADE_STOPS_LEVEL)*pt;
      if(m_maxSpread>0 && (ask-bid)/pt>m_maxSpread)
      { DBG(m_name+"/"+m_sym, StringFormat("BLOCKED - spread %.0f pts > cap %d pts", (ask-bid)/pt, m_maxSpread)); return; }
      double price=NormalizeDouble(m_sE,dg), sl=NormalizeDouble(m_sSL,dg);
      double tp=(m_sTP>0)?NormalizeDouble(m_sTP,dg):0.0;
      if(m_setupBuy  && price<=ask+minDist)
      { DBG(m_name+"/"+m_sym, StringFormat("Setup cancelled - buy stop price %.5f no longer above ask+minDist (%.5f)", price, ask+minDist)); m_setupActive=false; return; }
      if(!m_setupBuy && price>=bid-minDist)
      { DBG(m_name+"/"+m_sym, StringFormat("Setup cancelled - sell stop price %.5f no longer below bid-minDist (%.5f)", price, bid-minDist)); m_setupActive=false; return; }
      bool ok = m_setupBuy ? m_trade.BuyStop(m_sVol,price,m_sym,sl,tp,ORDER_TIME_GTC,0,m_comment)
                           : m_trade.SellStop(m_sVol,price,m_sym,sl,tp,ORDER_TIME_GTC,0,m_comment);
      PF_LogOrderResult(m_trade, m_name+"/"+m_sym, ok);
      if(ok){ m_lastEntryDir=m_setupBuy?+1:-1; m_setupActive=false; return; }
      uint rc=m_trade.ResultRetcode();
      if(rc==10018||rc==10006||rc==10004||rc==10021) return;
      m_setupActive=false;
   }
   bool TryCancelAll(){ DeleteMyPendings("SmashDay: new-bar setup replacement"); return (CountPending()==0); }

   double CalcVol(int newDir,int pDir,double pVol,double e,double sl)
   {
      double lots=CalcLots(e,sl); if(lots<=0) return 0;
      bool hedging=(AccountInfoInteger(ACCOUNT_MARGIN_MODE)==ACCOUNT_MARGIN_MODE_RETAIL_HEDGING);
      if(m_sar && !hedging && pDir!=0 && pDir!=newDir) lots=NormLot(lots+pVol);
      return lots;
   }
   void GetPos(int &dir,double &vol)
   {
      dir=0; vol=0;
      for(int i=PositionsTotal()-1;i>=0;i--){ ulong t=PositionGetTicket(i); if(t==0)continue;
         if(PositionGetInteger(POSITION_MAGIC)!=m_magic||PositionGetString(POSITION_SYMBOL)!=m_sym)continue;
         dir=(PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY)?+1:-1; vol+=PositionGetDouble(POSITION_VOLUME); }
   }
   void Sync()
   {
      for(int i=ArraySize(m_pos)-1;i>=0;i--)
         if(!PositionSelectByTicket(m_pos[i].ticket))
         { int sz=ArraySize(m_pos); for(int j=i;j<sz-1;j++) m_pos[j]=m_pos[j+1]; ArrayResize(m_pos,sz-1); }
      for(int i=PositionsTotal()-1;i>=0;i--){ ulong tk=PositionGetTicket(i); if(tk==0)continue;
         if(PositionGetInteger(POSITION_MAGIC)!=m_magic||PositionGetString(POSITION_SYMBOL)!=m_sym)continue;
         bool found=false; for(int j=0;j<ArraySize(m_pos);j++) if(m_pos[j].ticket==tk){found=true;break;}
         if(!found){ int sz=ArraySize(m_pos); ArrayResize(m_pos,sz+1);
            m_pos[sz].ticket=tk; m_pos[sz].isLong=(PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY);
            m_pos[sz].entry=PositionGetDouble(POSITION_PRICE_OPEN);
            m_pos[sz].riskDist=MathAbs(PositionGetDouble(POSITION_PRICE_OPEN)-PositionGetDouble(POSITION_SL));
            m_pos[sz].be=false; } }
   }
   void ApplyBE()
   {
      for(int i=0;i<ArraySize(m_pos);i++){ if(m_pos[i].be)continue;
         if(!PositionSelectByTicket(m_pos[i].ticket))continue;
         double sl=PositionGetDouble(POSITION_SL), e=m_pos[i].entry, rD=m_pos[i].riskDist;
         double price=PositionGetDouble(POSITION_PRICE_CURRENT); int dg=Digits_();
         double actD=m_beAct*rD, lockD=m_beLock*rD; double newSL; bool reached;
         if(m_pos[i].isLong){ newSL=NormalizeDouble(e+lockD,dg); reached=(price>=e+actD); if(!reached||sl>=newSL)continue; }
         else { newSL=NormalizeDouble(e-lockD,dg); reached=(price<=e-actD); if(!reached||sl<=newSL)continue; }
         if(m_trade.PositionModify(m_pos[i].ticket,newSL,PositionGetDouble(POSITION_TP))) m_pos[i].be=true; }
   }
   void ApplyATR()
   {
      if(m_atrHandle==INVALID_HANDLE||ArraySize(m_pos)==0) return;
      double a[1]; if(CopyBuffer(m_atrHandle,0,1,1,a)<1) return; double atr=a[0]; if(atr<=0) return;
      int dg=Digits_(); double pt=Point_(); double minDist=(double)SymbolInfoInteger(m_sym,SYMBOL_TRADE_STOPS_LEVEL)*pt;
      double ask=SymbolInfoDouble(m_sym,SYMBOL_ASK), bid=SymbolInfoDouble(m_sym,SYMBOL_BID);
      for(int i=0;i<ArraySize(m_pos);i++){ if(!PositionSelectByTicket(m_pos[i].ticket))continue;
         double curSL=PositionGetDouble(POSITION_SL), curTP=PositionGetDouble(POSITION_TP), newSL;
         if(m_pos[i].isLong){ double hhv=0; for(int b=1;b<=m_hhvP;b++){ double h=iHigh(m_sym,m_tf,b); if(h>hhv)hhv=h; }
            newSL=NormalizeDouble(hhv-m_atrMult*atr,dg); if(newSL<=curSL)continue; if(newSL>=bid-minDist)continue; }
         else { double llv=DBL_MAX; for(int b=1;b<=m_hhvP;b++){ double l=iLow(m_sym,m_tf,b); if(l<llv)llv=l; }
            newSL=NormalizeDouble(llv+m_atrMult*atr,dg); if(newSL>=curSL)continue; if(newSL<=ask+minDist)continue; }
         m_trade.PositionModify(m_pos[i].ticket,newSL,curTP); }
   }
   void CloseOppositeIfReversed()
   {
      if(m_lastEntryDir==0) return;
      bool haveNew=false;
      for(int i=PositionsTotal()-1;i>=0;i--){ ulong t=PositionGetTicket(i); if(t==0)continue;
         if(PositionGetInteger(POSITION_MAGIC)!=m_magic||PositionGetString(POSITION_SYMBOL)!=m_sym)continue;
         int d=(PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY)?+1:-1; if(d==m_lastEntryDir){haveNew=true;break;} }
      if(!haveNew) return;
      for(int i=PositionsTotal()-1;i>=0;i--){ ulong t=PositionGetTicket(i); if(t==0)continue;
         if(PositionGetInteger(POSITION_MAGIC)!=m_magic||PositionGetString(POSITION_SYMBOL)!=m_sym)continue;
         int d=(PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY)?+1:-1; if(d!=m_lastEntryDir) m_trade.PositionClose(t); }
   }
};

//==================================================================
//  STRATEGY 2 : GOLDSPRING TURTLE SOUP
//==================================================================
class CGoldSpring : public CStrategyBase
{
   bool   m_long,m_short; double m_rr; bool m_brkInDir,m_reqBeyond;
   bool   m_cancelRetest; int m_expiryBars; bool m_oneTrade;
   bool   m_mon,m_tue,m_wed,m_thu,m_fri; datetime m_lastBar;
public:
   void Init()
   {
      BaseInit(InpGS_Symbol, InpGS_Magic, InpGS_Timeframe, "PF_GoldSpring", "GoldSpring", InpGS_Enable);
      m_long=InpGS_EnableLongs; m_short=InpGS_EnableShorts; m_rr=InpGS_RR;
      m_brkInDir=InpGS_BreakoutInDir; m_reqBeyond=InpGS_RequireCloseBeyond;
      m_cancelRetest=InpGS_CancelOnRetest; m_expiryBars=InpGS_ExpiryBars; m_oneTrade=InpGS_OneTradeAtTime;
      m_mon=InpGS_TradeMon; m_tue=InpGS_TradeTue; m_wed=InpGS_TradeWed; m_thu=InpGS_TradeThu; m_fri=InpGS_TradeFri;
      m_lastBar=(m_sym!="")? iTime(m_sym,m_tf,0):0;
   }
   bool DayAllowed()
   {
      MqlDateTime dt; TimeToStruct(TimeCurrent(),dt);
      switch(dt.day_of_week){ case 1:return m_mon; case 2:return m_tue; case 3:return m_wed;
                              case 4:return m_thu; case 5:return m_fri; default:return false; }
   }
   void Process()
   {
      if(!Active()) return;
      ManagePending();
      datetime t=iTime(m_sym,m_tf,0); if(t==m_lastBar) return; m_lastBar=t;
      if(Bars(m_sym,m_tf)<5) return;
      if(m_long) TryLong();
      if(m_short) TryShort();
   }
   void ManagePending()
   {
      double bid=SymbolInfoDouble(m_sym,SYMBOL_BID), ask=SymbolInfoDouble(m_sym,SYMBOL_ASK);
      for(int i=OrdersTotal()-1;i>=0;i--){ ulong tk=OrderGetTicket(i); if(tk==0)continue;
         if(OrderGetString(ORDER_SYMBOL)!=m_sym||OrderGetInteger(ORDER_MAGIC)!=m_magic)continue;
         ENUM_ORDER_TYPE ot=(ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
         bool bs=(ot==ORDER_TYPE_BUY_STOP), ss=(ot==ORDER_TYPE_SELL_STOP); if(!bs&&!ss)continue;
         if(m_cancelRetest){ double lvl=OrderGetDouble(ORDER_SL); bool re=false;
            if(bs&&lvl>0&&bid<=lvl)re=true; if(ss&&lvl>0&&ask>=lvl)re=true;
            if(re){ DBG(m_name+"/"+m_sym, StringFormat("Cancelling pending #%d - price retested the level (cancel-on-retest)", (int)tk)); m_trade.OrderDelete(tk); continue; } }
         if(m_expiryBars>0){ long secs=PeriodSeconds(m_tf); long el=(long)(TimeCurrent()-(datetime)OrderGetInteger(ORDER_TIME_SETUP));
            if(secs>0 && el>=secs*m_expiryBars) { DBG(m_name+"/"+m_sym, StringFormat("Cancelling pending #%d - expired after %d bars", (int)tk, m_expiryBars)); m_trade.OrderDelete(tk); } } }
   }
   void TryLong()
   {
      if(m_oneTrade && HasActive()) return; if(!DayAllowed()) return;
      double refLow=iLow(m_sym,m_tf,3);
      double bL=iLow(m_sym,m_tf,2),bO=iOpen(m_sym,m_tf,2),bC=iClose(m_sym,m_tf,2);
      double cH=iHigh(m_sym,m_tf,1),cL=iLow(m_sym,m_tf,1),cO=iOpen(m_sym,m_tf,1),cC=iClose(m_sym,m_tf,1);
      if(!(bL<refLow)) return;
      if(m_brkInDir && !(bC<bO)) return;
      if(m_reqBeyond && !(bC<refLow)) return;
      if(!(cC>cO)) return; if(!(cC>refLow)) return;
      double entry=cH, rangeLow=MathMin(bL,cL), risk=entry-rangeLow; if(risk<=0) return;
      int dg=Digits_(); double sl=NormalizeDouble(rangeLow,dg), tp=NormalizeDouble(entry+m_rr*risk,dg); entry=NormalizeDouble(entry,dg);
      double ask=SymbolInfoDouble(m_sym,SYMBOL_ASK); double minDist=(double)SymbolInfoInteger(m_sym,SYMBOL_TRADE_STOPS_LEVEL)*Point_();
      if(entry<=ask+minDist)
      { DBG(m_name+"/"+m_sym, StringFormat("Long setup rejected - entry %.5f too close to ask %.5f (minDist %.5f)", entry, ask, minDist)); return; }
      double lots=CalcLots(entry,sl);
      if(lots<=0) { DBG(m_name+"/"+m_sym, "Long setup rejected - CalcLots returned 0 (check risk sizing / tick value)"); return; }
      if(!EntryAllowed(lots)) return;                          // GLOBAL GUARD (logs its own reason)
      bool ok = m_trade.BuyStop(lots,entry,m_sym,sl,tp,ORDER_TIME_GTC,0,m_comment);
      PF_LogOrderResult(m_trade, m_name+"/"+m_sym, ok);
   }
   void TryShort()
   {
      if(m_oneTrade && HasActive()) return; if(!DayAllowed()) return;
      double refHigh=iHigh(m_sym,m_tf,3);
      double bH=iHigh(m_sym,m_tf,2),bO=iOpen(m_sym,m_tf,2),bC=iClose(m_sym,m_tf,2);
      double cH=iHigh(m_sym,m_tf,1),cL=iLow(m_sym,m_tf,1),cO=iOpen(m_sym,m_tf,1),cC=iClose(m_sym,m_tf,1);
      if(!(bH>refHigh)) return;
      if(m_brkInDir && !(bC>bO)) return;
      if(m_reqBeyond && !(bC>refHigh)) return;
      if(!(cC<cO)) return; if(!(cC<refHigh)) return;
      double entry=cL, rangeHigh=MathMax(bH,cH), risk=rangeHigh-entry; if(risk<=0) return;
      int dg=Digits_(); double sl=NormalizeDouble(rangeHigh,dg), tp=NormalizeDouble(entry-m_rr*risk,dg); entry=NormalizeDouble(entry,dg);
      double bid=SymbolInfoDouble(m_sym,SYMBOL_BID); double minDist=(double)SymbolInfoInteger(m_sym,SYMBOL_TRADE_STOPS_LEVEL)*Point_();
      if(entry>=bid-minDist)
      { DBG(m_name+"/"+m_sym, StringFormat("Short setup rejected - entry %.5f too close to bid %.5f (minDist %.5f)", entry, bid, minDist)); return; }
      double lots=CalcLots(entry,sl);
      if(lots<=0) { DBG(m_name+"/"+m_sym, "Short setup rejected - CalcLots returned 0 (check risk sizing / tick value)"); return; }
      if(!EntryAllowed(lots)) return;                          // GLOBAL GUARD (logs its own reason)
      bool ok = m_trade.SellStop(lots,entry,m_sym,sl,tp,ORDER_TIME_GTC,0,m_comment);
      PF_LogOrderResult(m_trade, m_name+"/"+m_sym, ok);
   }
};

//==================================================================
//  STRATEGY 3 : ORB (Fabio) - opening-range breakout
//==================================================================
class CFabioORB : public CStrategyBase
{
   int m_orH,m_orM,m_orDur,m_utc,m_cutH,m_cutM,m_hcH,m_hcM;
   bool m_useHardClose;
   ENUM_TIMEFRAMES m_brkTf; int m_beyondPts; ENUM_PF_DIR m_dir;
   bool m_useSpread; int m_maxSpread;
   ENUM_FB_SL m_slMode; ENUM_FB_ORSL m_orSlPlace; int m_slBuf,m_fixedSl; bool m_boBuf; int m_boBufPts;
   ENUM_FB_TP m_tpMode; double m_tpRR; int m_fixedTp;
   double m_maxDailyLoss; int m_maxTrades; bool m_useTrail; int m_trailStart,m_trailStep; bool m_show;
   int      m_sessYmd, m_orYmd; bool m_rangeComputed, m_blocked;
   double   m_orHigh,m_orLow,m_dayStartEq; datetime m_orStart,m_orEnd,m_lastProcBar; int m_tradesToday;
   string   m_pref;
   // [v2.13] adaptive filters (optional)
   bool     m_useMinPen; int m_minPenPts;
   bool     m_useMaxRange; double m_maxRangeMult; int m_rangeLookback;
   double   m_rangeHist[]; bool m_rangeBlockedToday; double m_lastPenPts;
public:
   void Init()
   {
      BaseInit(InpFB_Symbol, InpFB_Magic, PERIOD_CURRENT, "PF_ORB", "ORB/Fabio", InpFB_Enable);
      m_orH=InpFB_OrStartHourGMT; m_orM=InpFB_OrStartMinGMT; m_orDur=InpFB_OrDurationMin; m_utc=InpFB_BrokerUtcOffset;
      m_cutH=InpFB_CutoffHourGMT; m_cutM=InpFB_CutoffMinGMT; m_hcH=InpFB_HardCloseHourGMT; m_hcM=InpFB_HardCloseMinGMT;
      m_useHardClose=InpFB_UseHardClose;
      m_brkTf=InpFB_BreakoutTf; m_beyondPts=InpFB_BeyondPts; m_dir=InpFB_DirFilter;
      m_useSpread=InpFB_UseSpreadFilter; m_maxSpread=InpFB_MaxSpreadPts;
      m_slMode=InpFB_SlMode; m_orSlPlace=InpFB_OrSlPlace; m_slBuf=InpFB_SlBufferPts; m_fixedSl=InpFB_FixedSlPts;
      m_boBuf=InpFB_UseBoCandleBuffer; m_boBufPts=InpFB_BoCandleBufferPts;
      m_tpMode=InpFB_TpMode; m_tpRR=InpFB_TpRR; m_fixedTp=InpFB_FixedTpPts;
      m_maxDailyLoss=InpFB_MaxDailyLossPct; m_maxTrades=InpFB_MaxTradesPerDay;
      m_useTrail=InpFB_UseTrailing; m_trailStart=InpFB_TrailStartPts; m_trailStep=InpFB_TrailStepPts; m_show=InpFB_ShowObjects;
      m_pref="PF_ORB_"+(string)m_magic+"_";
      m_sessYmd=0; m_orYmd=0; m_rangeComputed=false; m_blocked=false;
      m_orHigh=0; m_orLow=0; m_orStart=0; m_orEnd=0; m_lastProcBar=0; m_tradesToday=0;
      m_dayStartEq=AccountInfoDouble(ACCOUNT_EQUITY);
      m_useMinPen=InpFB_UseMinPenetrationFilter; m_minPenPts=InpFB_MinPenetrationPts;
      m_useMaxRange=InpFB_UseMaxRangeFilter; m_maxRangeMult=InpFB_MaxRangeAvgMultiplier;
      m_rangeLookback=InpFB_RangeAvgLookbackDays; ArrayResize(m_rangeHist,0);
      m_rangeBlockedToday=false; m_lastPenPts=0;
   }
   void Deinit(){ ObjectsDeleteAll(0,m_pref); }

   datetime B2G(datetime b){ return (datetime)(b-(long)m_utc*3600); }
   datetime G2B(datetime g){ return (datetime)(g+(long)m_utc*3600); }
   void GMTHM(datetime b,int &h,int &m){ datetime g=B2G(b); h=(int)((g%86400)/3600); m=(int)((g%3600)/60); }
   int DateKey(datetime b){ MqlDateTime dt; TimeToStruct(b,dt); return dt.year*10000+dt.mon*100+dt.day; }
   bool PastCutoff(){ int h,m; GMTHM(TimeCurrent(),h,m); return (h*60+m)>=(m_cutH*60+m_cutM); }
   bool PastHardClose(){ int h,m; GMTHM(TimeCurrent(),h,m); return (h*60+m)>=(m_hcH*60+m_hcM); }
   bool OrWindowComplete(){ int h,m; GMTHM(TimeCurrent(),h,m); return (h*60+m)>=(m_orH*60+m_orM+m_orDur); }

   // [v2.13] rolling range-history helpers for the adaptive max-range filter
   void PushRangeHist(double pts)
   {
      int n=ArraySize(m_rangeHist); ArrayResize(m_rangeHist,n+1); m_rangeHist[n]=pts;
   }
   double RollingAvgRange()
   {
      int n=ArraySize(m_rangeHist); if(n==0) return 0.0;
      int start=MathMax(0,n-m_rangeLookback); double sum=0; int cnt=0;
      for(int i=start;i<n;i++){ sum+=m_rangeHist[i]; cnt++; }
      return (cnt>0)?sum/cnt:0.0;
   }

   void Process()
   {
      if(!Active()) return;
      ResetIfNewDay();
      CheckDailyLoss();
      // Hard close only if enabled - otherwise positions run overnight to SL/TP
      if(m_useHardClose && PastHardClose() && CountPositions()>0){ CloseMyPositions(); return; }
      if(m_useTrail) Trail();
      if(OrWindowComplete()) ComputeOR();
      if(m_show && m_rangeComputed) DrawOR();
      if(!m_blocked && m_rangeComputed && !PastCutoff())
      {
         int dir=DetectBreakout();
         if(dir!=0)
         {
            bool passRange = !(m_useMaxRange && m_rangeBlockedToday);
            bool passPen   = !(m_useMinPen && m_lastPenPts < m_minPenPts);
            if(passRange && passPen) OpenTrade(dir);
         }
      }
   }
   void ResetIfNewDay()
   {
      int k=DateKey(TimeCurrent());
      if(k!=m_sessYmd){ m_sessYmd=k; m_blocked=false; m_dayStartEq=AccountInfoDouble(ACCOUNT_EQUITY);
         m_rangeComputed=false; m_orYmd=0; m_orHigh=0; m_orLow=0; m_orStart=0; m_orEnd=0; m_tradesToday=0; m_lastProcBar=0; }
   }
   void CheckDailyLoss()
   {
      if(m_dayStartEq<=0) return; double eq=AccountInfoDouble(ACCOUNT_EQUITY);
      double dd=(eq-m_dayStartEq)/m_dayStartEq*100.0;
      if(dd<=-MathAbs(m_maxDailyLoss)) m_blocked=true;
   }
   bool ComputeOR()
   {
      int todayKey=DateKey(TimeCurrent());
      if(m_rangeComputed && m_orYmd==todayKey) return true;
      MqlDateTime g; TimeToStruct(B2G(TimeCurrent()),g);
      MqlDateTime st; st.year=g.year; st.mon=g.mon; st.day=g.day; st.hour=m_orH; st.min=m_orM; st.sec=0; st.day_of_week=0; st.day_of_year=0;
      datetime orStartGMT=StructToTime(st); datetime orEndGMT=orStartGMT+m_orDur*60;
      m_orStart=G2B(orStartGMT); m_orEnd=G2B(orEndGMT);
      double hi=-DBL_MAX,lo=DBL_MAX; bool found=false;
      for(int i=1;i<=5000;i++){ datetime bt=iTime(m_sym,m_brkTf,i); if(bt<=0)break;
         if(bt<m_orStart)break; if(bt>=m_orEnd)continue;
         double h=iHigh(m_sym,m_brkTf,i),l=iLow(m_sym,m_brkTf,i); if(h<=0||l<=0)continue;
         if(h>hi)hi=h; if(l<lo)lo=l; found=true; }
      if(!found) return false;
      int dg=Digits_(); m_orHigh=NormalizeDouble(hi,dg); m_orLow=NormalizeDouble(lo,dg); m_orYmd=todayKey; m_rangeComputed=true;

      // [v2.13] adaptive max-range filter: compare today's range to the
      // rolling average of PREVIOUS days (today pushed in AFTER comparing)
      double pt=Point_();
      if(pt>0)
      {
         double rangePts=(m_orHigh-m_orLow)/pt;
         double avgPts=RollingAvgRange();
         m_rangeBlockedToday=(m_useMaxRange && avgPts>0 && rangePts>avgPts*m_maxRangeMult);
         PushRangeHist(rangePts);
      }
      return true;
   }
   int DetectBreakout()
   {
      if(!m_rangeComputed||PastCutoff()) return 0;
      double pt=Point_(); if(pt<=0) return 0;
      datetime bt=iTime(m_sym,m_brkTf,1); if(bt<=0) return 0;
      if(bt<=m_lastProcBar) return 0; if(bt<m_orEnd) return 0;
      if(DateKey(bt)!=DateKey(TimeCurrent())) return 0;
      double c=iClose(m_sym,m_brkTf,1); if(c<=0) return 0;
      double eps=(m_beyondPts>0)?(m_beyondPts*pt):0.0;
      bool lo=(c>m_orHigh+eps), sh=(c<m_orLow-eps);
      m_lastProcBar=bt;
      if(lo && !sh){ m_lastPenPts=(c-m_orHigh)/pt; return 1; }
      if(sh && !lo){ m_lastPenPts=(m_orLow-c)/pt; return -1; }
      return 0;
   }
   bool CalcSlTp(int dir,double entry,double &slOut,double &tpOut,double &slDist)
   {
      slOut=0; tpOut=0; slDist=0; double pt=Point_(); int dg=Digits_(); if(pt<=0) return false;
      if(m_slMode==FB_SL_OR_EDGE){ if(!m_rangeComputed) return false; double buf=m_slBuf*pt;
         if(m_orSlPlace==FB_ORSL_OPPOSITE){ double r=(dir>0)?m_orLow:m_orHigh; slOut=(dir>0)?NormalizeDouble(r-buf,dg):NormalizeDouble(r+buf,dg); }
         else { double mid=(m_orHigh+m_orLow)/2.0; slOut=(dir>0)?NormalizeDouble(mid-buf,dg):NormalizeDouble(mid+buf,dg); } }
      else if(m_slMode==FB_SL_FIXED_PTS){ double d=m_fixedSl*pt; slOut=(dir>0)?NormalizeDouble(entry-d,dg):NormalizeDouble(entry+d,dg); }
      else { double bH=iHigh(m_sym,m_brkTf,1),bL=iLow(m_sym,m_brkTf,1); if(bH<=0||bL<=0) return false;
         double buf=m_boBuf?(m_boBufPts*pt):0.0; slOut=(dir>0)?NormalizeDouble(bL-buf,dg):NormalizeDouble(bH+buf,dg); }
      slDist=MathAbs(entry-slOut); if(slDist<=0) return false;
      if(m_tpMode==FB_TP_NONE) tpOut=0;
      else if(m_tpMode==FB_TP_RISK_REWARD){ double d=slDist*m_tpRR; tpOut=(dir>0)?NormalizeDouble(entry+d,dg):NormalizeDouble(entry-d,dg); }
      else { double d=m_fixedTp*pt; tpOut=(dir>0)?NormalizeDouble(entry+d,dg):NormalizeDouble(entry-d,dg); }
      return true;
   }
   bool DirOk(int dir){ if(m_dir==PF_DIR_LONG) return dir>0; if(m_dir==PF_DIR_SHORT) return dir<0; return true; }
   bool SpreadOk(){ if(!m_useSpread) return true; double sp=(SymbolInfoDouble(m_sym,SYMBOL_ASK)-SymbolInfoDouble(m_sym,SYMBOL_BID))/Point_(); return sp<=m_maxSpread; }
   void OpenTrade(int dir)
   {
      if(CountPositions()>0) return;
      if(m_blocked) { DBG(m_name+"/"+m_sym, "BLOCKED - ORB daily loss limit hit for today (m_blocked)"); return; }
      if(PastCutoff()) { DBG(m_name+"/"+m_sym, "BLOCKED - past trade cutoff time"); return; }
      if(m_useHardClose && PastHardClose()) { DBG(m_name+"/"+m_sym, "BLOCKED - past hard close time"); return; }
      if(m_tradesToday>=m_maxTrades) { DBG(m_name+"/"+m_sym, StringFormat("BLOCKED - max trades/day reached (%d/%d)", m_tradesToday, m_maxTrades)); return; }
      if(!DirOk(dir)) { DBG(m_name+"/"+m_sym, "BLOCKED - direction filter excludes this side"); return; }
      if(!SpreadOk()) { DBG(m_name+"/"+m_sym, "BLOCKED - spread filter"); return; }
      if(!IsMarketOpen()) { DBG(m_name+"/"+m_sym, "BLOCKED - market closed per session hours"); return; }
      double ask=SymbolInfoDouble(m_sym,SYMBOL_ASK), bid=SymbolInfoDouble(m_sym,SYMBOL_BID);
      double entry=(dir>0)?ask:bid; if(entry<=0) return;
      double sl,tp,slDist; if(!CalcSlTp(dir,entry,sl,tp,slDist)) { DBG(m_name+"/"+m_sym, "BLOCKED - CalcSlTp failed (check SL mode / OR range availability)"); return; }
      double minDist=(double)SymbolInfoInteger(m_sym,SYMBOL_TRADE_STOPS_LEVEL)*Point_();
      if(dir>0){ if(sl>0&&(entry-sl)<minDist) { DBG(m_name+"/"+m_sym, "BLOCKED - SL distance below broker min stop level"); return; }
                 if(tp>0&&(tp-entry)<minDist) { DBG(m_name+"/"+m_sym, "BLOCKED - TP distance below broker min stop level"); return; } }
      else     { if(sl>0&&(sl-entry)<minDist) { DBG(m_name+"/"+m_sym, "BLOCKED - SL distance below broker min stop level"); return; }
                 if(tp>0&&(entry-tp)<minDist) { DBG(m_name+"/"+m_sym, "BLOCKED - TP distance below broker min stop level"); return; } }
      double lots=CalcLots(entry,sl);
      if(lots<=0) { DBG(m_name+"/"+m_sym, "BLOCKED - CalcLots returned 0 (check risk sizing / tick value)"); return; }
      if(!EntryAllowed(lots)) return;                          // GLOBAL GUARD (logs its own reason)
      bool ok=(dir>0)? m_trade.Buy(lots,m_sym,0.0,sl,tp,m_comment)
                     : m_trade.Sell(lots,m_sym,0.0,sl,tp,m_comment);
      PF_LogOrderResult(m_trade, m_name+"/"+m_sym, ok);
      if(!ok) return;
      if(m_slMode!=FB_SL_BREAKOUT_CANDLE && PositionSelect(m_sym))
      {
         double fill=PositionGetDouble(POSITION_PRICE_OPEN); int dg=Digits_();
         double nsl=NormalizeDouble((dir>0)?fill-slDist:fill+slDist,dg);
         double tpDist=(m_tpMode==FB_TP_NONE)?0.0:MathAbs(tp-entry);
         double ntp=(tpDist>0)?NormalizeDouble((dir>0)?fill+tpDist:fill-tpDist,dg):0.0;
         m_trade.PositionModify(m_sym,nsl,ntp);
      }
      m_tradesToday++;
   }
   void Trail()
   {
      if(CountPositions()==0) return; double pt=Point_(); int dg=Digits_(); if(pt<=0) return;
      double start=m_trailStart*pt, step=m_trailStep*pt;
      for(int i=PositionsTotal()-1;i>=0;i--){ ulong tk=PositionGetTicket(i); if(tk==0)continue;
         if(PositionGetString(POSITION_SYMBOL)!=m_sym||PositionGetInteger(POSITION_MAGIC)!=m_magic)continue;
         long ty=PositionGetInteger(POSITION_TYPE); double op=PositionGetDouble(POSITION_PRICE_OPEN);
         double curSL=PositionGetDouble(POSITION_SL), curTP=PositionGetDouble(POSITION_TP);
         double bid=SymbolInfoDouble(m_sym,SYMBOL_BID), ask=SymbolInfoDouble(m_sym,SYMBOL_ASK);
         if(ty==POSITION_TYPE_BUY){ if(bid-op>=start){ double nsl=NormalizeDouble(bid-start,dg);
            if(nsl>curSL+pt && nsl-curSL>=step-pt) m_trade.PositionModify(tk,nsl,curTP); } }
         else if(ty==POSITION_TYPE_SELL){ if(op-ask>=start){ double nsl=NormalizeDouble(ask+start,dg);
            if((nsl<curSL-pt||curSL<=0) && (curSL-nsl>=step-pt||curSL<=0)) m_trade.PositionModify(tk,nsl,curTP); } }
      }
   }
   void DrawOR()
   {
      int dg=Digits_(); double hi=NormalizeDouble(m_orHigh,dg), lo=NormalizeDouble(m_orLow,dg);
      string nh=m_pref+"H", nl=m_pref+"L";
      if(ObjectFind(0,nh)<0) ObjectCreate(0,nh,OBJ_HLINE,0,0,hi); else ObjectSetDouble(0,nh,OBJPROP_PRICE,hi);
      if(ObjectFind(0,nl)<0) ObjectCreate(0,nl,OBJ_HLINE,0,0,lo); else ObjectSetDouble(0,nl,OBJPROP_PRICE,lo);
      ObjectSetInteger(0,nh,OBJPROP_COLOR,clrDeepSkyBlue); ObjectSetInteger(0,nl,OBJPROP_COLOR,clrDeepSkyBlue);
      ObjectSetInteger(0,nh,OBJPROP_STYLE,STYLE_DOT); ObjectSetInteger(0,nl,OBJPROP_STYLE,STYLE_DOT);
   }
};

//==================================================================
//  STRATEGY 4 : MEAN REVERSION BANDS (long only)
//==================================================================
class CMeanRev : public CStrategyBase
{
   ENUM_MR_MODE m_mode; int m_bbP; double m_bbDev; int m_vwP; double m_vwDev; bool m_realVol;
   double m_lots; int m_slPts; double m_slMoney; bool m_draw; color m_midClr,m_bandClr;
   int m_bb; datetime m_lastBar; bool m_havePrev; datetime m_prevTime; double m_prevMid,m_prevUp,m_prevLo;
   double m_entry,m_peakProfit; string m_op;
public:
   void Init()
   {
      BaseInit(InpMR_Symbol, InpMR_Magic, InpMR_Timeframe, "PF_MR", "MeanRev", InpMR_Enable);
      m_mode=InpMR_Mode; m_bbP=InpMR_BBPeriod; m_bbDev=InpMR_BBDev; m_vwP=InpMR_VwapPeriod; m_vwDev=InpMR_VwapDev; m_realVol=InpMR_UseRealVol;
      m_lots=InpMR_FixedLots; m_slPts=InpMR_StopLossPts; m_slMoney=InpMR_StopLossMoney; m_draw=InpMR_Draw; m_midClr=InpMR_MidColor; m_bandClr=InpMR_BandColor;
      m_bb=INVALID_HANDLE; m_lastBar=0; m_havePrev=false; m_prevTime=0; m_prevMid=0; m_prevUp=0; m_prevLo=0;
      m_entry=0; m_peakProfit=0; m_op="MR"+(string)m_magic+"_";
      if(m_enabled && m_mode==MR_BB && m_sym!="") m_bb=iBands(m_sym,m_tf,m_bbP,0,m_bbDev,PRICE_CLOSE);
   }
   void Deinit(){ if(m_bb!=INVALID_HANDLE) IndicatorRelease(m_bb); ObjectsDeleteAll(0,m_op); }

   bool GetBands(int shift,double &mid,double &up,double &lo)
   {
      if(m_mode==MR_BB)
      {
         double m[1],u[1],l[1];
         if(CopyBuffer(m_bb,0,shift,1,m)<1) return false;
         if(CopyBuffer(m_bb,1,shift,1,u)<1) return false;
         if(CopyBuffer(m_bb,2,shift,1,l)<1) return false;
         mid=m[0]; up=u[0]; lo=l[0]; return true;
      }
      double svw=0,sv=0,sv2=0;
      for(int i=shift;i<shift+m_vwP;i++){ double h=iHigh(m_sym,m_tf,i),l=iLow(m_sym,m_tf,i),c=iClose(m_sym,m_tf,i);
         if(h<=0||l<=0) return false;
         double v=m_realVol?(double)iRealVolume(m_sym,m_tf,i):(double)iVolume(m_sym,m_tf,i); if(v<=0)v=1;
         double tp=(h+l+c)/3.0; svw+=tp*v; sv+=v; sv2+=tp*tp*v; }
      if(sv<=0) return false;
      mid=svw/sv; double var=sv2/sv-mid*mid; double sd=(var>0)?MathSqrt(var):0;
      up=mid+m_vwDev*sd; lo=mid-m_vwDev*sd; return true;
   }
   void Process()
   {
      if(!Active()) return;
      if(CountPositions()>0)
      {
         double pr=OpenPL(); if(pr>m_peakProfit) m_peakProfit=pr;
         // Currency stop: cap the open loss (incl. swap) - checked every tick
         if(m_slMoney>0 && pr<=-MathAbs(m_slMoney)){ DoClose("money stop"); return; }
         double mid,up,lo;
         if(GetBands(1,mid,up,lo)){ double bid=SymbolInfoDouble(m_sym,SYMBOL_BID); if(bid>=up){ DoClose("upper band"); return; } }
         if(m_slPts>0){ double bid=SymbolInfoDouble(m_sym,SYMBOL_BID);
            if(m_entry>0 && (m_entry-bid)>=m_slPts*Point_()){ DoClose("stop"); return; } }
      }
      datetime cur=iTime(m_sym,m_tf,0); if(cur==m_lastBar) return; m_lastBar=cur;
      double mid,up,lo; if(!GetBands(1,mid,up,lo)) return;
      if(m_draw) DrawBands(mid,up,lo);
      if(CountPositions()>0) return;
      double c1=iClose(m_sym,m_tf,1);
      if(c1<lo) OpenLong();
   }
   void OpenLong()
   {
      if(!IsMarketOpen()) { DBG(m_name+"/"+m_sym, "BLOCKED - market closed per session hours"); return; }
      double lots=NormLot(m_lots);
      if(lots<=0) { DBG(m_name+"/"+m_sym, "BLOCKED - fixed lot size normalized to 0 (check broker min/max/step)"); return; }
      if(!EntryAllowed(lots)) return;                          // GLOBAL GUARD (logs its own reason)
      double sl=0; if(m_slPts>0) sl=NormalizeDouble(SymbolInfoDouble(m_sym,SYMBOL_BID)-m_slPts*Point_(),Digits_());
      bool ok = m_trade.Buy(lots,m_sym,0.0,sl,0.0,m_comment);
      PF_LogOrderResult(m_trade, m_name+"/"+m_sym, ok);
      if(!ok) return;
      m_entry=m_trade.ResultPrice(); if(m_entry<=0) m_entry=SymbolInfoDouble(m_sym,SYMBOL_ASK);
      m_peakProfit=0;
   }
   void DoClose(string reason)
   {
      double ex=OpenPL(); double bid=SymbolInfoDouble(m_sym,SYMBOL_BID);
      CloseMyPositions();
      PrintFormat("MR[%s] close [%s] entry=%.2f exit=%.2f profit$=%.2f peak$=%.2f", m_sym, reason, m_entry, bid, ex, m_peakProfit);
      m_entry=0; m_peakProfit=0;
   }
   void DrawBands(double mid,double up,double lo)
   {
      datetime t1=iTime(m_sym,m_tf,1);
      if(m_havePrev)
      {
         string k=(string)(long)t1;
         PF_Seg(m_op+"m"+k, m_prevTime, m_prevMid, t1, mid, m_midClr, 2, STYLE_SOLID);
         PF_Seg(m_op+"u"+k, m_prevTime, m_prevUp,  t1, up,  m_bandClr,1, STYLE_DOT);
         PF_Seg(m_op+"l"+k, m_prevTime, m_prevLo,  t1, lo,  m_bandClr,1, STYLE_DOT);
      }
      m_prevTime=t1; m_prevMid=mid; m_prevUp=up; m_prevLo=lo; m_havePrev=true;
   }
};

//==================================================================
//  STRATEGY 5&6 : LIQUIDITY HUNTER (weekly-accumulation breakout)
//  Reuses CStrategyBase's shared risk sizing (CalcLots) and portfolio
//  guard (EntryAllowed) - so this strategy automatically shares the
//  same risk model, MaxTotalLots cap, spread guard, and daily/weekly
//  drawdown lock as SmashDay/GoldSpring/ORB/MR. Only its own Stop Loss
//  points are per-instance (own price scale); Take Profit is derived
//  from that SL x the shared InpLH_RRR ratio - same "same RRR, own
//  SL/TP points" design as the standalone Portfolio v6.
//==================================================================
class CLiquidityHunter : public CStrategyBase
{
   double   m_slPts;
   double   m_fixedLots;   // this asset's own fixed lot size, independent of shared portfolio risk
   bool     m_useFixedLots;   // [v2.17] per-asset choice: fixed lot vs margin-aware shared risk sizing
   COrderInfo m_orderInfo;

   datetime m_lastTradeDate, m_lastPlaceRetryTime;
   bool     m_ordersPlacedToday;
   double   m_refDayHigh, m_refDayLow;
   datetime m_weekAnchorMonday;
   bool     m_isFridayCleanupPeriod;
   datetime m_lastFridayCleanupAttempt;
   int      m_fridayCleanupAttempts;
   int      m_atrHandle, m_sltpAtrHandle, m_hRegEMAFast, m_hRegEMASlow, m_hRegRSI, m_hRegADX;
   string   m_highLine, m_lowLine, m_stopLine, m_tpLine;
public:
   void Init(string sym, long magic, bool enabled, double slPts, double fixedLots, bool useFixedLots)
   {
      BaseInit(sym, magic, PERIOD_D1, "PF_LH", "LiquidityHunter", enabled && InpLH_Enable);
      m_slPts=slPts;
      m_fixedLots=fixedLots;
      m_useFixedLots=useFixedLots;
      m_lastTradeDate=0; m_lastPlaceRetryTime=0; m_ordersPlacedToday=false;
      m_refDayHigh=0; m_refDayLow=0; m_weekAnchorMonday=0;
      m_isFridayCleanupPeriod=false; m_lastFridayCleanupAttempt=0; m_fridayCleanupAttempts=0;
      m_atrHandle=INVALID_HANDLE; m_sltpAtrHandle=INVALID_HANDLE;
      m_hRegEMAFast=INVALID_HANDLE; m_hRegEMASlow=INVALID_HANDLE; m_hRegRSI=INVALID_HANDLE; m_hRegADX=INVALID_HANDLE;
      if(!Active()) return;
      m_highLine="PF_LH_"+m_sym+"_High"; m_lowLine="PF_LH_"+m_sym+"_Low";
      m_stopLine="PF_LH_"+m_sym+"_Stop"; m_tpLine="PF_LH_"+m_sym+"_TP";
      if(InpLH_UseRegimeExits)
      {
         m_hRegEMAFast=iMA(m_sym,InpLH_RegimeTF,InpLH_RegimeEMAFast,0,MODE_EMA,PRICE_CLOSE);
         m_hRegEMASlow=iMA(m_sym,InpLH_RegimeTF,InpLH_RegimeEMASlow,0,MODE_EMA,PRICE_CLOSE);
         m_hRegRSI=iRSI(m_sym,InpLH_RegimeTF,InpLH_RegimeRSIPeriod,PRICE_CLOSE);
         if(InpLH_RegimeUseADX) m_hRegADX=iADX(m_sym,InpLH_RegimeTF,InpLH_RegimeADXPeriod);
      }
      if((InpLH_UseTrailing||InpLH_UseRegimeExits) && InpLH_TrailMode==LH_TRAIL_ATR)
         m_atrHandle=iATR(m_sym,InpLH_TrailATR_TF,InpLH_TrailATRPeriod);
      if(InpLH_SLTP_Mode==LH_SLTP_ATR)
         m_sltpAtrHandle=iATR(m_sym,InpLH_SLTP_ATR_TF,InpLH_SLTP_ATRPeriod);
   }
   void Deinit()
   {
      if(!Active()) return;
      if(m_atrHandle!=INVALID_HANDLE) IndicatorRelease(m_atrHandle);
      if(m_sltpAtrHandle!=INVALID_HANDLE) IndicatorRelease(m_sltpAtrHandle);
      if(m_hRegEMAFast!=INVALID_HANDLE) IndicatorRelease(m_hRegEMAFast);
      if(m_hRegEMASlow!=INVALID_HANDLE) IndicatorRelease(m_hRegEMASlow);
      if(m_hRegRSI!=INVALID_HANDLE) IndicatorRelease(m_hRegRSI);
      if(m_hRegADX!=INVALID_HANDLE) IndicatorRelease(m_hRegADX);
      DeleteMyPendings("EA deinit/removal");
      ObjectDelete(0,m_highLine); ObjectDelete(0,m_lowLine); ObjectDelete(0,m_stopLine); ObjectDelete(0,m_tpLine);
   }

   void Process()
   {
      if(!Active()) return;
      MaybeFridayCleanup();
      if(IsNewDay()) OnNewTradingDay();
      if(!m_ordersPlacedToday && m_lastTradeDate>0 && (TimeCurrent()-m_lastPlaceRetryTime)>=60)
      {
         MqlDateTime dt; TimeToStruct(TimeCurrent(),dt);
         datetime today=StringToTime(StringFormat("%04d.%02d.%02d",dt.year,dt.mon,dt.day));
         if(today==m_lastTradeDate && !InFridayCleanupWindow(dt) && !HasActive())
         {
            m_lastPlaceRetryTime=TimeCurrent();
            TryPlaceOrders();
         }
      }
      ManageTrailing();
      DrawLines();
   }

   ENUM_LH_REGIME GetRegime()
   {
      if(!InpLH_UseRegimeExits) return LH_REGIME_CHOP;
      if(m_hRegEMAFast==INVALID_HANDLE||m_hRegEMASlow==INVALID_HANDLE||m_hRegRSI==INVALID_HANDLE) return LH_REGIME_CHOP;
      double emaF[1],emaS[1],rsi[1];
      if(CopyBuffer(m_hRegEMAFast,0,1,1,emaF)!=1) return LH_REGIME_CHOP;
      if(CopyBuffer(m_hRegEMASlow,0,1,1,emaS)!=1) return LH_REGIME_CHOP;
      if(CopyBuffer(m_hRegRSI,0,1,1,rsi)!=1) return LH_REGIME_CHOP;
      if(InpLH_RegimeUseADX && m_hRegADX!=INVALID_HANDLE)
      {
         double adx[1];
         if(CopyBuffer(m_hRegADX,0,1,1,adx)==1 && adx[0]<InpLH_RegimeADXChopMax) return LH_REGIME_CHOP;
      }
      if(rsi[0]>=InpLH_RegimeRSINeutralLow && rsi[0]<=InpLH_RegimeRSINeutralHigh) return LH_REGIME_CHOP;
      double pt=Point_(); if(pt<=0) return LH_REGIME_CHOP;
      if(MathAbs(emaF[0]-emaS[0])/pt < InpLH_RegimeMinEMASepPts) return LH_REGIME_CHOP;
      return (emaF[0]>emaS[0]) ? LH_REGIME_UP : (emaF[0]<emaS[0] ? LH_REGIME_DOWN : LH_REGIME_CHOP);
   }
   bool ShouldTrail(string posComment)
   {
      if(!InpLH_UseRegimeExits) return InpLH_UseTrailing;
      int len=StringLen(posComment); if(len<1) return false;
      return ((ushort)StringGetCharacter(posComment,len-1)==(ushort)'T');
   }
   bool IsNewDay()
   {
      MqlDateTime dt; TimeToStruct(TimeCurrent(),dt);
      datetime cd=StringToTime(StringFormat("%04d.%02d.%02d",dt.year,dt.mon,dt.day));
      return (cd!=m_lastTradeDate);
   }
   bool InFridayCleanupWindow(const MqlDateTime &dt)
   {
      if(dt.day_of_week!=5) return false;
      return (dt.hour>=InpLH_FridayCleanStartH && dt.hour<InpLH_FridayCleanEndH);
   }
   void MaybeFridayCleanup()
   {
      if(!InpLH_CancelFridayWindow) return;
      MqlDateTime dt; TimeToStruct(TimeCurrent(),dt);
      if(!InFridayCleanupWindow(dt)) { m_isFridayCleanupPeriod=false; m_fridayCleanupAttempts=0; return; }
      if(CountPending()==0) return;
      m_isFridayCleanupPeriod=true;
      if(TimeCurrent()-m_lastFridayCleanupAttempt<5) return;
      m_lastFridayCleanupAttempt=TimeCurrent(); m_fridayCleanupAttempts++;
      DeleteMyPendings(StringFormat("Friday week-end cleanup window (attempt %d)", m_fridayCleanupAttempts));
   }
   void OnNewTradingDay()
   {
      MqlDateTime dt; TimeToStruct(TimeCurrent(),dt);
      int dow=dt.day_of_week;
      m_lastPlaceRetryTime=0; m_ordersPlacedToday=false;
      datetime today=StringToTime(StringFormat("%04d.%02d.%02d",dt.year,dt.mon,dt.day));
      int daysFromMonday=(dow==0)?6:(dow-1);
      datetime mon=today-daysFromMonday*86400;
      if(m_weekAnchorMonday!=mon) m_weekAnchorMonday=mon;

      if(dow==1 && InpLH_CleanupMondayBeforePlace) DeleteMyPendings("Monday orphan-pending cleanup before new week levels");

      if(dow==1)
      {
         if(!GetLastFridayHL(m_refDayHigh,m_refDayLow))
         { m_refDayHigh=iHigh(m_sym,PERIOD_D1,1); m_refDayLow=iLow(m_sym,PERIOD_D1,1); }
      }
      else if(dow>=2 && dow<=5)
      { m_refDayHigh=iHigh(m_sym,PERIOD_D1,1); m_refDayLow=iLow(m_sym,PERIOD_D1,1); }
      else { m_lastTradeDate=today; return; }

      m_lastTradeDate=today;
      TryPlaceOrders();
   }
   bool GetLastFridayHL(double &hi, double &lo)
   {
      int bars=iBars(m_sym,PERIOD_D1);
      int maxScan=(int)MathMin(bars-1,40);
      for(int i=1;i<=maxScan;i++)
      {
         datetime t=iTime(m_sym,PERIOD_D1,i); MqlDateTime dt; TimeToStruct(t,dt);
         if(dt.day_of_week==5){ hi=iHigh(m_sym,PERIOD_D1,i); lo=iLow(m_sym,PERIOD_D1,i); return true; }
      }
      return false;
   }
   double GetSLTPAtr()
   {
      if(m_sltpAtrHandle==INVALID_HANDLE) return 0.0;
      double b[1]; if(CopyBuffer(m_sltpAtrHandle,0,1,1,b)!=1) return 0.0; return b[0];
   }
   // [v2.17] LH's own lot sizing: fixed lot per asset, OR the shared
   // margin-aware risk sizer (CalcLots -> ClampToAvailableMargin), chosen
   // per-asset via InpLHA_UseFixedLots / InpLHB_UseFixedLots. This is what
   // replaces the old one-size-fits-all fixed lot that was causing "not
   // enough money" on NAS100 specifically - NAS100 can now use the same
   // risk-amount + live-margin-check sizing as every other strategy.
   double LHCalcLots(double entry, double sl)
   {
      if(m_useFixedLots)
      {
         double lots = NormLot(m_fixedLots);
         if(lots <= 0) DBG(m_name+"/"+m_sym, "Fixed lot normalized to 0 - check the FixedLots input against broker min/max/step");
         return lots;
      }
      return CalcLots(entry, sl);   // shared risk amount + margin-aware clamp, same as SmashDay/GoldSpring/ORB/MR
   }
   bool PriceNearPending(double price, bool isBuyStop)
   {
      double pt=Point_(); double tol=10*pt;
      for(int i=0;i<OrdersTotal();i++)
      {
         if(!m_orderInfo.SelectByIndex(i)) continue;
         if(m_orderInfo.Symbol()!=m_sym||m_orderInfo.Magic()!=m_magic) continue;
         ENUM_ORDER_TYPE ot=(ENUM_ORDER_TYPE)m_orderInfo.OrderType();
         if(isBuyStop && ot!=ORDER_TYPE_BUY_STOP) continue;
         if(!isBuyStop && ot!=ORDER_TYPE_SELL_STOP) continue;
         if(MathAbs(m_orderInfo.PriceOpen()-price)<=tol) return true;
      }
      return false;
   }
   void TryPlaceOrders()
   {
      if(m_ordersPlacedToday) return;
      if(HasActive()) return;
      if(!IsMarketOpen()) return;
      MqlDateTime dt; TimeToStruct(TimeCurrent(),dt);
      if(dt.day_of_week<1||dt.day_of_week>5) return;
      if(m_refDayHigh<=0||m_refDayLow<=0) return;

      double ask=SymbolInfoDouble(m_sym,SYMBOL_ASK), bid=SymbolInfoDouble(m_sym,SYMBOL_BID);
      double pt=Point_(); int dg=Digits_();
      double fixedTpPts=m_slPts*InpLH_RRR;

      double slDist, tpDist;
      if(InpLH_SLTP_Mode==LH_SLTP_ATR)
      {
         double atrVal=GetSLTPAtr();
         slDist=(atrVal>0)? atrVal*InpLH_SL_ATRMult : m_slPts*pt;
         tpDist=(atrVal>0)? atrVal*InpLH_TP_ATRMult : fixedTpPts*pt;
      }
      else { slDist=m_slPts*pt; tpDist=fixedTpPts*pt; }

      bool trailBuy=false, trailSell=false;
      if(!InpLH_UseRegimeExits) trailBuy=trailSell=InpLH_UseTrailing;
      else
      {
         ENUM_LH_REGIME regime=GetRegime();
         if(regime==LH_REGIME_CHOP){ trailBuy=true; trailSell=true; }
         else if(regime==LH_REGIME_UP){ trailBuy=true; trailSell=false; }
         else { trailBuy=false; trailSell=true; }
      }

      long stopsLevel=SymbolInfoInteger(m_sym,SYMBOL_TRADE_STOPS_LEVEL);
      double minDist=(double)MathMax(stopsLevel,1)*pt;

      if(ask<m_refDayHigh)
      {
         double buyStop=NormalizeDouble(m_refDayHigh+10*pt,dg);
         if(PriceNearPending(buyStop,true))
            DBG(m_name+"/"+m_sym, "Buy stop skipped - already have a pending order at/near this level");
         else
         {
            double buySL=NormalizeDouble(buyStop-slDist,dg);
            double buyTP=NormalizeDouble(buyStop+tpDist,dg);
            double lots=LHCalcLots(buyStop,buySL);
            if(lots<=0) DBG(m_name+"/"+m_sym, "Buy stop skipped - CalcLots returned 0");
            else if((buyTP-buyStop)<minDist) DBG(m_name+"/"+m_sym, "Buy stop skipped - TP distance below broker min stop level");
            else if(!EntryAllowed(lots)) { /* PF_CanEnter already logged the reason */ }
            else
            {
               string cmt="LH "+TimeToString(TimeCurrent(),TIME_DATE)+" Buy"+(InpLH_UseRegimeExits?(trailBuy?"T":"F"):"");
               bool ok = m_trade.BuyStop(lots,buyStop,m_sym,buySL,buyTP,ORDER_TIME_GTC,0,cmt);
               PF_LogOrderResult(m_trade, m_name+"/"+m_sym, ok);
            }
         }
      }
      if(bid>m_refDayLow)
      {
         double sellStop=NormalizeDouble(m_refDayLow-10*pt,dg);
         if(PriceNearPending(sellStop,false))
            DBG(m_name+"/"+m_sym, "Sell stop skipped - already have a pending order at/near this level");
         else
         {
            double sellSL=NormalizeDouble(sellStop+slDist,dg);
            double sellTP=NormalizeDouble(sellStop-tpDist,dg);
            double lots=LHCalcLots(sellStop,sellSL);
            if(lots<=0) DBG(m_name+"/"+m_sym, "Sell stop skipped - CalcLots returned 0");
            else if((sellStop-sellTP)<minDist) DBG(m_name+"/"+m_sym, "Sell stop skipped - TP distance below broker min stop level");
            else if(!EntryAllowed(lots)) { /* PF_CanEnter already logged the reason */ }
            else
            {
               string cmt="LH "+TimeToString(TimeCurrent(),TIME_DATE)+" Sell"+(InpLH_UseRegimeExits?(trailSell?"T":"F"):"");
               bool ok = m_trade.SellStop(lots,sellStop,m_sym,sellSL,sellTP,ORDER_TIME_GTC,0,cmt);
               PF_LogOrderResult(m_trade, m_name+"/"+m_sym, ok);
            }
         }
      }
      m_ordersPlacedToday=true;
   }
   void ManageTrailing()
   {
      if(!InpLH_UseTrailing && !InpLH_UseRegimeExits) return;
      double pt=Point_(); if(pt<=0) return;
      double bid=SymbolInfoDouble(m_sym,SYMBOL_BID), ask=SymbolInfoDouble(m_sym,SYMBOL_ASK);
      long stopsLevel=SymbolInfoInteger(m_sym,SYMBOL_TRADE_STOPS_LEVEL);
      double minDist=(double)MathMax(stopsLevel,1)*pt;
      int dg=Digits_();

      for(int i=PositionsTotal()-1;i>=0;i--)
      {
         ulong tk=PositionGetTicket(i); if(tk==0) continue;
         if(PositionGetString(POSITION_SYMBOL)!=m_sym||PositionGetInteger(POSITION_MAGIC)!=m_magic) continue;
         string cmt=PositionGetString(POSITION_COMMENT);
         if(!ShouldTrail(cmt)) continue;

         double openPrice=PositionGetDouble(POSITION_PRICE_OPEN);
         double sl=PositionGetDouble(POSITION_SL), tp=PositionGetDouble(POSITION_TP);
         long ty=PositionGetInteger(POSITION_TYPE);
         datetime openTime=(datetime)PositionGetInteger(POSITION_TIME);
         if(InpLH_MinTrailHoldSec>0 && (TimeCurrent()-openTime)<InpLH_MinTrailHoldSec) continue;

         double slDistPts=0;
         if(ty==POSITION_TYPE_BUY && sl>0) slDistPts=(openPrice-sl)/pt;
         else if(ty==POSITION_TYPE_SELL && sl>0) slDistPts=(sl-openPrice)/pt;
         if(slDistPts<=0) slDistPts=m_slPts;

         double profitPts=(ty==POSITION_TYPE_BUY)?(bid-openPrice)/pt:(openPrice-ask)/pt;
         double profitR=(slDistPts>0)?(profitPts/slDistPts):0;
         bool canStart=(InpLH_TrailStartMode==LH_TRAIL_START_R)?(profitR>=InpLH_TrailStartR):(profitPts>=(double)InpLH_TrailStartPts);
         if(!canStart) continue;

         double newSL=0;
         if(InpLH_TrailMode==LH_TRAIL_ATR)
         {
            if(m_atrHandle==INVALID_HANDLE) continue;
            double atrBuf[1]; if(CopyBuffer(m_atrHandle,0,1,1,atrBuf)!=1) continue;
            double trailDist=atrBuf[0]*InpLH_TrailATRMult;
            newSL=(ty==POSITION_TYPE_BUY)? NormalizeDouble(bid-trailDist,dg) : NormalizeDouble(ask+trailDist,dg);
         }
         else
            newSL=(ty==POSITION_TYPE_BUY)? NormalizeDouble(bid-InpLH_TrailPts*pt,dg) : NormalizeDouble(ask+InpLH_TrailPts*pt,dg);

         if(newSL<=0) continue;
         bool valid=(ty==POSITION_TYPE_BUY)? ((newSL>sl||sl<=0)&&newSL<bid-minDist) : ((sl<=0||newSL<sl)&&newSL>ask+minDist);
         if(!valid) continue;
         m_trade.PositionModify(tk,newSL,tp);
      }
   }
   void DrawLines()
   {
      if(m_refDayHigh<=0||m_refDayLow<=0) return;
      if(ObjectFind(0,m_highLine)<0) ObjectCreate(0,m_highLine,OBJ_HLINE,0,0,m_refDayHigh);
      else ObjectSetDouble(0,m_highLine,OBJPROP_PRICE,m_refDayHigh);
      if(ObjectFind(0,m_lowLine)<0) ObjectCreate(0,m_lowLine,OBJ_HLINE,0,0,m_refDayLow);
      else ObjectSetDouble(0,m_lowLine,OBJPROP_PRICE,m_refDayLow);
      ObjectSetInteger(0,m_highLine,OBJPROP_COLOR,clrRed);
      ObjectSetInteger(0,m_lowLine,OBJPROP_COLOR,clrBlue);
   }
};

//==================================================================
//  INSTANCES
//==================================================================
CSmashDay   g_sd;
CGoldSpring g_gs;
CFabioORB   g_fb;
CMeanRev    g_mr;
CLiquidityHunter g_lhA, g_lhB;

// [v2.15] Full pending-order dump across ALL our strategies' magic numbers,
// showing each stop order's trigger price vs current market price - this is
// the direct answer to "why hasn't my stop order activated": either price
// genuinely hasn't reached it yet (shows the exact remaining distance), or
// it's not in this list at all (meaning something cancelled it - check the
// PF_LogCancel lines for the reason and timestamp near when it disappeared).
void PF_HeartbeatDump()
{
   Print("=== [DBG HEARTBEAT] ", TimeToString(TimeCurrent(), TIME_DATE|TIME_MINUTES), " ===");

   PrintFormat("  Portfolio: %s | dayPnL(equity)=%.2f | lots open=%.2f | DD-lock=%s",
               g_ddLocked ? "LOCKED (" + g_ddReason + ")" : "active",
               AccountInfoDouble(ACCOUNT_EQUITY) - g_dayStartEquity,
               PF_TotalOpenLots(), g_ddLocked ? "YES" : "no");

   PrintFormat("  SmashDay    enabled=%s sym=%s pos=%d pend=%d PL=%.2f",
               g_sd.IsEnabled()?"Y":"N", g_sd.Sym(), g_sd.CountPositions(), g_sd.CountPending(), g_sd.OpenPL());
   PrintFormat("  GoldSpring  enabled=%s sym=%s pos=%d pend=%d PL=%.2f",
               g_gs.IsEnabled()?"Y":"N", g_gs.Sym(), g_gs.CountPositions(), g_gs.CountPending(), g_gs.OpenPL());
   PrintFormat("  ORB/Fabio   enabled=%s sym=%s pos=%d pend=%d PL=%.2f",
               g_fb.IsEnabled()?"Y":"N", g_fb.Sym(), g_fb.CountPositions(), g_fb.CountPending(), g_fb.OpenPL());
   PrintFormat("  MeanRev     enabled=%s sym=%s pos=%d pend=%d PL=%.2f",
               g_mr.IsEnabled()?"Y":"N", g_mr.Sym(), g_mr.CountPositions(), g_mr.CountPending(), g_mr.OpenPL());
   PrintFormat("  LH-A        enabled=%s sym=%s pos=%d pend=%d PL=%.2f",
               g_lhA.IsEnabled()?"Y":"N", g_lhA.Sym(), g_lhA.CountPositions(), g_lhA.CountPending(), g_lhA.OpenPL());
   PrintFormat("  LH-B        enabled=%s sym=%s pos=%d pend=%d PL=%.2f",
               g_lhB.IsEnabled()?"Y":"N", g_lhB.Sym(), g_lhB.CountPositions(), g_lhB.CountPending(), g_lhB.OpenPL());

   // known magic -> readable name, so the pending dump below is labeled
   long magics[6]; string names[6];
   magics[0]=InpSD_Magic;  names[0]="SmashDay";
   magics[1]=InpGS_Magic;  names[1]="GoldSpring";
   magics[2]=InpFB_Magic;  names[2]="ORB";
   magics[3]=InpMR_Magic;  names[3]="MeanRev";
   magics[4]=InpLHA_Magic; names[4]="LH-A";
   magics[5]=InpLHB_Magic; names[5]="LH-B";

   int pendCount = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong tk = OrderGetTicket(i);
      if(tk == 0) continue;
      long magic = OrderGetInteger(ORDER_MAGIC);
      string label = "?";
      for(int m = 0; m < 6; m++) if(magics[m] == magic) { label = names[m]; break; }
      if(label == "?") continue;   // not one of ours

      string sym = OrderGetString(ORDER_SYMBOL);
      ENUM_ORDER_TYPE ty = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
      double orderPrice = OrderGetDouble(ORDER_PRICE_OPEN);
      double bid = SymbolInfoDouble(sym, SYMBOL_BID);
      double ask = SymbolInfoDouble(sym, SYMBOL_ASK);
      double pt = SymbolInfoDouble(sym, SYMBOL_POINT);
      double distPts = 0;
      string dir = "?";
      if(ty == ORDER_TYPE_BUY_STOP)  { dir = "BuyStop";  distPts = (orderPrice - ask) / pt; }
      if(ty == ORDER_TYPE_SELL_STOP) { dir = "SellStop"; distPts = (bid - orderPrice) / pt; }
      if(ty == ORDER_TYPE_BUY_LIMIT) { dir = "BuyLimit"; distPts = (ask - orderPrice) / pt; }
      if(ty == ORDER_TYPE_SELL_LIMIT){ dir = "SellLimit";distPts = (orderPrice - bid) / pt; }

      PrintFormat("  PENDING [%s/%s] #%d %s @ %.5f | market now %.5f | %.0f pts %s to trigger",
                  label, sym, (int)tk, dir, orderPrice, (ty==ORDER_TYPE_BUY_STOP||ty==ORDER_TYPE_BUY_LIMIT)?ask:bid,
                  MathAbs(distPts), (distPts > 0 ? "away" : "PAST (should fill very soon / check filling mode)"));
      pendCount++;
   }
   if(pendCount == 0) Print("  (no pending stop/limit orders from any strategy right now)");
   Print("=== [DBG HEARTBEAT END] ===");
}
void PF_MaybeHeartbeat()
{
   if(!InpDebugHeartbeat) return;
   if(InpDebugHeartbeatMin <= 0) return;
   if(TimeCurrent() - g_lastHeartbeat < InpDebugHeartbeatMin * 60) return;
   g_lastHeartbeat = TimeCurrent();
   PF_HeartbeatDump();
}

//==================================================================
//  DAILY DRAWDOWN ENGINE
//==================================================================
double PF_EffLimit(double money,double pct,double base)
{
   double lim=DBL_MAX;
   if(money>0) lim=MathMin(lim,money);
   if(pct>0)   lim=MathMin(lim,pct/100.0*base);
   return (lim==DBL_MAX)?0.0:lim;
}
void FlattenAll()
{
   g_sd.Flatten(); g_gs.Flatten(); g_fb.Flatten(); g_mr.Flatten();
   g_lhA.Flatten(); g_lhB.Flatten();
}
void UpdateDayState()
{
   MqlDateTime dt; TimeToStruct(TimeCurrent(),dt);
   int stamp=dt.year*10000+dt.mon*100+dt.day;
   if(stamp!=g_dayStamp)
   {
      g_dayStamp=stamp;
      g_dayStartEquity =AccountInfoDouble(ACCOUNT_EQUITY);
      g_dayStartBalance=AccountInfoDouble(ACCOUNT_BALANCE);
      g_dayPeakEquity  =g_dayStartEquity;
      g_ddLocked=false; g_ddReason="";
   }
   double eq=AccountInfoDouble(ACCOUNT_EQUITY);
   if(eq>g_dayPeakEquity) g_dayPeakEquity=eq;
}
void CheckDailyDD()
{
   if(g_ddLocked) return;
   double eq=AccountInfoDouble(ACCOUNT_EQUITY);
   bool breach=false; string why="";
   if(InpUseDD_StartDay)
   {
      double lim=PF_EffLimit(InpDD_StartMoney,InpDD_StartPct,g_dayStartEquity);
      if(lim>0 && (g_dayStartEquity-eq)>=lim){ breach=true; why="start-of-day"; }
   }
   if(!breach && InpUseDD_Intraday)
   {
      double lim=PF_EffLimit(InpDD_IntraMoney,InpDD_IntraPct,g_dayPeakEquity);
      if(lim>0 && (g_dayPeakEquity-eq)>=lim){ breach=true; why="intraday"; }
   }
   if(breach)
   {
      g_ddLocked=true; g_ddReason=why;
      FlattenAll();
      PrintFormat("PORTFOLIO: daily drawdown limit hit [%s] - flat & locked until next day", why);
   }
}
//------------------------------------------------------------------
// DAILY PROFIT TARGET (lock-in): when the day's gain from start-of-
// day equity reaches the % and/or $ target, flatten everything and
// lock trading until the next day. Uses EQUITY for the trigger (so
// floating profit counts the moment it exists) - flattening then
// converts it to BALANCE, which is what actually locks it in.
// Shares the same lock flag as the DD engine (g_ddLocked), so all
// strategies' EntryAllowed() checks respect it automatically.
//------------------------------------------------------------------
void CheckDailyProfitTarget()
{
   if(!InpUseDailyProfitTarget) return;
   if(g_ddLocked) return;
   if(g_dayStartEquity<=0) return;

   double eq  =AccountInfoDouble(ACCOUNT_EQUITY);
   double gain=eq-g_dayStartEquity;

   bool hit=false; string why="";
   if(InpDailyProfitPct>0 && gain>=g_dayStartEquity*InpDailyProfitPct/100.0)
   { hit=true; why=StringFormat("+%.1f%% day target",InpDailyProfitPct); }
   if(!hit && InpDailyProfitMoney>0 && gain>=InpDailyProfitMoney)
   { hit=true; why=StringFormat("+$%.0f day target",InpDailyProfitMoney); }

   if(hit)
   {
      g_ddLocked=true; g_ddReason=why;
      FlattenAll();
      PrintFormat("PORTFOLIO: daily profit target hit [%s] gain=%.2f - profits locked in, flat until next day", why, gain);
   }
}

//==================================================================
//  DASHBOARD
//==================================================================
#define DB_BG C'24,26,32'
#define DB_CARD C'30,33,41'
#define DB_BORD C'62,66,78'
#define DB_TXT C'222,226,232'
#define DB_MUT C'150,156,168'
#define DB_GRN C'82,214,120'
#define DB_RED C'236,92,92'
#define DB_AMB C'240,182,72'
#define DB_ACC C'92,150,240'

void DBRect(string n,int x,int y,int w,int h,color bg,color bord)
{
   if(ObjectFind(0,n)<0) ObjectCreate(0,n,OBJ_RECTANGLE_LABEL,0,0,0);
   ObjectSetInteger(0,n,OBJPROP_CORNER,InpDashCorner);
   ObjectSetInteger(0,n,OBJPROP_XDISTANCE,x); ObjectSetInteger(0,n,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,n,OBJPROP_XSIZE,w); ObjectSetInteger(0,n,OBJPROP_YSIZE,h);
   ObjectSetInteger(0,n,OBJPROP_BGCOLOR,bg);
   ObjectSetInteger(0,n,OBJPROP_BORDER_TYPE,BORDER_FLAT);
   ObjectSetInteger(0,n,OBJPROP_COLOR,bord);
   ObjectSetInteger(0,n,OBJPROP_BACK,false);
   ObjectSetInteger(0,n,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,n,OBJPROP_HIDDEN,true);
}
void DBText(string n,int x,int y,string txt,color clr,int size)
{
   if(ObjectFind(0,n)<0) ObjectCreate(0,n,OBJ_LABEL,0,0,0);
   ObjectSetInteger(0,n,OBJPROP_CORNER,InpDashCorner);
   ObjectSetInteger(0,n,OBJPROP_ANCHOR,ANCHOR_LEFT_UPPER);
   ObjectSetInteger(0,n,OBJPROP_XDISTANCE,x); ObjectSetInteger(0,n,OBJPROP_YDISTANCE,y);
   ObjectSetString(0,n,OBJPROP_TEXT,txt);
   ObjectSetInteger(0,n,OBJPROP_COLOR,clr);
   ObjectSetString(0,n,OBJPROP_FONT,"Consolas");
   ObjectSetInteger(0,n,OBJPROP_FONTSIZE,size);
   ObjectSetInteger(0,n,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,n,OBJPROP_HIDDEN,true);
}
void DBBar(string n,int x,int y,int w,int h,double frac,color fg)
{
   DBRect(n+"bg",x,y,w,h,DB_BG,DB_BORD);
   if(frac<0) frac=0; if(frac>1) frac=1;
   int fw=(int)MathRound(w*frac); if(fw<1 && frac>0) fw=1;
   DBRect(n+"fg",x,y,fw,h,fg,fg);
}
color DBBarColor(double frac){ if(frac>=0.9) return DB_RED; if(frac>=0.7) return DB_AMB; return DB_GRN; }

void StratRow(int idx,int x,int y,string name,string sym,bool on,int dir,int pend,double pl)
{
   string p = "-";
   if(dir>0) p="LONG"; else if(dir<0) p="SHORT"; else if(pend>0) p="pend";
   string tag="DB_s"+(string)idx+"_";
   DBText(tag+"n",x,      y, StringFormat("%-9s",name), on?DB_TXT:DB_MUT, 9);
   DBText(tag+"s",x+86,   y, StringFormat("%-8s",sym),  DB_MUT, 9);
   DBText(tag+"p",x+168,  y, StringFormat("%-5s",p),    dir>0?DB_GRN:(dir<0?DB_RED:DB_MUT), 9);
   DBText(tag+"l",x+220,  y, StringFormat("%8.2f",pl),  pl>0?DB_GRN:(pl<0?DB_RED:DB_MUT), 9);
}

void UpdateDashboard()
{
   int X=InpDashX, Y=InpDashY, W=316;
   double bal=AccountInfoDouble(ACCOUNT_BALANCE);
   double eq =AccountInfoDouble(ACCOUNT_EQUITY);
   double flo=eq-bal;
   double dayPL=eq-g_dayStartEquity;

   DBRect("DB_card",X,Y,W,405,DB_CARD,DB_BORD);
   DBRect("DB_title",X,Y,W,22,DB_ACC,DB_ACC);
   DBText("DB_ttl",X+10,Y+4,"PORTFOLIO  EA   v2.17",(color)C'12,16,24',10);

   int cx=X+14, yy=Y+30, st=17;
   DBText("DB_bal",cx,yy,StringFormat("Balance    %12.2f",bal),DB_TXT,9); yy+=st;
   DBText("DB_eq", cx,yy,StringFormat("Equity     %12.2f",eq), DB_TXT,9); yy+=st;
   DBText("DB_flo",cx,yy,StringFormat("Floating   %12.2f",flo),flo>=0?DB_GRN:DB_RED,9); yy+=st;
   DBText("DB_day",cx,yy,StringFormat("Day P/L    %12.2f",dayPL),dayPL>=0?DB_GRN:DB_RED,9); yy+=st+3;

   // start-of-day DD
   double sLim=PF_EffLimit(InpDD_StartMoney,InpDD_StartPct,g_dayStartEquity);
   double sUsed=MathMax(0.0,g_dayStartEquity-eq);
   double sFrac=(sLim>0)?sUsed/sLim:0.0;
   DBText("DB_ddsl",cx,yy, InpUseDD_StartDay? StringFormat("DD day   %7.0f / %-7.0f",sUsed,sLim):"DD day   off", DB_MUT,9); yy+=15;
   DBBar("DB_ddsb",cx,yy,W-28,7, InpUseDD_StartDay?sFrac:0.0, DBBarColor(sFrac)); yy+=13;

   // intraday DD
   double iLim=PF_EffLimit(InpDD_IntraMoney,InpDD_IntraPct,g_dayPeakEquity);
   double iUsed=MathMax(0.0,g_dayPeakEquity-eq);
   double iFrac=(iLim>0)?iUsed/iLim:0.0;
   DBText("DB_ddil",cx,yy, InpUseDD_Intraday? StringFormat("DD intra %7.0f / %-7.0f",iUsed,iLim):"DD intra off", DB_MUT,9); yy+=15;
   DBBar("DB_ddib",cx,yy,W-28,7, InpUseDD_Intraday?iFrac:0.0, DBBarColor(iFrac)); yy+=13;

   // lots
   double lUsed=PF_TotalOpenLots(); double lLim=InpMaxTotalLots;
   double lFrac=(lLim>0)?lUsed/lLim:0.0;
   DBText("DB_lotl",cx,yy, (lLim>0)? StringFormat("Lots     %7.2f / %-7.2f",lUsed,lLim):StringFormat("Lots     %7.2f  (no cap)",lUsed), DB_MUT,9); yy+=15;
   DBBar("DB_lotb",cx,yy,W-28,7, lFrac, DBBarColor(lFrac)); yy+=15;

   // status
   string stat = g_ddLocked? ("LOCKED ("+g_ddReason+")") : "ACTIVE";
   DBText("DB_stat",cx,yy, StringFormat("Status  %s",stat), g_ddLocked?DB_RED:DB_GRN,9); yy+=st+2;

   DBRect("DB_div",cx,yy,W-28,1,DB_BORD,DB_BORD); yy+=6;
   DBText("DB_hdr",cx,yy,"STRATEGY  SYMBOL   POS      P/L",DB_MUT,9); yy+=16;

   StratRow(1,cx,yy,g_sd.Name(),g_sd.Sym(),g_sd.IsEnabled(),g_sd.PosDir(),g_sd.CountPending(),g_sd.OpenPL()); yy+=st;
   StratRow(2,cx,yy,g_gs.Name(),g_gs.Sym(),g_gs.IsEnabled(),g_gs.PosDir(),g_gs.CountPending(),g_gs.OpenPL()); yy+=st;
   StratRow(3,cx,yy,g_fb.Name(),g_fb.Sym(),g_fb.IsEnabled(),g_fb.PosDir(),g_fb.CountPending(),g_fb.OpenPL()); yy+=st;
   StratRow(4,cx,yy,g_mr.Name(),g_mr.Sym(),g_mr.IsEnabled(),g_mr.PosDir(),g_mr.CountPending(),g_mr.OpenPL()); yy+=st;
   StratRow(5,cx,yy,"LH-"+g_lhA.Sym(),g_lhA.Sym(),g_lhA.IsEnabled(),g_lhA.PosDir(),g_lhA.CountPending(),g_lhA.OpenPL()); yy+=st;
   StratRow(6,cx,yy,"LH-"+g_lhB.Sym(),g_lhB.Sym(),g_lhB.IsEnabled(),g_lhB.PosDir(),g_lhB.CountPending(),g_lhB.OpenPL());
}

//==================================================================
//  ORCHESTRATION
//==================================================================
int OnInit()
{
   // Safety: ORB with hard close disabled + TP mode NONE means positions
   // could only ever exit at SL (100% losing exits). Refuse this combo.
   if(InpFB_Enable && !InpFB_UseHardClose && InpFB_TpMode==FB_TP_NONE)
   {
      Print("PORTFOLIO INVALID CONFIG: ORB hard close disabled + TP mode NONE - positions could only exit at SL. Set a TP mode or enable hard close.");
      return INIT_PARAMETERS_INCORRECT;
   }

   g_sd.Init(); g_gs.Init(); g_fb.Init(); g_mr.Init();
   g_lhA.Init(InpLHA_Symbol, InpLHA_Magic, InpLHA_Enable, InpLHA_StopLossPts, InpLHA_FixedLots, InpLHA_UseFixedLots);
   g_lhB.Init(InpLHB_Symbol, InpLHB_Magic, InpLHB_Enable, InpLHB_StopLossPts, InpLHB_FixedLots, InpLHB_UseFixedLots);
   UpdateDayState();
   PrintFormat("Portfolio EA v2.17 | Risk=%s | SD:%s GS:%s ORB:%s(%s) MR:%s | LH-A:%s(%s) LH-B:%s(%s) RRR=%.2f | MarginSafety=%.0f%%",
      (InpRiskMode==PF_RISK_FIXED_DOLLAR? "$"+DoubleToString(InpFixedDollar,0) : DoubleToString(InpRiskPercent,2)+"%"),
      (InpSD_Enable?InpSD_Symbol:"off"), (InpGS_Enable?InpGS_Symbol:"off"),
      (InpFB_Enable?InpFB_Symbol:"off"),
      (InpFB_UseHardClose?"hard close":"overnight to SL/TP"),
      (InpMR_Enable?InpMR_Symbol:"off"),
      (InpLH_Enable&&InpLHA_Enable?InpLHA_Symbol:"off"),
      (InpLHA_UseFixedLots?DoubleToString(InpLHA_FixedLots,2)+" lots (fixed)":"shared risk (margin-aware)"),
      (InpLH_Enable&&InpLHB_Enable?InpLHB_Symbol:"off"),
      (InpLHB_UseFixedLots?DoubleToString(InpLHB_FixedLots,2)+" lots (fixed)":"shared risk (margin-aware)"),
      InpLH_RRR, InpMarginSafetyPct);
   if(InpUseTimer) EventSetTimer(1);
   return INIT_SUCCEEDED;
}
void OnDeinit(const int reason)
{
   EventKillTimer();
   g_sd.Deinit(); g_fb.Deinit(); g_mr.Deinit();
   g_lhA.Deinit(); g_lhB.Deinit();
   ObjectsDeleteAll(0,"DB_");
}
void ProcessAll()
{
   if(g_busy) return;
   g_busy=true;
   UpdateDayState();
   CheckDailyDD();
   PF_MaybeHeartbeat();   // [v2.15] periodic status snapshot
   CheckDailyProfitTarget();
   g_sd.Process();
   g_gs.Process();
   g_fb.Process();
   g_mr.Process();
   g_lhA.Process();
   g_lhB.Process();
   if(InpShowDash) UpdateDashboard();
   g_busy=false;
}
void OnTick()  { ProcessAll(); }
void OnTimer() { ProcessAll(); }
//+------------------------------------------------------------------+