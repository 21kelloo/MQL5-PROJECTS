// =====================================================================
//  ElyseNightORBNT8.cs  -  NightORB only (standalone build of ElyseIntradayNT8 v2.6)
//  NinjaTrader 8 strategy (NinjaScript, C#)
//
//  Three intraday modules on ONE NQ / MNQ chart:
//    VB  VaultBreak   - M30, long only, noise level + VWAP, 40 / 75 pt   (MT5 portfolio port)
//    NO  NightORB     - M15, overnight bias + 15-min opening range       (MT5 portfolio port)
//    MR  MultiRange   - 1-hour range candles at 06:00 / 09:00 / 14:00 NY,
//                       buy stop at the high, sell stop at the low,
//                       stop at the range midpoint, target 1:1            (your Pine 6AM+ strategy)
//
//  Chart: 1-MINUTE primary series (required). The strategy adds its own 15-minute
//  and 30-minute series; the 1-hour MR candles are built from the 1-minute bars
//  (identical high / low to a real H1 candle).
//  VB / NO times are US CENTRAL, MR times are NEW YORK - both converted from your
//  NinjaTrader time zone automatically, DST included.
//
//  Prop guards: daily loss limit (trading day starts 17:00 CT) and a hard flat
//  time (default 15:55 CT) - nothing is held overnight.
//
//  One net position per instrument: modules never hold opposite positions at
//  the same time (an opposite signal is skipped, opposite MR stops are paused).
//
//  Install: copy to Documents\NinjaTrader 8\bin\Custom\Strategies\ and press F5
//  in the NinjaScript Editor.
// =====================================================================
#region Using declarations
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.ComponentModel.DataAnnotations;
using System.Linq;
using System.Windows.Media;
using System.Xml.Serialization;
using NinjaTrader.Cbi;
using NinjaTrader.Data;
using NinjaTrader.Gui;
using NinjaTrader.Gui.Tools;
using NinjaTrader.NinjaScript;
using NinjaTrader.NinjaScript.DrawingTools;
using NinjaTrader.NinjaScript.Indicators;
#endregion

namespace NinjaTrader.NinjaScript.Strategies
{
    public enum ElyseNORiskMode { FixedDollar, FixedContracts, PercentOfCapital }
    public enum ElyseNOMRStop { Midpoint, OppositeSide }
    public enum ElyseNOMRDir { LongsAndShorts, LongsOnly }
    public enum ElyseNOMRSizing { FixedCashRisk, FixedContracts, PortfolioRisk }
    public enum ElyseNOMRZone { NewYork, London, Chicago, UTC, FixedUtcOffset }
    public enum ElyseNOMRAnchor { CandleStartsAtRangeTime, CandleEndsAtRangeTime }

    public class ElyseNightORBNT8 : Strategy
    {
        // =============================================================
        //  MODULE STATE
        // =============================================================
        private class Mod
        {
            public string Tag;
            public Order Entry, Stop, Target, Exit;
            public int Qty;                          // signed open quantity: + long, - short
            public double SlDist, TpDist;            // distances from the fill (VB / NO)
            public double StopPx, TpPx;              // live protective prices
            public bool WantFlat;
            public DateTime EntryDay;                // day of the open trade (CT for VB/NO, NY for MR)
            public DateTime CountDay;
            public int Count;                        // entries on CountDay
            public int OcoSeq;
            public int WaitSince = -1;               // bar at which TryFlat started waiting for cancels
            public int PendE = -1, PendSL = -1, PendTP = -1, PendX = -1;   // bar an order was sent, until NT confirms it
            public Mod(string tag) { Tag = tag; }
        }

        // one MultiRange range (06:00 / 09:00 / 14:00 NY)
        private class MRRange
        {
            public DateTime Day = DateTime.MinValue;     // NY date
            public bool HasData, Done, Active;
            public double Hi, Lo, Mid;
            public DateTime StartLocal;
            public DateTime ArmLocal;                    // when the stops were armed (order lifetime)
            public bool[] SideOpen = new bool[2];        // 0 = long side, 1 = short side still tradeable
            public bool[] Fresh = new bool[2];           // first arming attempt (market entry allowed if already beyond)
            public double[] EntryPx = new double[2], SlPx = new double[2], TpPx = new double[2];
            public Order[] Ord = new Order[2];
            public int[] Pend = { -1, -1 };
        }

        private Mod vb, no, mr;
        private List<Mod> mods;
        private readonly MRRange[] mrR = { new MRRange(), new MRRange(), new MRRange() };
        private readonly HashSet<string> execSeen = new HashSet<string>();    // executions already applied
        private readonly HashSet<string> orphans  = new HashSet<string>();    // orders abandoned by ForceFlat

        // ---- time ----
        private TimeZoneInfo ctZone, nyZone, lonZone, localZone;

        // ---- session ATR (CT sessions, Wilder ATR + SMA) ----
        private readonly List<double[]> atrSess = new List<double[]>();   // {high, low, close}
        private DateTime atrCurDate = DateTime.MinValue;
        private double atrHi, atrLo, atrCl;
        private DateTime atrCacheDate = DateTime.MinValue;
        private double atrCacheVal;

        // ---- VWAP + session open (anchor CT) ----
        private DateTime vwapDate = DateTime.MinValue;
        private double vwapPV, vwapV;
        private DateTime sessOpenDate = DateTime.MinValue;
        private double sessOpen;
        private DateTime vbDrawnDate = DateTime.MinValue;

        // ---- NightORB ----
        private DateTime onKey = DateTime.MinValue;
        private double onHi, onLo;
        private DateTime biasDate = DateTime.MinValue;
        private int bias;
        private DateTime orDate = DateTime.MinValue;
        private double orHi, orLo;
        private double pdiS, ndiS, adxS;           // MT5-style ADX state on the 15-minute series
        private Indicators.ADX adxNT;

        // ---- MultiRange ----
        private DateTime mrNYDay = DateTime.MinValue;
        private DateTime mrExpiredDay = DateTime.MinValue;

        // ---- prop guards ----
        private DateTime tradeDay = DateTime.MinValue;
        private double dayBaseline;
        private bool lossBlocked, flatBlocked;
        private string blockReason = "";

        private bool badSetup;
        private int blockBar = -1;
        private int desyncBars;
        private Order syncExit;
        private int syncPend = -1;
        private int lastErrBar = -1;
        private string lastMsg = "-";

        // =============================================================
        //  LIFECYCLE
        // =============================================================
        protected override void OnStateChange()
        {
            if (State == State.SetDefaults)
            {
                Description                  = "NightORB on NQ/MNQ - overnight bias + opening range breakout, prop-safe unmanaged orders";
                Name                         = "ElyseNightORBNT8";
                Calculate                    = Calculate.OnBarClose;
                IsUnmanaged                  = true;
                IsExitOnSessionCloseStrategy = false;   // the strategy flattens itself at FlatTime
                BarsRequiredToTrade          = 0;
                IsInstantiatedOnEachOptimizationIteration = true;
                TraceOrders                  = false;

                EnableVB = false; EnableNO = true; EnableMR = false;

                RiskMode = ElyseNORiskMode.FixedDollar; RiskDollars = 300; FixedQty = 1; RiskPercent = 0.5;
                StartCapital = 50000; MaxContracts = 10; MinQtyTolerance = 1.5;
                VBRiskMult = 1.0; NORiskMult = 1.5; MRRiskMult = 1.0;

                DailyLossLimit = 1000; UseFlatTime = true; FlatTimeHHMM = 1555; TradingDayStartHHMM = 1700;

                AnchorHHMM = 0; ATRSessStartHHMM = 0; ATRSessEndHHMM = 1600; ATRPeriod = 14; ATRSma = 15;

                VBStartHHMM = 1000; VBEndHHMM = 1430; VBNoiseMult = 0.30; VBUseVWAP = true;
                VBTargetPts = 40; VBStopPts = 75; VBMaxTrades = 3;

                NOOvernightStartHHMM = 2300; NOOvernightEndHHMM = 830; NOORMinutes = 15; NOBiasFrac = 0.3333;
                NOExitHHMM = 1430; NOADXPeriod = 14; NOADXMin = 20; NOUseMT5ADX = true;
                NOStopATRMult = 0.30; NORR = 3.0; NOAllowLong = true; NOAllowShort = true; NOMaxTrades = 1;

                MRRangeMinutes = 60; MRStopMode = ElyseNOMRStop.Midpoint; MRRR = 1.0; MRMaxTrades = 2;
                MREnable1 = true; MRRange1HHMM = 600;
                MREnable2 = true; MRRange2HHMM = 900;
                MREnable3 = true; MRRange3HHMM = 1400;
                MRDirection = ElyseNOMRDir.LongsAndShorts;
                MRSizing = ElyseNOMRSizing.FixedCashRisk; MRCashRisk = 250; MRContracts = 5;
                MRMinContracts = 1; MRMaxContracts = 50; MRMarginPerContract = 500;
                MRZone = ElyseNOMRZone.NewYork; MRFixedOffsetHours = 0; MRAnchor = ElyseNOMRAnchor.CandleStartsAtRangeTime;
                MRUseSlFilter = false; MRMinSlTicks = 0; MRMaxSlTicks = 70;
                MRUseExpiry = false; MRExpiryHHMM = 1500; MROrderLifeMin = 60;

                ShowVisuals = true;
                DebugOrders = false; LogMRRanges = false;
            }
            else if (State == State.Configure)
            {
                AddDataSeries(BarsPeriodType.Minute, 15);   // BarsInProgress 1 - NightORB
                AddDataSeries(BarsPeriodType.Minute, 30);   // BarsInProgress 2 - VaultBreak
            }
            else if (State == State.DataLoaded)
            {
                ctZone = FindZone("Central Standard Time");
                nyZone = FindZone("Eastern Standard Time");
                lonZone = FindZone("GMT Standard Time");
                localZone = Core.Globals.GeneralOptions.TimeZoneInfo;

                EnableVB = false; EnableMR = false;   // standalone build: only one module
                vb = new Mod("VB"); no = new Mod("NO"); mr = new Mod("MR");
                mods = new List<Mod> { vb, no, mr };
                adxNT = ADX(BarsArray[1], NOADXPeriod);

                badSetup = false;
                if (ctZone == null || nyZone == null) { badSetup = true; Print(Name + ": Windows time zones 'Central/Eastern Standard Time' not found."); }
                if (BarsPeriod.BarsPeriodType != BarsPeriodType.Minute || BarsPeriod.Value != 1)
                { badSetup = true; Print(Name + ": the chart must be a 1-MINUTE chart. Strategy idle."); }
                if (MRZone == ElyseNOMRZone.London && lonZone == null)
                { badSetup = true; Print(Name + ": Windows time zone 'GMT Standard Time' not found."); }
                if (MRRangeMinutes < 1 || MRRangeMinutes > 600)
                { badSetup = true; Print(Name + ": MR range minutes must be 1-600."); }
            }
            else if (State == State.Realtime)
            {
                foreach (Mod m in mods)
                {
                    if (m.Entry  != null) m.Entry  = GetRealtimeOrder(m.Entry);
                    if (m.Stop   != null) m.Stop   = GetRealtimeOrder(m.Stop);
                    if (m.Target != null) m.Target = GetRealtimeOrder(m.Target);
                    if (m.Exit   != null) m.Exit   = GetRealtimeOrder(m.Exit);
                }
                foreach (MRRange rg in mrR)
                    for (int s = 0; s < 2; s++)
                        if (rg.Ord[s] != null) rg.Ord[s] = GetRealtimeOrder(rg.Ord[s]);
            }
        }

        private TimeZoneInfo FindZone(string id)
        {
            try { return TimeZoneInfo.FindSystemTimeZoneById(id); }
            catch { return null; }
        }

        // =============================================================
        //  TIME HELPERS
        // =============================================================
        private DateTime Conv(DateTime t, TimeZoneInfo from, TimeZoneInfo to)
        {
            try { return TimeZoneInfo.ConvertTime(DateTime.SpecifyKind(t, DateTimeKind.Unspecified), from, to); }
            catch { return t; }
        }
        private DateTime ToCT(DateTime t)   { return Conv(t, localZone, ctZone); }
        private DateTime ToNY(DateTime t)   { return Conv(t, localZone, nyZone); }
        private DateTime FromCT(DateTime t) { return Conv(t, ctZone, localZone); }
        private DateTime FromNY(DateTime t) { return Conv(t, nyZone, localZone); }

        // MultiRange clock (old strategy's "Time Detection": named zone or fixed UTC offset without DST)
        private DateTime ToMR(DateTime t)
        {
            switch (MRZone)
            {
                case ElyseNOMRZone.London:         return Conv(t, localZone, lonZone);
                case ElyseNOMRZone.Chicago:        return Conv(t, localZone, ctZone);
                case ElyseNOMRZone.UTC:            return Conv(t, localZone, TimeZoneInfo.Utc);
                case ElyseNOMRZone.FixedUtcOffset: return Conv(t, localZone, TimeZoneInfo.Utc).AddMinutes(Math.Round(MRFixedOffsetHours * 60.0));
                default:                         return Conv(t, localZone, nyZone);
            }
        }
        private static int Mins(DateTime t) { return t.Hour * 60 + t.Minute; }
        private static int HM(int hhmm) { return (hhmm / 100) * 60 + (hhmm % 100); }
        private DateTime SessDate(DateTime ct, int dayStartMin) { return ct.AddMinutes(-dayStartMin).Date; }

        // =============================================================
        //  BAR UPDATE
        // =============================================================
        protected override void OnBarUpdate()
        {
            if (badSetup) return;
            if (CurrentBars[0] < 1 || CurrentBars[1] < 1 || CurrentBars[2] < 1) return;

            try
            {
                if (BarsInProgress == 0) OnMinute();
                else if (BarsInProgress == 1) OnM15();
                else if (BarsInProgress == 2) OnM30();
            }
            catch (Exception ex) { ReportError("OnBarUpdate", ex); }
        }

        // an error must never disable the strategy with a position open: log it and keep running
        private void ReportError(string where, Exception ex)
        {
            if (CurrentBars[0] == lastErrBar) return;
            lastErrBar = CurrentBars[0];
            Print(Name + " " + Times[0][0] + " ERROR in " + where + ": " + ex.Message + "\n" + ex.StackTrace);
        }

        // ---------------- 1-minute: data, exits, guards, MultiRange ----------------
        private void OnMinute()
        {
            DateTime closeCT = ToCT(Times[0][0]);
            DateTime openCT  = closeCT.AddMinutes(-1);
            int om = Mins(openCT), cm = Mins(closeCT);

            UpdateSessionATR(openCT, om);
            UpdateVWAPandOpen(openCT, om);
            UpdateNightORB(openCT, om);

            // ---- prop guards ----
            int tdStart = HM(TradingDayStartHHMM);
            DateTime td = SessDate(openCT, tdStart);
            double cum = SystemPerformance.AllTrades.TradesPerformance.Currency.CumProfit;
            if (td != tradeDay)
            {
                tradeDay = td; dayBaseline = cum; lossBlocked = false; flatBlocked = false; blockReason = "";
            }
            if (DailyLossLimit > 0 && !lossBlocked)
            {
                double pnl = cum - dayBaseline + Position.GetUnrealizedProfitLoss(PerformanceUnit.Currency, Closes[0][0]);
                if (pnl <= -DailyLossLimit)
                {
                    lossBlocked = true; blockReason = "daily loss limit"; blockBar = CurrentBars[0];
                    Print(Name + " " + Times[0][0] + ": daily loss limit hit (" + pnl.ToString("F2") + ") - flat until the next trading day.");
                    FlattenAll("daily loss limit");
                }
            }
            if (UseFlatTime)
            {
                int flatMin = HM(FlatTimeHHMM);
                bool inFlat = (flatMin < tdStart) ? (cm >= flatMin && cm < tdStart) : (cm >= flatMin || cm < tdStart);
                if (inFlat && !flatBlocked)
                {
                    flatBlocked = true; if (blockReason == "") blockReason = "flat time"; blockBar = CurrentBars[0];
                    FlattenAll("flat time");
                }
                else if (!inFlat && flatBlocked && !lossBlocked) { flatBlocked = false; blockReason = ""; }
            }

            if (Blocked() && blockBar >= 0 && CurrentBars[0] - blockBar >= 2 && RealPosition() != 0)
                ForceFlat("still in a position 2 bars after " + blockReason);

            // ---- module time exits ----
            if (EnableVB && Busy(vb) && (cm >= HM(VBEndHHMM) || vb.EntryDay != closeCT.Date)) Flatten(vb, "VB time exit");
            if (EnableNO && Busy(no) && (cm >= HM(NOExitHHMM) || no.EntryDay != closeCT.Date)) Flatten(no, "NO time exit");

            // ---- MultiRange: build the 1-hour ranges, arm / pause / expire the stops ----
            if (EnableMR) UpdateMultiRange();

            // ---- safety net 1: the real position must equal what the modules think they hold ----
            Reconcile();

            // ---- safety net 2: finish pending flattens, keep protection in place ----
            foreach (Mod m in mods) { TryFlat(m); EnsureProtection(m, Closes[0][0]); }

            if (ShowVisuals) UpdateDashboard(closeCT);
        }

        // ---------------- 15-minute: NightORB signal ----------------
        private void OnM15()
        {
            UpdateMT5ADX();
            if (!EnableNO || Blocked()) return;

            DateTime T = ToCT(Times[1][0]);              // bar CLOSE time in CT
            int m = Mins(T);
            DateTime d = T.Date;
            int orEnd = HM(NOOvernightEndHHMM) + NOORMinutes;
            if (m - 15 < orEnd) return;                   // the closed bar must start after the opening range
            if (m >= HM(NOExitHHMM)) return;
            if (biasDate != d || bias == 0) return;
            if (orDate != d) return;
            if (CountOn(no, d) >= NOMaxTrades) return;
            if (Busy(no)) return;

            double c1 = Closes[1][0];
            bool goLong  = bias > 0 && NOAllowLong  && c1 > orHi;
            bool goShort = bias < 0 && NOAllowShort && c1 < orLo;
            if (!goLong && !goShort) return;

            double adx = NOUseMT5ADX ? adxS : adxNT[0];
            if (adx <= NOADXMin) return;

            double atr = SessionATR(d);
            if (atr <= 0) return;
            double dist = NOStopATRMult * atr;

            if (Conflict(no, goLong)) { lastMsg = "NO skipped: opposite position open"; return; }
            Enter(no, goLong, dist, dist * NORR, d, NORiskMult);
        }

        // ---------------- 30-minute: VaultBreak signal ----------------
        private void OnM30()
        {
            if (!EnableVB || Blocked()) return;

            DateTime T = ToCT(Times[2][0]);
            int m = Mins(T);
            DateTime d = T.Date;
            if (m < HM(VBStartHHMM) || m >= HM(VBEndHHMM)) return;
            if (CountOn(vb, d) >= VBMaxTrades) return;
            if (Busy(vb)) return;
            if (sessOpenDate != d) return;
            double atr = SessionATR(d);
            if (atr <= 0) return;
            double noiseUp = sessOpen + VBNoiseMult * atr;

            if (ShowVisuals && vbDrawnDate != d)
            {
                vbDrawnDate = d;
                DateTime a = FromCT(d.AddMinutes(HM(VBStartHHMM))), b = FromCT(d.AddMinutes(HM(VBEndHHMM)));
                Draw.Line(this, "VBnoise" + d.ToString("yyyyMMdd"), false, a, noiseUp, b, noiseUp,
                          Brushes.Orange, DashStyleHelper.Dash, 1);
            }

            double c1 = Closes[2][0];
            if (c1 <= noiseUp) return;
            if (VBUseVWAP)
            {
                double v = (vwapDate == d && vwapV > 0) ? vwapPV / vwapV : 0;
                if (v <= 0 || c1 <= v) return;
            }
            if (Conflict(vb, true)) { lastMsg = "VB skipped: opposite position open"; return; }
            Enter(vb, true, VBStopPts, VBTargetPts, d, VBRiskMult);
        }

        // =============================================================
        //  DATA BUILDERS (all from the 1-minute series)
        // =============================================================
        private void UpdateSessionATR(DateTime openCT, int om)
        {
            if (om < HM(ATRSessStartHHMM) || om >= HM(ATRSessEndHHMM)) return;
            DateTime key = openCT.Date;
            if (key != atrCurDate)
            {
                if (atrCurDate != DateTime.MinValue) atrSess.Add(new double[] { atrHi, atrLo, atrCl });
                if (atrSess.Count > 400) atrSess.RemoveAt(0);
                atrCurDate = key; atrHi = Highs[0][0]; atrLo = Lows[0][0];
            }
            else { atrHi = Math.Max(atrHi, Highs[0][0]); atrLo = Math.Min(atrLo, Lows[0][0]); }
            atrCl = Closes[0][0];
        }

        // Wilder ATR over completed CT sessions, then a simple average of the last ATRSma values (MT5 CSessionATR).
        // The running session is never in the list (it is appended when the next session starts).
        private double SessionATR(DateTime today)
        {
            if (today == atrCacheDate && atrCacheVal > 0) return atrCacheVal;
            int need = ATRPeriod + ATRSma + 1;
            int cnt = atrSess.Count;
            if (cnt < need) return 0;
            int from = Math.Max(0, cnt - (need + 40));
            double prevAtr = 0, sumSeed = 0;
            Queue<double> tail = new Queue<double>();
            int k = 0;
            for (int i = from + 1; i < cnt; i++)
            {
                k++;
                double pc = atrSess[i - 1][2], hi = atrSess[i][0], lo = atrSess[i][1];
                double tr = Math.Max(hi - lo, Math.Max(Math.Abs(hi - pc), Math.Abs(pc - lo)));
                if (k <= ATRPeriod) { sumSeed += tr; if (k == ATRPeriod) prevAtr = sumSeed / ATRPeriod; }
                else prevAtr = (prevAtr * (ATRPeriod - 1) + tr) / ATRPeriod;
                if (k >= ATRPeriod) { tail.Enqueue(prevAtr); if (tail.Count > ATRSma) tail.Dequeue(); }
            }
            if (tail.Count == 0) return 0;
            double val = tail.Average();
            if (val <= 0) return 0;
            atrCacheDate = today; atrCacheVal = val;
            return val;
        }

        private void UpdateVWAPandOpen(DateTime openCT, int om)
        {
            int anchor = HM(AnchorHHMM);
            DateTime d = openCT.Date;
            if (om >= anchor)
            {
                if (d != vwapDate) { vwapDate = d; vwapPV = 0; vwapV = 0; }
                double tp = (Highs[0][0] + Lows[0][0] + Closes[0][0]) / 3.0;
                double vol = Volumes[0][0];
                if (vol <= 0) vol = 1;
                vwapPV += tp * vol; vwapV += vol;
            }
            if (d != sessOpenDate && om >= anchor && om < anchor + 60)
            {
                sessOpenDate = d; sessOpen = Opens[0][0];
            }
        }

        private void UpdateNightORB(DateTime openCT, int om)
        {
            int onS = HM(NOOvernightStartHHMM), onE = HM(NOOvernightEndHHMM);
            DateTime key = DateTime.MinValue;
            if (onS > onE) { if (om >= onS) key = openCT.Date.AddDays(1); else if (om < onE) key = openCT.Date; }
            else if (om >= onS && om < onE) key = openCT.Date;
            if (key != DateTime.MinValue)
            {
                if (key != onKey) { onKey = key; onHi = Highs[0][0]; onLo = Lows[0][0]; }
                else { onHi = Math.Max(onHi, Highs[0][0]); onLo = Math.Min(onLo, Lows[0][0]); }
            }

            DateTime d = openCT.Date;
            // bias: open of the first bar at/after the cash open vs the overnight range
            if (om >= onE && om < onE + 60 && biasDate != d)
            {
                biasDate = d; bias = 0;
                if (onKey == d && onHi > onLo)
                {
                    double pos = (Opens[0][0] - onLo) / (onHi - onLo);
                    if (pos >= 1.0 - NOBiasFrac) bias = 1;
                    else if (pos <= NOBiasFrac) bias = -1;
                }
            }
            // opening range
            int orEnd = onE + NOORMinutes;
            if (om >= onE && om < orEnd)
            {
                if (orDate != d) { orDate = d; orHi = Highs[0][0]; orLo = Lows[0][0]; }
                else { orHi = Math.Max(orHi, Highs[0][0]); orLo = Math.Min(orLo, Lows[0][0]); }
                if (ShowVisuals && EnableNO && om == orEnd - 1)
                    Draw.Rectangle(this, "NOOR" + d.ToString("yyyyMMdd"), false, FromCT(d.AddMinutes(onE)), orHi,
                                   FromCT(d.AddMinutes(HM(NOExitHHMM))), orLo, Brushes.DodgerBlue, Brushes.DodgerBlue, 8);
            }
        }

        // MT5 iADX (exponential smoothing), on the 15-minute series
        private void UpdateMT5ADX()
        {
            if (CurrentBars[1] < 1) return;
            double h = Highs[1][0], l = Lows[1][0], ph = Highs[1][1], pl = Lows[1][1], pc = Closes[1][1];
            double tp = h - ph, tn = pl - l;
            if (tp < 0) tp = 0;
            if (tn < 0) tn = 0;
            if (tp > tn) tn = 0;
            else if (tp < tn) tp = 0;
            else { tp = 0; tn = 0; }
            double tr = Math.Max(Math.Max(Math.Abs(h - l), Math.Abs(h - pc)), Math.Abs(l - pc));
            double pd = tr != 0 ? 100.0 * tp / tr : 0, nd = tr != 0 ? 100.0 * tn / tr : 0;
            double a = 2.0 / (NOADXPeriod + 1.0);
            pdiS = pd * a + pdiS * (1 - a);
            ndiS = nd * a + ndiS * (1 - a);
            double s = pdiS + ndiS;
            double dx = s != 0 ? 100.0 * Math.Abs((pdiS - ndiS) / s) : 0;
            adxS = dx * a + adxS * (1 - a);
        }

        // =============================================================
        //  MULTIRANGE (Pine "6AM+ Pending Breakout - Multi-Range")
        // =============================================================
        private bool MREnabled(int r) { return r == 0 ? MREnable1 : (r == 1 ? MREnable2 : MREnable3); }
        // first minute of the range candle: the candle STARTS at the range time (Pine) or ENDS at it
        private int MRStartMin(int r)
        {
            int t = HM(r == 0 ? MRRange1HHMM : (r == 1 ? MRRange2HHMM : MRRange3HHMM));
            if (MRAnchor == ElyseNOMRAnchor.CandleEndsAtRangeTime) t -= MRRangeMinutes;
            return Math.Max(0, t);
        }

        private void UpdateMultiRange()
        {
            DateTime openNY = ToMR(Times[0][0].AddMinutes(-1));     // bar open time on the MR clock
            int nm = Mins(openNY);
            DateTime nd = openNY.Date;

            // new NY day: every MR entry order is cancelled (as in Pine)
            if (nd != mrNYDay)
            {
                mrNYDay = nd;
                MRDeactivateAll();
            }

            for (int r = 0; r < 3; r++)
            {
                MRRange rg = mrR[r];
                if (rg.Day != nd)
                {
                    rg.Day = nd; rg.HasData = false; rg.Done = false; rg.Active = false;
                    rg.SideOpen[0] = rg.SideOpen[1] = false;
                }
                int start = MRStartMin(r), end = start + MRRangeMinutes;
                if (nm >= start && nm < end)
                {
                    if (!rg.HasData) { rg.HasData = true; rg.Hi = Highs[0][0]; rg.Lo = Lows[0][0]; rg.StartLocal = Times[0][0].AddMinutes(-1); }
                    else { rg.Hi = Math.Max(rg.Hi, Highs[0][0]); rg.Lo = Math.Min(rg.Lo, Lows[0][0]); }
                }
                // range candle complete once a bar closes at/after the end of the window
                if (!rg.Done && rg.HasData && nm + 1 >= end)
                {
                    rg.Done = true;
                    MRArmRange(r);
                }
            }

            // optional custom expiry (NY time)
            if (MRUseExpiry && nm >= HM(MRExpiryHHMM) && mrExpiredDay != nd)
            {
                mrExpiredDay = nd;
                MRDeactivateAll();
            }

            MRManageOrders();
        }

        private void MRArmRange(int r)
        {
            MRRange rg = mrR[r];
            rg.Mid = (rg.Hi + rg.Lo) / 2.0;
            if (LogMRRanges)
                Print(string.Format("MR{0} range candle {1:yyyy-MM-dd HH:mm}-{2:HH:mm} (your NT time) | {3} {4:HH:mm} | high {5} low {6} mid {7}",
                      r + 1, rg.StartLocal, rg.StartLocal.AddMinutes(MRRangeMinutes), MRZone,
                      ToMR(rg.StartLocal), rg.Hi, rg.Lo, rg.Mid));
            if (ShowVisuals)
            {
                DateTime endLocal = rg.StartLocal.AddMinutes(MRRangeMinutes);
                string k = "MR" + (r + 1) + "_" + rg.Day.ToString("yyyyMMdd");
                Draw.Rectangle(this, k + "box", false, rg.StartLocal, rg.Hi, endLocal, rg.Lo, Brushes.Gold, Brushes.Gold, 10);
                Draw.Line(this, k + "mid", false, rg.StartLocal, rg.Mid, endLocal, rg.Mid, Brushes.Gray, DashStyleHelper.Dot, 1);
            }
            if (!MREnabled(r) || Blocked()) return;
            if (CountOn(mr, rg.Day) >= MRMaxTrades) return;

            // long side
            double eL = Instrument.MasterInstrument.RoundToTickSize(rg.Hi);
            double sL = Instrument.MasterInstrument.RoundToTickSize(MRStopMode == ElyseNOMRStop.OppositeSide ? rg.Lo : rg.Mid);
            double riskL = eL - sL;
            rg.EntryPx[0] = eL; rg.SlPx[0] = sL;
            rg.TpPx[0] = Instrument.MasterInstrument.RoundToTickSize(eL + riskL * MRRR);
            rg.SideOpen[0] = riskL > 0 && MRSlOk(riskL);
            // short side
            double eS = Instrument.MasterInstrument.RoundToTickSize(rg.Lo);
            double sS = Instrument.MasterInstrument.RoundToTickSize(MRStopMode == ElyseNOMRStop.OppositeSide ? rg.Hi : rg.Mid);
            double riskS = sS - eS;
            rg.EntryPx[1] = eS; rg.SlPx[1] = sS;
            rg.TpPx[1] = Instrument.MasterInstrument.RoundToTickSize(eS - riskS * MRRR);
            rg.SideOpen[1] = MRDirection == ElyseNOMRDir.LongsAndShorts && riskS > 0 && MRSlOk(riskS);

            rg.Fresh[0] = rg.Fresh[1] = true;
            rg.ArmLocal = Times[0][0];
            rg.Active = rg.SideOpen[0] || rg.SideOpen[1];
            if (ShowVisuals && rg.Active)
            {
                DateTime a = Times[0][0], b = Times[0][0].AddMinutes(MROrderLifeMin > 0 ? MROrderLifeMin : 240);
                string k = "MR" + (r + 1) + "_" + rg.Day.ToString("yyyyMMdd");
                if (rg.SideOpen[0]) Draw.Line(this, k + "buy",  false, a, rg.EntryPx[0], b, rg.EntryPx[0], Brushes.Lime, DashStyleHelper.Dash, 1);
                if (rg.SideOpen[1]) Draw.Line(this, k + "sell", false, a, rg.EntryPx[1], b, rg.EntryPx[1], Brushes.Red,  DashStyleHelper.Dash, 1);
            }
            if (rg.Active) lastMsg = "MR" + (r + 1) + " armed " + rg.Lo + " / " + rg.Hi + " (risk " + (riskL / TickSize).ToString("F0") + " ticks)";
        }

        // old strategy sizing: fixed cash risk (skip if below min contracts) or fixed contracts,
        // then capped by margin per contract; or the portfolio risk settings
        private int MRQty(double dist)
        {
            double perContract = dist * Instrument.MasterInstrument.PointValue;
            if (perContract <= 0) return 0;
            int q;
            if (MRSizing == ElyseNOMRSizing.FixedContracts) q = MRContracts;
            else if (MRSizing == ElyseNOMRSizing.FixedCashRisk)
            {
                q = (int)Math.Floor(MRCashRisk / perContract);
                if (q < MRMinContracts) return 0;
                q = Math.Min(q, MRMaxContracts);
            }
            else q = CalcQty(dist, MRRiskMult);
            if (MRMarginPerContract > 0)
            {
                double eq = StartCapital + SystemPerformance.AllTrades.TradesPerformance.Currency.CumProfit
                            + Position.GetUnrealizedProfitLoss(PerformanceUnit.Currency, Closes[0][0]);
                q = Math.Min(q, (int)Math.Floor(eq / MRMarginPerContract));
            }
            return Math.Max(q, 0);
        }

        private bool MRSlOk(double dist)
        {
            if (!MRUseSlFilter) return true;
            double ticks = dist / TickSize;
            return ticks >= MRMinSlTicks && ticks <= MRMaxSlTicks;
        }

        private bool OtherHolds(bool longSide)
        {
            foreach (Mod m in mods)
            {
                if (m == mr) continue;
                if (longSide && m.Qty > 0) return true;
                if (!longSide && m.Qty < 0) return true;
            }
            return false;
        }

        // place / pause the MR stops.
        //  - One MR position at a time (Pine pyramiding = 0): while MR is in a trade, same-direction
        //    MR stops wait. An opposite MR stop stays working only if price must hit the open
        //    trade's stop loss first (e.g. the other side of the same range with a midpoint stop).
        //  - An MR stop is paused while another module (VB / NO) holds the opposite direction.
        //  - A paused stop is re-placed when allowed again, unless price already passed the level.
        private bool MRSideAllowed(bool isLong, double entry)
        {
            if (Blocked() || mr.WantFlat || Live(mr.Exit, mr.PendX)) return false;
            if (OtherHolds(!isLong)) return false;
            if (mr.Qty == 0) return true;
            double tick = TickSize;
            if (mr.Qty > 0) return !isLong && mr.StopPx > 0 && entry <= mr.StopPx - tick;   // short stop below the long's SL
            return isLong && mr.StopPx > 0 && entry >= mr.StopPx + tick;                    // long stop above the short's SL
        }

        private void MRManageOrders()
        {
            double px = Closes[0][0], tick = TickSize;

            for (int r = 0; r < 3; r++)
            {
                MRRange rg = mrR[r];
                if (!rg.Active) continue;
                // optional order lifetime: a range's unfilled stops die N minutes after arming
                if (MROrderLifeMin > 0 && (Times[0][0] - rg.ArmLocal).TotalMinutes >= MROrderLifeMin)
                {
                    SafeCancel(rg.Ord[0]); SafeCancel(rg.Ord[1]);
                    rg.SideOpen[0] = rg.SideOpen[1] = false; rg.Active = false;
                    continue;
                }
                bool tradesLeft = CountOn(mr, rg.Day) < MRMaxTrades;
                for (int s = 0; s < 2; s++)
                {
                    if (!rg.SideOpen[s]) continue;
                    bool isLong = s == 0;
                    bool working = Live(rg.Ord[s], rg.Pend[s]);
                    bool allowed = tradesLeft && MRSideAllowed(isLong, rg.EntryPx[s]);
                    if (!allowed)
                    {
                        SafeCancel(rg.Ord[s]);
                        rg.Fresh[s] = false;
                        continue;
                    }
                    if (working) continue;

                    double entry = rg.EntryPx[s], sl = rg.SlPx[s];
                    int qty = MRQty(Math.Abs(entry - sl));
                    if (qty < 1) { rg.SideOpen[s] = false; lastMsg = "MR" + (r + 1) + ": risk too small for 1 contract"; continue; }
                    string name = "MR_E" + (r + 1) + (isLong ? "L" : "S");

                    // a stop entry must be strictly beyond the current price, or NinjaTrader ignores it
                    bool beyond = isLong ? px >= entry - tick : px <= entry + tick;
                    if (beyond)
                    {
                        // the range candle closed on its own extreme: Pine's stop fills at the next open
                        bool slOk = isLong ? sl < px - tick : sl > px + tick;
                        if (rg.Fresh[s] && slOk)
                            SendOrder(ref rg.Pend[s], isLong ? OrderAction.Buy : OrderAction.SellShort, OrderType.Market, qty, 0, 0, "", name);
                        else rg.SideOpen[s] = false;            // passed while paused: level used up
                        rg.Fresh[s] = false;
                        continue;
                    }
                    rg.Fresh[s] = false;
                    SendOrder(ref rg.Pend[s], isLong ? OrderAction.Buy : OrderAction.SellShort, OrderType.StopMarket, qty, 0, entry, "", name);
                }
                if (!rg.SideOpen[0] && !rg.SideOpen[1] && !Live(rg.Ord[0], rg.Pend[0]) && !Live(rg.Ord[1], rg.Pend[1])) rg.Active = false;
            }
        }

        private void MRCancelEntries()
        {
            foreach (MRRange rg in mrR) { SafeCancel(rg.Ord[0]); SafeCancel(rg.Ord[1]); }
        }

        private void MRDeactivateAll()
        {
            foreach (MRRange rg in mrR) { rg.Active = false; rg.SideOpen[0] = rg.SideOpen[1] = false; }
            MRCancelEntries();
        }

        private bool MRWorking()
        {
            foreach (MRRange rg in mrR) if (Live(rg.Ord[0], rg.Pend[0]) || Live(rg.Ord[1], rg.Pend[1])) return true;
            return false;
        }

        private void OnMREntryFill(int r, int s, Order order, int qty, double price)
        {
            MRRange rg = mrR[r];
            bool isLong = order.OrderAction == OrderAction.Buy;
            bool first = mr.Qty == 0;
            bool opposite = (mr.Qty > 0 && !isLong) || (mr.Qty < 0 && isLong);
            mr.Qty += isLong ? qty : -qty;
            rg.SideOpen[s] = false;                          // this side of this range is used
            if (first)
            {
                mr.EntryDay = rg.Day;
                if (mr.CountDay != rg.Day) { mr.CountDay = rg.Day; mr.Count = 0; }
                mr.Count++;
                mr.StopPx = rg.SlPx[s];
                mr.TpPx = MRRR > 0 ? rg.TpPx[s] : 0;
                if (mr.Count >= MRMaxTrades) MRDeactivateAll();
                else MRManageOrders();                       // pyramiding 0: pause the MR stops that may not fill now
                lastMsg = "MR" + (r + 1) + (isLong ? " LONG x" : " SHORT x") + qty + " @ " + price;
            }
            if (opposite || Conflict(mr, isLong)) { mr.WantFlat = true; TryFlat(mr); return; }   // never net against another position
            if (mr.WantFlat) { TryFlat(mr); return; }
            EnsureProtection(mr, price);
        }

        // =============================================================
        //  ORDERS (unmanaged) - NinjaTrader best practice:
        //   * order references come ONLY from OnOrderUpdate (NinjaTrader's live objects);
        //     the object returned by SubmitOrderUnmanaged is never used, so an order that
        //     NinjaTrader ignored can never be cancelled / changed (that crashed v2.x)
        //   * between sending and the first callback a slot is "pending" (max 2 bars)
        //   * fills come ONLY from OnExecutionUpdate, each execution applied once
        //   * every NinjaTrader call is wrapped - an error is logged, never fatal
        // =============================================================
        private static bool Terminal(OrderState st)
        {
            return st == OrderState.Filled || st == OrderState.Cancelled || st == OrderState.Rejected || st == OrderState.Unknown;
        }

        // working order, or sent less than 2 bars ago and not confirmed yet
        private bool Live(Order o, int pendBar)
        {
            if (o != null && !Terminal(o.OrderState)) return true;
            return pendBar >= 0 && CurrentBars[0] - pendBar <= 2;
        }

        private void SafeCancel(Order o)
        {
            if (o == null || Terminal(o.OrderState)) return;
            if (o.OrderState == OrderState.CancelPending || o.OrderState == OrderState.CancelSubmitted) return;
            try { CancelOrder(o); }
            catch (Exception ex) { ReportError("CancelOrder " + o.Name, ex); }
        }

        private void SafeChange(Order o, int qty, double limit, double stop)
        {
            if (o == null || Terminal(o.OrderState) || o.OrderState == OrderState.ChangePending) return;
            try { ChangeOrder(o, qty, limit, stop); }
            catch (Exception ex) { ReportError("ChangeOrder " + o.Name, ex); }
        }

        private void SendOrder(ref int pend, OrderAction action, OrderType type, int qty, double limit, double stop, string oco, string name)
        {
            if (qty < 1) return;
            pend = CurrentBars[0];                 // set BEFORE sending: NinjaTrader may call OnOrderUpdate (which clears it) during the call
            try { SubmitOrderUnmanaged(0, action, type, qty, limit, stop, oco, name); }
            catch (Exception ex) { pend = -1; ReportError("Submit " + name, ex); }
        }

        private bool Busy(Mod m) { return m.Qty != 0 || Live(m.Entry, m.PendE) || (m == mr && MRWorking()); }
        private bool Blocked() { return lossBlocked || flatBlocked; }

        private bool Conflict(Mod me, bool wantLong)
        {
            foreach (Mod m in mods)
            {
                if (m == me) continue;
                if (wantLong && m.Qty < 0) return true;
                if (!wantLong && m.Qty > 0) return true;
            }
            return false;
        }

        private int CountOn(Mod m, DateTime day) { return m.CountDay == day ? m.Count : 0; }

        private int CalcQty(double slDist, double mult)
        {
            double perContract = slDist * Instrument.MasterInstrument.PointValue;
            if (perContract <= 0) return 0;
            int q;
            if (RiskMode == ElyseNORiskMode.FixedContracts) q = FixedQty;
            else
            {
                double risk = (RiskMode == ElyseNORiskMode.FixedDollar)
                              ? RiskDollars
                              : (StartCapital + SystemPerformance.AllTrades.TradesPerformance.Currency.CumProfit) * RiskPercent / 100.0;
                risk *= mult;
                q = (int)Math.Floor(risk / perContract);
                if (q < 1) q = (perContract <= risk * MinQtyTolerance) ? 1 : 0;
            }
            return Math.Min(q, MaxContracts);
        }

        private void Enter(Mod m, bool isLong, double slDist, double tpDist, DateTime day, double mult)
        {
            int qty = CalcQty(slDist, mult);
            if (qty < 1) { lastMsg = m.Tag + ": risk too small for 1 contract"; return; }
            m.SlDist = slDist; m.TpDist = tpDist; m.WantFlat = false; m.EntryDay = day;
            SendOrder(ref m.PendE, isLong ? OrderAction.Buy : OrderAction.SellShort, OrderType.Market, qty, 0, 0, "", m.Tag + "_E");
            lastMsg = m.Tag + (isLong ? " BUY x" : " SELL x") + qty;
        }

        private Mod ModOf(string name)
        {
            if (string.IsNullOrEmpty(name) || name.Length < 4 || name[2] != '_') return null;
            string t = name.Substring(0, 2);
            if (t == "VB") return vb;
            if (t == "NO") return no;
            if (t == "MR") return mr;
            return null;
        }

        // MR range entries are named MR_E1L, MR_E1S ... MR_E3S
        private bool MRSlot(Mod m, string suf, out int r, out int s)
        {
            r = -1; s = -1;
            if (m != mr || suf.Length != 3 || suf[0] != 'E' || suf[1] < '1' || suf[1] > '3') return false;
            r = suf[1] - '1';
            s = suf[2] == 'L' ? 0 : 1;
            return true;
        }

        private Order Track(Order current, Order upd, bool term)
        {
            bool same = current == null || current.OrderId == upd.OrderId;
            if (term) return same ? null : current;
            if (same || Terminal(current.OrderState)) return upd;
            return current;
        }

        protected override void OnOrderUpdate(Order order, double limitPrice, double stopPrice, int quantity, int filled,
                                              double averageFillPrice, OrderState orderState, DateTime time,
                                              ErrorCode error, string comment)
        {
            try
            {
                if (DebugOrders)
                    Print(time + " ORDER " + order.Name + " " + order.OrderAction + " " + orderState + " qty " + quantity
                          + " filled " + filled + " @ " + averageFillPrice + " stop " + stopPrice + " lmt " + limitPrice);

                if (order.Name == "SY_X") { syncPend = -1; syncExit = Terminal(orderState) ? null : order; return; }
                if (!string.IsNullOrEmpty(order.OrderId) && orphans.Contains(order.OrderId)) return;
                Mod m = ModOf(order.Name);
                if (m == null) return;
                string suf = order.Name.Substring(3);
                bool term = Terminal(orderState);

                // references + "pending" flags, from NinjaTrader's live order objects only
                int r, s;
                if (MRSlot(m, suf, out r, out s)) { mrR[r].Ord[s] = Track(mrR[r].Ord[s], order, term); mrR[r].Pend[s] = -1; }
                else
                    switch (suf)
                    {
                        case "E":  m.Entry  = Track(m.Entry,  order, term); m.PendE  = -1; break;
                        case "SL": m.Stop   = Track(m.Stop,   order, term); m.PendSL = -1; break;
                        case "TP": m.Target = Track(m.Target, order, term); m.PendTP = -1; break;
                        case "X":  m.Exit   = Track(m.Exit,   order, term); m.PendX  = -1; break;
                    }

                if (orderState == OrderState.Rejected)
                {
                    Print(Name + " " + time + ": " + order.Name + " REJECTED " + error + " " + comment);
                    if (suf == "SL" || suf == "TP") m.WantFlat = true;      // never sit without protection
                    if (r >= 0) mrR[r].SideOpen[s] = false;                 // don't retry a rejected MR level
                }
                if ((orderState == OrderState.Cancelled || orderState == OrderState.Rejected) && m.WantFlat) TryFlat(m);
            }
            catch (Exception ex) { ReportError("OnOrderUpdate", ex); }
        }

        protected override void OnExecutionUpdate(Execution execution, string executionId, double price, int quantity,
                                                  MarketPosition marketPosition, string orderId, DateTime time)
        {
            try
            {
                if (execution == null || execution.Order == null || quantity <= 0) return;
                string key = string.IsNullOrEmpty(executionId) ? orderId + "#" + time.Ticks + "#" + quantity : executionId;
                if (!execSeen.Add(key)) return;                      // each execution is applied exactly once
                Order order = execution.Order;
                if (DebugOrders) Print(time + " FILL " + order.Name + " " + order.OrderAction + " " + quantity + " @ " + price);
                if (order.Name == "SY_X") return;
                if (!string.IsNullOrEmpty(order.OrderId) && orphans.Contains(order.OrderId)) return;
                Mod m = ModOf(order.Name);
                if (m == null) return;
                string suf = order.Name.Substring(3);
                int r, s;
                if (MRSlot(m, suf, out r, out s)) OnMREntryFill(r, s, order, quantity, price);
                else if (suf == "E") OnEntryFill(m, order, quantity, price);
                else OnExitFill(m, order, quantity, price);
            }
            catch (Exception ex) { ReportError("OnExecutionUpdate", ex); }
        }

        private void OnEntryFill(Mod m, Order order, int qty, double price)
        {
            bool isLong = order.OrderAction == OrderAction.Buy;
            bool first = m.Qty == 0;
            m.Qty += isLong ? qty : -qty;
            if (first)
            {
                if (m.CountDay != m.EntryDay) { m.CountDay = m.EntryDay; m.Count = 0; }
                m.Count++;
                m.StopPx = Instrument.MasterInstrument.RoundToTickSize(isLong ? price - m.SlDist : price + m.SlDist);
                m.TpPx = m.TpDist > 0 ? Instrument.MasterInstrument.RoundToTickSize(isLong ? price + m.TpDist : price - m.TpDist) : 0;
                if (EnableMR) MRManageOrders();                 // pause MR stops on the opposite side right away
            }
            if (first && Conflict(m, isLong)) m.WantFlat = true; // never net against another position
            if (m.WantFlat) { TryFlat(m); return; }
            EnsureProtection(m, price);
        }

        private void OnExitFill(Mod m, Order order, int qty, double price)
        {
            if (order.OrderAction == OrderAction.Sell) m.Qty -= qty;         // closing a long
            else m.Qty += qty;                                              // BuyToCover closing a short
            if (m.Qty == 0)
            {
                m.WantFlat = false; m.WaitSince = -1;
                SafeCancel(m.Stop);                                         // OCO normally does this already
                SafeCancel(m.Target);
                return;
            }
            if (m.WantFlat) TryFlat(m); else EnsureProtection(m, price);
        }

        // stop (+ target) sized to the open quantity, one OCO group per set.
        // refPx = the fill price (on a fill) or the last 1-minute close (every minute).
        private void EnsureProtection(Mod m, double refPx)
        {
            if (m.Qty == 0 || m.WantFlat || Live(m.Exit, m.PendX)) return;
            int q = Math.Abs(m.Qty);
            bool isLong = m.Qty > 0;

            if (!Live(m.Stop, m.PendSL))
            {
                if (Live(m.Target, m.PendTP)) { SafeCancel(m.Target); return; }   // resubmit both together once it is gone
                double tick = TickSize;
                bool valid = isLong ? m.StopPx <= refPx - tick : m.StopPx >= refPx + tick;
                if (m.StopPx <= 0 || !valid)
                {
                    Print(Name + " " + Times[0][0] + ": " + m.Tag + " stop " + m.StopPx + " is through the price " + refPx + " - closing.");
                    m.WantFlat = true; TryFlat(m); return;
                }
                string oco = m.Tag + "OCO_" + Times[0][0].ToString("yyyyMMddHHmmss") + "_" + (++m.OcoSeq);
                SendOrder(ref m.PendSL, isLong ? OrderAction.Sell : OrderAction.BuyToCover, OrderType.StopMarket, q, 0, m.StopPx, oco, m.Tag + "_SL");
                if (m.TpPx > 0)
                    SendOrder(ref m.PendTP, isLong ? OrderAction.Sell : OrderAction.BuyToCover, OrderType.Limit, q, m.TpPx, 0, oco, m.Tag + "_TP");
                return;
            }
            if (m.Stop != null && m.Stop.Filled == 0 && m.Stop.Quantity != q) SafeChange(m.Stop, q, 0, m.Stop.StopPrice);
            if (m.Target != null && !Terminal(m.Target.OrderState) && m.Target.Filled == 0 && m.Target.Quantity != q)
                SafeChange(m.Target, q, m.Target.LimitPrice, 0);
        }

        private void FlattenAll(string why)
        {
            MRDeactivateAll();
            foreach (Mod m in mods) Flatten(m, why);
        }

        private void Flatten(Mod m, string why)
        {
            if (m == mr) MRCancelEntries();
            if (m.Qty == 0 && !Live(m.Entry, m.PendE) && !Live(m.Stop, m.PendSL) && !Live(m.Target, m.PendTP)) return;
            m.WantFlat = true;
            lastMsg = m.Tag + ": " + why;
            TryFlat(m);
        }

        // cancel working orders, then exit the remaining quantity at market
        private void TryFlat(Mod m)
        {
            if (!m.WantFlat) return;
            SafeCancel(m.Entry);
            if (m.Qty == 0)
            {
                SafeCancel(m.Stop);
                SafeCancel(m.Target);
                if (!Live(m.Entry, m.PendE)) { m.WantFlat = false; m.WaitSince = -1; }
                return;
            }
            if (Live(m.Exit, m.PendX)) return;
            SafeCancel(m.Stop);
            SafeCancel(m.Target);
            if (Live(m.Stop, m.PendSL) || Live(m.Target, m.PendTP))   // wait for the cancels to confirm ...
            {
                if (m.WaitSince < 0) m.WaitSince = CurrentBars[0];
                if (CurrentBars[0] - m.WaitSince < 3) return;      // ... but never more than 3 bars
                Print(Name + " " + Times[0][0] + ": " + m.Tag + " cancel not confirmed after 3 bars - exiting anyway.");
            }
            m.WaitSince = -1;
            SendOrder(ref m.PendX, m.Qty > 0 ? OrderAction.Sell : OrderAction.BuyToCover, OrderType.Market,
                      Math.Abs(m.Qty), 0, 0, "", m.Tag + "_X");
        }

        private int RealPosition()
        {
            return Position.MarketPosition == MarketPosition.Long ? Position.Quantity
                 : (Position.MarketPosition == MarketPosition.Short ? -Position.Quantity : 0);
        }

        // Close the REAL strategy position at market, whatever the modules think, and reset them.
        private void ForceFlat(string why)
        {
            if (Live(syncExit, syncPend)) return;
            int actual = RealPosition();
            Print(Name + " " + Times[0][0] + ": FORCED FLAT (" + why + ") - real position " + actual);
            lastMsg = "forced flat: " + why;
            foreach (MRRange rg in mrR)
            {
                for (int k = 0; k < 2; k++) { Orphan(rg.Ord[k]); rg.Ord[k] = null; rg.Pend[k] = -1; rg.SideOpen[k] = false; }
                rg.Active = false;
            }
            foreach (Mod m in mods)
            {
                Orphan(m.Entry); Orphan(m.Stop); Orphan(m.Target); Orphan(m.Exit);
                m.Qty = 0; m.WantFlat = false; m.StopPx = 0; m.TpPx = 0; m.WaitSince = -1;
                m.Entry = null; m.Stop = null; m.Target = null; m.Exit = null;
                m.PendE = m.PendSL = m.PendTP = m.PendX = -1;
            }
            if (actual != 0)
                SendOrder(ref syncPend, actual > 0 ? OrderAction.Sell : OrderAction.BuyToCover, OrderType.Market,
                          Math.Abs(actual), 0, 0, "", "SY_X");
        }

        // cancel an order and stop the modules from reacting to anything it does later
        private void Orphan(Order o)
        {
            if (o == null) return;
            if (!string.IsNullOrEmpty(o.OrderId)) orphans.Add(o.OrderId);
            SafeCancel(o);
        }

        // If the strategy's real position ever differs from the modules' bookkeeping for two
        // bars in a row (any bug, overfill or lost callback), cancel everything, flatten the REAL
        // position at market and reset the modules. Nothing can sit unmanaged any more.
        private void Reconcile()
        {
            int expected = vb.Qty + no.Qty + mr.Qty;
            int actual = RealPosition();
            if (expected == actual) { desyncBars = 0; return; }
            if (Live(syncExit, syncPend)) return;
            if (++desyncBars < 2) return;                       // one bar of grace for in-flight fills
            desyncBars = 0;
            ForceFlat("position desync: real " + actual + " vs modules " + expected
                      + " (VB " + vb.Qty + ", NO " + no.Qty + ", MR " + mr.Qty + ")");
        }

        // =============================================================
        //  DASHBOARD
        // =============================================================
        private string Pos(Mod m)
        {
            return m.Qty > 0 ? "LONG " + m.Qty : (m.Qty < 0 ? "SHORT " + (-m.Qty) : (Busy(m) ? "orders" : "flat"));
        }

        private string MRStatus()
        {
            string s = "";
            for (int r = 0; r < 3; r++)
            {
                MRRange rg = mrR[r];
                string st = !MREnabled(r) ? "off" : (rg.Active ? "armed" : (rg.Done ? "done" : "waiting"));
                s += "  R" + (r + 1) + " " + st;
            }
            return s;
        }

        private void UpdateDashboard(DateTime ct)
        {
            if (State != State.Realtime) return;
            double atr = SessionATR(ct.Date);
            string txt = "ElyseNightORBNT8  " + Instrument.FullName + "   CT " + ct.ToString("HH:mm") + "\n"
                + (EnableVB ? "VaultBreak: " + Pos(vb) + "   trades today " + CountOn(vb, ct.Date) + "/" + VBMaxTrades + "\n" : "")
                + (EnableNO ? "NightORB:   " + Pos(no) + "   bias " + (biasDate == ct.Date ? (bias > 0 ? "LONG" : bias < 0 ? "SHORT" : "none") : "-")
                              + "   ADX " + (NOUseMT5ADX ? adxS : adxNT[0]).ToString("F1") + "\n" : "")
                + (EnableMR ? "MultiRange: " + Pos(mr) + "   trades " + CountOn(mr, mrNYDay) + "/" + MRMaxTrades + MRStatus() + "\n" : "")
                + "Session ATR: " + atr.ToString("F2") + "\n"
                + (Blocked() ? "PAUSED: " + blockReason : "Status: trading") + "\n"
                + "Last: " + lastMsg;
            Draw.TextFixed(this, "ElyseDash", txt, TextPosition.TopLeft, Brushes.White,
                           new SimpleFont("Consolas", 11), Brushes.Transparent, Brushes.Black, 70);
        }

        // =============================================================
        //  PROPERTIES
        // =============================================================
        [Browsable(false)][Display(Name = "Enable VaultBreak", GroupName = "1. Module", Order = 1)]
        public bool EnableVB { get; set; }
        [NinjaScriptProperty][Display(Name = "Enable NightORB", GroupName = "1. Module", Order = 2)]
        public bool EnableNO { get; set; }
        [Browsable(false)][Display(Name = "Enable MultiRange", GroupName = "1. Module", Order = 3)]
        public bool EnableMR { get; set; }

        [NinjaScriptProperty][Display(Name = "Risk mode", GroupName = "2. Risk", Order = 1)]
        public ElyseNORiskMode RiskMode { get; set; }
        [NinjaScriptProperty][Range(1, double.MaxValue)][Display(Name = "Risk per trade ($)", GroupName = "2. Risk", Order = 2)]
        public double RiskDollars { get; set; }
        [NinjaScriptProperty][Range(1, int.MaxValue)][Display(Name = "Fixed contracts", GroupName = "2. Risk", Order = 3)]
        public int FixedQty { get; set; }
        [NinjaScriptProperty][Range(0.01, 100)][Display(Name = "Risk % of capital", GroupName = "2. Risk", Order = 4)]
        public double RiskPercent { get; set; }
        [NinjaScriptProperty][Range(1, double.MaxValue)][Display(Name = "Starting capital (for %)", GroupName = "2. Risk", Order = 5)]
        public double StartCapital { get; set; }
        [NinjaScriptProperty][Range(1, int.MaxValue)][Display(Name = "Max contracts per trade", GroupName = "2. Risk", Order = 6)]
        public int MaxContracts { get; set; }
        [NinjaScriptProperty][Range(1, 10)][Display(Name = "Allow 1 contract up to x risk", GroupName = "2. Risk", Order = 7)]
        public double MinQtyTolerance { get; set; }
        [Browsable(false)][Range(0, 10)][Display(Name = "VaultBreak risk multiplier", GroupName = "2. Risk", Order = 8)]
        public double VBRiskMult { get; set; }
        [NinjaScriptProperty][Range(0, 10)][Display(Name = "NightORB risk multiplier", GroupName = "2. Risk", Order = 9)]
        public double NORiskMult { get; set; }
        [Browsable(false)][Range(0, 10)][Display(Name = "MultiRange risk multiplier", GroupName = "2. Risk", Order = 10)]
        public double MRRiskMult { get; set; }

        [NinjaScriptProperty][Range(0, double.MaxValue)][Display(Name = "Daily loss limit $ (0 = off)", GroupName = "3. Prop rules", Order = 1)]
        public double DailyLossLimit { get; set; }
        [NinjaScriptProperty][Display(Name = "Use flat time", GroupName = "3. Prop rules", Order = 2)]
        public bool UseFlatTime { get; set; }
        [NinjaScriptProperty][Range(0, 2359)][Display(Name = "Flat time (HHMM CT)", GroupName = "3. Prop rules", Order = 3)]
        public int FlatTimeHHMM { get; set; }
        [NinjaScriptProperty][Range(0, 2359)][Display(Name = "Trading day starts (HHMM CT)", GroupName = "3. Prop rules", Order = 4)]
        public int TradingDayStartHHMM { get; set; }

        [NinjaScriptProperty][Range(0, 2359)][Display(Name = "Session anchor (HHMM CT)", GroupName = "4. Session ATR / VWAP", Order = 1)]
        public int AnchorHHMM { get; set; }
        [NinjaScriptProperty][Range(0, 2359)][Display(Name = "ATR session start (HHMM CT)", GroupName = "4. Session ATR / VWAP", Order = 2)]
        public int ATRSessStartHHMM { get; set; }
        [NinjaScriptProperty][Range(0, 2400)][Display(Name = "ATR session end (HHMM CT)", GroupName = "4. Session ATR / VWAP", Order = 3)]
        public int ATRSessEndHHMM { get; set; }
        [NinjaScriptProperty][Range(1, 100)][Display(Name = "ATR period (sessions)", GroupName = "4. Session ATR / VWAP", Order = 4)]
        public int ATRPeriod { get; set; }
        [NinjaScriptProperty][Range(1, 100)][Display(Name = "ATR SMA length", GroupName = "4. Session ATR / VWAP", Order = 5)]
        public int ATRSma { get; set; }

        [Browsable(false)][Range(0, 2359)][Display(Name = "Entry window start (HHMM CT)", GroupName = "5. VaultBreak", Order = 1)]
        public int VBStartHHMM { get; set; }
        [Browsable(false)][Range(0, 2359)][Display(Name = "Entry window end + time exit (HHMM CT)", GroupName = "5. VaultBreak", Order = 2)]
        public int VBEndHHMM { get; set; }
        [Browsable(false)][Range(0, 10)][Display(Name = "Noise multiplier (x session ATR)", GroupName = "5. VaultBreak", Order = 3)]
        public double VBNoiseMult { get; set; }
        [Browsable(false)][Display(Name = "Require close above VWAP", GroupName = "5. VaultBreak", Order = 4)]
        public bool VBUseVWAP { get; set; }
        [Browsable(false)][Range(0.25, 10000)][Display(Name = "Target (points)", GroupName = "5. VaultBreak", Order = 5)]
        public double VBTargetPts { get; set; }
        [Browsable(false)][Range(0.25, 10000)][Display(Name = "Stop (points)", GroupName = "5. VaultBreak", Order = 6)]
        public double VBStopPts { get; set; }
        [Browsable(false)][Range(1, 20)][Display(Name = "Max trades per day", GroupName = "5. VaultBreak", Order = 7)]
        public int VBMaxTrades { get; set; }

        [NinjaScriptProperty][Range(0, 2359)][Display(Name = "Overnight range start (HHMM CT, prev day)", GroupName = "6. NightORB", Order = 1)]
        public int NOOvernightStartHHMM { get; set; }
        [NinjaScriptProperty][Range(0, 2359)][Display(Name = "Overnight range end = cash open (HHMM CT)", GroupName = "6. NightORB", Order = 2)]
        public int NOOvernightEndHHMM { get; set; }
        [NinjaScriptProperty][Range(1, 120)][Display(Name = "Opening range minutes", GroupName = "6. NightORB", Order = 3)]
        public int NOORMinutes { get; set; }
        [NinjaScriptProperty][Range(0.05, 0.5)][Display(Name = "Bias fraction (top/bottom)", GroupName = "6. NightORB", Order = 4)]
        public double NOBiasFrac { get; set; }
        [NinjaScriptProperty][Range(0, 2359)][Display(Name = "Time exit (HHMM CT)", GroupName = "6. NightORB", Order = 5)]
        public int NOExitHHMM { get; set; }
        [NinjaScriptProperty][Range(2, 100)][Display(Name = "ADX period (15-min)", GroupName = "6. NightORB", Order = 6)]
        public int NOADXPeriod { get; set; }
        [NinjaScriptProperty][Range(0, 100)][Display(Name = "ADX minimum", GroupName = "6. NightORB", Order = 7)]
        public double NOADXMin { get; set; }
        [NinjaScriptProperty][Display(Name = "Use MT5-style ADX (as backtested)", GroupName = "6. NightORB", Order = 8)]
        public bool NOUseMT5ADX { get; set; }
        [NinjaScriptProperty][Range(0.01, 10)][Display(Name = "Stop (x session ATR)", GroupName = "6. NightORB", Order = 9)]
        public double NOStopATRMult { get; set; }
        [NinjaScriptProperty][Range(0.1, 20)][Display(Name = "Target (x stop)", GroupName = "6. NightORB", Order = 10)]
        public double NORR { get; set; }
        [NinjaScriptProperty][Display(Name = "Allow longs", GroupName = "6. NightORB", Order = 11)]
        public bool NOAllowLong { get; set; }
        [NinjaScriptProperty][Display(Name = "Allow shorts", GroupName = "6. NightORB", Order = 12)]
        public bool NOAllowShort { get; set; }
        [NinjaScriptProperty][Range(1, 10)][Display(Name = "Max trades per day", GroupName = "6. NightORB", Order = 13)]
        public int NOMaxTrades { get; set; }

        [Browsable(false)][Range(1, 600)][Display(Name = "Range candle length (minutes, 60 = 1 hour)", GroupName = "7. MultiRange", Order = 1)]
        public int MRRangeMinutes { get; set; }
        [Browsable(false)][Display(Name = "Stop loss", GroupName = "7. MultiRange", Order = 2)]
        public ElyseNOMRStop MRStopMode { get; set; }
        [Browsable(false)][Range(0, 20)][Display(Name = "Target (x risk, 0 = none)", GroupName = "7. MultiRange", Order = 3)]
        public double MRRR { get; set; }
        [Browsable(false)][Range(1, 10)][Display(Name = "Max trades per day (all ranges)", GroupName = "7. MultiRange", Order = 4)]
        public int MRMaxTrades { get; set; }
        [Browsable(false)][Display(Name = "Range 1 on", GroupName = "7. MultiRange", Order = 5)]
        public bool MREnable1 { get; set; }
        [Browsable(false)][Range(0, 2359)][Display(Name = "Range 1 start (HHMM NY)", GroupName = "7. MultiRange", Order = 6)]
        public int MRRange1HHMM { get; set; }
        [Browsable(false)][Display(Name = "Range 2 on", GroupName = "7. MultiRange", Order = 7)]
        public bool MREnable2 { get; set; }
        [Browsable(false)][Range(0, 2359)][Display(Name = "Range 2 start (HHMM NY)", GroupName = "7. MultiRange", Order = 8)]
        public int MRRange2HHMM { get; set; }
        [Browsable(false)][Display(Name = "Range 3 on", GroupName = "7. MultiRange", Order = 9)]
        public bool MREnable3 { get; set; }
        [Browsable(false)][Range(0, 2359)][Display(Name = "Range 3 start (HHMM NY)", GroupName = "7. MultiRange", Order = 10)]
        public int MRRange3HHMM { get; set; }
        [Browsable(false)][Display(Name = "Direction (longs + shorts / longs only)", GroupName = "7. MultiRange", Order = 11)]
        public ElyseNOMRDir MRDirection { get; set; }
        [Browsable(false)][Display(Name = "Use stop-distance filter", GroupName = "7. MultiRange", Order = 13)]
        public bool MRUseSlFilter { get; set; }
        [Browsable(false)][Range(0, double.MaxValue)][Display(Name = "Min stop distance (ticks)", GroupName = "7. MultiRange", Order = 14)]
        public double MRMinSlTicks { get; set; }
        [Browsable(false)][Range(1, double.MaxValue)][Display(Name = "Max stop distance (ticks)", GroupName = "7. MultiRange", Order = 15)]
        public double MRMaxSlTicks { get; set; }
        [Browsable(false)][Display(Name = "Use custom order expiry", GroupName = "7. MultiRange", Order = 16)]
        public bool MRUseExpiry { get; set; }
        [Browsable(false)][Range(0, 2359)][Display(Name = "Order expiry (HHMM NY)", GroupName = "7. MultiRange", Order = 17)]
        public int MRExpiryHHMM { get; set; }
        [Browsable(false)][Range(0, 1440)][Display(Name = "Order lifetime after arming (minutes, 0 = until expiry/flat)", GroupName = "7. MultiRange", Order = 18)]
        public int MROrderLifeMin { get; set; }
        [Browsable(false)][Display(Name = "Range candle: starts or ends at the range time", GroupName = "7. MultiRange", Order = 19)]
        public ElyseNOMRAnchor MRAnchor { get; set; }
        [Browsable(false)][Display(Name = "Time zone for range times", GroupName = "7. MultiRange", Order = 20)]
        public ElyseNOMRZone MRZone { get; set; }
        [Browsable(false)][Range(-14, 14)][Display(Name = "Fixed UTC offset hours (if selected, no DST)", GroupName = "7. MultiRange", Order = 21)]
        public double MRFixedOffsetHours { get; set; }

        [Browsable(false)][Display(Name = "Sizing mode", GroupName = "7b. MultiRange contract sizing", Order = 1)]
        public ElyseNOMRSizing MRSizing { get; set; }
        [Browsable(false)][Range(1, double.MaxValue)][Display(Name = "Fixed cash risk $ per trade", GroupName = "7b. MultiRange contract sizing", Order = 2)]
        public double MRCashRisk { get; set; }
        [Browsable(false)][Range(1, int.MaxValue)][Display(Name = "Contracts per trade (fixed mode)", GroupName = "7b. MultiRange contract sizing", Order = 3)]
        public int MRContracts { get; set; }
        [Browsable(false)][Range(1, int.MaxValue)][Display(Name = "Minimum contracts (cash mode, else skip)", GroupName = "7b. MultiRange contract sizing", Order = 4)]
        public int MRMinContracts { get; set; }
        [Browsable(false)][Range(1, int.MaxValue)][Display(Name = "Maximum contracts (cash mode)", GroupName = "7b. MultiRange contract sizing", Order = 5)]
        public int MRMaxContracts { get; set; }
        [Browsable(false)][Range(0, double.MaxValue)][Display(Name = "Margin per contract $ (0 = no cap)", GroupName = "7b. MultiRange contract sizing", Order = 6)]
        public double MRMarginPerContract { get; set; }

        [Display(Name = "Show levels + dashboard", GroupName = "8. Visuals", Order = 1)]
        public bool ShowVisuals { get; set; }
        [Display(Name = "Print every order event (debug)", GroupName = "8. Visuals", Order = 2)]
        public bool DebugOrders { get; set; }
        [Browsable(false)][Display(Name = "Print each MultiRange range candle", GroupName = "8. Visuals", Order = 3)]
        public bool LogMRRanges { get; set; }
    }
}
