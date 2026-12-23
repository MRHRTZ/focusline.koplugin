--[[--
The popup shown when the reader taps a "persistent highlight" (created via
the marker popup's "Set Persistent Highlight" button, see
`lib/annotation_bridge.lua`'s `createPersistentHighlight`/`main.lua`'s
`createPersistentHighlightFromMarker`) - the same color/note/style/adjust/
delete pattern as `ui/marker_popup.lua`, but for an independent annotation
item that is never "the marker": it has its own note, is unaffected by the
live marker moving or by Focusline being disabled, and there can be any
number of them open across a book.

    +------------------------------------------+
    | Highlight Color                       X  |
    | [swatch] [swatch] [swatch] [swatch]      |
    | [swatch] [swatch] [swatch] [swatch]      |
    |------------------------------------------|
    |  Note   |  Style   | Delete   |  More    |
    +------------------------------------------+

Every popup here takes `item` (the annotation item table) rather than
reading a single tracked reference the way MarkerPopup reads
`fl.bridge:getMarkerItem()` - there can be many persistent highlights, so
the one being edited has to be threaded through explicitly. Its CURRENT
index is re-resolved on every action via `fl.bridge:findItemIndex(item)`
(table identity), since other annotations being added/removed can shift it
at any time while a dialog is open - mirrors how MarkerPopup never caches
`fl.bridge:getMarkerIndex()` either.

Style/color changes go through `fl:onPersistentStyleChanged`/
`fl:onPersistentColorChanged`/`fl:onPersistentEdgeImageChanged`/
`fl:onPersistentEdgePositionChanged`
(lib/annotation_bridge.lua's restylePersistentHighlight under the hood)
rather than mutating the item directly, for the same reason the marker
never does: so the saved annotation and whatever lib/draw.lua reads to
paint it never disagree.

Unlike ui/marker_popup.lua (where "Lock" creates a NEW persistent highlight
and so belongs on the main row, pushing "Adjust" into More), a persistent
highlight has no equivalent "freeze it" action - it is already the frozen
one. "Delete" is the action its own reader reaches for most often (removing
one of possibly many persistent highlights scattered through a book), so it
takes the main row slot instead, and "Adjust" moves into More here too.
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

local GLYPH_NOTE = "\u{F040}" -- pencil
local GLYPH_STYLE = "\u{F1FC}" -- paint brush
local GLYPH_ADJUST = "\u{F07E}" -- horizontal arrows
local GLYPH_MORE = "\u{F142}" -- vertical ellipsis
local GLYPH_REMOVE = "\u{F48E}" -- trash can
local GLYPH_BACK = "\u{F060}" -- left arrow

local PersistentPopup = {}

local function makeAnchor(fl, item, get_dialog)
    return Popup.makeAnchor(fl, function() return fl.bridge:findItemIndex(item) end, get_dialog)
end

-- Main popup -------------------------------------------------------------

function PersistentPopup.show(fl, item)
    if not fl.bridge:findItemIndex(item) then
        return
    end

    local dialog
    local function close()
        UIManager:close(dialog)
    end

    dialog = ButtonDialog:new{
        name = "focusline_persistent_popup",
        colorful = true,
        anchor = makeAnchor(fl, item, function() return dialog end),
        buttons = {
            {
                {
                    text = Popup.labelled(GLYPH_NOTE, _("Note")),
                    callback = function()
                        close()
                        NoteEditor.open(fl, function()
                            return fl.bridge:findItemIndex(item) and item or nil
                        end)
                    end,
                },
                {
                    text = Popup.labelled(GLYPH_STYLE, _("Style")),
                    callback = function()
                        close()
                        Popup.showStyleOrEdgeImage(
                            function()
                                local style_id = fl:getPersistentStyleId(item)
                                StylePicker.show(fl.settings, {
                                    current_style_id = style_id,
                                    color = Colors.drawColor(item.color),
                                    on_pick = function(style)
                                        fl:onPersistentStyleChanged(item, style)
                                    end,
                                })
                            end,
                            function()
                                EdgeImagePicker.show(fl.settings, {
                                    plugin_root = fl.plugin_root,
                                    get_current_id = function() return fl:getPersistentEdgeImageId(item) end,
                                    on_pick = function(edge_image)
                                        fl:onPersistentEdgeImageChanged(item, edge_image)
                                    end,
                                })
                            end,
                            function()
                                WeightPicker.show(fl.settings, {
                                    current_weight_id = fl:getPersistentWeightId(item),
                                    style = Templates.getStyleById(fl:getPersistentStyleId(item)),
                                    color = Colors.drawColor(item.color),
                                    on_pick = function(weight)
                                        fl:onPersistentWeightChanged(item, weight)
                                    end,
                                })
                            end,
                            fl:getPersistentEdgeImageId(item) and function()
                                EdgePositionPicker.show(fl.settings, {
                                    edge_image_id = fl:getPersistentEdgeImageId(item),
                                    edge_position_id = fl:getPersistentEdgePositionId(item),
                                    on_pick = function(position)
                                        fl:onPersistentEdgePositionChanged(item, position.id)
                                    end,
                                })
                            end or nil
                        )
                    end,
                },
                {
                    text = Popup.labelled(GLYPH_REMOVE, _("Delete")),
                    callback = function()
                        close()
                        fl:removePersistentHighlight(item)
                    end,
                },
                {
                    text = Popup.labelled(GLYPH_MORE, _("More")),
                    callback = function()
                        close()
                        PersistentPopup.showMore(fl, item)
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
            fl:onPersistentColorChanged(item, color_id)
            UIManager:setDirty(dialog, "ui")
        end,
        on_custom_tap = function()
            CustomColorDialog.show{
                current_hex = fl.settings:getCustomColorHex() or Colors.CUSTOM_DEFAULT_HEX,
                on_apply = function(hex)
                    fl.settings:setCustomColorHex(hex)
                    fl:onPersistentColorChanged(item, Colors.CUSTOM_ID)
                    grid:setCurrent(Colors.CUSTOM_ID)
                    grid:refreshColor(Colors.CUSTOM_ID, hex)
                    UIManager:setDirty(dialog, "ui")
                end,
            }
        end,
    }
    local content = VerticalGroup:new{
        align = "left",
        Popup.buildHeader(width, dialog, _("Highlight Color"), close),
        VerticalSpan:new{ width = Size.padding.default },
        grid,
        VerticalSpan:new{ width = Size.padding.default },
    }
    content.not_focusable = true
    dialog:addWidget(content)
    UIManager:show(dialog)
    return dialog
end

-- "Adjust" sub-dialog ----------------------------------------------------

function PersistentPopup.showAdjust(fl, item)
    if not fl.bridge:findItemIndex(item) then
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
                fl:adjustPersistentBoundary(item, side, direction, move_by_char)
            end,
            hold_callback = function()
                move_by_char = not move_by_char
                fl:adjustPersistentBoundary(item, side, direction, true)
            end,
        }
    end

    dialog = ButtonDialog:new{
        name = "focusline_persistent_adjust",
        title = _("Adjust highlight"),
        title_align = "center",
        anchor = makeAnchor(fl, item, function() return dialog end),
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
                        PersistentPopup.show(fl, item)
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

function PersistentPopup.showMore(fl, item)
    local ui = fl.ui
    if not fl.bridge:findItemIndex(item) then
        return
    end
    local dialog
    local function close()
        UIManager:close(dialog)
    end

    dialog = ButtonDialog:new{
        name = "focusline_persistent_more",
        anchor = makeAnchor(fl, item, function() return dialog end),
        buttons = {
            {
                {
                    text = Popup.labelled(GLYPH_ADJUST, _("Adjust")),
                    callback = function()
                        close()
                        PersistentPopup.showAdjust(fl, item)
                    end,
                },
                {
                    text = _("Details"),
                    callback = function()
                        close()
                        local index = fl.bridge:findItemIndex(item)
                        if index then
                            ui.bookmark:showBookmarkDetails(index)
                        end
                    end,
                },
            },
            {
                {
                    text = _("Text actions…"),
                    callback = function()
                        close()
                        local index = fl.bridge:findItemIndex(item)
                        if index then
                            ui.highlight.selected_text = util.tableDeepCopy(item)
                            ui.highlight:onShowHighlightMenu(index)
                        end
                    end,
                },
                {
                    text = Popup.labelled(GLYPH_BACK, _("Back")),
                    callback = function()
                        close()
                        PersistentPopup.show(fl, item)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    return dialog
end

return PersistentPopup
