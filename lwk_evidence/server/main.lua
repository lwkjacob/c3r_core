--[[
    lwk_evidence — server: every piece of evidence out there, and who it really ties to. Officers' games report what
    they saw happen (a gun fired, someone hit, the car they're chasing crashing); this side checks it, ties it to whoever
    really did it (c3r's records), and sends every game where it lies. Picked up, carried, bagged at an emergency
    vehicle: an exhibit on the officer's MDT report, and the lab's result on it later. BY LWK DEVELOPMENT
]]

local function log(...) if Config.Debug then print('[lwk_evidence]', ...) end end

local Items = {}    -- [id] = item (shared/evidence.lua), the whole truth: games get public() only
local Holding = {}  -- [src] = id of what they carry
local Fired = {}    -- [key] = os.time() they last fired: 'n<net>' someone c3r made, 'p<src>' a player
local Recent = {}   -- { { key, pos, at (ms) } }: one item per burst of shots, per person hit
local Pursuit = {}  -- [src] = { vehicle (c3r's record), toss_at, tossed }
local Busy = {}     -- [src] = { stop = true, call = true }: evidence only drops while an officer is on one
local Pending = {}  -- [src] = { token, found, at }: waiting for the officer's game to say where it landed
local Lab = {}      -- { { at, inc, tag, text, src } }
-- ponytail: the lab's queue is in memory, so a restart before a result is due loses it (the exhibit stays "Pending");
-- keep it in lwk_mdt's SQL if that matters.
local Empty = {}    -- [id] = seconds with no officer near it
local last = 0

local function police(src)
    local ok, on = pcall(function() return exports.c3r:isOnDuty(src) end)
    return ok and on == true and Player(src).state.c3rService == 'police'
end
local function busy(src) return Pursuit[src] ~= nil or (Busy[src] ~= nil and next(Busy[src]) ~= nil) end
local function at(src) local ped = GetPlayerPed(src) return ped ~= 0 and GetEntityCoords(ped) or nil end
local function callsign(src) return Player(src).state.lwkMdtCallsign or GetPlayerName(src) or ('Unit ' .. src) end
local function card(src, title, text) TriggerClientEvent('lwk_evidence:card', src, title, text) end

local function num(v) return type(v) == 'number' and v == v and math.abs(v) < 100000 and v or nil end
local function point(t)
    if type(t) ~= 'table' then return nil end
    local x, y, z = num(t.x), num(t.y), num(t.z)
    return x and y and z and { x = x, y = y, z = z } or nil
end
local function street(s) return type(s) == 'string' and s ~= '' and s:sub(1, 60) or nil end
local function near(src, pos, m) local me = at(src) return me and Evidence.dist(me, pos) <= m end

-- What every game is told: where it lies and what it looks like, never who it ties to.
local function public(it)
    return it and { id = it.id, kind = it.kind, pos = not it.holder and it.pos or nil, h = it.h, label = it.label, holder = it.holder }
end
local function set(id, it)
    Items[id] = it
    if not it then Empty[id] = nil end
    TriggerClientEvent('lwk_evidence:set', -1, id, public(it))
end

local function add(kind, pos, ties, label, st, extra)
    local n, oldest = 0, nil
    for _, it in pairs(Items) do
        if not it.holder then
            n = n + 1
            if not oldest or it.t < oldest.t then oldest = it end
        end
    end
    if n >= Config.Cap and oldest then set(oldest.id, nil) end
    last = last + 1
    local it = { id = last, kind = kind, pos = pos, h = math.random() * 360.0, ties = ties or {}, t = os.time(),
                 label = label or (Config.Kinds[kind] and Config.Kinds[kind].label) or kind, street = st }
    for k, v in pairs(extra or {}) do it[k] = v end
    log(('#%d %s at %.1f %.1f, ties %s'):format(it.id, kind, pos.x, pos.y, it.ties.who or it.ties.officer or it.ties.vehicle or 'nobody'))
    set(it.id, it)
    return it
end

-- Seen already: the same key within m metres in the last ms milliseconds (two officers' games saw the same shots).
local function seen(key, pos, ms, m)
    local now = GetGameTimer()
    for i = #Recent, 1, -1 do
        local r = Recent[i]
        if now - r.at > 60000 then table.remove(Recent, i)
        elseif r.key == key and now - r.at < ms and Evidence.dist(r.pos, pos) < m then return true end
    end
    Recent[#Recent + 1] = { key = key, pos = pos, at = now }
    return false
end

-- a modded game spamming events: at most 20 a second each
local budget = {}
local function spam(src)
    local now, b = GetGameTimer(), budget[src]
    if not b or now - b.t >= 1000 then budget[src] = { t = now, n = 1 } return false end
    b.n = b.n + 1
    return b.n > 20
end

-- Who a ped is, from a game's report: a player (server id) or someone c3r made (net id), within m of pos.
-- -> key, ties, person | nil
local function who(pid, net, pos, m)
    pid, net = tonumber(pid), tonumber(net)
    if pid then
        local ped = GetPlayerPed(pid)
        if ped == 0 or Evidence.dist(GetEntityCoords(ped), pos) > m then return nil end
        return 'p' .. pid, police(pid) and { officer = callsign(pid) } or {}
    elseif net then
        local ent = NetworkGetEntityFromNetworkId(net)
        if ent == 0 or not DoesEntityExist(ent) or Evidence.dist(GetEntityCoords(ent), pos) > m then return nil end
        local ok, person = pcall(function() return exports.c3r:getPedSubject(net) end)
        local name = ok and Evidence.name(person)
        return 'n' .. net, name and { who = name } or {} -- (nobody c3r made: no record on file)
    end
end

-- ─── what officers' games saw ────────────────────────────────────────────────
RegisterNetEvent('lwk_evidence:shot', function(pos, pid, net, st, shotgun)
    local src = source
    pos = point(pos)
    if spam(src) or not pos or not police(src) or not busy(src) or not near(src, pos, 120.0) then return end
    local key, ties = who(pid, net, pos, 15.0)
    if not key then return end
    Fired[key] = os.time()
    if seen(key, pos, 8000, 6.0) then return end
    add(shotgun == true and 'shell' or 'casing', pos, ties, nil, street(st))
end)

RegisterNetEvent('lwk_evidence:hit', function(pos, pid, net, st)
    local src = source
    pos = point(pos)
    if spam(src) or not pos or not police(src) or not busy(src) or not near(src, pos, 120.0) then return end
    local key, ties = who(pid, net, pos, 6.0)
    if not key or seen('b' .. key, pos, 15000, 4.0) then return end
    add('blood', pos, ties, nil, street(st))
end)

local function car_desc(v)
    if type(v) ~= 'table' then return nil end
    local name = table.concat({ v.color and tostring(v.color):lower() or nil, v.make, v.model }, ' ')
    if name == '' then return nil end
    return name .. (v.plate and (', plate ' .. v.plate) or '')
end

RegisterNetEvent('lwk_evidence:crash', function(veh_net, pos, st)
    local src = source
    pos = point(pos)
    local p = Pursuit[src]
    if spam(src) or not pos or not p or not police(src) or not near(src, pos, 200.0) then return end
    local ent = NetworkGetEntityFromNetworkId(tonumber(veh_net) or -1)
    if ent == 0 or not DoesEntityExist(ent) or Evidence.dist(GetEntityCoords(ent), pos) > 30.0 then return end
    if seen('c' .. src, pos, 10000, 15.0) then return end
    local desc = car_desc(p.vehicle)
    add('debris', pos, desc and { vehicle = desc } or {}, nil, street(st))
end)

RegisterNetEvent('lwk_evidence:tossAt', function(token, pos, st)
    local src = source
    local pend = Pending[src]
    Pending[src] = nil
    pos = point(pos)
    if not pend or pend.token ~= token or not pos or not police(src) or not near(src, pos, 250.0) then return end
    local f = pend.found
    local kind = Evidence.kind_of(f.name, Config.Toss) or 'drugs'
    local name = Evidence.name(f.person)
    add(kind, pos, name and { who = name } or {}, f.name, street(st))
end)

-- ─── pick up, carry, bag ─────────────────────────────────────────────────────
local function hold(src, id)
    Holding[src] = id
    TriggerClientEvent('lwk_evidence:held', src, id, id and Items[id] and Items[id].kind or nil)
end

RegisterNetEvent('lwk_evidence:pickup', function(id)
    local src = source
    local it = Items[tonumber(id) or -1]
    if spam(src) or not it or it.holder or Holding[src] or not police(src) or not it.pos or not near(src, it.pos, Config.Reach + 2.0) then return end
    it.holder = src
    set(it.id, it)
    hold(src, it.id)
    log(('%d picked up #%d'):format(src, it.id))
end)

-- Put down where they stand (got in a car, went down): the game says where the ground is.
RegisterNetEvent('lwk_evidence:drop', function(pos)
    local src = source
    local it = Items[Holding[src] or -1]
    if not it then return end
    pos = point(pos)
    if not pos or not near(src, pos, 4.0) then pos = at(src) and { x = at(src).x, y = at(src).y, z = at(src).z - 0.95 } end
    hold(src, nil)
    it.holder = nil
    if it.kind == 'gsr' or not pos then return set(it.id, nil) end -- (a swab kit put down is spoiled)
    it.pos, it.t = pos, os.time()
    set(it.id, it)
end)

RegisterNetEvent('lwk_evidence:bag', function(veh_net)
    local src = source
    local it = Items[Holding[src] or -1]
    if spam(src) or not it or not police(src) then return end
    local ent = NetworkGetEntityFromNetworkId(tonumber(veh_net) or -1)
    local me = at(src)
    if ent == 0 or not DoesEntityExist(ent) or not me or #(GetEntityCoords(ent) - me) > Config.BootReach + 4.0 then return end
    hold(src, nil)
    set(it.id, nil)
    local ok, inc, tag = pcall(function() return exports.lwk_mdt:AddExhibit(src, { label = it.label, street = it.street }) end)
    if ok and inc and tag then
        local m = math.random(math.floor(Config.Lab.min * 60), math.max(math.floor(Config.Lab.min * 60), math.floor(Config.Lab.max * 60)))
        Lab[#Lab + 1] = { at = os.time() + m, inc = inc, tag = tag, text = Evidence.lab(it), src = src, label = it.label }
        card(src, 'Evidence bagged', ('%s: %s. Sent to the lab.'):format(tag, it.label))
    else
        card(src, 'Evidence bagged', it.label .. '.')
    end
    log(('%d bagged #%d (%s)'):format(src, it.id, ok and tostring(tag) or 'no MDT'))
end)

-- Tests ▸ GSR swab (c3r's E menu): their hands swabbed, the kit in the officer's hand to bag.
RegisterNetEvent('lwk_evidence:gsr', function(net)
    local src = source
    net = tonumber(net)
    if spam(src) or not net or not police(src) then return end
    if Holding[src] then return card(src, 'Hands full', 'Bag what you are carrying first.') end
    local ent = NetworkGetEntityFromNetworkId(net)
    local me = at(src)
    if ent == 0 or not DoesEntityExist(ent) or not me or #(GetEntityCoords(ent) - me) > 4.0 then return end
    local ok, person, _, items = pcall(function() return exports.c3r:getPedSubject(net) end)
    if not ok then person, items = nil, nil end
    local fired = Fired['n' .. net]
    local positive = (fired ~= nil and os.time() - fired <= Config.Gsr.minutes * 60) or Evidence.mentions(items, Config.Gsr.words)
    local name = Evidence.name(person)
    local it = add('gsr', { x = me.x, y = me.y, z = me.z }, name and { who = name } or {}, 'GSR kit: ' .. (name or 'unidentified person'), nil,
                   { positive = positive, holder = src })
    hold(src, it.id)
    pcall(function() exports.c3r:note(src, ('GSR swab taken from %s'):format(name or 'the subject')) end)
    card(src, 'GSR swab taken', 'Bag it at the back of an emergency vehicle. The lab has the result later.')
end)

RegisterNetEvent('lwk_evidence:sync', function()
    local all = {}
    for id, it in pairs(Items) do all[id] = public(it) end
    TriggerClientEvent('lwk_evidence:all', source, all)
end)

-- ─── chases: the car crashing, something thrown out ──────────────────────────
AddEventHandler('c3r:pursuitStarted', function(src, _, vehicle)
    local a, b = Config.Toss.after[1] or 20, Config.Toss.after[2] or 60
    Pursuit[src] = { vehicle = vehicle, toss_at = os.time() + math.random(math.min(a, b), math.max(a, b)) }
    TriggerClientEvent('lwk_evidence:pursuit', src, true)
end)

local function chase_over(src)
    if not Pursuit[src] then return end
    Pursuit[src], Pending[src] = nil, nil
    TriggerClientEvent('lwk_evidence:pursuit', src, false)
end
AddEventHandler('c3r:pursuitEnded', chase_over)

-- a stop (car or on foot) or a callout: what counts as contact; a shot fired on an empty patrol leaves nothing
local function on(src, what, v) Busy[src] = Busy[src] or {} Busy[src][what] = v end
AddEventHandler('c3r:stopStarted', function(src) on(src, 'stop', true) end)
AddEventHandler('c3r:stopEnded', function(src) on(src, 'stop', nil) end)
AddEventHandler('c3r:calloutAccepted', function(src) on(src, 'call', true) end)
AddEventHandler('c3r:calloutEnded', function(src) on(src, 'call', nil) end)

local function gone(src)
    chase_over(src)
    Busy[src] = nil
    if Holding[src] then set(Holding[src], nil) end
    Holding[src], budget[src] = nil, nil
end
AddEventHandler('c3r:duty', function(src, on) if not on then gone(src) end end)
AddEventHandler('playerDropped', function() gone(source) end)

-- ─── every second: throws; every 10: tidying; the lab ────────────────────────
CreateThread(function()
    local tick = 0
    while true do
        Wait(1000)
        tick = tick + 1
        local now = os.time()
        for src, p in pairs(Pursuit) do
            if not p.tossed and now >= p.toss_at then
                p.tossed = true
                if math.random() < (Config.Toss.chance or 0) then
                    local words = {}
                    for _, w in ipairs(Config.Toss.drugs or {}) do words[#words + 1] = w end
                    for _, w in ipairs(Config.Toss.weapons or {}) do words[#words + 1] = w end
                    local ok, found = pcall(function() return exports.c3r:tossFind(src, words) end)
                    if ok and type(found) == 'table' and found.name then
                        local token = math.random(1, 1e9)
                        Pending[src] = { token = token, found = found, at = now }
                        TriggerClientEvent('lwk_evidence:toss', src, token)
                    end
                end
            end
        end
        if tick % 10 == 0 then
            local officers = {}
            for _, s in ipairs(GetPlayers()) do
                local src = tonumber(s)
                if police(src) and at(src) then officers[#officers + 1] = at(src) end
            end
            for id, it in pairs(Items) do
                if it.holder then
                    if not police(it.holder) then Holding[it.holder] = nil set(id, nil) end
                elseif now - it.t > Config.Minutes * 60 then
                    set(id, nil)
                else
                    local close = false
                    for _, o in ipairs(officers) do if Evidence.dist(o, it.pos) <= Config.Near then close = true break end end
                    Empty[id] = not close and (Empty[id] or 0) + 10 or nil
                    if Empty[id] and Empty[id] >= 60 then set(id, nil) end
                end
            end
            for i = #Lab, 1, -1 do
                local l = Lab[i]
                if now >= l.at then
                    table.remove(Lab, i)
                    local ok, done = pcall(function() return exports.lwk_mdt:SetLabResult(l.inc, l.tag, l.text) end)
                    if ok and done and GetPlayerName(l.src) then card(l.src, 'Lab result: ' .. l.tag, l.text) end
                end
            end
            for src, p in pairs(Pending) do if now - p.at > 30 then Pending[src] = nil end end
        end
    end
end)
