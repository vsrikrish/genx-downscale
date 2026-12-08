"""Hourly import and export caps for sienna_ny's interconnect Sources, from GenX's least-cost external flows.

GenX solves 30 representative days. For each day of a sienna_ny weather year this script picks the GenX day whose
normalised New York net-load profile is closest among those within +-45 calendar days (--window-days), and gives each
Source GenX's flow on its mapped lines in that hour:
    import cap = min(static import, max(f, 0)),  export cap = min(static export, max(-f, 0)),
where f is the mapped GenX flow into New York (MW). The map is data/genx_tie_map.csv (one row per
Source: GenX lines whose flows are summed, and this Source's share of the sum). --fixed-cap SOURCE=MW gives a Source
one cap in every hour instead, for sensitivity runs (GenX has no line for PJM_HTP_VFT, so its cap is otherwise 0).

Load used for matching. GenX's Demand_data is New York net load (distributed PV is netted out). The sienna_ny load is
built as FULL_SIMULATION.jl builds it: sum over components of scaling x zone series (participation factors sum to 1
in each zone), minus distributed PV and small hydro. Each is divided by a reference peak: GenX by its own annual peak,
sienna_ny by --norm-peak (use the median annual net-load peak of the historical years, the same constant for every
climate, so that a warmer year's days match GenX's higher-load days).

Time zones. GenX hours are local standard time (its NY demand bottoms out at hour 4); sienna_ny's are UTC. sienna_ny
is shifted by --genx-utc-offset (default -5) before matching, and the caps shifted back. The script prints the hour of
minimum mean load in both, after the shift, as a check.

Writes to --out-dir, for year label Y:
  tie_limits_Y.csv        datetime (sienna_ny 2019 calendar, UTC), then <Source>_import and <Source>_export in MW;
  genx_day_map_Y.csv      local date -> GenX representative day, its calendar date, days apart, profile distance;
  tie_limits_Y_summary.csv per Source: static caps, mean and max caps, hours with a zero cap.

Example:
  python -m genx_downscale.ties --genx <GenX case dir> --run <sienna_ny>/runs/test_run \\
      --timeseries <sienna_ny>/time_series/historical --year 1983 --norm-peak 31500 \\
      --out-dir <sienna_ny>/time_series/historical
"""
import argparse
from pathlib import Path

import numpy as np
import pandas as pd

from . import sienna

NY_GENX_ZONES = list(range(2, 10))                 # z2..z9 in the least-cost run's Network.csv
SEASON = {12: "DJF", 1: "DJF", 2: "DJF", 3: "MAM", 4: "MAM", 5: "MAM",
          6: "JJA", 7: "JJA", 8: "JJA", 9: "SON", 10: "SON", 11: "SON"}
DEFAULT_MAP = Path(__file__).parent / "data" / "genx_tie_map.csv"


# ------------------------------------------------------------------------------------------------ GenX side


def _wide(path):
    raw = pd.read_csv(path, header=None, low_memory=False)
    return raw, raw[raw[0].astype(str).str.match(r"^t\d+$")].iloc[:, 1:].astype(float).to_numpy()


def genx_days(genx_dir):
    """GenX representative days: NY net load (rep, 24) and the flow into NY on each external line (rep, 24, line).

    Returns dict(load, flows (DataFrame of t x line, MW into NY), dates, peak, lines).
    """
    g = Path(genx_dir)
    net = pd.read_csv(g / "system" / "Network.csv")
    zones = [f"z{z}" for z in range(1, len([c for c in net.columns if c[1:].isdigit() and c[0] == "z"]) + 1)]
    A = net[zones].to_numpy()
    ny = A[:, [z - 1 for z in NY_GENX_ZONES]].sum(axis=1)         # +1 NY origin, -1 NY destination, 0 otherwise
    inside = np.abs(A[:, [z - 1 for z in NY_GENX_ZONES]]).sum(axis=1) == 2
    external = (ny != 0) & ~inside
    names = net.transmission_path_name.astype(str).to_numpy()
    for name, s in zip(names[external], ny[external]):             # orientation check against the path name
        origin_ny = name.split("_to_")[0].startswith("NY_Z_")
        assert origin_ny == (s > 0), f"{name}: incidence {s:+.0f} does not match the path name"

    F = pd.read_csv(g / "results" / "flow.csv", low_memory=False)
    F = F[F.Line.astype(str).str.match(r"^t\d+$")].iloc[:, 1:].astype(float).to_numpy()
    flows = pd.DataFrame(F[:, external] * -ny[external], columns=names[external])   # > 0 into NY

    rb, B = _wide(g / "results" / "power_balance.csv")
    comp, bz = rb.iloc[0, 1:].to_numpy(), rb.iloc[1, 1:].astype(float).to_numpy()
    demand = -B[:, (comp == "Demand") & np.isin(bz, NY_GENX_ZONES)].sum(axis=1)
    nrep = len(demand) // 24
    assert nrep * 24 == len(demand) == len(flows)

    d = pd.read_csv(g / "system" / "Demand_data.csv")
    year_load = d[[f"Demand_MW_z{z}" for z in NY_GENX_ZONES]].sum(axis=1).to_numpy()
    days = year_load.reshape(-1, 24)
    cal = pd.date_range("2001-01-01", periods=len(days), freq="D")      # a 365-day year; only month and day used
    dates = []
    for r in range(nrep):
        err = np.abs(days - demand[24 * r:24 * r + 24]).max(axis=1)
        if err.min() > 1.0:
            raise ValueError(f"GenX representative day {r + 1} matches no calendar day of Demand_data (off by "
                             f"{err.min():.1f} MW)")
        dates.append(cal[err.argmin()])
    return dict(load=demand.reshape(nrep, 24), flows=flows, dates=pd.DatetimeIndex(dates), peak=year_load.max(),
                lines=list(names[external]))


# -------------------------------------------------------------------------------------------------- matching


def match_days(local_load, norm_peak, gx, window=45):
    """For each local day of a sienna_ny year, the nearest GenX representative day within +-window calendar days.

    The window widens by 15 days at a time if no GenX day falls inside it. Distance is the RMS difference of the
    normalised 24-hour profiles.
    """
    days = local_load.reshape(-1, 24) / norm_peak
    gdays = gx["load"] / gx["peak"]
    gdoy = np.asarray(gx["dates"].day_of_year) - 1
    cal = pd.date_range("2019-01-01", periods=len(days), freq="D")
    rows = []
    for i, day in enumerate(days):
        gap = np.abs(gdoy - i)
        gap = np.minimum(gap, 365 - gap)
        w = window
        while not (gap <= w).any():
            w += 15
        cand = np.flatnonzero(gap <= w)
        dist = np.sqrt(((gdays[cand] - day) ** 2).mean(axis=1))
        r = cand[dist.argmin()]
        rows.append(dict(local_date=cal[i].strftime("%m-%d"), season=SEASON[cal[i].month], genx_rep=r + 1,
                         genx_date=gx["dates"][r].strftime("%m-%d"), days_apart=int(gap[r]),
                         rms_distance=dist.min(), peak_norm=day.max(), genx_peak_norm=gdays[r].max()))
    return pd.DataFrame(rows)


def tie_caps(gx, day_map, sources, tie_map, fixed=None):
    """Hourly import and export caps (MW, local hours) for each Source.

    fixed maps a Source name to a cap in MW that replaces GenX's flows in every hour, for imports and exports alike,
    each still capped at the Source's static limit (for a sensitivity, such as a tie GenX does not model).
    """
    fixed = fixed or {}
    unknown = set(fixed) - set(sources.source)
    if unknown:
        raise ValueError(f"fixed caps for Sources the run does not have: {sorted(unknown)}")
    rep = day_map.genx_rep.to_numpy() - 1
    hours = (rep[:, None] * 24 + np.arange(24)[None, :]).ravel()
    flows = gx["flows"].iloc[hours].reset_index(drop=True)
    missing = set(sources.source) - set(tie_map.source)
    if missing:
        raise ValueError(f"Sources with no row in the tie map: {sorted(missing)}")
    out = {}
    for s in sources.itertuples(index=False):
        if s.source in fixed:
            out[f"{s.source}_import"] = np.full(len(flows), min(fixed[s.source], s.import_mw))
            out[f"{s.source}_export"] = np.full(len(flows), min(fixed[s.source], s.export_mw))
            continue
        row = tie_map.set_index("source").loc[s.source]
        lines = [x for x in str(row.genx_lines).split(";") if x and x != "nan"]
        unknown = set(lines) - set(gx["lines"])
        if unknown:
            raise ValueError(f"{s.source}: GenX lines not in Network.csv: {sorted(unknown)}")
        f = float(row.share) * (flows[lines].sum(axis=1).to_numpy() if lines else np.zeros(len(flows)))
        out[f"{s.source}_import"] = np.minimum(np.maximum(f, 0.0), s.import_mw)
        out[f"{s.source}_export"] = np.minimum(np.maximum(-f, 0.0), s.export_mw)
    return pd.DataFrame(out)


def min_hour(x):
    return int(np.asarray(x).reshape(-1, 24).mean(axis=0).argmin())


def build(genx_dir, run_dir, ts_dir, year, out_dir, label=None, norm_peak=None, offset=-5, tie_map_path=None,
          window=45, fixed=None):
    label = label or year
    gx = genx_days(genx_dir)
    utc = sienna.net_load(run_dir, ts_dir, year)
    local = np.roll(utc, offset)                  # local[j] = utc[j - offset]; the year wraps at the ends
    if norm_peak is None:
        norm_peak = utc.max()
        print(f"  no --norm-peak: normalising by this year's own peak ({norm_peak:.0f} MW)")
    day_map = match_days(local, norm_peak, gx, window)
    sources = sienna.sources(Path(run_dir) / "config" / "grid")
    tie_map = pd.read_csv(tie_map_path or DEFAULT_MAP)
    caps_local = tie_caps(gx, day_map, sources, tie_map, fixed)
    for name, mw in (fixed or {}).items():
        print(f"  {name}: fixed cap {mw:.0f} MW in every hour, in place of GenX's flows")
    caps = pd.DataFrame(np.roll(caps_local.to_numpy(), -offset, axis=0), columns=caps_local.columns)
    caps.index = pd.date_range("2019-01-01", "2019-12-31 23:00", freq="h", name="datetime")

    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    caps.to_csv(out_dir / f"tie_limits_{label}.csv", float_format="%.2f")
    day_map.to_csv(out_dir / f"genx_day_map_{label}.csv", index=False, float_format="%.4f")
    summ = sources.set_index("source")[["area", "bus", "zone", "import_mw", "export_mw"]].copy()
    for d in ("import", "export"):
        c = caps[[f"{s}_{d}" for s in summ.index]]
        c.columns = summ.index
        summ[f"{d}_cap_mean"] = c.mean()
        summ[f"{d}_cap_max"] = c.max()
        summ[f"hours_{d}_cap_0"] = (c <= 0).sum()
    summ.to_csv(out_dir / f"tie_limits_{label}_summary.csv", float_format="%.1f")

    print(f"wrote {out_dir}/tie_limits_{label}.csv: {len(sources)} Sources; GenX days used "
          f"{day_map.genx_rep.nunique()} of {len(gx['load'])}")
    print(f"  hour of lowest mean load: GenX {min_hour(gx['load'])}, sienna_ny shifted {min_hour(local)} "
          f"(UTC {min_hour(utc)}); these should agree within an hour or so")
    imp = caps[[c for c in caps if c.endswith("_import")]].sum(axis=1)
    exp_ = caps[[c for c in caps if c.endswith("_export")]].sum(axis=1)
    print(f"  total import cap: mean {imp.mean():.0f} MW, max {imp.max():.0f}; export cap: mean {exp_.mean():.0f}, "
          f"max {exp_.max():.0f}; static import total {sources.import_mw.sum():.0f}")
    return caps, day_map, summ


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--genx", required=True, help="GenX case with results/ and system/ (least-cost run)")
    ap.add_argument("--run", required=True, help="sienna_ny run directory (simulation.json, config/)")
    ap.add_argument("--timeseries", required=True, help="time_series/<climate> directory")
    ap.add_argument("--year", required=True, type=int, help="year of the sienna_ny series")
    ap.add_argument("--out-dir", required=True)
    ap.add_argument("--label", help="year label in output names (default --year)")
    ap.add_argument("--norm-peak", type=float, help="reference NY net-load peak, MW (median historical annual peak)")
    ap.add_argument("--genx-utc-offset", type=int, default=-5, help="GenX local time minus UTC, hours (default -5)")
    ap.add_argument("--tie-map", help="tie map CSV (default data/genx_tie_map.csv)")
    ap.add_argument("--window-days", type=int, default=45, help="match GenX days within this many days (default 45)")
    ap.add_argument("--fixed-cap", action="append", default=[], metavar="SOURCE=MW",
                    help="a cap in MW for one Source in every hour, both directions, in place of GenX's flows, e.g. "
                         "Source_PJM_HTP_VFT_81=975 (repeatable)")
    a = ap.parse_args(argv)
    fixed = {k: float(v) for k, v in (x.split("=") for x in a.fixed_cap)}
    build(a.genx, a.run, a.timeseries, a.year, a.out_dir, a.label, a.norm_peak, a.genx_utc_offset, a.tie_map,
          a.window_days, fixed)


if __name__ == "__main__":
    main()
