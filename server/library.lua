--- SERVER. The voice library: lines that are kept for good, with labels, so a line that was
--- paid for once can be used again on anyone, anywhere. Nothing here is ever thrown away to make
--- room. Live talk goes to the cache (cache.lua) and only comes here when staff press Keep.
---
--- library/<id>.mp3 is the sound. library/index.json holds the labels, and index.old.json is the
--- same list, written first, so a crash in the middle of a write cannot lose it.

Library = {}

local SCHEMA = 1
local EXT    = { ['audio/wav'] = 'wav', ['audio/mpeg'] = 'mp3', ['audio/ogg'] = 'ogg' }
local FIELDS = { 'who', 'type', 'mood', 'topic', 'area' }

local index    = { schema = SCHEMA, lines = {}, placed = {}, nextPlaced = 1 }
local readable = true          -- false: a list is there but cannot be read, so never write over it
local hot, hotOrder = {}, {}   -- the last few sounds as text, ready to send
local lastPick = {}            -- filter -> id, so the same line is not played twice in a row

local function pathFor(id, mime) return ('library/%s.%s'):format(id, EXT[mime] or 'bin') end

local function label(v)
    if type(v) ~= 'string' then return nil end
    v = v:gsub('[%c<>]', ' '):gsub('%s+', ' '):match('^%s*(.-)%s*$'):sub(1, 40)
    return v ~= '' and v or nil
end

local function save()
    if not readable then return false, 'the list on disk cannot be read' end
    local raw = json.encode(index)
    local ok, err = Files.write('library/index.old.json', raw)
    if ok then ok, err = Files.write('library/index.json', raw) end
    if not ok then print('[dps-voice] [WARN] library not saved: ' .. tostring(err)) end
    return ok, err
end

local function parse(raw)
    if not raw or raw == '' then return nil end
    local ok, t = pcall(json.decode, raw)
    if ok and type(t) == 'table' and t.schema == SCHEMA and type(t.lines) == 'table' then return t end
end

function Library.load()
    local a, b = Files.read('library/index.json'), Files.read('library/index.old.json')
    local t = parse(a) or parse(b)
    if t then
        index = { schema = SCHEMA, lines = {}, placed = {}, nextPlaced = tonumber(t.nextPlaced) or 1 }
        for id, l in pairs(t.lines) do index.lines[id] = l end
        for _, p in pairs(t.placed or {}) do index.placed[#index.placed + 1] = p end
    elseif a or b then
        readable = false
        print('[dps-voice] [WARN] library/index.json cannot be read. Nothing is written over it: put a good copy back and restart.')
    end
    local n, gone = 0, 0
    for id, l in pairs(index.lines) do
        n = n + 1
        if not Files.read(pathFor(id, l.mime)) then gone = gone + 1 end
    end
    print(('[dps-voice] library: %d lines kept, %d on peds%s'):format(n, #index.placed,
        gone > 0 and (', %d without their sound file'):format(gone) or ''))
end

--- Sound -----------------------------------------------------------------------------------

--- base64, mime. nil when the line is not here or its file is damaged.
function Library.audio(id)
    local l = index.lines[id]
    if not l then return nil end
    if hot[id] then return hot[id], l.mime end
    local data = Files.read(pathFor(id, l.mime))
    if not data or #data ~= l.bytes then return nil end
    hot[id] = Providers.base64(data)
    hotOrder[#hotOrder + 1] = id
    if #hotOrder > 40 then hot[table.remove(hotOrder, 1)] = nil end
    return hot[id], l.mime
end

--- The same line, by everything that changes its sound. Asked before anything is bought.
function Library.get(key)
    local id = Cache.hash(key)
    local l = index.lines[id]
    if not l or l.key ~= key then return nil end
    return Library.audio(id)
end

function Library.put(key, data, mime, info)
    local id = Cache.hash(key)
    local old = index.lines[id]
    if old and old.key ~= key then return nil, 'two lines share a name' end
    if not readable then return nil, 'the list on disk cannot be read' end
    local ok, err = Files.write(pathFor(id, mime), data)
    if not ok then return nil, err end
    local l = old or { made = os.time() }
    l.key, l.mime, l.bytes = key, mime, #data
    l.text, l.voice, l.provider, l.paid = info.text, info.voice, info.provider, info.paid and true or false
    for _, f in ipairs(FIELDS) do l[f] = l[f] or label(info[f]) end
    index.lines[id] = l
    hot[id] = nil
    ok, err = save()
    if not ok then return nil, err end
    return id
end

--- Labels and finding ------------------------------------------------------------------------

function Library.line(id) return index.lines[id] end

function Library.setLabels(id, new)
    local l = index.lines[id]
    if not l or type(new) ~= 'table' then return false, 'That line is gone' end
    for _, f in ipairs(FIELDS) do l[f] = label(new[f]) end
    return save()
end

local function view(id, l)
    return { id = id, kept = true, text = l.text, who = l.who, type = l.type, mood = l.mood, topic = l.topic,
             area = l.area, paid = l.paid, made = l.made }
end

--- Newest first.
function Library.list()
    local out = {}
    for id, l in pairs(index.lines) do out[#out + 1] = view(id, l) end
    table.sort(out, function(a, b) if a.made ~= b.made then return a.made > b.made end return a.id < b.id end)
    return out
end

--- Every label asked for must be in the line's own label: type = 'older' finds
--- "older New York man". Capitals do not matter.
function Library.find(want)
    local out = {}
    for id, l in pairs(index.lines) do
        local ok = true
        for _, f in ipairs(FIELDS) do
            local w = want[f]
            if w and not (l[f] or ''):lower():find(tostring(w):lower(), 1, true) then ok = false break end
        end
        if ok then out[#out + 1] = id end
    end
    table.sort(out)
    return out
end

--- One line that fits, not the one played last for the same question.
function Library.pick(want)
    local ids = Library.find(want)
    if #ids == 0 then return nil end
    local q = {}
    for i, f in ipairs(FIELDS) do q[i] = tostring(want[f] or '') end
    q = table.concat(q, '|'):lower()
    if #ids > 1 then
        for i, id in ipairs(ids) do if id == lastPick[q] then table.remove(ids, i) break end end
    end
    local id = ids[math.random(#ids)]
    lastPick[q] = id
    return id
end

--- The same words of the same person said another way: gone, now that there is a better one. A line that
--- is on a ped stays.
function Library.replaced(by)
    local new, gone = index.lines[by], {}
    if not new then return 0 end
    for id, l in pairs(index.lines) do
        if id ~= by and l.who == new.who and l.text == new.text then gone[id] = true end
    end
    for _, p in ipairs(index.placed) do gone[p.line] = nil end
    local n = 0
    for id in pairs(gone) do if Library.remove(id) then n = n + 1 end end
    return n
end

function Library.remove(id)
    local l = index.lines[id]
    if not l then return false, 'That line is gone' end
    index.lines[id] = nil
    for i = #index.placed, 1, -1 do if index.placed[i].line == id then table.remove(index.placed, i) end end
    local ok, err = save()
    if not ok then index.lines[id] = l return false, err end
    Files.remove(pathFor(id, l.mime))
    hot[id] = nil
    return true
end

--- Lines on peds -----------------------------------------------------------------------------

function Library.placed() return index.placed end

function Library.place(id, at)
    if not index.lines[id] then return nil, 'That line is gone' end
    if #index.placed >= Config.placed.max then return nil, ('No more than %d peds can have a line'):format(Config.placed.max) end
    local p = { id = index.nextPlaced, line = id, model = at.model, name = label(at.name), street = label(at.street), x = at.x, y = at.y, z = at.z }
    index.nextPlaced = p.id + 1
    index.placed[#index.placed + 1] = p
    local ok, err = save()
    if not ok then return nil, err end
    return p
end

function Library.unplace(pid)
    for i, p in ipairs(index.placed) do
        if p.id == pid then table.remove(index.placed, i) return save() end
    end
    return false, 'That one is gone'
end

Library.load()
