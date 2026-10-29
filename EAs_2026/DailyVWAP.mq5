//+------------------------------------------------------------------+
//| DailyVWAP.mq5 -- daily VWAP (tick volume), reset once a day      |
//| Same calculation as the NasMom_GoldVWAP EA (display only).        |
//+------------------------------------------------------------------+
#property copyright "Elyse"
#property version   "1.00"
#property indicator_chart_window
#property indicator_buffers 1
#property indicator_plots   1
#property indicator_label1  "Daily VWAP"
#property indicator_type1   DRAW_LINE
#property indicator_color1  C'255,183,77'
#property indicator_width1  2

input int InpResetServerMin = 0;   // Reset time, minutes after server midnight (0 = 17:00 NY on a NY-close broker)

double VW[];

int OnInit()
{
   SetIndexBuffer(0, VW, INDICATOR_DATA);
   PlotIndexSetDouble(0, PLOT_EMPTY_VALUE, EMPTY_VALUE);
   IndicatorSetInteger(INDICATOR_DIGITS, _Digits);
   return INIT_SUCCEEDED;
}

long DayKey(const datetime t) { return ((long)t - (long)InpResetServerMin * 60 + 86400) / 86400; }

int OnCalculate(const int rates_total, const int prev_calculated, const datetime &time[], const double &open[],
                const double &high[], const double &low[], const double &close[], const long &tick_volume[],
                const long &volume[], const int &spread[])
{
   ArraySetAsSeries(VW, false);
   ArraySetAsSeries(time, false); ArraySetAsSeries(high, false); ArraySetAsSeries(low, false);
   ArraySetAsSeries(close, false); ArraySetAsSeries(tick_volume, false);
   // restart from the start of the day of the first bar to recalculate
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
   return rates_total;
}
