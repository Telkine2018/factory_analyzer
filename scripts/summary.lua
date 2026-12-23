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

---@param container LuaGuiElement
---@param factory Factory
local function update_energy_table(container, factory)
    local energy_line = container["energy_line"]
    local energy_table = container["energy_table"]
    if not energy_table then return end

    local onlytheoric = factory.onlytheoric

    ---@type { key: string, energy: number, real: number, formatted: string, real_formatted: string, color_bucket: integer }[]
    local energy_entries = {}
    if factory.energy_map then
        for key, energy in pairs(factory.energy_map) do
            if energy > 0 then
                local real = (factory.real_energy_map and factory.real_energy_map[key]) or 0
                local ratio = real / energy
                local color_bucket
                if ratio == 0 then
                    color_bucket = 0
                elseif ratio > 0.95 then
                    color_bucket = 3
                elseif ratio > 0.5 then
                    color_bucket = 2
                else
                    color_bucket = 1
                end
                table.insert(energy_entries, {
                    key = key,
                    energy = energy,
                    real = real,
                    formatted = format_power(energy),
                    real_formatted = format_power(real),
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
            table.insert(sig_parts, entry.key .. "=" .. entry.formatted)
        else
            table.insert(sig_parts, entry.key .. "=" .. entry.real_formatted .. "/" .. entry.formatted .. ":" .. entry.color_bucket)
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

    local header_value = energy_table.add {
        type = "label",
        caption = { prefix .. ".energy_value" }
    }
    header_value.style.minimal_width = value_w
    header_value.style.horizontal_align = "center"

    local bucket_colors = {
        [0] = { 1, 0, 0, 1 },
        [1] = { 1, 1, 0, 1 },
        [2] = { 1, 1, 1, 1 },
        [3] = { 0, 1, 0, 1 }
    }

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
    end
end

---@param factory Factory
---@param inner_frame LuaGuiElement
function Summary.create(factory, inner_frame)

    local solver = factory.solver
    local onlytheoric = factory.onlytheoric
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
    inner_frame.tags = {mode = "global"}

    if has4 then
        element = info_table.add {type = "label"}
        element.style.minimal_width = 30

        element = info_table.add {type = "label", caption = {prefix .. ".rate"}}
        element.style.horizontal_align = "center"
        element.style.minimal_width = 3 * value_w
    end

    local summary_table = inner_frame.add {
        type = "table",
        direction = "vertical",
        column_count = 3 + (has4 and 1 or 0),
        name = "summary_table"
    }
    summary_table.vertical_centering = false
    summary_table.draw_horizontal_line_after_headers = true

    -- Headers
    local element = summary_table.add {type = "label"}

    ---@param name string
    ---@param w integer?
    local function add_label(name, w)

        if not w then w = value_w end
        local element = summary_table.add {
            type = "label",
            caption = {prefix .. "." .. name}
        }

        element.style.minimal_width = w
        element.style.horizontal_align = "center"
    end

    add_label("produced_rate")
    add_label("consumed_rate")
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
            label = flow.add {type = "label", name = "real"}
            label.style.horizontal_align = "right"
            label.style.minimal_width = (value_w - 5) / 2
            label = flow.add {type = "label", caption = "/", name = "separator"}
        end
        label = flow.add {type = "label", name = "theorical"}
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
    local function add_slot(p)

        local label = ""

        local flow = summary_table.add {type = "flow", direction = "horizontal"}

        local sprite_name = commons.get_sprite_name(p.product)
        local button = flow.add {
            type = "sprite-button",
            sprite = sprite_name,
            name = prefix .. ".product",
            tooltip = p.label,
            style = prefix .. "_button_default"
        }
        button.tags = {product = p.product}
        button.style.left_margin = 10
        flow.add {
            type="sprite",
            sprite=prefix .. "-unlink",
            name = "sprite.unlink",
            visible = (factory.free_products and factory.free_products[p.product]) or false
        }

        add_empty_slot(p.product .. "/produced")
        add_empty_slot(p.product .. "/consumed")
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
        local label, _, proto  = get_product_name(product)
        local order
        order = proto.group.order .. "  " ..  proto.subgroup.order .. "  " .. proto.order
        table.insert(list, {
            product=product,
            order=order,
            label=label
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
        return p1.order < p2.order
    end

    table.sort(produced, product_compare)
    table.sort(intermediates, product_compare)
    table.sort(consumed, product_compare)

    local function table_inject(list)
        for _,p in pairs(list) do
            add_slot(p)
        end
    end

    local function table_sep()
        summary_table.add { type="line"}
        summary_table.add { type="line"}
        summary_table.add { type="line"}
        if has4 then
            summary_table.add { type="line"}
        end
    end
    
    table_inject(produced)
    table_sep()
    table_inject(intermediates)
    table_sep()
    table_inject(consumed)

    local energy_line = inner_frame.add { type = "line", name = "energy_line" }
    energy_line.style.top_margin = 6
    energy_line.style.bottom_margin = 2

    local energy_table = inner_frame.add {
        type = "table",
        direction = "vertical",
        column_count = 2,
        name = "energy_table"
    }
    energy_table.vertical_centering = true
    energy_table.draw_horizontal_line_after_headers = true
    energy_table.style.column_alignments[2] = "middle-center"

    update_energy_table(inner_frame, factory)
end

---@param frame LuaGuiElement
---@param factory Factory
function Summary.update(frame, factory)
    local summary_table = tools.get_child(frame, "summary_table")
    if not summary_table then return end

    local solver = factory.solver
    local function set_label_rate(field_name, real, theorical)
        local element = summary_table[field_name]
        if not element then return end

        commons.set_element_values(element, real, theorical)
        return element
    end

    local function set_product(name)
        local t_consume, t_produce, t_net, r_consume, r_produce

        t_consume = factory.unit_coef * (factory.theorical_ingredient_map[name] or 0)
        t_produce = factory.unit_coef * (factory.theorical_product_map[name] or 0)

        r_consume = factory.unit_coef * (factory.real_ingredient_map[name] or 0)
        r_produce = factory.unit_coef * (factory.real_product_map[name] or 0)

        set_label_rate(name .. "/consumed", r_consume, t_consume)
        set_label_rate(name .. "/produced", r_produce, t_produce)
        if not (factory.onlytheoric) or solver then

            ---@type LuaGuiElement
            local label = summary_table[name .. "/usage"]
            if label then

                local usage
                if factory.onlytheoric then
                    if factory.usage_map then
                        usage = factory.usage_map[name]
                    end
                elseif t_produce > 0 then
                    usage = r_produce / t_produce
                end
                if usage then
                    label.caption = string.format("%.1f", usage * 100) .. " %"
                    if usage >= 0.98 then
                        label.style.font_color = {1, 1, 0}
                    else
                        label.style.font_color = {1, 1, 1}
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
    end
end

return Summary
