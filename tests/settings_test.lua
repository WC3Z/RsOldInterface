-- The plugin's page and its settings window against a fake prettyui and PersistentDB.
package.path = "./?.lua;" .. package.path
local stored = { option_backgrounds = false }
local function get(_, key) return stored[key] end
local function set(_, key, value) stored[key] = value; return true end
-- Structured data is saved as a copy, as the game serialises it.
local function copied(value)
    if type(value) ~= "table" then return value end
    local copy = {}
    for key, item in pairs(value) do copy[key] = copied(item) end
    return copy
end
PersistentDB = {
    GetBool = get, SetBool = set, GetInt = get, SetInt = set,
    GetString = function (_, key) return stored[key] or "" end,
    SetString = set,
    GetStructuredData = function (_, key) return copied(stored[key]) end,
    SetStructuredData = function (_, key, value) stored[key] = copied(value); return true end,
}
local handlers = {}
Event = {}
for _, name in ipairs({ "ContentLayerReady", "Logic", "KeyDown" }) do
    Event[name] = {
        Subscribe = function (_, f) handlers[name] = f end,
        Unsubscribe = function () assert(handlers[name], name .. " is only unsubscribed from when subscribed") handlers[name] = nil end,
    }
end
GameKey = { ESCAPE = "escape" }
id = { Component = { TOPLEVEL_V2__GAME_AREA = 1 } }
ui = { Interfaces = { GetComponent = function () return { width = 1000, height = 800 } end } }

-- What the window last built: everything added to it, whichever tab it's in. Colour pickers and
-- their hex fields are in the order added: in the custom scheme its colour, then one per part,
-- then the headings' and the other text's.
local built
local builds = 0
-- What the plugin's page last built.
local content
local function fake_page(record)
    local page = {
        AddTitle = function () end,
        AddText = function () end,
        AddCheckboxButton = function (_, items, options)
            -- The parts' checkboxes come first, then the ones for how windows are drawn.
            local name = record.checkboxes == nil and "checkboxes" or "panel_checkbox"
            record[name] = { items = items, options = options }
        end,
        -- The scheme's dropdown, then in the custom scheme the one of the player's own schemes.
        AddComboBox = function (_, options)
            local name = record.dropdown == nil and "dropdown" or "saved_dropdown"
            record[name] = options
            return {}
        end,
        AddColourPicker = function (_, options)
            local picker = { options = options, SetValue = function (self, value, notify) self.value = value; self.notified = notify end }
            record.pickers[#record.pickers + 1] = picker
            return picker
        end,
        AddTextField = function (_, options)
            local field = { options = options, SetText = function (self, text) self.text = text end }
            record.fields[#record.fields + 1] = field
            return field
        end,
        AddSimpleButton = function (_, label, action, options)
            local button = { options = options or {} }
            button.disabled = button.options.disabled == true
            button.SetDisabled = function (self, disabled) self.disabled = disabled end
            record.buttons[label] = action
            record.button_states[label] = button
            return button
        end,
        Destroy = function () record.destroyed = true end,
    }
    page.AddTabs = function (_, labels, options)
        record.tabs = labels
        record.tabs_options = options
        record.shown_tab = options.activeIndex
        return { GetPage = function () return page end, GetActiveIndex = function () return record.shown_tab end, SetActive = function () end }
    end
    return page
end
-- The small window last opened over the game.
local dialog
local function fake_dialog(options)
    dialog = { options = options, Destroy = function (self) self.destroyed = true end }
    local field
    if options.content then
        options.content({ AddTextField = function (_, field_options)
            field = { options = field_options, text = field_options.text or "" }
            field.GetText = function (self) return self.text end
            return field
        end })
    end
    dialog.field = field
    -- Presses one of its buttons by label; it closes when the button says so.
    dialog.press = function (self, label)
        for _, action in ipairs(options.actions or {}) do
            if action.label == label and action.onClick() == true then
                self.destroyed = true
            end
        end
    end
    return dialog
end
prettyui = {
    Dialog = { new = function (_, options) return fake_dialog(options) end },
    Confirm = { new = function (_, options)
        return fake_dialog({ title = options.title, actions = {
            { label = options.cancelLabel, onClick = function () return true end },
            { label = options.confirmLabel, onClick = function () options.onConfirm(); return true end },
        } })
    end },
    CheckboxButton = { getSize = function () return 200, 100 end },
    SimpleView = { new = function ()
        content = { pickers = {}, fields = {}, buttons = {}, button_states = {} }
        return fake_page(content)
    end },
    Window = { new = function (_, options)
        builds = builds + 1
        built = { pickers = {}, fields = {}, buttons = {}, button_states = {}, options = options }
        local window = fake_page(built)
        window.root = { x = options.x or 100, y = options.y or 50, width = options.width, height = options.height }
        window.SetSize = function () end
        window.Close = function (self)
            options.onClose(self)
            built.destroyed = true
        end
        built.window = window
        return window
    end },
}

local sprite_groups = require("src/game/sprite_groups")
local colour_scheme = require("src/game/colour_scheme")
local settings = require("src/database/settings")
local saved_schemes = require("src/database/saved_schemes")
local settings_window = require("src/interface/settings_window")
local content_view = require("src/interface/content_view")
local changes = 0
settings_window.start(function () changes = changes + 1 end)
content_view.start()
local update_handler = handlers.Logic

-- The plugin's page has a button that opens the settings window.
handlers.ContentLayerReady({ component = { width = 400, height = 300 } })
assert(built == nil, "the window isn't open before it's asked for")
local function open() content.buttons["Open settings"]() end
open()
assert(built.options.width == 400 and built.options.x == nil, "the window opens at its size to start with, where prettyui puts it")
assert(#built.tabs == 3 and built.shown_tab == 1, "with three tabs, on the first")
assert(#built.checkboxes.items == #sprite_groups.options, "every option is shown")
for _, item in ipairs(built.checkboxes.items) do
    assert(item.selected == (item.value ~= "backgrounds"), item.value .. " shows its saved state")
end

built.checkboxes.options.onChange(nil, {}, "text_colours", false)
assert(stored.option_text_colours == false, "turning text colours off is saved")
assert(not settings.is_on("text_colours"), "and read back")
assert(changes == 1, "the swapping starts again")

-- Panels are the plain blue of 2019 unless the player wants the texture from before.
assert(not settings.has_textured_panels() and not built.panel_checkbox.items[1].selected, "plain panels when nothing is saved")
built.panel_checkbox.options.onChange(nil, {}, "textured_panels", true)
assert(settings.has_textured_panels() and changes == 2, "turning textured panels on is saved, and the swapping starts again")
built.panel_checkbox.options.onChange(nil, {}, "textured_panels", false)

-- Big windows' titles sit on a red plate unless the player turns it off.
assert(settings.shows_title_plates() and built.panel_checkbox.items[2].selected, "title plates when nothing is saved")
assert(settings.window_look().title_plates == true and settings.window_look().textured_panels == false, "both are in the window look")
local changes_before_plates = changes
built.panel_checkbox.options.onChange(nil, {}, "title_plates", false)
assert(not settings.shows_title_plates() and settings.window_look().title_plates == false, "turning the plates off is saved")
assert(not settings.has_textured_panels(), "and leaves the panels as they were")
built.panel_checkbox.options.onChange(nil, {}, "title_plates", true)
assert(settings.shows_title_plates() and changes == changes_before_plates + 2, "and on again, the swapping starting again each time")
changes = changes_before_plates

-- Opening the window again builds it again, from the saved states.
open()
for _, item in ipairs(built.checkboxes.items) do
    if item.value == "text_colours" then
        assert(not item.selected, "text colours shows as off")
    end
end

-- The colour scheme: classic until another is chosen.
local part_count = #sprite_groups.colour_parts
assert(settings.colour_scheme() == "classic" and settings.tint() == nil, "classic, untinted, when nothing is saved")
assert(colour_scheme.all[built.dropdown.selectedID].key == "classic", "the dropdown shows the classic scheme")
assert(#built.dropdown.entries == #colour_scheme.all, "every scheme is in the dropdown")
assert(#built.pickers == part_count + 2, "pickers for each part and the two text colours")

local crimson_index, custom_index
for index, scheme in ipairs(colour_scheme.all) do
    if scheme.key == "crimson" then crimson_index = index end
    if scheme.key == "custom" then custom_index = index end
end
local crimson = colour_scheme.all[crimson_index].tint

-- Choosing a scheme builds the page again, on the next update, showing the Colours tab.
local builds_before = builds
built.dropdown.onChange(nil, crimson_index)
assert(settings.colour_scheme() == "crimson" and settings.tint() == crimson, "choosing a scheme is saved")
assert(changes == 4, "and the swapping starts again")
assert(builds == builds_before, "the window isn't built again while the dropdown is still telling of the change")
built.tabs_options.onChange(nil, 2)
update_handler()
assert(builds == builds_before + 1 and built.shown_tab == 2, "but on the next update, on the tab the player was on")
update_handler()
assert(builds == builds_before + 1, "once")
assert(colour_scheme.all[built.dropdown.selectedID].key == "crimson", "the dropdown shows the chosen scheme")
assert(built.pickers[1].options.value == crimson * 256 + 0xFF, "a part's picker starts from the scheme's colour")

-- The custom scheme has its colour to pick.
built.dropdown.onChange(nil, custom_index)
update_handler()
assert(settings.colour_scheme() == "custom" and settings.tint() == colour_scheme.default_custom_tint, "the custom scheme starts with the default colour")
assert(#built.pickers == 1 + part_count + 2, "it has a picker for its colour too")

local main_picker, main_field = built.pickers[1], built.fields[1]
assert(main_picker.options.value == colour_scheme.default_custom_tint * 256 + 0xFF, "the scheme's picker shows its colour")
assert(main_field.options.text == "#4A87FF", "and its field the same colour as hex")
assert(main_picker.options.inline and main_field.options.inline, "picker and field are on the label's row")
main_picker.options.onChange(nil, 0x102030FF)
assert(settings.tint() == 0x102030, "a picked colour is the scheme's tint")
assert(main_field.text == "#102030", "and the field follows the picker")

-- A colour can be typed too.
main_field.options.onSubmit(main_field, "#A0B0C0")
assert(settings.tint() == 0xA0B0C0, "a typed colour is used")
assert(main_picker.value == 0xA0B0C0FF and main_picker.notified == false, "and the picker follows the field")
main_field.options.onSubmit(main_field, "40ff80")
assert(settings.tint() == 0x40FF80 and main_field.text == "#40FF80", "without the # and in small letters too, shown tidied")
main_field.options.onSubmit(main_field, "blue")
assert(settings.tint() == 0x40FF80 and main_field.text == "#40FF80", "something that isn't a colour changes nothing, and the field shows the colour again")
main_field.options.onSubmit(main_field, "")
assert(settings.tint() == nil and settings.colours().image_set == nil, "clearing the colour draws the scheme it started from, classic blue")
assert(main_field.text == "" and main_picker.value == colour_scheme.default_custom_tint * 256 + 0xFF, "with no value shown")
main_field.options.onSubmit(main_field, "40ff80")
update_handler()
assert(built.pickers[2].options.value == 0x40FF80FF, "the parts' pickers start from the scheme's new colour")

-- A part of the interface is drawn as the scheme has it until it gets a colour of its own.
local tabs_index
for index, part in ipairs(sprite_groups.colour_parts) do
    if part.key == "tabs" then tabs_index = index end
end
local tabs_picker, tabs_field = built.pickers[1 + tabs_index], built.fields[1 + tabs_index]
assert(next(settings.colours().own_part_tints) == nil, "no part has its own colour when nothing is saved")
assert(tabs_field.options.text == "", "a part without its own colour shows no value")
tabs_field.options.onSubmit(tabs_field, "#112233")
assert(settings.colours().own_part_tints.tabs == 0x112233, "a part's typed colour is used")
assert(settings.tint() == 0x40FF80, "and the scheme's colour stays as it was")
tabs_field.options.onSubmit(tabs_field, "  ")
assert(settings.colours().own_part_tints.tabs == nil, "clearing a part's colour has the scheme's again")
assert(tabs_field.text == "" and tabs_picker.value == 0x40FF80FF, "and shows no value, the picker back at the scheme's colour")
tabs_picker.options.onChange(nil, 0x445566FF)
assert(settings.colours().own_part_tints.tabs == 0x445566 and tabs_field.text == "#445566", "a part's picked colour is used and shown")

-- The premade schemes share their part colours; the custom scheme's are its own.
built.dropdown.onChange(nil, crimson_index)
update_handler()
assert(settings.colours().own_part_tints.tabs == nil and built.fields[tabs_index].options.text == "", "a premade scheme doesn't have the custom scheme's colours")
built.fields[tabs_index].options.onSubmit(built.fields[tabs_index], "#778899")
assert(settings.colours().own_part_tints.tabs == 0x778899, "and gets colours of its own")
assert(colour_scheme.sprite_tint(settings.colours(), "RS3_CHILD_TAB_SELECTED", "tabs") == 0x778899, "which come before the scheme's colour")
assert(colour_scheme.sprite_tint(settings.colours(), "RS3_BTN_MAIN_NEUTRAL_0", "buttons") == crimson, "which the other parts have")
built.dropdown.onChange(nil, custom_index)
update_handler()
assert(settings.colours().own_part_tints.tabs == 0x445566 and built.fields[1 + tabs_index].options.text == "#445566", "the custom scheme kept its own")
built.dropdown.onChange(nil, crimson_index)
update_handler()
assert(built.fields[tabs_index].options.text == "#778899", "and the page shows the premade one's")
built.buttons["Use the scheme's colours for all parts"]()
assert(next(settings.colours().own_part_tints) == nil, "the button gives every part the scheme's colour again")
assert(built.fields[tabs_index].text == "", "and their values are cleared")

-- Schemes of the player's own: the custom scheme draws the one picked, by name.
local function pick_custom()
    built.dropdown.onChange(nil, custom_index)
    update_handler()
end
pick_custom()
assert(#built.saved_dropdown.entries == 1 and built.saved_dropdown.entries[1].label == "My scheme (unsaved)", "the first is made from the custom scheme's colour, the changes since not saved")
built.buttons["Save changes"]()
update_handler()
local my_scheme_tint = settings.tint()

-- A premade scheme, with the player's colours, is saved under a name and picked.
built.dropdown.onChange(nil, crimson_index)
update_handler()
built.fields[tabs_index].options.onSubmit(built.fields[tabs_index], "#010203")
built.buttons["Save as a custom scheme"]()
assert(dialog.field.text == "Crimson", "the name starts as the scheme's")
dialog.field.text = "   "
dialog:press("Save")
assert(not dialog.destroyed and #saved_schemes.all() == 1, "a blank name saves nothing, and the window stays")
dialog.field.text = "  Red day  "
dialog:press("Save")
assert(dialog.destroyed, "a name saves it")
update_handler()
assert(settings.colour_scheme() == "custom", "and switches to the custom scheme")
assert(built.saved_dropdown.entries[built.saved_dropdown.selectedID].label == "Red day", "with it picked, its name tidied")
assert(settings.tint() == crimson and settings.custom_tint() == nil, "drawn as crimson, with no colour of its own")
assert(settings.colours().own_part_tints.tabs == 0x010203, "with the colours it had")

-- A scheme saved from one with its own images keeps them until it gets a colour of its own.
stored.colour_scheme = "darkscape"
settings.save_look_as("Dark")
assert(settings.colours().image_set == "darkscape", "a scheme saved from DarkScape keeps its images")
settings.set_custom_tint(0x203040)
assert(settings.colours().image_set == nil and settings.colours().tint == 0x203040, "a colour of its own replaces them")
settings.set_custom_tint(nil)
assert(settings.colours().image_set == "darkscape", "and clearing it brings them back")
assert(not settings.has_unsaved_changes(), "with nothing to save, as that's how it's saved")

-- Switching between them.
update_handler()
open()
local names = {}
for _, entry in ipairs(built.saved_dropdown.entries) do names[#names + 1] = entry.label end
assert(table.concat(names, ",") == "My scheme,Red day,Dark", "in the order they were made")
local changes_before_pick = changes
built.saved_dropdown.onChange(nil, 1)
update_handler()
assert(settings.tint() == my_scheme_tint and changes == changes_before_pick + 1, "picking one draws it")

-- New copies the one that's picked; a name that's taken gets a number.
built.buttons["New"]()
assert(dialog.field.text == "My scheme", "the name starts as the picked one's")
dialog:press("Save")
update_handler()
assert(built.saved_dropdown.entries[built.saved_dropdown.selectedID].label == "My scheme (2)", "a taken name gets a number")
assert(settings.tint() == my_scheme_tint, "with the same colours")

-- Renaming keeps it picked; a name can be kept.
built.buttons["Rename"]()
dialog.field.text = "Copy"
dialog:press("Save")
update_handler()
assert(built.saved_dropdown.entries[built.saved_dropdown.selectedID].label == "Copy", "renamed and still picked")
built.buttons["Rename"]()
dialog:press("Save")
update_handler()
assert(built.saved_dropdown.entries[built.saved_dropdown.selectedID].label == "Copy", "keeping its name doesn't number it")

-- Deleting asks first, then picks the first that's left.
built.buttons["Delete"]()
dialog:press("Cancel")
assert(#saved_schemes.all() == 4, "cancelling keeps it")
built.buttons["Delete"]()
dialog:press("Delete")
update_handler()
assert(#saved_schemes.all() == 3 and built.saved_dropdown.entries[built.saved_dropdown.selectedID].label == "My scheme", "deleting it picks the first")

-- Changes to a saved scheme are drawn straight away, but kept only once they're saved.
local function saved_scheme_entry()
    return built.saved_dropdown.entries[built.saved_dropdown.selectedID].label
end
settings.save_changes()
update_handler()
local save_button, revert_button = built.button_states["Save changes"], built.button_states["Revert"]
assert(save_button.disabled and revert_button.disabled, "nothing to save or revert to start with")
local saved_tint = settings.tint()
local main_choice_field = built.fields[1]
main_choice_field.options.onSubmit(main_choice_field, "#ABCDEF")
assert(settings.tint() == 0xABCDEF, "a change is drawn")
assert(not save_button.disabled and not revert_button.disabled, "and can be saved or reverted")
local scheme_tabs_field = built.fields[1 + tabs_index]
scheme_tabs_field.options.onSubmit(scheme_tabs_field, "#123123")
built.buttons["Use the scheme's colours for all parts"]()
assert(next(settings.colours().own_part_tints) == nil, "even giving every part the scheme's colour")
built.buttons["Revert"]()
update_handler()
assert(settings.tint() == saved_tint and built.fields[1].options.text == string.format("#%06X", saved_tint), "reverting goes back to the saved colours")
assert(settings.colours().own_part_tints.tabs == 0x445566, "its parts' too")
assert(not settings.has_unsaved_changes() and built.button_states["Save changes"].disabled, "with nothing left to save")

built.fields[1].options.onSubmit(built.fields[1], "#ABCDEF")
update_handler()
assert(saved_scheme_entry():find("%(unsaved%)$"), "a scheme with unsaved changes is marked")
local unsaved_name = saved_schemes.selected().name
built.saved_dropdown.onChange(nil, 2)
update_handler()
built.saved_dropdown.onChange(nil, 1)
update_handler()
assert(saved_schemes.selected().name == unsaved_name and settings.tint() == 0xABCDEF, "and keeps them while another is picked")
built.buttons["Save changes"]()
update_handler()
assert(settings.tint() == 0xABCDEF and not settings.has_unsaved_changes(), "saving keeps them")
assert(not saved_scheme_entry():find("unsaved") and saved_schemes.selected().tint == 0xABCDEF, "in the scheme itself")
built.fields[1].options.onSubmit(built.fields[1], "")
built.buttons["Save changes"]()
assert(saved_schemes.selected().tint == nil, "taking its colour away can be saved too")
settings.set_custom_tint(0xABCDEF)
settings.save_changes()
update_handler()

-- A dialog closes with the window.
built.buttons["Rename"]()
local open_dialog = dialog
built.window:Close()
assert(open_dialog.destroyed, "closing the window closes its dialog")
open()

-- A scheme can have its own images, with colours for what they leave out.
stored.colour_scheme = "darkscape"
local darkscape = settings.colours()
assert(darkscape.image_set == "darkscape", "DarkScape has its own images")
assert(darkscape.tint == nil, "and no tint for everything: what it has no image of is drawn as in the classic scheme")
assert(colour_scheme.sprite_tint(darkscape, "RS3_MODAL_WINDOW_1_SIDE_TILE", "frames") ~= nil, "but for the pieces it built differently, which have its colours")
assert(colour_scheme.sprite_tint(darkscape, "RS3_BTN_MAIN_NEUTRAL_0", "buttons") == nil, "buttons, which it kept, have none")
assert(colour_scheme.part_tint(darkscape, "backgrounds") ~= nil, "plain panels have its background colour")
assert(colour_scheme.sprite_tint({ tint = 1, part_tints = { tabs = 2 }, sprite_tints = { { pattern = "^A", tint = 3 } } }, "AB", "tabs") == 3, "a tint for sprites of a name comes first")
assert(colour_scheme.sprite_tint({ tint = 1, part_tints = { tabs = 2 }, sprite_tints = { { pattern = "^A", tint = 3 } } }, "B", "tabs") == 2, "then the part's")
assert(colour_scheme.sprite_tint({ own_part_tints = { tabs = 4 }, part_tints = { tabs = 2 }, sprite_tints = { { pattern = "^A", tint = 3 } } }, "AB", "tabs") == 4, "and the player's own for the part before both")
local part_keys = {}
for _, part in ipairs(sprite_groups.colour_parts) do
    part_keys[part.key] = true
end
for _, scheme in ipairs(colour_scheme.all) do
    for part_key in pairs(scheme.part_tints or {}) do
        assert(part_keys[part_key], scheme.key .. "'s " .. part_key .. " is a part of the interface")
    end
end

stored.colour_scheme = "gone"
assert(settings.colour_scheme() == "classic", "a scheme that no longer exists falls back to classic")

-- What the schemes do to colours.
assert(colour_scheme.multiplied(0xFFFFFF, 0xFF8040) == 0xFF8040, "an untinted part takes the tint")
assert(colour_scheme.multiplied(0x808080, 0xFF0000) == 0x800000, "the game's own tint stays under it")
assert(colour_scheme.tinted(0x152648, 0xFF0000) == 0x480000, "a plain colour keeps its brightness in the tint's colour")
assert(colour_scheme.tinted_text(0xFCC907, 0xFF0000) == 0xFCC907, "gold text stays gold")
local body_text = colour_scheme.tinted_text(0xA6C7D6, 0xFF0000)
assert(body_text >> 16 == 0xD6 and body_text & 0xFF < 0xD6, "blue-grey text leans to the tint and stays light")
assert(colour_scheme.part_tint({ tint = 0x111111, part_tints = { tabs = 0x222222 } }, "tabs") == 0x222222, "a part's own tint comes first")
assert(colour_scheme.part_tint({ tint = 0x111111, part_tints = { tabs = 0x222222 } }, "buttons") == 0x111111, "then the scheme's")
assert(colour_scheme.part_tint({}, "buttons") == nil, "and none in the classic scheme")

-- Which part of the interface a sprite belongs to.
for sprite_name, part_key in pairs({
    RS3_PARENT_FRAME_SIDE_TILE = "big_frames",
    RS3_HUD_WINDOW_CORNER_TOP = "hud_frames",
    RS3_CONTENT_FRAME_0 = "content_frames",
    RS3_PARENT_BANNER_BAR_TILE = "big_title_bars",
    RS3_CHILD_HEADER_TILE = "docked_title_bars",
    RS3_MODAL_WINDOW_1_TITLE_TILE = "modal_title_bars",
    RS3_CHILD_TAB_SELECTED = "docked_tabs",
    RS3_PARENT_TAB_CURRENT_LEFT = "big_tabs",
    BANK_TABS_HORIZONTAL_2 = "bank_tabs",
    RS3_BTN_CHILD_TAB_SCROLL_SML_0 = "docked_tabs",
    RS3_CHILD_CONTENT_TILE = "backgrounds",
    RS3_CONTENT_FRAME_4 = "backgrounds",
    RS3_BTN_MAIN_NEUTRAL_0 = "buttons",
    BUTTON_CORNERED_POSITIVE = "accept_buttons",
    BUTTON_ACCORDION_24PX = "buttons",
    RS3_BTN_MODAL_WINDOW_1_CLOSE_NML = "small_buttons",
    RS3_BTN_INCREASE_ACTIVE_SMALL = "small_buttons",
    RS3_BTN_DECREASE_OVER = "small_buttons",
    RS3_CHILD_CLOSE_BUTTON_BACKING = "small_buttons",
    RS3_BTN_DROPDOWN_3 = "dropdowns",
    DROPDOWN_DEFAULT_ARROW = "dropdowns",
    RS3_BTN_CHECKBOX_SMALL_1 = "checkboxes",
    RS3_BTN_RADIO_ON = "checkboxes",
    CHECKBOX_DEFAULT = "checkboxes",
    SCROLLBAR_V2_0 = "scrollbars",
    SCROLLBAR_DRAGGER_V2_1 = "scrollbars",
    RS3_CHILD_SCROLL_BAR_VERTICAL_DRAGGER_TILE = "scrollbars",
    RS3_SLIDER_BAR_TILE = "sliders",
    RS3_BTN_ADJUST_SLIDER_2 = "sliders",
    RS3_CONTENT_CONTAINER_12 = "rows",
    RS3_CONTEXTUAL_INPUT_BOX_3 = "rows",
    INPUT_DEFAULT = "rows",
    RS3_CHILD_FRAME_SIDE = "docked_frames",
    RS3_MAIN_MODAL_SIDE_TILE = "modal_frames",
    RS3_MODAL_WINDOW_1_SIDE_TILE = "modal_frames",
    RS3_MAIN_MODAL_HEADER_TILE = "modal_title_bars",
    RS3_HUD_WINDOW_COMPACT_SIDE_TILE = "hud_frames",
    RS3_HUD_WINDOW_CONTENT_TILE = "backgrounds",
    RS3_CONTENT_FRAME_4 = "backgrounds",
    RS3_PARENT_CONTENT_TAB_FRAME_3 = "content_frames",
    RS3_ICON_SLOT_40PX_0 = "frames",
    RS3_BTN_MAIN_POSITIVE_MOBILE_3 = "accept_buttons",
    RS3_BTN_MAIN_NEGATIVE_0 = "decline_buttons",
    BUTTON_CORNERED_NEGATIVE = "decline_buttons",
    RS3_BTN_MAIN_NEUTRAL_0 = "buttons",
}) do
    assert(sprite_groups.colour_part_of(sprite_name) == part_key, sprite_name .. " belongs to " .. part_key .. ", not " .. sprite_groups.colour_part_of(sprite_name))
end
assert(sprite_groups.group_of("BUTTON_PANEL_DEFAULT") == "styled_controls" and sprite_groups.group_of("BUTTON_PANEL_SHINE") == nil,
    "the panel buttons are swapped, other sprites with a name like theirs aren't")
for sprite_name, image_name in pairs(sprite_groups.image_names) do
    assert(sprite_groups.group_of(sprite_name), sprite_name .. ", drawn with " .. image_name .. "'s image, is in a group")
end
assert(sprite_groups.group_of("RS3_CHILD_SCROLL_BAR_VERT_BTN") == "sliders_and_scrollbars", "docked windows' scrollbars are scrollbars, not window frames")
assert(sprite_groups.group_of("RS3_CHILD_FRAME_SIDE") == "docked_windows" and sprite_groups.group_of("RS3_CHILD_TAB_SELECTED") == "tabs", "and the groups before them are as they were")
-- A part under another takes that one's colour unless it has its own.
local parented = { tint = 0x111111, own_part_tints = { frames = 0x222222, hud_frames = 0x333333 } }
assert(colour_scheme.sprite_tint(parented, "RS3_PARENT_FRAME_SIDE_TILE", "big_frames") == 0x222222, "a part without its own colour has its parent's")
assert(colour_scheme.sprite_tint(parented, "RS3_HUD_WINDOW_SIDE_TILE", "hud_frames") == 0x333333, "one with its own has that")
assert(colour_scheme.sprite_tint({ tint = 0x111111 }, "RS3_PARENT_FRAME_SIDE_TILE", "big_frames") == 0x111111, "and without either, the scheme's")
assert(colour_scheme.part_tint({ tint = 1, part_tints = { tabs = 2 } }, "bank_tabs") == 2, "a scheme's colour for the parent counts too")
for _, part in ipairs(sprite_groups.colour_parts) do
    local parent = part.parent and sprite_groups.colour_part(part.parent)
    assert(part.parent == nil or (parent and parent.parent == nil), part.key .. "'s parent is a part without a parent")
end

-- Accept and decline buttons stay green and red unless the player gives them a colour.
assert(colour_scheme.sprite_tint({ tint = 0x111111, part_tints = { accept_buttons = 2 } }, "RS3_BTN_MAIN_POSITIVE_0", "accept_buttons") == nil, "not the scheme's colour")
assert(colour_scheme.sprite_tint({ tint = 1, own_part_tints = { buttons = 2 } }, "RS3_BTN_MAIN_NEGATIVE_0", "decline_buttons") == nil, "nor the other buttons'")
assert(colour_scheme.sprite_tint({ tint = 1, own_part_tints = { accept_buttons = 3 } }, "RS3_BTN_MAIN_POSITIVE_0", "accept_buttons") == 3, "but their own")
assert(colour_scheme.sprite_tint({ tint = 1, own_part_tints = { buttons = 2 } }, "RS3_BTN_MAIN_NEUTRAL_0", "buttons") == 2, "other buttons have the buttons' colour")

local part_labels = {}
for _, part in ipairs(sprite_groups.colour_parts) do
    local full_label = (part.parent and sprite_groups.colour_part(part.parent).label .. ": " or "") .. part.label
    assert(part_labels[full_label] == nil, full_label .. " is the name of one part only")
    part_labels[full_label] = true
end

-- The player's own text colours: off until one is picked.
local colours = settings.colours()
assert(colours.heading_text == nil and colours.body_text == nil, "no own text colours when nothing is saved")
local heading_picker, body_picker = built.pickers[#built.pickers - 1], built.pickers[#built.pickers]
assert(heading_picker.options.value == colour_scheme.default_heading_text * 256 + 0xFF, "the heading picker shows the old gold")
body_picker.options.onChange(nil, 0x334455FF)
colours = settings.colours()
assert(colours.body_text == 0x334455, "a picked text colour is used")
assert(colours.heading_text == colour_scheme.default_heading_text, "with the old gold for headings until one is picked")
built.buttons["Use the scheme's text colours"]()
colours = settings.colours()
assert(colours.heading_text == nil and colours.body_text == nil, "the button goes back to the scheme's text colours")
assert(body_picker.value == colour_scheme.default_body_text * 256 + 0xFF and body_picker.notified == false, "and the pickers show the old colours again")

-- The window opens again where it was and at the size it had when it was closed, on the same tab.
built.window.root.x, built.window.root.y, built.window.root.width, built.window.root.height = 300, 200, 500, 600
built.window:Close()
open()
assert(built.options.x == 300 and built.options.y == 200 and built.options.width == 500 and built.options.height == 600, "where and as big as it was")
assert(built.shown_tab == 2, "on the tab it was on")

-- Escape closes it; without a window, the key does nothing.
local closed = built
handlers.KeyDown({ gameKey = GameKey.ESCAPE })
assert(closed.destroyed, "Escape closes the window")
handlers.KeyDown({ gameKey = GameKey.ESCAPE })
update_handler()
assert(built == closed, "and nothing is built again without a window")

open()
local open_window = built
content_view.stop()
settings_window.stop()
assert(open_window.destroyed and content.destroyed, "stopping closes the window and the page")
assert(next(handlers) == nil, "and stops listening")
