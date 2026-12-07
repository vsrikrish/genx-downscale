# genx-downscale

Downscale a GenX capacity-expansion solution for New York to the inputs of a
[sienna_ny](https://github.com/britols/sienna_ny) production-cost run.

GenX plans capacity for eight New York zones (two of them, C&E and G-I, combine NYISO load zones). sienna_ny dispatches
individual units at the buses of a reduced NYgrid network. This package covers the capacity side of that translation
(which units a run has, their size, zone and bus) and the hourly limits on sienna_ny's interconnect Sources. Hourly
series that depend on weather (wind and solar capacity factors, hydro, load) are to come from a separate repository,
which will read the site lists that the planned siting module writes.

It follows acorn-julia's coupling of GenX to ACORN ([srikrishnan-lab/acorn-julia](https://github.com/srikrishnan-lab/acorn-julia),
`src/python/prepare_inputs.py` and the `runs/*/construct_inputs.ipynb` notebooks), with these differences:
- every random step takes a seed;
- every GenX technology has a named class, and an unknown one is an error (acorn-julia's `resource_mapping` puts
  hydrogen, rooftop PV and three of GenX's five flexible-demand technologies in "other", and its notebook builds no
  inputs from these or from its water_heating and transportation classes);
- gas units are retired oldest first, by NYISO Gold Book in-service date, across each GenX zone (C&E and G-I as one
  pool each). acorn-julia retires the highest-cost units after splitting the combined zones by existing gas capacity;
  both are available (`--method highest_cost_first`, `--split-combined`);
- it reads a GenX case directory as well as the combined table of an MGA (modeling to generate alternatives) study.

## Install

As a submodule of sienna_ny, from the sienna_ny root:

```
git submodule add <url of this repository> genx-downscale
uv add --editable ./genx-downscale
```

On its own: `uv sync`, then `uv run pytest`. The package needs numpy and pandas, with lower bounds that both
acorn-julia's and sienna_ny's environments meet (tested on pandas 2.2.3 and 3.1.2). Reading acorn-julia's `.xlsx`
workbooks also needs openpyxl: install the `xlsx` extra (`uv add --editable "./genx-downscale[xlsx]"`).

## GenX input

`gas` takes `--genx`, either

- a GenX case directory, whose `results/capacity.csv` holds one solution (e.g. the least-cost run), or
- an MGA study's combined table (`MGA_Combined_Results/combined_capacity_multIter_p3.csv`, or one of acorn-julia's
  `Combined_Capacity_*.xlsx` workbooks), with the solution chosen by `--case-id`, or by `--iter` and `--mga`
  (`Min`, `Max`, or `Results` for the least-cost run at `--iter 0`).

`ties` takes a GenX case directory and reads its `results/flow.csv`, `results/power_balance.csv`,
`system/Network.csv` and `system/Demand_data.csv`.

## Modules

| Module | Writes | Status |
|---|---|---|
| `genx` | (reader) one table of NY resources with class and capacity | done |
| `zones` | (constants) GenX zones and the NYISO zones each covers | done |
| `gas` | `config/gen/thermal_config.csv`, with a matching report and a list of retired units | done |
| `goldbook` | `data/goldbook_<year>_in_service.csv` from the Gold Book's Table III-2 | done |
| `ties` | `tie_limits_<label>.csv` (hourly import and export caps per interconnect Source), `genx_day_map_<label>.csv` and `tie_limits_<label>_summary.csv`; `--label` defaults to `--year` | done |
| `sienna` | (reader) Sources and net load of a sienna_ny run | done |
| storage, hydrogen, pumped hydro, nuclear | their `config/gen/*_config.csv` | planned |
| wind and solar sites, bus assignment | `wind_config.csv`, `solar_upv_config.csv`, `solar_dpv_config.csv` with coordinates | planned |

`docs/design.md` sets out the rules proposed for the planned modules and the decisions they need.

## Usage

```
python -m genx_downscale.gas --genx <GenX case dir> \
    --fuel-prices <sienna_ny>/time_series/fuelPriceWeekly_2023.csv \
    --out <sienna_ny>/runs/<run>/config/gen/thermal_config.csv

python -m genx_downscale.ties --genx <GenX case dir> --run <sienna_ny>/runs/<run> \
    --timeseries <sienna_ny>/time_series/historical --year 1983 --norm-peak 31500 \
    --out-dir <sienna_ny>/time_series/historical
```

Each command's docstring (`python -m genx_downscale.gas --help`, and likewise `goldbook` and `ties`) gives its method
and outputs. Data sources and licenses are in `src/genx_downscale/data/README.md`.

## License

The code is under the MIT license (`LICENSE`). Files in `src/genx_downscale/data/` keep the licenses listed in
that directory's README.
