//+------------------------------------------------------------------+
//| ORB_Scalper_v2.mq5                                               |
//| Opening Range Breakout SCALPER - self-contained, no external      |
//| includes.                                                         |
//|                                                                    |
//| LINEAGE: V2 of the Fabio ORB EA. The proven infrastructure        |
//| (risk sizing, daily-loss protection, order execution, OR          |
//| computation, stats engine, broker-compatibility helpers) is       |
//| carried over unchanged. The trading strategy itself is replaced:   |
//|   - V1 caught trend continuation after the breakout.               |
//|   - V2 is a SCALPER: it takes the very first strong momentum       |
//|     candle that closes outside the Opening Range and enters at     |
//|     its immediate next tick (effectively the next candle's open).  |
//|     It intentionally runs a NEGATIVE risk:reward (small TP, wider  |
//|     SL) - the edge is meant to come from a high win rate, not      |
//|     from R:R.                                                      |
//|                                                                    |
//| Two systems are ported verbatim (in spirit) from the companion     |
//| NAS100_VWAP_Pullback_EA.mq5:                                       |
//|   - Index-point <-> price conversion (1 index point = 1.0 raw      |
//|     price unit, snapped to the broker's tick size - never a        |
//|     hardcoded digit multiplier).                                   |
//|   - DST-aware session scheduling: the EA compares the broker       |
//|     server clock against the two fixed US DST transition instants  |
//|     (2nd Sunday of March / 1st Sunday of November, both 02:00) to  |
//|     auto-select a Summer or Winter broker-time schedule table.     |
//|     No timezone conversion is ever performed - broker server time  |
//|     only, exactly like the VWAP EA.                                |
//+------------------------------------------------------------------+
#property copyright "RoboQuant"
#property version   "2.00"
#property description "ORB Scalper - momentum breakout scalp, DST-aware session, index-point sizing"

//+------------------------------------------------------------------+
//| Enums                                                             |
//+------------------------------------------------------------------+
enum ENUM_DIR_FILTER
{
   DIR_BOTH   = 0,   // Buy + Sell
   DIR_LONG   = 1,   // Buy only
   DIR_SHORT  = 2    // Sell only
};

enum ENUM_RISK_MODE
{
   RISK_PCT_EQUITY  = 0,  // Risk % of account equity per trade
   RISK_FIXED_MONEY = 1   // Risk fixed dollar amount per trade
};

enum ENUM_TRADE_LIMIT_MODE
{
   LIMIT_ONE_PER_DAY        = 0,  // One trade per day (either direction)
   LIMIT_ONE_LONG_ONE_SHORT = 1,  // One long AND one short allowed per day
   LIMIT_UNLIMITED          = 2   // Unlimited valid breakouts per day
};

//+------------------------------------------------------------------+
//| Inputs - Session (DST-aware, Broker Server Time)                  |
//+------------------------------------------------------------------+
input group "=== Session - DST-Aware (Broker Server Time) ==="
input bool   InpUseAutoDST           = true;      // true = auto Summer/Winter tables below; false = use Manual table
input int    InpOrDurationMinutes    = 15;        // OR duration in minutes (same in both seasons)
input bool   InpUseHardClose         = false;     // Force-close all positions at ForceClose time (false = let SL/TP manage exit)

input group "--- Summer (NY DST) broker-time schedule ---"
input string InpSummerOrStart        = "16:30";   // OR start
input string InpSummerCutoff         = "21:00";   // No new entries after
input string InpSummerForceClose     = "21:30";   // Force close all positions (if InpUseHardClose)

input group "--- Winter (NY Standard) broker-time schedule ---"
input string InpWinterOrStart        = "15:30";   // OR start
input string InpWinterCutoff         = "20:00";   // No new entries after
input string InpWinterForceClose     = "20:30";   // Force close all positions (if InpUseHardClose)

input group "--- Manual schedule (used when InpUseAutoDST = false) ---"
input string InpManualOrStart        = "16:30";   // OR start
input string InpManualCutoff         = "21:00";   // No new entries after
input string InpManualForceClose     = "21:30";   // Force close all positions (if InpUseHardClose)

//+------------------------------------------------------------------+
//| Inputs - Breakout                                                 |
//+------------------------------------------------------------------+
input group "=== Breakout ==="
input ENUM_TIMEFRAMES InpBreakoutTf = PERIOD_M5;  // Execution / trigger-candle timeframe

//+------------------------------------------------------------------+
//| Inputs - Direction filter                                         |
//+------------------------------------------------------------------+
input group "=== Direction filter ==="
input ENUM_DIR_FILTER InpDirFilter = DIR_BOTH;    // Allowed trade directions

//+------------------------------------------------------------------+
//| Inputs - Trigger Candle filters (all optional, off by default)    |
//+------------------------------------------------------------------+
input group "=== Trigger Candle Filters (optional) ==="
input bool   InpUseBodyPctFilter     = false;     // Require a minimum body size (strong body)
input double InpMinBodyPct           = 50.0;      // Min body as % of candle's high-low range
input bool   InpUseWickPctFilter     = false;     // Require a small opposite wick
input double InpMaxOppWickPct        = 30.0;      // Max opposite wick as % of candle's high-low range
input bool   InpUseMinBreakoutFilter = false;     // Require a minimum breakout size
input double InpMinBreakoutIdxPts    = 0.0;       // Min close-beyond-edge distance (index points)
input bool   InpUseMaxBreakoutFilter = false;     // Require a maximum breakout size (avoid climax candles)
input double InpMaxBreakoutIdxPts    = 50.0;      // Max close-beyond-edge distance (index points)
input bool   InpUseMinAtrFilter      = false;     // Require a minimum ATR (volatility floor)
input int    InpAtrPeriod            = 14;        // ATR period (on breakout timeframe)
input double InpMinAtrIdxPts         = 0.0;       // Min ATR (index points)
input bool   InpUseSpreadFilter      = false;     // Require spread below a max (broker points)
input int    InpMaxSpreadPts         = 50;        // Max spread allowed (broker points)
input bool   InpUseMinRangeFilter    = false;     // Require a minimum OR range size
input double InpMinRangeIdxPts       = 0.0;       // Min OR range (index points)
input bool   InpUseMaxRangeFilter    = false;     // Require a maximum OR range size
input double InpMaxRangeIdxPts       = 100.0;     // Max OR range (index points)

//+------------------------------------------------------------------+
//| Inputs - Stop loss / Take profit (Index Points)                   |
//+------------------------------------------------------------------+
input group "=== Stop Loss / Take Profit (Index Points) ==="
input double InpSlIndexPts       = 20.0;          // Stop loss distance (index points)
input double InpLongTpIndexPts   = 8.0;           // Take profit distance for BUY trades (index points)
input double InpShortTpIndexPts  = 8.0;           // Take profit distance for SELL trades (index points)

//+------------------------------------------------------------------+
//| Inputs - Risk                                                     |
//+------------------------------------------------------------------+
input group "=== Risk ==="
input ENUM_RISK_MODE  InpRiskMode        = RISK_PCT_EQUITY; // Risk sizing mode
input double          InpRiskPct         = 1.5;    // Risk % of equity per trade
input double          InpRiskFixedMoney  = 100.0;  // Risk fixed $ per trade
input double          InpMaxDailyLossPct = 3.0;    // Max daily loss % (stops trading)

//+------------------------------------------------------------------+
//| Inputs - Trade limits                                             |
//+------------------------------------------------------------------+
input group "=== Trade Limits ==="
input ENUM_TRADE_LIMIT_MODE InpTradeLimitMode = LIMIT_ONE_PER_DAY; // How many valid breakouts to take per day

//+------------------------------------------------------------------+
//| Inputs - Trade management                                         |
//+------------------------------------------------------------------+
input group "=== Trade management ==="
input bool  InpUseTrailing     = false;      // Enable trailing stop
input int   InpTrailStartPts   = 500;        // Trail activation (broker points in profit)
input int   InpTrailStepPts    = 100;        // Trail step (broker points)
input int   InpDeviationPts    = 30;         // Max slippage (broker points)

//+------------------------------------------------------------------+
//| Inputs - Orders                                                   |
//+------------------------------------------------------------------+
input group "=== Orders ==="
input long   InpMagic   = 29042803;   // Magic number
input string InpComment = "ORB_SCALP"; // Order comment

//+------------------------------------------------------------------+
//| Inputs - Visuals / Dashboard                                      |
//+------------------------------------------------------------------+
input group "=== Visuals / Dashboard ==="
input bool  InpShowObjects    = true;        // Show OR lines + trade arrows on chart
input bool  InpShowPanel      = true;        // Show on-chart status panel
input color InpPanelTextColor = clrWhite;    // Panel text color
input color InpPanelBgColor   = clrBlack;    // Panel background color
input bool  InpDebug          = false;       // Debug logging

//+------------------------------------------------------------------+
//| Inputs - Stats file                                               |
//+------------------------------------------------------------------+
input group "=== Stats file ==="
input bool   InpSaveStatsFile     = true;                     // Save a stats file after each backtest
input string InpStatsFileName     = "ORB_Scalper_Stats.csv";  // File name (MQL5/Files, or Common/Files)
input bool   InpStatsFileCommon   = false;                    // Save to the shared Common/Files folder
input bool   InpStatsPerTradeRows = true;                     // Also log one row per individual trade

//+------------------------------------------------------------------+
//| Globals                                                           |
//+------------------------------------------------------------------+
string   EA_PREFIX = "ORBS_";

// Session state
int      g_sessYmd          = 0;
double   g_dayStartEquity    = 0.0;
bool     g_blockedLoss       = false;
int      g_tradesToday       = 0;
bool     g_longTakenToday    = false;
bool     g_shortTakenToday   = false;
bool     g_rangeComputed     = false;

// Opening range
double   g_orHigh            = 0.0;
double   g_orLow             = 0.0;
int      g_orYmd             = 0;
datetime g_orStartTime       = 0;
datetime g_orEndTime         = 0;

// Trigger / breakout tracking (prevent duplicate signals)
datetime g_lastProcessedBar  = 0;
double   g_lastBreakoutIdxPts = 0.0;
int      g_lastTriggerDir    = 0;
datetime g_lastTriggerTime   = 0;

// Trailing stop state
double   g_trailStopPrice    = 0.0;
bool     g_trailActive       = false;
bool     g_trailAtBreakeven  = false;

// ATR handle
int      g_atrHandle         = INVALID_HANDLE;

// Drawing counters
int      g_arrowCounter      = 0;

//+------------------------------------------------------------------+
//| Utility - Logging                                                 |
//+------------------------------------------------------------------+
void LogD(const string msg)
{
   if(InpDebug && !(bool)MQLInfoInteger(MQL_OPTIMIZATION)) Print("[ORBS] ", msg);
}

//+------------------------------------------------------------------+
//| STATISTICS RECORDER (index points throughout - see IndexPoints    |
//| section for the conversion rule). Prints running averages and a   |
//| full summary on deinit. Silent during optimization.                |
//+------------------------------------------------------------------+
struct SStat { int n; double sum; double mn; double mx; };
SStat g_statRange    = {0,0,DBL_MAX,-DBL_MAX};
SStat g_statSL       = {0,0,DBL_MAX,-DBL_MAX};
SStat g_statTP       = {0,0,DBL_MAX,-DBL_MAX};
SStat g_statBreakout = {0,0,DBL_MAX,-DBL_MAX};

void StatAdd(SStat &s, double v)
{
   s.n++; s.sum += v;
   if(v < s.mn) s.mn = v;
   if(v > s.mx) s.mx = v;
}
double StatAvg(const SStat &s) { return (s.n > 0) ? s.sum / s.n : 0.0; }

void StatLog(string label, const SStat &s, double lastIdxPts)
{
   if((bool)MQLInfoInteger(MQL_OPTIMIZATION)) return;
   PrintFormat("[ORBS-STATS] %s: %.1f idx pts | running avg %.1f idx pts over %d obs",
               label, lastIdxPts, StatAvg(s), s.n);
}
void StatSummary()
{
   if((bool)MQLInfoInteger(MQL_OPTIMIZATION)) return;
   Print("[ORBS-STATS] ================ SUMMARY (index points) ================");
   PrintFormat("[ORBS-STATS] OR range  : n=%4d  avg=%7.1f  min=%7.1f  max=%7.1f",
               g_statRange.n, StatAvg(g_statRange), (g_statRange.n?g_statRange.mn:0), (g_statRange.n?g_statRange.mx:0));
   PrintFormat("[ORBS-STATS] SL dist   : n=%4d  avg=%7.1f  min=%7.1f  max=%7.1f",
               g_statSL.n, StatAvg(g_statSL), (g_statSL.n?g_statSL.mn:0), (g_statSL.n?g_statSL.mx:0));
   PrintFormat("[ORBS-STATS] TP dist   : n=%4d  avg=%7.1f  min=%7.1f  max=%7.1f",
               g_statTP.n, StatAvg(g_statTP), (g_statTP.n?g_statTP.mn:0), (g_statTP.n?g_statTP.mx:0));
   PrintFormat("[ORBS-STATS] Breakout  : n=%4d  avg=%7.1f  min=%7.1f  max=%7.1f",
               g_statBreakout.n, StatAvg(g_statBreakout), (g_statBreakout.n?g_statBreakout.mn:0), (g_statBreakout.n?g_statBreakout.mx:0));
   Print("[ORBS-STATS] ==========================================================");
}

//+------------------------------------------------------------------+
//| STATS FILE WRITER (CSV, index points)                             |
//+------------------------------------------------------------------+
int g_statFile = INVALID_HANDLE;

void StatFileOpen()
{
   if(!InpSaveStatsFile) return;
   if((bool)MQLInfoInteger(MQL_OPTIMIZATION)) return;

   int flags = FILE_WRITE | FILE_CSV | FILE_ANSI;
   if(InpStatsFileCommon) flags |= FILE_COMMON;

   g_statFile = FileOpen(InpStatsFileName, flags, ',');
   if(g_statFile == INVALID_HANDLE)
   {
      Print("[ORBS-STATS] ERROR: could not open stats file '", InpStatsFileName,
            "' err=", GetLastError());
      return;
   }
   FileWrite(g_statFile, "EventType", "DateTime", "Direction",
             "RangeIdxPts", "SLIdxPts", "TPIdxPts", "BreakoutIdxPts");
   PrintFormat("[ORBS-STATS] Writing stats file: %s%s",
               InpStatsFileName, InpStatsFileCommon ? " (Common\\Files)" : " (MQL5\\Files)");
}
void StatFileWriteRange(double rangeIdxPts)
{
   if(g_statFile == INVALID_HANDLE) return;
   FileWrite(g_statFile, "OR_RANGE", TimeToString(TimeCurrent(), TIME_DATE|TIME_MINUTES), "",
             rangeIdxPts, "", "", "");
}
void StatFileWriteTrade(int dir, double slIdxPts, double tpIdxPts, double breakoutIdxPts)
{
   if(g_statFile == INVALID_HANDLE || !InpStatsPerTradeRows) return;
   FileWrite(g_statFile, "TRADE", TimeToString(TimeCurrent(), TIME_DATE|TIME_MINUTES),
             (dir>0?"LONG":"SHORT"), "", slIdxPts, tpIdxPts, breakoutIdxPts);
}
void StatFileWriteSummaryAndClose()
{
   if(g_statFile == INVALID_HANDLE) return;

   FileWrite(g_statFile, "", "", "", "", "", "", "");
   FileWrite(g_statFile, "SUMMARY","Metric","N","AvgIdxPts","MinIdxPts","MaxIdxPts","");
   FileWrite(g_statFile, "SUMMARY","OR_Range", g_statRange.n, StatAvg(g_statRange),
             (g_statRange.n?g_statRange.mn:0), (g_statRange.n?g_statRange.mx:0), "");
   FileWrite(g_statFile, "SUMMARY","SL_Distance", g_statSL.n, StatAvg(g_statSL),
             (g_statSL.n?g_statSL.mn:0), (g_statSL.n?g_statSL.mx:0), "");
   FileWrite(g_statFile, "SUMMARY","TP_Distance", g_statTP.n, StatAvg(g_statTP),
             (g_statTP.n?g_statTP.mn:0), (g_statTP.n?g_statTP.mx:0), "");
   FileWrite(g_statFile, "SUMMARY","Breakout", g_statBreakout.n, StatAvg(g_statBreakout),
             (g_statBreakout.n?g_statBreakout.mn:0), (g_statBreakout.n?g_statBreakout.mx:0), "");

   FileFlush(g_statFile);
   FileClose(g_statFile);
   g_statFile = INVALID_HANDLE;
   PrintFormat("[ORBS-STATS] Stats file saved: %s%s",
               InpStatsFileName, InpStatsFileCommon ? " (Common\\Files)" : " (MQL5\\Files)");
}

//+------------------------------------------------------------------+
//| Utility - Time helpers (Broker Server Time only, no timezone      |
//| conversion - identical convention to the VWAP EA)                 |
//+------------------------------------------------------------------+
int TimeStringToMinutes(const string t)
{
   string parts[];
   int n = StringSplit(t, ':', parts);
   int hh = (n>0) ? (int)StringToInteger(parts[0]) : 0;
   int mm = (n>1) ? (int)StringToInteger(parts[1]) : 0;
   return hh*60+mm;
}

string MinutesToTimeString(const int minutes)
{
   return StringFormat("%02d:%02d", minutes/60, minutes%60);
}

int CurrentMinutesOfDay()
{
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   return dt.hour*60+dt.min;
}

// Day-of-year key from broker time (for session reset detection).
int DateKeyFromBroker(datetime brokerTime)
{
   MqlDateTime dt;
   TimeToStruct(brokerTime, dt);
   return dt.year * 10000 + dt.mon * 100 + dt.day;
}

datetime TodayDateOnly()
{
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   dt.hour=0; dt.min=0; dt.sec=0;
   return StructToTime(dt);
}

//+------------------------------------------------------------------+
//| DST-AWARE SESSION SCHEDULE (ported from the VWAP EA)              |
//| New York observes US Daylight Saving Time (2nd Sunday of March,   |
//| 02:00 -> 1st Sunday of November, 02:00 - fixed by US federal law  |
//| since 2007). This EA never converts broker time to any other      |
//| zone; DST status is approximated by comparing the broker server's |
//| own date/time against those two US transition instants. Exact for |
//| every day except the transition day itself, where a few hours of  |
//| ambiguity around the 02:00 boundary is an inherent, unavoidable   |
//| limitation of not having real timezone data.                      |
//+------------------------------------------------------------------+
struct SessionSchedule
{
   int orStartMin;
   int orDurationMin;
   int cutoffMin;
   int forceCloseMin;
};

int NthSundayOfMonth(const int year, const int month, const int nth)
{
   datetime firstOfMonth = StringToTime(StringFormat("%04d.%02d.01 00:00", year, month));
   MqlDateTime dt;
   TimeToStruct(firstOfMonth, dt);
   int daysToFirstSunday = (7 - dt.day_of_week) % 7;   // day_of_week: 0=Sunday
   return 1 + daysToFirstSunday + (nth-1)*7;
}

datetime GetUSDSTStartDate(const int year)
{
   int day = NthSundayOfMonth(year, 3, 2);    // 2nd Sunday of March
   return StringToTime(StringFormat("%04d.03.%02d 02:00", year, day));
}

datetime GetUSDSTEndDate(const int year)
{
   int day = NthSundayOfMonth(year, 11, 1);   // 1st Sunday of November
   return StringToTime(StringFormat("%04d.11.%02d 02:00", year, day));
}

bool IsUSDaylightSavingTime(const datetime serverTime)
{
   MqlDateTime dt;
   TimeToStruct(serverTime, dt);
   datetime dstStart = GetUSDSTStartDate(dt.year);
   datetime dstEnd   = GetUSDSTEndDate(dt.year);
   return (serverTime >= dstStart && serverTime < dstEnd);
}

SessionSchedule GetActiveSessionSchedule()
{
   SessionSchedule s;
   s.orDurationMin = InpOrDurationMinutes;

   if(!InpUseAutoDST)
   {
      s.orStartMin    = TimeStringToMinutes(InpManualOrStart);
      s.cutoffMin     = TimeStringToMinutes(InpManualCutoff);
      s.forceCloseMin = TimeStringToMinutes(InpManualForceClose);
      return s;
   }

   if(IsUSDaylightSavingTime(TimeCurrent()))
   {
      s.orStartMin    = TimeStringToMinutes(InpSummerOrStart);
      s.cutoffMin     = TimeStringToMinutes(InpSummerCutoff);
      s.forceCloseMin = TimeStringToMinutes(InpSummerForceClose);
   }
   else
   {
      s.orStartMin    = TimeStringToMinutes(InpWinterOrStart);
      s.cutoffMin     = TimeStringToMinutes(InpWinterCutoff);
      s.forceCloseMin = TimeStringToMinutes(InpWinterForceClose);
   }
   return s;
}

string SeasonTag()
{
   if(!InpUseAutoDST) return "Manual";
   return IsUSDaylightSavingTime(TimeCurrent()) ? "Summer(DST)" : "Winter(Std)";
}

datetime GetTodayOrStartDateTime()
{
   SessionSchedule s = GetActiveSessionSchedule();
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   dt.hour = s.orStartMin/60; dt.min = s.orStartMin%60; dt.sec = 0;
   return StructToTime(dt);
}

bool OrWindowComplete()
{
   SessionSchedule s = GetActiveSessionSchedule();
   int nowMin = CurrentMinutesOfDay();
   int orEnd  = s.orStartMin + s.orDurationMin;
   return (nowMin >= orEnd);
}

bool PastTradeCutoff()
{
   SessionSchedule s = GetActiveSessionSchedule();
   int nowMin = CurrentMinutesOfDay();
   return (nowMin >= s.cutoffMin);
}

bool PastHardClose()
{
   SessionSchedule s = GetActiveSessionSchedule();
   int nowMin = CurrentMinutesOfDay();
   return (nowMin >= s.forceCloseMin);
}

string SessionStatusText()
{
   SessionSchedule s = GetActiveSessionSchedule();
   int nowMin = CurrentMinutesOfDay();
   int orEnd  = s.orStartMin + s.orDurationMin;

   if(nowMin < s.orStartMin)     return "PRE-OR (starts "+MinutesToTimeString(s.orStartMin)+")";
   if(nowMin < orEnd)            return "OR FORMING (ends "+MinutesToTimeString(orEnd)+")";
   if(nowMin < s.cutoffMin)      return "TRADING WINDOW OPEN";
   if(nowMin < s.forceCloseMin)  return "LAST ENTRY PASSED - MANAGE ONLY";
   return "SESSION DONE";
}

//+------------------------------------------------------------------+
//| INDEX POINT <-> PRICE CONVERSION (ported from the VWAP EA)        |
//| 1 "index point" == 1.0 raw price unit (matches trader convention  |
//| for index CFDs, e.g. 20000 -> 20008 for "8 points"). Never a       |
//| fixed digit multiplier; the resulting distance is snapped to the  |
//| broker's actual tick size so the order is always valid.           |
//+------------------------------------------------------------------+
double IndexPointsToPrice(const double indexPoints)
{
   double tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tickSize <= 0) tickSize = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double rawDistance = indexPoints * 1.0;
   double ticks = MathRound(rawDistance/tickSize);
   return ticks*tickSize;
}

//+------------------------------------------------------------------+
//| Opening Range - Compute from bar data                             |
//| Scans bars on InpBreakoutTf to find the highest high and lowest   |
//| low within the DST-aware OR window. Must be called AFTER the OR   |
//| window has ended (OrWindowComplete() == true).                     |
//+------------------------------------------------------------------+
bool ComputeOpeningRange()
{
   int todayKey = DateKeyFromBroker(TimeCurrent());
   if(g_rangeComputed && g_orYmd == todayKey)
      return true;  // already computed for today

   double pt = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   if(pt <= 0.0) return false;

   datetime orStartBrk = GetTodayOrStartDateTime();
   datetime orEndBrk   = orStartBrk + InpOrDurationMinutes * 60;

   g_orStartTime = orStartBrk;
   g_orEndTime   = orEndBrk;

   double hi = -DBL_MAX;
   double lo =  DBL_MAX;
   bool   found = false;
   int    maxBars = 5000;

   for(int i = 1; i <= maxBars; i++)
   {
      datetime bt = iTime(_Symbol, InpBreakoutTf, i);
      if(bt <= 0) break;
      if(bt < orStartBrk) break;   // bars are descending, past start
      if(bt >= orEndBrk) continue; // not yet in window

      double h = iHigh(_Symbol, InpBreakoutTf, i);
      double l = iLow(_Symbol,  InpBreakoutTf, i);
      if(h <= 0.0 || l <= 0.0) continue;

      if(h > hi) hi = h;
      if(l < lo) lo = l;
      found = true;
   }

   if(!found) return false;

   int dg = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   g_orHigh = NormalizeDouble(hi, dg);
   g_orLow  = NormalizeDouble(lo, dg);
   g_orYmd  = todayKey;
   g_rangeComputed = true;

   double rangeIdxPts = g_orHigh - g_orLow;   // index points = raw price distance
   StatAdd(g_statRange, rangeIdxPts);
   StatLog("OR range", g_statRange, rangeIdxPts);
   StatFileWriteRange(rangeIdxPts);

   LogD(StringFormat("OR computed [%s]: High=%.5f Low=%.5f RangeIdxPts=%.1f [%s - %s]",
        SeasonTag(), g_orHigh, g_orLow, rangeIdxPts,
        TimeToString(orStartBrk), TimeToString(orEndBrk)));

   return true;
}

//+------------------------------------------------------------------+
//| Trigger candle helpers                                            |
//+------------------------------------------------------------------+
bool IsBullishCandle(const int shift)
{
   return iClose(_Symbol, InpBreakoutTf, shift) > iOpen(_Symbol, InpBreakoutTf, shift);
}
bool IsBearishCandle(const int shift)
{
   return iClose(_Symbol, InpBreakoutTf, shift) < iOpen(_Symbol, InpBreakoutTf, shift);
}

double CandleBodyPct(const int shift)
{
   double o = iOpen(_Symbol, InpBreakoutTf, shift), c = iClose(_Symbol, InpBreakoutTf, shift);
   double h = iHigh(_Symbol, InpBreakoutTf, shift), l = iLow(_Symbol,  InpBreakoutTf, shift);
   double range = h - l;
   if(range <= 0.0) return 0.0;
   return MathAbs(c-o)/range*100.0;
}

// Opposite wick as % of candle range. dir: +1 long (opposite wick = lower wick),
// -1 short (opposite wick = upper wick).
double OppositeWickPct(const int shift, const int dir)
{
   double o = iOpen(_Symbol, InpBreakoutTf, shift), c = iClose(_Symbol, InpBreakoutTf, shift);
   double h = iHigh(_Symbol, InpBreakoutTf, shift), l = iLow(_Symbol,  InpBreakoutTf, shift);
   double range = h - l;
   if(range <= 0.0) return 0.0;
   double oppWick = (dir > 0) ? (MathMin(o,c) - l) : (h - MathMax(o,c));
   return MathMax(0.0, oppWick)/range*100.0;
}

double GetAtrIndexPts()
{
   if(g_atrHandle == INVALID_HANDLE) return 0.0;
   double buf[];
   if(CopyBuffer(g_atrHandle, 0, 1, 1, buf) <= 0) return 0.0;
   return buf[0];   // ATR is already a raw price distance = index points
}

//+------------------------------------------------------------------+
//| Trigger detection - on closed candle close                        |
//| Returns: +1 = long trigger, -1 = short trigger, 0 = none.         |
//| Mandatory rule: close completely outside the OR AND the candle's  |
//| color matches the breakout direction (that is what "momentum"     |
//| means structurally). Body%/wick%/size/ATR/range are optional      |
//| numeric filters layered on top, all off by default.                |
//+------------------------------------------------------------------+
int DetectTrigger()
{
   if(!g_rangeComputed) return 0;
   if(PastTradeCutoff()) return 0;

   datetime barTime = iTime(_Symbol, InpBreakoutTf, 1);
   if(barTime <= 0) return 0;
   if(barTime <= g_lastProcessedBar) return 0;      // already evaluated this bar
   if(barTime < g_orEndTime) return 0;               // must be after the OR window

   int barDayKey = DateKeyFromBroker(barTime);
   int todayKey  = DateKeyFromBroker(TimeCurrent());
   if(barDayKey != todayKey) return 0;               // not a stale bar from yesterday

   g_lastProcessedBar = barTime;   // one look per closed bar, win or lose

   double closePrice = iClose(_Symbol, InpBreakoutTf, 1);
   if(closePrice <= 0.0) return 0;

   bool longTrigger  = (closePrice > g_orHigh) && IsBullishCandle(1);
   bool shortTrigger = (closePrice < g_orLow)  && IsBearishCandle(1);
   if(longTrigger == shortTrigger) return 0;   // neither, or the impossible both-true case

   int dir = longTrigger ? 1 : -1;
   double breakoutIdxPts = (dir > 0) ? (closePrice - g_orHigh) : (g_orLow - closePrice);

   if(InpUseBodyPctFilter && CandleBodyPct(1) < InpMinBodyPct)
   { LogD(StringFormat("Trigger dir=%d reject: body%% too small", dir)); return 0; }

   if(InpUseWickPctFilter && OppositeWickPct(1, dir) > InpMaxOppWickPct)
   { LogD(StringFormat("Trigger dir=%d reject: opposite wick%% too large", dir)); return 0; }

   if(InpUseMinBreakoutFilter && breakoutIdxPts < InpMinBreakoutIdxPts)
   { LogD(StringFormat("Trigger dir=%d reject: breakout %.1f < min %.1f", dir, breakoutIdxPts, InpMinBreakoutIdxPts)); return 0; }

   if(InpUseMaxBreakoutFilter && breakoutIdxPts > InpMaxBreakoutIdxPts)
   { LogD(StringFormat("Trigger dir=%d reject: breakout %.1f > max %.1f", dir, breakoutIdxPts, InpMaxBreakoutIdxPts)); return 0; }

   if(InpUseMinAtrFilter && GetAtrIndexPts() < InpMinAtrIdxPts)
   { LogD(StringFormat("Trigger dir=%d reject: ATR below min", dir)); return 0; }

   double rangeIdxPts = g_orHigh - g_orLow;
   if(InpUseMinRangeFilter && rangeIdxPts < InpMinRangeIdxPts)
   { LogD(StringFormat("Trigger dir=%d reject: OR range %.1f < min %.1f", dir, rangeIdxPts, InpMinRangeIdxPts)); return 0; }

   if(InpUseMaxRangeFilter && rangeIdxPts > InpMaxRangeIdxPts)
   { LogD(StringFormat("Trigger dir=%d reject: OR range %.1f > max %.1f", dir, rangeIdxPts, InpMaxRangeIdxPts)); return 0; }

   g_lastBreakoutIdxPts = breakoutIdxPts;
   StatAdd(g_statBreakout, breakoutIdxPts);
   StatLog("Breakout", g_statBreakout, breakoutIdxPts);

   g_lastTriggerDir  = dir;
   g_lastTriggerTime = barTime;

   return dir;
}

//+------------------------------------------------------------------+
//| SL/TP Calculation - fixed index-point distances                   |
//+------------------------------------------------------------------+
bool CalcSlTp(const int dir, const double entry, double &slOut, double &tpOut, double &slDistOut)
{
   slOut = 0.0; tpOut = 0.0; slDistOut = 0.0;
   int dg = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);

   double slDist = IndexPointsToPrice(InpSlIndexPts);
   if(slDist <= 0.0) return false;
   slOut = (dir > 0) ? NormalizeDouble(entry - slDist, dg) : NormalizeDouble(entry + slDist, dg);
   slDistOut = slDist;

   double tpIdxPts = (dir > 0) ? InpLongTpIndexPts : InpShortTpIndexPts;
   double tpDist = IndexPointsToPrice(tpIdxPts);
   tpOut = (dir > 0) ? NormalizeDouble(entry + tpDist, dg) : NormalizeDouble(entry - tpDist, dg);

   return true;
}

//+------------------------------------------------------------------+
//| Utility - Detect correct filling mode for this symbol            |
//+------------------------------------------------------------------+
ENUM_ORDER_TYPE_FILLING GetFillingMode()
{
   long fillFlags = (long)SymbolInfoInteger(_Symbol, SYMBOL_FILLING_MODE);
   if((fillFlags & SYMBOL_FILLING_IOC) != 0) return ORDER_FILLING_IOC;
   if((fillFlags & SYMBOL_FILLING_FOK) != 0) return ORDER_FILLING_FOK;
   if((fillFlags & 4) != 0) return ORDER_FILLING_RETURN;
   return ORDER_FILLING_IOC;
}

//+------------------------------------------------------------------+
//| Filters - Direction, Spread, Tradability                         |
//+------------------------------------------------------------------+
bool DirFilterOk(const int dir)
{
   if(InpDirFilter == DIR_BOTH) return true;
   if(InpDirFilter == DIR_LONG  && dir > 0) return true;
   if(InpDirFilter == DIR_SHORT && dir < 0) return true;
   LogD(StringFormat("Dir filter block: dir=%d filter=%d", dir, (int)InpDirFilter));
   return false;
}

bool SpreadOk()
{
   if(!InpUseSpreadFilter)    return true;
   if(InpMaxSpreadPts <= 0)   return true;
   double pt  = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   if(pt <= 0.0) return false;
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   if(ask <= 0.0 || bid <= 0.0) return false;
   int spread = (int)MathRound((ask - bid) / pt);
   if(spread > InpMaxSpreadPts)
   {
      LogD(StringFormat("Spread block: %d > %d pts", spread, InpMaxSpreadPts));
      return false;
   }
   return true;
}

bool MarketTradable()
{
   long tradeMode = (long)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_MODE);
   if(tradeMode == SYMBOL_TRADE_MODE_DISABLED || tradeMode == SYMBOL_TRADE_MODE_CLOSEONLY)
   {
      LogD("Tradable block: symbol trade mode");
      return false;
   }
   // Permission flags reflect the terminal's AutoTrading state and account
   // settings. On OPTIMIZATION AGENTS these are routinely false (agents run
   // headless), which would silently block every entry - skip them inside
   // the tester/optimizer, where they don't apply.
   if(!(bool)MQLInfoInteger(MQL_TESTER))
   {
      if(!(bool)MQLInfoInteger(MQL_TRADE_ALLOWED))            return false;
      if(!(bool)TerminalInfoInteger(TERMINAL_TRADE_ALLOWED))  return false;
      if(!(bool)AccountInfoInteger(ACCOUNT_TRADE_ALLOWED))    return false;
      if(!(bool)AccountInfoInteger(ACCOUNT_TRADE_EXPERT))     return false;
   }
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   if(ask <= 0.0 || bid <= 0.0) return false;
   return true;
}

//+------------------------------------------------------------------+
//| Risk - Lot sizing                                                 |
//+------------------------------------------------------------------+
double CalcLotSize(const double slDist)
{
   double riskMoney = 0.0;
   if(InpRiskMode == RISK_FIXED_MONEY)
      riskMoney = InpRiskFixedMoney;
   else
      riskMoney = AccountInfoDouble(ACCOUNT_EQUITY) * InpRiskPct / 100.0;

   if(riskMoney <= 0.0 || slDist <= 0.0) return 0.0;

   double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double tickSize  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tickValue <= 0.0 || tickSize <= 0.0) return 0.0;

   double lotSize = riskMoney / (slDist / tickSize * tickValue);

   double minLot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxLot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double lotStep = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(lotStep <= 0.0) lotStep = 0.01;

   lotSize = MathFloor(lotSize / lotStep) * lotStep;
   lotSize = MathMax(lotSize, minLot);
   lotSize = MathMin(lotSize, maxLot);

   double margin = 0.0;
   if(!OrderCalcMargin(ORDER_TYPE_BUY, _Symbol, lotSize, SymbolInfoDouble(_Symbol, SYMBOL_ASK), margin))
      return minLot;
   double freeMargin = AccountInfoDouble(ACCOUNT_MARGIN_FREE);
   if(margin > freeMargin)
   {
      lotSize = MathFloor(freeMargin / margin * lotSize / lotStep) * lotStep;
      lotSize = MathMax(lotSize, minLot);
   }

   return NormalizeDouble(lotSize, 2);
}

//+------------------------------------------------------------------+
//| Trade-limit mode gating                                           |
//+------------------------------------------------------------------+
bool TradeLimitAllows(const int dir)
{
   switch(InpTradeLimitMode)
   {
      case LIMIT_ONE_PER_DAY:
         return g_tradesToday < 1;
      case LIMIT_ONE_LONG_ONE_SHORT:
         return (dir > 0) ? !g_longTakenToday : !g_shortTakenToday;
      case LIMIT_UNLIMITED:
      default:
         return true;
   }
}

//+------------------------------------------------------------------+
//| Daily loss block                                                  |
//+------------------------------------------------------------------+
void CheckDailyLossBlock()
{
   if(g_dayStartEquity <= 0.0) return;
   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   double dd = (eq - g_dayStartEquity) / g_dayStartEquity * 100.0;
   if(dd <= -MathAbs(InpMaxDailyLossPct))
   {
      if(!g_blockedLoss)
         LogD(StringFormat("Daily loss block: dd=%.2f%%", dd));
      g_blockedLoss = true;
   }
}

//+------------------------------------------------------------------+
//| Count our open positions                                          |
//+------------------------------------------------------------------+
int CountOurPositions()
{
   int count = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket <= 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if((long)PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      count++;
   }
   return count;
}

//+------------------------------------------------------------------+
//| Trade management - Trailing stop                                  |
//+------------------------------------------------------------------+
void ManageTrailingStop()
{
   if(!InpUseTrailing) return;
   if(CountOurPositions() == 0)
   {
      g_trailActive = false; g_trailAtBreakeven = false; g_trailStopPrice = 0.0;
      return;
   }

   double pt = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   int    dg = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   if(pt <= 0.0) return;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket <= 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if((long)PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;

      long   posType = PositionGetInteger(POSITION_TYPE);
      double openPx  = PositionGetDouble(POSITION_PRICE_OPEN);
      double curSl   = PositionGetDouble(POSITION_SL);
      double curTp   = PositionGetDouble(POSITION_TP);
      double bid     = SymbolInfoDouble(_Symbol, SYMBOL_BID);
      double ask     = SymbolInfoDouble(_Symbol, SYMBOL_ASK);

      double trailStart = InpTrailStartPts * pt;
      double trailStep  = InpTrailStepPts  * pt;

      if(posType == POSITION_TYPE_BUY)
      {
         double profit = bid - openPx;
         if(profit >= trailStart)
         {
            double newSl = NormalizeDouble(bid - trailStart, dg);
            if(newSl > curSl + pt && newSl - curSl >= trailStep - pt)
            {
               MqlTradeRequest req; MqlTradeResult res;
               ZeroMemory(req); ZeroMemory(res);
               req.action = TRADE_ACTION_SLTP; req.symbol = _Symbol;
               req.sl = newSl; req.tp = curTp; req.position = ticket;
               if(OrderSend(req, res) && res.retcode == TRADE_RETCODE_DONE)
               {
                  LogD(StringFormat("Trail BUY: SL moved to %.5f", newSl));
                  g_trailAtBreakeven = true;
               }
            }
         }
      }
      else if(posType == POSITION_TYPE_SELL)
      {
         double profit = openPx - ask;
         if(profit >= trailStart)
         {
            double newSl = NormalizeDouble(ask + trailStart, dg);
            if((newSl < curSl - pt || curSl <= 0.0) && (curSl - newSl >= trailStep - pt || curSl <= 0.0))
            {
               MqlTradeRequest req; MqlTradeResult res;
               ZeroMemory(req); ZeroMemory(res);
               req.action = TRADE_ACTION_SLTP; req.symbol = _Symbol;
               req.sl = newSl; req.tp = curTp; req.position = ticket;
               if(OrderSend(req, res) && res.retcode == TRADE_RETCODE_DONE)
               {
                  LogD(StringFormat("Trail SELL: SL moved to %.5f", newSl));
                  g_trailAtBreakeven = true;
               }
            }
         }
      }
   }
}

//+------------------------------------------------------------------+
//| Trade management - Hard close all our positions                   |
//+------------------------------------------------------------------+
void HardCloseAll()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket <= 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if((long)PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;

      long posType = PositionGetInteger(POSITION_TYPE);
      ENUM_ORDER_TYPE closeType = (posType == POSITION_TYPE_BUY) ? ORDER_TYPE_SELL : ORDER_TYPE_BUY;

      MqlTradeRequest req; MqlTradeResult res;
      ZeroMemory(req); ZeroMemory(res);
      req.action = TRADE_ACTION_DEAL; req.symbol = _Symbol;
      req.volume = PositionGetDouble(POSITION_VOLUME);
      req.type = closeType; req.position = ticket;
      req.deviation = InpDeviationPts; req.type_filling = GetFillingMode();

      if(!OrderSend(req, res) || res.retcode != TRADE_RETCODE_DONE)
         LogD(StringFormat("Hard close fail ticket=%d rc=%d", ticket, res.retcode));
      else
         LogD(StringFormat("Hard close OK ticket=%d", ticket));
   }
}

//+------------------------------------------------------------------+
//| Fix SL/TP from actual fill price (not signal price)               |
//+------------------------------------------------------------------+
void ReapplyStopsFromFill(const int dir, const double slDist, const double tpDist)
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket <= 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if((long)PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;

      double fill = PositionGetDouble(POSITION_PRICE_OPEN);
      if(fill <= 0.0) return;

      int    dg = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
      double pt = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
      double newSl = 0.0, newTp = 0.0;

      if(slDist > 0.0) newSl = NormalizeDouble((dir > 0) ? (fill - slDist) : (fill + slDist), dg);
      if(tpDist > 0.0) newTp = NormalizeDouble((dir > 0) ? (fill + tpDist) : (fill - tpDist), dg);

      double curSl = PositionGetDouble(POSITION_SL);
      double curTp = PositionGetDouble(POSITION_TP);
      if(MathAbs(curSl - newSl) < pt && MathAbs(curTp - newTp) < pt) return;

      MqlTradeRequest req; MqlTradeResult res;
      ZeroMemory(req); ZeroMemory(res);
      req.action = TRADE_ACTION_SLTP; req.symbol = _Symbol;
      req.sl = newSl; req.tp = newTp; req.position = ticket;

      if(!OrderSend(req, res) || res.retcode != TRADE_RETCODE_DONE)
         LogD(StringFormat("ReapplyStops fail rc=%d", res.retcode));
      else
         LogD(StringFormat("Stops fixed from fill=%.5f SL=%.5f TP=%.5f", fill, newSl, newTp));
      return;
   }
}

//+------------------------------------------------------------------+
//| Entry - Open a trade on a valid trigger                           |
//+------------------------------------------------------------------+
bool OpenTrade(const int dir)
{
   if(CountOurPositions() > 0)  return false;
   if(g_blockedLoss)            return false;
   if(PastTradeCutoff())        return false;
   if(InpUseHardClose && PastHardClose()) return false;
   if(!TradeLimitAllows(dir))   return false;
   if(!DirFilterOk(dir))        return false;
   if(!SpreadOk())              return false;
   if(!MarketTradable())        return false;

   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double entry = (dir > 0) ? ask : bid;
   if(entry <= 0.0) return false;

   double sl, tp, slDist;
   if(!CalcSlTp(dir, entry, sl, tp, slDist)) return false;

   int minPts = (int)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   double pt = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double minDist = (minPts > 0 ? minPts : 0) * pt;

   if(dir > 0)
   {
      if(sl > 0 && (entry - sl) < minDist) return false;
      if(tp > 0 && (tp - entry) < minDist) return false;
   }
   else
   {
      if(sl > 0 && (sl - entry) < minDist) return false;
      if(tp > 0 && (entry - tp) < minDist) return false;
   }

   double lots = CalcLotSize(slDist);
   if(lots <= 0.0) return false;

   ENUM_ORDER_TYPE orderType = (dir > 0) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   MqlTradeRequest req; MqlTradeResult res;
   ZeroMemory(req); ZeroMemory(res);
   req.action    = TRADE_ACTION_DEAL;
   req.symbol    = _Symbol;
   req.volume    = lots;
   req.type      = orderType;
   req.sl        = sl;
   req.tp        = tp;
   req.deviation = InpDeviationPts;
   req.magic     = InpMagic;
   req.comment   = InpComment;
   req.type_filling = GetFillingMode();

   if(!OrderSend(req, res) || res.retcode != TRADE_RETCODE_DONE)
   {
      LogD(StringFormat("OrderSend fail rc=%d deal=%d", res.retcode, res.deal));
      return false;
   }

   // SL/TP are simple fixed distances here (never an absolute wick level like
   // V1's breakout-candle mode), so always re-anchor to the actual fill price.
   double tpDist = MathAbs(tp - entry);
   ReapplyStopsFromFill(dir, slDist, tpDist);

   g_tradesToday++;
   if(dir > 0) g_longTakenToday = true; else g_shortTakenToday = true;

   double slIdxPts = MathAbs(entry - sl);
   double tpIdxPts = MathAbs(tp - entry);
   StatAdd(g_statSL, slIdxPts); StatLog("SL dist", g_statSL, slIdxPts);
   StatAdd(g_statTP, tpIdxPts); StatLog("TP dist", g_statTP, tpIdxPts);
   StatFileWriteTrade(dir, slIdxPts, tpIdxPts, g_lastBreakoutIdxPts);

   g_trailActive = false; g_trailAtBreakeven = false; g_trailStopPrice = 0.0;

   if(InpShowObjects) DrawEntryArrow(dir, TimeCurrent(), entry);

   LogD(StringFormat("Trade opened: dir=%d lots=%.2f SL=%.5f TP=%.5f tradesToday=%d",
        dir, lots, sl, tp, g_tradesToday));
   return true;
}

//+------------------------------------------------------------------+
//| Visual - OR lines                                                 |
//+------------------------------------------------------------------+
void DrawOrLines()
{
   if(!InpShowObjects || !g_rangeComputed) return;

   int    dg = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   double hi = NormalizeDouble(g_orHigh, dg);
   double lo = NormalizeDouble(g_orLow,  dg);
   string nh = EA_PREFIX + "ORH";
   string nl = EA_PREFIX + "ORL";

   if(ObjectFind(0, nh) < 0) ObjectCreate(0, nh, OBJ_HLINE, 0, 0, hi);
   else ObjectSetDouble(0, nh, OBJPROP_PRICE, hi);
   ObjectSetInteger(0, nh, OBJPROP_COLOR, clrCornflowerBlue);
   ObjectSetInteger(0, nh, OBJPROP_SELECTABLE, false);

   if(ObjectFind(0, nl) < 0) ObjectCreate(0, nl, OBJ_HLINE, 0, 0, lo);
   else ObjectSetDouble(0, nl, OBJPROP_PRICE, lo);
   ObjectSetInteger(0, nl, OBJPROP_COLOR, clrOrangeRed);
   ObjectSetInteger(0, nl, OBJPROP_SELECTABLE, false);

   ChartRedraw();
}

void DeleteOrLines()
{
   ObjectDelete(0, EA_PREFIX + "ORH");
   ObjectDelete(0, EA_PREFIX + "ORL");
}

void DrawEntryArrow(const int dir, const datetime t, const double price)
{
   g_arrowCounter++;
   string name = EA_PREFIX + "Entry_" + IntegerToString(g_arrowCounter);
   ObjectCreate(0, name, (dir>0 ? OBJ_ARROW_UP : OBJ_ARROW_DOWN), 0, t, price);
   ObjectSetInteger(0, name, OBJPROP_COLOR, (dir>0 ? clrLime : clrRed));
   ObjectSetInteger(0, name, OBJPROP_WIDTH, 2);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
}

void DrawExitLabel(const ulong dealTicket, const double profit, const ENUM_DEAL_REASON reason)
{
   if(!InpShowObjects) return;
   datetime t = (datetime)HistoryDealGetInteger(dealTicket, DEAL_TIME);
   double price = HistoryDealGetDouble(dealTicket, DEAL_PRICE);

   string reasonTxt = "CLOSE";
   if(reason==DEAL_REASON_SL) reasonTxt="SL";
   else if(reason==DEAL_REASON_TP) reasonTxt="TP";
   else if(reason==DEAL_REASON_EXPERT) reasonTxt="FORCE CLOSE";

   string name = EA_PREFIX + "Exit_" + IntegerToString(dealTicket);
   ObjectCreate(0, name, (profit>=0 ? OBJ_ARROW_CHECK : OBJ_ARROW_STOP), 0, t, price);
   ObjectSetInteger(0, name, OBJPROP_COLOR, (profit>=0 ? clrLime : clrOrangeRed));
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);

   string lname = EA_PREFIX + "ExitLbl_" + IntegerToString(dealTicket);
   ObjectCreate(0, lname, OBJ_TEXT, 0, t, price);
   ObjectSetString(0, lname, OBJPROP_TEXT, reasonTxt+" "+DoubleToString(profit,2));
   ObjectSetInteger(0, lname, OBJPROP_COLOR, (profit>=0 ? clrLime : clrOrangeRed));
   ObjectSetInteger(0, lname, OBJPROP_FONTSIZE, 8);
   ObjectSetInteger(0, lname, OBJPROP_SELECTABLE, false);
}

void UpdateSLTPLines()
{
   string slName = EA_PREFIX+"SL", tpName = EA_PREFIX+"TP";
   bool found=false; double slv=0, tpv=0;
   for(int i = PositionsTotal()-1; i>=0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket<=0) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      if((long)PositionGetInteger(POSITION_MAGIC)!=InpMagic) continue;
      slv = PositionGetDouble(POSITION_SL);
      tpv = PositionGetDouble(POSITION_TP);
      found = true;
      break;
   }

   if(found)
   {
      if(ObjectFind(0,slName)<0)
      {
         ObjectCreate(0,slName,OBJ_HLINE,0,0,slv);
         ObjectSetInteger(0,slName,OBJPROP_COLOR,clrRed);
         ObjectSetInteger(0,slName,OBJPROP_STYLE,STYLE_DASH);
         ObjectSetInteger(0,slName,OBJPROP_SELECTABLE,false);
      }
      else ObjectSetDouble(0,slName,OBJPROP_PRICE,slv);

      if(ObjectFind(0,tpName)<0)
      {
         ObjectCreate(0,tpName,OBJ_HLINE,0,0,tpv);
         ObjectSetInteger(0,tpName,OBJPROP_COLOR,clrLime);
         ObjectSetInteger(0,tpName,OBJPROP_STYLE,STYLE_DASH);
         ObjectSetInteger(0,tpName,OBJPROP_SELECTABLE,false);
      }
      else ObjectSetDouble(0,tpName,OBJPROP_PRICE,tpv);
   }
   else
   {
      ObjectDelete(0,slName);
      ObjectDelete(0,tpName);
   }
}

//+------------------------------------------------------------------+
//| On-chart dashboard (ported from the VWAP EA's panel system)       |
//+------------------------------------------------------------------+
void CreatePanelLabel(const string name, const int y)
{
   if(ObjectFind(0,name)>=0) return;
   ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, 10);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, name, OBJPROP_COLOR, InpPanelTextColor);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, 9);
   ObjectSetString(0, name, OBJPROP_FONT, "Consolas");
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_BACK, false);
}

void CreatePanel()
{
   if(!InpShowPanel) return;

   string bg = EA_PREFIX+"PanelBG";
   ObjectCreate(0, bg, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, bg, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, bg, OBJPROP_XDISTANCE, 4);
   ObjectSetInteger(0, bg, OBJPROP_YDISTANCE, 14);
   ObjectSetInteger(0, bg, OBJPROP_XSIZE, 320);
   ObjectSetInteger(0, bg, OBJPROP_YSIZE, 172);
   ObjectSetInteger(0, bg, OBJPROP_BGCOLOR, InpPanelBgColor);
   ObjectSetInteger(0, bg, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, bg, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, bg, OBJPROP_BACK, false);

   int y=18, dy=16;
   CreatePanelLabel(EA_PREFIX+"L_Title",  y); y+=dy;
   CreatePanelLabel(EA_PREFIX+"L_Time",   y); y+=dy;
   CreatePanelLabel(EA_PREFIX+"L_Sess",   y); y+=dy;
   CreatePanelLabel(EA_PREFIX+"L_Allow",  y); y+=dy;
   CreatePanelLabel(EA_PREFIX+"L_OR",     y); y+=dy;
   CreatePanelLabel(EA_PREFIX+"L_State",  y); y+=dy;
   CreatePanelLabel(EA_PREFIX+"L_Last",   y); y+=dy;
   CreatePanelLabel(EA_PREFIX+"L_Trades", y); y+=dy;
   CreatePanelLabel(EA_PREFIX+"L_Loss",   y); y+=dy;
   CreatePanelLabel(EA_PREFIX+"L_Pos",    y); y+=dy;
}

bool IsEntryAllowedNow(string &reason)
{
   if(g_blockedLoss)          { reason="Daily loss limit hit"; return false; }
   if(!g_rangeComputed)       { reason="OR not yet computed"; return false; }
   if(PastTradeCutoff())      { reason="Past cutoff"; return false; }
   if(CountOurPositions()>0)  { reason="Position already open"; return false; }
   if(InpTradeLimitMode==LIMIT_ONE_PER_DAY && g_tradesToday>=1)
                               { reason="Daily trade limit reached"; return false; }
   if(InpTradeLimitMode==LIMIT_ONE_LONG_ONE_SHORT && g_longTakenToday && g_shortTakenToday)
                               { reason="Both long & short used today"; return false; }
   return true;
}

string TradesTodayText()
{
   switch(InpTradeLimitMode)
   {
      case LIMIT_ONE_PER_DAY:
         return StringFormat("%d / 1 (one per day)", g_tradesToday);
      case LIMIT_ONE_LONG_ONE_SHORT:
         return StringFormat("Long:%s  Short:%s", g_longTakenToday?"USED":"open", g_shortTakenToday?"USED":"open");
      default:
         return StringFormat("%d (unlimited)", g_tradesToday);
   }
}

string PositionText()
{
   for(int i=PositionsTotal()-1; i>=0; i--)
   {
      ulong ticket=PositionGetTicket(i);
      if(ticket<=0) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      if((long)PositionGetInteger(POSITION_MAGIC)!=InpMagic) continue;
      ENUM_POSITION_TYPE ptype=(ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      double vol=PositionGetDouble(POSITION_VOLUME);
      double op=PositionGetDouble(POSITION_PRICE_OPEN);
      double pl=PositionGetDouble(POSITION_PROFIT);
      int dg=(int)SymbolInfoInteger(_Symbol,SYMBOL_DIGITS);
      return StringFormat("%s %.2f @ %s  P/L: %.2f",
                           (ptype==POSITION_TYPE_BUY?"BUY":"SELL"), vol,
                           DoubleToString(op,dg), pl);
   }
   return "NONE";
}

void UpdatePanel()
{
   if(!InpShowPanel) return;

   string reason="";
   bool allowed = IsEntryAllowedNow(reason);
   int dg = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);

   ObjectSetString(0, EA_PREFIX+"L_Title",  OBJPROP_TEXT, "ORB Scalper v2");
   ObjectSetString(0, EA_PREFIX+"L_Time",   OBJPROP_TEXT, "Server: "+TimeToString(TimeCurrent(), TIME_DATE|TIME_SECONDS));
   ObjectSetString(0, EA_PREFIX+"L_Sess",   OBJPROP_TEXT, "Session ["+SeasonTag()+"]: "+SessionStatusText());
   ObjectSetString(0, EA_PREFIX+"L_Allow",  OBJPROP_TEXT, "Trading Allowed: "+(allowed?"YES":"NO ("+reason+")"));
   ObjectSetString(0, EA_PREFIX+"L_OR",     OBJPROP_TEXT, g_rangeComputed
                     ? StringFormat("OR: %s - %s (%.1f idx pts)", DoubleToString(g_orLow,dg), DoubleToString(g_orHigh,dg), g_orHigh-g_orLow)
                     : "OR: not yet formed");
   ObjectSetString(0, EA_PREFIX+"L_State",  OBJPROP_TEXT, "State: "+(CountOurPositions()>0 ? "Position open" : (g_rangeComputed ? "Scanning for trigger" : "Waiting for OR")));
   ObjectSetString(0, EA_PREFIX+"L_Last",   OBJPROP_TEXT, g_lastTriggerTime>0
                     ? StringFormat("Last trigger: %s %s (%.1f idx pts)", (g_lastTriggerDir>0?"LONG":"SHORT"), TimeToString(g_lastTriggerTime,TIME_MINUTES), g_lastBreakoutIdxPts)
                     : "Last trigger: none today");
   ObjectSetString(0, EA_PREFIX+"L_Trades", OBJPROP_TEXT, "Trades today: "+TradesTodayText());
   ObjectSetString(0, EA_PREFIX+"L_Loss",   OBJPROP_TEXT, "Daily loss block: "+(g_blockedLoss?"BLOCKED":"ok"));
   ObjectSetString(0, EA_PREFIX+"L_Pos",    OBJPROP_TEXT, "Position: "+PositionText());
}

//+------------------------------------------------------------------+
//| Session reset - new day                                           |
//+------------------------------------------------------------------+
void ResetIfNewDay()
{
   int todayKey = DateKeyFromBroker(TimeCurrent());
   if(todayKey != g_sessYmd)
   {
      g_sessYmd         = todayKey;
      g_blockedLoss     = false;
      g_dayStartEquity  = AccountInfoDouble(ACCOUNT_EQUITY);
      g_rangeComputed   = false;
      g_orYmd           = 0;
      g_orHigh          = 0.0;
      g_orLow           = 0.0;
      g_orStartTime     = 0;
      g_orEndTime       = 0;
      g_tradesToday     = 0;
      g_longTakenToday  = false;
      g_shortTakenToday = false;
      g_lastProcessedBar = 0;
      g_lastBreakoutIdxPts = 0.0;
      g_lastTriggerDir  = 0;
      g_lastTriggerTime = 0;
      g_trailActive     = false;
      g_trailAtBreakeven = false;
      g_trailStopPrice  = 0.0;
      LogD(StringFormat("New session day: key=%d season=%s", todayKey, SeasonTag()));
   }
}

//+------------------------------------------------------------------+
//| OnInit                                                            |
//+------------------------------------------------------------------+
int OnInit()
{
   if(InpOrDurationMinutes < 1) return INIT_PARAMETERS_INCORRECT;
   if(InpSlIndexPts <= 0.0)       return INIT_PARAMETERS_INCORRECT;
   if(InpLongTpIndexPts <= 0.0)   return INIT_PARAMETERS_INCORRECT;
   if(InpShortTpIndexPts <= 0.0)  return INIT_PARAMETERS_INCORRECT;
   if(InpTrailStartPts < 0 || InpTrailStepPts < 0) return INIT_PARAMETERS_INCORRECT;
   if(InpMaxSpreadPts < 0)        return INIT_PARAMETERS_INCORRECT;
   if(InpAtrPeriod < 1)           return INIT_PARAMETERS_INCORRECT;

   if(InpRiskMode == RISK_FIXED_MONEY && InpRiskFixedMoney <= 0.0) return INIT_PARAMETERS_INCORRECT;
   if(InpRiskMode == RISK_PCT_EQUITY  && InpRiskPct <= 0.0)        return INIT_PARAMETERS_INCORRECT;
   if(InpMaxDailyLossPct <= 0.0) return INIT_PARAMETERS_INCORRECT;

   // Session sanity: cutoff must fall after the OR window closes, and (when
   // hard close is enabled) force-close must fall after cutoff - checked for
   // every table that could end up active (Summer/Winter, or Manual).
   int tables = InpUseAutoDST ? 2 : 1;
   for(int t = 0; t < tables; t++)
   {
      int orStart, cutoff, forceClose;
      if(!InpUseAutoDST)
      {
         orStart = TimeStringToMinutes(InpManualOrStart);
         cutoff  = TimeStringToMinutes(InpManualCutoff);
         forceClose = TimeStringToMinutes(InpManualForceClose);
      }
      else if(t == 0)
      {
         orStart = TimeStringToMinutes(InpSummerOrStart);
         cutoff  = TimeStringToMinutes(InpSummerCutoff);
         forceClose = TimeStringToMinutes(InpSummerForceClose);
      }
      else
      {
         orStart = TimeStringToMinutes(InpWinterOrStart);
         cutoff  = TimeStringToMinutes(InpWinterCutoff);
         forceClose = TimeStringToMinutes(InpWinterForceClose);
      }
      if(cutoff <= orStart + InpOrDurationMinutes) return INIT_PARAMETERS_INCORRECT;
      if(InpUseHardClose && forceClose < cutoff)   return INIT_PARAMETERS_INCORRECT;
   }

   g_sessYmd        = DateKeyFromBroker(TimeCurrent());
   g_dayStartEquity = AccountInfoDouble(ACCOUNT_EQUITY);

   g_atrHandle = iATR(_Symbol, InpBreakoutTf, InpAtrPeriod);

   if(InpShowPanel) CreatePanel();

   Print(StringFormat("[ORBS] EA initialized | AutoDST=%s Season=%s | OR duration=%dm | HardClose=%s | TF=%d",
        InpUseAutoDST?"true":"false", SeasonTag(), InpOrDurationMinutes,
        InpUseHardClose?"enabled":"disabled (positions run to SL/TP)", (int)InpBreakoutTf));

   StatFileOpen();
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| OnDeinit                                                          |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   if(g_atrHandle != INVALID_HANDLE) IndicatorRelease(g_atrHandle);
   DeleteOrLines();
   ObjectsDeleteAll(0, EA_PREFIX);
   StatSummary();
   StatFileWriteSummaryAndClose();
}

//+------------------------------------------------------------------+
//| OnTick - Main orchestration                                       |
//+------------------------------------------------------------------+
void OnTick()
{
   ResetIfNewDay();
   CheckDailyLossBlock();

   if(InpUseHardClose && PastHardClose() && CountOurPositions() > 0)
   {
      HardCloseAll();
      return;
   }

   ManageTrailingStop();

   if(OrWindowComplete())
      ComputeOpeningRange();

   if(InpShowObjects && g_rangeComputed && !(bool)MQLInfoInteger(MQL_OPTIMIZATION))
      DrawOrLines();

   if(!g_blockedLoss && g_rangeComputed && !PastTradeCutoff())
   {
      int dir = DetectTrigger();
      if(dir != 0 && CountOurPositions() == 0)
      {
         if(!TradeLimitAllows(dir))
            LogD(StringFormat("Trigger dir=%d blocked by trade-limit mode", dir));
         else if(!OpenTrade(dir))
            LogD(StringFormat("Trigger dir=%d but trade not opened", dir));
      }
   }

   if(!(bool)MQLInfoInteger(MQL_OPTIMIZATION))
   {
      if(InpShowObjects) UpdateSLTPLines();
      if(InpShowPanel)   UpdatePanel();
   }
}

//+------------------------------------------------------------------+
//| OnTradeTransaction - track closed deals for the dashboard/log     |
//+------------------------------------------------------------------+
void OnTradeTransaction(const MqlTradeTransaction &trans,
                         const MqlTradeRequest &request,
                         const MqlTradeResult &result)
{
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD) return;

   ulong dealTicket = trans.deal;
   if(!HistoryDealSelect(dealTicket)) return;
   if(HistoryDealGetString(dealTicket, DEAL_SYMBOL) != _Symbol) return;
   if((long)HistoryDealGetInteger(dealTicket, DEAL_MAGIC) != (long)InpMagic) return;
   if((int)HistoryDealGetInteger(dealTicket, DEAL_ENTRY) != DEAL_ENTRY_OUT) return;

   double profit = HistoryDealGetDouble(dealTicket, DEAL_PROFIT)
                  + HistoryDealGetDouble(dealTicket, DEAL_SWAP)
                  + HistoryDealGetDouble(dealTicket, DEAL_COMMISSION);

   ENUM_DEAL_REASON reason = (ENUM_DEAL_REASON)HistoryDealGetInteger(dealTicket, DEAL_REASON);
   LogD(StringFormat("Position closed: profit=%.2f reason=%d", profit, (int)reason));
   if(InpShowObjects) DrawExitLabel(dealTicket, profit, reason);
}

//+------------------------------------------------------------------+
//| OnTester - Custom optimization criterion                          |
//+------------------------------------------------------------------+
double OnTester()
{
   // no trades            -> 0 (correctly worst)
   // trades, zero losses  -> high fitness scaled by trade count
   // normal               -> profit factor
   double trades = TesterStatistics(STAT_TRADES);
   if(trades < 1) return 0.0;
   double totalProfit = TesterStatistics(STAT_GROSS_PROFIT);
   double totalLoss   = MathAbs(TesterStatistics(STAT_GROSS_LOSS));
   if(totalLoss <= 0.0)
      return (totalProfit > 0.0) ? 100.0 + trades : 0.0;
   return totalProfit / totalLoss;
}
