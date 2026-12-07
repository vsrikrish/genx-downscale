"""What the package reads from a sienna_ny run (sienna_ny: https://github.com/britols/sienna_ny).

A run directory holds simulation.json and config/{gen,grid,load}/; its hourly series are in a separate
time_series/<climate> directory, one file per series and year (load_baseline_1983.csv, hydro_1983.csv, ...), 8760 rows
on the 2019 calendar in UTC.
"""
import json
from pathlib import Path

import numpy as np
import pandas as pd


def read_buses(grid_dir):
    bus = pd.read_csv(Path(grid_dir) / "bus_config.csv")
    bus["zone"] = bus["zone"].astype(str).str.strip()
    return bus.set_index("busIdx")


def sources(grid_dir):
    """Interconnect Sources as sienna_ny's FULL_SIMULATION.jl names them, with static import and export caps (MW)."""
    ext = pd.read_csv(Path(grid_dir) / "external_interconnects.csv")
    bus = read_buses(grid_dir)
    return pd.DataFrame(dict(
        source=[f"Source_{r.name}_{r.bus_id}" for r in ext.itertuples(index=False)],
        area=ext.interface.to_numpy(), bus=ext.bus_id.to_numpy(),
        zone=[bus.loc[b].zone for b in ext.bus_id],
        import_mw=ext.if_max_mw.astype(float).to_numpy(), export_mw=(-ext.if_min_mw).astype(float).to_numpy(),
    ))


def net_load(run_dir, ts_dir, year):
    """NY net load (8760, UTC) as FULL_SIMULATION.jl builds it, before its per-bus clamp at 0.

    Sum over load components of scaling x zone series (participation factors sum to 1 in each zone), minus
    distributed PV and small hydro.
    """
    run_dir, ts_dir = Path(run_dir), Path(ts_dir)
    scaling = json.loads((run_dir / "simulation.json").read_text())["load_scaling"]
    total = np.zeros(8760)
    for key, name in [("base", "baseline"), ("res", "resstock"), ("com", "comstock"), ("ev", "ev")]:
        cfg = pd.read_csv(run_dir / "config" / "load" / f"load_{name}_config.csv")
        ts = pd.read_csv(ts_dir / f"load_{name}_{year}.csv", index_col=0)
        pf = cfg.groupby("zone").participation_factor.sum()
        total += scaling[key] * sum(pf[z] * ts[z].to_numpy(float) for z in pf.index)
    gen = run_dir / "config" / "gen"
    dpv = pd.read_csv(gen / "solar_dpv_config.csv")
    solar = pd.read_csv(ts_dir / f"solar_{year}.csv", index_col=0)
    total -= sum(r.Pmax * solar[r.Name].to_numpy(float) for r in dpv.itertuples())
    hyd = pd.read_csv(gen / "hydro_config.csv")
    hydro = pd.read_csv(ts_dir / f"hydro_{year}.csv", index_col=0)
    small = hyd[hyd.is_small.astype(str).str.lower().isin(["true", "1"])]
    total -= sum(r.Pmax * hydro[r.Name].to_numpy(float) for r in small.itertuples())
    return total
