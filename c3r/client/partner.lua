--[[
    c3r — client: the officer's own AI partner. Asked for from G ▸ Partner in the driver's seat, they ride in the
    passenger seat in the officer's uniform, get out with them, follow and idle, stand at the stopped car's passenger
    window, run its plate, cover from the open passenger door on a felony stop, and aim when the officer or a suspect
    does. They only ever fire at someone who has fired, or whom the officer fired at (client/partner_rules.lua).
    Anything that walks them up to someone (cuff, frisk, escort, seat, search) is done only when told: G ▸ Partner,
    or "partner, ..." over lwk_control's radio. Hurt: they limp and hold. Down: a casualty like any other, for a
    medic. Killed: a note on the MDT, and a wait (Config.Partner.cooldown) for the next one.
]]

local P = Config.Partner or {}
local UNARMED = GetHashKey('WEAPON_UNARMED')
local IDLE = 'WORLD_HUMAN_COP_IDLES' -- the scenario they idle in, beside the officer or at a window (DurtyFree scenarios)
local LIMP = 'move_m@injured' -- (DurtyFree movement clipsets)
local FIRING = GetHashKey('FIRING_PATTERN_BURST_FIRE') -- UNVERIFIED: not in the DurtyFree dumps (no firing pattern list)

local ped, blip, car = nil, nil, nil -- the partner, their blip, the car they last rode in
local mode = 'ride' -- ride | follow | hold | seated | window | door | chase | down
local busy = false  -- doing something they were told (walking up to cuff someone, say)
local hurt = false
local issued = {}   -- what they were last tasked with: { kind, ent, at, ... } (a task is only given again when it changes)
local idling, stuck_since = false, nil
local up_since = nil -- down, and healed: since when (a moment's wait, in case an ambulance is loading them)
local chase_ped = nil
local plated = nil  -- the stop whose plate they've run
local told_follow = nil -- the stop they were told "follow me" on: at the officer's back, not the window or the door
local next_one = 0  -- GetGameTimer() a new partner may be had (one was killed)
local Fired = {}    -- [ped] = GetGameTimer() of their last shot (or of the officer's shot at them)
PartnerDoing = nil  -- { name, net, ped, until }: the next of that officer task is theirs (client/stop.lua's doer)

local function log(fmt, ...)
    if Config.Debug then print(('[c3r partner] ' .. fmt):format(...)) end
end

local function wait_until(ms, done)
    local deadline = GetGameTimer() + ms
    while not done() and GetGameTimer() < deadline do Wait(100) end
    return done()
end

local function load_model(m)
    if not IsModelInCdimage(m) or not IsModelAPed(m) then return false end
    RequestModel(m)
    return wait_until(5000, function() return HasModelLoaded(m) end)
end

local function pos(e) return GetEntityCoords(e) end
-- A native's yes: some come back as 1 / 0, and 0 is true in Lua (stop.lua's is_male). Everything the firing rule reads goes through this.
local function yes(v) return v == true or v == 1 end
local function have() return ped ~= nil and DoesEntityExist(ped) and not IsEntityDead(ped) end
local function up() return have() and mode ~= 'down' end
local function say(kind, text, ms) Prompt('partner', kind, L('Partner'), text, ms or 4000) end
local function retask() issued, idling, stuck_since = {}, false, nil end

-- ─── who's shooting ───────────────────────────────────────────────────────────

local function police(p) local t = GetPedType(p) return p == ped or IsBackup(p) or t == 6 or t == 27 end
local function player(p) return yes(IsPedAPlayer(p)) end
-- A real shot: bullets (3) or an explosion (5). Not a taser (10), a punch (2), a car.
local function lethal(w)
    if math.type(w) ~= 'integer' or w == 0 then return false end
    local t = GetWeaponDamageType(w)
    return t == 3 or t == 5
end
-- On the officer's stop: cuffed, or held in a felony pose (any new order drops it). Not "hands up": that lasts
-- until the next order, and they may have pulled a gun since (no gun in hand: may_fire's `armed` holds fire anyway).
local function gave_up(p)
    for _, o in pairs(Stop and Stop.occ or {}) do
        if o.ped == p then return o.cuffed == true or o.felony ~= nil end
    end
    return false
end
local function facts(p)
    return { player = player(p), police = police(p), dead = yes(IsEntityDead(p)), fired_at = Fired[p], gave_up = gave_up(p),
             down = yes(IsPedRagdoll(p)) or yes(IsPedInWrithe(p)) or yes(IsPedBeingStunned(p, 0)), armed = yes(IsPedArmed(p, 6)) }
end
local function may_fire(p, now) return yes(DoesEntityExist(p)) and PartnerRules.may_fire(facts(p), now, P.quiet or 30000) end

local function shots_on()
    local now = GetGameTimer()
    for p in pairs(Fired) do
        if not yes(DoesEntityExist(p)) or yes(IsEntityDead(p)) or now - Fired[p] > (P.quiet or 30000) then Fired[p] = nil
        elseif may_fire(p, now) then return true end
    end
    return false
end

-- What the officer has their gun on, if anything (free aim, or locked on).
local function my_target()
    local me = PlayerId()
    if yes(IsPlayerFreeAiming(me)) then
        local ok, e = GetEntityPlayerIsFreeAimingAt(me)
        if yes(ok) and e ~= 0 and yes(DoesEntityExist(e)) then return e end
    end
    if yes(IsPlayerTargettingAnything(me)) then
        local ok, e = GetPlayerTargetEntity(me)
        if yes(ok) and e ~= 0 and yes(DoesEntityExist(e)) then return e end
    end
    return nil
end
local function me_aiming() return yes(IsPlayerFreeAiming(PlayerId())) or yes(IsPlayerTargettingAnything(PlayerId())) end

-- Someone shooting near the officer, the officer shooting at someone: noted. A hit on the officer or the partner too
-- (a shot can land between two looks).
CreateThread(function()
    while true do
        if have() then
            local now, me = GetGameTimer(), PlayerPedId()
            local here = pos(me)
            for _, p in ipairs(GetGamePool('CPed')) do
                if p ~= me and p ~= ped and yes(IsPedShooting(p)) and lethal(GetSelectedPedWeapon(p)) and not player(p)
                    and not police(p) and #(pos(p) - here) < (P.see or 60.0) then
                    Fired[p] = now
                end
            end
            if yes(IsPedShooting(me)) and lethal(GetSelectedPedWeapon(me)) then
                local t = my_target()
                if t and yes(IsEntityAPed(t)) and not player(t) then Fired[t] = now end
            end
        end
        Wait(have() and 100 or 1000)
    end
end)

AddEventHandler('gameEventTriggered', function(name, args)
    if name ~= 'CEventNetworkEntityDamage' or not have() then return end
    local victim, by, me = args[1], args[2], PlayerPedId()
    if not victim or not by or victim == 0 or by == 0 or not yes(DoesEntityExist(by)) or not yes(IsEntityAPed(by)) then return end
    if not lethal(args[7]) then return end -- (a taser, a punch, a car: nobody's shooting)
    if (victim == me or victim == ped) and by ~= me and by ~= ped and not player(by) and not police(by) then
        Fired[by] = GetGameTimer() -- (shot at us)
    elseif by == me and victim ~= ped and yes(DoesEntityExist(victim)) and yes(IsEntityAPed(victim)) and not player(victim) then
        Fired[victim] = GetGameTimer() -- (the officer shot them)
    end
end)

-- Someone with a gun out near them who's part of it (on the stop, fighting the officer or the partner, a callout's
-- hostile, or squared up to the officer close by): not police, not in cuffs. Anyone else with a gun is left be.
local HATES = GetHashKey('HATES_PLAYER')
local function on_stop(p) -- -> on the officer's stop, and in cuffs
    for _, o in pairs(Stop and Stop.occ or {}) do if o.ped == p then return true, o.cuffed == true end end
    return false, false
end
local function threat()
    local at, me, best, best_d = pos(ped), PlayerPedId(), nil, 25.0
    for _, p in ipairs(GetGamePool('CPed')) do
        if p ~= ped and not player(p) and not yes(IsEntityDead(p)) and not police(p) and yes(IsPedArmed(p, 4))
            and not select(2, on_stop(p)) and (on_stop(p) or yes(IsPedInCombat(p, me)) or yes(IsPedInCombat(p, ped))
                or GetPedRelationshipGroupHash(p) == HATES or (yes(IsPedFacingPed(p, me, 25.0)) and #(pos(p) - pos(me)) < 15.0)) then
            local d = #(pos(p) - at)
            if d < best_d then best, best_d = p, d end
        end
    end
    return best
end

-- The nearest one they may fire at, in sight.
local function shoot_target()
    local now, at, best, best_d = GetGameTimer(), pos(ped), nil, P.see or 60.0
    for p in pairs(Fired) do
        if may_fire(p, now) and yes(HasEntityClearLosToEntity(ped, p, 17)) then
            local d = #(pos(p) - at)
            if d < best_d then best, best_d = p, d end
        end
    end
    return best
end

-- ─── the gun ──────────────────────────────────────────────────────────────────

local function weapon(felony)
    local w = GetHashKey(felony and P.felony_weapon or P.weapon or 'WEAPON_PISTOL')
    return HasPedGotWeapon(ped, w, false) and w or GetHashKey(P.weapon or 'WEAPON_PISTOL')
end
local function draw(felony)
    local w = weapon(felony)
    if GetSelectedPedWeapon(ped) ~= w then SetCurrentPedWeapon(ped, w, true) end
end
local function drawn() return have() and GetSelectedPedWeapon(ped) ~= UNARMED end
local function holster()
    if have() and drawn() then SetCurrentPedWeapon(ped, UNARMED, true) end
end

-- A prisoner they're walking by the cuffs: let go (they're getting in the car, down or gone). -> true when there was one
local function let_go()
    local any = false
    local now = GetGameTimer()
    for net, o in pairs(Stop and Stop.occ or {}) do
        if o.escorted and o.escort_by == ped then
            if not o.letting_go or now - o.letting_go > 3000 then -- (once: the escort is a toggle)
                o.letting_go = now
                TriggerServerEvent('c3r:stop:act', 'escort', nil, net, nil, 'partner') -- (it toggles them off)
            end
            any = true
        end
    end
    return any
end

-- ─── getting one ──────────────────────────────────────────────────────────────

local function free_seat(veh)
    if IsVehicleSeatFree(veh, 0) then return 0 end
    for s = 1, GetVehicleMaxNumberOfPassengers(veh) - 1 do if IsVehicleSeatFree(veh, s) then return s end end
    return nil
end
local function player_aboard(veh)
    for s = -1, GetVehicleMaxNumberOfPassengers(veh) - 1 do
        local p = GetPedInVehicleSeat(veh, s)
        if p ~= 0 and p ~= PlayerPedId() and IsPedAPlayer(p) then return true end
    end
    return false
end
-- The car they can be asked for in: the one the officer is driving, with room, and no other officer in it.
local function my_car()
    local me = PlayerPedId()
    local veh = GetVehiclePedIsIn(me, false)
    if veh == 0 or GetPedInVehicleSeat(veh, -1) ~= me then return nil, L('Sit in the driver seat of your car') end
    if player_aboard(veh) then return nil, L('Another officer is with you') end
    if not free_seat(veh) then return nil, L('No free seat') end
    return veh
end

-- The officer's clothes (fresh: a face and hair of their own too, on the multiplayer model, not a twin's).
local FREEMODE = { [GetHashKey('mp_m_freemode_01')] = true, [GetHashKey('mp_f_freemode_01')] = true }
local function wear_mine(p, fresh)
    local me = PlayerPedId()
    if GetEntityModel(p) ~= GetEntityModel(me) then return false end
    local free = FREEMODE[GetEntityModel(me)]
    for c = 0, 11 do
        if not (free and (c == 0 or c == 2)) then
            SetPedComponentVariation(p, c, GetPedDrawableVariation(me, c), GetPedTextureVariation(me, c), GetPedPaletteVariation(me, c))
        end
    end
    for _, i in ipairs({ 0, 1, 2, 6, 7 }) do -- hat, glasses, ears, watch, bracelet
        local d = GetPedPropIndex(me, i)
        if d >= 0 then SetPedPropIndex(p, i, d, GetPedPropTextureIndex(me, i), true) else ClearPedProp(p, i) end
    end
    if free and fresh then
        local a, b = math.random(0, 45), math.random(0, 45)
        SetPedHeadBlendData(p, a, b, 0, a, b, 0, 0.5, 0.5, 0.0, false)
        local hairs = GetNumberOfPedDrawableVariations(p, 2)
        if hairs > 1 then SetPedComponentVariation(p, 2, math.random(1, math.min(hairs - 1, 15)), 0, 0) end
        local tint, hi = math.random(0, 15), math.random(0, 15)
        SetPedHairTint(p, tint, hi)
        return true, { tint, hi }
    end
    return true
end

-- A ped that isn't a player doesn't send its hair colour to other games (they see it green): the partner's is in its
-- state, and every game puts it on.
CreateThread(function()
    while true do
        for _, p in ipairs(GetGamePool('CPed')) do
            if p ~= ped and yes(NetworkGetEntityIsNetworked(p)) and not player(p) then
                local h = Entity(p).state.c3rHair
                if type(h) == 'table' and math.type(h[1]) == 'integer' and math.type(h[2]) == 'integer' and GetPedHairColor(p) ~= h[1] then
                    SetPedHairTint(p, h[1], h[2])
                end
            end
        end
        Wait(2000)
    end
end)

local function set_blip(colour)
    if blip and DoesBlipExist(blip) then SetBlipColour(blip, colour) end
end

local asking = false -- a request out, not answered yet
local function spawn()
    if have() then return end -- (asked twice: one partner)
    local veh, why = my_car()
    if not veh then return say('info', why .. '.') end
    local me = PlayerPedId()
    local model = P.copy_outfit ~= false and GetEntityModel(me) or GetHashKey(P.ped or 's_m_y_cop_01')
    if not load_model(model) then
        model = GetHashKey(P.ped or 's_m_y_cop_01')
        if not load_model(model) then return say('info', L('No partner available.')) end
    end
    local p = CreatePedInsideVehicle(veh, 4, model, free_seat(veh), true, false)
    SetModelAsNoLongerNeeded(model)
    if p == 0 then return say('info', L('No partner available.')) end
    ped, car, mode, hurt, busy, Fired = p, veh, 'ride', false, false, {}
    retask()
    SetEntityAsMissionEntity(p, true, true)
    local net = PedToNet(p)
    SetNetworkIdCanMigrate(net, false)
    TagBackup(p) -- (never pulled over, talked to, treated as a casualty or put in the back)
    SetPedRelationshipGroupHash(p, GetPedRelationshipGroupHash(me))
    SetBlockingOfNonTemporaryEvents(p, true) -- (nothing sets them off: what they do is all from here)
    SetPedCanBeDraggedOut(p, false)
    SetPedConfigFlag(p, 184, true) -- PreventAutoShuffleToDriversSeat
    SetPedKeepTask(p, true)
    SetPedFleeAttributes(p, 0, false)
    SetPedSuffersCriticalHits(p, false)
    SetPedDropsWeaponsWhenDead(p, false)
    SetPedCanRagdollFromPlayerImpact(p, false)
    SetPedPathCanUseClimbovers(p, true) -- (walls, fences, ladders and drops on the way to the officer)
    SetPedPathCanUseLadders(p, true)
    SetPedPathCanDropFromHeight(p, true)
    SetPedMaxHealth(p, P.health or 300)
    SetEntityHealth(p, P.health or 300)
    SetPedArmour(p, P.armour or 50)
    SetPedAccuracy(p, P.accuracy or 45)
    GiveWeaponToPed(p, GetHashKey(P.weapon or 'WEAPON_PISTOL'), 250, false, false)
    if P.felony_weapon then GiveWeaponToPed(p, GetHashKey(P.felony_weapon), 250, false, false) end
    SetCurrentPedWeapon(p, UNARMED, true)
    local _, hair = wear_mine(p, true)
    blip = AddBlipForEntity(p)
    SetBlipColour(blip, 3)
    SetBlipScale(blip, 0.7)
    BeginTextCommandSetBlipName('STRING')
    AddTextComponentSubstringPlayerName(L('Partner'))
    EndTextCommandSetBlipName(blip)
    wait_until(2000, function() return yes(NetworkGetEntityIsNetworked(p)) end)
    net = PedToNet(p) -- (again, now it's surely networked)
    SetNetworkIdCanMigrate(net, false)
    if hair then pcall(function() Entity(p).state:set('c3rHair', hair, true) end) end
    TriggerServerEvent('c3r:partner:spawned', net) -- (the server waits a moment for it, too)
    say('ok', L('Partner on board.'), 3000)
end

RegisterNetEvent('c3r:partner:answer', function(ok, why, wait)
    asking = false
    if ok then return CreateThread(spawn) end
    if why == 'wait' then
        next_one = GetGameTimer() + (tonumber(wait) or 0) * 1000
        return say('info', L('No partner free for another %d s.'):format(tonumber(wait) or 0))
    end
    say('info', L('Partners are turned off on this server.'))
end)

local function untag(p)
    BackupEnts[p] = nil
    pcall(function() Entity(p).state:set('c3rBackup', false, true) end)
end

-- Gone (dismissed, off duty, c3r stopping): told the server, and the ped too (off on foot first, when dismissed outside).
local function release(why)
    local p = ped
    if not p then return end
    local held = DoesEntityExist(p) and let_go()
    ped, chase_ped, busy, mode, PartnerDoing = nil, nil, false, 'ride', nil
    if blip and DoesBlipExist(blip) then RemoveBlip(blip) end
    blip = nil
    ClearPrompt('partner')
    if why ~= 'quiet' then TriggerServerEvent('c3r:partner:gone', why) end
    if not DoesEntityExist(p) then return end
    if why == 'dismissed' and not IsPedInAnyVehicle(p, false) and not IsEntityDead(p) and BackupEnts[p] then
        SetCurrentPedWeapon(p, UNARMED, true)
        TaskWanderStandard(p, 10.0, 10)
        SetTimeout(8000, function() if DoesEntityExist(p) then DeleteEntity(p) end end)
    elseif held then
        SetTimeout(600, function() if DoesEntityExist(p) then DeleteEntity(p) end end) -- (the prisoner let go first)
    else
        DeleteEntity(p)
    end
end

local function died()
    let_go()
    local p = ped
    ped, chase_ped, busy, mode, PartnerDoing = nil, nil, false, 'ride', nil
    if blip and DoesBlipExist(blip) then RemoveBlip(blip) end
    blip = nil
    untag(p)
    SetNetworkIdCanMigrate(PedToNet(p), true)
    SetEntityAsNoLongerNeeded(p) -- (the body stays, for the coroner)
    next_one = GetGameTimer() + (P.cooldown or 300) * 1000
    TriggerServerEvent('c3r:partner:gone', 'dead')
    say('alert', L('Officer down: your partner was killed.'), 12000)
end

local function go_down()
    let_go() -- (before the server hears they're down: then it won't take orders from them)
    mode, busy, chase_ped, PartnerDoing = 'down', false, nil, nil
    holster()
    ClearPedTasksImmediately(ped)
    LiePed(ped) -- (lying where they fell, as any casualty: client/medical.lua)
    untag(ped) -- (a casualty now: a medic's to find, client/medical.lua)
    SetNetworkIdCanMigrate(PedToNet(ped), true)
    set_blip(1)
    TriggerServerEvent('c3r:partner:down')
    say('alert', L('Officer down: your partner is hurt. Call an ambulance: G ▸ Backup ▸ Ambulance.'), 12000)
end

-- Treated and back on their feet (an AI crew with no room in the back stands them up): a partner again, still hurt.
local function back_up()
    NetworkRequestControlOfEntity(ped)
    if not wait_until(1500, function() return yes(NetworkHasControlOfEntity(ped)) end) then return end
    SetNetworkIdCanMigrate(PedToNet(ped), false)
    ClearPedTasks(ped)
    TagBackup(ped)
    SetBlockingOfNonTemporaryEvents(ped, true)
    mode, hurt, up_since = 'hold', false, nil
    ResetPedMovementClipset(ped, 0.0)
    TriggerServerEvent('c3r:partner:up')
    set_blip(3)
    retask()
    say('ok', L('Your partner is back on their feet.'), 5000)
end

local function get_hurt()
    hurt, mode, busy, chase_ped = true, 'hold', false, nil
    RequestAnimSet(LIMP)
    if wait_until(1000, function() return HasAnimSetLoaded(LIMP) end) then SetPedMovementClipset(ped, LIMP, 1.0) end
    set_blip(17)
    retask()
    say('alert', L("Your partner's hit. They're holding where they are."), 6000)
end

-- ─── where they go ────────────────────────────────────────────────────────────

local function go_to(spot, speed, kind)
    if issued.kind == kind and issued.spot and #(issued.spot - spot) < 0.5 then return end
    TaskFollowNavMeshToCoord(ped, spot.x, spot.y, spot.z, speed, -1, 0.4, 0, 0.0)
    issued = { kind = kind, spot = spot, at = GetGameTimer() }
end

local function idle_here()
    if idling then return end
    TaskStartScenarioInPlace(ped, IDLE, 0, true)
    idling = true
end

-- Beside a car, its own way round: x m out from the passenger side (+) or the driver's (-), y m ahead of its middle.
local function beside(veh, x, y)
    local min, max = GetModelDimensions(GetEntityModel(veh))
    return GetOffsetFromEntityInWorldCoords(veh, x >= 0 and max.x + x or min.x + x, y, 0.0)
end

-- Out of the car (flag 256: the door left open); a blocked door, tried again, then out anyway (16: teleported out).
local function leave_car(flag)
    local veh = GetVehiclePedIsIn(ped, false)
    if veh == 0 then return end
    if issued.kind == 'leave' then
        if not issued.forced and GetGameTimer() - issued.at > 4000 then
            TaskLeaveVehicle(ped, veh, 16)
            issued.forced = true
        end
        return
    end
    TaskLeaveVehicle(ped, veh, flag or 0)
    issued = { kind = 'leave', at = GetGameTimer() }
end

-- Into the car the officer is in (or, told to wait in it, the one they last rode in).
local function board(veh)
    if let_go() then return end -- (a prisoner by the cuffs: let go first)
    if IsPedInVehicle(ped, veh, false) then
        car = veh
        if issued.kind ~= 'aboard' then holster() issued = { kind = 'aboard' } end
        return
    end
    local seat = (GetPedInVehicleSeat(veh, 0) == ped or IsVehicleSeatFree(veh, 0)) and 0 or free_seat(veh)
    if not seat then return end
    local now = GetGameTimer()
    if issued.kind ~= 'board' or issued.ent ~= veh then
        if IsPedInAnyVehicle(ped, false) then return leave_car() end
        holster()
        TaskEnterVehicle(ped, veh, 15000, seat, 2.0, 1, 0)
        issued = { kind = 'board', ent = veh, at = now }
    elseif now - issued.at > 12000 or #(pos(ped) - pos(veh)) > 40.0 then -- (stuck, or left behind: they turn up in it)
        TaskWarpPedIntoVehicle(ped, veh, seat)
        issued = { kind = 'aboard' }
    end
end

-- Walk, run or sprint; `was` (the current pace) widens the bands so they don't flip back and forth at the edge.
local function speed_for(d, v, was)
    if v > 5.0 or d > (was == 3.0 and 10.0 or 15.0) then return 3.0 end
    if v > 2.2 or d > ((was or 0) >= 2.0 and 3.0 or 5.0) then return 2.0 end
    return 1.0
end

-- Climbing over something: their walk or run is given again once they're over (callers wait while this is true).
local function climbing(now)
    return issued.kind == 'climb' and now - issued.at < 4000
        and (now - issued.at < 1500 or yes(IsPedClimbing(ped)) or yes(IsPedVaulting(ped)))
end

-- Meant to be going somewhere (`going`) but standing still: after 2 s a climb over whatever's in the way (-> 'climb':
-- the caller leaves them to it); after 5 s -> 'stuck' (the caller moves them on). Limping, slower counts as moving.
local function unstuck(now, going)
    if not going or GetEntitySpeed(ped) > (hurt and 0.4 or 1.0) then
        stuck_since = nil
        return nil
    end
    if not stuck_since then stuck_since = { at = now } end
    if not stuck_since.climbed and now - stuck_since.at > 2000 then
        TaskClimb(ped, false)
        stuck_since.climbed = true
        issued = { kind = 'climb', at = now }
        return 'climb'
    end
    return now - stuck_since.at > 5000 and 'stuck' or nil
end

-- At the officer's back; once both are still they stop, turn to face the officer and, after a while, idle. Left far
-- behind or stuck, they catch up.
local function follow(now)
    local me = PlayerPedId()
    if IsPedInAnyVehicle(ped, false) then return leave_car() end
    local d, v = #(pos(ped) - pos(me)), GetEntitySpeed(me)
    local standing = issued.kind == 'stand'
    if v < 0.3 and d < (standing and 3.5 or 2.5) then
        stuck_since = nil
        if idling then return end
        if not standing then
            TaskTurnPedToFaceEntity(ped, me, -1) -- (replaces the follow: no circling as the officer turns)
            issued = { kind = 'stand', at = now }
        elseif now - issued.at > (P.idle_after or 20) * 1000 then
            idle_here()
        end
        return
    end
    if idling then
        ClearPedTasks(ped)
        retask()
    end
    if climbing(now) then return end
    -- held up by a wall or fence: a climb over it; still stuck (or far behind): there
    local held = unstuck(now, d > 4.0) -- (beyond where they'd stop: they should be on their way)
    if held == 'climb' then return end
    if d > 80.0 or held == 'stuck' then
        local at = GetOffsetFromEntityInWorldCoords(me, 0.9, -1.5, 0.0)
        SetEntityCoords(ped, at.x, at.y, at.z - 0.9, false, false, false, false)
        stuck_since = nil
        retask()
    end
    local speed = speed_for(d, v, issued.kind == 'follow' and issued.speed or nil)
    if issued.kind ~= 'follow' or (issued.speed ~= speed and now - issued.at > 1500) then
        TaskFollowToOffsetOfEntity(ped, me, 0.9, -1.4, 0.0, speed, -1, 1.2, true)
        issued = { kind = 'follow', speed = speed, at = now }
    end
end

-- The stopped car's passenger window: there, facing it, idling.
local function at_window(s)
    if IsPedInAnyVehicle(ped, false) then return leave_car() end
    local w = P.window or { 0.55, 0.15 }
    local spot = beside(s.veh, w[1], w[2])
    if #(pos(ped) - spot) > 1.0 then
        if idling then ClearPedTasks(ped) idling = false end
        return go_to(spot, 1.0, 'window')
    end
    if issued.kind ~= 'window_there' then
        TaskTurnPedToFaceEntity(ped, s.veh, 1500)
        issued = { kind = 'window_there', at = GetGameTimer() }
    elseif issued.kind == 'window_there' and GetGameTimer() - issued.at > 1600 then
        idle_here()
    end
end

-- Who to hold a gun on at a felony stop: whoever's out and not in cuffs, nearest first; else the car.
local function felony_target(s)
    local at, best, best_d = pos(ped), nil, nil
    for _, o in pairs(s.occ) do
        if o.ped and DoesEntityExist(o.ped) and not IsEntityDead(o.ped) and not o.cuffed then
            local d = #(pos(o.ped) - at)
            if not best_d or d < best_d then best, best_d = o.ped, d end
        end
    end
    return best or (DoesEntityExist(s.veh) and s.veh or nil)
end

-- The open passenger door of their car, gun on the stopped car (or on `aim`: whoever the officer has theirs on, or
-- whoever's pulled a gun).
local function at_door(s, aim)
    if IsPedInAnyVehicle(ped, false) then return leave_car(256) end
    local d = P.door or { 1.25, 0.35 }
    local spot = GetOffsetFromEntityInWorldCoords(car, d[1], d[2], 0.0)
    if GetVehicleDoorAngleRatio(car, 1) < 0.5 and NetworkHasControlOfEntity(car) then SetVehicleDoorOpen(car, 1, false, false) end
    if #(pos(ped) - spot) > 0.8 then return go_to(spot, 2.0, 'door') end
    draw(true)
    local t = aim or felony_target(s)
    if t and (issued.kind ~= 'cover' or issued.ent ~= t) then
        TaskAimGunAtEntity(ped, t, -1, false)
        issued = { kind = 'cover', ent = t }
    end
end

-- After the runner; caught up, a tackle (the chase in client/stop.lua ends on the ragdoll).
local function chasing(now)
    local r = chase_ped
    local o
    for _, x in pairs(Stop and Stop.occ or {}) do if x.ped == r then o = x end end
    if not r or not DoesEntityExist(r) or IsEntityDead(r) or not o or not o.fleeing or #(pos(r) - pos(ped)) > 200.0 then
        chase_ped, mode = nil, 'follow'
        return retask()
    end
    if IsPedInAnyVehicle(ped, false) then return leave_car() end
    if #(pos(r) - pos(ped)) < 1.6 then
        if NetworkHasControlOfEntity(r) then SetPedToRagdoll(r, 4000, 4000, 0, false, false, false) end
        say('ok', L('Suspect tackled.'), 3000)
        chase_ped, mode = nil, 'follow'
        return retask()
    end
    if climbing(now) then return end
    local held = unstuck(now, true)
    if held == 'climb' then return end
    if held == 'stuck' then stuck_since = nil end -- (another climb next time: never put next to the runner)
    if issued.kind ~= 'chase' or now - issued.at > 1000 then
        TaskGoToEntity(ped, r, -1, 0.5, 3.0, 1073741824, 0)
        issued = { kind = 'chase', at = now }
    end
end

-- Where they should be on foot, from the stop: the door (felony stop near their car), the window (a traffic stop), or
-- at the officer's back.
-- Everyone on the stop cuffed (or dead, or let go): nobody left to hold a gun on.
local function all_held(s)
    for _, o in pairs(s.occ) do
        if o.ped and DoesEntityExist(o.ped) and not IsEntityDead(o.ped) and not o.cuffed and not o.away then return false end
    end
    return true
end
local function fled(s)
    for _, o in pairs(s.occ) do if o.fleeing then return true end end
    return false
end

local function on_foot_mode(s)
    if not s or s.assist or s.foot or s == told_follow then return 'follow' end
    if s.felony and not s.pursuit and not all_held(s) and car and DoesEntityExist(car)
        and #(pos(car) - pos(PlayerPedId())) < Config.PaRange + 10.0 then return 'door' end
    if s.stopped and not s.felony and not s.pursuit and not s.empty and not s.towed and not fled(s) and s.veh ~= 0 and DoesEntityExist(s.veh) then return 'window' end
    return 'follow'
end

local function leave_door()
    holster()
    if car and DoesEntityExist(car) and NetworkHasControlOfEntity(car) then SetVehicleDoorShut(car, 1, false) end
end

-- The plate, run once a car's stopped: lwk_control's dispatcher reads it back (and the card stays quiet), the MDT has it.
local function run_plate(s)
    say('info', L('Running the plate…'), (P.plate_delay or 4000) + 1500)
    Wait(P.plate_delay or 4000)
    if Stop ~= s or not up() or not DoesEntityExist(s.veh) then return end
    local radio = false
    if GetResourceState('lwk_control') == 'started' then
        local ok, ran = pcall(function() return exports.lwk_control:run('plate_check', {}) end)
        radio = ok and ran == true
    end
    TriggerServerEvent('c3r:runPlate', GetVehicleNumberPlateText(s.veh), radio)
end

-- ─── every moment ─────────────────────────────────────────────────────────────

local function tick()
    local now, me, s = GetGameTimer(), PlayerPedId(), Stop
    if IsEntityDead(ped) then return died() end
    if mode == 'down' then
        if GetEntityHealth(ped) > (P.hurt or 230) and not Patients[ped] and not yes(IsPedRagdoll(ped))
            and not IsPedInAnyVehicle(ped, false) and not BackupEnts[ped] then -- (in or tagged by the ambulance: off to hospital)
            up_since = up_since or GetGameTimer()
            if GetGameTimer() - up_since > 2000 then back_up() end
        else
            up_since = nil
        end
        return
    end
    local hp = GetEntityHealth(ped)
    if hp <= (P.down or 160) then return go_down() end
    if not hurt and hp <= (P.hurt or 230) then get_hurt() end

    -- the plate, once per stop they're there for
    if s and s ~= plated and not s.foot and not s.assist and s.stopped and s.veh ~= 0 and DoesEntityExist(s.veh)
        and #(pos(ped) - pos(s.veh)) < 40.0 then
        plated = s
        CreateThread(function() run_plate(s) end)
    end

    local on_foot, aim = not IsPedInAnyVehicle(ped, false), nil
    -- the gun first: firing back, or holding it on someone (never from a seat)
    if on_foot then
        local shoot = shoot_target()
        if shoot then
            if busy then busy = false end -- (shots: whatever they were walking up to do can wait)
            draw(mode == 'door')
            if issued.kind ~= 'shoot' or issued.ent ~= shoot or now - issued.at > 2000 then
                TaskShootAtEntity(ped, shoot, 2500, FIRING)
                issued = { kind = 'shoot', ent = shoot, at = now }
                idling = false
            end
            return
        end
        if busy then return end
        aim = GetVehiclePedIsIn(me, false) == 0 and (me_aiming() and my_target() or threat())
            or (mode == 'window' and threat()) or nil -- (at the window with the officer in the car: still watching)
        if aim and (aim == ped or (yes(IsEntityAPed(aim)) and player(aim))) then aim = nil end
        if aim and mode ~= 'door' then
            draw(mode == 'door')
            if issued.kind ~= 'aim' or issued.ent ~= aim then
                TaskAimGunAtEntity(ped, aim, -1, false)
                issued = { kind = 'aim', ent = aim, at = now }
                idling = false
            end
            return
        end
        if not aim and (issued.kind == 'shoot' or issued.kind == 'aim') then ClearPedTasks(ped) retask() end -- (gun stays out)
    elseif busy then
        return
    end

    local my_veh = GetVehiclePedIsIn(me, false)
    if mode == 'chase' then
        if my_veh ~= 0 then chase_ped, mode = nil, 'ride' else return chasing(now) end
    end
    if my_veh ~= 0 and mode ~= 'hold' then
        local parked = GetEntitySpeed(my_veh) < 1.0
        -- sat in their stopped car on a felony stop: the partner still gets out to the door (till everyone's cuffed)
        if s and s.felony and not s.assist and not s.pursuit and s.stopped and my_veh == car and parked and not all_held(s) and s ~= told_follow then
            mode = 'door'
        elseif mode == 'window' and parked and on_foot_mode(s) == 'window' and not shots_on() then
            -- back in the car (writing it up): they stay at the window till the stop's over, someone runs or shots
        else
            if mode == 'door' then leave_door() end
            mode = 'ride'
            return board(my_veh)
        end
    end
    if mode == 'seated' then
        if car and DoesEntityExist(car) then return board(car) end
        mode = 'follow'
    end
    if mode == 'hold' then
        if issued.kind ~= 'hold' and not idling then
            if on_foot then ClearPedTasks(ped) end
            issued = { kind = 'hold', at = now }
        elseif on_foot and issued.kind == 'hold' and now - issued.at > (P.idle_after or 20) * 1000 then
            idle_here()
        end
        return
    end
    local want = on_foot_mode(s)
    if mode ~= want then
        if mode == 'door' then leave_door() end
        if mode == 'window' or mode == 'door' then ClearPedTasks(ped) end
        mode = want
        retask()
    end
    if mode == 'door' then return at_door(s, aim) end
    if mode == 'window' then return at_window(s) end
    follow(now)
end

CreateThread(function()
    while true do
        if ped then
            if not DoesEntityExist(ped) then -- (taken to hospital, or gone some other way)
                local was_down = mode == 'down'
                release('quiet')
                TriggerServerEvent('c3r:partner:gone', was_down and 'hospital' or 'gone')
                if was_down then say('info', L('Your partner was taken to hospital. Ask for a new one: G ▸ Partner.'), 8000) end
            elseif not OnPatrol() then
                release('off')
            else
                local ok, err = pcall(tick)
                if not ok then log('tick: %s', tostring(err)) end
            end
        end
        Wait(ped and 250 or 1000)
    end
end)

-- ─── orders ───────────────────────────────────────────────────────────────────

local JOB_MS = { cuff = 4500, frisk = 7500, escort = 800, seat = 1200, search_car = 9000 }

local function role_name(o)
    if o.role == 'driver' then return L('Driver') end
    if o.role == 'passenger' then return o.seat == 0 and L('Front passenger') or L('Rear passenger %d'):format(math.max(1, (o.seat or 1))) end
    return L('Person')
end

local ABLE = {
    cuff = function(o) return o.out and not o.cuffed and not o.fleeing and not IsPedInAnyVehicle(o.ped, false) end,
    frisk = function(o) return o.out and not o.fleeing and not o.seated and not IsPedInAnyVehicle(o.ped, false) end,
    escort = function(o) return o.cuffed and not o.escorted and not o.seated and not IsPedInAnyVehicle(o.ped, false) end,
    seat = function(o) return o.cuffed and not o.seated and not IsPedInAnyVehicle(o.ped, false) end,
    chase = function(o) return o.fleeing end,
}

-- The people on the officer's stop that an order fits. -> { o, ... }
local function fits(name)
    local list, s = {}, Stop
    if not s or s.assist then return list end
    for _, o in pairs(s.occ) do
        if o.ped and DoesEntityExist(o.ped) and not IsEntityDead(o.ped) and not o.away and ABLE[name](o) then list[#list + 1] = o end
    end
    return list
end

-- Walk up to them (or the car), then do it as the officer would: c3r:stop:act with by = 'partner'; the task that comes
-- back is theirs to play (PartnerDoing).
local function job(name, o)
    local s = Stop
    local target = name == 'search_car' and s.veh or o.ped
    busy = true
    CreateThread(function()
        holster()
        if idling then ClearPedTasks(ped) idling = false end
        if IsPedInAnyVehicle(ped, false) then
            TaskLeaveVehicle(ped, GetVehiclePedIsIn(ped, false), 0)
            wait_until(5000, function() return not busy or not IsPedInAnyVehicle(ped, false) end)
        end
        local near = name == 'search_car' and 3.2 or 1.2
        TaskGoToEntity(ped, target, 20000, near - 0.4, #(pos(ped) - pos(target)) > 10.0 and 2.0 or 1.0, 1073741824, 0)
        local there = wait_until(20000, function()
            return not busy or shots_on() or Stop ~= s or not up() or not DoesEntityExist(target) or #(pos(ped) - pos(target)) < near
        end)
        if shots_on() then busy = false end -- (no walking into it)
        if busy and Stop == s and up() and there and DoesEntityExist(target) then
            ClearPedTasks(ped)
            PartnerDoing = { name = name, net = name ~= 'search_car' and o.net or nil, ped = ped, ['until'] = GetGameTimer() + 4000 }
            TriggerServerEvent('c3r:stop:act', name, nil, name ~= 'search_car' and o.net or nil, nil, 'partner')
            Wait(JOB_MS[name])
        elseif busy then
            say('info', L("Couldn't get to them."), 3000)
        end
        PartnerDoing = nil -- (an order that came to nothing: never the officer's own next one)
        busy = false
        retask()
    end)
end

-- The stop's own car, when it has one to search.
local function stop_car(s) return s and not s.assist and not s.foot and s.veh ~= 0 and DoesEntityExist(s.veh) end

-- Off a stop (or only chatting: a callout's people), the car beside the officer: still, not a player's, not a unit's,
-- not theirs (client/radial.lua's target_car).
local function car_here()
    local me = PlayerPedId()
    if GetVehiclePedIsIn(me, false) ~= 0 then return nil end
    local at, mine, best, best_d = pos(me), GetVehiclePedIsIn(me, true), nil, 6.0
    for _, v in ipairs(GetGamePool('CVehicle')) do
        local driver = GetPedInVehicleSeat(v, -1)
        local d = #(pos(v) - at)
        if d < best_d and v ~= mine and v ~= car and GetEntitySpeed(v) < 1.0 and not (driver ~= 0 and player(driver))
            and not IsBackup(v) then
            best, best_d = v, d
        end
    end
    return best
end

-- The nearest of them to the officer (the radio has no way to point).
local function nearest(list)
    local at, best, best_d = pos(PlayerPedId()), nil, nil
    for _, o in ipairs(list) do
        local d = #(pos(o.ped) - at)
        if not best_d or d < best_d then best, best_d = o, d end
    end
    return best
end

-- name: request | follow | hold | in | holster | uniform | dismiss | chase | cuff | frisk | escort | seat | search_car.
-- net: who (from the wheel), or nil: the nearest it fits. -> true, or false and why.
function PartnerOrder(name, net)
    if name == 'request' then
        if have() then return false, 'have_one' end
        if not OnPatrol() then return false, 'off_duty' end
        local veh, why = my_car()
        if not veh then say('info', why .. '.') return false, 'no_car' end
        if asking then return false, 'busy' end
        asking = true
        SetTimeout(5000, function() asking = false end)
        TriggerServerEvent('c3r:partner:request')
        return true
    end
    if name == 'dismiss' and ped then release('dismissed') return true end -- (down with no medic coming: sent off too)
    if not up() then
        say('info', have() and L('Your partner is down.') or L('You have no partner. Ask for one: G ▸ Partner.'), 3500)
        return false, 'no_partner'
    end
    if name == 'holster' then
        busy, chase_ped, Fired = false, nil, {}
        holster()
        retask()
        return true
    end
    if name == 'uniform' then
        if not wear_mine(ped, false) then say('info', L("They can't wear your uniform (another model)."), 3500) return false, 'model' end
        return true
    end
    if not PartnerRules.may_order(name, shots_on()) then
        say('alert', L('Not while shots are being fired.'), 3000)
        return false, 'shots'
    end
    if busy then say('info', L('Busy.'), 2000) return false, 'busy' end
    if name == 'follow' then
        if mode == 'door' then leave_door() end
        mode, chase_ped, told_follow = 'follow', nil, Stop
        retask()
        return true
    end
    if name == 'hold' then mode, chase_ped = 'hold', nil retask() return true end
    if name == 'in' then
        chase_ped = nil
        mode = GetVehiclePedIsIn(PlayerPedId(), false) ~= 0 and 'ride' or 'seated'
        retask()
        return true
    end
    if name == 'search_car' then
        if stop_car(Stop) then job(name, nil) return true end
        local veh = (not Stop or Casual(Stop)) and car_here()
        if not veh then
            say('info', L('No car to search.'), 3000)
            return false, 'no_car'
        end
        -- a callout's car, a parked one: it becomes the stop first, as for the officer's own G ▸ Vehicle ▸ Search
        busy = true
        CreateThread(function()
            if Stop then
                TriggerServerEvent('c3r:stop:act', 'cancel')
                wait_until(2000, function() return Stop == nil end)
            end
            if not Stop then RequestVehicle(veh) end
            local ok = wait_until(4000, function() return Stop ~= nil and Stop.veh == veh end)
            busy = false
            if ok and up() then job(name, nil) else say('info', L("Couldn't search that car."), 3000) end
        end)
        return true
    end
    if not ABLE[name] then return false, 'unknown' end
    local list, o = fits(name), nil
    for _, x in ipairs(list) do if x.net == net then o = x end end
    o = o or (net == nil and nearest(list))
    if not o then
        say('info', name == 'chase' and L('Nobody running.') or L('Nobody for that.'), 3000)
        return false, 'nobody'
    end
    if name == 'chase' then
        if hurt then say('info', L("They're hurt: they can't run."), 3000) return false, 'hurt' end
        chase_ped, mode = o.ped, 'chase'
        retask()
        return true
    end
    job(name, o)
    return true
end
exports('partnerOrder', PartnerOrder)

-- An officer's partner (theirs or anyone's): never force deleted (client/stop.lua's /fdp, /fdv).
function IsPartner(p)
    if p == ped then return true end
    local ok, on = pcall(function() return Entity(p).state.c3rPartner end)
    return ok and on == true
end

-- Within dist of p and on their feet: the runner isn't lost while the partner's on them (client/backup.lua).
function PartnerNear(p, dist)
    return up() and not hurt and #(pos(ped) - p) < dist
end

-- ─── G ▸ Partner ──────────────────────────────────────────────────────────────

local function people_item(lv, name, label, icon, shots)
    local list = fits(name)
    if #list == 0 then return nil end
    local off = shots and PartnerRules.CLOSE_IN[name] and L('Shots fired') or busy and L('Busy') or nil
    if #list == 1 then return { action = 'partner:' .. name, arg = list[1].net, label = label, icon = icon, off = off } end
    local items = {}
    for _, o in ipairs(list) do items[#items + 1] = { action = 'partner:' .. name, arg = o.net, label = role_name(o), icon = icon, off = off } end
    lv['partner_' .. name] = { title = label, items = items }
    return { label = label, icon = icon, to = 'partner_' .. name, off = off }
end

-- -> the slice's items, and any levels it opens onto (one per order with several people to pick from)
function PartnerWheel()
    local lv = {}
    if not up() then
        local off
        if P.enabled == false then off = L('Turned off on this server')
        elseif have() then off = L('Your partner is down')
        elseif GetGameTimer() < next_one then off = L('In %d s'):format(math.ceil((next_one - GetGameTimer()) / 1000))
        else local _, why = my_car() off = why end
        local items = { { action = 'partner:request', label = L('Request partner'), icon = 'people', off = off } }
        if have() then items[2] = { action = 'partner:dismiss', label = L('Stand them down'), icon = 'wave' } end
        return items, lv
    end
    local shots = shots_on()
    local items = {
        { action = 'partner:follow', label = L('Follow me'), icon = 'follow' },
        { action = 'partner:hold', label = L('Hold here'), icon = 'hand' },
        { action = 'partner:in', label = L('Get in the car'), icon = 'in' },
    }
    local function add(it) if it then items[#items + 1] = it end end
    add(people_item(lv, 'chase', L('Chase'), 'walk', shots))
    add(people_item(lv, 'cuff', L('Cuff'), 'cuffs', shots))
    add(people_item(lv, 'frisk', L('Frisk'), 'search', shots))
    add(people_item(lv, 'escort', L('Escort'), 'escort', shots))
    add(people_item(lv, 'seat', L('Seat in car'), 'in', shots))
    local s = Stop
    if stop_car(s) or ((not s or Casual(s)) and car_here()) then
        add({ action = 'partner:search_car', label = L('Search vehicle'), icon = 'car', off = shots and L('Shots fired') or busy and L('Busy') or nil })
    end
    if drawn() then add({ action = 'partner:holster', label = L('Holster'), icon = 'hand' }) end
    add({ action = 'partner:uniform', label = L('Match my uniform'), icon = 'id' })
    add({ action = 'partner:dismiss', label = L('Dismiss'), icon = 'wave' })
    return items, lv
end

-- ─── the officer's own tasks done by the partner ──────────────────────────────

-- client/stop.lua: the ped doing an officer's task. The partner when it was them told to (and only that once).
function PartnerDoer(name, net)
    local d = PartnerDoing
    if d and d.name == name and (d.net == nil or d.net == net) and GetGameTimer() < d['until'] and d.ped == ped and up() then
        PartnerDoing = nil
        return d.ped
    end
    return nil
end

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() and ped and DoesEntityExist(ped) then DeleteEntity(ped) end
end)
