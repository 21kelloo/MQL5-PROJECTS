//+------------------------------------------------------------------+
//|                                                    VelocityX.mq5 |
//|                                  Copyright 2024, MetaQuotes Ltd. |
//|                                             https://www.mql5.com |
//+------------------------------------------------------------------+
#property copyright "Copyright 2024, MetaQuotes Ltd."
#property link      "https://www.mql5.com"
#property version   "1.00"
#property description "VELOCITYX EA - Places stop orders at liquidity areas"

#include <Trade\Trade.mqh>
#include <Trade\OrderInfo.mqh>
#include <Trade\SymbolInfo.mqh>

//--- Enums
enum ENUM_RISK_METHOD
{
    RISK_PERCENT,      // Percentage of balance
    RISK_FIXED_LOT,    // Fixed lot size
    RISK_FIXED_AMOUNT  // Fixed amount
};

//--- Input Parameters
input group "=== ENTRY MODEL SELECTION ==="
input bool UseSwingHighLow = true;        // Use Swing High/Low Entry Model
input bool UseLondonSession = true;       // Use London Session Entry Model

input group "=== SWING HIGH/LOW INDICATOR SETTINGS ==="
input int SwingHighLow_RightBar = 10;     // Right bar for swing detection
input int SwingHighLow_LeftBar = 10;      // Left bar for swing detection

input group "=== TRADE TIMEFRAME SETTINGS ==="
input ENUM_TIMEFRAMES TradingTimeframe = PERIOD_CURRENT; // Timeframe used for trade logic

input group "=== RISK MANAGEMENT ==="
input ENUM_RISK_METHOD RiskMethod = RISK_PERCENT;  // Risk Method
input double RiskPercent = 1.0;           // Risk per trade as % of balance
input double FixedLotSize = 0.1;          // Fixed lot size
input double FixedRiskAmount = 100.0;     // Fixed risk amount in account currency

input group "=== POSITION MANAGEMENT ==="
input int MaxOpenPositions = 2;           // Maximum open positions
input int TakeProfitPoints = 800;         // Take Profit in points
input int StopLossPoints = 800;           // Stop Loss in points
input int OrderExpirationHours = 23;      // Order expiration in hours
input int OrderPlacementDistance = 10;    // Distance from swing point in points (for scalping)
input int MinimumOrderDistance = 0;       // Minimum distance between pending orders in points (0=disabled)

input group "=== ATR STOP LOSS SETTINGS ==="
input bool UseATRStopLoss = false;        // Use ATR-based stop loss
input int ATRStopLossPeriod = 14;         // ATR period for stop loss
input double ATRStopLossMultiplier = 1.5; // ATR multiplier for stop loss
input double ATRStopLossMaxPips = 0.0;    // Maximum ATR stop loss in pips (0=disabled)

input group "=== TRAILING STOP SETTINGS ==="
input bool UseTrailingStop = true;        // Use trailing stop
input double TrailingStartPips = 50.0;    // Start trailing after X pips in favor
input double TrailingDistancePips = 30.0; // Trailing distance in pips

input group "=== ATR TRAILING STOP SETTINGS ==="
input bool UseATRTrailingStop = false;          // Use ATR-based trailing stop
input int ATRTrailingPeriod = 14;               // ATR period for trailing stop
input double ATRTrailingStartMultiplier = 1.0;  // ATR multiplier to start trailing
input double ATRTrailingDistanceMultiplier = 0.75; // ATR multiplier for trailing distance
input double ATRTrailingMinStartPips = 0.0;     // Minimum ATR trailing start in pips (0=disabled)
input double ATRTrailingMaxStartPips = 0.0;     // Maximum ATR trailing start in pips (0=disabled)
input double ATRTrailingMinDistancePips = 0.0;  // Minimum ATR trailing distance in pips (0=disabled)
input double ATRTrailingMaxDistancePips = 0.0;  // Maximum ATR trailing distance in pips (0=disabled)
input bool UseClosedBarATRTrailing = true;      // Use latest closed bar ATR for trailing

input group "=== ADX TRENDING FILTER ==="
input bool UseADXFilter = true;           // Use ADX trending filter
input int ADX_Period = 14;                // ADX period
input double MinADX_Level = 25.0;         // Minimum ADX level for trending market

input group "=== TRADING HOURS (GMT) ==="
input int TradingStartHour = 7;           // Trading start hour (GMT)
input int TradingStartMinute = 0;         // Trading start minute
input int TradingEndHour = 16;            // Trading end hour (GMT)
input int TradingEndMinute = 0;           // Trading end minute

input group "=== DAILY/WEEKLY DRAWDOWN LIMITS ==="
input bool UseDailyDrawdownLimit = true;  // Use daily drawdown limit
input double DailyDrawdownPercent = 5.0;  // Daily drawdown limit (%)
input double DailyDrawdownAmount = 1000.0; // Daily drawdown limit (amount)
input bool UseWeeklyDrawdownLimit = true; // Use weekly drawdown limit
input double WeeklyDrawdownPercent = 15.0; // Weekly drawdown limit (%)
input double WeeklyDrawdownAmount = 5000.0; // Weekly drawdown limit (amount)

input group "=== PROP FIRM COMPLIANCE ==="
input bool UseDailyTarget = true;         // Use daily profit target
input double DailyTargetPercent = 3.0;    // Daily profit target (%)
input double DailyTargetAmount = 500.0;   // Daily profit target (amount)
input bool UseOverallTarget = true;       // Use overall profit target
input double OverallTargetPercent = 20.0; // Overall profit target (%)
input double OverallTargetAmount = 10000.0; // Overall profit target (amount)

input group "=== TRADING DAYS ==="
input bool TradeMonday = true;            // Trade on Monday
input bool TradeTuesday = true;           // Trade on Tuesday
input bool TradeWednesday = true;         // Trade on Wednesday
input bool TradeThursday = true;          // Trade on Thursday
input bool TradeFriday = true;            // Trade on Friday

input group "=== EA IDENTIFICATION ==="
input int MagicNumber = 565656;                    // EA Magic Number (for tracking orders/positions)
input bool DebugMode = true;                       // Enable debug mode (shows trade recognition)

input group "=== VISUAL SETTINGS ==="
input color SwingHigh_LabelColor = clrLimeGreen;    // Swing High Label Color
input color SwingLow_LabelColor = clrRed;           // Swing Low Label Color
input color LondonSession_BoxColor = clrSkyBlue;    // London Session Box Color
input int LondonSession_BoxTransparency = 85;       // London Session Box Transparency (0-100)

input group "=== MODERN DASHBOARD ==="
input bool ShowDashboard = true;                   // Show Modern Dashboard
input ENUM_BASE_CORNER DashboardCorner = CORNER_LEFT_UPPER;  // Dashboard Corner Position
input int DashboardOffsetX = 30;                   // Dashboard X Offset
input int DashboardOffsetY = 50;                   // Dashboard Y Offset


//--- Global Variables
CTrade trade;
COrderInfo orderInfo;

// Session tracking
datetime lastLondonSessionStart = 0;
datetime lastLondonSessionEnd = 0;
double londonSessionHigh = 0.0;
double londonSessionLow = 0.0;
bool londonSessionActive = false;

// Swing high/low tracking
double lastSwingHigh = 0.0;
double lastSwingLow = 0.0;
datetime lastSwingHighTime = 0;
datetime lastSwingLowTime = 0;

// Daily/Weekly tracking
datetime lastDailyReset = 0;
datetime lastWeeklyReset = 0;
double dailyProfit = 0.0;
double weeklyProfit = 0.0;
double dailyBalance = 0.0;
double weeklyBalance = 0.0;

// Position tracking
int totalOpenPositions = 0;
int totalPendingOrders = 0;

// ADX trending filter
double adxHandle = INVALID_HANDLE;
int atrHandle = INVALID_HANDLE;
int atrTrailingHandle = INVALID_HANDLE;

// Visual objects
long londonSessionBox = 0;
long swingHighLabel = 0;
long swingLowLabel = 0;

// Modern Dashboard variables
datetime lastDashboardUpdate = 0;
int sessionTrades = 0;
int sessionWins = 0;
int sessionLosses = 0;
double sessionProfit = 0.0;
double sessionStartBalance = 0.0;

// Trade tracking variables
ulong lastProcessedDeal = 0;

//+------------------------------------------------------------------+
//| Helper function to get day of month from datetime               |
//+------------------------------------------------------------------+
int GetDayOfMonth(datetime time)
{
    MqlDateTime dt;
    TimeToStruct(time, dt);
    return dt.day;
}

//+------------------------------------------------------------------+
//| Helper function to get day of week from datetime                |
//+------------------------------------------------------------------+
int GetDayOfWeek(datetime time)
{
    MqlDateTime dt;
    TimeToStruct(time, dt);
    return dt.day_of_week;
}

//+------------------------------------------------------------------+
//| Helper function to get start of day from datetime               |
//+------------------------------------------------------------------+
datetime GetStartOfDay(datetime time)
{
    MqlDateTime dt;
    TimeToStruct(time, dt);
    dt.hour = 0;
    dt.min = 0;
    dt.sec = 0;
    return StructToTime(dt);
}

//+------------------------------------------------------------------+
//| Helper function to get start of trading week from datetime      |
//+------------------------------------------------------------------+
datetime GetStartOfWeek(datetime time)
{
    datetime dayStart = GetStartOfDay(time);
    int dayOfWeek = GetDayOfWeek(time);
    int daysSinceMonday = (dayOfWeek + 6) % 7;
    return dayStart - (daysSinceMonday * 86400);
}

//+------------------------------------------------------------------+
//| Get timeframe used for signal/trade logic                       |
//+------------------------------------------------------------------+
ENUM_TIMEFRAMES GetTradingTimeframe()
{
    if(TradingTimeframe == PERIOD_CURRENT)
        return (ENUM_TIMEFRAMES)_Period;
        
    return TradingTimeframe;
}

//+------------------------------------------------------------------+
//| Convert color to ARGB with transparency                          |
//+------------------------------------------------------------------+
uint ColorToARGB(color clrColor, int transparency)
{
    int alpha = 255 - transparency;
    return (uint)((alpha << 24) | (clrColor));
}

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
{
    ENUM_TIMEFRAMES tradingTimeframe = GetTradingTimeframe();
    string stopLossMode = UseATRStopLoss ? StringFormat("ATR x %.2f (Period %d%s)",
                                                        ATRStopLossMultiplier,
                                                        ATRStopLossPeriod,
                                                        (ATRStopLossMaxPips > 0 ? StringFormat(", Max %.1f pips", ATRStopLossMaxPips) : ""))
                                         : StringFormat("Fixed Points (%d)", StopLossPoints);
    string trailingMode = UseATRTrailingStop ? StringFormat("ATR Start x %.2f | Distance x %.2f | Period %d | Closed Bar %s",
                                                            ATRTrailingStartMultiplier, ATRTrailingDistanceMultiplier,
                                                            ATRTrailingPeriod, (UseClosedBarATRTrailing ? "Yes" : "No"))
                                             : StringFormat("Fixed Start %.1f pips | Distance %.1f pips",
                                                            TrailingStartPips, TrailingDistancePips);
    
    Print("╔════════════════════════════════════════════════════════════╗");
    Print("║      VELOCITYX1.1 - INITIALIZED              ║");
    Print("╠════════════════════════════════════════════════════════════╣");
    Print("║  Magic Number: ", MagicNumber, " (6 digits - TRACKING ENABLED)");
    Print("║  Debug Mode: ", (DebugMode ? "ENABLED ✓" : "DISABLED"));
    Print("╠════════════════════════════════════════════════════════════╣");
    Print("║  Entry Models: Swing=", UseSwingHighLow, " | London=", UseLondonSession);
    Print("║  Risk Method: ", EnumToString(RiskMethod));
    Print("║  Max Positions: ", MaxOpenPositions);
    Print("║  TP: ", TakeProfitPoints, " pts | SL: ", StopLossPoints, " pts");
    Print("║  Stop Loss Mode: ", stopLossMode);
    Print("║  Order Placement: ", OrderPlacementDistance, " pts from swing");
    Print("║  Min Order Distance: ", MinimumOrderDistance, " pts ", (MinimumOrderDistance <= 0 ? "(DISABLED)" : "(ENABLED)"));
    Print("║  Trailing Stop: ", (UseTrailingStop ? "Enabled" : "Disabled"), " | Mode: ", trailingMode);
    Print("║  ADX Filter: ", (UseADXFilter ? "Enabled" : "Disabled"), " | Min Level: ", MinADX_Level);
    Print("║  Trade Timeframe: ", EnumToString(tradingTimeframe), (TradingTimeframe == PERIOD_CURRENT ? " (Chart)" : " (Selected)"));
    Print("║  Trading Hours: ", TradingStartHour, ":", TradingStartMinute, " - ", TradingEndHour, ":", TradingEndMinute, " GMT");
    Print("║  Swing Detection: Left=", SwingHighLow_LeftBar, " | Right=", SwingHighLow_RightBar);
    Print("╚════════════════════════════════════════════════════════════╝");
    
    // Initialize trade object
    trade.SetExpertMagicNumber(MagicNumber);
    trade.SetDeviationInPoints(10);
    trade.SetTypeFilling(ORDER_FILLING_FOK);
    
    if(DebugMode)
        Print("[DEBUG] Trade object initialized with Magic Number: ", MagicNumber);
    
    // Initialize ATR indicator for ATR-based stop loss
    if(UseATRStopLoss)
    {
        atrHandle = iATR(_Symbol, tradingTimeframe, ATRStopLossPeriod);
        if(atrHandle == INVALID_HANDLE)
        {
            Print("Failed to create ATR indicator handle");
            return(INIT_FAILED);
        }
        Print("ATR stop loss initialized successfully on ", EnumToString(tradingTimeframe));
    }
    
    if(UseATRTrailingStop)
    {
        atrTrailingHandle = iATR(_Symbol, tradingTimeframe, ATRTrailingPeriod);
        if(atrTrailingHandle == INVALID_HANDLE)
        {
            Print("Failed to create ATR trailing indicator handle");
            return(INIT_FAILED);
        }
        Print("ATR trailing stop initialized successfully on ", EnumToString(tradingTimeframe));
    }
    
    // Initialize ADX indicator
    if(UseADXFilter)
    {
        adxHandle = iADX(_Symbol, tradingTimeframe, ADX_Period);
        if(adxHandle == INVALID_HANDLE)
        {
            Print("Failed to create ADX indicator handle");
            return(INIT_FAILED);
        }
        Print("ADX indicator initialized successfully on ", EnumToString(tradingTimeframe));
    }
    
    // Initialize daily/weekly tracking
    ResetDailyWeeklyTracking();
    
    // Initialize trade history tracking
    InitializeTradeHistory();
    
    // Check if we can trade today
    if(!CanTradeToday())
    {
        Print("Trading not allowed today");
        return(INIT_SUCCEEDED);
    }
    
    Print("EA initialized successfully");
    return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
    // Clean up visual objects
    if(londonSessionBox != 0) ObjectDelete(0, "LondonSessionBox");
    if(swingHighLabel != 0) ObjectDelete(0, "SwingHighLabel");
    if(swingLowLabel != 0) ObjectDelete(0, "SwingLowLabel");
    
    // Clean up modern dashboard
    CleanupModernDashboard();
    
    // Release ADX indicator handle
    if(adxHandle != INVALID_HANDLE)
        IndicatorRelease(adxHandle);
    
    // Release ATR indicator handle
    if(atrHandle != INVALID_HANDLE)
        IndicatorRelease(atrHandle);
    
    // Release ATR trailing indicator handle
    if(atrTrailingHandle != INVALID_HANDLE)
        IndicatorRelease(atrTrailingHandle);
    
    Print("VELOCITYX EA Deinitialized. Reason: ", reason);
}

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick()
{
    // Check if we can trade today
    if(!CanTradeToday())
        return;
    
    // Reset daily/weekly baselines when a new day or week starts
    ResetDailyWeeklyTracking();
    
    // Update daily/weekly tracking
    UpdateDailyWeeklyTracking();
    
    // Check drawdown limits
    if(CheckDrawdownLimits())
        return;
    
    // Check profit targets
    if(CheckProfitTargets())
        return;
    
    // Update position counts
    UpdatePositionCounts();
    
    // Apply trailing stop to existing positions (if enabled)
    if(UseTrailingStop)
        ApplyTrailingStop();
    
    // Clean up expired orders
    CleanupExpiredOrders();
    
    // Check if we can open new positions
    if(totalOpenPositions >= MaxOpenPositions)
        return;
    
    // Check trading hours
    if(!IsWithinTradingHours())
        return;
    
    // Check if market is trending before placing any orders
    static datetime lastADXWarning = 0;
    if(UseADXFilter && !IsMarketTrending())
    {
        // Only print warning once per hour to avoid log spam
        if(DebugMode && TimeCurrent() - lastADXWarning > 3600)
        {
            Print("⚠️ [ADX FILTER] Market choppy - EA waiting for trending conditions to place orders");
            lastADXWarning = TimeCurrent();
        }
        return;
    }
    
    // Process entry models only if market is trending (or ADX filter disabled)
    if(UseSwingHighLow)
        ProcessSwingHighLowEntry();
    
    if(UseLondonSession)
        ProcessLondonSessionEntry();
    
    // Update and display modern dashboard
    if(ShowDashboard)
        UpdateModernDashboard();
}

//+------------------------------------------------------------------+
//| Trade event handler - monitors when orders are executed         |
//+------------------------------------------------------------------+
void OnTrade()
{
    // Track closed trades for statistics
    TrackClosedTrades();
    
    // Check all recent positions to see if any were just opened from stop orders
    for(int i = 0; i < PositionsTotal(); i++)
    {
        if(PositionSelectByTicket(PositionGetTicket(i)))
        {
            if(PositionGetString(POSITION_SYMBOL) == _Symbol)
            {
                // Only process positions opened by this EA (check magic number)
                if(PositionGetInteger(POSITION_MAGIC) == MagicNumber)
                {
                    // Check if this position was just opened (within last few seconds)
                    datetime positionTime = (datetime)PositionGetInteger(POSITION_TIME);
                    if(TimeCurrent() - positionTime <= 5) // Position opened within last 5 seconds
                    {
                        ulong ticket = PositionGetTicket(i);
                        ENUM_POSITION_TYPE posType = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
                        double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
                        double lotSize = PositionGetDouble(POSITION_VOLUME);
                        
                        // Position opened - EA recognizes it
                        Print("✅ Position #", ticket, " RECOGNIZED & TRACKED | Type: ", EnumToString(posType), 
                              " | Price: ", openPrice, " | Lot: ", lotSize, " | Magic: ", MagicNumber, " ✓");
                        
                        if(DebugMode)
                        {
                            Print("╔════════════════════════════════════════════════════════════╗");
                            Print("║  🎯 EA RECOGNIZED NEW POSITION OPENED FROM STOP ORDER      ║");
                            Print("╠════════════════════════════════════════════════════════════╣");
                            Print("║  Ticket: #", ticket);
                            Print("║  Type: ", EnumToString(posType));
                            Print("║  Open Price: ", openPrice);
                            Print("║  Lot Size: ", lotSize);
                            Print("║  Magic Number: ", MagicNumber, " ✓ MATCHED");
                            Print("║  Time Opened: ", TimeToString(positionTime));
                            Print("║  Status: Trailing stop will be applied automatically");
                            Print("╚════════════════════════════════════════════════════════════╝");
                        }
                    }
                }
                else if(DebugMode && TimeCurrent() - (datetime)PositionGetInteger(POSITION_TIME) <= 5)
                {
                    // Position opened but not by this EA
                    Print("⚠️ [DEBUG] Position #", PositionGetTicket(i), " detected but Magic Number mismatch (", 
                          PositionGetInteger(POSITION_MAGIC), " ≠ ", MagicNumber, ") - Ignoring");
                }
            }
        }
    }
}

//+------------------------------------------------------------------+
//| Check if trading is allowed today                               |
//+------------------------------------------------------------------+
bool CanTradeToday()
{
    MqlDateTime dt;
    TimeToStruct(TimeCurrent(), dt);
    
    switch(dt.day_of_week)
    {
        case 1: return TradeMonday;
        case 2: return TradeTuesday;
        case 3: return TradeWednesday;
        case 4: return TradeThursday;
        case 5: return TradeFriday;
        default: return false;
    }
}

//+------------------------------------------------------------------+
//| Check if current time is within trading hours (GMT)            |
//+------------------------------------------------------------------+
bool IsWithinTradingHours()
{
    MqlDateTime dt;
    TimeToStruct(TimeGMT(), dt);
    
    int currentMinutes = dt.hour * 60 + dt.min;
    int startMinutes = TradingStartHour * 60 + TradingStartMinute;
    int endMinutes = TradingEndHour * 60 + TradingEndMinute;
    
    // Handle overnight sessions (e.g., 22:00 to 06:00)
    if(startMinutes > endMinutes)
    {
        return (currentMinutes >= startMinutes || currentMinutes <= endMinutes);
    }
    else
    {
        return (currentMinutes >= startMinutes && currentMinutes <= endMinutes);
    }
}

//+------------------------------------------------------------------+
//| Check if market is trending using ADX                          |
//+------------------------------------------------------------------+
bool IsMarketTrending()
{
    static bool lastTrendingState = false;
    static datetime lastStateChange = 0;
    
    if(!UseADXFilter)
        return true; // If ADX filter is disabled, always consider market as trending
    
    if(adxHandle == INVALID_HANDLE)
    {
        Print("❌ ADX indicator handle is invalid - Cannot check trend");
        return false;
    }
    
    double adxBuffer[1];
    if(CopyBuffer(adxHandle, 0, 0, 1, adxBuffer) <= 0)
    {
        Print("❌ Failed to get ADX data");
        return false;
    }
    
    double currentADX = adxBuffer[0];
    bool isTrending = (currentADX >= MinADX_Level);
    
    // Only print when state changes to avoid log spam
    if(isTrending != lastTrendingState)
    {
        lastTrendingState = isTrending;
        lastStateChange = TimeCurrent();
        
        if(isTrending)
        {
            Print("✅ [ADX FILTER] Market NOW TRENDING | ADX: ", DoubleToString(currentADX, 2), 
                  " >= ", MinADX_Level, " | Orders ALLOWED");
        }
        else
        {
            Print("⚠️ [ADX FILTER] Market NOW CHOPPY | ADX: ", DoubleToString(currentADX, 2), 
                  " < ", MinADX_Level, " | Orders BLOCKED - Waiting for trend");
        }
    }
    
    return isTrending;
}

//+------------------------------------------------------------------+
//| Process Swing High/Low Entry Model                              |
//+------------------------------------------------------------------+
void ProcessSwingHighLowEntry()
{
    // Detect swing highs and lows using proper pivot logic
    DetectSwingHighs();
    DetectSwingLows();
}

//+------------------------------------------------------------------+
//| Detect Swing Highs using Left/Right Bar Logic                  |
//+------------------------------------------------------------------+
void DetectSwingHighs()
{
    int leftBars = SwingHighLow_LeftBar;
    int rightBars = SwingHighLow_RightBar;
    
    // We need to check the pivot bar (leftBars bars ago)
    int pivotBar = leftBars;
    
    // Make sure we have enough bars
    if(Bars(_Symbol, GetTradingTimeframe()) < leftBars + rightBars + 1)
        return;
    
    // Get the high of the potential pivot bar
    double pivotHigh = iHigh(_Symbol, GetTradingTimeframe(), pivotBar);
    bool isSwingHigh = true;
    
    // Check left side - all bars to the left should have lower highs
    for(int i = pivotBar + 1; i <= pivotBar + leftBars; i++)
    {
        double leftHigh = iHigh(_Symbol, GetTradingTimeframe(), i);
        if(leftHigh >= pivotHigh)
        {
            isSwingHigh = false;
            break;
        }
    }
    
    // Check right side - all bars to the right should have lower highs
    if(isSwingHigh)
    {
        for(int i = pivotBar - 1; i >= pivotBar - rightBars; i--)
        {
            double rightHigh = iHigh(_Symbol, GetTradingTimeframe(), i);
            if(rightHigh >= pivotHigh)
            {
                isSwingHigh = false;
                break;
            }
        }
    }
    
    // If we found a valid swing high and it's different from the last one
    if(isSwingHigh && pivotHigh != lastSwingHigh)
    {
        lastSwingHigh = pivotHigh;
        lastSwingHighTime = iTime(_Symbol, GetTradingTimeframe(), pivotBar);
        
        // Update visual label
        UpdateSwingHighLabel(pivotHigh);
        
        // Calculate order price
        double orderPrice = pivotHigh + _Point * OrderPlacementDistance;
        
        // Check if we can place order (check distance from other pending orders)
        if(CanPlaceOrder(orderPrice, ORDER_TYPE_BUY_STOP))
        {
            PlaceBuyStopOrder(orderPrice, "Swing High Entry");
            Print("New Swing High detected: ", pivotHigh, " at bar ", pivotBar, " (", TimeToString(lastSwingHighTime), ")");
        }
        else
        {
            Print("Swing High detected but order too close to existing orders. Price: ", orderPrice);
        }
    }
}

//+------------------------------------------------------------------+
//| Detect Swing Lows using Left/Right Bar Logic                   |
//+------------------------------------------------------------------+
void DetectSwingLows()
{
    int leftBars = SwingHighLow_LeftBar;
    int rightBars = SwingHighLow_RightBar;
    
    // We need to check the pivot bar (leftBars bars ago)
    int pivotBar = leftBars;
    
    // Make sure we have enough bars
    if(Bars(_Symbol, GetTradingTimeframe()) < leftBars + rightBars + 1)
        return;
    
    // Get the low of the potential pivot bar
    double pivotLow = iLow(_Symbol, GetTradingTimeframe(), pivotBar);
    bool isSwingLow = true;
    
    // Check left side - all bars to the left should have higher lows
    for(int i = pivotBar + 1; i <= pivotBar + leftBars; i++)
    {
        double leftLow = iLow(_Symbol, GetTradingTimeframe(), i);
        if(leftLow <= pivotLow)
        {
            isSwingLow = false;
            break;
        }
    }
    
    // Check right side - all bars to the right should have higher lows
    if(isSwingLow)
    {
        for(int i = pivotBar - 1; i >= pivotBar - rightBars; i--)
        {
            double rightLow = iLow(_Symbol, GetTradingTimeframe(), i);
            if(rightLow <= pivotLow)
            {
                isSwingLow = false;
                break;
            }
        }
    }
    
    // If we found a valid swing low and it's different from the last one
    if(isSwingLow && pivotLow != lastSwingLow)
    {
        lastSwingLow = pivotLow;
        lastSwingLowTime = iTime(_Symbol, GetTradingTimeframe(), pivotBar);
        
        // Update visual label
        UpdateSwingLowLabel(pivotLow);
        
        // Calculate order price
        double orderPrice = pivotLow - _Point * OrderPlacementDistance;
        
        // Check if we can place order (check distance from other pending orders)
        if(CanPlaceOrder(orderPrice, ORDER_TYPE_SELL_STOP))
        {
            PlaceSellStopOrder(orderPrice, "Swing Low Entry");
            Print("New Swing Low detected: ", pivotLow, " at bar ", pivotBar, " (", TimeToString(lastSwingLowTime), ")");
        }
        else
        {
            Print("Swing Low detected but order too close to existing orders. Price: ", orderPrice);
        }
    }
}

//+------------------------------------------------------------------+
//| Process London Session Entry Model                               |
//+------------------------------------------------------------------+
void ProcessLondonSessionEntry()
{
    MqlDateTime dt;
    TimeToStruct(TimeCurrent(), dt);
    
    // London session: 07:00-16:00 GMT
    int currentHour = dt.hour;
    bool isLondonSession = (currentHour >= 7 && currentHour < 16);
    
    if(isLondonSession)
    {
        // New London session started
        if(lastLondonSessionStart == 0 || GetDayOfMonth(lastLondonSessionStart) != GetDayOfMonth(TimeCurrent()))
        {
            lastLondonSessionStart = TimeCurrent();
            londonSessionHigh = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
            londonSessionLow = SymbolInfoDouble(_Symbol, SYMBOL_BID);
            londonSessionActive = true;
            
            Print("New London session started. High: ", londonSessionHigh, " Low: ", londonSessionLow);
            
            // Create London session box
            CreateLondonSessionBox();
        }
        else
        {
            // Update session high/low
            double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
            double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
            
            if(ask > londonSessionHigh)
                londonSessionHigh = ask;
            if(bid < londonSessionLow)
                londonSessionLow = bid;
                
            // Update the box
            UpdateLondonSessionBox();
        }
    }
    else if(lastLondonSessionStart != 0 && GetDayOfMonth(lastLondonSessionStart) == GetDayOfMonth(TimeCurrent()))
    {
        // London session ended, place orders
        if(GetDayOfMonth(lastLondonSessionEnd) != GetDayOfMonth(TimeCurrent()))
        {
            lastLondonSessionEnd = TimeCurrent();
            londonSessionActive = false;
            
            // Calculate order prices
            double buyOrderPrice = londonSessionHigh + _Point * OrderPlacementDistance;
            double sellOrderPrice = londonSessionLow - _Point * OrderPlacementDistance;
            
            // Place buy stop above London session high (if allowed)
            if(CanPlaceOrder(buyOrderPrice, ORDER_TYPE_BUY_STOP))
            {
                PlaceBuyStopOrder(buyOrderPrice, "London Session High");
            }
            else
            {
                Print("London Buy order too close to existing orders. Price: ", buyOrderPrice);
            }
            
            // Place sell stop below London session low (if allowed)
            if(CanPlaceOrder(sellOrderPrice, ORDER_TYPE_SELL_STOP))
            {
                PlaceSellStopOrder(sellOrderPrice, "London Session Low");
            }
            else
            {
                Print("London Sell order too close to existing orders. Price: ", sellOrderPrice);
            }
            
            Print("London session ended. Order attempts at High: ", buyOrderPrice, " Low: ", sellOrderPrice);
        }
    }
}

//+------------------------------------------------------------------+
//| Create London Session Box                                        |
//+------------------------------------------------------------------+
void CreateLondonSessionBox()
{
    if(londonSessionBox != 0) ObjectDelete(0, "LondonSessionBox");
    
    londonSessionBox = ObjectCreate(0, "LondonSessionBox", OBJ_RECTANGLE, 0, 
                                   lastLondonSessionStart, londonSessionHigh, 
                                   TimeCurrent(), londonSessionLow);
    
    if(londonSessionBox)
    {
        ObjectSetInteger(0, "LondonSessionBox", OBJPROP_COLOR, LondonSession_BoxColor);
        ObjectSetInteger(0, "LondonSessionBox", OBJPROP_FILL, true);
        ObjectSetInteger(0, "LondonSessionBox", OBJPROP_BACK, true);
        ObjectSetInteger(0, "LondonSessionBox", OBJPROP_SELECTABLE, false);
        ObjectSetInteger(0, "LondonSessionBox", OBJPROP_HIDDEN, true);
        
        // Set transparency
        int transparency = MathMax(0, MathMin(100, LondonSession_BoxTransparency));
        ObjectSetInteger(0, "LondonSessionBox", OBJPROP_BGCOLOR, 
                        ColorToARGB(LondonSession_BoxColor, transparency));
    }
}

//+------------------------------------------------------------------+
//| Update London Session Box                                        |
//+------------------------------------------------------------------+
void UpdateLondonSessionBox()
{
    if(londonSessionBox != 0)
    {
        // For rectangle objects, we need to recreate them to update positions
        // This is a limitation of MQL5 rectangle objects
        CreateLondonSessionBox();
    }
}

//+------------------------------------------------------------------+
//| Update Swing High Label                                          |
//+------------------------------------------------------------------+
void UpdateSwingHighLabel(double price)
{
    if(swingHighLabel != 0) ObjectDelete(0, "SwingHighLabel");
    
    swingHighLabel = ObjectCreate(0, "SwingHighLabel", OBJ_TEXT, 0, 
                                 TimeCurrent(), price + _Point * 20);
    
    if(swingHighLabel)
    {
        ObjectSetString(0, "SwingHighLabel", OBJPROP_TEXT, "HIGH: " + DoubleToString(price, _Digits));
        ObjectSetInteger(0, "SwingHighLabel", OBJPROP_COLOR, SwingHigh_LabelColor);
        ObjectSetInteger(0, "SwingHighLabel", OBJPROP_FONTSIZE, 8);
        ObjectSetString(0, "SwingHighLabel", OBJPROP_FONT, "Arial Bold");
        ObjectSetInteger(0, "SwingHighLabel", OBJPROP_ANCHOR, ANCHOR_BOTTOM);
        ObjectSetInteger(0, "SwingHighLabel", OBJPROP_SELECTABLE, false);
        ObjectSetInteger(0, "SwingHighLabel", OBJPROP_HIDDEN, true);
    }
}

//+------------------------------------------------------------------+
//| Update Swing Low Label                                           |
//+------------------------------------------------------------------+
void UpdateSwingLowLabel(double price)
{
    if(swingLowLabel != 0) ObjectDelete(0, "SwingLowLabel");
    
    swingLowLabel = ObjectCreate(0, "SwingLowLabel", OBJ_TEXT, 0, 
                                TimeCurrent(), price - _Point * 20);
    
    if(swingLowLabel)
    {
        ObjectSetString(0, "SwingLowLabel", OBJPROP_TEXT, "LOW: " + DoubleToString(price, _Digits));
        ObjectSetInteger(0, "SwingLowLabel", OBJPROP_COLOR, SwingLow_LabelColor);
        ObjectSetInteger(0, "SwingLowLabel", OBJPROP_FONTSIZE, 8);
        ObjectSetString(0, "SwingLowLabel", OBJPROP_FONT, "Arial Bold");
        ObjectSetInteger(0, "SwingLowLabel", OBJPROP_ANCHOR, ANCHOR_TOP);
        ObjectSetInteger(0, "SwingLowLabel", OBJPROP_SELECTABLE, false);
        ObjectSetInteger(0, "SwingLowLabel", OBJPROP_HIDDEN, true);
    }
}

//+------------------------------------------------------------------+
//| Check if order can be placed (minimum distance validation)      |
//+------------------------------------------------------------------+
bool CanPlaceOrder(double newOrderPrice, ENUM_ORDER_TYPE orderType)
{
    // If minimum distance is 0, skip validation (allow all orders)
    if(MinimumOrderDistance <= 0)
        return true;
    
    // Loop through all pending orders to check distance
    for(int i = 0; i < OrdersTotal(); i++)
    {
        if(OrderSelect(OrderGetTicket(i)))
        {
            if(OrderGetString(ORDER_SYMBOL) == _Symbol)
            {
                // Check if order belongs to this EA (magic number)
                if(OrderGetInteger(ORDER_MAGIC) == MagicNumber)
                {
                    double existingOrderPrice = OrderGetDouble(ORDER_PRICE_OPEN);
                    ENUM_ORDER_TYPE existingOrderType = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
                    
                    // Calculate distance in points
                    double distanceInPoints = MathAbs(newOrderPrice - existingOrderPrice) / _Point;
                    
                    // Check if orders are too close
                    if(distanceInPoints < MinimumOrderDistance)
                    {
                        Print("Order rejected: Too close to existing order. Distance: ", (int)distanceInPoints, 
                              " points (Minimum required: ", MinimumOrderDistance, " points)");
                        Print("Existing order price: ", existingOrderPrice, " | New order price: ", newOrderPrice);
                        
                        // Determine which order should be kept based on order type
                        // For BUY_STOP: keep the one at lower price (more conservative entry)
                        // For SELL_STOP: keep the one at higher price (more conservative entry)
                        
                        if(orderType == ORDER_TYPE_BUY_STOP && existingOrderType == ORDER_TYPE_BUY_STOP)
                        {
                            // Keep lower price (existing is better if it's lower)
                            if(existingOrderPrice < newOrderPrice)
                            {
                                Print("Keeping existing BUY_STOP at lower price: ", existingOrderPrice);
                                return false; // Don't place new order
                            }
                            else
                            {
                                // Delete existing order and place new one at lower price
                                Print("Deleting existing BUY_STOP at higher price, will place new at: ", newOrderPrice);
                                trade.OrderDelete(OrderGetTicket(i));
                                return true; // Place new order
                            }
                        }
                        else if(orderType == ORDER_TYPE_SELL_STOP && existingOrderType == ORDER_TYPE_SELL_STOP)
                        {
                            // Keep higher price (existing is better if it's higher)
                            if(existingOrderPrice > newOrderPrice)
                            {
                                Print("Keeping existing SELL_STOP at higher price: ", existingOrderPrice);
                                return false; // Don't place new order
                            }
                            else
                            {
                                // Delete existing order and place new one at higher price
                                Print("Deleting existing SELL_STOP at lower price, will place new at: ", newOrderPrice);
                                trade.OrderDelete(OrderGetTicket(i));
                                return true; // Place new order
                            }
                        }
                        else
                        {
                            // Different order types too close - reject new order
                            return false;
                        }
                    }
                }
            }
        }
    }
    
    // No conflicts found, order can be placed
    return true;
}

//+------------------------------------------------------------------+
//| Get current ATR value for stop-loss calculations                |
//+------------------------------------------------------------------+
double GetCurrentATRValue()
{
    if(!UseATRStopLoss)
        return 0.0;
    
    if(atrHandle == INVALID_HANDLE)
    {
        Print("❌ ATR indicator handle is invalid - Cannot calculate ATR stop loss");
        return 0.0;
    }
    
    double atrBuffer[1];
    if(CopyBuffer(atrHandle, 0, 0, 1, atrBuffer) <= 0)
    {
        Print("❌ Failed to get ATR data");
        return 0.0;
    }
    
    return atrBuffer[0];
}

//+------------------------------------------------------------------+
//| Get ATR value from a specific handle and shift                  |
//+------------------------------------------------------------------+
double GetATRValueFromHandle(int handle, int shift, string context)
{
    if(handle == INVALID_HANDLE)
    {
        Print("❌ ", context, " ATR indicator handle is invalid");
        return 0.0;
    }
    
    double atrBuffer[1];
    if(CopyBuffer(handle, 0, shift, 1, atrBuffer) <= 0)
    {
        Print("❌ Failed to get ", context, " ATR data");
        return 0.0;
    }
    
    return atrBuffer[0];
}

//+------------------------------------------------------------------+
//| Apply min/max caps to an ATR-derived distance                   |
//+------------------------------------------------------------------+
double ApplyATRPipCaps(double distance, double minPips, double maxPips)
{
    double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
    
    if(minPips > 0)
        distance = MathMax(distance, minPips * point);
    
    if(maxPips > 0)
        distance = MathMin(distance, maxPips * point);
    
    return distance;
}

//+------------------------------------------------------------------+
//| Get trailing start distance based on configured mode            |
//+------------------------------------------------------------------+
double GetTrailingStartDistance()
{
    double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
    
    if(!UseATRTrailingStop)
        return TrailingStartPips * point;
    
    int shift = UseClosedBarATRTrailing ? 1 : 0;
    double atrValue = GetATRValueFromHandle(atrTrailingHandle, shift, "trailing start");
    if(atrValue <= 0)
        return 0.0;
    
    return ApplyATRPipCaps(atrValue * ATRTrailingStartMultiplier,
                           ATRTrailingMinStartPips,
                           ATRTrailingMaxStartPips);
}

//+------------------------------------------------------------------+
//| Get trailing stop distance based on configured mode             |
//+------------------------------------------------------------------+
double GetTrailingDistance()
{
    double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
    
    if(!UseATRTrailingStop)
        return TrailingDistancePips * point;
    
    int shift = UseClosedBarATRTrailing ? 1 : 0;
    double atrValue = GetATRValueFromHandle(atrTrailingHandle, shift, "trailing stop");
    if(atrValue <= 0)
        return 0.0;
    
    return ApplyATRPipCaps(atrValue * ATRTrailingDistanceMultiplier,
                           ATRTrailingMinDistancePips,
                           ATRTrailingMaxDistancePips);
}

//+------------------------------------------------------------------+
//| Calculate stop loss price using configured stop-loss mode       |
//+------------------------------------------------------------------+
bool CalculateStopLossPrice(double entryPrice, ENUM_ORDER_TYPE orderType, double &stopLoss)
{
    double stopDistance = StopLossPoints * _Point;
    
    if(UseATRStopLoss)
    {
        double atrValue = GetCurrentATRValue();
        if(atrValue <= 0)
            return false;
        
        stopDistance = atrValue * ATRStopLossMultiplier;
        
        if(ATRStopLossMaxPips > 0)
            stopDistance = MathMin(stopDistance, ATRStopLossMaxPips * _Point);
    }
    
    if(stopDistance <= 0)
        return false;
    
    if(orderType == ORDER_TYPE_BUY_STOP)
        stopLoss = entryPrice - stopDistance;
    else if(orderType == ORDER_TYPE_SELL_STOP)
        stopLoss = entryPrice + stopDistance;
    else
        return false;
    
    stopLoss = NormalizeDouble(stopLoss, _Digits);
    return true;
}

//+------------------------------------------------------------------+
//| Place Buy Stop Order                                            |
//+------------------------------------------------------------------+
void PlaceBuyStopOrder(double price, string comment)
{
    if(totalPendingOrders >= MaxOpenPositions)
        return;
    
    double stopLoss = 0.0;
    if(!CalculateStopLossPrice(price, ORDER_TYPE_BUY_STOP, stopLoss))
    {
        Print("❌ FAILED to calculate Buy Stop stop loss");
        return;
    }
    
    double takeProfit = price + TakeProfitPoints * _Point;
    
    double lotSize = CalculateLotSize(price, stopLoss);
    if(lotSize <= 0)
        return;
    
    datetime expiration = TimeCurrent() + OrderExpirationHours * 3600;
    
    if(trade.BuyStop(lotSize, price, _Symbol, stopLoss, takeProfit, ORDER_TIME_SPECIFIED, expiration, comment))
    {
        ulong orderTicket = trade.ResultOrder();
        Print("✅ BUY STOP ORDER PLACED | Ticket: #", orderTicket, " | Price: ", price, " | SL: ", stopLoss, " | TP: ", takeProfit, " | Lot: ", lotSize, " | Magic: ", MagicNumber);
        if(DebugMode)
            Print("[DEBUG] Order Comment: ", comment, " | Expiration: ", TimeToString(expiration));
        totalPendingOrders++;
    }
    else
    {
        Print("❌ FAILED to place Buy Stop order: ", trade.ResultRetcodeDescription());
    }
}

//+------------------------------------------------------------------+
//| Place Sell Stop Order                                           |
//+------------------------------------------------------------------+
void PlaceSellStopOrder(double price, string comment)
{
    if(totalPendingOrders >= MaxOpenPositions)
        return;
    
    double stopLoss = 0.0;
    if(!CalculateStopLossPrice(price, ORDER_TYPE_SELL_STOP, stopLoss))
    {
        Print("❌ FAILED to calculate Sell Stop stop loss");
        return;
    }
    
    double takeProfit = price - TakeProfitPoints * _Point;
    
    double lotSize = CalculateLotSize(price, stopLoss);
    if(lotSize <= 0)
        return;
    
    datetime expiration = TimeCurrent() + OrderExpirationHours * 3600;
    
    if(trade.SellStop(lotSize, price, _Symbol, stopLoss, takeProfit, ORDER_TIME_SPECIFIED, expiration, comment))
    {
        ulong orderTicket = trade.ResultOrder();
        Print("✅ SELL STOP ORDER PLACED | Ticket: #", orderTicket, " | Price: ", price, " | SL: ", stopLoss, " | TP: ", takeProfit, " | Lot: ", lotSize, " | Magic: ", MagicNumber);
        if(DebugMode)
            Print("[DEBUG] Order Comment: ", comment, " | Expiration: ", TimeToString(expiration));
        totalPendingOrders++;
    }
    else
    {
        Print("❌ FAILED to place Sell Stop order: ", trade.ResultRetcodeDescription());
    }
}

//+------------------------------------------------------------------+
//| Calculate lot size based on risk method                         |
//+------------------------------------------------------------------+
double CalculateLotSize(double entryPrice, double stopLossPrice)
{
    double riskAmount = 0.0;
    double accountBalance = AccountInfoDouble(ACCOUNT_BALANCE);
    
    switch(RiskMethod)
    {
        case RISK_PERCENT:
            riskAmount = accountBalance * RiskPercent / 100.0;
            break;
        case RISK_FIXED_LOT:
            return FixedLotSize;
        case RISK_FIXED_AMOUNT:
            riskAmount = FixedRiskAmount;
            break;
    }
    
    if(riskAmount <= 0)
        return 0;
    
    double pointValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
    double stopLossPoints = MathAbs(entryPrice - stopLossPrice) / _Point;
    
    if(stopLossPoints <= 0 || pointValue <= 0)
        return 0;
    
    double lotSize = riskAmount / (stopLossPoints * pointValue);
    double minLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
    double maxLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
    double lotStep = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
    
    lotSize = MathMax(minLot, MathMin(maxLot, lotSize));
    lotSize = NormalizeDouble(lotSize / lotStep, 0) * lotStep;
    
    return lotSize;
}



//+------------------------------------------------------------------+
//| Update position counts                                           |
//+------------------------------------------------------------------+
void UpdatePositionCounts()
{
    int previousOpenPositions = totalOpenPositions;
    int previousPendingOrders = totalPendingOrders;
    
    totalOpenPositions = 0;
    totalPendingOrders = 0;
    
    // Count open positions (only those opened by this EA)
    for(int i = 0; i < PositionsTotal(); i++)
    {
        if(PositionSelectByTicket(PositionGetTicket(i)))
        {
            if(PositionGetString(POSITION_SYMBOL) == _Symbol)
            {
                if(PositionGetInteger(POSITION_MAGIC) == MagicNumber)
                    totalOpenPositions++;
            }
        }
    }
    
    // Count pending orders (only those placed by this EA)
    for(int i = 0; i < OrdersTotal(); i++)
    {
        if(OrderSelect(OrderGetTicket(i)))
        {
            if(OrderGetString(ORDER_SYMBOL) == _Symbol)
            {
                if(OrderGetInteger(ORDER_MAGIC) == MagicNumber)
                    totalPendingOrders++;
            }
        }
    }
    
    // Debug: Show when counts change
    if(DebugMode && (previousOpenPositions != totalOpenPositions || previousPendingOrders != totalPendingOrders))
    {
        Print("[DEBUG] Position Update | Open Positions: ", totalOpenPositions, 
              " (was ", previousOpenPositions, ") | Pending Orders: ", totalPendingOrders, 
              " (was ", previousPendingOrders, ") | Magic: ", MagicNumber);
    }
}

//+------------------------------------------------------------------+
//| Clean up expired orders                                         |
//+------------------------------------------------------------------+
void CleanupExpiredOrders()
{
    for(int i = OrdersTotal() - 1; i >= 0; i--)
    {
        ulong orderTicket = OrderGetTicket(i);
        if(orderTicket == 0)
            continue;
            
        if(!OrderSelect(orderTicket))
            continue;
            
        if(OrderGetString(ORDER_SYMBOL) != _Symbol)
            continue;
            
        // Only delete orders placed by this EA
        if(OrderGetInteger(ORDER_MAGIC) != MagicNumber)
            continue;
            
        if(OrderGetInteger(ORDER_TIME_EXPIRATION) <= TimeCurrent())
        {
            // Verify order still exists before deleting
            bool orderExists = false;
            for(int j = 0; j < OrdersTotal(); j++)
            {
                if(OrderGetTicket(j) == orderTicket)
                {
                    orderExists = true;
                    break;
                }
            }
            
            if(!orderExists)
            {
                if(DebugMode)
                    Print("[DEBUG] Order ", orderTicket, " no longer exists, skipping deletion");
                continue;
            }
            
            if(trade.OrderDelete(orderTicket))
            {
                Print("✅ Expired order deleted: ", orderTicket);
                totalPendingOrders--;
            }
            else
            {
                string errorDesc = trade.ResultRetcodeDescription();
                // Only log if it's not a "not found" or "already triggered" error
                if(StringFind(errorDesc, "invalid request") < 0 && 
                   StringFind(errorDesc, "not found") < 0 &&
                   StringFind(errorDesc, "already") < 0)
                {
                    Print("⚠️ Failed to delete expired order ", orderTicket, ": ", errorDesc);
                }
                else if(DebugMode)
                {
                    Print("[DEBUG] Order ", orderTicket, " already deleted or triggered: ", errorDesc);
                }
            }
        }
    }
}

//+------------------------------------------------------------------+
//| Reset daily and weekly tracking                                  |
//+------------------------------------------------------------------+
void ResetDailyWeeklyTracking()
{
    datetime currentTime = TimeCurrent();
    datetime currentDayStart = GetStartOfDay(currentTime);
    datetime currentWeekStart = GetStartOfWeek(currentTime);
    
    // Reset daily tracking
    if(lastDailyReset == 0 || GetStartOfDay(lastDailyReset) != currentDayStart)
    {
        lastDailyReset = currentDayStart;
        dailyProfit = 0.0;
        dailyBalance = AccountInfoDouble(ACCOUNT_BALANCE);
        Print("Daily tracking reset");
    }
    
    // Reset weekly tracking
    if(lastWeeklyReset == 0 || GetStartOfWeek(lastWeeklyReset) != currentWeekStart)
    {
        lastWeeklyReset = currentWeekStart;
        weeklyProfit = 0.0;
        weeklyBalance = AccountInfoDouble(ACCOUNT_BALANCE);
        Print("Weekly tracking reset");
    }
}

//+------------------------------------------------------------------+
//| Update daily and weekly tracking                                 |
//+------------------------------------------------------------------+
void UpdateDailyWeeklyTracking()
{
    double currentBalance = AccountInfoDouble(ACCOUNT_BALANCE);
    
    // Update daily profit
    if(dailyBalance > 0)
        dailyProfit = currentBalance - dailyBalance;
    
    // Update weekly profit
    if(weeklyBalance > 0)
        weeklyProfit = currentBalance - weeklyBalance;
}

//+------------------------------------------------------------------+
//| Check drawdown limits                                            |
//+------------------------------------------------------------------+
bool CheckDrawdownLimits()
{
    double currentEquity = AccountInfoDouble(ACCOUNT_EQUITY);
    
    if(UseDailyDrawdownLimit && dailyBalance > 0.0)
    {
        bool hasDailyAmountLimit = DailyDrawdownAmount > 0.0;
        bool hasDailyPercentLimit = DailyDrawdownPercent > 0.0;
        
        double dailyDrawdown = MathMax(0.0, dailyBalance - currentEquity);
        double dailyDrawdownPercent = (dailyBalance > 0) ? (dailyDrawdown / dailyBalance) * 100.0 : 0;
        
        if((hasDailyAmountLimit || hasDailyPercentLimit) &&
           ((hasDailyAmountLimit && dailyDrawdown >= DailyDrawdownAmount) ||
            (hasDailyPercentLimit && dailyDrawdownPercent >= DailyDrawdownPercent)))
        {
            Print("Daily drawdown limit reached: ", dailyDrawdown, " (", dailyDrawdownPercent, "%)");
            CloseAllPositions();
            return true;
        }
    }
    
    if(UseWeeklyDrawdownLimit && weeklyBalance > 0.0)
    {
        bool hasWeeklyAmountLimit = WeeklyDrawdownAmount > 0.0;
        bool hasWeeklyPercentLimit = WeeklyDrawdownPercent > 0.0;
        
        double weeklyDrawdown = MathMax(0.0, weeklyBalance - currentEquity);
        double weeklyDrawdownPercent = (weeklyBalance > 0) ? (weeklyDrawdown / weeklyBalance) * 100.0 : 0;
        
        if((hasWeeklyAmountLimit || hasWeeklyPercentLimit) &&
           ((hasWeeklyAmountLimit && weeklyDrawdown >= WeeklyDrawdownAmount) ||
            (hasWeeklyPercentLimit && weeklyDrawdownPercent >= WeeklyDrawdownPercent)))
        {
            Print("Weekly drawdown limit reached: ", weeklyDrawdown, " (", weeklyDrawdownPercent, "%)");
            CloseAllPositions();
            return true;
        }
    }
    
    return false;
}

//+------------------------------------------------------------------+
//| Check profit targets                                             |
//+------------------------------------------------------------------+
bool CheckProfitTargets()
{
    if(UseDailyTarget)
    {
        bool hasDailyAmountTarget = DailyTargetAmount > 0.0;
        bool hasDailyPercentTarget = DailyTargetPercent > 0.0;
        double currentDailyTargetPercent = (dailyBalance > 0) ? (dailyProfit / dailyBalance) * 100.0 : 0;
        
        if((hasDailyAmountTarget || hasDailyPercentTarget) &&
           ((hasDailyAmountTarget && dailyProfit >= DailyTargetAmount) ||
            (hasDailyPercentTarget && currentDailyTargetPercent >= DailyTargetPercent)))
        {
            Print("Daily profit target reached: ", dailyProfit, " (", currentDailyTargetPercent, "%)");
            CloseAllPositions();
            return true;
        }
    }
    
    if(UseOverallTarget)
    {
        bool hasOverallAmountTarget = OverallTargetAmount > 0.0;
        bool hasOverallPercentTarget = OverallTargetPercent > 0.0;
        double currentBalance = AccountInfoDouble(ACCOUNT_BALANCE);
        double initialBalance = weeklyBalance - weeklyProfit;
        double overallProfit = currentBalance - initialBalance;
        double overallTargetPercent = (initialBalance > 0) ? (overallProfit / initialBalance) * 100.0 : 0;
        
        if((hasOverallAmountTarget || hasOverallPercentTarget) &&
           ((hasOverallAmountTarget && overallProfit >= OverallTargetAmount) ||
            (hasOverallPercentTarget && overallTargetPercent >= OverallTargetPercent)))
        {
            Print("Overall profit target reached: ", overallProfit, " (", overallTargetPercent, "%)");
            CloseAllPositions();
            return true;
        }
    }
    
    return false;
}

//+------------------------------------------------------------------+
//| Close all positions                                             |
//+------------------------------------------------------------------+
void CloseAllPositions()
{
    // Close all positions opened by this EA
    for(int i = PositionsTotal() - 1; i >= 0; i--)
    {
        if(PositionSelectByTicket(PositionGetTicket(i)))
        {
            if(PositionGetString(POSITION_SYMBOL) == _Symbol)
            {
                if(PositionGetInteger(POSITION_MAGIC) == MagicNumber)
                {
                    trade.PositionClose(PositionGetTicket(i));
                }
            }
        }
    }
    
    // Cancel all pending orders placed by this EA
    for(int i = OrdersTotal() - 1; i >= 0; i--)
    {
        if(OrderSelect(OrderGetTicket(i)))
        {
            if(OrderGetString(ORDER_SYMBOL) == _Symbol)
            {
                if(OrderGetInteger(ORDER_MAGIC) == MagicNumber)
                {
                    trade.OrderDelete(OrderGetTicket(i));
                }
            }
        }
    }
}

//+------------------------------------------------------------------+
//| Helper function to convert enum to string                       |
//+------------------------------------------------------------------+
string EnumToString(ENUM_RISK_METHOD method)
{
    switch(method)
    {
        case RISK_PERCENT: return "Percentage of Balance";
        case RISK_FIXED_LOT: return "Fixed Lot Size";
        case RISK_FIXED_AMOUNT: return "Fixed Amount";
        default: return "Unknown";
    }
}

//+------------------------------------------------------------------+
//| Helper function to convert position type to string              |
//+------------------------------------------------------------------+
string EnumToString(ENUM_POSITION_TYPE posType)
{
    switch(posType)
    {
        case POSITION_TYPE_BUY: return "BUY";
        case POSITION_TYPE_SELL: return "SELL";
        default: return "UNKNOWN";
    }
}

//+------------------------------------------------------------------+
//| Check if position should start trailing based on pips            |
//+------------------------------------------------------------------+
bool ShouldStartTrailingPips(double openPrice, double currentPrice, ENUM_POSITION_TYPE posType)
{
    if(!UseTrailingStop) return false;
    
    double profitDistance = 0;
    double trailingStartDistance = GetTrailingStartDistance();
    
    if(posType == POSITION_TYPE_BUY)
        profitDistance = currentPrice - openPrice;
    else
        profitDistance = openPrice - currentPrice;
    
    return trailingStartDistance > 0 && profitDistance >= trailingStartDistance;
}

//+------------------------------------------------------------------+
//| Apply trailing stop based on pips (from VELOCITYX123)      |
//+------------------------------------------------------------------+
void ApplyTrailingStop()
{
    if(!UseTrailingStop) return;
    
    double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
    double minStopLevel = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * point;
    
    // Loop through all positions
    for(int i = 0; i < PositionsTotal(); i++)
    {
        if(!PositionSelectByTicket(PositionGetTicket(i)))
            continue;
            
        if(PositionGetString(POSITION_SYMBOL) != _Symbol)
            continue;
        
        // Only trail positions opened by this EA (check magic number)
        if(PositionGetInteger(POSITION_MAGIC) != MagicNumber)
            continue;
            
        ulong ticket = PositionGetTicket(i);
        double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
        double currentPrice = PositionGetDouble(POSITION_PRICE_CURRENT);
        double currentSL = PositionGetDouble(POSITION_SL);
        double currentTP = PositionGetDouble(POSITION_TP);
        ENUM_POSITION_TYPE posType = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
        
        // Check if we should start trailing
        if(!ShouldStartTrailingPips(openPrice, currentPrice, posType)) 
            continue;
        
        // Get minimum stop level distance
        double trailingDistance = GetTrailingDistance();
        if(trailingDistance <= 0)
            continue;
        
        // Ensure trailing distance is at least the minimum stop level
        if(trailingDistance < minStopLevel)
        {
            trailingDistance = minStopLevel;
            if(DebugMode)
                Print("[DEBUG] Adjusted trailing distance to minimum stop level: ", DoubleToString(trailingDistance, _Digits));
        }
        
        double newStopLoss = 0;
        bool shouldModify = false;
        
        if(posType == POSITION_TYPE_BUY)
        {
            newStopLoss = currentPrice - trailingDistance;
            
            // Additional check: ensure new SL is not too close to current price
            if((currentPrice - newStopLoss) < minStopLevel)
            {
                newStopLoss = currentPrice - minStopLevel;
            }
            
            // Only modify if new SL is better than current SL and maintains profit
            if(newStopLoss > openPrice && (newStopLoss > currentSL || currentSL == 0))
            {
                shouldModify = true;
            }
        }
        else if(posType == POSITION_TYPE_SELL)
        {
            newStopLoss = currentPrice + trailingDistance;
            
            // Additional check: ensure new SL is not too close to current price
            if((newStopLoss - currentPrice) < minStopLevel)
            {
                newStopLoss = currentPrice + minStopLevel;
            }
            
            // Only modify if new SL is better than current SL and maintains profit
            if(newStopLoss < openPrice && (newStopLoss < currentSL || currentSL == 0))
            {
                shouldModify = true;
            }
        }
        
        if(shouldModify)
        {
            // Normalize price
            newStopLoss = NormalizeDouble(newStopLoss, _Digits);
            
            if(trade.PositionModify(ticket, newStopLoss, currentTP))
            {
                double profitPips = (posType == POSITION_TYPE_BUY) ? 
                    (currentPrice - openPrice) / point : 
                    (openPrice - currentPrice) / point;
                    
                Print("📈 TRAILING STOP UPDATED | Position #", ticket, " (", EnumToString(posType), 
                      ") | Magic: ", MagicNumber, " ✓ | SL: ", currentSL, " → ", newStopLoss, 
                      " | Profit: +", (int)profitPips, " pips");
                      
                if(DebugMode)
                    Print("[DEBUG] Trailing active on EA position #", ticket, " | Current price: ", currentPrice,
                          " | Distance: ", DoubleToString(trailingDistance, _Digits),
                          " | Mode: ", (UseATRTrailingStop ? "ATR" : "FIXED"));
            }
            else
            {
                string errorDesc = trade.ResultRetcodeDescription();
                Print("❌ Trailing Stop FAILED: #", ticket, " - ", errorDesc);
            }
        }
    }
}

//+------------------------------------------------------------------+
//| Update Modern Dashboard                                          |
//+------------------------------------------------------------------+
void UpdateModernDashboard()
{
    // Update every 3 seconds for smooth experience
    if(TimeCurrent() - lastDashboardUpdate < 3)
        return;
        
    lastDashboardUpdate = TimeCurrent();
    
    // Initialize session data if needed
    InitializeSessionData();
    
    // Create modern dashboard panels
    CreateModernDashboardPanels();
}

//+------------------------------------------------------------------+
//| Initialize Session Data                                          |
//+------------------------------------------------------------------+
void InitializeSessionData()
{
    static bool initialized = false;
    if(!initialized)
    {
        sessionStartBalance = AccountInfoDouble(ACCOUNT_BALANCE);
        initialized = true;
    }
    
    // Reset daily if new day
    MqlDateTime dt;
    TimeToStruct(TimeCurrent(), dt);
    static int lastDay = -1;
    
    if(lastDay != dt.day)
    {
        sessionTrades = 0;
        sessionWins = 0;
        sessionLosses = 0;
        sessionProfit = 0.0;
        sessionStartBalance = AccountInfoDouble(ACCOUNT_BALANCE);
        lastDay = dt.day;
    }
}

//+------------------------------------------------------------------+
//| Create Modern Dashboard Panels                                  |
//+------------------------------------------------------------------+
void CreateModernDashboardPanels()
{
    // Create main header panel
    CreateHeaderPanel();
    
    // Create account info panel
    CreateAccountPanel();
    
    // Create trading stats panel
    CreateTradingStatsPanel();
    
    // Create market info panel
    CreateMarketInfoPanel();
    
    // Create status panel
    CreateStatusPanel();
}

//+------------------------------------------------------------------+
//| Create Header Panel                                             |
//+------------------------------------------------------------------+
void CreateHeaderPanel()
{
    // Main background
    CreateModernPanel("LH_Header_BG", 0, 0, 350, 45, C'25,25,35', C'70,130,180');
    
    // EA Title
    CreateModernLabel("LH_Title", 15, 8, "VELOCITYX EA", clrWhite, 12, true);
    
    // Current time
    MqlDateTime dt;
    TimeToStruct(TimeCurrent(), dt);
    string timeStr = StringFormat("%02d:%02d:%02d", dt.hour, dt.min, dt.sec);
    CreateModernLabel("LH_Time", 15, 25, "Time: " + timeStr, C'200,200,200', 9, false);
}

//+------------------------------------------------------------------+
//| Create Account Panel                                            |
//+------------------------------------------------------------------+
void CreateAccountPanel()
{
    double balance = AccountInfoDouble(ACCOUNT_BALANCE);
    double equity = AccountInfoDouble(ACCOUNT_EQUITY);
    sessionProfit = balance - sessionStartBalance;
    
    // Account panel background
    CreateModernPanel("LH_Account_BG", 0, 50, 350, 70, C'30,30,40', C'60,120,170');
    
    // Panel title
    CreateModernLabel("LH_Account_Title", 15, 58, "ACCOUNT INFO", C'150,200,255', 10, true);
    
    // Balance
    CreateModernLabel("LH_Balance", 15, 75, "Balance:", C'180,180,180', 9, false);
    CreateModernLabel("LH_Balance_Val", 100, 75, "$" + DoubleToString(balance, 2), clrWhite, 9, true);
    
    // Equity
    CreateModernLabel("LH_Equity", 200, 75, "Equity:", C'180,180,180', 9, false);
    CreateModernLabel("LH_Equity_Val", 270, 75, "$" + DoubleToString(equity, 2), clrWhite, 9, true);
    
    // Session P&L
    color pnlColor = sessionProfit >= 0 ? C'0,255,100' : C'255,80,80';
    string pnlSign = sessionProfit >= 0 ? "+" : "";
    CreateModernLabel("LH_SessionPnL", 15, 95, "Session P&L:", C'180,180,180', 9, false);
    CreateModernLabel("LH_SessionPnL_Val", 120, 95, pnlSign + "$" + DoubleToString(sessionProfit, 2), pnlColor, 9, true);
}

//+------------------------------------------------------------------+
//| Create Trading Stats Panel                                      |
//+------------------------------------------------------------------+
void CreateTradingStatsPanel()
{
    // Trading stats panel background
    CreateModernPanel("LH_Stats_BG", 0, 125, 350, 70, C'30,30,40', C'60,120,170');
    
    // Panel title
    CreateModernLabel("LH_Stats_Title", 15, 133, "TRADING STATISTICS", C'150,200,255', 10, true);
    
    // Trades today
    CreateModernLabel("LH_Trades", 15, 150, "Trades:", C'180,180,180', 9, false);
    CreateModernLabel("LH_Trades_Val", 80, 150, IntegerToString(sessionTrades), clrWhite, 9, true);
    
    // Win rate
    double winRate = sessionTrades > 0 ? (double)sessionWins / sessionTrades * 100.0 : 0.0;
    color winRateColor = winRate >= 60 ? C'0,255,100' : winRate >= 40 ? clrYellow : C'255,80,80';
    CreateModernLabel("LH_WinRate", 130, 150, "Win Rate:", C'180,180,180', 9, false);
    CreateModernLabel("LH_WinRate_Val", 200, 150, DoubleToString(winRate, 1) + "%", winRateColor, 9, true);
    
    // Open positions
    CreateModernLabel("LH_Positions", 15, 170, "Open Positions:", C'180,180,180', 9, false);
    CreateModernLabel("LH_Positions_Val", 130, 170, IntegerToString(totalOpenPositions), clrWhite, 9, true);
    
    // Pending orders
    CreateModernLabel("LH_Orders", 200, 170, "Pending:", C'180,180,180', 9, false);
    CreateModernLabel("LH_Orders_Val", 260, 170, IntegerToString(totalPendingOrders), clrWhite, 9, true);
}

//+------------------------------------------------------------------+
//| Create Market Info Panel                                        |
//+------------------------------------------------------------------+
void CreateMarketInfoPanel()
{
    // Market info panel background
    CreateModernPanel("LH_Market_BG", 0, 200, 350, 50, C'30,30,40', C'60,120,170');
    
    // Panel title
    CreateModernLabel("LH_Market_Title", 15, 208, "MARKET INFO", C'150,200,255', 10, true);
    
    // Spread
    double spread = SymbolInfoInteger(_Symbol, SYMBOL_SPREAD) * _Point;
    color spreadColor = spread <= 2.0 ? C'0,255,100' : spread <= 5.0 ? clrYellow : C'255,80,80';
    CreateModernLabel("LH_Spread", 15, 225, "Spread:", C'180,180,180', 9, false);
    CreateModernLabel("LH_Spread_Val", 80, 225, DoubleToString(spread * MathPow(10, _Digits), 1) + " pips", spreadColor, 9, true);
    
    // Symbol
    CreateModernLabel("LH_Symbol", 200, 225, "Symbol:", C'180,180,180', 9, false);
    CreateModernLabel("LH_Symbol_Val", 260, 225, _Symbol, clrWhite, 9, true);
}

//+------------------------------------------------------------------+
//| Create Status Panel                                             |
//+------------------------------------------------------------------+
void CreateStatusPanel()
{
    // Status panel background
    CreateModernPanel("LH_Status_BG", 0, 255, 350, 40, C'30,30,40', C'60,120,170');
    
    // Determine status
    string status = "ACTIVE";
    color statusColor = C'0,255,100';
    
    if(!CanTradeToday())
    {
        status = "INACTIVE - Day Off";
        statusColor = C'255,150,0';
    }
    else if(!IsWithinTradingHours())
    {
        status = "INACTIVE - Outside Hours";
        statusColor = C'255,150,0';
    }
    else if(totalOpenPositions >= MaxOpenPositions)
    {
        status = "MAX POSITIONS REACHED";
        statusColor = clrYellow;
    }
    
    // Status indicator (circle)
    CreateStatusIndicator("LH_Status_Indicator", 20, 270, statusColor);
    
    // Status text
    CreateModernLabel("LH_Status_Text", 45, 268, "Status: " + status, statusColor, 10, true);
}

//+------------------------------------------------------------------+
//| Create Modern Panel                                             |
//+------------------------------------------------------------------+
void CreateModernPanel(string name, int x, int y, int width, int height, color bgColor, color borderColor)
{
    if(ObjectFind(0, name) >= 0) ObjectDelete(0, name);
    
    if(ObjectCreate(0, name, OBJ_RECTANGLE_LABEL, 0, 0, 0))
    {
        ObjectSetInteger(0, name, OBJPROP_CORNER, DashboardCorner);
        ObjectSetInteger(0, name, OBJPROP_XDISTANCE, DashboardOffsetX + x);
        ObjectSetInteger(0, name, OBJPROP_YDISTANCE, DashboardOffsetY + y);
        ObjectSetInteger(0, name, OBJPROP_XSIZE, width);
        ObjectSetInteger(0, name, OBJPROP_YSIZE, height);
        ObjectSetInteger(0, name, OBJPROP_BGCOLOR, bgColor);
        ObjectSetInteger(0, name, OBJPROP_COLOR, borderColor);
        ObjectSetInteger(0, name, OBJPROP_BORDER_TYPE, BORDER_FLAT);
        ObjectSetInteger(0, name, OBJPROP_WIDTH, 1);
        ObjectSetInteger(0, name, OBJPROP_BACK, false);
        ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
        ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
    }
}

//+------------------------------------------------------------------+
//| Create Modern Label                                             |
//+------------------------------------------------------------------+
void CreateModernLabel(string name, int x, int y, string text, color textColor, int fontSize, bool bold)
{
    if(ObjectFind(0, name) >= 0) ObjectDelete(0, name);
    
    if(ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0))
    {
        ObjectSetInteger(0, name, OBJPROP_CORNER, DashboardCorner);
        ObjectSetInteger(0, name, OBJPROP_XDISTANCE, DashboardOffsetX + x);
        ObjectSetInteger(0, name, OBJPROP_YDISTANCE, DashboardOffsetY + y);
        ObjectSetInteger(0, name, OBJPROP_ANCHOR, ANCHOR_LEFT_UPPER);
        ObjectSetInteger(0, name, OBJPROP_COLOR, textColor);
        ObjectSetInteger(0, name, OBJPROP_FONTSIZE, fontSize);
        ObjectSetString(0, name, OBJPROP_FONT, bold ? "Segoe UI Bold" : "Segoe UI");
        ObjectSetString(0, name, OBJPROP_TEXT, text);
        ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
        ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
    }
}

//+------------------------------------------------------------------+
//| Create Status Indicator                                         |
//+------------------------------------------------------------------+
void CreateStatusIndicator(string name, int x, int y, color indicatorColor)
{
    if(ObjectFind(0, name) >= 0) ObjectDelete(0, name);
    
    if(ObjectCreate(0, name, OBJ_RECTANGLE_LABEL, 0, 0, 0))
    {
        ObjectSetInteger(0, name, OBJPROP_CORNER, DashboardCorner);
        ObjectSetInteger(0, name, OBJPROP_XDISTANCE, DashboardOffsetX + x);
        ObjectSetInteger(0, name, OBJPROP_YDISTANCE, DashboardOffsetY + y);
        ObjectSetInteger(0, name, OBJPROP_XSIZE, 12);
        ObjectSetInteger(0, name, OBJPROP_YSIZE, 12);
        ObjectSetInteger(0, name, OBJPROP_BGCOLOR, indicatorColor);
        ObjectSetInteger(0, name, OBJPROP_COLOR, indicatorColor);
        ObjectSetInteger(0, name, OBJPROP_BORDER_TYPE, BORDER_FLAT);
        ObjectSetInteger(0, name, OBJPROP_WIDTH, 0);
        ObjectSetInteger(0, name, OBJPROP_BACK, false);
        ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
        ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
    }
}

//+------------------------------------------------------------------+
//| Clean up Modern Dashboard                                       |
//+------------------------------------------------------------------+
void CleanupModernDashboard()
{
    // Clean up all dashboard objects
    string objects[] = {
        "LH_Header_BG", "LH_Title", "LH_Time",
        "LH_Account_BG", "LH_Account_Title", "LH_Balance", "LH_Balance_Val", 
        "LH_Equity", "LH_Equity_Val", "LH_SessionPnL", "LH_SessionPnL_Val",
        "LH_Stats_BG", "LH_Stats_Title", "LH_Trades", "LH_Trades_Val",
        "LH_WinRate", "LH_WinRate_Val", "LH_Positions", "LH_Positions_Val",
        "LH_Orders", "LH_Orders_Val",
        "LH_Market_BG", "LH_Market_Title", "LH_Spread", "LH_Spread_Val",
        "LH_Symbol", "LH_Symbol_Val",
        "LH_Status_BG", "LH_Status_Indicator", "LH_Status_Text"
    };
    
    for(int i = 0; i < ArraySize(objects); i++)
        ObjectDelete(0, objects[i]);
}

//+------------------------------------------------------------------+
//| Track Closed Trades for Statistics                              |
//+------------------------------------------------------------------+
void TrackClosedTrades()
{
    // Request history for today
    datetime from = iTime(_Symbol, PERIOD_D1, 0); // Start of current day
    datetime to = TimeCurrent();
    
    if(!HistorySelect(from, to))
    {
        Print("Failed to select trade history for tracking");
        return;
    }
    
    // Get the total number of deals in history
    int totalDeals = HistoryDealsTotal();
    
    // Process new deals since last check
    for(int i = totalDeals - 1; i >= 0; i--)
    {
        ulong dealTicket = HistoryDealGetTicket(i);
        
        // Skip if we already processed this deal
        if(dealTicket <= lastProcessedDeal)
            break;
            
        // Check if this deal is for our symbol and is a position close
        if(HistoryDealGetString(dealTicket, DEAL_SYMBOL) == _Symbol)
        {
            ENUM_DEAL_TYPE dealType = (ENUM_DEAL_TYPE)HistoryDealGetInteger(dealTicket, DEAL_TYPE);
            ENUM_DEAL_ENTRY dealEntry = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(dealTicket, DEAL_ENTRY);
            
            // Check if this is a position exit (close)
            if(dealEntry == DEAL_ENTRY_OUT || dealEntry == DEAL_ENTRY_OUT_BY)
            {
                double dealProfit = HistoryDealGetDouble(dealTicket, DEAL_PROFIT);
                double dealSwap = HistoryDealGetDouble(dealTicket, DEAL_SWAP);
                double dealCommission = HistoryDealGetDouble(dealTicket, DEAL_COMMISSION);
                
                // Calculate total profit including swap and commission
                double totalProfit = dealProfit + dealSwap + dealCommission;
                
                // Update session statistics
                sessionTrades++;
                
                if(totalProfit > 0)
                {
                    sessionWins++;
                    Print("Trade #", dealTicket, " WINNER: +$", DoubleToString(totalProfit, 2));
                }
                else
                {
                    sessionLosses++;
                    Print("Trade #", dealTicket, " LOSER: $", DoubleToString(totalProfit, 2));
                }
                
                // Update session profit
                sessionProfit += totalProfit;
                
                Print("Session Stats Updated - Trades: ", sessionTrades, 
                      ", Wins: ", sessionWins, 
                      ", Losses: ", sessionLosses, 
                      ", Win Rate: ", (sessionTrades > 0 ? (double)sessionWins/sessionTrades*100 : 0), "%");
            }
        }
        
        // Update last processed deal
        lastProcessedDeal = dealTicket;
    }
}

//+------------------------------------------------------------------+
//| Initialize Trade History Tracking                               |
//+------------------------------------------------------------------+
void InitializeTradeHistory()
{
    // Request history for the current day
    datetime from = iTime(_Symbol, PERIOD_D1, 0); // Start of current day
    datetime to = TimeCurrent();
    
    if(HistorySelect(from, to))
    {
        // Get the last deal ticket to start tracking from
        int totalDeals = HistoryDealsTotal();
        if(totalDeals > 0)
        {
            lastProcessedDeal = HistoryDealGetTicket(totalDeals - 1);
            Print("Trade history initialized. Last processed deal: ", lastProcessedDeal);
        }
        else
        {
            lastProcessedDeal = 0;
            Print("No previous deals found. Starting fresh trade tracking.");
        }
    }
    else
    {
        Print("Failed to select trade history");
        lastProcessedDeal = 0;
    }
}
