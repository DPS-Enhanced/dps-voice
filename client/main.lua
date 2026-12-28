--- CLIENT. Receives audio as text from the server and plays it through the NUI page.
--- The provider and its address never reach here.

local ready = false

RegisterNUICallback('ready', function(_, cb)
    ready = true
    cb({})
end)

local heard, count = {}, 0   -- the lines that play or wait for their turn: id -> { at, range, volume, till, wall }

--- The player's own sound setting in the game menu, 0 to 10.
local function gameVolume()
    local v = GetProfileSetting(300)
    return type(v) == 'number' and v >= 0 and v <= 10 and v / 10 or 1.0
end

local function placeOf(l, look)
    local volume = l.volume * gameVolume()
    if not l.at then return { volume = volume * Config.sound.level, side = 0.0, tone = 16000, room = 0.0 } end
    local ped = PlayerPedId()
    local me, cam = GetEntityCoords(ped), math.rad(GetGameplayCamRot(2).z)
    local to = l.at - me
    local flat = math.max(0.1, math.sqrt(to.x * to.x + to.y * to.y))
    local side = (to.x * math.cos(cam) + to.y * math.sin(cam)) / flat
    if look and #to > 2.0 then
        -- the map only: people and cars do not block a voice
        local ray = StartExpensiveSynchronousShapeTestLosProbe(me.x, me.y, me.z + 0.6, l.at.x, l.at.y, l.at.z + 0.6, 1, ped, 4)
        local _, hit = GetShapeTestResult(ray)
        l.wall = hit == 1 or hit == true
    end
    return SoundPlace(#to, side, l.wall, GetInteriorFromEntity(ped) ~= 0, l.range, volume)
end

--- While somebody talks, the sound follows the player around.
local following = false
local function follow()
    if following then return end
    following = true
    CreateThread(function()
        local turn = 0
        while next(heard) do
            Wait(100)
            turn = turn + 1
            local places, now = {}, GetGameTimer()
            for id, l in pairs(heard) do
                if now > l.till then heard[id] = nil else places[tostring(id)] = placeOf(l, turn % 4 == 0) end
            end
            if next(places) then SendNUIMessage({ action = 'move', places = places }) end
        end
        following = false
    end)
end

RegisterNUICallback('ended', function(d, cb)
    if d and d.id then heard[tonumber(d.id)] = nil end
    cb({})
end)

RegisterNetEvent('dps-voice:play', function(payload)
    if type(payload) ~= 'table' or not payload.audio then return end

    local t, c = payload.talk, payload.coords
    local at = c and vector3((c.x or c[1]) + 0.0, (c.y or c[2]) + 0.0, (c.z or c[3]) + 0.0) or nil
    if t and t.live and at and not PedAt(t.model, at) then return end

    local line = { at = at, range = payload.range or Config.hearingRange, volume = payload.volume or 1.0, till = GetGameTimer() + 60000 }
    if at and #(GetEntityCoords(PlayerPedId()) - at) > line.range then return end

    count = count + 1
    heard[count] = line
    SendNUIMessage({
        action = 'play',
        id     = count,
        mime   = payload.mime or 'audio/wav',
        audio  = payload.audio,
        place  = placeOf(line, true),
        who    = payload.who,
    })
    follow()
    if t and c then MovePlacedMouth(t, c) end
end)

-- (VoiceSay and the open server event it used are gone: nothing called them.)
