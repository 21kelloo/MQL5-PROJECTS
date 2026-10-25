"""Verifies the .set exporter's input registry against the ACTUAL .mq5
source file directly (regex-extracted `input` declarations), not
against a hand-transcribed list -- this is the strongest possible
guard against the .set file silently drifting from the real EA after
a future EA edit.
"""
import re
from pathlib import Path

from quant_research.core.strategy_base import Direction
from quant_research.reporting.export import generate_set_file
from quant_research.strategies.nas100_vwap_pullback import NAS100VWAPPullbackStrategy

MQ5_PATH = (Path(__file__).resolve().parents[3] / "NAS100_VWAP_Pullback_EA" / "NAS100_VWAP_Pullback_EA.mq5")

_INPUT_RE = re.compile(r"^input\s+[\w<>]+\s+(\w+)\s*=", re.MULTILINE)


def _mq5_input_names() -> list[str]:
    text = MQ5_PATH.read_text(encoding="utf-8")
    return _INPUT_RE.findall(text)


def test_mql5_input_order_matches_actual_mq5_source_exactly():
    assert MQ5_PATH.exists(), f"EA source not found at {MQ5_PATH}"
    actual = _mq5_input_names()
    declared = NAS100VWAPPullbackStrategy.mql5_input_order()
    assert declared == actual, (
        f"mql5_input_order() has drifted from the .mq5 source.\n"
        f"In .mq5 but not declared: {set(actual) - set(declared)}\n"
        f"Declared but not in .mq5: {set(declared) - set(actual)}\n"
        f"Order mismatch (if same set): {list(zip(declared, actual))}"
    )


def test_every_declared_input_resolves_to_a_registry():
    trading = set(spec.mql_name for spec in NAS100VWAPPullbackStrategy.param_space().values())
    admin = set(spec.mql_name for spec in NAS100VWAPPullbackStrategy.non_trading_inputs().values())
    seps = set(NAS100VWAPPullbackStrategy.separators().keys())
    all_known = trading | admin | seps

    for name in NAS100VWAPPullbackStrategy.mql5_input_order():
        assert name in all_known, f"{name} is not in param_space(), non_trading_inputs(), or separators()"

    # No name should be double-declared across registries.
    assert len(trading & admin) == 0
    assert len(trading & seps) == 0
    assert len(admin & seps) == 0


def test_generate_set_file_defaults_match_mq5_defaults_line_for_line():
    text = generate_set_file(NAS100VWAPPullbackStrategy)
    lines = text.strip().splitlines()
    assert len(lines) == len(NAS100VWAPPullbackStrategy.mql5_input_order()) == 42

    values = dict(line.split("=", 1) for line in lines)
    # Spot-check against the .mq5 source's literal compiled defaults.
    assert values["InpMarketOpenTime"] == "16:30"
    assert values["InpForceCloseTime"] == "22:55"
    assert values["InpUseAutoDST"] == "true"
    assert values["InpWinterLastEntry"] == "21:30"
    assert values["InpTrendThresholdPct"] == "0.1"
    assert values["InpLotMode"] == "0"          # LOT_FIXED_LOTS
    assert values["InpFixedLots"] == "0.1"
    assert values["InpStopLossPoints"] == "80"
    assert values["InpLongTakeProfitPoints"] == "40"
    assert values["InpShortTakeProfitPoints"] == "50"
    assert values["InpMaxTradesPerDay"] == "3"
    assert values["InpMaxLossesPerDay"] == "2"
    assert values["InpShowVWAP"] == "true"
    assert values["InpVWAPColor"] == "16748574"   # clrDodgerBlue
    assert values["InpVWAPStyle"] == "0"          # STYLE_SOLID
    assert values["InpSlippagePoints"] == "50"
    assert values["InpMagicNumber"] == "20260808"
    assert values["InpTradeComment"] == "NAS100_VWAP_PB"
    assert values["InpShowPanel"] == "true"
    assert values["InpPanelTextColor"] == "16777215"   # clrWhite
    assert values["InpPanelBgColor"] == "0"             # clrBlack
    assert values["Sep_Session"] == "===== Session Times (Broker Server Time, HH:MM) ====="


def test_generate_set_file_applies_param_overrides():
    text = generate_set_file(NAS100VWAPPullbackStrategy, params={"stop_loss_points": 100, "trend_threshold_pct": 0.25})
    values = dict(line.split("=", 1) for line in text.strip().splitlines())
    assert values["InpStopLossPoints"] == "100"
    assert values["InpTrendThresholdPct"] == "0.25"
    # Untouched params keep their default.
    assert values["InpMaxTradesPerDay"] == "3"
