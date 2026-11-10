//+------------------------------------------------------------------+
//|                                        LiquidityHunterDaily_V4.mq5 |
//|                        Weekly accumulation breakout (Mon–Fri)      |
//+------------------------------------------------------------------+
#property copyright "Liquidity Hunter series"
#property link      "https://www.mql5.com"
#property version   "5.00"
#property description "V4: Mon uses last Friday H/L; Tue–Fri add prior day H/L."
#property description "Pending orders stay until week end (Fri window), then reset Monday."
#property description "Optional H1 regime: which side trails SL; TP always set when TakeProfitPips>0."
#property description "V5: adds ATR-based SL/TP option; fixes regime trail-side inversion (see changelog)."
//+------------------------------------------------------------------+
//| V5 CHANGES (see chat for the full reasoning):                     |
//|  1. NEW: ATR-based initial SL and/or TP (SL_Mode / TP_Mode).       |
//|     Fixed-points SL/TP don't scale as gold's price rises, so the   |
//|     same point distance became a shrinking % of the daily move     |
//|     over 2022-2026 (this is what the year-by-year win/loss-size    |
//|     analysis showed). ATR mode ties SL/TP distance to the          |
//|     instrument's OWN current volatility instead of a fixed number, |
//|     so it keeps pace automatically as price/volatility change.     |
//|     Default TF = D1 (matches the daily-breakout structure of the   |
//|     entry levels themselves) - separate from the trailing ATR's    |
//|     H1, which is intentionally finer-grained for intrabar trailing.|
//|     DEFAULT MODE IS STILL FIXED POINTS - opt in explicitly.         |
//|  2. FIXED BUG: regime trail-side assignment was inverted. Original |
//|     code gave the WITH-TREND side (Buy in an UP regime, Sell in a  |
//|     DOWN regime) a FIXED stop, and the COUNTER-TREND side a        |
//|     TRAILING stop - backwards. The with-trend trade is exactly the |
//|     one a trailing stop should ride (let a real trend run further  |
//|     than a fixed TP); the counter-trend trade is the lower-quality |
//|     one that should be cut on a tighter/fixed stop. Swapped so:    |
//|       UP   regime -> Buy trails,  Sell fixed                       |
//|       DOWN regime -> Sell trails, Buy fixed                        |
//|       CHOP regime -> unchanged (both trail, as before)             |
//|  3. Trailing ATR now reads the LAST CLOSED bar (shift=1) instead   |
//|     of the still-forming bar (shift=0), so the trailing distance   |
//|     doesn't shift mid-bar as the current H1 candle's range grows - |
//|     a steadier, less jumpy trail.                                  |
//|  All breakout/weekly-accumulation/session/drawdown logic is        |
//|  UNCHANGED - only SL/TP sourcing and the regime trail-side pairing |
//|  were touched.                                                     |
//+------------------------------------------------------------------+

#include <Trade\Trade.mqh>
#include <Trade\PositionInfo.mqh>
#include <Trade\OrderInfo.mqh>

enum ENUM_TRAIL_MODE { TRAIL_POINTS = 0, TRAIL_ATR = 1 };
enum ENUM_TRAIL_START_MODE { TRAIL_START_BY_R = 0, TRAIL_START_BY_POINTS = 1 };
enum ENUM_MARKET_REGIME { REGIME_CHOP = 0, REGIME_UP = 1, REGIME_DOWN = 2 };
enum ENUM_SLTP_MODE { SLTP_FIXED_POINTS = 0, SLTP_ATR = 1 };   // [V5]

//--- Input Parameters
input group "=== Trading Settings ==="
input int    MagicNumber = 123457;         // EA Magic Number (change vs Daily build)
input double RiskPercent = 0.0;            // Risk % per trade (0 = use fixed RiskAmount)
input bool   UseEquityForRisk = true;      // Use equity for % risk (false = balance)
input double RiskAmount = 1000.0;          // Fixed risk per trade when RiskPercent=0
input double StopLossPips = 1000.0;         // SL distance: value × POINT × PipMultiplier (see below)
input double TakeProfitPips = 1000.0;       // TP distance: same formula as SL (not broker "pips" unless multiplier set)
input int    PipMultiplier = 1;             // 1 = points × POINT; 10 = typical 5-digit FX "pips" (1 pip = 10×POINT)
input int MaxOpenPositions = 4;           // Maximum open positions allowed

input group "=== [V5] ATR-based SL / TP (optional - default OFF, uses fixed points above) ==="
input ENUM_SLTP_MODE SL_Mode        = SLTP_FIXED_POINTS;  // Stop loss source
input ENUM_SLTP_MODE TP_Mode        = SLTP_FIXED_POINTS;  // Take profit source (TakeProfitPips>0 still enables/disables TP either way)
input int             SLTP_ATR_Period = 14;                // ATR period for SL/TP (separate from trailing's ATR)
input ENUM_TIMEFRAMES SLTP_ATR_TF     = PERIOD_D1;          // ATR timeframe for SL/TP (D1: matches the daily breakout structure)
input double          SL_ATR_Mult   = 2.0;                 // SL distance = ATR(SLTP_ATR_Period, SLTP_ATR_TF) x this
input double          TP_ATR_Mult   = 3.0;                 // TP distance = ATR(SLTP_ATR_Period, SLTP_ATR_TF) x this

input group "=== Trading Time Settings ==="
input bool TradeMonday = true;
input bool TradeTuesday = true;
input bool TradeWednesday = true;
input bool TradeThursday = true;
input bool TradeFriday = true;
input bool TradeSaturday = false;
input bool TradeSunday = false;

input group "=== GMT session filter (pending placement only) ==="
input bool UseGMTSessionFilter = false;     // Limit new pending orders to GMT window below
input int  GMTSessionStartHour = 7;         // Session start hour (GMT, 0–23)
input int  GMTSessionStartMinute = 0;       // Session start minute (0–59)
input int  GMTSessionEndHour = 17;          // Session end hour (GMT, 0–23)
input int  GMTSessionEndMinute = 0;         // Session end minute (0–59); end is exclusive

input group "=== V4 Week Behavior ==="
input bool   CancelPendingFridayWindow = true;  // Delete all pendings Fri 18:00–19:00 server time
input int    FridayCleanupStartHour = 18;         // Start hour (server)
input int    FridayCleanupEndHour = 19;           // End hour (server)
input bool   AlsoCleanupMondayBeforePlace = true; // Safety: cancel orphans before Mon orders

input group "=== Trailing Stop ==="
input bool   Use_Trailing = false;
input ENUM_TRAIL_MODE Trail_Mode = TRAIL_POINTS;
input ENUM_TRAIL_START_MODE Trail_Start_Mode = TRAIL_START_BY_R;
input double Trail_Start_R = 1.0;
input int    Trail_Start_Points = 500;
input int    Trail_Points = 500;
input int    Trail_ATR_Period = 14;
input double Trail_ATR_Mult = 1.0;
input ENUM_TIMEFRAMES Trail_ATR_TF = PERIOD_H1;
input int MinTrailHoldSeconds = 60;

input group "=== Regime exit filter (H1) ==="
input bool   Use_Regime_Exits = true;       // H1 regime picks trail-SL (T) vs fixed-SL (F); TP still from TakeProfitPips
input ENUM_TIMEFRAMES Regime_TF = PERIOD_H1;
input int    Regime_EMA_Fast = 20;
input int    Regime_EMA_Slow = 50;
input int    Regime_RSI_Period = 14;
input double Regime_RSI_NeutralLow = 45.0;   // RSI in [low..high] => choppy => prefer trailing
input double Regime_RSI_NeutralHigh = 55.0;
input int    Regime_MinEMASepPoints = 50;    // |EMAfast-EMAslow| below this (points) => choppy
input bool   Regime_UseADX = true;
input int    Regime_ADX_Period = 14;
input double Regime_ADX_ChopMax = 22.0;      // ADX below this: choppy (when ADX filter on)

input group "=== Risk Management ==="
input double DailyDrawdownLimit = 2000.0;
input double WeeklyDrawdownLimit = 4000.0;
input int MinPositionHoldTime = 120;

input group "=== Visualization ==="
input bool   ShowHighLowLines = true;
input color PreviousDayHighColor = clrRed;
input color PreviousDayLowColor = clrBlue;
input color StopLevelColor = clrGray;
input color TakeProfitColor = clrSkyBlue;
input int LineWidth = 2;

//--- Globals
CTrade trade;
CPositionInfo positionInfo;
COrderInfo orderInfo;

datetime lastTradeDate = 0;
datetime lastPlaceRetryTime = 0;
bool ordersPlacedToday = false;

// Reference levels for chart (last used for placement)
double refDayHigh = 0.0;
double refDayLow = 0.0;

// Mon–Fri recorded highs/lows for current week (index 0 = Monday … 4 = Friday)
double weekDayHigh[5];
double weekDayLow[5];
bool   weekDayValid[5];
datetime weekAnchorMonday = 0;

double dailyPnL = 0.0;
double weeklyPnL = 0.0;
datetime lastDailyReset = 0;
datetime lastWeeklyReset = 0;

bool isFridayCleanupPeriod = false;
datetime lastFridayCleanupAttempt = 0;
int fridayCleanupAttempts = 0;

int g_atrHandle = INVALID_HANDLE;
int g_sltpAtrHandle = INVALID_HANDLE;   // [V5] separate ATR handle for initial SL/TP sizing
int g_hRegEMAFast = INVALID_HANDLE;
int g_hRegEMASlow = INVALID_HANDLE;
int g_hRegRSI = INVALID_HANDLE;
int g_hRegADX = INVALID_HANDLE;

string highLineName = "LHDV4_RefHigh";
string lowLineName = "LHDV4_RefLow";
string stopLineName = "LHDV4_Stop";
string tpLineName = "LHDV4_TP";

//+------------------------------------------------------------------+
void ReleaseRegimeIndicators()
{
    if(g_hRegEMAFast != INVALID_HANDLE)
    {
        IndicatorRelease(g_hRegEMAFast);
        g_hRegEMAFast = INVALID_HANDLE;
    }
    if(g_hRegEMASlow != INVALID_HANDLE)
    {
        IndicatorRelease(g_hRegEMASlow);
        g_hRegEMASlow = INVALID_HANDLE;
    }
    if(g_hRegRSI != INVALID_HANDLE)
    {
        IndicatorRelease(g_hRegRSI);
        g_hRegRSI = INVALID_HANDLE;
    }
    if(g_hRegADX != INVALID_HANDLE)
    {
        IndicatorRelease(g_hRegADX);
        g_hRegADX = INVALID_HANDLE;
    }
}

//+------------------------------------------------------------------+
ENUM_MARKET_REGIME GetMarketRegime()
{
    if(!Use_Regime_Exits)
        return REGIME_CHOP;
    if(g_hRegEMAFast == INVALID_HANDLE || g_hRegEMASlow == INVALID_HANDLE || g_hRegRSI == INVALID_HANDLE)
        return REGIME_CHOP;

    double emaF[1], emaS[1], rsi[1];
    if(CopyBuffer(g_hRegEMAFast, 0, 1, 1, emaF) != 1)
        return REGIME_CHOP;
    if(CopyBuffer(g_hRegEMASlow, 0, 1, 1, emaS) != 1)
        return REGIME_CHOP;
    if(CopyBuffer(g_hRegRSI, 0, 1, 1, rsi) != 1)
        return REGIME_CHOP;

    if(Regime_UseADX && g_hRegADX != INVALID_HANDLE)
    {
        double adxMain[1];
        if(CopyBuffer(g_hRegADX, 0, 1, 1, adxMain) == 1)
        {
            if(adxMain[0] < Regime_ADX_ChopMax)
                return REGIME_CHOP;
        }
    }

    if(rsi[0] >= Regime_RSI_NeutralLow && rsi[0] <= Regime_RSI_NeutralHigh)
        return REGIME_CHOP;

    double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
    if(point <= 0.0)
        return REGIME_CHOP;
    double sepPts = MathAbs(emaF[0] - emaS[0]) / point;
    if(sepPts < (double)Regime_MinEMASepPoints)
        return REGIME_CHOP;

    if(emaF[0] > emaS[0])
        return REGIME_UP;
    if(emaF[0] < emaS[0])
        return REGIME_DOWN;
    return REGIME_CHOP;
}

//+------------------------------------------------------------------+
bool PositionShouldApplyTrailing(CPositionInfo &pos)
{
    if(!Use_Regime_Exits)
        return Use_Trailing;
    string c = pos.Comment();
    int len = StringLen(c);
    if(len < 1)
        return false;
    return ((ushort)StringGetCharacter(c, len - 1) == (ushort)'T');
}

//+------------------------------------------------------------------+
double NormalizeToTick(const double price)
{
    double tick = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
    int dig = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
    if(tick <= 0.0)
        return NormalizeDouble(price, dig);
    return NormalizeDouble(MathRound(price / tick) * tick, dig);
}

//+------------------------------------------------------------------+
int ClampHour(const int h)
{
    if(h < 0) return 0;
    if(h > 23) return 23;
    return h;
}

//+------------------------------------------------------------------+
int ClampMinute(const int m)
{
    if(m < 0) return 0;
    if(m > 59) return 59;
    return m;
}

//+------------------------------------------------------------------+
int GMTSessionStartMinutes()
{
    return ClampHour(GMTSessionStartHour) * 60 + ClampMinute(GMTSessionStartMinute);
}

//+------------------------------------------------------------------+
int GMTSessionEndMinutes()
{
    return ClampHour(GMTSessionEndHour) * 60 + ClampMinute(GMTSessionEndMinute);
}

//+------------------------------------------------------------------+
bool IsWithinGMTSession()
{
    if(!UseGMTSessionFilter)
        return true;

    MqlDateTime gmt;
    TimeToStruct(TimeGMT(), gmt);
    int nowMins = gmt.hour * 60 + gmt.min;
    int startMins = GMTSessionStartMinutes();
    int endMins = GMTSessionEndMinutes();

    if(startMins == endMins)
        return true;

    if(startMins < endMins)
        return (nowMins >= startMins && nowMins < endMins);

    return (nowMins >= startMins || nowMins < endMins);
}

//+------------------------------------------------------------------+
int OnInit()
{
    Print("=== Liquidity Hunter Daily V4 Initialized ===");
    Print("Week model: Mon = last Friday H/L; Tue–Fri = prior day H/L; pendings kept until week end.");
    Print("Max positions (input): ", MaxOpenPositions, " | Magic: ", MagicNumber);
    {
        double pt = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
        double tk = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
        int pm = (PipMultiplier > 0) ? PipMultiplier : 1;
        double tpDist = TakeProfitPips * pt * (double)pm;
        Print("Symbol POINT=", pt, " TICK=", tk, " | SL/TP distance in price = inputs × POINT × PipMultiplier (now ×", pm, ") => example TP offset = ", tpDist);
    }
    if(Use_Regime_Exits)
        Print("Regime exits ON: T/F suffix = trail SL or fixed SL only; TP still set from TakeProfitPips when > 0.");
    else if(Use_Trailing)
        Print("Use_Trailing ON (regime off): trailing SL applies to positions; TP still set from TakeProfitPips when > 0.");
    if(UseGMTSessionFilter)
    {
        Print("GMT session filter ON: place pendings only ",
              StringFormat("%02d:%02d", ClampHour(GMTSessionStartHour), ClampMinute(GMTSessionStartMinute)),
              "–",
              StringFormat("%02d:%02d", ClampHour(GMTSessionEndHour), ClampMinute(GMTSessionEndMinute)),
              " GMT (end exclusive). Trailing/positions not blocked.");
    }
    trade.SetExpertMagicNumber(MagicNumber);
    trade.SetDeviationInPoints(10);
    trade.SetTypeFilling(ORDER_FILLING_FOK);

    if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED))
    {
        Print("ERROR: Trading not allowed in terminal");
        return(INIT_FAILED);
    }
    if(!AccountInfoInteger(ACCOUNT_TRADE_ALLOWED))
    {
        Print("ERROR: Trading not allowed for this account");
        return(INIT_FAILED);
    }

    CreateChartObjects();
    ResetDailyWeeklyTracking();
    ClearWeekDayRecord();

    if(Use_Regime_Exits)
    {
        g_hRegEMAFast = iMA(_Symbol, Regime_TF, Regime_EMA_Fast, 0, MODE_EMA, PRICE_CLOSE);
        g_hRegEMASlow = iMA(_Symbol, Regime_TF, Regime_EMA_Slow, 0, MODE_EMA, PRICE_CLOSE);
        g_hRegRSI = iRSI(_Symbol, Regime_TF, Regime_RSI_Period, PRICE_CLOSE);
        if(Regime_UseADX)
            g_hRegADX = iADX(_Symbol, Regime_TF, Regime_ADX_Period);
        if(g_hRegEMAFast == INVALID_HANDLE || g_hRegEMASlow == INVALID_HANDLE || g_hRegRSI == INVALID_HANDLE)
        {
            Print("ERROR: Regime EMA/RSI indicator init failed");
            ReleaseRegimeIndicators();
            return(INIT_FAILED);
        }
        if(Regime_UseADX && g_hRegADX == INVALID_HANDLE)
            Print("Warning: Regime ADX init failed — ADX chop filter disabled at runtime");
        Print("Regime filter: TF=", EnumToString(Regime_TF), " EMA ", Regime_EMA_Fast, "/", Regime_EMA_Slow,
              " RSI ", Regime_RSI_Period, " neutral ", Regime_RSI_NeutralLow, "-", Regime_RSI_NeutralHigh,
              " minEMAsepPts=", Regime_MinEMASepPoints);
    }

    if((Use_Trailing || Use_Regime_Exits) && Trail_Mode == TRAIL_ATR)
    {
        g_atrHandle = iATR(_Symbol, Trail_ATR_TF, Trail_ATR_Period);
        if(g_atrHandle == INVALID_HANDLE)
            Print("Warning: ATR init failed for trailing");
    }

    // [V5] separate ATR handle for initial SL/TP sizing, only if either mode needs it
    if(SL_Mode == SLTP_ATR || TP_Mode == SLTP_ATR)
    {
        g_sltpAtrHandle = iATR(_Symbol, SLTP_ATR_TF, SLTP_ATR_Period);
        if(g_sltpAtrHandle == INVALID_HANDLE)
        {
            Print("ERROR: SL/TP ATR init failed - cannot use ATR-based SL/TP");
            return(INIT_FAILED);
        }
        Print("V5 SL/TP ATR: TF=", EnumToString(SLTP_ATR_TF), " period=", SLTP_ATR_Period,
              " | SL_Mode=", EnumToString(SL_Mode), " (mult=", SL_ATR_Mult, ")",
              " | TP_Mode=", EnumToString(TP_Mode), " (mult=", TP_ATR_Mult, ")");
    }

    return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
    if(g_atrHandle != INVALID_HANDLE)
    {
        IndicatorRelease(g_atrHandle);
        g_atrHandle = INVALID_HANDLE;
    }
    if(g_sltpAtrHandle != INVALID_HANDLE)   // [V5]
    {
        IndicatorRelease(g_sltpAtrHandle);
        g_sltpAtrHandle = INVALID_HANDLE;
    }
    ReleaseRegimeIndicators();
    CancelAllOurPendingOrders();
    DeleteChartObjects();
    Comment("");
}

//+------------------------------------------------------------------+
void OnTick()
{
    if(!CanTrade())
        return;

    MaybeFridayWeekEndCleanup();

    if(IsNewDay())
        OnNewTradingDay();

    if(!ordersPlacedToday && lastTradeDate > 0 && (TimeCurrent() - lastPlaceRetryTime) >= 60)
    {
        MqlDateTime dt;
        TimeToStruct(TimeCurrent(), dt);
        datetime today = StringToTime(StringFormat("%04d.%02d.%02d", dt.year, dt.mon, dt.day));
        bool sameDay = (today == lastTradeDate);
        bool notCleanup = !InFridayCleanupWindow(dt);
        if(sameDay && notCleanup && CanPlaceOrders() && IsWithinGMTSession())
        {
            lastPlaceRetryTime = TimeCurrent();
            TryPlaceOrdersForCurrentDay();
        }
    }

    ProcessPositions();
    ManageTrailingStops();
    UpdateChartObjects();
    Comment("");
}

//+------------------------------------------------------------------+
bool InFridayCleanupWindow(const MqlDateTime &dt)
{
    if(dt.day_of_week != 5)
        return false;
    return (dt.hour >= FridayCleanupStartHour && dt.hour < FridayCleanupEndHour);
}

//+------------------------------------------------------------------+
int CountOurPendingOrders()
{
    int c = 0;
    for(int i = 0; i < OrdersTotal(); i++)
    {
        if(!orderInfo.SelectByIndex(i))
            continue;
        if(orderInfo.Symbol() != _Symbol || orderInfo.Magic() != MagicNumber)
            continue;
        c++;
    }
    return c;
}

//+------------------------------------------------------------------+
void MaybeFridayWeekEndCleanup()
{
    if(!CancelPendingFridayWindow)
        return;

    MqlDateTime dt;
    TimeToStruct(TimeCurrent(), dt);
    if(!InFridayCleanupWindow(dt))
    {
        if(isFridayCleanupPeriod)
        {
            isFridayCleanupPeriod = false;
            fridayCleanupAttempts = 0;
        }
        return;
    }

    if(CountOurPendingOrders() == 0)
        return;

    isFridayCleanupPeriod = true;
    if(TimeCurrent() - lastFridayCleanupAttempt < 5)
        return;

    lastFridayCleanupAttempt = TimeCurrent();
    fridayCleanupAttempts++;
    Print("=== V4 Friday week-end cleanup — attempt ", fridayCleanupAttempts, " ===");
    CancelAllOurPendingOrders();
}

//+------------------------------------------------------------------+
bool IsNewDay()
{
    MqlDateTime currentTime;
    TimeToStruct(TimeCurrent(), currentTime);
    datetime currentDate = StringToTime(StringFormat("%04d.%02d.%02d",
        currentTime.year, currentTime.mon, currentTime.day));
    return (currentDate != lastTradeDate);
}

//+------------------------------------------------------------------+
void OnNewTradingDay()
{
    Print("=== V4 New trading day ===");
    lastPlaceRetryTime = 0;
    ordersPlacedToday = false;

    ResetDailyTracking();
    EnsureWeekRecord();

    MqlDateTime dt;
    TimeToStruct(TimeCurrent(), dt);
    int dow = dt.day_of_week;

    if(dow == 1 && AlsoCleanupMondayBeforePlace)
    {
        Print("Monday: clearing any orphan pendings before new week cycle");
        CancelAllOurPendingOrders();
    }

    if(dow == 1)
    {
        if(!GetLastFridayHighLow(refDayHigh, refDayLow))
        {
            Print("V4: Could not resolve last Friday — fallback to D1 bar 1");
            refDayHigh = iHigh(_Symbol, PERIOD_D1, 1);
            refDayLow = iLow(_Symbol, PERIOD_D1, 1);
        }
        Print("Monday anchor (last Friday): High=", refDayHigh, " Low=", refDayLow);
    }
    else if(dow >= 2 && dow <= 5)
    {
        refDayHigh = iHigh(_Symbol, PERIOD_D1, 1);
        refDayLow = iLow(_Symbol, PERIOD_D1, 1);
        Print("Prior session H/L: High=", refDayHigh, " Low=", refDayLow);
    }
    else
    {
        lastTradeDate = StringToTime(StringFormat("%04d.%02d.%02d", dt.year, dt.mon, dt.day));
        return;
    }

    RecordYesterdayIntoWeekSlots();

    lastTradeDate = StringToTime(StringFormat("%04d.%02d.%02d", dt.year, dt.mon, dt.day));

    TryPlaceOrdersForCurrentDay();
}

//+------------------------------------------------------------------+
datetime MondayDateOfWeek(const MqlDateTime &dt)
{
    int dow = dt.day_of_week;
    int daysFromMonday = (dow == 0) ? 6 : (dow - 1);
    datetime t = StringToTime(StringFormat("%04d.%02d.%02d", dt.year, dt.mon, dt.day));
    return t - daysFromMonday * 86400;
}

//+------------------------------------------------------------------+
void EnsureWeekRecord()
{
    MqlDateTime dt;
    TimeToStruct(TimeCurrent(), dt);
    datetime mon = MondayDateOfWeek(dt);
    if(weekAnchorMonday != mon)
    {
        ClearWeekDayRecord();
        weekAnchorMonday = mon;
    }
}

//+------------------------------------------------------------------+
void ClearWeekDayRecord()
{
    for(int i = 0; i < 5; i++)
    {
        weekDayHigh[i] = 0;
        weekDayLow[i] = 0;
        weekDayValid[i] = false;
    }
}

//+------------------------------------------------------------------+
void RecordYesterdayIntoWeekSlots()
{
    double h = iHigh(_Symbol, PERIOD_D1, 1);
    double l = iLow(_Symbol, PERIOD_D1, 1);
    datetime barTime = iTime(_Symbol, PERIOD_D1, 1);
    MqlDateTime barDt;
    TimeToStruct(barTime, barDt);
    int dowBar = barDt.day_of_week;
    if(dowBar < 1 || dowBar > 5)
        return;
    int idx = dowBar - 1;
    weekDayHigh[idx] = h;
    weekDayLow[idx] = l;
    weekDayValid[idx] = true;
    Print("Recorded week slot ", idx, " (dow ", dowBar, ") H=", h, " L=", l);
}

//+------------------------------------------------------------------+
bool GetLastFridayHighLow(double &high, double &low)
{
    int bars = iBars(_Symbol, PERIOD_D1);
    int maxScan = (int)MathMin(bars - 1, 40);
    for(int i = 1; i <= maxScan; i++)
    {
        datetime t = iTime(_Symbol, PERIOD_D1, i);
        MqlDateTime dt;
        TimeToStruct(t, dt);
        if(dt.day_of_week == 5)
        {
            high = iHigh(_Symbol, PERIOD_D1, i);
            low = iLow(_Symbol, PERIOD_D1, i);
            return true;
        }
    }
    return false;
}

//+------------------------------------------------------------------+
void TryPlaceOrdersForCurrentDay()
{
    if(ordersPlacedToday)
        return;
    if(!CanPlaceOrders())
        return;
    if(!IsWithinGMTSession())
        return;

    MqlDateTime dt;
    TimeToStruct(TimeCurrent(), dt);
    int dow = dt.day_of_week;
    if(dow < 1 || dow > 5)
        return;

    string tag = StringFormat("%d-%02d-%02d", dt.year, dt.mon, dt.day);
    if(PlacePendingPairForLevels(refDayHigh, refDayLow, tag))
    {
        ordersPlacedToday = true;
        lastPlaceRetryTime = TimeCurrent();
    }
}

//+------------------------------------------------------------------+
//| [V5] Last CLOSED bar's ATR value for SL/TP sizing (shift=1, not   |
//| the still-forming bar - stable, non-repainting once read).        |
//+------------------------------------------------------------------+
double GetSLTPAtrValue()
{
    if(g_sltpAtrHandle == INVALID_HANDLE) return 0.0;
    double buf[1];
    if(CopyBuffer(g_sltpAtrHandle, 0, 1, 1, buf) != 1) return 0.0;
    return buf[0];
}

//+------------------------------------------------------------------+
bool PriceNearExistingPending(const double price, const bool isBuyStop)
{
    double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
    double tol = 10 * point;

    for(int i = 0; i < OrdersTotal(); i++)
    {
        if(!orderInfo.SelectByIndex(i))
            continue;
        if(orderInfo.Symbol() != _Symbol || orderInfo.Magic() != MagicNumber)
            continue;
        ENUM_ORDER_TYPE ot = (ENUM_ORDER_TYPE)orderInfo.OrderType();
        if(isBuyStop && ot != ORDER_TYPE_BUY_STOP)
            continue;
        if(!isBuyStop && ot != ORDER_TYPE_SELL_STOP)
            continue;
        double op = orderInfo.PriceOpen();
        if(MathAbs(op - price) <= tol)
            return true;
    }
    return false;
}

//+------------------------------------------------------------------+
bool PlacePendingPairForLevels(const double refHigh, const double refLow, const string &dayTag)
{
    double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
    double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
    double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
    double mult = (PipMultiplier > 0) ? (double)PipMultiplier : 1.0;

    // [V5] SL/TP distance: ATR-based if selected, else the original fixed-points formula
    double stopLossPrice, tpDistance;
    if(SL_Mode == SLTP_ATR)
    {
        double atrVal = GetSLTPAtrValue();
        stopLossPrice = (atrVal > 0.0) ? atrVal * SL_ATR_Mult : StopLossPips * point * mult; // fallback if ATR unavailable
        if(atrVal <= 0.0) Print("V5 WARNING: SL ATR unavailable this bar - fell back to fixed StopLossPips");
    }
    else
        stopLossPrice = StopLossPips * point * mult;

    if(TP_Mode == SLTP_ATR)
    {
        double atrVal = GetSLTPAtrValue();
        tpDistance = (atrVal > 0.0) ? atrVal * TP_ATR_Mult : TakeProfitPips * point * mult; // fallback if ATR unavailable
        if(atrVal <= 0.0) Print("V5 WARNING: TP ATR unavailable this bar - fell back to fixed TakeProfitPips");
    }
    else
        tpDistance = TakeProfitPips * point * mult;

    bool trailBuy = false;
    bool trailSell = false;
    if(!Use_Regime_Exits)
    {
        trailBuy = trailSell = Use_Trailing;
    }
    else
    {
        ENUM_MARKET_REGIME regime = GetMarketRegime();
        if(regime == REGIME_CHOP)
        {
            trailBuy = true;
            trailSell = true;
        }
        else if(regime == REGIME_UP)
        {
            // [V5 FIX] with-trend side (Buy, in an uptrend) now TRAILS so a
            // real trend can run past the fixed TP; counter-trend Sell gets
            // the fixed stop since it's the lower-quality side. This was
            // inverted in V4 (Buy=fixed, Sell=trail) - backwards, since it
            // capped the exact trades most likely to trend, which is also
            // what made fixed-point exits fall further behind as gold's
            // price/volatility rose (see the year-by-year win-size decay).
            trailBuy = true;
            trailSell = false;
        }
        else // REGIME_DOWN
        {
            trailBuy = false;
            trailSell = true;
        }
        Print("V4 regime=", (regime == REGIME_CHOP ? "CHOP" : (regime == REGIME_UP ? "UP" : "DOWN")),
              " | Buy: ", (trailBuy ? "trail SL" : "fixed SL"), " | Sell: ", (trailSell ? "trail SL" : "fixed SL"));
    }

    double lotSize = CalculateLotSize(RiskAmount, stopLossPrice);
    if(lotSize <= 0)
        lotSize = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);

    bool any = false;
    string cmtBase = "LHDV4 " + dayTag;

    if(ask < refHigh)
    {
        double buyStopPrice = NormalizeDouble(refHigh + 10 * point, (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS));
        if(!PriceNearExistingPending(buyStopPrice, true))
        {
            double buySL = NormalizeToTick(buyStopPrice - stopLossPrice);
            double buyTP = 0.0;
            if(TakeProfitPips > 0.0)
                buyTP = NormalizeToTick(buyStopPrice + tpDistance);
            long stopsLevel = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
            double minDist = (double)MathMax(stopsLevel, 1) * point;
            if(buyTP > 0.0 && (buyTP - buyStopPrice) < minDist)
                Print("V4 WARNING: Buy TP distance ", (buyTP - buyStopPrice), " < broker min ", minDist, " — order may be rejected; increase TakeProfitPips or check stops level.");
            string cmt = cmtBase + " Buy";
            if(Use_Regime_Exits)
                cmt += (trailBuy ? "T" : "F");
            ulong t = trade.BuyStop(lotSize, buyStopPrice, _Symbol, buySL, buyTP, ORDER_TIME_GTC, 0, cmt);
            if(t > 0)
            {
                Print("V4 BuyStop placed ", buyStopPrice, " ticket=", t, " TP=", buyTP);
                any = true;
            }
            else
                Print("V4 BuyStop failed: ", trade.ResultRetcodeDescription());
        }
        else
            Print("V4 Skip BuyStop — duplicate price near ", buyStopPrice);
    }
    else
        Print("V4 Skip BuyStop — ask above ref high");

    if(bid > refLow)
    {
        double sellStopPrice = NormalizeDouble(refLow - 10 * point, (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS));
        if(!PriceNearExistingPending(sellStopPrice, false))
        {
            double sellSL = NormalizeToTick(sellStopPrice + stopLossPrice);
            double sellTP = 0.0;
            if(TakeProfitPips > 0.0)
                sellTP = NormalizeToTick(sellStopPrice - tpDistance);
            long stopsLevel = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
            double minDist = (double)MathMax(stopsLevel, 1) * point;
            if(sellTP > 0.0 && (sellStopPrice - sellTP) < minDist)
                Print("V4 WARNING: Sell TP distance ", (sellStopPrice - sellTP), " < broker min ", minDist, " — order may be rejected; increase TakeProfitPips or check stops level.");
            string cmt = cmtBase + " Sell";
            if(Use_Regime_Exits)
                cmt += (trailSell ? "T" : "F");
            ulong t = trade.SellStop(lotSize, sellStopPrice, _Symbol, sellSL, sellTP, ORDER_TIME_GTC, 0, cmt);
            if(t > 0)
            {
                Print("V4 SellStop placed ", sellStopPrice, " ticket=", t, " TP=", sellTP);
                any = true;
            }
            else
                Print("V4 SellStop failed: ", trade.ResultRetcodeDescription());
        }
        else
            Print("V4 Skip SellStop — duplicate price near ", sellStopPrice);
    }
    else
        Print("V4 Skip SellStop — bid below ref low");

    return any;
}

//+------------------------------------------------------------------+
void CancelAllOurPendingOrders()
{
    for(int i = OrdersTotal() - 1; i >= 0; i--)
    {
        if(!orderInfo.SelectByIndex(i))
            continue;
        if(orderInfo.Symbol() != _Symbol || orderInfo.Magic() != MagicNumber)
            continue;
        ulong ticket = orderInfo.Ticket();
        if(!trade.OrderDelete(ticket))
            Print("V4 pending cancel failed ", ticket, " ", trade.ResultRetcodeDescription());
        else
            Print("V4 pending removed ", ticket);
    }
}

//+------------------------------------------------------------------+
bool CanTrade()
{
    MqlDateTime currentTime;
    TimeToStruct(TimeCurrent(), currentTime);
    switch(currentTime.day_of_week)
    {
        case 0: if(!TradeSunday) return false; break;
        case 1: if(!TradeMonday) return false; break;
        case 2: if(!TradeTuesday) return false; break;
        case 3: if(!TradeWednesday) return false; break;
        case 4: if(!TradeThursday) return false; break;
        case 5: if(!TradeFriday) return false; break;
        case 6: if(!TradeSaturday) return false; break;
    }
    if(dailyPnL <= -DailyDrawdownLimit)
        return false;
    if(weeklyPnL <= -WeeklyDrawdownLimit)
        return false;
    return true;
}

//+------------------------------------------------------------------+
bool CanPlaceOrders()
{
    int buyPositions = 0;
    int sellPositions = 0;
    for(int i = PositionsTotal() - 1; i >= 0; i--)
    {
        if(!positionInfo.SelectByIndex(i))
            continue;
        if(positionInfo.Symbol() != _Symbol || positionInfo.Magic() != MagicNumber)
            continue;
        if(positionInfo.PositionType() == POSITION_TYPE_BUY)
            buyPositions++;
        else if(positionInfo.PositionType() == POSITION_TYPE_SELL)
            sellPositions++;
    }
    if(buyPositions > 0)
        return false;
    if(sellPositions > 0)
        return false;
    return true;
}

//+------------------------------------------------------------------+
double CalculateLotSize(double riskAmount, double stopLossPrice)
{
    double accountValue = UseEquityForRisk ? AccountInfoDouble(ACCOUNT_EQUITY) : AccountInfoDouble(ACCOUNT_BALANCE);
    double riskMoney = (RiskPercent > 0) ? (accountValue * RiskPercent / 100.0) : riskAmount;
    double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
    double tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
    if(tickValue == 0 || tickSize == 0)
        return 0.01;
    if(riskMoney <= 0)
        return 0.01;
    double lotSize = riskMoney / (stopLossPrice * tickValue / tickSize);
    double minLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
    double maxLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
    double lotStep = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
    lotSize = MathFloor(lotSize / lotStep) * lotStep;
    lotSize = MathMax(minLot, MathMin(maxLot, lotSize));
    return lotSize;
}

//+------------------------------------------------------------------+
void ManageTrailingStops()
{
    if(_Point <= 0.0)
        return;
    if(!Use_Trailing && !Use_Regime_Exits)
        return;

    double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
    double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
    long stopsLevel = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
    double minDist = (double)MathMax(stopsLevel, 1) * _Point;

    for(int i = PositionsTotal() - 1; i >= 0; i--)
    {
        if(!positionInfo.SelectByIndex(i))
            continue;
        if(positionInfo.Symbol() != _Symbol || positionInfo.Magic() != MagicNumber)
            continue;
        if(!PositionShouldApplyTrailing(positionInfo))
            continue;

        ulong ticket = positionInfo.Ticket();
        double openPrice = positionInfo.PriceOpen();
        double sl = positionInfo.StopLoss();
        double tp = positionInfo.TakeProfit();
        ENUM_POSITION_TYPE posType = positionInfo.PositionType();
        datetime openTime = (datetime)positionInfo.Time();

        if(MinTrailHoldSeconds > 0 && (TimeCurrent() - openTime) < MinTrailHoldSeconds)
            continue;

        double slDistPoints = 0.0;
        if(posType == POSITION_TYPE_BUY && sl > 0.0)
            slDistPoints = (openPrice - sl) / _Point;
        else if(posType == POSITION_TYPE_SELL && sl > 0.0)
            slDistPoints = (sl - openPrice) / _Point;
        if(slDistPoints <= 0.0)
            slDistPoints = StopLossPips;

        double profitPoints = 0.0;
        if(posType == POSITION_TYPE_BUY)
            profitPoints = (bid - openPrice) / _Point;
        else
            profitPoints = (openPrice - ask) / _Point;

        double profitR = (slDistPoints > 0.0) ? (profitPoints / slDistPoints) : 0.0;
        bool canStartTrail = false;
        if(Trail_Start_Mode == TRAIL_START_BY_R)
            canStartTrail = (profitR >= Trail_Start_R);
        else
            canStartTrail = (profitPoints >= (double)Trail_Start_Points);
        if(!canStartTrail)
            continue;

        double newSL = 0.0;
        if(Trail_Mode == TRAIL_ATR)
        {
            if(g_atrHandle == INVALID_HANDLE)
                continue;
            double atrBuf[1];
            // [V5] shift=1 (last CLOSED H1 bar), not shift=0 (still-forming bar) -
            // keeps the trailing distance steady through the hour instead of
            // shifting as the current bar's range grows tick by tick.
            if(CopyBuffer(g_atrHandle, 0, 1, 1, atrBuf) != 1)
                continue;
            double trailDist = atrBuf[0] * Trail_ATR_Mult;
            if(posType == POSITION_TYPE_BUY)
                newSL = NormalizeDouble(bid - trailDist, (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS));
            else
                newSL = NormalizeDouble(ask + trailDist, (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS));
        }
        else
        {
            if(posType == POSITION_TYPE_BUY)
                newSL = NormalizeDouble(bid - Trail_Points * _Point, (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS));
            else
                newSL = NormalizeDouble(ask + Trail_Points * _Point, (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS));
        }

        if(newSL <= 0.0)
            continue;

        bool valid = false;
        if(posType == POSITION_TYPE_BUY)
            valid = (newSL > sl || sl <= 0) && newSL < bid - minDist;
        else
            valid = (sl <= 0 || newSL < sl) && newSL > ask + minDist;
        if(!valid)
            continue;

        if(trade.PositionModify(ticket, newSL, tp))
            Print("V4 Trail #", ticket, " newSL=", newSL);
    }
}

//+------------------------------------------------------------------+
void ProcessPositions()
{
    for(int i = PositionsTotal() - 1; i >= 0; i--)
    {
        if(positionInfo.SelectByIndex(i))
        {
            if(positionInfo.Symbol() == _Symbol && positionInfo.Magic() == MagicNumber)
            {
                // SL/TP only
            }
        }
    }
}

//+------------------------------------------------------------------+
void ResetDailyTracking()
{
    dailyPnL = 0.0;
    lastDailyReset = TimeCurrent();
}

//+------------------------------------------------------------------+
void ResetDailyWeeklyTracking()
{
    MqlDateTime currentTime;
    TimeToStruct(TimeCurrent(), currentTime);
    lastDailyReset = StringToTime(StringFormat("%04d.%02d.%02d",
        currentTime.year, currentTime.mon, currentTime.day));
    int daysToMonday = (currentTime.day_of_week == 0) ? 6 : currentTime.day_of_week - 1;
    lastWeeklyReset = lastDailyReset - (daysToMonday * 86400);
    dailyPnL = 0.0;
    weeklyPnL = 0.0;
}

//+------------------------------------------------------------------+
void CreateChartObjects()
{
    if(ShowHighLowLines)
    {
        ObjectCreate(0, highLineName, OBJ_HLINE, 0, 0, refDayHigh);
        ObjectSetInteger(0, highLineName, OBJPROP_COLOR, PreviousDayHighColor);
        ObjectSetInteger(0, highLineName, OBJPROP_WIDTH, LineWidth);
        ObjectCreate(0, lowLineName, OBJ_HLINE, 0, 0, refDayLow);
        ObjectSetInteger(0, lowLineName, OBJPROP_COLOR, PreviousDayLowColor);
        ObjectSetInteger(0, lowLineName, OBJPROP_WIDTH, LineWidth);
    }
    ObjectCreate(0, stopLineName, OBJ_HLINE, 0, 0, 0);
    ObjectSetInteger(0, stopLineName, OBJPROP_COLOR, StopLevelColor);
    ObjectCreate(0, tpLineName, OBJ_HLINE, 0, 0, 0);
    ObjectSetInteger(0, tpLineName, OBJPROP_COLOR, TakeProfitColor);
}

//+------------------------------------------------------------------+
void UpdateChartObjects()
{
    if(ShowHighLowLines)
    {
        if(ObjectFind(0, highLineName) >= 0)
            ObjectSetDouble(0, highLineName, OBJPROP_PRICE, refDayHigh);
        if(ObjectFind(0, lowLineName) >= 0)
            ObjectSetDouble(0, lowLineName, OBJPROP_PRICE, refDayLow);
    }
    else
    {
        ObjectDelete(0, highLineName);
        ObjectDelete(0, lowLineName);
    }

    double currentStopLevel = 0;
    double currentTPLevel = 0;
    for(int i = PositionsTotal() - 1; i >= 0; i--)
    {
        if(positionInfo.SelectByIndex(i))
        {
            if(positionInfo.Symbol() == _Symbol && positionInfo.Magic() == MagicNumber)
            {
                currentStopLevel = positionInfo.StopLoss();
                currentTPLevel = positionInfo.TakeProfit();
                break;
            }
        }
    }
    if(currentStopLevel > 0)
        ObjectSetDouble(0, stopLineName, OBJPROP_PRICE, currentStopLevel);
    if(currentTPLevel > 0)
        ObjectSetDouble(0, tpLineName, OBJPROP_PRICE, currentTPLevel);
}

//+------------------------------------------------------------------+
void DeleteChartObjects()
{
    ObjectDelete(0, highLineName);
    ObjectDelete(0, lowLineName);
    ObjectDelete(0, stopLineName);
    ObjectDelete(0, tpLineName);
}

//+------------------------------------------------------------------+
void OnTradeTransaction(const MqlTradeTransaction &trans,
    const MqlTradeRequest &request,
    const MqlTradeResult &result)
{
    if(trans.type == TRADE_TRANSACTION_DEAL_ADD)
    {
        if(trans.deal_type == DEAL_TYPE_SELL || trans.deal_type == DEAL_TYPE_BUY)
        {
            double dealProfit = HistoryDealGetDouble(trans.deal, DEAL_PROFIT);
            if(dealProfit != 0)
            {
                dailyPnL += dealProfit;
                weeklyPnL += dealProfit;
            }
        }
    }
}