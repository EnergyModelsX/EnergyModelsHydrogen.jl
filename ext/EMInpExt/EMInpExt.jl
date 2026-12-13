module EMInpExt

using EnergyModelsBase
using EnergyModelsHydrogen
using EnergyModelsInputs
using EnergyModelsInputs: AbstractCaseData, map_type, NODE_MAP, STORAGEBEHAVIOR_MAP
using EnergyModelsInputs.OrderedCollections: OrderedDict
using TimeStruct

const EMB = EnergyModelsBase
const EMH = EnergyModelsHydrogen
const EMInp = EnergyModelsInputs

include(joinpath("add_functions", "node.jl"))
include(joinpath("create_input_functions", "node.jl"))

const LOAD_MAP = Dict{String,Any}()
const RAMP_MAP = Dict{String,Any}()

function __init__()
    NODE_MAP["SimpleElectrolyzer"] = SimpleElectrolyzer
    NODE_MAP["Electrolyzer"] = Electrolyzer
    NODE_MAP["SimpleHydrogenStorage"] = SimpleHydrogenStorage
    NODE_MAP["HydrogenStorage"] = HydrogenStorage
    NODE_MAP["Reformer"] = Reformer

    LOAD_MAP["LoadLimits"] = LoadLimits

    RAMP_MAP["RampBi"] = RampBi
    RAMP_MAP["RampUp"] = RampUp
    RAMP_MAP["RampDown"] = RampDown
    RAMP_MAP["RampNone"] = RampNone
end

end
