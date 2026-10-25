"""Walk-forward fold generation (Phase B). Pure, deterministic date-range
arithmetic -- no data loading, no backtesting, no Optuna -- so its
correctness (no future leakage, reproducibility) can be verified in
complete isolation before it ever touches a real backtest.

Two modes, both configurable (nothing hardcoded):

  ANCHORED (default): the training window's START never moves; its END
  grows by `step` each fold (expanding window). Matches the worked
  example: Train 2010->2014 / Test 2014->2015, then
  Train 2010->2015 / Test 2015->2016, ...

  ROLLING: the training window has a FIXED length (`initial_train`);
  both its start and end slide forward by `step` each fold. Matches:
  Train 2010->2014 / Test 2014->2015, then
  Train 2011->2015 / Test 2015->2016, ...

Purge and embargo protect the train/test boundary from lookahead (de
Prado, "Advances in Financial Machine Learning"): `purge` trims the END
of the nominal training window (data whose feature/label lookback could
bleed across the boundary is simply never trained on); `embargo` trims
the START of the nominal test window (an additional safety margin right
after the boundary is skipped entirely, never scored). `warmup` extends
BEFORE the training window's true start purely to hydrate strategy
state (VWAP session accumulation, trend bias) before optimization
begins measuring performance -- mirrors this project's existing
tiered/warm-start pattern in backtest_engine.run_backtest, extended to
the fold boundary itself.
"""
from __future__ import annotations

from dataclasses import dataclass, field
from typing import Literal, Optional

import numpy as np
import pandas as pd

Mode = Literal["anchored", "rolling"]


@dataclass(frozen=True)
class WalkForwardConfig:
    mode: Mode = "anchored"
    initial_train: pd.DateOffset = field(default_factory=lambda: pd.DateOffset(years=4))
    oos_period: pd.DateOffset = field(default_factory=lambda: pd.DateOffset(years=1))
    step: pd.DateOffset = field(default_factory=lambda: pd.DateOffset(years=1))
    purge: pd.Timedelta = pd.Timedelta(0)
    embargo: pd.Timedelta = pd.Timedelta(0)
    warmup: pd.Timedelta = pd.Timedelta(days=3)
    final_holdout: Optional[pd.DateOffset] = None

    def __post_init__(self):
        if self.mode not in ("anchored", "rolling"):
            raise ValueError(f"mode must be 'anchored' or 'rolling', got {self.mode!r}")


@dataclass(frozen=True)
class Fold:
    index: int
    train_start: pd.Timestamp
    train_end: pd.Timestamp             # == test_start (nominal IS/OOS boundary)
    test_start: pd.Timestamp
    test_end: pd.Timestamp
    warmup_start: pd.Timestamp          # >= data_start; feeds state-hydration-only bars before train_start
    purged_train_end: pd.Timestamp      # actual training data cutoff (train_end - purge)
    embargoed_test_start: pd.Timestamp  # actual OOS measurement start (test_start + embargo)
    test_warmup_start: pd.Timestamp     # >= purged_train_end; feeds state-hydration-only bars before embargoed_test_start


def generate_folds(config: WalkForwardConfig, data_start, data_end) -> list[Fold]:
    """Generates every fold whose OOS period fits within
    [data_start, data_end - final_holdout). Pure function of its
    inputs: calling this twice with identical arguments always produces
    identical fold boundaries (reproducibility is a direct consequence
    of there being no hidden state, randomness, or I/O here at all).
    """
    data_start = pd.Timestamp(data_start)
    data_end = pd.Timestamp(data_end)
    effective_end = data_end - config.final_holdout if config.final_holdout is not None else data_end

    folds: list[Fold] = []
    k = 0
    while True:
        if config.mode == "anchored":
            train_start = data_start
            train_end = data_start + config.initial_train + k * config.step
        else:  # rolling
            train_start = data_start + k * config.step
            train_end = train_start + config.initial_train

        test_start = train_end
        test_end = test_start + config.oos_period

        if test_end > effective_end:
            break
        if train_start >= train_end:
            break  # degenerate config (e.g. step so large train_start overtook train_end) -- stop rather than loop forever

        warmup_start = max(data_start, train_start - config.warmup)
        purged_train_end = train_end - config.purge
        embargoed_test_start = test_start + config.embargo
        test_warmup_start = max(purged_train_end, embargoed_test_start - config.warmup)

        folds.append(Fold(
            index=k, train_start=train_start, train_end=train_end,
            test_start=test_start, test_end=test_end, warmup_start=warmup_start,
            purged_train_end=purged_train_end, embargoed_test_start=embargoed_test_start,
            test_warmup_start=test_warmup_start,
        ))
        k += 1

    return folds
