//+------------------------------------------------------------------+
//| Volatility HFT Hedger                                           |
//| Hybrid of volatility-hedge & breakout scalper                   |
//+------------------------------------------------------------------+
#property strict
#include <Trade/Trade.mqh>

//--- Enums (must be before inputs that use them)
enum ENUM_RISK_MODE { RISK_BALANCE = 0, RISK_EQUITY = 1, RISK_COMBINED = 2 };

CTrade trade;

input group "General Settings"
input ulong   Magic_Number          = 92001;
input string  Trade_Comment         = "Volatility_HFT_Hedger";

input group "Trading Hours & Filters"
input bool    Use_Time_Filter       = true;
input int     Start_Hour            = 13;       // Start hour (server time)
input int     Start_Minute          = 0;        // Start minute
input int     End_Hour              = 17;       // End hour (server time)
input int     End_Minute            = 0;        // End minute
input int     Max_Spread_Points     = 50;       // Maximum spread allowed (0 = ignore)
input int     Max_Slippage_Points   = 20;       // Maximum slippage tolerance

input group "Volatility Filter (ATR - optional)"
input bool    Use_Volatility_Filter = true;     // Use ATR as volatility check
input ENUM_TIMEFRAMES Vol_TF        = PERIOD_M1; // Timeframe for ATR calculation
input int     ATR_Period            = 14;        // ATR period
input double  ATR_Min_Multiplier    = 1.5;       // ATR must be >= base_ATR * this
input int     ATR_Base_Period       = 100;       // Long-term ATR average length

input group "Tick Velocity Filter (optional - additional volatility check)"
input bool    Use_Tick_Velocity_Filter = false;  // Use tick velocity alongside ATR
input int     Tick_Vel_Lookback     = 20;        // Bars for average tick count
input double  Tick_Vel_Multiplier   = 1.2;       // Last bar ticks >= avg * this to allow entry

input group "Order Distances"
input double  Delta_Mult            = 3.0;       // Distance of stops = spread * Delta_Mult
input double  Max_Dist_Mult         = 5.0;       // Maximum distance = spread * Max_Dist_Mult
input double  SL_Mult               = 4.0;      // SL distance = spread * SL_Mult (TIGHT stop loss)
input double  Min_R_Points          = 5;         // Minimum R points (ignore too small R)

input group "Trailing Stop"
input bool    Use_Trailing          = true;
input int     Trail_Mode            = 0;        // 0=R-based, 1=Points-based
input double  Trail_Start_R         = 0.3;      // (R-mode) Start after X * R profit
input int     Trail_Start_Points    = 30;       // (Points-mode) Start after X points profit
input int     Trail_Step_Points     = 10;       // Trailing step in points

input group "Locked hedge trailing"
input bool    Use_Locked_Hedge_Trailing = true;   // Keep opposite stop; SL = its price; trail SL + pending together

input group "Take Profit"
input double  TP_R_Multiple         = 4.0;      // TP = R * TP_R_Multiple (4x risk)

input group "Scaling"
input bool    Use_Scaling           = false;
input int     Max_Scale_Trades      = 3;        // Maximum scale trades per direction
input double  Scale_Delta_Mult      = 4.0;      // Distance of additional stops = spread * Scale_Delta_Mult
input int     Max_Simultaneous_Orders = 6;      // Maximum simultaneous orders before waiting for closure

input group "Money Management"
input bool    Use_Risk_Percent      = true;
input ENUM_RISK_MODE Risk_Mode      = RISK_BALANCE;  // Risk base: Balance, Equity, or Combined
input double  Risk_Percent          = 1.0;      // Risk % (Balance or Equity mode)
input double  Risk_Percent_Balance  = 1.0;      // Risk % of balance (Combined mode)
input double  Risk_Percent_Equity   = 1.0;      // Risk % of equity (Combined mode)
input double  Lot_Size_Multiplier   = 1.5;      // Multiply calculated lot size (1.0 = normal, 1.5 = 50% more)
input double  Fixed_Lot             = 0.01;     // Fixed lot size (if Use_Risk_Percent = false)
input double  Min_Lot               = 0.01;      // Minimum lot size
input double  Max_Lot               = 10.0;      // Maximum lot size

input group "Daily Limits"
input double  Daily_Profit_Target_Percent = 700.0; // Stop trading at this % profit
input int     Max_Daily_Orders      = 250;      // Maximum orders per day (0 = unlimited)
input bool    Use_Modification_Limits = true;   // Enable 15-min modification limits
input int     Max_Mods_Per_15Min    = 10;       // Max order modifications per 15 minutes (per order)

input group "Execution Settings"
input int     Min_Modify_Interval_ms = 200;     // Minimum interval between order modifications (ms)

input group "Dashboard & Debug"
input bool    Show_Dashboard        = true;     // Show info panel on chart
input bool    Enable_Debug_Logs     = false;    // Log reasons when not trading (Experts tab)
input int     Dashboard_Update_Sec  = 1;        // Dashboard refresh interval (seconds)

//--- Internal state
enum ModeEnum { MODE_IDLE = 0, MODE_PENDING, MODE_DIRECTIONAL };
ModeEnum g_mode = MODE_IDLE;

ulong  g_buyStopTicket  = 0;
ulong  g_sellStopTicket = 0;

datetime g_lastBarTime  = 0;
ulong    g_lastModTime_ms = 0;

// Track previous position count to detect closures
int g_prevPositionCount = 0;

// Daily limits tracking
datetime g_lastResetDate = 0;
int g_dailyOrderCount = 0;
double g_startingBalance = 0;
bool g_dailyTargetReached = false;

// Modification limits tracking
struct ModificationTracker {
   datetime lastResetTime;
   int modCount;
};
ModificationTracker g_buyStopModTracker;
ModificationTracker g_sellStopModTracker;
ModificationTracker g_hedgeModTracker;

// handles for indicators
int g_atr_handle = INVALID_HANDLE;

// Tick velocity (optional volatility check)
datetime g_tickVel_barTime = 0;
int      g_tickVel_ticks   = 0;
int      g_tickVel_counts[64];
int      g_tickVel_idx     = 0;
int      g_tickVel_total   = 0;

// Dashboard & debug
string g_lastBlockReason = "OK";
datetime g_lastDashboardUpdate = 0;

//+------------------------------------------------------------------+
//| Debug log - prints to Experts tab when enabled                  |
//+------------------------------------------------------------------+
void DebugLog(string msg)
{
   if(!Enable_Debug_Logs) return;
   static string lastMsg = "";
   static datetime lastTime = 0;
   if(msg == lastMsg && (TimeCurrent() - lastTime) < 5) return; // Throttle: log max once per 5 sec per reason
   lastMsg = msg;
   lastTime = TimeCurrent();
   Print("[VHFT] ", msg);
}

//+------------------------------------------------------------------+
//| Get win rate from deal history (this EA, this symbol)            |
//+------------------------------------------------------------------+
double GetWinRate()
{
   datetime from = D'2020.01.01';
   datetime to = TimeCurrent();
   if(!HistorySelect(from, to)) return 0.0;
   
   int total = HistoryDealsTotal();
   int wins = 0, losses = 0;
   
   for(int i = total - 1; i >= 0; i--)
   {
      ulong ticket = HistoryDealGetTicket(i);
      if(ticket == 0) continue;
      
      if(HistoryDealGetString(ticket, DEAL_SYMBOL) != _Symbol) continue;
      if(HistoryDealGetInteger(ticket, DEAL_MAGIC) != (long)Magic_Number) continue;
      
      ENUM_DEAL_ENTRY entry = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(ticket, DEAL_ENTRY);
      if(entry != DEAL_ENTRY_OUT && entry != DEAL_ENTRY_OUT_BY) continue;
      
      double profit = HistoryDealGetDouble(ticket, DEAL_PROFIT);
      double swap = HistoryDealGetDouble(ticket, DEAL_SWAP);
      double comm = HistoryDealGetDouble(ticket, DEAL_COMMISSION);
      double totalPnl = profit + swap + comm;
      
      if(totalPnl > 0) wins++;
      else if(totalPnl < 0) losses++;
   }
   
   int closed = wins + losses;
   if(closed <= 0) return 0.0;
   return (double)wins / (double)closed * 100.0;
}

//+------------------------------------------------------------------+
//| Create dashboard objects                                         |
//+------------------------------------------------------------------+
void CreateDashboard()
{
   if(!Show_Dashboard) return;
   
   string prefix = "VHFT_";
   int x = 10, y = 30;
   int lineHeight = 18;
   color bgColor = C'25,25,35';
   color textColor = clrWhite;
   color headerColor = C'100,149,237';
   
   ObjectCreate(0, prefix + "BG", OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, prefix + "BG", OBJPROP_XDISTANCE, x - 5);
   ObjectSetInteger(0, prefix + "BG", OBJPROP_YDISTANCE, y - 5);
   ObjectSetInteger(0, prefix + "BG", OBJPROP_XSIZE, 240);
   ObjectSetInteger(0, prefix + "BG", OBJPROP_YSIZE, 12 * lineHeight + 10);
   ObjectSetInteger(0, prefix + "BG", OBJPROP_BGCOLOR, bgColor);
   ObjectSetInteger(0, prefix + "BG", OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, prefix + "BG", OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, prefix + "BG", OBJPROP_BACK, false);
   
   for(int i = 0; i < 10; i++)
   {
      ObjectCreate(0, prefix + "Lbl" + IntegerToString(i), OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, prefix + "Lbl" + IntegerToString(i), OBJPROP_XDISTANCE, x);
      ObjectSetInteger(0, prefix + "Lbl" + IntegerToString(i), OBJPROP_YDISTANCE, y + i * lineHeight);
      ObjectSetInteger(0, prefix + "Lbl" + IntegerToString(i), OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, prefix + "Lbl" + IntegerToString(i), OBJPROP_COLOR, (i == 0) ? headerColor : textColor);
      ObjectSetInteger(0, prefix + "Lbl" + IntegerToString(i), OBJPROP_FONTSIZE, (i == 0) ? 10 : 8);
      ObjectSetString(0, prefix + "Lbl" + IntegerToString(i), OBJPROP_FONT, "Consolas");
      ObjectSetString(0, prefix + "Lbl" + IntegerToString(i), OBJPROP_TEXT, "-");
   }
}

//+------------------------------------------------------------------+
//| Update dashboard with current values                             |
//+------------------------------------------------------------------+
void UpdateDashboard()
{
   if(!Show_Dashboard) return;
   if(Dashboard_Update_Sec > 0 && (TimeCurrent() - g_lastDashboardUpdate) < Dashboard_Update_Sec) return;
   g_lastDashboardUpdate = TimeCurrent();
   
   string prefix = "VHFT_";
   int x = 10, y = 30;
   int lineHeight = 18;
   color textColor = clrWhite;
   color headerColor = C'100,149,237';
   color greenColor = C'50,205,50';
   color redColor = C'255,99,71';
   
   bool volOk = IsVolatilityEnough();
   bool tickOk = IsTickVelocityEnough();
   double spread = GetSpreadPoints();
   double balance = AccountInfoDouble(ACCOUNT_BALANCE);
   double winRate = GetWinRate();
   int posCount = CountPositions();
   int pendCount = CountPendingOrders();
   
   string status = (posCount > 0 || pendCount > 0) ? "ACTIVE" : "WAITING";
   color statusColor = (posCount > 0 || pendCount > 0) ? greenColor : textColor;
   
   string volLine = Use_Volatility_Filter ? ("ATR: " + (volOk ? "OK" : "LOW")) : "ATR: OFF";
   if(Use_Tick_Velocity_Filter)
      volLine += " | TickVel: " + (tickOk ? "OK" : "LOW");
   
   string lines[10];
   lines[0] = "=== Volatility HFT Hedger ===";
   lines[1] = "Symbol: " + _Symbol;
   lines[2] = "Balance: " + DoubleToString(balance, 2);
   lines[3] = "Spread: " + DoubleToString(spread, 1) + " pts";
   lines[4] = volLine;
   lines[5] = "Status: " + status;
   lines[6] = "Win Rate: " + DoubleToString(winRate, 1) + "%";
   lines[7] = "Orders: " + IntegerToString(posCount) + " pos / " + IntegerToString(pendCount) + " pend";
   lines[8] = "Daily: " + IntegerToString(g_dailyOrderCount) + " / " + IntegerToString(Max_Daily_Orders);
   lines[9] = "Reason: " + g_lastBlockReason;
   
   for(int i = 0; i < 10; i++)
   {
      ObjectSetString(0, prefix + "Lbl" + IntegerToString(i), OBJPROP_TEXT, lines[i]);
      color c = (i == 0) ? headerColor : ((i == 5) ? statusColor : textColor);
      if(i == 4) c = (volOk && (!Use_Tick_Velocity_Filter || tickOk)) ? greenColor : redColor;
      ObjectSetInteger(0, prefix + "Lbl" + IntegerToString(i), OBJPROP_COLOR, c);
   }
   ChartRedraw(0);
}

//+------------------------------------------------------------------+
//| Delete dashboard objects                                         |
//+------------------------------------------------------------------+
void DeleteDashboard()
{
   string prefix = "VHFT_";
   ObjectDelete(0, prefix + "BG");
   for(int i = 0; i < 10; i++)
      ObjectDelete(0, prefix + "Lbl" + IntegerToString(i));
}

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
//| Normalize price to symbol tick size (required for Deriv indices) |
//+------------------------------------------------------------------+
double NormalizePrice(double price)
{
   double tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   if(tickSize <= 0.0) return NormalizeDouble(price, digits);
   return NormalizeDouble(MathRound(price / tickSize) * tickSize, digits);
}

//+------------------------------------------------------------------+
//| Get minimum distance from current price for pending orders (pts)  |
//+------------------------------------------------------------------+
double GetMinOrderDistancePoints()
{
   long stopsLevel = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   long freezeLevel = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL);
   double d = (double)MathMax(stopsLevel, freezeLevel);
   return MathMax(d, 1.0);  // at least 1 point
}

//+------------------------------------------------------------------+
//| Get minimum SL distance in points (broker stop level or Min_R)   |
//+------------------------------------------------------------------+
double GetMinSLPoints()
{
   long stopsLevel = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   double minFromBroker = (stopsLevel > 0) ? (double)stopsLevel : 0.0;
   return MathMax(Min_R_Points, minFromBroker);
}

//+------------------------------------------------------------------+
//| Time filter                                                      |
//+------------------------------------------------------------------+
bool IsTradingTime()
{
   if(!Use_Time_Filter) return true;

   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);

   int currMins = dt.hour * 60 + dt.min;
   int startMins = MathMax(0, MathMin(Start_Hour, 23)) * 60 + MathMax(0, MathMin(Start_Minute, 59));
   int endMins   = MathMax(0, MathMin(End_Hour, 23)) * 60 + MathMax(0, MathMin(End_Minute, 59));

   if(startMins == endMins) return true;  // 24h
   if(startMins < endMins)
      return (currMins >= startMins && currMins < endMins);   // Same day (e.g. 13:30 - 17:45)
   return (currMins >= startMins || currMins < endMins);      // Overnight (e.g. 22:00 - 02:30)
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
//| Update tick count per bar (for optional tick velocity filter)     |
//+------------------------------------------------------------------+
void UpdateTickVelocity()
{
   if(!Use_Tick_Velocity_Filter) return;
   datetime barTime = iTime(_Symbol, PERIOD_CURRENT, 0);
   if(barTime != g_tickVel_barTime)
   {
      if(g_tickVel_barTime != 0)
      {
         g_tickVel_counts[g_tickVel_idx] = g_tickVel_ticks;
         g_tickVel_idx = (g_tickVel_idx + 1) % 64;
         if(g_tickVel_total < 64) g_tickVel_total++;
      }
      g_tickVel_barTime = barTime;
      g_tickVel_ticks = 0;
   }
   g_tickVel_ticks++;
}

//+------------------------------------------------------------------+
//| Tick velocity filter: last closed bar ticks >= avg * multiplier   |
//| Optional - returns true when filter disabled                      |
//+------------------------------------------------------------------+
bool IsTickVelocityEnough()
{
   if(!Use_Tick_Velocity_Filter) return true;
   if(g_tickVel_total < MathMin(Tick_Vel_Lookback, 3)) return true;
   int cnt = MathMin(g_tickVel_total, Tick_Vel_Lookback);
   double sum = 0.0;
   for(int i = 0; i < cnt; i++)
   {
      int idx = (g_tickVel_idx - 1 - i + 128) % 64;
      sum += (double)g_tickVel_counts[idx];
   }
   double avg = sum / (double)cnt;
   if(avg <= 0.0) return true;
   int lastIdx = (g_tickVel_idx - 1 + 64) % 64;
   int lastTicks = g_tickVel_counts[lastIdx];
   return (lastTicks >= avg * Tick_Vel_Multiplier);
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
   if(!Use_Risk_Percent) return NormalizeVolume(Fixed_Lot * Lot_Size_Multiplier);
   if(r_points <= 0.0)   return NormalizeVolume(Fixed_Lot * Lot_Size_Multiplier);

   double balance = AccountInfoDouble(ACCOUNT_BALANCE);
   double equity  = AccountInfoDouble(ACCOUNT_EQUITY);
   double risk_money = 0.0;

   if(Risk_Mode == RISK_BALANCE)
      risk_money = balance * (Risk_Percent / 100.0);
   else if(Risk_Mode == RISK_EQUITY)
      risk_money = equity * (Risk_Percent / 100.0);
   else  // RISK_COMBINED: average of balance% and equity%
      risk_money = (balance * (Risk_Percent_Balance / 100.0) + equity * (Risk_Percent_Equity / 100.0)) * 0.5;

   double vpp = ValuePerPoint();
   if(vpp <= 0.0) return NormalizeVolume(Fixed_Lot * Lot_Size_Multiplier);

   double risk_per_lot = r_points * vpp;
   if(risk_per_lot <= 0.0) return NormalizeVolume(Fixed_Lot * Lot_Size_Multiplier);

   double lots = risk_money / risk_per_lot;
   
   // Apply lot size multiplier
   lots = lots * Lot_Size_Multiplier;
   
   lots = NormalizeVolume(lots);
   if(lots < Min_Lot) lots = Min_Lot;
   if(lots > Max_Lot) lots = Max_Lot;
   return lots;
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
   // Always reset tracked tickets
   CancelPending(g_buyStopTicket);
   CancelPending(g_sellStopTicket);

   // Also delete ANY other pending orders for this EA (e.g. old scale-in orders)
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0) continue;
      if(!OrderSelect(ticket)) continue;
      if(OrderGetInteger(ORDER_MAGIC) != (long)Magic_Number) continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol) continue;

      ENUM_ORDER_TYPE type = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
      if(type == ORDER_TYPE_BUY_STOP || type == ORDER_TYPE_SELL_STOP)
      {
         trade.OrderDelete(ticket);
      }
   }
}

//+------------------------------------------------------------------+
//| Check and reset daily counters                                   |
//+------------------------------------------------------------------+
void CheckDailyReset()
{
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   datetime today = StringToTime(IntegerToString(dt.year) + "." + IntegerToString(dt.mon) + "." + IntegerToString(dt.day));
   
   if(today != g_lastResetDate)
   {
      // New day - reset counters
      g_lastResetDate = today;
      g_dailyOrderCount = 0;
      g_startingBalance = AccountInfoDouble(ACCOUNT_BALANCE);
      g_dailyTargetReached = false;
      
      Print("Daily reset: Starting balance = ", g_startingBalance);
   }
}

//+------------------------------------------------------------------+
//| Check if daily profit target reached                             |
//+------------------------------------------------------------------+
bool CheckDailyProfitTarget()
{
   if(g_dailyTargetReached) return true;
   if(Daily_Profit_Target_Percent <= 0) return false;
   if(g_startingBalance <= 0) return false;
   
   double currentBalance = AccountInfoDouble(ACCOUNT_BALANCE);
   double profitPercent = ((currentBalance - g_startingBalance) / g_startingBalance) * 100.0;
   
   if(profitPercent >= Daily_Profit_Target_Percent)
   {
      g_dailyTargetReached = true;
      Print("Daily profit target reached! ", profitPercent, "% profit. Stopping trading for today.");
      
      // Close all positions and cancel all pending orders
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong ticket = PositionGetTicket(i);
         if(!PositionSelectByTicket(ticket)) continue;
         if(PositionGetInteger(POSITION_MAGIC) != (long)Magic_Number) continue;
         if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
         
         trade.PositionClose(ticket);
      }
      
      CancelAllPendings();
      return true;
   }
   
   return false;
}

//+------------------------------------------------------------------+
//| Check if can modify order (15-min limit)                         |
//+------------------------------------------------------------------+
bool CanModifyOrder(ModificationTracker &tracker)
{
   if(!Use_Modification_Limits) return true;
   
   datetime now = TimeCurrent();
   
   // Reset counter if 15 minutes passed
   if(now - tracker.lastResetTime >= 900) // 900 seconds = 15 minutes
   {
      tracker.lastResetTime = now;
      tracker.modCount = 0;
   }
   
   // Check if under limit
   if(tracker.modCount >= Max_Mods_Per_15Min)
   {
      return false;
   }
   
   tracker.modCount++;
   return true;
}

void PlaceInitialPendings()
{
   double spread = GetSpreadPoints();
   if(spread <= 0.0) spread = 1.0;  // Minimum spread for indices with zero spread

   double minOrderDist = GetMinOrderDistancePoints();
   double delta_points = MathMax(spread * Delta_Mult, minOrderDist);
   double max_dist     = MathMax(spread * Max_Dist_Mult, minOrderDist);

   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);

   double buy_price  = ask + delta_points * _Point;
   double sell_price = bid - delta_points * _Point;

   // Ensure we don't exceed max_dist from mid
   double mid = (ask + bid) * 0.5;
   buy_price  = MathMin(buy_price,  mid + max_dist * _Point);
   sell_price = MathMax(sell_price, mid - max_dist * _Point);

   double sl_dist_points = spread * SL_Mult;
   double minSL = GetMinSLPoints();
   if(sl_dist_points < minSL) sl_dist_points = minSL;

   double buy_sl  = buy_price  - sl_dist_points * _Point;
   double sell_sl = sell_price + sl_dist_points * _Point;
   
   // Calculate TP at 4R
   double buy_tp  = buy_price  + (sl_dist_points * TP_R_Multiple) * _Point;
   double sell_tp = sell_price - (sl_dist_points * TP_R_Multiple) * _Point;

   buy_price  = NormalizePrice(buy_price);
   sell_price = NormalizePrice(sell_price);
   buy_sl     = NormalizePrice(buy_sl);
   sell_sl    = NormalizePrice(sell_sl);
   buy_tp     = NormalizePrice(buy_tp);
   sell_tp    = NormalizePrice(sell_tp);

   double lots = CalculateLot(sl_dist_points);
   if(lots <= 0.0) return;

   trade.SetExpertMagicNumber(Magic_Number);
   trade.SetDeviationInPoints(Max_Slippage_Points);

   // Buy stop with TP at 4R
   if(trade.BuyStop(lots, buy_price, _Symbol, buy_sl, buy_tp, ORDER_TIME_GTC, 0, Trade_Comment))
   {
      g_buyStopTicket = trade.ResultOrder();
      g_dailyOrderCount++;
   }

   // Sell stop with TP at 4R
   if(trade.SellStop(lots, sell_price, _Symbol, sell_sl, sell_tp, ORDER_TIME_GTC, 0, Trade_Comment))
   {
      g_sellStopTicket = trade.ResultOrder();
      g_dailyOrderCount++;
   }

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
   if(spread <= 0.0) spread = 1.0;

   double minOrderDist = GetMinOrderDistancePoints();
   double delta_points = MathMax(spread * Delta_Mult, minOrderDist);
   double max_dist     = MathMax(spread * Max_Dist_Mult, minOrderDist);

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
         if(CanModifyOrder(g_buyStopModTracker))
         {
            double sl_dist_points = spread * SL_Mult;
            double minSL = GetMinSLPoints();
            if(sl_dist_points < minSL) sl_dist_points = minSL;
            double sl = desired_buy - sl_dist_points * _Point;
            double tp = desired_buy + (sl_dist_points * TP_R_Multiple) * _Point;
            desired_buy = NormalizePrice(desired_buy);
            sl = NormalizePrice(sl);
            tp = NormalizePrice(tp);
            trade.OrderModify(
               g_buyStopTicket,
               desired_buy,          // new price
               sl,                   // new SL
               tp,                   // TP at 4R
               ORDER_TIME_GTC,       // time type
               0,                    // expiration
               0.0                   // stoplimit (unused)
            );
         }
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
         if(CanModifyOrder(g_sellStopModTracker))
         {
            double sl_dist_points = spread * SL_Mult;
            double minSL = GetMinSLPoints();
            if(sl_dist_points < minSL) sl_dist_points = minSL;
            double sl = desired_sell + sl_dist_points * _Point;
            double tp = desired_sell - (sl_dist_points * TP_R_Multiple) * _Point;
            desired_sell = NormalizePrice(desired_sell);
            sl = NormalizePrice(sl);
            tp = NormalizePrice(tp);
            trade.OrderModify(
               g_sellStopTicket,
               desired_sell,
               sl,
               tp,                   // TP at 4R
               ORDER_TIME_GTC,
               0,
               0.0
            );
         }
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
//| Trailing: R-based or Points-based                                |
//+------------------------------------------------------------------+
void UpdateTrailingStops()
{
   if(!Use_Trailing) return;
   if(Trail_Step_Points <= 0) return;

   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   long stopsLevel = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   double minDistPoints = (double)MathMax(stopsLevel, 1);

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(!PositionSelectByTicket(ticket)) continue;
      if(PositionGetInteger(POSITION_MAGIC) != (long)Magic_Number) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;

      long   type = PositionGetInteger(POSITION_TYPE);
      double open = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl   = PositionGetDouble(POSITION_SL);
      double tp   = PositionGetDouble(POSITION_TP);

      double r_points = (sl > 0.0) ? (MathAbs(open - sl) / _Point) : (double)MathMax(Min_R_Points, 50);
      if(r_points <= 0.0) r_points = 100.0; // Fallback

      double start_points;
      if(Trail_Mode == 1)
         start_points = (double)Trail_Start_Points;  // Points-based
      else
         start_points = Trail_Start_R * r_points;    // R-based

      double trailDist = MathMax((double)Trail_Step_Points, minDistPoints);

      if(type == POSITION_TYPE_BUY)
      {
         double profit_points = (bid - open) / _Point;
         if(profit_points < start_points) continue;

         double new_sl = NormalizePrice(bid - trailDist * _Point);
         if(new_sl > sl && new_sl < bid && (bid - new_sl) / _Point >= minDistPoints)
         {
            if(!trade.PositionModify(ticket, new_sl, tp))
            {
               if(Enable_Debug_Logs)
                  Print("[VHFT] Trail BUY #", ticket, " failed: ", trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());
            }
         }
      }
      else if(type == POSITION_TYPE_SELL)
      {
         double profit_points = (open - ask) / _Point;
         if(profit_points < start_points) continue;

         double new_sl = NormalizePrice(ask + trailDist * _Point);
         if(new_sl < sl && new_sl > ask && (new_sl - ask) / _Point >= minDistPoints)
         {
            if(!trade.PositionModify(ticket, new_sl, tp))
            {
               if(Enable_Debug_Logs)
                  Print("[VHFT] Trail SELL #", ticket, " failed: ", trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());
            }
         }
      }
   }
}

//+------------------------------------------------------------------+
//| Single position snapshot (this EA, this symbol)                   |
//+------------------------------------------------------------------+
bool SelectSingleOurPosition(ulong &ticketOut, long &typeOut,
                             double &openOut, double &slOut, double &tpOut)
{
   ticketOut = 0;
   if(CountPositions() != 1)
      return false;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(!PositionSelectByTicket(t))
         continue;
      if(PositionGetInteger(POSITION_MAGIC) != (long)Magic_Number)
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol)
         continue;

      ticketOut = t;
      typeOut = PositionGetInteger(POSITION_TYPE);
      openOut = PositionGetDouble(POSITION_PRICE_OPEN);
      slOut = PositionGetDouble(POSITION_SL);
      tpOut = PositionGetDouble(POSITION_TP);
      return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| Opposite stop for hedge (Buy -> SellStop, Sell -> BuyStop)       |
//+------------------------------------------------------------------+
ulong FindOppositePendingTicket(const long posType)
{
   const ENUM_ORDER_TYPE want =
      (posType == POSITION_TYPE_BUY) ? ORDER_TYPE_SELL_STOP : ORDER_TYPE_BUY_STOP;

   ulong tracked = (posType == POSITION_TYPE_BUY) ? g_sellStopTicket : g_buyStopTicket;
   if(tracked != 0 && OrderSelect(tracked))
   {
      if(OrderGetInteger(ORDER_MAGIC) == (long)Magic_Number &&
         OrderGetString(ORDER_SYMBOL) == _Symbol &&
         (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE) == want)
         return tracked;
   }

   for(int j = OrdersTotal() - 1; j >= 0; j--)
   {
      ulong t = OrderGetTicket(j);
      if(t == 0 || !OrderSelect(t))
         continue;
      if(OrderGetInteger(ORDER_MAGIC) != (long)Magic_Number)
         continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol)
         continue;
      if((ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE) != want)
         continue;
      return t;
   }
   return 0;
}

//+------------------------------------------------------------------+
//| Trail position SL and opposite pending trigger at the same price |
//+------------------------------------------------------------------+
void UpdateLockedHedgeTrailing()
{
   if(!Use_Locked_Hedge_Trailing)
      return;
   if(!IsTradingTime())
      return;
   if(!CheckSpread())
      return;
   if(!IsVolatilityEnough() || !IsTickVelocityEnough())
      return;

   ulong posTicket = 0;
   long posType = 0;
   double open = 0.0, sl = 0.0, tp = 0.0;
   if(!SelectSingleOurPosition(posTicket, posType, open, sl, tp))
      return;

   ulong pendTicket = FindOppositePendingTicket(posType);
   if(pendTicket == 0 || !OrderSelect(pendTicket))
      return;

   if(posType == POSITION_TYPE_BUY)
      g_sellStopTicket = pendTicket;
   else
      g_buyStopTicket = pendTicket;

   ulong now_ms = GetTickCount();
   if(now_ms - g_lastModTime_ms < (ulong)Min_Modify_Interval_ms)
      return;

   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);

   double spread = GetSpreadPoints();
   if(spread <= 0.0)
      spread = 1.0;

   long stopsLevel = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   double minDistPts = (double)MathMax(stopsLevel, 1);
   double trailDist = MathMax((double)Trail_Step_Points, minDistPts);

   double r_points = (sl > 0.0) ? (MathAbs(open - sl) / _Point) : (double)MathMax(Min_R_Points, 50);
   if(r_points <= 0.0)
      r_points = 100.0;

   double start_points;
   if(Trail_Mode == 1)
      start_points = (double)Trail_Start_Points;
   else
      start_points = Trail_Start_R * r_points;

   double sl_dist_points = spread * SL_Mult;
   double minSLbro = GetMinSLPoints();
   if(sl_dist_points < minSLbro)
      sl_dist_points = minSLbro;

   const double pendPrice = OrderGetDouble(ORDER_PRICE_OPEN);

   double targetLevel = NormalizePrice(pendPrice);
   if(sl > 0.0)
   {
      if(posType == POSITION_TYPE_BUY)
         targetLevel = NormalizePrice(MathMax(pendPrice, sl));
      else
         targetLevel = NormalizePrice(MathMin(pendPrice, sl));
   }

   if(Use_Trailing)
   {
      if(posType == POSITION_TYPE_BUY)
      {
         const double profit_points = (bid - open) / _Point;
         if(profit_points >= start_points)
         {
            const double cand = NormalizePrice(bid - trailDist * _Point);
            if(cand < bid - minDistPts * _Point)
               targetLevel = NormalizePrice(MathMax(targetLevel, cand));
         }
      }
      else if(posType == POSITION_TYPE_SELL)
      {
         const double profit_points = (open - ask) / _Point;
         if(profit_points >= start_points)
         {
            const double cand = NormalizePrice(ask + trailDist * _Point);
            if(cand > ask + minDistPts * _Point)
               targetLevel = NormalizePrice(MathMin(targetLevel, cand));
         }
      }
   }

   if(posType == POSITION_TYPE_BUY)
   {
      if(targetLevel >= bid - minDistPts * _Point)
      {
         g_lastModTime_ms = GetTickCount();
         return;
      }
   }
   else
   {
      if(targetLevel <= ask + minDistPts * _Point)
      {
         g_lastModTime_ms = GetTickCount();
         return;
      }
   }

   double newPendSL = 0.0;
   double newPendTP = 0.0;
   if(posType == POSITION_TYPE_BUY)
   {
      newPendSL = NormalizePrice(targetLevel - sl_dist_points * _Point);
      newPendTP = NormalizePrice(targetLevel + (sl_dist_points * TP_R_Multiple) * _Point);
   }
   else
   {
      newPendSL = NormalizePrice(targetLevel + sl_dist_points * _Point);
      newPendTP = NormalizePrice(targetLevel - (sl_dist_points * TP_R_Multiple) * _Point);
   }

   if(MathAbs(targetLevel - pendPrice) < _Point * 0.25 &&
      (sl <= 0.0 || MathAbs(targetLevel - sl) < _Point * 0.25))
   {
      g_lastModTime_ms = GetTickCount();
      return;
   }

   if(!CanModifyOrder(g_hedgeModTracker))
   {
      g_lastModTime_ms = GetTickCount();
      return;
   }

   trade.SetExpertMagicNumber(Magic_Number);
   trade.SetDeviationInPoints(Max_Slippage_Points);

   const bool okPos = trade.PositionModify(posTicket, targetLevel, tp);
   const bool okOrd = trade.OrderModify(pendTicket, targetLevel, newPendSL, newPendTP,
                                        ORDER_TIME_GTC, 0, 0.0);

   if(Enable_Debug_Logs && (!okPos || !okOrd))
      Print("[VHFT] Locked hedge mod pos=", okPos, " ord=", okOrd,
            " ret=", trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());

   g_lastModTime_ms = GetTickCount();
}

//+------------------------------------------------------------------+
//| Scaling: add extra stops in direction of last filled position    |
//+------------------------------------------------------------------+
void TryScaleIn(int direction)
{
   if(!Use_Scaling) return;
   if(direction != 1 && direction != -1) return;

   // Check max orders limit
   if(Max_Simultaneous_Orders > 0 && CountPendingOrders() >= Max_Simultaneous_Orders) return;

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
   double minSL = GetMinSLPoints();
   if(sl_dist_points < minSL) sl_dist_points = minSL;
   double sl = (direction == 1)
               ? stop_price - sl_dist_points * _Point
               : stop_price + sl_dist_points * _Point;
   double tp = (direction == 1)
               ? stop_price + (sl_dist_points * TP_R_Multiple) * _Point
               : stop_price - (sl_dist_points * TP_R_Multiple) * _Point;

   stop_price = NormalizePrice(stop_price);
   sl = NormalizePrice(sl);
   tp = NormalizePrice(tp);

   double lots = CalculateLot(sl_dist_points);
   if(lots <= 0.0) return;

   trade.SetExpertMagicNumber(Magic_Number);
   trade.SetDeviationInPoints(Max_Slippage_Points);

   if(direction == 1)
   {
      if(trade.BuyStop(lots, stop_price, _Symbol, sl, tp, ORDER_TIME_GTC, 0, Trade_Comment))
         g_dailyOrderCount++;
   }
   else
   {
      if(trade.SellStop(lots, stop_price, _Symbol, sl, tp, ORDER_TIME_GTC, 0, Trade_Comment))
         g_dailyOrderCount++;
   }
}

//+------------------------------------------------------------------+
//| OnInit / OnDeinit                                                 |
//+------------------------------------------------------------------+
int OnInit()
{
   if(Use_Volatility_Filter)
   {
      g_atr_handle = iATR(_Symbol, Vol_TF, ATR_Period);
      if(g_atr_handle == INVALID_HANDLE)
         Print("[VHFT] Warning: ATR indicator init failed");
   }

   // Set fill type for broker compatibility (Deriv indices etc.)
   long fillMode = SymbolInfoInteger(_Symbol, SYMBOL_FILLING_MODE);
   if((fillMode & SYMBOL_FILLING_IOC) != 0)
      trade.SetTypeFilling(ORDER_FILLING_IOC);
   else if((fillMode & SYMBOL_FILLING_FOK) != 0)
      trade.SetTypeFilling(ORDER_FILLING_FOK);
   else
      trade.SetTypeFilling(ORDER_FILLING_RETURN);

   g_mode = MODE_IDLE;
   g_buyStopTicket = 0;
   g_sellStopTicket = 0;
   g_lastBarTime = 0;
   g_tickVel_barTime = 0;
   g_tickVel_ticks = 0;
   g_tickVel_idx = 0;
   g_tickVel_total = 0;
   ArrayInitialize(g_tickVel_counts, 0);
   g_lastModTime_ms = GetTickCount();
   g_prevPositionCount = 0;
   
   // Initialize daily tracking
   g_lastResetDate = 0;
   g_dailyOrderCount = 0;
   g_startingBalance = AccountInfoDouble(ACCOUNT_BALANCE);
   g_dailyTargetReached = false;
   
   // Initialize modification trackers
   g_buyStopModTracker.lastResetTime = 0;
   g_buyStopModTracker.modCount = 0;
   g_sellStopModTracker.lastResetTime = 0;
   g_sellStopModTracker.modCount = 0;
   g_hedgeModTracker.lastResetTime = 0;
   g_hedgeModTracker.modCount = 0;

   CreateDashboard();
   g_lastBlockReason = "Initialized";

   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   DeleteDashboard();
   CancelAllPendings();
   if(g_atr_handle != INVALID_HANDLE) IndicatorRelease(g_atr_handle);
}

//+------------------------------------------------------------------+
//| OnTick                                                            |
//+------------------------------------------------------------------+
void OnTick()
{
   if(Use_Tick_Velocity_Filter) UpdateTickVelocity();
   UpdateDashboard();
   
   // Check daily reset
   CheckDailyReset();
   
   // Check if daily profit target reached
   if(CheckDailyProfitTarget())
   {
      g_lastBlockReason = "Daily profit target reached";
      DebugLog(g_lastBlockReason);
      return;
   }
   
   if(Use_Locked_Hedge_Trailing && CountPositions() == 1)
      UpdateLockedHedgeTrailing();
   else if(Use_Trailing)
      UpdateTrailingStops();

   // Delete pending orders outside trading hours
   if(!IsTradingTime())
   {
      g_lastBlockReason = "Outside trading hours";
      DebugLog(g_lastBlockReason);
      if(!(Use_Locked_Hedge_Trailing && CountPositions() > 0))
      {
         CancelAllPendings();
         g_mode = MODE_IDLE;
      }
      return;
   }

   // Delete pending orders when volatility drops below minimum
   if(!IsVolatilityEnough() || !IsTickVelocityEnough())
   {
      g_lastBlockReason = !IsVolatilityEnough() ? "Volatility too low" : "Tick velocity too low";
      if(g_buyStopTicket != 0 || g_sellStopTicket != 0)
      {
         if(!(Use_Locked_Hedge_Trailing && CountPositions() > 0))
         {
            CancelAllPendings();
            g_mode = MODE_IDLE;
         }
      }
      DebugLog(g_lastBlockReason);
      return;
   }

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
      if(!Use_Locked_Hedge_Trailing)
      {
         int buyCount = CountDirectionalPositions(1);
         int sellCount = CountDirectionalPositions(-1);

         if(buyCount == 0 && PendingOrderExists(g_sellStopTicket))
            CancelPending(g_sellStopTicket);

         if(sellCount == 0 && PendingOrderExists(g_buyStopTicket))
            CancelPending(g_buyStopTicket);
      }
   }
   g_prevPositionCount = currentPosCount;

   if(!CheckSpread())
   {
      g_lastBlockReason = "Spread too high";
      DebugLog(g_lastBlockReason);
      return;
   }
   if(!IsVolatilityEnough())
   {
      g_lastBlockReason = "Volatility filter failed";
      DebugLog(g_lastBlockReason);
      return;
   }
   if(!IsTickVelocityEnough())
   {
      g_lastBlockReason = "Tick velocity filter failed";
      DebugLog(g_lastBlockReason);
      return;
   }

   // Check daily order limit
   if(Max_Daily_Orders > 0 && g_dailyOrderCount >= Max_Daily_Orders)
   {
      g_lastBlockReason = "Daily order limit reached (" + IntegerToString(g_dailyOrderCount) + ")";
      DebugLog(g_lastBlockReason);
      return;
   }

   // When we have position(s): legacy mode cancels pendings; locked hedge keeps opposite stop synced.
   if(CountPositions() > 0)
   {
      if(Use_Locked_Hedge_Trailing && CountPositions() == 1)
      {
         g_mode = MODE_DIRECTIONAL;
         g_lastBlockReason = "Locked hedge (SL = opposite stop)";
         return;
      }

      CancelAllPendings();
      g_buyStopTicket = 0;
      g_sellStopTicket = 0;
      g_mode = MODE_IDLE;
      return;
   }
   
   g_lastBlockReason = "OK";

   // Strategy: ONLY 2 orders - buy stop + sell stop. Keep them updated until price triggers one.
   bool buyExists = PendingOrderExists(g_buyStopTicket);
   bool sellExists = PendingOrderExists(g_sellStopTicket);
   
   if(!buyExists || !sellExists)
   {
      // Flat and missing one or both - place both (only 2 orders ever)
      CancelAllPendings();
      PlaceInitialPendings();
   }
   
   // Maintain both pending orders (update prices as market moves)
   if(g_mode == MODE_PENDING)
      MaintainPendings();
}