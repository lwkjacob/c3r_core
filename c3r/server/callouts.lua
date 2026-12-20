--[[
    c3r — server: callouts. Dispatch puts a call out to every officer on duty; anyone can respond. A call is one
    incident for the whole server: everyone on it works the same scene, and its objectives are split between them
    (each unit on scene holds one; whoever does it, it's done). The calls themselves are in callouts/*.lua: each
    calls Callout{} with its reports, locations and stories (see callouts/_example.lua, the template).

    incident = { id, def, story, loc, report, objectives = { list, by id }, responders = { [src] = { arrived, holds } },
                 facts, handlers, state ('open' | 'done' | 'gone'), created }
    Leaving (clearing with dispatch, X, going off duty) takes that one unit off; the last one off cancels the call.
]]

Callouts = {}

local Defs = {}     -- [id] = definition, in load order in DefList
local DefList = {}
local Open = {}     -- [incident id] = incident
local OnCall = {}   -- [officer src] = incident
local Held = {}     -- [officer src] = true: offers held ("hold my call outs")
local Recent = {}   -- [officer src][callout id][story id] = when they took it, for Config.Callouts.recent s (never saved)
local ByNet = {}    -- [ped net id] = person (built, on an open call): talking to them goes through the call
local seq, next_at = 0, {} -- ([service] = when its next call is)

-- Who a callout person looks like when the story doesn't say (ordinary townspeople).
local MODELS = {
    male = { 'a_m_y_downtown_01', 'a_m_m_skater_01', 'a_m_y_hipster_01', 'a_m_y_stwhi_01', 'a_m_m_bevhills_01' },
    female = { 'a_f_y_hipster_01', 'a_f_m_downtown_01', 'a_f_y_business_01', 'a_f_y_tourist_01' },
}

local function log(fmt, ...)
    if Config.Debug then print(('[c3r] ' .. fmt):format(...)) end
end

local function cfg() return Config.Callouts or {} end

local function pos(src) return GetEntityCoords(GetPlayerPed(src)) end

local function weighted(list)
    local total = 0
    for _, x in ipairs(list) do total = total + (x.weight or 1) end
    local roll = math.random() * total
    for _, x in ipairs(list) do
        roll = roll - (x.weight or 1)
        if roll <= 0 then return x end
    end
    return list[#list]
end

-- ─── the definitions ──────────────────────────────────────────────────────────

local Loading -- { res, file, ids }: the pack file Callouts.load is running now

-- Called by each file in callouts/ (and each pack file). A broken one is left out (and said why), never the rest.
function Callout(def)
    local function bad(why) print(('[c3r] callout %s left out: %s'):format(tostring(type(def) == 'table' and def.id), why)) end
    if type(def) ~= 'table' or type(def.id) ~= 'string' then return bad('no id') end
    local old = Defs[def.id]
    if old and not (Loading and old.resource == Loading.res and old.file == Loading.file) then
        return bad('a callout with that id is already loaded')
    end
    if type(def.name) ~= 'string' then return bad('no name') end
    if type(def.reports) ~= 'table' or not def.reports[1] then return bad('no reports') end
    if type(def.locations) ~= 'table' or not def.locations[1] then return bad('no locations') end
    for i, l in ipairs(def.locations) do
        if type(l) ~= 'table' or not l.at or type(l.street) ~= 'string' then return bad('location ' .. i .. ' needs at and street') end
    end
    local stories = {}
    for id, s in pairs(type(def.stories) == 'table' and def.stories or {}) do
        if type(s) ~= 'table' or type(s.setup) ~= 'function' then return bad('story ' .. tostring(id) .. ' has no setup') end
        s.id = id
        stories[#stories + 1] = s
    end
    if not stories[1] then return bad('no stories') end
    table.sort(stories, function(a, b) return tostring(a.id) < tostring(b.id) end) -- (pairs order: same weights, same pick)
    def.story_list = stories
    def.priority = tonumber(def.priority) or 2
    -- the file it's in, and whose (for /c3rplace to write new locations into)
    if Loading then
        def.resource, def.file = Loading.res, Loading.file
        Loading.ids[#Loading.ids + 1] = def.id
    else
        local source = debug and debug.getinfo and (debug.getinfo(2, 'S') or {}).source or ''
        def.resource, def.file = GetCurrentResourceName(), source:match('(callouts/[%w_%-/]+%.lua)$')
    end
    Defs[def.id] = def
    for i, d in ipairs(DefList) do -- (loaded again: in the old one's place)
        if d == old then DefList[i] = def return end
    end
    DefList[#DefList + 1] = def
end

-- ─── callout packs: callouts in other resources ──────────────────────────────
-- A resource lists its callout files in its fxmanifest, one line each: c3r_callout 'callouts/x.lua'. c3r runs them here,
-- in its own Lua, as if they were in callouts/ (a story's setup(c) and c:on can't cross from one resource to another).
-- When that resource stops, its callouts go.

local function drop(pred)
    for i = #DefList, 1, -1 do
        if pred(DefList[i]) then
            Defs[DefList[i].id] = nil
            table.remove(DefList, i)
        end
    end
end

-- Runs one pack file (again: its callouts replace the ones it had). -> { ids } | nil, why
function Callouts.load(res, file)
    if type(res) ~= 'string' or type(file) ~= 'string' or not file:match('%.lua$') then return nil, 'bad file' end
    local text = LoadResourceFile(res, file)
    if not text then return nil, ('%s/%s: no such file'):format(res, file) end
    local chunk, err = load(text, '@' .. res .. '/' .. file, 't')
    if not chunk then
        print(('[c3r] callout pack %s/%s left out: %s'):format(res, file, err))
        return nil, err
    end
    local before = {}
    for _, d in ipairs(DefList) do if d.resource == res and d.file == file then before[d.id] = true end end
    Loading = { res = res, file = file, ids = {} }
    local ok, run_err = pcall(chunk)
    local ids = Loading.ids
    Loading = nil
    if not ok then
        print(('[c3r] callout pack %s/%s left out: %s'):format(res, file, tostring(run_err)))
        return nil, tostring(run_err)
    end
    for _, id in ipairs(ids) do before[id] = nil end
    drop(function(d) return before[d.id] and d.resource == res and d.file == file end) -- (no longer in the file)
    if not ids[1] then return nil, 'no callout loaded (see the server console)' end
    return ids
end

local function load_pack(res)
    if res == GetCurrentResourceName() then return end
    for i = 0, GetNumResourceMetadata(res, 'c3r_callout') - 1 do
        local file = GetResourceMetadata(res, 'c3r_callout', i)
        local ids = Callouts.load(res, file)
        if ids then log('pack %s: %s', res, table.concat(ids, ', ')) end
    end
end

CreateThread(function() -- (after every c3r script has loaded: a pack file can use Ems and the rest)
    for i = 0, GetNumResources() - 1 do
        local res = GetResourceByFindIndex(i)
        if res and GetResourceState(res) == 'started' then load_pack(res) end
    end
end)
AddEventHandler('onResourceStart', load_pack)
AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then drop(function(d) return d.resource == res end) end
end)

-- ─── what a story writes: the handle its setup gets ───────────────────────────

local C = {}
C.__index = C

-- Is this spot one this location left out (an optional point, skipped in /c3rplace)? Then whoever or whatever's meant
-- to be there isn't in this call: `key` is noted, and an objective that only marks them doesn't go on the card.
local function left_out(inc, key, at)
    if type(at) ~= 'string' or (inc.loc.points and inc.loc.points[at]) then return false end
    for _, pt in ipairs(inc.def.points or {}) do
        if pt[1] == at and pt.optional then
            inc.absent = inc.absent or {}
            inc.absent[key] = true
            return true
        end
    end
    return false
end

-- An objective on the card. opts = { after = { ids }, who = 'one' (a unit holds it) | 'all' (on everyone's card),
-- hint, hidden (off the card until c:reveal), blip = person / vehicle / clue key (or a list): marked on the map of
-- whoever has it }. If everything it marks was left out of this location, it isn't on the card at all.
function C:objective(id, text, opts)
    opts = opts or {}
    local inc = self.inc
    local blips = {}
    local listed = type(opts.blip) == 'table' and opts.blip or { opts.blip }
    for _, k in ipairs(listed) do if not (inc.absent and inc.absent[k]) then blips[#blips + 1] = k end end
    if listed[1] and not blips[1] then return end
    local o = { id = id, text = text, after = opts.after or {}, who = opts.who == 'all' and 'all' or 'one', hint = opts.hint,
                hidden = opts.hidden == true, done = false, blips = blips }
    if not inc.objectives.by[id] then inc.objectives.list[#inc.objectives.list + 1] = o end
    inc.objectives.by[id] = o
    Callouts.refresh(inc)
end

function C:done(id)
    local o = self.inc.objectives.by[id]
    if not o or o.done then return end
    o.done = true
    for _, r in pairs(self.inc.responders) do if r.holds == id then r.holds = nil end end
    Callouts.refresh(self.inc)
end

-- An objective, or a clue, that was hidden: on the card / inspectable now.
function C:reveal(id)
    local o = self.inc.objectives.by[id]
    if o and o.hidden then o.hidden = false Callouts.refresh(self.inc) end
    local cl = self.inc.clues[id]
    if cl and cl.hidden then cl.hidden = false Callouts.send_clues(self.inc) end
end

function C:is_done(id) local o = self.inc.objectives.by[id] return o and o.done or false end

-- event: 'arrive' (src), 'tick' (seconds open), 'leave' (src); more come with the scene (people, clues).
function C:on(event, fn)
    local h = self.inc.handlers
    h[event] = h[event] or {}
    table.insert(h[event], fn)
end

-- Story facts must be the callout's own ("c_..."): the dialogue engine has its own (ran, found, dest...).
local function check_facts(t, where)
    if type(t) ~= 'table' then return end
    for k, v in pairs(t) do
        if k == 'set' and type(v) == 'table' then
            for f in pairs(v) do
                if not tostring(f):match('^c_') then error(('%s sets fact "%s": callout facts start with c_'):format(where, f), 0) end
            end
        elseif type(v) == 'table' then
            check_facts(v, where)
        end
    end
end

--[[ Someone in the story. spec = {
       at = 'point' (the location's points) | vector3 / vector4, model?, male?, label ('Caller': on screen until named),
       secret?, demeanor?, flags?, warrant?, items? (what's on them that matters: a search finds it as evidence),
       pockets? (everyday things a search finds that aren't evidence: a receipt, keys), age? ({ min, max }: their ID),
       scene? ('WORLD_HUMAN_...' scenario, or { dict, anim }), questions? (asked under "The call"), lines?, facts?,
       injured? (on the ground hurt: E beside them is first aid, paramedics take them; 'aid' fires),
       weapon? ('WEAPON_PISTOL': what they use when told to 'aim' or 'shoot'; give it to `items` too, for a search),
       vitals? (what Check vitals says about an `injured` person, instead of the bleeding: an overdose, say),
       conditions? ({ { 'hemorrhage', 'lleg' }, 'pain' }: what's wrong with an `injured` person, server/ems_body.lua),
       injuries? (the short form: { { 'lleg', 'bleed' } }, a bleed, wound or break, with pain added),
       arrest? (true: with `conditions`, found with no pulse, the rhythm from what stopped their heart),
       dead? (true: found dead, an animal in the road, say), runs? (true: pulled over at the wheel, they floor it),
       bail? (with runs: how often a chase ends with them running on foot, 0-1; Config.Flee.bail if not given),
       seated? (a vehicle key: they start at the wheel of it, engine running),
       wanted? (true: someone on file with an active warrant, with their own name, record and face; with home, they've
       moved there. Nobody free: a new person with a warrant. Their gender is theirs: don't count on male) } ]]
function C:person(key, spec)
    local inc = self.inc
    if inc.people[key] then error('person "' .. key .. '" twice', 0) end
    if left_out(inc, key, spec.at) then return end
    for _, q in ipairs(spec.questions or {}) do
        if type(q.id) ~= 'string' or type(q.label) ~= 'string' then error('person "' .. key .. '": a question needs id and label', 0) end
    end
    check_facts(spec.lines, 'person "' .. key .. '"')
    check_facts({ set = spec.facts }, 'person "' .. key .. '"')
    local p = { key = key, spec = spec }
    inc.people[key] = p
    inc.people_list[#inc.people_list + 1] = p
end

-- A parked car in the story, on file: run its plate and it's registered to `owner` (a person key), or to someone
-- else. spec = { at, model ('asea'), make ('Declasse'), name ('Asea'), color ('Silver'), paint? (GTA colour id),
-- owner?, stolen?, locked? (default true), label? (on the map), damage? ('dent', 'rear', 'side', 'front': the front end
-- smashed in, 'wreck': all round, smoking) }
function C:vehicle(key, spec)
    if type(spec.model) ~= 'string' then error('vehicle "' .. key .. '" needs a model', 0) end
    if self.inc.vehicles[key] then error('vehicle "' .. key .. '" twice', 0) end
    if left_out(self.inc, key, spec.at) then return end
    self.inc.vehicles[key] = { key = key, spec = spec }
    self.inc.vehicle_list[#self.inc.vehicle_list + 1] = self.inc.vehicles[key]
end

-- Evidence. spec = { at = 'point' | vector3, or on = a person or vehicle key; label; text (what inspecting it shows);
-- prop?; hidden?; scatter? ({ model, count, radius }: more of it lying around); drag? (true: once inspected, E picks the
-- prop up to drag somewhere, and 'dragged' fires when it's let go); spikes? (m: any car driven through it bursts its tyres) }
function C:clue(key, spec)
    if type(spec.label) ~= 'string' or type(spec.text) ~= 'string' then error('clue "' .. key .. '" needs label and text', 0) end
    if left_out(self.inc, key, spec.at) then return end
    if spec.on and self.inc.absent and self.inc.absent[spec.on] then -- (on someone or something that isn't here)
        self.inc.absent[key] = true
        return
    end
    self.inc.clues[key] = { key = key, spec = spec, hidden = spec.hidden == true }
    self.inc.clue_list[#self.inc.clue_list + 1] = self.inc.clues[key]
end

-- Their occupant table once the scene is built (facts, answers, cuffed...): read it, don't replace it.
function C:who(key) local p = self.inc.people[key] return p and p.o end

-- Their real name (once built), for summaries and radio updates.
function C:name(key)
    local o = self:who(key)
    return o and o.person and (o.person.first .. ' ' .. o.person.last) or (self.inc.people[key] and self.inc.people[key].spec.label) or key
end

-- A story car's plate (once built).
function C:plate(key) local v = self.inc.vehicles[key] return v and v.plate end

-- Who a story car is registered to (once built): their record { first, last, address... }.
function C:owner(key) local v = self.inc.vehicles[key] return v and v.registered end

-- How far a story car is from its point (0 if it isn't in the world: 'towed' says so).
function C:moved(key)
    local v = self.inc.vehicles[key]
    if not (v and v.ent and DoesEntityExist(v.ent)) then return 0.0 end
    local at = self.inc.loc.points[v.spec.at]
    return #(GetEntityCoords(v.ent) - vector3(at.x, at.y, at.z))
end

-- Is that person sat in that story car (any seat)? false if either isn't in the world.
function C:in_car(key, car)
    local p, v = self.inc.people[key], self.inc.vehicles[car]
    if not (p and v and p.ent and v.ent and DoesEntityExist(p.ent) and DoesEntityExist(v.ent)) then return false end
    return GetVehiclePedIsIn(p.ent, false) == v.ent
end

-- The street the call is on, or (a point's name) the street that point is on.
function C:street(at) return at and (self.inc.loc.streets or {})[at] or self.inc.loc.street end

-- One of the location's points (a vector4), or nil if this location hasn't got it.
function C:point(at) return self.inc.loc.points and self.inc.loc.points[at] end

-- The call's waypoint (the map marker and GPS route of every unit on it) moved to one of the location's points: on a
-- route of places, the next one. nil: back to the call's own spot.
function C:waypoint(at)
    local p = at and self:point(at)
    self.inc.waypoint = p and vector3(p.x, p.y, p.z) or nil
    for src in pairs(self.inc.responders) do
        TriggerClientEvent('c3r:callout:waypoint', src, self.inc.id, self.inc.waypoint or self.inc.loc.at)
    end
end

-- A name written into the location by hand for one of its points (names = { shop1 = "Rob's Liquor" }), or nil.
function C:label(at) return (self.inc.loc.names or {})[at] end

-- Someone or a car made with later = true: into the world now (when a unit's near its point, as anyone else).
function C:bring(key)
    local t = self.inc.people[key] or self.inc.vehicles[key]
    if t then t.brought = true end
end

-- Change what an objective marks on the map (keys, or nil for nothing), e.g. once someone's said where he went.
function C:blip(id, keys)
    local o = self.inc.objectives.by[id]
    if not o then return end
    o.blips = type(keys) == 'table' and keys or { keys }
    Callouts.refresh(self.inc)
end

-- Someone's under arrest: the card says to take them in (book them at a station, or call prisoner transport), with a
-- blip on them; it's done, and 'custody' (person, 'booked' | 'transport', src) fires, when they're taken in.
-- Call it again after an uncuff + re-arrest: the same objective comes back. -> its objective id
function C:custody(key)
    local id = 'custody:' .. key
    local o = self.inc.objectives.by[id]
    if o then
        if o.hidden then o.hidden = false Callouts.refresh(self.inc) end
        return id
    end
    self:objective(id, L('Take %s in: book them at a station, or call prisoner transport'):format(self:name(key)),
        { who = 'all', blip = key, hint = L('Seat them in your car and drive to a station, or radio for prisoner transport.') })
    return id
end

-- Off the card again (not done), e.g. the custody objective once they're uncuffed.
function C:hide(id)
    local o = self.inc.objectives.by[id]
    if o and not o.hidden then o.hidden = true Callouts.refresh(self.inc) end
end

-- Is an officer talking to anyone on the call right now? (Not "everyone's left" while someone's mid-conversation.) With a
-- key: to them.
function C:talking(key)
    if key then
        local p = self.inc.people[key]
        return (p and p.in_contact ~= nil) or false
    end
    for _, p in ipairs(self.inc.people_list) do if p.in_contact then return true end end
    return false
end

-- After a story gives someone a fact from elsewhere (c:who(key).facts.x = ...): the officer talking to them now sees
-- the questions it opens without having to do something first.
function C:questions(key)
    local p = self.inc.people[key]
    if p and p.in_contact then StopQuestions(p.in_contact) end
end

-- Something one officer notices (a card on their screen), e.g. "a fresh mark on her cheek".
function C:tell(src, title, text) TriggerClientEvent('c3r:callout:found', src, title, text) end

-- How hurt they are: their health (200 = unhurt, 100 or less = dead), or nil if they're not in the world.
function C:health(key)
    local p = self.inc.people[key]
    return p and p.ent and DoesEntityExist(p.ent) and GetEntityHealth(p.ent) or nil
end

-- A bang from a point, straight up: a real shot or firework, sound and all. weapon = 'WEAPON_PISTOL', 'WEAPON_FIREWORK'...
-- It's the nearest unit's game that fires it (ponytail: one game's bullet, so it's heard as far as the game carries it).
function C:bang(weapon, at, shots)
    local to = self.inc.loc.points and self.inc.loc.points[at]
    if not to then return end
    local best, best_d
    for src in pairs(self.inc.responders) do
        local d = #(pos(src) - vector3(to.x, to.y, to.z))
        if not best_d or d < best_d then best, best_d = src, d end
    end
    if best then TriggerClientEvent('c3r:callout:bang', best, weapon, to, shots or 1) end
end

-- It's dealt with: no more looking at it, dragging it or bursting tyres on it. keep: the prop stays where it is.
function C:clear(key, keep)
    local cl = self.inc.clues[key]
    if not cl or cl.cleared then return end
    cl.cleared = true
    if not keep then
        for _, e in ipairs(cl.bits or {}) do if DoesEntityExist(e.ent) then DeleteEntity(e.ent) end end
        if cl.ent and cl.ent ~= 0 and DoesEntityExist(cl.ent) then DeleteEntity(cl.ent) end
        cl.bits, cl.ent, cl.net = nil, nil, nil
    end
    Callouts.send_clues(self.inc)
end

-- Is anyone holding traffic at the call (lwk_control's "hold traffic")? nil: lwk_control isn't there to ask.
function C:held()
    if GetResourceState('lwk_control') ~= 'started' then return nil end
    local ok, held = pcall(function() return exports.lwk_control:isTrafficHeld(self.inc.loc.at, 60.0) end)
    if ok then return held end
end

-- A lane drawn on the ground for every unit on the call (a stripe from point a to point b, and `back` m on past b): where
-- the call's cars will drive, so nothing's put in their way. nil: gone.
function C:lane(a, b, back)
    local pts = self.inc.loc.points or {}
    self.inc.lane = a and pts[a] and pts[b] and { a = vector3(pts[a].x, pts[a].y, pts[a].z), b = vector3(pts[b].x, pts[b].y, pts[b].z),
        back = tonumber(back) or 0.0 } or nil
    Callouts.send_clues(self.inc)
end

local AMBIENT = { [1] = true, [2] = true, [3] = true, [4] = true, [5] = true } -- (population types: random / ambient)
-- A traffic car, with whoever's in it, gone: never one with a player in it, one in a traffic stop, or one a call made.
local function clear_vehicle(veh)
    local net, aboard, player = NetworkGetNetworkIdFromEntity(veh), {}, false
    for seat = -1, 6 do
        local ped = GetPedInVehicleSeat(veh, seat)
        if ped ~= 0 then aboard[#aboard + 1] = ped player = player or IsPedAPlayer(ped) end
    end
    if player or Callouts.owns(net) or (TrafficInStop and TrafficInStop(net)) then return end
    for _, ped in ipairs(aboard) do DeleteEntity(ped) end
    DeleteEntity(veh)
end

-- The road from point a to point b (and `beyond` m on past a) closed to AI traffic, on the game of every unit on the call:
-- no traffic comes onto it, and AI cars already on it, out of sight of every player, are taken away. The call's own
-- 'drive' with stay still uses it. nil: open again.
local ROAD_WIDTH = 12.0 -- m: both sides of the road
local function on_road(r, p)
    local dx, dy = r.b.x - r.a.x, r.b.y - r.a.y
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 0.5 then return false end
    dx, dy = dx / len, dy / len
    local rx, ry = p.x - r.a.x, p.y - r.a.y
    local along = rx * dx + ry * dy
    return along > -r.beyond and along < len and math.abs(rx * dy - ry * dx) < ROAD_WIDTH / 2 and math.abs(p.z - r.a.z) < 10.0
end
function C:road(a, b, beyond)
    local pts = self.inc.loc.points or {}
    local r = a and pts[a] and pts[b] and { a = vector3(pts[a].x, pts[a].y, pts[a].z), b = vector3(pts[b].x, pts[b].y, pts[b].z),
        beyond = tonumber(beyond) or 0.0, width = ROAD_WIDTH } or nil
    self.inc.road = r
    if r then
        local players = {}
        for _, id in ipairs(GetPlayers()) do
            local ped = GetPlayerPed(id)
            if ped ~= 0 then players[#players + 1] = GetEntityCoords(ped) end
        end
        for _, veh in ipairs(GetAllVehicles()) do
            local at = GetEntityCoords(veh)
            local seen = false
            for _, p in ipairs(players) do seen = seen or #(p - at) < 60.0 end
            if not seen and AMBIENT[GetEntityPopulationType(veh)] and on_road(r, at) then clear_vehicle(veh) end
        end
    end
    Callouts.send_clues(self.inc)
end

-- How many lwk_scene cones, flares, barriers and posts stand within r metres (20) of a point (the call's spot); nil if
-- lwk_scene isn't running.
function C:scene(r, at)
    if GetResourceState('lwk_scene') ~= 'started' then return nil end
    local p = self.inc.loc.at
    if at then p = self.inc.loc.points and self.inc.loc.points[at] end
    if not p then return 0 end -- (this location hasn't got that point)
    local ok, n = pcall(function() return exports.lwk_scene:count({ x = p.x, y = p.y, z = p.z }, r or 20.0) end)
    return ok and tonumber(n) or 0
end

-- Is any unit on the call within m metres of that person (or, with no key, of the call's location)?
function C:near(key, m)
    local p = key and self.inc.people[key]
    if key and not (p and p.ent and DoesEntityExist(p.ent)) then return false end
    local at = p and GetEntityCoords(p.ent) or self.inc.loc.at
    for src in pairs(self.inc.responders) do
        if #(pos(src) - vector3(at.x, at.y, at.z)) < m then return true end
    end
    return false
end

-- How far someone (or a car) is from one of the location's points, in metres; nil if they aren't in the world.
function C:distance(key, at)
    local t = self.inc.people[key] or self.inc.vehicles[key]
    local to = self.inc.loc.points and self.inc.loc.points[at]
    if not (t and t.ent and to and DoesEntityExist(t.ent)) then return nil end
    return #(GetEntityCoords(t.ent) - vector3(to.x, to.y, to.z))
end

-- Out of each other's earshot: more than 10 m apart, or either cuffed or sat in a car.
function C:apart(a, b)
    local pa, pb = self.inc.people[a], self.inc.people[b]
    if not (pa and pb and pa.ent and pb.ent) then return true end
    if (pa.o and pa.o.cuffed) or (pb.o and pb.o.cuffed) then return true end
    if GetVehiclePedIsIn(pa.ent, false) ~= 0 or GetVehiclePedIsIn(pb.ent, false) ~= 0 then return true end
    return #(GetEntityCoords(pa.ent) - GetEntityCoords(pb.ent)) > 10.0
end

-- A line heard on scene (a shout through a door), by the units near them.
function C:say(key, text)
    local p = self.inc.people[key]
    if not (p and p.ent) then return end
    for src in pairs(self.inc.responders) do
        if #(pos(src) - GetEntityCoords(p.ent)) < 30.0 then
            TriggerClientEvent('c3r:stop:say', src, text, (p.o and p.o.identified and (p.o.identified.first .. ' ' .. p.o.identified.last))
                or p.spec.label or L('Someone'), p.net)
        end
    end
end

-- What they do now: 'scene' (back to what they were doing), 'go' (args = point), 'flee', 'surrender', 'wander',
-- 'aim' (args = a person: weapon out, on them), 'brawl' (args = a person: fists, on them; a taser fires 'stunned'), 'hold' (weapon out, waiting; args = a person: on them), 'spray' (args = a point: a burst over it), 'shoot' (args = a point to fire from, or
-- nil: wherever they stand), 'drive' (args = { car = a vehicle key, to? = a point, fast? }: into their car and off there, flat
-- out with fast, 'parked' fires once they're out of it; with no point they just keep going; stay: they pull up there and
-- stay at the wheel, engine running, and 'parked' fires then; -> false if it can't happen), 'carry' (args = { from = a point,
-- to = a vehicle key, prop? = a model }: back and forth, picking things up at the point and loading them into the back of the
-- car, until given something else; put down while an officer talks to them, then back to it; -> false if the point or the
-- car isn't there). Someone holding or shooting can't be talked to, and 'hail'
-- fires instead; 'surrender' ends it. While an officer is talking to them, only flee and surrender go through (the stop
-- runs them).
local STOP_TASKS = { flee = 'flee', surrender = 'surrender' }
local DRIVE_SECONDS = 120 -- (how long a 'drive' gets: past it, stuck in traffic, they pull up where they are)
function C:task(key, name, args)
    local p = self.inc.people[key]
    if not p then return end
    if name == 'aim' or name == 'brawl' or name == 'hold' then
        local t = self.inc.people[args]
        args = t and t.net and { net = t.net } or nil
    elseif name == 'drive' then
        local v = self.inc.vehicles[args.car]
        local to = args.to and self.inc.loc.points and self.inc.loc.points[args.to]
        if not (v and v.net and (to or not args.to) and p.net) or p.in_contact then return false end
        if v.spec.locked ~= false then -- (they have the keys: unlocked before they reach for the door)
            v.spec.locked = false
            if v.owner then TriggerClientEvent('c3r:callout:apply', v.owner, { net = v.net, vehicle = true, locked = false }) end
        end
        args, p.drive_left = { net = v.net, at = to, fast = args.fast, stay = args.stay }, DRIVE_SECONDS
    elseif name == 'carry' then
        local v = self.inc.vehicles[args.to]
        local from = self.inc.loc.points and self.inc.loc.points[args.from]
        if not (v and v.net and from and p.net) then return false end
        args = { from = from, net = v.net, prop = args.prop }
    elseif type(args) == 'string' then
        args = self.inc.loc.points and self.inc.loc.points[args] or nil
    end
    p.task = name ~= 'scene' and { name = name, args = args } or nil
    p.fighting = (name == 'shoot' or name == 'hold' or name == 'brawl' or name == 'spray') or nil
    if not p.net then return end
    if p.in_contact and name == 'shoot' then EndContact(p.in_contact) end -- (they've turned on the officer: the talking's over)
    if p.in_contact then
        -- (to the game moving them: the officer who took them over on a shared stop, else the one talking to them)
        if STOP_TASKS[name] then TriggerClientEvent('c3r:stop:task', p.o.handler or p.in_contact, STOP_TASKS[name], p.net) end
    elseif p.owner then
        TriggerClientEvent('c3r:callout:task', p.owner, p.net, name, args, p.spec.scene, p.spec.weapon)
    end
end

-- Someone unhurt who'll go with paramedics: the ambulance takes them too ('aid' fires, as for anyone it takes).
function C:patient(key)
    local p = self.inc.people[key]
    if not (p and p.ent) then return end
    p.patient = true
    Entity(p.ent).state:set('c3r_patient', true, true)
end

-- Someone waiting for a ride: a taxi called to the scene takes them, and 'service' ('taxi') fires. off: not any more.
function C:fare(key, off)
    local p = self.inc.people[key]
    if not (p and p.ent) then return end
    p.fare = not off or nil
    Entity(p.ent).state:set('c3r_taxi', not off, true)
end

-- Gone from the world, and their car with them (car: a vehicle key): got clean away. 'gone' fires on the next tick.
function C:remove(key, car)
    local p, v = self.inc.people[key], car and self.inc.vehicles[car]
    if v and v.ent and DoesEntityExist(v.ent) then DeleteEntity(v.ent) end
    if p and p.ent and DoesEntityExist(p.ent) then DeleteEntity(p.ent) end
end

-- The talking's over: any officer talking to them is cut off ('contact_ended' fires, 'cancelled'), so a task set while they
-- were talking goes through.
function C:hangup(key)
    local p = self.inc.people[key]
    if p and p.in_contact then EndContact(p.in_contact) end
end

-- They die, now (someone already down, whose time has run out). CPR and paramedics can still bring them back.
function C:die(key)
    local p = self.inc.people[key]
    local owner = p and p.ent and DoesEntityExist(p.ent) and NetworkGetEntityOwner(p.ent)
    if owner and owner > 0 then TriggerClientEvent('c3r:callout:task', owner, p.net, 'die') end
end

-- They drop where they stand, a casualty like an `injured` person: first aid, paramedics, 'aid'. vitals, conditions: as the
-- person options (conditions: what a player medic finds and treats).
function C:collapse(key, vitals, conditions)
    local p = self.inc.people[key]
    if not (p and p.ent) or p.down then return end
    if p.in_contact then EndContact(p.in_contact) end
    p.down, p.task, p.fighting = true, nil, nil
    Entity(p.ent).state:set('c3r_down', true, true)
    if vitals then Entity(p.ent).state:set('c3r_vitals', vitals, true) end
    if conditions then Ems.admit(p.net, conditions, vitals) end
    p.owner = nil -- (keep_up tells their game)
end

-- A crowd: walkers in an area who come and go. Each is an ordinary passer-by (E talks to them as anyone in the street),
-- not one of the call's people. spec = { at = point (the middle), radius? (20 m), count? (30, at most 40), entries? ({ points }:
-- newcomers walk in from one), stay? ({ 60, 240 }: s each stays), near? (m: made once a unit's this close to the middle, 120) }
local CROWD_MAX = 40
function C:crowd(key, spec)
    if left_out(self.inc, key, spec.at) then return end
    self.inc.crowds = self.inc.crowds or {}
    self.inc.crowds[key] = { key = key, spec = spec, peds = {} }
end

-- The crowd runs (from the nearest officer), and nobody new comes.
function C:scatter(key)
    local cr = self.inc.crowds and self.inc.crowds[key]
    if not cr or cr.scattered then return end
    cr.scattered = true
    for _, w in ipairs(cr.peds) do
        if DoesEntityExist(w.ent) then
            local owner = NetworkGetEntityOwner(w.ent)
            if owner and owner > 0 then TriggerClientEvent('c3r:callout:task', owner, w.net, 'flee') end
            SetEntityOrphanMode(w.ent, 0)
        end
    end
    cr.peds = {}
end

function C:set(k, v) self.inc.facts[k] = v end
function C:get(k) return self.inc.facts[k] end

-- A radio update to every unit on the call.
function C:dispatch(text, clips)
    for src in pairs(self.inc.responders) do TriggerClientEvent('c3r:callout:dispatch', src, text, clips) end
end

-- A line on every unit's MDT incident.
function C:note(text)
    for src in pairs(self.inc.responders) do TriggerEvent('c3r:note', src, text) end
end

-- Their record on the call's MDT incident now, before anyone's met them: who the call's about, return and all.
function C:file(key)
    local o, src = self:who(key), next(self.inc.responders)
    if o and src then TriggerEvent('c3r:contact', src, o.person) end
end

-- A warrant on their record (text), or cleared (nil). An active warrant stands: a second doesn't replace it.
function C:warrant(key, text)
    local o = self:who(key)
    if not (o and o.person and o.person.id) then return end
    if not text and o.truth.secret == 'warrant' then o.truth.secret = 'clean' end
    SetWarrant(o.person.id, text)
end

function C:finish(summary) Callouts.finish(self.inc, summary) end

-- ─── the incident ─────────────────────────────────────────────────────────────

local function record(inc)
    local l = inc.loc
    return { id = inc.id, name = inc.def.name, street = l.street, coords = l.at, priority = inc.def.priority,
             description = inc.report, voice = type(inc.def.voice) == 'string' and inc.def.voice or nil,
             alert = type(inc.def.alert) == 'string' and inc.def.alert or nil }
end

local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end

-- Runs a story's handlers. One that errors cancels its own call, nothing else.
local function fire(inc, event, ...)
    for _, fn in ipairs(inc.handlers[event] or {}) do
        if inc.state ~= 'open' then return end
        local ok, err = pcall(fn, ...)
        if not ok then
            print(('[c3r] callout %s (%s): %s'):format(inc.def.id, tostring(inc.story.id), tostring(err)))
            return Callouts.cancel(inc)
        end
    end
end
Callouts.fire = fire

local function available(inc, o)
    if o.done or o.hidden then return false end
    for _, id in ipairs(o.after) do
        local a = inc.objectives.by[id]
        if a and not a.done then return false end -- (one left off this location's card waits for nothing)
    end
    return true
end

local function name_of(src) return GetPlayerName(src) or L('Unit %s'):format(src) end

-- Where an objective's people / cars / evidence are, for the map: { net?, at, label, kind }.
local function blips_for(inc, o)
    local out = {}
    for _, key in ipairs(o.blips) do
        local p, v, cl = inc.people[key], inc.vehicles[key], inc.clues[key]
        local t = p or v
        if t then
            local at = t.ent and DoesEntityExist(t.ent) and GetEntityCoords(t.ent) or inc.loc.points and inc.loc.points[t.spec.at]
                or (type(t.spec.at) ~= 'string' and t.spec.at) or inc.loc.at
            out[#out + 1] = { net = t.net, at = vector3(at.x, at.y, at.z), label = t.spec.label or (v and t.spec.name) or key,
                              kind = v and 'vehicle' or 'person' }
        elseif cl and not cl.hidden then
            local at = inc.loc.points and inc.loc.points[cl.spec.at] or (type(cl.spec.at) ~= 'string' and cl.spec.at) or inc.loc.at
            out[#out + 1] = { at = vector3(at.x, at.y, at.z), label = cl.spec.label, kind = 'clue' }
        end
    end
    return out
end

-- Each unit on scene holds one objective: theirs if it's still open, else the first free one. Then everyone's card.
function Callouts.refresh(inc)
    if inc.state ~= 'open' then return end
    local held = {}
    for _, r in pairs(inc.responders) do
        local o = r.holds and inc.objectives.by[r.holds]
        if o and available(inc, o) then held[o.id] = true else r.holds = nil end
    end
    local srcs = {}
    for src, r in pairs(inc.responders) do if r.arrived then srcs[#srcs + 1] = src end end
    table.sort(srcs, function(a, b) return inc.responders[a].arrived < inc.responders[b].arrived end) -- first there, first pick
    for _, src in ipairs(srcs) do
        local r = inc.responders[src]
        if not r.holds then
            for _, o in ipairs(inc.objectives.list) do
                if o.who == 'one' and not held[o.id] and available(inc, o) then
                    r.holds, held[o.id] = o.id, true
                    break
                end
            end
        end
    end
    for src, r in pairs(inc.responders) do
        local card = { id = inc.id, name = inc.def.name, street = inc.loc.street, arrived = r.arrived ~= nil, mine = {}, team = {} }
        if not r.arrived then
            card.mine[1] = { text = L('Respond to %s'):format(inc.loc.street) }
        else
            local o = r.holds and inc.objectives.by[r.holds]
            if o then card.mine[1] = { text = o.text, hint = o.hint, blips = blips_for(inc, o) } end
            for _, a in ipairs(inc.objectives.list) do
                if a.who == 'all' and available(inc, a) then
                    card.mine[#card.mine + 1] = { text = a.text, hint = a.hint, blips = blips_for(inc, a) }
                end
            end
            for other, ro in pairs(inc.responders) do
                local oo = other ~= src and ro.holds and inc.objectives.by[ro.holds]
                if oo then card.team[#card.team + 1] = { unit = name_of(other), text = oo.text } end
            end
            if not card.mine[1] then -- nothing free: help someone else
                card.mine[1] = card.team[1] and { text = L('Assist %s: %s'):format(card.team[1].unit, card.team[1].text) }
                    or { text = L('Look around the scene') }
            end
        end
        TriggerClientEvent('c3r:callout:card', src, card)
    end
end

-- Every open call, for the clients (what "attach me" and /respond can join).
local function board()
    local list = {}
    for _, inc in pairs(Open) do
        local r = record(inc)
        r.units = count(inc.responders)
        list[#list + 1] = r
    end
    TriggerClientEvent('c3r:callout:board', -1, list)
end

local function on_duty_players(service)
    local out = {}
    for _, id in ipairs(GetPlayers()) do
        id = tonumber(id)
        if id and ServiceOf(id) == (service or 'police') then out[#out + 1] = id end -- (a medic's calls are their own: def.service)
    end
    return out
end

local function offer(inc)
    local r = record(inc)
    for _, src in ipairs(on_duty_players(inc.def.service)) do
        if not Held[src] and not OnCall[src] then
            r.distance = #(pos(src) - inc.loc.at)
            TriggerClientEvent('c3r:callout:offer', src, r)
            TriggerEvent('c3r:calloutOffered', src, record(inc))
        end
    end
    board()
end

-- ─── the scene: made by the server, so every unit sees the same people ───────

local function point(inc, at)
    if type(at) == 'string' then
        local p = inc.loc.points and inc.loc.points[at]
        if not p then error(('location %s has no point "%s"'):format(inc.loc.street, at), 0) end
        return p
    end
    return at or inc.loc.at
end

-- Their record: a real person (name checks find them), with the story's secret and record. home = they live at the
-- call's address (true), or on the street a point is on (its name: the location's streets, from /c3rplace); family =
-- one surname for everyone in the household with family = true.
local function home_of(inc, spec)
    local street = type(spec.home) == 'string' and (inc.loc.streets or {})[spec.home] or inc.loc.street
    inc.homes = inc.homes or {}
    local key = spec.home == true and street or (spec.home .. '@' .. street) -- (a point's house: next door, not the same one)
    inc.homes[key] = inc.homes[key] or (math.random(10, 999) .. ' ' .. street) -- (one house per street, and per point)
    return inc.homes[key]
end

-- Names already in this call: two people never share one (a household's one surname made it happen, and a name
-- on file gives back that person's record, so they'd be the same person).
local function named(inc, p) return (p.first or '') .. ' ' .. (p.last or '') end
local function name_free(inc, p) return not (inc.names and inc.names[named(inc, p)]) end
local function use_name(inc, p) inc.names = inc.names or {} inc.names[named(inc, p)] = true end

-- Someone on file with a warrant who's free to be here (spec.wanted). -> male, person, truth, their face | nil
-- ponytail: held for 60 s (Generator.reserve), but only bound once their ped's made: a far-off point left unvisited
-- for longer can have a stop pick them too. A face is kept only for people met on a stop, not on a call.
local function from_file(inc, spec)
    for _, id in ipairs(Db.wanted()) do
        if not Generator.taken(id) then
            local person, truth = Db.getPerson(id)
            if person and person.warrant and name_free(inc, person) then
                Generator.reserve(id)
                use_name(inc, person)
                if spec.home then
                    person.address = home_of(inc, spec)
                    Db.setAddress(id, person.address)
                    TriggerEvent('c3r:record', person)
                end
                if spec.family then inc.surname = inc.surname or person.last end
                return person.gender == 'Male', person, Generator.truth_for(truth, 'warrant'), Db.face(id)
            end
        end
    end
end

local function make_record(inc, spec)
    if spec.wanted then
        local male, person, truth, face = from_file(inc, spec)
        if person then return male, person, truth, face end
    end
    local male = spec.male
    if male == nil then male = math.random() < .5 end
    local secret = spec.secret or (spec.wanted and 'warrant') or 'clean'
    local person, truth
    for _ = 1, 6 do -- a name already on file keeps its own story, or already in this call: try another
        local p = Generator.person(male, secret)
        if spec.home then p.address = home_of(inc, spec) end
        if spec.family then
            inc.surname = inc.surname or p.last
            p.last = inc.surname
        end
        if type(spec.age) == 'table' then -- (their ID says what the story says: a teenager is a teenager)
            p.dob = ('%02d/%02d/%d'):format(math.random(1, 12), math.random(1, 28),
                os.date('*t').year - math.random(spec.age[1], spec.age[2] or spec.age[1]))
        end
        if spec.demeanor then p.truth.demeanor = spec.demeanor end
        if spec.flags then p.flags = spec.flags end
        if spec.warrant then p.warrant = spec.warrant end
        if name_free(inc, p) then
            person, truth = Db.createPerson(p)
            if truth.secret == secret then break end
        end
    end
    if not person then person, truth = Db.createPerson(Generator.person(male, secret)) end -- (ponytail: 6 clashes in a row)
    use_name(inc, person)
    return male, person, truth
end

-- Server-made entities exist at once but get a net id once a game near them has made them: wait for it.
local Made = {} -- [net] = true: every person, car and prop a call made, while it's in the world (after the call too)
local function net_of(ent)
    local deadline = GetGameTimer() + 5000
    while (ent == 0 or not DoesEntityExist(ent) or NetworkGetNetworkIdFromEntity(ent) == 0) and GetGameTimer() < deadline do Wait(50) end
    local net = ent ~= 0 and DoesEntityExist(ent) and NetworkGetNetworkIdFromEntity(ent) or 0
    if net ~= 0 then Made[net] = true end
    return net ~= 0 and net or nil
end
AddEventHandler('entityRemoved', function(ent) Made[NetworkGetNetworkIdFromEntity(ent)] = nil end)

local function copy(t) local o = {} for k, v in pairs(t or {}) do o[k] = v end return o end

-- A point's heading: vector4s have one (vector3s don't, and asking one for .w is an error).
local function heading_of(at)
    if type(at) == 'vector4' then return at.w end
    return type(at) == 'table' and at.w or nil
end

function Callouts.send_clues(inc)
    local list = {}
    for _, cl in ipairs(inc.clue_list) do
        local on = cl.spec.on and (inc.people[cl.spec.on] or inc.vehicles[cl.spec.on])
        if not cl.hidden and not cl.cleared and not (on and not on.net) then -- (on someone not made yet: later = true)
            local car = on and inc.vehicles[cl.spec.on]
            list[#list + 1] = { key = cl.key, label = cl.spec.label, at = not on and point(inc, cl.spec.at) or nil, on = on and on.net or nil,
                                range = car and 3.2 or cl.spec.drag and 2.4 or 1.6, glow = cl.net or (car and car.net) or nil,
                                drag = cl.spec.drag and cl.net and true or nil, spikes = cl.spec.spikes }
        end
    end
    for src in pairs(inc.responders) do
        TriggerClientEvent('c3r:callout:clues', src, inc.id, list)
        TriggerClientEvent('c3r:callout:lane', src, inc.id, inc.lane)
        TriggerClientEvent('c3r:callout:road', src, inc.id, inc.road)
    end
end

-- Who everyone is: their records (a real person, the story's truth, what they carry) and the cars' papers. Made once,
-- when the first unit gets close: what a story knows about someone doesn't depend on where the officers are.
-- Ambient traffic on or right by the spot a call's car is about to be made on: gone first, with whoever's in it, or the
-- two get stuck on each other. Never a car with a player in it, one in a traffic stop, or anything a script made.
local CLEAR_TRAFFIC = 15.0 -- m round the spot
local function clear_traffic(at)
    local here = vector3(at.x, at.y, at.z)
    for _, veh in ipairs(GetAllVehicles()) do
        if AMBIENT[GetEntityPopulationType(veh)] and #(GetEntityCoords(veh) - here) < CLEAR_TRAFFIC then clear_vehicle(veh) end
    end
end

local function records(inc)
    for _, p in ipairs(inc.people_list) do
        if inc.state ~= 'open' then return end
        local spec = p.spec
        local male, person, truth, face = make_record(inc, spec)
        local items = spec.items or Generator.items(truth.secret)
        local o = { role = 'pedestrian', part = spec.label, person = person, truth = truth, items = items,
                    answers = {}, facts = copy(spec.facts), callout = inc.id, key = p.key,
                    extra = { questions = spec.questions, lines = spec.lines } }
        o.pockets = Generator.some(Data.pockets, math.random(1, 3))
        for _, item in ipairs(spec.pockets or {}) do table.insert(o.pockets, 1, item) end -- (theirs, not evidence)
        for _, item in ipairs(items) do table.insert(o.pockets, 1, item) end
        p.o, p.male, p.inc, p.face = o, male, inc, face
    end
    for _, v in ipairs(inc.vehicle_list) do
        if inc.state ~= 'open' then return end
        local spec = v.spec
        local owner = spec.owner and inc.people[spec.owner] and inc.people[spec.owner].o.person
        owner = owner or Db.createPerson(Generator.person(math.random() < .5, 'clean'))
        local plate
        repeat -- a plate nobody has
            plate = ('%d%s%03d'):format(math.random(1, 9), string.char(math.random(65, 90), math.random(65, 90), math.random(65, 90)),
                math.random(0, 999))
        until not Db.findVehicle(plate)
        local rec = Generator.vehicle(plate, { make = spec.make, model = spec.name, color = spec.color },
            spec.stolen and 'stolen' or 'clean', owner and owner.id)
        rec.stolen = spec.stolen == true
        Db.createVehicle(rec)
        v.plate, v.registered = plate, owner
    end
end

-- Is any unit on the call within the build distance of that point?
local function in_range(inc, at, r)
    r = r or cfg().build or 300.0
    for src in pairs(inc.responders) do
        if #(pos(src) - vector3(at.x, at.y, at.z)) < r then return true end
    end
    return false
end

-- The people, cars and props, each made once a unit is near its own point: a game has to be close to a spot for the
-- server to make something there, and this way a point can be any distance from the call (round the corner, or
-- across town). Cancels the call if someone can't be made at all.
local function make_near(inc)
    local made = false
    for _, p in ipairs(inc.people_list) do
        if inc.state ~= 'open' then return end
        local at = point(inc, p.spec.at)
        if not p.ent and (not p.spec.later or p.brought) and in_range(inc, at) then
            local spec = p.spec
            local models = spec.model and { spec.model } or (p.male and MODELS.male or MODELS.female)
            local ent = CreatePed(4, p.face and p.face.model or GetHashKey(models[math.random(#models)]), at.x, at.y, at.z, heading_of(at) or 0.0, true, true)
            local net = net_of(ent)
            if inc.state ~= 'open' then if ent ~= 0 then DeleteEntity(ent) end return end
            if not net then
                print(('[c3r] callout %s: could not make "%s" (no game near that point?)'):format(inc.def.id, p.key))
                if ent ~= 0 and DoesEntityExist(ent) then DeleteEntity(ent) end
                return Callouts.cancel(inc)
            end
            SetEntityOrphanMode(ent, 2) -- (kept while the call is open, whoever's game it moves to)
            if p.face and p.face.look then Dress(ent, p.face.look) end
            p.ent, p.net, p.o.net = ent, net, net
            ByNet[net] = p
            BindSubject(net, p.o.person, nil, p.o.items, p.o.truth)
            if spec.reach then Entity(ent).state:set('c3r_reach', spec.reach, true) end -- (every game: E reaches them from there)
            if (spec.injured or spec.dead) and not p.treated then -- (every game: someone down, for first aid and paramedics)
                p.down = true
                Entity(ent).state:set('c3r_down', true, true)
                if spec.vitals then Entity(ent).state:set('c3r_vitals', spec.vitals, true) end
                if spec.conditions or spec.injuries then Ems.admit(net, spec.conditions or spec.injuries, spec.vitals, spec.arrest) end
            end
            Entity(ent).state:set('c3r_person', true, true) -- (a call's person: client/stop.lua lets a medic talk to them)
            made = true
        end
    end
    for _, v in ipairs(inc.vehicle_list) do
        if inc.state ~= 'open' then return end
        local at = point(inc, v.spec.at)
        if not v.ent and (not v.spec.later or v.brought) and in_range(inc, at) then
            clear_traffic(at)
            local ent = CreateVehicleServerSetter(GetHashKey(v.spec.model), 'automobile', at.x, at.y, at.z, heading_of(at) or 0.0)
            local net = net_of(ent)
            if not net then
                print(('[c3r] callout %s: could not make vehicle "%s" (%s)'):format(inc.def.id, v.key, v.spec.model))
                return Callouts.cancel(inc)
            end
            SetEntityOrphanMode(ent, 2)
            SetVehicleNumberPlateText(ent, v.plate)
            Entity(ent).state:set('c3r_callout', true, true) -- (a callout's car: a radio tow can take it, script-made or not)
            v.ent, v.net = ent, net
            made = true
        end
    end
    for _, cl in ipairs(inc.clue_list) do
        if inc.state ~= 'open' then return end
        local prop = cl.spec.prop
        if prop and not cl.spec.on and not cl.tried then
            local at = point(inc, cl.spec.at)
            if in_range(inc, at) then
                cl.tried = true
                cl.ent = CreateObjectNoOffset(GetHashKey(prop), at.x, at.y, at.z, true, true, false)
                cl.net = cl.ent ~= 0 and net_of(cl.ent) or nil
                if cl.net then SetEntityOrphanMode(cl.ent, 2)
                else print(('[c3r] callout %s: no prop "%s" for clue "%s" (the marker still shows it)'):format(inc.def.id, prop, cl.key)) end
                local sc = cl.spec.scatter
                for _ = 1, sc and sc.count or 0 do
                    local r, a = math.random() * sc.radius, math.random() * 6.283
                    local ent = CreateObjectNoOffset(GetHashKey(sc.model), at.x + r * math.cos(a), at.y + r * math.sin(a), at.z, true, true, false)
                    local net = ent ~= 0 and net_of(ent) or nil
                    if net then
                        SetEntityOrphanMode(ent, 2)
                        cl.bits = cl.bits or {}
                        cl.bits[#cl.bits + 1] = { ent = ent, net = net }
                    end
                end
                made = true
            end
        end
    end
    if made and inc.built then
        Callouts.send_clues(inc)
        Callouts.refresh(inc) -- (the map's blips can follow them now)
    end
end

local function build(inc)
    inc.building = true
    records(inc)
    if inc.state ~= 'open' then return end
    make_near(inc)
    if inc.state ~= 'open' then return end
    inc.built, inc.building = true, false
    log('callout %d: scene built (%d people)', inc.id, #inc.people_list)
    fire(inc, 'build')
    Callouts.send_clues(inc)
    Callouts.refresh(inc)
end

-- Someone on a 'drive': there, or out of time, they get out, wherever that is ('get_out' again every few seconds: their
-- game can change on the way). Out of the car, 'parked' fires and they're the call's again.
local function drive_on(inc, p)
    local task = p.task
    if task and task.name == 'drive' and task.args.at then -- (no point: they just keep going)
        local at, in_car = task.args.at, GetVehiclePedIsIn(p.ent, false) ~= 0
        p.drive_left = p.drive_left - 1
        if p.drive_left <= 0 or (in_car and #(GetEntityCoords(p.ent) - vector3(at.x, at.y, at.z)) < (task.args.stay and 5.0 or 10.0)) then
            p.task = nil
            if task.args.stay and in_car then -- (pulled up at the wheel: foot on the brake, on whichever game has them)
                p.task = { name = 'halt' }
                local owner = NetworkGetEntityOwner(p.ent)
                if owner and owner > 0 then TriggerClientEvent('c3r:callout:task', owner, p.net, 'halt') end
                return fire(inc, 'parked', p.key)
            end
            p.parking = 0
        end
    end
    if not p.parking then return end
    if GetVehiclePedIsIn(p.ent, false) == 0 then
        p.parking, p.owner = nil, nil -- (keep_up gives them their scene back)
        return fire(inc, 'parked', p.key)
    end
    local owner = NetworkGetEntityOwner(p.ent)
    if p.parking % 5 == 0 and owner and owner > 0 then TriggerClientEvent('c3r:callout:task', owner, p.net, 'get_out') end
    p.parking = p.parking + 1
end

-- Each person's AI runs on whichever game owns them: tell that game what they're doing, again whenever it changes
-- hands. Not while an officer is talking to them (the stop runs them then).
local function keep_up(inc)
    for _, p in ipairs(inc.people_list) do
        if p.ent and DoesEntityExist(p.ent) then -- ('dead' fires once a death; a ped just made reads 0: seen alive first)
            local health = GetEntityHealth(p.ent)
            if health > 100 then p.alive, p.dead = true, nil -- (CPR, or paramedics, can bring them back)
            elseif p.alive and not p.dead then
                p.dead, p.fighting, p.down = true, nil, true
                Entity(p.ent).state:set('c3r_down', true, true) -- (a casualty on every game: paramedics and the coroner see to them)
                fire(inc, 'dead', p.key)
                if inc.state ~= 'open' then return end
            end
        end
        local free = p.ent and not p.in_contact and not p.dead and DoesEntityExist(p.ent) and not (p.o and p.o.cuffed) -- (in cuffs: the officer's now)
        if free then
            drive_on(inc, p)
            if inc.state ~= 'open' then return end
            free = DoesEntityExist(p.ent) -- ('parked' can have taken them away)
            -- (lwk_taser hits by state bag: no stun for their game to see)
            if free and p.fighting and not p.barbed and Entity(p.ent).state.taserBarbs then
                p.barbed = true
                fire(inc, 'stunned', p.key)
                if inc.state ~= 'open' then return end
            end
        end
        -- (a fare's being got into a taxi by whichever game: their scene would stop them getting in)
        if free and not p.fare and (GetVehiclePedIsIn(p.ent, false) == 0 or (p.task and (p.task.name == 'drive' or p.task.name == 'halt'))) then
            local owner = NetworkGetEntityOwner(p.ent)
            local car = p.spec.seated and inc.vehicles[p.spec.seated]
            if owner and owner > 0 and owner ~= p.owner and (not car or car.net) then -- (their car's made after them)
                p.owner = owner
                TriggerClientEvent('c3r:callout:apply', owner, { net = p.net, scene = p.spec.scene, task = p.task, weapon = p.spec.weapon,
                    place = not p.placed, heading = heading_of(point(inc, p.spec.at)), down = p.down, dead = p.spec.dead,
                    seat = not p.placed and car and car.net or nil })
                p.placed = true
            end
        elseif p.ent and not p.gone and not DoesEntityExist(p.ent) then
            p.gone = true
            fire(inc, 'gone', p.key)
        end
    end
    for _, cl in ipairs(inc.clue_list) do
        if cl.net and DoesEntityExist(cl.ent) then
            local owner = NetworkGetEntityOwner(cl.ent)
            if owner and owner > 0 and owner ~= cl.owner then
                cl.owner = owner
                TriggerClientEvent('c3r:callout:apply', owner, { net = cl.net, prop = true, place = not cl.cleared })
            end
        end
        for _, b in ipairs(cl.bits or {}) do
            local owner = DoesEntityExist(b.ent) and NetworkGetEntityOwner(b.ent)
            if owner and owner > 0 and owner ~= b.owner then
                b.owner = owner
                TriggerClientEvent('c3r:callout:apply', owner, { net = b.net, prop = true, place = true })
            end
        end
    end
    for _, v in ipairs(inc.vehicle_list) do
        if v.ent and DoesEntityExist(v.ent) then
            local owner = NetworkGetEntityOwner(v.ent)
            if owner and owner > 0 and owner ~= v.owner then
                v.owner = owner
                TriggerClientEvent('c3r:callout:apply', owner, { net = v.net, vehicle = true, paint = v.spec.paint, plate = v.plate,
                    locked = v.spec.locked ~= false, place = not v.placed, damage = v.spec.damage })
                v.placed = true
            end
        elseif v.ent and not v.towed then -- (a tow that couldn't load it removes it, and so can an admin)
            v.towed = true
            fire(inc, 'towed', v.key)
            if inc.state ~= 'open' then return end
        end
    end
end

-- ─── crowds (c:crowd) ─────────────────────────────────────────────────────────

local CROWD_MODELS = { MODELS.male, MODELS.female }

local function crowd_spot(mid, radius)
    local r, a = math.sqrt(math.random()) * radius, math.random() * 6.283
    return vector3(mid.x + r * math.cos(a), mid.y + r * math.sin(a), mid.z)
end

-- Each second: anyone whose time is up walks off, anyone an officer has stopped is theirs now, the rest are told (again,
-- on a new game) to walk about the area; then it's topped up: all at once the first time, then a couple at a time,
-- walking in from an entrance.
local function crowd_on(inc, now)
    for _, cr in pairs(inc.crowds or {}) do
        local spec = cr.spec
        local mid, radius = point(inc, spec.at), spec.radius or 20.0
        for i = #cr.peds, 1, -1 do
            local w = cr.peds[i]
            local done = not DoesEntityExist(w.ent) or Subject(w.net) ~= nil -- (stopped: the stop's, then the game's)
            if not done and now >= w.leave then
                local owner = NetworkGetEntityOwner(w.ent)
                if owner and owner > 0 then TriggerClientEvent('c3r:callout:task', owner, w.net, 'wander') end
                done = true
            end
            if done then
                if DoesEntityExist(w.ent) then SetEntityOrphanMode(w.ent, 0) end
                table.remove(cr.peds, i)
            else
                local owner = NetworkGetEntityOwner(w.ent)
                if owner and owner > 0 and owner ~= w.owner then
                    w.owner = owner
                    TriggerClientEvent('c3r:callout:task', owner, w.net, 'crowd', { x = mid.x, y = mid.y, z = mid.z, r = radius, place = not w.placed })
                    w.placed = true
                end
            end
        end
        if not cr.scattered and in_range(inc, mid, spec.near or 120.0) then
            local entries = {}
            for _, e in ipairs(spec.entries or {}) do if inc.loc.points and inc.loc.points[e] then entries[#entries + 1] = e end end
            local want = math.min(spec.count or 30, CROWD_MAX)
            local stay = spec.stay or { 60, 240 }
            local first = not cr.filled
            for _ = 1, first and want - #cr.peds or math.min(want - #cr.peds, 2) do
                local at = (not first and entries[1]) and point(inc, entries[math.random(#entries)]) or crowd_spot(mid, radius)
                local models = CROWD_MODELS[math.random(2)]
                local ent = CreatePed(4, GetHashKey(models[math.random(#models)]), at.x, at.y, at.z, math.random() * 360.0, true, true)
                local net = net_of(ent)
                if net and Subject(net) then UnbindSubject(net) end -- (a net id someone's ped had: not them)
                if inc.state ~= 'open' or cr.scattered or not net then
                    if ent ~= 0 and DoesEntityExist(ent) then DeleteEntity(ent) end
                    if inc.state ~= 'open' or cr.scattered then return end
                else
                    SetEntityOrphanMode(ent, 2)
                    -- (the first lot leave at any time up to the longest stay, so they don't all go together)
                    cr.peds[#cr.peds + 1] = { ent = ent, net = net, leave = now + math.random(first and 10 or stay[1], stay[2]) }
                end
            end
            cr.filled = true
        end
    end
end

-- The call's over: people not under arrest walk off and are left to the game; props go; nobody is the call's any more.
local function clean(inc)
    for _, cr in pairs(inc.crowds or {}) do -- (the crowd goes home)
        for _, w in ipairs(cr.peds) do
            if DoesEntityExist(w.ent) then
                SetEntityOrphanMode(w.ent, 0)
                local owner = NetworkGetEntityOwner(w.ent)
                if owner and owner > 0 then TriggerClientEvent('c3r:callout:task', owner, w.net, 'wander') end
            end
        end
        cr.peds, cr.scattered = {}, true
    end
    for _, p in ipairs(inc.people_list) do
        if p.net then
            ByNet[p.net] = nil
            if p.ent and DoesEntityExist(p.ent) then
                -- (a prisoner is kept until they're booked or transported; anyone else is the game's to tidy away)
                SetEntityOrphanMode(p.ent, (p.o and p.o.cuffed) and 2 or 0)
                -- (not someone an officer's still talking to, or has in cuffs: they're that officer's to finish with; nor
                -- anyone down, or in a car: an ambulance's patient, unless it's their own that they were told to drive.
                -- Their game now: an officer just letting them go leaves no p.owner)
                if p.patient then Entity(p.ent).state:set('c3r_patient', false, true) end
                if p.fare then Entity(p.ent).state:set('c3r_taxi', false, true) end
                if p.spec.reach then Entity(p.ent).state:set('c3r_reach', nil, true) end
                local owner = NetworkGetEntityOwner(p.ent)
                if not (p.o and p.o.cuffed) and not p.in_contact and not p.down and not p.dead and not p.hospital and owner and owner > 0
                    and (GetVehiclePedIsIn(p.ent, false) == 0 or p.drive_left) then
                    TriggerClientEvent('c3r:callout:task', owner, p.net, 'wander', nil, nil, p.spec.weapon)
                end
            end
            local net = p.net
            SetTimeout(120000, function() UnbindSubject(net) end)
        end
    end
    -- ponytail: someone still down stays a casualty (c3r_down) after the call, so paramedics can still take them; if
    -- they're patched up where they lie after it, nothing clears it. Clear it here if that ever matters.
    for _, v in ipairs(inc.vehicle_list) do
        if v.ent and DoesEntityExist(v.ent) then SetEntityOrphanMode(v.ent, 0) end -- (stays parked: the game tidies it up)
    end
    for _, cl in ipairs(inc.clue_list) do
        if cl.ent and cl.ent ~= 0 and DoesEntityExist(cl.ent) then DeleteEntity(cl.ent) end
        for _, b in ipairs(cl.bits or {}) do if DoesEntityExist(b.ent) then DeleteEntity(b.ent) end end
    end
end

local function close(inc, state)
    inc.state = state
    Open[inc.id] = nil
    for src in pairs(inc.responders) do if OnCall[src] == inc then OnCall[src] = nil end end
    if inc.built or inc.building then clean(inc) end
    board()
end

-- ─── stops.lua: talking to callout people ─────────────────────────────────────

-- The callout person with this ped net id (on an open call), or nil.
function Callouts.person(net)
    local p = ByNet[net]
    return p and p.inc.state == 'open' and p or nil
end

-- Made by a call (a person, car or prop, open or left behind): /fdp and /fdv may remove it (stops.lua).
function Callouts.owns(net) return Made[net] == true or ByNet[net] ~= nil end

-- An officer started talking to them (s = their contact).
-- An officer beside someone who's shooting, telling them to drop it: the story decides ('hail', person, src).
function Callouts.hail(p, src) fire(p.inc, 'hail', p.key, src) end

function Callouts.contact(s, p)
    p.in_contact = s.src
    if p.task and (p.task.name == 'drive' or p.task.name == 'halt') then p.task = nil end -- (pulled over, or caught at the car: the stop has them)
    -- (carrying: put it down to talk. The task stays: when the talking's over, keep_up gives it back)
    if p.task and p.task.name == 'carry' and p.owner then TriggerClientEvent('c3r:callout:task', p.owner, p.net, 'put_down') end
    p.parking = nil
    fire(p.inc, 'contact', p.key, s.src)
end

-- After anything the officer did with them: facts they gave away, then the action itself.
function Callouts.acted(s, o, action, arg, before)
    local p = ByNet[o.net]
    if not p or p.inc.state ~= 'open' then return end
    local changed = {} -- (collected first: a handler may add facts to this person while they fire)
    for k, v in pairs(o.facts) do
        if before[k] ~= v then changed[#changed + 1] = { k, v } end
    end
    for _, f in ipairs(changed) do fire(p.inc, 'fact', p.key, f[1], f[2], s.src) end
    fire(p.inc, 'act', p.key, action, arg, s.src)
end

-- The officer's done talking to them (walked off, let them go, took them in): back to the call's hands.
function Callouts.contact_ended(s, outcome)
    for net in pairs(s.occ) do
        local p = ByNet[net]
        if p then
            p.in_contact, p.owner = nil, nil -- (keep_up gives their task back to whoever owns them)
            -- (caught: done running. Given up and let go: their hands can come down)
            if outcome ~= 'fled' and p.task and (p.task.name == 'flee' or p.task.name == 'surrender') then p.task = nil end
            fire(p.inc, 'contact_ended', p.key, outcome, s.src)
        end
    end
end

-- The callout an officer named: its id or its file's name (example, _example, domestic...). -> def | nil
function Callouts.find(name)
    name = type(name) == 'string' and name:lower():gsub('%.lua$', '') or ''
    for _, def in ipairs(DefList) do
        local file = def.file and def.file:match('([^/]+)%.lua$')
        if def.id:lower() == name or file == name or (file and file:gsub('^_', '') == name) then return def end
    end
end

-- A new call near an officer (near = src), or near anyone on duty. only = one callout (by name, even one switched
-- off: someone asked for it), and then the nearest free location if none is within the usual distances.
-- -> incident | nil, reason
-- A story with needs = { points } plays only at locations that have them (optional ones can be skipped in /c3rplace).
local function fits(story, loc)
    for _, name in ipairs(story.needs or {}) do
        if not (loc.points and loc.points[name]) then return false end
    end
    return true
end

-- Can this location play that story, or (no story) any of them?
local function playable(def, loc, story)
    for _, s in ipairs(story and { story } or def.story_list) do
        if fits(s, loc) then return true end
    end
    return false
end

-- Has any of these units taken this callout lately (or, given a story, that story of it)?
local function took_lately(officers, def, story)
    for _, src in ipairs(officers) do
        for id, at in pairs(Recent[src] and Recent[src][def.id] or {}) do
            if os.time() - at < (cfg().recent or 3600) and (not story or id == story.id) then return true end
        end
    end
    return false
end

-- The ones nobody here took lately, or all of them if there are none. test(x): did they take x?
local function untaken(list, test)
    local out = {}
    for _, x in ipairs(list) do
        if not test(x) then out[#out + 1] = x end
    end
    return out[1] and out or list
end

-- story: the id of one to ask for (/requestcall armed active). Not one of this callout's: any.
-- service: whose call it is ('police' | 'ambulance'): near's own, if near is given.
function Callouts.create(near, only, story, service)
    local c = cfg()
    service = (near and ServiceOf(near)) or service or 'police'
    local officers = near and { near } or on_duty_players(service)
    if not officers[1] then return nil, 'nobody_on_duty' end
    local used, taken = {}, {}
    for _, inc in pairs(Open) do
        used[inc.def.id .. ':' .. inc.loc_index] = true
        taken[#taken + 1] = inc.loc.at
    end
    -- (two calls on one street, say a store robbery and an arrest warrant both on West Mirror Drive: never at once)
    local function crowded(at)
        for _, t in ipairs(taken) do if #(at - t) < (c.apart or 200.0) then return true end end
        return false
    end
    local options = {}
    for _, def in ipairs(DefList) do
        if (only and def == only) or (not only and def.enabled ~= false and (def.service or 'police') == service) then
            local locs, nearest, nearest_d = {}, nil, math.huge
            local wanted
            for _, s in ipairs(story and def.story_list or {}) do if s.id == story then wanted = s end end
            for i, l in ipairs(def.locations) do
                if not used[def.id .. ':' .. i] and (only or not crowded(l.at)) and playable(def, l, wanted) then
                    for _, src in ipairs(officers) do
                        local d = #(pos(src) - l.at)
                        if d < nearest_d then nearest, nearest_d = i, d end
                        if d >= (c.min_distance or 0) and d <= (c.max_distance or math.huge) then locs[#locs + 1] = i break end
                    end
                end
            end
            if not locs[1] and only and nearest then locs[1] = nearest end
            if locs[1] then options[#options + 1] = { def = def, locs = locs, weight = def.weight or 1 } end
        end
    end
    if not options[1] then return nil, 'no_callout' end
    local pick = weighted(untaken(options, function(o) return took_lately(officers, o.def) end))
    local def, li = pick.def, pick.locs[math.random(#pick.locs)]
    seq = seq + 1
    local chosen, can = nil, {}
    for _, s in ipairs(def.story_list) do
        if s.id == story then chosen = s end
        if fits(s, def.locations[li]) then can[#can + 1] = s end
    end
    chosen = chosen or weighted(untaken(can, function(s) return took_lately(officers, def, s) end))
    local inc = { id = seq, def = def, loc = def.locations[li], loc_index = li, story = chosen,
                  report = def.reports[math.random(#def.reports)], objectives = { list = {}, by = {} }, responders = {},
                  people = {}, people_list = {}, vehicles = {}, vehicle_list = {}, clues = {}, clue_list = {},
                  facts = {}, handlers = {}, state = 'open', created = os.time() }
    inc.c = setmetatable({ inc = inc }, C)
    Open[inc.id] = inc
    local ok, err = pcall(inc.story.setup, inc.c)
    if not ok then
        print(('[c3r] callout %s (%s) setup: %s'):format(def.id, tostring(inc.story.id), tostring(err)))
        close(inc, 'gone')
        return nil, 'no_callout'
    end
    log('callout %d: %s (%s) at %s', inc.id, def.id, tostring(inc.story.id), inc.loc.street)
    offer(inc)
    return inc
end

function Callouts.of(src) return OnCall[src] end -- the call they're on, if any

function Callouts.open_list() local l = {} for _, inc in pairs(Open) do l[#l + 1] = inc end return l end

-- Respond: to call id, or (nil) the nearest open one. -> true | nil, reason
function Callouts.respond(src, id)
    if not IsOnDuty(src) then return nil, 'off_duty' end
    if OnCall[src] then return nil, 'already_on_call' end
    local inc = id and Open[id]
    if not id then
        local best
        for _, x in pairs(Open) do
            local d = #(pos(src) - x.loc.at)
            if (x.def.service or 'police') == ServiceOf(src) and (not best or d < best) then inc, best = x, d end
        end
    end
    if not inc or inc.state ~= 'open' then return nil, 'no_callout' end
    inc.responders[src] = {}
    OnCall[src] = inc
    Recent[src] = Recent[src] or {}
    Recent[src][inc.def.id] = Recent[src][inc.def.id] or {}
    Recent[src][inc.def.id][inc.story.id] = os.time()
    TriggerEvent('c3r:calloutAccepted', src, record(inc))
    local r = record(inc)
    r.waypoint = inc.waypoint -- (moved on from the call's spot: c:waypoint)
    TriggerClientEvent('c3r:callout:joined', src, r)
    Callouts.refresh(inc)
    if inc.built then Callouts.send_clues(inc) end
    board()
    return true
end

-- Done: completed for every unit on it.
function Callouts.finish(inc, summary)
    if inc.state ~= 'open' then return end
    for src in pairs(inc.responders) do
        if summary then TriggerEvent('c3r:note', src, summary) end
        TriggerEvent('c3r:calloutEnded', src, true)
        TriggerClientEvent('c3r:callout:ended', src, true, summary)
    end
    close(inc, 'done')
end

-- Called off (the last unit left, the time limit, a broken story): not completed.
function Callouts.cancel(inc)
    if inc.state ~= 'open' then return end
    for src in pairs(inc.responders) do
        TriggerEvent('c3r:calloutEnded', src, false)
        TriggerClientEvent('c3r:callout:ended', src, false)
    end
    close(inc, 'gone')
end

-- One unit off the call (cleared, X, off duty, gone). The last one off cancels it.
function Callouts.leave(src)
    local inc = OnCall[src]
    if not inc then return nil, 'not_on_call' end
    OnCall[src] = nil
    inc.responders[src] = nil
    TriggerEvent('c3r:calloutEnded', src, false)
    TriggerClientEvent('c3r:callout:ended', src, false)
    if not next(inc.responders) then
        log('callout %d: last unit left', inc.id)
        Callouts.cancel(inc)
    else
        fire(inc, 'leave', src)
        Callouts.refresh(inc)
        board()
    end
    return true
end

-- Once a second: new calls, arrivals, calls nobody took, the time limit.
function Callouts.tick(now)
    now = now or os.time()
    local c = cfg()
    if c.enabled ~= false and DefList[1] then
        local every = c.every or { 240, 480 }
        for _, service in ipairs({ 'police', 'ambulance' }) do -- (each its own clock and its own max_open)
            next_at[service] = next_at[service] or now + math.random(every[1], every[2])
            local open = 0
            for _, inc in pairs(Open) do if (inc.def.service or 'police') == service then open = open + 1 end end
            if now >= next_at[service] and open < (c.max_open or 2) then
                next_at[service] = now + math.random(every[1], every[2])
                Callouts.create(nil, nil, nil, service)
            end
        end
    end
    for _, inc in pairs(Open) do
        if not next(inc.responders) and now - inc.created > (c.expire or 300) then
            log('callout %d: nobody took it', inc.id)
            close(inc, 'gone')
        elseif now - inc.created > (inc.def.max_minutes or c.max_minutes or 30) * 60 then
            log('callout %d: time limit', inc.id)
            Callouts.cancel(inc)
        else
            if not inc.built and not inc.building then
                for src in pairs(inc.responders) do
                    if #(pos(src) - inc.loc.at) < (c.build or 300.0) then
                        CreateThread(function()
                            local ok, err = pcall(build, inc)
                            if not ok then
                                print(('[c3r] callout %s (%s) build: %s'):format(inc.def.id, tostring(inc.story.id), tostring(err)))
                                Callouts.cancel(inc)
                            end
                        end)
                        break
                    end
                end
            end
            if inc.built then
                keep_up(inc)
                if not inc.making and inc.state == 'open' then -- (the rest of the scene, as units get near it)
                    inc.making = true
                    CreateThread(function()
                        local ok, err = pcall(make_near, inc)
                        inc.making = false
                        if not ok then
                            print(('[c3r] callout %s (%s) build: %s'):format(inc.def.id, tostring(inc.story.id), tostring(err)))
                            Callouts.cancel(inc)
                        end
                    end)
                end
                if inc.crowds and not inc.crowding and inc.state == 'open' then
                    inc.crowding = true
                    CreateThread(function()
                        local ok, err = pcall(crowd_on, inc, now)
                        inc.crowding = false
                        if not ok then
                            print(('[c3r] callout %s (%s) crowd: %s'):format(inc.def.id, tostring(inc.story.id), tostring(err)))
                            Callouts.cancel(inc)
                        end
                    end)
                end
            end
            for src, r in pairs(inc.state == 'open' and inc.responders or {}) do -- (someone dying can have ended the call)
                if not r.arrived and #(pos(src) - inc.loc.at) < (c.arrive or 40.0) then
                    r.arrived = now + src / 1e6 -- (when, and a tie-break: the order units pick objectives in)
                    TriggerEvent('c3r:calloutArrived', src)
                    fire(inc, 'arrive', src)
                    Callouts.refresh(inc)
                end
            end
            fire(inc, 'tick', now - inc.created)
        end
    end
end

local function loop()
    Callouts.tick()
    SetTimeout(1000, loop)
end
SetTimeout(1000, loop)

-- ─── the officers' games ──────────────────────────────────────────────────────

RegisterNetEvent('c3r:callout:respond', function(id)
    local src = source
    local ok, why = Callouts.respond(src, math.type(id) == 'integer' and id or nil)
    if not ok then TriggerClientEvent('c3r:callout:refused', src, why) end
end)

RegisterNetEvent('c3r:callout:leave', function() Callouts.leave(source) end)

-- A prisoner booked at a station or loaded into prisoner transport (the officer's game says who): if they're someone's
-- callout prisoner, that call's custody objective is done.
RegisterNetEvent('c3r:callout:custody', function(nets, how)
    local src = source
    if not IsOnDuty(src) or type(nets) ~= 'table' or #nets > 8 then return end
    for _, net in ipairs(nets) do
        local p = math.type(net) == 'integer' and Callouts.person(net)
        if p and p.o and p.o.cuffed and not p.taken then
            p.taken = how == 'booked' and 'booked' or 'transport'
            p.inc.c:done('custody:' .. p.key)
            fire(p.inc, 'custody', p.key, p.taken, src)
        end
    end
end)

-- Someone down (spec.injured) seen to, by a unit on their call near them: first aid from the medical wheel ('vitals',
-- 'pressure', 'cpr'), or paramedics ('hospital': in the back of the ambulance; 'treated': patched up where they lay).
-- A unit on the call has a gun on someone on it, within the PA's range (their game saw it): 'aimed' (person, src).
RegisterNetEvent('c3r:callout:aimed', function(net)
    local src = source
    local p = math.type(net) == 'integer' and Callouts.person(net)
    if not (p and OnCall[src] == p.inc and p.ent and DoesEntityExist(p.ent)) or #(pos(src) - GetEntityCoords(p.ent)) > Config.PaRange then return end
    fire(p.inc, 'aimed', p.key, src)
end)

-- Someone shooting really has fired (their game saw it): 'fired', once.
RegisterNetEvent('c3r:callout:fired', function(net)
    local p = math.type(net) == 'integer' and Callouts.person(net)
    if not (p and p.fighting and not p.fired and p.ent and NetworkGetEntityOwner(p.ent) == source) then return end
    p.fired = true
    fire(p.inc, 'fired', p.key)
end)

-- Something on a call let go of (spec.drag): moved a couple of metres, and off the road? -> 'dragged' (clue, clear, src).
-- at: where, from the game that let go of it (the server's copy of something just put down is behind).
RegisterNetEvent('c3r:callout:dragged', function(id, key, off_road, at)
    local src = source
    local inc = OnCall[src]
    local cl = inc and inc.id == id and type(key) == 'string' and inc.clues[key]
    if not cl or not cl.spec.drag or cl.cleared or not cl.ent or not DoesEntityExist(cl.ent) then return end
    if type(at) ~= 'vector3' and type(at) ~= 'table' then return end
    at = vector3(at.x, at.y, at.z)
    local from = point(inc, cl.spec.at)
    if #(pos(src) - at) > 8.0 then return end
    fire(inc, 'dragged', key, off_road == true and #(at - vector3(from.x, from.y, from.z)) > 2.0, src)
end)

-- Someone in a 'brawl' has been tased (their own game sees it, whoever fired): -> 'stunned' (person)
RegisterNetEvent('c3r:callout:stunned', function(net)
    local p = math.type(net) == 'integer' and Callouts.person(net)
    if p and p.fighting and NetworkGetEntityOwner(p.ent) == source then fire(p.inc, 'stunned', p.key) end
end)

-- A backup unit has finished its job (client/backup.lua), at the call: -> 'service' (kind, src)
RegisterNetEvent('c3r:callout:service', function(kind, at)
    local src = source
    local inc = OnCall[src]
    if not inc or type(kind) ~= 'string' or (type(at) ~= 'vector3' and type(at) ~= 'table') or #(at - vector3(inc.loc.at.x, inc.loc.at.y, inc.loc.at.z)) > 100.0 then return end
    fire(inc, 'service', kind, src)
end)

-- A call's car on the back of a tow truck (the truck takes it away after): -> 'towed' (vehicle, src)
RegisterNetEvent('c3r:tow:loaded', function(net)
    local src = source
    if not IsOnDuty(src) then return end
    for _, inc in pairs(Open) do
        for _, v in ipairs(inc.vehicle_list) do
            if v.net == net and not v.towed then
                v.towed = true
                return fire(inc, 'towed', v.key, src)
            end
        end
    end
end)

-- A tow truck for a call's car: on its way ('coming'), or not any more ('off': called off, or it couldn't get the car).
local function tow_news(net, stage, src)
    if not IsOnDuty(src) then return end
    for _, inc in pairs(Open) do
        for _, v in ipairs(inc.vehicle_list) do
            if v.net == net and not v.towed then return fire(inc, 'tow', v.key, stage, src) end
        end
    end
end
RegisterNetEvent('c3r:tow:coming', function(net) tow_news(net, 'coming', source) end)
RegisterNetEvent('c3r:tow:cancelled', function(net) tow_news(net, 'off', source) end)
RegisterNetEvent('c3r:tow:failed', function(net) tow_news(net, 'off', source) end)

-- A unit on a call looked up a plate (by the wheel, the radio or the MDT): if it's one of the call's cars, 'plate' (vehicle, src).
function Callouts.plate(plate, src)
    local inc = OnCall[src]
    for _, v in ipairs(inc and inc.vehicle_list or {}) do
        if v.plate == plate then return fire(inc, 'plate', v.key, src) end
    end
end

local AID = { vitals = true, pressure = true, cpr = true, narcan = true, hospital = true, treated = true, pronounced = true,
              stabilised = true, delivered = true } -- (the last two: a player medic, server/ems.lua)
function Callouts.aid(src, net, what)
    local p = math.type(net) == 'integer' and Callouts.person(net)
    if not (p and AID[what] and OnCall[src] == p.inc and p.ent and DoesEntityExist(p.ent)) then return end
    -- first aid: beside them. Paramedics: wherever the officer who called them has gone since (trusted, as backup is)
    if (what ~= 'hospital' and what ~= 'treated' and what ~= 'pronounced') and #(pos(src) - GetEntityCoords(p.ent)) > 5.0 then return end
    if (what == 'hospital' or what == 'treated') and p.down then
        p.down, p.treated = nil, what
        Entity(p.ent).state:set('c3r_down', false, true)
    end
    if what == 'hospital' then p.hospital = true end -- (going into the ambulance: the call's end doesn't send them wandering)
    fire(p.inc, 'aid', p.key, what, src)
end
RegisterNetEvent('c3r:callout:aid', function(net, what) Callouts.aid(source, net, what) end)

-- "E Inspect": a unit on the call, beside the evidence (checked here). The first look puts it on everyone's MDT.
RegisterNetEvent('c3r:callout:inspect', function(id, key)
    local src = source
    local inc = OnCall[src]
    local cl = inc and inc.id == id and type(key) == 'string' and inc.clues[key]
    if not cl or cl.hidden or not inc.built then return end
    local on = cl.spec.on and (inc.people[cl.spec.on] or inc.vehicles[cl.spec.on])
    local at = on and on.ent and GetEntityCoords(on.ent) or (cl.ent and cl.ent ~= 0 and GetEntityCoords(cl.ent)) or point(inc, cl.spec.at)
    if #(pos(src) - vector3(at.x, at.y, at.z)) > (on and inc.vehicles[cl.spec.on] and 5.0 or 3.0) then return end
    TriggerClientEvent('c3r:callout:found', src, cl.spec.label, cl.spec.text, cl.key)
    if cl.found then return end
    cl.found = src
    inc.c:note(('Evidence: %s. %s'):format(cl.spec.label, cl.spec.text))
    fire(inc, 'inspect', key, src)
    if cl.spec.drag and not cl.net and inc.state == 'open' then fire(inc, 'dragged', key, true, src) end -- (no prop came up: nothing to drag)
end)

-- /requestcall [callout] [story]: a new call now, near you, put out to everyone (instead of waiting for the next one).
-- Name one (its file: /requestcall domestic) for that one, none for any; and a story to test (/requestcall armed active).
RegisterCommand('requestcall', function(src, args)
    if src <= 0 then return end
    if not IsOnDuty(src) then return TriggerClientEvent('c3r:callout:refused', src, 'off_duty') end
    local only
    if args[1] then
        only = Callouts.find(args[1])
        if not only then
            local names = {}
            for _, d in ipairs(DefList) do names[#names + 1] = d.file and d.file:match('([^/]+)%.lua$'):gsub('^_', '') or d.id end
            return TriggerClientEvent('c3r:callout:refused', src, ('No callout "%s". Callouts: %s'):format(args[1], table.concat(names, ', ')))
        end
        if (only.service or 'police') ~= ServiceOf(src) then return TriggerClientEvent('c3r:callout:refused', src, only.name .. " isn't a call for your service.") end
    end
    local inc, why = Callouts.create(src, only, only and args[2])
    if not inc then TriggerClientEvent('c3r:callout:refused', src, only and why == 'no_callout' and (only.name .. ': every location is in use.') or why) end
end, false)

-- A game starting up (or c3r restarting on it): the calls open now.
RegisterNetEvent('c3r:callout:sync', function() board() end)

AddEventHandler('c3r:duty', function(src, on) if not on then Callouts.leave(src) end end)
AddEventHandler('playerDropped', function()
    Callouts.leave(source)
    Held[source], Recent[source] = nil, nil
end)

-- ─── /c3rplace: a new location for a callout, walked out in game ─────────────
-- An admin (the command.c3rconfig ace, as /c3rconfig) types /c3rplace <callout> [n]: their game walks them through the
-- callout's points (def.points), and the location is written into the callout's file (added to its locations, or
-- replacing location n) and used straight away.

local function admin(src) return src > 0 and IsPlayerAceAllowed(src, 'command.c3rconfig') end

-- The items of the Lua table whose '{' is at `open` in text: { { s, e } } (where each one's text is), and where it
-- closes. Strings and comments are skipped.
local function table_items(text, open)
    local i, n, depth, list, start, last = open + 1, #text, 0, {}, nil, open
    while i <= n do
        local ch = text:sub(i, i)
        if text:sub(i, i + 1) == '--' then
            local eq = text:match('^%-%-%[(=*)%[', i)
            if eq then i = (text:find(']' .. eq .. ']', i, true) or n) + #eq + 2
            else i = (text:find('\n', i, true) or n) + 1 end
        elseif ch == '"' or ch == "'" then
            if depth == 0 and not start then start = i end
            local j = i + 1
            while j <= n and text:sub(j, j) ~= ch do j = j + (text:sub(j, j) == '\\' and 2 or 1) end
            last, i = j, j + 1
        elseif ch:match('%s') then
            i = i + 1
        else
            if depth == 0 and ch == '}' then
                if start then list[#list + 1] = { s = start, e = last } end
                return list, i
            elseif depth == 0 and ch == ',' then
                if start then list[#list + 1] = { s = start, e = last } end
                start = nil
            else
                if depth == 0 and not start then start = i end
                if ch == '{' or ch == '(' or ch == '[' then depth = depth + 1
                elseif ch == '}' or ch == ')' or ch == ']' then depth = depth - 1 end
            end
            last, i = i, i + 1
        end
    end
end
Callouts.table_items = table_items

local function num(v) return type(v) == 'number' and v == v and math.abs(v) < 100000 end

-- data = { street, streets = { [name] = street }, points = { [name] = { x, y, z, h } } } from the admin's game -> the
-- location's Lua text, and the table. streets: the points on another street than the call's (a home round the corner).
local function location_of(def, data, indent)
    local pts, lines, streets, other = {}, {}, nil, {}
    for _, pt in ipairs(def.points) do
        local p = data.points[pt[1]]
        if p then -- (an optional one may have been skipped)
            pts[pt[1]] = vector4(p.x, p.y, p.z, p.h)
            lines[#lines + 1] = ('%s    %s = vector4(%.2f, %.2f, %.2f, %.1f),'):format(indent, pt[1], p.x, p.y, p.z, p.h)
        end
        local s = p and data.streets[pt[1]]
        if s and s ~= '' and s ~= data.street then
            streets = streets or {}
            streets[pt[1]] = s
            other[#other + 1] = ("%s = '%s'"):format(pt[1], s)
        end
    end
    local first = data.points[def.points[1][1]]
    local at = vector3(first.x, first.y, first.z) -- (the first point, the caller's: on scene within Config.Callouts.arrive m of it)
    local head = ("{ street = '%s', at = vector3(%.2f, %.2f, %.2f),%s points = {"):format(data.street, at.x, at.y, at.z,
        other[1] and (' streets = { ' .. table.concat(other, ', ') .. ' },') or '')
    return head .. '\n' .. table.concat(lines, '\n') .. '\n' .. indent .. '} }', { street = data.street, at = at, points = pts, streets = streets }
end

-- Their game walks them through def's points. -> true | nil, why
local function place(src, id, n)
    local def = Defs[id or '']
    if not def or not def.points or not def.file then return nil, 'no_callout' end
    n = tonumber(n)
    local points = {} -- (as a plain list, whole: name, what it is, 'car' or false, can be skipped)
    for i, pt in ipairs(def.points) do points[i] = { pt[1], pt[2], pt[3] or false, pt.optional == true } end
    TriggerClientEvent('c3r:place:start', src, { id = def.id, name = def.name, points = points,
        index = n and def.locations[n] and math.floor(n) or nil, count = #def.locations })
    return true
end

RegisterCommand('c3rplace', function(src, args)
    if not admin(src) then return end
    if not place(src, args[1], args[2]) then
        local ids = {}
        for _, d in ipairs(DefList) do if d.points and d.file then ids[#ids + 1] = d.id end end
        return TriggerClientEvent('c3r:place:msg', src, 'Usage: /c3rplace <callout> [location number]. Callouts: ' .. table.concat(ids, ', '))
    end
end, false)

RegisterNetEvent('c3r:place:save', function(id, index, data)
    local src = source
    local def = admin(src) and type(id) == 'string' and Defs[id]
    if not (def and def.points and def.file and type(data) == 'table' and type(data.points) == 'table') then return end
    for i, pt in ipairs(def.points) do
        local p = data.points[pt[1]]
        if (p ~= nil or i == 1 or not pt.optional) -- (only optional ones can be left out, never the scene itself)
            and (type(p) ~= 'table' or not (num(p.x) and num(p.y) and num(p.z) and num(p.h))) then
            return TriggerClientEvent('c3r:place:msg', src, 'Not saved: point ' .. pt[1] .. ' is missing.')
        end
    end
    local function clean_street(s) return (type(s) == 'string' and s or ''):gsub("[%c'\\]", ''):sub(1, 40) end
    data.street = clean_street(data.street)
    if data.street == '' then data.street = 'Unknown' end
    local streets = {}
    for _, pt in ipairs(def.points) do
        streets[pt[1]] = type(data.streets) == 'table' and clean_street(data.streets[pt[1]]) or nil
    end
    data.streets = streets
    local text = LoadResourceFile(def.resource or GetCurrentResourceName(), def.file)
    local at_id = text and (text:find("id = '" .. id .. "'", 1, true) or text:find('id = "' .. id .. '"', 1, true))
    local brace = text and select(2, text:find('locations%s*=%s*{', at_id or 1)) -- (where its '{' is)
    local list = brace and table_items(text, brace)
    if not list then return TriggerClientEvent('c3r:place:msg', src, 'Not saved: no locations = { ... } found in ' .. def.file) end
    local first = list[1] and text:sub(1, list[1].s - 1):match('\n([ \t]*)$')
    local indent = first or '        '
    local entry, loc = location_of(def, data, indent)
    if not playable(def, loc) then
        return TriggerClientEvent('c3r:place:msg', src, 'Not saved: too much was skipped, no story of this call can play there.')
    end
    index = math.type(index) == 'integer' and list[index] and index or nil
    if index then
        local it = list[index]
        text = text:sub(1, it.s - 1) .. entry .. text:sub(it.e + 1)
        def.locations[index] = loc
    else
        local at, sep = brace, ''
        if list[1] then
            local last = list[#list]
            local comma = text:match('^%s*(),', last.e + 1)
            if comma then at = comma else at, sep = last.e, ',' end
        end
        text = text:sub(1, at) .. sep .. '\n' .. indent .. entry .. ',' .. text:sub(at + 1)
        def.locations[#def.locations + 1] = loc
        index = #def.locations
    end
    if not load(text) then return TriggerClientEvent('c3r:place:msg', src, 'Not saved: the file would not load (nothing changed).') end
    SaveResourceFile(def.resource or GetCurrentResourceName(), def.file, text, -1)
    print(('[c3r] %s placed %s location %d (%s) with /c3rplace'):format(GetPlayerName(src) or src, id, index, data.street))
    TriggerClientEvent('c3r:place:saved', src, ('%s: location %d saved to %s, in use now.'):format(def.name, index, def.file), entry)
end)

-- ─── the contract (docs/contract.md) ──────────────────────────────────────────

-- The open calls, for the MDT's board. -> { { id, name, street, priority, units, joined (src is on it) } }
exports('openCalls', function(src)
    local list = {}
    for _, inc in pairs(Open) do
        if (inc.def.service or 'police') == (ServiceOf(src) or 'police') then -- (a medic's board: medical calls only)
            local r = record(inc)
            list[#list + 1] = { id = r.id, name = r.name, street = r.street, priority = r.priority, units = count(inc.responders),
                                joined = inc.responders[src] ~= nil }
        end
    end
    table.sort(list, function(a, b) return a.id < b.id end)
    return list
end)

-- Onto a call from the MDT. -> true | nil, reason
exports('joinCall', function(src, id) return Callouts.respond(src, id) end)

-- Offers on hold for an officer ("hold my call outs", /togglecalls). The state bag lets lwk_control's radio see it.
local function hold(src, held)
    Held[src] = held or nil
    Player(src).state:set('c3rCallsHeld', held == true, true)
end

exports('setCalloutOffers', function(src, on)
    src = tonumber(src)
    if not src then return nil, 'no_player' end
    hold(src, not on)
    return true
end)

-- /togglecalls: hold or resume your call offers (lwk_control's radio does the same by voice).
RegisterCommand('togglecalls', function(src)
    if src <= 0 then return end
    if not IsOnDuty(src) then return TriggerClientEvent('c3r:callout:refused', src, 'off_duty') end
    hold(src, not Held[src])
    TriggerClientEvent('c3r:callout:held', src, Held[src] == true)
end, false)

-- A new call now, near that officer, put out to everyone.
exports('offerCallout', function(src)
    src = tonumber(src)
    if not src or not IsOnDuty(src) then return nil, 'off_duty' end
    local inc, why = Callouts.create(src)
    return inc and true or nil, why
end)

-- Callout packs (lwk_calloutcreator and the packs it exports): a pack file run again after it's been saved. -> { ids } | nil, why
-- (false, not nil, on a refusal: a list starting with nil loses the reason on its way to another resource)
exports('loadCallout', function(res, file)
    local ids, why = Callouts.load(res, file)
    if ids then return ids end
    return false, why
end)

-- A pack's callout taken out (the creator deleted it). Never one of c3r's own. -> true | nil
exports('unloadCallout', function(id)
    local def = Defs[id or '']
    if not def or def.resource == GetCurrentResourceName() then return nil end
    drop(function(d) return d == def end)
    return true
end)

-- A call of that callout (and story, if given) now, near that officer, as /requestcall. -> true | nil, why
exports('requestCallout', function(src, id, story)
    src = tonumber(src)
    if not src or not IsOnDuty(src) then return false, 'off_duty' end
    local def = Defs[id or '']
    if not def then return false, 'no_callout' end
    if (def.service or 'police') ~= ServiceOf(src) then return false, 'wrong_service' end
    local inc, why = Callouts.create(src, def, story)
    if inc then return true end
    return false, why or 'no_callout'
end)

-- What a loaded callout is, as plain data. -> { id, name, resource, file, stories = { ids }, points, locations } | nil
exports('getCallout', function(id)
    local def = Defs[id or '']
    if not def then return nil end
    local stories, locations = {}, {}
    for _, s in ipairs(def.story_list) do stories[#stories + 1] = s.id end
    for i, l in ipairs(def.locations) do
        local pts = {}
        for k, p in pairs(l.points or {}) do pts[k] = { x = p.x, y = p.y, z = p.z, h = p.w or 0.0 } end
        locations[i] = { street = l.street, at = { x = l.at.x, y = l.at.y, z = l.at.z }, points = pts, streets = l.streets }
    end
    return { id = def.id, name = def.name, resource = def.resource, file = def.file, stories = stories,
             points = def.points, locations = locations }
end)
