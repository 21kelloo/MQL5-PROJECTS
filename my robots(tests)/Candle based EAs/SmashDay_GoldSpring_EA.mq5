//+------------------------------------------------------------------+
//| SmashDay_GoldSpring_EA.mq5                                       |
//| Production EA containing ONLY two strategies:                     |
//|   1. SmashDay    - Larry Williams breakout + stop-and-reverse      |
//|   2. GoldSpring  - Turtle Soup false-breakout reversal             |
//|                                                                    |
//| Strategy entry/exit logic is ported UNCHANGED from the reference   |
//| PORTIFOLIO_2_1.mq5 (CSmashDay / CGoldSpring classes) -- only the   |
//| risk sizing, gating (spread/prop-firm/daily limits), status        |
//| tracking, debug logging, and dashboard are new/rebuilt.            |
//|                                                                    |
//| SINGLE FILE BY DESIGN: no #include of local project files, so      |
//| there is no folder structure to get wrong -- just drop this one    |
//| .mq5 into MQL5\Experts\ (any subfolder is fine) and compile.       |
//+------------------------------------------------------------------+
#property copyright "Built for Elyse"
#property version   "1.00"
#property strict

#include <Trade\Trade.mqh>

//====================================================================
//  ENUMS
//====================================================================
enum ERiskMode    { RISK_FIXED_LOT=0, RISK_FIXED_DOLLAR=1, RISK_PERCENT_EQUITY=2 };
enum EDirMode     { DIR_BOTH=0, DIR_LONG_ONLY=1, DIR_SHORT_ONLY=2 };
enum EDebugMode   { DEBUG_OFF=0, DEBUG_ERRORS=1, DEBUG_NORMAL=2, DEBUG_VERBOSE=3 };
enum EStratStatus { STAT_DISABLED, STAT_WAITING, STAT_MONITORING, STAT_SIGNAL,
                    STAT_BLOCKED, STAT_ACTIVE, STAT_COOLDOWN, STAT_ERROR };

struct SPosState { ulong ticket; bool isLong; double entry; double riskDist; bool be; };

//====================================================================
//  INPUTS
//====================================================================
input group "========== GENERAL =========="
input bool        InpEnableEA        = true;           // Master on/off for the whole EA
input EDebugMode  InpDebugMode       = DEBUG_NORMAL;    // OFF / ERRORS ONLY / NORMAL / VERBOSE
input int         InpMaxOpenPositions= 0;               // Max OPEN positions across BOTH strategies combined (0 = no cap)
input int         InpSlippagePts     = 30;               // Max deviation, broker points

input group "========== RISK MANAGEMENT =========="
input ERiskMode InpRiskMode        = RISK_FIXED_DOLLAR; // Fixed Lot / Fixed $ Risk / Fixed % Equity Risk
input double    InpFixedLot        = 0.10;               // Used when RiskMode = Fixed Lot
input double    InpFixedDollarRisk = 1000.0;              // Used when RiskMode = Fixed $ Risk
input double    InpRiskPercent     = 1.0;                  // Used when RiskMode = Fixed % Equity Risk

input group "========== SPREAD FILTER =========="
input bool InpUseSpreadFilter = true;   // Block entries when spread exceeds the cap below
input int  InpMaxSpreadPts    = 40;      // Max spread, broker points

input group "========== DAILY PROTECTION (optional) =========="
input bool   InpUseDailyLossLimit    = false;   // Block new trades once today's loss hits this %
input double InpDailyLossLimitPct    = 3.0;      // % of TODAY'S starting equity
input bool   InpUseDailyProfitTarget = false;   // Block new trades once today's gain hits this %
input double InpDailyProfitTargetPct = 3.0;      // % of TODAY'S starting equity

input group "========== PROP FIRM PROTECTION (optional) =========="
input bool   InpUsePropFirmProtection = false;   // Master toggle for the whole prop-firm system below
input bool   InpPF_ManualStartBalance = false;   // false = auto-capture balance the first time the EA ever runs on this account
input double InpPF_StartBalanceManual = 10000.0;  // Used only if InpPF_ManualStartBalance = true
input double InpPF_MaxDrawdownPct     = 10.0;     // Overall max drawdown from the starting balance reference (0 = off)
input bool   InpPF_FlattenOnBreach    = true;     // Force-close everything the instant max drawdown is breached
input bool   InpUseCashTarget         = false;   // Stop opening new trades once total profit reaches a $ amount
input double InpCashTarget            = 500.0;    // $ gained from the starting balance reference

input group "========== SMASHDAY (breakout + SAR) =========="
input bool            InpSD_Enable           = true;
input string          InpSD_Symbol           = "XAUUSD";
input ENUM_TIMEFRAMES InpSD_Timeframe        = PERIOD_H4;
input double          InpSD_Reward           = 2.0;      // TP = Reward x breakout-bar range (0 = no TP)
input bool            InpSD_UseStopReverse   = true;
input EDirMode        InpSD_TradeDir         = DIR_BOTH;
input bool            InpSD_UseBreakeven     = false;
input double          InpSD_BEActivateRR     = 0.5;
input double          InpSD_BELockRR         = 0.25;
input bool            InpSD_UseATRTrail      = false;
input int             InpSD_ATRPeriod        = 4;
input int             InpSD_HHVPeriod        = 14;
input double          InpSD_ATRMult          = 2.5;
input bool            InpSD_DisableTPWithATR = false;
input long            InpSD_Magic            = 20240626;

input group "========== GOLDSPRING (Turtle Soup) =========="
input bool            InpGS_Enable            = true;
input string          InpGS_Symbol            = "XAUUSD";
input ENUM_TIMEFRAMES InpGS_Timeframe         = PERIOD_H4;
input bool            InpGS_EnableLongs       = true;
input bool            InpGS_EnableShorts      = true;
input double          InpGS_RR                = 1.0;
input bool            InpGS_BreakoutInDir     = false;
input bool            InpGS_RequireCloseBeyond= false;
input bool            InpGS_CancelOnRetest    = true;
input int             InpGS_ExpiryBars        = 0;
input bool            InpGS_OneTradeAtTime    = false;
input bool            InpGS_TradeMon          = true;
input bool            InpGS_TradeTue          = true;
input bool            InpGS_TradeWed          = true;
input bool            InpGS_TradeThu          = true;
input bool            InpGS_TradeFri          = true;
input long            InpGS_Magic             = 990011;

input group "========== DASHBOARD =========="
input bool             InpShowDash   = true;
input ENUM_BASE_CORNER InpDashCorner = CORNER_LEFT_UPPER;
input int              InpDashX      = 12;
input int              InpDashY      = 22;

//====================================================================
//  GLOBAL STATE
//====================================================================
double   g_dayStartEquity  = 0.0;
double   g_dayStartBalance = 0.0;
int      g_dayStamp        = 0;
bool     g_dailyLocked     = false;
string   g_dailyLockReason = "";

double   g_pfStartBalance  = 0.0;   // Prop-firm starting balance reference (captured ONCE, persists across restarts)
bool     g_pfLocked        = false;
string   g_pfLockReason    = "";

bool     g_busy            = false;

// Persistence namespace -- unique per account so multiple accounts on the
// same terminal never collide.
string GVPrefix() { return "SDGS_EA_" + IntegerToString((long)AccountInfoInteger(ACCOUNT_LOGIN)) + "_"; }

//====================================================================
//  DEBUG LOG
//====================================================================
void DLog(EDebugMode level, string tag, string msg)
{
   if((int)InpDebugMode < (int)level) return;
   PrintFormat("[%s] %s", tag, msg);
}

//====================================================================
//  SHARED GUARDS (spread / max positions / daily & prop-firm locks)
//====================================================================
bool PF_SpreadOK(string sym, string tag)
{
   if(!InpUseSpreadFilter) return true;
   long spreadPts = SymbolInfoInteger(sym, SYMBOL_SPREAD);
   if(spreadPts > InpMaxSpreadPts)
   {
      DLog(DEBUG_NORMAL, tag, StringFormat("Entry BLOCKED: spread %d pts > max %d pts", (int)spreadPts, InpMaxSpreadPts));
      return false;
   }
   return true;
}

int PF_TotalOpenPositions()
{
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i); if(t == 0) continue;
      long magic = PositionGetInteger(POSITION_MAGIC);
      if(magic == InpSD_Magic || magic == InpGS_Magic) n++;
   }
   return n;
}

bool PF_MaxPositionsOK(string tag)
{
   if(InpMaxOpenPositions <= 0) return true;
   if(PF_TotalOpenPositions() >= InpMaxOpenPositions)
   {
      DLog(DEBUG_NORMAL, tag, StringFormat("Entry BLOCKED: max open positions reached (%d/%d).", PF_TotalOpenPositions(), InpMaxOpenPositions));
      return false;
   }
   return true;
}

// Master gate every entry must pass, on top of the strategy's own signal
// logic and lot-size validation.
bool PF_CanEnter(string sym, string tag)
{
   if(!InpEnableEA) return false;
   if(g_dailyLocked) { DLog(DEBUG_NORMAL, tag, "Entry BLOCKED: daily protection lock (" + g_dailyLockReason + ")."); return false; }
   if(g_pfLocked)    { DLog(DEBUG_NORMAL, tag, "Entry BLOCKED: prop-firm protection lock (" + g_pfLockReason + ")."); return false; }
   if(!PF_SpreadOK(sym, tag)) return false;
   if(!PF_MaxPositionsOK(tag)) return false;
   return true;
}

//====================================================================
//  RISK SIZING (shared by both strategies)
//====================================================================
double PF_NormLot(string sym, double lots)
{
   double mn = SymbolInfoDouble(sym, SYMBOL_VOLUME_MIN);
   double mx = SymbolInfoDouble(sym, SYMBOL_VOLUME_MAX);
   double st = SymbolInfoDouble(sym, SYMBOL_VOLUME_STEP);
   if(st <= 0.0) st = 0.01;
   lots = MathFloor(lots / st) * st;
   return MathMin(MathMax(lots, mn), mx);
}

// Returns 0.0 on any failure -- caller must treat 0 as "cannot trade" and
// log the specific reason using the raw inputs (see callers below).
double PF_CalcLots(string sym, double entry, double sl, string tag)
{
   if(InpRiskMode == RISK_FIXED_LOT)
      return PF_NormLot(sym, InpFixedLot);

   double slDist = MathAbs(entry - sl);
   if(slDist <= 0.0)
   {
      DLog(DEBUG_ERRORS, tag, "Lot calc FAILED: SL distance is zero.");
      return 0.0;
   }

   double riskMoney = (InpRiskMode == RISK_FIXED_DOLLAR)
                        ? InpFixedDollarRisk
                        : AccountInfoDouble(ACCOUNT_EQUITY) * InpRiskPercent / 100.0;
   if(riskMoney <= 0.0)
   {
      DLog(DEBUG_ERRORS, tag, "Lot calc FAILED: computed risk amount <= 0.");
      return 0.0;
   }

   double tickVal  = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_VALUE);
   double tickSize = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
   if(tickVal <= 0.0 || tickSize <= 0.0)
   {
      DLog(DEBUG_ERRORS, tag, "Lot calc FAILED: broker returned invalid tick value/size for " + sym + ".");
      return 0.0;
   }

   double moneyPerLot = (slDist / tickSize) * tickVal;
   if(moneyPerLot <= 0.0)
   {
      DLog(DEBUG_ERRORS, tag, "Lot calc FAILED: computed money-per-lot <= 0.");
      return 0.0;
   }

   double rawLots = riskMoney / moneyPerLot;
   double lots = PF_NormLot(sym, rawLots);

   if(lots <= 0.0)
   {
      double mn = SymbolInfoDouble(sym, SYMBOL_VOLUME_MIN);
      double mx = SymbolInfoDouble(sym, SYMBOL_VOLUME_MAX);
      double st = SymbolInfoDouble(sym, SYMBOL_VOLUME_STEP);
      PrintFormat("[%s] Lot calculation failed:\n  Requested risk = %.2f\n  SL distance = %.5f\n  Calculated lot (raw) = %.4f\n  Broker minimum = %.2f\n  Broker maximum = %.2f\n  Lot step = %.2f",
                  tag, riskMoney, slDist, rawLots, mn, mx, st);
      return 0.0;
   }
   return lots;
}

//====================================================================
//  DAILY PROTECTION + PROP-FIRM ENGINE  (persists across restarts via
//  GlobalVariables, so a VPS/terminal restart mid-day does NOT reset
//  today's starting equity or silently unlock a breached account)
//====================================================================
void FlattenAllPositions()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i); if(t == 0) continue;
      long magic = PositionGetInteger(POSITION_MAGIC);
      if(magic != InpSD_Magic && magic != InpGS_Magic) continue;
      CTrade tr; tr.SetDeviationInPoints(InpSlippagePts);
      tr.PositionClose(t);
   }
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong t = OrderGetTicket(i); if(t == 0) continue;
      long magic = OrderGetInteger(ORDER_MAGIC);
      if(magic != InpSD_Magic && magic != InpGS_Magic) continue;
      CTrade tr; tr.OrderDelete(t);
   }
}

void InitPersistentState()
{
   string pfx = GVPrefix();

   // -- Prop-firm starting balance reference: captured ONCE, ever, per
   // account. Survives terminal/VPS restarts by design. --
   if(GlobalVariableCheck(pfx + "PFStartBal"))
   {
      g_pfStartBalance = GlobalVariableGet(pfx + "PFStartBal");
   }
   else
   {
      g_pfStartBalance = InpPF_ManualStartBalance ? InpPF_ManualStartBalance : AccountInfoDouble(ACCOUNT_BALANCE);
      GlobalVariableSet(pfx + "PFStartBal", g_pfStartBalance);
      DLog(DEBUG_NORMAL, "PropFirm", StringFormat("Starting balance reference captured: %.2f (this only happens once -- delete the '%s' Global Variable in MT5 to recapture).", g_pfStartBalance, pfx + "PFStartBal"));
   }

   g_pfLocked     = GlobalVariableCheck(pfx + "PFLocked") && (GlobalVariableGet(pfx + "PFLocked") > 0.5);
   if(g_pfLocked) g_pfLockReason = "restored from previous session";

   // -- Daily state: restored if it's still the same broker-day; a real
   // reset only happens on an actual date-key change (see UpdateDayState). --
   if(GlobalVariableCheck(pfx + "DayStamp"))
   {
      g_dayStamp        = (int)GlobalVariableGet(pfx + "DayStamp");
      g_dayStartEquity  = GlobalVariableGet(pfx + "DayStartEq");
      g_dayStartBalance = GlobalVariableGet(pfx + "DayStartBal");
      g_dailyLocked     = GlobalVariableCheck(pfx + "DayLocked") && (GlobalVariableGet(pfx + "DayLocked") > 0.5);
      if(g_dailyLocked) g_dailyLockReason = "restored from previous session";
   }
}

void SaveDailyState()
{
   string pfx = GVPrefix();
   GlobalVariableSet(pfx + "DayStamp",    (double)g_dayStamp);
   GlobalVariableSet(pfx + "DayStartEq",  g_dayStartEquity);
   GlobalVariableSet(pfx + "DayStartBal", g_dayStartBalance);
   GlobalVariableSet(pfx + "DayLocked",   g_dailyLocked ? 1.0 : 0.0);
}

void UpdateDayState()
{
   MqlDateTime dt; TimeToStruct(TimeCurrent(), dt);
   int stamp = dt.year * 10000 + dt.mon * 100 + dt.day;
   if(stamp != g_dayStamp)
   {
      g_dayStamp        = stamp;
      g_dayStartEquity  = AccountInfoDouble(ACCOUNT_EQUITY);
      g_dayStartBalance = AccountInfoDouble(ACCOUNT_BALANCE);
      g_dailyLocked     = false;
      g_dailyLockReason = "";
      SaveDailyState();
      DLog(DEBUG_NORMAL, "Daily", StringFormat("New trading day. Start equity=%.2f start balance=%.2f", g_dayStartEquity, g_dayStartBalance));
   }
}

void CheckDailyLossLimit()
{
   if(!InpUseDailyLossLimit || g_dailyLocked) return;
   if(g_dayStartEquity <= 0.0) return;
   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   double lossPct = (g_dayStartEquity - eq) / g_dayStartEquity * 100.0;
   if(lossPct >= InpDailyLossLimitPct)
   {
      g_dailyLocked = true;
      g_dailyLockReason = StringFormat("Daily loss limit %.1f%% reached", InpDailyLossLimitPct);
      SaveDailyState();
      PrintFormat("[Daily] DAILY LOSS LIMIT REACHED: current loss=%.2f%% limit=%.2f%% (equity=%.2f, day-start=%.2f). New trades blocked for the rest of today.",
                  lossPct, InpDailyLossLimitPct, eq, g_dayStartEquity);
   }
}

void CheckDailyProfitTarget()
{
   if(!InpUseDailyProfitTarget || g_dailyLocked) return;
   if(g_dayStartEquity <= 0.0) return;
   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   double gainPct = (eq - g_dayStartEquity) / g_dayStartEquity * 100.0;
   if(gainPct >= InpDailyProfitTargetPct)
   {
      g_dailyLocked = true;
      g_dailyLockReason = StringFormat("Daily profit target %.1f%% reached", InpDailyProfitTargetPct);
      SaveDailyState();
      PrintFormat("[Daily] DAILY PROFIT TARGET REACHED: current gain=%.2f%% target=%.2f%% (equity=%.2f, day-start=%.2f). New trades blocked for the rest of today.",
                  gainPct, InpDailyProfitTargetPct, eq, g_dayStartEquity);
   }
}

void CheckPropFirmProtection()
{
   if(!InpUsePropFirmProtection || g_pfLocked) return;
   if(g_pfStartBalance <= 0.0) return;

   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   string pfx = GVPrefix();

   // Overall drawdown from the starting balance reference (NOT daily --
   // this is the account's whole-life drawdown since the EA first ran).
   if(InpPF_MaxDrawdownPct > 0.0)
   {
      double ddPct = (g_pfStartBalance - eq) / g_pfStartBalance * 100.0;
      if(ddPct >= InpPF_MaxDrawdownPct)
      {
         g_pfLocked = true;
         g_pfLockReason = StringFormat("Max drawdown %.1f%% breached", InpPF_MaxDrawdownPct);
         GlobalVariableSet(pfx + "PFLocked", 1.0);
         PrintFormat("[PropFirm] MAX DRAWDOWN BREACHED: current DD=%.2f%% limit=%.2f%% (equity=%.2f, start balance ref=%.2f). Trading PERMANENTLY blocked until manually reset.",
                     ddPct, InpPF_MaxDrawdownPct, eq, g_pfStartBalance);
         if(InpPF_FlattenOnBreach)
         {
            FlattenAllPositions();
            Print("[PropFirm] All positions/orders flattened due to max drawdown breach.");
         }
         return;
      }
   }

   // Optional cash target -- blocks new entries only, does not flatten
   // (per spec: "stop opening new trades", profits are left to run/trail
   // via the strategy's own exits).
   if(InpUseCashTarget && InpCashTarget > 0.0)
   {
      double gain = eq - g_pfStartBalance;
      if(gain >= InpCashTarget)
      {
         g_pfLocked = true;
         g_pfLockReason = StringFormat("Cash target $%.0f reached", InpCashTarget);
         GlobalVariableSet(pfx + "PFLocked", 1.0);
         PrintFormat("[PropFirm] CASH TARGET REACHED: gain=%.2f target=%.2f (equity=%.2f, start balance ref=%.2f). New trades blocked.",
                     gain, InpCashTarget, eq, g_pfStartBalance);
      }
   }
}

//====================================================================
//  BASE STRATEGY CLASS
//====================================================================
class CStrategyBase
{
protected:
   string          m_sym;
   long            m_magic;
   ENUM_TIMEFRAMES m_tf;
   string          m_comment;
   string          m_name;
   bool            m_enabled;
   CTrade          m_trade;
   EStratStatus    m_status;
   string          m_statusMsg;
public:
   void BaseInit(string sym, long magic, ENUM_TIMEFRAMES tf, string comment, string name, bool enabled)
   {
      m_sym = sym; m_magic = magic; m_tf = tf; m_comment = comment; m_name = name; m_enabled = enabled;
      m_trade.SetExpertMagicNumber((ulong)magic);
      m_trade.SetDeviationInPoints(InpSlippagePts);
      if(m_sym != "") { SymbolSelect(m_sym, true); m_trade.SetTypeFillingBySymbol(m_sym); }
      m_status = enabled ? STAT_WAITING : STAT_DISABLED;
      m_statusMsg = "";
   }
   void SetStatus(EStratStatus s, string msg = "") { m_status = s; m_statusMsg = msg; }
   EStratStatus Status() const { return m_status; }
   string StatusText() const
   {
      switch(m_status)
      {
         case STAT_DISABLED:   return "DISABLED";
         case STAT_WAITING:    return "WAITING";
         case STAT_MONITORING: return "MONITORING";
         case STAT_SIGNAL:     return "SIGNAL " + m_statusMsg;
         case STAT_BLOCKED:    return "BLOCKED: " + m_statusMsg;
         case STAT_ACTIVE:     return "TRADE ACTIVE";
         case STAT_COOLDOWN:   return "COOLDOWN";
         case STAT_ERROR:      return "ERROR: " + m_statusMsg;
      }
      return "?";
   }

   bool   Active()    { return (m_enabled && m_sym != ""); }
   bool   IsEnabled()  { return m_enabled; }
   string Name()      { return m_name; }
   string Sym()       { return m_sym; }

   double Point_()  { return SymbolInfoDouble(m_sym, SYMBOL_POINT); }
   int    Digits_() { return (int)SymbolInfoInteger(m_sym, SYMBOL_DIGITS); }

   bool IsMarketOpen()
   {
      if((ENUM_SYMBOL_TRADE_MODE)SymbolInfoInteger(m_sym, SYMBOL_TRADE_MODE) == SYMBOL_TRADE_MODE_DISABLED) return false;
      datetime now = TimeCurrent(); MqlDateTime dt; TimeToStruct(now, dt);
      ENUM_DAY_OF_WEEK dow = (ENUM_DAY_OF_WEEK)dt.day_of_week;
      int tod = dt.hour * 3600 + dt.min * 60 + dt.sec;
      datetime f, t;
      for(uint s = 0; SymbolInfoSessionTrade(m_sym, dow, s, f, t); s++)
         if(tod >= (int)f && tod < (int)t) return true;
      return false;
   }
   int CountPositions()
   {
      int n = 0;
      for(int i = PositionsTotal() - 1; i >= 0; i--) { ulong tk = PositionGetTicket(i); if(tk == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) == m_sym && PositionGetInteger(POSITION_MAGIC) == m_magic) n++; }
      return n;
   }
   int CountPending()
   {
      int n = 0;
      for(int i = OrdersTotal() - 1; i >= 0; i--) { ulong tk = OrderGetTicket(i); if(tk == 0) continue;
         if(OrderGetString(ORDER_SYMBOL) == m_sym && OrderGetInteger(ORDER_MAGIC) == m_magic) n++; }
      return n;
   }
   bool HasActive() { return (CountPositions() > 0 || CountPending() > 0); }
   int PosDir()
   {
      for(int i = PositionsTotal() - 1; i >= 0; i--) { ulong tk = PositionGetTicket(i); if(tk == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) == m_sym && PositionGetInteger(POSITION_MAGIC) == m_magic)
            return (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? +1 : -1; }
      return 0;
   }
   double OpenPL()
   {
      double p = 0.0;
      for(int i = PositionsTotal() - 1; i >= 0; i--) { ulong tk = PositionGetTicket(i); if(tk == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) == m_sym && PositionGetInteger(POSITION_MAGIC) == m_magic)
            p += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP); }
      return p;
   }
   void DeleteMyPendings()
   {
      for(int i = OrdersTotal() - 1; i >= 0; i--) { ulong tk = OrderGetTicket(i); if(tk == 0) continue;
         if(OrderGetString(ORDER_SYMBOL) == m_sym && OrderGetInteger(ORDER_MAGIC) == m_magic) m_trade.OrderDelete(tk); }
   }
   void CloseMyPositions()
   {
      for(int i = PositionsTotal() - 1; i >= 0; i--) { ulong tk = PositionGetTicket(i); if(tk == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) == m_sym && PositionGetInteger(POSITION_MAGIC) == m_magic) m_trade.PositionClose(tk); }
   }
   void Flatten() { DeleteMyPendings(); CloseMyPositions(); }

   void LogOrderFailure(string tag)
   {
      uint rc = m_trade.ResultRetcode();
      PrintFormat("[%s] TRADE FAILED: retcode=%u (%s) | comment='%s' | requested price=%.5f | order=%I64u",
                  tag, rc, m_trade.ResultRetcodeDescription(), m_trade.ResultComment(),
                  m_trade.ResultPrice(), m_trade.ResultOrder());
   }
};

//====================================================================
//  STRATEGY 1: SMASHDAY  (logic ported unchanged from the reference
//  CSmashDay class -- only risk sizing, gating, status and logging
//  are new)
//====================================================================
class CSmashDay : public CStrategyBase
{
   double   m_reward; bool m_sar; EDirMode m_dir;
   bool     m_useBE; double m_beAct, m_beLock;
   bool     m_useATR; int m_atrP, m_hhvP; double m_atrMult; bool m_disableTPwithATR;
   datetime m_lastBar; int m_lastEntryDir; int m_atrHandle;
   bool     m_setupActive, m_setupBuy; double m_sE, m_sSL, m_sTP, m_sVol;
   bool     m_cancelPending;
   int      m_tradesToday, m_lossesToday;
   SPosState m_pos[];

public:
   void Init()
   {
      BaseInit(InpSD_Symbol, InpSD_Magic, InpSD_Timeframe, "SD_v1", "SmashDay", InpSD_Enable);
      m_reward = InpSD_Reward; m_sar = InpSD_UseStopReverse; m_dir = InpSD_TradeDir;
      m_useBE = InpSD_UseBreakeven; m_beAct = InpSD_BEActivateRR; m_beLock = InpSD_BELockRR;
      m_useATR = InpSD_UseATRTrail; m_atrP = InpSD_ATRPeriod; m_hhvP = InpSD_HHVPeriod; m_atrMult = InpSD_ATRMult;
      m_disableTPwithATR = InpSD_DisableTPWithATR;
      m_lastBar = (m_sym != "") ? iTime(m_sym, m_tf, 0) : 0;
      m_lastEntryDir = 0; m_atrHandle = INVALID_HANDLE;
      m_setupActive = false; m_cancelPending = false; ArrayResize(m_pos, 0);
      m_tradesToday = 0; m_lossesToday = 0;
      if(m_enabled && m_useATR && m_sym != "") m_atrHandle = iATR(m_sym, m_tf, m_atrP);
      if(m_sym == "" && m_enabled)
         Print("[SmashDay] WARNING: enabled with an EMPTY symbol -- it will never do anything. Check InpSD_Symbol.");
   }
   void Deinit() { if(m_atrHandle != INVALID_HANDLE) IndicatorRelease(m_atrHandle); }

   void Process()
   {
      if(!Active()) { SetStatus(STAT_DISABLED); return; }
      if(m_sar) CloseOppositeIfReversed();
      Sync();
      if(m_useBE) ApplyBE();
      if(m_useATR) ApplyATR();

      if(HasActive()) SetStatus(STAT_ACTIVE);
      else if(m_setupActive) SetStatus(STAT_SIGNAL, "armed");
      else SetStatus(STAT_MONITORING);

      if(m_cancelPending) { if(!TryCancelAll()) return; m_cancelPending = false; }
      if(m_setupActive) TrySubmit();

      datetime t = iTime(m_sym, m_tf, 0);
      if(t == m_lastBar) return;
      m_lastBar = t;
      OnNewBar();
   }

   double CalcTP(bool isLong, double entry, double range)
   {
      if(m_reward <= 0.0) return 0.0;
      if(m_useATR && m_disableTPwithATR) return 0.0;
      return isLong ? entry + m_reward * range : entry - m_reward * range;
   }

   void OnNewBar()
   {
      if(Bars(m_sym, m_tf) < 3)
      {
         DLog(DEBUG_VERBOSE, "SmashDay", "Setup check skipped: not enough bar history yet.");
         return;
      }
      m_cancelPending = true; m_setupActive = false;
      double sH = iHigh(m_sym, m_tf, 1), sL = iLow(m_sym, m_tf, 1), sC = iClose(m_sym, m_tf, 1);
      double yH = iHigh(m_sym, m_tf, 2), yL = iLow(m_sym, m_tf, 2);
      if(sH <= sL || sH <= 0.0)
      {
         DLog(DEBUG_ERRORS, "SmashDay", "Setup check skipped: invalid bar data.");
         return;
      }
      bool longS = (sC < yL), shortS = (sC > yH);
      double range = sH - sL;
      int pDir; double pVol; GetPos(pDir, pVol);

      if(!longS && !shortS)
      {
         DLog(DEBUG_VERBOSE, "SmashDay", "New bar: no breakout setup.");
         return;
      }
      if(longS && m_dir != DIR_SHORT_ONLY)
      {
         if(pDir != +1 && !(pDir == -1 && !m_sar))
         {
            double e = sH, sl = sL, tp = CalcTP(true, e, range);
            double v = CalcVol(+1, pDir, pVol, e, sl);
            if(v > 0.0) { Store(true, e, sl, tp, v); DLog(DEBUG_NORMAL, "SmashDay", StringFormat("Long setup armed: entry=%.5f SL=%.5f TP=%.5f vol=%.2f", e, sl, tp, v)); }
         }
         else DLog(DEBUG_NORMAL, "SmashDay", "Long setup found but blocked (existing opposite position, stop-reverse off).");
      }
      else if(shortS && m_dir != DIR_LONG_ONLY)
      {
         if(pDir != -1 && !(pDir == +1 && !m_sar))
         {
            double e = sL, sl = sH, tp = CalcTP(false, e, range);
            double v = CalcVol(-1, pDir, pVol, e, sl);
            if(v > 0.0) { Store(false, e, sl, tp, v); DLog(DEBUG_NORMAL, "SmashDay", StringFormat("Short setup armed: entry=%.5f SL=%.5f TP=%.5f vol=%.2f", e, sl, tp, v)); }
         }
         else DLog(DEBUG_NORMAL, "SmashDay", "Short setup found but blocked (existing opposite position, stop-reverse off).");
      }
   }
   void Store(bool buy, double e, double sl, double tp, double v)
   { m_setupActive = true; m_setupBuy = buy; m_sE = e; m_sSL = sl; m_sTP = tp; m_sVol = v; }

   void TrySubmit()
   {
      if(!IsMarketOpen()) { DLog(DEBUG_VERBOSE, "SmashDay", "Submit skipped: market closed."); return; }
      if(CountPending() > 0) return;   // previous stop order still working -- normal
      if(!PF_CanEnter(m_sym, "SmashDay")) { SetStatus(STAT_BLOCKED, "gate"); return; }

      double ask = SymbolInfoDouble(m_sym, SYMBOL_ASK), bid = SymbolInfoDouble(m_sym, SYMBOL_BID);
      double pt = Point_(); int dg = Digits_();
      double minDist = (double)SymbolInfoInteger(m_sym, SYMBOL_TRADE_STOPS_LEVEL) * pt;

      double price = NormalizeDouble(m_sE, dg), sl = NormalizeDouble(m_sSL, dg);
      double tp = (m_sTP > 0.0) ? NormalizeDouble(m_sTP, dg) : 0.0;
      if(m_setupBuy && price <= ask + minDist)
      { DLog(DEBUG_NORMAL, "SmashDay", "Setup cancelled: buy stop no longer above ask+minDist."); m_setupActive = false; return; }
      if(!m_setupBuy && price >= bid - minDist)
      { DLog(DEBUG_NORMAL, "SmashDay", "Setup cancelled: sell stop no longer below bid-minDist."); m_setupActive = false; return; }

      bool ok = m_setupBuy
                  ? m_trade.BuyStop(m_sVol, price, m_sym, sl, tp, ORDER_TIME_GTC, 0, m_comment)
                  : m_trade.SellStop(m_sVol, price, m_sym, sl, tp, ORDER_TIME_GTC, 0, m_comment);
      if(ok)
      {
         m_lastEntryDir = m_setupBuy ? +1 : -1;
         m_setupActive = false;
         PrintFormat("[SmashDay] %s stop placed: vol=%.2f @ %.5f SL=%.5f TP=%.5f", m_setupBuy ? "Buy" : "Sell", m_sVol, price, sl, tp);
         return;
      }
      LogOrderFailure("SmashDay");
      uint rc = m_trade.ResultRetcode();
      if(rc == 10018 || rc == 10006 || rc == 10004 || rc == 10021) return;   // retryable -- keep armed
      m_setupActive = false;
   }
   bool TryCancelAll() { DeleteMyPendings(); return (CountPending() == 0); }

   double CalcVol(int newDir, int pDir, double pVol, double e, double sl)
   {
      double lots = PF_CalcLots(m_sym, e, sl, "SmashDay"); if(lots <= 0.0) return 0.0;
      bool hedging = (AccountInfoInteger(ACCOUNT_MARGIN_MODE) == ACCOUNT_MARGIN_MODE_RETAIL_HEDGING);
      if(m_sar && !hedging && pDir != 0 && pDir != newDir) lots = PF_NormLot(m_sym, lots + pVol);
      return lots;
   }
   void GetPos(int &dir, double &vol)
   {
      dir = 0; vol = 0.0;
      for(int i = PositionsTotal() - 1; i >= 0; i--) { ulong t = PositionGetTicket(i); if(t == 0) continue;
         if(PositionGetInteger(POSITION_MAGIC) != m_magic || PositionGetString(POSITION_SYMBOL) != m_sym) continue;
         dir = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? +1 : -1; vol += PositionGetDouble(POSITION_VOLUME); }
   }
   void Sync()
   {
      for(int i = ArraySize(m_pos) - 1; i >= 0; i--)
         if(!PositionSelectByTicket(m_pos[i].ticket))
         { int sz = ArraySize(m_pos); for(int j = i; j < sz - 1; j++) m_pos[j] = m_pos[j + 1]; ArrayResize(m_pos, sz - 1); }
      for(int i = PositionsTotal() - 1; i >= 0; i--) { ulong tk = PositionGetTicket(i); if(tk == 0) continue;
         if(PositionGetInteger(POSITION_MAGIC) != m_magic || PositionGetString(POSITION_SYMBOL) != m_sym) continue;
         bool found = false; for(int j = 0; j < ArraySize(m_pos); j++) if(m_pos[j].ticket == tk) { found = true; break; }
         if(!found) { int sz = ArraySize(m_pos); ArrayResize(m_pos, sz + 1);
            m_pos[sz].ticket = tk; m_pos[sz].isLong = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
            m_pos[sz].entry = PositionGetDouble(POSITION_PRICE_OPEN);
            m_pos[sz].riskDist = MathAbs(PositionGetDouble(POSITION_PRICE_OPEN) - PositionGetDouble(POSITION_SL));
            m_pos[sz].be = false; } }
   }
   void ApplyBE()
   {
      for(int i = 0; i < ArraySize(m_pos); i++) { if(m_pos[i].be) continue;
         if(!PositionSelectByTicket(m_pos[i].ticket)) continue;
         double sl = PositionGetDouble(POSITION_SL), e = m_pos[i].entry, rD = m_pos[i].riskDist;
         double price = PositionGetDouble(POSITION_PRICE_CURRENT); int dg = Digits_();
         double actD = m_beAct * rD, lockD = m_beLock * rD; double newSL; bool reached;
         if(m_pos[i].isLong) { newSL = NormalizeDouble(e + lockD, dg); reached = (price >= e + actD); if(!reached || sl >= newSL) continue; }
         else { newSL = NormalizeDouble(e - lockD, dg); reached = (price <= e - actD); if(!reached || sl <= newSL) continue; }
         if(m_trade.PositionModify(m_pos[i].ticket, newSL, PositionGetDouble(POSITION_TP))) m_pos[i].be = true; }
   }
   void ApplyATR()
   {
      if(m_atrHandle == INVALID_HANDLE || ArraySize(m_pos) == 0) return;
      double a[1]; if(CopyBuffer(m_atrHandle, 0, 1, 1, a) < 1) return; double atr = a[0]; if(atr <= 0.0) return;
      int dg = Digits_(); double pt = Point_(); double minDist = (double)SymbolInfoInteger(m_sym, SYMBOL_TRADE_STOPS_LEVEL) * pt;
      double ask = SymbolInfoDouble(m_sym, SYMBOL_ASK), bid = SymbolInfoDouble(m_sym, SYMBOL_BID);
      for(int i = 0; i < ArraySize(m_pos); i++) { if(!PositionSelectByTicket(m_pos[i].ticket)) continue;
         double curSL = PositionGetDouble(POSITION_SL), curTP = PositionGetDouble(POSITION_TP), newSL;
         if(m_pos[i].isLong) { double hhv = 0.0; for(int b = 1; b <= m_hhvP; b++) { double h = iHigh(m_sym, m_tf, b); if(h > hhv) hhv = h; }
            newSL = NormalizeDouble(hhv - m_atrMult * atr, dg); if(newSL <= curSL) continue; if(newSL >= bid - minDist) continue; }
         else { double llv = DBL_MAX; for(int b = 1; b <= m_hhvP; b++) { double l = iLow(m_sym, m_tf, b); if(l < llv) llv = l; }
            newSL = NormalizeDouble(llv + m_atrMult * atr, dg); if(newSL >= curSL) continue; if(newSL <= ask + minDist) continue; }
         m_trade.PositionModify(m_pos[i].ticket, newSL, curTP); }
   }
   void CloseOppositeIfReversed()
   {
      if(m_lastEntryDir == 0) return;
      bool haveNew = false;
      for(int i = PositionsTotal() - 1; i >= 0; i--) { ulong t = PositionGetTicket(i); if(t == 0) continue;
         if(PositionGetInteger(POSITION_MAGIC) != m_magic || PositionGetString(POSITION_SYMBOL) != m_sym) continue;
         int d = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? +1 : -1; if(d == m_lastEntryDir) { haveNew = true; break; } }
      if(!haveNew) return;
      for(int i = PositionsTotal() - 1; i >= 0; i--) { ulong t = PositionGetTicket(i); if(t == 0) continue;
         if(PositionGetInteger(POSITION_MAGIC) != m_magic || PositionGetString(POSITION_SYMBOL) != m_sym) continue;
         int d = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? +1 : -1; if(d != m_lastEntryDir) m_trade.PositionClose(t); }
   }
   void OnDealClosed(double netProfit) { m_tradesToday++; if(netProfit < 0.0) m_lossesToday++; }
   int    TradesToday()  { return m_tradesToday; }
   int    LossesToday()  { return m_lossesToday; }
};

//====================================================================
//  STRATEGY 2: GOLDSPRING (logic ported unchanged from the reference
//  CGoldSpring class)
//====================================================================
class CGoldSpring : public CStrategyBase
{
   bool     m_long, m_short; double m_rr; bool m_brkInDir, m_reqBeyond;
   bool     m_cancelRetest; int m_expiryBars; bool m_oneTrade;
   bool     m_mon, m_tue, m_wed, m_thu, m_fri; datetime m_lastBar;
   int      m_tradesToday, m_lossesToday;

public:
   void Init()
   {
      BaseInit(InpGS_Symbol, InpGS_Magic, InpGS_Timeframe, "GS_v1", "GoldSpring", InpGS_Enable);
      m_long = InpGS_EnableLongs; m_short = InpGS_EnableShorts; m_rr = InpGS_RR;
      m_brkInDir = InpGS_BreakoutInDir; m_reqBeyond = InpGS_RequireCloseBeyond;
      m_cancelRetest = InpGS_CancelOnRetest; m_expiryBars = InpGS_ExpiryBars; m_oneTrade = InpGS_OneTradeAtTime;
      m_mon = InpGS_TradeMon; m_tue = InpGS_TradeTue; m_wed = InpGS_TradeWed; m_thu = InpGS_TradeThu; m_fri = InpGS_TradeFri;
      m_lastBar = (m_sym != "") ? iTime(m_sym, m_tf, 0) : 0;
      m_tradesToday = 0; m_lossesToday = 0;
      if(m_sym == "" && m_enabled)
         Print("[GoldSpring] WARNING: enabled with an EMPTY symbol -- it will never do anything. Check InpGS_Symbol.");
   }

   bool DayAllowed()
   {
      MqlDateTime dt; TimeToStruct(TimeCurrent(), dt);
      switch(dt.day_of_week) { case 1: return m_mon; case 2: return m_tue; case 3: return m_wed;
                                case 4: return m_thu; case 5: return m_fri; default: return false; }
   }

   void Process()
   {
      if(!Active()) { SetStatus(STAT_DISABLED); return; }
      ManagePending();

      if(HasActive()) SetStatus(STAT_ACTIVE);
      else if(!DayAllowed()) SetStatus(STAT_COOLDOWN, "weekday off");
      else SetStatus(STAT_MONITORING);

      datetime t = iTime(m_sym, m_tf, 0); if(t == m_lastBar) return; m_lastBar = t;
      if(Bars(m_sym, m_tf) < 5) { DLog(DEBUG_VERBOSE, "GoldSpring", "Entry checks skipped: not enough bar history yet."); return; }
      if(m_long) TryLong();
      if(m_short) TryShort();
   }

   void ManagePending()
   {
      double bid = SymbolInfoDouble(m_sym, SYMBOL_BID), ask = SymbolInfoDouble(m_sym, SYMBOL_ASK);
      for(int i = OrdersTotal() - 1; i >= 0; i--) { ulong tk = OrderGetTicket(i); if(tk == 0) continue;
         if(OrderGetString(ORDER_SYMBOL) != m_sym || OrderGetInteger(ORDER_MAGIC) != m_magic) continue;
         ENUM_ORDER_TYPE ot = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
         bool bs = (ot == ORDER_TYPE_BUY_STOP), ss = (ot == ORDER_TYPE_SELL_STOP); if(!bs && !ss) continue;
         if(m_cancelRetest) { double lvl = OrderGetDouble(ORDER_SL); bool re = false;
            if(bs && lvl > 0.0 && bid <= lvl) re = true; if(ss && lvl > 0.0 && ask >= lvl) re = true;
            if(re) { DLog(DEBUG_NORMAL, "GoldSpring", StringFormat("Cancelling pending #%d - retest.", (int)tk)); m_trade.OrderDelete(tk); continue; } }
         if(m_expiryBars > 0) { long secs = PeriodSeconds(m_tf); long el = (long)(TimeCurrent() - (datetime)OrderGetInteger(ORDER_TIME_SETUP));
            if(secs > 0 && el >= secs * m_expiryBars) { DLog(DEBUG_NORMAL, "GoldSpring", StringFormat("Cancelling pending #%d - expired.", (int)tk)); m_trade.OrderDelete(tk); } } }
   }

   void TryLong()
   {
      if(m_oneTrade && HasActive()) { DLog(DEBUG_VERBOSE, "GoldSpring", "Long check skipped: oneTradeAtTime, position/pending exists."); return; }
      if(!DayAllowed()) { DLog(DEBUG_VERBOSE, "GoldSpring", "Long check skipped: weekday not allowed."); return; }

      double refLow = iLow(m_sym, m_tf, 3);
      double bL = iLow(m_sym, m_tf, 2), bO = iOpen(m_sym, m_tf, 2), bC = iClose(m_sym, m_tf, 2);
      double cH = iHigh(m_sym, m_tf, 1), cL = iLow(m_sym, m_tf, 1), cO = iOpen(m_sym, m_tf, 1), cC = iClose(m_sym, m_tf, 1);
      if(!(bL < refLow)) return;
      if(m_brkInDir && !(bC < bO)) return;
      if(m_reqBeyond && !(bC < refLow)) return;
      if(!(cC > cO)) return;
      if(!(cC > refLow)) return;

      double entry = cH, rangeLow = MathMin(bL, cL), risk = entry - rangeLow;
      if(risk <= 0.0) { DLog(DEBUG_ERRORS, "GoldSpring", "Long setup rejected: degenerate risk distance."); return; }
      int dg = Digits_();
      double sl = NormalizeDouble(rangeLow, dg), tp = NormalizeDouble(entry + m_rr * risk, dg);
      entry = NormalizeDouble(entry, dg);

      double ask = SymbolInfoDouble(m_sym, SYMBOL_ASK);
      double minDist = (double)SymbolInfoInteger(m_sym, SYMBOL_TRADE_STOPS_LEVEL) * Point_();
      if(entry <= ask + minDist) { DLog(DEBUG_NORMAL, "GoldSpring", "Long setup rejected: entry too close to ask."); return; }

      double lots = PF_CalcLots(m_sym, entry, sl, "GoldSpring");
      if(lots <= 0.0) return;   // PF_CalcLots already logged why

      if(!PF_CanEnter(m_sym, "GoldSpring")) { SetStatus(STAT_BLOCKED, "gate"); return; }

      m_trade.SetExpertMagicNumber((ulong)m_magic);
      m_trade.SetDeviationInPoints(InpSlippagePts);
      bool ok = m_trade.BuyStop(lots, entry, m_sym, sl, tp, ORDER_TIME_GTC, 0, m_comment);
      if(ok) PrintFormat("[GoldSpring] Buy stop placed: vol=%.2f @ %.5f SL=%.5f TP=%.5f", lots, entry, sl, tp);
      else   LogOrderFailure("GoldSpring");
   }

   void TryShort()
   {
      if(m_oneTrade && HasActive()) { DLog(DEBUG_VERBOSE, "GoldSpring", "Short check skipped: oneTradeAtTime, position/pending exists."); return; }
      if(!DayAllowed()) { DLog(DEBUG_VERBOSE, "GoldSpring", "Short check skipped: weekday not allowed."); return; }

      double refHigh = iHigh(m_sym, m_tf, 3);
      double bH = iHigh(m_sym, m_tf, 2), bO = iOpen(m_sym, m_tf, 2), bC = iClose(m_sym, m_tf, 2);
      double cH = iHigh(m_sym, m_tf, 1), cL = iLow(m_sym, m_tf, 1), cO = iOpen(m_sym, m_tf, 1), cC = iClose(m_sym, m_tf, 1);
      if(!(bH > refHigh)) return;
      if(m_brkInDir && !(bC > bO)) return;
      if(m_reqBeyond && !(bC > refHigh)) return;
      if(!(cC < cO)) return;
      if(!(cC < refHigh)) return;

      double entry = cL, rangeHigh = MathMax(bH, cH), risk = rangeHigh - entry;
      if(risk <= 0.0) { DLog(DEBUG_ERRORS, "GoldSpring", "Short setup rejected: degenerate risk distance."); return; }
      int dg = Digits_();
      double sl = NormalizeDouble(rangeHigh, dg), tp = NormalizeDouble(entry - m_rr * risk, dg);
      entry = NormalizeDouble(entry, dg);

      double bid = SymbolInfoDouble(m_sym, SYMBOL_BID);
      double minDist = (double)SymbolInfoInteger(m_sym, SYMBOL_TRADE_STOPS_LEVEL) * Point_();
      if(entry >= bid - minDist) { DLog(DEBUG_NORMAL, "GoldSpring", "Short setup rejected: entry too close to bid."); return; }

      double lots = PF_CalcLots(m_sym, entry, sl, "GoldSpring");
      if(lots <= 0.0) return;

      if(!PF_CanEnter(m_sym, "GoldSpring")) { SetStatus(STAT_BLOCKED, "gate"); return; }

      m_trade.SetExpertMagicNumber((ulong)m_magic);
      m_trade.SetDeviationInPoints(InpSlippagePts);
      bool ok = m_trade.SellStop(lots, entry, m_sym, sl, tp, ORDER_TIME_GTC, 0, m_comment);
      if(ok) PrintFormat("[GoldSpring] Sell stop placed: vol=%.2f @ %.5f SL=%.5f TP=%.5f", lots, entry, sl, tp);
      else   LogOrderFailure("GoldSpring");
   }
   void OnDealClosed(double netProfit) { m_tradesToday++; if(netProfit < 0.0) m_lossesToday++; }
   int    TradesToday() { return m_tradesToday; }
   int    LossesToday() { return m_lossesToday; }
};

//====================================================================
//  INSTANCES
//====================================================================
CSmashDay   g_sd;
CGoldSpring g_gs;

//====================================================================
//  DASHBOARD  (dark card, colour-coded status, real-time)
//====================================================================
#define DB_BG   C'24,26,32'
#define DB_CARD C'30,33,41'
#define DB_BORD C'62,66,78'
#define DB_TXT  C'222,226,232'
#define DB_MUT  C'150,156,168'
#define DB_GRN  C'82,214,120'
#define DB_RED  C'236,92,92'
#define DB_AMB  C'240,182,72'
#define DB_ACC  C'92,150,240'

void DBRect(string n, int x, int y, int w, int h, color bg, color bord)
{
   if(ObjectFind(0, n) < 0) ObjectCreate(0, n, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, n, OBJPROP_CORNER, InpDashCorner);
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, x); ObjectSetInteger(0, n, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, n, OBJPROP_XSIZE, w); ObjectSetInteger(0, n, OBJPROP_YSIZE, h);
   ObjectSetInteger(0, n, OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, n, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, n, OBJPROP_COLOR, bord);
   ObjectSetInteger(0, n, OBJPROP_BACK, false);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
}
void DBText(string n, int x, int y, string txt, color clr, int size)
{
   if(ObjectFind(0, n) < 0) ObjectCreate(0, n, OBJ_LABEL, 0, 0, 0);
   ObjectSetInteger(0, n, OBJPROP_CORNER, InpDashCorner);
   ObjectSetInteger(0, n, OBJPROP_ANCHOR, ANCHOR_LEFT_UPPER);
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, x); ObjectSetInteger(0, n, OBJPROP_YDISTANCE, y);
   ObjectSetString(0, n, OBJPROP_TEXT, txt);
   ObjectSetInteger(0, n, OBJPROP_COLOR, clr);
   ObjectSetString(0, n, OBJPROP_FONT, "Consolas");
   ObjectSetInteger(0, n, OBJPROP_FONTSIZE, size);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
}
color StatusColor(EStratStatus s)
{
   switch(s)
   {
      case STAT_ACTIVE:     return DB_GRN;
      case STAT_SIGNAL:     return DB_AMB;
      case STAT_MONITORING: return DB_ACC;
      case STAT_BLOCKED:    return DB_RED;
      case STAT_ERROR:      return DB_RED;
      case STAT_DISABLED:   return DB_MUT;
      case STAT_COOLDOWN:   return DB_MUT;
   }
   return DB_MUT;
}
void StratRow(int idx, int x, int y, CStrategyBase &strat)
{
   string tag = "DB_s" + (string)idx + "_";
   color sc = StatusColor(strat.Status());
   string dot = (strat.Status() == STAT_ACTIVE || strat.Status() == STAT_SIGNAL) ? "[*]" : "[ ]";
   DBText(tag + "n", x, y, StringFormat("%-10s", strat.Name()), DB_TXT, 9);
   DBText(tag + "sym", x + 90, y, StringFormat("%-9s", strat.Sym()), DB_MUT, 9);
   DBText(tag + "st", x + 172, y, dot + " " + strat.StatusText(), sc, 9);
   double pl = strat.OpenPL();
   DBText(tag + "pl", x + 172, y + 13, StringFormat("P/L %8.2f", pl), pl >= 0 ? DB_GRN : DB_RED, 9);
}

void UpdateDashboard()
{
   int X = InpDashX, Y = InpDashY, W = 330;
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   double eq  = AccountInfoDouble(ACCOUNT_EQUITY);
   double freeMargin = AccountInfoDouble(ACCOUNT_MARGIN_FREE);
   double dayPL = eq - g_dayStartEquity;
   double dayPLpct = (g_dayStartEquity > 0.0) ? dayPL / g_dayStartEquity * 100.0 : 0.0;

   DBRect("DB_card", X, Y, W, 330, DB_CARD, DB_BORD);
   DBRect("DB_title", X, Y, W, 22, DB_ACC, DB_ACC);
   DBText("DB_ttl", X + 10, Y + 4, "SMASHDAY + GOLDSPRING  EA", (color)C'12,16,24', 10);

   int cx = X + 14, yy = Y + 32, st = 16;

   DBText("DB_hdrA", cx, yy, "ACCOUNT", DB_MUT, 9); yy += st;
   DBText("DB_bal", cx, yy, StringFormat("Balance      %12.2f", bal), DB_TXT, 9); yy += st;
   DBText("DB_eq", cx, yy, StringFormat("Equity       %12.2f", eq), DB_TXT, 9); yy += st;
   DBText("DB_fm", cx, yy, StringFormat("Free Margin  %12.2f", freeMargin), DB_TXT, 9); yy += st + 4;

   DBText("DB_hdrT", cx, yy, "TODAY", DB_MUT, 9); yy += st;
   DBText("DB_dpl", cx, yy, StringFormat("Day P/L      %11.2f (%.2f%%)", dayPL, dayPLpct), dayPL >= 0 ? DB_GRN : DB_RED, 9); yy += st;
   string dlText = InpUseDailyLossLimit ? StringFormat("Loss limit   %.1f%%", InpDailyLossLimitPct) : "Loss limit   off";
   DBText("DB_dl", cx, yy, dlText, DB_MUT, 9); yy += st;
   string dpText = InpUseDailyProfitTarget ? StringFormat("Profit target %.1f%%", InpDailyProfitTargetPct) : "Profit target off";
   DBText("DB_dp", cx, yy, dpText, DB_MUT, 9); yy += st;
   DBText("DB_dstat", cx, yy, g_dailyLocked ? ("DAILY LOCK: " + g_dailyLockReason) : "Daily status: active", g_dailyLocked ? DB_RED : DB_GRN, 9); yy += st + 4;

   DBText("DB_hdrR", cx, yy, "RISK", DB_MUT, 9); yy += st;
   string riskTxt = (InpRiskMode == RISK_FIXED_LOT) ? StringFormat("Fixed lot %.2f", InpFixedLot) :
                    (InpRiskMode == RISK_FIXED_DOLLAR) ? StringFormat("Fixed $ risk %.0f", InpFixedDollarRisk) :
                    StringFormat("Risk %% equity %.2f%%", InpRiskPercent);
   DBText("DB_risk", cx, yy, riskTxt, DB_TXT, 9); yy += st + 4;

   DBText("DB_hdrP", cx, yy, "PROP FIRM", DB_MUT, 9); yy += st;
   if(InpUsePropFirmProtection)
   {
      double ddPct = (g_pfStartBalance > 0.0) ? (g_pfStartBalance - eq) / g_pfStartBalance * 100.0 : 0.0;
      DBText("DB_pfdd", cx, yy, StringFormat("Drawdown %.2f%% / %.1f%%", ddPct, InpPF_MaxDrawdownPct), DB_TXT, 9); yy += st;
      DBText("DB_pfstat", cx, yy, g_pfLocked ? ("LOCKED: " + g_pfLockReason) : "Prop status: active", g_pfLocked ? DB_RED : DB_GRN, 9); yy += st;
   }
   else
   {
      DBText("DB_pfoff", cx, yy, "Prop firm protection: off", DB_MUT, 9); yy += st;
   }
   yy += 4;

   long spreadSD = (g_sd.Sym() != "") ? SymbolInfoInteger(g_sd.Sym(), SYMBOL_SPREAD) : 0;
   DBText("DB_hdrTr", cx, yy, "TRADING", DB_MUT, 9); yy += st;
   DBText("DB_spr", cx, yy, StringFormat("Spread now %d pts (max %d, %s)", (int)spreadSD, InpMaxSpreadPts, InpUseSpreadFilter ? "on" : "off"), DB_TXT, 9); yy += st;
   DBText("DB_pos", cx, yy, StringFormat("Open positions %d / %s", PF_TotalOpenPositions(), InpMaxOpenPositions > 0 ? (string)InpMaxOpenPositions : "no cap"), DB_TXT, 9); yy += st + 4;

   DBRect("DB_div", cx, yy, W - 28, 1, DB_BORD, DB_BORD); yy += 8;
   StratRow(1, cx, yy, g_sd); yy += st + 15;
   StratRow(2, cx, yy, g_gs);
}

//====================================================================
//  DEAL-CLOSE ROUTING (for per-strategy trades-today/losses-today)
//====================================================================
void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &request, const MqlTradeResult &result)
{
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD) return;
   ulong dealTicket = trans.deal;
   if(!HistoryDealSelect(dealTicket)) return;
   if((int)HistoryDealGetInteger(dealTicket, DEAL_ENTRY) != DEAL_ENTRY_OUT) return;

   long magic = (long)HistoryDealGetInteger(dealTicket, DEAL_MAGIC);
   double profit = HistoryDealGetDouble(dealTicket, DEAL_PROFIT) + HistoryDealGetDouble(dealTicket, DEAL_SWAP) + HistoryDealGetDouble(dealTicket, DEAL_COMMISSION);

   if(magic == InpSD_Magic) g_sd.OnDealClosed(profit);
   else if(magic == InpGS_Magic) g_gs.OnDealClosed(profit);
}

//====================================================================
//  ORCHESTRATION
//====================================================================
int OnInit()
{
   InitPersistentState();
   g_sd.Init();
   g_gs.Init();
   UpdateDayState();
   PrintFormat("SmashDay+GoldSpring EA initialized. EA=%s | RiskMode=%d | SD=%s(%s) GS=%s(%s) | PropFirm=%s | DailyLoss=%s DailyProfit=%s",
               InpEnableEA ? "ON" : "OFF", (int)InpRiskMode,
               InpSD_Enable ? InpSD_Symbol : "off", InpSD_Enable ? "on" : "off",
               InpGS_Enable ? InpGS_Symbol : "off", InpGS_Enable ? "on" : "off",
               InpUsePropFirmProtection ? "on" : "off",
               InpUseDailyLossLimit ? "on" : "off", InpUseDailyProfitTarget ? "on" : "off");
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   g_sd.Deinit();
   if(InpShowDash) ObjectsDeleteAll(0, "DB_");
}

void ProcessAll()
{
   if(g_busy) return;
   g_busy = true;

   UpdateDayState();
   CheckDailyLossLimit();
   CheckDailyProfitTarget();
   CheckPropFirmProtection();

   if(InpEnableEA)
   {
      g_sd.Process();
      g_gs.Process();
   }

   if(InpShowDash) UpdateDashboard();
   g_busy = false;
}

void OnTick() { ProcessAll(); }
//+------------------------------------------------------------------+
