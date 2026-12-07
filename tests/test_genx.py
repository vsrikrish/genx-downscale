"""Tests for genx_downscale.genx: resource classes and the two capacity-table layouts."""
from pathlib import Path

import pandas as pd
import pytest

from genx_downscale import gas, genx

# every NY technology name in three GenX tables: the least-cost results of the inputs_p3 base study and the MGA
# combined capacity tables of inputs_p3_base and inputs_p3_HighHydrogen_CurrentPolicy
TECHNOLOGIES = (Path(__file__).parent / "data" / "ny_technologies.txt").read_text().split()


def test_every_known_technology_has_a_class():
    classes = {t: genx.classify(t) for t in TECHNOLOGIES}
    assert len(TECHNOLOGIES) == 72
    assert classes["hydrogen_hframe_cc_retrofitngcc_moderate_0"] == "hydrogen"           # "other" in acorn-julia
    assert classes["respv_class1_moderate_0"] == "rooftop_pv"
    assert classes["naturalgas_hframe_cc_95_ccs_moderate_0"] == "natural_gas"
    assert classes["natural_gas_steam_turbine_1"] == "natural_gas"
    assert classes["hydroelectric_pumped_storage_1"] == "pumped_hydro"
    assert classes["small_hydroelectric_1"] == "hydro"
    assert classes["onshore_wind_turbine_1"] == "onshore_wind_existing"
    assert classes["trans_light_duty_1"] == "flexible_demand"


def test_an_unknown_technology_is_an_error():
    with pytest.raises(ValueError, match="matches no class"):
        genx.classify("geothermal_moderate_0")


ROWS = [  # Resource, Zone, EndCap
    ("NENG_Rest_naturalgas_hframe_cc_moderate_0", 1, 900.0),
    ("NY_Z_A_natural_gas_fired_combined_cycle_1", 2, 100.0),
    ("NY_Z_C&E_naturalgas_fframe_ct_moderate_0", 4, 50.0),
    ("NY_Z_C&E_utilitypv_class1_moderate_3_m_primefarmland_1", 4, 70.0),
    ("NY_Z_J_hydrogen_hframe_cc_moderate_0", 8, 300.0),
]


def case_dir(tmp_path):
    (tmp_path / "results").mkdir()
    t = pd.DataFrame(ROWS, columns=["Resource", "Zone", "EndCap"])
    pd.concat([t, pd.DataFrame([dict(Resource="Total", Zone="n/a", EndCap=1420.0)])]).to_csv(
        tmp_path / "results" / "capacity.csv", index=False)
    return tmp_path


def mga_table(tmp_path):
    parts = []
    solutions = [("MGA_0.1_1", 1, "Min", 1.0), ("MGA_0.1_1", 1, "Max", 2.0), ("base", 0, "Results", 3.0)]
    for case, it, mga, factor in solutions:
        t = pd.DataFrame(ROWS, columns=["Resource", "Zone", "EndCap"])
        t["EndCap"] *= factor
        t["case id"], t["Iter"], t["MGA"] = case, it, mga
        parts.append(t)
    path = tmp_path / "combined_capacity_multIter_p3.csv"
    pd.concat(parts).to_csv(path, index=False)
    return path


def test_case_directory_keeps_new_york_and_parses_zones(tmp_path):
    cap = genx.read_capacity(case_dir(tmp_path))
    assert list(cap.genx_zone) == ["A", "C&E", "C&E", "J"]                  # NENG and the Total row dropped
    assert list(cap.cls) == ["natural_gas", "natural_gas", "solar_new", "hydrogen"]
    gas_mw = genx.capacity_by_zone(cap, "natural_gas")
    assert gas_mw["A"] == 100.0 and gas_mw["C&E"] == 50.0 and gas_mw["K"] == 0.0 and len(gas_mw) == 8


def test_mga_table_needs_one_solution(tmp_path):
    path = mga_table(tmp_path)
    with pytest.raises(ValueError, match="matches 3 solutions"):
        genx.read_capacity(path)
    with pytest.raises(ValueError, match="matches 2 solutions"):
        genx.read_capacity(path, iteration=1)
    cap = genx.read_capacity(path, iteration=1, mga="Max")
    assert cap.set_index("resource").EndCap["NY_Z_J_hydrogen_hframe_cc_moderate_0"] == 600.0
    assert gas.genx_gas_targets(path, scale=0.5, case_id="base")["A"] == 150.0


def test_case_directory_rejects_mga_selection(tmp_path):
    with pytest.raises(ValueError, match="only to a combined MGA table"):
        genx.read_capacity(case_dir(tmp_path), iteration=0)


def test_zone_column_must_agree_with_the_name(tmp_path):
    d = case_dir(tmp_path)
    t = pd.read_csv(d / "results" / "capacity.csv")
    t.loc[1, "Zone"] = 3
    t.to_csv(d / "results" / "capacity.csv", index=False)
    with pytest.raises(ValueError, match="disagree with the Zone column"):
        genx.read_capacity(d)
