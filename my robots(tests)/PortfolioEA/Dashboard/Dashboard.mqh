//+------------------------------------------------------------------+
//| Dashboard.mqh                                                    |
//| Single on-chart panel, generalized from both source EAs' existing |
//| CreatePanelLabel/UpdatePanel pattern. This is the EA's only chart  |
//| visual surface (no per-strategy OR lines/VWAP line/trade arrows -- |
//| see final report "Known limitations"): kept intentionally simple,  |
//| one panel, easy to read at a glance.                               |
//+------------------------------------------------------------------+
#ifndef __PORTFOLIO_DASHBOARD_MQH__
#define __PORTFOLIO_DASHBOARD_MQH__

#include "..\Core\Types.mqh"
#include "..\Core\SessionUtils.mqh"
#include "..\Risk\RiskManager.mqh"
#include "..\Strategies\ORB_Engine.mqh"
#include "..\Strategies\VWAP_PullbackEngine.mqh"

#define DASH_PREFIX "PFEA_"

input bool  InpShowDashboard    = true;
input color InpDashTextColor    = clrWhite;
input color InpDashBgColor      = clrBlack;

void Dash_CreateLabel(const string name, const int y)
{
   if(ObjectFind(0, name) >= 0) return;
   ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, 10);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, name, OBJPROP_COLOR, InpDashTextColor);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, 9);
   ObjectSetString(0, name, OBJPROP_FONT, "Consolas");
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_BACK, false);
}

void Dash_Create()
{
   if(!InpShowDashboard) return;

   string bg = DASH_PREFIX + "BG";
   ObjectCreate(0, bg, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, bg, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, bg, OBJPROP_XDISTANCE, 4);
   ObjectSetInteger(0, bg, OBJPROP_YDISTANCE, 14);
   ObjectSetInteger(0, bg, OBJPROP_XSIZE, 340);
   ObjectSetInteger(0, bg, OBJPROP_YSIZE, 236);
   ObjectSetInteger(0, bg, OBJPROP_BGCOLOR, InpDashBgColor);
   ObjectSetInteger(0, bg, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, bg, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, bg, OBJPROP_BACK, false);

   int y = 18, dy = 15;
   string rows[] = {"Title","Mode","Symbol","Spread","Session","Risk",
                     "OrbHdr","OrbState","OrbToday","OrbPnl",
                     "VwapHdr","VwapState","VwapToday","VwapPnl",
                     "Totals","Equity","Exposure"};
   for(int i = 0; i < ArraySize(rows); i++) { Dash_CreateLabel(DASH_PREFIX + "L_" + rows[i], y); y += dy; }
}

void Dash_Destroy()
{
   ObjectsDeleteAll(0, DASH_PREFIX);
}

string Dash_ModeText(const EStrategyMode mode, const EOrbVariant variant)
{
   string variantTxt = (variant == ORB_TRIAL_39) ? "Trial39" : (variant == ORB_TRIAL_16) ? "Trial16" : "Trial6";
   switch(mode)
   {
      case MODE_ORB_ONLY:  return "ORB only (" + variantTxt + ")";
      case MODE_VWAP_ONLY: return "VWAP only";
      case MODE_PORTFOLIO: return "Portfolio: ORB(" + variantTxt + ") + VWAP";
   }
   return "Unknown";
}

void Dash_Update(const string symbol, const EStrategyMode mode, const EOrbVariant variant,
                  const bool orbActive, const bool vwapActive,
                  COrbEngine &orb, CVwapPullbackEngine &vwap, CRiskManager &risk)
{
   if(!InpShowDashboard) return;

   double spreadPts = (SymbolInfoDouble(symbol, SYMBOL_ASK) - SymbolInfoDouble(symbol, SYMBOL_BID))
                       / SymbolInfoDouble(symbol, SYMBOL_POINT);

   ObjectSetString(0, DASH_PREFIX + "L_Title",  OBJPROP_TEXT, "Portfolio EA  |  ORB + VWAP Pullback");
   ObjectSetString(0, DASH_PREFIX + "L_Mode",   OBJPROP_TEXT, "Mode: " + Dash_ModeText(mode, variant));
   ObjectSetString(0, DASH_PREFIX + "L_Symbol", OBJPROP_TEXT, "Symbol: " + symbol);
   ObjectSetString(0, DASH_PREFIX + "L_Spread", OBJPROP_TEXT, StringFormat("Spread: %.0f pts   Season: %s", spreadPts, SeasonTag()));
   ObjectSetString(0, DASH_PREFIX + "L_Session",OBJPROP_TEXT, "Server time: " + TimeToString(TimeCurrent(), TIME_DATE | TIME_SECONDS));
   ObjectSetString(0, DASH_PREFIX + "L_Risk",   OBJPROP_TEXT, StringFormat("Trading: %s   Daily loss block: %s",
                     risk.TradingEnabled() ? "ENABLED" : "DISABLED (kill switch)",
                     risk.DailyLossBlocked() ? "BLOCKED" : "ok"));

   double totalPnl = 0.0, totalFloating = 0.0;
   int totalTrades = 0;

   ObjectSetString(0, DASH_PREFIX + "L_OrbHdr", OBJPROP_TEXT, "--- " + (orbActive ? orb.Label() : "ORB (inactive)") + " ---");
   if(orbActive)
   {
      ObjectSetString(0, DASH_PREFIX + "L_OrbState", OBJPROP_TEXT,
         StringFormat("OR: %s   Position: %s", orb.OrComputed() ? StringFormat("%.5f-%.5f", orb.OrLow(), orb.OrHigh()) : "not formed",
                       orb.HasOpenPosition() ? "OPEN" : "flat"));
      ObjectSetString(0, DASH_PREFIX + "L_OrbToday", OBJPROP_TEXT,
         StringFormat("Trades today: %d   Losses: %d", orb.TradesToday(), orb.LossesToday()));
      double orbFloating = orb.OpenFloatingPnl();
      ObjectSetString(0, DASH_PREFIX + "L_OrbPnl", OBJPROP_TEXT,
         StringFormat("Realized: %.2f   Floating: %.2f", orb.DailyRealizedPnl(), orbFloating));
      totalPnl += orb.DailyRealizedPnl(); totalFloating += orbFloating; totalTrades += orb.TradesToday();
   }
   else
   {
      ObjectSetString(0, DASH_PREFIX + "L_OrbState", OBJPROP_TEXT, "");
      ObjectSetString(0, DASH_PREFIX + "L_OrbToday", OBJPROP_TEXT, "");
      ObjectSetString(0, DASH_PREFIX + "L_OrbPnl",   OBJPROP_TEXT, "");
   }

   ObjectSetString(0, DASH_PREFIX + "L_VwapHdr", OBJPROP_TEXT, vwapActive ? "--- VWAP Pullback ---" : "--- VWAP (inactive) ---");
   if(vwapActive)
   {
      ObjectSetString(0, DASH_PREFIX + "L_VwapState", OBJPROP_TEXT,
         StringFormat("Bias: %s   Position: %s", vwap.BiasText(), vwap.HasOpenPosition() ? "OPEN" : "flat"));
      ObjectSetString(0, DASH_PREFIX + "L_VwapToday", OBJPROP_TEXT,
         StringFormat("Trades today: %d   Losses: %d", vwap.TradesToday(), vwap.LossesToday()));
      double vwapFloating = vwap.OpenFloatingPnl();
      ObjectSetString(0, DASH_PREFIX + "L_VwapPnl", OBJPROP_TEXT, StringFormat("Floating: %.2f", vwapFloating));
      totalFloating += vwapFloating; totalTrades += vwap.TradesToday();
   }
   else
   {
      ObjectSetString(0, DASH_PREFIX + "L_VwapState", OBJPROP_TEXT, "");
      ObjectSetString(0, DASH_PREFIX + "L_VwapToday", OBJPROP_TEXT, "");
      ObjectSetString(0, DASH_PREFIX + "L_VwapPnl",   OBJPROP_TEXT, "");
   }

   double equity = AccountInfoDouble(ACCOUNT_EQUITY);
   double balance = AccountInfoDouble(ACCOUNT_BALANCE);
   ObjectSetString(0, DASH_PREFIX + "L_Totals",   OBJPROP_TEXT,
      StringFormat("Today P/L: %.2f realized + %.2f floating   Trades: %d", totalPnl, totalFloating, totalTrades));
   ObjectSetString(0, DASH_PREFIX + "L_Equity",   OBJPROP_TEXT,
      StringFormat("Equity: %.2f   Balance: %.2f", equity, balance));
   ObjectSetString(0, DASH_PREFIX + "L_Exposure", OBJPROP_TEXT,
      StringFormat("Open positions (all strategies): %d", PositionsTotal()));
}

#endif // __PORTFOLIO_DASHBOARD_MQH__
