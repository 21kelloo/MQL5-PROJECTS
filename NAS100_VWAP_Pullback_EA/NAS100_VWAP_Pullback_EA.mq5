//+------------------------------------------------------------------+
//|                                    NAS100_VWAP_Pullback_EA.mq5   |
//|                                                                  |
//| Strategy: VWAP-confirmed trend + first-pullback-candle entry,    |
//| split into two independent engines:                              |
//|   Engine 1 (M15 Trend Engine)  - context only, sets Bias          |
//|                                   (LONG/SHORT/NONE), never trades.|
//|   Engine 2 (M5 Execution Engine) - as soon as Bias is non-NONE,   |
//|                                   watches completed M5 candles    |
//|                                   for the first qualifying         |
//|                                   pullback and enters on the next  |
//|                                   M5 open.                         |
//| Designed for NAS100 CFD. Operates entirely on Broker Server Time |
//| (no timezone conversion). Attach to an M5 chart for correct        |
//| visualization; VWAP itself is always M15-based, referenced live    |
//| by the M5 engine (no separate M5 VWAP is ever calculated).         |
//|                                                                  |
//| Session times can auto-switch between a Summer (NY DST) and       |
//| Winter (NY Standard Time) broker-clock schedule - see the         |
//| "DST-AWARE SESSION SCHEDULE" section for the exact assumption.    |
//|                                                                  |
//| KEY ASSUMPTIONS (see chat spec for full reasoning):               |
//|  - "Index point" = 1.0 raw price unit (NOT SYMBOL_POINT). The     |
//|    desired distance is rounded to the nearest valid tick size.    |
//|  - 1-hour trend reference never reads into the prior trading day; |
//|    confluence requires 5 same-day completed M15 bars, so it       |
//|    naturally becomes evaluable ~15 min after InpNoTradeBefore.    |
//|  - Daily Trade/Loss limits are COUNTS, matching the chart labels. |
//|  - On restart mid-session, VWAP rebuilds from session start, but  |
//|    the pullback state machine always begins at NEUTRAL (no        |
//|    history replay) to avoid firing trades off ambiguous state.    |
//|  - "Retraces toward the M15 VWAP" (M5 pullback qualifier) means:  |
//|    the pullback candle is the correct color AND its close has not |
//|    crossed the live M15 VWAP - i.e. a genuine retracement toward  |
//|    VWAP that still respects the prevailing bias structure, not a  |
//|    breakout through it.                                           |
//+------------------------------------------------------------------+
#property copyright "Quant Dev"
#property version   "1.00"
#property description "NAS100 CFD - VWAP confirmed trend + first pullback candle EA"

#include <Trade\Trade.mqh>

//====================================================================
// INPUTS
//====================================================================
input string   Sep_Session            = "===== Session Times (Broker Server Time, HH:MM) =====";
input string   InpMarketOpenTime      = "16:30";  // Market Open (VWAP session start)
input string   InpNoTradeBeforeTime   = "17:30";  // No trading before this time
input string   InpLastEntryTime       = "22:30";  // No new entries after this time
input string   InpForceCloseTime      = "22:55";  // Force close all EA positions

input string   Sep_DST                = "===== Automatic DST Session Switching =====";
input bool     InpUseAutoDST          = true;     // true = auto-select Summer/Winter below; false = use manual times above
input string   InpSummerMarketOpen    = "16:30";  // Summer (NY DST): Market Open
input string   InpSummerNoTradeBefore = "17:30";  // Summer (NY DST): No entries before
input string   InpSummerLastEntry     = "22:30";  // Summer (NY DST): Last entry
input string   InpSummerForceClose    = "22:55";  // Summer (NY DST): Force close
input string   InpWinterMarketOpen    = "15:30";  // Winter (NY Standard): Market Open
input string   InpWinterNoTradeBefore = "16:30";  // Winter (NY Standard): No entries before
input string   InpWinterLastEntry     = "21:30";  // Winter (NY Standard): Last entry
input string   InpWinterForceClose    = "21:55";  // Winter (NY Standard): Force close

input string   Sep_Trend              = "===== Trend & Pullback Logic =====";
input double   InpTrendThresholdPct   = 0.10;     // Minimum |% change| over 1 hour (4 M15 bars)

enum ENUM_LOT_MODE
  {
   LOT_FIXED_LOTS,      // Fixed lot size
   LOT_FIXED_DOLLARS,   // Fixed dollar risk per trade
   LOT_PERCENT_EQUITY   // Percent of equity risk per trade
  };

input string   Sep_Size               = "===== Position Sizing =====";
input ENUM_LOT_MODE InpLotMode        = LOT_FIXED_LOTS;
input double   InpFixedLots           = 0.10;     // Used when InpLotMode = LOT_FIXED_LOTS
input double   InpFixedDollarRisk     = 100.0;    // Used when InpLotMode = LOT_FIXED_DOLLARS
input double   InpRiskPercent         = 1.0;      // Used when InpLotMode = LOT_PERCENT_EQUITY

input string   Sep_SLTP               = "===== Stop Loss / Take Profit (Index Points) =====";
input int      InpStopLossPoints      = 80;       // Stop loss distance in index points
input int      InpLongTakeProfitPoints  = 40;      // Take profit distance for BUY trades (index points)
input int      InpShortTakeProfitPoints = 50;      // Take profit distance for SELL trades (index points)

input string   Sep_Limits             = "===== Daily Limits (counts, reset at Market Open) =====";
input int      InpMaxTradesPerDay     = 3;        // Max trades per day
input int      InpMaxLossesPerDay     = 2;        // Max losing trades per day

input string   Sep_VWAP               = "===== VWAP Display =====";
input bool     InpShowVWAP            = true;
input color    InpVWAPColor           = clrDodgerBlue;
input int      InpVWAPWidth           = 2;
input ENUM_LINE_STYLE InpVWAPStyle    = STYLE_SOLID;

input string   Sep_Exec               = "===== Trade Execution =====";
input int      InpSlippagePoints      = 50;       // Allowed deviation, broker points (not index points)
input ulong    InpMagicNumber         = 20260808;
input string   InpTradeComment        = "NAS100_VWAP_PB";

input string   Sep_Panel              = "===== On-Chart Panel =====";
input bool     InpShowPanel           = true;
input color    InpPanelTextColor      = clrWhite;
input color    InpPanelBgColor        = clrBlack;

//====================================================================
// GLOBALS
//====================================================================
#define EAPREFIX "NAS_EA_"

CTrade trade;

enum ENUM_TREND_DIR { TREND_NONE=0, TREND_LONG=1, TREND_SHORT=-1 };
enum ENUM_CYCLE_STATE { CYCLE_NEUTRAL, CYCLE_WAITING_PULLBACK, CYCLE_TRADE_TAKEN_WAIT_RESET };

datetime g_sessionDate      = 0;      // date-only key of the currently initialized session
datetime g_lastM15BarTime   = 0;      // Engine 1 (Trend, M15) new-bar detector
datetime g_lastM5BarTime    = 0;      // Engine 2 (Execution, M5) new-bar detector

ENUM_CYCLE_STATE g_state    = CYCLE_NEUTRAL;
ENUM_TREND_DIR   g_bias     = TREND_NONE;   // set only by Engine 1 (M15 Trend Engine)

int    g_dailyTradeCount    = 0;
int    g_dailyLossCount     = 0;

double g_vwapCurBar   = 0;   // VWAP as of most recently completed M15 bar
double g_vwapPrevBar  = 0;   // VWAP as of the bar before that
double g_sessionSumPV = 0;
double g_sessionSumV  = 0;
double g_lastPct      = 0;

datetime g_vwapTimes[];
double   g_vwapValues[];

int      g_arrowCounter = 0;
bool     g_drawingEnabled = true;

//====================================================================
// TIME HELPERS (Broker server time only - no timezone conversion)
//====================================================================
int TimeStringToMinutes(const string t)
  {
   string parts[];
   int n = StringSplit(t, ':', parts);
   int hh = (n>0) ? (int)StringToInteger(parts[0]) : 0;
   int mm = (n>1) ? (int)StringToInteger(parts[1]) : 0;
   return hh*60+mm;
  }

int CurrentMinutesOfDay()
  {
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   return dt.hour*60+dt.min;
  }

string MinutesToTimeString(const int minutes)
  {
   return StringFormat("%02d:%02d", minutes/60, minutes%60);
  }

//====================================================================
// DST-AWARE SESSION SCHEDULE
// New York observes US Daylight Saving Time (2nd Sunday of March,
// 02:00 -> 1st Sunday of November, 02:00 - fixed by US federal law
// since 2007). MQL5 has no timezone database and this EA deliberately
// never converts broker time to any other zone, so DST status is
// approximated by comparing the broker server's own date/time against
// those two US transition instants. This is exact for the season
// determination on every day of the year except the transition day
// itself, where a few hours of ambiguity around the 02:00 boundary is
// an inherent, unavoidable limitation of not having real timezone
// data - acceptable since it only ever decides which of the two
// (otherwise identical) session-time tables gets used.
//====================================================================
struct SessionSchedule
  {
   int marketOpenMin;
   int noTradeBeforeMin;
   int lastEntryMin;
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

   if(!InpUseAutoDST)
     {
      s.marketOpenMin    = TimeStringToMinutes(InpMarketOpenTime);
      s.noTradeBeforeMin = TimeStringToMinutes(InpNoTradeBeforeTime);
      s.lastEntryMin     = TimeStringToMinutes(InpLastEntryTime);
      s.forceCloseMin    = TimeStringToMinutes(InpForceCloseTime);
      return s;
     }

   if(IsUSDaylightSavingTime(TimeCurrent()))
     {
      s.marketOpenMin    = TimeStringToMinutes(InpSummerMarketOpen);
      s.noTradeBeforeMin = TimeStringToMinutes(InpSummerNoTradeBefore);
      s.lastEntryMin     = TimeStringToMinutes(InpSummerLastEntry);
      s.forceCloseMin    = TimeStringToMinutes(InpSummerForceClose);
     }
   else
     {
      s.marketOpenMin    = TimeStringToMinutes(InpWinterMarketOpen);
      s.noTradeBeforeMin = TimeStringToMinutes(InpWinterNoTradeBefore);
      s.lastEntryMin     = TimeStringToMinutes(InpWinterLastEntry);
      s.forceCloseMin    = TimeStringToMinutes(InpWinterForceClose);
     }
   return s;
  }

datetime TodayDateOnly()
  {
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   dt.hour=0; dt.min=0; dt.sec=0;
   return StructToTime(dt);
  }

datetime GetTodayMarketOpenDateTime()
  {
   SessionSchedule s = GetActiveSessionSchedule();
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   dt.hour = s.marketOpenMin/60; dt.min = s.marketOpenMin%60; dt.sec = 0;
   return StructToTime(dt);
  }

string SessionStatusText()
  {
   SessionSchedule s = GetActiveSessionSchedule();
   int nowMin = CurrentMinutesOfDay();

   if(nowMin < s.marketOpenMin)    return "PRE-MARKET (opens "+MinutesToTimeString(s.marketOpenMin)+")";
   if(nowMin < s.noTradeBeforeMin) return "MARKET OPEN - WARMING UP (trading from "+MinutesToTimeString(s.noTradeBeforeMin)+")";
   if(nowMin < s.lastEntryMin)     return "TRADING WINDOW OPEN";
   if(nowMin < s.forceCloseMin)    return "LAST ENTRY PASSED - MANAGE ONLY";
   return "FORCE CLOSE / SESSION DONE";
  }

//====================================================================
// INDEX POINT <-> PRICE CONVERSION
// 1 "index point" == 1.0 raw price unit (matches trader convention for
// index CFDs, e.g. 20000 -> 20040 for "40 points"). We never assume a
// fixed digit multiplier; the resulting distance is snapped to the
// broker's actual tick size so the order is always valid.
//====================================================================
double IndexPointsToPrice(const double indexPoints)
  {
   double tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tickSize <= 0) tickSize = _Point;
   double rawDistance = indexPoints * 1.0;
   double ticks = MathRound(rawDistance/tickSize);
   return ticks*tickSize;
  }

//====================================================================
// LOT SIZE CALCULATION
//====================================================================
double CalcLotSize(const double slIndexPoints)
  {
   double lots = InpFixedLots;

   if(InpLotMode != LOT_FIXED_LOTS)
     {
      double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
      double tickSize  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
      if(tickSize <= 0) tickSize = _Point;
      if(tickValue <= 0) tickValue = 1.0;

      double moneyPerIndexPointPerLot = (tickValue/tickSize) * 1.0;
      double riskMoney = (InpLotMode == LOT_FIXED_DOLLARS)
                          ? InpFixedDollarRisk
                          : AccountInfoDouble(ACCOUNT_EQUITY) * InpRiskPercent / 100.0;

      double denom = slIndexPoints * moneyPerIndexPointPerLot;
      lots = (denom > 0) ? riskMoney/denom : InpFixedLots;
     }

   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double minV = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxV = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   if(step <= 0) step = 0.01;

   lots = MathRound(lots/step)*step;
   lots = MathMax(minV, MathMin(maxV, lots));
   return lots;
  }

//====================================================================
// VWAP CALCULATION (M15 data, session-anchored at Market Open)
//====================================================================
void RecomputeVWAPSeries()
  {
   datetime sessionOpen = GetTodayMarketOpenDateTime();
   int total = Bars(_Symbol, PERIOD_M15);
   if(total < 2) return;

   int shiftsDesc[];
   ArrayResize(shiftsDesc, 0);
   for(int s=1; s<total; s++)
     {
      datetime t = iTime(_Symbol, PERIOD_M15, s);
      if(t < sessionOpen) break;
      int n = ArraySize(shiftsDesc);
      ArrayResize(shiftsDesc, n+1);
      shiftsDesc[n] = s;
     }

   int cnt = ArraySize(shiftsDesc);
   ArrayResize(g_vwapTimes, cnt);
   ArrayResize(g_vwapValues, cnt);

   double sumPV=0, sumV=0;
   for(int i=cnt-1; i>=0; i--)
     {
      int s = shiftsDesc[i];
      double tp  = (iHigh(_Symbol,PERIOD_M15,s)+iLow(_Symbol,PERIOD_M15,s)+iClose(_Symbol,PERIOD_M15,s))/3.0;
      double vol = (double)iVolume(_Symbol,PERIOD_M15,s);
      sumPV += tp*vol;
      sumV  += vol;
      int idx = cnt-1-i;
      g_vwapTimes[idx]  = iTime(_Symbol,PERIOD_M15,s);
      g_vwapValues[idx] = (sumV>0) ? sumPV/sumV : 0;
     }

   g_sessionSumPV = sumPV;
   g_sessionSumV  = sumV;
   g_vwapCurBar   = (cnt>0) ? g_vwapValues[cnt-1] : 0;
   g_vwapPrevBar  = (cnt>1) ? g_vwapValues[cnt-2] : g_vwapCurBar;
  }

double GetLiveVWAP()
  {
   double tp  = (iHigh(_Symbol,PERIOD_M15,0)+iLow(_Symbol,PERIOD_M15,0)+iClose(_Symbol,PERIOD_M15,0))/3.0;
   double vol = (double)iVolume(_Symbol,PERIOD_M15,0);
   double sPV = g_sessionSumPV + tp*vol;
   double sV  = g_sessionSumV  + vol;
   return (sV>0) ? sPV/sV : g_vwapCurBar;
  }

//====================================================================
// TREND CONFLUENCE
//====================================================================
double ComputePct()
  {
   double c1 = iClose(_Symbol, PERIOD_M15, 1);
   double r  = iClose(_Symbol, PERIOD_M15, 5);
   return (r!=0) ? (c1-r)/r*100.0 : 0.0;
  }

bool EvaluateConfluence(const ENUM_TREND_DIR dir)
  {
   // Never let the 1-hour reference reach into the prior trading day.
   datetime sessionOpen = GetTodayMarketOpenDateTime();
   if(iTime(_Symbol, PERIOD_M15, 5) < sessionOpen)
      return false;

   double close1 = iClose(_Symbol, PERIOD_M15, 1);
   double pct = ComputePct();
   bool priceAboveVWAP = close1 > g_vwapCurBar;
   bool priceBelowVWAP = close1 < g_vwapCurBar;
   bool vwapRising  = g_vwapCurBar > g_vwapPrevBar;
   bool vwapFalling = g_vwapCurBar < g_vwapPrevBar;

   if(dir==TREND_LONG)
      return priceAboveVWAP && vwapRising && (pct >= InpTrendThresholdPct);
   if(dir==TREND_SHORT)
      return priceBelowVWAP && vwapFalling && (pct <= -InpTrendThresholdPct);
   return false;
  }

//====================================================================
// ENGINE 1 - TREND ENGINE (M15) - context only, never trades.
// Runs once per completed M15 bar. Its only job is to (re)compute the
// M15 VWAP and derive the current Bias (LONG/SHORT/NONE). Pullback
// search and entries live entirely in Engine 2 (M5) below.
//====================================================================
void UpdateTrendEngine()
  {
   RecomputeVWAPSeries();
   g_lastPct = ComputePct();

   bool longOK  = EvaluateConfluence(TREND_LONG);
   bool shortOK = EvaluateConfluence(TREND_SHORT);

   ENUM_TREND_DIR newBias = TREND_NONE;
   if(longOK)       newBias = TREND_LONG;
   else if(shortOK) newBias = TREND_SHORT;

   // Cycle state is keyed off Bias changes only:
   //  - Bias drops to NONE  -> trend has reset, ready for a fresh cycle.
   //  - Bias newly confirms (from NONE) or flips direction -> new cycle,
   //    Engine 2 starts watching completed M5 candles from here on.
   //  - Bias unchanged (still LONG while already WAITING_PULLBACK or
   //    TRADE_TAKEN_WAIT_RESET) -> state is left untouched, so "only the
   //    first pullback triggers, then wait for reset" still holds.
   if(newBias != g_bias)
     {
      g_state = (newBias==TREND_NONE) ? CYCLE_NEUTRAL : CYCLE_WAITING_PULLBACK;
      g_bias  = newBias;
     }

   AppendVWAPSegment();
  }

//====================================================================
// ENGINE 2 - EXECUTION ENGINE (M5) - entries only, never touches Bias.
// Runs once per completed M5 bar, but only does anything while Engine 1
// has an active WAITING_PULLBACK cycle. This makes the EA responsive:
// it starts watching M5 candles the moment a bias is confirmed, without
// waiting for another M15 close.
//====================================================================
bool IsQualifyingM5Pullback(const ENUM_TREND_DIR bias)
  {
   double o1 = iOpen(_Symbol, PERIOD_M5, 1);
   double c1 = iClose(_Symbol, PERIOD_M5, 1);
   double vwapNow = GetLiveVWAP();   // live M15 VWAP - never a separate M5 VWAP

   if(bias==TREND_LONG)
      return (c1<o1) && (c1>vwapNow);   // red candle, retracing toward VWAP, not yet crossed it
   if(bias==TREND_SHORT)
      return (c1>o1) && (c1<vwapNow);   // green candle, retracing toward VWAP, not yet crossed it
   return false;
  }

void ProcessCompletedM5Bar()
  {
   if(g_state != CYCLE_WAITING_PULLBACK) return;
   if(!IsQualifyingM5Pullback(g_bias)) return;

   TryEnterTrade(g_bias);
   g_state = CYCLE_TRADE_TAKEN_WAIT_RESET;
  }

//====================================================================
// TRADE EXECUTION
//====================================================================
bool PositionExistsForEA()
  {
   for(int i=PositionsTotal()-1; i>=0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket==0) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      if((long)PositionGetInteger(POSITION_MAGIC)!=(long)InpMagicNumber) continue;
      return true;
     }
   return false;
  }

bool IsEntryAllowed(string &reason)
  {
   if(PositionExistsForEA())
     { reason="Position already open"; return false; }

   SessionSchedule s = GetActiveSessionSchedule();
   int nowMin = CurrentMinutesOfDay();
   if(nowMin < s.noTradeBeforeMin || nowMin >= s.lastEntryMin)
     { reason="Outside trading window"; return false; }

   if(g_dailyTradeCount >= InpMaxTradesPerDay)
     { reason="Max trades/day reached"; return false; }

   if(g_dailyLossCount >= InpMaxLossesPerDay)
     { reason="Max losses/day reached"; return false; }

   return true;
  }

void TryEnterTrade(const ENUM_TREND_DIR dir)
  {
   string reason="";
   if(!IsEntryAllowed(reason))
     {
      Print("Entry skipped: ", reason);
      return;
     }

   double slDist = IndexPointsToPrice(InpStopLossPoints);
   double lots   = CalcLotSize(InpStopLossPoints);

   trade.SetExpertMagicNumber(InpMagicNumber);
   trade.SetDeviationInPoints(InpSlippagePoints);

   bool ok=false;
   double entryPrice=0, slPrice=0, tpPrice=0;

   if(dir==TREND_LONG)
     {
      double tpDist = IndexPointsToPrice(InpLongTakeProfitPoints);
      entryPrice = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      slPrice = NormalizeDouble(entryPrice-slDist, _Digits);
      tpPrice = NormalizeDouble(entryPrice+tpDist, _Digits);
      ok = trade.Buy(lots, _Symbol, 0, slPrice, tpPrice, InpTradeComment);
     }
   else
     {
      double tpDist = IndexPointsToPrice(InpShortTakeProfitPoints);
      entryPrice = SymbolInfoDouble(_Symbol, SYMBOL_BID);
      slPrice = NormalizeDouble(entryPrice+slDist, _Digits);
      tpPrice = NormalizeDouble(entryPrice-tpDist, _Digits);
      ok = trade.Sell(lots, _Symbol, 0, slPrice, tpPrice, InpTradeComment);
     }

   if(ok)
     {
      g_dailyTradeCount++;
      DrawEntryArrow(dir, TimeCurrent(), entryPrice);
     }
   else
      Print("Entry failed: ", trade.ResultRetcodeDescription());
  }

void CloseAllEAPositions()
  {
   for(int i=PositionsTotal()-1; i>=0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket==0) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      if((long)PositionGetInteger(POSITION_MAGIC)!=(long)InpMagicNumber) continue;
      trade.PositionClose(ticket);
     }
  }

void CheckForceClose()
  {
   SessionSchedule s = GetActiveSessionSchedule();
   int nowMin = CurrentMinutesOfDay();
   if(nowMin >= s.forceCloseMin)
      CloseAllEAPositions();
  }

//====================================================================
// DAILY RESET
//====================================================================
void PerformDailyReset(const datetime todayDateOnly)
  {
   g_sessionDate = todayDateOnly;
   g_state = CYCLE_NEUTRAL;
   g_bias  = TREND_NONE;
   g_dailyTradeCount = 0;
   g_dailyLossCount  = 0;
   RecomputeVWAPSeries();
   if(g_drawingEnabled)
      ObjectsDeleteAll(0, EAPREFIX"VWAP_seg_");
  }

void CheckDailyReset()
  {
   SessionSchedule s = GetActiveSessionSchedule();
   datetime todayDateOnly = TodayDateOnly();
   int nowMin = CurrentMinutesOfDay();
   if(todayDateOnly != g_sessionDate && nowMin >= s.marketOpenMin)
      PerformDailyReset(todayDateOnly);
  }

//====================================================================
// DRAWING - VWAP LINE
//====================================================================
void AppendVWAPSegment()
  {
   if(!g_drawingEnabled || !InpShowVWAP) return;
   int cnt = ArraySize(g_vwapTimes);
   if(cnt < 2) return;

   string name = EAPREFIX"VWAP_seg_"+IntegerToString(cnt-2);
   if(ObjectFind(0, name) < 0)
     {
      ObjectCreate(0, name, OBJ_TREND, 0, g_vwapTimes[cnt-2], g_vwapValues[cnt-2], g_vwapTimes[cnt-1], g_vwapValues[cnt-1]);
      ObjectSetInteger(0, name, OBJPROP_COLOR, InpVWAPColor);
      ObjectSetInteger(0, name, OBJPROP_WIDTH, InpVWAPWidth);
      ObjectSetInteger(0, name, OBJPROP_STYLE, InpVWAPStyle);
      ObjectSetInteger(0, name, OBJPROP_RAY, false);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
     }
   ObjectDelete(0, EAPREFIX"VWAP_seg_live");
  }

void UpdateLiveVWAPLine()
  {
   if(!g_drawingEnabled || !InpShowVWAP) return;
   int cnt = ArraySize(g_vwapTimes);
   if(cnt == 0) return;

   double liveV = GetLiveVWAP();
   string name = EAPREFIX"VWAP_seg_live";
   if(ObjectFind(0, name) < 0)
     {
      ObjectCreate(0, name, OBJ_TREND, 0, g_vwapTimes[cnt-1], g_vwapValues[cnt-1], TimeCurrent(), liveV);
      ObjectSetInteger(0, name, OBJPROP_COLOR, InpVWAPColor);
      ObjectSetInteger(0, name, OBJPROP_WIDTH, InpVWAPWidth);
      ObjectSetInteger(0, name, OBJPROP_STYLE, InpVWAPStyle);
      ObjectSetInteger(0, name, OBJPROP_RAY, false);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
     }
   else
     {
      ObjectMove(0, name, 0, g_vwapTimes[cnt-1], g_vwapValues[cnt-1]);
      ObjectMove(0, name, 1, TimeCurrent(), liveV);
     }
  }

//====================================================================
// DRAWING - TRADE ARROWS / LABELS / SL-TP LINES
//====================================================================
void DrawEntryArrow(const ENUM_TREND_DIR dir, const datetime t, const double price)
  {
   if(!g_drawingEnabled) return;
   g_arrowCounter++;
   string name = EAPREFIX"Entry_"+IntegerToString(g_arrowCounter);
   ObjectCreate(0, name, (dir==TREND_LONG ? OBJ_ARROW_UP : OBJ_ARROW_DOWN), 0, t, price);
   ObjectSetInteger(0, name, OBJPROP_COLOR, (dir==TREND_LONG ? clrLime : clrRed));
   ObjectSetInteger(0, name, OBJPROP_WIDTH, 2);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);

   string lname = EAPREFIX"EntryLbl_"+IntegerToString(g_arrowCounter);
   ObjectCreate(0, lname, OBJ_TEXT, 0, t, price + (dir==TREND_LONG ? -1 : 1)*10*_Point*100);
   ObjectSetString(0, lname, OBJPROP_TEXT, (dir==TREND_LONG?"BUY ":"SELL ")+DoubleToString(price,_Digits));
   ObjectSetInteger(0, lname, OBJPROP_COLOR, (dir==TREND_LONG ? clrLime : clrRed));
   ObjectSetInteger(0, lname, OBJPROP_FONTSIZE, 8);
   ObjectSetInteger(0, lname, OBJPROP_SELECTABLE, false);
  }

void DrawExitLabel(const ulong dealTicket, const double profit, const ENUM_DEAL_REASON reason)
  {
   if(!g_drawingEnabled) return;
   datetime t = (datetime)HistoryDealGetInteger(dealTicket, DEAL_TIME);
   double price = HistoryDealGetDouble(dealTicket, DEAL_PRICE);

   string reasonTxt = "CLOSE";
   if(reason==DEAL_REASON_SL) reasonTxt="SL";
   else if(reason==DEAL_REASON_TP) reasonTxt="TP";
   else if(reason==DEAL_REASON_EXPERT) reasonTxt="FORCE CLOSE";

   string name = EAPREFIX"Exit_"+IntegerToString(dealTicket);
   ObjectCreate(0, name, (profit>=0 ? OBJ_ARROW_CHECK : OBJ_ARROW_STOP), 0, t, price);
   ObjectSetInteger(0, name, OBJPROP_COLOR, (profit>=0 ? clrLime : clrOrangeRed));
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);

   string lname = EAPREFIX"ExitLbl_"+IntegerToString(dealTicket);
   ObjectCreate(0, lname, OBJ_TEXT, 0, t, price);
   ObjectSetString(0, lname, OBJPROP_TEXT, reasonTxt+" "+DoubleToString(profit,2));
   ObjectSetInteger(0, lname, OBJPROP_COLOR, (profit>=0 ? clrLime : clrOrangeRed));
   ObjectSetInteger(0, lname, OBJPROP_FONTSIZE, 8);
   ObjectSetInteger(0, lname, OBJPROP_SELECTABLE, false);
  }

void UpdateSLTPLines()
  {
   if(!g_drawingEnabled) return;
   string slName=EAPREFIX"SL", tpName=EAPREFIX"TP";

   bool found=false;
   double slv=0, tpv=0;
   for(int i=PositionsTotal()-1; i>=0; i--)
     {
      ulong ticket=PositionGetTicket(i);
      if(ticket==0) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      if((long)PositionGetInteger(POSITION_MAGIC)!=(long)InpMagicNumber) continue;
      slv=PositionGetDouble(POSITION_SL);
      tpv=PositionGetDouble(POSITION_TP);
      found=true;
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
      else
         ObjectSetDouble(0,slName,OBJPROP_PRICE,slv);

      if(ObjectFind(0,tpName)<0)
        {
         ObjectCreate(0,tpName,OBJ_HLINE,0,0,tpv);
         ObjectSetInteger(0,tpName,OBJPROP_COLOR,clrLime);
         ObjectSetInteger(0,tpName,OBJPROP_STYLE,STYLE_DASH);
         ObjectSetInteger(0,tpName,OBJPROP_SELECTABLE,false);
        }
      else
         ObjectSetDouble(0,tpName,OBJPROP_PRICE,tpv);
     }
   else
     {
      ObjectDelete(0,slName);
      ObjectDelete(0,tpName);
     }
  }

//====================================================================
// ON-CHART PANEL
//====================================================================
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
   if(!g_drawingEnabled || !InpShowPanel) return;

   string bg = EAPREFIX"PanelBG";
   ObjectCreate(0, bg, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, bg, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, bg, OBJPROP_XDISTANCE, 4);
   ObjectSetInteger(0, bg, OBJPROP_YDISTANCE, 14);
   ObjectSetInteger(0, bg, OBJPROP_XSIZE, 300);
   ObjectSetInteger(0, bg, OBJPROP_YSIZE, 172);
   ObjectSetInteger(0, bg, OBJPROP_BGCOLOR, InpPanelBgColor);
   ObjectSetInteger(0, bg, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, bg, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, bg, OBJPROP_BACK, false);

   int y=18, dy=16;
   CreatePanelLabel(EAPREFIX"L_Title",  y); y+=dy;
   CreatePanelLabel(EAPREFIX"L_Time",   y); y+=dy;
   CreatePanelLabel(EAPREFIX"L_Sess",   y); y+=dy;
   CreatePanelLabel(EAPREFIX"L_Allow",  y); y+=dy;
   CreatePanelLabel(EAPREFIX"L_Trend",  y); y+=dy;
   CreatePanelLabel(EAPREFIX"L_Bias",   y); y+=dy;
   CreatePanelLabel(EAPREFIX"L_VWAP",   y); y+=dy;
   CreatePanelLabel(EAPREFIX"L_Trades", y); y+=dy;
   CreatePanelLabel(EAPREFIX"L_Losses", y); y+=dy;
   CreatePanelLabel(EAPREFIX"L_Pos",    y); y+=dy;
  }

string BiasText()
  {
   switch(g_state)
     {
      case CYCLE_NEUTRAL:                return "Neutral - scanning for trend";
      case CYCLE_WAITING_PULLBACK:       return (g_bias==TREND_LONG?"Long":"Short")+" bias confirmed - watching M5 for pullback";
      case CYCLE_TRADE_TAKEN_WAIT_RESET: return (g_bias==TREND_LONG?"Long":"Short")+" trade taken - waiting trend reset";
     }
   return "Unknown";
  }

string PositionText()
  {
   for(int i=PositionsTotal()-1; i>=0; i--)
     {
      ulong ticket=PositionGetTicket(i);
      if(ticket==0) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      if((long)PositionGetInteger(POSITION_MAGIC)!=(long)InpMagicNumber) continue;
      ENUM_POSITION_TYPE ptype=(ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      double vol=PositionGetDouble(POSITION_VOLUME);
      double op=PositionGetDouble(POSITION_PRICE_OPEN);
      double pl=PositionGetDouble(POSITION_PROFIT);
      return StringFormat("%s %.2f @ %s  P/L: %.2f",
                           (ptype==POSITION_TYPE_BUY?"BUY":"SELL"), vol,
                           DoubleToString(op,_Digits), pl);
     }
   return "NONE";
  }

void UpdatePanel()
  {
   if(!g_drawingEnabled || !InpShowPanel) return;

   string reason="";
   bool allowed = IsEntryAllowed(reason);

   ObjectSetString(0, EAPREFIX"L_Title",  OBJPROP_TEXT, "NAS100 VWAP Pullback EA");
   ObjectSetString(0, EAPREFIX"L_Time",   OBJPROP_TEXT, "Server Time: "+TimeToString(TimeCurrent(), TIME_DATE|TIME_SECONDS));
   ObjectSetString(0, EAPREFIX"L_Sess",   OBJPROP_TEXT, "Session: "+SessionStatusText());
   ObjectSetString(0, EAPREFIX"L_Allow",  OBJPROP_TEXT, "Trading Allowed: "+(allowed?"YES":"NO ("+reason+")"));
   ObjectSetString(0, EAPREFIX"L_Trend",  OBJPROP_TEXT, StringFormat("Current Trend: %s (1H %% : %.3f%%)",
                                             (g_bias==TREND_LONG?"LONG":(g_bias==TREND_SHORT?"SHORT":"NONE")), g_lastPct));
   ObjectSetString(0, EAPREFIX"L_Bias",   OBJPROP_TEXT, "Current Bias: "+BiasText());
   ObjectSetString(0, EAPREFIX"L_VWAP",   OBJPROP_TEXT, "VWAP: "+DoubleToString(GetLiveVWAP(),_Digits));
   ObjectSetString(0, EAPREFIX"L_Trades", OBJPROP_TEXT, StringFormat("Daily Trade Count: %d / %d", g_dailyTradeCount, InpMaxTradesPerDay));
   ObjectSetString(0, EAPREFIX"L_Losses", OBJPROP_TEXT, StringFormat("Daily Loss Count: %d / %d", g_dailyLossCount, InpMaxLossesPerDay));
   ObjectSetString(0, EAPREFIX"L_Pos",    OBJPROP_TEXT, "Position: "+PositionText());
  }

//====================================================================
// EVENT HANDLERS
//====================================================================
int OnInit()
  {
   trade.SetExpertMagicNumber(InpMagicNumber);
   trade.SetDeviationInPoints(InpSlippagePoints);
   trade.SetTypeFillingBySymbol(_Symbol);

   g_drawingEnabled = InpShowPanel || InpShowVWAP;
   if(MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE))
      g_drawingEnabled = false; // skip chart object overhead in fast (non-visual) backtests

   if((bool)MQLInfoInteger(MQL_VISUAL_MODE))
      ChartSetInteger(0, CHART_SHOW_GRID, false);

   if(Period()!=PERIOD_M5)
      Print("NAS100_VWAP_Pullback_EA: recommended chart period is M5 for correct VWAP visualization; Engine 1 (Trend, M15) and Engine 2 (Execution, M5) both fetch their own timeframe data explicitly regardless of the attached chart period.");

   if(g_drawingEnabled)
      CreatePanel();

   g_sessionDate = 0;
   CheckDailyReset();
   g_lastM15BarTime = iTime(_Symbol, PERIOD_M15, 0);
   g_lastM5BarTime  = iTime(_Symbol, PERIOD_M5, 0);
   UpdateTrendEngine();   // establish initial Bias immediately, without waiting for the next M15 close

   return(INIT_SUCCEEDED);
  }

void OnDeinit(const int reason)
  {
   ObjectsDeleteAll(0, EAPREFIX);
  }

void OnTick()
  {
   CheckDailyReset();

   // Engine 1 (Trend, M15) - context only, sets Bias
   datetime curM15BarTime = iTime(_Symbol, PERIOD_M15, 0);
   if(curM15BarTime != g_lastM15BarTime)
     {
      g_lastM15BarTime = curM15BarTime;
      UpdateTrendEngine();
     }

   // Engine 2 (Execution, M5) - watches for the pullback and enters.
   // Checked every tick so it reacts the moment Engine 1 sets a fresh
   // Bias, without waiting for the next M15 close.
   datetime curM5BarTime = iTime(_Symbol, PERIOD_M5, 0);
   if(curM5BarTime != g_lastM5BarTime)
     {
      g_lastM5BarTime = curM5BarTime;
      ProcessCompletedM5Bar();
     }

   CheckForceClose();

   if(g_drawingEnabled)
     {
      UpdateLiveVWAPLine();
      UpdateSLTPLines();
      UpdatePanel();
     }
  }

void OnTradeTransaction(const MqlTradeTransaction &trans,
                         const MqlTradeRequest &request,
                         const MqlTradeResult &result)
  {
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD) return;

   ulong dealTicket = trans.deal;
   if(!HistoryDealSelect(dealTicket)) return;
   if(HistoryDealGetString(dealTicket, DEAL_SYMBOL) != _Symbol) return;
   if((long)HistoryDealGetInteger(dealTicket, DEAL_MAGIC) != (long)InpMagicNumber) return;
   if((int)HistoryDealGetInteger(dealTicket, DEAL_ENTRY) != DEAL_ENTRY_OUT) return;

   double profit = HistoryDealGetDouble(dealTicket, DEAL_PROFIT)
                  + HistoryDealGetDouble(dealTicket, DEAL_SWAP)
                  + HistoryDealGetDouble(dealTicket, DEAL_COMMISSION);

   if(profit < 0)
      g_dailyLossCount++;

   ENUM_DEAL_REASON reason = (ENUM_DEAL_REASON)HistoryDealGetInteger(dealTicket, DEAL_REASON);
   DrawExitLabel(dealTicket, profit, reason);
  }
//+------------------------------------------------------------------+
