//+------------------------------------------------------------------+
//|                                                   Portfolio_EA.mq5 |
//|   Multi-strategy portfolio EA (v2.00)                             |
//|                                                                    |
//|   Strategies (each on its own symbol, one chart attachment):      |
//|     1. SmashDay              - Larry Williams breakout + SAR        |
//|     2. GoldSpring Turtle Soup- false-breakout reversal             |
//|     3. ORB (Fabio)           - opening-range breakout              |
//|     4. VWAP Trend Trading    - always-in-market VWAP (+/- bands)   |
//|     5. Mean Reversion Bands  - long-only band fade (BB or VWAP)    |
//|                                                                    |
//|   PORTFOLIO GUARDS (apply to every strategy):                     |
//|     - Max total open lots (blocks new entries over the cap)        |
//|     - Spread guard (blocks entries when spread is too wide)        |
//|     - Daily drawdown: start-of-day AND intraday(trailing), $ + %,  |
//|       flatten everything and lock until next day when breached.    |
//|     - On-chart dashboard.                                          |
//|                                                                    |
//|   SmashDay/GoldSpring/Fabio use the SHARED risk sizer.            |
//|   VWAP and MeanReversion use FIXED lots (their exits are dynamic). |
//|   Backtest single strategies individually; the tester is single-  |
//|   symbol. Run the portfolio live/demo on one chart.               |
//+------------------------------------------------------------------+
#property copyright "Built for Elyse"
#property version   "2.00"
#property strict

#include <Trade/Trade.mqh>

//==================================================================
//  ENUMS
//==================================================================
enum ENUM_PF_RISK { PF_RISK_FIXED_DOLLAR=0, PF_RISK_PERCENT_EQUITY=1 };
enum ENUM_PF_DIR  { PF_DIR_BOTH=0, PF_DIR_LONG=1, PF_DIR_SHORT=2 };
enum ENUM_FB_SL   { FB_SL_OR_EDGE=0, FB_SL_FIXED_PTS=1, FB_SL_BREAKOUT_CANDLE=2 };
enum ENUM_FB_ORSL { FB_ORSL_OPPOSITE=0, FB_ORSL_MID=1 };
enum ENUM_FB_TP   { FB_TP_NONE=0, FB_TP_RISK_REWARD=1, FB_TP_FIXED_PTS=2 };
enum ENUM_MR_MODE { MR_BB=0, MR_VWAP=1 };

struct SDPos { ulong ticket; bool isLong; double entry; double riskDist; bool be; };

//==================================================================
//  INPUTS
//==================================================================
input group "============  SHARED RISK (SmashDay/GoldSpring/Fabio)  ============"
input ENUM_PF_RISK InpRiskMode      = PF_RISK_PERCENT_EQUITY; // Risk mode
input double       InpFixedDollar   = 1000.0;                 // Fixed $ risk per trade
input double       InpRiskPercent   = 1.0;                    // Risk % of equity per trade

input group "============  PROP GUARDS  ============"
input double InpMaxTotalLots      = 0.0;   // Max total open lots (0 = off) - blocks new entries over cap
input int    InpGuardMaxSpreadPts = 0;     // Block entries if spread over this (points, 0 = off)

input group "============  DAILY DRAWDOWN  ============"
input bool   InpUseDD_StartDay = false;    // Limit loss from START-OF-DAY equity
input double InpDD_StartMoney   = 0.0;      //    max loss $  (0 = off)
input double InpDD_StartPct     = 0.0;      //    max loss %  (0 = off)
input bool   InpUseDD_Intraday = false;    // Limit loss from the DAY'S PEAK equity (trailing)
input double InpDD_IntraMoney   = 0.0;      //    max loss $  (0 = off)
input double InpDD_IntraPct     = 0.0;      //    max loss %  (0 = off)

input group "============  DASHBOARD  ============"
input bool             InpShowDash   = true;              // Show dashboard
input ENUM_BASE_CORNER InpDashCorner = CORNER_LEFT_UPPER; // Corner
input int              InpDashX      = 12;                // X offset (px)
input int              InpDashY      = 22;                // Y offset (px)

input group "------------  1) SMASHDAY (breakout)  ------------"
input bool            InpSD_Enable        = true;
input string          InpSD_Symbol        = "EURUSD";
input ENUM_TIMEFRAMES InpSD_Timeframe     = PERIOD_H4;
input double          InpSD_Reward        = 2.0;
input bool            InpSD_UseStopReverse= true;
input ENUM_PF_DIR     InpSD_TradeDir      = PF_DIR_BOTH;
input bool            InpSD_UseBreakeven  = false;
input double          InpSD_BEActivateRR  = 0.5;
input double          InpSD_BELockRR      = 0.25;
input bool            InpSD_UseATRTrail   = false;
input int             InpSD_ATRPeriod     = 4;
input int             InpSD_HHVPeriod     = 14;
input double          InpSD_ATRMult       = 2.5;
input bool            InpSD_DisableTPWithATR = false;
input int             InpSD_MaxSpreadPts  = 30;
input long            InpSD_Magic         = 20240626;

input group "------------  2) GOLDSPRING (turtle soup)  ------------"
input bool            InpGS_Enable        = true;
input string          InpGS_Symbol        = "XAUUSD";
input ENUM_TIMEFRAMES InpGS_Timeframe     = PERIOD_H4;
input bool            InpGS_EnableLongs   = true;
input bool            InpGS_EnableShorts  = true;
input double          InpGS_RR            = 1.0;
input bool            InpGS_BreakoutInDir = false;
input bool            InpGS_RequireCloseBeyond = false;
input bool            InpGS_CancelOnRetest= true;
input int             InpGS_ExpiryBars    = 0;
input bool            InpGS_OneTradeAtTime= false;
input bool            InpGS_TradeMon      = true;
input bool            InpGS_TradeTue      = true;
input bool            InpGS_TradeWed      = true;
input bool            InpGS_TradeThu      = true;
input bool            InpGS_TradeFri      = true;
input long            InpGS_Magic         = 990011;

input group "------------  3) ORB / FABIO (opening range)  ------------"
input bool            InpFB_Enable        = true;
input string          InpFB_Symbol        = "EURUSD";
input int             InpFB_OrStartHourGMT   = 16;
input int             InpFB_OrStartMinGMT    = 30;
input int             InpFB_OrDurationMin    = 30;
input int             InpFB_BrokerUtcOffset  = 2;   // *** set to YOUR broker offset ***
input int             InpFB_CutoffHourGMT    = 18;
input int             InpFB_CutoffMinGMT     = 0;
input int             InpFB_HardCloseHourGMT = 22;
input int             InpFB_HardCloseMinGMT  = 55;
input ENUM_TIMEFRAMES InpFB_BreakoutTf       = PERIOD_M15;
input int             InpFB_BeyondPts        = 200;
input ENUM_PF_DIR     InpFB_DirFilter        = PF_DIR_BOTH;
input bool            InpFB_UseSpreadFilter  = false;
input int             InpFB_MaxSpreadPts     = 50;
input ENUM_FB_SL      InpFB_SlMode           = FB_SL_OR_EDGE;
input ENUM_FB_ORSL    InpFB_OrSlPlace        = FB_ORSL_OPPOSITE;
input int             InpFB_SlBufferPts      = 10;
input int             InpFB_FixedSlPts       = 500;
input bool            InpFB_UseBoCandleBuffer= true;
input int             InpFB_BoCandleBufferPts= 20;
input ENUM_FB_TP      InpFB_TpMode           = FB_TP_RISK_REWARD;
input double          InpFB_TpRR             = 0.8;
input int             InpFB_FixedTpPts       = 5000;
input double          InpFB_MaxDailyLossPct  = 4.0;
input int             InpFB_MaxTradesPerDay  = 1;
input bool            InpFB_UseTrailing      = false;
input int             InpFB_TrailStartPts    = 4000;
input int             InpFB_TrailStepPts     = 1000;
input bool            InpFB_ShowObjects      = true;
input long            InpFB_Magic            = 29042802;

input group "------------  4) VWAP TREND TRADING  ------------"
input bool            InpVW_Enable    = true;
input string          InpVW_Symbol    = "NAS100";
input ENUM_TIMEFRAMES InpVW_Timeframe = PERIOD_M5;
input int             InpVW_StartHour = 16;      // 16:30 server = 09:30 NY on Vantage
input int             InpVW_StartMin  = 30;
input int             InpVW_SessionMin= 390;     // 6.5h RTH
input ENUM_PF_DIR     InpVW_Dir       = PF_DIR_BOTH;
input bool            InpVW_UseBands  = false;   // require close beyond VWAP +/- k*sigma
input double          InpVW_BandMult  = 1.5;
input bool            InpVW_UseNoTrade= true;    // block entries midday
input int             InpVW_NtStartH  = 19;      // 19:00 server = 12:00 NY
input int             InpVW_NtStartM  = 0;
input int             InpVW_NtEndH    = 22;      // 22:00 server = 15:00 NY
input int             InpVW_NtEndM    = 0;
input double          InpVW_FixedLots = 1.0;
input int             InpVW_MaxSpreadPts = 0;
input int             InpVW_EmergencySLPts = 0;  // optional protective SL (0 = off)
input bool            InpVW_UseDailyTP= false;
input double          InpVW_DailyTPMoney = 500.0;
input bool            InpVW_UseDailySL= false;
input double          InpVW_DailySLMoney = 500.0;
input bool            InpVW_UseRealVol= false;
input bool            InpVW_Draw      = true;
input color           InpVW_VwapColor = clrOrange;
input color           InpVW_BandColor = clrGray;
input long            InpVW_Magic     = 880077;

input group "------------  5) MEAN REVERSION BANDS (long only)  ------------"
input bool            InpMR_Enable    = true;
input string          InpMR_Symbol    = "NAS100";
input ENUM_TIMEFRAMES InpMR_Timeframe = PERIOD_H4;
input ENUM_MR_MODE    InpMR_Mode      = MR_BB;    // BB or rolling VWAP bands
input int             InpMR_BBPeriod  = 20;
input double          InpMR_BBDev     = 2.0;
input int             InpMR_VwapPeriod= 20;
input double          InpMR_VwapDev   = 2.0;
input bool            InpMR_UseRealVol= false;
input double          InpMR_FixedLots = 1.0;
input int             InpMR_StopLossPts = 0;      // optional protective SL (0 = off)
input bool            InpMR_Draw      = true;
input color           InpMR_MidColor  = clrDodgerBlue;
input color           InpMR_BandColor = clrGray;
input long            InpMR_Magic     = 660099;

input group "============  GENERAL  ============"
input int   InpSlippagePts = 30;      // Max deviation (points)
input bool  InpUseTimer    = true;    // Drive all symbols via 1s timer (recommended)

//==================================================================
//  PORTFOLIO-WIDE STATE + GUARDS
//==================================================================
double   g_dayStartEquity = 0.0;
double   g_dayStartBalance= 0.0;
double   g_dayPeakEquity  = 0.0;
int      g_dayStamp       = 0;
bool     g_ddLocked       = false;
string   g_ddReason       = "";
bool     g_busy           = false;

double PF_RiskMoney()
{
   if(InpRiskMode == PF_RISK_FIXED_DOLLAR) return InpFixedDollar;
   return AccountInfoDouble(ACCOUNT_EQUITY) * InpRiskPercent / 100.0;
}
double PF_TotalOpenLots()
{
   double v = 0.0;
   for(int i = PositionsTotal()-1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      v += PositionGetDouble(POSITION_VOLUME);
   }
   return v;
}
bool PF_SpreadOK(string sym)
{
   if(InpGuardMaxSpreadPts <= 0) return true;
   return ((double)SymbolInfoInteger(sym, SYMBOL_SPREAD) <= InpGuardMaxSpreadPts);
}
bool PF_LotOK(double lots)
{
   if(InpMaxTotalLots <= 0) return true;
   return (PF_TotalOpenLots() + lots <= InpMaxTotalLots + 1e-8);
}
bool PF_CanEnter(string sym, double lots)
{
   if(g_ddLocked) return false;
   if(!PF_SpreadOK(sym)) return false;
   if(!PF_LotOK(lots))  return false;
   return true;
}
void PF_Seg(string name, datetime t1, double p1, datetime t2, double p2, color clr, int width, int style)
{
   if(ObjectFind(0, name) >= 0) return;
   ObjectCreate(0, name, OBJ_TREND, 0, t1, p1, t2, p2);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, width);
   ObjectSetInteger(0, name, OBJPROP_STYLE, style);
   ObjectSetInteger(0, name, OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_BACK, false);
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
   string          m_name;
   bool            m_enabled;
   CTrade          m_trade;
public:
   void BaseInit(string sym, long magic, ENUM_TIMEFRAMES tf, string comment, string name, bool enabled)
   {
      m_sym=sym; m_magic=magic; m_tf=tf; m_comment=comment; m_name=name; m_enabled=enabled;
      m_trade.SetExpertMagicNumber((ulong)magic);
      m_trade.SetDeviationInPoints(InpSlippagePts);
      if(m_sym != "") { SymbolSelect(m_sym, true); m_trade.SetTypeFillingBySymbol(m_sym); }
   }
   bool   Active()    { return (m_enabled && m_sym != ""); }
   bool   IsEnabled() { return m_enabled; }
   string Name()      { return m_name; }
   string Sym()       { return m_sym; }

   double Pip()
   {
      int d=(int)SymbolInfoInteger(m_sym,SYMBOL_DIGITS);
      double pt=SymbolInfoDouble(m_sym,SYMBOL_POINT);
      return (d==3||d==5)? pt*10.0 : pt;
   }
   double Point_() { return SymbolInfoDouble(m_sym, SYMBOL_POINT); }
   int    Digits_(){ return (int)SymbolInfoInteger(m_sym, SYMBOL_DIGITS); }

   double NormLot(double lots)
   {
      double mn=SymbolInfoDouble(m_sym,SYMBOL_VOLUME_MIN);
      double mx=SymbolInfoDouble(m_sym,SYMBOL_VOLUME_MAX);
      double st=SymbolInfoDouble(m_sym,SYMBOL_VOLUME_STEP);
      if(st<=0) st=0.01;
      lots=MathFloor(lots/st)*st;
      return MathMin(MathMax(lots,mn),mx);
   }
   double CalcLots(double entry, double sl)
   {
      double slDist=MathAbs(entry-sl);
      double riskMoney=PF_RiskMoney();
      if(slDist<=0||riskMoney<=0) return 0;
      double tickVal=SymbolInfoDouble(m_sym,SYMBOL_TRADE_TICK_VALUE);
      double tickSize=SymbolInfoDouble(m_sym,SYMBOL_TRADE_TICK_SIZE);
      if(tickVal<=0||tickSize<=0) return 0;
      double moneyPerLot=(slDist/tickSize)*tickVal;
      if(moneyPerLot<=0) return 0;
      return NormLot(riskMoney/moneyPerLot);
   }
   bool EntryAllowed(double lots){ return PF_CanEnter(m_sym, lots); }

   bool IsMarketOpen()
   {
      if((ENUM_SYMBOL_TRADE_MODE)SymbolInfoInteger(m_sym,SYMBOL_TRADE_MODE)==SYMBOL_TRADE_MODE_DISABLED) return false;
      datetime now=TimeCurrent(); MqlDateTime dt; TimeToStruct(now,dt);
      ENUM_DAY_OF_WEEK dow=(ENUM_DAY_OF_WEEK)dt.day_of_week;
      int tod=dt.hour*3600+dt.min*60+dt.sec;
      datetime f,t;
      for(uint s=0; SymbolInfoSessionTrade(m_sym,dow,s,f,t); s++)
         if(tod>=(int)f && tod<(int)t) return true;
      return false;
   }
   int CountPositions()
   {
      int n=0;
      for(int i=PositionsTotal()-1;i>=0;i--){ ulong tk=PositionGetTicket(i); if(tk==0)continue;
         if(PositionGetString(POSITION_SYMBOL)==m_sym && PositionGetInteger(POSITION_MAGIC)==m_magic) n++; }
      return n;
   }
   int CountPending()
   {
      int n=0;
      for(int i=OrdersTotal()-1;i>=0;i--){ ulong tk=OrderGetTicket(i); if(tk==0)continue;
         if(OrderGetString(ORDER_SYMBOL)==m_sym && OrderGetInteger(ORDER_MAGIC)==m_magic) n++; }
      return n;
   }
   bool HasActive(){ return (CountPositions()>0 || CountPending()>0); }
   int PosDir()
   {
      for(int i=PositionsTotal()-1;i>=0;i--){ ulong tk=PositionGetTicket(i); if(tk==0)continue;
         if(PositionGetString(POSITION_SYMBOL)==m_sym && PositionGetInteger(POSITION_MAGIC)==m_magic)
            return (PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY)?+1:-1; }
      return 0;
   }
   double OpenPL()
   {
      double p=0.0;
      for(int i=PositionsTotal()-1;i>=0;i--){ ulong tk=PositionGetTicket(i); if(tk==0)continue;
         if(PositionGetString(POSITION_SYMBOL)==m_sym && PositionGetInteger(POSITION_MAGIC)==m_magic)
            p+=PositionGetDouble(POSITION_PROFIT)+PositionGetDouble(POSITION_SWAP); }
      return p;
   }
   double OpenVol()
   {
      double v=0.0;
      for(int i=PositionsTotal()-1;i>=0;i--){ ulong tk=PositionGetTicket(i); if(tk==0)continue;
         if(PositionGetString(POSITION_SYMBOL)==m_sym && PositionGetInteger(POSITION_MAGIC)==m_magic)
            v+=PositionGetDouble(POSITION_VOLUME); }
      return v;
   }
   void DeleteMyPendings()
   {
      for(int i=OrdersTotal()-1;i>=0;i--){ ulong tk=OrderGetTicket(i); if(tk==0)continue;
         if(OrderGetString(ORDER_SYMBOL)==m_sym && OrderGetInteger(ORDER_MAGIC)==m_magic) m_trade.OrderDelete(tk); }
   }
   void CloseMyPositions()
   {
      for(int i=PositionsTotal()-1;i>=0;i--){ ulong tk=PositionGetTicket(i); if(tk==0)continue;
         if(PositionGetString(POSITION_SYMBOL)==m_sym && PositionGetInteger(POSITION_MAGIC)==m_magic) m_trade.PositionClose(tk); }
   }
   void Flatten(){ DeleteMyPendings(); CloseMyPositions(); }
};

//==================================================================
//  STRATEGY 1 : SMASHDAY (breakout + SAR + BE + ATR trail)
//==================================================================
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
      BaseInit(InpSD_Symbol, InpSD_Magic, InpSD_Timeframe, "PF_SmashDay", "SmashDay", InpSD_Enable);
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
      if(!EntryAllowed(m_sVol)) return;                       // GLOBAL GUARD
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
//  STRATEGY 2 : GOLDSPRING TURTLE SOUP
//==================================================================
class CGoldSpring : public CStrategyBase
{
   bool   m_long,m_short; double m_rr; bool m_brkInDir,m_reqBeyond;
   bool   m_cancelRetest; int m_expiryBars; bool m_oneTrade;
   bool   m_mon,m_tue,m_wed,m_thu,m_fri; datetime m_lastBar;
public:
   void Init()
   {
      BaseInit(InpGS_Symbol, InpGS_Magic, InpGS_Timeframe, "PF_GoldSpring", "GoldSpring", InpGS_Enable);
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
      if(!EntryAllowed(lots)) return;                          // GLOBAL GUARD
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
      if(!EntryAllowed(lots)) return;                          // GLOBAL GUARD
      m_trade.SellStop(lots,entry,m_sym,sl,tp,ORDER_TIME_GTC,0,m_comment);
   }
};

//==================================================================
//  STRATEGY 3 : ORB (Fabio) - opening-range breakout
//==================================================================
class CFabioORB : public CStrategyBase
{
   int m_orH,m_orM,m_orDur,m_utc,m_cutH,m_cutM,m_hcH,m_hcM;
   ENUM_TIMEFRAMES m_brkTf; int m_beyondPts; ENUM_PF_DIR m_dir;
   bool m_useSpread; int m_maxSpread;
   ENUM_FB_SL m_slMode; ENUM_FB_ORSL m_orSlPlace; int m_slBuf,m_fixedSl; bool m_boBuf; int m_boBufPts;
   ENUM_FB_TP m_tpMode; double m_tpRR; int m_fixedTp;
   double m_maxDailyLoss; int m_maxTrades; bool m_useTrail; int m_trailStart,m_trailStep; bool m_show;
   int      m_sessYmd, m_orYmd; bool m_rangeComputed, m_blocked;
   double   m_orHigh,m_orLow,m_dayStartEq; datetime m_orStart,m_orEnd,m_lastProcBar; int m_tradesToday;
   string   m_pref;
public:
   void Init()
   {
      BaseInit(InpFB_Symbol, InpFB_Magic, PERIOD_CURRENT, "PF_ORB", "ORB/Fabio", InpFB_Enable);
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
      if(!EntryAllowed(lots)) return;                          // GLOBAL GUARD
      bool ok=(dir>0)? m_trade.Buy(lots,m_sym,0.0,sl,tp,m_comment)
                     : m_trade.Sell(lots,m_sym,0.0,sl,tp,m_comment);
      if(!ok) return;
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
//  STRATEGY 4 : VWAP TREND TRADING (always-in-market, +/- bands)
//==================================================================
class CVwapTT : public CStrategyBase
{
   int m_startH,m_startM,m_sessMin; ENUM_PF_DIR m_dir;
   bool m_useBands; double m_bandMult;
   bool m_useNoTrade; int m_ntSH,m_ntSM,m_ntEH,m_ntEM;
   double m_lots; int m_maxSpread,m_emSL;
   bool m_useDTP; double m_dtpMoney; bool m_useDSL; double m_dslMoney;
   bool m_useRealVol,m_draw; color m_vwapClr,m_bandClr;
   datetime m_lastBar,m_anchor; bool m_havePrev; datetime m_prevTime; double m_prevVwap,m_prevUp,m_prevLo;
   bool m_dayLocked; int m_trkDir; double m_trkEntry,m_trkPeakPts,m_trkPeakProfit;
   string m_op;
public:
   void Init()
   {
      BaseInit(InpVW_Symbol, InpVW_Magic, InpVW_Timeframe, "PF_VWAP", "VWAP TT", InpVW_Enable);
      m_startH=InpVW_StartHour; m_startM=InpVW_StartMin; m_sessMin=InpVW_SessionMin; m_dir=InpVW_Dir;
      m_useBands=InpVW_UseBands; m_bandMult=InpVW_BandMult;
      m_useNoTrade=InpVW_UseNoTrade; m_ntSH=InpVW_NtStartH; m_ntSM=InpVW_NtStartM; m_ntEH=InpVW_NtEndH; m_ntEM=InpVW_NtEndM;
      m_lots=InpVW_FixedLots; m_maxSpread=InpVW_MaxSpreadPts; m_emSL=InpVW_EmergencySLPts;
      m_useDTP=InpVW_UseDailyTP; m_dtpMoney=InpVW_DailyTPMoney; m_useDSL=InpVW_UseDailySL; m_dslMoney=InpVW_DailySLMoney;
      m_useRealVol=InpVW_UseRealVol; m_draw=InpVW_Draw; m_vwapClr=InpVW_VwapColor; m_bandClr=InpVW_BandColor;
      m_lastBar=0; m_anchor=0; m_havePrev=false; m_prevTime=0; m_prevVwap=0; m_prevUp=0; m_prevLo=0;
      m_dayLocked=false; m_trkDir=0; m_trkEntry=0; m_trkPeakPts=0; m_trkPeakProfit=0;
      m_op="VW"+(string)m_magic+"_";
   }
   void Deinit(){ ObjectsDeleteAll(0,m_op); }

   datetime SessionStart(datetime now){ MqlDateTime dt; TimeToStruct(now,dt); dt.hour=m_startH; dt.min=m_startM; dt.sec=0; return StructToTime(dt); }
   bool InNoTrade(datetime now)
   {
      if(!m_useNoTrade) return false;
      MqlDateTime dt; TimeToStruct(now,dt); int tod=dt.hour*60+dt.min;
      int s=m_ntSH*60+m_ntSM, e=m_ntEH*60+m_ntEM;
      if(s==e) return false;
      if(s<e) return (tod>=s && tod<e);
      return (tod>=s || tod<e);
   }
   double DailyProfit()
   {
      double r=0.0;
      if(HistorySelect(m_anchor, TimeCurrent()+1))
      {
         int d=HistoryDealsTotal();
         for(int i=0;i<d;i++){ ulong tk=HistoryDealGetTicket(i); if(tk==0)continue;
            if(HistoryDealGetInteger(tk,DEAL_MAGIC)!=m_magic) continue;
            if(HistoryDealGetString(tk,DEAL_SYMBOL)!=m_sym) continue;
            r+=HistoryDealGetDouble(tk,DEAL_PROFIT)+HistoryDealGetDouble(tk,DEAL_SWAP)+HistoryDealGetDouble(tk,DEAL_COMMISSION); }
      }
      return r + OpenPL();
   }
   bool VWAPAndSigma(double &vwap,double &sigma)
   {
      vwap=0; sigma=0;
      int ss=iBarShift(m_sym,m_tf,m_anchor,false); if(ss<1) return false;
      double svw=0,sv=0,sv2=0;
      for(int i=ss;i>=1;i--){ double h=iHigh(m_sym,m_tf,i),l=iLow(m_sym,m_tf,i),c=iClose(m_sym,m_tf,i);
         double v=m_useRealVol?(double)iRealVolume(m_sym,m_tf,i):(double)iVolume(m_sym,m_tf,i); if(v<=0)v=1;
         double tp=(h+l+c)/3.0; svw+=tp*v; sv+=v; sv2+=tp*tp*v; }
      if(sv<=0) return false;
      vwap=svw/sv; double var=sv2/sv-vwap*vwap; sigma=(var>0)?MathSqrt(var):0; return true;
   }
   void UpdatePeak()
   {
      if(m_trkDir==0) return;
      double pr=OpenPL(); if(pr>m_trkPeakProfit) m_trkPeakProfit=pr;
      double px=(m_trkDir>0)?SymbolInfoDouble(m_sym,SYMBOL_BID):SymbolInfoDouble(m_sym,SYMBOL_ASK);
      double fp=(m_trkDir>0)?(px-m_trkEntry)/Point_():(m_trkEntry-px)/Point_(); if(fp>m_trkPeakPts) m_trkPeakPts=fp;
   }
   void Process()
   {
      if(!Active()) return;
      datetime now=TimeCurrent();
      datetime sStart=SessionStart(now), sEnd=sStart+(datetime)m_sessMin*60;
      bool inSession=(now>=sStart && now<sEnd);
      if(sStart!=m_anchor){ m_anchor=sStart; m_havePrev=false; m_dayLocked=false; }
      if(m_trkDir!=0 && CountPositions()==0) DoClose("SL/ext");
      if(!inSession){ if(CountPositions()>0) DoClose("session end"); return; }
      if(CountPositions()>0) UpdatePeak();
      bool tradable=!InNoTrade(now);
      if((m_useDTP||m_useDSL) && !m_dayLocked)
      {
         double dp=DailyProfit();
         if(m_useDSL && dp<=-MathAbs(m_dslMoney)){ m_dayLocked=true; if(CountPositions()>0) DoClose("daily SL"); }
         else if(tradable && m_useDTP && dp>=m_dtpMoney){ m_dayLocked=true; if(CountPositions()>0) DoClose("daily TP"); }
      }
      datetime cur=iTime(m_sym,m_tf,0); if(cur==m_lastBar) return; m_lastBar=cur;
      double vwap,sigma; if(!VWAPAndSigma(vwap,sigma)) return;
      double up=vwap+m_bandMult*sigma, lo=vwap-m_bandMult*sigma;
      if(m_draw) DrawVWAP(vwap,up,lo);
      if(m_dayLocked) return;
      double c1=iClose(m_sym,m_tf,1);
      int desired;
      if(m_useBands){ if(c1>up)desired=1; else if(c1<lo)desired=-1; else desired=0; }
      else { if(c1==vwap) return; desired=(c1>vwap)?1:-1; }
      if(desired>0 && m_dir==PF_DIR_SHORT) desired=0;
      if(desired<0 && m_dir==PF_DIR_LONG) desired=0;
      SetPosition(desired);
   }
   void SetPosition(int desired)
   {
      int cur=PosDir();
      if(cur==desired) return;
      if(cur!=0) DoClose(desired==0?"exit":"VWAP flip");
      if(desired!=0) OpenPos(desired);
   }
   void OpenPos(int dir)
   {
      if(!IsMarketOpen()) return;
      if(InNoTrade(TimeCurrent())) return;
      double lots=NormLot(m_lots); if(lots<=0) return;
      if(!EntryAllowed(lots)) return;                          // GLOBAL GUARD
      double ask=SymbolInfoDouble(m_sym,SYMBOL_ASK), bid=SymbolInfoDouble(m_sym,SYMBOL_BID);
      if(m_maxSpread>0 && (ask-bid)/Point_()>m_maxSpread) return;
      double sl=0; if(m_emSL>0){ double d=m_emSL*Point_(); sl=(dir>0)?bid-d:ask+d; sl=NormalizeDouble(sl,Digits_()); }
      bool ok=(dir>0)?m_trade.Buy(lots,m_sym,0.0,sl,0.0,m_comment):m_trade.Sell(lots,m_sym,0.0,sl,0.0,m_comment);
      if(!ok) return;
      m_trkEntry=m_trade.ResultPrice(); if(m_trkEntry<=0) m_trkEntry=(dir>0)?ask:bid;
      m_trkDir=dir; m_trkPeakPts=0; m_trkPeakProfit=0;
   }
   void DoClose(string reason)
   {
      if(m_trkDir!=0){ double ex=OpenPL();
         PrintFormat("VWAP[%s] close [%s] dir=%d peak$=%.2f exit$=%.2f givenBack$=%.2f",
                     m_sym, reason, m_trkDir, m_trkPeakProfit, ex, m_trkPeakProfit-ex); }
      CloseMyPositions(); m_trkDir=0; m_trkPeakPts=0; m_trkPeakProfit=0;
   }
   void DrawVWAP(double vwap,double up,double lo)
   {
      datetime t1=iTime(m_sym,m_tf,1);
      if(m_havePrev)
      {
         string k=(string)(long)t1;
         PF_Seg(m_op+"v"+k, m_prevTime, m_prevVwap, t1, vwap, m_vwapClr, 2, STYLE_SOLID);
         if(m_useBands)
         {
            PF_Seg(m_op+"u"+k, m_prevTime, m_prevUp, t1, up, m_bandClr, 1, STYLE_DOT);
            PF_Seg(m_op+"l"+k, m_prevTime, m_prevLo, t1, lo, m_bandClr, 1, STYLE_DOT);
         }
      }
      m_prevTime=t1; m_prevVwap=vwap; m_prevUp=up; m_prevLo=lo; m_havePrev=true;
   }
};

//==================================================================
//  STRATEGY 5 : MEAN REVERSION BANDS (long only)
//==================================================================
class CMeanRev : public CStrategyBase
{
   ENUM_MR_MODE m_mode; int m_bbP; double m_bbDev; int m_vwP; double m_vwDev; bool m_realVol;
   double m_lots; int m_slPts; bool m_draw; color m_midClr,m_bandClr;
   int m_bb; datetime m_lastBar; bool m_havePrev; datetime m_prevTime; double m_prevMid,m_prevUp,m_prevLo;
   double m_entry,m_peakProfit; string m_op;
public:
   void Init()
   {
      BaseInit(InpMR_Symbol, InpMR_Magic, InpMR_Timeframe, "PF_MR", "MeanRev", InpMR_Enable);
      m_mode=InpMR_Mode; m_bbP=InpMR_BBPeriod; m_bbDev=InpMR_BBDev; m_vwP=InpMR_VwapPeriod; m_vwDev=InpMR_VwapDev; m_realVol=InpMR_UseRealVol;
      m_lots=InpMR_FixedLots; m_slPts=InpMR_StopLossPts; m_draw=InpMR_Draw; m_midClr=InpMR_MidColor; m_bandClr=InpMR_BandColor;
      m_bb=INVALID_HANDLE; m_lastBar=0; m_havePrev=false; m_prevTime=0; m_prevMid=0; m_prevUp=0; m_prevLo=0;
      m_entry=0; m_peakProfit=0; m_op="MR"+(string)m_magic+"_";
      if(m_enabled && m_mode==MR_BB && m_sym!="") m_bb=iBands(m_sym,m_tf,m_bbP,0,m_bbDev,PRICE_CLOSE);
   }
   void Deinit(){ if(m_bb!=INVALID_HANDLE) IndicatorRelease(m_bb); ObjectsDeleteAll(0,m_op); }

   bool GetBands(int shift,double &mid,double &up,double &lo)
   {
      if(m_mode==MR_BB)
      {
         double m[1],u[1],l[1];
         if(CopyBuffer(m_bb,0,shift,1,m)<1) return false;
         if(CopyBuffer(m_bb,1,shift,1,u)<1) return false;
         if(CopyBuffer(m_bb,2,shift,1,l)<1) return false;
         mid=m[0]; up=u[0]; lo=l[0]; return true;
      }
      double svw=0,sv=0,sv2=0;
      for(int i=shift;i<shift+m_vwP;i++){ double h=iHigh(m_sym,m_tf,i),l=iLow(m_sym,m_tf,i),c=iClose(m_sym,m_tf,i);
         if(h<=0||l<=0) return false;
         double v=m_realVol?(double)iRealVolume(m_sym,m_tf,i):(double)iVolume(m_sym,m_tf,i); if(v<=0)v=1;
         double tp=(h+l+c)/3.0; svw+=tp*v; sv+=v; sv2+=tp*tp*v; }
      if(sv<=0) return false;
      mid=svw/sv; double var=sv2/sv-mid*mid; double sd=(var>0)?MathSqrt(var):0;
      up=mid+m_vwDev*sd; lo=mid-m_vwDev*sd; return true;
   }
   void Process()
   {
      if(!Active()) return;
      if(CountPositions()>0)
      {
         double pr=OpenPL(); if(pr>m_peakProfit) m_peakProfit=pr;
         double mid,up,lo;
         if(GetBands(1,mid,up,lo)){ double bid=SymbolInfoDouble(m_sym,SYMBOL_BID); if(bid>=up){ DoClose("upper band"); return; } }
         if(m_slPts>0){ double bid=SymbolInfoDouble(m_sym,SYMBOL_BID);
            if(m_entry>0 && (m_entry-bid)>=m_slPts*Point_()){ DoClose("stop"); return; } }
      }
      datetime cur=iTime(m_sym,m_tf,0); if(cur==m_lastBar) return; m_lastBar=cur;
      double mid,up,lo; if(!GetBands(1,mid,up,lo)) return;
      if(m_draw) DrawBands(mid,up,lo);
      if(CountPositions()>0) return;
      double c1=iClose(m_sym,m_tf,1);
      if(c1<lo) OpenLong();
   }
   void OpenLong()
   {
      if(!IsMarketOpen()) return;
      double lots=NormLot(m_lots); if(lots<=0) return;
      if(!EntryAllowed(lots)) return;                          // GLOBAL GUARD
      double sl=0; if(m_slPts>0) sl=NormalizeDouble(SymbolInfoDouble(m_sym,SYMBOL_BID)-m_slPts*Point_(),Digits_());
      if(!m_trade.Buy(lots,m_sym,0.0,sl,0.0,m_comment)) return;
      m_entry=m_trade.ResultPrice(); if(m_entry<=0) m_entry=SymbolInfoDouble(m_sym,SYMBOL_ASK);
      m_peakProfit=0;
   }
   void DoClose(string reason)
   {
      double ex=OpenPL(); double bid=SymbolInfoDouble(m_sym,SYMBOL_BID);
      CloseMyPositions();
      PrintFormat("MR[%s] close [%s] entry=%.2f exit=%.2f profit$=%.2f peak$=%.2f", m_sym, reason, m_entry, bid, ex, m_peakProfit);
      m_entry=0; m_peakProfit=0;
   }
   void DrawBands(double mid,double up,double lo)
   {
      datetime t1=iTime(m_sym,m_tf,1);
      if(m_havePrev)
      {
         string k=(string)(long)t1;
         PF_Seg(m_op+"m"+k, m_prevTime, m_prevMid, t1, mid, m_midClr, 2, STYLE_SOLID);
         PF_Seg(m_op+"u"+k, m_prevTime, m_prevUp,  t1, up,  m_bandClr,1, STYLE_DOT);
         PF_Seg(m_op+"l"+k, m_prevTime, m_prevLo,  t1, lo,  m_bandClr,1, STYLE_DOT);
      }
      m_prevTime=t1; m_prevMid=mid; m_prevUp=up; m_prevLo=lo; m_havePrev=true;
   }
};

//==================================================================
//  INSTANCES
//==================================================================
CSmashDay   g_sd;
CGoldSpring g_gs;
CFabioORB   g_fb;
CVwapTT     g_vw;
CMeanRev    g_mr;

//==================================================================
//  DAILY DRAWDOWN ENGINE
//==================================================================
double PF_EffLimit(double money,double pct,double base)
{
   double lim=DBL_MAX;
   if(money>0) lim=MathMin(lim,money);
   if(pct>0)   lim=MathMin(lim,pct/100.0*base);
   return (lim==DBL_MAX)?0.0:lim;
}
void FlattenAll()
{
   g_sd.Flatten(); g_gs.Flatten(); g_fb.Flatten(); g_vw.Flatten(); g_mr.Flatten();
}
void UpdateDayState()
{
   MqlDateTime dt; TimeToStruct(TimeCurrent(),dt);
   int stamp=dt.year*10000+dt.mon*100+dt.day;
   if(stamp!=g_dayStamp)
   {
      g_dayStamp=stamp;
      g_dayStartEquity =AccountInfoDouble(ACCOUNT_EQUITY);
      g_dayStartBalance=AccountInfoDouble(ACCOUNT_BALANCE);
      g_dayPeakEquity  =g_dayStartEquity;
      g_ddLocked=false; g_ddReason="";
   }
   double eq=AccountInfoDouble(ACCOUNT_EQUITY);
   if(eq>g_dayPeakEquity) g_dayPeakEquity=eq;
}
void CheckDailyDD()
{
   if(g_ddLocked) return;
   double eq=AccountInfoDouble(ACCOUNT_EQUITY);
   bool breach=false; string why="";
   if(InpUseDD_StartDay)
   {
      double lim=PF_EffLimit(InpDD_StartMoney,InpDD_StartPct,g_dayStartEquity);
      if(lim>0 && (g_dayStartEquity-eq)>=lim){ breach=true; why="start-of-day"; }
   }
   if(!breach && InpUseDD_Intraday)
   {
      double lim=PF_EffLimit(InpDD_IntraMoney,InpDD_IntraPct,g_dayPeakEquity);
      if(lim>0 && (g_dayPeakEquity-eq)>=lim){ breach=true; why="intraday"; }
   }
   if(breach)
   {
      g_ddLocked=true; g_ddReason=why;
      FlattenAll();
      PrintFormat("PORTFOLIO: daily drawdown limit hit [%s] - flat & locked until next day", why);
   }
}

//==================================================================
//  DASHBOARD
//==================================================================
#define DB_BG C'24,26,32'
#define DB_CARD C'30,33,41'
#define DB_BORD C'62,66,78'
#define DB_TXT C'222,226,232'
#define DB_MUT C'150,156,168'
#define DB_GRN C'82,214,120'
#define DB_RED C'236,92,92'
#define DB_AMB C'240,182,72'
#define DB_ACC C'92,150,240'

void DBRect(string n,int x,int y,int w,int h,color bg,color bord)
{
   if(ObjectFind(0,n)<0) ObjectCreate(0,n,OBJ_RECTANGLE_LABEL,0,0,0);
   ObjectSetInteger(0,n,OBJPROP_CORNER,InpDashCorner);
   ObjectSetInteger(0,n,OBJPROP_XDISTANCE,x); ObjectSetInteger(0,n,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,n,OBJPROP_XSIZE,w); ObjectSetInteger(0,n,OBJPROP_YSIZE,h);
   ObjectSetInteger(0,n,OBJPROP_BGCOLOR,bg);
   ObjectSetInteger(0,n,OBJPROP_BORDER_TYPE,BORDER_FLAT);
   ObjectSetInteger(0,n,OBJPROP_COLOR,bord);
   ObjectSetInteger(0,n,OBJPROP_BACK,false);
   ObjectSetInteger(0,n,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,n,OBJPROP_HIDDEN,true);
}
void DBText(string n,int x,int y,string txt,color clr,int size)
{
   if(ObjectFind(0,n)<0) ObjectCreate(0,n,OBJ_LABEL,0,0,0);
   ObjectSetInteger(0,n,OBJPROP_CORNER,InpDashCorner);
   ObjectSetInteger(0,n,OBJPROP_ANCHOR,ANCHOR_LEFT_UPPER);
   ObjectSetInteger(0,n,OBJPROP_XDISTANCE,x); ObjectSetInteger(0,n,OBJPROP_YDISTANCE,y);
   ObjectSetString(0,n,OBJPROP_TEXT,txt);
   ObjectSetInteger(0,n,OBJPROP_COLOR,clr);
   ObjectSetString(0,n,OBJPROP_FONT,"Consolas");
   ObjectSetInteger(0,n,OBJPROP_FONTSIZE,size);
   ObjectSetInteger(0,n,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,n,OBJPROP_HIDDEN,true);
}
void DBBar(string n,int x,int y,int w,int h,double frac,color fg)
{
   DBRect(n+"bg",x,y,w,h,DB_BG,DB_BORD);
   if(frac<0) frac=0; if(frac>1) frac=1;
   int fw=(int)MathRound(w*frac); if(fw<1 && frac>0) fw=1;
   DBRect(n+"fg",x,y,fw,h,fg,fg);
}
color DBBarColor(double frac){ if(frac>=0.9) return DB_RED; if(frac>=0.7) return DB_AMB; return DB_GRN; }

void StratRow(int idx,int x,int y,string name,string sym,bool on,int dir,int pend,double pl)
{
   string p = "-";
   if(dir>0) p="LONG"; else if(dir<0) p="SHORT"; else if(pend>0) p="pend";
   string tag="DB_s"+(string)idx+"_";
   DBText(tag+"n",x,      y, StringFormat("%-9s",name), on?DB_TXT:DB_MUT, 9);
   DBText(tag+"s",x+86,   y, StringFormat("%-8s",sym),  DB_MUT, 9);
   DBText(tag+"p",x+168,  y, StringFormat("%-5s",p),    dir>0?DB_GRN:(dir<0?DB_RED:DB_MUT), 9);
   DBText(tag+"l",x+220,  y, StringFormat("%8.2f",pl),  pl>0?DB_GRN:(pl<0?DB_RED:DB_MUT), 9);
}

void UpdateDashboard()
{
   int X=InpDashX, Y=InpDashY, W=316;
   double bal=AccountInfoDouble(ACCOUNT_BALANCE);
   double eq =AccountInfoDouble(ACCOUNT_EQUITY);
   double flo=eq-bal;
   double dayPL=eq-g_dayStartEquity;

   DBRect("DB_card",X,Y,W,388,DB_CARD,DB_BORD);
   DBRect("DB_title",X,Y,W,22,DB_ACC,DB_ACC);
   DBText("DB_ttl",X+10,Y+4,"PORTFOLIO  EA   v2.0",(color)C'12,16,24',10);

   int cx=X+14, yy=Y+30, st=17;
   DBText("DB_bal",cx,yy,StringFormat("Balance    %12.2f",bal),DB_TXT,9); yy+=st;
   DBText("DB_eq", cx,yy,StringFormat("Equity     %12.2f",eq), DB_TXT,9); yy+=st;
   DBText("DB_flo",cx,yy,StringFormat("Floating   %12.2f",flo),flo>=0?DB_GRN:DB_RED,9); yy+=st;
   DBText("DB_day",cx,yy,StringFormat("Day P/L    %12.2f",dayPL),dayPL>=0?DB_GRN:DB_RED,9); yy+=st+3;

   // start-of-day DD
   double sLim=PF_EffLimit(InpDD_StartMoney,InpDD_StartPct,g_dayStartEquity);
   double sUsed=MathMax(0.0,g_dayStartEquity-eq);
   double sFrac=(sLim>0)?sUsed/sLim:0.0;
   DBText("DB_ddsl",cx,yy, InpUseDD_StartDay? StringFormat("DD day   %7.0f / %-7.0f",sUsed,sLim):"DD day   off", DB_MUT,9); yy+=15;
   DBBar("DB_ddsb",cx,yy,W-28,7, InpUseDD_StartDay?sFrac:0.0, DBBarColor(sFrac)); yy+=13;

   // intraday DD
   double iLim=PF_EffLimit(InpDD_IntraMoney,InpDD_IntraPct,g_dayPeakEquity);
   double iUsed=MathMax(0.0,g_dayPeakEquity-eq);
   double iFrac=(iLim>0)?iUsed/iLim:0.0;
   DBText("DB_ddil",cx,yy, InpUseDD_Intraday? StringFormat("DD intra %7.0f / %-7.0f",iUsed,iLim):"DD intra off", DB_MUT,9); yy+=15;
   DBBar("DB_ddib",cx,yy,W-28,7, InpUseDD_Intraday?iFrac:0.0, DBBarColor(iFrac)); yy+=13;

   // lots
   double lUsed=PF_TotalOpenLots(); double lLim=InpMaxTotalLots;
   double lFrac=(lLim>0)?lUsed/lLim:0.0;
   DBText("DB_lotl",cx,yy, (lLim>0)? StringFormat("Lots     %7.2f / %-7.2f",lUsed,lLim):StringFormat("Lots     %7.2f  (no cap)",lUsed), DB_MUT,9); yy+=15;
   DBBar("DB_lotb",cx,yy,W-28,7, lFrac, DBBarColor(lFrac)); yy+=15;

   // status
   string stat = g_ddLocked? ("LOCKED ("+g_ddReason+")") : "ACTIVE";
   DBText("DB_stat",cx,yy, StringFormat("Status  %s",stat), g_ddLocked?DB_RED:DB_GRN,9); yy+=st+2;

   DBRect("DB_div",cx,yy,W-28,1,DB_BORD,DB_BORD); yy+=6;
   DBText("DB_hdr",cx,yy,"STRATEGY  SYMBOL   POS      P/L",DB_MUT,9); yy+=16;

   StratRow(1,cx,yy,g_sd.Name(),g_sd.Sym(),g_sd.IsEnabled(),g_sd.PosDir(),g_sd.CountPending(),g_sd.OpenPL()); yy+=st;
   StratRow(2,cx,yy,g_gs.Name(),g_gs.Sym(),g_gs.IsEnabled(),g_gs.PosDir(),g_gs.CountPending(),g_gs.OpenPL()); yy+=st;
   StratRow(3,cx,yy,g_fb.Name(),g_fb.Sym(),g_fb.IsEnabled(),g_fb.PosDir(),g_fb.CountPending(),g_fb.OpenPL()); yy+=st;
   StratRow(4,cx,yy,g_vw.Name(),g_vw.Sym(),g_vw.IsEnabled(),g_vw.PosDir(),g_vw.CountPending(),g_vw.OpenPL()); yy+=st;
   StratRow(5,cx,yy,g_mr.Name(),g_mr.Sym(),g_mr.IsEnabled(),g_mr.PosDir(),g_mr.CountPending(),g_mr.OpenPL());
}

//==================================================================
//  ORCHESTRATION
//==================================================================
int OnInit()
{
   g_sd.Init(); g_gs.Init(); g_fb.Init(); g_vw.Init(); g_mr.Init();
   UpdateDayState();
   PrintFormat("Portfolio EA v2.0 | Risk=%s | SD:%s GS:%s ORB:%s VWAP:%s MR:%s",
      (InpRiskMode==PF_RISK_FIXED_DOLLAR? "$"+DoubleToString(InpFixedDollar,0) : DoubleToString(InpRiskPercent,2)+"%"),
      (InpSD_Enable?InpSD_Symbol:"off"), (InpGS_Enable?InpGS_Symbol:"off"),
      (InpFB_Enable?InpFB_Symbol:"off"), (InpVW_Enable?InpVW_Symbol:"off"), (InpMR_Enable?InpMR_Symbol:"off"));
   if(InpUseTimer) EventSetTimer(1);
   return INIT_SUCCEEDED;
}
void OnDeinit(const int reason)
{
   EventKillTimer();
   g_sd.Deinit(); g_fb.Deinit(); g_vw.Deinit(); g_mr.Deinit();
   ObjectsDeleteAll(0,"DB_");
}
void ProcessAll()
{
   if(g_busy) return;
   g_busy=true;
   UpdateDayState();
   CheckDailyDD();
   g_sd.Process();
   g_gs.Process();
   g_fb.Process();
   g_vw.Process();
   g_mr.Process();
   if(InpShowDash) UpdateDashboard();
   g_busy=false;
}
void OnTick()  { ProcessAll(); }
void OnTimer() { ProcessAll(); }
//+------------------------------------------------------------------+