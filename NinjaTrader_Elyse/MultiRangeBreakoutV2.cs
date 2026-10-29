#region Using declarations
using System;
using System.ComponentModel;
using System.ComponentModel.DataAnnotations;
using System.Windows.Media;
using System.Xml.Serialization;
using NinjaTrader.Cbi;
using NinjaTrader.Gui;
using NinjaTrader.Gui.Chart;
using NinjaTrader.Gui.SuperDom;
using NinjaTrader.Gui.Tools;
using NinjaTrader.Data;
using NinjaTrader.NinjaScript;
using NinjaTrader.NinjaScript.DrawingTools;
#endregion

// ═══════════════════════════════════════════════════════════════════════════
// V2 CHANGES (Elyse, 2026-10-28) - everything else is identical to the original file
//  * NEW "Direction": Longs + Shorts, or Longs only.
//  * Orders now use NinjaTrader's UNMANAGED mode. The managed mode silently IGNORED the
//    sell stop whenever a buy stop was pending (NT8 internal order-handling rule), so the
//    original file was effectively long-only. Unmanaged mode lets both sides work.
//  * NEW "Order lifetime (bars)": 1 = the original behaviour (a managed order that is not
//    resubmitted lives for one bar after the range candle); 0 = until end of day / expiry.
//  * One position at a time (as before): when one entry fills, the other pending entries are
//    cancelled. Stop loss and target are an OCO pair. Daily trade cap, filters, sizing, time
//    detection, ranges, expiry and visuals are unchanged.
//  * Safety: order references only from OnOrderUpdate, fills only from OnExecutionUpdate,
//    and the real position is checked every bar.
//  * Enum types renamed (MRB2...) so this file can sit next to the original without a
//    compile error.
// ═══════════════════════════════════════════════════════════════════════════
// PORT NOTES (read this before changing anything)
//
// This is a 1:1 behavioral port of a TradingView Pine v6 strategy
// ("6AM+ Pending Breakout — Multi-Range"). Every section below is commented
// with a "PINE:" line showing the source construct it replicates, and a
// "NT8:" line explaining the NinjaScript-specific translation decision where
// the two platforms don't line up mechanically.
//
// KNOWN, DELIBERATE LIMITATIONS (flagged rather than silently approximated):
//
//  1. Entry-pair OCO (Long stop vs Short stop of the SAME range, only when
//     MaxTradesPerDay == 1): Pine gets this for free via oca_name/oca_type at
//     the exchange-simulation level. True order-engine OCO in NT8 requires the
//     fully "Unmanaged" order approach for the ENTIRE strategy (can't mix
//     managed SetStopLoss/SetProfitTarget with unmanaged entries in one
//     instance). Given the size/bug-surface of a full unmanaged rewrite, this
//     port instead cancels the sibling entry order immediately inside
//     OnExecutionUpdate the instant one side fills (event-driven, not a
//     once-per-bar poll) -- functionally equivalent for the overwhelming
//     majority of bars. The one scenario where this can theoretically diverge
//     from Pine's guarantee is a single bar whose range spans BOTH the buy
//     stop and the sell stop (a huge/gapping bar) under NT8's own internal
//     high-vs-low-first resolution order for that bar. Ask if you want the
//     full unmanaged/true-OCO version -- it's a bigger file but doable.
//  2. Pine's pyramiding=0 (no same-direction stacking while a position from
//     ANY of this strategy's entries is already open) is approximated with
//     NT8's EntriesPerDirection = 1. The exact "reject vs silently suppress"
//     semantics at the order-engine level are not guaranteed bit-identical
//     between the two platforms.
//  3. Same-bar high/low sequencing: with 1-minute (or slower) bar backtesting
//     and no Tick Replay, both TradingView and NT8 have to guess whether a
//     bar's high or low happened first when a stop sits on each side. The two
//     platforms can resolve that guess differently. Enable Tick Replay in NT8
//     (see the backtest walkthrough) to reduce -- not eliminate -- this.
//  4. strategy.equity mirror: Pine's strategy.equity is DOCUMENTED as
//     initial_capital + strategy.netprofit + strategy.openprofit, i.e. it
//     includes the CURRENT OPEN POSITION's unrealized P&L, not just realized
//     P&L. The prose spec for this port said "realized P&L" -- that is a
//     simplification of what Pine actually does, so this port implements the
//     real formula (realized + unrealized-at-that-bar) to stay faithful to
//     the actual Pine engine. Flagging this explicitly since it's a deviation
//     from the literal wording, made in favor of true parity.
//  5. Commission/slippage: the Pine strategy() call declares neither, but
//     TradingView's Strategy Tester "Properties" panel can override both
//     independently of the code, and that setting isn't visible in the
//     script text. Match it manually in NT8 (see backtest walkthrough).
//  6. Visuals (range level lines, pending-order markers, debug table) are
//     best-effort equivalents (Draw.Line / Draw.Dot / Draw.TextFixed), not a
//     pixel-identical reproduction of Pine's persistent step-line plots and
//     on-chart table. They do not affect trading logic or P&L.
//  7. A configured range/expiry time landing exactly inside a "spring
//     forward" invalid local-time window (e.g. 2:00-3:00 AM on the US
//     DST-start date) is nudged forward by 1 hour as a fallback, since
//     .NET's TimeZoneInfo throws on that exact input where Pine's timestamp()
//     silently resolves it. Irrelevant for the given default hours (6/9/14).
//  8. Assumes a standard NETTING futures account (e.g. Sim101) so that an
//     opposite-direction fill nets/reverses the position the same way Pine's
//     default (non-hedging) strategy() accounting does. A Hedging-mode
//     account would diverge.
// ═══════════════════════════════════════════════════════════════════════════

namespace NinjaTrader.NinjaScript.Strategies
{
	public enum MRB2Direction
	{
		[Description("Longs + Shorts")]
		LongsAndShorts,
		[Description("Longs only")]
		LongsOnly
	}

	public enum MRB2StopLossMode
	{
		[Description("Opposite Side")]
		OppositeSide,
		[Description("Midpoint")]
		Midpoint
	}

	public enum MRB2SizingMode
	{
		[Description("Fixed Contracts")]
		FixedContracts,
		[Description("Fixed Cash Risk ($)")]
		FixedCashRisk
	}

	public enum MRB2TimeDetection
	{
		[Description("Named Timezone")]
		NamedTimezone,
		[Description("Fixed UTC Offset")]
		FixedUtcOffset
	}

	public enum MRB2NamedZone
	{
		[Description("America/New_York")]
		AmericaNewYork,
		[Description("Europe/London")]
		EuropeLondon,
		[Description("UTC")]
		UTC,
		[Description("Exchange (instrument's own timezone)")]
		Exchange
	}

	public class MultiRangeBreakoutV2 : Strategy
	{
		// ── per-range runtime state (mirrors Pine's var float rXHigh/Low/Mid/... ) ──
		private class RangeState
		{
			public double High = double.NaN;
			public double Low = double.NaN;
			public double Mid = double.NaN;
			public double EntryLong = double.NaN;
			public double SlLong = double.NaN;
			public double EntryShort = double.NaN;
			public double SlShort = double.NaN;
			public bool Active = false;
			public int CaptureBarIndex = -1;
		}

		private readonly RangeState _r1 = new RangeState();
		private readonly RangeState _r2 = new RangeState();
		private readonly RangeState _r3 = new RangeState();

		// ── shared daily/crossing state ──
		private long _prevDayId = long.MinValue;
		private int _tradesToday = 0;
		private bool _pastR1Prev, _pastR2Prev, _pastR3Prev, _pastExpiryPrev;
		private int _prevNetPosition = 0; // mirrors strategy.position_size[1]

		// ── V2: unmanaged order bookkeeping ──
		private class PendingEntry
		{
			public string Name;
			public bool IsLong;
			public Order Ord;           // set ONLY from OnOrderUpdate (NinjaTrader's live object)
			public int SentBar = -1;    // bar it was sent on (pending until NT confirms it)
			public double Sl, Tp;
			public RangeState Range;
		}
		private readonly System.Collections.Generic.Dictionary<string, PendingEntry> _entries =
			new System.Collections.Generic.Dictionary<string, PendingEntry>();
		private readonly System.Collections.Generic.HashSet<string> _execSeen = new System.Collections.Generic.HashSet<string>();
		private int _posQty = 0;                  // signed position from our own fills
		private double _posSl, _posTp;
		private Order _slOrder, _tpOrder, _exitOrder;
		private int _slSent = -1, _tpSent = -1, _exitSent = -1;
		private int _ocoSeq = 0;
		private int _desyncBars = 0;

		// ── timezone resolution (established once the instrument/session data is available) ──
		private TimeZoneInfo _exchangeTz;
		private TimeZoneInfo _namedTz;
		private bool _useFixedOffset;
		private double _offsetMinutes;

		protected override void OnStateChange()
		{
			if (State == State.SetDefaults)
			{
				Description = "1:1 port of the 'Multi-Range Pending Breakout' Pine v6 strategy: up to 3 daily session times, each arming a buy-stop at that candle's high and a sell-stop at its low the instant the candle closes.";
				Name = "MultiRangeBreakoutV2";
				IsUnmanaged = true;
				Calculate = Calculate.OnBarClose;
				EntriesPerDirection = 1;
				EntryHandling = EntryHandling.AllEntries;
				IsExitOnSessionCloseStrategy = false;
				IsFillLimitOnTouch = false;
				MaximumBarsLookBack = MaximumBarsLookBack.TwoHundredFiftySix;
				OrderFillResolution = OrderFillResolution.Standard;
				Slippage = 0;
				StartBehavior = StartBehavior.WaitUntilFlat;
				TimeInForce = TimeInForce.Gtc;
				TraceOrders = false;
				RealtimeErrorHandling = RealtimeErrorHandling.StopCancelClose;
				// PINE: strategy(... pyramiding=0 ...). NT8 has no direct pyramiding knob for the
				// managed approach; StopTargetHandling.PerEntryExecution + EntriesPerDirection=1
				// (set above) is the closest mechanical equivalent -- see limitation #2.
				StopTargetHandling = StopTargetHandling.PerEntryExecution;
				BarsRequiredToTrade = 1;
				IsInstantiatedOnEachOptimizationIteration = true;

				// ---- 1. Strategy ----
				RiskReward = 0.5;
				StopLossMode = MRB2StopLossMode.Midpoint;
				MaxTradesPerDay = 2;
				Direction = MRB2Direction.LongsAndShorts;
				OrderLifetimeBars = 1;

				// ---- 2. SL-Distance Filter ----
				EnableSlFilter = false;
				MinSlTicks = 0.0;
				MaxSlTicks = 70.0;

				// ---- 3. Contract Sizing ----
				SizingMode = MRB2SizingMode.FixedContracts;
				ContractsPerTrade = 5;
				FixedCashRisk = 250.0;
				TickSize = 0.25;
				TickValue = 0.50;
				MinContractsPerTrade = 1;
				MaxContractsPerTrade = 50;
				MarginPerContract = 500.0;
				StartingCapital = 1000000.0;

				// ---- 4. Time Detection ----
				DetectionMode = MRB2TimeDetection.NamedTimezone;
				NamedTimezone = MRB2NamedZone.AmericaNewYork;
				FixedUtcOffsetHours = 0.0;

				// ---- 5/6/7. Ranges ----
				EnableRange1 = true;  Range1Hour = 6;  Range1Minute = 0;  Range1Color = Brushes.Yellow;
				EnableRange2 = true;  Range2Hour = 9;  Range2Minute = 0;  Range2Color = Brushes.Orange;
				EnableRange3 = true;  Range3Hour = 14; Range3Minute = 0;  Range3Color = Brushes.Purple;

				// ---- 8. Order Lifetime ----
				UseCustomExpiry = false;
				ExpiryHour = 23;
				ExpiryMinute = 55;

				// ---- 9. Visuals ----
				ShowRangeCandles = true;
				ShowLevels = true;
				ShowPendingLines = true;

				// ---- 10. Debug ----
				ShowDebug = false;
				ShowTimeframeNotice = true;
			}
			else if (State == State.Configure)
			{
				// Single primary series strategy -- no extra AddDataSeries needed.
			}
			else if (State == State.DataLoaded)
			{
				// NT8: Time[0]/Bars.GetTime() return a DateTime with DateTimeKind.Unspecified
				// whose wall-clock VALUE is expressed in the timezone that this instrument's
				// assigned Trading Hours template defines its session times in -- NOT
				// automatically UTC (unlike Pine's `time`, which always IS a UTC epoch).
				// Bars.TradingHours.TimeZoneInfo is the documented NT8 API for that reference
				// timezone; it's the same timezone NT8's own session/day-boundary machinery
				// (e.g. SessionIterator) uses internally, which is why it's the correct frame
				// to establish each bar's true UTC instant from. Getting this wrong would
				// silently shift every session-time comparison by the gap between that
				// timezone and UTC -- exactly the "Grade-A silent bug" flagged in the spec.
				_exchangeTz = Bars.TradingHours.TimeZoneInfo;

				_useFixedOffset = DetectionMode == MRB2TimeDetection.FixedUtcOffset;
				_offsetMinutes = Math.Round(FixedUtcOffsetHours * 60.0);

				if (!_useFixedOffset)
				{
					switch (NamedTimezone)
					{
						case MRB2NamedZone.AmericaNewYork:
							_namedTz = SafeFindTimeZone("Eastern Standard Time");
							break;
						case MRB2NamedZone.EuropeLondon:
							_namedTz = SafeFindTimeZone("GMT Standard Time");
							break;
						case MRB2NamedZone.UTC:
							_namedTz = TimeZoneInfo.Utc;
							break;
						case MRB2NamedZone.Exchange:
							// PINE: refTz = syminfo.timezone. Closest NT8 equivalent: the same
							// exchange TimeZoneInfo used above to establish the bar's UTC instant.
							_namedTz = _exchangeTz;
							break;
					}
				}

				Print(string.Format(
					"[MultiRangeBreakout] Exchange TZ = {0} | Detection mode = {1} | {2}",
					_exchangeTz.Id,
					DetectionMode,
					_useFixedOffset
						? string.Format("Fixed UTC offset = {0}h (no DST)", FixedUtcOffsetHours)
						: string.Format("Named TZ resolved to = {0}", _namedTz.Id)));
			}
			else if (State == State.Realtime)
			{
				// V2: hand historical order references over to their live versions
				if (_slOrder != null) _slOrder = GetRealtimeOrder(_slOrder);
				if (_tpOrder != null) _tpOrder = GetRealtimeOrder(_tpOrder);
				if (_exitOrder != null) _exitOrder = GetRealtimeOrder(_exitOrder);
				foreach (PendingEntry pe in _entries.Values)
					if (pe.Ord != null) pe.Ord = GetRealtimeOrder(pe.Ord);
			}
		}

		private TimeZoneInfo SafeFindTimeZone(string windowsId)
		{
			try
			{
				// NOTE: .NET Windows timezone IDs (e.g. "Eastern Standard Time") are DST-aware
				// and, on a reasonably patched Windows install, include the correct historical
				// US DST rule set both before and after the 2007 rule change. They're not the
				// same STRING as the IANA id Pine uses ("America/New_York"), but they resolve
				// to the identical underlying DST ruleset, which is what actually matters here.
				return TimeZoneInfo.FindSystemTimeZoneById(windowsId);
			}
			catch (Exception ex)
			{
				Print(string.Format("[MultiRangeBreakout] WARNING: could not resolve timezone '{0}' ({1}). Falling back to UTC -- session times will be WRONG until this is fixed.", windowsId, ex.Message));
				return TimeZoneInfo.Utc;
			}
		}

		protected override void OnBarUpdate()
		{
			if (BarsInProgress != 0)
				return;

			DateTime barUtc = ToExchangeUtc(Time[0]);

			int y, mo, d;
			GetTodayYmd(barUtc, out y, out mo, out d);
			long dayId = y * 10000L + mo * 100 + d;

			DateTime range1Utc = WallClockToUtc(y, mo, d, Range1Hour, Range1Minute);
			DateTime range2Utc = WallClockToUtc(y, mo, d, Range2Hour, Range2Minute);
			DateTime range3Utc = WallClockToUtc(y, mo, d, Range3Hour, Range3Minute);
			DateTime expiryUtc = WallClockToUtc(y, mo, d, ExpiryHour, ExpiryMinute);

			bool pastR1 = barUtc >= range1Utc;
			bool pastR2 = barUtc >= range2Utc;
			bool pastR3 = barUtc >= range3Utc;
			bool pastExpiry = barUtc >= expiryUtc;

			if (CurrentBar < 1)
			{
				// PINE: range1CandleBar = pastR1 and not pastR1[1] -- on the dataset's very
				// first bar, pastR1[1] is na, so Pine's `and` propagates na (falsy) and no
				// crossing fires, but the underlying pastR1/dayID SERIES still get a real
				// value stored for bar 0. Replicate that: store, but take no action, so bar 1
				// has a real "[1]" value to compare against instead of a made-up default.
				_prevDayId = dayId;
				_pastR1Prev = pastR1; _pastR2Prev = pastR2; _pastR3Prev = pastR3; _pastExpiryPrev = pastExpiry;
				_prevNetPosition = 0;
				return;
			}

			bool newDay = dayId != _prevDayId;
			_prevDayId = dayId;

			bool range1CandleBar = pastR1 && !_pastR1Prev;
			bool range2CandleBar = pastR2 && !_pastR2Prev;
			bool range3CandleBar = pastR3 && !_pastR3Prev;
			bool crossedExpiry = UseCustomExpiry && pastExpiry && !_pastExpiryPrev;

			_pastR1Prev = pastR1; _pastR2Prev = pastR2; _pastR3Prev = pastR3; _pastExpiryPrev = pastExpiry;

			if (newDay)
				_tradesToday = 0;

			// PINE: fires the same bar the range candle CLOSES (the critical bug-fix in the
			// spec). Calculate.OnBarClose means OnBarUpdate only runs once a bar is fully
			// closed, and High[0]/Low[0] here are that same closed bar's final values -- so
			// submitting the stop orders right here, in this same call, reproduces "arm on
			// close of the range candle itself" exactly. The order becomes fillable starting
			// the NEXT bar under NT8's standard bar-based backtest fill model, matching
			// Pine's own submit-at-N/fillable-from-N+1 timing. Do NOT gate this behind an
			// extra "confirmed on the following bar" check -- that would reintroduce the
			// one-bar delay the fix exists to remove.
			if (range1CandleBar) ProcessRangeCandle(_r1, EnableRange1, "R1 LONG", "R1 SHORT");
			if (range2CandleBar) ProcessRangeCandle(_r2, EnableRange2, "R2 LONG", "R2 SHORT");
			if (range3CandleBar) ProcessRangeCandle(_r3, EnableRange3, "R3 LONG", "R3 SHORT");

			if (newDay || crossedExpiry)
			{
				CancelAllEntrySignals();
				_r1.Active = false; _r2.Active = false; _r3.Active = false;
			}

			// PINE: this na-reset block sits at the very BOTTOM of the source, i.e. it runs
			// AFTER this bar's own range-arming blocks above. Kept in that exact order here
			// too, including the resulting quirk: a range configured for exactly hour=0/
			// minute=0 would have its OWN entry-line variables wiped the same bar they're
			// set (display-only; the real orders already submitted are unaffected). Not
			// reachable with the given default hours (6/9/14).
			if (newDay)
			{
				_r1.EntryLong = _r1.SlLong = _r1.EntryShort = _r1.SlShort = double.NaN;
				_r2.EntryLong = _r2.SlLong = _r2.EntryShort = _r2.SlShort = double.NaN;
				_r3.EntryLong = _r3.SlLong = _r3.EntryShort = _r3.SlShort = double.NaN;
			}

			// V2: order lifetime - a pending entry dies after OrderLifetimeBars bars (1 = original behaviour)
			if (OrderLifetimeBars > 0)
				foreach (PendingEntry pe in _entries.Values)
					if (pe.SentBar >= 0 && CurrentBar - pe.SentBar >= OrderLifetimeBars && IsLive(pe.Ord, pe.SentBar))
					{
						SafeCancel(pe.Ord);
						if (pe.Range != null) pe.Range.Active = false;
					}

			// V2: protection must exist while in a position; real position must match our books
			EnsureProtection(Close[0]);
			Reconcile();

			UpdateVisuals(range1CandleBar, range2CandleBar, range3CandleBar);
		}

		private void ProcessRangeCandle(RangeState rs, bool enabled, string longSignal, string shortSignal)
		{
			// PINE: High/Low/Mid are captured unconditionally whenever the range candle bar
			// fires, even if this range is disabled -- only the arming below is gated.
			rs.High = High[0];
			rs.Low = Low[0];
			rs.Mid = (High[0] + Low[0]) / 2.0;
			rs.CaptureBarIndex = CurrentBar;

			bool canTradeToday = _tradesToday < MaxTradesPerDay;
			if (!enabled || !canTradeToday)
				return;

			double entryL = rs.High;
			double slL = StopLossMode == MRB2StopLossMode.OppositeSide ? rs.Low : rs.Mid;
			double riskL = entryL - slL;
			double tpL = entryL + riskL * RiskReward;

			double entryS = rs.Low;
			double slS = StopLossMode == MRB2StopLossMode.OppositeSide ? rs.High : rs.Mid;
			double riskS = slS - entryS;
			double tpS = entryS - riskS * RiskReward;

			bool longPasses = PassesSlFilter(riskL);
			bool shortPasses = PassesSlFilter(riskS);

			double currentEquity = GetCurrentEquity();
			int qtyL = MarginCappedQty(QtyForTrade(entryL, slL), currentEquity);
			int qtyS = MarginCappedQty(QtyForTrade(entryS, slS), currentEquity);

			bool armedLong = false, armedShort = false;

			// V2: one position at a time (as the original's EntriesPerDirection = 1): no new entries while in a trade
			bool flat = _posQty == 0 && !IsLive(_exitOrder, _exitSent);
			// PINE: oca_name only when MaxTradesPerDay == 1 - the range's own long/short pair
			string oca = MaxTradesPerDay == 1 ? "MRB2OCA_" + Time[0].ToString("yyyyMMddHHmm") + "_" + (++_ocoSeq) : "";

			if (flat && riskL > 0 && qtyL > 0 && longPasses && Close[0] < entryL)
			{
				SendEntry(longSignal, true, qtyL, entryL, slL, tpL, oca, rs);
				rs.EntryLong = entryL;
				rs.SlLong = slL;
				armedLong = true;
			}

			if (flat && Direction == MRB2Direction.LongsAndShorts && riskS > 0 && qtyS > 0 && shortPasses && Close[0] > entryS)
			{
				SendEntry(shortSignal, false, qtyS, entryS, slS, tpS, oca, rs);
				rs.EntryShort = entryS;
				rs.SlShort = slS;
				armedShort = true;
			}

			rs.Active = armedLong || armedShort;

			if (ShowDebug)
			{
				Print(string.Format(
					"{0:yyyy-MM-dd HH:mm} {1}: LONG filter={2} qty={3} SLticks={4:F1} risk$={5:F2} | SHORT filter={6} qty={7} SLticks={8:F1} risk$={9:F2}",
					Time[0], longSignal.Replace(" LONG", ""),
					longPasses, qtyL, riskL / TickSize, DebugRiskDollars(riskL, qtyL),
					shortPasses, qtyS, riskS / TickSize, DebugRiskDollars(riskS, qtyS)));
			}
		}

		private double DebugRiskDollars(double riskDist, int qty)
		{
			return riskDist > 0 && qty > 0 ? qty * (riskDist / TickSize) * TickValue : 0.0;
		}

		// ═══════════════════════ V2: unmanaged order engine ═══════════════════════
		private static bool Terminal(OrderState st)
		{
			return st == OrderState.Filled || st == OrderState.Cancelled || st == OrderState.Rejected || st == OrderState.Unknown;
		}

		// working order, or sent less than 2 bars ago and not yet confirmed by NinjaTrader
		private bool IsLive(Order o, int sentBar)
		{
			if (o != null && !Terminal(o.OrderState)) return true;
			return sentBar >= 0 && o == null && CurrentBar - sentBar <= 2;
		}

		private void SafeCancel(Order o)
		{
			if (o == null || Terminal(o.OrderState)) return;
			if (o.OrderState == OrderState.CancelPending || o.OrderState == OrderState.CancelSubmitted) return;
			try { CancelOrder(o); }
			catch (Exception ex) { Print("[MultiRangeBreakoutV2] cancel " + o.Name + ": " + ex.Message); }
		}

		private void Send(OrderAction action, OrderType type, int qty, double limit, double stop, string oco, string name)
		{
			try { SubmitOrderUnmanaged(0, action, type, qty, limit, stop, oco, name); }
			catch (Exception ex) { Print("[MultiRangeBreakoutV2] submit " + name + ": " + ex.Message); }
		}

		private void SendEntry(string name, bool isLong, int qty, double entry, double sl, double tp, string oca, RangeState rs)
		{
			PendingEntry pe;
			if (!_entries.TryGetValue(name, out pe)) { pe = new PendingEntry { Name = name }; _entries[name] = pe; }
			if (IsLive(pe.Ord, pe.SentBar)) SafeCancel(pe.Ord);   // an older order of this range is replaced
			pe.IsLong = isLong; pe.Sl = sl; pe.Tp = tp; pe.Range = rs; pe.Ord = null; pe.SentBar = CurrentBar;
			Send(isLong ? OrderAction.Buy : OrderAction.SellShort, OrderType.StopMarket, qty, 0, entry, oca, name);
		}

		protected override void OnOrderUpdate(Order order, double limitPrice, double stopPrice, int quantity, int filled,
			double averageFillPrice, OrderState orderState, DateTime time, ErrorCode error, string comment)
		{
			if (order == null) return;
			bool term = Terminal(orderState);
			PendingEntry pe;
			if (_entries.TryGetValue(order.Name, out pe))
			{
				if (pe.Ord == null || pe.Ord.OrderId == order.OrderId) { pe.Ord = term ? null : order; if (term) pe.SentBar = -1; }
			}
			else if (order.Name == "MRB SL") { if (_slOrder == null || _slOrder.OrderId == order.OrderId) _slOrder = term ? null : order; _slSent = -1; }
			else if (order.Name == "MRB TP") { if (_tpOrder == null || _tpOrder.OrderId == order.OrderId) _tpOrder = term ? null : order; _tpSent = -1; }
			else if (order.Name == "MRB X")  { if (_exitOrder == null || _exitOrder.OrderId == order.OrderId) _exitOrder = term ? null : order; _exitSent = -1; }

			if (orderState == OrderState.Rejected)
			{
				Print(string.Format("[MultiRangeBreakoutV2] {0} REJECTED: {1} {2}", order.Name, error, comment));
				if ((order.Name == "MRB SL" || order.Name == "MRB TP") && _posQty != 0) FlattenNow();   // never sit unprotected
			}
		}

		protected override void OnExecutionUpdate(Execution execution, string executionId, double price, int quantity, MarketPosition marketPosition, string orderId, DateTime time)
		{
			if (execution == null || execution.Order == null || quantity <= 0) return;
			string key = string.IsNullOrEmpty(executionId) ? orderId + "#" + time.Ticks + "#" + quantity : executionId;
			if (!_execSeen.Add(key)) return;           // each execution exactly once
			Order o = execution.Order;

			PendingEntry pe;
			if (_entries.TryGetValue(o.Name, out pe))
			{
				bool isLong = o.OrderAction == OrderAction.Buy;
				int before = _posQty;
				_posQty += isLong ? quantity : -quantity;

				if (before != 0 && Math.Sign(before) != (isLong ? 1 : -1))
				{
					// an opposite entry filled while in a trade (gap through both sides): close everything
					FlattenNow();
					return;
				}
				if (before == 0)
				{
					// PINE: longStarted / shortStarted -> one more trade today
					_tradesToday++;
					_posSl = Instrument.MasterInstrument.RoundToTickSize(pe.Sl);
					_posTp = Instrument.MasterInstrument.RoundToTickSize(pe.Tp);
					// one position at a time: every other pending entry is cancelled
					foreach (PendingEntry other in _entries.Values)
						if (other != pe) { SafeCancel(other.Ord); if (other.Range != null) other.Range.Active = false; }
					if (_tradesToday >= MaxTradesPerDay)
					{
						CancelAllEntrySignals();
						_r1.Active = false; _r2.Active = false; _r3.Active = false;
					}
				}
				EnsureProtection(price);
				return;
			}

			if (o.Name == "MRB SL" || o.Name == "MRB TP" || o.Name == "MRB X")
			{
				_posQty += o.OrderAction == OrderAction.Sell ? -quantity : quantity;
				if (_posQty == 0) { SafeCancel(_slOrder); SafeCancel(_tpOrder); }
				else EnsureProtection(price);
			}
		}

		// stop + target (OCO) sized to the open position
		private void EnsureProtection(double refPrice)
		{
			if (_posQty == 0 || IsLive(_exitOrder, _exitSent)) return;
			int q = Math.Abs(_posQty);
			bool isLong = _posQty > 0;
			if (!IsLive(_slOrder, _slSent))
			{
				if (IsLive(_tpOrder, _tpSent)) { SafeCancel(_tpOrder); return; }      // resubmit both together
				bool valid = isLong ? _posSl < refPrice : _posSl > refPrice;
				if (!valid) { Print("[MultiRangeBreakoutV2] stop " + _posSl + " already through " + refPrice + " - closing."); FlattenNow(); return; }
				string oco = "MRB2OCO_" + Time[0].ToString("yyyyMMddHHmmss") + "_" + (++_ocoSeq);
				_slSent = CurrentBar;
				Send(isLong ? OrderAction.Sell : OrderAction.BuyToCover, OrderType.StopMarket, q, 0, _posSl, oco, "MRB SL");
				_tpSent = CurrentBar;
				Send(isLong ? OrderAction.Sell : OrderAction.BuyToCover, OrderType.Limit, q, _posTp, 0, oco, "MRB TP");
				return;
			}
			try
			{
				if (_slOrder != null && _slOrder.Filled == 0 && _slOrder.Quantity != q && _slOrder.OrderState != OrderState.ChangePending)
					ChangeOrder(_slOrder, q, 0, _slOrder.StopPrice);
				if (_tpOrder != null && !Terminal(_tpOrder.OrderState) && _tpOrder.Filled == 0 && _tpOrder.Quantity != q && _tpOrder.OrderState != OrderState.ChangePending)
					ChangeOrder(_tpOrder, q, _tpOrder.LimitPrice, 0);
			}
			catch (Exception ex) { Print("[MultiRangeBreakoutV2] change: " + ex.Message); }
		}

		private void FlattenNow()
		{
			CancelAllEntrySignals();
			SafeCancel(_slOrder); SafeCancel(_tpOrder);
			if (_posQty == 0 || IsLive(_exitOrder, _exitSent)) return;
			_exitSent = CurrentBar;
			Send(_posQty > 0 ? OrderAction.Sell : OrderAction.BuyToCover, OrderType.Market, Math.Abs(_posQty), 0, 0, "", "MRB X");
		}

		// real position must equal our own fill count; if not for 2 bars, close the real position
		private void Reconcile()
		{
			int actual = Position.MarketPosition == MarketPosition.Long ? Position.Quantity
				: Position.MarketPosition == MarketPosition.Short ? -Position.Quantity : 0;
			if (actual == _posQty) { _desyncBars = 0; return; }
			if (IsLive(_exitOrder, _exitSent)) return;
			if (++_desyncBars < 2) return;
			_desyncBars = 0;
			Print(string.Format("[MultiRangeBreakoutV2] {0}: position desync (real {1}, books {2}) - closing.", Time[0], actual, _posQty));
			_posQty = actual;
			FlattenNow();
		}

		private void CancelAllEntrySignals()
		{
			foreach (PendingEntry pe in _entries.Values) SafeCancel(pe.Ord);
		}

		// ═══════════════════════ sizing / filter helpers (1:1 math port) ═══════════════════════
		private bool PassesSlFilter(double slDistancePoints)
		{
			if (!EnableSlFilter) return true;
			double ticksDist = slDistancePoints / TickSize;
			return ticksDist >= MinSlTicks && ticksDist <= MaxSlTicks;
		}

		private int ContractsForRisk(double entryPrice, double slPrice)
		{
			double distance = Math.Abs(entryPrice - slPrice);
			double ticksToStop = TickSize > 0 ? distance / TickSize : 0.0;
			double riskPerContract = ticksToStop * TickValue;
			double rawContracts = riskPerContract > 0 ? Math.Floor(FixedCashRisk / riskPerContract) : 0.0;
			if (rawContracts < MinContractsPerTrade) return 0;
			return (int)Math.Min(rawContracts, MaxContractsPerTrade);
		}

		private int QtyForTrade(double entryPrice, double slPrice)
		{
			return SizingMode == MRB2SizingMode.FixedContracts ? ContractsPerTrade : ContractsForRisk(entryPrice, slPrice);
		}

		private int MarginCappedQty(int desiredQty, double currentEquity)
		{
			if (desiredQty <= 0) return 0;
			int maxAffordable = MarginPerContract > 0 ? (int)Math.Floor(currentEquity / MarginPerContract) : desiredQty;
			return Math.Min(desiredQty, maxAffordable);
		}

		// PINE: strategy.equity = initial_capital + strategy.netprofit + strategy.openprofit
		// (realized AND unrealized). See limitation #4 for why this isn't realized-only.
		private double GetCurrentEquity()
		{
			double realized = Account.Get(AccountItem.RealizedProfitLoss, Currency.UsDollar);
			double unrealized = Position.MarketPosition != MarketPosition.Flat
				? Position.GetUnrealizedProfitLoss(PerformanceUnit.Currency, Close[0])
				: 0.0;
			return StartingCapital + realized + unrealized;
		}

		// ═══════════════════════ timezone / UTC helpers ═══════════════════════
		private DateTime ToExchangeUtc(DateTime barTime)
		{
			DateTime unspecified = DateTime.SpecifyKind(barTime, DateTimeKind.Unspecified);
			try
			{
				return TimeZoneInfo.ConvertTimeToUtc(unspecified, _exchangeTz);
			}
			catch (ArgumentException)
			{
				// See limitation #7 -- extremely rare spring-forward-gap edge case.
				return DateTime.SpecifyKind(barTime, DateTimeKind.Utc);
			}
		}

		private void GetTodayYmd(DateTime barUtc, out int year, out int month, out int day)
		{
			if (_useFixedOffset)
			{
				// PINE: refTime = time + offsetMs; curYear/Month/Day = year/month/dayofmonth(refTime,"UTC")
				// i.e. shift the true UTC instant by the fixed offset, then read the date
				// fields off that SHIFTED value directly, treating it as UTC with no further
				// timezone conversion -- deliberately NOT DST-aware.
				DateTime shifted = barUtc.AddMinutes(_offsetMinutes);
				year = shifted.Year; month = shifted.Month; day = shifted.Day;
			}
			else
			{
				DateTime local = TimeZoneInfo.ConvertTimeFromUtc(barUtc, _namedTz);
				year = local.Year; month = local.Month; day = local.Day;
			}
		}

		private DateTime WallClockToUtc(int year, int month, int day, int hour, int minute)
		{
			if (_useFixedOffset)
			{
				// PINE: timestamp("UTC", y,m,d,h,m) - offsetMs
				DateTime asIfUtc = new DateTime(year, month, day, hour, minute, 0, DateTimeKind.Utc);
				return asIfUtc.AddMinutes(-_offsetMinutes);
			}

			// PINE: timestamp(refTz, y,m,d,h,m) -- DST-aware for that specific calendar date.
			DateTime wallClock = new DateTime(year, month, day, hour, minute, 0, DateTimeKind.Unspecified);
			try
			{
				return TimeZoneInfo.ConvertTimeToUtc(wallClock, _namedTz);
			}
			catch (ArgumentException)
			{
				wallClock = wallClock.AddHours(1); // see limitation #7
				return TimeZoneInfo.ConvertTimeToUtc(wallClock, _namedTz);
			}
		}

		// ═══════════════════════ visuals (best-effort, cosmetic only -- see limitation #6) ═══════════════════════
		private void UpdateVisuals(bool r1Bar, bool r2Bar, bool r3Bar)
		{
			if (ShowRangeCandles)
			{
				if (r1Bar) BarBrush = Range1Color;
				else if (r2Bar) BarBrush = Range2Color;
				else if (r3Bar) BarBrush = Range3Color;
			}

			if (ShowLevels)
			{
				DrawRangeLevels("R1", _r1, EnableRange1, Brushes.Green, Brushes.Red, Brushes.Gray);
				DrawRangeLevels("R2", _r2, EnableRange2, Brushes.Lime, Brushes.Maroon, Brushes.Gray);
				DrawRangeLevels("R3", _r3, EnableRange3, Brushes.Teal, Brushes.Fuchsia, Brushes.Gray);
			}

			if (ShowPendingLines)
			{
				DrawPendingMarker("R1LongMark", _r1.Active, _r1.EntryLong, Brushes.Lime);
				DrawPendingMarker("R1ShortMark", _r1.Active, _r1.EntryShort, Brushes.Red);
				DrawPendingMarker("R2LongMark", _r2.Active, _r2.EntryLong, Brushes.Lime);
				DrawPendingMarker("R2ShortMark", _r2.Active, _r2.EntryShort, Brushes.Red);
				DrawPendingMarker("R3LongMark", _r3.Active, _r3.EntryLong, Brushes.Lime);
				DrawPendingMarker("R3ShortMark", _r3.Active, _r3.EntryShort, Brushes.Red);
			}

			if (ShowDebug)
			{
				double eq = GetCurrentEquity();
				string txt = string.Format(
					"MULTI-RANGE BREAKOUT\nSL Filter: {0}\nSizing: {1}\nMargin/Contract: ${2:F0} (affords {3})\nMax Trades/Day: {4} (today: {5})\nR1/R2/R3 Active: {6}/{7}/{8}\nPosition: {9} {10}\nEquity: {11:F2}",
					EnableSlFilter ? string.Format("{0}-{1} ticks", MinSlTicks, MaxSlTicks) : "OFF",
					SizingMode, MarginPerContract, Math.Floor(eq / MarginPerContract),
					MaxTradesPerDay, _tradesToday, _r1.Active, _r2.Active, _r3.Active,
					Position.MarketPosition, Position.Quantity, eq);
				Draw.TextFixed(this, "DebugTable", txt, TextPosition.TopRight);
			}

			if (ShowTimeframeNotice && !(BarsPeriod.BarsPeriodType == BarsPeriodType.Minute && BarsPeriod.Value == 1))
			{
				Draw.TextFixed(this, "TfNotice",
					"For exact clock-minute precision, use the 1-minute chart. Current: " + BarsPeriod,
					TextPosition.BottomRight);
			}
		}

		private void DrawRangeLevels(string prefix, RangeState rs, bool enabled, Brush highColor, Brush lowColor, Brush midColor)
		{
			if (!enabled || double.IsNaN(rs.High) || rs.CaptureBarIndex < 0) return;
			int barsAgo = CurrentBar - rs.CaptureBarIndex;
			if (barsAgo < 0) return;
			Draw.Line(this, prefix + "High", false, barsAgo, rs.High, 0, rs.High, highColor, DashStyleHelper.Solid, 2);
			Draw.Line(this, prefix + "Low", false, barsAgo, rs.Low, 0, rs.Low, lowColor, DashStyleHelper.Solid, 2);
			Draw.Line(this, prefix + "Mid", false, barsAgo, rs.Mid, 0, rs.Mid, midColor, DashStyleHelper.Solid, 1);
		}

		private void DrawPendingMarker(string tag, bool active, double price, Brush color)
		{
			if (!active || double.IsNaN(price)) return;
			Draw.Dot(this, tag, false, 0, price, color);
		}

		#region Properties
		[NinjaScriptProperty]
		[Range(0.1, double.MaxValue)]
		[Display(Name = "Risk / Reward", GroupName = "1. Strategy", Order = 1)]
		public double RiskReward { get; set; }

		[NinjaScriptProperty]
		[Display(Name = "Stop Loss", GroupName = "1. Strategy", Order = 2)]
		public MRB2StopLossMode StopLossMode { get; set; }

		[NinjaScriptProperty]
		[Range(1, 10)]
		[Display(Name = "Maximum Trades Per Day", Description = "Counted across ALL enabled ranges. 1 = only the very first breakout to fill (any range) is taken; everything else is cancelled. >1 = multiple ranges/sides can each fill independently up to this many total trades/day.", GroupName = "1. Strategy", Order = 3)]
		public int MaxTradesPerDay { get; set; }

		[NinjaScriptProperty]
		[Display(Name = "Direction", Description = "Longs + Shorts, or Longs only.", GroupName = "1. Strategy", Order = 4)]
		public MRB2Direction Direction { get; set; }

		[NinjaScriptProperty]
		[Range(0, 1000)]
		[Display(Name = "Order lifetime (bars, 0 = until end of day / expiry)", Description = "1 = the original file's behaviour: an unfilled breakout order lives for one bar after the range candle.", GroupName = "1. Strategy", Order = 5)]
		public int OrderLifetimeBars { get; set; }

		[NinjaScriptProperty]
		[Display(Name = "Enable SL-Distance Filter", GroupName = "2. SL-Distance Filter", Order = 1)]
		public bool EnableSlFilter { get; set; }

		[NinjaScriptProperty]
		[Range(0.0, double.MaxValue)]
		[Display(Name = "Minimum SL Distance (ticks)", Description = "Skip if narrower than this. 0 disables the lower bound.", GroupName = "2. SL-Distance Filter", Order = 2)]
		public double MinSlTicks { get; set; }

		[NinjaScriptProperty]
		[Range(1.0, double.MaxValue)]
		[Display(Name = "Maximum SL Distance (ticks)", Description = "Skip if wider than this. Historically, profit factor flattens past ~60-70 ticks on MNQ.", GroupName = "2. SL-Distance Filter", Order = 3)]
		public double MaxSlTicks { get; set; }

		[NinjaScriptProperty]
		[Display(Name = "Sizing Mode", Description = "Fixed Contracts: same qty every trade. Fixed Cash Risk: qty recalculated so $ risk if stopped stays close to a fixed amount.", GroupName = "3. Contract Sizing (Futures)", Order = 1)]
		public MRB2SizingMode SizingMode { get; set; }

		[NinjaScriptProperty]
		[Range(1, int.MaxValue)]
		[Display(Name = "Contracts Per Trade", Description = "Used if Sizing Mode = Fixed Contracts.", GroupName = "3. Contract Sizing (Futures)", Order = 2)]
		public int ContractsPerTrade { get; set; }

		[NinjaScriptProperty]
		[Range(1.0, double.MaxValue)]
		[Display(Name = "Fixed Cash Risk $ per Trade", Description = "Used if Sizing Mode = Fixed Cash Risk.", GroupName = "3. Contract Sizing (Futures)", Order = 3)]
		public double FixedCashRisk { get; set; }

		[NinjaScriptProperty]
		[Range(0.0000001, double.MaxValue)]
		[Display(Name = "Tick Size", Description = "MNQ=0.25, MGC=0.10, MES=0.25, MYM=1.0. Verify against your actual contract spec -- a wrong value silently doubles/halves real risk. Not auto-derived from the NT8 instrument on purpose.", GroupName = "3. Contract Sizing (Futures)", Order = 4)]
		public double TickSize { get; set; }

		[NinjaScriptProperty]
		[Range(0.0000001, double.MaxValue)]
		[Display(Name = "Tick Value ($ per tick per contract)", Description = "MNQ=$0.50, MGC=$1.00, MES=$1.25, MYM=$0.50. Verify against your actual broker/prop-firm spec.", GroupName = "3. Contract Sizing (Futures)", Order = 5)]
		public double TickValue { get; set; }

		[NinjaScriptProperty]
		[Range(1, int.MaxValue)]
		[Display(Name = "Minimum Contracts per Trade", Description = "Fixed Cash Risk mode only.", GroupName = "3. Contract Sizing (Futures)", Order = 6)]
		public int MinContractsPerTrade { get; set; }

		[NinjaScriptProperty]
		[Range(1, int.MaxValue)]
		[Display(Name = "Maximum Contracts per Trade", Description = "Safety cap, Fixed Cash Risk mode only.", GroupName = "3. Contract Sizing (Futures)", Order = 7)]
		public int MaxContractsPerTrade { get; set; }

		[NinjaScriptProperty]
		[Range(1.0, double.MaxValue)]
		[Display(Name = "Margin Required per Contract ($)", Description = "Your broker/prop-firm's actual per-contract day-trading margin. Enforced manually, independent of starting capital.", GroupName = "3. Contract Sizing (Futures)", Order = 8)]
		public double MarginPerContract { get; set; }

		[NinjaScriptProperty]
		[Range(1.0, double.MaxValue)]
		[Display(Name = "Starting Capital ($)", Description = "NOT present in the Pine script's code (Pine's strategy.equity starts from the strategy()'s initial_capital, a platform-level setting, default 1,000,000). Set this to match whatever your TradingView instance's Properties > Initial Capital actually is, or the margin cap will diverge.", GroupName = "3. Contract Sizing (Futures)", Order = 9)]
		public double StartingCapital { get; set; }

		[NinjaScriptProperty]
		[Display(Name = "Detection Mode", Description = "Named Timezone: DST-aware. Fixed UTC Offset: constant offset, never shifts for DST -- matches broker/MT5 server-time conventions.", GroupName = "4. Time Detection (shared by all ranges)", Order = 1)]
		public MRB2TimeDetection DetectionMode { get; set; }

		[NinjaScriptProperty]
		[Display(Name = "Named Timezone (if selected above)", GroupName = "4. Time Detection (shared by all ranges)", Order = 2)]
		public MRB2NamedZone NamedTimezone { get; set; }

		[NinjaScriptProperty]
		[Display(Name = "Fixed UTC Offset in Hours (if selected above)", Description = "e.g. -3 for UTC-3, 2 for UTC+2. Constant -- never shifts for DST.", GroupName = "4. Time Detection (shared by all ranges)", Order = 3)]
		public double FixedUtcOffsetHours { get; set; }

		[NinjaScriptProperty]
		[Display(Name = "Enable Range 1", GroupName = "5. Range 1", Order = 1)]
		public bool EnableRange1 { get; set; }

		[NinjaScriptProperty]
		[Range(0, 23)]
		[Display(Name = "Range 1 Hour", GroupName = "5. Range 1", Order = 2)]
		public int Range1Hour { get; set; }

		[NinjaScriptProperty]
		[Range(0, 59)]
		[Display(Name = "Range 1 Minute", GroupName = "5. Range 1", Order = 3)]
		public int Range1Minute { get; set; }

		[XmlIgnore]
		[Display(Name = "Range 1 Candle Color", GroupName = "5. Range 1", Order = 4)]
		public Brush Range1Color { get; set; }

		[Browsable(false)]
		public string Range1ColorSerializable
		{
			get { return Serialize.BrushToString(Range1Color); }
			set { Range1Color = Serialize.StringToBrush(value); }
		}

		[NinjaScriptProperty]
		[Display(Name = "Enable Range 2", GroupName = "6. Range 2 (Optional)", Order = 1)]
		public bool EnableRange2 { get; set; }

		[NinjaScriptProperty]
		[Range(0, 23)]
		[Display(Name = "Range 2 Hour", GroupName = "6. Range 2 (Optional)", Order = 2)]
		public int Range2Hour { get; set; }

		[NinjaScriptProperty]
		[Range(0, 59)]
		[Display(Name = "Range 2 Minute", GroupName = "6. Range 2 (Optional)", Order = 3)]
		public int Range2Minute { get; set; }

		[XmlIgnore]
		[Display(Name = "Range 2 Candle Color", GroupName = "6. Range 2 (Optional)", Order = 4)]
		public Brush Range2Color { get; set; }

		[Browsable(false)]
		public string Range2ColorSerializable
		{
			get { return Serialize.BrushToString(Range2Color); }
			set { Range2Color = Serialize.StringToBrush(value); }
		}

		[NinjaScriptProperty]
		[Display(Name = "Enable Range 3", GroupName = "7. Range 3 (Optional)", Order = 1)]
		public bool EnableRange3 { get; set; }

		[NinjaScriptProperty]
		[Range(0, 23)]
		[Display(Name = "Range 3 Hour", GroupName = "7. Range 3 (Optional)", Order = 2)]
		public int Range3Hour { get; set; }

		[NinjaScriptProperty]
		[Range(0, 59)]
		[Display(Name = "Range 3 Minute", GroupName = "7. Range 3 (Optional)", Order = 3)]
		public int Range3Minute { get; set; }

		[XmlIgnore]
		[Display(Name = "Range 3 Candle Color", GroupName = "7. Range 3 (Optional)", Order = 4)]
		public Brush Range3Color { get; set; }

		[Browsable(false)]
		public string Range3ColorSerializable
		{
			get { return Serialize.BrushToString(Range3Color); }
			set { Range3Color = Serialize.StringToBrush(value); }
		}

		[NinjaScriptProperty]
		[Display(Name = "Use Custom Expiry Time (instead of End of Day only)", GroupName = "8. Order Lifetime", Order = 1)]
		public bool UseCustomExpiry { get; set; }

		[NinjaScriptProperty]
		[Range(0, 23)]
		[Display(Name = "Expiry Hour", GroupName = "8. Order Lifetime", Order = 2)]
		public int ExpiryHour { get; set; }

		[NinjaScriptProperty]
		[Range(0, 59)]
		[Display(Name = "Expiry Minute", GroupName = "8. Order Lifetime", Order = 3)]
		public int ExpiryMinute { get; set; }

		[NinjaScriptProperty]
		[Display(Name = "Highlight Range Candles", GroupName = "9. Visuals", Order = 1)]
		public bool ShowRangeCandles { get; set; }

		[NinjaScriptProperty]
		[Display(Name = "Show High / Low / Mid Levels for Each Range", GroupName = "9. Visuals", Order = 2)]
		public bool ShowLevels { get; set; }

		[NinjaScriptProperty]
		[Display(Name = "Show Active Pending Order Lines", GroupName = "9. Visuals", Order = 3)]
		public bool ShowPendingLines { get; set; }

		[NinjaScriptProperty]
		[Display(Name = "Show Debug Table / Labels", GroupName = "10. Debug", Order = 1)]
		public bool ShowDebug { get; set; }

		[NinjaScriptProperty]
		[Display(Name = "Show 1-Minute Chart Notice (informational only)", GroupName = "10. Debug", Order = 2)]
		public bool ShowTimeframeNotice { get; set; }
		#endregion
	}
}
