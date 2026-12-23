--[[--
The popup shown when the reader taps the Focusline marker, replacing
KOReader's stock highlight-edit dialog for that one annotation item.

    +------------------------------------------+
    | Marker Color                          X  |
    | [swatch] [swatch] [swatch] [swatch]      |
    | [swatch] [swatch] [swatch] [swatch]      |
    |------------------------------------------|
    |  Note   |  Style   |  Lock    |  More    |
    +------------------------------------------+

  - Tapping a swatch applies that color IMMEDIATELY (no intermediate
    "Color" button, no second dialog) and leaves the popup open, so several
    colors can be tried in a row. It closes with the X or a tap outside.
  - Note   -> this item's typed note or drawing (ui/note_editor.lua).
  - Style  -> a small chooser (ui/popup_common.lua's showStyleOrEdgeImage)
              offering the style, weight, edge-image and edge-position
              pickers.
  - Lock   -> freezes the marker's current look into a brand new,
              independent "persistent highlight" at this spot
              (fl:createPersistentHighlightFromMarker) - the live marker
              keeps moving as before. The More sub-dialog used to be the
              only way to do this ("Set Persistent Highlight"); it is
              common enough to earn a main-row button, so "Adjust" (used far
              less often) moved into More to make room for it.
  - More   -> Adjust (the boundary-nudge buttons that sit in the second row
              of the stock dialog), delete, details, the stock highlight
              menu.

Every change goes through the plugin instance (`fl:onColorChanged`,
`fl:onStyleChanged`, `fl:adjustMarkerBoundary`), never by mutating the
annotation item directly - that is what keeps the settings menu, the
marker's own state and the saved annotation in agreement.

The marker's annotation index is re-resolved on every action
(`fl.bridge:getMarkerIndex()`) rather than captured once: auto-advance can
move the marker (delete + re-insert, i.e. a new index) while a dialog is
still open.
--]]--

local BD = require("ui/bidi")
local ButtonDialog = require("ui/widget/buttondialog")
local Size = require("ui/size")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local util = require("util")
local _ = require("gettext")

local Colors = require("focusline/lib/colors")
local Popup = require("focusline/ui/popup_common")
local SwatchGrid = require("focusline/ui/swatch_grid")
local Pickers = require("focusline/ui/template_picker")
local StylePicker = Pickers.StylePicker
local EdgeImagePicker = Pickers.EdgeImagePicker
local WeightPicker = Pickers.WeightPicker
local EdgePositionPicker = Pickers.EdgePositionPicker
local Templates = require("focusline/lib/templates")
local CustomColorDialog = require("focusline/ui/custom_color_dialog")
local NoteEditor = require("focusline/ui/note_editor")

-- Nerd-font glyphs (nerdfonts/symbols.ttf is in KOReader's font fallback
-- chain; the stock highlight dialog uses the same trick for its trash can).
-- A Button shows either text or an icon, never both, hence glyph-in-text.
local GLYPH_NOTE = "\u{F040}" -- pencil
local GLYPH_STYLE = "\u{F1FC}" -- paint brush
local GLYPH_ADJUST = "\u{F07E}" -- horizontal arrows
local GLYPH_MORE = "\u{F142}" -- vertical ellipsis
local GLYPH_REMOVE = "\u{F48E}" -- trash can (same glyph as the stock dialog)
local GLYPH_BACK = "\u{F060}" -- left arrow
local GLYPH_PERSIST = "\u{F023}" -- padlock: "this one stays"

local MarkerPopup = {}

local function makeAnchor(fl, get_dialog)
    return Popup.makeAnchor(fl, function() return fl.bridge:getMarkerIndex() end, get_dialog)
end

-- Main popup -------------------------------------------------------------

function MarkerPopup.show(fl)
    local item = fl.bridge:getMarkerItem()
    if not item then
        return
    end

    local dialog
    local function close()
        UIManager:close(dialog)
    end

    dialog = ButtonDialog:new{
        name = "focusline_marker_popup",
        colorful = true,
        anchor = makeAnchor(fl, function() return dialog end),
        buttons = {
            {
                {
                    text = Popup.labelled(GLYPH_NOTE, _("Note")),
                    callback = function()
                        close()
                        NoteEditor.open(fl, function() return fl.bridge:getMarkerItem() end)
                    end,
                },
                {
                    text = Popup.labelled(GLYPH_STYLE, _("Style")),
                    callback = function()
                        close()
                        Popup.showStyleOrEdgeImage(
                            function()
                                StylePicker.show(fl.settings, {
                                    current_style_id = fl.settings:getStyleId(),
                                    color = Colors.drawColor(fl.settings:getColorName()),
                                    on_pick = function(style)
                                        fl:onStyleChanged(style)
                                    end,
                                })
                            end,
                            function()
                                EdgeImagePicker.show(fl.settings, {
                                    plugin_root = fl.plugin_root,
                                    get_current_id = function()
                                        return fl.settings:isEdgeImageEnabled()
                                            and fl.settings:getEdgeImageId() or nil
                                    end,
                                    on_pick = function(edge_image)
                                        fl:onEdgeImageChanged(edge_image)
                                    end,
                                })
                            end,
                            function()
                                WeightPicker.show(fl.settings, {
                                    current_weight_id = fl.settings:getLineWeightId(),
                                    style = Templates.getStyleById(fl.settings:getStyleId()),
                                    color = Colors.drawColor(fl.settings:getColorName()),
                                    on_pick = function(weight)
                                        fl:onWeightChanged(weight)
                                    end,
                                })
                            end,
                            fl.settings:isEdgeImageEnabled() and function()
                                EdgePositionPicker.show(fl.settings, {
                                    edge_image_id = fl.settings:getEdgeImageId(),
                                    edge_position_id = fl.settings:getEdgePositionId(),
                                    on_pick = function(position)
                                        fl:onEdgePositionChanged(position.id)
                                    end,
                                })
                            end or nil
                        )
                    end,
                },
                {
                    text = Popup.labelled(GLYPH_PERSIST, _("Lock")),
                    callback = function()
                        close()
                        fl:createPersistentHighlightFromMarker()
                    end,
                },
                {
                    text = Popup.labelled(GLYPH_MORE, _("More")),
                    callback = function()
                        close()
                        MarkerPopup.showMore(fl)
                    end,
                },
            },
        },
    }

    local width = dialog:getAddedWidgetAvailableWidth()
    local grid
    grid = SwatchGrid.new{
        width = width,
        palette = Colors.resolvePalette(fl.settings),
        current_id = item.color,
        on_pick = function(color_id)
            fl:onColorChanged(color_id)
            UIManager:setDirty(dialog, "ui")
        end,
        on_custom_tap = function()
            CustomColorDialog.show{
                current_hex = fl.settings:getCustomColorHex() or Colors.CUSTOM_DEFAULT_HEX,
                on_apply = function(hex)
                    fl.settings:setCustomColorHex(hex)
                    fl:onColorChanged(Colors.CUSTOM_ID)
                    grid:setCurrent(Colors.CUSTOM_ID)
                    grid:refreshColor(Colors.CUSTOM_ID, hex)
                    UIManager:setDirty(dialog, "ui")
                end,
            }
        end,
    }
    local content = VerticalGroup:new{
        align = "left",
        Popup.buildHeader(width, dialog, _("Marker Color"), close),
        VerticalSpan:new{ width = Size.padding.default },
        grid,
        VerticalSpan:new{ width = Size.padding.default },
    }
    -- Keep ButtonDialog's key-focus layout to its own button row; the
    -- swatches are touch targets, not FocusManager items.
    content.not_focusable = true
    dialog:addWidget(content)
    UIManager:show(dialog)
    return dialog
end

-- "Adjust" sub-dialog ----------------------------------------------------
-- The four boundary-nudge buttons from the stock dialog's second row: move
-- the marker's start or end one word left/right. As in the stock dialog,
-- holding a button nudges by a single character instead and toggles that
-- mode for subsequent taps (rolling documents only - KOReader has no
-- per-character move for PDFs).

function MarkerPopup.showAdjust(fl)
    local item = fl.bridge:getMarkerItem()
    if not item then
        return
    end
    local enabled = not item.text_edited
    local start_prev, start_next, end_prev, end_next = "◁▒▒", "▷☓▒", "▒☓◁", "▒▒▷"
    if BD.mirroredUILayout() then
        start_prev, start_next = start_next, start_prev
        end_prev, end_next = end_next, end_prev
    end
    local move_by_char = false
    local dialog

    local function nudge(label, side, direction)
        return {
            text = label,
            enabled = enabled,
            callback = function()
                fl:adjustMarkerBoundary(side, direction, move_by_char)
            end,
            hold_callback = function()
                move_by_char = not move_by_char
                fl:adjustMarkerBoundary(side, direction, true)
            end,
        }
    end

    dialog = ButtonDialog:new{
        name = "focusline_marker_adjust",
        title = _("Adjust marker"),
        title_align = "center",
        anchor = makeAnchor(fl, function() return dialog end),
        buttons = {
            {
                nudge(start_prev, 0, -1),
                nudge(start_next, 0, 1),
                nudge(end_prev, 1, -1),
                nudge(end_next, 1, 1),
            },
            {
                {
                    text = Popup.labelled(GLYPH_BACK, _("Back")),
                    callback = function()
                        UIManager:close(dialog)
                        MarkerPopup.show(fl)
                    end,
                },
                {
                    text = _("Done"),
                    callback = function()
                        UIManager:close(dialog)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    return dialog
end

-- "More" sub-dialog ------------------------------------------------------

function MarkerPopup.showMore(fl)
    local ui = fl.ui
    if not fl.bridge:getMarkerItem() then
        return
    end
    local dialog
    local function close()
        UIManager:close(dialog)
    end

    dialog = ButtonDialog:new{
        name = "focusline_marker_more",
        anchor = makeAnchor(fl, function() return dialog end),
        buttons = {
            {
                {
                    text = Popup.labelled(GLYPH_ADJUST, _("Adjust")),
                    callback = function()
                        close()
                        MarkerPopup.showAdjust(fl)
                    end,
                },
                {
                    text = Popup.labelled(GLYPH_REMOVE, _("Delete")),
                    callback = function()
                        close()
                        fl:removeMarker()
                    end,
                },
            },
            {
                {
                    text = _("Details"),
                    callback = function()
                        close()
                        local index = fl.bridge:getMarkerIndex()
                        if index then
                            ui.bookmark:showBookmarkDetails(index)
                        end
                    end,
                },
                {
                    -- The stock dialog's "…" button: copy, dictionary,
                    -- translate, search, etc. for the marked text.
                    text = _("Text actions…"),
                    callback = function()
                        close()
                        local index, item = fl.bridge:getMarkerIndex()
                        if index then
                            ui.highlight.selected_text = util.tableDeepCopy(item)
                            ui.highlight:onShowHighlightMenu(index)
                        end
                    end,
                },
            },
            {
                {
                    text = Popup.labelled(GLYPH_BACK, _("Back")),
                    callback = function()
                        close()
                        MarkerPopup.show(fl)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    return dialog
end

return MarkerPopup
