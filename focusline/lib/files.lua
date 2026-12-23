--[[--
Writing and copying whole files, with errors reported. (KOReader's own
ffiutil.copyFile does not notice a full disk.)

Both return true, or nil and an error text.
--]]--

local Files = {}

function Files.write(path, content)
    local file, err = io.open(path, "wb")
    if not file then
        return nil, err
    end
    local ok, write_err = file:write(content)
    local closed, close_err = file:close()
    if not ok or not closed then
        os.remove(path)
        return nil, write_err or close_err
    end
    return true
end

function Files.copy(from, to)
    local file, err = io.open(from, "rb")
    if not file then
        return nil, err
    end
    local content, read_err = file:read("*a")
    file:close()
    if not content then
        return nil, read_err or "cannot read " .. from
    end
    return Files.write(to, content)
end

return Files
