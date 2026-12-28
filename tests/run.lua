-- lua5.4 tests/run.lua   from the resource folder. Uses a throwaway folder given as the first argument.
local ROOT = assert(arg[1], 'give a temporary folder that has cache/ and library/ in it')
local n, fails, clients, made = 0, 0, {}, {}
local function check(name, ok) n = n + 1 if not ok then fails = fails + 1 print('FAILED: ' .. name) end end

-- the game, small
local function dump(v)
    if type(v) ~= 'table' then return type(v) == 'string' and ('%q'):format(v) or tostring(v) end
    local o = {} for k, x in pairs(v) do o[#o + 1] = '[' .. dump(k) .. ']=' .. dump(x) end
    return '{' .. table.concat(o, ',') .. '}'
end
json = { encode = dump, decode = function(s) return assert(load('return ' .. s))() end }
local handlers, exported, convar = {}, {}, { dps_voice_spend = 'true' }
exports = setmetatable({}, { __call = function(_, name, fn) exported[name] = fn end })
GetCurrentResourceName = function() return 'dps-voice' end
GetResourcePath = function() return ROOT end
SaveResourceFile = function() return false end
GetConvar = function(k, d) return convar[k] or d end
vector3 = function(x, y, z) return setmetatable({ x = x, y = y, z = z }, { __sub = function(a, b) return vector3(a.x - b.x, a.y - b.y, a.z - b.z) end, __len = function(a) return math.floor((a.x ^ 2 + a.y ^ 2 + a.z ^ 2) ^ 0.5 * 100) / 100 end }) end
CreateThread, SetTimeout, Wait = function() end, function() end, function() end
AddEventHandler = function() end
RegisterNetEvent = function(name, fn) handlers[name] = fn end
RegisterCommand = function() end
TriggerClientEvent = function() end
TriggerLatentClientEvent = function(_, target, _, p) clients[#clients + 1] = { target = target, audio = p.audio, talk = p.talk } end
local where = { [1] = vector3(0, 0, 0), [2] = vector3(5, 0, 0), [3] = vector3(500, 0, 0) }
GetPlayers = function() return { '1', '2', '3' } end
GetPlayerPed = function(id) return tonumber(id) end
GetEntityCoords = function(p) return where[p] end
local kvp = {} GetResourceKvpInt = function(k) return kvp[k] or 0 end SetResourceKvpInt = function(k, v) kvp[k] = v end
GetPlayerIdentifierByType = function(p) return 'player' .. p end

local pending
local function start()
    Providers = { base64 = function(d) return 'b64:' .. d end, speak = function(name, text, voice, cb, _, how) made[#made + 1] = { name = name, text = text, how = how } pending = function() cb('sound of ' .. text, 'audio/mpeg') end end }
    dofile('config.lua') Config.debug = false
    for _, f in ipairs({ 'files', 'cache', 'library', 'main', 'placed' }) do dofile('server/' .. f .. '.lua') end
end
local function answer() local p = pending pending = nil p() end
local Say = function(o) return exported.Say(o) end

start()
check('the folders can be written', Files.ok)
Say({ npc = 'Sal Fontana', text = 'Eat something.', targets = 1, keep = true, topic = 'greeting' })
Say({ npc = 'Sal Fontana', text = 'Eat something.', targets = 2, keep = true, topic = 'greeting' })
answer()
check('two who want the same new line share one purchase', #made == 1 and #clients == 2)
local l = Library.list()
check('a written line is in the library with its labels', #l == 1 and l[1].who == 'Sal Fontana' and l[1].topic == 'greeting' and l[1].area == 'Little Italy' and l[1].type:find('Italian') and l[1].paid)
check('a written line is not charged to a player', next(kvp) == nil)
Say({ npc = 'Sal Fontana', text = 'I know a guy.', targets = 1, conversation = true }) answer()
check('live talk is not kept, but shows as live talk', #Library.list() == 1 and #Cache.list() == 1 and Cache.list()[1].who == 'Sal Fontana')
check('live talk is charged to the player', next(kvp) ~= nil)
local before = #made
check('staff keep a line of live talk', exported.LibraryKeep(Cache.list()[1].id) and #Library.list() == 2)
Cache.save()

start()
check('kept lines are there after a restart', #Library.list() == 2)
Say({ npc = 'Sal Fontana', text = 'Eat something.', targets = 1, keep = true })
check('and cost nothing', #made == before)
Config.cacheEntries = 0
Cache.put('x|y', 'zz', 'audio/mpeg', {})
check('a full cache never touches the library', #Library.list() == 2 and Library.audio(Library.find({ topic = 'greeting' })[1]) ~= nil)

clients = {}
check('a script gets a line that fits', exported.SayKept({ topic = 'greeting', type = 'ITALIAN', coords = vector3(0, 0, 0) }))
check('only players near hear it', #clients == 2)
check('a script is told when there is none, and nothing is bought', not exported.SayKept({ topic = 'weather', targets = 1 }) and #made == before)
check('a script must say what it wants', not exported.SayKept({ targets = 1 }))
local a, b = Library.pick({ who = 'sal' }), Library.pick({ who = 'sal' })
check('not the same line twice in a row', a ~= b)

local id = Library.find({ topic = 'greeting' })[1]
check('labels can be changed', Library.setLabels(id, { who = 'Sal Fontana', mood = ' <warm> ', topic = 'hello' }) and Library.line(id).mood == 'warm' and Library.line(id).area == nil)
clients = {}
check('a line goes on a ped, who says it at once', exported.LibraryPlace(id, { model = 7, x = 0.0, y = 0.0, z = 0.0 }) and #clients == 2 and clients[1].talk.model == 7)
check('a ped needs a real place', not exported.LibraryPlace(id, { model = 7, x = 0 / 0, y = 0.0, z = 0.0 }))
local now = os.time() os.time = function() return now + 60 end
clients = {} source = 3 handlers['dps-voice:near'](1)
check('a player who is far away cannot make them talk', #clients == 0)
source = 1 handlers['dps-voice:near'](1) handlers['dps-voice:near'](1)
check('they talk once, then rest', #clients == 2)
start()
check('a ped keeps its line after a restart', #Library.placed() == 1)
check('removing a line takes it off the ped too', exported.LibraryRemove(id) and #Library.placed() == 0 and #Library.list() == 1)

-- recording ahead of time
do
    local run
    CreateThread = function(fn) run = coroutine.wrap(fn) end
    Wait = function() coroutine.yield() end
    made, clients = {}, {}
    local want = { { npc = 'Aldo Marchetti', text = 'Sit.', topic = 'who', mood = 'stranger' }, { npc = 'Aldo Marchetti', text = 'Sit.' }, { npc = 'Aldo Marchetti', text = 'Go home.', topic = 'bye' }, { npc = 'Nobody', text = 'Hm.' } }
    local count, chars = exported.LibraryRecord(want)
    check('only new lines of people with a voice are recorded', count == 2 and chars == 12)
    run() answer() run() run() answer() run()
    check('recorded lines are kept and nobody heard them', #Library.find({ who = 'Aldo' }) == 2 and #clients == 0 and #made == 2)
    clients = {}
    Say({ npc = 'Aldo Marchetti', text = 'Sit.', keep = true, coords = vector3(0, 0, 0), range = 10.0, turn = 'Paulie Greco', ped = { model = 7, look = 2 } })
    check('a ped who says a line gets his mouth and eyes', #clients == 2 and clients[1].talk.model == 7 and clients[1].talk.look == 2 and clients[1].talk.live)
    check('a second time costs nothing', exported.LibraryRecord(want) == 0)
    made = {}
    local toned = { { npc = 'Aldo Marchetti', text = 'Sit.', how = 'low, tired' } }
    check('another tone is another line', exported.LibraryRecord(toned) == 1)
    run() answer() run()
    check('the tone goes with it, and is not in the words', made[1].how == 'low, tired' and made[1].text == 'Sit.')
    check('a toned line is recorded once', exported.LibraryRecord(toned) == 0)
    local again = { { npc = 'Aldo Marchetti', text = 'Sit.', how = 'loud', replace = true } }
    exported.LibraryRecord(again)
    local first = run
    exported.LibraryRecord({ { npc = 'Aldo Marchetti', text = 'Later.' } })
    first() answer() first()
    check('a batch asked for meanwhile comes after it', run ~= first)
    run() answer() run()
    local sit = 0 for _, x in ipairs(Library.list()) do if x.text == 'Sit.' then sit = sit + 1 end end
    check('a new tone takes the place of the old ones', sit == 1)
    CreateThread, Wait = function() end, function() end
    for _, x in ipairs(Library.find({ who = 'Aldo' })) do Library.remove(x) end
end

local f = io.open(ROOT .. '/library/index.json', 'wb') f:write('{ broken') f:close()
json.decode = function(s) local fn = load('return ' .. s) if not fn then error('bad') end return fn() end
start()
check('a half written list is read from its copy', #Library.list() == 1)
for _, p in ipairs({ 'index.json', 'index.old.json' }) do local g = io.open(ROOT .. '/library/' .. p, 'wb') g:write('{ broken') g:close() end
start()
check('an unreadable list is never written over', not Library.put('a|b', 'x', 'audio/mpeg', {}) and Files.read('library/index.json') == '{ broken')
ROOT = ROOT .. '/nowhere'
start()
made = {} Say({ npc = 'Sal Fontana', text = 'Not kept.', targets = 1, keep = true })
local paid = false for _, m in ipairs(made) do if m.name == 'elevenlabs' then paid = true end end
check('nothing is bought when it cannot be saved', not Files.ok and not paid)

dofile('client/sound.lua')
local close, off, wall, gone = SoundPlace(1.0, 1, false, false, 22.0, 1.0), SoundPlace(15.0, 1, false, false, 22.0, 1.0), SoundPlace(15.0, 1, true, false, 22.0, 1.0), SoundPlace(30.0, 1, false, false, 22.0, 1.0)
check('a voice gets softer and duller with distance', close.volume == Config.sound.level and off.volume < close.volume * 0.4 and off.tone < close.tone)
check('a wall takes most of it away', wall.volume < off.volume and wall.tone < off.tone)
check('nothing is heard out of range', gone.volume == 0)
check('a voice comes from its side, less so close by', off.side > close.side and off.side <= 0.7)

print(('%d checks, %s'):format(n, fails == 0 and 'ALL PASS' or (fails .. ' FAILED')))
os.exit(fails == 0 and 0 or 1)
