"""Configurable prop-firm evaluation rules. Every threshold is a
runtime default, not a hardcoded assumption -- change any field via
`dataclasses.replace(rules, profit_target_pct=8.0)` or by constructing
a fresh PropFirmRules(...). Defaults are a generic, widely-used
"FTMO-style" 1-step challenge shape (10% target / 10% max DD / 5%
daily DD / 10 min trading days), scaled to the $5,000 starting balance
these 4 backtest reports themselves used, so the dollar thresholds
line up with real account-size context rather than an arbitrary $100k.
"""
from __future__ import annotations

from dataclasses import dataclass, replace


@dataclass(frozen=True)
class PropFirmRules:
    starting_balance: float = 5_000.0
    profit_target_pct: float = 10.0
    max_total_drawdown_pct: float = 10.0
    # Static: floor is fixed at starting_balance*(1-max_dd_pct) forever
    # (matches this project's own established PortfolioEA convention --
    # see Risk/RiskManager.mqh's "static, not trailing" correction).
    # Trailing: floor slides with the running peak EQUITY, but the
    # ALLOWED CUSHION is still a fixed dollar amount = starting_balance
    # * max_dd_pct (the common real-world "trailing max drawdown"
    # convention -- e.g. FTMO/MFF price their trailing cushion off the
    # initial balance, not off a shrinking/growing % of the peak
    # itself), so floor = peak_equity - max_total_drawdown_money.
    trailing_drawdown: bool = False
    max_daily_drawdown_pct: float = 5.0
    min_trading_days: int = 10
    max_calendar_days: int = 45
    max_trading_days: int = 30
    consistency_rule_enabled: bool = False
    # No single day's profit may exceed this % of total profit banked
    # so far at the moment a pass is checked -- a common real "no one
    # lucky day carried the whole challenge" prop-firm rule.
    consistency_max_single_day_profit_pct: float = 30.0
    risk_per_trade_pct: float | None = None   # None = use the report's OWN native risk level, unscaled

    @property
    def profit_target_money(self) -> float:
        return self.starting_balance * self.profit_target_pct / 100.0

    @property
    def max_total_drawdown_money(self) -> float:
        return self.starting_balance * self.max_total_drawdown_pct / 100.0

    @property
    def max_daily_drawdown_money(self) -> float:
        return self.starting_balance * self.max_daily_drawdown_pct / 100.0

    def with_risk(self, risk_per_trade_pct: float | None) -> "PropFirmRules":
        return replace(self, risk_per_trade_pct=risk_per_trade_pct)


def two_phase_defaults(base: PropFirmRules | None = None) -> tuple[PropFirmRules, PropFirmRules]:
    """A common real-world "2-step" evaluation shape layered on top of
    any base rules: phase 1 target 10%, phase 2 target 5%, everything
    else (drawdown limits, day limits) identical and each phase's
    account resets fresh (does not compound the other phase's ending
    balance) -- the standard convention for 2-step challenges."""
    base = base or PropFirmRules()
    return replace(base, profit_target_pct=10.0), replace(base, profit_target_pct=5.0)
