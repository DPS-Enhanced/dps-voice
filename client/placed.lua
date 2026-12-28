--- CLIENT. Peds that were given a line. This only says "I am standing by one": the server checks
--- it, picks the moment, and everyone near hears the same thing.

local list, tried = {}, {}

RegisterNetEvent('dps-voice:placed', function(l) list = type(l) == 'table' and l or {} end)

--- The living ped of that model by the spot, or nil. No ped there, no voice from thin air.
function PedAt(model, spot)
    local best, bestD
    for _, ped in ipairs(GetGamePool('CPed')) do
        if GetEntityModel(ped) & 0xFFFFFFFF == model & 0xFFFFFFFF and not IsPedAPlayer(ped) and not IsPedDeadOrDying(ped, true) then
            local d = #(GetEntityCoords(ped) - spot)
            if d < 2.5 and (not bestD or d < bestD) then best, bestD = ped, d end
        end
    end
    return best
end

--- The mouth moves for as long as the line lasts.
function MovePlacedMouth(talk, c)
    CreateThread(function()
        local ped = PedAt(talk.model, vector3(c.x + 0.0, c.y + 0.0, c.z + 0.0))
        if not ped then return end
        local dict = 'mp_facial'
        RequestAnimDict(dict)
        local till = GetGameTimer() + 2000
        while not HasAnimDictLoaded(dict) do
            if GetGameTimer() > till then return end
            Wait(50)
        end
        local other = talk.look and GetPlayerFromServerId(talk.look) or -1
        if other ~= -1 then TaskLookAtEntity(ped, GetPlayerPed(other), math.floor((talk.secs or 2) * 1000) + 1500, 2048, 3) end
        PlayFacialAnim(ped, 'mic_chatter', dict)
        Wait(math.floor((talk.secs or 2) * 1000))
        if DoesEntityExist(ped) then PlayFacialAnim(ped, 'mic_chatter_off', dict) end
        RemoveAnimDict(dict)
    end)
end

CreateThread(function()
    Wait(5000)
    TriggerServerEvent('dps-voice:placedAsk')
    while true do
        local wait = 3000
        if #list > 0 then
            local me, now = GetEntityCoords(PlayerPedId()), GetGameTimer()
            for _, p in ipairs(list) do
                local spot = vector3(p.x, p.y, p.z)
                local d = #(me - spot)
                if d < 40.0 then wait = 500 end
                if d <= Config.placed.near and (tried[p.id] or 0) < now and PedAt(p.model, spot) then
                    tried[p.id] = now + 15000
                    TriggerServerEvent('dps-voice:near', p.id)
                end
            end
        end
        Wait(wait)
    end
end)
