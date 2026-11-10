//+------------------------------------------------------------------+
//| ORB_Breakout_EA.mq5                                              |
//| Opening Range Breakout EA — self-contained, no external includes |
//| Range marked from configurable start time for configurable minutes|
//| Breakout confirmed on candle close past range on breakout TF     |
//|                                                                  |
//| SL modes: opposite range edge, fixed points, OR the low/high of  |
//| the breakout candle (with an optional point buffer past the wick).|
//|                                                                  |
//| v2.4 CHANGES:                                                    |
//|  - Defaults set to the WW4 config (best risk-adjusted result of  |
//|    WW3/WW4/WW5 comparison): 15-min OR, UTC offset 0, hard close  |
//|    off (overnight to SL/TP), TP:RR 1.5, risk 1.5% equity,         |
//|    trailing off, VWAP filter on, cutoff 21:00 GMT.                |
//|  - NEW optional adaptive filters (both off by default):           |
//|      InpUseMinPenetrationFilter - skip shallow breakout-candle     |
//|        penetrations (WW3/4/5 data: consistently the weakest       |
//|        bucket across all three independent runs).                 |
//|      InpUseMaxRangeFilter - skip when today's OR range exceeds     |
//|        a multiplier of its own rolling average (adaptive, not a   |
//|        fixed point value - targets the largest-range tail, which  |
//|        was never the best-performing bucket in any of the three   |
//|        runs, without hard-coding a threshold that stops matching  |
//|        reality once volatility regime shifts).                    |
//+------------------------------------------------------------------+
#property copyright "RoboQuant"
#property version   "2.40"
#property description "Opening range breakout with VWAP, spread, direction filters and breakout-candle stop"

//+------------------------------------------------------------------+
//| Enums                                                            |
//+------------------------------------------------------------------+
enum ENUM_DIR_FILTER
{
   DIR_BOTH   = 0,   // Buy + Sell
   DIR_LONG   = 1,   // Buy only
   DIR_SHORT  = 2    // Sell only
};

enum ENUM_SL_MODE
{
   SL_OR_EDGE         = 0,   // SL at opposite edge of range (or mid + buffer)
   SL_FIXED_PTS       = 1,   // SL fixed points from entry
   SL_BREAKOUT_CANDLE = 2    // SL at low/high of the breakout candle
};

enum ENUM_OR_SL_PLACEMENT
{
   OR_SL_OPPOSITE = 0,   // SL at opposite edge of range
   OR_SL_MID      = 1    // SL at range midpoint
};

enum ENUM_TP_MODE
{
   TP_NONE        = 0,   // No TP — close at hard close time only
   TP_RISK_REWARD = 1,   // TP at R multiples of SL distance
   TP_FIXED_PTS   = 2    // TP fixed points from entry
};

enum ENUM_RISK_MODE
{
   RISK_PCT_EQUITY  = 0,  // Risk % of account equity per trade
   RISK_FIXED_MONEY = 1   // Risk fixed dollar amount per trade
};

//+------------------------------------------------------------------+
//| Inputs — Session                                                  |
//+------------------------------------------------------------------+
input group "=== Session (GMT times) ==="
input int   InpOrStartHourGMT        = 16;     // OR start hour (GMT)
input int   InpOrStartMinuteGMT      = 30;     // OR start minute (GMT)
input int   InpOrDurationMinutes     = 15;     // OR duration in minutes
input int   InpBrokerUtcOffset       = 0;      // Broker UTC offset (hours)
input int   InpTradeCutoffHourGMT    = 21;     // No new entries after this hour (GMT)
input int   InpTradeCutoffMinuteGMT  = 0;      // No new entries after this minute (GMT)
input bool  InpUseHardClose          = false;  // Use hard close (false = let positions run to SL/TP overnight)
input int   InpHardCloseHourGMT      = 22;     // Force close all positions hour (GMT)
input int   InpHardCloseMinuteGMT    = 0;      // Force close all positions minute (GMT)

//+------------------------------------------------------------------+
//| Inputs — Breakout                                                 |
//+------------------------------------------------------------------+
input group "=== Breakout ==="
input ENUM_TIMEFRAMES InpBreakoutTf = PERIOD_M5; // Breakout confirmation TF
input int   InpBreakoutBeyondPts     = 0;         // Min close beyond range (points, 0=any)

//+------------------------------------------------------------------+
//| Inputs — Direction filter                                         |
//+------------------------------------------------------------------+
input group "=== Direction filter ==="
input ENUM_DIR_FILTER InpDirFilter = DIR_BOTH;   // Allowed trade directions

//+------------------------------------------------------------------+
//| Inputs — VWAP filter                                              |
//+------------------------------------------------------------------+
input group "=== VWAP filter ==="
input bool  InpUseVwapFilter      = true;         // Enable VWAP direction filter
input int   InpVwapAnchorHourGMT  = 0;            // VWAP session anchor hour (GMT)
input int   InpVwapAnchorMinGMT   = 0;            // VWAP session anchor minute (GMT)

//+------------------------------------------------------------------+
//| Inputs — Spread filter                                             |
//+------------------------------------------------------------------+
input group "=== Spread filter ==="
input bool  InpUseSpreadFilter    = false;        // Enable spread filter
input int   InpMaxSpreadPts        = 50;          // Max spread allowed (points)

//+------------------------------------------------------------------+
//| Inputs — Stop loss                                                 |
//+------------------------------------------------------------------+
input group "=== Stop loss ==="
input ENUM_SL_MODE      InpSlMode        = SL_OR_EDGE;     // SL placement mode
input ENUM_OR_SL_PLACEMENT InpOrSlPlace  = OR_SL_OPPOSITE; // OR SL placement (when SL_OR_EDGE)
input int               InpSlBufferPts   = 10;             // SL buffer past OR edge (points)
input int               InpFixedSlPts    = 500;            // Fixed SL distance (points)
// --- Breakout-candle stop (when InpSlMode = SL_BREAKOUT_CANDLE) ---
input bool              InpUseBoCandleBuffer = true;       // Add buffer past breakout-candle wick (optional)
input int               InpBoCandleBufferPts = 20;         // Breakout-candle SL buffer (points)

//+------------------------------------------------------------------+
//| Inputs — Take profit                                               |
//+------------------------------------------------------------------+
input group "=== Take profit ==="
input ENUM_TP_MODE   InpTpMode       = TP_RISK_REWARD; // TP mode
input double         InpTpRR         = 1.5;            // Risk:Reward ratio (when TP_RISK_REWARD)
input int            InpFixedTpPts   = 500;            // Fixed TP distance (points)

//+------------------------------------------------------------------+
//| Inputs — Risk                                                      |
//+------------------------------------------------------------------+
input group "=== Risk ==="
input ENUM_RISK_MODE  InpRiskMode        = RISK_PCT_EQUITY; // Risk sizing mode
input double          InpRiskPct         = 1.5;       // Risk % of equity per trade
input double          InpRiskFixedMoney  = 100.0;     // Risk fixed $ per trade
input double          InpMaxDailyLossPct  = 3.0;       // Max daily loss % (stops trading)
input int             InpMaxTradesPerDay  = 1;        // Max trades per day (min 1)

//+------------------------------------------------------------------+
//| Inputs — Trade management                                          |
//+------------------------------------------------------------------+
input group "=== Trade management ==="
input bool  InpUseTrailing     = false;      // Enable trailing stop
input int   InpTrailStartPts   = 500;       // Trail activation (points in profit)
input int   InpTrailStepPts    = 100;       // Trail step (points)
input int   InpDeviationPts    = 30;        // Max slippage (points)

//+------------------------------------------------------------------+
//| Inputs — Orders                                                    |
//+------------------------------------------------------------------+
input group "=== Orders ==="
input long  InpMagic        = 29042802;     // Magic number
input string InpComment     = "ORB_BRK";    // Order comment

//+------------------------------------------------------------------+
//| Inputs — Visuals                                                   |
//+------------------------------------------------------------------+
input group "=== Visuals ==="
input bool  InpShowObjects   = true;        // Show range lines on chart
input bool  InpDebug         = false;        // Debug logging

input group "=== Stats file (v2.3) ==="
input bool   InpSaveStatsFile     = true;               // Save a stats file after each backtest
input string InpStatsFileName     = "ORB_Stats.csv";    // File name (MQL5/Files, or Common/Files)
input bool   InpStatsFileCommon   = false;               // Save to the shared Common/Files folder
input bool   InpStatsPerTradeRows = true;                // Also log one row per individual trade

input group "=== Adaptive filters (v2.4 - optional, off by default) ==="
input bool   InpUseMinPenetrationFilter = false;  // Require min breakout-candle penetration past the range edge
input int    InpMinPenetrationPts       = 1000;   // Min penetration (broker points; WW3/4/5 data: weakest bucket was shallow breaks)
input bool   InpUseMaxRangeFilter       = false;  // Skip trades when today's OR range is abnormally large
input double InpMaxRangeAvgMultiplier   = 1.8;    // Skip if range > multiplier x rolling average range
input int    InpRangeAvgLookbackDays    = 20;     // Rolling average window (days) for the range filter

//+------------------------------------------------------------------+
//| Globals                                                           |
//+------------------------------------------------------------------+
string   EA_PREFIX = "ORB_";

// Session state
int      g_sessYmd         = 0;
double   g_dayStartEquity   = 0.0;
bool     g_blockedLoss      = false;
int      g_tradesToday      = 0;
bool     g_rangeComputed    = false;

// Opening range
double   g_orHigh           = 0.0;
double   g_orLow            = 0.0;
int      g_orYmd            = 0;
datetime g_orStartTime      = 0;
datetime g_orEndTime        = 0;

// VWAP (O+H+L+C)/4 accumulators
double   g_vwapCumPV        = 0.0;
double   g_vwapCumVol       = 0.0;
int      g_vwapYmd          = 0;
datetime g_vwapLastBar      = 0;

// Breakout bar tracking (prevent duplicate signals)
datetime g_lastProcessedBar = 0;

// Trailing stop state
double   g_trailStopPrice   = 0.0;
bool     g_trailActive      = false;
bool     g_trailAtBreakeven = false;

//+------------------------------------------------------------------+
//| Utility — Logging                                                 |
//+------------------------------------------------------------------+
void LogD(const string msg)
{
   // [v2.1] never print during optimization - per-pass logging slows agents badly
   if(InpDebug && !(bool)MQLInfoInteger(MQL_OPTIMIZATION)) Print("[ORB] ", msg);
}

//+------------------------------------------------------------------+
//| [v2.2] ORB STATISTICS RECORDER                                    |
//| Records, in BROKER POINTS (and index points for readability):     |
//|   - OR range size per day (regardless of whether a trade fires)   |
//|   - SL distance per trade (whatever SL mode placed it)            |
//|   - TP distance per trade (whatever TP mode placed it)            |
//|   - Breakout-candle penetration: from the broken range edge       |
//|     (orHigh for longs / orLow for shorts) to the candle CLOSE     |
//| Prints each observation + running average, and a full summary on  |
//| deinit. Use the averages to set optimization Start/Step/Stop      |
//| ranges grounded in real data. Silent during optimization.         |
//+------------------------------------------------------------------+
struct SStat { int n; double sum; double mn; double mx; };
SStat g_statRange = {0,0,DBL_MAX,-DBL_MAX};
SStat g_statSL    = {0,0,DBL_MAX,-DBL_MAX};
SStat g_statTP    = {0,0,DBL_MAX,-DBL_MAX};
SStat g_statPen   = {0,0,DBL_MAX,-DBL_MAX};

void StatAdd(SStat &s, double v)
{
   s.n++; s.sum += v;
   if(v < s.mn) s.mn = v;
   if(v > s.mx) s.mx = v;
}
double StatAvg(const SStat &s) { return (s.n > 0) ? s.sum / s.n : 0.0; }

// Broker points per 1 index/price unit (e.g. NAS100 2-digit: 100 pts = 1 index pt)
double PtsPerUnit() { double pt = SymbolInfoDouble(_Symbol, SYMBOL_POINT); return (pt > 0) ? 1.0/pt : 0; }

void StatLog(string label, const SStat &s, double lastPts)
{
   if((bool)MQLInfoInteger(MQL_OPTIMIZATION)) return;
   double ppu = PtsPerUnit();
   PrintFormat("[ORB-STATS] %s: %.0f pts (%.1f index pts) | running avg %.0f pts over %d obs",
               label, lastPts, (ppu > 0 ? lastPts/ppu : 0), StatAvg(s), s.n);
}
void StatSummary()
{
   if((bool)MQLInfoInteger(MQL_OPTIMIZATION)) return;
   double ppu = PtsPerUnit();
   Print("[ORB-STATS] ================ SUMMARY (broker points) ================");
   PrintFormat("[ORB-STATS] OR range   : n=%4d  avg=%7.0f  min=%7.0f  max=%7.0f  (avg %.1f index pts)",
               g_statRange.n, StatAvg(g_statRange), (g_statRange.n?g_statRange.mn:0), (g_statRange.n?g_statRange.mx:0),
               (ppu>0?StatAvg(g_statRange)/ppu:0));
   PrintFormat("[ORB-STATS] SL dist    : n=%4d  avg=%7.0f  min=%7.0f  max=%7.0f  (avg %.1f index pts)",
               g_statSL.n, StatAvg(g_statSL), (g_statSL.n?g_statSL.mn:0), (g_statSL.n?g_statSL.mx:0),
               (ppu>0?StatAvg(g_statSL)/ppu:0));
   PrintFormat("[ORB-STATS] TP dist    : n=%4d  avg=%7.0f  min=%7.0f  max=%7.0f  (avg %.1f index pts)",
               g_statTP.n, StatAvg(g_statTP), (g_statTP.n?g_statTP.mn:0), (g_statTP.n?g_statTP.mx:0),
               (ppu>0?StatAvg(g_statTP)/ppu:0));
   PrintFormat("[ORB-STATS] BO penetr. : n=%4d  avg=%7.0f  min=%7.0f  max=%7.0f  (avg %.1f index pts)",
               g_statPen.n, StatAvg(g_statPen), (g_statPen.n?g_statPen.mn:0), (g_statPen.n?g_statPen.mx:0),
               (ppu>0?StatAvg(g_statPen)/ppu:0));
   Print("[ORB-STATS] Use these averages to anchor optimization Start/Step/Stop ranges.");
   Print("[ORB-STATS] ==========================================================");
}

//+------------------------------------------------------------------+
//| [v2.3] STATS FILE WRITER                                          |
//| Writes a CSV so every backtest leaves behind a document you can   |
//| open in Excel/Sheets without scrolling the Journal:                |
//|   - one row per day the OR range is computed                       |
//|   - one row per trade opened (if InpStatsPerTradeRows)              |
//|   - a final SUMMARY block (avg/min/max for all four metrics)        |
//| Skipped entirely during optimization (thousands of files/run).     |
//+------------------------------------------------------------------+
int g_statFile = INVALID_HANDLE;

//+------------------------------------------------------------------+
//| [v2.4] ADAPTIVE FILTERS - globals                                  |
//+------------------------------------------------------------------+
double g_rangeHist[];              // rolling history of daily OR ranges, broker points
bool   g_rangeFilterBlocked = false; // set once per day when ComputeOpeningRange runs
double g_lastPenetrationPts = 0;    // set by DetectBreakout() when a breakout fires

void PushRangeHistory(double pts)
{
   int n = ArraySize(g_rangeHist);
   ArrayResize(g_rangeHist, n + 1);
   g_rangeHist[n] = pts;
}
double RollingAvgRange(int lookback)
{
   int n = ArraySize(g_rangeHist);
   if(n == 0) return 0.0;
   int start = MathMax(0, n - lookback);
   double sum = 0; int cnt = 0;
   for(int i = start; i < n; i++) { sum += g_rangeHist[i]; cnt++; }
   return (cnt > 0) ? sum / cnt : 0.0;
}

void StatFileOpen()
{
   if(!InpSaveStatsFile) return;
   if((bool)MQLInfoInteger(MQL_OPTIMIZATION)) return;

   int flags = FILE_WRITE | FILE_CSV | FILE_ANSI;
   if(InpStatsFileCommon) flags |= FILE_COMMON;

   g_statFile = FileOpen(InpStatsFileName, flags, ',');
   if(g_statFile == INVALID_HANDLE)
   {
      Print("[ORB-STATS] ERROR: could not open stats file '", InpStatsFileName,
            "' err=", GetLastError());
      return;
   }
   FileWrite(g_statFile, "EventType", "DateTime", "Direction",
             "RangePts","RangeIdxPts", "SLPts","SLIdxPts",
             "TPPts","TPIdxPts", "PenetrationPts","PenetrationIdxPts");
   PrintFormat("[ORB-STATS] Writing stats file: %s%s",
               InpStatsFileName, InpStatsFileCommon ? " (Common\\Files)" : " (MQL5\\Files)");
}
void StatFileWriteRange(double rangePts)
{
   if(g_statFile == INVALID_HANDLE) return;
   double ppu = PtsPerUnit();
   FileWrite(g_statFile, "OR_RANGE", TimeToString(TimeCurrent(), TIME_DATE|TIME_MINUTES), "",
             rangePts, (ppu>0?rangePts/ppu:0), "","", "","", "","");
}
void StatFileWriteTrade(int dir, double slPts, double tpPts, double penPts)
{
   if(g_statFile == INVALID_HANDLE || !InpStatsPerTradeRows) return;
   double ppu = PtsPerUnit();
   FileWrite(g_statFile, "TRADE", TimeToString(TimeCurrent(), TIME_DATE|TIME_MINUTES),
             (dir>0?"LONG":"SHORT"),
             "","",
             slPts, (ppu>0?slPts/ppu:0),
             tpPts, (ppu>0?tpPts/ppu:0),
             penPts, (ppu>0?penPts/ppu:0));
}
void StatFileWriteSummaryAndClose()
{
   if(g_statFile == INVALID_HANDLE) return;
   double ppu = PtsPerUnit();

   FileWrite(g_statFile, "", "", "", "", "", "", "", "", "", "", "");   // blank spacer row
   FileWrite(g_statFile, "SUMMARY","Metric","N","AvgPts","AvgIdxPts","MinPts","MaxPts","","","","");
   FileWrite(g_statFile, "SUMMARY","OR_Range", g_statRange.n, StatAvg(g_statRange),
             (ppu>0?StatAvg(g_statRange)/ppu:0),
             (g_statRange.n?g_statRange.mn:0), (g_statRange.n?g_statRange.mx:0), "","","","");
   FileWrite(g_statFile, "SUMMARY","SL_Distance", g_statSL.n, StatAvg(g_statSL),
             (ppu>0?StatAvg(g_statSL)/ppu:0),
             (g_statSL.n?g_statSL.mn:0), (g_statSL.n?g_statSL.mx:0), "","","","");
   FileWrite(g_statFile, "SUMMARY","TP_Distance", g_statTP.n, StatAvg(g_statTP),
             (ppu>0?StatAvg(g_statTP)/ppu:0),
             (g_statTP.n?g_statTP.mn:0), (g_statTP.n?g_statTP.mx:0), "","","","");
   FileWrite(g_statFile, "SUMMARY","BO_Penetration", g_statPen.n, StatAvg(g_statPen),
             (ppu>0?StatAvg(g_statPen)/ppu:0),
             (g_statPen.n?g_statPen.mn:0), (g_statPen.n?g_statPen.mx:0), "","","","");

   FileFlush(g_statFile);
   FileClose(g_statFile);
   g_statFile = INVALID_HANDLE;
   PrintFormat("[ORB-STATS] Stats file saved: %s%s",
               InpStatsFileName, InpStatsFileCommon ? " (Common\\Files)" : " (MQL5\\Files)");
}

//+------------------------------------------------------------------+
//| Utility — Time helpers (GMT-based)                                |
//+------------------------------------------------------------------+
// Convert broker server time to approximate GMT.
datetime BrokerToGMT(datetime brokerTime)
{
   return (datetime)(brokerTime - (long)InpBrokerUtcOffset * 3600);
}

// Convert GMT to broker server time.
datetime GMTToBroker(datetime gmtTime)
{
   return (datetime)(gmtTime + (long)InpBrokerUtcOffset * 3600);
}

// Get the GMT hour and minute from broker time.
void GetGMTHM(datetime brokerTime, int &hour, int &minute)
{
   datetime gmt = BrokerToGMT(brokerTime);
   hour   = (int)((gmt % 86400) / 3600);
   minute = (int)((gmt % 3600) / 60);
}

// Get day-of-year key from broker time (for session reset detection).
int DateKeyFromBroker(datetime brokerTime)
{
   MqlDateTime dt;
   TimeToStruct(brokerTime, dt);
   return dt.year * 10000 + dt.mon * 100 + dt.day;
}

// Is current broker time past the GMT trade cutoff?
bool PastTradeCutoff()
{
   int h, m;
   GetGMTHM(TimeCurrent(), h, m);
   int nowMin  = h * 60 + m;
   int cutMin  = InpTradeCutoffHourGMT * 60 + InpTradeCutoffMinuteGMT;
   return (nowMin >= cutMin);
}

// Is current broker time past the GMT hard close?
bool PastHardClose()
{
   int h, m;
   GetGMTHM(TimeCurrent(), h, m);
   int nowMin  = h * 60 + m;
   int closeMin = InpHardCloseHourGMT * 60 + InpHardCloseMinuteGMT;
   return (nowMin >= closeMin);
}

// Is current broker time within the OR formation window?
bool WithinOrWindow()
{
   int h, m;
   GetGMTHM(TimeCurrent(), h, m);
   int nowMin   = h * 60 + m;
   int orStart  = InpOrStartHourGMT * 60 + InpOrStartMinuteGMT;
   int orEnd    = orStart + InpOrDurationMinutes;
   return (nowMin >= orStart && nowMin < orEnd);
}

// Is the OR formation window completed for today?
bool OrWindowComplete()
{
   int h, m;
   GetGMTHM(TimeCurrent(), h, m);
   int nowMin   = h * 60 + m;
   int orEnd    = InpOrStartHourGMT * 60 + InpOrStartMinuteGMT + InpOrDurationMinutes;
   return (nowMin >= orEnd);
}

//+------------------------------------------------------------------+
//| Opening Range — Compute from bar data                             |
//+------------------------------------------------------------------+
// Scans bars on InpBreakoutTf to find the highest high and lowest low
// within the GMT OR window (InpOrStartHourGMT:Minute to +Duration).
// Must be called AFTER the OR window has ended (OrWindowComplete() == true).
bool ComputeOpeningRange()
{
   int todayKey = DateKeyFromBroker(TimeCurrent());
   if(g_rangeComputed && g_orYmd == todayKey)
      return true;  // already computed for today

   double pt = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   if(pt <= 0.0) return false;

   // Calculate broker-time boundaries of the OR window.
   // Build the GMT start and end datetimes for today, then convert.
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   // Build GMT date for OR start
   MqlDateTime dtGmt;
   TimeToStruct(BrokerToGMT(TimeCurrent()), dtGmt);
   // Construct the GMT start datetime for today's OR
   int gmtYear  = dtGmt.year;
   int gmtMon   = dtGmt.mon;
   int gmtDay   = dtGmt.day;
   // Handle midnight wrap: if OR starts near midnight GMT, the "day" in GMT
   // might differ from broker day. We use the GMT date as reference.
   MqlDateTime orStartDt;
   orStartDt.year  = gmtYear;
   orStartDt.mon   = gmtMon;
   orStartDt.day   = gmtDay;
   orStartDt.hour  = InpOrStartHourGMT;
   orStartDt.min   = InpOrStartMinuteGMT;
   orStartDt.sec   = 0;
   orStartDt.day_of_week = 0;
   orStartDt.day_of_year = 0;
   datetime orStartGMT  = StructToTime(orStartDt);
   datetime orEndGMT    = orStartGMT + InpOrDurationMinutes * 60;
   datetime orStartBrk  = GMTToBroker(orStartGMT);
   datetime orEndBrk     = GMTToBroker(orEndGMT);

   g_orStartTime = orStartBrk;
   g_orEndTime   = orEndBrk;

   // Scan bars: find bars whose open time falls within [orStartBrk, orEndBrk).
   double hi = -DBL_MAX;
   double lo =  DBL_MAX;
   bool   found = false;
   int    maxBars = 5000;

   for(int i = 1; i <= maxBars; i++)
   {
      datetime bt = iTime(_Symbol, InpBreakoutTf, i);
      if(bt <= 0) break;
      if(bt < orStartBrk) break;  // bars are descending, past start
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

   LogD(StringFormat("OR computed: High=%.5f Low=%.5f [%s - %s]",
        g_orHigh, g_orLow,
        TimeToString(orStartBrk), TimeToString(orEndBrk)));

   // [v2.2] record OR range size in broker points (once per day)
   double ptStat = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   if(ptStat > 0)
   {
      double rangePts = (g_orHigh - g_orLow) / ptStat;
      StatAdd(g_statRange, rangePts);
      StatLog("OR range", g_statRange, rangePts);
      StatFileWriteRange(rangePts);

      // [v2.4] adaptive max-range filter: compare TODAY's range to the
      // rolling average of the PREVIOUS N days (today not yet included),
      // so the threshold adapts to the current volatility regime instead
      // of a fixed point value. Trading data (WW3/WW4/WW5) showed the
      // largest-range quartile was consistently the weakest or tied-
      // weakest bucket, never the best - this filter targets that tail.
      double avgRangePts = RollingAvgRange(InpRangeAvgLookbackDays);
      g_rangeFilterBlocked = (InpUseMaxRangeFilter && avgRangePts > 0 &&
                              rangePts > avgRangePts * InpMaxRangeAvgMultiplier);
      if(g_rangeFilterBlocked)
         LogD(StringFormat("Range filter: today=%.0fpts > %.1fx avg(%.0fpts, %d days) - trading blocked today",
              rangePts, InpMaxRangeAvgMultiplier, avgRangePts, InpRangeAvgLookbackDays));
      PushRangeHistory(rangePts);   // add AFTER computing the average so today isn't self-compared
   }
   return true;
}

//+------------------------------------------------------------------+
//| Breakout detection — on closed candle close                       |
//+------------------------------------------------------------------+
// Returns: +1 = long breakout, -1 = short breakout, 0 = no breakout.
// Checks bar[1] on InpBreakoutTf (the most recently CLOSED bar).
int DetectBreakout()
{
   if(!g_rangeComputed) return 0;
   if(PastTradeCutoff()) return 0;

   double pt = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   if(pt <= 0.0) return 0;

   // Only evaluate the last closed bar
   datetime barTime = iTime(_Symbol, InpBreakoutTf, 1);
   if(barTime <= 0) return 0;

   // Prevent processing the same bar twice
   if(barTime <= g_lastProcessedBar) return 0;

   // Bar must be after the OR window ended
   if(barTime < g_orEndTime) return 0;

   // Bar must belong to today's session (not a stale bar from yesterday)
   int barDayKey = DateKeyFromBroker(barTime);
   int todayKey  = DateKeyFromBroker(TimeCurrent());
   if(barDayKey != todayKey) return 0;

   double closePrice = iClose(_Symbol, InpBreakoutTf, 1);
   if(closePrice <= 0.0) return 0;

   double eps = (InpBreakoutBeyondPts > 0) ? (InpBreakoutBeyondPts * pt) : 0.0;
   bool longBreakout  = (closePrice > g_orHigh + eps);
   bool shortBreakout = (closePrice < g_orLow - eps);

   // Mark this bar as processed
   g_lastProcessedBar = barTime;

   // [v2.4] record penetration (broken edge -> candle close) for the filter
   if(longBreakout && !shortBreakout)
   {
      g_lastPenetrationPts = (closePrice - g_orHigh) / pt;
      return 1;
   }
   if(shortBreakout && !longBreakout)
   {
      g_lastPenetrationPts = (g_orLow - closePrice) / pt;
      return -1;
   }
   // If both true simultaneously (extremely unlikely), no trade
   return 0;
}

//+------------------------------------------------------------------+
//| SL/TP Calculation                                                 |
//+------------------------------------------------------------------+
// Computes SL and TP price levels from entry price.
// dir: +1 long, -1 short. entry: the intended entry price.
// slOut/tpOut: set to the SL/TP prices (0.0 if no TP).
// slDistOut: the SL distance in price (used for R:R TP and lot sizing).
// Returns true if SL could be computed.
bool CalcSlTp(const int dir, const double entry, double &slOut, double &tpOut, double &slDistOut)
{
   slOut = 0.0;
   tpOut = 0.0;
   slDistOut = 0.0;

   double pt = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   int    dg = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   if(pt <= 0.0) return false;

   // --- Stop Loss ---
   if(InpSlMode == SL_OR_EDGE)
   {
      if(!g_rangeComputed) return false;

      double slRef = 0.0;
      if(InpOrSlPlace == OR_SL_OPPOSITE)
      {
         // Long SL = OR Low - buffer; Short SL = OR High + buffer
         slRef = (dir > 0) ? g_orLow : g_orHigh;
         double buffer = InpSlBufferPts * pt;
         slOut = (dir > 0) ? NormalizeDouble(slRef - buffer, dg)
                          : NormalizeDouble(slRef + buffer, dg);
      }
      else // OR_SL_MID
      {
         double mid = (g_orHigh + g_orLow) / 2.0;
         double buffer = InpSlBufferPts * pt;
         slOut = (dir > 0) ? NormalizeDouble(mid - buffer, dg)
                          : NormalizeDouble(mid + buffer, dg);
      }
   }
   else if(InpSlMode == SL_FIXED_PTS)
   {
      double dist = InpFixedSlPts * pt;
      slOut = (dir > 0) ? NormalizeDouble(entry - dist, dg)
                        : NormalizeDouble(entry + dist, dg);
   }
   else // SL_BREAKOUT_CANDLE
   {
      // Breakout candle = bar[1] on the breakout timeframe (the candle whose
      // close triggered the signal). Long -> candle low; Short -> candle high.
      double bcHigh = iHigh(_Symbol, InpBreakoutTf, 1);
      double bcLow  = iLow(_Symbol,  InpBreakoutTf, 1);
      if(bcHigh <= 0.0 || bcLow <= 0.0) return false;

      // Optional buffer in points past the wick.
      double buffer = InpUseBoCandleBuffer ? (InpBoCandleBufferPts * pt) : 0.0;
      slOut = (dir > 0) ? NormalizeDouble(bcLow  - buffer, dg)
                        : NormalizeDouble(bcHigh + buffer, dg);
   }

   slDistOut = MathAbs(entry - slOut);
   if(slDistOut <= 0.0) return false;

   // --- Take Profit ---
   if(InpTpMode == TP_NONE)
   {
      tpOut = 0.0;  // No TP — close only at hard close time
   }
   else if(InpTpMode == TP_RISK_REWARD)
   {
      double tpDist = slDistOut * InpTpRR;
      tpOut = (dir > 0) ? NormalizeDouble(entry + tpDist, dg)
                        : NormalizeDouble(entry - tpDist, dg);
   }
   else // TP_FIXED_PTS
   {
      double tpDist = InpFixedTpPts * pt;
      tpOut = (dir > 0) ? NormalizeDouble(entry + tpDist, dg)
                        : NormalizeDouble(entry - tpDist, dg);
   }

   return true;
}

//+------------------------------------------------------------------+
//| VWAP (O+H+L+C)/4 — Self-contained engine                         |
//+------------------------------------------------------------------+
void VwapRebuild()
{
   g_vwapCumPV  = 0.0;
   g_vwapCumVol = 0.0;
   g_vwapLastBar = 0;

   int todayKey = DateKeyFromBroker(TimeCurrent());
   g_vwapYmd = todayKey;

   // Compute anchor in broker time
   MqlDateTime dtGmt;
   TimeToStruct(BrokerToGMT(TimeCurrent()), dtGmt);
   MqlDateTime ancDt;
   ancDt.year = dtGmt.year;  ancDt.mon = dtGmt.mon;  ancDt.day = dtGmt.day;
   ancDt.hour = InpVwapAnchorHourGMT;  ancDt.min = InpVwapAnchorMinGMT;
   ancDt.sec = 0; ancDt.day_of_week = 0; ancDt.day_of_year = 0;
   datetime anchorBrk = GMTToBroker(StructToTime(ancDt));

   int maxBars = 5000;
   for(int i = maxBars; i >= 1; i--)
   {
      datetime bt = iTime(_Symbol, InpBreakoutTf, i);
      if(bt <= 0) continue;
      if(bt < anchorBrk) continue;
      if(DateKeyFromBroker(bt) != todayKey) continue;

      double o = iOpen(_Symbol,  InpBreakoutTf, i);
      double h = iHigh(_Symbol,  InpBreakoutTf, i);
      double l = iLow(_Symbol,   InpBreakoutTf, i);
      double c = iClose(_Symbol, InpBreakoutTf, i);
      if(o <= 0.0 || h <= 0.0 || l <= 0.0 || c <= 0.0) continue;

      double tp4 = (o + h + l + c) / 4.0;      // (O+H+L+C)/4
      double vol = (double)iTickVolume(_Symbol, InpBreakoutTf, i);
      if(vol <= 0.0) vol = 1.0;

      g_vwapCumPV  += tp4 * vol;
      g_vwapCumVol += vol;
      g_vwapLastBar = bt;
   }
}

double VwapValue()
{
   int todayKey = DateKeyFromBroker(TimeCurrent());
   if(todayKey != g_vwapYmd || g_vwapCumVol <= 0.0)
      VwapRebuild();
   else
   {
      // Incrementally fold any newly closed bars
      for(int i = 1; i <= 50; i++)
      {
         datetime bt = iTime(_Symbol, InpBreakoutTf, i);
         if(bt <= 0) break;
         if(bt <= g_vwapLastBar) break;
         if(DateKeyFromBroker(bt) != todayKey) break;

         double o = iOpen(_Symbol,  InpBreakoutTf, i);
         double h = iHigh(_Symbol,  InpBreakoutTf, i);
         double l = iLow(_Symbol,   InpBreakoutTf, i);
         double c = iClose(_Symbol, InpBreakoutTf, i);
         if(o <= 0.0 || h <= 0.0 || l <= 0.0 || c <= 0.0) continue;

         double tp4 = (o + h + l + c) / 4.0;
         double vol = (double)iTickVolume(_Symbol, InpBreakoutTf, i);
         if(vol <= 0.0) vol = 1.0;

         g_vwapCumPV  += tp4 * vol;
         g_vwapCumVol += vol;
         g_vwapLastBar = bt;
      }
   }
   if(g_vwapCumVol <= 0.0) return 0.0;
   return g_vwapCumPV / g_vwapCumVol;
}

//+------------------------------------------------------------------+
//| Utility — Detect correct filling mode for this symbol            |
//+------------------------------------------------------------------+
// Returns the filling mode supported by the symbol/broker.
// Tries IOC first (most common for exchange instruments like NDX100),
// then FOK, then RETURN as fallbacks.
ENUM_ORDER_TYPE_FILLING GetFillingMode()
{
   long fillFlags = (long)SymbolInfoInteger(_Symbol, SYMBOL_FILLING_MODE);

   // IOC is bit 1 (value 2)
   if((fillFlags & SYMBOL_FILLING_IOC) != 0)
      return ORDER_FILLING_IOC;

   // FOK is bit 0 (value 1)
   if((fillFlags & SYMBOL_FILLING_FOK) != 0)
      return ORDER_FILLING_FOK;

   // RETURN is bit 2 (value 4)
   if((fillFlags & 4) != 0)
      return ORDER_FILLING_RETURN;

   // Fallback: IOC (most compatible)
   return ORDER_FILLING_IOC;
}

//+------------------------------------------------------------------+
//| Filters — Direction, VWAP, Spread, Tradability                  |
//+------------------------------------------------------------------+
// Direction filter: blocks trades not matching InpDirFilter.
bool DirFilterOk(const int dir)
{
   if(InpDirFilter == DIR_BOTH) return true;
   if(InpDirFilter == DIR_LONG  && dir > 0) return true;
   if(InpDirFilter == DIR_SHORT && dir < 0) return true;
   LogD(StringFormat("Dir filter block: dir=%d filter=%d", dir, (int)InpDirFilter));
   return false;
}

// VWAP filter: buy only above VWAP, sell only below.
bool VwapFilterOk(const int dir)
{
   if(!InpUseVwapFilter) return true;
   double v = VwapValue();
   if(v <= 0.0) return true;  // no data yet, don't block

   double ref = iClose(_Symbol, InpBreakoutTf, 1);
   if(ref <= 0.0) ref = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   if(ref <= 0.0) return true;

   if(dir > 0 && ref <= v)
   {
      LogD(StringFormat("VWAP block long: close=%.5f <= vwap=%.5f", ref, v));
      return false;
   }
   if(dir < 0 && ref >= v)
   {
      LogD(StringFormat("VWAP block short: close=%.5f >= vwap=%.5f", ref, v));
      return false;
   }
   return true;
}

// Spread filter.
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

// Market tradability check.
bool MarketTradable()
{
   long tradeMode = (long)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_MODE);
   if(tradeMode == SYMBOL_TRADE_MODE_DISABLED ||
      tradeMode == SYMBOL_TRADE_MODE_CLOSEONLY)
   {
      LogD("Tradable block: symbol trade mode");
      return false;
   }
   // [FIX v2.1] Permission flags below reflect the terminal's AutoTrading
   // state and account settings. On OPTIMIZATION AGENTS these are routinely
   // false (agents run headless), which silently blocked every entry and
   // made all optimization passes report zero trades. They only make sense
   // live, so skip them entirely inside the tester/optimizer.
   if(!(bool)MQLInfoInteger(MQL_TESTER))
   {
      if(!(bool)MQLInfoInteger(MQL_TRADE_ALLOWED))           return false;
      if(!(bool)TerminalInfoInteger(TERMINAL_TRADE_ALLOWED))  return false;
      if(!(bool)AccountInfoInteger(ACCOUNT_TRADE_ALLOWED))    return false;
      if(!(bool)AccountInfoInteger(ACCOUNT_TRADE_EXPERT))      return false;
   }
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   if(ask <= 0.0 || bid <= 0.0) return false;
   return true;
}

//+------------------------------------------------------------------+
//| Risk — Lot sizing                                                 |
//+------------------------------------------------------------------+
double CalcLotSize(const double slDist)
{
   double riskMoney = 0.0;
   if(InpRiskMode == RISK_FIXED_MONEY)
   {
      riskMoney = InpRiskFixedMoney;
   }
   else // RISK_PCT_EQUITY
   {
      riskMoney = AccountInfoDouble(ACCOUNT_EQUITY) * InpRiskPct / 100.0;
   }
   if(riskMoney <= 0.0 || slDist <= 0.0) return 0.0;

   double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double tickSize  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tickValue <= 0.0 || tickSize <= 0.0) return 0.0;

   double lotSize = riskMoney / (slDist / tickSize * tickValue);

   // Normalize to symbol lot constraints
   double minLot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxLot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double lotStep = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(lotStep <= 0.0) lotStep = 0.01;

   lotSize = MathFloor(lotSize / lotStep) * lotStep;
   lotSize = MathMax(lotSize, minLot);
   lotSize = MathMin(lotSize, maxLot);

   // Check margin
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
//| Trade management — Trailing stop                                  |
//+------------------------------------------------------------------+
void ManageTrailingStop()
{
   if(!InpUseTrailing) return;
   if(CountOurPositions() == 0)
   {
      g_trailActive      = false;
      g_trailAtBreakeven  = false;
      g_trailStopPrice    = 0.0;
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
            if(newSl > curSl + pt)  // only move SL up
            {
               // Step check: must move by at least trailStep
               if(newSl - curSl >= trailStep - pt)  // small tolerance
               {
                  MqlTradeRequest req; MqlTradeResult res;
                  ZeroMemory(req); ZeroMemory(res);
                  req.action   = TRADE_ACTION_SLTP;
                  req.symbol   = _Symbol;
                  req.sl       = newSl;
                  req.tp       = curTp;
                  req.position = ticket;
                  if(OrderSend(req, res) && res.retcode == TRADE_RETCODE_DONE)
                  {
                     LogD(StringFormat("Trail BUY: SL moved to %.5f", newSl));
                     g_trailAtBreakeven = true;
                  }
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
            if(newSl < curSl - pt || curSl <= 0.0)  // only move SL down
            {
               if(curSl - newSl >= trailStep - pt || curSl <= 0.0)
               {
                  MqlTradeRequest req; MqlTradeResult res;
                  ZeroMemory(req); ZeroMemory(res);
                  req.action   = TRADE_ACTION_SLTP;
                  req.symbol   = _Symbol;
                  req.sl       = newSl;
                  req.tp       = curTp;
                  req.position = ticket;
                  if(OrderSend(req, res) && res.retcode == TRADE_RETCODE_DONE)
                  {
                     LogD(StringFormat("Trail SELL: SL moved to %.5f", newSl));
                     g_trailAtBreakeven = true;
                  }
               }
            }
         }
      }
   } // end for
}

//+------------------------------------------------------------------+
//| Trade management — Hard close all our positions                   |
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
      req.action   = TRADE_ACTION_DEAL;
      req.symbol   = _Symbol;
      req.volume   = PositionGetDouble(POSITION_VOLUME);
      req.type     = closeType;
      req.position = ticket;
      req.deviation = InpDeviationPts;
      req.type_filling = GetFillingMode();
      // No price specified = market price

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
   // Find our position
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket <= 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if((long)PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;

      double fill = PositionGetDouble(POSITION_PRICE_OPEN);
      if(fill <= 0.0) return;

      int    dg    = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
      double pt    = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
      double newSl = 0.0, newTp = 0.0;

      if(slDist > 0.0)
         newSl = NormalizeDouble((dir > 0) ? (fill - slDist) : (fill + slDist), dg);
      if(tpDist > 0.0)
         newTp = NormalizeDouble((dir > 0) ? (fill + tpDist) : (fill - tpDist), dg);

      double curSl = PositionGetDouble(POSITION_SL);
      double curTp = PositionGetDouble(POSITION_TP);

      // If already close enough, skip
      if(MathAbs(curSl - newSl) < pt && MathAbs(curTp - newTp) < pt) return;

      MqlTradeRequest req; MqlTradeResult res;
      ZeroMemory(req); ZeroMemory(res);
      req.action   = TRADE_ACTION_SLTP;
      req.symbol   = _Symbol;
      req.sl       = newSl;
      req.tp       = newTp;
      req.position = ticket;

      if(!OrderSend(req, res) || res.retcode != TRADE_RETCODE_DONE)
         LogD(StringFormat("ReapplyStops fail rc=%d", res.retcode));
      else
         LogD(StringFormat("Stops fixed from fill=%.5f SL=%.5f TP=%.5f", fill, newSl, newTp));
      return;  // only one position
   }
}

//+------------------------------------------------------------------+
//| Entry — Open a trade on breakout                                  |
//+------------------------------------------------------------------+
bool OpenTrade(const int dir)
{
   // Guard checks
   if(CountOurPositions() > 0)  return false;
   if(g_blockedLoss)            return false;
   if(PastTradeCutoff())        return false;
   if(InpUseHardClose && PastHardClose()) return false;
   if(g_tradesToday >= InpMaxTradesPerDay) return false;
   if(!DirFilterOk(dir))       return false;
   if(!VwapFilterOk(dir))      return false;
   if(!SpreadOk())              return false;
   if(!MarketTradable())        return false;

   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double entry = (dir > 0) ? ask : bid;
   if(entry <= 0.0) return false;

   // Compute SL/TP from the expected entry price
   double sl, tp, slDist;
   if(!CalcSlTp(dir, entry, sl, tp, slDist)) return false;

   // Validate stops distance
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

   // Lot sizing based on risk
   double lots = CalcLotSize(slDist);
   if(lots <= 0.0) return false;

   // Send market order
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

   // SUCCESS — fix SL/TP from actual fill price.
   // For the breakout-candle stop the SL is an absolute price level (the
   // candle wick), not a distance from entry, so we keep that absolute level
   // rather than re-deriving it from the fill. For OR-edge / fixed modes the
   // SL is re-anchored to the fill so slippage doesn't change the risk.
   if(InpSlMode != SL_BREAKOUT_CANDLE)
   {
      double tpDist = (InpTpMode == TP_NONE) ? 0.0 : MathAbs(tp - entry);
      ReapplyStopsFromFill(dir, slDist, tpDist);
   }

   g_tradesToday++;

   // [v2.2] record trade stats in broker points
   double v2_slPts = 0, v2_tpPts = 0, v2_penPts = 0;
   if(pt > 0)
   {
      // SL distance (whatever mode placed it)
      if(sl > 0)
      {
         v2_slPts = MathAbs(entry - sl) / pt;
         StatAdd(g_statSL, v2_slPts);
         StatLog("SL dist", g_statSL, v2_slPts);
      }
      // TP distance (whatever mode placed it)
      if(tp > 0)
      {
         v2_tpPts = MathAbs(tp - entry) / pt;
         StatAdd(g_statTP, v2_tpPts);
         StatLog("TP dist", g_statTP, v2_tpPts);
      }
      // Breakout-candle penetration: broken range edge -> candle CLOSE
      double boClose = iClose(_Symbol, InpBreakoutTf, 1);
      if(boClose > 0 && g_rangeComputed)
      {
         double penPts = (dir > 0) ? (boClose - g_orHigh) / pt
                                   : (g_orLow - boClose) / pt;
         if(penPts >= 0)
         {
            v2_penPts = penPts;
            StatAdd(g_statPen, v2_penPts);
            StatLog("BO penetration", g_statPen, v2_penPts);
         }
      }
      StatFileWriteTrade(dir, v2_slPts, v2_tpPts, v2_penPts);   // [v2.3]
   }

   g_trailActive     = false;
   g_trailAtBreakeven = false;
   g_trailStopPrice   = 0.0;

   LogD(StringFormat("Trade opened: dir=%d lots=%.2f SL=%.5f TP=%.5f tradesToday=%d",
        dir, lots, sl, tp, g_tradesToday));
   return true;
}

//+------------------------------------------------------------------+
//| Visual — Draw OR range lines on chart                            |
//+------------------------------------------------------------------+
void DrawOrLines()
{
   if(!InpShowObjects || !g_rangeComputed) return;

   int    dg = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   double hi = NormalizeDouble(g_orHigh, dg);
   double lo = NormalizeDouble(g_orLow,  dg);
   string nh = EA_PREFIX + "ORH";
   string nl = EA_PREFIX + "ORL";

   if(ObjectFind(0, nh) < 0)
      ObjectCreate(0, nh, OBJ_HLINE, 0, 0, hi);
   else
      ObjectSetDouble(0, nh, OBJPROP_PRICE, hi);
   ObjectSetInteger(0, nh, OBJPROP_COLOR, clrCornflowerBlue);
   ObjectSetInteger(0, nh, OBJPROP_SELECTABLE, false);

   if(ObjectFind(0, nl) < 0)
      ObjectCreate(0, nl, OBJ_HLINE, 0, 0, lo);
   else
      ObjectSetDouble(0, nl, OBJPROP_PRICE, lo);
   ObjectSetInteger(0, nl, OBJPROP_COLOR, clrOrangeRed);
   ObjectSetInteger(0, nl, OBJPROP_SELECTABLE, false);

   // VWAP line
   if(InpUseVwapFilter)
   {
      double v = VwapValue();
      if(v > 0.0)
      {
         string nv = EA_PREFIX + "VWAP";
         if(ObjectFind(0, nv) < 0)
            ObjectCreate(0, nv, OBJ_HLINE, 0, 0, NormalizeDouble(v, dg));
         else
            ObjectSetDouble(0, nv, OBJPROP_PRICE, NormalizeDouble(v, dg));
         ObjectSetInteger(0, nv, OBJPROP_COLOR, clrMagenta);
         ObjectSetInteger(0, nv, OBJPROP_SELECTABLE, false);
         ObjectSetInteger(0, nv, OBJPROP_STYLE, STYLE_DASH);
      }
   }

   ChartRedraw();
}

void DeleteOrLines()
{
   ObjectDelete(0, EA_PREFIX + "ORH");
   ObjectDelete(0, EA_PREFIX + "ORL");
   ObjectDelete(0, EA_PREFIX + "VWAP");
}

//+------------------------------------------------------------------+
//| Session reset — new day                                           |
//+------------------------------------------------------------------+
void ResetIfNewDay()
{
   int todayKey = DateKeyFromBroker(TimeCurrent());
   if(todayKey != g_sessYmd)
   {
      g_sessYmd        = todayKey;
      g_blockedLoss    = false;
      g_dayStartEquity = AccountInfoDouble(ACCOUNT_EQUITY);
      g_rangeComputed  = false;
      g_orYmd          = 0;
      g_orHigh         = 0.0;
      g_orLow          = 0.0;
      g_orStartTime    = 0;
      g_orEndTime      = 0;
      g_tradesToday    = 0;
      g_lastProcessedBar = 0;
      g_vwapYmd        = 0;
      g_vwapCumPV      = 0.0;
      g_vwapCumVol     = 0.0;
      g_vwapLastBar    = 0;
      g_trailActive    = false;
      g_trailAtBreakeven = false;
      g_trailStopPrice = 0.0;
      LogD(StringFormat("New session day: key=%d", todayKey));
   }
}

//+------------------------------------------------------------------+
//| OnInit                                                            |
//+------------------------------------------------------------------+
int OnInit()
{
   // Validate inputs
   if(InpOrDurationMinutes < 1) return INIT_PARAMETERS_INCORRECT;
   if(InpBrokerUtcOffset < -12 || InpBrokerUtcOffset > 14) return INIT_PARAMETERS_INCORRECT;
   if(InpMaxTradesPerDay < 1) return INIT_PARAMETERS_INCORRECT;
   if(InpFixedSlPts < 0)  return INIT_PARAMETERS_INCORRECT;
   if(InpFixedTpPts < 0)  return INIT_PARAMETERS_INCORRECT;
   if(InpSlBufferPts < 0) return INIT_PARAMETERS_INCORRECT;
   if(InpBoCandleBufferPts < 0) return INIT_PARAMETERS_INCORRECT;
   if(InpTrailStartPts < 0 || InpTrailStepPts < 0) return INIT_PARAMETERS_INCORRECT;
   if(InpMaxSpreadPts < 0) return INIT_PARAMETERS_INCORRECT;

   // Risk validation
   if(InpRiskMode == RISK_FIXED_MONEY && InpRiskFixedMoney <= 0.0)
      return INIT_PARAMETERS_INCORRECT;
   if(InpRiskMode == RISK_PCT_EQUITY && InpRiskPct <= 0.0)
      return INIT_PARAMETERS_INCORRECT;
   if(InpMaxDailyLossPct <= 0.0) return INIT_PARAMETERS_INCORRECT;

   // TP validation
   if(InpTpMode == TP_RISK_REWARD && InpTpRR <= 0.0) return INIT_PARAMETERS_INCORRECT;
   if(InpTpMode == TP_FIXED_PTS && InpFixedTpPts <= 0) return INIT_PARAMETERS_INCORRECT;

   // Time validation: cutoff must be before hard close (when hard close active)
   if(InpUseHardClose)
   {
      int cutMin  = InpTradeCutoffHourGMT * 60 + InpTradeCutoffMinuteGMT;
      int closeMin = InpHardCloseHourGMT * 60 + InpHardCloseMinuteGMT;
      if(cutMin > closeMin) return INIT_PARAMETERS_INCORRECT;
   }

   // Safety: TP_NONE relies on the hard close as its only exit besides SL.
   // With hard close disabled, a TP_NONE position could only ever exit at
   // its stop loss (100% losing exits) — reject this combination.
   if(!InpUseHardClose && InpTpMode == TP_NONE)
   {
      Print("[ORB] INVALID CONFIG: Hard close disabled + TP mode NONE means positions can only exit at SL. Set a TP mode or enable hard close.");
      return INIT_PARAMETERS_INCORRECT;
   }

   // Initialize globals
   g_sessYmd        = DateKeyFromBroker(TimeCurrent());
   g_dayStartEquity = AccountInfoDouble(ACCOUNT_EQUITY);

   string hcText = InpUseHardClose
      ? StringFormat("%02d:%02d", InpHardCloseHourGMT, InpHardCloseMinuteGMT)
      : "DISABLED (positions run overnight to SL/TP)";
   Print(StringFormat("[ORB] EA initialized | OR=%02d:%02d GMT +%dm | Cutoff=%02d:%02d | HardClose=%s | TF=%d",
        InpOrStartHourGMT, InpOrStartMinuteGMT, InpOrDurationMinutes,
        InpTradeCutoffHourGMT, InpTradeCutoffMinuteGMT,
        hcText,
        (int)InpBreakoutTf));

   StatFileOpen();   // [v2.3] open the per-backtest stats file
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| OnDeinit                                                          |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   DeleteOrLines();
   StatSummary();               // [v2.2] print ORB statistics summary to Journal
   StatFileWriteSummaryAndClose(); // [v2.3] save full stats document to disk
}

//+------------------------------------------------------------------+
//| OnTick — Main orchestration                                       |
//+------------------------------------------------------------------+
void OnTick()
{
   // 1. Session day management
   ResetIfNewDay();
   CheckDailyLossBlock();

   // 2. Hard close: force close all positions at hard close time
   //    (only if enabled — otherwise positions run overnight to SL/TP)
   if(InpUseHardClose && PastHardClose() && CountOurPositions() > 0)
   {
      HardCloseAll();
      return;
   }

   // 3. Manage open trades (trailing stop)
   ManageTrailingStop();

   // 4. Compute OR range after the window ends
   if(OrWindowComplete())
      ComputeOpeningRange();

   // 5. Draw visual lines (only when something changed; never during optimization)
   if(InpShowObjects && g_rangeComputed && !(bool)MQLInfoInteger(MQL_OPTIMIZATION))
      DrawOrLines();

   // 6. Breakout detection on new closed bar
   if(!g_blockedLoss && g_rangeComputed && !PastTradeCutoff())
   {
      int dir = DetectBreakout();
      if(dir != 0)
      {
         // [v2.4] adaptive filters - both optional, off by default
         if(InpUseMaxRangeFilter && g_rangeFilterBlocked)
            LogD(StringFormat("Breakout dir=%d blocked by range filter", dir));
         else if(InpUseMinPenetrationFilter && g_lastPenetrationPts < InpMinPenetrationPts)
            LogD(StringFormat("Breakout dir=%d blocked: penetration=%.0fpts < min=%dpts",
                 dir, g_lastPenetrationPts, InpMinPenetrationPts));
         else if(!OpenTrade(dir))
            LogD(StringFormat("Breakout dir=%d but trade not opened", dir));
      }
   }
}

//+------------------------------------------------------------------+
//| OnTester — Custom optimization criterion                          |
//+------------------------------------------------------------------+
double OnTester()
{
   // [FIX v2.1] Previous version returned 0.0 whenever gross loss was zero,
   // which scored PERFECT (no-loss) passes as the WORST possible fitness -
   // inverted selection pressure for the genetic optimizer. Now:
   //   - no trades            -> 0 (correctly worst)
   //   - trades, zero losses  -> high fitness scaled by trade count
   //   - normal               -> profit factor
   double trades      = TesterStatistics(STAT_TRADES);
   if(trades < 1) return 0.0;
   double totalProfit = TesterStatistics(STAT_GROSS_PROFIT);
   double totalLoss   = MathAbs(TesterStatistics(STAT_GROSS_LOSS));
   if(totalLoss <= 0.0)
      return (totalProfit > 0.0) ? 100.0 + trades : 0.0;   // flawless pass: reward, favor more trades
   return totalProfit / totalLoss;
}