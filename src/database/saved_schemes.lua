-- The player's own colour schemes, which the Custom scheme switches between: each has a name, the
-- premade scheme it started from and the player's colours over it. Kept in the order they were
-- made, with the one that's picked remembered by its name.
local colour_scheme = require("src/game/colour_scheme")
local sprite_groups = require("src/game/sprite_groups")

local saved_schemes = {}

local schemes_key = "custom_schemes"
local selected_key = "custom_scheme_selected"

saved_schemes.longest_name = 24
-- The version of what an exported scheme holds. An import of another version is turned down.
saved_schemes.export_version = 1

---@class SavedScheme
---@field name string
---@field base string The key of the premade scheme it's drawn as, under its own colours.
---@field tint integer? Its own colour, 0xRRGGBB, which replaces everything of the base scheme's. Nil for the base scheme's look.
---@field part_tints table<string, integer> Its own colours for parts of the interface, by sprite_groups.colour_parts key.
---@field own_text_colours boolean Whether its text colours are used.
---@field heading_text integer
---@field body_text integer
---@field draft SchemeLook? Changes made since it was last saved, which are drawn but can still be reverted.

-- What a scheme is drawn as, without its name.
---@class SchemeLook
---@field base string
---@field tint integer?
---@field part_tints table<string, integer>
---@field own_text_colours boolean
---@field heading_text integer
---@field body_text integer

-- Whether two schemes are drawn the same.
---@param look SchemeLook
---@param other SchemeLook
---@return boolean
function saved_schemes.same_look(look, other)
    if look.base ~= other.base or look.tint ~= other.tint or look.own_text_colours ~= other.own_text_colours
        or look.heading_text ~= other.heading_text or look.body_text ~= other.body_text then
        return false
    end
    for part_key, rgb in pairs(look.part_tints) do
        if other.part_tints[part_key] ~= rgb then
            return false
        end
    end
    for part_key in pairs(other.part_tints) do
        if look.part_tints[part_key] == nil then
            return false
        end
    end
    return true
end

-- A copy of what a scheme is drawn as, to change without changing the scheme.
---@param look SchemeLook
---@return SchemeLook
function saved_schemes.copy_look(look)
    local part_tints = {}
    for part_key, rgb in pairs(look.part_tints) do
        part_tints[part_key] = rgb
    end
    return {
        base = look.base,
        tint = look.tint,
        part_tints = part_tints,
        own_text_colours = look.own_text_colours,
        heading_text = look.heading_text,
        body_text = look.body_text,
    }
end

---@param schemes SavedScheme[]
local function save_all(schemes)
    PersistentDB:SetStructuredData(schemes_key, schemes)
end

---@param schemes SavedScheme[]
---@param name string
---@return integer?
local function index_of(schemes, name)
    for index, scheme in ipairs(schemes) do
        if scheme.name == name then
            return index
        end
    end
    return nil
end

-- A name as the player typed it, tidied: without spaces around it and no longer than names can
-- be. Nil when nothing is left.
---@param text string
---@return string?
function saved_schemes.clean_name(text)
    local shortened = text:match("^%s*(.-)%s*$"):sub(1, saved_schemes.longest_name)
    -- Again, in case it was cut at a space.
    local trimmed = shortened:match("^(.-)%s*$")
    return trimmed ~= "" and trimmed or nil
end

-- The name, or the name with a number after it when another scheme has it already.
---@param schemes SavedScheme[]
---@param wanted string
---@return string
local function free_name(schemes, wanted)
    if index_of(schemes, wanted) == nil then
        return wanted
    end
    local number = 2
    while index_of(schemes, wanted .. " (" .. number .. ")") ~= nil do
        number = number + 1
    end
    return wanted .. " (" .. number .. ")"
end

---@param value any
---@return boolean # Whether it's a colour, 0xRRGGBB.
local function is_colour(value)
    return math.type(value) == "integer" and value >= 0 and value <= 0xFFFFFF
end

-- What a scheme is drawn as, built only from what it should hold, each checked: anything else in
-- it is left out. Nil and what's wrong when it isn't a look.
---@param look table
---@return SchemeLook?
---@return string? problem What to tell the player.
local function checked_look(look)
    local base = look.base
    if type(base) ~= "string" or base == colour_scheme.custom_key or colour_scheme.find(base) == nil then
        return nil, "That scheme starts from a scheme this plugin doesn't have"
    end
    if look.tint ~= nil and not is_colour(look.tint) then
        return nil, "That scheme's colour isn't a colour"
    end
    if not is_colour(look.heading_text) or not is_colour(look.body_text)
        or type(look.own_text_colours) ~= "boolean" then
        return nil, "That scheme's text colours aren't colours"
    end

    -- Parts this version doesn't know (from a newer one) are left out, not turned down.
    local part_tints = {}
    if type(look.part_tints) == "table" then
        for _, part in ipairs(sprite_groups.colour_parts) do
            local rgb = look.part_tints[part.key]
            if is_colour(rgb) then
                part_tints[part.key] = rgb
            end
        end
    end
    return {
        base = base,
        tint = look.tint,
        part_tints = part_tints,
        own_text_colours = look.own_text_colours,
        heading_text = look.heading_text,
        body_text = look.body_text,
    }, nil
end

---@param name any
---@return string?
local function checked_name(name)
    return type(name) == "string" and saved_schemes.clean_name(name) or nil
end

-- A scheme from what another player exported (see checked_look). Nil and what's wrong when it
-- isn't a scheme.
---@param imported table
---@return SavedScheme?
---@return string? problem What to tell the player.
function saved_schemes.from_import(imported)
    if imported.version ~= saved_schemes.export_version then
        return nil, "That scheme is from another version of the plugin"
    end
    local scheme, problem = checked_look(imported)
    if scheme == nil then
        return nil, problem
    end
    ---@cast scheme SavedScheme
    scheme.name = checked_name(imported.name) or "Imported scheme"
    return scheme, nil
end

-- The schemes, each as it should be. One saved broken (by an older version of the plugin) is
-- mended where it can be and left out where it can't, and the mended list saved.
---@return SavedScheme[]
function saved_schemes.all()
    local saved = PersistentDB:GetStructuredData(schemes_key)
    if type(saved) ~= "table" then
        return {}
    end
    local schemes = {}
    local was_mended = false
    for _, record in ipairs(saved) do
        local scheme = type(record) == "table" and checked_look(record) or nil
        if scheme ~= nil then
            ---@cast scheme SavedScheme
            scheme.name = free_name(schemes, checked_name(record.name) or "Unnamed scheme")
            scheme.draft = type(record.draft) == "table" and checked_look(record.draft) or nil
            if scheme.name ~= record.name or (record.draft ~= nil and scheme.draft == nil) then
                was_mended = true
            end
            schemes[#schemes + 1] = scheme
        else
            was_mended = true
        end
    end
    if was_mended then
        save_all(schemes)
    end
    return schemes
end

-- Where the picked scheme is, or the first when the picked one is gone.
---@param schemes SavedScheme[]
---@return integer
local function selected_index(schemes)
    return index_of(schemes, PersistentDB:GetString(selected_key) or "") or 1
end

-- The scheme that's picked, or the first when the picked one is gone. Nil when there are none.
---@return SavedScheme?
function saved_schemes.selected()
    local schemes = saved_schemes.all()
    return schemes[selected_index(schemes)]
end

---@param name string
function saved_schemes.select(name)
    PersistentDB:SetString(selected_key, name)
end

-- Adds a scheme and picks it. Its name gets a number after it if another scheme has it already.
---@param scheme SavedScheme
---@return string # The name it was saved with.
function saved_schemes.add(scheme)
    local schemes = saved_schemes.all()
    scheme.name = free_name(schemes, scheme.name)
    schemes[#schemes + 1] = scheme
    save_all(schemes)
    saved_schemes.select(scheme.name)
    return scheme.name
end

---@param name string
---@param new_name string
---@return string? # The name it was saved with, or nil when there's no scheme of that name.
function saved_schemes.rename(name, new_name)
    local schemes = saved_schemes.all()
    local index = index_of(schemes, name)
    if index == nil then
        return nil
    end
    local was_selected = selected_index(schemes) == index
    -- Taken out while the name is found, so it can keep its own.
    local scheme = table.remove(schemes, index)
    scheme.name = free_name(schemes, new_name)
    table.insert(schemes, index, scheme)
    save_all(schemes)
    if was_selected then
        saved_schemes.select(scheme.name)
    end
    return scheme.name
end

---@param name string
function saved_schemes.delete(name)
    local schemes = saved_schemes.all()
    local index = index_of(schemes, name)
    if index ~= nil then
        table.remove(schemes, index)
        save_all(schemes)
    end
end

-- Changes the scheme that's picked and saves it.
---@param change fun(scheme: SavedScheme)
function saved_schemes.change_selected(change)
    local schemes = saved_schemes.all()
    local index = selected_index(schemes)
    if schemes[index] ~= nil then
        change(schemes[index])
        save_all(schemes)
    end
end


-- What an exported scheme holds: the scheme as it's drawn (with its unsaved changes), its name and
-- the version of what's exported.
---@param scheme SavedScheme
---@return table
function saved_schemes.for_export(scheme)
    local export = saved_schemes.copy_look(scheme.draft or scheme)
    export.name = scheme.name
    export.version = saved_schemes.export_version
    return export
end


return saved_schemes
