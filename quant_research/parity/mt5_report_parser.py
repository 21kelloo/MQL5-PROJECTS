"""Parses an MT5 Strategy Tester report ("Save as Report" .htm, or
"Open XML" .xml) into a trade list, with zero EA modifications --
this is the ground truth for Layer 2 parity, built purely from what
the tester itself already exports.
"""
from __future__ import annotations

import re
from dataclasses import dataclass
from pathlib import Path

import pandas as pd


@dataclass
class MT5Trade:
    direction: str          # "LONG" | "SHORT"
    volume: float
    open_time: pd.Timestamp
    open_price: float
    close_time: pd.Timestamp
    close_price: float
    profit: float            # deal profit only (excl. swap/commission)
    swap: float
    commission: float
    reason: str               # "SL" | "TP" | "OTHER"

    @property
    def net_profit(self) -> float:
        return self.profit + self.swap + self.commission


_HEADER_KEYWORDS = {"time", "deal", "direction"}


def _promote_header_row_if_needed(t: pd.DataFrame) -> pd.DataFrame:
    """MT5's HTML report tables mark their header with a colored <tr> of
    plain <td> cells, not <th> -- pandas.read_html only auto-detects
    <th>-based headers, so a Deals table like this comes back with a
    default integer column index and the real header sitting in row 0
    as ordinary data. Promote it explicitly when detected.
    """
    cols_as_str = {str(c).strip().lower() for c in t.columns}
    if _HEADER_KEYWORDS.issubset(cols_as_str):
        return t   # already has a proper header (e.g. was inside <thead>/<th>)
    if len(t) == 0:
        return t
    first_row = [str(v).strip().lower() for v in t.iloc[0].tolist()]
    if _HEADER_KEYWORDS.issubset(set(first_row)):
        promoted = t.iloc[1:].copy()
        promoted.columns = [str(v).strip() for v in t.iloc[0].tolist()]
        return promoted.reset_index(drop=True)
    return t


def _find_deals_table(tables: list[pd.DataFrame]) -> pd.DataFrame:
    """MT5's HTML report has several tables (settings, summary stats,
    orders, deals, ...) whose position varies by build/language -- find
    the Deals table by its distinctive column set instead of a fixed
    index.
    """
    tables = [_promote_header_row_if_needed(t) for t in tables]
    for t in tables:
        cols = [str(c).strip().lower() for c in t.columns]
        if {"time", "deal", "direction", "profit"}.issubset(set(cols)) or \
           (("time" in cols) and ("deal" in cols) and any("profit" in c for c in cols)):
            return t
    # Fallback: some report variants use a two-row header (MultiIndex)
    # or repeat "Time" as both an open/close section marker. Try to
    # find any table containing an "in"/"out" direction column.
    for t in tables:
        flat = t.astype(str).apply(lambda col: col.str.lower())
        if (flat == "in").any().any() and (flat == "out").any().any():
            return t
    raise ValueError(
        "Could not locate the Deals table in this report. If you exported "
        "'Open XML', try 'Save as Report' (.htm) instead -- its table "
        "structure is more consistently parseable."
    )


def _normalize_deals(raw: pd.DataFrame) -> pd.DataFrame:
    raw = raw.copy()
    raw.columns = [str(c).strip() for c in raw.columns]
    # Column names are typically: Time, Deal, Symbol, Type, Direction,
    # Volume, Price, Order, Commission, Swap, Profit, Balance, Comment
    rename = {}
    for c in raw.columns:
        cl = c.lower()
        if cl == "time": rename[c] = "time"
        elif cl == "deal": rename[c] = "deal"
        elif cl == "symbol": rename[c] = "symbol"
        elif cl == "type": rename[c] = "type"
        elif cl == "direction": rename[c] = "direction"
        elif cl == "volume": rename[c] = "volume"
        elif cl == "price": rename[c] = "price"
        elif cl == "commission": rename[c] = "commission"
        elif cl == "swap": rename[c] = "swap"
        elif cl == "profit": rename[c] = "profit"
        elif cl == "comment": rename[c] = "comment"
    raw = raw.rename(columns=rename)

    raw["direction"] = raw["direction"].astype(str).str.strip().str.lower()
    raw = raw[raw["direction"].isin(["in", "out", "in/out"])].copy()

    raw["time"] = pd.to_datetime(raw["time"], errors="coerce")
    for col in ("volume", "price", "commission", "swap", "profit"):
        if col in raw.columns:
            raw[col] = pd.to_numeric(
                raw[col].astype(str).str.replace(",", "").str.replace(" ", ""), errors="coerce"
            )
        else:
            raw[col] = 0.0
    raw["comment"] = raw.get("comment", "").astype(str)
    raw["type"] = raw.get("type", "").astype(str).str.strip().str.lower()

    return raw.dropna(subset=["time"]).reset_index(drop=True)


def _reason_from_comment(comment: str) -> str:
    c = comment.lower()
    if "sl" in re.findall(r"\[?(\w+)\]?", c):
        return "SL"
    if "tp" in re.findall(r"\[?(\w+)\]?", c):
        return "TP"
    return "OTHER"


def parse_report(path: str | Path) -> list[MT5Trade]:
    path = Path(path)
    if path.suffix.lower() in (".htm", ".html"):
        tables = pd.read_html(path, encoding="utf-8")
    elif path.suffix.lower() == ".xml":
        try:
            tables = [pd.read_excel(path)]
        except Exception as e:
            raise ValueError(
                f"Failed to parse XML report ({e}). Please re-export via "
                f"'Save as Report' (.htm) instead."
            )
    else:
        raise ValueError(f"Unsupported report extension: {path.suffix} (expected .htm or .xml)")

    deals = _normalize_deals(_find_deals_table(tables))

    # Single-position-at-a-time strategy (PositionExistsForEA gates new
    # entries) -> deals strictly alternate in/out; pair them sequentially.
    trades: list[MT5Trade] = []
    pending_in = None
    for _, row in deals.iterrows():
        # Deposit/withdrawal ("balance") deals are also tagged direction="in"
        # in some MT5 report versions but have no buy/sell type -- exclude
        # explicitly rather than relying on them happening to be overwritten
        # by the next real entry before ever being matched to an "out".
        if row["direction"] == "in" and row["type"] in ("buy", "sell"):
            pending_in = row
        elif row["direction"] == "out" and pending_in is not None:
            direction = "LONG" if pending_in["type"] == "buy" else "SHORT"
            trades.append(MT5Trade(
                direction=direction,
                volume=float(pending_in["volume"]),
                open_time=pending_in["time"],
                open_price=float(pending_in["price"]),
                close_time=row["time"],
                close_price=float(row["price"]),
                profit=float(row["profit"]),
                swap=float(row["swap"]),
                commission=float(pending_in["commission"]) + float(row["commission"]),
                reason=_reason_from_comment(row["comment"]),
            ))
            pending_in = None

    return trades
