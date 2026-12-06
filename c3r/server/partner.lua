--[[
    c3r — server: each officer's AI partner (client/partner.lua). Who has one and which ped it is (server/stops.lua checks
    a partner's distance when it does an officer's job), the wait for a new one after one is killed, the MDT lines, and
    the partner going when its officer does (off duty, dropped, c3r stopped). Only a ped asked for and answered, that
    the officer's game owns and that isn't a player or someone on their stop or call, can be their partner.
]]

local Partners = {} -- [src] = the partner's net id
local Asked = {}    -- [src] = os.time() a request was answered yes (the spawn must follow)
local NextOne = {}  -- [player's licence] = os.time() a new partner may be had (one was killed): kept across a rejoin

local function cfg() return Config.Partner or {} end
local function who(src)
    local id = GetPlayerIdentifierByType and GetPlayerIdentifierByType(src, 'license')
    return id or ('src:' .. tostring(src))
end

-- The officer's partner ped, or nil.
function PartnerPed(src)
    local net = Partners[tonumber(src)]
    local ent = net and NetworkGetEntityFromNetworkId(net) or 0
    if ent ~= 0 and DoesEntityExist(ent) then return ent end
    return nil
end

-- Down (a casualty now) or not: c3r_down for client/medical.lua, c3rBackup off so medics can find them.
local function mark(ent, down)
    Entity(ent).state:set('c3r_down', down, true)
    Entity(ent).state:set('c3rBackup', not down, true)
end

local function drop(src, later)
    local ent = PartnerPed(src)
    Partners[src] = nil
    if not ent then return end
    if later then -- (dismissed: they walk off first)
        return SetTimeout(9000, function() if DoesEntityExist(ent) then DeleteEntity(ent) end end)
    end
    DeleteEntity(ent)
end

-- G ▸ Partner ▸ Request: on duty as police, and not straight after one was killed.
RegisterNetEvent('c3r:partner:request', function()
    local src = source
    if cfg().enabled == false then return TriggerClientEvent('c3r:partner:answer', src, false, 'off') end
    if not IsOnDuty(src) or ServiceOf(src) ~= 'police' then return end
    local wait = (NextOne[who(src)] or 0) - os.time()
    if wait > 0 then return TriggerClientEvent('c3r:partner:answer', src, false, 'wait', wait) end
    drop(src) -- (one at a time)
    Asked[src] = os.time()
    TriggerClientEvent('c3r:partner:answer', src, true)
end)

local function is_player_ped(ent)
    for _, id in ipairs(GetPlayers()) do if GetPlayerPed(id) == ent then return true end end
    return false
end

-- Their game made the ped: it's theirs (asked for in the last half minute, a ped that game owns, nobody else's role).
-- The entity can take a moment to reach the server: looked for again for a few seconds.
RegisterNetEvent('c3r:partner:spawned', function(net)
    local src = source
    if math.type(net) ~= 'integer' or not IsOnDuty(src) or not Asked[src] or os.time() - Asked[src] > 30 then return end
    Asked[src] = nil
    CreateThread(function()
        local ent, tries = 0, 0
        while tries < 10 do
            ent = NetworkGetEntityFromNetworkId(net)
            if ent and ent ~= 0 and DoesEntityExist(ent) then break end
            tries = tries + 1
            Wait(500)
        end
        if not ent or ent == 0 or not DoesEntityExist(ent) or NetworkGetEntityOwner(ent) ~= src then return end
        if GetEntityType(ent) ~= 1 or is_player_ped(ent) or Callouts.person(net) or IsStopPerson(src, net) then return end
        Partners[src] = net
        Entity(ent).state:set('c3rBackup', true, true) -- (every game sees it: never pulled over or talked to)
        Entity(ent).state:set('c3rPartner', true, true) -- (nor force deleted: client/stop.lua's /fdp)
    end)
end)

RegisterNetEvent('c3r:partner:down', function()
    local src = source
    local ent = PartnerPed(src)
    if not ent then return end
    mark(ent, true)
    NoteFor(src, 'Officer down: partner injured')
end)

-- Treated and back on their feet.
RegisterNetEvent('c3r:partner:up', function()
    local ent = PartnerPed(source)
    if ent then mark(ent, false) end
end)

-- why = 'dead' (killed: a wait for the next one, and the body stays for the coroner), 'dismissed' (they walk off, then
-- go), else gone (taken to hospital, off duty, deleted).
RegisterNetEvent('c3r:partner:gone', function(why)
    local src = source
    if not Partners[src] then return end
    if why == 'dead' then
        NextOne[who(src)] = os.time() + (tonumber(cfg().cooldown) or 300)
        NoteFor(src, 'Officer down: partner killed in the line of duty')
        local ent = PartnerPed(src)
        if ent then
            Entity(ent).state:set('c3rBackup', false, true)
            Entity(ent).state:set('c3rPartner', false, true) -- (a body now: the coroner's, or /fdp's)
        end
        Partners[src] = nil
        return
    end
    drop(src, why == 'dismissed')
end)

-- Anyone's partner, or the car one is sat in: /fdp and /fdv leave it be (server/stops.lua c3r:force).
function IsPartnerEnt(ent)
    for src in pairs(Partners) do
        local p = PartnerPed(src)
        if p and (p == ent or GetVehiclePedIsIn(p, false) == ent) then return true end
    end
    return false
end

-- Down: the server won't let them do an officer's job (server/stops.lua).
function PartnerDown(src)
    local ent = PartnerPed(src)
    return ent ~= nil and Entity(ent).state.c3r_down == true
end

AddEventHandler('c3r:duty', function(src, on) if not on then drop(src) end end)
AddEventHandler('playerDropped', function() drop(source) Asked[source] = nil end)
AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    for src in pairs(Partners) do drop(src) end
end)
