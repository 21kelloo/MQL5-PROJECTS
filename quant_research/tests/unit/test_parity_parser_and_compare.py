"""Parser + comparator sanity checks against a hand-built MT5-report-
shaped HTML fixture (deliberately using <td>-only header rows, matching
MT5's own report formatting, to guard the header-promotion workaround).
"""
from pathlib import Path

import pandas as pd

from quant_research.core.strategy_base import Deal, Direction
from quant_research.parity.compare import compare_trades
from quant_research.parity.mt5_report_parser import parse_report

FIXTURE_HTML = """<html><body>
<table><tr><td>Expert</td><td>NAS100_VWAP_Pullback_EA</td></tr></table>
<table>
<tr><td>Time</td><td>Deal</td><td>Symbol</td><td>Type</td><td>Direction</td><td>Volume</td><td>Price</td><td>Order</td><td>Commission</td><td>Swap</td><td>Profit</td><td>Balance</td><td>Comment</td></tr>
<tr><td>2026.06.01 00:00:00</td><td>1</td><td>USTEC</td><td></td><td>in</td><td></td><td></td><td></td><td></td><td></td><td>10000.00</td><td>10000.00</td><td>balance</td></tr>
<tr><td>2026.06.02 17:35:00</td><td>2</td><td>USTEC</td><td>buy</td><td>in</td><td>0.10</td><td>20000.20</td><td>2</td><td>0.00</td><td>0.00</td><td></td><td></td><td></td></tr>
<tr><td>2026.06.02 18:10:00</td><td>3</td><td>USTEC</td><td>sell</td><td>out</td><td>0.10</td><td>20040.20</td><td>3</td><td>0.00</td><td>0.00</td><td>4.00</td><td>10004.00</td><td>tp</td></tr>
<tr><td>2026.06.03 17:40:00</td><td>4</td><td>USTEC</td><td>sell</td><td>in</td><td>0.10</td><td>20010.00</td><td>4</td><td>0.00</td><td>0.00</td><td></td><td></td><td></td></tr>
<tr><td>2026.06.03 18:05:00</td><td>5</td><td>USTEC</td><td>buy</td><td>out</td><td>0.10</td><td>20090.00</td><td>5</td><td>0.00</td><td>0.00</td><td>-8.00</td><td>9996.00</td><td>sl</td></tr>
</table>
</body></html>
"""


def test_parse_report_extracts_round_turn_trades_and_skips_balance_deal(tmp_path):
    p = tmp_path / "report.htm"
    p.write_text(FIXTURE_HTML, encoding="utf-8")

    trades = parse_report(p)
    assert len(trades) == 2

    assert trades[0].direction == "LONG"
    assert trades[0].open_price == 20000.20
    assert trades[0].close_price == 20040.20
    assert trades[0].reason == "TP"
    assert trades[0].net_profit == 4.0

    assert trades[1].direction == "SHORT"
    assert trades[1].reason == "SL"
    assert trades[1].net_profit == -8.0


def _deal(direction, open_time, open_price, close_time, profit, reason):
    return Deal(direction=direction, volume=0.10, open_price=open_price, close_price=open_price,
                open_time=pd.Timestamp(open_time), close_time=pd.Timestamp(close_time),
                profit=profit, swap=0.0, commission=0.0, reason=reason)


def test_compare_trades_matches_within_tolerance(tmp_path):
    p = tmp_path / "report.htm"
    p.write_text(FIXTURE_HTML, encoding="utf-8")
    mt5_trades = parse_report(p)

    py_deals = [
        _deal(Direction.LONG, "2026-06-02T17:35:00", 20000.20, "2026-06-02T18:10:00", 4.0, "TP"),
        _deal(Direction.SHORT, "2026-06-03T17:41:00", 20010.00, "2026-06-03T18:05:00", -8.0, "SL"),
    ]
    report = compare_trades(mt5_trades, py_deals)
    assert report.matched == 2
    assert len(report.unmatched) == 0
    assert len(report.mismatched) == 0


def test_compare_trades_flags_direction_mismatch():
    mt5_trades = [
        type("T", (), dict(direction="LONG", volume=0.1, open_time=pd.Timestamp("2026-06-02T17:35:00"),
                            open_price=20000.2, close_time=pd.Timestamp("2026-06-02T18:10:00"),
                            close_price=20040.2, profit=4.0, swap=0.0, commission=0.0, reason="TP",
                            net_profit=4.0))()
    ]
    py_deals = [_deal(Direction.SHORT, "2026-06-02T17:35:00", 20000.20, "2026-06-02T18:10:00", 4.0, "TP")]
    report = compare_trades(mt5_trades, py_deals)
    assert report.matched == 0
    assert len(report.mismatched) == 1
    assert not report.mismatched[0].direction_match


def test_compare_trades_flags_unmatched_when_outside_time_tolerance():
    mt5_trades = [
        type("T", (), dict(direction="LONG", volume=0.1, open_time=pd.Timestamp("2026-06-02T17:35:00"),
                            open_price=20000.2, close_time=pd.Timestamp("2026-06-02T18:10:00"),
                            close_price=20040.2, profit=4.0, swap=0.0, commission=0.0, reason="TP",
                            net_profit=4.0))()
    ]
    py_deals = [_deal(Direction.LONG, "2026-06-02T20:00:00", 20000.20, "2026-06-02T20:30:00", 4.0, "TP")]
    report = compare_trades(mt5_trades, py_deals, time_tolerance=pd.Timedelta(minutes=30))
    assert report.matched == 0
    assert len(report.unmatched) == 2
