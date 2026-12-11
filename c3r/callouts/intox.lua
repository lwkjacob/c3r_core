--[[
    c3r callout: INTOXICATED PERSON.

    Someone slumped in public (a bench, a bus stop, a doorway), and a caller who thinks they're drunk. The report is the same
    every time, and the card is too: check on them, the caller, and what's beside them (three units can take one each). What's
    really wrong is one of five stories:
      drunk     just drunk: arrest, a ticket, a warning, or a taxi home
      hypo      a diabetic with low blood sugar: the breath test reads nothing, a bracelet, insulin in the bag. Get something
                sweet into them while they can still swallow, or in about 4 minutes they collapse and need paramedics
      overdose  opioids: they go down as a unit gets close. Pinpoint pupils, about 4 minutes, Narcan buys time, paramedics
      robbed    knocked down and robbed round the corner: a head wound, and the robber still nearby going through the wallet
      wanted    drunk, and wanted: the ID check shows the warrant. Sometimes they swing (fists) or run
    It's dealt with when everyone arrested has been taken in, anyone hurt has been seen to and the one it's about has been
    let go, sent home or got away; or the caller's been heard, they've been checked on and every unit has left.

    Points per location: walk them out in game with /c3rplace intox (it writes the location in below).
]]

local SUBJECT_Q = {
    { id = 'c_ok', label = 'Are you alright? Can you hear me?', stress = true, press = true },
    { id = 'c_drink', label = 'How much have you had to drink?', stress = true, press = true },
    { id = 'c_home', label = 'Where do you live? How are you getting home?', stress = true, press = true },
    { id = 'c_cab', label = 'Do you want me to call you a cab?', needs = { c_ride = true } },
    { id = 'c_sugar', label = 'Have you got anything sweet? Eat this for me.', needs = { c_diab = true } },
    { id = 'c_who', label = 'What did they look like? Which way did they go?', needs = { c_robbed = true } },
}
local CALLER_Q = {
    { id = 'c_what', label = 'What did you see?' },
    { id = 'c_long', label = 'How long have they been there?' },
    { id = 'c_know', label = 'Do you know them?' },
}
local ROBBER_Q = {
    { id = 'c_here', label = 'What are you doing round here?', stress = true },
    { id = 'c_back', label = 'Someone was just robbed round the corner.', stress = true, press = true },
    { id = 'c_cards', label = 'Whose wallet is this?', needs = { c_cards = true }, stress = true, press = true },
}
-- ponytail: WORLD_HUMAN_STUPOR (sat on the ground against a wall, drunk) is in DurtyFree's scenario list but no other
-- callout uses it yet. At a bench they sit on the ground beside it; a per-location scene would need the SDK to take one.
local SLUMPED = 'WORLD_HUMAN_STUPOR'
local HYPO_TIME = 240 -- s from the first unit arriving until a hypo collapses
local OD_TIME = 240 -- s from the first unit arriving until an overdose stops breathing
local NARCAN = 120 -- s a dose leaves them with
local DOSES = 2 -- (after that it isn't doing anything)
local OD_VITALS = 'Barely breathing, lips blue, pinpoint pupils. Looks like an opioid overdose. Narcan will buy time.'
local HYPO_VITALS = 'Pale, cold and clammy, barely responding. No smell of drink. A medical bracelet on the wrist.'

-- Denies it until pressed `times` times, then admits it; once admitted, says so again.
local function cracks(times, deny, admit, again)
    local n = 0
    return function(o)
        if o.facts.c_admit then return again end
        n = n + 1
        return n >= times and admit or deny
    end
end

local function card(c)
    c:objective('check', 'Check on them', { hint = 'Slumped, not moving much.', blip = 'subject' })
    c:objective('caller', 'Talk to the caller', { hint = 'Close by.', blip = 'caller' })
    c:objective('bag', "Look at what's beside them", { hint = 'On the ground by them.', blip = 'bag' })
    c:objective('medic', 'Call paramedics', { hidden = true, who = 'all', blip = 'subject', hint = 'Radio for an ambulance.' })
    c:objective('sweet', 'Get some sugar into them', { hidden = true, who = 'all', blip = 'subject', hint = 'While they can still swallow. Ask them.' })
    c:objective('taxi', 'Call a taxi', { hidden = true, who = 'all', blip = 'subject', hint = 'By radio, or G.' })
    c:objective('robber', 'Find who robbed them', { hidden = true, who = 'all', blip = 'robber', hint = 'Not far. Going through what he took.' })
    c:objective('calm', 'Get them under control', { hidden = true, who = 'all', blip = 'subject', hint = 'Tell them to stop: E beside them, or the PA. They tire quickly.' })
    c:objective('decide', 'Deal with it: arrest, ticket or warn, a taxi, paramedics, or let them go', { after = { 'check' }, who = 'all', blip = 'subject' })
end

-- Someone's hurt: the ending waits for them. shown: the card says so, and paramedics can take them.
local function hurt(c, key, shown)
    local list = c:get('hurts') or {}
    list[key] = true
    c:set('hurts', list)
    if not shown then return end
    c:patient(key)
    c:reveal('medic')
end

-- Done when: a unit's been beside them, the caller's said what they saw, what's beside them has been looked at.
local function wire(c)
    c:on('tick', function() if not c:is_done('check') and c:near('subject', 4.0) then c:done('check') end end)
    c:on('contact', function(who) if who == 'subject' then c:done('check') end end)
    c:on('act', function(who, action, arg)
        if who == 'caller' and action == 'ask' and arg == 'c_what' then c:done('caller') end
    end)
    c:on('inspect', function(clue) if clue == 'bag' then c:done('bag') end end)
    c:on('dead', function(who)
        if who == 'caller' then c:done('caller') end
        if who == 'subject' then c:done('check') end
    end)
end

--[[ It's over when everyone arrested has been taken in, everyone hurt has been seen to, and the one it's about (culprit) has
     been dealt with; or the caller's been heard, they've been checked on and every unit has left.
     opts.ready() (false: being let go doesn't count yet: a taxi to wait for).
     ends(out) -> the MDT summary; out[person] = 'arrested' | 'released' | 'cited' | 'warning' | 'fled' | 'dead' | 'pronounced' |
     'hospital' | 'treated' | 'home'; out.left = true. -> gone_with(how): the one it's about has left with someone ]]
local function resolve(c, culprit, ends, opts)
    opts = opts or {}
    local out, taken, away_for, done = {}, {}, 0, false
    local function waiting()
        for k, v in pairs(out) do if v == 'arrested' and not taken[k] then return true end end
        return false
    end
    local LET_GO = { released = true, cited = true, warning = true, fled = true, home = true, hospital = true, treated = true, pronounced = true }
    local function all_seen() -- (someone hurt who was let go, or went home, chose that: the officer's call)
        for who in pairs(c:get('hurts') or {}) do
            if not (LET_GO[out[who]] or taken[who]) then return false end
        end
        return true
    end
    local function check()
        if done or waiting() then return end
        local dealt = taken[culprit] or (LET_GO[out[culprit]] and (not opts.ready or opts.ready()))
        if not ((dealt and all_seen()) or out.left) then return end
        done = true
        c:done('decide')
        c:finish(ends(out))
    end
    local function seen_to(who, how)
        out[who] = how
        c:hide('custody:' .. who)
        if all_seen() then c:done('medic') end
    end
    c:on('act', function(who, action)
        local o = c:who(who)
        if action == 'cuff' and o and o.cuffed then
            out[who] = 'arrested'
            c:custody(who)
            if who == culprit then c:done('decide') end
        elseif action == 'uncuff' and out[who] == 'arrested' then
            out[who] = nil
            c:hide('custody:' .. who)
        elseif (action == 'cite' or action == 'warn') and out[who] ~= 'arrested' then
            out[who] = action == 'cite' and 'cited' or 'warning'
        end
    end)
    c:on('custody', function(who) taken[who] = true end)
    c:on('gone', function(who)
        if out[who] == 'arrested' then taken[who] = true end
        if out[who] == 'dead' then seen_to(who, 'pronounced') end -- (the coroner's been)
        if (c:get('hurts') or {})[who] and not out[who] then seen_to(who, 'hospital') end -- (an ambulance the call didn't hear about)
        if who == culprit and not out[who] then out[who] = 'fled' end
    end)
    c:on('dead', function(who)
        out[who] = 'dead' -- (not taken in now, in cuffs or not)
        c:hide('custody:' .. who)
        if who ~= 'subject' then return end
        c:done('calm')
        hurt(c, who, true)
        c:dispatch('They are not breathing. Paramedics needed at the scene.')
    end)
    c:on('aid', function(who, what)
        if what == 'pronounced' then return seen_to(who, 'pronounced') end
        if (what == 'hospital' or what == 'treated') and out[who] ~= 'hospital' then seen_to(who, what) end
    end)
    c:on('contact_ended', function(who, outcome)
        if out[who] == 'dead' or out[who] == 'pronounced' or out[who] == 'hospital' or out[who] == 'treated' then return end
        if outcome == 'fled' then out[who] = 'fled'
        elseif (outcome == 'released' or outcome == 'cited' or outcome == 'warning') and out[who] ~= 'arrested' then out[who] = outcome end
        if who == culprit and LET_GO[out[who]] and (not opts.ready or opts.ready()) then c:done('decide') end
    end)
    c:on('tick', function() -- (the hurt and the responsible are dealt with in either order: one place to look)
        check()
        local here = c:near(nil, 80.0) or c:near('subject', 80.0) or c:near('robber', 80.0) or c:talking()
        if c:is_done('check') and c:is_done('caller') and not waiting() and not here then
            away_for = away_for + 1
            if away_for >= 15 then
                out.left = true
                check()
            end
        else
            away_for = 0
        end
    end)
    return function(how) -- (not someone arrested or dead in the meantime)
        if out[culprit] == 'arrested' or out[culprit] == 'dead' then return end
        out[culprit] = how
        check()
    end
end

-- One person's part in the summary.
local function part(c, out, who)
    if not c:who(who) then return '' end
    local s, how = c:name(who), out[who]
    if how == 'arrested' then return (' %s was arrested.'):format(s) end
    if how == 'cited' or how == 'warning' then return (' %s was given a %s.'):format(s, how == 'cited' and 'ticket' or 'warning') end
    if how == 'released' then return (' %s was spoken to and let go.'):format(s) end
    if how == 'fled' then return (' %s got away.'):format(s) end
    if how == 'home' then return (' %s went home in a taxi.'):format(s) end
    if how == 'hospital' then return (' %s went with paramedics.'):format(s) end
    if how == 'treated' then return (' %s was seen by paramedics at the scene.'):format(s) end
    if how == 'dead' or how == 'pronounced' then return (' %s died at the scene.'):format(s) end
    if not how and out.left then return (' Units left %s where they were.'):format(s) end
    return ''
end

-- The people every story has. spec: the subject's secret, wanted, age; lines: theirs; caller: the caller's; bag: what's beside them.
local function people(c, spec, lines, caller, bag)
    lines.where = lines.where or { "Here. I'm... here. Sitting." }
    c:person('subject', { at = 'subject', label = 'Person', male = spec.male, age = spec.age or { 19, 65 }, secret = spec.secret, wanted = spec.wanted,
        demeanor = spec.demeanor or 'nervous', items = spec.items or {}, pockets = spec.pockets, scene = SLUMPED, questions = SUBJECT_Q, lines = lines })
    caller.c_know = caller.c_know or { "No. Never seen them before." }
    c:person('caller', { at = 'caller', label = 'Caller', age = { 20, 60 }, secret = 'clean', demeanor = 'chatty',
        scene = 'WORLD_HUMAN_STAND_MOBILE', questions = CALLER_Q, lines = caller })
    c:clue('bag', { at = 'bag', label = bag.label, prop = bag.prop, text = bag.text })
end

-- Their breath test, from the story: drunk, or nothing.
local function breath(c, bac)
    c:on('build', function()
        local o = c:who('subject')
        if o then o.truth.bac = bac end
    end)
end

Callout({
    id = 'intox',
    name = 'Intoxicated person',
    voice = 'call_intox', -- (dispatch's line for it: lwk_control/tools/make_voice.py, shared with the medics' call)
    priority = 2,
    weight = 1,
    enabled = true,
    reports = {
        "Caller says someone is slumped on a bench and won't respond. Probably drunk.",
        'Person passed out in a doorway. Caller thinks they have been drinking.',
        "Someone's been sat at the bus stop for an hour, not moving. Caller wants them checked on.",
    },
    -- The points each location needs, in the order /c3rplace intox walks you through them. The first is where the call is
    -- (units are on scene within Config.Callouts.arrive m of it).
    -- Skip the optional one with Z in /c3rplace: without a robber spot, the robbery story doesn't play there.
    points = {
        { 'subject', 'The person slumped: on a bench, at a bus stop or in a doorway. Face the way they sit.' },
        { 'caller', 'The caller, 5 to 15 m off: a shop doorway, or the pavement.' },
        { 'bag', "What's beside them: on the ground right by them." },
        { 'robber', 'Round a corner, 50 to 150 m off, out of sight: where a robber stopped to go through a wallet.', optional = true },
    },
    -- Add more with /c3rplace intox in game (it writes them here). This one is a rough placeholder (borrowed from the medics'
    -- calls on Strawberry Ave): move it, and the robber spot is closer than it should be.
    locations = {
        { street = 'Strawberry Ave', at = vector3(117.10, -1294.64, 29.27), points = {
            subject = vector4(117.10, -1294.64, 29.27, 316.2),
            caller = vector4(124.50, -1298.20, 29.25, 60.0),
            bag = vector4(117.90, -1294.04, 29.27, 0.0),
            robber = vector4(138.36, -1301.14, 29.20, 183.7),
        } },
        { street = 'Grove St', at = vector3(-26.04, -1845.42, 25.41), points = {
            subject = vector4(-26.04, -1845.42, 25.41, 321.7),
            caller = vector4(-19.88, -1848.78, 25.13, 63.8),
            bag = vector4(-27.39, -1843.36, 25.51, 49.0),
            robber = vector4(-41.21, -1834.35, 26.22, 75.9),
        } },
        { street = 'Goma St', at = vector3(-1273.41, -1608.57, 4.09), points = {
            subject = vector4(-1273.41, -1608.57, 4.09, 310.1),
            caller = vector4(-1267.82, -1616.28, 4.09, 20.2),
            bag = vector4(-1273.98, -1606.19, 4.10, 35.7),
            robber = vector4(-1289.16, -1602.89, 4.16, 88.3),
        } },
        { street = 'Lake Vinewood Est', at = vector3(-181.59, 802.66, 197.96), streets = { caller = 'Lake Vinewood Dr' }, points = {
            subject = vector4(-181.59, 802.66, 197.96, 216.1),
            caller = vector4(-187.83, 796.95, 198.11, 318.2),
            bag = vector4(-182.42, 800.72, 197.57, 311.5),
        } },
        { street = 'Panorama Dr', at = vector3(1978.72, 3063.26, 47.15), points = {
            subject = vector4(1978.72, 3063.26, 47.15, 240.3),
            caller = vector4(1987.01, 3058.86, 47.21, 5.1),
            bag = vector4(1981.52, 3064.08, 47.17, 66.2),
            robber = vector4(1978.24, 3049.59, 47.21, 212.8),
        } },
    },

    stories = {
        -- ── Just drunk. ──────────────────────────────────────────────────────────────────────────────────────────
        drunk = {
            weight = 3,
            setup = function(c)
                people(c, { secret = 'drunk', demeanor = 'chatty' }, {
                    c_ok = { "I'm... fine. I'm grand. I'm just having a little... sit." },
                    c_drink = { "Couple. Couple of... it was Dave's leaving do. Dave's leaving. Forever, probably." },
                    c_home = { { "Home is... that way. Or that way. The bus stopped. Have the buses stopped?", set = { c_ride = 'yes' } } },
                    c_cab = { { "A cab? You'd do that? You're a good... you're a lovely officer.", set = { c_cabbed = 'yes' } } },
                }, {
                    c_what = { "They were singing when I came out, then they sat down and just... stopped. Stinks of drink." },
                    c_long = { "Since the pub shut. An hour, near enough." },
                }, { label = 'A carrier bag', prop = 'prop_cs_whiskey_bottle', text = 'A carrier bag with an empty vodka bottle in it, and half a kebab.' })
                card(c)
                wire(c)
                breath(c, math.random(14, 22) / 100)
                local gone_with = resolve(c, 'subject', function(out)
                    return 'Public intoxication.' .. part(c, out, 'subject')
                end, { ready = function() return not c:get('cab') end }) -- (offered a cab: it's the cab that ends it)
                local function no_cab()
                    if not c:get('cab') then return end
                    c:set('cab', false)
                    c:fare('subject', true)
                    c:hide('taxi')
                end
                c:on('contact_ended', function(who, outcome) if who == 'subject' and outcome == 'fled' then no_cab() end end)
                c:on('dead', function(who) if who == 'subject' then no_cab() end end)
                c:on('fact', function(_, fact)
                    if fact ~= 'c_cabbed' then return end
                    c:set('cab', true)
                    c:fare('subject')
                    c:reveal('taxi')
                end)
                c:on('act', function(who, action)
                    if who ~= 'subject' or action ~= 'cuff' or not c:who('subject').cuffed or not c:get('cab') then return end
                    no_cab() -- (changed their mind: no cab now)
                end)
                c:on('service', function(kind)
                    if kind ~= 'taxi' then return end
                    c:done('taxi')
                    c:set('cab', false)
                    gone_with('home')
                end)
            end,
        },

        -- ── Not drink: blood sugar. ──────────────────────────────────────────────────────────────────────────────
        hypo = {
            weight = 2,
            setup = function(c)
                local function lucid(confused, clear) return function() return c:get('fed') and clear or confused end end
                people(c, { secret = 'clean', age = { 25, 65 }, pockets = { 'Medical bracelet: Type 1 diabetic', 'Bus pass' } }, {
                    c_ok = lucid({ "Cold. I'm so... why is it so bright? Where's... where's the bus?" }, { "Better. Much better. I'm so sorry. I skipped lunch." }),
                    c_drink = lucid({ "I don't... I don't drink. I don't. I'm just... my hands won't..." }, { "Nothing. I don't drink. It was my sugar." }),
                    c_home = lucid({ "Home. I need to... I had a... I had something in my bag." }, { "Not far. I can walk it now. Honestly." }),
                    c_sugar = { { "...Sweet. Yes. Yes, sweet. ...Thank you.", set = { c_ate = 'yes' } } },
                }, {
                    c_what = { "They were swaying about, sweating, mumbling. I thought drunk, but I was close and I couldn't smell anything on them." },
                    c_long = { "Twenty minutes? They looked fine when they sat down." },
                }, { label = 'A rucksack', prop = 'prop_ld_handbag', text = 'A rucksack, open. An insulin pen, a glucose meter and a packet of glucose tablets, unopened. No bottle.' })
                card(c)
                wire(c)
                breath(c, 0.0)
                local left, running, known, collapsed = HYPO_TIME, false, false, false
                local function knows()
                    if known or collapsed then return end
                    known = true
                    c:set('known', true)
                    local o = c:who('subject')
                    if o then o.facts.c_diab = 'yes' end
                    c:questions('subject')
                    c:reveal('sweet')
                    c:note('Not drink: signs of a diabetic with low blood sugar')
                    c:dispatch('Copy. Sounds like low blood sugar, not drink. Get something sweet into them while they can still swallow.')
                end
                c:on('arrive', function() running = true end)
                c:on('inspect', function(clue) if clue == 'bag' then knows() end end)
                c:on('act', function(who, action)
                    if who ~= 'subject' then return end -- (the breath test reads nothing; the swab, nothing; the frisk, the bracelet)
                    if action == 'breath' or action == 'drugs' or action == 'frisk' or action == 'sobriety' then knows() end
                end)
                c:on('fact', function(_, fact)
                    if fact ~= 'c_ate' or c:get('fed') then return end
                    c:set('fed', true)
                    c:done('sweet')
                    c:patient('subject') -- (they can still go with paramedics, if anyone calls them)
                    c:note('Glucose tablets given at the scene')
                    c:say('subject', "Oh God. That's... that's better. I'm so sorry. My sugar. I skipped lunch.")
                end)
                c:on('tick', function()
                    local o = c:who('subject')
                    -- ponytail: the clock stops in cuffs (prisoners don't drop: keep_up leaves them be); the summary says what booking them meant
                    if not running or collapsed or c:get('fed') or not o or o.cuffed or (c:health('subject') or 0) <= 100 then return end
                    left = left - 1
                    if left == 60 and known then c:dispatch('Paramedics advise they will lose consciousness soon without sugar.') end
                    if left > 0 then return end
                    collapsed = true
                    c:set('collapsed', true)
                    c:collapse('subject', HYPO_VITALS, { 'hypoglycemia' })
                    hurt(c, 'subject', true)
                    c:hide('sweet')
                    c:note('They collapsed at the scene')
                    c:dispatch('They have collapsed. Paramedics needed now.')
                end)
                resolve(c, 'subject', function(out)
                    local text = 'Reported drunk: a diabetic with low blood sugar.'
                    if c:get('fed') then text = text .. ' Given glucose at the scene, they came round.' end
                    local how = out.subject
                    if not c:get('fed') and not c:get('collapsed') then
                        local spotted = c:get('known')
                        if how == 'arrested' then text = text .. (spotted and ' Booked even though the signs had been found: they went to hospital from the cells.'
                            or ' Booked as drunk: at the station it turned out to be their blood sugar, and they went to hospital from the cells.')
                        elseif how == 'released' or how == 'cited' or how == 'warning' then text = text .. (spotted and ' Let go still confused, though the signs had been found.'
                            or ' Let go still confused: nobody spotted it was their blood sugar.') end
                    end
                    return text .. part(c, out, 'subject')
                end)
            end,
        },

        -- ── An overdose. ─────────────────────────────────────────────────────────────────────────────────────────
        overdose = {
            weight = 2,
            setup = function(c)
                people(c, { secret = 'drugs', age = { 19, 50 } }, {
                    c_ok = { "Mm. ...Mm." },
                    c_drink = { "...Nah." },
                }, {
                    c_what = { "Someone was with them for a minute, then walked off quick. They just sort of folded. Their lips look a funny colour." },
                    c_long = { "Ten minutes? Fifteen? They were nodding, then nothing." },
                }, { label = 'On the ground', prop = 'p_syringe_01_s', text = 'A strip of burnt foil and a needle, half under them.' })
                card(c)
                wire(c)
                local left, running, doses, stopped, gone, down = OD_TIME, false, 0, false, false, false
                c:on('build', function()
                    local o = c:who('subject')
                    if o then o.swab = 'Fentanyl' end
                end)
                c:on('aid', function(who, what, src)
                    if who ~= 'subject' then return end
                    if what == 'narcan' and not gone then
                        doses = doses + 1
                        if doses > DOSES then return c:tell(src, 'Narcan given', 'No response. It is not doing anything now. They need paramedics.') end
                        left = math.max(left, NARCAN)
                        c:set('narcan', true)
                        c:note('Narcan given')
                        c:tell(src, 'Narcan given', 'A gasp, and their colour comes back a little. It will not last. They still need paramedics.')
                        c:say('subject', "Wha... get off... I'm fine... I'm fine...")
                    end
                    -- (paramedics have them: a player medic's own treatment keeps them alive or doesn't, server/ems.lua)
                    if what == 'hospital' or what == 'treated' or what == 'pronounced' or what == 'stabilised' then stopped = true end
                end)
                c:on('dead', function(who) if who == 'subject' then gone, left = true, 0 end end)
                c:on('tick', function()
                    if not down and c:near('subject', 10.0) then -- (slumped like any drunk, until someone's close enough to see)
                        down, running = true, true -- (the clock runs from here: nobody's seen them stop breathing before)
                        c:collapse('subject', OD_VITALS, { 'opioid', 'airway' })
                        hurt(c, 'subject', true)
                    end
                    if gone and (c:health('subject') or 0) > 100 then -- (CPR, or paramedics: back, for now)
                        gone, left = false, 120
                    end
                    if not running or stopped or left <= 0 then return end
                    left = left - 1
                    if left == 60 then c:dispatch('Paramedics advise they do not have long.') end
                    if left <= 0 then
                        c:die('subject')
                        left = 5 -- (again, if that game didn't get it: `dead` stops the clock)
                    end
                end)
                resolve(c, 'subject', function(out)
                    local text = 'An opioid overdose in public.'
                    if c:get('narcan') then text = text .. ' Narcan was given at the scene.' end
                    return text .. part(c, out, 'subject')
                end)
            end,
        },

        -- ── Robbed. ──────────────────────────────────────────────────────────────────────────────────────────────
        robbed = {
            weight = 2,
            needs = { 'robber' },
            setup = function(c)
                people(c, { male = true, secret = 'clean', age = { 20, 60 } }, {
                    c_ok = { { "My head... somebody hit me. Round the corner. They took my wallet. My phone.", set = { c_robbed = 'yes' } } },
                    c_drink = { "One pint. One. I'm not drunk, I've been hit." },
                    c_home = { "I can't. My keys were in my... they took everything." },
                    c_who = function()
                        return { { ("Young. Hood up, I didn't see his face. He went towards %s. He can't have got far."):format(c:street('robber') or 'the next street'), set = { c_way = 'yes' } } }
                    end,
                }, {
                    c_what = { "I heard shouting round the corner, then they staggered over here holding their head and sat down." },
                    c_long = { "Five minutes. I rang straight away." },
                }, { label = 'A wallet', prop = 'prop_ld_wallet_01', text = 'A wallet, emptied: no cash, no cards. Just a photo and a gym card. Not where they were sitting: kicked into the gutter.' })
                c:person('robber', { at = 'robber', label = 'Man', male = true, age = { 18, 32 }, secret = 'nervous', demeanor = 'rude',
                    items = { "A wallet's worth of bank cards, none in his name", 'A second phone, locked' }, scene = 'WORLD_HUMAN_SMOKING', questions = ROBBER_Q, lines = {
                        c_here = { "Waiting for a mate. Is that illegal now?" },
                        c_back = cracks(3, { "Robbed? Not me. I've been here ages." },
                            { { "...Alright. He was wasted, I thought he'd not even notice. I didn't mean to hit him that hard.", set = { c_admit = 'yes' } } },
                            { "I told you. I didn't mean to hit him that hard." }),
                        c_cards = cracks(2, { "Found them. On the floor. I was going to hand them in." },
                            { { "...His. Alright? They're his.", set = { c_admit = 'yes' } } },
                            { "I said. They're his." }),
                        where = { "Nowhere. Home, in a bit." },
                    } })
                card(c)
                wire(c)
                breath(c, 0.04)
                c:on('build', function() hurt(c, 'subject') end) -- (on the card once a unit's there: the ending waits regardless)
                c:on('tick', function()
                    if c:get('seen') or not c:near('subject', 15.0) then return end
                    c:set('seen', true)
                    hurt(c, 'subject', true)
                end)
                local function hunt()
                    c:reveal('robber')
                    if c:get('wanted') then return end
                    c:set('wanted', true)
                    c:dispatch('All units, a street robbery just now. Suspect a young male, hood up, on foot, close by.')
                end
                c:on('fact', function(who, fact) if who == 'subject' and (fact == 'c_robbed' or fact == 'c_way') then hunt() end end)
                c:on('inspect', function(clue) if clue == 'bag' then hunt() end end)
                local spoken, bolting = false, false
                c:on('contact', function(who)
                    if who ~= 'robber' then return end
                    c:reveal('robber')
                    c:done('robber')
                    if spoken then return end
                    spoken = true
                    bolting = math.random() < 0.25
                end)
                c:on('act', function(who, action)
                    if who ~= 'robber' or action ~= 'frisk' then return end
                    local o = c:who('robber')
                    if o then o.facts.c_cards = 'yes' c:questions('robber') end
                end)
                c:on('tick', function()
                    if not bolting then return end
                    bolting = false -- (a moment after the talking's taken hold of him)
                    local o = c:who('robber')
                    if o and not o.cuffed and c:talking('robber') then c:task('robber', 'flee') end
                end)
                resolve(c, 'robber', function(out)
                    local text = 'Reported drunk: they had been hit and robbed.' .. part(c, out, 'subject')
                    if out.robber == 'arrested' then return text .. part(c, out, 'robber') .. ' He had their cards on him.' end
                    if out.robber and out.robber ~= 'arrested' then return text .. part(c, out, 'robber') end
                    return text .. ' Nobody was arrested for it.'
                end)
            end,
        },

        -- ── Drunk, and wanted. ───────────────────────────────────────────────────────────────────────────────────
        wanted = {
            weight = 2,
            setup = function(c)
                people(c, { wanted = true, demeanor = 'rude' }, {
                    c_ok = { "I'm fine! Why's everyone... I'm FINE. Go and catch a real criminal." },
                    c_drink = { "None of your business. A few. It's a free country." },
                    c_home = { "Wherever I like. I'll walk. I'm not getting in your car." },
                }, {
                    c_what = { "Shouting at people going past for half an hour. Now they've sat down. They've had a skinful." },
                    c_long = { "Half an hour of the shouting. Then this." },
                }, { label = 'A can', prop = 'prop_amb_beer_bottle', text = 'A can of strong lager, half full, and a bag of shopping knocked over.' })
                card(c)
                wire(c)
                breath(c, math.random(12, 20) / 100)
                local rolled, bolting, fighting, left = false, false, false, 0
                local function give_up(line)
                    fighting = false
                    local o = c:who('subject')
                    if o then o.ran, o.gave_up = true, true end -- (done: going for the cuffs won't send them running now)
                    c:done('calm')
                    c:say('subject', line)
                    c:task('subject', 'surrender')
                end
                c:on('act', function(who, action) -- (their ID: the warrant comes up, and they know it has)
                    local o = c:who('subject')
                    if who ~= 'subject' or action ~= 'licence' or rolled or not o or o.cuffed then return end
                    rolled = true
                    local roll = math.random()
                    if roll < 0.3 then
                        fighting, left = true, math.random(25, 45)
                        c:set('fought', true)
                        c:reveal('calm')
                        c:say('subject', "A warrant? You're not taking me anywhere!")
                        c:task('subject', 'shoot') -- (no weapon: fists, on the officer)
                        c:dispatch('Officer needs assistance. Subject is fighting.')
                        c:note('The subject fought officers')
                    elseif roll < 0.5 then
                        bolting = true
                    end
                end)
                c:on('tick', function()
                    local o = c:who('subject')
                    if bolting then
                        bolting = false
                        if o and not o.cuffed and c:talking('subject') then c:task('subject', 'flee') end
                    end
                    if not fighting then return end
                    local health = c:health('subject')
                    left = c:near('subject', 20.0) and left - 1 or left -- (they tire with someone in reach)
                    if health and health > 100 and health < 150 then give_up("Alright! Alright! Get off me!")
                    elseif left <= 0 then give_up("Okay... okay. I'm done. I'm done.") end
                end)
                c:on('hail', function(who)
                    if who == 'subject' and fighting and math.random() < 0.5 then give_up("Alright! Alright! I'll stop!") end
                end)
                c:on('dead', function(who) if who == 'subject' then fighting = false end end)
                resolve(c, 'subject', function(out)
                    local text = 'Drunk in public, and wanted on a warrant.' .. part(c, out, 'subject')
                    if c:get('fought') then text = text .. ' They fought officers.' end
                    local how = out.subject
                    if how == 'released' or how == 'cited' or how == 'warning' or how == 'home' then text = text .. ' The warrant was not acted on.' end
                    return text
                end)
            end,
        },
    },
})
