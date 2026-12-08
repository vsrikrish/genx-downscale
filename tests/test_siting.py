"""Tests for genx_downscale.buses, cpa, siting and series on small synthetic cases."""
import shutil
from pathlib import Path

import numpy as np
import pandas as pd
import pytest

from genx_downscale import buses as B
from genx_downscale import cpa, series, siting

DATA = Path(__file__).resolve().parent / "data"


def make_buses():
    """Two pools: C&E (zones C and E) and K, with loads and coordinates."""
    return pd.DataFrame(dict(
        bus_id=[1, 2, 3, 4, 5],
        name=["c1", "c2", "e1", "k1", "k2"],
        zone=["C", "C", "E", "K", "K"],
        pool=["C&E", "C&E", "C&E", "K", "K"],
        latitude=[43.0, 42.0, 44.0, 40.8, 40.9],
        longitude=[-76.0, -76.0, -75.0, -73.0, -72.5],
        load=[300.0, 100.0, 100.0, 50.0, 0.0],
    ))


def cap_row(resource, cls, mw, energy=0.0):
    _, _, zone, tech = resource.split("_", 3)
    return dict(resource=resource, genx_zone=zone, technology=tech, cls=cls, EndCap=mw, EndEnergyCap=energy)


def test_haversine_one_degree_of_latitude():
    assert B.haversine_km(40.0, -75.0, 41.0, -75.0) == pytest.approx(111.19, abs=0.01)


def test_nearest_uses_latitude_and_longitude_in_order():
    b = make_buses()
    bus, km = B.nearest([42.1, 43.9], [-76.0, -75.1], b)
    assert list(bus) == [2, 3]
    assert km[0] == pytest.approx(11.1, abs=0.1)


def test_spread_by_reference_and_evenly():
    b = make_buses()[lambda d: d.pool == "C&E"]
    s = B.by_reference(90.0, b, pd.Series({1: 2.0, 3: 1.0}))
    assert s.to_dict() == {1: 60.0, 2: 0.0, 3: 30.0}
    assert B.by_reference(90.0, b, pd.Series(dtype=float)).to_dict() == {1: 30.0, 2: 30.0, 3: 30.0}


def test_read_buses_from_a_run(tmp_path):
    (tmp_path / "config" / "grid").mkdir(parents=True)
    (tmp_path / "config" / "load").mkdir(parents=True)
    shutil.copy(DATA / "bus_config.csv", tmp_path / "config" / "grid" / "bus_config.csv")
    pd.DataFrame(dict(zone=["J"], bus_id=[82], load_MW=[5.0], total_zonal=[5.0], participation_factor=[1.0],
                      Name=["base_0"])).to_csv(tmp_path / "config" / "load" / "load_baseline_config.csv", index=False)
    b = B.read(tmp_path)
    assert set(b.zone) <= set("ABCDEFGHIJK")
    assert b.set_index("bus_id").load[82] == 5.0 and b.set_index("bus_id").load[81] == 0.0
    assert b.set_index("bus_id").pool[38] == "C&E"


def test_split_by_zone_load_places_each_zone_at_its_largest_load_bus():
    s = siting.split_by_zone_load("C&E", make_buses()).set_index("zone")
    assert s.share.to_dict() == {"C": 0.8, "E": 0.2}
    assert s.bus_id.to_dict() == {"C": 1, "E": 3}


def test_storage_keeps_each_technology_and_its_duration():
    cap = pd.DataFrame([cap_row("NY_Z_C&E_battery_moderate_0", "battery", 100.0, 400.0),
                        cap_row("NY_Z_C&E_battery_8hour_moderate_0", "battery", 10.0, 80.0)])
    s = siting.storage(cap, make_buses())
    assert len(s) == 4 and s.EndCap.sum() == pytest.approx(110.0)
    assert (s.EndEnergyCap / s.EndCap).round(6).isin([4.0, 8.0]).all()
    assert s.Name.is_unique


def test_pumped_hydro_in_a_pool_without_a_plant_is_an_error():
    cap = pd.DataFrame([cap_row("NY_Z_K_pumped_hydro_1", "pumped_hydro", 10.0, 100.0)])
    with pytest.raises(ValueError, match="no pumped hydro plant"):
        siting.pumped_hydro(cap, make_buses())


def nuclear_fleet():
    return pd.DataFrame(dict(Name=["Old", "Mid", "New"], bus_id=[1, 1, 2], PG=[100.0, 200.0, 300.0], QG=0.0,
                             Qmax=0.0, Qmin=0.0, Vn=1.0, Base_power=100.0, Status=1.0, Pmax=[100.0, 200.0, 300.0],
                             Pmin=0.0, Pc1=0.0, Pc2=0.0, Qc1min=0.0, Qc1max=0.0, Qc2min=0.0, Qc2max=0.0,
                             maxRampAgc=1.0, maxRamp10=5.0, maxRamp30=30.0, Ramp_Q=0.0, APF=0.0, zone="C",
                             in_service=pd.to_datetime(["1969-01-01", "1975-01-01", "1988-01-01"]), pool="C&E"))


def test_nuclear_retires_oldest_first_and_places_new_nuclear():
    cap = pd.DataFrame([cap_row("NY_Z_C&E_nuclear_1", "nuclear", 500.0),
                        cap_row("NY_Z_C&E_nuclear_nuclear_moderate_0", "nuclear", 1000.0),
                        cap_row("NY_Z_K_nuclear_nuclear_moderate_0", "nuclear", 50.0)])
    units, report = siting.nuclear(cap, make_buses(), fleet=nuclear_fleet())
    assert report.set_index("pool").retired["C&E"] == "Old"
    new = units[units.Name.str.startswith("NewNuclear")].set_index("zone")
    assert new.bus_id.to_dict() == {"C": 1, "K": 4}            # existing nuclear bus; else largest-load bus
    assert (new.Pmin == siting.NEW_NUCLEAR_PMIN * new.Pmax).all()
    units, _ = siting.nuclear(cap, make_buses(), fleet=nuclear_fleet(), new_bus={"K": 5})
    assert 5 in set(units.bus_id)
    with pytest.raises(ValueError, match="not in pool"):
        siting.nuclear(cap, make_buses(), fleet=nuclear_fleet(), new_bus={"K": 1})


def gas_fleet():
    return pd.DataFrame(dict(Name=["cc1", "cc2", "st1", "ct1"], zone=["C", "E", "C", "K"],
                             UnitType=["Combined Cycle", "Combined Cycle", "Steam Turbine", "Combustion Turbine"],
                             bus_id=[1, 3, 2, 4], Pmax=[100.0, 100.0, 50.0, 40.0], heat_rate=[7.0, 8.0, 10.0, 12.0]))


def test_hydrogen_retrofits_go_to_retired_gas_units():
    cap = pd.DataFrame([cap_row("NY_Z_C&E_hydrogen_hframe_cc_retrofitngcc_moderate_0", "hydrogen", 300.0)])
    retired = gas_fleet().iloc[[1, 2]]                          # cc2 at bus 3, st1 at bus 2
    u, report = siting.hydrogen(cap, make_buses(), gas_fleet(), retired)
    u = u.set_index("bus_id")
    assert u.pmax.to_dict() == pytest.approx({2: 100.0, 3: 200.0})
    assert (u.hydrogen_heat_rate == siting.HYDROGEN_HEAT_RATE).all()
    assert report.sited_at.iloc[0] == "retired gas units"
    u, _ = siting.hydrogen(cap, make_buses(), gas_fleet(), retired, heat_rate="plant")
    assert u.set_index("bus_id").hydrogen_heat_rate.to_dict() == {2: 10.0, 3: 8.0}


def test_new_hydrogen_samples_gas_units_of_its_type():
    cap = pd.DataFrame([cap_row("NY_Z_C&E_hydrogen_hframe_cc_moderate_0", "hydrogen", 150.0)])
    u, report = siting.hydrogen(cap, make_buses(), gas_fleet(), gas_fleet().iloc[:0], seed=1)
    assert set(u.bus_id) == {1, 3}                              # both CC units of the pool: 100 MW < 150 MW
    assert u.pmax.sum() == pytest.approx(150.0)
    assert report.sited_at.iloc[0] == "sampled gas units"
    one = pd.DataFrame([cap_row("NY_Z_C&E_hydrogen_hframe_cc_moderate_0", "hydrogen", 50.0)])
    u, report = siting.hydrogen(one, make_buses(), gas_fleet(), gas_fleet().iloc[:0], seed=1)
    assert len(u) == 1 and report.plants.iloc[0] in ("cc1", "cc2")


def test_hydro_is_scaled_per_pool():
    ref = pd.DataFrame(dict(plant=["p", "q"], latitude=0.0, longitude=0.0, zone=["C", "E"], bus_id=[1.0, 3.0],
                            Name=["h0", "h1"], Pmax=[30.0, 10.0], is_small=[False, True]))
    cap = pd.DataFrame([cap_row("NY_Z_C&E_conventional_hydroelectric_1", "hydro", 60.0),
                        cap_row("NY_Z_C&E_small_hydroelectric_1", "hydro", 20.0)])
    h = siting.hydro(cap, ref).set_index("Name")
    assert h.Pmax.to_dict() == {"h0": 60.0, "h1": 20.0}
    with pytest.raises(ValueError, match="no hydro plant"):
        siting.hydro(pd.DataFrame([cap_row("NY_Z_K_small_hydroelectric_1", "hydro", 5.0)]), ref)


def cpa_table():
    rows = []
    for it, end in [(0, 100.0), (1, 999.0)]:
        rows += [dict(iter=it, Resource="NY_Z_C&E_utilitypv_class1_moderate_1", EndCap=end, CPA_ID=1, state="New York",
                      latitude=43.0, longitude=-76.1, cpa_mw=30.0),
                 dict(iter=it, Resource="NY_Z_C&E_utilitypv_class1_moderate_1", EndCap=end, CPA_ID=2, state="New York",
                      latitude=42.1, longitude=-76.0, cpa_mw=10.0),
                 dict(iter=it, Resource="NY_Z_C&E_utilitypv_class1_moderate_1", EndCap=end, CPA_ID=3,
                      state="Pennsylvania", latitude=41.9, longitude=-76.0, cpa_mw=60.0)]
    return pd.DataFrame(rows)


def test_cpa_read_picks_the_matching_iter_drops_other_states_and_rescales(tmp_path):
    cpa_table().to_csv(tmp_path / "cpa.csv", index=False)
    cap = pd.DataFrame([cap_row("NY_Z_C&E_utilitypv_class1_moderate_1", "solar_new", 100.0)])
    c, it, dropped = cpa.read(tmp_path / "cpa.csv", cap)
    assert it == 0 and dropped.empty
    assert c.set_index("CPA_ID").mw.to_dict() == pytest.approx({1: 75.0, 2: 25.0})


def test_wind_solar_from_cpas_and_from_the_reference_run(tmp_path):
    cpa_table().to_csv(tmp_path / "cpa.csv", index=False)
    cap = pd.DataFrame([cap_row("NY_Z_C&E_utilitypv_class1_moderate_1", "solar_new", 100.0),
                        cap_row("NY_Z_C&E_solar_photovoltaic_1", "solar_existing", 40.0),
                        cap_row("NY_Z_K_solar_photovoltaic_1", "solar_existing", 10.0)])
    c, _, _ = cpa.read(tmp_path / "cpa.csv", cap)
    ref = pd.DataFrame(dict(Name=["r1"], bus_id=[3], zone=["E"], latitude=44.0, longitude=-75.0, Pmax=[5.0]))
    u = siting.wind_solar(cap, make_buses(), siting.SOLAR, ref, c).set_index("Name")
    assert u.Pmax["utilitypv_class1_moderate_1_1"] == pytest.approx(75.0)
    assert u.Pmax["utilitypv_class1_moderate_1_2"] == pytest.approx(25.0)
    assert u.source["utilitypv_class1_moderate_1_1"] == "cpa"
    assert u.Pmax["solar_photovoltaic_1_3"] == pytest.approx(40.0)        # all at the reference run's bus
    assert u.source["solar_photovoltaic_1_3"] == "reference"
    k = u[u.pool == "K"]
    assert set(k.bus_id) == {4, 5} and (k.source == "even").all() and k.Pmax.sum() == pytest.approx(10.0)


def test_capacity_check_groups_classes_and_flags_unmodeled_ones():
    cap = pd.DataFrame([cap_row("NY_Z_K_distributed_generation_1", "distributed_generation", 10.0),
                        cap_row("NY_Z_K_respv_class1_moderate_0", "rooftop_pv", 5.0),
                        cap_row("NY_Z_K_biomass_1", "biomass", 3.0)])
    written = pd.DataFrame(dict(pool=["K"], group=["distributed_solar"], mw=[15.0]))
    c = siting.capacity_check(cap, written).set_index("group")
    assert c.difference_mw["distributed_solar"] == 0.0
    assert c.note["biomass"] == "not modeled in sienna_ny"


def test_series_borrows_the_nearest_reference_unit(tmp_path):
    ref, new, ts, out = (tmp_path / d for d in ("ref", "new", "ts", "out"))
    for d in (ref / "config" / "gen", new / "config" / "gen", ts):
        d.mkdir(parents=True)
    pd.DataFrame(dict(Name=["w1", "w2"], bus_id=[1, 4], zone=["C", "K"], latitude=[43.0, 40.8],
                      longitude=[-76.0, -73.0], Pmax=1.0)).to_csv(ref / "config" / "gen" / "wind_config.csv",
                                                                  index=False)
    empty = pd.DataFrame(columns=["Name", "bus_id", "zone", "latitude", "longitude", "Pmax"])
    for f in ("solar_upv_config.csv", "solar_dpv_config.csv"):
        empty.to_csv(ref / "config" / "gen" / f, index=False)
    pd.DataFrame(dict(Name=["n1"], config=["wind_config.csv"], pool=["K"], latitude=[42.9],
                      longitude=[-76.0])).to_csv(new / "config" / "gen" / "sites.csv", index=False)
    idx = pd.Index(["2019-01-01T00:00:00", "2019-01-01T01:00:00"], name="datetime")
    pd.DataFrame(dict(w1=[0.1, 0.2], w2=[0.5, 0.6]), index=idx).to_csv(ts / "wind_1983.csv")
    pd.DataFrame(index=idx).to_csv(ts / "solar_1983.csv")
    pd.DataFrame(dict(x=[1, 2]), index=idx).to_csv(ts / "load_baseline_1983.csv")
    m = series.borrow(new, ref, ts, [1983], out)
    assert m.borrowed.iloc[0] == "w2"                            # same pool first, though w1 is closer
    w = pd.read_csv(out / "wind_1983.csv", index_col=0)
    assert np.allclose(w.n1, [0.5, 0.6])
    assert (out / "load_baseline_1983.csv").is_symlink()
