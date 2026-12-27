local tools = require("scripts.tools")
local commons = require("scripts.commons")
local Production = require("scripts.production")

local debug = tools.debug
local prefix = commons.prefix

local name_w = commons.name_w
local value_w = commons.value_w
local status_w = commons.status_w
local button_with = commons.button_with

local get_product_name = commons.get_product_name
local get_consumed_numbers = commons.get_consumed_numbers
local get_produced_numbers = commons.get_produced_numbers

local ProductPanel = {}

---@param value number
---@return string
local function format_bonus(value)
    local pct = value * 100
    if math.abs(pct) < 0.05 then
        return "0%"
    end
    local s = string.format("%+.1f", pct)
    s = string.gsub(s, "%.0$", "")
    return s .. "%"
end

local entity_capabilities = tools.entity_capabilities

---@param entity LuaEntity?
---@return LocalisedString?
local function build_machine_tooltip(entity)
    if not (entity and entity.valid) then return nil end
    local caps = entity_capabilities[entity.type]
    if not caps or not (caps.productivity_bonus or caps.speed_bonus or caps.effects) then return nil end

    local prod = caps.productivity_bonus and entity.productivity_bonus or 0
    local speed = caps.speed_bonus and entity.speed_bonus or 0
    local cons = caps.consumption_bonus and entity.consumption_bonus or 0
    local qual = (caps.effects and entity.effects and entity.effects.quality or 0) / 10
    return {
        prefix .. ".machine_bonus_tooltip",
        format_bonus(prod),
        format_bonus(speed),
        format_bonus(cons),
        format_bonus(qual)
    }
end

---@param inv LuaInventory?
---@return { name: string, quality: string, count: integer, key: string }[]
---@return string
local function collect_inventory_modules(inv)
    if not (inv and inv.valid) then
        return {}, ""
    end
    local map = {}
    local list = {}
    for i = 1, #inv do
        local stack = inv[i]
        if stack.valid_for_read then
            local name = stack.name
            local quality = stack.quality and stack.quality.name or "normal"
            local key = name .. "/" .. quality
            local entry = map[key]
            if not entry then
                entry = { name = name, quality = quality, count = 0, key = key }
                map[key] = entry
                table.insert(list, entry)
            end
            entry.count = entry.count + stack.count
        end
    end
    table.sort(list, function(a, b) return a.key < b.key end)
    local parts = {}
    for _, entry in ipairs(list) do
        table.insert(parts, entry.key .. ":" .. entry.count)
    end
    return list, table.concat(parts, ",")
end

---@param flow LuaGuiElement
---@param elem_type "item-with-quality" | "entity-with-quality"
---@param name string
---@param quality string
---@param count integer
---@return LuaGuiElement
local function add_elem_with_count(flow, elem_type, name, quality, count)
    local b = flow.add {
        type = "choose-elem-button",
        elem_type = elem_type,
        locked = true,
        style = prefix .. "_button_default"
    }
    b.elem_value = { name = name, quality = quality }
    b.add {
        type = "label",
        style = prefix .. "_count_label_bottom",
        caption = tostring(count),
        ignored_by_interaction = true
    }
    return b
end

---@param flow LuaGuiElement?
---@param machine Machine
local function update_modules_and_beacons(flow, machine)
    if not flow then return end
    local entity = machine.entity
    local caps = (entity and entity.valid) and entity_capabilities[entity.type] or nil
    if not caps or not (caps.modules or caps.beacons) then
        if flow.tags.signature ~= "" then
            flow.clear()
            flow.tags = { signature = "" }
        end
        return
    end

    local mod_inv = caps.modules and entity.get_module_inventory() or nil
    local machine_modules, machine_sig = collect_inventory_modules(mod_inv)

    local beacons = caps.beacons and entity.get_beacons() or nil
    local configs_map = {}
    local configs_list = {}
    if beacons then
        for _, beacon in ipairs(beacons) do
            if beacon.valid then
                local bname = beacon.name
                local bquality = beacon.quality and beacon.quality.name or "normal"
                local bcaps = entity_capabilities[beacon.type]
                local binv = (bcaps and bcaps.modules) and beacon.get_module_inventory() or nil
                local bmods, bmods_sig = collect_inventory_modules(binv)
                if #bmods > 0 then
                    local config_key = bname .. "/" .. bquality .. "|" .. bmods_sig
                    local config = configs_map[config_key]
                    if not config then
                        config = {
                            beacon_name = bname,
                            beacon_quality = bquality,
                            count = 0,
                            modules = bmods,
                            key = config_key
                        }
                        configs_map[config_key] = config
                        table.insert(configs_list, config)
                    end
                    config.count = config.count + 1
                end
            end
        end
    end
    table.sort(configs_list, function(a, b) return a.key < b.key end)

    local sig_parts = { machine_sig }
    for _, config in ipairs(configs_list) do
        table.insert(sig_parts, config.key .. "#" .. config.count)
    end
    local signature = table.concat(sig_parts, ";")
    if flow.tags.signature == signature then
        return
    end

    flow.clear()
    flow.tags = { signature = signature }

    for _, entry in ipairs(machine_modules) do
        add_elem_with_count(flow, "item-with-quality", entry.name, entry.quality, entry.count)
    end

    if #machine_modules > 0 and #configs_list > 0 then
        local sep = flow.add { type = "line", direction = "vertical" }
        sep.style.left_margin = 2
        sep.style.right_margin = 2
    end

    for idx, config in ipairs(configs_list) do
        local bb = add_elem_with_count(flow, "entity-with-quality", config.beacon_name, config.beacon_quality, config.count)
        if idx > 1 then
            bb.style.left_margin = 6
        end
        for _, mod in ipairs(config.modules) do
            add_elem_with_count(flow, "item-with-quality", mod.name, mod.quality, mod.count)
        end
    end
end

---@param inner_frame LuaGuiElement
---@param factory Factory
---@param product string
function ProductPanel.create(inner_frame, factory, product)
    inner_frame.clear()
    inner_frame.tags = { mode = "product", product = product }

    local solver = factory.solver
    local onlytheoric = factory.onlytheoric

    local product_panel = inner_frame.add {
        type = "table",
        direction = "vertical",
        column_count = 5 + (onlytheoric and 0 or 1) + ((solver or not onlytheoric) and 1 or 0),
        name = "product_table"
    }
    product_panel.vertical_centering = false
    product_panel.draw_horizontal_line_after_headers = true
    product_panel.draw_vertical_lines = true
    product_panel.style.horizontal_spacing = 8

    ---@param name string
    local function add_label(name, w)
        if not w then w = value_w end
        local element = product_panel.add {
            type = "label",
            caption = { prefix .. "." .. name }
        }

        element.style.minimal_width = w
        element.style.horizontal_align = "center"
    end

    -- machine
    product_panel.add { type = "label" }

    add_label("recipe")
    add_label("produced_rate")
    add_label("consumed_rate")
    if not onlytheoric then add_label("machine_status") end
    if solver or not onlytheoric then
        add_label("usage")
    end
    add_label("modules_beacons")

    local machines = Production.select_machines(factory, product)

    local function add_empty_slot_with_name(full_name)
        local flow = product_panel.add {
            type = "flow",
            name = full_name,
            direction = "horizontal"
        }
        flow.style.minimal_width = value_w

        local label

        if not onlytheoric then
            label = flow.add { type = "label", name = "real" }
            label.style.horizontal_align = "right"
            label.style.minimal_width = (value_w - 5) / 2
            label = flow.add { type = "label", caption = "/", name = "separator" }
        end
        label = flow.add { type = "label", name = "theorical" }
        if not onlytheoric then
            label.style.horizontal_align = "left"
            label.style.minimal_width = (value_w - 5) / 2
        else
            label.style.horizontal_align = "center"
            label.style.minimal_width = value_w
        end
        return flow
    end

    local function add_empty_slot(machine, field_name)
        local full_name = "m" .. machine.id .. "/" .. field_name
        return add_empty_slot_with_name(full_name)
    end

    local function add_usage(machine)
        local full_name = "m" .. machine.id .. "/usage"
        local label = product_panel.add {
            type = "label",
            name = full_name
        }
        label.style.minimal_width = value_w
        label.style.horizontal_align = "center"
    end

    local recipe_flow

    local function add_button(product, type, machine)
        local button = commons.add_product_button(recipe_flow, product, {
            style = prefix .. "_button_default",
            name = product .. "/" .. type
        })
        button.raise_hover_events = true
        button.tags = {
            product = product,
            recipe_element_type = type,
            machine = machine.id,
            name = product .. "/" .. type
        }
    end

    for _, machine in pairs(machines) do
        local proto = prototypes.entity[machine.name]
        if proto.items_to_place_this and #proto.items_to_place_this > 0 then
            local item = proto.items_to_place_this[1].name
            local label_flow = product_panel.add {
                type = "flow",
                direction = "horizontal",
                name = "label_flow_" .. machine.id
            }
            label_flow.style.vertical_align = "center"
            local remove_button = label_flow.add {
                type = "sprite-button",
                sprite = "utility/close",
                hovered_sprite = "utility/close_black",
                style = "tool_button_red",
                name = prefix .. "_remove_machine",
                mouse_button_filter = { "left" },
                tooltip = { prefix .. ".remove_machine_tooltip" }
            }
            remove_button.style.size = 20
            remove_button.style.padding = 2
            remove_button.style.right_margin = 2
            remove_button.tags = { id = machine.id }
            local machine_button = label_flow.add {
                type = "choose-elem-button",
                elem_type = "item",
                item = item,
                locked = true,
                style = prefix .. "_button_default",
                name = prefix .. "_machine",
                tooltip = build_machine_tooltip(machine.entity)
            }
            machine_button.tags = { id = machine.id }
            machine_button.style.right_margin = 2

            local recipe_button
            if machine.recipe_name and (string.match(machine.recipe_name, "^utility/") or string.match(machine.recipe_name, "^damage/")) then
                recipe_button = label_flow.add {
                    type = "sprite-button",
                    sprite = commons.get_sprite_name(machine.recipe_name),
                    style = prefix .. "_button_default"
                }
            else
                local recipe_spec = {
                    type = "choose-elem-button",
                    elem_type = "recipe",
                    locked = true,
                    style = prefix .. "_button_default"
                }
                if machine.recipe_name then
                    if prototypes.recipe[machine.recipe_name] then
                        if machine.recipe_quality and machine.recipe_quality ~= "normal" then
                            recipe_spec.elem_type = "recipe-with-quality"
                            recipe_button = label_flow.add(recipe_spec)
                            recipe_button.elem_value = { name = machine.recipe_name, quality = machine.recipe_quality }
                        else
                            recipe_spec.recipe = machine.recipe_name
                            recipe_button = label_flow.add(recipe_spec)
                        end
                    else
                        local item_name = string.match(machine.recipe_name, "^item/(.+)$")
                        local fluid_name = string.match(machine.recipe_name, "^fluid/(.+)$")
                        local tech_name = string.match(machine.recipe_name, "^technology/(.+)$")
                        if item_name and prototypes.item[item_name] then
                            recipe_spec.elem_type = "item"
                            recipe_spec.item = item_name
                        elseif fluid_name and prototypes.fluid[fluid_name] then
                            recipe_spec.elem_type = "fluid"
                            recipe_spec.fluid = fluid_name
                        elseif tech_name and prototypes.technology[tech_name] then
                            recipe_spec.elem_type = "technology"
                            recipe_spec.technology = tech_name
                        end
                        recipe_button = label_flow.add(recipe_spec)
                    end
                else
                    recipe_button = label_flow.add(recipe_spec)
                end
            end
            recipe_button.style.right_margin = 10

            recipe_flow = product_panel.add {
                type = "flow",
                direction = "horizontal",
                name = "recipe_flow_" .. machine.id
            }
            for n, count in pairs(machine.ingredients) do
                add_button(n, "consumed", machine)
            end

            recipe_flow.add { type = "label", caption = " -> " }

            if machine.product_infos and #machine.product_infos > 0 then
                local seen = {}
                for _, info in ipairs(machine.product_infos) do
                    local key = info.key or commons.make_product_key(info.type, info.name, info.quality)
                    if machine.products[key] and not seen[key] then
                        seen[key] = true
                        add_button(key, "produced", machine)
                    end
                end
            else
                for n, count in pairs(machine.products) do
                    add_button(n, "produced", machine)
                end
            end

            add_empty_slot(machine, "produced")
            add_empty_slot(machine, "consumed")

            if not onlytheoric then
                local status_label = product_panel.add {
                    type = "label",
                    caption = "",
                    name = "m" .. machine.id .. "/status"
                }
                status_label.style.horizontal_align = "center"
                status_label.style.minimal_width = status_w
            end

            if solver or not onlytheoric then
                add_usage(machine)
            end

            local modules_flow = product_panel.add {
                type = "flow",
                direction = "horizontal",
                name = "m" .. machine.id .. "/modules"
            }
            update_modules_and_beacons(modules_flow, machine)
        end
    end

    -- name
    product_panel.add { type = "label", caption = { prefix .. ".total" } }
    -- recipe
    product_panel.add { type = "empty-widget" }

    add_empty_slot_with_name("total_produced")
    add_empty_slot_with_name("total_consumed")
end

local status_names = {}
for name, value in pairs(defines.entity_status) do status_names[value] = name end

local status_colors = {}
local green = { 0, 1, 0, 1 }
local red = { 1, 0, 0, 1 }
local orange = { 1, 0.5, 0, 1 }
local yellow = { 1, 1, 0, 1 }
local white = { 1, 1, 1, 1 }

local function set_status_color(key, color)
    local id = defines.entity_status[key]
    if id then status_colors[id] = color end
end

set_status_color("working", green)
set_status_color("normal", green)
set_status_color("charging", green)
set_status_color("discharging", green)
set_status_color("fully_charged", green)
set_status_color("preparing_rocket_for_launch", green)
set_status_color("launching_rocket", green)

set_status_color("no_power", red)
set_status_color("low_power", red)
set_status_color("no_fuel", red)
set_status_color("no_food", red)
set_status_color("no_nutrients", red)
set_status_color("disabled_by_script", red)
set_status_color("disabled_by_control_behavior", red)
set_status_color("disabled", red)
set_status_color("marked_for_deconstruction", red)
set_status_color("not_plugged_in_electric_network", red)
set_status_color("broken", red)
set_status_color("frozen", red)
set_status_color("pipeline_overextended", red)
set_status_color("input_fluid_too_cold", red)
set_status_color("input_fluid_too_hot", red)
set_status_color("recipe_not_researched", red)

set_status_color("no_recipe", white)
set_status_color("no_research_in_progress", white)
set_status_color("paused", white)
set_status_color("turned_off_during_daytime", white)
set_status_color("waiting_for_plants_to_grow", white)

set_status_color("no_ingredients", orange)
set_status_color("no_minable_resources", orange)
set_status_color("fluid_ingredient_shortage", orange)
set_status_color("no_input_fluid", orange)
set_status_color("low_input_fluid", orange)
set_status_color("low_temperature", orange)
set_status_color("item_ingredient_shortage", orange)
set_status_color("missing_required_fluid", orange)
set_status_color("missing_science_packs", orange)
set_status_color("waiting_for_source_items", orange)
set_status_color("waiting_for_more_items", orange)
set_status_color("no_spot_seedable_by_inputs", orange)

set_status_color("full_output", yellow)
set_status_color("not_enough_space_in_output", yellow)
set_status_color("full_burnt_result_output", yellow)
set_status_color("fluid_production_overload", yellow)
set_status_color("waiting_for_space_in_destination", yellow)
set_status_color("waiting_to_launch_rocket", yellow)
set_status_color("waiting_for_space_in_platform_hub", yellow)

---@param inner_frame LuaGuiElement
---@param factory Factory
function ProductPanel.update(inner_frame, factory)
    local solver = factory.solver
    local onlytheoric = factory.onlytheoric

    local product = inner_frame.tags.product --[[@as string]]
    local machines = Production.select_machines(factory, product)
    local product_table = tools.get_child(inner_frame, "product_table")
    ---@cast product_table -nil

    local unit_suffix = commons.get_rate_unit(product, factory.unit_label)

    local function set_label_rate(machine, field_name, real, theorical)
        local full_name = "m" .. machine.id .. "/" .. field_name
        local element = product_table[full_name]
        real = real * factory.unit_coef
        theorical = theorical * factory.unit_coef
        commons.set_element_values(element, real, theorical, unit_suffix)
        return element
    end

    local theorical_consumed = 0
    local real_consumed = 0
    local theorical_produced = 0
    local real_produced = 0

    ---@param machine Machine
    local function set_product(machine)
        local real, theorical = get_consumed_numbers(machine, product)
        theorical = theorical * machine.usage
        set_label_rate(machine, "consumed", real, theorical)
        theorical_consumed = theorical_consumed + theorical
        real_consumed = real_consumed + real

        real, theorical = get_produced_numbers(machine, product)
        theorical = theorical * machine.usage
        local t_product_base = machine.products[product]
        set_label_rate(machine, "produced", real, theorical)
        theorical_produced = theorical_produced + theorical
        real_produced = real_produced + real

        local status = machine.entity.status
        local element = product_table["m" .. machine.id .. "/status"]
        if element then
            local color = status_colors[status]
            if not color then color = { 1, 1, 1, 1 } end
            local status_name = status_names[status]
            element.caption = { prefix .. "_status." .. status_name }
            element.style.font_color = color
        end

        if not onlytheoric then
            if machine.missing_product then
                local recipe_flow = product_table["recipe_flow_" .. machine.id]
                local button = recipe_flow[machine.missing_product ..
                "/consumed"]
                if button then
                    button.style = prefix .. "_button_missing"
                end
                machine.previous_missing_product = machine.missing_product
            elseif machine.previous_missing_product then
                local recipe_flow = product_table["recipe_flow_" .. machine.id]
                local button = recipe_flow[machine.previous_missing_product .. "/consumed"]
                button.style = prefix .. "_button_default"
                machine.previous_missing_product = nil
            end

            if machine.full_output_product then
                local recipe_flow = product_table["recipe_flow_" .. machine.id]
                local button = recipe_flow[machine.full_output_product .. "/produced"]
                if button then
                    button.style = prefix .. "_button_missing"
                end
                machine.previous_full_output_product = machine.full_output_product
            elseif machine.previous_full_output_product then
                local recipe_flow = product_table["recipe_flow_" .. machine.id]
                local button = recipe_flow[machine.previous_full_output_product .. "/produced"]
                button.style = prefix .. "_button_default"
                machine.previous_full_output_product = nil
            end
        end

        if solver or not onlytheoric then
            local field_name = "m" .. machine.id .. "/usage"
            local usage_label = product_table[field_name]
            if usage_label then
                local usage
                if onlytheoric then
                    usage = machine.usage
                elseif solver then
                    usage = machine.craft_per_s / machine.produced_craft_s / machine.usage
                else
                    usage = machine.craft_per_s / machine.produced_craft_s
                end
                usage_label.caption = string.format("%.1f", usage * 100) .. " %"
            end
        end

        local label_flow = product_table["label_flow_" .. machine.id]
        if label_flow then
            local machine_button = label_flow[prefix .. "_machine"]
            if machine_button then
                machine_button.tooltip = build_machine_tooltip(machine.entity)
            end
        end

        update_modules_and_beacons(product_table["m" .. machine.id .. "/modules"], machine)
    end
    for _, machine in pairs(machines) do set_product(machine) end

    commons.set_element_values(product_table["total_consumed"], real_consumed,
        theorical_consumed, unit_suffix)
    commons.set_element_values(product_table["total_produced"], real_produced,
        theorical_produced, unit_suffix)
end

return ProductPanel
