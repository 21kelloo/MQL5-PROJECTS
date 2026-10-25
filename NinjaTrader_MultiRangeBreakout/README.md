# MultiRangeBreakoutMultiRange — NinjaScript port

1:1 behavioral port of the "6AM+ Pending Breakout — Multi-Range" Pine v6 strategy.
`MultiRangeBreakoutMultiRange.cs` is the complete file — every non-mechanical
translation decision is commented inline (search for `PINE:` / `NT8:`), and a
full list of known, deliberate platform-parity limitations is in the header
comment block at the top of the file. Read that block first.

## Install

1. NinjaTrader 8 → **Tools → Edit NinjaScript → Strategy...** → **New**, name it
   `MultiRangeBreakoutMultiRange`, then replace the generated file's contents
   with this one — or simpler: copy `MultiRangeBreakoutMultiRange.cs` directly
   into `Documents\NinjaTrader 8\bin\Custom\Strategies\`.
2. In the NinjaScript Editor, press **F5** (Compile). Fix/report back any
   compiler errors — this was written and reviewed carefully but not compiled
   inside an actual NT8 instance, since I don't have one available here.
3. Apply it to a chart or add it in **Strategy Analyzer**.

## Backtesting it comparably to your TradingView results

- **Instrument & contract**: use the same underlying (e.g. MNQ) and the same
  kind of series TradingView was on (continuous vs. a specific contract
  month). Note: `TickSize`/`TickValue` are plain numeric inputs on this
  strategy (by design, per the spec) — they do NOT come from NT8's instrument
  master, so a mismatch between them and the instrument you actually attach
  the strategy to won't crash anything, but it will silently make the
  strategy's own sizing math wrong. Set them to match the real contract.
- **Data series / timeframe**: match whatever TradingView chart the Pine
  script ran on. 1-minute is the safest choice — anything coarser and the
  strategy's own on-chart notice will remind you (`ShowTimeframeNotice`),
  since range-candle detection is only as precise as the bar period.
- **Tick Replay**: in Strategy Analyzer's Data Series settings, enable Tick
  Replay if you have the historical tick data / license for it. This gives
  NT8 the most realistic intrabar high/low sequencing, which matters
  specifically for the same-bar double-stop-touch edge case flagged as
  limitation #1/#3 in the code header. Without it, NT8 (like TradingView's own
  bar-based engine) has to make an internal assumption about which side of a
  bar was touched first.
- **Commission**: the Pine `strategy()` call sets none in code — but
  TradingView's Strategy Tester **Properties** tab can override commission
  independently of the script, and that setting isn't visible from the source
  alone. Check what your live TradingView instance actually has configured
  there, and set the identical commission (per-contract $, or none) in NT8's
  Strategy Analyzer **Instruments** tab.
- **Slippage**: same caveat — match whatever TradingView's Properties tab
  slippage (in ticks) actually is; the strategy code itself doesn't set any.
- **Account / margin**: point Strategy Analyzer at Sim101 (or similar) with
  enough simulated cash that NT8's own account-level margin checks never
  independently block an order — the strategy already does its own margin
  math manually (`MarginPerContract`), decoupled from the account.
- **Date range**: match the exact start/end dates used in the TradingView
  backtest.
- **Comparing results**: after running, compare the Trade List and
  Performance tab (net profit, win rate, profit factor, max drawdown) against
  TradingView's Strategy Tester for the same range. Expect some residual
  variance even with everything above matched — see the code header's
  limitations list (same-bar sequencing, OCO timing, equity-mirror timing) —
  that's normal cross-platform variance, not necessarily a bug in the port.

## V2 — fixes "never takes shorts"

V1 uses NT8's Managed order approach, which has a hard-coded rule (see NT8
Help Guide: "Internal Order Handling Rules that Reduce Unwanted Positions")
that silently drops a new entry order in one direction while an entry order
in the opposite direction is already working. Since V1 submits the long stop
first and the short stop second in the same bar, the long always wins that
race and the short is always the one dropped — confirmed by this exact line
in the NT8 Output window during a real run:

```
An Enter() method to submit an entry order at '...' has been ignored.
Please search on the term 'Internal Order Handling Rules that Reduce
Unwanted Positions' in the Help Guide for detailed explanation.
```

**`MultiRangeBreakoutMultiRangeV2.cs`** fixes this by switching to NT8's
**Unmanaged** order approach (`IsUnmanaged = true`), where that automatic
protection doesn't apply — a working buy-stop and a working sell-stop can
coexist, which is exactly what this strategy needs. As a side benefit, it
also gets real order-engine-level OCO for the entry pair (V1's limitation
#1) for free, via a shared `oco` id string on both orders instead of the
`OnExecutionUpdate`-driven emulation V1 used.

**Second bug found while testing this fix**: the first pass at V2 submitted
orders via `Account.CreateOrder()`/`Account.Submit()`/`Account.Cancel()`,
which threw a `NullReferenceException` from inside NT8's own code the moment
a range actually tried to arm. Root cause: those `Account.*` methods are for
a live or Playback-*connected* account, and Strategy Analyzer's backtest
engine has no such account wired up — confirmed against NT8's own support
forum ("The Strategy Analyzer does not have a specific account for
backtesting scripts... use `SubmitOrderUnmanaged()` if you are using the
Unmanaged Approach"). V2 now uses `SubmitOrderUnmanaged()` for submission and
`CancelOrder()` for cancellation — both are methods on the strategy itself
(same family as `EnterLongStopMarket`/`CancelOrder` from the Managed
approach) and work correctly in both Strategy Analyzer and live/Playback.
`Account.Get(...)` (read-only, used for the equity mirror) was never the
problem and is unchanged.

Going Unmanaged also removes NT8's automatic `EntriesPerDirection`
protection, which V1 was relying on to approximate Pine's `pyramiding=0`
(no same-direction stacking). V2 replaces that with a small manual check
(`HasWorkingOrOpenPosition`) before arming each side, so behavior stays the
same as V1 in every other respect — this is the only other new logic in the
file. Everything else (timezone handling, sizing math, SL filter, visuals,
property surface) is copied unchanged from V1.

**Important dependency**: V2's file does not redeclare the shared enum types
(`StopLossModeType`, `SizingModeType`, `TimeDetectionModeType`,
`NamedTimezoneOption`) — it reuses the ones declared in
`MultiRangeBreakoutMultiRange.cs` (V1), since both compile into the same
NinjaScript assembly. **Keep V1's file in the same Strategies folder even if
you only ever run V2** — V2 will fail to compile without it.

Both V1 and V2 are kept side by side on purpose (nothing in V1 was modified)
so you can compare them or fall back if needed. Install V2 the same way as
V1 (copy the .cs file into `Documents\NinjaTrader 8\bin\Custom\Strategies\`
alongside V1's, then F5 in the NinjaScript Editor) and re-run the same
backtest — the short side should now actually take trades.

## V3 — adds a "Candle Close Exit" style, alongside the original TP

**`MultiRangeBreakoutMultiRangeV3.cs`** starts from V2 (same Unmanaged-approach
order handling, unchanged) and adds a new `Exit Style` input with three modes:

1. **Fixed Risk/Reward** (default) — identical to V2/V1: SL from `Stop Loss`
   mode, TP at `Entry + Risk * RiskReward`.
2. **Candle Close Exit - Keep Midpoint SL** — no fixed-price TP at all. SL is
   forced to the range Midpoint (a real protective stop, live the whole
   time). Instead of a TP order, the position is held and flattened at
   **market** the instant the candle that *filled the entry* finishes
   closing — "let the candle that opened the trade run until it closes, then
   get out," with the Midpoint stop as a safety net in case price runs hard
   against the position before that candle closes.
3. **Candle Close Exit - No Stop Loss** — the same "flatten when the fill
   candle closes" exit, but with **no protective stop order at all**. The
   position rides completely naked until the fill bar closes, whatever the
   P&L is at that instant. The Midpoint distance is still used internally as
   the *notional* risk figure for Fixed Cash Risk position sizing and the
   SL-distance filter (there has to be some distance for those to work from)
   — it just never becomes a live order. If you'd rather Fixed Cash Risk
   sizing not apply in this mode at all (falling back to Fixed Contracts
   instead), say so and it's a small change.

**How "candle that filled the entry" is tracked**: the strategy records
`CurrentBar` at the instant `OnExecutionUpdate` reports the entry fill. Every
subsequent bar checks, before anything else, whether `CurrentBar` has moved
past that recorded bar — the first time it has, the fill bar has necessarily
just fully closed (`Calculate.OnBarClose` only ever fires on already-closed
bars), so a market order flattens the position right then. This reuses the
exact same "submit at bar N, fillable starting bar N+1" timing already
documented for range-candle entries elsewhere in the file, just applied to an
exit instead of an entry.

**Known edge case** (flagged, not silently papered over): if a reversal fill
happens on the exact bar that would otherwise flatten an existing Candle
Close Exit position, the ordering between "the flatten check" and "the new
reversal fill's own processing" within that one bar isn't fully guaranteed —
the same class of same-bar-sequencing caveat already documented for the
entry-pair OCO case (V1 limitation #1). Rare, and Tick Replay narrows it the
same way it does there.

V3 depends on V1's shared enums the same way V2 does (`StopLossModeType`,
`SizingModeType`, `TimeDetectionModeType`, `NamedTimezoneOption`) — keep V1's
file present even if you only run V3. `ExitStyleType` is new and declared
directly in V3's own file. All three versions (V1, V2, V3) are kept side by
side; nothing in V1 or V2 was modified for this change.
