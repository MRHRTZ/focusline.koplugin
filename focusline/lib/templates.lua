--[[--
Catalogs for the two independent axes of the marker's look:

  STYLES      -- how the marked text itself is rendered: a box, a border, a
                 pinned band, a stock KOReader highlight look (underline/
                 strikethrough/invert), or one of the hand-drawn underlines
                 (dashed, dotted, double, wavy, and the ornament ones).
                 Exactly one style is active at a time. Not user-extensible
                 (these are drawing algorithms, not assets).
  EDGE IMAGES -- an optional decorative PNG/SVG icon composited just outside
                 the marked text's bounding box (flower/star/leaf/arrow/
                 user-imported). Independent of style: can be layered on top
                 of ANY style, or turned off entirely
                 (`Settings:isEdgeImageEnabled()`). User-extensible via
                 "Import PNG/SVG…", which only exists in the edge-image
                 picker - styles have no import flow.

Schema (style entry):
    { id = "box", label = _("Box"), kind = "box" }
    -- `kind` is either a stock KOReader drawer name ("underscore" |
    -- "strikeout" | "invert", rendered via KOReader's OWN drawing code so it
    -- looks and edits identically to a normal highlight) or one of
    -- focusline's own hand-drawn kinds ("box" | "border" | "pinned" |
    -- "underline_wavy" | "underline_double" | "underline_dashed" |
    -- "underline_dotted" | the ornament underlines). "Lighten" used to be
    -- offered too, but its translucent fill looked the same as "Box" on
    -- screen, so it was dropped in favor of the new "Pinned" look rather
    -- than keep two near-identical options (a style_id of "lighten" saved by
    -- an older version resolves to "Box", see STYLE_ALIASES below).

Schema (edge image entry):
    {
        id            = "edge_star",
        label         = _("Star"),
        edge_icon     = "icons/star.svg", -- path relative to the plugin root
        edge_position = "left"|"right"|"top"|"bottom",
        user_imported = true, -- only present on user-added entries
    }

`color` is deliberately part of neither catalog: color is a per-document (or
global default) user choice, orthogonal to both style and edge image, stored
separately in settings (`color_name`). `weight` (line/box/border thickness -
Thin/Medium/Bold, see WEIGHTS below) follows the same pattern: orthogonal to
style/edge image, stored separately (`weight_id`), and applies to every style
that draws a line - every hand-drawn one (box/border/pinned/underlines) plus
the two stock-drawer line styles, "Underline" and "Strikethrough" (lib/draw.lua
paints those itself whenever weight differs from Medium, since KOReader's own
drawer takes no thickness argument). Only "Invert" (no line at all) and edge
images ignore weight entirely.

Resolution (`Templates.resolve`/`Templates.resolveComposite`) composes a
chosen style id + an optional edge image id (nil when the edge-image overlay
is disabled) into what `lib/annotation_bridge.lua` and `lib/draw.lua`
respectively need - see those files' doc comments for the exact shapes.
--]]--

local _ = require("gettext")

local Templates = {}

-- The stock-drawer-backed styles are offered so the marker can look exactly
-- like a normal highlight if the user prefers that over focusline's own
-- hand-drawn looks; everything else here has no native KOReader drawer and
-- is hand-drawn in lib/draw.lua.
Templates.STYLES = {
    { id = "box", label = _("Box"), kind = "box" },
    { id = "border", label = _("Border"), kind = "border" },
    { id = "pinned", label = _("Pinned"), kind = "pinned" },
    { id = "underscore", label = _("Underline"), kind = "underscore" },
    { id = "underline_dashed", label = _("Underline (dashed)"), kind = "underline_dashed" },
    { id = "underline_dotted", label = _("Underline (dotted)"), kind = "underline_dotted" },
    { id = "underline_double", label = _("Underline (double)"), kind = "underline_double" },
    { id = "underline_wavy", label = _("Underline (wavy)"), kind = "underline_wavy" },
    -- Ornament underlines: a line with a small drawing at its ends or in its
    -- middle, like a page divider (drawings in ornaments/, see lib/draw.lua).
    { id = "underline_diamond", label = _("Underline (diamonds)"), kind = "underline_diamond" },
    { id = "underline_flourish", label = _("Underline (flourish)"), kind = "underline_flourish" },
    { id = "underline_leaves", label = _("Underline (leaves)"), kind = "underline_leaves" },
    { id = "underline_scroll", label = _("Underline (scroll)"), kind = "underline_scroll" },
    { id = "underline_flower", label = _("Underline (flower)"), kind = "underline_flower" },
    { id = "underline_bow", label = _("Underline (bow)"), kind = "underline_bow" },
    { id = "underline_quill", label = _("Underline (quill)"), kind = "underline_quill" },
    { id = "strikeout", label = _("Strikethrough"), kind = "strikeout" },
    { id = "invert", label = _("Invert"), kind = "invert" },
}

-- Ids of styles that no longer exist, and the style that takes their place
-- wherever one is still stored (a book's settings, the quick-style list).
local STYLE_ALIASES = {
    lighten = "box",
}

-- Weight (line/box/border thickness): a scale factor applied to every
-- hand-drawn style's own thickness constants (see lib/draw.lua). Orthogonal
-- to style/edge image (see this file's doc comment above) - a user choice
-- stored separately in settings (`weight_id`), with a per-document override
-- the same shape as style_id/edge_image_id.
Templates.WEIGHTS = {
    { id = "thin", label = _("Thin"), scale = 0.6 },
    { id = "medium", label = _("Medium"), scale = 1.0 },
    { id = "bold", label = _("Bold"), scale = 1.7 },
}
Templates.DEFAULT_WEIGHT_ID = "medium"

local WEIGHTS_BY_ID = {}
for _, w in ipairs(Templates.WEIGHTS) do
    WEIGHTS_BY_ID[w.id] = w
end

function Templates.getWeights()
    return Templates.WEIGHTS
end

function Templates.getWeightById(id)
    return WEIGHTS_BY_ID[id] or WEIGHTS_BY_ID[Templates.DEFAULT_WEIGHT_ID]
end

-- Sentinel returned by ui/template_picker.lua's EdgeImagePicker for its
-- always-first "None" row - picking it means "no edge image", the same
-- state as Settings:isEdgeImageEnabled() being false (for the live marker)
-- or a persistent highlight's own encoded edge id being nil. Every caller
-- that hands an edge-image pick to Focusline (main.lua's onEdgeImageChanged/
-- onPersistentEdgeImageChanged) checks for this id before treating the
-- picked value as a real edge image.
Templates.EDGE_NONE_ID = "__focusline_edge_none__"

Templates.EDGE_IMAGES_BUILTIN = {
    { id = "edge_flower", label = _("Flower"), edge_icon = "icons/flower.svg", edge_position = "left" },
    { id = "edge_star", label = _("Star"), edge_icon = "icons/star.svg", edge_position = "left" },
    { id = "edge_leaf", label = _("Leaf"), edge_icon = "icons/leaf.svg", edge_position = "left" },
    { id = "edge_arrow", label = _("Arrow"), edge_icon = "icons/arrow.svg", edge_position = "right" },
    { id = "edge_cat_blue", label = _("Cat (blue)"), edge_icon = "icons/cat_blue.png", edge_position = "left" },
    { id = "edge_cat_black", label = _("Cat (black)"), edge_icon = "icons/cat_black.png", edge_position = "left" },
    { id = "edge_cat_head", label = _("Cat head"), edge_icon = "icons/cat_head.png", edge_position = "left" },
    { id = "edge_star_outline", label = _("Star (sketch)"), edge_icon = "icons/star_outline.png", edge_position = "left" },
    { id = "edge_star_filled", label = _("Star (filled)"), edge_icon = "icons/star_filled.png", edge_position = "left" },
    { id = "edge_fish_outline", label = _("Fish (sketch)"), edge_icon = "icons/fish_outline.png", edge_position = "left" },
    { id = "edge_fish_gold", label = _("Fish (gold)"), edge_icon = "icons/fish_gold.png", edge_position = "left" },
    { id = "edge_onigiri", label = _("Onigiri"), edge_icon = "icons/onigiri.png", edge_position = "left" },
    { id = "edge_leaf_autumn", label = _("Leaf (autumn)"), edge_icon = "icons/leaf_autumn.png", edge_position = "left" },
    { id = "edge_chick", label = _("Chick"), edge_icon = "icons/chick.png", edge_position = "left" },
}

-- Where the edge image goes: on which side of the marked text, and beside
-- which of its lines (`line`: "all" | "first" | "last"). A user choice like
-- weight, stored separately (`edge_position_id`). Until the reader makes that
-- choice, each edge image keeps its own `edge_position` from the catalog.
-- Ids end up inside template ids (see Templates.resolve), so they must not
-- contain "+", "@" or "~".
Templates.EDGE_POSITIONS = {
    { id = "both_all", label = _("Every line, both sides"),
        places = { { side = "left", line = "all" }, { side = "right", line = "all" } } },
    { id = "left_all", label = _("Every line, left side"),
        places = { { side = "left", line = "all" } } },
    { id = "right_all", label = _("Every line, right side"),
        places = { { side = "right", line = "all" } } },
    { id = "left_start", label = _("First line only, left side"),
        places = { { side = "left", line = "first" } } },
    { id = "left_start_right_end", label = _("First line left, last line right"),
        places = { { side = "left", line = "first" }, { side = "right", line = "last" } } },
    { id = "left_end", label = _("Last line only, left side"),
        places = { { side = "left", line = "last" } } },
    { id = "right_start", label = _("First line only, right side"),
        places = { { side = "right", line = "first" } } },
    { id = "right_end", label = _("Last line only, right side"),
        places = { { side = "right", line = "last" } } },
}

local EDGE_POSITIONS_BY_ID = {}
for _, p in ipairs(Templates.EDGE_POSITIONS) do
    EDGE_POSITIONS_BY_ID[p.id] = p
end

-- The EDGE_POSITIONS entry in effect for `edge` (may be nil): the reader's
-- choice, or else the image's own side on every line. Returns nil only for a
-- "top"/"bottom" image with no choice made.
function Templates.getEdgePosition(edge, position_id)
    return EDGE_POSITIONS_BY_ID[position_id]
        or EDGE_POSITIONS_BY_ID[(edge and edge.edge_position or "left") .. "_all"]
end

local STYLES_BY_ID = {}
for _, t in ipairs(Templates.STYLES) do
    STYLES_BY_ID[t.id] = t
end

local EDGE_BUILTIN_BY_ID = {}
for _, t in ipairs(Templates.EDGE_IMAGES_BUILTIN) do
    EDGE_BUILTIN_BY_ID[t.id] = t
end

-- Styles -----------------------------------------------------------------
-- Not user-extensible, so no Settings dependency needed for these two.

function Templates.getStyles()
    return Templates.STYLES
end

function Templates.getStyleById(id)
    return STYLES_BY_ID[id] or STYLES_BY_ID[STYLE_ALIASES[id]]
end

-- Edge images --------------------------------------------------------------

-- Returns the full list of edge images (built-ins + user-imported, in that
-- order) for a given Settings instance.
function Templates.getEdgeImages(settings)
    local list = {}
    for _, t in ipairs(Templates.EDGE_IMAGES_BUILTIN) do
        table.insert(list, t)
    end
    for _, t in ipairs(settings:getUserEdgeImages()) do
        table.insert(list, t)
    end
    return list
end

function Templates.getEdgeImageById(settings, id)
    if not id then
        return nil
    end
    if EDGE_BUILTIN_BY_ID[id] then
        return EDGE_BUILTIN_BY_ID[id]
    end
    for _, t in ipairs(settings:getUserEdgeImages()) do
        if t.id == id then
            return t
        end
    end
    return nil
end

-- Register a new user-imported edge image (icon already copied into
-- icons/user_imports/ by the caller). Returns the new entry table.
function Templates.addUserEdgeImage(settings, label, icon_relpath, edge_position)
    local list = settings:getUserEdgeImages()
    local id = "user_" .. tostring(os.time()) .. "_" .. tostring(#list + 1)
    local t = {
        id = id,
        label = label,
        edge_icon = icon_relpath,
        edge_position = edge_position or "left",
        user_imported = true,
    }
    table.insert(list, t)
    settings:setUserEdgeImages(list)
    return t
end

function Templates.removeUserEdgeImage(settings, id)
    local list = settings:getUserEdgeImages()
    for i, t in ipairs(list) do
        if t.id == id then
            table.remove(list, i)
            settings:setUserEdgeImages(list)
            return true
        end
    end
    return false
end

function Templates.renameUserEdgeImage(settings, id, new_label)
    local list = settings:getUserEdgeImages()
    for _, t in ipairs(list) do
        if t.id == id then
            t.label = new_label
            settings:setUserEdgeImages(list)
            return true
        end
    end
    return false
end

-- Composition --------------------------------------------------------------

-- Build the `{id, drawer, color}` tuple lib/annotation_bridge.lua expects,
-- from a style id + an optional edge image id (nil/false = no edge image
-- overlay, matching `Settings:isEdgeImageEnabled()` being off) + color name.
--
-- Style kinds KOReader itself already knows how to draw (readerview.lua's
-- drawHighlightRect); every other kind is one of focusline's own hand-drawn
-- looks and must go through the "focusline" drawer instead (see
-- lib/draw.lua).
local STOCK_KINDS = { underscore = true, strikeout = true, invert = true }

-- Of the stock kinds, "invert" has no line to thicken (it just flips the
-- text's colors), so weight never applies to it. "underscore"/"strikeout"
-- DO draw a line, and the reader expects weight to affect it like every
-- other line style - but KOReader's own drawer for them takes no thickness
-- argument, so lib/draw.lua hand-draws a weight-scaled replacement whenever
-- weight differs from Medium (see WEIGHT_IGNORES_KIND below and
-- lib/draw.lua's paintUnderlineStock/paintStrikeoutStock).
local WEIGHT_IGNORES_KIND = { invert = true }

-- `drawer` is "focusline" (focusline's own paint routine, see lib/draw.lua)
-- whenever any custom compositing is needed - i.e. whenever an edge image is
-- layered on, the style itself has no stock KOReader equivalent, or weight
-- is not Medium on a stock kind that a line (underscore/strikeout). A plain
-- stock style with no edge image AND weight left at Medium keeps using
-- KOReader's own drawer string, so it renders/edits identically to a normal
-- highlight (e.g. its color swatch in the stock highlight-edit dialog) -
-- the common case is untouched by weight existing at all.
--
-- `weight_id` (Templates.WEIGHTS) is left out of the resolved `id` whenever
-- it is Medium (the default) or the style ignores weight entirely
-- ("invert"), so changing it alone never looks like a different look to
-- restyleMarker()/restylePersistentHighlight()'s "did anything change"
-- check.
--
-- `edge_position_id` (Templates.EDGE_POSITIONS) is part of the `id` only when
-- there is an edge image and the reader has chosen a position.
function Templates.resolve(settings, style_id, edge_image_id, color_name, weight_id, edge_position_id)
    local style = Templates.getStyleById(style_id) or STYLES_BY_ID.box
    local edge = Templates.getEdgeImageById(settings, edge_image_id)
    local weight = Templates.getWeightById(weight_id)
    local weight_applies = not WEIGHT_IGNORES_KIND[style.kind]
    local weight_nondefault = weight_applies and weight.id ~= Templates.DEFAULT_WEIGHT_ID
    local drawer
    if edge or not STOCK_KINDS[style.kind] or weight_nondefault then
        drawer = "focusline"
    else
        drawer = style.kind -- "underscore" | "strikeout" | "invert"
    end
    local id = style.id .. (edge and ("+" .. edge.id) or "")
    if edge and EDGE_POSITIONS_BY_ID[edge_position_id] then
        id = id .. "@" .. edge_position_id
    end
    if weight_nondefault then
        id = id .. "~" .. weight.id
    end
    return {
        id = id,
        drawer = drawer,
        color = color_name,
        weight_id = weight_applies and weight.id or nil,
        weight_scale = weight_applies and weight.scale or nil,
    }
end

-- Build the composite catalog view lib/draw.lua's live drawHighlightRect
-- patch needs to paint the CURRENT marker: the style's kind plus the edge
-- image's icon and the places it goes, if any, plus the weight scale factor hand-drawn
-- style painters apply to their own thickness constants.
function Templates.resolveComposite(settings, style_id, edge_image_id, weight_id, edge_position_id)
    local style = Templates.getStyleById(style_id) or STYLES_BY_ID.box
    local edge = Templates.getEdgeImageById(settings, edge_image_id)
    local weight = Templates.getWeightById(weight_id)
    local edge_places
    if edge then
        local position = Templates.getEdgePosition(edge, edge_position_id)
        edge_places = position and position.places or { { side = edge.edge_position, line = "all" } }
    end
    return {
        style_kind = style.kind,
        edge_icon = edge and edge.edge_icon or nil,
        edge_places = edge_places,
        weight_scale = weight.scale,
    }
end

-- Persistent highlights (lib/annotation_bridge.lua's createPersistentHighlight/
-- restylePersistentHighlight) need a look that stays exactly as styled even
-- as the reader keeps changing the LIVE marker's style/edge-image/color
-- settings afterwards - unlike the marker, a persistent highlight has no
-- "current settings" of its own to continuously re-resolve from.
--
-- The marker's composite look all funnels through one shared drawer name,
-- "focusline" (see resolve() below), which lib/draw.lua's patched
-- drawHighlightRect resolves by asking the live plugin instance "what does
-- the marker look like right now" (`getCurrentTemplate()`) - there is no
-- item argument to tell two "focusline"-drawn items apart. A persistent
-- highlight therefore can't just reuse plain "focusline": its frozen look
-- has to ride along in the drawer string itself, so lib/draw.lua can
-- recover it with no per-item settings to consult. `encodeDrawer`/
-- `decodePersistentTemplateId` are that encoding, used ONLY for persistent
-- highlights - the live marker keeps using plain "focusline".
--
-- A template whose `.drawer` is a stock kind ("underscore"/"strikeout"/
-- "invert", i.e. no edge image and no hand-drawn style) needs no encoding at
-- all: it already renders via KOReader's own drawer of that name, which (like
-- every other per-item field) is read from `item.drawer` directly - no
-- "which item" ambiguity to begin with.
Templates.PERSISTENT_PREFIX = "focusline_persist:"

function Templates.encodeDrawer(template)
    if template.drawer == "focusline" then
        return Templates.PERSISTENT_PREFIX .. template.id
    end
    return template.drawer
end

-- Returns the template id encoded by encodeDrawer(), or nil if `drawer` is
-- not one of ours (a stock drawer name, or the live marker's plain
-- "focusline").
function Templates.decodePersistentTemplateId(drawer)
    if type(drawer) ~= "string" then
        return nil
    end
    return drawer:match("^" .. Templates.PERSISTENT_PREFIX:gsub("%p", "%%%1") .. "(.+)$")
end

-- Like resolveComposite(), but starting from a saved `id` (a template's own
-- `.id` field, e.g. a persistent highlight's `item.focusline_template_id`)
-- instead of a separately-tracked style_id/edge_image_id pair - for an item
-- whose look is NOT (unlike the live marker's) continuously re-derived from
-- settings, see lib/draw.lua's per-item template lookup for persistent
-- highlights.
function Templates.resolveCompositeFromId(settings, id)
    local style_id, edge_id, weight_id, edge_position_id = Templates.decomposeId(id)
    return Templates.resolveComposite(settings, style_id, edge_id, weight_id, edge_position_id)
end

-- The inverse of Templates.resolve()'s `id` field (`style.id`, optionally
-- followed by `"+" .. edge.id`, itself optionally followed by
-- `"@" .. edge_position_id`, optionally followed by `"~" .. weight.id`):
-- splits it back into the style id, the edge image id (nil if there was
-- none), and the weight id (nil if the style's weight was Medium, the
-- default - see resolve()'s `weight_applies`/DEFAULT_WEIGHT_ID check). Used
-- to re-open the Style/Edge Image/Weight pickers already pointed at a saved
-- item's current look - e.g. a persistent highlight's
-- `item.focusline_template_id`, which (unlike the live marker) has no
-- settings-derived style_id/edge_image_id/weight_id of its own to read back.
--
-- The 4th return value is the edge position id, nil if none was chosen when
-- the id was saved (the image's own default side then applies).
--
-- Ids saved before weight existed never contain a "~" segment, so they
-- decode with weight_id = nil (resolveComposite/getWeightById then falls
-- back to Medium) - fully backward compatible.
function Templates.decomposeId(id)
    if not id then
        return nil, nil, nil, nil
    end
    local rest, weight_id = id:match("^(.-)~(.+)$")
    rest = rest or id
    local style_id, edge_id = rest:match("^(.-)%+(.+)$")
    if style_id then
        local bare_edge_id, edge_position_id = edge_id:match("^(.-)@(.+)$")
        return style_id, bare_edge_id or edge_id, weight_id, edge_position_id
    end
    return rest, nil, weight_id, nil
end

return Templates
