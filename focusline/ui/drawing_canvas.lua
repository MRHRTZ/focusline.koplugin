--[[--
The freehand canvas for a highlight's drawing note: a white sheet to sketch
on with a finger, a stylus or the mouse, plus a small toolbar for the pen's
color, its size, and an eraser (the same pointer tracking, just stamping
white instead of ink).

    +------------------------------------------+
    | Drawing note                 [Swap Text] |
    | [●  Color]   [●  Size]   [   Eraser]     |
    | +--------------------------------------+ |
    | |                                      | |
    | |               (sheet)                | |
    | |                                      | |
    | +--------------------------------------+ |
    |------------------------------------------|
    |       Undo          |       Redo         |
    |------------------------------------------|
    |       Clear         |       Done         |
    +------------------------------------------+

Pure UI: it knows nothing about highlights or files. It is handed the
drawing to start from and reports what it ended up with, exactly once,
whichever way it is closed (Done, Swap Text, Back, a tap outside):

    DrawingCanvas.show{
        settings = fl.settings, -- for the pen's last-used color/size
                      -- (lib/settings.lua), which follow the reader from
                      -- book to book the same way the marker's own
                      -- color/style defaults do
        image = bb,   -- drawing to continue (a blitbuffer, freed here), or nil
        on_save = function(bb, state) end,
                      -- called once, just before the canvas closes. `bb` is
                      -- the sheet and only valid during the call. `state` is
                      -- "unchanged" (nothing was drawn or cleared), "drawn",
                      -- or "empty" (cleared and left blank).
        on_swap = function() end, -- called after closing through "Swap Text"
    }

What is saved is always whatever was painted - the pen's chosen color, not
always black - on a white sheet; in night mode the sheet is shown inverted
like the rest of the UI. The eraser paints plain white, so it only ever
reveals the sheet's own background, never a color underneath (there is only
ever one layer).
--]]--

local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local ButtonDialog = require("ui/widget/buttondialog")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local ImageWidget = require("ui/widget/imagewidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Widget = require("ui/widget/widget")
local Screen = Device.screen
local _ = require("gettext")

local Colors = require("focusline/lib/colors")
local Popup = require("focusline/ui/popup_common")
local PenColorPicker = require("focusline/ui/pen_color_picker")
local PenSizePicker = require("focusline/ui/pen_size_picker")

local DrawingCanvas = {}

-- Pen size catalog: fixed, like the marker's own Templates.WEIGHTS - three
-- choices, not a free slider, consistent with this plugin's general bias
-- toward a few polished choices over a big continuous control. "medium" is
-- the exact radius the canvas always used before this control existed, so a
-- reader who never touches this gets the same stroke as always.
local PEN_SIZES = {
    { id = "thin", label = _("Thin"), radius = math.max(1, Screen:scaleBySize(1)) },
    { id = "medium", label = _("Medium"), radius = math.max(2, Screen:scaleBySize(2)) },
    { id = "bold", label = _("Bold"), radius = math.max(4, Screen:scaleBySize(4)) },
}
DrawingCanvas.PEN_SIZES = PEN_SIZES

local function sizeById(id)
    for _, size in ipairs(PEN_SIZES) do
        if size.id == id then
            return size
        end
    end
    return PEN_SIZES[2] -- "medium"
end

-- The eraser is not a separate size control: it reuses the pen's own
-- Thin/Medium/Bold choice, scaled up (an eraser needs more area than the
-- stroke it is meant to remove), with a floor so even "Thin" erases
-- something usable.
local ERASER_SCALE = 3
local ERASER_MIN_RADIUS = math.max(6, Screen:scaleBySize(10))
local function eraserRadius(pen_radius)
    return math.max(ERASER_MIN_RADIUS, pen_radius * ERASER_SCALE)
end

local SHEET_MAX_HEIGHT_FACTOR = 0.55 -- of the screen height

-- Undo/redo history depth: deliberately modest, not an art app's deep
-- history. Each entry is a full copy of the sheet (RGB32, so width * height
-- * 4 bytes); keeping this low bounds the memory cost on the
-- memory-constrained e-readers this plugin targets, since both stacks can
-- be full at once (an undo-heavy session followed by redoing none of it).
local HISTORY_MAX = 6

-- The sheet: shows `bb` and draws into it. A stroke starts with a touch on
-- the sheet and is then followed wherever the pointer goes, so every gesture
-- is listened for screen-wide and ignored unless a stroke is in progress.
-- Consuming them is also what keeps the dialog (a MovableContainer) from
-- being dragged around by a stroke.
--
-- Undo/redo: one history entry is pushed per *stroke* (not per stamp along
-- it), and one more when Clear is used, so "Undo" always means "undo the
-- last thing I drew or the last Clear", not "undo one dot". Entries are
-- `{ bb, has_ink }` snapshots of the sheet from just before the action;
-- `has_ink` rides along so restoring a snapshot also restores whether the
-- sheet counted as blank at that point (see DrawingCanvas.show's `save()`).
local Sheet = InputContainer:extend{
    bb = nil,
    show_parent = nil,
    on_ink = nil, -- called whenever the sheet's content changed (stroke, clear, undo, redo)
    on_history_change = nil, -- called only when undo/redo availability may have flipped
    pen_color = nil, -- Blitbuffer color; set by DrawingCanvas.show before use
    pen_radius = nil, -- number; set by DrawingCanvas.show before use
    mode = "pen", -- "pen" | "eraser"
    has_ink = false, -- set by DrawingCanvas.show to whether it opened with a drawing;
                      -- Sheet itself keeps this current from then on (the single
                      -- source of truth - DrawingCanvas.show reads it at save time
                      -- instead of tracking its own copy, so undo/redo restoring an
                      -- earlier has_ink value is automatically reflected)
    undo_stack = nil, -- set in init(): array of { bb, has_ink }, oldest first
    redo_stack = nil, -- set in init(): same shape
}

function Sheet:init()
    self.undo_stack = {}
    self.redo_stack = {}
    self.dimen = Geom:new{ x = 0, y = 0, w = self.bb:getWidth(), h = self.bb:getHeight() }
    self[1] = ImageWidget:new{
        image = self.bb,
        image_disposable = false, -- freed in onCloseWidget, not by the widget
        original_in_nightmode = false,
    }
    local screen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    local function on(ges, event)
        return { GestureRange:new{ ges = ges, range = screen }, event = event }
    end
    self.ges_events = {
        PenDown = on("touch"),
        PenTap = on("tap"),
        PenHold = on("hold"),
        PenMove = on("pan"),
        PenHoldMove = on("hold_pan", "PenMove"),
        PenUp = on("pan_release"),
        PenHoldUp = on("hold_release", "PenUp"),
        -- A quick stroke ends as a swipe (or, with turns in it, a multiswipe)
        -- instead of a pan_release.
        PenSwipe = on("swipe"),
        PenMultiswipe = on("multiswipe", "PenSwipe"),
    }
end

function Sheet:setPenColor(color)
    self.pen_color = color
end

function Sheet:setPenRadius(radius)
    self.pen_radius = radius
end

function Sheet:setMode(mode)
    self.mode = mode
end

-- Push the sheet's *current* content onto the undo stack, before an action
-- (a stroke, a Clear) is about to change it. Starting a new branch of
-- history always discards any Redo (same convention as a text editor: once
-- you draw something new, the old "future" you undid away is gone).
function Sheet:_pushHistory()
    table.insert(self.undo_stack, { bb = self.bb:copy(), has_ink = self.has_ink })
    if #self.undo_stack > HISTORY_MAX then
        local oldest = table.remove(self.undo_stack, 1)
        oldest.bb:free()
    end
    for _, entry in ipairs(self.redo_stack) do
        entry.bb:free()
    end
    self.redo_stack = {}
    if self.on_history_change then
        self.on_history_change()
    end
end

function Sheet:canUndo()
    return #self.undo_stack > 0
end

function Sheet:canRedo()
    return #self.redo_stack > 0
end

-- Swap the sheet's live content with the top of `from_stack`, pushing what
-- was there onto `to_stack` - shared by undo() and redo(), which are each
-- other's mirror image.
function Sheet:_restore(from_stack, to_stack)
    local entry = table.remove(from_stack)
    if not entry then
        return false
    end
    table.insert(to_stack, { bb = self.bb:copy(), has_ink = self.has_ink })
    self.bb:blitFrom(entry.bb, 0, 0, 0, 0, entry.bb:getWidth(), entry.bb:getHeight())
    entry.bb:free()
    self.has_ink = entry.has_ink
    self._last = nil
    if self.on_ink then
        self.on_ink()
    end
    if self.on_history_change then
        self.on_history_change()
    end
    UIManager:setDirty(self.show_parent, function()
        return "ui", self.dimen
    end)
    return true
end

function Sheet:undo()
    return self:_restore(self.undo_stack, self.redo_stack)
end

function Sheet:redo()
    return self:_restore(self.redo_stack, self.undo_stack)
end

function Sheet:_activeColor()
    if self.mode == "eraser" then
        return Blitbuffer.COLOR_WHITE
    end
    return self.pen_color
end

function Sheet:_activeRadius()
    if self.mode == "eraser" then
        return eraserRadius(self.pen_radius)
    end
    return self.pen_radius
end

-- One round dot of ink. paintCircle leaves its center pixel unpainted.
function Sheet:_stamp(x, y, color, radius)
    self.bb:paintCircle(x, y, radius, color)
    self.bb:paintRect(x, y, 1, 1, color)
end

-- Ink from the last point of the stroke to screen position `pos`.
function Sheet:_inkTo(pos)
    local color = self:_activeColor()
    local radius = self:_activeRadius()
    local step = math.max(1, math.floor(radius / 2))
    local x0, y0 = self._last.x, self._last.y
    local x1, y1 = pos.x - self.dimen.x, pos.y - self.dimen.y
    local dx, dy = x1 - x0, y1 - y0
    local steps = math.max(1, math.ceil(math.max(math.abs(dx), math.abs(dy)) / step))
    for i = 0, steps do
        self:_stamp(math.floor(x0 + dx * i / steps + 0.5), math.floor(y0 + dy * i / steps + 0.5), color, radius)
    end
    self._last = { x = x1, y = y1 }
    self.has_ink = true
    if self.on_ink then
        self.on_ink()
    end
    local margin = radius + 1
    local region = Geom:new{
        x = self.dimen.x + math.min(x0, x1) - margin,
        y = self.dimen.y + math.min(y0, y1) - margin,
        w = math.abs(dx) + 2 * margin,
        h = math.abs(dy) + 2 * margin,
    }
    if region:intersectWith(self.dimen) then
        region = region:intersect(self.dimen)
        UIManager:setDirty(self.show_parent, function()
            return "fast", region
        end)
    end
end

function Sheet:onPenDown(_, ges)
    if self.dimen:contains(ges.pos) then
        self._last = { x = ges.pos.x - self.dimen.x, y = ges.pos.y - self.dimen.y }
        self:_pushHistory() -- snapshot "before this stroke", once, not per stamp
        return true
    end
    self._last = nil
    return false
end

function Sheet:onPenTap(_, ges)
    if not self._last then
        return false
    end
    self:_inkTo(ges.pos) -- a dot
    self._last = nil
    return true
end

function Sheet:onPenHold()
    return self._last ~= nil
end

function Sheet:onPenMove(_, ges)
    if not self._last then
        return false
    end
    self:_inkTo(ges.pos)
    return true
end

function Sheet:onPenUp(_, ges)
    if not self._last then
        return false
    end
    self:_inkTo(ges.pos)
    self._last = nil
    return true
end

function Sheet:onPenSwipe(_, ges)
    if not self._last then
        return false
    end
    if ges.end_pos then
        self:_inkTo(ges.end_pos)
    end
    self._last = nil
    return true
end

function Sheet:clear()
    self:_pushHistory()
    self._last = nil
    self.bb:fill(Blitbuffer.COLOR_WHITE)
    self.has_ink = false
    UIManager:setDirty(self.show_parent, function()
        return "ui", self.dimen
    end)
end

function Sheet:onCloseWidget()
    for _, entry in ipairs(self.undo_stack) do
        entry.bb:free()
    end
    self.undo_stack = {}
    for _, entry in ipairs(self.redo_stack) do
        entry.bb:free()
    end
    self.redo_stack = {}
    if self.bb then
        self.bb:free()
        self.bb = nil
    end
end

-- Copy `image` onto the sheet `bb`, scaled to fit if it was drawn at another
-- size (other device, other screen orientation). Frees `image`.
local function blitFitted(bb, image)
    local w, h = bb:getWidth(), bb:getHeight()
    local iw, ih = image:getWidth(), image:getHeight()
    if iw ~= w or ih ~= h then
        local factor = math.min(w / iw, h / ih)
        local scaled = image:scale(math.max(1, math.floor(iw * factor)), math.max(1, math.floor(ih * factor)))
        image:free()
        image = scaled
    end
    bb:blitFrom(image, 0, 0, 0, 0, image:getWidth(), image:getHeight())
    image:free()
end

-- Toolbar -----------------------------------------------------------------
-- A small live dot showing the pen's current color/size (used by both the
-- Color and Size toolbar buttons, so either button reads as "this is what
-- you're about to draw with"). Its fields are mutated directly by the
-- caller when the color/size changes; it has no cached geometry of its own,
-- so a plain UIManager:setDirty repaint after mutating is all that is
-- needed - no rebuild.
local DOT_BOX = Screen:scaleBySize(26)
local ToolDot = Widget:extend{
    color = nil,
    radius = nil,
    w = DOT_BOX,
    h = DOT_BOX,
}

function ToolDot:getSize()
    return Geom:new{ w = self.w, h = self.h }
end

function ToolDot:paintTo(bb, x, y)
    bb:paintRect(x, y, self.w, self.h, Blitbuffer.COLOR_WHITE)
    if self.color and self.radius then
        local r = math.min(self.radius, math.floor(math.min(self.w, self.h) / 2) - 1)
        bb:paintCircle(x + math.floor(self.w / 2), y + math.floor(self.h / 2), r, self.color)
    end
end

local TOOL_ROW_H = Screen:scaleBySize(46)
local TOOL_BORDER_IDLE = Size.border.thin
local TOOL_BORDER_ACTIVE = Screen:scaleBySize(2)

-- One toolbar button: an optional live dot (Color/Size) plus a label
-- (Eraser has no dot, just a checkmark when active). Tap triggers
-- `callback`; `checked` draws a heavier border and a checkmark, used only
-- by the Eraser toggle (Color/Size always look the same - only their dot
-- changes - since they are "open a picker" buttons, not a two-state toggle).
local ToolButton = InputContainer:extend{
    width = nil,
    height = TOOL_ROW_H,
    label = nil,
    dot = nil, -- a ToolDot instance, or nil
    checked = false,
    callback = nil,
}

function ToolButton:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.width, h = self.height }
    self:_build()
    self.ges_events = {
        TapTool = { GestureRange:new{ ges = "tap", range = self.dimen } },
    }
end

function ToolButton:_build()
    local text = self.label
    if self.checked then
        text = "\u{2713} " .. text
    end
    local label_widget = TextWidget:new{
        text = text,
        face = Font:getFace("cfont", 15),
        bold = self.checked,
    }
    local children = {}
    if self.dot then
        table.insert(children, self.dot)
        table.insert(children, HorizontalSpan:new{ width = Size.padding.small })
    end
    table.insert(children, label_widget)
    local border = self.checked and TOOL_BORDER_ACTIVE or TOOL_BORDER_IDLE
    self[1] = FrameContainer:new{
        width = self.width,
        height = self.height,
        padding = 0,
        margin = 0,
        bordersize = border,
        color = self.checked and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_DARK_GRAY,
        radius = Size.radius.default,
        background = Blitbuffer.COLOR_WHITE,
        CenterContainer:new{
            dimen = Geom:new{ w = self.width - 2 * border, h = self.height - 2 * border },
            HorizontalGroup:new(children),
        },
    }
end

function ToolButton:setChecked(checked)
    checked = checked and true or false
    if checked == self.checked then
        return
    end
    self.checked = checked
    if self[1] then
        self[1]:free()
    end
    self:_build()
end

function ToolButton:onTapTool()
    if self.callback then
        self.callback()
    end
    return true
end

function DrawingCanvas.show(opts)
    opts = opts or {}
    local settings = opts.settings
    local dialog, sheet
    local changed = false -- true once anything differs from how the canvas opened
    local saved = false

    local function save()
        if saved then
            return
        end
        saved = true
        if opts.on_save then
            opts.on_save(sheet.bb, not changed and "unchanged" or sheet.has_ink and "drawn" or "empty")
        end
    end
    local function close(after)
        save()
        UIManager:close(dialog)
        if after then
            after()
        end
    end

    dialog = ButtonDialog:new{
        name = "focusline_drawing_canvas",
        -- Back / a tap outside: ButtonDialog closes itself right after this.
        tap_close_callback = save,
        buttons = {
            {
                {
                    text = _("Undo"),
                    enabled_func = function() return sheet and sheet:canUndo() end,
                    callback = function()
                        sheet:undo()
                        changed = true
                    end,
                },
                {
                    text = _("Redo"),
                    enabled_func = function() return sheet and sheet:canRedo() end,
                    callback = function()
                        sheet:redo()
                        changed = true
                    end,
                },
            },
            {
                {
                    text = _("Clear"),
                    callback = function()
                        sheet:clear()
                        changed = true
                    end,
                },
                {
                    text = _("Done"),
                    callback = function()
                        close()
                    end,
                },
            },
        },
    }

    local width = dialog:getAddedWidgetAvailableWidth()
    local border = Size.border.thin
    local sheet_w = width - 2 * border
    local sheet_h = math.min(sheet_w, math.floor(Screen:getHeight() * SHEET_MAX_HEIGHT_FACTOR))
    local bb = Blitbuffer.new(sheet_w, sheet_h, Blitbuffer.TYPE_BBRGB32)
    bb:fill(Blitbuffer.COLOR_WHITE)
    if opts.image then
        blitFitted(bb, opts.image)
    end
    sheet = Sheet:new{
        bb = bb,
        show_parent = dialog,
        has_ink = opts.image ~= nil,
        on_ink = function()
            changed = true
        end,
        -- Button:paintTo() re-checks enabled_func on every repaint it does
        -- (see ui/widget/button.lua), so Undo/Redo gray in and out on their
        -- own once repainted - but nothing else repaints the button row on
        -- its own after a stroke (the sheet's own refresh is a small "fast"
        -- region over just the stroke). Ask for it explicitly whenever the
        -- history stacks might have changed: stroke start, Clear, Undo, Redo.
        on_history_change = function()
            UIManager:setDirty(dialog, "ui")
        end,
    }

    -- Pen state: last-used color/size, shared across books (lib/settings.lua).
    local pen_color_id = settings:getDrawingPenColorId()
    local pen_size_id = settings:getDrawingPenSizeId()
    local pen_size = sizeById(pen_size_id)
    local pen_color = Colors.penDrawColor(settings, pen_color_id)
    sheet:setPenColor(pen_color)
    sheet:setPenRadius(pen_size.radius)

    local color_dot = ToolDot:new{ color = pen_color, radius = pen_size.radius }
    local size_dot = ToolDot:new{ color = pen_color, radius = pen_size.radius }
    local color_button, size_button, eraser_button

    local function backToPen()
        sheet:setMode("pen")
        if eraser_button then
            eraser_button:setChecked(false)
        end
    end

    local gap = Size.padding.default
    local tool_w = math.floor((width - 2 * gap) / 3)

    color_button = ToolButton:new{
        width = tool_w,
        label = _("Color"),
        dot = color_dot,
        callback = function()
            PenColorPicker.show(settings, pen_color_id, function(id)
                pen_color_id = id
                pen_color = Colors.penDrawColor(settings, id)
                settings:setDrawingPenColorId(id)
                sheet:setPenColor(pen_color)
                color_dot.color = pen_color
                size_dot.color = pen_color
                backToPen()
                UIManager:setDirty(dialog, "ui")
            end)
        end,
    }
    size_button = ToolButton:new{
        width = tool_w,
        label = _("Size"),
        dot = size_dot,
        callback = function()
            PenSizePicker.show(PEN_SIZES, pen_size_id, pen_color, function(size)
                pen_size_id = size.id
                pen_size = size
                settings:setDrawingPenSizeId(size.id)
                sheet:setPenRadius(size.radius)
                color_dot.radius = size.radius
                size_dot.radius = size.radius
                backToPen()
                UIManager:setDirty(dialog, "ui")
            end)
        end,
    }
    eraser_button = ToolButton:new{
        width = tool_w,
        label = _("Eraser"),
        callback = function()
            local erasing = sheet.mode ~= "eraser"
            sheet:setMode(erasing and "eraser" or "pen")
            eraser_button:setChecked(erasing)
            UIManager:setDirty(dialog, "ui")
        end,
    }

    local toolbar = HorizontalGroup:new{
        color_button,
        HorizontalSpan:new{ width = gap },
        size_button,
        HorizontalSpan:new{ width = gap },
        eraser_button,
    }

    local swap_button = Button:new{
        text = _("Swap Text"),
        text_font_size = 16,
        show_parent = dialog,
        callback = function()
            close(opts.on_swap)
        end,
    }
    local content = VerticalGroup:new{
        align = "left",
        Popup.buildTitleRow(width, _("Drawing note"), swap_button),
        VerticalSpan:new{ width = Size.padding.default },
        toolbar,
        VerticalSpan:new{ width = Size.padding.default },
        FrameContainer:new{
            padding = 0,
            margin = 0,
            bordersize = border,
            color = Blitbuffer.COLOR_DARK_GRAY,
            sheet,
        },
        VerticalSpan:new{ width = Size.padding.default },
    }
    content.not_focusable = true
    dialog:addWidget(content)
    UIManager:show(dialog)
    return dialog
end

return DrawingCanvas
