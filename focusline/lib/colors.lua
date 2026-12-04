--[[--
Focusline's own marker color palette: eight soft pastel tones, chosen to sit
comfortably behind body text (unlike KOReader's stock highlight colors,
which are saturated "marker pen" hues).

How they reach the screen: every stock code path that paints a saved
highlight (readerview.lua's drawSavedHighlight, pdfdocument.lua's native
annotation writer, ...) turns `item.color` (a NAME, not a color value) into
a real color through `Blitbuffer.colorFromName`, which is a plain lookup in
the `Blitbuffer.HIGHLIGHT_COLORS` name -> "#RRGGBB" table. Registering our
names in that same table is therefore all it takes for the marker's
annotation item to keep carrying an ordinary color NAME (so it stays a
normal, saved, sidecar-serializable highlight) while rendering in a color
KOReader itself has never heard of - no second draw path, no per-call-site
patching.

The names are namespaced (`fl_*`) so they can never collide with a stock or
future KOReader color name, and lowercase because `colorFromName` lowercases
its argument before the lookup.

Stock color names ("yellow", "orange", ...) remain valid marker colors too:
a marker restyled through KOReader's own highlight dialogs (e.g. from the
bookmark list) keeps working and keeps its stock label.
--]]--

local Blitbuffer = require("ffi/blitbuffer")
local Screen = require("device").screen
local _ = require("gettext")

local Colors = {}

-- The last palette slot is not a fixed color: it is "Custom color", which
-- opens a hex-code picker and applies whatever the reader typed - see
-- Colors.setCustomHex()/getCustomHex() below. Its `hex` is therefore nil in
-- the table itself; CUSTOM_DEFAULT_HEX is only the swatch's look (and the
-- hex field's starting value) before the reader has ever set one, chosen to
-- match the "Dusty Pink" swatch this slot replaced.
Colors.CUSTOM_ID = "fl_custom"
Colors.CUSTOM_DEFAULT_HEX = "#D4AFC3"

Colors.PALETTE = {
    { id = "fl_rose", label = _("Muted Rose"), hex = "#D9A0A3" },
    { id = "fl_sage", label = _("Sage"), hex = "#A5C9AC" },
    { id = "fl_apricot", label = _("Soft Apricot"), hex = "#D7B38F" },
    { id = "fl_blue", label = _("Dusty Blue"), hex = "#A4B6D6" },
    { id = "fl_gold", label = _("Muted Gold"), hex = "#D8CC91" },
    { id = "fl_lavender", label = _("Lavender"), hex = "#BCA9D3" },
    { id = "fl_cyan", label = _("Powder Cyan"), hex = "#9CCBD2" },
    { id = Colors.CUSTOM_ID, label = _("Custom color"), hex = nil, is_custom = true },
}

Colors.DEFAULT = "fl_gold"

local BY_ID = {}
for _, entry in ipairs(Colors.PALETTE) do
    BY_ID[entry.id] = entry
end

-- Idempotent; safe to call on every document open. Never overwrites an
-- existing entry, so a (hypothetical) future stock color of the same name
-- would win rather than being silently redefined. The "Custom color" slot
-- has no fixed hex (it is whatever the reader last picked, see
-- Colors.registerCustom()/lib/settings.lua's getCustomColorHex()), so it is
-- skipped here.
function Colors.register()
    if not Blitbuffer.HIGHLIGHT_COLORS then
        return
    end
    for _, entry in ipairs(Colors.PALETTE) do
        if not entry.is_custom and Blitbuffer.HIGHLIGHT_COLORS[entry.id] == nil then
            Blitbuffer.HIGHLIGHT_COLORS[entry.id] = entry.hex
        end
    end
end

-- Registers (or re-registers, unlike Colors.register()) the reader's chosen
-- custom hex under Colors.CUSTOM_ID, so `Blitbuffer.colorFromName("fl_custom")`
-- resolves to it. Called from lib/settings.lua whenever the custom color is
-- read (on every document open) or changed.
function Colors.registerCustom(hex)
    if not Blitbuffer.HIGHLIGHT_COLORS or not hex then
        return
    end
    Blitbuffer.HIGHLIGHT_COLORS[Colors.CUSTOM_ID] = hex
end

function Colors.getById(id)
    return BY_ID[id]
end

-- A copy of Colors.PALETTE with the "Custom color" entry's `hex` filled in
-- from the reader's saved choice (lib/settings.lua's Settings:getCustomColorHex()),
-- so every swatch grid shows that slot in the actual color it stands for
-- rather than a placeholder. `settings` may be nil (falls back to the
-- built-in default hex); every other entry is returned as-is (no copy
-- needed, they are static).
function Colors.resolvePalette(settings)
    local hex = (settings and settings:getCustomColorHex()) or Colors.CUSTOM_DEFAULT_HEX
    local out = {}
    for _, entry in ipairs(Colors.PALETTE) do
        if entry.is_custom then
            out[#out + 1] = { id = entry.id, label = entry.label, hex = hex, is_custom = true }
        else
            out[#out + 1] = entry
        end
    end
    return out
end

-- Human-readable name for a marker color: our palette label, or - for a
-- stock color name - whatever ReaderHighlight calls it.
function Colors.getLabel(ui, color_name)
    local entry = BY_ID[color_name]
    if entry then
        return entry.label
    end
    if ui and ui.highlight and color_name then
        return ui.highlight:getHighlightColorString(color_name)
    end
    return color_name or "?"
end

-- The color a marker color NAME stands for, exactly as defined - the same
-- value KOReader hands to the highlight drawer. Use this (not
-- `ReaderHighlight:getHighlightColor`, which pre-inverts in night mode) for
-- anything painted by `lib/draw.lua`, which does its own night-mode handling.
function Colors.drawColor(color_name)
    return (color_name and Blitbuffer.colorFromName(color_name)) or Blitbuffer.COLOR_BLACK
end

-- The swatch color for a palette entry: a color chooser should show the
-- color being chosen. In night mode the whole screen is inverted, so the
-- color is pre-inverted to come out as itself rather than as its opposite
-- (a navy swatch standing for Muted Gold).
function Colors.swatchColor(entry)
    local color = Blitbuffer.colorFromString(entry.hex)
    if color and Screen.night_mode then
        return color:invert()
    end
    return color
end

-- Perceived brightness of a "#RRGGBB" hex color (ITU-R BT.601 luma),
-- compared against a mid threshold - good enough for picking a readable
-- text color, not for anything color-accuracy-sensitive.
function Colors.isDarkHex(hex)
    local color = Blitbuffer.colorFromString(hex)
    if not color then
        return false
    end
    local luma = 0.299 * color:getR() + 0.587 * color:getG() + 0.114 * color:getB()
    return luma < 140
end

-- The text color that reads clearly painted on top of `hex`: white on a
-- dark background, black on a light one. Pre-compensated for night mode the
-- same way Colors.swatchColor() pre-inverts the swatch's own background -
-- night mode globally inverts the final framebuffer, so the color handed
-- back here must already be the OPPOSITE of what should finally appear,
-- whenever night mode is on, for the visible result to match normal mode.
function Colors.contrastTextColor(hex)
    local visual = Colors.isDarkHex(hex) and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK
    if Screen.night_mode then
        return visual:invert()
    end
    return visual
end

-- HSV <-> hex, used ONLY by ui/custom_color_dialog.lua's color-picker grid
-- (hue strip + saturation/value cells): the dialog lets the reader pick a
-- color by hue/saturation/value rather than typing a hex code, but every
-- other part of Focusline (the palette, the annotation item, lib/draw.lua)
-- still only ever deals in "#RRGGBB" strings - HSV is purely an input
-- convenience, never stored.
local function hsvToRgb(h, s, v)
    h = h % 360
    local c = v * s
    local x = c * (1 - math.abs((h / 60) % 2 - 1))
    local m = v - c
    local r1, g1, b1
    if h < 60 then
        r1, g1, b1 = c, x, 0
    elseif h < 120 then
        r1, g1, b1 = x, c, 0
    elseif h < 180 then
        r1, g1, b1 = 0, c, x
    elseif h < 240 then
        r1, g1, b1 = 0, x, c
    elseif h < 300 then
        r1, g1, b1 = x, 0, c
    else
        r1, g1, b1 = c, 0, x
    end
    return math.floor((r1 + m) * 255 + 0.5), math.floor((g1 + m) * 255 + 0.5), math.floor((b1 + m) * 255 + 0.5)
end

-- h in [0,360), s/v in [0,1] -> normalized uppercase "#RRGGBB".
function Colors.hsvToHex(h, s, v)
    local r, g, b = hsvToRgb(h, s, v)
    return string.format("#%02X%02X%02X", r, g, b)
end

-- "#RRGGBB" -> h (0..360), s (0..1), v (0..1), or nil if not a valid hex
-- color. Used only to seed the color picker's hue/saturation/value state
-- from a previously-saved custom hex when the dialog is (re)opened.
function Colors.hexToHsv(hex)
    local color = Blitbuffer.colorFromString(hex)
    if not color then
        return nil
    end
    local r, g, b = color:getR() / 255, color:getG() / 255, color:getB() / 255
    local maxc, minc = math.max(r, g, b), math.min(r, g, b)
    local v = maxc
    local delta = maxc - minc
    local s = (maxc == 0) and 0 or delta / maxc
    local h
    if delta == 0 then
        h = 0
    elseif maxc == r then
        h = 60 * (((g - b) / delta) % 6)
    elseif maxc == g then
        h = 60 * (((b - r) / delta) + 2)
    else
        h = 60 * (((r - g) / delta) + 4)
    end
    return h, s, v
end

Colors.register()

-- Drawing canvas pen palette (ui/drawing_canvas.lua) ---------------------
-- A separate, smaller palette from the marker's own Colors.PALETTE above:
-- a sketch's ink is a handful of ordinary, saturated pen colors (what a
-- real pen/marker looks like on paper), not the soft highlight-behind-text
-- pastels the marker palette is tuned for. These are painted straight into
-- the drawing's own blitbuffer as real pixels (Blitbuffer.colorFromString),
-- never registered as a highlight color name - a drawing is not an
-- annotation color, so there is no `Blitbuffer.HIGHLIGHT_COLORS` lookup to
-- feed.
Colors.PEN_CUSTOM_ID = "pen_custom"
Colors.PEN_CUSTOM_DEFAULT_HEX = "#8E44AD"

Colors.PEN_PALETTE = {
    { id = "pen_black", label = _("Black"), hex = "#000000" },
    { id = "pen_red", label = _("Red"), hex = "#D7263D" },
    { id = "pen_blue", label = _("Blue"), hex = "#1E6FD9" },
    { id = "pen_green", label = _("Green"), hex = "#1E8E5A" },
    { id = Colors.PEN_CUSTOM_ID, label = _("Custom color"), hex = nil, is_custom = true },
}

Colors.PEN_DEFAULT = "pen_black"

-- A copy of Colors.PEN_PALETTE with the "Custom color" entry's `hex` filled
-- in from the reader's saved pen choice (lib/settings.lua's
-- Settings:getDrawingCustomPenHex()) - mirrors Colors.resolvePalette() above,
-- kept as a separate function since the two palettes/custom slots are
-- independent of each other.
function Colors.resolvePenPalette(settings)
    local hex = (settings and settings:getDrawingCustomPenHex()) or Colors.PEN_CUSTOM_DEFAULT_HEX
    local out = {}
    for _, entry in ipairs(Colors.PEN_PALETTE) do
        if entry.is_custom then
            out[#out + 1] = { id = entry.id, label = entry.label, hex = hex, is_custom = true }
        else
            out[#out + 1] = entry
        end
    end
    return out
end

-- The actual ink color (a Blitbuffer color, not pre-inverted - the drawing
-- canvas paints literal pixels, see ui/drawing_canvas.lua's doc comment) for
-- a pen palette id, or black if `id` is unknown.
function Colors.penDrawColor(settings, id)
    for _, entry in ipairs(Colors.resolvePenPalette(settings)) do
        if entry.id == id then
            return Blitbuffer.colorFromString(entry.hex) or Blitbuffer.COLOR_BLACK
        end
    end
    return Blitbuffer.COLOR_BLACK
end

return Colors
