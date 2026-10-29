//+------------------------------------------------------------------+
//|                         SixAM_Pending_Breakout_MultiRange.mq5    |
//|   MQL5 conversion of the TradingView strategy                    |
//|   "6AM+ Pending Breakout - Multi-Range (up to 3 sessions)"       |
//|                                                                  |
//|   - Up to 3 range candles per day, each arming a buy stop at the |
//|     candle high and a sell stop at the candle low.               |
//|   - SL at opposite side or midpoint, TP = risk x RR.             |
//|   - Shared daily trade cap across all ranges.                    |
//|   - Pending orders cancelled at the start of each new day and    |
//|     (optionally) at a custom expiry time.                        |
//|   - Full DST handling: range/expiry times are defined in a real  |
//|     timezone (New York by default) and converted to broker       |
//|     server time per day, in live trading AND in the tester.      |
//+------------------------------------------------------------------+
#property copyright "Elyse"
#property version   "1.00"
#property description "Range-candle pending breakout, up to 3 ranges per day."
#property description "DST-aware: New York / London / Frankfurt / UTC / server / fixed offset."

#include <Trade\Trade.mqh>

//+------------------------------------------------------------------+
//| Enums                                                            |
//+------------------------------------------------------------------+
enum ENUM_SL_MODE
  {
   SL_OPPOSITE = 0,  // Opposite Side
   SL_MIDPOINT = 1   // Midpoint
  };

enum ENUM_SIZING_MODE
  {
   SIZING_FIXED_LOTS = 0,  // Fixed Lots
   SIZING_FIXED_CASH = 1,  // Fixed Cash Risk (account currency)
   SIZING_PERCENT    = 2   // Risk % of Balance
  };

enum ENUM_REF_TZ
  {
   REF_NEW_YORK  = 0,  // America/New_York (DST-aware)
   REF_LONDON    = 1,  // Europe/London (DST-aware)
   REF_FRANKFURT = 2,  // Europe/Frankfurt (DST-aware)
   REF_UTC       = 3,  // UTC
   REF_BROKER    = 4,  // Broker server time
   REF_FIXED     = 5   // Fixed UTC offset (no DST)
  };

enum ENUM_SERVER_TZ
  {
   SERVER_US_DST = 0,  // Shifts with US DST (typical GMT+2/+3 broker)
   SERVER_EU_DST = 1,  // Shifts with EU DST
   SERVER_FIXED  = 2   // Fixed offset (no DST)
  };

enum ENUM_BEYOND_MODE
  {
   BEYOND_MARKET = 0,  // Enter at market (like a gapped stop order)
   BEYOND_SKIP   = 1   // Skip that side
  };

enum ENUM_PLACE_RESULT
  {
   PR_PENDING = 0,
   PR_MARKET  = 1,
   PR_WAIT    = 2,
   PR_FAILED  = 3
  };

//+------------------------------------------------------------------+
//| Inputs                                                           |
//+------------------------------------------------------------------+
input group "1. Strategy"
input double           InpRR                = 1.0;            // Risk / Reward
input ENUM_SL_MODE     InpSLMode            = SL_OPPOSITE;    // Stop Loss
input int              InpMaxTradesPerDay   = 1;              // Max trades per day (all ranges combined, 1-10)

input group "2. Position Sizing"
input ENUM_SIZING_MODE InpSizingMode        = SIZING_FIXED_LOTS; // Sizing mode
input double           InpFixedLots         = 1.0;            // Lots per trade (Fixed Lots)
input double           InpFixedCashRisk     = 1000.0;         // Cash risk per trade (Fixed Cash Risk)
input double           InpRiskPercent       = 1.0;            // Risk % of balance (Risk %)
input double           InpMinLots           = 0.0;            // Min lots in risk modes (0 = symbol min; below -> skip)
input double           InpMaxLots           = 50.0;           // Max lots in risk modes (safety cap)

input group "3. Time Detection / DST"
input ENUM_REF_TZ      InpRefTZ             = REF_NEW_YORK;   // Clock used for range & expiry times
input double           InpRefFixedOffset    = 0.0;            // Fixed UTC offset, hours (only for 'Fixed UTC offset')
input ENUM_SERVER_TZ   InpServerTZ          = SERVER_US_DST;  // Broker server DST rule
input double           InpServerWinterGMT   = 2.0;            // Broker server GMT offset in winter (or fixed)

input group "4. Range 1"
input bool             InpEnableR1          = true;           // Enable Range 1
input int              InpR1Hour            = 6;              // Range 1 hour
input int              InpR1Minute          = 0;              // Range 1 minute
input color            InpR1Color           = clrYellow;      // Range 1 colour

input group "5. Range 2 (Optional)"
input bool             InpEnableR2          = false;          // Enable Range 2
input int              InpR2Hour            = 9;              // Range 2 hour
input int              InpR2Minute          = 0;              // Range 2 minute
input color            InpR2Color           = clrOrange;      // Range 2 colour

input group "6. Range 3 (Optional)"
input bool             InpEnableR3          = false;          // Enable Range 3
input int              InpR3Hour            = 14;             // Range 3 hour
input int              InpR3Minute          = 0;              // Range 3 minute
input color            InpR3Color           = clrMagenta;     // Range 3 colour

input group "7. Order Lifetime"
input bool             InpUseCustomExpiry   = false;          // Use custom expiry time (else end of day only)
input int              InpExpiryHour        = 23;             // Expiry hour
input int              InpExpiryMinute      = 55;             // Expiry minute

input group "8. Execution"
input ENUM_TIMEFRAMES  InpRangeTF           = PERIOD_CURRENT; // Range candle timeframe
input int              InpEntryBufferPts    = 0;              // Entry buffer beyond high/low (points)
input ENUM_BEYOND_MODE InpBeyondMode        = BEYOND_MARKET;  // If price is already through a level when arming
input bool             InpReverseOnOpposite = true;           // Opposite fill closes open position (TradingView behaviour)
input bool             InpCloseExcessFills  = true;           // Close fills beyond the daily cap (simultaneous triggers)
input ulong            InpMagic             = 606001;         // Magic number
input string           InpCommentPrefix     = "6AMBO";        // Order comment prefix (max 16 chars)
input int              InpSlippagePts       = 50;             // Max slippage for market orders (points)

input group "9. Visuals / Debug"
input bool             InpShowRangeCandles  = true;           // Highlight range candles
input bool             InpShowLevels        = true;           // Draw high / low / mid levels
input bool             InpShowPanel         = true;           // Show info panel (times, DST offsets, state)
input bool             InpVerboseLog        = true;           // Verbose journal logging

//+------------------------------------------------------------------+
//| Globals                                                          |
//+------------------------------------------------------------------+
#define OBJ_PREFIX "6AMBO_"
#define NUM_RANGES 3

struct VOrder
  {
   int               idx;
   bool              isBuy;
   double            entry;
   double            sl;
   double            tp;
   double            lots;
   datetime          setup;
   bool              active;
  };

CTrade          g_trade;
ENUM_TIMEFRAMES g_tf = PERIOD_CURRENT;

bool     g_enable[NUM_RANGES];
int      g_hour[NUM_RANGES];
int      g_minute[NUM_RANGES];
color    g_color[NUM_RANGES];

int      g_dayKey         = 0;    // reference-clock date as YYYYMMDD
datetime g_dayStartRef    = 0;    // reference-clock midnight (naive local time)
datetime g_dayStartServer = 0;    // that midnight expressed in server time
datetime g_dayEndServer   = 0;    // next reference midnight in server time
datetime g_rangeServer[NUM_RANGES];
datetime g_expiryServer   = 0;
bool     g_rangeDone[NUM_RANGES];
bool     g_rangeArmed[NUM_RANGES];
bool     g_expiryDone     = false;
int      g_tradesToday    = 0;
ulong    g_counted[];             // position identifiers counted today
datetime g_cancelCutoff   = 0;    // pending cancel request: delete orders set up before this time
VOrder   g_vo[];                  // "virtual" stop orders (level too close to price to place yet)

//+------------------------------------------------------------------+
//| Small helpers                                                    |
//+------------------------------------------------------------------+
void Log(const string s)
  {
   if(InpVerboseLog)
      Print(s);
  }

double TickSize()
  {
   double ts = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   return (ts > 0.0) ? ts : _Point;
  }

double NormPrice(const double p)
  {
   double ts = TickSize();
   return NormalizeDouble(MathRound(p / ts) * ts, _Digits);
  }

string GmtStr(const int offsetSec)
  {
   int a = (offsetSec < 0) ? -offsetSec : offsetSec;
   int h = a / 3600;
   int m = (a % 3600) / 60;
   string s = (offsetSec < 0) ? "GMT-" : "GMT+";
   s += IntegerToString(h);
   if(m != 0)
      s += StringFormat(":%02d", m);
   return s;
  }

string RefName()
  {
   switch(InpRefTZ)
     {
      case REF_NEW_YORK:  return "New York";
      case REF_LONDON:    return "London";
      case REF_FRANKFURT: return "Frankfurt";
      case REF_UTC:       return "UTC";
      case REF_BROKER:    return "Server";
      case REF_FIXED:     return "Fixed offset";
     }
   return "?";
  }

bool CanDraw()
  {
   return !(MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE));
  }

//+------------------------------------------------------------------+
//| Calendar / DST                                                   |
//+------------------------------------------------------------------+
int DaysInMonth(const int y, const int mon)
  {
   if(mon == 2)
      return ((y % 4 == 0 && y % 100 != 0) || y % 400 == 0) ? 29 : 28;
   if(mon == 4 || mon == 6 || mon == 9 || mon == 11)
      return 30;
   return 31;
  }

datetime MakeTime(const int y, const int mon, const int d, const int h = 0, const int mi = 0)
  {
   MqlDateTime t;
   ZeroMemory(t);
   t.year = y;
   t.mon  = mon;
   t.day  = d;
   t.hour = h;
   t.min  = mi;
   t.sec  = 0;
   return StructToTime(t);
  }

// 0 = Sunday ... 6 = Saturday (1970-01-01 was a Thursday)
int DayOfWeekOf(const datetime t)
  {
   return (int)((((long)t) / 86400 + 4) % 7);
  }

int NthSunday(const int y, const int mon, const int n)
  {
   int dow   = DayOfWeekOf(MakeTime(y, mon, 1));
   int first = 1 + ((7 - dow) % 7);
   return first + 7 * (n - 1);
  }

int LastSunday(const int y, const int mon)
  {
   int last = DaysInMonth(y, mon);
   int dow  = DayOfWeekOf(MakeTime(y, mon, last));
   return last - dow;
  }

// US DST, evaluated on a UTC timestamp.
// 2007+: 2nd Sunday March 02:00 EST (07:00 UTC) -> 1st Sunday November 02:00 EDT (06:00 UTC)
// pre-2007: 1st Sunday April -> last Sunday October
bool IsUsDst(const datetime utc)
  {
   MqlDateTime t;
   TimeToStruct(utc, t);
   int y = t.year;
   datetime s, e;
   if(y >= 2007)
     {
      s = MakeTime(y, 3, NthSunday(y, 3, 2), 7, 0);
      e = MakeTime(y, 11, NthSunday(y, 11, 1), 6, 0);
     }
   else
     {
      s = MakeTime(y, 4, NthSunday(y, 4, 1), 7, 0);
      e = MakeTime(y, 10, LastSunday(y, 10), 6, 0);
     }
   return (utc >= s && utc < e);
  }

// EU DST: last Sunday March 01:00 UTC -> last Sunday October 01:00 UTC
bool IsEuDst(const datetime utc)
  {
   MqlDateTime t;
   TimeToStruct(utc, t);
   int y = t.year;
   datetime s = MakeTime(y, 3, LastSunday(y, 3), 1, 0);
   datetime e = MakeTime(y, 10, LastSunday(y, 10), 1, 0);
   return (utc >= s && utc < e);
  }

int ServerStdOffsetSec()
  {
   return (int)MathRound(InpServerWinterGMT * 60.0) * 60;
  }

// Broker server GMT offset, given a server timestamp
int ServerOffsetSec(const datetime serverTime)
  {
   int std = ServerStdOffsetSec();
   if(InpServerTZ == SERVER_FIXED)
      return std;
   datetime utcIfSummer = (datetime)((long)serverTime - (long)(std + 3600));
   bool dst = (InpServerTZ == SERVER_US_DST) ? IsUsDst(utcIfSummer) : IsEuDst(utcIfSummer);
   return dst ? std + 3600 : std;
  }

datetime ServerToUtc(const datetime serverTime)
  {
   return (datetime)((long)serverTime - (long)ServerOffsetSec(serverTime));
  }

datetime UtcToServer(const datetime utc)
  {
   int std = ServerStdOffsetSec();
   if(InpServerTZ == SERVER_FIXED)
      return (datetime)((long)utc + std);
   bool dst = (InpServerTZ == SERVER_US_DST) ? IsUsDst(utc) : IsEuDst(utc);
   return (datetime)((long)utc + std + (dst ? 3600 : 0));
  }

// Reference-clock GMT offset, given a UTC timestamp
int RefOffsetSec(const datetime utc)
  {
   switch(InpRefTZ)
     {
      case REF_NEW_YORK:  return IsUsDst(utc) ? -4 * 3600 : -5 * 3600;
      case REF_LONDON:    return IsEuDst(utc) ? 3600 : 0;
      case REF_FRANKFURT: return IsEuDst(utc) ? 7200 : 3600;
      case REF_UTC:       return 0;
      case REF_BROKER:    return (int)((long)UtcToServer(utc) - (long)utc);
      case REF_FIXED:     return (int)MathRound(InpRefFixedOffset * 60.0) * 60;
     }
   return 0;
  }

datetime UtcToRef(const datetime utc)
  {
   return (datetime)((long)utc + RefOffsetSec(utc));
  }

// Wall-clock time in the reference zone -> UTC (two-pass to resolve DST correctly)
datetime RefToUtc(const datetime local)
  {
   datetime guess = (datetime)((long)local - RefOffsetSec(local));
   return (datetime)((long)local - RefOffsetSec(guess));
  }

datetime ServerToRef(const datetime serverTime) { return UtcToRef(ServerToUtc(serverTime)); }
datetime RefToServer(const datetime local)      { return UtcToServer(RefToUtc(local)); }

int DayKey(const datetime refLocal)
  {
   MqlDateTime t;
   TimeToStruct(refLocal, t);
   return t.year * 10000 + t.mon * 100 + t.day;
  }

//+------------------------------------------------------------------+
//| Order / position helpers                                         |
//+------------------------------------------------------------------+
string MakeComment(const int idx, const bool isBuy)
  {
   return StringFormat("%s R%d %s", InpCommentPrefix, idx + 1, isBuy ? "LONG" : "SHORT");
  }

int RangeIndexFromComment(const string c)
  {
   for(int k = 1; k <= NUM_RANGES; k++)
      if(StringFind(c, StringFormat(" R%d ", k)) >= 0)
         return k - 1;
   return -1;
  }

bool IsOurOrderSelected()
  {
   return (OrderGetString(ORDER_SYMBOL) == _Symbol && (ulong)OrderGetInteger(ORDER_MAGIC) == InpMagic);
  }

bool IsOurPositionSelected()
  {
   return (PositionGetString(POSITION_SYMBOL) == _Symbol && (ulong)PositionGetInteger(POSITION_MAGIC) == InpMagic);
  }

bool IsCounted(const ulong id)
  {
   int n = ArraySize(g_counted);
   for(int i = 0; i < n; i++)
      if(g_counted[i] == id)
         return true;
   return false;
  }

void AddCounted(const ulong id)
  {
   int n = ArraySize(g_counted);
   ArrayResize(g_counted, n + 1);
   g_counted[n] = id;
  }

bool IsRetryable(const uint rc)
  {
   return (rc == TRADE_RETCODE_REQUOTE       || rc == TRADE_RETCODE_PRICE_CHANGED ||
           rc == TRADE_RETCODE_PRICE_OFF     || rc == TRADE_RETCODE_INVALID_PRICE ||
           rc == TRADE_RETCODE_MARKET_CLOSED || rc == TRADE_RETCODE_TIMEOUT       ||
           rc == TRADE_RETCODE_CONNECTION    || rc == TRADE_RETCODE_TOO_MANY_REQUESTS ||
           rc == TRADE_RETCODE_LOCKED);
  }

void PendingTime(ENUM_ORDER_TYPE_TIME &tt, datetime &ex)
  {
   int mode = (int)SymbolInfoInteger(_Symbol, SYMBOL_EXPIRATION_MODE);
   if((mode & SYMBOL_EXPIRATION_GTC) != 0)
     {
      tt = ORDER_TIME_GTC;
      ex = 0;
      return;
     }
   if((mode & SYMBOL_EXPIRATION_SPECIFIED) != 0)
     {
      tt = ORDER_TIME_SPECIFIED;
      ex = g_dayEndServer;
      if(ex <= TimeCurrent() + 120)
         ex = TimeCurrent() + 3600;
      return;
     }
   tt = ORDER_TIME_DAY;
   ex = 0;
  }

// kind: 0 = buy stop, 1 = sell stop, 2 = market buy, 3 = market sell
bool SendOnce(const int kind, const double lots, const double price,
              const double sl, const double tp, const string cmt)
  {
   ENUM_ORDER_TYPE_TIME tt = ORDER_TIME_GTC;
   datetime ex = 0;
   if(kind <= 1)
      PendingTime(tt, ex);

   bool sent = false;
   switch(kind)
     {
      case 0: sent = g_trade.BuyStop(lots, price, _Symbol, sl, tp, tt, ex, cmt);  break;
      case 1: sent = g_trade.SellStop(lots, price, _Symbol, sl, tp, tt, ex, cmt); break;
      case 2: sent = g_trade.Buy(lots, _Symbol, 0.0, sl, tp, cmt);                break;
      case 3: sent = g_trade.Sell(lots, _Symbol, 0.0, sl, tp, cmt);               break;
     }
   uint rc = g_trade.ResultRetcode();
   return (sent && (rc == TRADE_RETCODE_DONE || rc == TRADE_RETCODE_PLACED || rc == TRADE_RETCODE_DONE_PARTIAL));
  }

// Sends with automatic filling-mode fallback if the broker rejects the filling type
bool SendOrder(const int kind, const double lots, const double price,
               const double sl, const double tp, const string cmt)
  {
   if(SendOnce(kind, lots, price, sl, tp, cmt))
      return true;

   if(g_trade.ResultRetcode() == TRADE_RETCODE_INVALID_FILL)
     {
      ENUM_ORDER_TYPE_FILLING modes[3] = {ORDER_FILLING_FOK, ORDER_FILLING_IOC, ORDER_FILLING_RETURN};
      for(int i = 0; i < 3; i++)
        {
         g_trade.SetTypeFilling(modes[i]);
         if(SendOnce(kind, lots, price, sl, tp, cmt))
            return true;
         if(g_trade.ResultRetcode() != TRADE_RETCODE_INVALID_FILL)
            break;
        }
     }
   PrintFormat("%s: order failed (kind %d, lots %.2f, price %s, sl %s, tp %s): %u %s",
               cmt, kind, lots, DoubleToString(price, _Digits), DoubleToString(sl, _Digits),
               DoubleToString(tp, _Digits), g_trade.ResultRetcode(), g_trade.ResultRetcodeDescription());
   return false;
  }

ulong ResultPositionId()
  {
   ulong deal = g_trade.ResultDeal();
   if(deal > 0 && HistoryDealSelect(deal))
     {
      long id = HistoryDealGetInteger(deal, DEAL_POSITION_ID);
      if(id > 0)
         return (ulong)id;
     }
   return g_trade.ResultOrder();
  }

// Deletes this EA's pending stop orders set up BEFORE 'cutoff'; also deactivates virtual orders.
// Returns true when nothing matching is left.
bool DeletePendingsBefore(const datetime cutoff)
  {
   bool allOk = true;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong tk = OrderGetTicket(i);
      if(tk == 0)
         continue;
      if(!IsOurOrderSelected())
         continue;
      ENUM_ORDER_TYPE ot = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
      if(ot != ORDER_TYPE_BUY_STOP && ot != ORDER_TYPE_SELL_STOP)
         continue;
      datetime setup = (datetime)OrderGetInteger(ORDER_TIME_SETUP);
      if(setup >= cutoff)
         continue;
      string cmt = OrderGetString(ORDER_COMMENT);
      if(g_trade.OrderDelete(tk) && g_trade.ResultRetcode() == TRADE_RETCODE_DONE)
         Log(StringFormat("Cancelled pending %s (#%I64u)", cmt, tk));
      else
        {
         allOk = false;
         PrintFormat("Could not cancel pending #%I64u yet: %u %s (will retry)",
                     tk, g_trade.ResultRetcode(), g_trade.ResultRetcodeDescription());
        }
     }
   int n = ArraySize(g_vo);
   for(int j = 0; j < n; j++)
      if(g_vo[j].active && g_vo[j].setup < cutoff)
         g_vo[j].active = false;
   return allOk;
  }

void ProcessCancel()
  {
   if(g_cancelCutoff == 0)
      return;
   if(DeletePendingsBefore(g_cancelCutoff))
      g_cancelCutoff = 0;
  }

void RequestCancel(const datetime cutoff)
  {
   if(cutoff > g_cancelCutoff)
      g_cancelCutoff = cutoff;
   ProcessCancel();
  }

void ClosePositionById(const ulong pid)
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0)
         continue;
      if(!IsOurPositionSelected())
         continue;
      if((ulong)PositionGetInteger(POSITION_IDENTIFIER) != pid)
         continue;
      if(!g_trade.PositionClose(tk))
         PrintFormat("Failed to close position #%I64u: %u %s", tk, g_trade.ResultRetcode(), g_trade.ResultRetcodeDescription());
     }
  }

// TradingView strategy.entry with pyramiding=0 reverses: an opposite fill closes the open position
void CloseOppositePositions(const ulong keepId, const bool newIsBuy)
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0)
         continue;
      if(!IsOurPositionSelected())
         continue;
      if((ulong)PositionGetInteger(POSITION_IDENTIFIER) == keepId)
         continue;
      bool isBuy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      if(isBuy == newIsBuy)
         continue;
      Log(StringFormat("Reversal: closing opposite position #%I64u", tk));
      if(!g_trade.PositionClose(tk))
         PrintFormat("Failed to close opposite position #%I64u: %u %s", tk, g_trade.ResultRetcode(), g_trade.ResultRetcodeDescription());
     }
  }

//+------------------------------------------------------------------+
//| Fill handling (daily cap, reversal, excess fills)                |
//+------------------------------------------------------------------+
void OnEntryFilled(const ulong pid, const bool isBuy, const datetime fillTime)
  {
   CheckNewDay(TimeCurrent());
   if(pid == 0 || fillTime < g_dayStartServer)
      return;
   if(IsCounted(pid))
      return;
   AddCounted(pid);
   g_tradesToday++;
   Log(StringFormat("Entry filled: %s position #%I64u. Trades today %d / %d",
                    isBuy ? "LONG" : "SHORT", pid, g_tradesToday, InpMaxTradesPerDay));

   if(g_tradesToday > InpMaxTradesPerDay && InpCloseExcessFills)
     {
      Log(StringFormat("Daily cap exceeded by simultaneous trigger: closing position #%I64u", pid));
      ClosePositionById(pid);
      RequestCancel(TimeCurrent() + 1);
      for(int i = 0; i < NUM_RANGES; i++)
         g_rangeArmed[i] = false;
      return;
     }

   if(InpReverseOnOpposite)
      CloseOppositePositions(pid, isBuy);

   if(g_tradesToday >= InpMaxTradesPerDay)
     {
      Log("Daily trade cap reached: cancelling all remaining pending orders");
      RequestCancel(TimeCurrent() + 1);
      for(int i = 0; i < NUM_RANGES; i++)
         g_rangeArmed[i] = false;
     }
  }

//+------------------------------------------------------------------+
//| Position sizing                                                  |
//+------------------------------------------------------------------+
double NormalizeVolumeDown(double lots)
  {
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(step <= 0.0)
      step = 0.01;
   lots = MathFloor(lots / step + 1e-7) * step;
   int digits = 0;
   double s = step;
   while(digits < 8 && MathAbs(s - MathRound(s)) > 1e-9)
     {
      s *= 10.0;
      digits++;
     }
   return NormalizeDouble(lots, digits);
  }

double CalcLots(const bool isBuy, const double entry, const double sl)
  {
   double vmin = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double vmax = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);

   if(InpSizingMode == SIZING_FIXED_LOTS)
     {
      double lots = NormalizeVolumeDown(InpFixedLots);
      if(lots < vmin - 1e-9)
        {
         PrintFormat("Fixed lots %.2f is below the symbol minimum %.2f - trade skipped", InpFixedLots, vmin);
         return 0.0;
        }
      if(vmax > 0.0 && lots > vmax)
         lots = NormalizeVolumeDown(vmax);
      return lots;
     }

   double riskMoney = (InpSizingMode == SIZING_FIXED_CASH)
                      ? InpFixedCashRisk
                      : AccountInfoDouble(ACCOUNT_BALANCE) * InpRiskPercent / 100.0;
   if(riskMoney <= 0.0)
      return 0.0;

   double lossPerLot = 0.0;
   double pnl = 0.0;
   if(OrderCalcProfit(isBuy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, 1.0, entry, sl, pnl))
      lossPerLot = MathAbs(pnl);
   if(lossPerLot <= 0.0)
     {
      double tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE_LOSS);
      if(tv <= 0.0)
         tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
      lossPerLot = MathAbs(entry - sl) / TickSize() * tv;
     }
   if(lossPerLot <= 0.0)
     {
      Print("Could not compute loss per lot - trade skipped");
      return 0.0;
     }

   double lots    = NormalizeVolumeDown(riskMoney / lossPerLot);
   double minLots = (InpMinLots > 0.0) ? InpMinLots : vmin;
   if(lots < minLots - 1e-9 || lots < vmin - 1e-9)
     {
      Log(StringFormat("Risk sizing gives %.2f lots (< min %.2f) - side skipped", lots, MathMax(minLots, vmin)));
      return 0.0;
     }
   double cap = InpMaxLots;
   if(vmax > 0.0 && vmax < cap)
      cap = vmax;
   if(lots > cap)
      lots = NormalizeVolumeDown(cap);
   return lots;
  }

//+------------------------------------------------------------------+
//| Order placement                                                  |
//+------------------------------------------------------------------+
double MinStopDistance()
  {
   long lvl = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   return (double)lvl * _Point;
  }

// true when (a - b) is positive and at least minDist
bool GapOk(const double a, const double b, const double minDist)
  {
   double g = a - b;
   return (g >= minDist && g > TickSize() * 0.5);
  }

ENUM_PLACE_RESULT TryPlace(const int idx, const bool isBuy, const double entry, const double sl,
                           const double tp, const double lots, const bool allowMarket)
  {
   MqlTick tk;
   if(!SymbolInfoTick(_Symbol, tk) || tk.ask <= 0.0 || tk.bid <= 0.0)
      return PR_WAIT;

   string cmt     = MakeComment(idx, isBuy);
   double minDist = MinStopDistance();
   double cur     = isBuy ? tk.ask : tk.bid;
   bool   through = isBuy ? (cur >= entry) : (cur <= entry);

   if(through)
     {
      if(!allowMarket)
        {
         Log(StringFormat("%s: price already through %s - side skipped", cmt, DoubleToString(entry, _Digits)));
         return PR_FAILED;
        }
      // SL/TP of an open position are checked against the closing price
      double closeRef = isBuy ? tk.bid : tk.ask;
      bool ok = isBuy ? (GapOk(closeRef, sl, minDist) && GapOk(tp, closeRef, minDist))
                      : (GapOk(sl, closeRef, minDist) && GapOk(closeRef, tp, minDist));
      if(!ok)
        {
         Log(StringFormat("%s: price already beyond SL/TP - side skipped", cmt));
         return PR_FAILED;
        }
      if(SendOrder(isBuy ? 2 : 3, lots, 0.0, sl, tp, cmt))
        {
         Log(StringFormat("%s: level already crossed - entered at market", cmt));
         OnEntryFilled(ResultPositionId(), isBuy, TimeCurrent());
         return PR_MARKET;
        }
      return IsRetryable(g_trade.ResultRetcode()) ? PR_WAIT : PR_FAILED;
     }

   // Not crossed yet. Must respect the broker's minimum distance for pending orders.
   bool tooClose = isBuy ? !GapOk(entry, cur, minDist) : !GapOk(cur, entry, minDist);
   if(tooClose)
      return PR_WAIT;

   bool slTpOk = isBuy ? (GapOk(entry, sl, minDist) && GapOk(tp, entry, minDist))
                       : (GapOk(sl, entry, minDist) && GapOk(entry, tp, minDist));
   if(!slTpOk)
     {
      Log(StringFormat("%s: SL/TP closer than broker stops level - side skipped", cmt));
      return PR_FAILED;
     }

   if(SendOrder(isBuy ? 0 : 1, lots, entry, sl, tp, cmt))
     {
      Log(StringFormat("%s: %s stop %.2f lots @ %s  SL %s  TP %s", cmt, isBuy ? "Buy" : "Sell", lots,
                       DoubleToString(entry, _Digits), DoubleToString(sl, _Digits), DoubleToString(tp, _Digits)));
      return PR_PENDING;
     }
   return IsRetryable(g_trade.ResultRetcode()) ? PR_WAIT : PR_FAILED;
  }

void AddVirtual(const int idx, const bool isBuy, const double entry, const double sl, const double tp, const double lots)
  {
   int n = ArraySize(g_vo);
   ArrayResize(g_vo, n + 1);
   g_vo[n].idx    = idx;
   g_vo[n].isBuy  = isBuy;
   g_vo[n].entry  = entry;
   g_vo[n].sl     = sl;
   g_vo[n].tp     = tp;
   g_vo[n].lots   = lots;
   g_vo[n].setup  = TimeCurrent();
   g_vo[n].active = true;
   Log(StringFormat("%s: level too close to price to place yet - watching it", MakeComment(idx, isBuy)));
  }

// returns true when an order is now live/working (pending or watched)
bool PlaceSide(const int idx, const bool isBuy, const double entry, const double sl, const double tp, const double lots)
  {
   ENUM_PLACE_RESULT r = TryPlace(idx, isBuy, entry, sl, tp, lots, InpBeyondMode == BEYOND_MARKET);
   if(r == PR_WAIT)
     {
      AddVirtual(idx, isBuy, entry, sl, tp, lots);
      return true;
     }
   return (r == PR_PENDING);
  }

void CheckVirtualOrders()
  {
   int n = ArraySize(g_vo);
   if(n == 0)
      return;
   bool anyActive = false;
   for(int i = 0; i < n; i++)
     {
      if(!g_vo[i].active)
         continue;
      if(g_tradesToday >= InpMaxTradesPerDay)
        {
         g_vo[i].active = false;
         continue;
        }
      ENUM_PLACE_RESULT r = TryPlace(g_vo[i].idx, g_vo[i].isBuy, g_vo[i].entry, g_vo[i].sl,
                                     g_vo[i].tp, g_vo[i].lots, true);
      if(r == PR_WAIT && g_vo[i].active)
         anyActive = true;
      else
         g_vo[i].active = false;
     }
   if(!anyActive)
      ArrayResize(g_vo, 0);
  }

//+------------------------------------------------------------------+
//| Visuals                                                          |
//+------------------------------------------------------------------+
void DrawLevel(const string name, const datetime t1, const datetime t2, const double price,
               const color clr, const ENUM_LINE_STYLE style)
  {
   if(ObjectFind(0, name) >= 0)
      ObjectDelete(0, name);
   if(!ObjectCreate(0, name, OBJ_TREND, 0, t1, price, t2, price))
      return;
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_STYLE, style);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, 1);
   ObjectSetInteger(0, name, OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, name, OBJPROP_RAY_LEFT, false);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
  }

void DrawRange(const int i, const datetime t1, const double h, const double l)
  {
   if(!CanDraw())
      return;
   string p = StringFormat("%sR%d_%d_", OBJ_PREFIX, i + 1, g_dayKey);
   datetime tEnd = (g_dayEndServer > t1) ? g_dayEndServer : (datetime)(t1 + PeriodSeconds(g_tf));

   if(InpShowRangeCandles)
     {
      string n = p + "box";
      if(ObjectFind(0, n) >= 0)
         ObjectDelete(0, n);
      if(ObjectCreate(0, n, OBJ_RECTANGLE, 0, t1, h, (datetime)(t1 + PeriodSeconds(g_tf)), l))
        {
         ObjectSetInteger(0, n, OBJPROP_COLOR, g_color[i]);
         ObjectSetInteger(0, n, OBJPROP_FILL, true);
         ObjectSetInteger(0, n, OBJPROP_BACK, true);
         ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
         ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
        }
     }
   if(InpShowLevels)
     {
      DrawLevel(p + "hi",  t1, tEnd, h, clrLimeGreen, STYLE_SOLID);
      DrawLevel(p + "lo",  t1, tEnd, l, clrRed, STYLE_SOLID);
      DrawLevel(p + "mid", t1, tEnd, NormPrice((h + l) / 2.0), clrGray, STYLE_DOT);
     }
   ChartRedraw(0);
  }

void UpdatePanel(const datetime now)
  {
   if(!InpShowPanel || !CanDraw())
      return;
   static datetime lastUpdate = 0;
   if(now == lastUpdate)
      return;
   lastUpdate = now;

   datetime utc = ServerToUtc(now);
   datetime ref = UtcToRef(utc);
   string s = "6AM+ Pending Breakout (MQL5)\n";
   s += StringFormat("Server:  %s  (%s)\n", TimeToString(now, TIME_DATE | TIME_MINUTES), GmtStr(ServerOffsetSec(now)));
   s += StringFormat("UTC:     %s\n", TimeToString(utc, TIME_DATE | TIME_MINUTES));
   s += StringFormat("%s: %s  (%s)\n", RefName(), TimeToString(ref, TIME_DATE | TIME_MINUTES), GmtStr(RefOffsetSec(utc)));
   s += StringFormat("Trades today: %d / %d\n", g_tradesToday, InpMaxTradesPerDay);
   for(int i = 0; i < NUM_RANGES; i++)
     {
      string st = "OFF";
      if(g_enable[i])
         st = g_rangeArmed[i] ? "armed" : (g_rangeDone[i] ? "done" : "waiting");
      s += StringFormat("R%d %02d:%02d %s = %s server  [%s]\n", i + 1, g_hour[i], g_minute[i], RefName(),
                        TimeToString(g_rangeServer[i], TIME_MINUTES), st);
     }
   if(InpUseCustomExpiry)
      s += StringFormat("Expiry %02d:%02d = %s server%s\n", InpExpiryHour, InpExpiryMinute,
                        TimeToString(g_expiryServer, TIME_MINUTES), g_expiryDone ? "  [passed]" : "");
   Comment(s);
  }

//+------------------------------------------------------------------+
//| Day handling                                                     |
//+------------------------------------------------------------------+
void RebuildToday()
  {
   // Restore today's trade count and which ranges were already handled (EA restart mid-day)
   if(HistorySelect(g_dayStartServer, TimeCurrent() + 86400))
     {
      int deals = HistoryDealsTotal();
      for(int i = 0; i < deals; i++)
        {
         ulong d = HistoryDealGetTicket(i);
         if(d == 0)
            continue;
         if(HistoryDealGetString(d, DEAL_SYMBOL) != _Symbol || (ulong)HistoryDealGetInteger(d, DEAL_MAGIC) != InpMagic)
            continue;
         long entry = HistoryDealGetInteger(d, DEAL_ENTRY);
         if(entry != DEAL_ENTRY_IN && entry != DEAL_ENTRY_INOUT)
            continue;
         if((datetime)HistoryDealGetInteger(d, DEAL_TIME) < g_dayStartServer)
            continue;
         ulong pid = (ulong)HistoryDealGetInteger(d, DEAL_POSITION_ID);
         if(pid == 0 || IsCounted(pid))
            continue;
         AddCounted(pid);
         g_tradesToday++;
        }
      int orders = HistoryOrdersTotal();
      for(int i = 0; i < orders; i++)
        {
         ulong o = HistoryOrderGetTicket(i);
         if(o == 0)
            continue;
         if(HistoryOrderGetString(o, ORDER_SYMBOL) != _Symbol || (ulong)HistoryOrderGetInteger(o, ORDER_MAGIC) != InpMagic)
            continue;
         if((datetime)HistoryOrderGetInteger(o, ORDER_TIME_SETUP) < g_dayStartServer)
            continue;
         int idx = RangeIndexFromComment(HistoryOrderGetString(o, ORDER_COMMENT));
         if(idx >= 0)
            g_rangeDone[idx] = true;
        }
     }
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong tk = OrderGetTicket(i);
      if(tk == 0 || !IsOurOrderSelected())
         continue;
      if((datetime)OrderGetInteger(ORDER_TIME_SETUP) < g_dayStartServer)
         continue;
      int idx = RangeIndexFromComment(OrderGetString(ORDER_COMMENT));
      if(idx >= 0)
        {
         g_rangeDone[idx]  = true;
         g_rangeArmed[idx] = true;
        }
     }
   Log(StringFormat("State restored: %d trade(s) already taken today", g_tradesToday));
  }

void CheckNewDay(const datetime nowServer)
  {
   if(nowServer <= 0)
      return;
   datetime refNow = ServerToRef(nowServer);
   int key = DayKey(refNow);
   if(key == g_dayKey)
      return;

   bool first = (g_dayKey == 0);
   g_dayKey         = key;
   long r           = (long)refNow;
   g_dayStartRef    = (datetime)(r - (r % 86400));
   g_dayStartServer = RefToServer(g_dayStartRef);
   g_dayEndServer   = RefToServer((datetime)((long)g_dayStartRef + 86400));
   g_tradesToday    = 0;
   g_expiryDone     = false;
   ArrayResize(g_counted, 0);
   for(int i = 0; i < NUM_RANGES; i++)
     {
      g_rangeDone[i]   = false;
      g_rangeArmed[i]  = false;
      g_rangeServer[i] = RefToServer((datetime)((long)g_dayStartRef + g_hour[i] * 3600 + g_minute[i] * 60));
     }
   g_expiryServer = RefToServer((datetime)((long)g_dayStartRef + InpExpiryHour * 3600 + InpExpiryMinute * 60));

   if(InpVerboseLog)
     {
      datetime utcNow = ServerToUtc(nowServer);
      PrintFormat("=== New day %d (%s clock). Server %s, %s %s ===", key, RefName(),
                  GmtStr(ServerOffsetSec(nowServer)), RefName(), GmtStr(RefOffsetSec(utcNow)));
      for(int i = 0; i < NUM_RANGES; i++)
         if(g_enable[i])
            PrintFormat("    Range %d %02d:%02d %s = %s server time", i + 1, g_hour[i], g_minute[i],
                        RefName(), TimeToString(g_rangeServer[i], TIME_DATE | TIME_MINUTES));
      if(InpUseCustomExpiry)
         PrintFormat("    Expiry %02d:%02d %s = %s server time", InpExpiryHour, InpExpiryMinute,
                     RefName(), TimeToString(g_expiryServer, TIME_DATE | TIME_MINUTES));
     }

   // End of day: cancel every pending order placed on a previous day
   RequestCancel(g_dayStartServer);

   if(first)
      RebuildToday();
  }

void CheckExpiry(const datetime now)
  {
   if(!InpUseCustomExpiry || g_expiryDone || g_dayKey == 0)
      return;
   if(now < g_expiryServer)
      return;
   g_expiryDone = true;
   Log("Custom expiry reached: cancelling pending orders placed before it");
   RequestCancel(g_expiryServer);
   for(int i = 0; i < NUM_RANGES; i++)
      if(g_rangeServer[i] < g_expiryServer)
         g_rangeArmed[i] = false;
  }

//+------------------------------------------------------------------+
//| Range detection & arming                                         |
//+------------------------------------------------------------------+
void ArmRange(const int i, const datetime barTime)
  {
   double h = iHigh(_Symbol, g_tf, 1);
   double l = iLow(_Symbol, g_tf, 1);
   if(h <= 0.0 || l <= 0.0 || h < l)
     {
      g_rangeDone[i] = false;   // data not ready, retry on next tick
      return;
     }

   DrawRange(i, barTime, h, l);
   Log(StringFormat("Range %d candle %s: H %s  L %s", i + 1, TimeToString(barTime, TIME_DATE | TIME_MINUTES),
                    DoubleToString(h, _Digits), DoubleToString(l, _Digits)));

   if(g_tradesToday >= InpMaxTradesPerDay)
     {
      Log(StringFormat("Range %d not armed: daily trade cap already reached", i + 1));
      return;
     }

   double half = TickSize() * 0.5;
   double buf  = InpEntryBufferPts * _Point;
   double mid  = (h + l) / 2.0;

   double entryL = NormPrice(h + buf);
   double slL    = NormPrice(InpSLMode == SL_OPPOSITE ? l : mid);
   double riskL  = entryL - slL;
   double tpL    = NormPrice(entryL + riskL * InpRR);

   double entryS = NormPrice(l - buf);
   double slS    = NormPrice(InpSLMode == SL_OPPOSITE ? h : mid);
   double riskS  = slS - entryS;
   double tpS    = NormPrice(entryS - riskS * InpRR);

   double lotsL = (riskL > half) ? CalcLots(true, entryL, slL)  : 0.0;
   double lotsS = (riskS > half) ? CalcLots(false, entryS, slS) : 0.0;

   bool working = false;
   if(lotsL > 0.0)
      if(PlaceSide(i, true, entryL, slL, tpL, lotsL))
         working = true;

   // a market entry on the long side may already have hit the cap
   if(g_tradesToday < InpMaxTradesPerDay && lotsS > 0.0)
      if(PlaceSide(i, false, entryS, slS, tpS, lotsS))
         working = true;

   g_rangeArmed[i] = working && (g_tradesToday < InpMaxTradesPerDay);
  }

void CheckRanges()
  {
   if(g_dayKey == 0)
      return;
   datetime t1 = iTime(_Symbol, g_tf, 1);   // last closed bar
   datetime t2 = iTime(_Symbol, g_tf, 2);   // bar before it
   if(t1 == 0 || t2 == 0)
      return;

   for(int i = 0; i < NUM_RANGES; i++)
     {
      if(!g_enable[i] || g_rangeDone[i])
         continue;
      datetime ts = g_rangeServer[i];
      // Range candle = first bar of the day whose open time is at/after the range time
      if(t2 < ts && ts <= t1)
        {
         g_rangeDone[i] = true;
         ArmRange(i, t1);
        }
     }
  }

void ScanPositionsFallback()
  {
   // Safety net in case a trade transaction event was missed (e.g. reconnect)
   ulong ids[];
   bool  buys[];
   datetime times[];
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || !IsOurPositionSelected())
         continue;
      datetime pt = (datetime)PositionGetInteger(POSITION_TIME);
      if(pt < g_dayStartServer)
         continue;
      ulong id = (ulong)PositionGetInteger(POSITION_IDENTIFIER);
      if(IsCounted(id))
         continue;
      ArrayResize(ids, n + 1);
      ArrayResize(buys, n + 1);
      ArrayResize(times, n + 1);
      ids[n]   = id;
      buys[n]  = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      times[n] = pt;
      n++;
     }
   for(int j = 0; j < n; j++)
      OnEntryFilled(ids[j], buys[j], times[j]);
  }

//+------------------------------------------------------------------+
//| Startup checks                                                   |
//+------------------------------------------------------------------+
bool ValidHM(const int h, const int m)
  {
   return (h >= 0 && h <= 23 && m >= 0 && m <= 59);
  }

void CheckServerOffset()
  {
   datetime srv = TimeTradeServer();
   datetime gmt = TimeGMT();
   if(srv <= 0 || gmt <= 0)
      return;
   long actual   = (long)srv - (long)gmt;
   long rounded  = (long)MathRound(actual / 900.0) * 900;
   long expected = ServerOffsetSec(srv);
   if(rounded != expected)
     {
      string msg = StringFormat("6AMBO WARNING: broker server looks like %s right now, but the EA settings give %s. "
                                "Check 'Broker server DST rule' and 'Broker server GMT offset in winter' "
                                "(or your PC clock).", GmtStr((int)rounded), GmtStr((int)expected));
      Print(msg);
      Alert(msg);
     }
   else
      PrintFormat("Server offset check OK: broker server is %s", GmtStr((int)expected));
  }

//+------------------------------------------------------------------+
//| Event handlers                                                   |
//+------------------------------------------------------------------+
int OnInit()
  {
   if(InpRR <= 0.0 || InpMaxTradesPerDay < 1 || InpMaxTradesPerDay > 10)
     {
      Print("Invalid input: Risk/Reward must be > 0 and Max trades per day 1-10");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(!ValidHM(InpR1Hour, InpR1Minute) || !ValidHM(InpR2Hour, InpR2Minute) ||
      !ValidHM(InpR3Hour, InpR3Minute) || !ValidHM(InpExpiryHour, InpExpiryMinute))
     {
      Print("Invalid input: hours must be 0-23 and minutes 0-59");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(InpFixedLots <= 0.0 || InpFixedCashRisk <= 0.0 || InpRiskPercent <= 0.0 || InpMaxLots <= 0.0 || InpMinLots < 0.0)
     {
      Print("Invalid input: sizing values must be positive");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(InpServerWinterGMT < -12.0 || InpServerWinterGMT > 14.0 || InpRefFixedOffset < -12.0 || InpRefFixedOffset > 14.0)
     {
      Print("Invalid input: GMT offsets must be between -12 and +14");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(StringLen(InpCommentPrefix) > 16 || StringLen(InpCommentPrefix) == 0)
     {
      Print("Invalid input: comment prefix must be 1-16 characters");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(InpEntryBufferPts < 0 || InpSlippagePts < 0)
     {
      Print("Invalid input: buffer and slippage must be >= 0");
      return INIT_PARAMETERS_INCORRECT;
     }

   g_enable[0] = InpEnableR1;  g_hour[0] = InpR1Hour;  g_minute[0] = InpR1Minute;  g_color[0] = InpR1Color;
   g_enable[1] = InpEnableR2;  g_hour[1] = InpR2Hour;  g_minute[1] = InpR2Minute;  g_color[1] = InpR2Color;
   g_enable[2] = InpEnableR3;  g_hour[2] = InpR3Hour;  g_minute[2] = InpR3Minute;  g_color[2] = InpR3Color;

   g_tf = (InpRangeTF == PERIOD_CURRENT) ? (ENUM_TIMEFRAMES)_Period : InpRangeTF;

   g_trade.SetExpertMagicNumber(InpMagic);
   g_trade.SetDeviationInPoints((ulong)InpSlippagePts);
   g_trade.SetTypeFillingBySymbol(_Symbol);
   g_trade.SetAsyncMode(false);
   g_trade.LogLevel(LOG_LEVEL_ERRORS);

   ChartSetInteger(0, CHART_SHOW_GRID, false);

   if((ENUM_ACCOUNT_MARGIN_MODE)AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING)
      Print("Note: this is not a hedging account. The EA is designed for hedging accounts; "
            "with Max trades per day = 1 it behaves the same on netting.");

   if(!MQLInfoInteger(MQL_TESTER))
      CheckServerOffset();

   g_dayKey       = 0;
   g_tradesToday  = 0;
   g_cancelCutoff = 0;
   ArrayResize(g_counted, 0);
   ArrayResize(g_vo, 0);
   for(int i = 0; i < NUM_RANGES; i++)
     {
      g_rangeDone[i]   = false;
      g_rangeArmed[i]  = false;
      g_rangeServer[i] = 0;
     }

   if(TimeCurrent() > 0)
      CheckNewDay(TimeCurrent());

   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   Comment("");
   ObjectsDeleteAll(0, OBJ_PREFIX);
  }

void OnTick()
  {
   datetime now = TimeCurrent();
   if(now <= 0)
      return;

   CheckNewDay(now);        // new reference-clock day -> reset counters, cancel old pendings
   ProcessCancel();         // retry any cancellation that failed earlier
   CheckExpiry(now);        // optional custom expiry
   CheckRanges();           // arm ranges whose candle just closed
   CheckVirtualOrders();    // levels that were too close to place as real orders
   ScanPositionsFallback(); // count fills even if a trade event was missed
   UpdatePanel(now);
  }

void OnTradeTransaction(const MqlTradeTransaction &trans,
                        const MqlTradeRequest &request,
                        const MqlTradeResult &result)
  {
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD)
      return;
   if(trans.symbol != _Symbol)
      return;
   if(!HistoryDealSelect(trans.deal))
      return;
   if((ulong)HistoryDealGetInteger(trans.deal, DEAL_MAGIC) != InpMagic)
      return;
   long entry = HistoryDealGetInteger(trans.deal, DEAL_ENTRY);
   if(entry != DEAL_ENTRY_IN && entry != DEAL_ENTRY_INOUT)
      return;
   ulong    pid   = (ulong)HistoryDealGetInteger(trans.deal, DEAL_POSITION_ID);
   bool     isBuy = (HistoryDealGetInteger(trans.deal, DEAL_TYPE) == DEAL_TYPE_BUY);
   datetime dt    = (datetime)HistoryDealGetInteger(trans.deal, DEAL_TIME);
   OnEntryFilled(pid, isBuy, dt);
  }
//+------------------------------------------------------------------+
