--[[
    c3r callout: ILLEGAL DUMPING.

    A truck has been seen tipping a load at the roadside, and it's still there. The report and the opening card are the same
    every time: the caller, the driver, what was dumped and the truck's plate (a unit can take each). Who's behind it is one
    of four:
      cash      a cash-in-hand tipper, paid by a builder who swears he's never seen him. The builder's invoice is in the
                pile and the cash is in the driver's pocket. He gives the builder up when pressed, or when the paperwork is
                put to him
      hazmat    a body-shop owner's drums of paint thinners, dumped to save on disposal fees. The scared driver gives the
                owner up, and the fire department has to take the drums away
      eviction  a landlord's handyman, binning an evicted tenant's whole home. Nobody hides it: the landlord thinks it's
                theirs to bin
      mixup     a builder's rubble, left in the road for a skip that never came. The permit is real: a warning and a clean-up
    Whoever sent the truck comes when they're called: by the driver, or by dispatch once the plate is run (when the truck
    is theirs). It's dealt with when the waste has gone (loaded back up, swept up by the DOT crew, or the drums taken by the
    fire department), and the driver and anyone who came have been dealt with (taken in, ticketed, warned, let go, or got
    away); or when the caller has been heard and every unit has left.

    Points per location: walk them out in game with /c3rplace dumping (it writes the location in below).
]]

local LOAD_SECONDS = 45 -- (loading it all back onto the truck: seconds spent at it, not counting being talked to)

-- What turned up in the call: spawn names, makes and names checked against DurtyFree's vehicles.json.
local PAINTS = { { 'Black', 0 }, { 'Silver', 4 }, { 'Red', 27 }, { 'Dark blue', 62 }, { 'White', 111 } }
local FIRMS = {
    cash = { 'Hartley Building & Roofing', 'Vespucci Home Improvements', 'Ruiz & Sons Builders', 'Mirror Park Renovations' },
    hazmat = { 'Pacific Coast Autobody', 'Strawberry Paint & Panel', 'Senora Collision Repair', 'Del Perro Body Shop' },
    eviction = { 'Vinewood Lettings', 'Hawick Property Management', 'Banner Homes', 'Alta Residential' },
    mixup = { 'Grapeseed Construction', 'Davis Kitchens & Baths', 'Chamberlain Builders', 'Rockford Renovations' },
}
local TENANTS = { 'Maria Delgado', 'Keisha Barnes', 'Linda Kowalski', 'Rosa Mendes', 'Tanya Brooks', 'Joan Whitfield' }

local CALLER_Q = {
    { id = 'c_what', label = 'What did you see?' },
    { id = 'c_long', label = 'How long have they been here?' },
    { id = 'c_before', label = 'Have you seen them here before?' },
}
local DRIVER_Q = {
    { id = 'c_doing', label = 'What are you doing here?', stress = true },
    { id = 'c_from', label = 'Where has this load come from?', stress = true },
    { id = 'c_note', label = 'Have you got paperwork for this load?', stress = true },
    { id = 'c_who', label = 'Who are you working for?', stress = true, press = true },
    { id = 'c_paper', label = "There's paperwork in the pile with a firm's name on it.", needs = { c_paper = true }, stress = true, press = true },
    { id = 'c_drums', label = "What's in those drums?", needs = { c_drums = true }, stress = true, press = true },
    { id = 'c_things', label = "Whose things are these? The letters have someone else's name on them.", needs = { c_letters = true }, stress = true },
    { id = 'c_call', label = 'Call them. Get them down here, now.', needs = { c_named = true } },
    { id = 'c_clean', label = 'Load it back on the truck. All of it.', press = true },
}
local BOSS_Q = {
    { id = 'c_truck', label = 'Is that your truck?', stress = true },
    { id = 'c_driver', label = 'Do you know this driver?', stress = true, press = true },
    { id = 'c_load', label = 'Who told them to dump it here?', stress = true, press = true },
    { id = 'c_permit', label = 'Have you got a permit or paperwork for this?', stress = true, press = true },
    { id = 'c_paper', label = "There's paperwork in the pile with your firm's name on it.", needs = { c_paper = true }, stress = true, press = true },
    { id = 'c_drums', label = "What's in those drums?", needs = { c_drums = true }, stress = true, press = true },
    { id = 'c_said', label = 'Your driver says you sent him.', needs = { c_blamed = true }, stress = true, press = true },
    { id = 'c_clean', label = 'Get this cleared up. Now.', press = true },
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

-- The same, but nothing breaks them until there's something to put to them (the paperwork, or the driver's word); then
-- `times` presses across any of the questions made from it.
local function stonewall(times)
    local n = 0
    return function(deny, admit, again)
        return function(o)
            if o.facts.c_admit then return again end
            if not (o.facts.c_paper or o.facts.c_blamed) then return deny end
            n = n + 1
            return n >= times and admit or deny
        end
    end
end

-- Told to clear it: yes (a line that sets c_loading) or no, unless it's already gone or they're on it.
local function clean(c, answer)
    return function(o)
        if c:get('clear') then return { "It's gone, isn't it?" } end
        if o.facts.c_loading then return { "I'm doing it, aren't I? Give me a minute." } end
        return answer
    end
end

-- A fact found on the scene, for whoever it can be put to.
local function share(c, fact)
    for _, k in ipairs({ 'driver', 'boss' }) do
        local o = c:who(k)
        if o then
            o.facts[fact] = true
            c:questions(k)
        end
    end
end

local function card(c, s)
    c:objective('caller', 'Talk to the caller', { hint = 'They saw it tipped.', blip = 'caller' })
    c:objective('driver', 'Speak to the driver', { hint = 'Standing by the truck.', blip = 'driver' })
    c:objective('load', 'Look over what was dumped', { hint = 'E beside the pile.', blip = 'pile' })
    c:objective('plate', "Run the truck's plate", { hint = 'G at the truck, by radio, or on the MDT.', blip = 'truck' })
    c:objective('boss', s.boss_obj, { hidden = true, blip = 'boss', hint = 'On their way to the scene.' })
    c:objective('fire', 'Get the fire department to the drums', { hidden = true, blip = 'pile', hint = 'By radio, or G. Keep everyone back from them.' })
    c:objective('clear', 'Get the waste cleared', { hidden = true, blip = 'pile',
        hint = 'Make them load it back up, or call the DOT crew: by radio, or G.' })
    c:objective('decide', 'Deal with the driver, and whoever sent them', { hidden = true, who = 'all', blip = 'driver' })
end

-- What happened to someone, for the report.
local function fate(c, key, role, v)
    local n = c:name(key)
    if v == 'arrested' then return (' %s, %s, was arrested.'):format(n, role) end
    if v == 'cited' then return (' %s, %s, was given a ticket.'):format(n, role) end
    if v == 'warning' then return (' %s, %s, was given a warning.'):format(n, role) end
    if v == 'released' then return (' %s, %s, was spoken to and let go.'):format(n, role) end
    if v == 'fled' or v == 'away' then return (' %s, %s, ran and got away.'):format(n, role) end
    if v == 'dead' then return (' %s, %s, died at the scene.'):format(n, role) end
    return (' %s, %s, was not dealt with.'):format(n, role)
end

local CLEARED = {
    loaded = ' The waste was loaded back onto the truck.',
    dot = ' The DOT crew cleared the waste.',
    fire = ' The fire department made the drums safe and took them away.',
}

local function report(c, s, out)
    local text = s.opener(c) .. fate(c, 'driver', 'the driver', out.driver)
    if c:get('coming') then text = text .. fate(c, 'boss', s.boss_role, out.boss)
    elseif s.unnamed then text = text .. s.unnamed(c) end
    if out.caller == 'arrested' or out.caller == 'cited' or out.caller == 'warning' or out.caller == 'dead' then
        text = text .. fate(c, 'caller', 'the caller', out.caller)
    end
    text = text .. (CLEARED[c:get('clear') or ''] or ' The waste was left where it was.')
    local on, d, b = {}, c:who('driver'), c:who('boss')
    if c:get('paper') then on[#on + 1] = 'the paperwork in the pile' end
    if d.facts.found then on[#on + 1] = 'what the driver was carrying' end
    if d.facts.c_admit then on[#on + 1] = "the driver's admission" end
    if b and b.facts.c_admit then on[#on + 1] = ("%s's admission"):format(c:name('boss')) end
    if b and b.facts.c_permit then on[#on + 1] = 'the skip permit' end
    return text .. (on[1] and (' Recorded: ' .. table.concat(on, ', ') .. '.') or '')
end

--[[ Everything that happens. s: the story (see the stories below). It's over when the waste has gone and the driver, and
     whoever came if they were called, have been taken in, ticketed, warned, let go or got away; or the caller has been
     heard and every unit has left for 15 s, with nobody mid-conversation. ]]
local function run(c, s)
    local out, taken, away_for, done = {}, {}, 0, false
    local sent, met, arrived, loading, ran = false, false, false, nil, false
    local bolting, asked = false, false
    local LET_GO = { released = true, cited = true, warning = true, fled = true, away = true, dead = true }
    local function settled(k) return taken[k] or LET_GO[out[k]] end
    local function waiting()
        for k, v in pairs(out) do if v == 'arrested' and not taken[k] then return true end end
        return false
    end
    local function check()
        if done or waiting() or c:talking() then return end
        local dealt = settled('driver') and (not c:get('coming') or settled('boss'))
        if not (out.left or (dealt and c:get('clear'))) then return end
        done = true
        c:done('decide')
        c:finish(report(c, s, out))
    end
    local function cleared(how, note)
        if c:get('clear') then return end
        c:set('clear', how)
        if loading then c:task(loading.who, 'scene') end
        loading = nil
        if not c:is_done('load') and s.on_pile then s.on_pile(c) end -- (taken before anyone looked: still on record)
        c:clear('pile')
        c:done('load')
        c:done(how == 'fire' and 'fire' or 'clear')
        c:note(note)
        check()
    end
    -- whoever sent the truck: brought, and on their way in their own car
    local function come()
        if c:get('coming') then return end
        c:set('coming', true)
        c:bring('boss_car')
        c:bring('boss')
        c:reveal('boss')
        c:blip('decide', { 'driver', 'boss' })
    end

    c:on('act', function(key, action, arg)
        local o = c:who(key)
        if key == 'caller' and action == 'ask' and arg == 'c_what' then c:done('caller') end
        if key == 'driver' and action == 'licence' and not asked then -- (asked for ID, a wanted man may bolt)
            asked = true
            bolting = math.random() < (s.bolts or 0)
        end
        if action == 'cuff' and o and o.cuffed then
            out[key] = 'arrested'
            c:custody(key)
        elseif action == 'uncuff' and out[key] == 'arrested' then
            out[key] = nil
            c:hide('custody:' .. key)
        elseif (action == 'cite' or action == 'warn') and out[key] ~= 'arrested' then
            out[key] = action == 'cite' and 'cited' or 'warning'
        end
        check()
    end)
    c:on('contact', function(key)
        if key == 'driver' then
            c:done('driver')
            c:reveal('decide')
        elseif key == 'boss' then
            met = true
            c:done('boss')
            c:reveal('decide')
        end
    end)
    c:on('contact_ended', function(key, outcome)
        if out[key] == 'dead' then return end
        if key == 'boss' and outcome == 'cancelled' and not arrived then sent, met = false, false end -- (pulled over on the way: carry on)
        if outcome == 'fled' then out[key] = 'fled'
        elseif (outcome == 'released' or outcome == 'cited' or outcome == 'warning') and out[key] ~= 'arrested' then out[key] = outcome end
        check() -- (walked off from them, 'cancelled': nothing decided)
    end)
    c:on('custody', function(key) taken[key] = true check() end)
    c:on('dead', function(key)
        if key == 'caller' then c:done('caller') end
        if key == 'boss' then c:done('boss') end
        out[key] = 'dead' -- (not taken in now, in cuffs or not)
        c:hide('custody:' .. key)
        check()
    end)
    c:on('gone', function(key)
        if out[key] == 'arrested' then taken[key] = true
        elseif not settled(key) and key ~= 'caller' then out[key] = 'away' end
        if key == 'boss' then c:done('boss') end
        check()
    end)

    c:on('inspect', function(clue)
        if clue ~= 'pile' then return end
        c:done('load')
        if c:get('clear') then return end
        c:reveal(s.hazmat and 'fire' or 'clear')
        if s.on_pile then s.on_pile(c) end
    end)
    c:on('plate', function(car)
        if car ~= 'truck' or ran then return end
        ran = true
        c:done('plate')
        local o = c:owner('truck') or {}
        local text = ('Plate %s comes back to %s %s, %s'):format(c:plate('truck') or 'unknown', o.first or 'unknown', o.last or '', o.address or 'no fixed address')
        if s.owned then
            text = text .. (c:get('coming') and ', trading as %s.' or ", trading as %s. We've rung them: they're on their way to you."):format(s.firm)
            c:dispatch(text)
            c:note(text)
            come()
        else
            text = text .. '. A private owner: no business on file.'
            c:dispatch(text)
            c:note(text)
        end
    end)
    c:on('fact', function(key, fact, value)
        if fact == 'c_called' then
            if not c:get('coming') then c:note(('The driver called %s to the scene.'):format(c:name('boss'))) end
            come()
        elseif fact == 'c_sent' and key == 'driver' then -- (his word, to put to them)
            local b = c:who('boss')
            if b then b.facts.c_blamed = true c:questions('boss') end
        elseif fact == 'c_loading' and (key == 'driver' or key == 'boss') and not loading and not c:get('clear') then
            loading = { who = key, left = LOAD_SECONDS }
            c:reveal('clear')
            c:task(key, 'carry', { from = 'pile', to = 'truck', prop = s.carry }) -- (they start once the officer walks off)
        elseif fact == 'c_permit' then
            c:note(('Skip permit seen: %s, for %s. The skip was moved to tomorrow.'):format(s.firm, c:street()))
        end
    end)
    c:on('service', function(kind, src)
        if kind == 'fire' and s.hazmat then
            c:reveal('fire')
            cleared('fire', 'Fire department made the drums safe and took them away')
        elseif kind == 'dot' and s.hazmat and not c:get('clear') then
            c:tell(src, 'Not for the crew', "The DOT crew won't touch chemical drums. That's one for the fire department.")
        elseif kind == 'dot' and not s.hazmat then
            c:reveal('clear')
            cleared('dot', 'DOT crew cleared the dumped waste')
        end
    end)
    c:on('parked', function(key)
        if key ~= 'boss' then return end
        arrived = true
        if not met then c:say('boss', s.shout) end
    end)

    local said = false
    c:on('tick', function()
        if not said and c:near('caller', 30.0) then -- (heard as the first unit gets close)
            said = true
            c:say('caller', "Over here, officer! That's them, they're still here!")
        end
        -- on their way: into the car and off to the scene, once they're in the world (pulled over on the way: met)
        if c:get('coming') and not sent and not met then
            sent = c:task('boss', 'drive', { car = 'boss_car', to = 'arrive' }) ~= false
        end
        if bolting then
            bolting = false
            local o = c:who('driver')
            if c:talking('driver') and o and not o.cuffed then
                c:task('driver', 'flee')
                if loading and loading.who == 'driver' then o.facts.c_loading, loading = nil, nil end
            end
        end
        -- loading it back up: stopped by cuffs or by them going
        if loading then
            local o = c:who(loading.who)
            if not o or o.cuffed or out[loading.who] == 'fled' or out[loading.who] == 'away' or out[loading.who] == 'dead' then
                if o then o.facts.c_loading = nil end
                if o and o.cuffed then c:task(loading.who, 'scene') end -- (not back to it if they're let go)
                loading = nil
            elseif not c:talking(loading.who) then
                loading.left = loading.left - 1
                if loading.left <= 0 then
                    local who = loading.who
                    c:say(who, "That's the lot. It's all back on.")
                    cleared('loaded', ('%s loaded the waste back onto the truck'):format(c:name(who)))
                end
            end
        end
        check()
        local here = c:near(nil, 80.0) or c:near('driver', 80.0) or c:near('boss', 80.0) or c:talking()
        if c:is_done('caller') and not waiting() and not here then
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

-- The scene, the same keys in every story. s: the story's people, lines and texts.
local function build(c, s)
    s.caller.where = s.caller.where or { "Nowhere. I live right there." }
    c:person('caller', { at = 'caller', label = 'Caller', demeanor = 'chatty', scene = 'WORLD_HUMAN_STAND_MOBILE',
        questions = CALLER_Q, lines = s.caller })
    s.driver.at, s.driver.label, s.driver.male, s.driver.questions = 'driver', 'Driver', true, DRIVER_Q
    s.driver.scene = 'WORLD_HUMAN_SMOKING'
    c:person('driver', s.driver)
    c:person('boss', { at = 'from', seated = 'boss_car', later = true, label = s.boss_label, male = s.male, secret = 'clean',
        demeanor = s.demeanor, scene = 'WORLD_HUMAN_STAND_IMPATIENT', questions = BOSS_Q, lines = s.boss })
    local t = s.truck
    c:vehicle('truck', { at = 'truck', model = t.model, make = t.make, name = t.name, color = t.color, paint = t.paint,
        owner = s.owned and 'boss' or 'driver', label = 'The truck' })
    local b = s.car
    c:vehicle('boss_car', { at = 'from', model = b.model, make = b.make, name = b.name, color = b.color, paint = b.paint,
        owner = 'boss', locked = false, later = true, label = 'Their car' })
    c:clue('pile', { at = 'pile', label = 'The dumped load', prop = s.prop, scatter = s.scatter, text = s.pile })
    c:clue('truck', { on = 'truck', label = 'The truck', text = s.truck_text })
    card(c, s)
    run(c, s)
end

local function pick(list) return list[math.random(#list)] end

Callout({
    id = 'dumping',
    name = 'Illegal dumping',
    voice = 'call_dumping', -- (dispatch's line for it: lwk_control/tools/make_voice.py)
    priority = 3,
    weight = 1,
    enabled = true,
    reports = {
        'Caller reports a truck dumping a load of waste at the roadside. It is still there.',
        'Witness says someone has tipped rubbish off the back of a truck, and the driver is standing right by it.',
        'Caller reports fly-tipping in progress. A truck has unloaded a pile of waste and has not left.',
    },
    -- The points each location needs, in the order /c3rplace dumping walks you through them ('car': sit in a car). The first
    -- is where the call is. Keep 'from' within about 250 m of the pile.
    points = {
        { 'pile', 'The dumped load: on the ground at the roadside or on waste ground, where the truck tipped it.' },
        { 'caller', 'The caller, watching from a safe distance: a doorway or the pavement, 15 to 30 m from the pile.' },
        { 'truck', 'The truck, pulled up beside the pile with its back to it. Sit in a van or pickup parked there.', 'car' },
        { 'driver', 'The driver, standing by the truck.' },
        { 'arrive', 'Where whoever sent the truck pulls up when called: a parking spot 20 to 40 m from the pile. Sit in a car parked there.', 'car' },
        { 'from', 'Where they drive in from: 150 to 250 m back along the road, in the lane, facing the scene. Sit in a car there.', 'car' },
    },
    locations = {
        { street = 'Marina Dr', at = vector3(1587.66, 3858.03, 30.80), points = {
            pile = vector4(1587.66, 3858.03, 30.80, 148.3),
            caller = vector4(1564.87, 3805.57, 34.26, 359.1),
            truck = vector4(1594.08, 3855.99, 30.76, 249.6),
            driver = vector4(1597.59, 3857.51, 31.53, 308.7),
            arrive = vector4(1557.14, 3788.62, 33.49, 29.8),
            from = vector4(1508.21, 3727.97, 33.82, 296.2),
        } },
        { street = 'Innocence Blvd', at = vector3(667.11, -1713.71, 9.31), streets = { arrive = 'Little Bighorn Ave', from = 'Little Bighorn Ave' }, points = {
            pile = vector4(667.11, -1713.71, 9.31, 138.9),
            caller = vector4(646.00, -1705.28, 9.69, 256.5),
            truck = vector4(664.41, -1713.24, 9.08, 73.8),
            driver = vector4(663.68, -1714.83, 9.69, 151.7),
            arrive = vector4(607.39, -1690.41, 23.14, 174.8),
            from = vector4(598.56, -1598.44, 25.79, 205.9),
        } },
        { street = 'La Puerta Fwy', at = vector3(-551.08, -1635.13, 19.07), streets = { arrive = 'Mutiny Rd', from = 'Mutiny Rd' }, points = {
            pile = vector4(-551.08, -1635.13, 19.07, 328.0),
            caller = vector4(-548.20, -1654.87, 19.30, 34.9),
            truck = vector4(-551.07, -1638.80, 18.46, 160.5),
            driver = vector4(-548.74, -1638.43, 19.04, 189.1),
            arrive = vector4(-588.14, -1636.96, 19.30, 243.6),
            from = vector4(-598.99, -1634.71, 19.37, 256.8),
        } },
        { street = 'Vespucci Blvd', at = vector3(-991.06, -915.40, 0.43), streets = { from = 'South Rockford Dr' }, points = {
            pile = vector4(-991.06, -915.40, 0.43, 15.3),
            caller = vector4(-978.72, -896.73, 2.15, 210.3),
            truck = vector4(-989.64, -908.28, 1.54, 326.3),
            driver = vector4(-992.05, -909.29, 2.15, 173.7),
            arrive = vector4(-977.62, -901.37, 1.55, 118.8),
            from = vector4(-915.58, -951.51, 1.56, 30.5),
        } },
    },
    stories = {
        -- ── A man with a van, and a builder who's never heard of him. ─────────────────────────────────────────────
        cash = { weight = 3, setup = function(c)
            local firm, paint = pick(FIRMS.cash), pick(PAINTS)
            local roll = math.random()
            local secret = roll < .25 and 'warrant' or roll < .5 and 'suspended' or 'clean'
            local wall = stonewall(2)
            local admit = { { "...Alright. He does the odd tip run for me. Cash. Where it ends up isn't my business.", set = { c_admit = 'yes' } } }
            local again = { "I said. Cash. Where he dumps it is up to him." }
            local gave_up = { { ("...Alright. A builder. %s. Two hundred cash a load, and he doesn't ask where it goes. I'm not taking this for him."):format(firm),
                set = { c_admit = 'yes', c_named = 'yes', c_sent = 'yes' } } }
            local gave_again = { ('I told you. %s. Cash a load.'):format(firm) }
            build(c, {
                firm = firm, owned = false, male = true, demeanor = 'rude', bolts = secret == 'warrant' and 0.5 or 0,
                boss_label = 'Builder', boss_role = 'the builder who paid him', boss_obj = 'Meet the builder who paid him',
                shout = "Right, who's in charge? I've been dragged off a job for this.",
                truck = { model = 'bison', make = 'Bravado', name = 'Bison', color = paint[1], paint = paint[2] },
                car = { model = 'bobcatxl', make = 'Vapid', name = 'Bobcat XL', color = 'White', paint = 111 },
                carry = 'prop_cs_rub_binbag_01',
                prop = 'prop_rub_binbag_03', scatter = { model = 'prop_rub_binbag_01', count = 6, radius = 2.5 },
                pile = ('Bags of rubble, plasterboard offcuts, broken tiles and the end of an old bathtub: building waste. Stuffed in one bag, a supplier\'s invoice made out to %s.'):format(firm),
                truck_text = "No name on the doors. The bed's empty but for dust and plaster. On the dash, a stack of flyers: 'RUBBISH CLEARED. ANY JOB. CHEAP. CASH.'",
                on_pile = function(c2) c2:set('paper', true) share(c2, 'c_paper') end,
                caller = {
                    c_what = { "Backed right up and tipped the lot. Bags, plasterboard, tiles. Then he stood there having a smoke, bold as brass." },
                    c_long = { 'Twenty minutes, maybe. He was in no hurry.' },
                    c_before = { "Same pickup, I'd swear it. Twice this month. Always building junk." },
                },
                driver = { secret = secret, demeanor = math.random() < .5 and 'nervous' or 'rude', items = { 'Envelope with $400 in cash' }, lines = {
                    c_doing = { 'Having a breather. Long day.', 'Nothing. Just parked up.' },
                    c_from = { 'House clearance. Bits and bobs.', 'A job across town. Odds and ends.' },
                    c_note = { 'Paperwork? For a bit of rubbish? No.', "It's my own stuff. I don't need a note." },
                    c_who = cracks(3, { 'Nobody. I work for myself.', 'Myself. Man with a van.' }, gave_up, gave_again),
                    c_paper = cracks(2, { "Must've been in there already. Not mine.", 'Never seen it.' }, gave_up, gave_again),
                    c_call = { { "He won't like it. ...Alright. I'm calling him.", set = { c_called = 'yes' } } },
                    c_clean = clean(c, { { "Alright, alright. I'll load it back up.", set = { c_loading = 'yes' } } }),
                    where = { 'Home, after this.' },
                } },
                boss = {
                    c_truck = { "That? Never seen it before.", 'Not mine. Look at the state of it.' },
                    c_driver = wall({ 'Never seen him in my life.', 'No. Should I have?' }, admit, again),
                    c_load = wall({ 'How would I know? Nothing to do with me.' }, admit, again),
                    c_permit = function(o)
                        if o.facts.c_admit then return { "...No. There's no note. The tip charges a fortune." } end
                        return { "Paperwork for what? It's not my rubbish." }
                    end,
                    c_paper = wall({ 'Anyone could have got hold of that. Out of a skip.' }, admit, again),
                    c_said = wall({ "He's lying. He'd say anything." }, admit, again),
                    c_clean = function(o)
                        if not o.facts.c_admit then return { "It's not mine! Get HIM to clear it." } end
                        return clean(c, { { "Fine. FINE. I'll get it loaded.", set = { c_loading = 'yes' } } })(o)
                    end,
                },
                opener = function(c2)
                    local found = c2:get('paper') or c2:who('driver').facts.c_admit
                    return found and ('Fly-tipping on %s: building waste dumped for cash, for %s.'):format(c2:street(), firm)
                        or ('Fly-tipping on %s: building waste dumped from a pickup.'):format(c2:street())
                end,
                unnamed = function(c2)
                    return c2:get('paper') and (' The invoice in the pile names %s.'):format(firm) or ' Whoever paid him was not found.'
                end,
            })
        end },

        -- ── Drums of thinners, and a boss who'd rather not pay. ──────────────────────────────────────────────────
        hazmat = { weight = 2, setup = function(c)
            local firm, male = pick(FIRMS.hazmat), math.random() < .5
            local he, him = male and 'He' or 'She', male and 'him' or 'her'
            local wall = stonewall(2)
            local admit = { { "...Do you know what they charge to take a drum of thinners? Per drum! I've got a business to run.", set = { c_admit = 'yes' } } }
            local again = { 'I told you. It costs a fortune to get rid of it properly.' }
            build(c, {
                firm = firm, owned = true, hazmat = true, male = male, demeanor = 'rude',
                boss_label = 'Shop owner', boss_role = 'the body shop owner', boss_obj = 'Meet the owner of the body shop',
                shout = "What's going on? What's he done with my van?",
                truck = { model = 'burrito3', make = 'Declasse', name = 'Burrito', color = 'White', paint = 111 },
                car = { model = 'tailgater', make = 'Obey', name = 'Tailgater', color = 'Black', paint = 0 },
                prop = 'prop_barrel_02a', scatter = { model = 'prop_barrel_01a', count = 4, radius = 2.5 },
                pile = ("Blue drums, five of them. Two have split, and something oily is spreading, with a chemical stink that catches your throat. A peeling label: 'THINNERS. FLAMMABLE.' Tucked under one, a parts order for %s."):format(firm),
                truck_text = ('%s on the doors. Two more drums strapped in the back, and the cab reeks of solvent.'):format(firm),
                on_pile = function(c2)
                    c2:set('paper', true)
                    share(c2, 'c_drums')
                    share(c2, 'c_paper')
                end,
                caller = {
                    c_what = { "He rolled drums off the back. Blue ones. One split open, and now there's this smell. My eyes are stinging from here." },
                    c_long = { "Ten minutes? He's been on the phone, pacing up and down." },
                    c_before = { 'No. Never seen that van before.' },
                },
                driver = { secret = 'nervous', demeanor = 'nervous', items = { 'Work gloves soaked in something oily, stinking of solvent' }, lines = {
                    c_doing = { 'Dropping some stuff off. For work.' },
                    c_from = { { ('From the shop. %s.'):format(firm), set = { c_named = 'yes' } } },
                    c_paper = { { "That's the shop's order. I just drive. Ask the boss.", set = { c_named = 'yes' } } },
                    c_note = { 'Paperwork? I just drive. Ask the boss.' },
                    c_who = function() return { { ('%s. Owns %s. I just drive the van.'):format(c:name('boss'), firm), set = { c_named = 'yes' } } } end,
                    c_drums = cracks(2, { 'Old paint. Nothing. Empty, most of them.', "I don't know. I just loaded them." },
                        { { ("...Thinners. Solvent, from the spray booth. The disposal firm charges a fortune a drum. %s said nobody'd notice out here. I told %s it wasn't right."):format(he, him),
                            set = { c_admit = 'yes', c_sent = 'yes' } } },
                        { 'I told you. Thinners, from the booth.' }),
                    c_call = { { ("...Yeah. Alright. %s's going to go mad."):format(he), set = { c_called = 'yes' } } },
                    c_clean = clean(c, { "I'm not touching those drums again. My hands are still burning. Get the fire brigade." }),
                    where = { 'Back to the shop.' },
                } },
                boss = {
                    c_truck = { ("It's the shop's van, yes. %s. What's he done?"):format(firm) },
                    c_driver = { 'He works for me. Drives, sweeps up. Why?' },
                    c_load = wall({ 'I have no idea. He must have done this on his own.' }, admit, again),
                    c_permit = { "A permit? It's not mine. I don't know what that is." },
                    c_paper = wall({ 'Lots of people order parts. That proves nothing.' }, admit, again),
                    c_drums = wall({ 'Old paint, probably. Harmless.' }, admit, again),
                    c_said = wall({ "He's lying. He'll say anything to keep his job." }, admit, again),
                    c_clean = clean(c, { "Me? I'm not going near that. That stuff's dangerous." }),
                },
                opener = function(c2)
                    local known = c2:who('driver').facts.c_admit or (c2:who('boss') and c2:who('boss').facts.c_admit)
                    return known and ('Hazardous waste dumped on %s: drums of paint thinners from %s, dumped to save on disposal fees.'):format(c2:street(), firm)
                        or ('Hazardous waste dumped on %s: drums of paint thinners from a %s van.'):format(c2:street(), firm)
                end,
            })
        end },

        -- ── Someone's whole home, binned. ─────────────────────────────────────────────────────────────────────────
        eviction = { weight = 2, setup = function(c)
            local firm, tenant, male = pick(FIRMS.eviction), pick(TENANTS), math.random() < .5
            local he = male and 'He' or 'She'
            local admit = { { "I did. It's a clear-out. Four months she owed me. What she left behind is mine to get rid of.", set = { c_admit = 'yes' } } }
            build(c, {
                firm = firm, owned = true, male = male, demeanor = math.random() < .5 and 'rude' or 'polite',
                boss_label = 'Landlord', boss_role = 'the landlord', boss_obj = 'Meet the landlord',
                shout = "Is this really a police matter? It's rubbish.",
                truck = { model = 'rumpo', make = 'Bravado', name = 'Rumpo', color = 'White', paint = 111 },
                car = { model = 'fugitive', make = 'Cheval', name = 'Fugitive', color = 'Silver', paint = 4 },
                carry = 'prop_cs_rub_binbag_01',
                prop = 'prop_rub_matress_01', scatter = { model = 'prop_rub_binbag_01', count = 5, radius = 2.5 },
                pile = ('A mattress, a broken chair and bin bags spilling clothes. A shoebox of photos, and letters, all addressed to %s at a flat across town. Someone\'s whole home.'):format(tenant),
                truck_text = ('%s on the doors. In the back, a wardrobe on its side and more bags of clothes.'):format(firm),
                on_pile = function(c2) share(c2, 'c_letters') end,
                caller = {
                    c_what = { 'A mattress, chairs, bags and bags. Clothes coming out of them. Looked like somebody\'s whole flat.' },
                    c_long = { 'Half an hour. He keeps going back to the van for more.' },
                    c_before = { 'No. Never seen him.' },
                },
                driver = { secret = 'clean', demeanor = 'polite', lines = {
                    c_doing = { 'Clearing a flat. For the landlord.' },
                    c_from = { 'A flat across town. The tenant got evicted. The landlord wants it empty for the new lot tomorrow.' },
                    c_note = { "Paperwork? It's a clear-out. The landlord said the tip would charge too much for the mattress." },
                    c_who = function() return { { ('%s. %s. Owns half the flats round there.'):format(c:name('boss'), firm), set = { c_named = 'yes', c_sent = 'yes' } } } end,
                    c_things = { ("The tenant's. %s says she gave up any right to it when she stopped paying. Not my business. I just shift it."):format(he) },
                    c_call = { { ("Sure. I'll ring. %s won't be happy."):format(he), set = { c_called = 'yes' } } },
                    c_clean = clean(c, { { "Fair enough. Not my call to bin it anyway. I'll load it back up.", set = { c_loading = 'yes' } } }),
                    where = { 'Back to the flat. Or home, if that is it.' },
                } },
                boss = {
                    c_truck = { "My company's van, yes. Why?" },
                    c_driver = { 'My handyman. Good worker. What is the problem?' },
                    c_load = admit,
                    c_permit = { "A permit? For rubbish? Don't be ridiculous." },
                    c_said = { { "Of course I sent him. It's my flat.", set = { c_admit = 'yes' } } },
                    c_clean = clean(c, { { "Fine. Load it back up. I'll put it in storage, if it keeps you happy.", set = { c_loading = 'yes' } } }),
                },
                opener = function(c2)
                    return ("Household belongings dumped on %s: an evicted tenant's things, %s's, cleared from a %s flat and binned at the roadside."):format(c2:street(), tenant, firm)
                end,
            })
        end },

        -- ── A skip that never came. ───────────────────────────────────────────────────────────────────────────────
        mixup = { weight = 1, setup = function(c)
            local firm, male = pick(FIRMS.mixup), math.random() < .5
            local he = male and 'He' or 'She'
            build(c, {
                firm = firm, owned = true, male = male, demeanor = 'polite',
                boss_label = 'Builder', boss_role = 'the builder', boss_obj = "Meet the driver's boss",
                shout = "Officer! Sorry, sorry. This is about the skip, isn't it?",
                truck = { model = 'sadler', make = 'Vapid', name = 'Sadler', color = 'White', paint = 111 },
                car = { model = 'intruder', make = 'Karin', name = 'Intruder', color = 'Dark blue', paint = 62 },
                carry = 'prop_cs_cardbox_01',
                prop = 'prop_cementbags01', scatter = { model = 'prop_rub_scrap_05', count = 4, radius = 2.5 },
                pile = 'Bricks, broken concrete and an old kitchen worktop, stacked in a tidy heap. Clean building rubble, nothing nasty, but it is half across the lane.',
                truck_text = ('%s on the doors. Shovels, a cement mixer and a stack of tiles in the back.'):format(firm),
                caller = {
                    c_what = { "They've been piling bricks and rubble in the road. Said a skip was coming. There's no skip, and half the lane's blocked." },
                    c_long = { "A good while. The skip hasn't come and nobody's moved it." },
                    c_before = { 'The lads doing up the house round the corner, I think.' },
                },
                driver = { secret = 'clean', demeanor = 'chatty', age = { 18, 25 }, lines = {
                    c_doing = { 'Waiting for the skip. It was meant to be here first thing.' },
                    c_from = { { ('A kitchen job round the corner. %s.'):format(firm), set = { c_named = 'yes' } } },
                    c_note = { 'The boss has the permit. For a skip, here. I think. I just carry stuff.' },
                    c_who = function() return { { ('%s. %s.'):format(c:name('boss'), firm), set = { c_named = 'yes' } } } end,
                    c_call = { { ("Yeah, I'll ring. %s'll sort it."):format(he), set = { c_called = 'yes' } } },
                    c_clean = clean(c, { { "Yeah, sorry. I'll get it back on the truck.", set = { c_loading = 'yes' } } }),
                    where = { 'Back to the job.' },
                } },
                boss = {
                    c_truck = { "Mine, yes. What's he done?" },
                    c_driver = { 'He works for me. Good lad. What has happened?' },
                    c_load = { 'The skip. It was meant to be here first thing. We had the rubble out ready for it, and it never came.' },
                    c_permit = function() return { { ("Right here. A skip permit, for %s, this week. The hire firm moved the drop to tomorrow and nobody told us."):format(c:street()), set = { c_permit = 'yes' } } } end,
                    c_said = { 'Course I did. He works for me. The skip was meant to be here.' },
                    c_clean = clean(c, { { "Course. We'll have it back on the truck in no time. Sorry, officer.", set = { c_loading = 'yes' } } }),
                },
                opener = function(c2)
                    local b = c2:who('boss')
                    return ('Building rubble left on %s by %s, waiting for a skip that had not come.'):format(c2:street(), firm)
                        .. (b and b.facts.c_permit and ' The skip permit was checked and was real.' or ' The permit was not seen.')
                end,
            })
        end },
    },
})
