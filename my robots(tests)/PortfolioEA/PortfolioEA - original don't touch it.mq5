//+------------------------------------------------------------------+
//| PortfolioEA.mq5                                                  |
//| Single production MQL5 EA packaging three finalized ORB trials     |
//| (Trial 39 / 16 / 6) and the finalized VWAP Pullback strategy into  |
//| one EA that can run any one strategy alone, or ORB + VWAP together |
//| as a portfolio. See PortfolioEA_README.md for the full technical   |
//| writeup (architecture, validation results, known limitations,      |
//| operating guide).                                                   |
//|                                                                     |
//| Every strategy-defining parameter (session, entry/exit logic,       |
//| SL/TP, trade limits) is HARDCODED inside Strategies/ORB_TrialParams.|
//| mqh and Strategies/VWAP_PullbackEngine.mqh -- there is no `input`   |
//| for any of it, by design, so a tested strategy can never be         |
//| accidentally changed via the Inputs dialog or a .set file. Only     |
//| strategy SELECTION and portfolio-level RISK/SAFETY settings are     |
//| exposed below.                                                       |
//+------------------------------------------------------------------+
#property copyright "Portfolio EA"
#property version   "1.00"
#property description "Portfolio EA: ORB Trial39/16/6 + VWAP Pullback -- run independently or together"
#property strict

#include "Core\Types.mqh"
#include "Core\MagicNumbers.mqh"
#include "Risk\RiskManager.mqh"
#include "Strategies\ORB_Engine.mqh"
#include "Strategies\ORB_TrialParams.mqh"
#include "Strategies\VWAP_PullbackEngine.mqh"
#include "Dashboard\Dashboard.mqh"
// Logging\TradeLog.mqh is pulled in transitively by the strategy engines.

//====================================================================
// INPUTS -- strategy SELECTION + portfolio RISK/SAFETY only.
// No strategy-defining value (session, SL/TP, filters, trade limits)
// is ever an input -- see the header comment above.
//====================================================================
input group "=== Strategy Selection ==="
input EStrategyMode InpStrategyMode = MODE_PORTFOLIO;   // ORB only / VWAP only / Portfolio (ORB + VWAP)
input EOrbVariant    InpOrbVariant   = ORB_TRIAL_39;      // Which finalized ORB trial to run (ORB modes only)

input group "=== Position Sizing (applies to whichever strategy is trading) ==="
input ERiskMode InpRiskMode         = RISK_FIXED_LOTS;   // Fixed lots / Fixed $ risk / % equity risk
input double    InpFixedLots        = 1.0;                // Used when InpRiskMode = RISK_FIXED_LOTS
input double    InpFixedDollarRisk  = 500.0;               // Used when InpRiskMode = RISK_FIXED_DOLLAR
input double    InpRiskPercent      = 1.0;                  // Used when InpRiskMode = RISK_PERCENT_EQUITY
input int       InpDeviationPoints  = 30;                    // Max slippage, broker points

input group "=== Portfolio Safety Controls (gate signals only -- never alter them) ==="
input bool InpTradingEnabled           = true;    // Kill switch
input int  InpMaxOpenPositions         = 4;        // Across ALL strategies combined (0 = no cap)
input double InpMaxPortfolioRiskPct    = 5.0;       // Max sum of open-position risk, % of equity (0 = no cap)
input double InpMaxDailyLossPct        = 5.0;        // Blocks all new trades for the rest of the day (0 = no cap)
input int  InpMaxTradesPerDayPortfolio = 0;           // Across ALL strategies combined (0 = no cap; each strategy still has its own per-strategy cap)

//====================================================================
// GLOBALS
//====================================================================
CRiskManager          g_risk;
COrbEngine            g_orb;
CVwapPullbackEngine    g_vwap;

bool g_orbActive  = false;
bool g_vwapActive = false;

//+------------------------------------------------------------------+
int OnInit()
{
   g_orbActive  = (InpStrategyMode == MODE_ORB_ONLY  || InpStrategyMode == MODE_PORTFOLIO);
   g_vwapActive = (InpStrategyMode == MODE_VWAP_ONLY || InpStrategyMode == MODE_PORTFOLIO);

   ulong allMagics[4] = {MAGIC_ORB_TRIAL39, MAGIC_ORB_TRIAL16, MAGIC_ORB_TRIAL6, MAGIC_VWAP_PB};
   g_risk.Init(_Symbol, allMagics, InpTradingEnabled, InpMaxOpenPositions,
               InpMaxPortfolioRiskPct, InpMaxDailyLossPct, InpMaxTradesPerDayPortfolio);

   if(g_orbActive)
   {
      SOrbTrialParams p = GetOrbParamsForVariant(InpOrbVariant);
      g_orb.Init(p, _Symbol, GetPointer(g_risk), InpRiskMode, InpFixedLots, InpFixedDollarRisk,
                 InpRiskPercent, InpDeviationPoints);
      PrintFormat("[PortfolioEA] ORB active: %s (magic %d)", p.label, (long)p.magic);
   }
   if(g_vwapActive)
   {
      g_vwap.Init(_Symbol, GetPointer(g_risk), InpRiskMode, InpFixedLots, InpFixedDollarRisk,
                  InpRiskPercent, InpDeviationPoints);
      PrintFormat("[PortfolioEA] VWAP Pullback active (magic %d)", (long)MAGIC_VWAP_PB);
   }

   Dash_Create();
   PrintFormat("[PortfolioEA] Initialized. Mode=%d Symbol=%s", (int)InpStrategyMode, _Symbol);
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   Dash_Destroy();
}

//+------------------------------------------------------------------+
void OnTick()
{
   g_risk.OnTick();

   if(g_orbActive)  g_orb.OnTick();
   if(g_vwapActive) g_vwap.OnTick();

   if(!(bool)MQLInfoInteger(MQL_OPTIMIZATION))
      Dash_Update(_Symbol, InpStrategyMode, InpOrbVariant, g_orbActive, g_vwapActive, g_orb, g_vwap, g_risk);
}

//+------------------------------------------------------------------+
//| Routes each closed deal to the engine whose magic number owns it. |
//| This is the isolation guarantee in practice: a deal closed under   |
//| one strategy's magic can only ever update THAT strategy's daily    |
//| loss-count / realized-P&L state.                                    |
//+------------------------------------------------------------------+
void OnTradeTransaction(const MqlTradeTransaction &trans,
                         const MqlTradeRequest &request,
                         const MqlTradeResult &result)
{
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD) return;

   ulong dealTicket = trans.deal;
   if(!HistoryDealSelect(dealTicket)) return;
   if(HistoryDealGetString(dealTicket, DEAL_SYMBOL) != _Symbol) return;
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
   else if(g_vwapActive && magic == g_vwap.Magic())
   {
      g_vwap.OnDealClosed(profit);
      LogTrade("VWAP", StringFormat("%s hit, profit=%.2f", reasonTxt, profit));
   }
}
//+------------------------------------------------------------------+
