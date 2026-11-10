//+------------------------------------------------------------------+
//|                                      SupportResistancePivotEA.mq5 |
//|              M15 pivot zones — touch, confirmation, SL/TP modes    |
//+------------------------------------------------------------------+
#property copyright "Liquidity Hunter series"
#property link      "https://www.mql5.com"
#property version   "1.10"
#property description "Pivot S/R zones, break-flip retest (strong bar), EMA100 slope filter."

#include <Trade\Trade.mqh>
#include <Trade\PositionInfo.mqh>

enum ENUM_SL_MODE { SL_ZONE = 0, SL_CONFIRM_CANDLE = 1 };
enum ENUM_TP_MODE { TP_NEXT_PIVOT = 0, TP_RRR = 1 };

//--- Inputs
input group "=== General ==="
input int               MagicNumber           = 234000;
input ENUM_TIMEFRAMES   SignalTimeframe       = PERIOD_M15;
input int               MaxOpenTrades         = 2;          // Max concurrent open positions

input group "=== Pivot detection ==="
input int               PivotLeftBars         = 3;          // Bars left of pivot
input int               PivotRightBars        = 3;          // Bars right of pivot
input int               PivotLookbackBars     = 100;        // Scan pivots within last N bars
input int               MinPivotsPerZone      = 2;          // Min pivots to form a zone

input group "=== Zone building ==="
input double            ZoneWidthPoints       = 100.0;      // Max pivot spread in zone (× POINT × mult)
input int               PointMultiplier       = 1;          // 1 = points; 10 = 5-digit pip-style

input group "=== Entry filters ==="
input bool              UseZoneTouchFilter    = true;       // Require touch of zone depth %
input double            TouchZonePercent      = 50.0;       // Min % of zone height touched (wick/body)
input double            MinConfirmBodyPoints  = 200.0;      // Strong bar min |O-C| (× POINT × mult)
input double            MaxConfirmBodyPoints  = 600.0;      // Strong bar max |O-C| (× POINT × mult)
input bool              UseEngulfingConfirm   = true;       // Engulfing (unbroken zones only)
input bool              UseStrongBarConfirm   = true;       // Strong bar (all zones; required on flip retest)

input group "=== Zone break & flip ==="
input bool              UseZoneFlipLogic      = true;       // Close above R→support; below S→resistance
input bool              FlipRetestStrongOnly  = true;       // After flip: retest entries = strong bar only

input group "=== EMA trend filter ==="
input bool              UseEMAFilter          = true;       // Require EMA slope + price vs EMA
input int               EMAPeriod             = 100;
input int               EMASlopeLookbackBars  = 5;          // Bars between EMA samples for slope
input double            MinEMASlopeDegrees    = 30.0;       // Min |slope| in degrees (up for buy, down for sell)
input double            EMASlopeScalePoints   = 50.0;       // Scales price change into angle (tune per symbol)

input group "=== Stop loss ==="
input ENUM_SL_MODE      StopLossMode          = SL_ZONE;    // Zone edge or confirmation candle
input double            SLBufferPoints        = 0.0;       // Extra beyond SL level (× POINT × mult)

input group "=== Take profit ==="
input ENUM_TP_MODE      TakeProfitMode        = TP_RRR;     // Next pivot or R:R from entry
input double            RiskRewardRatio       = 1.0;        // TP distance = SL distance × this (1 = 1:1)
input bool              PivotTPFallbackRRR    = true;       // If no pivot TP, use RRR 1:1

input group "=== Risk ==="
input double            RiskPercent           = 0.0;
input bool              UseEquityForRisk      = true;
input double            RiskAmount            = 100.0;
input double            FixedLotSize          = 0.0;        // If > 0, ignore risk sizing

input group "=== Zone trade limits ==="
input int               MaxTradesPerZone      = 2;          // Max entries per zone (lifetime until zone removed)

input group "=== Visualization ==="
input bool              DrawZones             = true;
input color             SupportZoneColor      = clrDodgerBlue;
input color             ResistanceZoneColor   = clrOrangeRed;
input int               ZoneDrawBarsBack      = 80;

//--- Types
struct PivotPoint
{
   double   price;
   datetime time;
   int      barIndex;
};

struct SRZone
{
   int      id;
   bool     isSupport;      // Current role: true=support (buy), false=resistance (sell)
   double   top;
   double   bottom;
   int      pivotCount;
   datetime created;
   int      tradesTaken;
   bool     active;
   bool     isFlipped;        // Role changed after break (close through zone)
   bool     awaitingRetest;   // Waiting for price to retest flipped zone
};

struct ZoneTradePersist
{
   double   top;
   double   bottom;
   bool     isSupport;
   int      tradesTaken;
   bool     isFlipped;
   bool     awaitingRetest;
};

//--- Globals
CTrade         trade;
CPositionInfo  posInfo;

PivotPoint     g_pivotLows[];
PivotPoint     g_pivotHighs[];
SRZone         g_zones[];
ZoneTradePersist g_zonePersist[];
int            g_nextZoneId = 1;
datetime       g_lastSignalBarTime = 0;
datetime       g_lastEntryBarTime = 0;
string         g_objPrefix = "SRP_";
int            g_emaHandle = INVALID_HANDLE;
color          FlippedSupportColor = clrAqua;
color          FlippedResistanceColor = clrMagenta;

//+------------------------------------------------------------------+
double PointSize()
{
   return SymbolInfoDouble(_Symbol, SYMBOL_POINT) * (double)MathMax(PointMultiplier, 1);
}

//+------------------------------------------------------------------+
double PointsToPrice(const double pts)
{
   return pts * PointSize();
}

//+------------------------------------------------------------------+
double PriceToPoints(const double dist)
{
   double ps = PointSize();
   if(ps <= 0.0) return 0.0;
   return dist / ps;
}

//+------------------------------------------------------------------+
int OnInit()
{
   trade.SetExpertMagicNumber(MagicNumber);
   trade.SetDeviationInPoints(20);
   trade.SetTypeFilling(ORDER_FILLING_FOK);

   if(PivotLeftBars < 1 || PivotRightBars < 1)
   {
      Print("Pivot left/right bars must be >= 1");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(!UseEngulfingConfirm && !UseStrongBarConfirm)
   {
      Print("Enable at least one confirmation type (engulfing or strong bar)");
      return INIT_PARAMETERS_INCORRECT;
   }

   if(UseEMAFilter)
   {
      g_emaHandle = iMA(_Symbol, SignalTimeframe, EMAPeriod, 0, MODE_EMA, PRICE_CLOSE);
      if(g_emaHandle == INVALID_HANDLE)
      {
         Print("EMA indicator init failed");
         return INIT_FAILED;
      }
   }

   Print("SupportResistancePivotEA | TF=", EnumToString(SignalTimeframe),
         " | Zone width=", ZoneWidthPoints, " pts | Flip=", UseZoneFlipLogic,
         " | EMA", EMAPeriod, " slope>=", MinEMASlopeDegrees, " deg");
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   if(g_emaHandle != INVALID_HANDLE)
   {
      IndicatorRelease(g_emaHandle);
      g_emaHandle = INVALID_HANDLE;
   }
   ObjectsDeleteAll(0, g_objPrefix);
}

//+------------------------------------------------------------------+
void OnTick()
{
   if(!IsNewBarOnTF())
      return;

   BuildPivots();
   BuildZones();
   if(UseZoneFlipLogic)
      UpdateZoneBreakAndFlip(1);
   if(DrawZones)
      DrawZoneRectangles();

   if(CountOurOpenPositions() >= MaxOpenTrades)
      return;

   CheckEntriesOnClosedBar();
}

//+------------------------------------------------------------------+
bool IsNewBarOnTF()
{
   datetime t = iTime(_Symbol, SignalTimeframe, 0);
   if(t == 0) return false;
   if(t == g_lastSignalBarTime) return false;
   g_lastSignalBarTime = t;
   return true;
}

//+------------------------------------------------------------------+
bool IsPivotLow(const int shift)
{
   int left = PivotLeftBars;
   int right = PivotRightBars;
   double v = iLow(_Symbol, SignalTimeframe, shift);
   for(int k = 1; k <= left; k++)
      if(iLow(_Symbol, SignalTimeframe, shift + k) < v) return false;
   for(int k = 1; k <= right; k++)
      if(iLow(_Symbol, SignalTimeframe, shift - k) < v) return false;
   return true;
}

//+------------------------------------------------------------------+
bool IsPivotHigh(const int shift)
{
   int left = PivotLeftBars;
   int right = PivotRightBars;
   double v = iHigh(_Symbol, SignalTimeframe, shift);
   for(int k = 1; k <= left; k++)
      if(iHigh(_Symbol, SignalTimeframe, shift + k) > v) return false;
   for(int k = 1; k <= right; k++)
      if(iHigh(_Symbol, SignalTimeframe, shift - k) > v) return false;
   return true;
}

//+------------------------------------------------------------------+
void BuildPivots()
{
   ArrayResize(g_pivotLows, 0);
   ArrayResize(g_pivotHighs, 0);
   int bars = iBars(_Symbol, SignalTimeframe);
   int need = PivotLeftBars + PivotRightBars + 2;
   if(bars < need) return;

   int last = MathMin(PivotLookbackBars, bars - PivotRightBars - 1);
   for(int i = PivotLeftBars; i <= last; i++)
   {
      if(IsPivotLow(i))
      {
         int n = ArraySize(g_pivotLows);
         ArrayResize(g_pivotLows, n + 1);
         g_pivotLows[n].price = iLow(_Symbol, SignalTimeframe, i);
         g_pivotLows[n].time = iTime(_Symbol, SignalTimeframe, i);
         g_pivotLows[n].barIndex = i;
      }
      if(IsPivotHigh(i))
      {
         int n = ArraySize(g_pivotHighs);
         ArrayResize(g_pivotHighs, n + 1);
         g_pivotHighs[n].price = iHigh(_Symbol, SignalTimeframe, i);
         g_pivotHighs[n].time = iTime(_Symbol, SignalTimeframe, i);
         g_pivotHighs[n].barIndex = i;
      }
   }
}

//+------------------------------------------------------------------+
bool CanAddPivotToCluster(const double &prices[], const int count, const double newPrice, const double maxWidth)
{
   if(count == 0) return true;
   double mn = newPrice, mx = newPrice;
   for(int i = 0; i < count; i++)
   {
      mn = MathMin(mn, prices[i]);
      mx = MathMax(mx, prices[i]);
   }
   return (mx - mn) <= maxWidth;
}

//+------------------------------------------------------------------+
void ClusterPivotsToZones(const bool isSupport)
{
   int cnt = isSupport ? ArraySize(g_pivotLows) : ArraySize(g_pivotHighs);
   if(cnt < MinPivotsPerZone) return;

   double maxWidth = PointsToPrice(ZoneWidthPoints);
   bool used[];
   ArrayResize(used, cnt);
   ArrayInitialize(used, false);

   for(int start = 0; start < cnt; start++)
   {
      if(used[start]) continue;

      double clusterPrices[];
      int clusterIdx[];
      double p0 = isSupport ? g_pivotLows[start].price : g_pivotHighs[start].price;
      ArrayResize(clusterPrices, 1);
      ArrayResize(clusterIdx, 1);
      clusterPrices[0] = p0;
      clusterIdx[0] = start;
      used[start] = true;

      bool changed = true;
      while(changed)
      {
         changed = false;
         for(int j = 0; j < cnt; j++)
         {
            if(used[j]) continue;
            double pj = isSupport ? g_pivotLows[j].price : g_pivotHighs[j].price;
            if(CanAddPivotToCluster(clusterPrices, ArraySize(clusterPrices), pj, maxWidth))
            {
               int n = ArraySize(clusterPrices);
               ArrayResize(clusterPrices, n + 1);
               ArrayResize(clusterIdx, n + 1);
               clusterPrices[n] = pj;
               clusterIdx[n] = j;
               used[j] = true;
               changed = true;
            }
         }
      }

      if(ArraySize(clusterPrices) < MinPivotsPerZone)
         continue;

      double top = clusterPrices[0], bottom = clusterPrices[0];
      for(int k = 1; k < ArraySize(clusterPrices); k++)
      {
         top = MathMax(top, clusterPrices[k]);
         bottom = MathMin(bottom, clusterPrices[k]);
      }
      if(top - bottom > maxWidth)
         continue;

      int zn = ArraySize(g_zones);
      ArrayResize(g_zones, zn + 1);
      g_zones[zn].id = g_nextZoneId++;
      g_zones[zn].isSupport = isSupport;
      g_zones[zn].top = top;
      g_zones[zn].bottom = bottom;
      g_zones[zn].pivotCount = ArraySize(clusterPrices);
      g_zones[zn].created = TimeCurrent();
      g_zones[zn].tradesTaken = 0;
      g_zones[zn].active = true;
      g_zones[zn].isFlipped = false;
      g_zones[zn].awaitingRetest = false;
   }
}

//+------------------------------------------------------------------+
bool ZonesMatchPrice(const double top, const double bottom, const ZoneTradePersist &p)
{
   double tol = PointSize() * 2.0;
   return (MathAbs(top - p.top) <= tol && MathAbs(bottom - p.bottom) <= tol);
}

//+------------------------------------------------------------------+
bool ZonesMatch(const SRZone &z, const ZoneTradePersist &p)
{
   return ZonesMatchPrice(z.top, z.bottom, p);
}

//+------------------------------------------------------------------+
void RestoreZoneTrades()
{
   for(int i = 0; i < ArraySize(g_zones); i++)
   {
      for(int j = 0; j < ArraySize(g_zonePersist); j++)
      {
         if(ZonesMatch(g_zones[i], g_zonePersist[j]))
         {
            g_zones[i].tradesTaken = g_zonePersist[j].tradesTaken;
            g_zones[i].isSupport = g_zonePersist[j].isSupport;
            g_zones[i].isFlipped = g_zonePersist[j].isFlipped;
            g_zones[i].awaitingRetest = g_zonePersist[j].awaitingRetest;
            break;
         }
      }
   }
}

//+------------------------------------------------------------------+
void SaveZoneTradesToPersist()
{
   for(int i = 0; i < ArraySize(g_zones); i++)
   {
      bool found = false;
      for(int j = 0; j < ArraySize(g_zonePersist); j++)
      {
         if(ZonesMatch(g_zones[i], g_zonePersist[j]))
         {
            g_zonePersist[j].tradesTaken = g_zones[i].tradesTaken;
            g_zonePersist[j].isSupport = g_zones[i].isSupport;
            g_zonePersist[j].isFlipped = g_zones[i].isFlipped;
            g_zonePersist[j].awaitingRetest = g_zones[i].awaitingRetest;
            found = true;
            break;
         }
      }
      if(!found)
      {
         int n = ArraySize(g_zonePersist);
         ArrayResize(g_zonePersist, n + 1);
         g_zonePersist[n].isSupport = g_zones[i].isSupport;
         g_zonePersist[n].top = g_zones[i].top;
         g_zonePersist[n].bottom = g_zones[i].bottom;
         g_zonePersist[n].tradesTaken = g_zones[i].tradesTaken;
         g_zonePersist[n].isFlipped = g_zones[i].isFlipped;
         g_zonePersist[n].awaitingRetest = g_zones[i].awaitingRetest;
      }
   }
}

//+------------------------------------------------------------------+
void BuildZones()
{
   SaveZoneTradesToPersist();
   ArrayResize(g_zones, 0);
   ClusterPivotsToZones(true);
   ClusterPivotsToZones(false);
   RestoreZoneTrades();
}

//+------------------------------------------------------------------+
double ZoneOverlapPercent(const int shift, const double zTop, const double zBottom)
{
   double zh = zTop - zBottom;
   if(zh <= 0.0) return 0.0;
   double barLo = iLow(_Symbol, SignalTimeframe, shift);
   double barHi = iHigh(_Symbol, SignalTimeframe, shift);
   double ovLo = MathMax(barLo, zBottom);
   double ovHi = MathMin(barHi, zTop);
   if(ovHi <= ovLo) return 0.0;
   return (ovHi - ovLo) / zh * 100.0;
}

//+------------------------------------------------------------------+
bool IsBullishEngulfing(const int shift)
{
   if(!UseEngulfingConfirm) return false;
   double o1 = iOpen(_Symbol, SignalTimeframe, shift);
   double c1 = iClose(_Symbol, SignalTimeframe, shift);
   double o2 = iOpen(_Symbol, SignalTimeframe, shift + 1);
   double c2 = iClose(_Symbol, SignalTimeframe, shift + 1);
   if(c1 <= o1) return false;
   double bodyLo2 = MathMin(o2, c2);
   double bodyHi2 = MathMax(o2, c2);
   return (o1 <= bodyLo2 && c1 >= bodyHi2);
}

//+------------------------------------------------------------------+
bool IsBearishEngulfing(const int shift)
{
   if(!UseEngulfingConfirm) return false;
   double o1 = iOpen(_Symbol, SignalTimeframe, shift);
   double c1 = iClose(_Symbol, SignalTimeframe, shift);
   double o2 = iOpen(_Symbol, SignalTimeframe, shift + 1);
   double c2 = iClose(_Symbol, SignalTimeframe, shift + 1);
   if(c1 >= o1) return false;
   double bodyLo2 = MathMin(o2, c2);
   double bodyHi2 = MathMax(o2, c2);
   return (o1 >= bodyHi2 && c1 <= bodyLo2);
}

//+------------------------------------------------------------------+
bool IsStrongBullBar(const int shift)
{
   if(!UseStrongBarConfirm) return false;
   double o = iOpen(_Symbol, SignalTimeframe, shift);
   double c = iClose(_Symbol, SignalTimeframe, shift);
   if(c <= o) return false;
   double pts = PriceToPoints(c - o);
   return (pts >= MinConfirmBodyPoints && pts <= MaxConfirmBodyPoints);
}

//+------------------------------------------------------------------+
bool IsStrongBearBar(const int shift)
{
   if(!UseStrongBarConfirm) return false;
   double o = iOpen(_Symbol, SignalTimeframe, shift);
   double c = iClose(_Symbol, SignalTimeframe, shift);
   if(c >= o) return false;
   double pts = PriceToPoints(o - c);
   return (pts >= MinConfirmBodyPoints && pts <= MaxConfirmBodyPoints);
}

//+------------------------------------------------------------------+
bool ConfirmationOK(const int shift, const bool forBuy, const bool strongBarOnly)
{
   if(strongBarOnly)
   {
      if(forBuy) return IsStrongBullBar(shift);
      return IsStrongBearBar(shift);
   }
   if(forBuy)
      return IsBullishEngulfing(shift) || IsStrongBullBar(shift);
   return IsBearishEngulfing(shift) || IsStrongBearBar(shift);
}

//+------------------------------------------------------------------+
bool GetEMAValues(const int shift, double &emaNow, double &emaPast)
{
   emaNow = 0.0;
   emaPast = 0.0;
   if(g_emaHandle == INVALID_HANDLE) return false;
   int need = shift + EMASlopeLookbackBars;
   double buf[];
   ArraySetAsSeries(buf, true);
   if(CopyBuffer(g_emaHandle, 0, shift, EMASlopeLookbackBars + 1, buf) < EMASlopeLookbackBars + 1)
      return false;
   emaNow = buf[0];
   emaPast = buf[EMASlopeLookbackBars];
   return true;
}

//+------------------------------------------------------------------+
double EMASlopeDegrees(const int shift)
{
   double e1 = 0.0, eN = 0.0;
   if(!GetEMAValues(shift, e1, eN))
      return 0.0;
   double dy = e1 - eN;
   double scale = MathMax(EMASlopeScalePoints, 1.0) * PointSize() * (double)MathMax(EMASlopeLookbackBars, 1);
   if(scale <= 0.0) return 0.0;
   return MathArctan(dy / scale) * 180.0 / M_PI;
}

//+------------------------------------------------------------------+
bool EMATrendAllowsBuy(const int shift)
{
   if(!UseEMAFilter) return true;
   double e1 = 0.0, eN = 0.0;
   if(!GetEMAValues(shift, e1, eN)) return false;
   double close = iClose(_Symbol, SignalTimeframe, shift);
   if(close < e1) return false;
   double deg = EMASlopeDegrees(shift);
   return (deg >= MinEMASlopeDegrees);
}

//+------------------------------------------------------------------+
bool EMATrendAllowsSell(const int shift)
{
   if(!UseEMAFilter) return true;
   double e1 = 0.0, eN = 0.0;
   if(!GetEMAValues(shift, e1, eN)) return false;
   double close = iClose(_Symbol, SignalTimeframe, shift);
   if(close > e1) return false;
   double deg = EMASlopeDegrees(shift);
   return (deg <= -MinEMASlopeDegrees);
}

//+------------------------------------------------------------------+
void UpdateZoneBreakAndFlip(const int shift)
{
   double close = iClose(_Symbol, SignalTimeframe, shift);
   for(int i = 0; i < ArraySize(g_zones); i++)
   {
      if(!g_zones[i].active) continue;
      if(g_zones[i].isFlipped) continue;

      if(!g_zones[i].isSupport && close > g_zones[i].top)
      {
         g_zones[i].isSupport = true;
         g_zones[i].isFlipped = true;
         g_zones[i].awaitingRetest = true;
         g_zones[i].tradesTaken = 0;
         Print("SRP Z", g_zones[i].id, " resistance broken — now SUPPORT, await retest");
      }
      else if(g_zones[i].isSupport && close < g_zones[i].bottom)
      {
         g_zones[i].isSupport = false;
         g_zones[i].isFlipped = true;
         g_zones[i].awaitingRetest = true;
         g_zones[i].tradesTaken = 0;
         Print("SRP Z", g_zones[i].id, " support broken — now RESISTANCE, await retest");
      }
   }
   SaveZoneTradesToPersist();
}

//+------------------------------------------------------------------+
bool TouchedZoneOK(const int shift, const SRZone &z)
{
   if(!UseZoneTouchFilter) return true;
   return ZoneOverlapPercent(shift, z.top, z.bottom) >= TouchZonePercent;
}

//+------------------------------------------------------------------+
bool SignalAtZone(const int shift, const SRZone &z, const bool forBuy)
{
   if(!TouchedZoneOK(shift, z)) return false;

   bool strongOnly = false;
   if(UseZoneFlipLogic && z.isFlipped && z.awaitingRetest)
      strongOnly = FlipRetestStrongOnly;

   if(!ConfirmationOK(shift, forBuy, strongOnly)) return false;
   if(forBuy && !EMATrendAllowsBuy(shift)) return false;
   if(!forBuy && !EMATrendAllowsSell(shift)) return false;

   double c = iClose(_Symbol, SignalTimeframe, shift);
   if(forBuy && c <= z.bottom) return false;
   if(!forBuy && c >= z.top) return false;
   return true;
}

//+------------------------------------------------------------------+
int CountOurOpenPositions()
{
   int c = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(!posInfo.SelectByIndex(i)) continue;
      if(posInfo.Symbol() != _Symbol || posInfo.Magic() != MagicNumber) continue;
      c++;
   }
   return c;
}

//+------------------------------------------------------------------+
void MarkZoneTrade(const int zoneIdx)
{
   if(zoneIdx < 0 || zoneIdx >= ArraySize(g_zones)) return;
   g_zones[zoneIdx].tradesTaken++;
   SaveZoneTradesToPersist();
}

//+------------------------------------------------------------------+
double CalcLotSize(const double slDistance)
{
   if(FixedLotSize > 0.0)
      return FixedLotSize;
   if(slDistance <= 0.0) return SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);

   double accountValue = UseEquityForRisk ? AccountInfoDouble(ACCOUNT_EQUITY) : AccountInfoDouble(ACCOUNT_BALANCE);
   double riskMoney = (RiskPercent > 0.0) ? accountValue * RiskPercent / 100.0 : RiskAmount;
   double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tickValue <= 0.0 || tickSize <= 0.0) return SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);

   double lot = riskMoney / (slDistance / tickSize * tickValue);
   double minLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   lot = MathFloor(lot / step) * step;
   return MathMax(minLot, MathMin(maxLot, lot));
}

//+------------------------------------------------------------------+
double FindNextPivotTP(const bool forBuy, const double entry)
{
   double best = 0.0;
   if(forBuy)
   {
      for(int i = 0; i < ArraySize(g_pivotHighs); i++)
      {
         double p = g_pivotHighs[i].price;
         if(p <= entry) continue;
         if(best == 0.0 || p < best)
            best = p;
      }
   }
   else
   {
      for(int i = 0; i < ArraySize(g_pivotLows); i++)
      {
         double p = g_pivotLows[i].price;
         if(p >= entry) continue;
         if(best == 0.0 || p > best)
            best = p;
      }
   }
   return best;
}

//+------------------------------------------------------------------+
double NormalizePrice(const double price)
{
   int dig = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   double tick = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tick <= 0.0) return NormalizeDouble(price, dig);
   return NormalizeDouble(MathRound(price / tick) * tick, dig);
}

//+------------------------------------------------------------------+
bool OpenTrade(const bool isBuy, const SRZone &z, const int zoneIdx, const int confirmShift)
{
   double entry = isBuy ? SymbolInfoDouble(_Symbol, SYMBOL_ASK) : SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double buf = PointsToPrice(SLBufferPoints);
   double sl = 0.0;

   if(StopLossMode == SL_ZONE)
   {
      if(isBuy)
         sl = NormalizePrice(z.bottom - buf);
      else
         sl = NormalizePrice(z.top + buf);
   }
   else
   {
      if(isBuy)
         sl = NormalizePrice(iLow(_Symbol, SignalTimeframe, confirmShift) - buf);
      else
         sl = NormalizePrice(iHigh(_Symbol, SignalTimeframe, confirmShift) + buf);
   }

   double risk = MathAbs(entry - sl);
   if(risk <= 0.0)
   {
      Print("Invalid SL distance");
      return false;
   }

   double tp = 0.0;
   if(TakeProfitMode == TP_NEXT_PIVOT)
   {
      tp = FindNextPivotTP(isBuy, entry);
      if(tp <= 0.0 && PivotTPFallbackRRR)
      {
         if(isBuy) tp = NormalizePrice(entry + risk * RiskRewardRatio);
         else tp = NormalizePrice(entry - risk * RiskRewardRatio);
      }
      else if(tp > 0.0)
         tp = NormalizePrice(tp);
   }
   else
   {
      if(isBuy) tp = NormalizePrice(entry + risk * RiskRewardRatio);
      else tp = NormalizePrice(entry - risk * RiskRewardRatio);
   }

   if(tp <= 0.0)
   {
      Print("No valid TP");
      return false;
   }
   if(isBuy && (tp <= entry || sl >= entry))
   {
      Print("Invalid buy SL/TP vs entry");
      return false;
   }
   if(!isBuy && (tp >= entry || sl <= entry))
   {
      Print("Invalid sell SL/TP vs entry");
      return false;
   }

   double lot = CalcLotSize(risk);
   string cmt = StringFormat("SRP Z%d %s", z.id, isBuy ? "B" : "S");

   bool ok = false;
   if(isBuy)
      ok = trade.Buy(lot, _Symbol, entry, sl, tp, cmt);
   else
      ok = trade.Sell(lot, _Symbol, entry, sl, tp, cmt);

   if(ok)
   {
      MarkZoneTrade(zoneIdx);
      if(zoneIdx >= 0 && zoneIdx < ArraySize(g_zones) && g_zones[zoneIdx].awaitingRetest
         && g_zones[zoneIdx].tradesTaken >= MaxTradesPerZone)
         g_zones[zoneIdx].awaitingRetest = false;
      SaveZoneTradesToPersist();
      Print("SRP ", (isBuy ? "BUY" : "SELL"), " Z", z.id,
            (z.isFlipped ? " [flip retest]" : ""), " entry=", entry, " SL=", sl, " TP=", tp);
   }
   else
      Print("SRP order failed: ", trade.ResultRetcodeDescription());

   return ok;
}

//+------------------------------------------------------------------+
void CheckEntriesOnClosedBar()
{
   const int shift = 1;
   datetime barTime = iTime(_Symbol, SignalTimeframe, shift);
   if(barTime == g_lastEntryBarTime)
      return;
   g_lastEntryBarTime = barTime;

   int openNow = CountOurOpenPositions();

   for(int zi = 0; zi < ArraySize(g_zones); zi++)
   {
      if(openNow >= MaxOpenTrades) break;
      if(!g_zones[zi].active) continue;
      if(g_zones[zi].tradesTaken >= MaxTradesPerZone) continue;

      if(UseZoneFlipLogic && g_zones[zi].isFlipped && !g_zones[zi].awaitingRetest)
         continue;

      if(!UseZoneFlipLogic && g_zones[zi].isFlipped)
         continue;

      if(g_zones[zi].isSupport)
      {
         if(!SignalAtZone(shift, g_zones[zi], true)) continue;
         if(OpenTrade(true, g_zones[zi], zi, shift))
         {
            openNow++;
            if(openNow >= MaxOpenTrades) break;
         }
      }
      else
      {
         if(!SignalAtZone(shift, g_zones[zi], false)) continue;
         if(OpenTrade(false, g_zones[zi], zi, shift))
         {
            openNow++;
            if(openNow >= MaxOpenTrades) break;
         }
      }
   }
}

//+------------------------------------------------------------------+
void DrawZoneRectangles()
{
   ObjectsDeleteAll(0, g_objPrefix);
   datetime t2 = iTime(_Symbol, SignalTimeframe, 0);
   datetime t1 = iTime(_Symbol, SignalTimeframe, MathMin(ZoneDrawBarsBack, iBars(_Symbol, SignalTimeframe) - 1));

   for(int i = 0; i < ArraySize(g_zones); i++)
   {
      string name = g_objPrefix + IntegerToString(g_zones[i].id);
      ObjectCreate(0, name, OBJ_RECTANGLE, 0, t1, g_zones[i].top, t2, g_zones[i].bottom);
      color clr = g_zones[i].isSupport ? SupportZoneColor : ResistanceZoneColor;
      if(g_zones[i].isFlipped)
         clr = g_zones[i].isSupport ? FlippedSupportColor : FlippedResistanceColor;
      ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
      ObjectSetInteger(0, name, OBJPROP_FILL, true);
      ObjectSetInteger(0, name, OBJPROP_BACK, true);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   }
}

//+------------------------------------------------------------------+
