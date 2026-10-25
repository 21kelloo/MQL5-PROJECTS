#region Using declarations
using System;
using System.Collections.Generic;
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
// V2 -- FIX FOR "NEVER TAKES SHORTS"
//
// V1 (MultiRangeBreakoutMultiRange.cs) uses NT8's MANAGED order approach
// (EnterLongStopMarket/EnterShortStopMarket + SetStopLoss/SetProfitTarget).
// The Managed approach has a built-in protection -- documented under
// "Internal Order Handling Rules that Reduce Unwanted Positions" -- that
// silently ignores a new entry order in one direction while an entry order
// in the OPPOSITE direction is already working. Since V1 submits the long
// stop first and the short stop second in the same OnBarUpdate call, the
// long always wins that race and the short is always the one dropped. This
// is not tunable via EntriesPerDirection/EntryHandling -- it's a hard rule
// of the Managed approach, confirmed by the exact NT8 Output-window warning.
//
// FIX: rewrite order handling to the "Unmanaged" approach (IsUnmanaged =
// true), where the strategy submits its own orders via SubmitOrderUnmanaged
// and that automatic protection does not apply -- a working buy-stop and a
// working sell-stop can coexist, which is exactly what this strategy's
// design requires.
//
// SECOND ROUND OF THIS BUG: the first attempt at this fix used
// Account.CreateOrder()/Account.Submit()/Account.Cancel() for order
// submission and cancellation. Those are meant for a live or
// Playback-CONNECTED account; Strategy Analyzer's backtest engine has no
// such account wired up, so Account.CreateOrder threw a NullReferenceException
// internally the instant it was called (confirmed against NT8's own support
// forum: "The Strategy Analyzer does not have a specific account for
// backtesting scripts... use SubmitOrderUnmanaged() if you are using the
// Unmanaged Approach"). The fix actually used throughout this file now is
// SubmitOrderUnmanaged (submission) and CancelOrder (cancellation) -- both
// are methods on the STRATEGY itself, in the same family as
// EnterLongStopMarket/CancelOrder from the Managed approach, and work
// correctly in both Strategy Analyzer and live/Playback. Account.Get(...)
// (read-only, used for the equity mirror) is unaffected -- reading account
// state was never the problem, only routing orders through Account was.
//
// NT8 also documents that SubmitOrderUnmanaged() is non-blocking and its
// return value can be assigned AFTER OnOrderUpdate/OnExecutionUpdate has
// already fired for that same order. So besides the usual return-value
// assignment at the call site, OnOrderUpdate additionally re-syncs each
// range's tracked entry-order reference by matching on signal name
// (SyncTrackedEntryOrder) as the authoritative source of truth.
//
// This ALSO gets us real order-engine-level OCO for the entry pair (V1's
// limitation #1) for free: the long and short entry orders for the same
// range are submitted with the SAME `oco` id string when MaxTradesPerDay==1,
// and NT8's account-level order engine links them -- no more emulating it by
// hand in OnExecutionUpdate.
//
// TRADEOFF THIS INTRODUCES: going Unmanaged also removes NT8's automatic
// EntriesPerDirection protection, which V1 was leaning on to approximate
// Pine's pyramiding=0 (no same-direction stacking). Without a replacement,
// V2 would trade "no shorts" for "unlimited same-direction stacking across
// ranges" -- a different regression, not a fix. So V2 adds a small manual
// check (HasWorkingOrOpenPosition) before arming each side: skip arming a
// side if that SAME direction already has a working entry order or an open
// position, mirroring what EntriesPerDirection=1 was doing in V1. This is
// the one piece of genuinely NEW logic in this file; everything else
// (timezone handling, sizing math, SL filter, visuals, property surface) is
// copied unchanged from V1.
//
// DEPENDENCY: this file deliberately reuses the enum types (StopLossModeType,
// SizingModeType, TimeDetectionModeType, NamedTimezoneOption) declared in
// MultiRangeBreakoutMultiRange.cs (V1) rather than redeclaring them, since
// both files compile into the same NinjaScript assembly/namespace and a
// second declaration would be a duplicate-type compile error. Keep V1's .cs
// file present in the same NinjaScript Strategies folder even if you never
// run V1 itself -- V2 will not compile without it.
//
// Everything under "KNOWN, DELIBERATE LIMITATIONS" in V1's header still
// applies EXCEPT #1 (entry-pair OCO -- now real) and #2 (pyramiding=0 --
// now hand-enforced as described above, same intent as V1).
// ═══════════════════════════════════════════════════════════════════════════

namespace NinjaTrader.NinjaScript.Strategies
{
	public class MultiRangeBreakoutMultiRangeV2 : Strategy
	{
		// ── per-range runtime state ──
		private class RangeState
		{
			public double High = double.NaN;
			public double Low = double.NaN;
			public double Mid = double.NaN;
			public double EntryLong = double.NaN;
			public double SlLong = double.NaN;
			public double TpLong = double.NaN;
			public double EntryShort = double.NaN;
			public double SlShort = double.NaN;
			public double TpShort = double.NaN;
			public bool Active = false;
			public int CaptureBarIndex = -1;

			// V2: direct references to the live entry orders (Unmanaged approach) --
			// replaces V1's "scan Orders-by-name" pattern with something that can't
			// confuse an entry order for its own bracket order.
			public Order LongEntryOrder;
			public Order ShortEntryOrder;
		}

		private readonly RangeState _r1 = new RangeState();
		private readonly RangeState _r2 = new RangeState();
		private readonly RangeState _r3 = new RangeState();

		// ── the ONE live protective bracket for whichever position is currently open
		//    (at most one direction can be open at a time -- see HasWorkingOrOpenPosition) ──
		private Order _activeSlOrder;
		private Order _activeTpOrder;

		// ── shared daily/crossing state ──
		private long _prevDayId = long.MinValue;
		private int _tradesToday = 0;
		private bool _pastR1Prev, _pastR2Prev, _pastR3Prev, _pastExpiryPrev;

		// ── timezone resolution ──
		private TimeZoneInfo _exchangeTz;
		private TimeZoneInfo _namedTz;
		private bool _useFixedOffset;
		private double _offsetMinutes;

		protected override void OnStateChange()
		{
			if (State == State.SetDefaults)
			{
				Description = "V2 (Unmanaged order approach): fixes V1's 'never takes shorts' bug caused by NT8 Managed-approach's opposite-direction entry protection. Same strategy logic as V1 otherwise.";
				Name = "MultiRangeBreakoutMultiRangeV2";
				Calculate = Calculate.OnBarClose;
				IsExitOnSessionCloseStrategy = false;
				IsFillLimitOnTouch = false;
				MaximumBarsLookBack = MaximumBarsLookBack.TwoHundredFiftySix;
				OrderFillResolution = OrderFillResolution.Standard;
				Slippage = 0;
				StartBehavior = StartBehavior.WaitUntilFlat;
				TraceOrders = false;
				RealtimeErrorHandling = RealtimeErrorHandling.StopCancelClose;
				BarsRequiredToTrade = 1;
				IsInstantiatedOnEachOptimizationIteration = true;

				// THE FIX: Unmanaged order approach -- see file header. Managed-approach-only
				// properties (EntriesPerDirection, EntryHandling, StopTargetHandling,
				// TimeInForce-as-a-default) are dropped since they don't apply here; each
				// order's TimeInForce is set explicitly at submission instead.
				IsUnmanaged = true;

				// ---- 1. Strategy ----
				RiskReward = 0.5;
				StopLossMode = StopLossModeType.Midpoint;
				MaxTradesPerDay = 2;

				// ---- 2. SL-Distance Filter ----
				EnableSlFilter = false;
				MinSlTicks = 0.0;
				MaxSlTicks = 70.0;

				// ---- 3. Contract Sizing ----
				SizingMode = SizingModeType.FixedContracts;
				ContractsPerTrade = 5;
				FixedCashRisk = 250.0;
				TickSize = 0.25;
				TickValue = 0.50;
				MinContractsPerTrade = 1;
				MaxContractsPerTrade = 50;
				MarginPerContract = 500.0;
				StartingCapital = 1000000.0;

				// ---- 4. Time Detection ----
				DetectionMode = TimeDetectionModeType.NamedTimezone;
				NamedTimezone = NamedTimezoneOption.AmericaNewYork;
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
				// Identical to V1 -- see that file's comments for why TradingHours.TimeZoneInfo
				// is the correct reference frame for Time[0].
				_exchangeTz = Bars.TradingHours.TimeZoneInfo;

				_useFixedOffset = DetectionMode == TimeDetectionModeType.FixedUtcOffset;
				_offsetMinutes = Math.Round(FixedUtcOffsetHours * 60.0);

				if (!_useFixedOffset)
				{
					switch (NamedTimezone)
					{
						case NamedTimezoneOption.AmericaNewYork:
							_namedTz = SafeFindTimeZone("Eastern Standard Time");
							break;
						case NamedTimezoneOption.EuropeLondon:
							_namedTz = SafeFindTimeZone("GMT Standard Time");
							break;
						case NamedTimezoneOption.UTC:
							_namedTz = TimeZoneInfo.Utc;
							break;
						case NamedTimezoneOption.Exchange:
							_namedTz = _exchangeTz;
							break;
					}
				}

				Print(string.Format(
					"[MultiRangeBreakoutV2] Exchange TZ = {0} | Detection mode = {1} | {2} | Unmanaged order approach active",
					_exchangeTz.Id,
					DetectionMode,
					_useFixedOffset
						? string.Format("Fixed UTC offset = {0}h (no DST)", FixedUtcOffsetHours)
						: string.Format("Named TZ resolved to = {0}", _namedTz.Id)));
			}
		}

		private TimeZoneInfo SafeFindTimeZone(string windowsId)
		{
			try
			{
				return TimeZoneInfo.FindSystemTimeZoneById(windowsId);
			}
			catch (Exception ex)
			{
				Print(string.Format("[MultiRangeBreakoutV2] WARNING: could not resolve timezone '{0}' ({1}). Falling back to UTC -- session times will be WRONG until this is fixed.", windowsId, ex.Message));
				return TimeZoneInfo.Utc;
			}
		}

		protected override void OnBarUpdate()
		{
			// DEBUGGING WRAPPER: catches and fully logs any exception instead of letting it
			// halt bar processing after the first occurrence -- this is temporary, added
			// specifically to pin down the NullReferenceException on bar 5, and prints a full
			// stack trace for every occurrence in a single run instead of just the first.
			try
			{
				OnBarUpdateCore();
			}
			catch (Exception ex)
			{
				Print(string.Format("[MultiRangeBreakoutV2] OnBarUpdate EXCEPTION at bar {0} ({1}): {2}\n{3}", CurrentBar, Time[0], ex.Message, ex.StackTrace));
			}
		}

		private void OnBarUpdateCore()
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
				_prevDayId = dayId;
				_pastR1Prev = pastR1; _pastR2Prev = pastR2; _pastR3Prev = pastR3; _pastExpiryPrev = pastExpiry;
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

			if (range1CandleBar) ProcessRangeCandle(_r1, EnableRange1, "R1 LONG", "R1 SHORT");
			if (range2CandleBar) ProcessRangeCandle(_r2, EnableRange2, "R2 LONG", "R2 SHORT");
			if (range3CandleBar) ProcessRangeCandle(_r3, EnableRange3, "R3 LONG", "R3 SHORT");

			if (newDay || crossedExpiry)
			{
				CancelAllPendingEntries();
				_r1.Active = false; _r2.Active = false; _r3.Active = false;
			}

			if (newDay)
			{
				_r1.EntryLong = _r1.SlLong = _r1.EntryShort = _r1.SlShort = double.NaN;
				_r2.EntryLong = _r2.SlLong = _r2.EntryShort = _r2.SlShort = double.NaN;
				_r3.EntryLong = _r3.SlLong = _r3.EntryShort = _r3.SlShort = double.NaN;
			}

			UpdateVisuals(range1CandleBar, range2CandleBar, range3CandleBar);
		}

		private void ProcessRangeCandle(RangeState rs, bool enabled, string longSignal, string shortSignal)
		{
			rs.High = High[0];
			rs.Low = Low[0];
			rs.Mid = (High[0] + Low[0]) / 2.0;
			rs.CaptureBarIndex = CurrentBar;

			bool canTradeToday = _tradesToday < MaxTradesPerDay;
			if (!enabled || !canTradeToday)
				return;

			double entryL = rs.High;
			double slL = StopLossMode == StopLossModeType.OppositeSide ? rs.Low : rs.Mid;
			double riskL = entryL - slL;
			double tpL = entryL + riskL * RiskReward;

			double entryS = rs.Low;
			double slS = StopLossMode == StopLossModeType.OppositeSide ? rs.High : rs.Mid;
			double riskS = slS - entryS;
			double tpS = entryS - riskS * RiskReward;

			bool longPasses = PassesSlFilter(riskL);
			bool shortPasses = PassesSlFilter(riskS);

			double currentEquity = GetCurrentEquity();
			int qtyL = MarginCappedQty(QtyForTrade(entryL, slL), currentEquity);
			int qtyS = MarginCappedQty(QtyForTrade(entryS, slS), currentEquity);

			// Manual pyramiding=0-equivalent -- see file header. Unmanaged mode has no
			// automatic EntriesPerDirection, so this replaces it: don't arm a side whose
			// direction already has a working entry order (any range) or an open position.
			bool longBlocked = HasWorkingOrOpenPosition(true);
			bool shortBlocked = HasWorkingOrOpenPosition(false);

			bool armedLong = false, armedShort = false;

			// Shared OCO id for the entry pair -- true engine-level OCO when
			// MaxTradesPerDay == 1 (matches Pine's oca_name/oca_type=cancel exactly, unlike
			// V1's OnExecutionUpdate-driven emulation). Harmless when only one side ends up
			// actually submitted below.
			string ocoId = MaxTradesPerDay == 1 ? ("OCO_" + longSignal.Substring(0, 2) + "_" + CurrentBar) : null;

			if (riskL > 0 && qtyL > 0 && longPasses && !longBlocked)
			{
				Order longOrder = SubmitStopEntry(true, qtyL, entryL, longSignal, ocoId);
				if (longOrder != null)
				{
					rs.LongEntryOrder = longOrder;
					rs.EntryLong = entryL;
					rs.SlLong = slL;
					rs.TpLong = tpL;
					armedLong = true;
				}
			}

			if (riskS > 0 && qtyS > 0 && shortPasses && !shortBlocked)
			{
				Order shortOrder = SubmitStopEntry(false, qtyS, entryS, shortSignal, ocoId);
				if (shortOrder != null)
				{
					rs.ShortEntryOrder = shortOrder;
					rs.EntryShort = entryS;
					rs.SlShort = slS;
					rs.TpShort = tpS;
					armedShort = true;
				}
			}

			rs.Active = armedLong || armedShort;

			if (ShowDebug)
			{
				Print(string.Format(
					"{0:yyyy-MM-dd HH:mm} {1}: LONG filter={2} blocked={3} qty={4} SLticks={5:F1} | SHORT filter={6} blocked={7} qty={8} SLticks={9:F1}",
					Time[0], longSignal.Replace(" LONG", ""),
					longPasses, longBlocked, qtyL, riskL / TickSize,
					shortPasses, shortBlocked, qtyS, riskS / TickSize));
			}
		}

		// ═══════════════════════ unmanaged order submission ═══════════════════════
		// ROOT CAUSE OF THE BAR-5 NRE: Account.CreateOrder()/Account.Submit() are meant for a
		// live or Playback-CONNECTED account. Strategy Analyzer's backtest engine has no such
		// account object wired up, so NT8 throws internally the moment CreateOrder tries to
		// touch it -- confirmed against NT8's own support forum guidance: "The Strategy
		// Analyzer does not have a specific account for backtesting scripts... use
		// SubmitOrderUnmanaged() if you are using the Unmanaged Approach." SubmitOrderUnmanaged
		// is a method on the STRATEGY itself (same family as EnterLongStopMarket), not on
		// Account, and works correctly in both Strategy Analyzer and live/Playback.
		private Order SubmitStopEntry(bool isLong, int quantity, double stopPrice, string signalName, string ocoId)
		{
			try
			{
				OrderAction action = isLong ? OrderAction.Buy : OrderAction.SellShort;
				return SubmitOrderUnmanaged(0, action, OrderType.StopMarket, quantity, 0.0, stopPrice, ocoId ?? string.Empty, signalName);
			}
			catch (Exception ex)
			{
				Print(string.Format("[MultiRangeBreakoutV2] SubmitStopEntry EXCEPTION for {0} at {1}: {2}\n{3}", signalName, Time[0], ex.Message, ex.StackTrace));
				return null;
			}
		}

		private bool HasWorkingOrOpenPosition(bool isLong)
		{
			MarketPosition dir = isLong ? MarketPosition.Long : MarketPosition.Short;
			if (Position.MarketPosition == dir) return true;

			return IsWorkingSameDirection(_r1.LongEntryOrder, true, isLong)
				|| IsWorkingSameDirection(_r1.ShortEntryOrder, false, isLong)
				|| IsWorkingSameDirection(_r2.LongEntryOrder, true, isLong)
				|| IsWorkingSameDirection(_r2.ShortEntryOrder, false, isLong)
				|| IsWorkingSameDirection(_r3.LongEntryOrder, true, isLong)
				|| IsWorkingSameDirection(_r3.ShortEntryOrder, false, isLong);
		}

		private bool IsWorkingSameDirection(Order order, bool orderIsLong, bool targetIsLong)
		{
			return order != null && orderIsLong == targetIsLong && IsWorkingState(order.OrderState);
		}

		private bool IsWorkingState(OrderState state)
		{
			return state == OrderState.Accepted || state == OrderState.Working
				|| state == OrderState.Submitted || state == OrderState.PartFilled
				|| state == OrderState.ChangePending || state == OrderState.Initialized;
		}

		private void CancelAllPendingEntries()
		{
			CancelIfWorking(_r1.LongEntryOrder);
			CancelIfWorking(_r1.ShortEntryOrder);
			CancelIfWorking(_r2.LongEntryOrder);
			CancelIfWorking(_r2.ShortEntryOrder);
			CancelIfWorking(_r3.LongEntryOrder);
			CancelIfWorking(_r3.ShortEntryOrder);
		}

		private void CancelIfWorking(Order order)
		{
			// CancelOrder (Strategy-level, same method the Managed approach uses) is the
			// correct call here -- Account.Cancel() has the same Strategy-Analyzer-account
			// problem as Account.CreateOrder() did (see SubmitStopEntry's comment).
			if (order != null && IsWorkingState(order.OrderState))
				CancelOrder(order);
		}

		private void CancelSameDirectionEntries(bool isLong, Order exceptOrder)
		{
			CancelIfSameDirection(_r1.LongEntryOrder, true, isLong, exceptOrder);
			CancelIfSameDirection(_r1.ShortEntryOrder, false, isLong, exceptOrder);
			CancelIfSameDirection(_r2.LongEntryOrder, true, isLong, exceptOrder);
			CancelIfSameDirection(_r2.ShortEntryOrder, false, isLong, exceptOrder);
			CancelIfSameDirection(_r3.LongEntryOrder, true, isLong, exceptOrder);
			CancelIfSameDirection(_r3.ShortEntryOrder, false, isLong, exceptOrder);
		}

		private void CancelIfSameDirection(Order candidate, bool candidateIsLong, bool targetDirection, Order exceptOrder)
		{
			if (candidate == null || candidate == exceptOrder || candidateIsLong != targetDirection) return;
			if (IsWorkingState(candidate.OrderState))
				CancelOrder(candidate);
		}

		private void CancelActiveExitBracket()
		{
			if (_activeSlOrder != null && IsWorkingState(_activeSlOrder.OrderState)) CancelOrder(_activeSlOrder);
			if (_activeTpOrder != null && IsWorkingState(_activeTpOrder.OrderState)) CancelOrder(_activeTpOrder);
			_activeSlOrder = null;
			_activeTpOrder = null;
		}

		// Unmanaged strategies must track order lifecycle themselves -- clear stale
		// references once an order reaches a terminal state so HasWorkingOrOpenPosition
		// and the cancel helpers never act on a dead order.
		protected override void OnOrderUpdate(Order order, double limitPrice, double stopPrice, int quantity, int filled, double averageFillPrice, OrderState orderState, DateTime time, ErrorCode error, string comment)
		{
			try
			{
				if (order == null) return;

				if (orderState == OrderState.Rejected)
					Print(string.Format("[MultiRangeBreakoutV2] ORDER REJECTED: {0} {1} qty={2} -- {3}", order.Name, order.OrderAction, quantity, comment));

				// NT8 documents that SubmitOrderUnmanaged() is non-blocking and its return
				// value can be assigned AFTER OnOrderUpdate/OnExecutionUpdate already fired for
				// that same order -- so match by signal name here as the authoritative source
				// of truth for entry-order tracking, on top of (not instead of) the return-value
				// assignment made at the call site in ProcessRangeCandle.
				SyncTrackedEntryOrder(order);

				bool terminal = orderState == OrderState.Cancelled || orderState == OrderState.Rejected || orderState == OrderState.Filled;
				if (!terminal) return;

				if (_r1.LongEntryOrder == order) _r1.LongEntryOrder = null;
				if (_r1.ShortEntryOrder == order) _r1.ShortEntryOrder = null;
				if (_r2.LongEntryOrder == order) _r2.LongEntryOrder = null;
				if (_r2.ShortEntryOrder == order) _r2.ShortEntryOrder = null;
				if (_r3.LongEntryOrder == order) _r3.LongEntryOrder = null;
				if (_r3.ShortEntryOrder == order) _r3.ShortEntryOrder = null;
				if (_activeSlOrder == order) _activeSlOrder = null;
				if (_activeTpOrder == order) _activeTpOrder = null;
			}
			catch (Exception ex)
			{
				Print(string.Format("[MultiRangeBreakoutV2] OnOrderUpdate EXCEPTION: {0}\n{1}", ex.Message, ex.StackTrace));
			}
		}

		private void SyncTrackedEntryOrder(Order order)
		{
			switch (order.Name)
			{
				case "R1 LONG": _r1.LongEntryOrder = order; break;
				case "R1 SHORT": _r1.ShortEntryOrder = order; break;
				case "R2 LONG": _r2.LongEntryOrder = order; break;
				case "R2 SHORT": _r2.ShortEntryOrder = order; break;
				case "R3 LONG": _r3.LongEntryOrder = order; break;
				case "R3 SHORT": _r3.ShortEntryOrder = order; break;
			}
		}

		protected override void OnExecutionUpdate(Execution execution, string executionId, double price, int quantity, MarketPosition marketPosition, string orderId, DateTime time)
		{
			try
			{
				if (execution == null || execution.Order == null || execution.Order.OrderState != OrderState.Filled)
					return;

				Order order = execution.Order;

				RangeState owningRange; bool isLong;
				if (TryFindEntryOrder(order, out owningRange, out isLong))
				{
					HandleEntryFilled(owningRange, isLong, order);
				}
				else if (order == _activeSlOrder || order == _activeTpOrder)
				{
					// OCO partner is cancelled automatically by NT8's account-level OCO linkage.
					_activeSlOrder = null;
					_activeTpOrder = null;
				}
			}
			catch (Exception ex)
			{
				Print(string.Format("[MultiRangeBreakoutV2] OnExecutionUpdate EXCEPTION: {0}\n{1}", ex.Message, ex.StackTrace));
			}
		}

		private bool TryFindEntryOrder(Order order, out RangeState range, out bool isLong)
		{
			range = null; isLong = false;
			if (_r1.LongEntryOrder == order) { range = _r1; isLong = true; return true; }
			if (_r1.ShortEntryOrder == order) { range = _r1; isLong = false; return true; }
			if (_r2.LongEntryOrder == order) { range = _r2; isLong = true; return true; }
			if (_r2.ShortEntryOrder == order) { range = _r2; isLong = false; return true; }
			if (_r3.LongEntryOrder == order) { range = _r3; isLong = true; return true; }
			if (_r3.ShortEntryOrder == order) { range = _r3; isLong = false; return true; }
			return false;
		}

		private void HandleEntryFilled(RangeState range, bool isLong, Order order)
		{
			// Prevent same-direction stacking from any OTHER already-working entry (any
			// range) now that this one has filled -- this is the other half of the manual
			// pyramiding=0 replacement (the arm-time half is in ProcessRangeCandle).
			CancelSameDirectionEntries(isLong, order);

			// Tear down the previous position's bracket -- covers the reversal case where
			// this fill flipped or reduced whatever was open before.
			CancelActiveExitBracket();

			if (Position.MarketPosition != MarketPosition.Flat)
			{
				double sl = isLong ? range.SlLong : range.SlShort;
				double tp = isLong ? range.TpLong : range.TpShort;
				int qty = Position.Quantity;
				string exitOco = "EXIT_" + CurrentBar + "_" + order.Name;
				OrderAction exitAction = isLong ? OrderAction.Sell : OrderAction.BuyToCover;

				try
				{
					// SubmitOrderUnmanaged, not Account.CreateOrder -- see SubmitStopEntry's
					// comment. Sharing exitOco between these two gives real engine-level OCO
					// for the SL/TP bracket pair.
					_activeSlOrder = SubmitOrderUnmanaged(0, exitAction, OrderType.StopMarket, qty, 0.0, sl, exitOco, order.Name + " SL");
					_activeTpOrder = SubmitOrderUnmanaged(0, exitAction, OrderType.Limit, qty, tp, 0.0, exitOco, order.Name + " TP");
				}
				catch (Exception ex)
				{
					Print(string.Format("[MultiRangeBreakoutV2] EXIT BRACKET EXCEPTION for {0} (sl={1}, tp={2}, qty={3}): {4}\n{5}", order.Name, sl, tp, qty, ex.Message, ex.StackTrace));
					_activeSlOrder = null;
					_activeTpOrder = null;
				}
			}

			_tradesToday++;
			if (_tradesToday >= MaxTradesPerDay)
			{
				CancelAllPendingEntries();
				_r1.Active = false; _r2.Active = false; _r3.Active = false;
			}
		}

		// ═══════════════════════ sizing / filter helpers (unchanged from V1) ═══════════════════════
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
			return SizingMode == SizingModeType.FixedContracts ? ContractsPerTrade : ContractsForRisk(entryPrice, slPrice);
		}

		private int MarginCappedQty(int desiredQty, double currentEquity)
		{
			if (desiredQty <= 0) return 0;
			int maxAffordable = MarginPerContract > 0 ? (int)Math.Floor(currentEquity / MarginPerContract) : desiredQty;
			return Math.Min(desiredQty, maxAffordable);
		}

		private double GetCurrentEquity()
		{
			double realized = Account.Get(AccountItem.RealizedProfitLoss, Currency.UsDollar);
			double unrealized = Position.MarketPosition != MarketPosition.Flat
				? Position.GetUnrealizedProfitLoss(PerformanceUnit.Currency, Close[0])
				: 0.0;
			return StartingCapital + realized + unrealized;
		}

		// ═══════════════════════ timezone / UTC helpers (unchanged from V1) ═══════════════════════
		private DateTime ToExchangeUtc(DateTime barTime)
		{
			DateTime unspecified = DateTime.SpecifyKind(barTime, DateTimeKind.Unspecified);
			try
			{
				return TimeZoneInfo.ConvertTimeToUtc(unspecified, _exchangeTz);
			}
			catch (ArgumentException)
			{
				return DateTime.SpecifyKind(barTime, DateTimeKind.Utc);
			}
		}

		private void GetTodayYmd(DateTime barUtc, out int year, out int month, out int day)
		{
			if (_useFixedOffset)
			{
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
				DateTime asIfUtc = new DateTime(year, month, day, hour, minute, 0, DateTimeKind.Utc);
				return asIfUtc.AddMinutes(-_offsetMinutes);
			}

			DateTime wallClock = new DateTime(year, month, day, hour, minute, 0, DateTimeKind.Unspecified);
			try
			{
				return TimeZoneInfo.ConvertTimeToUtc(wallClock, _namedTz);
			}
			catch (ArgumentException)
			{
				wallClock = wallClock.AddHours(1);
				return TimeZoneInfo.ConvertTimeToUtc(wallClock, _namedTz);
			}
		}

		// ═══════════════════════ visuals (unchanged from V1) ═══════════════════════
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
					"MULTI-RANGE BREAKOUT V2\nSL Filter: {0}\nSizing: {1}\nMargin/Contract: ${2:F0} (affords {3})\nMax Trades/Day: {4} (today: {5})\nR1/R2/R3 Active: {6}/{7}/{8}\nPosition: {9} {10}\nEquity: {11:F2}",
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
		public StopLossModeType StopLossMode { get; set; }

		[NinjaScriptProperty]
		[Range(1, 10)]
		[Display(Name = "Maximum Trades Per Day", Description = "Counted across ALL enabled ranges. 1 = only the very first breakout to fill (any range) is taken; everything else is cancelled. >1 = multiple ranges/sides can each fill independently up to this many total trades/day.", GroupName = "1. Strategy", Order = 3)]
		public int MaxTradesPerDay { get; set; }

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
		public SizingModeType SizingMode { get; set; }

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
		[Display(Name = "Starting Capital ($)", Description = "NOT present in the Pine script's code. Set this to match whatever your TradingView instance's Properties > Initial Capital actually is, or the margin cap will diverge.", GroupName = "3. Contract Sizing (Futures)", Order = 9)]
		public double StartingCapital { get; set; }

		[NinjaScriptProperty]
		[Display(Name = "Detection Mode", Description = "Named Timezone: DST-aware. Fixed UTC Offset: constant offset, never shifts for DST -- matches broker/MT5 server-time conventions.", GroupName = "4. Time Detection (shared by all ranges)", Order = 1)]
		public TimeDetectionModeType DetectionMode { get; set; }

		[NinjaScriptProperty]
		[Display(Name = "Named Timezone (if selected above)", GroupName = "4. Time Detection (shared by all ranges)", Order = 2)]
		public NamedTimezoneOption NamedTimezone { get; set; }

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
