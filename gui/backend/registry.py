"""Discovers what the existing quant_research engine already has to
offer -- strategies and cached datasets -- without duplicating any of
it. Strategies are discovered automatically by scanning every module
in quant_research/strategies/ for a StrategyBase subclass: dropping a
new, properly-structured strategy .py file into that folder is enough
for it to show up in the GUI on the next backend restart, with ZERO
other code changes anywhere (param UI, backtest wiring, walk-forward,
IS/OOS are all driven off StrategyBase.param_space() and
required_timeframes, which every strategy already implements).
"""
from __future__ import annotations

import importlib
import inspect
import pkgutil
from dataclasses import dataclass
from functools import lru_cache
from pathlib import Path
from typing import Any

from quant_research import strategies as strategies_pkg
from quant_research.core.strategy_base import ParamSpec, StrategyBase
from quant_research.core.timeframe import Timeframe
from quant_research.data import cache as data_cache


@lru_cache(maxsize=1)
def _discover_strategy_classes() -> dict[str, type[StrategyBase]]:
    """Keyed by the module's own filename (e.g. "orb_scalper.py" ->
    "orb_scalper") rather than a derived-from-class-name slug -- exact,
    unambiguous, and matches this project's own existing module-naming
    convention (one strategy per file, file named after the strategy).
    Cached for the life of the backend process; restart the backend to
    pick up a newly-added strategy file (a hot-reloading dev server
    would fight the job manager's ProcessPoolExecutor -- see app.py's
    docstring on why --reload is deliberately not used).
    """
    found: dict[str, type[StrategyBase]] = {}
    for module_info in pkgutil.iter_modules(strategies_pkg.__path__, strategies_pkg.__name__ + "."):
        if module_info.ispkg:
            continue
        module = importlib.import_module(module_info.name)
        for _name, obj in inspect.getmembers(module, inspect.isclass):
            if issubclass(obj, StrategyBase) and obj is not StrategyBase and obj.__module__ == module_info.name:
                key = module_info.name.rsplit(".", 1)[-1]
                if key in found:
                    key = f"{key}_{obj.__name__.lower()}"   # only triggers if a module ever defines 2+ strategies
                found[key] = obj
    return found


def _short_description(module) -> str:
    doc = inspect.getdoc(module) or ""
    first_para = doc.split("\n\n")[0].replace("\n", " ").strip()
    return first_para


@dataclass
class StrategyInfo:
    key: str
    name: str
    class_name: str
    description: str
    required_timeframes: list[str]
    params: dict[str, ParamSpec]


def load_strategy_class(key: str) -> type[StrategyBase]:
    classes = _discover_strategy_classes()
    if key not in classes:
        raise KeyError(f"Unknown strategy key {key!r}. Known: {sorted(classes)}")
    return classes[key]


def list_strategies() -> list[StrategyInfo]:
    infos = []
    for key, cls in _discover_strategy_classes().items():
        module = importlib.import_module(cls.__module__)
        infos.append(StrategyInfo(
            key=key,
            name=cls.__name__.replace("Strategy", ""),
            class_name=cls.__name__,
            description=_short_description(module),
            required_timeframes=[tf.value for tf in cls.required_timeframes] or ["M1 (single-timeframe)"],
            params=cls.param_space(),
        ))
    return sorted(infos, key=lambda i: i.key)


def param_spec_to_json(key: str, spec: ParamSpec) -> dict[str, Any]:
    """Turns one ParamSpec into everything the frontend needs to render
    the right control (switch/number/select/text) with the right
    bounds -- see gui/frontend/src/components/ParamField.tsx."""
    if spec.kind == "bool":
        control = "switch"
    elif spec.kind == "int":
        control = "number"
    elif spec.kind == "float":
        control = "number"
    elif spec.kind == "categorical" and spec.choices:
        control = "select"
    else:
        control = "text"
    return {
        "key": key,
        "label": key.replace("_", " ").title(),
        "mql_name": spec.mql_name,
        "kind": spec.kind,
        "control": control,
        "default": spec.default,
        "low": spec.low,
        "high": spec.high,
        "step": spec.step,
        "choices": spec.choices,
    }


@dataclass
class DatasetInfo:
    symbol: str
    dataset_version: str
    timeframes: list[str]
    date_from: str | None
    date_to: str | None


def list_datasets(cache_dir: Path = data_cache.DEFAULT_CACHE_DIR) -> list[DatasetInfo]:
    """Scans data_cache/<SYMBOL>/<TF>__<dataset_version>.parquet and
    groups by (symbol, dataset_version) -- the exact same cache this
    project's CLI scripts (run_orb_backtest.py, run_walk_forward.py,
    ...) already read via data/cache.py, so anything backtestable from
    the command line today shows up here automatically.
    """
    if not cache_dir.exists():
        return []
    groups: dict[tuple[str, str], list[str]] = {}
    for symbol_dir in sorted(cache_dir.iterdir()):
        if not symbol_dir.is_dir():
            continue
        for f in symbol_dir.glob("*.parquet"):
            tf_str, _, rest = f.stem.partition("__")
            dataset_version = rest
            groups.setdefault((symbol_dir.name, dataset_version), []).append(tf_str)

    infos = []
    for (symbol, dataset_version), tfs in groups.items():
        date_from = date_to = None
        try:
            rng = data_cache.cached_range(symbol, Timeframe(tfs[0]), dataset_version, cache_dir)
            if rng is not None:
                date_from, date_to = str(rng[0])[:10], str(rng[1])[:10]
        except Exception:
            pass
        infos.append(DatasetInfo(symbol=symbol, dataset_version=dataset_version,
                                  timeframes=sorted(tfs), date_from=date_from, date_to=date_to))
    return sorted(infos, key=lambda d: (d.symbol, d.dataset_version))
