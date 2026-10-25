//+------------------------------------------------------------------+
//| GoldSpringEngine.mqh                                             |
//| Ports PORTIFOLIO 2.9 NEWLY.mq5's CGoldSpring class (classic         |
//| "turtle soup" false-breakout reversal) onto this EA's own shared    |
//| infrastructure. Strategy-defining values hardcoded from the          |
//| reference's own current default inputs; trading SYMBOL is a real,    |
//| user-editable input (not hardcoded) -- see PortfolioEA_README.md.    |
//+------------------------------------------------------------------+
#ifndef __PORTFOLIO_GOLDSPRING_ENGINE_MQH__
#define __PORTFOLIO_GOLDSPRING_ENGINE_MQH__

#include <Trade\Trade.mqh>
#include "..\Core\Types.mqh"
#include "..\Core\SymbolUtils.mqh"
#include "..\Core\PositionUtils.mqh"
#include "..\Risk\LotSizing.mqh"
#include "..\Risk\RiskManager.mqh"
#include "..\Logging\TradeLog.mqh"
#include "..\Core\MagicNumbers.mqh"

// Hardcoded, fully-populated GoldSpring configuration -- PORTIFOLIO 2.9
// NEWLY.mq5's own current default input values, verified directly
// against the source.
SGoldSpringParams GetGoldSpringParams()
{
   SGoldSpringParams p;
   p.magic = MAGIC_GOLDSPRING;
   p.timeframe = PERIOD_H4;
   p.enableLongs = true;
   p.enableShorts = true;
   p.rr = 1.0;
   p.breakoutInDir = false;
   p.requireCloseBeyond = false;
   p.cancelOnRetest = true;
   p.expiryBars = 0;
   p.oneTradeAtTime = false;
   for(int d = 0; d < 7; d++) p.allowedWeekday[d] = (d >= 1 && d <= 5);   // Mon-Fri
   p.comment = "PF_GoldSpring";
   return p;
}

class CGoldSpringEngine
{
private:
   SGoldSpringParams m_p;
   string            m_symbol;
   CTrade            m_trade;
   CRiskManager     *m_risk;
   ERiskMode         m_riskMode;
   double            m_fixedLots, m_fixedDollarRisk, m_riskPercent;
   int               m_deviationPoints;

   datetime m_lastBar;
   int      m_tradesToday, m_lossesToday;
   double   m_dailyRealizedPnl;
   int      m_sessionDateKey;

   double Point_() { return SymbolInfoDouble(m_symbol, SYMBOL_POINT); }
   int    Digits_() { return (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS); }

   void ResetIfNewDay()
   {
      int todayKey = DateKeyFromBroker(TimeCurrent());
      if(todayKey == m_sessionDateKey) return;
      m_sessionDateKey = todayKey;
      m_tradesToday = 0; m_lossesToday = 0; m_dailyRealizedPnl = 0.0;
   }

   bool DayAllowed()
   {
      MqlDateTime dt; TimeToStruct(TimeCurrent(), dt);
      return m_p.allowedWeekday[dt.day_of_week];
   }

   bool HasActive()
   {
      return PositionExistsForMagic(m_symbol, m_p.magic) || CountPendingForMagic(m_symbol, m_p.magic) > 0;
   }

   // Ports ManagePending(): cancel-on-retest (price crossed back through
   // the order's own SL level before triggering) and pending-order expiry
   // (in bars, 0 = never).
   void ManagePending()
   {
      double bid = SymbolInfoDouble(m_symbol, SYMBOL_BID), ask = SymbolInfoDouble(m_symbol, SYMBOL_ASK);
      for(int i = OrdersTotal() - 1; i >= 0; i--)
      {
         ulong tk = OrderGetTicket(i); if(tk == 0) continue;
         if(OrderGetString(ORDER_SYMBOL) != m_symbol || (ulong)OrderGetInteger(ORDER_MAGIC) != m_p.magic) continue;
         ENUM_ORDER_TYPE ot = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
         bool bs = (ot == ORDER_TYPE_BUY_STOP), ss = (ot == ORDER_TYPE_SELL_STOP);
         if(!bs && !ss) continue;

         if(m_p.cancelOnRetest)
         {
            double lvl = OrderGetDouble(ORDER_SL);
            bool retested = false;
            if(bs && lvl > 0.0 && bid <= lvl) retested = true;
            if(ss && lvl > 0.0 && ask >= lvl) retested = true;
            if(retested) { LogDebug("GoldSpring", StringFormat("Cancelling pending #%d - retest", (int)tk)); CancelOrder(tk); continue; }
         }
         if(m_p.expiryBars > 0)
         {
            long secs = PeriodSeconds(m_p.timeframe);
            long elapsed = (long)(TimeCurrent() - (datetime)OrderGetInteger(ORDER_TIME_SETUP));
            if(secs > 0 && elapsed >= secs * m_p.expiryBars)
            { LogDebug("GoldSpring", StringFormat("Cancelling pending #%d - expired after %d bars", (int)tk, m_p.expiryBars)); CancelOrder(tk); }
         }
      }
   }

   void TryLong()
   {
      if(m_p.oneTradeAtTime && HasActive()) return;
      if(!DayAllowed()) return;

      double refLow = iLow(m_symbol, m_p.timeframe, 3);
      double bL = iLow(m_symbol, m_p.timeframe, 2), bO = iOpen(m_symbol, m_p.timeframe, 2), bC = iClose(m_symbol, m_p.timeframe, 2);
      double cH = iHigh(m_symbol, m_p.timeframe, 1), cL = iLow(m_symbol, m_p.timeframe, 1), cO = iOpen(m_symbol, m_p.timeframe, 1), cC = iClose(m_symbol, m_p.timeframe, 1);

      if(!(bL < refLow)) return;
      if(m_p.breakoutInDir && !(bC < bO)) return;
      if(m_p.requireCloseBeyond && !(bC < refLow)) return;
      if(!(cC > cO)) return;
      if(!(cC > refLow)) return;

      double entry = cH, rangeLow = MathMin(bL, cL), risk = entry - rangeLow;
      if(risk <= 0.0) return;
      int dg = Digits_();
      double sl = NormalizeDouble(rangeLow, dg), tp = NormalizeDouble(entry + m_p.rr * risk, dg);
      entry = NormalizeDouble(entry, dg);

      double ask = SymbolInfoDouble(m_symbol, SYMBOL_ASK);
      double minDist = (double)SymbolInfoInteger(m_symbol, SYMBOL_TRADE_STOPS_LEVEL) * Point_();
      if(entry <= ask + minDist)
      { LogDebug("GoldSpring", "Long setup rejected - entry too close to ask"); return; }

      double lots = CalcLotSize(m_symbol, m_riskMode, m_fixedLots, m_fixedDollarRisk, m_riskPercent, risk);
      if(lots <= 0.0) { LogDebug("GoldSpring", "Long setup rejected - lot size computed as 0"); return; }

      double tickValue = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_VALUE);
      double tickSize  = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_SIZE);
      double proposedRisk = (tickSize > 0.0) ? (risk / tickSize * tickValue * lots) : 0.0;
      string blockReason = "";
      if(!m_risk.AllowNewTrade(proposedRisk, blockReason))
      { LogDebug("GoldSpring", "Entry skipped (portfolio risk gate): " + blockReason); return; }

      m_trade.SetExpertMagicNumber(m_p.magic);
      m_trade.SetDeviationInPoints(m_deviationPoints);
      bool ok = m_trade.BuyStop(lots, entry, m_symbol, sl, tp, ORDER_TIME_GTC, 0, m_p.comment);
      if(ok) LogTrade("GoldSpring", StringFormat("Buy stop placed: vol=%.2f @ %.5f SL=%.5f TP=%.5f", lots, entry, sl, tp));
      else   LogTrade("GoldSpring", "Buy stop FAILED: " + m_trade.ResultRetcodeDescription());
   }

   void TryShort()
   {
      if(m_p.oneTradeAtTime && HasActive()) return;
      if(!DayAllowed()) return;

      double refHigh = iHigh(m_symbol, m_p.timeframe, 3);
      double bH = iHigh(m_symbol, m_p.timeframe, 2), bO = iOpen(m_symbol, m_p.timeframe, 2), bC = iClose(m_symbol, m_p.timeframe, 2);
      double cH = iHigh(m_symbol, m_p.timeframe, 1), cL = iLow(m_symbol, m_p.timeframe, 1), cO = iOpen(m_symbol, m_p.timeframe, 1), cC = iClose(m_symbol, m_p.timeframe, 1);

      if(!(bH > refHigh)) return;
      if(m_p.breakoutInDir && !(bC > bO)) return;
      if(m_p.requireCloseBeyond && !(bC > refHigh)) return;
      if(!(cC < cO)) return;
      if(!(cC < refHigh)) return;

      double entry = cL, rangeHigh = MathMax(bH, cH), risk = rangeHigh - entry;
      if(risk <= 0.0) return;
      int dg = Digits_();
      double sl = NormalizeDouble(rangeHigh, dg), tp = NormalizeDouble(entry - m_p.rr * risk, dg);
      entry = NormalizeDouble(entry, dg);

      double bid = SymbolInfoDouble(m_symbol, SYMBOL_BID);
      double minDist = (double)SymbolInfoInteger(m_symbol, SYMBOL_TRADE_STOPS_LEVEL) * Point_();
      if(entry >= bid - minDist)
      { LogDebug("GoldSpring", "Short setup rejected - entry too close to bid"); return; }

      double lots = CalcLotSize(m_symbol, m_riskMode, m_fixedLots, m_fixedDollarRisk, m_riskPercent, risk);
      if(lots <= 0.0) { LogDebug("GoldSpring", "Short setup rejected - lot size computed as 0"); return; }

      double tickValue = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_VALUE);
      double tickSize  = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_SIZE);
      double proposedRisk = (tickSize > 0.0) ? (risk / tickSize * tickValue * lots) : 0.0;
      string blockReason = "";
      if(!m_risk.AllowNewTrade(proposedRisk, blockReason))
      { LogDebug("GoldSpring", "Entry skipped (portfolio risk gate): " + blockReason); return; }

      m_trade.SetExpertMagicNumber(m_p.magic);
      m_trade.SetDeviationInPoints(m_deviationPoints);
      bool ok = m_trade.SellStop(lots, entry, m_symbol, sl, tp, ORDER_TIME_GTC, 0, m_p.comment);
      if(ok) LogTrade("GoldSpring", StringFormat("Sell stop placed: vol=%.2f @ %.5f SL=%.5f TP=%.5f", lots, entry, sl, tp));
      else   LogTrade("GoldSpring", "Sell stop FAILED: " + m_trade.ResultRetcodeDescription());
   }

public:
   void Init(const string symbol, CRiskManager *riskMgr,
             const ERiskMode riskMode, const double fixedLots, const double fixedDollarRisk,
             const double riskPercent, const int deviationPoints)
   {
      m_p = GetGoldSpringParams();
      m_symbol = symbol;
      m_risk = riskMgr;
      m_riskMode = riskMode;
      m_fixedLots = fixedLots; m_fixedDollarRisk = fixedDollarRisk; m_riskPercent = riskPercent;
      m_deviationPoints = deviationPoints;

      m_lastBar = (m_symbol != "") ? iTime(m_symbol, m_p.timeframe, 0) : 0;
      m_tradesToday = 0; m_lossesToday = 0; m_dailyRealizedPnl = 0.0; m_sessionDateKey = 0;

      if(m_symbol != "") { SymbolSelect(m_symbol, true); m_trade.SetTypeFillingBySymbol(m_symbol); }
   }

   void OnTick()
   {
      if(m_symbol == "") return;
      ResetIfNewDay();
      ManagePending();

      datetime t = iTime(m_symbol, m_p.timeframe, 0);
      if(t == m_lastBar) return;
      m_lastBar = t;

      if(Bars(m_symbol, m_p.timeframe) < 5) return;
      if(m_p.enableLongs) TryLong();
      if(m_p.enableShorts) TryShort();
   }

   void OnDealClosed(const double netProfit)
   {
      m_dailyRealizedPnl += netProfit;
      m_tradesToday++;
      if(netProfit < 0.0) m_lossesToday++;
   }

   // -- Dashboard/reporting accessors --
   ulong  Magic()          const { return m_p.magic; }
   string Symbol_()         const { return m_symbol; }
   int    TradesToday()      const { return m_tradesToday; }
   int    LossesToday()       const { return m_lossesToday; }
   double DailyRealizedPnl()   const { return m_dailyRealizedPnl; }
   bool   HasOpenPosition()   { return (m_symbol != "") && PositionExistsForMagic(m_symbol, m_p.magic); }
   double OpenFloatingPnl()
   {
      if(m_symbol == "") return 0.0;
      ulong ticket = GetPositionTicketForMagic(m_symbol, m_p.magic);
      if(ticket == 0 || !PositionSelectByTicket(ticket)) return 0.0;
      return PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
   }
};

#endif // __PORTFOLIO_GOLDSPRING_ENGINE_MQH__
