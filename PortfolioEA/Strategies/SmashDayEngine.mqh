//+------------------------------------------------------------------+
//| SmashDayEngine.mqh                                               |
//| Ports PORTIFOLIO 2.9 NEWLY.mq5's CSmashDay class (Larry Williams   |
//| breakout + stop-and-reverse + optional breakeven/ATR-trail) onto   |
//| this EA's own shared infrastructure (PositionUtils/LotSizing/       |
//| RiskManager/TradeLog) rather than duplicating the reference's own   |
//| parallel CStrategyBase system. Strategy-defining values (reward,    |
//| SAR, breakeven/ATR settings, max spread) are hardcoded from the      |
//| reference's own current default inputs; the trading SYMBOL is a      |
//| real, user-editable input (not hardcoded) per explicit instruction   |
//| -- see PortfolioEA_README.md.                                        |
//+------------------------------------------------------------------+
#ifndef __PORTFOLIO_SMASHDAY_ENGINE_MQH__
#define __PORTFOLIO_SMASHDAY_ENGINE_MQH__

#include <Trade\Trade.mqh>
#include "..\Core\Types.mqh"
#include "..\Core\SymbolUtils.mqh"
#include "..\Core\PositionUtils.mqh"
#include "..\Risk\LotSizing.mqh"
#include "..\Risk\RiskManager.mqh"
#include "..\Logging\TradeLog.mqh"
#include "..\Core\MagicNumbers.mqh"

// Hardcoded, fully-populated SmashDay configuration -- PORTIFOLIO 2.9
// NEWLY.mq5's own current default input values (its "tested, live"
// configuration), verified directly against the source.
SSmashDayParams GetSmashDayParams()
{
   SSmashDayParams p;
   p.magic = MAGIC_SMASHDAY;
   p.timeframe = PERIOD_H4;
   p.reward = 2.0;
   p.useStopReverse = true;
   p.tradeDir = DIR_MODE_BOTH;
   p.useBreakeven = false; p.beActivateRR = 0.5; p.beLockRR = 0.25;
   p.useAtrTrail = false;  p.atrPeriod = 4; p.hhvPeriod = 14; p.atrMult = 2.5;
   p.disableTpWithAtr = false;
   p.maxSpreadPts = 30;
   p.comment = "PF_SmashDay";
   return p;
}

struct SSmashDayPosState { ulong ticket; bool isLong; double entry; double riskDist; bool be; };

class CSmashDayEngine
{
private:
   SSmashDayParams m_p;
   string          m_symbol;
   CTrade          m_trade;
   CRiskManager   *m_risk;
   ERiskMode       m_riskMode;
   double          m_fixedLots, m_fixedDollarRisk, m_riskPercent;
   int             m_deviationPoints;

   datetime m_lastBar;
   int      m_lastEntryDir;      // +1/-1/0 -- direction of the most recently filled entry (for SAR close-opposite)
   int      m_atrHandle;

   bool     m_setupActive, m_setupBuy;
   double   m_setupEntry, m_setupSl, m_setupTp, m_setupVol;
   bool     m_cancelPending;

   int      m_tradesToday, m_lossesToday;
   double   m_dailyRealizedPnl;
   int      m_sessionDateKey;

   SSmashDayPosState m_pos[];

   double Point_() { return SymbolInfoDouble(m_symbol, SYMBOL_POINT); }
   int    Digits_() { return (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS); }

   void ResetIfNewDay()
   {
      int todayKey = DateKeyFromBroker(TimeCurrent());
      if(todayKey == m_sessionDateKey) return;
      m_sessionDateKey = todayKey;
      m_tradesToday = 0; m_lossesToday = 0; m_dailyRealizedPnl = 0.0;
   }

   double CalcTP(const bool isLong, const double entry, const double range)
   {
      if(m_p.reward <= 0.0) return 0.0;
      if(m_p.useAtrTrail && m_p.disableTpWithAtr) return 0.0;
      return isLong ? entry + m_p.reward * range : entry - m_p.reward * range;
   }

   void GetPos(int &dir, double &vol)
   {
      dir = 0; vol = 0.0;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong t = PositionGetTicket(i); if(t == 0) continue;
         if((ulong)PositionGetInteger(POSITION_MAGIC) != m_p.magic || PositionGetString(POSITION_SYMBOL) != m_symbol) continue;
         dir = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? +1 : -1;
         vol += PositionGetDouble(POSITION_VOLUME);
      }
   }

   double CalcVol(const int newDir, const int pDir, const double pVol, const double e, const double sl)
   {
      double slDist = MathAbs(e - sl);
      double lots = CalcLotSize(m_symbol, m_riskMode, m_fixedLots, m_fixedDollarRisk, m_riskPercent, slDist);
      if(lots <= 0.0) return 0.0;
      bool hedging = (AccountInfoInteger(ACCOUNT_MARGIN_MODE) == ACCOUNT_MARGIN_MODE_RETAIL_HEDGING);
      // Stop-and-reverse on a NETTING account: the reversing order's volume
      // must also absorb the existing opposite position (MT5 nets them),
      // otherwise the account would be left flat/undersized instead of
      // holding newDir's full intended size. On a HEDGING account this
      // isn't needed -- CloseOppositeIfReversed() closes the old side
      // explicitly once the new one fills.
      if(m_p.useStopReverse && !hedging && pDir != 0 && pDir != newDir)
      {
         double minLot = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN);
         double maxLot = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MAX);
         double lotStep = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_STEP);
         if(lotStep <= 0.0) lotStep = 0.01;
         double combined = MathFloor((lots + pVol) / lotStep) * lotStep;
         lots = MathMin(MathMax(combined, minLot), maxLot);
      }
      return lots;
   }

   void Store(const bool buy, const double e, const double sl, const double tp, const double v)
   {
      m_setupActive = true; m_setupBuy = buy;
      m_setupEntry = e; m_setupSl = sl; m_setupTp = tp; m_setupVol = v;
   }

   void OnNewBar()
   {
      if(Bars(m_symbol, m_p.timeframe) < 3) return;
      m_cancelPending = true; m_setupActive = false;

      double sH = iHigh(m_symbol, m_p.timeframe, 1), sL = iLow(m_symbol, m_p.timeframe, 1), sC = iClose(m_symbol, m_p.timeframe, 1);
      double yH = iHigh(m_symbol, m_p.timeframe, 2), yL = iLow(m_symbol, m_p.timeframe, 2);
      if(sH <= sL || sH <= 0.0) return;

      bool longSetup = (sC < yL), shortSetup = (sC > yH);
      double range = sH - sL;
      int pDir; double pVol; GetPos(pDir, pVol);

      if(longSetup && m_p.tradeDir != DIR_MODE_SHORT)
      {
         if(pDir != +1 && !(pDir == -1 && !m_p.useStopReverse))
         {
            double e = sH, sl = sL, tp = CalcTP(true, e, range);
            double v = CalcVol(+1, pDir, pVol, e, sl);
            if(v > 0.0) Store(true, e, sl, tp, v);
         }
      }
      else if(shortSetup && m_p.tradeDir != DIR_MODE_LONG)
      {
         if(pDir != -1 && !(pDir == +1 && !m_p.useStopReverse))
         {
            double e = sL, sl = sH, tp = CalcTP(false, e, range);
            double v = CalcVol(-1, pDir, pVol, e, sl);
            if(v > 0.0) Store(false, e, sl, tp, v);
         }
      }
   }

   bool TryCancelAll()
   {
      int before = CountPendingForMagic(m_symbol, m_p.magic);
      if(before > 0) CancelAllPendingForMagic(m_symbol, m_p.magic);
      return CountPendingForMagic(m_symbol, m_p.magic) == 0;
   }

   void TrySubmit()
   {
      if(!IsMarketOpenForSymbol(m_symbol)) return;
      if(CountPendingForMagic(m_symbol, m_p.magic) > 0) return;

      double proposedRisk = MathAbs(m_setupEntry - m_setupSl) / (Point_() > 0 ? SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_SIZE) : 1.0)
                             * SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_VALUE) * m_setupVol;
      string blockReason = "";
      if(!m_risk.AllowNewTrade(proposedRisk, blockReason))
      { LogDebug("SmashDay", "Entry skipped (portfolio risk gate): " + blockReason); return; }

      double ask = SymbolInfoDouble(m_symbol, SYMBOL_ASK), bid = SymbolInfoDouble(m_symbol, SYMBOL_BID);
      double pt = Point_(); int dg = Digits_();
      double minDist = (double)SymbolInfoInteger(m_symbol, SYMBOL_TRADE_STOPS_LEVEL) * pt;

      if(m_p.maxSpreadPts > 0 && pt > 0.0 && (ask - bid) / pt > m_p.maxSpreadPts)
      { LogDebug("SmashDay", StringFormat("BLOCKED - spread %.0f pts > cap %d pts", (ask - bid) / pt, m_p.maxSpreadPts)); return; }

      double price = NormalizeDouble(m_setupEntry, dg), sl = NormalizeDouble(m_setupSl, dg);
      double tp = (m_setupTp > 0.0) ? NormalizeDouble(m_setupTp, dg) : 0.0;

      if(m_setupBuy && price <= ask + minDist)
      { LogDebug("SmashDay", "Setup cancelled - buy stop no longer above ask+minDist"); m_setupActive = false; return; }
      if(!m_setupBuy && price >= bid - minDist)
      { LogDebug("SmashDay", "Setup cancelled - sell stop no longer below bid-minDist"); m_setupActive = false; return; }

      m_trade.SetExpertMagicNumber(m_p.magic);
      m_trade.SetDeviationInPoints(m_deviationPoints);
      bool ok = m_setupBuy
                ? m_trade.BuyStop(m_setupVol, price, m_symbol, sl, tp, ORDER_TIME_GTC, 0, m_p.comment)
                : m_trade.SellStop(m_setupVol, price, m_symbol, sl, tp, ORDER_TIME_GTC, 0, m_p.comment);

      if(ok)
      {
         m_lastEntryDir = m_setupBuy ? +1 : -1;
         m_setupActive = false;
         LogTrade("SmashDay", StringFormat("%s stop placed: vol=%.2f @ %.5f SL=%.5f TP=%.5f",
                  (m_setupBuy ? "Buy" : "Sell"), m_setupVol, price, sl, tp));
         return;
      }

      uint rc = m_trade.ResultRetcode();
      LogTrade("SmashDay", StringFormat("Stop order FAILED rc=%u: %s", rc, m_trade.ResultRetcodeDescription()));
      // Retryable errors (requote/market-closed/trade-context-busy/no-quotes)
      // -- keep the setup armed and retry next tick, exactly like the
      // reference. Anything else: give up on this setup.
      if(rc == 10018 || rc == 10006 || rc == 10004 || rc == 10021) return;
      m_setupActive = false;
   }

   void Sync()
   {
      for(int i = ArraySize(m_pos) - 1; i >= 0; i--)
      {
         if(!PositionSelectByTicket(m_pos[i].ticket))
         {
            int sz = ArraySize(m_pos);
            for(int j = i; j < sz - 1; j++) m_pos[j] = m_pos[j + 1];
            ArrayResize(m_pos, sz - 1);
         }
      }
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong tk = PositionGetTicket(i); if(tk == 0) continue;
         if((ulong)PositionGetInteger(POSITION_MAGIC) != m_p.magic || PositionGetString(POSITION_SYMBOL) != m_symbol) continue;
         bool found = false;
         for(int j = 0; j < ArraySize(m_pos); j++) if(m_pos[j].ticket == tk) { found = true; break; }
         if(!found)
         {
            int sz = ArraySize(m_pos); ArrayResize(m_pos, sz + 1);
            m_pos[sz].ticket = tk;
            m_pos[sz].isLong = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
            m_pos[sz].entry = PositionGetDouble(POSITION_PRICE_OPEN);
            m_pos[sz].riskDist = MathAbs(PositionGetDouble(POSITION_PRICE_OPEN) - PositionGetDouble(POSITION_SL));
            m_pos[sz].be = false;
         }
      }
   }

   void ApplyBE()
   {
      for(int i = 0; i < ArraySize(m_pos); i++)
      {
         if(m_pos[i].be) continue;
         if(!PositionSelectByTicket(m_pos[i].ticket)) continue;
         double sl = PositionGetDouble(POSITION_SL), e = m_pos[i].entry, rD = m_pos[i].riskDist;
         double price = PositionGetDouble(POSITION_PRICE_CURRENT);
         int dg = Digits_();
         double actD = m_p.beActivateRR * rD, lockD = m_p.beLockRR * rD;
         double newSL; bool reached;
         if(m_pos[i].isLong) { newSL = NormalizeDouble(e + lockD, dg); reached = (price >= e + actD); if(!reached || sl >= newSL) continue; }
         else                { newSL = NormalizeDouble(e - lockD, dg); reached = (price <= e - actD); if(!reached || sl <= newSL) continue; }
         if(ModifyPositionSlTp(m_symbol, m_pos[i].ticket, newSL, PositionGetDouble(POSITION_TP)))
            m_pos[i].be = true;
      }
   }

   void ApplyATR()
   {
      if(m_atrHandle == INVALID_HANDLE || ArraySize(m_pos) == 0) return;
      double a[1];
      if(CopyBuffer(m_atrHandle, 0, 1, 1, a) < 1) return;
      double atr = a[0]; if(atr <= 0.0) return;

      int dg = Digits_(); double pt = Point_();
      double minDist = (double)SymbolInfoInteger(m_symbol, SYMBOL_TRADE_STOPS_LEVEL) * pt;
      double ask = SymbolInfoDouble(m_symbol, SYMBOL_ASK), bid = SymbolInfoDouble(m_symbol, SYMBOL_BID);

      for(int i = 0; i < ArraySize(m_pos); i++)
      {
         if(!PositionSelectByTicket(m_pos[i].ticket)) continue;
         double curSL = PositionGetDouble(POSITION_SL), curTP = PositionGetDouble(POSITION_TP), newSL;
         if(m_pos[i].isLong)
         {
            double hhv = 0.0;
            for(int b = 1; b <= m_p.hhvPeriod; b++) { double h = iHigh(m_symbol, m_p.timeframe, b); if(h > hhv) hhv = h; }
            newSL = NormalizeDouble(hhv - m_p.atrMult * atr, dg);
            if(newSL <= curSL) continue;
            if(newSL >= bid - minDist) continue;
         }
         else
         {
            double llv = DBL_MAX;
            for(int b = 1; b <= m_p.hhvPeriod; b++) { double l = iLow(m_symbol, m_p.timeframe, b); if(l < llv) llv = l; }
            newSL = NormalizeDouble(llv + m_p.atrMult * atr, dg);
            if(newSL >= curSL) continue;
            if(newSL <= ask + minDist) continue;
         }
         ModifyPositionSlTp(m_symbol, m_pos[i].ticket, newSL, curTP);
      }
   }

   void CloseOppositeIfReversed()
   {
      if(m_lastEntryDir == 0) return;
      bool haveNew = false;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong t = PositionGetTicket(i); if(t == 0) continue;
         if((ulong)PositionGetInteger(POSITION_MAGIC) != m_p.magic || PositionGetString(POSITION_SYMBOL) != m_symbol) continue;
         int d = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? +1 : -1;
         if(d == m_lastEntryDir) { haveNew = true; break; }
      }
      if(!haveNew) return;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong t = PositionGetTicket(i); if(t == 0) continue;
         if((ulong)PositionGetInteger(POSITION_MAGIC) != m_p.magic || PositionGetString(POSITION_SYMBOL) != m_symbol) continue;
         int d = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? +1 : -1;
         if(d != m_lastEntryDir) m_trade.PositionClose(t);
      }
   }

public:
   void Init(const string symbol, CRiskManager *riskMgr,
             const ERiskMode riskMode, const double fixedLots, const double fixedDollarRisk,
             const double riskPercent, const int deviationPoints)
   {
      m_p = GetSmashDayParams();
      m_symbol = symbol;
      m_risk = riskMgr;
      m_riskMode = riskMode;
      m_fixedLots = fixedLots; m_fixedDollarRisk = fixedDollarRisk; m_riskPercent = riskPercent;
      m_deviationPoints = deviationPoints;

      m_lastBar = (m_symbol != "") ? iTime(m_symbol, m_p.timeframe, 0) : 0;
      m_lastEntryDir = 0;
      m_atrHandle = INVALID_HANDLE;
      m_setupActive = false; m_cancelPending = false;
      ArrayResize(m_pos, 0);
      m_tradesToday = 0; m_lossesToday = 0; m_dailyRealizedPnl = 0.0; m_sessionDateKey = 0;

      if(m_symbol != "")
      {
         SymbolSelect(m_symbol, true);
         m_trade.SetTypeFillingBySymbol(m_symbol);
         if(m_p.useAtrTrail) m_atrHandle = iATR(m_symbol, m_p.timeframe, m_p.atrPeriod);
      }
   }

   void Deinit() { if(m_atrHandle != INVALID_HANDLE) IndicatorRelease(m_atrHandle); }

   void OnTick()
   {
      if(m_symbol == "") return;
      ResetIfNewDay();

      if(m_p.useStopReverse) CloseOppositeIfReversed();
      Sync();
      if(m_p.useBreakeven) ApplyBE();
      if(m_p.useAtrTrail) ApplyATR();

      if(m_cancelPending)
      {
         if(!TryCancelAll()) return;
         m_cancelPending = false;
      }
      if(m_setupActive) TrySubmit();

      datetime t = iTime(m_symbol, m_p.timeframe, 0);
      if(t == m_lastBar) return;
      m_lastBar = t;
      OnNewBar();
   }

   void OnDealClosed(const double netProfit)
   {
      m_dailyRealizedPnl += netProfit;
      m_tradesToday++;        // counted on close, since entries are pending stops (fills, not sends)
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

#endif // __PORTFOLIO_SMASHDAY_ENGINE_MQH__
