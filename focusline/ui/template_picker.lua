--[[--
Style picker and Edge Image picker: two scrollable lists, each row rendered
with a REAL live preview (via `lib/draw.lua`'s `Draw.paintStylePreview`/
`Draw.paintEdgeImagePreview`), not just a text label - so choosing a look
means seeing it, not guessing from a name.

These are deliberately two separate concepts/dialogs, not one combined
picker:
  - Style: how the marked text itself renders (box/border/pinned/the
    underlines/strikethrough/invert). Fixed catalog, not user-extensible -
    these are drawing algorithms, not assets. Exactly one is active.
  - Edge Image: an optional decorative PNG/SVG icon layered just outside the
    marked text, independent of (and composable with) whichever style is
    active. User-extensible - "Import PNG/SVG…" lives ONLY here.

Composed from scratch (custom row widget) rather than a stock `Menu`, since
`Menu`/`MenuItem` has no support for arbitrary pixel content inside a row
(confirmed by reading menu.lua) - only text + an optional "mandatory" string.

Entry points:
  StylePicker.show(settings, opts), opts:
      current_style_id (string)
      color             (blitbuffer color) - used to render live previews
      weight_scale      (number, optional) - current weight's scale factor,
                         so previews match whichever weight is selected
                         elsewhere (see WeightPicker below)
      on_pick(style)    -- called with the chosen style table
  EdgeImagePicker.show(settings, opts), opts:
      plugin_root
      get_current_id()    -- the id of the edge image in use, nil for none
      on_pick(edge_image) -- called with the chosen edge-image table, which
                             may be one that was just imported
  WeightPicker.show(settings, opts), opts:
      current_weight_id (string)
      style             (one of Templates.STYLES, optional) - which style's
                         preview to render at each weight; defaults to "box"
      color             (blitbuffer color)
      on_pick(weight)   -- called with the chosen weight table
                         (Templates.WEIGHTS entry: {id, label, scale})
  EdgePositionPicker.show(settings, opts), opts:
      edge_image_id     (string) - the edge image being placed
      edge_position_id  (string, or nil if the reader never chose one)
      on_pick(position) -- called with the chosen Templates.EDGE_POSITIONS entry
--]]--

local Blitbuffer = require("ffi/blitbuffer")
local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local InputDialog = require("ui/widget/inputdialog")
local LeftContainer = require("ui/widget/container/leftcontainer")
local PathChooser = require("ui/widget/pathchooser")
local ScrollableContainer = require("ui/widget/container/scrollablecontainer")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Widget = require("ui/widget/widget")
local ffiutil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")
local Screen = Device.screen
local _ = require("gettext")
local T = ffiutil.template

local Draw = require("focusline/lib/draw")
local Files = require("focusline/lib/files")
local Templates = require("focusline/lib/templates")

local StylePicker = {}
local EdgeImagePicker = {}
local WeightPicker = {}

local PREVIEW_W = Screen:scaleBySize(96)
local PREVIEW_H = Screen:scaleBySize(34)
local ROW_H = Screen:scaleBySize(56)
local ROW_PAD = Size.padding.default
local MAX_LIST_H = math.floor(Screen:getHeight() * 0.62)

-- Tiny standalone widget whose entire content is one entry's live preview.
-- `paint_fn(bb, x, y, w, h)` is supplied by the caller (style vs edge-image
-- preview use different lib/draw.lua routines/signatures).
local PreviewWidget = Widget:extend{
    paint_fn = nil,
    w = PREVIEW_W,
    h = PREVIEW_H,
}

function PreviewWidget:getSize()
    return Geom:new{ w = self.w, h = self.h }
end

function PreviewWidget:paintTo(bb, x, y)
    bb:paintRect(x, y, self.w, self.h, Blitbuffer.COLOR_WHITE)
    local ok, err = pcall(self.paint_fn, bb, x, y, self.w, self.h)
    if not ok then
        logger.warn("focusline: picker preview paint failed", err)
    end
end

-- One selectable row: [preview] [label]  (+ a checkmark if it's the current
-- entry). Tap picks it; hold offers rename/delete, but only when
-- `hold_callback` is supplied (user-imported edge images only).
local PickerRow = InputContainer:extend{
    paint_fn = nil,
    label = nil,
    width = nil,
    is_current = false,
    callback = nil,
    hold_callback = nil,
}

function PickerRow:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.width, h = ROW_H }

    local preview = PreviewWidget:new{
        paint_fn = self.paint_fn,
        w = PREVIEW_W,
        h = PREVIEW_H,
    }
    local label_text = self.label
    if self.is_current then
        label_text = "\u{2713} " .. label_text
    end
    local label = TextWidget:new{
        text = label_text,
        face = Font:getFace("cfont", 20),
        bold = self.is_current,
    }

    local hgroup = HorizontalGroup:new{
        HorizontalSpan:new{ width = ROW_PAD },
        preview,
        HorizontalSpan:new{ width = ROW_PAD * 2 },
        label,
    }

    self[1] = FrameContainer:new{
        width = self.width,
        height = ROW_H,
        padding = 0,
        margin = 0,
        bordersize = Size.border.thin,
        color = self.is_current and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_LIGHT_GRAY,
        background = Blitbuffer.COLOR_WHITE,
        LeftContainer:new{
            dimen = Geom:new{ w = self.width, h = ROW_H },
            hgroup,
        },
    }

    self.ges_events = {
        TapSelect = { GestureRange:new{ ges = "tap", range = self.dimen } },
        HoldSelect = { GestureRange:new{ ges = "hold", range = self.dimen } },
    }
end

function PickerRow:onTapSelect()
    if self.callback then
        self.callback()
    end
    return true
end

function PickerRow:onHoldSelect()
    if self.hold_callback then
        self.hold_callback()
    end
    return true
end

local function extIsImage(path)
    local lower = path:lower()
    return lower:match("%.png$") or lower:match("%.svg$")
end

local function rowWidth()
    return math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.86)
end

-- Puts the rows in a scrolling area when there are too many of them to show
-- at once. Returns the widget to add to the dialog and, when it scrolls, the
-- scrolling container itself: the caller must set its `show_parent` to the
-- dialog once that exists, or a swipe would scroll the list without the
-- screen being repainted.
local function wrapRows(rows, row_width)
    local rows_size = rows:getSize()
    if rows_size.h > MAX_LIST_H then
        local scroller = ScrollableContainer:new{
            dimen = Geom:new{ w = row_width, h = MAX_LIST_H },
            rows,
        }
        return scroller, scroller
    end
    return rows
end

-- Style picker ---------------------------------------------------------------
-- Fixed catalog (Templates.STYLES), never user-extensible - no import,
-- rename, or delete here.

function StylePicker.show(settings, opts)
    local color = opts.color or Blitbuffer.COLOR_BLACK
    local styles = Templates.getStyles()
    local row_width = rowWidth()

    local rows = VerticalGroup:new{ align = "left" }
    local dialog

    for _, style in ipairs(styles) do
        local is_current = style.id == opts.current_style_id
        local row = PickerRow:new{
            paint_fn = function(bb, x, y, w, h)
                Draw.paintStylePreview(bb, x, y, w, h, style, color, opts.weight_scale)
            end,
            label = style.label,
            width = row_width,
            is_current = is_current,
            callback = function()
                if opts.on_pick then
                    opts.on_pick(style)
                end
                UIManager:close(dialog)
            end,
        }
        table.insert(rows, row)
        table.insert(rows, VerticalSpan:new{ width = Size.span.vertical_default })
    end

    local list_widget, scroller = wrapRows(rows, row_width)

    dialog = ButtonDialog:new{
        title = _("Marker style"),
        buttons = {
            {
                { text = _("Close"), callback = function() UIManager:close(dialog) end },
            },
        },
    }
    if scroller then
        scroller.show_parent = dialog
    end
    dialog:addWidget(list_widget)
    UIManager:show(dialog)
end

-- Edge image picker ----------------------------------------------------------
-- Built-ins + user-imported (Templates.getEdgeImages); only this picker
-- offers "Import PNG/SVG…", rename, and delete.

-- opts: plugin_root, get_current_id() (nil means "None"/disabled),
-- on_pick(edge_image)
function EdgeImagePicker.show(settings, opts)
    local plugin_root = opts.plugin_root
    local edge_images = Templates.getEdgeImages(settings)
    local current_id = opts.get_current_id()
    local row_width = rowWidth()

    local rows = VerticalGroup:new{ align = "left" }
    local dialog -- forward-declared, closed over by row callbacks

    local function refresh()
        UIManager:close(dialog)
        EdgeImagePicker.show(settings, opts)
    end

    -- "None" row always comes first: turns the edge-image overlay off
    -- entirely (Settings:isEdgeImageEnabled() false for the live marker, or
    -- a nil edge id in a persistent highlight's own frozen template). Not a
    -- real catalog entry - its preview paints nothing, which reads as "no
    -- icon" on its own with no placeholder graphic needed.
    local none_entry = { id = Templates.EDGE_NONE_ID, label = _("None") }
    local none_row = PickerRow:new{
        paint_fn = function() end,
        label = none_entry.label,
        width = row_width,
        is_current = current_id == nil,
        callback = function()
            if opts.on_pick then
                opts.on_pick(none_entry)
            end
            UIManager:close(dialog)
        end,
    }
    table.insert(rows, none_row)
    table.insert(rows, VerticalSpan:new{ width = Size.span.vertical_default })

    local function offerDelete(edge_image)
        UIManager:show(ConfirmBox:new{
            text = T(_("Delete edge image \"%1\"?\n\nMarkers using it go back to the default picture. Persistent highlights using it lose their picture."), edge_image.label),
            ok_text = _("Delete"),
            ok_callback = function()
                Templates.removeUserEdgeImage(settings, edge_image.id)
                -- Pictures imported under the same name by older versions
                -- share one file: keep it while another one needs it.
                local still_used = false
                for _, other in ipairs(settings:getUserEdgeImages()) do
                    still_used = still_used or other.edge_icon == edge_image.edge_icon
                end
                if not still_used then
                    os.remove(plugin_root .. "/" .. edge_image.edge_icon)
                    Draw.forgetIcon(edge_image.edge_icon)
                end
                UIManager:setDirty("all", "ui") -- the page may have been showing it
                refresh()
            end,
        })
    end

    local function offerRename(edge_image)
        local rename_dialog
        rename_dialog = InputDialog:new{
            title = _("Rename edge image"),
            input = edge_image.label,
            buttons = {
                {
                    { text = _("Cancel"), id = "close", callback = function() UIManager:close(rename_dialog) end },
                    {
                        text = _("Save"),
                        is_enter_default = true,
                        callback = function()
                            local new_label = rename_dialog:getInputText()
                            UIManager:close(rename_dialog)
                            if new_label and new_label ~= "" then
                                Templates.renameUserEdgeImage(settings, edge_image.id, new_label)
                                refresh()
                            end
                        end,
                    },
                },
            },
        }
        UIManager:show(rename_dialog)
        rename_dialog:onShowKeyboard()
    end

    for _i, edge_image in ipairs(edge_images) do -- not `_`, which is gettext in here
        local is_current = edge_image.id == current_id
        local row = PickerRow:new{
            paint_fn = function(bb, x, y, w, h)
                Draw.paintEdgeImagePreview(bb, x, y, w, h, edge_image, plugin_root)
            end,
            label = edge_image.label,
            width = row_width,
            is_current = is_current,
            callback = function()
                if opts.on_pick then
                    opts.on_pick(edge_image)
                end
                UIManager:close(dialog)
            end,
            hold_callback = edge_image.user_imported and function()
                local action_dialog
                action_dialog = ButtonDialog:new{
                    title = edge_image.label,
                    buttons = {
                        {
                            { text = _("Rename"), callback = function()
                                UIManager:close(action_dialog)
                                offerRename(edge_image)
                            end },
                            { text = _("Delete"), callback = function()
                                UIManager:close(action_dialog)
                                offerDelete(edge_image)
                            end },
                        },
                    },
                }
                UIManager:show(action_dialog)
            end or nil,
        }
        table.insert(rows, row)
        table.insert(rows, VerticalSpan:new{ width = Size.span.vertical_default })
    end

    local list_widget, scroller = wrapRows(rows, row_width)

    -- Copies the picture into the plugin under a name that is still free,
    -- adds it to the list and starts using it.
    local function addPicture(path, label)
        local dir = "icons/user_imports/"
        local stem, ext = path:match("([^/\\]+)(%.%w+)$")
        local relpath, n = dir .. stem .. ext, 1
        while lfs.attributes(plugin_root .. "/" .. relpath) do
            n = n + 1
            relpath = dir .. stem .. "_" .. n .. ext
        end
        local ok, err = util.makePath(plugin_root .. "/" .. dir)
        if ok then
            ok, err = Files.copy(path, plugin_root .. "/" .. relpath)
        end
        if not ok then
            logger.warn("focusline: icon import copy failed", err)
            UIManager:show(InfoMessage:new{
                text = T(_("Could not copy that picture.\n\n%1"), tostring(err)),
                icon = "notice-warning",
            })
            return
        end
        opts.on_pick(Templates.addUserEdgeImage(settings, label, relpath, "left"))
    end

    local function askName(path)
        local name_dialog
        name_dialog = InputDialog:new{
            title = _("Name this edge image"),
            input = path:match("([^/\\]+)%.%w+$"),
            buttons = {
                {
                    { text = _("Cancel"), id = "close", callback = function() UIManager:close(name_dialog) end },
                    {
                        text = _("Add"),
                        is_enter_default = true,
                        callback = function()
                            local label = name_dialog:getInputText()
                            if label and label ~= "" then
                                UIManager:close(name_dialog)
                                addPicture(path, label)
                            end
                        end,
                    },
                },
            },
        }
        UIManager:show(name_dialog)
        name_dialog:onShowKeyboard()
    end

    local function importIcon()
        UIManager:show(PathChooser:new{
            title = _("Tap a PNG or SVG picture"),
            select_file = true,
            select_directory = false,
            file_filter = extIsImage,
            -- PathChooser itself only selects on a long press, and ignores
            -- taps on files.
            onMenuSelect = function(self, item)
                if lfs.attributes(item.path, "mode") == "file" then
                    return self:onMenuHold(item)
                end
                return PathChooser.onMenuSelect(self, item)
            end,
            onConfirm = function(path)
                if Draw.canLoadIcon(path) then
                    askName(path)
                else
                    UIManager:show(InfoMessage:new{
                        text = _("That file is not a picture Focusline can show. It may be damaged."),
                        icon = "notice-warning",
                    })
                end
            end,
        })
    end

    dialog = ButtonDialog:new{
        title = _("Marker edge image"),
        buttons = {
            {
                { text = _("Import PNG/SVG…"), callback = function()
                    UIManager:close(dialog)
                    importIcon()
                end },
                { text = _("Close"), callback = function() UIManager:close(dialog) end },
            },
        },
    }
    if scroller then
        scroller.show_parent = dialog
    end
    dialog:addWidget(list_widget)
    UIManager:show(dialog)
end

-- Weight picker ----------------------------------------------------------
-- Fixed catalog (Templates.WEIGHTS), never user-extensible - mirrors
-- StylePicker's structure exactly, just over a much shorter list. Each row's
-- preview renders `opts.style` (or "Box" if none given) at that row's own
-- weight, so the reader can compare Thin/Medium/Bold on the look they
-- actually use rather than an arbitrary stand-in.
function WeightPicker.show(settings, opts)
    local color = opts.color or Blitbuffer.COLOR_BLACK
    local style = opts.style or Templates.getStyleById("box")
    local weights = Templates.getWeights()
    local row_width = rowWidth()

    local rows = VerticalGroup:new{ align = "left" }
    local dialog

    for _, weight in ipairs(weights) do
        local is_current = weight.id == opts.current_weight_id
        local row = PickerRow:new{
            paint_fn = function(bb, x, y, w, h)
                Draw.paintStylePreview(bb, x, y, w, h, style, color, weight.scale)
            end,
            label = weight.label,
            width = row_width,
            is_current = is_current,
            callback = function()
                if opts.on_pick then
                    opts.on_pick(weight)
                end
                UIManager:close(dialog)
            end,
        }
        table.insert(rows, row)
        table.insert(rows, VerticalSpan:new{ width = Size.span.vertical_default })
    end

    local list_widget, scroller = wrapRows(rows, row_width)

    dialog = ButtonDialog:new{
        title = _("Marker weight"),
        buttons = {
            {
                { text = _("Close"), callback = function() UIManager:close(dialog) end },
            },
        },
    }
    if scroller then
        scroller.show_parent = dialog
    end
    dialog:addWidget(list_widget)
    UIManager:show(dialog)
end

-- Edge position picker ----------------------------------------------------
-- Plain radio rows, the same list as the settings menu's "Edge position":
-- the labels say it all, so there is no preview.
local EdgePositionPicker = {}

function EdgePositionPicker.show(settings, opts)
    local edge = Templates.getEdgeImageById(settings, opts.edge_image_id)
    local current = Templates.getEdgePosition(edge, opts.edge_position_id)
    local dialog
    local buttons = {}
    for _i, position in ipairs(Templates.EDGE_POSITIONS) do
        local mark = position == current and "◉" or "◯"
        table.insert(buttons, {
            {
                text = mark .. "  " .. position.label,
                align = "left",
                font_bold = false,
                callback = function()
                    UIManager:close(dialog)
                    opts.on_pick(position)
                end,
            },
        })
    end
    table.insert(buttons, {
        { text = _("Close"), callback = function() UIManager:close(dialog) end },
    })
    dialog = ButtonDialog:new{
        title = _("Edge position"),
        buttons = buttons,
    }
    UIManager:show(dialog)
end

return {
    StylePicker = StylePicker,
    EdgeImagePicker = EdgeImagePicker,
    WeightPicker = WeightPicker,
    EdgePositionPicker = EdgePositionPicker,
}
