# Declare all resources of the case
power = ResourceCarrier("Power", 0.0)
h2 = ResourceCarrier("H₂", 0.0)
co2 = ResourceEmit("CO₂", 1.0)

# Declare the tested types of `AbstractH2Storage`
h2_stor_types = [SimpleHydrogenStorage, HydrogenStorage]

# Declare the model type and the investment data of the investment tests
h2_stor_inv_modeltype = InvestmentModel(
    Dict(co2 => FixedProfile(10)),
    Dict(co2 => FixedProfile(0)),
    co2,
    0.0,
)
h2_stor_inv_data = StorageInvData(
    charge = NoStartInvData(
        FixedProfile(600),
        FixedProfile(10),
        ContinuousInvestment(FixedProfile(0), FixedProfile(10)),
    ),
    level = NoStartInvData(
        FixedProfile(300),
        FixedProfile(20),
        ContinuousInvestment(FixedProfile(0), FixedProfile(20)),
    ),
)

"""
    h2_stor_case(; kwargs...)

Create the `Case` and `modeltype` for the `AbstractH2Storage` tests. A H₂ source and a
power source (30 per unit) supply the storage, which is connected to a H₂ sink with a
deficit penalty of 200. The source is in addition connected directly to the sink. The H₂
source (9 per unit) has a capacity that varies between the operational periods, so that
the sink has a deficit in the last operational period of each strategic period, which the
storage reduces by charging in the periods with surplus (variable OPEX 1 per unit).

The default case has two strategic periods of different lengths, whose operational periods
have different durations. In both strategic periods, the surplus fills the storage to its
level capacity of 10 within two periods and the discharge is limited to 2 * 5 = 10 in the
last period, leaving a deficit. The surplus fits exactly to the level capacity (sp1) or
exceeds the charge capacity in the first period (sp2), so that neither the charging, nor
the level has a degree of freedom and the optimum is unique for both types.
"""
function h2_stor_case(;
    h2_stor_type = SimpleHydrogenStorage,
    𝒯 = TwoLevel([2, 3], SimpleTimes([1, 2, 1]); op_per_strat = 4),
    charge = StorCapOpexVar(FixedProfile(5), FixedProfile(1)),
    level = StorCap(FixedProfile(10)),
    discharge_charge = 2.0,
    level_charge = 2.0,
    p_min = 30.0,
    p_charge = 30.0,
    p_max = 150.0,
    data = ExtensionData[],
    modeltype = OperationalModel(
        Dict(co2 => FixedProfile(10)),
        Dict(co2 => FixedProfile(0)),
        co2,
    ),
)
    # Define the different resources
    𝒫 = [power, h2, co2]

    # Create the nodes
    supply = StrategicProfile([
        OperationalProfile([9, 6.5, 0]),
        OperationalProfile([11, 5.5, 0]),
    ])
    demand = StrategicProfile([
        OperationalProfile([6, 3, 12]),
        OperationalProfile([4, 3, 14]),
    ])
    h2_source = RefSource(
        "H₂ source",
        supply,
        FixedProfile(9),
        FixedProfile(0),
        Dict(h2 => 1),
    )
    el_source = RefSource(
        "power source",
        FixedProfile(5),
        FixedProfile(30),
        FixedProfile(0),
        Dict(power => 1),
    )
    if h2_stor_type == SimpleHydrogenStorage
        h2_storage = SimpleHydrogenStorage{CyclicStrategic}(
            "storage",
            charge,
            level,
            h2,
            Dict(h2 => 1, power => 0.01),
            Dict(h2 => 1),
            data,
            discharge_charge,
            level_charge,
        )
    else
        h2_storage = HydrogenStorage{CyclicStrategic}(
            "storage",
            charge,
            level,
            h2,
            power,
            data,
            discharge_charge,
            level_charge,
            p_min,
            p_charge,
            p_max,
        )
    end
    h2_sink = RefSink(
        "H₂ sink",
        demand,
        Dict(:surplus => FixedProfile(0), :deficit => FixedProfile(200)),
        Dict(h2 => 1),
    )
    𝒩 = [h2_source, el_source, h2_storage, h2_sink]

    # Connect the nodes
    ℒ = [
        Direct("H₂ source-storage", h2_source, h2_storage),
        Direct("power source-storage", el_source, h2_storage),
        Direct("storage-H₂ sink", h2_storage, h2_sink),
        Direct("H₂ source-H₂ sink", h2_source, h2_sink),
    ]

    # Input data structure
    case = Case(𝒯, 𝒫, [𝒩, ℒ])

    return case, modeltype
end

function h2_stor_model(; kwargs...)
    case, modeltype = h2_stor_case(; kwargs...)
    m = create_model(case, modeltype)
    return m, case, modeltype
end

"""
    h2_stor_interp(p, p̂, ŵ)

Linear interpolation of the relative compression energy `ŵ` between the breakpoints `p̂`
at the pressure `p`.
"""
function h2_stor_interp(p, p̂, ŵ)
    k = findlast(≤(p), p̂)
    k = min(k, length(p̂) - 1)
    return ŵ[k] + (p - p̂[k]) / (p̂[k+1] - p̂[k]) * (ŵ[k+1] - ŵ[k])
end

# Test that the fields of an `AbstractH2Storage` are correctly checked
@testset "Check functions" begin
    # Set the global to true to suppress the error message
    EMB.TEST_ENV = true

    # Test that the fields of a `SimpleHydrogenStorage` are correctly checked
    # - EMB.check_node(n::SimpleHydrogenStorage, 𝒯::TimeStructure, modeltype::EnergyModel, check_timeprofiles::Bool)
    @testset "SimpleHydrogenStorage" begin
        h2_stor_type = SimpleHydrogenStorage

        # Test that the default checks are called through a negative capacity
        # - EMB.check_node_default(n::Storage, 𝒯::TimeStructure, modeltype::EnergyModel, check_timeprofiles::Bool)
        charge = StorCapOpexVar(FixedProfile(-5), FixedProfile(1))
        @test_throws AssertionError h2_stor_model(; h2_stor_type, charge)

        # Test that a charge capacity above the level capacity divided by `level_charge`
        # in the second strategic period is caught
        level = StorCap(StrategicProfile([10, 9]))
        @test_throws AssertionError h2_stor_model(; h2_stor_type, level)

        # Test that a non-positive `discharge_charge` and `level_charge` are caught
        @test_throws AssertionError h2_stor_model(; h2_stor_type, discharge_charge = 0.0)
        @test_throws AssertionError h2_stor_model(; h2_stor_type, level_charge = 0.0)
    end

    # Test that the fields of a `HydrogenStorage` are correctly checked
    # - EMB.check_node(n::HydrogenStorage, 𝒯::TimeStructure, modeltype::EnergyModel, check_timeprofiles::Bool)
    @testset "HydrogenStorage" begin
        h2_stor_type = HydrogenStorage

        # Test that the default checks are called through a negative capacity
        # - EMB.check_node_default(n::Storage, 𝒯::TimeStructure, modeltype::EnergyModel, check_timeprofiles::Bool)
        charge = StorCapOpexVar(FixedProfile(-5), FixedProfile(1))
        @test_throws AssertionError h2_stor_model(; h2_stor_type, charge)

        # Test that a charge capacity above the level capacity divided by `level_charge`
        # in the second strategic period is caught
        level = StorCap(StrategicProfile([10, 9]))
        @test_throws AssertionError h2_stor_model(; h2_stor_type, level)

        # Test that a non-positive `discharge_charge` and `level_charge` are caught
        @test_throws AssertionError h2_stor_model(; h2_stor_type, discharge_charge = 0.0)
        @test_throws AssertionError h2_stor_model(; h2_stor_type, level_charge = 0.0)

        # Test that a non-positive minimum, charge, and maximum pressure are caught (a
        # non-positive maximum pressure violates the checks against the other pressures
        # as well)
        @test_throws AssertionError h2_stor_model(; h2_stor_type, p_min = 0.0)
        @test_throws AssertionError h2_stor_model(; h2_stor_type, p_charge = 0.0)
        @test_throws AssertionError h2_stor_model(; h2_stor_type, p_max = 0.0)

        # Test that a maximum pressure equal to the minimum pressure is caught
        @test_throws AssertionError h2_stor_model(; h2_stor_type, p_min = 150.0)

        # Test that a maximum pressure equal to the charge pressure is caught
        @test_throws AssertionError h2_stor_model(; h2_stor_type, p_charge = 150.0)
    end

    # Test that investment data are not allowed for a `HydrogenStorage`
    # - EMB.check_node_data(n::HydrogenStorage, data::InvestmentData, 𝒯::TimeStructure, modeltype::AbstractInvestmentModel, check_timeprofiles::Bool)
    @testset "Investment data" begin
        h2_stor_type = HydrogenStorage
        charge = StorCapOpexVar(FixedProfile(0), FixedProfile(1))
        level = StorCap(FixedProfile(0))
        data = ExtensionData[h2_stor_inv_data]
        modeltype = h2_stor_inv_modeltype
        kwargs = (; h2_stor_type, charge, level, data, modeltype)
        @test_throws AssertionError h2_stor_model(; kwargs...)
    end

    # Set the global to false to allow for error messages again
    EMB.TEST_ENV = false
end

# Test that the utility functions of an `AbstractH2Storage` return the correct values
@testset "Utility functions" begin
    # Create the nodes of both types with the same field values and a time structure for
    # the indexed extraction functions
    𝒯 = TwoLevel(2, 1, SimpleTimes(3, 2); op_per_strat = 6)
    𝒯ᴵⁿᵛ = strategic_periods(𝒯)
    charge_par = StorCapOpex(FixedProfile(10), FixedProfile(2), FixedProfile(1))
    level_par = StorCap(FixedProfile(200))
    nodes = [
        SimpleHydrogenStorage{CyclicStrategic}(
            "storage",
            charge_par,
            level_par,
            h2,
            Dict(h2 => 1, power => 0.01),
            Dict(h2 => 1),
            2.0,
            20.0,
        ),
        HydrogenStorage{CyclicStrategic}(
            "storage",
            charge_par,
            level_par,
            h2,
            power,
            2.0,
            20.0,
            30.0,
            40.0,
            150.0,
        ),
    ]
    n_simple, n_h2 = nodes

    @testset "Identification functions" begin
        # Test the functions of EnergyModelsBase
        @test all(!EMB.has_capacity(n) for n ∈ nodes)
        @test all(EMB.has_opex(n) for n ∈ nodes)
        @test all(EMB.has_input(n) for n ∈ nodes)
        @test all(EMB.has_output(n) for n ∈ nodes)
        @test all(!EMB.has_emissions(n) for n ∈ nodes)
        @test all(EMB.has_charge(n) for n ∈ nodes)
        @test all(EMB.has_charge_cap(n) for n ∈ nodes)
        @test all(EMB.has_charge_OPEX_fixed(n) for n ∈ nodes)
        @test all(EMB.has_charge_OPEX_var(n) for n ∈ nodes)
        @test all(!EMB.has_discharge(n) for n ∈ nodes)
        @test all(!EMB.has_discharge_cap(n) for n ∈ nodes)
        @test all(!EMB.has_discharge_OPEX_fixed(n) for n ∈ nodes)
        @test all(!EMB.has_discharge_OPEX_var(n) for n ∈ nodes)
        @test all(!EMB.has_level_OPEX_fixed(n) for n ∈ nodes)
        @test all(!EMB.has_level_OPEX_var(n) for n ∈ nodes)
    end

    @testset "Extraction functions" begin
        @testset "$(nameof(typeof(n)))" for n ∈ nodes
            # Test the functions of EnergyModelsBase
            @test isa(charge(n), StorCapOpex)
            @test capacity(charge(n)) == FixedProfile(10)
            @test all(capacity(charge(n), t) == 10 for t ∈ 𝒯)
            @test opex_var(charge(n)) == FixedProfile(2)
            @test all(opex_var(charge(n), t) == 2 for t ∈ 𝒯)
            @test opex_fixed(charge(n)) == FixedProfile(1)
            @test all(opex_fixed(charge(n), t_inv) == 1 for t_inv ∈ 𝒯ᴵⁿᵛ)
            @test isa(level(n), StorCap)
            @test capacity(level(n)) == FixedProfile(200)
            @test all(capacity(level(n), t) == 200 for t ∈ 𝒯)
            @test storage_resource(n) == h2
            @test isempty(node_data(n))

            # Test the new functions of the package
            @test EMH.discharge_charge(n) == 2
            @test EMH.level_charge(n) == 20
        end

        # Test the functions of EnergyModelsBase for a `SimpleHydrogenStorage`
        @test issetequal(inputs(n_simple), [h2, power])
        @test inputs(n_simple, h2) == 1
        @test inputs(n_simple, power) == 0.01
        @test outputs(n_simple) == [h2]
        @test outputs(n_simple, h2) == 1

        # Test the new methods of the package for functions of EnergyModelsBase
        @test inputs(n_h2) == [h2, power]
        @test all(inputs(n_h2, p) == 1 for p ∈ [h2, power])
        @test outputs(n_h2) == [h2]
        @test all(outputs(n_h2, p) == 1 for p ∈ [h2, power])

        # Test the new functions of the package for a `HydrogenStorage`
        @test EMH.electricity_resource(n_h2) == power
        @test EMH.p_min(n_h2) == 30
        @test EMH.p_charge(n_h2) == 40
        @test EMH.p_max(n_h2) == 150
    end

    @testset "Compression functions" begin
        # Test the compression energy for the ratio 4 with κ = 2, T₁ = 300, and η = 1: the
        # pressure factor is 4^(1/2) - 1 = 1, so κ R T₁ / (κ - 1) / η = 600 R J/mol
        # - EMH.compression_energy(p₁, p₂; T₁, κ, η)
        r_gas = 8.31446261815324
        @test EMH.compression_energy(1.0, 1.0) == 0
        @test EMH.compression_energy(1.0, 4.0; T₁ = 300.0, κ = 2.0, η = 1.0) ≈ 600 * r_gas
        @test EMH.compression_energy(2.0, 8.0; T₁ = 300.0, κ = 2.0, η = 1.0) ≈ 600 * r_gas

        # Test the compression energy with the defaults T₁ = 298.15, κ = 1.41, and η = 0.75
        # for the ratio 2: 1.41 R 298.15 / 0.41 (2^(0.41/1.41) - 1) / 0.75
        # - EMH.compression_energy(p₁, p₂; T₁, κ, η)
        @test EMH.compression_energy(1.0, 2.0) ≈ 2538.2526 rtol = 1e-6

        # Declare the arguments of the relative compression energy, the compression energy
        # divided by M LHV 1000 = 2e5 (κ = 2, T₁ = 300, η = 1, M = 2, LHV = 100)
        kwargs = (; T₁ = 300.0, κ = 2.0, η = 1.0)

        # Test that no energy is required for a pressure at or below the inlet pressure
        # - EMH.energy_curve(p::Float64, pᵢₙ::Float64, PR::Float64, n_comp::Int, M::Float64, LHV::Float64; T₁::Float64, κ::Float64, η::Float64)
        @test EMH.energy_curve(1.0, 1.0, 4.0, 2, 2.0, 100.0; kwargs...) == 0
        @test EMH.energy_curve(0.5, 1.0, 4.0, 2, 2.0, 100.0; kwargs...) == 0

        # Test that a delivery pressure in the first stage requires one compression from
        # 1 to 4, *i.e.*, 600 R / 2e5
        # - EMH.energy_curve(p::Float64, pᵢₙ::Float64, PR::Float64, n_comp::Int, M::Float64, LHV::Float64; T₁::Float64, κ::Float64, η::Float64)
        @test EMH.energy_curve(4.0, 1.0, 4.0, 1, 2.0, 100.0; kwargs...) ≈ 600 * r_gas / 2e5
        @test EMH.energy_curve(4.0, 1.0, 4.0, 2, 2.0, 100.0; kwargs...) ≈ 600 * r_gas / 2e5

        # Test that a delivery pressure in the second stage (8 = 4 * 2) requires the
        # compressions 1 to 4 and 4 to 8, *i.e.*, 600 R (1 + (2^(1/2) - 1)) / 2e5
        # - EMH.energy_curve(p::Float64, pᵢₙ::Float64, PR::Float64, n_comp::Int, M::Float64, LHV::Float64; T₁::Float64, κ::Float64, η::Float64)
        @test EMH.energy_curve(8.0, 1.0, 4.0, 2, 2.0, 100.0; kwargs...) ≈
              600 * r_gas * sqrt(2) / 2e5

        # Test that a delivery pressure at the end of the second stage requires the
        # compressions 1 to 4 and 4 to 16, *i.e.*, 2 * 600 R / 2e5
        # - EMH.energy_curve(p::Float64, pᵢₙ::Float64, PR::Float64, n_comp::Int, M::Float64, LHV::Float64; T₁::Float64, κ::Float64, η::Float64)
        @test EMH.energy_curve(16.0, 1.0, 4.0, 2, 2.0, 100.0; kwargs...) ≈
              2 * 600 * r_gas / 2e5

        # Test the default efficiency 0.7, which differs from that of `compression_energy`:
        # 1.41 R 298.15 / 0.41 (2^(0.41/1.41) - 1) / 0.7 / 2e5
        # - EMH.energy_curve(p::Float64, pᵢₙ::Float64, PR::Float64, n_comp::Int, M::Float64, LHV::Float64; T₁::Float64, κ::Float64, η::Float64)
        @test EMH.energy_curve(2.0, 1.0, 2.0, 1, 2.0, 100.0) ≈ 0.01359778 rtol = 1e-6
    end
end

# Test that all constructors of the types of `AbstractH2Storage` result in the same node
@testset "Constructor methods" begin
    charge_par = StorCapOpex(FixedProfile(10), FixedProfile(2), FixedProfile(1))
    level_par = StorCap(FixedProfile(200))

    # Declare the arguments in front of and behind the field `data` for both types
    args_front = Dict(
        SimpleHydrogenStorage => (
            "storage",
            charge_par,
            level_par,
            h2,
            Dict(h2 => 1, power => 0.01),
            Dict(h2 => 1),
        ),
        HydrogenStorage => ("storage", charge_par, level_par, h2, power),
    )
    args_back = Dict(
        SimpleHydrogenStorage => (2.0, 20.0),
        HydrogenStorage => (2.0, 20.0, 30.0, 40.0, 150.0),
    )
    args_back_int = Dict(
        SimpleHydrogenStorage => (2, 20),
        HydrogenStorage => (2, 20, 30, 40, 150),
    )

    @testset "$(nameof(h2_stor_type))" for h2_stor_type ∈ h2_stor_types
        fnames = fieldnames(h2_stor_type)
        front = args_front[h2_stor_type]
        back = args_back[h2_stor_type]

        # Test the outer constructor without the field `data` against the inner constructor
        n_ref = h2_stor_type{CyclicStrategic}(front..., ExtensionData[], back...)
        n_def = h2_stor_type{CyclicStrategic}(front..., back...)
        @test all(
            getproperty(n_def, field) == getproperty(n_ref, field)
        for field ∈ fnames)

        # Test that integer ratios and pressures are converted to the same node
        n_int = h2_stor_type{CyclicStrategic}(front..., args_back_int[h2_stor_type]...)
        @test all(
            getproperty(n_int, field) == getproperty(n_ref, field)
        for field ∈ fnames)
    end
end

# Test that the constraints of the types of `AbstractH2Storage` are correctly implemented
@testset "Constraint implementation" begin
    function h2_stor_standard_test(m, case)
        # Extract the individual elements
        n = get_nodes(case)[3]
        𝒯 = get_time_struct(case)

        # Reassign the values of the variables
        var_charge = value.(m[:stor_charge_use][n, :])
        var_charge_inst = value.(m[:stor_charge_inst][n, :])
        var_level = value.(m[:stor_level][n, :])
        var_level_inst = value.(m[:stor_level_inst][n, :])
        var_in = value.(m[:flow_in][n, :, :])

        # Test that the level stays below the installed level capacity, the charge usage
        # below the installed charge capacity, the discharge usage below the installed
        # charge capacity times `discharge_charge`, and the installed charge capacity times
        # `level_charge` below the installed level capacity
        # - EMB.constraints_capacity(m, n::AbstractH2Storage, 𝒯::TimeStructure, modeltype::EnergyModel)
        @test all(var_level[t] ⪅ var_level_inst[t] for t ∈ 𝒯)
        @test all(var_charge[t] ⪅ var_charge_inst[t] for t ∈ 𝒯)
        @test all(
            value(m[:stor_discharge_use][n, t]) ⪅
                EMH.discharge_charge(n) * var_charge_inst[t]
        for t ∈ 𝒯)
        @test all(EMH.level_charge(n) * var_charge_inst[t] ⪅ var_level_inst[t] for t ∈ 𝒯)

        # Test that the inflow of the stored resource of a `HydrogenStorage` is the charge
        # usage and that the inflow of electricity is the inflow of the stored resource
        # times the relative compression energy, interpolated linearly between the
        # breakpoints at the pressure of the level (linear between the minimum and maximum
        # pressure)
        # - EMB.constraints_flow_in(m, n::HydrogenStorage, 𝒯::TimeStructure, modeltype::EnergyModel)
        if isa(n, HydrogenStorage)
            # Declare the breakpoints of the pressure and the relative compression energy
            # of the constraint, with the compression train of the maximum ratio 2.5 per
            # stage, M = 2.02, and LHV = 120
            p_in, p_lo, p_up = EMH.p_charge(n), EMH.p_min(n), EMH.p_max(n)
            n_comp = Int(ceil(log(p_up / p_in) / log(2.5)))
            pr = (p_up / p_in)^(1 / n_comp)
            p_stage = [p_in * pr^i for i ∈ 0:n_comp-1]
            p_all = [p_lo; p_stage; (1 / 3 * pr + 2 / 3) * p_stage; p_up]
            p_bp = sort(unique(filter(≥(p_lo), p_all)))
            w_bp = [EMH.energy_curve(p, p_in, pr, n_comp, 2.02, 120.0) for p ∈ p_bp]
            p_frac(t) = var_level[t] / capacity(level(n), t)
            p_level(t) = clamp(p_lo + (p_up - p_lo) * p_frac(t), p_lo, p_up)

            @test all(
                isapprox(var_in[t, h2], var_charge[t]; atol = TEST_ATOL)
            for t ∈ 𝒯)
            @test all(
                isapprox(
                    var_in[t, power],
                    var_in[t, h2] * h2_stor_interp(p_level(t), p_bp, w_bp);
                    atol = TEST_ATOL,
                    rtol = 1e-4,
                )
            for t ∈ 𝒯)
        end
    end

    # Create, optimize, and test the model through the standard tests
    h2_stor_optimize =
        (; kwargs...) -> element_optimize(h2_stor_model, h2_stor_standard_test; kwargs...)

    # Declare the relative compression energy of the `HydrogenStorage` with the
    # pressures p_min = p_charge = 30 and p_max = 150: n_comp = ceil(log(150/30) /
    # log(2.5)) = 2 stages with the ratio PR = √5; the breakpoints p_min,
    # p_charge * PR^i and (PR/3 + 2/3) * p_charge * PR^i for i = 0, 1, and p_max are
    # [30, 42.36, 67.08, 94.72, 150]; the energies are those of the compression from
    # 30 (stage limits 30, 67.08, 150) with κ = 1.41, T₁ = 298.15, and η = 0.7,
    # divided by M LHV 1000 = 2.02 * 120 * 1000
    # (rounded to four and six decimals)
    p̂ = [30.0, 42.3607, 67.082, 94.7214, 150.0]
    ŵ = [0.0, 0.005302, 0.013246, 0.018548, 0.026492]

    # The pressure is linear in the level, p = 30 + 120 * level / 10, so the levels 3,
    # 5, and 10 (full) are at the pressures 66, 90, and 150
    wₚ = [h2_stor_interp(66.0, p̂, ŵ), h2_stor_interp(90.0, p̂, ŵ), ŵ[5]]

    # Declare the charge usage of both types, the surplus of the source over the demand
    # before the deficit
    # Sp1: surplus 3 in period 1 and 3.5 in period 2, below the capacity 5
    # Sp2: surplus 7 in period 1, above the capacity 5, and 2.5 in period 2
    exp_charge = StrategicProfile([
        OperationalProfile([3, 3.5, 0]),
        OperationalProfile([5, 2.5, 0]),
    ])

    # Declare the electricity demand per unit charged, 0.01 for the `SimpleHydrogenStorage`
    # and the interpolated relative compression energy for the `HydrogenStorage`
    exp_power = Dict(
        SimpleHydrogenStorage => FixedProfile(0.01),
        HydrogenStorage => StrategicProfile([
            OperationalProfile([wₚ[1], wₚ[3], 0]),
            OperationalProfile([wₚ[2], wₚ[3], 0]),
        ]),
    )

    # Declare the objective of both types
    # Costs per strategic period: H₂ source 9, power 30, charging 1, and deficit 200
    # per unit, where the `SimpleHydrogenStorage` needs 0.01 power per unit charged;
    # charged 3 * 1 + 3.5 * 2 = 10 in Sp1 and 5 * 1 + 2.5 * 2 = 10 in Sp2
    # Sp1: 9 * (9 * 1 + 6.5 * 2) + 30 * power + 1 * 10 + 200 * 2
    # Sp2: 9 * (9 * 1 + 5.5 * 2) + 30 * power + 1 * 10 + 200 * 4
    exp_obj = Dict(
        SimpleHydrogenStorage => -(
            2 * (198 + 30 * (0.03 * 1 + 0.035 * 2) + 10 + 400) +
            3 * (180 + 30 * (0.05 * 1 + 0.025 * 2) + 10 + 800)
        ),
        HydrogenStorage => -(
            2 * (198 + 30 * (3 * wₚ[1] * 1 + 3.5 * wₚ[3] * 2) + 10 + 400) +
            3 * (180 + 30 * (5 * wₚ[2] * 1 + 2.5 * wₚ[3] * 2) + 10 + 800)
        ),
    )

    @testset "Base case - $(nameof(h2_stor_type))" for h2_stor_type ∈ h2_stor_types
        # Create and optimize the model
        m, case, modeltype = h2_stor_optimize(; h2_stor_type)
        n, n_sink = get_nodes(case)[[3, 4]]
        𝒯 = get_time_struct(case)

        # Test the charge usage, the surplus of the source over the demand before the
        # deficit
        # - EMB.constraints_capacity(m, n::AbstractH2Storage, 𝒯::TimeStructure, modeltype::EnergyModel)
        @test all(
            isapprox(value(m[:stor_charge_use][n, t]), exp_charge[t]; atol = TEST_ATOL)
        for t ∈ 𝒯)

        # Test the level, cyclic in each strategic period and bound by the level
        # capacity 10 after period 2
        # Sp1: 3 after period 1, 3 + 3.5 * 2 = 10 after period 2, 0 after the discharge
        # Sp2: 5 after period 1, 5 + 2.5 * 2 = 10 after period 2, 0 after the discharge
        # - EMB.constraints_capacity(m, n::AbstractH2Storage, 𝒯::TimeStructure, modeltype::EnergyModel)
        exp_val = StrategicProfile([
            OperationalProfile([3, 10, 0]),
            OperationalProfile([5, 10, 0]),
        ])
        @test all(
            isapprox(value(m[:stor_level][n, t]), exp_val[t]; atol = TEST_ATOL)
        for t ∈ 𝒯)

        # Test the discharge usage in period 3, limited by the charge capacity times
        # `discharge_charge`, 2 * 5 = 10, for the duration 1, which empties the storage
        # Sp1: 10 of the demand 12
        # Sp2: 10 of the demand 14
        # - EMB.constraints_capacity(m, n::AbstractH2Storage, 𝒯::TimeStructure, modeltype::EnergyModel)
        exp_val = StrategicProfile([
            OperationalProfile([0, 0, 10]),
            OperationalProfile([0, 0, 10]),
        ])
        @test all(
            isapprox(value(m[:stor_discharge_use][n, t]), exp_val[t]; atol = TEST_ATOL)
        for t ∈ 𝒯)

        # Test the deficit of the sink in period 3, the demand minus the discharge
        # Sp1: 12 - 10
        # Sp2: 14 - 10
        # - EMB.constraints_capacity(m, n::AbstractH2Storage, 𝒯::TimeStructure, modeltype::EnergyModel)
        exp_val = StrategicProfile([
            OperationalProfile([0, 0, 2]),
            OperationalProfile([0, 0, 4]),
        ])
        @test all(
            isapprox(value(m[:sink_deficit][n_sink, t]), exp_val[t]; atol = TEST_ATOL)
        for t ∈ 𝒯)

        # Test the electricity demand of the storage, 0.01 per unit charged for the
        # `SimpleHydrogenStorage` and the charged amount times the interpolated
        # relative compression energy at the end of the period for the `HydrogenStorage`
        # Sp1: pressures 66 in period 1 and 150 in period 2
        # Sp2: pressures 90 in period 1 and 150 in period 2
        # - EMB.constraints_flow_in(m, n::HydrogenStorage, 𝒯::TimeStructure, modeltype::EnergyModel)
        @test all(
            isapprox(
                value(m[:flow_in][n, t, power]),
                exp_charge[t] * exp_power[h2_stor_type][t];
                atol = TEST_ATOL,
                rtol = 1e-4,
            )
        for t ∈ 𝒯)

        # Test that the installed charge and level capacities are fixed to the capacities of
        # the node
        # - EMB.constraints_capacity(m, n::AbstractH2Storage, 𝒯::TimeStructure, modeltype::EnergyModel)
        @test all(is_fixed(m[:stor_charge_inst][n, t]) for t ∈ 𝒯)
        @test all(value(m[:stor_charge_inst][n, t]) == 5 for t ∈ 𝒯)
        @test all(is_fixed(m[:stor_level_inst][n, t]) for t ∈ 𝒯)
        @test all(value(m[:stor_level_inst][n, t]) == 10 for t ∈ 𝒯)

        # Test the objective, the negated costs per strategic period times its
        # duration 2 and 3, with the relative tolerance accounting for the rounding of the
        # breakpoints and for the feasibility tolerance of SCIP in the bilinear model times
        # the deficit penalty
        @test objective_value(m) ≈ exp_obj[h2_stor_type] rtol = 1e-6
    end

    @testset "HydrogenStorage" begin
        @testset "Charge pressure below minimum pressure" begin
            # Create and optimize the model with the charge pressure 20: n_comp =
            # ceil(log(150/20) / log(2.5)) = 3 and PR = 7.5^(1/3); the breakpoints below
            # p_min = 30 are removed from p_charge * PR^i = [20, 39.15, 76.63] and
            # (PR/3 + 2/3) * p_charge * PR^i = [26.38, 51.64, 101.09], leaving [30, 39.15,
            # 51.64, 76.63, 101.09, 150]; the relative energy at the empty storage is not
            # zero
            m, case, modeltype = h2_stor_optimize(;
                h2_stor_type = HydrogenStorage,
                p_charge = 20.0,
            )
            n = get_nodes(case)[3]
            𝒯 = get_time_struct(case)
            p̂ = [30.0, 39.1487, 51.6428, 76.6309, 101.0873, 150.0]
            ŵ = [0.006287, 0.010836, 0.01505, 0.021672, 0.025886, 0.032508]
            wₚ = [h2_stor_interp(66.0, p̂, ŵ), h2_stor_interp(90.0, p̂, ŵ), ŵ[6]]

            # Test the electricity demand with the charge and level of the base case,
            # *i.e.*, the pressures 66, 90, and 150
            # Sp1: 3 units charged at 66 (between 51.64 and 76.63) in period 1, 3.5 at 150
            # Sp2: 5 units charged at 90 (between 76.63 and 101.09) in period 1, 2.5 at 150
            # - EMB.constraints_flow_in(m, n::HydrogenStorage, 𝒯::TimeStructure, modeltype::EnergyModel)
            exp_val = StrategicProfile([
                OperationalProfile([wₚ[1], wₚ[3], 0]),
                OperationalProfile([wₚ[2], wₚ[3], 0]),
            ])
            @test all(
                isapprox(
                    value(m[:flow_in][n, t, power]),
                    exp_charge[t] * exp_val[t];
                    atol = TEST_ATOL,
                    rtol = 1e-4,
                )
            for t ∈ 𝒯)
        end

        @testset "Charge pressure above minimum pressure" begin
            # Create and optimize the model with the charge pressure 70: n_comp =
            # ceil(log(150/70) / log(2.5)) = 1 and PR = 150/70; the breakpoints are
            # [30, 70, 96.67, 150] and the relative energy is 0 up to the charge pressure
            m, case, modeltype = h2_stor_optimize(;
                h2_stor_type = HydrogenStorage,
                p_charge = 70.0,
            )
            n = get_nodes(case)[3]
            𝒯 = get_time_struct(case)
            p̂ = [30.0, 70.0, 96.6667, 150.0]
            ŵ = [0.0, 0.0, 0.004944, 0.012465]
            wₚ = [h2_stor_interp(90.0, p̂, ŵ), ŵ[4]]

            # Test the electricity demand with the charge and level of the base case
            # Sp1: no electricity for the 3 units charged at the pressure 66 in period 1,
            #      below the charge pressure, and 3.5 units at 150 in period 2
            # Sp2: 5 units charged at 90 (between 70 and 96.67) in period 1, 2.5 at 150
            # - EMB.constraints_flow_in(m, n::HydrogenStorage, 𝒯::TimeStructure, modeltype::EnergyModel)
            exp_val = StrategicProfile([
                OperationalProfile([0, wₚ[2], 0]),
                OperationalProfile([wₚ[1], wₚ[2], 0]),
            ])
            @test all(
                isapprox(
                    value(m[:flow_in][n, t, power]),
                    exp_charge[t] * exp_val[t];
                    atol = TEST_ATOL,
                    rtol = 1e-4,
                )
            for t ∈ 𝒯)
        end
    end

    @testset "Investments" begin
        # Create and optimize the model of a `SimpleHydrogenStorage` without capacities and
        # with `level_charge = 3`, which requires investments in both capacities: the level
        # capacity is at least 3 times the charge capacity c, so a unit of c costs
        # 600 + 3 * 300 = 1500; c (and the discharge capacity 2c) saves 200 - (9 + 1 + 0.01
        # * 30) = 189.7 per unit stored, as the stored energy of each strategic period is
        # 2c (discharge in period 3) up to the surplus 10, so a unit of c saves
        # 2 * 189.7 * (2 + 3) = 1897 up to c = 5 and nothing beyond, hence c = 5
        m, case, modeltype = h2_stor_optimize(;
            charge = StorCapOpexVar(FixedProfile(0), FixedProfile(1)),
            level = StorCap(FixedProfile(0)),
            level_charge = 3.0,
            data = ExtensionData[h2_stor_inv_data],
            modeltype = h2_stor_inv_modeltype,
        )
        n = get_nodes(case)[3]
        𝒯 = get_time_struct(case)
        𝒯ᴵⁿᵛ = strategic_periods(𝒯)

        # Test the investments in the charge capacity
        # Sp1: 5, used in both strategic periods
        # Sp2: no investment
        # - EMB.constraints_capacity(m, n::AbstractH2Storage, 𝒯::TimeStructure, modeltype::EnergyModel)
        exp_val = StrategicProfile([5, 0])
        @test all(
            isapprox(
                value(m[:stor_charge_add][n, t_inv]),
                exp_val[t_inv];
                atol = TEST_ATOL,
            )
        for t_inv ∈ 𝒯ᴵⁿᵛ)
        @test all(
            isapprox(value(m[:stor_charge_inst][n, t]), 5; atol = TEST_ATOL)
        for t ∈ 𝒯)
        exp_val = StrategicProfile([600 * 5, 0])
        @test all(
            isapprox(
                value(m[:stor_charge_capex][n, t_inv]),
                exp_val[t_inv];
                atol = TEST_ATOL,
            )
        for t_inv ∈ 𝒯ᴵⁿᵛ)

        # Test the investments in the level capacity, bound from below by the installed
        # charge capacity times `level_charge`, 3 * 5 = 15, above the maximum level 10
        # Sp1: 15
        # Sp2: no investment
        # - EMB.constraints_capacity(m, n::AbstractH2Storage, 𝒯::TimeStructure, modeltype::EnergyModel)
        exp_val = StrategicProfile([15, 0])
        @test all(
            isapprox(value(m[:stor_level_add][n, t_inv]), exp_val[t_inv]; atol = TEST_ATOL)
        for t_inv ∈ 𝒯ᴵⁿᵛ)
        @test all(
            isapprox(value(m[:stor_level_inst][n, t]), 15; atol = TEST_ATOL)
        for t ∈ 𝒯)
        exp_val = StrategicProfile([300 * 15, 0])
        @test all(
            isapprox(
                value(m[:stor_level_capex][n, t_inv]),
                exp_val[t_inv];
                atol = TEST_ATOL,
            )
        for t_inv ∈ 𝒯ᴵⁿᵛ)

        # Test the objective, the negated costs per strategic period times its duration 2
        # and 3 plus the capex; the storage is operated as in the base case, charged with
        # the surplus (3 and 3.5 in Sp1, 5 limited by the installed charge capacity and
        # 2.5 in Sp2) with the same discharge and deficit
        # Sp1: 611 as in the base case
        # Sp2: 993 as in the base case
        # Capex: 600 * 5 + 300 * 15 = 7500
        @test objective_value(m) ≈ -(2 * 611 + 3 * 993 + 7500) atol = TEST_ATOL
    end
end

# Test that the `AbstractH2Storage` types can be read from and written to input files
@testset "Input processing" begin
    @testset "Reading - $(nameof(h2_stor_type))" for h2_stor_type ∈ h2_stor_types
        # Create the case data
        case, modeltype = h2_stor_case(; h2_stor_type)
        case_data = EMInp.CaseData(get_time_struct(case), get_products(case), modeltype)
        n_ref = get_nodes(case)[3]
        fnames = fieldnames(h2_stor_type)

        # Test that the node is created with the values of the case
        # - EMInp.create_single_node(node_type::Type{SimpleHydrogenStorage}, id, node_data::Dict, case_data::AbstractCaseData, storyline::AbstractStoryline, modeltype::EnergyModel)
        # - EMInp.create_single_node(node_type::Type{HydrogenStorage}, id, node_data::Dict, case_data::AbstractCaseData, storyline::AbstractStoryline, modeltype::EnergyModel)
        node_data = Dict(
            "type" => String(nameof(h2_stor_type)),
            "storage_behavior" => "CyclicStrategic",
            "charge_parameters_type" => "StorCapOpexVar",
            "charge_capacity" => 5,
            "charge_OPEX_variable" => 1,
            "level_parameters_type" => "StorCap",
            "level_capacity" => 10,
            "resource_stored" => "H₂",
            "discharge_to_charge" => 2.0,
            "level_to_charge" => 2.0,
        )
        if h2_stor_type == SimpleHydrogenStorage
            node_data["input"] = Dict("H₂" => 1, "Power" => 0.01)
            node_data["output"] = Dict("H₂" => 1)
        else
            node_data["resource_electricity"] = "Power"
            node_data["pressure_minimum"] = 30.0
            node_data["pressure_charge"] = 30.0
            node_data["pressure_maximum"] = 150.0
        end
        args = ("storage", node_data, case_data, BaseStoryline(), modeltype)
        n = EMInp.create_single_node(EMInp.NODE_MAP[node_data["type"]], args...)
        @test typeof(n) == typeof(n_ref)
        @test all(getproperty(n, field) == getproperty(n_ref, field) for field ∈ fnames)
    end

    @testset "Writing - $(nameof(h2_stor_type))" for h2_stor_type ∈ h2_stor_types
        # Write the input files of the case and read them again
        case, modeltype = h2_stor_case(; h2_stor_type)
        𝒯 = get_time_struct(case)
        dir = mktempdir()
        casename = "case_h2_stor"
        create_input_files(case, modeltype, dir; casename, profile_threshold = 3)
        case_inp, _ = setup_case(dir, OperationalModel, 𝒯, BaseCase(casename))
        n = only(filter(n -> isa(n, h2_stor_type), get_nodes(case_inp)))
        n_ref = get_nodes(case)[3]

        # Test that the node is read with the storage behavior and the values of the case
        # - EMInp.add_additional_fields!(map::OrderedDict{String,Any}, ::SimpleHydrogenStorage)
        # - EMInp.input_map(node::HydrogenStorage)
        @test typeof(n) == typeof(n_ref)
        @test charge(n) == charge(n_ref)
        @test level(n) == level(n_ref)
        @test storage_resource(n) == storage_resource(n_ref)
        @test issetequal(inputs(n), inputs(n_ref))
        @test all(inputs(n, p) == inputs(n_ref, p) for p ∈ inputs(n_ref))
        @test issetequal(outputs(n), outputs(n_ref))
        @test all(outputs(n, p) == outputs(n_ref, p) for p ∈ outputs(n_ref))
        @test isempty(node_data(n))
        @test EMH.discharge_charge(n) == EMH.discharge_charge(n_ref)
        @test EMH.level_charge(n) == EMH.level_charge(n_ref)
        if h2_stor_type == HydrogenStorage
            @test EMH.electricity_resource(n) == EMH.electricity_resource(n_ref)
            @test EMH.p_min(n) == EMH.p_min(n_ref)
            @test EMH.p_charge(n) == EMH.p_charge(n_ref)
            @test EMH.p_max(n) == EMH.p_max(n_ref)
        end
    end
end
