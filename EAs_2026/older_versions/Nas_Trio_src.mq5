//+------------------------------------------------------------------+
//| NAS100_Trio_EA.mq5                                                |
//| v3.00  -- standalone trio, single symbol, backtest-optimised      |
//|                                                                    |
//| THREE strategies, ONE risk/gating engine, ONE symbol (the chart):  |
//|   1. VaultBreak - noise-area breakout              (M30, long)    |
//|   2. VwapADX    - VWAP pullback + ADX gate         (M1,  long)    |
//|   3. NightORB   - overnight-bias opening range     (M15, L+S)     |
//|                                                                    |
//| SmashDay and GoldSpring have been REMOVED -- this file is only the |
//| three strategies from the interview, for isolated testing.         |
//|                                                                    |
//| ALL TIMES ARE US CENTRAL. The EA converts the broker server clock  |
//| itself and verifies the conversion at startup.                     |
//|                                                                    |
//| The symbol is always the CHART symbol. Attach to NAS100.           |
//+------------------------------------------------------------------+
//
//  PERFORMANCE NOTES (why v3.00 backtests far faster than v2.01)
//  -------------------------------------------------------------
//  [P1] VWAP is now INCREMENTAL. v2.01 re-read every M1 bar since the
//       session anchor and re-summed from scratch on every evaluation.
//       On the M1 strategy that is ~960 bars re-summed up to 960 times a
//       day -- roughly half a million bar-reads per day, per symbol.
//       Now a running sum absorbs only the bars that are new.
//  [P2] Session ATR reads H1 bars instead of M5 where the session
//       boundaries allow it (they do by default). The session high/low
//       is IDENTICAL because 00:00 and 16:00 are whole hours, so the
//       bars nest exactly -- but it is 12x less data. The timeframe is
//       auto-selected from your actual session times.
//  [P3] DST boundary timestamps are computed once per calendar year
//       instead of on every single time conversion, and the server->CT
//       offset is cached per hour (it can only change on the hour).
//  [P4] The dashboard is skipped entirely in non-visual tester runs.
//       Creating and updating ~30 chart objects per tick was costing
//       more than all the strategy logic combined.
//  [P5] Trades-per-day is counted from an internal counter instead of
//       HistorySelect + a full deal-history scan on every bar.
//  [P6] Multiple ticks inside the same server second collapse to one
//       evaluation pass, and position management is skipped outright
//       when there are no open positions.
//
#property copyright "Built for Elyse"
#property version   "3.00"
#property strict

#include <Trade\Trade.mqh>

//====================================================================
//  ENUMS
//====================================================================
enum ERiskMode    { RISK_FIXED_LOT=0, RISK_FIXED_DOLLAR=1, RISK_PERCENT_EQUITY=2 };
enum EDebugMode   { DEBUG_OFF=0, DEBUG_ERRORS=1, DEBUG_NORMAL=2, DEBUG_VERBOSE=3 };
enum ETZMode      { TZ_US_DST=0, TZ_EU_DST=1, TZ_FIXED=2 };
enum ESessTF      { SESSTF_AUTO=0, SESSTF_H1=1, SESSTF_M15=2, SESSTF_M5=3 };
enum EStratStatus { STAT_DISABLED, STAT_WAITING, STAT_MONITORING, STAT_SIGNAL,
                    STAT_BLOCKED, STAT_ACTIVE, STAT_COOLDOWN, STAT_ERROR };

//====================================================================
//  INPUTS
//====================================================================
input group "========== GENERAL =========="
input bool       InpEnableEA     = true;          // Master on/off
input EDebugMode InpDebugMode    = DEBUG_NORMAL;  // Log verbosity (use DEBUG_OFF for the fastest backtests)
input int        InpMaxOpenPos   = 0;             // Max open positions across all three (0 = no cap)
input int        InpSlippagePts  = 30;            // Max deviation, broker points
input int        InpTimerSeconds = 1;             // Live evaluation interval, seconds (0 = chart ticks only)

input group "========== RISK MANAGEMENT =========="
input ERiskMode InpRiskMode        = RISK_FIXED_LOT;  // Spec uses fixed contracts -> Fixed Lot is the faithful mode
input double    InpFixedLot        = 0.10;            // RiskMode = Fixed Lot
input double    InpFixedDollarRisk = 1000.0;          // RiskMode = Fixed $ Risk
input double    InpRiskPercent     = 1.0;             // RiskMode = % of Equity
input int       InpMinRiskPts      = 20;              // Reject entries with a stop tighter than this (0 = off)

input group "========== FILTERS / PROTECTION =========="
input bool   InpUseSpreadFilter      = true;   // Block entries on wide spread
input int    InpMaxSpreadPts         = 40;     // Max spread, broker points
input bool   InpUseDailyLossLimit    = false;  // Stop after this much daily loss
input double InpDailyLossLimitPct    = 3.0;    // % of today's starting equity
input bool   InpUseDailyProfitTarget = false;  // Stop after this much daily gain
input double InpDailyProfitTargetPct = 3.0;    // % of today's starting equity
input bool   InpUsePropFirm          = false;  // Prop-firm drawdown guard
input bool   InpPF_ManualStartBal    = false;  // false = auto-capture on first ever run
input double InpPF_StartBalance      = 10000.0;// Used only when the above is true
input double InpPF_MaxDrawdownPct    = 10.0;   // Max drawdown from the reference (0 = off)
input bool   InpPF_FlattenOnBreach   = true;   // Close everything on breach
input bool   InpUseCashTarget        = false;  // Stop opening trades at a $ gain
input double InpCashTarget           = 500.0;  // $ gained from the reference

input group "========== TIME ZONE (all strategy times are US CENTRAL) =========="
input ETZMode InpTZMode        = TZ_US_DST;  // Broker server clock behaviour
input int     InpTZServerUTC   = 2;          // Broker server UTC offset in WINTER (GMT+2/+3 broker = 2)
input bool    InpTZSelfCheck   = true;       // Verify the conversion at startup
input bool    InpTZFailOnBadTZ = true;       // Refuse to start if verification fails

input group "========== SHARED SESSION / ATR =========="
input string   InpAnchor     = "00:00";      // Session anchor, CT (session open price + VWAP start)
input string   InpSessStart  = "00:00";      // ATR session START, CT (spec: midnight)
input string   InpSessEnd    = "16:00";      // ATR session END,   CT (spec: 4pm Central)
input int      InpATRPeriod  = 14;           // Wilder ATR period over CT sessions
input int      InpATRSMA     = 15;           // SMA of that ATR over this many sessions
input ESessTF  InpSessTF     = SESSTF_AUTO;  // Bars used to rebuild sessions (AUTO picks the coarsest exact fit)

input group "========== 1. VAULT BREAK (M30, long) =========="
input bool            InpVB_Enable    = true;
input ENUM_TIMEFRAMES InpVB_Timeframe = PERIOD_M30;
input string          InpVB_Start     = "10:00";   // Entry window start (CT)
input string          InpVB_End       = "14:30";   // Entry window end AND time exit (CT)
input double          InpVB_NoiseMult = 0.30;      // Noise-up = session open + mult x ATR average
input bool            InpVB_UseVWAP   = true;      // Require close above VWAP
input double          InpVB_TP        = 40.0;      // Take profit, INDEX POINTS (NQ $800 / $20 = 40)
input double          InpVB_SL        = 75.0;      // Stop loss, INDEX POINTS (NQ $1500 / $20 = 75)
input int             InpVB_MaxTrades = 3;         // Max trades per day
input long            InpVB_Magic     = 770011;

input group "========== 2. VWAP PULLBACK + ADX (M1, long) =========="
input bool            InpVW_Enable    = true;
input ENUM_TIMEFRAMES InpVW_Timeframe = PERIOD_M1;
input string          InpVW_ORStart   = "08:30";   // Opening range start (CT)
input string          InpVW_OREnd     = "09:00";   // Opening range end (CT)
input string          InpVW_LastEntry = "15:30";   // Last entry (CT)
input string          InpVW_Exit      = "15:55";   // Time exit (CT)
input int             InpVW_ADXPeriod = 14;
input double          InpVW_ADXMin    = 20.0;      // ADX must be above
input bool            InpVW_ADXNotInc = true;      // ADX must NOT be increasing vs the previous bar
input int             InpVW_TPBars    = 5;         // TP = highest high of the last N bars
input int             InpVW_SLBars    = 20;        // SL = lowest low of the last N bars
input int             InpVW_MaxTrades = 1;         // Max trades per day
input long            InpVW_Magic     = 770012;

input group "========== 3. OVERNIGHT BIAS ORB (M15, long + short) =========="
input bool            InpNO_Enable    = true;
input ENUM_TIMEFRAMES InpNO_Timeframe = PERIOD_M15;
input string          InpNO_ONStart   = "23:00";   // Overnight range start (CT, previous day)
input string          InpNO_ONEnd     = "08:30";   // Overnight range end = cash open (CT)
input int             InpNO_ORMinutes = 15;        // Opening range length, minutes
input double          InpNO_BiasFrac  = 0.3333;    // Top/bottom fraction that sets the bias
input string          InpNO_Exit      = "14:30";   // Time exit (CT)
input int             InpNO_ADXPeriod = 14;
input double          InpNO_ADXMin    = 20.0;      // ADX must be above
input double          InpNO_SLMult    = 0.30;      // SL distance = mult x ATR average
input double          InpNO_RR        = 3.0;       // TP = RR x SL distance
input bool            InpNO_AllowLong = true;
input bool            InpNO_AllowShort= true;
input int             InpNO_MaxTrades = 1;         // Max trades per day
input long            InpNO_Magic     = 770013;

input group "========== DASHBOARD =========="
input bool             InpShowDash   = true;   // Automatically disabled in non-visual tester runs
input ENUM_BASE_CORNER InpDashCorner = CORNER_LEFT_UPPER;
input int              InpDashX      = 12;
input int              InpDashY      = 22;
input bool             InpClampStops = true;   // Clamp SL/TP to the broker stops level instead of skipping

//====================================================================
//  GLOBAL STATE
//====================================================================
string   g_sym;
bool     g_dashOn = false;          // [P4] resolved once in OnInit
bool     g_busy   = false;
datetime g_lastPassSecond = 0;      // [P6]
datetime g_tfStampVB = 0, g_tfStampVW = 0, g_tfStampNO = 0;   // [P6] bar-rollover stamps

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

string GVPrefix() { return "NASTRIO_" + IntegerToString((long)AccountInfoInteger(ACCOUNT_LOGIN)) + "_"; }

void DLog(EDebugMode lvl, string tag, string msg)
{
   if((int)InpDebugMode < (int)lvl) return;
   PrintFormat("[%s] %s", tag, msg);
}

//====================================================================
//  TIME CONVERSION  -- [P3] cached
//
//  Two separate clocks, never to be conflated:
//    1. The BROKER's clock (may follow US DST, EU DST, or nothing).
//    2. US Central, which always follows US DST.
//  DST boundary timestamps are derived once per calendar year, and the
//  resulting server->CT offset is cached per hour. A DST transition can
//  only ever land on an hour boundary, so hour-granularity caching is
//  exact, not an approximation.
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
   g_dstCache[slot].usStart = TZ_NthSunday(year, 3, 2)   + 8 * 3600;  // 2nd Sun Mar 02:00 CST = 08:00 UTC
   g_dstCache[slot].usEnd   = TZ_NthSunday(year, 11, 1)  + 7 * 3600;  // 1st Sun Nov 02:00 CDT = 07:00 UTC
   g_dstCache[slot].euStart = TZ_NthSunday(year, 3, -1)  + 3600;      // last Sun Mar 01:00 UTC
   g_dstCache[slot].euEnd   = TZ_NthSunday(year, 10, -1) + 3600;      // last Sun Oct 01:00 UTC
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

// Two-pass so the offset is self-consistent. A single-pass guess using the
// winter offset flips its own answer in the final hour before the autumn
// fall-back and returns a timestamp one hour late.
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

long g_ctOffCacheHour = LONG_MIN;   // server hour the cached offset belongs to
long g_ctOffCacheSecs = 0;          // server - CT, in seconds

long TZ_CTOffsetSeconds(datetime t)
{
   long hr = (long)t / 3600;
   if(hr == g_ctOffCacheHour) return g_ctOffCacheSecs;
   datetime u  = TZ_ServerToUTC_Raw(t);
   datetime ct = (datetime)((long)u - 6 * 3600 + (TZ_IsUSDST(u) ? 3600 : 0));
   g_ctOffCacheHour = hr;
   g_ctOffCacheSecs = (long)t - (long)ct;
   return g_ctOffCacheSecs;
}

datetime TZ_ServerToCT(datetime t) { return (datetime)((long)t - TZ_CTOffsetSeconds(t)); }

int      CT_Minutes(datetime srv)  { long ct = (long)TZ_ServerToCT(srv); return (int)((ct % 86400) / 60); }
long     CT_DayId(datetime srv)    { return (long)TZ_ServerToCT(srv) / 86400; }
datetime CT_DayStart(datetime srv) { long ct = (long)TZ_ServerToCT(srv); return (datetime)((long)srv - (ct % 86400)); }
datetime CT_TimeOf(datetime srv, int minutes) { return CT_DayStart(srv) + (datetime)(minutes * 60); }

//--------------------------------------------------------------------
//  Startup verification: MT5 daily bars open at 00:00 SERVER time,
//  which on a NY-close broker is 16:00 Central. If it is not, the
//  time-zone inputs do not describe this broker.
//--------------------------------------------------------------------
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

   datetime d1 = iTime(g_sym, PERIOD_D1, 1);
   if(d1 <= 0) { Print("[TZ] No daily bar yet - alignment check skipped."); return true; }

   int ctMin = CT_Minutes(d1);
   PrintFormat("[TZ] Broker daily bar opens at %02d:%02d Central.", ctMin / 60, ctMin % 60);
   if(ctMin == 16 * 60) { Print("[TZ] PASS - daily bar alignment confirms the configuration."); return true; }

   PrintFormat("[TZ] *** MISMATCH *** A NY-close broker's daily bar must open at 16:00 Central; yours opens at "
               "%02d:%02d, so every session time is shifted by %d minutes. Adjust InpTZServerUTC / InpTZMode "
               "until this reads 16:00.", ctMin / 60, ctMin % 60, ctMin - 16 * 60);
   return false;
}

//====================================================================
//  SMALL HELPERS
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

double Pt()   { return SymbolInfoDouble(g_sym, SYMBOL_POINT); }
int    Dg()   { return (int)SymbolInfoInteger(g_sym, SYMBOL_DIGITS); }
double Ask_() { return SymbolInfoDouble(g_sym, SYMBOL_ASK); }
double Bid_() { return SymbolInfoDouble(g_sym, SYMBOL_BID); }

double MinStopDist()
{
   long lvl = MathMax(SymbolInfoInteger(g_sym, SYMBOL_TRADE_STOPS_LEVEL),
                      SymbolInfoInteger(g_sym, SYMBOL_TRADE_FREEZE_LEVEL));
   return (double)lvl * Pt();
}

bool IsOurMagic(long m) { return (m == InpVB_Magic || m == InpVW_Magic || m == InpNO_Magic); }

int TotalOpenPositions()
{
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i); if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) == g_sym && IsOurMagic(PositionGetInteger(POSITION_MAGIC))) n++;
   }
   return n;
}

//====================================================================
//  RISK ENGINE
//====================================================================
double NormLot(double lots)
{
   double mn = SymbolInfoDouble(g_sym, SYMBOL_VOLUME_MIN);
   double mx = SymbolInfoDouble(g_sym, SYMBOL_VOLUME_MAX);
   double st = SymbolInfoDouble(g_sym, SYMBOL_VOLUME_STEP);
   if(st <= 0.0) st = 0.01;
   lots = MathFloor(lots / st) * st;
   return MathMin(MathMax(lots, mn), mx);
}

double CalcLots(double entry, double sl, string tag)
{
   if(InpRiskMode == RISK_FIXED_LOT) return NormLot(InpFixedLot);

   double slDist = MathAbs(entry - sl);
   if(slDist <= 0.0) { DLog(DEBUG_ERRORS, tag, "Lot calc FAILED: stop distance is zero."); return 0.0; }

   double pt = Pt();
   if(InpMinRiskPts > 0 && slDist < InpMinRiskPts * pt)
   {
      DLog(DEBUG_NORMAL, tag, StringFormat("Entry REJECTED: stop distance %.1f pts is under the %d-point minimum. "
                                           "Sizing off a stop this tight would over-leverage badly.",
                                           slDist / pt, InpMinRiskPts));
      return 0.0;
   }

   double riskMoney = (InpRiskMode == RISK_FIXED_DOLLAR)
                        ? InpFixedDollarRisk
                        : AccountInfoDouble(ACCOUNT_EQUITY) * InpRiskPercent / 100.0;
   if(riskMoney <= 0.0) { DLog(DEBUG_ERRORS, tag, "Lot calc FAILED: risk amount <= 0."); return 0.0; }

   double tickVal  = SymbolInfoDouble(g_sym, SYMBOL_TRADE_TICK_VALUE);
   double tickSize = SymbolInfoDouble(g_sym, SYMBOL_TRADE_TICK_SIZE);
   if(tickVal <= 0.0 || tickSize <= 0.0)
   { DLog(DEBUG_ERRORS, tag, "Lot calc FAILED: invalid tick value/size."); return 0.0; }

   double moneyPerLot = (slDist / tickSize) * tickVal;
   if(moneyPerLot <= 0.0) { DLog(DEBUG_ERRORS, tag, "Lot calc FAILED: money-per-lot <= 0."); return 0.0; }

   double lots = NormLot(riskMoney / moneyPerLot);
   if(lots <= 0.0)
   {
      PrintFormat("[%s] Lot calculation failed: risk=%.2f stopDist=%.5f min=%.2f max=%.2f step=%.2f",
                  tag, riskMoney, slDist, SymbolInfoDouble(g_sym, SYMBOL_VOLUME_MIN),
                  SymbolInfoDouble(g_sym, SYMBOL_VOLUME_MAX), SymbolInfoDouble(g_sym, SYMBOL_VOLUME_STEP));
      return 0.0;
   }
   return lots;
}

bool SpreadOK(string tag)
{
   if(!InpUseSpreadFilter) return true;
   long sp = SymbolInfoInteger(g_sym, SYMBOL_SPREAD);
   if(sp > InpMaxSpreadPts)
   {
      DLog(DEBUG_NORMAL, tag, StringFormat("Entry BLOCKED: spread %d > max %d pts", (int)sp, InpMaxSpreadPts));
      return false;
   }
   return true;
}

bool CanEnter(string tag)
{
   if(!InpEnableEA)  return false;
   if(g_dailyLocked) { DLog(DEBUG_NORMAL, tag, "Entry BLOCKED: daily lock (" + g_dailyLockReason + ")."); return false; }
   if(g_pfLocked)    { DLog(DEBUG_NORMAL, tag, "Entry BLOCKED: prop lock (" + g_pfLockReason + ")."); return false; }
   if(!SpreadOK(tag)) return false;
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
      if(PositionGetString(POSITION_SYMBOL) != g_sym || !IsOurMagic(PositionGetInteger(POSITION_MAGIC))) continue;
      CTrade tr; tr.SetDeviationInPoints(InpSlippagePts); tr.PositionClose(t);
   }
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong t = OrderGetTicket(i); if(t == 0) continue;
      if(OrderGetString(ORDER_SYMBOL) != g_sym || !IsOurMagic(OrderGetInteger(ORDER_MAGIC))) continue;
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
//  [P1] INCREMENTAL VWAP
//
//  v2.01 recomputed the whole session VWAP from scratch on every call:
//  CopyRates of every M1 bar since the anchor, then a full re-sum. On
//  the M1 strategy that is O(n^2) across a session. Here a running
//  price-volume sum absorbs only the bars that have appeared since the
//  last call, so a session costs O(n) in total.
//====================================================================
class CVwapAccum
{
   long     m_day;
   datetime m_lastBar;
   double   m_pv, m_v;
public:
   void Reset() { m_day = -1; m_lastBar = 0; m_pv = 0.0; m_v = 0.0; }

   // VWAP of M1 bars opening in [anchorServer, uptoInclusive]
   double Value(datetime anchorServer, datetime uptoInclusive, long dayId)
   {
      if(dayId != m_day) { m_day = dayId; m_lastBar = 0; m_pv = 0.0; m_v = 0.0; }

      datetime from = (m_lastBar == 0) ? anchorServer : m_lastBar + 60;
      if(uptoInclusive >= from)
      {
         MqlRates r[];
         int n = CopyRates(g_sym, PERIOD_M1, from, uptoInclusive, r);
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
//  [P2] CT-SESSION ATR
//
//  The spec measures each session's true range from 00:00 to 16:00
//  CENTRAL, Wilder-smooths over 14 sessions, then takes a simple
//  15-period average of that ATR.
//
//  iATR(PERIOD_D1) cannot express this: on a NY-close broker the daily
//  bar runs 16:00 -> 16:00 CT, so it folds in the evening and Asian
//  hours the spec deliberately excludes. That INFLATES the ATR, which
//  pushes the VaultBreak noise barrier too high and the NightORB stop
//  too wide.
//
//  Speed: the session high/low is identical whether rebuilt from H1,
//  M15 or M5 bars, as long as the session boundaries are whole multiples
//  of that timeframe -- the bars nest exactly. With the default 00:00
//  and 16:00 boundaries H1 qualifies, which is 12x less data than M5.
//  SESSTF_AUTO picks the coarsest timeframe that still divides your
//  actual session times exactly.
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
   int    m_period, m_smaLen, m_startMin, m_endMin;
   long   m_cachedDay;
   double m_cachedVal;
   bool   m_warned;

public:
   void Init(int period, int smaLen, int startMin, int endMin)
   {
      m_period = period; m_smaLen = smaLen;
      m_startMin = startMin; m_endMin = endMin;
      m_cachedDay = -1; m_cachedVal = 0.0; m_warned = false;
   }

   // Cached per CT day, so the rebuild runs once a day at most.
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
      int n = CopyRates(g_sym, g_sessTF, from, to - 1, r);
      if(n <= 0)
      {
         if(!m_warned)
         {
            PrintFormat("[%s] SESSION ATR: CopyRates(%s) returned %d (error %d). About %d calendar days of history "
                        "are needed on %s.", tag, EnumToString(g_sessTF), n, GetLastError(), calDays, g_sym);
            m_warned = true;
         }
         return 0.0;
      }

      // --- bucket bars into CT sessions (arrays preallocated) -----------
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
            PrintFormat("[%s] SESSION ATR: only %d complete CT sessions reconstructed, need %d (ATR %d + SMA %d + 1). "
                        "Load more %s history on %s.", tag, cnt, need, m_period, m_smaLen, EnumToString(g_sessTF), g_sym);
            m_warned = true;
         }
         return 0.0;
      }

      // --- true range, then Wilder, then SMA of the ATR ------------------
      double prevAtr = 0.0, sumSeed = 0.0;
      double atrTail[]; ArrayResize(atrTail, m_smaLen); ArrayInitialize(atrTail, 0.0);
      int tailFilled = 0, tailPos = 0;

      for(int i = 1; i < cnt; i++)
      {
         double pc = cl[i-1];
         double a  = hi[i] - lo[i];
         double b  = MathAbs(hi[i] - pc);
         double c  = MathAbs(pc - lo[i]);
         double tr = MathMax(a, MathMax(b, c));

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
      DLog(DEBUG_NORMAL, tag, StringFormat("Session ATR %.2f  (%d sessions from %s bars, %02d:%02d-%02d:%02d CT, "
                                           "Wilder %d, SMA %d)", val, cnt, EnumToString(g_sessTF),
                                           m_startMin/60, m_startMin%60, m_endMin/60, m_endMin%60, m_period, tailFilled));
      return val;
   }
};

//====================================================================
//  DATA HELPERS
//====================================================================
bool GetRange(ENUM_TIMEFRAMES tf, datetime from, datetime to, double &hi, double &lo, string tag)
{
   MqlRates r[];
   int n = CopyRates(g_sym, tf, from, to, r);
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

bool GetFirstBar(ENUM_TIMEFRAMES tf, datetime from, datetime to, MqlRates &out, string tag)
{
   MqlRates r[];
   int n = CopyRates(g_sym, tf, from, to, r);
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
   if(CopyBuffer(h, 0, 1, 2, b) < 2) return false;   // b[0] last closed bar, b[1] the one before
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
   long            m_magic;
   ENUM_TIMEFRAMES m_tf;
   string          m_comment, m_name;
   bool            m_enabled;
   CTrade          m_trade;
   EStratStatus    m_status;
   string          m_statusMsg;
   datetime        m_lastBar;
   int             m_hADX;
   int             m_entriesToday;    // [P5] replaces the deal-history scan
   long            m_counterDay;

   void BaseInit(long magic, ENUM_TIMEFRAMES tf, string comment, string name, bool enabled)
   {
      m_magic = magic; m_tf = tf; m_comment = comment; m_name = name; m_enabled = enabled;
      m_trade.SetExpertMagicNumber((ulong)magic);
      m_trade.SetDeviationInPoints(InpSlippagePts);
      m_trade.SetTypeFillingBySymbol(g_sym);
      m_status = enabled ? STAT_WAITING : STAT_DISABLED;
      m_statusMsg = "";
      m_lastBar = 0; m_hADX = INVALID_HANDLE;
      m_entriesToday = 0; m_counterDay = -1;
   }

   bool NewBar()
   {
      datetime t = iTime(g_sym, m_tf, 0);
      if(t == 0 || t == m_lastBar) return false;
      m_lastBar = t;
      return true;
   }

   int CountPositions()
   {
      int n = 0;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong tk = PositionGetTicket(i); if(tk == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) == g_sym && PositionGetInteger(POSITION_MAGIC) == m_magic) n++;
      }
      return n;
   }

   void RollDay(long dayId)
   {
      if(dayId == m_counterDay) return;
      m_counterDay = dayId;
      m_entriesToday = 0;
   }

   void TimeExit(int exitMin)
   {
      if(PositionsTotal() == 0) return;                 // [P6]
      datetime now = TimeCurrent();
      int  ctMin = CT_Minutes(now);
      long dayId = CT_DayId(now);
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong tk = PositionGetTicket(i); if(tk == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) != g_sym || PositionGetInteger(POSITION_MAGIC) != m_magic) continue;
         datetime opened = (datetime)PositionGetInteger(POSITION_TIME);
         if(ctMin >= exitMin || CT_DayId(opened) != dayId)
         {
            if(m_trade.PositionClose(tk)) DLog(DEBUG_NORMAL, m_name, StringFormat("Time exit: closed #%I64u", tk));
            else PrintFormat("[%s] Time exit FAILED #%I64u retcode=%u", m_name, tk, m_trade.ResultRetcode());
         }
      }
   }

   // Clamp SL/TP to the broker stops level rather than discarding the trade.
   // The spec explicitly accepts trades whose target sits at or inside the
   // fill; refusing them silently removes a slice of the trade population.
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
      double ask = Ask_(), bid = Bid_();
      if(ask <= 0.0 || bid <= 0.0) return false;
      double price = buy ? ask : bid;

      if(!AdjustStops(buy, sl, tp, ask, bid, MinStopDist(), tag)) return false;
      int dg = Dg();
      sl = NormalizeDouble(sl, dg);
      tp = (tp > 0.0) ? NormalizeDouble(tp, dg) : 0.0;

      double lots = CalcLots(price, sl, tag);     // sized off the FINAL stop
      if(lots <= 0.0) return false;
      if(!CanEnter(tag)) { m_status = STAT_BLOCKED; m_statusMsg = "gate"; return false; }

      double margin;
      if(OrderCalcMargin(buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, g_sym, lots, price, margin))
         if(margin > AccountInfoDouble(ACCOUNT_MARGIN_FREE))
         { DLog(DEBUG_ERRORS, tag, StringFormat("Entry skipped: free margin short (%.2f needed).", margin)); return false; }

      bool ok = buy ? m_trade.Buy (lots, g_sym, 0.0, sl, tp, m_comment)
                    : m_trade.Sell(lots, g_sym, 0.0, sl, tp, m_comment);
      if(ok)
      {
         m_entriesToday++;
         PrintFormat("[%s] %s: %.2f lots  SL %.2f  TP %.2f", tag, buy ? "BUY" : "SELL", lots, sl, tp);
      }
      else PrintFormat("[%s] TRADE FAILED: retcode=%u (%s) comment='%s'", tag, m_trade.ResultRetcode(),
                       m_trade.ResultRetcodeDescription(), m_trade.ResultComment());
      return ok;
   }

public:
   void SetStatus(EStratStatus s, string msg = "") { m_status = s; m_statusMsg = msg; }
   EStratStatus Status() const { return m_status; }
   string Name()      { return m_name; }
   bool   IsEnabled() { return m_enabled; }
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

   double OpenPL()
   {
      if(PositionsTotal() == 0) return 0.0;
      double p = 0.0;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong tk = PositionGetTicket(i); if(tk == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) == g_sym && PositionGetInteger(POSITION_MAGIC) == m_magic)
            p += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      }
      return p;
   }

   void Deinit() { if(m_hADX != INVALID_HANDLE) IndicatorRelease(m_hADX); }
};

//====================================================================
//  1. VAULT BREAK  (M30, long only)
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
      if(!GetFirstBar(PERIOD_M1, anchor, anchor + 3600, b, "VaultBrk")) return false;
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
      BaseInit(InpVB_Magic, InpVB_Timeframe, "VB_v3", "VaultBrk", InpVB_Enable);
      m_day = -1; m_noiseUp = 0.0;
      m_vwap.Reset();
      if(!ParseHHMM(InpVB_Start, m_startMin) || !ParseHHMM(InpVB_End, m_endMin))
      { Print("[VaultBrk] Invalid time input - use HH:MM."); return false; }
      if(!m_enabled) return true;
      m_lastBar = iTime(g_sym, m_tf, 0);
      m_atr.Init(InpATRPeriod, InpATRSMA, g_sessStartMin, g_sessEndMin);
      return true;
   }

   void ManageExits() { TimeExit(m_endMin); }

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
      datetime t0 = iTime(g_sym, m_tf, 0);
      long dayId  = CT_DayId(t0);
      RollDay(dayId);

      int m = CT_Minutes(t0);
      if(m < m_startMin || m >= m_endMin) return;
      if(m_entriesToday >= InpVB_MaxTrades) return;
      if(CountPositions() > 0) return;
      if(!EnsureLevels(t0)) return;

      double c1 = iClose(g_sym, m_tf, 1);
      if(c1 <= m_noiseUp) return;

      if(InpVB_UseVWAP)
      {
         datetime anchor = CT_DayStart(t0) + (datetime)(g_anchorMin * 60);
         double v = m_vwap.Value(anchor, t0 - 60, dayId);
         if(v <= 0.0 || c1 <= v) { DLog(DEBUG_VERBOSE, "VaultBrk", "No signal: close not above VWAP."); return; }
      }

      double ask = Ask_();
      OpenMarket(true, ask - InpVB_SL, ask + InpVB_TP, "VaultBrk");
   }
};

//====================================================================
//  2. VWAP PULLBACK + ADX  (M1, long only)
//  Gate 1: close above the opening-range high   -> LATCHES
//  Gate 2: a later bar's low touches VWAP       -> LATCHES
//  Gate 3: a bar closes above VWAP              -> LATCHES
//  Gate 4: ADX above the minimum, not rising    -> re-evaluated
//
//  Gate 3 latching matters: the spec says that once the close-above-VWAP
//  has happened, if the only missing condition is ADX you wait for ADX.
//  Re-testing it every bar throws away setups that dip back under while
//  queued.
//====================================================================
class CVwapAdx : public CStratBase
{
   int        m_orStartMin, m_orEndMin, m_lastEntryMin, m_exitMin;
   long       m_day;
   bool       m_orValid, m_armed, m_touched, m_closedAbove;
   double     m_orHigh, m_orLow;
   CVwapAccum m_vwap;

public:
   bool Init()
   {
      BaseInit(InpVW_Magic, InpVW_Timeframe, "VW_v3", "VwapADX", InpVW_Enable);
      m_day = -1; m_orValid = false; m_armed = false; m_touched = false; m_closedAbove = false;
      m_orHigh = 0.0; m_orLow = 0.0;
      m_vwap.Reset();
      if(!ParseHHMM(InpVW_ORStart, m_orStartMin) || !ParseHHMM(InpVW_OREnd, m_orEndMin) ||
         !ParseHHMM(InpVW_LastEntry, m_lastEntryMin) || !ParseHHMM(InpVW_Exit, m_exitMin))
      { Print("[VwapADX] Invalid time input - use HH:MM."); return false; }
      if(!m_enabled) return true;
      m_lastBar = iTime(g_sym, m_tf, 0);
      m_hADX = iADX(g_sym, m_tf, InpVW_ADXPeriod);
      if(m_hADX == INVALID_HANDLE) { Print("[VwapADX] Failed to create the ADX handle."); return false; }
      return true;
   }

   void ManageExits() { TimeExit(m_exitMin); }

   void Process()
   {
      if(!m_enabled) { if(g_dashOn) SetStatus(STAT_DISABLED); return; }

      if(g_dashOn)
      {
         int m = CT_Minutes(TimeCurrent());
         if(CountPositions() > 0)      SetStatus(STAT_ACTIVE);
         else if(m_closedAbove)        SetStatus(STAT_SIGNAL, "waiting ADX");
         else if(m_armed && m_touched) SetStatus(STAT_SIGNAL, "armed");
         else if(m < m_orEndMin || m >= m_lastEntryMin) SetStatus(STAT_WAITING);
         else SetStatus(STAT_MONITORING);
      }

      if(!NewBar()) return;
      OnNewBar();
   }

   void OnNewBar()
   {
      datetime t0 = iTime(g_sym, m_tf, 0);
      long dayId  = CT_DayId(t0);
      if(dayId != m_day)
      {
         m_day = dayId;
         m_orValid = false; m_armed = false; m_touched = false; m_closedAbove = false;
         m_orHigh = 0.0; m_orLow = 0.0;
         RollDay(dayId);
      }

      int m = CT_Minutes(t0);
      if(m < m_orEndMin) return;                       // nothing to do before the range completes
      if(m >= m_exitMin) return;

      datetime dayStart = CT_DayStart(t0);

      if(!m_orValid)
      {
         double hi, lo;
         if(!GetRange(m_tf, dayStart + (datetime)(m_orStartMin * 60),
                      dayStart + (datetime)(m_orEndMin * 60) - 1, hi, lo, "VwapADX")) return;
         m_orHigh = hi; m_orLow = lo; m_orValid = true;
         DLog(DEBUG_NORMAL, "VwapADX", StringFormat("Opening range: high %.2f low %.2f", hi, lo));
      }

      if(CT_Minutes(iTime(g_sym, m_tf, 1)) < m_orEndMin) return;

      double c1 = iClose(g_sym, m_tf, 1);
      double l1 = iLow(g_sym, m_tf, 1);

      datetime anchor = dayStart + (datetime)(g_anchorMin * 60);
      double vwap = m_vwap.Value(anchor, t0 - 60, dayId);
      if(vwap <= 0.0) return;

      if(m_armed && !m_touched && l1 <= vwap)
      {
         m_touched = true;
         DLog(DEBUG_NORMAL, "VwapADX", "Pullback: price touched VWAP.");
      }
      if(!m_armed && c1 > m_orHigh)
      {
         m_armed = true;
         DLog(DEBUG_NORMAL, "VwapADX", "Armed: close above the opening-range high.");
      }
      if(m_armed && m_touched && !m_closedAbove && c1 > vwap)
      {
         m_closedAbove = true;
         DLog(DEBUG_NORMAL, "VwapADX", "Gates 1-3 latched. Waiting on ADX only.");
      }

      if(!m_closedAbove) return;
      if(m >= m_lastEntryMin) return;
      if(m_entriesToday >= InpVW_MaxTrades) return;
      if(CountPositions() > 0) return;
      if(!ADXOk(m_hADX, InpVW_ADXMin, InpVW_ADXNotInc)) return;

      int ih = iHighest(g_sym, m_tf, MODE_HIGH, InpVW_TPBars, 1);
      int il = iLowest (g_sym, m_tf, MODE_LOW,  InpVW_SLBars, 1);
      if(ih < 0 || il < 0) return;

      if(OpenMarket(true, iLow(g_sym, m_tf, il), iHigh(g_sym, m_tf, ih), "VwapADX"))
      {
         m_touched = false;        // a fresh VWAP touch is required for the next trade
         m_closedAbove = false;
      }
   }
};

//====================================================================
//  3. OVERNIGHT BIAS ORB  (M15, long + short)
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
      if(!GetRange(m_tf, from, openT - 1, hi, lo, "NightORB")) return false;
      MqlRates ob;
      if(!GetFirstBar(m_tf, openT, openT + 3600, ob, "NightORB")) return false;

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
      BaseInit(InpNO_Magic, InpNO_Timeframe, "NO_v3", "NightORB", InpNO_Enable);
      m_day = -1; m_biasDone = false; m_orValid = false; m_bias = 0; m_orHigh = 0.0; m_orLow = 0.0;
      if(!ParseHHMM(InpNO_ONStart, m_onStartMin) || !ParseHHMM(InpNO_ONEnd, m_onEndMin) ||
         !ParseHHMM(InpNO_Exit, m_exitMin))
      { Print("[NightORB] Invalid time input - use HH:MM."); return false; }
      m_orEndMin = m_onEndMin + InpNO_ORMinutes;
      if(!m_enabled) return true;
      m_lastBar = iTime(g_sym, m_tf, 0);
      m_hADX = iADX(g_sym, m_tf, InpNO_ADXPeriod);
      if(m_hADX == INVALID_HANDLE) { Print("[NightORB] Failed to create the ADX handle."); return false; }
      m_atr.Init(InpATRPeriod, InpATRSMA, g_sessStartMin, g_sessEndMin);
      return true;
   }

   void ManageExits() { TimeExit(m_exitMin); }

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
      datetime t0 = iTime(g_sym, m_tf, 0);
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

      if(!m_biasDone || m_bias == 0) return;      // middle third -> nothing more to do today

      if(!m_orValid && m >= m_orEndMin)
      {
         double hi, lo;
         datetime a = dayStart + (datetime)(m_onEndMin * 60);
         if(GetRange(m_tf, a, dayStart + (datetime)(m_orEndMin * 60) - 1, hi, lo, "NightORB"))
         {
            m_orHigh = hi; m_orLow = lo; m_orValid = true;
            DLog(DEBUG_NORMAL, "NightORB", StringFormat("Opening range: high %.2f low %.2f", hi, lo));
         }
      }
      if(!m_orValid) return;
      if(m >= m_exitMin) return;
      if(m_entriesToday >= InpNO_MaxTrades) return;
      if(CountPositions() > 0) return;
      if(CT_Minutes(iTime(g_sym, m_tf, 1)) < m_orEndMin) return;

      double c1 = iClose(g_sym, m_tf, 1);
      bool goLong  = (m_bias > 0 && InpNO_AllowLong  && c1 > m_orHigh);
      bool goShort = (m_bias < 0 && InpNO_AllowShort && c1 < m_orLow);
      if(!goLong && !goShort) return;
      if(!ADXOk(m_hADX, InpNO_ADXMin, false)) return;

      double atr = m_atr.Value(t0, "NightORB");
      if(atr <= 0.0) return;
      double dist = InpNO_SLMult * atr;

      if(goLong)
      {
         double ask = Ask_();
         OpenMarket(true, ask - dist, ask + dist * InpNO_RR, "NightORB");
      }
      else
      {
         double bid = Bid_();
         OpenMarket(false, bid + dist, bid - dist * InpNO_RR, "NightORB");
      }
   }
};

//====================================================================
//  INSTANCES
//====================================================================
CVaultBreak g_vb;
CVwapAdx    g_vw;
CNightOrb   g_no;

//====================================================================
//  DASHBOARD  -- [P4] skipped entirely in non-visual tester runs
//====================================================================
#define DB_CARD C'30,33,41'
#define DB_BORD C'62,66,78'
#define DB_TXT  C'222,226,232'
#define DB_MUT  C'150,156,168'
#define DB_GRN  C'82,214,120'
#define DB_RED  C'236,92,92'
#define DB_AMB  C'240,182,72'
#define DB_ACC  C'92,150,240'

void DBRect(string n, int x, int y, int w, int h, color bg, color bord)
{
   if(ObjectFind(0, n) < 0) ObjectCreate(0, n, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, n, OBJPROP_CORNER, InpDashCorner);
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, x); ObjectSetInteger(0, n, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, n, OBJPROP_XSIZE, w);     ObjectSetInteger(0, n, OBJPROP_YSIZE, h);
   ObjectSetInteger(0, n, OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, n, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, n, OBJPROP_COLOR, bord);
   ObjectSetInteger(0, n, OBJPROP_BACK, false);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
}

void DBText(string n, int x, int y, string txt, color clr, int size)
{
   if(ObjectFind(0, n) < 0) ObjectCreate(0, n, OBJ_LABEL, 0, 0, 0);
   ObjectSetInteger(0, n, OBJPROP_CORNER, InpDashCorner);
   ObjectSetInteger(0, n, OBJPROP_ANCHOR, ANCHOR_LEFT_UPPER);
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, x); ObjectSetInteger(0, n, OBJPROP_YDISTANCE, y);
   ObjectSetString (0, n, OBJPROP_TEXT, txt);
   ObjectSetInteger(0, n, OBJPROP_COLOR, clr);
   ObjectSetString (0, n, OBJPROP_FONT, "Consolas");
   ObjectSetInteger(0, n, OBJPROP_FONTSIZE, size);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
}

color StatusColor(EStratStatus s)
{
   switch(s)
   {
      case STAT_ACTIVE:     return DB_GRN;
      case STAT_SIGNAL:     return DB_AMB;
      case STAT_MONITORING: return DB_ACC;
      case STAT_BLOCKED:
      case STAT_ERROR:      return DB_RED;
   }
   return DB_MUT;
}

void StratRow(int idx, int x, int y, CStratBase &s)
{
   string tag = "DB_s" + (string)idx + "_";
   DBText(tag + "n",  x,       y,      StringFormat("%-9s", s.Name()), DB_TXT, 9);
   DBText(tag + "st", x + 86,  y,      s.StatusText(), StatusColor(s.Status()), 9);
   double pl = s.OpenPL();
   DBText(tag + "pl", x + 86,  y + 13, StringFormat("P/L %8.2f   entries %d", pl, s.EntriesToday()),
          pl >= 0 ? DB_GRN : DB_RED, 9);
}

void UpdateDashboard()
{
   int X = InpDashX, Y = InpDashY, W = 320, st = 16;
   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   double dayPL = eq - g_dayStartEquity;
   double dayPct = (g_dayStartEquity > 0.0) ? dayPL / g_dayStartEquity * 100.0 : 0.0;

   DBRect("DB_card",  X, Y, W, 300, DB_CARD, DB_BORD);
   DBRect("DB_title", X, Y, W, 22,  DB_ACC,  DB_ACC);
   DBText("DB_ttl", X + 10, Y + 4, "NAS100 TRIO  v3.00  " + g_sym, (color)C'12,16,24', 10);

   int cx = X + 14, yy = Y + 32;

   DBText("DB_ct", cx, yy, StringFormat("Central  %s", TimeToString(TZ_ServerToCT(TimeCurrent()), TIME_DATE|TIME_MINUTES)), DB_MUT, 9); yy += st + 2;
   DBText("DB_eq", cx, yy, StringFormat("Equity   %12.2f", eq), DB_TXT, 9); yy += st;
   DBText("DB_pl", cx, yy, StringFormat("Day P/L  %11.2f (%.2f%%)", dayPL, dayPct), dayPL >= 0 ? DB_GRN : DB_RED, 9); yy += st;

   string riskTxt = (InpRiskMode == RISK_FIXED_LOT)    ? StringFormat("fixed %.2f lots", InpFixedLot)
                  : (InpRiskMode == RISK_FIXED_DOLLAR) ? StringFormat("fixed $%.0f", InpFixedDollarRisk)
                                                       : StringFormat("%.2f%% equity", InpRiskPercent);
   DBText("DB_rk", cx, yy, "Risk     " + riskTxt, DB_TXT, 9); yy += st;
   DBText("DB_sp", cx, yy, StringFormat("Spread   %d pts (max %d, %s)", (int)SymbolInfoInteger(g_sym, SYMBOL_SPREAD),
          InpMaxSpreadPts, InpUseSpreadFilter ? "on" : "off"), DB_MUT, 9); yy += st;

   string lockTxt = g_pfLocked ? ("PROP LOCK: " + g_pfLockReason)
                  : g_dailyLocked ? ("DAILY LOCK: " + g_dailyLockReason) : "No locks active";
   DBText("DB_lk", cx, yy, lockTxt, (g_pfLocked || g_dailyLocked) ? DB_RED : DB_GRN, 9); yy += st + 6;

   DBRect("DB_div", cx, yy, W - 28, 1, DB_BORD, DB_BORD); yy += 8;
   StratRow(1, cx, yy, g_vb); yy += st + 15;
   StratRow(2, cx, yy, g_vw); yy += st + 15;
   StratRow(3, cx, yy, g_no);
}

//====================================================================
//  ORCHESTRATION
//====================================================================
void ProcessAll()
{
   if(g_busy) return;

   // [P6] Collapse repeat ticks inside the same server second. A new bar
   // always gets through: bar opens are checked first, and only when none
   // of the three timeframes has rolled over does the second-guard apply.
   datetime now = TimeCurrent();
   bool newBarAny = (iTime(g_sym, InpVB_Timeframe, 0) != g_tfStampVB) ||
                    (iTime(g_sym, InpVW_Timeframe, 0) != g_tfStampVW) ||
                    (iTime(g_sym, InpNO_Timeframe, 0) != g_tfStampNO);
   if(!newBarAny && now == g_lastPassSecond) return;

   g_tfStampVB = iTime(g_sym, InpVB_Timeframe, 0);
   g_tfStampVW = iTime(g_sym, InpVW_Timeframe, 0);
   g_tfStampNO = iTime(g_sym, InpNO_Timeframe, 0);
   g_lastPassSecond = now;

   g_busy = true;

   UpdateDayState();
   CheckDailyLimits();
   CheckPropFirm();

   // Exits always run, even with the master switch off, so a live trade is
   // never stranded past its exit time.
   if(PositionsTotal() > 0)
   {
      g_vb.ManageExits();
      g_vw.ManageExits();
      g_no.ManageExits();
   }

   if(InpEnableEA)
   {
      g_vb.Process();
      g_vw.Process();
      g_no.Process();
   }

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

   // [P4] the dashboard costs more than the strategies in a tester run
   g_dashOn = InpShowDash && (!(bool)MQLInfoInteger(MQL_TESTER) || (bool)MQLInfoInteger(MQL_VISUAL_MODE));

   InitPersistentState();

   if(!g_vb.Init()) { Print("FATAL: VaultBreak init failed."); return INIT_PARAMETERS_INCORRECT; }
   if(!g_vw.Init()) { Print("FATAL: VwapADX init failed.");    return INIT_PARAMETERS_INCORRECT; }
   if(!g_no.Init()) { Print("FATAL: NightORB init failed.");   return INIT_PARAMETERS_INCORRECT; }

   UpdateDayState();

   if(InpTZSelfCheck && !TZ_Verify() && InpTZFailOnBadTZ)
   {
      Print("FATAL: time-zone verification failed. Fix InpTZServerUTC / InpTZMode, or set InpTZFailOnBadTZ=false "
            "to override (not recommended - every session boundary would be shifted).");
      return INIT_PARAMETERS_INCORRECT;
   }

   if((ENUM_ACCOUNT_MARGIN_MODE)AccountInfoInteger(ACCOUNT_MARGIN_MODE) == ACCOUNT_MARGIN_MODE_RETAIL_NETTING)
      Print("WARNING: NETTING account - the three strategies will merge into one net position. Use HEDGING.");

   PrintFormat("NAS100 Trio v3.00 on %s | VB=%s(%s) VW=%s(%s) NO=%s(%s) | session ATR from %s bars | dashboard %s",
               g_sym,
               EnumToString(InpVB_Timeframe), InpVB_Enable ? "on" : "off",
               EnumToString(InpVW_Timeframe), InpVW_Enable ? "on" : "off",
               EnumToString(InpNO_Timeframe), InpNO_Enable ? "on" : "off",
               EnumToString(g_sessTF), g_dashOn ? "on" : "off (tester)");
   PrintFormat("Risk: %s | anchor %s CT | ATR session %s-%s CT (Wilder %d, SMA %d)",
               InpRiskMode == RISK_FIXED_LOT ? StringFormat("%.2f lots", InpFixedLot)
               : (InpRiskMode == RISK_FIXED_DOLLAR ? StringFormat("$%.0f per trade", InpFixedDollarRisk)
                                                   : StringFormat("%.2f%% of equity", InpRiskPercent)),
               InpAnchor, InpSessStart, InpSessEnd, InpATRPeriod, InpATRSMA);

   if(InpTimerSeconds > 0 && !(bool)MQLInfoInteger(MQL_TESTER)) EventSetTimer(InpTimerSeconds);
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   g_vb.Deinit(); g_vw.Deinit(); g_no.Deinit();
   ObjectsDeleteAll(0, "DB_");
}

void OnTick()  { ProcessAll(); }
void OnTimer() { ProcessAll(); }
//+------------------------------------------------------------------+