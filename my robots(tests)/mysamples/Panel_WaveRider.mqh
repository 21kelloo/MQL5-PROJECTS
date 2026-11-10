//+------------------------------------------------------------------+
//|                                         Panel_WaveRider.mqh        |
//|   Prop-firm dashboard panel for WaveRider_EA.                     |
//|                                                                    |
//|   IMPORTANT - THIS FILE IS RECONSTRUCTED, NOT TRANSCRIBED.         |
//|   In the part-2 video the author includes his own panel file      |
//|   ("panel wave EA 30th of June") and says only "here are the      |
//|   255 lines, pause and copy them" - the actual object-creation     |
//|   code is never shown or read out. He describes it as reused      |
//|   from an earlier "scalping EA prop firm panel" video, which is   |
//|   also not in this transcript.                                     |
//|                                                                    |
//|   What IS confirmed from the transcript (and implemented here):   |
//|    - CPropPanel-style class, instantiated as a global object      |
//|      called "panel"                                                |
//|    - panel.OnInit(...) called once in OnInit after prop-firm       |
//|      input validation                                              |
//|    - Panel updated only during visual test runs, on new bar        |
//|    - Panel destroyed in OnDeinit                                    |
//|    - Panel has an OnChartEvent hook wired to the EA's own          |
//|      OnChartEvent                                                  |
//|    - Shows: balance, equity, profit target, day/week/month/all-    |
//|      time profit% and drawdown% vs. their limits, trading status  |
//|                                                                    |
//|   Everything else here (exact layout, object names, colors,        |
//|   spacing) is my own reconstruction to satisfy that interface,     |
//|   not the author's original code. Treat it as a working stand-in   |
//|   - replace/restyle freely.                                        |
//+------------------------------------------------------------------+
#property strict

class CPropFirmPanel
{
private:
   string m_prefix;
   int    m_x;
   int    m_y;
   int    m_rowH;
   int    m_width;
   bool   m_created;

   //--- row order (index -> label)
   string m_rowNames[13];

   void CreateBackground()
   {
      string bg = m_prefix + "BG";
      if(ObjectFind(0, bg) < 0)
      {
         ObjectCreate(0, bg, OBJ_RECTANGLE_LABEL, 0, 0, 0);
         ObjectSetInteger(0, bg, OBJPROP_XDISTANCE, m_x - 6);
         ObjectSetInteger(0, bg, OBJPROP_YDISTANCE, m_y - 6);
         ObjectSetInteger(0, bg, OBJPROP_XSIZE, m_width);
         ObjectSetInteger(0, bg, OBJPROP_YSIZE, m_rowH * 13 + 12);
         ObjectSetInteger(0, bg, OBJPROP_CORNER, CORNER_LEFT_UPPER);
         ObjectSetInteger(0, bg, OBJPROP_BGCOLOR, clrBlack);
         ObjectSetInteger(0, bg, OBJPROP_COLOR, clrDimGray);
         ObjectSetInteger(0, bg, OBJPROP_BORDER_TYPE, BORDER_FLAT);
         ObjectSetInteger(0, bg, OBJPROP_BACK, false);
         ObjectSetInteger(0, bg, OBJPROP_SELECTABLE, false);
         ObjectSetInteger(0, bg, OBJPROP_HIDDEN, true);
      }
   }

   void CreateLabel(string name, int rowIndex, color clr, int fontSize = 9)
   {
      if(ObjectFind(0, name) < 0)
      {
         ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
         ObjectSetInteger(0, name, OBJPROP_XDISTANCE, m_x);
         ObjectSetInteger(0, name, OBJPROP_YDISTANCE, m_y + rowIndex * m_rowH);
         ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
         ObjectSetString(0, name, OBJPROP_FONT, "Consolas");
         ObjectSetInteger(0, name, OBJPROP_FONTSIZE, fontSize);
         ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
         ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
         ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
      }
   }

   void SetText(string name, string text, color clr = clrNONE)
   {
      ObjectSetString(0, name, OBJPROP_TEXT, text);
      if(clr != clrNONE)
         ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   }

public:
   CPropFirmPanel()
   {
      m_prefix  = "WRP_";
      m_x       = 12;
      m_y       = 24;
      m_rowH    = 16;
      m_width   = 260;
      m_created = false;

      m_rowNames[0]  = m_prefix + "Title";
      m_rowNames[1]  = m_prefix + "Balance";
      m_rowNames[2]  = m_prefix + "Equity";
      m_rowNames[3]  = m_prefix + "Target";
      m_rowNames[4]  = m_prefix + "DayPL";
      m_rowNames[5]  = m_prefix + "DayDD";
      m_rowNames[6]  = m_prefix + "WeekPL";
      m_rowNames[7]  = m_prefix + "WeekDD";
      m_rowNames[8]  = m_prefix + "MonthPL";
      m_rowNames[9]  = m_prefix + "MonthDD";
      m_rowNames[10] = m_prefix + "TotalPL";
      m_rowNames[11] = m_prefix + "TotalDD";
      m_rowNames[12] = m_prefix + "Status";
   }

   //--- called once from OnInit, after prop-firm defaults are resolved
   void OnInit(double initialBalance, double profitTarget,
               double ddDay, double ddWeek, double ddMonth, double ddTotal,
               string challengeDayStr)
   {
      CreateBackground();
      CreateLabel(m_rowNames[0],  0, clrWhite, 10);
      CreateLabel(m_rowNames[1],  1, clrSilver);
      CreateLabel(m_rowNames[2],  2, clrSilver);
      CreateLabel(m_rowNames[3],  3, clrSilver);
      CreateLabel(m_rowNames[4],  4, clrSilver);
      CreateLabel(m_rowNames[5],  5, clrSilver);
      CreateLabel(m_rowNames[6],  6, clrSilver);
      CreateLabel(m_rowNames[7],  7, clrSilver);
      CreateLabel(m_rowNames[8],  8, clrSilver);
      CreateLabel(m_rowNames[9],  9, clrSilver);
      CreateLabel(m_rowNames[10], 10, clrSilver);
      CreateLabel(m_rowNames[11], 11, clrSilver);
      CreateLabel(m_rowNames[12], 12, clrYellow);

      SetText(m_rowNames[0], StringFormat("WaveRider EA  (challenge started: %s)", challengeDayStr));
      SetText(m_rowNames[1], StringFormat("Initial balance: %.2f", initialBalance));
      SetText(m_rowNames[3], StringFormat("Profit target: %s",
              profitTarget >= DBL_MAX ? "disabled" : DoubleToString(profitTarget, 1) + "%"));

      m_created = true;
      ChartRedraw(0);
   }

   //--- called on every new bar during visual test runs
   void Update(double equity,
               double profitDay, double profitWeek, double profitMonth, double profitTotal,
               double ddDay, double ddWeek, double ddMonth, double ddTotal,
               double limitDay, double limitWeek, double limitMonth, double limitTotal,
               bool tradingEnabled, string tradingComment)
   {
      if(!m_created) return;

      SetText(m_rowNames[2], StringFormat("Equity: %.2f", equity));

      SetText(m_rowNames[4], StringFormat("Day P/L:   %+.2f%%", profitDay),
              profitDay >= 0 ? clrLime : clrTomato);
      SetText(m_rowNames[5], StringFormat("Day DD:    %.2f%% / %s",
              MathAbs(ddDay), limitDay >= DBL_MAX ? "off" : DoubleToString(limitDay, 1) + "%"),
              (limitDay < DBL_MAX && MathAbs(ddDay) >= limitDay) ? clrTomato : clrSilver);

      SetText(m_rowNames[6], StringFormat("Week P/L:  %+.2f%%", profitWeek),
              profitWeek >= 0 ? clrLime : clrTomato);
      SetText(m_rowNames[7], StringFormat("Week DD:   %.2f%% / %s",
              MathAbs(ddWeek), limitWeek >= DBL_MAX ? "off" : DoubleToString(limitWeek, 1) + "%"),
              (limitWeek < DBL_MAX && MathAbs(ddWeek) >= limitWeek) ? clrTomato : clrSilver);

      SetText(m_rowNames[8], StringFormat("Month P/L: %+.2f%%", profitMonth),
              profitMonth >= 0 ? clrLime : clrTomato);
      SetText(m_rowNames[9], StringFormat("Month DD:  %.2f%% / %s",
              MathAbs(ddMonth), limitMonth >= DBL_MAX ? "off" : DoubleToString(limitMonth, 1) + "%"),
              (limitMonth < DBL_MAX && MathAbs(ddMonth) >= limitMonth) ? clrTomato : clrSilver);

      SetText(m_rowNames[10], StringFormat("Total P/L: %+.2f%%", profitTotal),
              profitTotal >= 0 ? clrLime : clrTomato);
      SetText(m_rowNames[11], StringFormat("Total DD:  %.2f%% / %s",
              MathAbs(ddTotal), limitTotal >= DBL_MAX ? "off" : DoubleToString(limitTotal, 1) + "%"),
              (limitTotal < DBL_MAX && MathAbs(ddTotal) >= limitTotal) ? clrTomato : clrSilver);

      SetText(m_rowNames[12],
              tradingEnabled ? "TRADING ENABLED" : "TRADING DISABLED - " + tradingComment,
              tradingEnabled ? clrLime : clrRed);

      ChartRedraw(0);
   }

   void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
   {
      // Reserved for future drag/click handling. No-op stand-in today.
   }

   void Destroy()
   {
      ObjectDelete(0, m_prefix + "BG");
      for(int i = 0; i < 13; i++)
         ObjectDelete(0, m_rowNames[i]);
      m_created = false;
   }
};
