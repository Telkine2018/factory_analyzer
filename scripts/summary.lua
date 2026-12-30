local luautil = require("__core__/lualib/util")
local tools = require("scripts.tools")
local commons = require("scripts.commons")
local Production = require("scripts.production")

local debug = tools.debug
local prefix = commons.prefix

local name_w = commons.name_w
local value_w = commons.value_w
local status_w = commons.status_w
local usage_w = 80
local button_with = commons.button_with

local get_product_name = commons.get_product_name

local Summary = {}
local header_color = { 0, 1, 1, 1 }

---@param btn LuaGuiElement
---@param is_free boolean
---@param is_relaxed boolean
local function update_unlink_button(btn, is_free, is_relaxed)
    if is_free then
        btn.style = "tool_button"
        btn.toggled = true
    elseif is_relaxed then
        btn.style = "tool_button_green"
        btn.toggled = false
    else
        btn.style = "tool_button"
        btn.toggled = false
    end
    btn.style.size = 24
end

---@param key string
---@return string?
---@return LocalisedString
local function get_energy_display(key)
    local item_name = string.match(key, "^item/(.+)$")
    local fluid_name = string.match(key, "^fluid/(.+)$")
    local burner_categories = string.match(key, "^burner/(.+)$")

    if item_name then
        local item_proto = prototypes.item[item_name]
        if item_proto then
            return "item/" .. item_name, item_proto.localised_name
        end
        return nil, item_name
    elseif fluid_name then
        local fluid_proto = prototypes.fluid[fluid_name]
        if fluid_proto then
            return "fluid/" .. fluid_name, fluid_proto.localised_name
        end
        return nil, fluid_name
    elseif burner_categories then
        ---@type LocalisedString[]
        local parts = {}
        for category in string.gmatch(burner_categories, "[^,]+") do
            local cat_proto = prototypes.fuel_category[category]
            table.insert(parts, cat_proto and cat_proto.localised_name or category)
        end
        if #parts == 1 then
            return "utility/fuel_icon", parts[1]
        elseif #parts > 1 then
            ---@type LocalisedString[]
            local combined = { "" }
            for i, part in ipairs(parts) do
                if i > 1 then
                    table.insert(combined, ", ")
                end
                table.insert(combined, part)
            end
            return "utility/fuel_icon", combined
        end
        return "utility/fuel_icon", { prefix .. ".energy_burner" }
    elseif key == "electric" then
        return "utility/electricity_icon", { prefix .. ".energy_electric" }
    elseif key == "heat" then
        return "utility/heat_icon", { prefix .. ".energy_heat" }
    elseif key == "fluid" then
        return nil, { prefix .. ".energy_fluid" }
    elseif key == "burner" then
        return "utility/fuel_icon", { prefix .. ".energy_burner" }
    elseif key == "void" then
        return nil, { prefix .. ".energy_void" }
    end
    return nil, key
end

---@param value number
---@return string
local function format_power(value)
    return luautil.format_number(math.floor(value + 0.5), true) .. "W"
end

---@param key string
---@return number?
local function get_energy_fuel_value(key)
    local item_name = string.match(key, "^item/(.+)$")
    if item_name then
        local item_proto = prototypes.item[item_name]
        if item_proto and item_proto.fuel_value and item_proto.fuel_value > 0 then
            return item_proto.fuel_value
        end
        return nil
    end
    local fluid_name = string.match(key, "^fluid/(.+)$")
    if fluid_name then
        local fluid_proto = prototypes.fluid[fluid_name]
        if fluid_proto and fluid_proto.fuel_value and fluid_proto.fuel_value > 0 then
            return fluid_proto.fuel_value
        end
        return nil
    end
    return nil
end

---@param value number
---@return string
local function format_quantity(value)
    return string.format("%.3f", value)
end

---@param fluid_source LuaFluidEnergySourcePrototype
---@param entity LuaEntity
---@param fluid_proto LuaFluidPrototype?
---@return LuaFluidPrototype?
---@return number?
local function get_fluid_temp_and_proto(fluid_source, entity, fluid_proto)
    if entity.type == "entity-ghost" then
        return fluid_proto, nil
    end
    local fluid_temp
    local _, _, etype = tools.get_effective_entity_info(entity)
    local caps = tools.entity_capabilities[etype]
    local fluidbox = (caps and caps.fluidbox) and tools.get_fluidbox(entity) or nil
    if fluidbox and #fluidbox > 0 then
        for i = 1, #fluidbox do
            local fluid = fluidbox[i]
            if fluid and (not fluid_proto or fluid.name == fluid_proto.name) then
                if not fluid_proto then
                    fluid_proto = prototypes.fluid[fluid.name]
                end
                fluid_temp = fluid.temperature
                break
            end
        end
    elseif caps and (caps.fluids_count or caps.fluidbox) then
        local ok, count = pcall(function() return entity.fluids_count end)
        if ok and count and count > 0 then
            for i = 1, count do
                local fluid = entity.get_fluid(i)
                if fluid and (not fluid_proto or fluid.name == fluid_proto.name) then
                    if not fluid_proto then
                        fluid_proto = prototypes.fluid[fluid.name]
                    end
                    fluid_temp = fluid.temperature
                    break
                end
            end
        end
    end
    if fluid_temp and fluid_source.maximum_temperature then
        fluid_temp = math.min(fluid_temp, fluid_source.maximum_temperature)
    end
    return fluid_proto, fluid_temp
end

---@param factory Factory
---@param key string
---@return number? theorical_qty
---@return number? real_qty
local function get_fluid_energy_quantities(factory, key)
    if not factory.machines then return nil, nil end

    local fluid_name = string.match(key, "^fluid/(.+)$")
    local default_fluid_proto = fluid_name and prototypes.fluid[fluid_name] or nil

    local total_theorical = 0
    local total_real = 0
    local has_quantity = false

    for _, machine in pairs(factory.machines) do
        local entity = machine.entity
        if entity and entity.valid and machine.recipe_name then
            local proto, quality = tools.get_effective_entity_info(entity)
            if proto.fluid_energy_source_prototype and Production.get_energy_key(proto, entity) == key then
                local fluid_source = proto.fluid_energy_source_prototype
                local energy_usage = proto.get_max_energy_usage(quality)
                local eff = tools.get_effective_effects(entity)
                local consumption = math.max(-0.8, eff.consumption)
                local max_energy = energy_usage * (1 + consumption) * 60

                if max_energy > 0 then
                    local theorical_usage = machine.usage or 1
                    local real_usage = 0
                    if entity.type ~= "entity-ghost" and machine.produced_craft_s and machine.produced_craft_s > 0 and machine.craft_per_s then
                        real_usage = math.max(0, math.min(1, machine.craft_per_s / machine.produced_craft_s))
                    end
                    local theorical_energy = max_energy * theorical_usage
                    local real_energy = max_energy * real_usage

                    local fluid_proto = (fluid_source.fluid_box and fluid_source.fluid_box.filter) or default_fluid_proto
                    local fluid_temp
                    fluid_proto, fluid_temp = get_fluid_temp_and_proto(fluid_source, entity, fluid_proto)

                    local effectivity = fluid_source.effectivity or 1
                    local machine_theorical_qty, machine_real_qty

                    if fluid_source.burns_fluid then
                        if fluid_proto and fluid_proto.fuel_value and fluid_proto.fuel_value > 0 and effectivity > 0 then
                            local energy_per_unit = fluid_proto.fuel_value * effectivity
                            machine_theorical_qty = theorical_energy / energy_per_unit
                            machine_real_qty = real_energy / energy_per_unit
                        end
                    elseif fluid_source.fluid_usage_per_tick and fluid_source.fluid_usage_per_tick > 0 and not fluid_source.scale_fluid_usage then
                        local max_fluid_s = fluid_source.fluid_usage_per_tick * 60 * (1 + consumption)
                        machine_theorical_qty = max_fluid_s * theorical_usage
                        machine_real_qty = max_fluid_s * real_usage
                    elseif fluid_proto then
                        local temp = fluid_temp
                        if not temp or temp <= fluid_proto.default_temperature then
                            if fluid_source.maximum_temperature
                                and fluid_source.maximum_temperature > fluid_proto.default_temperature
                                and fluid_source.maximum_temperature < fluid_proto.max_temperature then
                                temp = fluid_source.maximum_temperature
                            elseif fluid_source.fluid_usage_per_tick and fluid_source.fluid_usage_per_tick > 0 then
                                local max_fluid_s = fluid_source.fluid_usage_per_tick * 60 * (1 + consumption)
                                machine_theorical_qty = max_fluid_s * theorical_usage
                                machine_real_qty = max_fluid_s * real_usage
                            elseif fluid_proto.name == "steam" then
                                temp = 165
                            elseif fluid_proto.max_temperature > fluid_proto.default_temperature and fluid_proto.max_temperature < 10000 then
                                temp = fluid_proto.max_temperature
                            end
                        end

                        if not machine_theorical_qty and temp then
                            local delta_t = temp - fluid_proto.default_temperature
                            local heat_capacity = fluid_proto.heat_capacity
                            if delta_t > 0 and heat_capacity and heat_capacity > 0 and effectivity > 0 then
                                local energy_per_unit = delta_t * heat_capacity * effectivity
                                machine_theorical_qty = theorical_energy / energy_per_unit
                                machine_real_qty = real_energy / energy_per_unit
                            end
                        end
                    end

                    if machine_theorical_qty then
                        total_theorical = total_theorical + machine_theorical_qty
                        total_real = total_real + (machine_real_qty or 0)
                        has_quantity = true
                    end
                end
            end
        end
    end

    if not has_quantity then
        return nil, nil
    end
    return total_theorical, total_real
end

local bucket_colors = {
    [0] = { 1, 0, 0, 1 },
    [1] = { 1, 1, 0, 1 },
    [2] = { 1, 1, 1, 1 },
    [3] = { 0, 1, 0, 1 }
}

---@param real number
---@param theorical number
---@return integer
local function get_color_bucket(real, theorical)
    if theorical == 0 then return 2 end
    local ratio = real / theorical
    if ratio == 0 then
        return 0
    elseif ratio > 0.95 then
        return 3
    elseif ratio > 0.5 then
        return 2
    else
        return 1
    end
end

---@param container LuaGuiElement
---@param factory Factory
local function update_energy_table(container, factory)
    local energy_line = container["energy_line"]
    local energy_table = container["energy_table"]
    if not energy_table then return end

    local onlytheoric = factory.onlytheoric

    ---@type { key: string, energy: number, real: number, formatted: string, real_formatted: string, qty_formatted: string?, qty_real_formatted: string?, color_bucket: integer }[]
    local energy_entries = {}
    if factory.energy_map then
        for key, energy in pairs(factory.energy_map) do
            if energy > 0 then
                local real = (factory.real_energy_map and factory.real_energy_map[key]) or 0
                local color_bucket = get_color_bucket(real, energy)
                local fuel_value = get_energy_fuel_value(key)
                local qty_theorical, qty_real
                if fuel_value then
                    qty_theorical = energy / fuel_value
                    qty_real = real / fuel_value
                elseif key == "fluid" or string.match(key, "^fluid/") then
                    qty_theorical, qty_real = get_fluid_energy_quantities(factory, key)
                end
                local qty_formatted = qty_theorical and format_quantity(qty_theorical) or nil
                local qty_real_formatted = qty_real and format_quantity(qty_real) or nil
                table.insert(energy_entries, {
                    key = key,
                    energy = energy,
                    real = real,
                    formatted = format_power(energy),
                    real_formatted = format_power(real),
                    qty_formatted = qty_formatted,
                    qty_real_formatted = qty_real_formatted,
                    color_bucket = color_bucket
                })
            end
        end
    end

    table.sort(energy_entries, function(a, b)
        if a.energy ~= b.energy then
            return a.energy > b.energy
        end
        return a.key < b.key
    end)

    if #energy_entries == 0 then
        if energy_line then energy_line.visible = false end
        energy_table.visible = false
        energy_table.clear()
        energy_table.tags = { signature = "" }
        return
    end

    local sig_parts = { onlytheoric and "T" or "R" }
    for _, entry in ipairs(energy_entries) do
        if onlytheoric then
            table.insert(sig_parts, entry.key .. "=" .. entry.formatted .. ":" .. (entry.qty_formatted or ""))
        else
            table.insert(sig_parts, entry.key .. "=" .. entry.real_formatted .. "/" .. entry.formatted .. ":" .. (entry.qty_real_formatted or "") .. "/" .. (entry.qty_formatted or "") .. ":" .. entry.color_bucket)
        end
    end
    local signature = table.concat(sig_parts, ";")
    if energy_table.tags and energy_table.tags.signature == signature then
        return
    end

    if energy_line then energy_line.visible = true end
    energy_table.visible = true
    energy_table.clear()
    energy_table.tags = { signature = signature }

    local header_name = energy_table.add {
        type = "label",
        caption = { prefix .. ".energy_source" }
    }
    header_name.style.minimal_width = name_w
    header_name.style.font_color = header_color

    local header_value = energy_table.add {
        type = "label",
        caption = { prefix .. ".energy_value" }
    }
    header_value.style.minimal_width = value_w
    header_value.style.horizontal_align = "center"
    header_value.style.font_color = header_color

    local header_qty = energy_table.add {
        type = "label",
        caption = { prefix .. ".energy_quantity" }
    }
    header_qty.style.minimal_width = value_w
    header_qty.style.horizontal_align = "center"
    header_qty.style.font_color = header_color

    for _, entry in ipairs(energy_entries) do
        local sprite, energy_label = get_energy_display(entry.key)

        local name_flow = energy_table.add {
            type = "flow",
            direction = "horizontal"
        }
        name_flow.style.vertical_align = "center"
        name_flow.style.minimal_width = name_w

        if sprite and helpers.is_valid_sprite_path(sprite) then
            local icon = name_flow.add {
                type = "sprite",
                sprite = sprite,
                resize_to_sprite = false
            }
            icon.style.size = 20
            icon.style.stretch_image_to_widget_size = true
            icon.style.right_margin = 6
        end

        local name_label = name_flow.add {
            type = "label",
            caption = energy_label
        }
        name_label.style.right_margin = 10

        if onlytheoric then
            local value_label = energy_table.add {
                type = "label",
                caption = entry.formatted
            }
            value_label.style.horizontal_align = "center"
        else
            local value_flow = energy_table.add {
                type = "flow",
                direction = "horizontal"
            }
            value_flow.style.horizontal_align = "center"

            local real_label = value_flow.add {
                type = "label",
                caption = entry.real_formatted
            }
            real_label.style.font_color = bucket_colors[entry.color_bucket]

            value_flow.add {
                type = "label",
                caption = " / "
            }

            value_flow.add {
                type = "label",
                caption = entry.formatted
            }
        end

        if entry.qty_formatted then
            if onlytheoric then
                local qty_label = energy_table.add {
                    type = "label",
                    caption = entry.qty_formatted
                }
                qty_label.style.horizontal_align = "center"
            else
                local qty_flow = energy_table.add {
                    type = "flow",
                    direction = "horizontal"
                }
                qty_flow.style.horizontal_align = "center"

                local qty_real_label = qty_flow.add {
                    type = "label",
                    caption = entry.qty_real_formatted
                }
                qty_real_label.style.font_color = bucket_colors[entry.color_bucket]

                qty_flow.add {
                    type = "label",
                    caption = " / "
                }

                qty_flow.add {
                    type = "label",
                    caption = entry.qty_formatted
                }
            end
        else
            energy_table.add {
                type = "label",
                caption = ""
            }
        end
    end
end

local pollution_sprite_candidates = {
    pollution = { "utility/pollution_icon", "tooltip-category-pollution" },
    spores = { "utility/spores_icon" }
}

---@param key string
---@return string?
---@return LocalisedString
local function get_pollution_display(key)
    local sprite
    local candidates = pollution_sprite_candidates[key]
    if candidates and helpers then
        for _, candidate in ipairs(candidates) do
            if helpers.is_valid_sprite_path(candidate) then
                sprite = candidate
                break
            end
        end
    end
    local pol_proto = prototypes.airborne_pollutant and prototypes.airborne_pollutant[key]
    local label = pol_proto and pol_proto.localised_name or key
    return sprite, label
end

---@param value number
---@param unit_label string
---@return string
local function format_pollution(value, unit_label)
    local abs_v = math.abs(value)
    if abs_v < 2 then
        return string.format("%.3f", value) .. unit_label
    elseif abs_v < 100 then
        return string.format("%.1f", value) .. unit_label
    else
        return string.format("%.0f", value) .. unit_label
    end
end

---@param container LuaGuiElement
---@param factory Factory
local function update_pollution_table(container, factory)
    local pollution_line = container["pollution_line"]
    local pollution_table = container["pollution_table"]
    if not pollution_table then return end

    local onlytheoric = factory.onlytheoric
    local unit_coef = factory.unit_coef or 1
    local unit_label = factory.unit_label or "/s"

    ---@type { key: string, pollution: number, real: number, formatted: string, real_formatted: string, color_bucket: integer }[]
    local pollution_entries = {}
    if factory.pollution_map then
        for key, pollution in pairs(factory.pollution_map) do
            if pollution ~= 0 then
                local real = (factory.real_pollution_map and factory.real_pollution_map[key]) or 0
                local theorical_val = pollution * unit_coef
                local real_val = real * unit_coef
                table.insert(pollution_entries, {
                    key = key,
                    pollution = theorical_val,
                    real = real_val,
                    formatted = format_pollution(theorical_val, unit_label),
                    real_formatted = format_pollution(real_val, unit_label),
                    color_bucket = get_color_bucket(real, pollution)
                })
            end
        end
    end

    table.sort(pollution_entries, function(a, b)
        if math.abs(a.pollution) ~= math.abs(b.pollution) then
            return math.abs(a.pollution) > math.abs(b.pollution)
        end
        return a.key < b.key
    end)

    if #pollution_entries == 0 then
        if pollution_line then pollution_line.visible = false end
        pollution_table.visible = false
        pollution_table.clear()
        pollution_table.tags = { signature = "" }
        return
    end

    local sig_parts = { onlytheoric and "T" or "R", unit_label }
    for _, entry in ipairs(pollution_entries) do
        if onlytheoric then
            table.insert(sig_parts, entry.key .. "=" .. entry.formatted)
        else
            table.insert(sig_parts, entry.key .. "=" .. entry.real_formatted .. "/" .. entry.formatted .. ":" .. entry.color_bucket)
        end
    end
    local signature = table.concat(sig_parts, ";")
    if pollution_table.tags and pollution_table.tags.signature == signature then
        return
    end

    if pollution_line then pollution_line.visible = true end
    pollution_table.visible = true
    pollution_table.clear()
    pollution_table.tags = { signature = signature }

    local header_name = pollution_table.add {
        type = "label",
        caption = { prefix .. ".pollution_source" }
    }
    header_name.style.minimal_width = name_w
    header_name.style.font_color = header_color

    local header_value = pollution_table.add {
        type = "label",
        caption = { prefix .. ".pollution_rate" }
    }
    header_value.style.minimal_width = value_w
    header_value.style.horizontal_align = "center"
    header_value.style.font_color = header_color

    for _, entry in ipairs(pollution_entries) do
        local sprite, pollution_label = get_pollution_display(entry.key)

        local name_flow = pollution_table.add {
            type = "flow",
            direction = "horizontal"
        }
        name_flow.style.vertical_align = "center"
        name_flow.style.minimal_width = name_w

        if sprite and helpers.is_valid_sprite_path(sprite) then
            local icon = name_flow.add {
                type = "sprite",
                sprite = sprite,
                resize_to_sprite = false
            }
            icon.style.size = 20
            icon.style.stretch_image_to_widget_size = true
            icon.style.right_margin = 6
        end

        local name_label = name_flow.add {
            type = "label",
            caption = pollution_label
        }
        name_label.style.right_margin = 10

        if onlytheoric then
            local value_label = pollution_table.add {
                type = "label",
                caption = entry.formatted
            }
            value_label.style.horizontal_align = "center"
        else
            local value_flow = pollution_table.add {
                type = "flow",
                direction = "horizontal"
            }
            value_flow.style.horizontal_align = "center"

            local real_label = value_flow.add {
                type = "label",
                caption = entry.real_formatted
            }
            real_label.style.font_color = bucket_colors[entry.color_bucket]

            value_flow.add {
                type = "label",
                caption = " / "
            }

            value_flow.add {
                type = "label",
                caption = entry.formatted
            }
        end
    end
end

---@param factory Factory
---@param name string
---@return boolean
local function is_product_balanced(factory, name)
    local unit_coef = factory.unit_coef or 1
    local t_consume = unit_coef * (factory.theorical_ingredient_map[name] or 0)
    local t_produce = unit_coef * (factory.theorical_product_map[name] or 0)

    local net = t_produce - t_consume
    local is_unbalanced = (t_consume == 0 and t_produce > 0) or (t_produce == 0 and t_consume > 0) or
        (t_consume > 0 and t_produce > 0 and math.abs(net) >= 0.001)
    return not is_unbalanced
end

---@param factory Factory
---@param inner_frame LuaGuiElement
function Summary.create(factory, inner_frame)
    local solver = factory.solver
    local onlytheoric = factory.onlytheoric
    local synthetic_view = factory.synthetic_view or false
    local player = game.players[inner_frame.player_index]
    local show_name_setting = player and player.mod_settings[prefix .. "-show_product_name"]
    local show_product_name = show_name_setting == nil and true or show_name_setting.value
    inner_frame.clear()

    ---@type LuaGuiElement
    local element

    ---@type LuaGuiElement
    local info_table = inner_frame.add {
        type = "table",
        direction = "vertical",
        column_count = 4,
        name = "title_table"
    }

    local has4 = not (onlytheoric) or solver
    inner_frame.tags = { mode = "global" }

    if has4 and not synthetic_view then
        element = info_table.add { type = "label" }
        element.style.minimal_width = 30

        element = info_table.add { type = "label", caption = { prefix .. ".rate" } }
        element.style.horizontal_align = "center"
        element.style.minimal_width = 3 * value_w
        element.style.font_color = header_color
    end

    local summary_table = inner_frame.add {
        type = "table",
        direction = "vertical",
        column_count = (synthetic_view and 2 or 4) + (has4 and 1 or 0),
        name = "summary_table"
    }
    summary_table.vertical_centering = false
    summary_table.draw_horizontal_line_after_headers = true

    -- Headers
    local synthetic_btn = summary_table.add {
        type = "button",
        name = prefix .. ".synthetic_view",
        caption = "+",
        style = "tool_button",
        tooltip = { prefix .. ".synthetic_view_tooltip" },
        auto_toggle = true,
        toggled = not synthetic_view
    }
    synthetic_btn.style.size = 24
    synthetic_btn.style.padding = 0

    ---@param name string
    ---@param w integer?
    local function add_label(name, w)
        if not w then w = value_w end
        local element = summary_table.add {
            type = "label",
            caption = { prefix .. "." .. name }
        }

        element.style.minimal_width = w
        element.style.horizontal_align = "center"
        element.style.font_color = header_color
    end

    if not synthetic_view then
        add_label("produced_rate")
        add_label("consumed_rate")
    end
    add_label("net_rate", usage_w)
    if has4 then add_label("usage", usage_w) end

    local function add_empty_slot(name)
        local flow = summary_table.add {
            type = "flow",
            name = name,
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
        if onlytheoric then
            label.style.horizontal_align = "center"
            label.style.minimal_width = value_w
        else
            label.style.horizontal_align = "left"
            label.style.minimal_width = (value_w - 5) / 2
        end
        return flow
    end

    ---@param p {product:string, label:string}
    ---@param is_intermediate boolean?
    local function add_slot(p, is_intermediate)
        local label = ""

        local flow = summary_table.add { type = "flow", direction = "horizontal", name = p.product .. "/flow" }
        flow.style.vertical_align = "center"

        local button = commons.add_product_button(flow, p.product, {
            name = prefix .. ".product",
            tooltip = p.label,
            style = prefix .. "_button_default"
        })
        button.tags = { product = p.product }
        button.style.left_margin = 10
        if is_intermediate then
            local is_free = (factory.free_products and factory.free_products[p.product]) or false
            local is_relaxed = (factory.relaxed_products and factory.relaxed_products[p.product] ~= nil) or false
            local unlink_btn = flow.add {
                type = "sprite-button",
                sprite = prefix .. "-unlink",
                name = prefix .. ".unlink",
                style = "tool_button",
                tooltip = { prefix .. ".unlink_tooltip" },
                auto_toggle = true,
                tags = { unlink_product = p.product }
            }
            update_unlink_button(unlink_btn, is_free, is_relaxed)
        end
        if show_product_name then
            local name_label = flow.add {
                type = "label",
                caption = p.label
            }
            name_label.style.left_margin = 6
            name_label.style.right_margin = 10
        end

        if not synthetic_view then
            add_empty_slot(p.product .. "/produced")
            add_empty_slot(p.product .. "/consumed")
        end
        local net_label = summary_table.add {
            type = "label",
            name = p.product .. "/net"
        }
        net_label.style.minimal_width = usage_w
        net_label.style.horizontal_align = "center"
        if not (onlytheoric) or solver then
            local label = summary_table.add {
                type = "label",
                name = p.product .. "/usage"
            }
            label.style.minimal_width = usage_w
            label.style.horizontal_align = "center"
        end
    end

    local function add_to_list(list, product)
        local label, _, proto = get_product_name(product)
        local order
        if proto and proto.group and proto.subgroup then
            order = proto.group.order .. "  " .. proto.subgroup.order .. "  " .. proto.order
        elseif proto and proto.order then
            order = "zzy  " .. proto.order
        else
            order = "zzz  " .. product
        end
        local _, _, quality = commons.parse_product_key(product)
        local qproto = quality and prototypes.quality[quality]
        local quality_level = qproto and qproto.level or 0
        local quality_order = qproto and qproto.order or ""
        table.insert(list, {
            product = product,
            order = order,
            quality_level = quality_level,
            quality_order = quality_order,
            label = label
        })
    end

    local produced = {}
    local intermediates = {}
    local consumed = {}

    for name, _ in pairs(factory.theorical_product_map) do
        if not factory.theorical_ingredient_map[name] then
            add_to_list(produced, name)
        else
            add_to_list(intermediates, name)
        end
    end

    for name, _ in pairs(factory.theorical_ingredient_map) do
        if not factory.theorical_product_map[name] then
            add_to_list(consumed, name)
        end
    end

    local function product_compare(p1, p2)
        if p1.order ~= p2.order then
            return p1.order < p2.order
        end
        if p1.quality_level ~= p2.quality_level then
            return p1.quality_level < p2.quality_level
        end
        if p1.quality_order ~= p2.quality_order then
            return p1.quality_order < p2.quality_order
        end
        return p1.product < p2.product
    end

    table.sort(produced, product_compare)
    table.sort(intermediates, product_compare)
    table.sort(consumed, product_compare)

    local function filter_list(list)
        if not synthetic_view then return list end
        local filtered = {}
        for _, p in pairs(list) do
            if not is_product_balanced(factory, p.product) then
                table.insert(filtered, p)
            end
        end
        return filtered
    end

    local function table_inject(list, is_intermediate)
        for _, p in pairs(list) do
            add_slot(p, is_intermediate)
        end
    end

    local function table_sep()
        summary_table.add { type = "line" }
        summary_table.add { type = "line" }
        if not synthetic_view then
            summary_table.add { type = "line" }
            summary_table.add { type = "line" }
        end
        if has4 then
            summary_table.add { type = "line" }
        end
    end

    local visible_produced = filter_list(produced)
    local visible_intermediates = filter_list(intermediates)
    local visible_consumed = filter_list(consumed)

    table_inject(visible_produced)
    if #visible_produced > 0 and (#visible_intermediates > 0 or #visible_consumed > 0) then
        table_sep()
    end
    table_inject(visible_intermediates, true)
    if #visible_intermediates > 0 and #visible_consumed > 0 then
        table_sep()
    end
    table_inject(visible_consumed)

    local energy_line = inner_frame.add { type = "line", name = "energy_line" }
    energy_line.style.top_margin = 10
    energy_line.style.bottom_margin = 10

    local energy_table = inner_frame.add {
        type = "table",
        direction = "vertical",
        column_count = 3,
        name = "energy_table"
    }
    energy_table.vertical_centering = true
    energy_table.draw_horizontal_line_after_headers = true
    energy_table.style.column_alignments[2] = "middle-center"
    energy_table.style.column_alignments[3] = "middle-center"

    update_energy_table(inner_frame, factory)

    local pollution_line = inner_frame.add { type = "line", name = "pollution_line" }
    pollution_line.style.top_margin = 10
    pollution_line.style.bottom_margin = 10

    local pollution_table = inner_frame.add {
        type = "table",
        direction = "vertical",
        column_count = 2,
        name = "pollution_table"
    }
    pollution_table.vertical_centering = true
    pollution_table.draw_horizontal_line_after_headers = true
    pollution_table.style.column_alignments[2] = "middle-center"

    update_pollution_table(inner_frame, factory)
end

---@param frame LuaGuiElement
---@param factory Factory
function Summary.update(frame, factory)
    local summary_table = tools.get_child(frame, "summary_table")
    if not summary_table then return end

    if factory.synthetic_view then
        local needs_rebuild = false
        for name, _ in pairs(factory.theorical_ingredient_map) do
            local row_exists = summary_table[name .. "/flow"] ~= nil
            if row_exists == is_product_balanced(factory, name) then
                needs_rebuild = true
                break
            end
        end
        if not needs_rebuild then
            for name, _ in pairs(factory.theorical_product_map) do
                if not factory.theorical_ingredient_map[name] then
                    local row_exists = summary_table[name .. "/flow"] ~= nil
                    if row_exists == is_product_balanced(factory, name) then
                        needs_rebuild = true
                        break
                    end
                end
            end
        end
        if needs_rebuild and summary_table.parent then
            Summary.create(factory, summary_table.parent)
            summary_table = tools.get_child(frame, "summary_table")
            if not summary_table then return end
        end
    end

    local solver = factory.solver
    local max_usage_map
    if not (factory.onlytheoric) or solver then
        max_usage_map = {}
        if factory.machines then
            for _, machine in pairs(factory.machines) do
                if machine.entity and machine.entity.valid then
                    local proto = prototypes.entity[machine.name]
                    if proto and proto.items_to_place_this and #proto.items_to_place_this > 0 then
                        local m_usage = Production.get_machine_usage(factory, machine)
                        if m_usage then
                            if machine.products then
                                for pname, _ in pairs(machine.products) do
                                    if not max_usage_map[pname] or m_usage > max_usage_map[pname] then
                                        max_usage_map[pname] = m_usage
                                    end
                                end
                            end
                            if machine.ingredients then
                                for iname, _ in pairs(machine.ingredients) do
                                    if not max_usage_map[iname] or m_usage > max_usage_map[iname] then
                                        max_usage_map[iname] = m_usage
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    local function set_label_rate(field_name, real, theorical, unit_suffix)
        local element = summary_table[field_name]
        if not element then return end

        commons.set_element_values(element, real, theorical, unit_suffix)
        return element
    end

    local function set_product(name)
        local t_consume, t_produce, t_net, r_consume, r_produce
        local unit_suffix = commons.get_rate_unit(name, factory.unit_label)

        local pflow = summary_table[name .. "/flow"]
        if pflow then
            local unlink_btn = pflow[prefix .. ".unlink"]
            if unlink_btn then
                local is_free = (factory.free_products and factory.free_products[name]) or false
                local is_relaxed = (factory.relaxed_products and factory.relaxed_products[name] ~= nil) or false
                update_unlink_button(unlink_btn, is_free, is_relaxed)
            end
        end

        t_consume = factory.unit_coef * (factory.theorical_ingredient_map[name] or 0)
        t_produce = factory.unit_coef * (factory.theorical_product_map[name] or 0)

        r_consume = factory.unit_coef * (factory.real_ingredient_map[name] or 0)
        r_produce = factory.unit_coef * (factory.real_product_map[name] or 0)

        set_label_rate(name .. "/consumed", r_consume, t_consume, unit_suffix)
        set_label_rate(name .. "/produced", r_produce, t_produce, unit_suffix)
        local net_label = summary_table[name .. "/net"]
        if net_label then
            local consume = factory.onlytheoric and t_consume or r_consume
            local produce = factory.onlytheoric and t_produce or r_produce
            t_net = produce - consume
            if (consume == 0 and produce > 0) or (produce == 0 and consume > 0) or
                (consume > 0 and produce > 0 and math.abs(t_net) >= 0.001) then
                local net_str = unit_suffix and string.format("%.1f", t_net) .. unit_suffix or string.format("%.3f", t_net)
                net_label.caption = net_str
                if t_net < 0 then
                    net_label.style.font_color = { 1, 0, 0, 1 }
                else
                    net_label.style.font_color = { 0, 1, 0, 1 }
                end
            else
                net_label.caption = ""
            end
        end
        if not (factory.onlytheoric) or solver then
            ---@type LuaGuiElement
            local label = summary_table[name .. "/usage"]
            if label then
                local usage = max_usage_map and max_usage_map[name]
                if usage then
                    label.caption = string.format("%.1f", usage * 100) .. " %"
                    if usage >= 0.98 then
                        label.style.font_color = { 1, 1, 0 }
                    else
                        label.style.font_color = { 1, 1, 1 }
                    end
                else
                    label.caption = ""
                end
            end
        end
    end

    for name, _ in pairs(factory.theorical_ingredient_map) do
        set_product(name)
    end

    for name, _ in pairs(factory.theorical_product_map) do
        if not factory.theorical_ingredient_map[name] then
            set_product(name)
        end
    end

    if summary_table.parent then
        update_energy_table(summary_table.parent, factory)
        update_pollution_table(summary_table.parent, factory)
    end
end

tools.on_gui_click(prefix .. ".cycle_overlay_product",
    ---@param e EventData.on_gui_click
    function(e)
        if not (e.element and e.element.valid) then return end
        local player = game.players[e.player_index]
        local vars = tools.get_vars(player)
        local factory = vars.factory
        if not factory then return end

        if e.control then
            Entities.reset_overlay_product(factory)
        else
            Entities.cycle_overlay_product(factory)
        end
    end
)

tools.on_gui_click(prefix .. ".synthetic_view",
    ---@param e EventData.on_gui_click
    function(e)
        if not (e.element and e.element.valid) then return end
        local player = game.players[e.player_index]
        local vars = tools.get_vars(player)
        local factory = vars.factory
        if not factory then return end

        local is_synthetic = not (factory.synthetic_view or false)
        factory.synthetic_view = is_synthetic
        vars.synthetic_view = is_synthetic
        local player_settings = settings.get_player_settings(player)
        if player_settings[prefix .. "-full_view"] then
            player_settings[prefix .. "-full_view"] = { value = not is_synthetic }
        end

        local frame = player.gui.screen[commons.frame_name]
        if not frame then return end
        local inner_frame = tools.get_child(frame, "inner_frame")
        if not inner_frame then return end

        Summary.create(factory, inner_frame)
        Summary.update(frame, factory)
    end
)

tools.on_event(defines.events.on_runtime_mod_setting_changed,
    ---@param e EventData.on_runtime_mod_setting_changed
    function(e)
        if not e.player_index then return end
        if e.setting ~= prefix .. "-full_view" and e.setting ~= prefix .. "-show_product_name" then return end

        local player = game.players[e.player_index]
        local vars = tools.get_vars(player)
        if e.setting == prefix .. "-full_view" then
            local setting = player.mod_settings[prefix .. "-full_view"]
            if not setting then return end
            local is_synthetic = not setting.value
            vars.synthetic_view = is_synthetic
            if vars.factory then
                vars.factory.synthetic_view = is_synthetic
            end
        end

        if vars.factory then
            local frame = player.gui.screen[commons.frame_name]
            if frame then
                local inner_frame = tools.get_child(frame, "inner_frame")
                if inner_frame and inner_frame.tags.mode == "global" then
                    Summary.create(vars.factory, inner_frame)
                    Summary.update(frame, vars.factory)
                end
            end
        end
    end
)

tools.on_gui_click(prefix .. ".unlink",
    ---@param e EventData.on_gui_click
    function(e)
        if not (e.element and e.element.valid) then return end
        local player = game.players[e.player_index]
        local vars = tools.get_vars(player)
        local factory = vars.factory
        if not factory then return end

        local product = e.element.tags and e.element.tags.unlink_product --[[@as string]]
        if not product then return end

        if not factory.free_products then
            factory.free_products = {}
        end
        local is_free = not (factory.free_products[product] or false)
        factory.free_products[product] = is_free
        local is_relaxed = (factory.relaxed_products and factory.relaxed_products[product] ~= nil) or false
        update_unlink_button(e.element, is_free, is_relaxed)
        factory.structure_change = true
    end
)

return Summary
