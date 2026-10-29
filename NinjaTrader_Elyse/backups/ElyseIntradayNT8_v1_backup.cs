// =====================================================================
//  ElyseIntradayNT8.cs  -  NinjaTrader 8 strategy (NinjaScript, C#)
//
//  Port of three intraday modules from the MT5 "nas & gold" portfolio:
//    VB  VaultBreak   - NQ/MNQ, M30, long only, noise level + VWAP, 40/75 pt
//    NO  NightORB     - NQ/MNQ, M15, overnight bias + 15-min opening range
//    RJ  Range6J      - 6J (yen) Tokyo range breakout, stop orders, OCO
//
//  Chart: 1-MINUTE primary series (required). The strategy adds its own
//  15-minute and 30-minute series (multi-timeframe).
//  All rule times are US CENTRAL (CT); bar times are converted from your
//  NinjaTrader time zone automatically, DST included.
//
//  Run VB + NO on an NQ or MNQ chart. Run RJ on its own 6J chart
//  (a second instance). RJ cannot share an instance with VB/NO because
//  one NinjaTrader strategy has one net position per instrument.
//
//  Prop guards: daily loss limit (trading day starts 17:00 CT) and a
//  hard flat time (default 15:55 CT) - no overnight holds.
//
//  Install: NinjaScript Editor > Strategies > right-click > New, or
//  copy this file to Documents\NinjaTrader 8\bin\Custom\Strategies\
//  and press F5 in the NinjaScript Editor to compile.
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
    public enum ElyseRiskMode { FixedDollar, FixedContracts, PercentOfCapital }

    public class ElyseIntradayNT8 : Strategy
    {
        // =============================================================
        //  MODULE STATE
        // =============================================================
        private class Mod
        {
            public string Tag;
            public Order Entry, EntryL, EntryS, Stop, Target, Exit;
            public int Qty;                          // signed open quantity: + long, - short
            public double SlDist, TpDist;            // distances from the fill (VB / NO)
            public bool UseLevel;                    // RJ: stop is an absolute price level
            public double SlLevelL, SlLevelS;        // RJ stop levels for a long / short fill
            public double StopPx, TpPx;              // live protective prices
            public bool WantFlat;
            public DateTime EntryDay;                // CT date (VB/NO) or session date (RJ) of the open trade
            public DateTime CountDay;
            public int Count;                        // entries on CountDay
            public int OcoSeq;
            public Mod(string tag) { Tag = tag; }
        }

        private Mod vb, no, rj;
        private readonly Dictionary<string, int> filledMap = new Dictionary<string, int>();
        private List<Mod> mods;

        // ---- time ----
        private TimeZoneInfo ctZone, localZone;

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
        private double pdiS, ndiS, adxS;           // MT5-style ADX state on the 15-min series
        private Indicators.ADX adxNT;

        // ---- Range6J ----
        private DateTime rjDay = DateTime.MinValue;
        private double rjHi, rjLo;
        private HashSet<int> rjBuckets = new HashSet<int>();
        private bool rjPlaced, rjClosed;
        private DateTime rjRangeStartLocal;

        // ---- prop guards ----
        private DateTime tradeDay = DateTime.MinValue;
        private double dayBaseline;
        private bool lossBlocked, flatBlocked;
        private string blockReason = "";

        private bool badSetup;
        private string lastMsg = "-";

        // =============================================================
        //  LIFECYCLE
        // =============================================================
        protected override void OnStateChange()
        {
            if (State == State.SetDefaults)
            {
                Description                  = "VaultBreak + NightORB (NQ/MNQ) and Range6J (6J) - port of the MT5 portfolio modules";
                Name                         = "ElyseIntradayNT8";
                Calculate                    = Calculate.OnBarClose;
                IsUnmanaged                  = true;
                IsExitOnSessionCloseStrategy = false;   // the strategy flattens itself at FlatTime
                BarsRequiredToTrade          = 0;
                IsInstantiatedOnEachOptimizationIteration = true;
                TraceOrders                  = false;

                EnableVB = true; EnableNO = true; EnableRJ = false;

                RiskMode = ElyseRiskMode.FixedDollar; RiskDollars = 300; FixedQty = 1; RiskPercent = 0.5;
                StartCapital = 50000; MaxContracts = 10; MinQtyTolerance = 1.5;
                VBRiskMult = 1.0; NORiskMult = 1.5; RJRiskMult = 1.0;

                DailyLossLimit = 1000; UseFlatTime = true; FlatTimeHHMM = 1555; TradingDayStartHHMM = 1700;

                AnchorHHMM = 0; ATRSessStartHHMM = 0; ATRSessEndHHMM = 1600; ATRPeriod = 14; ATRSma = 15;

                VBStartHHMM = 1000; VBEndHHMM = 1430; VBNoiseMult = 0.30; VBUseVWAP = true;
                VBTargetPts = 40; VBStopPts = 75; VBMaxTrades = 3;

                NOOvernightStartHHMM = 2300; NOOvernightEndHHMM = 830; NOORMinutes = 15; NOBiasFrac = 0.3333;
                NOExitHHMM = 1430; NOADXPeriod = 14; NOADXMin = 20; NOUseMT5ADX = true;
                NOStopATRMult = 0.30; NORR = 3.0; NOAllowLong = true; NOAllowShort = true; NOMaxTrades = 1;

                RJDayStartHHMM = 1700; RJRangeStartMin = 300; RJRangeEndMin = 600; RJCloseMin = 1140;
                RJOffsetTicks = 0; RJStopRange = 1.0; RJMarketIfBeyond = true;

                ShowVisuals = true;
            }
            else if (State == State.Configure)
            {
                AddDataSeries(BarsPeriodType.Minute, 15);   // BarsInProgress 1 - NightORB
                AddDataSeries(BarsPeriodType.Minute, 30);   // BarsInProgress 2 - VaultBreak
            }
            else if (State == State.DataLoaded)
            {
                try { ctZone = TimeZoneInfo.FindSystemTimeZoneById("Central Standard Time"); }
                catch { ctZone = null; }
                localZone = Core.Globals.GeneralOptions.TimeZoneInfo;

                vb = new Mod("VB"); no = new Mod("NO"); rj = new Mod("RJ");
                mods = new List<Mod> { vb, no, rj };
                adxNT = ADX(BarsArray[1], NOADXPeriod);

                badSetup = false;
                if (ctZone == null) { badSetup = true; Print(Name + ": Windows time zone 'Central Standard Time' not found."); }
                if (BarsPeriod.BarsPeriodType != BarsPeriodType.Minute || BarsPeriod.Value != 1)
                { badSetup = true; Print(Name + ": the chart must be a 1-MINUTE chart. Strategy idle."); }
                if (EnableRJ && (EnableVB || EnableNO))
                { badSetup = true; Print(Name + ": run Range6J in its own instance (6J chart). Turn RJ off here, or VB and NO off."); }
            }
            else if (State == State.Realtime)
            {
                foreach (Mod m in mods)
                {
                    if (m.Entry  != null) m.Entry  = GetRealtimeOrder(m.Entry);
                    if (m.EntryL != null) m.EntryL = GetRealtimeOrder(m.EntryL);
                    if (m.EntryS != null) m.EntryS = GetRealtimeOrder(m.EntryS);
                    if (m.Stop   != null) m.Stop   = GetRealtimeOrder(m.Stop);
                    if (m.Target != null) m.Target = GetRealtimeOrder(m.Target);
                    if (m.Exit   != null) m.Exit   = GetRealtimeOrder(m.Exit);
                }
            }
        }

        // =============================================================
        //  TIME HELPERS
        // =============================================================
        private DateTime ToCT(DateTime t)
        {
            try { return TimeZoneInfo.ConvertTime(DateTime.SpecifyKind(t, DateTimeKind.Unspecified), localZone, ctZone); }
            catch { return t; }
        }
        private DateTime FromCT(DateTime ct)
        {
            try { return TimeZoneInfo.ConvertTime(DateTime.SpecifyKind(ct, DateTimeKind.Unspecified), ctZone, localZone); }
            catch { return ct; }
        }
        private static int Mins(DateTime t) { return t.Hour * 60 + t.Minute; }
        private static int HM(int hhmm) { return (hhmm / 100) * 60 + (hhmm % 100); }

        // trading / RJ session date: the day that starts at dayStart CT
        private DateTime SessDate(DateTime ct, int dayStartMin) { return ct.AddMinutes(-dayStartMin).Date; }
        private int SessMin(DateTime ct, int dayStartMin) { return (Mins(ct) - dayStartMin + 1440) % 1440; }

        // =============================================================
        //  BAR UPDATE
        // =============================================================
        protected override void OnBarUpdate()
        {
            if (badSetup) return;
            if (CurrentBars[0] < 1 || CurrentBars[1] < 1 || CurrentBars[2] < 1) return;

            if (BarsInProgress == 0) OnMinute();
            else if (BarsInProgress == 1) OnM15();
            else if (BarsInProgress == 2) OnM30();
        }

        // ---------------- 1-minute: data, exits, guards, Range6J ----------------
        private void OnMinute()
        {
            DateTime closeCT = ToCT(Times[0][0]);
            DateTime openCT  = closeCT.AddMinutes(-1);
            int om = Mins(openCT), cm = Mins(closeCT);

            UpdateSessionATR(openCT, om);
            UpdateVWAPandOpen(openCT, om);
            UpdateNightORB(openCT, om);
            if (EnableRJ) UpdateRange6J(openCT, closeCT);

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
                    lossBlocked = true; blockReason = "daily loss limit";
                    Print(Name + " " + Times[0][0] + ": daily loss limit hit (" + pnl.ToString("F2") + ") - flat until the next trading day.");
                    foreach (Mod m in mods) Flatten(m, "daily loss limit");
                }
            }
            if (UseFlatTime)
            {
                int flatMin = HM(FlatTimeHHMM);
                bool inFlat = (flatMin < tdStart) ? (cm >= flatMin && cm < tdStart) : (cm >= flatMin || cm < tdStart);
                if (inFlat && !flatBlocked)
                {
                    flatBlocked = true; if (blockReason == "") blockReason = "flat time";
                    foreach (Mod m in mods) Flatten(m, "flat time");
                }
                else if (!inFlat && flatBlocked && !lossBlocked) { flatBlocked = false; blockReason = ""; }
            }

            // ---- module time exits ----
            if (EnableVB && (Busy(vb)) && (cm >= HM(VBEndHHMM) || vb.EntryDay != closeCT.Date)) Flatten(vb, "VB time exit");
            if (EnableNO && (Busy(no)) && (cm >= HM(NOExitHHMM) || no.EntryDay != closeCT.Date)) Flatten(no, "NO time exit");

            // ---- safety net: finish pending flattens, keep protection in place ----
            foreach (Mod m in mods) { TryFlat(m); EnsureProtection(m); }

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

        // Wilder ATR over completed CT sessions, then a simple average of the last ATRSma values (MT5 CSessionATR)
        private double SessionATR(DateTime today)
        {
            if (today == atrCacheDate && atrCacheVal > 0) return atrCacheVal;
            int need = ATRPeriod + ATRSma + 1;
            // sessions strictly before today (the running session is not in the list yet)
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

        private void UpdateRange6J(DateTime openCT, DateTime closeCT)
        {
            int ds = HM(RJDayStartHHMM);
            DateTime sd = SessDate(openCT, ds);
            int sm = SessMin(openCT, ds);
            if (sd != rjDay)
            {
                if (Busy(rj)) Flatten(rj, "RJ left over from the previous session");
                rjDay = sd; rjPlaced = false; rjClosed = false; rjBuckets.Clear(); rjHi = 0; rjLo = 0;
            }
            if (sm >= RJRangeStartMin && sm < RJRangeEndMin)
            {
                if (rjBuckets.Count == 0) { rjHi = Highs[0][0]; rjLo = Lows[0][0]; rjRangeStartLocal = Times[0][0].AddMinutes(-1); }
                else { rjHi = Math.Max(rjHi, Highs[0][0]); rjLo = Math.Min(rjLo, Lows[0][0]); }
                rjBuckets.Add(sm / 5);
            }
            int closeSm = sm + 1;                          // minute at which this bar closed
            if (!rjClosed && closeSm >= RJCloseMin)
            {
                rjClosed = true;
                if (Busy(rj)) Flatten(rj, "RJ auto close");
                return;
            }
            if (!rjPlaced && !rjClosed && closeSm >= RJRangeEndMin)
            {
                rjPlaced = true;
                if (!Blocked()) PlaceRange6J(closeCT);
            }
        }

        private void PlaceRange6J(DateTime closeCT)
        {
            int needBuckets = Math.Max(6, (RJRangeEndMin - RJRangeStartMin) / 10);
            if (rjBuckets.Count < needBuckets) { lastMsg = "RJ: not enough data in the range window"; return; }
            double size = rjHi - rjLo;
            if (size <= 0) return;

            double tick = TickSize;
            double off = RJOffsetTicks * tick, slD = size * RJStopRange;
            double buyE  = Instrument.MasterInstrument.RoundToTickSize(rjHi + off);
            double sellE = Instrument.MasterInstrument.RoundToTickSize(rjLo - off);
            double buySL = Instrument.MasterInstrument.RoundToTickSize(buyE - slD);
            double sellSL = Instrument.MasterInstrument.RoundToTickSize(sellE + slD);
            double ask = GetCurrentAsk(0), bid = GetCurrentBid(0);
            bool up = ask >= buyE, dn = bid <= sellE;

            int qty = CalcQty(slD, RJRiskMult);
            if (qty < 1) { lastMsg = "RJ: risk too small for 1 contract"; return; }

            rj.UseLevel = true; rj.SlLevelL = buySL; rj.SlLevelS = sellSL; rj.TpDist = 0; rj.WantFlat = false;
            rj.EntryDay = rjDay;

            if (ShowVisuals)
                Draw.Rectangle(this, "RJR" + rjDay.ToString("yyyyMMdd"), false, rjRangeStartLocal, rjHi,
                               Times[0][0], rjLo, Brushes.MediumPurple, Brushes.MediumPurple, 10);

            if (up && !dn)
            {
                if (RJMarketIfBeyond && buySL < bid - tick) { rj.Entry = SubmitOrderUnmanaged(0, OrderAction.Buy, OrderType.Market, qty, 0, 0, "", "RJ_E"); }
            }
            else if (dn && !up)
            {
                if (RJMarketIfBeyond && sellSL > ask + tick) { rj.Entry = SubmitOrderUnmanaged(0, OrderAction.SellShort, OrderType.Market, qty, 0, 0, "", "RJ_E"); }
            }
            else if (!up && !dn)
            {
                string oco = "RJENT_" + rjDay.ToString("yyyyMMdd") + "_" + (++rj.OcoSeq);
                if (buyE > ask + tick)  rj.EntryL = SubmitOrderUnmanaged(0, OrderAction.Buy, OrderType.StopMarket, qty, 0, buyE, oco, "RJ_EL");
                if (sellE < bid - tick) rj.EntryS = SubmitOrderUnmanaged(0, OrderAction.SellShort, OrderType.StopMarket, qty, 0, sellE, oco, "RJ_ES");
                lastMsg = "RJ stops " + sellE + " / " + buyE + " x" + qty;
            }
        }

        // =============================================================
        //  ORDERS (unmanaged)
        // =============================================================
        private static bool IsActive(Order o)
        {
            return o != null && o.OrderState != OrderState.Filled && o.OrderState != OrderState.Cancelled
                   && o.OrderState != OrderState.Rejected && o.OrderState != OrderState.Unknown;
        }
        private static bool CanCancel(Order o)
        {
            return IsActive(o) && o.OrderState != OrderState.CancelPending && o.OrderState != OrderState.CancelSubmitted;
        }
        private bool Busy(Mod m) { return m.Qty != 0 || IsActive(m.Entry) || IsActive(m.EntryL) || IsActive(m.EntryS); }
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
            if (RiskMode == ElyseRiskMode.FixedContracts) q = FixedQty;
            else
            {
                double risk = (RiskMode == ElyseRiskMode.FixedDollar)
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
            m.UseLevel = false; m.SlDist = slDist; m.TpDist = tpDist; m.WantFlat = false; m.EntryDay = day;
            m.Entry = SubmitOrderUnmanaged(0, isLong ? OrderAction.Buy : OrderAction.SellShort, OrderType.Market, qty, 0, 0, "", m.Tag + "_E");
            lastMsg = m.Tag + (isLong ? " BUY x" : " SELL x") + qty;
        }

        private Mod ModOf(string name)
        {
            if (string.IsNullOrEmpty(name) || name.Length < 4 || name[2] != '_') return null;
            string t = name.Substring(0, 2);
            if (t == "VB") return vb;
            if (t == "NO") return no;
            if (t == "RJ") return rj;
            return null;
        }

        protected override void OnOrderUpdate(Order order, double limitPrice, double stopPrice, int quantity, int filled,
                                              double averageFillPrice, OrderState orderState, DateTime time,
                                              ErrorCode error, string comment)
        {
            Mod m = ModOf(order.Name);
            if (m == null) return;
            string suf = order.Name.Substring(3);
            bool term = orderState == OrderState.Filled || orderState == OrderState.Cancelled || orderState == OrderState.Rejected;

            // 1) keep references current (a late callback of an OLD order never overwrites the current one)
            switch (suf)
            {
                case "E":  m.Entry  = Track(m.Entry,  order, term); break;
                case "EL": m.EntryL = Track(m.EntryL, order, term); break;
                case "ES": m.EntryS = Track(m.EntryS, order, term); break;
                case "SL": m.Stop   = Track(m.Stop,   order, term); break;
                case "TP": m.Target = Track(m.Target, order, term); break;
                case "X":  m.Exit   = Track(m.Exit,   order, term); break;
            }

            // 2) apply NEW fills only (per order id), in the same callback as the reference update
            int prev = 0;
            filledMap.TryGetValue(order.OrderId, out prev);
            int delta = filled - prev;
            if (delta > 0)
            {
                filledMap[order.OrderId] = filled;
                bool isEntry = suf == "E" || suf == "EL" || suf == "ES";
                if (isEntry) OnEntryFill(m, order, delta, averageFillPrice);
                else OnExitFill(m, order, delta);
            }
            if (term && filledMap.Count > 500) filledMap.Remove(order.OrderId);

            // 3) rejections
            if (orderState == OrderState.Rejected)
            {
                Print(Name + " " + time + ": " + order.Name + " REJECTED " + error + " " + comment);
                if (suf == "SL" || suf == "TP") m.WantFlat = true;      // never sit without protection
            }
            if ((orderState == OrderState.Cancelled || orderState == OrderState.Rejected) && m.WantFlat) TryFlat(m);
        }

        private static Order Track(Order current, Order upd, bool term)
        {
            bool same = current == null || current.OrderId == upd.OrderId;
            if (term) return same ? null : current;
            if (same || !IsActive(current)) return upd;
            return current;
        }

        private void OnEntryFill(Mod m, Order order, int delta, double avgPx)
        {
            bool isLong = order.OrderAction == OrderAction.Buy;
            bool first = m.Qty == 0;
            m.Qty += isLong ? delta : -delta;
            if (first)
            {
                if (m.CountDay != m.EntryDay) { m.CountDay = m.EntryDay; m.Count = 0; }
                m.Count++;
                double px = avgPx;
                double sl = m.UseLevel ? (isLong ? m.SlLevelL : m.SlLevelS) : (isLong ? px - m.SlDist : px + m.SlDist);
                m.StopPx = Instrument.MasterInstrument.RoundToTickSize(sl);
                m.TpPx = m.TpDist > 0 ? Instrument.MasterInstrument.RoundToTickSize(isLong ? px + m.TpDist : px - m.TpDist) : 0;
            }
            if (m.WantFlat) { TryFlat(m); return; }
            EnsureProtection(m);
        }

        private void OnExitFill(Mod m, Order order, int delta)
        {
            if (order.OrderAction == OrderAction.Sell) m.Qty -= delta;       // closing a long
            else m.Qty += delta;                                            // BuyToCover closing a short
            if (m.Qty == 0)
            {
                m.WantFlat = false;
                if (CanCancel(m.Stop))   CancelOrder(m.Stop);                  // OCO normally does this already
                if (CanCancel(m.Target)) CancelOrder(m.Target);
                return;
            }
            if (m.WantFlat) TryFlat(m); else EnsureProtection(m);
        }

        // stop (+ target) sized to the open quantity, one OCO group per set
        private void EnsureProtection(Mod m)
        {
            if (m.Qty == 0 || m.WantFlat || IsActive(m.Exit)) return;
            int q = Math.Abs(m.Qty);
            bool isLong = m.Qty > 0;

            if (!IsActive(m.Stop))
            {
                if (IsActive(m.Target)) { if (CanCancel(m.Target)) CancelOrder(m.Target); return; }   // resubmit both together once it is gone
                double bid = GetCurrentBid(0), ask = GetCurrentAsk(0);
                bool valid = isLong ? m.StopPx < bid : m.StopPx > ask;
                if (m.StopPx <= 0 || !valid)
                {
                    Print(Name + ": " + m.Tag + " stop " + m.StopPx + " is already through the market - closing.");
                    m.WantFlat = true; TryFlat(m); return;
                }
                string oco = m.Tag + "OCO_" + Times[0][0].ToString("yyyyMMddHHmmss") + "_" + (++m.OcoSeq);
                m.Stop = SubmitOrderUnmanaged(0, isLong ? OrderAction.Sell : OrderAction.BuyToCover, OrderType.StopMarket,
                                              q, 0, m.StopPx, oco, m.Tag + "_SL");
                if (m.TpPx > 0)
                {
                    m.Target = SubmitOrderUnmanaged(0, isLong ? OrderAction.Sell : OrderAction.BuyToCover, OrderType.Limit,
                                                    q, m.TpPx, 0, oco, m.Tag + "_TP");
                }
                return;
            }
            if (m.Stop.Filled == 0 && m.Stop.Quantity != q && m.Stop.OrderState != OrderState.ChangePending)
                ChangeOrder(m.Stop, q, 0, m.Stop.StopPrice);
            if (IsActive(m.Target) && m.Target.Filled == 0 && m.Target.Quantity != q && m.Target.OrderState != OrderState.ChangePending)
                ChangeOrder(m.Target, q, m.Target.LimitPrice, 0);
        }

        private void Flatten(Mod m, string why)
        {
            if (!Busy(m) && !IsActive(m.Stop) && !IsActive(m.Target)) return;
            m.WantFlat = true;
            lastMsg = m.Tag + ": " + why;
            TryFlat(m);
        }

        // cancel working orders, then exit the remaining quantity at market
        private void TryFlat(Mod m)
        {
            if (!m.WantFlat) return;
            if (CanCancel(m.Entry))  CancelOrder(m.Entry);
            if (CanCancel(m.EntryL)) CancelOrder(m.EntryL);
            if (CanCancel(m.EntryS)) CancelOrder(m.EntryS);
            if (m.Qty == 0)
            {
                if (CanCancel(m.Stop))   CancelOrder(m.Stop);
                if (CanCancel(m.Target)) CancelOrder(m.Target);
                if (!IsActive(m.Entry) && !IsActive(m.EntryL) && !IsActive(m.EntryS)) m.WantFlat = false;
                return;
            }
            if (IsActive(m.Exit)) return;
            if (CanCancel(m.Stop))   CancelOrder(m.Stop);
            if (CanCancel(m.Target)) CancelOrder(m.Target);
            if (IsActive(m.Stop) || IsActive(m.Target)) return;     // wait for the cancels to confirm
            m.Exit = SubmitOrderUnmanaged(0, m.Qty > 0 ? OrderAction.Sell : OrderAction.BuyToCover, OrderType.Market,
                                          Math.Abs(m.Qty), 0, 0, "", m.Tag + "_X");
        }

        // =============================================================
        //  DASHBOARD
        // =============================================================
        private string Pos(Mod m)
        {
            return m.Qty > 0 ? "LONG " + m.Qty : (m.Qty < 0 ? "SHORT " + (-m.Qty) : (Busy(m) ? "orders" : "flat"));
        }

        private void UpdateDashboard(DateTime ct)
        {
            if (State != State.Realtime) return;
            double atr = SessionATR(ct.Date);
            string txt = "ElyseIntradayNT8  " + Instrument.FullName + "   CT " + ct.ToString("HH:mm") + "\n"
                + (EnableVB ? "VaultBreak: " + Pos(vb) + "   trades today " + CountOn(vb, ct.Date) + "/" + VBMaxTrades + "\n" : "")
                + (EnableNO ? "NightORB:   " + Pos(no) + "   bias " + (biasDate == ct.Date ? (bias > 0 ? "LONG" : bias < 0 ? "SHORT" : "none") : "-")
                              + "   ADX " + (NOUseMT5ADX ? adxS : adxNT[0]).ToString("F1") + "\n" : "")
                + (EnableRJ ? "Range6J:    " + Pos(rj) + (rjPlaced ? "   range " + rjLo + " - " + rjHi : "") + "\n" : "")
                + "Session ATR: " + atr.ToString("F2") + "\n"
                + (Blocked() ? "PAUSED: " + blockReason : "Status: trading") + "\n"
                + "Last: " + lastMsg;
            Draw.TextFixed(this, "ElyseDash", txt, TextPosition.TopLeft, Brushes.White,
                           new SimpleFont("Consolas", 11), Brushes.Transparent, Brushes.Black, 70);
        }

        // =============================================================
        //  PROPERTIES
        // =============================================================
        [NinjaScriptProperty][Display(Name = "Enable VaultBreak (NQ/MNQ)", GroupName = "1. Modules", Order = 1)]
        public bool EnableVB { get; set; }
        [NinjaScriptProperty][Display(Name = "Enable NightORB (NQ/MNQ)", GroupName = "1. Modules", Order = 2)]
        public bool EnableNO { get; set; }
        [NinjaScriptProperty][Display(Name = "Enable Range6J (6J chart, own instance)", GroupName = "1. Modules", Order = 3)]
        public bool EnableRJ { get; set; }

        [NinjaScriptProperty][Display(Name = "Risk mode", GroupName = "2. Risk", Order = 1)]
        public ElyseRiskMode RiskMode { get; set; }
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
        [NinjaScriptProperty][Range(0, 10)][Display(Name = "VaultBreak risk multiplier", GroupName = "2. Risk", Order = 8)]
        public double VBRiskMult { get; set; }
        [NinjaScriptProperty][Range(0, 10)][Display(Name = "NightORB risk multiplier", GroupName = "2. Risk", Order = 9)]
        public double NORiskMult { get; set; }
        [NinjaScriptProperty][Range(0, 10)][Display(Name = "Range6J risk multiplier", GroupName = "2. Risk", Order = 10)]
        public double RJRiskMult { get; set; }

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

        [NinjaScriptProperty][Range(0, 2359)][Display(Name = "Entry window start (HHMM CT)", GroupName = "5. VaultBreak", Order = 1)]
        public int VBStartHHMM { get; set; }
        [NinjaScriptProperty][Range(0, 2359)][Display(Name = "Entry window end + time exit (HHMM CT)", GroupName = "5. VaultBreak", Order = 2)]
        public int VBEndHHMM { get; set; }
        [NinjaScriptProperty][Range(0, 10)][Display(Name = "Noise multiplier (x session ATR)", GroupName = "5. VaultBreak", Order = 3)]
        public double VBNoiseMult { get; set; }
        [NinjaScriptProperty][Display(Name = "Require close above VWAP", GroupName = "5. VaultBreak", Order = 4)]
        public bool VBUseVWAP { get; set; }
        [NinjaScriptProperty][Range(0.25, 10000)][Display(Name = "Target (points)", GroupName = "5. VaultBreak", Order = 5)]
        public double VBTargetPts { get; set; }
        [NinjaScriptProperty][Range(0.25, 10000)][Display(Name = "Stop (points)", GroupName = "5. VaultBreak", Order = 6)]
        public double VBStopPts { get; set; }
        [NinjaScriptProperty][Range(1, 20)][Display(Name = "Max trades per day", GroupName = "5. VaultBreak", Order = 7)]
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

        [NinjaScriptProperty][Range(0, 2359)][Display(Name = "CME day start (HHMM CT)", GroupName = "7. Range6J", Order = 1)]
        public int RJDayStartHHMM { get; set; }
        [NinjaScriptProperty][Range(0, 1439)][Display(Name = "Range start (min after day start)", GroupName = "7. Range6J", Order = 2)]
        public int RJRangeStartMin { get; set; }
        [NinjaScriptProperty][Range(1, 1439)][Display(Name = "Range end = order time (min)", GroupName = "7. Range6J", Order = 3)]
        public int RJRangeEndMin { get; set; }
        [NinjaScriptProperty][Range(1, 1439)][Display(Name = "Auto close (min after day start)", GroupName = "7. Range6J", Order = 4)]
        public int RJCloseMin { get; set; }
        [NinjaScriptProperty][Range(0, 1000)][Display(Name = "Entry offset (ticks)", GroupName = "7. Range6J", Order = 5)]
        public int RJOffsetTicks { get; set; }
        [NinjaScriptProperty][Range(0.1, 10)][Display(Name = "Stop = range size x", GroupName = "7. Range6J", Order = 6)]
        public double RJStopRange { get; set; }
        [NinjaScriptProperty][Display(Name = "Market entry if already beyond", GroupName = "7. Range6J", Order = 7)]
        public bool RJMarketIfBeyond { get; set; }

        [Display(Name = "Show levels + dashboard", GroupName = "8. Visuals", Order = 1)]
        public bool ShowVisuals { get; set; }
    }
}
