"""Monte Carlo extension point (Phase C) -- ARCHITECTURE ONLY, per
explicit instruction: "Do not implement Monte Carlo yet. Only design
the architecture so Monte Carlo can be plugged in later." Nothing in
this file runs a simulation; it exists so Phase C has an obvious,
already-agreed plug-in point instead of requiring a redesign of
WalkForwardResult/FoldResult when that work begins.

The natural input already exists on today's WalkForwardResult with no
further changes needed: `FoldResult.oos_deals` (optimization/
walk_forward.py) is the exact per-fold, chronologically-ordered closed
trade list a block/path-preserving bootstrap needs (see this project's
original architecture plan's `core/montecarlo.py` note: block bootstrap,
NOT naive iid trade shuffling, so it respects daily trade/loss-count
gating -- shuffling individual trades independently would let sequences
past InpMaxTradesPerDay/InpMaxLossesPerDay that the live EA could never
actually produce).

Planned Phase C shape (not implemented):

    class MonteCarloEngine(Protocol):
        def run(self, result: WalkForwardResult, n_simulations: int,
                 block_size: int) -> MonteCarloReport: ...

`MonteCarloReport` would hold the simulated equity-curve distribution
and derived confidence bands (e.g. 5th/50th/95th percentile max
drawdown, terminal equity, time-to-recovery) built from resampled
BLOCKS of `FoldResult.oos_deals` (preserving each block's internal
trade sequence and timing), concatenated the same way
`walk_forward.py` already chains real OOS equity fold-to-fold.
"""
from __future__ import annotations

from typing import Protocol

from quant_research.optimization.walk_forward import WalkForwardResult


class MonteCarloEngine(Protocol):
    """Phase C implements this. Deliberately unimplemented here."""

    def run(self, result: WalkForwardResult, n_simulations: int, block_size: int):
        ...
