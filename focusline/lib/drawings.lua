--[[--
The files-on-disk side of drawing notes (see `ui/drawing_canvas.lua`): where
a highlight's sketch is stored, and saving/loading/removing it.

A drawing's pixels live in a PNG file, not in the annotation item itself:

    <book>.sdr/focusline_drawings/drawing_<time>_<n>.png

and the item only carries a small reference to it:

    item.focusline_drawing = {
        path = "focusline_drawings/drawing_<time>_<n>.png", -- relative to the .sdr folder
        w = <int>, h = <int>,                               -- size it was drawn at
    }

The path is relative so the reference stays valid whichever of KOReader's
"book metadata location" settings is in use. Living in the book's own
sidecar folder means deleting that folder cleans the drawings up too.

This module never touches annotation items: it only reads the reference
table it is handed. Setting or clearing `item.focusline_drawing` is
`lib/annotation_bridge.lua`'s job (setNoteDrawing).

    Drawings.save(ui, bb)        -- write a new file; returns the reference table, or nil
    Drawings.load(ui, drawing)   -- decode the file into a new blitbuffer, or nil
    Drawings.remove(ui, drawing) -- delete the file, if it is still there
--]]--

local DocSettings = require("docsettings")
local RenderImage = require("ui/renderimage")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")

local Drawings = {}

local SUBDIR = "focusline_drawings"

local function sidecarDir(ui)
    local file = ui and ui.document and ui.document.file
    if not file then
        return nil
    end
    return DocSettings:getSidecarDir(file)
end

-- Full path of the file a reference table points at, or nil. Only ever
-- resolves to something inside this book's own focusline_drawings/ folder:
-- the reference comes from the sidecar file, so a damaged or hand-edited one
-- must not be able to make remove() delete anything else.
local function fullPath(ui, drawing)
    local rel = type(drawing) == "table" and drawing.path
    if type(rel) ~= "string" or rel:sub(1, #SUBDIR + 1) ~= SUBDIR .. "/"
        or rel:find("..", 1, true) then
        return nil
    end
    local dir = sidecarDir(ui)
    return dir and (dir .. "/" .. rel)
end

local function isFile(path)
    return lfs.attributes(path, "mode") == "file"
end

-- Write `bb` to a NEW file (never over an existing one) and return the
-- reference table for it, or nil if it could not be written. Always a new
-- name so that a failed write leaves the previous drawing intact; the caller
-- removes the old file once the new one is safely on disk.
function Drawings.save(ui, bb)
    local dir = sidecarDir(ui)
    if not dir then
        return nil
    end
    util.makePath(dir .. "/" .. SUBDIR)
    -- Same time-based naming as lib/templates.lua's addUserEdgeImage ids,
    -- plus a counter for the (unlikely) second file within one second.
    local stamp = os.time()
    local n = 0
    local rel, full
    repeat
        n = n + 1
        rel = string.format("%s/drawing_%d_%d.png", SUBDIR, stamp, n)
        full = dir .. "/" .. rel
    until lfs.attributes(full, "mode") == nil
    local ok, written, err = pcall(function()
        return bb:writePNG(full, false)
    end)
    -- This KOReader's writePNG returns nothing even on success, so the file
    -- itself is the proof that it was written.
    local size = lfs.attributes(full, "size")
    if not ok or written == false or not size or size == 0 then
        logger.warn("focusline: saving drawing failed", full, ok and err or written)
        pcall(os.remove, full) -- don't leave a half-written file behind
        return nil
    end
    return { path = rel, w = bb:getWidth(), h = bb:getHeight() }
end

-- Decode a saved drawing into a new blitbuffer (the caller frees it), or nil
-- if there is no usable file - gone with a moved book, or not decodable.
function Drawings.load(ui, drawing)
    local full = fullPath(ui, drawing)
    if not full or not isFile(full) then
        return nil
    end
    local ok, bb = pcall(function()
        return RenderImage:renderImageFile(full, false)
    end)
    if not ok or not bb then
        logger.warn("focusline: loading drawing failed", full, bb)
        return nil
    end
    return bb
end

-- Delete a drawing's file. Safe to call with nil, or for a file that is
-- already gone.
function Drawings.remove(ui, drawing)
    local full = fullPath(ui, drawing)
    if not full or not isFile(full) then
        return
    end
    local ok, removed, err = pcall(os.remove, full)
    if not ok or not removed then
        logger.warn("focusline: removing drawing failed", full, ok and err or removed)
    end
end

return Drawings
