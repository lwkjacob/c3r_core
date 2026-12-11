--[[
    c3r — client: the G wheel. It opens on slices: Backup ▸ (any unit, or in a chase only air support), Partner ▸
    (the officer's AI partner, client/partner.lua), the
    add-ons' (lwk_scene's Scene ▸, lwk_k9's K9 ▸), and what's at hand: Vehicle ▸ on foot at any car (search it, call
    a tow, run its plate, everyone out or back in), Felony stop ▸ from cover. A medic's: Medical ▸ at their vehicle,
    and Backup ▸. Sat in a car (the officer's own), or with no car at hand, it's titled Dispatch. A car that isn't stopped becomes a quiet stop first
    (stop.lua's RequestVehicle). On a traffic stop it's only for the car pulled over. Point at an option and
    click it; the key again closes it. The stopped car's felony stop is run from cover: from Config.PaRange, and from
    the officer's own (stopped) patrol car.
]]

local open = false
local target = nil -- { veh, stop = true when it's the stop's own car, far = from cover: felony orders only,
                   --   backup = the dispatch wheel (veh: the officer's car, or nil on foot) } while up
local REACH = 4.5 -- m from the car

-- The car the officer is standing at: the stop's own, else (unless on a traffic stop) the nearest one that's
-- standing still and isn't a player's.
local function target_car()
    local me = PlayerPedId()
    local own = GetVehiclePedIsIn(me, false)
    local s, pos = Stop, GetEntityCoords(me)
    if s and s.veh ~= 0 and DoesEntityExist(s.veh) and s.stopped and not s.empty then
        local d = #(GetEntityCoords(s.veh) - pos)
        if own == 0 and d < REACH then return { veh = s.veh, stop = true } end
        -- from cover (on foot, or sat in the patrol car once it's stopped): the felony stop only
        if d < Config.PaRange and not s.foot and not Casual(s) and (own == 0 or GetEntitySpeed(own) < 1.0) then
            return { veh = s.veh, stop = true, far = true }
        end
    end
    if own ~= 0 then return { veh = own, backup = true } end
    if s and not Casual(s) then return { backup = true } end
    local mine, best, best_d = GetVehiclePedIsIn(me, true), nil, REACH
    for _, veh in ipairs(GetGamePool('CVehicle')) do
        local driver = GetPedInVehicleSeat(veh, -1)
        local d = #(GetEntityCoords(veh) - pos)
        if d < best_d and veh ~= mine and GetEntitySpeed(veh) < 1.0 and not (driver ~= 0 and IsPedAPlayer(driver))
            and not IsBackup(veh) then
            best, best_d = veh, d
        end
    end
    return best and { veh = best } or { backup = true }
end

-- A felony stop's wheel: start one (nobody out yet), or each person's next order, and hands up for all.
local function felony_items(s)
    if not s.felony then
        local anyone_out = false
        for _, o in pairs(s.occ) do anyone_out = anyone_out or (o.out and not o.cuffed) end
        return { { action = 'felony', label = L('Felony stop'), icon = 'siren', off = anyone_out and L('Someone is out') or nil } }
    end
    local list = {}
    for _, st in ipairs(FelonySteps(s)) do
        list[#list + 1] = { action = st.action, arg = st.o.net, label = st.label,
                            icon = st.action == 'fel_out' and 'out' or st.action == 'fel_back' and 'walk' or 'handsup' }
    end
    list[#list + 1] = { action = 'pa_hands_up', label = L('Everyone: hands up'), icon = 'handsup' }
    return list
end

-- Units dispatch can send (client/backup.lua), as wheel options.
local SERVICES = {
    { 'police', L('Prisoner transport'), 'cuffs' }, { 'ambulance', L('Ambulance'), 'medic' },
    { 'tow', L('Tow truck'), 'tow' }, { 'fire', L('Fire department'), 'flame' }, { 'coroner', L('Coroner'), 'file' },
    { 'mechanic', L('Mechanic'), 'wrench' }, { 'roadservice', L('Road service'), 'wrench' },
    { 'animalrescue', L('Animal control'), 'paw' }, { 'taxi', L('Taxi'), 'car' }, { 'dot', L('DOT crew'), 'wrench' },
}
-- A medic's: police (a free player officer: there's no AI patrol unit), and the services a scene might need.
local MEDIC_SERVICES = {
    { 'police', L('Police assistance'), 'siren' }, { 'fire', L('Fire department'), 'flame' }, { 'coroner', L('Coroner'), 'file' },
    { 'mechanic', L('Mechanic'), 'wrench' }, { 'dot', L('DOT crew'), 'wrench' },
}
local function services() return OnPatrol() and SERVICES or MEDIC_SERVICES end
-- In a chase, only the helicopter (the AI pursuit cars weren't up to it).
local CHASE = { { 'air', L('Air support'), 'heli' }, { 'cancel_pursuit', L('Cancel backup'), 'radio' } }
-- A unit already on its way is called off from the same place ("Cancel ..."), the tow truck too (until it has the car).
local function backup_items(list, skip)
    local out = {}
    for _, b in ipairs(list) do
        if b[1] ~= skip then
            local on = BackupActive(b[1])
            out[#out + 1] = on and { action = 'backup', arg = 'cancel:' .. b[1], label = L('Cancel %s'):format(b[2]:lower()), icon = b[3] }
                or { action = 'backup', arg = b[1], label = b[2], icon = b[3] }
        end
    end
    return out
end

local BACKUP = { label = L('Backup'), icon = 'radio', to = 'backup' }

-- Add-ons' slices of the wheel (lwk_scene's Scene ▸, lwk_k9's K9 ▸): { label, icon, desc, off (why it's greyed),
-- order (lower first, default 50), root = level id, levels = { [id] = { title, items } } }.
-- An add-on keeps its slice fresh; its options come back to it as the client event c3r:radial (slice id, action, arg).
local Slices = {}
local function slice_items(id, list)
    local out = {}
    for i, it in ipairs(list or {}) do
        local c = {}
        for k, v in pairs(it) do c[k] = v end
        if type(c.action) == 'string' then c.action = 'addon:' .. id .. ':' .. c.action end
        if type(c.to) == 'string' then c.to = 'addon:' .. id .. ':' .. c.to end
        out[i] = c
    end
    return out
end
local function slice_levels(into)
    for id, sl in pairs(Slices) do
        for lv, l in pairs(sl.levels or {}) do
            into['addon:' .. id .. ':' .. lv] = { title = l.title, items = slice_items(id, l.items) }
        end
    end
    return into
end
local function slice_roots(list)
    local ids = {}
    for id, sl in pairs(Slices) do if sl.root then ids[#ids + 1] = id end end
    local function ord(id) return tonumber(Slices[id].order) or 50 end
    table.sort(ids, function(a, b) if ord(a) ~= ord(b) then return ord(a) < ord(b) end return a < b end)
    for _, id in ipairs(ids) do
        local sl = Slices[id]
        list[#list + 1] = { label = sl.label, icon = sl.icon, desc = sl.desc, off = type(sl.off) == 'string' and sl.off or nil,
                            to = 'addon:' .. id .. ':' .. sl.root }
    end
    return list
end
exports('setRadialSlice', function(id, sl)
    if type(id) ~= 'string' then return end
    Slices[id] = type(sl) == 'table' and sl or nil
end)

-- The car's own things (Vehicle ▸). On a felony stop there's no "everyone out / in": that's the felony orders.
local function car_items(t, s)
    local towed = t.stop and s.towed
    local list = {
        { action = 'search_car', label = L('Search vehicle'), icon = 'search' },
        { action = 'tow', label = L('Request tow'), icon = 'tow', off = towed and L('On its way') or nil },
        { action = 'run_plate', label = L('Run plate'), icon = 'plate' },
    }
    if t.stop and s.felony then return list end
    local inside, outside = {}, {}
    if t.stop then
        inside, outside = VehicleFree(s)
    else
        for seat = -1, GetVehicleMaxNumberOfPassengers(t.veh) - 1 do
            local p = GetPedInVehicleSeat(t.veh, seat)
            if p ~= 0 and not IsPedAPlayer(p) then inside[#inside + 1] = p end
        end
    end
    list[#list + 1] = { action = 'all_out', label = L('Everyone out'), icon = 'out', off = #inside == 0 and L('Nobody inside') or nil }
    list[#list + 1] = { action = 'all_in', label = L('Everyone back in'), icon = 'in',
                        off = towed and L('Being towed') or #outside == 0 and L('Nobody out') or nil }
    return list
end

-- The wheel's first ring and its levels. -> items, levels. The first half go on the left of the wheel, the rest on the right.
local function build(t)
    local s, lv, list = Stop, {}, {}
    local ems = not OnPatrol() and EmsWheel and EmsWheel() -- (a medic at their vehicle: client/ems.lua)
    if ems then
        list[1] = { label = L('Medical'), icon = 'medic', to = 'medical' }
        lv.medical = { title = L('Medical'), items = ems }
    end
    local car = OnPatrol() and t.veh and not t.backup and not t.far
    if OnPatrol() and t.stop and (t.far or (not s.foot and not s.empty)) then -- a stop's car: its felony stop
        local fel = felony_items(s)
        if s.felony or t.far then
            list[#list + 1] = { label = L('Felony stop'), icon = 'siren', to = 'felony' }
            lv.felony = { title = L('Felony stop'), items = fel }
        else -- (not begun, at the car: its one option goes with the car's)
            car = { fel[1] }
        end
    end
    if car then
        local items = type(car) == 'table' and car or {}
        for _, it in ipairs(car_items(t, s)) do items[#items + 1] = it end
        list[#list + 1] = { label = L('Vehicle'), icon = 'car', to = 'vehicle' }
        lv.vehicle = { title = L('Vehicle'), items = items }
    end
    -- Backup ▸: every unit (but the tow, when Vehicle ▸ has it); in a chase, only the helicopter.
    local chase = ChaseOn() and OnPatrol()
    list[#list + 1] = BACKUP
    lv.backup = { title = L('Backup'), items = chase and backup_items(CHASE) or backup_items(services(), car and 'tow' or nil) }
    if OnPatrol() and PartnerWheel then -- (the officer's AI partner: client/partner.lua)
        local items, more = PartnerWheel()
        list[#list + 1] = { label = L('Partner'), icon = 'people', to = 'partner' }
        lv.partner = { title = L('Partner'), items = items }
        for k, v in pairs(more) do lv[k] = v end
    end
    if OnPatrol() then slice_roots(list) end -- (an officer's add-ons: Scene ▸, K9 ▸)
    return list, slice_levels(lv)
end

-- Sat in a car the wheel stays up until clicked (G or Esc closes it) and the car still drives under it: only what
-- the mouse, Esc and the wheel's own keys do in game is held (look, aim, shoot, the pause menu, Q's radio wheel).
local HELD = { 1, 2, 24, 25, 68, 69, 70, 85, 91, 92, 106, 114, 199, 200, 257, 263, 330, 331 }
local closed_at = 0

local function close()
    if not open then return end
    open, target = false, nil
    closed_at = GetGameTimer()
    SetNuiFocus(false, false)
    SetNuiFocusKeepInput(false)
    SendNUIMessage({ type = 'radial', open = false })
    NoPause()
end

-- Another resource's screen that needs the keyboard (lwk_mdt): our wheel goes, and with it our vote to keep game input.
AddEventHandler('lwk:nuiOwner', function(res, on)
    if not on or res == GetCurrentResourceName() then return end
    close()
    SetNuiFocusKeepInput(false)
end)

RegisterCommand('+c3r_radial', function()
    if open then -- (sat in a car the game still sees G: it closes the wheel)
        if IsPedInAnyVehicle(PlayerPedId(), false) then close() end
        return
    end
    if IsNuiFocused() or not LocalPlayer.state.c3rDuty then return end
    if LocalPlayer.state.stopstick then return end -- (carrying a Stop Stick or on its cord: G throws / yanks it, lwk_stopstick)
    if GetGameTimer() - closed_at < 300 then return end -- (G closed it in a car: the game saw that press too)
    local t = target_car()
    local driving = IsPedInAnyVehicle(PlayerPedId(), false)
    open, target = true, t
    SetNuiFocus(true, true)
    if driving then
        SetNuiFocusKeepInput(true)
        CreateThread(function()
            while open do
                for _, c in ipairs(HELD) do DisableControlAction(0, c, true) end
                Wait(0)
            end
        end)
    end
    local plate = (t.veh and GetVehicleNumberPlateText(t.veh) or ''):match('^%s*(.-)%s*$') -- which car this is, in the middle of the wheel
    local list, lv = build(t)
    SendNUIMessage({ type = 'radial', open = true, kind = 'vehicle', hold = false, items = list, key = KeyName('+c3r_radial', 'G'),
                     title = t.backup and L('Dispatch') or plate ~= '' and plate or nil, levels = lv })
end, false)
RegisterCommand('-c3r_radial', function() end, false)
RegisterKeyMapping('+c3r_radial', L('Vehicle radial menu (c3r)'), 'keyboard', Config.RadialKey)

-- The PA by hand (client/pa.lua): orders for whoever the officer has their gun on, clicked like the E wheel.
function OpenPaWheel(ped, list)
    if open or IsNuiFocused() then return end
    open, target = true, { pa = ped }
    SetNuiFocus(true, true)
    SendNUIMessage({ type = 'radial', open = true, kind = 'vehicle', hold = false, items = list, key = KeyName('+c3r_interact', 'E'),
                     title = 'PA' })
    return true
end

-- An add-on's own key: its slice on c3r's wheel, on or off duty (lwk_k9's pet wheel). -> true when it opened
exports('openRadial', function(id, key)
    local sl = Slices[id]
    if open or IsNuiFocused() or not sl or not sl.root or not (sl.levels or {})[sl.root] then return false end
    open, target = true, { addon = id }
    SetNuiFocus(true, true)
    local root = sl.levels[sl.root]
    SendNUIMessage({ type = 'radial', open = true, kind = 'vehicle', hold = false, items = slice_items(id, root.items),
                     key = type(key) == 'string' and key or nil, title = root.title, levels = slice_levels({}) })
    return true
end)

RegisterNUICallback('radial', function(d, cb)
    cb({})
    local t = target
    close()
    if not t or type(d.action) ~= 'string' then return end
    local id, act = d.action:match('^addon:([^:]+):(.+)$')
    if id then return TriggerEvent('c3r:radial', id, act, d.arg) end
    if d.action == 'pa' then return PaAt(t.pa, d.arg) end
    if d.action == 'backup' then return CallBackup(d.arg) end
    if d.action == 'ems' then return EmsWheelAction(d.arg) end
    if d.action:sub(1, 8) == 'partner:' then return PartnerOrder(d.action:sub(9), tonumber(d.arg)) end
    if not t.veh or not DoesEntityExist(t.veh) then return end
    if d.action == 'run_plate' then return TriggerServerEvent('c3r:runPlate', GetVehicleNumberPlateText(t.veh)) end
    if d.action == 'felony' then return PaCommand('felony') end
    if d.action == 'pa_hands_up' then return PaCommand('hands_up') end
    if d.action:sub(1, 4) == 'fel_' then -- one person's felony order, shouted
        return TriggerServerEvent('c3r:stop:act', d.action, nil, tonumber(d.arg), true)
    end
    if t.stop then return VehicleAction(Stop, d.action) end
    -- another car: any chat on now is done with, and this car becomes the stop
    CreateThread(function()
        if Stop then
            TriggerServerEvent('c3r:stop:act', 'cancel')
            local deadline = GetGameTimer() + 2000
            while Stop and GetGameTimer() < deadline do Wait(50) end
            if Stop then return end
        end
        RequestVehicle(t.veh, d.action)
    end)
end)

-- walked off, or the car went: the wheel goes too
CreateThread(function()
    while true do
        local t = target
        if open and (not t or (t.veh and (not DoesEntityExist(t.veh) -- (the on-foot dispatch wheel has no car to walk off from)
            or (not t.far and (GetVehiclePedIsIn(PlayerPedId(), false) ~= 0) ~= (t.backup == true)) -- (got in / out; IsPedInAnyVehicle gives 1, not true)
            or #(GetEntityCoords(PlayerPedId()) - GetEntityCoords(t.veh)) > (t.far and Config.PaRange + 5.0 or REACH + 1.0)))) then
            close()
        end
        Wait(open and 250 or 1000)
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() then close() end
end)
