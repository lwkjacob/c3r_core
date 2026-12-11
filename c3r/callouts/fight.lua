--[[
    c3r callout: FIGHT IN PROGRESS.

    Someone rang in a fight in the street (outside a club or a bar, in a park, in a car park) and didn't stay. On scene: the
    two men, and one witness who saw some of it. The report is the same every time, and the card is too: the witness, each
    man, and where it happened (four units can take one each). The witness always points at the same man (`second`), and
    who really started it is one of five stories:
      started   the first man started it (his phone says he came looking for it); the second only defended himself
      straight  the witness is right: the second man put the first on the ground. He's wanted, and he has a knife
      mutual    both of them, drunk, still swinging when units pull up: both in the wrong
      victim    the man on the ground went for the other with a broken bottle and got punched once
      ran       the witness is right, and the second man runs as units arrive: he's wanted
    The witness is honest, but only saw the end of it in `started` and `victim`. Hands, the ground and pressing the men show
    the rest. It's dealt with when everyone arrested has been taken in, whoever's hurt has been seen to and both men have
    been dealt with (or got away), or both have been heard and every unit has left.

    Points per location: walk them out in game with /c3rplace fight (it writes the location in below).
]]

local FIGHTER_Q = {
    { id = 'c_what', label = 'What happened?', stress = true, press = true },
    { id = 'c_start', label = 'Who threw the first punch?', stress = true, press = true },
    { id = 'c_drink', label = 'Have you been drinking?', stress = true },
    { id = 'c_hands', label = 'Let me see your hands.' },
    { id = 'c_phone', label = "This is your phone. 'I'm going to sort him out.'", needs = { c_phone = true }, stress = true, press = true },
    { id = 'c_bottle', label = 'There was a broken bottle by your hand.', needs = { c_bottle = true }, stress = true, press = true },
}
local WITNESS_Q = {
    { id = 'c_what', label = 'What did you see?' },
    { id = 'c_start', label = 'Did you see how it started?', press = true },
    { id = 'c_know', label = 'Do you know either of them?' },
    { id = 'c_way', label = 'Which way did he go?', needs = { c_ran = true } },
}
local CALLED = { first = 'One of the men', second = 'One of the men' }
local LEFT_FOR = 90 -- s of a brawl with a unit near before one of them goes down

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
    c:objective('witness', 'Talk to the witness', { hint = 'They saw some of it.', blip = 'witness' })
    c:objective('first', 'Talk to the first man', { hint = 'Get them apart.', blip = 'first' })
    c:objective('second', 'Talk to the second man', { hint = 'Get them apart.', blip = 'second' })
    c:objective('ground', 'Look where it happened', { hint = 'Whatever got dropped.', blip = 'ground' })
    c:objective('breakup', 'Break it up', { hidden = true, who = 'all', blip = { 'first', 'second' }, hint = 'Press E beside them, or the PA with your gun out. If they will not stop, the taser will.' })
    c:objective('knife', 'Stop him: he has a knife', { hidden = true, who = 'all', blip = 'second', hint = 'Keep your distance. He gives up if he has to.' })
    c:objective('runner', 'Find the man who ran', { hidden = true, who = 'all', hint = 'Ask the witness which way he went.' })
    c:objective('medic', 'Call paramedics', { hidden = true, who = 'all', hint = 'Radio for an ambulance.' })
    c:objective('decide', 'Deal with it: arrest, ticket or warn, or let them go', { after = { 'first', 'second' }, who = 'all', blip = { 'first', 'second' } })
end

-- Done when: the witness has said what they saw, each man's been asked what happened (or can't be), the ground's been
-- looked at. `points`: what the officer sees the witness point at.
local function wire(c, points)
    c:on('act', function(who, action, arg, src)
        if action ~= 'ask' or arg ~= 'c_what' then return end
        if who == 'first' or who == 'second' then c:done(who) end
        if who == 'witness' then
            c:done('witness')
            if src then c:tell(src, 'The witness', points) end
        end
    end)
    c:on('inspect', function(clue) if clue == 'ground' then c:done('ground') end end)
    c:on('dead', function(who) if who == 'first' or who == 'second' or who == 'witness' then c:done(who) end end)
end

-- Someone's hurt: the ending waits for them. shown: the card says so now.
local function hurt(c, key, shown)
    local list = c:get('hurts') or {}
    list[key] = true
    c:set('hurts', list)
    if not shown then return end
    c:reveal('medic')
    local blips = {}
    for who in pairs(list) do blips[#blips + 1] = who end
    c:blip('medic', blips)
end

-- Someone already down: on the card once a unit's close enough to see it.
local function down(c, key)
    local seen = false
    c:on('build', function() hurt(c, key) end)
    c:on('tick', function()
        if seen or not c:near(key, 20.0) then return end
        seen = true
        hurt(c, key, true)
    end)
end

-- Still at it when units pull up. An order stops them half the time, the taser every time, and after `LEFT_FOR` s with a
-- unit near, one goes down.
local function brawl(c)
    local stopped, ordered, left = false, false, LEFT_FOR
    local function stop(line, who)
        if stopped then return end
        stopped = true
        c:done('breakup')
        if c:who('first') then c:task('first', 'surrender') end
        if c:who('second') then c:task('second', 'surrender') end
        if line then c:say(who or 'first', line) end
        c:note('The fight was broken up')
    end
    local function beaten(key) -- (a ped just made reads 0: not beaten, not there yet)
        local h = c:health(key)
        return h and h > 100 and h < 120
    end
    c:on('build', function()
        c:task('first', 'brawl', 'second')
        c:task('second', 'brawl', 'first')
    end)
    c:on('hail', function(who)
        if stopped or ordered or (who ~= 'first' and who ~= 'second') then return end
        ordered = true
        if math.random() < .5 then stop("Alright! Alright! I'm done!", who)
        else c:say(who, "I'm not finished with him!") end
    end)
    c:on('stunned', function(who)
        if who == 'first' or who == 'second' then
            c:set('tased', true)
            stop("Okay! Okay! I'm done!", who)
        end
    end)
    c:on('dead', function(who) if who == 'first' or who == 'second' then stop() end end)
    c:on('tick', function()
        if stopped then return end
        if c:near('first', 60.0) then c:reveal('breakup') end
        if c:near('first', 120.0) then left = left - 1 end -- (it goes on when someone's there to see it)
        local hit = beaten('second') and 'second' or beaten('first') and 'first'
        if left > 0 and not hit then return end
        hit = hit or 'second'
        stop()
        c:collapse(hit)
        hurt(c, hit, true)
        c:dispatch('One of them is down. Paramedics needed at the scene.')
    end)
end

-- The second man has a knife: a unit within 6 m with nobody talking, 15% he pulls it. Then he gives up once he's hurt, half the time
-- when told to, or after 45-120 s with units still near.
local function may_draw(c)
    local reacted, fighting, left = false, false, 0
    local function surrender(line)
        fighting = false
        local o = c:who('second')
        o.ran, o.gave_up = true, true -- (he's done: going for the cuffs won't send him running now)
        c:set('drawn', false)
        c:done('knife')
        c:say('second', line)
        c:task('second', 'surrender')
    end
    c:on('tick', function()
        local o = c:who('second')
        if not o or o.cuffed or c:get('dead_second') then return end
        if not reacted and c:near('second', 6.0) and not c:talking() then
            reacted = true
            if math.random() < 0.15 then
                fighting, left = true, math.random(45, 120)
                c:set('drawn', true)
                c:reveal('knife')
                c:note('The suspect drew a knife')
                c:task('second', 'shoot')
            end
        end
        if not fighting then return end
        local health = c:health('second')
        left = c:near('second', 45.0) and left - 1 or left
        if health and health > 100 and health < 150 then surrender("Okay! Okay! I'm hurt, I'm done! Don't!")
        elseif left <= 0 then surrender("Alright! I'm dropping it! It's on the ground!") end
    end)
    c:on('hail', function(who)
        if who == 'second' and fighting and math.random() < 0.5 then surrender("Alright! Alright! I'm dropping it!") end
    end)
    c:on('stunned', function(who)
        if who == 'second' and fighting then
            c:set('tased', true)
            surrender("Okay! Okay! I'm done! It's down!")
        end
    end)
    c:on('contact', function(who) if who == 'second' then reacted = true end end)
    c:on('dead', function(who)
        if who ~= 'second' then return end
        if fighting then c:set('drawn', false) end -- (nil: never drawn)
        fighting = false
        c:set('dead_second', true)
        c:done('knife')
    end)
end

-- The second man runs as soon as a unit's within 60 m. The witness can say which way; clear of every unit by 150 m, he's gone.
local function runs(c)
    local off, clear = false, false
    c:on('tick', function()
        local o = c:who('second')
        if not o then return end
        if not off and c:near('second', 60.0) and not c:talking('second') then
            off, clear = true, true
            c:task('second', 'flee')
            c:reveal('runner')
            c:note('One of them ran as units arrived')
            c:say('first', "He's running! He's getting away!")
            local w = c:who('witness')
            if w then
                w.facts.c_ran = 'yes'
                c:questions('witness')
            end
        end
        if clear and not o.cuffed and not c:talking('second') and not c:near('second', 150.0) and not c:get('dead_second') then
            clear = false
            c:remove('second')
        end
    end)
    c:on('act', function(who, action, arg)
        if who == 'witness' and action == 'ask' and arg == 'c_way' then c:blip('runner', 'second') end
    end)
    c:on('contact', function(who) if who == 'second' then c:done('runner') clear = false end end)
    c:on('contact_ended', function(who, outcome) if who == 'second' and outcome == 'fled' then clear = true end end)
    c:on('gone', function(who) if who == 'second' then c:done('runner') end end)
    c:on('dead', function(who) if who == 'second' then c:set('dead_second', true) c:done('runner') end end)
end

--[[ It's over when everyone arrested has been taken in, whoever's hurt has been seen to and both men have been dealt with;
     or both have been heard and every unit has left. ends(out) -> the MDT summary; out[first | second] = 'arrested' |
     'released' | 'cited' | 'warning' | 'fled' | 'dead' | 'pronounced' | 'hospital' | 'treated'; out.left = true. ]]
local function resolve(c, ends)
    local out, taken, seen, away_for, done = {}, {}, {}, 0, false
    local function waiting()
        for k, v in pairs(out) do if v == 'arrested' and not taken[k] then return true end end
        return false
    end
    local LET_GO = { released = true, cited = true, warning = true, fled = true, pronounced = true, hospital = true, treated = true, dead = true }
    local SEEN = { hospital = true, treated = true, pronounced = true, fled = true }
    local function dealt(who) return taken[who] or LET_GO[out[who]] end
    local function reached() -- (gone, arrested or down without a word: nothing left to ask them)
        for _, k in ipairs({ 'first', 'second' }) do if dealt(k) then c:done(k) end end
    end
    local function all_seen()
        for who in pairs(c:get('hurts') or {}) do
            if not (seen[who] or taken[who]) then return false end -- (seen: a ticket afterwards doesn't undo it)
        end
        return true
    end
    local function check()
        reached()
        if done or waiting() then return end
        if not ((dealt('first') and dealt('second') and all_seen()) or out.left) then return end
        done = true
        c:done('decide')
        c:finish(ends(out))
    end
    c:on('act', function(who, action)
        local o = c:who(who)
        if action == 'cuff' and o and o.cuffed then
            out[who] = 'arrested'
            c:custody(who)
        elseif action == 'uncuff' and out[who] == 'arrested' then
            out[who] = nil
            c:hide('custody:' .. who)
        elseif (action == 'cite' or action == 'warn') and out[who] ~= 'arrested' then
            out[who] = action == 'cite' and 'cited' or 'warning'
        end
    end)
    c:on('custody', function(who) taken[who] = true end)
    local function seen_to(who, how)
        out[who] = how
        if SEEN[how] then seen[who] = true end
        c:hide('custody:' .. who)
        if all_seen() then c:done('medic') end
    end
    c:on('gone', function(who)
        if out[who] == 'arrested' then taken[who] = true end
        if out[who] == 'dead' then seen_to(who, 'pronounced') end -- (the coroner's been)
        if (who == 'first' or who == 'second') and not LET_GO[out[who]] and not taken[who] then
            seen_to(who, (c:get('hurts') or {})[who] and 'hospital' or 'fled') -- (hurt: an ambulance the call didn't hear about)
        end
    end)
    c:on('dead', function(who)
        out[who] = 'dead' -- (not taken in now, in cuffs or not)
        c:hide('custody:' .. who)
        if not CALLED[who] then return end
        hurt(c, who, true)
        c:dispatch(('%s is down. Paramedics needed at the scene.'):format(CALLED[who]))
    end)
    c:on('aid', function(who, what)
        if what == 'pronounced' then seen_to(who, 'pronounced')
        elseif what == 'hospital' or what == 'treated' then seen_to(who, what) end
    end)
    c:on('contact_ended', function(who, outcome)
        if out[who] == 'dead' or SEEN[out[who]] and out[who] ~= 'fled' then return end
        if outcome == 'fled' then out[who] = 'fled'
        elseif (outcome == 'released' or outcome == 'cited' or outcome == 'warning') and out[who] ~= 'arrested' then out[who] = outcome end
    end)
    c:on('tick', function() -- (either man in either order: one place to look)
        check()
        local here = c:near(nil, 80.0) or c:near('first', 80.0) or c:near('second', 80.0) or c:talking()
        if c:is_done('first') and c:is_done('second') and not waiting() and not here then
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

local function part(c, out, who)
    local s, how = c:name(who), out[who]
    if how == 'arrested' then return (' %s was arrested.'):format(s) end
    if how == 'cited' or how == 'warning' then return (' %s was given a %s.'):format(s, how == 'cited' and 'ticket' or 'warning') end
    if how == 'released' then return (' %s was spoken to and let go.'):format(s) end
    if how == 'fled' then return (' %s got away.'):format(s) end
    if how == 'hospital' then return (' %s was taken to hospital.'):format(s) end
    if how == 'treated' then return (' %s was seen by paramedics at the scene.'):format(s) end
    if how == 'dead' or how == 'pronounced' then return (' %s died at the scene.'):format(s) end
    return ''
end

-- What the summary says: `what`, then both men, then how it was stopped.
local function report(c, out, what)
    local text = what .. part(c, out, 'first') .. part(c, out, 'second')
    if c:get('tased') then text = text .. ' A taser was used to stop it.' end
    return text
end

-- The three people every story has. spec = { first = { person }, second = { person }, witness = lines, ground = text }.
-- A person: { secret, demeanor, injuries (on the ground hurt), items, weapon, lines }.
local function people(c, spec)
    for _, key in ipairs({ 'first', 'second' }) do
        local p = spec[key]
        local lines = p.lines
        lines.where = lines.where or { "Here. Obviously. Look at the state of me." }
        c:person(key, { at = key, label = key == 'first' and 'First man' or 'Second man', male = true, age = p.age or { 20, 40 },
            secret = p.secret or 'clean', demeanor = p.demeanor or 'rude', items = p.items or {}, weapon = p.weapon,
            injured = p.injuries and true or nil, injuries = p.injuries, scene = 'WORLD_HUMAN_STAND_IMPATIENT', questions = FIGHTER_Q, lines = lines })
    end
    c:person('witness', { at = 'witness', label = 'Witness', age = { 22, 60 }, secret = 'clean', demeanor = 'chatty',
        scene = 'WORLD_HUMAN_STAND_MOBILE', questions = WITNESS_Q, lines = spec.witness })
    c:clue('ground', { at = 'ground', label = 'Where it happened', prop = 'prop_cs_beer_bot_01', text = spec.ground })
end

-- Found on the ground or said by the witness: the man can be asked about it now.
local function put_to(c, key, fact)
    local o = c:who(key)
    if not o then return end
    o.facts[fact] = 'yes'
    c:questions(key)
end

Callout({
    id = 'fight',
    name = 'Fight in progress',
    voice = 'call_fight', -- (dispatch's line for it: lwk_control/tools/make_voice.py)
    priority = 2,
    weight = 1,
    enabled = true,
    reports = {
        'Caller reports a fight in the street. One man is attacking another.',
        "Fight in progress. Caller says a man has gone for another and it's getting worse.",
        "Two men fighting, one may be hurt. Caller didn't stay on the line.",
    },
    -- The points each location needs, in the order /c3rplace fight walks you through them. The first is where the call is
    -- (units are on scene within Config.Callouts.arrive m of it). Outside a club or a bar, in a park, in a car park.
    points = {
        { 'first', 'The first man, where the fight is: on the pavement, the grass or between parked cars.' },
        { 'second', 'The second man, 2 to 4 m from the first: they can reach each other.' },
        { 'witness', 'The witness, 10 to 20 m back: a doorway, a bench or by a car. Out of reach, near enough to have seen it.' },
        { 'ground', 'Where it happened: a spot on the ground between the two men, for whatever got dropped.' },
    },
    -- Add more with /c3rplace fight in game (it writes them here). This one is a rough placeholder (outside the Paleto bar)
    locations = {
        { street = 'Paleto Blvd', at = vector3(-293.78, 6250.79, 31.33), points = {
            first = vector4(-293.78, 6250.79, 31.33, 184.1),
            second = vector4(-293.50, 6248.63, 31.30, 342.3),
            witness = vector4(-301.52, 6254.26, 31.53, 240.4),
            ground = vector4(-293.64, 6249.71, 31.31, 0.0),
        } },
        { street = 'Panorama Dr', at = vector3(1775.69, 3334.94, 41.23), points = {
            first = vector4(1775.69, 3334.94, 41.23, 350.6),
            second = vector4(1776.03, 3336.72, 41.19, 195.2),
            witness = vector4(1776.78, 3329.47, 41.35, 330.6),
            ground = vector4(1777.18, 3335.23, 41.19, 351.2),
        } },
        { street = 'Vinewood Park Dr', at = vector3(918.23, 53.87, 80.90), points = {
            first = vector4(918.23, 53.87, 80.90, 165.0),
            second = vector4(918.21, 52.76, 80.90, 26.1),
            witness = vector4(923.58, 44.93, 81.11, 71.3),
            ground = vector4(918.65, 53.16, 80.90, 47.1),
        } },
        { street = 'Mirror Park Blvd', at = vector3(1213.15, -422.33, 67.57), points = {
            first = vector4(1213.15, -422.33, 67.57, 144.8),
            second = vector4(1212.34, -423.45, 67.54, 326.4),
            witness = vector4(1216.57, -414.60, 67.80, 122.7),
            ground = vector4(1212.65, -422.56, 67.56, 158.5),
        } },
        { street = 'Forum Dr', at = vector3(-170.13, -1537.54, 35.11), points = {
            first = vector4(-170.13, -1537.54, 35.11, 151.1),
            second = vector4(-170.85, -1538.81, 35.12, 339.4),
            witness = vector4(-174.67, -1545.38, 35.13, 342.9),
            ground = vector4(-170.69, -1538.38, 35.12, 338.8),
        } },
    },

    stories = {
        -- ── The first man started it. ────────────────────────────────────────────────────────────────────────────
        started = {
            weight = 3,
            setup = function(c)
                people(c, {
                    first = { secret = 'drunk', lines = {
                        c_what = { "He jumped me! Out of nowhere! Ask them, they saw it!" },
                        c_start = cracks(3, { "Him. Obviously. Look at him." },
                            { { "...Fine. I swung first. He's been seeing my girlfriend. What would you do?", set = { c_admit = 'yes' } } },
                            { "I told you. I swung first." }),
                        c_drink = { "A few. Doesn't make me a liar." },
                        c_hands = { "Both sets of knuckles are split and swollen. Not a mark on his forearms." },
                        c_phone = { { "...Alright. I came down here for him. I wasn't going to do anything. Then he opened his mouth.", set = { c_admit = 'yes' } } },
                    } },
                    second = { secret = 'clean', demeanor = 'nervous', lines = {
                        c_what = { "I was waiting for a taxi. He came at me shouting about his girlfriend. I don't even know her." },
                        c_start = { "Him. He went for me. I hit him back once he wouldn't stop. That's all." },
                        c_drink = { "Two. I was going home." },
                        c_hands = { "One knuckle is red. Both forearms are scraped raw on the outside, where he covered up." },
                    } },
                    witness = {
                        c_what = { "That one was laying into the other one when I came out. Proper laying into him." },
                        c_start = { "No. I came out when I heard shouting, and they were already at it. I only saw the end." },
                        c_know = { "Never seen either of them." },
                    },
                    ground = "Broken glass, and a phone dropped in the scuffle, screen cracked. The lock screen shows a message just sent: 'hes outside. im going to sort him out'. It's the first man's.",
                })
                card(c)
                wire(c, 'They point at the second man.')
                brawl(c)
                c:on('inspect', function(clue) if clue == 'ground' then put_to(c, 'first', 'c_phone') end end)
                resolve(c, function(out)
                    return report(c, out, ('A fight in the street: %s started it, and %s defended himself.'):format(c:name('first'), c:name('second')))
                end)
            end,
        },

        -- ── The witness is right. ───────────────────────────────────────────────────────────────────────────────
        straight = {
            weight = 2,
            setup = function(c)
                people(c, {
                    first = { secret = 'clean', demeanor = 'nervous', injuries = { { 'head', 'wound' } }, lines = {
                        c_what = { "He wanted my phone. I said no. Then I was on the floor. My head..." },
                        c_start = { "Him. I never touched him. I didn't get the chance." },
                        c_drink = { "No. I was walking home from work." },
                        c_hands = { "His knuckles are clean. His palms are scraped from the ground." },
                    } },
                    second = { secret = 'warrant', demeanor = 'rude', weapon = 'WEAPON_KNIFE', items = { 'Folding knife, blade out' }, lines = {
                        c_what = { "He fell over. I was helping him up. You're welcome." },
                        c_start = cracks(3, { "Nobody. He tripped." },
                            { { "...He wouldn't hand it over. So I made him. Happy?", set = { c_admit = 'yes' } } },
                            { "I said. He wouldn't hand it over." }),
                        c_drink = { "None of your business." },
                        c_hands = { "Both sets of knuckles are split and bloody. Not his blood." },
                    } },
                    witness = {
                        c_what = { "That one. He went for him, got him on the floor and kept going. I thought he was going to kill him." },
                        c_start = { "Yes. He asked him for something, the other one shook his head, and then he hit him. No warning." },
                        c_know = { "No. But that one's been hanging round here all week." },
                    },
                    ground = "Broken glass, blood on the pavement, and a cheap watch with its strap snapped. Scuff marks where someone went down hard.",
                })
                card(c)
                wire(c, 'They point at the second man.')
                down(c, 'first')
                may_draw(c)
                resolve(c, function(out)
                    local text = report(c, out, ('An assault in the street: %s attacked %s.'):format(c:name('second'), c:name('first')))
                    if out.second == 'arrested' then text = text .. ' He was wanted on a warrant, and had a knife on him.' end
                    if c:get('drawn') ~= nil then text = text .. ' He drew the knife on officers.' end
                    return text
                end)
            end,
        },

        -- ── Both of them. ───────────────────────────────────────────────────────────────────────────────────────
        mutual = {
            weight = 3,
            setup = function(c)
                people(c, {
                    first = { secret = 'drunk', lines = {
                        c_what = { "He spilled my drink and called me a name. You don't call me that." },
                        c_start = cracks(2, { "Him. Ask anyone." },
                            { { "...We both did. Same time. It just went off.", set = { c_admit = 'yes' } } },
                            { "I said. Both of us." }),
                        c_drink = { "Course I have. It's Saturday." },
                        c_hands = { "Knuckles grazed on both hands. A cut lip, a scratch on his neck." },
                    } },
                    second = { secret = 'drunk', lines = {
                        c_what = { "He got in my face. I don't back down. Never have." },
                        c_start = cracks(2, { "Him! He swung first!" },
                            { { "...Alright. I'd have done it if he hadn't. Happy?", set = { c_admit = 'yes' } } },
                            { "I said. It was both of us." }),
                        c_drink = { "Enough. So what?" },
                        c_hands = { "Knuckles grazed on both hands. A swelling eye." },
                    } },
                    witness = {
                        c_what = { "Both of them. Honestly, both swinging. That one was louder, if that helps." },
                        c_start = { "Shouting, chest to chest, then they both went for it at once. Nobody was the good guy." },
                        c_know = { "No. They came out of the same place together, laughing. Ten minutes later, this." },
                    },
                    ground = "Two broken glasses, a torn-off shirt pocket and a lot of spilled beer.",
                })
                card(c)
                wire(c, 'They point at the second man, then shrug at both.')
                brawl(c)
                resolve(c, function(out) return report(c, out, 'A fight in the street: both men were in it.') end)
            end,
        },

        -- ── The "victim" did it. ────────────────────────────────────────────────────────────────────────────────
        victim = {
            weight = 2,
            setup = function(c)
                people(c, {
                    first = { secret = 'drunk', injuries = { { 'head', 'wound' } }, lines = {
                        c_what = { "He knocked me out! For nothing! Arrest him!" },
                        c_start = { "Him! Look at me! Look who's on the floor!" },
                        c_drink = { "What's that got to do with anything? He hit me!" },
                        c_hands = { "Glass splinters in his right palm, fresh. A smear of blood that isn't from his head." },
                        c_bottle = cracks(2, { "What bottle? Never seen it." },
                            { { "...I was only going to scare him with it. I wasn't going to use it.", set = { c_admit = 'yes' } } },
                            { "I said. Only to scare him." }),
                    } },
                    second = { secret = 'clean', demeanor = 'nervous', lines = {
                        c_what = { "He smashed a bottle and came at me with it. I hit him once. Once. He went down. Is he alright?" },
                        c_start = { "He did. With the bottle. I didn't have time to think." },
                        c_drink = { "One. I was waiting for my friends." },
                        c_hands = { "One knuckle is split. A fresh cut across his forearm, still bleeding: glass." },
                    } },
                    witness = {
                        c_what = { "That one put him down. One punch and he was out on the ground. It was horrible." },
                        c_start = cracks(2, { "I only saw the punch." },
                            { "...I heard glass break first. Before the punch. I didn't see who." },
                            { "I heard glass. That's all." }),
                        c_know = { "No. Neither of them." },
                    },
                    ground = "A broken bottle, only the neck left, the jagged end bloody. It's lying by the hand of the man on the ground.",
                })
                card(c)
                wire(c, 'They point at the second man.')
                down(c, 'first')
                c:on('inspect', function(clue)
                    if clue ~= 'ground' then return end
                    c:set('bottle_seen', true)
                    put_to(c, 'first', 'c_bottle')
                end)
                resolve(c, function(out)
                    local text = report(c, out, ('A fight in the street: %s, reported as the victim, went for %s with a broken bottle and was punched.'):format(c:name('first'), c:name('second')))
                    if out.first == 'hospital' and (c:get('bottle_seen') or (c:who('first') or { facts = {} }).facts.c_admit) then text = text .. ' Charges to follow.' end
                    return text
                end)
            end,
        },

        -- ── He runs. ────────────────────────────────────────────────────────────────────────────────────────────
        ran = {
            weight = 2,
            setup = function(c)
                people(c, {
                    first = { secret = 'clean', demeanor = 'nervous', injuries = { { 'head', 'wound' } }, lines = {
                        c_what = { "He bumped into me, I said watch it, and he just went mental. Where is he?" },
                        c_start = { "Him. I said two words." },
                        c_drink = { "A couple. I'm fine. My head's not." },
                        c_hands = { "His knuckles are clean. Bruising coming up on both forearms." },
                    } },
                    second = { secret = 'warrant', lines = {
                        c_what = { "Nothing happened. I was just walking." },
                        c_start = cracks(2, { "He did. Then I left. Is that a crime?" },
                            { { "...Alright, I hit him. He mouthed off. I ran because of the warrant, not him.", set = { c_admit = 'yes' } } },
                            { "I said. I hit him." }),
                        c_drink = { "No." },
                        c_hands = { "Knuckles split on his right hand. Fresh." },
                    } },
                    witness = {
                        c_what = { "That one. He hit him three or four times, then legged it when he heard the sirens." },
                        c_start = { "They bumped shoulders. The one on the ground said something, and the other one just lost it." },
                        c_know = { "No. Never seen him round here." },
                        c_way = { "That way! Running. He can't have got far." },
                    },
                    ground = "Broken glass, a cap knocked off in the scuffle, and spots of blood on the ground leading the way the runner went.",
                })
                card(c)
                wire(c, 'They point the way the second man ran.')
                down(c, 'first')
                runs(c)
                resolve(c, function(out)
                    local text = report(c, out, ('An assault in the street: %s attacked %s and ran.'):format(c:name('second'), c:name('first')))
                    if out.second == 'arrested' then text = text .. ' He was wanted on a warrant.' end
                    return text
                end)
            end,
        },
    },
})
