"""Export of parameter sets (module 12): JSON/CSV plus a native MT5
.set file, generated directly from the strategy's param_space() /
non_trading_inputs() / separators() / mql5_input_order() registries --
the Python configuration is the single source of truth; this is the
one place that turns it into something MT5 can load.

Every walk-forward/Optuna result should call generate_set_file() (or
export_full()) so the .set handed back to MT5 always matches exactly
what the Python engine tested -- there is no separate, hand-maintained
list of EA inputs anywhere in this framework.
"""
from __future__ import annotations

import json
from pathlib import Path
from typing import Any

from quant_research.core.strategy_base import ParamSpec, StrategyBase


def _format_value(spec: ParamSpec, value: Any) -> str:
    if spec.kind == "bool":
        return "true" if bool(value) else "false"
    if spec.kind == "categorical" and spec.enum_map is not None:
        return str(spec.enum_map[value])
    if spec.kind in ("int",):
        return str(int(value))
    if spec.kind in ("float",):
        return str(float(value))
    return str(value)   # categorical string (time strings, comments, ...)


def generate_set_file(strategy_cls: type[StrategyBase], params: dict[str, Any] | None = None,
                       non_trading_overrides: dict[str, Any] | None = None) -> str:
    """Builds the full .set file text for strategy_cls. `params` overrides
    param_space() defaults (e.g. a walk-forward window's champion
    parameters); `non_trading_overrides` overrides non_trading_inputs()
    defaults (rarely needed -- e.g. a different magic number per run).
    Every MQL5 input the EA declares is written, in the EA's own
    declaration order, even where the value is just the compiled default.
    """
    trading_specs = strategy_cls.param_space()
    admin_specs = strategy_cls.non_trading_inputs()
    separators = strategy_cls.separators()
    order = strategy_cls.mql5_input_order()

    trading_values = {k: spec.default for k, spec in trading_specs.items()}
    trading_values.update(params or {})
    admin_values = {k: spec.default for k, spec in admin_specs.items()}
    admin_values.update(non_trading_overrides or {})

    mql_name_to_line: dict[str, str] = {}
    for key, spec in trading_specs.items():
        mql_name_to_line[spec.mql_name] = f"{spec.mql_name}={_format_value(spec, trading_values[key])}"
    for key, spec in admin_specs.items():
        mql_name_to_line[spec.mql_name] = f"{spec.mql_name}={_format_value(spec, admin_values[key])}"
    for mql_name, text in separators.items():
        mql_name_to_line[mql_name] = f"{mql_name}={text}"

    missing = [n for n in order if n not in mql_name_to_line]
    if missing:
        raise ValueError(f"mql5_input_order() references undeclared inputs: {missing}")

    lines = [mql_name_to_line[name] for name in order]
    return "\n".join(lines) + "\n"


def save_set_file(strategy_cls: type[StrategyBase], out_path: str | Path,
                   params: dict[str, Any] | None = None,
                   non_trading_overrides: dict[str, Any] | None = None) -> Path:
    out_path = Path(out_path)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(generate_set_file(strategy_cls, params, non_trading_overrides), encoding="utf-8")
    return out_path


def export_full(strategy_cls: type[StrategyBase], out_dir: str | Path, name: str,
                 params: dict[str, Any] | None = None,
                 non_trading_overrides: dict[str, Any] | None = None,
                 extra_manifest: dict[str, Any] | None = None) -> dict[str, Path]:
    """Writes .set + JSON + CSV together, all from the same source
    values, plus a small manifest -- the bundle every optimization
    result (and this manual parity run) should produce so the .set
    handed to MT5 is traceable back to exactly what Python tested.
    """
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)

    trading_specs = strategy_cls.param_space()
    admin_specs = strategy_cls.non_trading_inputs()
    trading_values = {k: spec.default for k, spec in trading_specs.items()}
    trading_values.update(params or {})
    admin_values = {k: spec.default for k, spec in admin_specs.items()}
    admin_values.update(non_trading_overrides or {})

    set_path = save_set_file(strategy_cls, out_dir / f"{name}.set", params, non_trading_overrides)

    json_payload = {
        "strategy": f"{strategy_cls.__module__}.{strategy_cls.__qualname__}",
        "trading_params": {trading_specs[k].mql_name: v for k, v in trading_values.items()},
        "non_trading_params": {admin_specs[k].mql_name: v for k, v in admin_values.items()},
        **(extra_manifest or {}),
    }
    json_path = out_dir / f"{name}.json"
    json_path.write_text(json.dumps(json_payload, indent=2, default=str), encoding="utf-8")

    csv_lines = ["mql_name,python_key,value,default,is_optimizable"]
    for k, spec in trading_specs.items():
        v = trading_values[k]
        csv_lines.append(f"{spec.mql_name},{k},{v},{spec.default},True")
    for k, spec in admin_specs.items():
        v = admin_values[k]
        csv_lines.append(f"{spec.mql_name},{k},{v},{spec.default},False")
    csv_path = out_dir / f"{name}.csv"
    csv_path.write_text("\n".join(csv_lines) + "\n", encoding="utf-8")

    return {"set": set_path, "json": json_path, "csv": csv_path}
