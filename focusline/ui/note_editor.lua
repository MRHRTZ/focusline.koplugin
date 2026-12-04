--[[--
What a popup's "Note" button does, for the marker popup
(`ui/marker_popup.lua`) and the persistent-highlight popup
(`ui/persistent_popup.lua`) alike.

A highlight can hold a typed note and a drawing at the same time:

  - neither yet       -> ask which to add (`ui/note_kind_picker.lua`)
  - at least one      -> open straight into the one last worked on, or into
                         the other if that one is empty
  - "Swap Drawing" in the text editor / "Swap Text" on the canvas switch to
    the other one; nothing is deleted by swapping.

    NoteEditor.open(fl, get_item)

`get_item()` returns the live annotation item this is about, or nil once it
is gone. It is called again at every step instead of keeping the item,
because the marker's item table is replaced each time the marker moves
(auto-advance can do that while an editor is open).

The text editor is Focusline's own copy of KOReader's note dialog
(ReaderBookmark:setBookmarkNote) rather than `ui.highlight:editNote`, only
because the stock one has no place for a "Swap Drawing" button.
--]]--

local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local UIManager = require("ui/uimanager")
local _ = require("gettext")

local DrawingCanvas = require("focusline/ui/drawing_canvas")
local Drawings = require("focusline/lib/drawings")
local NoteKindPicker = require("focusline/ui/note_kind_picker")

local NoteEditor = {}

-- Which note the Note button opens: "text", "drawing", or nil if the item
-- has neither.
local function activeKind(item)
    local has_text = item.note ~= nil
    local has_drawing = item.focusline_drawing ~= nil
    if not has_text and not has_drawing then
        return nil
    end
    if item.focusline_note_kind == "drawing" then
        return has_drawing and "drawing" or "text"
    end
    return has_text and "text" or "drawing"
end

function NoteEditor.open(fl, get_item)
    local item = get_item()
    if not item then
        return
    end
    local kind = activeKind(item)
    if kind == "text" then
        NoteEditor.editText(fl, get_item)
    elseif kind == "drawing" then
        NoteEditor.editDrawing(fl, get_item)
    else
        NoteKindPicker.show(
            function() NoteEditor.editText(fl, get_item) end,
            function() NoteEditor.editDrawing(fl, get_item) end
        )
    end
end

function NoteEditor.editText(fl, get_item)
    local item = get_item()
    if not item then
        return
    end
    local ui = fl.ui
    local dialog

    -- Save what is typed (blank deletes the note), then close.
    local function saveAndClose()
        local text = dialog:getInputText()
        UIManager:close(dialog)
        local live = get_item()
        if live then
            fl.bridge:setNoteText(live, text)
        end
    end

    local ok, header = pcall(function()
        return ui.bookmark:_getDialogHeader(item)
    end)
    dialog = InputDialog:new{
        title = _("Edit note"),
        description = ok and header and ("   " .. header) or nil,
        input = item.note,
        allow_newline = true,
        add_scroll_buttons = true,
        use_available_height = true,
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        -- Full refresh, as the stock note dialog does.
                        UIManager:close(dialog, "flashui")
                    end,
                },
                {
                    text = _("Paste"), -- insert the highlighted text
                    enabled = item.text ~= nil and item.text ~= "",
                    callback = function()
                        dialog:addTextToInput(item.text)
                    end,
                },
                {
                    text = _("Save"),
                    is_enter_default = true,
                    callback = saveAndClose,
                },
            },
            {
                {
                    -- Keeps what was typed, like the canvas keeps what was
                    -- drawn when swapping the other way.
                    text = _("Swap Drawing"),
                    callback = function()
                        saveAndClose()
                        local live = get_item()
                        if live then
                            fl.bridge:setNoteKind(live, "drawing")
                        end
                        NoteEditor.editDrawing(fl, get_item)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
    return dialog
end

function NoteEditor.editDrawing(fl, get_item)
    local item = get_item()
    if not item then
        return
    end
    local ui = fl.ui
    return DrawingCanvas.show{
        settings = fl.settings,
        image = Drawings.load(ui, item.focusline_drawing),
        on_save = function(bb, state)
            local live = get_item()
            if not live or state == "unchanged" then
                return
            end
            local previous = live.focusline_drawing
            local saved
            if state == "drawn" then
                saved = Drawings.save(ui, bb)
                if not saved then
                    -- The previous drawing (file and reference) is untouched.
                    UIManager:show(InfoMessage:new{
                        text = _("The drawing could not be saved."),
                    })
                    return
                end
            end
            -- "empty" (cleared and left blank) drops the reference instead.
            if saved or previous then
                fl.bridge:setNoteDrawing(live, saved)
                Drawings.remove(ui, previous)
            end
        end,
        on_swap = function()
            local live = get_item()
            if live then
                fl.bridge:setNoteKind(live, "text")
            end
            NoteEditor.editText(fl, get_item)
        end,
    }
end

return NoteEditor
