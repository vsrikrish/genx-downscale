# Neighbor load and generators on a small synthetic GenX table, grid and set of load series.

# AC branches (from, to, rating_A, status). Tie ratings (MW) by bus: ISO-NE 21: 200 (a link), 29: 200, 35: 600; IESO
# 100: none, 102: 300, 103: 100; PJM_East 124: 800 (with a link), 125: 100 (a link); PJM_Rest 132: none, 134: 100,
# 138: 0. The branch between two external buses and the one out of service do not count.
const NB_BRANCHES = [(29, 37, 200, 1), (35, 73, 600, 1), (54, 102, 300, 1), (54, 103, 100, 1), (100, 103, 500, 1),
                     (75, 124, 300, 1), (124, 73, 900, 0), (66, 134, 100, 1), (67, 138, 0, 1), (37, 54, 1000, 1)]
const NB_LINKS = [("CSC", 21, 80, 200), ("Neptune", 124, 79, 500), ("HTP", 125, 81, 100)]
const NB_SHARES = [("ISONE", 21, 0.2), ("ISONE", 29, 0.2), ("ISONE", 35, 0.6), ("IESO", 102, 0.75),
                   ("IESO", 103, 0.25), ("PJM_East", 124, 8 / 9), ("PJM_East", 125, 1 / 9), ("PJM_Rest", 134, 1.0)]
# (resource, GenX zone, EndCap, EndEnergyCap) of the least-cost solution
const NB_RESULTS = [("NENG_Rest_naturalgas_hframe_cc_moderate_0", 1, 1000.0, 0.0),
                    ("NENG_Rest_offshorewind_class3_moderate_fixed_0_1", 1, 500.0, 0.0),
                    ("NENG_Rest_res_water_heat_1", 1, 30.0, 0.0),
                    ("NENG_Rest_battery_moderate_0", 1, 0.4, 1.6),                     # 0.5 MW or less: dropped
                    ("NY_Z_A_naturalgas_fframe_ct_moderate_0", 2, 999.0, 0.0),        # New York: not a neighbor
                    ("PJM_East_battery_moderate_0", 10, 100.0, 400.0),
                    ("PJM_East_conventional_steam_coal_1", 10, 1000.0, 0.0),
                    ("PJM_Rest_battery_moderate_0", 11, 300.0, 1200.0),
                    ("PJM_Rest_hydroelectric_pumped_storage_1", 11, 200.0, 0.0),
                    ("PJM_Rest_utilitypv_class1_moderate_0_m_primefarmland_0", 11, 2000.0, 0.0),
                    ("PJM_Rest_distributed_generation_1", 11, 50.0, 0.0),
                    ("HQ_conventional_hydroelectric_1", 12, 5000.0, 0.0),              # Hydro-Quebec stays a Source
                    ("IESO_Nuclear_1", 13, 1000.0, 0.0),
                    ("IESO_conventional_hydroelectric_1", 13, 4000.0, 0.0),
                    ("IESO_small_hydroelectric_1", 13, 40.0, 0.0),
                    ("IESO_landbasedwind_class3_moderate_0_m_primefarmland_0", 13, 800.0, 0.0),
                    ("IESO_naturalgas_fframe_ct_moderate_0", 13, 500.0, 0.0),
                    ("IESO_batteries_1", 13, 100.0, 0.0)]
# the Min and Max solutions at Iter 1; Max has no hydro
const NB_MIN = [("NENG_Rest_naturalgas_hframe_cc_moderate_0", 1, 400.0, 0.0), ("IESO_Nuclear_1", 13, 1000.0, 0.0),
                ("IESO_conventional_hydroelectric_1", 13, 4000.0, 0.0)]
const NB_MAX = [("NENG_Rest_naturalgas_hframe_cc_moderate_0", 1, 1500.0, 0.0), ("IESO_Nuclear_1", 13, 1000.0, 0.0)]
const NB_SCALING = Dict("base" => 1.0, "res" => 0.5, "com" => 2.0, "ev" => 3.0)

# The columns neighbors.py wrote, in its order.
const NB_COLUMNS = Dict(
    "loads.csv" => ["region", "bus_id", "share"],
    "thermal_config.csv" => ["Name", "PTID", "zone", "UnitType", "FuelType", "Latitude", "Longitude", "Pmax", "Pmin",
                             "maxRampAgc", "maxRamp10", "maxRamp30", "maxRamp60", "HeatRateLM_1", "HeatRateLM_0",
                             "HeatRateLM_R2", "HeatRateQM_2", "HeatRateQM_1", "HeatRateQM_0", "HeatRateQM_R2",
                             "useQM", "fid", "bus_id", "HubDist", "starttime", "heat_rate", "COST_1", "region",
                             "fuel_price_column", "floor_practice", "floor_engineering"],
    "renewable_config.csv" => ["Name", "bus_id", "zone", "latitude", "longitude", "Pmax", "region", "kind",
                               "technology"],
    "hydro_config.csv" => ["plant", "latitude", "longitude", "zone", "bus_id", "Name", "Pmax", "is_small", "region"],
    "storage_config.csv" => ["zone", "bus_id", "EndCap", "EndEnergyCap", "latitude", "longitude", "Name", "region"],
    "monthly_factors.csv" => ["month", "factor"])

"""
Write the fixture under `root`: the combined table genx.csv, a GenX case in case/ with IESO_Nuclear_1's heat rate,
fuel and variable O&M (resources/Thermal.csv) and its fuel's price (system/Fuels_data.csv), load series for 2001 and
2002 in load/, and a run for each name in `runs` (config/grid/ and simulation.json). In month m, each hour's baseline
load is 200 MW in 2001 and 400 MW in 2002, ResStock 20 x m MW and ComStock 20 MW, so with NB_SCALING the factor is
(240 + 10m) / 200 over 2001 alone and (680 + 20m) / 600 over both years.
"""
function neighbor_fixture(root::AbstractString; runs=["run"])
    parts = DataFrame[]
    for (rows, case, it, mga) in [(NB_RESULTS, "results", 0, "Results"), (NB_MIN, "MGA_0.1_1", 1, "Min"),
                                  (NB_MAX, "MGA_0.1_31", 1, "Max")]
        push!(parts, DataFrame(Resource=first.(rows), Zone=Float64.(getindex.(rows, 2)), EndCap=getindex.(rows, 3),
                               EndEnergyCap=last.(rows), var"case id"=case, Iter=it, MGA=mga))
    end
    table = joinpath(root, "genx.csv")
    mkpath(root)
    CSV.write(table, vcat(parts...))
    case = joinpath(root, "case")
    mkpath(joinpath(case, "resources"))
    mkpath(joinpath(case, "system"))
    CSV.write(joinpath(case, "resources", "Thermal.csv"), nb_thermal())
    CSV.write(joinpath(case, "system", "Fuels_data.csv"), nb_fuels())

    load_dir = joinpath(root, "load")
    mkpath(load_dir)
    stamps = ["2019-$(lpad(m, 2, '0'))-$(d) $(h):00:00" for m in 1:12 for (d, h) in (("01", "00"), ("15", "12"))]
    month = [m for m in 1:12 for _ in 1:2]
    for (y, base) in ((2001, 100), (2002, 200))
        CSV.write(joinpath(load_dir, "load_baseline_$y.csv"), DataFrame(datetime=stamps, A=fill(base, 24),
                                                                         B=fill(base, 24)))
        CSV.write(joinpath(load_dir, "load_resstock_$y.csv"), DataFrame(datetime=stamps, A=10 .* month,
                                                                         B=10 .* month))
        CSV.write(joinpath(load_dir, "load_comstock_$y.csv"), DataFrame(datetime=stamps, A=fill(20, 24),
                                                                         B=fill(0, 24)))
    end

    run_dirs = String[]
    for name in runs
        run = joinpath(root, name)
        grid = joinpath(run, "config", "grid")
        mkpath(grid)
        cp(joinpath(DATA, "bus_config.csv"), joinpath(grid, "bus_config.csv"))
        CSV.write(joinpath(grid, "branch_config.csv"),
                  DataFrame(from=first.(NB_BRANCHES), to=getindex.(NB_BRANCHES, 2),
                            rating_A=getindex.(NB_BRANCHES, 3), status=last.(NB_BRANCHES)))
        CSV.write(joinpath(grid, "hvdc_config.csv"),
                  DataFrame(name=first.(NB_LINKS), from_bus=getindex.(NB_LINKS, 2), to_bus=getindex.(NB_LINKS, 3),
                            Pmax=last.(NB_LINKS)))
        write(joinpath(run, "simulation.json"), JSON.json(Dict("load_scaling" => NB_SCALING)))
        push!(run_dirs, run)
    end
    return (; table, case, load_dir, runs=run_dirs)
end

# The case's thermal resources and fuel prices: IESO's nuclear costs 10.45 x 0.82 (the mean price) + 2.47 $/MWh.
const NB_NUCLEAR_COST = 10.45 * 0.82 + 2.47
nb_thermal(; resource=String[], zone=Int[], rate=Float64[]) =
    DataFrame(Resource=vcat("IESO_Nuclear_1", resource), Zone=vcat(13, zone),
              Fuel=vcat("middle_atlantic_uranium", fill("hydrogen", length(resource))),
              Heat_Rate_MMBTU_per_MWh=vcat(10.45, rate), Var_OM_Cost_per_MWh=vcat(2.47, fill(0.0, length(resource))))
nb_fuels(; hydrogen=nothing) = DataFrame(Time_Index=0:3, No_fuel=0.0, middle_atlantic_uranium=[0.0, 0.8, 0.82, 0.84],
                                         hydrogen=something(hydrogen, [0.0, 29.26, 29.26, 29.26]))

nb_read(run, file) = G.read_table(joinpath(run, "config", "neighbors", file))
nb_row(df, name) = df[only(findall(==(name), df.Name)), :]

"""
Write a GenX case with system/Demand_data.csv and the network load neighbor_load_2012.csv under `root`, and return
(case, load). Each region's network load in an hour of month m is base x (1 + h / 24) for the hour of day h, and its
GenX demand that load times (k + m) / 10, where k is the region's position in `NEIGHBOR_BUSES`; New York's zone 2
and Hydro-Quebec's zone 12 hold other demand. `hours` rows of demand are written.
"""
function genx_demand_fixture(root::AbstractString; hours=8760, case=joinpath(root, "genx_case"))
    stamps = [DateTime(2019, 1, 1) + Hour(k - 1) for k in 1:8760]
    month, hour = Dates.month.(stamps), Dates.hour.(stamps)
    load = DataFrame(datetime=Dates.format.(stamps, "yyyy-mm-dd HH:MM:SS"))
    demand = DataFrame(Time_Index=1:hours, Demand_MW_z2=fill(5000.0, hours), Demand_MW_z12=fill(0.0, hours))
    zone = Dict(r => z for (z, r) in G.NEIGHBOR_ZONES)
    for (k, (region, _)) in enumerate(G.NEIGHBOR_BUSES)
        network = 1000.0k .* (1 .+ hour ./ 24)
        load[!, region] = network
        demand[!, "Demand_MW_z$(zone[region])"] = (network .* (k .+ month) ./ 10)[1:hours]
    end
    mkpath(joinpath(case, "system"))
    CSV.write(joinpath(case, "system", "Demand_data.csv"), demand)
    path = joinpath(root, "neighbor_load_2012.csv")
    CSV.write(path, load)
    return (; case, load=path)
end

@testset "neighbors" begin
    fx = neighbor_fixture(scratch())
    run = only(fx.runs)
    share = Dict((r, b) => s for (r, b, s) in NB_SHARES)

    @testset "bus shares from tie ratings" begin
        s = G.neighbor_shares(joinpath(run, "config", "grid"))
        @test collect(zip(s.region, s.bus_id)) == [(r, b) for (r, b, _) in NB_SHARES]
        @test s.share ≈ last.(NB_SHARES)
    end

    @testset "least-cost solution" begin
        summary = redirect_stdout(() -> build_neighbors(fx.table, run; load_dir=fx.load_dir, years=2001:2002,
                                                        genx_case=fx.case), devnull)
        out = joinpath(run, "config", "neighbors")
        @test sort(readdir(out)) == sort(collect(keys(NB_COLUMNS)))
        for (file, columns) in NB_COLUMNS
            @test names(nb_read(run, file)) == columns
        end
        @test read(joinpath(out, "loads.csv"), String) ==
              "region,bus_id,share\n" * join(["$r,$b,$s\n" for (r, b, s) in NB_SHARES])

        th = nb_read(run, "thermal_config.csv")
        @test nrow(th) == 3 + 2 + 2 + 2               # gas CC in ISO-NE, coal in PJM_East, nuclear and CT in IESO
        cc = nb_row(th, "ISONE_naturalgas_hframe_cc_moderate_0_35")
        @test (cc.UnitType, cc.FuelType, cc.HeatRateLM_1, cc.heat_rate, cc.COST_1) ==
              ("Combined Cycle", "Natural Gas", 6.4, 6.4, 0.0)
        @test cc.Pmax ≈ 600 && cc.maxRamp10 == cc.maxRamp30 == cc.maxRamp60 == cc.Pmax && cc.maxRampAgc ≈ 60
        @test (cc.Pmin, cc.PTID, cc.fid, cc.useQM, cc.starttime, cc.zone) == (0.0, -1, -1, 0, "10m", "ISONE")
        bus = G.read_table(joinpath(DATA, "bus_config.csv"))
        b35 = bus[bus.busIdx .== 35, :]
        @test (cc.Latitude, cc.Longitude) == (only(b35.ycoord), only(b35.xcoord))
        coal = nb_row(th, "PJM_East_conventional_steam_coal_1_124")
        @test (coal.fuel_price_column, coal.region, coal.zone) == ("coal_NY", "PJM_East", "PJM_East")
        @test coal.Pmax ≈ 8000 / 9
        @test nb_row(th, "IESO_naturalgas_fframe_ct_moderate_0_102").fuel_price_column == "NG_A2E"
        @test all(ismissing, th.fuel_price_column[th.FuelType .== "Uranium"])     # written empty
        nuclear = nb_row(th, "IESO_Nuclear_1_103")                      # priced from the GenX case
        @test (nuclear.UnitType, nuclear.HeatRateLM_1, nuclear.Pmax) == ("Nuclear", 10.45, 250.0)
        @test nuclear.heat_rate == 10.45 && nuclear.COST_1 ≈ NB_NUCLEAR_COST
        @test nuclear.floor_practice ≈ 0.6 && nuclear.floor_engineering ≈ 0.6    # IESO's 1,000 MW is within Bruce's
        @test all(ismissing, th.floor_practice[th.FuelType .!= "Uranium"])

        rn = nb_read(run, "renewable_config.csv")
        @test Set(zip(rn.region, rn.kind, rn.technology)) ==
              Set([("ISONE", "wind", "offshore_wind"), ("PJM_Rest", "solar", "utility_pv"),
                   ("PJM_Rest", "solar", "distributed_pv"), ("IESO", "wind", "onshore_wind")])
        @test nb_row(rn, "PJM_Rest_utilitypv_class1_moderate_0_m_primefarmland_0_134").Pmax ≈ 2000

        hy = nb_read(run, "hydro_config.csv")
        @test nrow(hy) == 4 && all(==("IESO"), hy.region)
        @test nb_row(hy, "IESO_small_hydroelectric_1_102").is_small == true
        @test nb_row(hy, "IESO_conventional_hydroelectric_1_103").plant == "IESO conventional_hydroelectric"
        @test occursin(",False,IESO\n", read(joinpath(out, "hydro_config.csv"), String))

        st = nb_read(run, "storage_config.csv")
        east = nb_row(st, "PJM_East_battery_moderate_0_124")            # PJM_East's and PJM_Rest's apart
        @test east.EndCap ≈ 800 / 9 && east.EndEnergyCap ≈ 3200 / 9
        rest = nb_row(st, "PJM_Rest_battery_moderate_0_134")
        @test (rest.EndCap, rest.EndEnergyCap, rest.region) == (300.0, 1200.0, "PJM_Rest")
        pumped = nb_row(st, "PJM_Rest_hydroelectric_pumped_storage_1_134")
        @test pumped.EndEnergyCap ≈ 8 * pumped.EndCap                  # GenX gives no energy: 8 hours
        ieso = nb_row(st, "IESO_batteries_1_102")
        @test ieso.EndEnergyCap ≈ 4 * ieso.EndCap                      # and 4 hours for a battery
        names_written = vcat(th.Name, rn.Name, hy.Name, st.Name)
        @test !any(n -> occursin("NY_Z", n) || occursin("HQ", n) || startswith(n, "ISONE_battery"), names_written)
        @test !any(n -> occursin("_100", n) || occursin("_132", n) || occursin("_138", n), names_written)
        @test !any(n -> startswith(n, "PJM_East") && !endswith(n, r"_12[45]"), names_written)  # East on its own buses

        f = nb_read(run, "monthly_factors.csv")
        @test f.month == 1:12
        @test f.factor == [round((680 + 20m) / 600; digits=4) for m in 1:12]

        @test summary isa DataFrame && nrow(summary) == 1
        @test (summary.run[1], summary.thermal_mw[1], summary.renewable_mw[1], summary.hydro_mw[1],
               summary.storage_mw[1]) == ("run", 3500, 3350, 4040, 700)
        @test summary.skipped[1] == "ISONE res_water_heat 30 MW"
    end

    @testset "MGA solutions and years" begin
        fx2 = neighbor_fixture(scratch())
        run2 = only(fx2.runs)
        s = redirect_stdout(() -> build_neighbors(fx2.table, run2; mga="Min", iteration=1, load_dir=fx2.load_dir,
                                                  years=[2001], genx_case=fx2.case), devnull)
        @test (s.thermal_mw[1], s.hydro_mw[1], s.renewable_mw[1], s.skipped[1]) == (1400, 4000, 0, "")
        @test nb_read(run2, "monthly_factors.csv").factor == [round((240 + 10m) / 200; digits=4) for m in 1:12]
        # a portfolio with no hydro: the file holds an empty line, as neighbors.py wrote it
        redirect_stdout(() -> build_neighbors(fx2.table, run2; mga="Max", iteration=1, load_dir=fx2.load_dir,
                                              years=2001:2002, genx_case=fx2.case), devnull)
        @test read(joinpath(run2, "config", "neighbors", "hydro_config.csv"), String) == "\n"
        @test sum(nb_read(run2, "thermal_config.csv").Pmax) ≈ 2500
        # nuclear needs the GenX case
        @test throws(() -> build_neighbors(fx2.table, run2; mga="Max", iteration=1, load_dir=fx2.load_dir,
                                           years=[2001]), ArgumentError,
                     "has hydrogen or nuclear in the neighbor zones (IESO Nuclear_1): give the GenX case")
        @test G.nuclear_costs(fx2.case, [("IESO", "Nuclear_1")])[("IESO", "Nuclear_1")][1] == 10.45
        @test throws(() -> G.nuclear_costs(fx2.case, [("ISONE", "nuclear_1")]), ArgumentError,
                     "has no resource for ISONE's nuclear_1")
        @test throws(() -> build_neighbors(fx2.table, run2; mga="Min", iteration=7, load_dir=fx2.load_dir,
                                           years=2001:2002), ArgumentError, "matches 0 solutions")
        @test_throws Exception build_neighbors(fx2.table, run2; load_dir=fx2.load_dir, years=[2003],
                                               genx_case=fx2.case)                               # no series
    end

    @testset "fuel price columns" begin
        fx5 = neighbor_fixture(scratch())
        run5 = only(fx5.runs)
        build(; kw...) = redirect_stdout(() -> build_neighbors(fx5.table, run5; load_dir=fx5.load_dir, years=[2001],
                                                               genx_case=fx5.case, kw...), devnull)
        # the GenX case's columns for ISO-NE's gas and PJM_East's coal; IESO, not given, keeps the default
        build(fuel_columns=Dict("ISONE" => Dict("gas" => "neng_rest_naturalgas"),
                                "PJM_East" => Dict("coal" => "middle_atlantic_coal")))
        th = nb_read(run5, "thermal_config.csv")
        @test nb_row(th, "ISONE_naturalgas_hframe_cc_moderate_0_35").fuel_price_column == "neng_rest_naturalgas"
        @test nb_row(th, "PJM_East_conventional_steam_coal_1_124").fuel_price_column == "middle_atlantic_coal"
        @test nb_row(th, "IESO_naturalgas_fframe_ct_moderate_0_102").fuel_price_column == "NG_A2E"
        @test all(ismissing, th.fuel_price_column[th.FuelType .== "Uranium"])
        @test G.fuel_column(Dict{String,Any}(), "PJM_Rest", "coal") == "coal_NY"
        # a TOML table gives Dict{String,Any}
        build(fuel_columns=Dict{String,Any}("IESO" => Dict{String,Any}("gas" => "middle_atlantic_naturalgas")))
        ieso_ct = nb_row(nb_read(run5, "thermal_config.csv"), "IESO_naturalgas_fframe_ct_moderate_0_102")
        @test ieso_ct.fuel_price_column == "middle_atlantic_naturalgas"
        @test throws(() -> build(fuel_columns=Dict("Quebec" => Dict("gas" => "x"))), ArgumentError,
                     "fuel_columns names \"Quebec\", which is not a region")
        @test throws(() -> build(fuel_columns=Dict("IESO" => Dict("oil" => "x"))), ArgumentError,
                     "a column for \"oil\"")
        @test throws(() -> build(fuel_columns=Dict("IESO" => Dict("gas" => " "))), ArgumentError, "not a name")
    end

    @testset "regions: PJM_East and PJM_Rest, each with its buses and gas column" begin
        regions = first.(G.NEIGHBOR_BUSES)
        @test Set(values(G.NEIGHBOR_ZONES)) == Set(regions) == Set(keys(G.NEIGHBOR_GAS_COLUMN))
        @test (G.NEIGHBOR_ZONES[10], G.NEIGHBOR_ZONES[11]) == ("PJM_East", "PJM_Rest")
        @test Dict(G.NEIGHBOR_BUSES)["PJM_East"] == [124, 125] && Dict(G.NEIGHBOR_BUSES)["PJM_Rest"] == [132, 134, 138]
        # a run whose buses are still in zone PJM
        fx4 = neighbor_fixture(scratch())
        run4 = only(fx4.runs)
        busfile = joinpath(run4, "config", "grid", "bus_config.csv")
        write(busfile, replace(read(busfile, String), ",PJM_East" => ",PJM", ",PJM_Rest" => ",PJM"))
        @test throws(() -> build_neighbors(fx4.table, run4; load_dir=fx4.load_dir, years=[2001],
                                           genx_case=fx4.case), ArgumentError, "bus 124's zone is PJM, not PJM_East")
    end

    @testset "bus shares from a table" begin
        fx5 = neighbor_fixture(scratch())
        run5 = only(fx5.runs)
        table = joinpath(dirname(run5), "pjm_bus_shares.csv")
        write(table, "region,bus_id,share\nPJM_East,124,0.75\nPJM_East,125,0.25\n" *
                     "PJM_Rest,132,0.5\nPJM_Rest,134,0.3\nPJM_Rest,138,0.2\n")
        tie = G.neighbor_shares(joinpath(run5, "config", "grid"))
        s = G.with_bus_shares(tie, table)
        # ISONE and IESO keep their tie-rating shares; the rows follow NEIGHBOR_BUSES' order
        @test collect(zip(s.region, s.bus_id)) ==
              [("ISONE", 21), ("ISONE", 29), ("ISONE", 35), ("IESO", 102), ("IESO", 103), ("PJM_East", 124),
               ("PJM_East", 125), ("PJM_Rest", 132), ("PJM_Rest", 134), ("PJM_Rest", 138)]
        @test s.share ≈ [0.2, 0.2, 0.6, 0.75, 0.25, 0.75, 0.25, 0.5, 0.3, 0.2]

        summary = redirect_stdout(() -> build_neighbors(fx5.table, run5; load_dir=fx5.load_dir, years=[2001],
                                                        bus_shares=table, genx_case=fx5.case), devnull)
        @test G.read_table(joinpath(run5, "config", "neighbors", "loads.csv")).bus_id ==
              [21, 29, 35, 102, 103, 124, 125, 132, 134, 138]
        st = nb_read(run5, "storage_config.csv")
        @test nb_row(st, "PJM_Rest_battery_moderate_0_132").EndCap ≈ 150      # Juniata gets a share
        @test nb_row(st, "PJM_East_battery_moderate_0_125").EndCap ≈ 25
        @test summary.storage_mw[1] == 700                                    # the regions' totals are kept

        # a table for one region leaves the other's tie-rating shares
        write(table, "region,bus_id,share\nPJM_Rest,132,1\n")
        s = G.with_bus_shares(tie, table)
        @test s[s.region .== "PJM_East", :share] ≈ [8 / 9, 1 / 9]
        @test s[s.region .== "PJM_Rest", :bus_id] == [132]                     # 134 and 138 left out (share 0)

        bad(text) = (write(table, text); () -> G.with_bus_shares(tie, table))
        @test throws(bad("region,bus_id,share\nPJM_Rest,132,0.5\nPJM_Rest,134,0.3\n"), ArgumentError,
                     "PJM_Rest's shares sum to 0.8, not 1")
        @test throws(bad("region,bus_id,share\nPJM_East,132,1\n"), ArgumentError,
                     "bus 132 is not one of PJM_East's external buses (124, 125)")
        @test throws(bad("region,bus_id,share\nPJM,124,1\n"), ArgumentError, "unknown region PJM")
        @test throws(bad("region,bus_id,share\nPJM_East,124,0.5\nPJM_East,124,0.5\n"), ArgumentError,
                     "PJM_East's bus 124 is listed twice")
        @test throws(bad("region,bus_id,share\nPJM_East,124,1.5\nPJM_East,125,-0.5\n"), ArgumentError,
                     "PJM_East's bus 125 has share -0.5")
        @test throws(bad("region,bus,share\nPJM_East,124,1\n"), ArgumentError,
                     "expected columns region, bus_id and share")
    end

    @testset "hydrogen at New York's cost" begin
        fx6 = neighbor_fixture(scratch())
        run6 = only(fx6.runs)
        root = dirname(run6)
        h2 = [("IESO_hydrogen_fframe_ct_moderate_0", 13, 700.0, 0.0),
              ("PJM_East_hydrogen_hframe_cc_retrofitngcc_moderate_0", 10, 900.0, 0.0)]
        rows = vcat(NB_RESULTS, h2)
        table = joinpath(root, "genx_h2.csv")
        CSV.write(table, DataFrame(Resource=first.(rows), Zone=Float64.(getindex.(rows, 2)),
                                   EndCap=getindex.(rows, 3), EndEnergyCap=last.(rows), var"case id"="results",
                                   Iter=0, MGA="Results"))
        case = joinpath(root, "case")
        mkpath(joinpath(case, "system"))
        mkpath(joinpath(case, "resources"))
        mkpath(joinpath(case, "results"))
        fuels(price) = CSV.write(joinpath(case, "system", "Fuels_data.csv"), nb_fuels(; hydrogen=vcat(0.0, price)))
        fuels([29.26, 29.26, 29.26])
        CSV.write(joinpath(case, "resources", "Thermal.csv"),
                  nb_thermal(; resource=["NY_Z_A_hydrogen_fframe_ct_moderate_0", "IESO_hydrogen_fframe_ct_moderate_0",
                                         "PJM_East_hydrogen_hframe_cc_retrofitngcc_moderate_0"],
                             zone=[2, 13, 10], rate=[1.0, 9.72, 6.08]))
        CSV.write(joinpath(case, "results", "capacity.csv"),
                  DataFrame(Resource=first.(rows), Zone=getindex.(rows, 2), EndCap=getindex.(rows, 3),
                            EndEnergyCap=last.(rows)))

        redirect_stdout(() -> build_neighbors(table, run6; load_dir=fx6.load_dir, years=[2001], genx_case=case),
                        devnull)
        th = nb_read(run6, "thermal_config.csv")
        ct = nb_row(th, "IESO_hydrogen_fframe_ct_moderate_0_102")
        @test (ct.UnitType, ct.FuelType, ct.HeatRateLM_1, ct.heat_rate) ==
              ("Combustion Turbine", "Hydrogen", 9.72, 9.72)
        @test ct.COST_1 ≈ 9.72 * 29.26 && ismissing(ct.fuel_price_column) && ct.Pmax ≈ 700 * 0.75
        cc = nb_row(th, "PJM_East_hydrogen_hframe_cc_retrofitngcc_moderate_0_124")
        @test (cc.UnitType, cc.heat_rate) == ("Combined Cycle", 6.08) && cc.COST_1 ≈ 6.08 * 29.26
        @test nb_row(th, "IESO_Nuclear_1_103").COST_1 ≈ NB_NUCLEAR_COST          # nuclear from the same case

        # a case directory as the table is its own case
        out = joinpath(run6, "config", "neighbors", "thermal_config.csv")
        before = read(out, String)
        redirect_stdout(() -> build_neighbors(case, run6; load_dir=fx6.load_dir, years=[2001]), devnull)
        @test read(out, String) == before

        @test throws(() -> build_neighbors(table, run6; load_dir=fx6.load_dir, years=[2001]), ArgumentError,
                     "give the GenX case (--case, or genx_case)")
        @test G.hydrogen_costs(case, [("IESO", "hydrogen_fframe_ct_moderate_0")]) ==
              Dict(("IESO", "hydrogen_fframe_ct_moderate_0") => (9.72, 9.72 * 29.26))
        @test throws(() -> G.hydrogen_costs(case, [("ISONE", "hydrogen_fframe_ct_moderate_0")]), ArgumentError,
                     "gives no heat rate for ISONE's hydrogen_fframe_ct_moderate_0")
        fuels([29.26, 30.0, 29.26])
        @test throws(() -> G.hydrogen_costs(case, [("IESO", "hydrogen_fframe_ct_moderate_0")]), ArgumentError,
                     "the hydrogen price is not one number over time")
        CSV.write(joinpath(case, "system", "Fuels_data.csv"), DataFrame(Time_Index=0:1, No_fuel=0.0))
        @test throws(() -> G.hydrogen_costs(case, [("IESO", "hydrogen_fframe_ct_moderate_0")]), ArgumentError,
                     "has no hydrogen column")
    end

    @testset "growth from EFS" begin
        fx7 = neighbor_fixture(scratch())
        run7 = only(fx7.runs)
        # New York's monthly sums over 2001: baseline 200 MW an hour, ResStock 20m and ComStock 20 (fixture)
        scaling = Dict("base" => 1.2, "res" => 0.5, "com" => 2.0)
        growth = DataFrame(region=["NY", "ISONE", "PJM_East", "PJM_Rest"], base_twh=1.0,
                           other=[0.1, 0.05, 0.2, -0.1], res=[0.05, 0.1, 0.05, 0.0], com=[0.02, 0.02, 0.01, 0.04],
                           ev=0.0)
        f = G.monthly_factors(fx7.load_dir, scaling, [2001]; growth)
        @test names(f) == ["region", "month", "factor"]
        @test f.region == repeat(first.(G.NEIGHBOR_BUSES); inner=12) && f.month == repeat(1:12, 4)
        factor(r) = f[f.region .== r, :factor]
        ny = [round(1.4 + 0.05m; digits=4) for m in 1:12]         # (1.2 x 200 + 0.5 x 20m + 2 x 20) / 200
        @test G.monthly_factors(fx7.load_dir, scaling, [2001]).factor == ny
        @test factor("IESO") == ny                                 # no EFS profiles: New York's factors
        # 1 + 0.2 g_other + 0.5 g_res (20m / 200) + 2 g_com (20 / 200)
        @test factor("ISONE") ≈ [1 + 0.2 * 0.5 + 0.05m * 2 + 0.2 * 1 for m in 1:12]
        @test factor("PJM_East") ≈ [1 + 0.2 * 2 + 0.05m * 1 + 0.2 * 0.5 for m in 1:12]
        @test factor("PJM_Rest") ≈ fill(1 - 0.2 + 0.2 * 2, 12)
        # New York's own growth gives New York's factors
        same = DataFrame(region=["NY", "ISONE"], base_twh=1.0, other=0.1, res=0.05, com=0.02, ev=0.0)
        @test G.monthly_factors(fx7.load_dir, scaling, [2001]; growth=same).factor[1:12] ≈ ny

        redirect_stdout(() -> build_neighbors(fx7.table, run7; load_dir=fx7.load_dir, years=[2001], growth,
                                              genx_case=fx7.case), devnull)
        written = nb_read(run7, "monthly_factors.csv")
        @test names(written) == ["region", "month", "factor"] && nrow(written) == 48
        @test written.factor == G.monthly_factors(fx7.load_dir, NB_SCALING, [2001]; growth).factor

        bad(g) = () -> G.monthly_factors(fx7.load_dir, scaling, [2001]; growth=g)
        @test throws(bad(growth[2:end, :]), ArgumentError, "needs one row for NY")
        @test throws(bad(vcat(growth, DataFrame(region="PJM", base_twh=1.0, other=0.0, res=0.0, com=0.0, ev=0.0))),
                     ArgumentError, "regions PJM, which are not neighbor regions")
        @test throws(bad(DataFrame(region=["NY"], base_twh=1.0, other=0.1, res=0.0, com=0.02, ev=0.0)),
                     ArgumentError, "New York's EFS growth in res is 0.0")
        @test throws(bad(DataFrame(region=["NY", "ISONE"], base_twh=1.0, other=[0.1, -1.0], res=0.05, com=0.02,
                                   ev=0.0)), ArgumentError, "ISONE's monthly factors from EFS are not all positive")
    end

    @testset "growth to GenX's demand" begin
        fx8 = neighbor_fixture(scratch())
        run8 = only(fx8.runs)
        gx = genx_demand_fixture(dirname(run8))
        f = G.genx_factors(gx.case, gx.load)
        @test names(f) == ["region", "month", "factor"]
        @test f.region == repeat(first.(G.NEIGHBOR_BUSES); inner=12) && f.month == repeat(1:12, 4)
        for (k, (region, _)) in enumerate(G.NEIGHBOR_BUSES)
            @test f.factor[f.region .== region] ≈ [(k + m) / 10 for m in 1:12]
        end
        # the scaled load of 2012 adds up to GenX's demand, in each month and over the year
        load = G.read_table(gx.load; types=Dict("datetime" => String))
        demand = G.read_table(joinpath(gx.case, "system", "Demand_data.csv"))
        month = [Dates.month(Date(s[1:10])) for s in load.datetime]
        isone = Dict(r.month => r.factor for r in eachrow(f[f.region .== "ISONE", :]))
        scaled = load.ISONE .* [isone[m] for m in month]
        @test sum(scaled) ≈ sum(demand.Demand_MW_z1)
        @test all(sum(scaled[month .== m]) ≈ sum(demand.Demand_MW_z1[month .== m]) for m in 1:12)

        # monthly_factors and build_neighbors take it as growth, without New York's load series
        growth = G.GenXGrowth(gx.case, gx.load)
        @test G.monthly_factors(joinpath(dirname(run8), "absent"), NB_SCALING, Int[]; growth) == f
        redirect_stdout(() -> build_neighbors(fx8.table, run8; load_dir=fx8.load_dir, years=[2001], growth,
                                              genx_case=fx8.case), devnull)
        written = nb_read(run8, "monthly_factors.csv")
        @test names(written) == ["region", "month", "factor"] && written.factor == f.factor

        # PJM_Rest's growth added: a factor of 1 and the month's mean growth as add_mw (0 for the other regions), so
        # the load of 2012 still adds up to GenX's demand in each month, with the network's hourly swings
        fa = G.genx_factors(gx.case, gx.load; additive=["PJM_Rest"])
        rest = fa.region .== "PJM_Rest"
        @test names(fa) == ["region", "month", "factor", "add_mw"]
        @test all(==(1.0), fa.factor[rest]) && fa.factor[.!rest] == f.factor[.!rest] && all(==(0.0), fa.add_mw[.!rest])
        @test fa.add_mw[rest] ≈ [round(4000 * (1 + 11.5 / 24) * ((4 + m) / 10 - 1); digits=1) for m in 1:12]
        add = Dict(r.month => r.add_mw for r in eachrow(fa[rest, :]))
        added = load.PJM_Rest .+ [add[m] for m in month]
        @test all(abs(sum(added[month .== m]) - sum(demand.Demand_MW_z11[month .== m])) <= 0.05 * count(==(m), month)
                  for m in 1:12)
        @test maximum(added) - minimum(added) < maximum(demand.Demand_MW_z11) - minimum(demand.Demand_MW_z11)
        growth = G.GenXGrowth(gx.case, gx.load; additive=["PJM_Rest"])
        @test G.monthly_factors(joinpath(dirname(run8), "absent"), NB_SCALING, Int[]; growth) == fa
        redirect_stdout(() -> build_neighbors(fx8.table, run8; load_dir=fx8.load_dir, years=[2001], growth,
                                              genx_case=fx8.case), devnull)
        @test nb_read(run8, "monthly_factors.csv").add_mw == fa.add_mw
        @test throws(() -> G.genx_factors(gx.case, gx.load; additive=["PJM"]), ArgumentError,
                     "additive growth for PJM, which are not neighbor regions")
        # IESO's January demand in the fixture is 0.3 of its network load: adding the difference makes the load at
        # night negative
        @test throws(() -> G.genx_factors(gx.case, gx.load; additive=["IESO"]), ArgumentError,
                     "IESO's growth to GenX's demand, added to its load, makes the load in 2012 weather negative " *
                     "in months 1")

        # a case with representative periods, a missing zone or region, and demand of 0
        short = genx_demand_fixture(mktempdir(); hours=8736)
        @test throws(() -> G.genx_factors(short.case, gx.load), ArgumentError, "has 8736 hours, not 8760")
        path = joinpath(gx.case, "system", "Demand_data.csv")
        CSV.write(path, select(demand, Not("Demand_MW_z13")))
        @test throws(() -> G.genx_factors(gx.case, gx.load), ArgumentError, "no column Demand_MW_z13, IESO's demand")
        CSV.write(path, transform(demand, "Demand_MW_z10" => (x -> 0.0 .* x) => "Demand_MW_z10"))
        @test throws(() -> G.genx_factors(gx.case, gx.load), ArgumentError,
                     "PJM_East's monthly factors from GenX's demand are not all positive")
        CSV.write(path, demand)
        CSV.write(gx.load, select(load, Not("PJM_Rest")))
        @test throws(() -> G.genx_factors(gx.case, gx.load), ArgumentError, "has no column PJM_Rest")
    end

    @testset "thermal units merged by fuel and unit type" begin
        fx8 = neighbor_fixture(scratch(); runs=["units", "default", "type"])
        # ISO-NE gains a second combined cycle, a combustion turbine, a steam unit and a biomass unit
        extra = [("NENG_Rest_natural_gas_fired_combined_cycle_1", 1, 400.0, 0.0),
                 ("NENG_Rest_natural_gas_fired_combustion_turbine_1", 1, 500.0, 0.0),
                 ("NENG_Rest_natural_gas_steam_turbine_1", 1, 100.0, 0.0), ("NENG_Rest_biomass_1", 1, 50.0, 0.0)]
        table = joinpath(dirname(fx8.table), "genx_extra.csv")
        CSV.write(table, vcat(CSV.read(fx8.table, DataFrame),
                              DataFrame(Resource=first.(extra), Zone=Float64.(getindex.(extra, 2)),
                                        EndCap=getindex.(extra, 3), EndEnergyCap=last.(extra),
                                        var"case id"="results", Iter=0, MGA="Results")))
        units_run, default_run, type_run = fx8.runs
        build(run; kw...) = redirect_stdout(() -> build_neighbors(table, run; load_dir=fx8.load_dir, years=[2001],
                                                                    genx_case=fx8.case, kw...), devnull)
        build(units_run; thermal="units")
        build(default_run)
        s = build(type_run; thermal="type")
        file(run) = read(joinpath(run, "config", "neighbors", "thermal_config.csv"), String)
        @test file(units_run) == file(default_run)                     # "units" is the default
        for f in ("loads.csv", "renewable_config.csv", "hydro_config.csv", "storage_config.csv",
                  "monthly_factors.csv")
            @test read(joinpath(units_run, "config", "neighbors", f)) ==
                  read(joinpath(type_run, "config", "neighbors", f))
        end
        units, merged = nb_read(units_run, "thermal_config.csv"), nb_read(type_run, "thermal_config.csv")
        @test names(merged) == NB_COLUMNS["thermal_config.csv"]
        # gas steam units are merged with the gas combustion turbines
        type_of(f, t) = (f, t) == ("Natural Gas", "Steam Turbine") ? "Combustion Turbine" : t
        utype = type_of.(units.FuelType, units.UnitType)
        groups = unique(zip(units.region, units.bus_id, units.FuelType, utype))
        # ISO-NE: two combined cycles, a turbine, a steam unit and biomass at 3 buses; coal in PJM_East and nuclear
        # and a turbine in IESO at 2 buses each
        @test nrow(units) == 3 * 5 + 2 + 2 + 2 && nrow(merged) == length(groups) == 3 * 3 + 2 + 2 + 2
        for (r, b, f, t) in groups                                     # capacity by region, bus, fuel and type kept
            u = units[(units.region .== r) .& (units.bus_id .== b) .& (units.FuelType .== f) .& (utype .== t), :]
            m = only(eachrow(merged[(merged.region .== r) .& (merged.bus_id .== b) .& (merged.FuelType .== f) .&
                                    (merged.UnitType .== t), :]))
            @test m.Pmax ≈ sum(u.Pmax) && m.maxRamp10 ≈ sum(u.maxRamp10) && m.maxRampAgc ≈ sum(u.maxRampAgc)
            @test m.heat_rate ≈ sum(u.Pmax .* u.heat_rate) / sum(u.Pmax) && m.HeatRateLM_1 ≈ m.heat_rate
        end
        @test s.thermal_mw[1] == round(Int, sum(units.Pmax))
        cc = nb_row(merged, "ISONE_gas_cc_35")
        # 1,000 MW of combined cycle at 6.4 MMBtu/MWh and 400 MW at 7.2, at 0.6 of each
        @test cc.Pmax ≈ 840 && cc.heat_rate ≈ (1000 * 6.4 + 400 * 7.2) / 1400
        @test (cc.UnitType, cc.FuelType, cc.fuel_price_column, cc.COST_1) ==
              ("Combined Cycle", "Natural Gas", "NG_K", 0.0)
        ct = nb_row(merged, "ISONE_gas_ct_35")                       # 500 MW of turbines and 100 MW of steam
        @test (ct.UnitType, ct.heat_rate) == ("Combustion Turbine", 10.5) && ct.Pmax ≈ 360
        @test !any(contains("gas_st"), merged.Name)
        biomass = nb_row(merged, "ISONE_biomass_st_21")                # other fuels' steam units keep their type
        @test (biomass.UnitType, biomass.COST_1) == ("Steam Turbine", 35.0)
        nuclear = nb_row(merged, "IESO_nuclear_103")
        @test (nuclear.UnitType, nuclear.Pmax) == ("Nuclear", 250.0) && nuclear.COST_1 ≈ NB_NUCLEAR_COST
        @test ismissing(nuclear.fuel_price_column)
        @test nb_row(merged, "PJM_East_coal_st_124").fuel_price_column == "coal_NY"
        @test merged.Name == [G.type_unit_name(r.region, r.FuelType, r.UnitType, r.bus_id) for r in eachrow(merged)]
        @test allunique(merged.Name)
        @test issorted(collect(zip([findfirst(==(r), first.(G.NEIGHBOR_BUSES)) for r in merged.region],
                                   merged.bus_id, merged.FuelType, merged.UnitType)))
        @test throws(() -> build(type_run; thermal="fuel"), ArgumentError, "thermal is \"units\" or \"type\"")
    end

    @testset "storage units merged by bus" begin
        fx9 = neighbor_fixture(scratch(); runs=["units", "bus"])
        units_run, bus_run = fx9.runs
        build(run; kw...) = redirect_stdout(() -> build_neighbors(fx9.table, run; load_dir=fx9.load_dir,
                                                                    years=[2001], genx_case=fx9.case, kw...), devnull)
        build(units_run)
        s = build(bus_run; storage="bus")
        for f in ("loads.csv", "thermal_config.csv", "renewable_config.csv", "hydro_config.csv", "monthly_factors.csv")
            @test read(joinpath(units_run, "config", "neighbors", f)) ==
                  read(joinpath(bus_run, "config", "neighbors", f))
        end
        units, merged = nb_read(units_run, "storage_config.csv"), nb_read(bus_run, "storage_config.csv")
        @test names(merged) == NB_COLUMNS["storage_config.csv"]
        # batteries at PJM_East's two buses and IESO's two, and a battery and pumped storage at PJM_Rest's 134
        @test nrow(units) == 6 && nrow(merged) == 5
        @test merged.Name == ["IESO_storage_102", "IESO_storage_103", "PJM_East_storage_124", "PJM_East_storage_125",
                              "PJM_Rest_storage_134"]
        @test merged.Name == G.storage_unit_name.(merged.region, merged.bus_id)
        for r in eachrow(merged)                                       # power and energy by bus kept
            u = units[units.bus_id .== r.bus_id, :]
            @test r.EndCap ≈ sum(u.EndCap) && r.EndEnergyCap ≈ sum(u.EndEnergyCap)
            @test (r.zone, r.region, r.latitude, r.longitude) == (u.zone[1], u.region[1], u.latitude[1], u.longitude[1])
        end
        rest = nb_row(merged, "PJM_Rest_storage_134")                  # 300 MW for 4 h and 200 MW for 8 h
        @test (rest.EndCap, rest.EndEnergyCap) == (500.0, 2800.0)
        @test s.storage_mw[1] == round(Int, sum(units.EndCap))
        @test throws(() -> build(bus_run; storage="plants"), ArgumentError, "storage is \"units\" or \"bus\"")
    end

    @testset "restored retirements and a capacity requirement" begin
        fx10 = neighbor_fixture(scratch(); runs=["gas", "hydrogen", "rng", "cli"])
        gas_run, h2_run, rng_run, cli_run = fx10.runs
        # GenX retired 300 MW of IESO's turbines, 50 MW and 200 MWh of its batteries and 100 MW of ISO-NE's combined
        # cycle; only IESO's are restored
        retired = Dict("IESO_naturalgas_fframe_ct_moderate_0" => (300.0, 0.0), "IESO_batteries_1" => (50.0, 200.0),
                       "NENG_Rest_naturalgas_hframe_cc_moderate_0" => (100.0, 0.0))
        ret(r) = get(retired, r, (0.0, 0.0))
        table = joinpath(dirname(fx10.table), "genx_retired.csv")
        CSV.write(table, DataFrame(Resource=first.(NB_RESULTS), Zone=Float64.(getindex.(NB_RESULTS, 2)),
                                   EndCap=getindex.(NB_RESULTS, 3), EndEnergyCap=last.(NB_RESULTS),
                                   RetCap=[first(ret(r)) for r in first.(NB_RESULTS)],
                                   RetEnergyCap=[last(ret(r)) for r in first.(NB_RESULTS)], var"case id"="results",
                                   Iter=0, MGA="Results"))
        p = G.neighbor_portfolio(table; restore_retired=["IESO"])
        mw(df, r, t) = only(df[(df.region .== r) .& (df.technology .== t), :mw])
        @test mw(p, "IESO", "naturalgas_fframe_ct_moderate_0") == 800
        @test mw(p, "IESO", "batteries_1") == 150 && only(p[p.technology .== "batteries_1", :mwh]) == 200
        @test mw(p, "ISONE", "naturalgas_hframe_cc_moderate_0") == 1000
        @test G.neighbor_portfolio(table) == G.neighbor_portfolio(fx10.table)
        @test throws(() -> G.neighbor_portfolio(table; restore_retired=["Quebec"]), ArgumentError,
                     "Quebec are not neighbor regions")
        @test throws(() -> G.neighbor_portfolio(fx10.table; restore_retired=["IESO"]), ArgumentError,
                     "has no RetCap and RetEnergyCap")
        # a missing RetCap is an error in a restored region and ignored elsewhere
        function with_gap(resource)
            t = CSV.read(table, DataFrame)
            t.RetCap = allowmissing(Float64.(t.RetCap))
            t.RetCap[t.Resource .== resource] .= missing
            path = joinpath(dirname(table), "genx_gap.csv")
            CSV.write(path, t)
            return path
        end
        @test throws(() -> G.neighbor_portfolio(with_gap("IESO_naturalgas_fframe_ct_moderate_0");
                                                restore_retired=["IESO"]),
                     ArgumentError, "lacks a RetCap or RetEnergyCap value for IESO_naturalgas_fframe_ct_moderate_0")
        @test G.neighbor_portfolio(with_gap("NENG_Rest_naturalgas_hframe_cc_moderate_0"); restore_retired=["IESO"]) == p

        @test G.neighbor_kind.(["Nuclear_1", "naturalgas_fframe_ct_moderate_0", "hydrogen_fframe_ct_moderate_0",
                                "landbasedwind_class3_moderate_0", "distributed_generation_1", "small_hydroelectric_1",
                                "hydroelectric_pumped_storage_1", "batteries_1", "biomass_1"]) ==
              ["nuclear", "gas", "hydrogen", "wind", "solar", "hydro", "storage", "storage", "biomass"]
        @test G.neighbor_kind("res_water_heat_1") === nothing

        # IESO's credit with the restored fleet: hydro (4,040 MW) at a fixed MW, imports in summer, nuclear 1,000 MW,
        # wind 800, gas 800 and storage 150
        credit = Dict("summer" => Dict("nuclear" => 0.94, "gas" => 0.9, "wind" => 0.1, "storage" => 0.5),
                      "winter" => Dict("nuclear" => 0.94, "gas" => 0.9, "wind" => 0.3, "storage" => 0.5))
        credit_mw = Dict("summer" => Dict("hydro" => 2000, "imports" => 100), "winter" => Dict("hydro" => 2500))
        firm(; kw...) = G.FirmCapacity("IESO", 5000, credit; credit_mw, kw...)
        c = G.firm_credit(p, firm())
        @test c["summer"] ≈ 2100 + 940 + 80 + 720 + 75 && c["winter"] ≈ 2500 + 940 + 240 + 720 + 75
        @test G.firm_additions(p, firm()) == ceil((5000 - 3915) / 0.9) == 1206    # summer binds
        @test G.firm_additions(p, G.FirmCapacity("IESO", 3000, credit; credit_mw)) == 0
        d = Dict("requirement_mw" => 5000, "credit" => credit, "credit_mw" => credit_mw, "fuel" => "rng",
                 "fuel_price" => 20)
        f = G.FirmCapacity("IESO", d)
        @test (f.requirement_mw, f.credit, f.credit_mw["summer"]["imports"], f.fuel, f.fuel_price) ==
              (5000.0, credit, 100.0, "rng", 20.0)

        # the errors
        @test throws(() -> G.FirmCapacity("Quebec", 1, credit), ArgumentError, "Quebec is not a neighbor region")
        @test throws(() -> firm(fuel="oil"), ArgumentError, "fuel is \"gas\", \"hydrogen\" or \"rng\"")
        @test throws(() -> firm(fuel="rng"), ArgumentError, "the fuel \"rng\" needs fuel_price")
        @test throws(() -> firm(fuel_price=3.0), ArgumentError, "gas takes the region's weekly gas price")
        @test throws(() -> G.FirmCapacity("IESO", 1, Dict("summer" => Dict("nuclear" => 0.9))), ArgumentError,
                     "the summer credit has none for gas")
        @test throws(() -> G.FirmCapacity("IESO", 1, Dict("summer" => Dict("gas" => 1.5))), ArgumentError,
                     "must lie in [0, 1]")
        @test throws(() -> G.FirmCapacity("IESO", 1, Dict("summer" => Dict("gas" => 0.9, "Nuclear" => 0.9))),
                     ArgumentError, "the summer credit names Nuclear; the kinds of resource are biomass, coal")
        # a kind named with capitals in credit_mw would be counted besides the solution's capacity of that kind
        @test throws(() -> G.FirmCapacity("IESO", 1, Dict("summer" => Dict("gas" => 0.9, "hydro" => 0.5));
                                          credit_mw=Dict("summer" => Dict("Hydro" => 1))), ArgumentError,
                     "credit_mw names Hydro in summer")
        @test throws(() -> G.FirmCapacity("IESO", 1, Dict("summer" => Dict("gas" => 0.9));
                                          credit_mw=Dict("winter" => Dict("hydro" => 1))), ArgumentError,
                     "credit_mw has seasons that credit lacks: winter")
        @test throws(() -> G.FirmCapacity("IESO", merge(d, Dict("requirement" => 1))), ArgumentError,
                     "unknown keys requirement")
        @test throws(() -> G.firm_credit(p, G.FirmCapacity("IESO", 1, Dict("summer" => Dict("gas" => 0.9)))),
                     ArgumentError, "gives no summer credit for")

        build(run; kw...) = redirect_stdout(() -> build_neighbors(table, run; load_dir=fx10.load_dir, years=[2001],
                                                                    genx_case=fx10.case, restore_retired=["IESO"],
                                                                    thermal="type", kw...), devnull)
        s = build(gas_run; firm=[firm()])
        th = nb_read(gas_run, "thermal_config.csv")
        @test names(th) == NB_COLUMNS["thermal_config.csv"]
        @test nb_row(th, "IESO_gas_ct_102").Pmax ≈ 800 * 0.75                   # restored, then merged
        added = th[startswith.(th.Name, "IESO_added_"), :]
        @test added.Name == ["IESO_added_gas_ct_102", "IESO_added_gas_ct_103"]
        @test added.Pmax ≈ 1206 .* [0.75, 0.25]
        @test all(added.UnitType .== "Combustion Turbine") && all(added.FuelType .== "Natural Gas")
        @test all(added.heat_rate .== 9.7) && all(added.HeatRateLM_1 .== 9.7) && all(added.COST_1 .== 0)
        @test all(added.fuel_price_column .== "NG_A2E") && all(added.region .== "IESO")
        @test s.added_mw[1] == 1206 && s.thermal_mw[1] == round(Int, sum(th.Pmax))
        @test throws(() -> build(gas_run; firm=[firm(), firm()]), ArgumentError, "twice")
        # the added gas turbines take the region's column from fuel_columns, as its other gas units do
        build(gas_run; firm=[firm()], fuel_columns=Dict("IESO" => Dict("gas" => "middle_atlantic_naturalgas")))
        th = nb_read(gas_run, "thermal_config.csv")
        @test all(th.fuel_price_column[(th.region .== "IESO") .& (th.FuelType .== "Natural Gas")] .==
                  "middle_atlantic_naturalgas")

        # hydrogen at the case's price or a given one, and rng at its price
        build(h2_run; firm=[firm(fuel="hydrogen")])
        h2 = nb_read(h2_run, "thermal_config.csv")
        h2 = h2[startswith.(h2.Name, "IESO_added_"), :]
        @test h2.Name == ["IESO_added_hydrogen_ct_102", "IESO_added_hydrogen_ct_103"]
        @test all(h2.FuelType .== "Hydrogen") && all(ismissing, h2.fuel_price_column)
        @test h2.COST_1 ≈ fill(9.7 * 29.26, 2)
        build(h2_run; firm=[firm(fuel="hydrogen", fuel_price=5.0)])
        @test nb_row(nb_read(h2_run, "thermal_config.csv"), "IESO_added_hydrogen_ct_103").COST_1 ≈ 9.7 * 5
        @test throws(() -> redirect_stdout(() -> build_neighbors(table, h2_run; load_dir=fx10.load_dir, years=[2001],
                                                                 firm=[firm(fuel="hydrogen")]), devnull),
                     ArgumentError, "the hydrogen turbines added to IESO have no fuel_price")
        build(rng_run; firm=[firm(fuel="rng", fuel_price=20.0)])
        r = nb_row(nb_read(rng_run, "thermal_config.csv"), "IESO_added_rng_ct_102")
        @test (r.FuelType, r.COST_1, r.Pmax) == ("rng", 9.7 * 20, 1206 * 0.75) && ismissing(r.fuel_price_column)
        # no shortfall: nothing added
        s = build(rng_run; firm=[G.FirmCapacity("IESO", 3000, credit; credit_mw)])
        @test s.added_mw[1] == 0 && !any(contains("_added_"), nb_read(rng_run, "thermal_config.csv").Name)

        # the command line: --restore-retired and --firm (a JSON file of requirements by region)
        json = joinpath(dirname(cli_run), "firm.json")
        write(json, JSON.json(Dict("IESO" => d)))
        args = ["neighbors", "--genx", table, "--run", cli_run, "--load-dir", fx10.load_dir, "--years", "2001",
                "--case", fx10.case, "--thermal", "type", "--restore-retired", "IESO", "--firm", json]
        @test redirect_stdout(() -> G.run_command(args; testing=true), devnull) == 0
        th = nb_read(cli_run, "thermal_config.csv")
        @test nb_row(th, "IESO_gas_ct_103").Pmax ≈ 800 * 0.25
        @test nb_row(th, "IESO_added_rng_ct_103").COST_1 ≈ 9.7 * 20
    end

    @testset "command line" begin
        fx3 = neighbor_fixture(scratch())
        run3 = only(fx3.runs)
        args = ["neighbors", "--genx", fx3.table, "--run", run3, "--mga", "Min", "--iter", "1", "--load-dir",
                fx3.load_dir, "--years", "2001-2002", "--case", fx3.case]
        @test redirect_stdout(() -> G.run_command(args; testing=true), devnull) == 0
        @test sum(nb_read(run3, "thermal_config.csv").Pmax) ≈ 1400
        @test nb_read(run3, "monthly_factors.csv").factor == [round((680 + 20m) / 600; digits=4) for m in 1:12]
        table = joinpath(dirname(run3), "pjm_bus_shares.csv")
        write(table, "region,bus_id,share\nPJM_East,124,0.5\nPJM_East,125,0.5\n")
        @test redirect_stdout(() -> G.run_command(vcat(args, ["--bus-shares", table]); testing=true), devnull) == 0
        @test nb_read(run3, "loads.csv")[6:7, :share] == [0.5, 0.5]

        # --growth efs reads EFS's state files: New York's and those of each region's states
        efs = joinpath(dirname(run3), "efs")
        mkpath(efs)
        grow = Dict("NY" => (110.0, 30.0), "ISONE" => (101.0, 40.0), "PJM_East" => (120.0, 20.0),
                    "PJM_Rest" => (105.0, 25.0))                     # 2040's other and heating load, MW
        for (region, states) in ["NY" => ["NY"]; G.EFS_STATES], state in states
            other, heat = grow[region]
            rows = ["Year,LocalHourID,Sector,Subsector,LoadMW", "2018,1,Industrial,other,100",
                    "2018,1,Residential,space heating and cooling,20", "2018,1,Commercial,water heating,10",
                    "2040,1,Industrial,other,$other", "2040,1,Residential,space heating and cooling,$heat",
                    "2040,1,Commercial,water heating,11"]
            write(G.efs_path(efs, "High", "Moderate", state), join(rows, "\n") * "\n")
        end
        ny = nb_read(run3, "monthly_factors.csv").factor
        @test throws(() -> G.run_command(vcat(args, ["--growth", "efs"]); testing=true), ArgumentError,
                     "--growth efs needs --efs-dir")
        @test redirect_stdout(() -> G.run_command(vcat(args, ["--growth", "efs", "--efs-dir", efs]); testing=true),
                              devnull) == 0
        f = nb_read(run3, "monthly_factors.csv")
        growth = G.efs_growth(efs, "High", "Moderate", 2040)
        @test f.factor == G.monthly_factors(fx3.load_dir, NB_SCALING, 2001:2002; growth).factor
        @test f.factor[f.region .== "IESO"] == ny
        @test f.factor[f.region .== "ISONE"] != f.factor[f.region .== "PJM_East"]
        @test throws(() -> G.run_command(vcat(args, ["--growth", "efs", "--efs-dir", efs, "--efs-year", "2030"]);
                                         testing=true), ArgumentError, "has no year 2030")

        # --growth genx reads the case's demand (--case) and the network load of 2012 (--neighbor-load)
        gx = genx_demand_fixture(dirname(run3); case=fx3.case)            # the case that also prices the nuclear
        nocase = args[1:end-2]                                              # args without --case
        @test throws(() -> G.run_command(vcat(nocase, ["--growth", "genx", "--neighbor-load", gx.load]); testing=true),
                     ArgumentError, "--growth genx needs the GenX case")
        @test throws(() -> G.run_command(vcat(args, ["--growth", "genx"]); testing=true),
                     ArgumentError, "--growth genx needs --neighbor-load")
        @test redirect_stdout(() -> G.run_command(vcat(args, ["--growth", "genx", "--neighbor-load", gx.load]);
                                                  testing=true), devnull) == 0
        @test nb_read(run3, "monthly_factors.csv").factor == G.genx_factors(gx.case, gx.load).factor

        # --thermal type: one unit per region, bus, fuel and unit type
        @test redirect_stdout(() -> G.run_command(vcat(args, ["--thermal", "type"]); testing=true), devnull) == 0
        th = nb_read(run3, "thermal_config.csv")
        @test th.Name == ["ISONE_gas_cc_21", "ISONE_gas_cc_29", "ISONE_gas_cc_35", "IESO_nuclear_102",
                          "IESO_nuclear_103"]
        @test sum(th.Pmax) ≈ 1400

        # --storage bus: one storage unit per bus, for the least-cost solution, which has storage
        least_cost = ["neighbors", "--genx", fx3.table, "--run", run3, "--load-dir", fx3.load_dir, "--years", "2001",
                      "--case", fx3.case]
        @test redirect_stdout(() -> G.run_command(vcat(least_cost, ["--storage", "bus"]); testing=true), devnull) == 0
        @test nb_read(run3, "storage_config.csv").Name == ["IESO_storage_102", "IESO_storage_103",
                                                           "PJM_East_storage_124", "PJM_East_storage_125",
                                                           "PJM_Rest_storage_134"]

        # --growth genx with the merged thermal and storage units
        @test redirect_stdout(() -> G.run_command(vcat(least_cost, ["--growth", "genx", "--neighbor-load", gx.load,
                                                                   "--thermal", "type", "--storage", "bus"]);
                                                  testing=true), devnull) == 0
        @test nb_read(run3, "monthly_factors.csv").factor == G.genx_factors(gx.case, gx.load).factor
        @test "ISONE_gas_cc_35" in nb_read(run3, "thermal_config.csv").Name
        @test nb_read(run3, "storage_config.csv").Name == G.storage_unit_name.(
            ["IESO", "IESO", "PJM_East", "PJM_East", "PJM_Rest"], [102, 103, 124, 125, 134])
    end
end
