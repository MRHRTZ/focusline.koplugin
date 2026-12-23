--[[--
The "About" dialog: which version is running, and a button that looks for a
newer one and installs it (lib/updater.lua does the actual work).
--]]--

local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local InfoMessage = require("ui/widget/infomessage")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local ffiutil = require("ffi/util")
local _ = require("gettext")
local T = ffiutil.template

local Updater = require("focusline/lib/updater")

local About = {}

local NOTES_MAX = 350 -- bytes of release notes shown in the confirmation

-- Shows `text` while `work` runs (it blocks), then calls done(work's results).
local function withMessage(text, work, done)
    local message = InfoMessage:new{ text = text, dismissable = false }
    UIManager:show(message)
    UIManager:forceRePaint()
    UIManager:nextTick(function()
        local result, err = work()
        UIManager:close(message)
        done(result, err)
    end)
end

local function showError(err)
    UIManager:show(InfoMessage:new{ text = err, icon = "notice-warning" })
end

local function askForRestart()
    UIManager:askForRestart(T(_("Focusline %1 is installed. Restart KOReader to start using it."),
        Updater.installed_version))
end

-- GitHub's Markdown as plain text, cut at a line end when it is long.
local function plainNotes(notes)
    local lines, size = {}, 0
    for line in notes:gsub("\r", ""):gmatch("[^\n]+") do
        line = line:gsub("%[(.-)%]%(.-%)", "%1"):gsub("^#+%s*", ""):gsub("%*%*", ""):gsub("`", ""):gsub("^%s*[%-%*]%s+", "• ")
        size = size + #line
        if size > NOTES_MAX and #lines > 0 then
            table.insert(lines, "…")
            break
        end
        table.insert(lines, line)
    end
    return table.concat(lines, "\n")
end

local function confirmUpdate(release, current, plugin_root)
    local text = T(_("Focusline %1 is available. You have %2."), release.version, current)
    local notes = plainNotes(release.notes)
    if notes ~= "" then
        text = text .. "\n\n" .. notes
    end
    UIManager:show(ConfirmBox:new{
        text = text,
        ok_text = _("Update"),
        ok_callback = function()
            withMessage(_("Updating Focusline…"), function()
                return Updater.install(release, plugin_root)
            end, function(ok, err)
                if ok then
                    askForRestart()
                else
                    showError(err)
                end
            end)
        end,
    })
end

local function checkForUpdates(plugin_root)
    if Updater.installed_version then
        askForRestart()
        return
    end
    NetworkMgr:runWhenOnline(function()
        withMessage(_("Checking for updates…"), Updater.fetchLatest, function(release, err)
            local current = Updater.getVersion(plugin_root) or "?"
            if not release then
                showError(err)
            elseif Updater.isNewer(release.version, current) then
                confirmUpdate(release, current, plugin_root)
            else
                UIManager:show(InfoMessage:new{
                    text = T(_("You have the newest version of Focusline (%1)."), current),
                })
            end
        end)
    end)
end

function About.show(plugin_root)
    local dialog
    dialog = ButtonDialog:new{
        title = T(_("Focusline reading marker\nVersion %1"), Updater.getVersion(plugin_root) or "?"),
        title_align = "center",
        buttons = {
            {
                { text = _("Close"), callback = function() UIManager:close(dialog) end },
                {
                    text = _("Check for updates"),
                    callback = function()
                        UIManager:close(dialog)
                        checkForUpdates(plugin_root)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
end

return About
