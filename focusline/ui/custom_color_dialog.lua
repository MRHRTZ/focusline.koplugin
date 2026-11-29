--[[--
The color picker shown when the "Custom color" swatch (the last slot in
`lib/colors.lua`'s `Colors.PALETTE`, see `ui/swatch_grid.lua`) is tapped.

A real visual picker, not a hex-code input field: a row of hue cells picks
the hue, a grid of saturation/value cells (at that hue) picks the shade, and
a live preview shows the result as it's built up. Tapping "Apply" commits
whatever is currently previewed immediately - there is no separate "confirm
the hex" step.

Composed from scratch (plain tappable `Cell` widgets, same shape as
`ui/swatch_grid.lua`'s `Swatch`) rather than a continuous hue wheel/slider:
e-ink screens and KOReader's gesture model make discrete tap targets far
more reliable than dragging a pointer across a gradient.

Pure UI: it neither reads nor writes settings, nor applies the color - it
only tracks the hue/saturation/value the reader is building and hands the
final "#RRGGBB" string to `opts.on_apply`, once, after the dialog has
already closed itself (Cancel never calls it).

    CustomColorDialog.show{
        current_hex = "#D4AFC3",      -- the picker opens already on this color
        on_apply = function(hex) end, -- hex is "#RRGGBB", uppercase
    }
--]]--

local Blitbuffer = require("ffi/blitbuffer")
local ButtonDialog = require("ui/widget/buttondialog")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InputContainer = require("ui/widget/container/inputcontainer")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Screen = Device.screen
local _ = require("gettext")

local Colors = require("focusline/lib/colors")

local CustomColorDialog = {}

local CELL_GAP = Screen:scaleBySize(8)
local CELL_H = Screen:scaleBySize(38)
local CELL_RADIUS = Screen:scaleBySize(6)
local BORDER_IDLE = Size.border.thin
local BORDER_SELECTED = Screen:scaleBySize(3)
local HUE_COLUMNS = 6
local PREVIEW_H = Screen:scaleBySize(56)

-- 12 hues around the wheel, each shown at full saturation/value - picking
-- one keeps the current saturation/value and only changes the hue.
local HUES = {}
for i = 0, 11 do HUES[#HUES + 1] = i * 30 end

-- The saturation/value grid at a chosen hue: columns vary saturation
-- (washed out -> vivid), rows vary value (dark -> bright, top row
-- brightest) - the classic "shade picker" under a hue strip.
local SAT_STEPS = { 0.15, 0.35, 0.55, 0.75, 0.9, 1.0 }
local VAL_STEPS = { 1.0, 0.85, 0.7, 0.55, 0.4 }

local function rowWidth()
    return math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.86)
end

-- One tappable color cell: a rounded, filled rectangle, with a heavy border
-- when it is the current selection. No label - these grids are dense, and
-- the live preview above already shows the hex/contrast feedback.
local Cell = InputContainer:extend{
    color = nil, -- Blitbuffer color to fill
    width = nil,
    height = CELL_H,
    selected = false,
    callback = nil,
}

function Cell:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.width, h = self.height }
    self:_build()
    self.ges_events = {
        TapCell = { GestureRange:new{ ges = "tap", range = self.dimen } },
    }
end

function Cell:_build()
    local border = self.selected and BORDER_SELECTED or BORDER_IDLE
    self[1] = FrameContainer:new{
        width = self.width,
        height = self.height,
        padding = 0,
        margin = 0,
        bordersize = border,
        color = self.selected and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_DARK_GRAY,
        radius = CELL_RADIUS,
        background = self.color,
        CenterContainer:new{
            dimen = Geom:new{ w = self.width - 2 * border, h = self.height - 2 * border },
            HorizontalSpan:new{ width = 0 },
        },
    }
end

function Cell:onTapCell()
    if self.callback then
        self.callback()
    end
    return true
end

-- A row of same-sized cells, `columns` wide, built from `entries` (each
-- { color = <Blitbuffer color>, selected = bool, callback = fn }).
local function buildRow(entries, columns, width)
    local cell_w = math.floor((width - CELL_GAP * (columns - 1)) / columns)
    local row = HorizontalGroup:new{}
    for i, entry in ipairs(entries) do
        if i > 1 then
            table.insert(row, HorizontalSpan:new{ width = CELL_GAP })
        end
        table.insert(row, Cell:new{
            color = entry.color,
            width = cell_w,
            selected = entry.selected,
            callback = entry.callback,
        })
    end
    return row
end

-- Picks the screen color for a swatch cell exactly the way
-- `lib/colors.lua`'s Colors.swatchColor() does for the fixed palette: in
-- night mode the whole screen is inverted, so the cell's color is
-- pre-inverted to still look like `hex` to the reader.
local function cellColor(hex)
    local color = Blitbuffer.colorFromString(hex)
    if color and Screen.night_mode then
        return color:invert()
    end
    return color
end

function CustomColorDialog.show(opts)
    opts = opts or {}
    local hex = (opts.current_hex or Colors.CUSTOM_DEFAULT_HEX):upper()
    local h, s, v = Colors.hexToHsv(hex)
    h = h or 0
    s = s or 1
    v = v or 1
    local width = rowWidth()
    local dialog -- forward-declared, closed over by cell callbacks below

    local function reopen(new_hex)
        UIManager:close(dialog)
        CustomColorDialog.show{ current_hex = new_hex, on_apply = opts.on_apply }
    end

    -- Hue row(s): picking a hue keeps the current saturation/value.
    local hue_entries = {}
    for _, hue in ipairs(HUES) do
        local entry_hex = Colors.hsvToHex(hue, 1, 1)
        hue_entries[#hue_entries + 1] = {
            color = cellColor(entry_hex),
            selected = math.abs((hue - h + 180) % 360 - 180) < 1,
            callback = function()
                reopen(Colors.hsvToHex(hue, s, v))
            end,
        }
    end
    local hue_rows = VerticalGroup:new{ align = "left" }
    local i = 1
    while hue_entries[i] do
        local chunk = {}
        for c = 1, HUE_COLUMNS do
            if hue_entries[i] then
                chunk[#chunk + 1] = hue_entries[i]
                i = i + 1
            end
        end
        if #hue_rows > 0 then
            table.insert(hue_rows, VerticalSpan:new{ width = CELL_GAP })
        end
        table.insert(hue_rows, buildRow(chunk, HUE_COLUMNS, width))
    end

    -- Saturation (columns) x value (rows) grid at the CURRENT hue.
    local sv_rows = VerticalGroup:new{ align = "left" }
    for row_i, val in ipairs(VAL_STEPS) do
        local row_entries = {}
        for _, sat in ipairs(SAT_STEPS) do
            local entry_hex = Colors.hsvToHex(h, sat, val)
            row_entries[#row_entries + 1] = {
                color = cellColor(entry_hex),
                selected = math.abs(sat - s) < 0.05 and math.abs(val - v) < 0.05,
                callback = function()
                    reopen(Colors.hsvToHex(h, sat, val))
                end,
            }
        end
        if row_i > 1 then
            table.insert(sv_rows, VerticalSpan:new{ width = CELL_GAP })
        end
        table.insert(sv_rows, buildRow(row_entries, #SAT_STEPS, width))
    end

    -- Live preview: the color as it stands right now, with the hex spelled
    -- out in a text color that stays readable whatever the shade (the same
    -- contrast fix ui/swatch_grid.lua's custom swatch uses).
    local preview = FrameContainer:new{
        width = width,
        height = PREVIEW_H,
        padding = 0,
        margin = 0,
        bordersize = Size.border.thin,
        color = Blitbuffer.COLOR_DARK_GRAY,
        radius = CELL_RADIUS,
        background = cellColor(hex),
        CenterContainer:new{
            dimen = Geom:new{ w = width - 2 * Size.border.thin, h = PREVIEW_H - 2 * Size.border.thin },
            TextWidget:new{
                text = hex,
                face = Font:getFace("cfont", 18),
                bold = true,
                fgcolor = Colors.contrastTextColor(hex),
            },
        },
    }

    local content = VerticalGroup:new{
        align = "left",
        preview,
        VerticalSpan:new{ width = Size.padding.large },
        hue_rows,
        VerticalSpan:new{ width = Size.padding.large },
        sv_rows,
    }
    content.not_focusable = true

    dialog = ButtonDialog:new{
        title = _("Custom color"),
        buttons = {
            {
                { text = _("Cancel"), callback = function() UIManager:close(dialog) end },
                {
                    text = _("Apply"),
                    callback = function()
                        UIManager:close(dialog)
                        if opts.on_apply then
                            opts.on_apply(hex)
                        end
                    end,
                },
            },
        },
    }
    dialog:addWidget(content)
    UIManager:show(dialog)
    return dialog
end

return CustomColorDialog
