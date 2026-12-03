"""
    lin_ref_model(lb::TimeProfile, prof::TimeProfile; n_idx = 1)

Create and optimize a model in which the product of the binary variable `bin` and the
continuous variable `cont` with the bounds `lb` and 10 is reformulated through
`linear_reformulation` with one or two indices (`n_idx`). The product must be at least
`prof`. The objective minimizes the sum of the product, `bin`, and `cont`, so that `bin` is
1 if `prof` requires a positive product or if a negative product lowers the objective.
"""
function lin_ref_model(lb::TimeProfile, prof::TimeProfile; n_idx = 1)
    𝒯 = SimpleTimes(5, 1)
    ub = FixedProfile(10)

    m = JuMP.Model(OPTIMIZER)
    @variable(m, lb[t] ≤ cont[t ∈ 𝒯] ≤ ub[t])
    if n_idx == 1
        @variable(m, bin[𝒯], Bin)
        mult = EMH.linear_reformulation(m, 𝒯, bin, cont, lb, ub)
        @constraint(m, [t ∈ 𝒯], mult[t] ≥ prof[t])
        @objective(m, Min, sum(mult[t] + bin[t] + cont[t] for t ∈ 𝒯))
    else
        @variable(m, bin[𝒯, 𝒯], Bin)
        mult = EMH.linear_reformulation(m, 𝒯, 𝒯, bin, cont, lb, ub)
        @constraint(m, [t_a ∈ 𝒯, t_b ∈ 𝒯], mult[t_a, t_b] ≥ prof[t_b])
        @objective(m, Min,
            sum(sum(mult[t_a, t_b] + bin[t_a, t_b] for t_a ∈ 𝒯) + cont[t_b] for t_b ∈ 𝒯)
        )
    end
    optimize!(m)

    return m, mult, 𝒯
end

# Test that the linear reformulation of the product of a binary and a continuous variable is
# exact for lower bounds of zero, above zero, and below zero
@testset "Linear reformulation" begin
    # Declare the cases with the lower bound, the minimum product, and the expected values
    # of the continuous variable; the binary variable is 0 in period 1, as no product is
    # required, and 1 otherwise
    # Lower bound 0: the continuous variable is the minimum product
    # Lower bound 4: the continuous variable is at least 4, also in the periods 1 and 4
    # Lower bound -4: the continuous variable is -4 in the periods 1 and 4, in period 4 with
    #                 the binary variable 1, as the product -4 lowers the objective
    exp_bin = OperationalProfile([0, 1, 1, 1, 1])
    lin_ref_cases = [
        (
            "Lower bound 0",
            FixedProfile(0),
            OperationalProfile([0, 5, 10, 2, 4]),
            OperationalProfile([0, 5, 10, 2, 4]),
        ),
        (
            "Lower bound 4",
            FixedProfile(4),
            OperationalProfile([0, 5, 10, 2, 4]),
            OperationalProfile([4, 5, 10, 4, 4]),
        ),
        (
            "Lower bound -4",
            FixedProfile(-4),
            OperationalProfile([0, 5, 10, -8, 4]),
            OperationalProfile([-4, 5, 10, -4, 4]),
        ),
    ]

    @testset "One index - $case_name" for (case_name, lb, prof, exp_cont) ∈ lin_ref_cases
        # Create and optimize the model
        m, mult, 𝒯 = lin_ref_model(lb, prof)
        @test termination_status(m) == MOI.OPTIMAL

        # Test the binary and the continuous variable
        # - EMH.linear_reformulation(m, 𝒯::TimeStructure, var_binary, var_continuous, lb::TimeProfile, ub::TimeProfile)
        @test all(isapprox(value(m[:bin][t]), exp_bin[t]; atol = TEST_ATOL) for t ∈ 𝒯)
        @test all(isapprox(value(m[:cont][t]), exp_cont[t]; atol = TEST_ATOL) for t ∈ 𝒯)

        # Test that the auxiliary variable is the product
        # - EMH.linear_reformulation(m, 𝒯::TimeStructure, var_binary, var_continuous, lb::TimeProfile, ub::TimeProfile)
        @test all(
            isapprox(value(mult[t]), exp_bin[t] * exp_cont[t]; atol = TEST_ATOL)
        for t ∈ 𝒯)
    end

    @testset "Two indices - $case_name" for (case_name, lb, prof, exp_cont) ∈ lin_ref_cases
        # Create and optimize the model
        m, mult, 𝒯 = lin_ref_model(lb, prof; n_idx = 2)
        @test termination_status(m) == MOI.OPTIMAL

        # Test the binary and the continuous variable, the binary variable independent of
        # the first index
        # - EMH.linear_reformulation(m, 𝒯ᵃ::T, 𝒯ᵇ::T, var_binary, var_continuous, lb::TimeProfile, ub::TimeProfile) where {T}
        @test all(
            isapprox(value(m[:bin][t_a, t_b]), exp_bin[t_b]; atol = TEST_ATOL)
        for t_a ∈ 𝒯, t_b ∈ 𝒯)
        @test all(isapprox(value(m[:cont][t]), exp_cont[t]; atol = TEST_ATOL) for t ∈ 𝒯)

        # Test that the auxiliary variable is the product
        # - EMH.linear_reformulation(m, 𝒯ᵃ::T, 𝒯ᵇ::T, var_binary, var_continuous, lb::TimeProfile, ub::TimeProfile) where {T}
        @test all(
            isapprox(value(mult[t_a, t_b]), exp_bin[t_b] * exp_cont[t_b]; atol = TEST_ATOL)
        for t_a ∈ 𝒯, t_b ∈ 𝒯)
    end
end
