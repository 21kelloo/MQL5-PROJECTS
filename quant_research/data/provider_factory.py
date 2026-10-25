"""Config-driven provider instantiation (module 7): switching between
MT5, Databento, and (later) CSV is exactly one config value --
`provider: mt5` or `provider: databento` -- never a code change in the
strategy, backtest engine, walk-forward, or reporting layers, all of
which only ever see a DataProvider + NativeSeries, never a provider
class name.
"""
from __future__ import annotations

from typing import Any

from quant_research.data.providers.base import DataProvider

_REGISTRY = {
    "mt5": "quant_research.data.providers.mt5_provider.MT5Provider",
    "databento": "quant_research.data.providers.databento_provider.DatabentoProvider",
    "csv": "quant_research.data.providers.csv_provider.CSVProvider",
}


def _import_class(dotted_path: str):
    module_path, class_name = dotted_path.rsplit(".", 1)
    import importlib
    module = importlib.import_module(module_path)
    return getattr(module, class_name)


def create_provider(config: dict[str, Any]) -> DataProvider:
    """Builds a DataProvider from a config dict shaped like:

        {"provider": "databento", "dataset": "GLBX.MDP3", "stype_in": "continuous"}
        {"provider": "mt5", "login": ..., "password": ..., "server": ...}
        {"provider": "csv", "root": "path/to/csv/root"}

    Only `provider` is required; every other key is passed through as a
    keyword argument to that provider's constructor, so each provider's
    OWN constructor signature is the single source of truth for what
    config it accepts -- this factory never duplicates that knowledge.
    """
    config = dict(config)
    provider_name = config.pop("provider", None)
    if not provider_name:
        raise ValueError("config['provider'] is required, e.g. 'mt5' or 'databento'")

    dotted_path = _REGISTRY.get(provider_name.lower())
    if dotted_path is None:
        raise ValueError(f"Unknown provider {provider_name!r}. Known providers: {sorted(_REGISTRY)}")

    cls = _import_class(dotted_path)
    return cls(**config)
