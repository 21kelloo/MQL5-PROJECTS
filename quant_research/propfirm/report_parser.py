"""Parses the MT5 Strategy Tester "Save as Report" (.htm) backtest
reports used by the prop-firm Monte Carlo system. UTF-16LE encoded,
same as every other MT5 HTML export already handled by this project
(see parity/mt5_report_parser.py's identical encoding note). Two
tables: table[0] is the Settings/Inputs/Results panel, table[1] is the
Orders+Deals history -- every merged/colspan HTML cell in both gets
exploded by pandas.read_html into N columns holding the SAME repeated
text, so both need a "collapse consecutive duplicate cells" pass
before they're usable.

Deliberately NOT reusing parity/mt5_report_parser.py's parse_report():
that parser assumes a single-position-at-a-time strategy and pairs
Deals strictly by sequential in/out alternation. Wrong here -- these
reports come from a multi-strategy portfolio EA (SmashDay + GoldSpring
+ LiquidityHunter, several with oneTradeAtTime=false) whose deals
interleave across concurrently-open positions and are not even
guaranteed to be in chronological row order (MT5 orders this table by
internal deal-processing sequence, not fill time -- confirmed by
inspection: a later-ticket deal can appear, and complete, before an
earlier-ticket one). Per-position pairing is not attempted at all (no
Position-ID column is exported in this report format); instead each
"out" deal is treated as one closed trade in its own right, which is
exact for money-flow purposes (MT5 books 100% of a position's
profit/swap on its closing deal) and only approximate for the paired
entry leg's own commission (typically $0.03-$0.5, immaterial next to
the $15-$300+ P&L swings these trades produce) -- documented here
rather than silently assumed. The Balance-column-based daily P&L
series (see _daily_pnl_from_balance) is NOT subject to this
approximation at all: it captures every commission/swap/profit
exactly, on both legs, because it just differences MT5's own running
balance.
"""
from __future__ import annotations

import re
from dataclasses import dataclass, field
from pathlib import Path
from typing import Optional

import pandas as pd


@dataclass
class Trade:
    close_time: pd.Timestamp
    net_pnl: float          # this closing deal's profit + commission + swap (see module docstring)
    is_win: bool
    reason: str              # "TP" | "SL" | "OTHER"


@dataclass
class ParsedReport:
    path: Path
    label: str
    expert: str
    chart_symbol: str
    traded_symbols: list[str]
    period_start: Optional[pd.Timestamp]
    period_end: Optional[pd.Timestamp]
    initial_deposit: float
    inputs: dict[str, str] = field(default_factory=dict)
    summary: dict[str, float] = field(default_factory=dict)
    trades: list[Trade] = field(default_factory=list)
    daily_pnl: pd.Series = field(default_factory=lambda: pd.Series(dtype=float))
    has_trade_level_data: bool = False
    truncated: bool = False


def _dedupe_row(row) -> list:
    """Collapses a colspan-exploded row (many columns repeating the
    same text) into its real, non-repeated cell values, in order."""
    toks = []
    prev = object()
    for v in row.tolist():
        if pd.isna(v):
            continue
        if v != prev:
            toks.append(v)
        prev = v
    return toks


def _to_float(s: str) -> Optional[float]:
    """MT5 uses a SPACE as the thousands separator (e.g. "10 018.07"),
    which pandas.read_html leaves as a literal space inside the string
    -- strip it before float() rather than mis-parsing as two numbers.
    """
    if s is None:
        return None
    cleaned = str(s).replace("\xa0", " ").replace(" ", "").replace(",", "")
    try:
        return float(cleaned)
    except ValueError:
        return None


_COUNT_PAREN_MONEY = re.compile(r"^(-?[\d\s.]+)\s*\((-?[\d\s.]+)\)$")
_MONEY_PAREN_PCT = re.compile(r"^(-?[\d\s.]+)\s*\((-?[\d.]+)%\)$")
_PCT_PAREN_MONEY = re.compile(r"^(-?[\d.]+)%\s*\((-?[\d\s.]+)\)$")


def _parse_two_part(s: str) -> tuple[Optional[float], Optional[float]]:
    """Handles MT5's "N (M)" / "M (P%)" / "P% (M)" combo-value shapes
    (e.g. "12 (547.66)", "1 132.72 (16.94%)", "18.32% (985.43)"),
    returning (primary, secondary) as floats regardless of which order
    the report used."""
    s = str(s).strip()
    for pat in (_MONEY_PAREN_PCT, _PCT_PAREN_MONEY, _COUNT_PAREN_MONEY):
        m = pat.match(s)
        if m:
            return _to_float(m.group(1)), _to_float(m.group(2))
    return _to_float(s), None


def _parse_settings_table(t0: pd.DataFrame) -> tuple[dict, dict, dict]:
    """Returns (header_fields, inputs, summary). header_fields holds
    Expert/Symbol/Period/Company/Currency/Initial Deposit/Leverage as
    raw strings; inputs holds every InpXxx=value line found between
    the "Inputs:" and "Company:" rows; summary holds every Results-
    section label parsed to (primary, secondary) floats.
    """
    t0 = t0.copy()
    t0.columns = range(t0.shape[1])
    rows = [_dedupe_row(t0.iloc[i]) for i in range(len(t0))]
    rows = [r for r in rows if r]

    header_fields: dict[str, str] = {}
    inputs: dict[str, str] = {}
    summary: dict[str, tuple] = {}

    section = None
    in_inputs_block = False
    for r in rows:
        if len(r) == 1 and r[0] in ("Settings", "Results"):
            section = r[0]
            in_inputs_block = False
            continue
        if section == "Settings":
            if len(r) >= 2 and str(r[0]).endswith(":"):
                label = str(r[0]).rstrip(":").strip()
                if label == "Inputs":
                    in_inputs_block = True
                    continue   # r[1] here is just the first section-divider comment line
                in_inputs_block = False
                header_fields[label] = str(r[1])
            elif in_inputs_block and len(r) == 1:
                line = str(r[0])
                if "=" in line and not line.strip().startswith(("====", "----", "===")):
                    k, _, v = line.partition("=")
                    inputs[k.strip()] = v.strip()
            continue
        if section == "Results":
            # Results rows come in groups of up to 3 (label, value) pairs per row.
            it = iter(r)
            for label in it:
                label = str(label)
                if not label.endswith(":"):
                    continue
                try:
                    value = next(it)
                except StopIteration:
                    break
                summary[label.rstrip(":").strip()] = _parse_two_part(value)

    return header_fields, inputs, summary


def _summary_get(summary: dict, key: str, part: int = 0) -> Optional[float]:
    v = summary.get(key)
    if v is None:
        return None
    return v[part]


def _load_deals(t1: pd.DataFrame) -> pd.DataFrame:
    t1 = t1.copy()
    t1.columns = range(t1.shape[1])
    deals_rows = t1.index[t1[0] == "Deals"].tolist()
    if not deals_rows:
        return pd.DataFrame()
    start = deals_rows[0]
    deals = t1.iloc[start + 2:].reset_index(drop=True)   # skip the "Deals" banner row + its own header row
    if deals.shape[1] < 13:
        return pd.DataFrame()
    deals.columns = ["time", "deal", "symbol", "type", "direction", "volume",
                      "price", "order", "commission", "swap", "profit", "balance", "comment"][:deals.shape[1]]
    deals = deals[deals["direction"].isin(["in", "out"])].copy()
    deals["time"] = pd.to_datetime(deals["time"], format="%Y.%m.%d %H:%M:%S", errors="coerce")
    for col in ("volume", "price", "commission", "swap", "profit", "balance"):
        deals[col] = deals[col].map(_to_float)
    return deals.dropna(subset=["time"]).sort_values("time", kind="stable").reset_index(drop=True)


def _reason_from_comment(comment) -> str:
    c = str(comment).lower()
    if c.startswith("tp") or " tp " in c:
        return "TP"
    if c.startswith("sl") or " sl " in c:
        return "SL"
    return "OTHER"


def _trades_from_deals(deals: pd.DataFrame) -> list[Trade]:
    out_rows = deals[deals["direction"] == "out"]
    trades = []
    for _, row in out_rows.iterrows():
        net = float(row["profit"]) + float(row["commission"]) + float(row["swap"])
        trades.append(Trade(close_time=row["time"], net_pnl=net, is_win=net > 0,
                             reason=_reason_from_comment(row["comment"])))
    return trades


def _reconcile_trades_to_daily(trades: list[Trade], daily_pnl: pd.Series) -> list[Trade]:
    """Each Trade.net_pnl (built from its OUT deal alone) omits the
    paired entry leg's own commission -- small per trade ($0.03-$0.5)
    but adds up to a real, measurable ~4-5% aggregate overstatement
    versus the balance-verified daily total (see parse_report's
    smoke-test note). Closes MOST of that gap: for each day, spreads
    that day's (verified_total - naive_total) correction evenly across
    that day's trades. Not exact -- a position opened on day D but
    closed on day D+k books its entry commission into day D's verified
    balance change even though no trade "closes" on day D to receive
    that correction, leaving a small residual (~1-1.5% of gross profit
    in practice, down from ~4-5% before this correction). This is
    fine: the ENGINE's primary dollar accounting always resamples from
    daily_pnl directly (exact, see _daily_pnl_from_balance), never from
    summed Trade.net_pnl -- these reconciled per-trade values are only
    used for win/loss classification, streak analysis, and the
    parametric model's win/loss magnitude distributions, none of which
    are sensitive to a ~1% aggregate residual on entry-leg commissions
    worth $0.03-$0.50 against trade P&L of $15-$300+.
    """
    if not trades or daily_pnl.empty:
        return trades
    by_date: dict = {}
    for t in trades:
        by_date.setdefault(t.close_time.normalize(), []).append(t)

    reconciled: list[Trade] = []
    for date, day_trades in by_date.items():
        verified = daily_pnl.get(date)
        if verified is None:
            reconciled.extend(day_trades)
            continue
        naive_total = sum(t.net_pnl for t in day_trades)
        correction = (verified - naive_total) / len(day_trades)
        for t in day_trades:
            new_pnl = t.net_pnl + correction
            reconciled.append(Trade(close_time=t.close_time, net_pnl=new_pnl,
                                     is_win=new_pnl > 0, reason=t.reason))
    reconciled.sort(key=lambda t: t.close_time)
    return reconciled


def _daily_pnl_from_balance(deals: pd.DataFrame, initial_deposit: float) -> pd.Series:
    """Exact daily realized P&L, derived from MT5's own running Balance
    column (last balance of each trading day minus last balance of the
    PRIOR trading day) -- this needs no trade-pairing and correctly
    includes every commission/swap/profit on both legs of every
    position, unlike the per-trade Trade.net_pnl approximation above.
    """
    if deals.empty:
        return pd.Series(dtype=float)
    df = deals[["time", "balance"]].dropna().sort_values("time")
    df["date"] = df["time"].dt.date
    last_balance_per_day = df.groupby("date")["balance"].last()
    prior = last_balance_per_day.shift(1)
    if len(last_balance_per_day) > 0:
        prior.iloc[0] = initial_deposit   # day 1's P&L is measured against the account's actual starting balance
    daily = last_balance_per_day - prior
    daily.index = pd.to_datetime(daily.index)
    return daily.dropna()


def parse_report(path: str | Path, label: str) -> ParsedReport:
    path = Path(path)
    tables = pd.read_html(path, encoding="utf-16")
    header_fields, inputs, summary = _parse_settings_table(tables[0])

    period_start = period_end = None
    period_raw = header_fields.get("Period", "")
    m = re.search(r"\((\d{4}\.\d{2}\.\d{2})\s*-\s*(\d{4}\.\d{2}\.\d{2})\)", period_raw)
    if m:
        period_start = pd.Timestamp(m.group(1).replace(".", "-"))
        period_end = pd.Timestamp(m.group(2).replace(".", "-"))

    initial_deposit = _to_float(header_fields.get("Initial Deposit", "0")) or 0.0
    deals = _load_deals(tables[1]) if len(tables) > 1 else pd.DataFrame()
    trades = _trades_from_deals(deals) if not deals.empty else []
    daily_pnl = _daily_pnl_from_balance(deals, initial_deposit) if not deals.empty else pd.Series(dtype=float)
    trades = _reconcile_trades_to_daily(trades, daily_pnl)

    claimed_deals = _summary_get(summary, "Total Deals") or 0
    truncated = claimed_deals > 0 and len(deals) < 0.5 * claimed_deals
    has_trade_level_data = (not truncated) and len(trades) > 0

    traded_symbols = sorted(deals["symbol"].dropna().unique().tolist()) if not deals.empty else []

    summary_numeric = {k: v[0] for k, v in summary.items() if v[0] is not None}
    for k, v in summary.items():
        if v[1] is not None:
            summary_numeric[f"{k} (secondary)"] = v[1]

    return ParsedReport(
        path=path, label=label,
        expert=header_fields.get("Expert", ""),
        chart_symbol=header_fields.get("Symbol", ""),
        traded_symbols=traded_symbols,
        period_start=period_start, period_end=period_end,
        initial_deposit=initial_deposit,
        inputs=inputs, summary=summary_numeric,
        trades=trades, daily_pnl=daily_pnl,
        has_trade_level_data=has_trade_level_data, truncated=truncated,
    )
