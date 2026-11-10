//+------------------------------------------------------------------+
//|                                       PSAR_VWAP_ZoneRecovery.mq5 |
//|      Switchable entries (PSAR+VWAP / RSI / BB / EMA-ATR / combo)  |
//|      Martingale grid / Zone Recovery basket management            |
//+------------------------------------------------------------------+
#property copyright   "Joyce Web Developers"
#property version     "1.10"
#property description "Entries: PSAR+daily VWAP, RSI extreme, Bollinger close, EMA-ATR distance, or RSI+BB combined."
#property description "Filters (new baskets only): ADX, D1 EMA trend, daily range vs ATR, session."
#property description "Recovery: switchable Martingale grid or Zone Recovery (hedged). Requires a HEDGING account."

#include <Trade\Trade.mqh>

//--- enums
enum ENUM_RECOVERY_MODE
  {
   MODE_MARTINGALE    = 0, // Martingale grid (same direction)
   MODE_ZONE_RECOVERY = 1  // Zone recovery (hedged, alternating)
  };

enum ENUM_ENTRY_MODE
  {
   ENTRY_PSAR_VWAP = 0,    // 0: PSAR flip + daily VWAP (original)
   ENTRY_RSI       = 1,    // 1: RSI extreme
   ENTRY_BB        = 2,    // 2: Close outside Bollinger Bands
   ENTRY_EMA_ATR   = 3,    // 3: Distance from EMA in ATR multiples
   ENTRY_COMBINED  = 4     // 4: RSI extreme AND close outside BB
  };

enum ENUM_STEP_MODE
  {
   STEP_PERCENT = 0,       // % of first entry price (original)
   STEP_POINTS  = 1,       // Fixed distance in points
   STEP_ATR     = 2        // k x ATR (frozen at basket start)
  };

enum ENUM_TARGET_MODE
  {
   TARGET_PERCENT = 0,     // Price move in %
   TARGET_USD     = 1      // Basket profit in account currency
  };

enum ENUM_LOT_PROGRESSION
  {
   LOT_MULTIPLY = 0,       // Multiply (start x mult^level)
   LOT_ADD      = 1        // Add fixed lot each level
  };

enum ENUM_ZR_LOT_MODE
  {
   ZR_LOT_AUTO       = 0,  // Auto (calculated so each leg reaches target)
   ZR_LOT_MULTIPLIER = 1   // Multiplier (last lot x mult)
  };

enum ENUM_MAXLEVEL_ACTION
  {
   MAXLVL_HOLD  = 0,       // Stop adding, hold basket
   MAXLVL_CLOSE = 1        // Close basket at a loss
  };

//--- inputs
input group "=== Recovery Mode ==="
input ENUM_RECOVERY_MODE   InpMode              = MODE_ZONE_RECOVERY; // Recovery mode

input group "=== Entry Signal ==="
input ENUM_ENTRY_MODE      InpEntryMode         = ENTRY_PSAR_VWAP; // Entry mode
input ENUM_TIMEFRAMES      InpSignalTF          = PERIOD_M15;  // Signal timeframe (intraday)
input bool                 InpAllowBuys         = true;        // Allow buys
input bool                 InpAllowSells        = true;        // Allow sells

input group "--- Mode 0: PSAR + Daily VWAP ---"
input double               InpSarStep           = 0.02;        // PSAR step
input double               InpSarMax            = 0.2;         // PSAR maximum
input bool                 InpRequireFlip       = true;        // true = only on the bar PSAR flips
input bool                 InpUseRealVolume     = false;       // VWAP: use real volume if broker provides it

input group "--- Mode 1/4: RSI ---"
input int                  InpRsiPeriod         = 14;          // RSI period
input double               InpRsiLow            = 30;          // Buy when RSI closes below
input double               InpRsiHigh           = 70;          // Sell when RSI closes above

input group "--- Mode 2/4: Bollinger Bands ---"
input int                  InpBBPeriod          = 20;          // BB period
input double               InpBBDev             = 2.0;         // BB deviation

input group "--- Mode 3: EMA distance ---"
input int                  InpEmaPeriod         = 50;          // EMA period
input double               InpEmaAtrMult        = 1.5;         // Distance from EMA (x ATR)

input group "--- Shared ATR (mode 3 + ATR grid step) ---"
input int                  InpAtrPeriod         = 14;          // ATR period (signal timeframe)

input group "=== Filters (new baskets only) ==="
input bool                 InpUseAdxFilter      = false;       // ADX filter: only open when ADX below level
input int                  InpAdxPeriod         = 14;          // ADX period (signal timeframe)
input double               InpAdxMax            = 25;          // ADX must be below
input bool                 InpUseTrendFilter    = false;       // D1 EMA trend filter
input int                  InpTrendEmaPeriod    = 200;         // D1 EMA period
input bool                 InpUseRangeFilter    = false;       // Skip if today's range is too large
input int                  InpRangeAtrPeriod    = 14;          // Daily ATR period
input double               InpRangeAtrMult      = 1.2;         // Max today's range (x daily ATR)
input bool                 InpUseHours          = false;       // Session window
input int                  InpStartHour         = 1;           // Session start hour (server time)
input int                  InpEndHour           = 22;          // Session end hour (server time)

input group "=== Levels & Target ==="
input ENUM_STEP_MODE       InpStepMode          = STEP_PERCENT;// Grid step / zone width type
input double               InpStepPercent       = 0.5;         // Step: % of first entry
input int                  InpStepPoints        = 500;         // Step: points
input double               InpStepAtrMult       = 1.0;         // Step: k x ATR
input ENUM_TARGET_MODE     InpTargetMode        = TARGET_PERCENT; // Target type
input double               InpTargetPercent     = 0.5;         // Target % (past breakeven / past zone edge)
input double               InpTargetUSD         = 20.0;        // Target in account currency (USD mode)

input group "=== Lot Sizing ==="
input double               InpStartLot          = 0.01;        // Starting lot
input ENUM_LOT_PROGRESSION InpMartiProgression  = LOT_MULTIPLY;// Martingale: lot progression
input double               InpMartiMultiplier   = 1.5;         // Martingale: multiplier
input double               InpMartiAddLot       = 0.01;        // Martingale: lot added per level
input ENUM_ZR_LOT_MODE     InpZRLotMode         = ZR_LOT_AUTO; // Zone recovery: lot mode
input double               InpZRMultiplier      = 1.5;         // Zone recovery: multiplier
input double               InpMaxLot            = 1.0;         // Max lot for any single trade

input group "=== Risk Protection ==="
input int                  InpMaxLevels         = 8;           // Max trades in a basket
input ENUM_MAXLEVEL_ACTION InpMaxLevelAction    = MAXLVL_HOLD; // At max levels
input double               InpMaxLossUSD        = 0;           // Basket hard stop in USD (0 = off)
input double               InpMaxLossPercent    = 30;          // Basket hard stop, % of balance (0 = off)
input bool                 InpPauseAfterStop    = true;        // After a stop-out, no new basket until next day
input double               InpCommissionPerLot  = 0;           // Round-turn commission per lot (for P/L math)
input int                  InpMaxSpreadPoints   = 0;           // Max spread for NEW baskets (0 = off)

input group "=== General ==="
input long                 InpMagic             = 260311;      // Magic number
input string               InpComment           = "PSAR-ZR";   // Order comment
input bool                 InpDrawLines         = true;        // Draw levels on chart
input bool                 InpDrawArrows        = true;        // Draw entry/exit arrows

//--- globals
CTrade          trade;
int             g_sar         = INVALID_HANDLE;
int             g_rsi         = INVALID_HANDLE;
int             g_bb          = INVALID_HANDLE;
int             g_ema         = INVALID_HANDLE;
int             g_atr         = INVALID_HANDLE;
int             g_adx         = INVALID_HANDLE;
int             g_d1ema       = INVALID_HANDLE;
int             g_d1atr       = INVALID_HANDLE;
ENUM_TIMEFRAMES g_tf          = PERIOD_M15;
datetime        g_lastBar     = 0;
datetime        g_pausedUntil = 0;
datetime        g_retryAfter  = 0;
double          g_vwap        = 0;
bool            g_linesOn     = false;
string          g_linePfx     = "PSARZR_L_";
string          g_arrPfx      = "PSARZR_A_";
string          g_lastSignal  = "none yet";

struct SBasket
  {
   int      count;
   double   totalLots;
   double   sumLotPrice;
   double   net;
   double   firstPrice;
   long     firstType;
   long     firstMsc;
   double   lastPrice;
   long     lastType;
   long     lastMsc;
   double   lastLot;
  };

//+------------------------------------------------------------------+
int OnInit()
  {
   ChartSetInteger(0, CHART_SHOW_GRID, false);

   if((ENUM_ACCOUNT_MARGIN_MODE)AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING)
     {
      Alert("PSAR_VWAP_ZoneRecovery needs a HEDGING account.");
      return INIT_FAILED;
     }

   g_tf = (InpSignalTF == PERIOD_CURRENT) ? (ENUM_TIMEFRAMES)_Period : InpSignalTF;
   if(InpEntryMode == ENTRY_PSAR_VWAP && PeriodSeconds(g_tf) >= 86400)
     {
      Alert("Signal timeframe must be below D1 for the daily anchored VWAP entry.");
      return INIT_PARAMETERS_INCORRECT;
     }

   bool needPct = (InpMode == MODE_ZONE_RECOVERY || InpTargetMode == TARGET_PERCENT);
   if(InpStepPercent <= 0 || InpStartLot <= 0 || InpMaxLevels < 1 ||
      (needPct && InpTargetPercent <= 0) ||
      (InpTargetMode == TARGET_USD && InpTargetUSD <= 0))
     {
      Alert("Check inputs: step %, target, start lot and max levels must be above zero.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if((InpStepMode == STEP_POINTS && InpStepPoints <= 0) ||
      (InpStepMode == STEP_ATR && (InpStepAtrMult <= 0 || InpAtrPeriod < 1)))
     {
      Alert("Check grid step inputs: points / ATR multiplier must be above zero.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(NeedRSI() && (InpRsiPeriod < 1 || InpRsiLow <= 0 || InpRsiHigh >= 100 || InpRsiLow >= InpRsiHigh))
     {
      Alert("Check RSI inputs: 0 < low level < high level < 100.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(NeedBB() && (InpBBPeriod < 2 || InpBBDev <= 0))
     {
      Alert("Check Bollinger inputs.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(InpEntryMode == ENTRY_EMA_ATR && (InpEmaPeriod < 1 || InpEmaAtrMult <= 0 || InpAtrPeriod < 1))
     {
      Alert("Check EMA distance inputs.");
      return INIT_PARAMETERS_INCORRECT;
     }

   //--- indicator handles (only the ones in use)
   if(InpEntryMode == ENTRY_PSAR_VWAP)
      g_sar = iSAR(_Symbol, g_tf, InpSarStep, InpSarMax);
   if(NeedRSI())
      g_rsi = iRSI(_Symbol, g_tf, InpRsiPeriod, PRICE_CLOSE);
   if(NeedBB())
      g_bb = iBands(_Symbol, g_tf, InpBBPeriod, 0, InpBBDev, PRICE_CLOSE);
   if(InpEntryMode == ENTRY_EMA_ATR)
      g_ema = iMA(_Symbol, g_tf, InpEmaPeriod, 0, MODE_EMA, PRICE_CLOSE);
   if(InpEntryMode == ENTRY_EMA_ATR || InpStepMode == STEP_ATR)
      g_atr = iATR(_Symbol, g_tf, InpAtrPeriod);
   if(InpUseAdxFilter)
      g_adx = iADX(_Symbol, g_tf, InpAdxPeriod);
   if(InpUseTrendFilter)
      g_d1ema = iMA(_Symbol, PERIOD_D1, InpTrendEmaPeriod, 0, MODE_EMA, PRICE_CLOSE);
   if(InpUseRangeFilter)
      g_d1atr = iATR(_Symbol, PERIOD_D1, InpRangeAtrPeriod);

   if((InpEntryMode == ENTRY_PSAR_VWAP && g_sar == INVALID_HANDLE) ||
      (NeedRSI() && g_rsi == INVALID_HANDLE) ||
      (NeedBB() && g_bb == INVALID_HANDLE) ||
      (InpEntryMode == ENTRY_EMA_ATR && g_ema == INVALID_HANDLE) ||
      ((InpEntryMode == ENTRY_EMA_ATR || InpStepMode == STEP_ATR) && g_atr == INVALID_HANDLE) ||
      (InpUseAdxFilter && g_adx == INVALID_HANDLE) ||
      (InpUseTrendFilter && g_d1ema == INVALID_HANDLE) ||
      (InpUseRangeFilter && g_d1atr == INVALID_HANDLE))
     {
      Print("Failed to create an indicator handle: ", GetLastError());
      return INIT_FAILED;
     }

   trade.SetExpertMagicNumber((ulong)InpMagic);
   trade.SetTypeFillingBySymbol(_Symbol);
   trade.SetDeviationInPoints(30);

   g_lastBar = iTime(_Symbol, g_tf, 0);   // don't act on a stale signal at attach
   if(InpEntryMode == ENTRY_PSAR_VWAP) g_vwap = DailyVWAP(1);

   if(!MQLInfoInteger(MQL_TESTER) && g_sar != INVALID_HANDLE && g_tf == (ENUM_TIMEFRAMES)_Period)
      ChartIndicatorAdd(0, 0, g_sar);

   return INIT_SUCCEEDED;
  }

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   ReleaseHandle(g_sar);
   ReleaseHandle(g_rsi);
   ReleaseHandle(g_bb);
   ReleaseHandle(g_ema);
   ReleaseHandle(g_atr);
   ReleaseHandle(g_adx);
   ReleaseHandle(g_d1ema);
   ReleaseHandle(g_d1atr);
   DeleteLines();
   if(reason == REASON_REMOVE) ObjectsDeleteAll(0, g_arrPfx);
   Comment("");
  }

//+------------------------------------------------------------------+
void OnTick()
  {
   bool newBar = IsNewBar();
   if(newBar && InpEntryMode == ENTRY_PSAR_VWAP) g_vwap = DailyVWAP(1);

   SBasket b;
   ScanBasket(b);

   if(b.count > 0)
      ManageBasket(b);              // filters never apply here
   else
     {
      if(g_linesOn) DeleteLines();
      if(newBar) TryOpenFirst();
     }

   if(ShowPanel()) UpdatePanel(b);
  }

//+------------------------------------------------------------------+
//| Entry signals (closed bars only)                                 |
//+------------------------------------------------------------------+
int GetEntrySignal()
  {
   int sig = 0;
   int r   = 0;
   int bb  = 0;

   switch(InpEntryMode)
     {
      case ENTRY_PSAR_VWAP: sig = SignalPsarVwap(); break;
      case ENTRY_RSI:       sig = SignalRsi();      break;
      case ENTRY_BB:        sig = SignalBB();       break;
      case ENTRY_EMA_ATR:   sig = SignalEmaAtr();   break;
      case ENTRY_COMBINED:
         r   = SignalRsi();
         bb  = SignalBB();
         sig = (r != 0 && r == bb) ? r : 0;
         break;
      default: sig = 0; break;
     }

   if(sig > 0 && !InpAllowBuys)  sig = 0;
   if(sig < 0 && !InpAllowSells) sig = 0;
   return sig;
  }

// Mode 0 - original logic, unchanged
int SignalPsarVwap()
  {
   double sar[];
   ArraySetAsSeries(sar, true);
   if(CopyBuffer(g_sar, 0, 0, 3, sar) != 3) return 0;

   double c1 = iClose(_Symbol, g_tf, 1);
   double c2 = iClose(_Symbol, g_tf, 2);
   if(c1 <= 0 || c2 <= 0 || g_vwap <= 0) return 0;

   bool below1 = sar[1] < c1;   // PSAR below price on last closed bar
   bool below2 = sar[2] < c2;   // PSAR below price on the bar before

   bool buySar  =  below1 && (!InpRequireFlip || !below2);
   bool sellSar = !below1 && (!InpRequireFlip ||  below2);

   if(InpAllowBuys  && buySar  && c1 > g_vwap) return  1;
   if(InpAllowSells && sellSar && c1 < g_vwap) return -1;
   return 0;
  }

// Mode 1 - RSI value of the last closed bar beyond the levels
int SignalRsi()
  {
   double v = 0;
   if(!Buf(g_rsi, 0, 1, v)) return 0;
   if(v < InpRsiLow)  return  1;
   if(v > InpRsiHigh) return -1;
   return 0;
  }

// Mode 2 - last closed bar closed outside the bands
int SignalBB()
  {
   double up = 0, lo = 0;
   if(!Buf(g_bb, UPPER_BAND, 1, up) || !Buf(g_bb, LOWER_BAND, 1, lo)) return 0;
   double c1 = iClose(_Symbol, g_tf, 1);
   if(c1 <= 0) return 0;
   if(c1 < lo) return  1;
   if(c1 > up) return -1;
   return 0;
  }

// Mode 3 - last closed bar more than X x ATR away from the EMA
int SignalEmaAtr()
  {
   double ema = 0, atr = 0;
   if(!Buf(g_ema, 0, 1, ema) || !Buf(g_atr, 0, 1, atr) || atr <= 0) return 0;
   double c1 = iClose(_Symbol, g_tf, 1);
   if(c1 <= 0) return 0;
   if(c1 < ema - InpEmaAtrMult * atr) return  1;
   if(c1 > ema + InpEmaAtrMult * atr) return -1;
   return 0;
  }

//+------------------------------------------------------------------+
//| VWAP anchored to the start of the server day, up to bar 'shift'  |
//+------------------------------------------------------------------+
double DailyVWAP(int shift)
  {
   datetime t = iTime(_Symbol, g_tf, shift);
   if(t == 0) return 0;

   MqlRates r[];
   int n = CopyRates(_Symbol, g_tf, DayStart(t), t, r);
   if(n <= 0) return 0;

   double pv = 0, v = 0;
   for(int i = 0; i < n; i++)
     {
      double vol = (InpUseRealVolume && r[i].real_volume > 0) ? (double)r[i].real_volume
                                                              : (double)r[i].tick_volume;
      double tp  = (r[i].high + r[i].low + r[i].close) / 3.0;
      pv += tp * vol;
      v  += vol;
     }
   return (v > 0) ? pv / v : 0;
  }

//+------------------------------------------------------------------+
//| Filters - used ONLY before opening a new basket                  |
//+------------------------------------------------------------------+
bool CheckSession(string &info)
  {
   if(!InpUseHours) { info = "OFF"; return true; }
   MqlDateTime d;
   TimeCurrent(d);
   bool ok = (InpStartHour <= InpEndHour)
             ? (d.hour >= InpStartHour && d.hour < InpEndHour)
             : (d.hour >= InpStartHour || d.hour < InpEndHour);
   info = StringFormat("%02d:00-%02d:00  %s", InpStartHour, InpEndHour, ok ? "PASS" : "BLOCK");
   return ok;
  }

bool CheckADX(string &info)
  {
   if(!InpUseAdxFilter) { info = "OFF"; return true; }
   double v = 0;
   if(!Buf(g_adx, MAIN_LINE, 1, v)) { info = "waiting for data"; return false; }
   bool ok = (v < InpAdxMax);
   info = StringFormat("%.1f %s %.1f  %s", v, ok ? "<" : ">=", InpAdxMax, ok ? "PASS" : "BLOCK");
   return ok;
  }

// dir: 1 buy, -1 sell, 0 = status only
bool CheckTrend(int dir, string &info)
  {
   if(!InpUseTrendFilter) { info = "OFF"; return true; }
   double ema = 0;
   double px  = iClose(_Symbol, g_tf, 1);
   if(!Buf(g_d1ema, 0, 1, ema) || px <= 0) { info = "waiting for data"; return false; }
   bool above = (px > ema);
   bool below = (px < ema);
   bool ok    = (dir > 0) ? above : ((dir < 0) ? below : true);
   info = StringFormat("price %s D1 EMA%d (%s), %s only", above ? "above" : "below",
                       InpTrendEmaPeriod, DoubleToString(ema, _Digits), above ? "buys" : "sells");
   return ok;
  }

bool CheckRange(string &info)
  {
   if(!InpUseRangeFilter) { info = "OFF"; return true; }
   double atr = 0;
   double hi  = iHigh(_Symbol, PERIOD_D1, 0);
   double lo  = iLow(_Symbol, PERIOD_D1, 0);
   if(!Buf(g_d1atr, 0, 1, atr) || atr <= 0 || hi <= 0 || lo <= 0) { info = "waiting for data"; return false; }
   double range = hi - lo;
   double limit = InpRangeAtrMult * atr;
   bool   ok    = (range <= limit);
   info = StringFormat("%s / %s (%.2f x ATR)  %s", DoubleToString(range, _Digits),
                       DoubleToString(limit, _Digits), InpRangeAtrMult, ok ? "PASS" : "BLOCK");
   return ok;
  }

//+------------------------------------------------------------------+
//| First trade of a basket                                          |
//+------------------------------------------------------------------+
void TryOpenFirst()
  {
   if(TimeCurrent() < g_pausedUntil) return;

   string info = "";
   if(!CheckSession(info)) return;
   if(InpMaxSpreadPoints > 0 && SymbolInfoInteger(_Symbol, SYMBOL_SPREAD) > InpMaxSpreadPoints) return;

   int sig = GetEntrySignal();
   if(sig == 0) return;

   string side = (sig > 0) ? "BUY" : "SELL";
   if(!CheckADX(info))        { NoteBlocked(side, "ADX", info);   return; }
   if(!CheckTrend(sig, info)) { NoteBlocked(side, "trend", info); return; }
   if(!CheckRange(info))      { NoteBlocked(side, "range", info); return; }

   if(InpStepMode == STEP_ATR)           // freeze the ATR step for this basket
     {
      double s = CurrentAtrStep();
      if(s <= 0) { NoteBlocked(side, "ATR step", "ATR not ready"); return; }
      GlobalVariableSet(StepGVName(), s);
     }

   if(OpenLeg(sig, NormalizeLot(InpStartLot), (InpMode == MODE_MARTINGALE) ? "L1" : "Z1"))
      g_lastSignal = side + " opened " + TimeToString(TimeCurrent(), TIME_DATE | TIME_MINUTES);
  }

void NoteBlocked(string side, string filter, string info)
  {
   g_lastSignal = side + " blocked by " + filter + " filter (" + info + ")";
   Print("Signal ", g_lastSignal);
  }

//+------------------------------------------------------------------+
//| Basket management (unchanged apart from the step source)         |
//+------------------------------------------------------------------+
void ManageBasket(const SBasket &b)
  {
   double bal  = AccountInfoDouble(ACCOUNT_BALANCE);
   bool   stop = (InpMaxLossUSD     > 0 && b.net <= -InpMaxLossUSD) ||
                 (InpMaxLossPercent > 0 && b.net <= -bal * InpMaxLossPercent / 100.0);
   if(stop)
     {
      CloseBasket(StringFormat("Hard stop hit, basket P/L %.2f", b.net), b.net);
      SetPause();
      return;
     }

   if(InpMode == MODE_MARTINGALE) ManageMartingale(b);
   else                           ManageZone(b);
  }

//+------------------------------------------------------------------+
void ManageMartingale(const SBasket &b)
  {
   int    dir  = (b.firstType == POSITION_TYPE_BUY) ? 1 : -1;
   double bid  = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask  = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double step = GetStep(b);
   double be   = b.sumLotPrice / b.totalLots;
   double tp   = be + dir * b.firstPrice * InpTargetPercent / 100.0;

   bool hit = (InpTargetMode == TARGET_USD) ? (b.net >= InpTargetUSD)
                                            : ((dir > 0) ? (bid >= tp) : (ask <= tp));
   if(hit)
     {
      CloseBasket(StringFormat("Martingale target, P/L %.2f", b.net), b.net);
      return;
     }

   double next = b.lastPrice - dir * step;

   if(InpDrawLines)
     {
      SetLine("BE",   be,   clrSilver, STYLE_DOT);
      SetLine("Next", next, clrOrange, STYLE_DASH);
      if(InpTargetMode == TARGET_PERCENT) SetLine("TP", tp, clrLime, STYLE_DASH);
     }

   bool trig = (dir > 0) ? (ask <= next) : (bid >= next);
   if(!trig) return;

   if(b.count >= InpMaxLevels) { HandleMaxLevels(b); return; }
   if(TimeCurrent() < g_retryAfter) return;

   double lot = MartiLot(b.count);
   if(InpMartiProgression == LOT_MULTIPLY && InpMartiMultiplier > 1.0)
      lot = MathMax(lot, NormalizeLot(b.lastLot + LotStep()));

   OpenLeg(dir, lot, "L" + IntegerToString(b.count + 1));
  }

//+------------------------------------------------------------------+
void ManageZone(const SBasket &b)
  {
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double w   = GetStep(b);
   double t   = b.firstPrice * InpTargetPercent / 100.0;

   double upper = 0, lower = 0;
   if(b.firstType == POSITION_TYPE_BUY) { upper = b.firstPrice; lower = upper - w; }
   else                                  { lower = b.firstPrice; upper = lower + w; }

   double buyTP  = upper + t;
   double sellTP = lower - t;
   bool   lastBuy = (b.lastType == POSITION_TYPE_BUY);

   bool hit = false;
   if(InpTargetMode == TARGET_USD)
      hit = (b.net >= InpTargetUSD);
   else
      hit = ( lastBuy && bid >= buyTP) ||
            (!lastBuy && ask <= sellTP) ||
            ((bid >= buyTP || ask <= sellTP) && b.net > 0);

   if(hit)
     {
      CloseBasket(StringFormat("Zone target, P/L %.2f", b.net), b.net);
      return;
     }

   if(InpDrawLines)
     {
      SetLine("ZoneUpper", upper,  clrDodgerBlue, STYLE_SOLID);
      SetLine("ZoneLower", lower,  clrTomato,     STYLE_SOLID);
      SetLine("BuyTP",     buyTP,  clrLime,       STYLE_DASH);
      SetLine("SellTP",    sellTP, clrLime,       STYLE_DASH);
     }

   int  nextDir = lastBuy ? -1 : 1;
   bool trig    = (nextDir < 0) ? (bid <= lower) : (ask >= upper);
   if(!trig) return;

   if(b.count >= InpMaxLevels) { HandleMaxLevels(b); return; }
   if(TimeCurrent() < g_retryAfter) return;

   double lot = -1;
   if(InpZRLotMode == ZR_LOT_AUTO)
      lot = ZoneAutoLot(nextDir, upper, lower, t, b.firstPrice);

   if(lot <= 0) // multiplier mode, or auto fallback
     {
      lot = NormalizeLot(b.lastLot * InpZRMultiplier);
      if(InpZRMultiplier > 1.0) lot = MathMax(lot, NormalizeLot(b.lastLot + LotStep()));
     }

   OpenLeg(nextDir, lot, "Z" + IntegerToString(b.count + 1));
  }

//+------------------------------------------------------------------+
//| Lot that makes the basket hit the target when price reaches the  |
//| take-profit level of the new leg                                 |
//+------------------------------------------------------------------+
double ZoneAutoLot(int nextDir, double upper, double lower, double t, double firstPrice)
  {
   double bid    = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask    = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double spread = ask - bid;
   double T      = (nextDir > 0) ? upper + t : lower - t;

   double existing = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol || PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;

      long   type = PositionGetInteger(POSITION_TYPE);
      double vol  = PositionGetDouble(POSITION_VOLUME);
      double open = PositionGetDouble(POSITION_PRICE_OPEN);
      double closePx = 0;
      if(type == POSITION_TYPE_BUY) closePx = (nextDir > 0) ? T : T - spread;
      else                          closePx = (nextDir > 0) ? T + spread : T;

      double p = 0;
      if(OrderCalcProfit(type == POSITION_TYPE_BUY ? ORDER_TYPE_BUY : ORDER_TYPE_SELL,
                         _Symbol, vol, open, closePx, p))
         existing += p + PositionGetDouble(POSITION_SWAP) - InpCommissionPerLot * vol;
     }

   double desired = InpTargetUSD;
   if(InpTargetMode == TARGET_PERCENT)
     {
      double d = 0;
      if(OrderCalcProfit(ORDER_TYPE_BUY, _Symbol, InpStartLot, firstPrice, firstPrice + t, d))
         desired = d;
     }

   double entry  = (nextDir > 0) ? ask : bid;
   double perLot = 0;
   if(!OrderCalcProfit(nextDir > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, 1.0, entry, T, perLot))
      return -1;
   perLot -= InpCommissionPerLot;
   if(perLot <= 0) return -1;   // price gapped past the TP level; use multiplier fallback

   double need = desired - existing;
   if(need <= 0) return NormalizeLot(InpStartLot);

   double raw = need / perLot;
   if(raw > InpMaxLot)
      PrintFormat("Zone leg needs %.2f lots, capped at %.2f. Basket may not reach target.", raw, InpMaxLot);
   return NormalizeLot(raw, true);
  }

//+------------------------------------------------------------------+
void HandleMaxLevels(const SBasket &b)
  {
   if(InpMaxLevelAction == MAXLVL_CLOSE)
     {
      CloseBasket(StringFormat("Max levels (%d) reached, P/L %.2f", b.count, b.net), b.net);
      SetPause();
     }
   // MAXLVL_HOLD: no more adds; hard stop or target will close it
  }

//+------------------------------------------------------------------+
//| Grid step / zone width                                           |
//+------------------------------------------------------------------+
double GetStep(const SBasket &b)
  {
   if(InpStepMode == STEP_POINTS)
      return InpStepPoints * _Point;

   if(InpStepMode == STEP_ATR)
     {
      double s = 0;
      string gv = StepGVName();
      if(GlobalVariableCheck(gv)) s = GlobalVariableGet(gv);
      if(s <= 0)                         // e.g. basket opened before this setting
        {
         s = CurrentAtrStep();
         if(s > 0) GlobalVariableSet(gv, s);
        }
      if(s > 0) return s;
     }

   return b.firstPrice * InpStepPercent / 100.0;  // original rule (and fallback)
  }

double CurrentAtrStep()
  {
   double atr = 0;
   if(!Buf(g_atr, 0, 1, atr) || atr <= 0) return 0;
   return InpStepAtrMult * atr;
  }

string StepGVName()
  {
   return "PSARZR_" + _Symbol + "_" + IntegerToString(InpMagic) + "_step";
  }

//+------------------------------------------------------------------+
//| Helpers                                                          |
//+------------------------------------------------------------------+
bool NeedRSI() { return (InpEntryMode == ENTRY_RSI || InpEntryMode == ENTRY_COMBINED); }
bool NeedBB()  { return (InpEntryMode == ENTRY_BB  || InpEntryMode == ENTRY_COMBINED); }

bool Buf(int handle, int buffer, int shift, double &val)
  {
   if(handle == INVALID_HANDLE) return false;
   double tmp[1];
   if(CopyBuffer(handle, buffer, shift, 1, tmp) != 1) return false;
   val = tmp[0];
   return (val != EMPTY_VALUE);
  }

void ReleaseHandle(int &h)
  {
   if(h != INVALID_HANDLE) IndicatorRelease(h);
   h = INVALID_HANDLE;
  }

void ScanBasket(SBasket &b)
  {
   ZeroMemory(b);
   b.firstMsc = LONG_MAX;
   b.lastMsc  = -1;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;

      double vol  = PositionGetDouble(POSITION_VOLUME);
      double open = PositionGetDouble(POSITION_PRICE_OPEN);
      long   type = PositionGetInteger(POSITION_TYPE);
      long   msc  = PositionGetInteger(POSITION_TIME_MSC);

      b.count++;
      b.totalLots   += vol;
      b.sumLotPrice += vol * open;
      b.net         += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP)
                       - InpCommissionPerLot * vol;

      if(msc < b.firstMsc)  { b.firstMsc = msc; b.firstPrice = open; b.firstType = type; }
      if(msc >= b.lastMsc)  { b.lastMsc  = msc; b.lastPrice  = open; b.lastType  = type; b.lastLot = vol; }
     }
  }

bool OpenLeg(int dir, double lot, string tag)
  {
   string cmt = InpComment + " " + tag;
   bool ok = (dir > 0) ? trade.Buy(lot, _Symbol, 0, 0, 0, cmt)
                       : trade.Sell(lot, _Symbol, 0, 0, 0, cmt);
   uint rc = trade.ResultRetcode();
   if(!ok || (rc != TRADE_RETCODE_DONE && rc != TRADE_RETCODE_PLACED))
     {
      PrintFormat("Open %s %.2f failed: %u %s", dir > 0 ? "BUY" : "SELL", lot, rc,
                  trade.ResultRetcodeDescription());
      g_retryAfter = TimeCurrent() + 10;
      return false;
     }

   double px = trade.ResultPrice();
   if(px <= 0) px = (dir > 0) ? SymbolInfoDouble(_Symbol, SYMBOL_ASK) : SymbolInfoDouble(_Symbol, SYMBOL_BID);
   DrawEntryArrow(dir, px, lot, tag, trade.ResultOrder());
   return true;
  }

void CloseBasket(string reason, double net)
  {
   Print("Closing basket: ", reason);
   DrawExitArrow(net, reason);

   for(int attempt = 0; attempt < 3; attempt++)
     {
      int failed = 0;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
        {
         ulong tk = PositionGetTicket(i);
         if(tk == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) != _Symbol || PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
         if(!trade.PositionClose(tk)) failed++;
        }
      if(failed == 0) break;
     }

   if(!HasBasketPositions() && GlobalVariableCheck(StepGVName()))
      GlobalVariableDel(StepGVName());
   DeleteLines();
  }

bool HasBasketPositions()
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) == _Symbol && PositionGetInteger(POSITION_MAGIC) == InpMagic)
         return true;
     }
   return false;
  }

double MartiLot(int level) // level = 0-based index of the new trade
  {
   double lot = (InpMartiProgression == LOT_MULTIPLY)
                ? InpStartLot * MathPow(InpMartiMultiplier, level)
                : InpStartLot + InpMartiAddLot * level;
   return NormalizeLot(lot);
  }

double LotStep() { return SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP); }

double NormalizeLot(double lot, bool roundUp = false)
  {
   double step = LotStep();
   double mn   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double mx   = MathMin(SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX), InpMaxLot);
   mx = MathFloor(mx / step + 1e-7) * step;

   double units = lot / step;
   units = roundUp ? MathCeil(units - 1e-7) : MathRound(units + 1e-7);
   double n = units * step;
   if(n > mx) n = mx;
   if(n < mn) n = mn;

   int digits = (int)MathMax(0, MathCeil(-MathLog10(step) - 1e-9));
   return NormalizeDouble(n, digits);
  }

bool IsNewBar()
  {
   datetime t = iTime(_Symbol, g_tf, 0);
   if(t == 0) return false;
   if(t != g_lastBar) { g_lastBar = t; return true; }
   return false;
  }

datetime DayStart(datetime t)
  {
   MqlDateTime d;
   TimeToStruct(t, d);
   d.hour = 0; d.min = 0; d.sec = 0;
   return StructToTime(d);
  }

void SetPause()
  {
   if(InpPauseAfterStop) g_pausedUntil = DayStart(TimeCurrent()) + 86400;
  }

//+------------------------------------------------------------------+
//| Chart objects                                                    |
//+------------------------------------------------------------------+
void SetLine(string name, double price, color clr, ENUM_LINE_STYLE style)
  {
   string n = g_linePfx + name;
   if(ObjectFind(0, n) < 0)
     {
      ObjectCreate(0, n, OBJ_HLINE, 0, 0, price);
      ObjectSetInteger(0, n, OBJPROP_COLOR, clr);
      ObjectSetInteger(0, n, OBJPROP_STYLE, style);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetString(0, n, OBJPROP_TEXT, name);
     }
   else
      ObjectSetDouble(0, n, OBJPROP_PRICE, price);
   g_linesOn = true;
  }

void DeleteLines()
  {
   ObjectsDeleteAll(0, g_linePfx);
   g_linesOn = false;
  }

void DrawEntryArrow(int dir, double price, double lot, string tag, ulong order)
  {
   if(!InpDrawArrows) return;
   string n = g_arrPfx + "E" + IntegerToString((long)order) + "_" + IntegerToString((long)TimeCurrent());
   bool first = (tag == "L1" || tag == "Z1");
   ObjectCreate(0, n, dir > 0 ? OBJ_ARROW_BUY : OBJ_ARROW_SELL, 0, TimeCurrent(), price);
   color clr = (dir > 0) ? (first ? clrDodgerBlue : clrLightSkyBlue)
                         : (first ? clrTomato     : clrLightSalmon);
   ObjectSetInteger(0, n, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, n, OBJPROP_WIDTH, first ? 2 : 1);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetString(0, n, OBJPROP_TOOLTIP, StringFormat("%s %s %.2f @ %s", tag, dir > 0 ? "BUY" : "SELL",
                   lot, DoubleToString(price, _Digits)));
  }

void DrawExitArrow(double net, string reason)
  {
   if(!InpDrawArrows) return;
   string n = g_arrPfx + "X" + IntegerToString((long)TimeCurrent());
   double price = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   if(ObjectFind(0, n) >= 0) return;
   ObjectCreate(0, n, OBJ_ARROW, 0, TimeCurrent(), price);
   ObjectSetInteger(0, n, OBJPROP_ARROWCODE, net >= 0 ? 252 : 251);   // check / cross
   ObjectSetInteger(0, n, OBJPROP_COLOR, net >= 0 ? clrLime : clrRed);
   ObjectSetInteger(0, n, OBJPROP_WIDTH, 2);
   ObjectSetInteger(0, n, OBJPROP_ANCHOR, ANCHOR_BOTTOM);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetString(0, n, OBJPROP_TOOLTIP, reason);
  }

//+------------------------------------------------------------------+
//| Dashboard                                                        |
//+------------------------------------------------------------------+
bool ShowPanel()
  {
   if(MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE)) return false;
   return true;
  }

string EntryModeName()
  {
   switch(InpEntryMode)
     {
      case ENTRY_PSAR_VWAP: return "0 - PSAR flip + daily VWAP";
      case ENTRY_RSI:       return StringFormat("1 - RSI(%d) < %.0f / > %.0f", InpRsiPeriod, InpRsiLow, InpRsiHigh);
      case ENTRY_BB:        return StringFormat("2 - Close outside BB(%d, %.1f)", InpBBPeriod, InpBBDev);
      case ENTRY_EMA_ATR:   return StringFormat("3 - %.1f x ATR(%d) from EMA%d", InpEmaAtrMult, InpAtrPeriod, InpEmaPeriod);
      case ENTRY_COMBINED:  return "4 - RSI extreme AND close outside BB";
      default:              break;
     }
   return "unknown";
  }

string StepText(const SBasket &b)
  {
   if(InpStepMode == STEP_POINTS)
      return StringFormat("%d points (%s)", InpStepPoints, DoubleToString(InpStepPoints * _Point, _Digits));
   if(InpStepMode == STEP_ATR)
     {
      double s = (b.count > 0) ? GetStep(b) : CurrentAtrStep();
      return StringFormat("%.2f x ATR(%d) = %s%s", InpStepAtrMult, InpAtrPeriod,
                          DoubleToString(s, _Digits), b.count > 0 ? " (frozen)" : " (now)");
     }
   return StringFormat("%.2f%% of first entry", InpStepPercent);
  }

void UpdatePanel(const SBasket &b)
  {
   string info = "";
   string s = "Recovery: " + (InpMode == MODE_MARTINGALE ? "Martingale grid" : "Zone recovery") + "\n";
   s += "Entry: " + EntryModeName() + "  [" + EnumToString(g_tf) + "]\n";
   if(InpEntryMode == ENTRY_PSAR_VWAP)
      s += "Daily VWAP (last bar): " + DoubleToString(g_vwap, _Digits) + "\n";
   s += "Step: " + StepText(b) + "\n";
   s += "Target: " + (InpTargetMode == TARGET_USD
                      ? StringFormat("%.2f %s", InpTargetUSD, AccountInfoString(ACCOUNT_CURRENCY))
                      : StringFormat("%.2f%%", InpTargetPercent)) + "\n";

   s += "--- Filters (new baskets only) ---\n";
   CheckADX(info);       s += "ADX: "     + info + "\n";
   CheckTrend(0, info);  s += "D1 trend: " + info + "\n";
   CheckRange(info);     s += "Day range: " + info + "\n";
   CheckSession(info);   s += "Session: " + info + "\n";

   if(b.count > 0)
      s += StringFormat("Basket: %d/%d trades | %.2f lots | P/L %.2f\n",
                        b.count, InpMaxLevels, b.totalLots, b.net);
   else
      s += "Basket: flat, waiting for signal\n";
   s += "Last signal: " + g_lastSignal + "\n";
   if(TimeCurrent() < g_pausedUntil)
      s += "PAUSED until " + TimeToString(g_pausedUntil) + " (after stop-out)\n";
   Comment(s);
  }
//+------------------------------------------------------------------+