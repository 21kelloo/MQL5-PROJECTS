//+------------------------------------------------------------------+
//|                                       Liquidity_Hunter_V4.0.mq5 |
//|                                                           Elyse |
//|  V4.0 = the full Gold X9 engine: nine presets (strategies 1-9)  |
//|  on the V3.0 swing engine (swing-point stop orders, % of price  |
//|  stops, break-even, trailing, salvage), the optional London     |
//|  breakout, and a choice of two risk systems:                    |
//|   * INFLUENCER: the Gold X9 formula (fixed lots / tiered meter  |
//|     / risk scale x weight / trade-frequency divisor)            |
//|   * MINE: one base risk (% of equity, cash or lots) = 1R, split |
//|     over the strategies that are running by their weights      |
//|     (default 1 each, strategy 9 = 0.5). 9 running = 8 x 0.118R |
//|     + 1 x 0.059R = 1R.                                          |
//|  Both systems obey a cap on total open risk (default 2.5%).     |
//|                                                                  |
//|  Preset values come from the video table and transcripts.       |
//|  Inputs marked "(not in video)" were never stated in the videos |
//|  and use strategy 9's value - replace them when you have the     |
//|  real numbers.                                                   |
//+------------------------------------------------------------------+
#property copyright "Elyse"
#property version   "4.00"
#property description "Liquidity Hunter V4.0 - Gold X9 nine-preset engine + London breakout, influencer or own risk"

#include <Trade\Trade.mqh>
CTrade trade;

//==================================================================
// ENUMS
//==================================================================
enum ENUM_TRADING_DIRECTION { TRADE_BOTH = 0, TRADE_BUYS_ONLY = 1, TRADE_SELLS_ONLY = 2 };
enum ENUM_LOT_SIZING        { LOT_FIXED = 0, LOT_TIERED = 1, LOT_RISK_SCALE = 2 };
enum ETZMode                { TZ_US_DST = 0, TZ_EU_DST = 1, TZ_FIXED = 2 };
enum ENUM_RISK_SYSTEM       { RISK_INFLUENCER = 0,   // Influencer (Gold X9 formula)
                              RISK_MINE = 1          // Mine (1R split over running strategies)
                            };
enum ENUM_MY_RISK           { MY_PERCENT = 0,        // % of equity
                              MY_CASH = 1,           // Fixed cash
                              MY_LOTS = 2            // Fixed lots
                            };
enum ENUM_MINLOT            { MINLOT_USE = 0,        // Use the minimum lot (risks more than the target)
                              MINLOT_SKIP = 1        // Skip the trade
                            };
enum ENUM_FREQ              { FREQ_EXTREME_LOW = 0,  // Extremely low: strategies 1-3
                              FREQ_LOW = 1,          // Low: strategies 1-5
                              FREQ_MODERATE = 2,     // Moderate: strategies 1-7
                              FREQ_HIGH = 3,         // High: strategies 1-8
                              FREQ_VERY_HIGH = 4,    // Very high: strategies 1-9
                              FREQ_MANUAL = 5        // Manual selection (each strategy's "Run it")
                            };

//==================================================================
// INPUTS
//==================================================================
input group "=== General ==="
input long                   InpMagic          = 565600;      // Base magic (strategy k = base + k, London = base + 20)
input string                 InpComment        = "LH V4";     // Order comment (" S1".." S9" / " LD" added)
input ENUM_TRADING_DIRECTION InpDirection      = TRADE_BOTH;  // Trading direction
input bool                   InpTradeMon       = true;        // Trade Monday
input bool                   InpTradeTue       = true;        // Trade Tuesday
input bool                   InpTradeWed       = true;        // Trade Wednesday
input bool                   InpTradeThu       = true;        // Trade Thursday
input bool                   InpTradeFri       = true;        // Trade Friday
input bool                   InpTradeSat       = false;       // Trade Saturday (24/7 symbols only)
input bool                   InpTradeSun       = false;       // Trade Sunday (24/7 symbols only)

input group "=== Strategy selection ==="
input ENUM_FREQ              InpFrequency      = FREQ_VERY_HIGH;   // Trade frequency (which strategies run)

input group "=== Risk system ==="
input ENUM_RISK_SYSTEM InpRiskSystem      = RISK_MINE;   // Risk system
input double           InpMaxOpenRiskPct  = 2.5;         // Cap: total open risk, % of equity (both systems, 0 = off)

input group "=== My risk (Risk system = Mine) ==="
input ENUM_MY_RISK InpMyRiskMode  = MY_PERCENT;  // 1R = 
input double       InpMyRiskPct   = 1.0;         // % of equity = 1R for ALL running strategies together
input double       InpMyRiskCash  = 100.0;       // Fixed cash = 1R for all running strategies together
input double       InpMyLots      = 0.10;        // Fixed lots = 1R (split by weight, rounded down to the lot step)
input ENUM_MINLOT  InpMinLotRule  = MINLOT_USE;  // When a strategy's share is below the minimum lot

input group "=== Influencer risk (Risk system = Influencer, Gold X9 formula) ==="
input ENUM_LOT_SIZING InpLotMethod   = LOT_TIERED;  // Lot sizing method
input double          InpTieredLots  = 30;          // Tiered risk meter (1-100)
input double          InpFixedLots   = 0.01;        // Fixed lots
input double          InpRiskScale   = 5.0;         // Risk scale factor
input double          InpMaxLotCap   = 100.0;       // Max lot cap (both systems)

input group "=== Prop entry adjustments (% of price, added to every strategy) ==="
input double InpAdjEntry   = 0.0;   // Entry offset adjustment
input double InpAdjSL      = 0.0;   // Stop loss adjustment
input double InpAdjTP      = 0.0;   // Take profit adjustment
input double InpAdjTrail   = 0.0;   // Trailing distance adjustment
input double InpAdjSalvage = 0.0;   // Salvage trigger adjustment
input double InpAdjBE      = 0.0;   // Break-even trigger adjustment

input group "=== Shared swing-engine settings ==="
input double InpX9_FracMinPct    = 0.02;   // Min distance price -> swing (% of price)
input int    InpX9_DupPoints     = 5;      // Duplicate order distance (points)
input bool   InpX9_BlockSameLvl  = false;  // Also block a level that already has an open position
input int    InpX9_DaySwitchMin  = 30;     // No new orders this many minutes either side of server midnight

input group "=== Strategy 1 (D1, 3/25) ==="
input bool            InpS1_On         = true;          // Run it (used when Trade frequency = Manual selection)
input ENUM_TIMEFRAMES InpS1_TF         = PERIOD_D1;     // Fractal timeframe
input ENUM_TIMEFRAMES InpS1_Rescan     = PERIOD_M15;    // Rescan timeframe
input ENUM_TIMEFRAMES InpS1_ExitTF     = PERIOD_M1;     // Exit management timeframe (CURRENT = every tick)
input int             InpS1_Right      = 3;             // Fractal bars right
input int             InpS1_Left       = 25;            // Fractal bars left
input int             InpS1_Search     = 200;           // Max bars to search for a swing (not in video)
input int             InpS1_MaxPend    = 5;             // Max pending orders per side
input double          InpS1_ExpiryH    = 35;            // Pending expiry hours (EA-managed, 0 = never)
input int             InpS1_MaxPos     = 10;            // Max open positions per side
input double          InpS1_BuyOff     = -0.14;         // Buy entry offset (% , negative = below the high)
input double          InpS1_SellOff    = -0.14;         // Sell entry offset (% , negative = above the low) (not in video: = buy offset)
input double          InpS1_SL         = 3.0;           // Stop loss (% of price)
input double          InpS1_TP         = 0.75;          // Take profit (% of price)
input double          InpS1_TrailDist  = 0.2;           // Trailing distance (% , 0 = off) (not in video: S9 value)
input double          InpS1_TrailStart = 0.2;           // Trailing starts at profit (%) (not in video: S9 value)
input double          InpS1_TrailMax   = 1.0;           // Stop trailing once SL is this far in profit (%) (not in video: S9 value)
input double          InpS1_SalvTrig   = 0.8;           // Salvage trigger: loss (%)
input double          InpS1_SalvExit   = 0.15;          // Salvage TP distance from price (% , 0 = off) (not in video: S9 value)
input double          InpS1_BETrig     = 0.45;          // Break-even trigger (% , 0 = off)
input double          InpS1_BELock     = 0.025;         // Break-even lock (%) (not in video: S9 value)
input double          InpS1_XWeight    = 0.6;           // Influencer risk weight
input double          InpS1_MyWeight   = 1.0;           // My risk: weight in the 1R split

input group "=== Strategy 2 (D1, 3/15) ==="
input bool            InpS2_On         = true;          // Run it (used when Trade frequency = Manual selection)
input ENUM_TIMEFRAMES InpS2_TF         = PERIOD_D1;     // Fractal timeframe
input ENUM_TIMEFRAMES InpS2_Rescan     = PERIOD_M15;    // Rescan timeframe
input ENUM_TIMEFRAMES InpS2_ExitTF     = PERIOD_M1;     // Exit management timeframe (CURRENT = every tick)
input int             InpS2_Right      = 3;             // Fractal bars right
input int             InpS2_Left       = 15;            // Fractal bars left
input int             InpS2_Search     = 200;           // Max bars to search for a swing (not in video)
input int             InpS2_MaxPend    = 5;             // Max pending orders per side (not in video)
input double          InpS2_ExpiryH    = 35;            // Pending expiry hours (EA-managed, 0 = never) (not in video)
input int             InpS2_MaxPos     = 10;            // Max open positions per side
input double          InpS2_BuyOff     = -0.085;        // Buy entry offset (% , negative = below the high)
input double          InpS2_SellOff    = -0.085;        // Sell entry offset (% , negative = above the low) (not in video: = buy offset)
input double          InpS2_SL         = 0.5;           // Stop loss (% of price)
input double          InpS2_TP         = 2.0;           // Take profit (% of price)
input double          InpS2_TrailDist  = 0.2;           // Trailing distance (% , 0 = off) (not in video: S9 value)
input double          InpS2_TrailStart = 0.2;           // Trailing starts at profit (%) (not in video: S9 value)
input double          InpS2_TrailMax   = 1.0;           // Stop trailing once SL is this far in profit (%) (not in video: S9 value)
input double          InpS2_SalvTrig   = 0.8;           // Salvage trigger: loss (%)
input double          InpS2_SalvExit   = 0.15;          // Salvage TP distance from price (% , 0 = off) (not in video: S9 value)
input double          InpS2_BETrig     = 0.25;          // Break-even trigger (% , 0 = off)
input double          InpS2_BELock     = 0.025;         // Break-even lock (%) (not in video: S9 value)
input double          InpS2_XWeight    = 0.33;          // Influencer risk weight
input double          InpS2_MyWeight   = 1.0;           // My risk: weight in the 1R split

input group "=== Strategy 3 (D1, 2/7) ==="
input bool            InpS3_On         = true;          // Run it (used when Trade frequency = Manual selection)
input ENUM_TIMEFRAMES InpS3_TF         = PERIOD_D1;     // Fractal timeframe
input ENUM_TIMEFRAMES InpS3_Rescan     = PERIOD_H1;     // Rescan timeframe
input ENUM_TIMEFRAMES InpS3_ExitTF     = PERIOD_M1;     // Exit management timeframe (CURRENT = every tick) (not in video)
input int             InpS3_Right      = 2;             // Fractal bars right
input int             InpS3_Left       = 7;             // Fractal bars left
input int             InpS3_Search     = 20;            // Max bars to search for a swing
input int             InpS3_MaxPend    = 5;             // Max pending orders per side (not in video)
input double          InpS3_ExpiryH    = 35;            // Pending expiry hours (EA-managed, 0 = never) (not in video)
input int             InpS3_MaxPos     = 10;            // Max open positions per side (not in video)
input double          InpS3_BuyOff     = -0.065;        // Buy entry offset (% , negative = below the high)
input double          InpS3_SellOff    = -0.065;        // Sell entry offset (% , negative = above the low) (not in video: = buy offset)
input double          InpS3_SL         = 0.3;           // Stop loss (% of price)
input double          InpS3_TP         = 1.65;          // Take profit (% of price)
input double          InpS3_TrailDist  = 0.2;           // Trailing distance (% , 0 = off) (not in video: S9 value)
input double          InpS3_TrailStart = 0.2;           // Trailing starts at profit (%) (not in video: S9 value)
input double          InpS3_TrailMax   = 1.0;           // Stop trailing once SL is this far in profit (%) (not in video: S9 value)
input double          InpS3_SalvTrig   = 0.5;           // Salvage trigger: loss (%)
input double          InpS3_SalvExit   = 0.15;          // Salvage TP distance from price (% , 0 = off) (not in video: S9 value)
input double          InpS3_BETrig     = 0.2;           // Break-even trigger (% , 0 = off)
input double          InpS3_BELock     = 0.025;         // Break-even lock (%) (not in video: S9 value)
input double          InpS3_XWeight    = 0.33;          // Influencer risk weight (not in video)
input double          InpS3_MyWeight   = 1.0;           // My risk: weight in the 1R split

input group "=== Strategy 4 (H4, 8/12) ==="
input bool            InpS4_On         = true;          // Run it (used when Trade frequency = Manual selection)
input ENUM_TIMEFRAMES InpS4_TF         = PERIOD_H4;     // Fractal timeframe
input ENUM_TIMEFRAMES InpS4_Rescan     = PERIOD_M15;    // Rescan timeframe (not in video)
input ENUM_TIMEFRAMES InpS4_ExitTF     = PERIOD_M5;     // Exit management timeframe (CURRENT = every tick)
input int             InpS4_Right      = 8;             // Fractal bars right
input int             InpS4_Left       = 12;            // Fractal bars left
input int             InpS4_Search     = 100;           // Max bars to search for a swing
input int             InpS4_MaxPend    = 5;             // Max pending orders per side (not in video)
input double          InpS4_ExpiryH    = 35;            // Pending expiry hours (EA-managed, 0 = never) (not in video)
input int             InpS4_MaxPos     = 10;            // Max open positions per side
input double          InpS4_BuyOff     = -0.025;        // Buy entry offset (% , negative = below the high)
input double          InpS4_SellOff    = -0.025;        // Sell entry offset (% , negative = above the low) (not in video: = buy offset)
input double          InpS4_SL         = 0.44;          // Stop loss (% of price)
input double          InpS4_TP         = 3.1;           // Take profit (% of price)
input double          InpS4_TrailDist  = 0.2;           // Trailing distance (% , 0 = off) (not in video: S9 value)
input double          InpS4_TrailStart = 0.2;           // Trailing starts at profit (%) (not in video: S9 value)
input double          InpS4_TrailMax   = 1.0;           // Stop trailing once SL is this far in profit (%) (not in video: S9 value)
input double          InpS4_SalvTrig   = 0.9;           // Salvage trigger: loss (%)
input double          InpS4_SalvExit   = 0.15;          // Salvage TP distance from price (% , 0 = off) (not in video: S9 value)
input double          InpS4_BETrig     = 0.33;          // Break-even trigger (% , 0 = off)
input double          InpS4_BELock     = 0.025;         // Break-even lock (%) (not in video: S9 value)
input double          InpS4_XWeight    = 0.2;           // Influencer risk weight (not in video)
input double          InpS4_MyWeight   = 1.0;           // My risk: weight in the 1R split

input group "=== Strategy 5 (H1, 19/30) ==="
input bool            InpS5_On         = true;          // Run it (used when Trade frequency = Manual selection)
input ENUM_TIMEFRAMES InpS5_TF         = PERIOD_H1;     // Fractal timeframe
input ENUM_TIMEFRAMES InpS5_Rescan     = PERIOD_M15;    // Rescan timeframe
input ENUM_TIMEFRAMES InpS5_ExitTF     = PERIOD_M1;     // Exit management timeframe (CURRENT = every tick) (not in video)
input int             InpS5_Right      = 19;            // Fractal bars right
input int             InpS5_Left       = 30;            // Fractal bars left
input int             InpS5_Search     = 200;           // Max bars to search for a swing (not in video)
input int             InpS5_MaxPend    = 1;             // Max pending orders per side (not in video)
input double          InpS5_ExpiryH    = 15;            // Pending expiry hours (EA-managed, 0 = never) (not in video)
input int             InpS5_MaxPos     = 10;            // Max open positions per side (not in video)
input double          InpS5_BuyOff     = -0.045;        // Buy entry offset (% , negative = below the high)
input double          InpS5_SellOff    = -0.045;        // Sell entry offset (% , negative = above the low) (not in video: = buy offset)
input double          InpS5_SL         = 2.0;           // Stop loss (% of price)
input double          InpS5_TP         = 0.35;          // Take profit (% of price)
input double          InpS5_TrailDist  = 0.2;           // Trailing distance (% , 0 = off) (not in video: S9 value)
input double          InpS5_TrailStart = 0.2;           // Trailing starts at profit (%) (not in video: S9 value)
input double          InpS5_TrailMax   = 1.0;           // Stop trailing once SL is this far in profit (%) (not in video: S9 value)
input double          InpS5_SalvTrig   = 0.7;           // Salvage trigger: loss (%)
input double          InpS5_SalvExit   = 0.15;          // Salvage TP distance from price (% , 0 = off) (not in video: S9 value)
input double          InpS5_BETrig     = 0.1;           // Break-even trigger (% , 0 = off)
input double          InpS5_BELock     = 0.025;         // Break-even lock (%) (not in video: S9 value)
input double          InpS5_XWeight    = 0.055;         // Influencer risk weight (not in video)
input double          InpS5_MyWeight   = 1.0;           // My risk: weight in the 1R split

input group "=== Strategy 6 (H1, 25/25) ==="
input bool            InpS6_On         = true;          // Run it (used when Trade frequency = Manual selection)
input ENUM_TIMEFRAMES InpS6_TF         = PERIOD_H1;     // Fractal timeframe
input ENUM_TIMEFRAMES InpS6_Rescan     = PERIOD_M5;     // Rescan timeframe
input ENUM_TIMEFRAMES InpS6_ExitTF     = PERIOD_M1;     // Exit management timeframe (CURRENT = every tick) (not in video)
input int             InpS6_Right      = 25;            // Fractal bars right
input int             InpS6_Left       = 25;            // Fractal bars left
input int             InpS6_Search     = 200;           // Max bars to search for a swing (not in video)
input int             InpS6_MaxPend    = 1;             // Max pending orders per side (not in video)
input double          InpS6_ExpiryH    = 15;            // Pending expiry hours (EA-managed, 0 = never) (not in video)
input int             InpS6_MaxPos     = 10;            // Max open positions per side (not in video)
input double          InpS6_BuyOff     = -0.06;         // Buy entry offset (% , negative = below the high)
input double          InpS6_SellOff    = -0.06;         // Sell entry offset (% , negative = above the low) (not in video: = buy offset)
input double          InpS6_SL         = 4.2;           // Stop loss (% of price)
input double          InpS6_TP         = 0.33;          // Take profit (% of price)
input double          InpS6_TrailDist  = 0.2;           // Trailing distance (% , 0 = off) (not in video: S9 value)
input double          InpS6_TrailStart = 0.2;           // Trailing starts at profit (%) (not in video: S9 value)
input double          InpS6_TrailMax   = 1.0;           // Stop trailing once SL is this far in profit (%) (not in video: S9 value)
input double          InpS6_SalvTrig   = 0.8;           // Salvage trigger: loss (%)
input double          InpS6_SalvExit   = 0.15;          // Salvage TP distance from price (% , 0 = off) (not in video: S9 value)
input double          InpS6_BETrig     = 0.15;          // Break-even trigger (% , 0 = off)
input double          InpS6_BELock     = 0.025;         // Break-even lock (%) (not in video: S9 value)
input double          InpS6_XWeight    = 0.055;         // Influencer risk weight (not in video)
input double          InpS6_MyWeight   = 1.0;           // My risk: weight in the 1R split

input group "=== Strategy 7 (H1, 23/25) ==="
input bool            InpS7_On         = true;          // Run it (used when Trade frequency = Manual selection)
input ENUM_TIMEFRAMES InpS7_TF         = PERIOD_H1;     // Fractal timeframe
input ENUM_TIMEFRAMES InpS7_Rescan     = PERIOD_M5;     // Rescan timeframe
input ENUM_TIMEFRAMES InpS7_ExitTF     = PERIOD_M5;     // Exit management timeframe (CURRENT = every tick)
input int             InpS7_Right      = 23;            // Fractal bars right
input int             InpS7_Left       = 25;            // Fractal bars left
input int             InpS7_Search     = 200;           // Max bars to search for a swing (not in video)
input int             InpS7_MaxPend    = 1;             // Max pending orders per side (not in video)
input double          InpS7_ExpiryH    = 15;            // Pending expiry hours (EA-managed, 0 = never) (not in video)
input int             InpS7_MaxPos     = 10;            // Max open positions per side (not in video)
input double          InpS7_BuyOff     = -0.055;        // Buy entry offset (% , negative = below the high)
input double          InpS7_SellOff    = -0.055;        // Sell entry offset (% , negative = above the low) (not in video: = buy offset)
input double          InpS7_SL         = 0.87;          // Stop loss (% of price)
input double          InpS7_TP         = 0.56;          // Take profit (% of price)
input double          InpS7_TrailDist  = 0.2;           // Trailing distance (% , 0 = off) (not in video: S9 value)
input double          InpS7_TrailStart = 0.2;           // Trailing starts at profit (%) (not in video: S9 value)
input double          InpS7_TrailMax   = 1.0;           // Stop trailing once SL is this far in profit (%) (not in video: S9 value)
input double          InpS7_SalvTrig   = 1.1;           // Salvage trigger: loss (%)
input double          InpS7_SalvExit   = 0.15;          // Salvage TP distance from price (% , 0 = off) (not in video: S9 value)
input double          InpS7_BETrig     = 0.13;          // Break-even trigger (% , 0 = off)
input double          InpS7_BELock     = 0.025;         // Break-even lock (%) (not in video: S9 value)
input double          InpS7_XWeight    = 0.055;         // Influencer risk weight (not in video)
input double          InpS7_MyWeight   = 1.0;           // My risk: weight in the 1R split

input group "=== Strategy 8 (H1, 20/25) ==="
input bool            InpS8_On         = true;          // Run it (used when Trade frequency = Manual selection)
input ENUM_TIMEFRAMES InpS8_TF         = PERIOD_H1;     // Fractal timeframe
input ENUM_TIMEFRAMES InpS8_Rescan     = PERIOD_M15;    // Rescan timeframe
input ENUM_TIMEFRAMES InpS8_ExitTF     = PERIOD_M1;     // Exit management timeframe (CURRENT = every tick)
input int             InpS8_Right      = 20;            // Fractal bars right
input int             InpS8_Left       = 25;            // Fractal bars left
input int             InpS8_Search     = 200;           // Max bars to search for a swing (not in video)
input int             InpS8_MaxPend    = 1;             // Max pending orders per side (not in video)
input double          InpS8_ExpiryH    = 15;            // Pending expiry hours (EA-managed, 0 = never) (not in video)
input int             InpS8_MaxPos     = 10;            // Max open positions per side (not in video)
input double          InpS8_BuyOff     = -0.06;         // Buy entry offset (% , negative = below the high)
input double          InpS8_SellOff    = -0.06;         // Sell entry offset (% , negative = above the low) (not in video: = buy offset)
input double          InpS8_SL         = 0.68;          // Stop loss (% of price)
input double          InpS8_TP         = 0.43;          // Take profit (% of price)
input double          InpS8_TrailDist  = 0.2;           // Trailing distance (% , 0 = off) (not in video: S9 value)
input double          InpS8_TrailStart = 0.2;           // Trailing starts at profit (%) (not in video: S9 value)
input double          InpS8_TrailMax   = 1.0;           // Stop trailing once SL is this far in profit (%) (not in video: S9 value)
input double          InpS8_SalvTrig   = 0.7;           // Salvage trigger: loss (%)
input double          InpS8_SalvExit   = 0.15;          // Salvage TP distance from price (% , 0 = off) (not in video: S9 value)
input double          InpS8_BETrig     = 0.1;           // Break-even trigger (% , 0 = off)
input double          InpS8_BELock     = 0.025;         // Break-even lock (%) (not in video: S9 value)
input double          InpS8_XWeight    = 0.055;         // Influencer risk weight (not in video)
input double          InpS8_MyWeight   = 1.0;           // My risk: weight in the 1R split

input group "=== Strategy 9 (H1, 5/5) ==="
input bool            InpS9_On         = true;          // Run it (used when Trade frequency = Manual selection)
input ENUM_TIMEFRAMES InpS9_TF         = PERIOD_H1;     // Fractal timeframe
input ENUM_TIMEFRAMES InpS9_Rescan     = PERIOD_M15;    // Rescan timeframe
input ENUM_TIMEFRAMES InpS9_ExitTF     = PERIOD_M1;     // Exit management timeframe (CURRENT = every tick)
input int             InpS9_Right      = 5;             // Fractal bars right
input int             InpS9_Left       = 5;             // Fractal bars left
input int             InpS9_Search     = 200;           // Max bars to search for a swing
input int             InpS9_MaxPend    = 1;             // Max pending orders per side
input double          InpS9_ExpiryH    = 15;            // Pending expiry hours (EA-managed, 0 = never)
input int             InpS9_MaxPos     = 10;            // Max open positions per side
input double          InpS9_BuyOff     = -0.08;         // Buy entry offset (% , negative = below the high)
input double          InpS9_SellOff    = -0.08;         // Sell entry offset (% , negative = above the low)
input double          InpS9_SL         = 2.0;           // Stop loss (% of price)
input double          InpS9_TP         = 0.7;           // Take profit (% of price)
input double          InpS9_TrailDist  = 0.2;           // Trailing distance (% , 0 = off)
input double          InpS9_TrailStart = 0.2;           // Trailing starts at profit (%)
input double          InpS9_TrailMax   = 1.0;           // Stop trailing once SL is this far in profit (%)
input double          InpS9_SalvTrig   = 1.0;           // Salvage trigger: loss (%)
input double          InpS9_SalvExit   = 0.15;          // Salvage TP distance from price (% , 0 = off)
input double          InpS9_BETrig     = 0.1;           // Break-even trigger (% , 0 = off)
input double          InpS9_BELock     = 0.025;         // Break-even lock (%)
input double          InpS9_XWeight    = 0.055;         // Influencer risk weight
input double          InpS9_MyWeight   = 0.5;           // My risk: weight in the 1R split (half: riskiest)
input group "=== London session breakout (optional, fixed V2.4 model) ==="
input bool   InpLD_Enable        = false;  // Enable London model
input int    InpLD_StartHour     = 7;      // Session start hour (GMT)
input int    InpLD_StartMin      = 0;      // Session start minute (GMT)
input int    InpLD_EndHour       = 16;     // Session end hour (GMT)
input int    InpLD_EndMin        = 0;      // Session end minute (GMT)
input int    InpLD_MaxDelayMin   = 60;     // Place orders only within X min after session end
input int    InpLD_OffsetPoints  = 10;     // Order distance beyond the range (points)
input int    InpLD_SLPoints      = 800;    // Stop loss (points)
input int    InpLD_TPPoints      = 800;    // Take profit (points)
input double InpLD_ExpiryHours   = 23;     // Pending expiry hours (EA-managed)
input int    InpLD_TrailStartPts = 50;     // Trailing starts at profit (points, 0 = off)
input int    InpLD_TrailDistPts  = 30;     // Trailing distance (points)
input int    InpLD_MaxPositions  = 2;      // Max open London positions
input bool   InpLD_OCO           = false;  // Cancel the other side when one fills
input double InpLD_RiskWeight    = 0.055;  // Influencer risk weight
input double InpLD_MyWeight      = 1.0;    // My risk: weight in the 1R split

input group "=== Broker clock (needed for GMT sessions in the tester) ==="
input ETZMode InpTZMode      = TZ_US_DST; // Server clock DST rule (GMT+2/+3 NY-close broker = US DST)
input int     InpTZServerUTC = 2;         // Server UTC offset in winter

input group "=== Execution ==="
input int InpMaxSpreadPoints = 50;   // Max spread to place orders (points, 0 = off)
input int InpSlippagePoints  = 10;   // Max slippage for market closes (points)

input group "=== Prop protections (equity based) ==="
input bool   InpUseProp          = true;  // Enable protections
input double InpDailyLossPct     = 5.0;   // Daily loss limit (% of day-start balance, 0 = off)
input double InpWeeklyLossPct    = 15.0;  // Weekly loss limit (% of week-start balance, 0 = off)
input double InpMaxLossPct       = 10.0;  // Max loss (% of initial balance, 0 = off)
input double InpDailyTargetPct   = 0.0;   // Daily target - stop for the day (% , 0 = off)
input double InpOverallTargetPct = 0.0;   // Overall target - stop trading (% , 0 = off)
input double InpInitialBalance   = 0.0;   // Initial balance (0 = balance when first attached)

input group "=== Visuals ==="
input bool  InpShowDashboard = true;           // Show dashboard
input bool  InpDrawSwings    = true;           // Mark swing points used for orders
input bool  InpDrawTrades    = true;           // Draw entry -> exit lines
input bool  InpDrawLDBox     = true;           // Draw London range box
input color InpLDBoxColor    = clrSteelBlue;   // London box colour
input color InpWinColor      = clrLime;        // Winning trade colour
input color InpLossColor     = clrTomato;      // Losing trade colour

//==================================================================
// GLOBALS
//==================================================================
#define NSTRAT 9
#define LDIDX  9                                // index used for London in the risk functions

struct SPreset
{
   bool            on;
   ENUM_TIMEFRAMES tf, rescan, exitTf;
   int             fr, fl, search, maxPend, maxPos;
   double          expiryH, buyOff, sellOff, sl, tp, trD, trS, trM, svT, svX, beT, beL, xw, myw;
};
SPreset  P[NSTRAT];
bool     g_run[NSTRAT];
long     g_magic[NSTRAT], g_magicLD;
datetime g_lastRescanBar[NSTRAT], g_lastExitBar[NSTRAT];
double   g_tierDiv = 1.0;                       // influencer: Gold X9 trade-frequency divisor
double   g_sumMyW  = 0.0;                       // mine: sum of weights of everything running

double   g_point, g_tick;
int      g_digits;
double   g_stopsDist, g_freezeDist;             // in price
double   g_fracMin;                             // shared, price units (from bid)

// London state
datetime g_ldDay = 0;
bool     g_ldPlaced = false;
datetime g_ldPlacedAt = 0;
double   g_ldHigh = 0, g_ldLow = 0;

// Prop state
datetime g_dayStart = 0, g_weekStart = 0;
double   g_dayBal = 0, g_weekBal = 0, g_initBal = 0;
bool     g_blockDay = false, g_blockWeek = false, g_blockAll = false;
string   g_blockReason = "";

// requested-price cache (position id -> pending order price)
#define REQCACHE 512
ulong  g_reqId[REQCACHE];
double g_reqPx[REQCACHE];
int    g_reqNext = 0;
ulong  g_fixedId[REQCACHE];
int    g_fixedNext = 0;

uint   g_lastDash = 0;
bool   g_drawOK = true;
datetime g_lastCapMsg = 0;

//==================================================================
// TIME ZONE (server <-> GMT) - works in the tester, where TimeGMT()
// just returns server time.
//==================================================================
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
   g_dstCache[slot].usStart = TZ_NthSunday(year, 3, 2)   + 7 * 3600;  // 2am EST = 07:00 UTC
   g_dstCache[slot].usEnd   = TZ_NthSunday(year, 11, 1)  + 6 * 3600;  // 2am EDT = 06:00 UTC
   g_dstCache[slot].euStart = TZ_NthSunday(year, 3, -1)  + 3600;
   g_dstCache[slot].euEnd   = TZ_NthSunday(year, 10, -1) + 3600;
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

datetime ServerToGMT(datetime t)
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

//==================================================================
// SMALL HELPERS
//==================================================================
double NormPrice(double p)
{
   if(g_tick <= 0.0) return NormalizeDouble(p, g_digits);
   return NormalizeDouble(MathRound(p / g_tick) * g_tick, g_digits);
}

int VolDigits()
{
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   int d = 0;
   while(d < 8 && MathAbs(step * MathPow(10, d) - MathRound(step * MathPow(10, d))) > 1e-9) d++;
   return d;
}

// (IsOurMagic is defined below, with the strategy lookup)

bool DayAllowed(datetime srv)
{
   MqlDateTime dt; TimeToStruct(srv, dt);
   switch(dt.day_of_week)
   {
      case 0: return InpTradeSun;
      case 1: return InpTradeMon;
      case 2: return InpTradeTue;
      case 3: return InpTradeWed;
      case 4: return InpTradeThu;
      case 5: return InpTradeFri;
      case 6: return InpTradeSat;
   }
   return false;
}

bool BuysAllowed()  { return InpDirection != TRADE_SELLS_ONLY; }
bool SellsAllowed() { return InpDirection != TRADE_BUYS_ONLY;  }

void LoadPresets()
{
   P[0].on = InpS1_On; P[0].tf = InpS1_TF; P[0].rescan = InpS1_Rescan; P[0].exitTf = InpS1_ExitTF;
   P[0].fr = InpS1_Right; P[0].fl = InpS1_Left; P[0].search = InpS1_Search; P[0].maxPend = InpS1_MaxPend;
   P[0].expiryH = InpS1_ExpiryH; P[0].maxPos = InpS1_MaxPos; P[0].buyOff = InpS1_BuyOff; P[0].sellOff = InpS1_SellOff;
   P[0].sl = InpS1_SL; P[0].tp = InpS1_TP; P[0].trD = InpS1_TrailDist; P[0].trS = InpS1_TrailStart; P[0].trM = InpS1_TrailMax;
   P[0].svT = InpS1_SalvTrig; P[0].svX = InpS1_SalvExit; P[0].beT = InpS1_BETrig; P[0].beL = InpS1_BELock;
   P[0].xw = InpS1_XWeight; P[0].myw = InpS1_MyWeight;
   P[1].on = InpS2_On; P[1].tf = InpS2_TF; P[1].rescan = InpS2_Rescan; P[1].exitTf = InpS2_ExitTF;
   P[1].fr = InpS2_Right; P[1].fl = InpS2_Left; P[1].search = InpS2_Search; P[1].maxPend = InpS2_MaxPend;
   P[1].expiryH = InpS2_ExpiryH; P[1].maxPos = InpS2_MaxPos; P[1].buyOff = InpS2_BuyOff; P[1].sellOff = InpS2_SellOff;
   P[1].sl = InpS2_SL; P[1].tp = InpS2_TP; P[1].trD = InpS2_TrailDist; P[1].trS = InpS2_TrailStart; P[1].trM = InpS2_TrailMax;
   P[1].svT = InpS2_SalvTrig; P[1].svX = InpS2_SalvExit; P[1].beT = InpS2_BETrig; P[1].beL = InpS2_BELock;
   P[1].xw = InpS2_XWeight; P[1].myw = InpS2_MyWeight;
   P[2].on = InpS3_On; P[2].tf = InpS3_TF; P[2].rescan = InpS3_Rescan; P[2].exitTf = InpS3_ExitTF;
   P[2].fr = InpS3_Right; P[2].fl = InpS3_Left; P[2].search = InpS3_Search; P[2].maxPend = InpS3_MaxPend;
   P[2].expiryH = InpS3_ExpiryH; P[2].maxPos = InpS3_MaxPos; P[2].buyOff = InpS3_BuyOff; P[2].sellOff = InpS3_SellOff;
   P[2].sl = InpS3_SL; P[2].tp = InpS3_TP; P[2].trD = InpS3_TrailDist; P[2].trS = InpS3_TrailStart; P[2].trM = InpS3_TrailMax;
   P[2].svT = InpS3_SalvTrig; P[2].svX = InpS3_SalvExit; P[2].beT = InpS3_BETrig; P[2].beL = InpS3_BELock;
   P[2].xw = InpS3_XWeight; P[2].myw = InpS3_MyWeight;
   P[3].on = InpS4_On; P[3].tf = InpS4_TF; P[3].rescan = InpS4_Rescan; P[3].exitTf = InpS4_ExitTF;
   P[3].fr = InpS4_Right; P[3].fl = InpS4_Left; P[3].search = InpS4_Search; P[3].maxPend = InpS4_MaxPend;
   P[3].expiryH = InpS4_ExpiryH; P[3].maxPos = InpS4_MaxPos; P[3].buyOff = InpS4_BuyOff; P[3].sellOff = InpS4_SellOff;
   P[3].sl = InpS4_SL; P[3].tp = InpS4_TP; P[3].trD = InpS4_TrailDist; P[3].trS = InpS4_TrailStart; P[3].trM = InpS4_TrailMax;
   P[3].svT = InpS4_SalvTrig; P[3].svX = InpS4_SalvExit; P[3].beT = InpS4_BETrig; P[3].beL = InpS4_BELock;
   P[3].xw = InpS4_XWeight; P[3].myw = InpS4_MyWeight;
   P[4].on = InpS5_On; P[4].tf = InpS5_TF; P[4].rescan = InpS5_Rescan; P[4].exitTf = InpS5_ExitTF;
   P[4].fr = InpS5_Right; P[4].fl = InpS5_Left; P[4].search = InpS5_Search; P[4].maxPend = InpS5_MaxPend;
   P[4].expiryH = InpS5_ExpiryH; P[4].maxPos = InpS5_MaxPos; P[4].buyOff = InpS5_BuyOff; P[4].sellOff = InpS5_SellOff;
   P[4].sl = InpS5_SL; P[4].tp = InpS5_TP; P[4].trD = InpS5_TrailDist; P[4].trS = InpS5_TrailStart; P[4].trM = InpS5_TrailMax;
   P[4].svT = InpS5_SalvTrig; P[4].svX = InpS5_SalvExit; P[4].beT = InpS5_BETrig; P[4].beL = InpS5_BELock;
   P[4].xw = InpS5_XWeight; P[4].myw = InpS5_MyWeight;
   P[5].on = InpS6_On; P[5].tf = InpS6_TF; P[5].rescan = InpS6_Rescan; P[5].exitTf = InpS6_ExitTF;
   P[5].fr = InpS6_Right; P[5].fl = InpS6_Left; P[5].search = InpS6_Search; P[5].maxPend = InpS6_MaxPend;
   P[5].expiryH = InpS6_ExpiryH; P[5].maxPos = InpS6_MaxPos; P[5].buyOff = InpS6_BuyOff; P[5].sellOff = InpS6_SellOff;
   P[5].sl = InpS6_SL; P[5].tp = InpS6_TP; P[5].trD = InpS6_TrailDist; P[5].trS = InpS6_TrailStart; P[5].trM = InpS6_TrailMax;
   P[5].svT = InpS6_SalvTrig; P[5].svX = InpS6_SalvExit; P[5].beT = InpS6_BETrig; P[5].beL = InpS6_BELock;
   P[5].xw = InpS6_XWeight; P[5].myw = InpS6_MyWeight;
   P[6].on = InpS7_On; P[6].tf = InpS7_TF; P[6].rescan = InpS7_Rescan; P[6].exitTf = InpS7_ExitTF;
   P[6].fr = InpS7_Right; P[6].fl = InpS7_Left; P[6].search = InpS7_Search; P[6].maxPend = InpS7_MaxPend;
   P[6].expiryH = InpS7_ExpiryH; P[6].maxPos = InpS7_MaxPos; P[6].buyOff = InpS7_BuyOff; P[6].sellOff = InpS7_SellOff;
   P[6].sl = InpS7_SL; P[6].tp = InpS7_TP; P[6].trD = InpS7_TrailDist; P[6].trS = InpS7_TrailStart; P[6].trM = InpS7_TrailMax;
   P[6].svT = InpS7_SalvTrig; P[6].svX = InpS7_SalvExit; P[6].beT = InpS7_BETrig; P[6].beL = InpS7_BELock;
   P[6].xw = InpS7_XWeight; P[6].myw = InpS7_MyWeight;
   P[7].on = InpS8_On; P[7].tf = InpS8_TF; P[7].rescan = InpS8_Rescan; P[7].exitTf = InpS8_ExitTF;
   P[7].fr = InpS8_Right; P[7].fl = InpS8_Left; P[7].search = InpS8_Search; P[7].maxPend = InpS8_MaxPend;
   P[7].expiryH = InpS8_ExpiryH; P[7].maxPos = InpS8_MaxPos; P[7].buyOff = InpS8_BuyOff; P[7].sellOff = InpS8_SellOff;
   P[7].sl = InpS8_SL; P[7].tp = InpS8_TP; P[7].trD = InpS8_TrailDist; P[7].trS = InpS8_TrailStart; P[7].trM = InpS8_TrailMax;
   P[7].svT = InpS8_SalvTrig; P[7].svX = InpS8_SalvExit; P[7].beT = InpS8_BETrig; P[7].beL = InpS8_BELock;
   P[7].xw = InpS8_XWeight; P[7].myw = InpS8_MyWeight;
   P[8].on = InpS9_On; P[8].tf = InpS9_TF; P[8].rescan = InpS9_Rescan; P[8].exitTf = InpS9_ExitTF;
   P[8].fr = InpS9_Right; P[8].fl = InpS9_Left; P[8].search = InpS9_Search; P[8].maxPend = InpS9_MaxPend;
   P[8].expiryH = InpS9_ExpiryH; P[8].maxPos = InpS9_MaxPos; P[8].buyOff = InpS9_BuyOff; P[8].sellOff = InpS9_SellOff;
   P[8].sl = InpS9_SL; P[8].tp = InpS9_TP; P[8].trD = InpS9_TrailDist; P[8].trS = InpS9_TrailStart; P[8].trM = InpS9_TrailMax;
   P[8].svT = InpS9_SalvTrig; P[8].svX = InpS9_SalvExit; P[8].beT = InpS9_BETrig; P[8].beL = InpS9_BELock;
   P[8].xw = InpS9_XWeight; P[8].myw = InpS9_MyWeight;
}
// strategy index 0..8 for a magic number, LDIDX for London, -1 = not ours
int StratOfMagic(long m)
{
   for(int k = 0; k < NSTRAT; k++) if(m == g_magic[k]) return k;
   if(m == g_magicLD) return LDIDX;
   return -1;
}
bool IsOurMagic(long m) { return StratOfMagic(m) >= 0; }

// money lost if `lots` entered at `entry` are stopped at `sl`
double LossAtStop(bool buy, double lots, double entry, double sl)
{
   if(sl <= 0.0 || lots <= 0.0) return 0.0;
   if(buy ? (sl >= entry) : (sl <= entry)) return 0.0;              // stop at/above break-even: no risk
   double pr = 0.0;
   if(OrderCalcProfit(buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, lots, entry, sl, pr)) return MathAbs(pr);
   double tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   if(tv <= 0.0 || g_tick <= 0.0) return 0.0;
   return MathAbs(entry - sl) / g_tick * tv * lots;
}

int CountPositions(long magic, ENUM_POSITION_TYPE type)
{
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != magic) continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) != type) continue;
      n++;
   }
   return n;
}

int CountPending(long magic, ENUM_ORDER_TYPE type)
{
   int n = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong t = OrderGetTicket(i);
      if(t == 0) continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol) continue;
      if(OrderGetInteger(ORDER_MAGIC) != magic) continue;
      if((ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE) != type) continue;
      n++;
   }
   return n;
}

void DeletePending(long magic, ENUM_ORDER_TYPE type)
{
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong t = OrderGetTicket(i);
      if(t == 0) continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol) continue;
      if(OrderGetInteger(ORDER_MAGIC) != magic) continue;
      if((ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE) != type) continue;
      trade.OrderDelete(t);
   }
}

void DeleteAllOurPending()
{
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong t = OrderGetTicket(i);
      if(t == 0) continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol) continue;
      if(!IsOurMagic(OrderGetInteger(ORDER_MAGIC))) continue;
      trade.OrderDelete(t);
   }
}

void CloseAllOurPositions()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(!IsOurMagic(PositionGetInteger(POSITION_MAGIC))) continue;
      trade.PositionClose(t);
   }
}

// EA-managed ("virtual") expiry - works even if the broker misses it
void VirtualExpiry()
{
   datetime now = TimeCurrent();
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong t = OrderGetTicket(i);
      if(t == 0) continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol) continue;
      int k = StratOfMagic(OrderGetInteger(ORDER_MAGIC));
      if(k < 0) continue;
      double hrs = InpLD_ExpiryHours;
      if(k < NSTRAT) hrs = P[k].expiryH;
      if(hrs <= 0.0) continue;
      datetime setup = (datetime)OrderGetInteger(ORDER_TIME_SETUP);
      if(now >= setup + (long)(hrs * 3600.0)) trade.OrderDelete(t);
   }
}

bool SpreadOK()
{
   if(InpMaxSpreadPoints <= 0) return true;
   double spr = (SymbolInfoDouble(_Symbol, SYMBOL_ASK) - SymbolInfoDouble(_Symbol, SYMBOL_BID)) / g_point;
   return spr <= InpMaxSpreadPoints + 1e-9;
}

//==================================================================
// RISK
//==================================================================
// Share of 1R for strategy k (0..8) or London (LDIDX), re-split over what is running
double MyShare(int k)
{
   if(g_sumMyW <= 0.0) return 0.0;
   double w = InpLD_MyWeight;
   if(k < NSTRAT) w = P[k].myw;
   return MathMax(0.0, w) / g_sumMyW;
}

// Lots for one order of strategy k. slD = stop distance in price.
double LotsFor(int k, bool isBuy, double entry, double slD)
{
   double minV = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxV = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(step <= 0.0) step = 0.01;
   double cap = InpMaxLotCap;
   if(maxV > 0.0 && maxV < cap) cap = maxV;
   double lots = 0.0;

   if(InpRiskSystem == RISK_INFLUENCER)
   {
      // Gold X9: lots = meter * balance * weight * 0.0001 / SL distance / trade-frequency divisor
      double w = InpLD_RiskWeight;
      if(k < NSTRAT) w = P[k].xw;
      if(InpLotMethod == LOT_FIXED) lots = InpFixedLots;
      else
      {
         double div = (InpLotMethod == LOT_TIERED) ? MathMax(1.0, MathMin(100.0, InpTieredLots)) : InpRiskScale;
         double tier = (k == LDIDX) ? 1.0 : MathMax(1.0, g_tierDiv);   // London is not part of the X9 tiers
         if(slD > 0.0) lots = div * AccountInfoDouble(ACCOUNT_BALANCE) * w * 0.0001 / slD / tier;
      }
      if(lots < step) lots = step;
   }
   else
   {
      double share = MyShare(k);
      if(share <= 0.0) return 0.0;
      if(InpMyRiskMode == MY_LOTS) lots = InpMyLots * share;
      else
      {
         double money = ((InpMyRiskMode == MY_PERCENT) ? AccountInfoDouble(ACCOUNT_EQUITY) * InpMyRiskPct / 100.0 : InpMyRiskCash) * share;
         double perLot = LossAtStop(isBuy, 1.0, entry, isBuy ? entry - slD : entry + slD);
         if(perLot <= 0.0 || money <= 0.0) return 0.0;
         lots = money / perLot;
      }
   }
   if(lots > cap) lots = cap;
   lots = MathFloor(lots / step + 1e-7) * step;                       // always round DOWN
   if(lots < minV - 1e-9)
   {
      if(InpRiskSystem == RISK_MINE && InpMinLotRule == MINLOT_SKIP) return 0.0;
      lots = minV;
   }
   return NormalizeDouble(lots, VolDigits());
}

// Money at risk in open positions (stop on the losing side only). Pending orders are not counted:
// each new order is checked as "open positions + this order" when it is placed, and again every pass.
double OpenPositionRisk()
{
   double s = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(!IsOurMagic(PositionGetInteger(POSITION_MAGIC))) continue;
      bool buy = ((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      s += LossAtStop(buy, PositionGetDouble(POSITION_VOLUME), PositionGetDouble(POSITION_PRICE_OPEN), PositionGetDouble(POSITION_SL));
   }
   return s;
}

bool CapOK(double newRisk)
{
   if(InpMaxOpenRiskPct <= 0.0) return true;
   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   if(eq <= 0.0) return false;
   return (OpenPositionRisk() + newRisk) / eq * 100.0 <= InpMaxOpenRiskPct + 1e-9;
}

// remove pending orders that would take open risk above the cap if they filled now
void CapSweepPending()
{
   if(InpMaxOpenRiskPct <= 0.0) return;
   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   if(eq <= 0.0) return;
   double open = OpenPositionRisk();
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong t = OrderGetTicket(i);
      if(t == 0) continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol) continue;
      if(!IsOurMagic(OrderGetInteger(ORDER_MAGIC))) continue;
      ENUM_ORDER_TYPE ot = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
      bool buy = (ot == ORDER_TYPE_BUY_STOP || ot == ORDER_TYPE_BUY_LIMIT);
      double r = LossAtStop(buy, OrderGetDouble(ORDER_VOLUME_CURRENT), OrderGetDouble(ORDER_PRICE_OPEN), OrderGetDouble(ORDER_SL));
      if((open + r) / eq * 100.0 > InpMaxOpenRiskPct + 1e-9 && trade.OrderDelete(t))
         Print("[CAP] pending #", t, " removed: it would take open risk above ", DoubleToString(InpMaxOpenRiskPct, 2), "%");
   }
}

// Requested (pending) price of the order that opened a position.
double RequestedPrice(ulong posId, double fallback)
{
   for(int i = 0; i < REQCACHE; i++) if(g_reqId[i] == posId) return g_reqPx[i];
   double px = fallback;
   if(HistoryOrderSelect(posId))
   {
      double p = HistoryOrderGetDouble(posId, ORDER_PRICE_OPEN);
      if(p > 0.0) px = p;
   }
   g_reqId[g_reqNext] = posId; g_reqPx[g_reqNext] = px;
   g_reqNext = (g_reqNext + 1) % REQCACHE;
   return px;
}

bool AlreadyFixed(ulong posId)
{
   for(int i = 0; i < REQCACHE; i++) if(g_fixedId[i] == posId) return true;
   return false;
}
void MarkFixed(ulong posId)
{
   g_fixedId[g_fixedNext] = posId;
   g_fixedNext = (g_fixedNext + 1) % REQCACHE;
}

//==================================================================
// CONTEXT
//==================================================================
void RefreshContext()
{
   g_stopsDist  = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL)  * g_point;
   g_freezeDist = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL) * g_point;
   double ref = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   g_fracMin = InpX9_FracMinPct / 100.0 * ref;
   if(g_fracMin < 2.0 * g_stopsDist) g_fracMin = 2.0 * g_stopsDist;
}
double BuyOff(int k)  { return (P[k].buyOff  + InpAdjEntry) / 100.0 * SymbolInfoDouble(_Symbol, SYMBOL_BID); }
double SellOff(int k) { return (P[k].sellOff + InpAdjEntry) / 100.0 * SymbolInfoDouble(_Symbol, SYMBOL_BID); }

//==================================================================
// SWING ENGINE - SWING FINDER (per strategy k)
// Most recent fractal (R right / L left) on the strategy's timeframe that:
//  * is still unbroken (no bar since, incl. the forming bar, exceeds it)
//  * is at least FracMin away from price
//  * has no duplicate pending order of this strategy at its entry level
//==================================================================
bool X9Duplicate(int k, bool isBuy, double entry)
{
   double dup = InpX9_DupPoints * g_point;
   ENUM_ORDER_TYPE ot = isBuy ? ORDER_TYPE_BUY_STOP : ORDER_TYPE_SELL_STOP;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong t = OrderGetTicket(i);
      if(t == 0) continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol) continue;
      if(OrderGetInteger(ORDER_MAGIC) != g_magic[k]) continue;
      if((ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE) != ot) continue;
      if(MathAbs(OrderGetDouble(ORDER_PRICE_OPEN) - entry) < dup) return true;
   }
   if(InpX9_BlockSameLvl)
   {
      ENUM_POSITION_TYPE pt = isBuy ? POSITION_TYPE_BUY : POSITION_TYPE_SELL;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong t = PositionGetTicket(i);
         if(t == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
         if(PositionGetInteger(POSITION_MAGIC) != g_magic[k]) continue;
         if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) != pt) continue;
         double req = RequestedPrice((ulong)PositionGetInteger(POSITION_IDENTIFIER), PositionGetDouble(POSITION_PRICE_OPEN));
         if(MathAbs(req - entry) < dup) return true;
      }
   }
   return false;
}

double X9FindSwing(int k, bool findHigh, datetime &swingTime)
{
   swingTime = 0;
   int fr = P[k].fr, fl = P[k].fl;
   int need = P[k].search + fl + 2;
   MqlRates r[];
   ArraySetAsSeries(r, true);
   int got = CopyRates(_Symbol, P[k].tf, 0, need, r);
   if(got < fr + fl + 2) return 0.0;

   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double bOff = BuyOff(k), sOff = SellOff(k);

   // extremes of bars 0 .. bar-1 (bars newer than the candidate)
   double hiSince = r[0].high, loSince = r[0].low;
   for(int b = 1; b <= fr; b++) { hiSince = MathMax(hiSince, r[b].high); loSince = MathMin(loSince, r[b].low); }

   for(int bar = fr + 1; bar < P[k].search && bar + fl < got; bar++)
   {
      double p = findHigh ? r[bar].high : r[bar].low;
      bool ok = true;
      for(int j = 1; j <= fr && ok; j++)
         if(findHigh ? (r[bar - j].high > p) : (r[bar - j].low < p)) ok = false;
      for(int j = 1; j <= fl && ok; j++)
         if(findHigh ? (r[bar + j].high > p) : (r[bar + j].low < p)) ok = false;
      if(ok)
      {
         if(findHigh) ok = (p > ask + g_fracMin) && (p >= hiSince);
         else         ok = (p < bid - g_fracMin) && (p <= loSince);
      }
      if(ok)
      {
         double sw    = NormPrice(p);
         double entry = findHigh ? NormPrice(sw + bOff) : NormPrice(sw - sOff);
         if(!X9Duplicate(k, findHigh, entry)) { swingTime = r[bar].time; return sw; }
      }
      hiSince = MathMax(hiSince, r[bar].high);
      loSince = MathMin(loSince, r[bar].low);
   }
   return 0.0;
}

void DrawSwing(int k, bool isHigh, datetime t, double p)
{
   if(!InpDrawSwings || !g_drawOK || t == 0) return;
   string n = StringFormat("LH4_S%d_%s_%I64d", k + 1, isHigh ? "H" : "L", (long)t);
   if(ObjectFind(0, n) >= 0) return;
   if(!ObjectCreate(0, n, OBJ_ARROW, 0, t, p)) return;
   ObjectSetInteger(0, n, OBJPROP_ARROWCODE, isHigh ? 234 : 233);
   ObjectSetInteger(0, n, OBJPROP_ANCHOR, isHigh ? ANCHOR_BOTTOM : ANCHOR_TOP);
   ObjectSetInteger(0, n, OBJPROP_COLOR, isHigh ? clrOrange : clrDeepSkyBlue);
   ObjectSetInteger(0, n, OBJPROP_WIDTH, 1);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
   ObjectSetString(0, n, OBJPROP_TOOLTIP, StringFormat("Strategy %d swing %s", k + 1, isHigh ? "high" : "low"));
}

//==================================================================
// SWING ENGINE - PLACE ONE STOP ORDER (strategy k)
//==================================================================
bool X9PlaceEntry(int k, bool isBuy)
{
   datetime swT = 0;
   double swing = X9FindSwing(k, isBuy, swT);
   if(swing <= 0.0) return false;

   long   mg = g_magic[k];
   ENUM_ORDER_TYPE ot = isBuy ? ORDER_TYPE_BUY_STOP : ORDER_TYPE_SELL_STOP;
   double entry = isBuy ? NormPrice(swing + BuyOff(k)) : NormPrice(swing - SellOff(k));
   double half  = g_tick * 0.5;

   // a better (closer to price) order of this side already exists -> nothing to do
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong t = OrderGetTicket(i);
      if(t == 0) continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol) continue;
      if(OrderGetInteger(ORDER_MAGIC) != mg) continue;
      if((ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE) != ot) continue;
      double op = OrderGetDouble(ORDER_PRICE_OPEN);
      if(isBuy  && op <= entry + half) return false;
      if(!isBuy && op >= entry - half) return false;
   }

   // at the pending limit: replace the worst order only if the new one is better
   ulong replaceT = 0;
   if(CountPending(mg, ot) >= P[k].maxPend)
   {
      double worst = isBuy ? -DBL_MAX : DBL_MAX;
      for(int i = OrdersTotal() - 1; i >= 0; i--)
      {
         ulong t = OrderGetTicket(i);
         if(t == 0) continue;
         if(OrderGetString(ORDER_SYMBOL) != _Symbol) continue;
         if(OrderGetInteger(ORDER_MAGIC) != mg) continue;
         if((ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE) != ot) continue;
         double op = OrderGetDouble(ORDER_PRICE_OPEN);
         if(isBuy  && op > worst) { worst = op; replaceT = t; }
         if(!isBuy && op < worst) { worst = op; replaceT = t; }
      }
      if(replaceT == 0) return false;
      if(isBuy  && entry >= worst - half) return false;
      if(!isBuy && entry <= worst + half) return false;
   }

   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);

   // broker stop / freeze levels for the pending price
   double lvl = MathMax(g_stopsDist, g_freezeDist);
   if(isBuy  && !(ask < entry - lvl)) return false;
   if(!isBuy && !(bid > entry + lvl)) return false;

   // % stops measured from the entry price
   double slD = P[k].sl / 100.0 * entry;
   double tpD = P[k].tp / 100.0 * entry;
   if(slD < 2.0 * g_stopsDist) slD = 2.0 * g_stopsDist;
   if(tpD < 2.0 * g_stopsDist) tpD = 2.0 * g_stopsDist;
   double sl = isBuy ? NormPrice(entry - slD) : NormPrice(entry + slD);
   double tp = isBuy ? NormPrice(entry + tpD) : NormPrice(entry - tpD);

   double lots = LotsFor(k, isBuy, entry, slD);
   if(lots <= 0.0) return false;

   // open-risk cap: open positions + this order
   if(!CapOK(LossAtStop(isBuy, lots, entry, sl)))
   {
      if(TimeCurrent() - g_lastCapMsg >= 3600)
      { g_lastCapMsg = TimeCurrent(); Print("[CAP] S", k + 1, " order skipped: open risk would exceed ", DoubleToString(InpMaxOpenRiskPct, 2), "%"); }
      return false;
   }

   // margin
   double margin = 0.0;
   if(!OrderCalcMargin(isBuy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, lots, isBuy ? ask : bid, margin)) return false;
   if(AccountInfoDouble(ACCOUNT_MARGIN_FREE) < margin) return false;

   // broker order-count limit
   long lim = AccountInfoInteger(ACCOUNT_LIMIT_ORDERS);
   if(lim > 0 && PositionsTotal() + OrdersTotal() >= lim && replaceT == 0) return false;

   // all checks passed - only now remove the order being replaced
   if(replaceT != 0 && !trade.OrderDelete(replaceT)) return false;

   trade.SetExpertMagicNumber((ulong)mg);
   string cm = InpComment + " S" + IntegerToString(k + 1);
   bool ok = isBuy ? trade.BuyStop(lots, entry, _Symbol, sl, tp, ORDER_TIME_GTC, 0, cm)
                   : trade.SellStop(lots, entry, _Symbol, sl, tp, ORDER_TIME_GTC, 0, cm);
   if(ok && trade.ResultOrder() > 0)
   {
      DrawSwing(k, isBuy, swT, swing);
      return true;
   }
   Print("[S", k + 1, "] ", (isBuy ? "BuyStop" : "SellStop"), " failed @", DoubleToString(entry, g_digits),
         " ret=", trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());
   return false;
}

void X9ProcessEntries(int k)
{
   if(BuysAllowed())
   {
      if(CountPositions(g_magic[k], POSITION_TYPE_BUY) < P[k].maxPos) X9PlaceEntry(k, true);
      else DeletePending(g_magic[k], ORDER_TYPE_BUY_STOP);
   }
   if(SellsAllowed())
   {
      if(CountPositions(g_magic[k], POSITION_TYPE_SELL) < P[k].maxPos) X9PlaceEntry(k, false);
      else DeletePending(g_magic[k], ORDER_TYPE_SELL_STOP);
   }
}

// keep at most MaxPending per side: delete the furthest-from-price first
void X9TrimPending(int k, bool isBuy)
{
   ENUM_ORDER_TYPE ot = isBuy ? ORDER_TYPE_BUY_STOP : ORDER_TYPE_SELL_STOP;
   long mg = g_magic[k];
   int guard = 0;
   while(CountPending(mg, ot) > P[k].maxPend && guard++ < 50)
   {
      double worst = isBuy ? -DBL_MAX : DBL_MAX;
      ulong  worstT = 0;
      for(int i = OrdersTotal() - 1; i >= 0; i--)
      {
         ulong t = OrderGetTicket(i);
         if(t == 0) continue;
         if(OrderGetString(ORDER_SYMBOL) != _Symbol) continue;
         if(OrderGetInteger(ORDER_MAGIC) != mg) continue;
         if((ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE) != ot) continue;
         double op = OrderGetDouble(ORDER_PRICE_OPEN);
         if(isBuy  && op > worst) { worst = op; worstT = t; }
         if(!isBuy && op < worst) { worst = op; worstT = t; }
      }
      if(worstT == 0 || !trade.OrderDelete(worstT)) break;
   }
}

//==================================================================
// SWING ENGINE - MANAGE OPEN POSITIONS (SL/TP repair, trailing, salvage, BE)
//==================================================================
bool ModifyPos(ulong ticket, double sl, double tp)
{
   if(!trade.PositionModify(ticket, sl, tp))
   {
      Print("[MOD] #", ticket, " failed ret=", trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());
      return false;
   }
   return true;
}

void X9Manage(int k, bool isBuy)
{
   double half = g_tick * 0.5;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != g_magic[k]) continue;
      ENUM_POSITION_TYPE pt = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      if(isBuy  && pt != POSITION_TYPE_BUY)  continue;
      if(!isBuy && pt != POSITION_TYPE_SELL) continue;

      ulong  posId = (ulong)PositionGetInteger(POSITION_IDENTIFIER);
      double open  = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl    = PositionGetDouble(POSITION_SL);
      double tp    = PositionGetDouble(POSITION_TP);
      double ref   = RequestedPrice(posId, open);       // pending price before slippage
      double bid   = SymbolInfoDouble(_Symbol, SYMBOL_BID);
      double ask   = SymbolInfoDouble(_Symbol, SYMBOL_ASK);

      double slD   = P[k].sl  / 100.0 * ref;
      double tpD   = P[k].tp  / 100.0 * ref;
      double trD   = P[k].trD / 100.0 * ref;
      double trSt  = P[k].trS / 100.0 * ref;
      double trMx  = P[k].trM / 100.0 * ref;
      double svT   = P[k].svT / 100.0 * ref;
      double svX   = P[k].svX / 100.0 * ref;
      double beT   = P[k].beT / 100.0 * ref;
      double beL   = P[k].beL / 100.0 * ref;
      if(slD < 2.0 * g_stopsDist) slD = 2.0 * g_stopsDist;
      if(tpD < 2.0 * g_stopsDist) tpD = 2.0 * g_stopsDist;
      if(trD > 0.0 && trD < MathMax(g_stopsDist, g_freezeDist)) trD = MathMax(g_stopsDist, g_freezeDist);

      // 1) missing SL / TP
      if(sl == 0.0 || tp == 0.0)
      {
         if(sl == 0.0) sl = isBuy ? NormPrice(open - slD) : NormPrice(open + slD);
         if(tp == 0.0) tp = isBuy ? NormPrice(open + tpD) : NormPrice(open - tpD);
         ModifyPos(ticket, sl, tp);
      }

      // 2) one-time slippage repair: keep the intended SL/TP distance from the real fill
      if(!AlreadyFixed(posId))
      {
         MarkFixed(posId);
         bool fresh = (TimeCurrent() - (datetime)PositionGetInteger(POSITION_TIME) <= 600);
         double wantSL = isBuy ? NormPrice(open - slD) : NormPrice(open + slD);
         double wantTP = isBuy ? NormPrice(open + tpD) : NormPrice(open - tpD);
         bool slWorse = isBuy ? (sl < wantSL - half) : (sl > wantSL + half);
         bool tpWorse = isBuy ? (tp < wantTP - half) : (tp > wantTP + half);
         if(fresh && (slWorse || tpWorse))
         {
            double nsl = slWorse ? wantSL : sl;
            double ntp = tpWorse ? wantTP : tp;
            bool valid = isBuy ? (nsl < bid - g_stopsDist && ntp > bid + g_stopsDist)
                               : (nsl > ask + g_stopsDist && ntp < ask - g_stopsDist);
            if(valid && ModifyPos(ticket, nsl, ntp)) { sl = nsl; tp = ntp; }
         }
      }

      // 3) price already beyond the stop but broker hasn't closed it -> close
      if(sl > 0.0 && ((isBuy && bid <= sl - g_tick) || (!isBuy && ask >= sl + g_tick)))
      {
         trade.PositionClose(ticket);
         continue;
      }

      bool slFrozen = (g_freezeDist > 0.0) && (isBuy ? (bid - sl <= g_freezeDist) : (sl - ask <= g_freezeDist));
      bool tpFrozen = (g_freezeDist > 0.0) && (isBuy ? (tp - bid <= g_freezeDist) : (ask - tp <= g_freezeDist));

      // 4) trailing stop (from TrailStart profit, stops once SL passes TrailMax)
      if(trD > 0.0 && !slFrozen)
      {
         if(isBuy && bid > open + trSt && sl < open + trMx)
         {
            double nsl = NormPrice(bid - trD);
            if(nsl > sl + half && nsl < bid - g_stopsDist && ModifyPos(ticket, nsl, tp)) sl = nsl;
         }
         else if(!isBuy && ask < open - trSt && sl > open - trMx)
         {
            double nsl = NormPrice(ask + trD);
            if(nsl < sl - half && nsl > ask + g_stopsDist && ModifyPos(ticket, nsl, tp)) sl = nsl;
         }
      }

      // 5) salvage: deep in loss -> pull TP toward price so a small bounce closes it
      if(svX > 0.0 && !tpFrozen)
      {
         if(isBuy && ask < ref - svT && ask < tp - svX)
         {
            double ntp = NormPrice(ask + svX);
            if(ntp < tp - half && ntp > bid + g_stopsDist && ModifyPos(ticket, sl, ntp)) tp = ntp;
         }
         else if(!isBuy && bid > ref + svT && bid > tp + svX)
         {
            double ntp = NormPrice(bid - svX);
            if(ntp > tp + half && ntp < ask - g_stopsDist && ModifyPos(ticket, sl, ntp)) tp = ntp;
         }
      }

      // 6) break-even (+lock)
      slFrozen = (g_freezeDist > 0.0) && (isBuy ? (bid - sl <= g_freezeDist) : (sl - ask <= g_freezeDist));
      if(beT > 0.0 && !slFrozen)
      {
         if(isBuy && bid > open + beT && sl < open + beL - half)
         {
            double nsl = NormPrice(open + beL);
            if(nsl < bid - g_stopsDist && ModifyPos(ticket, nsl, tp)) sl = nsl;
         }
         else if(!isBuy && ask < open - beT && sl > open - beL + half)
         {
            double nsl = NormPrice(open - beL);
            if(nsl > ask + g_stopsDist && ModifyPos(ticket, nsl, tp)) sl = nsl;
         }
      }
   }
}

//==================================================================
// LONDON SESSION BREAKOUT (unchanged model from V3.0, new lot sizing + cap)
//==================================================================
void DrawLDBox(string name, datetime t1, datetime t2, double hi, double lo)
{
   if(!InpDrawLDBox || !g_drawOK) return;
   if(ObjectFind(0, name) < 0)
   {
      if(!ObjectCreate(0, name, OBJ_RECTANGLE, 0, t1, hi, t2, lo)) return;
      ObjectSetInteger(0, name, OBJPROP_COLOR, InpLDBoxColor);
      ObjectSetInteger(0, name, OBJPROP_FILL, false);
      ObjectSetInteger(0, name, OBJPROP_BACK, true);
      ObjectSetInteger(0, name, OBJPROP_WIDTH, 1);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
   }
   ObjectMove(0, name, 0, t1, hi);
   ObjectMove(0, name, 1, t2, lo);
}

bool RangeFromM1(datetime fromSrv, datetime toSrv, double &hi, double &lo)
{
   MqlRates r[];
   int n = CopyRates(_Symbol, PERIOD_M1, fromSrv, toSrv, r);
   if(n <= 0) return false;
   hi = -DBL_MAX; lo = DBL_MAX;
   for(int i = 0; i < n; i++)
   {
      if(r[i].time < fromSrv || r[i].time >= toSrv) continue;
      hi = MathMax(hi, r[i].high);
      lo = MathMin(lo, r[i].low);
   }
   return (hi > lo && hi > 0.0);
}

void LDManage()
{
   double half = g_tick * 0.5;
   bool anyFilledToday = false;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != g_magicLD) continue;
      bool   isBuy = ((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      double open  = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl    = PositionGetDouble(POSITION_SL);
      double tp    = PositionGetDouble(POSITION_TP);
      double bid   = SymbolInfoDouble(_Symbol, SYMBOL_BID);
      double ask   = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      if(g_ldPlacedAt > 0 && (datetime)PositionGetInteger(POSITION_TIME) >= g_ldPlacedAt) anyFilledToday = true;

      if(InpLD_TrailStartPts <= 0 || InpLD_TrailDistPts <= 0) continue;
      double st = InpLD_TrailStartPts * g_point, ds = MathMax(InpLD_TrailDistPts * g_point, MathMax(g_stopsDist, g_freezeDist));
      if(isBuy && bid - open >= st)
      {
         double nsl = NormPrice(bid - ds);
         if(nsl > open && (sl == 0.0 || nsl > sl + half) && nsl < bid - g_stopsDist) ModifyPos(ticket, nsl, tp);
      }
      else if(!isBuy && open - ask >= st)
      {
         double nsl = NormPrice(ask + ds);
         if(nsl < open && (sl == 0.0 || nsl < sl - half) && nsl > ask + g_stopsDist) ModifyPos(ticket, nsl, tp);
      }
   }
   if(InpLD_OCO && anyFilledToday)
   {
      DeletePending(g_magicLD, ORDER_TYPE_BUY_STOP);
      DeletePending(g_magicLD, ORDER_TYPE_SELL_STOP);
   }
}

int CountLDPositions()
{
   return CountPositions(g_magicLD, POSITION_TYPE_BUY) + CountPositions(g_magicLD, POSITION_TYPE_SELL);
}

void LDProcess(bool entriesAllowed)
{
   datetime srv = TimeCurrent();
   datetime gmt = ServerToGMT(srv);
   long     off = (long)srv - (long)gmt;
   datetime gDay = gmt - (gmt % 86400);
   datetime sG = gDay + InpLD_StartHour * 3600 + InpLD_StartMin * 60;
   datetime eG = gDay + InpLD_EndHour   * 3600 + InpLD_EndMin   * 60;
   datetime sS = (datetime)((long)sG + off), eS = (datetime)((long)eG + off);

   if(gDay != g_ldDay) { g_ldDay = gDay; g_ldPlaced = false; g_ldHigh = 0; g_ldLow = 0; }

   if(gmt >= sG && gmt < eG)
   {
      static datetime lastBoxMin = 0;
      datetime m = srv - (srv % 60);
      if(m != lastBoxMin)
      {
         lastBoxMin = m;
         double hi, lo;
         if(RangeFromM1(sS, srv + 60, hi, lo))
         {
            g_ldHigh = hi; g_ldLow = lo;
            DrawLDBox("LH4_LD_" + IntegerToString((long)gDay), sS, eS, hi, lo);
         }
      }
      return;
   }

   if(gmt < eG || g_ldPlaced) return;
   if(gmt >= eG + InpLD_MaxDelayMin * 60) { g_ldPlaced = true; return; }   // too late today
   if(!entriesAllowed) return;                                              // retry next tick

   g_ldPlaced = true;
   g_ldPlacedAt = srv;
   double hi, lo;
   if(!RangeFromM1(sS, eS, hi, lo)) { Print("[LD] no M1 data for the session range"); return; }
   g_ldHigh = hi; g_ldLow = lo;
   DrawLDBox("LH4_LD_" + IntegerToString((long)gDay), sS, eS, hi, lo);

   if(CountLDPositions() >= InpLD_MaxPositions) return;

   double slD = InpLD_SLPoints * g_point, tpD = InpLD_TPPoints * g_point;
   if(slD < 2.0 * g_stopsDist) slD = 2.0 * g_stopsDist;
   if(tpD < 2.0 * g_stopsDist) tpD = 2.0 * g_stopsDist;
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK), bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double lvl = MathMax(g_stopsDist, g_freezeDist);
   trade.SetExpertMagicNumber((ulong)g_magicLD);

   if(BuysAllowed())
   {
      double e = NormPrice(hi + InpLD_OffsetPoints * g_point);
      double lots = LotsFor(LDIDX, true, e, slD);
      if(ask >= e - lvl) Print("[LD] price already above the range high - no buy stop today");
      else if(lots <= 0.0) Print("[LD] buy stop skipped: share of 1R is below the minimum lot");
      else if(!CapOK(LossAtStop(true, lots, e, NormPrice(e - slD)))) Print("[CAP] LD buy stop skipped: open risk would exceed the cap");
      else if(!trade.BuyStop(lots, e, _Symbol, NormPrice(e - slD), NormPrice(e + tpD), ORDER_TIME_GTC, 0, InpComment + " LD"))
         Print("[LD] BuyStop failed ret=", trade.ResultRetcode());
   }
   if(SellsAllowed())
   {
      double e = NormPrice(lo - InpLD_OffsetPoints * g_point);
      double lots = LotsFor(LDIDX, false, e, slD);
      if(bid <= e + lvl) Print("[LD] price already below the range low - no sell stop today");
      else if(lots <= 0.0) Print("[LD] sell stop skipped: share of 1R is below the minimum lot");
      else if(!CapOK(LossAtStop(false, lots, e, NormPrice(e + slD)))) Print("[CAP] LD sell stop skipped: open risk would exceed the cap");
      else if(!trade.SellStop(lots, e, _Symbol, NormPrice(e + slD), NormPrice(e - tpD), ORDER_TIME_GTC, 0, InpComment + " LD"))
         Print("[LD] SellStop failed ret=", trade.ResultRetcode());
   }
}

//==================================================================
// PROP PROTECTIONS (equity based, correct day/week resets)
//==================================================================
void PropUpdate()
{
   datetime srv = TimeCurrent();
   datetime day = srv - (srv % 86400);
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   if(day != g_dayStart)
   {
      g_dayStart = day; g_dayBal = bal; g_blockDay = false;
      MqlDateTime dt; TimeToStruct(day, dt);
      datetime wk = (datetime)((long)day - (long)((dt.day_of_week + 6) % 7) * 86400);   // Monday
      if(wk != g_weekStart) { g_weekStart = wk; g_weekBal = bal; g_blockWeek = false; }
   }
   if(!InpUseProp) return;

   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   bool wasBlocked = (g_blockDay || g_blockWeek || g_blockAll);

   if(!g_blockDay && InpDailyLossPct > 0.0 && eq <= g_dayBal * (1.0 - InpDailyLossPct / 100.0))
      { g_blockDay = true; g_blockReason = "Daily loss limit"; }
   if(!g_blockDay && InpDailyTargetPct > 0.0 && eq >= g_dayBal * (1.0 + InpDailyTargetPct / 100.0))
      { g_blockDay = true; g_blockReason = "Daily target reached"; }
   if(!g_blockWeek && InpWeeklyLossPct > 0.0 && eq <= g_weekBal * (1.0 - InpWeeklyLossPct / 100.0))
      { g_blockWeek = true; g_blockReason = "Weekly loss limit"; }
   if(!g_blockAll && InpMaxLossPct > 0.0 && eq <= g_initBal * (1.0 - InpMaxLossPct / 100.0))
      { g_blockAll = true; g_blockReason = "Max loss limit"; }
   if(!g_blockAll && InpOverallTargetPct > 0.0 && eq >= g_initBal * (1.0 + InpOverallTargetPct / 100.0))
      { g_blockAll = true; g_blockReason = "Overall target reached"; }

   if(!wasBlocked && (g_blockDay || g_blockWeek || g_blockAll))
      Print("[PROP] ", g_blockReason, " - equity ", DoubleToString(eq, 2), ". Closing EA trades and pausing.");
}

bool PropBlocked() { return InpUseProp && (g_blockDay || g_blockWeek || g_blockAll); }

//==================================================================
// DASHBOARD
//==================================================================
#define DROWS 21
void DLabel(int row, string text, color c)
{
   string n = "LH4_D_" + IntegerToString(row);
   if(ObjectFind(0, n) < 0)
   {
      ObjectCreate(0, n, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, n, OBJPROP_XDISTANCE, 16);
      ObjectSetInteger(0, n, OBJPROP_YDISTANCE, 26 + row * 17);
      ObjectSetString(0, n, OBJPROP_FONT, "Consolas");
      ObjectSetInteger(0, n, OBJPROP_FONTSIZE, 9);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
   }
   ObjectSetString(0, n, OBJPROP_TEXT, text);
   ObjectSetInteger(0, n, OBJPROP_COLOR, c);
}

double TodayPL()
{
   if(!HistorySelect(g_dayStart, TimeCurrent() + 60)) return 0.0;
   double s = 0.0;
   for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
   {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0) continue;
      if(HistoryDealGetString(d, DEAL_SYMBOL) != _Symbol) continue;
      if(!IsOurMagic(HistoryDealGetInteger(d, DEAL_MAGIC))) continue;
      s += HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_COMMISSION) + HistoryDealGetDouble(d, DEAL_SWAP);
   }
   return s;
}

// lots and real risk (% of equity) one new order of strategy k would have at the current price
double PreviewRisk(int k, double &lots)
{
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double slD = InpLD_SLPoints * g_point;
   if(k < NSTRAT) slD = P[k].sl / 100.0 * bid;
   slD = MathMax(slD, 2.0 * g_stopsDist);
   lots = LotsFor(k, true, bid, slD);
   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   return (eq > 0.0 && lots > 0.0) ? LossAtStop(true, lots, bid, bid - slD) / eq * 100.0 : 0.0;
}

string TFName(ENUM_TIMEFRAMES tf) { string s = EnumToString(tf); StringReplace(s, "PERIOD_", ""); return s; }

void UpdateDashboard()
{
   if(!InpShowDashboard || !g_drawOK) return;
   uint now = GetTickCount();
   if(now - g_lastDash < 1000) return;
   g_lastDash = now;

   string bg = "LH4_D_BG";
   if(ObjectFind(0, bg) < 0)
   {
      ObjectCreate(0, bg, OBJ_RECTANGLE_LABEL, 0, 0, 0);
      ObjectSetInteger(0, bg, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, bg, OBJPROP_XDISTANCE, 6);
      ObjectSetInteger(0, bg, OBJPROP_YDISTANCE, 18);
      ObjectSetInteger(0, bg, OBJPROP_XSIZE, 470);
      ObjectSetInteger(0, bg, OBJPROP_YSIZE, DROWS * 17 + 14);
      ObjectSetInteger(0, bg, OBJPROP_BGCOLOR, C'18,22,30');
      ObjectSetInteger(0, bg, OBJPROP_BORDER_TYPE, BORDER_FLAT);
      ObjectSetInteger(0, bg, OBJPROP_COLOR, C'60,70,90');
      ObjectSetInteger(0, bg, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, bg, OBJPROP_HIDDEN, true);
   }

   double bal = AccountInfoDouble(ACCOUNT_BALANCE), eq = AccountInfoDouble(ACCOUNT_EQUITY);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double spr = (SymbolInfoDouble(_Symbol, SYMBOL_ASK) - bid) / g_point;
   double openRisk = (eq > 0.0) ? OpenPositionRisk() / eq * 100.0 : 0.0;
   double pl = TodayPL();
   double ddDay = (g_dayBal > 0.0) ? (g_dayBal - eq) / g_dayBal * 100.0 : 0.0;
   datetime gmt = ServerToGMT(TimeCurrent());
   string freq[] = { "Extremely low (1-3)", "Low (1-5)", "Moderate (1-7)", "High (1-8)", "Very high (1-9)", "Manual" };

   int row = 0;
   DLabel(row++, "LIQUIDITY HUNTER V4.0  |  " + _Symbol + "  |  " + freq[(int)InpFrequency], clrGold);
   string rs;
   if(InpRiskSystem == RISK_INFLUENCER)
   {
      string meth = (InpLotMethod == LOT_FIXED) ? "Fixed" : (InpLotMethod == LOT_TIERED ? "Tiered" : "RiskScale");
      rs = StringFormat("Risk: INFLUENCER (%s, tier divisor %.1f)", meth, g_tierDiv);
   }
   else
   {
      string base = (InpMyRiskMode == MY_PERCENT) ? StringFormat("%.2f%% equity", InpMyRiskPct)
                  : (InpMyRiskMode == MY_CASH ? StringFormat("%.2f cash", InpMyRiskCash) : StringFormat("%.2f lots", InpMyLots));
      rs = StringFormat("Risk: MINE  1R = %s, split over weight %.2f", base, g_sumMyW);
   }
   DLabel(row++, rs, clrWhite);
   DLabel(row++, StringFormat("Open risk now %.2f%%  (cap %.2f%%)", openRisk, InpMaxOpenRiskPct),
          (InpMaxOpenRiskPct > 0.0 && openRisk > InpMaxOpenRiskPct * 0.8) ? clrOrange : clrSilver);
   DLabel(row++, "Strat  TF  R/L    run  pos B/S pend B/S   lots  risk%", clrGray);
   for(int k = 0; k < NSTRAT; k++)
   {
      double lots = 0.0, rp = g_run[k] ? PreviewRisk(k, lots) : 0.0;
      string txt = StringFormat("S%d  %-3s %2d/%-2d   %-3s  %2d/%-2d   %2d/%-2d   %5.2f  %5.2f",
                   k + 1, TFName(P[k].tf), P[k].fr, P[k].fl, g_run[k] ? "ON" : "off",
                   CountPositions(g_magic[k], POSITION_TYPE_BUY), CountPositions(g_magic[k], POSITION_TYPE_SELL),
                   CountPending(g_magic[k], ORDER_TYPE_BUY_STOP), CountPending(g_magic[k], ORDER_TYPE_SELL_STOP), lots, rp);
      if(g_run[k] && lots <= 0.0) txt += "  (skip: below min lot)";
      DLabel(row++, txt, !g_run[k] ? clrDimGray : (rp > 1.0 ? clrOrange : clrSilver));
   }
   {
      double lots = 0.0, rp = InpLD_Enable ? PreviewRisk(LDIDX, lots) : 0.0;
      DLabel(row++, StringFormat("LD  London  %-3s  pos %d  pend %d/%d  lots %.2f  risk %.2f%%", InpLD_Enable ? "ON" : "off",
             CountLDPositions(), CountPending(g_magicLD, ORDER_TYPE_BUY_STOP), CountPending(g_magicLD, ORDER_TYPE_SELL_STOP), lots, rp),
             InpLD_Enable ? clrSilver : clrDimGray);
      DLabel(row++, StringFormat("LD range: %s - %s   placed: %s",
             g_ldHigh > 0 ? DoubleToString(g_ldHigh, g_digits) : "-", g_ldLow > 0 ? DoubleToString(g_ldLow, g_digits) : "-",
             g_ldPlaced ? "yes" : "no"), InpLD_Enable ? clrSilver : clrDimGray);
   }
   DLabel(row++, StringFormat("Balance %.2f   Equity %.2f", bal, eq), clrWhite);
   DLabel(row++, StringFormat("Today EA P/L: %.2f", pl), pl >= 0 ? InpWinColor : InpLossColor);
   DLabel(row++, StringFormat("Daily DD used: %.2f%% of %.1f%%", MathMax(0.0, ddDay), InpDailyLossPct), ddDay > InpDailyLossPct * 0.7 ? clrOrange : clrSilver);
   DLabel(row++, PropBlocked() ? ("PAUSED: " + g_blockReason) : "Status: trading", PropBlocked() ? clrTomato : clrLime);
   DLabel(row++, StringFormat("Spread %.0f pts (max %d)", spr, InpMaxSpreadPoints), SpreadOK() ? clrSilver : clrOrange);
   DLabel(row++, "Server " + TimeToString(TimeCurrent(), TIME_DATE | TIME_MINUTES) + "  GMT " + TimeToString(gmt, TIME_MINUTES), clrGray);
   ChartRedraw(0);
}

//==================================================================
// TRADE DRAWING (entry -> exit)
//==================================================================
void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &request, const MqlTradeResult &result)
{
   if(!InpDrawTrades || !g_drawOK) return;
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD) return;
   ulong d = trans.deal;
   if(d == 0 || !HistoryDealSelect(d)) return;
   if(HistoryDealGetString(d, DEAL_SYMBOL) != _Symbol) return;
   if(HistoryDealGetInteger(d, DEAL_ENTRY) != DEAL_ENTRY_OUT) return;
   string   cmt   = HistoryDealGetString(d, DEAL_COMMENT);

   long     posId = HistoryDealGetInteger(d, DEAL_POSITION_ID);
   double   xPx   = HistoryDealGetDouble(d, DEAL_PRICE);
   datetime xT    = (datetime)HistoryDealGetInteger(d, DEAL_TIME);
   double   pnl   = HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_COMMISSION) + HistoryDealGetDouble(d, DEAL_SWAP);

   if(!HistorySelectByPosition(posId)) return;
   double eP = 0.0; datetime eT = 0; long eMagic = 0;
   for(int i = 0; i < HistoryDealsTotal(); i++)
   {
      ulong dd = HistoryDealGetTicket(i);
      if(dd == 0) continue;
      if(HistoryDealGetInteger(dd, DEAL_ENTRY) == DEAL_ENTRY_IN)
      {
         eMagic = HistoryDealGetInteger(dd, DEAL_MAGIC);
         if(!IsOurMagic(eMagic)) return;   // not our position
         eP = HistoryDealGetDouble(dd, DEAL_PRICE);
         eT = (datetime)HistoryDealGetInteger(dd, DEAL_TIME);
         break;
      }
   }
   if(eT == 0) return;
   int k = StratOfMagic(eMagic);
   string tag = (k == LDIDX) ? "LD" : "S" + IntegerToString(k + 1);
   string n = "LH4_T_" + IntegerToString(posId) + "_" + IntegerToString((long)d);
   if(ObjectCreate(0, n, OBJ_TREND, 0, eT, eP, xT, xPx))
   {
      ObjectSetInteger(0, n, OBJPROP_COLOR, pnl >= 0.0 ? InpWinColor : InpLossColor);
      ObjectSetInteger(0, n, OBJPROP_STYLE, STYLE_DOT);
      ObjectSetInteger(0, n, OBJPROP_WIDTH, 1);
      ObjectSetInteger(0, n, OBJPROP_RAY_RIGHT, false);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
      ObjectSetString(0, n, OBJPROP_TOOLTIP, StringFormat("%s  %s  P/L %.2f", tag, cmt, pnl));
   }
}

//==================================================================
// INIT / DEINIT
//==================================================================
int OnInit()
{
   ChartSetInteger(0, CHART_SHOW_GRID, false);

   g_point   = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   g_tick    = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(g_tick <= 0.0) g_tick = g_point;
   g_digits  = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   g_drawOK  = !(MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE));

   trade.SetDeviationInPoints(InpSlippagePoints);
   trade.SetTypeFillingBySymbol(_Symbol);
   trade.SetAsyncMode(false);

   // ---- presets + prop adjustments + validations (Gold X9 style) ----
   LoadPresets();
   for(int k = 0; k < NSTRAT; k++)
   {
      P[k].fr = MathMax(1, P[k].fr);
      P[k].fl = MathMax(1, P[k].fl);
      P[k].search = MathMax(P[k].fr + 2, P[k].search);
      P[k].sl  = P[k].sl + InpAdjSL;
      P[k].tp  = P[k].tp + InpAdjTP;
      P[k].trD = (P[k].trD > 0.0) ? MathMax(0.0, P[k].trD + InpAdjTrail) : 0.0;
      P[k].svT = P[k].svT + InpAdjSalvage;
      P[k].beT = (P[k].beT > 0.0) ? P[k].beT + InpAdjBE : 0.0;
      if(P[k].sl <= 0.0) P[k].sl = 1.0;
      if(P[k].tp <= 0.0) P[k].tp = 1.0;
      if(P[k].beT > 0.0 && P[k].beL >= P[k].beT) P[k].beL = P[k].beT / 2.0;
      if(P[k].maxPend < 1) { PrintFormat("Strategy %d: MaxPending must be >= 1", k + 1); return INIT_PARAMETERS_INCORRECT; }
      if(P[k].maxPos  < 1) { PrintFormat("Strategy %d: MaxPositions must be >= 1", k + 1); return INIT_PARAMETERS_INCORRECT; }
      g_magic[k] = InpMagic + k + 1;
      g_lastRescanBar[k] = 0;
      g_lastExitBar[k]   = 0;
   }
   g_magicLD = InpMagic + 20;

   // ---- which strategies run + the influencer tier divisor ----
   int upto = 9;
   switch(InpFrequency)
   {
      case FREQ_EXTREME_LOW: upto = 3; g_tierDiv = 3.0; break;
      case FREQ_LOW:         upto = 5; g_tierDiv = 4.0; break;
      case FREQ_MODERATE:    upto = 7; g_tierDiv = 5.0; break;
      case FREQ_HIGH:        upto = 8; g_tierDiv = 5.6; break;
      case FREQ_VERY_HIGH:   upto = 9; g_tierDiv = 6.0; break;
      default:               upto = 0; break;
   }
   int nRun = 0;
   for(int k = 0; k < NSTRAT; k++)
   {
      g_run[k] = (InpFrequency == FREQ_MANUAL) ? P[k].on : (k < upto);
      if(g_run[k]) nRun++;
   }
   if(InpFrequency == FREQ_MANUAL) g_tierDiv = MathMax(1.0, (double)nRun);
   if(nRun == 0 && !InpLD_Enable) { Print("Nothing to run: no strategy selected and London is off."); return INIT_PARAMETERS_INCORRECT; }

   // ---- my risk: 1R split over the weights of everything that runs ----
   g_sumMyW = 0.0;
   for(int k = 0; k < NSTRAT; k++) if(g_run[k]) g_sumMyW += MathMax(0.0, P[k].myw);
   if(InpLD_Enable) g_sumMyW += MathMax(0.0, InpLD_MyWeight);
   if(InpRiskSystem == RISK_MINE && g_sumMyW <= 0.0) { Print("My risk: all running strategies have weight 0."); return INIT_PARAMETERS_INCORRECT; }

   // magic clashes
   for(int a = 0; a < NSTRAT; a++)
      for(int b = a + 1; b < NSTRAT; b++)
         if(g_magic[a] == g_magic[b]) { Print("Magic clash"); return INIT_PARAMETERS_INCORRECT; }

   int ldStart = InpLD_StartHour * 60 + InpLD_StartMin, ldEnd = InpLD_EndHour * 60 + InpLD_EndMin;
   if(InpLD_Enable && (ldEnd <= ldStart || ldEnd > 24 * 60))
   {
      Print("London session must start and end on the same GMT day (end after start).");
      return INIT_PARAMETERS_INCORRECT;
   }

   ArrayInitialize(g_reqId, 0);
   ArrayInitialize(g_reqPx, 0.0);
   ArrayInitialize(g_fixedId, 0);

   // initial balance for the overall limits
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   if(InpInitialBalance > 0.0) g_initBal = InpInitialBalance;
   else
   {
      string gv = "LH4_InitBal_" + IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN)) + "_" + IntegerToString(InpMagic);
      if(GlobalVariableCheck(gv) && !MQLInfoInteger(MQL_TESTER)) g_initBal = GlobalVariableGet(gv);
      else { g_initBal = bal; if(!MQLInfoInteger(MQL_TESTER)) GlobalVariableSet(gv, bal); }
   }
   g_dayStart = 0; g_weekStart = 0;
   PropUpdate();

   if(!MQLInfoInteger(MQL_TESTER))
   {
      long diff = (long)ServerToGMT(TimeTradeServer()) - (long)TimeGMT();
      if(MathAbs(diff) > 300)
         Print("[TZ] WARNING: server->GMT rule differs from the terminal by ", diff / 60,
               " min. Check InpTZMode / InpTZServerUTC, or London hours will be shifted.");
   }

   RefreshContext();
   PrintFormat("LH V4.0 started on %s | risk system %s | %d strategies running | London %s | open-risk cap %.2f%%",
               _Symbol, InpRiskSystem == RISK_MINE ? "MINE" : "INFLUENCER", nRun, InpLD_Enable ? "ON" : "off", InpMaxOpenRiskPct);
   for(int k = 0; k < NSTRAT; k++)
   {
      if(!g_run[k]) continue;
      double lots = 0.0, rp = PreviewRisk(k, lots);
      string share = (InpRiskSystem == RISK_MINE) ? StringFormat(" | share %.3fR", MyShare(k)) : StringFormat(" | weight %.3f / %.1f", P[k].xw, g_tierDiv);
      PrintFormat("  S%d %s %d/%d  SL %.3f%%%s | lots now %.2f = %.2f%% risk per order%s", k + 1, TFName(P[k].tf), P[k].fr, P[k].fl,
                  P[k].sl, share, lots, rp, lots <= 0.0 ? "  (SKIPPED: below the minimum lot)" : "");
   }
   if(InpLD_Enable)
   {
      double lots = 0.0, rp = PreviewRisk(LDIDX, lots);
      PrintFormat("  LD London | lots now %.2f = %.2f%% risk per order", lots, rp);
   }
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   ObjectsDeleteAll(0, "LH4_D_");
}

//==================================================================
// TICK
//==================================================================
void OnTick()
{
   RefreshContext();
   PropUpdate();
   VirtualExpiry();

   if(PropBlocked())
   {
      CloseAllOurPositions();
      DeleteAllOurPending();
      UpdateDashboard();
      return;
   }

   // ---- management (each strategy on its own exit timeframe) ----
   for(int k = 0; k < NSTRAT; k++)
   {
      // positions of a strategy that was switched off are still managed
      bool runExit = false;
      if(P[k].exitTf == PERIOD_CURRENT) runExit = true;
      else
      {
         datetime b = iTime(_Symbol, P[k].exitTf, 0);
         if(b != 0 && b != g_lastExitBar[k]) { g_lastExitBar[k] = b; runExit = true; }
      }
      if(runExit) { X9Manage(k, true); X9Manage(k, false); }
   }
   if(InpLD_Enable || CountLDPositions() > 0) LDManage();

   // ---- open-risk cap on existing pending orders (when a position count changes, and once a minute) ----
   static int      lastPos = -1;
   static datetime lastCapBar = 0;
   int pos = PositionsTotal();
   datetime m1 = iTime(_Symbol, PERIOD_M1, 0);
   if(pos != lastPos || m1 != lastCapBar) { lastPos = pos; lastCapBar = m1; CapSweepPending(); }

   // ---- entries ----
   datetime srv = TimeCurrent();
   bool entriesOK = DayAllowed(srv) && SpreadOK();
   int mins = (int)((srv % 86400) / 60);
   bool inBuffer = (InpX9_DaySwitchMin > 0) && (mins < InpX9_DaySwitchMin || mins >= 1440 - InpX9_DaySwitchMin);

   for(int k = 0; k < NSTRAT; k++)
   {
      if(!g_run[k] || inBuffer) continue;
      X9TrimPending(k, true);
      X9TrimPending(k, false);
      datetime rb = iTime(_Symbol, P[k].rescan, 0);
      if(rb != 0 && rb != g_lastRescanBar[k] && entriesOK)
      {
         g_lastRescanBar[k] = rb;
         for(int j = 0; j < P[k].maxPend; j++) X9ProcessEntries(k);
      }
   }

   if(InpLD_Enable) LDProcess(entriesOK);

   UpdateDashboard();
}
//+------------------------------------------------------------------+
