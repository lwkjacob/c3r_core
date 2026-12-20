--[[
    c3r — client: picking the car to stop, how its driver pulls over, and what they do after.
    The server decides everything about the driver; this side moves the ped and the car, which only
    the entity's owner can do, so the officer takes control of both for the length of the stop.
]]

-- { veh, veh_net, ped / ped_net (the driver), occ = { [net] = { net, ped, seat, role, look, out, following, task, doing,
--   questions, fleeing, escaped, cuffed, escorted, seated } }, hint = { slow, flee, bail }, categories, stopped, mode,
--   manual, pursuit, towed, lost_on_foot, foot (someone on foot: veh is 0), parked (walked up to a car standing still),
--   empty (a car with nobody in it: no ped) }
Stop = nil
local clipboard = nil -- the ticket clipboard prop while it's out (true while it loads)
Custody = {}         -- [net] = { ped, car }: arrested and sitting in the back of the officer's car, until booked
                     -- (global: client/backup.lua's prisoner transport takes them from here)
local towing = {}     -- [entity] = true: tow trucks and drivers out on a job, removed if c3r stops mid-tow

-- Backup units (client/backup.lua) and the tow truck: never something to pull over, talk to or tow. Tagged on the
-- entity (other officers' games see it too) and kept here (a server in state bag strict mode won't replicate the tag).
BackupEnts = {}
function IsBackup(ent)
    if BackupEnts[ent] then return true end
    local ok, tag = pcall(function() return Entity(ent).state.c3rBackup end)
    return ok and tag == true
end
function TagBackup(ent)
    BackupEnts[ent] = true
    pcall(function() Entity(ent).state:set('c3rBackup', true, true) end)
end

local function log(fmt, ...)
    if Config.Debug then print(('[c3r] ' .. fmt):format(...)) end
end

local function label(key)
    local text = GetLabelText(key)
    return text ~= 'NULL' and text or nil
end

-- GTA paint (rgb) -> the nearest of lwk_control's colour words, so the plate readout can say it.
local COLOURS = {
    { 'Black', 15, 15, 18 }, { 'Grey', 90, 92, 95 }, { 'Silver', 165, 168, 172 }, { 'White', 235, 235, 235 },
    { 'Red', 170, 20, 20 }, { 'Maroon', 85, 15, 22 }, { 'Orange', 220, 110, 25 }, { 'Yellow', 230, 200, 35 },
    { 'Gold', 175, 140, 60 }, { 'Bronze', 140, 90, 50 }, { 'Beige', 205, 185, 145 }, { 'Brown', 95, 60, 35 },
    { 'Green', 35, 110, 45 }, { 'Blue', 30, 70, 170 }, { 'Purple', 95, 40, 125 }, { 'Pink', 225, 110, 165 },
}

local function colour_name(r, g, b)
    local best, best_d
    for _, c in ipairs(COLOURS) do
        local d = (r - c[2]) ^ 2 + (g - c[3]) ^ 2 + (b - c[4]) ^ 2
        if not best_d or d < best_d then best, best_d = c[1], d end
    end
    return best
end

-- Network control, so tasks stick (temp actions don't work on another player's copy of the ped).
local function control(ent)
    local deadline = GetGameTimer() + 1500
    while not NetworkHasControlOfEntity(ent) and GetGameTimer() < deadline do
        NetworkRequestControlOfEntity(ent)
        Wait(0)
    end
    return NetworkHasControlOfEntity(ent)
end

-- IsPedMale comes back as 1 / 0, not a boolean; sent as is, the server's `== true` made every ped a woman.
local function is_male(ped)
    local m = IsPedMale(ped)
    return m == true or m == 1
end

local function wait_until(ms, done)
    local deadline = GetGameTimer() + ms
    while not done() and GetGameTimer() < deadline do Wait(200) end
    return done()
end

-- For client/staged.lua: what the officer's game knows about a car, the way a stop sends it.
function VehicleInfo(veh)
    local model = GetEntityModel(veh)
    return { make = label(GetMakeNameFromVehicleModel(model)),
             model = label(GetDisplayNameFromVehicleModel(model)) or GetDisplayNameFromVehicleModel(model),
             color = colour_name(GetVehicleColor(veh)) }
end
IsMale = is_male

local function load_dict(dict)
    RequestAnimDict(dict)
    wait_until(1000, function() return HasAnimDictLoaded(dict) end)
    return HasAnimDictLoaded(dict)
end

-- A walking style (drunk, say), which also changes how they stand.
local function walk_style(ped, set)
    RequestAnimSet(set)
    if wait_until(1000, function() return HasAnimSetLoaded(set) end) then SetPedMovementClipset(ped, set, 1.0) end
end

-- ─── picking the car ──────────────────────────────────────────────────────────
-- The target key in a police car puts a red circle on the road ahead that moves with the car. Drive so
-- it sits under the car you want: it locks on and lifts. Then lights, siren or the horn tell them to pull
-- over. The key again, or letting them get too far away, lets go.

local function police_car()
    local me = PlayerPedId()
    local veh = GetVehiclePedIsIn(me, false)
    -- any car you drive on duty: addon police cars often aren't GTA's emergency class
    if veh == 0 or GetPedInVehicleSeat(veh, -1) ~= me then return nil end
    return veh
end

local targeting, locked, asking = false, nil, false

-- The point on the road the circle marks: Config.Target.distance ahead of the patrol car, on the ground.
local function circle_point(own)
    local p = GetOffsetFromEntityInWorldCoords(own, 0.0, Config.Target.distance, 0.0)
    local ok, z = GetGroundZFor_3dCoord(p.x, p.y, p.z + 2.0, false)
    return vector3(p.x, p.y, ok and z or p.z - 0.5)
end

-- The AI-driven car whose centre is over the circle, if any.
local function car_under(own, p)
    local best, best_d
    for _, veh in ipairs(GetGamePool('CVehicle')) do
        if veh ~= own and GetVehicleClass(veh) ~= 18 and not IsBackup(veh) then
            local c = GetEntityCoords(veh)
            local d = #(vector2(c.x, c.y) - vector2(p.x, p.y))
            local driver = GetPedInVehicleSeat(veh, -1)
            if d < Config.Target.radius and (not best_d or d < best_d) and driver ~= 0 and not IsPedAPlayer(driver)
                and not IsEntityDead(driver) then
                best, best_d = veh, d
            end
        end
    end
    return best
end

local function ring(x, y, z, size, alpha)
    local c = Config.Target.color
    DrawMarker(23, x, y, z, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, size, size, 1.0, c[1], c[2], c[3], alpha,
        false, false, 2, false, nil, nil, false)
end

local function stop_targeting(reason)
    targeting, locked, asking = false, nil, false
    if reason then Prompt('target', 'info', L('Pull-over cancelled'), reason, 3500) else ClearPrompt('target') end
end

local function target_key() return KeyName('+c3r_target', 'Shift') end

-- Everyone in the car, networked (ambient traffic often isn't, and then the server can't see it), then
-- the request. people: { { seat, net, male } }, the driver first.
local function request_stop(veh, opts)
    if LocalPlayer.state.c3rService == 'ambulance' then return end -- (medics don't pull people over)
    asking = true
    CreateThread(function()
        local people = {}
        for seat = -1, GetVehicleMaxNumberOfPassengers(veh) - 1 do
            local ped = GetPedInVehicleSeat(veh, seat)
            if ped ~= 0 and not IsPedAPlayer(ped) then people[#people + 1] = { seat = seat, ped = ped } end
        end
        local ents = { veh }
        for _, p in ipairs(people) do ents[#ents + 1] = p.ped end
        for _, e in ipairs(ents) do
            if not NetworkGetEntityIsNetworked(e) then NetworkRegisterEntityAsNetworked(e) end
        end
        local ok = wait_until(1500, function()
            for _, e in ipairs(ents) do
                if not NetworkGetEntityIsNetworked(e) then return false end
            end
            return true
        end)
        local empty = opts and opts.empty
        if not ok or (not empty and (not people[1] or people[1].seat ~= -1)) or (empty and people[1]) then
            asking = false
            return log('could not network %s', GetVehicleNumberPlateText(veh))
        end
        local list = {}
        for i, p in ipairs(people) do list[i] = { seat = p.seat, net = PedToNet(p.ped), male = is_male(p.ped), look = ReadLook(p.ped) } end
        local model = GetEntityModel(veh)
        log('asking to stop %s (%d aboard)', GetVehicleNumberPlateText(veh), #list)
        if opts and opts.contact then opts.contact = PedToNet(opts.contact) end
        TriggerServerEvent('c3r:stop:start', VehToNet(veh), list, {
            make = label(GetMakeNameFromVehicleModel(model)),
            model = label(GetDisplayNameFromVehicleModel(model)) or GetDisplayNameFromVehicleModel(model),
            color = colour_name(GetVehicleColor(veh)),
        }, opts)
        SetTimeout(4000, function() asking = false end) -- refused or lost: the signal can be given again
    end)
end

-- Siren scripts (LVC, Lux) take the horn and siren keys for themselves: once disabled, a press only shows up as a disabled one.
local function just_pressed(key) return IsControlJustPressed(0, key) or IsDisabledControlJustPressed(0, key) end
local HORN, SIREN_KEYS = 86, { 19, 80 } -- (their siren on/off, and held siren)

CreateThread(function()
    local next_scan, siren_was = 0, false
    while true do
        local own = targeting and police_car()
        if targeting and (not own or Stop or not OnPatrol()) then
            stop_targeting()
            own = nil
        end
        if own and locked then
            local c = GetEntityCoords(locked)
            if not DoesEntityExist(locked) or #(c - GetEntityCoords(own)) > Config.Target.lose_distance then
                stop_targeting(L('They got too far away.'))
            else
                ring(c.x, c.y, c.z - 0.25, 3.6, 210) -- lifted onto the car
                -- the signal: lights switched on, a tap of the horn, or with the lights already on, the siren
                local siren = IsVehicleSirenOn(own)
                local signal = (siren and not siren_was) or just_pressed(HORN)
                for _, key in ipairs(SIREN_KEYS) do signal = signal or (siren and just_pressed(key)) end
                if not asking and signal then request_stop(locked) end
                siren_was = siren
            end
            Wait(0)
        elseif own then
            local p = circle_point(own)
            ring(p.x, p.y, p.z + 0.05, 4.2, 150)
            if GetGameTimer() >= next_scan then -- the search walks every car: a few times a second is plenty
                next_scan = GetGameTimer() + 150
                local car = car_under(own, p)
                if car then
                    locked, siren_was = car, IsVehicleSirenOn(own)
                    Prompt('target', 'alert', L('Vehicle locked'), siren_was
                        and L('Your lights are on: use the siren or tap the horn to signal the driver to pull over.')
                        or L('Turn on your lights or siren, or tap the horn, to signal the driver to pull over.'))
                end
            end
            Wait(0)
        else
            Wait(250)
        end
    end
end)

-- The vehicle menu on a car that isn't stopped (radial.lua): it becomes a quiet stop first (whoever's at the
-- wheel stays put; nobody in it: just the car), then the action is done.
local queued = nil
function RequestVehicle(veh, action)
    if Stop or asking or not DoesEntityExist(veh) then return end
    local driver = GetPedInVehicleSeat(veh, -1)
    local anyone = false
    for seat = -1, GetVehicleMaxNumberOfPassengers(veh) - 1 do
        local p = GetPedInVehicleSeat(veh, seat)
        anyone = anyone or (p ~= 0 and not IsPedAPlayer(p))
    end
    if anyone and (driver == 0 or IsPedAPlayer(driver)) then return end -- passengers with nobody at the wheel: leave it
    queued = action
    request_stop(veh, anyone and { parked = true } or { empty = true })
end

-- Their face and clothes, so they look the same if they're met again (server/stops.lua meet): 12 components
-- (drawable, texture) and the hat, glasses, ears, watch and bracelet props (index, texture; -1 = none).
function ReadLook(ped)
    local c, p = {}, {}
    for comp = 0, 11 do
        c[#c + 1] = GetPedDrawableVariation(ped, comp)
        c[#c + 1] = GetPedTextureVariation(ped, comp)
    end
    for _, prop in ipairs({ 0, 1, 2, 6, 7 }) do
        p[#p + 1] = GetPedPropIndex(ped, prop)
        p[#p + 1] = GetPedPropTextureIndex(ped, prop)
    end
    return { c = c, p = p }
end

-- Walking up to anyone (menu.lua's E with no stop on): someone sitting in a car that's standing still is a stop
-- of that car where it is; someone on foot is a stop of just them. pa: an order shouted from a distance, gun on them
-- (client/pa.lua): they do that, and no menu.
local cuff_on_start -- { ped, until }: who CuffDowned asked for, cuffed as soon as the stop on them starts (if it does soon)

-- Someone on the ground (client/medical.lua's wheel): cuffed where they lie. Not on this stop: they become it.
function CuffDowned(ped)
    local s = Stop
    local o = s and NetworkGetEntityIsNetworked(ped) and s.occ[PedToNet(ped)]
    if o then return TriggerServerEvent('c3r:stop:act', 'cuff', 'down', o.net) end
    if s then return Prompt('stop', 'info', L('Busy'), L('Finish the stop you are on first.'), 4000) end
    cuff_on_start = { ped = ped, ['until'] = GetGameTimer() + 5000 }
    RequestContact(ped)
end

function RequestContact(ped, pa)
    if not DoesEntityExist(ped) or (not pa and (Stop or asking)) then return end
    if LocalPlayer.state.c3rService == 'ambulance' -- (a medic talks to the people on their call, no one else)
        and not (NetworkGetEntityIsNetworked(ped) and Entity(ped).state.c3r_person) then return end
    local veh = GetVehiclePedIsIn(ped, false)
    if veh ~= 0 then
        local driver = GetPedInVehicleSeat(veh, -1)
        if GetEntitySpeed(veh) > 1.0 or (driver ~= 0 and IsPedAPlayer(driver)) then return end
        if driver ~= 0 then return request_stop(veh, { parked = true, contact = ped }) end
        -- (nobody at the wheel, like the back of a patrol car: no stop of the car, just them, where they sit)
    end
    asking = true
    CreateThread(function()
        if not NetworkGetEntityIsNetworked(ped) then NetworkRegisterEntityAsNetworked(ped) end
        if wait_until(1500, function() return NetworkGetEntityIsNetworked(ped) end) then
            TriggerServerEvent('c3r:stop:start', nil, { { net = PedToNet(ped), male = is_male(ped), look = ReadLook(ped),
                cuffed = IsPedCuffed(ped) or nil, pa = pa or nil } }, nil, { foot = true })
        end
        SetTimeout(4000, function() asking = false end)
    end)
end

-- Who in the stop's car can be ordered: not in cuffs, running or gone. -> nets in the car, nets out of it
function VehicleFree(s)
    local inside, outside = {}, {}
    for net, o in pairs(s.occ) do
        if DoesEntityExist(o.ped) and not IsEntityDead(o.ped) and not o.cuffed and not o.fleeing and not o.escaped then
            if IsPedInVehicle(o.ped, s.veh, false) then inside[#inside + 1] = net elseif o.out then outside[#outside + 1] = net end
        end
    end
    return inside, outside
end

-- search_car | tow | all_out | all_in, on the stop's car
function VehicleAction(s, action)
    if action == 'all_out' or action == 'all_in' then
        local inside, outside = VehicleFree(s)
        for _, net in ipairs(action == 'all_out' and inside or outside) do
            TriggerServerEvent('c3r:stop:act', action == 'all_out' and 'exit' or 'back', nil, net)
        end
    elseif action == 'tow' then -- through dispatch (its voice, "tow truck en route for the ..."), like asking by radio
        CallBackup('tow')
    elseif action == 'search_car' then
        TriggerServerEvent('c3r:stop:act', action, nil, s.ped_net)
    end
end

-- "Run plate": the record as a card (nil: no such car near enough to have papers made up)
RegisterNetEvent('c3r:plateResult', function(plate, v)
    if not v then return Prompt('plate', 'info', L('Plate %s'):format(tostring(plate)), L('No record.'), 6000) end
    local bad = v.stolen or v.bolo or v.reg_valid == false or v.ins_valid == false
    local car = table.concat({ v.year or '', v.make or '', v.model or '' }, ' '):gsub('%s+', ' '):match('^%s*(.-)%s*$')
    local text = L('%s%s. Registered to %s. Registration %s, insurance %s.'):format(car ~= '' and car or L('Vehicle'),
        v.color and (', ' .. v.color:lower()) or '', v.owner or L('nobody on file'), v.reg_valid == false and L('EXPIRED') or L('valid'),
        v.ins_valid == false and L('NONE') or L('valid'))
    if v.stolen then text = text .. ' ' .. L('REPORTED STOLEN.') end
    if v.bolo then text = text .. ' ' .. L('BOLO: %s.'):format(tostring(v.bolo_reason or L('on file'))) end
    Prompt('plate', bad and 'alert' or 'ok', L('Plate %s'):format(tostring(v.plate or plate)), text, 12000)
end)

-- A plate run that isn't on file (the server's LookupPlate): the car with that plate near the officer, if any,
-- as their game sees it: make, model, colour, and whether a man or a woman is at the wheel. ours: not ordinary traffic
-- (an emergency or military vehicle, an aircraft or boat, a script's car, a player's): nothing's wrong with its papers.
local NOT_TRAFFIC = { [13] = true, [14] = true, [15] = true, [16] = true, [18] = true, [19] = true, [21] = true }
RegisterNetEvent('c3r:describePlate', function(plate, id)
    local me = GetEntityCoords(PlayerPedId())
    for _, veh in ipairs(GetGamePool('CVehicle')) do
        local p = (GetVehicleNumberPlateText(veh) or ''):upper():gsub('[^%w]', '')
        if p == plate and #(GetEntityCoords(veh) - me) < 150.0 then
            local model, at_wheel = GetEntityModel(veh), GetPedInVehicleSeat(veh, -1)
            local driver = nil
            if at_wheel ~= 0 and not IsPedAPlayer(at_wheel) then driver = is_male(at_wheel) end
            return TriggerServerEvent('c3r:describedPlate', id, {
                make = label(GetMakeNameFromVehicleModel(model)),
                model = label(GetDisplayNameFromVehicleModel(model)) or GetDisplayNameFromVehicleModel(model),
                color = colour_name(GetVehicleColor(veh)), driver = driver,
                ours = (NOT_TRAFFIC[GetVehicleClass(veh)] or IsEntityAMissionEntity(veh)
                    or (at_wheel ~= 0 and IsPedAPlayer(at_wheel))) and true or nil,
            })
        end
    end
    TriggerServerEvent('c3r:describedPlate', id, nil)
end)

-- The PA's "pull over": the locked car is signalled, like lights or the horn. -> true when it was
function Targeting() return targeting end -- (client/staged.lua leaves the officer alone while they pick a car)

function PaPullOver()
    if Stop or asking then return false end
    if not (targeting and locked and DoesEntityExist(locked)) then
        Prompt('target', 'info', L('Nothing to pull over'), L('Lock onto a car with %s first.'):format(target_key()), 3500)
        return false
    end
    request_stop(locked)
    return true
end

local last_toggle = 0
local function toggle_target()
    if GetGameTimer() - last_toggle < 300 then return end -- the key mapping and the control poll below both fired
    last_toggle = GetGameTimer()
    if Stop then return end -- during a stop, the mode key has "Stop pullover"
    if targeting then return stop_targeting() end
    -- off duty or on foot: say nothing (Left Shift is also sprint, so it's pressed all the time)
    if not OnPatrol() or not police_car() then return end
    targeting = true
    Prompt('target', 'alert', L('Pick a vehicle'),
        L('Drive so the red circle sits under the car you want to stop. %s again to cancel.'):format(target_key()))
end

RegisterCommand('+c3r_target', toggle_target, false)
RegisterCommand('-c3r_target', function() end, false)
RegisterKeyMapping('+c3r_target', L('Pick a car to pull over / cancel (c3r)'), 'keyboard', Config.TargetKey)

-- FiveM's key mapping doesn't always fire for Left Shift in a car, so read the game's own control too
-- (21 is Left Shift). Only while driving on duty, and only for the default key.
CreateThread(function()
    while true do
        if Config.TargetKey == 'LSHIFT' and OnPatrol() and police_car() then
            if IsDisabledControlJustPressed(0, 21) then toggle_target() end
            Wait(0)
        else
            Wait(500)
        end
    end
end)

-- ─── pulling over ─────────────────────────────────────────────────────────────

-- Stopped: a straight brake, then wait there with the engine running.
local function hold(s)
    if not s.ped then return end -- nobody at the wheel to hold it
    TaskVehicleTempAction(s.ped, s.veh, 27, 1500)
    SetTimeout(1500, function()
        if Stop == s and not s.mode and IsPedInVehicle(s.ped, s.veh, false) then
            TaskVehicleTempAction(s.ped, s.veh, 1, 10000000)
        end
    end)
end

-- Is p on a road running the same way as heading h (either direction), not on a street that crosses it?
local function along_road(p, h)
    local ok, _, nh = GetClosestVehicleNodeWithHeading(p.x, p.y, p.z, 1, 3.0, 0)
    if not ok then return false end
    local d = math.abs((nh - h + 180.0) % 360.0 - 180.0)
    return math.min(d, 180.0 - d) < 25.0
end

-- Near a junction: a road node within 12 m of p (flat distance: roads climb) belonging to a street that
-- crosses heading h. 12 nodes: on a wide road the nearest few all belong to the road itself.
local function near_junction(p, h)
    for n = 1, 12 do
        local ok, node, nh = GetNthClosestVehicleNodeWithHeading(p.x, p.y, p.z, n, 1, 3.0, 0)
        if ok and #(vector2(node.x, node.y) - vector2(p.x, p.y)) < 12.0 then
            local d = math.abs((nh - h + 180.0) % 360.0 - 180.0)
            if math.min(d, 180.0 - d) > 60.0 then return true end
        end
    end
    return false
end

-- Somewhere to stop that no parked car is already in (moving traffic will have passed by then).
local function clear(p, own)
    for _, v in ipairs(GetGamePool('CVehicle')) do
        local c = GetEntityCoords(v)
        if v ~= own and GetEntitySpeed(v) < 0.5 and #(vector2(c.x, c.y) - vector2(p.x, p.y)) < 4.0 then return false end
    end
    return true
end

-- How far right of p the kerb is, out to `max` m (GTA's road boundary, which is the far side of the
-- pavement, so the kerb can't be past it). Walking out in 25 cm steps from 1.5 m, a kerb is a rise of
-- 8-40 cm over 50 cm (kerbs can be rounded) with flat pavement behind it; road camber is under 1 cm a step, and a hillside or verge keeps
-- climbing. nil: no kerb (a country road or a bridge). The boundary itself can't be used as the kerb:
-- drivers sent there park on the pavement.
local function ground(q)
    return GetGroundZFor_3dCoord(q.x, q.y, q.z + 2.0, false)
end

local function kerb_distance(p, right, max)
    local zs, n = {}, math.floor((max - 0.5) / 0.25) -- ground height every 25 cm out from 0.5 m
    for i = 0, n do
        local ok, z = ground(p + right * (0.5 + i * 0.25))
        zs[i] = ok and z or nil
    end
    for i = 4, n - 2 do -- from 1.5 m out (zs has holes where a probe found nothing: no #zs)
        local z0, z, z2 = zs[i - 2], zs[i], zs[i + 2]
        if z0 and z and z2 and z - z0 > 0.08 and z - z0 < 0.4 and math.abs(z2 - z) < 0.06 then
            return 0.5 + (i - 1) * 0.25 -- the middle of the rise
        end
    end
end

-- Pull a spot in towards the lane until it's level with the road beside it: up on a pavement, a verge or
-- a kerb's slope it would stand higher. lane = the point in the lane level with it. -> lateral offset
local function at_road_level(lane, right, side)
    local ok, road = ground(lane)
    if not ok then return side end
    while side > 0.0 do
        local found, z = ground(lane + right * side)
        if not found or z - road < 0.06 then break end
        side = side - 0.5
    end
    return math.max(side, 0.0)
end

local function half_width(veh)
    local min, max = GetModelDimensions(GetEntityModel(veh))
    return (max.x - min.x) / 2
end

local function diff(a, b) return math.abs((a - b + 180.0) % 360.0 - 180.0) end

-- The road ahead of the car, every 5 m out to `max` m, following its bends: each step goes 5 m along the
-- current heading and takes the heading of the nearest road node running roughly the same way (a node at
-- a sharp angle belongs to a crossing street: ignored, so the trace stays on this road). Positions stay
-- in the car's own lane. -> { { pos, h, dist }, ... }
local function trace_road(veh, max)
    local pos, h, out = GetEntityCoords(veh), GetEntityHeading(veh), {}
    for dist = 5.0, max, 5.0 do
        local r = math.rad(h)
        pos = pos + vector3(-math.sin(r), math.cos(r), 0.0) * 5.0
        for n = 1, 4 do
            local ok, node, nh = GetNthClosestVehicleNodeWithHeading(pos.x, pos.y, pos.z, n, 1, 3.0, 0)
            if ok and #(vector2(node.x, node.y) - vector2(pos.x, pos.y)) < 10.0 then
                if diff(nh, h) > 90.0 then nh = (nh + 180.0) % 360.0 end
                if diff(nh, h) < 35.0 then
                    h, pos = nh, vector3(pos.x, pos.y, node.z) -- the road's height too: it climbs and dips
                    break
                end
            end
        end
        out[#out + 1] = { pos = pos, h = h, dist = dist }
    end
    return out
end

-- Where the car's centre should stop level with lane point `lane` (road heading h): its right side
-- `kerb_gap` off the kerb. No kerb: GTA's road boundary less kerb_inset, at most 2.5 m out (the boundary
-- can be the far side of a verge or pavement). Either way pulled in to road level.
-- -> spot, room (a kerb was found, or there's at least half a metre of road to the right: a big junction
-- has neither, it's open tarmac with no edge)
local function edge_at(lane, h, half)
    local r = math.rad(h)
    local right = vector3(math.cos(r), math.sin(r), 0.0)
    local found, edge = GetRoadBoundaryUsingHeading(lane.x, lane.y, lane.z, h)
    local out = found and edge - lane
    local side = out and out.x * right.x + out.y * right.y or nil
    local kerb = kerb_distance(lane, right, side and math.min(side + 0.5, 9.0) or 6.0)
    local stop
    if kerb then
        stop = kerb - half - Config.Pullover.kerb_gap
    elseif side and side > 0.0 then
        stop = math.min(side - Config.Pullover.kerb_inset, 2.5)
    else
        stop = 1.5 -- no edge found at all: half a lane over
    end
    stop = at_road_level(lane, right, math.max(0.0, stop))
    log('  %s, stop %.2f m right', kerb and ('kerb %.2f m'):format(kerb) or 'no kerb', stop)
    return lane + right * stop, kerb ~= nil or stop >= 0.5
end

-- Where to stop, the way a driver picks a spot: further along the road they're on (following its bends,
-- never into a side street), out of the junction (both the spot and where they roll on to), and not
-- where a car is already parked (at the spot or where they roll on to). A few distances are tried,
-- nearest to `dist` first; one per frame. -> spot, road heading there, final point (the roll-on end,
-- measured on the road a little further on, so it follows a bend instead of cutting into its kerb)
local function kerb_point(veh, dist, min_dist)
    local trace = trace_road(veh, dist + 60.0)
    local half = half_width(veh)
    local roll_steps = math.max(1, math.floor(Config.Pullover.straighten / 5.0 + 0.5))
    local fallback, tried = nil, {}
    for _, extra in ipairs({ 0.0, -10.0, 10.0, -15.0, 20.0, 30.0, 45.0 }) do
        local want = math.max(min_dist, dist + extra) -- never so close they'd overshoot it and turn back
        local i = math.max(1, math.min(#trace - roll_steps, math.floor(want / 5.0 + 0.5)))
        local t, t2 = trace[i], trace[i + roll_steps]
        if t and t2 and not tried[i] then
            tried[i] = true
            local spot, room = edge_at(t.pos, t.h, half)
            local final = edge_at(t2.pos, t2.h, half)
            local junction = not room or near_junction(spot, t.h) or near_junction(final, t2.h)
            if not junction and clear(spot, veh) and clear(final, veh) then
                log('stop point %.0f m ahead', t.dist)
                return spot, t.h, final
            end
            if not junction and not (fallback and not fallback.junction) then
                fallback = { spot, t.h, final, junction = false } -- second best: a parked car near, out of the junction
            end
            fallback = fallback or { spot, t.h, final, junction = true } -- last resort: the nearest spot
            Wait(0) -- each try is ~70 ground probes and two passes over every car: spread them out
        end
    end
    log('stop point: no clear spot (%s)', fallback and (fallback.junction and 'nearest' or 'a parked car near') or 'none')
    if fallback then return fallback[1], fallback[2], fallback[3] end
    local h = GetEntityHeading(veh)
    return GetOffsetFromEntityInWorldCoords(veh, 0.0, dist, 0.0), h,
        GetOffsetFromEntityInWorldCoords(veh, 0.0, dist + Config.Pullover.straighten, 0.0)
end

local function angle_off(veh, h) return math.abs((GetEntityHeading(veh) - h + 180.0) % 360.0 - 180.0) end

-- The automatic pull-over stands down when the stop ends, or the officer takes over with the mode key.
local function gone(s) return Stop ~= s or s.manual end

-- The car and everyone in it on this officer's game for the length of the stop. -> false: can't, called off
local function claim(s)
    if not ((s.foot or control(s.veh)) and (not s.ped or control(s.ped))) then
        log('cancelled: no network control of the car or driver')
        TriggerServerEvent('c3r:stop:act', 'cancel')
        return false
    end
    if not s.foot then
        SetEntityAsMissionEntity(s.veh, true, true)
        SetNetworkIdCanMigrate(s.veh_net, false) -- keep them on this officer's game while they're stopped
    end
    for net, o in pairs(s.occ) do
        if control(o.ped) then
            SetEntityAsMissionEntity(o.ped, true, true)
            SetNetworkIdCanMigrate(net, false)
            SetBlockingOfNonTemporaryEvents(o.ped, true)
            SetPedKeepTask(o.ped, true)
        end
    end
    return true
end

local function pull_over(s)
    if not claim(s) or gone(s) then return end -- or called off while we waited for control
    Wait(s.hint.slow and 2500 or 800) -- noticing the lights takes a moment (longer when drunk)
    -- Mid-turn at a junction? They finish the turn first and pull over on the road they end up on: a spot
    -- picked from a diagonal heading lands on the corner. (They're still on their own driving task here.)
    wait_until(5000, function()
        return gone(s) or along_road(GetEntityCoords(s.veh), GetEntityHeading(s.veh))
    end)
    if gone(s) then return end
    SetVehicleIndicatorLights(s.veh, 0, true) -- right
    -- Brake down to pulling-over speed first: the straight-line driving below doesn't brake on its own,
    -- and from highway speed a car would coast a long way past its spot.
    wait_until(8000, function()
        if gone(s) or GetEntitySpeed(s.veh) <= Config.Pullover.speed + 2.0 then return true end
        TaskVehicleTempAction(s.ped, s.veh, 1, 400)
        return false
    end)
    if gone(s) then return end
    local model, style = GetEntityModel(s.veh), Config.Pullover.driving_style
    -- far enough ahead to slow down in: about 3 s of travel at their speed, never less than Config's
    local min_dist = math.max(15.0, GetEntitySpeed(s.veh) * 2.5)
    local spot, road_h, final = kerb_point(s.veh, math.max(Config.Pullover.ahead, GetEntitySpeed(s.veh) * 3.0), min_dist)
    if gone(s) then return end
    local r = math.rad(road_h)
    local right = vector3(math.cos(r), math.sin(r), 0.0)
    -- Two points, the way a driver does it: in towards the kerb but not onto it, then a slow glide along it
    -- onto the final spot. Steering straight at the kerb ends nose-in, with the front wheel against it.
    local approach = spot - right * Config.Pullover.glide
    -- On a bend a straight line cuts the inside corner over the pavement: follow the road there instead.
    local bend = angle_off(s.veh, road_h) > 15.0
    if bend then
        style = Config.Pullover.bend_style
        log('on a bend: following the road to the spot')
    end
    TaskVehicleDriveToCoord(s.ped, s.veh, approach.x, approach.y, approach.z, Config.Pullover.speed, 0, model, style,
        1.5, true)
    -- there, or stopped close to it (the AI gave up on the exact point). Stopped far from it means stuck
    -- behind traffic: keep waiting, up to the timeout.
    -- Never let them wander off: more than 25 m past the planned stop and they just brake where they are.
    local origin, limit = GetEntityCoords(s.veh), #(final - GetEntityCoords(s.veh)) + 25.0
    local function strayed() return #(GetEntityCoords(s.veh) - origin) > limit end
    local started, still_since = GetGameTimer(), nil
    wait_until(Config.Pullover.timeout_ms, function()
        local moving = GetEntitySpeed(s.veh) > 0.5 or GetGameTimer() - started < 3000
        still_since = not moving and (still_since or GetGameTimer()) or nil
        local d = #(GetEntityCoords(s.veh) - approach)
        return gone(s) or strayed() or d < 3.0 or (d < 8.0 and still_since and GetGameTimer() - still_since > 1000)
    end)
    if gone(s) then return end
    log('at the approach point after %.1f s, %.1f m off it', (GetGameTimer() - started) / 1000,
        #(GetEntityCoords(s.veh) - approach))
    local to_final = final - GetEntityCoords(s.veh)
    local car_fwd = GetEntityForwardVector(s.veh)
    if strayed() then
        log('strayed past the stop: braking where they are')
    elseif to_final.x * car_fwd.x + to_final.y * car_fwd.y < 1.0 then
        log('final point is behind them: just stopping') -- going back for it would mean turning round
    else
        TaskVehicleDriveToCoord(s.ped, s.veh, final.x, final.y, final.z, 3.0, 0, model, style, 1.0, true)
        wait_until(7000, function()
            return gone(s) or strayed() or #(GetEntityCoords(s.veh) - final) < 1.5
                or (angle_off(s.veh, road_h) < 4.0 and #(GetEntityCoords(s.veh) - final) < 4.0)
        end)
    end
    if gone(s) then return end
    log('stopped, %.0f deg off the road', angle_off(s.veh, road_h))
    hold(s)
    Wait(1500)
    if gone(s) then return end -- ended meanwhile: drive_off has already made the car driveable again
    SetVehicleIndicatorLights(s.veh, 0, false)
    SetVehicleUndriveable(s.veh, true) -- nothing drives it off mid-stop, whoever ends up owning it
    s.stopped = true
end

local shoot_and_run -- further down, with what the people in the car do

-- While stopped: stay stopped, wind the windows down and look round when the officer walks up, and call
-- the stop off when it can't go on.
local function watch(s)
    local windows = false
    while Stop == s do
        local me = PlayerPedId()
        local car = DoesEntityExist(s.veh)
        -- (a towed car is gone on purpose; a driver booked into a station is too, and that ends it)
        if (not car and not s.towed and not s.foot) or (s.ped and (not DoesEntityExist(s.ped) or IsEntityDead(s.ped)))
            or (s.empty and not car) then
            log('cancelled: the car or driver is gone')
            TriggerServerEvent('c3r:stop:act', 'cancel')
            return
        end
        for net, o in pairs(s.occ) do -- out of a car with nobody telling them (pulled out by the officer): out, as if told
            local inside = DoesEntityExist(o.ped) and IsPedInAnyVehicle(o.ped, false)
            -- (only the game moving them: another officer's copy of `out` lags behind their orders)
            if o.was_in and not inside and not o.out and not o.fleeing and not o.transported and o.doing ~= 'surrender'
                and not s.assist and not o.away and DoesEntityExist(o.ped) and NetworkHasControlOfEntity(o.ped)
                and not IsEntityDead(o.ped) then
                o.out, o.seated, Custody[net] = true, nil, nil
                o.anchor = GetEntityCoords(o.ped)
                TriggerServerEvent('c3r:stop:act', 'pulled', nil, net)
            end
            o.was_in = inside
        end
        local chasing = s.pursuit -- (or walking someone by the cuffs: they're with the officer, wherever that is)
        for _, o in pairs(s.occ) do
            -- (a prisoner the transport took is no longer the officer's to walk)
            chasing = chasing or o.fleeing or (o.escorted and not o.transported and DoesEntityExist(o.ped))
        end
        local d = #(GetEntityCoords(me) - GetEntityCoords(((car and not s.towed) or not s.ped) and s.veh or s.ped))
        -- (on foot, with another officer moving them now: they're with that officer, wherever this one is)
        if s.foot and s.occ[s.ped_net] and s.occ[s.ped_net].away then d = 0.0 end
        if Casual(s) and d > 25.0 then -- walked off from a chat: that's it, they go about their day
            log('walked away from the contact')
            TriggerServerEvent('c3r:stop:act', 'cancel')
            return
        end
        if d > Config.CancelDistance and not chasing then -- a chase has its own "got away"
            log('cancelled: %.0f m away', d)
            TriggerServerEvent('c3r:stop:act', 'cancel')
            return
        end
        -- Tasks only stick on the entity's owner: if ownership slipped to another game, take it back, and
        -- then put back what that game didn't keep (no migrating, and undriveable once stopped). Not for someone
        -- another officer on the stop has now, and never on a stop this officer is only helping with.
        local driver_here = s.ped and not (s.occ[s.ped_net] and s.occ[s.ped_net].away)
        if s.assist then
            -- (helping: the car and anyone not taken over are the other officer's)
        elseif (driver_here and not NetworkHasControlOfEntity(s.ped)) or (car and not NetworkHasControlOfEntity(s.veh)) then
            if not s.lost then log('lost control of the car or driver: taking it back') end
            s.lost = true
            if driver_here then NetworkRequestControlOfEntity(s.ped) end
            if car then NetworkRequestControlOfEntity(s.veh) end
        elseif s.lost then
            s.lost = false
            if car then SetNetworkIdCanMigrate(s.veh_net, false) end
            for net, o in pairs(s.occ) do if not o.away then SetNetworkIdCanMigrate(net, false) end end
            if s.stopped and car then SetVehicleUndriveable(s.veh, true) end
        end
        -- Anyone of theirs out of the car (told out, pulled out, running): it's locked, so nobody wanders back to it and drives
        -- off. Told back in, it's open again.
        if not s.assist and DoesEntityExist(s.veh) and NetworkHasControlOfEntity(s.veh) then
            local lock, boarding = false, false
            for _, o in pairs(s.occ) do
                lock = lock or o.out == true
                boarding = boarding or (o.doing == 'back' and DoesEntityExist(o.ped) and not IsPedInAnyVehicle(o.ped, false))
            end
            lock = lock and not boarding
            if lock ~= (s.locked or false) then -- (never touched until someone's out: a car locked to start with stays so)
                s.locked = lock
                SetVehicleDoorsLocked(s.veh, lock and 2 or 1)
            end
        end
        if not s.assist and s.ped and s.stopped and not s.mode and IsPedInVehicle(s.ped, s.veh, false) then
            if s.hint.gun and not s.fired and not s.felony and d < 7.0 and not IsPedInAnyVehicle(me, false) then
                s.fired = true
                CreateThread(function() shoot_and_run(s) end)
            end
            if GetEntitySpeed(s.veh) > 1.5 then hold(s) end
            if not windows and d < 6.0 and not IsPedInAnyVehicle(me, false) then
                for _, o in pairs(s.occ) do
                    if IsPedInVehicle(o.ped, s.veh, false) then
                        RollDownWindow(s.veh, o.seat + 1) -- windows 0-3 go with seats -1..2
                        TaskLookAtEntity(o.ped, me, -1, 2048, 3)
                    end
                end
                windows = true
            end
        end
        Wait(500)
    end
end

-- The officer's stop as other resources may see it: nil when there's none. ped_net = the driver.
exports('getStop', function()
    local s = Stop
    if not s then return nil end
    local people = {}
    for net, o in pairs(s.occ) do people[#people + 1] = { net = net, seat = o.seat, role = o.role, out = o.out == true } end
    return { veh_net = s.veh_net, ped_net = s.ped_net, stopped = s.stopped == true, mode = s.mode, people = people }
end)

-- Whoever is running from the officer's stop on foot right now (lwk_k9's Attack and Track). -> { { net, ped } }
exports('getRunners', function()
    local s, out = Stop, {}
    if not s then return out end
    for net, o in pairs(s.occ) do
        if o.fleeing and o.ped and DoesEntityExist(o.ped) then out[#out + 1] = { net = net, ped = o.ped } end
    end
    return out
end)

local pursuit, body, lead, give_up -- further down with what the people in the car do

-- Only chatting: someone on foot, or in a parked car, walked up to; nobody in cuffs or being walked. Walking off,
-- or going to talk to someone else, ends it (menu.lua).
function Casual(s)
    if not s or s.felony or s.pursuit or not (s.foot or s.parked) then return false end
    for _, o in pairs(s.occ) do
        -- (a callout prisoner stays cuffed where they are, or in the car: the officer can go and talk to the next person,
        -- and come back to them with E. Not while holding them by the arm.)
        if (o.cuffed and not o.callout) or o.escorted or o.fleeing then return false end -- (running: it's a chase, not a chat)
    end
    return true
end

-- Walked up to a car standing still: it stays put (no pull-over), and the menu opens on whoever they came to.
local function park(s)
    if not claim(s) or Stop ~= s then return end
    hold(s)
    SetVehicleUndriveable(s.veh, true)
    s.stopped = true
    if s.hint.contact then OpenMenuFor(s.hint.contact) end
    if queued then
        local action = queued
        queued = nil
        VehicleAction(s, action)
    end
end

-- Helping on another unit's stop (hint.assist): the same people, but the car, the pull-over and anyone not taken
-- over stay with the officer who made it. Nothing here drives or claims anything; the menu opens on whoever they
-- walked up to.
function Assisting(s)
    s.felony, s.towed = s.hint.felony or nil, s.hint.towed or nil -- (joined mid felony stop, or once the tow's been called)
    Prompt('stop', 'info', L('Assisting'), L('You are helping %s on this stop. Walk away to leave it.'):format(s.hint.by or L('another unit')), 6000)
    if s.hint.contact then CreateThread(function() Wait(100) OpenMenuFor(s.hint.contact) end) end
    CreateThread(function() watch(s) end)
    CreateThread(function() body(s) end)
end

-- Sat on the ground (the Sit down order, see sit_down).
local SIT = { 'amb@world_human_picnic@male@base', 'base' } -- UNVERIFIED: the picnic scenario's sitting loop
local function sat(ped) return IsEntityPlayingAnim(ped, SIT[1], SIT[2], 3) end

-- Someone on foot: they stop where they are and face the officer (sat down earlier: they stay sat), and the menu opens on them.
local function start_foot(people, hint, categories)
    local p = type(people) == 'table' and people[1]
    local ped = p and NetToPed(p.net) or 0
    if not DoesEntityExist(ped) then return TriggerServerEvent('c3r:stop:act', 'cancel') end
    local car = GetVehiclePedIsIn(ped, false)
    local o = { net = p.net, ped = ped, role = 'pedestrian', look = p.look, out = car == 0, callout = p.callout, cuffed = p.cuffed,
                seated = car ~= 0 and car or nil, away = hint.assist or nil }
    local s = { foot = true, veh = 0, ped = ped, ped_net = p.net, hint = hint, categories = categories or {},
                occ = { [p.net] = o }, stopped = true, assist = hint.assist }
    Stop = s
    ClearPrompt('target')
    local cuff_now = cuff_on_start and cuff_on_start.ped == ped and GetGameTimer() < cuff_on_start['until']
    cuff_on_start = nil
    if s.assist then return Assisting(s) end
    CreateThread(function()
        if not claim(s) or Stop ~= s then return end
        if cuff_now then -- (down: cuffed where they lie, not stood up for a chat)
            return TriggerServerEvent('c3r:stop:act', 'cuff', 'down', p.net)
        end
        TriggerEvent('c3r:stop:task', hint.order or sat(ped) and 'sit' or 'stay', p.net) -- (order: told from a distance, they do that instead)
        if not hint.order then OpenMenuFor(p.net) end
    end)
    CreateThread(function() watch(s) end)
    CreateThread(function() body(s) end)
end

-- people: { { net, seat, role, look, cuffed?, out?, callout? } } from the server (the driver among them)
RegisterNetEvent('c3r:stop:started', function(veh_net, people, hint, categories)
    asking = false
    hint = type(hint) == 'table' and hint or {}
    if hint.foot then return start_foot(people, hint, categories) end
    local veh = NetToVeh(veh_net)
    if not DoesEntityExist(veh) then return TriggerServerEvent('c3r:stop:act', 'cancel') end
    local s = { veh = veh, veh_net = veh_net, hint = hint, categories = categories or {}, occ = {}, assist = hint.assist }
    for _, p in ipairs(type(people) == 'table' and people or {}) do
        local ped = NetToPed(p.net)
        if DoesEntityExist(ped) then
            s.occ[p.net] = { net = p.net, ped = ped, seat = p.seat, role = p.role, look = p.look, out = p.out == true,
                             cuffed = p.cuffed, callout = p.callout, away = s.assist or nil }
            if p.seat == -1 then s.ped, s.ped_net = ped, p.net end
        end
    end
    if not s.ped and not s.hint.empty then return TriggerServerEvent('c3r:stop:act', 'cancel') end
    s.empty = s.hint.empty
    Stop = s
    ClearPrompt('target')
    s.parked = s.hint.parked
    if s.assist then
        s.stopped = true
        return Assisting(s)
    end
    local ahead = Config.Pullover.default == 'front'
    if not s.parked then
        Prompt('stop', 'info', L('Traffic stop'),
            (ahead and L('The driver is going ahead of you. Stop your car and they stop in front of you. Tap %s to change what they do.')
                or L('The driver is pulling over. Tap %s to change what they do.')):format(KeyName('+c3r_mode', 'U')), 9000)
    end
    CreateThread(function()
        if s.hint.flee then pursuit(s) elseif s.parked then park(s) elseif ahead then lead(s) else pull_over(s) end
    end)
    CreateThread(function() watch(s) end)
    CreateThread(function() body(s) end)
end)

-- ─── what the people in the car do ────────────────────────────────────────────

local TASKS = {}

-- Who does the officer's half of a task: their AI partner when it was them told to (client/partner.lua), else the officer.
local function doer(name, net) return PartnerDoer and PartnerDoer(name, net) or PlayerPedId() end

-- Only the newest task for someone, on a live stop, may carry on after a wait: a newer task for them, or
-- the stop ending (and drive_off taking over), makes an older one stop where it is.
local function current(s, o, mine) return Stop == s and o.task == mine end

-- Where people stand once out: the back corner on the kerb side, then beside and behind it.
local STAND = { { 1.6, -3.4 }, { 2.7, -3.4 }, { 1.6, -4.6 }, { 2.7, -4.6 } }

local function stand_spot(s, o)
    for i, xy in ipairs(STAND) do
        local taken = false
        for _, other in pairs(s.occ) do taken = taken or (other ~= o and other.spot == i) end
        if not taken then
            o.spot = i
            return GetOffsetFromEntityInWorldCoords(s.veh, xy[1], xy[2], 0.0)
        end
    end
    return GetOffsetFromEntityInWorldCoords(s.veh, 2.0, -5.5, 0.0)
end

-- Standing where they are, facing the officer (hands still up, if they were told to), until told otherwise.
-- The spot is kept: GTA hands an idle ped back to wandering as soon as its task ends (a talking gesture
-- ends it), so the body language loop below brings them back to it.
local function rest(o)
    if o.felony then return end -- held in a felony pose: facing away, or on their knees
    local me = PlayerPedId()
    if o.doing == 'handsup' then TaskHandsUp(o.ped, -1, me, -1, false) else TaskTurnPedToFaceEntity(o.ped, me, -1) end
end
local function stand(o)
    o.anchor, o.returning = GetEntityCoords(o.ped), nil
    rest(o)
end

-- Out of the car, then stand behind it on the kerb side, facing the officer. Someone standing in the
-- door's way (the officer, often) can stop them: try again, then let them squeeze out.
function TASKS.exit(s, o, mine)
    o.out = true
    ClearPedTasks(o.ped)
    local out = false
    local veh = GetVehiclePedIsIn(o.ped, false) -- (the car they're really in: not always the stop's)
    if veh == 0 then veh = s.veh end
    if s.locked and veh == s.veh then s.locked = false SetVehicleDoorsLocked(veh, 1) end -- (locked once one's out: watch)
    for _, flag in ipairs({ 256, 0, 16 }) do -- door left open; normal; teleport out
        TaskLeaveVehicle(o.ped, veh, flag)
        out = wait_until(flag == 16 and 2000 or 6000, function() return not IsPedInAnyVehicle(o.ped, false) end)
        if out or not current(s, o, mine) then break end
        log('%s could not get out (flag %d), trying again', o.role, flag)
    end
    if not current(s, o, mine) then return end
    if not out then o.out = false return end
    local spot = stand_spot(s, o)
    TaskGoStraightToCoord(o.ped, spot.x, spot.y, spot.z, 1.0, 8000, GetEntityHeading(s.veh) + 180.0, 0.5)
    wait_until(8000, function() return not current(s, o, mine) or #(GetEntityCoords(o.ped) - spot) < 1.0 end)
    if current(s, o, mine) then stand(o) end
end

function TASKS.back(s, o, mine)
    o.out, o.spot, o.following = false, nil, false
    if s.locked and DoesEntityExist(s.veh) then s.locked = false SetVehicleDoorsLocked(s.veh, 1) end -- (see watch)
    TaskEnterVehicle(o.ped, s.veh, 15000, o.seat, 1.0, 1, 0)
    wait_until(16000, function() return not current(s, o, mine) or IsPedInVehicle(o.ped, s.veh, false) end)
    if current(s, o, mine) and o.seat == -1 and IsPedInVehicle(o.ped, s.veh, false) then hold(s) end
end

function TASKS.follow(s, o)
    if IsPedInAnyVehicle(o.ped, false) then return end
    o.following = true
    TaskFollowToOffsetOfEntity(o.ped, PlayerPedId(), 0.0, -1.3, 0.0, 1.0, -1, 1.5, true)
end

function TASKS.stay(s, o)
    if IsPedInAnyVehicle(o.ped, false) then return end
    o.following = false
    ClearPedTasks(o.ped)
    stand(o)
end

function TASKS.handsup(s, o)
    if o.felony then return end -- already hands up (and maybe on their knees): leave them be
    o.following = false
    -- (running let them react to a gun again, and a gun on them set them off again over any order: not now)
    SetBlockingOfNonTemporaryEvents(o.ped, true)
    if o.fleeing then -- told while running (the PA): they give up
        give_up(s, o)
        if not s.foot then return end -- (a car stop: it's a felony stop now, and that's its pose)
        o.doing = 'handsup'
    end
    if IsPedInAnyVehicle(o.ped, false) then return TaskHandsUp(o.ped, -1, PlayerPedId(), -1, false) end
    stand(o)
end

-- ─── searches, tests, arrests ─────────────────────────────────────────────────

-- The cuffs' style is on the ped itself, a state bag ('back' | 'front', nil: no cuffs), so whichever game has them
-- next, and every game near them, shows the pose and the cuffs on their wrists.
local function cuff_style(ped)
    return NetworkGetEntityIsNetworked(ped) and Entity(ped).state.c3r_cuffs or 'back'
end

-- On (style) or off (nil): the game's own cuffs (lwk_npcai reads them: the cuffed don't run or drive off) and the style.
function Cuffs(ped, style)
    SetEnableHandcuffs(ped, style ~= nil)
    if NetworkGetEntityIsNetworked(ped) and Entity(ped).state.c3r_cuffs ~= style then
        Entity(ped).state:set('c3r_cuffs', style, true)
    end
end

-- The cuffed pose, upper body so walking carries on: hands behind the back, or held together in front (the heist
-- prisoner's idle). style: the one to show (by default, the one they're wearing).
local CUFFED = { back = { 'mp_arresting', 'idle' }, front = { 'anim@move_m@prisoner_cuffed', 'idle' } }
local held_pose = {} -- [ped] = { dict, clip }: while walked along by the arm, the cuffed pose with that arm held (escort)
local function cuffed_anim(ped, style) return held_pose[ped] or CUFFED[style or cuff_style(ped)] or CUFFED.back end
local function cuffed_idle(ped, style)
    local a = cuffed_anim(ped, style)
    if load_dict(a[1]) then TaskPlayAnim(ped, a[1], a[2], 8.0, -8.0, -1, 49, 0.0, false, false, false) end
end

-- Sat on the ground; in cuffs, the cuffed idle on top (upper body) so the hands stay cuffed.
local function sit_down(o)
    if not load_dict(SIT[1]) then return end
    TaskPlayAnim(o.ped, SIT[1], SIT[2], 4.0, -4.0, -1, 1, 0.0, false, false, false)
    if o.cuffed then cuffed_idle(o.ped) end
end

-- GTA's peds come on two skeletons: every man, the online characters and two women on one, 18 cm from collarbone to
-- shoulder; the other women on a shorter one, 14 cm (SKEL_R_Clavicle to SKEL_R_UpperArm).
local function short_skeleton(ped)
    return #(GetPedBoneCoords(ped, 10706, 0.0, 0.0, 0.0) - GetPedBoneCoords(ped, 40269, 0.0, 0.0, 0.0)) < 0.16
end

-- Cuffed where they lay (hurt, or tased): face down, hands cuffed on the low back, the whole body one still loop
-- (stream/c3r@prone.ycd, c3r/models/anim_prone.py; _f for the shorter skeleton, whose wrists sit closer).
local PRONE = { 'c3r@prone', 'cuffed_back', 'cuffed_back_f' }
local function prone_clip(ped) return PRONE[short_skeleton(ped) and 3 or 2] end
local function lie_cuffed(ped)
    if not load_dict(PRONE[1]) then return end
    TaskPlayAnim(ped, PRONE[1], prone_clip(ped), 4.0, -4.0, -1, 1, 0.0, false, false, false)
end
local function on_ground(ped) return IsPedRagdoll(ped) or IsPedInWrithe(ped) or IsPedInjured(ped) or IsDowned(ped) end
-- (on the ped itself, a state bag: whichever officer's game has them next knows they're lying there)
local function prone(ped) return NetworkGetEntityIsNetworked(ped) and Entity(ped).state.c3r_prone == true end
-- Face down they stay put: walked into, they'd be shoved off the clip and stand a moment before it lays them back down.
-- (frozen, no ragdoll, deaf to the bump; the game that holds them re-pins them, see the loop)
local function pin_prone(ped, on)
    FreezeEntityPosition(ped, on)
    SetPedCanRagdoll(ped, not on)
    SetPedCanRagdollFromPlayerImpact(ped, not on)
    if on then SetBlockingOfNonTemporaryEvents(ped, true) end
end
local function set_prone(ped, on)
    pin_prone(ped, on)
    if NetworkGetEntityIsNetworked(ped) and prone(ped) ~= on then Entity(ped).state:set('c3r_prone', on or nil, true) end
end
-- Up off the ground, if they're face down in cuffs: before any order, and whichever way they leave the stop (let go,
-- told to run, into the transport van: client/backup.lua). Left pinned, they'd be frozen there for good.
function OffGround(ped)
    if not prone(ped) then return end
    set_prone(ped, false)
    ClearPedTasksImmediately(ped)
end

-- Stood still and facing the officer once a task is done with them.
local function settle(s, o, mine)
    if not current(s, o, mine) then return end
    o.doing = 'stay'
    stand(o)
end

-- The pat-down: they stand an arm's length in front of the officer, back turned, and are searched.
-- (custom@police / custom@suspect, streamed from stream/: a free pair from the FiveM forum.)
local FRISK_GAP = 0.7 -- m in front of the officer they stand; tune if the hands miss
function TASKS.frisk(s, o, mine)
    if IsPedInAnyVehicle(o.ped, false) or not load_dict('custom@police') then return end
    local me = doer('frisk', o.net)
    o.following = false
    if o.escorted then DetachEntity(o.ped, true, false) o.escorted = false end
    local spot = GetOffsetFromEntityInWorldCoords(me, 0.0, FRISK_GAP, 0.0)
    ClearPedTasks(o.ped)
    SetEntityCoordsNoOffset(o.ped, spot.x, spot.y, GetEntityCoords(o.ped).z, false, false, false)
    SetEntityHeading(o.ped, GetEntityHeading(me))
    local ms = math.floor(GetAnimDuration('custom@police', 'police') * 1000)
    if ms <= 0 then ms = 6000 end
    if o.cuffed then
        cuffed_idle(o.ped)
    elseif load_dict('custom@suspect') then
        TaskPlayAnim(o.ped, 'custom@suspect', 'suspect', 8.0, -8.0, ms, 1, 0.0, false, false, false)
    end
    TaskPlayAnim(me, 'custom@police', 'police', 8.0, -8.0, ms, 0, 0.0, false, false, false)
    Wait(ms)
    if o.cuffed then
        if current(s, o, mine) then o.anchor = GetEntityCoords(o.ped) end
    else
        StopAnimTask(o.ped, 'custom@suspect', 'suspect', 1.0)
        settle(s, o, mine)
    end
end

-- the officer's own: the nearest door open, a look through it, the door shut
local DOORS = { { 'door_dside_f', 0 }, { 'door_pside_f', 1 }, { 'door_dside_r', 2 }, { 'door_pside_r', 3 }, { 'boot', 5 } }
local OFFICER_TASKS = { search_car = true }
function TASKS.search_car(s, o)
    local me = doer('search_car', o and o.net)
    if not DoesEntityExist(s.veh) or IsPedInAnyVehicle(me, false) then return end
    local pos, door, best = GetEntityCoords(me), nil, nil
    for _, d in ipairs(DOORS) do
        local bone = GetEntityBoneIndexByName(s.veh, d[1])
        local dd = bone ~= -1 and #(GetWorldPositionOfEntityBone(s.veh, bone) - pos)
        if dd and (not best or dd < best) then door, best = d[2], dd end
    end
    if door and not s.assist and control(s.veh) then SetVehicleDoorOpen(s.veh, door, false, false) end -- (a helper's: not their car)
    TaskStartScenarioInPlace(me, 'PROP_HUMAN_BUM_BIN', 0, true)
    Wait(8000)
    ClearPedTasks(me)
    if door and DoesEntityExist(s.veh) then SetVehicleDoorShut(s.veh, door, false) end
end

-- The walk-and-turn: four metres out along the kerb and back, staggering if they're impaired.
local WALKS = { drunk = 'move_m@drunk@moderatedrunk', high = 'move_m@drunk@slightlydrunk' }
function TASKS.sobriety(s, o, mine, arg)
    if IsPedInAnyVehicle(o.ped, false) then return end
    o.following = false
    local impaired = type(arg) == 'table' and arg.impaired
    if impaired then walk_style(o.ped, 'move_m@drunk@verydrunk') end
    local start = GetEntityCoords(o.ped)
    local fwd = GetEntityForwardVector(DoesEntityExist(s.veh) and s.veh or o.ped)
    local to = start - fwd * 4.0
    for _, p in ipairs({ to, start }) do
        TaskGoStraightToCoord(o.ped, p.x, p.y, p.z, 1.0, 8000, 0.0, 0.2)
        wait_until(8000, function() return not current(s, o, mine) or #(GetEntityCoords(o.ped) - p) < 0.6 end)
        if not current(s, o, mine) then break end
    end
    if WALKS[o.look] then walk_style(o.ped, WALKS[o.look]) else ResetPedMovementClipset(o.ped, 0.0) end
    settle(s, o, mine)
end

-- The calm cuffing: they stand still in front of the officer, back turned (or facing them, for the front), hands
-- held where the cuffs go, while the officer puts them on. CALM_GAP: m in front of the officer they stand; tune if
-- the officer's hands miss their wrists.
local CALM_GAP = { back = 0.55, front = 0.75 }
local function calm_cuff(s, o, mine, me, style)
    local spot = GetOffsetFromEntityInWorldCoords(me, 0.0, CALM_GAP[style], 0.0)
    ClearPedTasks(o.ped)
    SetEntityCoordsNoOffset(o.ped, spot.x, spot.y, GetEntityCoords(o.ped).z, false, false, false)
    SetEntityHeading(o.ped, (GetEntityHeading(me) + (style == 'front' and 180.0 or 0.0)) % 360.0)
    cuffed_idle(o.ped, style)
    if load_dict('mp_arresting') then
        TaskPlayAnim(me, 'mp_arresting', 'a_uncuff', 8.0, -8.0, 4000, 48, 0.0, false, false, false)
    end
    Wait(4000)
    if not current(s, o, mine) then return end -- (told something else meanwhile: that wins)
    o.cuffed = true
    Cuffs(o.ped, style)
    o.anchor = GetEntityCoords(o.ped)
end

-- Ordered down: they turn their back to the officer, kneel, and go flat on their front, hands behind them.
local function lie_down(o, me)
    if not load_dict('random@arrests@busted') or not load_dict(PRONE[1]) then return end
    ClearPedTasks(o.ped)
    SetEntityHeading(o.ped, GetEntityHeading(me))
    TaskPlayAnim(o.ped, 'random@arrests@busted', 'enter', 4.0, -4.0, -1, 2, 0.0, false, false, false)
    Wait(math.max(500, math.floor(GetAnimDuration('random@arrests@busted', 'enter') * 1000) - 100))
    TaskPlayAnim(o.ped, PRONE[1], prone_clip(o.ped), 1.0, -4.0, -1, 1, 0.0, false, false, false) -- (slow blend: lowers them)
    Wait(1500)
end

-- The officer's own prone cuffing (stream/c3r@prone_cuff.ycd, built against c3r@prone): kneels at their right hip
-- facing across them, a hand on their low back, cuffs the near wrist then the far, and gets up. The cuffs close at `at` ms.
-- One clip per pair of bodies: cuff (a man cuffing a man), cuff_mf (a man, a woman), cuff_fm, cuff_ff; all from the same spot.
local PRONE_CUFF = { dict = 'c3r@prone_cuff', x = 0.36, y = 0.18, at = 3067, len = 7100 }
local function prone_cuff_clip(me, ped)
    local a, b = short_skeleton(me) and 'f' or 'm', short_skeleton(ped) and 'f' or 'm'
    return a .. b == 'mm' and 'cuff' or 'cuff_' .. a .. b
end
local function kneel_to_cuff(o, me)
    local p = GetOffsetFromEntityInWorldCoords(o.ped, PRONE_CUFF.x, PRONE_CUFF.y, 0.0)
    local h = GetEntityHeading(o.ped) + 90.0
    local untl = GetGameTimer() + 5000 + PRONE_CUFF.len + 500
    CreateThread(function() -- (he walks up to them and kneels half over them: no bumping them)
        while GetGameTimer() < untl do SetEntityNoCollisionEntity(me, o.ped, true) Wait(0) end
    end)
    TaskGoStraightToCoord(me, p.x, p.y, p.z, 1.0, 5000, h, 0.2)
    local t = GetGameTimer() + 5000
    while GetGameTimer() < t and #(GetEntityCoords(me).xy - p.xy) > 0.3 do Wait(100) end
    if not load_dict(PRONE_CUFF.dict) then return false end
    SetEntityCoordsNoOffset(me, p.x, p.y, GetEntityCoords(me).z, false, false, false) -- (exactly where it was built for)
    SetEntityHeading(me, h)
    TaskPlayAnim(me, PRONE_CUFF.dict, prone_cuff_clip(me, o.ped), 4.0, -2.0, -1, 0, 0.0, false, false, false)
    Wait(PRONE_CUFF.at)
    return true
end

-- how: 'calm' | 'front' | 'hard' | 'prone' (server/stops.lua ACT.cuff). Someone on the ground is cuffed where they lie;
-- 'prone' orders them down onto it first.
function TASKS.cuff(s, o, mine, how)
    if IsPedInAnyVehicle(o.ped, false) then return end
    local me = doer('cuff', o.net)
    o.following = false
    local ordered = how == 'prone' and not on_ground(o.ped)
    if ordered then
        lie_down(o, me)
        if not current(s, o, mine) then return end
    end
    if ordered or on_ground(o.ped) then -- down: the officer kneels and cuffs them where they lie
        Patients[o.ped] = nil -- (a prisoner now, not first aid's to hold, whoever's game held them)
        FreezeEntityPosition(o.ped, false)
        if not ordered then -- (out of the ragdoll or writhe and face down; hurt badly enough, they'd only go down again)
            ClearPedTasksImmediately(o.ped)
            lie_cuffed(o.ped)
        end
        if GetEntityHealth(o.ped) < 150 then SetEntityHealth(o.ped, 150) end
        set_prone(o.ped, true)
        local played = kneel_to_cuff(o, me)
        if not current(s, o, mine) then return ClearPedTasks(me) end -- (told something else meanwhile: that wins)
        o.cuffed, o.anchor = true, nil
        Cuffs(o.ped, 'back')
        lie_cuffed(o.ped)
        if played then Wait(PRONE_CUFF.len - PRONE_CUFF.at) end -- (let him get up before anything else tasks him)
        return
    end
    if how ~= 'hard' then return calm_cuff(s, o, mine, me, how == 'front' and 'front' or 'back') end
    if not load_dict('mp_arrest_paired') then return end
    ClearPedTasks(o.ped)
    -- the aggressive cuffing, as one move: grabbed and held in front of the officer, back turned, for the length of it
    AttachEntityToEntity(o.ped, me, 11816, -0.1, 0.45, 0.0, 0.0, 0.0, 20.0, false, false, false, false, 20, false)
    TaskPlayAnim(o.ped, 'mp_arrest_paired', 'crook_p2_back_left', 8.0, -8.0, 3750, 2, 0.0, false, false, false)
    TaskPlayAnim(me, 'mp_arrest_paired', 'cop_p2_back_left', 8.0, -8.0, 3750, 48, 0.0, false, false, false)
    Wait(3760)
    DetachEntity(o.ped, true, false)
    o.cuffed = true
    Cuffs(o.ped, 'back')
    o.anchor = GetEntityCoords(o.ped)
    cuffed_idle(o.ped)
end

function TASKS.uncuff(s, o, mine)
    if o.seated then return end
    if o.escorted then DetachEntity(o.ped, true, false) end
    o.escorted = false
    if load_dict('mp_arresting') then
        TaskPlayAnim(PlayerPedId(), 'mp_arresting', 'a_uncuff', 8.0, -8.0, 4000, 48, 0.0, false, false, false)
    end
    Wait(4000)
    local a = cuffed_anim(o.ped)
    o.cuffed = false
    Cuffs(o.ped, nil)
    StopAnimTask(o.ped, a[1], a[2], 1.0)
    settle(s, o, mine)
end

-- Walked along by the left arm, the escorter's right hand round it (or let go of again). ESCORT: where they're held,
-- m right / ahead / up of the escorter and their turn (degrees, toward the escorter), per cuff style (the arm hangs
-- differently in each): the ATTACH lines c3r/models/anim_escort.py prints, where the hand of c3r@escort meets their
-- arm. /c3rescort (Config.Debug) nudges them live.
local ESCORT = { back = { 0.506, 0.508, 0.0, 15.0 }, front = { 0.527, 0.499, 0.0, 0.0 } }
local function hold_at(o)
    local at = ESCORT[cuff_style(o.ped)] or ESCORT.back
    AttachEntityToEntity(o.ped, o.escort_by, 11816, at[1], at[2], at[3], 0.0, 0.0, at[4], false, false, false, false, 2, true)
end
function TASKS.escort(s, o)
    if not o.cuffed or IsPedInAnyVehicle(o.ped, false) then return end
    o.escorted = not o.escorted
    if o.escorted then
        o.escort_by, o.letting_go = doer('escort', o.net), nil -- (the officer, or the partner: see below)
        hold_at(o)
        cuffed_idle(o.ped) -- hands cuffed again: attaching can drop it
        Prompt('custody', 'info', L('Escorting'), L('Walk them into the blue circle at a police station to book them, or put them in your car.'), 7000)
    else
        DetachEntity(o.ped, true, false)
        o.anchor = GetEntityCoords(o.ped) -- let go of: they stand where they were left
    end
end

-- While escorting: the escorter's right arm (the officer's, or the partner's) comes up and the hand closes round
-- their arm, held there, and lets go after (c3r@escort: keyed on the right arm alone, played on the upper body, so
-- the escorter's own walk or jog carries the rest). Put back after a gesture. Their legs walk or jog at the escorter's
-- pace under the cuffed pose (HELD: with the held arm eased out to the hand). A jog at most: no sprinting someone
-- along by the arm.
local GRIP = 'c3r@escort' -- stream/c3r@escort.ycd, made by c3r/models/anim_escort.py
local HELD = { back = { GRIP, 'held_back' } } -- (front: the cuffed idle as it is)
local GAIT = { -- [1]: m/s the clip covers at its own rate (its mover track)
    walk = { 1.73, back = { 'mp_arresting', 'walk' }, front = { 'anim@move_m@prisoner_cuffed', 'walk' } },
    run = { 4.98, back = { 'mp_arresting', 'run' }, front = { 'mp_arresting', 'run' } }, -- (the cuffed pose on top)
}
-- Where the hand sits on their arm, { at, x, y, z }: the hand bone (x, y, z) m short of the point `at` down their
-- left upper arm (shoulder 0 .. elbow 1), escorter's entity space (anim_escort.py's TRACK lines). The two walks sway
-- apart, so while held the right arm's IK keeps the hand there. UNVERIFIED in game: without it the clip alone holds.
local TRACK = { back = { 0.95, -0.048, 0.060, -0.007 }, front = { 0.50, 0.088, 0.141, 0.027 } }
local gripping, gaits = {}, {} -- [escorter] = cuff style held; [prisoner] = clip their legs play (false: stood still)
local function pin(by, ped, style)
    if not (IsEntityPlayingAnim(by, GRIP, 'grip_' .. style, 3)
        or GetEntityAnimCurrentTime(by, GRIP, 'grip_in_' .. style) > 0.95) then return end -- (not while reaching in)
    local t = TRACK[style] or TRACK.back
    local s, e = GetPedBoneCoords(ped, 45509, 0.0, 0.0, 0.0), GetPedBoneCoords(ped, 61163, 0.0, 0.0, 0.0) -- SKEL_L_UpperArm, _Forearm
    local arm = GetOffsetFromEntityGivenWorldCoords(by, s + (e - s) * t[1])
    local w = GetOffsetFromEntityInWorldCoords(by, arm.x - t[2], arm.y - t[3], arm.z - t[4])
    SetIkTarget(by, 4, 0, -1, w.x, w.y, w.z, 1, 150, 250) -- (right arm, the hand bone to there; good for one frame)
end
local function grip(by, style) -- style nil: let go
    local was = gripping[by]
    gripping[by] = style
    if not load_dict(GRIP) then return end
    if was and not style then
        TaskPlayAnim(by, GRIP, 'grip_out_' .. was, 8.0, 4.0, -1, 48, 0.0, false, false, false)
    elseif style and not was then
        TaskPlayAnim(by, GRIP, 'grip_in_' .. style, 4.0, 4.0, -1, 50, 0.0, false, false, false) -- (held on its last frame)
    elseif style and not IsEntityPlayingAnim(by, GRIP, 'grip_in_' .. style, 3) and not IsEntityPlayingAnim(by, GRIP, 'grip_' .. style, 3) then
        TaskPlayAnim(by, GRIP, 'grip_' .. style, 8.0, 4.0, -1, 49, 0.0, false, false, false)
    end
end
local function gait(ped, style, v)
    local kind = v >= 3.0 and GAIT.run or v >= 0.4 and GAIT.walk or nil
    local clip, was = kind and (kind[style] or kind.back), gaits[ped]
    if was and was ~= clip then StopAnimTask(ped, was[1], was[2], 2.0) end
    gaits[ped] = clip or false
    if clip and load_dict(clip[1]) then
        if not IsEntityPlayingAnim(ped, clip[1], clip[2], 3) then
            TaskPlayAnim(ped, clip[1], clip[2], 4.0, -4.0, -1, 1, 0.0, false, false, false)
        end
        SetEntityAnimSpeed(ped, clip[1], clip[2], math.min(math.max(v / kind[1], 0.5), 1.5))
    end
    if style then
        held_pose[ped] = HELD[style]
        local c = cuffed_anim(ped, style)
        if not IsEntityPlayingAnim(ped, c[1], c[2], 3) then cuffed_idle(ped, style) end
    elseif held_pose[ped] then -- let go: the plain cuffed pose again (still cuffed), or none
        local h = held_pose[ped]
        held_pose[ped] = nil
        if IsEntityPlayingAnim(ped, h[1], h[2], 3) then
            if NetworkGetEntityIsNetworked(ped) and Entity(ped).state.c3r_cuffs then cuffed_idle(ped)
            else StopAnimTask(ped, h[1], h[2], 2.0) end
        end
    end
end
CreateThread(function()
    while true do
        local me, held, walked = PlayerPedId(), {}, {}
        for _, o in pairs(Stop and Stop.occ or {}) do
            local by = o.escort_by or me
            if o.escorted and DoesEntityExist(o.ped) and DoesEntityExist(by) and (by == me or not IsPedAPlayer(by)) then
                held[by], walked[o.ped] = cuff_style(o.ped), true
                gait(o.ped, held[by], GetEntitySpeed(by))
                if gripping[by] == held[by] then pin(by, o.ped, held[by]) end
            end
        end
        for ped in pairs(gaits) do
            if not walked[ped] then
                if DoesEntityExist(ped) then gait(ped, nil, 0.0) end
                gaits[ped] = nil
            end
        end
        for by in pairs(gripping) do
            if not held[by] then
                if DoesEntityExist(by) then grip(by, nil) end
                gripping[by] = nil
            end
        end
        for by, style in pairs(held) do grip(by, style) end
        if held[me] then DisableControlAction(0, 21, true) end -- (sprint)
        Wait(next(held) and 0 or 500)
    end
end)
-- Debug: /c3rescort, then move whoever's being walked, live: arrows x and y, PageUp / PageDown z, 1 cm a press; Q / E
-- turn them, 5 degrees. /c3rescort again: done; the line to paste into ESCORT is in F8. /c3rescort hand: the same keys
-- move the escorter's hand on their arm instead (TRACK; Q / E: 5 % along it), the TRACK line in F8.
if Config.Debug then
    local KEYS = { { 175, 1, 0.01 }, { 174, 1, -0.01 }, { 172, 2, 0.01 }, { 173, 2, -0.01 }, { 10, 3, 0.01 }, { 11, 3, -0.01 },
                   { 44, 4, 5.0 }, { 38, 4, -5.0 } } -- control, axis, step
    local tuning = false
    RegisterCommand('c3rescort', function(_, args)
        tuning = not tuning
        local hand = args[1] == 'hand'
        local held = 0
        for _, o in pairs(Stop and Stop.occ or {}) do held = held + ((o.escorted and DoesEntityExist(o.ped)) and 1 or 0) end
        Prompt('stop', 'info', tuning and (hand and 'Hand tuning' or 'Escort tuning') or 'Escort tuning done',
            not tuning and 'The lines to paste are in F8.' or held == 0 and 'Escort someone, then use the keys.'
            or hand and 'Arrows: hand right / ahead. PageUp / PageDown: up. Q / E: along their arm. /c3rescort again: done.'
            or 'Arrows: right / ahead. PageUp / PageDown: up. Q / E: turn. /c3rescort again: done.', 8000)
        CreateThread(function()
            while tuning do
                for _, k in ipairs(KEYS) do
                    DisableControlAction(0, k[1], true)
                    if IsDisabledControlJustPressed(0, k[1]) then
                        local moved = {}
                        for _, o in pairs(Stop and Stop.occ or {}) do
                            if o.escorted and DoesEntityExist(o.ped) then
                                local style = cuff_style(o.ped)
                                local t = hand and (TRACK[style] or TRACK.back) or ESCORT[style] or ESCORT.back
                                if not moved[t] then
                                    moved[t] = true
                                    -- (TRACK: { at, x, y, z }, the hand that far short of the point, hence the minus)
                                    local i, d = k[2], k[3]
                                    if hand then i, d = i % 4 + 1, i == 4 and d / 100 or -d end
                                    t[i] = math.floor((t[i] + d) * 1000 + 0.5) / 1000
                                    print(('[c3r] %s %s = { %s },'):format(hand and 'track' or 'escort', style, table.concat(t, ', ')))
                                end
                                hold_at(o)
                            end
                        end
                    end
                end
                Wait(0)
            end
        end)
    end, false)
end

-- The cuffs on their wrists: every game puts its own (not networked) on whoever wears them, from the ped's state
-- bag, and takes them off once the bag or the ped is gone (uncuffed, booked, transported away). One pair per pose and
-- skeleton (stream/, c3r/models/build_cuffs.py), modelled round the posed wrists in the right hand bone's own space, so
-- { x, y, z, rx, ry, rz } is nothing; /c3rcuffs (Config.Debug) still nudges them, for a ped built unlike the rest.
-- GTA's peds come on two skeletons: every man, the online characters and two women on one, 18 cm from collarbone to
-- shoulder; the other women on a shorter one, 14 cm, whose cuffed wrists sit 7 cm closer together (the _f pair).
local CUFF_PROP = { bone = 57005, -- SKEL_R_Hand
                    back = { 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, model = GetHashKey('c3r_cuffs_back'), model_f = GetHashKey('c3r_cuffs_back_f') },
                    front = { 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, model = GetHashKey('c3r_cuffs_front'), model_f = GetHashKey('c3r_cuffs_front_f') },
                    -- (behind the back, face down: the wrists sit apart, hands flat, so a pair made round c3r@prone)
                    prone = { 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, model = GetHashKey('c3r_cuffs_prone'), model_f = GetHashKey('c3r_cuffs_prone_f') } }
local worn = {} -- [ped] = { prop, style }
local function attach(prop, ped, style)
    local t = CUFF_PROP[style] or CUFF_PROP.back
    AttachEntityToEntity(prop, ped, GetPedBoneIndex(ped, CUFF_PROP.bone), t[1], t[2], t[3], t[4], t[5], t[6],
        false, false, false, false, 2, true)
end
local function put_on(ped, style)
    local t = CUFF_PROP[style] or CUFF_PROP.back
    local model = short_skeleton(ped) and t.model_f or t.model
    if not HasModelLoaded(model) then RequestModel(model) return nil end -- (on the next pass)
    local at = GetEntityCoords(ped)
    local prop = CreateObject(model, at.x, at.y, at.z, false, false, false)
    SetEntityCollision(prop, false, false)
    attach(prop, ped, style)
    return prop
end
local function take_off(ped)
    if DoesEntityExist(worn[ped].prop) then DeleteEntity(worn[ped].prop) end
    worn[ped] = nil
end
CreateThread(function()
    while true do
        -- ponytail: every ped every 500 ms; a state bag change handler if the pool ever gets big enough to show
        local on = {}
        for _, ped in ipairs(GetGamePool('CPed')) do
            local style = NetworkGetEntityIsNetworked(ped) and Entity(ped).state.c3r_cuffs
            if style == 'back' and prone(ped) then style = 'prone' end
            if style then
                on[ped] = true
                if worn[ped] and worn[ped].style ~= style then take_off(ped) end
                if not worn[ped] then
                    local prop = put_on(ped, style)
                    if prop then worn[ped] = { prop = prop, style = style } end
                end
            end
        end
        for ped in pairs(worn) do if not on[ped] then take_off(ped) end end
        Wait(500)
    end
end)
-- Debug: /c3rcuffs back|front, then move the cuffs on everyone wearing that style, live. Arrows: x and y, PageUp /
-- PageDown: z, 1 cm a press. Shift held: the same keys turn them instead (rx, ry, rz), 5° a press. /c3rcuffs again:
-- done; the line to paste into CUFF_PROP is in F8.
if Config.Debug then
    local KEYS = { { 175, 1, 1 }, { 174, 1, -1 }, { 172, 2, 1 }, { 173, 2, -1 }, { 10, 3, 1 }, { 11, 3, -1 } } -- control, axis, way
    local tuning
    local function show(style)
        local line = ('%s = { %s },'):format(style, table.concat(CUFF_PROP[style], ', '))
        print('[c3r] cuffs ' .. line)
        Prompt('stop', 'info', 'Cuffs: ' .. style, line, 60000)
    end
    RegisterCommand('c3rcuffs', function(_, a)
        if tuning then show(tuning) tuning = nil return end
        if a[1] ~= 'back' and a[1] ~= 'front' then return print('c3rcuffs back|front') end
        tuning = a[1]
        show(tuning)
        CreateThread(function()
            while tuning do
                local t, turn = CUFF_PROP[tuning], IsControlPressed(0, 21) -- (Shift)
                for _, k in ipairs(KEYS) do
                    DisableControlAction(0, k[1], true)
                    if IsDisabledControlJustPressed(0, k[1]) then
                        local i = k[2] + (turn and 3 or 0)
                        t[i] = math.floor((t[i] + k[3] * (turn and 5.0 or 0.01)) * 1000 + 0.5) / 1000
                        for ped, w in pairs(worn) do
                            if w.style == tuning and DoesEntityExist(ped) then attach(w.prop, ped, tuning) end
                        end
                        show(tuning)
                    end
                end
                Wait(0)
            end
        end)
    end, false)
end

local function nearest_station(p)
    local best, best_d
    for _, st in ipairs(Config.Stations) do
        local d = #(vector3(st.x, st.y, st.z) - p)
        if not best_d or d < best_d then best, best_d = st, d end
    end
    return best, best_d
end

-- Into the back of the officer's car (the last one they drove, parked close by). From there they're the
-- officer's until booked at a station, whether or not the stop is still going.
-- Where a prisoner goes: the nearest emergency vehicle within 15 m with a free back seat, standing still with nobody at the
-- wheel, that no other player drove last (theirs to book from, not this officer's); not the stop's own car or an AI unit's.
-- Else the car the officer last drove.
local function patrol_car(s, me)
    local at, best, best_d = GetEntityCoords(me), nil, 15.0
    for _, v in ipairs(GetGamePool('CVehicle')) do
        local last = GetLastPedInVehicleSeat(v, -1)
        if v ~= s.veh and GetVehicleClass(v) == 18 and not IsBackup(v) and (IsVehicleSeatFree(v, 1) or IsVehicleSeatFree(v, 2))
            and IsVehicleSeatFree(v, -1) and GetEntitySpeed(v) < 1.0
            and not (last ~= 0 and last ~= me and last ~= PlayerPedId() and IsPedAPlayer(last)) then -- (me: the partner, seating them in the officer's)
            local d = #(GetEntityCoords(v) - at)
            if d < best_d then best, best_d = v, d end
        end
    end
    if best then return best end
    local car = GetVehiclePedIsIn(me, true)
    if car == 0 or car == s.veh or #(GetEntityCoords(car) - at) > 15.0 then return nil end
    return car
end

-- The back doors: the seat behind each, its door index and bone.
local BACK = { { seat = 1, door = 2, bone = 'door_dside_r' }, { seat = 2, door = 3, bone = 'door_pside_r' } }
local boarding -- { car, at = the back door the officer opened with the key }: a prisoner waiting to be put in

local shut -- { car, d }: the back door left open behind a prisoner, the officer's to close

local function near_door(car, d, me)
    local bone = GetEntityBoneIndexByName(car, d.bone)
    return bone ~= -1 and #(GetWorldPositionOfEntityBone(car, bone) - me) < 1.6
end

-- The back door the officer's at, if the interact key there is for it: the one left open behind a prisoner ('shut'),
-- or a free one of the car a prisoner's waiting for ('open'). While true, the menu's talk hint stays off.
function AtSeatDoor()
    local me = GetEntityCoords(PlayerPedId())
    local c = shut
    if c and not (DoesEntityExist(c.car) and GetVehicleDoorAngleRatio(c.car, c.d.door) > 0.1) then shut, c = nil, nil end -- (closed already)
    if c and near_door(c.car, c.d, me) then return 'shut', c.d end
    local b = boarding
    if not b or not DoesEntityExist(b.car) then return nil end
    for _, d in ipairs(BACK) do
        if IsVehicleSeatFree(b.car, d.seat) and near_door(b.car, d, me) then return 'open', d end
    end
end

-- The interact key at one of those doors (client/menu.lua asks first).
function SeatAtDoor()
    local what, d = AtSeatDoor()
    if what == 'shut' then
        local car = shut.car
        shut = nil
        CreateThread(function() if control(car) then SetVehicleDoorShut(car, d.door, false) end end)
    elseif what == 'open' then
        boarding.at = d
    end
    return what ~= nil
end

-- Put in car: the officer opens a back door (the interact key beside it), then they walk to it and get in. A partner
-- opens it themself.
function TASKS.seat(s, o, mine)
    local me = doer('seat', o.net)
    local car = patrol_car(s, me)
    local free = car and ((IsVehicleSeatFree(car, 1) and BACK[1]) or (IsVehicleSeatFree(car, 2) and BACK[2]))
    if not free then
        return Prompt('mode', 'info', L('No room'), L('Get an emergency vehicle within 15 m, with a free back seat.'), 4000)
    end
    if o.escorted then DetachEntity(o.ped, true, false) end
    o.escorted = false
    local d = me ~= PlayerPedId() and free
    if not d then
        o.anchor = GetEntityCoords(o.ped) -- (stood where they are while the officer gets the door)
        local b = { car = car }
        boarding = b
        Prompt('custody', 'info', L('Open the back door'), L('Go to your car and press %s at a back door.'):format(KeyName('+c3r_interact', 'E')), 120000)
        local deadline = GetGameTimer() + 120000
        while not d and current(s, o, mine) and boarding == b and GetGameTimer() < deadline and DoesEntityExist(car) do
            Wait(100)
            d = b.at
            for _, x in ipairs(BACK) do -- (or opened some other way)
                if not d and IsVehicleSeatFree(car, x.seat) and GetVehicleDoorAngleRatio(car, x.door) > 0.3 then d = x end
            end
        end
        if boarding == b then boarding = nil end
        if not d then return ClearPrompt('custody') end
    end
    if GetVehicleDoorAngleRatio(car, d.door) < 0.3 and control(car) then SetVehicleDoorOpen(car, d.door, false, false) end
    o.anchor = nil
    -- walked to the door with the cuffed pose on top (the get-in move alone drops it), then the last step in
    local bone = GetEntityBoneIndexByName(car, d.bone)
    local door = bone ~= -1 and GetWorldPositionOfEntityBone(car, bone) or GetEntityCoords(car)
    TaskFollowNavMeshToCoord(o.ped, door.x, door.y, door.z, 1.0, 15000, 1.0, 0, 40000.0)
    cuffed_idle(o.ped)
    wait_until(15000, function() return not current(s, o, mine) or #(GetEntityCoords(o.ped) - door) < 1.5 end)
    if not current(s, o, mine) then return end
    TaskEnterVehicle(o.ped, car, 5000, d.seat, 1.0, 1, 0)
    wait_until(5000, function() return not current(s, o, mine) or IsPedInVehicle(o.ped, car, false) end)
    if not current(s, o, mine) then return end
    if not IsPedInVehicle(o.ped, car, false) then TaskWarpPedIntoVehicle(o.ped, car, d.seat) end -- (stuck: in anyway)
    ClearPedSecondaryTask(o.ped) -- (the cuffed pose walked in with them: left on, it blocks the one played when they're taken out)
    shut = { car = car, d = d } -- (left open: the officer shuts it, the interact key at the door)
    o.seated, Custody[o.net] = car, { ped = o.ped, car = car }
    local st = nearest_station(GetEntityCoords(car))
    if st then SetNewWaypoint(st.x, st.y) end
    Prompt('custody', 'info', L('Prisoner in custody'),
        L('Drive to a police station and stop in the blue circle to book them in. Waypoint set: %s.'):format(st and st.name or L('none')), 9000)
    Prompt('door', 'info', L('Close the door'), L('Press %s at the door.'):format(KeyName('+c3r_interact', 'E')), 6000)
end

function TASKS.sit(s, o)
    if IsPedInAnyVehicle(o.ped, false) then return end
    if o.escorted then DetachEntity(o.ped, true, false) end
    o.escorted, o.following, o.sitting = false, false, true
    if sat(o.ped) then return end
    ClearPedTasks(o.ped)
    sit_down(o)
end

function TASKS.getup(s, o, mine)
    if not o.cuffed then return settle(s, o, mine) end
    o.anchor = GetEntityCoords(o.ped) -- (run_task has already stood them up)
    cuffed_idle(o.ped)
end

function TASKS.unseat(s, o, mine)
    local car = GetVehiclePedIsIn(o.ped, false) -- (whatever they're really sat in: the one noted can be out of date)
    if car == 0 then car = o.seated end
    local held, was_out = Custody[o.net], o.out
    o.seated, o.out, Custody[o.net] = nil, true, nil
    if car and car ~= 0 and IsPedInVehicle(o.ped, car, false) then
        ClearPedTasks(o.ped) -- (a drive or a hold on them keeps them sat there)
        for _, flag in ipairs(o.cuffed and { 16 } or { 0, 16 }) do -- (a prisoner is lifted out; anyone else climbs out)
            TaskLeaveVehicle(o.ped, car, flag)
            if wait_until(flag == 16 and 3000 or 5000, function() return not IsPedInAnyVehicle(o.ped, false) end) then break end
        end
        if IsPedInAnyVehicle(o.ped, false) then -- still sat there: say so, rather than the menu thinking they're out
            o.seated, o.out, Custody[o.net] = car, was_out, held
            return
        end
    end
    if current(s, o, mine) and o.cuffed then
        o.anchor = GetEntityCoords(o.ped)
        ClearPedSecondaryTask(o.ped) -- (a pose still on from before, hidden by the seat, would block this one)
        cuffed_idle(o.ped)
    else
        settle(s, o, mine)
    end
end

-- Whoever the officer is walking by the cuffs right now.
local function escorting()
    local out = {}
    for _, o in pairs(Stop and Stop.occ or {}) do
        if o.escorted and DoesEntityExist(o.ped) then out[#out + 1] = o end
    end
    return out
end

-- The station whose blue circle p is in, if any.
local function in_circle(p)
    local st = nearest_station(p)
    return st and #(vector2(st.x, st.y) - vector2(p.x, p.y)) < Config.BookingRadius and st or nil
end

local function book(ped, st)
    if NetworkGetEntityIsNetworked(ped) then TriggerServerEvent('c3r:callout:custody', { PedToNet(ped) }, 'booked') end -- (a callout's prisoner)
    NetworkFadeOutEntity(ped, false, true)
    SetTimeout(1500, function() if DoesEntityExist(ped) then DeleteEntity(ped) end end)
    Prompt('custody', 'ok', L('Prisoner booked'), L('Booked into %s.'):format(st.name), 6000)
end

-- Booked: stopped in a station's blue circle with them in the back, or walked into it with them by the cuffs.
CreateThread(function()
    while true do
        local walking = escorting()
        if next(Custody) or #walking > 0 then
            local me = PlayerPedId()
            local car = GetVehiclePedIsIn(me, false)
            for net, c in pairs(Custody) do
                if not DoesEntityExist(c.ped) or IsEntityDead(c.ped) or not IsPedInVehicle(c.ped, c.car, false) then
                    Custody[net] = nil
                elseif car == c.car and GetEntitySpeed(car) < 1.0 then
                    local st = in_circle(GetEntityCoords(car))
                    if st and control(c.ped) then
                        Custody[net] = nil
                        book(c.ped, st)
                    end
                end
            end
            local st = car == 0 and in_circle(GetEntityCoords(me))
            for _, o in ipairs(st and walking or {}) do
                if control(o.ped) then
                    DetachEntity(o.ped, true, false)
                    o.escorted = false -- still cuffed: the stop ends as an arrest
                    book(o.ped, st)
                end
            end
            Wait(500)
        else
            Wait(2000)
        end
    end
end)

-- Where to stop: a blue circle on the ground at each station near you, while someone's in the back or
-- being walked by the cuffs.
CreateThread(function()
    local ground = {} -- [station] = z of the ground there, found once
    while true do
        local near = false
        if next(Custody) or #escorting() > 0 then
            local me = GetEntityCoords(PlayerPedId())
            for _, st in ipairs(Config.Stations) do
                if #(vector2(st.x, st.y) - vector2(me.x, me.y)) < 150.0 then
                    near = true
                    if not ground[st] then
                        local ok, z = GetGroundZFor_3dCoord(st.x, st.y, st.z + 2.0, false)
                        ground[st] = ok and z or st.z - 1.0
                    end
                    local size = Config.BookingRadius * 2
                    DrawMarker(1, st.x, st.y, ground[st] - 0.1, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, size, size, 1.0,
                        40, 120, 255, 110, false, false, 2, false, nil, nil, false)
                end
            end
        end
        Wait(near and 0 or 1000)
    end
end)

-- ─── felony stop ──────────────────────────────────────────────────────────────
-- Out with hands up and their back to the officer, walked backwards toward them, then on their knees. The poses
-- hold (the body language loop puts them back) until another task, the cuffs say, takes over.

-- [step] = { dict, clip, flag }: hands up (upper body, so they can walk), and kneeling with hands on the head
FELONY_POSE = {
    out = { 'missminuteman_1ig_2', 'handsup_base', 49 },
    back = { 'missminuteman_1ig_2', 'handsup_base', 49 },
    kneel = { 'random@arrests@busted', 'idle_a', 1 },
}

function DropFelonyPose(o)
    local p = FELONY_POSE[o.felony]
    o.felony, o.moving = nil, false
    if p and DoesEntityExist(o.ped) then StopAnimTask(o.ped, p[1], p[2], 2.0) end
end

local function face_away(ped)
    local me, p = GetEntityCoords(PlayerPedId()), GetEntityCoords(ped)
    SetEntityHeading(ped, GetHeadingFromVector_2d(p.x - me.x, p.y - me.y))
end

-- moving: hands up while a walk task runs (standing still would replace the walk)
local function pose(o, step, moving)
    o.felony = step
    if step ~= 'kneel' and not moving then TaskStandStill(o.ped, -1) end -- (an idle ped wanders: this one stays put)
    local p = FELONY_POSE[step]
    if load_dict(p[1]) then TaskPlayAnim(o.ped, p[1], p[2], 4.0, -4.0, -1, p[3], 0.0, false, false, false) end
end

function TASKS.fel_out(s, o, mine)
    o.out, o.following, o.anchor = true, false, nil
    ClearPedTasks(o.ped)
    if IsPedInAnyVehicle(o.ped, false) then
        for _, flag in ipairs({ 256, 0, 16 }) do -- door left open; normal; teleport out
            TaskLeaveVehicle(o.ped, s.veh, flag)
            if wait_until(flag == 16 and 2000 or 6000, function() return not IsPedInAnyVehicle(o.ped, false) end)
                or not current(s, o, mine) then break end
        end
    end
    if not current(s, o, mine) or IsPedInAnyVehicle(o.ped, false) then return end
    Wait(300)
    face_away(o.ped)
    pose(o, 'out')
end

-- Backwards toward the officer: a strafing walk that keeps them facing the car. If that doesn't move them
-- (it isn't meant for the unarmed), they walk there and turn their back again. They stop a few metres short,
-- to one side of the line between the cars.
function TASKS.fel_back(s, o, mine)
    if IsPedInAnyVehicle(o.ped, false) then return end
    local me, car = GetEntityCoords(PlayerPedId()), DoesEntityExist(s.veh) and GetEntityCoords(s.veh) or GetEntityCoords(o.ped)
    local dir = vector3(me.x - car.x, me.y - car.y, 0.0)
    local len = #dir
    if len < 5.0 then return pose(o, 'back') end -- already close: just stay put
    dir = dir / len
    local side = vector3(-dir.y, dir.x, 0.0)
    local to = me - dir * 4.0 + side * 1.5
    local start = GetEntityCoords(o.ped)
    o.moving = true
    TaskGoToCoordWhileAimingAtCoord(o.ped, to.x, to.y, to.z, car.x, car.y, car.z, 1.0, false, 0.5, 4.0, true, 0, false, 0)
    pose(o, 'back', true)
    Wait(1500)
    if current(s, o, mine) and #(GetEntityCoords(o.ped) - start) < 0.3 then
        TaskGoStraightToCoord(o.ped, to.x, to.y, to.z, 1.0, math.floor(len + 6) * 1000, 0.0, 0.5)
        pose(o, 'back', true)
    end
    wait_until(math.floor(len + 8) * 1000, function() return not current(s, o, mine) or #(GetEntityCoords(o.ped) - to) < 1.0 end)
    o.moving = false
    if not current(s, o, mine) then return end
    ClearPedTasks(o.ped)
    face_away(o.ped)
    pose(o, 'back')
end

function TASKS.fel_kneel(s, o, mine)
    if o.felony == 'kneel' or IsPedInAnyVehicle(o.ped, false) or not load_dict('random@arrests@busted') then return end
    ClearPedTasks(o.ped)
    face_away(o.ped)
    o.felony, o.moving, o.following = 'kneel', true, false
    TaskPlayAnim(o.ped, 'random@arrests@busted', 'enter', 4.0, -4.0, -1, 2, 0.0, false, false, false)
    Wait(math.max(500, math.floor(GetAnimDuration('random@arrests@busted', 'enter') * 1000) - 100))
    o.moving = false
    if current(s, o, mine) then pose(o, 'kneel') end
end

-- Their back to the officer, hands up (already on their knees: they stay there), held like the felony poses.
function TASKS.fel_turn(s, o)
    if IsPedInAnyVehicle(o.ped, false) then return end
    o.following = false
    if o.felony ~= 'kneel' then ClearPedTasks(o.ped) end
    face_away(o.ped)
    if o.felony ~= 'kneel' then pose(o, 'back') end
end

-- The server started one: no casual chat, and the engine goes off.
RegisterNetEvent('c3r:felony', function(after_chase)
    local s = Stop
    if not s then return end
    s.felony = true
    CreateThread(function()
        if DoesEntityExist(s.veh) and control(s.veh) then SetVehicleEngineOn(s.veh, false, true, true) end
    end)
    Prompt('stop', 'alert', after_chase and L('They gave up: felony stop') or L('Felony stop'),
        L('From cover, one at a time: hold %s (PA) and say "walk backwards toward me", "get on your knees", "passenger, step out of the vehicle". Or press %s. Then walk up and cuff them.'):format(PaKeyName(), KeyName('+c3r_radial', 'G')), 14000)
end)

-- ─── running ──────────────────────────────────────────────────────────────────

function DropChaseBlip(s)
    if s.blip and DoesBlipExist(s.blip) then RemoveBlip(s.blip) end
    s.blip = nil
end

give_up = function(s, o)
    o.fleeing, o.doing, o.out, o.following, o.anchor = false, 'fel_out', true, false, nil
    ClearPedTasks(o.ped)
    if not s.foot then -- the stop turns into a felony stop (the server's too): hands up, back to the officer
        s.felony = true
        face_away(o.ped)
        pose(o, 'out')
    else
        stand(o)
    end
    TriggerServerEvent('c3r:stop:pursuit', 'caught', o.net)
end

-- Off and running from someone. A flee task doesn't always take (the server's own peds, a callout's, ignore it), so
-- if they aren't moving in a moment they're sent sprinting straight away instead. -> true once they're running.
function RunFrom(ped, from)
    ClearPedTasks(ped)
    SetBlockingOfNonTemporaryEvents(ped, false) -- (held still for a story or a stop: let them react again)
    TaskSmartFleePed(ped, from, 1000.0, -1, false, false)
    if wait_until(1500, function() return GetEntitySpeed(ped) > 1.5 end) then return true end
    local p, at = GetEntityCoords(ped), GetEntityCoords(from)
    local dir = p - at
    if #dir < 0.1 then dir = GetEntityForwardVector(ped) end
    local to = p + dir / #dir * 150.0
    TaskGoToCoordAnyMeans(ped, to.x, to.y, to.z, 3.0, 0, false, 786603, 0.0) -- (3.0: a sprint)
    return wait_until(2000, function() return GetEntitySpeed(ped) > 1.5 end)
end

-- They give up when the officer catches up (or tases them); far enough ahead for 10 s, they got away.
local function since(t, yes) return yes and (t or GetGameTimer()) or nil end
local function chase(s, o, mine)
    local near, far
    while current(s, o, mine) do
        if IsEntityDead(o.ped) then return end
        if IsPedRagdoll(o.ped) or IsPedBeingStunned(o.ped, 0) then -- tased or tackled: up again, they're done
            wait_until(8000, function() return not IsPedRagdoll(o.ped) and not IsPedBeingStunned(o.ped, 0) end)
            break
        end
        local d = #(GetEntityCoords(PlayerPedId()) - GetEntityCoords(o.ped))
        local tailed = BackupOnTarget and BackupOnTarget(GetEntityCoords(o.ped), Config.Flee.lose_distance)
        near, far = since(near, d < Config.Flee.catch_distance), since(far, d > Config.Flee.lose_distance and not tailed)
        if near and GetGameTimer() - near > 800 then break end
        if far and GetGameTimer() - far > 10000 then
            o.fleeing, o.escaped, s.lost_on_foot = false, true, true
            Prompt('stop', 'info', L('Suspect lost'), L('They got away.'), 5000)
            return TriggerServerEvent('c3r:stop:pursuit', 'lost', o.net, true)
        end
        Wait(200)
    end
    if current(s, o, mine) then give_up(s, o) end
end

function TASKS.flee(s, o, mine)
    o.fleeing, o.out, o.following, o.spot = true, true, false, nil
    if o.escorted then DetachEntity(o.ped, true, false) o.escorted = false end
    if IsPedInAnyVehicle(o.ped, false) then
        TaskLeaveVehicle(o.ped, GetVehiclePedIsIn(o.ped, false), 256)
        wait_until(4000, function() return not IsPedInAnyVehicle(o.ped, false) end)
    end
    if not current(s, o, mine) then return end
    if not RunFrom(o.ped, PlayerPedId()) then -- (couldn't get going: they think better of it)
        if current(s, o, mine) then give_up(s, o) end
        return
    end
    Prompt('stop', 'alert', L('Foot pursuit'), L('They ran! Catch up with them, or tase them.'), 6000)
    chase(s, o, mine)
end

function TASKS.surrender(s, o, mine)
    if IsPedInAnyVehicle(o.ped, false) then
        TaskLeaveVehicle(o.ped, GetVehiclePedIsIn(o.ped, false), 256)
        wait_until(5000, function() return not IsPedInAnyVehicle(o.ped, false) end)
    end
    if current(s, o, mine) then give_up(s, o) end
end

-- net = whose task it is; arg = what it needs to know (the sobriety test: { impaired })
local function run_task(name, net, arg)
    local s, run = Stop, TASKS[name]
    local o = s and s.occ[net]
    if not s or not run then return end
    if OFFICER_TASKS[name] then return CreateThread(function() run(s, o) end) end -- it's the officer doing it
    if not o then return end
    local mine = {}
    if o.felony and name:sub(1, 4) ~= 'fel_' and name ~= 'handsup' then DropFelonyPose(o) end
    if o.sitting and name ~= 'sit' then -- any other order: up off the ground first
        o.sitting = false
        StopAnimTask(o.ped, SIT[1], SIT[2], 2.0)
    end
    o.task, o.doing, o.anchor = mine, name, nil
    CreateThread(function()
        if not control(o.ped) then return log('task %s: no control of the %s', name, o.role) end
        if name ~= 'cuff' then OffGround(o.ped) end
        run(s, o, mine, arg)
    end)
end
RegisterNetEvent('c3r:stop:task', run_task)

-- The officer's at the window, and they've got a gun: a few shots, then off, and the server starts the chase.
shoot_and_run = function(s)
    if Stop ~= s or not (control(s.ped) and control(s.veh)) or not IsPedInVehicle(s.ped, s.veh, false) then return end
    local me, gun = PlayerPedId(), GetHashKey('WEAPON_PISTOL')
    GiveWeaponToPed(s.ped, gun, 40, false, true)
    SetCurrentPedWeapon(s.ped, gun, true)
    TaskDriveBy(s.ped, me, 0, 0.0, 0.0, 0.0, 30.0, 35, true, GetHashKey('FIRING_PATTERN_BURST_FIRE_DRIVEBY')) -- UNVERIFIED firing pattern
    Wait(3500)
    if not DoesEntityExist(s.ped) or IsEntityDead(s.ped) then return end
    SetCurrentPedWeapon(s.ped, GetHashKey('WEAPON_UNARMED'), true) -- (it's in the car now: a search finds it)
    RemoveWeaponFromPed(s.ped, gun)
    if Stop == s and IsPedInVehicle(s.ped, s.veh, false) then TriggerServerEvent('c3r:stop:act', 'shots', nil, s.ped_net, true) end
end

-- /cancelpursuit, or dispatch told so: not chasing them any more. They got away: the warrant or BOLO goes on the record.
function CancelPursuit()
    local s = Stop
    if not s then return false, 'no_pursuit' end
    local running
    for net, o in pairs(s.occ) do
        if o.fleeing then
            running, o.fleeing, o.escaped, s.lost_on_foot = net, false, true, true
        end
    end
    if not s.pursuit and not running then return false, 'no_pursuit' end
    Prompt('stop', 'info', L('Pursuit called off'), L('They got away.'), 5000)
    TriggerServerEvent('c3r:stop:pursuit', 'lost', running or s.ped_net, running ~= nil)
    pcall(function() exports.c3r:cancelPursuitBackup() end)
    return true
end
exports('cancelPursuit', CancelPursuit)
RegisterCommand('cancelpursuit', function()
    if not CancelPursuit() then Prompt('stop', 'info', L('No pursuit'), L('You are not chasing anyone.'), 4000) end
end, false)

-- Pulled over? No: flat out, through the lights, until they're boxed in, wrecked or stuck. Then they give
-- up, or bail out and run (the server's call). Too far behind for 10 s and they got away.
pursuit = function(s)
    if not claim(s) or Stop ~= s then return end
    s.pursuit = true
    Wait(s.hint.slow and 1500 or 600)
    if Stop ~= s then return end
    SetDriverAbility(s.ped, 1.0)
    SetDriverAggressiveness(s.ped, 1.0)
    TaskVehicleDriveWander(s.ped, s.veh, 40.0, 786468)
    Prompt('stop', 'alert', L('Pursuit'), L('They are not stopping! Stay with them.'), 8000)
    if not s.blip then -- a flashing red marker on the fleeing car, gone when the chase is
        s.blip = AddBlipForEntity(s.veh)
        SetBlipColour(s.blip, 1)
        SetBlipFlashes(s.blip, true)
        ShowHeadingIndicatorOnBlip(s.blip, true)
        BeginTextCommandSetBlipName('STRING')
        AddTextComponentSubstringPlayerName(L('Fleeing suspect'))
        EndTextCommandSetBlipName(s.blip)
    end
    local far, still
    while Stop == s do
        if not DoesEntityExist(s.veh) or not DoesEntityExist(s.ped) or IsEntityDead(s.ped) then return end
        local d = #(GetEntityCoords(PlayerPedId()) - GetEntityCoords(s.veh))
        -- not lost while backup (a pursuit car or the helicopter) is still on them
        local tailed = BackupOnTarget and BackupOnTarget(GetEntityCoords(s.veh), Config.Flee.lose_distance)
        far, still = since(far, d > Config.Flee.lose_distance and not tailed), since(still, GetEntitySpeed(s.veh) < 1.0)
        if far and GetGameTimer() - far > 10000 then
            local driver = s.occ[s.ped_net]
            if driver then driver.escaped = true end
            Prompt('stop', 'info', L('Suspect lost'), L('They got away.'), 5000)
            return TriggerServerEvent('c3r:stop:pursuit', 'lost', s.ped_net)
        end
        if (still and GetGameTimer() - still > 3000) or GetVehicleEngineHealth(s.veh) < 250.0
            or IsEntityUpsidedown(s.veh) or not IsPedInVehicle(s.ped, s.veh, false) then
            break
        end
        Wait(250)
    end
    DropChaseBlip(s)
    if Stop ~= s then return end
    if control(s.veh) then SetVehicleUndriveable(s.veh, true) end
    s.pursuit, s.stopped = false, true
    run_task(s.hint.bail and 'flee' or 'surrender', s.ped_net)
end

-- A felony stop answered by flooring it: the car is let go of and the chase runs from here.
RegisterNetEvent('c3r:stop:fleeCar', function(bail)
    local s = Stop
    if not s or s.foot or not DoesEntityExist(s.veh) or not s.ped or not IsPedInVehicle(s.ped, s.veh, false) then return end
    s.felony, s.stopped, s.mode, s.manual, s.parked = false, false, nil, false, nil
    s.hint.bail = bail == true
    CreateThread(function()
        if not (control(s.veh) and control(s.ped)) then return end
        SetVehicleUndriveable(s.veh, false)
        SetVehicleEngineOn(s.veh, true, true, false)
        ClearPedTasks(s.ped) -- drop the hold
        pursuit(s)
    end)
end)

-- ─── body language ────────────────────────────────────────────────────────────
-- Out of the car and standing about, they show it: the drunk sway, the nervous fidget, the rude fold their
-- arms. The cuffed keep their hands behind their back.
local LOOKS = {
    nervous = { 'amb@world_human_stand_impatient@male@no_sign@base', 'base' },
    high = { 'amb@world_human_stand_impatient@male@no_sign@base', 'base' },
    rude = { 'amb@world_human_hang_out_street@female_arms_crossed@base', 'base' },
}
body = function(s)
    while Stop == s do
        for _, o in pairs(s.occ) do
            local ped = o.ped
            if DoesEntityExist(ped) and not IsEntityDead(ped) and not IsPedInAnyVehicle(ped, false)
                and NetworkHasControlOfEntity(ped) and not o.leaving and not o.transported then
                if o.felony and not o.cuffed and not o.moving then -- a felony pose dropped (a talking gesture): back to it
                    local p = FELONY_POSE[o.felony]
                    if p and not IsEntityPlayingAnim(ped, p[1], p[2], 3) and load_dict(p[1]) then
                        TaskPlayAnim(ped, p[1], p[2], 4.0, -4.0, -1, p[3], 0.0, false, false, false)
                    end
                end
                -- told to stand somewhere: drifted off it, they walk back; started wandering on it, they stop
                if o.anchor and not o.escorted and not o.fleeing and not o.following and not o.felony then
                    local d, now = #(GetEntityCoords(ped) - o.anchor), GetGameTimer()
                    if d > 1.0 and (not o.returning or now > o.returning) then
                        o.returning = now + 6000
                        TaskGoStraightToCoord(ped, o.anchor.x, o.anchor.y, o.anchor.z, 1.0, 6000, GetEntityHeading(ped), 0.3)
                    elseif d <= 1.0 and (o.returning or GetEntitySpeed(ped) > 0.3) then
                        o.returning = nil
                        rest(o)
                    end
                end
                if o.sitting and not sat(ped) then sit_down(o) -- (cuffed or not)
                elseif o.cuffed then
                    if prone(ped) then
                        pin_prone(ped, true)
                        if not IsEntityPlayingAnim(ped, PRONE[1], prone_clip(ped), 3) then lie_cuffed(ped) end
                    elseif not IsEntityPlayingAnim(ped, cuffed_anim(ped)[1], cuffed_anim(ped)[2], 3) then cuffed_idle(ped) end
                elseif o.out and not o.fleeing and not o.felony then
                    if WALKS[o.look] and not o.walk then
                        o.walk = true
                        walk_style(ped, WALKS[o.look])
                    end
                    local a = LOOKS[o.look]
                    if a and (o.doing == 'exit' or o.doing == 'stay') and not IsEntityPlayingAnim(ped, a[1], a[2], 3)
                        and load_dict(a[1]) then
                        TaskPlayAnim(ped, a[1], a[2], 2.0, -2.0, -1, 49, 0.0, false, false, false)
                    end
                end
            end
        end
        Wait(500)
    end
end

-- ─── what the driver does: the mode key ───────────────────────────────────────
-- The AI pulls over by itself first. If it stops somewhere bad (or the officer wants it elsewhere), the
-- mode key takes over: lead it on, have it follow, steer it by hand, or halt it where it is.

local MODES = {
    { id = 'front', label = L('Follow in front'), desc = L('They drive ahead of your car. Lead them to a better spot, then Halt.') },
    { id = 'behind', label = L('Follow behind'), desc = L('They follow your car.') },
    { id = 'steer', label = L('Manual steer'), desc = L('The arrow keys drive their car.') },
    { id = 'halt', label = L('Halt'), desc = L('They stop where they are.') },
    { id = 'cancel', label = L('Stop pullover'), desc = L('Let them go. The stop is cancelled.') },
}
local MODE_PROMPT = {
    front = L('The driver is staying in front of you.'), behind = L('The driver is following you.'),
    steer = L('You are steering their car with the arrow keys.'), halt = L('The driver has stopped.'),
}

local picking = nil -- index into MODES while the picker is open

local function mode_key() return KeyName('+c3r_mode', 'U') end

-- Brake to a stop where they are, then hold there like a normal stop.
local function halt(s)
    s.mode = nil
    SetEntityMaxSpeed(s.veh, 500.0)
    hold(s)
    wait_until(6000, function() return Stop ~= s or s.mode or GetEntitySpeed(s.veh) < 0.5 end)
    if Stop ~= s or s.mode then return end
    SetVehicleUndriveable(s.veh, true)
    s.stopped = true
end

-- Arrow keys -> a short temp action, renewed while held: up / down drive, left / right steer.
local function steer(s)
    SetEntityMaxSpeed(s.veh, Config.Modes.steer_speed)
    while Stop == s and s.mode == 'steer' do
        for _, c in ipairs({ 172, 173, 174, 175 }) do DisableControlAction(0, c, true) end
        local up, down = IsDisabledControlPressed(0, 172), IsDisabledControlPressed(0, 173)
        local left, right = IsDisabledControlPressed(0, 174), IsDisabledControlPressed(0, 175)
        local action = 1 -- nothing held: brake and wait
        if up then action = left and 7 or right and 8 or 9
        elseif down then action = left and 13 or right and 14 or 22
        elseif left then action = 7
        elseif right then action = 8 end
        TaskVehicleTempAction(s.ped, s.veh, action, 120)
        Wait(0)
    end
    if DoesEntityExist(s.veh) then SetEntityMaxSpeed(s.veh, 500.0) end
end

-- Config.Modes.gap, plus however much longer than a car they are. (A semi's trailer only counts when it's ahead of
-- the officer: that's when it ends up between the two.)
local CAR_LENGTH = 6.0
local function follow_gap(s, ahead)
    local function length(v)
        local low, high = GetModelDimensions(GetEntityModel(v))
        return high.y - low.y
    end
    local long = length(s.veh)
    local has, trailer = GetVehicleTrailerVehicle(s.veh)
    if ahead and has then long = long + length(trailer) end
    return Config.Modes.gap + math.max(0.0, long - CAR_LENGTH)
end

-- auto: the car's being led for the officer (lead), not by a choice from the mode key.
local function set_mode(s, id, auto)
    if id == 'cancel' then return TriggerServerEvent('c3r:stop:act', 'cancel') end
    CreateThread(function()
        if not (control(s.veh) and control(s.ped)) then return Notify('~b~C~w~3~r~R~s~ ' .. L('Unable: no control of the car.')) end
        if not IsPedInVehicle(s.ped, s.veh, false) then
            return Prompt('mode', 'info', L('Driver is out of the car'), L('Have them get back in first.'), 4000)
        end
        local own = GetVehiclePedIsIn(PlayerPedId(), false)
        if (id == 'front' or id == 'behind') and own == 0 then
            return Prompt('mode', 'info', L('Get in your car'), L('They follow your vehicle, so you need to be in it.'), 4000)
        end
        s.manual, s.stopped, s.auto = true, false, auto -- the automatic pull-over stops steering them from here on
        s.mode = id ~= 'halt' and id or nil
        s.kept = id == 'halt' -- (the officer told them to stay: driving off doesn't bring them along, see below)
        SetVehicleUndriveable(s.veh, false)
        ClearPedTasks(s.ped)
        if id == 'front' then
            SetEntityMaxSpeed(s.veh, 500.0)
            TaskVehicleEscort(s.ped, s.veh, own, 0, Config.Modes.speed, Config.Pullover.bend_style, follow_gap(s, true), 0, 20.0)
        elseif id == 'behind' then
            SetEntityMaxSpeed(s.veh, 500.0)
            TaskVehicleFollow(s.ped, s.veh, own, Config.Modes.speed, Config.Pullover.bend_style, math.floor(follow_gap(s)))
        elseif id == 'steer' then
            CreateThread(function() steer(s) end)
        else
            halt(s)
        end
        if not auto then Prompt('stop', 'info', MODE_PROMPT[id], L('Tap %s to change mode.'):format(mode_key()), id == 'halt' and 5000 or nil) end
    end)
end

-- Led for the officer (not by a mode they chose): the car stops, or they get out, and they stop there too, in front of it.
local function until_stopped(s)
    local still
    while Stop == s and s.auto do
        local own = GetVehiclePedIsIn(PlayerPedId(), false)
        if own == 0 or GetEntitySpeed(own) < 1.0 then
            still = still or GetGameTimer()
            if GetGameTimer() - still > 2000 then
                s.auto, s.manual, s.mode = nil, false, nil
                return halt(s)
            end
        else
            still = nil
        end
        Wait(250)
    end
end

-- On the lights: they go ahead of the officer's car, and stop where they are when it stops, or the officer gets out. Any
-- choice from the mode key takes over from this.
lead = function(s)
    if not claim(s) or gone(s) then return end
    Wait(s.hint.slow and 2500 or 800) -- noticing the lights takes a moment (longer when drunk)
    if gone(s) then return end
    if GetVehiclePedIsIn(PlayerPedId(), false) == 0 then return pull_over(s) end
    s.auto = true
    set_mode(s, 'front', true)
    until_stopped(s)
end

local function close_picker()
    picking = nil
    SendNUIMessage({ type = 'modes', open = false })
end

RegisterCommand('+c3r_mode', function()
    if not Stop or Stop.pursuit or Stop.foot then return end
    if Stop.assist then return Prompt('mode', 'info', L('Not your stop'), L('The officer who made the stop decides what the driver does.'), 4000) end
    if picking then return close_picker() end
    picking = 1 -- Follow in front first
    SendNUIMessage({ type = 'modes', open = true, items = MODES, index = picking, current = Stop.mode or (Stop.stopped and 'halt') })
    CreateThread(function()
        while picking and Stop do
            for _, c in ipairs({ 172, 173, 176, 177, 191, 201 }) do DisableControlAction(0, c, true) end
            if IsDisabledControlJustPressed(0, 172) then picking = (picking - 2) % #MODES + 1 end
            if IsDisabledControlJustPressed(0, 173) then picking = picking % #MODES + 1 end
            if IsDisabledControlJustPressed(0, 172) or IsDisabledControlJustPressed(0, 173) then
                SendNUIMessage({ type = 'modes', open = true, items = MODES, index = picking,
                                 current = Stop.mode or (Stop.stopped and 'halt') })
            end
            if IsDisabledControlJustPressed(0, 191) or IsDisabledControlJustPressed(0, 201) then
                local id = MODES[picking].id
                close_picker()
                set_mode(Stop, id)
            elseif IsDisabledControlJustPressed(0, 177) then
                close_picker()
            end
            Wait(0)
        end
        if picking then close_picker() end
    end)
end, false)
RegisterCommand('-c3r_mode', function() end, false)
RegisterKeyMapping('+c3r_mode', L('Traffic stop: what the driver does (c3r)'), 'keyboard', Config.ModeKey)

-- ─── the end of a stop ────────────────────────────────────────────────────────

-- One person, back to being an ordinary ped the game can clean up. A callout person is still the call's: they're
-- only let go of (another officer's game may need them), and the call gives them back what they were doing.
local function free_ped(net, o)
    if o.callout then
        if o.walk then ResetPedMovementClipset(o.ped, 0.0) end
        TaskClearLookAt(o.ped)
        if o.cuffed and not o.seated and not prone(o.ped) then cuffed_idle(o.ped) end -- (left standing in cuffs: hands stay cuffed)
        SetPedKeepTask(o.ped, o.cuffed == true)
        -- in cuffs (in the back of the car, or left standing): still this officer's prisoner, on this game. Handed to
        -- another game, they'd lose the cuffs (that game never put them on) and this officer could reach them no more.
        return SetNetworkIdCanMigrate(net, not (o.cuffed or Custody[net]))
    end
    if o.felony then DropFelonyPose(o) end
    OffGround(o.ped)
    if o.cuffed then
        if o.escorted then DetachEntity(o.ped, true, false) end
        local a = cuffed_anim(o.ped)
        Cuffs(o.ped, nil)
        StopAnimTask(o.ped, a[1], a[2], 1.0)
    end
    if o.sitting then StopAnimTask(o.ped, SIT[1], SIT[2], 1.0) end
    if o.walk then ResetPedMovementClipset(o.ped, 0.0) end
    SetBlockingOfNonTemporaryEvents(o.ped, false)
    SetPedKeepTask(o.ped, false)
    TaskClearLookAt(o.ped)
    SetNetworkIdCanMigrate(net, true)
    SetEntityAsNoLongerNeeded(o.ped)
end

-- Whatever happens, they go back to being ordinary traffic the game can clean up.
local function let_go(s)
    if not s.assist and DoesEntityExist(s.veh) and not s.towed then -- (a towed car is the tow truck's; a helper's never theirs)
        SetVehicleUndriveable(s.veh, false)
        SetEntityMaxSpeed(s.veh, 500.0)
        SetVehicleIndicatorLights(s.veh, 0, false)
        if s.locked then s.locked = false SetVehicleDoorsLocked(s.veh, 1) end -- (locked while they were out: watch)
        SetVehicleIndicatorLights(s.veh, 1, false)
        SetNetworkIdCanMigrate(s.veh_net, true)
        if not Entity(s.veh).state.c3r_callout then SetEntityAsNoLongerNeeded(s.veh) end -- (a call's car is the call's, empty or not)
    end
    for net, o in pairs(s.occ) do
        if Custody[net] or o.transported or o.away then
            -- in the back of the officer's car (still theirs, until booked), or in the transport van (its, until it
            -- fades), or another officer's game has them
        elseif DoesEntityExist(o.ped) then
            free_ped(net, o)
        end
    end
end

-- Out of the car (if they're in it) and away on foot.
local function walk_off(o)
    if o.callout or not control(o.ped) then return end -- (the call says what they do next)
    OffGround(o.ped)
    if IsPedInAnyVehicle(o.ped, false) then
        TaskLeaveVehicle(o.ped, GetVehiclePedIsIn(o.ped, false), 0)
        wait_until(5000, function() return not IsPedInAnyVehicle(o.ped, false) end)
    end
    TaskWanderStandard(o.ped, 10.0, 10)
end

-- Done: everyone back in their seat, signal, and pull back into traffic. With the car towed or the driver
-- arrested (or gone), whoever's left walks.
local function drive_off(s)
    if DoesEntityExist(s.veh) and s.locked then SetVehicleDoorsLocked(s.veh, 1) end -- (theirs again: see watch)
    local free = {}
    for _, o in pairs(s.occ) do
        o.task = nil -- any task still running for them stops here
        if not o.cuffed and not o.escaped and DoesEntityExist(o.ped) and not IsEntityDead(o.ped) then free[#free + 1] = o end
    end
    local driver = s.occ[s.ped_net]
    if driver and driver.callout then return end -- (the call says what they do next)
    if s.towed or not DoesEntityExist(s.veh) or not driver or driver.cuffed or driver.escaped
        or not DoesEntityExist(s.ped) or IsEntityDead(s.ped) then
        for _, o in ipairs(free) do CreateThread(function() walk_off(o) end) end
        return
    end
    if not (control(s.ped) and control(s.veh)) then return log('drive off: no control of the car or driver') end
    SetVehicleUndriveable(s.veh, false)
    SetEntityMaxSpeed(s.veh, 500.0)
    for _, o in ipairs(free) do
        if not IsPedInVehicle(o.ped, s.veh, false) and control(o.ped) then
            TaskEnterVehicle(o.ped, s.veh, 15000, o.seat, 1.0, 1, 0)
        end
    end
    if not wait_until(16000, function()
        for _, o in ipairs(free) do
            if DoesEntityExist(o.ped) and not IsEntityDead(o.ped) and not IsPedInVehicle(o.ped, s.veh, false) then return false end
        end
        return true
    end) and not IsPedInVehicle(s.ped, s.veh, false) then return end
    Wait(2500)
    SetVehicleIndicatorLights(s.veh, 1, true) -- left, back out into the lane
    SetBlockingOfNonTemporaryEvents(s.ped, false)
    ClearPedTasks(s.ped) -- drop the hold (a long wait temp action) first; a seated ped stays seated
    TaskVehicleDriveWander(s.ped, s.veh, 15.0, 786603)
    Wait(6000)
    SetVehicleIndicatorLights(s.veh, 1, false)
end

-- "Get out of here" (Orders): whatever they were doing, everyone this game has who isn't in the back of a patrol
-- car is let go of, uncuffed, out of the car and running from the officer. A callout's people too.
local function scram(s)
    if DoesEntityExist(s.veh) and s.locked then s.locked = false SetVehicleDoorsLocked(s.veh, 1) end
    local going = {}
    for net, o in pairs(s.occ) do
        if not (Custody[net] or o.transported or o.away) and DoesEntityExist(o.ped) and not IsEntityDead(o.ped) and control(o.ped) then
            if o.felony then DropFelonyPose(o) end
            if o.escorted then DetachEntity(o.ped, true, false) end
            Cuffs(o.ped, nil)
            OffGround(o.ped)
            ClearPedTasks(o.ped) -- (the cuffed idle, sitting, hands up)
            o.cuffed, o.escorted, o.felony, o.callout, o.task = false, false, nil, nil, nil -- (free_ped: let go, not kept)
            if IsPedInAnyVehicle(o.ped, false) then TaskLeaveVehicle(o.ped, GetVehiclePedIsIn(o.ped, false), 256) end
            going[#going + 1] = o
        end
    end
    wait_until(4000, function()
        for _, o in ipairs(going) do if DoesEntityExist(o.ped) and IsPedInAnyVehicle(o.ped, false) then return false end end
        return true
    end)
    for _, o in ipairs(going) do CreateThread(function() RunFrom(o.ped, PlayerPedId()) end) end
end

RegisterNetEvent('c3r:stop:scram', function() if Stop then Stop.scram = true end end)

-- ─── the ID card ─────────────────────────────────────────────────────────────
-- Shown top right for 15 s when handed over; Backspace hides and shows it again until the stop ends.

local id_shot = nil -- their headshot, registered while the card is held

-- The ped's headshot as an image the page can load (a transparent one: the card has its own blue).
local function headshot(ped)
    if id_shot then UnregisterPedheadshot(id_shot) id_shot = nil end
    if not ped or not DoesEntityExist(ped) then return nil end
    local h = RegisterPedheadshotTransparent(ped)
    local ok = wait_until(3000, function() return IsPedheadshotReady(h) and IsPedheadshotValid(h) end)
    if not ok then UnregisterPedheadshot(h) return nil end
    id_shot = h
    local txd = GetPedheadshotTxdString(h)
    -- GTA reuses the same few texture names (pedmugshot_01...): without something new on the address the page
    -- shows the image it already has, the first person's face
    return ('https://nui-img/%s/%s?t=%d'):format(txd, txd, GetGameTimer())
end

local id_held = false

local function drop_id()
    id_held = false
    SendNUIMessage({ type = 'idcard', clear = true })
    if id_shot then UnregisterPedheadshot(id_shot) id_shot = nil end
end

-- Config.IdCardKey (Backspace) hides / shows the card while one is held (with the menu open, its page takes the
-- key itself); while it does, Backspace is the card's, not the callout objective's. ← → (174 / 175) swap it for
-- the car's registration. Not while the arrows steer their car, or a picker has Backspace.
function IdCardHeld() return id_held end

RegisterCommand('+c3r_idcard', function()
    if id_held and not IsNuiFocused() and IsControlEnabled(0, 177) and not PickingPerson() then
        SendNUIMessage({ type = 'idcard', toggle = true })
    end
end, false)
RegisterCommand('-c3r_idcard', function() end, false)
RegisterKeyMapping('+c3r_idcard', L('Stop: hide / show their ID or registration (c3r)'), 'keyboard', Config.IdCardKey or 'BACK')

CreateThread(function()
    while true do
        if id_held then
            if not (Stop and Stop.mode == 'steer') and not PickingPerson()
                and (IsControlJustPressed(0, 174) or IsControlJustPressed(0, 175)) then
                SendNUIMessage({ type = 'idcard', swap = true })
            end
            Wait(0)
        else
            Wait(500)
        end
    end
end)

RegisterNetEvent('c3r:stop:ended', function(outcome)
    local s = Stop
    if s then DropChaseBlip(s) end
    Stop = nil
    if picking then close_picker() end
    ClearPrompt('stop')
    ClearPrompt('mode')
    CloseMenu()
    drop_id()
    -- 'fled': lwk_npcai already has them running, or they got away from a chase; don't hand them a calm
    -- drive-off on top of that (one who got away on foot: the others still go)
    if s then CreateThread(function()
        if s.scram then scram(s)
        elseif not s.assist and (outcome ~= 'fled' or s.lost_on_foot) then drive_off(s) end -- (helping: the car was never ours)
        let_go(s)
    end) end
    if outcome == 'cancelled' and s and s.assist then
        Prompt('stop', 'info', L('Left the stop'), L('The other officer carries on with it.'), 3500)
    elseif outcome == 'cancelled' and s and not (s.foot or s.parked) then
        Prompt('stop', 'info', L('Traffic stop cancelled'), L('They are free to go.'), 3500)
    end
end)

-- Another officer on the stop is moving this person now: let go of them (their game takes over).
RegisterNetEvent('c3r:stop:handover', function(net)
    local s = Stop
    local o = s and s.occ[net]
    if not o then return end
    o.away, o.task = true, nil
    if o.escorted and DoesEntityExist(o.ped) then DetachEntity(o.ped, true, false) end
    o.escorted = false
    if DoesEntityExist(o.ped) then SetNetworkIdCanMigrate(net, true) end
end)

-- This officer is moving them now (they acted on them, or got them back): theirs on this game, as they are.
-- st = { cuffed, out } as the server knows it.
RegisterNetEvent('c3r:stop:take', function(net, st)
    local s = Stop
    local o = s and s.occ[net]
    if not o then return end
    o.away = nil
    if type(st) == 'table' then o.cuffed, o.out = st.cuffed or nil, st.out == true or o.out end
    CreateThread(function()
        if not control(o.ped) or Stop ~= s or o.away then return end -- (ended, or handed on again, meanwhile)
        SetEntityAsMissionEntity(o.ped, true, true)
        SetNetworkIdCanMigrate(net, false)
        SetBlockingOfNonTemporaryEvents(o.ped, true)
        SetPedKeepTask(o.ped, true)
        if o.cuffed then SetEnableHandcuffs(o.ped, true) end -- (the cuffs are this game's to keep on now)
    end)
end)

-- How someone another officer's game is moving is now (cuffed, out of the car), so this game's menu and the
-- "walked away from a chat" rule see them as they are. Never being held by the arm here.
RegisterNetEvent('c3r:stop:state', function(net, st)
    local o = Stop and Stop.occ[net]
    if not o or type(st) ~= 'table' then return end
    o.cuffed, o.out, o.escorted = st.cuffed or nil, st.out == true, false
end)

-- The officer who made this stop is off it (walked away, gone): it's this officer's now, the car and all.
RegisterNetEvent('c3r:stop:promoted', function()
    local s = Stop
    if not s or not s.assist then return end
    s.assist, s.hint.assist = nil, nil
    Prompt('stop', 'info', L('Your stop now'), L('The officer who made the stop has left it. It is yours.'), 6000)
    CreateThread(function() claim(s) end)
end)

-- Free to go while someone else is under arrest: only them, and the stop carries on.
RegisterNetEvent('c3r:stop:released', function(net)
    local s = Stop
    local o = s and s.occ[net]
    if not o then return end
    s.occ[net] = nil
    if not DoesEntityExist(o.ped) then return end
    CreateThread(function()
        walk_off(o)
        free_ped(net, o)
    end)
end)

-- Pulled over and stopped, everyone in their seats: the officer driving off brings them along in front (Follow in
-- front), unless the officer picked Halt for them. Not a car walked up to, a felony stop or a chase.
local function lead_on(s)
    if s.assist or s.foot or s.parked or s.empty or s.pursuit or s.felony or not s.stopped or s.mode or s.kept or s.leading then return end
    local own = GetVehiclePedIsIn(PlayerPedId(), false)
    if own == 0 or own == s.veh or GetPedInVehicleSeat(own, -1) ~= PlayerPedId() then return end
    -- (the officer stopped behind them first, then pulls away: not still rolling in as they come to a stop)
    if GetEntitySpeed(own) < 1.0 then s.waited = true return end
    if not s.waited or GetEntitySpeed(own) < 3.0 then return end
    if not (DoesEntityExist(s.veh) and DoesEntityExist(s.ped) and IsPedInVehicle(s.ped, s.veh, false))
        or #(GetEntityCoords(own) - GetEntityCoords(s.veh)) > 40.0 then return end
    for _, o in pairs(s.occ) do
        if o.out or o.cuffed or o.fleeing or not DoesEntityExist(o.ped) or not IsPedInVehicle(o.ped, s.veh, false) then return end
    end
    s.leading, s.waited = true, nil
    s.auto = true
    set_mode(s, 'front', true)
    CreateThread(function() until_stopped(s) end)
    SetTimeout(3000, function() s.leading = nil end)
end

-- Getting out ends the driving part: the mode card fades, and a car still being led or steered halts
-- where it is, so the officer can walk up and talk to them.
CreateThread(function()
    local was_in = false
    while true do
        local now_in = IsPedInAnyVehicle(PlayerPedId(), false)
        local s = Stop
        if s and now_in then lead_on(s) end
        if s and was_in and not now_in then
            Prompt('stop', 'info', L('Traffic stop'), L('Walk up and press %s to talk to them. Press %s at their car for the vehicle.'):format(KeyName('+c3r_interact', 'E'), KeyName('+c3r_radial', 'G')), 7000)
            if s.manual and not s.auto and not s.stopped and IsPedInVehicle(s.ped, s.veh, false) then
                CreateThread(function()
                    if control(s.veh) and control(s.ped) then
                        ClearPedTasks(s.ped)
                        halt(s)
                    end
                end)
            end
        end
        was_in = now_in
        Wait(Stop and 250 or 1000)
    end
end)

RegisterNetEvent('c3r:stop:refused', function(why) Prompt('target', 'info', L('Unable'), tostring(why), 4000) end)

-- c3r restarting mid-stop: don't leave a car stuck undriveable by the road
AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    if Stop then
        let_go(Stop)
        if Stop.blip and DoesBlipExist(Stop.blip) then RemoveBlip(Stop.blip) end
    end
    for e in pairs(towing) do if DoesEntityExist(e) then DeleteEntity(e) end end
    drop_id()
    if type(clipboard) == 'number' then DeleteEntity(clipboard) end
end)

-- ─── what's said ──────────────────────────────────────────────────────────────
-- GTA's own subtitles: the officer's line, then the answer (who = their name once given, or their role).

local lines, speaking = {}, false

-- Some life while they talk: a talking face, and on foot a hand gesture (upper body only, so walking
-- and standing tasks carry on). Not over raised hands, and not over the officer's clipboard.
local GESTURES = {
    officer = { 'gesture_easy_now', 'gesture_hand_down', 'gesture_point' },
    subject = { 'gesture_shrug_hard', 'gesture_why', 'gesture_me', 'gesture_easy_now' },
}

local function animate(l)
    CreateThread(function()
        local officer = l.who == 'officer'
        local o = not officer and Stop and Stop.occ[l.net]
        local ped = officer and PlayerPedId() or (o and o.ped)
        if not ped or not DoesEntityExist(ped) or IsEntityDead(ped) then return end
        if load_dict('mp_facial') then PlayFacialAnim(ped, 'mic_chatter', 'mp_facial') end
        if IsPedInAnyVehicle(ped, false) or (officer and clipboard) then return end
        -- (not someone in cuffs or being cuffed, or sat on the ground: the gestures are standing ones; not the officer mid-cuffing, kneeling, or holding someone by the cuffs)
        if o and (o.doing == 'handsup' or o.doing == 'cuff' or o.doing == 'uncuff' or o.cuffed or o.sitting or o.fleeing or o.felony) then return end
        if officer and (IsPedUsingAnyScenario(ped) or gripping[ped] or IsEntityPlayingAnim(ped, 'mp_arresting', 'a_uncuff', 3)
            or IsEntityPlayingAnim(ped, 'mp_arrest_paired', 'cop_p2_back_left', 3)) then return end
        local dict = is_male(ped) and 'gestures@m@standing@casual' or 'gestures@f@standing@casual'
        local set = GESTURES[officer and 'officer' or 'subject']
        if load_dict(dict) then TaskPlayAnim(ped, dict, set[math.random(#set)], 4.0, -4.0, -1, 48, 0.0, false, false, false) end
    end)
end

-- Writing the ticket: a clipboard in the left hand for a few seconds (menu.lua calls it on Fine / Ticket).
function OfficerClipboard(ms)
    local me = PlayerPedId()
    if clipboard or IsPedInAnyVehicle(me, false) then return end
    clipboard = true
    CreateThread(function()
        local model = GetHashKey('p_amb_clipboard_01')
        RequestModel(model)
        wait_until(1000, function() return HasModelLoaded(model) end)
        if not HasModelLoaded(model) or not load_dict('missfam4') then clipboard = nil return end
        local c = GetEntityCoords(me)
        local prop = CreateObject(model, c.x, c.y, c.z + 0.2, true, true, false)
        SetModelAsNoLongerNeeded(model)
        AttachEntityToEntity(prop, me, GetPedBoneIndex(me, 36029), 0.16, 0.08, 0.1, -130.0, -50.0, 0.0,
            true, true, false, true, 1, true)
        TaskPlayAnim(me, 'missfam4', 'base', 2.0, -2.0, -1, 49, 0.0, false, false, false)
        clipboard = prop
        Wait(ms or 7000)
        StopAnimTask(me, 'missfam4', 'base', 1.0)
        DeleteEntity(prop)
        clipboard = nil
    end)
end

local function speak_next()
    speaking = #lines > 0
    if not speaking then return end
    local l = table.remove(lines, 1)
    local ms = 1800 + #l.text * 55
    animate(l)
    -- (top centre, on the page: no length limit, and clear of the minimap and anything at the bottom)
    SendNUIMessage({ type = 'subtitle', who = l.who == 'officer' and L('You') or l.who, officer = l.who == 'officer', text = l.text, ms = ms })
    SetTimeout(l.who == 'officer' and 1300 or ms, speak_next)
end

RegisterNetEvent('c3r:stop:say', function(text, who, net)
    lines[#lines + 1] = { text = text, who = tostring(who), net = net }
    if not speaking then speak_next() end
end)

-- Their ID: the card on screen (nui) with their headshot; the registration and licence status as feed lines.
RegisterNetEvent('c3r:stop:idcard', function(p)
    if p.plate then -- whose car it is: often not the driver's (a relative's, or stolen)
        local own = p.owner and p.owner == (p.first .. ' ' .. p.last)
        Notify(L('~b~REGISTRATION~s~ %s~n~Registered owner: %s'):format(p.plate,
            own and L('the driver') or L('%s ~o~(not the driver)~s~'):format(p.owner or L('unknown'))))
    end
    local dl = ({ Valid = L('VALID'), None = L('NONE'), Suspended = L('SUSPENDED'), Revoked = L('REVOKED'), Expired = L('EXPIRED') })[p.dl or 'None']
    Notify(L('~b~LICENSE~s~ %s'):format((p.dl == 'Valid' and '~g~' or '~r~') .. (dl or tostring(p.dl):upper())))
    CreateThread(function()
        local o = Stop and p.net and Stop.occ[p.net]
        p.photo = headshot(o and o.ped)
        id_held = true
        SendNUIMessage({ type = 'idcard', card = p, key = KeyName('+c3r_idcard', 'BACKSPACE') })
    end)
end)

-- A roadside test's result (breathalyzer, drug swab): a prompt card that stays a while.
RegisterNetEvent('c3r:stop:result', function(r)
    SetTimeout(tonumber(r.delay) or 0, function() Prompt('result', r.bad and 'alert' or 'ok', r.title, r.text, 12000) end)
end)

-- ─── the tow ──────────────────────────────────────────────────────────────────
-- A flatbed comes up the road from behind, stops just ahead of the car, loads it (anyone still inside is put
-- out first) and drives off with it to impound, fading away once it's down the road.


function TowBusy() return next(towing) ~= nil end

local tow_job = nil -- the tow on its way: { off = true } once it's called off, { loaded = true } once it has the car
local tow_off_early = false -- called off before the truck was even on the road (its models loading)

-- A tow truck on its way that can still be called off.
function TowPending() return tow_job ~= nil and not tow_job.off and not tow_job.loaded end

-- Call the tow truck off (the G wheel, or "cancel the tow"): fine until the car is on the flatbed, too late after.
-- asked = it was asked for moments ago (the truck may not be out yet). -> true | false, reason
function TowCancel(asked)
    if not tow_job then
        if not asked then return false, 'not_en_route' end
        tow_off_early = true
        return true
    end
    if tow_job.loaded then return false, 'already_loaded' end
    tow_job.off = true
    return true
end

local function load_model(name)
    local m = GetHashKey(name)
    RequestModel(m)
    return wait_until(5000, function() return HasModelLoaded(m) end) and m or nil
end

local function fade_away(ents)
    for _, e in ipairs(ents) do if DoesEntityExist(e) then NetworkFadeOutEntity(e, false, true) end end
    Wait(1500)
    for _, e in ipairs(ents) do
        if DoesEntityExist(e) then
            DetachEntity(e, false, false)
            DeleteEntity(e)
        end
    end
end

-- Driving styles for the truck. Normal traffic driving, and, near the scene or once it's stuck, working its way
-- round: slowly, past stopped cars (a traffic hold's queue), into the other lane if it must, still stopping for
-- people. Without "stop for cars" it would sit behind the queue for good.
-- 2 stop for peds + 4 swerve round vehicles + 8 round empty ones + 16 round peds + 32 round objects
-- + 512 wrong way allowed + 262144 shortcut links + 524288 change lanes round obstructions
local TOW_NORMAL, TOW_AROUND = 786603, 787006

-- car: what's towed; s: the stop it belongs to (its people are put out first), or nil for a car on its own.
function TowCar(car, s)
    local function unpin() -- (its stop ended with the truck on the way: nothing else lets go of the car now)
        if s and Stop ~= s and DoesEntityExist(car) and NetworkHasControlOfEntity(car) then
            SetVehicleUndriveable(car, false)
            SetNetworkIdCanMigrate(s.veh_net, true)
        end
    end
    local function untow() -- (the server lets it be asked for again, or after a few tries removes the car)
        unpin()
        if DoesEntityExist(car) and NetworkGetEntityIsNetworked(car) then
            return TriggerServerEvent('c3r:tow:failed', NetworkGetNetworkIdFromEntity(car))
        end
        if s and Stop == s then s.towed = nil end -- (the stop lets go of the car normally again)
    end
    local tm, dm = load_model(Config.Tow.truck), load_model(Config.Tow.driver)
    if not DoesEntityExist(car) or not tm or not dm then
        pcall(function() exports.lwk_control:say(nil, L('Tow truck unavailable.')) end)
        return untow()
    end
    local c, fwd = GetEntityCoords(car), GetEntityForwardVector(car)
    local back = c - fwd * Config.Tow.distance
    local ok, node, h = GetClosestVehicleNodeWithHeading(back.x, back.y, back.z, 0, 3.0, 0) -- (0: no switched-off nodes)
    if not ok then node, h = back, GetEntityHeading(car) end
    local r = math.rad(h)
    if (-math.sin(r)) * (c.x - node.x) + math.cos(r) * (c.y - node.y) < 0 then h = (h + 180.0) % 360.0 end -- facing the car
    local truck = CreateVehicle(tm, node.x, node.y, node.z + 0.5, h, true, false)
    if truck == 0 then
        pcall(function() exports.lwk_control:say(nil, L('Tow truck unavailable.')) end)
        return untow()
    end
    local driver = CreatePedInsideVehicle(truck, 26, dm, -1, true, false)
    DressVehicle(truck, Config.Tow) -- (client/backup.lua: livery, paint, extras, the driver's outfit)
    DressPed(driver, Config.Tow)
    SetModelAsNoLongerNeeded(tm)
    SetModelAsNoLongerNeeded(dm)
    towing[truck], towing[driver] = true, true
    local job = { off = tow_off_early or nil }
    tow_job, tow_off_early = job, false
    if NetworkGetEntityIsNetworked(car) then TriggerServerEvent('c3r:tow:coming', NetworkGetNetworkIdFromEntity(car)) end
    for _, e in ipairs({ truck, driver }) do SetNetworkIdCanMigrate(NetworkGetNetworkIdFromEntity(e), false) end -- (stays ours to delete)
    TagBackup(truck)
    TagBackup(driver)
    if ReportBackup then ReportBackup() end -- (deleted by the server if the officer drops mid-tow)
    SetEntityAsMissionEntity(truck, true, true)
    SetEntityAsMissionEntity(driver, true, true)
    SetBlockingOfNonTemporaryEvents(driver, true)
    SetVehicleOnGroundProperly(truck)
    SetVehicleEngineOn(truck, true, true, false)
    local blip = AddBlipForEntity(truck)
    SetBlipSprite(blip, 68)
    SetBlipColour(blip, 47)

    local stop_at = c + fwd * 10.0
    local around, still, slow, stuck = false, nil, nil, false
    TaskVehicleDriveToCoord(driver, truck, stop_at.x, stop_at.y, stop_at.z, 12.0, 0, tm, TOW_NORMAL, 4.0, true)
    -- called off: the truck drives on by, and the car is the stop's again (not a failed tow: no strike against it)
    local function called_off()
        RemoveBlip(blip)
        if DoesEntityExist(truck) and DoesEntityExist(driver) then TaskVehicleDriveWander(driver, truck, 15.0, TOW_NORMAL) end
        unpin()
        if s and Stop == s then s.towed = nil end
        if DoesEntityExist(car) and NetworkGetEntityIsNetworked(car) then
            TriggerServerEvent('c3r:tow:cancelled', NetworkGetNetworkIdFromEntity(car))
        end
        if tow_job == job then tow_job = nil end
        wait_until(30000, function()
            return not DoesEntityExist(truck) or #(GetEntityCoords(truck) - GetEntityCoords(PlayerPedId())) > 120.0
        end)
        fade_away({ truck, driver })
        towing[truck], towing[driver] = nil, nil
        if ReportBackup then ReportBackup() end
    end
    local arrived = wait_until(Config.Tow.timeout_ms, function()
        if job.off or not DoesEntityExist(truck) then return true end
        local d = #(GetEntityCoords(truck) - stop_at)
        if d < 8.0 then return true end
        local speed = GetEntitySpeed(truck)
        still = speed < 0.5 and (still or GetGameTimer()) or nil
        slow = speed < 2.0 and (slow or GetGameTimer()) or nil -- (creeping in a queue)
        if not around and (d < 200.0 or (slow and GetGameTimer() - slow > 4000)) then -- close (the queue behind the stop), or boxed in: work round
            around = true
            TaskVehicleDriveToCoord(driver, truck, stop_at.x, stop_at.y, stop_at.z, 7.0, 0, tm, TOW_AROUND, 4.0, true)
        elseif around and still and GetGameTimer() - still > 5000 then -- still boxed in (behind the patrol car): skip the rest
            stuck = true
            return true
        end
        return false
    end)
    if job.off then return called_off() end
    if not DoesEntityExist(truck) or not DoesEntityExist(car) then
        fade_away({ truck, driver })
        towing[truck], towing[driver] = nil, nil
        if tow_job == job then tow_job = nil end
        return untow()
    end
    if not arrived or stuck then -- stuck in traffic somewhere: it turns up anyway
        SetEntityCoords(truck, stop_at.x, stop_at.y, stop_at.z, false, false, false, false)
        SetEntityHeading(truck, GetEntityHeading(car))
        SetVehicleOnGroundProperly(truck)
    end
    TaskVehicleTempAction(driver, truck, 27, 1000)
    Wait(1000)
    StartVehicleHorn(truck, 1800, GetHashKey('HELDDOWN'), false) -- one long honk: here for it
    Wait(1800)
    if job.off then return called_off() end

    job.loaded = true -- (from here it's too late to call off)
    local loaded = control(car) -- (another player's game may own it: then the truck leaves empty, and says so)
    if loaded then
        for _, o in pairs(s and s.occ or {}) do
            if DoesEntityExist(o.ped) and IsPedInVehicle(o.ped, car, false) and not Custody[o.net] and control(o.ped) then
                o.out = true
                TaskLeaveVehicle(o.ped, car, 16)
            end
        end
        if not s then -- a car on its own: whoever's in it gets out first
            for seat = -1, GetVehicleMaxNumberOfPassengers(car) - 1 do
                local p = GetPedInVehicleSeat(car, seat)
                if p ~= 0 and not IsPedAPlayer(p) then TaskLeaveVehicle(p, car, 16) end
            end
        end
        SetEntityAsMissionEntity(car, true, true)
        TagBackup(car)
        if ReportBackup then ReportBackup() end
        Wait(1000)
        AttachEntityToEntity(car, truck, GetEntityBoneIndexByName(truck, 'bodyshell'), 0.0, -2.35, 1.15, 0.0, 0.0, 0.0,
            true, true, false, true, 0, true)
    end
    if loaded then
        Prompt('tow', 'ok', L('Vehicle loaded'), L('The tow truck is taking it to the impound lot.'), 5000)
        if NetworkGetEntityIsNetworked(car) then
            TriggerServerEvent('c3r:tow:loaded', NetworkGetNetworkIdFromEntity(car)) -- (a wanted car: it's been found; a call's car: gone)
        end
    else
        pcall(function() exports.lwk_control:say(nil, L('Tow truck unable to load the vehicle.')) end)
        untow()
    end
    Wait(2000)
    RemoveBlip(blip)
    TaskVehicleDriveWander(driver, truck, 8.0, TOW_AROUND) -- out past whatever's held up behind the scene first
    SetTimeout(15000, function()
        if DoesEntityExist(truck) and DoesEntityExist(driver) and NetworkHasControlOfEntity(driver) then
            TaskVehicleDriveWander(driver, truck, 15.0, TOW_NORMAL)
        end
    end)
    wait_until(45000, function()
        return not DoesEntityExist(truck) or #(GetEntityCoords(truck) - GetEntityCoords(PlayerPedId())) > 120.0
    end)
    fade_away(loaded and { car, truck, driver } or { truck, driver })
    towing[truck], towing[driver] = nil, nil
    if tow_job == job then tow_job = nil end
    if ReportBackup then ReportBackup() end
end

RegisterNetEvent('c3r:stop:tow', function()
    local s = Stop
    if not s or s.towed then return end
    s.towed = true
    Prompt('tow', 'info', L('Tow requested'), L('A tow truck is on its way.'), 6000)
    CreateThread(function() TowCar(s.veh, s) end)
end)

-- Something the officer told someone comes with a call for a unit (a taxi): through dispatch, as ever.
RegisterNetEvent('c3r:stop:call', function(kind) CallBackup(kind) end)

-- A failed tow of the stop's car: it can be towed again.
RegisterNetEvent('c3r:tow:retry', function(net)
    local s = Stop
    if s and s.towed and DoesEntityExist(s.veh) and NetworkGetNetworkIdFromEntity(s.veh) == net then s.towed = nil end
end)

-- ─── force delete ─────────────────────────────────────────────────────────────
-- /fdp, /fdv: when something's stuck. On duty, nearest within 8 m, or what your gun's on; never a player or their car,
-- nor an officer's AI partner (client/partner.lua) or the car they're sat in.

local function nearest_in(pool, keep)
    local at, best, best_d = GetEntityCoords(PlayerPedId()), nil, 8.0
    for _, e in ipairs(GetGamePool(pool)) do
        local d = #(GetEntityCoords(e) - at)
        if d < best_d and keep(e) then best, best_d = e, d end
    end
    return best
end

-- Gone, and off any stop: the server's job when it's networked (it can reach what this game doesn't own). The server
-- hears the delete first, while it still knows the car or person as the stop's (it only removes what's c3r's).
local function force_delete(ent)
    if not LocalPlayer.state.c3rDuty or not DoesEntityExist(ent) then return end
    local mine = false
    if Stop then
        mine = ent == Stop.veh
        for _, o in pairs(Stop.occ) do mine = mine or o.ped == ent end
    end
    local networked = NetworkGetEntityIsNetworked(ent)
    if networked then TriggerServerEvent('c3r:force', NetworkGetNetworkIdFromEntity(ent)) end
    if mine then TriggerServerEvent('c3r:stop:act', 'cancel') end
    if networked then return end
    SetEntityAsMissionEntity(ent, true, true)
    DeleteEntity(ent)
end

RegisterCommand('fdp', function()
    local me = PlayerPedId()
    local function keep(p) return p ~= me and not IsPedAPlayer(p) and not IsPartner(p) end -- (an officer's partner stays)
    local aimed = AimedPed()
    if aimed and IsPartner(aimed) then return Prompt('stop', 'info', L('Partner'), L("An officer's partner can't be removed: dismiss them."), 3000) end
    local ped = aimed or nearest_in('CPed', keep)
    if not ped then return Prompt('stop', 'info', L('Nobody close'), L('Nobody within 8 m to remove.'), 3000) end
    force_delete(ped)
end, false)

RegisterCommand('fdv', function()
    local veh = nearest_in('CVehicle', function(v)
        for seat = -1, GetVehicleMaxNumberOfPassengers(v) - 1 do
            local p = GetPedInVehicleSeat(v, seat)
            if p ~= 0 and (IsPedAPlayer(p) or IsPartner(p)) then return false end -- (a player's, or a partner's ride)
        end
        return true
    end)
    if not veh then return Prompt('stop', 'info', L('No vehicle close'), L('No empty or AI vehicle within 8 m.'), 3000) end
    for seat = -1, GetVehicleMaxNumberOfPassengers(veh) - 1 do
        local p = GetPedInVehicleSeat(veh, seat)
        if p ~= 0 then force_delete(p) end
    end
    force_delete(veh)
end, false)
