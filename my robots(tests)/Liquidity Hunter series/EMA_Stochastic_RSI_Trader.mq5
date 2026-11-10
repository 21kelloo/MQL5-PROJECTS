//+------------------------------------------------------------------+
//|                                      EMA_Stochastic_RSI_Trader.mq5 |
//|                                  Copyright 2024, MetaQuotes Ltd. |
//|                                             https://www.mql5.com |
//+------------------------------------------------------------------+
#property copyright "Copyright 2024, MetaQuotes Ltd."
#property link      "https://www.mql5.com"
#property version   "1.00"
#property description "EMA Trend Filter + Stochastic Pullback + RSI Momentum EA"
#property description "Buy: EMA50>EMA200, Price pullback near EMA50, Stochastic oversold curl up, RSI>50, Candle close above EMA50"
#property description "Sell: EMA50<EMA200, Price pullback near EMA50, Stochastic overbought curl down, RSI<50, Candle close below EMA50"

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

// Enum for signal invalidation confirmation method
enum ENUM_INVALIDATION_METHOD
{
    INVALIDATION_ONE_CANDLE,   // Wait for 1 candle confirmation
    INVALIDATION_TWO_CANDLES   // Wait for 2 candles confirmation
};

//--- Input Parameters
input group "=== EMA SETTINGS ==="
input int EMA50_Period = 50;                 // EMA 50 Period
input int EMA200_Period = 200;               // EMA 200 Period
input ENUM_APPLIED_PRICE EMA_AppliedPrice = PRICE_CLOSE;  // EMA Applied Price

input group "=== STOCHASTIC SETTINGS ==="
input int Stochastic_K_Period = 14;          // Stochastic %K Period
input int Stochastic_D_Period = 3;           // Stochastic %D Period
input int Stochastic_Slowing = 3;            // Stochastic Slowing
input int Stochastic_Overbought = 80;        // Stochastic Overbought Level
input int Stochastic_Oversold = 20;          // Stochastic Oversold Level

input group "=== RSI SETTINGS ==="
input int RSI_Period = 14;                   // RSI Period
input ENUM_APPLIED_PRICE RSI_AppliedPrice = PRICE_CLOSE;  // RSI Applied Price
input int RSI_Level = 50;                    // RSI Mid Level (50)

input group "=== TRADING SETTINGS ==="
input ENUM_TIMEFRAMES TradingTimeframe = PERIOD_M5;  // Trading Timeframe (5 minutes)
input int MaxOpenPositions = 1;              // Maximum open positions

input group "=== RISK MANAGEMENT ==="
input ENUM_RISK_METHOD RiskMethod = RISK_PERCENT_BALANCE;  // Risk Method
input double RiskPercent = 1.0;             // Risk per trade as % (balance or equity)
input double FixedLotSize = 2.0;             // Fixed lot size
input double FixedRiskAmount = 100.0;        // Fixed risk amount in account currency
input int StopLossPoints = 10;               // Stop Loss in points (pips)
input int TakeProfitPoints = 15;             // Take Profit in points (pips)

input group "=== TRAILING STOP SETTINGS ==="
input bool UseTrailingStop = true;           // Enable trailing stop
input int TrailingMinPoints = 100;            // Minimum points for trailing
input int TrailingStepPoints = 10;            // Trailing step in points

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

input group "=== SIGNAL INVALIDATION & SCALING ==="
input bool UseSignalInvalidationExit = true;  // Exit when signal becomes invalid
input ENUM_INVALIDATION_METHOD InvalidationMethod = INVALIDATION_ONE_CANDLE;  // Invalidation confirmation method
input bool AllowPositionScaling = true;        // Add positions when signal is still valid
input int MaxScalingPositions = 3;            // Maximum positions per signal (scaling)

input group "=== EA IDENTIFICATION ==="
input int MagicNumber = 123458;              // EA Magic Number
input bool DebugMode = true;                 // Enable debug mode

input group "=== MODERN DASHBOARD ==="
input bool ShowDashboard = true;             // Show Modern Dashboard
input ENUM_BASE_CORNER DashboardCorner = CORNER_LEFT_UPPER;  // Dashboard Corner Position
input int DashboardOffsetX = 30;            // Dashboard X Offset
input int DashboardOffsetY = 50;            // Dashboard Y Offset

//--- Global Variables
CTrade trade;
CPositionInfo positionInfo;
COrderInfo orderInfo;
CSymbolInfo symbolInfo;

// Indicator handles
int ema50Handle = INVALID_HANDLE;
int ema200Handle = INVALID_HANDLE;
int stochasticHandle = INVALID_HANDLE;
int rsiHandle = INVALID_HANDLE;

// Indicator buffers
double ema50Buffer[];
double ema200Buffer[];
double stochasticMainBuffer[];
double stochasticSignalBuffer[];
double rsiBuffer[];

// Trading state
bool lastSignalWasBuy = false;
bool lastSignalWasSell = false;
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

// Dashboard variables
datetime lastDashboardUpdate = 0;
int sessionTrades = 0;
int sessionWins = 0;
int sessionLosses = 0;
double sessionProfit = 0.0;
double sessionStartBalance = 0.0;

// Trailing stop tracking for each position
struct PositionTrailingData
{
    ulong ticket;
    double highestPrice;      // For buy positions
    double lowestPrice;       // For sell positions
    bool trailingActivated;   // Whether trailing has been activated
    datetime lastUpdate;
    bool signalInvalidationDetected;  // Signal invalidation detected
    datetime invalidationCandleTime;  // Candle time when invalidation was detected
    int invalidationCandleCount;      // Number of candles waited for confirmation
};

PositionTrailingData positionTrailingData[];

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
{
    Print("╔════════════════════════════════════════════════════════════╗");
    Print("║   EMA + STOCHASTIC + RSI TRADER EA - INITIALIZED        ║");
    Print("╠════════════════════════════════════════════════════════════╣");
    Print("║  Magic Number: ", MagicNumber);
    Print("║  Debug Mode: ", (DebugMode ? "ENABLED ✓" : "DISABLED"));
    Print("╠════════════════════════════════════════════════════════════╣");
    Print("║  Indicator Settings:");
    Print("║    EMA 50: Period=", EMA50_Period);
    Print("║    EMA 200: Period=", EMA200_Period);
    Print("║    Stochastic: K=", Stochastic_K_Period, " D=", Stochastic_D_Period, " Slowing=", Stochastic_Slowing);
    Print("║    RSI: Period=", RSI_Period, " | Level=", RSI_Level);
    Print("║  Trading Timeframe: ", EnumToString(TradingTimeframe));
    Print("║  Max Positions: ", MaxOpenPositions);
    Print("║  Risk Method: ", EnumToString(RiskMethod));
    Print("║  Stop Loss: ", StopLossPoints, " points | Take Profit: ", TakeProfitPoints, " points");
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
    
    // Initialize EMA 50 indicator
    ema50Handle = iMA(_Symbol, TradingTimeframe, EMA50_Period, 0, MODE_EMA, EMA_AppliedPrice);
    if(ema50Handle == INVALID_HANDLE)
    {
        Print("❌ Failed to create EMA 50 indicator handle");
        return(INIT_FAILED);
    }
    
    ArraySetAsSeries(ema50Buffer, true);
    Print("✅ EMA 50 indicator initialized successfully");
    
    // Initialize EMA 200 indicator
    ema200Handle = iMA(_Symbol, TradingTimeframe, EMA200_Period, 0, MODE_EMA, EMA_AppliedPrice);
    if(ema200Handle == INVALID_HANDLE)
    {
        Print("❌ Failed to create EMA 200 indicator handle");
        return(INIT_FAILED);
    }
    
    ArraySetAsSeries(ema200Buffer, true);
    Print("✅ EMA 200 indicator initialized successfully");
    
    // Initialize Stochastic indicator
    stochasticHandle = iStochastic(_Symbol, TradingTimeframe, 
                                    Stochastic_K_Period, 
                                    Stochastic_D_Period, 
                                    Stochastic_Slowing, 
                                    MODE_SMA, STO_LOWHIGH);
    if(stochasticHandle == INVALID_HANDLE)
    {
        Print("❌ Failed to create Stochastic indicator handle");
        return(INIT_FAILED);
    }
    
    ArraySetAsSeries(stochasticMainBuffer, true);
    ArraySetAsSeries(stochasticSignalBuffer, true);
    Print("✅ Stochastic indicator initialized successfully");
    
    // Initialize RSI indicator
    rsiHandle = iRSI(_Symbol, TradingTimeframe, RSI_Period, RSI_AppliedPrice);
    if(rsiHandle == INVALID_HANDLE)
    {
        Print("❌ Failed to create RSI indicator handle");
        return(INIT_FAILED);
    }
    
    ArraySetAsSeries(rsiBuffer, true);
    Print("✅ RSI indicator initialized successfully");
    
    // Initialize daily/weekly tracking
    ResetDailyWeeklyTracking();
    
    // Initialize session data
    sessionStartBalance = AccountInfoDouble(ACCOUNT_BALANCE);
    
    Print("✅ EA initialized successfully");
    return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
    // Release indicator handles
    if(ema50Handle != INVALID_HANDLE)
        IndicatorRelease(ema50Handle);
    
    if(ema200Handle != INVALID_HANDLE)
        IndicatorRelease(ema200Handle);
    
    if(stochasticHandle != INVALID_HANDLE)
        IndicatorRelease(stochasticHandle);
    
    if(rsiHandle != INVALID_HANDLE)
        IndicatorRelease(rsiHandle);
    
    // Clean up dashboard
    CleanupModernDashboard();
    
    Print("EMA + Stochastic + RSI Trader EA Deinitialized. Reason: ", reason);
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
    
    // Check for new signals if we can open new positions
    // Only check on new bar formation (completed candle) - use bar 1 time
    datetime completedBarTime = iTime(_Symbol, TradingTimeframe, 1);
    if(completedBarTime != lastBarTime)
    {
        lastBarTime = completedBarTime;
        
        // Check if we can add more positions (considering scaling)
        int totalBuyPositions = CountPositionsByType(POSITION_TYPE_BUY);
        int totalSellPositions = CountPositionsByType(POSITION_TYPE_SELL);
        
        bool canAddBuyPositions = (totalBuyPositions == 0) || 
                                  (AllowPositionScaling && totalBuyPositions < MaxScalingPositions);
        bool canAddSellPositions = (totalSellPositions == 0) || 
                                   (AllowPositionScaling && totalSellPositions < MaxScalingPositions);
        
        if(canAddBuyPositions || canAddSellPositions)
        {
            CheckForSignals();
        }
    }
    
    // Update dashboard
    if(ShowDashboard)
        UpdateModernDashboard();
}

//+------------------------------------------------------------------+
//| Check for trading signals                                       |
//+------------------------------------------------------------------+
void CheckForSignals()
{
    // Copy indicator data - need at least 3 bars for pullback detection and Stochastic curl detection
    // Use bar 1 (completed candle) and previous bars for signal detection
    if(CopyBuffer(ema50Handle, 0, 0, 3, ema50Buffer) <= 0)
    {
        if(DebugMode)
            Print("❌ Failed to copy EMA 50 buffer");
        return;
    }
    
    if(CopyBuffer(ema200Handle, 0, 0, 2, ema200Buffer) <= 0)
    {
        if(DebugMode)
            Print("❌ Failed to copy EMA 200 buffer");
        return;
    }
    
    if(CopyBuffer(stochasticHandle, 0, 0, 3, stochasticMainBuffer) <= 0)
    {
        if(DebugMode)
            Print("❌ Failed to copy Stochastic main buffer");
        return;
    }
    
    if(CopyBuffer(stochasticHandle, 1, 0, 3, stochasticSignalBuffer) <= 0)
    {
        if(DebugMode)
            Print("❌ Failed to copy Stochastic signal buffer");
        return;
    }
    
    if(CopyBuffer(rsiHandle, 0, 0, 2, rsiBuffer) <= 0)
    {
        if(DebugMode)
            Print("❌ Failed to copy RSI buffer");
        return;
    }
    
    // IMPORTANT: Check on completed candles only (bar 1), not current forming candle (bar 0)
    // Get values from completed candle (bar 1) and previous candle (bar 2)
    double closedCandleClose = iClose(_Symbol, TradingTimeframe, 1);      // Completed candle close
    double closedCandleLow = iLow(_Symbol, TradingTimeframe, 1);          // Completed candle low
    double closedCandleHigh = iHigh(_Symbol, TradingTimeframe, 1);       // Completed candle high
    
    double previousCandleClose = iClose(_Symbol, TradingTimeframe, 2);    // Previous candle close
    double previousCandleLow = iLow(_Symbol, TradingTimeframe, 2);        // Previous candle low
    double previousCandleHigh = iHigh(_Symbol, TradingTimeframe, 2);      // Previous candle high
    
    // Get EMA values - bar 1 is completed candle, bar 2 is previous candle
    double closedEMA50 = ema50Buffer[1];      // EMA50 at completed candle
    double previousEMA50 = ema50Buffer[2];    // EMA50 at previous candle
    double closedEMA200 = ema200Buffer[1];    // EMA200 at completed candle
    
    // Get Stochastic values - use bar 1 (completed candle) and previous bars
    double closedStochastic = stochasticMainBuffer[1];      // Completed candle
    double closedPreviousStochastic = stochasticMainBuffer[2];  // Previous completed candle
    double closedPrevious2Stochastic = stochasticMainBuffer[2]; // Two candles ago
    
    // Get RSI for completed candle
    double closedRSI = rsiBuffer[1];
    
    // Reset signal flags if trend changes
    if(closedEMA50 <= closedEMA200 && lastSignalWasBuy)
        lastSignalWasBuy = false;
    if(closedEMA50 >= closedEMA200 && lastSignalWasSell)
        lastSignalWasSell = false;
    
    // Check for buy signal
    // Conditions: EMA50 > EMA200, Price tapped EMA50 (previous candle touched/was below EMA50),
    // Stochastic oversold and curling up, RSI > 50, Candle closes above EMA50
    if(closedEMA50 > closedEMA200)  // Bullish trend
    {
        // Check if previous candle "tapped" EMA50 (price was at or below EMA50)
        // This shows the pullback happened
        bool priceTappedEMA50 = (previousCandleLow <= previousEMA50) || 
                                (previousCandleClose <= previousEMA50);
        
        // Check if current completed candle closed above EMA50 (pullback is over)
        bool candleClosesAboveEMA50 = closedCandleClose > closedEMA50;
        
        // Price must stay above EMA200
        bool priceAboveEMA200 = closedCandleClose > closedEMA200;
        
        // Check if Stochastic was oversold and is curling up
        bool stochasticOversoldCurlUp = (closedPrevious2Stochastic <= Stochastic_Oversold || 
                                        closedPreviousStochastic <= Stochastic_Oversold || 
                                        closedStochastic <= Stochastic_Oversold) && 
                                       (closedStochastic > closedPreviousStochastic);
        
        // Check if RSI is above 50
        bool rsiAbove50 = closedRSI > RSI_Level;
        
        if(priceTappedEMA50 && candleClosesAboveEMA50 && priceAboveEMA200 && 
           stochasticOversoldCurlUp && rsiAbove50)
        {
            // Check if we can add positions (scaling in)
            int buyPositionsCount = CountPositionsByType(POSITION_TYPE_BUY);
            
            if(buyPositionsCount == 0)
            {
                // No positions yet - open first position
                OpenBuyPosition();
                lastSignalWasBuy = true;
                lastSignalWasSell = false;
                if(DebugMode)
                {
                    Print("✅ BUY SIGNAL DETECTED:");
                    Print("   EMA50(", DoubleToString(closedEMA50, _Digits), ") > EMA200(", DoubleToString(closedEMA200, _Digits), ")");
                    Print("   Previous candle tapped EMA50: Low=", DoubleToString(previousCandleLow, _Digits), " | Close=", DoubleToString(previousCandleClose, _Digits), " | EMA50=", DoubleToString(previousEMA50, _Digits));
                    Print("   Current candle closed above EMA50: ", DoubleToString(closedCandleClose, _Digits), " > ", DoubleToString(closedEMA50, _Digits));
                    Print("   Stochastic: ", DoubleToString(closedPreviousStochastic, 2), " → ", DoubleToString(closedStochastic, 2), " (Oversold curl up)");
                    Print("   RSI: ", DoubleToString(closedRSI, 2), " > ", RSI_Level);
                }
            }
            else if(AllowPositionScaling && buyPositionsCount < MaxScalingPositions)
            {
                // Signal still valid - add another position (scaling in)
                OpenBuyPosition();
                if(DebugMode)
                {
                    Print("✅ SCALING IN - BUY POSITION ADDED:");
                    Print("   Current buy positions: ", buyPositionsCount, " | Adding position #", (buyPositionsCount + 1));
                    Print("   Signal still valid - Price: ", DoubleToString(closedCandleClose, _Digits), " | EMA50: ", DoubleToString(closedEMA50, _Digits), " | RSI: ", DoubleToString(closedRSI, 2));
                }
            }
        }
        else
        {
            // Reset buy flag if conditions no longer met
            if(lastSignalWasBuy && !candleClosesAboveEMA50)
                lastSignalWasBuy = false;
            
            if(DebugMode && previousCandleClose <= previousEMA50 && closedCandleClose > closedEMA50)
            {
                string reason = "";
                if(!priceTappedEMA50) reason += "Previous candle did not tap EMA50 (Low: " + DoubleToString(previousCandleLow, _Digits) + ", Close: " + DoubleToString(previousCandleClose, _Digits) + ", EMA50: " + DoubleToString(previousEMA50, _Digits) + ") | ";
                if(!priceAboveEMA200) reason += "Price not > EMA200 (" + DoubleToString(closedCandleClose, _Digits) + " <= " + DoubleToString(closedEMA200, _Digits) + ") | ";
                if(!stochasticOversoldCurlUp) reason += "Stochastic not oversold curl up (Prev: " + DoubleToString(closedPreviousStochastic, 2) + ", Curr: " + DoubleToString(closedStochastic, 2) + ") | ";
                if(!rsiAbove50) reason += "RSI not > 50 (" + DoubleToString(closedRSI, 2) + ")";
                Print("⚠️ BUY SIGNAL REJECTED: ", reason);
            }
        }
    }
    
    // Check for sell signal
    // Conditions: EMA50 < EMA200, Price tapped EMA50 (previous candle touched/was above EMA50),
    // Stochastic overbought and curling down, RSI < 50, Candle closes below EMA50
    if(closedEMA50 < closedEMA200)  // Bearish trend
    {
        // Check if previous candle "tapped" EMA50 (price was at or above EMA50)
        // This shows the pullback happened
        bool priceTappedEMA50 = (previousCandleHigh >= previousEMA50) || 
                                (previousCandleClose >= previousEMA50);
        
        // Check if current completed candle closed below EMA50 (pullback is over)
        bool candleClosesBelowEMA50 = closedCandleClose < closedEMA50;
        
        // Price must stay below EMA200
        bool priceBelowEMA200 = closedCandleClose < closedEMA200;
        
        // Check if Stochastic was overbought and is curling down
        bool stochasticOverboughtCurlDown = (closedPrevious2Stochastic >= Stochastic_Overbought || 
                                             closedPreviousStochastic >= Stochastic_Overbought || 
                                             closedStochastic >= Stochastic_Overbought) && 
                                            (closedStochastic < closedPreviousStochastic);
        
        // Check if RSI is below 50
        bool rsiBelow50 = closedRSI < RSI_Level;
        
        if(priceTappedEMA50 && candleClosesBelowEMA50 && priceBelowEMA200 && 
           stochasticOverboughtCurlDown && rsiBelow50)
        {
            // Check if we can add positions (scaling in)
            int sellPositionsCount = CountPositionsByType(POSITION_TYPE_SELL);
            
            if(sellPositionsCount == 0)
            {
                // No positions yet - open first position
                OpenSellPosition();
                lastSignalWasSell = true;
                lastSignalWasBuy = false;
                if(DebugMode)
                {
                    Print("✅ SELL SIGNAL DETECTED:");
                    Print("   EMA50(", DoubleToString(closedEMA50, _Digits), ") < EMA200(", DoubleToString(closedEMA200, _Digits), ")");
                    Print("   Previous candle tapped EMA50: High=", DoubleToString(previousCandleHigh, _Digits), " | Close=", DoubleToString(previousCandleClose, _Digits), " | EMA50=", DoubleToString(previousEMA50, _Digits));
                    Print("   Current candle closed below EMA50: ", DoubleToString(closedCandleClose, _Digits), " < ", DoubleToString(closedEMA50, _Digits));
                    Print("   Stochastic: ", DoubleToString(closedPreviousStochastic, 2), " → ", DoubleToString(closedStochastic, 2), " (Overbought curl down)");
                    Print("   RSI: ", DoubleToString(closedRSI, 2), " < ", RSI_Level);
                }
            }
            else if(AllowPositionScaling && sellPositionsCount < MaxScalingPositions)
            {
                // Signal still valid - add another position (scaling in)
                OpenSellPosition();
                if(DebugMode)
                {
                    Print("✅ SCALING IN - SELL POSITION ADDED:");
                    Print("   Current sell positions: ", sellPositionsCount, " | Adding position #", (sellPositionsCount + 1));
                    Print("   Signal still valid - Price: ", DoubleToString(closedCandleClose, _Digits), " | EMA50: ", DoubleToString(closedEMA50, _Digits), " | RSI: ", DoubleToString(closedRSI, 2));
                }
            }
        }
        else
        {
            // Reset sell flag if conditions no longer met
            if(lastSignalWasSell && !candleClosesBelowEMA50)
                lastSignalWasSell = false;
            
            if(DebugMode && previousCandleClose >= previousEMA50 && closedCandleClose < closedEMA50)
            {
                string reason = "";
                if(!priceTappedEMA50) reason += "Previous candle did not tap EMA50 (High: " + DoubleToString(previousCandleHigh, _Digits) + ", Close: " + DoubleToString(previousCandleClose, _Digits) + ", EMA50: " + DoubleToString(previousEMA50, _Digits) + ") | ";
                if(!priceBelowEMA200) reason += "Price not < EMA200 (" + DoubleToString(closedCandleClose, _Digits) + " >= " + DoubleToString(closedEMA200, _Digits) + ") | ";
                if(!stochasticOverboughtCurlDown) reason += "Stochastic not overbought curl down (Prev: " + DoubleToString(closedPreviousStochastic, 2) + ", Curr: " + DoubleToString(closedStochastic, 2) + ") | ";
                if(!rsiBelow50) reason += "RSI not < 50 (" + DoubleToString(closedRSI, 2) + ")";
                Print("⚠️ SELL SIGNAL REJECTED: ", reason);
            }
        }
    }
}

//+------------------------------------------------------------------+
//| Check if signal is still valid for existing position            |
//+------------------------------------------------------------------+
bool IsSignalStillValid(ENUM_POSITION_TYPE posType, double currentEMA50, double currentEMA200, 
                       double currentClose, double currentStochastic, double currentRSI)
{
    if(posType == POSITION_TYPE_BUY)
    {
        // For buy positions, signal is invalid if:
        // 1. Trend changed (EMA50 <= EMA200)
        // 2. Price closed below EMA50
        // 3. RSI dropped below 50
        if(currentEMA50 <= currentEMA200)
            return false;
        
        if(currentClose < currentEMA50)
            return false;
        
        if(currentRSI < RSI_Level)
            return false;
        
        return true;
    }
    else // POSITION_TYPE_SELL
    {
        // For sell positions, signal is invalid if:
        // 1. Trend changed (EMA50 >= EMA200)
        // 2. Price closed above EMA50
        // 3. RSI rose above 50
        if(currentEMA50 >= currentEMA200)
            return false;
        
        if(currentClose > currentEMA50)
            return false;
        
        if(currentRSI > RSI_Level)
            return false;
        
        return true;
    }
}

//+------------------------------------------------------------------+
//| Open Buy Position                                                |
//+------------------------------------------------------------------+
void OpenBuyPosition()
{
    double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
    double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
    
    // Calculate lot size
    double lotSize = CalculateLotSize(ask, ask - StopLossPoints * point);
    if(lotSize <= 0)
    {
        Print("❌ Invalid lot size calculated");
        return;
    }
    
    // Calculate stop loss
    double stopLoss = ask - StopLossPoints * point;
    stopLoss = NormalizeDouble(stopLoss, _Digits);
    
    // Calculate take profit
    double takeProfit = ask + TakeProfitPoints * point;
    takeProfit = NormalizeDouble(takeProfit, _Digits);
    
    // Open buy position
    if(trade.Buy(lotSize, _Symbol, ask, stopLoss, takeProfit, "EMA+Stoch+RSI Buy Signal"))
    {
        ulong ticket = trade.ResultOrder();
        Print("✅ BUY POSITION OPENED | Ticket: #", ticket, " | Price: ", ask, " | Lot: ", lotSize, " | SL: ", stopLoss, " | TP: ", takeProfit);
        
        // Initialize trailing data for this position
        InitializeTrailingData(ticket, POSITION_TYPE_BUY, ask);
        
        sessionTrades++;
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
    
    // Calculate lot size
    double lotSize = CalculateLotSize(bid, bid + StopLossPoints * point);
    if(lotSize <= 0)
    {
        Print("❌ Invalid lot size calculated");
        return;
    }
    
    // Calculate stop loss
    double stopLoss = bid + StopLossPoints * point;
    stopLoss = NormalizeDouble(stopLoss, _Digits);
    
    // Calculate take profit
    double takeProfit = bid - TakeProfitPoints * point;
    takeProfit = NormalizeDouble(takeProfit, _Digits);
    
    // Open sell position
    if(trade.Sell(lotSize, _Symbol, bid, stopLoss, takeProfit, "EMA+Stoch+RSI Sell Signal"))
    {
        ulong ticket = trade.ResultOrder();
        Print("✅ SELL POSITION OPENED | Ticket: #", ticket, " | Price: ", bid, " | Lot: ", lotSize, " | SL: ", stopLoss, " | TP: ", takeProfit);
        
        // Initialize trailing data for this position
        InitializeTrailingData(ticket, POSITION_TYPE_SELL, bid);
        
        sessionTrades++;
    }
    else
    {
        Print("❌ FAILED to open Sell position: ", trade.ResultRetcodeDescription());
    }
}

//+------------------------------------------------------------------+
//| Count positions by type                                          |
//+------------------------------------------------------------------+
int CountPositionsByType(ENUM_POSITION_TYPE posType)
{
    int count = 0;
    for(int i = 0; i < PositionsTotal(); i++)
    {
        if(positionInfo.SelectByIndex(i))
        {
            if(positionInfo.Symbol() == _Symbol && 
               positionInfo.Magic() == MagicNumber &&
               positionInfo.PositionType() == posType)
            {
                count++;
            }
        }
    }
    return count;
}

//+------------------------------------------------------------------+
//| Process existing positions                                       |
//+------------------------------------------------------------------+
void ProcessPositions()
{
    // Copy indicator data for signal validation
    if(CopyBuffer(ema50Handle, 0, 0, 3, ema50Buffer) <= 0)
        return;
    
    if(CopyBuffer(ema200Handle, 0, 0, 2, ema200Buffer) <= 0)
        return;
    
    if(CopyBuffer(stochasticHandle, 0, 0, 2, stochasticMainBuffer) <= 0)
        return;
    
    if(CopyBuffer(rsiHandle, 0, 0, 2, rsiBuffer) <= 0)
        return;
    
    // Get current completed candle values (bar 1)
    double closedCandleClose = iClose(_Symbol, TradingTimeframe, 1);
    double closedEMA50 = ema50Buffer[1];
    double closedEMA200 = ema200Buffer[1];
    double closedStochastic = stochasticMainBuffer[1];
    double closedRSI = rsiBuffer[1];
    
    // Get current candle time
    datetime currentCandleTime = iTime(_Symbol, TradingTimeframe, 1);
    
    for(int i = PositionsTotal() - 1; i >= 0; i--)
    {
        if(!positionInfo.SelectByIndex(i))
            continue;
        
        if(positionInfo.Symbol() != _Symbol)
            continue;
        
        if(positionInfo.Magic() != MagicNumber)
            continue;
        
        ulong ticket = positionInfo.Ticket();
        ENUM_POSITION_TYPE posType = positionInfo.PositionType();
        
        // Find trailing data for this position
        int trailingIndex = FindTrailingDataIndex(ticket);
        if(trailingIndex == -1)
        {
            InitializeTrailingData(ticket, posType, positionInfo.PriceOpen());
            trailingIndex = FindTrailingDataIndex(ticket);
        }
        
        if(trailingIndex == -1)
            continue;
        
        // Check signal invalidation exit if enabled
        if(UseSignalInvalidationExit)
        {
            bool signalStillValid = IsSignalStillValid(posType, closedEMA50, closedEMA200, closedCandleClose, closedStochastic, closedRSI);
            
            if(!signalStillValid)
            {
                // Signal invalidated - check if this is first detection or confirmation
                if(!positionTrailingData[trailingIndex].signalInvalidationDetected)
                {
                    // First detection - mark it and wait for candle(s) to close
                    positionTrailingData[trailingIndex].signalInvalidationDetected = true;
                    positionTrailingData[trailingIndex].invalidationCandleTime = currentCandleTime;
                    positionTrailingData[trailingIndex].invalidationCandleCount = 0;
                    
                    int candlesToWait = (InvalidationMethod == INVALIDATION_ONE_CANDLE) ? 1 : 2;
                    if(DebugMode)
                        Print("⚠️ [SIGNAL INVALIDATION] Position #", ticket, " - Signal invalidated. Waiting for ", candlesToWait, " candle(s) confirmation...");
                }
                else
                {
                    // Already detected - check if new candle(s) have formed
                    datetime newCandleTime = iTime(_Symbol, TradingTimeframe, 1);
                    int candlesToWait = (InvalidationMethod == INVALIDATION_ONE_CANDLE) ? 1 : 2;
                    
                    // Count how many candles have passed since invalidation was detected
                    if(newCandleTime > positionTrailingData[trailingIndex].invalidationCandleTime)
                    {
                        positionTrailingData[trailingIndex].invalidationCandleCount++;
                        
                        // Check if we've waited enough candles
                        if(positionTrailingData[trailingIndex].invalidationCandleCount >= candlesToWait)
                        {
                            // Get values from the most recent completed candle to confirm invalidation
                            double confirmClose = iClose(_Symbol, TradingTimeframe, 1);
                            double confirmEMA50 = ema50Buffer[1];
                            double confirmEMA200 = ema200Buffer[1];
                            double confirmRSI = rsiBuffer[1];
                            
                            // Final confirmation check
                            bool stillInvalid = !IsSignalStillValid(posType, confirmEMA50, confirmEMA200, confirmClose, closedStochastic, confirmRSI);
                            
                            if(stillInvalid)
                            {
                                // Signal still invalid after waiting - close position
                                if(trade.PositionClose(ticket))
                                {
                                    Print("⚠️ POSITION CLOSED | Ticket: #", ticket, " | Reason: Signal invalidated (confirmed after ", candlesToWait, " candle(s))");
                                    RemoveTrailingData(ticket);
                                    TrackClosedTrade(ticket, false);
                                    continue;
                                }
                            }
                            else
                            {
                                // Signal recovered during waiting period - reset invalidation flag
                                positionTrailingData[trailingIndex].signalInvalidationDetected = false;
                                positionTrailingData[trailingIndex].invalidationCandleTime = 0;
                                positionTrailingData[trailingIndex].invalidationCandleCount = 0;
                                if(DebugMode)
                                    Print("✅ [SIGNAL INVALIDATION] Position #", ticket, " - Signal recovered during waiting period, invalidation cancelled");
                            }
                        }
                    }
                }
            }
            else
            {
                // Signal is valid - reset invalidation flag if it was set
                if(positionTrailingData[trailingIndex].signalInvalidationDetected)
                {
                    positionTrailingData[trailingIndex].signalInvalidationDetected = false;
                    positionTrailingData[trailingIndex].invalidationCandleTime = 0;
                    positionTrailingData[trailingIndex].invalidationCandleCount = 0;
                    if(DebugMode)
                        Print("✅ [SIGNAL INVALIDATION] Position #", ticket, " - Signal recovered, invalidation cancelled");
                }
            }
        }
        
        // Apply trailing stop if enabled
        if(UseTrailingStop)
        {
            ApplyTrailingStop(ticket);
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
        
        // Ensure new SL is better than current SL
        if(newSL > currentSL && newSL < currentPrice)
        {
            newSL = NormalizeDouble(newSL, _Digits);
            
            // Validate stop loss distance
            double minStopLevel = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * point;
            if((currentPrice - newSL) < minStopLevel)
                newSL = currentPrice - minStopLevel;
            
            if(trade.PositionModify(ticket, newSL, currentTP))
            {
                Print("📈 TRAILING STOP UPDATED | Position #", ticket, " (BUY) | SL: ", currentSL, " → ", newSL);
                positionTrailingData[trailingIndex].lastUpdate = TimeCurrent();
            }
        }
    }
    else
    {
        newSL = currentPrice + TrailingStepPoints * point;
        
        // Ensure new SL is better than current SL
        if((newSL < currentSL || currentSL == 0) && newSL > currentPrice)
        {
            newSL = NormalizeDouble(newSL, _Digits);
            
            // Validate stop loss distance
            double minStopLevel = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * point;
            if((newSL - currentPrice) < minStopLevel)
                newSL = currentPrice + minStopLevel;
            
            if(trade.PositionModify(ticket, newSL, currentTP))
            {
                Print("📈 TRAILING STOP UPDATED | Position #", ticket, " (SELL) | SL: ", currentSL, " → ", newSL);
                positionTrailingData[trailingIndex].lastUpdate = TimeCurrent();
            }
        }
    }
}

//+------------------------------------------------------------------+
//| Initialize trailing data for a position                          |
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
    positionTrailingData[index].lastUpdate = TimeCurrent();
    positionTrailingData[index].signalInvalidationDetected = false;  // Initialize
    positionTrailingData[index].invalidationCandleTime = 0;  // Initialize
    positionTrailingData[index].invalidationCandleCount = 0;  // Initialize
    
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
//| Check if trading is allowed today                               |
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
    for(int i = PositionsTotal() - 1; i >= 0; i--)
    {
        if(positionInfo.SelectByIndex(i))
        {
            if(positionInfo.Symbol() == _Symbol && positionInfo.Magic() == MagicNumber)
            {
                trade.PositionClose(positionInfo.Ticket());
                RemoveTrailingData(positionInfo.Ticket());
            }
        }
    }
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
                
                sessionProfit += dealProfit;
                
                if(dealProfit > 0)
                    sessionWins++;
                else
                    sessionLosses++;
                
                if(DebugMode)
                    Print("📊 Trade closed | Profit: ", dealProfit, " | Daily P&L: ", dailyProfit);
            }
        }
    }
}

//+------------------------------------------------------------------+
//| Track closed trade for statistics                                |
//+------------------------------------------------------------------+
void TrackClosedTrade(ulong ticket, bool isTakeProfit)
{
    // Statistics are tracked in OnTradeTransaction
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
//| Update Modern Dashboard                                          |
//+------------------------------------------------------------------+
void UpdateModernDashboard()
{
    // Update every 3 seconds
    if(TimeCurrent() - lastDashboardUpdate < 3)
        return;
    
    lastDashboardUpdate = TimeCurrent();
    
    // Get current indicator values
    double currentEMA50 = 0.0;
    double currentEMA200 = 0.0;
    double currentStochastic = 0.0;
    double currentRSI = 0.0;
    double currentPrice = SymbolInfoDouble(_Symbol, SYMBOL_BID);
    
    if(CopyBuffer(ema50Handle, 0, 0, 1, ema50Buffer) > 0)
        currentEMA50 = ema50Buffer[0];
    
    if(CopyBuffer(ema200Handle, 0, 0, 1, ema200Buffer) > 0)
        currentEMA200 = ema200Buffer[0];
    
    if(CopyBuffer(stochasticHandle, 0, 0, 1, stochasticMainBuffer) > 0)
        currentStochastic = stochasticMainBuffer[0];
    
    if(CopyBuffer(rsiHandle, 0, 0, 1, rsiBuffer) > 0)
        currentRSI = rsiBuffer[0];
    
    // Get account info
    double balance = AccountInfoDouble(ACCOUNT_BALANCE);
    double equity = AccountInfoDouble(ACCOUNT_EQUITY);
    double totalPnL = equity - balance;
    
    // Create dashboard HTML
    string dashboard = "";
    
    // Header
    dashboard += "<div style='background: linear-gradient(135deg, #0d1117 0%, #161b22 100%); padding: 20px; border-radius: 15px; margin-bottom: 15px; border: 1px solid #2d3846;'>";
    dashboard += "<div style='text-align: center; color: white; font-size: 24px; font-weight: 800; margin-bottom: 8px;'>📊 EMA + STOCHASTIC + RSI TRADER</div>";
    dashboard += "<div style='text-align: center; color: #8b949e; font-size: 14px;'>Trend Filter + Pullback Strategy EA</div>";
    dashboard += "</div>";
    
    // Main Stats Grid
    dashboard += "<div style='display: grid; grid-template-columns: repeat(4, 1fr); gap: 15px; margin-bottom: 20px;'>";
    
    // Total P&L
    string pnlColor = totalPnL >= 0 ? "green" : "red";
    dashboard += "<div style='background: #1f242d; padding: 20px; border-radius: 12px; text-align: center; border: 1px solid #2d3846;'>";
    dashboard += "<div style='color: #8b949e; font-size: 12px; margin-bottom: 8px;'>Total P&L</div>";
    dashboard += "<div style='color: " + pnlColor + "; font-size: 28px; font-weight: 800;'>" + (totalPnL >= 0 ? "+$" : "-$") + DoubleToString(MathAbs(totalPnL), 2) + "</div>";
    dashboard += "</div>";
    
    // Session P&L
    string sessionPnLColor = sessionProfit >= 0 ? "green" : "red";
    dashboard += "<div style='background: #1f242d; padding: 20px; border-radius: 12px; text-align: center; border: 1px solid #2d3846;'>";
    dashboard += "<div style='color: #8b949e; font-size: 12px; margin-bottom: 8px;'>Session P&L</div>";
    dashboard += "<div style='color: " + sessionPnLColor + "; font-size: 28px; font-weight: 800;'>" + (sessionProfit >= 0 ? "+$" : "-$") + DoubleToString(MathAbs(sessionProfit), 2) + "</div>";
    dashboard += "</div>";
    
    // Open Positions
    dashboard += "<div style='background: #1f242d; padding: 20px; border-radius: 12px; text-align: center; border: 1px solid #2d3846;'>";
    dashboard += "<div style='color: #8b949e; font-size: 12px; margin-bottom: 8px;'>Open Positions</div>";
    dashboard += "<div style='color: white; font-size: 28px; font-weight: 800;'>" + IntegerToString(totalOpenPositions) + "</div>";
    dashboard += "</div>";
    
    // Trend Status
    string trendColor = currentEMA50 > currentEMA200 ? "green" : "red";
    string trendText = currentEMA50 > currentEMA200 ? "BULLISH" : "BEARISH";
    dashboard += "<div style='background: #1f242d; padding: 20px; border-radius: 12px; text-align: center; border: 1px solid #2d3846;'>";
    dashboard += "<div style='color: #8b949e; font-size: 12px; margin-bottom: 8px;'>Trend</div>";
    dashboard += "<div style='color: " + trendColor + "; font-size: 28px; font-weight: 800;'>" + trendText + "</div>";
    dashboard += "</div>";
    
    dashboard += "</div>";
    
    // Indicator Values
    dashboard += "<div style='background: #161b22; padding: 20px; border-radius: 12px; border: 1px solid #2d3846; margin-bottom: 15px;'>";
    dashboard += "<div style='color: white; font-size: 18px; font-weight: 600; margin-bottom: 15px;'>📈 Indicator Values</div>";
    dashboard += "<div style='display: grid; grid-template-columns: repeat(4, 1fr); gap: 15px;'>";
    
    dashboard += "<div style='text-align: center;'>";
    dashboard += "<div style='color: white; font-size: 20px; font-weight: 800;'>" + DoubleToString(currentPrice, _Digits) + "</div>";
    dashboard += "<div style='color: #8b949e; font-size: 12px;'>Current Price</div>";
    dashboard += "</div>";
    
    dashboard += "<div style='text-align: center;'>";
    dashboard += "<div style='color: white; font-size: 20px; font-weight: 800;'>" + DoubleToString(currentEMA50, _Digits) + "</div>";
    dashboard += "<div style='color: #8b949e; font-size: 12px;'>EMA 50</div>";
    dashboard += "</div>";
    
    dashboard += "<div style='text-align: center;'>";
    dashboard += "<div style='color: white; font-size: 20px; font-weight: 800;'>" + DoubleToString(currentEMA200, _Digits) + "</div>";
    dashboard += "<div style='color: #8b949e; font-size: 12px;'>EMA 200</div>";
    dashboard += "</div>";
    
    string stochColor = currentStochastic >= Stochastic_Overbought ? "red" : (currentStochastic <= Stochastic_Oversold ? "green" : "white");
    dashboard += "<div style='text-align: center;'>";
    dashboard += "<div style='color: " + stochColor + "; font-size: 20px; font-weight: 800;'>" + DoubleToString(currentStochastic, 2) + "</div>";
    dashboard += "<div style='color: #8b949e; font-size: 12px;'>Stochastic</div>";
    dashboard += "</div>";
    
    dashboard += "</div>";
    dashboard += "</div>";
    
    // RSI Display
    dashboard += "<div style='background: #161b22; padding: 20px; border-radius: 12px; border: 1px solid #2d3846; margin-bottom: 15px;'>";
    dashboard += "<div style='color: white; font-size: 18px; font-weight: 600; margin-bottom: 15px;'>📊 Momentum Indicators</div>";
    dashboard += "<div style='display: grid; grid-template-columns: repeat(2, 1fr); gap: 15px;'>";
    
    string rsiColor = currentRSI >= 70 ? "red" : (currentRSI <= 30 ? "green" : "white");
    dashboard += "<div style='text-align: center;'>";
    dashboard += "<div style='color: " + rsiColor + "; font-size: 24px; font-weight: 800;'>" + DoubleToString(currentRSI, 2) + "</div>";
    dashboard += "<div style='color: #8b949e; font-size: 12px;'>RSI</div>";
    dashboard += "</div>";
    
    dashboard += "<div style='text-align: center;'>";
    double priceDistanceFromEMA50 = MathAbs(currentPrice - currentEMA50);
    dashboard += "<div style='color: white; font-size: 24px; font-weight: 800;'>" + DoubleToString(priceDistanceFromEMA50, _Digits) + "</div>";
    dashboard += "<div style='color: #8b949e; font-size: 12px;'>Distance from EMA50</div>";
    dashboard += "</div>";
    
    dashboard += "</div>";
    dashboard += "</div>";
    
    // Trading Stats
    dashboard += "<div style='background: #161b22; padding: 20px; border-radius: 12px; border: 1px solid #2d3846; margin-bottom: 15px;'>";
    dashboard += "<div style='color: white; font-size: 18px; font-weight: 600; margin-bottom: 15px;'>📈 Trading Statistics</div>";
    dashboard += "<div style='display: grid; grid-template-columns: repeat(4, 1fr); gap: 15px;'>";
    
    double winRate = sessionTrades > 0 ? (double)sessionWins / sessionTrades * 100.0 : 0.0;
    
    dashboard += "<div style='text-align: center;'>";
    dashboard += "<div style='color: white; font-size: 24px; font-weight: 800;'>" + IntegerToString(sessionTrades) + "</div>";
    dashboard += "<div style='color: #8b949e; font-size: 12px;'>Total Trades</div>";
    dashboard += "</div>";
    
    dashboard += "<div style='text-align: center;'>";
    dashboard += "<div style='color: green; font-size: 24px; font-weight: 800;'>" + DoubleToString(winRate, 1) + "%</div>";
    dashboard += "<div style='color: #8b949e; font-size: 12px;'>Win Rate</div>";
    dashboard += "</div>";
    
    dashboard += "<div style='text-align: center;'>";
    dashboard += "<div style='color: green; font-size: 24px; font-weight: 800;'>" + IntegerToString(sessionWins) + "</div>";
    dashboard += "<div style='color: #8b949e; font-size: 12px;'>Wins</div>";
    dashboard += "</div>";
    
    dashboard += "<div style='text-align: center;'>";
    dashboard += "<div style='color: red; font-size: 24px; font-weight: 800;'>" + IntegerToString(sessionLosses) + "</div>";
    dashboard += "<div style='color: #8b949e; font-size: 12px;'>Losses</div>";
    dashboard += "</div>";
    
    dashboard += "</div>";
    dashboard += "</div>";
    
    // EA Status
    dashboard += "<div style='background: #161b22; padding: 20px; border-radius: 12px; border: 1px solid #2d3846;'>";
    dashboard += "<div style='color: white; font-size: 18px; font-weight: 600; margin-bottom: 15px;'>⚙️ EA Status</div>";
    
    string status = "ACTIVE";
    string statusColor = "green";
    
    if(!CanTradeToday())
    {
        status = "INACTIVE - Day Off";
        statusColor = "orange";
    }
    else if(UseTradingHours && !IsWithinTradingHours())
    {
        status = "INACTIVE - Outside Hours";
        statusColor = "orange";
    }
    else if(totalOpenPositions >= MaxOpenPositions)
    {
        status = "MAX POSITIONS REACHED";
        statusColor = "yellow";
    }
    else if(UseNewsFilter && IsNewsTime())
    {
        status = "BLOCKED - News Event";
        statusColor = "red";
    }
    
    dashboard += "<div style='display: flex; align-items: center; margin-bottom: 10px;'>";
    dashboard += "<span style='width: 12px; height: 12px; border-radius: 50%; background: " + statusColor + "; margin-right: 10px;'></span>";
    dashboard += "<span style='color: " + statusColor + "; font-weight: 600;'>Status: " + status + "</span>";
    dashboard += "</div>";
    
    dashboard += "<div style='color: #8b949e; font-size: 12px; margin-top: 10px;'>";
    dashboard += "Timeframe: " + EnumToString(TradingTimeframe) + " | SL: " + IntegerToString(StopLossPoints) + " pts | TP: " + IntegerToString(TakeProfitPoints) + " pts";
    dashboard += "</div>";
    
    dashboard += "</div>";
    
    Comment(dashboard);
}

//+------------------------------------------------------------------+
//| Clean up Modern Dashboard                                        |
//+------------------------------------------------------------------+
void CleanupModernDashboard()
{
    Comment("");
}

//+------------------------------------------------------------------+

