"""Candidate project areas (CPAs) of new utility solar and onshore wind, from GenX's downscaling output.

GenX builds new solar and wind in clusters (e.g. NY_Z_A_utilitypv_class1_moderate_2). Its downscaling table lists the
CPAs that make up each cluster's build, one row each, with the CPA's coordinates, its state and its capacity (cpa_mw);
the cluster's total (EndCap) is repeated on every row. The table comes in two layouts: an MGA study's
CPA_downscaled_capacity_<p>.csv and acorn-julia's Selected_CPA_*.csv. Both stack several solutions under an `iter`
column whose meaning is not documented, so the iter is chosen by matching every cluster's EndCap to the GenX solution
being downscaled.

CPAs outside New York are dropped, as acorn-julia does, and the remaining CPAs of each cluster are scaled so that
they sum to its EndCap; a cluster with none left in New York is reported and left to the caller.
"""
from pathlib import Path

import pandas as pd

from .genx import classify

MATCH_MW = 0.01


def _read(path):
    path = Path(path)
    return pd.read_excel(path) if path.suffix in (".xlsx", ".xls") else pd.read_csv(path, low_memory=False)


def select_iter(table, capacity):
    """The iter whose clusters' EndCap all match capacity (genx.read_capacity of one solution)."""
    cap = capacity.set_index("resource").EndCap
    first = table.drop_duplicates(["iter", "Resource"])
    matches = []
    for it, g in first.groupby("iter"):
        g = g[g.Resource.isin(cap.index)]
        if len(g) and float((g.set_index("Resource").EndCap - cap.reindex(g.Resource)).abs().max()) < MATCH_MW:
            matches.append(it)
    if not matches:
        raise ValueError("no iter of the CPA table matches the GenX solution's cluster capacities")
    if len(matches) > 1:
        print(f"  CPA iters {matches} all match the GenX solution; using iter {matches[0]}")
    return matches[0]


def read(path, capacity):
    """CPAs in New York for one GenX solution, with mw = the CPA's share of its cluster's EndCap.

    Returns (cpas, iter, dropped): cpas has resource, genx_zone, cls, CPA_ID, latitude, longitude, mw; dropped lists
    the clusters (with EndCap) that have no CPA in New York.
    """
    t = _read(path)
    t = t[t.Resource.astype(str).str.startswith("NY_Z_")].copy()
    it = select_iter(t, capacity)
    t = t[t["iter"] == it]
    clusters = t.drop_duplicates("Resource").set_index("Resource").EndCap
    ny = t[t.state.astype(str) == "New York"].copy()
    total = ny.groupby("Resource").cpa_mw.transform("sum")
    ny = ny[total > 0]
    ny["mw"] = ny.EndCap * ny.cpa_mw / total[total > 0]
    parts = ny.Resource.str.split("_", n=3)
    ny["genx_zone"], technology = parts.str[2], parts.str[3]
    ny["cls"] = technology.map(classify)
    dropped = clusters[~clusters.index.isin(ny.Resource) & (clusters > 0)]
    cpas = ny.rename(columns={"Resource": "resource"})[["resource", "genx_zone", "cls", "CPA_ID", "latitude",
                                                         "longitude", "mw"]].reset_index(drop=True)
    return cpas, it, dropped
