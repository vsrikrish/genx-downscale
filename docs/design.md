# Design of the remaining modules

Status 2026-12-07. Done: `genx`, `zones`, `gas`, `goldbook`, `ties`, `sienna`. This note covers the modules still to
write: storage, hydrogen, pumped hydro, nuclear, wind and solar sites, and bus assignment. For each it gives what
acorn-julia does (`runs/mod_RE_mod_elec_iter0/construct_inputs.ipynb` and `src/python/`), what sienna_ny's `test_run`
contains, and a proposed rule. The last section lists the decisions still open.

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

## Decisions still open

1. Random points inside zone polygons (needs geopandas and the shapefile) or sites at bus coordinates.
2. Hydrogen: retrofit units at the buses of retired gas units in the same pool, or one chosen bus per pool (and
   which). Where the heat rate comes from: the GenX inputs (not in the local case directory), test_run's 6.08
   MMBtu/MWh, or the 6.38 MMBtu/MWh in a comment in sienna_ny's `FULL_SIMULATION.jl`.
3. New nuclear: which bus in G-I and in K (test_run used 73 and 80).
4. Utility solar and onshore wind for a GenX case directory without CPA output: spread each cluster over the pool's
   buses, or require CPA output.
5. CPAs outside New York: drop them, as acorn-julia does, or keep their capacity at a bus in their pool.
6. Rooftop PV (`respv`, `commpv`): include in distributed solar (proposed) or leave out as acorn-julia does.
7. Hydro: scale `hydro_config.csv` to GenX's hydro per pool, as test_run's numbers suggest, or keep sienna_ny's plants
   as they are.
8. Who built test_run's GenX-derived configs, and from which GenX solution. Its distributed solar, pumped hydro, hydro
   and existing nuclear equal the least-cost case, and so do its utility solar in B, D, F, G-I and K and its wind in B
   and F. Its hydrogen (J 6,855 MW, K 2,567 MW), new nuclear and storage match no zone of any GenX solution we have
   (the nine inputs_p3 MGA tables, the least-cost results, acorn-julia's three Combined_Capacity workbooks).
