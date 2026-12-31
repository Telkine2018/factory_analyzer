local tools = require("scripts.tools")

local prefix = "factory_analyzer"
local modpath = "__" .. prefix .. "__"

local commons = {

    prefix = prefix,
    modpath = modpath,
    graphic_path = modpath .. '/graphics/%s.png',
    period_values = { 2 * 60, 5 * 60, 10 * 60, 30 * 60, 60 * 60, 0 },

    name_w = 150,
    value_w = 120,
    status_w = 120,
    button_with = 28,
    frame_name = prefix .. "-frame",
    shift_button1_event = prefix .. "_shift_button1",
    shift_button2_event = prefix .. "_shift_button2"

}

---@param name string
---@return string
function commons.png(name) return (commons.graphic_path):format(name) end

local sprite_name_cache = {}

local damage_sprite_candidates = {
    physical = { "item/firearm-magazine", "utility/ammo_damage_modifier_icon" },
    laser = { "item/laser-turret", "utility/laser_turret_shooting_speed_modifier_icon" },
    fire = { "fluid/light-oil", "item/flamethrower-ammo", "utility/heat_icon" },
    explosion = { "item/rocket", "item/explosives" },
    electric = { "item/tesla-turret", "utility/electricity_icon" },
    acid = { "fluid/sulfuric-acid" },
    poison = { "item/poison-capsule" },
    impact = { "item/railgun-ammo" }
}

local damage_fallback_candidates = {
    "utility/ammo_damage_modifier_icon",
    "utility/danger_icon",
    "utility/warning_icon"
}

---@param type string
---@param name string
---@param quality string?
---@return string
function commons.make_product_key(type, name, quality)
    if type == "item" and quality and quality ~= "normal" then
        return type .. "/" .. name .. "/" .. quality
    end
    return type .. "/" .. name
end

---@param key string
---@return string type
---@return string name
---@return string? quality
function commons.parse_product_key(key)
    local ptype, rest = string.match(key, "^([^/]+)/(.+)$")
    if not ptype then
        return "item", key, "normal"
    end
    if ptype == "item" then
        local name, quality = string.match(rest, "^([^/]+)/(.+)$")
        if name then
            return "item", name, quality
        end
        return "item", rest, "normal"
    end
    return ptype, rest, nil
end

---@param name string
---@return string
function commons.get_sprite_name(name)
    local cached = sprite_name_cache[name]
    if cached ~= nil then
        return cached
    end

    local resolved = name
    local index = string.find(resolved, "@", 1, true)
    if index then
        resolved = string.sub(resolved, 1, index - 1)
    end
    local ptype, pname = commons.parse_product_key(resolved)
    if ptype == "item" then
        resolved = "item/" .. pname
    end
    if helpers and not helpers.is_valid_sprite_path(resolved) then
        local damage_name = string.match(resolved, "^damage/(.+)$")
        if damage_name then
            local candidates = damage_sprite_candidates[damage_name]
            if candidates then
                for _, candidate in ipairs(candidates) do
                    if helpers.is_valid_sprite_path(candidate) then
                        sprite_name_cache[name] = candidate
                        return candidate
                    end
                end
            end
            for _, candidate in ipairs(damage_fallback_candidates) do
                if helpers.is_valid_sprite_path(candidate) then
                    sprite_name_cache[name] = candidate
                    return candidate
                end
            end
        elseif resolved == "utility/heat_icon" then
            for _, candidate in ipairs({ "utility/heat_exchange_indication", "tooltip-category-heat", "item/heat-pipe", "utility/fuel_icon" }) do
                if helpers.is_valid_sprite_path(candidate) then
                    resolved = candidate
                    sprite_name_cache[name] = resolved
                    return resolved
                end
            end
        elseif resolved == "utility/electricity_icon" then
            for _, candidate in ipairs({ "utility/electricity_icon_unplugged", "tooltip-category-electricity" }) do
                if helpers.is_valid_sprite_path(candidate) then
                    resolved = candidate
                    sprite_name_cache[name] = resolved
                    return resolved
                end
            end
        elseif resolved == "utility/thrust" then
            for _, candidate in ipairs({ "tooltip-category-thrust", "utility/speed_icon", "item/thruster", "entity/thruster" }) do
                if helpers.is_valid_sprite_path(candidate) then
                    resolved = candidate
                    sprite_name_cache[name] = resolved
                    return resolved
                end
            end
        end
        resolved = ""
    end
    sprite_name_cache[name] = resolved
    return resolved
end

---@param parent LuaGuiElement
---@param product string
---@param opts table?
---@return LuaGuiElement
function commons.add_product_button(parent, product, opts)
    local ptype, pname, quality = commons.parse_product_key(product)
    local is_item = (ptype == "item" and prototypes.item[pname] ~= nil)
    local spec
    if is_item then
        spec = {
            type = "choose-elem-button",
            elem_type = "item-with-quality",
            locked = true
        }
    else
        spec = {
            type = "sprite-button",
            sprite = commons.get_sprite_name(product)
        }
    end
    if opts then
        for k, v in pairs(opts) do
            spec[k] = v
        end
    end
    local button = parent.add(spec)
    if is_item then
        button.elem_value = { name = pname, quality = quality or "normal" }
    end
    return button
end

---@param product string
---@return any
---@return SignalID
---@return any
function commons.get_product_name(product)
    local ptype, name, quality = commons.parse_product_key(product)
    local signal = {
        type = ptype == "virtual-signal" and "virtual" or ptype,
        name = name,
        quality = quality
    }

    ---@type LocalisedString
    local label = ""
    local proto
    if signal.type == "item" then
        proto = prototypes.item[name]
        if proto then
            label = proto.localised_name
        else
            label = name
        end
        if quality and quality ~= "normal" then
            local qproto = prototypes.quality[quality]
            local qlabel = qproto and qproto.localised_name or quality
            label = { "", label, " (", qlabel, ")" }
        end
    elseif signal.type == "fluid" then
        proto = prototypes.fluid[name]
        if proto then
            label = proto.localised_name
        else
            local index = string.find(name, "@", 1, true)
            if index then
                name = string.sub(name, 1, index - 1)
                proto = prototypes.fluid[name]
                if proto then
                    local temperature_label = string.sub(signal.name, index + 1)
                    temperature_label = string.gsub(temperature_label, "@", "-")
                    label = { "", proto.localised_name, "(" .. temperature_label .. ")" }
                else
                    label = name .. "(" .. string.sub(signal.name, index + 1) .. ")"
                end
            else
                label = name
            end
        end
    elseif signal.type == "technology" then
        proto = prototypes.technology[name]
        label = proto and proto.localised_name or name
    elseif signal.type == "damage" then
        proto = prototypes.damage[name]
        local dmg_label = proto and proto.localised_name or name
        label = { prefix .. ".damage_dps", dmg_label }
    elseif signal.type == "utility" then
        if name == "electricity_icon" then
            label = { "", { prefix .. ".energy_electric" }, " (MJ)" }
        elseif name == "heat_icon" then
            label = { "", { prefix .. ".energy_heat" }, " (MJ)" }
        elseif name == "thrust" then
            label = { prefix .. ".thrust" }
        else
            label = name
        end
    end
    return label, signal, proto
end

---@param product string
---@param unit_label string?
---@return string?
function commons.get_energy_unit(product, unit_label)
    if product == "utility/electricity_icon" or product == "utility/heat_icon" then
        if not unit_label or unit_label == "/s" then
            return " MW"
        end
        return " MJ" .. unit_label
    end
    return nil
end

---@param product string
---@param unit_label string?
---@return string?
function commons.get_rate_unit(product, unit_label)
    local energy_unit = commons.get_energy_unit(product, unit_label)
    if energy_unit then
        return energy_unit
    end
    if product == "utility/thrust" then
        if not unit_label or unit_label == "/s" then
            return " MN"
        end
        return " MN·s" .. unit_label
    end
    if string.sub(product, 1, 7) == "damage/" then
        if not unit_label or unit_label == "/s" then
            return " DPS"
        end
        return " dmg" .. unit_label
    end
    return nil
end

---@param value number
---@param has_unit boolean
---@return string
local function format_rate(value, has_unit)
    if not has_unit then
        return string.format("%.3f", value)
    end
    local abs_v = math.abs(value)
    if abs_v < 2 then
        return string.format("%.3f", value)
    elseif abs_v < 100 then
        return string.format("%.1f", value)
    else
        return string.format("%.0f", value)
    end
end

function commons.set_element_values(element, real, theorical, unit_suffix)
    if not element then return end

    ---@type LuaGuiElement
    local freal = element["real"]
    ---@type LuaGuiElement
    local fsep = element["separator"]
    ---@type LuaGuiElement
    local ftheorical = element["theorical"]

    if real == 0 and theorical == 0 then
        ftheorical.caption = ""
        if freal then
            freal.caption = ""
            fsep.caption = ""
        end
        return
    end

    local suffix = unit_suffix or ""
    local has_unit = unit_suffix ~= nil
    local stheorical = format_rate(theorical, has_unit) .. suffix
    ftheorical.caption = stheorical

    if not freal then return end
    local sreal = format_rate(real, has_unit) .. suffix
    local ratio = real / theorical
    if ratio == 0 then
        freal.style.font_color = { 1, 0, 0, 1 }
    elseif ratio > 0.95 then
        freal.style.font_color = { 0, 1, 0, 1 }
    elseif ratio > 0.5 then
        freal.style.font_color = { 1, 1, 1, 1 }
    else
        freal.style.font_color = { 1, 1, 0, 1 }
    end
    freal.caption = sreal
    fsep.caption = "/"
end

---@param machine Machine
---@param product string
---@return number
---@return number
function commons.get_consumed_numbers(machine, product)
    local t_consume_base = machine.ingredients[product]
    if t_consume_base and machine.produced_craft_s and machine.produced_craft_s > 0 then
        local theorical = t_consume_base * machine.theorical_craft_s
        local real = t_consume_base * (machine.craft_per_s or 0) /
            machine.produced_craft_s * machine.theorical_craft_s
        return real, theorical
    else
        return 0, 0
    end
end

---@param machine Machine
---@param product string
---@return number
---@return number
function commons.get_produced_numbers(machine, product)
    local t_product_base = machine.products[product]
    if t_product_base and machine.produced_craft_s then
        local theorical = t_product_base * machine.produced_craft_s
        local real = t_product_base * (machine.craft_per_s or 0)
        return real, theorical
    else
        return 0, 0
    end
end

---@param player_index integer
---@return Factory
function commons.get_factory(player_index)
    local player = game.players[player_index]
    local vars = tools.get_vars(player)
    return vars.factory --[[@as Factory]]
end

return commons
