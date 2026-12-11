--[[
    c3r callout: DUI CHECKPOINT.

    Not a 911 call: units are asked to set up a sobriety checkpoint. The card is the same every time: set it up (cones,
    flares or barriers at the line from G ▸ Scene with lwk_scene; without it the call lays its own), screen the drivers,
    watch for anyone turning back, and close it when you're done. Cars keep coming, one or two waiting at a time, until it's
    closed. Most drivers are fine. Who isn't is one of four shifts:
      quiet       one driver over the limit, who admits "a few" when pressed
      busy        one over the limit, and one who passes the breath test but is high (field sobriety, the swab)
      turnaround  the one over the limit sees the lights and turns back before the line; and one with a suspended licence
      wanted      someone with a warrant, who may run when told out; and one over the limit
    Closing it (the cones picked up, or the barrier dragged off the road) waves on whoever's still waiting. It's dealt with
    once it's closed and every driver who stopped is dealt with: let go, ticketed, warned, taken in, or got away. Every
    unit gone for 30 s closes it too.

    Points per location: walk them out in game with /c3rplace checkpoint (it writes the location in below).
]]

local POOL = 8 -- ponytail: at most this many cars a shift (a person and a car each); more keys if shifts run long

local DRIVER_Q = {
    { id = 'c_drink', label = 'Had anything to drink tonight?', stress = true, press = true },
    { id = 'c_other', label = 'Taken anything else tonight? Smoked anything?', stress = true, press = true },
    { id = 'c_from', label = 'Where are you coming from?', stress = true },
    { id = 'c_turn', label = 'Why did you turn round back there?', needs = { c_turned = true }, stress = true, press = true },
}

-- The cars: spawn names, makes and names as parked.lua and hitrun.lua have them; paint ids from docs.fivem.net's colours.
local CARS = {
    { model = 'asea', make = 'Declasse', name = 'Asea' },
    { model = 'premier', make = 'Declasse', name = 'Premier' },
    { model = 'stanier', make = 'Vapid', name = 'Stanier' },
    { model = 'emperor', make = 'Albany', name = 'Emperor' },
    { model = 'tailgater', make = 'Obey', name = 'Tailgater' },
    { model = 'fugitive', make = 'Cheval', name = 'Fugitive' },
    { model = 'intruder', make = 'Karin', name = 'Intruder' },
}
local PAINTS = { { 'Black', 0 }, { 'Silver', 4 }, { 'Red', 27 }, { 'Dark blue', 62 }, { 'White', 111 } }

local LINE, QUEUE = 'line', 'queue'
local BUSY = 4.0   -- m: a car this close to the line (or the queue spot) has it
local NEAR = 30.0  -- m from the line that scene props count
local TURN = 90.0  -- m from the post (at most 60% of the way up from 'approach'): the one who turns back sees it here
local LOST = 150.0 -- m from every unit, for LOST_FOR s: got away
local LOST_FOR = 20
local LEFT_FOR = 30 -- s with every unit gone: closed

-- Denies it until pressed `times` times, then admits it; once admitted, says so again.
local function cracks(times, deny, admit, again)
    local n = 0
    return function(o)
        if o.facts.c_admit then return again end
        n = n + 1
        return n >= times and admit or deny
    end
end

-- Who's at the wheel: their truth and what they say. Clean drivers are never nervous (no innocent lookalike).
local KINDS = {
    clean = function() return { secret = 'clean', demeanor = math.random() < 0.5 and 'polite' or 'chatty' }, {
        c_drink = { 'No, officer.', "Not a drop. I'm driving.", 'No. Just on my way home.' },
        c_other = { 'No. Nothing.', 'What? No.' },
        c_from = { 'Work. Late shift.', "My sister's place.", 'The gym.', 'Dinner with my parents.' },
        c_turn = { 'I took a wrong turn.' },
    } end,
    drunk = function() return { secret = 'drunk', demeanor = math.random() < 0.5 and 'chatty' or 'rude' }, {
        c_drink = cracks(2, { 'Just the one. Earlier.', 'No. Well... one. With food.' },
            { { "...Alright, a few. I feel fine, honestly.", set = { c_admit = 'yes' } } }, { 'I told you. A few.' }),
        c_other = { 'No! Just... no.' },
        c_from = { "A friend's place.", 'A bar. A restaurant. With a bar in it.' },
        c_turn = cracks(2, { 'Turn round? I forgot something. At home.' },
            { { '...I saw the lights. I panicked, alright? I had a few.', set = { c_admit = 'yes' } } }, { 'I said. I panicked.' }),
    } end,
    high = function() return { secret = 'drugs', demeanor = 'nervous' }, {
        c_drink = { "No. I don't drink." },
        c_other = cracks(2, { 'No. Nothing.', 'Smoked? No.' },
            { { '...A bit, earlier. Hours ago. I am fine to drive.', set = { c_admit = 'yes' } } }, { 'I said. Hours ago.' }),
        c_from = { 'A party. Just a small one.' },
        c_turn = { 'I took a wrong turn.' },
    } end,
    wanted = function() return { wanted = true, demeanor = 'nervous' }, {
        c_drink = { 'No.' },
        c_other = { 'No.' },
        c_from = { 'Nowhere. Just driving.', "Why's that matter?" },
        c_turn = { 'I took a wrong turn.' },
    } end,
    suspended = function() return { secret = 'suspended', demeanor = 'polite' }, {
        c_drink = { 'No, officer.' },
        c_other = { 'No.' },
        c_from = { "Work. I'm nearly home." },
        c_turn = { 'I took a wrong turn.' },
    } end,
}

local function card(c, scene)
    c:objective('setup', 'Set up the checkpoint', { blip = not scene and 'barrier' or nil,
        hint = scene and 'Cones or flares beside the amber lane, not in it: G, then Scene.' or 'The barrier is out. Take your place at the line.' })
    c:objective('screen', 'Screen the drivers at the line', { who = 'all', hint = 'E at the driver: questions, breath test, field sobriety.' })
    c:objective('watch', 'Watch for anyone turning back', { hint = 'Back from the line, in your car, ready to go.' })
    c:objective('close', 'Close the checkpoint when you are done', { after = { 'setup' },
        hint = scene and 'Pick the cones up. The cars stop coming.' or 'Drag the barrier off the road. The cars stop coming.' })
    c:objective('turned', 'Stop the car that turned back', { hidden = true, who = 'all' })
    c:objective('ran', 'Catch the driver who ran', { hidden = true, who = 'all' })
end

-- The shift: POOL drivers coming up the road one or two at a time; `problems` (kinds) sit at random places in the line.
-- turner: the problem (by its index) who turns back before the line.
local function shift(c, problems, turner)
    local scene = c:scene() ~= nil
    local at = {}
    local order = { 1, 2, 3, 4, 5, 6 }
    for i = #order, 2, -1 do local j = math.random(i) order[i], order[j] = order[j], order[i] end
    for n, kind in ipairs(problems) do at[order[n]] = { kind = kind, turns = n == turner } end
    local info = { kinds = {}, turns = nil }
    for i = 1, POOL do
        local key, car = 'd' .. i, 'v' .. i
        local slot = at[i] or { kind = 'clean' }
        local spec, lines = KINDS[slot.kind]()
        local model, paint = CARS[math.random(#CARS)], PAINTS[math.random(#PAINTS)]
        spec.at, spec.seated, spec.later, spec.label, spec.questions, spec.lines = 'approach', car, true, 'Driver', DRIVER_Q, lines
        if slot.turns then spec.runs, spec.bail, info.turns = true, 0.3, key end
        c:person(key, spec)
        c:vehicle(car, { at = 'approach', model = model.model, make = model.make, name = model.name, color = paint[1], paint = paint[2],
            owner = key, locked = false, later = true, label = 'Car' })
        info.kinds[key] = slot.kind
    end
    if not scene then
        c:clue('barrier', { at = 'post', label = 'Checkpoint barrier', prop = 'prop_barrier_work05', drag = true,
            scatter = { model = 'prop_roadcone02a', count = 4, radius = 3.0 },
            text = 'A police barrier and cones, set out by the line. When you are done, drag the barrier off the road to close the checkpoint.' })
    end
    card(c, scene)
    c:lane(LINE, QUEUE, 25.0) -- (the cars' lane, drawn on the road: keep cones out of it)
    c:road(LINE, 'approach', 8.0) -- (no AI traffic between where the cars come from and the line: they'd go round the queue)
    return info, scene
end

-- Why they were taken in, for the report.
local function why(kind, bac, swab)
    if kind == 'drunk' then return bac and ('over the limit, %.3f BAC'):format(bac) or 'driving under the influence' end
    if kind == 'high' then return swab and 'drug-impaired driving, a positive swab' or 'drug-impaired driving' end
    if kind == 'wanted' then return 'an outstanding warrant' end
    if kind == 'suspended' then return 'driving while suspended' end
    return 'arrested at the checkpoint'
end

local function names(list) table.sort(list) return table.concat(list, ', ') end

-- Everything that happens: the queue, the turn, the drivers' endings, closing up, the report.
local function run(c, info, scene)
    local queue, sent, brought, met = {}, {}, {}, {}
    local out, taken, leaving, lost_for = {}, {}, {}, {}
    local bac, swab, breath_n = {}, {}, 0
    -- ponytail: one runner on the card at a time (a second's objective is already done); a list if shifts get rowdier
    local clearing, runner = {}, nil -- (cars left on the line: their objective is up; who ran)
    local stuck = {} -- (let go, but not in the world yet to be told to drive: told again)
    local next_bring, made, now, left_for, held_for = 0, 0, 0, 0, 0
    local arrived, set_up, closed, done, dry = false, false, nil, false, false
    local FINAL = { released = true, cited = true, warning = true, waved = true, away = true, dead = true }
    local function car(key) return 'v' .. key:sub(2) end
    local function driver(key) return type(key) == 'string' and key:match('^d%d+$') and info.kinds[key] ~= nil end
    local function settled(key) local v = out[key] return FINAL[v] or (v == 'arrested' and taken[key]) end
    local function unqueue(key) for i = #queue, 1, -1 do if queue[i] == key then table.remove(queue, i) end end end
    local function busy(spot, except)
        for key in pairs(brought) do
            local d = key ~= except and c:distance(car(key), spot)
            if d and d < BUSY then return true end
        end
        return false
    end
    local function drive_off(key)
        leaving[key] = true
        stuck[key] = c:task(key, 'drive', { car = car(key) }) == false or nil
    end

    local function check()
        if done or not closed or c:talking() then return end
        for key in pairs(brought) do if not settled(key) then return end end
        done = true
        local screened, arrested, cited, warned, away, dead, waved = 0, {}, {}, {}, {}, {}, 0
        for key in pairs(brought) do
            if met[key] then screened = screened + 1 end
            local v, n = out[key], c:name(key)
            if v == 'arrested' then arrested[#arrested + 1] = ('%s (%s)'):format(n, why(info.kinds[key], bac[key], swab[key]))
            elseif v == 'cited' then cited[#cited + 1] = n
            elseif v == 'warning' then warned[#warned + 1] = n
            elseif v == 'away' then away[#away + 1] = key == info.turns and not met[key] and (n .. ', who turned back before the line') or n
            elseif v == 'dead' then dead[#dead + 1] = n
            elseif v == 'waved' then waved = waved + 1 end
        end
        local text = ('DUI checkpoint on %s: %d driver%s screened'):format(c:street(), screened, screened == 1 and '' or 's')
            .. (breath_n > 0 and (', %d breath test%s'):format(breath_n, breath_n == 1 and '' or 's') or '') .. '.'
        if arrested[1] then text = text .. ' Arrested: ' .. names(arrested) .. '.' end
        if cited[1] then text = text .. ' Ticketed: ' .. names(cited) .. '.' end
        if warned[1] then text = text .. ' Warned: ' .. names(warned) .. '.' end
        if away[1] then text = text .. ' Got away: ' .. names(away) .. '.' end
        if dead[1] then text = text .. ' Died at the scene: ' .. names(dead) .. '.' end
        if not (arrested[1] or cited[1] or warned[1] or away[1]) then text = text .. ' No arrests or tickets.' end
        if waved > 0 then text = text .. (' %d waved on when it closed.'):format(waved) end
        text = text .. (closed == 'left' and ' The units left without closing it.' or ' Closed by the units on scene.')
        c:finish(text)
    end

    -- Closed (the props picked up, the barrier moved, or everyone gone): nobody new comes, and whoever's waiting goes.
    local function close(how)
        if closed then return end
        closed = how
        for _, id in ipairs({ 'setup', 'screen', 'watch', 'close' }) do c:done(id) end
        if not scene then c:clear('barrier') end
        c:lane(nil)
        c:road(nil)
        queue = {}
        for key in pairs(brought) do
            if not out[key] and not c:talking(key) and not (c:who(key) and c:who(key).cuffed) and not lost_for[key] then
                out[key] = 'waved'
                drive_off(key)
            end
        end
        check()
    end

    -- the car that turned back: one of ours, on its way up, not yet met
    local function turning(key)
        if key ~= info.turns or met[key] or out[key] or lost_for[key] or not sent[key] then return end
        local post, from, a, b = c:distance(key, 'post'), c:distance(car(key), 'approach'), c:point('post'), c:point('approach')
        local sees = math.min(TURN, #(vector3(a.x, a.y, a.z) - vector3(b.x, b.y, b.z)) * 0.6)
        if not (post and post < sees and from and from > 10.0) then return end
        if c:task(key, 'drive', { car = car(key), to = 'approach', stay = true }) == false then return end
        unqueue(key)
        lost_for[key] = 0 -- (on the run now: lost, they get away)
        c:who(key).facts.c_turned = 'yes'
        c:blip('turned', key)
        c:reveal('turned')
        c:dispatch(('Checkpoint, a vehicle just turned round short of your line. Plate %s.'):format(c:plate(car(key))))
    end

    c:on('arrive', function()
        arrived = true
        if not scene then set_up = true c:done('setup') end
    end)

    c:on('tick', function()
        now = now + 1
        -- set up: two or more scene props by the line (lwk_scene); closed: none left there for 3 s
        if scene and not closed then
            local n = c:scene(NEAR, LINE) or 0
            if not set_up and n >= 2 then set_up = true c:done('setup') next_bring = now + 5 end
            if set_up then
                held_for = n == 0 and held_for + 1 or 0
                if held_for >= 3 then return close('closed') end
            end
        end
        if not scene and set_up and next_bring == 0 then next_bring = now + 5 end
        -- everyone gone
        left_for = (arrived and not next(lost_for) and not c:near(nil, LOST) and not c:talking()) and left_for + 1 or 0 -- (not mid-chase)
        if left_for >= LEFT_FOR and not closed then return close('left') end
        if done then return end
        -- the next car up the road
        if set_up and not closed and #queue < 2 and made < POOL and now >= next_bring then
            local clear = true
            for key in pairs(brought) do
                local d = not lost_for[key] and c:distance(car(key), 'approach') -- (the one who turned back is going, not coming)
                if d and d < 15.0 then clear = false end
            end
            if clear then
                made = made + 1
                local key = 'd' .. made
                c:bring(car(key))
                c:bring(key)
                brought[key] = true
                queue[#queue + 1] = key
                next_bring = now + math.random(25, 50)
            end
        end
        if set_up and not closed and made >= POOL and not queue[1] and not dry then
            dry = true
            c:dispatch("Checkpoint, that's the last of the traffic. Close it down when you're ready.")
        end
        -- up to the line, or into the queue behind it
        for i, key in ipairs(queue) do
            if sent[key] ~= LINE then
                if i == 1 and not busy(LINE, key) then
                    if c:task(key, 'drive', { car = car(key), to = LINE, stay = true }) ~= false then
                        sent[key] = LINE
                        c:blip('screen', key)
                    end
                elseif i <= 2 and sent[key] ~= QUEUE and not busy(QUEUE, key) then
                    if c:task(key, 'drive', { car = car(key), to = QUEUE, stay = true }) ~= false then sent[key] = QUEUE end
                end
            end
        end
        if info.turns then turning(info.turns) end
        -- on the run and nobody near: got away. Let go and far off: gone from the world.
        for key, t in pairs(lost_for) do
            if out[key] == nil or out[key] == 'fled' then
                lost_for[key] = c:near(key, LOST) and 0 or t + 1
                if lost_for[key] >= LOST_FOR then c:remove(key, car(key)) end
            end
        end
        for key in pairs(stuck) do drive_off(key) end
        for key in pairs(leaving) do
            local d = c:distance(key, 'post')
            if d and d > 200.0 then leaving[key] = nil c:remove(key, car(key)) end
        end
        -- a car left on the line (its driver taken in): off it before the next comes
        for key in pairs(clearing) do
            local d = c:distance(car(key), LINE)
            if not d or d > 10.0 then clearing[key] = nil c:done('clear_' .. key) end
        end
        check()
    end)

    c:on('contact', function(key)
        if not driver(key) then return end
        met[key] = true
        unqueue(key)
        if key == info.turns and lost_for[key] then c:done('turned') c:done('watch') end
        lost_for[key] = nil -- (caught: not on the run any more, whatever they did before)
        if out[key] == 'fled' then out[key] = nil end
    end)

    c:on('act', function(key, action)
        if not driver(key) then return end
        local o = c:who(key)
        if action == 'breath' then
            breath_n = breath_n + 1
            bac[key] = tonumber(o.truth.bac) -- (nil: under the limit)
        elseif action == 'drugs' and o.facts.impaired == 'yes' and o.truth.secret == 'drugs' then
            swab[key] = true
        elseif action == 'cuff' and o.cuffed then
            out[key] = 'arrested'
            c:custody(key)
            local d = c:distance(car(key), LINE)
            if d and d < 10.0 and not clearing[key] and not c:is_done('clear_' .. key) then
                clearing[key] = true
                c:objective('clear_' .. key, 'Get their car off the line', { blip = car(key), hint = 'Tow it (G at the car), or drive it off.' })
            end
        elseif action == 'uncuff' and out[key] == 'arrested' then
            out[key] = nil
            c:hide('custody:' .. key)
        elseif (action == 'cite' or action == 'warn') and out[key] ~= 'arrested' then
            out[key] = action == 'cite' and 'cited' or 'warning'
        end
        check()
    end)

    c:on('contact_ended', function(key, outcome)
        if not driver(key) then return end
        if outcome == 'fled' then
            out[key], lost_for[key], runner = 'fled', 0, key
            c:blip('ran', key)
            c:reveal('ran')
        elseif (outcome == 'released' or outcome == 'cited' or outcome == 'warning') and out[key] ~= 'arrested' then
            out[key] = outcome
            drive_off(key)
        elseif outcome == 'cancelled' and closed and not out[key] and not (c:who(key) and c:who(key).cuffed) then
            out[key] = 'waved' -- (walked off from them after it closed: on their way)
            drive_off(key)
        end
        check()
    end)

    c:on('custody', function(key)
        if not driver(key) then return end
        taken[key], lost_for[key] = true, nil
        if out[key] ~= 'arrested' then out[key] = 'arrested' end
        if key == runner then c:done('ran') end
        if key == info.turns then c:done('turned') end
        check()
    end)

    c:on('dead', function(key)
        if not driver(key) then return end
        out[key], lost_for[key] = 'dead', nil
        c:hide('custody:' .. key)
        check()
    end)

    c:on('gone', function(key)
        if not driver(key) then return end
        if out[key] == 'arrested' then taken[key] = true
        elseif not settled(key) then out[key] = 'away' end
        lost_for[key], leaving[key] = nil, nil
        unqueue(key)
        if key == info.turns then c:done('turned') c:done('watch') end
        if key == runner then c:done('ran') end
        check()
    end)

    -- pulled up: the one who turned back drives on, away (it faces that way now); one who didn't make it to their spot
    -- (out of time on the way) is sent again
    c:on('parked', function(key)
        if not driver(key) then return end
        if lost_for[key] then return c:task(key, 'drive', { car = car(key) }) end
        local spot = sent[key]
        local d = spot and c:distance(car(key), spot)
        if d and d > BUSY then sent[key] = nil end
    end)

    c:on('towed', function(v)
        local key = 'd' .. tostring(v):sub(2)
        if clearing[key] then clearing[key] = nil c:done('clear_' .. key) end
    end)

    c:on('dragged', function(clue, clear)
        if clue == 'barrier' and clear and set_up then close('closed') end
    end)
end

Callout({
    id = 'checkpoint',
    name = 'DUI checkpoint',
    alert = 'Assist request', -- (nobody rang this in: units are asked to set it up)
    voice = 'call_checkpoint', -- (dispatch's line for it: lwk_control/tools/make_voice.py)
    priority = 3,
    weight = 1,
    enabled = true,
    max_minutes = 45,
    reports = {
        'Supervisor requests a sobriety checkpoint. Screen every driver and test anyone showing signs.',
        'Units requested for a DUI checkpoint after a run of drink-driving collisions in the area.',
        'Sobriety checkpoint requested for the evening. Stop each car, screen the driver, and test where needed.',
    },
    points = {
        { 'post', 'Where the checkpoint officer stands: on the roadside beside where each car stops, facing the road.' },
        { 'line', 'Where each car stops to be checked: sit in a car stopped in the lane, facing the way traffic goes.', 'car' },
        { 'queue', 'Where the next car waits: one or two car lengths behind the line, in the same lane, same way.', 'car' },
        { 'approach', 'Where new cars come from: 100 to 200 m back up the same road, in the lane, facing the checkpoint. Out of sight of it if you can.', 'car' },
    },
    locations = {
        -- ponytail: a rough placeholder, not placed in game (the road's line is a guess). Place real ones: /c3rplace checkpoint
        { street = 'Joshua Rd', at = vector3(713.0, 3522.5, 34.0), points = {
            post = vector4(713.0, 3522.5, 34.0, 0.0),
            line = vector4(711.5, 3527.5, 33.6, 275.0),
            queue = vector4(704.0, 3527.0, 33.6, 275.0),
            approach = vector4(670.0, 3525.0, 33.6, 275.0),
        } },
        { street = 'East Joshua Road', at = vector3(1744.32, 3529.33, 36.18), streets = { approach = 'Joshua Rd' }, points = {
            post = vector4(1744.32, 3529.33, 36.18, 1.3),
            line = vector4(1743.25, 3531.25, 35.76, 299.7),
            queue = vector4(1735.65, 3527.03, 35.84, 299.1),
            approach = vector4(1678.21, 3493.35, 36.03, 298.5),
        } },
        { street = 'Paleto Blvd', at = vector3(-199.96, 6323.00, 31.36), points = {
            post = vector4(-199.96, 6323.00, 31.36, 37.8),
            line = vector4(-203.63, 6325.74, 30.97, 316.3),
            queue = vector4(-208.92, 6320.12, 30.95, 317.5),
            approach = vector4(-267.64, 6260.60, 30.90, 314.9),
        } },
        { street = 'Los Santos Freeway', at = vector3(1378.24, 690.10, 79.23), points = {
            post = vector4(1378.24, 690.10, 79.23, 213.6),
            line = vector4(1383.31, 687.92, 78.86, 144.2),
            queue = vector4(1387.95, 694.67, 78.59, 139.1),
            approach = vector4(1436.36, 755.63, 77.10, 143.3),
        } },
    },
    stories = {
        quiet = { weight = 3, setup = function(c) run(c, shift(c, { 'drunk' })) end },
        busy = { weight = 2, setup = function(c) run(c, shift(c, { 'drunk', 'high' })) end },
        turnaround = { weight = 2, setup = function(c) run(c, shift(c, { 'drunk', 'suspended' }, 1)) end },
        wanted = { weight = 1, setup = function(c) run(c, shift(c, { 'wanted', 'drunk' })) end },
    },
})
