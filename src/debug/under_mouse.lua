-- DEBUG: prints what's under the mouse, to find out what one thing on screen is made of. Point at
-- it and press Control and Shift together: every showing component whose box holds the mouse is
-- printed, smallest first, with its type, size, colour, sprite (and the sprite the game had, for
-- one the plugin swapped) or text, and how a sprite is laid out (tiled or stretched, margins). (It used to print whenever the mouse rested, which during play
-- was all the time.)
local interface_walker = require("src/game/interface_walker")
local component_fields = require("src/game/component_fields")
local game_ids = require("src/game/game_ids")
local component_types = require("src/debug/type_names")

local under_mouse = {}

local prefix = "[Old Interface] under the mouse: "
local most_lines = 14

-- Whether the keys were held at the last update, to print once each time they're pressed.
local were_keys_held = false

---@param interface_id integer
---@return string
local function interface_name(interface_id)
    local found, name = pcall(id.Interface.FromID, interface_id)
    return found and name or tostring(interface_id)
end

---@param sprite_id integer?
---@return string
local function sprite_text(sprite_id)
    if sprite_id == nil then
        return "none"
    end
    if sprite_id == component_fields.runtime_image_id then
        return "a runtime image"
    end
    local sprite_name = game_ids.sprite_name(sprite_id)
    return sprite_name and sprite_id .. " " .. sprite_name or tostring(sprite_id)
end

-- How the game draws a sprite over its component: tiled, or stretched, and split into segments by
-- its margins (see the game's documentation on image layout). Under interface scaling a plugin's
-- image drawn tiled or in segments can show seams.
---@param holder ui.Component|userdata|table
---@return string
local function layout_text(holder)
    local found, is_tiling, margins = pcall(function () return holder.isTiling, holder.visualMargins end)
    if not found then
        return ""
    end
    local text = is_tiling and " tiled" or " stretched"
    local read, left, top, right, bottom = pcall(function () return margins.left, margins.top, margins.right, margins.bottom end)
    if read and left and (left + top + right + bottom) > 0 then
        text = text .. string.format(" margins %d,%d,%d,%d", left, top, right, bottom)
    end
    return text
end

---@param component ui.Component
---@param parts table<string, SwappedPart>
---@return string
local function describe(component, parts)
    local component_type = component.type
    local key = interface_walker.component_key(component)
    local text = string.format("%s %s %s size %.0fx%.0f%s", interface_name(component.interfaceID), key, component_types.name(component_type),
        component.width, component.height, component.visibleGlobal and "" or " (reports hidden)")
    if component_type == ui.ComponentType.RECTANGLE then
        return text .. string.format(" rectangle rgba %08X%s", component.rgba, component.fill and " filled" or " outline")
    end
    if component_type == ui.ComponentType.CANVAS then
        -- What's drawn on a canvas isn't components: only how many shapes there are can be read.
        return text .. string.format(" canvas with %s drawn shapes", tostring(component.numElements))
    end
    if component_type == ui.ComponentType.LABEL then
        local content = tostring(component.content):sub(1, 30)
        return text .. string.format(" text rgb %06X \"%s\"", component.rgb, content)
    end
    local fields = component_fields.sprite_fields[component_type]
    if fields then
        local sprites = {}
        for _, field in ipairs(fields) do
            local holder = component_fields.holder(component, field)
            local sprite_id = holder and holder.spriteID
            if sprite_id ~= nil then
                local part = parts[key .. ":" .. field]
                local swapped = part and (" (swapped, the game's: " .. sprite_text(part.game_sprite_id) .. ")") or ""
                local field_name = field ~= component_fields.on_component and field .. "=" or ""
                sprites[#sprites + 1] = field_name .. sprite_text(sprite_id) .. layout_text(holder) .. swapped
            end
        end
        text = text .. " sprite " .. table.concat(sprites, " ") .. string.format(" rgba %08X", component.rgba or 0)
        -- A button's or checkbox's own label, with its colour (0xRRGGBBAA).
        local label = component_fields.holder(component, "text")
        local found, label_rgba, content = pcall(function () return label.rgba, label.content end)
        if label and found and label_rgba then
            text = text .. string.format(" label rgba %08X \"%s\"", label_rgba, tostring(content):sub(1, 30))
        end
        return text
    end
    return text
end

---@param component ui.Component
---@param x number
---@param y number
---@return number? # The component's area, if it holds the point.
local function area_holding(component, x, y)
    local width, height = component.width, component.height
    if width <= 0 or height <= 0 then
        return nil
    end
    local position = component.xyGlobal
    if x < position.x or y < position.y or x >= position.x + width or y >= position.y + height then
        return nil
    end
    return width * height
end

---@param parts table<string, SwappedPart>
---@param interface_ids integer[] The interfaces that are showing.
---@param x number
---@param y number
local function print_what_is_at(parts, interface_ids, x, y)
    local found = {}
    for _, interface_id in ipairs(interface_ids) do
        interface_walker.each_component(interface_id, function (component)
            local measured, area = pcall(area_holding, component, x, y)
            if measured and area then
                local described, text = pcall(describe, component, parts)
                found[#found + 1] = { area = area, text = described and text or ("(couldn't be described: " .. tostring(text) .. ")") }
            end
        end, true)
    end
    table.sort(found, function (one, other) return one.area < other.area end)
    print(string.format("%sat %d,%d, %d things, smallest first:", prefix, x, y, #found))
    for index = 1, math.min(#found, most_lines) do
        print(prefix .. found[index].text)
    end
end

-- The game's interface scaling option as it reads, to learn how its value maps to a scale: the
-- mouse is in screen pixels, components' places in interface units, which differ when scaled.
---@return string
local function interface_scale_text()
    local found, setting, label, low, high = pcall(function ()
        local option = game.options.InterfaceScale
        return option.setting, option:GetLabel(option.setting), option.min, option.max
    end)
    if not found then
        return "unreadable: " .. tostring(setting)
    end
    return string.format("setting %s, label %s, min %s, max %s", tostring(setting), tostring(label), tostring(low), tostring(high))
end

-- The interface scale: the option's setting is a percentage (seen in game: 150 at 150%).
---@return number
local function interface_scale()
    local found, setting = pcall(function () return game.options.InterfaceScale.setting end)
    if found and type(setting) == "number" and setting >= 50 and setting <= 400 then
        return setting / 100
    end
    return 1
end

-- Lists, once per sprite name, the swapped sprites showing now that the game draws tiled or in
-- segments, with the biggest component each is drawn on: under interface scaling, a plugin's image
-- drawn so shows seams where the copies or segments meet.
---@param parts table<string, SwappedPart>
local function print_tiled_parts(parts)
    local by_name = {}
    for _, part in pairs(parts) do
        local component = component_fields.find(part)
        local holder = component and component_fields.holder(component, part.field)
        local found, showing, is_tiling, margins, width, height = pcall(function ()
            local visual_margins = holder.visualMargins
            local margin_text = visual_margins and string.format("%d,%d,%d,%d", visual_margins.left, visual_margins.top, visual_margins.right, visual_margins.bottom) or "none"
            return component.visibleGlobal, holder.isTiling, margin_text, component.width, component.height
        end)
        if found and showing and (is_tiling or (margins ~= "none" and margins ~= "0,0,0,0")) then
            local name = (game_ids.sprite_name(part.game_sprite_id) or tostring(part.game_sprite_id))
                .. (is_tiling and " tiled" or " stretched") .. " margins " .. margins
            local seen = by_name[name] or { count = 0, width = 0, height = 0 }
            seen.count = seen.count + 1
            seen.width, seen.height = math.max(seen.width, width), math.max(seen.height, height)
            by_name[name] = seen
        end
    end
    local lines = {}
    for name, seen in pairs(by_name) do
        lines[#lines + 1] = string.format("%s: %d, up to %dx%d", name, seen.count, seen.width, seen.height)
    end
    table.sort(lines)
    print(string.format("%s%d kinds of tiled or segmented sprites showing:", prefix, #lines))
    for _, line in ipairs(lines) do
        print(prefix .. "  " .. line)
    end
end

---@return boolean
local function are_keys_held()
    return Keyboard.IsControlDown() and Keyboard.IsShiftDown()
end

-- Called after every update. Prints what's under the mouse when Control and Shift are pressed.
---@param parts table<string, SwappedPart>
---@param interface_ids integer[] The interfaces that are showing.
function under_mouse.check(parts, interface_ids)
    local found, keys_held = pcall(are_keys_held)
    keys_held = found and keys_held == true
    local was_pressed = keys_held and not were_keys_held
    were_keys_held = keys_held
    if not was_pressed then
        return
    end
    local found_mouse, x, y = pcall(function ()
        if not Mouse.IsAvailable() then
            return nil, nil
        end
        return Mouse.GetX(), Mouse.GetY()
    end)
    print(prefix .. "interface scaling " .. interface_scale_text())
    if found_mouse and x ~= nil and y ~= nil then
        local scale = interface_scale()
        print_what_is_at(parts, interface_ids, math.floor(x / scale), math.floor(y / scale))
    end
    print_tiled_parts(parts)
end

return under_mouse
