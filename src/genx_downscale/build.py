"""Write a sienna_ny run's config/gen/ from one GenX solution: every generator and storage file.

Gas comes from gas.py and everything else from siting.py (the rules are in its docstring). The new run starts from a
reference run, whose config/grid/, config/load/ and simulation.json are copied when the new run lacks them. Capacity
is placed at the reference run's buses, using their baseline load. Wind and solar without CPA locations are spread
over a pool's buses in proportion to the reference run's wind and utility solar capacity, and its hydro plants are
scaled to GenX's hydro capacity.

Writes to <out>/config/gen/:
- thermal_config.csv (with gas.py's _matching.csv and _retired.csv), nuclear_config.csv, hydrogen_config.csv,
  pumped_config.csv, storage_config.csv, wind_config.csv, solar_upv_config.csv, solar_dpv_config.csv and
  hydro_config.csv, in sienna_ny's columns;
- sites.csv: one row per unit that needs an hourly series (wind, utility and distributed solar, hydro), with its
  config file, class, GenX resource, pool, zone, bus, latitude and longitude for the weather series, and Pmax. The
  source column says how the unit was placed: cpa (from candidate project areas; cpas and max_km give the number of
  CPAs and the largest CPA-to-bus distance), reference (in proportion to the reference run's units), even (evenly
  over the pool's buses), bus (at a zone's largest-load bus) or reference plant (a scaled hydro plant). The weather
  repository reads this file;
- capacity_check.csv: GenX's capacity and the capacity written, per pool and group of classes;
- nuclear_report.csv and hydrogen_report.csv: the nuclear units kept and the gas units hydrogen was placed at.

Wind and solar units get new names (<technology>_<bus>, dpv_<bus>) that the reference run's series files lack; until
the weather repository writes their series, series.py copies the series of the nearest reference unit.

Example:
  python -m genx_downscale.build --genx <GenX case dir> \\
      --cpa <study>/MGA_Combined_Results/CPA_downscaled_capacity_p3.csv \\
      --run <sienna_ny>/runs/test_run --out <sienna_ny>/runs/genx_lc \\
      --fuel-prices <sienna_ny>/time_series/fuelPriceWeekly_2023.csv
"""
import argparse
import shutil
from pathlib import Path

import pandas as pd

from . import buses as B
from . import cpa as C
from . import gas, siting
from .genx import read_capacity
from .zones import pool_of


def _copy_reference(run, out):
    for part in ("config/grid", "config/load"):
        if not (out / part).exists():
            shutil.copytree(run / part, out / part)
    if not (out / "simulation.json").exists():
        shutil.copy(run / "simulation.json", out / "simulation.json")


def build(genx, run, out, cpa_path=None, case_id=None, iteration=None, mga=None, gas_scale=1.0,
          gas_method="oldest_first", seed=0, fuel_prices=None, pre_retire=None, split_combined=False,
          hydrogen_heat_rate=siting.HYDROGEN_HEAT_RATE, hydrogen_fuel_price=siting.HYDROGEN_FUEL_PRICE,
          nuclear_bus=None):
    run, out = Path(run), Path(out)
    gen = out / "config" / "gen"
    gen.mkdir(parents=True, exist_ok=True)
    if out.resolve() != run.resolve():
        _copy_reference(run, out)
    ref = run / "config" / "gen"
    cap = read_capacity(genx, case_id, iteration, mga)
    buses = B.read(run)

    kept, _, retired = gas.build(genx, gen / "thermal_config.csv", gas_scale, gas_method, seed, None, fuel_prices,
                                 pre_retire, split_combined, case_id, iteration, mga)
    fleet = gas.read_fleet(None, fuel_prices)
    fleet = fleet[fleet.FuelType == "Natural Gas"]
    if pre_retire:
        fleet = fleet[~fleet.PTID.isin(set(pd.read_csv(pre_retire).PTID))]

    nuclear, nuclear_report = siting.nuclear(cap, buses, new_bus=nuclear_bus)
    hydrogen, hydrogen_report = siting.hydrogen(cap, buses, fleet, retired, hydrogen_heat_rate, hydrogen_fuel_price,
                                                seed)
    pumped = siting.pumped_hydro(cap, buses)
    storage = siting.storage(cap, buses)
    dpv = siting.distributed_solar(cap, buses)
    hydro = siting.hydro(cap, pd.read_csv(ref / "hydro_config.csv"))
    cpas = None
    if cpa_path:
        cpas, it, dropped = C.read(cpa_path, cap)
        print(f"CPA table: iter {it}; {len(cpas)} CPAs in New York; {len(dropped)} clusters with capacity but no CPA "
              f"in New York ({dropped.sum():.0f} MW, spread over their pools' buses in proportion to the reference "
              f"run's capacity instead)")
    wind = siting.wind_solar(cap, buses, siting.WIND, pd.read_csv(ref / "wind_config.csv"), cpas)
    upv = siting.wind_solar(cap, buses, siting.SOLAR, pd.read_csv(ref / "solar_upv_config.csv"), cpas)

    unit_cols = ["Name", "bus_id", "zone", "latitude", "longitude", "Pmax"]
    files = {"nuclear_config.csv": nuclear, "hydrogen_config.csv": hydrogen, "pumped_config.csv": pumped,
             "storage_config.csv": storage, "solar_dpv_config.csv": dpv, "hydro_config.csv": hydro,
             "wind_config.csv": wind.reindex(columns=unit_cols), "solar_upv_config.csv": upv.reindex(columns=unit_cols)}
    for name, df in files.items():
        df.to_csv(gen / name, index=False)
    nuclear_report.to_csv(gen / "nuclear_report.csv", index=False, float_format="%.1f")
    hydrogen_report.to_csv(gen / "hydrogen_report.csv", index=False, float_format="%.2f")

    zone_pool = lambda z: z.map(pool_of)     # noqa: E731
    sites = pd.concat([
        wind.assign(config="wind_config.csv"), upv.assign(config="solar_upv_config.csv"),
        dpv.assign(config="solar_dpv_config.csv", cls="distributed_solar", pool=zone_pool(dpv.zone), source="bus"),
        hydro.assign(config="hydro_config.csv", cls="hydro", pool=zone_pool(hydro.zone), source="reference plant"),
    ], ignore_index=True)
    sites = sites.reindex(columns=["Name", "config", "cls", "resource", "pool", "zone", "bus_id", "latitude",
                                   "longitude", "Pmax", "source", "cpas", "max_km"])
    sites.to_csv(gen / "sites.csv", index=False)

    written = pd.concat([
        pd.DataFrame(dict(pool=zone_pool(kept.zone), group="natural_gas", mw=kept.Pmax)),
        pd.DataFrame(dict(pool=zone_pool(nuclear.zone), group="nuclear", mw=nuclear.Pmax)),
        pd.DataFrame(dict(pool=zone_pool(hydrogen.zone), group="hydrogen", mw=hydrogen.pmax)),
        pd.DataFrame(dict(pool=zone_pool(pumped.zone), group="pumped_hydro", mw=pumped.power_mw)),
        pd.DataFrame(dict(pool=zone_pool(storage.zone), group="battery", mw=storage.EndCap)),
        pd.DataFrame(dict(pool=sites.pool, group=sites.cls.map(lambda c: siting.CHECK_GROUP.get(c, c)), mw=sites.Pmax)),
    ], ignore_index=True)
    check = siting.capacity_check(cap, written)
    check.to_csv(gen / "capacity_check.csv", index=False, float_format="%.1f")
    print(f"wrote {gen}: {len(nuclear)} nuclear, {len(hydrogen)} hydrogen, {len(pumped)} pumped hydro, "
          f"{len(storage)} storage, {len(wind)} wind, {len(upv)} utility solar, {len(dpv)} distributed solar and "
          f"{len(hydro)} hydro units")
    off = check[(check.difference_mw.abs() > 1) & (check.note == "")]
    print("capacity written is within 1 MW of GenX's in every pool and group" if off.empty else
          f"capacity written differs from GenX's by more than 1 MW:\n{off.round(1).to_string(index=False)}")
    skipped = check[check.note != ""]
    if len(skipped):
        print("not written (not modeled in sienna_ny): " +
              ", ".join(f"{r.group} {r.genx_mw:.0f} MW in {r.pool}" for r in skipped.itertuples()))
    return check


def _pool_bus(text):
    pool, bus = text.split("=")
    return pool, int(bus)


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--genx", required=True,
                    help="GenX case directory (results/capacity.csv) or an MGA combined capacity table")
    ap.add_argument("--case-id", help="MGA table: the solution's case id")
    ap.add_argument("--iter", type=int, dest="iteration", help="MGA table: the solution's Iter")
    ap.add_argument("--mga", help="MGA table: Min, Max or Results")
    ap.add_argument("--cpa", help="GenX CPA downscaling table (CPA_downscaled_capacity_<p>.csv or Selected_CPA_*.csv)")
    ap.add_argument("--run", required=True, help="reference sienna_ny run directory (e.g. runs/test_run)")
    ap.add_argument("--out", required=True, help="run directory to write")
    ap.add_argument("--fuel-prices", help="sienna_ny's weekly fuel prices, for the gas units' COST_1")
    ap.add_argument("--gas-scale", type=float, default=1.0, help="multiplier on GenX's gas capacity (default 1)")
    ap.add_argument("--gas-method", choices=gas.METHODS, default="oldest_first",
                    help="how gas.py chooses units to retire (default oldest_first)")
    ap.add_argument("--seed", type=int, default=0, help="seed for random gas retirement and hydrogen sampling")
    ap.add_argument("--pre-retire", help="CSV of gas PTIDs to retire first")
    ap.add_argument("--split-combined", action="store_true",
                    help="split the C&E and G-I gas targets by existing gas capacity, as acorn-julia does")
    ap.add_argument("--hydrogen-heat-rate", default=str(siting.HYDROGEN_HEAT_RATE),
                    help=f"hydrogen heat rate in MMBtu/MWh, the same for every unit (default "
                         f"{siting.HYDROGEN_HEAT_RATE}, test_run's), or \"plant\" for the capacity-weighted heat rate "
                         "of the gas units at each unit's bus (or of units sampled elsewhere in NY, for a pool with no "
                         "gas units)")
    ap.add_argument("--hydrogen-fuel-price", type=float, default=siting.HYDROGEN_FUEL_PRICE,
                    help=f"hydrogen fuel price in $/MMBtu (default {siting.HYDROGEN_FUEL_PRICE}, test_run's)")
    ap.add_argument("--nuclear-bus", type=_pool_bus, action="append", default=[], metavar="POOL=BUS",
                    help="bus for a pool's new nuclear, e.g. G-I=73 (repeatable)")
    a = ap.parse_args(argv)
    rate = a.hydrogen_heat_rate if a.hydrogen_heat_rate == "plant" else float(a.hydrogen_heat_rate)
    build(a.genx, a.run, a.out, a.cpa, a.case_id, a.iteration, a.mga, a.gas_scale, a.gas_method, a.seed,
          a.fuel_prices, a.pre_retire, a.split_combined, rate, a.hydrogen_fuel_price, dict(a.nuclear_bus))


if __name__ == "__main__":
    main()
