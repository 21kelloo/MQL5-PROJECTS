//+------------------------------------------------------------------+
//|                                                  SmashDay_RR.mq5  |
//|         Larry Williams "Smash Day" breakout, R-multiple target    |
//|         Ported from the strategy explained by Jared Goodwin       |
//+------------------------------------------------------------------+
//
//  STRATEGY:
//    LONG  setup: bar close < prior bar low  -> BUY STOP at setup bar high
//    SHORT setup: bar close > prior bar high -> SELL STOP at setup bar low
//    SL = opposite side of setup bar. TP = entry + Reward * range.
//    Works on any timeframe. ONE pending order at a time.
//
//  EXIT OPTIONS (all optional, stackable):
//    Breakeven   : move SL to entry when profit >= InpBEActivateRR * risk
//    ATR Trail   : Chandelier Exit trailing stop
//                  Long  stop = HHV(High, HHVPeriod) - ATR(ATRPeriod) * Multiplier
//                  Short stop = LLV(Low,  HHVPeriod) + ATR(ATRPeriod) * Multiplier
//    Disable TP  : when ATR trail is active you can turn off the fixed TP
//                  so winners run until the trail stops them
//+------------------------------------------------------------------+
#property copyright "Ported for educational use"
#property version   "1.40"
#property strict

#include <Trade\Trade.mqh>

enum ENUM_TRADE_DIR { DIR_BOTH, DIR_LONG_ONLY, DIR_SHORT_ONLY };
enum ENUM_RISK_MODE { RISK_FIXED_LOT, RISK_PERCENT_BALANCE, RISK_FIXED_DOLLAR };

//+------------------------------------------------------------------+
//  INPUTS
//+------------------------------------------------------------------+
input group "=== Strategy ==="
input ENUM_TIMEFRAMES InpTimeframe         = PERIOD_D1;   // Setup timeframe
input double          InpReward            = 1.5;         // Reward:Risk ratio (0 = no fixed TP)
input bool            InpUseStopAndReverse = true;        // Reverse on opposite signal
input ENUM_TRADE_DIR  InpTradeDir          = DIR_BOTH;

input group "=== Risk ==="
input ENUM_RISK_MODE  InpRiskMode       = RISK_PERCENT_BALANCE;
input double          InpFixedLot       = 0.10;        // Fixed lot (if Fixed Lot mode)
input double          InpRiskPercent    = 1.0;         // Risk % of balance (if Percent mode)
input double          InpFixedDollarRisk = 100.0;      // Fixed $ risk per trade (if Fixed Dollar mode)

input group "=== Breakeven ==="
input bool   InpUseBreakeven    = true;   // Enable breakeven
input double InpBEActivateRR    = 0.5;    // Activate BE when profit reaches this R (e.g. 0.5)
input double InpBELockRR        = 0.25;   // Lock SL at this R when BE triggers (e.g. 0.25 = quarter-R profit)

input group "=== ATR Trailing Stop (Chandelier Exit) ==="
input bool   InpUseATRTrail     = true;   // Enable ATR trailing stop
input int    InpATRPeriod       = 4;      // ATR period
input int    InpHHVPeriod       = 14;     // HHV/LLV lookback period
input double InpATRMultiplier   = 2.5;    // ATR multiplier
input bool   InpDisableTPWithATR = true;  // Disable fixed TP when ATR trail is active

input group "=== Execution ==="
input int    InpMaxSpreadPts = 30;
input long   InpMagic        = 20240626;
input string InpComment      = "SmashDay";

//+------------------------------------------------------------------+
//  GLOBALS
//+------------------------------------------------------------------+
CTrade   trade;
bool     g_hedging      = false;
datetime g_lastBarTime  = 0;
int      g_lastEntryDir = 0;

// pending setup
bool   g_setupActive = false;
bool   g_setupIsBuy  = false;
double g_setupEntry  = 0;
double g_setupSL     = 0;
double g_setupTP     = 0;
double g_setupVol    = 0;
double g_setupRisk   = 0;   // |entry - SL| in price, stored for BE calculation

bool   g_cancelPending = false;

// per-position state (keyed by position ticket)
struct PosState
{
   ulong  ticket;
   bool   isLong;
   double entryPrice;
   double riskDist;    // |entry - initial SL|
   bool   beTriggered; // has breakeven already fired?
   double trailStop;   // last ATR trail stop we set (0 = not yet set)
};

PosState g_positions[];   // dynamic array, one entry per live position

// ATR indicator handle (created on first use, shared)
int g_atrHandle = INVALID_HANDLE;

//+------------------------------------------------------------------+
int OnInit()
{
   trade.SetExpertMagicNumber((ulong)InpMagic);
   trade.SetTypeFillingBySymbol(_Symbol);
   trade.SetDeviationInPoints(20);
   g_hedging       = (AccountInfoInteger(ACCOUNT_MARGIN_MODE) == ACCOUNT_MARGIN_MODE_RETAIL_HEDGING);
   g_lastBarTime   = iTime(_Symbol, InpTimeframe, 0);
   g_setupActive   = false;
   g_cancelPending = false;
   ArrayResize(g_positions, 0);

   if(InpUseATRTrail)
   {
      g_atrHandle = iATR(_Symbol, InpTimeframe, InpATRPeriod);
      if(g_atrHandle == INVALID_HANDLE)
      { Print("ERROR: could not create ATR handle"); return INIT_FAILED; }
   }

   PrintFormat("SmashDay v1.40 | TF=%s | R=%.2f | BE=%s | ATRTrail=%s | DisableTP=%s",
               EnumToString(InpTimeframe), InpReward,
               InpUseBreakeven  ? "ON":"OFF",
               InpUseATRTrail   ? "ON":"OFF",
               InpDisableTPWithATR ? "ON":"OFF");
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   if(g_atrHandle != INVALID_HANDLE) IndicatorRelease(g_atrHandle);
}

//+------------------------------------------------------------------+
void OnTick()
{
   if(InpUseStopAndReverse) CloseOppositeIfReversed();

   // Sync our position state array with what's actually open
   SyncPositionStates();

   // Per-tick position management
   if(InpUseBreakeven)  ApplyBreakeven();
   if(InpUseATRTrail)   ApplyATRTrail();

   // Step A: cancel stale pending orders
   if(g_cancelPending)
   {
      if(!TryCancelAll()) return;
      g_cancelPending = false;
   }

   // Step B: submit new setup
   if(g_setupActive) TrySubmitSetup();

   // Step C: new bar check
   datetime t = iTime(_Symbol, InpTimeframe, 0);
   if(t == g_lastBarTime) return;
   g_lastBarTime = t;
   OnNewBar();
}

//+------------------------------------------------------------------+
//  New bar: cancel old, detect setup, store for deferred placement
//+------------------------------------------------------------------+
void OnNewBar()
{
   if(Bars(_Symbol, InpTimeframe) < 3) return;

   g_cancelPending = true;
   g_setupActive   = false;

   double sHigh  = iHigh (_Symbol, InpTimeframe, 1);
   double sLow   = iLow  (_Symbol, InpTimeframe, 1);
   double sClose = iClose(_Symbol, InpTimeframe, 1);
   double yHigh  = iHigh (_Symbol, InpTimeframe, 2);
   double yLow   = iLow  (_Symbol, InpTimeframe, 2);
   if(sHigh <= sLow || sHigh <= 0) return;

   bool longSetup  = (sClose < yLow);
   bool shortSetup = (sClose > yHigh);
   double range = sHigh - sLow;

   int posDir = 0; double posVol = 0;
   GetMyPosition(posDir, posVol);

   if(longSetup && InpTradeDir != DIR_SHORT_ONLY)
   {
      if(posDir != +1 && !(posDir == -1 && !InpUseStopAndReverse))
      {
         double entry = sHigh;
         double sl    = sLow;
         double tp    = CalcTP(true, entry, range);
         double vol   = CalcVolume(+1, posDir, posVol, entry, sl);
         if(vol > 0) StoreSetup(true, entry, sl, tp, vol, range);
      }
   }
   else if(shortSetup && InpTradeDir != DIR_LONG_ONLY)
   {
      if(posDir != -1 && !(posDir == +1 && !InpUseStopAndReverse))
      {
         double entry = sLow;
         double sl    = sHigh;
         double tp    = CalcTP(false, entry, range);
         double vol   = CalcVolume(-1, posDir, posVol, entry, sl);
         if(vol > 0) StoreSetup(false, entry, sl, tp, vol, range);
      }
   }
}

//+------------------------------------------------------------------+
//  TP calculation respecting the "disable TP with ATR trail" option
//+------------------------------------------------------------------+
double CalcTP(bool isLong, double entry, double range)
{
   // No fixed TP if: reward=0, OR (ATR trail active AND disable-TP flag on)
   if(InpReward <= 0) return 0.0;
   if(InpUseATRTrail && InpDisableTPWithATR) return 0.0;
   return isLong ? entry + InpReward * range
                 : entry - InpReward * range;
}

//+------------------------------------------------------------------+
//  BREAKEVEN
//+------------------------------------------------------------------+
void ApplyBreakeven()
{
   if(!InpUseBreakeven) return;

   for(int i = 0; i < ArraySize(g_positions); i++)
   {
      if(g_positions[i].beTriggered) continue;
      if(!PositionSelectByTicket(g_positions[i].ticket)) continue;

      double sl     = PositionGetDouble(POSITION_SL);
      double entry  = g_positions[i].entryPrice;
      double rDist  = g_positions[i].riskDist;
      double price  = PositionGetDouble(POSITION_PRICE_CURRENT);
      int    digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);

      double activateDist = InpBEActivateRR * rDist;   // how far price must travel to trigger
      double lockDist     = InpBELockRR     * rDist;   // how far above/below entry to lock SL
      bool   beReached    = false;
      double newSL        = 0;

      if(g_positions[i].isLong)
      {
         newSL     = NormalizeDouble(entry + lockDist, digits);
         beReached = (price >= entry + activateDist);
         if(!beReached || sl >= newSL) continue;
      }
      else
      {
         newSL     = NormalizeDouble(entry - lockDist, digits);
         beReached = (price <= entry - activateDist);
         if(!beReached || sl <= newSL) continue;
      }

      if(trade.PositionModify(g_positions[i].ticket, newSL, PositionGetDouble(POSITION_TP)))
      {
         g_positions[i].beTriggered = true;
         PrintFormat("[BE] ticket #%I64u moved SL to entry %.5f", g_positions[i].ticket, newSL);
      }
   }
}

//+------------------------------------------------------------------+
//  ATR TRAILING STOP  (Chandelier Exit)
//  Long  stop = HHV(High, HHVPeriod) - ATR * Multiplier
//  Short stop = LLV(Low,  HHVPeriod) + ATR * Multiplier
//+------------------------------------------------------------------+
void ApplyATRTrail()
{
   if(!InpUseATRTrail || g_atrHandle == INVALID_HANDLE) return;
   if(ArraySize(g_positions) == 0) return;

   // Fetch ATR value (bar 1 = last closed bar, stable)
   double atrBuf[1];
   if(CopyBuffer(g_atrHandle, 0, 1, 1, atrBuf) < 1) return;
   double atrVal = atrBuf[0];
   if(atrVal <= 0) return;

   int    digits  = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   double point   = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   long   stopsLv = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   double minDist = stopsLv * point;

   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);

   for(int i = 0; i < ArraySize(g_positions); i++)
   {
      if(!PositionSelectByTicket(g_positions[i].ticket)) continue;

      double curSL = PositionGetDouble(POSITION_SL);
      double curTP = PositionGetDouble(POSITION_TP);
      double newSL = 0;

      if(g_positions[i].isLong)
      {
         // HHV of highs over HHVPeriod bars (bar 1..HHVPeriod)
         double hhv = 0;
         for(int b = 1; b <= InpHHVPeriod; b++)
         {
            double h = iHigh(_Symbol, InpTimeframe, b);
            if(h > hhv) hhv = h;
         }
         newSL = NormalizeDouble(hhv - InpATRMultiplier * atrVal, digits);

         // Only tighten, never loosen; must be below current bid
         if(newSL <= curSL) continue;
         if(newSL >= bid - minDist) continue;
         // Must not exceed breakeven level if BE already fired
         // (let BE protect minimum, trail takes over above entry)
      }
      else
      {
         // LLV of lows over HHVPeriod bars
         double llv = DBL_MAX;
         for(int b = 1; b <= InpHHVPeriod; b++)
         {
            double l = iLow(_Symbol, InpTimeframe, b);
            if(l < llv) llv = l;
         }
         newSL = NormalizeDouble(llv + InpATRMultiplier * atrVal, digits);

         if(newSL >= curSL) continue;
         if(newSL <= ask + minDist) continue;
      }

      if(trade.PositionModify(g_positions[i].ticket, newSL, curTP))
      {
         g_positions[i].trailStop = newSL;
         PrintFormat("[ATR TRAIL] ticket #%I64u new SL %.5f (ATR=%.5f)", g_positions[i].ticket, newSL, atrVal);
      }
   }
}

//+------------------------------------------------------------------+
//  Position state sync: add new fills, remove closed positions
//+------------------------------------------------------------------+
void SyncPositionStates()
{
   // Remove entries that are no longer open
   for(int i = ArraySize(g_positions) - 1; i >= 0; i--)
   {
      if(!PositionSelectByTicket(g_positions[i].ticket))
      {
         // Shift elements left to fill the gap (ArrayRemove not available in all builds)
         int sz = ArraySize(g_positions);
         for(int j = i; j < sz - 1; j++)
            g_positions[j] = g_positions[j+1];
         ArrayResize(g_positions, sz - 1);
      }
   }

   // Add newly filled positions we don't yet track
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol)  continue;

      bool found = false;
      for(int j = 0; j < ArraySize(g_positions); j++)
         if(g_positions[j].ticket == ticket) { found = true; break; }

      if(!found)
      {
         int sz = ArraySize(g_positions);
         ArrayResize(g_positions, sz + 1);
         g_positions[sz].ticket      = ticket;
         g_positions[sz].isLong      = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
         g_positions[sz].entryPrice  = PositionGetDouble(POSITION_PRICE_OPEN);
         g_positions[sz].riskDist    = MathAbs(PositionGetDouble(POSITION_PRICE_OPEN)
                                               - PositionGetDouble(POSITION_SL));
         g_positions[sz].beTriggered = false;
         g_positions[sz].trailStop   = 0;
         PrintFormat("[TRACK] new position #%I64u entry=%.5f SL=%.5f risk=%.5f",
                     ticket, g_positions[sz].entryPrice, PositionGetDouble(POSITION_SL),
                     g_positions[sz].riskDist);
      }
   }
}

//+------------------------------------------------------------------+
//  Order cancellation (retry every tick until market accepts)
//+------------------------------------------------------------------+
bool TryCancelAll()
{
   for(int i = OrdersTotal()-1; i >= 0; i--)
   {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0) continue;
      if(OrderGetInteger(ORDER_MAGIC) != InpMagic) continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol)  continue;
      trade.OrderDelete(ticket);
   }
   return (CountMyPending() == 0);
}

int CountMyPending()
{
   int n = 0;
   for(int i = OrdersTotal()-1; i >= 0; i--)
   {
      ulong t = OrderGetTicket(i);
      if(t == 0) continue;
      if(OrderGetInteger(ORDER_MAGIC) != InpMagic) continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol)  continue;
      n++;
   }
   return n;
}

//+------------------------------------------------------------------+
//  Setup storage and deferred submission
//+------------------------------------------------------------------+
void StoreSetup(bool isBuy, double entry, double sl, double tp,
                double vol, double range)
{
   g_setupActive = true;
   g_setupIsBuy  = isBuy;
   g_setupEntry  = entry;
   g_setupSL     = sl;
   g_setupTP     = tp;
   g_setupVol    = vol;
   g_setupRisk   = MathAbs(entry - sl);
}

void TrySubmitSetup()
{
   if(!IsMarketOpen()) return;
   if(CountMyPending() > 0) return;

   double ask    = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid    = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double point  = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   int    digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   long   stopsLvl = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   double minDist  = stopsLvl * point;

   if(InpMaxSpreadPts > 0 && (ask-bid)/point > InpMaxSpreadPts) return;

   double price = NormalizeDouble(g_setupEntry, digits);
   double sl    = NormalizeDouble(g_setupSL,    digits);
   double tp    = (g_setupTP > 0) ? NormalizeDouble(g_setupTP, digits) : 0.0;

   if(g_setupIsBuy  && price <= ask + minDist) { g_setupActive=false; return; }
   if(!g_setupIsBuy && price >= bid - minDist) { g_setupActive=false; return; }

   bool ok = g_setupIsBuy
      ? trade.BuyStop (g_setupVol, price, _Symbol, sl, tp, ORDER_TIME_GTC, 0, InpComment)
      : trade.SellStop(g_setupVol, price, _Symbol, sl, tp, ORDER_TIME_GTC, 0, InpComment);

   if(ok)
   {
      g_lastEntryDir = g_setupIsBuy ? +1 : -1;
      g_setupActive  = false;
      PrintFormat("[ORDER] %s STOP @ %.5f  SL %.5f  TP %.5f  vol %.2f",
                  g_setupIsBuy?"BUY":"SELL", price, sl, tp, g_setupVol);
      return;
   }

   uint rc = trade.ResultRetcode();
   if(rc == 10018 || rc == 10006 || rc == 10004 || rc == 10021) return; // retry
   PrintFormat("[ORDER FAIL] %d %s", rc, trade.ResultRetcodeDescription());
   g_setupActive = false;
}

//+------------------------------------------------------------------+
bool IsMarketOpen()
{
   if(SymbolInfoInteger(_Symbol, SYMBOL_TRADE_MODE) == SYMBOL_TRADE_MODE_DISABLED) return false;
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   if(ask <= 0 || bid <= 0 || ask <= bid) return false;
   if((ask-bid) > SymbolInfoDouble(_Symbol, SYMBOL_POINT)*500) return false;
   return true;
}

//+------------------------------------------------------------------+
//  Position sizing
//+------------------------------------------------------------------+
double CalcVolume(int newDir, int posDir, double posVol, double entry, double sl)
{
   double lots = CalcLots(entry, sl);
   if(lots <= 0) return 0;
   if(InpUseStopAndReverse && !g_hedging && posDir != 0 && posDir != newDir)
      lots = NormLot(lots + posVol);
   return lots;
}

double CalcLots(double entry, double sl)
{
   if(InpRiskMode == RISK_FIXED_LOT) return NormLot(InpFixedLot);

   double riskMoney;
   if(InpRiskMode == RISK_FIXED_DOLLAR)
      riskMoney = InpFixedDollarRisk;
   else  // RISK_PERCENT_BALANCE
      riskMoney = AccountInfoDouble(ACCOUNT_BALANCE) * InpRiskPercent / 100.0;

   double tickSize  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double slDist    = MathAbs(entry - sl);
   if(slDist <= 0 || tickSize <= 0 || tickValue <= 0) return 0;
   return NormLot(riskMoney / ((slDist/tickSize)*tickValue));
}

double NormLot(double lots)
{
   double minL=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN);
   double maxL=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MAX);
   double step=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_STEP);
   if(step<=0) step=0.01;
   lots=MathFloor(lots/step)*step;
   return MathMin(MathMax(lots,minL),maxL);
}

//+------------------------------------------------------------------+
void GetMyPosition(int &dir, double &vol)
{
   dir=0; vol=0;
   for(int i=PositionsTotal()-1; i>=0; i--)
   {
      ulong t=PositionGetTicket(i);
      if(t==0) continue;
      if(PositionGetInteger(POSITION_MAGIC)!=InpMagic) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol)  continue;
      long type=PositionGetInteger(POSITION_TYPE);
      dir=(type==POSITION_TYPE_BUY)?+1:-1;
      vol+=PositionGetDouble(POSITION_VOLUME);
   }
}

//+------------------------------------------------------------------+
void CloseOppositeIfReversed()
{
   if(g_lastEntryDir==0) return;
   bool haveNew=false;
   for(int i=PositionsTotal()-1; i>=0; i--)
   {
      ulong t=PositionGetTicket(i);
      if(t==0) continue;
      if(PositionGetInteger(POSITION_MAGIC)!=InpMagic) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol)  continue;
      int d=(PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY)?+1:-1;
      if(d==g_lastEntryDir){haveNew=true; break;}
   }
   if(!haveNew) return;
   for(int i=PositionsTotal()-1; i>=0; i--)
   {
      ulong t=PositionGetTicket(i);
      if(t==0) continue;
      if(PositionGetInteger(POSITION_MAGIC)!=InpMagic) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol)  continue;
      int d=(PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY)?+1:-1;
      if(d!=g_lastEntryDir)
      { trade.PositionClose(t); PrintFormat("[SAR] closed opposite #%I64u",t); }
   }
}

void OnTradeTransaction(const MqlTradeTransaction &trans,
                        const MqlTradeRequest &request,
                        const MqlTradeResult  &result)
{
   if(InpUseStopAndReverse && trans.type==TRADE_TRANSACTION_DEAL_ADD)
      CloseOppositeIfReversed();
}
//+------------------------------------------------------------------+