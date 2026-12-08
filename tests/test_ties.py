"""Tests for genx_downscale.ties on a small synthetic GenX case."""
from pathlib import Path

import numpy as np
import pandas as pd
import pytest

from genx_downscale import sienna as grid
from genx_downscale import ties as genx_ties

GRID = Path(__file__).resolve().parent / "data"          # copies of sienna_ny test_run config/grid files
NZ = 13
LINES = [  # name, origin zone, destination zone
    ("NENG_Rest_to_NY_Z_F", 1, 6), ("NY_Z_A_to_NY_Z_B", 2, 3), ("NY_Z_A_to_PJM_Rest", 2, 11),
    ("HQ_to_NY_Z_J", 12, 8),
]
REP_DOY = [10, 200]          # calendar days (0-based) the two representative days copy


def make_genx(tmp_path):
    g = tmp_path / "genx"
    (g / "system").mkdir(parents=True)
    (g / "results").mkdir()
    rows = []
    for i, (name, o, d) in enumerate(LINES):
        inc = [0] * NZ
        inc[o - 1], inc[d - 1] = 1, -1
        rows.append(dict(Network_zones=f"z{i + 1}", Network_Lines=i + 1, **{f"z{z + 1}": inc[z] for z in range(NZ)},
                         Line_Max_Flow_MW=1000, transmission_path_name=name))
    pd.DataFrame(rows).to_csv(g / "system" / "Network.csv", index=False)
    hours = np.arange(8760)
    year = {f"Demand_MW_z{z}": 1000 + 300 * np.sin(2 * np.pi * (hours % 24 - 10) / 24)
            + 200 * np.cos(2 * np.pi * hours / 8760) + 10 * z for z in range(1, NZ + 1)}
    pd.DataFrame(year).to_csv(g / "system" / "Demand_data.csv", index=False)
    t = np.concatenate([np.arange(24) + 24 * d for d in REP_DOY])
    ny = sum(np.asarray(year[f"Demand_MW_z{z}"])[t] for z in range(2, 10))
    # power_balance: two header rows (component, zone), then t1..t48; only NY Demand columns matter here
    head = [["BalanceComponent"] + ["Demand"] * 2, ["Zone"] + [2, 13]]
    body = [[f"t{i + 1}", -v, -1.0] for i, v in enumerate(ny)]
    pd.DataFrame(head + body).to_csv(g / "results" / "power_balance.csv", index=False, header=False)
    # flows: line 1 +500 into F; line 3 (NY origin) +200 = export to PJM; line 4 alternates sign
    F = np.zeros((48, len(LINES)))
    F[:, 0], F[:, 2] = 500.0, 200.0
    F[:, 3] = np.where(np.arange(48) % 2 == 0, 1300.0, -100.0)
    fl = pd.DataFrame(F, columns=[str(i + 1) for i in range(len(LINES))])
    fl.insert(0, "Line", [f"t{i + 1}" for i in range(48)])
    fl.to_csv(g / "results" / "flow.csv", index=False)
    return g


def test_genx_days_orients_flows_into_ny_and_finds_dates(tmp_path):
    gx = genx_ties.genx_days(make_genx(tmp_path))
    assert gx["lines"] == ["NENG_Rest_to_NY_Z_F", "NY_Z_A_to_PJM_Rest", "HQ_to_NY_Z_J"]   # internal line dropped
    assert (gx["flows"]["NENG_Rest_to_NY_Z_F"] == 500).all()
    assert (gx["flows"]["NY_Z_A_to_PJM_Rest"] == -200).all()                             # NY origin: export
    assert list(gx["dates"].day_of_year - 1) == REP_DOY


def test_orientation_mismatch_is_caught(tmp_path):
    g = make_genx(tmp_path)
    net = pd.read_csv(g / "system" / "Network.csv")
    net.loc[0, "transmission_path_name"] = "NY_Z_F_to_NENG_Rest"
    net.to_csv(g / "system" / "Network.csv", index=False)
    with pytest.raises(AssertionError, match="does not match"):
        genx_ties.genx_days(g)


def test_caps_are_nonnegative_within_static_limits_and_every_source_is_mapped(tmp_path):
    gx = genx_ties.genx_days(make_genx(tmp_path))
    sources = grid.sources(GRID)
    tie_map = pd.DataFrame(dict(
        source=sources.source, genx_lines="", share=0.0))
    tie_map.loc[tie_map.source == "Source_NEISO_37", ["genx_lines", "share"]] = ["NENG_Rest_to_NY_Z_F", 1.0]
    tie_map.loc[tie_map.source == "Source_PJM_75", ["genx_lines", "share"]] = ["NY_Z_A_to_PJM_Rest", 0.5]
    tie_map.loc[tie_map.source == "Source_HQ_J_81", ["genx_lines", "share"]] = ["HQ_to_NY_Z_J", 1.0]
    day_map = pd.DataFrame(dict(genx_rep=[1, 2, 1]))
    caps = genx_ties.tie_caps(gx, day_map, sources, tie_map)
    assert len(caps) == 72 and (caps >= 0).all().all()
    for s in sources.itertuples():
        assert (caps[f"{s.source}_import"] <= s.import_mw).all() and (caps[f"{s.source}_export"] <= s.export_mw).all()
    assert (caps["Source_NEISO_37_import"] == 500).all() and (caps["Source_NEISO_37_export"] == 0).all()
    assert (caps["Source_PJM_75_export"] == 100).all() and (caps["Source_PJM_75_import"] == 0).all()
    hq = caps["Source_HQ_J_81_import"].to_numpy()
    assert hq[0] == 1250 and hq[1] == 0 and caps["Source_HQ_J_81_export"].iloc[1] == 100   # capped at static
    with pytest.raises(ValueError, match="no row in the tie map"):
        genx_ties.tie_caps(gx, day_map, sources, tie_map.iloc[1:])


def test_fixed_cap_replaces_genx_flows_within_static_limits(tmp_path):
    gx = genx_ties.genx_days(make_genx(tmp_path))
    sources = grid.sources(GRID)
    tie_map = pd.DataFrame(dict(source=sources.source, genx_lines="", share=0.0))
    day_map = pd.DataFrame(dict(genx_rep=[1, 2]))
    caps = genx_ties.tie_caps(gx, day_map, sources, tie_map,
                              fixed={"Source_PJM_HTP_VFT_81": 975.0, "Source_NEISO_HVDC_80": 900.0})
    assert (caps["Source_PJM_HTP_VFT_81_import"] == 975).all() and (caps["Source_PJM_HTP_VFT_81_export"] == 975).all()
    assert (caps["Source_NEISO_HVDC_80_import"] == 530).all()            # held to the 530 MW static limit
    assert (caps["Source_HQ_J_81_import"] == 0).all()                    # others still follow the map (share 0)
    with pytest.raises(ValueError, match="does not have"):
        genx_ties.tie_caps(gx, day_map, sources, tie_map, fixed={"Source_Nowhere": 1.0})


def test_match_days_stays_within_the_window(tmp_path):
    gx = genx_ties.genx_days(make_genx(tmp_path))
    load = np.tile(np.linspace(0.5, 1.0, 24), 365) * gx["peak"]
    dm = genx_ties.match_days(load, gx["peak"], gx, window=45)
    assert len(dm) == 365
    # with only two GenX days (10 Jan, 19 Jul), a day in early January must use the January one
    assert dm.genx_rep.iloc[5] == 1 and dm.genx_rep.iloc[200] == 2
    assert (dm.days_apart <= 45).sum() > 0


def test_default_tie_map_covers_the_test_run():
    tie_map = pd.read_csv(genx_ties.DEFAULT_MAP)
    assert set(grid.sources(GRID).source) == set(tie_map.source)
    for _, grp in tie_map[tie_map.genx_lines.notna()].groupby("genx_lines"):
        assert grp.share.sum() == pytest.approx(1.0, abs=1e-5)       # shared lines are split in full
