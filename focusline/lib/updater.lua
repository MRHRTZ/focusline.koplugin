--[[--
Finds and installs new Focusline releases from GitHub. No UI in here, see
ui/about.lua.

  Updater.getVersion(plugin_root)        the version that is running
  Updater.fetchLatest()                  release table, or nil, error text
  Updater.isNewer(a, b)                  whether version a is newer than b
  Updater.install(release, plugin_root)  true, or nil, error text

`install` never touches the working copy until the new one is complete: the
zip is downloaded, checked against the checksum GitHub publishes for it, and
unpacked NEXT TO the plugin folder, where every file is checked. Only then do
the two folders trade places. Any failure before that leaves the plugin as it
was, and a failure during it puts the old folder back.
--]]--

local ffiutil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")
local _ = require("gettext")
local T = ffiutil.template

local Files = require("focusline/lib/files")

local Updater = {}

local REPO = "MRHRTZ/focusline.koplugin"
local API_URL = "https://api.github.com/repos/" .. REPO .. "/releases/latest"
local DOWNLOAD_PREFIX = "https://github.com/" .. REPO .. "/releases/download/"
local ZIP_NAME = "focusline.koplugin.zip" -- see scripts/build-dist.ps1
local ZIP_ROOT = "focusline.koplugin/" -- the one folder everything in it is under
local USER_IMPORTS = "icons/user_imports"
local MAX_REDIRECTS = 5

-- Set once an update has been installed: the new version, which only starts
-- running when KOReader is restarted.
Updater.installed_version = nil

local running_version

local function readVersion(dir)
    local ok, meta = pcall(dofile, dir .. "/_meta.lua")
    return ok and type(meta) == "table" and meta.version or nil
end

-- Remembered from the first call, so that it stays the version that is
-- actually running after an update has replaced the files.
function Updater.getVersion(plugin_root)
    running_version = running_version or readVersion(plugin_root)
    return running_version
end

local function parseVersion(version)
    local parts = {}
    for n in tostring(version):gsub("^v", ""):match("^[%d%.]*"):gmatch("%d+") do
        table.insert(parts, tonumber(n))
    end
    return parts
end

function Updater.isNewer(a, b)
    local pa, pb = parseVersion(a), parseVersion(b)
    for i = 1, math.max(#pa, #pb) do
        local na, nb = pa[i] or 0, pb[i] or 0
        if na ~= nb then
            return na > nb
        end
    end
    return false
end

-- Network ------------------------------------------------------------------

-- Whether TLS certificate `cert` was issued for `host`.
local function certMatchesHost(cert, host)
    local names = {}
    for _oid, ext in pairs(cert:extensions() or {}) do
        for _i, name in ipairs(type(ext) == "table" and ext.dNSName or {}) do
            table.insert(names, name:lower())
        end
    end
    host = host:lower()
    local parent = host:match("^[^%.]+(%..+)$")
    for _i, name in ipairs(names) do
        if name == host or (parent and name == "*" .. parent) then
            return true
        end
    end
    return false
end

-- KOReader's HTTPS does not check who it is talking to. That is not good
-- enough for downloading code, so connections made here verify the
-- certificate against KOReader's CA bundle, and that it is for this host.
local function verifiedConnection()
    local conn = require("ssl.https").tcp({
        verify = "peer",
        cafile = "data/ca-bundle.crt",
    })()
    local connect = conn.connect
    function conn:connect(host, port)
        connect(self, host, port)
        local cert = self.sock:getpeercertificate()
        if not cert or not certMatchesHost(cert, host) then
            require("socket").try(nil, "certificate is not for " .. host)
        end
        return 1
    end
    return conn
end

-- GETs an https URL. Returns the body, or nil, error text.
function Updater._get(url, block_timeout, total_timeout)
    local http = require("socket.http")
    local socket = require("socket")
    local socket_url = require("socket.url")
    local socketutil = require("socketutil")

    for _i = 0, MAX_REDIRECTS do
        local parsed = socket_url.parse(url)
        if parsed.scheme ~= "https" then
            return nil, _("The download address is not secure.")
        end
        local chunks = {}
        socketutil:set_timeout(block_timeout, total_timeout)
        local ok, code, headers = pcall(function()
            return socket.skip(1, http.request{
                url = url,
                port = parsed.port or 443,
                method = "GET",
                headers = { ["Accept"] = "*/*", ["User-Agent"] = "focusline.koplugin" },
                sink = socketutil.table_sink(chunks),
                create = verifiedConnection,
                redirect = false, -- followed below, so that every hop is verified
            })
        end)
        socketutil:reset_timeout()

        if not ok or type(code) ~= "number" then
            logger.warn("focusline: request failed", url, code)
            -- A clock that is off makes every certificate look invalid, and
            -- often shows up as nothing more than a closed connection.
            return nil, _("Could not connect to GitHub. Check your internet connection, and that the date and time of your device are right.")
        end
        if code == 200 then
            return table.concat(chunks)
        end
        local location = code >= 300 and code < 400 and headers and headers.location
        if not location then
            logger.warn("focusline: request failed", url, code)
            if code == 403 or code == 429 then
                return nil, _("GitHub is refusing requests for now. Try again in an hour.")
            end
            return nil, T(_("GitHub answered with an error (%1)."), code)
        end
        url = socket_url.absolute(url, location)
    end
    return nil, _("GitHub redirected too many times.")
end

-- The newest published release: { version, notes, url, sha256 }.
function Updater.fetchLatest()
    local body, err = Updater._get(API_URL, 10, 30)
    if not body then
        return nil, err
    end
    local ok, data = pcall(require("json").decode, body)
    if not ok or type(data) ~= "table" or type(data.tag_name) ~= "string" or type(data.assets) ~= "table" then
        return nil, _("GitHub sent an answer Focusline does not understand.")
    end
    local release = {
        version = data.tag_name:gsub("^v", ""),
        notes = type(data.body) == "string" and data.body or "",
    }
    for _i, asset in ipairs(data.assets) do
        if asset.name == ZIP_NAME then
            local url = tostring(asset.browser_download_url)
            if url:sub(1, #DOWNLOAD_PREFIX) == DOWNLOAD_PREFIX then
                release.url = url
            end
            release.sha256 = tostring(asset.digest):match("^sha256:(%x+)$")
        end
    end
    return release
end

-- Installing ---------------------------------------------------------------

local function removeDir(dir)
    if lfs.attributes(dir, "mode") == "directory" then
        ffiutil.purgeDir(dir)
    end
end

-- Unpacks `zip_path` into `dest`, minus the zip's top folder.
local function unpack(zip_path, dest)
    local reader = require("ffi/archiver").Reader:new()
    if not reader:open(zip_path) then
        return nil, "cannot open zip"
    end
    local ok, err = true, nil
    for entry in reader:iterate() do
        if entry.mode == "file" then
            local rel = entry.path:sub(1, #ZIP_ROOT) == ZIP_ROOT and entry.path:sub(#ZIP_ROOT + 1)
            if not rel or rel == "" or rel:find("\\", 1, true) or ("/" .. rel .. "/"):find("/../", 1, true) then
                ok, err = nil, "unexpected path in zip: " .. entry.path
                break
            end
            local content = reader:extractToMemory(entry.path)
            if not content then
                ok, err = nil, reader.err or "cannot unpack " .. entry.path
                break
            end
            local path = dest .. "/" .. rel
            util.makePath(path:match("^(.*)/"))
            ok, err = Files.write(path, content)
            if not ok then
                break
            end
        end
    end
    err = err or reader.err
    reader:close()
    if err then
        return nil, err
    end
    return true
end

-- Whether every Lua file under `dir` at least compiles.
local function checkLuaFiles(dir)
    for name in lfs.dir(dir) do
        if name ~= "." and name ~= ".." then
            local path = dir .. "/" .. name
            if lfs.attributes(path, "mode") == "directory" then
                local ok, err = checkLuaFiles(path)
                if not ok then
                    return nil, err
                end
            elseif name:match("%.lua$") then
                local chunk, err = loadfile(path)
                if not chunk then
                    return nil, err
                end
            end
        end
    end
    return true
end

-- The edge images the reader imported live inside the plugin folder, so they
-- have to move along to the new one.
local function copyUserImports(from_root, to_root)
    local from, to = from_root .. "/" .. USER_IMPORTS, to_root .. "/" .. USER_IMPORTS
    if lfs.attributes(from, "mode") ~= "directory" then
        return true
    end
    util.makePath(to)
    for name in lfs.dir(from) do
        if lfs.attributes(from .. "/" .. name, "mode") == "file" then
            local ok, err = Files.copy(from .. "/" .. name, to .. "/" .. name)
            if not ok then
                return nil, err
            end
        end
    end
    return true
end

-- Fills `staging` with a complete, checked copy of the new version.
local function prepare(release, plugin_root, staging, zip_path, zip)
    local ok, err = Files.write(zip_path, zip)
    if ok then ok, err = util.makePath(staging) end
    if ok then ok, err = unpack(zip_path, staging) end
    if ok and lfs.attributes(staging .. "/main.lua", "mode") ~= "file" then
        ok, err = nil, "main.lua is missing"
    end
    if ok then ok, err = checkLuaFiles(staging) end
    if ok and readVersion(staging) ~= release.version then
        ok, err = nil, "the zip holds version " .. tostring(readVersion(staging))
    end
    if ok then ok, err = copyUserImports(plugin_root, staging) end
    return ok, err
end

function Updater.install(release, plugin_root)
    plugin_root = plugin_root:gsub("/+$", "")
    -- Replacing the folder would throw away a git checkout, or swap out a
    -- link rather than what it points to.
    if lfs.attributes(plugin_root .. "/.git") or lfs.symlinkattributes(plugin_root, "mode") == "link" then
        return nil, _("This is a development copy of Focusline. Update it with git instead.")
    end
    if not release.url or not release.sha256 then
        return nil, _("This release has no file Focusline can install.")
    end

    local zip, get_err = Updater._get(release.url, 15, 120)
    if not zip then
        return nil, get_err
    end
    if require("ffi/sha2").sha256(zip) ~= release.sha256:lower() then
        return nil, _("The downloaded file is damaged. Try again.")
    end

    -- Neither name ends in ".koplugin", so KOReader never loads them.
    local staging, backup, zip_path = plugin_root .. ".new", plugin_root .. ".old", plugin_root .. ".zip"
    removeDir(staging)
    removeDir(backup)
    local called, ok, err = pcall(prepare, release, plugin_root, staging, zip_path, zip)
    os.remove(zip_path)
    if not called then
        ok, err = nil, ok
    end
    if ok then
        ok, err = os.rename(plugin_root, backup)
        if ok then
            ok, err = os.rename(staging, plugin_root)
            if not ok then
                os.rename(backup, plugin_root)
            end
        end
    end
    if not ok then
        logger.warn("focusline: update failed", err)
        removeDir(staging)
        return nil, T(_("The update could not be installed, so nothing was changed.\n\n%1"), tostring(err))
    end
    removeDir(backup)
    Updater.installed_version = release.version
    return true
end

return Updater
