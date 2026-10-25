"""use_trend_filter (additive, opt-in): default True must reproduce
_evaluate_confluence's original EA-parity behavior exactly; False must
bypass ONLY the trend_threshold_pct magnitude gate, keeping the VWAP
structural (price-side + slope) conditions intact.
"""
import pandas as pd

from quant_research.config.symbols import futures_spec
from quant_research.core.strategy_base import Direction
from quant_research.strategies.nas100_vwap_pullback import NAS100VWAPPullbackStrategy


class _FakeCtx:
    def __init__(self, now, close1, t5):
        self.now = now
        self._close1 = close1
        self._t5 = t5

    def close(self, tf, shift):
        return self._close1 if shift == 1 else None

    def bar_time(self, tf, shift):
        return self._t5

    def bars_since(self, tf, since_time):
        import numpy as np
        empty = np.array([])
        return {"time": empty, "open": empty, "high": empty, "low": empty, "close": empty, "volume": empty}


def _strategy(use_trend_filter=None, trend_threshold_pct=0.10):
    params = {"trend_threshold_pct": trend_threshold_pct, "market_open_time": "00:00", "use_auto_dst": False}
    if use_trend_filter is not None:
        params["use_trend_filter"] = use_trend_filter
    strat = NAS100VWAPPullbackStrategy(params, futures_spec("NQ.c.0"))
    return strat


def _ctx_and_state(strat, close1, prev_vwap, cur_vwap, pct_setup_close5):
    now = pd.Timestamp("2024-01-10 10:00:00")
    session_open = pd.Timestamp("2024-01-10 00:00:00")   # matches market_open_time="00:00" above
    strat.vwap_cur_bar = cur_vwap
    strat.vwap_prev_bar = prev_vwap
    ctx = _FakeCtx(now, close1, t5=session_open + pd.Timedelta(hours=1))
    return ctx


def test_default_true_reproduces_original_behavior_weak_move_rejected():
    # Price above rising VWAP, but pct move is BELOW threshold -> should
    # be REJECTED when the filter is on (default), matching original EA behavior.
    strat = _strategy(use_trend_filter=None, trend_threshold_pct=0.50)  # very demanding threshold
    ctx = _ctx_and_state(strat, close1=105.0, prev_vwap=99.0, cur_vwap=100.0, pct_setup_close5=105.0)
    strat._compute_pct = lambda ctx: 0.01  # tiny move, well under threshold
    assert strat._evaluate_confluence(ctx, Direction.LONG) is False


def test_filter_off_accepts_same_setup_the_default_rejects():
    strat_on = _strategy(use_trend_filter=True, trend_threshold_pct=0.50)
    strat_off = _strategy(use_trend_filter=False, trend_threshold_pct=0.50)
    ctx_on = _ctx_and_state(strat_on, close1=105.0, prev_vwap=99.0, cur_vwap=100.0, pct_setup_close5=105.0)
    ctx_off = _ctx_and_state(strat_off, close1=105.0, prev_vwap=99.0, cur_vwap=100.0, pct_setup_close5=105.0)
    strat_on._compute_pct = lambda ctx: 0.01
    strat_off._compute_pct = lambda ctx: 0.01

    assert strat_on._evaluate_confluence(ctx_on, Direction.LONG) is False    # rejected: weak move, filter on
    assert strat_off._evaluate_confluence(ctx_off, Direction.LONG) is True  # accepted: filter off, VWAP structure still holds


def test_filter_off_still_requires_vwap_structural_conditions():
    # Filter off does NOT mean "always true" -- price below VWAP (wrong
    # side) must still reject a LONG regardless of the filter setting.
    strat = _strategy(use_trend_filter=False)
    ctx = _ctx_and_state(strat, close1=95.0, prev_vwap=99.0, cur_vwap=100.0, pct_setup_close5=95.0)
    strat._compute_pct = lambda ctx: 5.0   # even a huge move can't override wrong VWAP side
    assert strat._evaluate_confluence(ctx, Direction.LONG) is False

    # VWAP falling (not rising) also still rejects a LONG when filter is off.
    ctx2 = _ctx_and_state(strat, close1=105.0, prev_vwap=101.0, cur_vwap=100.0, pct_setup_close5=105.0)
    strat._compute_pct = lambda ctx: 5.0
    assert strat._evaluate_confluence(ctx2, Direction.LONG) is False


def test_filter_on_and_off_agree_when_move_easily_clears_threshold():
    # When the pct move comfortably clears the threshold, filter on/off
    # must agree (the gate wasn't the deciding factor either way).
    strat_on = _strategy(use_trend_filter=True, trend_threshold_pct=0.10)
    strat_off = _strategy(use_trend_filter=False, trend_threshold_pct=0.10)
    ctx_on = _ctx_and_state(strat_on, close1=105.0, prev_vwap=99.0, cur_vwap=100.0, pct_setup_close5=105.0)
    ctx_off = _ctx_and_state(strat_off, close1=105.0, prev_vwap=99.0, cur_vwap=100.0, pct_setup_close5=105.0)
    strat_on._compute_pct = lambda ctx: 5.0
    strat_off._compute_pct = lambda ctx: 5.0
    assert strat_on._evaluate_confluence(ctx_on, Direction.LONG) is True
    assert strat_off._evaluate_confluence(ctx_off, Direction.LONG) is True


def test_use_trend_filter_default_is_true_and_in_param_space():
    spec = NAS100VWAPPullbackStrategy.param_space()["use_trend_filter"]
    assert spec.default is True
    assert spec.kind == "bool"
    # Confirmed Python-only: not part of the exact MQL5 input order (no .set equivalent).
    assert "InpTrendThresholdPct" in NAS100VWAPPullbackStrategy.mql5_input_order()
    assert spec.mql_name not in NAS100VWAPPullbackStrategy.mql5_input_order()
