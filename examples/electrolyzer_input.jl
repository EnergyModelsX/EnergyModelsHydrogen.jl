using Pkg
# Activate the local environment including EnergyModelsHydrogen, EnergyModelsInputs, and SCIP
Pkg.activate(@__DIR__)
# Use dev version if run as part of tests
haskey(ENV, "EMX_TEST") && Pkg.develop(path = joinpath(@__DIR__, ".."))
# Install the dependencies.
Pkg.instantiate()

# Import the required packages
using EnergyModelsBase
using EnergyModelsHydrogen
using EnergyModelsInputs
using JuMP
using PrettyTables
using SCIP
using TimeStruct

"""
    generate_electrolyzer_input_example_data()

Generate the data for an example of an electrolyzer system from the input files in the
folder `data/electrolyzer/Default`. The case file `case_electrolyzer.yml` contains an
electricity source, a `SimpleElectrolyzer`, a `SimpleHydrogenStorage`, and a hydrogen
demand. The links use the anchor `default_direct` of the file `techs.yml`.

The electricity price is read from the file `time_series/el_price.csv`. It is low in the
first two operational periods and high in the fifth. The storage is charged with the
hydrogen produced in the periods with low prices and discharged in the periods with high
prices.
"""
function generate_electrolyzer_input_example_data()
    @info "Generate case data from input files - Electrolyzer example"

    # Variables for the individual entries of the time structure
    op_duration = 4 # Each operational period has a duration of 4 h
    op_number = 6   # There are in total 6 operational periods in each strategic period
    operational_periods = SimpleTimes(op_number, op_duration)

    # The total time within a strategic period is given by 8760 h
    # This implies that the individual operational period are scaled:
    # Each operational period is scaled with a factor of 8760/4/6 = 365
    op_per_strat = 8760

    # Creation of the time structure
    sp_duration = 5 # Each strategic period has a duration of 5 a
    sp_number = 2   # There are in total 2 strategic periods
    T = TwoLevel(sp_number, sp_duration, operational_periods; op_per_strat)

    # Read the resources, the model type, the nodes, and the links from the input files
    datafolder = joinpath(@__DIR__, "data", "electrolyzer")
    case, model = setup_case(datafolder, OperationalModel, T, BaseCase("case_electrolyzer"))
    return case, model
end

# Generate the case and model data and run the model
case, model = generate_electrolyzer_input_example_data()
optimizer = optimizer_with_attributes(SCIP.Optimizer, MOI.Silent() => true)
m = run_model(case, model, optimizer)

"""
    process_electrolyzer_input_results(m, case)

Function for processing the results to be represented in a table afterwards.
"""
function process_electrolyzer_input_results(m, case)
    # Extract the nodes and the operational periods of the first strategic period
    𝒩 = get_nodes(case)
    elect = match_node("electrolyzer", 𝒩)
    h2_stor = match_node("h2_storage", 𝒩)
    𝒯ᴵⁿᵛ = strategic_periods(get_time_struct(case))
    ops = collect(first(𝒯ᴵⁿᵛ))

    # Set up the individual named tuples as a single named tuple
    table = [
        (
            t = repr(t),
            elect_use = round(value(m[:cap_use][elect, t]); digits = 2),
            stor_charge = round(value(m[:stor_charge_use][h2_stor, t]); digits = 2),
            stor_discharge = round(value(m[:stor_discharge_use][h2_stor, t]); digits = 2),
            stor_level = round(value(m[:stor_level][h2_stor, t]); digits = 2),
        ) for t ∈ ops
    ]
    return table
end

# Display some results
table = process_electrolyzer_input_results(m, case)

@info(
    "Individual results from the electrolyzer and the storage in the first strategic period:\n" *
    "The electrolyzer runs at its capacity in the periods with the lowest electricity\n" *
    "prices and charges the storage with the hydrogen that is not required by the demand.\n" *
    "The storage is discharged in the periods with the highest prices, in which the\n" *
    "electrolyzer reduces its usage, in the fifth period to its minimum load."
)
pretty_table(table)
