# Portfolio EA — Technical Documentation

`ORB Trial 39 / Trial 16 / Trial 6` + `VWAP Pullback` (NAS100/USTEC) + `SmashDay` + `GoldSpring Turtle Soup` (gold), packaged into one production MQL5 EA. Any combination of the 4 strategy families can run at once, across 2 different symbols (the chart symbol for ORB/VWAP, a separately-configured gold symbol for SmashDay/GoldSpring).

## 1. EA architecture

One compiled entry point (`PortfolioEA.mq5`) `#include`s logically-separated `.mqh` files — MQL5 can only compile a single `.mq5`, so this is the standard way to get real physical/logical separation for an EA this size:

```
PortfolioEA/
  PortfolioEA.mq5              OnInit/OnTick/OnDeinit/OnTradeTransaction, strategy enable flags, wiring
  Core/
    Types.mqh                   Enums (EOrbVariant, ERiskMode, ETradeDirMode, ...), shared structs
    MagicNumbers.mqh             The 6 magic-number constants (single source of truth)
    SymbolUtils.mqh               IndexPointsToPrice, IsMarketOpenForSymbol (shared across engines)
    SessionUtils.mqh               DST-aware broker-time session helpers (shared engine, per-strategy tables)
    PositionUtils.mqh               Magic-number-filtered position + PENDING-ORDER helpers, raw SL/TP modify
    Indicators.mqh                   WilderATR / EMA, ported 1:1 from quant_research/core/indicators.py
  Risk/
    LotSizing.mqh                   Shared CalcLotSize (Fixed Lots / Fixed $ / % Equity), symbol-parameterized
    RiskManager.mqh                   Portfolio-level safety gate, aggregates across ALL symbols this EA trades
  Strategies/
    ORB_Engine.mqh                    ONE reusable ORB engine class (all 3 trials are instances of this)
    ORB_TrialParams.mqh                Hardcoded factory functions: GetOrbTrial39/16/6Params()
    VWAP_PullbackEngine.mqh             Direct port of NAS100_VWAP_Pullback_EA.mq5, hardcoded
    SmashDayEngine.mqh                   Ported from PORTIFOLIO 2.9 NEWLY.mq5's CSmashDay, hardcoded
    GoldSpringEngine.mqh                  Ported from PORTIFOLIO 2.9 NEWLY.mq5's CGoldSpring, hardcoded
  Dashboard/
    Dashboard.mqh                        Single on-chart panel, 4 strategy rows
  Logging/
    TradeLog.mqh                          `[ORB-TrialNN]` / `[VWAP]` / `[SmashDay]` / `[GoldSpring]`-tagged Print() helpers
```

Every strategy-defining value (session times, SL/TP, trade limits, entry/exit logic) is **hardcoded inside each `Strategies/*.mqh` file — there is no `input` for any of it.** The Inputs dialog only exposes strategy *selection*, the gold *symbol* (a broker/environment mapping, not a strategy parameter — see §5b), and portfolio-level *risk/safety* settings. This is deliberate: it structurally prevents a tested value from ever being changed via the Inputs dialog, a `.set` file, or an optimizer run.

## 2. Strategy architecture — the critical finding

**Trial 39/16/6's parameters did NOT come from the raw MQL5 EA (`ORB/ORB_Scalper_v2.mq5`).** They came from optimizing a separate, more general Python research strategy (`quant_research/strategies/orb_scalper.py`, `ORBScalperStrategy`) that its own docstring describes as "inspired by, not a port of" the MQL5 EA. `run_orb_is_oos.py` swept exactly 6 keys — `sl_mode`, `fixed_sl_points`, `tp_mode`, `fixed_tp_points`, `tp_risk_reward`, `max_trades_per_day` — with every other parameter at that class's own `param_space()` default (`fixed_params={}`).

The two diverge materially:

| | Raw `ORB_Scalper_v2.mq5` EA | Validated `ORBScalperStrategy` (what Trial 39/16/6 actually are) |
|---|---|---|
| Session | Broker-time DST approximation, ~15:30/16:30 (evening/CFD session) | NYSE 09:30 ET cash-session open, real timezone/DST |
| Trigger | Close beyond OR edge **AND** matching candle color | Close beyond OR edge only |
| TP | Fixed index-points only | Fixed index-points **or** risk:reward × SL distance |
| Trade limit | 3 discrete modes (1/day, 1L+1S, unlimited) | Free numeric cap |

**Per your explicit decision, this build hardcodes the validated `ORBScalperStrategy` behavior** — this is what actually produced the backtest stats you're relying on. Feeding the raw EA's own logic the 6 trial numbers would silently create a never-tested strategy (no cap-of-2 equivalent for Trial 16; no risk:reward TP at all for Trial 39/6).

**VWAP Pullback — corrections (confirmed 2026-08-16):** the compiled `NAS100_VWAP_Pullback_EA.ex5`/`.mq5` sitting in `MQL5/Experts` is **stale** — `nas100_vwap_pullback.py` (the Python research port) was refined afterward and never recompiled back into the standalone EA. Cross-checked against 3 real Python reference backtests (`quant_research/runs/single_backtest/nq_2021_now_1contract{,_consecutive,_reentry}_*_stats.json`), the raw EA differs from the validated strategy in **three** places, not just one:

1. `reenter_on_new_pullback = True` — re-arm immediately for another qualifying pullback within the SAME continuing bias, not the raw EA's one-trade-per-bias-cycle state machine (only re-arms on a bias flip — this was the root cause of the first artificially flat equity curve caught during validation).
2. **Session = real NYSE cash-session ET time** — market open 09:30 ET, no-trade-before 10:30 ET, last entry 15:30 ET, force close 15:55 ET (all 3 reference runs use `session_timezone="America/New_York"`) — **not** the raw EA's declared evening/CFD broker-time defaults (16:30/17:30/22:30/22:55). This was silently wrong in the first corrected build too (an entire session shift, not just the re-arm logic) and produced a second round of "doesn't match" equity curves before being caught.
3. `max_trades_per_day = 4` (not the raw EA's declared default of 3). `consecutive_loss_reset = True` also matches the 2 most recent reference runs.

**This build now hardcodes all of the above.** Session broker-time literals use the same broker = ET + 7h conversion as the ORB trials (§5) — **empirically measured against the live Tickmill terminal on 2026-08-16**, not guessed (see §5 for the method and the earlier +8h regression it replaced). Everything else (VWAP calc, confluence thresholds, SL/TP) already matched.

## 3–5. Per-trial / VWAP implementation

### ORB engine (`Strategies/ORB_Engine.mqh`)

One `COrbEngine` class, instantiated 3 times (once per trial) with a different hardcoded `SOrbTrialParams` struct from `ORB_TrialParams.mqh`. Ports **every** key in `ORBScalperStrategy.param_space()` — not just the 6 `run_orb_is_oos.py` swept — as real, present code:

- Opening Range: bar-scan of the breakout timeframe (M5) after the window closes — reused directly from `ORB_Scalper_v2.mq5`'s `ComputeOpeningRange()` mechanism (numerically identical to the Python engine's M1 accumulation for a session-aligned duration; a safe substitution, not a behavior change).
- Breakout trigger: all 3 modes — `close` (beyond OR edge only, no candle-color check — what Trial 39/16/6 use), `touch` (closed-bar high/low beyond the edge), `next_bar_confirm` (break arms a pending signal; the following bar's close must confirm it, including the Python source's exact quirk that a pending signal is deferred, not cleared, while a position is open).
- Entry filters: trend, EMA, session-VWAP (`Core/Indicators.mqh` ports `WilderATR`/`EMA` 1:1 from `quant_research/core/indicators.py`), ATR, volatility (rolling OR-range history vs. a multiplier), volume (rolling average vs. a multiplier), day-of-week, and the reserved news-filter no-op — each independently toggleable, each with its own rolling state where the Python source has one (multi-day range/volume history is explicitly **not** reset daily, matching `_perform_daily_reset`).
- Direction mode (both/long-only/short-only).
- SL: `fixed_points` or `range_edge`. TP: `fixed_points` or `risk_reward` = SL distance × multiple.
- Trade management: breakeven (trigger + buffer), trailing stop (fixed distance or ATR × multiple, with its own trigger), time-stop.
- Daily risk: trade/loss caps, profit-target, loss-limit, and `stop_after_mode` (none / first-winner / first-loser / N-trades).

All three trials leave every one of these at its OFF/default value (verified against `param_space()` defaults and `run_orb_is_oos.py`'s `fixed_params={}`) — the logic is fully implemented and reachable regardless, not gated out as dead code, so a future trial that *does* use one of these needs no engine changes, only a new hardcoded params struct.

### Trial parameters (`Strategies/ORB_TrialParams.mqh`)

| | Trial 6 | Trial 16 | Trial 39 |
|---|---|---|---|
| SL mode | fixed_points | fixed_points | fixed_points |
| SL points | 50 | 90 | 50 |
| TP mode | risk:reward | fixed_points | risk:reward |
| TP (points / R:R) | 100 pts / **0.8R** | **65 pts** / 0.2R | 95 pts / **1.2R** |
| Max trades/day | 4 | 2 | 4 |
| Max losses/day | 2 (default) | 2 (default) | 2 (default) |

Session, breakout timeframe (M5), OR duration (15 min), and `breakout_beyond_points` (0) are identical across all 3 (all at `param_space()` defaults, never swept).

**Broker-time calibration (corrected 2026-08-17):** the validated session is real NYSE 09:30 ET. MQL5 has no timezone database — both source EAs solve this the same way (a DST-approximated broker-time table, calibrated once per broker). The broker-time constants in `ORB_TrialParams.mqh` (16:30 / 22:30 / 22:55) use **broker = ET + 7h**, measured directly against the live Tickmill terminal: a read-only `MetaTrader5` Python query (`mt5.initialize()` attaching to the already-running terminal, `mt5.symbol_info_tick(...)`) compared a live tick's timestamp to real system UTC time — broker was UTC+3, ET was UTC-4 (EDT) that day, giving +7h. The earlier +8h figure was an unverified guess reused from an unrelated EA/broker context, and produced a real, measured equity-curve regression in Strategy Tester before this fix (see §2's VWAP correction history for the parallel case). This should hold across DST season if your broker follows EU-style DST (see `SessionUtils.mqh` header for the reasoning and its limits); if you ever switch broker/account, re-measure with the same method rather than assume +7h still applies.

### VWAP Pullback (`Strategies/VWAP_PullbackEngine.mqh`)

Ports every function in `NAS100_VWAP_Pullback_EA.mq5` (`RecomputeVWAPSeries`, `GetLiveVWAP`, `ComputePct`, `EvaluateConfluence`, `UpdateTrendEngine`, `IsQualifyingM5Pullback`, `ProcessCompletedM5Bar`, `IsEntryAllowed`, `TryEnterTrade`, `PerformDailyReset`), with the EA's own declared input **defaults** hardcoded (trend threshold 0.10%, SL 80 pts, long TP 40 / short TP 50 pts, max 3 trades/2 losses per day, Summer/Winter session tables taken verbatim from the `.mq5` source — no ET-conversion needed here since the EA's own session already *is* broker time) — **except** `ProcessCompletedM5Bar`'s post-trade state transition, which re-arms to `WAITING_PULLBACK` (`reenter_on_new_pullback=True`) instead of the raw EA's `TRADE_TAKEN_WAIT_RESET`; see §2's correction above.

**Not carried over:** on-chart VWAP line / OR lines / trade arrows (cosmetic drawing only, no effect on signals) — the shared Dashboard panel is this EA's sole visual surface, kept deliberately simple per the spec ("not excessively complicated").

### SmashDay (`Strategies/SmashDayEngine.mqh`) — new

Ported from `PORTIFOLIO 2.9 NEWLY.mq5`'s `CSmashDay` (verified as the current, correct version against the standalone `mysamples/SmashDay.mq5` v1.40 — same core pattern logic, the portfolio version just added symbol-parametrization and the optional extras below). Larry Williams breakout on each new bar (H4): a bar closing below the bar-before-that's low arms a **long** stop at the prior bar's high; closing above arms a **short** stop at the prior bar's low. SL = the prior bar's opposite extreme; TP = `entry ± reward × range` (reward=2.0). One pending order at a time, replaced every new bar. Optional (all hardcoded from the reference's own defaults):
- **Stop-and-reverse** (`useStopReverse=true`): a fresh opposite-direction setup can fire while already in a position; on a netting account the reversing order's volume absorbs the old position's volume, on a hedging account the old position is explicitly closed once the new one fills.
- Breakeven and ATR-based HHV/LLV trailing stop — both **off** by default (`useBreakeven=false`, `useAtrTrail=false`), same as the reference.
- Max spread guard (30 pts).

### GoldSpring Turtle Soup (`Strategies/GoldSpringEngine.mqh`) — new

Ported from `PORTIFOLIO 2.9 NEWLY.mq5`'s `CGoldSpring` (verified against the standalone `mysamples/GoldSpringTurtleSoup_EA.mq5` v1.00 — same reasoning as SmashDay above). Classic false-breakout reversal on each new bar (H4): reference level = 3-bars-ago extreme; the bar 2-bars-ago must have broken beyond it (the "false breakout"); the bar 1-bar-ago must have reversed back beyond the reference level (the "turtle soup" confirmation bar). Entry = confirmation bar's extreme (stop order), SL = the breakout bar's extreme, TP = `entry ± RR × risk` (RR=1.0). Hardcoded from the reference's own defaults: day-of-week filter enabled with all weekdays allowed (Mon–Fri), cancel-pending-on-retest **on**, pending-order expiry **off** (0 bars), one-trade-at-a-time **off**.

Both strategies size positions via this EA's own shared `Risk/LotSizing.mqh` (not the reference's separate, parallel `CalcLots`/`ClampToAvailableMargin` — functionally equivalent, already margin-aware, no need for a second system) and gate every entry through the same `Risk/RiskManager.mqh` as ORB/VWAP.

## 5b. Gold symbol — user-editable, not hardcoded

Unlike every other strategy-defining value in this EA, the trading **symbol** for SmashDay/GoldSpring is a real `input` (`InpSD_Symbol`, `InpGS_Symbol`, both defaulting to `"XAUUSD"`) — an explicit user decision. Gold ticker naming varies by broker (`XAUUSD`, `XAUUSD+`, `GOLD`, ...; the reference portfolio itself was built for a different account using `"XAUUSD+"`) and is a pure environment/broker-mapping concern, not part of the tested strategy logic — the same category as the broker-time calibration in §5, not the category of "don't let this be accidentally changed." `"XAUUSD"` was confirmed visible with live bid/ask in the Tickmill Market Watch before being set as the default.

## 6–7. Strategy selection & isolation

| Strategy | Symbol | Selector |
|------|------|----------|
| ORB Trial39 / Trial16 / Trial6 | Chart symbol (`_Symbol`) | `InpEnableOrb` + `InpOrbVariant` |
| VWAP Pullback | Chart symbol (`_Symbol`) | `InpEnableVwap` |
| SmashDay | `InpSD_Symbol` (default `XAUUSD`) | `InpEnableSmashDay` |
| GoldSpring Turtle Soup | `InpGS_Symbol` (default `XAUUSD`) | `InpEnableGoldSpring` |

Four independent enable booleans (not a single mode enum — with 4 strategy families, any combination is valid, and an enum would need 16 cases) select which strategies are active; `InpOrbVariant` picks which trial when ORB is enabled. At most one ORB engine instance ever runs (whichever trial is selected), alongside any combination of the other 3.

**Isolation mechanism:** every engine is constructed with exactly one magic number (`Core/MagicNumbers.mqh`) and every position/deal lookup — entry gating, force-close, `OnTradeTransaction` routing — filters on `(POSITION_SYMBOL == <this engine's symbol> && POSITION_MAGIC == <this engine's magic>)`. No engine ever queries or closes a position without that filter, so one strategy structurally cannot see or touch another's trades, even across the 2 different symbols this EA now trades. `OnTradeTransaction` dispatches by magic number alone (not `_Symbol`, since SmashDay/GoldSpring's deals are never on the chart symbol).

## 8–9. Position sizing & multi-strategy safety

`Risk/LotSizing.mqh` is shared by every engine (Fixed Lots / Fixed $ Risk / % Equity, symbol-spec aware: tick size/value, volume step/min/max, margin-checked). Each engine computes its own SL **distance** from its own hardcoded logic and hands only that distance to the shared sizing function — sizing mode is swappable via `InpRiskMode` without touching any entry/exit logic.

`Risk/RiskManager.mqh` gates every entry across ALL active strategies, **across every symbol they trade** (NAS100/USTEC and gold at once): max open positions, max portfolio risk % (sum of open-position risk + the proposed trade), max daily loss % (blocks new trades for the rest of the day), max portfolio trades/day. It aggregates by magic-number membership alone — `Core/PositionUtils.mqh`'s `CountPositionsAcrossMagics`/`SumOpenRiskAcrossMagics` read each position's own `POSITION_SYMBOL` directly, so no symbol list needs to be registered separately. A "no" from the risk manager simply skips that entry — it never alters what a strategy would have done.

**Two distinct limit types, each available in both $ and %** (whichever of a pair is nonzero and trips first wins — set either, both, or neither):

| | Resets? | Trips on new-entry block | Inputs |
|---|---|---|---|
| **Daily Loss Limit** | Every session day | Blocks new entries for the *rest of that day only* | `InpDailyLossLimitPct` (default 5.0), `InpDailyLossLimitMoney` (default 0 = off) |
| **Max Total Drawdown** | **Never** (STATIC — measured from starting equity at attach, not a trailing peak; profit built up since then does not raise the floor) | **Permanently** blocks all new entries — mirrors a real prop-firm evaluation failing outright, not just a bad day | `InpMaxTotalDrawdownPct` (default 0 = off), `InpMaxTotalDrawdownMoney` (default 0 = off) |

These are genuinely different concepts — a prop-firm rule like "$5k daily / $10k max" needs both, since `InpMaxPortfolioRiskPct` (the pre-existing cap) only limits *open-position* risk at the moment of entry, not realized/floating equity drawdown over time. Clearing a Max Total Drawdown breach requires removing and re-attaching the EA (or toggling `InpTradingEnabled`) — there is no auto-reset, by design.

**Static, not trailing, by explicit request:** the floor is `starting_equity - InpMaxTotalDrawdownMoney` (or `%`), fixed forever from the moment the EA attaches — it does **not** rise as the account earns profit. This is more lenient once the account is well into profit (e.g. on a $100k static-$10k-DD account sitting at $150k equity, you can give back all the way down to $90k before breaching) than a trailing rule would be (which would only tolerate $10k below whatever the peak was). Match this to your actual prop firm's stated rule — some firms use trailing instead, which this build does not currently support.

**One exception to "gate signals only", opt-in: `InpFlattenOnLimitBreach` (default `false`).** Blocking new entries alone doesn't stop an *already-open* position from bleeding past a limit while price keeps moving against it — a real gap found via Monte Carlo pass-rate simulation on the combined 4-strategy backtest (a single -$5,744 day would have failed a live prop-firm evaluation on day 14 of Phase 2). When enabled, the instant *either* limit above is breached, `RiskManager` force-closes every open position and cancels every pending order across every strategy/symbol (`Core/PositionUtils.mqh`'s `FlattenAllForMagics`, raw `TRADE_ACTION_DEAL`/`TRADE_ACTION_REMOVE` since this runs from `RiskManager` itself, independent of any one engine's own `CTrade` instance), logged via `[RiskManager]`.

SmashDay/GoldSpring also use pending stop orders (new to this EA — ORB/VWAP only ever use market orders), so `Core/PositionUtils.mqh` gained matching magic-filtered pending-order helpers (`CountPendingForMagic`, `CancelAllPendingForMagic`, `GetPendingTicketForMagic`).

## 10. Dashboard

Single on-chart panel (`Dashboard/Dashboard.mqh`): mode, selected ORB trial, symbol/spread/season, trading-enabled/daily-loss-block status, per-strategy state (OR range or bias, open/flat, trades/losses today, realized + floating P/L), portfolio totals, equity/balance, total open positions. `InpShowDashboard=false` disables it entirely (useful for optimizer/batch runs).

## 11. Logging

Every trade event is tagged: `[ORB-Trial39] BUY opened: lots=1.00 entry=... SL=... TP=... (trades today 1/4)`, `[VWAP] SELL opened: ...`, `[ORB-Trial16] TP hit, profit=123.45`. `InpVerboseLogging=true` additionally logs filter/entry-reject detail per strategy tag.

## 12. Compilation status (verified)

Compiled via `MetaEditor64.exe /compile` against this machine's live MT5 installation: **0 errors, 0 warnings.** `PortfolioEA.ex5` produced successfully.

## 13. Backtest validation — what's done, what's next

**Could not be completed autonomously in this session.** The MT5 terminal on this machine (`D0E8209F77C8CF37AD8BF550E51FF075`) is currently **live and connected to a real account** (Tickmill-Live). Driving the Strategy Tester from here would have required either interfering with that running instance or forcing a second process against the same data folder — both were judged too risky to do without you watching, so I stopped rather than push through. `PortfolioEA.ex5` and 4 ready-made `.set` files are already in place in that terminal (see below); running them is a normal, safe Strategy Tester operation whenever you do it yourself.

### How to run it (≈2 minutes per test)

1. Open Strategy Tester (`Ctrl+R`).
2. Expert: `PortfolioEA` → `PortfolioEA`. Period: M1. Model: **1 Minute OHLC**.
3. Click the Inputs tab → "Load" → pick the matching `.set` file (already sitting in `MQL5/Profiles/Tester/`, each one sets the enable-flags to isolate exactly that strategy — **the old `InpStrategyMode`-based files were rewritten for the new per-strategy enable booleans; if you saved any `.set` files of your own before this update, re-save them**):

   | Test | Symbol | .set file | Compares against |
   |---|---|---|---|
   | A: Trial 39 alone | `US100.cash` (2022.01.01–2025.07.23 cached) | `PFEA_Trial39.set` | Python OOS (2025-01-01→2026-08-09): 1,236 trades, 49.2% win, PF 1.16, net $98,720 |
   | B: Trial 16 alone | `US100.cash` | `PFEA_Trial16.set` | 774 trades, 61.1% win, PF 1.19, net $94,635 |
   | C: Trial 6 alone | `US100.cash` | `PFEA_Trial6.set` | 1,354 trades, 59.1% win, PF 1.15, net $83,080 |
   | D: VWAP alone | `US100.cash` | `PFEA_Vwap.set` | Python reference (`nq_2021_now_1contract_reentry`, NQ futures, 2021→now, $2000 fixed-dollar risk — different instrument/sizing, match shape not $): 3,996 trades, 63.8% win, PF 1.15, max DD -19.0%, CAGR 26.9%. The standalone `NAS100_VWAP_Pullback_EA.ex5` is **not** a valid comparison target — stale, see §2. |
   | H: SmashDay alone | `XAUUSD` (verify it has cached H4 history) | `PFEA_SmashDay.set` | No Python reference exists for this strategy (never ported) — validation is "does it place plausible, non-zero H4 breakout trades with a sane win-rate/PF", not a parity check. |
   | I: GoldSpring alone | `XAUUSD` | `PFEA_GoldSpring.set` | Same as H — no Python reference; check for plausible activity. |
4. For any combo (e.g. an ORB trial + VWAP + SmashDay together), load one `.set` as a base then flip the extra `InpEnable...` flags on manually in the Inputs tab. The reference portfolio's own header explicitly notes it "Backtest single strategies individually; the tester is single-symbol. Run the portfolio live/demo on one chart." — this EA inherits the same constraint (MT5's Tester drives one primary symbol's tick feed; other symbols' bars are only as reliable as whatever history is cached, not truly co-simulated). Test NAS100 and gold strategies **separately** in Tester for meaningful results, and only run them together live/demo.

**Important caveat on what "matching" means here:** the Python stats were produced on Databento `NQ.c.0` continuous futures data; the MT5 terminal only has `US100.cash` (a CFD, different instrument/data source, different broker feed) cached locally. **Exact numerical parity is not the right bar** — this was true even before this build existed, since futures vs. CFD pricing, spread, and session liquidity genuinely differ. What to actually check: trade *frequency* is in the right ballpark (roughly 1,200/800/1,350 trades over ~1.6 years respectively), win rate lands within a few points, and profit factor is solidly >1. A large divergence (e.g., near-zero trades, wildly different win rate) would indicate a real bug — the same "investigate, don't accept silently" standard the spec calls for — most likely candidates, in order of likelihood, are the broker-time session calibration (see §5 caveat above) or a symbol digit/tick-size mismatch between US100.cash and what the strategy's index-point convention assumes.

## 14. Known limitations

- **Broker-time session calibration (ORB and VWAP) is measured, not guaranteed permanent** — broker = ET + 7h was empirically confirmed against the live Tickmill terminal on 2026-08-17 (see §5), but it can drift by up to 1h during the few-week windows each year where EU and US DST transition dates diverge, and would need re-measuring entirely on a different broker/account.
- No on-chart OR lines / VWAP line / trade arrows / SmashDay-SAR markers / GoldSpring level lines — the dashboard is the sole visual surface by design.
- Backtest parity validation (Tests A–G, H–I) has not yet been run end-to-end (see §13) — compilation is verified, runtime behavior is not yet.
- No Python reference exists for SmashDay/GoldSpring (unlike ORB/VWAP) — their validation bar is "plausible behavior", not a cross-language parity check.
- `RiskManager`'s max-open-positions/max-risk% caps only cover this EA's own 6 magic numbers, not any other EA that might also be attached to the same account.
- ORB's `next_bar_confirm` trigger mode and the VWAP engine's `use_trend_filter=False` / `consecutive_loss_reset=True` branches are implemented and reachable but not exercised by any of the current 6 hardcoded configurations — correct per the Python source's own logic, but not separately backtested since no finalized variant uses them yet.
- MT5 Strategy Tester is effectively single-symbol for meaningful simulation (see §13 point 4) — a combined NAS100+gold portfolio run can only be properly validated live/demo, not in Tester.
- SmashDay/GoldSpring's own reference ("Built for Elyse") ran on a different broker/account with different margin/contract specs; the gold symbol default (`XAUUSD`) and position sizing should be sanity-checked against actual account margin before live use, same spirit as the broker-time caveat above.

## 15. How to operate the EA

1. Attach `PortfolioEA` to one chart (M1 or higher; every engine fetches its own required timeframes and, for SmashDay/GoldSpring, its own configured symbol's data — regardless of chart symbol/period).
2. Set `InpEnableOrb` / `InpOrbVariant`, `InpEnableVwap`, `InpEnableSmashDay`, `InpEnableGoldSpring` for whatever combination you want running.
3. If SmashDay/GoldSpring are enabled, verify `InpSD_Symbol` / `InpGS_Symbol` match your broker's actual gold ticker (default `XAUUSD`).
4. Set `InpRiskMode` and its associated sizing input.
5. Set the portfolio safety inputs (`InpMaxOpenPositions`, `InpMaxPortfolioRiskPct`, `InpMaxDailyLossPct`, `InpMaxTradesPerDayPortfolio`) to your account's actual risk tolerance — these are portfolio-wide caps across every active strategy AND symbol, on top of each strategy's own per-strategy daily limits, not a replacement for them.
6. `InpTradingEnabled=false` is the kill switch — flips off all new entries across every active strategy instantly without removing the EA from the chart.
