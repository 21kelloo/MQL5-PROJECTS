//+------------------------------------------------------------------+
//|                                                   Portfolio_EA.mq5 |
//|   Multi-strategy portfolio EA - runs 4 strategies, each on its     |
//|   own symbol, from a single chart attachment.                      |
//|                                                                    |
//|   Strategies:                                                      |
//|     1. Outside Bar (long only)   - daily outside-bar fade          |
//|     2. SmashDay                  - Larry Williams breakout + SAR    |
//|     3. GoldSpring Turtle Soup    - false-breakout reversal          |
//|     4. ORB (Fabio)               - opening-range breakout           |
//|                                                                    |
//|   RISK is SHARED across all strategies: one mode (fixed $ or        |
//|   % equity), one set of values, applied to every trade.            |
//|                                                                    |
//|   Defaults below are taken from the supplied .set files so the      |
//|   portfolio behaves like your tuned single-EA configs.             |
//|                                                                    |
//|   DEPLOYMENT: built for LIVE / DEMO on one chart trading several    |
//|   symbols. MT5's Strategy Tester is single-symbol; to validate     |
//|   each leg keep backtesting the individual EAs on their own symbol. |
//+------------------------------------------------------------------+
#property copyright "Built for Elyse"
#property version   "1.00"
#property strict

#include <Trade/Trade.mqh>

//==================================================================
//  SHARED ENUMS
//==================================================================
enum ENUM_PF_RISK
{
   PF_RISK_FIXED_DOLLAR   = 0,   // Fixed dollar risk per trade
   PF_RISK_PERCENT_EQUITY = 1    // Fixed % of equity per trade
};
enum ENUM_PF_DIR
{
   PF_DIR_BOTH  = 0,   // Buy + Sell
   PF_DIR_LONG  = 1,   // Buy only
   PF_DIR_SHORT = 2    // Sell only
};
enum ENUM_FB_SL
{
   FB_SL_OR_EDGE         = 0,   // Opposite edge of range
   FB_SL_FIXED_PTS       = 1,   // Fixed points from entry
   FB_SL_BREAKOUT_CANDLE = 2    // Low/high of breakout candle
};
enum ENUM_FB_ORSL
{
   FB_ORSL_OPPOSITE = 0,        // Opposite range edge
   FB_ORSL_MID      = 1         // Range midpoint
};
enum ENUM_FB_TP
{
   FB_TP_NONE        = 0,       // No TP (hard close only)
   FB_TP_RISK_REWARD = 1,       // R multiple of SL
   FB_TP_FIXED_PTS   = 2        // Fixed points
};

//==================================================================
//  INPUTS
//==================================================================
input group "============  SHARED RISK (all strategies)  ============"
input ENUM_PF_RISK InpRiskMode      = PF_RISK_PERCENT_EQUITY; // Risk mode (shared by every strategy)
input double       InpFixedDollar   = 1000.0;                 // Fixed $ risk per trade
input double       InpRiskPercent   = 1.0;                    // Risk % of equity per trade

input group "------------  1) OUTSIDE BAR (long only)  ------------"
input bool            InpOB_Enable        = true;            // Enable Outside Bar
input string          InpOB_Symbol        = "EURUSD";        // Symbol
input ENUM_TIMEFRAMES InpOB_Timeframe     = PERIOD_D1;       // Timeframe
input double          InpOB_StopLossPips  = 200.0;           // Stop loss (pips)
input bool            InpOB_RequireCloseBelowLow = true;     // Require close < prior low
input double          InpOB_MaxSpreadPips = 0.0;             // Max spread to enter (0 = off)
input int             InpOB_ActionDelaySec    = 60;          // Wait after bar open before acting
input int             InpOB_MaxActionDelayMin = 60;          // Drop stale entry after N minutes
input long            InpOB_Magic         = 910001;          // Magic number

input group "------------  2) SMASHDAY (breakout)  ------------"
input bool            InpSD_Enable        = true;            // Enable SmashDay
input string          InpSD_Symbol        = "EURUSD";        // Symbol
input ENUM_TIMEFRAMES InpSD_Timeframe     = PERIOD_H4;       // Timeframe
input double          InpSD_Reward        = 2.0;             // Reward:Risk (0 = no fixed TP)
input bool            InpSD_UseStopReverse= true;            // Reverse on opposite signal
input ENUM_PF_DIR     InpSD_TradeDir      = PF_DIR_BOTH;     // Allowed directions
input bool            InpSD_UseBreakeven  = false;           // Enable breakeven
input double          InpSD_BEActivateRR  = 0.5;             // BE activate at R
input double          InpSD_BELockRR      = 0.25;            // BE lock at R
input bool            InpSD_UseATRTrail   = false;           // Enable ATR Chandelier trail
input int             InpSD_ATRPeriod     = 4;               // ATR period
input int             InpSD_HHVPeriod     = 14;              // HHV/LLV lookback
input double          InpSD_ATRMult       = 2.5;             // ATR multiplier
input bool            InpSD_DisableTPWithATR = false;        // Drop fixed TP when ATR trail on
input int             InpSD_MaxSpreadPts  = 30;              // Max spread (points)
input long            InpSD_Magic         = 20240626;        // Magic number

input group "------------  3) GOLDSPRING (turtle soup)  ------------"
input bool            InpGS_Enable        = true;            // Enable GoldSpring
input string          InpGS_Symbol        = "XAUUSD";        // Symbol
input ENUM_TIMEFRAMES InpGS_Timeframe     = PERIOD_H4;       // Timeframe
input bool            InpGS_EnableLongs   = true;            // Trade long (spring) setups
input bool            InpGS_EnableShorts  = true;            // Trade short (upthrust) setups
input double          InpGS_RR            = 1.0;             // Reward:Risk
input bool            InpGS_BreakoutInDir = false;           // Require breakout candle pushes in dir
input bool            InpGS_RequireCloseBeyond = false;      // Require breakout candle closes beyond ref
input bool            InpGS_CancelOnRetest= true;            // Cancel pending on range retest
input int             InpGS_ExpiryBars    = 0;              // Pending expiry in bars (0 = off)
input bool            InpGS_OneTradeAtTime= false;           // Only one position/pending at a time
input bool            InpGS_TradeMon      = true;            // Monday
input bool            InpGS_TradeTue      = true;            // Tuesday
input bool            InpGS_TradeWed      = true;            // Wednesday
input bool            InpGS_TradeThu      = true;            // Thursday
input bool            InpGS_TradeFri      = true;            // Friday
input long            InpGS_Magic         = 990011;          // Magic number

input group "------------  4) ORB / FABIO (opening range)  ------------"
input bool            InpFB_Enable        = true;            // Enable ORB
input string          InpFB_Symbol        = "EURUSD";        // Symbol
input int             InpFB_OrStartHourGMT   = 16;           // OR start hour (GMT)
input int             InpFB_OrStartMinGMT    = 30;           // OR start minute (GMT)
input int             InpFB_OrDurationMin    = 30;           // OR duration (minutes)
input int             InpFB_BrokerUtcOffset  = 2;            // Broker UTC offset (hours)  *** set to YOUR broker (setfile had 0) ***
input int             InpFB_CutoffHourGMT    = 18;           // No new entries after (GMT hour)
input int             InpFB_CutoffMinGMT     = 0;            // No new entries after (GMT min)
input int             InpFB_HardCloseHourGMT = 22;           // Force-close hour (GMT)
input int             InpFB_HardCloseMinGMT  = 55;           // Force-close minute (GMT)
input ENUM_TIMEFRAMES InpFB_BreakoutTf       = PERIOD_M15;   // Breakout confirmation TF
input int             InpFB_BeyondPts        = 200;          // Min close beyond range (points)
input ENUM_PF_DIR     InpFB_DirFilter        = PF_DIR_BOTH;  // Allowed directions
input bool            InpFB_UseSpreadFilter  = false;        // Enable spread filter
input int             InpFB_MaxSpreadPts     = 50;           // Max spread (points)
input ENUM_FB_SL      InpFB_SlMode           = FB_SL_OR_EDGE;// SL mode
input ENUM_FB_ORSL    InpFB_OrSlPlace        = FB_ORSL_OPPOSITE; // OR SL placement
input int             InpFB_SlBufferPts      = 10;           // SL buffer past OR edge (points)
input int             InpFB_FixedSlPts       = 500;          // Fixed SL distance (points)
input bool            InpFB_UseBoCandleBuffer= true;         // Buffer past breakout-candle wick
input int             InpFB_BoCandleBufferPts= 20;           // Breakout-candle SL buffer (points)
input ENUM_FB_TP      InpFB_TpMode           = FB_TP_RISK_REWARD; // TP mode
input double          InpFB_TpRR             = 0.8;          // TP R:R
input int             InpFB_FixedTpPts       = 5000;         // Fixed TP distance (points)
input double          InpFB_MaxDailyLossPct  = 4.0;          // Max daily loss % (stops ORB for the day)
input int             InpFB_MaxTradesPerDay  = 1;            // Max ORB trades per day
input bool            InpFB_UseTrailing      = false;        // Enable trailing stop
input int             InpFB_TrailStartPts    = 4000;         // Trail activation (points)
input int             InpFB_TrailStepPts     = 1000;         // Trail step (points)
input bool            InpFB_ShowObjects      = true;         // Draw OR lines
input long            InpFB_Magic            = 29042802;     // Magic number

input group "============  GENERAL  ============"
input int             InpSlippagePts      = 30;              // Max deviation (points)
input bool            InpUseTimer         = true;            // Drive all symbols via 1s timer (recommended)

//==================================================================
//  GLOBAL SHARED RISK SIZER (reads the shared inputs above)
//==================================================================
double PF_RiskMoney()
{
   if(InpRiskMode == PF_RISK_FIXED_DOLLAR)
      return InpFixedDollar;
   return AccountInfoDouble(ACCOUNT_EQUITY) * InpRiskPercent / 100.0;
}

//==================================================================
//  BASE STRATEGY CLASS
//==================================================================
class CStrategyBase
{
protected:
   string          m_sym;
   long            m_magic;
   ENUM_TIMEFRAMES m_tf;
   string          m_comment;
   bool            m_enabled;
   CTrade          m_trade;

public:
   void BaseInit(string sym, long magic, ENUM_TIMEFRAMES tf, string comment, bool enabled)
   {
      m_sym = sym; m_magic = magic; m_tf = tf; m_comment = comment; m_enabled = enabled;
      m_trade.SetExpertMagicNumber((ulong)magic);
      m_trade.SetDeviationInPoints(InpSlippagePts);
      if(m_sym != "")
      {
         SymbolSelect(m_sym, true);
         m_trade.SetTypeFillingBySymbol(m_sym);
      }
   }
   bool Active() { return (m_enabled && m_sym != ""); }

   double Pip()
   {
      int d = (int)SymbolInfoInteger(m_sym, SYMBOL_DIGITS);
      double pt = SymbolInfoDouble(m_sym, SYMBOL_POINT);
      return (d == 3 || d == 5) ? pt * 10.0 : pt;
   }
   double Point_() { return SymbolInfoDouble(m_sym, SYMBOL_POINT); }
   int    Digits_(){ return (int)SymbolInfoInteger(m_sym, SYMBOL_DIGITS); }

   double NormLot(double lots)
   {
      double mn = SymbolInfoDouble(m_sym, SYMBOL_VOLUME_MIN);
      double mx = SymbolInfoDouble(m_sym, SYMBOL_VOLUME_MAX);
      double st = SymbolInfoDouble(m_sym, SYMBOL_VOLUME_STEP);
      if(st <= 0) st = 0.01;
      lots = MathFloor(lots / st) * st;
      return MathMin(MathMax(lots, mn), mx);
   }

   // Shared risk-based lot sizing (fixed $ or % equity)
   double CalcLots(double entry, double sl)
   {
      double slDist = MathAbs(entry - sl);
      double riskMoney = PF_RiskMoney();
      if(slDist <= 0 || riskMoney <= 0) return 0;
      double tickVal  = SymbolInfoDouble(m_sym, SYMBOL_TRADE_TICK_VALUE);
      double tickSize = SymbolInfoDouble(m_sym, SYMBOL_TRADE_TICK_SIZE);
      if(tickVal <= 0 || tickSize <= 0) return 0;
      double moneyPerLot = (slDist / tickSize) * tickVal;
      if(moneyPerLot <= 0) return 0;
      return NormLot(riskMoney / moneyPerLot);
   }

   bool IsMarketOpen()
   {
      if((ENUM_SYMBOL_TRADE_MODE)SymbolInfoInteger(m_sym, SYMBOL_TRADE_MODE)
         == SYMBOL_TRADE_MODE_DISABLED) return false;
      datetime now = TimeCurrent();
      MqlDateTime dt; TimeToStruct(now, dt);
      ENUM_DAY_OF_WEEK dow = (ENUM_DAY_OF_WEEK)dt.day_of_week;
      int tod = dt.hour*3600 + dt.min*60 + dt.sec;
      datetime f, t;
      for(uint s = 0; SymbolInfoSessionTrade(m_sym, dow, s, f, t); s++)
         if(tod >= (int)f && tod < (int)t) return true;
      return false;
   }

   int CountPositions()
   {
      int n = 0;
      for(int i = PositionsTotal()-1; i >= 0; i--)
      {
         ulong tk = PositionGetTicket(i);
         if(tk == 0) continue;
         if(PositionGetString(POSITION_SYMBOL)==m_sym && PositionGetInteger(POSITION_MAGIC)==m_magic) n++;
      }
      return n;
   }
   int CountPending()
   {
      int n = 0;
      for(int i = OrdersTotal()-1; i >= 0; i--)
      {
         ulong tk = OrderGetTicket(i);
         if(tk == 0) continue;
         if(OrderGetString(ORDER_SYMBOL)==m_sym && OrderGetInteger(ORDER_MAGIC)==m_magic) n++;
      }
      return n;
   }
   bool HasActive() { return (CountPositions() > 0 || CountPending() > 0); }

   void DeleteMyPendings()
   {
      for(int i = OrdersTotal()-1; i >= 0; i--)
      {
         ulong tk = OrderGetTicket(i);
         if(tk == 0) continue;
         if(OrderGetString(ORDER_SYMBOL)==m_sym && OrderGetInteger(ORDER_MAGIC)==m_magic)
            m_trade.OrderDelete(tk);
      }
   }
   void CloseMyPositions()
   {
      for(int i = PositionsTotal()-1; i >= 0; i--)
      {
         ulong tk = PositionGetTicket(i);
         if(tk == 0) continue;
         if(PositionGetString(POSITION_SYMBOL)==m_sym && PositionGetInteger(POSITION_MAGIC)==m_magic)
            m_trade.PositionClose(tk);
      }
   }
};

//==================================================================
//  STRATEGY 1 : OUTSIDE BAR (long only, deferred execution)
//==================================================================
class COutsideBar : public CStrategyBase
{
   double   m_slPips;
   bool     m_reqCloseBelow;
   double   m_maxSpreadPips;
   int      m_delaySec;
   int      m_maxDelayMin;
   datetime m_lastBar;
   bool     m_pendExit, m_pendEntry;
public:
   void Init()
   {
      BaseInit(InpOB_Symbol, InpOB_Magic, InpOB_Timeframe, "PF_OutsideBar", InpOB_Enable);
      m_slPips=InpOB_StopLossPips; m_reqCloseBelow=InpOB_RequireCloseBelowLow;
      m_maxSpreadPips=InpOB_MaxSpreadPips; m_delaySec=InpOB_ActionDelaySec; m_maxDelayMin=InpOB_MaxActionDelayMin;
      m_lastBar=(m_sym!="")? iTime(m_sym,m_tf,0):0; m_pendExit=false; m_pendEntry=false;
   }
   double OB_entry()
   {
      for(int i=PositionsTotal()-1;i>=0;i--){ ulong tk=PositionGetTicket(i); if(tk==0)continue;
         if(PositionGetString(POSITION_SYMBOL)==m_sym && PositionGetInteger(POSITION_MAGIC)==m_magic)
            return PositionGetDouble(POSITION_PRICE_OPEN); }
      return 0;
   }
   bool SetupValid()
   {
      double h1=iHigh(m_sym,m_tf,1), l1=iLow(m_sym,m_tf,1), c1=iClose(m_sym,m_tf,1);
      double h2=iHigh(m_sym,m_tf,2), l2=iLow(m_sym,m_tf,2);
      bool outside=(h1>h2)&&(l1<l2);
      bool below=(c1<l2);
      return (outside && (!m_reqCloseBelow || below));
   }
   bool SpreadOK()
   {
      if(m_maxSpreadPips<=0) return true;
      double sp=(SymbolInfoDouble(m_sym,SYMBOL_ASK)-SymbolInfoDouble(m_sym,SYMBOL_BID))/Pip();
      return (sp<=m_maxSpreadPips);
   }
   void Process()
   {
      if(!Active()) return;
      datetime cur=iTime(m_sym,m_tf,0);
      if(cur!=m_lastBar)
      {
         m_lastBar=cur;
         bool inPos=(CountPositions()>0);
         m_pendExit=false;
         if(inPos){ double e=OB_entry(); double c1=iClose(m_sym,m_tf,1); if(e>0 && c1>e) m_pendExit=true; }
         m_pendEntry=(SetupValid() && (!inPos || m_pendExit));
      }
      if(!m_pendExit && !m_pendEntry) return;

      long barSec=PeriodSeconds(m_tf); long eff=m_delaySec; if(barSec>0 && eff>barSec/4) eff=barSec/4;
      if(TimeCurrent()-m_lastBar < eff) return;
      if(!IsMarketOpen()) return;

      if(m_pendExit){ if(CountPositions()>0 && !m_trade.PositionClose(m_sym)) return; m_pendExit=false; }
      if(m_pendEntry)
      {
         if(TimeCurrent()-m_lastBar > (long)m_maxDelayMin*60){ m_pendEntry=false; return; }
         if(CountPositions()==0)
         {
            if(!SpreadOK()) return;
            double ask=SymbolInfoDouble(m_sym,SYMBOL_ASK);
            double slDist=m_slPips*Pip();
            double sl=NormalizeDouble(ask-slDist,Digits_());
            double lots=CalcLots(ask,ask-slDist);
            if(lots<=0) return;
            if(m_trade.Buy(lots,m_sym,0.0,sl,0.0,m_comment))
            {
               // anchor SL to fill
               if(PositionSelect(m_sym)){ double op=PositionGetDouble(POSITION_PRICE_OPEN);
                  m_trade.PositionModify(m_sym,NormalizeDouble(op-slDist,Digits_()),0.0); }
               m_pendEntry=false;
            }
         }
         else m_pendEntry=false;
      }
   }
};

//==================================================================
//  STRATEGY 2 : SMASHDAY (breakout + SAR + BE + ATR trail)
//==================================================================
struct SDPos { ulong ticket; bool isLong; double entry; double riskDist; bool be; };
class CSmashDay : public CStrategyBase
{
   double        m_reward; bool m_sar; ENUM_PF_DIR m_dir;
   bool          m_useBE; double m_beAct, m_beLock;
   bool          m_useATR; int m_atrP, m_hhvP; double m_atrMult; bool m_disableTPwithATR;
   int           m_maxSpread;
   datetime      m_lastBar; int m_lastEntryDir; int m_atrHandle;
   bool          m_setupActive, m_setupBuy; double m_sE,m_sSL,m_sTP,m_sVol;
   bool          m_cancelPending;
   SDPos         m_pos[];
public:
   void Init()
   {
      BaseInit(InpSD_Symbol, InpSD_Magic, InpSD_Timeframe, "PF_SmashDay", InpSD_Enable);
      m_reward=InpSD_Reward; m_sar=InpSD_UseStopReverse; m_dir=InpSD_TradeDir;
      m_useBE=InpSD_UseBreakeven; m_beAct=InpSD_BEActivateRR; m_beLock=InpSD_BELockRR;
      m_useATR=InpSD_UseATRTrail; m_atrP=InpSD_ATRPeriod; m_hhvP=InpSD_HHVPeriod; m_atrMult=InpSD_ATRMult;
      m_disableTPwithATR=InpSD_DisableTPWithATR; m_maxSpread=InpSD_MaxSpreadPts;
      m_lastBar=(m_sym!="")? iTime(m_sym,m_tf,0):0; m_lastEntryDir=0; m_atrHandle=INVALID_HANDLE;
      m_setupActive=false; m_cancelPending=false; ArrayResize(m_pos,0);
      if(m_enabled && m_useATR && m_sym!="") m_atrHandle=iATR(m_sym,m_tf,m_atrP);
   }
   void Deinit(){ if(m_atrHandle!=INVALID_HANDLE) IndicatorRelease(m_atrHandle); }

   void Process()
   {
      if(!Active()) return;
      if(m_sar) CloseOppositeIfReversed();
      Sync();
      if(m_useBE) ApplyBE();
      if(m_useATR) ApplyATR();
      if(m_cancelPending){ if(!TryCancelAll()) return; m_cancelPending=false; }
      if(m_setupActive) TrySubmit();
      datetime t=iTime(m_sym,m_tf,0);
      if(t==m_lastBar) return;
      m_lastBar=t; OnNewBar();
   }
   double CalcTP(bool isLong,double entry,double range)
   {
      if(m_reward<=0) return 0;
      if(m_useATR && m_disableTPwithATR) return 0;
      return isLong? entry+m_reward*range : entry-m_reward*range;
   }
   void OnNewBar()
   {
      if(Bars(m_sym,m_tf)<3) return;
      m_cancelPending=true; m_setupActive=false;
      double sH=iHigh(m_sym,m_tf,1), sL=iLow(m_sym,m_tf,1), sC=iClose(m_sym,m_tf,1);
      double yH=iHigh(m_sym,m_tf,2), yL=iLow(m_sym,m_tf,2);
      if(sH<=sL||sH<=0) return;
      bool longS=(sC<yL), shortS=(sC>yH); double range=sH-sL;
      int pDir; double pVol; GetPos(pDir,pVol);
      if(longS && m_dir!=PF_DIR_SHORT)
      {
         if(pDir!=+1 && !(pDir==-1 && !m_sar))
         { double e=sH,sl=sL,tp=CalcTP(true,e,range); double v=CalcVol(+1,pDir,pVol,e,sl);
           if(v>0) Store(true,e,sl,tp,v); }
      }
      else if(shortS && m_dir!=PF_DIR_LONG)
      {
         if(pDir!=-1 && !(pDir==+1 && !m_sar))
         { double e=sL,sl=sH,tp=CalcTP(false,e,range); double v=CalcVol(-1,pDir,pVol,e,sl);
           if(v>0) Store(false,e,sl,tp,v); }
      }
   }
   void Store(bool buy,double e,double sl,double tp,double v)
   { m_setupActive=true; m_setupBuy=buy; m_sE=e; m_sSL=sl; m_sTP=tp; m_sVol=v; }

   void TrySubmit()
   {
      if(!IsMarketOpen()) return;
      if(CountPending()>0) return;
      double ask=SymbolInfoDouble(m_sym,SYMBOL_ASK), bid=SymbolInfoDouble(m_sym,SYMBOL_BID);
      double pt=Point_(); int dg=Digits_();
      double minDist=(double)SymbolInfoInteger(m_sym,SYMBOL_TRADE_STOPS_LEVEL)*pt;
      if(m_maxSpread>0 && (ask-bid)/pt>m_maxSpread) return;
      double price=NormalizeDouble(m_sE,dg), sl=NormalizeDouble(m_sSL,dg);
      double tp=(m_sTP>0)?NormalizeDouble(m_sTP,dg):0.0;
      if(m_setupBuy  && price<=ask+minDist){ m_setupActive=false; return; }
      if(!m_setupBuy && price>=bid-minDist){ m_setupActive=false; return; }
      bool ok = m_setupBuy ? m_trade.BuyStop(m_sVol,price,m_sym,sl,tp,ORDER_TIME_GTC,0,m_comment)
                           : m_trade.SellStop(m_sVol,price,m_sym,sl,tp,ORDER_TIME_GTC,0,m_comment);
      if(ok){ m_lastEntryDir=m_setupBuy?+1:-1; m_setupActive=false; return; }
      uint rc=m_trade.ResultRetcode();
      if(rc==10018||rc==10006||rc==10004||rc==10021) return;
      m_setupActive=false;
   }
   bool TryCancelAll(){ DeleteMyPendings(); return (CountPending()==0); }

   double CalcVol(int newDir,int pDir,double pVol,double e,double sl)
   {
      double lots=CalcLots(e,sl); if(lots<=0) return 0;
      bool hedging=(AccountInfoInteger(ACCOUNT_MARGIN_MODE)==ACCOUNT_MARGIN_MODE_RETAIL_HEDGING);
      if(m_sar && !hedging && pDir!=0 && pDir!=newDir) lots=NormLot(lots+pVol);
      return lots;
   }
   void GetPos(int &dir,double &vol)
   {
      dir=0; vol=0;
      for(int i=PositionsTotal()-1;i>=0;i--){ ulong t=PositionGetTicket(i); if(t==0)continue;
         if(PositionGetInteger(POSITION_MAGIC)!=m_magic||PositionGetString(POSITION_SYMBOL)!=m_sym)continue;
         dir=(PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY)?+1:-1; vol+=PositionGetDouble(POSITION_VOLUME); }
   }
   void Sync()
   {
      for(int i=ArraySize(m_pos)-1;i>=0;i--)
         if(!PositionSelectByTicket(m_pos[i].ticket))
         { int sz=ArraySize(m_pos); for(int j=i;j<sz-1;j++) m_pos[j]=m_pos[j+1]; ArrayResize(m_pos,sz-1); }
      for(int i=PositionsTotal()-1;i>=0;i--){ ulong tk=PositionGetTicket(i); if(tk==0)continue;
         if(PositionGetInteger(POSITION_MAGIC)!=m_magic||PositionGetString(POSITION_SYMBOL)!=m_sym)continue;
         bool found=false; for(int j=0;j<ArraySize(m_pos);j++) if(m_pos[j].ticket==tk){found=true;break;}
         if(!found){ int sz=ArraySize(m_pos); ArrayResize(m_pos,sz+1);
            m_pos[sz].ticket=tk; m_pos[sz].isLong=(PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY);
            m_pos[sz].entry=PositionGetDouble(POSITION_PRICE_OPEN);
            m_pos[sz].riskDist=MathAbs(PositionGetDouble(POSITION_PRICE_OPEN)-PositionGetDouble(POSITION_SL));
            m_pos[sz].be=false; } }
   }
   void ApplyBE()
   {
      for(int i=0;i<ArraySize(m_pos);i++){ if(m_pos[i].be)continue;
         if(!PositionSelectByTicket(m_pos[i].ticket))continue;
         double sl=PositionGetDouble(POSITION_SL), e=m_pos[i].entry, rD=m_pos[i].riskDist;
         double price=PositionGetDouble(POSITION_PRICE_CURRENT); int dg=Digits_();
         double actD=m_beAct*rD, lockD=m_beLock*rD; double newSL; bool reached;
         if(m_pos[i].isLong){ newSL=NormalizeDouble(e+lockD,dg); reached=(price>=e+actD); if(!reached||sl>=newSL)continue; }
         else { newSL=NormalizeDouble(e-lockD,dg); reached=(price<=e-actD); if(!reached||sl<=newSL)continue; }
         if(m_trade.PositionModify(m_pos[i].ticket,newSL,PositionGetDouble(POSITION_TP))) m_pos[i].be=true; }
   }
   void ApplyATR()
   {
      if(m_atrHandle==INVALID_HANDLE||ArraySize(m_pos)==0) return;
      double a[1]; if(CopyBuffer(m_atrHandle,0,1,1,a)<1) return; double atr=a[0]; if(atr<=0) return;
      int dg=Digits_(); double pt=Point_(); double minDist=(double)SymbolInfoInteger(m_sym,SYMBOL_TRADE_STOPS_LEVEL)*pt;
      double ask=SymbolInfoDouble(m_sym,SYMBOL_ASK), bid=SymbolInfoDouble(m_sym,SYMBOL_BID);
      for(int i=0;i<ArraySize(m_pos);i++){ if(!PositionSelectByTicket(m_pos[i].ticket))continue;
         double curSL=PositionGetDouble(POSITION_SL), curTP=PositionGetDouble(POSITION_TP), newSL;
         if(m_pos[i].isLong){ double hhv=0; for(int b=1;b<=m_hhvP;b++){ double h=iHigh(m_sym,m_tf,b); if(h>hhv)hhv=h; }
            newSL=NormalizeDouble(hhv-m_atrMult*atr,dg); if(newSL<=curSL)continue; if(newSL>=bid-minDist)continue; }
         else { double llv=DBL_MAX; for(int b=1;b<=m_hhvP;b++){ double l=iLow(m_sym,m_tf,b); if(l<llv)llv=l; }
            newSL=NormalizeDouble(llv+m_atrMult*atr,dg); if(newSL>=curSL)continue; if(newSL<=ask+minDist)continue; }
         m_trade.PositionModify(m_pos[i].ticket,newSL,curTP); }
   }
   void CloseOppositeIfReversed()
   {
      if(m_lastEntryDir==0) return;
      bool haveNew=false;
      for(int i=PositionsTotal()-1;i>=0;i--){ ulong t=PositionGetTicket(i); if(t==0)continue;
         if(PositionGetInteger(POSITION_MAGIC)!=m_magic||PositionGetString(POSITION_SYMBOL)!=m_sym)continue;
         int d=(PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY)?+1:-1; if(d==m_lastEntryDir){haveNew=true;break;} }
      if(!haveNew) return;
      for(int i=PositionsTotal()-1;i>=0;i--){ ulong t=PositionGetTicket(i); if(t==0)continue;
         if(PositionGetInteger(POSITION_MAGIC)!=m_magic||PositionGetString(POSITION_SYMBOL)!=m_sym)continue;
         int d=(PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY)?+1:-1; if(d!=m_lastEntryDir) m_trade.PositionClose(t); }
   }
};

//==================================================================
//  STRATEGY 3 : GOLDSPRING TURTLE SOUP
//==================================================================
class CGoldSpring : public CStrategyBase
{
   bool   m_long,m_short; double m_rr; bool m_brkInDir,m_reqBeyond;
   bool   m_cancelRetest; int m_expiryBars; bool m_oneTrade;
   bool   m_mon,m_tue,m_wed,m_thu,m_fri; datetime m_lastBar;
public:
   void Init()
   {
      BaseInit(InpGS_Symbol, InpGS_Magic, InpGS_Timeframe, "PF_GoldSpring", InpGS_Enable);
      m_long=InpGS_EnableLongs; m_short=InpGS_EnableShorts; m_rr=InpGS_RR;
      m_brkInDir=InpGS_BreakoutInDir; m_reqBeyond=InpGS_RequireCloseBeyond;
      m_cancelRetest=InpGS_CancelOnRetest; m_expiryBars=InpGS_ExpiryBars; m_oneTrade=InpGS_OneTradeAtTime;
      m_mon=InpGS_TradeMon; m_tue=InpGS_TradeTue; m_wed=InpGS_TradeWed; m_thu=InpGS_TradeThu; m_fri=InpGS_TradeFri;
      m_lastBar=(m_sym!="")? iTime(m_sym,m_tf,0):0;
   }
   bool DayAllowed()
   {
      MqlDateTime dt; TimeToStruct(TimeCurrent(),dt);
      switch(dt.day_of_week){ case 1:return m_mon; case 2:return m_tue; case 3:return m_wed;
                              case 4:return m_thu; case 5:return m_fri; default:return false; }
   }
   void Process()
   {
      if(!Active()) return;
      ManagePending();
      datetime t=iTime(m_sym,m_tf,0); if(t==m_lastBar) return; m_lastBar=t;
      if(Bars(m_sym,m_tf)<5) return;
      if(m_long) TryLong();
      if(m_short) TryShort();
   }
   void ManagePending()
   {
      double bid=SymbolInfoDouble(m_sym,SYMBOL_BID), ask=SymbolInfoDouble(m_sym,SYMBOL_ASK);
      for(int i=OrdersTotal()-1;i>=0;i--){ ulong tk=OrderGetTicket(i); if(tk==0)continue;
         if(OrderGetString(ORDER_SYMBOL)!=m_sym||OrderGetInteger(ORDER_MAGIC)!=m_magic)continue;
         ENUM_ORDER_TYPE ot=(ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
         bool bs=(ot==ORDER_TYPE_BUY_STOP), ss=(ot==ORDER_TYPE_SELL_STOP); if(!bs&&!ss)continue;
         if(m_cancelRetest){ double lvl=OrderGetDouble(ORDER_SL); bool re=false;
            if(bs&&lvl>0&&bid<=lvl)re=true; if(ss&&lvl>0&&ask>=lvl)re=true;
            if(re){ m_trade.OrderDelete(tk); continue; } }
         if(m_expiryBars>0){ long secs=PeriodSeconds(m_tf); long el=(long)(TimeCurrent()-(datetime)OrderGetInteger(ORDER_TIME_SETUP));
            if(secs>0 && el>=secs*m_expiryBars) m_trade.OrderDelete(tk); } }
   }
   void TryLong()
   {
      if(m_oneTrade && HasActive()) return; if(!DayAllowed()) return;
      double refLow=iLow(m_sym,m_tf,3);
      double bL=iLow(m_sym,m_tf,2),bO=iOpen(m_sym,m_tf,2),bC=iClose(m_sym,m_tf,2);
      double cH=iHigh(m_sym,m_tf,1),cL=iLow(m_sym,m_tf,1),cO=iOpen(m_sym,m_tf,1),cC=iClose(m_sym,m_tf,1);
      if(!(bL<refLow)) return;
      if(m_brkInDir && !(bC<bO)) return;
      if(m_reqBeyond && !(bC<refLow)) return;
      if(!(cC>cO)) return; if(!(cC>refLow)) return;
      double entry=cH, rangeLow=MathMin(bL,cL), risk=entry-rangeLow; if(risk<=0) return;
      int dg=Digits_(); double sl=NormalizeDouble(rangeLow,dg), tp=NormalizeDouble(entry+m_rr*risk,dg); entry=NormalizeDouble(entry,dg);
      double ask=SymbolInfoDouble(m_sym,SYMBOL_ASK); double minDist=(double)SymbolInfoInteger(m_sym,SYMBOL_TRADE_STOPS_LEVEL)*Point_();
      if(entry<=ask+minDist) return;
      double lots=CalcLots(entry,sl); if(lots<=0) return;
      m_trade.BuyStop(lots,entry,m_sym,sl,tp,ORDER_TIME_GTC,0,m_comment);
   }
   void TryShort()
   {
      if(m_oneTrade && HasActive()) return; if(!DayAllowed()) return;
      double refHigh=iHigh(m_sym,m_tf,3);
      double bH=iHigh(m_sym,m_tf,2),bO=iOpen(m_sym,m_tf,2),bC=iClose(m_sym,m_tf,2);
      double cH=iHigh(m_sym,m_tf,1),cL=iLow(m_sym,m_tf,1),cO=iOpen(m_sym,m_tf,1),cC=iClose(m_sym,m_tf,1);
      if(!(bH>refHigh)) return;
      if(m_brkInDir && !(bC>bO)) return;
      if(m_reqBeyond && !(bC>refHigh)) return;
      if(!(cC<cO)) return; if(!(cC<refHigh)) return;
      double entry=cL, rangeHigh=MathMax(bH,cH), risk=rangeHigh-entry; if(risk<=0) return;
      int dg=Digits_(); double sl=NormalizeDouble(rangeHigh,dg), tp=NormalizeDouble(entry-m_rr*risk,dg); entry=NormalizeDouble(entry,dg);
      double bid=SymbolInfoDouble(m_sym,SYMBOL_BID); double minDist=(double)SymbolInfoInteger(m_sym,SYMBOL_TRADE_STOPS_LEVEL)*Point_();
      if(entry>=bid-minDist) return;
      double lots=CalcLots(entry,sl); if(lots<=0) return;
      m_trade.SellStop(lots,entry,m_sym,sl,tp,ORDER_TIME_GTC,0,m_comment);
   }
};

//==================================================================
//  STRATEGY 4 : ORB (Fabio) - opening-range breakout
//==================================================================
class CFabioORB : public CStrategyBase
{
   int m_orH,m_orM,m_orDur,m_utc,m_cutH,m_cutM,m_hcH,m_hcM;
   ENUM_TIMEFRAMES m_brkTf; int m_beyondPts; ENUM_PF_DIR m_dir;
   bool m_useSpread; int m_maxSpread;
   ENUM_FB_SL m_slMode; ENUM_FB_ORSL m_orSlPlace; int m_slBuf,m_fixedSl; bool m_boBuf; int m_boBufPts;
   ENUM_FB_TP m_tpMode; double m_tpRR; int m_fixedTp;
   double m_maxDailyLoss; int m_maxTrades; bool m_useTrail; int m_trailStart,m_trailStep; bool m_show;
   // state
   int      m_sessYmd, m_orYmd; bool m_rangeComputed, m_blocked;
   double   m_orHigh,m_orLow,m_dayStartEq; datetime m_orStart,m_orEnd,m_lastProcBar; int m_tradesToday;
   string   m_pref;
public:
   void Init()
   {
      BaseInit(InpFB_Symbol, InpFB_Magic, PERIOD_CURRENT, "PF_ORB", InpFB_Enable);
      m_orH=InpFB_OrStartHourGMT; m_orM=InpFB_OrStartMinGMT; m_orDur=InpFB_OrDurationMin; m_utc=InpFB_BrokerUtcOffset;
      m_cutH=InpFB_CutoffHourGMT; m_cutM=InpFB_CutoffMinGMT; m_hcH=InpFB_HardCloseHourGMT; m_hcM=InpFB_HardCloseMinGMT;
      m_brkTf=InpFB_BreakoutTf; m_beyondPts=InpFB_BeyondPts; m_dir=InpFB_DirFilter;
      m_useSpread=InpFB_UseSpreadFilter; m_maxSpread=InpFB_MaxSpreadPts;
      m_slMode=InpFB_SlMode; m_orSlPlace=InpFB_OrSlPlace; m_slBuf=InpFB_SlBufferPts; m_fixedSl=InpFB_FixedSlPts;
      m_boBuf=InpFB_UseBoCandleBuffer; m_boBufPts=InpFB_BoCandleBufferPts;
      m_tpMode=InpFB_TpMode; m_tpRR=InpFB_TpRR; m_fixedTp=InpFB_FixedTpPts;
      m_maxDailyLoss=InpFB_MaxDailyLossPct; m_maxTrades=InpFB_MaxTradesPerDay;
      m_useTrail=InpFB_UseTrailing; m_trailStart=InpFB_TrailStartPts; m_trailStep=InpFB_TrailStepPts; m_show=InpFB_ShowObjects;
      m_pref="PF_ORB_"+(string)m_magic+"_";
      m_sessYmd=0; m_orYmd=0; m_rangeComputed=false; m_blocked=false;
      m_orHigh=0; m_orLow=0; m_orStart=0; m_orEnd=0; m_lastProcBar=0; m_tradesToday=0;
      m_dayStartEq=AccountInfoDouble(ACCOUNT_EQUITY);
   }
   void Deinit(){ ObjectsDeleteAll(0,m_pref); }

   datetime B2G(datetime b){ return (datetime)(b-(long)m_utc*3600); }
   datetime G2B(datetime g){ return (datetime)(g+(long)m_utc*3600); }
   void GMTHM(datetime b,int &h,int &m){ datetime g=B2G(b); h=(int)((g%86400)/3600); m=(int)((g%3600)/60); }
   int DateKey(datetime b){ MqlDateTime dt; TimeToStruct(b,dt); return dt.year*10000+dt.mon*100+dt.day; }
   bool PastCutoff(){ int h,m; GMTHM(TimeCurrent(),h,m); return (h*60+m)>=(m_cutH*60+m_cutM); }
   bool PastHardClose(){ int h,m; GMTHM(TimeCurrent(),h,m); return (h*60+m)>=(m_hcH*60+m_hcM); }
   bool OrWindowComplete(){ int h,m; GMTHM(TimeCurrent(),h,m); return (h*60+m)>=(m_orH*60+m_orM+m_orDur); }

   void Process()
   {
      if(!Active()) return;
      ResetIfNewDay();
      CheckDailyLoss();
      if(PastHardClose() && CountPositions()>0){ CloseMyPositions(); return; }
      if(m_useTrail) Trail();
      if(OrWindowComplete()) ComputeOR();
      if(m_show && m_rangeComputed) DrawOR();
      if(!m_blocked && m_rangeComputed && !PastCutoff())
      { int dir=DetectBreakout(); if(dir!=0) OpenTrade(dir); }
   }
   void ResetIfNewDay()
   {
      int k=DateKey(TimeCurrent());
      if(k!=m_sessYmd){ m_sessYmd=k; m_blocked=false; m_dayStartEq=AccountInfoDouble(ACCOUNT_EQUITY);
         m_rangeComputed=false; m_orYmd=0; m_orHigh=0; m_orLow=0; m_orStart=0; m_orEnd=0; m_tradesToday=0; m_lastProcBar=0; }
   }
   void CheckDailyLoss()
   {
      if(m_dayStartEq<=0) return; double eq=AccountInfoDouble(ACCOUNT_EQUITY);
      double dd=(eq-m_dayStartEq)/m_dayStartEq*100.0;
      if(dd<=-MathAbs(m_maxDailyLoss)) m_blocked=true;
   }
   bool ComputeOR()
   {
      int todayKey=DateKey(TimeCurrent());
      if(m_rangeComputed && m_orYmd==todayKey) return true;
      MqlDateTime g; TimeToStruct(B2G(TimeCurrent()),g);
      MqlDateTime st; st.year=g.year; st.mon=g.mon; st.day=g.day; st.hour=m_orH; st.min=m_orM; st.sec=0; st.day_of_week=0; st.day_of_year=0;
      datetime orStartGMT=StructToTime(st); datetime orEndGMT=orStartGMT+m_orDur*60;
      m_orStart=G2B(orStartGMT); m_orEnd=G2B(orEndGMT);
      double hi=-DBL_MAX,lo=DBL_MAX; bool found=false;
      for(int i=1;i<=5000;i++){ datetime bt=iTime(m_sym,m_brkTf,i); if(bt<=0)break;
         if(bt<m_orStart)break; if(bt>=m_orEnd)continue;
         double h=iHigh(m_sym,m_brkTf,i),l=iLow(m_sym,m_brkTf,i); if(h<=0||l<=0)continue;
         if(h>hi)hi=h; if(l<lo)lo=l; found=true; }
      if(!found) return false;
      int dg=Digits_(); m_orHigh=NormalizeDouble(hi,dg); m_orLow=NormalizeDouble(lo,dg); m_orYmd=todayKey; m_rangeComputed=true;
      return true;
   }
   int DetectBreakout()
   {
      if(!m_rangeComputed||PastCutoff()) return 0;
      double pt=Point_(); if(pt<=0) return 0;
      datetime bt=iTime(m_sym,m_brkTf,1); if(bt<=0) return 0;
      if(bt<=m_lastProcBar) return 0; if(bt<m_orEnd) return 0;
      if(DateKey(bt)!=DateKey(TimeCurrent())) return 0;
      double c=iClose(m_sym,m_brkTf,1); if(c<=0) return 0;
      double eps=(m_beyondPts>0)?(m_beyondPts*pt):0.0;
      bool lo=(c>m_orHigh+eps), sh=(c<m_orLow-eps);
      m_lastProcBar=bt;
      if(lo && !sh) return 1; if(sh && !lo) return -1; return 0;
   }
   bool CalcSlTp(int dir,double entry,double &slOut,double &tpOut,double &slDist)
   {
      slOut=0; tpOut=0; slDist=0; double pt=Point_(); int dg=Digits_(); if(pt<=0) return false;
      if(m_slMode==FB_SL_OR_EDGE){ if(!m_rangeComputed) return false; double buf=m_slBuf*pt;
         if(m_orSlPlace==FB_ORSL_OPPOSITE){ double r=(dir>0)?m_orLow:m_orHigh; slOut=(dir>0)?NormalizeDouble(r-buf,dg):NormalizeDouble(r+buf,dg); }
         else { double mid=(m_orHigh+m_orLow)/2.0; slOut=(dir>0)?NormalizeDouble(mid-buf,dg):NormalizeDouble(mid+buf,dg); } }
      else if(m_slMode==FB_SL_FIXED_PTS){ double d=m_fixedSl*pt; slOut=(dir>0)?NormalizeDouble(entry-d,dg):NormalizeDouble(entry+d,dg); }
      else { double bH=iHigh(m_sym,m_brkTf,1),bL=iLow(m_sym,m_brkTf,1); if(bH<=0||bL<=0) return false;
         double buf=m_boBuf?(m_boBufPts*pt):0.0; slOut=(dir>0)?NormalizeDouble(bL-buf,dg):NormalizeDouble(bH+buf,dg); }
      slDist=MathAbs(entry-slOut); if(slDist<=0) return false;
      if(m_tpMode==FB_TP_NONE) tpOut=0;
      else if(m_tpMode==FB_TP_RISK_REWARD){ double d=slDist*m_tpRR; tpOut=(dir>0)?NormalizeDouble(entry+d,dg):NormalizeDouble(entry-d,dg); }
      else { double d=m_fixedTp*pt; tpOut=(dir>0)?NormalizeDouble(entry+d,dg):NormalizeDouble(entry-d,dg); }
      return true;
   }
   bool DirOk(int dir){ if(m_dir==PF_DIR_LONG) return dir>0; if(m_dir==PF_DIR_SHORT) return dir<0; return true; }
   bool SpreadOk(){ if(!m_useSpread) return true; double sp=(SymbolInfoDouble(m_sym,SYMBOL_ASK)-SymbolInfoDouble(m_sym,SYMBOL_BID))/Point_(); return sp<=m_maxSpread; }
   void OpenTrade(int dir)
   {
      if(CountPositions()>0) return; if(m_blocked) return; if(PastCutoff()||PastHardClose()) return;
      if(m_tradesToday>=m_maxTrades) return; if(!DirOk(dir)) return; if(!SpreadOk()) return; if(!IsMarketOpen()) return;
      double ask=SymbolInfoDouble(m_sym,SYMBOL_ASK), bid=SymbolInfoDouble(m_sym,SYMBOL_BID);
      double entry=(dir>0)?ask:bid; if(entry<=0) return;
      double sl,tp,slDist; if(!CalcSlTp(dir,entry,sl,tp,slDist)) return;
      double minDist=(double)SymbolInfoInteger(m_sym,SYMBOL_TRADE_STOPS_LEVEL)*Point_();
      if(dir>0){ if(sl>0&&(entry-sl)<minDist) return; if(tp>0&&(tp-entry)<minDist) return; }
      else     { if(sl>0&&(sl-entry)<minDist) return; if(tp>0&&(entry-tp)<minDist) return; }
      double lots=CalcLots(entry,sl); if(lots<=0) return;
      bool ok=(dir>0)? m_trade.Buy(lots,m_sym,0.0,sl,tp,m_comment)
                     : m_trade.Sell(lots,m_sym,0.0,sl,tp,m_comment);
      if(!ok) return;
      // re-anchor SL/TP to fill (except breakout-candle absolute level)
      if(m_slMode!=FB_SL_BREAKOUT_CANDLE && PositionSelect(m_sym))
      {
         double fill=PositionGetDouble(POSITION_PRICE_OPEN); int dg=Digits_();
         double nsl=NormalizeDouble((dir>0)?fill-slDist:fill+slDist,dg);
         double tpDist=(m_tpMode==FB_TP_NONE)?0.0:MathAbs(tp-entry);
         double ntp=(tpDist>0)?NormalizeDouble((dir>0)?fill+tpDist:fill-tpDist,dg):0.0;
         m_trade.PositionModify(m_sym,nsl,ntp);
      }
      m_tradesToday++;
   }
   void Trail()
   {
      if(CountPositions()==0) return; double pt=Point_(); int dg=Digits_(); if(pt<=0) return;
      double start=m_trailStart*pt, step=m_trailStep*pt;
      for(int i=PositionsTotal()-1;i>=0;i--){ ulong tk=PositionGetTicket(i); if(tk==0)continue;
         if(PositionGetString(POSITION_SYMBOL)!=m_sym||PositionGetInteger(POSITION_MAGIC)!=m_magic)continue;
         long ty=PositionGetInteger(POSITION_TYPE); double op=PositionGetDouble(POSITION_PRICE_OPEN);
         double curSL=PositionGetDouble(POSITION_SL), curTP=PositionGetDouble(POSITION_TP);
         double bid=SymbolInfoDouble(m_sym,SYMBOL_BID), ask=SymbolInfoDouble(m_sym,SYMBOL_ASK);
         if(ty==POSITION_TYPE_BUY){ if(bid-op>=start){ double nsl=NormalizeDouble(bid-start,dg);
            if(nsl>curSL+pt && nsl-curSL>=step-pt) m_trade.PositionModify(tk,nsl,curTP); } }
         else if(ty==POSITION_TYPE_SELL){ if(op-ask>=start){ double nsl=NormalizeDouble(ask+start,dg);
            if((nsl<curSL-pt||curSL<=0) && (curSL-nsl>=step-pt||curSL<=0)) m_trade.PositionModify(tk,nsl,curTP); } }
      }
   }
   void DrawOR()
   {
      int dg=Digits_(); double hi=NormalizeDouble(m_orHigh,dg), lo=NormalizeDouble(m_orLow,dg);
      string nh=m_pref+"H", nl=m_pref+"L";
      if(ObjectFind(0,nh)<0) ObjectCreate(0,nh,OBJ_HLINE,0,0,hi); else ObjectSetDouble(0,nh,OBJPROP_PRICE,hi);
      if(ObjectFind(0,nl)<0) ObjectCreate(0,nl,OBJ_HLINE,0,0,lo); else ObjectSetDouble(0,nl,OBJPROP_PRICE,lo);
      ObjectSetInteger(0,nh,OBJPROP_COLOR,clrDeepSkyBlue); ObjectSetInteger(0,nl,OBJPROP_COLOR,clrDeepSkyBlue);
      ObjectSetInteger(0,nh,OBJPROP_STYLE,STYLE_DOT); ObjectSetInteger(0,nl,OBJPROP_STYLE,STYLE_DOT);
   }
};

//==================================================================
//  PORTFOLIO ORCHESTRATION
//==================================================================
COutsideBar  g_ob;
CSmashDay    g_sd;
CGoldSpring  g_gs;
CFabioORB    g_fb;
bool         g_busy = false;

int OnInit()
{
   g_ob.Init();
   g_sd.Init();
   g_gs.Init();
   g_fb.Init();

   PrintFormat("Portfolio EA started | Risk=%s | OB:%s SD:%s GS:%s ORB:%s",
      (InpRiskMode==PF_RISK_FIXED_DOLLAR? "Fixed $"+DoubleToString(InpFixedDollar,2)
                                        : DoubleToString(InpRiskPercent,2)+"% equity"),
      (InpOB_Enable? InpOB_Symbol:"off"), (InpSD_Enable? InpSD_Symbol:"off"),
      (InpGS_Enable? InpGS_Symbol:"off"), (InpFB_Enable? InpFB_Symbol:"off"));

   if(InpUseTimer) EventSetTimer(1);
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   g_sd.Deinit();
   g_fb.Deinit();
}

void ProcessAll()
{
   if(g_busy) return;
   g_busy = true;
   g_ob.Process();
   g_sd.Process();
   g_gs.Process();
   g_fb.Process();
   g_busy = false;
}

void OnTick()  { ProcessAll(); }
void OnTimer() { ProcessAll(); }
//+------------------------------------------------------------------+