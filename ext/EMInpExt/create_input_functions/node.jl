function EMInp.add_additional_fields!(
    map::OrderedDict{String,Any},
    ::EMH.AbstractElectrolyzer,
)
    map["load_limits_type"] = x -> nameof(typeof(x.load_limits))
    map["minimum_load"] = EMH.min_load
    map["maximum_load"] = EMH.max_load
    map["stack_replacement_cost"] = EMH.stack_replacement_cost
    map["degradation_rate"] = EMH.degradation_rate
    map["stack_lifetime"] = EMH.stack_lifetime
end
function EMInp.add_additional_fields!(
    map::OrderedDict{String,Any},
    node::EMH.AbstractReformer,
)
    map["load_limits_type"] = x -> nameof(typeof(x.load_limits))
    map["minimum_load"] = EMH.min_load
    map["maximum_load"] = EMH.max_load
    map["commit_startup_OPEX"] = EMH.opex_startup
    map["commit_startup_time"] = EMH.time_startup
    map["commit_shutdown_OPEX"] = EMH.opex_shutdown
    map["commit_shutdown_time"] = EMH.time_shutdown
    map["commit_offline_OPEX"] = EMH.opex_off
    map["commit_offline_time"] = EMH.time_off
    map["ramp_parameter_type"] = x -> nameof(typeof(EMH.ramp_limit(x)))
    EMInp.add_additional_fields!(map, EMH.ramp_limit(node))
end
function EMInp.add_additional_fields!(map::OrderedDict{String,Any}, ::RampDown)
    map["ramp_limit_down"] = EMH.ramp_down
end
function EMInp.add_additional_fields!(map::OrderedDict{String,Any}, ::RampUp)
    map["ramp_limit_up"] = EMH.ramp_up
end
function EMInp.add_additional_fields!(map::OrderedDict{String,Any}, ::RampBi)
    map["ramp_limit_down"] = EMH.ramp_down
    map["ramp_limit_up"] = EMH.ramp_up
end
function EMInp.add_additional_fields!(map::OrderedDict{String,Any}, ::SimpleHydrogenStorage)
    map["level_to_charge"] = EMH.level_charge
    map["discharge_to_charge"] = EMH.discharge_charge
end

function EMInp.input_map(node::HydrogenStorage)
    map = OrderedDict{String,Any}(
        "type" => x -> nameof(typeof(x)),
        "storage_behavior" =>
            x -> nameof(Base.unwrap_unionall(typeof(x)).parameters[1]),
    )
    if has_charge(node)
        map["charge_parameters_type"] = x -> nameof(typeof(charge(x)))
        if EMB.has_charge_cap(node)
            map["charge_capacity"] = x -> capacity(charge(x))
        end
        if EMB.has_charge_OPEX_var(node)
            map["charge_OPEX_variable"] = x -> opex_var(charge(x))
        end
        if EMB.has_charge_OPEX_fixed(node)
            map["charge_OPEX_fixed"] = x -> opex_fixed(charge(x))
        end
    end
    if has_discharge(node)
        map["discharge_parameters_type"] = x -> nameof(typeof(discharge(x)))
        if EMB.has_discharge_cap(node)
            map["discharge_capacity"] = x -> capacity(discharge(x))
        end
        if EMB.has_discharge_OPEX_var(node)
            map["discharge_OPEX_variable"] = x -> opex_var(discharge(x))
        end
        if EMB.has_discharge_OPEX_fixed(node)
            map["discharge_OPEX_fixed"] = x -> opex_fixed(discharge(x))
        end
    end
    map["level_parameters_type"] = x -> nameof(typeof(level(x)))
    map["level_capacity"] = x -> capacity(level(x))
    if EMB.has_level_OPEX_var(node)
        map["level_OPEX_variable"] = x -> opex_var(level(x))
    end
    if EMB.has_level_OPEX_fixed(node)
        map["level_OPEX_fixed"] = x -> opex_fixed(level(x))
    end
    map["resource_stored"] = storage_resource

    map["level_to_charge"] = EMH.level_charge
    map["discharge_to_charge"] = EMH.discharge_charge
    map["resource_electricity"] = EMH.electricity_resource
    map["pressure_minimum"] = EMH.p_min
    map["pressure_charge"] = EMH.p_charge
    map["pressure_maximum"] = EMH.p_max

    return map
end
