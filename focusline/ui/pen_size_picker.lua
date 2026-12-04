--[[--
Pen size chooser for the drawing canvas (`ui/drawing_canvas.lua`): three
rows, Thin / Medium / Bold, each with a live dot preview at that size so the
choice is seen, not guessed from a name - same idea as
`ui/template_picker.lua`'s WeightPicker, just simple enough not to need that
file's scrolling/catalog machinery (this is always exactly three rows).

    PenSizePicker.show(current_size_id, color, on_pick)

`color` is the pen's current color (a Blitbuffer color), so the preview
shows the size at the ink that will actually be used. on_pick(size_entry) is
called with one of `DrawingCanvas.PEN_SIZES`' entries ({ id, label, radius }),
after the dialog has already closed itself.
--]]--

local Blitbuffer = require("ffi/blitbuffer")
local ButtonDialog = require("ui/widget/buttondialog")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InputContainer = require("ui/widget/container/inputcontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Widget = require("ui/widget/widget")
local Screen = Device.screen
local _ = require("gettext")

local PenSizePicker = {}

local ROW_H = Screen:scaleBySize(50)
local DOT_BOX_W = Screen:scaleBySize(70)

-- A small white box with a centered dot at the row's pen radius/color.
local DotPreview = Widget:extend{
    color = nil,
    radius = nil,
    w = DOT_BOX_W,
    h = ROW_H,
}

function DotPreview:getSize()
    return Geom:new{ w = self.w, h = self.h }
end

function DotPreview:paintTo(bb, x, y)
    bb:paintRect(x, y, self.w, self.h, Blitbuffer.COLOR_WHITE)
    bb:paintCircle(x + math.floor(self.w / 2), y + math.floor(self.h / 2), self.radius, self.color)
end

local Row = InputContainer:extend{
    label = nil,
    radius = nil,
    color = nil,
    width = nil,
    is_current = false,
    callback = nil,
}

function Row:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.width, h = ROW_H }
    local label_text = self.label
    if self.is_current then
        label_text = "\u{2713} " .. label_text
    end
    local hgroup = HorizontalGroup:new{
        HorizontalSpan:new{ width = Size.padding.default },
        DotPreview:new{ color = self.color, radius = self.radius },
        HorizontalSpan:new{ width = Size.padding.default * 2 },
        TextWidget:new{ text = label_text, face = Font:getFace("cfont", 20), bold = self.is_current },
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
    }
end

function Row:onTapSelect()
    if self.callback then
        self.callback()
    end
    return true
end

local function rowWidth()
    return math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.8)
end

function PenSizePicker.show(sizes, current_size_id, color, on_pick)
    local row_width = rowWidth()
    local rows = VerticalGroup:new{ align = "left" }
    local dialog

    for _, size in ipairs(sizes) do
        local row = Row:new{
            label = size.label,
            radius = size.radius,
            color = color or Blitbuffer.COLOR_BLACK,
            width = row_width,
            is_current = size.id == current_size_id,
            callback = function()
                if on_pick then
                    on_pick(size)
                end
                UIManager:close(dialog)
            end,
        }
        table.insert(rows, row)
        table.insert(rows, VerticalSpan:new{ width = Size.span.vertical_default })
    end
    rows.not_focusable = true

    dialog = ButtonDialog:new{
        title = _("Pen size"),
        buttons = {
            {
                { text = _("Close"), callback = function() UIManager:close(dialog) end },
            },
        },
    }
    dialog:addWidget(rows)
    UIManager:show(dialog)
    return dialog
end

return PenSizePicker
