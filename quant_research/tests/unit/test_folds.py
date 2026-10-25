"""optimization/folds.py: fold generation correctness and, most
critically, NO FUTURE LEAKAGE -- the single most important property to
verify before any walk-forward run touches a real strategy. Matches the
explicit worked examples from the walk-forward spec (anchored: Train
2010->2014/Test 2014->2015 then Train 2010->2015/Test 2015->2016;
rolling: Train 2010->2014/Test 2014->2015 then Train 2011->2015/
Test 2015->2016) exactly.
"""
import pandas as pd
import pytest

from quant_research.optimization.folds import Fold, WalkForwardConfig, generate_folds

DATA_START = pd.Timestamp("2010-01-01")
DATA_END = pd.Timestamp("2020-01-01")


def _base_config(**overrides):
    defaults = dict(mode="anchored", initial_train=pd.DateOffset(years=4),
                     oos_period=pd.DateOffset(years=1), step=pd.DateOffset(years=1),
                     purge=pd.Timedelta(0), embargo=pd.Timedelta(0), warmup=pd.Timedelta(0))
    defaults.update(overrides)
    return WalkForwardConfig(**defaults)


def test_anchored_matches_worked_example():
    folds = generate_folds(_base_config(mode="anchored"), DATA_START, DATA_END)
    assert folds[0].train_start == pd.Timestamp("2010-01-01")
    assert folds[0].train_end == pd.Timestamp("2014-01-01")
    assert folds[0].test_start == pd.Timestamp("2014-01-01")
    assert folds[0].test_end == pd.Timestamp("2015-01-01")

    assert folds[1].train_start == pd.Timestamp("2010-01-01")   # anchored: start never moves
    assert folds[1].train_end == pd.Timestamp("2015-01-01")     # end grew by step
    assert folds[1].test_start == pd.Timestamp("2015-01-01")
    assert folds[1].test_end == pd.Timestamp("2016-01-01")

    # Every subsequent fold's train_start is identical (expanding window).
    assert all(f.train_start == pd.Timestamp("2010-01-01") for f in folds)
    # Train window length strictly grows fold over fold.
    lengths = [(f.train_end - f.train_start) for f in folds]
    assert lengths == sorted(lengths) and len(set(lengths)) == len(lengths)


def test_rolling_matches_worked_example():
    folds = generate_folds(_base_config(mode="rolling"), DATA_START, DATA_END)
    assert folds[0].train_start == pd.Timestamp("2010-01-01")
    assert folds[0].train_end == pd.Timestamp("2014-01-01")
    assert folds[0].test_start == pd.Timestamp("2014-01-01")
    assert folds[0].test_end == pd.Timestamp("2015-01-01")

    assert folds[1].train_start == pd.Timestamp("2011-01-01")   # rolling: start slides forward
    assert folds[1].train_end == pd.Timestamp("2015-01-01")
    assert folds[1].test_start == pd.Timestamp("2015-01-01")
    assert folds[1].test_end == pd.Timestamp("2016-01-01")

    # Train window length is CONSTANT across every fold in rolling mode.
    lengths = {(f.train_end - f.train_start) for f in folds}
    assert len(lengths) == 1


def test_folds_are_strictly_chronological():
    for mode in ("anchored", "rolling"):
        folds = generate_folds(_base_config(mode=mode), DATA_START, DATA_END)
        assert len(folds) >= 2
        for a, b in zip(folds, folds[1:]):
            assert b.test_start > a.test_start
            assert b.test_end > a.test_end


def test_no_future_leakage_purge_and_embargo_prevent_any_overlap():
    config = _base_config(purge=pd.Timedelta(days=2), embargo=pd.Timedelta(hours=24))
    folds = generate_folds(config, DATA_START, DATA_END)
    assert folds
    for f in folds:
        # The actual training cutoff must be strictly before the actual
        # OOS measurement start -- this is the entire leakage guarantee.
        assert f.purged_train_end <= f.embargoed_test_start
        assert f.purged_train_end == f.train_end - config.purge
        assert f.embargoed_test_start == f.test_start + config.embargo
        # Purge/embargo must have actually shrunk the nominal windows.
        assert f.purged_train_end < f.train_end
        assert f.embargoed_test_start > f.test_start


def test_no_leakage_verified_against_real_bar_timestamps():
    """The strongest possible proof: simulate 1-minute bar timestamps
    across the whole range and confirm the set of timestamps used for
    TRAINING and the set used for OOS EVALUATION (after purge/embargo)
    are completely disjoint for every fold -- not just that the
    boundary dates look right, but that zero actual bars are shared.
    """
    import numpy as np
    config = _base_config(mode="rolling", initial_train=pd.DateOffset(months=6),
                           oos_period=pd.DateOffset(months=1), step=pd.DateOffset(months=1),
                           purge=pd.Timedelta(hours=6), embargo=pd.Timedelta(hours=6))
    short_end = pd.Timestamp("2012-01-01")
    folds = generate_folds(config, DATA_START, short_end)
    assert folds
    all_bars = pd.date_range(DATA_START, short_end, freq="1min")
    for f in folds:
        train_bars = all_bars[(all_bars >= f.warmup_start) & (all_bars < f.purged_train_end)]
        test_bars = all_bars[(all_bars >= f.embargoed_test_start) & (all_bars < f.test_end)]
        assert len(train_bars) > 0 and len(test_bars) > 0
        overlap = np.intersect1d(train_bars.values, test_bars.values)
        assert len(overlap) == 0, f"fold {f.index}: {len(overlap)} bars leaked across train/test"


def test_warmup_clipped_to_data_start_never_reaches_before_it():
    config = _base_config(warmup=pd.Timedelta(days=30))
    folds = generate_folds(config, DATA_START, DATA_END)
    for f in folds:
        assert f.warmup_start >= DATA_START


def test_test_warmup_never_precedes_purged_train_end():
    config = _base_config(warmup=pd.Timedelta(days=400))  # deliberately huge
    folds = generate_folds(config, DATA_START, DATA_END)
    for f in folds:
        assert f.test_warmup_start >= f.purged_train_end


def test_final_holdout_excludes_trailing_period_from_every_fold():
    config = _base_config(final_holdout=pd.DateOffset(years=2))
    folds = generate_folds(config, DATA_START, DATA_END)
    assert folds
    holdout_start = DATA_END - pd.DateOffset(years=2)
    for f in folds:
        assert f.test_end <= holdout_start
    # Without the holdout, later folds would have existed reaching closer to DATA_END.
    folds_no_holdout = generate_folds(_base_config(), DATA_START, DATA_END)
    assert len(folds_no_holdout) > len(folds)


def test_reproducibility_identical_config_yields_identical_folds():
    config = _base_config(mode="rolling", purge=pd.Timedelta(days=1), embargo=pd.Timedelta(hours=12))
    a = generate_folds(config, DATA_START, DATA_END)
    b = generate_folds(config, DATA_START, DATA_END)
    assert a == b


def test_step_smaller_than_oos_period_allows_overlapping_test_windows_by_design():
    # Overlap is an explicitly supported, opt-in configuration (the spec
    # lists "optional overlap" as a configuration item) -- step < oos_period
    # should be accepted, not rejected, and consecutive test windows
    # should indeed overlap when configured this way.
    config = _base_config(step=pd.DateOffset(months=6), oos_period=pd.DateOffset(years=1))
    folds = generate_folds(config, DATA_START, DATA_END)
    assert len(folds) >= 2
    assert folds[1].test_start < folds[0].test_end   # genuine overlap


def test_data_range_too_short_for_any_fold_returns_empty_list():
    folds = generate_folds(_base_config(), pd.Timestamp("2010-01-01"), pd.Timestamp("2011-01-01"))
    assert folds == []


def test_invalid_mode_rejected():
    with pytest.raises(ValueError):
        WalkForwardConfig(mode="sideways")
