//+------------------------------------------------------------------+
//| Volatility HFT Hedger                                           |
//| Hybrid of volatility-hedge & breakout scalper                   |
//+------------------------------------------------------------------+
#property strict
#include <Trade/Trade.mqh>

CTrade trade;

//+------------------------------------------------------------------+
//| General Settings                                                  |
//+------------------------------------------------------------------+
input ulong   Magic_Number          = 92001;
input string  Trade_Comment         = "Volatility_HFT_Hedger";

//+------------------------------------------------------------------+
//| Trading Hours & Filters                                          |
//+------------------------------------------------------------------+
input bool    Use_Time_Filter       = true;
input int     Start_Hour            = 13;       // Trading start hour (server time)
input int     End_Hour              = 17;       // Trading end hour (server time)
input int     Max_Spread_Points     = 50;       // Maximum spread allowed (0 = ignore)
input int     Max_Slippage_Points   = 20;       // Maximum slippage tolerance

//+------------------------------------------------------------------+
//| Volatility Filter (Go Meter)                                    |
//+------------------------------------------------------------------+
input bool    Use_Volatility_Filter = true;
input ENUM_TIMEFRAMES Vol_TF        = PERIOD_M1; // Timeframe for ATR calculation
input int     ATR_Period            = 14;        // ATR period
input double  ATR_Min_Multiplier    = 1.5;       // ATR must be >= base_ATR * this
input int     ATR_Base_Period       = 100;       // Long-term ATR average length

//+------------------------------------------------------------------+
//| Trend Filter                                                     |
//+------------------------------------------------------------------+
input bool    Use_Trend_Filter      = true;
input int     MA_Fast_Period        = 50;       // Fast MA period
input int     MA_Slow_Period        = 100;      // Slow MA period

//+------------------------------------------------------------------+
//| Order Distances                                                  |
//+------------------------------------------------------------------+
input double  Delta_Mult            = 3.0;       // Distance of stops = spread * Delta_Mult
input double  Max_Dist_Mult         = 5.0;       // Maximum distance = spread * Max_Dist_Mult
input double  SL_Mult               = 4.0;      // SL distance = spread * SL_Mult (TIGHT stop loss)
input double  Min_R_Points          = 5;         // Minimum R points (ignore too small R)

//+------------------------------------------------------------------+
//| Trailing Stop                                                    |
//+------------------------------------------------------------------+
input bool    Use_Trailing          = true;
input double  Trail_Start_R         = 0.3;      // Start trailing after X * R profit
input int     Trail_Step_Points     = 10;       // Trailing step in points

//+------------------------------------------------------------------+
//| Scaling                                                          |
//+------------------------------------------------------------------+
input bool    Use_Scaling           = true;
input int     Max_Scale_Trades      = 3;        // Maximum scale trades per direction
input double  Scale_Delta_Mult      = 4.0;      // Distance of additional stops = spread * Scale_Delta_Mult
input int     Max_Total_Orders      = 10;       // Maximum total pending orders allowed (0 = unlimited)

//+------------------------------------------------------------------+
//| Money Management                                                 |
//+------------------------------------------------------------------+
input bool    Use_Risk_Percent      = true;
input double  Risk_Percent          = 1.0;      // Risk % of balance per initial trade
input double  Fixed_Lot             = 0.01;     // Fixed lot size (if Use_Risk_Percent = false)
input double  Min_Lot               = 0.01;      // Minimum lot size
input double  Max_Lot               = 10.0;      // Maximum lot size

//+------------------------------------------------------------------+
//| Execution Settings                                               |
//+------------------------------------------------------------------+
input int     Min_Modify_Interval_ms = 200;     // Minimum interval between order modifications (ms)

//--- Internal state
enum ModeEnum { MODE_IDLE = 0, MODE_PENDING, MODE_DIRECTIONAL };
ModeEnum g_mode = MODE_IDLE;

ulong  g_buyStopTicket  = 0;
ulong  g_sellStopTicket = 0;

datetime g_lastBarTime  = 0;
ulong    g_lastModTime_ms = 0;

// Track previous position count to detect closures
int g_prevPositionCount = 0;

// handles for indicators
int g_atr_handle = INVALID_HANDLE;
int ma_fast_handle = INVALID_HANDLE;
int ma_slow_handle = INVALID_HANDLE;

//+------------------------------------------------------------------+
//| Helper: get current spread in points                             |
//+------------------------------------------------------------------+
double GetSpreadPoints()
{
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   return (ask - bid) / _Point;
}

//+------------------------------------------------------------------+
//| Time filter                                                      |
//+------------------------------------------------------------------+
bool IsTradingTime()
{
   if(!Use_Time_Filter) return true;

   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   int h = dt.hour;

   if(Start_Hour == End_Hour) return true; // 24h
   if(Start_Hour < End_Hour)
      return (h >= Start_Hour && h < End_Hour);
   return (h >= Start_Hour || h < End_Hour); // spans midnight
}

//+------------------------------------------------------------------+
//| Spread filter                                                    |
//+------------------------------------------------------------------+
bool CheckSpread()
{
   if(Max_Spread_Points <= 0) return true;
   double spread = GetSpreadPoints();
   return (spread <= Max_Spread_Points);
}

//+------------------------------------------------------------------+
//| New bar check (PERIOD_CURRENT)                                   |
//+------------------------------------------------------------------+
bool IsNewBar()
{
   datetime t = iTime(_Symbol, PERIOD_CURRENT, 0);
   if(t != g_lastBarTime)
   {
      g_lastBarTime = t;
      return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| Volatility filter (ATR-based)                                    |
//+------------------------------------------------------------------+
bool IsVolatilityEnough()
{
   if(!Use_Volatility_Filter) return true;
   if(g_atr_handle == INVALID_HANDLE) return false;

   double atr_now[1];
   if(CopyBuffer(g_atr_handle, 0, 0, 1, atr_now) != 1)
      return false;

   // approximate long-term ATR by averaging last ATR_Base_Period values
   int len = MathMin(ATR_Base_Period, 500);
   double atr_hist[500];
   int copied = CopyBuffer(g_atr_handle, 0, 0, len, atr_hist);
   if(copied <= 0) return false;

   double sum = 0.0;
   for(int i = 0; i < copied; i++)
      sum += atr_hist[i];
   double atr_base = sum / copied;

   if(atr_base <= 0.0) return false;

   return (atr_now[0] >= atr_base * ATR_Min_Multiplier);
}

//+------------------------------------------------------------------+
//| Position selection helpers                                       |
//+------------------------------------------------------------------+
bool SelectPositionByTicket(ulong ticket)
{
   if(ticket == 0) return false;
   return PositionSelectByTicket(ticket);
}

// Count open positions with this magic and symbol
int CountPositions()
{
   int count = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(!PositionSelectByTicket(PositionGetTicket(i))) continue;
      if(PositionGetInteger(POSITION_MAGIC) != (long)Magic_Number) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      count++;
   }
   return count;
}

// Count positions of a given direction
int CountDirectionalPositions(int direction) // 1 = buy, -1 = sell
{
   int count = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(!PositionSelectByTicket(ticket)) continue;
      if(PositionGetInteger(POSITION_MAGIC) != (long)Magic_Number) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;

      long type = PositionGetInteger(POSITION_TYPE);
      if(direction == 1 && type == POSITION_TYPE_BUY) count++;
      if(direction == -1 && type == POSITION_TYPE_SELL) count++;
   }
   return count;
}

// Count total pending orders with this magic and symbol
int CountPendingOrders()
{
   int count = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0) continue;
      if(!OrderSelect(ticket)) continue;
      if(OrderGetInteger(ORDER_MAGIC) != (long)Magic_Number) continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol) continue;
      count++;
   }
   return count;
}

//+------------------------------------------------------------------+
//| Volume helpers                                                   |
//+------------------------------------------------------------------+
double NormalizeVolume(double vol)
{
   double minv = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxv = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(vol < minv) vol = minv;
   if(vol > maxv) vol = maxv;
   return MathFloor(vol / step) * step;
}

double ValuePerPoint()
{
   double tick_value = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double tick_size  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tick_size <= 0.0) return 0.0;
   return tick_value / tick_size * _Point;
}

double CalculateLot(double r_points)
{
   if(!Use_Risk_Percent) return NormalizeVolume(Fixed_Lot);
   if(r_points <= 0.0)   return NormalizeVolume(Fixed_Lot);

   double balance    = AccountInfoDouble(ACCOUNT_BALANCE);
   double risk_money = balance * (Risk_Percent / 100.0);

   double vpp = ValuePerPoint();
   if(vpp <= 0.0) return NormalizeVolume(Fixed_Lot);

   double risk_per_lot = r_points * vpp;
   if(risk_per_lot <= 0.0) return NormalizeVolume(Fixed_Lot);

   double lots = risk_money / risk_per_lot;
   lots = NormalizeVolume(lots);
   if(lots < Min_Lot) lots = Min_Lot;
   if(lots > Max_Lot) lots = Max_Lot;
   return lots;
}

//+------------------------------------------------------------------+
//| Trend filter (EMA fast/slow)                                     |
//+------------------------------------------------------------------+
bool IsTrendAllowed(int direction) // 1 = long, -1 = short
{
   if(!Use_Trend_Filter) return true;

   double fast[1], slow[1];
   if(ma_fast_handle == INVALID_HANDLE || ma_slow_handle == INVALID_HANDLE)
      return false;

   if(CopyBuffer(ma_fast_handle, 0, 1, 1, fast) != 1) return false;
   if(CopyBuffer(ma_slow_handle, 0, 1, 1, slow) != 1) return false;

   if(direction == 1) return (fast[0] > slow[0]);
   if(direction == -1) return (fast[0] < slow[0]);
   return true;
}

//+------------------------------------------------------------------+
//| Pending order management                                         |
//+------------------------------------------------------------------+
bool PendingOrderExists(ulong ticket)
{
   if(ticket == 0) return false;
   if(!OrderSelect(ticket)) return false;
   return true;
}

void CancelPending(ulong &ticket)
{
   if(ticket == 0) return;
   if(OrderSelect(ticket))
   {
      trade.OrderDelete(ticket);
   }
   ticket = 0;
}

void CancelAllPendings()
{
   CancelPending(g_buyStopTicket);
   CancelPending(g_sellStopTicket);
}

void PlaceInitialPendings()
{
   double spread = GetSpreadPoints();
   if(spread <= 0.0) return;

   double delta_points = spread * Delta_Mult;
   double max_dist     = spread * Max_Dist_Mult;

   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);

   double buy_price  = ask + delta_points * _Point;
   double sell_price = bid - delta_points * _Point;

   // Ensure we don't exceed max_dist from mid
   double mid = (ask + bid) * 0.5;
   buy_price  = MathMin(buy_price,  mid + max_dist * _Point);
   sell_price = MathMax(sell_price, mid - max_dist * _Point);

   double sl_dist_points = spread * SL_Mult;
   if(sl_dist_points < Min_R_Points) sl_dist_points = Min_R_Points;

   double buy_sl  = buy_price  - sl_dist_points * _Point;
   double sell_sl = sell_price + sl_dist_points * _Point;

   double lots = CalculateLot(sl_dist_points);
   if(lots <= 0.0) return;

   trade.SetExpertMagicNumber(Magic_Number);
   trade.SetDeviationInPoints(Max_Slippage_Points);

   // Buy stop (no TP - trailing stop handles exits)
   if(trade.BuyStop(lots, buy_price, _Symbol, buy_sl, 0.0, ORDER_TIME_GTC, 0, Trade_Comment))
      g_buyStopTicket = trade.ResultOrder();

   // Sell stop (no TP - trailing stop handles exits)
   if(trade.SellStop(lots, sell_price, _Symbol, sell_sl, 0.0, ORDER_TIME_GTC, 0, Trade_Comment))
      g_sellStopTicket = trade.ResultOrder();

   g_mode = MODE_PENDING;
}

// Called periodically to keep pending stops around current price
void MaintainPendings()
{
   if(g_mode != MODE_PENDING) return;

   ulong now_ms = GetTickCount();
   if(now_ms - g_lastModTime_ms < (ulong)Min_Modify_Interval_ms)
      return;

   double spread = GetSpreadPoints();
   if(spread <= 0.0) return;

   double delta_points = spread * Delta_Mult;
   double max_dist     = spread * Max_Dist_Mult;

   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double mid = (ask + bid) * 0.5;

   // Recalculate desired prices
   double desired_buy  = ask + delta_points * _Point;
   double desired_sell = bid - delta_points * _Point;

   desired_buy  = MathMin(desired_buy,  mid + max_dist * _Point);
   desired_sell = MathMax(desired_sell, mid - max_dist * _Point);

  // Modify buy stop
  if(PendingOrderExists(g_buyStopTicket))
   {
      double cur_price = OrderGetDouble(ORDER_PRICE_OPEN);
      if(MathAbs(cur_price - desired_buy) > (_Point * spread)) // move threshold
      {
         double sl_dist_points = spread * SL_Mult;
         double sl = desired_buy - sl_dist_points * _Point;
        trade.OrderModify(
           g_buyStopTicket,
           desired_buy,          // new price
           sl,                   // new SL
           0.0,                  // no TP - trailing stop handles exits
           ORDER_TIME_GTC,       // time type
           0,                    // expiration
           0.0                   // stoplimit (unused)
        );
      }
   }
   else
   {
      // Order was filled or deleted, reset ticket
      g_buyStopTicket = 0;
   }

  // Modify sell stop
  if(PendingOrderExists(g_sellStopTicket))
   {
      double cur_price = OrderGetDouble(ORDER_PRICE_OPEN);
      if(MathAbs(cur_price - desired_sell) > (_Point * spread))
      {
         double sl_dist_points = spread * SL_Mult;
         double sl = desired_sell + sl_dist_points * _Point;
        trade.OrderModify(
           g_sellStopTicket,
           desired_sell,
           sl,
           0.0,                  // no TP - trailing stop handles exits
           ORDER_TIME_GTC,
           0,
           0.0
        );
      }
   }
   else
   {
      // Order was filled or deleted, reset ticket
      g_sellStopTicket = 0;
   }

   g_lastModTime_ms = GetTickCount();
}

//+------------------------------------------------------------------+
//| Simple trailing based on R                                       |
//+------------------------------------------------------------------+
void UpdateTrailingStops()
{
   if(!Use_Trailing) return;
   if(Trail_Step_Points <= 0) return;

   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(!PositionSelectByTicket(ticket)) continue;
      if(PositionGetInteger(POSITION_MAGIC) != (long)Magic_Number) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;

      long   type = PositionGetInteger(POSITION_TYPE);
      double open = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl   = PositionGetDouble(POSITION_SL);
      if(sl <= 0.0) continue;

      double r_points = MathAbs(open - sl) / _Point;
      if(r_points <= 0.0) continue;

      double start_points = Trail_Start_R * r_points;

      if(type == POSITION_TYPE_BUY)
      {
         double profit_points = (bid - open) / _Point;
         if(profit_points < start_points) continue;

         double new_sl = bid - Trail_Step_Points * _Point;
         if(new_sl > sl && new_sl < bid)
            trade.PositionModify(_Symbol, new_sl, 0.0); // No TP - trailing handles exits
      }
      else if(type == POSITION_TYPE_SELL)
      {
         double profit_points = (open - ask) / _Point;
         if(profit_points < start_points) continue;

         double new_sl = ask + Trail_Step_Points * _Point;
         if(new_sl < sl && new_sl > ask)
            trade.PositionModify(_Symbol, new_sl, 0.0); // No TP - trailing handles exits
      }
   }
}

//+------------------------------------------------------------------+
//| Scaling: add extra stops in direction of last filled position    |
//+------------------------------------------------------------------+
void TryScaleIn(int direction)
{
   if(!Use_Scaling) return;
   if(direction != 1 && direction != -1) return;

   // Check max orders limit
   if(Max_Total_Orders > 0 && CountPendingOrders() >= Max_Total_Orders) return;

   int dirCount = CountDirectionalPositions(direction);
   if(dirCount >= Max_Scale_Trades) return;

   double spread = GetSpreadPoints();
   if(spread <= 0.0) return;

   double delta_points = spread * Scale_Delta_Mult;

   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);

   double price = (direction == 1) ? ask : bid;
   double stop_price = (direction == 1)
                       ? price + delta_points * _Point
                       : price - delta_points * _Point;

   double sl_dist_points = spread * SL_Mult;
   double sl = (direction == 1)
               ? stop_price - sl_dist_points * _Point
               : stop_price + sl_dist_points * _Point;

   double lots = CalculateLot(sl_dist_points);
   if(lots <= 0.0) return;

   trade.SetExpertMagicNumber(Magic_Number);
   trade.SetDeviationInPoints(Max_Slippage_Points);

   if(direction == 1)
      trade.BuyStop(lots, stop_price, _Symbol, sl, 0.0, ORDER_TIME_GTC, 0, Trade_Comment);
   else
      trade.SellStop(lots, stop_price, _Symbol, sl, 0.0, ORDER_TIME_GTC, 0, Trade_Comment);
}

//+------------------------------------------------------------------+
//| OnInit / OnDeinit                                                 |
//+------------------------------------------------------------------+
int OnInit()
{
   if(Use_Trend_Filter)
   {
      ma_fast_handle = iMA(_Symbol, PERIOD_CURRENT, MA_Fast_Period, 0, MODE_EMA, PRICE_CLOSE);
      ma_slow_handle = iMA(_Symbol, PERIOD_CURRENT, MA_Slow_Period, 0, MODE_EMA, PRICE_CLOSE);
   }

   if(Use_Volatility_Filter)
   {
      g_atr_handle = iATR(_Symbol, Vol_TF, ATR_Period);
   }

   g_mode = MODE_IDLE;
   g_buyStopTicket = 0;
   g_sellStopTicket = 0;
   g_lastBarTime = 0;
   g_lastModTime_ms = GetTickCount();
   g_prevPositionCount = 0;

   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   CancelAllPendings();
   if(ma_fast_handle != INVALID_HANDLE) IndicatorRelease(ma_fast_handle);
   if(ma_slow_handle != INVALID_HANDLE) IndicatorRelease(ma_slow_handle);
   if(g_atr_handle  != INVALID_HANDLE) IndicatorRelease(g_atr_handle);
}

//+------------------------------------------------------------------+
//| OnTick                                                            |
//+------------------------------------------------------------------+
void OnTick()
{
   UpdateTrailingStops();

   // Detect position closures and cancel opposite pending orders
   int currentPosCount = CountPositions();
   if(g_prevPositionCount > 0 && currentPosCount == 0)
   {
      // All positions closed - cancel all pending orders
      CancelAllPendings();
      g_mode = MODE_IDLE;
   }
   else if(g_prevPositionCount > currentPosCount)
   {
      // Some positions closed - cancel opposite pending orders
      int buyCount = CountDirectionalPositions(1);
      int sellCount = CountDirectionalPositions(-1);
      
      if(buyCount == 0 && PendingOrderExists(g_sellStopTicket))
      {
         // No buy positions, cancel sell pending
         CancelPending(g_sellStopTicket);
      }
      if(sellCount == 0 && PendingOrderExists(g_buyStopTicket))
      {
         // No sell positions, cancel buy pending
         CancelPending(g_buyStopTicket);
      }
   }
   g_prevPositionCount = currentPosCount;

   if(!IsTradingTime())  return;
   if(!CheckSpread())    return;
   if(!IsVolatilityEnough()) return;

   // Check max orders limit before placing new ones
   int pendingCount = CountPendingOrders();
   if(Max_Total_Orders > 0 && pendingCount >= Max_Total_Orders)
      return; // Don't place more orders if limit reached

   // FFT Strategy: Keep BOTH buy and sell orders active simultaneously (hedging)
   // "Buying and selling at the same time" - both orders remain active
   
   // Ensure both pending orders exist when volatility is high
   // Check on every tick (not just new bars) to maximize every candle
   bool buyExists = PendingOrderExists(g_buyStopTicket);
   bool sellExists = PendingOrderExists(g_sellStopTicket);
   
   if(!buyExists || !sellExists)
   {
      // Place or replace missing pending orders
      if(CountPositions() == 0)
      {
         // When flat, place both orders
         CancelAllPendings();
         PlaceInitialPendings();
      }
      else
      {
         // When positions exist, still maintain both pendings for hedging
         // Replace missing orders (only if under max limit)
         if(!buyExists && g_buyStopTicket == 0 && (Max_Total_Orders == 0 || pendingCount < Max_Total_Orders))
         {
            double spread = GetSpreadPoints();
            if(spread > 0.0)
            {
               double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
               double delta_points = spread * Delta_Mult;
               double buy_price = ask + delta_points * _Point;
               double sl_dist_points = spread * SL_Mult;
               double buy_sl = buy_price - sl_dist_points * _Point;
               double lots = CalculateLot(sl_dist_points);
               if(lots > 0.0)
               {
                  trade.SetExpertMagicNumber(Magic_Number);
                  trade.SetDeviationInPoints(Max_Slippage_Points);
                  if(trade.BuyStop(lots, buy_price, _Symbol, buy_sl, 0.0, ORDER_TIME_GTC, 0, Trade_Comment))
                     g_buyStopTicket = trade.ResultOrder();
               }
            }
         }
         if(!sellExists && g_sellStopTicket == 0 && (Max_Total_Orders == 0 || pendingCount < Max_Total_Orders))
         {
            double spread = GetSpreadPoints();
            if(spread > 0.0)
            {
               double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
               double delta_points = spread * Delta_Mult;
               double sell_price = bid - delta_points * _Point;
               double sl_dist_points = spread * SL_Mult;
               double sell_sl = sell_price + sl_dist_points * _Point;
               double lots = CalculateLot(sl_dist_points);
               if(lots > 0.0)
               {
                  trade.SetExpertMagicNumber(Magic_Number);
                  trade.SetDeviationInPoints(Max_Slippage_Points);
                  if(trade.SellStop(lots, sell_price, _Symbol, sell_sl, 0.0, ORDER_TIME_GTC, 0, Trade_Comment))
                     g_sellStopTicket = trade.ResultOrder();
               }
            }
         }
         g_mode = MODE_PENDING;
      }
   }
   
   // Maintain both pending orders (adjust prices as market moves)
   if(g_mode == MODE_PENDING)
      MaintainPendings();
   
   // Scale in winning direction when positions exist (check max orders limit)
   if(CountPositions() > 0 && Use_Scaling)
   {
      if(Max_Total_Orders == 0 || CountPendingOrders() < Max_Total_Orders)
      {
         for(int i = PositionsTotal() - 1; i >= 0; i--)
         {
            ulong ticket = PositionGetTicket(i);
            if(!PositionSelectByTicket(ticket)) continue;
            if(PositionGetInteger(POSITION_MAGIC) != (long)Magic_Number) continue;
            if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;

            long type = PositionGetInteger(POSITION_TYPE);
            int dir = (type == POSITION_TYPE_BUY) ? 1 : -1;
            TryScaleIn(dir);
            break;
         }
      }
   }
}