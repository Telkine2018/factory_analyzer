local tools = {}
local tracing = false

tools.tracing = tracing
tools.trace_console = false

---@param msg LocalisedString?
function tools.print(msg)
    if game then game.print(msg) end
    log(msg)
end

local print_settings = { game_state = false, skip = defines.print_skip.never }

local log_index = 1

---@param msg LocalisedString?
local function debug(msg)
    if not tracing then return end

    if not msg then return end

    local time
    if game then
        time = game.tick
    else
        time = log_index
    end

    if type(msg) == "string" then
        msg = "[" .. time .. "] " .. msg
    else
        table.insert(msg, 2, "[" .. time .. "] ")
    end
    log_index = log_index + 1
    log(msg)
    if tools.trace_console then
        game.print(msg, print_settings)
    end
end

tools.debug = debug

---@param cond boolean?
---@param msg string
local function cdebug(cond, msg) if cond then debug(msg) end end

tools.cdebug = cdebug

---@param value boolean
function tools.set_tracing(value)
    tracing = value
    tools.tracing = value
end

function tools.is_tracing() return tracing end

---@param o any
function tools.strip(o)
    local s = string.gsub(serpent.block(o), "%s", "")
    return s
end

local strip = tools.strip


---@param player LuaPlayer
---@return {[string]:any}
function tools.get_vars(player)
    ---@type {[integer]: {[string]:any}}
    local players = storage.players
    if players == nil then
        players = {}
        storage.players = players
    end
    local vars = players[player.index]
    if vars == nil then
        vars = {}
        players[player.index] = vars
    end
    return vars
end

---Get force shared variables
---@param force LuaForce
---@return table<string, any>
function tools.get_force_vars(force)
    local forces = storage.forces
    if forces == nil then
        forces = {}
        storage.forces = forces
    end
    local vars = forces[force.index]
    if vars == nil then
        vars = {}
        forces[force.index] = vars
    end
    return vars
end

---@param unit_number Entity.unit_number
---@param close_proc any
---@param field string ?
function tools.close_ui(unit_number, close_proc, field)
    if not field then field = "selected" end
    if not storage.players then return end
    for index, vars in pairs(storage.players) do
        local selected = vars[field]
        if selected and selected.valid and selected.unit_number == unit_number then
            vars.selected = nil
            close_proc(game.players[index])
            return
        end
    end
end

---@return integer
function tools.get_id()
    local id = storage.id or 1
    storage.id = id + 1
    return id
end

---@return integer?
function tools.upgrade_id(newid)
    if not newid then
        return
    end
    local id = storage.id or 1
    if id <= newid then
        storage.id = newid + 1
    end
end

---@param n any
---@return string
function tools.comma_value(n) -- credit http://richard.warburton.it
    if not n then return "" end
    if type(n) ~= "string" then n = tostring(n) end
    local left, num, right = string.match(n, '^([^%d]*%d)(%d*)(.-)$')
    return left .. (num:reverse():gsub('(%d%d%d)', '%1,'):reverse()) .. right
end

---@param table table
---@return integer
function tools.table_count(table)
    local count = 0
    for _, _ in pairs(table) do count = count + 1 end
    return count
end

---@generic T
---@param table_list T[][]
---@return T[]
function tools.table_concat(table_list)
    local result = {}
    for _, t in ipairs(table_list) do
        if t then for _, e in pairs(t) do table.insert(result, e) end end
    end
    return result
end

---@generic K
---@generic V
---@param table_list table<K,V>[]
---@return table<K,V>
function tools.table_merge(table_list)
    local result = {}
    for _, t in ipairs(table_list) do
        if t then for name, value in pairs(t) do result[name] = value end end
    end
    return result
end

---@generic T:table
---@param src T
---@return T
local function table_deep_copy(src)
    if not src then return nil end
    local copy = {}
    for key, value in pairs(src) do
        if type(value) == "table" then
            value = table_deep_copy(value)
        end
        copy[key] = value
    end
    return copy
end
tools.table_deep_copy = table_deep_copy

---@generic T
---@param src T[]?
---@return T[]?
function tools.table_copy(src)
    if not src then return nil end

    local copy = {}
    for _, value in pairs(src) do table.insert(copy, value) end
    return copy
end

---@generic T
---@param src T[]?
---@return T[]?
function tools.table_dup(src)
    if not src then return nil end
    local copy = {}
    for key, value in pairs(src) do copy[key] = value end
    return copy
end

---@generic KEY
---@generic VALUE
---@generic MAPPED_KEY
---@generic MAPPED_VALUE
---@param t {[KEY]: VALUE}
---@param f fun(k:KEY, v:VALUE) : MAPPED_KEY, MAPPED_VALUE
---@return {[MAPPED_KEY]: MAPPED_VALUE}
function tools.table_map(t, f)
    local result = {}
    for key, value in pairs(t) do
        local map_key, map_value = f(key, value)
        result[map_key] = map_value
    end
    return result
end

---@generic VALUE
---@generic MAPPED_VALUE
---@param t VALUE[]
---@param f fun(v:VALUE) : MAPPED_VALUE
function tools.table_imap(t, f)
    local result = {}
    for _, value in ipairs(t) do
        local map_value = f(value)
        table.insert(result, map_value)
    end
    return result
end

---@generic KEY
---@generic VALUE
---@param t table<KEY, VALUE>
---@param f fun(KEY, VALUE) : boolean
---@return KEY?
---@return VALUE?
function tools.table_find(t, f)
    local result = {}
    for key, value in pairs(t) do if f(key, value) then return key, value end end
    return nil
end

---@param t table
function tools.table_clear(t)
    while true do
        local key = next(t)
        if key then
            t[key] = nil
        else
            return
        end
    end
end

---@param name_list_list string[][]
---@return ({['filter']:'name'} | {['name']:string})[]
function tools.create_name_filter(name_list_list)
    local filters = {}
    for _, name_list in ipairs(name_list_list) do
        for _, name in ipairs(name_list) do
            table.insert(filters, { filter = 'name', name = name })
        end
    end
    return filters
end

------------------------------------------------

---@param event defines.events
---@param handler fun(EventData)
---@param filters ({["filter"]:string}|{["name"]:string})[]?
function tools.on_event(event, handler, filters)
    local previous = script.get_event_handler(event)
    if not previous then
        ---@cast filters EventFilter
        script.on_event(event, handler, filters)
    else
        local prev_filters = script.get_event_filter(event)
        local new_filters = nil
        if prev_filters == nil then
            new_filters = filters
        elseif filters == nil then
            new_filters = prev_filters
        else
            new_filters = tools.table_concat { prev_filters, filters }
        end

        ---@cast new_filters EventFilter
        script.on_event(event, function(e)
            previous(e)
            handler(e)
        end, new_filters)
    end
end

local ntick_handlers = {}

---@param tick integer
---@param handler fun(data:NthTickEventData?)
function tools.on_nth_tick(tick, handler)
    local previous = ntick_handlers[tick]
    if not previous then
        script.on_nth_tick(tick, handler)
        ntick_handlers[tick] = handler
    else
        local new_handler = function(data)
            previous(data)
            handler(data)
        end
        script.on_nth_tick(tick, new_handler)
        ntick_handlers[tick] = new_handler
    end
end

---@type fun()[]
local on_load_handlers

local function on_load_handler()
    if on_load_handlers then
        for _, handler in pairs(on_load_handlers) do
            handler()
        end
    end
end

---@param handler function
function tools.on_load(handler)
    if on_load_handlers then
        table.insert(on_load_handlers, handler)
    else
        on_load_handlers = { handler }
        script.on_load(on_load_handler)
    end
end

---@type fun()[]
local on_init_handlers = nil
---@type boolean?
local load_on_init_flag

---@param handler fun()
function tools.on_init(handler)
    if not on_init_handlers then
        on_init_handlers = { handler }
        script.on_init(function()
            for _, handler in pairs(on_init_handlers) do handler() end
            if load_on_init_flag and on_load_handler then
                on_load_handler()
            end
        end)
    else
        table.insert(on_init_handlers, handler)
    end
end

function tools.fire_on_load() load_on_init_flag = true end

---@type fun(c:ConfigurationChangedData)[]
local configuration_changed_handlers

---@param handler fun(c:ConfigurationChangedData)
function tools.on_configuration_changed(handler)
    if not configuration_changed_handlers then
        configuration_changed_handlers = { handler }
        script.on_configuration_changed(function(data)
            for _, f_handlers in pairs(configuration_changed_handlers) do
                f_handlers(data)
            end
        end)
    else
        table.insert(configuration_changed_handlers, handler)
    end
end

---@type fun(e : EventData.on_tick) | nil
local on_debug_init_handler

function tools.on_debug_init(f)
    if on_debug_init_handler then
        local previous_init = on_debug_init_handler
        ---@param e EventData.on_tick
        on_debug_init_handler = function(e)
            previous_init(e)
            f(e)
        end
    else
        on_debug_init_handler = f
        tools.on_event(defines.events.on_tick,
            ---@param e EventData.on_tick
            function(e)
                if (on_debug_init_handler) then
                    on_debug_init_handler(e)
                    on_debug_init_handler = nil
                end
            end)
    end
end

---@type table<string, fun(e:EventData.on_gui_click) >
local on_gui_click_map

---@param e EventData.on_gui_click
local function on_gui_click_handler(e)
    if e.element.valid then
        local handler = on_gui_click_map[e.element.name]
        if handler then handler(e) end
    end
end

---@param button_name string
---@param f fun(e:EventData.on_gui_click)
function tools.on_gui_click(button_name, f)
    if not on_gui_click_map then
        on_gui_click_map = {}
        tools.on_event(defines.events.on_gui_click, on_gui_click_handler)
    end
    on_gui_click_map[button_name] = f
end

---@type table<string, fun(e:EventData) >>
local handler_map = {}

---@type table<integer, boolean>
local handler_registered = {}

local handler_tag = "handler_name"

---@param e EventData
local function call_handler(e)
    local element = e.element --[[@as LuaGuiElement]]
    if not (element and element.valid) then return end

    local name
    if element.tags then name = element.tags[handler_tag] --[[@as string]] end
    if not name then
        name = element.name
        if not name then return end
    end
    local handler = handler_map[name .. "/" .. e.name]
    if handler then handler(e) end
end

---@param name string
---@param event integer|defines.events
---@param callback fun(e:EventData)
function tools.on_named_event(name, event, callback)
    if not handler_registered[event] then
        handler_registered[event] = true
        tools.on_event(event, call_handler)
    end
    local event_index = name .. "/" .. event
    handler_map[event_index] = callback
end

---@param element LuaGuiElement
---@param handler_name string
---@param tags Tags?
function tools.set_name_handler(element, handler_name, tags)
    if not tags then
        element.tags = { [handler_tag] = handler_name }
    else
        tags[handler_tag] = handler_name
        element.tags = tags
    end
end

------------------------------------------------

---@param parent LuaGuiElement
---@param name string
---@return LuaGuiElement?
local function get_child(parent, name)
    ---@type LuaGuiElement?
    local child = parent[name]

    if child then return child end

    local children = parent.children
    if not children then return nil end
    for _, e in ipairs(children) do
        child = get_child(e, name)
        if child then return child end
    end
    return nil
end

tools.get_child = get_child

---@param component LuaGuiElement
---@param parent_name string
function tools.is_child_of(component, parent_name)
    while component do
        if component.name == parent_name then return true end
        component = component.parent
    end
    return false
end

local build_trace = false

---@param value boolean
function tools.set_build_trace(value) build_trace = value end

---@return boolean
function tools.is_build_trace() return build_trace end

---@param parent any
---@return table
function tools.get_fields(parent)
    local fields = {}
    local mt = {
        __index = function(base, key)
            local value = rawget(base, key)
            if value then return value end
            value = tools.get_child(parent, key)
            rawset(base, key, value)
            return value
        end
    }
    setmetatable(fields, mt)
    return fields
end

---@param parent LuaGuiElement
---@param def LuaGuiElement.add_param
---@param path (string|integer)[]
---@param refmap table<string, LuaGuiElement>
---@return LuaGuiElement
local function recursive_build_gui(parent, def, path, refmap)
    local ref = def.ref
    local children = def.children
    local style_mods = def.style_mods
    local tabs = def.tabs

    if (build_trace) then debug("build: def=" .. strip(def)) end

    ---@diagnostic disable-next-line: inject-field
    def.ref = nil
    ---@diagnostic disable-next-line: inject-field
    def.children = nil
    ---@diagnostic disable-next-line: inject-field
    def.style_mods = nil
    ---@diagnostic disable-next-line: inject-field
    def.tabs = nil

    if not def.type then
        if not build_trace then debug("build: def=" .. strip(def)) end
        debug("Missing type")
    end

    local element = parent.add(def)

    if not ref and def.name then refmap[def.name] = element end

    if children then
        if def.type ~= "tabbed-pane" then
            for index, child_def in pairs(children) do
                local name = child_def.name
                if name then
                    table.insert(path, name .. ":" .. index)
                else
                    table.insert(path, index)
                end
                if build_trace then
                    debug("build: path=" .. strip(path))
                end
                recursive_build_gui(element, child_def, path, refmap)
                table.remove(path)
            end
        else
            for index, t in pairs(children) do
                local tab = t.tab
                local content = t.content

                local name = tab.name
                if name then
                    table.insert(path, name .. ":" .. index)
                else
                    table.insert(path, index)
                end
                if build_trace then
                    debug("build: path=" .. strip(path))
                end

                local ui_tab = recursive_build_gui(element, tab, path, refmap)
                local ui_content = recursive_build_gui(element, content, path,
                    refmap)
                element.add_tab(ui_tab, ui_content)

                table.remove(path)
            end
        end
    end

    if ref then
        local lmap = refmap
        for index, ipath in ipairs(ref) do
            if index == #ref then
                lmap[ipath] = element
            else
                local m = lmap[ipath]
                if not m then
                    m = {}
                    lmap[ipath] = m
                end
                lmap = m
            end
        end
    end

    if style_mods then
        if build_trace then
            debug("build: style_mods=" .. strip(style_mods))
        end
        for name, value in pairs(style_mods) do
            element.style[name] = value
        end
    end

    return element
end

---@param parent LuaGuiElement
---@param def table
---@return  table<string, any>
function tools.build_gui(parent, def)
    local refmap = {}
    if not def.type then
        for index, subdef in ipairs(def) do
            recursive_build_gui(parent, subdef, { index }, refmap)
        end
    else
        recursive_build_gui(parent, def, {}, refmap)
    end
    return refmap
end

---@type table<string, fun(any)>
local user_event_handlers = {}

---@param name string
---@param handler fun(any)
function tools.register_user_event(name, handler)
    local previous = user_event_handlers[name]
    if not previous then
        user_event_handlers[name] = handler
    else
        local new_handler = function(data)
            previous(data)
            handler(data)
        end
        user_event_handlers[name] = new_handler
    end
end

---@param name string
---@param data any
function tools.fire_user_event(name, data)
    local handler = user_event_handlers[name]
    if handler then handler(data) end
end

---@param signal (SignalID | SignalFilter) ?
---@return string?
function tools.signal_to_sprite(signal)
    if not signal then return nil end
    local type = signal.type
    if type == "virtual" then
        return "virtual-signal/" .. signal.name
    elseif type == nil then
        return "item/" .. signal.name
    else
        return type .. "/" .. signal.name
    end
end

local gmatch = string.gmatch

---@param sprite string?
---@return SignalID?
function tools.sprite_to_signal(sprite)
    if not sprite then return nil end
    local split = gmatch(sprite, "([^/]+)[/]([^/]+)")
    local type, name = split()
    if name == nil then return { type = "item", name = type } end
    if type == "virtual-signal" then type = "virtual" end
    return { type = type, name = name }
end

---@param signal SignalID?
---@return string?
function tools.signal_to_name(signal)
    if not signal then return nil end
    local type = signal.type
    return "[" .. type .. "=" .. signal.name .. "]"
end

---@param index integer
---@return string
function tools.get_event_name(index)
    for name, i in pairs(defines.events) do
        if i == index then return name end
    end
    return "[unknown:" .. index .. "]"
end

---@param type string
---@param name string
---@return any
local function check_signal(type, name)
    if type == "virtual" then
        return prototypes.virtual_signal[name]
    elseif type == "item" then
        return prototypes.item[name]
    elseif type == "fluid" then
        return prototypes.fluid[name]
    end
    return true
end

---@param sprite string?
---@param default string?
---@return string?
function tools.check_sprite(sprite, default)
    if not sprite then return nil end
    local signal = tools.id_to_signal(sprite)
    ---@cast signal -nil
    if check_signal(signal.type, signal.name) then
        return sprite
    else
        return default
    end
end

--- Find dimension of an entity
---@param master LuaEntity
---@return number
---@return number
function tools.get_radius(master)
    local selection_box = master.selection_box
    local xradius = math.floor(selection_box.right_bottom.x -
        selection_box.left_top.x) / 2 - 0.1
    local yradius = math.floor(selection_box.right_bottom.y -
        selection_box.left_top.y) / 2 - 0.1
    return xradius, yradius
end

---Destroy a set of entities
---@param master LuaEntity
---@param entity_names string[]
function tools.destroy_entities(master, entity_names)
    if not master.surface.valid then return end
    local pos = master.position
    local proto = master.prototype
    local xradius = proto.tile_width / 2 - 0.01
    local yradius = proto.tile_height / 2 - 0.01
    local entities = master.surface.find_entities_filtered {
        area = {
            left_top = { x = pos.x - xradius, y = pos.y - yradius },
            right_bottom = { x = pos.x + xradius, y = pos.y + yradius }
        },
        name = entity_names
    }
    for _, e in pairs(entities) do if e.valid then e.destroy() end end
end

---@param index integer | defines.train_state | defines.events
---@param base table<string, integer>
---@return string
function tools.get_constant_name(index, base)
    if base then
        for name, i in pairs(base) do if i == index then return name end end
    end
    return tostring(index)
end

------------------------------------------------

local define_directions = defines.direction

---@param direction integer | defines.direction
---@param pos MapPosition
---@return MapPosition
function tools.get_local_disp(direction, pos)
    if direction == define_directions.north then
        return { x = pos[1], y = pos[2] }
    elseif direction == define_directions.south then
        return { x = -pos[1], y = -pos[2] }
    elseif direction == define_directions.west then
        return { x = pos[2], y = -pos[1] }
    elseif direction == define_directions.east then
        return { x = -pos[2], y = pos[1] }
    else
        error("Invalid direction: " .. direction)
    end
end

---@param direction integer | defines.direction
---@param pos MapPosition
---@return MapPosition
function tools.get_front(direction, pos)
    if direction == define_directions.north then
        return { x = pos.x, y = pos.y - 1 }
    elseif direction == define_directions.south then
        return { x = pos.x, y = pos.y + 1 }
    elseif direction == define_directions.west then
        return { x = pos.x - 1, y = pos.y }
    elseif direction == define_directions.east then
        return { x = pos.x + 1, y = pos.y }
    else
        error("Invalid direction: " .. tostring(direction))
    end
end

---@param direction integer | defines.direction
---@param pos MapPosition
---@return MapPosition
function tools.get_back(direction, pos)
    if direction == define_directions.north then
        return { x = pos.x, y = pos.y + 1 }
    elseif direction == define_directions.south then
        return { x = pos.x, y = pos.y - 1 }
    elseif direction == define_directions.west then
        return { x = pos.x + 1, y = pos.y }
    elseif direction == define_directions.east then
        return { x = pos.x - 1, y = pos.y }
    else
        error("Invalid direction: " .. tostring(direction))
    end
end

tools.opposite_directions = {
    [define_directions.north] = define_directions.south,
    [define_directions.south] = define_directions.north,
    [define_directions.east] = define_directions.west,
    [define_directions.west] = define_directions.east
}

---@param direction integer | defines.direction
---@return defines.direction
function tools.get_opposite_direction(direction)
    if direction == define_directions.north then
        return define_directions.south
    elseif direction == define_directions.south then
        return define_directions.north
    elseif direction == defines.direction.west then
        return define_directions.east
    elseif direction == defines.direction.east then
        return define_directions.west
    else
        error("Invalid direction: " .. tostring(direction))
    end
end

---@param p1 MapPosition
---@param p2 MapPosition
---@return number
function tools.distance2(p1, p2)
    local dx = p2.x - p1.x
    local dy = p2.y - p1.y
    return dx * dx + dy * dy
end

---@param p1 MapPosition
---@param p2 MapPosition
---@return number
function tools.distance(p1, p2)
    local dx = p2.x - p1.x
    local dy = p2.y - p1.y
    return math.sqrt(dx * dx + dy * dy)
end

---@param str string
---@param start string
---@return boolean
function tools.starts_with(str, start) return str:sub(1, #start) == start end

---@param str string
---@param ending string
---@return boolean
function tools.ends_with(str, ending)
    return ending == "" or str:sub(- #ending) == ending
end

------------------------------------------------

local stack_size_map = {}

---@param name string
function tools.get_item_stack_size(name)
    local stack_size = stack_size_map[name]
    if stack_size then return stack_size end

    local signal = tools.id_to_signal(name) --[[@as SignalID]]
    if signal.type == "item" then
        local proto = prototypes.item[signal.name]
        if proto then
            stack_size = proto.stack_size
        else
            stack_size = 1
        end
    else
        stack_size = 1
    end

    stack_size_map[signal.name] = stack_size
    stack_size_map[name] = stack_size
    return stack_size
end

local item_prototypes_map = {}

---@param name string
---@return LuaItemPrototype
function tools.get_item_prototype(name)
    local proto = item_prototypes_map[name]
    if proto then return proto end

    proto = prototypes.item[name]
    item_prototypes_map[name] = proto
    return proto
end

---@param children LuaGuiElement[]
---@param element LuaGuiElement
---@return integer
function tools.index_of(children, element)
    local index = 1
    for _, c in pairs(children) do
        if c == element then
            return index
        end
        index = index + 1
    end
    return index
end

---@param value any
---@return string
function tools.number_to_text(value)
    if value == nil then
        return ""
    end
    return tostring(value)
end

---@param s string?
---@return string
function tools.trim(s)
    if not s then return "" end
    return s:match "^%s*(.-)%s*$"
end

---@param text string?
---@return number?
function tools.text_to_number(text)
    if text == nil then return nil end
    if text == "" then return nil end
    return tonumber(text)
end

local panel_names = {}

---@param name string
function tools.add_panel_name(name)
    panel_names[name] = true
end

---@param player LuaPlayer
---@param name string
---@return LuaGuiElement?
function tools.get_panel(player, name)
    for _, child in pairs(player.gui.children) do
        local panel = child[name]
        if panel then return panel end
    end
    return nil
end

---@param player LuaPlayer
---@param name string
function tools.close_panel(player, name)
    local panel = tools.get_panel(player, name)
    if panel then panel.destroy() end
end

local close_panel = tools.close_panel

---@param player LuaPlayer
function tools.close_panels(player)
    for name, _ in pairs(panel_names) do
        close_panel(player, name)
    end
end

---@class Params.create_standard_panel
---@field container LuaGuiElement?
---@field panel_name string
---@field title LocalisedString
---@field is_draggable boolean?
---@field title_menu_func fun(titleflow:LuaGuiElement)?
---@field close_button_name string                  @ nil if no close button
---@field close_button_tooltip LocalisedString
---@field close_button_filter string[]?
---@field create_inner_frame boolean?

---@param player LuaPlayer
---@param params Params.create_standard_panel
---@return LuaGuiElement
---@return LuaGuiElement
function tools.create_standard_panel(player, params)
    local container = params.container
    if not container then
        container = player.gui.screen
    end

    ---@type LuaGuiElement
    local frame = container.add {
        type = "frame",
        direction = 'vertical',
        name = params.panel_name
    }

    local title = params.title
    local titleflow = frame.add { type = "flow" }
    titleflow.add {
        type = "label",
        caption = title,
        style = "frame_title",
        ignored_by_interaction = true,
        name = "title"
    }

    local drag = titleflow.add {
        type = "empty-widget"
    }
    if params.is_draggable then
        drag.style = "flib_titlebar_drag_handle"
        drag.drag_target = frame
        titleflow.drag_target = frame
    end

    if params.title_menu_func then
        params.title_menu_func(titleflow)
    end

    if params.close_button_name then
        titleflow.add {
            type = "sprite-button",
            name = params.close_button_name,
            tooltip = params.close_button_tooltip,
            style = "frame_action_button",
            mouse_button_filter = params.close_button_filter or { "left" },
            sprite = "utility/close",
            hovered_sprite = "utility/close_black"
        }
    end

    local inner_frame
    if params.create_inner_frame then
        inner_frame = frame.add {
            type = "frame",
            direction = "vertical",
            style = "inside_shallow_frame_with_padding"
        }
        inner_frame.style.vertically_stretchable = true
        inner_frame.style.horizontally_stretchable = true
    else
        inner_frame = frame.add {
            type = "frame",
            direction = "vertical"
        }
        inner_frame.style.vertically_stretchable = true
        inner_frame.style.horizontally_stretchable = true
    end
    return frame, inner_frame
end

local abs = math.abs
local math_precision = 0.000001
local round_digit = 2

---@param value number
---@return number
local function fround(value)
    if abs(value) <= math_precision then
        return 0
    end
    local precision = math.pow(10, math.floor(0.5 + math.log(math.abs(value), 10)) - round_digit)
    value = math.floor(value / precision) * precision
    return value
end

tools.fround = fround

---@param id string | LuaRenderObject
---@return LuaRenderObject
function tools.render_translate(id)
    if id and type(id) == "number" then
        return rendering.get_object_by_id(id)
    end
    return id --[[@as LuaRenderObject]]
end

---@param ids (string | LuaRenderObject)[]?
---@return LuaRenderObject[]?
function tools.render_translate_table(ids)
    if not ids then return nil end
    for i = 1, #ids do
        ids[i] = tools.render_translate(ids[i])
    end
    return ids
end

---@param item ItemFilter?
---@return string?
function tools.item_to_string(item)
    if not item then return nil end
    return item.name .. "/" .. (item.comparator or "=") .. "/" .. (item.quality or "normal")
end

local gmatch = string.gmatch

---@param qname string?
---@return (ItemFilter|string)?
function tools.string_to_item(qname)
    if not qname then return nil end
    if type(qname) ~= "string" then return qname end
    local split = gmatch(qname, "([^/]+)")
    local name = split()
    local comparator = split() or "="
    local quality = split() or "normal"
    return { name = name, comparator = comparator, quality = quality }
end

-------------------------------------

---@param signal SignalFilter | ItemWithQualityCount
---@return string?
function tools.signal_to_id(signal)
    if not signal then return nil end
    if signal.quality and signal.quality ~= "normal" then
        return (signal.type or "item") .. "/" .. signal.name .. "/" .. (signal.comparator or "=") .. "/" .. signal.quality
    else
        return (signal.type or "item") .. "/" .. signal.name
    end
end

---@param signalid string?
---@return SignalFilter?
function tools.id_to_signal(signalid)
    if not signalid then return nil end
    if type(signalid) ~= "string" then return signalid end
    local split = gmatch(signalid, "([^/]+)[/]([^/]+)")
    local type, name = split()
    local comparator, quality = split()
    if name ~= nil then
        return { type = type, name = name, comparator = comparator, quality = quality }
    else
        return { type = "item", name = signalid }
    end
end

---@param signalid string?
---@return (SignalFilter | string)?
function tools.id_to_filter(signalid)
    if not signalid then return nil end
    if type(signalid) ~= "string" then return signalid end
    local split = gmatch(signalid, "([^/]+)[/]([^/]+)")
    local type, name = split()
    local comparator, quality = split()
    if not type or type == "item" then
        if not quality or quality == "normal" then
            return name
        end
        return { type = "item", name = name, comparator = comparator or "=", quality = quality }
    end
    return { type = type, name = name, comparator = "=", quality = "normal" }
end

---@param name string
---@return SignalFilter
function tools.build_virtual_signal(name)
    return { type = "virtual", name = name, comparator = "=", quality = "normal" }
end

---@param entity LuaEntity
---@return LuaFluidBox?
function tools.get_fluidbox(entity)
    local ok, fluidbox = pcall(function() return entity.fluidbox end)
    if ok then return fluidbox end
    return nil
end

---@class EntityCapabilities
---@field productivity_bonus? boolean
---@field speed_bonus? boolean
---@field consumption_bonus? boolean
---@field effects? boolean
---@field modules? boolean
---@field beacons? boolean
---@field energy_generated_last_tick? boolean
---@field turret_attack_modifier? boolean
---@field damage_dealt? boolean
---@field fluidbox? boolean
---@field fluids_count? boolean

---@type table<string, EntityCapabilities>
tools.entity_capabilities = {
    ["assembling-machine"] = { productivity_bonus = true, speed_bonus = true, consumption_bonus = true, effects = true, modules = true, beacons = true, fluidbox = true },
    ["furnace"] = { productivity_bonus = true, speed_bonus = true, consumption_bonus = true, effects = true, modules = true, beacons = true, fluidbox = true },
    ["rocket-silo"] = { productivity_bonus = true, speed_bonus = true, consumption_bonus = true, effects = true, modules = true, beacons = true, fluidbox = true },
    ["mining-drill"] = { productivity_bonus = true, speed_bonus = true, consumption_bonus = true, effects = true, modules = true, beacons = true, fluidbox = true },
    ["lab"] = { productivity_bonus = true, speed_bonus = true, consumption_bonus = true, effects = true, modules = true, beacons = true },
    ["beacon"] = { modules = true },
    ["offshore-pump"] = { consumption_bonus = true, fluids_count = true },
    ["agricultural-tower"] = { consumption_bonus = true },
    ["boiler"] = { consumption_bonus = true, fluids_count = true },
    ["reactor"] = { consumption_bonus = true },
    ["fusion-reactor"] = { consumption_bonus = true, fluids_count = true },
    ["generator"] = { energy_generated_last_tick = true, fluids_count = true },
    ["fusion-generator"] = { energy_generated_last_tick = true, fluids_count = true },
    ["solar-panel"] = {},
    ["ammo-turret"] = { turret_attack_modifier = true, damage_dealt = true },
    ["electric-turret"] = { turret_attack_modifier = true, damage_dealt = true },
    ["fluid-turret"] = { turret_attack_modifier = true, damage_dealt = true, fluids_count = true },
    ["turret"] = { turret_attack_modifier = true, damage_dealt = true },
    ["artillery-turret"] = { damage_dealt = true },
    ["thruster"] = { fluids_count = true },
}

---@type table<string, boolean>
tools.supported_types = {
    ["assembling-machine"] = true,
    ["furnace"] = true,
    ["mining-drill"] = true,
    ["lab"] = true,
    ["rocket-silo"] = true,
    ["offshore-pump"] = true,
    ["agricultural-tower"] = true,
    ["boiler"] = true,
    ["generator"] = true,
    ["reactor"] = true,
    ["fusion-reactor"] = true,
    ["fusion-generator"] = true,
    ["solar-panel"] = true,
    ["ammo-turret"] = true,
    ["electric-turret"] = true,
    ["fluid-turret"] = true,
    ["artillery-turret"] = true,
    ["turret"] = true,
    ["thruster"] = true,
}

---@param entity LuaEntity
---@return LuaEntityPrototype proto
---@return LuaQualityPrototype quality
---@return string etype
---@return string ename
---@return boolean is_ghost
---@return boolean is_upgraded
function tools.get_effective_entity_info(entity)
    local is_ghost = entity.type == "entity-ghost"
    local upgrade_proto, upgrade_quality
    if not is_ghost and entity.to_be_upgraded() then
        upgrade_proto, upgrade_quality = entity.get_upgrade_target()
    end
    local proto = upgrade_proto or (is_ghost and entity.ghost_prototype) or entity.prototype
    local quality = upgrade_quality or entity.quality
    return proto, quality, proto.type, proto.name, is_ghost, upgrade_proto ~= nil
end

---@param quality (LuaQualityPrototype|string)?
---@return string
local function get_quality_name(quality)
    if type(quality) == "string" then
        return quality
    elseif quality and quality.name then
        return quality.name
    end
    return "normal"
end

---@param entity LuaEntity?
---@param caps EntityCapabilities?
---@return { name: string, quality: string, count: integer, key: string }[]
---@return string
function tools.get_effective_modules(entity, caps)
    if not (entity and entity.valid) then
        return {}, ""
    end

    local is_ghost = entity.type == "entity-ghost"
    local map = {}
    local list = {}

    local function add_entry(name, quality_name, count)
        if not name or count <= 0 then return end
        local key = name .. "/" .. quality_name
        local entry = map[key]
        if not entry then
            entry = { name = name, quality = quality_name, count = 0, key = key }
            map[key] = entry
            table.insert(list, entry)
        end
        entry.count = entry.count + count
    end

    if is_ghost then
        local insert_plan = entity.insert_plan
        if insert_plan then
            for _, plan in ipairs(insert_plan) do
                local item_name = plan.id and plan.id.name
                local item_proto = item_name and prototypes.item[item_name]
                if item_proto and item_proto.type == "module" then
                    local qname = get_quality_name(plan.id.quality)
                    local inv_items = plan.items and plan.items.in_inventory
                    if inv_items and #inv_items > 0 then
                        local count = 0
                        for _, entry in ipairs(inv_items) do
                            count = count + (entry.count or 1)
                        end
                        add_entry(item_name, qname, count)
                    end
                end
            end
        end
    else
        local mod_inv = (caps and caps.modules) and entity.get_module_inventory() or nil
        local proxy = entity.item_request_proxy
        if not proxy then
            if mod_inv and mod_inv.valid then
                for i = 1, #mod_inv do
                    local stack = mod_inv[i]
                    if stack.valid_for_read then
                        add_entry(stack.name, get_quality_name(stack.quality), stack.count)
                    end
                end
            end
        else
            local slots = {}
            local mod_inv_index = mod_inv and mod_inv.valid and mod_inv.index or nil
            if mod_inv and mod_inv.valid then
                for i = 1, #mod_inv do
                    local stack = mod_inv[i]
                    if stack.valid_for_read then
                        slots[i] = {
                            name = stack.name,
                            quality = get_quality_name(stack.quality),
                            count = stack.count
                        }
                    end
                end
            end

            local removal_plan = proxy.removal_plan
            if removal_plan then
                for _, plan in ipairs(removal_plan) do
                    local inv_items = plan.items and plan.items.in_inventory
                    if inv_items then
                        for _, entry in ipairs(inv_items) do
                            if not mod_inv_index or entry.inventory == mod_inv_index then
                                local slot = (entry.stack or 0) + 1
                                local cur = slots[slot]
                                if cur then
                                    cur.count = cur.count - (entry.count or 1)
                                    if cur.count <= 0 then
                                        slots[slot] = nil
                                    end
                                end
                            end
                        end
                    end
                end
            end

            local insert_plan = proxy.insert_plan
            if insert_plan then
                for _, plan in ipairs(insert_plan) do
                    local item_name = plan.id and plan.id.name
                    local item_proto = item_name and prototypes.item[item_name]
                    if item_proto and item_proto.type == "module" then
                        local qname = get_quality_name(plan.id.quality)
                        local inv_items = plan.items and plan.items.in_inventory
                        if inv_items then
                            for _, entry in ipairs(inv_items) do
                                if not mod_inv_index or entry.inventory == mod_inv_index then
                                    local slot = (entry.stack or 0) + 1
                                    slots[slot] = {
                                        name = item_name,
                                        quality = qname,
                                        count = entry.count or 1
                                    }
                                end
                            end
                        end
                    end
                end
            end

            for _, slot_entry in pairs(slots) do
                add_entry(slot_entry.name, slot_entry.quality, slot_entry.count)
            end
        end
    end

    table.sort(list, function(a, b) return a.key < b.key end)
    local parts = {}
    for _, entry in ipairs(list) do
        table.insert(parts, entry.key .. ":" .. entry.count)
    end
    return list, table.concat(parts, ",")
end

local max_beacon_supply_reach

---@return number
local function get_max_beacon_supply_reach()
    if max_beacon_supply_reach then
        return max_beacon_supply_reach
    end
    local max_reach = 3
    local beacon_protos = prototypes.get_entity_filtered({ { filter = "type", type = "beacon" } })
    for _, bp in pairs(beacon_protos) do
        local half_size = math.max(bp.tile_width or 0, bp.tile_height or 0) / 2
        for _, q in pairs(prototypes.quality) do
            local dist = bp.get_supply_area_distance(q) or 0
            local reach = dist + half_size
            if reach > max_reach then
                max_reach = reach
            end
        end
    end
    max_beacon_supply_reach = max_reach + 1
    return max_beacon_supply_reach
end

---@param entity LuaEntity
---@return { entity: LuaEntity, proto: LuaEntityPrototype, quality: LuaQualityPrototype, is_ghost: boolean, is_upgraded: boolean }[]
function tools.get_effective_beacons(entity)
    if not (entity and entity.valid) then
        return {}
    end
    local ebox = entity.bounding_box
    local reach = get_max_beacon_supply_reach()
    local search_area = {
        left_top = { x = ebox.left_top.x - reach, y = ebox.left_top.y - reach },
        right_bottom = { x = ebox.right_bottom.x + reach, y = ebox.right_bottom.y + reach }
    }

    local surface = entity.surface
    local force = entity.force
    local real_beacons = surface.find_entities_filtered {
        type = "beacon",
        force = force,
        area = search_area
    }
    local ghost_beacons = surface.find_entities_filtered {
        ghost_type = "beacon",
        force = force,
        area = search_area
    }

    local result = {}
    local function check_candidates(candidates)
        for _, b in ipairs(candidates) do
            if b.valid then
                local bproto, bquality, _, _, is_ghost, is_upgraded = tools.get_effective_entity_info(b)
                local dist = bproto.get_supply_area_distance(bquality) or 0
                local bbox = b.bounding_box
                if bbox.left_top.x - dist < ebox.right_bottom.x and
                    bbox.right_bottom.x + dist > ebox.left_top.x and
                    bbox.left_top.y - dist < ebox.right_bottom.y and
                    bbox.right_bottom.y + dist > ebox.left_top.y then
                    table.insert(result, {
                        entity = b,
                        proto = bproto,
                        quality = bquality,
                        is_ghost = is_ghost,
                        is_upgraded = is_upgraded
                    })
                end
            end
        end
    end

    check_candidates(real_beacons)
    check_candidates(ghost_beacons)
    return result
end

---@param entity LuaEntity
---@return { speed: number, productivity: number, consumption: number, pollution: number, quality: number }
function tools.get_effective_effects(entity)
    local zero = { speed = 0, productivity = 0, consumption = 0, pollution = 0, quality = 0 }
    if not (entity and entity.valid) then
        return zero
    end

    local proto, quality, etype, _, is_ghost, is_upgraded = tools.get_effective_entity_info(entity)
    local caps = tools.entity_capabilities[etype]
    if not caps or not (caps.productivity_bonus or caps.speed_bonus or caps.consumption_bonus or caps.effects) then
        return zero
    end

    local beacons = caps.beacons and tools.get_effective_beacons(entity) or {}
    local any_beacon_modified = false
    for _, binfo in ipairs(beacons) do
        if binfo.is_ghost or binfo.is_upgraded or binfo.entity.item_request_proxy then
            any_beacon_modified = true
            break
        end
    end

    if not is_ghost and not is_upgraded and not entity.item_request_proxy and not any_beacon_modified then
        return {
            speed = caps.speed_bonus and entity.speed_bonus or 0,
            productivity = caps.productivity_bonus and entity.productivity_bonus or 0,
            consumption = caps.consumption_bonus and entity.consumption_bonus or 0,
            pollution = (caps.effects and entity.pollution_bonus) or 0,
            quality = (caps.effects and entity.effects and entity.effects.quality) or 0
        }
    end

    local er = proto.effect_receiver
    local base_effect = er and er.base_effect or nil
    local eff = {
        speed = (base_effect and base_effect.speed) or 0,
        productivity = (base_effect and base_effect.productivity) or 0,
        consumption = (base_effect and base_effect.consumption) or 0,
        pollution = (base_effect and base_effect.pollution) or 0,
        quality = (base_effect and base_effect.quality) or 0
    }

    local function add_module_effects(mods, mult)
        for _, mod in ipairs(mods) do
            local ip = prototypes.item[mod.name]
            local me = ip and ip.get_module_effects(mod.quality)
            if me then
                local factor = mod.count * mult
                eff.speed = eff.speed + (me.speed or 0) * factor
                eff.productivity = eff.productivity + (me.productivity or 0) * factor
                eff.consumption = eff.consumption + (me.consumption or 0) * factor
                eff.pollution = eff.pollution + (me.pollution or 0) * factor
                eff.quality = eff.quality + (me.quality or 0) * factor
            end
        end
    end

    if caps.modules and (not er or er.uses_module_effects ~= false) then
        local machine_mods = tools.get_effective_modules(entity, caps)
        add_module_effects(machine_mods, 1)
    end

    if caps.beacons and (not er or er.uses_beacon_effects ~= false) then
        local beacon_caps = tools.entity_capabilities["beacon"]
        local total_beacons = 0
        local same_type_counts = {}
        local active_beacons = {}

        for _, binfo in ipairs(beacons) do
            local bmods = tools.get_effective_modules(binfo.entity, beacon_caps)
            if #bmods > 0 then
                total_beacons = total_beacons + 1
                local bname = binfo.proto.name
                same_type_counts[bname] = (same_type_counts[bname] or 0) + 1
                binfo.mods = bmods
                table.insert(active_beacons, binfo)
            end
        end

        for _, binfo in ipairs(active_beacons) do
            local bproto = binfo.proto
            local count = (bproto.beacon_counter == "same_type") and same_type_counts[bproto.name] or total_beacons
            local profile = bproto.profile
            local profile_mult = (profile and #profile > 0) and profile[math.min(count, #profile)] or 1
            local qlevel = binfo.quality and binfo.quality.level or 0
            local dist_eff = (bproto.distribution_effectivity or 0) +
                qlevel * (bproto.distribution_effectivity_bonus_per_quality_level or 0)
            local mult = dist_eff * profile_mult
            if mult > 0 then
                add_module_effects(binfo.mods, mult)
            end
        end
    end

    if entity.force then
        if etype == "mining-drill" then
            eff.productivity = eff.productivity + (entity.force.mining_drill_productivity_bonus or 0)
        elseif etype == "lab" then
            eff.speed = eff.speed + (entity.force.laboratory_speed_modifier or 0)
            eff.productivity = eff.productivity + (entity.force.laboratory_productivity_bonus or 0)
        end
    end

    eff.speed = math.max(-0.8, eff.speed)
    eff.consumption = math.max(-0.8, eff.consumption)
    eff.productivity = math.max(0, eff.productivity)
    eff.quality = math.max(0, eff.quality)

    return eff
end

return tools
