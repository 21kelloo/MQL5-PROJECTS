# Quant Backtester GUI

A local desktop-style GUI over the existing `quant_research` Python backtesting
engine. It adds no new trading/statistics logic: every number shown here comes
from the same `core/backtest_engine.py`, `core/performance.py`, and
`optimization/walk_forward.py` the project's CLI scripts already use.

```
UI (gui/frontend, React+Vite)
   -> HTTP (gui/backend, FastAPI)
       -> gui/backend/runners/*.py  (thin wiring, no calculations)
           -> quant_research/*      (unchanged engine, strategies, data)
```

## Running it (development)

Two processes, from the repo root:

```bash
# 1. Backend (port 8000) -- do NOT pass --reload, see app.py's docstring
pip install -r gui/backend/requirements.txt
python -m uvicorn gui.backend.app:app --port 8000

# 2. Frontend (port 5173)
cd gui/frontend
npm install
npm run dev
```

Then open http://localhost:5173.

## What's real vs. what's new

- **Real (unchanged engine)**: trade generation, entries/exits, P&L, position
  sizing, commissions/spread, equity, drawdown, every performance metric,
  walk-forward fold logic, IS/OOS backtests.
- **New (this GUI layer only)**: `gui/backend/registry.py` (strategy/dataset
  discovery via `param_space()` and the data cache), `gui/backend/jobs.py`
  (background job queue with real progress), `gui/backend/runners/*.py`
  (translates a UI request into the exact engine calls the CLI scripts already
  make), `gui/backend/persistence.py` (JSON-file result/config storage), and
  the React frontend.

## Adding a new strategy

Add one line to `STRATEGY_MODULES` in `gui/backend/registry.py` pointing at
the class. Its `param_space()` and `required_timeframes` are introspected
automatically -- no frontend changes needed.

## Validation

`gui/backend/runners/backtest_runner.py` was checked against
`quant_research/cli/run_orb_backtest.py` with identical parameters; every
field of `PerformanceStats` matched exactly (see project notes). Re-run this
check after modifying either the engine or the runner.

## Known V1 limitations

- Single-process backend (`uvicorn` without extra workers) -- fine for local,
  single-user use.
- Non-futures symbols (e.g. `USTEC`) always use the fallback CFD contract
  spec (`config/symbols.py`'s `NAS100_FALLBACK_SPEC`) rather than a live MT5
  connection, so no running MT5 terminal is required to use this GUI.
- No Monte Carlo screen yet (see `quant_research/propfirm/` for the
  standalone Monte Carlo engine being built separately) -- the API/runner
  layout leaves an obvious slot (`gui/backend/runners/montecarlo_runner.py`)
  for it once that engine is ready.
- No packaged `.exe` yet -- this is the development-mode experience the
  product spec asked V1 to focus on first.
