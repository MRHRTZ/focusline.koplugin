--[[--
Global + per-document settings wrapper for focusline.

Global settings (template list, default granularity, auto-advance ms, etc.)
live in their own LuaSettings file under the KOReader settings dir
(`focusline_settings.lua`).

Per-document overrides (enabled state, granularity override, template
override, resume/auto-advance toggles) are stored inside the book's own
sidecar settings (`ui.doc_settings`) under the `"focusline"` key, so they are
saved/restored automatically with the rest of the document's settings and
need no bespoke persistence code.
--]]--

local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")

local Colors = require("focusline/lib/colors")

local GLOBAL_SETTINGS_FILE = DataStorage:getSettingsDir() .. "/focusline_settings.lua"

-- Stamped into the settings file; lets a later build tell which defaults a
-- file was first written with.
--   1: 0.1.0
--   2: the style catalog grew (Border, Pinned, more underlines) and lost
--      "Lighten"
local SETTINGS_VERSION = 2

-- The quick-style list as 0.1.0 wrote it into every settings file.
local CYCLE_STYLE_IDS_V1 = { "box", "lighten", "underscore", "strikeout", "invert", "underline_wavy" }

local function sameList(a, b)
    if type(a) ~= "table" or type(b) ~= "table" or #a ~= #b then
        return false
    end
    for i = 1, #a do
        if a[i] ~= b[i] then
            return false
        end
    end
    return true
end

local GLOBAL_DEFAULTS = {
    granularity = "sentence", -- "word" | "sentence" | "clause" (sentence, but also stops at a comma)
    style_id = "box",
    weight_id = "medium", -- lib/templates.lua's Templates.WEIGHTS: "thin" | "medium" | "bold"
    edge_image_enabled = false,
    edge_image_id = "edge_star",
    edge_position_id = nil, -- nil = each edge image's own side, on every line (see lib/templates.lua's EDGE_POSITIONS)
    color_name = Colors.DEFAULT, -- a lib/colors.lua palette id, or a stock KOReader color name
    resume_enabled = true, -- "Jump to marker when reopening this book"
    persistent_marker = true, -- keep the marker exactly where it is during manual page turns
    auto_advance_enabled = false,
    auto_advance_mode = "manual", -- "manual" (fixed interval) | "auto" (by the marked text's word count)
    auto_advance_ms = 4000, -- "manual" mode: time on each step
    auto_advance_wpm = 200, -- "auto" mode: reading speed, words per minute
    hijack_page_turn_keys = true, -- "Use page-turn buttons to move the marker"
    cycle_style_ids = { "box", "border", "pinned", "underscore", "strikeout", "invert", "underline_wavy" },
    notification = true,
    edge_images = nil, -- user-imported edge images get appended here (see lib/templates.lua)
    custom_color_hex = nil, -- nil = the reader never picked a custom color yet (see lib/colors.lua's Colors.CUSTOM_DEFAULT_HEX)
    drawing_pen_color_id = "pen_black", -- last-used pen color in the drawing canvas (lib/colors.lua's Colors.PEN_PALETTE), global, not per-document
    drawing_pen_size_id = "medium", -- last-used pen size in the drawing canvas (ui/drawing_canvas.lua's PEN_SIZES: "thin" | "medium" | "bold")
    drawing_custom_pen_hex = nil, -- nil = the reader never picked a custom pen color yet
}

local DOC_DEFAULTS = {
    enabled = false,
    granularity = nil, -- nil = use global default
    style_id = nil, -- nil = use global default
    weight_id = nil, -- nil = use global default
    edge_image_id = nil, -- nil = use global default
    edge_image_enabled = nil, -- nil = use global default
    edge_position_id = nil, -- nil = use global default
    resume_enabled = nil, -- nil = use global default
    persistent_marker = nil, -- nil = use global default
    auto_advance_enabled = nil, -- nil = use global default
}

local Settings = {}
Settings.__index = Settings

function Settings:new(o)
    o = o or {}
    setmetatable(o, self)
    o.ui = o.ui
    o.global = LuaSettings:open(GLOBAL_SETTINGS_FILE)
    -- Builds before 0.1.0 wrote every default into the settings file on first
    -- run, with these two switched off. A `false` stored by such a build is
    -- that old default, not a choice the reader made, so it is brought up to
    -- the current default once. From then on the stored value is whatever
    -- the reader set in the menu.
    local version = o.global:readSetting("settings_version")
    if version == nil then
        o.global:saveSetting("resume_enabled", GLOBAL_DEFAULTS.resume_enabled)
        o.global:saveSetting("hijack_page_turn_keys", GLOBAL_DEFAULTS.hijack_page_turn_keys)
    end
    -- The quick-style list is written into the file too. If it is still the
    -- one 0.1.0 wrote, the reader never changed it: give them the current
    -- default, which has the new styles in it. A list they edited is kept.
    if (version or 0) < 2 and sameList(o.global:readSetting("cycle_style_ids"), CYCLE_STYLE_IDS_V1) then
        o.global:saveSetting("cycle_style_ids", GLOBAL_DEFAULTS.cycle_style_ids)
    end
    if version ~= SETTINGS_VERSION then
        o.global:saveSetting("settings_version", SETTINGS_VERSION)
    end
    for k, v in pairs(GLOBAL_DEFAULTS) do
        if o.global:readSetting(k) == nil then
            o.global:saveSetting(k, v)
        end
    end
    o.global:flush()
    -- The custom color's hex has to be in Blitbuffer.HIGHLIGHT_COLORS before
    -- anything tries to resolve "fl_custom" (a saved marker/highlight using
    -- it, or the swatch grid) - lib/colors.lua's module-load-time
    -- Colors.register() runs before any saved hex exists to read, so a
    -- previously-picked custom color is (re-)registered here on every open.
    local custom_hex = o.global:readSetting("custom_color_hex")
    if custom_hex then
        Colors.registerCustom(custom_hex)
    end
    return o
end

-- Global settings -----------------------------------------------------

function Settings:getGlobal(key)
    return self.global:readSetting(key)
end

function Settings:setGlobal(key, value)
    self.global:saveSetting(key, value)
    self.global:flush()
end

-- Per-document settings -------------------------------------------------

function Settings:_docTable()
    local doc_settings = self.ui.doc_settings
    local data = doc_settings:readSetting("focusline")
    if not data then
        data = {}
        doc_settings:saveSetting("focusline", data)
    end
    return data
end

function Settings:getDoc(key)
    local data = self:_docTable()
    local value = data[key]
    if value == nil then
        return DOC_DEFAULTS[key]
    end
    return value
end

function Settings:setDoc(key, value)
    local data = self:_docTable()
    data[key] = value
    -- doc_settings table is already the live reference; no explicit save call
    -- needed, it flushes along with the rest of the document's settings. We
    -- still nudge an explicit save on important/rare changes (handled by
    -- callers via self.ui.doc_settings:flush() where it matters, e.g. toggle).
end

-- Effective value: per-doc override, falling back to global default.

function Settings:isEnabled()
    return self:getDoc("enabled") == true
end

function Settings:setEnabled(value)
    self:setDoc("enabled", value and true or false)
end

function Settings:getGranularity()
    return self:getDoc("granularity") or self:getGlobal("granularity")
end

function Settings:setGranularity(value, doc_only)
    if doc_only then
        self:setDoc("granularity", value)
    else
        self:setGlobal("granularity", value)
    end
end

function Settings:getColorName()
    return self:getGlobal("color_name") or GLOBAL_DEFAULTS.color_name
end

function Settings:setColorName(value)
    self:setGlobal("color_name", value)
end

-- "Custom color" (lib/colors.lua's Colors.CUSTOM_ID): a hex code the reader
-- typed in, global like every other palette color. Returns nil if the
-- reader never set one yet (the swatch then falls back to
-- Colors.CUSTOM_DEFAULT_HEX purely as a placeholder look, not a real value
-- to pick).
function Settings:getCustomColorHex()
    return self:getGlobal("custom_color_hex")
end

function Settings:setCustomColorHex(hex)
    self:setGlobal("custom_color_hex", hex)
    Colors.registerCustom(hex)
end

-- Drawing canvas pen (ui/drawing_canvas.lua) -----------------------------
-- Global only (not per-document): the reader's last-used pen color/size
-- should follow them from book to book, the same way the marker's own
-- color/style defaults do.

function Settings:getDrawingPenColorId()
    return self:getGlobal("drawing_pen_color_id") or GLOBAL_DEFAULTS.drawing_pen_color_id
end

function Settings:setDrawingPenColorId(value)
    self:setGlobal("drawing_pen_color_id", value)
end

function Settings:getDrawingPenSizeId()
    return self:getGlobal("drawing_pen_size_id") or GLOBAL_DEFAULTS.drawing_pen_size_id
end

function Settings:setDrawingPenSizeId(value)
    self:setGlobal("drawing_pen_size_id", value)
end

-- A hex code the reader typed in for the pen's "Custom color" swatch,
-- mirroring Colors.CUSTOM_ID's handling above but kept separate: the pen's
-- custom color and the marker's custom color are independent choices. Unlike
-- the marker's custom color, this never needs registering into
-- `Blitbuffer.HIGHLIGHT_COLORS` - the pen paints raw pixels into the
-- drawing's own blitbuffer, never a named highlight color.
function Settings:getDrawingCustomPenHex()
    return self:getGlobal("drawing_custom_pen_hex")
end

function Settings:setDrawingCustomPenHex(hex)
    self:setGlobal("drawing_custom_pen_hex", hex)
end

function Settings:getStyleId()
    return self:getDoc("style_id") or self:getGlobal("style_id")
end

function Settings:setStyleId(value, doc_only)
    if doc_only then
        self:setDoc("style_id", value)
    else
        self:setGlobal("style_id", value)
    end
end

function Settings:getLineWeightId()
    return self:getDoc("weight_id") or self:getGlobal("weight_id")
end

function Settings:setLineWeightId(value, doc_only)
    if doc_only then
        self:setDoc("weight_id", value)
    else
        self:setGlobal("weight_id", value)
    end
end

function Settings:isEdgeImageEnabled()
    local doc_value = self:getDoc("edge_image_enabled")
    if doc_value ~= nil then
        return doc_value
    end
    return self:getGlobal("edge_image_enabled") == true
end

function Settings:setEdgeImageEnabled(value, doc_only)
    if doc_only then
        self:setDoc("edge_image_enabled", value and true or false)
    else
        self:setGlobal("edge_image_enabled", value and true or false)
    end
end

-- An imported image can be deleted while this or any other book still has it
-- chosen; such a choice is skipped, as if it had never been made.
function Settings:getEdgeImageId()
    local function existing(id)
        if not id or not id:match("^user_") then
            return id
        end
        for _, t in ipairs(self:getUserEdgeImages()) do
            if t.id == id then
                return id
            end
        end
    end
    return existing(self:getDoc("edge_image_id"))
        or existing(self:getGlobal("edge_image_id"))
        or GLOBAL_DEFAULTS.edge_image_id
end

function Settings:setEdgeImageId(value, doc_only)
    if doc_only then
        self:setDoc("edge_image_id", value)
    else
        self:setGlobal("edge_image_id", value)
    end
end

-- nil when the reader never chose a position (see Templates.getEdgePosition).
function Settings:getEdgePositionId()
    return self:getDoc("edge_position_id") or self:getGlobal("edge_position_id")
end

function Settings:setEdgePositionId(value, doc_only)
    if doc_only then
        self:setDoc("edge_position_id", value)
    else
        self:setGlobal("edge_position_id", value)
    end
end

function Settings:isResumeEnabled()
    local doc_value = self:getDoc("resume_enabled")
    if doc_value ~= nil then
        return doc_value
    end
    return self:getGlobal("resume_enabled") == true
end

function Settings:setResumeEnabled(value)
    self:setGlobal("resume_enabled", value and true or false)
end

function Settings:isAutoAdvanceEnabled()
    local doc_value = self:getDoc("auto_advance_enabled")
    if doc_value ~= nil then
        return doc_value
    end
    return self:getGlobal("auto_advance_enabled") == true
end

function Settings:setAutoAdvanceEnabled(value)
    self:setDoc("auto_advance_enabled", value and true or false)
end

-- "manual": the marker stays the same fixed time (getAutoAdvanceMs()) on
-- every step.
-- "auto": the time is worked out from the marked text itself - its word
-- count at the reading speed getAutoAdvanceWpm() - so a long sentence is
-- given longer than a short one. See lib/autoadvance.lua.
function Settings:getAutoAdvanceMode()
    local mode = self:getGlobal("auto_advance_mode")
    if mode == "auto" or mode == "manual" then
        return mode
    end
    return GLOBAL_DEFAULTS.auto_advance_mode
end

function Settings:setAutoAdvanceMode(value)
    self:setGlobal("auto_advance_mode", value)
end

function Settings:getAutoAdvanceMs()
    return self:getGlobal("auto_advance_ms") or GLOBAL_DEFAULTS.auto_advance_ms
end

function Settings:setAutoAdvanceMs(value)
    self:setGlobal("auto_advance_ms", value)
end

function Settings:getAutoAdvanceWpm()
    return self:getGlobal("auto_advance_wpm") or GLOBAL_DEFAULTS.auto_advance_wpm
end

function Settings:setAutoAdvanceWpm(value)
    self:setGlobal("auto_advance_wpm", value)
end

-- "Persistent marker": when on (the default), turning pages yourself leaves
-- the marker on the page and sentence it is on, instead of it following you
-- to the top of every page you turn to - see main.lua's _onNavigated().
function Settings:isPersistentMarkerEnabled()
    local doc_value = self:getDoc("persistent_marker")
    if doc_value ~= nil then
        return doc_value
    end
    return self:getGlobal("persistent_marker") ~= false
end

function Settings:setPersistentMarkerEnabled(value)
    self:setGlobal("persistent_marker", value and true or false)
end

-- The stored list may name a style that has since been merged into another
-- one (see Templates.getStyleById), so every id is passed through the
-- catalog: renamed ids are brought up to date, unknown and repeated ones
-- dropped.
function Settings:getCycleStyleIds()
    local Templates = require("focusline/lib/templates")
    local ids, seen = {}, {}
    for _, id in ipairs(self:getGlobal("cycle_style_ids") or GLOBAL_DEFAULTS.cycle_style_ids) do
        local style = Templates.getStyleById(id)
        if style and not seen[style.id] then
            seen[style.id] = true
            table.insert(ids, style.id)
        end
    end
    return ids
end

function Settings:setCycleStyleIds(ids)
    self:setGlobal("cycle_style_ids", ids)
end

function Settings:isNotificationEnabled()
    return self:getGlobal("notification") ~= false
end

function Settings:toggleNotification()
    self:setGlobal("notification", not self:isNotificationEnabled())
end

-- User-imported edge images (persisted globally, shared across books) ---

function Settings:getUserEdgeImages()
    return self.global:readSetting("edge_images") or {}
end

function Settings:setUserEdgeImages(list)
    self:setGlobal("edge_images", list)
end

return Settings
