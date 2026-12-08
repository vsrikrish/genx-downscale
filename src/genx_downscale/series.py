"""Stand-in hourly series for a run written by build.py, until the weather repository computes them from weather.

sienna_ny looks up each wind, solar and hydro unit's capacity-factor series by Name in wind_<year>.csv,
solar_<year>.csv and hydro_<year>.csv of its TIMESERIES_DIR. New units from build.py have names those files lack. For
each wind and solar unit in sites.csv, this module copies the series of the reference-run unit of the same kind
(wind_config, solar_upv_config or solar_dpv_config) that is nearest by great-circle distance, choosing among
reference units in the same pool when the pool has any. The copied series is for the reference unit's site, not the
new one; it only lets a run go ahead. Hydro units keep the reference run's names, so hydro_<year>.csv is linked as it
is.

Writes <out-dir>/wind_<year>.csv and solar_<year>.csv with one column per unit of the new run, links every other
file of --timeseries into <out-dir>, and writes <out-dir>/borrowed_series.csv (unit, the reference unit whose series
it copies, distance in km).

Example:
  python -m genx_downscale.series --run <sienna_ny>/runs/genx_lc --reference <sienna_ny>/runs/test_run \\
      --timeseries <sienna_ny>/time_series/historical --year 1983 --out-dir <sienna_ny>/runs/genx_lc/time_series
"""
import argparse
import os
from pathlib import Path

import numpy as np
import pandas as pd

from . import buses as B
from .zones import pool_of

FILES = {"wind_config.csv": "wind", "solar_upv_config.csv": "solar", "solar_dpv_config.csv": "solar"}


def borrow(run, reference, timeseries, years, out_dir):
    run, reference, timeseries, out_dir = Path(run), Path(reference), Path(timeseries), Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    sites = pd.read_csv(run / "config" / "gen" / "sites.csv")
    years = [int(y) for y in years]
    written = {f"{kind}_{y}.csv" for kind in set(FILES.values()) for y in years}
    for f in timeseries.iterdir():
        target = out_dir / f.name
        if f.name not in written and not f.name.startswith(".") and not target.exists():
            os.symlink(f.resolve(), target)
    mapping = []
    for config, kind in FILES.items():
        ref = pd.read_csv(reference / "config" / "gen" / config)
        ref["pool"] = ref.zone.astype(str).map(pool_of)
        units = sites[sites.config == config]
        for u in units.itertuples():
            cand = ref[ref.pool == u.pool]
            if cand.empty:
                cand = ref
            d = B.haversine_km(u.latitude, u.longitude, cand.latitude.to_numpy(), cand.longitude.to_numpy())
            i = int(np.argmin(d))
            mapping.append(dict(Name=u.Name, file=kind, config=config, borrowed=cand.Name.iloc[i], km=d[i]))
    mapping = pd.DataFrame(mapping)
    for y in years:
        for kind in sorted(set(FILES.values())):
            src = pd.read_csv(timeseries / f"{kind}_{y}.csv", index_col=0)
            m = mapping[mapping.file == kind]
            missing = sorted(set(m.borrowed) - set(src.columns))
            if missing:
                raise ValueError(f"{kind}_{y}.csv has no series for reference units {missing[:5]}")
            out = pd.DataFrame({r.Name: src[r.borrowed].to_numpy() for r in m.itertuples()}, index=src.index)
            out.to_csv(out_dir / f"{kind}_{y}.csv")
    mapping.to_csv(out_dir / "borrowed_series.csv", index=False, float_format="%.1f")
    print(f"wrote stand-in wind and solar series for {len(mapping)} units in {out_dir} "
          f"(median distance to the borrowed site {mapping.km.median():.0f} km, max {mapping.km.max():.0f} km)")
    return mapping


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--run", required=True, help="run directory written by genx_downscale.build")
    ap.add_argument("--reference", required=True, help="reference run whose units have series (e.g. runs/test_run)")
    ap.add_argument("--timeseries", required=True, help="the reference run's series (time_series/<climate>)")
    ap.add_argument("--year", required=True, nargs="+", help="years of the series")
    ap.add_argument("--out-dir", required=True, help="TIMESERIES_DIR for the new run")
    a = ap.parse_args(argv)
    borrow(a.run, a.reference, a.timeseries, a.year, a.out_dir)


if __name__ == "__main__":
    main()
