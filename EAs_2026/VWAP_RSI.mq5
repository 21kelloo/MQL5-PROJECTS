//+------------------------------------------------------------------+
//| VWAP_RSI.mq5 -- RSI (Wilder) calculated on the daily VWAP line   |
//| Same calculation as the NasMom_GoldVWAP EA (display only).        |
//+------------------------------------------------------------------+
#property copyright "Elyse"
#property version   "1.00"
#property indicator_separate_window
#property indicator_buffers 4
#property indicator_plots   1
#property indicator_label1  "RSI(VWAP)"
#property indicator_type1   DRAW_LINE
#property indicator_color1  C'100,181,246'
#property indicator_width1  2
#property indicator_minimum 0
#property indicator_maximum 100

input int    InpResetServerMin = 0;    // VWAP reset, minutes after server midnight
input int    InpPeriod         = 14;   // RSI period
input double InpLevel          = 18.0; // Signal level

double RSI[], VW[], AG[], AL[];

int OnInit()
{
   SetIndexBuffer(0, RSI, INDICATOR_DATA);
   SetIndexBuffer(1, VW,  INDICATOR_CALCULATIONS);
   SetIndexBuffer(2, AG,  INDICATOR_CALCULATIONS);
   SetIndexBuffer(3, AL,  INDICATOR_CALCULATIONS);
   PlotIndexSetDouble(0, PLOT_EMPTY_VALUE, EMPTY_VALUE);
   IndicatorSetInteger(INDICATOR_LEVELS, 2);
   IndicatorSetDouble(INDICATOR_LEVELVALUE, 0, InpLevel);
   IndicatorSetDouble(INDICATOR_LEVELVALUE, 1, 50.0);
   IndicatorSetInteger(INDICATOR_LEVELCOLOR, 0, C'239,83,80');
   IndicatorSetInteger(INDICATOR_LEVELCOLOR, 1, C'90,98,112');
   IndicatorSetInteger(INDICATOR_LEVELSTYLE, 0, STYLE_DASH);
   IndicatorSetInteger(INDICATOR_DIGITS, 1);
   IndicatorSetString(INDICATOR_SHORTNAME, StringFormat("RSI(%d) on daily VWAP  [buy: back above %.0f]", InpPeriod, InpLevel));
   return INIT_SUCCEEDED;
}

long DayKey(const datetime t) { return ((long)t - (long)InpResetServerMin * 60 + 86400) / 86400; }

int OnCalculate(const int rates_total, const int prev_calculated, const datetime &time[], const double &open[],
                const double &high[], const double &low[], const double &close[], const long &tick_volume[],
                const long &volume[], const int &spread[])
{
   ArraySetAsSeries(RSI, false); ArraySetAsSeries(VW, false); ArraySetAsSeries(AG, false); ArraySetAsSeries(AL, false);
   ArraySetAsSeries(time, false); ArraySetAsSeries(high, false); ArraySetAsSeries(low, false);
   ArraySetAsSeries(close, false); ArraySetAsSeries(tick_volume, false);
   int p = InpPeriod;
   if(rates_total < p + 2) return 0;
   // VWAP: recalculate from the start of the current day
   int start = (prev_calculated > 1) ? prev_calculated - 1 : 0;
   while(start > 0 && DayKey(time[start - 1]) == DayKey(time[start])) start--;
   double cpv = 0.0, cv = 0.0;
   for(int i = start; i < rates_total; i++)
   {
      if(i == start || DayKey(time[i]) != DayKey(time[i - 1])) { cpv = 0.0; cv = 0.0; }
      double v = (double)MathMax(tick_volume[i], (long)1);
      cpv += (high[i] + low[i] + close[i]) / 3.0 * v; cv += v;
      VW[i] = cpv / cv;
   }
   // RSI (Wilder)
   int from;
   if(prev_calculated <= p + 1)
   {
      double ag = 0.0, al = 0.0;
      for(int i = 1; i <= p; i++) { double d = VW[i] - VW[i - 1]; if(d > 0) ag += d; else al -= d; }
      for(int i = 0; i < p; i++) RSI[i] = EMPTY_VALUE;
      AG[p] = ag / p; AL[p] = al / p;
      RSI[p] = (AL[p] == 0.0) ? 100.0 : 100.0 - 100.0 / (1.0 + AG[p] / AL[p]);
      from = p + 1;
   }
   else from = MathMax(p + 1, MathMin(start, prev_calculated - 1));
   for(int i = from; i < rates_total; i++)
   {
      double d = VW[i] - VW[i - 1];
      AG[i] = (AG[i - 1] * (p - 1) + MathMax(d, 0.0)) / p;
      AL[i] = (AL[i - 1] * (p - 1) + MathMax(-d, 0.0)) / p;
      RSI[i] = (AL[i] == 0.0) ? 100.0 : 100.0 - 100.0 / (1.0 + AG[i] / AL[i]);
   }
   return rates_total;
}
