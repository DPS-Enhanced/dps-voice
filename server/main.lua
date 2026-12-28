--- SERVER. Takes a line of text, gets audio for it once, and hands it to the players
--- who should hear it. Other scripts never see the provider or its address.

local inFlight   = 0
local queue      = {}
local lastAsk    = {}      -- player id -> os.time() of their last line
local minuteMark, minuteCount = 0, 0

local function log(fmt, ...)
    if Config.debug then print(('[dps-voice] ' .. fmt):format(...)) end
end

local function warn(fmt, ...)
    print(('[dps-voice] [WARN] ' .. fmt):format(...))
end

--- Limits -----------------------------------------------------------------

local function globalAllowed()
    local now = math.floor(os.time() / 60)
    if now ~= minuteMark then minuteMark, minuteCount = now, 0 end
    if minuteCount >= Config.globalPerMinute then return false end
    minuteCount = minuteCount + 1
    return true
end

local function playerAllowed(src)
    if not src or src == 0 then return true end           -- our own scripts are not rate limited
    local now = os.time()     -- wall time (os.clock is CPU time, so "3 seconds" was not 3 seconds)
    local last = lastAsk[src]
    if last and (now - last) < Config.perPlayerSeconds then return false end
    lastAsk[src] = now
    return true
end

--- PAID TALK BUDGET. Live talk with a named NPC is new text every time, so every sentence
--- costs money. Each player gets a number of paid characters a day; after that the NPC
--- answers in its free voice. Kept per licence, per day, across restarts.
local function payerKey(player)
    if not player or player == 0 then return nil end
    local id = GetPlayerIdentifierByType(player, 'license2') or GetPlayerIdentifierByType(player, 'license')
    if not id then return nil end
    return ('paid:%s:%s'):format(id, os.date('%Y%m%d'))
end

local function paidSpent(player)
    local key = payerKey(player)
    return key and (GetResourceKvpInt(key) or 0) or 0
end

local function paidRoom(player, chars)
    local cap = Config.paidTalk and Config.paidTalk.dailyCharsPerPlayer
    if not cap then return true end                       -- no budget set: no limit
    if not payerKey(player) then return false end         -- nobody to charge it to: free voice
    return paidSpent(player) + chars <= cap
end

local function paidCharge(player, chars)
    local key = payerKey(player)
    if key then SetResourceKvpInt(key, paidSpent(player) + chars) end
end

local function clean(text, fromPlayer)
    if type(text) ~= 'string' then return nil end
    text = text:gsub('%s+', ' '):gsub('^%s', ''):gsub('%s$', '')
    if text == '' then return nil end
    local cap = fromPlayer and Config.playerChars or Config.maxChars
    if #text > cap then text = text:sub(1, cap) end
    return text
end

--- Delivery ---------------------------------------------------------------

--- One line is a sound file of 50 to 300 KB. Sent as a latent event it goes out in slices, so
--- it never holds up the game traffic of the player who gets it.
local function deliver(target, payload)
    TriggerLatentClientEvent('dps-voice:play', target, Config.sendBytesPerSecond, payload)
end

--- Who hears it. targets = a player id, a list of ids, or nil for everyone near coords.
--- A line at a spot goes only to the players in range: on a full server the others would
--- download it just to throw it away.
function SendLine(payload, targets, coords)
    if targets then
        if type(targets) == 'table' then
            for _, id in ipairs(targets) do deliver(id, payload) end
        else
            deliver(targets, payload)
        end
        return
    end
    if coords then
        payload.coords = coords
        payload.range  = payload.range or Config.hearingRange
        local spot = vector3((coords.x or coords[1]) + 0.0, (coords.y or coords[2]) + 0.0, (coords.z or coords[3]) + 0.0)
        for _, id in ipairs(GetPlayers()) do
            local ped = GetPlayerPed(id)
            if ped ~= 0 and #(GetEntityCoords(ped) - spot) <= payload.range then
                deliver(tonumber(id), payload)
            end
        end
        return
    end
    deliver(-1, payload)
end

--- The work ---------------------------------------------------------------

local waiting = {}         -- key -> the job that is making that line now

--- Paid voices need the switch on AND a place to keep the line. A line that cannot be kept would
--- be bought again every time someone hears it.
local function paidAllowed() return Config.spendMoney and Files.ok end

--- A line we already have: the library first, then the cache.
local function stored(key)
    local b64, mime = Library.get(key)
    if b64 then return b64, mime end
    return Cache.get(key)
end

--- What a line is stored under. The tone is part of it: the same words said another way are another line.
local function lineKey(name, p, voice, text, how)
    if how and p and p.toneModel then return Cache.key(name, p.toneModel, voice, p.lang, ('[%s] %s'):format(how, text)) end
    return Cache.key(name, p and p.model, voice, p and p.lang, text)
end

--- The provider asked for, then the fallbacks, so Qwen3 and ElevenLabs catch each
--- other. A paid provider may be a fallback, but only while Config.spendMoney is
--- true; with it false the chain simply skips it and the line stays free or silent.
local function providerChain(wanted)
    local chain, seen = {}, {}
    local function add(name)
        local p = Config.providers[name]
        if not name or seen[name] or not p then return end
        if p.keyEnv and not paidAllowed() then return end
        seen[name] = true
        chain[#chain + 1] = name
    end
    add(wanted or Config.provider)
    for _, name in ipairs(Config.fallback or {}) do add(name) end
    return chain
end

local function pump()
    while inFlight < Config.maxConcurrent and #queue > 0 do
        local job = table.remove(queue, 1)
        inFlight = inFlight + 1

        local chain = job.only and { job.provider } or providerChain(job.provider)
        local step  = 0

        local function try()
            step = step + 1
            local name = chain[step]
            if not name then
                inFlight = inFlight - 1
                waiting[job.key] = nil
                warn('no provider could speak "%s"', job.text:sub(1, 40))
                if job.done then job.done(false) end
                return pump()
            end

            local p     = Config.providers[name]
            --- A fallback speaks in that NPC's own free voice, not the provider's default.
            --- (Four women used to turn into a man whenever the paid voice failed.)
            local voice = (name == job.provider and job.voice) or (not p.keyEnv and job.freeVoice) or p.voice
            Providers.speak(name, job.text, voice, function(data, mime, reason)
                if not data then
                    log('%s failed: %s', name, tostring(reason))
                    return try()
                end
                --- Store under the provider that actually answered, never the one asked
                --- for, so a fallback line is found again next time without a new call.
                local key  = lineKey(name, p, voice, job.text, job.how)
                local info = { provider = name, voice = voice, paid = p.keyEnv ~= nil, text = job.text, chat = job.chat,
                               who = job.who, type = job.type, mood = job.mood, topic = job.topic, area = job.area }
                --- A written line in the voice that was asked for is kept for good. A stand-in
                --- voice is not: the real one takes its place as soon as it answers.
                local kept
                if job.keep and name == job.provider then
                    local why
                    kept, why = Library.put(key, data, mime, info)
                    if not kept then warn('line not kept: %s', tostring(why)) end
                    if kept and job.replace then Library.replaced(kept) end
                end
                if not kept then Cache.put(key, data, mime, info) end
                inFlight = inFlight - 1
                waiting[job.key] = nil
                if job.payer and p.keyEnv then paidCharge(job.payer, #job.text) end
                local b64 = Providers.base64(data)
                for _, to in ipairs(job.to) do
                    SendLine({ audio = b64, mime = mime, volume = to.volume, range = to.range, who = to.who, talk = to.talk }, to.targets, to.coords)
                end
                log('%s spoke %d chars as %s (%d bytes, %s)', name, #job.text, voice, #data,
                    p.keyEnv and 'PAID' or 'free')
                if job.done then job.done(kept ~= nil) end
                pump()
            end, 1, job.how)
        end

        try()
    end
end

--- Public -----------------------------------------------------------------

--- Say a line. opts:
---   text      the words (required)
---   npc       a name in Config.namedVoices; that NPC's paid voice is used
---   conversation  true for live dialogue: uses that NPC's free voice, not the paid one
---   keep      true for a written line that comes round again: kept for good in the library
---   how       the tone, a few words: 'low gravelly voice, slow, calm threat'. Only for voices that can
---             (toneModel in the config); it is never read out and never shown
---   topic, mood, type, area   labels for the library. type and area come from
---             Config.voiceLabels when they are left out
---   role      'transit' | 'dispatch' | 'city' | 'shop'; a free announcer voice
---   voice     provider voice name or id; the provider default if left out
---   provider  'phonon' | 'qwen' | 'kokoro' | 'elevenlabs'; Config.provider if left out
---   targets   a player id or list of ids; nil means everyone
---   coords    vec3/table - only players within range hear it, quieter with distance
---   range     metres, Config.hearingRange if left out
---   volume    0.0 to 1.0
---   ped       { model, look }: the ped at coords who says it. His mouth moves and he looks at the player
---             `look`. Where that ped is not there or dead, nothing is heard
---   turn      wait for this person to finish, when that is not npc
---   payer     the player whose daily paid talk a live line counts for, when many hear it
---   src       the player who caused it, for rate limiting; 0 or nil for our own scripts
local function Say(opts)
    if type(opts) ~= 'table' then return false, 'opts must be a table' end
    local fromPlayer = opts.src and opts.src ~= 0
    local text = clean(opts.text, fromPlayer)
    if not text then return false, 'no text' end
    local talk = type(opts.ped) == 'table' and opts.ped.model
        and { model = opts.ped.model, look = opts.ped.look, live = true, secs = math.max(1.0, #text * Config.secondsPerChar) } or nil

    if not playerAllowed(opts.src) then return false, 'rate limited' end

    --- Who the paid characters of a live reply are charged to: the player who caused
    --- the line, or the one player it is spoken to.
    local payer = opts.payer or (fromPlayer and opts.src) or (type(opts.targets) == 'number' and opts.targets) or nil
    local freeVoice, freeTalk

    --- ROUTING. A named NPC listed in Config.namedVoices speaks with that voice and
    --- provider. Anything else - transit, dispatch, shops, background peds - is free
    --- and local. An explicit opts.provider still wins, for one-off tests.
    local provider, voice = opts.provider, opts.voice
    if not provider and opts.npc then
        local named = Config.namedVoices[opts.npc]
        if named then
            freeVoice = named.free
            --- Scripted lines (greetings, set lines) repeat, cache, and cost once: they
            --- get the paid voice. A conversation is novel text every time, so it gets
            --- the paid voice only while this player has paid characters left today,
            --- or not at all when Config.conversationFree is on.
            if opts.conversation and named.free and Config.conversationFree then
                provider = Config.provider
                voice    = voice or named.free
            else
                provider = named.provider
                voice    = voice or named.voice
                freeTalk = opts.conversation and named.free ~= nil
            end
        end
    end
    --- A role is the public-address case: tannoy announcements for transit, dispatch
    --- and the city. Flat and synthetic suits them, and it is free.
    if not provider and opts.role then
        local role = Config.roleVoices[opts.role]
        if role then
            provider = role.provider
            voice    = voice or role.voice
        end
    end
    provider = provider or Config.provider
    local p  = Config.providers[provider]
    voice    = voice or (p and p.voice)

    --- Already generated? Send it straight out and spend nothing. The cache lives on
    --- disk, so this holds across restarts.
    local how = clean(opts.how)
    local key = lineKey(provider, p, voice, text, how)
    local b64, mime = stored(key)
    if b64 then
        SendLine({ audio = b64, mime = mime, volume = opts.volume, range = opts.range, who = opts.turn or opts.npc, talk = talk },
             opts.targets, opts.coords)
        log('cache hit: %s as %s', provider, tostring(voice))
        return true
    end

    --- Not cached, so this would be bought now. Live talk past the player's daily budget
    --- (or with spending switched off) is said in the NPC's free voice instead.
    local chargeTo
    if freeTalk and p and p.keyEnv then
        if paidAllowed() and paidRoom(payer, #text) then
            chargeTo = payer
        else
            provider, voice = Config.provider, freeVoice
            p = Config.providers[provider]
            key = lineKey(provider, p, voice, text, how)
            b64, mime = stored(key)
            if b64 then
                SendLine({ audio = b64, mime = mime, volume = opts.volume, range = opts.range, who = opts.turn or opts.npc, talk = talk },
                     opts.targets, opts.coords)
                return true
            end
        end
    end

    --- Someone else asked for this very line and it is being made: share it, buy it once.
    local to = { targets = opts.targets, coords = opts.coords, range = opts.range, volume = opts.volume, who = opts.turn or opts.npc, talk = talk }
    if waiting[key] then
        waiting[key].to[#waiting[key].to + 1] = to
        return true
    end

    --- Only a line that needs generating counts against the shared limit. A cached line
    --- costs nothing, so a player repeating one can no longer use up everyone's minute.
    if not globalAllowed() then return false, 'server busy' end

    if #queue >= Config.queueMax then
        warn('queue full, dropped "%s"', text:sub(1, 40))
        return false, 'queue full'
    end

    local labels = opts.npc and Config.voiceLabels[opts.npc] or {}
    local job = {
        key = key, to = { to },
        text = text, voice = voice, provider = provider,
        freeVoice = freeVoice, payer = chargeTo, how = how,
        keep = opts.keep == true, chat = opts.conversation == true,
        who = opts.npc or opts.role, type = opts.type or labels.type, area = opts.area or labels.area,
        mood = opts.mood, topic = opts.topic,
    }
    waiting[key] = job
    queue[#queue + 1] = job
    pump()
    return true
end

exports('Say', Say)

--- Record written lines ahead of time: only the ones that are not in the library yet, one after
--- the other, and only in the voice that belongs to the person. Nobody hears it, live talk goes first.
--- lines = { { npc = , text = , topic = , mood = }, ... }. Returns how many lines and characters are new.
local recording = false
local later = {}   -- asked for while another batch was being recorded

local function record(lines)
    if recording then later[#later + 1] = lines return 0, 0 end
    local todo, seen, chars = {}, {}, 0
    for _, l in ipairs(type(lines) == 'table' and lines or {}) do
        local named, text = Config.namedVoices[l.npc], clean(l.text)
        local p = named and Config.providers[named.provider]
        if p and text and (not p.keyEnv or paidAllowed()) then
            local how = clean(l.how)
            local key = lineKey(named.provider, p, named.voice, text, how)
            if not seen[key] and not Library.get(key) then
                seen[key] = true
                local labels = Config.voiceLabels[l.npc] or {}
                todo[#todo + 1] = { key = key, to = {}, text = text, voice = named.voice, provider = named.provider, how = how, replace = l.replace == true,
                    keep = true, only = true, who = l.npc, type = labels.type, area = labels.area, mood = l.mood, topic = l.topic }
                chars = chars + #text
            end
        end
    end
    if #todo == 0 then return 0, 0 end
    recording = true
    print(('[dps-voice] recording %d new lines, %d characters'):format(#todo, chars))
    CreateThread(function()
        local made, bad = 0, 0
        for _, job in ipairs(todo) do
            while inFlight > 0 or #queue > 0 do Wait(250) end
            if not waiting[job.key] and not Library.get(job.key) then
                local result
                job.done = function(ok) result = ok end
                waiting[job.key] = job
                queue[#queue + 1] = job
                pump()
                while result == nil do Wait(100) end
                if result then made, bad = made + 1, 0 else bad = bad + 1 end
                if bad >= 3 then warn('recording stopped after three failures in a row') break end
            end
        end
        recording = false
        print(('[dps-voice] recorded %d of %d new lines'):format(made, #todo))
        while later[1] and not recording do record(table.remove(later, 1)) end
    end)
    return #todo, chars
end

exports('LibraryRecord', record)

--- (The open 'dps-voice:request' event is gone. Nothing used it, and it let any player's
--- game make the server speak any text in any voice. Scripts use the Say export.)

--- Console only. What one player has used of today's paid talk. voicebudget <player id>
RegisterCommand('voicebudget', function(src, args)
    if src ~= 0 then return end
    local cap = Config.paidTalk and Config.paidTalk.dailyCharsPerPlayer
    local id = tonumber(args[1])
    if not id then return print(('[dps-voice] paid talk budget: %s characters a player a day. voicebudget <player id>'):format(tostring(cap or 'none'))) end
    print(('[dps-voice] player %d has used %d of %s paid characters today'):format(id, paidSpent(id), tostring(cap or 'no limit')))
end, true)

--- Console only. Proves a provider end to end and reports what came back.
RegisterCommand('voicetest', function(src, args)
    if src ~= 0 then return end
    local provider = args[1] or Config.provider
    local voice    = args[2]
    local text     = table.concat(args, ' ', 3)
    if text == '' then text = 'Dispatch, this is a test of the voice system.' end

    local p = Config.providers[provider]
    if not p then return print(('[dps-voice] no provider called %s'):format(provider)) end

    print(('[dps-voice] asking %s for %d characters as %s ...')
        :format(provider, #text, voice or p.voice or '-'))
    Providers.speak(provider, text, voice, function(b64, mime, reason)
        if not b64 then return print(('[dps-voice] FAILED: %s'):format(tostring(reason))) end
        print(('[dps-voice] OK: %s, %d bytes, binary survived the HTTP call')
            :format(mime, #b64))
    end)
end, true)

--- Console only. Sends a line through the REAL path: routing, cache, queue and all.
--- voiceline <role|npc name> <text>   e.g.  voiceline transit Next station, Davis.
RegisterCommand('voiceline', function(src, args)
    if src ~= 0 then return end
    --- NPC names have spaces in them, so splitting on whitespace is wrong. Match the
    --- longest configured role or NPC name that starts the line, and treat the rest as
    --- the words to say. "El Guapo you want weight" resolves to the NPC, not to "El".
    local line = table.concat(args, ' ')

    --- "voiceline conv El Guapo ..." tests the conversation path, which should pick
    --- that NPC's free voice rather than their paid one.
    local asConversation = false
    if line:lower():sub(1, 5) == 'conv ' then
        asConversation, line = true, line:sub(6)
    end

    local who, text

    local roleHit = false
    for name in pairs(Config.roleVoices) do
        if line:lower():sub(1, #name) == name:lower() and (not who or #name > #who) then
            who, text, roleHit = name, line:sub(#name + 2), true
        end
    end
    for name in pairs(Config.namedVoices) do
        if line:lower():sub(1, #name) == name:lower() and (not who or #name > #who) then
            who, text, roleHit = name, line:sub(#name + 2), false
        end
    end

    if not who then
        who, text, roleHit = 'transit', line, true
    end
    if not text or text == '' then text = 'Next station, Davis.' end

    local opts = { text = text, conversation = asConversation }
    if roleHit then opts.role = who else opts.npc = who end

    local ok, why = Say(opts)
    print(('[dps-voice] voiceline: %s "%s" -> %s at %s UTC: %s')
        :format(opts.role and 'role' or 'npc', who, tostring(text):sub(1, 40),
                os.date('!%Y-%m-%d %H:%M:%S'), ok and 'accepted' or ('refused: ' .. tostring(why))))
end, true)

RegisterCommand('voicestats', function(src)
    if src ~= 0 then return end
    local c = Cache.stats()
    print(('[dps-voice] %d lines on disk, %.1f MB, %d of them paid for')
        :format(c.lines, c.bytes / 1048576, c.paidLines))
    print(('[dps-voice] %d paid generations ever, %d cache hits served, %d in flight, %d queued')
        :format(c.paidGenerations, c.hits, inFlight, #queue))
end, true)

--- Forget every cached line for one voice, so changing an NPC's voice in config cannot
--- keep playing the old one. voiceforget <voice id or name>
RegisterCommand('voiceforget', function(src, args)
    if src ~= 0 then return end
    local voice = args[1]
    if not voice then return print('[dps-voice] voiceforget <voice id or name>') end
    print(('[dps-voice] forgot %d cached lines for %s'):format(Cache.forgetVoice(voice), voice))
end, true)

AddEventHandler('playerDropped', function()
    lastAsk[source] = nil
end)
