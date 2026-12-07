"""Tests for genx_downscale.gas (natural-gas matching to a GenX solution, after acorn-julia)."""
import pandas as pd
import pytest

from genx_downscale import gas as gas_fleet

ZONAL = {z: [z] for z in "ACEK"}                               # one pool per zone, as acorn-julia matches


def fleet():
    rows = [("a1", "A", 100, 10.0, "2005-01-01"), ("a2", "A", 200, 8.0, "1990-01-01"), ("a3", "A", 50, 12.0, None),
            ("c1", "C", 300, 9.0, "2010-01-01"), ("e1", "E", 100, 9.0, "1970-01-01"),
            ("k1", "K", 80, 11.0, "2000-01-01")]
    f = pd.DataFrame([dict(Name=n, zone=z, Pmax=p, COST_1=c, in_service=pd.Timestamp(d) if d else pd.NaT,
                           FuelType="Natural Gas") for n, z, p, c, d in rows])
    oil = pd.DataFrame([dict(Name="o1", zone="A", Pmax=500, COST_1=None, in_service=pd.NaT, FuelType="Fuel Oil 2")])
    return pd.concat([f, oil], ignore_index=True)


def test_split_combined_zones_by_existing_gas():
    t = gas_fleet.split_combined_zones({"C&E": 200.0, "A": 50.0}, fleet())
    assert t["C"] == pytest.approx(150.0) and t["E"] == pytest.approx(50.0) and t["A"] == 50.0


def test_highest_cost_first_retires_until_the_reduction_is_reached():
    kept, rep = gas_fleet.match_gas(fleet(), {"A": 200.0, "C": 300.0, "E": 100.0, "K": 80.0},
                                    method="highest_cost_first", pools=ZONAL)
    a = kept[kept.zone == "A"]
    # A has 350 MW, needs -150: retire a3 (cost 12, 50 MW) then a1 (cost 10, 100 MW)
    assert set(a.Name) == {"a2"}
    assert rep.set_index("pool").loc["A", "units_retired"] == 2
    assert "o1" not in set(kept.Name)                          # oil never kept


def test_oldest_first_retires_undated_units_then_the_oldest():
    kept, _ = gas_fleet.match_gas(fleet(), {"A": 200.0}, pools=ZONAL)
    # A has 350 MW against a 200 MW target: a3 (no date) is retired first, then a2 (1990); a1 (2005) stays
    assert set(kept[kept.zone == "A"].Name) == {"a1"}


def test_combined_zone_retires_across_its_zones_by_age():
    kept, rep = gas_fleet.match_gas(fleet(), {"C&E": 300.0}, pools={"C&E": ["C", "E"], "A": ["A"], "K": ["K"]})
    # C&E has 400 MW against a 300 MW target: e1 (1970, zone E) is older than c1 (2010, zone C), so only e1 is retired
    assert set(kept[kept.zone.isin(["C", "E"])].Name) == {"c1"}
    assert rep.set_index("pool").loc["C&E", "kept_mw_by_zone"] == "C 300; E 0"
    # acorn-julia's split (C 225, E 75) retires both units: each zone has one unit, and cutting 75 MW from C or 25 MW
    # from E retires it
    t = gas_fleet.split_combined_zones({"C&E": 300.0}, fleet())
    kept, _ = gas_fleet.match_gas(fleet(), {z: t[z] for z in "CE"}, pools=ZONAL)
    assert kept[kept.zone.isin(["C", "E"])].Pmax.sum() == 0


def test_targets_must_name_pools():
    with pytest.raises(AssertionError):
        gas_fleet.match_gas(fleet(), {"C": 300.0})             # C is part of the C&E pool


def test_overshoot_matches_acorn_julia():
    kw = dict(method="highest_cost_first", pools=ZONAL)
    kept, _ = gas_fleet.match_gas(fleet(), {"A": 300.0}, **kw)         # need -50: a3 (50 MW) exactly
    assert set(kept[kept.zone == "A"].Name) == {"a1", "a2"}
    kept, _ = gas_fleet.match_gas(fleet(), {"A": 320.0}, **kw)         # need -30: retiring a3 overshoots by 20
    assert kept[kept.zone == "A"].Pmax.sum() == 300


def test_duplication_covers_a_shortfall_with_unique_names():
    kept, rep = gas_fleet.match_gas(fleet(), {"K": 250.0}, seed=1, pools=ZONAL)
    k = kept[kept.zone == "K"]
    assert k.Pmax.sum() >= 250 and k.Name.is_unique
    assert rep.set_index("pool").loc["K", "units_duplicated"] == 3          # 80 + 3 x 80 >= 250


def test_scale_zero_retires_all_gas():
    kept, _ = gas_fleet.match_gas(fleet(), {z: 0.0 for z in "ACEK"}, pools=ZONAL)
    assert kept.empty


def test_default_fleet_reads_and_maps_to_sienna_columns():
    f = gas_fleet.read_fleet()
    assert len(f) == 227 and f.Name.is_unique
    assert {"zone", "bus_id"} <= set(f.columns) and (f.HeatRateLM_0 == 0).all()


def test_in_service_dates_from_the_gold_book():
    f = gas_fleet.add_in_service(gas_fleet.read_fleet()).set_index("Name").in_service
    assert f["Independence"] == pd.Timestamp("1994-11-01")     # through the PTID alias table
    assert f["Jamestown 5"] == pd.Timestamp("1951-08-01")      # PTID 1658 covers Jamestown 5 and 6: matched by name
    assert f["Jamestown 6"] == pd.Timestamp("1968-08-01")
    assert pd.isna(f["Binghamton (RET - 1/9/18)"])             # retired 2018, not in the 2026 Gold Book
