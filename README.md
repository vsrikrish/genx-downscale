# genx-downscale

Downscale a GenX capacity-expansion solution for New York to the inputs of a
[sienna_ny](https://github.com/britols/sienna_ny) production-cost run.

## Purpose

GenX plans capacity for eight New York zones (two of them, C&E and G-I, combine NYISO load zones). sienna_ny dispatches
individual units at the buses of a reduced NYgrid network; it implements ACORN, a model of the New York State power
system, in Sienna. This package covers the capacity side of that translation (which units a run has, their size, zone
and bus) and the hourly limits on sienna_ny's interconnect Sources. Hourly series that depend on weather (wind and solar
capacity factors, hydro, load) are to come from a separate repository, which will read the site list (`sites.csv`) that
`build` writes. Until then, `series` gives each wind and solar unit the series of the nearest unit of the same kind in
the reference run (the sienna_ny run a new run starts from, such as `test_run`), so that a run can go ahead.

### Differences from acorn-julia

The package follows acorn-julia's coupling of GenX to ACORN
([srikrishnan-lab/acorn-julia](https://github.com/srikrishnan-lab/acorn-julia), `src/python/prepare_inputs.py` and
the `runs/*/construct_inputs.ipynb` notebooks), with these differences:
- every random step takes a seed;
- every GenX technology has a named class, and an unknown one is an error (acorn-julia's `resource_mapping` puts
  hydrogen, rooftop PV and three of GenX's five flexible-demand technologies in "other", and its notebook builds no
  inputs from these or from its water_heating and transportation classes). Here hydrogen gets units and rooftop PV
  counts as distributed solar;
- gas units are retired oldest first, by NYISO Gold Book in-service date, across each GenX zone (C&E and G-I as one
  pool each). acorn-julia retires the highest-cost units after splitting the combined zones by existing gas capacity;
  both are available (`--method highest_cost_first`, `--split-combined`);
- for new onshore wind and utility solar, each candidate project area (CPA) of a cluster that lies in New York
  becomes a site, and the cluster's New York CPAs are scaled to sum to its capacity; acorn-julia keeps only the first
  CPA of each utility solar cluster, so the whole cluster sits at one point, and builds no new onshore wind;
- the nearest bus is found by great-circle distance with latitude and longitude in the right order, and a pool with
  no bus is an error (acorn-julia uses Euclidean distance on longitude and latitude, and drops such sites silently);
- units sit at bus coordinates rather than at random points inside zone polygons (wind and solar placed from CPAs
  take the capacity-weighted centroid of their CPAs as coordinates for the weather series), so the package does not
  need geopandas or the NYISO zone shapefile;
- it reads a GenX case directory as well as the combined table of an MGA (modeling to generate alternatives) study.

## Journal reference

There is no journal article on the package yet.

## Data reference

The package reads GenX results and a sienna_ny run; neither is in this repository. It includes six reference tables,
in `src/genx_downscale/data/`.

### GenX results

`build` and `gas` take `--genx`, either

- a GenX case directory, whose `results/capacity.csv` holds one solution (e.g. the least-cost run), or
- an MGA study's combined table (`MGA_Combined_Results/combined_capacity_multIter_p3.csv`, or one of acorn-julia's
  `Combined_Capacity_*.xlsx` workbooks), with the solution chosen by `--case-id`, or by `--iter` and `--mga`
  (`Min`, `Max`, or `Results` for the least-cost run at `--iter 0`).

`build --cpa` takes GenX's CPA downscaling table (`MGA_Combined_Results/CPA_downscaled_capacity_<p>.csv`, or
acorn-julia's `Selected_CPA_*.csv`). The table holds several solutions under an undocumented `iter` column; `build`
uses the iter whose cluster capacities match the chosen solution.

`ties` takes a GenX case directory and reads its `results/flow.csv`, `results/power_balance.csv`,
`system/Network.csv` and `system/Demand_data.csv`.

In [vsrikrish/ny-energy-transition](https://github.com/vsrikrish/ny-energy-transition), the repository of experiments
that use the package, `workflow/get_genx.sh` copies the least-cost Current Policy case and the study's MGA tables from
two shared Google Drive folders.

### sienna_ny run

`build`, `series` and `ties` read a sienna_ny run directory, which holds `simulation.json` and
`config/{gen,grid,load}/`. A run's hourly series are in a separate directory (sienna_ny's `time_series/<climate>/`, or
the one `series` writes), one file per series and year (`load_baseline_1983.csv`, `hydro_1983.csv`, ...), 8760 rows
on the 2019 calendar in UTC. `build` and `gas` read sienna_ny's weekly fuel prices
(`time_series/fuelPriceWeekly_2023.csv`) with `--fuel-prices`.

### Data included in the package

| File in `src/genx_downscale/data/` | Contents | Source |
|---|---|---|
| `existing_thermal_fleet.csv` | the 227 existing NY thermal units, with heat rates, ramps and buses of the reduced NYgrid network (used by `gas`) | `Data/clcpa2040/config/thermal_config.csv` of [NatLabRockies/nygrid2sienna](https://github.com/NatLabRockies/nygrid2sienna), commit cbf9ca0 (BSD 3-Clause) |
| `retired_generators_2025.csv` | PTIDs that nygrid2sienna marks unavailable in its 2040 cases (optional input to `gas --pre-retire`) | the same |
| `goldbook_2026_in_service.csv` | zone, PTID, station-unit name and in-service date of the 688 units in Table III-2 (III-2a and III-2b), written by `goldbook`; `gas` retires gas units in order of these dates by default | NYISO's 2026 Load & Capacity Data report (Gold Book, https://www.nyiso.com/load-capacity-data-report-gold-book-) |
| `goldbook_ptid_aliases.csv` | PTIDs in `existing_thermal_fleet.csv` whose plants the 2026 Gold Book lists under other PTIDs, each mapped to the PTID of the plant's first unit | the 2026 Gold Book |
| `existing_nuclear.csv` | the four existing NY nuclear units (Ginna, FitzPatrick, Nine Mile Point 1 and 2), with PTIDs added from `goldbook_2026_in_service.csv` (used by `siting`) | sienna_ny's `runs/test_run/config/gen/nuclear_config.csv`, commit f1d2d07 of the vsrikrish/sienna_ny fork |
| `genx_tie_map.csv` | the GenX external lines that feed each sienna_ny interconnect Source (used by `ties`); check it before using another GenX network | written for this package from the least-cost solution of the inputs_p3 base study |

`src/genx_downscale/data/README.md` gives the data sources and licenses in full, with nygrid2sienna's copyright
notice, and lists the four gas units in `existing_thermal_fleet.csv` that have no Gold Book date.

## Installation

### Dependencies

The package needs Python 3.12 or later. It also needs numpy and pandas, with lower bounds that both acorn-julia's
and sienna_ny's environments meet (tested on pandas 2.2.3 and 3.1.2). Reading acorn-julia's `.xlsx` workbooks also
needs openpyxl, in the `xlsx` extra. The tests use pytest. The versions below are those in `uv.lock`:

| Package | Version | Repository Link | DOI |
|---|---|---|---|
| numpy | 2.5.5 | https://github.com/numpy/numpy | -- |
| pandas | 3.1.2 | https://github.com/pandas-dev/pandas | https://doi.org/10.5281/zenodo.24692789 |
| openpyxl (`xlsx` extra) | 3.1.5 | https://foss.heptapod.net/openpyxl/openpyxl | -- |
| pytest (`dev` group) | 9.2.0 | https://github.com/pytest-dev/pytest | -- |

`goldbook` reads the Gold Book as `pdftotext -layout` writes it, so rebuilding `goldbook_2026_in_service.csv` also
needs `pdftotext`, which comes with Poppler.

### Instructions

There is no release yet, so install from the repository with [uv](https://github.com/astral-sh/uv). To use the
package on its own:

```
git clone https://github.com/vsrikrish/genx-downscale.git
cd genx-downscale
uv sync
uv run pytest
```

To read acorn-julia's `.xlsx` workbooks, run `uv sync --extra xlsx` instead of `uv sync`.

As a submodule of another project, from that project's root:

```
git submodule add https://github.com/vsrikrish/genx-downscale.git genx-downscale
uv add --editable --no-workspace ./genx-downscale
```

(`--no-workspace` stops uv from making the submodule a workspace member, since it sits inside the other project.) To
read acorn-julia's `.xlsx` workbooks, install the `xlsx` extra (`uv add --editable "./genx-downscale[xlsx]"`).

vsrikrish/ny-energy-transition includes the package this way.

## Getting Started

These commands build a new run from a GenX solution, starting from sienna_ny's `test_run`. `<sienna_ny>` is the path
to a sienna_ny checkout, `<run>` the new run's name and `<study>` an MGA study directory. Run them in the environment
where the package is installed (with `uv run` in front, or with its `.venv` activated).

```
python -m genx_downscale.build --genx <GenX case dir> \
    --cpa <study>/MGA_Combined_Results/CPA_downscaled_capacity_p3.csv \
    --run <sienna_ny>/runs/test_run --out <sienna_ny>/runs/<run> \
    --fuel-prices <sienna_ny>/time_series/fuelPriceWeekly_2023.csv

python -m genx_downscale.series --run <sienna_ny>/runs/<run> --reference <sienna_ny>/runs/test_run \
    --timeseries <sienna_ny>/time_series/historical --year 1983 --out-dir <sienna_ny>/runs/<run>/time_series

python -m genx_downscale.ties --genx <GenX case dir> --run <sienna_ny>/runs/<run> \
    --timeseries <sienna_ny>/runs/<run>/time_series --year 1983 --norm-peak 31500 \
    --out-dir <sienna_ny>/runs/<run>/time_series
```

`build` copies the reference run's `simulation.json` into the new run if it has none. Set three keys in it before
running:
- `"sim_years"` to the year given to `series` and `ties` (1983 above), since they write series for that year only;
- `"tie_limits"` to `"hourly"`, so that sienna_ny reads the caps that `ties` writes;
- `"thermal_formulation"` to `"dispatch_no_min"` (continuous, 0 to Pmax) or `"basic_uc"` (on/off binaries). The
  default, `"basic_dispatch"`, holds every thermal unit at or above Pmin in every hour, so every gas unit the GenX
  solution keeps would run in every hour.

The `tie_limits` and `thermal_formulation` keys are in the `derating-genx-ties` branch of the
[vsrikrish/sienna_ny](https://github.com/vsrikrish/sienna_ny) fork.

Then set `RUN_NAME=<run>` and `TIMESERIES_DIR=<sienna_ny>/runs/<run>/time_series` in sienna_ny's `config.env` and
run `./run_simulation.sh` (`config.env` sets both, so values given on the command line are overwritten).

GenX has no line for the HTP and Linden VFT ties into New York City, so `ties` caps sienna_ny's `PJM_HTP_VFT` Source
at 0. For a sensitivity run, `--fixed-cap Source_PJM_HTP_VFT_81=975` sets it to 975 MW in every hour instead (660 MW
for HTP and 315 MW for Linden VFT, as PJM lists them), with the other Sources still following GenX.

To replace only a run's gas fleet, run `gas` on its own; it writes `thermal_config.csv` and its two reports. Each
command's `--help` (`build`, `gas`, `series`, `ties`, `goldbook`) gives its method and outputs.

To rebuild the Gold Book table from the PDF (here the 2026 edition):

```
pdftotext -layout 2026-Gold-Book-Public.pdf goldbook.txt
python -m genx_downscale.goldbook goldbook.txt --out src/genx_downscale/data/goldbook_2026_in_service.csv
```

## Contribution Guidelines

Please report bugs in the repository's [GitHub issues](https://github.com/vsrikrish/genx-downscale/issues), and propose
changes as pull requests.
`uv run pytest` runs the tests in `tests/`.

## API Reference

There is no documentation site. The modules are in `src/genx_downscale/`:

| Module | Writes |
|---|---|
| `build` | a run's `config/gen/`: every generator and storage file, `sites.csv` and `capacity_check.csv` |
| `gas` | `config/gen/thermal_config.csv`, with a matching report and a list of retired units |
| `siting` | (rules) nuclear, hydrogen, pumped hydro, storage, wind, utility and distributed solar, hydro |
| `cpa` | (reader) CPAs in New York for one GenX solution, scaled to each cluster's capacity |
| `buses` | (reader) a run's NY buses with baseline load; nearest bus and proportional splits |
| `series` | stand-in `wind_<year>.csv` and `solar_<year>.csv` for a new run, copied from the nearest reference units |
| `ties` | `tie_limits_<label>.csv` (hourly import and export caps per interconnect Source), `genx_day_map_<label>.csv` and `tie_limits_<label>_summary.csv`; `--label` defaults to `--year` |
| `genx` | (reader) one table of NY resources with class and capacity |
| `zones` | (constants) GenX zones and the NYISO zones each covers |
| `goldbook` | `data/goldbook_<year>_in_service.csv` from the Gold Book's Table III-2 |
| `sienna` | (reader) Sources and net load of a sienna_ny run |

Each module's docstring gives its method, inputs and outputs; `--help` on a command prints its docstring with the
options. The siting rules are in `siting.py`'s docstring; `docs/design.md` records how they were chosen.

## License

The code is under the MIT license (`LICENSE`). Files in `src/genx_downscale/data/` keep the licenses listed in
that directory's README.
