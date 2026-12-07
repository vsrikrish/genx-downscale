"""Write a sienna_ny run's thermal_config.csv: the existing NY gas units, retired or duplicated within each GenX zone
until its gas capacity matches a GenX solution.

Based on acorn-julia `src/python/prepare_inputs.py` (`match_ng_capacity`, `split_combined_zones`,
`retire_generators`, `duplicate_generators`), applied to the existing NY thermal fleet from nygrid2sienna:
  1. Target gas capacity per GenX zone = sum of EndCap over the zone's natural_gas resources (genx.CLASSES), times
     --scale.
  2. Each of GenX's eight NY zones names a pool of NYISO zones: C&E covers C and E, G-I covers G, H and I, and each of
     the other six covers one zone. Units are retired or duplicated within a pool, whichever of its zones they are in.
     With --split-combined, the C&E and G-I targets are split in proportion to each zone's existing gas capacity
     and each NYISO zone is its own pool, as in acorn-julia.
  3. In a pool with more gas capacity than its target, units are retired one at a time (by default oldest first)
     until the retired capacity reaches the excess; retiring the last unit can take the pool below its target, as in
     acorn-julia. In a pool with less gas capacity than its target, units of the pool are drawn at random, with
     replacement, and duplicated (named <Name>_DUP_<n>) until the shortfall is covered; a pool with no gas units gets
     none (no_units_to_duplicate in the report).
  4. Units on other fuels (fuel oil, kerosene, coal) are all retired, as in acorn-julia; the least-cost solution of
     GenX's inputs_p3 base study has none of these in NY.
--scale multiplies the GenX targets: 1 matches GenX's gas capacity, 0 retires every gas unit, and values in between
keep about that fraction of it.

In-service dates come from NYISO's 2026 Gold Book (data/goldbook_2026_in_service.csv, written by goldbook.py). A unit
is matched to the Gold Book by PTID. Where one PTID covers units with different dates, it takes the date of the Gold
Book unit with the most similar name. Plants that the 2026 Gold Book lists under other PTIDs are matched through
data/goldbook_ptid_aliases.csv. A unit whose PTID is in neither table gets no date and counts as the oldest. In the
default fleet these are four gas units, all in nygrid2sienna's list of units unavailable in its 2040 cases (see
data/README.md).

Fuel cost (COST_1, $/MWh) = HeatRateLM_1 x the mean of the zone's weekly gas prices in --fuel-prices, using
nygrid2sienna's mapping from zone to price column; without --fuel-prices, COST_1 is the heat rate. highest_cost_first
and lowest_cost_first sort by it; sienna_ny's FULL_SIMULATION.jl does not read it. HeatRateLM_0 is set to 0, as
nygrid2sienna does for its 2040 cases (38 of the 227 fitted no-load terms are negative).

Writes --out (thermal_config.csv in sienna_ny's columns, kept units only), <out stem>_matching.csv (per pool:
existing, target and kept MW, units retired and duplicated, kept MW per zone) and <out stem>_retired.csv (the
retired gas units with zone, bus, Pmax, heat rate, in-service date and cost). The default fleet is nygrid2sienna's
Data/clcpa2040/config/thermal_config.csv (227 units); see data/README.md.

Note: sienna_ny's default thermal formulation (ThermalBasicDispatch) holds every unit at or above Pmin in every hour.
With gas units in the fleet, set "thermal_formulation" in simulation.json to "dispatch_no_min" (continuous, 0 to Pmax)
or "basic_uc" (on/off binaries).

Examples:
  python -m genx_downscale.gas --genx <GenX case dir> --fuel-prices <sienna_ny>/time_series/fuelPriceWeekly_2023.csv \\
      --out <sienna_ny>/runs/<run>/config/gen/thermal_config.csv
  python -m genx_downscale.gas --genx <study>/MGA_Combined_Results/combined_capacity_multIter_p3.csv --iter 3 \\
      --mga Max --out <sienna_ny>/runs/<run>/config/gen/thermal_config.csv
"""
import argparse
import difflib
from pathlib import Path

import numpy as np
import pandas as pd

from .genx import capacity_by_zone, read_capacity
from .zones import COMBINED, POOLS

DATA = Path(__file__).parent / "data"
SIENNA_COLUMNS = ["Name", "PTID", "zone", "UnitType", "FuelType", "Latitude", "Longitude", "Pmax", "Pmin",
                  "maxRampAgc", "maxRamp10", "maxRamp30", "maxRamp60", "HeatRateLM_1", "HeatRateLM_0",
                  "HeatRateLM_R2", "HeatRateQM_2", "HeatRateQM_1", "HeatRateQM_0", "HeatRateQM_R2", "useQM", "fid",
                  "bus_id", "HubDist", "starttime", "heat_rate", "COST_1"]
METHODS = ("oldest_first", "highest_cost_first", "lowest_cost_first", "largest_first", "smallest_first", "random")


def gas_price_column(zone):
    """nygrid2sienna's mapping from NYISO zone to gas-price column (sienna_ny parsing_utils.jl `_fuel_price_column`)."""
    if zone in ("F", "G", "H", "I"):
        return "NG_F2I"
    return {"J": "NG_J", "K": "NG_K"}.get(zone, "NG_A2E")


def read_fleet(path=None, fuel_prices=None):
    f = pd.read_csv(path or DATA / "existing_thermal_fleet.csv")
    f.columns = [c.strip().lstrip("﻿") for c in f.columns]
    f = f.rename(columns={"Zone": "zone", "BusId": "bus_id"})
    f["zone"] = f.zone.astype(str).str.strip()
    dup = f.Name.duplicated(keep=False)
    f.loc[dup, "Name"] = f.loc[dup, "Name"] + "_" + f.loc[dup, "PTID"].astype(str)
    assert not f.Name.duplicated().any(), "unit names must be unique"
    f["heat_rate"] = f.HeatRateLM_1
    f["HeatRateLM_0"] = 0.0
    if fuel_prices is not None:
        p = pd.read_csv(fuel_prices).drop(columns=["TimeStamp"], errors="ignore").mean()
        f["COST_1"] = [r.HeatRateLM_1 * p[gas_price_column(r.zone)] if r.FuelType == "Natural Gas" else np.nan
                       for r in f.itertuples()]
    else:
        f["COST_1"] = f.HeatRateLM_1
    return f


def add_in_service(fleet, dates_path=None, aliases_path=None):
    """Return a copy of fleet with each unit's in-service date from the 2026 Gold Book (NaT where neither the unit's
    PTID nor its alias is in the table)."""
    gb = pd.read_csv(dates_path or DATA / "goldbook_2026_in_service.csv", parse_dates=["in_service"])
    alias = pd.read_csv(aliases_path or DATA / "goldbook_ptid_aliases.csv").set_index("fleet_PTID").goldbook_PTID
    by_ptid = dict(list(gb.groupby("PTID")))
    dates = []
    for r in fleet.itertuples():
        g = by_ptid.get(r.PTID)
        if g is None and r.PTID in alias.index:
            g = by_ptid.get(alias[r.PTID])
        if g is None:
            dates.append(pd.NaT)
        elif g.in_service.nunique() == 1:
            dates.append(g.in_service.iloc[0])
        else:                        # one PTID, several dates: take the Gold Book unit whose name is most similar
            name = str(r.Name).lower()
            similarity = lambda u: difflib.SequenceMatcher(None, name, u.goldbook_name.lower()).ratio()  # noqa: E731
            best = max(g.itertuples(), key=similarity)
            dates.append(best.in_service)
    out = fleet.copy()
    out["in_service"] = pd.to_datetime(pd.Series(dates, index=fleet.index))
    return out


def genx_gas_targets(genx, scale=1.0, case_id=None, iteration=None, mga=None):
    """Gas capacity (MW) per GenX zone in one GenX solution, times scale."""
    cap = read_capacity(genx, case_id, iteration, mga)
    return {z: scale * mw for z, mw in capacity_by_zone(cap, "natural_gas").items()}


def split_combined_zones(targets, fleet):
    """acorn-julia split_combined_zones: share a combined zone's target by existing gas capacity."""
    gas = fleet[fleet.FuelType == "Natural Gas"].groupby("zone").Pmax.sum()
    out = {}
    for z, cap in targets.items():
        parts = COMBINED.get(z, [z])
        existing = np.array([gas.get(p, 0.0) for p in parts])
        share = existing / existing.sum() if existing.sum() > 0 else np.full(len(parts), 1 / len(parts))
        for p, s in zip(parts, share):
            out[p] = cap * s
    return out


def _order(units, method, rng):
    if method == "oldest_first":     # NaT (no Gold Book date) sorts first
        return units.sort_values("in_service", ascending=True, na_position="first", kind="stable")
    if method == "highest_cost_first":
        return units.sort_values("COST_1", ascending=False, kind="stable")
    if method == "lowest_cost_first":
        return units.sort_values("COST_1", ascending=True, kind="stable")
    if method == "largest_first":
        return units.sort_values("Pmax", ascending=False, kind="stable")
    if method == "smallest_first":
        return units.sort_values("Pmax", ascending=True, kind="stable")
    return units.iloc[rng.permutation(len(units))]


def match_gas(fleet, targets, method="oldest_first", seed=0, tolerance=0.01, pools=None):
    """Return the kept and duplicated gas units, and a report with one row per pool.

    targets maps each pool to its target gas capacity (MW); pools maps a pool to its NYISO zones (default POOLS,
    GenX's NY zones). Units are retired and duplicated within a pool, whichever of its zones they are in.
    """
    pools = POOLS if pools is None else pools
    rng = np.random.default_rng(seed)
    gas = fleet[fleet.FuelType == "Natural Gas"].copy()
    missing = set(gas.zone) - {z for zs in pools.values() for z in zs}
    assert not missing, f"gas units in zones outside every pool: {sorted(missing)}"
    assert set(targets) <= set(pools), f"targets for unknown pools: {sorted(set(targets) - set(pools))}"
    kept, report = [], []
    for pool in sorted(pools):
        zones = pools[pool]
        units = gas[gas.zone.isin(zones)]
        existing, target = units.Pmax.sum(), targets.get(pool, 0.0)
        diff = target - existing
        retired, dups = [], []
        if diff < -tolerance:
            done = 0.0
            for name, row in _order(units, method, rng).set_index("Name").iterrows():
                if done >= -diff:
                    break
                retired.append(name)
                done += row.Pmax
        elif diff > tolerance and len(units):
            added, count = 0.0, {}
            while added < diff:
                row = units.iloc[rng.integers(len(units))].copy()
                count[row.Name] = count.get(row.Name, 0) + 1
                row["Name"] = f"{row.Name}_DUP_{count[row.Name]}"
                dups.append(row)
                added += row.Pmax
        keep = units[~units.Name.isin(retired)]
        if dups:
            keep = pd.concat([keep, pd.DataFrame(dups)], ignore_index=True)
        kept.append(keep)
        by_zone = keep.groupby("zone").Pmax.sum()
        report.append(dict(pool=pool, existing_mw=existing, target_mw=target, kept_mw=keep.Pmax.sum(),
                           error_mw=keep.Pmax.sum() - target, units_existing=len(units), units_retired=len(retired),
                           units_duplicated=len(dups), no_units_to_duplicate=bool(diff > tolerance and not len(units)),
                           kept_mw_by_zone="; ".join(f"{z} {by_zone.get(z, 0.0):.0f}" for z in zones)))
    return pd.concat(kept, ignore_index=True), pd.DataFrame(report)


def build(genx, out, scale=1.0, method="oldest_first", seed=0, fleet_path=None, fuel_prices=None, pre_retire=None,
          split_combined=False, case_id=None, iteration=None, mga=None):
    fleet = add_in_service(read_fleet(fleet_path, fuel_prices))
    if pre_retire:
        gone = set(pd.read_csv(pre_retire).PTID)
        fleet = fleet[~fleet.PTID.isin(gone)]
    targets = genx_gas_targets(genx, scale, case_id, iteration, mga)
    pools = None
    if split_combined:
        targets = split_combined_zones(targets, fleet)
        pools = {z: [z] for z in targets}
    kept, report = match_gas(fleet, targets, method, seed, pools=pools)
    gas = fleet[fleet.FuelType == "Natural Gas"]
    retired = gas[~gas.Name.isin(kept.Name)][["Name", "PTID", "zone", "bus_id", "Pmax", "heat_rate", "in_service",
                                              "COST_1"]]
    kept = kept[SIENNA_COLUMNS]
    out = Path(out)
    out.parent.mkdir(parents=True, exist_ok=True)
    kept.to_csv(out, index=False)
    report.to_csv(out.with_name(out.stem + "_matching.csv"), index=False, float_format="%.1f")
    retired.sort_values(["zone", "in_service"], na_position="first").to_csv(
        out.with_name(out.stem + "_retired.csv"), index=False, date_format="%Y-%m-%d", float_format="%.2f")
    other = fleet[fleet.FuelType != "Natural Gas"]
    print(f"wrote {out}: {len(kept)} gas units, {kept.Pmax.sum():.0f} MW (GenX target x {scale:g}: "
          f"{sum(targets.values()):.0f} MW); retired {len(retired)} gas units ({retired.Pmax.sum():.0f} MW, "
          f"{method}) and all {len(other)} oil/kerosene/coal units ({other.Pmax.sum():.0f} MW)")
    print(report.round(1).to_string(index=False))
    return kept, report, retired


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--genx", required=True,
                    help="GenX case directory (results/capacity.csv) or an MGA combined capacity table")
    ap.add_argument("--case-id", help="MGA table: the solution's case id")
    ap.add_argument("--iter", type=int, dest="iteration", help="MGA table: the solution's Iter")
    ap.add_argument("--mga", help="MGA table: Min, Max or Results")
    ap.add_argument("--out", required=True,
                    help="thermal_config.csv to write, e.g. <sienna_ny>/runs/<run>/config/gen/thermal_config.csv")
    ap.add_argument("--scale", type=float, default=1.0, help="multiply GenX's gas capacity (default 1)")
    ap.add_argument("--method", choices=METHODS, default="oldest_first",
                    help="retirement order (default oldest_first, by Gold Book in-service date)")
    ap.add_argument("--split-combined", action="store_true",
                    help="split the C&E and G-I targets by existing gas capacity and match each NYISO zone on its "
                         "own, as acorn-julia does, instead of matching each combined zone as one pool")
    ap.add_argument("--seed", type=int, default=0, help="random seed for duplication and --method random")
    ap.add_argument("--fleet", help="existing fleet (default: the package's data/existing_thermal_fleet.csv)")
    ap.add_argument("--fuel-prices", help="sienna_ny's weekly fuel prices (time_series/fuelPriceWeekly_2023.csv), for "
                                          "COST_1 in $/MWh")
    ap.add_argument("--pre-retire", help="CSV of PTIDs to retire first, e.g. the package's "
                                         "data/retired_generators_2025.csv (not done in acorn-julia)")
    a = ap.parse_args(argv)
    build(a.genx, a.out, a.scale, a.method, a.seed, a.fleet, a.fuel_prices, a.pre_retire, a.split_combined,
          a.case_id, a.iteration, a.mga)


if __name__ == "__main__":
    main()
