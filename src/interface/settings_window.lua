-- The plugin's settings, in a movable window of their own, so the interface can be seen changing
-- behind it. Opened from the plugin's page (see content_view). Three tabs: which parts of the
-- interface get the old look, in which colours, and the text colours.
local sprite_groups = require("src/game/sprite_groups")
local colour_scheme = require("src/game/colour_scheme")
local settings = require("src/database/settings")
local saved_schemes = require("src/database/saved_schemes")
local guard = require("src/game/guard")
local json_utils = require("src/utils/json_utils")
local base64_utils = require("src/utils/base64_utils")

local settings_window = {}

local subscription_name = "old-interface-settings-window"

local tab_labels = { "Look", "Colours", "Text" }
local colours_tab = 2

local min_width = 380
local min_height = 240
local combo_width = 220
local colour_label_width = 150
local hex_field_width = 110
local saved_scheme_combo_width = 180

---@type table?
local window = nil
---@type table?
local tabs = nil
-- The small window open over the game, like the one asking for a scheme's name. One at a time.
---@type table?
local dialog = nil

-- The tab that's open, also the next time the window opens.
local open_tab = 1
-- Called after a setting changed (see settings_window.start).
---@type fun()
local on_change = function () end
-- The custom scheme's Save changes and Revert buttons, while the page shows them.
---@type { save: table, revert: table }?
local save_buttons = nil
-- Whether the window is to be built again before the next update (see build_again_soon).
local builds_again = false
-- Whether the window has been opened, which is when it starts listening for the Escape key.
local listens_for_escape = false

-- The picker's colours have transparency too (0xRRGGBBAA).
---@param rgb integer
---@return integer
local function picker_colour(rgb)
    return rgb * 256 + 0xFF
end

---@param rgb integer
---@return string
local function hex_text(rgb)
    return string.format("#%06X", rgb)
end

-- The colour typed as "#4A87FF" or "4A87FF", or nil if it isn't one.
---@param text string
---@return integer?
local function typed_colour(text)
    local digits = text:match("^%s*#?(%x%x%x%x%x%x)%s*$")
    return digits and tonumber(digits, 16) or nil
end

-- The main game screen, so the window can be moved anywhere over the game.
---@return ui.Component?
local function game_area()
    return ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__GAME_AREA)
end

local function close_dialog()
    if dialog then
        dialog:Destroy()
        dialog = nil
    end
end

-- Opens a small window over the game, in place of the one that's open.
---@param open fun(parent: ui.Component): table Opens it on the given parent.
local function open_dialog(open)
    close_dialog()
    local parent = game_area()
    if parent ~= nil then
        dialog = open(parent)
    end
end

-- A colour the player chooses with a picker, or by typing its hex value and pressing Enter: a
-- row with a label, the picker and the value. A colour that can be left unset shows no value
-- then, and the picker a colour to start from.
---@class ColourChoice
---@field show fun(rgb: integer?) Shows a colour (or none, for one that's unset) without it counting as chosen.

---@class ColourChoiceOptions
---@field label     string
---@field rgb       integer?          The colour to start with, or nil for one that's unset.
---@field unset_rgb integer?          What the picker shows while the colour is unset. With it, clearing the value unsets the colour.
---@field on_chosen fun(rgb: integer)
---@field on_unset  fun()?            Called when the value is cleared.

---@param page    table               A tab's page.
---@param options ColourChoiceOptions
---@return ColourChoice
local function add_colour_choice(page, options)
    local can_be_unset = options.unset_rgb ~= nil
    local shown_rgb = options.rgb
    local picker, hex_field

    local function show(new_rgb)
        shown_rgb = new_rgb
        -- Without telling their listeners, which would count it as chosen.
        if picker and picker.SetValue then
            picker:SetValue(picker_colour(new_rgb or options.unset_rgb), false)
        end
        if hex_field and hex_field.SetText then
            hex_field:SetText(new_rgb and hex_text(new_rgb) or "", false)
        end
    end

    page:AddText({ text = options.label, width = colour_label_width })
    picker = page:AddColourPicker({
        inline = true,
        value = picker_colour(options.rgb or options.unset_rgb),
        onChange = function (_, rgba)
            show(math.floor(rgba / 256))
            options.on_chosen(shown_rgb)
        end
    })
    hex_field = page:AddTextField({
        inline = true,
        text = options.rgb and hex_text(options.rgb) or "",
        placeholder = can_be_unset and "scheme's" or nil,
        width = hex_field_width,
        maxLength = 7,
        tooltip = can_be_unset and "Type a colour like #4A87FF and press Enter. Clear it to use the scheme's"
            or "Type a colour like #4A87FF and press Enter",
        onSubmit = function (_, text)
            local typed_rgb = typed_colour(text)
            if typed_rgb then
                show(typed_rgb)
                options.on_chosen(typed_rgb)
            elseif can_be_unset and text:match("^%s*$") then
                show(nil)
                if options.on_unset then
                    options.on_unset()
                end
            else
                show(shown_rgb)
            end
        end
    })
    return { show = show }
end

-- Lets the Save changes and Revert buttons be pressed only while there's something to save.
local function update_save_buttons()
    if save_buttons then
        local has_unsaved_changes = settings.has_unsaved_changes()
        save_buttons.save:SetDisabled(not has_unsaved_changes)
        save_buttons.revert:SetDisabled(not has_unsaved_changes)
    end
end

local function setting_changed()
    on_change()
    update_save_buttons()
end

-- Builds the window again before the next update, on the tab it's on. Not right away: this is
-- called from the window's own controls, which building it again destroys.
local function build_again_soon()
    builds_again = true
end

---@param page table A tab's page.
local function add_look_options(page)
    page:AddTitle("Old Interface")
    page:AddText("Which parts of the interface get the look from before January 2026. Changes show right away.")

    local items = {}
    for _, option in ipairs(sprite_groups.options) do
        items[#items + 1] = {
            text = option.label,
            value = option.key,
            selected = settings.is_on(option.key),
            tooltip = option.tooltip
        }
    end
    page:AddCheckboxButton(items, {
        width = (prettyui.CheckboxButton.getSize(items)),
        onChange = function (_, _, option_key, selected)
            settings.set_on(option_key, selected)
            setting_changed()
        end
    })

    local window_look_items = {
        {
            text = "Textured panels",
            value = "textured_panels",
            selected = settings.has_textured_panels(),
            tooltip = "The Bank's item area and panels like it show the window's texture, as before 2019. Off: the plain blue they had from 2019 to 2026"
        },
        {
            text = "Title plates",
            value = "title_plates",
            selected = settings.shows_title_plates(),
            tooltip = "The red plate behind the title of big windows like Settings"
        }
    }
    local set_window_look = { textured_panels = settings.set_textured_panels, title_plates = settings.set_title_plates }
    page:AddCheckboxButton(window_look_items, {
        width = (prettyui.CheckboxButton.getSize(window_look_items)),
        onChange = function (_, _, key, selected)
            set_window_look[key](selected)
            setting_changed()
        end
    })
end

-- The index of a colour scheme in colour_scheme.all, which is what the dropdown knows it by.
---@param key string
---@return integer
local function scheme_index(key)
    for index, scheme in ipairs(colour_scheme.all) do
        if scheme.key == key then
            return index
        end
    end
    return 1
end

-- The player's own colours for parts of the interface, on top of whichever scheme is chosen.
---@param page table A tab's page.
local function add_part_colour_choices(page)
    page:AddTitle("Your own colours")
    page:AddText(
        "Give a part of the interface a colour of your own. The premade schemes share these; each of your own schemes keeps its own. A part with no value has the scheme's; clear a value and press Enter to go back to it. A part marked - has the colour of the one above it unless it has its own, and accept and decline buttons stay green and red unless they have their own."
    )

    -- What a part's picker starts from while it has the scheme's colour.
    local scheme_rgb = settings.tint() or colour_scheme.default_custom_tint
    ---@type table<string, ColourChoice>
    local choices = {}
    for _, part in ipairs(sprite_groups.colour_parts) do
        -- A part under another starts from that one's colour, if it has one.
        local parent_rgb = part.parent and settings.part_tint(part.parent)
        choices[part.key] = add_colour_choice(page, {
            label = part.parent and "- " .. part.label or part.label,
            rgb = settings.part_tint(part.key),
            unset_rgb = parent_rgb or scheme_rgb,
            on_chosen = function (rgb)
                settings.set_part_tint(part.key, rgb)
                setting_changed()
            end,
            on_unset = function ()
                settings.set_part_tint(part.key, nil)
                setting_changed()
            end
        })
    end

    page:AddSimpleButton("Use the scheme's colours for all parts", function ()
        for _, part in ipairs(sprite_groups.colour_parts) do
            settings.set_part_tint(part.key, nil)
            choices[part.key].show(nil)
        end
        setting_changed()
    end)
end

-- Asks for a name for one of the player's own schemes.
---@param title      string
---@param start_name string            What the name field starts with.
---@param on_named   fun(name: string) Called with the name, tidied, when it's saved.
local function ask_for_name(title, start_name, on_named)
    local name_field
    open_dialog(function (parent)
        return prettyui.Dialog.new(parent, {
            title = title,
            width = 360,
            height = 160,
            content = function (dialog_window)
                name_field = dialog_window:AddTextField({
                    text = start_name,
                    placeholder = "Name",
                    maxLength = saved_schemes.longest_name
                })
            end,
            actions = {
                {
                    label = "Cancel",
                    onClick = function ()
                        return true
                    end
                },
                {
                    label = "Save",
                    variant = "positive",
                    onClick = function ()
                        local name = saved_schemes.clean_name(name_field:GetText())
                        -- Stays open until there's a name.
                        if name == nil then
                            return false
                        end
                        on_named(name)
                        return true
                    end
                }
            }
        })
    end)
end

---@param name string
local function ask_to_delete(name)
    open_dialog(function (parent)
        return prettyui.Confirm.new(parent, {
            title = "Delete the scheme",
            body = "Delete " .. name .. "? This can't be undone.",
            cancelLabel = "Cancel",
            confirmLabel = "Delete",
            confirmVariant = "negative",
            onConfirm = function ()
                saved_schemes.delete(name)
                setting_changed()
                build_again_soon()
            end
        })
    end)
end

-- The custom scheme's part of the page: which of the player's own schemes it draws, that
-- scheme's colour, and buttons to make, rename and delete them.
---@param page table A tab's page.
local function add_saved_scheme_choice(page)
    -- Read first: there's always a scheme once it's been asked for.
    local own_tint = settings.custom_tint()
    local schemes = saved_schemes.all()
    local selected_name = saved_schemes.selected().name

    local entries = {}
    local selected_id = 1
    for index, scheme in ipairs(schemes) do
        local label = scheme.draft and scheme.name .. " (unsaved)" or scheme.name
        entries[index] = { label = label, id = index }
        if scheme.name == selected_name then
            selected_id = index
        end
    end
    page:AddText({ text = "Your schemes", width = colour_label_width })
    page:AddComboBox({
        inline = true,
        entries = entries,
        selectedID = selected_id,
        width = saved_scheme_combo_width,
        onChange = function (_, index)
            local scheme = schemes[index]
            if scheme == nil then
                return
            end
            saved_schemes.select(scheme.name)
            setting_changed()
            build_again_soon()
        end
    })

    -- Changes are drawn straight away, but only kept in the scheme once they're saved.
    local has_unsaved_changes = settings.has_unsaved_changes()
    save_buttons = {
        save = page:AddSimpleButton("Save changes", function ()
            settings.save_changes()
            -- The dropdown no longer marks it unsaved.
            build_again_soon()
        end, { disabled = not has_unsaved_changes }
        ),
        revert = page:AddSimpleButton("Revert", function ()
            settings.revert_changes()
            setting_changed()
            build_again_soon()
        end, { inline = true, disabled = not has_unsaved_changes }
        )
    }

    add_colour_choice(page, {
        label = "Its colour",
        rgb = own_tint,
        unset_rgb = settings.custom_base_tint(),
        on_chosen = function (rgb)
            settings.set_custom_tint(rgb)
            setting_changed()
            build_again_soon()
        end,
        on_unset = function ()
            settings.set_custom_tint(nil)
            setting_changed()
            build_again_soon()
        end
    })

    page:AddSimpleButton("New", function ()
        ask_for_name("New custom scheme", selected_name, function (name)
            settings.save_look_as(name)
            setting_changed()
            build_again_soon()
        end)
    end)
    page:AddSimpleButton("Rename", function ()
        ask_for_name("Rename the scheme", selected_name, function (name)
            saved_schemes.rename(selected_name, name)
            build_again_soon()
        end)
    end, { inline = true }
    )
    page:AddSimpleButton("Delete", function ()
        ask_to_delete(selected_name)
    end, { inline = true }
    )
end

---@param page table A tab's page.
local function add_colour_scheme_choice(page)
    save_buttons = nil
    page:AddTitle("Colour scheme")
    page:AddText(
        "Classic blue and DarkScape use their own art. The others are one colour. Custom has schemes of your own."
    )

    local entries = {}
    for index, scheme in ipairs(colour_scheme.all) do
        entries[index] = { label = scheme.label, id = index }
    end
    page:AddComboBox({
        entries = entries,
        selectedID = scheme_index(settings.colour_scheme()),
        width = combo_width,
        -- The text above is laid out a little short for its last line.
        marginTop = 12,
        onChange = function (_, index)
            local scheme = colour_scheme.all[index]
            if scheme == nil then
                return
            end
            settings.set_colour_scheme(scheme.key)
            setting_changed()
            -- What the page shows goes with the scheme: the custom one's colour to pick, and the
            -- colour the parts' pickers start from.
            build_again_soon()
        end
    })
    if settings.colour_scheme() ~= colour_scheme.custom_key then
        page:AddSimpleButton("Save as a custom scheme", function ()
            local scheme_label = colour_scheme.all[scheme_index(settings.colour_scheme())].label
            ask_for_name("Save as a custom scheme", scheme_label, function (name)
                settings.save_look_as(name)
                setting_changed()
                build_again_soon()
            end)
        end)
        return
    end
    add_saved_scheme_choice(page)

    page:AddSimpleButton("Import custom scheme", function ()
        local import_field
        local error_text
        open_dialog(function (parent)
            return prettyui.Dialog.new(parent, {
                title = "Import a custom scheme",
                width = 360,
                height = 160,
                content = function (window)
                    import_field = window:AddTextField({ placeholder = "Import token" })
                    error_text = window:AddText({ text = "", colour = 0xFF6060FF })
                end,
                actions = {
                    {
                        label = "Cancel",
                        onClick = function ()
                            return true
                        end
                    },
                    {
                        label = "Import",
                        onClick = function ()
                            local json_text = base64_utils.decode(import_field:GetText())
                            local imported = json_text and json_utils.decode(json_text)
                            if type(imported) ~= "table" then
                                error_text.content = "That isn't a scheme token"
                                return false
                            end
                            local scheme, problem = saved_schemes.from_import(imported)
                            if scheme == nil then
                                error_text.content = problem
                                return false
                            end

                            saved_schemes.add(scheme)
                            settings.set_colour_scheme(colour_scheme.custom_key)
                            setting_changed()
                            build_again_soon()
                            return true
                        end
                    }
                }
            })
        end)
    end)

    page:AddSimpleButton("Export custom scheme", function ()
        local scheme = saved_schemes.selected()
        local export_key = base64_utils.encode(json_utils.encode(saved_schemes.for_export(scheme)))

        open_dialog(function (parent)
            return prettyui.Dialog.new(parent, {
                title = "Export " .. scheme.name,
                width = 360,
                height = 160,
                content = function (window)
                    window:AddText({ text = "Click the field, ctrl + a then ctrl + c to copy" })
                    window:AddTextField({ text = export_key })
                end,
                actions = {
                    {
                        label = "Close",
                        onClick = function ()
                            return true
                        end
                    }
                }
            })
        end)
    end)
end

---@param page table A tab's page.
local function add_text_colour_choice(page)
    page:AddTitle("Text colours")
    page:AddText(
        "Your own colours for headings and for other text. The premade schemes share these; each of your own schemes keeps its own. They need Text colours to be on in the Look tab."
    )

    local heading_choice = add_colour_choice(page, {
        label = "Headings",
        rgb = settings.heading_text(),
        on_chosen = function (rgb)
            settings.set_heading_text(rgb)
            settings.set_own_text_colours(true)
            setting_changed()
        end
    })
    local body_choice = add_colour_choice(page, {
        label = "Other text",
        rgb = settings.body_text(),
        on_chosen = function (rgb)
            settings.set_body_text(rgb)
            settings.set_own_text_colours(true)
            setting_changed()
        end
    })
    page:AddSimpleButton("Use the scheme's text colours", function ()
        settings.set_own_text_colours(false)
        settings.set_heading_text(colour_scheme.default_heading_text)
        settings.set_body_text(colour_scheme.default_body_text)
        heading_choice.show(colour_scheme.default_heading_text)
        body_choice.show(colour_scheme.default_body_text)
        setting_changed()
    end)
end

---@param closing table The prettyui window.
local function save_bounds(closing)
    settings.set_window_bounds(closing.root.x, closing.root.y, closing.root.width, closing.root.height)
end

-- prettyui's tabs keep the height they're made with, and it has no callback for a window being
-- resized, so the window's SetSize (which resizing calls) is wrapped: selecting the open tab again
-- makes prettyui measure every tab again.
local function refresh_tabs_on_resize()
    local set_size = window.SetSize
    window.SetSize = function (self, width, height)
        set_size(self, width, height)
        if tabs then
            tabs:SetActive(tabs:GetActiveIndex(), false)
        end
    end
end

-- Opens the window, or a fresh one if it's open already, where it was and at the size it had when
-- it was last closed.
function settings_window.open()
    settings_window.close()
    local parent = game_area()
    if parent == nil then
        return
    end
    local x, y = settings.window_position()
    local width, height = settings.window_size()
    window = prettyui.Window.new(parent, {
        categoryID = "auto",
        title = "Old Interface settings",
        x = x,
        y = y,
        width = width,
        height = height,
        resizable = true,
        minWidth = min_width,
        minHeight = min_height,
        -- Each tab scrolls on its own.
        scrollable = false,
        destroyOnClose = true,
        onClose = function (closing)
            save_bounds(closing)
            window = nil
            tabs = nil
            close_dialog()
        end
    })
    refresh_tabs_on_resize()
    tabs = window:AddTabs(tab_labels, {
        activeIndex = open_tab,
        y = 0,
        height = 0,
        heightAnchor = 1.0,
        onChange = function (_, index)
            open_tab = index
        end
    })
    add_look_options(tabs:GetPage(1))
    add_colour_scheme_choice(tabs:GetPage(colours_tab))
    add_part_colour_choices(tabs:GetPage(colours_tab))
    add_text_colour_choice(tabs:GetPage(3))

    -- Escape closes the window, like the game's own. Subscribed once and left so: it does nothing
    -- without a window.
    if not listens_for_escape then
        listens_for_escape = true
        Event.KeyDown.Subscribe(
            subscription_name,
            guard.guarded("closing the settings window", function (event)
                if window and not event.isRepeat and event.gameKey == GameKey.ESCAPE then
                    window:Close()
                end
            end)
        )
    end
end

function settings_window.close()
    builds_again = false
    close_dialog()
    save_buttons = nil
    if window then
        save_bounds(window)
        window:Destroy()
        window = nil
        tabs = nil
    end
end

-- Gets the window ready to be opened.
---@param changed fun() Called after a setting changed.
function settings_window.start(changed)
    on_change = changed
    Event.Logic.Subscribe(
        subscription_name,
        guard.guarded("building the settings window again", function ()
            if builds_again and window then
                settings_window.open()
            end
            builds_again = false
        end)
    )
end

function settings_window.stop()
    Event.Logic.Unsubscribe(subscription_name)
    -- Only if it was subscribed: unsubscribing from an event that wasn't can crash the client.
    if listens_for_escape then
        Event.KeyDown.Unsubscribe(subscription_name)
        listens_for_escape = false
    end
    settings_window.close()
end

return settings_window
