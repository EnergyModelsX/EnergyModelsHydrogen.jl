# Declare all resources of the case
ng = ResourceCarrier("CH₄", 0.0)
h2 = ResourceCarrier("H₂", 0.0)
co2 = ResourceEmit("CO₂", 1.0)

# Declare a test subtype of `AbstractReformer` that has no methods of its own
struct RefTestReformer <: EMH.AbstractReformer
    id::Any
    cap::TimeProfile
    opex_var::TimeProfile
    opex_fixed::TimeProfile
    input::Dict{Resource,Real}
    output::Dict{Resource,Real}
    data::Array{ExtensionData}
    load_limits::EMH.AbstractLoadLimits
    startup::CommitParameters
    shutdown::CommitParameters
    offline::CommitParameters
    ramp_limit::EMH.AbstractRampParameters
end

"""
    ref_case(; kwargs...)

Create the `Case` and `modeltype` for the `Reformer` tests. The reformer (capacity of 4,
load limits of 0.25 to 1) converts CH₄ (price of 2, input of 1.25 per unit of use) to H₂
at a variable OPEX of 1, *i.e.*, at a cost of 3.5 per unit of use, and serves an H₂ demand
with a surplus penalty of 1 and a deficit penalty of 10. The strategic periods have the
durations 1 and 2. A stay in the states start-up, shutdown, and offline costs 0.5, 0.25, and
0.125 per unit of capacity and duration, the minimum durations are 2, 1, and 2.

The demand of the first strategic period drops to zero in three periods, so that shutting
down, staying offline and starting up again is cheaper than staying on at the minimum load.
In the second strategic period, the drop is a single period, so that the reformer stays on
at the minimum load and the sink has a surplus.
"""
function ref_case(;
    𝒯 = TwoLevel([1, 2], SimpleTimes([1, 1, 2, 2, 2]); op_per_strat = 8.0),
    ref_type = Reformer,
    cap = FixedProfile(4),
    demand = StrategicProfile([
        OperationalProfile([4, 0, 0, 0, 4]),
        OperationalProfile([4, 0, 4, 4, 4]),
    ]),
    load_limits = LoadLimits(0.25, 1.0),
    startup = CommitParameters(FixedProfile(0.5), FixedProfile(2)),
    shutdown = CommitParameters(FixedProfile(0.25), FixedProfile(1)),
    offline = CommitParameters(FixedProfile(0.125), FixedProfile(2)),
    ramp_limit = RampNone(),
    data = ExtensionData[],
    modeltype = OperationalModel(
        Dict(co2 => FixedProfile(1000)),
        Dict(co2 => FixedProfile(0)),
        co2,
    ),
)
    # Define the different resources
    𝒫 = [ng, h2, co2]

    # Create the nodes
    𝒩 = [
        RefSource(
            "CH₄ source",
            FixedProfile(10),
            FixedProfile(2),
            FixedProfile(0),
            Dict(ng => 1),
        ),
        ref_type(
            "reformer",
            cap,
            FixedProfile(1),
            FixedProfile(0),
            Dict(ng => 1.25),
            Dict(h2 => 1),
            data,
            load_limits,
            startup,
            shutdown,
            offline,
            ramp_limit,
        ),
        RefSink(
            "H₂ sink",
            demand,
            Dict(:surplus => FixedProfile(1), :deficit => FixedProfile(10)),
            Dict(h2 => 1),
        ),
    ]

    # Connect all nodes
    ℒ = [
        Direct("CH₄ source-reformer", 𝒩[1], 𝒩[2]),
        Direct("reformer-H₂ sink", 𝒩[2], 𝒩[3]),
    ]

    # Input data structure
    case = Case(𝒯, 𝒫, [𝒩, ℒ])

    return case, modeltype
end

function ref_model(; kwargs...)
    case, modeltype = ref_case(; kwargs...)
    m = create_model(case, modeltype)
    return m, case, modeltype
end

"""
    ref_period_data(n, 𝒯)

Return for all operational periods of `𝒯` a named tuple with the fields `t_prev`, `t`,
and the chunks `chunk_start`, `chunk_shut`, and `chunk_off` of the minimum state times of
the reformer `n`, in which the previous period of the first period of a scenario or
representative period is its last period (as in the constraints of the reformer).
"""
function ref_period_data(n, 𝒯)
    data = []
    for t_inv ∈ strategic_periods(𝒯), t_rp ∈ repr_periods(t_inv)
        for t_scp ∈ opscenarios(t_rp)
            it_tech = zip(
                withprev(t_scp),
                chunk_duration(t_scp, EMH.time_startup(n, t_scp); cyclic = true),
                chunk_duration(t_scp, EMH.time_shutdown(n, t_scp); cyclic = true),
                chunk_duration(t_scp, EMH.time_off(n, t_scp); cyclic = true),
            )
            for ((t_prev, t), chunk_start, chunk_shut, chunk_off) ∈ it_tech
                t_prev = isnothing(t_prev) ? last(t_scp) : t_prev
                push!(data, (; t_prev, t, chunk_start, chunk_shut, chunk_off))
            end
        end
    end
    return data
end

# Test that the fields of a `Reformer` are correctly checked
# - EMB.check_node(n::AbstractReformer, 𝒯::TimeStructure, modeltype::EnergyModel, check_timeprofiles::Bool)
@testset "Check functions" begin
    # Set the global to true to suppress the error message
    EMB.TEST_ENV = true

    # Test that the checks are applied to all subtypes of `AbstractReformer` through a
    # negative OPEX of the start-up state in the second strategic period
    com_par = CommitParameters(StrategicProfile([1, -1]), FixedProfile(1))
    for ref_type ∈ [Reformer, RefTestReformer]
        @test_throws AssertionError ref_model(; ref_type, startup = com_par)
    end

    # Test that the default checks are called through a negative capacity
    @test_throws AssertionError ref_model(; cap = FixedProfile(-4))

    # Test that wrong load limits are caught
    # - EMH.check_load_lim(n, 𝒯::TimeStructure)
    @test_throws AssertionError ref_model(; load_limits = LoadLimits(-0.25, 1.0))
    @test_throws AssertionError ref_model(; load_limits = LoadLimits(1.5, 1.0))

    # Test that a negative OPEX of the shutdown and offline state in the second strategic
    # period is caught
    com_par = CommitParameters(StrategicProfile([1, -1]), FixedProfile(1))
    @test_throws AssertionError ref_model(; shutdown = com_par)
    @test_throws AssertionError ref_model(; offline = com_par)

    # Test that a profile of the minimum time of the start-up that is finer than strategic
    # or representative periods, a negative value, a negative value in the second strategic
    # period, and a wrong length are caught
    # - EMH.check_commitment_profile(time_profile, 𝒯::TimeStructure, field_name::String, check_timeprofiles::Bool)
    startup = CommitParameters(FixedProfile(1), OperationalProfile([1, 2]))
    @test_throws AssertionError ref_model(; startup)
    startup = CommitParameters(FixedProfile(1), FixedProfile(-1))
    @test_throws AssertionError ref_model(; startup)
    startup = CommitParameters(FixedProfile(1), StrategicProfile([2, -1]))
    @test_throws AssertionError ref_model(; startup)
    startup = CommitParameters(FixedProfile(1), StrategicProfile([2]))
    @test_throws AssertionError ref_model(; startup)

    # Test that the profiles are checked for the shutdown and offline state as well
    com_par = CommitParameters(FixedProfile(1), FixedProfile(-1))
    @test_throws AssertionError ref_model(; shutdown = com_par)
    @test_throws AssertionError ref_model(; offline = com_par)

    # Test that a rate of change limit outside the range [0, 1] in the second strategic
    # period is caught at both ends, for the positive and the negative limit
    for up ∈ [-0.1, 1.5]
        ramp_limit = RampUp(StrategicProfile([0.5, up]))
        @test_throws AssertionError ref_model(; ramp_limit)
    end
    for down ∈ [-0.1, 1.5]
        ramp_limit = RampDown(StrategicProfile([0.5, down]))
        @test_throws AssertionError ref_model(; ramp_limit)
    end

    # Set the global to false to allow for error messages again
    EMB.TEST_ENV = false
end

# Test that the utility functions of a `Reformer` return the correct values
@testset "Utility functions" begin
    # Create the arguments of the node and a time structure for the indexed extraction
    # functions
    𝒯 = TwoLevel([1, 2], SimpleTimes([1, 1, 2, 2, 2]); op_per_strat = 8.0)
    𝒯ᴵⁿᵛ = strategic_periods(𝒯)
    args = (
        "reformer",
        FixedProfile(4),
        FixedProfile(5),
        FixedProfile(2),
        Dict(ng => 1.25),
        Dict(h2 => 1),
        ExtensionData[],
        LoadLimits(0.25, 1.0),
        CommitParameters(FixedProfile(0.5), FixedProfile(2)),
        CommitParameters(FixedProfile(0.3), FixedProfile(3)),
        CommitParameters(FixedProfile(0.1), FixedProfile(4)),
        RampBi(FixedProfile(0.1), FixedProfile(0.2)),
    )

    @testset "Identification functions" begin
        n = Reformer(args...)

        # Test the functions of EnergyModelsBase
        @test has_input(n)
        @test has_output(n)
        @test has_capacity(n)
        @test has_opex(n)
        @test !has_emissions(n)
    end

    # Test that the extraction functions of the node work for a `Reformer` and those of
    # the parameter types and the periods
    @testset "Extraction functions" begin
        n = Reformer(args...)

        # Test the functions of EnergyModelsBase
        @test capacity(n) == FixedProfile(4)
        @test all(capacity(n, t) == 4 for t ∈ 𝒯)
        @test opex_var(n) == FixedProfile(5)
        @test all(opex_var(n, t) == 5 for t ∈ 𝒯)
        @test opex_fixed(n) == FixedProfile(2)
        @test all(opex_fixed(n, t_inv) == 2 for t_inv ∈ 𝒯ᴵⁿᵛ)
        @test inputs(n) == Resource[ng]
        @test inputs(n, ng) == 1.25
        @test outputs(n) == Resource[h2]
        @test outputs(n, h2) == 1
        @test node_data(n) == ExtensionData[]

        # Test the new functions of the package
        @test EMH.min_load(n) == FixedProfile(0.25)
        @test all(EMH.min_load(n, t) == 0.25 for t ∈ 𝒯)
        @test EMH.max_load(n) == FixedProfile(1.0)
        @test all(EMH.max_load(n, t) == 1.0 for t ∈ 𝒯)
        @test EMH.opex_startup(n) == FixedProfile(0.5)
        @test all(EMH.opex_startup(n, t) == 0.5 for t ∈ 𝒯)
        @test EMH.opex_shutdown(n) == FixedProfile(0.3)
        @test all(EMH.opex_shutdown(n, t) == 0.3 for t ∈ 𝒯)
        @test EMH.opex_off(n) == FixedProfile(0.1)
        @test all(EMH.opex_off(n, t) == 0.1 for t ∈ 𝒯)
        @test EMH.time_startup(n) == FixedProfile(2)
        @test all(EMH.time_startup(n, t) == 2 for t ∈ 𝒯)
        @test EMH.time_shutdown(n) == FixedProfile(3)
        @test all(EMH.time_shutdown(n, t) == 3 for t ∈ 𝒯)
        @test EMH.time_off(n) == FixedProfile(4)
        @test all(EMH.time_off(n, t) == 4 for t ∈ 𝒯)
        @test EMH.ramp_limit(n) == RampBi(FixedProfile(0.1), FixedProfile(0.2))
        @test EMH.ramp_up(n) == FixedProfile(0.1)
        @test all(EMH.ramp_up(n, t) == 0.1 for t ∈ 𝒯)
        @test EMH.ramp_down(n) == FixedProfile(0.2)
        @test all(EMH.ramp_down(n, t) == 0.2 for t ∈ 𝒯)

        # Test the new functions of the package for the parameter types
        com_par = CommitParameters(FixedProfile(0.5), FixedProfile(2))
        @test EMH.opex_state(com_par) == FixedProfile(0.5)
        @test all(EMH.opex_state(com_par, t) == 0.5 for t ∈ 𝒯)
        @test EMH.time_state(com_par) == FixedProfile(2)
        @test all(EMH.time_state(com_par, t) == 2 for t ∈ 𝒯)

        @testset "$(nameof(typeof(ramp)))" for (ramp, exp_up, exp_down) ∈ [
            (RampBi(FixedProfile(0.1), FixedProfile(0.2)), 0.1, 0.2),
            (RampUp(FixedProfile(0.1)), 0.1, nothing),
            (RampDown(FixedProfile(0.2)), nothing, 0.2),
        ]
            if !isnothing(exp_up)
                @test EMH.ramp_up(ramp) == FixedProfile(exp_up)
                @test all(EMH.ramp_up(ramp, t) == exp_up for t ∈ 𝒯)
            end
            if !isnothing(exp_down)
                @test EMH.ramp_down(ramp) == FixedProfile(exp_down)
                @test all(EMH.ramp_down(ramp, t) == exp_down for t ∈ 𝒯)
            end
        end

        # Test the new functions of the package for the periods, cyclic in the first period
        t_a, t_b, t_c = collect(first(𝒯ᴵⁿᵛ))[1:3]
        pers = EMH.RefPeriods(t_a, t_b, t_c)
        @test EMH.prev_op(pers) == t_a
        @test EMH.current_op(pers) == t_b
        @test EMH.last_op(pers) == t_c
        pers = EMH.RefPeriods(nothing, t_a, t_c)
        @test EMH.prev_op(pers) == t_c
        @test EMH.current_op(pers) == t_a
        @test EMH.last_op(pers) == t_c
    end
end

# Test that all constructors of the parameter types of a `Reformer` result in the same
# type
@testset "Constructor methods" begin
    # Test the constructor with a single profile for the positive and negative limit
    profile = StrategicProfile([0.1, 0.2])
    ramp_ref = RampBi(profile, profile)
    ramp_def = RampBi(profile)
    @test all(
        getproperty(ramp_def, field) == getproperty(ramp_ref, field)
    for field ∈ fieldnames(RampBi))
end

# Test that the constraints of a `Reformer` are correctly implemented
@testset "Constraint implementation" begin
    function ref_standard_test(m, case)
        # Extract the individual elements
        n = get_nodes(case)[2]
        𝒯 = get_time_struct(case)
        𝒯ᴵⁿᵛ = strategic_periods(𝒯)

        # Reassign the values of the variables
        var_on = value.(m[:ref_on_b][n, :])
        var_off = value.(m[:ref_off_b][n, :])
        var_start = value.(m[:ref_start_b][n, :])
        var_shut = value.(m[:ref_shut_b][n, :])
        var_inst = value.(m[:cap_inst][n, :])
        var_use = value.(m[:cap_use][n, :])
        var_opex = value.(m[:opex_var][n, :])

        # Declare the periods with the previous period and the chunks of the minimum times
        ref_pers = ref_period_data(n, 𝒯)

        # Test that the states of the reformer are binary variables
        # - EMB.variables_node(m, 𝒩ʳᵉᶠ::Vector{<:AbstractReformer}, 𝒯::TimeStructure, modeltype::EnergyModel)
        @test all(
            is_binary(m[state][n, t])
        for t ∈ 𝒯, state ∈ [:ref_off_b, :ref_start_b, :ref_on_b, :ref_shut_b])

        # Test that exactly one state is active in each operational period
        # - EMB.create_node(m, n::AbstractReformer, 𝒯::TimeStructure, 𝒫, modeltype::EnergyModel)
        @test all(
            isapprox(
                var_off[t] + var_start[t] + var_on[t] + var_shut[t],
                1;
                atol = TEST_ATOL,
            )
        for t ∈ 𝒯)

        # Test that the usage is within the load limits of the installed capacity if the
        # reformer is on, and zero otherwise
        # - EMB.constraints_capacity(m, n::AbstractHydrogenNetworkNode, 𝒯::TimeStructure, var, modeltype::EnergyModel)
        @test all(
            EMH.min_load(n, t) * var_inst[t] * var_on[t] ⪅ var_use[t]
        for t ∈ 𝒯)
        @test all(
            var_use[t] ⪅ EMH.max_load(n, t) * var_inst[t] * var_on[t]
        for t ∈ 𝒯)

        # Test the cyclic sequence of the states: a state requires its predecessor in the
        # previous period (off, start-up, on, shutdown, off)
        # - EMH.constraints_state_seq(m, n::AbstractReformer, ref_pers::RefPeriods, state_a::Symbol, state_b::Symbol, modeltype::EnergyModel)
        @test all(
            var_off[t_prev] ⪆ var_start[t] - var_start[t_prev]
        for (; t_prev, t) ∈ ref_pers)
        @test all(
            var_start[t_prev] ⪆ var_on[t] - var_on[t_prev]
        for (; t_prev, t) ∈ ref_pers)
        @test all(
            var_on[t_prev] ⪆ var_shut[t] - var_shut[t_prev]
        for (; t_prev, t) ∈ ref_pers)
        @test all(
            var_shut[t_prev] ⪆ var_off[t] - var_off[t_prev]
        for (; t_prev, t) ∈ ref_pers)

        # Test the minimum times of the states: the time in the state within the chunk
        # that follows the period is at least the minimum time if the state is entered
        # - EMH.constraints_state_time_iter(m, n::AbstractReformer, per, t_last, ::Type{<:SimpleTimes}, modeltype::EnergyModel)
        @test all(
            sum(var_start[θ] * duration(θ) for θ ∈ chunk_start) ⪆
                EMH.time_startup(n, t) * (var_start[t] - var_start[t_prev])
        for (; t_prev, t, chunk_start) ∈ ref_pers)
        @test all(
            sum(var_shut[θ] * duration(θ) for θ ∈ chunk_shut) ⪆
                EMH.time_shutdown(n, t) * (var_shut[t] - var_shut[t_prev])
        for (; t_prev, t, chunk_shut) ∈ ref_pers)
        @test all(
            sum(var_off[θ] * duration(θ) for θ ∈ chunk_off) ⪆
                EMH.time_off(n, t) * (var_off[t] - var_off[t_prev])
        for (; t_prev, t, chunk_off) ∈ ref_pers)

        # Test the limits on the rate of change of the usage per duration of the installed
        # capacity while the reformer is on in both periods, for the types of limits that
        # include the positive or the negative change
        # - EMH.constraints_rate_of_change(m, n::AbstractReformer, ref_pers::RefPeriods, modeltype::EnergyModel)
        ref_pers_on = filter(ref_pers) do p
            round(var_on[p.t]) == 1 && round(var_on[p.t_prev]) == 1
        end
        if isa(EMH.ramp_limit(n), EMH.UnionRampUp)
            @test all(
                var_use[t] - var_use[t_prev] ⪅
                    var_inst[t] * EMH.ramp_up(n, t) * duration(t)
            for (; t_prev, t) ∈ ref_pers_on)
        end
        if isa(EMH.ramp_limit(n), EMH.UnionRampDown)
            @test all(
                var_use[t_prev] - var_use[t] ⪅
                    var_inst[t] * EMH.ramp_down(n, t) * duration(t)
            for (; t_prev, t) ∈ ref_pers_on)
        end

        # Test that the variable OPEX of a strategic period is the sum of the variable OPEX
        # of the usage and the costs of the states start-up, shutdown, and offline, which
        # are charged per unit of the installed capacity
        # - EMB.constraints_opex_var(m, n::AbstractReformer, 𝒯ᴵⁿᵛ, modeltype::EnergyModel)
        @test all(
            isapprox(
                var_opex[t_inv],
                sum(
                    (
                        opex_var(n, t) * var_use[t] +
                        EMH.opex_startup(n, t) * var_inst[t] * var_start[t] +
                        EMH.opex_shutdown(n, t) * var_inst[t] * var_shut[t] +
                        EMH.opex_off(n, t) * var_inst[t] * var_off[t]
                    ) * scale_op_sp(t_inv, t)
                for t ∈ t_inv);
                atol = TEST_ATOL,
            )
        for t_inv ∈ 𝒯ᴵⁿᵛ)
    end

    # Create, optimize, and test the model through the standard tests
    ref_optimize =
        (; kwargs...) -> element_optimize(ref_model, ref_standard_test; kwargs...)

    @testset "Base case" begin
        # Create and optimize the model
        m, case, modeltype = ref_optimize()
        n = get_nodes(case)[2]
        sink = get_nodes(case)[3]
        𝒯 = get_time_struct(case)
        𝒯ᴵⁿᵛ = strategic_periods(𝒯)
        t_inv_1, t_inv_2 = 𝒯ᴵⁿᵛ

        # Reassign the values of the variables
        var_opex = value.(m[:opex_var][n, :])

        # Test the capacity usage
        # Sp1: shutdown in period 2, offline in period 3, and start-up in period 4 cost
        #      1 + 1 + 4 = 6, staying on at the minimum load 1 costs 4.5 * 5 = 22.5
        # Sp2: a shutdown would require a start-up before period 3 and leave a deficit, so
        #      the usage is the minimum load 1 in period 2
        # - EMB.constraints_capacity(m, n::AbstractHydrogenNetworkNode, 𝒯::TimeStructure, var, modeltype::EnergyModel)
        exp_use = StrategicProfile([
            OperationalProfile([4, 0, 0, 0, 4]),
            OperationalProfile([4, 1, 4, 4, 4]),
        ])
        @test all(
            isapprox(value(m[:cap_use][n, t]), exp_use[t]; atol = TEST_ATOL)
        for t ∈ 𝒯)

        # Test that the installed capacity is fixed to the capacity of the node
        # - EMB.constraints_capacity(m, n::AbstractHydrogenNetworkNode, 𝒯::TimeStructure, var, modeltype::EnergyModel)
        @test all(is_fixed(m[:cap_inst][n, t]) for t ∈ 𝒯)
        @test all(value(m[:cap_inst][n, t]) == 4 for t ∈ 𝒯)

        # Test the inflow of CH₄, 1.25 per unit of usage, and the outflow of H₂, 1 per unit
        # - EMB.constraints_flow_in(m, n::Node, 𝒯::TimeStructure, modeltype::EnergyModel)
        # - EMB.constraints_flow_out(m, n::Node, 𝒯::TimeStructure, modeltype::EnergyModel)
        @test all(
            isapprox(value(m[:flow_in][n, t, ng]), exp_use[t] * 1.25; atol = TEST_ATOL)
        for t ∈ 𝒯)
        @test all(
            isapprox(value(m[:flow_out][n, t, h2]), exp_use[t]; atol = TEST_ATOL)
        for t ∈ 𝒯)

        # Test the fixed OPEX, 0 as the fixed OPEX of the reformer is 0
        # - EMB.constraints_opex_fixed(m, n::Node, 𝒯ᴵⁿᵛ, modeltype::EnergyModel)
        @test all(
            isapprox(value(m[:opex_fixed][n, t_inv]), 0; atol = TEST_ATOL)
        for t_inv ∈ 𝒯ᴵⁿᵛ)

        # Test the states
        # Sp1: on, shutdown, offline, start-up, on in the cyclic order, the minimum times
        #      1, 2, and 2 are met by the periods 2, 3, and 4 (duration 1, 2, and 2)
        # Sp2: on in all periods
        # - EMH.constraints_state_seq(m, n::AbstractReformer, ref_pers::RefPeriods, state_a::Symbol, state_b::Symbol, modeltype::EnergyModel)
        exp_val = Dict(
            :ref_on_b => StrategicProfile([
                OperationalProfile([1, 0, 0, 0, 1]),
                OperationalProfile([1, 1, 1, 1, 1]),
            ]),
            :ref_shut_b => StrategicProfile([
                OperationalProfile([0, 1, 0, 0, 0]),
                OperationalProfile([0, 0, 0, 0, 0]),
            ]),
            :ref_off_b => StrategicProfile([
                OperationalProfile([0, 0, 1, 0, 0]),
                OperationalProfile([0, 0, 0, 0, 0]),
            ]),
            :ref_start_b => StrategicProfile([
                OperationalProfile([0, 0, 0, 1, 0]),
                OperationalProfile([0, 0, 0, 0, 0]),
            ]),
        )
        @test all(
            isapprox(value(m[state][n, t]), exp_val[state][t]; atol = TEST_ATOL)
        for t ∈ 𝒯, state ∈ keys(exp_val))

        # Test the surplus of the sink
        # Sp2: the minimum load 1 exceeds the demand 0 in period 2
        # - EMB.constraints_capacity(m, n::AbstractHydrogenNetworkNode, 𝒯::TimeStructure, var, modeltype::EnergyModel)
        exp_val = StrategicProfile([
            OperationalProfile([0, 0, 0, 0, 0]),
            OperationalProfile([0, 1, 0, 0, 0]),
        ])
        @test all(
            isapprox(value(m[:sink_surplus][sink, t]), exp_val[t]; atol = TEST_ATOL)
        for t ∈ 𝒯)

        # Test the variable OPEX of the usage
        # Sp2: 1 * (4 + 1 + 2 * 4 + 2 * 4 + 2 * 4) = 29 for the usage
        # - EMB.constraints_opex_var(m, n::AbstractReformer, 𝒯ᴵⁿᵛ, modeltype::EnergyModel)
        exp_val = StrategicProfile([18, 29])
        @test var_opex[t_inv_2] ≈ exp_val[t_inv_2] atol = TEST_ATOL

        # Test the variable OPEX including the costs of the states
        # Sp1: 1 * (4 * 1 + 4 * 2) = 12 for the usage, 0.25 * 4 * 1 = 1 for the shutdown,
        #      0.125 * 4 * 2 = 1 for the offline state, and 0.5 * 4 * 2 = 4 for the
        #      start-up
        # - EMH.multiplication_variables(m, n::AbstractHydrogenNetworkNode, 𝒯::TimeStructure, var_b, modeltype::EnergyModel)
        @test var_opex[t_inv_1] ≈ exp_val[t_inv_1] atol = TEST_ATOL

        # Test the objective, in which the costs of Sp2 count with its duration 2
        # Sp1: 18 for the reformer and 2 * 1.25 * (4 * 1 + 4 * 2) = 30 for the CH₄
        # Sp2: 29 for the reformer, 2 * 1.25 * 29 = 72.5 for the CH₄, and 1 for the
        #      surplus
        @test objective_value(m) ≈ -((18 + 30) + 2 * (29 + 72.5 + 1))
    end

    @testset "Minimum state times" begin
        # Create and optimize the model with seven operational periods, a demand of zero in
        # the periods 2 to 6, and minimum times of the states per strategic period
        𝒯 = TwoLevel([1, 2], SimpleTimes([1, 1, 1, 1, 1, 1, 2]); op_per_strat = 8.0)
        demand = OperationalProfile([4, 0, 0, 0, 0, 0, 4])
        startup = CommitParameters(FixedProfile(0.5), StrategicProfile([2, 1]))
        shutdown = CommitParameters(FixedProfile(0.25), StrategicProfile([1, 2]))
        offline = CommitParameters(FixedProfile(0.125), StrategicProfile([1, 2]))
        m, case, modeltype = ref_optimize(; 𝒯, demand, startup, shutdown, offline)
        n = get_nodes(case)[2]

        # Test the states
        # Sp1: the start-up takes two periods, placed right before the demand, the
        #      shutdown a single period, and the reformer stays offline in between, the
        #      cheapest state
        # Sp2: the shutdown takes two periods, the offline state the required two periods,
        #      and the start-up the remaining single period
        # - EMH.constraints_state_time_iter(m, n::AbstractReformer, per, t_last, ::Type{<:SimpleTimes}, modeltype::EnergyModel)
        exp_val = Dict(
            :ref_on_b => StrategicProfile([
                OperationalProfile([1, 0, 0, 0, 0, 0, 1]),
                OperationalProfile([1, 0, 0, 0, 0, 0, 1]),
            ]),
            :ref_shut_b => StrategicProfile([
                OperationalProfile([0, 1, 0, 0, 0, 0, 0]),
                OperationalProfile([0, 1, 1, 0, 0, 0, 0]),
            ]),
            :ref_off_b => StrategicProfile([
                OperationalProfile([0, 0, 1, 1, 0, 0, 0]),
                OperationalProfile([0, 0, 0, 1, 1, 0, 0]),
            ]),
            :ref_start_b => StrategicProfile([
                OperationalProfile([0, 0, 0, 0, 1, 1, 0]),
                OperationalProfile([0, 0, 0, 0, 0, 1, 0]),
            ]),
        )
        @test all(
            isapprox(value(m[state][n, t]), exp_val[state][t]; atol = TEST_ATOL)
        for t ∈ 𝒯, state ∈ keys(exp_val))
    end

    @testset "Load limits" begin
        # Create and optimize the model with the minimum load 0.5 and the maximum load 0.75,
        # *i.e.*, a usage between 2 and 3
        m, case, modeltype = ref_optimize(; load_limits = LoadLimits(0.5, 0.75))
        n = get_nodes(case)[2]
        𝒯 = get_time_struct(case)

        # Test the capacity usage
        # Sp1: limited to 3 in periods 1 and 5, the reformer still shuts down as staying on
        #      at the minimum load 2 in periods 2 to 4 costs 4.5 * 2 * 5 = 45 instead of 6
        # Sp2: limited to 3 in periods 1, 3, 4, and 5, on at the minimum load 2 in period 2
        # - EMB.constraints_capacity(m, n::AbstractHydrogenNetworkNode, 𝒯::TimeStructure, var, modeltype::EnergyModel)
        exp_val = StrategicProfile([
            OperationalProfile([3, 0, 0, 0, 3]),
            OperationalProfile([3, 2, 3, 3, 3]),
        ])
        @test all(
            isapprox(value(m[:cap_use][n, t]), exp_val[t]; atol = TEST_ATOL)
        for t ∈ 𝒯)
    end

    @testset "Ramp limit - RampUp" begin
        # Create and optimize the model with a limit on the positive rate of change 0.25
        # per duration, *i.e.*, a change of the usage of 1 per duration
        ramp_limit = RampUp(FixedProfile(0.25))
        demand = StrategicProfile([
            OperationalProfile([1, 1, 4, 4, 4]),
            OperationalProfile([4, 1, 1, 1, 1]),
        ])
        m, case, modeltype = ref_optimize(; ramp_limit, demand)
        n = get_nodes(case)[2]
        𝒯 = get_time_struct(case)

        # Test the capacity usage
        # Sp1: the increase to 4 in period 3 (duration 2) is limited to 2, so the usage is
        #      2 in period 2, which avoids a deficit worth more than the surplus 1
        # Sp2: the increase from period 5 to period 1 (duration 1) is limited to 1, so the
        #      usage is 2 in period 1, as 3 requires a surplus 1 in period 5 (duration 2)
        #      that costs 9 and saves 6.5
        # - EMH.constraints_rate_of_change(m, n::AbstractReformer, ref_pers::RefPeriods, modeltype::EnergyModel)
        exp_val = StrategicProfile([
            OperationalProfile([1, 2, 4, 4, 4]),
            OperationalProfile([2, 1, 1, 1, 1]),
        ])
        @test all(
            isapprox(value(m[:cap_use][n, t]), exp_val[t]; atol = TEST_ATOL)
        for t ∈ 𝒯)
    end

    @testset "Ramp limit - RampDown" begin
        # Create and optimize the model with a limit on the negative rate of change 0.25
        # per duration, *i.e.*, a change of the usage of 1 per duration
        ramp_limit = RampDown(FixedProfile(0.25))
        demand = StrategicProfile([
            OperationalProfile([4, 4, 1, 1, 1]),
            OperationalProfile([1, 1, 1, 1, 4]),
        ])
        m, case, modeltype = ref_optimize(; ramp_limit, demand)
        n = get_nodes(case)[2]
        𝒯 = get_time_struct(case)

        # Test the capacity usage
        # Sp1: the decrease from period 2 to 3 (duration 2) is limited to 2, a usage of 4
        #      in period 2 requires a surplus 1 in period 3 that costs 9 and saves 6.5, so
        #      the usage is 3 in period 2
        # Sp2: the decrease from period 5 to period 1 (duration 1) is limited to 1, so the
        #      usage is 3 in period 1 and 2 in period 2, as that decrease is limited to 1
        # - EMH.constraints_rate_of_change(m, n::AbstractReformer, ref_pers::RefPeriods, modeltype::EnergyModel)
        exp_val = StrategicProfile([
            OperationalProfile([4, 3, 1, 1, 1]),
            OperationalProfile([3, 2, 1, 1, 4]),
        ])
        @test all(
            isapprox(value(m[:cap_use][n, t]), exp_val[t]; atol = TEST_ATOL)
        for t ∈ 𝒯)
    end

    @testset "Ramp limit - RampBi" begin
        # Create and optimize the model with a limit on the positive and negative rate of
        # change 0.25 per duration, *i.e.*, a change of the usage of 1 per duration
        ramp_limit = RampBi(FixedProfile(0.25))
        demand = StrategicProfile([
            OperationalProfile([4, 0, 0, 0, 4]),
            OperationalProfile([4, 4, 1, 4, 4]),
        ])
        m, case, modeltype = ref_optimize(; ramp_limit, demand)
        n = get_nodes(case)[2]
        𝒯 = get_time_struct(case)
        t_inv_1, t_inv_2 = strategic_periods(𝒯)

        # Reassign the values of the variables
        var_use = value.(m[:cap_use][n, :])

        # Test the capacity usage of Sp1
        # Sp1: the limit is lifted for changes at which the reformer is not on in both
        #      periods, so the usage jumps to 0 after the shutdown in period 2 and to 4
        #      after the start-up in period 5
        # - EMH.ramp_disjunct(m, n::AbstractReformer, ref_pers::RefPeriods, modeltype::EnergyModel)
        exp_val = StrategicProfile([
            OperationalProfile([4, 0, 0, 0, 4]),
            OperationalProfile([4, 4, 2, 4, 4]),
        ])
        @test all(
            isapprox(var_use[t], exp_val[t]; atol = TEST_ATOL)
        for t ∈ t_inv_1)

        # Test the capacity usage of Sp2
        # Sp2: the decrease to period 3 and the increase from it (duration 2) are limited
        #      to 2, so the usage is 2 in period 3, as 1 requires a deficit 1 and 2 in
        #      periods 2 and 4 that costs 19.5 net and saves 9
        # - EMH.constraints_rate_of_change(m, n::AbstractReformer, ref_pers::RefPeriods, modeltype::EnergyModel)
        @test all(
            isapprox(var_use[t], exp_val[t]; atol = TEST_ATOL)
        for t ∈ t_inv_2)
    end

    @testset "Operational scenarios and representative periods" begin
        # Create the time structures with 2 operational scenarios or 2 representative
        # periods of weight 0.5 with six periods of duration 1, the demand of the first
        # scenario or representative period for the limit on the rate of change across the
        # first period, the demand of the second one for the minimum time of the shutdown
        # across the last period, and a limit on the rate of change of 0.25 per duration
        ops = SimpleTimes(6, 1)
        oscs = OperationalScenarios(2, [ops, ops], [0.5, 0.5])
        reps = RepresentativePeriods(2, 1, [0.5, 0.5], [ops, ops])
        startup = CommitParameters(FixedProfile(0.5), FixedProfile(1))
        shutdown = CommitParameters(FixedProfile(0.25), FixedProfile(2))
        offline = CommitParameters(FixedProfile(0.125), FixedProfile(1))
        ramp_limit = RampBi(FixedProfile(0.25))
        @testset "$𝒯_name" for (𝒯_name, 𝒯, profile) ∈ [
            (
                "OperationalScenarios",
                TwoLevel(1, 1, oscs; op_per_strat = 6.0),
                ScenarioProfile,
            ),
            (
                "RepresentativePeriods",
                TwoLevel(1, 1, reps; op_per_strat = 6.0),
                RepresentativeProfile,
            ),
        ]
            demand = profile([
                OperationalProfile([4, 1, 1, 1, 1, 1]),
                OperationalProfile([0, 0, 0, 4, 4, 0]),
            ])
            m, case, modeltype = ref_optimize(;
                𝒯,
                demand,
                startup,
                shutdown,
                offline,
                ramp_limit,
            )
            n = get_nodes(case)[2]

            # Test the capacity usage
            # Scenario 1: the increase to the demand 4 in period 1 is limited to 1 above
            #             the usage 1 in the last period, as the reformer is on in both, so
            #             the usage is 2 in period 1, as 3 requires a surplus 1 in the
            #             periods 2 and 6 that costs 9 and saves 6.5
            # Scenario 2: on in the periods 4 and 5 with the demand 4
            # - EMH.constraints_rate_of_change_iterate(m, n::AbstractReformer, per, _, ::Type{<:OperationalScenarios}, modeltype::EnergyModel)
            # - EMH.constraints_rate_of_change_iterate(m, n::AbstractReformer, per, _, ::Type{<:RepresentativePeriods}, modeltype::EnergyModel)
            exp_val = profile([
                OperationalProfile([2, 1, 1, 1, 1, 1]),
                OperationalProfile([0, 0, 0, 4, 4, 0]),
            ])
            @test all(
                isapprox(value(m[:cap_use][n, t]), exp_val[t]; atol = TEST_ATOL)
            for t ∈ 𝒯)

            # Test the states
            # Scenario 1: on in all periods
            # Scenario 2: the shutdown in the last period requires the minimum time 2 and
            #             lasts until period 1, followed by offline in period 2 and start-up
            #             in period 3, which is cheaper (1 + 1 + 0.5 + 2) than staying on
            #             at the minimum load in the periods 6 to 3 (18)
            # - EMH.constraints_state_seq_iter(m, n::AbstractReformer, per, _, ::Type{<:OperationalScenarios}, modeltype::EnergyModel)
            # - EMH.constraints_state_seq_iter(m, n::AbstractReformer, per, _, ::Type{<:RepresentativePeriods}, modeltype::EnergyModel)
            # - EMH.constraints_state_time_iter(m, n::AbstractReformer, per, _, ::Type{<:OperationalScenarios}, modeltype::EnergyModel)
            # - EMH.constraints_state_time_iter(m, n::AbstractReformer, per, _, ::Type{<:RepresentativePeriods}, modeltype::EnergyModel)
            exp_val = Dict(
                :ref_on_b => profile([
                    OperationalProfile([1, 1, 1, 1, 1, 1]),
                    OperationalProfile([0, 0, 0, 1, 1, 0]),
                ]),
                :ref_start_b => profile([
                    OperationalProfile([0, 0, 0, 0, 0, 0]),
                    OperationalProfile([0, 0, 1, 0, 0, 0]),
                ]),
                :ref_shut_b => profile([
                    OperationalProfile([0, 0, 0, 0, 0, 0]),
                    OperationalProfile([1, 0, 0, 0, 0, 1]),
                ]),
                :ref_off_b => profile([
                    OperationalProfile([0, 0, 0, 0, 0, 0]),
                    OperationalProfile([0, 1, 0, 0, 0, 0]),
                ]),
            )
            @test all(
                isapprox(value(m[state][n, t]), exp_val[state][t]; atol = TEST_ATOL)
            for t ∈ 𝒯, state ∈ keys(exp_val))
        end
    end

    @testset "Investment model" begin
        # Create the investment model and the investment data without an initial capacity
        # and with the investment potential 6 above the useful capacity 4; the capex is 70
        # in Sp1 and 90 in Sp2
        inv_modeltype = InvestmentModel(
            Dict(co2 => FixedProfile(1000)),
            Dict(co2 => FixedProfile(0)),
            co2,
            0.0,
        )
        inv_data = SingleInvData(
            StrategicProfile([70, 90]),
            FixedProfile(6),
            ContinuousInvestment(FixedProfile(0), FixedProfile(6)),
        )

        @testset "With data" begin
            # Create and optimize the model with a limit on the rate of change
            data = ExtensionData[inv_data]
            ramp_limit = RampBi(FixedProfile(0.25))
            m, case, modeltype = ref_optimize(;
                cap = FixedProfile(0),
                data,
                ramp_limit,
                modeltype = inv_modeltype,
            )
            n = get_nodes(case)[2]
            𝒯 = get_time_struct(case)
            𝒯ᴵⁿᵛ = strategic_periods(𝒯)
            t_inv_1, t_inv_2 = 𝒯ᴵⁿᵛ

            # Reassign the values of the variables
            var_use = value.(m[:cap_use][n, :])

            # Test the additional variables of the linear reformulation, one per operational
            # period for each of the products with the states `ref_on_b`, `ref_start_b`,
            # `ref_shut_b`, and `ref_off_b`
            # - EMH.linear_reformulation(m, 𝒯::TimeStructure, var_binary, var_continuous, lb::TimeProfile, ub::TimeProfile)
            @test count(v -> isempty(name(v)), all_variables(m)) == 4 * length(𝒯)

            # Test the investments
            # A unit of capacity saves 6.5 per unit of duration with a demand above the
            # capacity, *i.e.*, 6.5 * 3 = 19.5 in Sp1 less 1.5 for the states, so 18, and
            # 6.5 * 7 = 45.5 in Sp2 less 3.375 for the usage in period 2 required by the
            # limit on the rate of change, so 42.125; a unit invested in Sp1 serves both
            # strategic periods (duration 1 and 2) and saves 18 + 2 * 42.125 = 102.25 for
            # the capex 70, a unit invested in Sp2 saves 2 * 42.125 = 84.25 for the capex
            # 90, so only Sp1 invests, up to the useful capacity 4
            # Sp1: 4 with the capex 70 * 4 = 280
            # Sp2: no investment, as the capacity of Sp1 remains available
            # - EMB.constraints_capacity_installed(m, n::EMB.Node, 𝒯::TimeStructure, modeltype::AbstractInvestmentModel)
            exp_val = StrategicProfile([4, 0])
            @test all(
                isapprox(value(m[:cap_add][n, t_inv]), exp_val[t_inv]; atol = TEST_ATOL)
            for t_inv ∈ 𝒯ᴵⁿᵛ)
            @test all(
                isapprox(value(m[:cap_inst][n, t]), 4; atol = TEST_ATOL)
            for t ∈ 𝒯)
            exp_val = StrategicProfile([280, 0])
            @test all(
                isapprox(value(m[:cap_capex][n, t_inv]), exp_val[t_inv]; atol = TEST_ATOL)
            for t_inv ∈ 𝒯ᴵⁿᵛ)

            # Test the capacity usage of Sp1
            # Sp1: as in the base case, the reformer shuts down in period 2 and starts up
            #      in period 4, and the limit is lifted for the change of the state
            # - EMH.multiplication_variables(m, n::AbstractHydrogenNetworkNode, 𝒯::TimeStructure, var_b, modeltype::AbstractInvestmentModel)
            exp_val = StrategicProfile([
                OperationalProfile([4, 0, 0, 0, 4]),
                OperationalProfile([4, 3, 4, 4, 4]),
            ])
            @test all(
                isapprox(var_use[t], exp_val[t]; atol = TEST_ATOL)
            for t ∈ t_inv_1)

            # Test the capacity usage of Sp2
            # Sp2: the reformer stays on and the decrease to period 2 is limited to 1
            # - EMH.ramp_disjunct(m, n::AbstractReformer, ref_pers::RefPeriods, modeltype::AbstractInvestmentModel)
            @test all(
                isapprox(var_use[t], exp_val[t]; atol = TEST_ATOL)
            for t ∈ t_inv_2)

            # Test the variable OPEX
            # Sp1: 18 as in the base case, as the products of the capacity and the states
            #      are reformulated exactly
            # Sp2: 1 * (4 + 3 + 3 * 8) = 31 for the usage
            # - EMB.constraints_opex_var(m, n::AbstractReformer, 𝒯ᴵⁿᵛ, modeltype::EnergyModel)
            exp_val = StrategicProfile([18, 31])
            @test all(
                isapprox(value(m[:opex_var][n, t_inv]), exp_val[t_inv]; atol = TEST_ATOL)
            for t_inv ∈ 𝒯ᴵⁿᵛ)

            # Test the objective
            # Sp1: 18 for the reformer and 30 for the CH₄
            # Sp2: 31 for the reformer, 2 * 1.25 * 31 = 77.5 for the CH₄, and 3 for the
            #      surplus in period 2 due to the limit on the rate of change
            # Capex: 280
            @test objective_value(m) ≈ -((18 + 30) + 2 * (31 + 77.5 + 3) + 280)
        end

        @testset "Without data" begin
            # Create and optimize the investment model for a reformer without investment
            # data and with a limit on the rate of change
            ramp_limit = RampBi(FixedProfile(0.25))
            demand = StrategicProfile([
                OperationalProfile([4, 0, 0, 0, 4]),
                OperationalProfile([4, 4, 1, 4, 4]),
            ])
            m, case, modeltype = ref_optimize(;
                ramp_limit,
                demand,
                modeltype = inv_modeltype,
            )
            n = get_nodes(case)[2]

            # Test that the model has no additional variables, as the products use the
            # installed capacity
            # - EMH.multiplication_variables(m, n::AbstractHydrogenNetworkNode, 𝒯::TimeStructure, var_b, modeltype::AbstractInvestmentModel)
            @test count(v -> isempty(name(v)), all_variables(m)) == 0

            # Test the objective, which is the one of the operational model, as the fixed
            # capacity is used for the products with the states and the bounds of the
            # disjunction
            # Sp1: shutdown in period 2 and start-up in period 4, 48 as in the base case
            # Sp2: usage 2 in period 3 due to the limit on the rate of change, 98 + 2 as
            #      for RampBi
            @test objective_value(m) ≈ -((18 + 30) + 2 * (98 + 2))
        end
    end
end

# Test that a `Reformer` can be read from and written to input files
@testset "Input processing" begin
    @testset "Reading" begin
        # Create the case data
        case, modeltype = ref_case()
        𝒯 = get_time_struct(case)
        case_data = EMInp.CaseData(𝒯, get_products(case), modeltype)
        n_ref = get_nodes(case)[2]
        fnames = fieldnames(Reformer)
        inp_ext = Base.get_extension(EMH, :EMInpExt)

        # Test that the node is created with the values of the case and `RampNone` if the
        # ramping type is not given
        # - EMInp.create_single_node(node_type::Type{Reformer}, id, node_data::Dict, case_data::AbstractCaseData, storyline::AbstractStoryline, modeltype::EnergyModel)
        # - EMInpExt.get_load_limits(node_data::Dict, dir_data::String, 𝒯::TimeStructure, storyline::AbstractStoryline)
        # - EMInpExt.get_commit_parameters(str::String, node_data::Dict, dir_data::String, 𝒯::TimeStructure, storyline::AbstractStoryline)
        node_data = Dict(
            "type" => "Reformer",
            "capacity" => 4,
            "OPEX_variable" => 1,
            "OPEX_fixed" => 0,
            "input" => Dict("CH₄" => 1.25),
            "output" => Dict("H₂" => 1),
            "load_limits_type" => "LoadLimits",
            "minimum_load" => 0.25,
            "maximum_load" => 1.0,
            "commit_startup_OPEX" => 0.5,
            "commit_startup_time" => 2,
            "commit_shutdown_OPEX" => 0.25,
            "commit_shutdown_time" => 1,
            "commit_offline_OPEX" => 0.125,
            "commit_offline_time" => 2,
        )
        args = ("reformer", node_data, case_data, BaseStoryline(), modeltype)
        n = EMInp.create_single_node(EMInp.NODE_MAP["Reformer"], args...)
        @test all(getproperty(n, field) == getproperty(n_ref, field) for field ∈ fnames)

        # Test that the ramping parameters are created from the given fields, the
        # directional limits of `RampBi` only if both are given, and of `RampUp` and
        # `RampDown` before `ramp_limit`
        # - EMInp.create_single_node(node_type::Type{Reformer}, id, node_data::Dict, case_data::AbstractCaseData, storyline::AbstractStoryline, modeltype::EnergyModel)
        # - EMInpExt.get_ramp_parameters(_::Type{RampBi}, node_data::Dict, dir_data::String, 𝒯::TimeStructure, storyline::AbstractStoryline)
        # - EMInpExt.get_ramp_parameters(_::Type{RampUp}, node_data::Dict, dir_data::String, 𝒯::TimeStructure, storyline::AbstractStoryline)
        # - EMInpExt.get_ramp_parameters(_::Type{RampDown}, node_data::Dict, dir_data::String, 𝒯::TimeStructure, storyline::AbstractStoryline)
        # - EMInpExt.get_ramp_parameters(_::Type{RampNone}, node_data::Dict, dir_data::String, 𝒯::TimeStructure, storyline::AbstractStoryline)
        read_ramp(ramp_type, ramp_data) = EMH.ramp_limit(
            EMInp.create_single_node(
                EMInp.NODE_MAP["Reformer"],
                "reformer",
                merge(node_data, Dict("ramp_parameter_type" => ramp_type), ramp_data),
                case_data,
                BaseStoryline(),
                modeltype,
            ),
        )
        @test read_ramp("RampBi", Dict("ramp_limit" => 0.1)) == RampBi(FixedProfile(0.1))
        ramp_data = Dict("ramp_limit" => 0.1, "ramp_limit_up" => 0.2)
        @test read_ramp("RampBi", ramp_data) == RampBi(FixedProfile(0.1))
        ramp_data = Dict("ramp_limit_up" => 0.2, "ramp_limit_down" => 0.3)
        @test read_ramp("RampBi", ramp_data) == RampBi(FixedProfile(0.2), FixedProfile(0.3))
        @test read_ramp("RampUp", Dict("ramp_limit" => 0.1)) == RampUp(FixedProfile(0.1))
        ramp_data = Dict("ramp_limit" => 0.1, "ramp_limit_up" => 0.2)
        @test read_ramp("RampUp", ramp_data) == RampUp(FixedProfile(0.2))
        @test read_ramp("RampDown", Dict("ramp_limit" => 0.1)) == RampDown(FixedProfile(0.1))
        ramp_data = Dict("ramp_limit" => 0.1, "ramp_limit_down" => 0.3)
        @test read_ramp("RampDown", ramp_data) == RampDown(FixedProfile(0.3))
        @test read_ramp("RampNone", Dict{String,Any}()) == RampNone()

        # Test that missing ramping limits result in an error
        # - EMInpExt.get_ramp_parameters(_::Type{RampBi}, node_data::Dict, dir_data::String, 𝒯::TimeStructure, storyline::AbstractStoryline)
        # - EMInpExt.get_ramp_parameters(_::Type{RampUp}, node_data::Dict, dir_data::String, 𝒯::TimeStructure, storyline::AbstractStoryline)
        # - EMInpExt.get_ramp_parameters(_::Type{RampDown}, node_data::Dict, dir_data::String, 𝒯::TimeStructure, storyline::AbstractStoryline)
        args = ("", 𝒯, BaseStoryline())
        msg =
            "The ramping type `RampBi` requires either the field `ramp_limit` or both " *
            "fields `ramp_limit_up` and `ramp_limit_down`."
        ramp_data = Dict("ramp_limit_up" => 0.1)
        @test_throws ArgumentError(msg) inp_ext.get_ramp_parameters(RampBi, ramp_data, args...)
        msg =
            "The ramping type `RampUp` requires either the field `ramp_limit` or the " *
            "field `ramp_limit_up`."
        ramp_data = Dict("ramp_limit_down" => 0.1)
        @test_throws ArgumentError(msg) inp_ext.get_ramp_parameters(RampUp, ramp_data, args...)
        msg =
            "The ramping type `RampDown` requires either the field `ramp_limit` or the " *
            "field `ramp_limit_down`."
        ramp_data = Dict("ramp_limit_up" => 0.1)
        @test_throws ArgumentError(msg) inp_ext.get_ramp_parameters(RampDown, ramp_data, args...)

        # Test that load limits of different number types are promoted to a common type
        # - EMInpExt.get_load_limits(_::Type{LoadLimits}, node_data::Dict, dir_data::String, 𝒯::TimeStructure, storyline::AbstractStoryline)
        load_data = Dict("minimum_load" => 0, "maximum_load" => 1.0)
        @test inp_ext.get_load_limits(LoadLimits, load_data, args...) == LoadLimits(0.0, 1.0)
    end

    @testset "Writing - $(nameof(typeof(ramp_limit)))" for ramp_limit ∈ [
        RampBi(FixedProfile(0.2), FixedProfile(0.3)),
        RampUp(FixedProfile(0.2)),
        RampDown(FixedProfile(0.3)),
        RampNone(),
    ]
        # Write the input files of the case and read them again
        case, modeltype = ref_case(; ramp_limit)
        𝒯 = get_time_struct(case)
        dir = mktempdir()
        casename = "case_ref"
        create_input_files(case, modeltype, dir; casename, profile_threshold = 3)
        case_inp, _ = setup_case(dir, OperationalModel, 𝒯, BaseCase(casename))
        n = only(filter(n -> isa(n, Reformer), get_nodes(case_inp)))
        n_ref = get_nodes(case)[2]

        # Test that the node is read with the values of the case
        # - EMInp.add_additional_fields!(map::OrderedDict{String,Any}, node::EMH.AbstractReformer)
        # - EMInp.add_additional_fields!(map::OrderedDict{String,Any}, ::RampDown)
        # - EMInp.add_additional_fields!(map::OrderedDict{String,Any}, ::RampUp)
        # - EMInp.add_additional_fields!(map::OrderedDict{String,Any}, ::RampBi)
        @test capacity(n) == capacity(n_ref)
        @test opex_var(n) == opex_var(n_ref)
        @test opex_fixed(n) == opex_fixed(n_ref)
        @test issetequal(inputs(n), inputs(n_ref))
        @test all(inputs(n, p) == inputs(n_ref, p) for p ∈ inputs(n_ref))
        @test issetequal(outputs(n), outputs(n_ref))
        @test all(outputs(n, p) == outputs(n_ref, p) for p ∈ outputs(n_ref))
        @test isempty(node_data(n))
        @test n.load_limits == n_ref.load_limits
        @test EMH.opex_startup(n) == EMH.opex_startup(n_ref)
        @test EMH.time_startup(n) == EMH.time_startup(n_ref)
        @test EMH.opex_shutdown(n) == EMH.opex_shutdown(n_ref)
        @test EMH.time_shutdown(n) == EMH.time_shutdown(n_ref)
        @test EMH.opex_off(n) == EMH.opex_off(n_ref)
        @test EMH.time_off(n) == EMH.time_off(n_ref)
        @test EMH.ramp_limit(n) == ramp_limit
    end
end
