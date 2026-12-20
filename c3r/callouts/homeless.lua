--[[
    c3r callout: HOMELESS DISTURBANCE.

    A shop rings in a rough sleeper outside, shouting at customers and refusing to leave. The report is the same every time,
    and the card is too: talk to them, the caller, and look at their belongings (three units can take one each). What's
    really going on is one of four stories:
      moveon    sheltering from the cold; the shop told them where to go and they shouted back. Nothing more: talk them
                into moving on (press them), a warning or a ticket. The caller admits, pressed, how it started
      crisis    a mental health crisis: shouting at voices. A discharge letter and untouched tablets in their bag (or their
                pockets) show it. Paramedics can take them; booking them or leaving them is the officer's call, on record
      robbed    someone kicked their things over and took their rucksack: they're shouting at him. He's round the corner
                going through it. Find him, search him, press him
      wanted    aggressive, and wanted: the ID check shows the warrant. Sometimes they swing (fists) or run
    It's dealt with when everyone arrested has been taken in and the one it's about has been dealt with (moved on, let go,
    ticketed, warned, taken by paramedics or got away); or the caller's been heard, they've been spoken to and every unit
    has left.

    Points per location: walk them out in game with /c3rplace homeless (it writes the location in below).
]]

local SUBJECT_Q = {
    { id = 'c_ok', label = "Are you alright? What's going on?", stress = true, press = true },
    { id = 'c_why', label = 'What happened with the shop?', stress = true, press = true },
    { id = 'c_move', label = "You can't stay here. Will you move on?", stress = true, press = true },
    { id = 'c_meds', label = 'Have you been taking your medication?', needs = { c_meds = true }, stress = true },
    { id = 'c_who', label = 'Who took your things? Which way did he go?', needs = { c_robbed = true } },
}
local CALLER_Q = {
    { id = 'c_what', label = 'What happened?' },
    { id = 'c_long', label = 'How long have they been here?' },
    { id = 'c_ask', label = 'Did you ask them to leave? What did you say?', press = true },
}
local OTHER_Q = {
    { id = 'c_here', label = 'What are you doing round here?', stress = true },
    { id = 'c_took', label = 'Someone says you took their things.', stress = true, press = true },
    { id = 'c_bag', label = 'Whose rucksack is this?', needs = { c_bag = true }, stress = true, press = true },
}
-- UNVERIFIED in play: WORLD_HUMAN_BUM_STANDING is in DurtyFree's scenario list, but no other callout uses it yet.
local STANDING = 'WORLD_HUMAN_BUM_STANDING'
local MODELS = { male = { 'a_m_m_tramp_01', 'a_m_o_tramp_01', 'a_m_m_trampbeac_01' }, female = { 'a_f_m_tramp_01', 'a_f_m_trampbeac_01' } }
local CAMP = 'prop_skid_sleepbag_1'

-- Denies it until pressed `times` times, then gives in; once they have (fact, c_admit by default), says so again.
local function cracks(times, deny, admit, again, fact)
    local n = 0
    return function(o)
        if o.facts[fact or 'c_admit'] then return again end
        n = n + 1
        return n >= times and admit or deny
    end
end

local function card(c)
    c:objective('check', 'Talk to them', { hint = 'Outside the shop.', blip = 'subject' })
    c:objective('caller', 'Talk to the caller', { hint = 'At the shop door.', blip = 'caller' })
    c:objective('camp', 'Look at their belongings', { hint = 'On the ground beside them.', blip = 'camp' })
    c:objective('help', 'Get them help: call paramedics', { hidden = true, who = 'all', blip = 'subject', hint = 'Radio for an ambulance to assess them.' })
    c:objective('other', 'Find who took their things', { hidden = true, who = 'all', blip = 'other', hint = 'Not far. Going through the rucksack.' })
    c:objective('calm', 'Get them under control', { hidden = true, who = 'all', blip = 'subject', hint = 'Tell them to stop: E beside them, or the PA. They tire quickly.' })
    c:objective('decide', 'Deal with it: move them on, arrest, ticket or warn, paramedics, or let them go', { after = { 'check' }, who = 'all', blip = 'subject' })
end

-- Done when: a unit's been beside them, the caller's said what happened, the belongings have been looked at.
local function wire(c)
    c:on('tick', function() if not c:is_done('check') and c:near('subject', 4.0) then c:done('check') end end)
    c:on('contact', function(who) if who == 'subject' then c:done('check') end end)
    c:on('act', function(who, action, arg)
        if who == 'caller' and action == 'ask' and arg == 'c_what' then c:done('caller') end
    end)
    c:on('inspect', function(clue) if clue == 'camp' then c:done('camp') end end)
    c:on('dead', function(who)
        if who == 'caller' then c:done('caller') end
        if who == 'subject' then c:done('check') end
    end)
    c:on('fact', function(who, fact) if who == 'subject' and fact == 'c_moving' then c:set('agreed', true) end end)
end

--[[ It's over when everyone arrested has been taken in and the one it's about (culprit) has been dealt with; or the caller's
     been heard, they've been spoken to and every unit has left.
     ends(out) -> the MDT summary; out[person] = 'arrested' | 'released' | 'cited' | 'warning' | 'fled' | 'dead' | 'pronounced' |
     'hospital' | 'treated'; out.left = true. ]]
local function resolve(c, culprit, ends)
    local out, taken, away_for, done = {}, {}, 0, false
    -- ponytail: someone dead isn't dealt with until the coroner's been (gone), or every unit has left: the same as intox
    local LET_GO = { released = true, cited = true, warning = true, fled = true, hospital = true, treated = true, pronounced = true }
    local function waiting()
        for k, v in pairs(out) do if v == 'arrested' and not taken[k] then return true end end
        return false
    end
    local function check()
        if done or waiting() then return end
        if not (taken[culprit] or LET_GO[out[culprit]] or out.left) then return end
        done = true
        c:done('decide')
        c:finish(ends(out))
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
        if out[who] == 'dead' then out[who] = 'pronounced' end -- (the coroner's been)
        if not out[who] and c:get('patient') == who then out[who] = 'hospital' end -- (an ambulance the call didn't hear about)
        if who == culprit and not out[who] then out[who] = 'fled' end
    end)
    c:on('dead', function(who)
        out[who] = 'dead' -- (not taken in now, in cuffs or not)
        c:hide('custody:' .. who)
        if who == 'subject' then c:done('calm') end
    end)
    c:on('aid', function(who, what)
        if what == 'pronounced' then out[who] = 'pronounced' return end
        if (what == 'hospital' or what == 'treated') and out[who] ~= 'hospital' then
            out[who] = what
            c:hide('custody:' .. who)
            c:done('help')
        end
    end)
    c:on('contact_ended', function(who, outcome)
        if out[who] == 'dead' or out[who] == 'pronounced' or out[who] == 'hospital' or out[who] == 'treated' then return end
        if outcome == 'cancelled' and who == 'subject' and c:get('agreed') and not out[who] then outcome = 'released' end -- (agreed to go: walking off lets them)
        if outcome == 'fled' then out[who] = 'fled'
        elseif (outcome == 'released' or outcome == 'cited' or outcome == 'warning') and out[who] ~= 'arrested' then out[who] = outcome end
        if who == culprit and LET_GO[out[who]] then c:done('decide') end
    end)
    c:on('tick', function()
        check()
        local here = c:near(nil, 80.0) or c:near('subject', 80.0) or c:near('other', 80.0) or c:talking()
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
end

-- One person's part in the summary.
local function part(c, out, who)
    if not c:who(who) then return '' end
    local s, how = c:name(who), out[who]
    local moved = who == 'subject' and c:get('agreed') and ' and agreed to move on' or ''
    if how == 'arrested' then return (' %s was arrested.'):format(s) end
    if how == 'cited' or how == 'warning' then return (' %s was given a %s%s.'):format(s, how == 'cited' and 'ticket' or 'warning', moved) end
    if how == 'released' then return (' %s was spoken to%s.'):format(s, moved ~= '' and moved or ' and let go') end
    if how == 'fled' then return (' %s got away.'):format(s) end
    if how == 'hospital' then return (' %s went with paramedics.'):format(s) end
    if how == 'treated' then return (' %s was seen by paramedics at the scene.'):format(s) end
    if how == 'dead' or how == 'pronounced' then return (' %s died at the scene.'):format(s) end
    if not how and out.left then return (' Units left %s where they were.'):format(s) end
    return ''
end

-- The people every story has. spec: the subject's secret, wanted, demeanor, pockets; lines: theirs; caller: the caller's;
-- camp: the belongings' text.
local function people(c, spec, lines, caller, camp)
    local male, model = spec.male, nil
    if not spec.wanted then -- (someone wanted has their own face)
        if male == nil then male = math.random() < 0.7 end
        local list = male and MODELS.male or MODELS.female
        model = list[math.random(#list)]
    end
    lines.where = lines.where or { "Here. This doorway. Tonight, anyway." }
    lines.live = lines.live or { "Nowhere. Here. Wherever's dry." }
    c:person('subject', { at = 'subject', label = 'Person', male = male, model = model, age = { 25, 65 }, secret = spec.secret,
        wanted = spec.wanted, demeanor = spec.demeanor or 'rude', items = spec.items or {}, pockets = spec.pockets or { 'A few coins', 'A lighter' },
        scene = STANDING, questions = SUBJECT_Q, lines = lines })
    c:person('caller', { at = 'caller', label = 'Caller', age = { 25, 60 }, secret = 'clean', demeanor = 'chatty',
        scene = 'WORLD_HUMAN_STAND_IMPATIENT', questions = CALLER_Q, lines = caller })
    c:clue('camp', { at = 'camp', label = 'Their belongings', prop = CAMP, text = camp })
end

Callout({
    id = 'homeless',
    name = 'Homeless disturbance',
    voice = 'call_homeless',
    priority = 3,
    weight = 1,
    enabled = true,
    reports = {
        'Caller says a homeless person is shouting at customers outside the shop and refusing to leave.',
        'Rough sleeper causing a disturbance outside a store. Staff have asked them to move on.',
        "Someone with a sleeping bag yelling in the street outside the shop. Caller wants them moved on.",
    },
    -- The points each location needs, in the order /c3rplace homeless walks you through them. The first is where the call
    -- is. Skip the optional one with Z: without it, the robbed story doesn't play there.
    points = {
        { 'subject', 'The rough sleeper: on the pavement outside a shop, a few metres from its door. Face the street.' },
        { 'caller', 'The caller, from the shop: in or just outside its doorway.' },
        { 'camp', 'Their belongings: on the ground right beside them, against the shop wall.' },
        { 'other', 'Round a corner, 40 to 150 m off, out of sight of the shop: where someone sits going through a stolen rucksack.', optional = true },
    },
    -- Add more with /c3rplace homeless in game (it writes them here). This one is a rough placeholder (borrowed from the
    -- robbery's Davis Ave store): move it.
    locations = {
        { street = 'Davis Ave', at = vector3(-52.11, -1760.34, 29.14), points = {
            subject = vector4(-52.11, -1760.34, 29.14, 93.8),
            caller = vector4(-48.90, -1757.60, 29.42, 140.0),
            camp = vector4(-52.70, -1759.40, 29.14, 0.0),
            other = vector4(-12.48, -1777.20, 28.66, 263.5),
        } },
        { street = 'Strawberry Ave', at = vector3(126.96, -1305.61, 29.23), points = {
            subject = vector4(126.96, -1305.61, 29.23, 171.2),
            caller = vector4(131.16, -1298.38, 29.23, 164.1),
            camp = vector4(125.38, -1305.59, 29.23, 180.0),
        } },
        { street = 'Red Desert Ave', at = vector3(-1808.39, -1189.18, 13.02), points = {
            subject = vector4(-1808.39, -1189.18, 13.02, 301.6),
            caller = vector4(-1816.15, -1192.12, 14.30, 305.6),
            camp = vector4(-1810.48, -1189.84, 13.02, 317.6),
        } },
        { street = 'Clinton Ave', at = vector3(639.53, 257.85, 103.29), points = {
            subject = vector4(639.53, 257.85, 103.29, 54.9),
            caller = vector4(643.59, 266.30, 103.19, 124.2),
            camp = vector4(638.39, 256.21, 103.15, 96.6),
        } },
        { street = 'Zancudo Ave', at = vector3(1993.00, 3777.81, 32.18), streets = { caller = 'Marina Dr' }, points = {
            subject = vector4(1993.00, 3777.81, 32.18, 129.7),
            caller = vector4(2000.97, 3778.80, 32.18, 197.9),
            camp = vector4(1996.06, 3779.45, 32.18, 140.7),
        } },
    },

    stories = {
        -- ── Just sheltering; the shop wants them gone. ──────────────────────────────────────────────────────────
        moveon = {
            weight = 3,
            setup = function(c)
                people(c, { secret = 'clean' }, {
                    c_ok = { "Alright? No. Three nights I've slept here, nobody minded. Tonight he wants me gone." },
                    c_why = { "I asked a customer for change. That's all. He came out shouting, so I shouted back. I'm not having it." },
                    c_move = cracks(2, { "Where? Every door round here's shut. It's freezing." },
                        { { "...Fine. Fine. I'll go to the shelter. Just let me get my stuff together.", set = { c_moving = 'yes' } } },
                        { "I said I'll go. Give me a minute." }, 'c_moving'),
                }, {
                    c_what = { "Shouting at my customers, swearing, blocking the door. People won't come in." },
                    c_long = { "Three nights now. Tonight's the worst." },
                    c_ask = cracks(2, { "Of course I asked. Politely." },
                        { { "...Alright. I told them to clear off or I'd have them dragged off. Then the shouting started.", set = { c_admit = 'yes' } } },
                        { "I said. I wasn't polite. I've had enough of it." }),
                }, 'A sleeping bag, a few flattened boxes and a carrier bag of clothes. A paper cup with some coins in it. Nothing else.')
                card(c)
                wire(c)
                resolve(c, 'subject', function(out)
                    local text = 'A rough sleeper outside a shop, asked to leave.'
                    if (c:who('caller') or { facts = {} }).facts.c_admit then text = text .. ' The shop had told them to clear off first.' end
                    return text .. part(c, out, 'subject')
                end)
            end,
        },

        -- ── A mental health crisis. ─────────────────────────────────────────────────────────────────────────────
        crisis = {
            weight = 2,
            setup = function(c)
                people(c, { secret = 'clean', demeanor = 'nervous', pockets = { 'A hospital discharge letter, two weeks old', 'A few coins' } }, {
                    c_ok = { "They won't stop. Can you hear them? Tell them to stop. Tell them to STOP." },
                    c_why = { "He's one of them. He watches me through the glass. They all report back. All of them." },
                    c_move = { "I can't move. If I move they know where I am. Here they can see me, so they don't come closer." },
                    c_meds = { { "The tablets? They make me slow. They make me... I stopped. Two weeks. Maybe more. Is that why?", set = { c_stopped = 'yes' } } },
                }, {
                    c_what = { "Shouting at nobody. At the window. At customers. Saying we're spying on them. It's frightening people." },
                    c_long = { "On and off, a couple of days. They were quiet before. This is new." },
                    c_ask = { "I asked them to go. They looked straight through me and started shouting about cameras." },
                }, 'A carrier bag: a hospital discharge letter from two weeks ago, and a bottle of prescribed antipsychotic tablets. Full. None taken.')
                card(c)
                wire(c)
                local function knows()
                    if c:get('known') then return end
                    c:set('known', true)
                    local o = c:who('subject')
                    if o then o.facts.c_meds = 'yes' end
                    c:questions('subject')
                    c:set('patient', 'subject')
                    c:patient('subject')
                    c:reveal('help')
                    c:note('Signs of a mental health crisis: off their prescribed medication')
                    c:dispatch('Copy. Sounds like a mental health crisis. Paramedics can attend and assess them.')
                end
                c:on('inspect', function(clue) if clue == 'camp' then knows() end end)
                c:on('act', function(who, action) if who == 'subject' and action == 'frisk' then knows() end end)
                resolve(c, 'subject', function(out)
                    local text = 'Reported as a disturbance: a mental health crisis.'
                    if c:get('known') then text = text .. ' They had stopped their prescribed medication.' end
                    local how = out.subject
                    if how == 'arrested' then text = text .. (c:get('known') and ' The signs had been found before the arrest.' or ' Nobody spotted they were unwell.')
                    elseif how == 'released' or how == 'cited' or how == 'warning' or (not how and out.left) then
                        text = text .. (c:get('known') and ' No help was called, though the signs had been found.' or ' Nobody spotted they were unwell.')
                    end
                    return text .. part(c, out, 'subject')
                end)
            end,
        },

        -- ── Robbed of everything they own. ──────────────────────────────────────────────────────────────────────
        robbed = {
            weight = 2,
            needs = { 'other' },
            setup = function(c)
                people(c, { secret = 'clean' }, {
                    c_ok = { { "No! He took my bag! Kicked my stuff everywhere, took my bag, and laughed about it.", set = { c_robbed = 'yes' } } },
                    c_why = { { "I wasn't shouting at the shop, I was shouting at HIM. Everything I own was in that bag.", set = { c_robbed = 'yes' } } },
                    c_move = { { "Not without my bag. My papers are in it. My ID. Everything.", set = { c_robbed = 'yes' } } },
                    c_who = function()
                        return { { ("Young lad. He went towards %s. He'll be sat somewhere going through it."):format(c:street('other') or 'the next street'), set = { c_way = 'yes' } } }
                    end,
                }, {
                    c_what = { "Screaming and swearing out front, scaring people off. I didn't see what started it, I was at the till." },
                    c_long = { "Most nights, to be fair. Usually quiet. Never any trouble before." },
                    c_ask = { "I went out to ask them to go, and they were already shouting down the street at someone." },
                }, 'Flattened boxes and a sleeping bag kicked across the pavement, a shoe print on the bag. No rucksack, but a torn-off strap lies here.')
                c:person('other', { at = 'other', label = 'Man', male = true, age = { 18, 35 }, secret = 'nervous', demeanor = 'rude',
                    items = { "A battered rucksack that isn't his: a sleeping bag liner, a tin of tobacco and an ID card in another name" },
                    scene = 'WORLD_HUMAN_SMOKING', questions = OTHER_Q, lines = {
                        c_here = { "Having a smoke. Is that a crime now?" },
                        c_took = cracks(3, { "Took what? Off a tramp? Do I look that desperate?" },
                            { { "...It was a laugh. Alright? It's a bag of junk. It was a laugh.", set = { c_admit = 'yes' } } },
                            { "I said. It was a laugh." }),
                        c_bag = cracks(2, { "Mine. It's old. I've had it years." },
                            { { "...Fine. It's theirs. Give it back then, if it matters that much.", set = { c_admit = 'yes' } } },
                            { "I said. It's theirs." }),
                        where = { "Round here. Home, in a bit." },
                    } })
                card(c)
                wire(c)
                local function hunt()
                    c:reveal('other')
                    if c:get('hunted') then return end
                    c:set('hunted', true)
                    c:dispatch('All units, a theft from a rough sleeper just now. Suspect a young male, on foot, close by.')
                end
                c:on('fact', function(who, fact) if who == 'subject' and (fact == 'c_robbed' or fact == 'c_way') then hunt() end end)
                c:on('inspect', function(clue) if clue == 'camp' then hunt() end end)
                local spoken, bolting = false, false
                c:on('contact', function(who)
                    if who ~= 'other' then return end
                    c:reveal('other')
                    c:done('other')
                    if spoken then return end
                    spoken = true
                    bolting = math.random() < 0.25
                end)
                c:on('act', function(who, action)
                    if who ~= 'other' or action ~= 'frisk' then return end
                    local o = c:who('other')
                    if o then o.facts.c_bag = 'yes' c:questions('other') end
                end)
                c:on('tick', function()
                    if not bolting then return end
                    bolting = false -- (a moment after the talking's taken hold of him)
                    local o = c:who('other')
                    if o and not o.cuffed and c:talking('other') then c:task('other', 'flee') end
                end)
                resolve(c, 'other', function(out)
                    local text = 'Reported as a disturbance: they had been robbed of their belongings.' .. part(c, out, 'subject')
                    if out.other == 'arrested' then return text .. part(c, out, 'other') .. ' He had their rucksack.' end
                    if out.other then return text .. part(c, out, 'other') end
                    return text .. ' Nobody was arrested for the theft.'
                end)
            end,
        },

        -- ── Aggressive, and wanted. ─────────────────────────────────────────────────────────────────────────────
        wanted = {
            weight = 2,
            setup = function(c)
                people(c, { wanted = true }, {
                    c_ok = { "I'm fine. I was fine till he started. Go and arrest him." },
                    c_why = { "He told me to get lost. So I told him where to go. Free country." },
                    c_move = { { "Fine. I'm going. Happy?", set = { c_moving = 'yes' } } },
                }, {
                    c_what = { "Shouting at customers. Kicked the door when I asked them to go. Proper aggressive." },
                    c_long = { "Since this afternoon. Never seen them before today." },
                    c_ask = { "I asked. They kicked the door. That's when I rang you." },
                }, 'A sleeping bag and a rucksack. In the side pocket, a crumpled court letter: a hearing date, months ago.')
                card(c)
                wire(c)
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
                c:on('stunned', function(who) if who == 'subject' and fighting then give_up("Okay! Okay! I'm done!") end end)
                c:on('dead', function(who) if who == 'subject' then fighting = false end end)
                resolve(c, 'subject', function(out)
                    local text = 'A disturbance outside a shop: they were wanted on a warrant.' .. part(c, out, 'subject')
                    if c:get('fought') then text = text .. ' They fought officers.' end
                    local how = out.subject
                    if how == 'released' or how == 'cited' or how == 'warning' or (not how and out.left) then text = text .. ' The warrant was not acted on.' end
                    return text
                end)
            end,
        },
    },
})
