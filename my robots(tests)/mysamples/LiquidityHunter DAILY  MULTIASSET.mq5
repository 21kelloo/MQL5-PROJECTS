//+------------------------------------------------------------------+
//|                              LiquidityHunter_Portfolio_v6.mq5     |
//|         Weekly-accumulation breakout - now runs on UP TO 3        |
//|         independent assets from one EA (per Elyse's request).     |
//+------------------------------------------------------------------+
#property copyright "Liquidity Hunter series"
#property link      "https://www.mql5.com"
#property version   "6.00"
#property description "V6: converted to a 3-asset portfolio. Each asset has its own"
#property description "Enable flag, symbol, and Stop Loss points; Take Profit points"
#property description "are DERIVED per-asset from a single SHARED risk:reward ratio,"
#property description "so 'same RRR' is literally enforced while each asset still gets"
#property description "its own SL/TP point values appropriate to its own price scale."
#property description "Risk sizing and spread protection are shared across all three."
//+------------------------------------------------------------------+
//| V6 CHANGES (see chat for full reasoning) - default set file       |
//| values loaded from Elyse's uploaded .set, applied to Asset 1:      |
//|                                                                    |
//|  1. THREE ASSET SLOTS. Each has: Enable (true/false), Symbol,      |
//|     and its own InpAssetN_StopLossPips (own point value - price    |
//|     scale differs hugely between e.g. gold and an FX pair, so      |
//|     this MUST be per-asset, not shared).                           |
//|                                                                    |
//|  2. SHARED "same RRR": ONE InpRRR input (default 3.0, matching     |
//|     the set file's TakeProfitPips/StopLossPips = 3000/1000).       |
//|     Each asset's Take Profit points = its own SL points x InpRRR - |
//|     this is what makes "same risk:reward ratio across assets"      |
//|     literally true, while every asset still ends up with its own   |
//|     TP point value (since it's SL_thatAsset x sharedRRR, not a     |
//|     single shared TP number). If SL_Mode/TP_Mode = SLTP_ATR,       |
//|     InpRRR is only used as informational logging (ATR distance    |
//|     drives both sides independently in that mode, same as V5).     |
//|                                                                    |
//|  3. NEW: shared spread protection. InpMaxSpreadPoints (0 = off)    |
//|     blocks NEW pending-order placement for an asset whenever its   |
//|     current spread exceeds this, in points. Applied identically    |
//|     to all three assets (this EA had NO spread filter before -     |
//|     new addition, not a preserved behavior).                       |
//|                                                                    |
//|  4. Risk sizing (RiskPercent/UseEquityForRisk/RiskAmount), SL/TP    |
//|     mode + ATR settings, trailing, regime filter, day-of-week      |
//|     filter, GMT session filter, Friday cleanup, and visualization  |
//|     colors are all SHARED across every enabled asset (one set of   |
//|     settings applied identically to each), per "same risk...       |
//|     and spread protection" - only SL points (and the derived TP)   |
//|     differ per asset.                                              |
//|                                                                    |
//|  5. Daily/Weekly drawdown limits are now PORTFOLIO-WIDE (summed    |
//|     realized P&L across all three assets' magic numbers), not      |
//|     per-asset - matches how the Portfolio_EA's own guards work:    |
//|     one bad asset can lock out new entries for all three for the   |
//|     rest of the day/week.                                          |
//|                                                                    |
//|  6. MaxOpenPositions is now a REAL portfolio-wide cap (summed       |
//|     open positions across all three assets) - in V5 this input     |
//|     existed but was never actually checked anywhere; now it does   |
//|     something.                                                     |
//|                                                                    |
//|  7. Each asset gets its own magic number: MagicNumber, +1, +2 (for  |
//|     Asset 1/2/3 respectively) so positions/orders stay clearly      |
//|     attributable per asset in the terminal, while still all         |
//|     counting toward the shared portfolio guards above.              |
//|                                                                    |
//|  Every other mechanic (Mon=last-Friday H/L, Tue-Fri=prior-day H/L,  |
//|  pendings held to week-end, regime-based trail/fixed SL pairing,    |
//|  ATR SL/TP option, ATR trailing on last-closed bar) is UNCHANGED    |
//|  from V5 - just now runs per-asset instead of on one fixed symbol. |
//+------------------------------------------------------------------+

#include <Trade\Trade.mqh>
#include <Trade\PositionInfo.mqh>
#include <Trade\OrderInfo.mqh>

enum ENUM_TRAIL_MODE { TRAIL_POINTS = 0, TRAIL_ATR = 1 };
enum ENUM_TRAIL_START_MODE { TRAIL_START_BY_R = 0, TRAIL_START_BY_POINTS = 1 };
enum ENUM_MARKET_REGIME { REGIME_CHOP = 0, REGIME_UP = 1, REGIME_DOWN = 2 };
enum ENUM_SLTP_MODE { SLTP_FIXED_POINTS = 0, SLTP_ATR = 1 };

//====================================================================
//  SHARED INPUTS (apply identically to every enabled asset)
//====================================================================
input group "=== Shared Risk Sizing ==="
input int    MagicNumber = 123457;          // Base magic (Asset1=this, Asset2=+1, Asset3=+2)
input double RiskPercent = 0.0;             // Risk % per trade (0 = use fixed RiskAmount)
input bool   UseEquityForRisk = false;      // Use equity for % risk (false = balance)
input double RiskAmount = 1000.0;           // Fixed risk per trade when RiskPercent=0
input int    PipMultiplier = 1;             // 1 = points x POINT; 10 = typical 5-digit FX "pips"
input int    MaxOpenPositions = 4;          // PORTFOLIO-WIDE cap - total open positions, all assets combined

input group "=== Shared Risk:Reward (drives each asset's own TP from its own SL) ==="
input double InpRRR = 3.0;                  // Take Profit = SL points (per asset) x this ratio

input group "=== Shared Spread Protection (NEW in v6) ==="
input int    InpMaxSpreadPoints = 0;        // Block new pendings if spread > this (points, 0 = off)

input group "=== Shared [V5] ATR-based SL / TP ==="
input ENUM_SLTP_MODE SL_Mode        = SLTP_FIXED_POINTS;
input ENUM_SLTP_MODE TP_Mode        = SLTP_FIXED_POINTS;
input int             SLTP_ATR_Period = 14;
input ENUM_TIMEFRAMES SLTP_ATR_TF     = PERIOD_D1;
input double          SL_ATR_Mult   = 2.0;
input double          TP_ATR_Mult   = 3.0;

input group "=== Shared Trading Days ==="
input bool TradeMonday = true;
input bool TradeTuesday = true;
input bool TradeWednesday = true;
input bool TradeThursday = true;
input bool TradeFriday = true;
input bool TradeSaturday = false;
input bool TradeSunday = false;

input group "=== Shared GMT Session Filter (pending placement only) ==="
input bool UseGMTSessionFilter = false;
input int  GMTSessionStartHour = 7;
input int  GMTSessionStartMinute = 0;
input int  GMTSessionEndHour = 17;
input int  GMTSessionEndMinute = 0;

input group "=== Shared Week Behavior ==="
input bool   CancelPendingFridayWindow = true;
input int    FridayCleanupStartHour = 18;
input int    FridayCleanupEndHour = 19;
input bool   AlsoCleanupMondayBeforePlace = true;

input group "=== Shared Trailing Stop ==="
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

input group "=== Shared Regime Exit Filter ==="
input bool   Use_Regime_Exits = true;
input ENUM_TIMEFRAMES Regime_TF = PERIOD_H1;
input int    Regime_EMA_Fast = 20;
input int    Regime_EMA_Slow = 50;
input int    Regime_RSI_Period = 14;
input double Regime_RSI_NeutralLow = 45.0;
input double Regime_RSI_NeutralHigh = 55.0;
input int    Regime_MinEMASepPoints = 50;
input bool   Regime_UseADX = true;
input int    Regime_ADX_Period = 14;
input double Regime_ADX_ChopMax = 22.0;

input group "=== Shared Portfolio Drawdown (summed across all assets) ==="
input double DailyDrawdownLimit = 2000.0;
input double WeeklyDrawdownLimit = 4000.0;
input int MinPositionHoldTime = 120;

input group "=== Shared Visualization ==="
input bool   ShowHighLowLines = true;
input color PreviousDayHighColor = clrRed;
input color PreviousDayLowColor = clrBlue;
input color StopLevelColor = clrGray;
input color TakeProfitColor = clrSkyBlue;
input int LineWidth = 2;

//====================================================================
//  PER-ASSET INPUTS
//====================================================================
input group "------------  ASSET 1  ------------"
input bool   InpAsset1_Enable       = true;       // Trade this asset? true/false
input string InpAsset1_Symbol       = "XAUUSD";   // Symbol (check your broker's exact name/suffix)
input double InpAsset1_StopLossPips = 1000.0;     // This asset's OWN SL, in points x PipMultiplier

input group "------------  ASSET 2  ------------"
input bool   InpAsset2_Enable       = false;      // Trade this asset? true/false
input string InpAsset2_Symbol       = "";         // Symbol - fill in before enabling
input double InpAsset2_StopLossPips = 1000.0;     // This asset's OWN SL - adjust for its price scale

input group "------------  ASSET 3  ------------"
input bool   InpAsset3_Enable       = false;      // Trade this asset? true/false
input string InpAsset3_Symbol       = "";         // Symbol - fill in before enabling
input double InpAsset3_StopLossPips = 1000.0;     // This asset's OWN SL - adjust for its price scale

//====================================================================
//  PORTFOLIO-WIDE STATE (shared drawdown + position cap)
//====================================================================
double   g_portfolioDailyPnL   = 0.0;
double   g_portfolioWeeklyPnL  = 0.0;
datetime g_portfolioDailyReset = 0;
datetime g_portfolioWeeklyReset= 0;

int MagicLo() { return MagicNumber; }
int MagicHi() { return MagicNumber + 2; }
bool IsOurMagic(long magic) { return (magic >= MagicLo() && magic <= MagicHi()); }

int PortfolioOpenPositions()
{
   int c = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(IsOurMagic(PositionGetInteger(POSITION_MAGIC))) c++;
   }
   return c;
}
bool PortfolioCanPlaceMore() { return (MaxOpenPositions <= 0) || (PortfolioOpenPositions() < MaxOpenPositions); }

void PortfolioResetIfNewPeriod()
{
   MqlDateTime dt; TimeToStruct(TimeCurrent(), dt);
   datetime today = StringToTime(StringFormat("%04d.%02d.%02d", dt.year, dt.mon, dt.day));
   if(today != g_portfolioDailyReset)
   {
      g_portfolioDailyReset = today;
      g_portfolioDailyPnL = 0.0;
   }
   int daysToMonday = (dt.day_of_week == 0) ? 6 : dt.day_of_week - 1;
   datetime monday = today - daysToMonday * 86400;
   if(monday != g_portfolioWeeklyReset)
   {
      g_portfolioWeeklyReset = monday;
      g_portfolioWeeklyPnL = 0.0;
   }
}
bool PortfolioDrawdownOk()
{
   if(g_portfolioDailyPnL <= -DailyDrawdownLimit) return false;
   if(g_portfolioWeeklyPnL <= -WeeklyDrawdownLimit) return false;
   return true;
}

//====================================================================
//  PER-ASSET CLASS - one instance per symbol slot
//====================================================================
class CLiquidityHunterAsset
{
private:
   string   m_symbol;
   bool     m_enabled;
   long     m_magic;
   double   m_slPips;          // this asset's own SL points

   CTrade        m_trade;
   CPositionInfo m_positionInfo;
   COrderInfo    m_orderInfo;

   datetime m_lastTradeDate;
   datetime m_lastPlaceRetryTime;
   bool     m_ordersPlacedToday;

   double   m_refDayHigh, m_refDayLow;
   double   m_weekDayHigh[5], m_weekDayLow[5];
   bool     m_weekDayValid[5];
   datetime m_weekAnchorMonday;

   bool     m_isFridayCleanupPeriod;
   datetime m_lastFridayCleanupAttempt;
   int      m_fridayCleanupAttempts;

   int      m_atrHandle, m_sltpAtrHandle;
   int      m_hRegEMAFast, m_hRegEMASlow, m_hRegRSI, m_hRegADX;

   string   m_highLineName, m_lowLineName, m_stopLineName, m_tpLineName;

public:
   //-----------------------------------------------------------------
   bool Init(string symbol, bool enabled, long magic, double slPips)
   {
      m_symbol = symbol; m_enabled = enabled; m_magic = magic; m_slPips = slPips;
      m_lastTradeDate = 0; m_lastPlaceRetryTime = 0; m_ordersPlacedToday = false;
      m_refDayHigh = 0; m_refDayLow = 0; m_weekAnchorMonday = 0;
      ClearWeekDayRecord();
      m_isFridayCleanupPeriod = false; m_lastFridayCleanupAttempt = 0; m_fridayCleanupAttempts = 0;
      m_atrHandle = INVALID_HANDLE; m_sltpAtrHandle = INVALID_HANDLE;
      m_hRegEMAFast = INVALID_HANDLE; m_hRegEMASlow = INVALID_HANDLE;
      m_hRegRSI = INVALID_HANDLE; m_hRegADX = INVALID_HANDLE;

      if(!m_enabled) return true;
      if(StringLen(m_symbol) < 1)
      {
         Print("LH-Portfolio: asset enabled but symbol is blank - disabling this slot");
         m_enabled = false;
         return true;
      }
      if(!SymbolSelect(m_symbol, true))
      {
         Print("LH-Portfolio ERROR: symbol not found: ", m_symbol, " - check exact broker name/suffix");
         return false;
      }

      m_trade.SetExpertMagicNumber((ulong)m_magic);
      m_trade.SetDeviationInPoints(10);
      m_trade.SetTypeFilling(ORDER_FILLING_FOK);

      m_highLineName = "LHP6_" + m_symbol + "_RefHigh";
      m_lowLineName  = "LHP6_" + m_symbol + "_RefLow";
      m_stopLineName = "LHP6_" + m_symbol + "_Stop";
      m_tpLineName   = "LHP6_" + m_symbol + "_TP";
      CreateChartObjects();

      if(Use_Regime_Exits)
      {
         m_hRegEMAFast = iMA(m_symbol, Regime_TF, Regime_EMA_Fast, 0, MODE_EMA, PRICE_CLOSE);
         m_hRegEMASlow = iMA(m_symbol, Regime_TF, Regime_EMA_Slow, 0, MODE_EMA, PRICE_CLOSE);
         m_hRegRSI     = iRSI(m_symbol, Regime_TF, Regime_RSI_Period, PRICE_CLOSE);
         if(Regime_UseADX) m_hRegADX = iADX(m_symbol, Regime_TF, Regime_ADX_Period);
         if(m_hRegEMAFast == INVALID_HANDLE || m_hRegEMASlow == INVALID_HANDLE || m_hRegRSI == INVALID_HANDLE)
         {
            Print("LH-Portfolio ERROR [", m_symbol, "]: regime indicator init failed");
            return false;
         }
         if(Regime_UseADX && m_hRegADX == INVALID_HANDLE)
            Print("LH-Portfolio WARNING [", m_symbol, "]: ADX init failed - chop filter disabled for this asset");
      }
      if((Use_Trailing || Use_Regime_Exits) && Trail_Mode == TRAIL_ATR)
      {
         m_atrHandle = iATR(m_symbol, Trail_ATR_TF, Trail_ATR_Period);
         if(m_atrHandle == INVALID_HANDLE)
            Print("LH-Portfolio WARNING [", m_symbol, "]: trailing ATR init failed");
      }
      if(SL_Mode == SLTP_ATR || TP_Mode == SLTP_ATR)
      {
         m_sltpAtrHandle = iATR(m_symbol, SLTP_ATR_TF, SLTP_ATR_Period);
         if(m_sltpAtrHandle == INVALID_HANDLE)
         {
            Print("LH-Portfolio ERROR [", m_symbol, "]: SL/TP ATR init failed");
            return false;
         }
      }

      double slDist = m_slPips * SymbolInfoDouble(m_symbol, SYMBOL_POINT) * MathMax(PipMultiplier, 1);
      PrintFormat("LH-Portfolio [%s] ready | magic=%d | SL=%.1f pts -> TP=%.1f pts (RRR=%.2f) | SL price dist=%.5f",
                  m_symbol, m_magic, m_slPips, m_slPips * InpRRR, InpRRR, slDist);
      return true;
   }

   void Deinit()
   {
      if(!m_enabled) return;
      if(m_atrHandle != INVALID_HANDLE) IndicatorRelease(m_atrHandle);
      if(m_sltpAtrHandle != INVALID_HANDLE) IndicatorRelease(m_sltpAtrHandle);
      ReleaseRegimeIndicators();
      CancelAllOurPendingOrders();
      DeleteChartObjects();
   }

   bool Enabled() { return m_enabled; }
   string Symbol() { return m_symbol; }

   //-----------------------------------------------------------------
   void Process()
   {
      if(!m_enabled) return;
      if(!CanTradeToday()) return;

      MaybeFridayWeekEndCleanup();
      if(IsNewDay()) OnNewTradingDay();

      if(!m_ordersPlacedToday && m_lastTradeDate > 0 && (TimeCurrent() - m_lastPlaceRetryTime) >= 60)
      {
         MqlDateTime dt; TimeToStruct(TimeCurrent(), dt);
         datetime today = StringToTime(StringFormat("%04d.%02d.%02d", dt.year, dt.mon, dt.day));
         bool sameDay = (today == m_lastTradeDate);
         bool notCleanup = !InFridayCleanupWindow(dt);
         if(sameDay && notCleanup && CanPlaceOrders() && IsWithinGMTSession() && SpreadOk() && PortfolioCanPlaceMore())
         {
            m_lastPlaceRetryTime = TimeCurrent();
            TryPlaceOrdersForCurrentDay();
         }
      }
      ManageTrailingStops();
      UpdateChartObjects();
   }

   //-----------------------------------------------------------------
   //  Regime
   //-----------------------------------------------------------------
   void ReleaseRegimeIndicators()
   {
      if(m_hRegEMAFast != INVALID_HANDLE) { IndicatorRelease(m_hRegEMAFast); m_hRegEMAFast = INVALID_HANDLE; }
      if(m_hRegEMASlow != INVALID_HANDLE) { IndicatorRelease(m_hRegEMASlow); m_hRegEMASlow = INVALID_HANDLE; }
      if(m_hRegRSI     != INVALID_HANDLE) { IndicatorRelease(m_hRegRSI);     m_hRegRSI     = INVALID_HANDLE; }
      if(m_hRegADX     != INVALID_HANDLE) { IndicatorRelease(m_hRegADX);     m_hRegADX     = INVALID_HANDLE; }
   }
   ENUM_MARKET_REGIME GetMarketRegime()
   {
      if(!Use_Regime_Exits) return REGIME_CHOP;
      if(m_hRegEMAFast == INVALID_HANDLE || m_hRegEMASlow == INVALID_HANDLE || m_hRegRSI == INVALID_HANDLE)
         return REGIME_CHOP;
      double emaF[1], emaS[1], rsi[1];
      if(CopyBuffer(m_hRegEMAFast, 0, 1, 1, emaF) != 1) return REGIME_CHOP;
      if(CopyBuffer(m_hRegEMASlow, 0, 1, 1, emaS) != 1) return REGIME_CHOP;
      if(CopyBuffer(m_hRegRSI, 0, 1, 1, rsi) != 1) return REGIME_CHOP;
      if(Regime_UseADX && m_hRegADX != INVALID_HANDLE)
      {
         double adxMain[1];
         if(CopyBuffer(m_hRegADX, 0, 1, 1, adxMain) == 1)
            if(adxMain[0] < Regime_ADX_ChopMax) return REGIME_CHOP;
      }
      if(rsi[0] >= Regime_RSI_NeutralLow && rsi[0] <= Regime_RSI_NeutralHigh) return REGIME_CHOP;
      double point = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
      if(point <= 0.0) return REGIME_CHOP;
      double sepPts = MathAbs(emaF[0] - emaS[0]) / point;
      if(sepPts < (double)Regime_MinEMASepPoints) return REGIME_CHOP;
      if(emaF[0] > emaS[0]) return REGIME_UP;
      if(emaF[0] < emaS[0]) return REGIME_DOWN;
      return REGIME_CHOP;
   }
   bool PositionShouldApplyTrailing(CPositionInfo &pos)
   {
      if(!Use_Regime_Exits) return Use_Trailing;
      string c = pos.Comment();
      int len = StringLen(c);
      if(len < 1) return false;
      return ((ushort)StringGetCharacter(c, len - 1) == (ushort)'T');
   }

   //-----------------------------------------------------------------
   //  Helpers
   //-----------------------------------------------------------------
   double NormalizeToTick(const double price)
   {
      double tick = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_SIZE);
      int dig = (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS);
      if(tick <= 0.0) return NormalizeDouble(price, dig);
      return NormalizeDouble(MathRound(price / tick) * tick, dig);
   }
   int ClampHour(const int h) { return (h < 0) ? 0 : ((h > 23) ? 23 : h); }
   int ClampMinute(const int m) { return (m < 0) ? 0 : ((m > 59) ? 59 : m); }
   int GMTSessionStartMinutes() { return ClampHour(GMTSessionStartHour) * 60 + ClampMinute(GMTSessionStartMinute); }
   int GMTSessionEndMinutes()   { return ClampHour(GMTSessionEndHour) * 60 + ClampMinute(GMTSessionEndMinute); }
   bool IsWithinGMTSession()
   {
      if(!UseGMTSessionFilter) return true;
      MqlDateTime gmt; TimeToStruct(TimeGMT(), gmt);
      int nowMins = gmt.hour * 60 + gmt.min;
      int startMins = GMTSessionStartMinutes(), endMins = GMTSessionEndMinutes();
      if(startMins == endMins) return true;
      if(startMins < endMins) return (nowMins >= startMins && nowMins < endMins);
      return (nowMins >= startMins || nowMins < endMins);
   }
   // [v6 NEW] shared spread protection, applied per-asset using that asset's own spread
   bool SpreadOk()
   {
      if(InpMaxSpreadPoints <= 0) return true;
      double pt = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
      if(pt <= 0) return true;
      double sp = (SymbolInfoDouble(m_symbol, SYMBOL_ASK) - SymbolInfoDouble(m_symbol, SYMBOL_BID)) / pt;
      return (sp <= InpMaxSpreadPoints);
   }
   bool InFridayCleanupWindow(const MqlDateTime &dt)
   {
      if(dt.day_of_week != 5) return false;
      return (dt.hour >= FridayCleanupStartHour && dt.hour < FridayCleanupEndHour);
   }
   int CountOurPendingOrders()
   {
      int c = 0;
      for(int i = 0; i < OrdersTotal(); i++)
      {
         if(!m_orderInfo.SelectByIndex(i)) continue;
         if(m_orderInfo.Symbol() != m_symbol || m_orderInfo.Magic() != m_magic) continue;
         c++;
      }
      return c;
   }
   void MaybeFridayWeekEndCleanup()
   {
      if(!CancelPendingFridayWindow) return;
      MqlDateTime dt; TimeToStruct(TimeCurrent(), dt);
      if(!InFridayCleanupWindow(dt))
      {
         if(m_isFridayCleanupPeriod) { m_isFridayCleanupPeriod = false; m_fridayCleanupAttempts = 0; }
         return;
      }
      if(CountOurPendingOrders() == 0) return;
      m_isFridayCleanupPeriod = true;
      if(TimeCurrent() - m_lastFridayCleanupAttempt < 5) return;
      m_lastFridayCleanupAttempt = TimeCurrent();
      m_fridayCleanupAttempts++;
      Print("LH-Portfolio [", m_symbol, "] Friday week-end cleanup - attempt ", m_fridayCleanupAttempts);
      CancelAllOurPendingOrders();
   }
   bool IsNewDay()
   {
      MqlDateTime ct; TimeToStruct(TimeCurrent(), ct);
      datetime cd = StringToTime(StringFormat("%04d.%02d.%02d", ct.year, ct.mon, ct.day));
      return (cd != m_lastTradeDate);
   }
   void OnNewTradingDay()
   {
      Print("LH-Portfolio [", m_symbol, "] new trading day");
      m_lastPlaceRetryTime = 0; m_ordersPlacedToday = false;
      EnsureWeekRecord();
      MqlDateTime dt; TimeToStruct(TimeCurrent(), dt);
      int dow = dt.day_of_week;
      if(dow == 1 && AlsoCleanupMondayBeforePlace)
      {
         Print("LH-Portfolio [", m_symbol, "] Monday: clearing orphan pendings");
         CancelAllOurPendingOrders();
      }
      if(dow == 1)
      {
         if(!GetLastFridayHighLow(m_refDayHigh, m_refDayLow))
         {
            m_refDayHigh = iHigh(m_symbol, PERIOD_D1, 1);
            m_refDayLow  = iLow(m_symbol, PERIOD_D1, 1);
         }
      }
      else if(dow >= 2 && dow <= 5)
      {
         m_refDayHigh = iHigh(m_symbol, PERIOD_D1, 1);
         m_refDayLow  = iLow(m_symbol, PERIOD_D1, 1);
      }
      else
      {
         m_lastTradeDate = StringToTime(StringFormat("%04d.%02d.%02d", dt.year, dt.mon, dt.day));
         return;
      }
      RecordYesterdayIntoWeekSlots();
      m_lastTradeDate = StringToTime(StringFormat("%04d.%02d.%02d", dt.year, dt.mon, dt.day));
      TryPlaceOrdersForCurrentDay();
   }
   datetime MondayDateOfWeek(const MqlDateTime &dt)
   {
      int dow = dt.day_of_week;
      int daysFromMonday = (dow == 0) ? 6 : (dow - 1);
      datetime t = StringToTime(StringFormat("%04d.%02d.%02d", dt.year, dt.mon, dt.day));
      return t - daysFromMonday * 86400;
   }
   void EnsureWeekRecord()
   {
      MqlDateTime dt; TimeToStruct(TimeCurrent(), dt);
      datetime mon = MondayDateOfWeek(dt);
      if(m_weekAnchorMonday != mon) { ClearWeekDayRecord(); m_weekAnchorMonday = mon; }
   }
   void ClearWeekDayRecord()
   {
      for(int i = 0; i < 5; i++) { m_weekDayHigh[i] = 0; m_weekDayLow[i] = 0; m_weekDayValid[i] = false; }
   }
   void RecordYesterdayIntoWeekSlots()
   {
      double h = iHigh(m_symbol, PERIOD_D1, 1);
      double l = iLow(m_symbol, PERIOD_D1, 1);
      datetime barTime = iTime(m_symbol, PERIOD_D1, 1);
      MqlDateTime barDt; TimeToStruct(barTime, barDt);
      int dowBar = barDt.day_of_week;
      if(dowBar < 1 || dowBar > 5) return;
      int idx = dowBar - 1;
      m_weekDayHigh[idx] = h; m_weekDayLow[idx] = l; m_weekDayValid[idx] = true;
   }
   bool GetLastFridayHighLow(double &high, double &low)
   {
      int bars = iBars(m_symbol, PERIOD_D1);
      int maxScan = (int)MathMin(bars - 1, 40);
      for(int i = 1; i <= maxScan; i++)
      {
         datetime t = iTime(m_symbol, PERIOD_D1, i);
         MqlDateTime dt; TimeToStruct(t, dt);
         if(dt.day_of_week == 5)
         {
            high = iHigh(m_symbol, PERIOD_D1, i);
            low  = iLow(m_symbol, PERIOD_D1, i);
            return true;
         }
      }
      return false;
   }
   void TryPlaceOrdersForCurrentDay()
   {
      if(m_ordersPlacedToday) return;
      if(!CanPlaceOrders()) return;
      if(!IsWithinGMTSession()) return;
      if(!SpreadOk()) { Print("LH-Portfolio [", m_symbol, "] spread too wide - skipping placement this attempt"); return; }
      if(!PortfolioCanPlaceMore()) { Print("LH-Portfolio [", m_symbol, "] portfolio MaxOpenPositions reached - skipping"); return; }
      MqlDateTime dt; TimeToStruct(TimeCurrent(), dt);
      int dow = dt.day_of_week;
      if(dow < 1 || dow > 5) return;
      string tag = StringFormat("%d-%02d-%02d", dt.year, dt.mon, dt.day);
      if(PlacePendingPairForLevels(m_refDayHigh, m_refDayLow, tag))
      {
         m_ordersPlacedToday = true;
         m_lastPlaceRetryTime = TimeCurrent();
      }
   }
   double GetSLTPAtrValue()
   {
      if(m_sltpAtrHandle == INVALID_HANDLE) return 0.0;
      double buf[1];
      if(CopyBuffer(m_sltpAtrHandle, 0, 1, 1, buf) != 1) return 0.0;
      return buf[0];
   }
   bool PriceNearExistingPending(const double price, const bool isBuyStop)
   {
      double point = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
      double tol = 10 * point;
      for(int i = 0; i < OrdersTotal(); i++)
      {
         if(!m_orderInfo.SelectByIndex(i)) continue;
         if(m_orderInfo.Symbol() != m_symbol || m_orderInfo.Magic() != m_magic) continue;
         ENUM_ORDER_TYPE ot = (ENUM_ORDER_TYPE)m_orderInfo.OrderType();
         if(isBuyStop && ot != ORDER_TYPE_BUY_STOP) continue;
         if(!isBuyStop && ot != ORDER_TYPE_SELL_STOP) continue;
         if(MathAbs(m_orderInfo.PriceOpen() - price) <= tol) return true;
      }
      return false;
   }

   //-----------------------------------------------------------------
   bool PlacePendingPairForLevels(const double refHigh, const double refLow, const string &dayTag)
   {
      double ask = SymbolInfoDouble(m_symbol, SYMBOL_ASK);
      double bid = SymbolInfoDouble(m_symbol, SYMBOL_BID);
      double point = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
      double mult = (PipMultiplier > 0) ? (double)PipMultiplier : 1.0;

      // [v6] TP derived per-asset from THIS asset's own SL x the SHARED RRR
      double fixedTpPips = m_slPips * InpRRR;

      double stopLossPrice, tpDistance;
      if(SL_Mode == SLTP_ATR)
      {
         double atrVal = GetSLTPAtrValue();
         stopLossPrice = (atrVal > 0.0) ? atrVal * SL_ATR_Mult : m_slPips * point * mult;
         if(atrVal <= 0.0) Print("LH-Portfolio [", m_symbol, "] WARNING: SL ATR unavailable - fell back to fixed SL points");
      }
      else
         stopLossPrice = m_slPips * point * mult;

      if(TP_Mode == SLTP_ATR)
      {
         double atrVal = GetSLTPAtrValue();
         tpDistance = (atrVal > 0.0) ? atrVal * TP_ATR_Mult : fixedTpPips * point * mult;
         if(atrVal <= 0.0) Print("LH-Portfolio [", m_symbol, "] WARNING: TP ATR unavailable - fell back to fixed TP points");
      }
      else
         tpDistance = fixedTpPips * point * mult;

      bool trailBuy = false, trailSell = false;
      if(!Use_Regime_Exits)
         trailBuy = trailSell = Use_Trailing;
      else
      {
         ENUM_MARKET_REGIME regime = GetMarketRegime();
         if(regime == REGIME_CHOP) { trailBuy = true; trailSell = true; }
         else if(regime == REGIME_UP) { trailBuy = true; trailSell = false; }
         else { trailBuy = false; trailSell = true; }
         Print("LH-Portfolio [", m_symbol, "] regime=", (regime == REGIME_CHOP ? "CHOP" : (regime == REGIME_UP ? "UP" : "DOWN")),
               " | Buy: ", (trailBuy ? "trail" : "fixed"), " | Sell: ", (trailSell ? "trail" : "fixed"));
      }

      double lotSize = CalculateLotSize(stopLossPrice);
      if(lotSize <= 0) lotSize = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN);

      bool any = false;
      string cmtBase = "LHP6 " + dayTag;
      int dg = (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS);
      long stopsLevel = SymbolInfoInteger(m_symbol, SYMBOL_TRADE_STOPS_LEVEL);
      double minDist = (double)MathMax(stopsLevel, 1) * point;

      if(ask < refHigh)
      {
         double buyStopPrice = NormalizeDouble(refHigh + 10 * point, dg);
         if(!PriceNearExistingPending(buyStopPrice, true))
         {
            double buySL = NormalizeToTick(buyStopPrice - stopLossPrice);
            double buyTP = (fixedTpPips > 0.0 || TP_Mode == SLTP_ATR) ? NormalizeToTick(buyStopPrice + tpDistance) : 0.0;
            if(buyTP > 0.0 && (buyTP - buyStopPrice) < minDist)
               Print("LH-Portfolio [", m_symbol, "] WARNING: Buy TP distance < broker min - order may be rejected");
            string cmt = cmtBase + " Buy";
            if(Use_Regime_Exits) cmt += (trailBuy ? "T" : "F");
            ulong t = m_trade.BuyStop(lotSize, buyStopPrice, m_symbol, buySL, buyTP, ORDER_TIME_GTC, 0, cmt);
            if(t > 0) { Print("LH-Portfolio [", m_symbol, "] BuyStop placed ", buyStopPrice, " ticket=", t); any = true; }
            else Print("LH-Portfolio [", m_symbol, "] BuyStop failed: ", m_trade.ResultRetcodeDescription());
         }
      }
      if(bid > refLow)
      {
         double sellStopPrice = NormalizeDouble(refLow - 10 * point, dg);
         if(!PriceNearExistingPending(sellStopPrice, false))
         {
            double sellSL = NormalizeToTick(sellStopPrice + stopLossPrice);
            double sellTP = (fixedTpPips > 0.0 || TP_Mode == SLTP_ATR) ? NormalizeToTick(sellStopPrice - tpDistance) : 0.0;
            if(sellTP > 0.0 && (sellStopPrice - sellTP) < minDist)
               Print("LH-Portfolio [", m_symbol, "] WARNING: Sell TP distance < broker min - order may be rejected");
            string cmt = cmtBase + " Sell";
            if(Use_Regime_Exits) cmt += (trailSell ? "T" : "F");
            ulong t = m_trade.SellStop(lotSize, sellStopPrice, m_symbol, sellSL, sellTP, ORDER_TIME_GTC, 0, cmt);
            if(t > 0) { Print("LH-Portfolio [", m_symbol, "] SellStop placed ", sellStopPrice, " ticket=", t); any = true; }
            else Print("LH-Portfolio [", m_symbol, "] SellStop failed: ", m_trade.ResultRetcodeDescription());
         }
      }
      return any;
   }
   void CancelAllOurPendingOrders()
   {
      for(int i = OrdersTotal() - 1; i >= 0; i--)
      {
         if(!m_orderInfo.SelectByIndex(i)) continue;
         if(m_orderInfo.Symbol() != m_symbol || m_orderInfo.Magic() != m_magic) continue;
         ulong ticket = m_orderInfo.Ticket();
         if(!m_trade.OrderDelete(ticket))
            Print("LH-Portfolio [", m_symbol, "] pending cancel failed ", ticket);
      }
   }
   bool CanTradeToday()
   {
      MqlDateTime ct; TimeToStruct(TimeCurrent(), ct);
      switch(ct.day_of_week)
      {
         case 0: if(!TradeSunday) return false; break;
         case 1: if(!TradeMonday) return false; break;
         case 2: if(!TradeTuesday) return false; break;
         case 3: if(!TradeWednesday) return false; break;
         case 4: if(!TradeThursday) return false; break;
         case 5: if(!TradeFriday) return false; break;
         case 6: if(!TradeSaturday) return false; break;
      }
      return PortfolioDrawdownOk();   // [v6] portfolio-wide, not per-asset
   }
   bool CanPlaceOrders()
   {
      int buyPositions = 0, sellPositions = 0;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         if(!m_positionInfo.SelectByIndex(i)) continue;
         if(m_positionInfo.Symbol() != m_symbol || m_positionInfo.Magic() != m_magic) continue;
         if(m_positionInfo.PositionType() == POSITION_TYPE_BUY) buyPositions++;
         else if(m_positionInfo.PositionType() == POSITION_TYPE_SELL) sellPositions++;
      }
      return (buyPositions == 0 && sellPositions == 0);
   }
   double CalculateLotSize(double stopLossPrice)
   {
      double accountValue = UseEquityForRisk ? AccountInfoDouble(ACCOUNT_EQUITY) : AccountInfoDouble(ACCOUNT_BALANCE);
      double riskMoney = (RiskPercent > 0) ? (accountValue * RiskPercent / 100.0) : RiskAmount;
      double tickValue = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_VALUE);
      double tickSize  = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_SIZE);
      if(tickValue == 0 || tickSize == 0 || riskMoney <= 0) return 0.01;
      double lotSize = riskMoney / (stopLossPrice * tickValue / tickSize);
      double minLot = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN);
      double maxLot = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MAX);
      double lotStep = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_STEP);
      lotSize = MathFloor(lotSize / lotStep) * lotStep;
      return MathMax(minLot, MathMin(maxLot, lotSize));
   }
   void ManageTrailingStops()
   {
      double point = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
      if(point <= 0.0) return;
      if(!Use_Trailing && !Use_Regime_Exits) return;
      double bid = SymbolInfoDouble(m_symbol, SYMBOL_BID);
      double ask = SymbolInfoDouble(m_symbol, SYMBOL_ASK);
      long stopsLevel = SymbolInfoInteger(m_symbol, SYMBOL_TRADE_STOPS_LEVEL);
      double minDist = (double)MathMax(stopsLevel, 1) * point;
      int dg = (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS);

      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         if(!m_positionInfo.SelectByIndex(i)) continue;
         if(m_positionInfo.Symbol() != m_symbol || m_positionInfo.Magic() != m_magic) continue;
         if(!PositionShouldApplyTrailing(m_positionInfo)) continue;

         ulong ticket = m_positionInfo.Ticket();
         double openPrice = m_positionInfo.PriceOpen();
         double sl = m_positionInfo.StopLoss();
         double tp = m_positionInfo.TakeProfit();
         ENUM_POSITION_TYPE posType = m_positionInfo.PositionType();
         datetime openTime = (datetime)m_positionInfo.Time();

         if(MinTrailHoldSeconds > 0 && (TimeCurrent() - openTime) < MinTrailHoldSeconds) continue;

         double slDistPoints = 0.0;
         if(posType == POSITION_TYPE_BUY && sl > 0.0) slDistPoints = (openPrice - sl) / point;
         else if(posType == POSITION_TYPE_SELL && sl > 0.0) slDistPoints = (sl - openPrice) / point;
         if(slDistPoints <= 0.0) slDistPoints = m_slPips;

         double profitPoints = (posType == POSITION_TYPE_BUY) ? (bid - openPrice) / point : (openPrice - ask) / point;
         double profitR = (slDistPoints > 0.0) ? (profitPoints / slDistPoints) : 0.0;
         bool canStartTrail = (Trail_Start_Mode == TRAIL_START_BY_R) ? (profitR >= Trail_Start_R) : (profitPoints >= (double)Trail_Start_Points);
         if(!canStartTrail) continue;

         double newSL = 0.0;
         if(Trail_Mode == TRAIL_ATR)
         {
            if(m_atrHandle == INVALID_HANDLE) continue;
            double atrBuf[1];
            if(CopyBuffer(m_atrHandle, 0, 1, 1, atrBuf) != 1) continue;
            double trailDist = atrBuf[0] * Trail_ATR_Mult;
            newSL = (posType == POSITION_TYPE_BUY) ? NormalizeDouble(bid - trailDist, dg) : NormalizeDouble(ask + trailDist, dg);
         }
         else
            newSL = (posType == POSITION_TYPE_BUY) ? NormalizeDouble(bid - Trail_Points * point, dg) : NormalizeDouble(ask + Trail_Points * point, dg);

         if(newSL <= 0.0) continue;
         bool valid = (posType == POSITION_TYPE_BUY) ? ((newSL > sl || sl <= 0) && newSL < bid - minDist)
                                                      : ((sl <= 0 || newSL < sl) && newSL > ask + minDist);
         if(!valid) continue;
         if(m_trade.PositionModify(ticket, newSL, tp))
            Print("LH-Portfolio [", m_symbol, "] Trail #", ticket, " newSL=", newSL);
      }
   }
   void CreateChartObjects()
   {
      if(ShowHighLowLines)
      {
         ObjectCreate(0, m_highLineName, OBJ_HLINE, 0, 0, m_refDayHigh);
         ObjectSetInteger(0, m_highLineName, OBJPROP_COLOR, PreviousDayHighColor);
         ObjectSetInteger(0, m_highLineName, OBJPROP_WIDTH, LineWidth);
         ObjectCreate(0, m_lowLineName, OBJ_HLINE, 0, 0, m_refDayLow);
         ObjectSetInteger(0, m_lowLineName, OBJPROP_COLOR, PreviousDayLowColor);
         ObjectSetInteger(0, m_lowLineName, OBJPROP_WIDTH, LineWidth);
      }
      ObjectCreate(0, m_stopLineName, OBJ_HLINE, 0, 0, 0);
      ObjectSetInteger(0, m_stopLineName, OBJPROP_COLOR, StopLevelColor);
      ObjectCreate(0, m_tpLineName, OBJ_HLINE, 0, 0, 0);
      ObjectSetInteger(0, m_tpLineName, OBJPROP_COLOR, TakeProfitColor);
   }
   void UpdateChartObjects()
   {
      if(ShowHighLowLines)
      {
         if(ObjectFind(0, m_highLineName) >= 0) ObjectSetDouble(0, m_highLineName, OBJPROP_PRICE, m_refDayHigh);
         if(ObjectFind(0, m_lowLineName) >= 0) ObjectSetDouble(0, m_lowLineName, OBJPROP_PRICE, m_refDayLow);
      }
      else { ObjectDelete(0, m_highLineName); ObjectDelete(0, m_lowLineName); }

      double curStop = 0, curTP = 0;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         if(!m_positionInfo.SelectByIndex(i)) continue;
         if(m_positionInfo.Symbol() != m_symbol || m_positionInfo.Magic() != m_magic) continue;
         curStop = m_positionInfo.StopLoss(); curTP = m_positionInfo.TakeProfit();
         break;
      }
      if(curStop > 0) ObjectSetDouble(0, m_stopLineName, OBJPROP_PRICE, curStop);
      if(curTP > 0) ObjectSetDouble(0, m_tpLineName, OBJPROP_PRICE, curTP);
   }
   void DeleteChartObjects()
   {
      ObjectDelete(0, m_highLineName); ObjectDelete(0, m_lowLineName);
      ObjectDelete(0, m_stopLineName); ObjectDelete(0, m_tpLineName);
   }
};

//====================================================================
//  INSTANCES
//====================================================================
CLiquidityHunterAsset g_asset1, g_asset2, g_asset3;

//+------------------------------------------------------------------+
int OnInit()
{
   Print("=== Liquidity Hunter PORTFOLIO v6 Initialized (up to 3 assets) ===");
   Print("Shared RRR=", InpRRR, " | Shared spread cap (pts)=", InpMaxSpreadPoints,
         " | Portfolio MaxOpenPositions=", MaxOpenPositions);

   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED)) { Print("ERROR: Trading not allowed in terminal"); return INIT_FAILED; }
   if(!AccountInfoInteger(ACCOUNT_TRADE_ALLOWED))   { Print("ERROR: Trading not allowed for this account"); return INIT_FAILED; }

   PortfolioResetIfNewPeriod();

   bool ok1 = g_asset1.Init(InpAsset1_Symbol, InpAsset1_Enable, MagicNumber + 0, InpAsset1_StopLossPips);
   bool ok2 = g_asset2.Init(InpAsset2_Symbol, InpAsset2_Enable, MagicNumber + 1, InpAsset2_StopLossPips);
   bool ok3 = g_asset3.Init(InpAsset3_Symbol, InpAsset3_Enable, MagicNumber + 2, InpAsset3_StopLossPips);
   if(!ok1 || !ok2 || !ok3) return INIT_FAILED;

   if(!g_asset1.Enabled() && !g_asset2.Enabled() && !g_asset3.Enabled())
      Print("WARNING: no assets enabled - EA will do nothing until at least one InpAssetN_Enable = true");

   return INIT_SUCCEEDED;
}
void OnDeinit(const int reason)
{
   g_asset1.Deinit(); g_asset2.Deinit(); g_asset3.Deinit();
   Comment("");
}
void OnTick()
{
   PortfolioResetIfNewPeriod();
   g_asset1.Process();
   g_asset2.Process();
   g_asset3.Process();
}
void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &request, const MqlTradeResult &result)
{
   if(trans.type == TRADE_TRANSACTION_DEAL_ADD && (trans.deal_type == DEAL_TYPE_SELL || trans.deal_type == DEAL_TYPE_BUY))
   {
      long magic = HistoryDealGetInteger(trans.deal, DEAL_MAGIC);
      if(!IsOurMagic(magic)) return;
      double dealProfit = HistoryDealGetDouble(trans.deal, DEAL_PROFIT)
                        + HistoryDealGetDouble(trans.deal, DEAL_SWAP)
                        + HistoryDealGetDouble(trans.deal, DEAL_COMMISSION);
      if(dealProfit != 0)
      {
         g_portfolioDailyPnL += dealProfit;
         g_portfolioWeeklyPnL += dealProfit;
      }
   }
}
//+------------------------------------------------------------------+