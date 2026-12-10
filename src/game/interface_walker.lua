-- Goes through the game's own interfaces that are loaded right now, and their components.
-- (Components are asked for with ui.Interfaces:GetComponent each time. Asking for the interface
-- once and then for its components from it, which the game's documentation suggests, measured
-- slower in game: about 500 ns a component against 400.)
local interface_walker = {}

-- The highest interface ID in the game data is 1946 (November 2026), with room for new ones.
interface_walker.last_interface_id = 2500
-- Static component IDs run from 0 without gaps (one interface in the game data skips one),
-- so walks stop after this many missing IDs in a row.
interface_walker.allowed_missing_ids = 8

local collection_types = {
    [ui.ComponentType.LAYER] = true,
    [ui.ComponentType.PANEL] = true,
    [ui.ComponentType.GRID] = true,
    [ui.ComponentType.PAGED_LAYER] = true,
    [ui.ComponentType.GROUP_BOX] = true,
}

-- Makes the function that visits the children the game created while running in a component,
-- like list rows, and theirs in turn: for a collection's IterateDynamicComponents. Made once for a
-- whole walk. A component's type is read once here and handed to the callback, which needs it too:
-- every read from the game costs time.
-- With a limit, it stops once that many were visited: a list can hold thousands (the Bank's
-- items), which is too much for one frame.
-- With showing_only, a hidden one is skipped along with everything inside it.
---@param callback fun(component: ui.Component, component_type: string)
---@param limit { left: integer }? How many more may be visited; counted down.
---@param showing_only boolean?
---@return fun(child: ui.Component): boolean
local function visitor_of_created(callback, limit, showing_only)
    local function visit_created(child)
        if limit then
            if limit.left <= 0 then
                return true
            end
            limit.left = limit.left - 1
        end
        if showing_only and not child.visibleGlobal then
            return false
        end
        local child_type = child.type
        callback(child, child_type)
        if collection_types[child_type] then
            ---@cast child ui.ComponentCollection
            child:IterateDynamicComponents(visit_created)
        end
        return false
    end
    return visit_created
end

-- Visits one static component and the components the game created inside it while running.
-- With visible_only, a hidden component is skipped along with everything inside it.
---@param interface_id integer
---@param static_id integer
---@param callback fun(component: ui.Component, component_type: string)
---@param visible_only boolean?
---@return boolean found Whether the interface has a component with this static ID.
---@return boolean visited Whether it was visited (it's visible, or visible_only wasn't asked).
function interface_walker.visit_static(interface_id, static_id, callback, visible_only)
    local component = ui.Interfaces:GetComponent(interface_id, static_id)
    if not component then
        return false, false
    end
    if visible_only and not component.visibleGlobal then
        return true, false
    end
    local component_type = component.type
    callback(component, component_type)
    if collection_types[component_type] then
        ---@cast component ui.ComponentCollection
        component:IterateDynamicComponents(visitor_of_created(callback, nil))
    end
    return true, true
end

-- Visits one static component and what the game created inside it while running, leaving out
-- everything hidden: hidden created components are skipped along with everything inside them.
---@param interface_id integer
---@param static_id integer
---@param callback fun(component: ui.Component, component_type: string)
---@return integer # How many components were looked up.
function interface_walker.visit_showing_static(interface_id, static_id, callback)
    local component = ui.Interfaces:GetComponent(interface_id, static_id)
    if not component or not component.visibleGlobal then
        return 1
    end
    local looked_up = 1
    local component_type = component.type
    callback(component, component_type)
    if collection_types[component_type] then
        local function count_and_visit(child, child_type)
            looked_up = looked_up + 1
            callback(child, child_type)
        end
        ---@cast component ui.ComponentCollection
        component:IterateDynamicComponents(visitor_of_created(count_and_visit, nil, true))
    end
    return looked_up
end

-- Goes up the static IDs from 0 until the given function has said no for enough in a row (see
-- allowed_missing_ids).
---@param has_component fun(static_id: integer): boolean Whether the interface has a component with this static ID.
local function each_static_id(has_component)
    local static_id = 0
    local missing_in_a_row = 0
    while missing_in_a_row < interface_walker.allowed_missing_ids do
        if has_component(static_id) then
            missing_in_a_row = 0
        else
            missing_in_a_row = missing_in_a_row + 1
        end
        static_id = static_id + 1
    end
end

-- Both the static components and the ones the game creates while running, like list rows. With
-- visible_only, hidden components are skipped along with everything inside them.
---@param interface_id integer
---@param callback fun(component: ui.Component, component_type: string)
---@param visible_only boolean?
---@return integer # How many components were looked up.
function interface_walker.each_component(interface_id, callback, visible_only)
    local looked_up = 0
    -- Defined in here so it can add to this call's count and reach this call's callback.
    local function count_and_visit(component, component_type)
        looked_up = looked_up + 1
        callback(component, component_type)
    end
    each_static_id(function (static_id)
        local found, visited = interface_walker.visit_static(interface_id, static_id, count_and_visit, visible_only)
        -- A visited component was counted by count_and_visit; a missing or hidden one was still
        -- looked up.
        if not visited then
            looked_up = looked_up + 1
        end
        return found
    end)
    return looked_up
end

-- An interface's static components as a tree, which stays the same while it's loaded, and so do
-- their types: a static component is part of the interface's definition. So a walk doesn't have to
-- ask the game for either, and the tree leaves out the components a walk has nothing to do with.
---@class StaticTree
---@field order integer[] The static IDs walks look at, each parent before its children: components that hold others (or can, see collection_types), and the rest if the caller visits their type.
---@field after integer[] For each place in `order`, the place after that component and everything inside it.
---@field types string[] For each place in `order`, the component's type.
---@field holds_others boolean[] For each place in `order`, whether other components sit inside it, or can.
---@field is_visited boolean[] For each place in `order`, whether the caller visits components of its type.
---@field roots integer[] The static IDs with no parent in the interface.
---@field static_count integer How many static components the interface has, left out ones too.

-- The static ID of the component a component sits inside, if that's in the same interface. An
-- interface's outermost components sit inside a component of another interface (the one their
-- interface is mounted in): for those this gives nil, which is how they're told to be roots.
---@param component ui.Component
---@param own_interface_id integer The interface the component itself is in.
---@return integer?
local function parent_static_id(component, own_interface_id)
    local parent = component.parentStatic
    local is_in_same_interface = parent ~= nil and parent.interfaceID == own_interface_id
    if is_in_same_interface then
        return parent.staticID
    end
    return nil
end

-- Reads how an interface's static components sit inside each other, and their types. A component
-- whose parent can't be told counts as a root.
---@param interface_id integer
---@param is_visited_type fun(component_type: string): boolean Whether the caller's visit does anything for components of a type.
---@return StaticTree
function interface_walker.static_tree(interface_id, is_visited_type)
    local static_ids = {}
    local parents = {}
    local type_of = {}
    each_static_id(function (static_id)
        local component = ui.Interfaces:GetComponent(interface_id, static_id)
        if not component then
            return false
        end
        static_ids[#static_ids + 1] = static_id
        type_of[static_id] = component.type
        local found, parent_id = pcall(parent_static_id, component, interface_id)
        if found and parent_id ~= nil and parent_id ~= static_id then
            parents[static_id] = parent_id
        end
        return true
    end)

    local children = {}
    local roots = {}
    for _, id in ipairs(static_ids) do
        local parent_id = parents[id]
        if parent_id ~= nil and type_of[parent_id] ~= nil then
            children[parent_id] = children[parent_id] or {}
            table.insert(children[parent_id], id)
        else
            roots[#roots + 1] = id
        end
    end

    local order, after, types, holds_others, is_visited = {}, {}, {}, {}, {}
    local placed = {}
    local function place(id)
        if placed[id] then
            return
        end
        placed[id] = true
        local component_type = type_of[id]
        local holds = children[id] ~= nil or collection_types[component_type] == true
        local visited = is_visited_type(component_type)
        if not holds and not visited then
            return
        end
        local index = #order + 1
        order[index] = id
        types[index] = component_type
        holds_others[index] = holds
        is_visited[index] = visited
        for _, child_id in ipairs(children[id] or {}) do
            place(child_id)
        end
        after[index] = #order + 1
    end
    for _, id in ipairs(roots) do
        place(id)
    end
    -- Anything left sits in a loop of parents, which shouldn't happen: walk it as roots.
    for _, id in ipairs(static_ids) do
        place(id)
    end
    return {
        order = order,
        after = after,
        types = types,
        holds_others = holds_others,
        is_visited = is_visited,
        roots = roots,
        static_count = #static_ids,
    }
end

-- Visits an interface's showing components, from a place in its tree, until the budget of lookups
-- runs out. A hidden static component that holds others is skipped along with everything inside
-- it. One that holds nothing is visited without asking whether it shows: the visit's own look at
-- it costs less than that question, and mostly finds nothing to do.
---@param interface_id integer
---@param tree StaticTree
---@param callback fun(component: ui.Component, component_type: string)
---@param index integer Where in tree.order to start (1 for the whole interface).
---@param budget number
---@return integer? next_index Where to carry on, or nil when the interface is done.
---@return integer looked_up
function interface_walker.walk_showing(interface_id, tree, callback, index, budget)
    local order, after, types = tree.order, tree.after, tree.types
    local holds_others, is_visited = tree.holds_others, tree.is_visited
    local looked_up = 0
    -- For the components the game created, which are looked up by the game handing them over.
    local function count_and_visit_created(component, component_type)
        looked_up = looked_up + 1
        callback(component, component_type)
    end
    local visit_created = visitor_of_created(count_and_visit_created, nil)
    local count = #order
    while index <= count and looked_up < budget do
        -- A static component is looked up here, so it's counted here, shown or not.
        local component = ui.Interfaces:GetComponent(interface_id, order[index])
        looked_up = looked_up + 1
        if component == nil then
            index = after[index]
        elseif not holds_others[index] then
            callback(component, types[index])
            index = index + 1
        elseif component.visibleGlobal then
            local component_type = types[index]
            if is_visited[index] then
                callback(component, component_type)
            end
            if collection_types[component_type] then
                ---@cast component ui.ComponentCollection
                component:IterateDynamicComponents(visit_created)
            end
            index = index + 1
        else
            index = after[index]
        end
    end
    return index <= count and index or nil, looked_up
end

-- Visits an interface's components, hidden ones too, from a place in its tree, until the budget of
-- lookups runs out.
---@param interface_id integer
---@param tree StaticTree
---@param callback fun(component: ui.Component, component_type: string)
---@param index integer Where in tree.order to start (1 for the whole interface).
---@param budget number
---@param most_created integer? Visit at most this many of the components the game created inside each static component.
---@return integer? next_index Where to carry on, or nil when the interface is done.
---@return integer looked_up
function interface_walker.walk_everything(interface_id, tree, callback, index, budget, most_created)
    local order, types, is_visited = tree.order, tree.types, tree.is_visited
    local looked_up = 0
    local function count_and_visit_created(component, component_type)
        looked_up = looked_up + 1
        callback(component, component_type)
    end
    -- A table, not a number: the visiting of children's children counts down the same total.
    local limit = most_created and { left = most_created } or nil
    local visit_created = visitor_of_created(count_and_visit_created, limit)
    local count = #order
    while index <= count and looked_up < budget do
        local component = ui.Interfaces:GetComponent(interface_id, order[index])
        looked_up = looked_up + 1
        if component then
            local component_type = types[index]
            if is_visited[index] then
                callback(component, component_type)
            end
            if collection_types[component_type] then
                if limit then
                    limit.left = most_created
                end
                ---@cast component ui.ComponentCollection
                component:IterateDynamicComponents(visit_created)
            end
        end
        index = index + 1
    end
    return index <= count and index or nil, looked_up
end

-- Identifies a component by its IDs, which stay the same when the game creates the component
-- anew, like when its window reopens.
---@param component ui.Component
---@return string
function interface_walker.component_key(component)
    return string.format("%d:%d:%d:%d", component.interfaceID, component.staticID, component.categoryID, component.dynamicID)
end

return interface_walker
