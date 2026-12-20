--[[
    c3r callout: COMMERCIAL VEHICLE INSPECTION.

    A box truck has pulled onto the shoulder, the driver still in the cab. The report, the driver and the
    opening card are the same every time: talk to the driver, walk round the truck, check the load at the back doors,
    run the plate (four units can take one each), then the logbook and manifest from the driver. What's really going on
    is one of four stories:
      tired     the driver's been at the wheel since four this morning: the logbook shows it, the cab is full of energy
                drinks, and pressed on their hours they admit it. Put the truck out of service and they rest
      unsafe    the rear brakes are worn through and smoking, a front tyre is bald, two load straps have snapped; the
                inspection certificate ran out two months ago. The company knew. Out of service, or towed
      smuggle   the manifest says furniture and the seal on the back doors doesn't match it: behind the front boxes are
                hundreds of cartons of untaxed cigarettes. The driver is paid cash to drive it. Evidence: tow it in
      stolen    the plate comes back stolen from a depot this morning; the driver has no licence and the manifest is in
                someone else's name. Evidence: tow it in
    It's dealt with when the driver is (taken in, ticketed, warned, let go, got away) and the truck is too: driven on by
    a driver let go, left out of service at the roadside, or towed in when it's evidence. Or when the driver's been
    spoken to and every unit has left.

    Points per location: walk them out in game with /c3rplace commercial (it writes the location in below).
]]

-- The truck: picked per call. Spawn names, makes and names checked against DurtyFree's vehicles.json (all COMMERCIAL;
-- similar length, so one 'rear' point fits all three); paint ids as stolen.lua (docs.fivem.net's vehicle colours).
local TRUCKS = {
    { model = 'mule', make = 'Maibatsu', name = 'Mule' },
    { model = 'mule3', make = 'Maibatsu', name = 'Mule' },
    { model = 'benson', make = 'Vapid', name = 'Benson' },
}
local PAINTS = { { 'White', 111 }, { 'White', 111 }, { 'Silver', 4 }, { 'Red', 27 }, { 'Dark blue', 62 } }
local MODEL = 's_m_m_trucker_01' -- (peds.json: the game's trucker)

local DRIVE_FOR = 45 -- s: let go to drive on, and the truck hasn't moved off its spot by then: over anyway
local LOST, LOST_FOR = 150.0, 20 -- ran: no unit within LOST m for LOST_FOR s, and they got away
local LEFT_FOR = 15 -- s with every unit gone (after the driver's been spoken to): over

local DRIVER_Q = {
    { id = 'c_why', label = 'Why are you stopped here?', stress = true },
    { id = 'c_cargo', label = 'What are you carrying, and where to?' },
    { id = 'c_papers', label = 'Licence, logbook and the manifest, please.' },
    { id = 'c_hours', label = 'How long have you been driving today?', stress = true, press = true },
    { id = 'c_company', label = 'Who do you drive for?', stress = true },
    { id = 'c_brakes', label = 'Your brakes are worn through.', needs = { c_brakes = true }, stress = true, press = true },
    { id = 'c_really', label = "What's really in the back?", needs = { c_load = true }, stress = true, press = true },
    { id = 'c_hot', label = 'This truck was reported stolen.', needs = { c_hot = true }, stress = true, press = true },
    { id = 'c_oos', label = "You're out of service. The truck stays here.", press = true },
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

local function driver(c, spec, lines)
    spec.at, spec.seated, spec.label, spec.model, spec.male = 'truck', 'truck', 'Driver', MODEL, true
    spec.questions, spec.lines = DRIVER_Q, lines
    lines.c_brakes = lines.c_brakes or { 'Worn? They stopped fine.' }
    lines.c_really = lines.c_really or { 'What it says on the manifest.' }
    lines.c_hot = lines.c_hot or { 'Stolen? No.' }
    c:person('driver', spec)
end

local function the_truck(c, stolen)
    local t, paint = TRUCKS[math.random(#TRUCKS)], PAINTS[math.random(#PAINTS)]
    -- (no owner: registered to a haulage firm's owner, whoever that is, in every story)
    c:vehicle('truck', { at = 'truck', model = t.model, make = t.make, name = t.name, color = paint[1], paint = paint[2],
        locked = false, stolen = stolen or false, label = 'The truck' })
end

local function card(c)
    c:objective('driver', 'Talk to the driver', { hint = 'In the cab.', blip = 'driver' })
    c:objective('rig', 'Walk round the truck: tyres, brakes, lights', { hint = 'E beside it.', blip = 'truck' })
    c:objective('load', 'Check the load at the back doors', { hint = 'E behind the truck.', blip = 'load' })
    c:objective('plate', 'Run the plate', { hint = 'G at the truck, by radio, or on the MDT.', blip = 'truck' })
    c:objective('papers', 'Check the logbook and the manifest', { after = { 'driver' }, hint = 'Ask the driver for them.', blip = 'driver' })
    c:objective('decide', 'Deal with the driver: clear them, ticket, warn or arrest', { after = { 'driver' }, who = 'all', blip = 'driver' })
    c:objective('hours', 'Ask the driver about their hours', { hidden = true, blip = 'driver' })
    c:objective('oos', 'Take the truck off the road: out of service, or tow it', { hidden = true, blip = 'truck',
        hint = 'Tell the driver they are out of service, or G at the truck: Request tow.' })
    c:objective('impound', 'Have the truck towed in as evidence', { hidden = true, blip = 'truck', hint = 'G at the truck: Request tow.' })
end

local function evidence(c)
    c:set('evidence', true)
    c:reveal('impound')
end

-- The shared clues, objectives and radio. o: the story's texts ({ papers, rig, load, hello }, plate()? -> dispatch text
-- or nil for the usual) and hooks (on_papers, on_rig, on_load, on_plate).
local function wire(c, o)
    c:clue('rig', { on = 'truck', label = 'The truck', text = o.rig })
    c:clue('load', { at = 'rear', label = 'The back doors', text = o.load })
    c:on('contact', function(key) if key == 'driver' then c:done('driver') end end)
    c:on('dead', function(key) if key == 'driver' then c:done('driver') end end)
    c:on('inspect', function(clue)
        if clue == 'rig' then c:done('rig') if o.on_rig then o.on_rig() end
        elseif clue == 'load' then c:done('load') if o.on_load then o.on_load() end end
    end)
    c:on('fact', function(key, fact, _, src)
        if key ~= 'driver' then return end
        if fact == 'c_papers' then
            c:done('papers')
            c:tell(src, 'Logbook and manifest', o.papers)
            c:note('Logbook and manifest: ' .. o.papers)
            if o.on_papers then o.on_papers() end
        elseif fact == 'c_oos' then
            c:done('oos')
        end
    end)
    local ran = false
    c:on('plate', function(car)
        if car ~= 'truck' or ran then return end
        ran = true
        c:done('plate')
        local r = c:owner('truck') or {}
        local text = o.plate and o.plate(r) or ('Plate %s comes back to a commercial truck registered to %s %s. No reports on it.')
            :format(c:plate('truck') or 'unknown', r.first or 'a haulage', r.last or 'firm')
        c:dispatch(text)
        c:note(text)
        if o.on_plate then o.on_plate() end
    end)
    local said = false -- (heard as the first unit walks up)
    c:on('tick', function()
        if said or not c:near('driver', 15.0) then return end
        said = true
        c:say('driver', o.hello)
    end)
end

local OUT = { arrested = 'was arrested', cited = 'was given a ticket', warning = 'was given a warning',
              released = 'was spoken to and let go', away = 'ran and got away', dead = 'died at the scene' }

--[[ It's over when the driver is done with (taken in, ticketed, warned, let go, got away, dead) and so is the truck: a
     driver let go who isn't out of service drives on in it (DRIVE_FOR s to get going); out of service it stays at the
     roadside; when it's evidence (o.evidence set) and the driver isn't driving it on, it waits to be towed. Or once the
     driver's been spoken to and every unit has left. found(): what the call turned up, a sentence, or nil. ]]
local function resolve(c, found)
    local out, taken, truck, done = nil, false, nil, false
    local driving, started, lost, left_for = nil, false, nil, 0
    local LET_GO = { released = true, cited = true, warning = true }
    local function oos() local d = c:who('driver') return d and d.facts.c_oos ~= nil end
    local function check(left)
        if done or c:talking() then return end
        if not left then
            if not out or out == 'fled' or (out == 'arrested' and not taken) then return end
            if LET_GO[out] and not oos() and not c:get('evidence') and not truck then return end -- (on their way: not yet)
            if c:get('evidence') and not truck then return end -- (it goes in on a truck)
        end
        done = true
        c:done('decide')
        local s = ('Commercial vehicle inspection on %s. '):format(c:street() or 'the roadside') .. (found() or 'Nothing out of order found.')
        local n = c:name('driver')
        s = s .. (OUT[out] and (' %s, the driver, %s.'):format(n, OUT[out]) or ' Units left before the driver was dealt with.')
        s = s .. (truck == 'towed' and (c:get('evidence') and ' The truck was towed in as evidence.' or ' The truck was towed.')
            or truck == 'drove' and ' The driver drove on in it.'
            or truck == 'removed' and ' The truck was removed.'
            or oos() and ' The truck was placed out of service at the roadside.'
            or ' The truck was left at the roadside.')
        c:finish(s)
    end
    local function truck_gone(how)
        if truck then return end
        truck = how
        for _, id in ipairs({ 'rig', 'plate', 'load', 'oos', 'impound' }) do c:done(id) end
        check()
    end
    c:on('act', function(key, action)
        if key ~= 'driver' then return end
        local d = c:who(key)
        if action == 'licence' then c:set('licence', true)
        elseif action == 'cuff' and d and d.cuffed then
            out = 'arrested'
            c:custody(key)
            c:done('decide')
        elseif action == 'uncuff' and out == 'arrested' then
            out = nil
            c:hide('custody:' .. key)
        elseif (action == 'cite' or action == 'warn') and out ~= 'arrested' then
            out = action == 'cite' and 'cited' or 'warning'
        end
        check()
    end)
    c:on('contact', function(key)
        if key ~= 'driver' then return end
        driving = nil -- (the stop has them again)
        if out == 'fled' then out, lost = nil, nil end -- (caught)
    end)
    c:on('contact_ended', function(key, outcome)
        if key ~= 'driver' then return end
        if outcome == 'fled' then
            out, lost = 'fled', 0
        elseif LET_GO[outcome] and out ~= 'arrested' then
            out = outcome
            c:done('decide')
        end
        check()
    end)
    c:on('custody', function(key) if key == 'driver' then taken, out = true, 'arrested' check() end end)
    c:on('dead', function(key)
        if key ~= 'driver' then return end
        out, driving, lost = 'dead', nil, nil
        c:hide('custody:' .. key)
        check()
    end)
    c:on('gone', function(key)
        if key ~= 'driver' then return end
        if out == 'arrested' then taken = true
        elseif out == 'fled' or not out then out = 'away' end
        lost = nil
        check()
    end)
    c:on('towed', function(car, src)
        if car ~= 'truck' then return end
        driving = nil
        truck_gone(src and 'towed' or 'removed')
    end)
    c:on('tick', function()
        -- let go, not out of service, the truck not evidence: on their way (again, after being stopped on the way)
        if not driving and not truck and LET_GO[out] and not oos() and not c:get('evidence') and not c:talking('driver') then
            driving, started = DRIVE_FOR, false
        end
        if driving and not truck then
            if c:moved('truck') > 12.0 then
                driving = nil
                truck_gone('drove')
            else
                local d = c:who('driver')
                if not started and d and not d.cuffed and not c:talking('driver') then
                    started = c:task('driver', 'drive', { car = 'truck' }) ~= false
                end
                driving = driving - 1
                -- ponytail: boxed in by a patrol car, they never get going: over anyway, said as driven on
                if driving <= 0 then driving = nil truck_gone('drove') end
            end
        end
        if lost and out == 'fled' then
            lost = c:near('driver', LOST) and 0 or lost + 1
            if lost >= LOST_FOR then c:remove('driver') end -- ('gone' fires: got away)
        end
        local here = c:near(nil, 80.0) or c:near('driver', 80.0) or c:talking()
        -- ponytail: an evidence truck nobody came back to tow after a booking or a lost chase ends as left at the roadside
        if (c:is_done('driver') or truck) and out ~= 'fled' and not (out == 'arrested' and not taken) and not here then
            left_for = left_for + 1
            if left_for >= LEFT_FOR then check(true) end
        else
            left_for = 0
        end
        check()
    end)
end

Callout({
    id = 'commercial',
    name = 'Commercial vehicle inspection',
    voice = 'call_commercial', -- (dispatch's line for it: lwk_control/tools/make_voice.py)
    priority = 3,
    weight = 1,
    enabled = true,
    reports = {
        'Caller reports a box truck pulled onto the shoulder. The driver is still in the cab.',
        'A truck has been sitting on the shoulder for a while. Caller asks for someone to check on it.',
        'Commercial truck stopped on the roadside. Caller says the driver has not got out.',
    },
    -- The points each location needs, in the order /c3rplace commercial walks you through them ('car': sit in a car).
    points = {
        { 'truck', 'The truck on the shoulder, off the lane. Sit in a box truck (a Mule or a Benson) stopped there, facing the way traffic goes.', 'car' },
        { 'rear', "Right behind the truck's back doors, facing them: a step behind them, about 5 m back from where you sat." },
    },
    -- Add more with /c3rplace commercial in game (it writes them here).
    locations = {
        -- ponytail: a rough placeholder, not placed in game (stolen.lua's kerb spot on Senora Rd, the rear worked out from
        -- its heading). Place real ones: /c3rplace commercial
        { street = 'Senora Rd', at = vector3(255.19, 2577.75, 44.85), points = {
            truck = vector4(255.19, 2577.75, 44.85, 273.1),
            rear = vector4(249.70, 2577.45, 44.85, 93.1),
        } },
        { street = 'Great Ocean Hwy', at = vector3(-864.80, 5415.87, 35.42), points = {
            truck = vector4(-864.80, 5415.87, 35.42, 294.1),
            rear = vector4(-868.51, 5414.27, 36.62, 297.2),
        } },
        { street = 'Great Ocean Hwy', at = vector3(1023.37, 6473.45, 21.24), points = {
            truck = vector4(1023.37, 6473.45, 21.24, 275.9),
            rear = vector4(1020.54, 6473.38, 22.16, 277.7),
        } },
        { street = 'Senora Fwy', at = vector3(2716.70, 3318.36, 56.19), points = {
            truck = vector4(2716.70, 3318.36, 56.19, 125.5),
            rear = vector4(2720.42, 3321.02, 56.02, 153.5),
        } },
        { street = 'San Andreas Ave', at = vector3(86.86, -818.23, 31.42), points = {
            truck = vector4(86.86, -818.23, 31.42, 155.9),
            rear = vector4(88.88, -814.12, 31.27, 164.5),
        } },
    },

    stories = {
        -- ── Out of hours. ──────────────────────────────────────────────────────────────────────────────────────
        tired = {
            weight = 3,
            setup = function(c)
                driver(c, { secret = 'clean', demeanor = math.random() < .5 and 'chatty' or 'polite',
                    pockets = { 'Caffeine tablets, half the strip gone', 'Fuel receipt from 4:12 this morning' } }, {
                    c_why = { "Just needed a minute. My eyes were going. Better here than in a ditch, right?" },
                    c_cargo = { 'Bottled water. Twenty-two pallets, for the stores up in Paleto.' },
                    c_papers = { { "Here you go. Don't read the log too closely, it's been a long week.", set = { c_papers = 'yes' } } },
                    c_hours = cracks(2, { 'Eight, nine hours. All legal.', "I told you. Nine, maybe." },
                        { { "...Since four this morning. I know, I know. They dock my pay if I miss the delivery window.", set = { c_admit = 'yes' } } },
                        { 'Since four. I said.' }),
                    c_company = { 'Coastline Haulage. Six years now. Good firm, mostly.' },
                    c_oos = { { "...Fair enough. Honestly? Probably for the best. I'll ring the yard for a relief driver.", set = { c_oos = 'yes' } } },
                })
                the_truck(c)
                card(c)
                wire(c, {
                    hello = 'Sorry, officer. Just resting my eyes a minute.',
                    rig = 'Tyres, lights and brakes all look fine. Through the windscreen, the cab is full of empty energy drink cans.',
                    load = 'Shrink-wrapped pallets of bottled water, strapped down tight. It matches the manifest.',
                    papers = 'On duty since 4 a.m.: fifteen hours at the wheel today and no rest break logged. The two days before look the same. Manifest: 22 pallets of bottled water for Paleto Bay.',
                    on_papers = function() c:reveal('hours') c:reveal('oos') end,
                })
                c:on('fact', function(key, fact)
                    if key == 'driver' and fact == 'c_admit' then
                        c:reveal('hours') c:done('hours') c:reveal('oos')
                    end
                end)
                resolve(c, function()
                    local d = c:who('driver').facts
                    if not (d.c_papers or d.c_admit) then return nil end
                    return 'The driver was over their hours: fifteen hours at the wheel with no rest break'
                        .. (d.c_papers and ', by the logbook' or '') .. (d.c_admit and ', and admitted it.' or '.')
                end)
            end,
        },

        -- ── Not fit for the road. ──────────────────────────────────────────────────────────────────────────────
        unsafe = {
            weight = 3,
            setup = function(c)
                driver(c, { secret = 'clean', demeanor = math.random() < .5 and 'polite' or 'rude' }, {
                    c_why = { "Brakes started smelling funny on the hill. Thought I'd let them cool off." },
                    c_cargo = { 'Cement and timber, for a building site in Sandy Shores.' },
                    c_papers = { { 'Here. All in order. Well. Mostly.', set = { c_papers = 'yes' } } },
                    c_hours = { 'Six hours. I took my break in Harmony.' },
                    c_company = { 'Grit Building Supplies. They own the truck, I just drive it.' },
                    c_brakes = cracks(2, { "They'll be fine once they cool off. They always are.", 'They just need to cool down.' },
                        { { "...The company knows. I've told them three times. They said one more week, then it goes in the shop.", set = { c_admit = 'yes' } } },
                        { 'I told the company. Three times.' }),
                    c_oos = { { "...Yeah. Alright. The boss won't like it, but I'm not driving it down that hill again. I'll ring for a mechanic.", set = { c_oos = 'yes' } } },
                })
                the_truck(c)
                card(c)
                wire(c, {
                    hello = "Afternoon. It's the brakes, I think. Just letting them cool.",
                    rig = 'The rear brake drums are smoking and stink of hot metal: the pads are worn through to the backing plate. The front left tyre is bald, its cords showing. Not fit for the road.',
                    load = 'Bags of cement and lengths of timber. Two of the load straps have snapped, and the load has slid against the side wall.',
                    papers = 'Logbook in order: six hours today, breaks taken. Manifest: cement and timber for Sandy Shores. The annual inspection certificate ran out two months ago.',
                    on_rig = function()
                        c:set('rig_bad', true)
                        c:who('driver').facts.c_brakes = true
                        c:questions('driver')
                        c:reveal('oos')
                    end,
                })
                resolve(c, function()
                    local d = c:who('driver').facts
                    if not c:get('rig_bad') then return d.c_papers and 'The annual inspection certificate had run out.' or nil end
                    return 'The truck was not roadworthy: rear brakes worn through, a bald front tyre, snapped load straps'
                        .. (d.c_papers and ', and its inspection certificate had run out.' or '.')
                        .. (d.c_admit and ' The driver said the company knew.' or '')
                end)
            end,
        },

        -- ── Not what the manifest says. ────────────────────────────────────────────────────────────────────────
        smuggle = {
            weight = 2,
            setup = function(c)
                driver(c, { secret = 'nervous', demeanor = 'nervous', items = { 'Envelope with $2,000 in cash' },
                    pockets = { 'Burner phone', 'Road atlas' } }, {
                    c_why = { "Waiting on a call. From the store. They're not open yet." },
                    c_cargo = { 'Furniture. Flat-pack. For a store in Paleto Bay.' },
                    c_papers = { { 'Yeah. Here. Everything you need.', set = { c_papers = 'yes' } } },
                    c_hours = { 'Four hours, maybe. Not long.' },
                    c_company = { "It's... a small outfit. Out of the docks. Just me and the boss." },
                    c_really = cracks(2, { "Furniture! It's on the paperwork!", 'I just drive it. Furniture.' },
                        { { "...I don't load it, alright? A guy at the docks pays me cash, five hundred a run, and I don't open the back. That's the deal.", set = { c_admit = 'yes' } } },
                        { 'I told you. I just drive it.' }),
                    c_oos = { { 'Out of service? Come on, I have a delivery window. ...Fine. Fine.', set = { c_oos = 'yes' } } },
                })
                the_truck(c)
                card(c)
                wire(c, {
                    hello = 'Officer. Everything alright?',
                    rig = 'Tyres, lights and brakes look fine. The truck sits low on its springs, though: heavy, for a load of furniture.',
                    load = 'Furniture boxes stacked at the doors. Behind them, floor to roof: master cases of cigarettes with no tax stamps. Hundreds of cartons.',
                    papers = 'Logbook in order. Manifest: 40 cartons of flat-pack furniture for a store in Paleto Bay. The seal number on it does not match the seal on the back doors, which has been cut and replaced.',
                    on_load = function()
                        c:set('contraband', true)
                        c:who('driver').facts.c_load = true
                        c:questions('driver')
                        evidence(c)
                        local text = "Copy. Untaxed tobacco in that quantity is a felony. Detain the driver, and have the truck towed in as evidence."
                        c:dispatch(text)
                        c:note(text)
                    end,
                })
                resolve(c, function()
                    local d = c:who('driver').facts
                    if not c:get('contraband') then return d.c_papers and 'The seal on the back doors did not match the manifest.' or nil end
                    return 'Behind a front row of furniture boxes: hundreds of cartons of untaxed cigarettes.'
                        .. (d.found and ' $2,000 in cash on the driver.' or '')
                        .. (d.c_admit and ' The driver admitted being paid cash to drive it.' or '')
                end)
            end,
        },

        -- ── Not their truck. ───────────────────────────────────────────────────────────────────────────────────
        stolen = {
            weight = 2,
            setup = function(c)
                driver(c, { secret = 'unlicensed', demeanor = 'rude', age = { 19, 30 }, pockets = { 'Lighter', 'Bus pass' } }, {
                    c_why = { "Ran out of... I mean, I'm checking the map. Is that illegal now?" },
                    c_cargo = { "Boxes. Stuff. Whatever's on the paper." },
                    c_papers = { { "Paperwork's in there somewhere. That's all of it.", set = { c_papers = 'yes' } } },
                    c_hours = { 'Not long. An hour.' },
                    c_company = { "The one on the side. Whatever it says. I'm new." },
                    c_hot = cracks(2, { "Stolen? It's my mate's. He said I could take it.", 'I told you. My mate.' },
                        { { "...Alright. Guy offered me a grand to drive it to Paleto. Keys were in it at the depot. I didn't steal nothing, I just drove it.", set = { c_admit = 'yes' } } },
                        { 'I said. A grand to drive it.' }),
                    c_oos = { { 'Out of service? Er. Right. Yeah. I will... call my boss.', set = { c_oos = 'yes' } } },
                })
                the_truck(c, true)
                card(c)
                wire(c, {
                    hello = 'What? What do you want?',
                    rig = "Tyres, lights and brakes look fine. Someone has scraped the firm's name off the cab doors, not long ago: the paint's fresh underneath.",
                    load = "Pallets of boxed televisions, a depot's shipping labels still on them.",
                    papers = "No logbook at all. The manifest is for another truck, another plate, and another driver's name.",
                    plate = function(r)
                        return ('Plate %s comes back to a commercial truck registered to %s %s. Be advised: that truck was reported stolen from a depot this morning.')
                            :format(c:plate('truck') or 'unknown', r.first or 'a haulage', r.last or 'firm')
                    end,
                    on_plate = function()
                        c:set('hot', true)
                        c:who('driver').facts.c_hot = true
                        c:questions('driver')
                        evidence(c)
                    end,
                })
                resolve(c, function()
                    local d = c:who('driver').facts
                    local bits = {}
                    if c:get('hot') then bits[#bits + 1] = 'The truck was reported stolen from a depot this morning.' end
                    if d.c_papers then bits[#bits + 1] = "The manifest was in another driver's name." end
                    if c:get('licence') then bits[#bits + 1] = 'The driver had no licence.' end
                    if d.c_admit then bits[#bits + 1] = 'The driver admitted being paid to drive it.' end
                    return bits[1] and table.concat(bits, ' ') or nil
                end)
            end,
        },
    },
})
