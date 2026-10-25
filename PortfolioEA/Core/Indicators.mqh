//+------------------------------------------------------------------+
//| Indicators.mqh                                                   |
//| Minimal, incremental indicator state, ported 1:1 from             |
//| quant_research/core/indicators.py (WilderATR, EMA) -- used by the  |
//| ORB engine's optional ATR/EMA/trailing-ATR filters.                |
//+------------------------------------------------------------------+
#ifndef __PORTFOLIO_INDICATORS_MQH__
#define __PORTFOLIO_INDICATORS_MQH__

// Average True Range, Wilder's smoothing (RMA) -- ports WilderATR exactly.
class CWilderAtr
{
private:
   int    m_period;
   bool   m_hasValue;
   double m_value;
   bool   m_hasPrevClose;
   double m_prevClose;

public:
   void Init(const int period)
   {
      m_period = period;
      m_hasValue = false; m_value = 0.0;
      m_hasPrevClose = false; m_prevClose = 0.0;
   }

   double Update(const double high, const double low, const double close)
   {
      double tr = m_hasPrevClose
                  ? MathMax(high - low, MathMax(MathAbs(high - m_prevClose), MathAbs(low - m_prevClose)))
                  : (high - low);
      m_value = m_hasValue ? (m_value * (m_period - 1) + tr) / m_period : tr;
      m_hasValue = true;
      m_prevClose = close; m_hasPrevClose = true;
      return m_value;
   }

   bool   HasValue() const { return m_hasValue; }
   double Value()     const { return m_value; }
};

// Exponential Moving Average, alpha = 2/(period+1) -- ports EMA exactly
// (seeds on the first sample, no simple-average warm-up window).
class CEma
{
private:
   double m_alpha;
   bool   m_hasValue;
   double m_value;

public:
   void Init(const int period)
   {
      m_alpha = 2.0 / (period + 1.0);
      m_hasValue = false; m_value = 0.0;
   }

   double Update(const double sample)
   {
      m_value = m_hasValue ? (m_value + m_alpha * (sample - m_value)) : sample;
      m_hasValue = true;
      return m_value;
   }

   bool   HasValue() const { return m_hasValue; }
   double Value()     const { return m_value; }
};

#endif // __PORTFOLIO_INDICATORS_MQH__
