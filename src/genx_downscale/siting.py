"""Place one GenX solution's New York capacity, other than gas (gas.py), at the buses of a sienna_ny run.

Rules (2026-12-07 and 2026-12-08; docs/design.md separates Vivek Srikrishnan's decisions from the rules added while
implementing them):

- Every unit sits at a bus of the reference run (the sienna_ny run a new run starts from, such as test_run) and takes
  the bus's coordinates. The exception is new wind and solar placed from GenX's candidate project areas (CPAs): each
  such unit's coordinates, for the weather series, are the capacity-weighted centroid of its cluster's CPAs assigned
  to that bus.
- Within a GenX pool, the split across NYISO zones matters more than the choice of bus, because the interface limits
  between zones are the main binding constraints. Storage and distributed solar (distributed_generation and rooftop
  PV) are split across the pool's zones in proportion to the zones' baseline load, and placed at each zone's bus with
  the largest baseline load.
- New utility solar and onshore wind with CPA output: CPAs in other states are dropped, each cluster's CPAs in New
  York are scaled to sum to its EndCap (cpa.py), so the cluster's capacity stays in New York, and each CPA goes to
  the nearest bus of its pool by great-circle distance.
- Other wind and utility solar is spread over the pool's buses in proportion to the reference run's capacity of the
  same kind at each bus (wind_config.csv or solar_upv_config.csv), or evenly if the reference run has none of that
  kind in the pool: existing wind and solar, offshore wind (GenX's CPA table has no offshore clusters), clusters with
  no CPA in New York, and every new cluster when no CPA table is given.
- Hydrogen: GenX's retrofits of gas plants go to the buses of the gas units that gas.py retires in the same pool, in
  proportion to their retired capacity. New hydrogen, and retrofits in a pool where no gas retires, go to the buses
  of gas units sampled at random (with a seed) from the existing fleet: units of the hydrogen technology's type
  (combined cycle, or combustion turbines and jet engines) in the pool, else any gas units in the pool. If the pool
  has no gas units, the capacity is split by zone load, as storage is. Every hydrogen unit has the heat rate
  HYDROGEN_HEAT_RATE, unless heat_rate="plant" (build's --hydrogen-heat-rate plant). Then each unit takes the
  capacity-weighted heat rate of the gas units at its bus, or, in a pool with no gas units, of the units sampled
  elsewhere in New York.
- Pumped hydro goes to the existing plants' buses (PUMPED_HYDRO_BUS); GenX pumped hydro in another pool is an error.
- Existing nuclear: the existing units (data/existing_nuclear.csv) are retired oldest first, by Gold Book in-service
  date, until the retired capacity reaches the amount by which the pool's units exceed GenX's existing nuclear there,
  as gas.py retires gas units. Where GenX has more existing nuclear than the units, none are added; capacity_check()
  reports the difference. New nuclear is one unit per pool, with Pmin = NEW_NUCLEAR_PMIN x Pmax, at a bus given by
  the caller, else at the bus of the pool's oldest kept nuclear unit, else at the pool's bus with the largest
  baseline load.
- Hydro: the reference run's plants in each pool are scaled to GenX's hydro capacity there (conventional and small
  hydro together); GenX hydro in a pool with no reference plant is an error.
- Biomass and flexible demand are not written: sienna_ny models neither. Biomass is left out because it is small;
  flexible demand awaits a plan (docs/design.md). capacity_check() reports both.
"""
from pathlib import Path

import numpy as np
import pandas as pd

from . import buses as B
from .zones import pool_of

DATA = Path(__file__).parent / "data"
MIN_MW = 0.01
PUMPED_HYDRO_BUS = {"A": 54, "F": 40}    # NIAGARA W (Lewiston) and NEW SEATHED (Blenheim-Gilboa), as in test_run
HYDROGEN_HEAT_RATE = 6.08                # MMBtu/MWh, chosen 2026-12-08 (docs/design.md): test_run's value, and the
                                         # value that FULL_SIMULATION.jl's commented-out parameters cite from GenX's
                                         # Thermal.csv (FULL_SIMULATION.jl's header comment says 6.38)
HYDROGEN_FUEL_PRICE = 29.26              # $/MMBtu, GenX Fuels_data.csv as cited in FULL_SIMULATION.jl
NEW_NUCLEAR_PMIN = 0.3                   # fraction of Pmax, as in test_run's new nuclear units
WIND = ("onshore_wind_existing", "onshore_wind_new", "offshore_wind")
SOLAR = ("solar_existing", "solar_new")
DISTRIBUTED = ("distributed_generation", "rooftop_pv")
NOT_MODELED = ("biomass", "flexible_demand")
EXISTING_NUCLEAR = r"nuclear_\d+"
NEW_NUCLEAR = r"nuclear_nuclear_moderate_\d+"
NUCLEAR_COLUMNS = ["Name", "bus_id", "PG", "QG", "Qmax", "Qmin", "Vn", "Base_power", "Status", "Pmax", "Pmin", "Pc1",
                   "Pc2", "Qc1min", "Qc1max", "Qc2min", "Qc2max", "maxRampAgc", "maxRamp10", "maxRamp30", "Ramp_Q",
                   "APF", "zone"]


def zone_anchors(buses):
    """Per NYISO zone: the bus with the largest baseline load (the first bus listed if none has load)."""
    return buses.sort_values("load", ascending=False, kind="stable").groupby("zone").head(1).set_index("zone")


def split_by_zone_load(pool, buses):
    """Shares of a pool's capacity per NYISO zone, by baseline load, each at the zone's largest-load bus."""
    b = B.in_pool(buses, pool)
    load = b.groupby("zone").load.sum()
    share = load / load.sum() if load.sum() > 0 else pd.Series(1.0 / len(load), index=load.index)
    a = zone_anchors(b).loc[share.index]
    return pd.DataFrame(dict(zone=share.index, bus_id=a.bus_id.to_numpy(), latitude=a.latitude.to_numpy(),
                             longitude=a.longitude.to_numpy(), share=share.to_numpy()))


def _bus_zone(buses):
    return buses.set_index("bus_id").zone


def storage(capacity, buses):
    """storage_config.csv: one unit per battery technology and NYISO zone, so that each keeps its duration."""
    rows = []
    for r in capacity[(capacity.cls == "battery") & (capacity.EndCap > MIN_MW)].itertuples():
        for s in split_by_zone_load(r.genx_zone, buses).itertuples():
            rows.append(dict(zone=s.zone, bus_id=s.bus_id, EndCap=r.EndCap * s.share,
                             EndEnergyCap=r.EndEnergyCap * s.share, latitude=s.latitude, longitude=s.longitude,
                             Name=f"{r.technology}_{s.bus_id}"))
    return pd.DataFrame(rows, columns=["zone", "bus_id", "EndCap", "EndEnergyCap", "latitude", "longitude", "Name"])


def distributed_solar(capacity, buses):
    """solar_dpv_config.csv: distributed_generation and rooftop PV together, one unit per NYISO zone."""
    tot = capacity[capacity.cls.isin(DISTRIBUTED)].groupby("genx_zone").EndCap.sum()
    rows = []
    for pool, mw in tot[tot > MIN_MW].items():
        for s in split_by_zone_load(pool, buses).itertuples():
            rows.append(dict(Name=f"dpv_{s.bus_id}", bus_id=s.bus_id, zone=s.zone, latitude=s.latitude,
                             longitude=s.longitude, Pmax=mw * s.share))
    return pd.DataFrame(rows, columns=["Name", "bus_id", "zone", "latitude", "longitude", "Pmax"])


def pumped_hydro(capacity, buses):
    """pumped_config.csv: GenX's pumped hydro power and energy per pool, at the existing plant's bus."""
    t = capacity[capacity.cls == "pumped_hydro"].groupby("genx_zone")[["EndCap", "EndEnergyCap"]].sum()
    t = t[t.EndCap > MIN_MW]
    unknown = sorted(set(t.index) - set(PUMPED_HYDRO_BUS))
    if unknown:
        raise ValueError(f"GenX has pumped hydro in pools {unknown}, which have no pumped hydro plant")
    zone = _bus_zone(buses)
    rows = [dict(bus_id=PUMPED_HYDRO_BUS[p], name=f"PumpedHydro_Zone{zone[PUMPED_HYDRO_BUS[p]]}", power_mw=r.EndCap,
                 zone=zone[PUMPED_HYDRO_BUS[p]], energy_mwh=r.EndEnergyCap) for p, r in t.iterrows()]
    return pd.DataFrame(rows, columns=["bus_id", "name", "power_mw", "zone", "energy_mwh"])


def hydro(capacity, reference_hydro):
    """hydro_config.csv: the reference run's plants, scaled per pool to GenX's hydro capacity."""
    ref = reference_hydro.copy()
    ref["bus_id"] = ref.bus_id.astype(int)
    pools = ref.zone.map(pool_of)
    target = capacity[capacity.cls == "hydro"].groupby("genx_zone").EndCap.sum()
    missing = sorted(set(target[target > MIN_MW].index) - set(pools))
    if missing:
        raise ValueError(f"GenX has hydro in pools {missing}, where the reference run has no hydro plant")
    ref["Pmax"] = ref.Pmax * pools.map(target).fillna(0.0) / ref.groupby(pools).Pmax.transform("sum")
    return ref[ref.Pmax > MIN_MW].reset_index(drop=True)


def read_nuclear_fleet(path=None, goldbook=None):
    f = pd.read_csv(path or DATA / "existing_nuclear.csv")
    gb = pd.read_csv(goldbook or DATA / "goldbook_2026_in_service.csv", parse_dates=["in_service"])
    f["in_service"] = f.PTID.map(gb.drop_duplicates("PTID").set_index("PTID").in_service)
    f["pool"] = f.zone.map(pool_of)
    return f


def nuclear(capacity, buses, fleet=None, new_bus=None):
    """nuclear_config.csv: existing units retired oldest first to GenX's existing nuclear, plus new nuclear.

    Returns (units, report); report has one row per pool with GenX's and the kept existing capacity.
    """
    fleet = read_nuclear_fleet() if fleet is None else fleet
    new_bus = new_bus or {}
    existing = capacity[capacity.technology.str.fullmatch(EXISTING_NUCLEAR)].groupby("genx_zone").EndCap.sum()
    new = capacity[capacity.technology.str.fullmatch(NEW_NUCLEAR)].groupby("genx_zone").EndCap.sum()
    kept, report = [], []
    for pool in sorted(set(fleet.pool) | set(existing.index)):
        units = fleet[fleet.pool == pool].sort_values("in_service", na_position="first")
        target = float(existing.get(pool, 0.0))
        excess, retired = units.Pmax.sum() - target, []
        for u in units.itertuples():
            if sum(units.Pmax[units.Name.isin(retired)]) >= excess - MIN_MW:
                break
            retired.append(u.Name)
        keep = units[~units.Name.isin(retired)]
        kept.append(keep)
        report.append(dict(pool=pool, genx_existing_mw=target, fleet_mw=units.Pmax.sum(), kept_mw=keep.Pmax.sum(),
                           retired="; ".join(retired)))
    units = pd.concat(kept, ignore_index=True) if kept else fleet.iloc[:0]
    zone = _bus_zone(buses)
    rows = []
    for pool, mw in new[new > MIN_MW].items():
        here = units[units.pool == pool]
        if pool in new_bus:
            bus = int(new_bus[pool])
        elif len(here):
            bus = int(here.bus_id.iloc[0])
        else:
            bus = int(B.in_pool(buses, pool).sort_values("load", ascending=False).bus_id.iloc[0])
        if zone.get(bus) is None or pool_of(zone[bus]) != pool:
            raise ValueError(f"bus {bus} is not in pool {pool}")
        rows.append(dict(Name=f"NewNuclear_{bus}", bus_id=bus, PG=mw, QG=0.0, Qmax=9999.0, Qmin=-9999.0, Vn=1.0,
                         Base_power=100.0, Status=1.0, Pmax=mw, Pmin=NEW_NUCLEAR_PMIN * mw, Pc1=0.0, Pc2=0.0,
                         Qc1min=0.0, Qc1max=0.0, Qc2min=0.0, Qc2max=0.0, maxRampAgc=0.01 * mw, maxRamp10=0.05 * mw,
                         maxRamp30=0.3 * mw, Ramp_Q=0.0, APF=0.0, zone=zone[bus]))
    out = pd.concat([units[NUCLEAR_COLUMNS], pd.DataFrame(rows, columns=NUCLEAR_COLUMNS)], ignore_index=True)
    return out, pd.DataFrame(report)


HYDROGEN_UNIT_TYPES = {"cc": ["Combined Cycle"], "ct": ["Combustion Turbine", "Jet Engine"]}


def _sample_gas(gas_fleet, pool, technology, mw, rng):
    """Gas units drawn at random, without replacement, until their capacity reaches mw.

    Draws from the pool's units of the hydrogen technology's type (combined cycle for *_cc_*, combustion turbines
    and jet engines for *_ct_*), else from all the pool's gas units, else from the units of that type anywhere in New
    York, else from any gas unit in New York. Returns (units, whether they are in the pool).
    """
    kind = "cc" if "_cc_" in technology else "ct" if "_ct_" in technology else None
    in_pool = gas_fleet[gas_fleet.zone.map(pool_of) == pool]
    typed = in_pool[in_pool.UnitType.isin(HYDROGEN_UNIT_TYPES.get(kind, []))]
    for units, here in ((typed, True), (in_pool, True),
                        (gas_fleet[gas_fleet.UnitType.isin(HYDROGEN_UNIT_TYPES.get(kind, []))], False),
                        (gas_fleet, False)):
        if len(units):
            drawn = units.iloc[rng.permutation(len(units))]
            before = drawn.Pmax.cumsum() - drawn.Pmax
            return drawn[before < mw], here
    raise ValueError("the gas fleet is empty")


def hydrogen(capacity, buses, gas_fleet, retired_gas, heat_rate=HYDROGEN_HEAT_RATE, fuel_price=HYDROGEN_FUEL_PRICE,
             seed=0):
    """hydrogen_config.csv: GenX's hydrogen, each technology in each pool at the buses of existing gas units.

    A retrofit technology (GenX's *_retrofitng*) in a pool where gas.py retires gas goes to the retired units. Any
    other hydrogen, and retrofits in a pool where no gas retires, go to gas units sampled from gas_fleet
    (_sample_gas, with numpy's default_rng(seed)). Capacity is split in proportion to the units' Pmax at each bus.
    If the sampled units are outside the pool, the capacity is split by zone load, as storage is, and the units
    supply only the heat rate, and only with heat_rate="plant".

    heat_rate is a number in MMBtu/MWh given to every unit (default HYDROGEN_HEAT_RATE), or "plant" for the
    capacity-weighted heat rate (HeatRateLM_1) of the gas units at each bus (of all the sampled units, where they lie
    outside the pool). Pmin is 0, as in test_run. hydrogen_config.csv has no ramp
    column; FULL_SIMULATION.jl sets the ramp to 10% of Pmax. Returns (units, report); report has one row per pool and
    technology.
    """
    zone = _bus_zone(buses)
    unknown = sorted(set(gas_fleet.bus_id) - set(zone.index))
    if unknown:
        raise ValueError(f"gas units sit at buses {unknown}, which the run does not have")
    rng = np.random.default_rng(seed)
    h = capacity[(capacity.cls == "hydrogen") & (capacity.EndCap > MIN_MW)]
    rows, report = [], []
    for r in h.sort_values(["genx_zone", "technology"]).itertuples():
        retired = retired_gas[retired_gas.zone.map(pool_of) == r.genx_zone]
        if "retrofitng" in r.technology and len(retired):
            plants, here, how = retired, True, "retired gas units"
        else:
            plants, here = _sample_gas(gas_fleet, r.genx_zone, r.technology, r.EndCap, rng)
            how = "sampled gas units" if here else "zone load; heat rate of sampled gas units elsewhere in NY"
        plant_rate = float(np.average(plants.heat_rate, weights=plants.Pmax))
        if here:
            g = plants.groupby("bus_id")
            sites = [(int(bus), zone[bus], u.Pmax.sum() / plants.Pmax.sum(),
                      float(np.average(u.heat_rate, weights=u.Pmax))) for bus, u in g]
        else:
            sites = [(s.bus_id, s.zone, s.share, plant_rate)
                     for s in split_by_zone_load(r.genx_zone, buses).itertuples()]
        for bus, z, share, hr in sites:
            rows.append(dict(bus_id=bus, name=f"Hydrogen_{z}_{bus}", pmax=r.EndCap * share, zone=z, type="hydrogen",
                             pmin=0.0, hydrogen_heat_rate=hr if heat_rate == "plant" else float(heat_rate),
                             hydrogen_fuel_price=fuel_price))
        report.append(dict(pool=r.genx_zone, technology=r.technology, hydrogen_mw=r.EndCap, sited_at=how,
                           plants="; ".join(plants.Name), plant_mw=plants.Pmax.sum(), plant_heat_rate=plant_rate))
    cols = ["bus_id", "name", "pmax", "zone", "type", "pmin", "hydrogen_heat_rate", "hydrogen_fuel_price"]
    u = pd.DataFrame(rows, columns=cols)
    if len(u):       # technologies sharing a bus become one unit, with the capacity-weighted heat rate
        u["w"] = u.pmax * u.hydrogen_heat_rate
        u = u.groupby(["bus_id", "name", "zone", "type", "pmin", "hydrogen_fuel_price"], as_index=False)[
            ["pmax", "w"]].sum()
        u["hydrogen_heat_rate"] = u.w / u.pmax
        u = u[cols]
    return u, pd.DataFrame(report)


def _spread_rows(r, buses, reference_mw):
    cand = B.in_pool(buses, r.genx_zone)
    split = B.by_reference(r.EndCap, cand, reference_mw)
    source = "reference" if cand.bus_id.map(reference_mw).fillna(0).sum() > 0 else "even"
    c = cand.set_index("bus_id")
    return [dict(resource=r.resource, technology=r.technology, cls=r.cls, pool=r.genx_zone, bus_id=int(bus),
                 latitude=c.latitude[bus], longitude=c.longitude[bus], Pmax=mw, source=source, cpas=0,
                 max_km=np.nan) for bus, mw in split[split > MIN_MW].items()]


def wind_solar(capacity, buses, classes, reference, cpas=None):
    """Wind or utility solar units: one per GenX cluster and bus, with Name = <technology>_<bus>.

    reference is the reference run's wind_config.csv or solar_upv_config.csv; cpas is cpa.read's output or None.
    """
    rows, placed = [], set()
    ref_mw = reference.groupby(reference.bus_id.astype(int)).Pmax.sum()
    if cpas is not None:
        c = cpas[cpas.cls.isin(classes)]
        placed = set(c.resource)
        for pool, g in c.groupby("genx_zone"):
            bus, km = B.nearest(g.latitude, g.longitude, B.in_pool(buses, pool))
            g = g.assign(bus_id=bus, km=km)
            for (res, bus_id), s in g.groupby(["resource", "bus_id"]):
                w = s.mw.to_numpy()
                rows.append(dict(resource=res, technology=res.split("_", 3)[3], cls=s.cls.iloc[0], pool=pool,
                                 bus_id=int(bus_id), latitude=np.average(s.latitude, weights=w),
                                 longitude=np.average(s.longitude, weights=w), Pmax=w.sum(), source="cpa",
                                 cpas=len(s), max_km=s.km.max()))
    rest = capacity[capacity.cls.isin(classes) & ~capacity.resource.isin(placed) & (capacity.EndCap > MIN_MW)]
    for r in rest.itertuples():
        rows.extend(_spread_rows(r, buses, ref_mw))
    u = pd.DataFrame(rows)
    if u.empty:
        return u
    u = u[u.Pmax > MIN_MW].copy()
    u["zone"] = u.bus_id.map(_bus_zone(buses))
    u["Name"] = u.technology + "_" + u.bus_id.astype(str)
    assert not u.Name.duplicated().any(), "unit names must be unique"
    return u.reset_index(drop=True)


CHECK_GROUP = {"distributed_generation": "distributed_solar", "rooftop_pv": "distributed_solar",
               "onshore_wind_existing": "wind", "onshore_wind_new": "wind", "offshore_wind": "wind",
               "solar_existing": "utility_solar", "solar_new": "utility_solar"}


def capacity_check(capacity, written):
    """GenX capacity and capacity written, per pool and group of classes (MW).

    written is a DataFrame with pool, group and mw for every unit written.
    """
    g = capacity.assign(group=capacity.cls.map(lambda c: CHECK_GROUP.get(c, c)))
    genx = g.groupby(["genx_zone", "group"]).EndCap.sum().rename("genx_mw")
    genx.index.names = ["pool", "group"]
    out = pd.concat([genx, written.groupby(["pool", "group"]).mw.sum().rename("written_mw")], axis=1).fillna(0.0)
    out["difference_mw"] = out.written_mw - out.genx_mw
    out = out[(out.genx_mw.abs() > MIN_MW) | (out.written_mw.abs() > MIN_MW)].reset_index()
    out["note"] = np.where(out.group.isin(NOT_MODELED), "not modeled in sienna_ny", "")
    return out
