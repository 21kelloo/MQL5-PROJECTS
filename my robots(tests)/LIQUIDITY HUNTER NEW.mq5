//+------------------------------------------------------------------+
//|                                       Liquidity_Hunter_V3.0.mq5 |
//|                                                           Elyse |
//|  V3.0 = Gold X9 "strategy 9" engine (swing-point stop orders,   |
//|  % of price stops, break-even, trailing, salvage) + the London  |
//|  session breakout from V2.4, rebuilt with all V2.4 bugs fixed.  |
//+------------------------------------------------------------------+
#property copyright "Elyse"
#property version   "3.00"
#property description "Liquidity Hunter V3.0 - X9 swing engine + London breakout"

#include <Trade\Trade.mqh>
CTrade trade;

//==================================================================
// ENUMS
//==================================================================
enum ENUM_TRADING_DIRECTION { TRADE_BOTH = 0, TRADE_BUYS_ONLY = 1, TRADE_SELLS_ONLY = 2 };
enum ENUM_LOT_SIZING        { LOT_FIXED = 0, LOT_TIERED = 1, LOT_RISK_SCALE = 2 };
enum ETZMode                { TZ_US_DST = 0, TZ_EU_DST = 1, TZ_FIXED = 2 };

//==================================================================
// INPUTS
//==================================================================
input group "=== General ==="
input long                   InpMagic          = 565656;      // Magic (X9 = magic, London = magic+1)
input string                 InpComment        = "LH V3";     // Order comment
input ENUM_TRADING_DIRECTION InpDirection      = TRADE_BOTH;  // Trading direction
input bool                   InpTradeMon       = true;        // Trade Monday
input bool                   InpTradeTue       = true;        // Trade Tuesday
input bool                   InpTradeWed       = true;        // Trade Wednesday
input bool                   InpTradeThu       = true;        // Trade Thursday
input bool                   InpTradeFri       = true;        // Trade Friday
input bool                   InpTradeSat       = false;       // Trade Saturday (24/7 symbols only)
input bool                   InpTradeSun       = false;       // Trade Sunday (24/7 symbols only)

input group "=== Money management (Gold X9 formula) ==="
input ENUM_LOT_SIZING InpLotMethod   = LOT_TIERED;  // Lot sizing method
input double          InpTieredLots  = 30;          // Tiered risk meter (1-100)
input double          InpFixedLots   = 0.01;        // Fixed lots
input double          InpRiskScale   = 5.0;         // Risk scale factor
input double          InpMaxLotCap   = 100.0;       // Max lot cap

input group "=== Prop entry adjustments (% of price, added) ==="
input double InpAdjEntry   = 0.0;   // Entry offset adjustment
input double InpAdjSL      = 0.0;   // Stop loss adjustment
input double InpAdjTP      = 0.0;   // Take profit adjustment
input double InpAdjTrail   = 0.0;   // Trailing distance adjustment
input double InpAdjSalvage = 0.0;   // Salvage trigger adjustment
input double InpAdjBE      = 0.0;   // Break-even trigger adjustment

input group "=== X9 swing engine (strategy 9) ==="
input bool            InpX9_Enable        = true;        // Enable X9 swing engine
input ENUM_TIMEFRAMES InpX9_FractalTF     = PERIOD_H1;   // Fractal timeframe
input ENUM_TIMEFRAMES InpX9_RescanTF      = PERIOD_M15;  // Rescan timeframe
input int             InpX9_FracRight     = 5;           // Fractal bars right
input int             InpX9_FracLeft      = 5;           // Fractal bars left
input int             InpX9_MaxSearch     = 200;         // Max bars to search for a swing
input int             InpX9_MaxPending    = 1;           // Max pending orders per side
input double          InpX9_ExpiryHours   = 15;          // Pending expiry hours (EA-managed, 0 = never)
input ENUM_TIMEFRAMES InpX9_ExitTF        = PERIOD_M1;   // Exit management timeframe (CURRENT = every tick)
input int             InpX9_MaxPositions  = 10;          // Max open positions per side
input double          InpX9_FracMinPct    = 0.02;        // Min distance price -> swing (% of price)
input int             InpX9_DupPoints     = 5;           // Duplicate order distance (points)
input bool            InpX9_BlockSameLvl  = false;       // Also block a level that already has an open position
input double          InpX9_BuyOffPct     = -0.08;       // Buy entry offset (% , negative = below the high)
input double          InpX9_SellOffPct    = -0.08;       // Sell entry offset (% , negative = above the low)
input double          InpX9_SLPct         = 2.0;         // Stop loss (% of price)
input double          InpX9_TPPct         = 0.7;         // Take profit (% of price)
input double          InpX9_TrailDistPct  = 0.2;         // Trailing distance (% , 0 = off)
input double          InpX9_TrailStartPct = 0.2;         // Trailing starts at profit (%)
input double          InpX9_TrailMaxPct   = 1.0;         // Stop trailing once SL is this far in profit (%)
input double          InpX9_SalvTrigPct   = 1.0;         // Salvage trigger: loss (%)
input double          InpX9_SalvExitPct   = 0.15;        // Salvage TP distance from price (% , 0 = off)
input double          InpX9_BETrigPct     = 0.1;         // Break-even trigger (% , 0 = off)
input double          InpX9_BELockPct     = 0.025;       // Break-even lock (%)
input double          InpX9_RiskWeight    = 0.055;       // Risk weight
input int             InpX9_DaySwitchMin  = 30;          // No new orders this many minutes either side of server midnight

input group "=== London session breakout (fixed V2.4 model) ==="
input bool   InpLD_Enable        = true;   // Enable London model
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
input double InpLD_RiskWeight    = 0.055;  // Risk weight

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
long     g_magicX9, g_magicLD;
double   g_point, g_tick;
int      g_digits;
double   g_stopsDist, g_freezeDist;           // in price
double   g_fracMin, g_buyOff, g_sellOff;      // X9 context, price units (from bid)
double   g_slPct, g_tpPct, g_trailPct, g_trailStartPct, g_trailMaxPct;
double   g_salvTrigPct, g_salvExitPct, g_beTrigPct, g_beLockPct;
int      g_fr, g_fl;
datetime g_lastRescanBar = 0, g_lastExitBar = 0;

// London state
datetime g_ldDay = 0;
bool     g_ldPlaced = false;
datetime g_ldPlacedAt = 0;      // server time the London orders were sent
double   g_ldHigh = 0, g_ldLow = 0;

// Prop state
datetime g_dayStart = 0, g_weekStart = 0;
double   g_dayBal = 0, g_weekBal = 0, g_initBal = 0;
bool     g_blockDay = false, g_blockWeek = false, g_blockAll = false;
string   g_blockReason = "";

// requested-price cache (position id -> pending order price)
#define REQCACHE 256
ulong  g_reqId[REQCACHE];
double g_reqPx[REQCACHE];
int    g_reqNext = 0;
// positions whose slippage repair has already run
ulong  g_fixedId[REQCACHE];
int    g_fixedNext = 0;

uint   g_lastDash = 0;
bool   g_drawOK = true;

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

bool IsOurMagic(long m) { return (m == g_magicX9 || m == g_magicLD); }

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

// money lost if `lots` entered at `entry` are stopped at `sl`
double LossAtStop(bool buy, double lots, double entry, double sl)
{
   if(sl <= 0.0 || lots <= 0.0) return 0.0;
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
      long m = OrderGetInteger(ORDER_MAGIC);
      double hrs = (m == g_magicX9) ? InpX9_ExpiryHours : (m == g_magicLD ? InpLD_ExpiryHours : 0.0);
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

// Gold X9 lot formula: lots = divisor * balance * weight * 0.0001 / SL distance (price)
// On a 100-oz gold contract this risks about divisor*weight % of balance per trade.
double CalcLots(double slDist, double weight)
{
   double minV = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxV = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(step <= 0.0) step = 0.01;
   double lots = 0.01;
   if(InpLotMethod == LOT_FIXED)
      lots = InpFixedLots;
   else
   {
      double div = (InpLotMethod == LOT_TIERED) ? MathMax(1.0, MathMin(100.0, InpTieredLots)) : InpRiskScale;
      if(slDist > 0.0)
         lots = div * AccountInfoDouble(ACCOUNT_BALANCE) * weight * 0.0001 / slDist;
   }
   if(lots < step) lots = step;
   double cap = InpMaxLotCap;
   if(maxV > 0.0 && maxV < cap) cap = maxV;
   if(lots > cap) lots = cap;
   lots = MathFloor(lots / step + 1e-7) * step;     // always round DOWN
   if(lots < minV) lots = minV;
   return NormalizeDouble(lots, VolDigits());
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
// CONTEXT - % inputs -> price distances (Gold X9 "activate context")
//==================================================================
void RefreshContext()
{
   g_stopsDist  = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL)  * g_point;
   g_freezeDist = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL) * g_point;
   double ref = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   g_fracMin = InpX9_FracMinPct / 100.0 * ref;
   if(g_fracMin < 2.0 * g_stopsDist) g_fracMin = 2.0 * g_stopsDist;
   g_buyOff  = (InpX9_BuyOffPct  + InpAdjEntry) / 100.0 * ref;
   g_sellOff = (InpX9_SellOffPct + InpAdjEntry) / 100.0 * ref;
}

//==================================================================
// X9 - SWING FINDER
// Most recent fractal (R right / L left) on the fractal TF that:
//  * is still unbroken (no bar since, incl. the forming bar, exceeds it)
//  * is at least FracMin away from price
//  * has no duplicate pending order at its entry level
//==================================================================
bool X9Duplicate(bool isBuy, double entry)
{
   double dup = InpX9_DupPoints * g_point;
   ENUM_ORDER_TYPE ot = isBuy ? ORDER_TYPE_BUY_STOP : ORDER_TYPE_SELL_STOP;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong t = OrderGetTicket(i);
      if(t == 0) continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol) continue;
      if(OrderGetInteger(ORDER_MAGIC) != g_magicX9) continue;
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
         if(PositionGetInteger(POSITION_MAGIC) != g_magicX9) continue;
         if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) != pt) continue;
         double req = RequestedPrice((ulong)PositionGetInteger(POSITION_IDENTIFIER), PositionGetDouble(POSITION_PRICE_OPEN));
         if(MathAbs(req - entry) < dup) return true;
      }
   }
   return false;
}

double X9FindSwing(bool findHigh, datetime &swingTime)
{
   swingTime = 0;
   int need = InpX9_MaxSearch + g_fl + 2;
   MqlRates r[];
   ArraySetAsSeries(r, true);
   int got = CopyRates(_Symbol, InpX9_FractalTF, 0, need, r);
   if(got < g_fr + g_fl + 2) return 0.0;

   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);

   // extremes of bars 0 .. bar-1 (bars newer than the candidate)
   double hiSince = r[0].high, loSince = r[0].low;
   for(int b = 1; b <= g_fr; b++) { hiSince = MathMax(hiSince, r[b].high); loSince = MathMin(loSince, r[b].low); }

   for(int bar = g_fr + 1; bar < InpX9_MaxSearch && bar + g_fl < got; bar++)
   {
      double p = findHigh ? r[bar].high : r[bar].low;
      bool ok = true;
      for(int k = 1; k <= g_fr && ok; k++)
         if(findHigh ? (r[bar - k].high > p) : (r[bar - k].low < p)) ok = false;
      for(int k = 1; k <= g_fl && ok; k++)
         if(findHigh ? (r[bar + k].high > p) : (r[bar + k].low < p)) ok = false;
      if(ok)
      {
         if(findHigh) ok = (p > ask + g_fracMin) && (p >= hiSince);
         else         ok = (p < bid - g_fracMin) && (p <= loSince);
      }
      if(ok)
      {
         double sw    = NormPrice(p);
         double entry = findHigh ? NormPrice(sw + g_buyOff) : NormPrice(sw - g_sellOff);
         if(!X9Duplicate(findHigh, entry)) { swingTime = r[bar].time; return sw; }
      }
      hiSince = MathMax(hiSince, r[bar].high);
      loSince = MathMin(loSince, r[bar].low);
   }
   return 0.0;
}

void DrawSwing(bool isHigh, datetime t, double p)
{
   if(!InpDrawSwings || !g_drawOK || t == 0) return;
   string n = (isHigh ? "LH3_SH_" : "LH3_SL_") + IntegerToString((long)t);
   if(ObjectFind(0, n) >= 0) return;
   if(!ObjectCreate(0, n, OBJ_ARROW, 0, t, p)) return;
   ObjectSetInteger(0, n, OBJPROP_ARROWCODE, isHigh ? 234 : 233);
   ObjectSetInteger(0, n, OBJPROP_ANCHOR, isHigh ? ANCHOR_BOTTOM : ANCHOR_TOP);
   ObjectSetInteger(0, n, OBJPROP_COLOR, isHigh ? clrOrange : clrDeepSkyBlue);
   ObjectSetInteger(0, n, OBJPROP_WIDTH, 1);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
}

//==================================================================
// X9 - PLACE ONE STOP ORDER
//==================================================================
bool X9PlaceEntry(bool isBuy)
{
   datetime swT = 0;
   double swing = X9FindSwing(isBuy, swT);
   if(swing <= 0.0) return false;

   ENUM_ORDER_TYPE ot = isBuy ? ORDER_TYPE_BUY_STOP : ORDER_TYPE_SELL_STOP;
   double entry = isBuy ? NormPrice(swing + g_buyOff) : NormPrice(swing - g_sellOff);
   double half  = g_tick * 0.5;

   // a better (closer to price) order of this side already exists -> nothing to do
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong t = OrderGetTicket(i);
      if(t == 0) continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol) continue;
      if(OrderGetInteger(ORDER_MAGIC) != g_magicX9) continue;
      if((ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE) != ot) continue;
      double op = OrderGetDouble(ORDER_PRICE_OPEN);
      if(isBuy  && op <= entry + half) return false;
      if(!isBuy && op >= entry - half) return false;
   }

   // at the pending limit: replace the worst order only if the new one is better
   ulong replaceT = 0;
   if(CountPending(g_magicX9, ot) >= InpX9_MaxPending)
   {
      double worst = isBuy ? -DBL_MAX : DBL_MAX;
      for(int i = OrdersTotal() - 1; i >= 0; i--)
      {
         ulong t = OrderGetTicket(i);
         if(t == 0) continue;
         if(OrderGetString(ORDER_SYMBOL) != _Symbol) continue;
         if(OrderGetInteger(ORDER_MAGIC) != g_magicX9) continue;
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
   double slD = g_slPct / 100.0 * entry;
   double tpD = g_tpPct / 100.0 * entry;
   if(slD < 2.0 * g_stopsDist) slD = 2.0 * g_stopsDist;
   if(tpD < 2.0 * g_stopsDist) tpD = 2.0 * g_stopsDist;
   double sl = isBuy ? NormPrice(entry - slD) : NormPrice(entry + slD);
   double tp = isBuy ? NormPrice(entry + tpD) : NormPrice(entry - tpD);

   double lots = CalcLots(slD, InpX9_RiskWeight);
   if(lots <= 0.0) return false;

   // margin
   double margin = 0.0;
   if(!OrderCalcMargin(isBuy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, lots, isBuy ? ask : bid, margin)) return false;
   if(AccountInfoDouble(ACCOUNT_MARGIN_FREE) < margin) return false;

   // broker order-count limit
   long lim = AccountInfoInteger(ACCOUNT_LIMIT_ORDERS);
   if(lim > 0 && PositionsTotal() + OrdersTotal() >= lim && replaceT == 0) return false;

   // all checks passed - only now remove the order being replaced
   if(replaceT != 0 && !trade.OrderDelete(replaceT)) return false;

   trade.SetExpertMagicNumber((ulong)g_magicX9);
   bool ok = isBuy ? trade.BuyStop(lots, entry, _Symbol, sl, tp, ORDER_TIME_GTC, 0, InpComment + " X9")
                   : trade.SellStop(lots, entry, _Symbol, sl, tp, ORDER_TIME_GTC, 0, InpComment + " X9");
   if(ok && trade.ResultOrder() > 0)
   {
      DrawSwing(isBuy, swT, swing);
      return true;
   }
   Print("[X9] ", (isBuy ? "BuyStop" : "SellStop"), " failed @", DoubleToString(entry, g_digits),
         " ret=", trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());
   return false;
}

void X9ProcessEntries()
{
   if(BuysAllowed())
   {
      if(CountPositions(g_magicX9, POSITION_TYPE_BUY) < InpX9_MaxPositions) X9PlaceEntry(true);
      else DeletePending(g_magicX9, ORDER_TYPE_BUY_STOP);
   }
   if(SellsAllowed())
   {
      if(CountPositions(g_magicX9, POSITION_TYPE_SELL) < InpX9_MaxPositions) X9PlaceEntry(false);
      else DeletePending(g_magicX9, ORDER_TYPE_SELL_STOP);
   }
}

// keep at most MaxPending per side: delete the furthest-from-price first
void X9TrimPending(bool isBuy)
{
   ENUM_ORDER_TYPE ot = isBuy ? ORDER_TYPE_BUY_STOP : ORDER_TYPE_SELL_STOP;
   int guard = 0;
   while(CountPending(g_magicX9, ot) > InpX9_MaxPending && guard++ < 50)
   {
      double worst = isBuy ? -DBL_MAX : DBL_MAX;
      ulong  worstT = 0;
      for(int i = OrdersTotal() - 1; i >= 0; i--)
      {
         ulong t = OrderGetTicket(i);
         if(t == 0) continue;
         if(OrderGetString(ORDER_SYMBOL) != _Symbol) continue;
         if(OrderGetInteger(ORDER_MAGIC) != g_magicX9) continue;
         if((ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE) != ot) continue;
         double op = OrderGetDouble(ORDER_PRICE_OPEN);
         if(isBuy  && op > worst) { worst = op; worstT = t; }
         if(!isBuy && op < worst) { worst = op; worstT = t; }
      }
      if(worstT == 0 || !trade.OrderDelete(worstT)) break;
   }
}

//==================================================================
// X9 - MANAGE OPEN POSITIONS (SL/TP repair, trailing, salvage, BE)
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

void X9Manage(bool isBuy)
{
   double half = g_tick * 0.5;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != g_magicX9) continue;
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

      double slD   = g_slPct        / 100.0 * ref;
      double tpD   = g_tpPct        / 100.0 * ref;
      double trD   = g_trailPct     / 100.0 * ref;
      double trSt  = g_trailStartPct/ 100.0 * ref;
      double trMx  = g_trailMaxPct  / 100.0 * ref;
      double svT   = g_salvTrigPct  / 100.0 * ref;
      double svX   = g_salvExitPct  / 100.0 * ref;
      double beT   = g_beTrigPct    / 100.0 * ref;
      double beL   = g_beLockPct    / 100.0 * ref;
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
// LONDON SESSION BREAKOUT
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
      // live range box (once per minute is plenty)
      static datetime lastBoxMin = 0;
      datetime m = srv - (srv % 60);
      if(m != lastBoxMin)
      {
         lastBoxMin = m;
         double hi, lo;
         if(RangeFromM1(sS, srv + 60, hi, lo))
         {
            g_ldHigh = hi; g_ldLow = lo;
            DrawLDBox("LH3_LD_" + IntegerToString((long)gDay), sS, eS, hi, lo);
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
   DrawLDBox("LH3_LD_" + IntegerToString((long)gDay), sS, eS, hi, lo);

   if(CountLDPositions() >= InpLD_MaxPositions) return;

   double slD = InpLD_SLPoints * g_point, tpD = InpLD_TPPoints * g_point;
   if(slD < 2.0 * g_stopsDist) slD = 2.0 * g_stopsDist;
   if(tpD < 2.0 * g_stopsDist) tpD = 2.0 * g_stopsDist;
   double lots = CalcLots(slD, InpLD_RiskWeight);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK), bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double lvl = MathMax(g_stopsDist, g_freezeDist);
   trade.SetExpertMagicNumber((ulong)g_magicLD);

   if(BuysAllowed())
   {
      double e = NormPrice(hi + InpLD_OffsetPoints * g_point);
      if(ask < e - lvl)
      {
         if(!trade.BuyStop(lots, e, _Symbol, NormPrice(e - slD), NormPrice(e + tpD), ORDER_TIME_GTC, 0, InpComment + " LD"))
            Print("[LD] BuyStop failed ret=", trade.ResultRetcode());
      }
      else Print("[LD] price already above the range high - no buy stop today");
   }
   if(SellsAllowed())
   {
      double e = NormPrice(lo - InpLD_OffsetPoints * g_point);
      if(bid > e + lvl)
      {
         if(!trade.SellStop(lots, e, _Symbol, NormPrice(e + slD), NormPrice(e - tpD), ORDER_TIME_GTC, 0, InpComment + " LD"))
            Print("[LD] SellStop failed ret=", trade.ResultRetcode());
      }
      else Print("[LD] price already below the range low - no sell stop today");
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
void DLabel(int row, string text, color c)
{
   string n = "LH3_D_" + IntegerToString(row);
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

void UpdateDashboard()
{
   if(!InpShowDashboard || !g_drawOK) return;
   uint now = GetTickCount();
   if(now - g_lastDash < 1000) return;
   g_lastDash = now;

   string bg = "LH3_D_BG";
   if(ObjectFind(0, bg) < 0)
   {
      ObjectCreate(0, bg, OBJ_RECTANGLE_LABEL, 0, 0, 0);
      ObjectSetInteger(0, bg, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, bg, OBJPROP_XDISTANCE, 6);
      ObjectSetInteger(0, bg, OBJPROP_YDISTANCE, 18);
      ObjectSetInteger(0, bg, OBJPROP_XSIZE, 390);
      ObjectSetInteger(0, bg, OBJPROP_YSIZE, 12 * 17 + 14);
      ObjectSetInteger(0, bg, OBJPROP_BGCOLOR, C'18,22,30');
      ObjectSetInteger(0, bg, OBJPROP_BORDER_TYPE, BORDER_FLAT);
      ObjectSetInteger(0, bg, OBJPROP_COLOR, C'60,70,90');
      ObjectSetInteger(0, bg, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, bg, OBJPROP_HIDDEN, true);
   }

   double bal = AccountInfoDouble(ACCOUNT_BALANCE), eq = AccountInfoDouble(ACCOUNT_EQUITY);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double slD = g_slPct / 100.0 * bid;
   double lots = CalcLots(slD, InpX9_RiskWeight);
   double riskPct = (bal > 0.0) ? LossAtStop(true, lots, bid, bid - slD) / bal * 100.0 : 0.0;
   double spr = (SymbolInfoDouble(_Symbol, SYMBOL_ASK) - bid) / g_point;
   string meth = (InpLotMethod == LOT_FIXED) ? "Fixed" : (InpLotMethod == LOT_TIERED ? "Tiered" : "RiskScale");
   double pl = TodayPL();
   double ddDay = (g_dayBal > 0.0) ? (g_dayBal - eq) / g_dayBal * 100.0 : 0.0;
   datetime gmt = ServerToGMT(TimeCurrent());

   DLabel(0,  "LIQUIDITY HUNTER V3.0  |  " + _Symbol, clrGold);
   DLabel(1,  StringFormat("X9 engine: %s   London: %s", InpX9_Enable ? "ON" : "off", InpLD_Enable ? "ON" : "off"), clrWhite);
   DLabel(2,  StringFormat("Lots %s: %.2f  -> real risk %.2f%% per trade", meth, lots, riskPct), riskPct > 1.0 ? clrOrange : clrWhite);
   DLabel(3,  StringFormat("X9 pos B/S: %d/%d   pend B/S: %d/%d",
              CountPositions(g_magicX9, POSITION_TYPE_BUY), CountPositions(g_magicX9, POSITION_TYPE_SELL),
              CountPending(g_magicX9, ORDER_TYPE_BUY_STOP), CountPending(g_magicX9, ORDER_TYPE_SELL_STOP)), clrSilver);
   DLabel(4,  StringFormat("LD range: %s - %s   placed: %s",
              g_ldHigh > 0 ? DoubleToString(g_ldHigh, g_digits) : "-", g_ldLow > 0 ? DoubleToString(g_ldLow, g_digits) : "-",
              g_ldPlaced ? "yes" : "no"), clrSilver);
   DLabel(5,  StringFormat("LD pos: %d   pend B/S: %d/%d", CountLDPositions(),
              CountPending(g_magicLD, ORDER_TYPE_BUY_STOP), CountPending(g_magicLD, ORDER_TYPE_SELL_STOP)), clrSilver);
   DLabel(6,  StringFormat("Balance %.2f   Equity %.2f", bal, eq), clrWhite);
   DLabel(7,  StringFormat("Today EA P/L: %.2f", pl), pl >= 0 ? InpWinColor : InpLossColor);
   DLabel(8,  StringFormat("Daily DD used: %.2f%% of %.1f%%", MathMax(0.0, ddDay), InpDailyLossPct), ddDay > InpDailyLossPct * 0.7 ? clrOrange : clrSilver);
   DLabel(9,  PropBlocked() ? ("PAUSED: " + g_blockReason) : "Status: trading", PropBlocked() ? clrTomato : clrLime);
   DLabel(10, StringFormat("Spread %.0f pts (max %d)", spr, InpMaxSpreadPoints), SpreadOK() ? clrSilver : clrOrange);
   DLabel(11, "Server " + TimeToString(TimeCurrent(), TIME_DATE | TIME_MINUTES) + "  GMT " + TimeToString(gmt, TIME_MINUTES), clrGray);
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
   double eP = 0.0; datetime eT = 0;
   for(int i = 0; i < HistoryDealsTotal(); i++)
   {
      ulong dd = HistoryDealGetTicket(i);
      if(dd == 0) continue;
      if(HistoryDealGetInteger(dd, DEAL_ENTRY) == DEAL_ENTRY_IN)
      {
         if(!IsOurMagic(HistoryDealGetInteger(dd, DEAL_MAGIC))) return;   // not our position
         eP = HistoryDealGetDouble(dd, DEAL_PRICE);
         eT = (datetime)HistoryDealGetInteger(dd, DEAL_TIME);
         break;
      }
   }
   if(eT == 0) return;
   string n = "LH3_T_" + IntegerToString(posId) + "_" + IntegerToString((long)d);
   if(ObjectCreate(0, n, OBJ_TREND, 0, eT, eP, xT, xPx))
   {
      ObjectSetInteger(0, n, OBJPROP_COLOR, pnl >= 0.0 ? InpWinColor : InpLossColor);
      ObjectSetInteger(0, n, OBJPROP_STYLE, STYLE_DOT);
      ObjectSetInteger(0, n, OBJPROP_WIDTH, 1);
      ObjectSetInteger(0, n, OBJPROP_RAY_RIGHT, false);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
      ObjectSetString(0, n, OBJPROP_TOOLTIP, StringFormat("%s  P/L %.2f", cmt, pnl));
   }
}

//==================================================================
// INIT / DEINIT
//==================================================================
int OnInit()
{
   ChartSetInteger(0, CHART_SHOW_GRID, false);

   g_magicX9 = InpMagic;
   g_magicLD = InpMagic + 1;
   g_point   = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   g_tick    = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(g_tick <= 0.0) g_tick = g_point;
   g_digits  = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);

   // drawing only where it can be seen
   g_drawOK = !(MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE));

   trade.SetDeviationInPoints(InpSlippagePoints);
   trade.SetTypeFillingBySymbol(_Symbol);
   trade.SetAsyncMode(false);

   // validations (Gold X9 style)
   g_fr = MathMax(1, InpX9_FracRight);
   g_fl = MathMax(1, InpX9_FracLeft);
   g_slPct         = InpX9_SLPct + InpAdjSL;
   g_tpPct         = InpX9_TPPct + InpAdjTP;
   g_trailPct      = (InpX9_TrailDistPct > 0.0) ? MathMax(0.0, InpX9_TrailDistPct + InpAdjTrail) : 0.0;
   g_trailStartPct = InpX9_TrailStartPct;
   g_trailMaxPct   = InpX9_TrailMaxPct;
   g_salvTrigPct   = InpX9_SalvTrigPct + InpAdjSalvage;
   g_salvExitPct   = InpX9_SalvExitPct;
   g_beTrigPct     = (InpX9_BETrigPct > 0.0) ? InpX9_BETrigPct + InpAdjBE : 0.0;
   g_beLockPct     = InpX9_BELockPct;
   if(g_slPct <= 0.0) g_slPct = 1.0;
   if(g_tpPct <= 0.0) g_tpPct = 1.0;
   if(g_beTrigPct > 0.0 && g_beLockPct >= g_beTrigPct) g_beLockPct = g_beTrigPct / 2.0;
   if(InpX9_MaxPending < 1) { Print("MaxPending must be >= 1"); return INIT_PARAMETERS_INCORRECT; }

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
      string gv = "LH3_InitBal_" + IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN)) + "_" + IntegerToString(InpMagic);
      if(GlobalVariableCheck(gv) && !MQLInfoInteger(MQL_TESTER)) g_initBal = GlobalVariableGet(gv);
      else { g_initBal = bal; if(!MQLInfoInteger(MQL_TESTER)) GlobalVariableSet(gv, bal); }
   }
   g_dayStart = 0; g_weekStart = 0;
   PropUpdate();

   // live clock check (in the tester TimeGMT() is meaningless, so the rule above is used)
   if(!MQLInfoInteger(MQL_TESTER))
   {
      long diff = (long)ServerToGMT(TimeTradeServer()) - (long)TimeGMT();
      if(MathAbs(diff) > 300)
         Print("[TZ] WARNING: server->GMT rule differs from the terminal by ", diff / 60,
               " min. Check InpTZMode / InpTZServerUTC, or London hours will be shifted.");
   }

   RefreshContext();
   double slD = g_slPct / 100.0 * SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double lots = CalcLots(slD, InpX9_RiskWeight);
   double riskPct = (bal > 0.0) ? LossAtStop(true, lots, SymbolInfoDouble(_Symbol, SYMBOL_BID),
                                  SymbolInfoDouble(_Symbol, SYMBOL_BID) - slD) / bal * 100.0 : 0.0;
   PrintFormat("LH V3.0 started on %s | X9 %s, London %s | X9 lots now %.2f = %.2f%% risk per trade (max %d positions per side)",
               _Symbol, InpX9_Enable ? "ON" : "off", InpLD_Enable ? "ON" : "off", lots, riskPct, InpX9_MaxPositions);
   if(riskPct > 1.0)
      Print("NOTE: more than 1% risk per trade. For prop/demo, lower the tiered meter or the risk weight.");
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   ObjectsDeleteAll(0, "LH3_D_");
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

   // ---- management ----
   if(InpX9_Enable)
   {
      bool runExit = false;
      if(InpX9_ExitTF == PERIOD_CURRENT) runExit = true;
      else
      {
         datetime b = iTime(_Symbol, InpX9_ExitTF, 0);
         if(b != 0 && b != g_lastExitBar) { g_lastExitBar = b; runExit = true; }
      }
      if(runExit) { X9Manage(true); X9Manage(false); }
   }
   if(InpLD_Enable) LDManage();

   // ---- entries ----
   datetime srv = TimeCurrent();
   bool entriesOK = DayAllowed(srv) && SpreadOK();

   if(InpX9_Enable)
   {
      int mins = (int)((srv % 86400) / 60);
      bool inBuffer = (InpX9_DaySwitchMin > 0) && (mins < InpX9_DaySwitchMin || mins >= 1440 - InpX9_DaySwitchMin);
      if(!inBuffer)
      {
         X9TrimPending(true);
         X9TrimPending(false);
         datetime rb = iTime(_Symbol, InpX9_RescanTF, 0);
         if(rb != 0 && rb != g_lastRescanBar && entriesOK)
         {
            g_lastRescanBar = rb;
            for(int k = 0; k < InpX9_MaxPending; k++) X9ProcessEntries();
         }
      }
   }

   if(InpLD_Enable) LDProcess(entriesOK);

   UpdateDashboard();
}
//+------------------------------------------------------------------+]