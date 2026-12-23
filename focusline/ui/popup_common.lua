--[[--
Shared building blocks for Focusline's annotation popups: the marker popup
(`ui/marker_popup.lua`) and the persistent-highlight popup
(`ui/persistent_popup.lua`) look and behave the same way - same header, same
"anchor the dialog near the highlighted text" placement - for two different
kinds of annotation item, so that shared part lives here instead of being
duplicated (or, worse, drifting apart) between the two files.

    local Popup = require("ui/popup_common")
    Popup.labelled(glyph, text)              -- "glyph  text" button label
    Popup.makeAnchor(fl, get_index, get_dialog) -- ButtonDialog `anchor` fn
    Popup.buildHeader(width, dialog, title, on_close) -- title row + close (X)
    Popup.buildTitleRow(width, title, right_widget)   -- title row + any widget
--]]--

local ButtonDialog = require("ui/widget/buttondialog")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local IconButton = require("ui/widget/iconbutton")
local LeftContainer = require("ui/widget/container/leftcontainer")
local OverlapGroup = require("ui/widget/overlapgroup")
local RightContainer = require("ui/widget/container/rightcontainer")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local Screen = Device.screen

local Popup = {}

local CLOSE_ICON_SIZE = Screen:scaleBySize(22)
local CLOSE_ICON_PADDING = Screen:scaleBySize(6)

function Popup.labelled(glyph, text)
    return glyph .. "  " .. text
end

-- Anchor a dialog just below (preferred) or above the annotated text, so the
-- text itself stays visible while its color/boundaries are being changed.
-- Falls back to KOReader's default centering when the item isn't on screen
-- or there is no room either side. Mirrors the "gesture" branch of
-- ReaderHighlight:_getDialogAnchor.
--
-- `get_index()` returns the CURRENT annotation index of the item this popup
-- is about (fl.bridge:getMarkerIndex() for the marker, fl.bridge:findItemIndex(item)
-- for a persistent highlight) - re-resolved on every anchor computation
-- rather than passed as a fixed number, since the item's index can change
-- while the dialog is open (the marker especially: it deletes-then-reinserts
-- on every move).
--
-- KOReader's "highlight dialog position" setting defaults to "center",
-- which would usually put the popup right on top of the item; that default
-- is therefore not followed here. An explicit "top"/"bottom" choice is
-- honored.
function Popup.makeAnchor(fl, get_index, get_dialog)
    return function()
        local dialog = get_dialog()
        local ui = fl.ui
        local index = get_index()
        if not dialog or not index then
            return
        end
        local position = G_reader_settings:readSetting("highlight_dialog_position")
        if position == "top" or position == "bottom" then
            return ui.highlight:_getDialogAnchor(dialog, index)
        end
        local boxes = ui.highlight:getHighlightVisibleBoxes(index)
        if not boxes then
            return
        end
        local box0, box1 = boxes[1], boxes[#boxes]
        if box0.y > box1.y then
            box0, box1 = box1, box0
        end
        if ui.paging then
            local page = ui.annotation.annotations[index].pos0.page
            box0 = ui.view:pageToScreenTransform(page, box0)
            box1 = ui.view:pageToScreenTransform(page, box1)
            if not box0 or not box1 then
                return
            end
        end
        local padding = Size.padding.small
        local y0 = box0.y
        local y1 = box1.y + box1.h
        local dialog_h = dialog:getContentSize().h + 2 * padding
        if y1 + dialog_h <= Screen:getHeight() then
            return { y = y1 + padding }, true -- pop down, below the text
        elseif dialog_h <= y0 then
            return { y = y0 - padding } -- above the text
        end
    end
end

-- `title` on the left, a close (X) icon on the right.
function Popup.buildHeader(width, dialog, title, on_close)
    local close_button = IconButton:new{
        icon = "close",
        width = CLOSE_ICON_SIZE,
        height = CLOSE_ICON_SIZE,
        padding = CLOSE_ICON_PADDING,
        padding_right = 0,
        allow_flash = false,
        show_parent = dialog,
        callback = on_close,
    }
    return Popup.buildTitleRow(width, title, close_button)
end

-- `title` on the left, `right_widget` (any widget; it sets the row's height)
-- on the right.
function Popup.buildTitleRow(width, title, right_widget)
    local right_size = right_widget:getSize()
    local dimen = Geom:new{ w = width, h = right_size.h }
    return OverlapGroup:new{
        dimen = dimen:copy(),
        -- The two containers below already mirror themselves for RTL UIs;
        -- letting OverlapGroup mirror too would cancel that out.
        allow_mirroring = false,
        LeftContainer:new{
            dimen = dimen:copy(),
            TextWidget:new{
                text = title,
                face = Font:getFace("x_smalltfont"),
                bold = true,
                max_width = width - right_size.w,
            },
        },
        RightContainer:new{
            dimen = dimen:copy(),
            right_widget,
        },
    }
end

-- Small "Style" / "Weight" / "Edge Image" / "Edge Position" chooser shown when the popup's
-- "Style" button is tapped, in front of the pickers
-- in ui/template_picker.lua - these
-- remain separate catalogs/dialogs (see that file's doc comment), this
-- is just a one-tap fork in front of them so all are reachable from a
-- single button on the popup's main row.
--
-- on_style()/on_edge_image()/on_weight()/on_edge_position() are called after
-- this chooser has already closed itself; the caller opens whichever picker
-- was chosen. on_edge_position is nil when there is no edge image to place,
-- which grays its button out.
function Popup.showStyleOrEdgeImage(on_style, on_edge_image, on_weight, on_edge_position)
    local dialog
    dialog = ButtonDialog:new{
        title = _("Change look"),
        buttons = {
            {
                {
                    text = _("Style"),
                    callback = function()
                        UIManager:close(dialog)
                        on_style()
                    end,
                },
                {
                    text = _("Weight"),
                    callback = function()
                        UIManager:close(dialog)
                        on_weight()
                    end,
                },
            },
            {
                {
                    text = _("Edge Image"),
                    callback = function()
                        UIManager:close(dialog)
                        on_edge_image()
                    end,
                },
                {
                    text = _("Edge Position"),
                    enabled = on_edge_position ~= nil,
                    callback = function()
                        UIManager:close(dialog)
                        on_edge_position()
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    return dialog
end

return Popup
