--[[--
Color picker for the drawing canvas's pen (`ui/drawing_canvas.lua`): the
same swatch grid (`ui/swatch_grid.lua`) as the marker's own color picker
(`ui/color_picker.lua`), but over the separate, smaller pen palette
(`lib/colors.lua`'s `Colors.PEN_PALETTE`) - a sketch's ink is a handful of
ordinary pen colors, not the marker's soft highlight-behind-text pastels.

Tapping a swatch applies it and closes the picker.
--]]--

local ButtonDialog = require("ui/widget/buttondialog")
local UIManager = require("ui/uimanager")
local _ = require("gettext")

local Colors = require("focusline/lib/colors")
local SwatchGrid = require("focusline/ui/swatch_grid")
local CustomColorDialog = require("focusline/ui/custom_color_dialog")

local PenColorPicker = {}

-- settings: the plugin's Settings instance (used to resolve/persist the
--           pen's "Custom color" slot's hex).
-- current_pen_color_id: the active pen palette id (e.g. "pen_black").
-- on_pick(pen_color_id): called with the chosen palette id.
function PenColorPicker.show(settings, current_pen_color_id, on_pick)
    local dialog
    dialog = ButtonDialog:new{
        title = _("Pen color"),
        colorful = true,
        buttons = {
            {
                { text = _("Close"), callback = function() UIManager:close(dialog) end },
            },
        },
    }
    local grid
    grid = SwatchGrid.new{
        width = dialog:getAddedWidgetAvailableWidth(),
        palette = Colors.resolvePenPalette(settings),
        current_id = current_pen_color_id,
        columns = 5,
        on_pick = function(color_id)
            UIManager:close(dialog)
            if on_pick then
                on_pick(color_id)
            end
        end,
        on_custom_tap = function()
            CustomColorDialog.show{
                current_hex = settings:getDrawingCustomPenHex() or Colors.PEN_CUSTOM_DEFAULT_HEX,
                on_apply = function(hex)
                    settings:setDrawingCustomPenHex(hex)
                    UIManager:close(dialog)
                    if on_pick then
                        on_pick(Colors.PEN_CUSTOM_ID)
                    end
                end,
            }
        end,
    }
    grid.not_focusable = true
    dialog:addWidget(grid)
    UIManager:show(dialog)
    return dialog
end

return PenColorPicker
