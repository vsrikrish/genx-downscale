"""The New York buses of a sienna_ny run, and the ways capacity is spread over them.

Every site is a bus: a unit's coordinates are its bus's coordinates. Within a pool, capacity is split across the
pool's buses (and so across its NYISO zones) by one of three rules: in proportion to weights (baseline load, or the
same resource's capacity at each bus in a reference run), evenly, or to the bus nearest a point.
"""
from pathlib import Path

import numpy as np
import pandas as pd

from .zones import NYISO_ZONES, pool_of

EARTH_RADIUS_KM = 6371.0


def read(run_dir):
    """NY buses of a run: bus_id, name, zone, pool, latitude, longitude and load (the bus's baseline load_MW in
    config/load/load_baseline_config.csv, 0 for a bus with no load)."""
    run_dir = Path(run_dir)
    b = pd.read_csv(run_dir / "config" / "grid" / "bus_config.csv")
    b["zone"] = b.zone.astype(str).str.strip()
    b = b[b.zone.isin(NYISO_ZONES)]
    load = pd.read_csv(run_dir / "config" / "load" / "load_baseline_config.csv").groupby("bus_id").load_MW.sum()
    out = pd.DataFrame(dict(bus_id=b.busIdx.astype(int).to_numpy(), name=b["name"].astype(str).str.strip().to_numpy(),
                            zone=b.zone.to_numpy(), latitude=b.ycoord.astype(float).to_numpy(),
                            longitude=b.xcoord.astype(float).to_numpy()))
    out["pool"] = out.zone.map(pool_of)
    out["load"] = out.bus_id.map(load).fillna(0.0).astype(float)
    return out


def in_pool(buses, pool):
    b = buses[buses.pool == pool]
    if b.empty:
        raise ValueError(f"the run has no bus in pool {pool}")
    return b


def spread(total, buses, weights=None):
    """Split total over buses in proportion to weights (evenly if weights is None or sums to 0).

    Returns a Series indexed by bus_id; buses with zero weight get 0.
    """
    w = np.ones(len(buses)) if weights is None else np.asarray(weights, dtype=float)
    if w.sum() <= 0:
        w = np.ones(len(buses))
    return pd.Series(total * w / w.sum(), index=buses.bus_id.to_numpy())


def by_load(total, buses):
    """Split total over buses in proportion to their baseline load (evenly if none of them has load)."""
    return spread(total, buses, buses.load.to_numpy())


def by_reference(total, buses, reference_mw):
    """Split total in proportion to a reference capacity per bus (a Series bus_id -> MW), evenly if it has none."""
    return spread(total, buses, buses.bus_id.map(reference_mw).fillna(0.0).to_numpy())


def haversine_km(lat1, lon1, lat2, lon2):
    p1, p2 = np.radians(lat1), np.radians(lat2)
    dp, dl = p2 - p1, np.radians(np.asarray(lon2) - np.asarray(lon1))
    a = np.sin(dp / 2) ** 2 + np.cos(p1) * np.cos(p2) * np.sin(dl / 2) ** 2
    return 2 * EARTH_RADIUS_KM * np.arcsin(np.sqrt(a))


def nearest(latitude, longitude, buses):
    """bus_id of the bus nearest each point, by great-circle distance, and the distance (km)."""
    lat = np.asarray(latitude, dtype=float)[:, None]
    lon = np.asarray(longitude, dtype=float)[:, None]
    d = haversine_km(lat, lon, buses.latitude.to_numpy()[None, :], buses.longitude.to_numpy()[None, :])
    i = d.argmin(axis=1)
    return buses.bus_id.to_numpy()[i], d[np.arange(len(i)), i]
