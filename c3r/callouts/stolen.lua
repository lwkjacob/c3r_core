--[[
    c3r callout: STOLEN VEHICLE LOCATED.

    A car reported stolen has turned up: the owner's tracker shows it parked on a street, and they're waiting up the road
    for police. The report, the owner and the opening card are the same every time: the owner, the car and its plate (three
    units can take one each), then getting the car back. What's really going on is one of four stories:
      joyride   someone's still using it. Hot-wired, the bonnet warm, fresh food on the seat. Keep away from it and the thief
                walks back for it; seen near it, he runs; stopped in it, he floors it
      lent      nothing forced: the owner's son or daughter took the spare key after a row, and comes back for it
      dumped    stone cold, dumped overnight: the boot holds what was used in an armed robbery last night. Tow it for forensics
      fraud     nothing forced, the key fob in the glovebox: the owner staged it for the insurance
    It's dealt with when the car has gone (towed, or handed back to the owner) and whoever it's about has been dealt with
    (taken in, given a ticket or a warning, let go, or got away), or never came back for it; or the owner's been heard and
    every unit has left.

    Points per location: walk them out in game with /c3rplace stolen (it writes the location in below).
]]

-- The car: picked per call. Spawn names, makes and names as parked.lua (checked against the game's vehicle list); paint
-- ids against docs.fivem.net's vehicle colours.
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

local QUIET = 30.0    -- m: no unit this close to the car, and whoever has it comes back for it
local QUIET_FOR = 20  -- s of that
local WAIT_MIN = 60   -- s after the first unit's there, at the earliest
local WAIT_MAX = 240  -- s: they come anyway (and see who's waiting)
local SPOTS = 25.0    -- m: a unit this close to the car as they walk up, the thief sees it and runs
local AWAY = 300.0    -- m from every unit: got away

local OWNER_Q = {
    { id = 'c_when', label = 'When did it go missing?' },
    { id = 'c_track', label = 'What does the tracker show?' },
    { id = 'c_keys', label = 'Where are your keys?', stress = true, press = true },
    { id = 'c_who', label = 'Any idea who took it?', stress = true },
    { id = 'c_fob', label = 'Your key fob is in the glovebox.', needs = { c_fob = true }, stress = true, press = true },
    { id = 'c_take', label = 'You can take it home.', press = true },
    { id = 'c_tow', label = "I'm having it towed.", press = true },
}
-- whoever comes back for it
local BACK_Q = {
    { id = 'c_car', label = 'Is this your car?', stress = true, press = true },
    { id = 'c_keys', label = 'How did you start it?', stress = true, press = true },
    { id = 'c_where', label = 'Where have you been?' },
}

-- Denies it until pressed `times` times, then admits it; once admitted, says so again.
local function cracks(times, deny, admit, again)
    local n = 0
    return function(o)
        if o.facts.c_admit then return again end
        n = n + 1
        return n >= times and admit or deny
    end
end

local function owner(c, male, lines, secret)
    lines.c_when = lines.c_when or { "Last night. I parked it outside my place, and this morning it was gone. I reported it straight away." }
    c:person('owner', { at = 'owner', label = 'Owner', male = male, family = true, secret = secret or 'clean', demeanor = math.random() < .5 and 'chatty' or 'nervous',
        scene = 'WORLD_HUMAN_STAND_MOBILE', questions = OWNER_Q, lines = lines })
end

local function the_car(c, spec, text)
    local car, paint = CARS[math.random(#CARS)], PAINTS[math.random(#PAINTS)]
    spec.at, spec.model, spec.make, spec.name, spec.color, spec.paint, spec.label = 'car', car.model, car.make, car.name, paint[1], paint[2], 'The car'
    spec.owner, spec.stolen = 'owner', true
    c:vehicle('car', spec)
    c:clue('car', { on = 'car', label = 'The car', text = text })
end

-- o.back: who comes back for it (joyride, lent). o.who: who the call's ending waits on.
local function card(c, o)
    c:objective('owner', 'Talk to the owner', { hint = 'Waiting up the street.', blip = 'owner' })
    c:objective('car', 'Look the car over', { hint = 'E beside it.', blip = 'car' })
    c:objective('plate', 'Run the plate', { hint = 'G at the car, by radio, or on the MDT.', blip = 'car' })
    c:objective('recover', 'Recover the car: tow it, or hand it back to the owner', { after = { 'plate' }, who = 'all', blip = 'car',
        hint = 'G at the car: Request tow. Or tell the owner they can take it.' })
    if o.back then
        c:objective('watch', 'Watch the car from out of sight', { hidden = true, blip = 'car',
            hint = 'Somebody is still using it. Keep well back from it, and wait.' })
        c:objective('driver', 'Stop whoever came back for it', { hidden = true, blip = o.back })
    end
    if o.boot then c:objective('boot', 'Search the boot', { hidden = true, blip = 'car' }) end
    if o.decide then c:objective('decide', 'Deal with the owner: arrest, ticket or warn, or let them go', { hidden = true, who = 'all', blip = 'owner' }) end
end

-- Done when: the owner's said when it went, the car's been looked at, the plate's been run (dispatch says the same whatever
-- the story).
local function wire(c)
    c:on('contact', function(key) if key == 'owner' then c:done('owner') end end)
    c:on('dead', function(key) if key == 'owner' then c:done('owner') end end)
    c:on('inspect', function(clue) if clue == 'car' then c:done('car') end end)
    local ran = false
    c:on('plate', function(car)
        if car ~= 'car' or ran then return end
        ran = true
        c:done('plate')
        local o = c:owner('car') or {}
        local text = ('Plate %s comes back to %s %s. That vehicle was reported stolen in the last day: the owner is with you on scene.')
            :format(c:plate('car') or 'unknown', o.first or 'unknown', o.last or '')
        c:dispatch(text)
        c:note(text)
    end)
    local said = false -- (heard as the first unit gets close)
    c:on('tick', function()
        if said or not c:near('owner', 30.0) then return end
        said = true
        c:say('owner', "Officer! Over here! That's my car, down there. I haven't touched it.")
    end)
end

--[[ Whoever has it comes back for it (made with later = true): once no unit has been within QUIET m of the car for QUIET_FOR s
     (WAIT_MIN s after the first unit's there at the earliest), or WAIT_MAX s in whatever happens. They walk up and drive
     off in it. o.runs: a unit within SPOTS m of the car as they walk up, they run; o.near(): what they say walking into a
     unit, if they don't. Got clear of every unit (AWAY m), they're gone, with the car if they're in it. Sets 'came', and
     'lost' when the car went with them. ]]
local function comes_back(c, who, o)
    local on_scene, quiet, coming, started, ran, spoke, seen, met = nil, 0, false, false, false, false, false, false
    c:on('arrive', function() on_scene = on_scene or 0 end)
    c:on('contact', function(key)
        if key ~= who then return end
        met = true -- (the stop has them now: no more walking up to it)
        c:done('watch')
        c:reveal('driver')
        c:done('driver')
    end)
    c:on('contact_ended', function(key, outcome) if key == who and outcome == 'fled' then c:set('ran_' .. who, true) end end)
    c:on('tick', function()
        if (c:get('car_gone') or c:get('truck')) and not coming then return end -- (towed or taken home first: nobody comes)
        if on_scene and not coming then
            on_scene = on_scene + 1
            quiet = c:near(nil, QUIET) and 0 or quiet + 1
            if (on_scene >= WAIT_MIN and quiet >= QUIET_FOR) or on_scene >= WAIT_MAX then
                coming = true
                c:bring(who)
            end
        end
        if not coming then return end
        local p = c:who(who)
        if not p or p.cuffed or c:talking(who) or c:get('out_' .. who) then return end
        if not started then -- (made once a unit's close enough to their point: until then, try again)
            if c:get('car_gone') or c:get('truck') then return end
            started = c:task(who, 'drive', { car = 'car' }) ~= false
            return
        end
        local in_it = c:in_car(who, 'car')
        if in_it and c:moved('car') > 12.0 then c:set('taken', true) end -- (they're off in it)
        if met and not c:get('ran_' .. who) then return end -- (dealt with face to face: the ending has them)
        local dist = c:distance(who, 'car')
        if not met and not ran and not in_it and c:get('car_gone') then -- (towed, or taken home, as they walk up: off they go)
            ran = true
            c:task(who, o.runs and 'flee' or 'scene')
        end
        if not seen and (c:near(who, 60.0) or (dist and dist < 5.0)) then
            seen = true
            c:set('came', true) -- (seen: they came back for it)
            c:reveal('watch')
            c:reveal('driver')
        end
        if dist and dist < 5.0 then c:done('watch') end
        if not met and o.runs and not ran and not in_it and dist and dist > 5.0 and dist < 60.0 and c:near(nil, SPOTS) then
            ran = true
            c:say(who, o.runs)
            c:task(who, 'flee')
        elseif not met and o.near and not spoke and c:near(who, 25.0) then
            spoke = true
            c:say(who, o.near)
        end
        if (seen or ran) and not c:near(who, AWAY) then -- (clear of everyone: gone, in it or on foot)
            if in_it then c:set('lost', true) end
            c:set('out_' .. who, true)
            c:remove(who, in_it and 'car' or nil)
        end
    end)
end

-- What it says about someone, when it isn't an arrest.
local function other_end(c, who, v, role)
    local n = c:name(who)
    if v == 'fled' then return ('%s, %s, ran and got away.'):format(n, role) end
    if v == 'drove' then return ('%s, %s, drove off in it before anyone stopped them.'):format(n, role) end
    if v == 'cited' then return ('%s, %s, was given a ticket.'):format(n, role) end
    if v == 'warning' then return ('%s, %s, was given a warning.'):format(n, role) end
    if v == 'released' then return ('%s, %s, was spoken to and let go.'):format(n, role) end
    if v == 'dead' then return ('%s, %s, died at the scene.'):format(n, role) end
end

--[[ It's over when the car has gone (towed, taken home by the owner, moved by a unit, or driven off for good) and whoever it's
     about (who, or nil) is done with: taken in, given a ticket or a warning, let go, got away, never came back for it, or no
     unit is with them. Or when the owner's been heard or the car's gone, and every unit has left. Told they can take it, the
     owner drives it home, unless they've been told it's being towed or a truck is coming for it.
     ends(out, gone) -> the MDT summary (anyone else arrested, ticketed or warned is added); out = { [person] = 'arrested' |
     'released' | 'cited' | 'warning' | 'fled' | 'drove' | 'dead', left = true }; gone = 'towed' | 'owner' | 'moved' | 'lost' | nil. ]]
local function resolve(c, who, ends, drives_off)
    local out, taken, away_for, done = {}, {}, 0, false
    local gone, told, driving, truck_left = nil, false, nil, 0
    local LET_GO = { released = true, cited = true, warning = true, fled = true, drove = true, dead = true }
    local function waiting()
        for k, v in pairs(out) do if v == 'arrested' and not taken[k] then return true end end
        return false
    end
    local function finished_with()
        if not who or LET_GO[out[who]] or taken[who] then return true end
        if who ~= 'owner' and not c:get('came') then return true end -- (never came back for it)
        return not c:near(who, 40.0)
    end
    local function check()
        if done or waiting() or c:talking() then return end
        if not (out.left or (gone and finished_with())) then return end
        done = true
        c:done('decide')
        local text, also, more = ends(out, gone), {}, {}
        for k, v in pairs(out) do
            if k ~= 'left' and k ~= who then
                if v == 'arrested' then also[#also + 1] = c:name(k)
                elseif v == 'cited' then more[#more + 1] = (' %s was given a ticket.'):format(c:name(k))
                elseif v == 'warning' then more[#more + 1] = (' %s was given a warning.'):format(c:name(k)) end
            end
        end
        table.sort(also)
        table.sort(more)
        local car = gone == 'towed' and ' The car was towed to impound.' or gone == 'owner' and ' The car was handed back to the owner.'
            or gone == 'moved' and ' The car was moved.' or gone == 'lost' and ' The car was driven off and not recovered.'
            or gone == 'driver' and (' %s drove it away.'):format(c:name(who)) or gone == 'removed' and ' The car was removed.'
            or ' The car was left where it was.'
        c:finish(text .. car .. (also[1] and (' Also arrested: ' .. table.concat(also, ', ') .. '.') or '') .. table.concat(more))
    end
    local function away(how)
        if gone then return end
        gone = how
        c:set('car_gone', true)
        for _, id in ipairs({ 'plate', 'car', 'recover', 'watch', 'boot' }) do c:done(id) end
        check()
    end
    local function decided(key)
        if key == who and who == 'owner' then c:done('decide') end
    end
    c:on('act', function(key, action, arg)
        local o = c:who(key)
        if action == 'cuff' and o and o.cuffed then
            out[key] = 'arrested'
            c:custody(key)
            decided(key)
        elseif action == 'uncuff' and out[key] == 'arrested' then
            out[key] = nil
            c:hide('custody:' .. key)
        elseif (action == 'cite' or action == 'warn') and out[key] ~= 'arrested' then
            out[key] = action == 'cite' and 'cited' or 'warning'
            decided(key)
        elseif action == 'ask' and key == 'owner' and type(arg) == 'string' and (arg == 'c_tow' or arg:sub(1, 4) == 'tow_') then
            told = true -- (told it's being towed: they leave it for the truck)
        elseif action == 'ask' and key == 'owner' and arg == 'c_take' then
            told = false
        end
        check()
    end)
    c:on('custody', function(key) taken[key] = true check() end)
    c:on('dead', function(key)
        out[key] = 'dead' -- (not taken in now, in cuffs or not)
        c:hide('custody:' .. key)
        check()
    end)
    c:on('gone', function(key)
        if out[key] == 'arrested' then taken[key] = true
        elseif not out[key] and key ~= 'owner' and c:get('out_' .. key) then out[key] = drives_off and c:get('lost') and 'drove' or 'fled' end
        check()
    end)
    c:on('contact_ended', function(key, outcome)
        if outcome == 'fled' then out[key] = 'fled'
        elseif (outcome == 'released' or outcome == 'cited' or outcome == 'warning') and out[key] ~= 'arrested' then
            out[key] = outcome
            decided(key)
            if key == who and who ~= 'owner' and c:in_car(who, 'car') then away('driver') end -- (let go at the wheel: the stop drives them off)
        end
        check() -- (walked off from them, 'cancelled': nothing decided)
    end)
    c:on('tow', function(car, stage)
        if car ~= 'car' then return end
        -- ponytail: one flag, so with two units' trucks out, one called off reads as none. A count if that ever matters
        c:set('truck', stage == 'coming' or nil)
        truck_left = stage == 'coming' and 150 or 0 -- (the unit that called it may drop: no word comes then)
        if stage == 'off' then told = false end
        if stage == 'coming' and c:who('owner') then c:who('owner').facts.c_taking = nil end -- (told again once it's called off)
        if stage == 'coming' and driving then -- (too late: they leave it to the truck)
            driving = nil
            c:task('owner', 'scene')
        end
    end)
    c:on('towed', function(car, src) if car == 'car' then away(c:get('lost') and 'lost' or src and 'towed' or 'removed') end end)
    c:on('tick', function()
        local o = c:who('owner')
        local out_of_it = out.owner == 'dead' or out.owner == 'fled' or out.owner == 'arrested'
        if truck_left > 0 then
            truck_left = truck_left - 1
            if truck_left == 0 then c:set('truck', nil) end
        end
        if driving and (out_of_it or c:talking('owner')) then driving = nil end -- (stopped on the way: the stop has them)
        if driving and c:get('taken') then -- (whoever came back got there first)
            driving = nil
            c:task('owner', 'scene')
        end
        -- told they can take it, off they go in it (not once whoever came back has driven it off its spot: a tow then)
        if not gone and not driving and not c:get('truck') and not told and not out_of_it and o and not o.cuffed and not c:talking('owner')
            and o.facts.c_taking and not c:get('taken') and c:task('owner', 'drive', { car = 'car' }) ~= false then
            driving = 120
        end
        if driving and not gone then
            driving = driving - 1
            if c:moved('car') > 12.0 then away('owner')
            elseif driving <= 0 then -- ponytail: couldn't get to it or get it out: they just vanish with it, even in front of a unit
                c:remove('owner', 'car')
                away('owner')
            end
        elseif not gone and not c:get('truck') and not c:get('taken') and c:moved('car') > 12.0 then
            away('moved') -- (an officer drove it off its spot)
        end
        check()
        -- (130 m: watching the car from cover, or on foot after whoever came back for it, a unit is always near one of them)
        local here = c:near(nil, 130.0) or c:near('owner', 130.0) or (who and c:near(who, 130.0)) or c:talking()
            or (who and who ~= 'owner' and not gone and not c:get('came') and c:near(nil, AWAY)) -- (watching from well back)
        if (c:is_done('owner') or gone) and not waiting() and not c:get('truck') and not here then
            away_for = away_for + 1
            if away_for >= 15 then
                out.left = true
                check()
            end
        else
            away_for = 0
        end
    end)
end

-- Told they can take it home. A truck on its way: not until it's called off. no(): a reason not to, or nil.
local function take_it(c, yes, no)
    return function()
        if c:get('truck') then return { "There's a tow truck coming for it. Call it off and I'll take it home now." } end
        if c:get('taken') then return { "It's not here though, is it? Have it towed and I'll collect it from the pound." } end
        local nope = no and no()
        if nope then return nope end
        return { { yes, set = { c_taking = 'yes' } } }
    end
end

-- What it says on the MDT about them, as found.
local function recorded(c, who, extra)
    local on = {}
    for _, x in ipairs(extra or {}) do on[#on + 1] = x end
    if c:who(who).facts.c_admit then on[#on + 1] = 'an admission' end
    return on[1] and (' Recorded: ' .. table.concat(on, ', ') .. '.') or ''
end

Callout({
    id = 'stolen',
    name = 'Stolen vehicle located',
    voice = 'call_stolen', -- (dispatch's line for it: lwk_control/tools/make_voice.py)
    priority = 2,
    weight = 1,
    enabled = true,
    reports = {
        "Owner says the tracker on their stolen car shows it parked up. They're waiting nearby for police.",
        'Caller reports the car they reported stolen is sitting on a street not far from them.',
        'Stolen vehicle located. The owner has found it and is waiting for units.',
    },
    -- The points each location needs, in the order /c3rplace stolen walks you through them ('car': sit in a car). The first is
    -- where the call is. Keep the owner 40-80 m from the car (they can see it, but aren't on top of it), and the way back out
    -- of sight of it, 80-150 m off: who has the car is made once a unit's within 300 m of it.
    points = {
        { 'car', 'The stolen car, parked at the kerb where the tracker shows it. Sit in a car parked there.', 'car' },
        { 'owner', 'The owner, waiting up the street where they can see the car: 40 to 80 m from it.' },
        { 'back', 'Round a corner, out of sight of the car, 80 to 150 m from it: where whoever has it walks back from.' },
    },
    -- Add more with /c3rplace stolen in game (it writes them here).
    locations = {
        { street = 'Paleto Blvd', at = vector3(-39.21, 6539.72, 30.88), streets = { owner = 'Procopio Dr' }, points = {
            car = vector4(-39.21, 6539.72, 30.88, 136.0),
            owner = vector4(-71.46, 6537.27, 31.49, 280.4),
            back = vector4(7.73, 6553.26, 31.35, 134.9),
        } },
        { street = 'East Joshua Road', at = vector3(2474.68, 3820.10, 40.24), points = {
            car = vector4(2474.68, 3820.10, 40.24, 291.5),
            owner = vector4(2448.66, 3798.30, 40.09, 328.8),
            back = vector4(2450.66, 3756.20, 41.94, 339.0),
        } },
        { street = 'Senora Rd', at = vector3(255.19, 2577.75, 44.85), streets = { owner = 'Route 68' }, points = {
            car = vector4(255.19, 2577.75, 44.85, 273.1),
            owner = vector4(252.06, 2596.85, 44.82, 1.9),
            back = vector4(230.13, 2518.99, 53.65, 332.3),
        } },
        { street = 'Vinewood Blvd', at = vector3(126.41, 281.93, 109.55), streets = { owner = 'Clinton Ave', back = 'Alta St' }, points = {
            car = vector4(126.41, 281.93, 109.55, 248.1),
            owner = vector4(146.68, 293.15, 110.83, 26.1),
            back = vector4(177.75, 301.97, 105.37, 115.4),
        } },
        { street = 'El Rancho Blvd', at = vector3(1217.52, -1071.13, 38.93), streets = { back = 'Palomino Fwy' }, points = {
            car = vector4(1217.52, -1071.13, 38.93, 127.2),
            owner = vector4(1204.46, -1090.39, 40.28, 103.4),
            back = vector4(1251.25, -1121.78, 38.49, 6.4),
        } },
        { street = 'Carson Ave', at = vector3(118.64, -1765.47, 28.91), streets = { back = 'Brouge Ave' }, points = {
            car = vector4(118.64, -1765.47, 28.91, 239.4),
            owner = vector4(92.07, -1740.81, 29.31, 248.0),
            back = vector4(144.87, -1788.35, 28.95, 324.1),
        } },
    },

    stories = {
        -- ── Still in use. ──────────────────────────────────────────────────────────────────────────────────────
        joyride = {
            weight = 3,
            setup = function(c)
                owner(c, math.random() < .5, {
                    c_track = { { "It's moved twice this morning. Out, then back here. Somebody's still driving it around!", set = { c_used = 'yes' } } },
                    c_keys = { 'Right here. Both sets, on my keyring. Look.' },
                    c_who = { 'No idea. Kids, joyriding? I want them caught.' },
                    c_take = take_it(c, "Thank you. I'll take it straight home."),
                    c_tow = { "Towed? It's my car! Fine. Whatever gets it back." },
                })
                c:person('thief', { at = 'back', later = true, label = 'Man', male = true, age = { 17, 28 }, secret = math.random() < .5 and 'warrant' or 'drugs',
                    demeanor = 'nervous', runs = true, bail = 0.4, scene = 'WORLD_HUMAN_SMOKING', questions = BACK_Q,
                    items = { 'Flathead screwdriver, its tip chewed up' }, pockets = { 'Fast food receipt from this morning' }, lines = {
                        c_car = cracks(3, { "Yeah. It's my cousin's. He lets me use it.", 'I told you. My cousin.' },
                            { { "...Alright. It was just sitting there. I've been using it to get about. I was going to leave it somewhere.", set = { c_admit = 'yes' } } },
                            { 'I said. I was going to leave it somewhere.' }),
                        c_keys = { 'With the key. Obviously.', "It's... got a trick to it." },
                        c_where = { 'Getting food. Is that a crime?', 'Around.' },
                        where = { 'Back to my car. My cousin\'s car.' },
                    } })
                the_car(c, { locked = true }, "The driver's window has been forced at the top, and the ignition's prised apart, wires hanging out: hot-wired. The bonnet is warm, and there's a fresh burger bag and a cold drink on the passenger seat. Somebody's still using it.")
                card(c, { back = 'thief' })
                wire(c)
                c:on('fact', function(_, fact) if fact == 'c_used' then c:reveal('watch') end end)
                c:on('inspect', function(clue) if clue == 'car' then c:reveal('watch') end end)
                comes_back(c, 'thief', { runs = "Oh, no way. No way!" })
                resolve(c, 'thief', function(out)
                    local t = out.thief
                    if t == 'arrested' then
                        return ('Stolen vehicle: %s came back for it and was arrested.'):format(c:name('thief'))
                            .. recorded(c, 'thief', c:who('thief').facts.found and { 'the screwdriver on him' } or nil)
                    end
                    if not c:get('came') then return 'Stolen vehicle recovered: whoever took it did not come back for it.' end
                    return other_end(c, 'thief', t, 'who came back for it') or ('Stolen vehicle: %s came back for it and was not dealt with.'):format(c:name('thief'))
                end, true)
            end,
        },

        -- ── Family. ────────────────────────────────────────────────────────────────────────────────────────────
        lent = {
            weight = 2,
            setup = function(c)
                local male, kid_male = math.random() < .5, math.random() < .5
                local kid, parent = kid_male and 'son' or 'daughter', male and 'dad' or 'mum'
                owner(c, male, {
                    c_track = { { "It's moved twice this morning. Out, then back here. Somebody's still driving it around!", set = { c_used = 'yes' } } },
                    c_keys = cracks(2, { 'On my keyring. Look.', 'I just said. On my keyring.' },
                        { { ("...There's a spare. On the hook by the door. My %s knows where it is. Oh, no."):format(kid), set = { c_spare = 'yes' } } },
                        { ('The spare. My %s.'):format(kid) }),
                    c_who = { ("No idea. Well... my %s and I had a row last night. Proper shouting. But they wouldn't. Would they?"):format(kid) },
                    c_take = take_it(c, "Thank you. I'll take it straight home."),
                    c_tow = { "Towed? It's my car! Fine. Whatever gets it back." },
                })
                c:person('kid', { at = 'back', later = true, label = kid_male and 'Young man' or 'Young woman', male = kid_male, age = { 17, 23 }, family = true,
                    secret = math.random() < .3 and 'unlicensed' or 'clean', demeanor = 'rude', scene = 'WORLD_HUMAN_STAND_MOBILE', questions = BACK_Q,
                    pockets = { 'Car key on a keyring with a family photo', 'Gym membership card' }, lines = {
                        c_car = { { ("It's my %s's. I borrowed it. What's the big deal?"):format(parent), set = { c_family = 'yes' } } },
                        c_keys = { { 'With the key. The spare, off the hook by the door. I always take it.', set = { c_family = 'yes' } } },
                        c_where = { "Gym. Then a friend's. I wasn't going home after last night." },
                        where = { ('To my %s\'s car. Is that allowed?'):format(parent) },
                    } })
                the_car(c, { locked = true }, "Not a mark on it: locked with a key, nothing forced, the ignition untouched. The bonnet is warm, and there's a gym bag on the back seat. Somebody's still using it.")
                card(c, { back = 'kid' })
                wire(c)
                c:on('fact', function(_, fact) if fact == 'c_used' then c:reveal('watch') end end)
                c:on('inspect', function(clue) if clue == 'car' then c:reveal('watch') end end)
                comes_back(c, 'kid', { near = ("Whoa. Why are there police all over my %s's car?"):format(parent) })
                resolve(c, 'kid', function(out)
                    local k = c:name('kid')
                    local knew = (c:who('kid').facts.c_family or c:who('owner').facts.c_spare)
                        and (" The owner's %s, %s, had taken it with the spare key after a row: no theft. Report withdrawn."):format(kid, k) or ''
                    -- ponytail: the stolen flag stays on the plate's record; a Db call to clear it if withdrawn reports should drop off
                    if out.kid == 'arrested' then return ('Reported stolen: %s, who came back for it, was arrested.'):format(k) .. knew end
                    if not c:get('came') then return 'Reported stolen: recovered before whoever had it came back.' .. (c:who('owner').facts.c_spare and (" The owner's %s had the spare key."):format(kid) or '') end
                    return (other_end(c, 'kid', out.kid, ("the owner's %s"):format(kid)) or ('Reported stolen: %s came back for it.'):format(k)) .. knew
                end, true)
            end,
        },

        -- ── Dumped after a robbery. ────────────────────────────────────────────────────────────────────────────
        dumped = {
            weight = 2,
            setup = function(c)
                owner(c, math.random() < .5, {
                    c_track = { "It came here about three this morning and it hasn't moved since. Not once." },
                    c_keys = { 'On my kitchen table. Both sets. I checked twice.' },
                    c_who = { 'No idea. Who does this?' },
                    c_take = take_it(c, "Thank you. I'll take it straight home.", function()
                        if c:get('boot_seen') then return { "If that's evidence in there, I don't want it on my drive. Tow it, do what you need." } end
                    end),
                    c_tow = { "Towed? It's my car! Fine. Whatever gets it back." },
                })
                the_car(c, { locked = true, damage = 'side' }, "The driver's window is smashed and the ignition hot-wired. Stone cold: it's been here hours. Mud up the sides, the tank nearly empty, and the boot lid doesn't sit right.")
                c:clue('boot', { on = 'car', label = 'The boot', hidden = true,
                    text = 'In the boot: a balaclava, a pair of gloves, a torn cash bag stained pink with security dye, and a spent pistol casing.' })
                card(c, { boot = true })
                wire(c)
                c:on('inspect', function(clue)
                    if clue == 'car' then
                        c:reveal('boot') -- (the objective and the clue share the name: reveal does both)
                    elseif clue == 'boot' then
                        c:done('boot')
                        c:set('boot_seen', true)
                        c:who('owner').facts.c_taking = nil -- (evidence: not going home)
                        local text = "Copy. A car like that was used in an armed robbery at a liquor store last night. That's evidence now: have it towed in for forensics."
                        c:dispatch(text)
                        c:note(text)
                    end
                end)
                resolve(c, nil, function(_, gone)
                    local boot = c:get('boot_seen')
                    local text = boot and 'Stolen vehicle found dumped: linked to an armed robbery last night. Recorded: a balaclava, gloves, a dye-stained cash bag and a spent casing in the boot.'
                        or 'Stolen vehicle found dumped.'
                    if boot and gone == 'towed' then text = text .. ' Held for forensics.' end
                    return text
                end)
            end,
        },

        -- ── Never stolen. ──────────────────────────────────────────────────────────────────────────────────────
        fraud = {
            weight = 1,
            setup = function(c)
                owner(c, math.random() < .5, {
                    c_track = { "It's been here since about two this morning. I mean... that's what the app says. I only just looked." },
                    c_keys = { "Here. Well. One set. I lost the spare a while back." },
                    c_who = { "How would I know? Isn't that your job?" },
                    c_fob = cracks(3, { "That's the spare. The one I lost. The thief must have found it.", "I told you. I lost it." },
                        { { "...Alright. I left it there. The payments are three months behind and they were going to take it anyway. I thought if it got stolen, the insurance would pay it off.", set = { c_admit = 'yes' } } },
                        { 'I said. The insurance.' }),
                    c_take = take_it(c, "Oh. Right. Good. I'll... take it home, then."),
                    c_tow = { "Towed? Why does it need towing? Can't I just have it back?" },
                }, 'nervous')
                the_car(c, { locked = true }, "Locked, nothing forced, the ignition untouched. Stone cold. It's been cleaned out: not a coin in the tray. Through the window, the glovebox hangs open with a key fob in it, and on the passenger floor there's a letter from a finance company: FINAL NOTICE.")
                card(c, { decide = true })
                wire(c)
                c:on('inspect', function(clue)
                    if clue ~= 'car' then return end
                    c:reveal('decide')
                    c:set('fob_seen', true)
                    c:who('owner').facts.c_fob = true
                    c:questions('owner')
                end)
                c:on('fact', function(_, fact) if fact == 'c_admit' then c:reveal('decide') end end)
                resolve(c, 'owner', function(out)
                    local o = out.owner
                    local fob = c:get('fob_seen') and 'the key fob in the glovebox and a final notice from the finance company' or nil
                    if o == 'arrested' then
                        return ('False report: %s, the owner, staged the theft for the insurance and was arrested.'):format(c:name('owner'))
                            .. recorded(c, 'owner', fob and { fob } or nil)
                    end
                    local admit = c:who('owner').facts.c_admit and ' The owner admitted staging it for the insurance.' or ''
                    return (other_end(c, 'owner', o, 'the owner') or 'Reported stolen: found locked, nothing forced.') .. admit
                end)
            end,
        },
    },
})
