--- SERVER. Reading and writing files in this resource's own folders, shared by the cache
--- (cache.lua) and the library (library.lua).

Files = {}

local RES  = GetCurrentResourceName()
local ROOT = GetResourcePath(RES)

--- false when a folder cannot be written. A paid line that cannot be kept would be bought again
--- every time, so nothing is bought while this is false (see main.lua).
Files.ok = false

function Files.read(path)
    local f = io.open(ROOT .. '/' .. path, 'rb')
    if not f then return nil end
    local data = f:read('*a')
    f:close()
    return data
end

--- Write, then read the size back: a write that was refused or cut short counts as failed.
--- FXServer's sandbox refuses os.rename, so a tidy write-then-rename is not possible here.
function Files.write(path, data)
    local f = io.open(ROOT .. '/' .. path, 'wb')
    if f then
        f:write(data)
        f:close()
    else
        SaveResourceFile(RES, path, data, #data)
    end
    local check = Files.read(path)
    if not check then return false, 'cannot write ' .. path end
    if #check ~= #data then return false, ('short write: %d of %d bytes'):format(#check, #data) end
    return true
end

function Files.remove(path)
    pcall(os.remove, ROOT .. '/' .. path)
end

--- Git does not carry empty folders, so a fresh install can be without them. Said loudly at start.
function Files.check(dirs)
    local probe = 'sound\0check\255'
    Files.ok = true
    for _, dir in ipairs(dirs) do
        local path = dir .. '/.check'
        local ok = Files.write(path, probe) and Files.read(path) == probe
        Files.remove(path)
        if not ok then
            Files.ok = false
            print(('[dps-voice] [WARN] the folder "%s" is missing or cannot be written. Lines are not kept, so paid voices stay off. Make the folder and restart.'):format(dir))
        end
    end
    return Files.ok
end

Files.check({ 'cache', 'library' })
