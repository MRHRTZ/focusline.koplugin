--[[--
Drawing: teaches `ReaderView:drawHighlightRect` how to paint focusline's own
composite look - a STYLE (box, border, pinned, the plain and ornament
underlines, or one of the stock underscore/strikeout/invert) with an
optional EDGE IMAGE (decorative PNG/SVG icon)
layered on top, independently of each other - while delegating every plain
stock style with no edge image to the original KOReader implementation
unchanged (so it renders and edits identically to a normal highlight,
including the stock highlight-edit dialog's live color swatches).

This is the single shared choke point `ReaderView:drawSavedHighlight`/
`drawTempHighlight` already funnel every highlight through (confirmed by
reading readerview.lua), so hooking it here means the live marker and any
normal repaint of the saved annotation render identically, with no second
code path to keep in sync.

Must be installed exactly once per KOReader process (monkey-patches the
`ReaderView` class, not an instance), guarded by `_focusline_patched`.
--]]--

local Blitbuffer = require("ffi/blitbuffer")
local ImageWidget = require("ui/widget/imagewidget")
local ReaderView = require("apps/reader/modules/readerview")
local RenderImage = require("ui/renderimage")
local Screen = require("device").screen
local Size = require("ui/size")
local logger = require("logger")
local util = require("util")
local Templates = require("focusline/lib/templates")

local Draw = {}

-- Fixed translucency for the "Box"/"Pinned" fill (0 = invisible, 1 =
-- opaque), independent of the stock "highlight_lighten_factor" setting so
-- switching stock highlight settings never silently changes the marker's
-- look.
local BOX_ALPHA = 0.3
local BOX_BORDER_THICK_BASE = Size.line.medium

-- "Pinned" style: a borderless tint (like Box, minus the border) with a
-- text-selection style handle at each end of the marked text - a vertical
-- bar capped with a round dot. The handle at the start has its dot on top,
-- the one at the end has its dot at the bottom.
local PIN_DOT_R_BASE = math.max(3, Screen:scaleBySize(3))
local PIN_LINE_THICK_BASE = Size.line.thick

-- Wavy/squiggly underline geometry. KOReader has no native wavy drawer (the
-- stock "underscore" is a straight line), so this hand-draws one as a
-- sine-like ripple of thickened pixel columns just under the baseline.
local WAVE_AMPLITUDE = 2 -- px, peak-to-center vertical travel
local WAVE_PERIOD = 10 -- px, one full ripple cycle
local WAVE_THICKNESS_BASE = math.max(1, Size.line.thick)

-- Other plain underlines: dashed/dotted/double. All are drawn just under the
-- baseline, like the stock "underscore".
local DASH_LEN = Screen:scaleBySize(6)
local DASH_GAP = Screen:scaleBySize(4)
local DOT_GAP = Screen:scaleBySize(5)
local DOT_R_BASE = math.max(1, Size.line.thick)
local DOUBLE_GAP = Screen:scaleBySize(2)

-- Ornament underlines: a thin line with a small drawing (ornaments/*.svg) in
-- the middle of it or at its ends, like a page divider.
--
-- Every ornament file is drawn 40 units tall with the line it belongs to
-- running through its vertical center, about 3 units thick. A "center"
-- ornament sits in the middle of the line. An "ends" ornament is drawn as
-- the piece for the START of the line (the line leaves it on the right) and
-- is mirrored for the end of the line.
local ORNAMENTS = {
    underline_diamond = { file = "ornaments/diamond.svg", place = "ends" },
    underline_flourish = { file = "ornaments/flourish.svg", place = "ends" },
    underline_leaves = { file = "ornaments/leaves.svg", place = "center" },
    underline_scroll = { file = "ornaments/scroll.svg", place = "center" },
    underline_flower = { file = "ornaments/flower.svg", place = "center" },
    underline_bow = { file = "ornaments/bow.svg", place = "center" },
    underline_quill = { file = "ornaments/quill.svg", place = "center" },
}
local ORNAMENT_H_RATIO = 0.5 -- ornament height, as a share of the text line's
local ORNAMENT_MIN_H = 7 -- px; smaller than this it is only a blot
local ORNAMENT_LINE_RATIO = 3 / 40 -- line thickness, as a share of the ornament's height

-- Weight (line/box/border thickness - Thin/Medium/Bold, see
-- lib/templates.lua's Templates.WEIGHTS/getWeightById): every hand-drawn
-- style's own thickness constant above is a BASE value for "Medium" (scale
-- 1.0); this scales it by the chosen weight's factor, floored at 1px so no
-- weight can make a line vanish entirely. `weight_scale` is nil (treated as
-- 1.0, i.e. Medium) wherever a caller has no weight to give (standalone
-- previews that don't vary by weight).
local function weighted(base, weight_scale)
    return math.max(1, math.floor(base * (weight_scale or 1) + 0.5))
end

local function boxBorderThick(weight_scale)
    return weighted(BOX_BORDER_THICK_BASE, weight_scale)
end

local function pinLineThick(weight_scale)
    return weighted(PIN_LINE_THICK_BASE, weight_scale)
end

local function pinDotR(weight_scale)
    return math.max(3, weighted(PIN_DOT_R_BASE, weight_scale))
end

local function waveThickness(weight_scale)
    return weighted(WAVE_THICKNESS_BASE, weight_scale)
end

local function underlineThick(weight_scale)
    return weighted(Size.line.thick, weight_scale)
end

local function doubleThick(weight_scale)
    return weighted(Size.line.medium, weight_scale)
end

local function dotR(weight_scale)
    return weighted(DOT_R_BASE, weight_scale)
end

-- Stock "Underline"/"Strikethrough" styles, replicated here (see
-- paintUnderlineStock/paintStrikeoutStock below) only when weight differs
-- from Medium - their BASE thickness matches KOReader's own
-- readerview.lua:drawHighlightRect exactly (Size.line.thick for underscore,
-- Size.line.medium for strikeout), so at Medium weight there would be no
-- visible difference from the stock drawer this replaces.
local function stockUnderlineThick(weight_scale)
    return weighted(Size.line.thick, weight_scale)
end

local function stockStrikeoutThick(weight_scale)
    return weighted(Size.line.medium, weight_scale)
end

-- Set by Draw.install(): absolute path of the plugin folder, where the
-- ornament files are.
local plugin_dir

-- The color to hand to the blitter so a line comes out in `color` on screen.
-- In night mode the whole screen is inverted, and a color painted as-is would
-- be shown as its inverse (a gold box with a blue outline); KOReader's own
-- underline/strikeout drawers pre-invert colors for the same reason. Grays
-- are left alone: inverted, they still read as "a line on the page".
local function lineColor(color)
    if Screen.night_mode and not Blitbuffer.isColor8(color) then
        return color:invert()
    end
    return color
end

-- Paints a wavy underline spanning the full width of a highlight rect, one
-- pixel column at a time. `bb:setPixel` auto-converts `color` to whatever
-- pixel format the target blitbuffer actually uses (gray/RGB16/RGB24/RGB32,
-- see ffi/blitbuffer.lua's per-type `:set()`), so this needs no gray/color
-- branching unlike the rect-fill helpers below.
local function paintWavyUnderline(bb, x, y, w, h, color, weight_scale)
    color = lineColor(color)
    local thick = waveThickness(weight_scale)
    local baseline = y + h - thick
    for ix = 0, w - 1 do
        local dy = math.floor(WAVE_AMPLITUDE * math.sin((ix / WAVE_PERIOD) * 2 * math.pi) + 0.5)
        local py = baseline + dy
        for t = 0, thick - 1 do
            bb:setPixel(x + ix, py + t, color)
        end
    end
end

-- Tints a rect with `fill_color`, the text under it staying readable.
local function paintTint(bb, x, y, w, h, fill_color, is_gray, alpha)
    if is_gray then
        bb:darkenRect(x, y, w, h, alpha)
    elseif bb:getInverse() == 1 then
        -- Multiplying does nothing useful on night mode's black background;
        -- blend the (pre-inverted) color over it instead, as KOReader's own
        -- "lighten" drawer does.
        local c = Blitbuffer.ColorRGB32(fill_color.r, fill_color.g, fill_color.b, 0xFF * alpha):invert()
        bb:blendRectRGB32(x, y, w, h, c)
    else
        bb:multiplyRectRGB(x, y, w, h, fill_color)
    end
end

-- A rect-painting function bound to `bb`/`color` that picks the gray or
-- RGB32 blitter as appropriate - the same choice every style below needs to
-- make repeatedly for its various lines/dots/dashes.
local function rectPainter(bb, color, is_gray)
    if is_gray then
        return function(x, y, w, h) bb:paintRect(x, y, w, h, color) end
    end
    return function(x, y, w, h) bb:paintRectRGB32(x, y, w, h, color) end
end

local function circlePainter(bb, color)
    return function(cx, cy, r) bb:paintCircle(cx, cy, r, color) end
end

-- Paints the translucent-fill + border "Box" style.
local function paintBox(bb, x, y, w, h, fill_color, is_gray, _is_first, _is_last, weight_scale)
    paintTint(bb, x, y, w, h, fill_color, is_gray, BOX_ALPHA)
    local border_color = is_gray and Blitbuffer.COLOR_GRAY_2 or lineColor(fill_color)
    local paintLine = rectPainter(bb, border_color, is_gray)
    local thick = boxBorderThick(weight_scale)
    paintLine(x, y, w, thick)
    paintLine(x, y + h - thick, w, thick)
    paintLine(x, y, thick, h)
    paintLine(x + w - thick, y, thick, h)
end

-- Paints the "Border" style: Box's outline, with no fill at all - for a mark
-- that frames the text without tinting it.
local function paintBorder(bb, x, y, w, h, fill_color, is_gray, _is_first, _is_last, weight_scale)
    local border_color = is_gray and Blitbuffer.COLOR_GRAY_2 or lineColor(fill_color)
    local paintLine = rectPainter(bb, border_color, is_gray)
    local thick = boxBorderThick(weight_scale)
    paintLine(x, y, w, thick)
    paintLine(x, y + h - thick, w, thick)
    paintLine(x, y, thick, h)
    paintLine(x + w - thick, y, thick, h)
end

-- Paints the "Pinned" style: Box's tint with no border, plus a handle like
-- the ones at the ends of a text selection - a vertical bar with a round dot
-- - where the marked text starts (dot on top) and where it ends (dot at the
-- bottom). `is_first`/`is_last` say whether this rect is the first/last line
-- of the marked text: a sentence running over three lines gets one handle at
-- its very start and one at its very end, not a pair on every line.
local function paintPinned(bb, x, y, w, h, fill_color, is_gray, is_first, is_last, weight_scale)
    paintTint(bb, x, y, w, h, fill_color, is_gray, BOX_ALPHA)
    local line_color = is_gray and Blitbuffer.COLOR_GRAY_2 or lineColor(fill_color)
    local paintLine = rectPainter(bb, line_color, is_gray)
    local paintDot = circlePainter(bb, line_color)
    local bar_w = pinLineThick(weight_scale)
    local r = pinDotR(weight_scale)

    if is_first then
        -- Just outside the rect, so the bar does not touch the first letter.
        local bar_x = x - bar_w
        paintLine(bar_x, y - r, bar_w, h + r)
        paintDot(bar_x + math.floor(bar_w / 2), y - r, r)
    end
    if is_last then
        local bar_x = x + w
        paintLine(bar_x, y, bar_w, h + r)
        paintDot(bar_x + math.floor(bar_w / 2), y + h + r, r)
    end
end

-- Paints a horizontal dashed line: ON for DASH_LEN px, OFF for DASH_GAP px,
-- repeating across the full width.
local function paintDashedLine(paintLine, x, y, w, thick)
    local ix = 0
    while ix < w do
        local seg = math.min(DASH_LEN, w - ix)
        paintLine(x + ix, y, seg, thick)
        ix = ix + DASH_LEN + DASH_GAP
    end
end

-- Paints a horizontal dotted line: one small filled circle every DOT_GAP px.
local function paintDottedLine(paintDot, x, y, w, r)
    local ix = r
    while ix < w do
        paintDot(x + ix, y, r)
        ix = ix + DOT_GAP
    end
end

-- Paints a horizontal double line: two thin parallel lines with a small gap
-- between them, both just under the baseline.
local function paintDoubleLine(paintLine, x, y, w, thick)
    paintLine(x, y - thick - DOUBLE_GAP, w, thick)
    paintLine(x, y, w, thick)
end

-- Ornaments ----------------------------------------------------------------

-- "file:height[:flipped]" -> 8-bit mask blitbuffer. Kept for the plugin's
-- lifetime: the masks are tiny, and rebuilding one means re-reading the SVG.
local ornament_masks = {}
local ornament_mask_count = 0
local ORNAMENT_MASK_LIMIT = 96

-- The line thickness that goes with an ornament `h` px tall.
local function ornamentLineThick(h)
    return math.max(1, math.floor(h * ORNAMENT_LINE_RATIO + 0.5))
end

-- The nearest height not above `h` at which an ornament's own line lands on
-- whole pixel rows, so that it meets the line painted beside it without a
-- half-pixel step: the ornament is centered on the line, so the two must be
-- both even or both odd in height.
local function ornamentHeight(h)
    while h > 1 and (h - ornamentLineThick(h)) % 2 ~= 0 do
        h = h - 1
    end
    return h
end

-- Renders an ornament `h` px tall into a mask: one byte per pixel, saying how
-- much of that pixel the drawing covers. That is the form the blitter tints
-- (it is how text is drawn in a color), so one black drawing can be painted
-- in whatever color the marker has. Returns nil if the file can't be drawn.
local function buildOrnamentMask(full_path, h, flipped)
    local src = RenderImage:renderSVGImageFile(full_path, nil, h)
    if not src then
        return nil
    end
    local sw, sh = src:getWidth(), src:getHeight()
    local mask = Blitbuffer.new(sw, sh, Blitbuffer.TYPE_BB8)
    for py = 0, sh - 1 do
        for px = 0, sw - 1 do
            local alpha = src:getPixel(px, py).alpha
            if alpha ~= 0 then
                mask:setPixel(flipped and (sw - 1 - px) or px, py, Blitbuffer.Color8(alpha))
            end
        end
    end
    src:free()
    return mask
end

local function getOrnamentMask(file, h, flipped)
    if not plugin_dir then
        return nil
    end
    local key = file .. ":" .. h .. (flipped and ":f" or "")
    local mask = ornament_masks[key]
    if mask ~= nil then
        return mask or nil -- `false` remembers a file that could not be drawn
    end
    if ornament_mask_count >= ORNAMENT_MASK_LIMIT then
        for _, old in pairs(ornament_masks) do
            if old then
                old:free()
            end
        end
        ornament_masks = {}
        ornament_mask_count = 0
    end
    local ok, res = pcall(buildOrnamentMask, plugin_dir .. "/" .. file, h, flipped)
    if not ok or not res then
        logger.warn("focusline: failed to load ornament", file, res)
        res = false
    end
    ornament_masks[key] = res
    ornament_mask_count = ornament_mask_count + 1
    return res or nil
end

-- The ornament at `want_h`, or at the largest smaller height at which it is
-- no wider than `max_w`. Returns nil when there is no room for it at a size
-- worth drawing (a short word): the caller then draws a plain line.
local function fitOrnamentMask(file, want_h, max_w)
    local h = ornamentHeight(want_h)
    for _ = 1, 4 do
        if h < ORNAMENT_MIN_H then
            return nil
        end
        local mask = getOrnamentMask(file, h)
        if not mask then
            return nil
        end
        local mw = mask:getWidth()
        if mw <= max_w then
            return mask
        end
        -- Too wide: shrink in proportion, and by at least one step.
        h = ornamentHeight(math.min(h - 1, math.floor(h * max_w / mw)))
    end
    return nil
end

-- Paints the mask in `color` with its top left corner at (x, y).
local function paintOrnamentMask(bb, mask, x, y, color, is_gray)
    if is_gray then
        bb:colorblitFrom(mask, x, y, 0, 0, mask:getWidth(), mask:getHeight(), color)
    else
        bb:colorblitFromRGB32(mask, x, y, 0, 0, mask:getWidth(), mask:getHeight(), color)
    end
end

-- Paints an ornament underline `w` px wide starting at `x`, the line running
-- along `axis_y`, the ornament `want_h` px tall where there is room for it.
-- `is_first`/`is_last`: whether this is the first/last line of the marked
-- text - an "ends" ornament goes where the text starts and where it ends, so
-- a sentence running over several lines reads as one long divider.
-- `weight_scale` only ever scales the STRAIGHT LINE segments this paints
-- (the plain stretch beside/between the ornament artwork, same role as a
-- plain underline's own thickness) - never the ornament mask itself or its
-- position. The mask is positioned (`maskTop`) from the UNSCALED thickness
-- the artwork was drawn to match (ornamentLineThick), which stays the
-- vertical center of the line regardless of the line's own (possibly
-- weight-scaled) height, so the mask and the line it continues always meet
-- cleanly at any weight. Scaling the mask itself would mean re-rendering the
-- artwork at a different size for every weight, changing its look rather
-- than just its line thickness.
local function paintOrnamentLine(bb, x, axis_y, w, want_h, color, is_gray, is_first, is_last, spec, weight_scale)
    local paintLine = rectPainter(bb, color, is_gray)
    local function line(x0, x1, thick)
        if x1 > x0 then
            paintLine(x0, axis_y - math.floor(thick / 2), x1 - x0, thick)
        end
    end
    -- Where to put a mask so that its own line continues the painted one.
    local function maskTop(mask, thick)
        return axis_y - math.floor(thick / 2) - math.floor((mask:getHeight() - thick) / 2)
    end

    if spec.place == "center" then
        local mask = fitOrnamentMask(spec.file, want_h, w)
        if not mask then
            line(x, x + w, weighted(ornamentLineThick(want_h), weight_scale))
            return
        end
        local thick = ornamentLineThick(mask:getHeight())
        local mask_x = x + math.floor((w - mask:getWidth()) / 2)
        local line_thick = weighted(thick, weight_scale)
        line(x, mask_x, line_thick)
        line(mask_x + mask:getWidth(), x + w, line_thick)
        paintOrnamentMask(bb, mask, mask_x, maskTop(mask, thick), color, is_gray)
        return
    end

    -- "ends": one piece where the text starts, its mirror image where it ends.
    local pieces = (is_first and 1 or 0) + (is_last and 1 or 0)
    if pieces == 0 then
        -- A line in the middle of the marked text: just the line.
        line(x, x + w, weighted(ornamentLineThick(ornamentHeight(want_h)), weight_scale))
        return
    end
    -- Sized on the unflipped piece, so that both ends get the same height.
    local sized = fitOrnamentMask(spec.file, want_h, math.floor(w / pieces))
    if not sized then
        line(x, x + w, weighted(ornamentLineThick(want_h), weight_scale))
        return
    end
    local piece_h = sized:getHeight()
    local thick = ornamentLineThick(piece_h)
    local line_x0, line_x1 = x, x + w
    if is_first then
        paintOrnamentMask(bb, sized, x, maskTop(sized, thick), color, is_gray)
        line_x0 = x + sized:getWidth()
    end
    if is_last then
        local mirrored = getOrnamentMask(spec.file, piece_h, true)
        if mirrored then
            line_x1 = x + w - mirrored:getWidth()
            paintOrnamentMask(bb, mirrored, line_x1, maskTop(mirrored, thick), color, is_gray)
        end
    end
    line(line_x0, line_x1, weighted(thick, weight_scale))
end

-- The plain underline kinds below share one shape: something drawn in a thin
-- band just under the baseline, same as the stock "underscore". Each has the
-- `(bb, x, y, w, h, fill_color, is_gray, is_first, is_last)` signature every
-- other style painter uses, so all of them can sit in one dispatch table
-- (see HAND_DRAWN_STYLES below) rather than needing their own special case
-- in both the live drawer and the picker preview.
local function paintUnderlineDashed(bb, x, y, w, h, fill_color, is_gray, _is_first, _is_last, weight_scale)
    local color = is_gray and Blitbuffer.COLOR_GRAY_4 or lineColor(fill_color)
    local thick = underlineThick(weight_scale)
    paintDashedLine(rectPainter(bb, color, is_gray), x, y + h - thick, w, thick)
end

local function paintUnderlineDotted(bb, x, y, w, h, fill_color, is_gray, _is_first, _is_last, weight_scale)
    local color = is_gray and Blitbuffer.COLOR_GRAY_4 or lineColor(fill_color)
    local r = dotR(weight_scale)
    paintDottedLine(circlePainter(bb, color), x, y + h - r - 1, w, r)
end

local function paintUnderlineDouble(bb, x, y, w, h, fill_color, is_gray, _is_first, _is_last, weight_scale)
    local color = is_gray and Blitbuffer.COLOR_GRAY_4 or lineColor(fill_color)
    local thick = doubleThick(weight_scale)
    paintDoubleLine(rectPainter(bb, color, is_gray), x, y + h - thick, w, thick)
end

-- A plain `(bb, x, y, w, h, fill_color, is_gray, is_first, is_last,
-- weight_scale)` wrapper so the wavy underline (whose own
-- paintWavyUnderline() needs no is_gray branching, see its comment) fits the
-- same dispatch table as every other hand-drawn kind.
local function paintUnderlineWavyStyle(bb, x, y, w, h, fill_color, _is_gray, _is_first, _is_last, weight_scale)
    paintWavyUnderline(bb, x, y, w, h, fill_color, weight_scale)
end

-- Weight-aware replicas of KOReader's OWN "underscore"/"strikeout" drawers
-- (readerview.lua's drawHighlightRect) - used ONLY when
-- lib/templates.lua's Templates.resolve routes one of them through
-- focusline's own drawer (weight differs from Medium, and/or an edge image
-- is layered on); otherwise these two styles keep being painted by
-- KOReader's unmodified stock drawer. Position and BASE thickness here
-- match the stock drawer exactly, so at Medium weight there is no visible
-- difference switching between the two code paths (e.g. toggling an edge
-- image on/off on an Underline-styled marker).
--
-- `is_paging` (11th positional arg, read only here - every other painter in
-- HAND_DRAWN_STYLES ignores an 11th argument) mirrors the stock drawer's own
-- +2px nudge for "strikeout" in paged documents (PDF/DJVU).
local function paintUnderlineStock(bb, x, y, w, h, fill_color, is_gray, _is_first, _is_last, weight_scale)
    local color = is_gray and Blitbuffer.COLOR_GRAY_4 or lineColor(fill_color)
    local thick = stockUnderlineThick(weight_scale)
    rectPainter(bb, color, is_gray)(x, y + h - 1, w, thick)
end

local function paintStrikeoutStock(bb, x, y, w, h, fill_color, is_gray, _is_first, _is_last, weight_scale, is_paging)
    local color = is_gray and Blitbuffer.COLOR_BLACK or lineColor(fill_color)
    local thick = stockStrikeoutThick(weight_scale)
    local line_y = y + math.floor(h / 2) + 1 + (is_paging and 2 or 0)
    rectPainter(bb, color, is_gray)(x, line_y, w, thick)
end

-- A style painter for one ornament underline: the line runs where the stock
-- underline does, with the ornament centered on it. Weight scales the plain
-- line either side of the ornament drawing itself (see paintOrnamentLine);
-- the ornament ARTWORK's own rendered size/line thickness is derived from
-- its height (ORNAMENT_H_RATIO/ORNAMENT_LINE_RATIO) and does not itself
-- change with weight, so Bold/Thin only changes the connecting line, not the
-- ornament's look.
local function ornamentPainter(spec)
    return function(bb, x, y, w, h, fill_color, is_gray, is_first, is_last, weight_scale)
        local color = is_gray and Blitbuffer.COLOR_GRAY_4 or lineColor(fill_color)
        local want_h = math.floor(h * ORNAMENT_H_RATIO)
        paintOrnamentLine(bb, x, y + h - 1, w, want_h, color, is_gray, is_first, is_last, spec, weight_scale)
    end
end

-- Every focusline style kind dispatched by `style_kind` whenever it is
-- routed through the "focusline" drawer - shared by the live
-- `drawHighlightRect` patch below and by `Draw.paintStylePreview`, so the
-- two can never visually diverge. Most of these have no stock KOReader
-- drawer at all; "underscore"/"strikeout" DO (and still use it directly,
-- unlisted here as their OWN style_kind strings, whenever
-- Templates.resolve keeps their native drawer - no edge image, weight at
-- Medium) but also need a weight-aware stand-in for when that's not the
-- case (see paintUnderlineStock/paintStrikeoutStock above and
-- Templates.resolve's weight_nondefault check). Only "invert" (no line to
-- thicken) is never in this table and always delegates to KOReader's own
-- drawer.
local HAND_DRAWN_STYLES = {
    box = paintBox,
    border = paintBorder,
    pinned = paintPinned,
    underscore = paintUnderlineStock,
    strikeout = paintStrikeoutStock,
    underline_wavy = paintUnderlineWavyStyle,
    underline_dashed = paintUnderlineDashed,
    underline_dotted = paintUnderlineDotted,
    underline_double = paintUnderlineDouble,
}
for kind, spec in pairs(ORNAMENTS) do
    HAND_DRAWN_STYLES[kind] = ornamentPainter(spec)
end

-- Style kinds that look different at the start and at the end of the marked
-- text, and so need to know which of its lines a rect is.
local ENDS_MATTER = { pinned = true }
for kind, spec in pairs(ORNAMENTS) do
    if spec.place == "ends" then
        ENDS_MATTER[kind] = true
    end
end

-- Whether `rect` is the first and/or the last line of the marker's text.
-- drawHighlightRect is handed one line at a time, with nothing to say which,
-- so the rect is looked up among the marker's own (in reading order).
-- Returns true, true when that can't be told, so that nothing goes missing.
local function rectEnds(marker, rect)
    if not marker then
        return true, true
    end
    local ok, boxes = pcall(marker.getCurrentBoxes, marker)
    if not ok or type(boxes) ~= "table" then
        return true, true
    end
    -- The two sets of rects come from the same text but not always from the
    -- same call, so they are matched by position rather than compared
    -- exactly: a box is `rect` if rect's center lies inside it.
    local cx, cy = rect.x + rect.w / 2, rect.y + rect.h / 2
    local function same(box)
        return cx >= box.x and cx <= box.x + box.w and cy >= box.y and cy <= box.y + box.h
    end
    local first, last, found
    for _, box in ipairs(boxes) do
        if box.h and box.h ~= 0 then
            first = first or box
            last = box
            found = found or same(box)
        end
    end
    if not found then
        return true, true
    end
    return same(first), same(last)
end

-- The same question as rectEnds(), for the persistent highlight line being
-- drawn right now. KOReader adds each line to `highlight.visible_boxes` just
-- before drawing it, so the last entry there is this line, and its `index`
-- says which annotation it belongs to. That annotation's own lines are then
-- looked up once per line: the answer is kept on the entry, which KOReader
-- caches (and drops) together with the page's highlights.
-- Returns true, true when it can't be told, like rectEnds().
local function persistentRectEnds(view)
    local visible = view.highlight.visible_boxes
    local entry = visible and visible[#visible]
    if not entry then
        return true, true
    end
    if entry.focusline_first == nil then
        entry.focusline_first, entry.focusline_last = true, true
        local ok, boxes = pcall(function()
            local item = view.ui.annotation.annotations[entry.index]
            if view.ui.rolling then
                return view.document:getScreenBoxesFromPositions(item.pos0, item.pos1, true)
            end
            return view.document:getPageBoxesFromPositions(item.page, item.pos0, item.pos1)
        end)
        if ok and type(boxes) == "table" then
            local rect = entry.rect
            local function same(box)
                return box.x == rect.x and box.y == rect.y and box.w == rect.w and box.h == rect.h
            end
            local first, last, found
            for _, box in ipairs(boxes) do
                if box.h and box.h ~= 0 then
                    first = first or box
                    last = box
                    found = found or same(box)
                end
            end
            if found then
                entry.focusline_first, entry.focusline_last = same(first), same(last)
            end
        end
    end
    return entry.focusline_first, entry.focusline_last
end

-- Marker:getLineBounds() for the persistent highlight line being drawn right
-- now (see persistentRectEnds() for how it is found), or nil if unknown.
-- Only the unit is kept on the entry: the bounds are screen coordinates,
-- which change when a zoomed page is panned.
local function persistentLineBounds(view, marker, rect)
    local visible = view.highlight.visible_boxes
    local entry = visible and visible[#visible]
    if not entry or not marker then
        return nil
    end
    if entry.focusline_unit == nil then
        local ok, unit = pcall(function()
            return marker:getItemUnit(view.ui.annotation.annotations[entry.index])
        end)
        entry.focusline_unit = ok and unit or false
    end
    if not entry.focusline_unit then
        return nil
    end
    local ok, bounds = pcall(marker.getLineBounds, marker, rect, entry.focusline_unit)
    return ok and bounds or nil
end

-- Whether any of an edge image's places is tied to the first or last line.
local function placesNeedEnds(places)
    for _, place in ipairs(places) do
        if place.line ~= "all" then
            return true
        end
    end
    return false
end

-- icon_relpath -> { [requested_h] = ImageWidget instance }, kept alive for
-- the plugin's lifetime; icons are tiny so this is cheap and avoids
-- re-decoding the SVG on every repaint while the marker sits still.
local icon_cache = {}

-- Renders the icon file to a blitbuffer exactly `h` pixels tall, keeping its
-- aspect ratio. Returns the blitbuffer and whether its alpha is "straight"
-- (NanoSVG) rather than premultiplied (MuPDF) - ImageWidget needs to know.
--
-- Done here rather than by handing ImageWidget the file plus a height:
-- ImageWidget caches a "scale to fit" file render under a key that does not
-- include the requested size, so every later request for the same icon got
-- back whichever size happened to be rendered first (the picker's preview
-- size, or a heading's line height reused on body text).
local function renderIcon(full_path, h)
    if util.getFileNameSuffix(full_path):lower() == "svg" then
        return RenderImage:renderSVGImageFile(full_path, nil, h)
    end
    local icon_bb = RenderImage:renderImageFile(full_path, false)
    if not icon_bb then
        return nil
    end
    local bw, bh = icon_bb:getWidth(), icon_bb:getHeight()
    if bh > 0 and bh ~= h then
        icon_bb = RenderImage:scaleBlitBuffer(icon_bb, math.max(1, math.floor(bw * h / bh + 0.5)), h, true)
    end
    return icon_bb, false
end

local function getIconWidget(plugin_root, icon_relpath, target_h)
    local h = math.max(8, math.floor(target_h))
    local by_size = icon_cache[icon_relpath]
    if not by_size then
        by_size = {}
        icon_cache[icon_relpath] = by_size
    end
    local widget = by_size[h]
    if widget then
        return widget
    end
    local full_path = plugin_root .. "/" .. icon_relpath
    local ok, w = pcall(function()
        local icon_bb, is_straight_alpha = renderIcon(full_path, h)
        if not icon_bb then
            return nil
        end
        local widget = ImageWidget:new{
            image = icon_bb,
            alpha = true,
            -- Like the text and the marker itself, the icon is inverted
            -- along with the page in night mode (a black icon turns white)
            -- instead of being kept as a dark shape in a white box.
            original_in_nightmode = false,
        }
        widget._is_straight_alpha = is_straight_alpha
        return widget
    end)
    if not ok or not w then
        logger.warn("focusline: failed to load icon", full_path, w)
        return nil
    end
    by_size[h] = w
    return w
end

-- Whether the picture file at `full_path` can be drawn at all.
function Draw.canLoadIcon(full_path)
    local ok, icon_bb = pcall(renderIcon, full_path, 32)
    if not ok or not icon_bb then
        return false
    end
    local usable = icon_bb:getWidth() > 0 and icon_bb:getHeight() > 0
    icon_bb:free()
    return usable
end

-- Drops what is cached for an icon whose file has been deleted, since the
-- file name may be used again for another picture.
function Draw.forgetIcon(icon_relpath)
    icon_cache[icon_relpath] = nil
end

local ICON_MIN = 8 -- px; below this an icon is an unreadable smudge
local ICON_GAP = BOX_BORDER_THICK_BASE + Size.padding.small -- icon to text, when there is room
local ICON_GAP_TIGHT = math.max(1, Size.border.thin) -- ... and when there is not

-- Loads the edge icon at `want_h`, shrunk if needed so it is no wider than
-- `max_w` (never below ICON_MIN). Returns the widget and its size.
local function fitIcon(plugin_root, icon_relpath, want_h, max_w)
    local icon = getIconWidget(plugin_root, icon_relpath, want_h)
    if not icon then
        return nil
    end
    local size = icon:getSize()
    if max_w and size.w > max_w and size.w > 0 then
        local fit_h = math.max(ICON_MIN, math.floor(want_h * max_w / size.w))
        if fit_h < want_h then
            icon = getIconWidget(plugin_root, icon_relpath, fit_h)
            if not icon then
                return nil
            end
            size = icon:getSize()
        end
    end
    return icon, size
end

-- Loads the edge icon for a strip of free space `room` px wide: full size
-- with the normal gap to the text if that fits, otherwise shrunk to what the
-- strip allows with a hairline gap. Returns widget, size, gap.
local function fitIconBeside(plugin_root, icon_relpath, want_h, room)
    local icon, size = fitIcon(plugin_root, icon_relpath, want_h)
    if not icon then
        return nil
    end
    if size.w + ICON_GAP <= room then
        return icon, size, ICON_GAP
    end
    -- Not enough room for the full-size icon: every pixel counts now, so
    -- give up the comfortable gap before giving up icon size.
    icon, size = fitIcon(plugin_root, icon_relpath, want_h, math.max(ICON_MIN, room - ICON_GAP_TIGHT))
    if not icon then
        return nil
    end
    return icon, size, ICON_GAP_TIGHT
end

-- Paints `template.edge_icon` on one `side` ("left" | "right" | "top" |
-- "bottom") of the marked text - never on top of any
-- text, the marker's own or its neighbours'.
--
-- A left/right icon is a flag in the free space beside the LINE the rect is
-- on, not beside the rect itself: a marker usually starts or ends mid-line
-- (the second sentence of a paragraph, a single word), and an icon hung
-- directly off the rect would then sit on the words next to it. `bounds`
-- (`{left=, right=}`, screen x of where that free space begins on either
-- side, from `Marker:getLineBounds`) says where the line's text stops; the
-- icon is placed just outside it and shrunk to fit the room there is, so it
-- neither covers a letter nor is cut off by the edge of the screen. (With
-- narrow page margins that makes for a small icon: wider margins, or an
-- indented first line, give it room to be drawn at full size.)
local function paintEdgeIcon(bb, x, y, w, h, template, side, plugin_root, bounds)
    if not (template.edge_icon and plugin_root) then
        return
    end
    local icon_h = math.min(h, math.max(16, math.floor(h * 0.7)))
    local icon, size, gap, icon_x, icon_y

    if side == "top" or side == "bottom" then
        icon, size = fitIcon(plugin_root, template.edge_icon, icon_h)
        if not icon then
            return
        end
        icon_x = x + math.floor((w - size.w) / 2)
        icon_y = side == "top" and (y - size.h - ICON_GAP) or (y + h + ICON_GAP)
    elseif side == "right" then
        local screen_w = bb:getWidth()
        local line_right = math.max(x + w, bounds and bounds.right or 0)
        icon, size, gap = fitIconBeside(plugin_root, template.edge_icon, icon_h, screen_w - line_right)
        if not icon then
            return
        end
        icon_x = math.min(line_right + gap, screen_w - size.w)
        icon_y = y + math.floor((h - size.h) / 2)
    else -- "left", default
        local line_left = math.min(x, bounds and bounds.left or x)
        icon, size, gap = fitIconBeside(plugin_root, template.edge_icon, icon_h, line_left)
        if not icon then
            return
        end
        icon_x = math.max(0, line_left - gap - size.w)
        icon_y = y + math.floor((h - size.h) / 2)
    end
    icon:paintTo(bb, icon_x, icon_y)
end

-- `fl` is the resolved focusline context needed at draw time:
--   fl.plugin_root            -- absolute path to focusline.koplugin/, for icons
--   fl.settings               -- needed to resolve a persistent highlight's
--                                OWN frozen template (edge images can be
--                                user-imported, so resolving one needs
--                                Settings:getUserEdgeImages())
--   fl:getCurrentTemplate()   -- returns the LIVE MARKER's composite look
--                                ({style_kind, edge_icon, edge_places}), or
--                                nil. Used only when `drawer == "focusline"`
--                                exactly (the live marker never encodes
--                                itself, see Templates.encodeDrawer) - both
--                                stock call sites (drawPageSavedHighlight /
--                                drawXPointerSavedHighlight / drawTempHighlight)
--                                pass it through unmodified, with no extra
--                                argument, so there is no other way to tell
--                                "paint the marker" apart from "paint this
--                                other item" than the drawer string itself.
--
-- A persistent highlight sharing the marker's hand-drawn/edge-image look
-- can coexist with a live marker styled completely differently (or move
-- while the live marker doesn't, etc.), so it cannot simply reuse the bare
-- "focusline" drawer - there would be no way here to know THIS item's own
-- template rather than the marker's current one. Templates.encodeDrawer()
-- instead folds the resolved template id into the drawer STRING itself
-- (lib/annotation_bridge.lua's createPersistentHighlight/
-- restylePersistentHighlight do this), so it arrives here as an ordinary
-- per-item field needing no new plumbing: decoded back out below via
-- Templates.decodePersistentTemplateId().
--
-- IMPORTANT: the ReaderView monkey-patch below is installed at most ONCE per
-- KOReader process (it patches the class, not an instance), but `fl` itself
-- must track the CURRENTLY OPEN document's plugin instance, which is a new
-- object every time a book is opened. So `Draw.install` is split in two:
-- updating `Draw._active` (cheap, happens on every document open) and the
-- actual one-time monkey-patch (guarded, happens once). The patched function
-- always reads `Draw._active`, never a closed-over `fl` from first install.
Draw._active = nil

function Draw.install(fl)
    Draw._active = fl
    plugin_dir = fl.plugin_root or plugin_dir
    if ReaderView._focusline_patched then
        return
    end
    ReaderView._focusline_patched = true
    local orig_drawHighlightRect = ReaderView.drawHighlightRect

    ReaderView.drawHighlightRect = function(self, bb, _x, _y, rect, drawer, color, draw_note_mark)
        local active = Draw._active
        local persistent_id = Templates.decodePersistentTemplateId(drawer)
        if drawer ~= "focusline" and not persistent_id then
            return orig_drawHighlightRect(self, bb, _x, _y, rect, drawer, color, draw_note_mark)
        end

        local template
        if persistent_id then
            template = Templates.resolveCompositeFromId(active and active.settings, persistent_id)
        else
            template = (active and active:getCurrentTemplate()) or { style_kind = "box" }
        end
        local plugin_root = active and active.plugin_root

        local x, y, w, h = rect.x, rect.y, rect.w, rect.h
        local fill_color = color or Blitbuffer.COLOR_GRAY_4
        local is_gray = Blitbuffer.isColor8(fill_color)
        local style_kind = template.style_kind or "box"

        local painter = HAND_DRAWN_STYLES[style_kind]
        if painter then
            -- Persistent highlights are not tracked by lib/marker.lua (there
            -- is no single "current unit" for an arbitrary one of them), so
            -- rectEnds() has no boxes to match `rect` against and falls back
            -- to treating every line as both first and last - a style like
            -- "Pinned" then shows its start/end handle on every line of a
            -- multi-line persistent highlight, rather than only its very
            -- first/last. Cosmetic-only; the fallback never mis-renders a
            -- single-line one (by far the common case for both markers and
            -- persistent highlights).
            local is_first, is_last = true, true
            if ENDS_MATTER[style_kind] and not persistent_id then
                is_first, is_last = rectEnds(active and active.marker, rect)
            end
            painter(bb, x, y, w, h, fill_color, is_gray, is_first, is_last, template.weight_scale, self.ui.paging)
            -- These have no stock equivalent, so replicate the stock tail of
            -- drawHighlightRect (note-mark indicators) via the pass-through
            -- hack: a drawer name the original function doesn't recognize
            -- paints nothing in its main body, only the note-mark tail.
            if self.highlight.note_mark ~= nil and draw_note_mark ~= nil then
                orig_drawHighlightRect(self, bb, _x, _y, rect, "__focusline_notemark_only__", color, draw_note_mark)
            end
        else
            -- style_kind is one of the real stock drawer names
            -- ("underscore"/"strikeout"/"invert"): delegate to the original
            -- function so the style itself (and its note-mark handling)
            -- renders byte-for-byte like a normal highlight; only the edge
            -- icon below is focusline's own addition.
            orig_drawHighlightRect(self, bb, _x, _y, rect, style_kind, color, draw_note_mark)
        end

        -- Edge icon overlay, independent of which style branch ran above -
        -- this is what lets ANY style carry a decorative edge image.
        if template.edge_icon then
            local bounds
            -- Where the text line's free space begins, so that the icon does
            -- not hang over a neighbouring word (without it, paintEdgeIcon
            -- falls back to the rect's own edges).
            local marker = active and active.marker
            if persistent_id then
                bounds = persistentLineBounds(self, marker, rect)
            elseif marker then
                local ok, res = pcall(marker.getLineBounds, marker, rect)
                bounds = ok and res or nil
            end
            local is_first, is_last = true, true
            if placesNeedEnds(template.edge_places) then
                if persistent_id then
                    is_first, is_last = persistentRectEnds(self)
                else
                    is_first, is_last = rectEnds(marker, rect)
                end
            end
            for _, place in ipairs(template.edge_places) do
                if place.line == "all" or (place.line == "first" and is_first)
                    or (place.line == "last" and is_last) then
                    paintEdgeIcon(bb, x, y, w, h, template, place.side, plugin_root, bounds)
                end
            end
        end
    end
end

-- Standalone preview renderers, independent of any live ReaderView instance:
-- used by `ui/template_picker.lua`'s Style and Edge Image pickers to show
-- each entry's real look (not just a text label) without needing an open
-- document. The live drawer above and these previews share the same paint
-- helpers, so the picker's preview and the live marker never visually
-- diverge.

-- `style` is one of Templates.STYLES (has `.kind`). `weight_scale` is the
-- resolved weight's scale factor (Templates.getWeightById(...).scale), or
-- nil to preview at Medium (1.0) - used by the Style picker so previews
-- match whichever weight is currently selected elsewhere in the same
-- picker.
function Draw.paintStylePreview(bb, x, y, w, h, style, color, weight_scale)
    color = color or Blitbuffer.COLOR_BLACK
    local is_gray = Blitbuffer.isColor8(color)
    local kind = style.kind

    local painter = HAND_DRAWN_STYLES[kind]
    if ORNAMENTS[kind] then
        -- On the page the ornament hangs on the line under the text; here
        -- there is no text, so it is shown on its own, in the middle.
        local c = is_gray and Blitbuffer.COLOR_GRAY_4 or lineColor(color)
        paintOrnamentLine(bb, x, y + math.floor(h / 2), w, math.floor(h * 0.6), c, is_gray, true, true, ORNAMENTS[kind], weight_scale)
    elseif painter then
        if kind == "pinned" then
            -- Leave room for the handles, which stand outside the band.
            local inset_x = pinLineThick(weight_scale) + pinDotR(weight_scale)
            local inset_y = 2 * pinDotR(weight_scale)
            x, y, w, h = x + inset_x, y + inset_y, w - 2 * inset_x, h - 2 * inset_y
        end
        painter(bb, x, y, w, h, color, is_gray, true, true, weight_scale)
        -- "underscore"/"strikeout" are now handled by `painter` above
        -- (paintUnderlineStock/paintStrikeoutStock), not here, so their
        -- preview reflects weight like every other style's.
    elseif kind == "invert" then
        bb:invertRect(x, y, w, h)
    else
        paintBox(bb, x, y, w, h, color, is_gray)
    end
end

-- `edge` is one of Templates.EDGE_IMAGES_BUILTIN/getEdgeImages() (has
-- `.edge_icon`). Draws just the icon, centered, with no underlying style -
-- the Edge Image picker previews the icon on its own, since it composes
-- onto whatever style is separately chosen.
function Draw.paintEdgeImagePreview(bb, x, y, w, h, edge, plugin_root)
    if not (edge and edge.edge_icon and plugin_root) then
        return
    end
    local icon_h = math.max(8, math.floor(h * 0.8))
    local icon = getIconWidget(plugin_root, edge.edge_icon, icon_h)
    if not icon then
        return
    end
    local size = icon:getSize()
    local icon_x = x + math.floor((w - size.w) / 2)
    local icon_y = y + math.floor((h - size.h) / 2)
    icon:paintTo(bb, icon_x, icon_y)
end

return Draw
