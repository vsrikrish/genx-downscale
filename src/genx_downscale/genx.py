"""Read GenX capacity results for New York into one table, with each resource assigned to a class.

Two layouts are read:
  - a GenX case directory, whose results/capacity.csv holds one solution (e.g. the least-cost run);
  - the combined table of an MGA (modeling to generate alternatives) study (combined_capacity_multIter_<p>.csv, or
    acorn-julia's Combined_Capacity workbooks, which need openpyxl), which stacks many solutions identified by the
    columns "case id", Iter and MGA. One solution has to be chosen with case_id, or with iteration and mga.

GenX names a New York resource NY_Z_<zone>_<technology>, e.g. NY_Z_C&E_utilitypv_class1_moderate_3_m_primefarmland_1.
Each technology is assigned a class by the first pattern in CLASSES that matches its whole name. acorn-julia's
resource_mapping matches substrings and puts anything it does not recognize in "other": hydrogen, rooftop PV and three
of GenX's five flexible-demand technologies. Here every class is named, and a technology no pattern matches is an
error, so a new GenX resource can't drop out of the downscaling unnoticed.
"""
import re
from pathlib import Path

import pandas as pd

from .zones import GENX_ZONES

# (pattern for the whole technology name, class). Patterns are tried in order.
CLASSES = [
    (r"battery(_8hour)?_moderate_\d+", "battery"),
    (r"biomass_\d+", "biomass"),
    (r"(conventional|small)_hydroelectric_\d+", "hydro"),
    (r"hydroelectric_pumped_storage_\d+", "pumped_hydro"),
    (r"hydrogen_.+", "hydrogen"),
    # existing units (natural_gas_*) and new builds (naturalgas_*), including GenX's 95% CCS combined cycle
    (r"natural_gas_(fired_combined_cycle|fired_combustion_turbine|steam_turbine)_\d+|naturalgas_.+", "natural_gas"),
    (r"nuclear(_nuclear_moderate)?_\d+", "nuclear"),
    (r"onshore_wind_turbine_\d+", "onshore_wind_existing"),
    (r"landbasedwind_.+", "onshore_wind_new"),
    (r"offshorewind_.+", "offshore_wind"),
    (r"solar_photovoltaic_\d+", "solar_existing"),
    (r"utilitypv_.+", "solar_new"),
    (r"(res|comm)pv_.+", "rooftop_pv"),
    (r"distributed_generation_\d+", "distributed_generation"),
    # space heating and cooling, water heating and light-duty transport demand that GenX can shift in time
    (r"(res|comm)_(space_heat_cool|water_heat)_\d+|trans_light_duty_\d+", "flexible_demand"),
]
CAPACITY_COLUMNS = ["EndCap", "EndEnergyCap", "EndChargeCap", "StartCap", "NewCap", "RetCap"]
SOLUTION_COLUMNS = ["case id", "Iter", "MGA"]


def classify(technology):
    """The class of a GenX technology name (the part of a resource name after NY_Z_<zone>_)."""
    for pattern, cls in CLASSES:
        if re.fullmatch(pattern, technology):
            return cls
    raise ValueError(f"GenX technology {technology!r} matches no class in genx_downscale.genx.CLASSES")


def _read_table(path):
    path = Path(path)
    if path.is_dir():
        path = path / "results" / "capacity.csv"
    if path.suffix in (".xlsx", ".xls"):
        return pd.read_excel(path)
    return pd.read_csv(path, low_memory=False)


def select_solution(table, case_id=None, iteration=None, mga=None):
    """The rows of one solution in an MGA combined table (a table without "case id" is returned as it is)."""
    if not set(SOLUTION_COLUMNS) <= set(table.columns):
        if case_id is not None or iteration is not None or mga is not None:
            raise ValueError("case_id, iteration and mga apply only to a combined MGA table")
        return table
    keep = pd.Series(True, index=table.index)
    if case_id is not None:
        keep &= table["case id"].astype(str) == str(case_id)
    if iteration is not None:
        keep &= table.Iter.astype(int) == int(iteration)
    if mga is not None:
        keep &= table.MGA.astype(str) == str(mga)
    chosen = table[keep]
    solutions = chosen[SOLUTION_COLUMNS].drop_duplicates()
    if len(solutions) != 1:
        listed = table[SOLUTION_COLUMNS].drop_duplicates().astype(str).agg(" / ".join, axis=1).tolist()
        raise ValueError(f"the selection matches {len(solutions)} solutions; choose one of (case id / Iter / MGA): "
                         f"{listed[:12]}{' ...' if len(listed) > 12 else ''}")
    return chosen


def read_capacity(path, case_id=None, iteration=None, mga=None):
    """New York capacity of one GenX solution: one row per resource.

    Columns: resource (GenX name), genx_zone (A, B, C&E, D, F, G-I, J, K), technology, cls, and the capacity columns
    present in the table (EndCap, EndEnergyCap, EndChargeCap, ... in MW or MWh).
    """
    t = select_solution(_read_table(path), case_id, iteration, mga)
    t = t[t.Resource.astype(str).str.startswith("NY_Z_")].copy()
    parts = t.Resource.str.split("_", n=3)
    t["genx_zone"] = parts.str[2]
    t["technology"] = parts.str[3]
    zone_number = pd.to_numeric(t.Zone, errors="coerce").astype("Int64")
    named = zone_number.map(GENX_ZONES)
    bad = t[named != t.genx_zone]
    if len(bad):
        raise ValueError(f"resource names disagree with the Zone column: {bad.Resource.head().tolist()}")
    t["cls"] = t.technology.map(classify)
    cols = ["Resource", "genx_zone", "technology", "cls"] + [c for c in CAPACITY_COLUMNS if c in t.columns]
    return t[cols].rename(columns={"Resource": "resource"}).reset_index(drop=True)


def capacity_by_zone(capacity, cls, column="EndCap"):
    """Total capacity of one class in each GenX zone (every zone listed, 0 where GenX has none)."""
    tot = capacity[capacity.cls == cls].groupby("genx_zone")[column].sum()
    return {z: float(tot.get(z, 0.0)) for z in GENX_ZONES.values()}
