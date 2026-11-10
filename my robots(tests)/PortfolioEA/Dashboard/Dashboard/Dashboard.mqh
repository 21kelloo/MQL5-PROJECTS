//+------------------------------------------------------------------+
//| Dashboard.mqh                                                    |
//| Single on-chart panel, generalized from both source EAs' existing |
//| CreatePanelLabel/UpdatePanel pattern. This is the EA's only chart  |
//| visual surface (no per-strategy OR lines/VWAP line/trade arrows -- |
//| see README "Known limitations"): kept intentionally simple, one    |
//| panel, easy to read at a glance -- now covering 4 strategy          |
//| families across potentially 2 different symbols (chart symbol for  |
//| ORB/VWAP, a separately-configured gold symbol for SmashDay/         |
//| GoldSpring).                                                        |
//+------------------------------------------------------------------+
#ifndef __PORTFOLIO_DASHBOARD_MQH__
#define __PORTFOLIO_DASHBOARD_MQH__

#include "..\Core\Types.mqh"
#include "..\Core\SessionUtils.mqh"
#include "..\Risk\RiskManager.mqh"
#include "..\Strategies\ORB_Engine.mqh"
#include "..\Strategies\VWAP_PullbackEngine.mqh"
#include "..\Strategies\SmashDayEngine.mqh"
#include "..\Strategies\GoldSpringEngine.mqh"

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

string g_dashRows[] = {"Title","Mode","Symbol","Spread","Session","Risk",
                        "OrbHdr","OrbState","OrbToday","OrbPnl",
                        "VwapHdr","VwapState","VwapToday","VwapPnl",
                        "SdHdr","SdState","SdToday","SdPnl",
                        "GsHdr","GsState","GsToday","GsPnl",
                        "Totals","Equity","Exposure"};

void Dash_Create()
{
   if(!InpShowDashboard) return;

   string bg = DASH_PREFIX + "BG";
   ObjectCreate(0, bg, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, bg, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, bg, OBJPROP_XDISTANCE, 4);
   ObjectSetInteger(0, bg, OBJPROP_YDISTANCE, 14);
   ObjectSetInteger(0, bg, OBJPROP_XSIZE, 360);
   ObjectSetInteger(0, bg, OBJPROP_YSIZE, 14 + ArraySize(g_dashRows) * 15 + 8);
   ObjectSetInteger(0, bg, OBJPROP_BGCOLOR, InpDashBgColor);
   ObjectSetInteger(0, bg, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, bg, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, bg, OBJPROP_BACK, false);

   int y = 18, dy = 15;
   for(int i = 0; i < ArraySize(g_dashRows); i++) { Dash_CreateLabel(DASH_PREFIX + "L_" + g_dashRows[i], y); y += dy; }
}

void Dash_Destroy()
{
   ObjectsDeleteAll(0, DASH_PREFIX);
}

string Dash_ModeText(const bool orbActive, const bool vwapActive, const bool sdActive, const bool gsActive, const EOrbVariant variant)
{
   string variantTxt = (variant == ORB_TRIAL_39) ? "Trial39" : (variant == ORB_TRIAL_16) ? "Trial16" : "Trial6";
   string parts = "";
   if(orbActive) parts += (parts == "" ? "" : " + ") + ("ORB(" + variantTxt + ")");
   if(vwapActive) parts += (parts == "" ? "" : " + ") + "VWAP";
   if(sdActive) parts += (parts == "" ? "" : " + ") + "SmashDay";
   if(gsActive) parts += (parts == "" ? "" : " + ") + "GoldSpring";
   return (parts == "") ? "NOTHING ENABLED" : parts;
}

void Dash_StrategyRow(const string hdrKey, const string stateKey, const string todayKey, const string pnlKey,
                       const bool active, const string label, const string stateText,
                       const int trades, const int losses, const double realized, const double floating)
{
   ObjectSetString(0, DASH_PREFIX + "L_" + hdrKey, OBJPROP_TEXT, "--- " + (active ? label : (label + " (inactive)")) + " ---");
   if(active)
   {
      ObjectSetString(0, DASH_PREFIX + "L_" + stateKey, OBJPROP_TEXT, stateText);
      ObjectSetString(0, DASH_PREFIX + "L_" + todayKey, OBJPROP_TEXT, StringFormat("Trades today: %d   Losses: %d", trades, losses));
      ObjectSetString(0, DASH_PREFIX + "L_" + pnlKey,   OBJPROP_TEXT, StringFormat("Realized: %.2f   Floating: %.2f", realized, floating));
   }
   else
   {
      ObjectSetString(0, DASH_PREFIX + "L_" + stateKey, OBJPROP_TEXT, "");
      ObjectSetString(0, DASH_PREFIX + "L_" + todayKey, OBJPROP_TEXT, "");
      ObjectSetString(0, DASH_PREFIX + "L_" + pnlKey,   OBJPROP_TEXT, "");
   }
}

void Dash_Update(const string chartSymbol, const EOrbVariant variant,
                  const bool orbActive, const bool vwapActive, const bool sdActive, const bool gsActive,
                  COrbEngine &orb, CVwapPullbackEngine &vwap, CSmashDayEngine &sd, CGoldSpringEngine &gs,
                  CRiskManager &risk)
{
   if(!InpShowDashboard) return;

   double spreadPts = (SymbolInfoDouble(chartSymbol, SYMBOL_ASK) - SymbolInfoDouble(chartSymbol, SYMBOL_BID))
                       / SymbolInfoDouble(chartSymbol, SYMBOL_POINT);

   ObjectSetString(0, DASH_PREFIX + "L_Title",  OBJPROP_TEXT, "Portfolio EA  |  ORB + VWAP + SmashDay + GoldSpring");
   ObjectSetString(0, DASH_PREFIX + "L_Mode",   OBJPROP_TEXT, "Active: " + Dash_ModeText(orbActive, vwapActive, sdActive, gsActive, variant));
   ObjectSetString(0, DASH_PREFIX + "L_Symbol", OBJPROP_TEXT, StringFormat("Chart: %s   Gold(SD/GS): %s / %s",
                     chartSymbol, sdActive ? sd.Symbol_() : "-", gsActive ? gs.Symbol_() : "-"));
   ObjectSetString(0, DASH_PREFIX + "L_Spread", OBJPROP_TEXT, StringFormat("Chart spread: %.0f pts   Season: %s", spreadPts, SeasonTag()));
   ObjectSetString(0, DASH_PREFIX + "L_Session",OBJPROP_TEXT, "Server time: " + TimeToString(TimeCurrent(), TIME_DATE | TIME_SECONDS));
   ObjectSetString(0, DASH_PREFIX + "L_Risk",   OBJPROP_TEXT, StringFormat("Trading: %s   Daily loss: %s   Max DD: %s",
                     risk.TradingEnabled() ? "ENABLED" : "DISABLED (kill switch)",
                     risk.DailyLossBlocked() ? "BLOCKED" : "ok",
                     risk.MaxDrawdownBreached() ? "BREACHED (permanent)" : "ok"));

   double totalPnl = 0.0, totalFloating = 0.0;
   int totalTrades = 0;

   if(orbActive)
   {
      double f = orb.OpenFloatingPnl();
      Dash_StrategyRow("OrbHdr","OrbState","OrbToday","OrbPnl", true, orb.Label(),
         StringFormat("OR: %s   Position: %s", orb.OrComputed() ? StringFormat("%.5f-%.5f", orb.OrLow(), orb.OrHigh()) : "not formed",
                       orb.HasOpenPosition() ? "OPEN" : "flat"),
         orb.TradesToday(), orb.LossesToday(), orb.DailyRealizedPnl(), f);
      totalPnl += orb.DailyRealizedPnl(); totalFloating += f; totalTrades += orb.TradesToday();
   }
   else Dash_StrategyRow("OrbHdr","OrbState","OrbToday","OrbPnl", false, "ORB", "", 0, 0, 0, 0);

   if(vwapActive)
   {
      double f = vwap.OpenFloatingPnl();
      Dash_StrategyRow("VwapHdr","VwapState","VwapToday","VwapPnl", true, "VWAP Pullback",
         StringFormat("Bias: %s   Position: %s", vwap.BiasText(), vwap.HasOpenPosition() ? "OPEN" : "flat"),
         vwap.TradesToday(), vwap.LossesToday(), 0.0, f);
      totalFloating += f; totalTrades += vwap.TradesToday();
   }
   else Dash_StrategyRow("VwapHdr","VwapState","VwapToday","VwapPnl", false, "VWAP Pullback", "", 0, 0, 0, 0);

   if(sdActive)
   {
      double f = sd.OpenFloatingPnl();
      Dash_StrategyRow("SdHdr","SdState","SdToday","SdPnl", true, "SmashDay",
         StringFormat("Symbol: %s   Position: %s", sd.Symbol_(), sd.HasOpenPosition() ? "OPEN" : "flat"),
         sd.TradesToday(), sd.LossesToday(), sd.DailyRealizedPnl(), f);
      totalPnl += sd.DailyRealizedPnl(); totalFloating += f; totalTrades += sd.TradesToday();
   }
   else Dash_StrategyRow("SdHdr","SdState","SdToday","SdPnl", false, "SmashDay", "", 0, 0, 0, 0);

   if(gsActive)
   {
      double f = gs.OpenFloatingPnl();
      Dash_StrategyRow("GsHdr","GsState","GsToday","GsPnl", true, "GoldSpring",
         StringFormat("Symbol: %s   Position: %s", gs.Symbol_(), gs.HasOpenPosition() ? "OPEN" : "flat"),
         gs.TradesToday(), gs.LossesToday(), gs.DailyRealizedPnl(), f);
      totalPnl += gs.DailyRealizedPnl(); totalFloating += f; totalTrades += gs.TradesToday();
   }
   else Dash_StrategyRow("GsHdr","GsState","GsToday","GsPnl", false, "GoldSpring", "", 0, 0, 0, 0);

   double equity = AccountInfoDouble(ACCOUNT_EQUITY);
   double balance = AccountInfoDouble(ACCOUNT_BALANCE);
   ObjectSetString(0, DASH_PREFIX + "L_Totals",   OBJPROP_TEXT,
      StringFormat("Today P/L: %.2f realized + %.2f floating   Trades: %d", totalPnl, totalFloating, totalTrades));
   ObjectSetString(0, DASH_PREFIX + "L_Equity",   OBJPROP_TEXT,
      StringFormat("Equity: %.2f   Balance: %.2f", equity, balance));
   ObjectSetString(0, DASH_PREFIX + "L_Exposure", OBJPROP_TEXT,
      StringFormat("Open positions (all strategies, all symbols): %d", PositionsTotal()));
}

#endif // __PORTFOLIO_DASHBOARD_MQH__
