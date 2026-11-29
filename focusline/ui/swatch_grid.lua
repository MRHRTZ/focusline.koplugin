--[[--
A grid of tappable color swatches (rounded, filled rectangles), each with
its color's name in the middle. The current one is marked by a heavy border,
a bold name and a checkmark.

Shared by the marker popup (`ui/marker_popup.lua`, where a tap applies the
color immediately and the popup stays open) and the settings-menu color
picker (`ui/color_picker.lua`), so both always offer the same palette and
look the same.

    local grid = SwatchGrid.new{
        width = available_width,
        palette = Colors.PALETTE,     -- { { id, label, hex }, ... }
        current_id = "fl_gold",       -- may be nil / not in the palette
        columns = 4,                  -- default 4
        on_pick = function(id) end,   -- called after the selection moved
        on_custom_tap = function(entry) end, -- called INSTEAD of on_pick when
                                       -- the "Custom color" swatch (the
                                       -- palette entry with `is_custom`,
                                       -- lib/colors.lua's Colors.CUSTOM_ID)
                                       -- is tapped - every tap on it opens a
                                       -- hex-code picker rather than applying
                                       -- a fixed color, so the caller owns
                                       -- showing that dialog and, once a hex
                                       -- is chosen, calling grid:setCurrent()/
                                       -- grid:refreshColor() and its own
                                       -- on_pick-equivalent itself.
    }
    grid:setCurrent("fl_rose")        -- move the selection programmatically
    grid:refreshColor("fl_custom")    -- re-read a palette entry's color (for
                                       -- the custom swatch, after its hex
                                       -- changed) and repaint just that swatch

The returned widget is a plain VerticalGroup; the caller owns repainting
(typically `UIManager:setDirty(dialog, "ui")` from `on_pick`).
--]]--

local Blitbuffer = require("ffi/blitbuffer")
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
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Screen = Device.screen

local Colors = require("focusline/lib/colors")

local SWATCH_H = Screen:scaleBySize(52)
local SWATCH_GAP = Screen:scaleBySize(12)
local SWATCH_RADIUS = Screen:scaleBySize(8)
local BORDER_IDLE = Size.border.thin
local BORDER_SELECTED = Screen:scaleBySize(3)

local LABEL_PADDING = Screen:scaleBySize(4) -- label to swatch border, each side
local LABEL_SIZES = { 16, 15, 14, 13, 12, 11, 10 } -- tried largest first
local CHECK = "\u{2713} "

-- The largest label font at which every name in `palette` fits a swatch
-- `max_w` wide, measured the way the selected swatch draws it (bold, with
-- the checkmark) so that picking a color never makes its name overflow.
-- One size for the whole grid, so the names line up as a set. If even the
-- smallest size is too wide, the names are truncated (see Swatch:_build).
local function fitLabelFace(palette, max_w)
    for _, size in ipairs(LABEL_SIZES) do
        local face = Font:getFace("cfont", size)
        local fits = true
        for _, entry in ipairs(palette) do
            local probe = TextWidget:new{ text = CHECK .. entry.label, face = face, bold = true }
            local w = probe:getSize().w
            probe:free()
            if w > max_w then
                fits = false
                break
            end
        end
        if fits then
            return face
        end
    end
    return Font:getFace("cfont", LABEL_SIZES[#LABEL_SIZES])
end

-- The pencil hint added to the "Custom color" swatch's label, so it reads
-- differently from a normal, already-final color even before it is tapped.
local GLYPH_EDIT = "\u{270E} "

local Swatch = InputContainer:extend{
    color = nil, -- Blitbuffer color (already night-mode pre-inverted, see
                 -- Colors.swatchColor() - always displays as `hex` on screen)
    hex = nil, -- the same color's "#RRGGBB", used only to pick a readable
               -- label color (Colors.contrastTextColor) - independent of
               -- night mode for the same reason `color` is pre-inverted
    label = nil, -- the color's name, drawn in the middle of the swatch
    face = nil, -- label font
    width = nil,
    height = SWATCH_H,
    selected = false,
    is_custom = false, -- the "Custom color" slot: label gets a pencil hint
    callback = nil,
}

function Swatch:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.width, h = self.height }
    self:_build()
    self.ges_events = {
        TapSwatch = { GestureRange:new{ ges = "tap", range = self.dimen } },
    }
end

function Swatch:_build()
    local border = self.selected and BORDER_SELECTED or BORDER_IDLE
    local text = self.label or ""
    if self.selected then
        text = CHECK .. text
    end
    if self.is_custom then
        text = GLYPH_EDIT .. text
    end
    local content
    if text ~= "" then
        content = TextWidget:new{
            text = text,
            face = self.face or Font:getFace("cfont", 14),
            bold = self.selected,
            -- Most palette swatches are pale pastels (dark text reads fine),
            -- but the custom swatch can be ANY color the reader picks,
            -- including a dark one - so its label brightness follows the
            -- swatch's own luminance rather than always assuming "light
            -- background". Colors.contrastTextColor() already accounts for
            -- night mode's screen-wide inversion.
            fgcolor = self.hex and Colors.contrastTextColor(self.hex)
                or (Screen.night_mode and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK),
            max_width = self.width - 2 * border - 2 * LABEL_PADDING,
        }
    else
        content = HorizontalSpan:new{ width = 0 }
    end
    self[1] = FrameContainer:new{
        padding = 0,
        margin = 0,
        bordersize = border,
        color = self.selected and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_DARK_GRAY,
        radius = SWATCH_RADIUS,
        background = self.color,
        CenterContainer:new{
            dimen = Geom:new{ w = self.width - 2 * border, h = self.height - 2 * border },
            content,
        },
    }
end

function Swatch:setSelected(selected)
    selected = selected and true or false
    if selected == self.selected then
        return
    end
    self.selected = selected
    if self[1] then
        self[1]:free()
    end
    self:_build()
end

-- Re-reads self.color/self.hex (caller has already changed them) and
-- repaints - used for the "Custom color" swatch after its hex changes.
function Swatch:refreshColor(color, hex)
    self.color = color
    if hex then
        self.hex = hex
    end
    if self[1] then
        self[1]:free()
    end
    self:_build()
end

function Swatch:onTapSwatch()
    if self.callback then
        self.callback()
    end
    return true
end

local SwatchGrid = {}

function SwatchGrid.new(opts)
    local columns = opts.columns or 4
    local palette = opts.palette or Colors.PALETTE
    local swatch_w = math.floor((opts.width - SWATCH_GAP * (columns - 1)) / columns)
    local label_face = fitLabelFace(palette, swatch_w - 2 * BORDER_SELECTED - 2 * LABEL_PADDING)

    local grid = VerticalGroup:new{ align = "left" }
    local swatches = {}
    local row

    for i, entry in ipairs(palette) do
        if (i - 1) % columns == 0 then
            if row then
                table.insert(grid, VerticalSpan:new{ width = SWATCH_GAP })
            end
            row = HorizontalGroup:new{}
            table.insert(grid, row)
        else
            table.insert(row, HorizontalSpan:new{ width = SWATCH_GAP })
        end
        local swatch
        swatch = Swatch:new{
            color = Colors.swatchColor(entry),
            hex = entry.hex,
            label = entry.label,
            face = label_face,
            width = swatch_w,
            selected = entry.id == opts.current_id,
            is_custom = entry.is_custom or false,
            callback = function()
                if entry.is_custom and opts.on_custom_tap then
                    -- The custom swatch never applies itself on tap: it
                    -- opens a hex-code picker, and the caller decides what
                    -- to do once (if) a hex comes back from it.
                    opts.on_custom_tap(entry)
                    return
                end
                for _, other in ipairs(swatches) do
                    other:setSelected(other == swatch)
                end
                if opts.on_pick then
                    opts.on_pick(entry.id)
                end
            end,
        }
        swatch.color_id = entry.id
        table.insert(swatches, swatch)
        table.insert(row, swatch)
    end

    function grid:setCurrent(id)
        for _, swatch in ipairs(swatches) do
            swatch:setSelected(swatch.color_id == id)
        end
    end

    -- Re-reads `entry.hex` for the swatch with `id` (the caller has already
    -- changed it, e.g. in a resolved copy of the palette - see
    -- Colors.resolvePalette()) and repaints just that swatch's color, so a
    -- freshly-picked custom color shows up without rebuilding the whole grid.
    function grid:refreshColor(id, hex)
        for _, swatch in ipairs(swatches) do
            if swatch.color_id == id then
                local color = Blitbuffer.colorFromString(hex)
                if color and Screen.night_mode then
                    color = color:invert()
                end
                swatch:refreshColor(color, hex)
                return
            end
        end
    end

    return grid
end

return SwatchGrid
