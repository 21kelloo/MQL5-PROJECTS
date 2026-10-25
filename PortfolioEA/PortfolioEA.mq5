//+------------------------------------------------------------------+
//| PortfolioEA.mq5                                                  |
//| Single production MQL5 EA packaging four strategy families:        |
//|   - Three finalized ORB trials (Trial 39 / 16 / 6), NAS100/USTEC     |
//|   - VWAP Pullback, NAS100/USTEC                                     |
//|   - SmashDay (Larry Williams breakout + SAR), gold                   |
//|   - GoldSpring Turtle Soup (false-breakout reversal), gold           |
//| Any combination can run at once -- see PortfolioEA_README.md for     |
//| the full technical writeup.                                          |
//|                                                                       |
//| Every strategy-defining parameter (session, entry/exit logic,         |
//| SL/TP, trade limits) is HARDCODED inside each Strategies\*.mqh file -- |
//| there is no `input` for any of it, by design, so a tested strategy     |
//| can never be accidentally changed via the Inputs dialog or a .set       |
//| file. Only strategy SELECTION, the gold SYMBOL (a broker/environment    |
//| mapping concern, not a strategy parameter), and portfolio-level          |
//| RISK/SAFETY settings are exposed below.                                   |
//+------------------------------------------------------------------+
#property copyright "Portfolio EA"
#property version   "1.10"
#property description "Portfolio EA: ORB Trial39/16/6 + VWAP Pullback + SmashDay + GoldSpring -- run independently or together"
#property strict

#include "Core\Types.mqh"
#include "Core\MagicNumbers.mqh"
#include "Risk\RiskManager.mqh"
#include "Strategies\ORB_Engine.mqh"
#include "Strategies\ORB_TrialParams.mqh"
#include "Strategies\VWAP_PullbackEngine.mqh"
#include "Strategies\SmashDayEngine.mqh"
#include "Strategies\GoldSpringEngine.mqh"
#include "Dashboard\Dashboard.mqh"
// Logging\TradeLog.mqh is pulled in transitively by the strategy engines.

//====================================================================
// INPUTS -- strategy SELECTION + symbol mapping + portfolio RISK/SAFETY
// only. No strategy-defining value (session, SL/TP, filters, trade
// limits) is ever an input -- see the header comment above.
//====================================================================
input group "=== Strategy Selection (any combination) ==="
input bool          InpEnableOrb       = true;         // Run the selected ORB trial
input EOrbVariant   InpOrbVariant      = ORB_TRIAL_39;  // Which finalized ORB trial (only matters if InpEnableOrb)
input bool          InpEnableVwap      = true;          // Run VWAP Pullback
input bool          InpEnableSmashDay  = false;          // Run SmashDay (gold)
input bool          InpEnableGoldSpring= false;           // Run GoldSpring Turtle Soup (gold)

input group "=== Gold Symbol (SmashDay / GoldSpring only -- environment mapping, not a strategy parameter) ==="
input string InpSD_Symbol = "XAUUSD";   // SmashDay's trading symbol -- verify this matches your broker's gold ticker
input string InpGS_Symbol = "XAUUSD";   // GoldSpring's trading symbol -- verify this matches your broker's gold ticker

input group "=== Position Sizing (applies to whichever strategy is trading) ==="
input ERiskMode InpRiskMode         = RISK_FIXED_LOTS;   // Fixed lots / Fixed $ risk / % equity risk
input double    InpFixedLots        = 1.0;                // Used when InpRiskMode = RISK_FIXED_LOTS
input double    InpFixedDollarRisk  = 500.0;               // Used when InpRiskMode = RISK_FIXED_DOLLAR
input double    InpRiskPercent      = 1.0;                  // Used when InpRiskMode = RISK_PERCENT_EQUITY
input int       InpDeviationPoints  = 30;                    // Max slippage, broker points

input group "=== Portfolio Safety Controls (gate signals only -- never alter them, EXCEPT the flatten below) ==="
input bool InpTradingEnabled           = true;    // Kill switch
input int  InpMaxOpenPositions         = 4;        // Across ALL strategies combined (0 = no cap)
input double InpMaxPortfolioRiskPct    = 5.0;       // Max sum of OPEN-POSITION risk, % of equity (0 = no cap)

input group "--- Daily Loss Limit (resets every day; blocks NEW trades for the rest of that day only) ---"
input double InpDailyLossLimitPct      = 5.0;   // Daily loss limit, % of day-start equity (0 = no cap)
input double InpDailyLossLimitMoney    = 0.0;    // Daily loss limit, $ amount (0 = no cap) -- whichever of Pct/Money trips first wins

input group "--- Max Total Drawdown (STATIC from starting equity at attach, not a trailing peak; PERMANENTLY blocks ALL new trades once breached -- like a real prop-firm eval failing) ---"
input double InpMaxTotalDrawdownPct    = 0.0;   // Max total drawdown, % below STARTING equity (0 = no cap)
input double InpMaxTotalDrawdownMoney  = 0.0;    // Max total drawdown, $ amount below STARTING equity (0 = no cap)

input int  InpMaxTradesPerDayPortfolio = 0;           // Across ALL strategies combined (0 = no cap; each strategy still has its own per-strategy cap)
input bool InpFlattenOnLimitBreach     = false;        // Optional: also FORCE-CLOSE every open position + cancel every pending order the instant EITHER limit above is breached (not just block new entries) -- for prop-firm-style hard rules where a still-open position bleeding past the limit would blow the account

//====================================================================
// GLOBALS
//====================================================================
CRiskManager           g_risk;
COrbEngine             g_orb;
CVwapPullbackEngine     g_vwap;
CSmashDayEngine          g_smashDay;
CGoldSpringEngine         g_goldSpring;

bool g_orbActive   = false;
bool g_vwapActive  = false;
bool g_sdActive    = false;
bool g_gsActive    = false;

//+------------------------------------------------------------------+
int OnInit()
{
   g_orbActive  = InpEnableOrb;
   g_vwapActive = InpEnableVwap;
   g_sdActive   = InpEnableSmashDay && InpSD_Symbol != "";
   g_gsActive   = InpEnableGoldSpring && InpGS_Symbol != "";

   if(InpEnableSmashDay && InpSD_Symbol == "")
      PrintFormat("[PortfolioEA] WARNING: SmashDay enabled but InpSD_Symbol is empty -- staying inactive.");
   if(InpEnableGoldSpring && InpGS_Symbol == "")
      PrintFormat("[PortfolioEA] WARNING: GoldSpring enabled but InpGS_Symbol is empty -- staying inactive.");

   // ORB_TrialParams.mqh's factory picks exactly one trial magic at
   // runtime; listing all 3 here is harmless (inactive trials never have
   // positions) and keeps the portfolio-wide cap correct across a trial
   // switch. Gold magics included regardless of enable state for the
   // same reason.
   ulong allMagics[6] = {MAGIC_ORB_TRIAL39, MAGIC_ORB_TRIAL16, MAGIC_ORB_TRIAL6, MAGIC_VWAP_PB, MAGIC_SMASHDAY, MAGIC_GOLDSPRING};
   g_risk.Init(allMagics, InpTradingEnabled, InpMaxOpenPositions, InpMaxPortfolioRiskPct,
               InpDailyLossLimitPct, InpDailyLossLimitMoney,
               InpMaxTotalDrawdownPct, InpMaxTotalDrawdownMoney,
               InpMaxTradesPerDayPortfolio, InpFlattenOnLimitBreach, InpDeviationPoints);

   if(g_orbActive)
   {
      SOrbTrialParams p = GetOrbParamsForVariant(InpOrbVariant);
      g_orb.Init(p, _Symbol, GetPointer(g_risk), InpRiskMode, InpFixedLots, InpFixedDollarRisk,
                 InpRiskPercent, InpDeviationPoints);
      PrintFormat("[PortfolioEA] ORB active: %s (magic %d, symbol %s)", p.label, (long)p.magic, _Symbol);
   }
   if(g_vwapActive)
   {
      g_vwap.Init(_Symbol, GetPointer(g_risk), InpRiskMode, InpFixedLots, InpFixedDollarRisk,
                  InpRiskPercent, InpDeviationPoints);
      PrintFormat("[PortfolioEA] VWAP Pullback active (magic %d, symbol %s)", (long)MAGIC_VWAP_PB, _Symbol);
   }
   if(g_sdActive)
   {
      g_smashDay.Init(InpSD_Symbol, GetPointer(g_risk), InpRiskMode, InpFixedLots, InpFixedDollarRisk,
                       InpRiskPercent, InpDeviationPoints);
      PrintFormat("[PortfolioEA] SmashDay active (magic %d, symbol %s)", (long)MAGIC_SMASHDAY, InpSD_Symbol);
   }
   if(g_gsActive)
   {
      g_goldSpring.Init(InpGS_Symbol, GetPointer(g_risk), InpRiskMode, InpFixedLots, InpFixedDollarRisk,
                         InpRiskPercent, InpDeviationPoints);
      PrintFormat("[PortfolioEA] GoldSpring active (magic %d, symbol %s)", (long)MAGIC_GOLDSPRING, InpGS_Symbol);
   }

   Dash_Create();
   PrintFormat("[PortfolioEA] Initialized. ORB=%s VWAP=%s SmashDay=%s GoldSpring=%s",
               g_orbActive?"on":"off", g_vwapActive?"on":"off", g_sdActive?"on":"off", g_gsActive?"on":"off");
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   if(g_sdActive) g_smashDay.Deinit();
   Dash_Destroy();
}

//+------------------------------------------------------------------+
void OnTick()
{
   g_risk.OnTick();

   if(g_orbActive)  g_orb.OnTick();
   if(g_vwapActive) g_vwap.OnTick();
   if(g_sdActive)   g_smashDay.OnTick();
   if(g_gsActive)   g_goldSpring.OnTick();

   if(!(bool)MQLInfoInteger(MQL_OPTIMIZATION))
      Dash_Update(_Symbol, InpOrbVariant, g_orbActive, g_vwapActive, g_sdActive, g_gsActive,
                  g_orb, g_vwap, g_smashDay, g_goldSpring, g_risk);
}

//+------------------------------------------------------------------+
//| Routes each closed deal to the engine whose magic number owns it, |
//| across WHATEVER symbol that deal was on (SmashDay/GoldSpring's      |
//| gold deals are never on _Symbol, unlike ORB/VWAP) -- magic number    |
//| membership alone identifies ownership, which is also the isolation   |
//| guarantee in practice: a deal closed under one strategy's magic can   |
//| only ever update THAT strategy's daily loss-count / realized-P&L      |
//| state.                                                                  |
//+------------------------------------------------------------------+
void OnTradeTransaction(const MqlTradeTransaction &trans,
                         const MqlTradeRequest &request,
                         const MqlTradeResult &result)
{
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD) return;

   ulong dealTicket = trans.deal;
   if(!HistoryDealSelect(dealTicket)) return;
   if((int)HistoryDealGetInteger(dealTicket, DEAL_ENTRY) != DEAL_ENTRY_OUT) return;

   ulong magic = (ulong)HistoryDealGetInteger(dealTicket, DEAL_MAGIC);
   double profit = HistoryDealGetDouble(dealTicket, DEAL_PROFIT)
                  + HistoryDealGetDouble(dealTicket, DEAL_SWAP)
                  + HistoryDealGetDouble(dealTicket, DEAL_COMMISSION);
   ENUM_DEAL_REASON reason = (ENUM_DEAL_REASON)HistoryDealGetInteger(dealTicket, DEAL_REASON);
   string reasonTxt = (reason == DEAL_REASON_SL) ? "SL" : (reason == DEAL_REASON_TP) ? "TP" :
                       (reason == DEAL_REASON_EXPERT) ? "FORCE CLOSE" : "CLOSE";

   if(g_orbActive && magic == g_orb.Magic())
   {
      g_orb.OnDealClosed(profit);
      LogTrade(g_orb.Label(), StringFormat("%s hit, profit=%.2f", reasonTxt, profit));
   }
   else if(g_vwapActive && magic == MAGIC_VWAP_PB)
   {
      g_vwap.OnDealClosed(profit);
      LogTrade("VWAP", StringFormat("%s hit, profit=%.2f", reasonTxt, profit));
   }
   else if(g_sdActive && magic == MAGIC_SMASHDAY)
   {
      g_smashDay.OnDealClosed(profit);
      LogTrade("SmashDay", StringFormat("%s hit, profit=%.2f", reasonTxt, profit));
   }
   else if(g_gsActive && magic == MAGIC_GOLDSPRING)
   {
      g_goldSpring.OnDealClosed(profit);
      LogTrade("GoldSpring", StringFormat("%s hit, profit=%.2f", reasonTxt, profit));
   }
}
//+------------------------------------------------------------------+
