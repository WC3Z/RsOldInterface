-- Exporting the player's own schemes and importing them again.
package.path = "./?.lua;" .. package.path
local stored = {}
PersistentDB = {
    GetStructuredData = function (_, key) return stored[key] end,
    SetStructuredData = function (_, key, value) stored[key] = value; return true end,
    GetString = function (_, key) return stored[key] or "" end,
    SetString = function (_, key, value) stored[key] = value; return true end,
}
local saved_schemes = require("src/database/saved_schemes")
local base64 = require("src/utils/base64_utils")
local json = require("src/utils/json_utils")

local scheme = {
    name = "Dusk",
    base = "darkscape",
    tint = 0x4A87FF,
    part_tints = { tabs = 0x112233 },
    own_text_colours = true,
    heading_text = 0xFCC907,
    body_text = 0xA6C7D6,
    draft = {
        base = "darkscape",
        tint = 0x102030,
        part_tints = { tabs = 0x112233, buttons = 0x445566 },
        own_text_colours = true,
        heading_text = 0xFCC907,
        body_text = 0xA6C7D6,
    },
}

-- An export holds the scheme as it's drawn, with its name and version, and imports as it was.
local exported = saved_schemes.for_export(scheme)
assert(exported.tint == 0x102030 and exported.part_tints.buttons == 0x445566, "the unsaved changes, as they're drawn")
assert(exported.draft == nil and exported.name == "Dusk" and exported.version == saved_schemes.export_version, "once, with its name and version")
local token = base64.encode(json.encode(exported))
local imported = saved_schemes.from_import(json.decode(base64.decode(token)))
assert(imported and imported.name == "Dusk" and imported.base == "darkscape" and imported.tint == 0x102030, "a token imports as it was")
assert(imported.part_tints.tabs == 0x112233 and imported.part_tints.buttons == 0x445566 and imported.own_text_colours == true, "every part of it")
assert(imported.version == nil, "without the version, which only the export needs")

-- Each import is checked; what's wrong is told.
local function import(changes)
    local import_table = json.decode(json.encode(exported))
    for key, value in pairs(changes) do
        import_table[key] = value ~= "nil" and value or nil
    end
    return saved_schemes.from_import(import_table)
end
for description, changes in pairs({
    ["another version"] = { version = 2 },
    ["no version"] = { version = "nil" },
    ["a base that doesn't exist"] = { base = "rainbow" },
    ["the custom scheme as a base"] = { base = "custom" },
    ["a tint that isn't a colour"] = { tint = "blue" },
    ["a tint too big"] = { tint = 0x1000000 },
    ["a negative tint"] = { tint = -1 },
    ["a float tint"] = { tint = 1.5 },
    ["a missing text colour"] = { heading_text = "nil" },
    ["own text colours that aren't a boolean"] = { own_text_colours = 1 },
}) do
    local result, problem = import(changes)
    assert(result == nil and type(problem) == "string", description .. " is turned down")
end

-- What can be left out or tidied is, rather than turning the whole scheme down.
local no_tint = import({ tint = "nil" })
assert(no_tint and no_tint.tint == nil, "no colour of its own is fine")
local tidied = import({ name = "   A name far too long to be shown in the dropdown   " })
assert(tidied.name == "A name far too long to b", "a name is trimmed and shortened: " .. tidied.name)
assert(import({ name = "A name that is cut at a space" }).name == "A name that is cut at a", "without a space left at the end")
assert(import({ name = "  " }).name == "Imported scheme" and import({ name = 5 }).name == "Imported scheme", "without one, it gets one")
local parts = import({ part_tints = { tabs = 0x010101, unknown_part = 0x020202, buttons = "red" } }).part_tints
assert(parts.tabs == 0x010101 and parts.unknown_part == nil and parts.buttons == nil, "only parts it knows, with colours, are kept")
assert(next(import({ part_tints = "nope" }).part_tints) == nil, "part colours that aren't a table are left out")
assert(import({ draft = exported, extra = true }).draft == nil, "and nothing it shouldn't hold is kept")

-- Schemes saved broken by an older version (an import without checks) are mended when read.
local look = { base = "classic", part_tints = {}, own_text_colours = false, heading_text = 1, body_text = 2 }
local function with(changes)
    local copy = {}
    for key, value in pairs(look) do copy[key] = value end
    for key, value in pairs(changes) do copy[key] = value end
    return copy
end
stored.custom_schemes = {
    with({}),
    with({ name = "Fine", draft = with({ heading_text = "gold" }) }),
    with({ name = "Fine" }),
    with({ name = "No base", base = 5 }),
    "not a scheme",
}
local mended = saved_schemes.all()
local mended_names = {}
for _, scheme in ipairs(mended) do mended_names[#mended_names + 1] = scheme.name end
assert(table.concat(mended_names, ",") == "Unnamed scheme,Fine,Fine (2)", "names given or made unique, broken schemes left out: " .. table.concat(mended_names, ","))
assert(mended[2].draft == nil, "a broken unsaved copy is dropped")
assert(#stored.custom_schemes == 3 and stored.custom_schemes[1].name == "Unnamed scheme", "and the mended list is saved")
saved_schemes.select("Unnamed scheme")
assert(saved_schemes.selected().name == "Unnamed scheme", "so it can be picked by its name")

print("saved_schemes_test: exporting and importing schemes passed")
