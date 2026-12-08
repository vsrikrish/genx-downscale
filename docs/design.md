# Design of the siting modules

Written on 2026-12-07, before `buses`, `cpa`, `siting`, `build` and `series` existed. For each kind of resource it gives
what acorn-julia does (`runs/mod_RE_mod_elec_iter0/construct_inputs.ipynb` and `src/python/`), what sienna_ny's
`test_run` contains, and the rule first proposed. Some of those proposals were replaced (storage and offshore wind,
for instance). The last four sections record Vivek Srikrishnan's decisions, a proposal for flexible demand, and the
rules added while implementing them; `siting.py`'s docstring states the rules as implemented.

Terms used below:
- A pool is named by its GenX zone and covers that zone's NYISO load zones: C&E covers C and E, G-I covers G, H and I,
  and each of the other six covers one NYISO zone.
- The least-cost case is Iter 0 (MGA = Results) of the inputs_p3 base study (`inputs_p3_base`), the solution in the
  case directory `genx_lc`.
- A CPA is a candidate project area in GenX's downscaling of new wind and solar; MGA is modeling to generate
  alternatives.

## What sienna_ny reads

| File (`config/gen/`) | Columns sienna_ny uses | GenX class |
|---|---|---|
| `thermal_config.csv` | Name, bus_id, zone, FuelType, UnitType, Pmin, Pmax, maxRamp10, HeatRateLM_1, HeatRateLM_0 | natural_gas (`gas.py`) |
| `nuclear_config.csv` | Name, bus_id, Pmin, Pmax, maxRamp10 | nuclear |
| `hydrogen_config.csv` | name, bus_id, zone, pmin, pmax, hydrogen_heat_rate, hydrogen_fuel_price | hydrogen |
| `pumped_config.csv` | name, bus_id, zone, power_mw, energy_mwh | pumped_hydro |
| `storage_config.csv` | Name, bus_id, zone, EndCap, EndEnergyCap (efficiency fixed at 0.92) | battery |
| `wind_config.csv`, `solar_upv_config.csv` | Name, bus_id, zone, Pmax (plus latitude, longitude for the series) | onshore_wind_*, offshore_wind, solar_* |
| `solar_dpv_config.csv` | Name, zone, Pmax (each unit's series, column Name of `solar_<year>.csv`, is subtracted from its zone's load) | distributed_generation, rooftop_pv |
| `hydro_config.csv` | Name, bus_id, zone, Pmax, is_small | hydro |

Wind, solar and hydro also need hourly series per unit (`wind_<year>.csv`, ...). Those come from weather, in a
separate repository still to be set up. The siting module will write the site list that repository reads: one row
per site with Name, class, NYISO zone, bus_id, latitude, longitude and Pmax (MW).

## Resources

**Storage (battery).** acorn-julia sends C&E at random to C or E and G-I to G. It places three random points inside
that NYISO zone's polygon, gives each a third of EndCap and EndEnergyCap, and assigns each to the nearest bus of any
type in the zone. test_run has 3 sites in each of A, B, C, E, F, J and K, and none in D or G. Proposed: each GenX
zone's battery capacity is split equally over a fixed number of sites placed at random, with a seed, across the
pool's NYISO zones. battery_moderate and battery_8hour_moderate stay separate units so that their duration survives.

**Hydrogen.** acorn-julia's `resource_mapping` puts hydrogen in "other", so it builds no hydrogen units. test_run has
one unit per NYISO zone at one bus (J at 81, K at 80), with a heat rate of 6.08 MMBtu/MWh and a fuel price of
$29.26/MMBtu, entered by hand. In the least-cost case all 10,870 MW of NY hydrogen is `retrofitngcc`, GenX's retrofit
of existing gas units (F 140, G-I 1,650, J 5,973, K 3,108 MW). Proposed: one unit per pool and technology. Retrofits
could sit at the buses of the gas units `gas.py` retires in the same pool, and new builds at a chosen bus per pool.
Heat rates and fuel prices would come from the GenX case's Thermal.csv and Fuels_data.csv.

**Pumped hydro.** acorn-julia drops it. test_run has A (bus 54, NIAGARA W, 240 MW) and F (bus 40, NEW SEATHED,
1,166.7 MW), each with 15.5 hours of energy, entered by hand; both equal the least-cost case. Proposed: GenX's EndCap
and EndEnergyCap per pool, at the bus of the existing plant in that pool (Lewiston in A, Blenheim-Gilboa in F), and an
error if GenX puts pumped hydro in a pool with no plant. sienna_ny's `bus_config.csv` has a bus 38 named GILBOA in
zone E, while the Gold Book lists Gilboa 1 to 4 in F; test_run uses bus 40.

**Nuclear.** acorn-julia keeps zone C's units by hand. test_run has Ginna, FitzPatrick and Nine Mile Point 1 and 2,
plus NewNuclear_G (bus 73, 3,104 MW) and NewNuclear_K (bus 80, 744 MW) with Pmin = 0.3 Pmax, from an undocumented
source. In the least-cost case GenX's existing nuclear (`nuclear_1`) equals the existing units: 581.3 MW in B (Ginna)
and 2,777 MW in C&E (FitzPatrick and Nine Mile Point 1 and 2). Proposed: existing nuclear matched to the existing
units by pool, as gas is, and new nuclear (`nuclear_nuclear_moderate`) as one unit per pool at a chosen bus, with
Pmin = 0.3 Pmax as in test_run.

**Distributed solar.** acorn-julia places `distributed_generation` at ten random points per zone. Its
`resource_mapping` puts rooftop PV (`respv`, `commpv`) in "other", so it is dropped; rooftop PV is 0 MW in the
least-cost case. test_run's distributed solar (8,971 MW) equals the least-cost case zone by zone. Proposed: both
classes, as sites spread over each pool.

**Utility solar and new onshore wind.** acorn-julia places existing capacity (`solar_photovoltaic`,
`onshore_wind_turbine`) at one random point per zone. New capacity comes from the CPA table: acorn-julia keeps CPAs in
New York (`state == 'New York'`), then only the first row of each cluster (`drop_duplicates(subset=['Resource',
'Zone'])`), so a whole cluster sits at one CPA. In the Mod_RE_Mod_Elec case that puts 5,523 MW of zone A utility PV at
one point. `iter == 1` is hard-coded, and acorn-julia has no step for new onshore wind. test_run's onshore wind exceeds
GenX's existing onshore wind in A, B, C&E, D, F and G-I, so it includes new wind, and acorn-julia's notebook did not
build it. test_run's utility solar equals the least-cost case in B, D, F, G-I and K, and its wind in B and F.

The CPA table repeats each cluster's EndCap on every one of its CPA rows, and `cpa_mw` gives each CPA's own capacity.
A cluster's CPA rows usually sum to about its EndCap: within 1% for 80% of the inputs_p3 clusters above 1 MW, but
more than 5% over for 13%, and up to 8.4 times for small clusters. In acorn-julia's Mod_RE_Mod_Elec table the zone A
cluster above has 5,532.7 MW of CPAs for 5,523.4 MW. The inputs_p3 base table holds every solution: its `iter` 0 is
the least-cost case, 1 to 30 are the Min solutions at Iter 1 to 30, and 31 to 60 the Max solutions at Iter 1 to 30
(iter = Iter + 30). This mapping comes from matching cluster EndCap between the two tables; we found no documentation
of it. Of the CPA rows on NY clusters, 10,765 of 60,616 lie in Pennsylvania, Massachusetts, Vermont or New Hampshire;
in the least-cost case they hold 6,376 of 31,878 MW of `cpa_mw`.

Proposed: one site per CPA, with Pmax = `cpa_mw` scaled so that the cluster sums to its EndCap. The sites at each bus
are then merged into one sienna_ny unit, whose coordinates for the weather series are the capacity-weighted centroid
of its sites. A GenX case directory without CPA output needs a fallback (see decisions).

**Offshore wind.** acorn-julia makes one point per GenX row: a random point in the zone, moved 10 to 40 km offshore
at a bearing of 125 to 145 degrees. Proposed: the same, unless a list of lease areas and their points of
interconnection is supplied, in which case each pool's capacity goes to the buses at those points.

**Large and small hydro.** acorn-julia uses GO-DEEEP's hydro plants and their weekly output (acorn-julia's
`data/hydro/godeeep-hydro/`), not GenX's hydro capacity. test_run's `hydro_config.csv` has one plant per GenX zone
whose Pmax equals GenX's conventional plus small hydro capacity in that zone in the least-cost case (A 2,436.0,
B 318.1, C&E 339.1, D 838.5, F 381.0, G-I 28.0 MW). Proposed: write `hydro_config.csv` from GenX's hydro capacity per
pool, as test_run's numbers suggest, keeping test_run's plants, buses and is_small flags (see decisions).

## Bus assignment

acorn-julia (`utils.py` `nearest_neighbor_lat_lon`) restricts candidates to buses in the site's zone. For wind and
utility solar (the default `PV_bus_only=True`) it also restricts them to PV buses (`BUS_TYPE == 2`); storage and
distributed solar use buses of any type. Within the zone it finds the nearest bus by Euclidean distance on
(longitude, latitude) in radians. Its other branch, unused by the notebook, uses scikit-learn's haversine metric but
passes (longitude, latitude), where scikit-learn expects (latitude, longitude). A site whose zone has no candidate bus
is skipped without a warning, so its capacity drops out.

Proposed: great-circle distance with the coordinates in the right order, candidates from sienna_ny's `bus_config.csv`
(busIdx, zone, xcoord, ycoord) within the site's NYISO zone, and an error when a zone has no candidate bus.

Random points inside zones need the NYISO load-zone polygons (acorn-julia's `NYISO_Load_Zone_Dissolved.shp`) and
geopandas. To avoid a geopandas dependency, sampling could instead draw from the bus coordinates of each zone, or the
polygons could be an optional extra.

## Decisions (Vivek Srikrishnan, 2026-12-07)

1. Units sit at bus coordinates, not at random points inside zone polygons.
2. Hydrogen goes to the locations of retired gas units, with either their heat rate or the value in sienna_ny's
   `FULL_SIMULATION.jl`. Where gas is not retired in a zone and GenX builds new hydrogen instead of retrofits, gas
   plants are sampled from the existing fleet for the plant parameters.
3. We have found that buses matter less than zones, since the interface limits are the main binding constraints.
4. Wind and solar clusters can be allocated in proportion to the resources at the zone's buses, or evenly over them;
   each CPA going to its nearest bus also works.
5. CPAs outside New York are dropped.
6. Rooftop PV counts as distributed solar.
7. Hydro is scaled to GenX's capacity per pool.
8. Luan Brito built test_run's GenX-derived configs; which GenX solution they came from is not known.
9. Pumped hydro in F stays at bus 40, as in test_run; which of F's buses it uses matters little.

## Decisions (Vivek Srikrishnan, 2026-12-08)

1. Hydrogen units use a heat rate of 6.08 MMBtu/MWh, the value in `FULL_SIMULATION.jl`'s commented-out parameters
   and in test_run. The file's header comment gives 6.38 MMBtu/MWh for combined cycle.
2. Gas units stay retired whole, so a pool's gas capacity can differ from GenX's (least-cost case: F has 284 MW more
   than GenX, J 352 MW less, and B none of GenX's 16 MW). GenX does not compute capital costs for individual units,
   so the difference is accepted.
3. Biomass (171 MW in the least-cost case) is left out because it is small.
4. Flexible demand (1,219 MW in the least-cost case) needs a plan; see the proposal below. Later the same day: it
   will be a virtual battery (item 3 below), built on a later fork of sienna_ny, not this one.

## Flexible demand (proposal; virtual battery chosen, for a later fork)

In the least-cost case, New York's flexible demand is 1,200 MW of light-duty EV charging (`trans_light_duty_1`) and
19 MW of residential water heating (`res_water_heat_1`); the other three flexible-demand technologies (residential
and commercial space heating and cooling, commercial water heating) are zero. All of it is existing capacity that
GenX left unchanged (StartCap = EndCap).

1. Get GenX's flexible-demand inputs, which the local copies of the case lack: each resource's
   `Max_Flexible_Demand_Delay`, `Max_Flexible_Demand_Advance` and `Flexible_Demand_Energy_Eff`, and its hourly
   profile from `Generators_variability.csv`.
2. Check whether sienna_ny's load already includes this demand. GenX's flexible demand only moves demand between
   hours, so its baseline profile is part of `Demand_data.csv` (PowerGenome adds it to the regional load).
   sienna_ny's load includes `load_ev` (scaled by 0.2166 in test_run). If the scaled EV energy matches GenX's EV
   energy, sienna_ny already has this demand, and only its timing needs to become flexible.
3. PowerSimulations 0.33.5 has no formulation that shifts load in time: StaticPowerLoad is fixed, and
   PowerLoadInterruption and PowerLoadDispatch curtail load at a cost. Flexible demand could be represented in two
   ways:
   - A virtual battery per zone, written to `storage_config.csv` and sited as storage is. Its power is the flexible
     capacity, its energy that times the maximum delay, its efficiency GenX's, and its state of charge returns to the
     starting value at the end of each simulation step (each day's problem). This needs two changes to sienna_ny: a
     per-unit storage efficiency in place of the fixed 0.92, and an end-of-step energy target for these units only.
     The battery limits only the energy deferred at any time. It does not limit how long each MWh waits, or how much
     demand is deferred in an hour, which GenX caps at that hour's flexible demand (the profile in step 1).
   - A custom PowerSimulations formulation with GenX's flexible-demand constraints. It reproduces GenX's
     representation but needs a new device model in sienna_ny.
4. Run one year with flexible demand and the same year without it, and compare load shedding and hydrogen use.

## Rules added while implementing (not yet reviewed)

- Wind and solar placed from CPAs keep the capacity-weighted centroid of their cluster's CPAs at each bus as
  coordinates for the weather series, instead of the bus's.
- With CPA output, each CPA goes to its nearest bus in its pool. Clusters with no CPA in New York, existing wind and
  solar, and offshore wind (GenX's CPA table has no offshore clusters) are spread in proportion to the reference
  run's capacity of that kind in the pool, or evenly where it has none. Offshore wind therefore sits at onshore bus
  coordinates, and a weather-based series for it needs offshore points.
- Storage and distributed solar are split across a pool's NYISO zones by baseline load, each zone's share at its
  largest-load bus. Battery technologies stay separate units, so each keeps its duration.
- New hydrogen, and retrofits in a pool where no gas retires, go to gas units sampled from the pool's existing fleet:
  units of the hydrogen technology's type (combined cycle, or combustion turbines and jet engines), else any gas
  unit. This samples for all new hydrogen, including in pools where gas retires; decision 2 of 2026-12-07 sampled
  only where no gas retires. In a pool with no gas units, the capacity is split by zone load. Every hydrogen unit has
  a heat rate of 6.08 MMBtu/MWh (decision of 2026-12-08). `--hydrogen-heat-rate plant` gives each unit the
  capacity-weighted heat rate of the gas units at its bus, or, in a pool with no gas units, of units sampled
  elsewhere in New York.
- Existing nuclear units are retired oldest first, by Gold Book in-service date, to GenX's existing nuclear in the
  pool. New nuclear goes to the bus of the pool's oldest kept nuclear unit, else the pool's largest-load bus;
  `--nuclear-bus POOL=BUS` chooses another.

