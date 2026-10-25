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
// V3 -- ADDS "CANDLE CLOSE EXIT" AS A NEW EXIT STYLE
//
// V3 starts from V2 (MultiRangeBreakoutMultiRangeV2.cs), which fixed V1's
// "never takes shorts" bug by switching to NT8's Unmanaged order approach
// (SubmitOrderUnmanaged/CancelOrder instead of the Managed EnterXStopMarket/
// SetStopLoss/SetProfitTarget/Account.CreateOrder family -- see V2's own
// header for the full history of that fix, unchanged and still in force
// here). Everything about range detection, sizing, filters, timezone
// handling, and OCO/pyramiding replacement is copied from V2 verbatim.
//
// NEW IN V3: `ExitStyle`, with three modes --
//
//  1. FixedRiskReward (default) -- identical to V2: SL from StopLossMode
//     (Opposite Side / Midpoint), TP at Entry + Risk * RiskReward.
//
//  2. CandleCloseWithMidpointSl -- no fixed-price TP at all. SL is forced to
//     the range Midpoint (a real protective stop order, same as
//     StopLossMode=Midpoint would compute). Instead of a TP order, the
//     position is held and flattened at MARKET the moment the candle that
//     FILLED the entry finishes closing -- i.e. "let the candle that opened
//     the trade run until it closes, then get out," with the Midpoint stop
//     still live as a safety net in case price runs hard against the
//     position before that candle closes.
//
//  3. CandleCloseNoSl -- same "flatten when the fill candle closes" exit,
//     but with NO protective stop order submitted at all. The position rides
//     completely naked until the fill-bar closes, whatever the P&L is at
//     that instant. The Midpoint distance is still used internally as the
//     NOTIONAL risk figure for FixedCashRisk position sizing and the
//     SL-distance filter (there has to be SOME distance for those to work
//     from) -- it just never becomes a live order. Flagging this as a
//     deliberate design choice: if you'd rather FixedCashRisk sizing not
//     apply at all in this mode, say so and it can be changed to force
//     Fixed Contracts sizing instead when CandleCloseNoSl is selected.
//
// MECHANICS: "the candle that filled the entry" is tracked by CurrentBar at
// the moment OnExecutionUpdate reports the entry fill (_candleCloseExitFillBar).
// Every OnBarUpdate call checks, before anything else, whether CurrentBar has
// advanced past that fill bar -- the first time it has, that means the fill
// bar has now fully closed (Calculate.OnBarClose only ever fires on already-
// closed bars), so this is the correct "close of the fill candle" instant,
// and a market order is submitted to flatten. This reuses the exact same
// submit-at-N/fillable-from-N+1 reasoning already documented for range-candle
// entries elsewhere in this file -- nothing new there, just applied to an exit
// instead of an entry.
//
// KNOWN EDGE CASE (flagged, not silently handled): if a reversal fill happens
// on the SAME bar that would otherwise flatten an existing Candle-Close-Exit
// position (i.e. exactly one bar after that position's own fill bar), the
// ordering between "my flatten check" and "the new reversal fill's own order
// processing" within that single bar is not fully guaranteed. This mirrors
// the same class of same-bar-sequencing caveat already documented for the
// entry-pair OCO case (V1 limitation #1) -- rare, and Tick Replay narrows it
// the same way there.
// ═══════════════════════════════════════════════════════════════════════════

namespace NinjaTrader.NinjaScript.Strategies
{
	public enum ExitStyleType
	{
		[Description("Fixed Risk/Reward (SL + TP price levels)")]
		FixedRiskReward,
		[Description("Candle Close Exit - Keep Midpoint SL")]
		CandleCloseWithMidpointSl,
		[Description("Candle Close Exit - No Stop Loss")]
		CandleCloseNoSl
	}

	public class MultiRangeBreakoutMultiRangeV3 : Strategy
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

		// ── Candle-Close Exit tracking (V3) ──
		private bool _candleCloseExitPending = false;
		private int _candleCloseExitFillBar = -1;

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
				Description = "V3 (Unmanaged order approach + Candle Close Exit): adds an alternate exit style -- hold the position until the candle that filled the entry closes, then flatten at market -- alongside the original Fixed Risk/Reward TP. Same range/entry/sizing logic as V2 otherwise.";
				Name = "MultiRangeBreakoutMultiRangeV3";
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

				// Unmanaged order approach -- see V2's file header for why (opposite-direction
				// entries get silently dropped by the Managed approach otherwise).
				IsUnmanaged = true;

				// ---- 1. Strategy ----
				RiskReward = 0.5;
				StopLossMode = StopLossModeType.Midpoint;
				MaxTradesPerDay = 2;
				ExitStyle = ExitStyleType.FixedRiskReward;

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
					"[MultiRangeBreakoutV3] Exchange TZ = {0} | Detection mode = {1} | {2} | Unmanaged order approach active | ExitStyle = {3}",
					_exchangeTz.Id,
					DetectionMode,
					_useFixedOffset
						? string.Format("Fixed UTC offset = {0}h (no DST)", FixedUtcOffsetHours)
						: string.Format("Named TZ resolved to = {0}", _namedTz.Id),
					ExitStyle));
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
				Print(string.Format("[MultiRangeBreakoutV3] WARNING: could not resolve timezone '{0}' ({1}). Falling back to UTC -- session times will be WRONG until this is fixed.", windowsId, ex.Message));
				return TimeZoneInfo.Utc;
			}
		}

		protected override void OnBarUpdate()
		{
			try
			{
				OnBarUpdateCore();
			}
			catch (Exception ex)
			{
				Print(string.Format("[MultiRangeBreakoutV3] OnBarUpdate EXCEPTION at bar {0} ({1}): {2}\n{3}", CurrentBar, Time[0], ex.Message, ex.StackTrace));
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

			// Candle-Close Exit: once CurrentBar has advanced past the bar that filled the
			// entry, that fill bar has now fully closed (Calculate.OnBarClose only ever fires
			// on closed bars) -- flatten at market. Checked first, ahead of everything else.
			if (_candleCloseExitPending)
			{
				// DIAGNOSTIC: unconditional (not gated by ShowDebug) while we track down why
				// this isn't flattening as expected -- prints every bar while a flatten is
				// actually pending, so it stays bounded to just the relevant window.
				Print(string.Format("[CANDLE CLOSE EXIT] DIAGNOSTIC bar={0} time={1} fillBar={2} willFlattenNow={3} Position={4} {5}",
					CurrentBar, Time[0], _candleCloseExitFillBar, CurrentBar > _candleCloseExitFillBar, Position.MarketPosition, Position.Quantity));

				if (CurrentBar > _candleCloseExitFillBar)
				{
					FlattenPositionAtMarket("fill candle closed");
					_candleCloseExitPending = false;
				}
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

			// Both Candle-Close Exit styles anchor to the Midpoint: CandleCloseWithMidpointSl
			// uses it as a REAL protective stop; CandleCloseNoSl still uses the SAME distance
			// purely as the notional risk figure for FixedCashRisk sizing / the SL-distance
			// filter -- no live stop order is submitted for that variant. See HandleEntryFilled
			// for where the two diverge.
			bool useCandleCloseExit = ExitStyle != ExitStyleType.FixedRiskReward;

			double entryL = rs.High;
			double slL = useCandleCloseExit ? rs.Mid : (StopLossMode == StopLossModeType.OppositeSide ? rs.Low : rs.Mid);
			double riskL = entryL - slL;
			double tpL = entryL + riskL * RiskReward; // unused when useCandleCloseExit is true

			double entryS = rs.Low;
			double slS = useCandleCloseExit ? rs.Mid : (StopLossMode == StopLossModeType.OppositeSide ? rs.High : rs.Mid);
			double riskS = slS - entryS;
			double tpS = entryS - riskS * RiskReward;

			bool longPasses = PassesSlFilter(riskL);
			bool shortPasses = PassesSlFilter(riskS);

			double currentEquity = GetCurrentEquity();
			int qtyL = MarginCappedQty(QtyForTrade(entryL, slL), currentEquity);
			int qtyS = MarginCappedQty(QtyForTrade(entryS, slS), currentEquity);

			bool longBlocked = HasWorkingOrOpenPosition(true);
			bool shortBlocked = HasWorkingOrOpenPosition(false);

			bool armedLong = false, armedShort = false;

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
					"{0:yyyy-MM-dd HH:mm} {1}: LONG filter={2} blocked={3} qty={4} SLticks={5:F1} | SHORT filter={6} blocked={7} qty={8} SLticks={9:F1} | ExitStyle={10}",
					Time[0], longSignal.Replace(" LONG", ""),
					longPasses, longBlocked, qtyL, riskL / TickSize,
					shortPasses, shortBlocked, qtyS, riskS / TickSize, ExitStyle));
			}
		}

		// ═══════════════════════ unmanaged order submission ═══════════════════════
		private Order SubmitStopEntry(bool isLong, int quantity, double stopPrice, string signalName, string ocoId)
		{
			try
			{
				OrderAction action = isLong ? OrderAction.Buy : OrderAction.SellShort;
				return SubmitOrderUnmanaged(0, action, OrderType.StopMarket, quantity, 0.0, stopPrice, ocoId ?? string.Empty, signalName);
			}
			catch (Exception ex)
			{
				Print(string.Format("[MultiRangeBreakoutV3] SubmitStopEntry EXCEPTION for {0} at {1}: {2}\n{3}", signalName, Time[0], ex.Message, ex.StackTrace));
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

		// ═══════════════════════ Candle-Close Exit (V3) ═══════════════════════
		private void FlattenPositionAtMarket(string reason)
		{
			Print(string.Format("[CANDLE CLOSE EXIT] DIAGNOSTIC FlattenPositionAtMarket called at bar={0} time={1} Position={2} {3} reason={4}",
				CurrentBar, Time[0], Position.MarketPosition, Position.Quantity, reason));

			if (Position.MarketPosition == MarketPosition.Flat)
			{
				Print("[CANDLE CLOSE EXIT] DIAGNOSTIC already flat -- nothing to flatten (SL must have hit first, or entry never actually filled).");
				return;
			}

			// Cancel any still-live protective stop first -- otherwise a leftover sell/
			// buy-to-cover stop order could sit around after we flatten and accidentally open
			// a fresh position in the opposite direction if price later trades through it.
			CancelActiveExitBracket();

			OrderAction action = Position.MarketPosition == MarketPosition.Long ? OrderAction.Sell : OrderAction.BuyToCover;
			int qty = Position.Quantity;

			try
			{
				Order flattenOrder = SubmitOrderUnmanaged(0, action, OrderType.Market, qty, 0.0, 0.0, string.Empty, "CandleCloseExit");
				Print(string.Format("[CANDLE CLOSE EXIT] {0}: submitted market flatten for {1} {2} contract(s) ({3}). Returned order={4}, state={5}",
					Time[0], Position.MarketPosition, qty, reason,
					flattenOrder != null ? flattenOrder.Name : "NULL",
					flattenOrder != null ? flattenOrder.OrderState.ToString() : "N/A"));
			}
			catch (Exception ex)
			{
				Print(string.Format("[MultiRangeBreakoutV3] CandleCloseExit EXCEPTION: {0}\n{1}", ex.Message, ex.StackTrace));
			}
		}

		protected override void OnOrderUpdate(Order order, double limitPrice, double stopPrice, int quantity, int filled, double averageFillPrice, OrderState orderState, DateTime time, ErrorCode error, string comment)
		{
			try
			{
				if (order == null) return;

				if (orderState == OrderState.Rejected)
					Print(string.Format("[MultiRangeBreakoutV3] ORDER REJECTED: {0} {1} qty={2} -- {3}", order.Name, order.OrderAction, quantity, comment));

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
				Print(string.Format("[MultiRangeBreakoutV3] OnOrderUpdate EXCEPTION: {0}\n{1}", ex.Message, ex.StackTrace));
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
					// OCO partner (Fixed Risk/Reward mode) is cancelled automatically by NT8's
					// account-level OCO linkage. If this was the Midpoint SL under a
					// Candle-Close Exit style, the position is already flat -- no pending
					// flatten needed any more.
					Print(string.Format("[CANDLE CLOSE EXIT] DIAGNOSTIC bracket order filled: {0} at bar={1} time={2} -- clearing pending flatten.",
						order.Name, CurrentBar, Time[0]));
					_activeSlOrder = null;
					_activeTpOrder = null;
					_candleCloseExitPending = false;
				}
				else
				{
					Print(string.Format("[CANDLE CLOSE EXIT] DIAGNOSTIC UNMATCHED fill: order={0} action={1} at bar={2} time={3} -- did not match any tracked entry or bracket order.",
						order.Name, order.OrderAction, CurrentBar, Time[0]));
				}
			}
			catch (Exception ex)
			{
				Print(string.Format("[MultiRangeBreakoutV3] OnExecutionUpdate EXCEPTION: {0}\n{1}", ex.Message, ex.StackTrace));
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
			// range) now that this one has filled -- manual pyramiding=0 replacement.
			CancelSameDirectionEntries(isLong, order);

			// Tear down the previous position's bracket -- covers the reversal case where
			// this fill flipped or reduced whatever was open before.
			CancelActiveExitBracket();

			if (Position.MarketPosition != MarketPosition.Flat)
			{
				if (ExitStyle == ExitStyleType.FixedRiskReward)
				{
					double sl = isLong ? range.SlLong : range.SlShort;
					double tp = isLong ? range.TpLong : range.TpShort;
					int qty = Position.Quantity;
					string exitOco = "EXIT_" + CurrentBar + "_" + order.Name;
					OrderAction exitAction = isLong ? OrderAction.Sell : OrderAction.BuyToCover;

					try
					{
						_activeSlOrder = SubmitOrderUnmanaged(0, exitAction, OrderType.StopMarket, qty, 0.0, sl, exitOco, order.Name + " SL");
						_activeTpOrder = SubmitOrderUnmanaged(0, exitAction, OrderType.Limit, qty, tp, 0.0, exitOco, order.Name + " TP");
					}
					catch (Exception ex)
					{
						Print(string.Format("[MultiRangeBreakoutV3] EXIT BRACKET EXCEPTION for {0} (sl={1}, tp={2}, qty={3}): {4}\n{5}", order.Name, sl, tp, qty, ex.Message, ex.StackTrace));
						_activeSlOrder = null;
						_activeTpOrder = null;
					}
				}
				else
				{
					// Candle-Close Exit: no fixed TP order. CandleCloseWithMidpointSl still
					// attaches a real protective stop at the Midpoint; CandleCloseNoSl attaches
					// nothing. Either way, arm the "flatten when the fill bar closes" exit.
					if (ExitStyle == ExitStyleType.CandleCloseWithMidpointSl)
					{
						double sl = isLong ? range.SlLong : range.SlShort;
						int qty = Position.Quantity;
						OrderAction exitAction = isLong ? OrderAction.Sell : OrderAction.BuyToCover;

						try
						{
							_activeSlOrder = SubmitOrderUnmanaged(0, exitAction, OrderType.StopMarket, qty, 0.0, sl, string.Empty, order.Name + " SL");
						}
						catch (Exception ex)
						{
							Print(string.Format("[MultiRangeBreakoutV3] Candle-Close SL EXCEPTION for {0} (sl={1}, qty={2}): {3}\n{4}", order.Name, sl, qty, ex.Message, ex.StackTrace));
							_activeSlOrder = null;
						}
					}
					// ExitStyleType.CandleCloseNoSl: deliberately no protective order at all.

					_candleCloseExitPending = true;
					_candleCloseExitFillBar = CurrentBar;
					Print(string.Format("[CANDLE CLOSE EXIT] DIAGNOSTIC ARMED at bar={0} time={1} order={2} ExitStyle={3} Position={4} {5} SL order={6}",
						CurrentBar, Time[0], order.Name, ExitStyle, Position.MarketPosition, Position.Quantity,
						_activeSlOrder != null ? _activeSlOrder.OrderState.ToString() : "none"));
				}
			}

			_tradesToday++;
			if (_tradesToday >= MaxTradesPerDay)
			{
				CancelAllPendingEntries();
				_r1.Active = false; _r2.Active = false; _r3.Active = false;
			}
		}

		// ═══════════════════════ sizing / filter helpers (unchanged from V2) ═══════════════════════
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

		// ═══════════════════════ timezone / UTC helpers (unchanged from V2) ═══════════════════════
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

		// ═══════════════════════ visuals (unchanged from V2) ═══════════════════════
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
					"MULTI-RANGE BREAKOUT V3\nExit Style: {0}\nSL Filter: {1}\nSizing: {2}\nMargin/Contract: ${3:F0} (affords {4})\nMax Trades/Day: {5} (today: {6})\nR1/R2/R3 Active: {7}/{8}/{9}\nPosition: {10} {11}\nEquity: {12:F2}",
					ExitStyle,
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
		[Display(Name = "Risk / Reward", Description = "Used only when Exit Style = Fixed Risk/Reward.", GroupName = "1. Strategy", Order = 1)]
		public double RiskReward { get; set; }

		[NinjaScriptProperty]
		[Display(Name = "Stop Loss", Description = "Used only when Exit Style = Fixed Risk/Reward. Candle Close Exit styles always use the Midpoint.", GroupName = "1. Strategy", Order = 2)]
		public StopLossModeType StopLossMode { get; set; }

		[NinjaScriptProperty]
		[Range(1, 10)]
		[Display(Name = "Maximum Trades Per Day", Description = "Counted across ALL enabled ranges. 1 = only the very first breakout to fill (any range) is taken; everything else is cancelled. >1 = multiple ranges/sides can each fill independently up to this many total trades/day.", GroupName = "1. Strategy", Order = 3)]
		public int MaxTradesPerDay { get; set; }

		[NinjaScriptProperty]
		[Display(Name = "Exit Style", Description = "Fixed Risk/Reward: SL + TP price levels (StopLossMode + RiskReward above). Candle Close Exit - Keep Midpoint SL: no fixed TP, hold until the fill candle closes then flatten at market, with a real Midpoint stop live the whole time. Candle Close Exit - No Stop Loss: same candle-close flatten, but no protective stop order at all.", GroupName = "1. Strategy", Order = 4)]
		public ExitStyleType ExitStyle { get; set; }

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
		[Display(Name = "Sizing Mode", Description = "Fixed Contracts: same qty every trade. Fixed Cash Risk: qty recalculated so $ risk if stopped stays close to a fixed amount (Candle Close Exit - No Stop Loss uses the Midpoint distance as the notional risk figure here, even though no live stop order is placed).", GroupName = "3. Contract Sizing (Futures)", Order = 1)]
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
