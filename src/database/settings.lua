-- The player's choices from the settings page, saved between sessions. Everything is on unless
-- turned off, and the colour scheme is the classic one unless another is chosen.
local colour_scheme = require("src/game/colour_scheme")
local sprite_groups = require("src/game/sprite_groups")
local saved_schemes = require("src/database/saved_schemes")

local settings = {}

local scheme_key = "colour_scheme"
-- The one colour the custom scheme had before the player could save schemes of their own. It
-- becomes the first one's.
local old_custom_tint_key = "custom_tint"
local own_text_colours_key = "own_text_colours"
local heading_text_key = "heading_text"
local body_text_key = "body_text"
local textured_panels_key = "textured_panels"
local title_plates_key = "title_plates"
local window_x_key = "window_x"
local window_y_key = "window_y"
local window_width_key = "window_width"
local window_height_key = "window_height"
local default_window_width = 400
local default_window_height = 520

---@param option_key string
---@return string
local function saved_key(option_key)
    return "option_" .. option_key
end

---@param option_key string A key from sprite_groups.options.
---@return boolean
function settings.is_on(option_key)
    return PersistentDB:GetBool(saved_key(option_key)) ~= false
end

---@param option_key string
---@param on boolean
function settings.set_on(option_key, on)
    PersistentDB:SetBool(saved_key(option_key), on)
end

-- Whether the panels inside windows, like the Bank's item area, show the window's texture as they
-- did before 2019, and not the plain blue from after. Off unless turned on.
---@return boolean
function settings.has_textured_panels()
    return PersistentDB:GetBool(textured_panels_key) == true
end

---@param on boolean
function settings.set_textured_panels(on)
    PersistentDB:SetBool(textured_panels_key, on)
end

-- Whether big windows' titles, like Settings', sit on a red plate as long as the title. On unless
-- turned off.
---@return boolean
function settings.shows_title_plates()
    return PersistentDB:GetBool(title_plates_key) ~= false
end

---@param on boolean
function settings.set_title_plates(on)
    PersistentDB:SetBool(title_plates_key, on)
end

-- The player's choices for how windows are drawn.
---@return WindowLook
function settings.window_look()
    return { textured_panels = settings.has_textured_panels(), title_plates = settings.shows_title_plates() }
end

-- A saved text, or nil when nothing is saved under the key.
---@param key string
---@return string?
local function saved_text(key)
    local text = PersistentDB:GetString(key)
    return type(text) == "string" and text ~= "" and text or nil
end

---@return string # A key from colour_scheme.all.
function settings.colour_scheme()
    local key = saved_text(scheme_key)
    for _, scheme in ipairs(colour_scheme.all) do
        if scheme.key == key then
            return key
        end
    end
    return colour_scheme.classic_key
end

---@param key string
function settings.set_colour_scheme(key)
    PersistentDB:SetString(scheme_key, key)
end

-- A saved colour, or the default when none is saved. Saved as text ("4A87FF"): a number that was
-- never saved can't be told from black.
---@param key string
---@param default integer
---@return integer
local function saved_colour(key, default)
    return tonumber(saved_text(key) or "", 16) or default
end

---@param key string
---@param rgb integer
local function save_colour(key, rgb)
    PersistentDB:SetString(key, string.format("%06X", rgb))
end

---@param part_key string A key from sprite_groups.colour_parts.
---@return string
local function part_tint_key(part_key)
    return "part_tint_" .. part_key
end

-- The player's own colours for the parts of the interface in the premade schemes.
---@return table<string, integer>
local function premade_part_tints()
    local part_tints = {}
    for _, part in ipairs(sprite_groups.colour_parts) do
        part_tints[part.key] = tonumber(saved_text(part_tint_key(part.key)) or "", 16)
    end
    return part_tints
end

---@return boolean
local function is_custom()
    return settings.colour_scheme() == colour_scheme.custom_key
end

-- The saved scheme the custom scheme draws. The first is made when there's none yet: the custom
-- scheme's colour from before, with the colours the player gave the premade schemes.
---@return SavedScheme
local function custom_scheme()
    local scheme = saved_schemes.selected()
    if scheme == nil then
        saved_schemes.add({
            name = "My scheme",
            base = colour_scheme.classic_key,
            tint = saved_colour(old_custom_tint_key, colour_scheme.default_custom_tint),
            part_tints = premade_part_tints(),
            own_text_colours = PersistentDB:GetBool(own_text_colours_key) == true,
            heading_text = saved_colour(heading_text_key, colour_scheme.default_heading_text),
            body_text = saved_colour(body_text_key, colour_scheme.default_body_text),
        })
        scheme = saved_schemes.selected()
    end
    ---@cast scheme SavedScheme
    return scheme
end

-- What the chosen scheme is drawn as: a premade one with the player's colours over it, or the
-- saved scheme the custom one has picked, with its unsaved changes.
---@return SchemeLook
local function chosen_look()
    if is_custom() then
        local scheme = custom_scheme()
        return scheme.draft or scheme
    end
    return {
        base = settings.colour_scheme(),
        part_tints = premade_part_tints(),
        own_text_colours = PersistentDB:GetBool(own_text_colours_key) == true,
        heading_text = saved_colour(heading_text_key, colour_scheme.default_heading_text),
        body_text = saved_colour(body_text_key, colour_scheme.default_body_text),
    }
end

-- Changes the custom scheme's saved scheme without saving it: the change is drawn, and kept, until
-- it's saved or reverted.
---@param change fun(look: SchemeLook)
local function change_custom_scheme(change)
    custom_scheme()
    saved_schemes.change_selected(function (scheme)
        scheme.draft = scheme.draft or saved_schemes.copy_look(scheme)
        change(scheme.draft)
        -- Changed back to how it's saved: nothing to save.
        if saved_schemes.same_look(scheme.draft, scheme) then
            scheme.draft = nil
        end
    end)
end

-- Whether the custom scheme's saved scheme has changes that aren't saved.
---@return boolean
function settings.has_unsaved_changes()
    return is_custom() and custom_scheme().draft ~= nil
end

-- Saves the changes to the custom scheme's saved scheme.
function settings.save_changes()
    saved_schemes.change_selected(function (scheme)
        local draft = scheme.draft
        if draft == nil then
            return
        end
        scheme.base = draft.base
        scheme.tint = draft.tint
        scheme.part_tints = draft.part_tints
        scheme.own_text_colours = draft.own_text_colours
        scheme.heading_text = draft.heading_text
        scheme.body_text = draft.body_text
        scheme.draft = nil
    end)
end

-- Goes back to the custom scheme's saved scheme as it was last saved.
function settings.revert_changes()
    saved_schemes.change_selected(function (scheme) scheme.draft = nil end)
end

-- The custom scheme's own colour, 0xRRGGBB, or nil while it's drawn as the scheme it started from.
---@return integer?
function settings.custom_tint()
    local scheme = custom_scheme()
    return (scheme.draft or scheme).tint
end

-- The colour the custom scheme is drawn as without its own: the one of the scheme it started from.
---@return integer
function settings.custom_base_tint()
    return colour_scheme.tint_of(custom_scheme().base) or colour_scheme.default_custom_tint
end

---@param rgb integer? Nil for the look of the scheme it started from again.
function settings.set_custom_tint(rgb)
    change_custom_scheme(function (look) look.tint = rgb end)
end

---@return boolean # Whether the player's own text colours are used.
function settings.has_own_text_colours()
    return chosen_look().own_text_colours
end

---@param on boolean
function settings.set_own_text_colours(on)
    if is_custom() then
        change_custom_scheme(function (look) look.own_text_colours = on end)
    else
        PersistentDB:SetBool(own_text_colours_key, on)
    end
end

---@return integer
function settings.heading_text()
    return chosen_look().heading_text
end

---@param rgb integer
function settings.set_heading_text(rgb)
    if is_custom() then
        change_custom_scheme(function (look) look.heading_text = rgb end)
    else
        save_colour(heading_text_key, rgb)
    end
end

---@return integer
function settings.body_text()
    return chosen_look().body_text
end

---@param rgb integer
function settings.set_body_text(rgb)
    if is_custom() then
        change_custom_scheme(function (look) look.body_text = rgb end)
    else
        save_colour(body_text_key, rgb)
    end
end

-- The tint of the chosen colour scheme, or nil for the classic look.
---@return integer?
function settings.tint()
    local look = chosen_look()
    return look.tint or colour_scheme.tint_of(look.base)
end

-- The player's own colour for a part of the interface, or nil while it's drawn as the scheme has
-- it. The premade schemes share these; each saved scheme has its own.
---@param part_key string
---@return integer?
function settings.part_tint(part_key)
    return chosen_look().part_tints[part_key]
end

---@param part_key string
---@param rgb integer? Nil for the scheme's colour again.
function settings.set_part_tint(part_key, rgb)
    if is_custom() then
        change_custom_scheme(function (look) look.part_tints[part_key] = rgb end)
    else
        PersistentDB:SetString(part_tint_key(part_key), rgb and string.format("%06X", rgb) or "")
    end
end

-- Saves the look as it is now as a scheme of the player's own, and switches to it.
---@param name string
---@return string # The name it was saved with: another scheme may have had it already.
function settings.save_look_as(name)
    local scheme = saved_schemes.copy_look(chosen_look())
    ---@cast scheme SavedScheme
    scheme.name = name
    local saved_name = saved_schemes.add(scheme)
    settings.set_colour_scheme(colour_scheme.custom_key)
    return saved_name
end

-- Where the settings window was when it was last closed, or nil before it's been closed.
---@return integer? x
---@return integer? y
function settings.window_position()
    local x, y = PersistentDB:GetInt(window_x_key), PersistentDB:GetInt(window_y_key)
    if x == nil or y == nil then
        return nil, nil
    end
    return x, y
end

-- How big the settings window was when it was last closed, or its size to start with.
---@return integer width
---@return integer height
function settings.window_size()
    return PersistentDB:GetInt(window_width_key) or default_window_width,
        PersistentDB:GetInt(window_height_key) or default_window_height
end

---@param x number
---@param y number
---@param width number
---@param height number
function settings.set_window_bounds(x, y, width, height)
    PersistentDB:SetInt(window_x_key, math.floor(x))
    PersistentDB:SetInt(window_y_key, math.floor(y))
    PersistentDB:SetInt(window_width_key, math.floor(width))
    PersistentDB:SetInt(window_height_key, math.floor(height))
end

-- Everything the chosen look is drawn in. A saved scheme with a colour of its own is drawn in
-- that alone, without the images and colours of the scheme it started from.
---@return SchemeColours
function settings.colours()
    local look = chosen_look()
    local base = (look.tint == nil and colour_scheme.find(look.base)) or {}
    return {
        tint = look.tint or base.tint,
        part_tints = base.part_tints,
        own_part_tints = look.part_tints,
        sprite_tints = base.sprite_tints,
        image_set = base.image_set,
        heading_text = look.own_text_colours and look.heading_text or nil,
        body_text = look.own_text_colours and look.body_text or nil,
    }
end

return settings
