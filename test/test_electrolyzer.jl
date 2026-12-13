# Declare all resources of the case
power = ResourceCarrier("Power", 0.0)
h2 = ResourceCarrier("H₂", 0.0)
co2 = ResourceEmit("CO₂", 1.0)

# Declare the tested types of `AbstractElectrolyzer`
elec_types = [SimpleElectrolyzer, Electrolyzer]

"""
    elec_modeltype(; invest = false)

Create the model type of the `AbstractElectrolyzer` tests. The emission limit is not
binding and CO₂ is free of cost. An `InvestmentModel` without discounting is created if
`invest = true`.
"""
function elec_modeltype(; invest = false)
    limit = Dict(co2 => FixedProfile(100))
    price = Dict(co2 => FixedProfile(0))
    return invest ? InvestmentModel(limit, price, co2, 0.0) :
           OperationalModel(limit, price, co2)
end

# Declare the investment model type that is used in several tests
elec_inv_modeltype = elec_modeltype(; invest = true)

"""
    elec_case(; kwargs...)

Create the `Case` and `modeltype` for the `AbstractElectrolyzer` tests. A power source
with a distinct price in each operational period supplies an electrolyzer (variable OPEX of
5 per unit of power and 0.62 units of hydrogen per unit of power) that supplies a hydrogen
sink. The deficit penalty of the sink is 50 per unit of hydrogen, so that the electrolyzer
covers the demand of 3.1 if the power costs less than 0.62 * 50 - 5 = 26 per unit (less for
the degraded `Electrolyzer`), and the sink takes the deficit otherwise.

The default case has two strategic periods of different lengths with 5 operational periods
of 100 to 200 h. The power is cheap in the periods 1 to 3 and expensive in the periods 4
and 5. The degradation is 10 % per 1000 h, and the stack replacement and the minimum load
of 0.25 do not matter, as the stack replacement is prohibitive and the demand requires a
load of 0.5.
"""
function elec_case(;
    elec_type = SimpleElectrolyzer,
    𝒯 = TwoLevel([1, 2], SimpleTimes([100, 100, 200, 200, 200]); op_per_strat = 800.0),
    cap = FixedProfile(10),
    data = ExtensionData[],
    load_limits = LoadLimits(0.25, 1.0),
    degradation_rate = 10,
    stack_cost = FixedProfile(1e6),
    stack_lifetime = 60000,
    price = OperationalProfile([8, 12, 16, 30, 40]),
    demand = FixedProfile(3.1),
    modeltype = elec_modeltype(),
)
    # Define the different resources
    𝒫 = [power, h2, co2]

    # Create the nodes
    𝒩 = [
        RefSource(
            "power source",
            FixedProfile(20),
            price,
            FixedProfile(0),
            Dict(power => 1),
        ),
        elec_type(
            "electrolyzer",
            cap,
            FixedProfile(5),
            FixedProfile(2),
            Dict(power => 1),
            Dict(h2 => 0.62),
            data,
            load_limits,
            degradation_rate,
            stack_cost,
            stack_lifetime,
        ),
        RefSink(
            "H₂ sink",
            demand,
            Dict(:surplus => FixedProfile(0), :deficit => FixedProfile(50)),
            Dict(h2 => 1),
        ),
    ]

    # Connect the nodes
    ℒ = [
        Direct("power source-electrolyzer", 𝒩[1], 𝒩[2]),
        Direct("electrolyzer-H₂ sink", 𝒩[2], 𝒩[3]),
    ]

    # Input data structure
    case = Case(𝒯, 𝒫, [𝒩, ℒ])

    return case, modeltype
end

function elec_model(; kwargs...)
    case, modeltype = elec_case(; kwargs...)
    m = create_model(case, modeltype)
    return m, case, modeltype
end

# Test that the fields of an `AbstractElectrolyzer` are correctly checked
# - EMB.check_node(n::AbstractElectrolyzer, 𝒯::TimeStructure, modeltype::EnergyModel, check_timeprofiles::Bool)
@testset "Check functions" begin
    # Set the global to true to suppress the error message
    EMB.TEST_ENV = true

    # Test that a negative stack lifetime is caught for all types
    for elec_type ∈ elec_types
        @test_throws AssertionError elec_model(; elec_type, stack_lifetime = -1000)
    end

    # Test that the default checks are called through a negative capacity
    @test_throws AssertionError elec_model(; cap = FixedProfile(-10))

    # Test that a negative minimum load and a maximum load below the minimum load are
    # caught
    # - EMH.check_load_lim(n, 𝒯::TimeStructure)
    @test_throws AssertionError elec_model(; load_limits = LoadLimits(-0.25, 1.0))
    @test_throws AssertionError elec_model(; load_limits = LoadLimits(0.5, 0.25))

    # Test that a degradation rate outside the range [0, 100) is caught at both ends
    for degradation_rate ∈ [-0.1, 100]
        @test_throws AssertionError elec_model(; degradation_rate)
    end

    # Test that a stack replacement cost that cannot be indexed by a strategic period is
    # caught
    @test_throws AssertionError elec_model(; stack_cost = OperationalProfile(ones(5)))

    # Test that a negative stack replacement cost in the second strategic period is caught
    @test_throws AssertionError elec_model(; stack_cost = StrategicProfile([500, -500]))

    # Set the global to false to allow for error messages again
    EMB.TEST_ENV = false
end

# Test that the utility functions of the `AbstractElectrolyzer` types return the correct
# values
@testset "Utility functions" begin
    # Create one node per type with and without investment data, the time structure, and
    # the model types for the indexed extraction functions
    𝒯 = TwoLevel(2, 1, SimpleTimes(5, 1))
    𝒯ᴵⁿᵛ = strategic_periods(𝒯)
    t_inv = first(𝒯ᴵⁿᵛ)
    t = first(𝒯)
    op_modeltype = elec_modeltype()
    inv_data = SingleInvData(
        FixedProfile(12000),
        FixedProfile(20),
        ContinuousInvestment(FixedProfile(0), FixedProfile(20)),
    )
    args = ("electrolyzer", FixedProfile(10), FixedProfile(5), FixedProfile(2))
    args_io = (Dict(power => 1), Dict(h2 => 0.62))
    args_elec = (LoadLimits(0.25, 1.2), 7, FixedProfile(500), 60000)
    nodes = [
        elec_type(args..., args_io..., ExtensionData[], args_elec...)
        for elec_type ∈ elec_types
    ]
    nodes_inv = [
        elec_type(args..., args_io..., ExtensionData[inv_data], args_elec...)
        for elec_type ∈ elec_types
    ]

    @testset "Identification functions" begin
        # Test the functions of EnergyModelsBase
        @test all(has_input(n) for n ∈ nodes)
        @test all(has_output(n) for n ∈ nodes)
        @test all(has_capacity(n) for n ∈ nodes)
        @test all(has_opex(n) for n ∈ nodes)
        @test all(!has_emissions(n) for n ∈ nodes)
    end

    @testset "Extraction functions" begin
        @testset "$(nameof(typeof(n)))" for n ∈ nodes
            # Test the functions of EnergyModelsBase
            @test capacity(n) == FixedProfile(10)
            @test all(capacity(n, t) == 10 for t ∈ 𝒯)
            @test opex_var(n) == FixedProfile(5)
            @test all(opex_var(n, t) == 5 for t ∈ 𝒯)
            @test opex_fixed(n) == FixedProfile(2)
            @test all(opex_fixed(n, t_inv) == 2 for t_inv ∈ 𝒯ᴵⁿᵛ)
            @test inputs(n) == [power]
            @test inputs(n, power) == 1
            @test outputs(n) == [h2]
            @test outputs(n, h2) == 0.62
            @test node_data(n) == ExtensionData[]

            # Test the new functions of the package
            @test EMH.degradation_rate(n) == 7
            @test EMH.stack_replacement_cost(n) == FixedProfile(500)
            @test all(EMH.stack_replacement_cost(n, t_inv) == 500 for t_inv ∈ 𝒯ᴵⁿᵛ)
            @test EMH.stack_lifetime(n) == 60000
            @test EMH.min_load(n) == FixedProfile(0.25)
            @test all(EMH.min_load(n, t) == 0.25 for t ∈ 𝒯)
            @test EMH.max_load(n) == FixedProfile(1.2)
            @test all(EMH.max_load(n, t) == 1.2 for t ∈ 𝒯)
        end

        # Test the functions of EnergyModelsBase
        @test all(node_data(n) == ExtensionData[inv_data] for n ∈ nodes_inv)

        # Test the new methods of the package for functions of TimeStruct
        pers = EMH.ElecPeriods(𝒯ᴵⁿᵛ, t_inv, t, false)
        @test TS.strat_periods(pers) == 𝒯ᴵⁿᵛ

        # Test the new functions of the package, including the internal iteration state
        load_limits = LoadLimits(0.25, 1.2)
        @test EMH.min_load(load_limits) == FixedProfile(0.25)
        @test all(EMH.min_load(load_limits, t) == 0.25 for t ∈ 𝒯)
        @test EMH.max_load(load_limits) == FixedProfile(1.2)
        @test all(EMH.max_load(load_limits, t) == 1.2 for t ∈ 𝒯)
        @test EMH.strat_per(pers) == t_inv
        @test EMH.op_per(pers) == t
        @test !EMH.is_last(pers)
        pers.last = true
        @test EMH.is_last(pers)

        # Test that the maximum capacity is the installed capacity without investment data
        # and the maximum installed capacity with investment data
        # - EMH.capacity_max(n::AbstractElectrolyzer, t_inv, modeltype::EnergyModel)
        # - EMH.capacity_max(n::AbstractElectrolyzer, t_inv, modeltype::AbstractInvestmentModel)
        @test all(EMH.capacity_max(n, t_inv, op_modeltype) == 10 for n ∈ nodes)
        @test all(EMH.capacity_max(n, t_inv, op_modeltype) == 10 for n ∈ nodes_inv)
        @test all(EMH.capacity_max(n, t_inv, elec_inv_modeltype) == 10 for n ∈ nodes)
        @test all(EMH.capacity_max(n, t_inv, elec_inv_modeltype) == 20 for n ∈ nodes_inv)
    end
end

# The types of `AbstractElectrolyzer` and `LoadLimits` have no outer constructors

# Test that the constraints of the `AbstractElectrolyzer` types are correctly implemented
@testset "Constraint implementation" begin
    function elec_standard_test(m, case)
        # Extract the individual elements
        n = get_nodes(case)[2]
        𝒯 = get_time_struct(case)
        𝒯ᴵⁿᵛ = strategic_periods(𝒯)

        # Reassign the values of the variables
        var_on = value.(m[:elect_on_b][n, :])
        var_use_sp = value.(m[:elect_use_sp][n, :])
        var_prev_use_sp = value.(m[:elect_prev_use_sp][n, :])
        var_prev_use = value.(m[:elect_prev_use][n, :])
        var_replace = value.(m[:elect_stack_replace_b][n, :])
        var_pen = value.(m[:elect_efficiency_penalty][n, :])
        var_inst = value.(m[:cap_inst][n, :])
        var_use = value.(m[:cap_use][n, :])

        # Test the variables: binaries, non-negative usages, penalty in [0, 1], and usage
        # of the representative periods only with representative periods
        # - EMB.variables_node(m, 𝒩ᴱᴸ::Vector{<:AbstractElectrolyzer}, 𝒯::TimeStructure, modeltype::EnergyModel)
        @test all(is_binary(m[:elect_on_b][n, t]) for t ∈ 𝒯)
        @test all(is_binary(m[:elect_stack_replace_b][n, t_inv]) for t_inv ∈ 𝒯ᴵⁿᵛ)
        @test all(
            is_fixed(m[:elect_prev_use][n, t]) ||
            lower_bound(m[:elect_prev_use][n, t]) == 0
        for t ∈ 𝒯)
        @test all(
            is_fixed(m[:elect_prev_use_sp][n, t_inv]) ||
            lower_bound(m[:elect_prev_use_sp][n, t_inv]) == 0
        for t_inv ∈ 𝒯ᴵⁿᵛ)
        @test all(lower_bound(m[:elect_use_sp][n, t_inv]) == 0 for t_inv ∈ 𝒯ᴵⁿᵛ)
        @test all(
            lower_bound(m[:elect_efficiency_penalty][n, t]) == 0 &&
            upper_bound(m[:elect_efficiency_penalty][n, t]) == 1
        for t ∈ 𝒯)
        @test haskey(object_dictionary(m), :elect_use_rp) == has_repr_periods(𝒯)

        # Test that the usage of a strategic period is the sum of the usage of its
        # operational periods in units of 1000 h
        # - EMH.constraints_usage(m, n::AbstractElectrolyzer, 𝒯ᴵⁿᵛ, modeltype::EnergyModel)
        @test all(
            isapprox(
                var_use_sp[t_inv] * 1000,
                sum(var_on[t] * scale_op_sp(t_inv, t) for t ∈ t_inv);
                atol = TEST_ATOL,
            )
        for t_inv ∈ 𝒯ᴵⁿᵛ)

        # Test that the usage of a representative period is the sum of the usage of its
        # operational periods in units of 1000 h
        # - EMH.constraints_usage_iterate(m, n::AbstractElectrolyzer, prev_pers::PreviousPeriods, elec_pers::ElecPeriods, per, ::Type{<:RepresentativePeriods}, modeltype::EnergyModel)
        if has_repr_periods(𝒯)
            @test all(
                isapprox(
                    value(m[:elect_use_rp][n, t_rp]) * 1000,
                    sum(var_on[t] * scale_op_sp(t_inv, t) for t ∈ t_rp);
                    atol = TEST_ATOL,
                )
            for t_inv ∈ 𝒯ᴵⁿᵛ for t_rp ∈ repr_periods(t_inv))
        end

        # Test that the usage up to the end of a strategic period, extended to its
        # duration, stays below the stack lifetime
        # - EMH.constraints_usage(m, n::AbstractElectrolyzer, 𝒯ᴵⁿᵛ, modeltype::EnergyModel)
        @test all(
            EMH.stack_lifetime(n) / 1000 ⪆
                var_prev_use_sp[t_inv] + var_use_sp[t_inv] * duration_strat(t_inv)
        for t_inv ∈ 𝒯ᴵⁿᵛ)

        # Test that the previous usage of the first strategic period is fixed to 0 and
        # that of later ones is the usage up to the end of the previous strategic period,
        # extended to its duration, unless the stack is replaced
        # - EMH.constraints_usage_sp(m, n::AbstractElectrolyzer, prev_pers::PreviousPeriods{Nothing, Nothing, Nothing}, t_inv::TS.AbstractStrategicPeriod, modeltype::EnergyModel)
        # - EMH.constraints_usage_sp(m, n::AbstractElectrolyzer, prev_pers::PreviousPeriods{<:TS.AbstractStrategicPeriod, Nothing, Nothing}, t_inv::TS.AbstractStrategicPeriod, modeltype::EnergyModel)
        t_inv_1 = first(𝒯ᴵⁿᵛ)
        @test is_fixed(m[:elect_prev_use_sp][n, t_inv_1])
        @test var_prev_use_sp[t_inv_1] == 0
        @test all(
            isapprox(
                var_prev_use_sp[t_inv],
                (
                    var_prev_use_sp[t_inv_prev] + var_use_sp[t_inv_prev] *
                    duration_strat(t_inv_prev)
                ) * (1 - round(var_replace[t_inv]));
                atol = TEST_ATOL,
            )
        for (t_inv_prev, t_inv) ∈ withprev(𝒯ᴵⁿᵛ) if !isnothing(t_inv_prev))

        # Test that the previous usage grows with the usage of the previous operational
        # period, that of the first period of a representative period or scenario is that
        # of the first period of the previous representative period plus its usage, and
        # that of the first period of a strategic period is that of the strategic period
        # - EMH.constraints_previous_usage(m, n::AbstractElectrolyzer, prev_pers::PreviousPeriods, elec_pers::ElecPeriods, modeltype::EnergyModel)
        # - EMH.constraints_previous_usage(m, n::AbstractElectrolyzer, prev_pers::PreviousPeriods{<:TS.AbstractStrategicPeriod, Nothing, Nothing}, elec_pers::ElecPeriods, modeltype::EnergyModel)
        # - EMH.constraints_previous_usage(m, n::AbstractElectrolyzer, prev_pers::PreviousPeriods{<:EMB.NothingPeriod, <:TS.AbstractRepresentativePeriod, Nothing}, elec_pers::ElecPeriods, modeltype::EnergyModel)
        function prev_use_exp(t_inv, t_rp_prev, t_prev)
            isnothing(t_prev) || return var_prev_use[t_prev] +
                duration(t_prev) * var_on[t_prev] / 1000
            isnothing(t_rp_prev) || return var_prev_use[first(t_rp_prev)] +
                value(m[:elect_use_rp][n, t_rp_prev])
            return var_prev_use_sp[t_inv]
        end
        @test all(
            isapprox(
                var_prev_use[t],
                prev_use_exp(t_inv, t_rp_prev, t_prev);
                atol = TEST_ATOL,
            )
        for t_inv ∈ 𝒯ᴵⁿᵛ
        for (t_rp_prev, t_rp) ∈ withprev(repr_periods(t_inv))
        for t_scp ∈ opscenarios(t_rp)
        for (t_prev, t) ∈ withprev(t_scp))

        # Test that the previous usage is fixed to 0 in the first operational period of the
        # first strategic period, of its first representative period, and of each scenario
        # - EMH.constraints_previous_usage(m, n::AbstractElectrolyzer, prev_pers::PreviousPeriods{Nothing, Nothing, Nothing}, elec_pers::ElecPeriods, modeltype::EnergyModel)
        per_fix = [first(t_scp) for t_scp ∈ opscenarios(first(repr_periods(t_inv_1)))]
        @test all(
            is_fixed(m[:elect_prev_use][n, t]) && var_prev_use[t] == 0
        for t ∈ per_fix)

        # Test that the efficiency penalty decreases linearly with the degradation rate in
        # % per 1000 h and the previous usage
        # - EMB.create_node(m, n::AbstractElectrolyzer, 𝒯::TimeStructure, 𝒫, modeltype::EnergyModel)
        @test all(
            isapprox(
                var_pen[t],
                1 - EMH.degradation_rate(n) / 100 * var_prev_use[t];
                atol = TEST_ATOL,
            )
        for t ∈ 𝒯)

        # Test that the fixed OPEX is that of the installed capacity at the start of the
        # strategic period plus the replacement cost, divided by the duration as the
        # objective multiplies the fixed OPEX with it
        # - EMB.create_node(m, n::AbstractElectrolyzer, 𝒯::TimeStructure, 𝒫, modeltype::EnergyModel)
        @test all(
            isapprox(
                value(m[:opex_fixed][n, t_inv]),
                (
                    opex_fixed(n, t_inv) +
                    round(var_replace[t_inv]) *
                    EMH.stack_replacement_cost(n, t_inv) / duration_strat(t_inv)
                ) * var_inst[first(t_inv)];
                atol = TEST_ATOL,
            )
        for t_inv ∈ 𝒯ᴵⁿᵛ)

        # Test that the usage stays between the minimum and maximum load of the installed
        # capacity if the electrolyzer is on and is 0 otherwise
        # - EMB.constraints_capacity(m, n::AbstractHydrogenNetworkNode, 𝒯::TimeStructure, var, modeltype::EnergyModel)
        @test all(
            EMH.min_load(n, t) * var_inst[t] * round(var_on[t]) ⪅ var_use[t]
        for t ∈ 𝒯)
        @test all(
            var_use[t] ⪅ EMH.max_load(n, t) * var_inst[t] * round(var_on[t])
        for t ∈ 𝒯)

        # Test that the outlet flow is proportional to the usage, and to the efficiency
        # penalty for an `Electrolyzer`, with one quadratic equality per operational period
        # - EMB.constraints_flow_out(m, n::Electrolyzer, 𝒯::TimeStructure, modeltype::EnergyModel)
        @test all(
            isapprox(
                value(m[:flow_out][n, t, h2]),
                var_use[t] * outputs(n, h2) * (isa(n, Electrolyzer) ? var_pen[t] : 1);
                atol = TEST_ATOL,
            )
        for t ∈ 𝒯)
        @test length(all_constraints(m, QuadExpr, MOI.EqualTo{MOI.Float64})) ==
            (isa(n, Electrolyzer) ? length(𝒯) : 0)
    end

    # Create, optimize, and test the model through the standard tests
    elec_optimize =
        (; kwargs...) -> element_optimize(elec_model, elec_standard_test; kwargs...)

    # Declare the usage and the objective of both types
    # Sp1: penalty 1, 0.99, 0.98 in the periods 1 to 3, the usage is the demand 3.1
    #      divided by 0.62 and by the penalty for an `Electrolyzer`
    # Sp2: penalty 0.96, 0.95, 0.94 in the periods 1 to 3
    exp_use = Dict(
        SimpleElectrolyzer => StrategicProfile([
            OperationalProfile([5, 5, 5, 0, 0]),
            OperationalProfile([5, 5, 5, 0, 0]),
        ]),
        Electrolyzer => StrategicProfile([
            OperationalProfile([5 / 1, 5 / 0.99, 5 / 0.98, 0, 0]),
            OperationalProfile([5 / 0.96, 5 / 0.95, 5 / 0.94, 0, 0]),
        ]),
    )
    # Costs per strategic period times its duration 1 and 2
    # Sp1: power (8, 12, 16) plus variable OPEX 5 per unit of usage, deficit 50 per unit
    #      in the periods 4 and 5, fixed OPEX 20; the usage of an `Electrolyzer` is
    #      increased by the penalty
    # Sp2: as Sp1 with the penalty of Sp2
    exp_obj = Dict(
        SimpleElectrolyzer => -(98020 * 1 + 98020 * 2),
        Electrolyzer => -(
            (
                13 * 5 / 1 * 100 + 17 * 5 / 0.99 * 100 + 21 * 5 / 0.98 * 200 +
                62000 + 20
            ) * 1 +
            (
                13 * 5 / 0.96 * 100 + 17 * 5 / 0.95 * 100 + 21 * 5 / 0.94 * 200 +
                62000 + 20
            ) * 2
        ),
    )

    @testset "Base case - $(nameof(elec_type))" for elec_type ∈ elec_types
        # Create and optimize the model
        m, case, modeltype = elec_optimize(; elec_type)
        n, sink = get_nodes(case)[2:3]
        𝒯 = get_time_struct(case)
        𝒯ᴵⁿᵛ = strategic_periods(𝒯)

        # Test when the electrolyzer is on, which is the case as long as the hydrogen
        # (0.62 * 50 = 31 per unit of power) exceeds the power plus 5 variable OPEX
        # Sp1-Sp2: periods 1 to 3 (costs 13, 17, 21), not 4 and 5 (35, 45); the
        #          degradation lowers 31 for an `Electrolyzer`, but not below 21
        # - EMB.create_node(m, n::AbstractElectrolyzer, 𝒯::TimeStructure, 𝒫, modeltype::EnergyModel)
        exp_val = StrategicProfile([
            OperationalProfile([1, 1, 1, 0, 0]),
            OperationalProfile([1, 1, 1, 0, 0]),
        ])
        @test all(
            isapprox(value(m[:elect_on_b][n, t]), exp_val[t]; atol = TEST_ATOL)
        for t ∈ 𝒯)

        # Test the usage of the stack in units of 1000 h
        # Sp1-Sp2: 0.4 (periods 1 to 3 of 100, 100, and 200 h)
        # - EMH.constraints_usage(m, n::AbstractElectrolyzer, 𝒯ᴵⁿᵛ, modeltype::EnergyModel)
        @test all(
            isapprox(value(m[:elect_use_sp][n, t_inv]), 0.4; atol = TEST_ATOL)
        for t_inv ∈ 𝒯ᴵⁿᵛ)

        # Test the previous usage of the strategic periods and that the stack is not
        # replaced
        # Sp1: no previous usage
        # Sp2: the usage 0.4 of Sp1; no replacement as it is prohibitive
        # - EMH.constraints_usage_sp(m, n::AbstractElectrolyzer, prev_pers::PreviousPeriods, t_inv::TS.AbstractStrategicPeriod, modeltype::EnergyModel)
        exp_val = StrategicProfile([0, 0.4])
        @test all(
            isapprox(
                value(m[:elect_prev_use_sp][n, t_inv]),
                exp_val[t_inv];
                atol = TEST_ATOL,
            )
        for t_inv ∈ 𝒯ᴵⁿᵛ)
        @test all(
            isapprox(value(m[:elect_stack_replace_b][n, t_inv]), 0; atol = TEST_ATOL)
        for t_inv ∈ 𝒯ᴵⁿᵛ)

        # Test the previous usage, which stays constant while the electrolyzer is off
        # Sp1: 0, 0.1, 0.2 in the periods 1 to 3
        # Sp2: starts at the 0.4 of Sp1
        # - EMH.constraints_previous_usage(m, n::AbstractElectrolyzer, prev_pers::PreviousPeriods, elec_pers::ElecPeriods, modeltype::EnergyModel)
        # - EMH.constraints_previous_usage(m, n::AbstractElectrolyzer, prev_pers::PreviousPeriods{Nothing, Nothing, Nothing}, elec_pers::ElecPeriods, modeltype::EnergyModel)
        # - EMH.constraints_previous_usage(m, n::AbstractElectrolyzer, prev_pers::PreviousPeriods{<:TS.AbstractStrategicPeriod, Nothing, Nothing}, elec_pers::ElecPeriods, modeltype::EnergyModel)
        exp_val = StrategicProfile([
            OperationalProfile([0, 0.1, 0.2, 0.4, 0.4]),
            OperationalProfile([0.4, 0.5, 0.6, 0.8, 0.8]),
        ])
        @test all(
            isapprox(value(m[:elect_prev_use][n, t]), exp_val[t]; atol = TEST_ATOL)
        for t ∈ 𝒯)

        # Test the efficiency penalty of 10 % per 1000 h of previous usage
        # Sp1-Sp2: 1 minus 0.1 times the previous usage
        # - EMB.create_node(m, n::AbstractElectrolyzer, 𝒯::TimeStructure, 𝒫, modeltype::EnergyModel)
        exp_val = StrategicProfile([
            OperationalProfile([1, 0.99, 0.98, 0.96, 0.96]),
            OperationalProfile([0.96, 0.95, 0.94, 0.92, 0.92]),
        ])
        @test all(
            isapprox(
                value(m[:elect_efficiency_penalty][n, t]),
                exp_val[t];
                atol = TEST_ATOL,
            )
        for t ∈ 𝒯)

        # Test the usage, which is the demand 3.1 divided by 0.62 and by the penalty for an
        # `Electrolyzer`
        # - EMB.constraints_flow_out(m, n::Electrolyzer, 𝒯::TimeStructure, modeltype::EnergyModel)
        @test all(
            isapprox(value(m[:cap_use][n, t]), exp_use[elec_type][t]; atol = TEST_ATOL)
        for t ∈ 𝒯)

        # Test that the demand is met while the electrolyzer is on and that the sink
        # takes the deficit otherwise
        # Sp1-Sp2: demand 3.1 met in the periods 1 to 3, deficit in the periods 4 and 5
        # - EMB.constraints_flow_out(m, n::Electrolyzer, 𝒯::TimeStructure, modeltype::EnergyModel)
        exp_val = StrategicProfile([
            OperationalProfile([3.1, 3.1, 3.1, 0, 0]),
            OperationalProfile([3.1, 3.1, 3.1, 0, 0]),
        ])
        @test all(
            isapprox(value(m[:flow_out][n, t, h2]), exp_val[t]; atol = TEST_ATOL)
        for t ∈ 𝒯)
        exp_val = StrategicProfile([
            OperationalProfile([0, 0, 0, 3.1, 3.1]),
            OperationalProfile([0, 0, 0, 3.1, 3.1]),
        ])
        @test all(
            isapprox(value(m[:sink_deficit][sink, t]), exp_val[t]; atol = TEST_ATOL)
        for t ∈ 𝒯)

        # Test the power inflow, which is the usage, as the input ratio of the power is 1
        # - EMB.constraints_flow_in(m, n::Node, 𝒯::TimeStructure, modeltype::EnergyModel)
        @test all(
            isapprox(value(m[:flow_in][n, t, power]), exp_use[elec_type][t]; atol = TEST_ATOL)
        for t ∈ 𝒯)

        # Test that the installed capacity is fixed to the capacity of the node
        # - EMB.constraints_capacity(m, n::AbstractHydrogenNetworkNode, 𝒯::TimeStructure, var, modeltype::EnergyModel)
        @test all(is_fixed(m[:cap_inst][n, t]) for t ∈ 𝒯)
        @test all(value(m[:cap_inst][n, t]) == 10 for t ∈ 𝒯)

        # Test the fixed OPEX
        # Sp1-Sp2: 2 per unit of the capacity 10
        # - EMB.create_node(m, n::AbstractElectrolyzer, 𝒯::TimeStructure, 𝒫, modeltype::EnergyModel)
        @test all(
            isapprox(value(m[:opex_fixed][n, t_inv]), 20; atol = TEST_ATOL)
        for t_inv ∈ 𝒯ᴵⁿᵛ)

        # Test the variable OPEX, 5 per unit of usage times the duration of the period
        # (the scaling to the strategic period is 1 as the periods sum up to 800 h)
        # - EMB.constraints_opex_var(m, n::Node, 𝒯ᴵⁿᵛ, modeltype::EnergyModel)
        @test all(
            isapprox(
                value(m[:opex_var][n, t_inv]),
                5 * sum(exp_use[elec_type][t] * duration(t) for t ∈ t_inv);
                atol = TEST_ATOL,
            )
        for t_inv ∈ 𝒯ᴵⁿᵛ)

        # Test the objective, the negated costs per strategic period times its duration
        @test objective_value(m) ≈ exp_obj[elec_type]
    end

    @testset "Stack replacement - $(nameof(elec_type))" for elec_type ∈ elec_types
        # Create and optimize the model with the stack lifetime 1000 h and the replacement
        # cost 500 per unit; the usage 0.4 of Sp1 and 0.8 of Sp2 exceeds the lifetime, the
        # usage of Sp2 would be limited to 0.3 without replacement, which loses period 2
        # (worth 7000 * 2) and costs more than the replacement 500 * 10
        m, case, modeltype = elec_optimize(;
            elec_type,
            stack_lifetime = 1000,
            stack_cost = FixedProfile(500),
        )
        n = get_nodes(case)[2]
        𝒯 = get_time_struct(case)
        𝒯ᴵⁿᵛ = strategic_periods(𝒯)

        # Test that the stack is replaced at the start of Sp2, which resets the previous
        # usage
        # Sp1: no replacement, the previous usage is 0
        # Sp2: replacement, the previous usage is 0
        # - EMH.constraints_usage_sp(m, n::AbstractElectrolyzer, prev_pers::PreviousPeriods, t_inv::TS.AbstractStrategicPeriod, modeltype::EnergyModel)
        exp_val = StrategicProfile([0, 1])
        @test all(
            isapprox(
                value(m[:elect_stack_replace_b][n, t_inv]),
                exp_val[t_inv];
                atol = TEST_ATOL,
            )
        for t_inv ∈ 𝒯ᴵⁿᵛ)
        @test all(
            isapprox(value(m[:elect_prev_use_sp][n, t_inv]), 0; atol = TEST_ATOL)
        for t_inv ∈ 𝒯ᴵⁿᵛ)

        # Test that the efficiency penalty is reset in Sp2
        # Sp1: 1, 0.99, 0.98, 0.96, 0.96
        # Sp2: as Sp1
        # - EMH.constraints_previous_usage(m, n::AbstractElectrolyzer, prev_pers::PreviousPeriods{<:TS.AbstractStrategicPeriod, Nothing, Nothing}, elec_pers::ElecPeriods, modeltype::EnergyModel)
        exp_val = StrategicProfile([
            OperationalProfile([1, 0.99, 0.98, 0.96, 0.96]),
            OperationalProfile([1, 0.99, 0.98, 0.96, 0.96]),
        ])
        @test all(
            isapprox(
                value(m[:elect_efficiency_penalty][n, t]),
                exp_val[t];
                atol = TEST_ATOL,
            )
        for t ∈ 𝒯)

        # Test that the fixed OPEX includes the replacement cost of Sp2, divided by the
        # duration 2 as the objective multiplies the fixed OPEX with it
        # Sp1: 2 * 10
        # Sp2: 2 * 10 + 500 * 10 / 2
        # - EMH.multiplication_variables(m, n::AbstractHydrogenNetworkNode, 𝒯::TimeStructure, var_b, modeltype::EnergyModel)
        exp_val = StrategicProfile([20, 2520])
        @test all(
            isapprox(value(m[:opex_fixed][n, t_inv]), exp_val[t_inv]; atol = TEST_ATOL)
        for t_inv ∈ 𝒯ᴵⁿᵛ)
    end

    @testset "Stack lifetime below the usage - $(nameof(elec_type))" for elec_type ∈ elec_types
        # Create and optimize the model with the stack lifetime 300 h, below the 400 h of
        # the periods 1 to 3; the usage is limited to 300 h in Sp1 and, after the
        # replacement, to 150 h in Sp2 (duration 2)
        m, case, modeltype = elec_optimize(;
            elec_type,
            stack_lifetime = 300,
            stack_cost = FixedProfile(500),
        )
        n = get_nodes(case)[2]
        𝒯 = get_time_struct(case)
        𝒯ᴵⁿᵛ = strategic_periods(𝒯)

        # Test when the electrolyzer is on and that the usage is limited by the lifetime
        # Sp1: periods 1 and 3 (profit 9000 and 10000) instead of 1 and 2 or 2 and 3
        #      (16000 and 17000), which would exceed the lifetime
        # Sp2: period 1 (profit 9000 * 2) as the replacement 500 * 10 is cheaper
        # - EMH.constraints_usage(m, n::AbstractElectrolyzer, 𝒯ᴵⁿᵛ, modeltype::EnergyModel)
        exp_val = StrategicProfile([
            OperationalProfile([1, 0, 1, 0, 0]),
            OperationalProfile([1, 0, 0, 0, 0]),
        ])
        @test all(
            isapprox(value(m[:elect_on_b][n, t]), exp_val[t]; atol = TEST_ATOL)
        for t ∈ 𝒯)
        exp_val = StrategicProfile([0.3, 0.1])
        @test all(
            isapprox(value(m[:elect_use_sp][n, t_inv]), exp_val[t_inv]; atol = TEST_ATOL)
        for t_inv ∈ 𝒯ᴵⁿᵛ)

        # Test that the stack is replaced at the start of Sp2
        # Sp1: no replacement
        # Sp2: replacement, as the lifetime allows no usage after Sp1
        # - EMH.constraints_usage_sp(m, n::AbstractElectrolyzer, prev_pers::PreviousPeriods, t_inv::TS.AbstractStrategicPeriod, modeltype::EnergyModel)
        exp_val = StrategicProfile([0, 1])
        @test all(
            isapprox(
                value(m[:elect_stack_replace_b][n, t_inv]),
                exp_val[t_inv];
                atol = TEST_ATOL,
            )
        for t_inv ∈ 𝒯ᴵⁿᵛ)
    end

    @testset "Load limits - $(nameof(elec_type))" for elec_type ∈ elec_types
        # Create and optimize the model with minimum load 0.5 and maximum load 0.8 of the
        # capacity 10, a varying demand, and no degradation; the usage is limited to
        # [5, 8], i.e., a production of [3.1, 4.96]
        demand = OperationalProfile([2.0, 3.5, 6.0, 3.1, 3.1])
        m, case, modeltype = elec_optimize(;
            elec_type,
            load_limits = LoadLimits(0.5, 0.8),
            degradation_rate = 0,
            demand,
        )
        n, sink = get_nodes(case)[2:3]
        𝒯 = get_time_struct(case)

        # Test the usage
        # Sp1-Sp2: period 1 at the minimum load (demand 2 below the minimum production),
        #          period 2 at the demand 3.5 / 0.62, period 3 at the maximum load (demand
        #          6 above the maximum production), periods 4 and 5 off (minimum load
        #          costs 35 or 45 per unit against the avoided 0.62 * 50)
        # - EMB.constraints_capacity(m, n::AbstractHydrogenNetworkNode, 𝒯::TimeStructure, var, modeltype::EnergyModel)
        exp_val = StrategicProfile([
            OperationalProfile([5, 3.5 / 0.62, 8, 0, 0]),
            OperationalProfile([5, 3.5 / 0.62, 8, 0, 0]),
        ])
        @test all(
            isapprox(value(m[:cap_use][n, t]), exp_val[t]; atol = TEST_ATOL)
        for t ∈ 𝒯)

        # Test the surplus from the minimum load and the deficit from the maximum load
        # Sp1-Sp2: surplus 3.1 - 2 in period 1, deficit 6 - 4.96 in period 3, deficit 3.1
        #          in the periods 4 and 5
        # - EMB.constraints_capacity(m, n::AbstractHydrogenNetworkNode, 𝒯::TimeStructure, var, modeltype::EnergyModel)
        exp_val = StrategicProfile([
            OperationalProfile([3.1 - 2.0, 0, 0, 0, 0]),
            OperationalProfile([3.1 - 2.0, 0, 0, 0, 0]),
        ])
        @test all(
            isapprox(value(m[:sink_surplus][sink, t]), exp_val[t]; atol = TEST_ATOL)
        for t ∈ 𝒯)
        exp_val = StrategicProfile([
            OperationalProfile([0, 0, 6.0 - 4.96, 3.1, 3.1]),
            OperationalProfile([0, 0, 6.0 - 4.96, 3.1, 3.1]),
        ])
        @test all(
            isapprox(value(m[:sink_deficit][sink, t]), exp_val[t]; atol = TEST_ATOL)
        for t ∈ 𝒯)
    end

    @testset "No capacity in Sp1 - $(nameof(elec_type))" for elec_type ∈ elec_types
        @testset "$modeltype_name" for (modeltype_name, model_type) ∈ [
            ("OperationalModel", elec_modeltype()),
            ("InvestmentModel", elec_inv_modeltype),
        ]
            # Create and optimize the model with the capacity 0 in Sp1, with the
            # operational model and the investment model without investment data
            m, case, modeltype = elec_optimize(;
                elec_type,
                cap = StrategicProfile([0, 10]),
                modeltype = model_type,
            )
            n, sink = get_nodes(case)[2:3]
            𝒯 = get_time_struct(case)
            𝒯ᴵⁿᵛ = strategic_periods(𝒯)
            t_inv_1, t_inv_2 = 𝒯ᴵⁿᵛ

            # Reassign the values of the variables
            var_on = value.(m[:elect_on_b][n, :])

            # Test that the binaries of Sp1 are fixed to 0 and those of Sp2 are not
            # - EMH.fix_elect_on_b(m, n::AbstractElectrolyzer, 𝒯::TimeStructure, 𝒫, modeltype::EnergyModel)
            # - EMH.fix_elect_on_b(m, n::AbstractElectrolyzer, 𝒯::TimeStructure, 𝒫, modeltype::AbstractInvestmentModel)
            @test all(is_fixed(m[:elect_on_b][n, t]) && var_on[t] == 0 for t ∈ t_inv_1)
            @test is_fixed(m[:elect_stack_replace_b][n, t_inv_1])
            @test value(m[:elect_stack_replace_b][n, t_inv_1]) == 0
            @test all(!is_fixed(m[:elect_on_b][n, t]) for t ∈ t_inv_2)

            # Test that the electrolyzer is on in Sp2 and that the usage of Sp2 starts at 0
            # Sp1: no capacity, the demand is met by the deficit
            # Sp2: periods 1 to 3 as in the base case, previous usage 0
            # - EMH.constraints_usage(m, n::AbstractElectrolyzer, 𝒯ᴵⁿᵛ, modeltype::EnergyModel)
            exp_val = StrategicProfile([
                OperationalProfile([0, 0, 0, 0, 0]),
                OperationalProfile([1, 1, 1, 0, 0]),
            ])
            @test all(isapprox(var_on[t], exp_val[t]; atol = TEST_ATOL) for t ∈ 𝒯)
            exp_val = StrategicProfile([0, 0.4])
            @test all(
                isapprox(
                    value(m[:elect_use_sp][n, t_inv]),
                    exp_val[t_inv];
                    atol = TEST_ATOL,
                )
            for t_inv ∈ 𝒯ᴵⁿᵛ)

            # Test the deficit of the sink
            # Sp1: deficit 3.1 in all periods, no fixed OPEX as there is no capacity
            # Sp2: as Sp2 of the base case
            # - EMH.fix_elect_on_b(m, n::AbstractElectrolyzer, 𝒯::TimeStructure, 𝒫, modeltype::EnergyModel)
            # - EMH.fix_elect_on_b(m, n::AbstractElectrolyzer, 𝒯::TimeStructure, 𝒫, modeltype::AbstractInvestmentModel)
            exp_val = StrategicProfile([
                OperationalProfile([3.1, 3.1, 3.1, 3.1, 3.1]),
                OperationalProfile([0, 0, 0, 3.1, 3.1]),
            ])
            @test all(
                isapprox(value(m[:sink_deficit][sink, t]), exp_val[t]; atol = TEST_ATOL)
            for t ∈ 𝒯)
        end
    end

    @testset "Operational scenarios and representative periods" begin
        # Create the time structures with 2 operational scenarios or 2 representative
        # periods of 3 operational periods (100, 200, and 200 h) with different prices,
        # and strategic periods of duration 1 and 2
        ops = SimpleTimes([100, 200, 200])
        oscs = OperationalScenarios(2, [ops, ops], [0.4, 0.6])
        reps = RepresentativePeriods(2, 1000, [0.4, 0.6], [ops, ops])

        # Declare the names of the time structures, the time structures, the prices, and
        # the expected values
        # Scenarios: usage scaled by the probability (300 h in scenario 1, 400 h in
        #            scenario 2), previous usage of a scenario starts at that of the
        #            strategic period
        # Representative periods: usage scaled by 1000 * share / 500, i.e., 0.8 and 1.2
        # Sp1: scenario 1 on in the periods 1 and 2 (power 10 and 20, below 26), scenario 2
        #      in the periods 2 and 3 (power 12 and 16)
        # Sp2: as Sp1 with the previous usage of Sp1
        for (𝒯_name, 𝒯, price, exp_on, exp_prev, exp_use_sp, exp_prev_sp) ∈ [
            (
                "OperationalScenarios",
                TwoLevel([1, 2], oscs; op_per_strat = 500.0),
                ScenarioProfile([
                    OperationalProfile([10, 20, 40]),
                    OperationalProfile([40, 12, 16]),
                ]),
                StrategicProfile([
                    ScenarioProfile([
                        OperationalProfile([1, 1, 0]),
                        OperationalProfile([0, 1, 1]),
                    ]),
                    ScenarioProfile([
                        OperationalProfile([1, 1, 0]),
                        OperationalProfile([0, 1, 1]),
                    ]),
                ]),
                # Sp1: usage 0.1 (period 1) and 0.2 (period 3) from the start of a scenario
                # Sp2: starts at 0.4 * 0.3 + 0.6 * 0.4 = 0.36 of Sp1
                StrategicProfile([
                    ScenarioProfile([
                        OperationalProfile([0, 0.1, 0.3]),
                        OperationalProfile([0, 0, 0.2]),
                    ]),
                    ScenarioProfile([
                        OperationalProfile([0.36, 0.46, 0.66]),
                        OperationalProfile([0.36, 0.36, 0.56]),
                    ]),
                ]),
                0.36,
                StrategicProfile([0, 0.36]),
            ),
            (
                "RepresentativePeriods",
                TwoLevel([1, 2], reps; op_per_strat = 1000.0),
                RepresentativeProfile([
                    OperationalProfile([10, 20, 40]),
                    OperationalProfile([40, 12, 16]),
                ]),
                StrategicProfile([
                    RepresentativeProfile([
                        OperationalProfile([1, 1, 0]),
                        OperationalProfile([0, 1, 1]),
                    ]),
                    RepresentativeProfile([
                        OperationalProfile([1, 1, 0]),
                        OperationalProfile([0, 1, 1]),
                    ]),
                ]),
                # Sp1: period 2 starts at 0.8 * 300 h = 0.24 of period 1
                # Sp2: starts at 0.8 * 300 h + 1.2 * 400 h = 0.72, period 2 at 0.72 + 0.24
                StrategicProfile([
                    RepresentativeProfile([
                        OperationalProfile([0, 0.1, 0.3]),
                        OperationalProfile([0.24, 0.24, 0.44]),
                    ]),
                    RepresentativeProfile([
                        OperationalProfile([0.72, 0.82, 1.02]),
                        OperationalProfile([0.96, 0.96, 1.16]),
                    ]),
                ]),
                0.72,
                StrategicProfile([0, 0.72]),
            ),
        ]
            @testset "$𝒯_name - $(nameof(elec_type))" for elec_type ∈ elec_types
                m, case, modeltype = elec_optimize(; elec_type, 𝒯, price)
                n = get_nodes(case)[2]
                𝒯ᴵⁿᵛ = strategic_periods(𝒯)

                # Test when the electrolyzer is on
                # - EMH.constraints_usage_iterate(m, n::AbstractElectrolyzer, prev_pers::PreviousPeriods, elec_pers::ElecPeriods, per, ::Type{<:RepresentativePeriods}, modeltype::EnergyModel)
                # - EMH.constraints_usage_iterate(m, n::AbstractElectrolyzer, prev_pers::PreviousPeriods, elec_pers::ElecPeriods, per, ::Type{<:OperationalScenarios}, modeltype::EnergyModel)
                # - EMH.constraints_usage_iterate(m, n::AbstractElectrolyzer, prev_pers::PreviousPeriods, elec_pers::ElecPeriods, per, ::Type{<:SimpleTimes}, modeltype::EnergyModel)
                @test all(
                    isapprox(value(m[:elect_on_b][n, t]), exp_on[t]; atol = TEST_ATOL)
                for t ∈ 𝒯)

                # Test the usage of the strategic periods
                # - EMH.constraints_usage(m, n::AbstractElectrolyzer, 𝒯ᴵⁿᵛ, modeltype::EnergyModel)
                @test all(
                    isapprox(
                        value(m[:elect_use_sp][n, t_inv]),
                        exp_use_sp;
                        atol = TEST_ATOL,
                    )
                for t_inv ∈ 𝒯ᴵⁿᵛ)
                @test all(
                    isapprox(
                        value(m[:elect_prev_use_sp][n, t_inv]),
                        exp_prev_sp[t_inv];
                        atol = TEST_ATOL,
                    )
                for t_inv ∈ 𝒯ᴵⁿᵛ)

                # Test the previous usage including the transitions between the scenarios
                # and representative periods
                # - EMH.constraints_previous_usage(m, n::AbstractElectrolyzer, prev_pers::PreviousPeriods, elec_pers::ElecPeriods, modeltype::EnergyModel)
                # - EMH.constraints_previous_usage(m, n::AbstractElectrolyzer, prev_pers::PreviousPeriods{Nothing, Nothing, Nothing}, elec_pers::ElecPeriods, modeltype::EnergyModel)
                # - EMH.constraints_previous_usage(m, n::AbstractElectrolyzer, prev_pers::PreviousPeriods{<:TS.AbstractStrategicPeriod, Nothing, Nothing}, elec_pers::ElecPeriods, modeltype::EnergyModel)
                # - EMH.constraints_previous_usage(m, n::AbstractElectrolyzer, prev_pers::PreviousPeriods{<:EMB.NothingPeriod, <:TS.AbstractRepresentativePeriod, Nothing}, elec_pers::ElecPeriods, modeltype::EnergyModel)
                @test all(
                    isapprox(value(m[:elect_prev_use][n, t]), exp_prev[t]; atol = TEST_ATOL)
                for t ∈ 𝒯)

                # Test the usage of the representative periods, scaled to the duration of
                # the strategic period
                # - EMH.constraints_usage_iterate(m, n::AbstractElectrolyzer, prev_pers::PreviousPeriods, elec_pers::ElecPeriods, per, ::Type{<:RepresentativePeriods}, modeltype::EnergyModel)
                if has_repr_periods(𝒯)
                    exp_val = StrategicProfile([
                        RepresentativeProfile([0.24, 0.48]),
                        RepresentativeProfile([0.24, 0.48]),
                    ])
                    @test all(
                        isapprox(
                            value(m[:elect_use_rp][n, t_rp]),
                            exp_val[t_rp];
                            atol = TEST_ATOL,
                        )
                    for t_inv ∈ 𝒯ᴵⁿᵛ for t_rp ∈ repr_periods(t_inv))
                end
            end
        end
    end

    @testset "Investment model" begin
        @testset "With data" begin
            # Create and optimize the model with investments in the capacity, which starts
            # at 0, with capex 12000 per unit, stack lifetime 1000 h, replacement cost 500
            # per unit, and no degradation; a unit yields (18 * 100 + 14 * 100 + 10 * 200)
            # * 3 = 15600 in the periods 1 to 3 of both strategic periods, minus 6 fixed
            # OPEX and 500 replacement, which exceeds the capex, up to the usage 5 meeting
            # the demand 3.1; an investment only in Sp2 yields 10400 and does not pay
            inv_data = SingleInvData(
                FixedProfile(12000),
                FixedProfile(20),
                ContinuousInvestment(FixedProfile(0), FixedProfile(20)),
            )
            m, case, modeltype = elec_optimize(;
                cap = FixedProfile(0),
                data = ExtensionData[inv_data],
                stack_lifetime = 1000,
                stack_cost = FixedProfile(500),
                degradation_rate = 0,
                modeltype = elec_inv_modeltype,
            )
            n = get_nodes(case)[2]
            𝒯 = get_time_struct(case)
            𝒯ᴵⁿᵛ = strategic_periods(𝒯)

            # Test the additional variables of the linear reformulation, one per operational
            # period for `elect_on_b` and one per strategic period for
            # `elect_stack_replace_b`
            # - EMH.linear_reformulation(m, 𝒯::TimeStructure, var_binary, var_continuous, lb::TimeProfile, ub::TimeProfile)
            @test count(v -> isempty(name(v)), all_variables(m)) ==
                length(𝒯) + length(𝒯ᴵⁿᵛ)

            # Test the investments in the capacity
            # Sp1: 5, the usage required by the demand, with the capex 12000 * 5
            # Sp2: no investment
            # - EMB.constraints_capacity_installed(m, n::EMB.Node, 𝒯::TimeStructure, modeltype::AbstractInvestmentModel)
            exp_val = StrategicProfile([5, 0])
            @test all(
                isapprox(value(m[:cap_add][n, t_inv]), exp_val[t_inv]; atol = TEST_ATOL)
            for t_inv ∈ 𝒯ᴵⁿᵛ)
            @test all(isapprox(value(m[:cap_inst][n, t]), 5; atol = TEST_ATOL) for t ∈ 𝒯)
            exp_val = StrategicProfile([12000 * 5, 0])
            @test all(
                isapprox(value(m[:cap_capex][n, t_inv]), exp_val[t_inv]; atol = TEST_ATOL)
            for t_inv ∈ 𝒯ᴵⁿᵛ)

            # Test the usage and the stack replacement
            # Sp1: periods 1 to 3 at the capacity 5, which meets the demand; no replacement
            # Sp2: as Sp1; replacement, as the usage 0.4 * 1 of Sp1 and 0.4 * 2 of Sp2
            #      exceeds the lifetime
            # - EMH.multiplication_variables(m, n::AbstractHydrogenNetworkNode, 𝒯::TimeStructure, var_b, modeltype::AbstractInvestmentModel)
            exp_val = StrategicProfile([
                OperationalProfile([5, 5, 5, 0, 0]),
                OperationalProfile([5, 5, 5, 0, 0]),
            ])
            @test all(
                isapprox(value(m[:cap_use][n, t]), exp_val[t]; atol = TEST_ATOL)
            for t ∈ 𝒯)
            exp_val = StrategicProfile([0, 1])
            @test all(
                isapprox(
                    value(m[:elect_stack_replace_b][n, t_inv]),
                    exp_val[t_inv];
                    atol = TEST_ATOL,
                )
            for t_inv ∈ 𝒯ᴵⁿᵛ)

            # Test that the fixed OPEX includes the replacement cost per unit of the
            # invested capacity
            # Sp1: 2 * 5
            # Sp2: 2 * 5 + 500 * 5 / 2
            # - EMH.multiplication_variables(m, n::AbstractHydrogenNetworkNode, 𝒯::TimeStructure, var_b, modeltype::AbstractInvestmentModel)
            exp_val = StrategicProfile([10, 1260])
            @test all(
                isapprox(value(m[:opex_fixed][n, t_inv]), exp_val[t_inv]; atol = TEST_ATOL)
            for t_inv ∈ 𝒯ᴵⁿᵛ)

            # Test the objective, the negated costs per strategic period times its duration
            # 1 and 2 plus the capex
            # Sp1: power (8, 12, 16) plus variable OPEX 5 per unit of usage 5, deficit 50
            #      per unit in the periods 4 and 5, fixed OPEX 10
            # Sp2: as Sp1 with the fixed OPEX 10 + 1250
            exp_cost = 13 * 5 * 100 + 17 * 5 * 100 + 21 * 5 * 200 + 50 * 3.1 * 400
            @test objective_value(m) ≈
                -((exp_cost + 10) * 1 + (exp_cost + 10 + 1250) * 2 + 12000 * 5)
        end

        @testset "Without data" begin
            # Create and optimize the model, which has the results of the base case
            m, case, modeltype = elec_optimize(; modeltype = elec_inv_modeltype)
            n = get_nodes(case)[2]
            𝒯 = get_time_struct(case)
            𝒯ᴵⁿᵛ = strategic_periods(𝒯)

            # Test that the binaries are not fixed as the capacity is installed in all
            # strategic periods
            # - EMH.fix_elect_on_b(m, n::AbstractElectrolyzer, 𝒯::TimeStructure, 𝒫, modeltype::AbstractInvestmentModel)
            @test all(!is_fixed(m[:elect_on_b][n, t]) for t ∈ 𝒯)
            @test all(!is_fixed(m[:elect_stack_replace_b][n, t_inv]) for t_inv ∈ 𝒯ᴵⁿᵛ)

            # Test when the electrolyzer is on
            # Sp1-Sp2: periods 1 to 3 as in the base case
            # - EMH.multiplication_variables(m, n::AbstractHydrogenNetworkNode, 𝒯::TimeStructure, var_b, modeltype::AbstractInvestmentModel)
            exp_val = StrategicProfile([
                OperationalProfile([1, 1, 1, 0, 0]),
                OperationalProfile([1, 1, 1, 0, 0]),
            ])
            @test all(
                isapprox(value(m[:elect_on_b][n, t]), exp_val[t]; atol = TEST_ATOL)
            for t ∈ 𝒯)

            # Test that the model has no additional variables, as the products use the
            # installed capacity
            # - EMH.multiplication_variables(m, n::AbstractHydrogenNetworkNode, 𝒯::TimeStructure, var_b, modeltype::AbstractInvestmentModel)
            @test count(v -> isempty(name(v)), all_variables(m)) == 0
        end

        @testset "With data and an initial capacity" begin
            # Create and optimize the model with the initial capacity 5 and no possible
            # investment in Sp1
            inv_data = SingleInvData(
                FixedProfile(12000),
                FixedProfile(20),
                FixedProfile(5),
                ContinuousInvestment(FixedProfile(0), StrategicProfile([0, 20])),
            )
            m, case, modeltype = elec_optimize(;
                cap = FixedProfile(0),
                data = ExtensionData[inv_data],
                degradation_rate = 0,
                modeltype = elec_inv_modeltype,
            )
            n, sink = get_nodes(case)[2:3]
            𝒯 = get_time_struct(case)
            𝒯ᴵⁿᵛ = strategic_periods(𝒯)

            # Test that the capacity is installed in both strategic periods without
            # investments
            # - EMH.fix_elect_on_b(m, n::AbstractElectrolyzer, 𝒯::TimeStructure, 𝒫, modeltype::AbstractInvestmentModel)
            exp_val = StrategicProfile([0, 0])
            @test all(
                isapprox(value(m[:cap_add][n, t_inv]), exp_val[t_inv]; atol = TEST_ATOL)
            for t_inv ∈ 𝒯ᴵⁿᵛ)
            @test all(
                isapprox(value(m[:cap_inst][n, t]), 5; atol = TEST_ATOL)
            for t ∈ 𝒯)

            # Test that the binaries are not fixed in Sp1 as the initial capacity exists
            # and that the electrolyzer is on in the periods 1 to 3
            # - EMH.fix_elect_on_b(m, n::AbstractElectrolyzer, 𝒯::TimeStructure, 𝒫, modeltype::AbstractInvestmentModel)
            @test all(!is_fixed(m[:elect_on_b][n, t]) for t ∈ 𝒯)
            @test all(!is_fixed(m[:elect_stack_replace_b][n, t_inv]) for t_inv ∈ 𝒯ᴵⁿᵛ)
            exp_val = StrategicProfile([
                OperationalProfile([1, 1, 1, 0, 0]),
                OperationalProfile([1, 1, 1, 0, 0]),
            ])
            @test all(
                isapprox(value(m[:elect_on_b][n, t]), exp_val[t]; atol = TEST_ATOL)
            for t ∈ 𝒯)
            exp_val = StrategicProfile([
                OperationalProfile([0, 0, 0, 3.1, 3.1]),
                OperationalProfile([0, 0, 0, 3.1, 3.1]),
            ])
            @test all(
                isapprox(value(m[:sink_deficit][sink, t]), exp_val[t]; atol = TEST_ATOL)
            for t ∈ 𝒯)
            @test objective_value(m) ≈ -(98010 * 1 + 98010 * 2)
        end
    end
end

# Test that the `AbstractElectrolyzer` types can be read from and written to input files
@testset "Input processing" begin
    @testset "Reading - $(nameof(elec_type))" for elec_type ∈ elec_types
        # Create the case data
        case, modeltype = elec_case(; elec_type)
        case_data = EMInp.CaseData(get_time_struct(case), get_products(case), modeltype)
        n_ref = get_nodes(case)[2]
        fnames = fieldnames(elec_type)

        # Test that the node is created with the values of the case
        # - EMInp.create_single_node(node_type::Union{Type{SimpleElectrolyzer},Type{Electrolyzer}}, id, node_data::Dict, case_data::AbstractCaseData, storyline::AbstractStoryline, modeltype::EnergyModel)
        # - EMInpExt.get_load_limits(node_data::Dict, dir_data::String, 𝒯::TimeStructure, storyline::AbstractStoryline)
        # - EMInpExt.get_load_limits(_::Type{LoadLimits}, node_data::Dict, dir_data::String, 𝒯::TimeStructure, storyline::AbstractStoryline)
        node_data = Dict(
            "type" => String(nameof(elec_type)),
            "capacity" => 10,
            "OPEX_variable" => 5,
            "OPEX_fixed" => 2,
            "input" => Dict("Power" => 1),
            "output" => Dict("H₂" => 0.62),
            "load_limits_type" => "LoadLimits",
            "minimum_load" => 0.25,
            "maximum_load" => 1.0,
            "degradation_rate" => 10,
            "stack_replacement_cost" => 1e6,
            "stack_lifetime" => 60000,
        )
        args = ("electrolyzer", node_data, case_data, BaseStoryline(), modeltype)
        n = EMInp.create_single_node(EMInp.NODE_MAP[node_data["type"]], args...)
        @test typeof(n) == typeof(n_ref)
        @test all(getproperty(n, field) == getproperty(n_ref, field) for field ∈ fnames)
    end

    @testset "Writing - $(nameof(elec_type))" for elec_type ∈ elec_types
        # Write the input files of the case and read them again
        case, modeltype = elec_case(; elec_type)
        𝒯 = get_time_struct(case)
        dir = mktempdir()
        casename = "case_elec"
        create_input_files(case, modeltype, dir; casename, profile_threshold = 3)
        case_inp, _ = setup_case(dir, OperationalModel, 𝒯, BaseCase(casename))
        n = only(filter(n -> isa(n, elec_type), get_nodes(case_inp)))
        n_ref = get_nodes(case)[2]

        # Test that the node is read with the values of the case
        # - EMInp.add_additional_fields!(map::OrderedDict{String,Any}, ::EMH.AbstractElectrolyzer)
        @test capacity(n) == capacity(n_ref)
        @test opex_var(n) == opex_var(n_ref)
        @test opex_fixed(n) == opex_fixed(n_ref)
        @test issetequal(inputs(n), inputs(n_ref))
        @test all(inputs(n, p) == inputs(n_ref, p) for p ∈ inputs(n_ref))
        @test issetequal(outputs(n), outputs(n_ref))
        @test all(outputs(n, p) == outputs(n_ref, p) for p ∈ outputs(n_ref))
        @test isempty(node_data(n))
        @test n.load_limits == n_ref.load_limits
        @test EMH.degradation_rate(n) == EMH.degradation_rate(n_ref)
        @test EMH.stack_replacement_cost(n) == EMH.stack_replacement_cost(n_ref)
        @test EMH.stack_lifetime(n) == EMH.stack_lifetime(n_ref)
    end
end
