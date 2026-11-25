# Set the global to true to suppress the error message
EMB.TEST_ENV = true

# Resources used in the checks
NG = ResourceCarrier("NG", 0.2)
Power = ResourceCarrier("Power", 0.0)
H2 = ResourceCarrier("Hydrogen", 0.0)
CO2 = ResourceEmit("CO2", 1.0)

# Function for setting up the system for testing a `Reformer` node
function check_ref(;
    cap = FixedProfile(-25),  # Installed capacity [MW]
    opex_var = FixedProfile(5),    # Variable Opex
    opex_fixed = FixedProfile(100),  # Fixed Opex
    input = Dict(NG => 1.36),   # Input: Ratio of Input flows to characteristic throughput
    output = Dict(H2 => 1.0),   # Ouput: Ratio of Output flow to characteristic throughput
    load_limits = LoadLimits(0, 1),   # Minimum and maximum load
    startup = CommitParameters(FixedProfile(1), FixedProfile(1)),
    shutdown = CommitParameters(FixedProfile(1), FixedProfile(1)),
    offline = CommitParameters(FixedProfile(1), FixedProfile(1)),
    rate_limit = RampNone(),    # Rate of change parameter
)

    # Used source, reformer, and sink
    source = RefSource(
        "source",
        FixedProfile(4),
        FixedProfile(10),
        FixedProfile(0),
        Dict(NG => 1),
    )

    reformer = Reformer(
        "Reformer",
        cap,
        opex_var,
        opex_fixed,
        input,
        output,
        ExtensionData[],
        load_limits,
        startup,
        shutdown,
        offline,
        rate_limit,
    )

    sink = RefSink(
        "sink",
        FixedProfile(3),
        Dict(:surplus => FixedProfile(4), :deficit => FixedProfile(100)),
        Dict(H2 => 1),
    )

    resources = [NG, H2, CO2]
    ops = SimpleTimes(1, 2)
    T = TwoLevel(1, 2, ops; op_per_strat=10)

    nodes = [source, reformer, sink]
    links = [
        Direct(12, source, reformer)
        Direct(23, reformer, sink)
        ]

    model = OperationalModel(
        Dict(CO2 => FixedProfile(1e5)),
        Dict(CO2 => FixedProfile(0)),
        CO2,
    )
    case = Case(T, resources, [nodes, links], [[get_nodes, get_links]])
    return create_model(case, model), case, model
end

# Test that the fields of an `AbstractReformer` are correctly checked
# - EMB.check_node(n::AbstractReformer, 𝒯, modeltype::EnergyModel, check_timeprofiles::Bool)
@testset "Test checks - AbstractReformer" begin

    # Test that a wrong capacity is caught by the checks
    @test_throws AssertionError check_ref(; cap=FixedProfile(-25))

    # Test that a wrong fixed OPEX is caught by the checks
    @test_throws AssertionError check_ref(; opex_fixed=FixedProfile(-100))

    # Test that a wrong input dictionary is caught by the checks
    @test_throws AssertionError check_ref(; input=Dict(NG => -1))

    # Test that a wrong output dictionary is caught by the checks
    @test_throws AssertionError check_ref(; output=Dict(H2 => -1.0))

    # Test that a wrong minimum load is caught by the checks
    @test_throws AssertionError check_ref(; load_limits=LoadLimits(-0.5, 1.0))

    # Test that a wrong maximum load is caught by the checks
    @test_throws AssertionError check_ref(; load_limits=LoadLimits(1.5, 1.0))

    # Test that a wrong unit commitment times are caught by the checks
    commit_param = CommitParameters(FixedProfile(-1), FixedProfile(1))
    @test_throws AssertionError check_ref(; startup=commit_param)
    @test_throws AssertionError check_ref(; shutdown=commit_param)
    @test_throws AssertionError check_ref(; offline=commit_param)

    # Test that a wrong profiles for minimum time of unit commitment are caught by the checks
    # - check_commitment_profile()
    startup = CommitParameters(FixedProfile(1), OperationalProfile([10]))
    @test_throws AssertionError check_ref(; startup)
    startup = CommitParameters(FixedProfile(1), StrategicProfile([OperationalProfile([10])]))
    @test_throws AssertionError check_ref(; startup)
    startup = CommitParameters(FixedProfile(1), FixedProfile(-5))
    @test_throws AssertionError check_ref(; startup)
    startup = CommitParameters(FixedProfile(1), StrategicProfile([-5]))
    @test_throws AssertionError check_ref(; startup)
    startup = CommitParameters(FixedProfile(1), StrategicProfile([10, 10]))
    @test_throws AssertionError check_ref(; startup)

    # Test that a wrong rate of change value is caught by the checks
    @test_throws AssertionError check_ref(; rate_limit=RampBi(FixedProfile(-1)))
    @test_throws AssertionError check_ref(; rate_limit=RampBi(FixedProfile(1.5)))
end

# Set the global again to false
EMB.TEST_ENV = false
