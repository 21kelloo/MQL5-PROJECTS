//+------------------------------------------------------------------+
//| SessionUtils.mqh                                                 |
//| DST-aware broker-time session scheduling, generalized from the    |
//| IDENTICAL pattern already used by both source EAs                 |
//| (ORB_Scalper_v2.mq5's GetActiveSessionSchedule/IsUSDaylightSaving  |
//| Time and NAS100_VWAP_Pullback_EA.mq5's copy of the same code).    |
//| Ported AS-IS, including the documented broker-clock approximation |
//| (MQL5 has no timezone database; DST status is approximated by     |
//| comparing the broker server's own clock against the two fixed US  |
//| DST transition instants -- exact except for a few hours of        |
//| ambiguity on the transition day itself).                          |
//|                                                                    |
//| BROKER-TIME CALIBRATION NOTE (read before relying on this live):  |
//| The ORB trials (Trial39/16/6) were validated in Python against    |
//| REAL America/New_York wall-clock time (NYSE 09:30 cash-session     |
//| open). MQL5 cannot perform real timezone conversion -- it only     |
//| ever sees the connected broker's own server clock, whose UTC       |
//| offset varies by broker and is NOT derivable from source code.    |
//| The broker-time HH:MM constants baked into                        |
//| Strategies/ORB_TrialParams.mqh are a BEST-EFFORT derivation        |
//| (broker = ET + 8h), reused from an already-established calibration |
//| elsewhere in this project -- NOT independently verified against a  |
//| live feed. Compare this EA's on-chart "Server" time against a      |
//| known ET clock during a real session before trusting live/demo     |
//| results, and adjust ORB_TrialParams.mqh's session tables if your   |
//| broker's offset differs.                                           |
//+------------------------------------------------------------------+
#ifndef __PORTFOLIO_SESSIONUTILS_MQH__
#define __PORTFOLIO_SESSIONUTILS_MQH__

#include "Types.mqh"

int MinutesOfDay(const int hh, const int mm) { return hh * 60 + mm; }

int CurrentMinutesOfDay()
{
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   return dt.hour * 60 + dt.min;
}

datetime TodayDateOnly()
{
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   dt.hour = 0; dt.min = 0; dt.sec = 0;
   return StructToTime(dt);
}

// Day-of-year key from broker time -- used for once-per-day reset detection.
int DateKeyFromBroker(const datetime brokerTime)
{
   MqlDateTime dt;
   TimeToStruct(brokerTime, dt);
   return dt.year * 10000 + dt.mon * 100 + dt.day;
}

int NthSundayOfMonth(const int year, const int month, const int nth)
{
   datetime firstOfMonth = StringToTime(StringFormat("%04d.%02d.01 00:00", year, month));
   MqlDateTime dt;
   TimeToStruct(firstOfMonth, dt);
   int daysToFirstSunday = (7 - dt.day_of_week) % 7;   // day_of_week: 0=Sunday
   return 1 + daysToFirstSunday + (nth - 1) * 7;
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

string SeasonTag()
{
   return IsUSDaylightSavingTime(TimeCurrent()) ? "Summer(DST)" : "Winter(Std)";
}

// Selects the active (Summer/Winter) broker-time table for the CURRENT
// broker clock. Every strategy engine owns its own summer/winter table
// (sessions differ per strategy) but shares this selection logic.
SSessionTimes GetActiveSession(const SSessionTimes &summer, const SSessionTimes &winter)
{
   return IsUSDaylightSavingTime(TimeCurrent()) ? summer : winter;
}

datetime GetTodayTimeAt(const int minutesOfDay)
{
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   dt.hour = minutesOfDay / 60; dt.min = minutesOfDay % 60; dt.sec = 0;
   return StructToTime(dt);
}

#endif // __PORTFOLIO_SESSIONUTILS_MQH__
