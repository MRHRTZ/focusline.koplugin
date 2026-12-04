--[[--
The small "Text" / "Drawing" chooser shown when a popup's "Note" button is
tapped on a highlight that has no note of either kind yet (see
`ui/note_editor.lua`, which decides when this is shown at all - a highlight
that already has a note opens straight into it).

Same family as `ui/popup_common.lua`'s showStyleOrEdgeImage: a one-tap fork
in front of two existing editors, here stacked vertically (one button per
row) instead of side by side.

    NoteKindPicker.show(on_text, on_drawing)

on_text()/on_drawing() are called after this chooser has already closed
itself; the caller opens whichever editor was chosen.
--]]--

local ButtonDialog = require("ui/widget/buttondialog")
local UIManager = require("ui/uimanager")
local _ = require("gettext")

local NoteKindPicker = {}

function NoteKindPicker.show(on_text, on_drawing)
    local dialog
    dialog = ButtonDialog:new{
        title = _("Add a note"),
        buttons = {
            {
                {
                    text = _("Text"),
                    callback = function()
                        UIManager:close(dialog)
                        on_text()
                    end,
                },
            },
            {
                {
                    text = _("Drawing"),
                    callback = function()
                        UIManager:close(dialog)
                        on_drawing()
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    return dialog
end

return NoteKindPicker
