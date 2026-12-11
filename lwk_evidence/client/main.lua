--[[
    lwk_evidence — client. An officer on duty's game watches what happens around them: a gun fired (casings), someone
    hit (blood), the car they're chasing crashing (glass and paint) or throwing something out. The server ties it to
    whoever did it. E picks evidence up, you carry it, E at the back of an emergency vehicle bags it. At night a
    flashlight makes it glint. Tests ▸ GSR swab on c3r's E menu swabs someone's hands. BY LWK DEVELOPMENT
]]

local Items = {}  -- [id] = { id, kind, pos, h, label, holder } (the server's, without who it ties to)
local Live = {}   -- [id] = object in this game, or { decal = n } (blood)
local held = nil  -- { id, kind, obj }: what I carry
local near, boot = nil, nil -- the item E picks up; the vehicle E bags at
local pursuing = false
local Armed = {}  -- peds near me with a gun out (refreshed twice a second)

-- Not in the native docs (game data; UNVERIFIED in game)
local PICK = { dict = 'pickup_object', name = 'pickup_low', ms = 1200 }
local BAG = { dict = 'pickup_object', name = 'putdown_low', ms = 1500 }
local SWAB = { dict = 'mp_common', name = 'givetake1_a', ms = 1500 }
-- weapon groups that throw out casings or shells: pistol, SMG, rifle, MG, shotgun, sniper (unsigned)
local CASINGS = { [416676503] = true, [3337201093] = true, [970310034] = true, [1159398588] = true, [860033945] = true, [3082541095] = true }
local HAND = 57005 -- SKEL_R_Hand
local UNARMED = `WEAPON_UNARMED`

local function log(...) if Config.Debug then print('[lwk_evidence]', ...) end end
local function card(id, kind, title, text, ms) pcall(function() exports.c3r:prompt(id, kind, title, text, ms) end) end
local function patrol() return LocalPlayer.state.c3rDuty == true and LocalPlayer.state.c3rService == 'police' end
local function v(p) return { x = p.x, y = p.y, z = p.z } end
local function street_at(p) return GetStreetNameFromHashKey((GetStreetNameAtCoord(p.x, p.y, p.z))) end

local function key_name(cmd, fallback)
    local s = GetControlInstructionalButton(0, (GetHashKey(cmd) | 0x80000000) & 0xFFFFFFFF, true)
    return type(s) == 'string' and s:match('^t_(.+)$') or fallback
end

local function load_model(model)
    local h = type(model) == 'string' and GetHashKey(model)
    if not h or not IsModelInCdimage(h) then return log('no such model', model) end
    RequestModel(h)
    local deadline = GetGameTimer() + 5000
    while not HasModelLoaded(h) do
        if GetGameTimer() > deadline then return nil end
        Wait(0)
    end
    return h
end

local function anim(a) -- (its own thread: the dictionary loads)
    CreateThread(function()
        RequestAnimDict(a.dict)
        local deadline = GetGameTimer() + 1000
        while not HasAnimDictLoaded(a.dict) and GetGameTimer() < deadline do Wait(0) end
        TaskPlayAnim(PlayerPedId(), a.dict, a.name, 8.0, -8.0, a.ms, 0, 0.0, false, false, false)
    end)
end

-- the ground under a spot (falls back to the spot itself)
local function ground(x, y, z)
    local ok, gz = GetGroundZFor_3dCoord(x, y, z + 1.0, false)
    return { x = x, y = y, z = ok and gz or z }
end

-- ─── evidence in this game ───────────────────────────────────────────────────
local function despawn(id)
    local o = Live[id]
    Live[id] = nil
    if type(o) == 'table' then RemoveDecal(o.decal)
    elseif o and o ~= 0 and DoesEntityExist(o) then DeleteEntity(o) end
end

local function spawn(it)
    local k = Config.Kinds[it.kind]
    if k and k.decal then
        -- facing down onto the ground, turned to the item's heading. UNVERIFIED in game: timeout -1 as "until removed"
        -- (the docs give no unit) and colour coefficients 1.0 as the decal's own red.
        local r = math.rad(it.h or 0.0)
        Live[it.id] = { decal = AddDecal(k.decal, it.pos.x, it.pos.y, it.pos.z + 0.1, 0.0, 0.0, -1.0, math.cos(r), math.sin(r), 0.0,
            0.8, 0.8, 1.0, 1.0, 1.0, 1.0, -1.0, false, false, false) }
        return
    end
    if not k or not k.model then return end
    Live[it.id] = 0 -- (loading)
    local h = load_model(k.model)
    if not h or Items[it.id] ~= it or Live[it.id] ~= 0 then if Live[it.id] == 0 then Live[it.id] = nil end return end
    local o = CreateObjectNoOffset(h, it.pos.x, it.pos.y, it.pos.z, false, false, false)
    SetModelAsNoLongerNeeded(h)
    SetEntityHeading(o, it.h or 0.0)
    PlaceObjectOnGroundProperly(o)
    FreezeEntityPosition(o, true)
    SetEntityCollision(o, false, false)
    Live[it.id] = o
end

CreateThread(function()
    TriggerServerEvent('lwk_evidence:sync')
    while true do
        local pos, todo = GetEntityCoords(PlayerPedId()), {}
        for id, it in pairs(Items) do
            local d = it.pos and Evidence.dist(it.pos, pos)
            if d and d < Config.DrawDistance and not Live[id] then todo[#todo + 1] = it
            elseif (not d or d > Config.DrawDistance + 20.0) and Live[id] then despawn(id) end
        end
        for id in pairs(Live) do if not Items[id] or not Items[id].pos then despawn(id) end end
        for _, it in ipairs(todo) do if Items[it.id] == it and not Live[it.id] then spawn(it) end end
        Wait(500)
    end
end)

RegisterNetEvent('lwk_evidence:all', function(all)
    for id in pairs(Live) do despawn(id) end
    Items = {}
    for _, it in pairs(type(all) == 'table' and all or {}) do Items[it.id] = it end
end)

RegisterNetEvent('lwk_evidence:set', function(id, it)
    if Items[id] and Items[id] ~= it then despawn(id) end
    Items[id] = it
end)

RegisterNetEvent('lwk_evidence:card', function(title, text) card('evidence', 'info', tostring(title), tostring(text), 8000) end)

-- ─── what I carry ────────────────────────────────────────────────────────────
local function let_go()
    if held and held.obj and DoesEntityExist(held.obj) then DeleteEntity(held.obj) end
    held = nil
    card('evidence_held', nil)
end

RegisterNetEvent('lwk_evidence:held', function(id, kind)
    let_go()
    if not id then return end
    held = { id = id, kind = kind }
    local k = Config.Kinds[kind]
    card('evidence_held', 'info', 'Carrying evidence', 'Bag it at the back of an emergency vehicle.')
    if not (k and k.hand) then return end
    CreateThread(function()
        local h = load_model(k.hand)
        if not h or not held or held.id ~= id then return end
        local ped = PlayerPedId()
        local p = GetEntityCoords(ped)
        local o = CreateObjectNoOffset(h, p.x, p.y, p.z, false, false, false)
        SetModelAsNoLongerNeeded(h)
        SetEntityCollision(o, false, false)
        AttachEntityToEntity(o, ped, GetPedBoneIndex(ped, HAND), 0.12, 0.02, -0.02, 0.0, 0.0, 0.0, true, true, false, false, 2, true)
        if held and held.id == id then held.obj = o else DeleteEntity(o) end
    end)
end)

-- ─── watching: shots, people hit ─────────────────────────────────────────────
local Health, LastHit, LastShot = {}, {}, {}

-- who a ped is to the server: a player's server id, or a networked ped's net id (a ped only this game has: nobody)
local function ids(ped)
    if IsPedAPlayer(ped) then return GetPlayerServerId(NetworkGetPlayerIndexFromPed(ped)), nil end
    if NetworkGetEntityIsNetworked(ped) then return nil, PedToNet(ped) end
end

CreateThread(function()
    while true do
        local list = {}
        if patrol() then
            local me = PlayerPedId()
            local pos = GetEntityCoords(me)
            local alive = {}
            for _, ped in ipairs(GetGamePool('CPed')) do
                if IsPedHuman(ped) and #(GetEntityCoords(ped) - pos) < 60.0 then
                    alive[ped] = true
                    if IsPedArmed(ped, 4) then list[#list + 1] = ped end -- (4: a gun)
                    local hp, was = GetEntityHealth(ped), Health[ped]
                    Health[ped] = hp
                    -- 2: any weapon; 1: any melee. Fists and melee leave no blood (a brawl would leave a splat every 15 s)
                    local hurt = was and hp < was - 4
                    local bled = hurt and HasEntityBeenDamagedByWeapon(ped, 0, 2) and not HasEntityBeenDamagedByWeapon(ped, 0, 1)
                        and not HasEntityBeenDamagedByWeapon(ped, UNARMED, 0)
                    if hurt then ClearEntityLastWeaponDamage(ped) end -- (always: a punch's flag mustn't hide a later shot)
                    if bled then
                        if GetGameTimer() - (LastHit[ped] or 0) > 15000 then
                            local pid, net = ids(ped)
                            if pid or net then
                                LastHit[ped] = GetGameTimer()
                                local p = GetEntityCoords(ped)
                                local g = ground(p.x, p.y, p.z)
                                TriggerServerEvent('lwk_evidence:hit', g, pid, net, street_at(p))
                            end
                        end
                    end
                end
            end
            for ped in pairs(Health) do if not alive[ped] then Health[ped], LastHit[ped], LastShot[ped] = nil, nil, nil end end
        end
        Armed = list
        Wait(500)
    end
end)

CreateThread(function()
    while true do
        if Armed[1] then
            local now = GetGameTimer()
            for _, ped in ipairs(Armed) do
                if DoesEntityExist(ped) and IsPedShooting(ped) and now - (LastShot[ped] or 0) > 1500 then
                    local group = GetWeapontypeGroup(GetSelectedPedWeapon(ped)) & 0xFFFFFFFF
                    local pid, net = ids(ped)
                    if CASINGS[group] and (pid or net) then
                        LastShot[ped] = now
                        local p = GetOffsetFromEntityInWorldCoords(ped, 0.6, 0.3, 0.0) -- (thrown out to the right)
                        TriggerServerEvent('lwk_evidence:shot', ground(p.x, p.y, p.z), pid, net, street_at(p), group == 860033945) -- (a shotgun: shells)
                    end
                end
            end
            Wait(0)
        else
            Wait(250)
        end
    end
end)

-- ─── the car I'm chasing ─────────────────────────────────────────────────────
local function chased()
    local ok, s = pcall(function() return exports.c3r:getStop() end)
    local veh = ok and s and s.veh_net and NetworkDoesNetworkIdExist(s.veh_net) and NetToVeh(s.veh_net) or 0
    return veh ~= 0 and DoesEntityExist(veh) and veh or nil, ok and s and s.veh_net
end

RegisterNetEvent('lwk_evidence:pursuit', function(on)
    pursuing = on == true
    if not pursuing then return end
    CreateThread(function()
        local was, next_at = nil, 0
        while pursuing do
            local veh, net = chased()
            if veh then
                local speed = GetEntitySpeed(veh)
                if was and was - speed > Config.Crash.drop and HasEntityCollidedWithAnything(veh) and GetGameTimer() >= next_at then
                    next_at = GetGameTimer() + 10000
                    local p = GetEntityCoords(veh)
                    TriggerServerEvent('lwk_evidence:crash', net, ground(p.x, p.y, p.z), street_at(p))
                end
                was = speed
            end
            Wait(100)
        end
    end)
end)

-- Something thrown out of the window: it lands beside the car.
RegisterNetEvent('lwk_evidence:toss', function(token)
    local veh = chased()
    if not veh then return end
    local side = math.random() < 0.5 and -2.5 or 2.5
    local p = GetOffsetFromEntityInWorldCoords(veh, side, -1.5, 0.0)
    card('evidence_toss', 'alert', 'Item thrown', 'Something was thrown out of the car.', 5000)
    TriggerServerEvent('lwk_evidence:tossAt', token, ground(p.x, p.y, p.z), street_at(p))
end)

-- ─── E: pick up, bag ─────────────────────────────────────────────────────────
-- the back of an emergency vehicle within reach -> vehicle | nil
local function boot_near(ped)
    local pos = GetEntityCoords(ped)
    for _, veh in ipairs(GetGamePool('CVehicle')) do
        if GetVehicleClass(veh) == 18 and #(GetEntityCoords(veh) - pos) < 8.0 then
            local low = GetModelDimensions(GetEntityModel(veh))
            local back = GetOffsetFromEntityInWorldCoords(veh, 0.0, low.y - 0.3, 0.0)
            if #(back - pos) < Config.BootReach then return veh end
        end
    end
end

-- a living person right beside me: E is c3r's (talking to them)
local function someone_close(pos)
    for _, p in ipairs(GetGamePool('CPed')) do
        if p ~= PlayerPedId() and IsPedHuman(p) and not IsPedAPlayer(p) and not IsEntityDead(p) and #(GetEntityCoords(p) - pos) < 1.0 then return true end
    end
    return false
end

-- Left Alt held: a target script's eye is up, so our E prompt and E stand aside.
local function alt() return IsControlPressed(0, 19) or IsDisabledControlPressed(0, 19) end

local claimed = false
CreateThread(function()
    while true do
        local ped = PlayerPedId()
        local n, b = nil, nil
        local in_car = IsPedInAnyVehicle(ped, false)
        if held and (in_car or IsEntityDead(ped) or not patrol()) then -- (can't drive or go down with it in hand)
            local p = GetEntityCoords(ped)
            TriggerServerEvent('lwk_evidence:drop', ground(p.x, p.y, p.z))
            let_go()
        elseif patrol() and not in_car and not alt() then
            if held then
                b = boot_near(ped)
            elseif next(Items) then
                local pos, best = GetEntityCoords(ped), Config.Reach
                for id, it in pairs(Items) do
                    local d = it.pos and Evidence.dist(it.pos, pos)
                    if d and d < best then best, n = d, id end
                end
                if n and someone_close(pos) then n = nil end
            end
        end
        local claim = n ~= nil or b ~= nil
        if claim or claimed then LocalPlayer.state:set('c3rKeyE', claim, false) end -- (kept true while ours: lwk_scene shares it)
        claimed = claim
        if n ~= near or b ~= boot then
            near, boot = n, b
            local k = key_name('+lwk_evidence_use', Config.Keys.use)
            if n then card('evidence_e', 'info', 'Pick up ' .. (Items[n].label or 'evidence'):lower(), ('Press %s.'):format(k))
            elseif b then card('evidence_e', 'info', 'Bag the evidence', ('Press %s.'):format(k))
            else card('evidence_e', nil) end
        end
        Wait(200)
    end
end)

local busy_until = 0
RegisterCommand('+lwk_evidence_use', function()
    if IsNuiFocused() or alt() or GetGameTimer() < busy_until then return end
    if held and boot and DoesEntityExist(boot) then
        local veh, id = boot, held.id
        busy_until = GetGameTimer() + BAG.ms
        anim(BAG)
        SetVehicleDoorOpen(veh, 5, false, false) -- (the boot: only seen in other games if this one drives it)
        SetTimeout(BAG.ms, function()
            if DoesEntityExist(veh) then SetVehicleDoorShut(veh, 5, false) end
            if held and held.id == id then TriggerServerEvent('lwk_evidence:bag', VehToNet(veh)) end
        end)
    elseif near and Items[near] and not held then
        local id = near
        busy_until = GetGameTimer() + PICK.ms
        anim(PICK)
        SetTimeout(700, function() TriggerServerEvent('lwk_evidence:pickup', id) end) -- (picked up at the bottom of the bend)
    end
end, false)
RegisterCommand('-lwk_evidence_use', function() end, false)
RegisterKeyMapping('+lwk_evidence_use', 'Evidence: pick up, or bag at an emergency vehicle (lwk_evidence)', 'keyboard', Config.Keys.use or '')

-- ─── glint: a flashlight on it at night ──────────────────────────────────────
CreateThread(function()
    while true do
        local ped = PlayerPedId()
        local h = GetClockHours()
        if Config.Glint > 0 and next(Live) and (h >= 20 or h < 6) and IsFlashLightOn(ped) then
            local cam, r = GetFinalRenderedCamCoord(), GetFinalRenderedCamRot(2)
            local x, z = math.rad(r.x), math.rad(r.z)
            local dir = vector3(-math.sin(z) * math.abs(math.cos(x)), math.cos(z) * math.abs(math.cos(x)), math.sin(x))
            local pos = GetEntityCoords(ped)
            for id, o in pairs(Live) do
                local it = Items[id]
                if o ~= 0 and it and it.pos then
                    local p = vector3(it.pos.x, it.pos.y, it.pos.z + 0.05)
                    local to = p - cam
                    local d = #to
                    if #(p - pos) < Config.Glint and d > 0.1 and (to.x * dir.x + to.y * dir.y + to.z * dir.z) / d > 0.96 then
                        DrawMarker(28, p.x, p.y, p.z, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.04, 0.04, 0.04, 255, 255, 235, 200, false, false, 2, false, nil, nil, false)
                        DrawLightWithRange(p.x, p.y, p.z + 0.1, 255, 255, 230, 0.6, 3.0)
                    end
                end
            end
            Wait(0)
        else
            Wait(500)
        end
    end
end)

-- ─── Tests ▸ GSR swab on c3r's E menu ────────────────────────────────────────
CreateThread(function()
    while true do
        pcall(function()
            exports.c3r:setTest('lwk_evidence', patrol() and { label = 'GSR swab', icon = 'test', off = held and 'Hands full' or nil,
                desc = 'Swab their hands for gunshot residue. The lab has the result later.' } or nil)
        end)
        Wait(1000)
    end
end)

AddEventHandler('c3r:test', function(id, net)
    if id ~= 'lwk_evidence' or held then return end
    anim(SWAB)
    TriggerServerEvent('lwk_evidence:gsr', net)
end)

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    for id in pairs(Live) do despawn(id) end
    let_go()
    if claimed then LocalPlayer.state:set('c3rKeyE', false, false) end
    card('evidence_e', nil)
    pcall(function() exports.c3r:setTest('lwk_evidence', nil) end)
end)
