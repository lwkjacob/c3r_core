--[[
    c3r callout: CHILD SERVICES CALL.

    A child services caseworker has had a referral about the children at a house and wants a unit there before they knock.
    The report and the card are the same every time: the caseworker, the door, the neighbour and round the back (four units
    can take one each), then the children, and back to the caseworker with what was found. What's really going on is one of
    four stories:
      neglect   the parent was out all night and the children were left alone, with no food and the power cut off. The
                parent's been drinking, and it's the officer's call which way it goes
      unsafe    the parent's new partner is dealing from the house, with drugs left out beside the children's toys. The
                partner has a warrant, and may run
      custody   the children live with the other parent under a court order. This one kept them after the weekend and the car
                is packed to leave. A check of their ID brings the order up on the radio
      hoax      nothing's wrong: the children are fine. The neighbour made it up, again, over a parking feud
    The children are never in danger on scene and never hurt: officers find them by the back step and the caseworker takes it
    from there. It's dealt with when the children have been seen, the caseworker's been told, whoever's responsible has been
    dealt with and anyone arrested has been taken in; or the caseworker's been heard, the door and the back have been checked
    and every unit has left.

    Points per location: walk them out in game with /c3rplace cps (it writes the location in below).
]]

local WORKER_Q = {
    { id = 'c_why', label = "What's the referral?" },
    { id = 'c_file', label = "What's on file for this family?" },
    { id = 'c_family', label = 'Who lives here?' },
    { id = 'c_update', label = "Here's what we found.", needs = { c_checked = true }, press = true },
}
local PARENT_Q = {
    { id = 'c_kids', label = 'Where are the children?', stress = true },
    { id = 'c_home', label = 'Who else lives here?', stress = true },
    { id = 'c_care', label = 'How have things been at home?', stress = true, press = true },
    { id = 'c_put', label = 'We know what has been going on here.', needs = { c_concern = true }, stress = true, press = true },
}
local NEIGHBOUR_Q = {
    { id = 'c_seen', label = 'When did you last see the children?' },
    { id = 'c_odd', label = 'Anything unusual lately?' },
    { id = 'c_call', label = 'Did you make the call?', needs = { c_anon = true }, stress = true, press = true },
}
local OTHER_Q = { -- (the partner, in `unsafe`)
    { id = 'c_who', label = 'Who are you?', stress = true },
    { id = 'c_live', label = 'Do you live here?', stress = true },
    { id = 'c_put', label = 'We know what is round the back.', needs = { c_concern = true }, stress = true, press = true },
}
local WHY = { "A call came in this morning about the children here: left on their own, not being looked after. I have to see them, and I'd rather not knock alone." }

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
    c:objective('worker', 'Talk to the caseworker', { hint = 'Waiting outside the house.', blip = 'worker' })
    c:objective('door', 'Make contact at the door', { hint = 'Is anyone home?', blip = 'parent' })
    c:objective('neighbour', 'Talk to the neighbour', { hint = 'Next door.', blip = 'neighbour' })
    c:objective('back', 'Check round the back', { hint = 'Gates, windows, the yard.', blip = 'back' })
    c:objective('kids', 'Check on the children', { hidden = true, who = 'all', blip = 'kids', hint = 'Round the back.' })
    c:objective('source', 'Find out who made the report', { hidden = true, blip = 'neighbour', hint = 'Someone close by knows a lot about this house.' })
    c:objective('tell', 'Update the caseworker', { hidden = true, who = 'all', blip = 'worker', hint = 'Still waiting out front.' })
    c:objective('decide', 'Deal with it: arrest, ticket or warn, or let them go', { hidden = true, who = 'all' })
end

-- Something's turned up: the card says to deal with it, and it can be put to the adults at the house.
local function concern(c)
    if c:get('concern') then return end
    c:set('concern', true)
    c:reveal('decide')
    for _, key in ipairs({ 'parent', 'other' }) do
        local o = c:who(key)
        if o then
            o.facts.c_concern = 'yes'
            c:questions(key)
        end
    end
end

-- The report's source is in question: the neighbour can be asked, and the card says so.
local function anon(c)
    if c:get('anon') then return end
    c:set('anon', true)
    c:reveal('source')
    local o = c:who('neighbour')
    if o then
        o.facts.c_anon = 'yes'
        c:questions('neighbour')
    end
end

--[[ Done when: the caseworker's said why they're here, contact's been made at the door (or the door looked at), the neighbour's
     been asked, the back's been looked at. The children are found (the clue revealed) by contact at the door, being asked
     where they are, or the back looked at; checked() when the clue's inspected, and the caseworker can be told.
     s.concern ({ clue = true, fact = true, ['person:fact'] = true }: what reveals the story's own trouble) ]]
local function wire(c, s)
    local function found() c:reveal('kids') end
    local function checked()
        if c:get('checked') then return end
        c:set('checked', true)
        c:done('kids')
        c:done('back')
        c:reveal('tell')
        local o = c:who('worker')
        if o then
            o.facts.c_checked = 'yes'
            c:questions('worker')
        end
    end
    c:on('act', function(who, action, arg)
        if action ~= 'ask' then return end
        if who == 'worker' and arg == 'c_why' then c:done('worker') end
        if who == 'neighbour' and (arg == 'c_seen' or arg == 'c_odd') then c:done('neighbour') end
        if who == 'parent' and arg == 'c_kids' then found() end
    end)
    c:on('contact', function(who)
        if who == 'parent' or who == 'other' then
            c:done('door')
            found()
        end
    end)
    c:on('inspect', function(clue)
        if clue == 'door' then c:done('door') end
        if clue == 'back' then
            c:done('back')
            found()
        end
        if clue == 'kids' then checked() end
        if s.concern[clue] then concern(c) end
    end)
    c:on('fact', function(who, fact)
        if fact == 'c_told' then c:done('tell') end
        if fact == 'c_anon' then anon(c) end
        if s.concern[fact] then concern(c) end
        if s.concern[who .. ':' .. fact] then concern(c) end
    end)
    c:on('gone', function(who)
        if who == 'worker' then
            c:done('worker')
            c:done('tell')
        end
    end)
    c:on('dead', function(who)
        if who == 'worker' or who == 'neighbour' then c:done(who) end
        if who == 'worker' then c:done('tell') end
    end)
end

--[[ It's over when the children have been seen, everyone arrested has been taken in, the one responsible (culprit) has been
     dealt with and the caseworker's been told; or the caseworker's been heard, the door and the back have been checked and
     every unit has left. Letting the culprit go before the children have been seen doesn't count: there's more to find.
     With nothing found against them (no concern raised, no open question about the report), the culprit needs no dealing with.
     ends(out) -> the MDT summary; out[person] = 'arrested' | 'released' | 'cited' | 'warning' | 'fled' | 'dead'; out.left. ]]
local function resolve(c, culprit, ends)
    local out, taken, away_for, done = {}, {}, 0, false
    local function ready() return c:get('checked') end
    local function waiting()
        for k, v in pairs(out) do if v == 'arrested' and not taken[k] then return true end end
        return false
    end
    local LET_GO = { released = true, cited = true, warning = true, fled = true, dead = true }
    local function check()
        if done or waiting() then return end
        -- (nothing found, and nothing on the card still to find out: there's nobody to deal with, as far as anyone knows)
        local unknown = not c:get('concern') and not (c:get('anon') and not c:is_done('source'))
        local dealt = taken[culprit] or LET_GO[out[culprit]] or unknown
        if not (out.left or (c:get('checked') and dealt and c:is_done('tell'))) then return end
        done = true
        c:done('decide')
        c:finish(ends(out))
    end
    local function let_go(who, how) -- (not the culprit, until the children have been seen)
        out[who] = (who ~= culprit or ready()) and how or nil
        if who == culprit and out[who] then c:done('decide') end
    end
    c:on('act', function(who, action)
        local o = c:who(who)
        if action == 'cuff' and o and o.cuffed then
            out[who] = 'arrested'
            c:custody(who)
            if who == culprit then c:hide('decide') end -- (off the card, not done: they can be uncuffed)
        elseif action == 'uncuff' and out[who] == 'arrested' then
            out[who] = nil
            c:hide('custody:' .. who)
            if who == culprit and c:get('concern') then c:reveal('decide') end
        elseif (action == 'cite' or action == 'warn') and out[who] ~= 'arrested' then
            let_go(who, action == 'cite' and 'cited' or 'warning')
        end
    end)
    c:on('custody', function(who) taken[who] = true end)
    c:on('gone', function(who)
        if out[who] == 'arrested' then taken[who] = true end
        if who == culprit and not out[who] then
            out[who] = 'fled'
            c:done('decide')
        end
    end)
    c:on('dead', function(who)
        out[who] = 'dead' -- (not taken in now, in cuffs or not)
        c:hide('custody:' .. who)
        if who == culprit then c:done('decide') end
    end)
    c:on('contact_ended', function(who, outcome)
        if out[who] == 'dead' then return end
        local o = c:who(who)
        if out[who] == 'arrested' and o and not o.cuffed and not taken[who] then -- (told to get out of here: cuffs off, no uncuff)
            out[who] = nil
            c:hide('custody:' .. who)
            if who == culprit and c:get('concern') then c:reveal('decide') end
        end
        if outcome == 'fled' then
            out[who] = 'fled'
            if who == culprit then c:done('decide') end
        elseif (outcome == 'released' or outcome == 'cited' or outcome == 'warning') and out[who] ~= 'arrested' then
            let_go(who, outcome)
        end
    end)
    c:on('tick', function() -- (everything's dealt with in any order: one place to look)
        check()
        local here = c:near(nil, 80.0) or c:near('worker', 80.0) or c:near('parent', 80.0) or c:near('neighbour', 80.0)
            or c:near('other', 80.0) or c:talking()
        if c:is_done('worker') and c:is_done('door') and c:is_done('back') and not waiting() and not here then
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
    if how == 'arrested' then return (' %s was arrested.'):format(s) end
    if how == 'cited' or how == 'warning' then return (' %s was given a %s.'):format(s, how == 'cited' and 'ticket' or 'warning') end
    if how == 'released' then return (' %s was spoken to and let go.'):format(s) end
    if how == 'fled' then return (' %s got away.'):format(s) end
    if how == 'dead' then return (' %s died at the scene.'):format(s) end
    return ''
end

-- What the summary says, whichever story it was. s = the story's table.
local function report(c, out, s)
    local text = 'Child services call: the caseworker was accompanied to the house. The children were not seen.'
    if c:get('checked') then text = (c:get('concern') or not s.unfound) and s.what or s.unfound end
    text = text .. part(c, out, s.culprit)
    for _, who in ipairs({ 'parent', 'other', 'neighbour', 'worker' }) do
        if who ~= s.culprit then text = text .. part(c, out, who) end
    end
    if c:who('worker').facts.c_told then text = text .. ' ' .. s.after(c, out)
    elseif c:get('checked') then text = text .. ' The caseworker was not updated.' end
    return text
end

--[[ One story, from its table. s = { what (the summary's opening), culprit, male (the parent's), parent ({ secret, demeanor,
     flags?, lines }), neighbour (lines), worker (lines; c_update a function of what was found), other? ({ secret, demeanor,
     items, lines }), door, back, kids, car (clue text), door_prop?, back_prop?, kids_prop, concern (what reveals the story's
     trouble: clue ids, facts, or 'person:fact'), unfound? (the summary's opening when nothing was found), after (c, out)
     (the caseworker's part in the summary), setup? (c) } ]]
local function play(c, s)
    s.worker.c_why = s.worker.c_why or WHY
    s.worker.where = s.worker.where or { "I'm with child services. I go where the referrals go." }
    c:person('worker', { at = 'worker', label = 'Caseworker', age = { 28, 55 }, secret = 'clean', demeanor = 'polite', items = {},
        model = math.random() < .5 and 'a_m_y_business_01' or 'a_f_y_business_01',
        scene = 'WORLD_HUMAN_CLIPBOARD', questions = WORKER_Q, lines = s.worker })
    s.parent.lines.where = s.parent.lines.where or { "Nowhere. This is my house." }
    s.parent.lines.live = s.parent.lines.live or { "Right here. With my kids." }
    c:person('parent', { at = 'answer', label = 'Parent', male = s.male, age = { 26, 44 }, home = true, family = true,
        secret = s.parent.secret, demeanor = s.parent.demeanor, flags = s.parent.flags, items = {},
        scene = 'WORLD_HUMAN_STAND_IMPATIENT', questions = PARENT_Q, lines = s.parent.lines })
    s.neighbour.where = s.neighbour.where or { "Nowhere. I live next door." }
    c:person('neighbour', { at = 'neighbour', label = 'Neighbour', age = { 40, 70 }, home = 'neighbour', secret = 'clean',
        demeanor = s.neighbour_demeanor or 'chatty', items = {}, scene = 'WORLD_HUMAN_STAND_IMPATIENT', questions = NEIGHBOUR_Q, lines = s.neighbour })
    if s.other then
        s.other.lines.where = s.other.lines.where or { "Nowhere. I'm just here." }
        c:person('other', { at = 'other', label = 'Person at the house', male = not s.male, age = { 25, 40 }, secret = s.other.secret,
            demeanor = s.other.demeanor, items = s.other.items, scene = 'WORLD_HUMAN_SMOKING', questions = OTHER_Q, lines = s.other.lines })
    end
    c:vehicle('car', { at = 'car', model = 'asea', make = 'Declasse', name = 'Asea', color = 'Silver', paint = 4,
        owner = 'parent', label = 'Car on the drive' })
    c:clue('door', { at = 'door', label = 'The front door', prop = s.door_prop, text = s.door })
    c:clue('back', { at = 'back', label = 'Round the back', prop = s.back_prop, text = s.back })
    c:clue('kids', { at = 'kids', label = 'The children', prop = s.kids_prop, hidden = true, text = s.kids })
    c:clue('car', { on = 'car', label = 'Car on the drive', text = s.car })
    card(c)
    c:blip('decide', s.culprit)
    wire(c, s)
    if s.setup then s.setup(c) end
    resolve(c, s.culprit, function(out) return report(c, out, s) end)
end

-- The caseworker's answer: what they'll do (`how`, for the summary) and what they say.
local function plan(c, how, line)
    c:set('plan', how)
    return { { line, set = { c_told = 'yes' } } }
end

-- The parent's gender, and what the children call them.
local function parent()
    local male = math.random() < .5
    return male, male and 'dad' or 'mum'
end

Callout({
    id = 'cps',
    name = 'Child services call',
    voice = 'call_cps', -- (dispatch's line for it: lwk_control/tools/make_voice.py)
    priority = 2,
    weight = 1,
    enabled = true,
    reports = {
        'Child services caseworker requesting an officer to stand by at a home visit. A referral came in this morning about the children at the address.',
        "Caseworker on scene for an urgent home visit after a report about the children. They're asking for a unit before they knock.",
        'Request from child services: a concern for the children at this address. The caseworker is waiting outside.',
    },
    -- The points each location needs, in the order /c3rplace cps walks you through them ('car': sit in a car).
    -- The first is where the call is (units are on scene within Config.Callouts.arrive m of it).
    points = {
        { 'worker', 'The caseworker, on the pavement outside the house.' },
        { 'neighbour', 'The neighbour, on their own step or lawn next door.' },
        { 'door', 'The front door, on the step: what is on the doorstep lies here.' },
        { 'answer', 'The parent, on the path 2 to 3 m from the front door.' },
        { 'other', 'A second adult at the house, by the side gate or in the front yard, 5 to 10 m from the door. None here? Press Z.', optional = true },
        { 'back', 'A back door or kitchen window, on the ground beside it.' },
        { 'kids', 'Where the children are: a back step or play area round the back, out of sight of the street.' },
        { 'car', 'A car on the drive. Sit in a car parked where it should be.', 'car' },
    },
    -- Add more with /c3rplace cps in game (it writes them here). This one is a rough placeholder (the welfare check's house)
    locations = {
        { street = 'Nikola Pl', at = vector3(1380.09, -578.04, 74.26), points = {
            worker = vector4(1380.09, -578.04, 74.26, 91.0),
            neighbour = vector4(1388.13, -570.01, 74.50, 114.2),
            door = vector4(1386.08, -593.52, 74.47, 229.4),
            answer = vector4(1382.51, -591.09, 74.34, 60.1),
            other = vector4(1383.20, -596.00, 74.20, 60.0),
            back = vector4(1401.20, -597.47, 74.39, 163.2),
            kids = vector4(1400.36, -604.47, 74.49, 230.8),
            car = vector4(1379.74, -597.68, 73.92, 232.3),
        } },
        { street = 'Fudge Ln', at = vector3(1283.10, -1587.28, 51.81), streets = { back = 'Innocence Blvd', kids = 'Innocence Blvd' }, points = {
            worker = vector4(1283.10, -1587.28, 51.81, 25.1),
            neighbour = vector4(1255.48, -1607.36, 53.27, 17.8),
            door = vector4(1286.82, -1604.55, 54.82, 202.7),
            answer = vector4(1289.27, -1603.31, 54.82, 70.6),
            other = vector4(1280.13, -1601.67, 54.23, 329.8),
            back = vector4(1282.13, -1619.98, 54.24, 261.6),
            kids = vector4(1285.52, -1622.96, 54.28, 233.3),
            car = vector4(1272.69, -1608.15, 53.39, 33.2),
        } },
        { street = 'Jamestown St', at = vector3(372.47, -1905.72, 24.76), streets = { back = 'Carson Ave', kids = 'Carson Ave', car = 'Carson Ave' }, points = {
            worker = vector4(372.47, -1905.72, 24.76, 199.4),
            neighbour = vector4(389.56, -1883.78, 25.61, 179.5),
            door = vector4(368.74, -1895.86, 25.18, 300.7),
            answer = vector4(369.61, -1898.53, 25.18, 211.8),
            back = vector4(363.80, -1886.27, 24.80, 102.6),
            kids = vector4(356.92, -1884.89, 24.85, 41.5),
            car = vector4(360.08, -1899.12, 24.16, 208.8),
        } },
        { street = 'Smoke Tree Rd', at = vector3(2217.80, 3311.46, 45.83), points = {
            worker = vector4(2217.80, 3311.46, 45.83, 246.3),
            neighbour = vector4(2177.85, 3323.08, 45.98, 259.3),
            door = vector4(2200.80, 3318.15, 46.93, 259.6),
            answer = vector4(2203.33, 3316.72, 46.23, 287.7),
            back = vector4(2196.49, 3304.75, 46.33, 283.7),
            kids = vector4(2194.37, 3306.84, 46.33, 93.0),
            car = vector4(2214.23, 3308.03, 45.40, 281.6),
        } },
        { street = 'Paleto Blvd', at = vector3(22.08, 6570.01, 31.45), points = {
            worker = vector4(22.08, 6570.01, 31.45, 237.8),
            neighbour = vector4(-8.14, 6554.62, 31.97, 294.6),
            door = vector4(12.97, 6577.58, 32.77, 244.1),
            answer = vector4(14.20, 6579.05, 32.58, 276.9),
            other = vector4(10.85, 6583.61, 32.49, 270.1),
            back = vector4(4.35, 6582.28, 32.72, 186.8),
            kids = vector4(1.13, 6579.58, 32.88, 20.9),
            car = vector4(19.08, 6580.10, 31.63, 227.1),
        } },
    },

    stories = {
        -- ── Left alone overnight. ────────────────────────────────────────────────────────────────────────────────
        neglect = {
            weight = 3,
            setup = function(c)
                local male, p = parent()
                play(c, {
                    what = 'Child services call: two children had been left alone overnight, with no food in the house and the power cut off.',
                    culprit = 'parent',
                    male = male,
                    parent = { secret = 'drunk', demeanor = 'rude', lines = {
                        c_kids = { "Out back. Playing. They're fine. Who called you?" },
                        c_home = { "Just me and the kids. Not that it's your business." },
                        c_care = cracks(3, { "Fine. Everything's fine. Why does everyone keep asking me that?" },
                            { { "...I went out. Just for a couple of hours, and it turned into the whole night. They're old enough. They were fine.", set = { c_admit = 'yes' } } },
                            { "I said. I went out. They were fine." }),
                        c_put = cracks(1, { "I told you." },
                            { { "...Alright. I left them. There was nothing in, and I was going to get something on the way back. I just didn't come back.", set = { c_admit = 'yes' } } },
                            { "I said. I didn't come back." }),
                    } },
                    neighbour = {
                        c_seen = { "This morning, the little one at the window. Waving at me. Nobody else about." },
                        c_odd = { ("The lights have been off for days. And I heard the car come in at seven this morning. %s, I suppose."):format(p == 'dad' and 'Him' or 'Her') },
                        c_call = { "Not me. But I'm glad someone did." },
                    },
                    worker = {
                        c_file = { "First referral on this family. The school flagged the eldest coming in hungry, twice this month." },
                        c_family = { ("The %s and two children, both at primary school. No other adults on file."):format(p) },
                        c_update = function()
                            if c:who('parent').cuffed then return plan(c, 'placed', "Alone all night, and nothing to eat. With the parent arrested, I'll place them with their grandparents tonight.") end
                            return plan(c, 'plan', "Alone all night, and nothing to eat. I'll take them to their grandparents for now, and we'll put a safety plan in place before they come home.")
                        end,
                    },
                    door = 'A long wait before anyone comes. A shut-off notice from the power company is taped to the door, and the hall light is dead.',
                    door_prop = 'prop_cs_envolope_01',
                    back = 'Bins overflowing. Through the kitchen window: the fridge stands open and empty, and empty bottles are lined up on the counter.',
                    back_prop = 'prop_rub_binbag_03',
                    kids = ("Two children on the back step in yesterday's clothes, sharing a dry packet of cereal. They say their %s went out last night and only came back this morning. They're hungry and cold, but not hurt."):format(p),
                    kids_prop = 'prop_mr_raspberry_01',
                    car = 'Parked crooked across the drive, bonnet still warm. Empty cans in the footwell.',
                    concern = { back = true, kids = true, c_admit = true },
                    after = function(c)
                        if c:get('plan') == 'placed' then return 'The caseworker placed the children with their grandparents.' end
                        return 'The caseworker took the children to their grandparents while a safety plan is put in place.'
                    end,
                })
            end,
        },

        -- ── Drugs in the house. ──────────────────────────────────────────────────────────────────────────────────
        unsafe = {
            weight = 2,
            needs = { 'other' },
            setup = function(c)
                local male, p = parent()
                play(c, {
                    what = "Child services call: drugs were being dealt from the house and kept within the children's reach.",
                    culprit = 'other',
                    male = male,
                    parent = { secret = 'clean', demeanor = 'nervous', lines = {
                        c_kids = { "Round the back, playing. They're fine. They're always fine." },
                        c_home = { "Me, the kids. And my partner. They moved in a couple of months ago." },
                        c_care = { "Good. Fine. Busy. My partner's got a lot of friends." },
                        c_put = cracks(2, { "I don't know what you mean. Ask them." },
                            { { "...It's not mine. It's theirs. I told them, never near the kids. I didn't know how to make them go.", set = { c_admit = 'yes' } } },
                            { "I said. It's not mine. I want them gone." }),
                    } },
                    neighbour = {
                        c_seen = { "This afternoon, playing out the back. Lovely kids." },
                        c_odd = { "Cars pulling up at all hours. Ten minutes, then gone. Ever since that new one moved in." },
                        c_call = { "No. But I've thought about it." },
                    },
                    other = { secret = 'warrant', demeanor = 'rude', items = { 'Bag of pills', 'Roll of cash in small notes' }, lines = {
                        c_who = { "A friend. Of the family. What's it to you?" },
                        c_live = { "Sometimes. I stay over. Is that illegal now?" },
                        c_put = cracks(2, { "Nothing's round the back. Some garden furniture." },
                            { { "...It's for a mate. I'm holding it. The kids don't go near it.", set = { c_admit = 'yes' } } },
                            { "I said. I'm holding it for a mate." }),
                    } },
                    worker = {
                        c_file = { "One call last month from a neighbour, about people coming and going at all hours. Nothing came of it." },
                        c_family = { ("The %s and two children. There's talk of a new partner, but nobody's given us a name."):format(p) },
                        c_update = function()
                            local o = c:who('other')
                            if not c:get('concern') then return plan(c, 'note', "They look well enough. I'll note the visitors the neighbour mentioned and come back unannounced.") end
                            if o and o.cuffed then return plan(c, 'plan', "Drugs, right next to their toys. With the partner gone, I'll put a safety plan in place with the parent today.") end
                            return plan(c, 'family', "Drugs, right next to their toys. Until that partner's out of the house, the children stay with family. I'll arrange it now.")
                        end,
                    },
                    door = 'A new reinforced lock and a camera over the door. The step is littered with cigarette ends: plenty of people have stood here.',
                    door_prop = 'prop_amb_beer_bottle',
                    back = "On a garden table: a tray of loose pills, small bags and a set of scales, right beside a child's paddling pool and toys.",
                    back_prop = 'prop_cs_package_01',
                    kids = ("Two children playing in the corner of the yard, clean and fed and happy to chat. They say their %s's friend gets lots of visitors, and they're not allowed near the table."):format(p),
                    kids_prop = 'prop_beachball_02',
                    car = 'Tidy, with a child seat in the back. Nothing out of place.',
                    concern = { back = true, ['other:found'] = true, c_admit = true },
                    unfound = 'Child services call: the children were seen and appeared well. Nothing else was found.',
                    after = function(c)
                        if c:get('plan') == 'note' then return 'The caseworker will make an unannounced visit.' end
                        if c:get('plan') == 'plan' then return 'The caseworker put a safety plan in place with the parent.' end
                        return 'The caseworker moved the children to family until the partner is out of the house.'
                    end,
                })
            end,
        },

        -- ── Kept after the weekend. ──────────────────────────────────────────────────────────────────────────────
        custody = {
            weight = 2,
            setup = function(c)
                local male, p = parent()
                play(c, {
                    what = 'Child services call: the children had been kept past a court-ordered visit, and were about to be taken away.',
                    culprit = 'parent',
                    male = male,
                    parent = { secret = 'nervous', demeanor = 'polite', flags = { 'FAMILY COURT ORDER' }, lines = {
                        c_kids = { "Out the back. We're having a lovely weekend. Is something wrong?" },
                        c_home = { "Just me. The kids are with me this weekend." },
                        c_care = cracks(3, { "Good. Really good. We're having a nice time together. Is that a crime?" },
                            { { "...They're taking them across the country. A new job. I'd see them twice a year. I just wanted... I don't know what I wanted.", set = { c_admit = 'yes' } } },
                            { "I said. I'd have seen them twice a year." }),
                        c_put = cracks(1, { "I don't know what you've heard." },
                            { { "...Yes. I kept them. I was going to drive and keep driving. I know. I know.", set = { c_admit = 'yes' } } },
                            { "I said. I know." }),
                    } },
                    neighbour = {
                        c_seen = { "This morning. Carrying the kids' bikes out to the car." },
                        c_odd = { "They've been loading that car since last night. Off somewhere, I suppose. Every other weekend those kids are here, regular as clockwork." },
                        c_call = { "Me? No. I mind my own business." },
                    },
                    worker = {
                        c_file = { "Separated parents. There's a court order on the file; I'd have to pull it for the details. The call came from a withheld number." },
                        c_family = { ("Two children, and the %s. Run their name if you can: I can't get through to the office."):format(p) },
                        c_update = function()
                            if c:get('concern') then return plan(c, 'return', "Kept past the order, and the car packed to go. I'll take the children back to the other parent myself. Thank you, officer.") end
                            return plan(c, 'review', "They're fine, then. I'll pull the order when I'm back at the office and see where we are.")
                        end,
                    },
                    door = "Bags packed and lined up in the hall, and the children's coats hung ready by the door.",
                    door_prop = 'prop_ld_suitcase_01',
                    back = 'The back yard has been cleared out: toys boxed up, the paddling pool let down and folded.',
                    back_prop = 'prop_cs_cardbox_01',
                    kids = "Two children on the back step with their coats already on. Clean, fed and a little confused. They say they're going on a long holiday, and they haven't been allowed to ring their other parent.",
                    kids_prop = 'prop_bskball_01',
                    car = "Packed to the roof: suitcases, both child seats fitted, and two children's passports on the dash.",
                    concern = { car = true, c_admit = true },
                    unfound = 'Child services call: the children were seen and appeared well. Nothing else was found.',
                    after = function(c)
                        if c:get('plan') == 'return' then return 'The caseworker returned the children to the other parent.' end
                        return 'The caseworker is to review the court order.'
                    end,
                    setup = function(cc)
                        cc:on('act', function(who, action, arg) -- (their ID or name run: the order comes up)
                            local check = action == 'licence' or (action == 'ask' and arg == 'name')
                            if who ~= 'parent' or not check or cc:get('order') then return end
                            cc:set('order', true)
                            cc:dispatch(("Dispatch: be advised, %s is named on a family court order. The children live with the other parent; this weekend's contact ended yesterday at six, and they've been reported not returned."):format(cc:name('parent')))
                            concern(cc)
                        end)
                    end,
                })
            end,
        },

        -- ── Nothing wrong at all. ────────────────────────────────────────────────────────────────────────────────
        hoax = {
            weight = 2,
            setup = function(c)
                local male, p = parent()
                play(c, {
                    what = 'Child services call: the report was false. The children were safe and well looked after.',
                    culprit = 'neighbour',
                    male = male,
                    neighbour_demeanor = 'rude',
                    parent = { secret = 'clean', demeanor = 'polite', lines = {
                        c_kids = { "Out the back doing their homework. Go and say hello, they'll love it." },
                        c_home = { "Me and the two kids. That's it." },
                        c_care = { { "Good. Busy, but good. ...Is this the neighbour again? This is the fourth time.", set = { c_anon = 'yes' } } },
                        c_put = { "Going on? Homework and fish fingers. Ask them." },
                    } },
                    neighbour = {
                        c_seen = { "Never. Never see them. Kept indoors, I expect. You hear things." },
                        c_odd = { "Screaming, all hours. Those kids are never fed, you can see it. Someone should do something." },
                        c_call = cracks(2, { "Me? No. Anyone could have rung." },
                            { { ("...Fine. Yes. That %s parks across my drive every single day. I wanted someone to give them some grief for once."):format(p == 'dad' and 'man' or 'woman'), set = { c_admit = 'yes' } } },
                            { "I said. They park across my drive." }),
                    },
                    worker = {
                        c_file = { { "Three anonymous referrals in two months. All checked, all unfounded. Same words every time.", set = { c_anon = 'yes' } } },
                        c_family = { ("The %s and two children. They're known to the school, and the school's got nothing but good to say."):format(p) },
                        c_update = function()
                            return { { "Fine and well, then. Again. That's the fourth call in the same words. Someone's doing this on purpose.", set = { c_told = 'yes', c_anon = 'yes' } } }
                        end,
                    },
                    door = "A tidy step: the children's boots lined up, and a school newsletter pinned up inside the porch.",
                    door_prop = 'prop_cs_documents_01',
                    back = 'A neat garden: washing on the line, a vegetable patch, a trampoline.',
                    kids = 'Two children doing their homework at a garden table, a juice each. Clean, fed and chatty: they want to show you their spelling test.',
                    kids_prop = 'prop_bskball_01',
                    car = 'Clean. Two child seats in the back, and a bag of new school uniforms.',
                    concern = { ['neighbour:c_admit'] = true },
                    after = function(c)
                        if c:who('neighbour').facts.c_admit then return 'The caseworker closed the referral as malicious.' end
                        return 'The caseworker closed the referral as unfounded.'
                    end,
                    setup = function(cc)
                        cc:on('fact', function(who, fact)
                            if who == 'neighbour' and fact == 'c_admit' then cc:done('source') end
                        end)
                    end,
                })
            end,
        },
    },
})
