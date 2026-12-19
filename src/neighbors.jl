# ISO-NE, PJM and IESO as load and generators on their external buses, for ACORN's "neighbors": "nodes" option. The
# method is in the docstring of `build_neighbors`.

"""
The region of each GenX neighbor zone: NENG_Rest (1) is ISONE, PJM_East (10) and PJM_Rest (11) keep their names, and
IESO (13) is IESO.
"""
const NEIGHBOR_ZONES = Dict(1 => "ISONE", 10 => "PJM_East", 11 => "PJM_Rest", 13 => "IESO")
"""
Each region's external buses in ACORN's network, in the order the files list them; a bus's zone in bus_config.csv is
its region. PJM_East has Branchburg (124) and Linden (125), and PJM_Rest Juniata (132), Homer City (134) and East
Towanda (138).
"""
const NEIGHBOR_BUSES = ["ISONE" => [21, 29, 35], "IESO" => [100, 102, 103], "PJM_East" => [124, 125],
                        "PJM_Rest" => [132, 134, 138]]
"""The column of ACORN's weekly fuel prices that each region's gas units take by default: New York's zone K gas price in
ISO-NE and its zones A-E price in the other regions (`fuel_column`)."""
const NEIGHBOR_GAS_COLUMN = Dict("ISONE" => "NG_K", "PJM_East" => "NG_A2E", "PJM_Rest" => "NG_A2E", "IESO" => "NG_A2E")
"""The column of ACORN's weekly fuel prices that each region's coal units take by default: New York's coal price."""
const NEIGHBOR_COAL_COLUMN = "coal_NY"

"""
    fuel_column(fuel_columns, region, fuel)

The column of ACORN's weekly fuel prices for `region`'s units burning `fuel` ("gas" or "coal"): the one `fuel_columns`
gives for the region and fuel, or else the default (`NEIGHBOR_GAS_COLUMN` or `NEIGHBOR_COAL_COLUMN`). A given column
can be one of the GenX case's fuel names when ACORN's weekly fuel prices include the case's prices.
"""
function fuel_column(fuel_columns, region, fuel)
    given = get(get(fuel_columns, region, Dict{String,Any}()), fuel, nothing)
    given === nothing || return String(given)
    return fuel == "gas" ? NEIGHBOR_GAS_COLUMN[region] : NEIGHBOR_COAL_COLUMN
end

"""Check `fuel_columns` (`build_neighbors`): it is an error if it names a region other than ISONE, IESO, PJM_East or
PJM_Rest, a fuel other than "gas" or "coal", or a column that is blank or not a string."""
function check_fuel_columns(fuel_columns)
    regions = first.(NEIGHBOR_BUSES)
    for (region, columns) in fuel_columns
        region in regions || throw(ArgumentError("fuel_columns names $(repr(region)), which is not a region; the " *
                                                 "regions are $(join(regions, ", "))"))
        for (fuel, column) in columns
            fuel in ("gas", "coal") || throw(ArgumentError("fuel_columns gives $region a column for " *
                                                           "$(repr(fuel)); the fuels are \"gas\" and \"coal\""))
            column isa AbstractString && !isempty(strip(column)) ||
                throw(ArgumentError("fuel_columns gives $region's $fuel the column $(repr(column)), not a name"))
        end
    end
end
"""The GenX zone names that begin a neighbor resource's name."""
const NEIGHBOR_PREFIX = r"^(NENG_Rest|PJM_East|PJM_Rest|IESO)_"
"""
Thermal technologies: (pattern found in the technology name, (UnitType, FuelType, heat rate in MMBtu/MWh, fuel price
column, constant marginal cost COST_1 in \$/MWh)), tried in order. The columns "gas" and "coal" stand for the region's
gas and coal columns (`fuel_column`), and `nothing` for none. Hydrogen and nuclear units have no heat rate, fuel price
column or cost here (`nothing`); `build_neighbors` takes each one's heat rate from its GenX resource. A hydrogen unit's
COST_1 is that heat rate times the GenX case's hydrogen price (`hydrogen_costs`; docs/design.md, "Neighbors' hydrogen"),
and a nuclear unit's is GenX's fuel price times heat rate plus variable O&M, as for New York's (`nuclear_costs`). The
other values are not GenX's: they are those of neighbors.py, the script `build_neighbors` ports (written for a set of
test runs), which does not give their source.
"""
const NEIGHBOR_THERMAL = [
    (r"naturalgas_hframe_cc_95_ccs", ("Combined Cycle CCS", "Natural Gas", 7.5, "gas", 0.0)),
    (r"naturalgas_hframe_cc", ("Combined Cycle", "Natural Gas", 6.4, "gas", 0.0)),
    (r"natural_gas_fired_combined_cycle", ("Combined Cycle", "Natural Gas", 7.2, "gas", 0.0)),
    (r"naturalgas_fframe_ct", ("Combustion Turbine", "Natural Gas", 9.7, "gas", 0.0)),
    (r"natural_gas_fired_combustion_turbine", ("Combustion Turbine", "Natural Gas", 10.5, "gas", 0.0)),
    (r"natural_gas_steam_turbine", ("Steam Turbine", "Natural Gas", 10.5, "gas", 0.0)),
    (r"conventional_steam_coal", ("Steam Turbine", "Coal", 10.2, "coal", 0.0)),
    (r"^nuclear"i, ("Nuclear", "Uranium", nothing, nothing, nothing)),
    (r"biomass", ("Steam Turbine", "Biomass", 13.5, nothing, 35.0)),
    (r"hydrogen_.*_ct", ("Combustion Turbine", "Hydrogen", nothing, nothing, nothing)),
    (r"hydrogen_.*_cc", ("Combined Cycle", "Hydrogen", nothing, nothing, nothing)),
]
"""The labels of thermal FuelTypes and UnitTypes in the names of the units that `merge_thermal` writes, such as
ISONE_gas_cc_21. A FuelType's label is also its kind of resource for capacity credits (`neighbor_kind`)."""
const NEIGHBOR_FUEL_LABEL = Dict("Natural Gas" => "gas", "Coal" => "coal", "Uranium" => "nuclear",
                                 "Biomass" => "biomass", "Hydrogen" => "hydrogen")
const NEIGHBOR_TYPE_LABEL = Dict("Combined Cycle" => "cc", "Combined Cycle CCS" => "cc_ccs",
                                 "Combustion Turbine" => "ct", "Steam Turbine" => "st", "Nuclear" => "nuclear")
"""The (FuelType, UnitType) pairs that `merge_thermal` merges under another UnitType: gas steam units, a small share of
the gas fleet with the heat rate of the turbines, join the gas combustion turbines."""
const MERGED_UNIT_TYPE = Dict(("Natural Gas", "Steam Turbine") => "Combustion Turbine")
merged_unit_type(fuel, unit_type) = get(MERGED_UNIT_TYPE, (String(fuel), String(unit_type)), String(unit_type))
"""Thermal columns that `merge_thermal` sums (capacity and ramps) and averages weighted by Pmax (heat rates and
costs); it takes every other column from the group's first unit."""
const MERGED_SUM = ("Pmax", "Pmin", "maxRampAgc", "maxRamp10", "maxRamp30", "maxRamp60")
const MERGED_MEAN = ("HeatRateLM_1", "HeatRateLM_0", "HeatRateLM_R2", "HeatRateQM_2", "HeatRateQM_1", "HeatRateQM_0",
                     "HeatRateQM_R2", "heat_rate", "COST_1")

"""Wind and solar technologies: (pattern found in the technology name, technology for the capacity factors)."""
const NEIGHBOR_RENEWABLE = [(r"offshore", "offshore_wind"), (r"landbasedwind|onshore_wind", "onshore_wind"),
                            (r"utilitypv|solar_photovoltaic", "utility_pv"),
                            (r"distributed_generation", "distributed_pv")]
const NEIGHBOR_HYDRO = r"conventional_hydroelectric|small_hydroelectric"
const NEIGHBOR_STORAGE = r"batter|pumped_storage"

"""The value of the first (pattern, value) pair whose pattern occurs in `technology`, or `nothing`."""
function first_match(technology::AbstractString, table)
    for (pattern, value) in table
        occursin(pattern, technology) && return value
    end
    return nothing
end

"""The kinds of resource that `neighbor_kind` gives, for capacity credits (`FirmCapacity`)."""
const NEIGHBOR_KINDS = Tuple(sort([collect(values(NEIGHBOR_FUEL_LABEL)); ["wind", "solar", "hydro", "storage"]]))

"""
    neighbor_kind(technology)

The kind of a neighbor technology for capacity credits (`FirmCapacity`): "nuclear", "gas", "hydrogen", "biomass" or
"coal" for a thermal technology (by its FuelType in `NEIGHBOR_THERMAL`), "wind" or "solar" (`NEIGHBOR_RENEWABLE`;
distributed PV is solar), "hydro" (`NEIGHBOR_HYDRO`) or "storage" (`NEIGHBOR_STORAGE`, pumped storage included),
matched in the order `build_neighbors` matches them; `nothing` for a technology that `build_neighbors` leaves out.
"""
function neighbor_kind(technology::AbstractString)
    t = first_match(technology, NEIGHBOR_THERMAL)
    t === nothing || return NEIGHBOR_FUEL_LABEL[t[2]]
    r = first_match(technology, NEIGHBOR_RENEWABLE)
    r === nothing || return endswith(r, "wind") ? "wind" : "solar"
    occursin(NEIGHBOR_HYDRO, technology) && return "hydro"
    occursin(NEIGHBOR_STORAGE, technology) && return "storage"
    return nothing
end

"""The FuelType of the combustion turbines that `build_neighbors` adds for each fuel of `FirmCapacity`."""
const ADDED_FUEL_TYPE = Dict("gas" => "Natural Gas", "hydrogen" => "Hydrogen", "rng" => "rng")
"""The heat rate (MMBtu/MWh) of the added combustion turbines: `NEIGHBOR_THERMAL`'s for a new F-frame gas turbine."""
const ADDED_HEAT_RATE = first_match("naturalgas_fframe_ct", NEIGHBOR_THERMAL)[3]

"""The name of a combustion turbine that `build_neighbors` adds to a region at bus `bus` to meet its `FirmCapacity`,
such as IESO_added_gas_ct_102."""
added_unit_name(region, fuel, bus) = "$(region)_added_$(fuel)_ct_$(bus)"

"""A row of thermal_config.csv for a neighbor's unit of `P` MW at bus `bus`, with heat rate `rate` (MMBtu/MWh),
constant cost `cost` (\$/MWh) and fuel price column `column` (`nothing` for none), no minimum output, and ramps that
cover its range in 10 minutes. `floor` holds a nuclear unit's output floors (practice and engineering)."""
function thermal_row(name, region, zone, bus, lat, lon, unit, fuel, P, rate, cost, column; floor=nothing)
    return (Name=name, PTID=-1, zone=zone, UnitType=unit, FuelType=fuel, Latitude=lat, Longitude=lon, Pmax=P,
            Pmin=0.0, maxRampAgc=P / 10, maxRamp10=P, maxRamp30=P, maxRamp60=P, HeatRateLM_1=rate, HeatRateLM_0=0.0,
            HeatRateLM_R2=0.0, HeatRateQM_2=0.0, HeatRateQM_1=0.0, HeatRateQM_0=0.0, HeatRateQM_R2=0.0, useQM=0,
            fid=-1, bus_id=bus, HubDist=0.0, starttime="10m", heat_rate=rate, COST_1=cost, region=region,
            fuel_price_column=something(column, ""), floor_practice=floor === nothing ? missing : floor.practice,
            floor_engineering=floor === nothing ? missing : floor.engineering)
end

"""
    FirmCapacity(region, requirement_mw, credit; credit_mw=Dict(), fuel="gas", fuel_price=nothing)
    FirmCapacity(region, settings::AbstractDict)

A neighbor region's capacity requirement, which `build_neighbors` meets by adding combustion turbines
(`firm_additions`). `requirement_mw` is the capacity credit (MW) the region needs in every season. `credit` maps each
season, such as "summer" and "winter", to the credit of each kind of resource (`neighbor_kind`) as a fraction of its
capacity (for storage, its power). `credit_mw` maps a season to kinds credited with a fixed MW instead, whatever the
solution's capacity: a resource whose output ACORN takes from observed generation, such as IESO's hydro, or one outside
the solution, such as imports. A kind named in `credit_mw` gets that MW in place of the credit for the solution's
capacity of that kind; any other name, such as imports, adds its MW to the region's credit. Each season needs a credit
for "gas", which the added turbines take whatever their fuel.

The added turbines burn `fuel`: "gas" (natural gas, at the region's weekly gas price, `fuel_column`),
"hydrogen" (FuelType Hydrogen, at a constant cost: the heat rate times `fuel_price` in \$/MMBtu, or times the GenX
case's hydrogen price without it) or "rng" (renewable natural gas, FuelType rng, at a constant cost, which needs
`fuel_price`). From NY-Energy-Transition/ACORN.jl#71 on, ACORN counts the rng turbines' CO2 as biogenic.
It counts the hydrogen turbines' fuel as it does GenX's hydrogen units': as hydrogen, with no CO2, or as rng when
ACORN's option hydrogen_fuel is "rng".

The Dict form takes the keys requirement_mw, credit, credit_mw (optional), fuel (optional) and fuel_price (optional),
as a TOML or JSON table gives them.
"""
struct FirmCapacity
    region::String
    requirement_mw::Float64
    credit::Dict{String,Dict{String,Float64}}
    credit_mw::Dict{String,Dict{String,Float64}}
    fuel::String
    fuel_price::Union{Nothing,Float64}
    function FirmCapacity(region, requirement_mw, credit; credit_mw=Dict(), fuel="gas", fuel_price=nothing)
        region = String(region)
        what = "$region's capacity requirement"
        region in first.(NEIGHBOR_BUSES) ||
            throw(ArgumentError("$what: $region is not a neighbor region ($(join(first.(NEIGHBOR_BUSES), ", ")))"))
        haskey(ADDED_FUEL_TYPE, fuel) ||
            throw(ArgumentError("$what: fuel is \"gas\", \"hydrogen\" or \"rng\", not $(repr(fuel))"))
        fuel == "rng" && fuel_price === nothing &&
            throw(ArgumentError("$what: the fuel \"rng\" needs fuel_price, in \$/MMBtu"))
        fuel == "gas" && fuel_price !== nothing &&
            throw(ArgumentError("$what: gas takes the region's weekly gas price, not fuel_price"))
        fuel_price === nothing || fuel_price >= 0 || throw(ArgumentError("$what: fuel_price is negative"))
        nested(x) = Dict{String,Dict{String,Float64}}(String(s) => Dict{String,Float64}(String(k) => Float64(v)
                                                                                       for (k, v) in c) for (s, c) in x)
        credit, credit_mw = nested(credit), nested(credit_mw)
        isempty(credit) && throw(ArgumentError("$what has no seasons of credit"))
        for (season, c) in credit
            unknown = sort(collect(setdiff(keys(c), NEIGHBOR_KINDS)))
            isempty(unknown) || throw(ArgumentError("$what: the $season credit names $(join(unknown, ", ")); the " *
                                                    "kinds of resource are $(join(NEIGHBOR_KINDS, ", "))"))
            haskey(c, "gas") || throw(ArgumentError("$what: the $season credit has none for gas, which the added " *
                                                    "turbines take"))
            all(v -> 0 <= v <= 1, values(c)) && c["gas"] > 0 ||
                throw(ArgumentError("$what: the $season credits must lie in [0, 1], and gas's above 0"))
        end
        extra = setdiff(keys(credit_mw), keys(credit))
        isempty(extra) || throw(ArgumentError("$what: credit_mw has seasons that credit lacks: $(join(extra, ", "))"))
        for (season, c) in credit_mw
            cased = sort([k for k in keys(c) if !(k in NEIGHBOR_KINDS) && lowercase(k) in NEIGHBOR_KINDS])
            isempty(cased) || throw(ArgumentError("$what: credit_mw names $(join(cased, ", ")) in $season; the kinds " *
                                                  "of resource are lowercase"))
        end
        all(v >= 0 for c in values(credit_mw) for v in values(c)) ||
            throw(ArgumentError("$what: credit_mw is negative"))
        requirement_mw > 0 || throw(ArgumentError("$what: requirement_mw must be positive"))
        return new(region, Float64(requirement_mw), credit, credit_mw, String(fuel),
                   fuel_price === nothing ? nothing : Float64(fuel_price))
    end
end
function FirmCapacity(region, d::AbstractDict)
    unknown = setdiff(String.(collect(keys(d))), ("requirement_mw", "credit", "credit_mw", "fuel", "fuel_price"))
    isempty(unknown) || throw(ArgumentError("$region's capacity requirement: unknown keys $(join(unknown, ", "))"))
    haskey(d, "requirement_mw") && haskey(d, "credit") ||
        throw(ArgumentError("$region's capacity requirement needs requirement_mw and credit"))
    return FirmCapacity(region, d["requirement_mw"], d["credit"]; credit_mw=get(d, "credit_mw", Dict()),
                        fuel=get(d, "fuel", "gas"), fuel_price=get(d, "fuel_price", nothing))
end

"""
    firm_credit(portfolio, firm)

The capacity credit (MW) of `firm.region`'s resources in `portfolio` (as `neighbor_portfolio` gives it) in each
season of `firm` (a `FirmCapacity`), as a Dict from season to MW: each kind's capacity times its credit, or its fixed
credit_mw. Technologies that `build_neighbors` leaves out get no credit. It is an error if the region has a kind with
neither a credit nor a credit_mw in some season.
"""
function firm_credit(portfolio::AbstractDataFrame, firm::FirmCapacity)
    rows = portfolio[portfolio.region .== firm.region, :]
    kinds = neighbor_kind.(rows.technology)
    out = Dict{String,Float64}()
    for (season, factor) in firm.credit
        fixed = get(firm.credit_mw, season, Dict{String,Float64}())
        total = foldl(+, values(fixed); init=0.0)
        for (kind, mw) in zip(kinds, rows.mw)
            (kind === nothing || haskey(fixed, kind)) && continue
            haskey(factor, kind) ||
                throw(ArgumentError("$(firm.region) has $kind capacity, but its capacity requirement gives no " *
                                    "$season credit for $kind"))
            total += factor[kind] * mw
        end
        out[season] = total
    end
    return out
end

"""
    firm_additions(portfolio, firm)

The capacity (MW, rounded up to a whole MW) of the combustion turbines that `firm.region` needs for its credit
(`firm_credit`) to reach `firm.requirement_mw` in every season, each MW credited at the season's credit for gas: the
largest over the seasons of the shortfall divided by that credit, or 0 without a shortfall.
"""
function firm_additions(portfolio::AbstractDataFrame, firm::FirmCapacity)
    credit = firm_credit(portfolio, firm)
    need = maximum(max(0.0, firm.requirement_mw - credit[s]) / firm.credit[s]["gas"] for s in keys(credit))
    return ceil(need)
end

"""
    neighbor_shares(grid_dir)

Each region's share of load and capacity at each of its external buses: columns region, bus_id and share. A bus's
share is its tie rating over the sum of its region's. The tie rating is the summed rating_A of the AC branches in
service between the bus and New York's buses, plus the Pmax of the links in hvdc_config.csv that end at it, whatever
their status. Buses whose tie rating is 0 are left out.
"""
function neighbor_shares(grid_dir::AbstractString)
    branch = read_table(joinpath(grid_dir, "branch_config.csv"))
    branch = branch[branch.status .== 1, :]
    hvdc = read_table(joinpath(grid_dir, "hvdc_config.csv"))
    external = Set(b for (_, buses) in NEIGHBOR_BUSES for b in buses)
    from, to = branch[!, "from"], branch[!, "to"]
    region, bus, rating = String[], Int[], Float64[]
    for (r, buses) in NEIGHBOR_BUSES, k in buses
        ac = ((from .== k) .& .!in(external).(to)) .| ((to .== k) .& .!in(external).(from))
        link = (hvdc.from_bus .== k) .| (hvdc.to_bus .== k)
        push!(region, r)
        push!(bus, k)
        push!(rating, np_sum(branch.rating_A[ac]) + np_sum(hvdc.Pmax[link]))
    end
    share = rating ./ group_transform_sum(region, rating)
    keep = share .> 0
    return DataFrame(region=region[keep], bus_id=bus[keep], share=share[keep])
end

"""
    with_bus_shares(shares, path)

`shares` (as `neighbor_shares` gives them), except that each region listed in the table at `path` takes the table's
shares. The table has columns region, bus_id and share. Each listed region's shares must be at least 0 and sum to 1,
and each bus must be one of the region's external buses (`NEIGHBOR_BUSES`) and appear once; a region's buses missing
from the table, and those with share 0, are left out. The rows keep `neighbor_shares`' order.
"""
function with_bus_shares(shares::AbstractDataFrame, path::AbstractString)
    t = read_table(path; types=Dict("region" => String))
    issubset(["region", "bus_id", "share"], names(t)) ||
        throw(ArgumentError("$path: expected columns region, bus_id and share, found $(join(names(t), ", "))"))
    buses = Dict(NEIGHBOR_BUSES)
    given = Dict{Tuple{String,Int},Float64}()
    for r in eachrow(t)
        region, b, s = r.region, Int(r.bus_id), Float64(r.share)
        haskey(buses, region) ||
            throw(ArgumentError("$path: unknown region $region; the regions are $(join(first.(NEIGHBOR_BUSES), ", "))"))
        b in buses[region] ||
            throw(ArgumentError("$path: bus $b is not one of $region's external buses ($(join(buses[region], ", ")))"))
        haskey(given, (region, b)) && throw(ArgumentError("$path: $region's bus $b is listed twice"))
        isfinite(s) && s >= 0 || throw(ArgumentError("$path: $region's bus $b has share $s"))
        given[(region, b)] = s
    end
    listed = Set(first.(keys(given)))
    for region in listed
        total = sum(s for ((r, _), s) in given if r == region)
        isapprox(total, 1; atol=1e-6) || throw(ArgumentError("$path: $region's shares sum to $total, not 1"))
    end
    region, bus, share = String[], Int[], Float64[]
    for (r, bs) in NEIGHBOR_BUSES, b in bs
        s = if r in listed
            get(given, (r, b), 0.0)
        else
            i = findfirst((shares.region .== r) .& (shares.bus_id .== b))
            i === nothing ? 0.0 : Float64(shares.share[i])
        end
        s > 0 || continue
        push!(region, r)
        push!(bus, b)
        push!(share, s)
    end
    return DataFrame(; region, bus_id=bus, share)
end

"""
    case_hydrogen_price(case_dir)

The hydrogen price (\$/MMBtu) of the GenX case in `case_dir`, from the hydrogen column of system/Fuels_data.csv. The
file's first row (Time_Index 0) holds each fuel's CO2 emissions intensity rather than a price, and is skipped. It is
an error if the price is missing or changes over time.
"""
function case_hydrogen_price(case_dir::AbstractString)
    path = joinpath(case_dir, "system", "Fuels_data.csv")
    fuels = read_table(path)
    "hydrogen" in names(fuels) ||
        throw(ArgumentError("$path has no hydrogen column, for the price of the neighbors' hydrogen units"))
    price = unique(float_column(fuels.hydrogen)[to_int_or_missing.(fuels.Time_Index) .!= 0])
    length(price) == 1 && !ismissing(only(price)) ||
        throw(ArgumentError("$path: the hydrogen price is not one number over time ($(join(price, ", ")))"))
    return only(price)
end

"""
    hydrogen_costs(case_dir, units)

The heat rate (MMBtu/MWh) and COST_1 (\$/MWh) of each hydrogen unit in `units`, a list of (region, technology) pairs
as `neighbor_portfolio` names them, from the GenX case in `case_dir`: a Dict from each pair to (heat rate, COST_1).
The heat rate is the resource's Heat_Rate_MMBTU_per_MWh in resources/Thermal.csv. COST_1 is that heat rate times the
case's hydrogen price in \$/MMBtu (`case_hydrogen_price`). ACORN prices New York's hydrogen units the same way
(hydrogen_heat_rate times hydrogen_fuel_price, with no variable O&M). It is an error if the price is missing or
changes over time, or if a unit has no heat rate.
"""
function hydrogen_costs(case_dir::AbstractString, units)
    price = case_hydrogen_price(case_dir)
    path = joinpath(case_dir, "resources", "Thermal.csv")
    thermal = read_table(path)
    zone, rate = to_int_or_missing.(thermal.Zone), float_column(thermal.Heat_Rate_MMBTU_per_MWh)
    rates = Dict((NEIGHBOR_ZONES[z], replace(string(r), NEIGHBOR_PREFIX => "")) => h
                 for (r, z, h) in zip(thermal.Resource, zone, rate) if !ismissing(z) && haskey(NEIGHBOR_ZONES, z))
    out = Dict{Tuple{String,String},Tuple{Float64,Float64}}()
    for (region, technology) in units
        h = get(rates, (region, technology), missing)
        ismissing(h) && throw(ArgumentError("$path gives no heat rate for $region's $technology"))
        out[(region, technology)] = (h, h * price)
    end
    return out
end

"""
    nuclear_costs(case_dir, units)

The heat rate (MMBtu/MWh) and COST_1 (\$/MWh) of each nuclear unit in `units`, a list of (region, technology) pairs as
`neighbor_portfolio` names them, from its resource in resources/Thermal.csv of the GenX case in `case_dir`: a Dict from
each pair to (heat rate, COST_1), as `thermal_costs` computes them for New York's nuclear (fuel price times heat rate
plus variable O&M). It is an error if a unit has no resource in Thermal.csv.
"""
function nuclear_costs(case_dir::AbstractString, units)
    path = joinpath(case_dir, "resources", "Thermal.csv")
    thermal = read_table(path)
    zone = to_int_or_missing.(thermal.Zone)
    resource = Dict((NEIGHBOR_ZONES[z], replace(string(r), NEIGHBOR_PREFIX => "")) => string(r)
                    for (r, z) in zip(thermal.Resource, zone) if !ismissing(z) && haskey(NEIGHBOR_ZONES, z))
    for (region, technology) in units
        haskey(resource, (region, technology)) ||
            throw(ArgumentError("$path has no resource for $region's $technology"))
    end
    costs = thermal_costs(case_dir, unique(resource[u] for u in units))
    return Dict(u => costs[resource[u]] for u in units)
end

"""
    neighbor_portfolio(table; case_id=nothing, iteration=nothing, mga=nothing, restore_retired=String[])

The capacity of one GenX solution in the neighbor zones, by region and technology (the resource name without its
zone): columns region, technology, mw (EndCap) and mwh (EndEnergyCap), sorted by region and technology.
Resources of 0.5 MW or less are dropped. In a combined MGA table the solution is the least-cost one (MGA = Results)
unless `mga` or `case_id` is given. In the regions listed in `restore_retired`, each resource also keeps the capacity
GenX retired: mw is EndCap + RetCap and mwh EndEnergyCap + RetEnergyCap, so that a region where GenX could retire
resources but not build them keeps its starting fleet.
"""
function neighbor_portfolio(table::AbstractString; case_id=nothing, iteration=nothing, mga=nothing,
                            restore_retired=String[])
    unknown = setdiff(restore_retired, first.(NEIGHBOR_BUSES))
    isempty(unknown) || throw(ArgumentError("restore_retired: $(join(unknown, ", ")) are not neighbor regions " *
                                            "($(join(first.(NEIGHBOR_BUSES), ", ")))"))
    t = read_genx_table(table)
    if all(in(names(t)), SOLUTION_COLUMNS) && mga === nothing && case_id === nothing
        mga = "Results"
    end
    t = select_solution(t; case_id, iteration, mga)
    zone = to_int_or_missing.(t.Zone)
    cap, energy = float_column(t.EndCap), float_column(t.EndEnergyCap)
    if !isempty(restore_retired)
        all(in(names(t)), ("RetCap", "RetEnergyCap")) ||
            throw(ArgumentError("$table has no RetCap and RetEnergyCap, for the capacity GenX retired"))
        restore = [!ismissing(z) && get(NEIGHBOR_ZONES, z, "") in restore_retired for z in zone]
        ret, ret_energy = float_column(t.RetCap), float_column(t.RetEnergyCap)
        gap = [k && (!ismissing(c) && ismissing(r) || !ismissing(e) && ismissing(s))
               for (k, c, r, e, s) in zip(restore, cap, ret, energy, ret_energy)]
        gaps = join(unique(string.(t.Resource[gap])), ", ")
        any(gap) && throw(ArgumentError("$table lacks a RetCap or RetEnergyCap value for $gaps, in a region of " *
                                        "restore_retired"))
        cap = [k ? c + r : c for (k, c, r) in zip(restore, cap, ret)]          # missing stays missing
        energy = [k ? e + r : e for (k, e, r) in zip(restore, energy, ret_energy)]
    end
    keep = [!ismissing(z) && haskey(NEIGHBOR_ZONES, z) && !ismissing(c) && c > 0.5 for (z, c) in zip(zone, cap)]
    region = [NEIGHBOR_ZONES[z] for z in zone[keep]]
    technology = [replace(string(r), NEIGHBOR_PREFIX => "") for r in t.Resource[keep]]
    mw, mwh = cap[keep], energy[keep]
    groups = sort(unique(zip(region, technology)))
    rows = [findall(i -> (region[i], technology[i]) == g, eachindex(region)) for g in groups]
    return DataFrame(region=first.(groups), technology=last.(groups), mw=[np_sum(mw[r]) for r in rows],
                     mwh=[np_sum(mwh[r]) for r in rows])
end

"""
    monthly_factors(load_dir, scaling, years; growth=nothing)

New York's mean load in each month as a run scales it, over New York's mean baseline load in the same month: columns
month and factor (rounded to four decimals). The scaled load is base x baseline + res x ResStock + com x ComStock, with
base, res and com from `scaling` and each series (load_<component>_<year>.csv in `load_dir`) summed over its zones;
EV load is left out. Both means are over every hour of that month in `years`.

With `growth`, a table of EFS's growth by region (`efs_growth`), each neighbor region gets its own factors instead,
which scale New York's growth in each component by the region's EFS growth relative to New York's:

    factor_r(m) = 1 + (base - 1) g_other + res g_res R(m) / B(m) + com g_com C(m) / B(m)

where g_c is the region's growth in component c (as a fraction of its total in EFS's base year) over New York's, and
R(m), C(m) and B(m) are New York's mean ResStock, ComStock and baseline load in month m. With g_c = 1 the formula gives
New York's factors. A region that `growth` lacks, such as IESO, takes New York's factors. The result then has columns
region, month and factor, with 12 rows for each region in the order of `NEIGHBOR_BUSES`.

With `growth` a `GenXGrowth`, each region's factors scale its network load to the GenX case's demand month by month
(`genx_factors`, with the same columns, and an add_mw column if the growth is additive in some region), and
`load_dir`, `scaling` and `years` are not used.
"""
function monthly_factors(load_dir::AbstractString, scaling, years::AbstractVector{<:Integer}; growth=nothing)
    growth isa GenXGrowth && return genx_factors(growth.case_dir, growth.neighbor_load; additive=growth.additive)
    num, den, res, com = zeros(12), zeros(12), zeros(12), zeros(12)
    for y in years
        stamps, parts = nothing, Dict{String,Vector{Float64}}()
        for c in ("baseline", "resstock", "comstock")
            d = read_table(joinpath(load_dir, "load_$(c)_$(y).csv"); types=Dict("datetime" => String))
            stamps === nothing && (stamps = d.datetime)
            d.datetime == stamps || throw(ArgumentError("load_$(c)_$(y).csv has other hours than " *
                                                        "load_baseline_$(y).csv"))
            total = zeros(nrow(d))              # pandas sums the zones of each hour in order, from 0
            for col in names(d)
                col == "datetime" && continue
                total = total .+ [ismissing(x) || isnan(x) ? 0.0 : Float64(x) for x in d[!, col]]
            end
            parts[c] = total
        end
        month = [Dates.month(Date(s[1:10])) for s in stamps]
        load = Float64(scaling["base"]) .* parts["baseline"] .+ Float64(scaling["res"]) .* parts["resstock"] .+
               Float64(scaling["com"]) .* parts["comstock"]
        for (i, m) in enumerate(month)
            num[m] += load[i]
            den[m] += parts["baseline"][i]
            res[m] += parts["resstock"][i]
            com[m] += parts["comstock"][i]
        end
    end
    four(x) = round.(x .* 10000.0) ./ 10000.0                  # as numpy's round(x, 4)
    ny = four(num ./ den)
    growth === nothing && return DataFrame(month=1:12, factor=ny)
    rel = relative_growth(growth)
    out = DataFrame(region=String[], month=Int[], factor=Float64[])
    for region in first.(NEIGHBOR_BUSES)
        if haskey(rel, region)
            g = rel[region]
            f = four(1.0 .+ (Float64(scaling["base"]) - 1.0) * g["other"] .+
                     Float64(scaling["res"]) * g["res"] .* res ./ den .+
                     Float64(scaling["com"]) * g["com"] .* com ./ den)
            all(>(0), f) || throw(ArgumentError("$region's monthly factors from EFS are not all positive: " *
                                                join(f, ", ")))
        else
            f = ny
        end
        append!(out, DataFrame(region=region, month=1:12, factor=f))
    end
    return out
end

"""
    GenXGrowth(case_dir, neighbor_load; additive=String[])

The `growth` argument of `monthly_factors` and `build_neighbors` whose factors scale each neighbor region's load to the
GenX case's demand month by month (`genx_factors`). `case_dir` is the GenX case's directory, and `neighbor_load` the
path of neighbor_load_2012.csv, the regions' network load in 2012 weather (the weather year of GenX's demand). The
regions in `additive` get their growth to GenX's demand added to their load as a constant MW in each month instead.
"""
struct GenXGrowth
    case_dir::String
    neighbor_load::String
    additive::Vector{String}
end
GenXGrowth(case_dir, neighbor_load; additive=String[]) =
    GenXGrowth(String(case_dir), String(neighbor_load), String.(collect(additive)))

"""
    genx_factors(case_dir, neighbor_load; additive=String[])

Monthly factors that scale each neighbor region's network load in 2012 weather to the GenX case's demand in the
region's zone (`NEIGHBOR_ZONES`): columns region, month and factor (rounded to four decimals), with 12 rows for each
region in the order of `NEIGHBOR_BUSES`. A region's factor in month m is the sum of GenX's demand over the month's
hours divided by the sum of its network load over the same hours. In other weather years ACORN applies the same
factors to that year's network load, so the load keeps the network's variation with temperature.

A region in `additive` instead has a factor of 1 and gets its growth as add_mw: GenX's demand in month m less the
network load, summed over the month's hours and divided by their number (rounded to 0.1 MW). The table then has an
add_mw column, 0 for the other regions, which ACORN adds to the region's load in every hour of the month
(NY-Energy-Transition/ACORN.jl#70 on). In 2012 weather the month's energy is the same either way, but scaling
grows the load's hourly variation with it, while added growth leaves it as large as in the network load. Within a
month, adding positive growth gives a lower peak than scaling the load, and suits growth that varies little over the
day or with the weather, as from industry, data centers and managed EV charging. It is an error if the added growth
would make the region's load in 2012 weather negative in some hour.

`case_dir` is a GenX case whose system/Demand_data.csv has all 8760 hours of the year. `neighbor_load` is
neighbor_load_2012.csv as NY-Energy-Transition/NYLoadModel.jl writes it: a datetime column (UTC, on the 2019 calendar),
then each region's load in MW. A month's hours are the rows of `neighbor_load` whose datetime falls in it, which are
the hours that ACORN applies the month's factor to. Row k of Demand_data.csv is taken as the hour of row k of
`neighbor_load`. Both sums then cover the same hours, so ACORN's neighbor load in 2012 weather equals GenX's demand in
each month and over the year (to the factors' rounding).

GenX's demand is gross of distributed PV, which the case has as a resource (distributed_generation, written to the
run's renewable_config.csv as distributed_pv); New York's load levels are fitted to the same gross demand. GenX's
demand also includes the regions' EV charging, so a run with these factors should not add the neighbors' EV load.

GenX's hours are local standard time and ACORN's UTC. GenX's US zones follow 2012's calendar (29 February kept, 31
December dropped) and ACORN's series follow 2019's, so matching rows moves the ends of each month by five hours and,
from March on, by a day. Dating GenX's hours by 2012's calendar in local time instead would change a month's factor
by 1.5% at most (docs/design.md). GenX's IESO demand (zone 13) follows neither calendar: its hourly profile lines up
with ACORN's IESO series five hours later, but its weekends fall where a year starting on a Saturday would put them,
and its daily means follow the network's days of 2012 much less closely than the US zones' do. The factors still give
ACORN's IESO load GenX's monthly energy, but GenX's IESO days do not correspond to 2012's.
"""
function genx_factors(case_dir::AbstractString, neighbor_load::AbstractString; additive=String[])
    unknown = setdiff(additive, first.(NEIGHBOR_BUSES))
    isempty(unknown) || throw(ArgumentError("additive growth for $(join(unknown, ", ")), which are not neighbor " *
                                            "regions; the regions are $(join(first.(NEIGHBOR_BUSES), ", "))"))
    path = joinpath(case_dir, "system", "Demand_data.csv")
    demand = read_table(path)
    nrow(demand) == 8760 ||
        throw(ArgumentError("$path has $(nrow(demand)) hours, not 8760: the GenX case must model every hour of the " *
                            "year to scale the neighbors' load to its demand"))
    load = read_table(neighbor_load; types=Dict("datetime" => String))
    nrow(load) == 8760 || throw(ArgumentError("$neighbor_load has $(nrow(load)) hours, not 8760"))
    month = [Dates.month(Date(s[1:10])) for s in load.datetime]
    sort(unique(month)) == 1:12 || throw(ArgumentError("$neighbor_load does not cover the 12 months"))
    out = DataFrame(region=String[], month=Int[], factor=Float64[])
    add_mw = Float64[]
    for (region, _) in NEIGHBOR_BUSES
        region in names(load) || throw(ArgumentError("$neighbor_load has no column $region"))
        network = float_column(load[!, region])
        zones = sort([z for (z, r) in NEIGHBOR_ZONES if r == region])
        gx = zeros(nrow(demand))
        for z in zones
            column = "Demand_MW_z$z"
            column in names(demand) || throw(ArgumentError("$path has no column $column, $region's demand"))
            gx = gx .+ float_column(demand[!, column])
        end
        any(ismissing, network) && throw(ArgumentError("$neighbor_load: $region's load has missing hours"))
        any(ismissing, gx) && throw(ArgumentError("$path: $region's demand has missing hours"))
        f = [sum(gx[month .== m]) / sum(network[month .== m]) for m in 1:12]
        all(x -> isfinite(x) && x > 0, f) ||
            throw(ArgumentError("$region's monthly factors from GenX's demand are not all positive: " *
                                join(f, ", ")))
        if region in additive
            add = [round((sum(gx[month .== m]) - sum(network[month .== m])) / count(==(m), month); digits=1)
                   for m in 1:12]
            low = [minimum(network[month .== m]) + add[m] for m in 1:12]
            all(>=(0), low) ||
                throw(ArgumentError("$region's growth to GenX's demand, added to its load, makes the load in 2012 " *
                                    "weather negative in months $(join(findall(<(0), low), ", "))"))
            append!(out, DataFrame(region=region, month=1:12, factor=1.0))
            append!(add_mw, add)
        else
            append!(out, DataFrame(region=region, month=1:12, factor=round.(f .* 10000.0) ./ 10000.0))
            append!(add_mw, zeros(12))
        end
    end
    isempty(additive) || (out.add_mw = add_mw)
    return out
end

"""
    relative_growth(growth)

Each neighbor region's EFS growth in other load, res and com (a table from `efs_growth`) divided by New York's, by
region and component. New York's growth in each must be at least 0.001 of its base-year total in size, or the ratio
is not meaningful.
"""
function relative_growth(growth::AbstractDataFrame)
    ny = findall(==("NY"), growth.region)
    length(ny) == 1 || throw(ArgumentError("the EFS growth table needs one row for NY, not $(length(ny))"))
    unknown = setdiff(growth.region, ["NY"; first.(NEIGHBOR_BUSES)])
    isempty(unknown) || throw(ArgumentError("the EFS growth table has regions $(join(unknown, ", ")), which are " *
                                            "not neighbor regions"))
    base = growth[only(ny), :]
    for c in ("other", "res", "com")
        abs(base[c]) >= 1e-3 ||
            throw(ArgumentError("New York's EFS growth in $c is $(base[c]) of its total, too small to scale the " *
                                "regions' growth by"))
    end
    return Dict(r.region => Dict(c => r[c] / base[c] for c in ("other", "res", "com"))
                for r in eachrow(growth) if r.region != "NY")
end

"""Write `rows`, or, when `rows` has no columns, a file holding only a newline (as pandas writes such a frame)."""
function write_rows(path::AbstractString, rows::DataFrame)
    ncol(rows) > 0 && return write_table(path, rows)
    write(path, "\n")
    return path
end

name_label(table, x) = get(table, x, replace(lowercase(x), r"\W+" => "_"))

"""The name of the unit that `merge_thermal` writes for a region's units of FuelType `fuel` and UnitType `unit_type` at
bus `bus`, such as ISONE_gas_cc_21; a type whose label is the fuel's (nuclear) is not repeated, as in
IESO_nuclear_102."""
function type_unit_name(region, fuel, unit_type, bus)
    f, t = name_label(NEIGHBOR_FUEL_LABEL, fuel), name_label(NEIGHBOR_TYPE_LABEL, unit_type)
    return t == f ? "$(region)_$(f)_$(bus)" : "$(region)_$(f)_$(t)_$(bus)"
end

"""
    merge_thermal(thermal)

One unit for each region, bus, FuelType and UnitType of the neighbors' thermal table `thermal` (as `build_neighbors`
builds it), named by `type_unit_name`, such as ISONE_gas_cc_21: a bus's gas combined cycles become one unit and its gas
combustion turbines another. Gas steam units count as combustion turbines (`MERGED_UNIT_TYPE`); the steam units of
other fuels keep their UnitType. Pmax, Pmin and the ramps are summed (`MERGED_SUM`); heat rates and COST_1 are averaged
weighted by Pmax (`MERGED_MEAN`). The units of a group share one fuel_price_column. The rows are sorted by region (in
the order of `NEIGHBOR_BUSES`), bus, FuelType and UnitType.
"""
function merge_thermal(thermal::AbstractDataFrame)
    nrow(thermal) == 0 && return thermal
    order = Dict(r => i for (i, r) in enumerate(first.(NEIGHBOR_BUSES)))
    unit_types = merged_unit_type.(thermal.FuelType, thermal.UnitType)
    keys_ = unique(collect(zip(thermal.region, Int.(thermal.bus_id), String.(thermal.FuelType), unit_types)))
    sort!(keys_; by=k -> (order[k[1]], k[2], k[3], k[4]))
    rows = DataFrame()
    for (region, bus, fuel, unit) in keys_
        g = thermal[(thermal.region .== region) .& (thermal.bus_id .== bus) .& (thermal.FuelType .== fuel) .&
                    (unit_types .== unit), :]
        columns = unique(g.fuel_price_column)
        length(columns) == 1 || throw(ArgumentError("$region's $fuel $unit units at bus $bus have fuel price " *
                                                    "columns $(join(columns, ", ")); merged units need one"))
        P = Float64.(g.Pmax)
        row = Dict{String,Any}()
        for c in names(g)
            row[c] = c in MERGED_SUM ? foldl(+, Float64.(g[!, c])) :
                     c in MERGED_MEAN ? foldl(+, P .* Float64.(g[!, c])) / foldl(+, P) : g[1, c]
        end
        row["Name"], row["UnitType"] = type_unit_name(region, fuel, unit, bus), unit
        push!(rows, NamedTuple(Symbol(c) => row[c] for c in names(g)); promote=true)
    end
    return rows
end

"""The name of the unit that `merge_storage` writes for a region's storage at bus `bus`, such as ISONE_storage_21."""
storage_unit_name(region, bus) = "$(region)_storage_$(bus)"

"""
    merge_storage(storage)

One storage unit for each bus of the neighbors' storage table `storage` (as `build_neighbors` builds it), named by
`storage_unit_name`, such as PJM_Rest_storage_134, with the bus's summed power (EndCap) and energy (EndEnergyCap): its
batteries and pumped storage become one unit. The table has no other parameters to merge, since ACORN builds every
neighbor storage unit with New York's efficiency and costs; the other columns are the bus's. The rows are sorted by
region (in the order of `NEIGHBOR_BUSES`) and bus.
"""
function merge_storage(storage::AbstractDataFrame)
    nrow(storage) == 0 && return storage
    order = Dict(r => i for (i, r) in enumerate(first.(NEIGHBOR_BUSES)))
    keys_ = sort(unique(collect(zip(storage.region, Int.(storage.bus_id)))); by=k -> (order[k[1]], k[2]))
    rows = DataFrame()
    for (region, bus) in keys_
        g = storage[(storage.region .== region) .& (storage.bus_id .== bus), :]
        row = Dict{String,Any}(c => c in ("EndCap", "EndEnergyCap") ? foldl(+, Float64.(g[!, c])) : g[1, c]
                               for c in names(g))
        row["Name"] = storage_unit_name(region, bus)
        push!(rows, NamedTuple(Symbol(c) => row[c] for c in names(g)); promote=true)
    end
    return rows
end

"""
    build_neighbors(table, run_dir; mga=nothing, iteration=nothing, case_id=nothing, load_dir, years,
                    bus_shares=nothing, genx_case=nothing, growth=nothing, thermal="units", storage="units",
                    restore_retired=String[], firm=FirmCapacity[])

Write a run's config/neighbors/ for ACORN's `"neighbors": "nodes"` option, which represents ISO-NE, PJM and IESO by
load and generators on their external buses: the regions' generators, each region's load shares over its buses, and
the monthly factors for their load. ACORN reads the neighbors' hourly load and capacity factors from other files.
Hydro-Quebec (GenX zone 12) is not written; ACORN keeps it as a Source.

`table` is an MGA combined capacity table (combined_capacity_multIter_<p>.csv) or a GenX case directory. In a combined
table the solution is the least-cost one (MGA = Results) unless `mga` ("Min" or "Max") and `iteration`, or `case_id`,
choose another. `run_dir` is an ACORN run, such as one written by `build_run`: its config/grid/ gives the ties and
coordinates of the external buses (`NEIGHBOR_BUSES`), and its simulation.json the load scaling. The regions, labeled
ISONE, PJM_East, PJM_Rest and IESO in the files, are GenX's neighbor zones: NENG_Rest (zone 1) is ISONE, PJM_East and
PJM_Rest are zones 10 and 11, and IESO is zone 13. Each external bus's zone in the run's bus_config.csv must be its
region. Each region's capacity is summed by technology, leaving out resources of 0.5 MW or less, and split over the
region's external buses in the same shares as its load. The shares follow the buses' tie ratings, except in the
regions listed in the table at `bus_shares` (columns region, bus_id and share), each of which takes the table's
shares (`with_bus_shares`). A unit is named <region>_<technology>_<bus>, such as PJM_East_battery_moderate_0_124.

In the regions listed in `restore_retired`, each resource also keeps the capacity GenX retired (`neighbor_portfolio`).
For each region's `FirmCapacity` in `firm`, combustion turbines are added where the region's capacity credit falls
short of its requirement (`firm_additions`), split over its buses in its load shares and named by `added_unit_name`,
such as IESO_added_gas_ct_102. They are never merged with other units. Their heat rate is a new F-frame gas
turbine's (`ADDED_HEAT_RATE`); gas turbines take the region's gas price column, and hydrogen and rng turbines a
constant COST_1 (`FirmCapacity`).

Writes to <run_dir>/config/neighbors/:
- loads.csv: region, bus_id and share (`neighbor_shares`). A bus's tie rating is the summed rating_A of the AC
  branches in service between it and New York's buses, plus the Pmax of the links in hvdc_config.csv that end at it;
  its share is its tie rating over the sum of its region's, or the share `bus_shares` gives it. Buses whose share is 0
  are left out.
- thermal_config.csv: the columns of config/gen/thermal_config.csv plus region, fuel_price_column, floor_practice and
  floor_engineering. Heat rates and costs of all but hydrogen and nuclear units are defaults by technology
  (`NEIGHBOR_THERMAL`), since GenX's capacity table gives neither. Hydrogen and nuclear units take their heat rate from
  the GenX case's resources/Thermal.csv. A hydrogen unit's COST_1 is that heat rate times the case's hydrogen price
  (`hydrogen_costs`), and a nuclear unit's is GenX's fuel price times heat rate plus variable O&M (`nuclear_costs`). The
  case is `genx_case`, or `table` when it is a case directory; a solution with either in a neighbor zone and no case is
  an error. A nuclear unit's floor_practice and floor_engineering are its region's output floors, as fractions of
  available capacity (`nuclear_floors`); other units' are empty. Gas and coal units take their price from a column of
  ACORN's weekly fuel prices (`fuel_column`): the one `fuel_columns` gives for the region and fuel, or by default NG_K
  in ISO-NE and NG_A2E in PJM_East, PJM_Rest and IESO for gas, and coal_NY for coal. `fuel_columns` is a Dict from
  region to a Dict from "gas" or "coal" to a column name, as a TOML table gives it. Nuclear, biomass and hydrogen units
  have a constant COST_1 and no fuel price column. Pmin is 0, the 10-, 30- and 60-minute ramps equal Pmax, and
  maxRampAgc is a tenth of it. With `thermal = "type"`, each region's units of one FuelType and UnitType at a bus are
  merged into one (`merge_thermal`), for an approximate merit order with fewer units; `"units"`, the default, keeps one
  unit per technology and bus.
- renewable_config.csv: onshore and offshore wind, and utility and distributed solar. The kind column is ACORN's wind
  or solar, and the technology column the specific technology (onshore_wind, offshore_wind, utility_pv or
  distributed_pv), for the unit's capacity factors.
- hydro_config.csv: conventional and small hydro, with is_small.
- storage_config.csv: batteries and pumped storage. EndEnergyCap is GenX's; where GenX's is 0, it is 8 hours of
  EndCap for pumped storage and 4 hours for batteries. With `storage = "bus"`, each bus's storage units are merged
  into one, with their summed power and energy (`merge_storage`); `"units"`, the default, keeps one unit per
  technology and bus.
- monthly_factors.csv: month and factor (`monthly_factors`). The factor is New York's mean load in that month as the
  run scales it, over its mean baseline load in the same month, both over the hours of `years`. The scaled load is
  the baseline, ResStock and ComStock series in `load_dir` weighted by load_scaling's base, res and com; EV load is
  left out. With `growth` (a table from `efs_growth`), the file has columns region, month and factor instead, and
  each region's factors scale New York's growth in other load, ResStock and ComStock by the region's EFS growth in
  them relative to New York's; IESO, which EFS does not cover, takes New York's factors. With `growth` a `GenXGrowth`,
  the file has the same columns, and each region's factors scale its network load in 2012 weather to the GenX case's
  demand in each month (`genx_factors`); `load_dir` and `years` are then not used. If the `GenXGrowth` makes some
  regions' growth additive, the file also has the column add_mw (`genx_factors`).

Technologies that fit none of these files, such as rooftop PV and flexible demand, are left out and listed in the
summary. A file with no units holds only an empty line, without a header.

Returns a one-row DataFrame: run (the name of `run_dir`), thermal_mw, renewable_mw, hydro_mw and storage_mw (the MW
written, rounded to whole MW), skipped (each technology left out, with its region and MW; technologies whose names
differ only in their trailing number share one entry, with the MW of the last) and added_mw (the MW of the turbines
added for `firm`, which thermal_mw includes).
"""
function build_neighbors(table::AbstractString, run_dir::AbstractString; mga::Union{Nothing,AbstractString}=nothing,
                         iteration::Union{Nothing,Integer}=nothing, case_id::Union{Nothing,AbstractString}=nothing,
                         load_dir::AbstractString, years::AbstractVector{<:Integer},
                         bus_shares::Union{Nothing,AbstractString}=nothing,
                         genx_case::Union{Nothing,AbstractString}=nothing,
                         growth::Union{Nothing,AbstractDataFrame,GenXGrowth}=nothing, thermal::AbstractString="units",
                         storage::AbstractString="units", restore_retired=String[],
                         firm::AbstractVector{FirmCapacity}=FirmCapacity[],
                         fuel_columns::AbstractDict=Dict{String,Any}())
    thermal in ("units", "type") || throw(ArgumentError("thermal is \"units\" or \"type\", not $(repr(thermal))"))
    storage in ("units", "bus") || throw(ArgumentError("storage is \"units\" or \"bus\", not $(repr(storage))"))
    allunique(f.region for f in firm) || throw(ArgumentError("firm gives a region's capacity requirement twice"))
    check_fuel_columns(fuel_columns)
    by_type, storage_by_bus = thermal == "type", storage == "bus"
    portfolio = neighbor_portfolio(table; case_id, iteration, mga, restore_retired)
    if !isempty(restore_retired)
        as_solved = neighbor_portfolio(table; case_id, iteration, mga)
        mw_of(df, r) = foldl(+, df.mw[df.region .== r]; init=0.0)
        for r in restore_retired
            println("$r: restored $(round(Int, mw_of(portfolio, r) - mw_of(as_solved, r))) MW that GenX retired")
        end
    end
    added_mw = Dict(f.region => firm_additions(portfolio, f) for f in firm)
    fuel_of(p) = something(first_match(p.technology, NEIGHBOR_THERMAL), ("", ""))[2]
    hydrogen = [(p.region, p.technology) for p in eachrow(portfolio) if fuel_of(p) == "Hydrogen"]
    nuclear = [(p.region, p.technology) for p in eachrow(portfolio) if fuel_of(p) == "Uranium"]
    h2 = Dict{Tuple{String,String},Tuple{Float64,Float64}}()
    nu = Dict{Tuple{String,String},Tuple{Float64,Float64}}()
    case = something(genx_case, isdir(table) ? table : nothing, Some(nothing))
    added_h2 = [f.region for f in firm if f.fuel == "hydrogen" && f.fuel_price === nothing && added_mw[f.region] > 0]
    isempty(added_h2) || case !== nothing ||
        throw(ArgumentError("the hydrogen turbines added to $(join(added_h2, ", ")) have no fuel_price: give the " *
                            "GenX case (--case, or genx_case) for its hydrogen price"))
    if !isempty(hydrogen) || !isempty(nuclear)
        case === nothing && throw(ArgumentError("the solution has hydrogen or nuclear in the neighbor zones " *
                                                "($(join(join.(vcat(hydrogen, nuclear), " "), ", "))): give the " *
                                                "GenX case (--case, or genx_case) for their heat rates and costs"))
        isempty(hydrogen) || (h2 = hydrogen_costs(case, hydrogen))
        isempty(nuclear) || (nu = nuclear_costs(case, nuclear))
    end
    nuclear_mw = Dict{String,Float64}()
    for p in eachrow(portfolio)
        fuel_of(p) == "Uranium" && (nuclear_mw[p.region] = get(nuclear_mw, p.region, 0.0) + p.mw)
    end
    nuclear_floor = Dict(r => nuclear_floors(r, mw) for (r, mw) in nuclear_mw)
    grid = joinpath(run_dir, "config", "grid")
    shares = neighbor_shares(grid)
    bus_shares === nothing || (shares = with_bus_shares(shares, bus_shares))
    bus = read_table(joinpath(grid, "bus_config.csv"); types=Dict("zone" => String))
    coords = Dict(Int(b.busIdx) => (b.zone, b.xcoord, b.ycoord) for b in eachrow(bus))
    for (region, buses) in NEIGHBOR_BUSES, b in buses     # ACORN takes a bus's region from its zone
        zone = haskey(coords, b) ? coords[b][1] : "none (not in the file)"
        zone == region || throw(ArgumentError("$(joinpath(grid, "bus_config.csv")): bus $b's zone is $zone, not " *
                                              "$region; the regions are $(join(first.(NEIGHBOR_BUSES), ", "))"))
    end
    scaling = JSON.parsefile(joinpath(run_dir, "simulation.json"))["load_scaling"]
    factors = monthly_factors(load_dir, scaling, years; growth)

    out = joinpath(run_dir, "config", "neighbors")
    mkpath(out)
    write_table(joinpath(out, "loads.csv"), shares)
    write_table(joinpath(out, "monthly_factors.csv"), factors)
    units, renewable, hydro, stores = DataFrame(), DataFrame(), DataFrame(), DataFrame()
    skipped = Pair{String,Int}[]
    for p in eachrow(portfolio)
        region, tech, mw, mwh = p.region, p.technology, p.mw, p.mwh
        key = replace(tech, r"_\d+$" => "")
        t, r = first_match(tech, NEIGHBOR_THERMAL), first_match(tech, NEIGHBOR_RENEWABLE)
        for s in eachrow(shares[shares.region .== region, :])
            b, f = s.bus_id, s.share
            zone, lon, lat = coords[b]
            name = "$(region)_$(tech)_$(b)"
            if t !== nothing
                unit, fuel, rate, column, cost = t
                fuel == "Hydrogen" && ((rate, cost) = h2[(region, tech)])
                fuel == "Uranium" && ((rate, cost) = nu[(region, tech)])
                column = column in ("gas", "coal") ? fuel_column(fuel_columns, region, column) : column
                floor = fuel == "Uranium" ? nuclear_floor[region] : nothing
                push!(units, thermal_row(name, region, zone, b, lat, lon, unit, fuel, mw * f, rate, cost, column;
                                         floor); promote=true)
            elseif r !== nothing
                push!(renewable, (Name=name, bus_id=b, zone=zone, latitude=lat, longitude=lon, Pmax=mw * f,
                                  region=region, kind=endswith(r, "wind") ? "wind" : "solar", technology=r);
                      promote=true)
            elseif occursin(NEIGHBOR_HYDRO, tech)
                push!(hydro, (plant="$region $key", latitude=lat, longitude=lon, zone=zone, bus_id=b, Name=name,
                              Pmax=mw * f, is_small=occursin("small", tech), region=region); promote=true)
            elseif occursin(NEIGHBOR_STORAGE, tech)
                energy = mwh > 0 ? mwh * f : mw * f * (occursin("pumped", tech) ? 8 : 4)
                push!(stores, (zone=zone, bus_id=b, EndCap=mw * f, EndEnergyCap=energy, latitude=lat,
                                longitude=lon, Name=name, region=region); promote=true)
            else
                label = "$region $key"
                i = findfirst(x -> first(x) == label, skipped)
                i === nothing ? push!(skipped, label => round(Int, mw)) : (skipped[i] = label => round(Int, mw))
                break
            end
        end
    end
    thermal_units = by_type ? merge_thermal(units) : copy(units)
    by_type && println("merged $(nrow(units)) neighbor thermal units into $(nrow(thermal_units)), one per region, " *
                       "bus, fuel and unit type")
    # the turbines added for the regions' capacity requirements, after the merge so that they stay separate units
    for f in firm
        mw = added_mw[f.region]
        credit = firm_credit(portfolio, f)
        println("$(f.region): capacity credit " *
                join(["$(round(Int, credit[s])) MW in $s" for s in sort(collect(keys(credit)))], ", ") *
                " against a requirement of $(round(Int, f.requirement_mw)) MW; added $(round(Int, mw)) MW of " *
                "$(f.fuel) combustion turbines")
        mw > 0 || continue
        rate = ADDED_HEAT_RATE
        price = f.fuel == "gas" ? 0.0 : f.fuel_price !== nothing ? f.fuel_price : case_hydrogen_price(case)
        column = f.fuel == "gas" ? fuel_column(fuel_columns, f.region, "gas") : ""
        for s in eachrow(shares[shares.region .== f.region, :])
            b = s.bus_id
            zone, lon, lat = coords[b]
            push!(thermal_units, thermal_row(added_unit_name(f.region, f.fuel, b), f.region, zone, b, lat, lon,
                                             "Combustion Turbine", ADDED_FUEL_TYPE[f.fuel], mw * s.share, rate,
                                             rate * price, column); promote=true)
        end
    end
    storage_units = storage_by_bus ? merge_storage(stores) : stores
    for (df, file) in ((thermal_units, "thermal_config.csv"), (renewable, "renewable_config.csv"),
                       (hydro, "hydro_config.csv"), (storage_units, "storage_config.csv"))
        write_rows(joinpath(out, file), df)
    end
    storage_by_bus && println("merged $(nrow(stores)) neighbor storage units into $(nrow(storage_units)), one per bus")

    total(df, column) = round(Int, foldl(+, nrow(df) > 0 ? df[!, column] : Float64[]; init=0.0))
    summary = DataFrame(run=last(splitpath(abspath(run_dir))), thermal_mw=total(thermal_units, "Pmax"),
                        renewable_mw=total(renewable, "Pmax"), hydro_mw=total(hydro, "Pmax"),
                        storage_mw=total(storage_units, "EndCap"),
                        skipped=join(["$label $mw MW" for (label, mw) in skipped], ", "),
                        added_mw=round(Int, foldl(+, values(added_mw); init=0.0)))
    s = summary[1, :]
    println("wrote $out: $(s.thermal_mw) MW thermal, $(s.renewable_mw) MW wind and solar, $(s.hydro_mw) MW hydro and " *
            "$(s.storage_mw) MW storage" * (isempty(skipped) ? "" : "; not written: $(s.skipped)"))
    return summary
end
