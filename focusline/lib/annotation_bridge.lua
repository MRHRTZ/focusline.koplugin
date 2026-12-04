--[[--
Bridges the marker's current unit (from `lib/marker.lua`) to KOReader's real
annotation/highlight machinery (`ui.annotation`, `ui.highlight`,
`ui.bookmark`), so the marker is a normal, saved, deletable highlight - not
a custom overlay.

Exactly one annotation item is "the marker" at a time, tagged with
`item.focusline_marker = true`. Moving the marker never inserts a second
item: it deletes-then-reinserts (position determines sort order in
`annotations`, so an in-place field mutation isn't safe - mirrors how
`ReaderHighlight:editHighlightStyle` does delete-then-save for PDF writes).

This same bridge also creates "persistent highlights" (`item.focusline_persistent
= true`): independent annotation items, each with its own note and style,
created from the marker popup's "Set Persistent Highlight" button
(ui/marker_popup.lua) but otherwise completely unrelated to "the marker"
from that point on - there can be any number of them, none of them is
EVER the thing `getMarkerIndex()`/`restyleMarker()`/`clearMarker()` act on,
and disabling focusline (`Focusline:onToggleEnabled`, which calls
clearMarker()) never touches them. Unlike the marker, a persistent
highlight never moves once created - no delete-then-reinsert - so its
annotation index can only change because of OTHER items being added or
removed around it; callers therefore re-resolve it by identity
(`findItemIndex(item)`), never cache an index across a UIManager round
trip.

Public API:
  setMarker(unit, template)   -- replace (or create) the marker at `unit`
  clearMarker()               -- remove the marker item, if any
  isMarkerPresent()           -- true if our tagged item is still in
                                  ui.annotation.annotations (false if the
                                  user deleted it via stock highlight UI)
  getMarkerAnchor()           -- {pos0,pos1,page,...} of the live item, or
                                  nil
  getMarkerIndex()            -- current index, item (or nil)
  getMarkerItem()             -- the live item table (or nil)
  restyleMarker(template)     -- change drawer/color in place, no move

  createPersistentHighlight(unit, template)
                              -- add a new, independent persistent highlight
                                 styled by `template` ({id,drawer,color}, see
                                 lib/templates.lua's Templates.resolve());
                                 returns index, item
  restylePersistentHighlight(item, template)
                              -- change one persistent highlight's own style/
                                 color in place, no move
  removeItem(item)            -- remove any item (marker or persistent) by
                                 table identity
  findItemIndex(item)         -- current index of a specific item table (or
                                 nil); the only safe way to re-resolve a
                                 persistent highlight across async UI actions

  Notes (ui/note_editor.lua, ui/drawing_canvas.lua), for the marker and
  persistent highlights alike, always by item table:
  setNoteText(item, text)     -- set (or, with nil/"", delete) the typed note
  setNoteDrawing(item, drawing)
                              -- set (or, with nil, drop) the reference to the
                                 item's drawing file (see lib/drawings.lua)
  setNoteKind(item, kind)     -- "text" | "drawing": which of the two the
                                 Note button opens; deletes neither
  isMovingMarker()            -- true only while setMarker() is between its
                                 delete and its re-insert
--]]--

local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local util = require("util")
local Templates = require("focusline/lib/templates")

-- No default note: the marker should be a plain highlight unless the user
-- adds their own note via the stock highlight-edit dialog's "Note" button
-- (which this bridge then carries forward across moves, see setMarker()).
local MARKER_NOTE = nil

local AnnotationBridge = {}
AnnotationBridge.__index = AnnotationBridge

function AnnotationBridge:new(o)
    o = o or {}
    setmetatable(o, self)
    o.marker_item = nil -- live reference to the annotation item table, or nil
    return o
end

function AnnotationBridge:_findMarkerIndex()
    local annotations = self.ui.annotation.annotations
    if self.marker_item then
        for i, item in ipairs(annotations) do
            if item == self.marker_item then
                return i, item
            end
        end
        -- Reference no longer present (user deleted it, or doc reloaded).
        self.marker_item = nil
    end
    -- Fall back to a flag scan, in case marker_item was lost (e.g. plugin
    -- instance recreated but annotations persisted from sidecar file).
    for i, item in ipairs(annotations) do
        if item.focusline_marker then
            return i, item
        end
    end
    return nil
end

function AnnotationBridge:isMarkerPresent()
    return self:_findMarkerIndex() ~= nil
end

-- Current index of the marker in ui.annotation.annotations (plus the item
-- itself), or nil. Never cache the index: every marker move deletes and
-- re-inserts the item, and any other highlight being added/removed shifts it.
function AnnotationBridge:getMarkerIndex()
    return self:_findMarkerIndex()
end

function AnnotationBridge:getMarkerItem()
    local _, item = self:_findMarkerIndex()
    return item
end

-- Where the saved marker item sits, in the shape lib/marker.lua's anchorTo()
-- takes. These are the item's EXACT boundaries, so a marker whose start/end
-- was nudged by hand (the popup's "Adjust") is restored as nudged.
function AnnotationBridge:getMarkerAnchor()
    local _, item = self:_findMarkerIndex()
    if not item then
        return nil
    end
    if self.ui.rolling then
        return { pos0 = item.pos0, pos1 = item.pos1 }
    else
        local page = type(item.pos0) == "table" and item.pos0.page or item.page
        return { page = page, pos0 = item.pos0, pos1 = item.pos1 }
    end
end

-- Build the annotation item table for `unit` (shape from lib/marker.lua's
-- getAnchor-compatible unit) using `template`'s drawer kind + color.
function AnnotationBridge:_buildItem(unit, template)
    local pg_or_xp
    local item = {
        pos0 = unit.pos0,
        pos1 = unit.pos1,
        text = unit.text and util.cleanupSelectedText(unit.text) or "",
        drawer = template.drawer,
        color = template.color,
        note = MARKER_NOTE,
        focusline_marker = true,
        focusline_template_id = template.id,
        -- Drawing notes (ui/drawing_canvas.lua, ui/note_kind_picker.lua):
        -- nil/nil until the reader has saved at least one kind of note.
        -- See setMarker()'s carry-forward below for why these must move
        -- across a marker reposition exactly like `note` already does.
        focusline_note_kind = nil,
        focusline_drawing = nil,
    }
    if self.ui.paging then
        pg_or_xp = unit.pos0.page
        item.page = unit.pos0.page
        item.pboxes = unit.boxes
    else
        pg_or_xp = unit.pos0
        item.page = unit.pos0
        local ok, epubcfi = pcall(function()
            return self.ui.document:getEPubCFIRangeFromXPointers(item.pos0, item.pos1)
        end)
        if ok then
            item.epubcfi = epubcfi
        end
    end
    local ok_chapter, chapter = pcall(function()
        return self.ui.highlight:getHighlightChapter(pg_or_xp)
    end)
    if ok_chapter then
        item.chapter = chapter
    end
    return item
end

-- Remove the current marker item (if any), writing through to PDF native
-- annotations when that stock option is enabled, and firing the same
-- `AnnotationsModified` event ReaderBookmark:removeItemByIndex fires so the
-- footer/stats/UI stay in sync.
function AnnotationBridge:clearMarker()
    local index, item = self:_findMarkerIndex()
    if not index then
        self.marker_item = nil
        return
    end
    local ok, err = pcall(function()
        self.ui.highlight:writePdfAnnotation("delete", item)
    end)
    if not ok then
        logger.warn("focusline: writePdfAnnotation delete failed", err)
    end
    table.remove(self.ui.annotation.annotations, index)
    self.ui:handleEvent(Event:new("AnnotationsModified",
        { item, nb_highlights_added = -1, index_modified = -index }))
    if self.view.footer then
        self.view.footer:maybeUpdateFooter()
    end
    if self.ui.dialog then
        UIManager:setDirty(self.ui.dialog, "ui")
    end
    self.marker_item = nil
end

-- Create or move the marker to `unit`. `template` ({ id, drawer, color },
-- see lib/templates.lua) is only the FALLBACK style used when there is no
-- existing marker to carry a style forward from (i.e. first placement).
--
-- When a marker already exists, its live style/note win over `template`:
-- KOReader's stock highlight-edit dialog (ReaderHighlight:editHighlightColor/
-- editHighlightStyle/editHighlightDialog's Note button, readerhighlight.lua)
-- mutates `item.drawer`/`item.color`/`item.note` IN PLACE on the very table
-- `self.marker_item` references. If we rebuilt the item from `template`
-- (always re-derived from global/doc settings) on every move, any such
-- direct edit would be silently discarded the next time the marker moves -
-- the style/color would "reset" back to the plugin default. Carrying the
-- existing item's style/note forward here is what makes a manual restyle
-- stick across moves; restyleMarker() (driven by main.lua's
-- onStyleChanged/onEdgeImageChanged/onEdgeImageEnabledToggled/onColorChanged)
-- remains the only path that *intentionally* changes style from settings/the
-- style or edge-image picker.
function AnnotationBridge:setMarker(unit, template)
    if not unit or not unit.pos0 or not unit.pos1 then
        return nil
    end
    local _, existing = self:_findMarkerIndex()
    local effective_template = template
    local carried_note = nil
    local carried_note_kind = nil
    local carried_drawing = nil
    if existing then
        effective_template = {
            id = existing.focusline_template_id or template.id,
            drawer = existing.drawer,
            color = existing.color,
        }
        carried_note = existing.note
        carried_note_kind = existing.focusline_note_kind
        carried_drawing = existing.focusline_drawing
    end
    -- This delete is half of a move, not a real deletion: main.lua's
    -- onAnnotationsModified deletes a removed item's drawing file, and must
    -- leave this one alone since it is carried onto the re-inserted item.
    self._moving_marker = true
    self:clearMarker()
    self._moving_marker = false
    local item = self:_buildItem(unit, effective_template)
    if existing then
        item.note = carried_note
        item.focusline_note_kind = carried_note_kind
        item.focusline_drawing = carried_drawing
    end
    local index = self.ui.annotation:addItem(item)
    self.marker_item = item
    if self.ui.paging then
        local ok, err = pcall(function()
            self.ui.highlight:writePdfAnnotation("save", item)
        end)
        if not ok then
            logger.warn("focusline: writePdfAnnotation save failed", err)
        end
    end
    self.ui:handleEvent(Event:new("AnnotationsModified",
        { item, nb_highlights_added = 1, index_modified = index }))
    if self.view.footer then
        self.view.footer:maybeUpdateFooter()
    end
    if self.ui.dialog then
        UIManager:setDirty(self.ui.dialog, "ui")
    end
    return index
end

-- Update just the style (drawer/color) of the existing marker without
-- moving it - used by the quick-style-cycle action. Cheaper than a full
-- setMarker() since the position/text/chapter are unchanged.
function AnnotationBridge:restyleMarker(template)
    local index, item = self:_findMarkerIndex()
    if not index then
        return false
    end
    if item.drawer == template.drawer and item.color == template.color
        and item.focusline_template_id == template.id then
        -- Already styled this way: nothing to write (and no reason to bump
        -- the item's modification time). Still repaint, in case what changed
        -- is something only lib/draw.lua reads live from settings.
        if self.ui.dialog then
            UIManager:setDirty(self.ui.dialog, "ui")
        end
        return true
    end
    local ok, err = pcall(function()
        self.ui.highlight:writePdfAnnotation("delete", item)
    end)
    if not ok then
        logger.warn("focusline: writePdfAnnotation delete (restyle) failed", err)
    end
    item.drawer = template.drawer
    item.color = template.color
    item.focusline_template_id = template.id
    if self.ui.paging then
        local ok2, err2 = pcall(function()
            self.ui.highlight:writePdfAnnotation("save", item)
        end)
        if not ok2 then
            logger.warn("focusline: writePdfAnnotation save (restyle) failed", err2)
        end
    end
    self.ui:handleEvent(Event:new("AnnotationsModified", { item }))
    if self.ui.dialog then
        UIManager:setDirty(self.ui.dialog, "ui")
    end
    return true
end

-- Persistent highlights ----------------------------------------------------
--
-- A persistent highlight is just a normal annotation item (same shape as
-- the marker's, see _buildItem()) tagged `focusline_persistent = true`
-- instead of `focusline_marker = true`, with its own note slot, and never
-- tracked by a `self.xxx_item` live reference the way the single marker is
-- - there can be any number of them, so each is addressed by table identity
-- (the item table itself) rather than by a name/flag lookup that assumes
-- there is only one.

-- Current index of a specific item table in ui.annotation.annotations, or
-- nil if it is no longer there (deleted via the stock highlight dialog,
-- a "Text actions..." delete, or similar). Never cache this across a
-- UIManager round trip: any OTHER highlight being added/removed shifts
-- every index after it.
function AnnotationBridge:findItemIndex(item)
    if not item then
        return nil
    end
    for i, candidate in ipairs(self.ui.annotation.annotations) do
        if candidate == item then
            return i
        end
    end
    return nil
end

-- Create a brand new persistent highlight at `unit` (lib/marker.lua's unit
-- shape), styled by `template` ({id,drawer,color}). Unlike setMarker(), this
-- never looks for or replaces an existing item - every call adds one more
-- independent highlight. Returns index, item.
--
-- `template.drawer` is encoded (see lib/templates.lua's Templates.encodeDrawer)
-- before being saved: a persistent highlight must keep rendering with ITS
-- OWN template even as the reader goes on to change the live marker's
-- style/edge-image/color (which the bare "focusline" drawer name would
-- otherwise resolve to - see lib/draw.lua).
function AnnotationBridge:createPersistentHighlight(unit, template)
    if not unit or not unit.pos0 or not unit.pos1 then
        return nil
    end
    local encoded = { id = template.id, drawer = Templates.encodeDrawer(template), color = template.color }
    local item = self:_buildItem(unit, encoded)
    item.focusline_marker = nil
    item.focusline_persistent = true
    local index = self.ui.annotation:addItem(item)
    if self.ui.paging then
        local ok, err = pcall(function()
            self.ui.highlight:writePdfAnnotation("save", item)
        end)
        if not ok then
            logger.warn("focusline: writePdfAnnotation save (persistent) failed", err)
        end
    end
    self.ui:handleEvent(Event:new("AnnotationsModified",
        { item, nb_highlights_added = 1, index_modified = index }))
    if self.view.footer then
        self.view.footer:maybeUpdateFooter()
    end
    if self.ui.dialog then
        UIManager:setDirty(self.ui.dialog, "ui")
    end
    return index, item
end

-- Update just the style (drawer/color) of one persistent highlight in
-- place - the persistent-highlight-popup equivalent of restyleMarker().
-- `template.drawer` is encoded the same way createPersistentHighlight()
-- does, for the same reason.
function AnnotationBridge:restylePersistentHighlight(item, template)
    if not self:findItemIndex(item) then
        return false
    end
    local drawer = Templates.encodeDrawer(template)
    if item.drawer == drawer and item.color == template.color
        and item.focusline_template_id == template.id then
        if self.ui.dialog then
            UIManager:setDirty(self.ui.dialog, "ui")
        end
        return true
    end
    local ok, err = pcall(function()
        self.ui.highlight:writePdfAnnotation("delete", item)
    end)
    if not ok then
        logger.warn("focusline: writePdfAnnotation delete (restyle persistent) failed", err)
    end
    item.drawer = drawer
    item.color = template.color
    item.focusline_template_id = template.id
    if self.ui.paging then
        local ok2, err2 = pcall(function()
            self.ui.highlight:writePdfAnnotation("save", item)
        end)
        if not ok2 then
            logger.warn("focusline: writePdfAnnotation save (restyle persistent) failed", err2)
        end
    end
    self.ui:handleEvent(Event:new("AnnotationsModified", { item }))
    if self.ui.dialog then
        UIManager:setDirty(self.ui.dialog, "ui")
    end
    return true
end

-- Remove any item (the marker or a persistent highlight) by table identity.
-- Mirrors clearMarker()'s write-through/event/footer/repaint sequence, but
-- never touches `self.marker_item` - use clearMarker() for the marker.
function AnnotationBridge:removeItem(item)
    local index = self:findItemIndex(item)
    if not index then
        return false
    end
    local ok, err = pcall(function()
        self.ui.highlight:writePdfAnnotation("delete", item)
    end)
    if not ok then
        logger.warn("focusline: writePdfAnnotation delete (removeItem) failed", err)
    end
    table.remove(self.ui.annotation.annotations, index)
    self.ui:handleEvent(Event:new("AnnotationsModified",
        { item, nb_highlights_added = -1, index_modified = -index }))
    if self.view.footer then
        self.view.footer:maybeUpdateFooter()
    end
    if self.ui.dialog then
        UIManager:setDirty(self.ui.dialog, "ui")
    end
    return true
end

-- Notes ----------------------------------------------------------------------
--
-- An item can hold a typed note (`item.note`, KOReader's own field) and a
-- drawing (`item.focusline_drawing`, a reference to a PNG file, see
-- lib/drawings.lua) at the same time; `item.focusline_note_kind` says which
-- one the reader last chose to work on - ui/note_editor.lua opens that one, or
-- the other if that one is empty. All three are updated in place (a note
-- never changes where an item sorts), for the marker and persistent
-- highlights alike, so these take the item table.

function AnnotationBridge:isMovingMarker()
    return self._moving_marker == true
end

-- Tell KOReader an item changed in place. `counts` is only given when a
-- highlight became a note or the other way round, which it counts separately.
function AnnotationBridge:_notifyNoteChanged(item, counts)
    local args = { item }
    if counts then
        args.nb_highlights_added = counts.highlights
        args.nb_notes_added = counts.notes
    end
    self.ui:handleEvent(Event:new("AnnotationsModified", args))
    if counts and self.view.footer then
        self.view.footer:maybeUpdateFooter()
    end
    if self.ui.dialog then
        UIManager:setDirty(self.ui.dialog, "ui")
    end
end

-- Set the typed note (nil or "" deletes it); saving one makes text the active
-- kind. Same steps as the Save button of ReaderBookmark:setBookmarkNote.
function AnnotationBridge:setNoteText(item, text)
    if not self:findItemIndex(item) then
        return false
    end
    if text == "" then
        text = nil
    end
    local kind = text and "text" or item.focusline_note_kind
    if item.note == text and item.focusline_note_kind == kind then
        return true -- nothing changed: leave the item's modification time alone
    end
    local had_note = item.note ~= nil
    item.note = text
    item.focusline_note_kind = kind
    local ok, err = pcall(function()
        self.ui.highlight:writePdfAnnotation("content", item, text or "")
    end)
    if not ok then
        logger.warn("focusline: writePdfAnnotation content failed", err)
    end
    local counts
    if had_note ~= (text ~= nil) then
        counts = text and { highlights = -1, notes = 1 } or { highlights = 1, notes = -1 }
    end
    self:_notifyNoteChanged(item, counts)
    return true
end

-- Point the item at a saved drawing (a lib/drawings.lua reference table) and
-- make drawing the active kind, or with nil drop the reference. Never touches
-- files: the caller removes the one this replaces.
function AnnotationBridge:setNoteDrawing(item, drawing)
    if not self:findItemIndex(item) then
        return false
    end
    item.focusline_drawing = drawing
    if drawing then
        item.focusline_note_kind = "drawing"
    end
    self:_notifyNoteChanged(item)
    return true
end

-- Choose which note the Note button opens, keeping both. Not announced as a
-- modification: neither note's content changed, and the field is saved with
-- the item either way.
function AnnotationBridge:setNoteKind(item, kind)
    if not self:findItemIndex(item) then
        return false
    end
    item.focusline_note_kind = kind
    return true
end

return AnnotationBridge
