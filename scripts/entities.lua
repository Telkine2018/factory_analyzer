local tools = require("scripts.tools")
local commons = require("scripts.commons")
local Production = require("scripts.production")

local debug = tools.debug
local prefix = commons.prefix

Entities = {}


local function apply_format(value)
    local format
    if value < 2 then
        format = "%.3f"
    elseif value < 100 then
        format = "%.1f"
    else
        format = "%.0f"
    end
    return string.format(format, value)
end

---@param machine Machine
---@return { kind: "output"|"input", index: integer }?
local function get_default_overlay_target(machine)
    local outputs = machine.product_infos
    if outputs and #outputs > 0 then
        local idx = 1
        local recipe_proto = machine.recipe_name and prototypes.recipe[machine.recipe_name]
        local main_product = recipe_proto and recipe_proto.main_product
        if main_product then
            for i, product in ipairs(outputs) do
                if product.name == main_product.name and product.type == main_product.type then
                    idx = i
                    break
                end
            end
        end
        return { kind = "output", index = idx }
    end
    local inputs = machine.ingredients_info
    if inputs and #inputs > 0 then
        return { kind = "input", index = 1 }
    end
    return nil
end

---@param factory Factory
function Entities.reset_overlay_product(factory)
    if not (factory and factory.machine_map) then return end
    for _, machine in pairs(factory.machine_map) do
        machine.overlay_target = nil
    end
    Entities.update(factory)
end

local function format_power(watts)
    if watts >= 1e9 then
        return apply_format(watts / 1e9) .. " GW"
    elseif watts >= 1e6 then
        return apply_format(watts / 1e6) .. " MW"
    elseif watts >= 1e3 then
        return apply_format(watts / 1e3) .. " kW"
    end
    return apply_format(watts) .. " W"
end

---@param energy_key string
---@return string
local function get_energy_sprite(energy_key)
    if energy_key == "electric" then
        return commons.get_sprite_name("utility/electricity_icon")
    elseif energy_key == "heat" then
        return commons.get_sprite_name("utility/heat_icon")
    elseif energy_key == "void" then
        return commons.get_sprite_name("utility/electricity_icon")
    end
    local sprite = commons.get_sprite_name(energy_key)
    if sprite ~= "" then
        return sprite
    end
    return commons.get_sprite_name("utility/electricity_icon")
end

---@param machine Machine
---@return boolean
---@return string? energy_key
---@return number active_energy
---@return number drain_energy
local function get_machine_energy_info(machine)
    local entity = machine.entity
    if not (entity and entity.valid and machine.recipe_name) then
        return false, nil, 0, 0
    end
    local energy_key, active_energy, drain_energy = Production.get_machine_energy(entity, machine)
    if energy_key and (active_energy > 0 or drain_energy > 0) then
        return true, energy_key, active_energy, drain_energy
    end
    return false, nil, 0, 0
end

---@param factory Factory
function Entities.cycle_overlay_product(factory)
    if not (factory and factory.machine_map) then return end
    for _, machine in pairs(factory.machine_map) do
        local outputs = machine.product_infos or {}
        local inputs = machine.ingredients_info or {}
        local n_out = #outputs
        local n_in = #inputs
        local has_energy = get_machine_energy_info(machine)
        if n_out > 0 or n_in > 0 or has_energy then
            local cur = machine.overlay_target or get_default_overlay_target(machine)
            if not cur and has_energy then
                cur = { kind = "energy", index = 1 }
            end
            if cur then
                if cur.kind == "output" then
                    if cur.index < n_out then
                        machine.overlay_target = { kind = "output", index = cur.index + 1 }
                    elseif n_in > 0 then
                        machine.overlay_target = { kind = "input", index = 1 }
                    elseif has_energy then
                        machine.overlay_target = { kind = "energy", index = 1 }
                    else
                        machine.overlay_target = { kind = "output", index = 1 }
                    end
                elseif cur.kind == "input" then
                    if cur.index < n_in then
                        machine.overlay_target = { kind = "input", index = cur.index + 1 }
                    elseif has_energy then
                        machine.overlay_target = { kind = "energy", index = 1 }
                    elseif n_out > 0 then
                        machine.overlay_target = { kind = "output", index = 1 }
                    else
                        machine.overlay_target = { kind = "input", index = 1 }
                    end
                else
                    if n_out > 0 then
                        machine.overlay_target = { kind = "output", index = 1 }
                    elseif n_in > 0 then
                        machine.overlay_target = { kind = "input", index = 1 }
                    else
                        machine.overlay_target = { kind = "energy", index = 1 }
                    end
                end
            end
        end
    end
    Entities.update(factory)
end

---@param factory Factory
function Entities.update(factory)
    for _, machine in pairs(factory.machine_map) do
        local entity = machine.entity
        if entity.valid and machine.produced_craft_s then
            local text
            if factory.itempers then
                local craft_s
                local selected
                local theorical_craft_s
                local coef

                local target = machine.overlay_target
                if target and target.kind == "energy" then
                    local has_energy, energy_key, active_energy, drain_energy = get_machine_energy_info(machine)
                    if has_energy and energy_key then
                        local energy
                        if factory.onlytheoric then
                            energy = active_energy * (machine.usage or 1) + drain_energy
                        elseif entity.type == "entity-ghost" then
                            energy = 0
                        else
                            local real_usage = 0
                            if machine.produced_craft_s and machine.produced_craft_s > 0 and machine.craft_per_s then
                                real_usage = math.max(0, math.min(1, machine.craft_per_s / machine.produced_craft_s))
                            end
                            energy = active_energy * real_usage + drain_energy
                        end
                        local sprite = get_energy_sprite(energy_key)
                        local icon = (sprite ~= "") and ("[img=" .. sprite .. "] ") or ""
                        local value_str

                        local item_name = string.match(energy_key, "^item/(.+)$")
                        local fluid_name = string.match(energy_key, "^fluid/(.+)$")
                        local proto = tools.get_effective_entity_info(entity)

                        if item_name then
                            local item_proto = prototypes.item[item_name]
                            local effectivity = (proto.burner_prototype and proto.burner_prototype.effectivity) or 1
                            if item_proto and item_proto.fuel_value and item_proto.fuel_value > 0 and effectivity > 0 then
                                local qty_s = energy / (item_proto.fuel_value * effectivity)
                                value_str = apply_format(qty_s * factory.unit_coef) .. factory.unit_label
                            end
                        elseif fluid_name then
                            local fluid_proto = prototypes.fluid[fluid_name]
                            local fluid_source = proto.fluid_energy_source_prototype
                            local effectivity = (fluid_source and fluid_source.effectivity) or 1
                            if fluid_source and fluid_source.burns_fluid and fluid_proto and fluid_proto.fuel_value and fluid_proto.fuel_value > 0 and effectivity > 0 then
                                local qty_s = energy / (fluid_proto.fuel_value * effectivity)
                                value_str = apply_format(qty_s * factory.unit_coef) .. factory.unit_label
                            end
                        end

                        text = icon .. (value_str or format_power(energy))
                    else
                        machine.overlay_target = nil
                        target = nil
                    end
                end

                if target and target.kind ~= "energy" then
                    if target.kind == "output" and machine.product_infos and machine.product_infos[target.index] then
                        selected = machine.product_infos[target.index]
                        theorical_craft_s = machine.produced_craft_s
                        coef = 1
                    elseif target.kind == "input" and machine.ingredients_info and machine.ingredients_info[target.index] then
                        selected = machine.ingredients_info[target.index]
                        theorical_craft_s = machine.theorical_craft_s
                        coef = machine.theorical_craft_s / machine.produced_craft_s
                    else
                        machine.overlay_target = nil
                        target = nil
                    end
                end

                if not target then
                    target = get_default_overlay_target(machine)
                    machine.overlay_target = target
                    if target then
                        if target.kind == "output" then
                            selected = machine.product_infos[target.index]
                            theorical_craft_s = machine.produced_craft_s
                            coef = 1
                        else
                            selected = machine.ingredients_info[target.index]
                            theorical_craft_s = machine.theorical_craft_s
                            coef = machine.theorical_craft_s / machine.produced_craft_s
                        end
                    end
                end

                if selected then
                    if factory.onlytheoric then
                        if factory.solver then
                            craft_s = machine.usage * theorical_craft_s
                        else
                            craft_s = theorical_craft_s
                        end
                    else
                        craft_s = (machine.craft_per_s or 0) * coef
                    end
                    if craft_s then
                        local pkey = selected.key or (selected.type .. "/" .. selected.name)
                        local unit = commons.get_rate_unit(pkey, factory.unit_label) or factory.unit_label
                        local icon = ""
                        if selected.type == "item" and selected.quality and selected.quality ~= "normal" and prototypes.item[selected.name] then
                            icon = "[item=" .. selected.name .. ",quality=" .. selected.quality .. "] "
                        else
                            local sprite = commons.get_sprite_name(pkey)
                            if sprite ~= "" then
                                icon = "[img=" .. sprite .. "] "
                            end
                        end
                        text = icon .. apply_format(craft_s * selected.amount * factory.unit_coef) .. unit
                    end
                end
            else
                local usage
                if factory.onlytheoric then
                    if factory.solver then
                        usage = machine.usage
                        text = string.format("%.1f", usage * 100) .. " %"
                    end
                else
                    if machine.produced_craft_s > 0 then
                        usage = (machine.craft_per_s or 0) / machine.produced_craft_s
                        if factory.solver and machine.usage and machine.usage > 0 then
                            usage = usage / machine.usage
                        end
                        text = string.format("%.1f", usage * 100) .. " %"
                    end
                end
            end

            if text then
                local proto = tools.get_effective_entity_info(entity)
                local right_x = proto.tile_width / 2
                local top_y = -proto.tile_height / 2
                local plain = string.gsub(text, "%b[]", "")
                local has_icon = plain ~= text
                local bg_width = 0.16 + 0.21 * #plain + (has_icon and 0.55 or 0)
                local bg_height = 0.72
                local lt = { entity = entity, offset = { right_x - bg_width, top_y } }
                local rb = { entity = entity, offset = { right_x, top_y + bg_height } }

                if not machine.bg_id then
                    machine.bg_id = rendering.draw_rectangle {
                        color = { r = 0, g = 0, b = 0, a = 0.65 },
                        filled = true,
                        surface = entity.surface,
                        left_top = lt,
                        right_bottom = rb,
                        only_in_alt_mode = true
                    }
                else
                    machine.bg_id.left_top = lt
                    machine.bg_id.right_bottom = rb
                end

                if not machine.border_id then
                    machine.border_id = rendering.draw_rectangle {
                        color = { r = 1, g = 0.85, b = 0, a = 0.9 },
                        width = 1,
                        filled = false,
                        surface = entity.surface,
                        left_top = lt,
                        right_bottom = rb,
                        only_in_alt_mode = true
                    }
                else
                    machine.border_id.left_top = lt
                    machine.border_id.right_bottom = rb
                    machine.border_id.bring_to_front()
                end

                if not machine.text_id then
                    machine.text_id = rendering.draw_text {
                        text = text,
                        surface = entity.surface,
                        target = { entity = entity, offset = { right_x - 0.06, top_y + 0.04 } },
                        color = { 0, 1, 0 },
                        alignment = "right",
                        vertical_alignment = "top",
                        only_in_alt_mode = true,
                        use_rich_text = true
                    }
                else
                    machine.text_id.text = text
                    machine.text_id.bring_to_front()
                end
            else
                if machine.text_id then
                    machine.text_id.destroy()
                    machine.text_id = nil
                end
                if machine.bg_id then
                    machine.bg_id.destroy()
                    machine.bg_id = nil
                end
                if machine.border_id then
                    machine.border_id.destroy()
                    machine.border_id = nil
                end
            end
        end
    end
end

---@param factory Factory
function Entities.clear(factory)
    for _, machine in pairs(factory.machine_map) do
        if machine.entity.valid then
            if type(machine.text_id) == "number" then
                rendering.get_object_by_id(machine.text_id --[[@as integer]]).destroy()
            elseif machine.text_id then
                machine.text_id.destroy()
                machine.text_id = nil
            end
            if machine.bg_id then
                machine.bg_id.destroy()
                machine.bg_id = nil
            end
            if machine.border_id then
                machine.border_id.destroy()
                machine.border_id = nil
            end
        end
    end
end

return Entities
