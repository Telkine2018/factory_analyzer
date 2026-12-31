local tools = require("scripts.tools")
local commons = require("scripts.commons")

local Production = {}

local production_update_rate = 120

local use_temperature = false

---@param entity LuaEntity?
---@return string?
local function get_burner_fuel_name(entity)
    if not (entity and entity.valid) or entity.type == "entity-ghost" then return nil end
    local burner = entity.burner
    if not burner then return nil end
    local currently_burning = burner.currently_burning
    if currently_burning and currently_burning.name then
        return currently_burning.name.name
    end
    local inv = burner.inventory
    if inv and inv.valid then
        for i = 1, #inv do
            local stack = inv[i]
            if stack.valid_for_read then
                return stack.name
            end
        end
    end
    return nil
end

---@param proto LuaEntityPrototype
---@param entity LuaEntity?
---@return string?
local function get_energy_key(proto, entity)
    if proto.fluid_energy_source_prototype then
        local fluid_source = proto.fluid_energy_source_prototype
        local filter = fluid_source and fluid_source.fluid_box and fluid_source.fluid_box.filter
        if filter then
            return "fluid/" .. filter.name
        end
        return "fluid"
    elseif proto.burner_prototype then
        local fuel_name = get_burner_fuel_name(entity)
        if fuel_name then
            return "item/" .. fuel_name
        end
        local burner_proto = proto.burner_prototype
        local categories = {}
        if burner_proto and burner_proto.fuel_categories then
            for category, _ in pairs(burner_proto.fuel_categories) do
                table.insert(categories, category)
            end
        end
        if #categories > 0 then
            table.sort(categories)
            return "burner/" .. table.concat(categories, ",")
        end
        return "burner"
    elseif proto.electric_energy_source_prototype then
        return "electric"
    elseif proto.heat_energy_source_prototype then
        return "heat"
    elseif proto.void_energy_source_prototype then
        return "void"
    end
    return nil
end

Production.get_energy_key = get_energy_key

local turret_types = {
    ["ammo-turret"] = true,
    ["electric-turret"] = true,
    ["fluid-turret"] = true,
    ["artillery-turret"] = true,
    ["turret"] = true
}

---@param entity LuaEntity
---@param machine Machine?
---@return string?
---@return number active_energy
---@return number drain_energy
local function get_machine_energy(entity, machine)
    local proto, quality, etype = tools.get_effective_entity_info(entity)
    if etype == "boiler" and proto.heat_energy_source_prototype then
        return nil, 0, 0
    end
    local energy_key = get_energy_key(proto, entity)
    if not energy_key then return nil, 0, 0 end
    local active_energy
    if turret_types[etype] then
        active_energy = (machine and machine.turret_active_energy) or 0
    else
        local energy_usage = proto.get_max_energy_usage(quality)
        local caps = tools.entity_capabilities[etype]
        local eff = (caps and caps.consumption_bonus) and tools.get_effective_effects(entity) or nil
        local cons = eff and eff.consumption or 0
        local consumption = math.max(-0.8, cons or 0)
        active_energy = energy_usage * (1 + consumption) * 60
    end
    local drain_energy = 0
    if energy_key == "electric" and proto.electric_energy_source_prototype then
        drain_energy = (proto.electric_energy_source_prototype.drain or 0) * 60
    end
    return energy_key, active_energy, drain_energy
end

Production.get_machine_energy = get_machine_energy

---@param factory Factory
local function compute_energy_map(factory)
    local energy_map = {}
    for _, machine in pairs(factory.machines) do
        local entity = machine.entity
        if entity.valid and machine.recipe_name then
            local energy_key, active_energy, drain_energy = get_machine_energy(entity, machine)
            if energy_key and (active_energy > 0 or drain_energy > 0) then
                local energy = active_energy * (machine.usage or 1) + drain_energy
                energy_map[energy_key] = (energy_map[energy_key] or 0) + energy
            end
        end
    end
    factory.energy_map = energy_map
end

---@param entity LuaEntity
---@return string?
local function get_fluid_fuel_name(entity)
    local proto, _, etype, _, is_ghost = tools.get_effective_entity_info(entity)
    local fluid_source = proto.fluid_energy_source_prototype
    if not fluid_source then return nil end
    local filter = fluid_source.fluid_box and fluid_source.fluid_box.filter
    if filter then
        return filter.name
    end
    if is_ghost then return nil end
    local caps = tools.entity_capabilities[etype]
    local fluidbox = (caps and caps.fluidbox) and tools.get_fluidbox(entity) or nil
    if fluidbox and #fluidbox > 0 then
        for i = 1, #fluidbox do
            local fluid = fluidbox[i]
            if fluid then
                local fluid_proto = prototypes.fluid[fluid.name]
                if fluid_proto and fluid_proto.fuel_value and fluid_proto.fuel_value > 0 then
                    return fluid.name
                end
            end
        end
    elseif caps and (caps.fluids_count or caps.fluidbox) then
        local ok, count = pcall(function() return entity.fluids_count end)
        if ok and count and count > 0 then
            for i = 1, count do
                local fluid = entity.get_fluid(i)
                if fluid then
                    local fluid_proto = prototypes.fluid[fluid.name]
                    if fluid_proto and fluid_proto.fuel_value and fluid_proto.fuel_value > 0 then
                        return fluid.name
                    end
                end
            end
        end
    end
    return nil
end

---@param entity LuaEntity
---@param machine Machine?
---@return string? pollutant_name
---@return number active_pollution
---@return number passive_pollution
local function get_machine_pollution(entity, machine)
    local surface = entity.surface
    local pollutant_type = surface and surface.pollutant_type
    if not pollutant_type then return nil, 0, 0 end
    local pollutant_name = pollutant_type.name

    local proto, _, etype = tools.get_effective_entity_info(entity)
    if etype == "boiler" and proto.heat_energy_source_prototype then
        return nil, 0, 0
    end

    local passive_pollution = 0
    if proto.emissions_per_second and proto.emissions_per_second[pollutant_name] then
        passive_pollution = proto.emissions_per_second[pollutant_name]
    end

    local energy_source = proto.electric_energy_source_prototype
        or proto.burner_prototype
        or proto.fluid_energy_source_prototype
        or proto.heat_energy_source_prototype
        or proto.void_energy_source_prototype

    local active_pollution = 0
    if energy_source and energy_source.emissions_per_joule then
        local base_per_joule = energy_source.emissions_per_joule[pollutant_name]
        if base_per_joule and base_per_joule ~= 0 then
            local _, active_energy = get_machine_energy(entity, machine)
            if active_energy > 0 then
                local caps = tools.entity_capabilities[etype]
                local eff = (caps and caps.effects) and tools.get_effective_effects(entity) or nil
                local pol = eff and eff.pollution or 0
                local pollution_mult = 1 + math.max(-0.8, pol or 0)

                local recipe_mult = 1
                if machine and machine.recipe_name and
                    (etype == "assembling-machine" or etype == "furnace" or etype == "rocket-silo") then
                    local recipe_proto = prototypes.recipe[machine.recipe_name]
                    if recipe_proto and recipe_proto.emissions_multiplier then
                        recipe_mult = recipe_proto.emissions_multiplier
                    end
                end

                local fuel_mult = 1
                if proto.burner_prototype then
                    local fuel_name = get_burner_fuel_name(entity)
                    local item_proto = fuel_name and prototypes.item[fuel_name]
                    if item_proto and item_proto.fuel_emissions_multiplier then
                        fuel_mult = item_proto.fuel_emissions_multiplier
                    end
                elseif proto.fluid_energy_source_prototype and proto.fluid_energy_source_prototype.burns_fluid then
                    local fluid_name = get_fluid_fuel_name(entity)
                    local fluid_proto = fluid_name and prototypes.fluid[fluid_name]
                    if fluid_proto and fluid_proto.emissions_multiplier then
                        fuel_mult = fluid_proto.emissions_multiplier
                    end
                end

                active_pollution = base_per_joule * active_energy * pollution_mult * recipe_mult * fuel_mult
            end
        end
    end

    if active_pollution == 0 and passive_pollution == 0 then
        return nil, 0, 0
    end
    return pollutant_name, active_pollution, passive_pollution
end

---@param factory Factory
local function compute_pollution_map(factory)
    local pollution_map = {}
    for _, machine in pairs(factory.machines) do
        local entity = machine.entity
        if entity.valid and machine.recipe_name then
            local pollutant_name, active_pollution, passive_pollution = get_machine_pollution(entity, machine)
            if pollutant_name then
                local pollution = active_pollution * (machine.usage or 1) + passive_pollution
                if pollution ~= 0 then
                    pollution_map[pollutant_name] = (pollution_map[pollutant_name] or 0) + pollution
                end
            end
        end
    end
    factory.pollution_map = pollution_map
end

---@param factory Factory
---@param entity LuaEntity
---@return Machine
function Production.add_machine(factory, entity)
    local _, quality, etype, ename = tools.get_effective_entity_info(entity)
    local machine = {
        entity = entity,
        type = etype,
        name = ename,
        quality_name = quality and quality.name or "normal",
        id = entity.unit_number,
        products = {},
        productivity = 1,
        reqenergy = 0,
        ingredients = {},
        recipe_name = '',
        craft_per_s = 0
    }
    factory.machine_map[entity.unit_number] = machine
    factory.structure_change = true
    return machine
end

local transport_drone_prefix = "transport-drones"

local black_list_subgroups = { ["transport-drones"] = true }
local black_list_machines = { ["kr-flare-stack"] = true }

---@param entity LuaEntity
---@return LuaRecipe?
---@return (LuaQualityPrototype|string)?
local function get_recipe(entity)
    local recipe, quality = entity.get_recipe()
    if not recipe and entity.type == "furnace" then
        local precipe = entity.previous_recipe
        if precipe then
            recipe = precipe.name
            quality = precipe.quality
        end
    end
    return recipe, quality
end

Production.get_recipe = get_recipe

---@param base_quality_name string?
---@param quality_effect number?
---@param force LuaForce?
---@return { quality: string, probability: number }[]
local function get_quality_distribution(base_quality_name, quality_effect, force)
    local base_name = base_quality_name or "normal"
    local p = math.min(1, math.max(0, quality_effect or 0))
    local qproto = prototypes.quality[base_name]
    if p <= 0 or not qproto or not qproto.next or (force and not force.is_quality_unlocked(qproto.next)) then
        return { { quality = base_name, probability = 1 } }
    end

    local p_upgrade = math.min(1, p * (qproto.next_probability or 1))
    local dist = {}
    if 1 - p_upgrade > 0 then
        table.insert(dist, { quality = base_name, probability = 1 - p_upgrade })
    end
    local remaining = p_upgrade
    local curr = qproto.next
    while curr do
        local next_q = curr.next
        if next_q and (not force or force.is_quality_unlocked(next_q)) then
            local chain_p = curr.chain_probability
            if chain_p == nil then
                chain_p = math.min(1, math.max(0, (curr.next_probability or 1) * 0.1))
            end
            local next_p = remaining * chain_p
            local prob = remaining - next_p
            if prob > 0 then
                table.insert(dist, { quality = curr.name, probability = prob })
            end
            remaining = next_p
            curr = next_q
        else
            if remaining > 0 then
                table.insert(dist, { quality = curr.name, probability = remaining })
            end
            break
        end
    end
    return dist
end

---@param recipe_name string
---@param recipe_quality string?
---@param quality_bonus number?
---@return string
local function make_solver_key(recipe_name, recipe_quality, quality_bonus)
    local key = recipe_name
    if recipe_quality and recipe_quality ~= "normal" then
        key = key .. "@" .. recipe_quality
    end
    if quality_bonus and quality_bonus > 0 then
        key = key .. "@q" .. string.format("%.4g", quality_bonus)
    end
    return key
end

local plant_to_seed_cache = nil

---@param plant_name string
---@return string?
local function get_seed_for_plant(plant_name)
    if not plant_to_seed_cache then
        plant_to_seed_cache = {}
        for name, item_proto in pairs(prototypes.item) do
            if item_proto.plant_result then
                plant_to_seed_cache[item_proto.plant_result.name] = name
            end
        end
    end
    return plant_to_seed_cache[plant_name]
end

---@param entity LuaEntity
---@param fb_index integer
---@param fb_proto LuaFluidBoxPrototype?
---@return string? fluid_name
---@return number? temperature
local function get_fluid_from_box(entity, fb_index, fb_proto)
    if entity.type ~= "entity-ghost" then
        local _, _, etype = tools.get_effective_entity_info(entity)
        local caps = tools.entity_capabilities[etype]
        local fluidbox = (caps and caps.fluidbox) and tools.get_fluidbox(entity) or nil
        if fluidbox and fb_index <= #fluidbox then
            local fluid = fluidbox[fb_index]
            if fluid then
                return fluid.name, fluid.temperature
            end
            local filter = fluidbox.get_filter(fb_index)
            if filter and filter.name then
                return filter.name, nil
            end
        elseif caps and (caps.fluids_count or caps.fluidbox) then
            local ok, count = pcall(function() return entity.fluids_count end)
            if ok and count and fb_index <= count then
                local fluid = entity.get_fluid(fb_index)
                if fluid then
                    return fluid.name, fluid.temperature
                end
            end
        end
    end
    if fb_proto and fb_proto.filter then
        return fb_proto.filter.name, nil
    end
    return nil, nil
end

---@param entity LuaEntity
---@return string?
local function get_burner_fuel_name(entity)
    if entity.type == "entity-ghost" then return nil end
    local proto = tools.get_effective_entity_info(entity)
    if not proto.burner_prototype then return nil end
    local burner = entity.burner
    if not burner then return nil end
    if burner.currently_burning and burner.currently_burning.name then
        return burner.currently_burning.name.name
    end
    local inv = burner.inventory
    if inv and inv.valid then
        for i = 1, #inv do
            local stack = inv[i]
            if stack.valid_for_read then
                return stack.name
            end
        end
    end
    local burnt_inv = burner.burnt_result_inventory
    if burnt_inv and burnt_inv.valid then
        for i = 1, #burnt_inv do
            local stack = burnt_inv[i]
            if stack.valid_for_read then
                for name, item_proto in pairs(prototypes.item) do
                    if item_proto.burnt_result and item_proto.burnt_result.name == stack.name then
                        return name
                    end
                end
            end
        end
    end
    return nil
end

---@param machine Machine
---@param ingredient_map table<string, number>
---@param product_map table<string, number>
---@param ingredients ProductInfo[]
---@param products ProductInfo[]
local function set_fixed_io(machine, ingredient_map, product_map, ingredients, products)
    machine.theorical_craft_s = 1
    machine.produced_craft_s = 1
    machine.productivity = 1
    machine.ingredients = {}
    machine.ingredients_info = {}
    machine.products = {}
    machine.product_infos = {}

    for _, info in ipairs(ingredients) do
        local key = info.type .. "/" .. info.name
        machine.ingredients[key] = (machine.ingredients[key] or 0) + info.amount
        table.insert(machine.ingredients_info, info)
        ingredient_map[key] = (ingredient_map[key] or 0) + info.amount
    end

    for _, info in ipairs(products) do
        local key = info.type .. "/" .. info.name
        machine.products[key] = (machine.products[key] or 0) + info.amount
        table.insert(machine.product_infos, info)
        product_map[key] = (product_map[key] or 0) + info.amount
    end
end

---@param val any
---@return table[]
local function as_list(val)
    if not val then return {} end
    if val.type ~= nil then
        return { val }
    end
    return val
end

local collect_damage_from_trigger

---@param effects any
---@param dmg_map table<string, number>
---@param mult number
---@param visited table<string, boolean>
local function collect_damage_from_effects(effects, dmg_map, mult, visited)
    for _, effect in ipairs(as_list(effects)) do
        local eff_mult = mult * (effect.repeat_count or 1)
        if effect.type == "damage" and effect.damage then
            local dmg_type = effect.damage.type
            local amount = effect.damage.amount or 0
            if dmg_type and amount > 0 then
                dmg_map[dmg_type] = (dmg_map[dmg_type] or 0) + amount * eff_mult
            end
        elseif (effect.type == "nested-result" or effect.type == nil) and effect.action then
            collect_damage_from_trigger(effect.action, dmg_map, eff_mult, visited)
        end
    end
end

---@param trigger any
---@param dmg_map table<string, number>
---@param mult number
---@param visited table<string, boolean>
collect_damage_from_trigger = function(trigger, dmg_map, mult, visited)
    for _, trigger_item in ipairs(as_list(trigger)) do
        local item_mult = mult * (trigger_item.repeat_count or 1)
        for _, delivery in ipairs(as_list(trigger_item.action_delivery)) do
            if delivery.target_effects then
                collect_damage_from_effects(delivery.target_effects, dmg_map, item_mult, visited)
            end
            local d_type = delivery.type
            if (d_type == "projectile" or d_type == "artillery") and delivery.projectile then
                local proj_proto = prototypes.entity[delivery.projectile]
                if proj_proto and not visited[proj_proto.name] then
                    visited[proj_proto.name] = true
                    if proj_proto.attack_result then
                        collect_damage_from_trigger(proj_proto.attack_result, dmg_map, item_mult, visited)
                    end
                    if proj_proto.final_attack_result then
                        collect_damage_from_trigger(proj_proto.final_attack_result, dmg_map, item_mult, visited)
                    end
                end
            elseif d_type == "beam" and delivery.beam then
                local beam_proto = prototypes.entity[delivery.beam]
                if beam_proto and not visited[beam_proto.name] then
                    visited[beam_proto.name] = true
                    local beam_ticks = 1
                    if delivery.duration and delivery.duration > 0 then
                        local di = beam_proto.damage_interval
                        if di and di > 0 then
                            beam_ticks = math.max(1, math.floor(delivery.duration / di))
                        end
                    end
                    if beam_proto.attack_result then
                        collect_damage_from_trigger(beam_proto.attack_result, dmg_map, item_mult * beam_ticks, visited)
                    end
                end
            elseif d_type == "stream" and delivery.stream then
                local stream_proto = prototypes.entity[delivery.stream]
                if stream_proto and not visited[stream_proto.name] then
                    visited[stream_proto.name] = true
                    if stream_proto.attack_result then
                        collect_damage_from_trigger(stream_proto.attack_result, dmg_map, item_mult, visited)
                    end
                end
            elseif d_type == "chain" and delivery.chain then
                local chain_proto = prototypes.entity[delivery.chain]
                if chain_proto and not visited[chain_proto.name] then
                    visited[chain_proto.name] = true
                    if chain_proto.attack_result then
                        collect_damage_from_trigger(chain_proto.attack_result, dmg_map, item_mult, visited)
                    end
                end
            end
        end
    end
end

---@param entity LuaEntity
---@return ProductInfo[]? ing_list
---@return ProductInfo[]? prod_list
---@return string? recipe_name
---@return number active_energy
---@return number total_dps
local function get_turret_io(entity)
    local proto, _, etype, _, is_ghost = tools.get_effective_entity_info(entity)
    local attack_params = proto.attack_parameters
    if not attack_params and proto.indexed_guns and #proto.indexed_guns > 0 then
        attack_params = proto.indexed_guns[1].attack_parameters
    end
    if not attack_params or not attack_params.cooldown or attack_params.cooldown <= 0 then
        return nil, nil, nil, 0, 0
    end

    local ammo_type
    local ammo_item
    local magazine_size = 1
    local fluid_name
    local fluid_damage_mod = 1
    local recipe_name

    if etype == "ammo-turret" or etype == "artillery-turret" then
        if not is_ghost then
            local inv_id = (etype == "artillery-turret")
                and defines.inventory.artillery_turret_ammo
                or defines.inventory.turret_ammo
            local inv = entity.get_inventory(inv_id)
            if inv and inv.valid then
                for idx = 1, #inv do
                    local stack = inv[idx]
                    if stack.valid_for_read then
                        ammo_item = prototypes.item[stack.name]
                        break
                    end
                end
            end
        end
        if not ammo_item then
            return nil, nil, nil, 0, 0
        end
        ammo_type = ammo_item.get_ammo_type("turret") or ammo_item.get_ammo_type()
        magazine_size = (ammo_item.magazine_size and ammo_item.magazine_size > 0) and ammo_item.magazine_size or 1
        recipe_name = "item/" .. ammo_item.name
    elseif etype == "fluid-turret" then
        ammo_type = attack_params.ammo_type
        local fb_protos = proto.fluidbox_prototypes
        fluid_name = get_fluid_from_box(entity, 1, fb_protos and fb_protos[1])
        if not fluid_name and attack_params.fluids and #attack_params.fluids == 1 then
            fluid_name = attack_params.fluids[1].type
        end
        if not fluid_name then
            return nil, nil, nil, 0, 0
        end
        if attack_params.fluids then
            for _, f in ipairs(attack_params.fluids) do
                if f.type == fluid_name then
                    fluid_damage_mod = f.damage_modifier or 1
                    break
                end
            end
        end
        recipe_name = "fluid/" .. fluid_name
    else
        ammo_type = attack_params.ammo_type
    end

    if not ammo_type then
        return nil, nil, nil, 0, 0
    end

    local ammo_category = ammo_type.category or (attack_params.ammo_categories and attack_params.ammo_categories[1])
    local force = entity.force
    local gun_speed_bonus = (ammo_category and force) and force.get_gun_speed_modifier(ammo_category) or 0
    local shots_per_s = (60 / attack_params.cooldown) * math.max(0.01, 1 + gun_speed_bonus)

    local ing_list = {}
    if ammo_item then
        table.insert(ing_list, {
            name = ammo_item.name,
            type = "item",
            amount = shots_per_s / magazine_size
        })
    elseif fluid_name and (attack_params.fluid_consumption or 0) > 0 then
        table.insert(ing_list, {
            name = fluid_name,
            type = "fluid",
            amount = shots_per_s * attack_params.fluid_consumption
        })
    end

    local dmg_map = {}
    if ammo_type.action then
        collect_damage_from_trigger(ammo_type.action, dmg_map, 1, {})
    end

    local base_mod = attack_params.damage_modifier or 1
    local ammo_dmg_mod = (ammo_category and force) and force.get_ammo_damage_modifier(ammo_category) or 0
    local caps = tools.entity_capabilities[entity.type]
    local turret_dmg_mod = (caps and caps.turret_attack_modifier and force) and force.get_turret_attack_modifier(entity.name) or 0
    local total_dmg_mult = base_mod * fluid_damage_mod * (1 + ammo_dmg_mod) * (1 + turret_dmg_mod)

    local dmg_names = {}
    for dmg_type, _ in pairs(dmg_map) do
        table.insert(dmg_names, dmg_type)
    end
    table.sort(dmg_names)

    local prod_list = {}
    local total_dps = 0
    for _, dmg_type in ipairs(dmg_names) do
        local dps = dmg_map[dmg_type] * total_dmg_mult * shots_per_s
        if dps > 0 then
            table.insert(prod_list, {
                name = dmg_type,
                type = "damage",
                amount = dps
            })
            total_dps = total_dps + dps
        end
    end

    if not recipe_name and #prod_list > 0 then
        recipe_name = "damage/" .. prod_list[1].name
    end

    local active_energy = (ammo_type.energy_consumption or 0) * shots_per_s
    return ing_list, prod_list, recipe_name, active_energy, total_dps
end

---@param entity LuaEntity
---@param is_average boolean
---@return number power_s
local function get_solar_panel_power_s(entity, is_average)
    local prototype, quality = tools.get_effective_entity_info(entity)
    local surface = entity.surface
    local max_energy_s = (prototype.get_max_energy_production(quality) or 0) * 60
    local solar_prop = prototype.solar_panel_solar_coefficient_property
    local solar_prop_name = (type(solar_prop) == "string" and solar_prop) or (solar_prop and solar_prop.name)
    local is_default_prop = (not solar_prop_name or solar_prop_name == "solar-power")

    local solar_pct = solar_prop and surface.get_property(solar_prop) or 100
    if is_default_prop and surface.platform then
        local platform = surface.platform
        local loc = platform.space_location
        if loc and loc.solar_power_in_space then
            solar_pct = loc.solar_power_in_space
        elseif platform.space_connection and platform.space_connection.from and platform.space_connection.to then
            local p_from = platform.space_connection.from.solar_power_in_space or solar_pct
            local p_to = platform.space_connection.to.solar_power_in_space or solar_pct
            local d = platform.distance or 0
            solar_pct = p_from + (p_to - p_from) * d
        elseif platform.last_visited_space_location and platform.last_visited_space_location.solar_power_in_space then
            solar_pct = platform.last_visited_space_location.solar_power_in_space
        end
    end

    local surface_mult = solar_pct / 100
    if is_default_prop then
        surface_mult = surface_mult * (surface.solar_power_multiplier or 1)
    end

    local day_perf = prototype.solar_panel_performance_at_day or 1
    local night_perf = prototype.solar_panel_performance_at_night or 0

    local perf
    if surface.platform or surface.always_day or surface.ticks_per_day == 0 then
        perf = day_perf
    elseif is_average then
        local dusk = surface.dusk
        local evening = surface.evening
        local morning = surface.morning
        local dawn = surface.dawn
        local day_time = (1 - dawn) + dusk
        local twilight_time = (evening - dusk) + (dawn - morning)
        local night_time = morning - evening
        perf = (day_time + 0.5 * twilight_time) * day_perf + (night_time + 0.5 * twilight_time) * night_perf
    else
        local factor = 1
        local t = surface.daytime
        local dusk, evening, morning, dawn = surface.dusk, surface.evening, surface.morning, surface.dawn
        if t >= evening and t <= morning then
            factor = 0
        elseif t > dusk and t < evening then
            factor = 1 - (t - dusk) / (evening - dusk)
        elseif t > morning and t < dawn then
            factor = (t - morning) / (dawn - morning)
        end
        perf = night_perf + factor * (day_perf - night_perf)
    end

    return max_energy_s * surface_mult * perf
end

---@param entity LuaEntity
---@return number
local function get_reactor_neighbour_bonus(entity)
    local proto, _, etype, ename, is_ghost = tools.get_effective_entity_info(entity)
    local live_bonus = (not is_ghost) and entity.neighbour_bonus or 0
    if live_bonus > 0 then
        return live_bonus
    end
    local proto_bonus = proto.neighbour_bonus or 0
    if proto_bonus <= 0 then
        return 0
    end
    local pos = entity.position
    local w = proto.tile_width
    local h = proto.tile_height
    local box = {
        left_top = { x = pos.x - w / 2, y = pos.y - h / 2 },
        right_bottom = { x = pos.x + w / 2, y = pos.y + h / 2 }
    }
    local search_area = {
        left_top = { x = box.left_top.x - 0.5, y = box.left_top.y - 0.5 },
        right_bottom = { x = box.right_bottom.x + 0.5, y = box.right_bottom.y + 0.5 }
    }
    local neighbours = entity.surface.find_entities_filtered {
        type = etype,
        area = search_area
    }
    local ghost_neighbours = entity.surface.find_entities_filtered {
        ghost_type = etype,
        area = search_area
    }
    local all_neighbours = {}
    for _, n in ipairs(neighbours) do table.insert(all_neighbours, n) end
    for _, n in ipairs(ghost_neighbours) do table.insert(all_neighbours, n) end
    local count = 0
    local eps = 0.1
    for _, other in ipairs(all_neighbours) do
        if other.unit_number ~= entity.unit_number then
            local oproto, _, _, oname = tools.get_effective_entity_info(other)
            if oname == ename then
                local opos = other.position
                local ow = oproto.tile_width
                local oh = oproto.tile_height
                local obox = {
                    left_top = { x = opos.x - ow / 2, y = opos.y - oh / 2 },
                    right_bottom = { x = opos.x + ow / 2, y = opos.y + oh / 2 }
                }
                local touch_x = math.abs(box.right_bottom.x - obox.left_top.x) < eps or
                    math.abs(obox.right_bottom.x - box.left_top.x) < eps
                local overlap_y = math.min(box.right_bottom.y, obox.right_bottom.y) -
                    math.max(box.left_top.y, obox.left_top.y) > eps
                local touch_y = math.abs(box.right_bottom.y - obox.left_top.y) < eps or
                    math.abs(obox.right_bottom.y - box.left_top.y) < eps
                local overlap_x = math.min(box.right_bottom.x, obox.right_bottom.x) -
                    math.max(box.left_top.x, obox.left_top.x) > eps
                if (touch_x and overlap_y) or (touch_y and overlap_x) then
                    count = count + 1
                end
            end
        end
    end
    return count * proto_bonus
end

local offshore_intake_offsets = {
    [defines.direction.north] = { 0, 1 },
    [defines.direction.east] = { -1, 0 },
    [defines.direction.south] = { 0, -1 },
    [defines.direction.west] = { 1, 0 },
}

---@param entity LuaEntity
---@param fb_proto LuaFluidBoxPrototype?
---@return string?
local function get_offshore_pump_fluid(entity, fb_proto)
    local fluid_name = get_fluid_from_box(entity, 1, fb_proto)
    if fluid_name then
        return fluid_name
    end
    local surface = entity.surface
    local pos = entity.position
    local intake = offshore_intake_offsets[entity.direction]
    local candidates = {}
    if intake then
        table.insert(candidates, intake)
    end
    table.insert(candidates, { 0, 0 })
    for _, dir in pairs(offshore_intake_offsets) do
        table.insert(candidates, dir)
    end
    for _, offset in ipairs(candidates) do
        local tile = surface.get_tile(math.floor(pos.x + offset[1]), math.floor(pos.y + offset[2]))
        if tile and tile.valid and tile.prototype and tile.prototype.fluid then
            return tile.prototype.fluid.name
        end
    end
    return nil
end

---@param factory Factory
---@param entities LuaEntity[]?
function Production.load_structure(factory, entities)
    local ingredient_map = {}
    local product_map = {}
    local machine_map = factory.machine_map
    local machines = {}

    factory.unit_coef = factory.unit_coef or 1
    factory.unit_label = factory.unit_label or "/s"

    factory.machines = machines
    factory.machine_map = machine_map

    if entities == nil then
        entities = {}
        ---@type Machine[]
        local to_remove = {}
        for _, m in pairs(machine_map) do
            if m.entity.valid then
                table.insert(entities, m.entity)
            else
                table.insert(to_remove, m)
                factory.structure_change = true
            end
        end
        for _, m in pairs(to_remove) do
            machine_map[m.id] = nil
        end
    end

    local machines_with_temperature = {}
    local ingredients_with_temperature = {}
    local products_with_temperature = {}
    for _, entity in pairs(entities) do
        if entity.valid then
            local proto, quality, etype, ename, is_ghost = tools.get_effective_entity_info(entity)
            if tools.supported_types[etype] and
                not black_list_subgroups[proto.subgroup.name] and
                not black_list_machines[ename] then
                ---@type Machine
                local machine = machine_map[entity.unit_number]
                if not machine then
                    machine = Production.add_machine(factory, entity)
                else
                    local qname = quality and quality.name or "normal"
                    if machine.name ~= ename or machine.type ~= etype or machine.quality_name ~= qname then
                        machine.name = ename
                        machine.type = etype
                        machine.quality_name = qname
                        factory.structure_change = true
                    end
                end
                table.insert(machines, machine)
                machine.usage = 1

                local previous_recipe = machine.recipe_name
                local previous_craft_s = machine.theorical_craft_s
                local previous_prod = machine.productivity
                local previous_quality_bonus = machine.quality_bonus
                machine.recipe_name = nil
                machine.recipe_quality = nil
                machine.quality_bonus = nil
                machine.solver_key = nil
                local eff = tools.get_effective_effects(entity)
                if machine.type == "assembling-machine" or machine.type == "furnace" or machine.type == "rocket-silo" then
                    local recipe, rquality = get_recipe(entity)
                    local recipe_quality = (type(rquality) == "string" and rquality) or (rquality and rquality.name) or "normal"
                    local caps = tools.entity_capabilities[etype]
                    local quality_bonus = (caps and caps.effects and eff.quality or 0) / 10
                    if quality_bonus < 0 then quality_bonus = 0 end

                    machine.theorical_craft_s = 0
                    if recipe and recipe.products then
                        if #recipe.products == 1 then
                            local product = recipe.products[1]
                            if product.independent_probability == 0 then
                                goto skip_voider
                            end
                        end

                        local crafting_speed = proto.get_crafting_speed(quality) * math.max(0.2, 1 + eff.speed)
                        machine.theorical_craft_s = ((120 / recipe.energy) * crafting_speed) / 120
                        machine.recipe_name = recipe.name
                        machine.recipe_quality = recipe_quality
                        machine.quality_bonus = quality_bonus
                        machine.solver_key = make_solver_key(recipe.name, recipe_quality, quality_bonus)

                        local productivity_bonus = eff.productivity
                        if machine.type == "assembling-machine" or machine.type == "rocket-silo" then
                            productivity_bonus = productivity_bonus + recipe.productivity_bonus
                        end
                        machine.productivity = productivity_bonus + 1

                        local theorical_craft_s = machine.theorical_craft_s
                        machine.produced_craft_s = theorical_craft_s + productivity_bonus * theorical_craft_s

                        local ingredients = {}
                        machine.ingredients_info = {}
                        for _, ingredient in ipairs(recipe.ingredients) do
                            local amount = ingredient.amount
                            local itype = ingredient.type
                            local ing_quality = (itype == "item") and recipe_quality or nil
                            local product_name = commons.make_product_key(itype, ingredient.name, ing_quality)
                            local maximum_temperature
                            local minimum_temperature
                            if use_temperature and itype == "fluid" then
                                ---@diagnostic disable-next-line: undefined-field
                                maximum_temperature = ingredient.maximum_temperature
                                ---@diagnostic disable-next-line: undefined-field
                                minimum_temperature = ingredient.minimum_temperature

                                if maximum_temperature or minimum_temperature then
                                    product_name = product_name .. "@"
                                    if minimum_temperature and minimum_temperature > -1e300 then
                                        product_name = product_name .. minimum_temperature
                                    end
                                    product_name = product_name .. "@"
                                    if maximum_temperature and maximum_temperature < 1e300 then
                                        product_name = product_name .. maximum_temperature;;
                                    end
                                    machines_with_temperature[machine.id] = machine
                                    local iwt = ingredients_with_temperature[ingredient.name]
                                    if not iwt then
                                        iwt = {}
                                        ingredients_with_temperature[ingredient.name] = iwt
                                    end
                                    table.insert(iwt, {
                                        name = product_name,
                                        minimum_temperature = minimum_temperature,
                                        maximum_temperature = maximum_temperature
                                    })
                                end
                            end

                            ingredients[product_name] = (ingredients[product_name] or 0) + amount
                            table.insert(machine.ingredients_info, {
                                name = ingredient.name,
                                type = itype,
                                amount = amount,
                                quality = ing_quality,
                                key = product_name,
                                minimum_temperature = minimum_temperature,
                                maximum_temperature = maximum_temperature
                            })

                            local old_count = ingredient_map[product_name] or 0
                            ingredient_map[product_name] = old_count + amount * machine.theorical_craft_s
                        end
                        machine.ingredients = ingredients

                        local products = {}
                        machine.product_infos = {}
                        for _, product in ipairs(recipe.products) do
                            local pmax = (product.shared_probability and (product.shared_probability.max - product.shared_probability.min)) or 1
                            local probability = (product.independent_probability or 1) * pmax

                            local amount = product.amount or ((product.amount_max + product.amount_min) / 2)
                            amount = amount + (product.extra_count_fraction or 0)

                            local total
                            if product.ignored_by_productivity then
                                total = (amount + math.max(0, (amount - product.ignored_by_productivity)) * productivity_bonus) * probability * theorical_craft_s
                            else
                                total = (1 + productivity_bonus) * probability * theorical_craft_s * amount
                            end
                            amount = total / machine.produced_craft_s

                            if product.type == "item" then
                                local qdist = get_quality_distribution(recipe_quality, quality_bonus, entity.force)
                                for _, qentry in ipairs(qdist) do
                                    local q_amount = amount * qentry.probability
                                    local product_name = commons.make_product_key("item", product.name, qentry.quality)
                                    if not products[product_name] then
                                        products[product_name] = q_amount
                                        table.insert(machine.product_infos, {
                                            name = product.name,
                                            type = product.type,
                                            amount = q_amount,
                                            quality = qentry.quality,
                                            key = product_name,
                                            ignored_by_productivity = product.ignored_by_productivity
                                        })
                                    else
                                        products[product_name] = products[product_name] + q_amount
                                        for _, product_info in pairs(machine.product_infos) do
                                            if product_info.key == product_name then
                                                product_info.amount = product_info.amount + q_amount
                                            end
                                        end
                                    end
                                    local old_count = product_map[product_name] or 0
                                    product_map[product_name] = old_count + machine.produced_craft_s * q_amount
                                end
                            else
                                local product_name = product.type .. "/" .. product.name
                                local temperature
                                if use_temperature and product.type == "fluid" then
                                    ---@diagnostic disable-next-line: undefined-field
                                    temperature = product.temperature
                                    if temperature then
                                        product_name = product_name .. "@" .. temperature
                                        machines_with_temperature[machine.id] = machine
                                        local pwt = products_with_temperature[product.name]
                                        if not pwt then
                                            pwt = {}
                                            products_with_temperature[product.name] = pwt
                                        end
                                        table.insert(pwt, {
                                            name = product_name,
                                            temperature = temperature
                                        })
                                    end
                                end

                                if not products[product_name] then
                                    products[product_name] = amount
                                    table.insert(machine.product_infos, {
                                        name = product.name,
                                        type = product.type,
                                        amount = amount,
                                        key = product_name,
                                        temperature = temperature,
                                        ignored_by_productivity = product.ignored_by_productivity
                                    })
                                else
                                    products[product_name] = products[product_name] + amount
                                    local name = product.name
                                    for _, product_info in pairs(machine.product_infos) do
                                        if product_info.name == name and product_info.temperature == temperature then
                                            product_info.amount = product_info.amount + amount
                                        end
                                    end
                                end

                                local old_count = product_map[product_name] or 0
                                local pamount = machine.produced_craft_s * amount
                                product_map[product_name] = old_count + pamount
                            end
                        end
                        if #recipe.products <= 1 then
                            machine.first_product_name = nil
                        end
                        machine.products = products
                    end
                    machine.energy_usage = proto.get_max_energy_usage(quality)
                    machine.reqenergy = machine.energy_usage * (1 + math.max(-0.8, eff.consumption))
                    ::skip_voider::
                elseif machine.type == "mining-drill" then
                    local prototype = proto
                    local productivity_bonus = eff.productivity
                    local speed_bonus = eff.speed

                    local position = entity.position
                    local radius = prototype.mining_drill_radius + 0.01
                    local resource_entities =
                        entity.surface.find_entities_filtered {
                            area = {
                                left_top = {
                                    x = position.x - radius,
                                    y = position.y - radius
                                },
                                right_bottom = {
                                    x = position.x + radius,
                                    y = position.y + radius
                                }
                            },
                            type = "resource"
                        }

                    local resources = {}
                    local num_resource_entities = 0
                    local quality_bonus = (eff.quality or 0) / 10
                    if quality_bonus < 0 then quality_bonus = 0 end
                    machine.recipe_quality = "normal"
                    machine.quality_bonus = quality_bonus
                    machine.theorical_craft_s = 0
                    machine.craft_per_s = 0
                    machine.products = {}
                    machine.product_infos = {}
                    machine.ingredients = {}
                    machine.ingredients_info = {}
                    for i = 1, #resource_entities do
                        local resource = resource_entities[i]
                        local resource_name = resource.name
                        local res = resources[resource_name]

                        if not res then
                            local resource_prototype = resource.prototype
                            local is_minable = prototype.resource_categories[resource_prototype.resource_category]
                            if is_minable then
                                local mineable_properties = resource_prototype.mineable_properties

                                resources[resource_name] = {
                                    occurrences = 1,
                                    products = mineable_properties.products,
                                    mining_time = mineable_properties.mining_time,
                                    required_fluid = mineable_properties.required_fluid,
                                    fluid_amount = mineable_properties.fluid_amount
                                }
                                res = resources[resource_name]
                                num_resource_entities = num_resource_entities + 1
                                if resource_prototype.infinite_resource then
                                    res.mining_time = (res.mining_time / (resource.amount / resource_prototype.normal_resource_amount))
                                    if not machine.recipe_name then
                                        machine.recipe_name = resource_name
                                    end
                                end
                            end
                        else
                            res.occurrences = res.occurrences + 1
                            num_resource_entities = num_resource_entities + 1
                        end
                    end

                    machine.productivity = (productivity_bonus + 1)
                    if num_resource_entities > 0 then
                        local drill_multiplier = (prototype.mining_speed * math.max(0.2, speed_bonus + 1))

                        for _, resource_data in pairs(resources) do
                            local resource_multiplier = ((drill_multiplier / resource_data.mining_time) * (resource_data.occurrences / num_resource_entities))
                            local product_per_second
                            product_per_second = resource_multiplier
                            machine.theorical_craft_s = product_per_second

                            if resource_data.required_fluid and resource_data.fluid_amount and resource_data.fluid_amount > 0 then
                                local fluid_per_cycle = resource_data.fluid_amount / 10
                                local fluid_key = "fluid/" .. resource_data.required_fluid
                                machine.ingredients[fluid_key] = (machine.ingredients[fluid_key] or 0) + fluid_per_cycle
                                table.insert(machine.ingredients_info, {
                                    name = resource_data.required_fluid,
                                    type = "fluid",
                                    amount = fluid_per_cycle,
                                    key = fluid_key
                                })
                                ingredient_map[fluid_key] = (ingredient_map[fluid_key] or 0) + fluid_per_cycle * product_per_second
                            end

                            for _, product in pairs(resource_data.products or {}) do
                                local amount = product.amount
                                if not amount then
                                    amount = (product.amount_max + product.amount_min) / 2
                                end
                                local pmax = (product.shared_probability and product.shared_probability.max) or 1
                                amount = amount * (product.independent_probability or 1) * pmax

                                if product.type == "item" then
                                    local qdist = get_quality_distribution("normal", quality_bonus, entity.force)
                                    for _, qentry in ipairs(qdist) do
                                        local q_amount = amount * qentry.probability
                                        local q_key = commons.make_product_key("item", product.name, qentry.quality)
                                        machine.products[q_key] = (machine.products[q_key] or 0) + q_amount
                                        table.insert(machine.product_infos, {
                                            name = product.name,
                                            type = product.type,
                                            amount = q_amount,
                                            quality = qentry.quality,
                                            key = q_key
                                        })
                                        local old_count = product_map[q_key] or 0
                                        product_map[q_key] = old_count + q_amount * product_per_second * machine.productivity
                                    end
                                else
                                    local name = product.type .. "/" .. product.name
                                    machine.products[name] = (machine.products[name] or 0) + amount

                                    table.insert(machine.product_infos, {
                                        name = product.name,
                                        type = product.type,
                                        amount = amount,
                                        key = name
                                    })

                                    local old_count = product_map[name] or 0
                                    product_map[name] = old_count + amount * product_per_second * machine.productivity
                                end
                            end
                        end
                    end

                    if (machine.product_infos and #machine.product_infos > 0) then
                        machine.recipe_name = machine.product_infos[1].type .. "/" .. machine.product_infos[1].name
                        machine.solver_key = make_solver_key(machine.recipe_name, "normal", quality_bonus)
                    end

                    machine.energy_usage = proto.get_max_energy_usage(quality)
                    machine.reqenergy = machine.energy_usage * (1 + math.max(-0.8, eff.consumption))
                    machine.produced_craft_s = machine.theorical_craft_s * (machine.productivity or 1)
                    machine.first_product_count = 1
                elseif machine.type == "lab" then
                    local prototype = proto
                    local current_research = entity.force.current_research or entity.force.previous_research
                    machine.theorical_craft_s = 0
                    machine.produced_craft_s = nil
                    machine.ingredients = {}
                    machine.ingredients_info = {}
                    machine.products = {}
                    machine.product_infos = {}

                    local can_research = false
                    if current_research and current_research.research_unit_energy and current_research.research_unit_energy > 0 then
                        local lab_inputs = {}
                        if prototype.lab_inputs then
                            for _, input_name in pairs(prototype.lab_inputs) do
                                lab_inputs[input_name] = true
                            end
                        end
                        can_research = true
                        for _, ingredient in ipairs(current_research.research_unit_ingredients) do
                            if not lab_inputs[ingredient.name] then
                                can_research = false
                                break
                            end
                        end
                    end

                    if can_research then
                        ---@cast current_research -nil
                        local base_speed = prototype.get_researching_speed(quality) or 1
                        local speed_multiplier = math.max(0.2, 1 + eff.speed)
                        local effective_speed = base_speed * speed_multiplier
                        local unit_time_s = current_research.research_unit_energy / 60

                        machine.theorical_craft_s = effective_speed / unit_time_s
                        machine.recipe_name = "technology/" .. current_research.name

                        local productivity_bonus = eff.productivity
                        machine.productivity = 1 + productivity_bonus
                        machine.produced_craft_s = machine.theorical_craft_s * machine.productivity

                        local drain_rate = (prototype.science_pack_drain_rate_percent or 100) / 100
                        local ingredients = {}
                        for _, ingredient in ipairs(current_research.research_unit_ingredients) do
                            local amount = ingredient.amount * drain_rate
                            local type = ingredient.type or "item"
                            local product_name = type .. "/" .. ingredient.name
                            ingredients[product_name] = amount
                            table.insert(machine.ingredients_info, {
                                name = ingredient.name,
                                type = type,
                                amount = amount
                            })
                            local old_count = ingredient_map[product_name] or 0
                            ingredient_map[product_name] = old_count + amount * machine.theorical_craft_s
                        end
                        machine.ingredients = ingredients

                        local tech_product_name = "technology/" .. current_research.name
                        machine.products = { [tech_product_name] = 1 }
                        table.insert(machine.product_infos, {
                            name = current_research.name,
                            type = "technology",
                            amount = 1,
                            key = tech_product_name
                        })
                        product_map[tech_product_name] = (product_map[tech_product_name] or 0) + machine.produced_craft_s
                    end

                    machine.energy_usage = prototype.get_max_energy_usage(quality)
                    machine.reqenergy = machine.energy_usage * (1 + math.max(-0.8, eff.consumption))
                elseif machine.type == "offshore-pump" then
                    local prototype = proto
                    local fb_protos = prototype.fluidbox_prototypes
                    local fluid_name = get_offshore_pump_fluid(entity, fb_protos and fb_protos[1])
                    local pumping_speed = (prototype.get_pumping_speed and prototype.get_pumping_speed(quality) or prototype.pumping_speed or 0) * 60
                    if fluid_name and pumping_speed > 0 then
                        machine.recipe_name = "fluid/" .. fluid_name
                        set_fixed_io(machine, ingredient_map, product_map, {}, {
                            { name = fluid_name, type = "fluid", amount = pumping_speed }
                        })
                    end
                    machine.energy_usage = prototype.get_max_energy_usage(quality)
                    machine.reqenergy = machine.energy_usage * (1 + math.max(-0.8, eff.consumption))
                elseif machine.type == "agricultural-tower" then
                    local prototype = proto
                    local owned_plants = (not is_ghost) and entity.owned_plants or nil
                    local plant_proto
                    local plant_count = 0
                    if owned_plants and #owned_plants > 0 then
                        plant_proto = owned_plants[1].prototype
                        plant_count = #owned_plants
                    elseif not is_ghost then
                        local inv = entity.get_inventory(defines.inventory.agricultural_tower_input)
                        if inv and inv.valid then
                            for idx = 1, #inv do
                                local stack = inv[idx]
                                if stack.valid_for_read then
                                    local item_proto = prototypes.item[stack.name]
                                    if item_proto and item_proto.plant_result then
                                        plant_proto = item_proto.plant_result
                                        break
                                    end
                                end
                            end
                        end
                    end
                    if plant_proto and plant_proto.growth_ticks and plant_proto.growth_ticks > 0 and plant_count > 0 then
                        local harvest_rate = plant_count * 60 / plant_proto.growth_ticks
                        local ing_list = {}
                        local prod_list = {}
                        local seed_name = get_seed_for_plant(plant_proto.name)
                        if seed_name then
                            table.insert(ing_list, { name = seed_name, type = "item", amount = harvest_rate })
                        end
                        local has_output_fluidbox = false
                        if prototype.fluidbox_prototypes then
                            for _, fb_proto in ipairs(prototype.fluidbox_prototypes) do
                                if fb_proto.production_type == "output" or fb_proto.production_type == "input-output" then
                                    has_output_fluidbox = true
                                    break
                                end
                            end
                        end
                        local mine_props = plant_proto.mineable_properties
                        if mine_props and mine_props.products then
                            for _, product in pairs(mine_props.products) do
                                if product.type ~= "fluid" or has_output_fluidbox then
                                    local amount = product.amount or ((product.amount_max + product.amount_min) / 2)
                                    amount = amount + (product.extra_count_fraction or 0)
                                    local pmax = (product.shared_probability and (product.shared_probability.max - product.shared_probability.min)) or 1
                                    local probability = (product.independent_probability or 1) * pmax
                                    local total_amount = amount * probability * harvest_rate
                                    if total_amount > 0 then
                                        table.insert(prod_list, { name = product.name, type = product.type, amount = total_amount })
                                    end
                                end
                            end
                        end
                        if #prod_list > 0 then
                            machine.recipe_name = prod_list[1].type .. "/" .. prod_list[1].name
                        elseif seed_name then
                            machine.recipe_name = "item/" .. seed_name
                        end
                        set_fixed_io(machine, ingredient_map, product_map, ing_list, prod_list)
                    end
                    machine.energy_usage = prototype.get_max_energy_usage(quality)
                    machine.reqenergy = machine.energy_usage * (1 + math.max(-0.8, eff.consumption))
                elseif machine.type == "boiler" then
                    local prototype = proto
                    local fb_protos = prototype.fluidbox_prototypes or {}
                    local in_idx, out_idx
                    for idx, fb_proto in ipairs(fb_protos) do
                        if fb_proto.production_type == "output" then
                            out_idx = idx
                        elseif not in_idx then
                            in_idx = idx
                        end
                    end
                    in_idx = in_idx or 1
                    out_idx = out_idx or in_idx
                    local in_fluid, in_temp = get_fluid_from_box(entity, in_idx, fb_protos[in_idx])
                    local out_fluid = get_fluid_from_box(entity, out_idx, fb_protos[out_idx])
                    local max_energy_s = prototype.get_max_energy_usage(quality) * 60
                    local in_proto = in_fluid and prototypes.fluid[in_fluid]
                    local out_proto = out_fluid and prototypes.fluid[out_fluid]
                    local target_temp = prototype.target_temperature
                    if in_proto and out_proto and max_energy_s > 0 and target_temp then
                        local min_in_temp = prototype.minimum_input_temperature or in_temp or in_proto.default_temperature
                        local in_delta_t = target_temp - min_in_temp
                        local in_heat_cap = in_proto.heat_capacity

                        local min_out_temp = prototype.minimum_input_temperature or out_proto.default_temperature
                        local out_delta_t = target_temp - min_out_temp
                        local out_heat_cap = out_proto.heat_capacity

                        if in_delta_t > 0 and in_heat_cap and in_heat_cap > 0 and out_delta_t > 0 and out_heat_cap and out_heat_cap > 0 then
                            local in_fluid_rate = max_energy_s / (in_delta_t * in_heat_cap)
                            local out_fluid_rate = max_energy_s / (out_delta_t * out_heat_cap)
                            local ing_list = {
                                { name = in_fluid, type = "fluid", amount = in_fluid_rate }
                            }
                            if prototype.heat_energy_source_prototype then
                                table.insert(ing_list, { name = "heat_icon", type = "utility", amount = max_energy_s / 1e6 })
                            end
                            local prod_list = {
                                { name = out_fluid, type = "fluid", amount = out_fluid_rate }
                            }
                            machine.recipe_name = "fluid/" .. out_fluid
                            set_fixed_io(machine, ingredient_map, product_map, ing_list, prod_list)
                        end
                    end
                    machine.energy_usage = prototype.get_max_energy_usage(quality)
                    machine.reqenergy = machine.energy_usage * (1 + math.max(-0.8, eff.consumption))
                elseif machine.type == "generator" then
                    local prototype = proto
                    local fb_protos = prototype.fluidbox_prototypes
                    local fluid_name, fluid_temp = get_fluid_from_box(entity, 1, fb_protos and fb_protos[1])
                    local fluid_usage_s = (prototype.get_fluid_usage_per_tick(quality) or 0) * 60
                    local max_power_s = (prototype.get_max_power_output(quality) or 0) * 60
                    local effectivity = prototype.effectivity or 1
                    local power_s = max_power_s

                    local fluid_proto = fluid_name and prototypes.fluid[fluid_name]
                    if fluid_proto and fluid_temp and fluid_usage_s > 0 then
                        if prototype.burns_fluid then
                            power_s = fluid_usage_s * (fluid_proto.fuel_value or 0) * effectivity
                        else
                            local temp = math.min(fluid_temp, prototype.maximum_temperature or fluid_temp)
                            local delta_t = math.max(0, temp - fluid_proto.default_temperature)
                            power_s = fluid_usage_s * delta_t * (fluid_proto.heat_capacity or 0) * effectivity
                        end
                        if max_power_s > 0 and power_s > max_power_s then
                            if prototype.scale_fluid_usage and power_s > 0 then
                                fluid_usage_s = fluid_usage_s * (max_power_s / power_s)
                            end
                            power_s = max_power_s
                        end
                    end

                    if power_s > 0 then
                        machine.recipe_name = "utility/electricity_icon"
                        machine.max_power_s = power_s
                        local ing_list = {}
                        if fluid_name and fluid_usage_s > 0 then
                            table.insert(ing_list, { name = fluid_name, type = "fluid", amount = fluid_usage_s })
                        end
                        set_fixed_io(machine, ingredient_map, product_map, ing_list, {
                            { name = "electricity_icon", type = "utility", amount = power_s / 1e6 }
                        })
                    end
                    machine.energy_usage = 0
                    machine.reqenergy = 0
                elseif machine.type == "reactor" then
                    local prototype = proto
                    local base_power_s = prototype.get_max_energy_usage(quality) * 60
                    local bonus = get_reactor_neighbour_bonus(entity)
                    local heat_mw = base_power_s * (1 + bonus) / 1e6
                    local fuel_name = get_burner_fuel_name(entity)
                    if heat_mw > 0 then
                        local ing_list = {}
                        local prod_list = {
                            { name = "heat_icon", type = "utility", amount = heat_mw }
                        }
                        if fuel_name then
                            local fuel_proto = prototypes.item[fuel_name]
                            if fuel_proto and fuel_proto.fuel_value and fuel_proto.fuel_value > 0 then
                                local effectivity = prototype.burner_prototype and prototype.burner_prototype.effectivity or 1
                                local fuel_rate = base_power_s / (fuel_proto.fuel_value * effectivity)
                                table.insert(ing_list, { name = fuel_name, type = "item", amount = fuel_rate })
                                if fuel_proto.burnt_result then
                                    table.insert(prod_list, { name = fuel_proto.burnt_result.name, type = "item", amount = fuel_rate })
                                end
                            end
                            machine.recipe_name = "item/" .. fuel_name
                        else
                            machine.recipe_name = "utility/heat_icon"
                        end
                        set_fixed_io(machine, ingredient_map, product_map, ing_list, prod_list)
                    end
                    machine.energy_usage = prototype.get_max_energy_usage(quality)
                    machine.reqenergy = machine.energy_usage * (1 + math.max(-0.8, eff.consumption))
                elseif machine.type == "fusion-reactor" then
                    local prototype = proto
                    local fb_protos = prototype.fluidbox_prototypes or {}
                    local in_fluid = get_fluid_from_box(entity, 1, fb_protos[1])
                    local out_fluid = get_fluid_from_box(entity, 2, fb_protos[2])
                    local fluid_usage_s = (prototype.get_fluid_usage_per_tick(quality) or 0) * 60
                    local ing_list = {}
                    local prod_list = {}
                    if in_fluid and fluid_usage_s > 0 then
                        table.insert(ing_list, { name = in_fluid, type = "fluid", amount = fluid_usage_s })
                    end
                    if out_fluid and fluid_usage_s > 0 then
                        table.insert(prod_list, { name = out_fluid, type = "fluid", amount = fluid_usage_s })
                    end
                    local fuel_name = get_burner_fuel_name(entity)
                    if fuel_name then
                        local fuel_proto = prototypes.item[fuel_name]
                        if fuel_proto and fuel_proto.fuel_value and fuel_proto.fuel_value > 0 then
                            local out_proto = out_fluid and prototypes.fluid[out_fluid]
                            local target_temp = prototype.target_temperature
                            local power_s = prototype.get_max_energy_usage(quality) * 60
                            if out_proto and target_temp and out_proto.heat_capacity and out_proto.heat_capacity > 0 and target_temp > out_proto.default_temperature then
                                power_s = fluid_usage_s * (target_temp - out_proto.default_temperature) * out_proto.heat_capacity
                            end
                            local effectivity = prototype.burner_prototype and prototype.burner_prototype.effectivity or 1
                            if power_s > 0 then
                                local fuel_rate = power_s / (fuel_proto.fuel_value * effectivity)
                                table.insert(ing_list, { name = fuel_name, type = "item", amount = fuel_rate })
                                if fuel_proto.burnt_result then
                                    table.insert(prod_list, { name = fuel_proto.burnt_result.name, type = "item", amount = fuel_rate })
                                end
                            end
                        end
                    end
                    if #prod_list > 0 or #ing_list > 0 then
                        machine.recipe_name = out_fluid and ("fluid/" .. out_fluid) or (fuel_name and ("item/" .. fuel_name))
                        set_fixed_io(machine, ingredient_map, product_map, ing_list, prod_list)
                    end
                    machine.energy_usage = prototype.get_max_energy_usage(quality)
                    machine.reqenergy = machine.energy_usage * (1 + math.max(-0.8, eff.consumption))
                elseif machine.type == "fusion-generator" then
                    local prototype = proto
                    local fb_protos = prototype.fluidbox_prototypes or {}
                    local in_fluid, in_temp = get_fluid_from_box(entity, 1, fb_protos[1])
                    local out_fluid = get_fluid_from_box(entity, 2, fb_protos[2])
                    local fluid_usage_s = (prototype.get_fluid_usage_per_tick(quality) or 0) * 60
                    local max_power_s = (prototype.get_max_power_output(quality) or 0) * 60
                    local power_s = max_power_s

                    local in_proto = in_fluid and prototypes.fluid[in_fluid]
                    if in_proto and in_temp and fluid_usage_s > 0 then
                        local temp = math.min(in_temp, prototype.maximum_temperature or in_temp)
                        local delta_t = math.max(0, temp - in_proto.default_temperature)
                        if delta_t > 0 and in_proto.heat_capacity and in_proto.heat_capacity > 0 then
                            local avail = fluid_usage_s * delta_t * in_proto.heat_capacity * (prototype.effectivity or 1)
                            if max_power_s > 0 and avail > max_power_s then
                                if prototype.scale_fluid_usage and avail > 0 then
                                    fluid_usage_s = fluid_usage_s * (max_power_s / avail)
                                end
                                power_s = max_power_s
                            elseif avail > 0 then
                                power_s = avail
                            end
                        end
                    end

                    if power_s > 0 then
                        machine.recipe_name = "utility/electricity_icon"
                        machine.max_power_s = power_s
                        local ing_list = {}
                        local prod_list = {
                            { name = "electricity_icon", type = "utility", amount = power_s / 1e6 }
                        }
                        if in_fluid and fluid_usage_s > 0 then
                            table.insert(ing_list, { name = in_fluid, type = "fluid", amount = fluid_usage_s })
                        end
                        if out_fluid and fluid_usage_s > 0 then
                            table.insert(prod_list, { name = out_fluid, type = "fluid", amount = fluid_usage_s })
                        end
                        set_fixed_io(machine, ingredient_map, product_map, ing_list, prod_list)
                    end
                    machine.energy_usage = 0
                    machine.reqenergy = 0
                elseif machine.type == "solar-panel" then
                    local power_s = get_solar_panel_power_s(entity, true)
                    if power_s > 0 then
                        machine.recipe_name = "utility/electricity_icon"
                        machine.max_power_s = power_s
                        set_fixed_io(machine, ingredient_map, product_map, {}, {
                            { name = "electricity_icon", type = "utility", amount = power_s / 1e6 }
                        })
                    end
                    machine.energy_usage = 0
                    machine.reqenergy = 0
                elseif machine.type == "thruster" then
                    local prototype = proto
                    local fb_protos = prototype.fluidbox_prototypes or {}
                    local fuel_fluid = get_fluid_from_box(entity, 1, fb_protos[1])
                    local oxidizer_fluid = get_fluid_from_box(entity, 2, fb_protos[2])
                    local max_perf = prototype.max_performance
                    if max_perf and max_perf.fluid_usage and max_perf.fluid_usage > 0 then
                        local quality_mult = 1 + 0.3 * (quality and quality.level or 0)
                        local fluid_usage_s = max_perf.fluid_usage * 60 * quality_mult
                        local thrust_mn = max_perf.fluid_usage * (max_perf.effectivity or 1) * 100 * quality_mult
                        local ing_list = {}
                        if fuel_fluid then
                            table.insert(ing_list, { name = fuel_fluid, type = "fluid", amount = fluid_usage_s })
                        end
                        if oxidizer_fluid then
                            table.insert(ing_list, { name = oxidizer_fluid, type = "fluid", amount = fluid_usage_s })
                        end
                        local prod_list = {}
                        if thrust_mn > 0 then
                            table.insert(prod_list, { name = "thrust", type = "utility", amount = thrust_mn })
                        end
                        if #ing_list > 0 or #prod_list > 0 then
                            machine.recipe_name = "utility/thrust"
                            set_fixed_io(machine, ingredient_map, product_map, ing_list, prod_list)
                        end
                    end
                    machine.energy_usage = 0
                    machine.reqenergy = 0
                elseif turret_types[machine.type] then
                    local prototype = proto
                    local ing_list, prod_list, recipe_name, active_energy, total_dps = get_turret_io(entity)
                    machine.turret_active_energy = active_energy
                    machine.total_theorical_dps = total_dps
                    if recipe_name and ((prod_list and #prod_list > 0) or (ing_list and #ing_list > 0)) then
                        machine.recipe_name = recipe_name
                        set_fixed_io(machine, ingredient_map, product_map, ing_list or {}, prod_list or {})
                    end
                    machine.energy_usage = prototype.get_max_energy_usage(quality)
                    machine.reqenergy = machine.energy_usage
                end
                if previous_recipe ~= machine.recipe_name then
                    machine.overlay_target = nil
                    factory.structure_change = true
                elseif previous_craft_s ~= machine.theorical_craft_s or
                    previous_prod ~= machine.productivity or
                    previous_quality_bonus ~= machine.quality_bonus then
                    factory.structure_change = true
                end
            else
                factory.structure_change = true
            end
        else
            factory.structure_change = true
        end
    end

    if next(machines_with_temperature) then
        local replace_map = {}
        for product_name, product_list in pairs(products_with_temperature) do
            for _, pt in pairs(product_list) do
                local it_list = ingredients_with_temperature[product_name]

                if it_list then
                    local temperature = pt.temperature
                    local name = pt.name
                    for _, it in pairs(it_list) do
                        if it.minimum_temperature and temperature < it.minimum_temperature then
                            goto skip
                        end
                        if it.maximum_temperature and temperature > it.maximum_temperature then
                            goto skip
                        end
                        replace_map[name] = it.name
                        break
                        ::skip::
                    end
                end
            end
        end
        if next(replace_map) then
            for old_name, new_name in pairs(replace_map) do
                for _, machine in pairs(machines_with_temperature) do
                    ---@cast machine Machine
                    local input = machine.ingredients[old_name]
                    if input then
                        machine.ingredients[new_name] = input
                        machine.ingredients[old_name] = nil
                    end
                    local output = machine.products[old_name]
                    if output then
                        machine.products[new_name] = output
                        machine.products[old_name] = nil
                    end

                    local prod = product_map[old_name]
                    if prod then
                        product_map[new_name] = (product_map[new_name] or 0) + prod
                        product_map[old_name] = nil
                    end
                end
            end
        end
    end

    factory.machines = machines
    factory.theorical_product_map = product_map
    factory.theorical_ingredient_map = ingredient_map
    if factory.solver then
        if factory.solver_state and not factory.structure_change then
            Production.reapply_solver_state(factory)
        else
            factory.solver_state = nil
            Production.solve(factory)
        end
    else
        factory.solver_state = nil
    end
    compute_energy_map(factory)
    compute_pollution_map(factory)
    return factory
end

---@param factory Factory
function Production.update_production(factory)
    if not factory.machines then return end

    Production.load_structure(factory, nil)
end

---@param factory Factory
---@param new_entities LuaEntity[]
function Production.add_to_selection(factory, new_entities)
    local entities = {}
    local map = {}
    for _, machine in pairs(factory.machines) do
        local entity = machine.entity
        if entity.valid then
            table.insert(entities, entity)
            map[entity.unit_number] = entity
        else
            factory.machine_map[machine.id] = nil
            factory.structure_change = true
        end
    end

    for _, e in pairs(new_entities) do
        if e.valid and e.unit_number and not map[e.unit_number] then
            table.insert(entities, e)
            map[e.unit_number] = e
        end
    end

    Production.load_structure(factory, entities)
end

---@param factory Factory
---@param new_entities LuaEntity[]
function Production.replace_selection(factory, new_entities)
    Production.load_structure(factory, new_entities)
end

---@return Factory
function Production.new_factory()
    return {
        machines = {},
        machine_map = {},
        theorical_product_map = {},
        theorical_ingredient_map = {},
        real_ingredient_map = {},
        real_product_map = {},
        energy_map = {},
        real_energy_map = {},
        pollution_map = {},
        real_pollution_map = {},
        tick = nil,
        free_products = {}
    }
end

---@param factory Factory
---@param full boolean?
function Production.compute_production(factory, full)
    local machines = factory.machines
    if not machines then return end

    local previous_tick = factory.tick
    local current_tick = game.tick

    -- already done
    if not factory.last_update or factory.structure_change or
        ((current_tick - factory.last_update) > production_update_rate) then
        Production.load_structure(factory)
        if not factory then return end

        factory.last_update = current_tick
        machines = factory.machines
        factory.tick = previous_tick
    end

    if not factory.last_update then factory.last_update = current_tick end

    local real_product_map, real_ingredient_map, energy_map, real_energy_map, pollution_map, real_pollution_map
    real_product_map = {}
    real_ingredient_map = {}
    energy_map = {}
    real_energy_map = {}
    pollution_map = {}
    real_pollution_map = {}
    factory.real_product_map = real_product_map
    factory.real_ingredient_map = real_ingredient_map
    factory.energy_map = energy_map
    factory.real_energy_map = real_energy_map
    factory.pollution_map = pollution_map
    factory.real_pollution_map = real_pollution_map

    local saved = not full or not previous_tick
    for i = #machines, 1, -1 do
        local machine = machines[i]
        ---@type LuaEntity
        local entity = machine.entity

        if not entity.valid then
            table.remove(machines, i)
            factory.structure_change = true
            factory.machine_map[machine.id] = nil
        elseif machine.recipe_name then
            local craft_per_s = 0
            local is_ghost = (entity.type == "entity-ghost")
            if is_ghost then
                machine.missing_product = nil
                machine.full_output_product = nil
            elseif machine.type == "assembling-machine" or machine.type == "furnace" or machine.type == "rocket-silo" then
                local products_finished = entity.products_finished
                local crafting_progress = entity.crafting_progress
                local bonus_progress = entity.bonus_progress
                local prev_bonus_progress = machine.bonus_progress or 0
                if previous_tick then
                    if machine.products_finished then
                        craft_per_s = (crafting_progress - machine.crafting_progress +
                            (bonus_progress - prev_bonus_progress) +
                            (products_finished - machine.products_finished))
                        craft_per_s = 60.0 * craft_per_s / (current_tick - previous_tick)
                    end
                end
                local status = entity.status
                machine.missing_product = nil
                machine.full_output_product = nil
                if status == defines.entity_status.item_ingredient_shortage or status == defines.entity_status.no_ingredients then
                    local recipe, quality = get_recipe(entity)
                    if recipe then
                        local recipe_quality = (type(quality) == "string" and quality) or (quality and quality.name) or "normal"
                        local ingredients = recipe.ingredients
                        local inv = entity.get_inventory(defines.inventory.crafter_input)
                        if inv then
                            local index = 1
                            for _, ingredient in pairs(ingredients) do
                                if ingredient.type == "item" then
                                    if inv[index] and inv[index].count < ingredient.amount then
                                        machine.missing_product = commons.make_product_key("item", ingredient.name, recipe_quality)
                                        break
                                    end
                                    index = index + 1
                                end
                            end
                        end
                    end
                elseif status == defines.entity_status.no_input_fluid or status == defines.entity_status.fluid_ingredient_shortage then
                    local recipe = get_recipe(entity)
                    if recipe then
                        local ingredients = recipe.ingredients
                        local index = 1
                        for _, ingredient in pairs(ingredients) do
                            if ingredient.type == "fluid" then
                                local amount = entity.get_fluid_count(ingredient.name)
                                if not amount or amount < ingredient.amount then
                                    machine.missing_product = "fluid/" ..
                                        ingredient.name
                                    break
                                end
                                index = index + 1
                            end
                        end
                    end
                elseif status == defines.entity_status.full_output then
                    local recipe, quality = get_recipe(entity)
                    if recipe then
                        local recipe_quality = (type(quality) == "string" and quality) or (quality and quality.name) or "normal"
                        local output_inv = entity.get_output_inventory()
                        if output_inv then
                            local products = recipe.products
                            local item_index = 1
                            for _, product in pairs(products) do
                                if product.type == "item" then
                                    local count = output_inv[item_index] and output_inv[item_index].count or 0
                                    local amount = product.amount
                                    if not amount then
                                        amount = (product.amount_min + product.amount_max) / 2
                                    end
                                    if count > 0 and (count >= 4 * amount or count >= prototypes.item[product.name].stack_size) then
                                        local stack_quality = output_inv[item_index].quality and output_inv[item_index].quality.name or recipe_quality
                                        machine.full_output_product = commons.make_product_key("item", product.name, stack_quality)
                                        break
                                    end
                                    item_index = item_index + 1
                                else
                                    if entity.get_fluid_count(product.name) > 0 then
                                        machine.full_output_product = "fluid/" .. product.name
                                        break
                                    end
                                end
                            end
                        end
                    end
                end

                if saved then
                    machine.products_finished = products_finished
                    machine.crafting_progress = crafting_progress
                    machine.bonus_progress = bonus_progress
                end
            elseif machine.type == "lab" then
                local status = entity.status
                local energy = 0
                machine.missing_product = nil
                machine.full_output_product = nil
                if status == defines.entity_status.working or status == defines.entity_status.low_power then
                    energy = entity.energy
                elseif status == defines.entity_status.missing_science_packs then
                    local inv = entity.get_inventory(defines.inventory.lab_input)
                    if inv and inv.valid then
                        for name, _ in pairs(machine.ingredients) do
                            local item_name = string.match(name, "^item/(.+)$")
                            if item_name and inv.get_item_count(item_name) < 1 then
                                machine.missing_product = name
                                break
                            end
                        end
                    end
                end

                local lab_proto, lab_quality = tools.get_effective_entity_info(entity)
                local lab_eff = tools.get_effective_effects(entity)
                local max_energy_usage = lab_proto.get_max_energy_usage(lab_quality)
                machine.reqenergy = max_energy_usage * (1 + math.max(-0.8, lab_eff.consumption))
                local usage = 0
                if machine.reqenergy > 0 then
                    usage = math.min(machine.reqenergy, energy) / machine.reqenergy
                elseif status == defines.entity_status.working then
                    usage = 1
                end
                craft_per_s = machine.produced_craft_s * usage
            elseif machine.type == "generator" or machine.type == "fusion-generator" then
                machine.missing_product = nil
                machine.full_output_product = nil
                local max_p = machine.max_power_s or 0
                local gen_s = (entity.energy_generated_last_tick or 0) * 60
                local usage = max_p > 0 and math.min(1, gen_s / max_p) or 0
                craft_per_s = (machine.produced_craft_s or 1) * usage
            elseif machine.type == "solar-panel" then
                machine.missing_product = nil
                machine.full_output_product = nil
                local avg_p = machine.max_power_s or 0
                local gen_s
                local caps = tools.entity_capabilities[entity.type]
                if caps and caps.energy_generated_last_tick then
                    gen_s = (entity.energy_generated_last_tick or 0) * 60
                else
                    gen_s = get_solar_panel_power_s(entity, false)
                end
                local usage = avg_p > 0 and (gen_s / avg_p) or 0
                craft_per_s = (machine.produced_craft_s or 1) * usage
            elseif machine.type == "offshore-pump" or machine.type == "boiler" or machine.type == "reactor" or machine.type == "fusion-reactor" or machine.type == "agricultural-tower" then
                local status = entity.status
                machine.missing_product = nil
                machine.full_output_product = nil
                local lab_proto, lab_quality = tools.get_effective_entity_info(entity)
                local lab_eff = tools.get_effective_effects(entity)
                local max_energy_usage = lab_proto.get_max_energy_usage(lab_quality)
                machine.reqenergy = max_energy_usage * (1 + math.max(-0.8, lab_eff.consumption))
                local usage = 0
                if status == defines.entity_status.working then
                    usage = 1
                elseif machine.type == "agricultural-tower" and status == defines.entity_status.normal then
                    usage = 1
                elseif status == defines.entity_status.low_power then
                    if machine.reqenergy > 0 then
                        usage = math.min(machine.reqenergy, entity.energy) / machine.reqenergy
                    else
                        usage = 1
                    end
                elseif status == defines.entity_status.full_output or status == defines.entity_status.waiting_for_space_in_destination then
                    if machine.products then
                        local product, _ = next(machine.products)
                        machine.full_output_product = product
                    end
                elseif status == defines.entity_status.no_ingredients or status == defines.entity_status.fluid_ingredient_shortage or status == defines.entity_status.no_input_fluid or status == defines.entity_status.no_fuel then
                    if machine.ingredients then
                        local ing, _ = next(machine.ingredients)
                        machine.missing_product = ing
                    end
                end
                craft_per_s = (machine.produced_craft_s or 1) * usage
            elseif turret_types[machine.type] then
                local status = entity.status
                machine.missing_product = nil
                machine.full_output_product = nil
                if status == defines.entity_status.no_ammo
                    or status == defines.entity_status.no_input_fluid
                    or status == defines.entity_status.fluid_ingredient_shortage then
                    if machine.ingredients then
                        local ing, _ = next(machine.ingredients)
                        machine.missing_product = ing
                    end
                end
                local caps = tools.entity_capabilities[entity.type]
                local damage_dealt = (caps and caps.damage_dealt) and entity.damage_dealt or nil
                if damage_dealt then
                    if previous_tick and machine.damage_dealt and (current_tick > previous_tick) then
                        local delta_dmg = math.max(0, damage_dealt - machine.damage_dealt)
                        local real_dps = 60.0 * delta_dmg / (current_tick - previous_tick)
                        if machine.total_theorical_dps and machine.total_theorical_dps > 0 then
                            craft_per_s = (machine.produced_craft_s or 1) * (real_dps / machine.total_theorical_dps)
                        end
                    end
                    if saved then
                        machine.damage_dealt = damage_dealt
                    end
                elseif status == defines.entity_status.working then
                    craft_per_s = machine.produced_craft_s or 1
                end
            elseif machine.type == "thruster" then
                local status = entity.status
                machine.missing_product = nil
                machine.full_output_product = nil
                if status == defines.entity_status.working then
                    craft_per_s = machine.produced_craft_s or 1
                elseif status == defines.entity_status.no_fuel
                    or status == defines.entity_status.no_input_fluid
                    or status == defines.entity_status.fluid_ingredient_shortage then
                    if machine.ingredients then
                        local ing, _ = next(machine.ingredients)
                        machine.missing_product = ing
                    end
                end
            else -- drill
                local status = entity.status
                local energy = 0
                machine.full_output_product = nil
                if status == defines.entity_status.working or status ==
                    defines.entity_status.low_power then
                    energy = entity.energy
                elseif status ==
                    defines.entity_status.waiting_for_space_in_destination then
                    if machine.products then
                        local product, _ = next(machine.products)
                        machine.full_output_product = product
                    end
                end

                machine.reqenergy = entity.prototype.energy_usage * (1 + entity.consumption_bonus)
                local usage = math.min(machine.reqenergy, energy) / machine.reqenergy
                craft_per_s = machine.theorical_craft_s * machine.productivity * usage
            end
            machine.craft_per_s = craft_per_s
            local real_usage = 0
            if machine.produced_craft_s and machine.produced_craft_s > 0 then
                real_usage = math.max(0, math.min(1, craft_per_s / machine.produced_craft_s))
            end
            local energy_key, max_energy, drain_energy = get_machine_energy(entity, machine)
            if energy_key and (max_energy > 0 or drain_energy > 0) then
                local theorical_energy = max_energy * (machine.usage or 1) + drain_energy
                energy_map[energy_key] = (energy_map[energy_key] or 0) + theorical_energy
                if not is_ghost then
                    local real_energy = max_energy * real_usage + drain_energy
                    if real_energy > 0 then
                        real_energy_map[energy_key] = (real_energy_map[energy_key] or 0) + real_energy
                    end
                end
            end
            local pollutant_name, active_pollution, passive_pollution = get_machine_pollution(entity, machine)
            if pollutant_name then
                local theorical_pollution = active_pollution * (machine.usage or 1) + passive_pollution
                if theorical_pollution ~= 0 then
                    pollution_map[pollutant_name] = (pollution_map[pollutant_name] or 0) + theorical_pollution
                end
                if not is_ghost then
                    local real_pollution = active_pollution * real_usage + passive_pollution
                    if real_pollution ~= 0 then
                        real_pollution_map[pollutant_name] = (real_pollution_map[pollutant_name] or 0) + real_pollution
                    end
                end
            end
            if machine.products then
                for _, info in pairs(machine.product_infos) do
                    local name = info.key or commons.make_product_key(info.type, info.name, info.quality)
                    local count = machine.products[name]
                    if count then
                        local amount = count * craft_per_s
                        real_product_map[name] = (real_product_map[name] or 0) + amount
                    end
                end
            end
            if machine.ingredients then
                local ratio = machine.theorical_craft_s /
                    machine.produced_craft_s
                for name, count in pairs(machine.ingredients) do
                    local amount = count * craft_per_s * ratio
                    real_ingredient_map[name] =
                        (real_ingredient_map[name] or 0) + amount
                end
            end
        end
    end
    if saved then factory.tick = current_tick end
    factory.last_compute = current_tick
end

---@param factory Factory
---@param machine Machine
---@return number?
function Production.get_machine_usage(factory, machine)
    if factory.onlytheoric then
        return machine.usage
    elseif factory.solver then
        if machine.produced_craft_s and machine.produced_craft_s > 0 and machine.craft_per_s and machine.usage and machine.usage > 0 then
            return machine.craft_per_s / machine.produced_craft_s / machine.usage
        elseif machine.craft_per_s == 0 then
            return 0
        end
        return nil
    else
        if machine.produced_craft_s and machine.produced_craft_s > 0 and machine.craft_per_s then
            return machine.craft_per_s / machine.produced_craft_s
        end
        return nil
    end
end

---@param factory Factory
---@param product string
---@return Machine[]
function Production.select_machines(factory, product)
    local machines = {}
    for _, machine in pairs(factory.machines) do
        if machine.entity.valid then
            machine.order = nil
            if machine.products[product] then
                if not machine.ingredients[product] then
                    machine.order = 1
                else
                    machine.order = 2
                end
            elseif machine.ingredients[product] then
                machine.order = 3
            end
            if machine.order then table.insert(machines, machine) end
        else
            factory.machine_map[machine.id] = nil
            factory.structure_change = true
        end
    end

    ---@param m1 Machine
    ---@param m2 Machine
    ---@return boolean
    local function compare_machine(m1, m2)
        if m1.order ~= m2.order then
            return m1.order < m2.order
        elseif m1.recipe_name ~= m2.recipe_name then
            return m1.recipe_name < m2.recipe_name
        elseif m1.name ~= m2.name then
            return m1.name < m2.name
        else
            local p1, p2 = m1.entity.position, m2.entity.position
            if p1.y ~= p2.y then
                return p1.y < p2.y
            else
                return p1.x < p2.x
            end
        end
    end

    table.sort(machines, compare_machine)
    return machines
end

-- Penalty applied to surplus production (relative to recipe usage) in relaxed solver
local surplus_penalty = 0.01
-- Minimum objective weight of a recipe (keeps every recipe worth running)
local min_recipe_weight = 0.001

--- Relaxed solver used when the exact resolution fails.
--- Each constraint "production = consumption" is relaxed into "production >= consumption":
--- an intermediate product may be produced in surplus but never in deficit.
--- LP: maximize sum(w_r * x_r) with  sum_r a_pr * x_r >= 0 (each product p), 0 <= x_r <= 1
--- w_r = 1 - penalty * sum_p a_pr (normalized) => balanced solutions are preferred when
--- they do not reduce machine usage, otherwise surplus (more production) is accepted.
---@param recipe_names string[]
---@param constraints {name:string, equations:table<string, number>}[]
---@return table<string, number>?    @ recipe usage
---@return table<string, number>?    @ product surplus (only relaxed constraints)
local function solve_relaxed(recipe_names, constraints)
    local n = #recipe_names
    if n == 0 then return nil end

    local index = {}
    for i, r in ipairs(recipe_names) do index[r] = i end

    local m1 = #constraints
    local rows = m1 + n
    local cols = n + rows -- recipe variables + slack variables

    local T, b, basis = {}, {}, {}
    local weight = {}
    for j = 1, n do weight[j] = 1 end

    local function new_row()
        local row = {}
        for j = 1, cols do row[j] = 0 end
        return row
    end

    -- product rows : -sum(a_pr * x_r) + s_p = 0
    for i, c in ipairs(constraints) do
        local row = new_row()
        local maxv = 0
        for _, v in pairs(c.equations) do
            if math.abs(v) > maxv then maxv = math.abs(v) end
        end
        if maxv > 0 then
            for r, v in pairs(c.equations) do
                local j = index[r]
                if j then
                    local a = v / maxv
                    row[j] = -a
                    weight[j] = weight[j] - surplus_penalty * a
                end
            end
        end
        row[n + i] = 1
        T[i], b[i], basis[i] = row, 0, n + i
    end

    -- bound rows : x_r + s = 1
    for k = 1, n do
        local i = m1 + k
        local row = new_row()
        row[k] = 1
        row[n + i] = 1
        T[i], b[i], basis[i] = row, 1, n + i
    end

    -- objective row (reduced costs)
    local z = {}
    for j = 1, cols do z[j] = 0 end
    for j = 1, n do z[j] = -math.max(weight[j], min_recipe_weight) end

    local eps = 1e-9
    local max_pivot = 50 * (rows + cols)
    local bland_threshold = 3 * rows
    local pivot_count = 0
    local stop_reason = "max_pivot"
    for _ = 1, max_pivot do
        local enter
        if pivot_count < bland_threshold then
            -- Dantzig's rule (steepest reduced cost) for fast convergence
            local min_z = -eps
            for j = 1, cols do
                if z[j] < min_z then
                    min_z = z[j]
                    enter = j
                end
            end
        else
            -- Bland's rule fallback to guarantee no cycling on degenerate pivots
            for j = 1, cols do
                if z[j] < -eps then
                    enter = j
                    break
                end
            end
        end
        if not enter then
            stop_reason = "optimal"
            break
        end

        local leave, best
        for i = 1, rows do
            local a = T[i][enter]
            if a > eps then
                local ratio = b[i] / a
                if not best or ratio < best - eps or
                    (math.abs(ratio - best) <= eps and basis[i] < basis[leave]) then
                    best = ratio
                    leave = i
                end
            end
        end
        if not leave then
            return nil
        end -- unbounded: cannot happen (x <= 1)
        pivot_count = pivot_count + 1

        local prow = T[leave]
        local pv = prow[enter]
        local nz_cols = {}
        local nz_count = 0
        for j = 1, cols do
            local v = prow[j]
            if v ~= 0 then
                v = v / pv
                prow[j] = v
                nz_count = nz_count + 1
                nz_cols[nz_count] = j
            end
        end
        b[leave] = b[leave] / pv
        local b_leave = b[leave]
        for i = 1, rows do
            if i ~= leave then
                local row = T[i]
                local f = row[enter]
                if f ~= 0 then
                    for k = 1, nz_count do
                        local j = nz_cols[k]
                        row[j] = row[j] - f * prow[j]
                    end
                    b[i] = b[i] - f * b_leave
                end
            end
        end
        local f = z[enter]
        if f ~= 0 then
            for k = 1, nz_count do
                local j = nz_cols[k]
                z[j] = z[j] - f * prow[j]
            end
        end
        basis[leave] = enter
    end

    local values = {}
    for j = 1, n do values[recipe_names[j]] = 0 end
    for i = 1, rows do
        local j = basis[i]
        if j <= n then
            local v = b[i]
            if v < 0.00001 then v = 0 elseif v > 1 then v = 1 end
            values[recipe_names[j]] = v
        end
    end

    -- products whose constraint has been relaxed (surplus)
    local surplus = {}
    for _, c in ipairs(constraints) do
        local s, produced = 0, 0
        for r, v in pairs(c.equations) do
            local x = values[r] or 0
            s = s + v * x
            if v > 0 then produced = produced + v * x end
        end
        if produced > 0 and s > 0.001 * produced then
            surplus[c.name] = s
        end
    end
    local shadow_prices = {}
    for i, c in ipairs(constraints) do
        local sp = z[n + i]
        if sp > eps then
            shadow_prices[c.name] = sp
        end
    end
    return values, surplus, shadow_prices
end

---@param constraints {name:string, equations:table<string, number>}[]
---@param max_iter integer
---@return boolean success
---@return table<string, number> var_values
---@return integer iter
---@return boolean need_pass2
local function solve_exact(constraints, max_iter)
    if #constraints == 0 then
        return true, {}, 1, false
    end
    local equations = {}
    for _, c in ipairs(constraints) do
        local copy = {}
        for n, v in pairs(c.equations) do
            copy[n] = v
        end
        table.insert(equations, copy)
    end

    local function trim(v) return math.abs(v) > 1e-7 and v or nil end

    local iter = 1
    ---@type { [string]: boolean }
    local negative_values = {}
    while true do
        local eq_var_names = {}
        local name_map = {}
        for i = 1, #equations do
            ---@type table<string, number>
            local pivot_eq = equations[i]

            -- find pivot
            local pivot_var, pivot_value
            for var_name, value in pairs(pivot_eq) do
                if value ~= 0 and not name_map[var_name] then
                    if not pivot_value then
                        pivot_var = var_name
                        pivot_value = value
                    elseif math.abs(value) > math.abs(pivot_value) then
                        pivot_var = var_name
                        pivot_value = value
                    end
                end
            end
            if not pivot_value then goto next_eq end

            eq_var_names[i] = pivot_var
            name_map[pivot_var] = true
            for n, v in pairs(pivot_eq) do
                pivot_eq[n] = v / pivot_value
            end

            for j = i + 1, #equations do
                local eq_line = equations[j]
                local line_pivot = eq_line[pivot_var]
                if line_pivot then
                    for n, v in pairs(pivot_eq) do
                        eq_line[n] = trim((eq_line[n] or 0) - line_pivot * v)
                    end
                end
            end

            ::next_eq::
        end

        local new_equations = {}
        local new_var_names = {}
        for i = 1, #equations do
            local eq = equations[i]
            if table_size(eq) > 0 and eq_var_names[i] then
                table.insert(new_equations, eq)
                table.insert(new_var_names, eq_var_names[i])
            end
        end
        equations = new_equations
        eq_var_names = new_var_names

        local var_values = {}
        local need_pass2 = false
        for i = #equations, 1, -1 do
            local eq = equations[i]

            if table_size(eq) == 1 then
                for n, _ in pairs(eq) do
                    if not var_values[n] then
                        var_values[n] = 0
                    elseif var_values[n] ~= 0 then
                        need_pass2 = true
                    end
                end
            else
                local var = eq_var_names[i]
                local value = 0
                for n, v in pairs(eq) do
                    if n ~= var then
                        local var_value = var_values[n]
                        if var_value then
                            value = value - var_value * v
                        end
                    end
                end
                for n, v in pairs(eq) do
                    if n ~= var then
                        local var_value = var_values[n]
                        if negative_values[n] then
                            var_value = 0
                            var_values[n] = 0
                        elseif not var_value then
                            if v > 0 then
                                local limit = value / v
                                if limit > 1 then
                                    var_value = 1
                                elseif math.abs(limit) >= 0.00001 then
                                    var_value = limit
                                else
                                    var_value = 0
                                end
                            else
                                var_value = 1
                            end
                            if var_value <= -0.00001 then
                                negative_values[n] = true
                                need_pass2 = true
                                var_value = 0
                            end
                            var_values[n] = var_value
                            value = value - var_value * v
                        end
                    end
                end
                if value < 0 and value > -0.00001 then
                    value = 0
                end
                var_values[var] = value
                if value > 1 then
                    local to_change = { [var] = true }
                    local need_process = true

                    while need_process do
                        need_process = false
                        for j = i, #equations do
                            for name, _ in pairs(equations[j]) do
                                if not to_change[name] then
                                    to_change[name] = true
                                    need_process = true
                                end
                            end
                        end
                    end
                    for name, _ in pairs(to_change) do
                        var_values[name] = var_values[name] / value
                    end
                elseif value < 0 then
                    need_pass2 = true
                    for k = i, #equations - 1 do
                        equations[k] = equations[k + 1]
                        eq_var_names[k] = eq_var_names[k + 1]
                    end
                    equations[#equations] = eq
                    eq_var_names[#equations] = var
                    break
                end
            end
        end

        iter = iter + 1
        if not need_pass2 then
            local all_null = true
            for _, v in pairs(var_values) do
                if math.abs(v) >= 0.001 then
                    all_null = false
                    break
                end
            end
            if all_null then
                need_pass2 = true
            end
        end

        if not need_pass2 or iter > max_iter then
            return (not need_pass2), var_values, iter, need_pass2
        end
    end
end

---@param vals table<string, number>
---@return integer active
---@return number total
local function score_solver_values(vals)
    local active, total = 0, 0
    for _, v in pairs(vals) do
        if v >= 0.001 then
            active = active + 1
            total = total + v
        end
    end
    return active, total
end

---@param constraints {name:string, equations:table<string, number>}[]
---@param excluded table<string, boolean>
---@return {name:string, equations:table<string, number>}[]
local function filter_solver_constraints(constraints, excluded)
    local filtered = {}
    for _, c in ipairs(constraints) do
        if not excluded[c.name] then
            table.insert(filtered, c)
        end
    end
    return filtered
end

---@param eqs table<string, number>
---@return boolean
local function has_producer_and_consumer(eqs)
    local maxv = 0
    for _, v in pairs(eqs) do
        if math.abs(v) > maxv then maxv = math.abs(v) end
    end
    local eps = maxv * 0.000001
    local has_pos, has_neg = false, false
    for _, v in pairs(eqs) do
        if v > eps then
            has_pos = true
        elseif v < -eps then
            has_neg = true
        end
    end
    return has_pos and has_neg
end

---@param factory Factory
---@param var_values table<string, number>
---@param products table<string, ProductNode>
---@param relaxed_constraints {name:string, equations:table<string, number>}[]
---@param relaxed_set table<string, boolean>?
---@param best_surplus table<string, number>?
---@param need_pass2 boolean
---@param iter integer?
---@param max_iter integer?
local function apply_solver_result(factory, var_values, products, relaxed_constraints, relaxed_set, best_surplus, need_pass2, iter, max_iter)
    factory.var_values = var_values

    if best_surplus or (relaxed_set and next(relaxed_set)) then
        local final_relaxed = {}
        if best_surplus then
            for pname, s in pairs(best_surplus) do
                final_relaxed[pname] = s
            end
        end
        if relaxed_set then
            for _, c in ipairs(relaxed_constraints) do
                if relaxed_set[c.name] then
                    local net = 0
                    for r, v in pairs(c.equations) do
                        net = net + v * (var_values[r] or 0)
                    end
                    final_relaxed[c.name] = net
                end
            end
        end
        factory.relaxed_products = final_relaxed
    else
        factory.relaxed_products = nil
    end

    -- Intermediates that are both produced and consumed but only have a single equation
    -- (or no opposing producer/consumer) cannot be balanced internally and are implicitly relaxed.
    for _, product in pairs(products) do
        if product.output and product.input and
            not (factory.free_products and factory.free_products[product.name]) and
            (table_size(product.equations) == 1 or not has_producer_and_consumer(product.equations)) then
            local net, scale = 0, 0
            for r, v in pairs(product.equations) do
                local x = var_values[r] or 0
                net = net + v * x
                scale = scale + math.abs(v) * x
            end
            if scale > 0 and math.abs(net) > 0.001 * scale then
                factory.relaxed_products = factory.relaxed_products or {}
                factory.relaxed_products[product.name] = net
            end
        end
    end

    local has_negative = false
    for _, v in pairs(var_values) do
        if v < 0 then
            has_negative = true
            break
        end
    end
    if has_negative then
        local neg_parts = {}
        for k, v in pairs(var_values) do
            if v < 0 then
                table.insert(neg_parts, k .. "=" .. tostring(v))
            end
        end
        local eq_parts = {}
        for _, c in ipairs(relaxed_constraints) do
            local terms = {}
            for r, v in pairs(c.equations) do
                table.insert(terms, r .. ":" .. tostring(v))
            end
            table.insert(eq_parts, c.name .. "{" .. table.concat(terms, ", ") .. "}")
        end
        log("[factory_analyzer] Negative solver value detected! iter=" .. tostring(iter) ..
            "/" .. tostring(max_iter) ..
            " need_pass2=" .. tostring(need_pass2) ..
            " relaxed=" .. tostring(factory.relaxed_products ~= nil) ..
            " neg=[" .. table.concat(neg_parts, ", ") .. "]" ..
            " constraints=[" .. table.concat(eq_parts, "; ") .. "]")
    end

    local ingredient_map = {}
    local product_map = {}
    for _, machine in pairs(factory.machine_map) do
        local solver_key = machine.solver_key or machine.recipe_name
        if solver_key then
            local usage = var_values[solver_key]
            if usage then machine.usage = usage end
            for ingredient, count in pairs(machine.ingredients) do
                ingredient_map[ingredient] = (ingredient_map[ingredient] or 0) +
                    count * machine.theorical_craft_s * machine.usage
            end
            for product, count in pairs(machine.products) do
                product_map[product] = (product_map[product] or 0) +
                    count * machine.produced_craft_s * machine.usage
            end
        end
    end

    local usage_map = {}
    for n, count in pairs(product_map) do
        local full_count = factory.theorical_product_map[n]
        if full_count and full_count > 0 then
            usage_map[n] = count / full_count
        end
    end

    factory.theorical_ingredient_map = ingredient_map
    factory.theorical_product_map = product_map
    factory.usage_map = usage_map
    factory.solver_failure = need_pass2
end

---@param factory Factory
function Production.reapply_solver_state(factory)
    local st = factory.solver_state
    if not st or not st.best_values then return end
    apply_solver_result(factory, st.best_values, st.products, st.relaxed_constraints,
        st.relaxed_set, st.best_surplus, st.need_pass2, st.iter, st.max_iter)
end

---@param factory Factory
function Production.solve(factory)
    -- if true then return end
    factory.usage_map = nil
    factory.relaxed_products = nil
    factory.solver_state = nil

    ---@type table<string, ProductNode>
    local products = {}
    local recipes = {}

    ---@param product_name string
    ---@return ProductNode
    local function get_product(product_name)
        local product = products[product_name]
        if not product then
            product = { name = product_name, equations = {}, recipes = {} }
            products[product_name] = product
        end
        return product
    end

    for _, machine in pairs(factory.machine_map) do
        local solver_key = machine.solver_key or machine.recipe_name
        if solver_key then
            if not recipes[solver_key] then
                recipes[solver_key] = { name = solver_key }
            end
            for ingredient_name, count in pairs(machine.ingredients) do
                local product = get_product(ingredient_name)
                product.equations[solver_key] = (product.equations[solver_key] or 0) -
                    machine.theorical_craft_s * count
                product.input = true
            end
            for product_name, count in pairs(machine.products) do
                local product = get_product(product_name)
                product.equations[solver_key] = (product.equations[solver_key] or 0) + machine.produced_craft_s * count
                product.output = true
                product.recipes[solver_key] = true
            end
        end
    end

    ---@type table<string, number>[]
    local equations = {}
    local product_names = {}

    for _, product in pairs(products) do
        if product.output then
            if product.input then
                if table_size(product.equations) > 1 and
                    not factory.free_products[product.name] and
                    has_producer_and_consumer(product.equations) then
                    table.insert(equations, product.equations)
                    table.insert(product_names, product.name)
                end
            end
        end
    end

    -- Copy of constraints for relaxed solver (gauss elimination modifies equations)
    local relaxed_constraints = {}
    for i, eq in ipairs(equations) do
        local copy = {}
        for n, v in pairs(eq) do copy[n] = v end
        table.insert(relaxed_constraints, { name = product_names[i], equations = copy })
    end
    local recipe_names = {}
    for name, _ in pairs(recipes) do table.insert(recipe_names, name) end
    table.sort(recipe_names)

    if #recipe_names == 0 then
        factory.var_values = {}
        factory.usage_map = {}
        factory.solver_failure = false
        return
    end

    local max_iter = settings.global[commons.prefix .. "-solver_iteration"].value
    local ok, var_values, iter, need_pass2 = solve_exact(relaxed_constraints, max_iter)
    if ok then
        apply_solver_result(factory, var_values, products, relaxed_constraints, nil, nil, need_pass2, iter, max_iter)
        return
    end

    -- Exact resolution failed: compute an immediate initial relaxed solution, then refine incrementally
    local best_values, best_surplus, cur_shadow = solve_relaxed(recipe_names, relaxed_constraints)
    local init_values = best_values or var_values
    local init_need_pass2 = best_values == nil and need_pass2 or false
    apply_solver_result(factory, init_values, products, relaxed_constraints, nil, best_surplus, init_need_pass2, iter, max_iter)

    local max_drop_steps = (#relaxed_constraints > 40) and 10 or math.min(#relaxed_constraints, 16)
    local max_candidates_per_step = (#relaxed_constraints > 40) and 8 or 15
    if #relaxed_constraints > 0 and max_drop_steps > 0 then
        factory.solver_state = {
            phase = "exact",
            step = 1,
            max_steps = max_drop_steps,
            max_candidates = max_candidates_per_step,
            exact_idx = 1,
            rel_idx = 1,
            relaxed_constraints = relaxed_constraints,
            recipe_names = recipe_names,
            products = products,
            max_iter = max_iter,
            iter = iter,
            need_pass2 = init_need_pass2,
            relaxed_set = {},
            best_values = init_values,
            best_surplus = best_surplus,
            cur_shadow = cur_shadow
        }
    end
end

local exact_batch_size = 15

---@param factory Factory
---@return boolean updated
function Production.step_solver(factory)
    local st = factory.solver_state
    if not st then return false end

    local relaxed_constraints = st.relaxed_constraints
    local relaxed_set = st.relaxed_set

    if st.phase == "exact" then
        local total_c = #relaxed_constraints
        local end_idx = math.min(total_c, st.exact_idx + exact_batch_size - 1)
        for i = st.exact_idx, end_idx do
            local c = relaxed_constraints[i]
            if not relaxed_set[c.name] then
                relaxed_set[c.name] = true
                local sub = filter_solver_constraints(relaxed_constraints, relaxed_set)
                local ex_ok, ex_vals = solve_exact(sub, st.max_iter)
                if ex_ok then
                    local active, total = score_solver_values(ex_vals)
                    if not st.best_exact_active or active > st.best_exact_active or
                        (active == st.best_exact_active and total > st.best_exact_total + 1e-6) then
                        st.best_exact_name = c.name
                        st.best_exact_vals = ex_vals
                        st.best_exact_active = active
                        st.best_exact_total = total
                    end
                end
                relaxed_set[c.name] = nil
            end
        end

        st.exact_idx = end_idx + 1
        if st.exact_idx <= total_c then
            return false
        end

        if st.best_exact_name then
            relaxed_set[st.best_exact_name] = true
            apply_solver_result(factory, st.best_exact_vals, st.products, relaxed_constraints,
                relaxed_set, nil, false, st.iter, st.max_iter)
            compute_energy_map(factory)
            compute_pollution_map(factory)
            factory.solver_state = nil
            return true
        end

        -- Prepare relaxed candidates for this step
        if not st.cur_shadow or not next(st.cur_shadow) then
            apply_solver_result(factory, st.best_values, st.products, relaxed_constraints,
                relaxed_set, st.best_surplus, false, st.iter, st.max_iter)
            compute_energy_map(factory)
            compute_pollution_map(factory)
            factory.solver_state = nil
            return true
        end

        local candidates = {}
        for _, c in ipairs(relaxed_constraints) do
            local sp = not relaxed_set[c.name] and st.cur_shadow[c.name]
            if sp then
                table.insert(candidates, { c = c, sp = sp })
            end
        end
        if #candidates == 0 then
            apply_solver_result(factory, st.best_values, st.products, relaxed_constraints,
                relaxed_set, st.best_surplus, false, st.iter, st.max_iter)
            compute_energy_map(factory)
            compute_pollution_map(factory)
            factory.solver_state = nil
            return true
        end
        table.sort(candidates, function(a, b) return a.sp > b.sp end)

        st.candidates = candidates
        st.limit = math.min(#candidates, st.max_candidates)
        st.rel_idx = 1
        st.best_rel_name = nil
        st.best_rel_vals = nil
        st.best_rel_surp = nil
        st.best_rel_shadow = nil
        st.best_rel_active = nil
        st.best_rel_total = nil
        st.phase = "relaxed"
        return false
    end

    if st.phase == "relaxed" then
        local c = st.candidates[st.rel_idx].c
        relaxed_set[c.name] = true
        local sub = filter_solver_constraints(relaxed_constraints, relaxed_set)
        local r_vals, r_surp, r_shadow = solve_relaxed(st.recipe_names, sub)
        if r_vals then
            local active, total = score_solver_values(r_vals)
            if not st.best_rel_active or active > st.best_rel_active or
                (active == st.best_rel_active and total > st.best_rel_total + 1e-6) then
                st.best_rel_name = c.name
                st.best_rel_vals = r_vals
                st.best_rel_surp = r_surp
                st.best_rel_shadow = r_shadow
                st.best_rel_active = active
                st.best_rel_total = total
            end
        end
        relaxed_set[c.name] = nil

        st.rel_idx = st.rel_idx + 1
        if st.rel_idx <= st.limit then
            return false
        end

        if st.best_rel_name then
            relaxed_set[st.best_rel_name] = true
            st.best_values = st.best_rel_vals
            st.best_surplus = st.best_rel_surp
            st.cur_shadow = st.best_rel_shadow

            st.step = st.step + 1
            if st.step <= st.max_steps then
                st.phase = "exact"
                st.exact_idx = 1
                st.best_exact_name = nil
                st.best_exact_vals = nil
                st.best_exact_active = nil
                st.best_exact_total = nil
                return false
            else
                apply_solver_result(factory, st.best_values, st.products, relaxed_constraints,
                    relaxed_set, st.best_surplus, false, st.iter, st.max_iter)
                compute_energy_map(factory)
                compute_pollution_map(factory)
                factory.solver_state = nil
                return true
            end
        else
            apply_solver_result(factory, st.best_values, st.products, relaxed_constraints,
                relaxed_set, st.best_surplus, false, st.iter, st.max_iter)
            compute_energy_map(factory)
            compute_pollution_map(factory)
            factory.solver_state = nil
            return true
        end
    end

    factory.solver_state = nil
    return false
end

return Production
