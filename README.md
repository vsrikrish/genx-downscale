# genx-downscale

Downscale a GenX capacity-expansion solution for New York to the inputs of a
[sienna_ny](https://github.com/britols/sienna_ny) production-cost run.

GenX plans capacity for eight New York zones (two of them, C&E and G-I, combine NYISO load zones). sienna_ny dispatches
individual units at the buses of a reduced NYgrid network. This package covers the capacity side of that translation
(which units a run has, their size, zone and bus) and the hourly limits on sienna_ny's interconnect Sources. Hourly
series that depend on weather (wind and solar capacity factors, hydro, load) are to come from a separate repository,
which will read the site list (`sites.csv`) that `build` writes. Until then, `series` gives each wind and solar unit
the series of the nearest unit of the same kind in the reference run (the sienna_ny run a new run starts from, such
as `test_run`), so that a run can go ahead.

It follows acorn-julia's coupling of GenX to ACORN ([srikrishnan-lab/acorn-julia](https://github.com/srikrishnan-lab/acorn-julia),
`src/python/prepare_inputs.py` and the `runs/*/construct_inputs.ipynb` notebooks), with these differences:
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

## Install

As a submodule of sienna_ny, from the sienna_ny root:

```
git submodule add https://github.com/vsrikrish/genx-downscale.git genx-downscale
uv add --editable --no-workspace ./genx-downscale
```

(`--no-workspace` stops uv from making the submodule a workspace member, since it sits inside the sienna_ny project.)

On its own: `uv sync`, then `uv run pytest`. The package needs numpy and pandas, with lower bounds that both
acorn-julia's and sienna_ny's environments meet (tested on pandas 2.2.3 and 3.1.2). Reading acorn-julia's `.xlsx`
workbooks also needs openpyxl: install the `xlsx` extra (`uv add --editable "./genx-downscale[xlsx]"`).

## GenX input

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

## Modules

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

The siting rules are in `siting.py`'s docstring; `docs/design.md` records how they were chosen.

## Usage

A new run from a GenX solution, starting from sienna_ny's `test_run`:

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

Then set `RUN_NAME=<run>` and `TIMESERIES_DIR=<sienna_ny>/runs/<run>/time_series` in sienna_ny's `config.env` and
run `./run_simulation.sh` (`config.env` sets both, so values given on the command line are overwritten).

GenX has no line for the HTP and Linden VFT ties into New York City, so `ties` caps sienna_ny's `PJM_HTP_VFT` Source
at 0. For a sensitivity run, `--fixed-cap Source_PJM_HTP_VFT_81=975` sets it to 975 MW in every hour instead (660 MW
for HTP and 315 MW for Linden VFT, as PJM lists them), with the other Sources still following GenX.

To replace only a run's gas fleet, run `gas` on its own; it writes `thermal_config.csv` and its two reports. Each
command's `--help` (`build`, `gas`, `series`, `ties`, `goldbook`) gives its method and outputs. Data sources and
licenses are in `src/genx_downscale/data/README.md`.

## License

The code is under the MIT license (`LICENSE`). Files in `src/genx_downscale/data/` keep the licenses listed in
that directory's README.
