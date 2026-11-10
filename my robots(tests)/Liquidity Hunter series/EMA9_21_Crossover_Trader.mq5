//+------------------------------------------------------------------+
//|                                      EMA9_21_Crossover_Trader.mq5 |
//|                                  Copyright 2024, MetaQuotes Ltd. |
//|                                             https://www.mql5.com |
//+------------------------------------------------------------------+
#property copyright "Copyright 2024, MetaQuotes Ltd."
#property link      "https://www.mql5.com"
#property version   "1.00"
#property description "EMA 9 / MA 21 Crossover Strategy EA"
#property description "Buy: EMA9 crosses above MA21 | Sell: EMA9 crosses below MA21"
#property description "Exit: Only when new signal forms (NO Stop Loss or Take Profit)"
#property description "When new signal forms: Close current position and enter new one immediately"

#include <Trade\Trade.mqh>
#include <Trade\PositionInfo.mqh>
#include <Trade\OrderInfo.mqh>
#include <Trade\SymbolInfo.mqh>

//--- Enums
enum ENUM_RISK_METHOD
{
    RISK_PERCENT_BALANCE,      // Percentage of balance
    RISK_PERCENT_EQUITY,       // Percentage of equity
    RISK_FIXED_LOT,            // Fixed lot size
    RISK_FIXED_AMOUNT          // Fixed amount
};

//--- Input Parameters
input group "=== MOVING AVERAGE SETTINGS ==="
input int EMA9_Period = 9;                    // EMA 9 Period
input int MA21_Period = 21;                   // MA 21 Period
input ENUM_APPLIED_PRICE MA_AppliedPrice = PRICE_CLOSE;  // MA Applied Price

input group "=== TREND FILTER (50 EMA / 200 EMA) ==="
input bool UseTrendFilter = true;             // Use EMA 50/200 trend filter
input int EMA50_Period = 50;                 // EMA 50 Period (Trend Filter)
input int EMA200_Period = 200;                // EMA 200 Period (Trend Filter)

input group "=== VOLUME FILTER (AVOID CONSOLIDATION) ==="
input bool UseVolumeFilter = true;            // Use volume filter to avoid consolidation
input int VolumePeriod = 20;                  // Period for average volume calculation
input double VolumeMinimumPercent = 50.0;     // Minimum volume % of average (e.g., 50 = 50% of average, blocks if below)

input group "=== TRADING SETTINGS ==="
input ENUM_TIMEFRAMES TradingTimeframe = PERIOD_M5;  // Trading Timeframe (5 minutes)
input int MaxOpenPositions = 1;              // Maximum open positions

input group "=== RISK MANAGEMENT ==="
input ENUM_RISK_METHOD RiskMethod = RISK_PERCENT_BALANCE;  // Risk Method
input double RiskPercent = 1.0;             // Risk per trade as % (balance or equity)
input double FixedLotSize = 0.1;             // Fixed lot size
input double FixedRiskAmount = 100.0;        // Fixed risk amount in account currency
input int StopLossPoints = 50;               // Stop Loss in points (for lot size calculation only)

input group "=== BREAK-EVEN & TAKE PROFIT ==="
input bool UseBreakEven = true;              // Enable break-even
input int BreakEvenPoints = 30;              // Points in profit to move SL to break-even
input bool UseTakeProfit = true;             // Enable take profit
input int TakeProfitPoints = 100;            // Take Profit in points

input group "=== TRAILING STOP SETTINGS ==="
input bool UseTrailingStop = true;           // Enable trailing stop
input int TrailingMinPoints = 50;            // Minimum points for trailing
input int TrailingStepPoints = 10;           // Trailing step in points

input group "=== TRADING HOURS ==="
input bool UseTradingHours = false;          // Use custom trading hours
input int TradingStartHour = 0;              // Trading start hour (GMT)
input int TradingStartMinute = 0;            // Trading start minute
input int TradingEndHour = 23;               // Trading end hour (GMT)
input int TradingEndMinute = 59;             // Trading end minute

input group "=== DAY OF WEEK FILTERS ==="
input bool TradeMonday = true;               // Trade on Monday
input bool TradeTuesday = true;              // Trade on Tuesday
input bool TradeWednesday = true;             // Trade on Wednesday
input bool TradeThursday = true;             // Trade on Thursday
input bool TradeFriday = true;               // Trade on Friday
input bool TradeSaturday = false;            // Trade on Saturday
input bool TradeSunday = false;              // Trade on Sunday

input group "=== NEWS FILTER ==="
input bool UseNewsFilter = true;             // Avoid trading during news events
input int NewsAvoidMinutesBefore = 30;       // Minutes before news to avoid trading
input int NewsAvoidMinutesAfter = 30;        // Minutes after news to avoid trading
input bool AvoidNFP = true;                  // Avoid Non-Farm Payrolls
input bool AvoidFOMC = true;                 // Avoid FOMC meetings
input bool AvoidCPI = true;                  // Avoid CPI releases
input bool AvoidJOLTS = true;                // Avoid JOLTS reports
input bool AvoidPowellSpeeches = true;       // Avoid Powell speeches
input bool AvoidInterestRates = true;        // Avoid Interest rate decisions

input group "=== BANK HOLIDAYS FILTER ==="
input bool UseBankHolidaysFilter = false;    // Avoid trading on bank holidays
input bool AvoidNewYear = true;              // Avoid New Year's Day
input bool AvoidChristmas = true;            // Avoid Christmas
input bool AvoidThanksgiving = true;         // Avoid Thanksgiving (US)
input bool AvoidGoodFriday = true;           // Avoid Good Friday
input bool AvoidEasterMonday = true;         // Avoid Easter Monday

input group "=== DAILY/WEEKLY DRAWDOWN LIMITS ==="
input bool UseDailyDrawdownLimit = false;    // Use daily drawdown limit
input double DailyDrawdownAmount = 1000.0;   // Daily drawdown limit (amount)
input bool UseWeeklyDrawdownLimit = false;   // Use weekly drawdown limit
input double WeeklyDrawdownAmount = 5000.0;  // Weekly drawdown limit (amount)

input group "=== VISUAL INDICATORS (CHART LINES) ==="
input bool ShowMALines = true;               // Show MA lines on chart
input color EMA9_Color = clrOrange;          // EMA 9 Color
input color MA21_Color = clrLimeGreen;       // MA 21 Color
input color EMA50_Color = clrDodgerBlue;     // EMA 50 Color (Trend Filter)
input color EMA200_Color = clrMagenta;      // EMA 200 Color (Trend Filter)
input int MALineWidth = 2;                  // MA Line Width

input group "=== EA IDENTIFICATION ==="
input int MagicNumber = 123459;              // EA Magic Number
input bool DebugMode = true;                 // Enable debug mode

//--- Global Variables
CTrade trade;
CPositionInfo positionInfo;
COrderInfo orderInfo;
CSymbolInfo symbolInfo;

// Indicator handles
int ema9Handle = INVALID_HANDLE;
int ma21Handle = INVALID_HANDLE;
int ema50Handle = INVALID_HANDLE;
int ema200Handle = INVALID_HANDLE;
int volumeHandle = INVALID_HANDLE;

// Indicator buffers
double ema9Buffer[];
double ma21Buffer[];
double ema50Buffer[];
double ema200Buffer[];
double volumeBuffer[];  // Use double array for CopyBuffer compatibility

// Trading state
int lastSignal = 0;  // 1 = Buy, -1 = Sell, 0 = No signal
datetime lastBarTime = 0;  // Track last bar time to detect new bars

// Daily/Weekly tracking
datetime lastDailyReset = 0;
datetime lastWeeklyReset = 0;
double dailyProfit = 0.0;
double weeklyProfit = 0.0;
double dailyBalance = 0.0;
double weeklyBalance = 0.0;

// Position tracking
int totalOpenPositions = 0;

// Trailing stop tracking for each position
struct PositionTrailingData
{
    ulong ticket;
    double highestPrice;      // For buy positions
    double lowestPrice;       // For sell positions
    bool trailingActivated;   // Whether trailing has been activated
    bool breakEvenActivated;  // Whether break-even has been activated
    datetime lastUpdate;
};

PositionTrailingData positionTrailingData[];

// Visual indicator object names
string ema9LineName;
string ma21LineName;
string ema50LineName;
string ema200LineName;
datetime lastMALineUpdate = 0;

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
{
    Print("╔════════════════════════════════════════════════════════════╗");
    Print("║   EMA 9 / MA 21 CROSSOVER TRADER EA - INITIALIZED      ║");
    Print("╠════════════════════════════════════════════════════════════╣");
    Print("║  Magic Number: ", MagicNumber);
    Print("║  Debug Mode: ", (DebugMode ? "ENABLED ✓" : "DISABLED"));
    Print("╠════════════════════════════════════════════════════════════╣");
    Print("║  Indicator Settings:");
    Print("║    EMA 9: Period=", EMA9_Period);
    Print("║    MA 21: Period=", MA21_Period);
    if(UseTrendFilter)
    {
        Print("║    Trend Filter: ENABLED");
        Print("║      EMA 50: Period=", EMA50_Period);
        Print("║      EMA 200: Period=", EMA200_Period);
    }
    else
    {
        Print("║    Trend Filter: DISABLED");
    }
    Print("║  Trading Timeframe: ", EnumToString(TradingTimeframe));
    Print("║  Max Positions: ", MaxOpenPositions);
    Print("║  Risk Method: ", EnumToString(RiskMethod));
    Print("║  Break-Even: ", (UseBreakEven ? "ENABLED" : "DISABLED"));
    if(UseBreakEven)
        Print("║    Break-Even Points: ", BreakEvenPoints);
    Print("║  Take Profit: ", (UseTakeProfit ? "ENABLED" : "DISABLED"));
    if(UseTakeProfit)
        Print("║    Take Profit Points: ", TakeProfitPoints);
    Print("║  Volume Filter: ", (UseVolumeFilter ? "ENABLED" : "DISABLED"));
    if(UseVolumeFilter)
    {
        Print("║    Volume Period: ", VolumePeriod);
        Print("║    Minimum Volume: ", VolumeMinimumPercent, "% of average");
    }
    Print("║  Trailing Stop: ", (UseTrailingStop ? "ENABLED" : "DISABLED"));
    if(UseTrailingStop)
    {
        Print("║    Min Points: ", TrailingMinPoints, " | Step: ", TrailingStepPoints);
    }
    Print("║  Trading Hours: ", (UseTradingHours ? "ENABLED" : "DISABLED"));
    if(UseTradingHours)
    {
        Print("║    Start: ", TradingStartHour, ":", TradingStartMinute, " | End: ", TradingEndHour, ":", TradingEndMinute, " GMT");
    }
    Print("║  News Filter: ", (UseNewsFilter ? "ENABLED" : "DISABLED"));
    Print("║  Bank Holidays Filter: ", (UseBankHolidaysFilter ? "ENABLED" : "DISABLED"));
    Print("╚════════════════════════════════════════════════════════════╝");
    
    // Initialize trade object
    trade.SetExpertMagicNumber(MagicNumber);
    trade.SetDeviationInPoints(10);
    trade.SetTypeFilling(ORDER_FILLING_FOK);
    
    // Initialize symbol info
    symbolInfo.Name(_Symbol);
    symbolInfo.Refresh();
    
    // Initialize EMA 9 indicator
    ema9Handle = iMA(_Symbol, TradingTimeframe, EMA9_Period, 0, MODE_EMA, MA_AppliedPrice);
    if(ema9Handle == INVALID_HANDLE)
    {
        Print("❌ Failed to create EMA 9 indicator handle");
        return(INIT_FAILED);
    }
    ArraySetAsSeries(ema9Buffer, true);
    Print("✅ EMA 9 indicator initialized successfully");
    
    // Initialize MA 21 indicator
    ma21Handle = iMA(_Symbol, TradingTimeframe, MA21_Period, 0, MODE_SMA, MA_AppliedPrice);
    if(ma21Handle == INVALID_HANDLE)
    {
        Print("❌ Failed to create MA 21 indicator handle");
        return(INIT_FAILED);
    }
    ArraySetAsSeries(ma21Buffer, true);
    Print("✅ MA 21 indicator initialized successfully");
    
    // Initialize trend filter indicators if enabled
    if(UseTrendFilter)
    {
        ema50Handle = iMA(_Symbol, TradingTimeframe, EMA50_Period, 0, MODE_EMA, MA_AppliedPrice);
        if(ema50Handle == INVALID_HANDLE)
        {
            Print("❌ Failed to create EMA 50 indicator handle");
            return(INIT_FAILED);
        }
        ArraySetAsSeries(ema50Buffer, true);
        Print("✅ EMA 50 indicator initialized successfully");
        
        ema200Handle = iMA(_Symbol, TradingTimeframe, EMA200_Period, 0, MODE_EMA, MA_AppliedPrice);
        if(ema200Handle == INVALID_HANDLE)
        {
            Print("❌ Failed to create EMA 200 indicator handle");
            return(INIT_FAILED);
        }
        ArraySetAsSeries(ema200Buffer, true);
        Print("✅ EMA 200 indicator initialized successfully");
    }
    
    // Initialize volume indicator if volume filter is enabled
    // Use VOLUME_REAL for actual traded volume (more reliable than VOLUME_TICK)
    if(UseVolumeFilter)
    {
        volumeHandle = iVolumes(_Symbol, TradingTimeframe, VOLUME_REAL);
        if(volumeHandle == INVALID_HANDLE)
        {
            Print("❌ Failed to create Volume indicator handle");
            return(INIT_FAILED);
        }
        ArraySetAsSeries(volumeBuffer, true);
        Print("✅ Volume indicator initialized successfully (using VOLUME_REAL)");
    }
    
    // Initialize daily/weekly tracking
    ResetDailyWeeklyTracking();
    
    // Initialize visual indicator object names
    ema9LineName = "EMA9_Line_" + IntegerToString(MagicNumber);
    ma21LineName = "MA21_Line_" + IntegerToString(MagicNumber);
    ema50LineName = "EMA50_Line_" + IntegerToString(MagicNumber);
    ema200LineName = "EMA200_Line_" + IntegerToString(MagicNumber);
    
    Print("✅ EA initialized successfully");
    return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
    // Release indicator handles
    if(ema9Handle != INVALID_HANDLE)
        IndicatorRelease(ema9Handle);
    
    if(ma21Handle != INVALID_HANDLE)
        IndicatorRelease(ma21Handle);
    
    if(ema50Handle != INVALID_HANDLE)
        IndicatorRelease(ema50Handle);
    
    if(ema200Handle != INVALID_HANDLE)
        IndicatorRelease(ema200Handle);
    
    if(volumeHandle != INVALID_HANDLE)
        IndicatorRelease(volumeHandle);
    
    // Clean up visual indicator objects
    ObjectDelete(0, ema9LineName);
    ObjectDelete(0, ma21LineName);
    ObjectDelete(0, ema50LineName);
    ObjectDelete(0, ema200LineName);
    ChartRedraw();
    
    Print("EMA 9 / MA 21 Crossover Trader EA Deinitialized. Reason: ", reason);
}

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick()
{
    // Update position counts
    UpdatePositionCounts();
    
    // Check if we can trade today
    if(!CanTradeToday())
        return;
    
    // Check trading hours
    if(UseTradingHours && !IsWithinTradingHours())
        return;
    
    // Check news filter
    if(UseNewsFilter && IsNewsTime())
    {
        if(DebugMode)
            Print("⚠️ [NEWS FILTER] Trading blocked - News event detected");
        return;
    }
    
    // Check bank holidays filter
    if(UseBankHolidaysFilter && IsBankHoliday())
    {
        if(DebugMode)
            Print("⚠️ [BANK HOLIDAYS FILTER] Trading blocked - Bank holiday detected");
        return;
    }
    
    // Update daily/weekly tracking
    UpdateDailyWeeklyTracking();
    
    // Check drawdown limits
    if(CheckDrawdownLimits())
        return;
    
    // Process existing positions (trailing stops)
    ProcessPositions();
    
    // Update MA lines on chart if enabled
    if(ShowMALines)
    {
        UpdateMALines();
    }
    
    // Check for new signals on every new bar (to detect crossovers and close existing positions)
    // Only check on new bar formation (completed candle) - use bar 1 time
    datetime completedBarTime = iTime(_Symbol, TradingTimeframe, 1);
    if(completedBarTime != lastBarTime)
    {
        lastBarTime = completedBarTime;
        
        // Always check for signals - even if positions are open
        // This allows us to detect crossovers and close existing positions when new signal forms
        CheckForSignals();
    }
}

//+------------------------------------------------------------------+
//| Check for trading signals                                        |
//+------------------------------------------------------------------+
void CheckForSignals()
{
    // Copy indicator data - need at least 2 bars to detect crossover
    if(CopyBuffer(ema9Handle, 0, 0, 2, ema9Buffer) <= 0)
    {
        if(DebugMode)
            Print("❌ Failed to copy EMA 9 buffer");
        return;
    }
    
    if(CopyBuffer(ma21Handle, 0, 0, 2, ma21Buffer) <= 0)
    {
        if(DebugMode)
            Print("❌ Failed to copy MA 21 buffer");
        return;
    }
    
    // Get current and previous values (bar 1 = completed candle, bar 0 = current forming candle)
    // We use bar 1 (completed candle) for signal detection
    double currentEMA9 = ema9Buffer[1];      // Completed candle
    double previousEMA9 = ema9Buffer[1];    // Previous completed candle (will be updated)
    double currentMA21 = ma21Buffer[1];      // Completed candle
    double previousMA21 = ma21Buffer[1];     // Previous completed candle
    
    // Get previous candle values for crossover detection
    if(CopyBuffer(ema9Handle, 0, 0, 3, ema9Buffer) <= 0)
        return;
    if(CopyBuffer(ma21Handle, 0, 0, 3, ma21Buffer) <= 0)
        return;
    
    previousEMA9 = ema9Buffer[2];  // Two candles ago
    previousMA21 = ma21Buffer[2];  // Two candles ago
    currentEMA9 = ema9Buffer[1];   // Completed candle
    currentMA21 = ma21Buffer[1];   // Completed candle
    
    // Check trend filter if enabled
    bool trendFilterPassed = true;
    if(UseTrendFilter)
    {
        if(CopyBuffer(ema50Handle, 0, 0, 1, ema50Buffer) <= 0)
        {
            if(DebugMode)
                Print("❌ Failed to copy EMA 50 buffer");
            return;
        }
        
        if(CopyBuffer(ema200Handle, 0, 0, 1, ema200Buffer) <= 0)
        {
            if(DebugMode)
                Print("❌ Failed to copy EMA 200 buffer");
            return;
        }
        
        double currentEMA50 = ema50Buffer[0];
        double currentEMA200 = ema200Buffer[0];
        
        // For buy signal: EMA50 must be above EMA200 (bullish trend)
        // For sell signal: EMA50 must be below EMA200 (bearish trend)
        // We'll check this when we detect the crossover
    }
    
    // Detect crossover
    bool bullishCross = (previousEMA9 <= previousMA21) && (currentEMA9 > currentMA21);  // EMA9 crosses above MA21
    bool bearishCross = (previousEMA9 >= previousMA21) && (currentEMA9 < currentMA21);  // EMA9 crosses below MA21
    
    if(DebugMode && (bullishCross || bearishCross))
    {
        Print("🔍 CROSSOVER DETECTED:");
        Print("   Previous EMA9: ", DoubleToString(previousEMA9, _Digits), " | Previous MA21: ", DoubleToString(previousMA21, _Digits));
        Print("   Current EMA9: ", DoubleToString(currentEMA9, _Digits), " | Current MA21: ", DoubleToString(currentMA21, _Digits));
        Print("   Bullish Cross: ", (bullishCross ? "YES" : "NO"), " | Bearish Cross: ", (bearishCross ? "YES" : "NO"));
        if(UseTrendFilter)
        {
            double currentEMA50 = ema50Buffer[0];
            double currentEMA200 = ema200Buffer[0];
            string trendDirection = (currentEMA50 > currentEMA200) ? "BULLISH (EMA50 > EMA200)" : "BEARISH (EMA50 < EMA200)";
            Print("   Trend Filter: ", trendDirection, " | EMA50: ", DoubleToString(currentEMA50, _Digits), " | EMA200: ", DoubleToString(currentEMA200, _Digits));
        }
        if(UseVolumeFilter)
        {
            Print("   Volume Filter: ENABLED - Will check volume before entry");
        }
        Print("   Current Open Positions: ", totalOpenPositions);
    }
    
    // Check for buy signal (bullish crossover)
    if(bullishCross)
    {
        // ALWAYS close existing positions immediately when crossover happens (regardless of trend filter)
        // Exit is based on EMA9/MA21 crossover only, NOT on EMA50/EMA200
        if(totalOpenPositions > 0)
        {
            if(DebugMode)
                Print("🔄 CROSSOVER DETECTED - Closing all positions immediately (EMA9 crossed above MA21)");
            CloseAllPositions();
        }
        
        // Check trend filter ONLY for ENTERING new positions
        // BUY signals only allowed when EMA50 > EMA200 (bullish trend)
        bool canOpenBuy = true;
        bool trendFilterBlocked = false;
        bool volumeFilterBlocked = false;
        
        if(UseTrendFilter)
        {
            double currentEMA50 = ema50Buffer[0];
            double currentEMA200 = ema200Buffer[0];
            if(currentEMA50 <= currentEMA200)
            {
                canOpenBuy = false;
                trendFilterBlocked = true;
                if(DebugMode)
                    Print("⚠️ BUY ENTRY REJECTED - Trend filter: EMA50 (", DoubleToString(currentEMA50, _Digits), ") <= EMA200 (", DoubleToString(currentEMA200, _Digits), ") | Only BUY when EMA50 > EMA200");
            }
            else
            {
                if(DebugMode)
                    Print("✅ Trend Filter PASSED for BUY: EMA50 (", DoubleToString(currentEMA50, _Digits), ") > EMA200 (", DoubleToString(currentEMA200, _Digits), ")");
            }
        }
        
        // Check volume filter to avoid consolidation (only enter in trending markets)
        // Only check volume if trend filter passed (or if trend filter is disabled)
        if(canOpenBuy && UseVolumeFilter)
        {
            if(!IsVolumeSufficient())
            {
                canOpenBuy = false;
                volumeFilterBlocked = true;
                if(DebugMode)
                    Print("⚠️ BUY ENTRY REJECTED - Volume filter: Current volume is too low (consolidation detected)");
            }
            else
            {
                if(DebugMode)
                    Print("✅ Volume Filter PASSED for BUY: Sufficient volume detected (trending market)");
            }
        }
        
        // Open buy position only if all filters allow (or if filters are disabled)
        if(canOpenBuy)
        {
            OpenBuyPosition();
            lastSignal = 1;
            if(DebugMode)
            {
                Print("✅ BUY POSITION OPENED:");
                Print("   EMA9 (", DoubleToString(currentEMA9, _Digits), ") crossed above MA21 (", DoubleToString(currentMA21, _Digits), ")");
                if(UseTrendFilter)
                    Print("   Trend Filter: EMA50 > EMA200 (Bullish trend confirmed)");
                if(UseVolumeFilter)
                    Print("   Volume Filter: Sufficient volume (trending market)");
            }
        }
        else
        {
            if(DebugMode)
            {
                string reason = "";
                if(trendFilterBlocked)
                    reason += "Trend filter blocked (EMA50 <= EMA200)";
                if(volumeFilterBlocked)
                {
                    if(reason != "") reason += " | ";
                    reason += "Volume filter blocked (low volume - consolidation)";
                }
                Print("⚠️ Positions closed but no new BUY position opened - ", reason);
            }
        }
    }
    // Check for sell signal (bearish crossover)
    else if(bearishCross)
    {
        // ALWAYS close existing positions immediately when crossover happens (regardless of trend filter)
        // Exit is based on EMA9/MA21 crossover only, NOT on EMA50/EMA200
        if(totalOpenPositions > 0)
        {
            if(DebugMode)
                Print("🔄 CROSSOVER DETECTED - Closing all positions immediately (EMA9 crossed below MA21)");
            CloseAllPositions();
        }
        
        // Check trend filter ONLY for ENTERING new positions
        // SELL signals only allowed when EMA50 < EMA200 (bearish trend)
        bool canOpenSell = true;
        bool trendFilterBlocked = false;
        bool volumeFilterBlocked = false;
        
        if(UseTrendFilter)
        {
            double currentEMA50 = ema50Buffer[0];
            double currentEMA200 = ema200Buffer[0];
            if(currentEMA50 >= currentEMA200)
            {
                canOpenSell = false;
                trendFilterBlocked = true;
                if(DebugMode)
                    Print("⚠️ SELL ENTRY REJECTED - Trend filter: EMA50 (", DoubleToString(currentEMA50, _Digits), ") >= EMA200 (", DoubleToString(currentEMA200, _Digits), ") | Only SELL when EMA50 < EMA200");
            }
            else
            {
                if(DebugMode)
                    Print("✅ Trend Filter PASSED for SELL: EMA50 (", DoubleToString(currentEMA50, _Digits), ") < EMA200 (", DoubleToString(currentEMA200, _Digits), ")");
            }
        }
        
        // Check volume filter to avoid consolidation (only enter in trending markets)
        // Only check volume if trend filter passed (or if trend filter is disabled)
        if(canOpenSell && UseVolumeFilter)
        {
            if(!IsVolumeSufficient())
            {
                canOpenSell = false;
                volumeFilterBlocked = true;
                if(DebugMode)
                    Print("⚠️ SELL ENTRY REJECTED - Volume filter: Current volume is too low (consolidation detected)");
            }
            else
            {
                if(DebugMode)
                    Print("✅ Volume Filter PASSED for SELL: Sufficient volume detected (trending market)");
            }
        }
        
        // Open sell position only if all filters allow (or if filters are disabled)
        if(canOpenSell)
        {
            OpenSellPosition();
            lastSignal = -1;
            if(DebugMode)
            {
                Print("✅ SELL POSITION OPENED:");
                Print("   EMA9 (", DoubleToString(currentEMA9, _Digits), ") crossed below MA21 (", DoubleToString(currentMA21, _Digits), ")");
                if(UseTrendFilter)
                    Print("   Trend Filter: EMA50 < EMA200 (Bearish trend confirmed)");
                if(UseVolumeFilter)
                    Print("   Volume Filter: Sufficient volume (trending market)");
            }
        }
        else
        {
            if(DebugMode)
            {
                string reason = "";
                if(trendFilterBlocked)
                    reason += "Trend filter blocked (EMA50 >= EMA200)";
                if(volumeFilterBlocked)
                {
                    if(reason != "") reason += " | ";
                    reason += "Volume filter blocked (low volume - consolidation)";
                }
                Print("⚠️ Positions closed but no new SELL position opened - ", reason);
            }
        }
    }
}

//+------------------------------------------------------------------+
//| Open Buy Position                                                |
//+------------------------------------------------------------------+
void OpenBuyPosition()
{
    double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
    double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
    
    // Calculate lot size (using StopLossPoints for risk calculation only)
    double lotSize = CalculateLotSize(ask, ask - StopLossPoints * point);
    if(lotSize <= 0)
    {
        Print("❌ Invalid lot size calculated");
        return;
    }
    
    // Calculate take profit if enabled
    double takeProfit = 0;
    if(UseTakeProfit)
    {
        takeProfit = ask + TakeProfitPoints * point;
        takeProfit = NormalizeDouble(takeProfit, _Digits);
    }
    
    // Open buy position (with TP if enabled, SL will be set by break-even/trailing)
    if(trade.Buy(lotSize, _Symbol, ask, 0, takeProfit, "EMA9/MA21 Crossover Buy"))
    {
        ulong ticket = trade.ResultOrder();
        Print("✅ BUY POSITION OPENED | Ticket: #", ticket, " | Price: ", ask, " | Lot: ", lotSize, " | Exit: New signal forms");
        
        // Initialize trailing data for this position
        InitializeTrailingData(ticket, POSITION_TYPE_BUY, ask);
    }
    else
    {
        Print("❌ FAILED to open Buy position: ", trade.ResultRetcodeDescription());
    }
}

//+------------------------------------------------------------------+
//| Open Sell Position                                               |
//+------------------------------------------------------------------+
void OpenSellPosition()
{
    double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
    double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
    
    // Calculate lot size (using StopLossPoints for risk calculation only)
    double lotSize = CalculateLotSize(bid, bid + StopLossPoints * point);
    if(lotSize <= 0)
    {
        Print("❌ Invalid lot size calculated");
        return;
    }
    
    // Calculate take profit if enabled
    double takeProfit = 0;
    if(UseTakeProfit)
    {
        takeProfit = bid - TakeProfitPoints * point;
        takeProfit = NormalizeDouble(takeProfit, _Digits);
    }
    
    // Open sell position (with TP if enabled, SL will be set by break-even/trailing)
    if(trade.Sell(lotSize, _Symbol, bid, 0, takeProfit, "EMA9/MA21 Crossover Sell"))
    {
        ulong ticket = trade.ResultOrder();
        Print("✅ SELL POSITION OPENED | Ticket: #", ticket, " | Price: ", bid, " | Lot: ", lotSize, " | Exit: New signal forms");
        
        // Initialize trailing data for this position
        InitializeTrailingData(ticket, POSITION_TYPE_SELL, bid);
    }
    else
    {
        Print("❌ FAILED to open Sell position: ", trade.ResultRetcodeDescription());
    }
}

//+------------------------------------------------------------------+
//| Process existing positions                                       |
//+------------------------------------------------------------------+
void ProcessPositions()
{
    for(int i = PositionsTotal() - 1; i >= 0; i--)
    {
        if(!positionInfo.SelectByIndex(i))
            continue;
        
        if(positionInfo.Symbol() != _Symbol)
            continue;
        
        if(positionInfo.Magic() != MagicNumber)
            continue;
        
        ulong ticket = positionInfo.Ticket();
        
        // Apply break-even if enabled (check before trailing stop)
        if(UseBreakEven)
        {
            ApplyBreakEven(ticket);
        }
        
        // Apply trailing stop if enabled
        if(UseTrailingStop)
        {
            ApplyTrailingStop(ticket);
        }
    }
}

//+------------------------------------------------------------------+
//| Apply break-even                                                 |
//+------------------------------------------------------------------+
void ApplyBreakEven(ulong ticket)
{
    if(!positionInfo.SelectByTicket(ticket))
        return;
    
    double openPrice = positionInfo.PriceOpen();
    double currentPrice = positionInfo.PriceCurrent();
    double currentSL = positionInfo.StopLoss();
    double currentTP = positionInfo.TakeProfit();
    ENUM_POSITION_TYPE posType = positionInfo.PositionType();
    
    // Find trailing data for this position
    int trailingIndex = FindTrailingDataIndex(ticket);
    if(trailingIndex == -1)
    {
        InitializeTrailingData(ticket, posType, openPrice);
        trailingIndex = FindTrailingDataIndex(ticket);
    }
    
    if(trailingIndex == -1)
        return;
    
    // If break-even already activated, skip
    if(positionTrailingData[trailingIndex].breakEvenActivated)
        return;
    
    double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
    double profitPoints = 0.0;
    
    // Calculate profit in points
    if(posType == POSITION_TYPE_BUY)
    {
        profitPoints = (currentPrice - openPrice) / point;
    }
    else
    {
        profitPoints = (openPrice - currentPrice) / point;
    }
    
    // Check if price has moved enough points in favor to activate break-even
    if(profitPoints >= BreakEvenPoints)
    {
        // Move stop loss to break-even (entry price)
        double breakEvenSL = NormalizeDouble(openPrice, _Digits);
        
        // Validate stop loss distance
        double minStopLevel = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * point;
        
        if(posType == POSITION_TYPE_BUY)
        {
            // For buy, SL should be at or below entry price
            if((currentPrice - breakEvenSL) < minStopLevel)
                breakEvenSL = currentPrice - minStopLevel;
            
            // Only set break-even if current SL is below entry price or no SL exists
            if(currentSL == 0 || currentSL < openPrice)
            {
                if(trade.PositionModify(ticket, breakEvenSL, currentTP))
                {
                    positionTrailingData[trailingIndex].breakEvenActivated = true;
                    if(DebugMode)
                        Print("💰 BREAK-EVEN ACTIVATED | Position #", ticket, " (BUY) | SL moved to entry: ", breakEvenSL, " | Profit: ", profitPoints, " points");
                    positionTrailingData[trailingIndex].lastUpdate = TimeCurrent();
                }
            }
        }
        else // SELL
        {
            // For sell, SL should be at or above entry price
            if((breakEvenSL - currentPrice) < minStopLevel)
                breakEvenSL = currentPrice + minStopLevel;
            
            // Only set break-even if current SL is above entry price or no SL exists
            if(currentSL == 0 || currentSL > openPrice)
            {
                if(trade.PositionModify(ticket, breakEvenSL, currentTP))
                {
                    positionTrailingData[trailingIndex].breakEvenActivated = true;
                    if(DebugMode)
                        Print("💰 BREAK-EVEN ACTIVATED | Position #", ticket, " (SELL) | SL moved to entry: ", breakEvenSL, " | Profit: ", profitPoints, " points");
                    positionTrailingData[trailingIndex].lastUpdate = TimeCurrent();
                }
            }
        }
    }
}

//+------------------------------------------------------------------+
//| Apply trailing stop                                              |
//+------------------------------------------------------------------+
void ApplyTrailingStop(ulong ticket)
{
    if(!positionInfo.SelectByTicket(ticket))
        return;
    
    double openPrice = positionInfo.PriceOpen();
    double currentPrice = positionInfo.PriceCurrent();
    double currentSL = positionInfo.StopLoss();
    double currentTP = positionInfo.TakeProfit();
    ENUM_POSITION_TYPE posType = positionInfo.PositionType();
    
    // Find trailing data for this position
    int trailingIndex = FindTrailingDataIndex(ticket);
    if(trailingIndex == -1)
    {
        InitializeTrailingData(ticket, posType, openPrice);
        trailingIndex = FindTrailingDataIndex(ticket);
    }
    
    if(trailingIndex == -1)
        return;
    
    double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
    double profitPoints = 0.0;
    
    // Calculate profit in points
    if(posType == POSITION_TYPE_BUY)
    {
        profitPoints = (currentPrice - openPrice) / point;
        
        // Update highest price
        if(currentPrice > positionTrailingData[trailingIndex].highestPrice)
            positionTrailingData[trailingIndex].highestPrice = currentPrice;
    }
    else
    {
        profitPoints = (openPrice - currentPrice) / point;
        
        // Update lowest price
        if(currentPrice < positionTrailingData[trailingIndex].lowestPrice || positionTrailingData[trailingIndex].lowestPrice == 0)
            positionTrailingData[trailingIndex].lowestPrice = currentPrice;
    }
    
    // Check if minimum points reached
    if(profitPoints < TrailingMinPoints)
        return;
    
    // Activate trailing
    positionTrailingData[trailingIndex].trailingActivated = true;
    
    // Calculate new stop loss
    double newSL = 0.0;
    
    if(posType == POSITION_TYPE_BUY)
    {
        newSL = currentPrice - TrailingStepPoints * point;
        
        // If no SL exists, set it. Otherwise, only update if new SL is better
        if(currentSL == 0)
        {
            // No SL exists, set initial trailing SL
            newSL = NormalizeDouble(newSL, _Digits);
            
            // Validate stop loss distance
            double minStopLevel = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * point;
            if((currentPrice - newSL) < minStopLevel)
                newSL = currentPrice - minStopLevel;
            
            if(trade.PositionModify(ticket, newSL, currentTP))
            {
                if(DebugMode)
                    Print("📈 TRAILING STOP SET | Position #", ticket, " (BUY) | SL: ", newSL);
                positionTrailingData[trailingIndex].lastUpdate = TimeCurrent();
            }
        }
        else if(newSL > currentSL && newSL < currentPrice)
        {
            // Update existing SL if new one is better
            newSL = NormalizeDouble(newSL, _Digits);
            
            // Validate stop loss distance
            double minStopLevel = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * point;
            if((currentPrice - newSL) < minStopLevel)
                newSL = currentPrice - minStopLevel;
            
            if(trade.PositionModify(ticket, newSL, currentTP))
            {
                if(DebugMode)
                    Print("📈 TRAILING STOP UPDATED | Position #", ticket, " (BUY) | SL: ", currentSL, " → ", newSL);
                positionTrailingData[trailingIndex].lastUpdate = TimeCurrent();
            }
        }
    }
    else
    {
        newSL = currentPrice + TrailingStepPoints * point;
        
        // If no SL exists, set it. Otherwise, only update if new SL is better
        if(currentSL == 0)
        {
            // No SL exists, set initial trailing SL
            newSL = NormalizeDouble(newSL, _Digits);
            
            // Validate stop loss distance
            double minStopLevel = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * point;
            if((newSL - currentPrice) < minStopLevel)
                newSL = currentPrice + minStopLevel;
            
            if(trade.PositionModify(ticket, newSL, currentTP))
            {
                if(DebugMode)
                    Print("📈 TRAILING STOP SET | Position #", ticket, " (SELL) | SL: ", newSL);
                positionTrailingData[trailingIndex].lastUpdate = TimeCurrent();
            }
        }
        else if((newSL < currentSL || currentSL == 0) && newSL > currentPrice)
        {
            // Update existing SL if new one is better
            newSL = NormalizeDouble(newSL, _Digits);
            
            // Validate stop loss distance
            double minStopLevel = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * point;
            if((newSL - currentPrice) < minStopLevel)
                newSL = currentPrice + minStopLevel;
            
            if(trade.PositionModify(ticket, newSL, currentTP))
            {
                if(DebugMode)
                    Print("📈 TRAILING STOP UPDATED | Position #", ticket, " (SELL) | SL: ", currentSL, " → ", newSL);
                positionTrailingData[trailingIndex].lastUpdate = TimeCurrent();
            }
        }
    }
}

//+------------------------------------------------------------------+
//| Initialize trailing data for a position                           |
//+------------------------------------------------------------------+
void InitializeTrailingData(ulong ticket, ENUM_POSITION_TYPE posType, double entryPrice)
{
    int index = FindTrailingDataIndex(ticket);
    
    if(index == -1)
    {
        // Add new trailing data
        int size = ArraySize(positionTrailingData);
        ArrayResize(positionTrailingData, size + 1);
        index = size;
    }
    
    positionTrailingData[index].ticket = ticket;
    positionTrailingData[index].trailingActivated = false;
    positionTrailingData[index].breakEvenActivated = false;
    positionTrailingData[index].lastUpdate = TimeCurrent();
    
    if(posType == POSITION_TYPE_BUY)
    {
        positionTrailingData[index].highestPrice = entryPrice;
        positionTrailingData[index].lowestPrice = 0.0;
    }
    else
    {
        positionTrailingData[index].lowestPrice = entryPrice;
        positionTrailingData[index].highestPrice = 0.0;
    }
}

//+------------------------------------------------------------------+
//| Find trailing data index by ticket                               |
//+------------------------------------------------------------------+
int FindTrailingDataIndex(ulong ticket)
{
    for(int i = 0; i < ArraySize(positionTrailingData); i++)
    {
        if(positionTrailingData[i].ticket == ticket)
            return i;
    }
    return -1;
}

//+------------------------------------------------------------------+
//| Remove trailing data for a position                              |
//+------------------------------------------------------------------+
void RemoveTrailingData(ulong ticket)
{
    int index = FindTrailingDataIndex(ticket);
    if(index == -1)
        return;
    
    int size = ArraySize(positionTrailingData);
    for(int i = index; i < size - 1; i++)
    {
        positionTrailingData[i] = positionTrailingData[i + 1];
    }
    ArrayResize(positionTrailingData, size - 1);
}

//+------------------------------------------------------------------+
//| Calculate lot size based on risk method                          |
//+------------------------------------------------------------------+
double CalculateLotSize(double entryPrice, double stopLossPrice)
{
    double riskAmount = 0.0;
    double accountBalance = AccountInfoDouble(ACCOUNT_BALANCE);
    double accountEquity = AccountInfoDouble(ACCOUNT_EQUITY);
    
    switch(RiskMethod)
    {
        case RISK_PERCENT_BALANCE:
            riskAmount = accountBalance * RiskPercent / 100.0;
            break;
        case RISK_PERCENT_EQUITY:
            riskAmount = accountEquity * RiskPercent / 100.0;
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
    double stopLossPoints = MathAbs(entryPrice - stopLossPrice) / SymbolInfoDouble(_Symbol, SYMBOL_POINT);
    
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
//| Check if trading is allowed today                                |
//+------------------------------------------------------------------+
bool CanTradeToday()
{
    MqlDateTime dt;
    TimeToStruct(TimeCurrent(), dt);
    
    switch(dt.day_of_week)
    {
        case 0: return TradeSunday;
        case 1: return TradeMonday;
        case 2: return TradeTuesday;
        case 3: return TradeWednesday;
        case 4: return TradeThursday;
        case 5: return TradeFriday;
        case 6: return TradeSaturday;
        default: return false;
    }
}

//+------------------------------------------------------------------+
//| Check if current time is within trading hours                   |
//+------------------------------------------------------------------+
bool IsWithinTradingHours()
{
    if(!UseTradingHours)
        return true;
    
    MqlDateTime dt;
    TimeToStruct(TimeGMT(), dt);
    
    int currentMinutes = dt.hour * 60 + dt.min;
    int startMinutes = TradingStartHour * 60 + TradingStartMinute;
    int endMinutes = TradingEndHour * 60 + TradingEndMinute;
    
    // Handle overnight sessions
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
//| Check if it's news time (simplified check)                      |
//+------------------------------------------------------------------+
bool IsNewsTime()
{
    // Note: This is a simplified implementation
    // In a real scenario, you would integrate with a news calendar API
    // For now, we'll implement basic time-based checks for common news events
    
    MqlDateTime dt;
    TimeToStruct(TimeGMT(), dt);
    
    // Non-Farm Payrolls (first Friday of the month, 12:30 GMT)
    if(AvoidNFP && dt.day_of_week == 5 && dt.day <= 7 && dt.hour == 12 && dt.min >= 30 - NewsAvoidMinutesBefore && dt.min <= 30 + NewsAvoidMinutesAfter)
        return true;
    
    // FOMC meetings (typically 18:00 GMT, but varies)
    if(AvoidFOMC && dt.hour >= 18 - (NewsAvoidMinutesBefore / 60) && dt.hour <= 19 + (NewsAvoidMinutesAfter / 60))
        return true;
    
    // CPI releases (typically 12:30 GMT, mid-month)
    if(AvoidCPI && dt.day >= 10 && dt.day <= 15 && dt.hour == 12 && dt.min >= 30 - NewsAvoidMinutesBefore && dt.min <= 30 + NewsAvoidMinutesAfter)
        return true;
    
    // JOLTS reports (first Tuesday after first Friday, 14:00 GMT)
    if(AvoidJOLTS && dt.day_of_week == 2 && dt.day >= 8 && dt.day <= 14 && dt.hour == 14 && dt.min >= 0 - NewsAvoidMinutesBefore && dt.min <= 0 + NewsAvoidMinutesAfter)
        return true;
    
    // Interest rate decisions (typically 18:00 or 19:00 GMT)
    if(AvoidInterestRates && (dt.hour == 18 || dt.hour == 19))
        return true;
    
    return false;
}

//+------------------------------------------------------------------+
//| Check if it's a bank holiday                                     |
//+------------------------------------------------------------------+
bool IsBankHoliday()
{
    if(!UseBankHolidaysFilter)
        return false;
    
    MqlDateTime dt;
    TimeToStruct(TimeCurrent(), dt);
    
    // New Year's Day (January 1)
    if(AvoidNewYear && dt.mon == 1 && dt.day == 1)
        return true;
    
    // Christmas (December 25)
    if(AvoidChristmas && dt.mon == 12 && dt.day == 25)
        return true;
    
    // Note: Easter, Good Friday, Thanksgiving calculations are complex
    // This is a simplified version - you may want to use a proper calendar library
    
    return false;
}

//+------------------------------------------------------------------+
//| Update position counts                                           |
//+------------------------------------------------------------------+
void UpdatePositionCounts()
{
    totalOpenPositions = 0;
    
    for(int i = 0; i < PositionsTotal(); i++)
    {
        if(positionInfo.SelectByIndex(i))
        {
            if(positionInfo.Symbol() == _Symbol && positionInfo.Magic() == MagicNumber)
                totalOpenPositions++;
        }
    }
    
    // Clean up trailing data for closed positions
    for(int i = ArraySize(positionTrailingData) - 1; i >= 0; i--)
    {
        if(!PositionSelectByTicket(positionTrailingData[i].ticket))
        {
            RemoveTrailingData(positionTrailingData[i].ticket);
        }
    }
}

//+------------------------------------------------------------------+
//| Reset daily and weekly tracking                                  |
//+------------------------------------------------------------------+
void ResetDailyWeeklyTracking()
{
    MqlDateTime dt;
    TimeToStruct(TimeCurrent(), dt);
    
    // Reset daily tracking
    if(GetDayOfMonth(lastDailyReset) != dt.day)
    {
        lastDailyReset = TimeCurrent();
        dailyProfit = 0.0;
        dailyBalance = AccountInfoDouble(ACCOUNT_BALANCE);
    }
    
    // Reset weekly tracking
    if(GetDayOfWeek(lastWeeklyReset) != dt.day_of_week || GetDayOfMonth(lastWeeklyReset) != dt.day)
    {
        lastWeeklyReset = TimeCurrent();
        weeklyProfit = 0.0;
        weeklyBalance = AccountInfoDouble(ACCOUNT_BALANCE);
    }
}

//+------------------------------------------------------------------+
//| Update daily and weekly tracking                                 |
//+------------------------------------------------------------------+
void UpdateDailyWeeklyTracking()
{
    double currentBalance = AccountInfoDouble(ACCOUNT_BALANCE);
    
    if(dailyBalance > 0)
        dailyProfit = currentBalance - dailyBalance;
    
    if(weeklyBalance > 0)
        weeklyProfit = currentBalance - weeklyBalance;
}

//+------------------------------------------------------------------+
//| Check if volume is sufficient (trending vs consolidation)        |
//+------------------------------------------------------------------+
bool IsVolumeSufficient()
{
    if(volumeHandle == INVALID_HANDLE)
    {
        if(DebugMode)
            Print("⚠️ Volume indicator handle invalid - allowing trade");
        return true;  // Allow trade if volume indicator not available
    }
    
    // Copy volume data - need current volume and average volume
    if(CopyBuffer(volumeHandle, 0, 0, VolumePeriod + 1, volumeBuffer) <= 0)
    {
        if(DebugMode)
            Print("⚠️ Failed to copy volume buffer - allowing trade");
        return true;  // Allow trade if can't get volume data
    }
    
    // Get current volume (bar 0) - convert from double to long
    long currentVolume = (long)volumeBuffer[0];
    
    // Calculate average volume over the specified period
    double totalVolume = 0;
    for(int i = 1; i <= VolumePeriod; i++)  // Start from bar 1 to exclude current bar
    {
        totalVolume += volumeBuffer[i];
    }
    
    double averageVolume = totalVolume / VolumePeriod;
    
    // Check if current volume is above the minimum threshold (% of average)
    // Lower threshold = less strict (allows more trades)
    // Higher threshold = more strict (blocks more trades)
    double minimumVolume = averageVolume * (VolumeMinimumPercent / 100.0);
    
    // Volume is sufficient if it's NOT too low (above minimum threshold)
    // This blocks consolidation (very low volume) but allows normal trading
    bool volumeSufficient = currentVolume >= minimumVolume;
    
    if(DebugMode)
    {
        Print("📊 Volume Check:");
        Print("   Current Volume: ", currentVolume);
        Print("   Average Volume (", VolumePeriod, " bars): ", (long)averageVolume);
        Print("   Minimum Required: ", (long)minimumVolume, " (", VolumeMinimumPercent, "% of average)");
        Print("   Current vs Minimum: ", DoubleToString((currentVolume / averageVolume) * 100.0, 1), "% of average");
        Print("   Result: ", (volumeSufficient ? "SUFFICIENT (Not consolidation)" : "INSUFFICIENT (Consolidation detected)"));
    }
    
    return volumeSufficient;
}

//+------------------------------------------------------------------+
//| Check drawdown limits                                            |
//+------------------------------------------------------------------+
bool CheckDrawdownLimits()
{
    if(UseDailyDrawdownLimit)
    {
        double dailyDrawdown = -dailyProfit;
        
        if(dailyDrawdown >= DailyDrawdownAmount)
        {
            Print("⚠️ Daily drawdown limit reached: ", dailyDrawdown);
            CloseAllPositions();
            return true;
        }
    }
    
    if(UseWeeklyDrawdownLimit)
    {
        double weeklyDrawdown = -weeklyProfit;
        
        if(weeklyDrawdown >= WeeklyDrawdownAmount)
        {
            Print("⚠️ Weekly drawdown limit reached: ", weeklyDrawdown);
            CloseAllPositions();
            return true;
        }
    }
    
    return false;
}

//+------------------------------------------------------------------+
//| Close all positions                                              |
//+------------------------------------------------------------------+
void CloseAllPositions()
{
    int closedCount = 0;
    // Close positions in reverse order to avoid index issues
    for(int i = PositionsTotal() - 1; i >= 0; i--)
    {
        if(positionInfo.SelectByIndex(i))
        {
            if(positionInfo.Symbol() == _Symbol && positionInfo.Magic() == MagicNumber)
            {
                ulong ticket = positionInfo.Ticket();
                ENUM_POSITION_TYPE posType = positionInfo.PositionType();
                double positionProfit = positionInfo.Profit();
                
                // Close position immediately (synchronous operation)
                if(trade.PositionClose(ticket))
                {
                    closedCount++;
                    if(DebugMode)
                        Print("✅ POSITION CLOSED IMMEDIATELY | Ticket: #", ticket, " | Type: ", EnumToString(posType), " | Profit: ", positionProfit);
                    RemoveTrailingData(ticket);
                }
                else
                {
                    Print("❌ FAILED to close position #", ticket, ": ", trade.ResultRetcodeDescription());
                }
            }
        }
    }
    
    if(DebugMode && closedCount > 0)
        Print("📊 IMMEDIATELY Closed ", closedCount, " position(s) - Opening new position now");
}

//+------------------------------------------------------------------+
//| Update MA lines on chart                                         |
//+------------------------------------------------------------------+
void UpdateMALines()
{
    // Update every second to keep lines smooth
    if(TimeCurrent() - lastMALineUpdate < 1)
        return;
    
    lastMALineUpdate = TimeCurrent();
    
    // Copy indicator data
    double ema9Value = 0, ma21Value = 0, ema50Value = 0, ema200Value = 0;
    
    // Get EMA9 value
    if(CopyBuffer(ema9Handle, 0, 0, 1, ema9Buffer) > 0)
        ema9Value = ema9Buffer[0];
    
    // Get MA21 value
    if(CopyBuffer(ma21Handle, 0, 0, 1, ma21Buffer) > 0)
        ma21Value = ma21Buffer[0];
    
    // Get EMA50 value (if trend filter enabled)
    if(UseTrendFilter && ema50Handle != INVALID_HANDLE)
    {
        if(CopyBuffer(ema50Handle, 0, 0, 1, ema50Buffer) > 0)
            ema50Value = ema50Buffer[0];
    }
    
    // Get EMA200 value (if trend filter enabled)
    if(UseTrendFilter && ema200Handle != INVALID_HANDLE)
    {
        if(CopyBuffer(ema200Handle, 0, 0, 1, ema200Buffer) > 0)
            ema200Value = ema200Buffer[0];
    }
    
    datetime currentTime = iTime(_Symbol, TradingTimeframe, 0);
    datetime previousTime = iTime(_Symbol, TradingTimeframe, 1);
    
    // Draw EMA9 line
    if(ema9Value > 0)
    {
        if(ObjectFind(0, ema9LineName) < 0)
        {
            ObjectCreate(0, ema9LineName, OBJ_TREND, 0, previousTime, ema9Value, currentTime, ema9Value);
            ObjectSetInteger(0, ema9LineName, OBJPROP_COLOR, EMA9_Color);
            ObjectSetInteger(0, ema9LineName, OBJPROP_WIDTH, MALineWidth);
            ObjectSetInteger(0, ema9LineName, OBJPROP_STYLE, STYLE_SOLID);
            ObjectSetInteger(0, ema9LineName, OBJPROP_RAY_RIGHT, true);
            ObjectSetString(0, ema9LineName, OBJPROP_TEXT, "EMA 9");
        }
        else
        {
            // Update existing trend line
            ObjectSetInteger(0, ema9LineName, OBJPROP_TIME, 0, previousTime);
            ObjectSetDouble(0, ema9LineName, OBJPROP_PRICE, 0, ema9Value);
            ObjectSetInteger(0, ema9LineName, OBJPROP_TIME, 1, currentTime);
            ObjectSetDouble(0, ema9LineName, OBJPROP_PRICE, 1, ema9Value);
        }
    }
    
    // Draw MA21 line
    if(ma21Value > 0)
    {
        if(ObjectFind(0, ma21LineName) < 0)
        {
            ObjectCreate(0, ma21LineName, OBJ_TREND, 0, previousTime, ma21Value, currentTime, ma21Value);
            ObjectSetInteger(0, ma21LineName, OBJPROP_COLOR, MA21_Color);
            ObjectSetInteger(0, ma21LineName, OBJPROP_WIDTH, MALineWidth);
            ObjectSetInteger(0, ma21LineName, OBJPROP_STYLE, STYLE_SOLID);
            ObjectSetInteger(0, ma21LineName, OBJPROP_RAY_RIGHT, true);
            ObjectSetString(0, ma21LineName, OBJPROP_TEXT, "MA 21");
        }
        else
        {
            // Update existing trend line
            ObjectSetInteger(0, ma21LineName, OBJPROP_TIME, 0, previousTime);
            ObjectSetDouble(0, ma21LineName, OBJPROP_PRICE, 0, ma21Value);
            ObjectSetInteger(0, ma21LineName, OBJPROP_TIME, 1, currentTime);
            ObjectSetDouble(0, ma21LineName, OBJPROP_PRICE, 1, ma21Value);
        }
    }
    
    // Draw EMA50 line (if trend filter enabled)
    if(UseTrendFilter && ema50Value > 0)
    {
        if(ObjectFind(0, ema50LineName) < 0)
        {
            ObjectCreate(0, ema50LineName, OBJ_TREND, 0, previousTime, ema50Value, currentTime, ema50Value);
            ObjectSetInteger(0, ema50LineName, OBJPROP_COLOR, EMA50_Color);
            ObjectSetInteger(0, ema50LineName, OBJPROP_WIDTH, MALineWidth);
            ObjectSetInteger(0, ema50LineName, OBJPROP_STYLE, STYLE_SOLID);
            ObjectSetInteger(0, ema50LineName, OBJPROP_RAY_RIGHT, true);
            ObjectSetString(0, ema50LineName, OBJPROP_TEXT, "EMA 50 (Trend)");
        }
        else
        {
            // Update existing trend line
            ObjectSetInteger(0, ema50LineName, OBJPROP_TIME, 0, previousTime);
            ObjectSetDouble(0, ema50LineName, OBJPROP_PRICE, 0, ema50Value);
            ObjectSetInteger(0, ema50LineName, OBJPROP_TIME, 1, currentTime);
            ObjectSetDouble(0, ema50LineName, OBJPROP_PRICE, 1, ema50Value);
        }
    }
    
    // Draw EMA200 line (if trend filter enabled)
    if(UseTrendFilter && ema200Value > 0)
    {
        if(ObjectFind(0, ema200LineName) < 0)
        {
            ObjectCreate(0, ema200LineName, OBJ_TREND, 0, previousTime, ema200Value, currentTime, ema200Value);
            ObjectSetInteger(0, ema200LineName, OBJPROP_COLOR, EMA200_Color);
            ObjectSetInteger(0, ema200LineName, OBJPROP_WIDTH, MALineWidth);
            ObjectSetInteger(0, ema200LineName, OBJPROP_STYLE, STYLE_SOLID);
            ObjectSetInteger(0, ema200LineName, OBJPROP_RAY_RIGHT, true);
            ObjectSetString(0, ema200LineName, OBJPROP_TEXT, "EMA 200 (Trend)");
        }
        else
        {
            // Update existing trend line
            ObjectSetInteger(0, ema200LineName, OBJPROP_TIME, 0, previousTime);
            ObjectSetDouble(0, ema200LineName, OBJPROP_PRICE, 0, ema200Value);
            ObjectSetInteger(0, ema200LineName, OBJPROP_TIME, 1, currentTime);
            ObjectSetDouble(0, ema200LineName, OBJPROP_PRICE, 1, ema200Value);
        }
    }
    
    ChartRedraw();
}

//+------------------------------------------------------------------+
//| Trade transaction handler                                        |
//+------------------------------------------------------------------+
void OnTradeTransaction(const MqlTradeTransaction &trans,
                       const MqlTradeRequest &request,
                       const MqlTradeResult &result)
{
    // Update P&L tracking when positions are closed
    if(trans.type == TRADE_TRANSACTION_DEAL_ADD)
    {
        if(trans.deal_type == DEAL_TYPE_SELL || trans.deal_type == DEAL_TYPE_BUY)
        {
            double dealProfit = HistoryDealGetDouble(trans.deal, DEAL_PROFIT);
            if(dealProfit != 0)
            {
                dailyProfit += dealProfit;
                weeklyProfit += dealProfit;
                
                if(DebugMode)
                    Print("📊 Trade closed | Profit: ", dealProfit, " | Daily P&L: ", dailyProfit);
            }
        }
    }
}

//+------------------------------------------------------------------+
//| Helper function to get day of month                             |
//+------------------------------------------------------------------+
int GetDayOfMonth(datetime time)
{
    MqlDateTime dt;
    TimeToStruct(time, dt);
    return dt.day;
}

//+------------------------------------------------------------------+
//| Helper function to get day of week                              |
//+------------------------------------------------------------------+
int GetDayOfWeek(datetime time)
{
    MqlDateTime dt;
    TimeToStruct(time, dt);
    return dt.day_of_week;
}

//+------------------------------------------------------------------+

