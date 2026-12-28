--- SERVER. The library for staff tools and other scripts, and the peds that have a line of
--- their own. The server decides when such a ped speaks, so everyone near hears the same line at
--- the same moment.

local rest  = {}   -- placed id -> when it may speak again
local asked = {}   -- player -> when they last asked for the list

local function publicList()
    local out = {}
    for i, p in ipairs(Library.placed()) do out[i] = { id = p.id, model = p.model, x = p.x, y = p.y, z = p.z } end
    return out
end

local function tellAll() TriggerClientEvent('dps-voice:placed', -1, publicList()) end

RegisterNetEvent('dps-voice:placedAsk', function()
    local src, now = source, os.time()
    if asked[src] and now - asked[src] < 10 then return end
    asked[src] = now
    TriggerClientEvent('dps-voice:placed', src, publicList())
end)

AddEventHandler('playerDropped', function() asked[source] = nil end)

--- About how long a line takes to say, for the moving mouth.
local function seconds(text) return math.max(1.0, #text * Config.secondsPerChar) end

local function speak(p)
    local l = Library.line(p.line)
    local b64, mime = Library.audio(p.line)
    if not l or not b64 then return false end
    SendLine({ audio = b64, mime = mime, talk = { model = p.model, secs = seconds(l.text) } }, nil, { x = p.x, y = p.y, z = p.z })
    return true
end

--- A player's game says it stands by one of these peds. The server checks that itself.
RegisterNetEvent('dps-voice:near', function(pid)
    local src, now = source, os.time()
    if type(pid) ~= 'number' or (rest[pid] or 0) > now then return end
    for _, p in ipairs(Library.placed()) do
        if p.id == pid then
            local ped = GetPlayerPed(src)
            if ped == 0 or #(GetEntityCoords(ped) - vector3(p.x, p.y, p.z)) > Config.placed.near + 3.0 then return end
            rest[pid] = now + Config.placed.restSeconds
            speak(p)
            return
        end
    end
end)

--- For staff tools (DPS Studio). The script that calls these checks who may use them.

exports('LibraryList', function()
    local out = { lines = Library.list(), chat = Cache.list(), placed = {} }
    for i, p in ipairs(Library.placed()) do
        local l = Library.line(p.line)
        out.placed[i] = { id = p.id, line = p.line, name = p.name, street = p.street, x = p.x, y = p.y, z = p.z, text = l and l.text, who = l and l.who }
    end
    return out
end)

--- Play one stored line to one player.
exports('LibraryPlay', function(id, target)
    local b64, mime = Library.audio(id)
    if not b64 then b64, mime = Cache.audio(id) end
    if not b64 then return false, 'The sound file of that line is gone' end
    SendLine({ audio = b64, mime = mime }, target)
    return true
end)

--- Keep a line of live talk for good.
exports('LibraryKeep', function(id)
    local e, data = Cache.raw(id)
    if not e or not data then return false, 'That line is gone' end
    local kept, err = Library.put(e.key, data, e.mime, e)
    return kept ~= nil, err
end)

exports('LibraryLabels', function(id, labels) return Library.setLabels(id, labels) end)

exports('LibraryRemove', function(id)
    local ok, err = Library.remove(id)
    if ok then tellAll() end
    return ok, err
end)

exports('LibraryPlace', function(id, at)
    if type(at) ~= 'table' then return false, 'No ped' end
    for _, k in ipairs({ 'model', 'x', 'y', 'z' }) do
        if type(at[k]) ~= 'number' or at[k] ~= at[k] then return false, 'No ped' end
    end
    local p, err = Library.place(id, at)
    if not p then return false, err end
    tellAll()
    rest[p.id] = os.time() + 10
    speak(p)
    return true
end)

exports('LibraryUnplace', function(pid)
    local ok, err = Library.unplace(pid)
    if ok then tellAll() end
    return ok, err
end)

--- For any script. Plays a line we already own, or returns false: it never buys one.
---   who, type, mood, topic, area   what the line must be, all optional, at least one
---   targets, coords, range, volume as in Say
--- exports['dps-voice']:SayKept({ topic = 'greeting', type = 'older', area = 'Little Italy', coords = spot })
exports('SayKept', function(opts)
    if type(opts) ~= 'table' or not (opts.who or opts.type or opts.mood or opts.topic or opts.area) then return false, 'say what kind of line' end
    if not opts.targets and not opts.coords then return false, 'say who hears it' end
    local id = Library.pick(opts)
    if not id then return false, 'no such line yet' end
    local b64, mime = Library.audio(id)
    if not b64 then return false, 'its sound file is gone' end
    SendLine({ audio = b64, mime = mime, volume = opts.volume, range = opts.range }, opts.targets, opts.coords)
    return true, Library.line(id).text
end)
