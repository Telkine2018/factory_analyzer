local tools = require("scripts.tools")
local commons = require("scripts.commons")

local Production = {}

local production_update_rate = 120

local use_temperature = false

---@param proto LuaEntityPrototype
---@param entity LuaEntity?
---@return string?
local function get_energy_key(proto, entity)
    if proto.fluid_energy_source_prototype then
        local fluid_source = proto.fluid_energy_source_prototype
        local filter = fluid_source.fluid_box and fluid_source.fluid_box.filter
        if filter then
            return "fluid/" .. filter.name
        end
        return "fluid"
    elseif proto.burner_prototype then
        if entity and entity.valid then
            local burner = entity.burner
            if burner then
                local currently_burning = burner.currently_burning
                if currently_burning and currently_burning.name then
                    return "item/" .. currently_burning.name.name
                end
                local inv = burner.inventory
                if inv and inv.valid then
                    for i = 1, #inv do
                        local stack = inv[i]
                        if stack.valid_for_read then
                            return "item/" .. stack.name
                        end
                    end
                end
            end
        end
        local burner_proto = proto.burner_prototype
        local categories = {}
        if burner_proto.fuel_categories then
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

---@param entity LuaEntity
---@return string?
---@return number
local function get_machine_energy(entity)
    local proto = entity.prototype
    local energy_key = get_energy_key(proto, entity)
    if not energy_key then return nil, 0 end
    local energy_usage = proto.get_max_energy_usage(entity.quality)
    local consumption = math.max(-0.8, entity.consumption_bonus)
    return energy_key, energy_usage * (1 + consumption) * 60
end

---@param factory Factory
local function compute_energy_map(factory)
    local energy_map = {}
    for _, machine in pairs(factory.machines) do
        local entity = machine.entity
        if entity.valid and machine.recipe_name then
            local energy_key, energy = get_machine_energy(entity)
            if energy_key and energy > 0 then
                energy = energy * (machine.usage or 1)
                energy_map[energy_key] = (energy_map[energy_key] or 0) + energy
            end
        end
    end
    factory.energy_map = energy_map
end

---@param factory Factory
---@param entity LuaEntity
---@return Machine
function Production.add_machine(factory, entity)
    local machine = {
        entity = entity,
        type = entity.type,
        name = entity.name,
        id = entity.unit_number,
        products = {},
        productivity = 1,
        reqenergy = 0,
        ingredients = {},
        recipe_name = ''
    }
    factory.machine_map[entity.unit_number] = machine
    factory.structure_change = true
    return machine
end

local transport_drone_prefix = "transport-drones"

local black_list_subgroups = { ["transport-drones"] = true }

---@param entity LuaEntity
---@return LuaRecipe?
local function get_recipe(entity)
    local recipe = entity.get_recipe()
    if not recipe and entity.type == "furnace" then
        local precipe = entity.previous_recipe
        if precipe then
            recipe = precipe.name
        end
    end
    return recipe
end

Production.get_recipe = get_recipe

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
        if entity.valid and
            not black_list_subgroups[entity.prototype.subgroup.name] then
            ---@type Machine
            local machine = machine_map[entity.unit_number]
            if not machine then
                machine = Production.add_machine(factory, entity)
            end
            table.insert(machines, machine)
            machine.usage = 1

            local previous_recipe = machine.recipe_name
            machine.recipe_name = nil
            if machine.type == "assembling-machine" or machine.type == "furnace" then
                local recipe = get_recipe(entity)
                machine.theorical_craft_s = 0
                if recipe and recipe.products then
                    if #recipe.products == 1 then
                        local product = recipe.products[1]
                        if product.independent_probability == 0 then
                            goto skip_voider
                        end
                    end

                    machine.theorical_craft_s = ((120 / recipe.energy) * entity.crafting_speed) / 120
                    machine.recipe_name = recipe.name

                    local productivity_bonus = entity.productivity_bonus
                    if machine.type == "assembling-machine" then
                        productivity_bonus = productivity_bonus + recipe.productivity_bonus
                    end
                    machine.productivity = productivity_bonus + 1

                    local theorical_craft_s = machine.theorical_craft_s
                    machine.produced_craft_s = theorical_craft_s + productivity_bonus * theorical_craft_s

                    local ingredients = {}
                    machine.ingredients_info = {}
                    for _, ingredient in ipairs(recipe.ingredients) do
                        local amount = ingredient.amount
                        local type = ingredient.type
                        local product_name = type .. "/" .. ingredient.name
                        local maximum_temperature
                        local minimum_temperature
                        if use_temperature and type == "fluid" then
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

                        ingredients[product_name] = amount
                        table.insert(machine.ingredients_info, {
                            name = ingredient.name,
                            type = ingredient.type,
                            amount = amount,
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
                    if #recipe.products <= 1 then
                        machine.first_product_name = nil
                    end
                    machine.products = products
                end
                machine.energy_usage = entity.prototype.energy_usage
                machine.reqenergy = machine.energy_usage * (1 + entity.consumption_bonus)
                ::skip_voider::
            elseif machine.type == "mining-drill" then
                local prototype = entity.prototype
                local productivity_bonus = entity.productivity_bonus
                local speed_bonus = entity.speed_bonus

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
                machine.theorical_craft_s = 0
                machine.craft_per_s = 0
                machine.product_infos = {}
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
                                mining_time = mineable_properties.mining_time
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
                    local drill_multiplier = (prototype.mining_speed * (speed_bonus + 1))

                    for _, resource_data in pairs(resources) do
                        local resource_multiplier = ((drill_multiplier / resource_data.mining_time) * (resource_data.occurrences / num_resource_entities))
                        local product_per_second
                        product_per_second = resource_multiplier
                        machine.theorical_craft_s = product_per_second

                        for _, product in pairs(resource_data.products or {}) do
                            local amount = product.amount
                            if not amount then
                                amount = (product.amount_max + product.amount_min) / 2
                            end
                            local pmax = (product.shared_probability and product.shared_probability.max) or 1
                            amount = amount * (product.independent_probability or 1) * pmax

                            local name = product.type .. "/" .. product.name
                            machine.products[name] = amount

                            table.insert(machine.product_infos, {
                                name = product.name,
                                type = product.type,
                                amount = amount
                            })

                            local old_count = product_map[name] or 0
                            product_map[name] = old_count + amount * product_per_second * machine.productivity
                        end
                    end
                end

                if (machine.product_infos and #machine.product_infos > 0) then
                    machine.recipe_name = machine.product_infos[1].type .. "/" .. machine.product_infos[1].name
                end

                machine.energy_usage = entity.prototype.energy_usage
                machine.reqenergy = machine.energy_usage * (1 + entity.consumption_bonus)
                machine.produced_craft_s = machine.theorical_craft_s * (machine.productivity or 1)
                machine.first_product_count = 1
            elseif machine.type == "lab" then
                local prototype = entity.prototype
                local current_research = entity.force.current_research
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
                    local base_speed = prototype.get_researching_speed(entity.quality) or 1
                    local speed_multiplier = math.max(0.2, 1 + entity.speed_bonus) * (1 + entity.force.laboratory_speed_modifier)
                    local effective_speed = base_speed * speed_multiplier
                    local unit_time_s = current_research.research_unit_energy / 60

                    machine.theorical_craft_s = effective_speed / unit_time_s
                    machine.recipe_name = "technology/" .. current_research.name

                    local productivity_bonus = entity.productivity_bonus + entity.force.laboratory_productivity_bonus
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
                end

                machine.energy_usage = prototype.get_max_energy_usage(entity.quality)
                machine.reqenergy = machine.energy_usage * (1 + math.max(-0.8, entity.consumption_bonus))
            end
            if previous_recipe ~= machine.recipe_name then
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
    if factory.solver then Production.solve(factory) end
    compute_energy_map(factory)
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

    local real_product_map, real_ingredient_map, energy_map, real_energy_map
    real_product_map = {}
    real_ingredient_map = {}
    energy_map = {}
    real_energy_map = {}
    factory.real_product_map = real_product_map
    factory.real_ingredient_map = real_ingredient_map
    factory.energy_map = energy_map
    factory.real_energy_map = real_energy_map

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
            if machine.type == "assembling-machine" or machine.type == "furnace" then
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
                    local recipe = get_recipe(entity)
                    if recipe then
                        local ingredients = recipe.ingredients
                        local inv = entity.get_inventory(defines.inventory.crafter_input)
                        ---@cast inv -nil
                        local index = 1
                        for _, ingredient in pairs(ingredients) do
                            if ingredient.type == "item" then
                                if inv[index].count < ingredient.amount then
                                    machine.missing_product = "item/" ..
                                        ingredient.name
                                    break
                                end
                                index = index + 1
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
                    local recipe = get_recipe(entity)
                    if recipe then
                        local output_inv = entity.get_output_inventory()
                        ---@cast output_inv -nil
                        local products = recipe.products
                        local item_index = 1
                        for _, product in pairs(products) do
                            if product.type == "item" then
                                local count = output_inv[item_index].count
                                local amount = product.amount
                                if not amount then
                                    amount = (product.amount_min + product.amount_max) / 2
                                end
                                if count > 0 and (count >= 4 * amount or count >= prototypes.item[product.name].stack_size) then
                                    machine.full_output_product = "item/" .. product.name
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

                local max_energy_usage = entity.prototype.get_max_energy_usage(entity.quality)
                machine.reqenergy = max_energy_usage * (1 + math.max(-0.8, entity.consumption_bonus))
                local usage = 0
                if machine.reqenergy > 0 then
                    usage = math.min(machine.reqenergy, energy) / machine.reqenergy
                elseif status == defines.entity_status.working then
                    usage = 1
                end
                craft_per_s = machine.produced_craft_s * usage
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
            local energy_key, max_energy = get_machine_energy(entity)
            if energy_key and max_energy > 0 then
                local theorical_energy = max_energy * (machine.usage or 1)
                energy_map[energy_key] = (energy_map[energy_key] or 0) + theorical_energy
                if machine.produced_craft_s and machine.produced_craft_s > 0 then
                    local real_usage = math.max(0, math.min(1, craft_per_s / machine.produced_craft_s))
                    local real_energy = max_energy * real_usage
                    real_energy_map[energy_key] = (real_energy_map[energy_key] or 0) + real_energy
                end
            end
            if machine.products then
                for _, info in pairs(machine.product_infos) do
                    local name = info.type .. "/" .. info.name
                    local count = machine.products[name]
                    local amount = count * craft_per_s
                    real_product_map[name] = (real_product_map[name] or 0) + amount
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
    local pivot_count = 0
    local stop_reason = "max_pivot"
    for _ = 1, max_pivot do
        -- Bland's rule (no cycling: many rows are degenerate with b = 0)
        local enter
        for j = 1, cols do
            if z[j] < -eps then
                enter = j
                break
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
        for j = 1, cols do prow[j] = prow[j] / pv end
        b[leave] = b[leave] / pv
        for i = 1, rows do
            if i ~= leave then
                local f = T[i][enter]
                if f ~= 0 then
                    local row = T[i]
                    for j = 1, cols do row[j] = row[j] - f * prow[j] end
                    b[i] = b[i] - f * b[leave]
                end
            end
        end
        local f = z[enter]
        for j = 1, cols do z[j] = z[j] - f * prow[j] end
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
    return values, surplus
end

---@param factory Factory
function Production.solve(factory)
    -- if true then return end
    factory.usage_map = nil
    factory.relaxed_products = nil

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
        local recipe_name = machine.recipe_name
        if recipe_name then
            if not recipes[recipe_name] then
                recipes[recipe_name] = { name = recipe_name }
            end
            for ingredient_name, count in pairs(machine.ingredients) do
                local product = get_product(ingredient_name)
                product.equations[recipe_name] = (product.equations[recipe_name] or 0) -
                    machine.theorical_craft_s * count
                product.input = true
            end
            for product_name, count in pairs(machine.products) do
                local product = get_product(product_name)
                product.equations[recipe_name] = (product.equations[recipe_name] or 0) + machine.produced_craft_s * count
                product.output = true
                product.recipes[recipe_name] = true
            end
        end
    end

    ---@type table<string, number>[]
    local equations = {}
    local product_names = {}

    -- A constraint (production = consumption) is only meaningful if at least one recipe
    -- is a net producer and another one a net consumer of the product.
    -- Ex: asteroid crushing consumes 1 chunk and returns 0.2 chunk => net consumer only,
    -- the chunk is in fact a raw input and must not be constrained.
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

    local function trim(v) return math.abs(v) > 0.0001 and v or nil end

    local iter = 1
    local max_iter = settings.global[commons.prefix .. "-solver_iteration"].value

    ---@type { [string]:[boolean]}
    local negative_values = {}
    while (true) do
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
                for n, v in pairs(eq) do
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
                                    --elseif limit >= 0.00001 then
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
                ::skip::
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

        factory.var_values = var_values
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
        if need_pass2 and iter > max_iter then
            -- Exact resolution failed: relax constraints (allow surplus, never deficit)
            local relaxed_values, surplus = solve_relaxed(recipe_names, relaxed_constraints)
            if relaxed_values then
                var_values = relaxed_values
                factory.var_values = var_values
                factory.relaxed_products = surplus
                need_pass2 = false
            end
        end
        if not need_pass2 or iter > max_iter then
            local ingredient_map = {}
            local product_map = {}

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

            for _, machine in pairs(factory.machine_map) do
                local recipe_name = machine.recipe_name
                if recipe_name then
                    local usage = var_values[recipe_name]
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
            return
        end
    end
end

return Production
