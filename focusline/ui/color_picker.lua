--[[--
Color picker for the settings menu's "Color" entry: the same swatch grid
(`ui/swatch_grid.lua`) over the same palette (`lib/colors.lua`) as the
popup shown when tapping the marker (`ui/marker_popup.lua`), so the two
always agree on which colors exist and what they look like.

Tapping a swatch applies it and closes the picker.
--]]--

local ButtonDialog = require("ui/widget/buttondialog")
local UIManager = require("ui/uimanager")
local _ = require("gettext")

local Colors = require("focusline/lib/colors")
local SwatchGrid = require("focusline/ui/swatch_grid")
local CustomColorDialog = require("focusline/ui/custom_color_dialog")

local ColorPicker = {}

-- settings: the plugin's Settings instance (used to resolve/persist the
--           "Custom color" slot's hex - see lib/colors.lua's
--           Colors.resolvePalette()/lib/settings.lua's setCustomColorHex()).
-- current_color_name: the active color id (e.g. "fl_gold"); may be a stock
--                     KOReader color name, in which case no swatch is marked.
-- on_pick(color_name): called with the chosen palette id.
function ColorPicker.show(settings, current_color_name, on_pick)
    local dialog
    dialog = ButtonDialog:new{
        title = _("Marker color"),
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
        palette = Colors.resolvePalette(settings),
        current_id = current_color_name,
        on_pick = function(color_id)
            UIManager:close(dialog)
            if on_pick then
                on_pick(color_id)
            end
        end,
        on_custom_tap = function()
            CustomColorDialog.show{
                current_hex = settings:getCustomColorHex() or Colors.CUSTOM_DEFAULT_HEX,
                on_apply = function(hex)
                    settings:setCustomColorHex(hex)
                    UIManager:close(dialog)
                    if on_pick then
                        on_pick(Colors.CUSTOM_ID)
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

return ColorPicker
