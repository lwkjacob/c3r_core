--[[
    c3r callout: NEIGHBOUR DISPUTE.

    Two households, face to face across the fence, and one of them has rung it in. The card is the same every time: separate
    them, look along the fence line, find whoever watched it from across the road, then hear each side out on their own. Kept
    together, neither of them will tell you anything: the other one shouts over every answer. What it's really about is one of four:
      threat    a row over the shared drive: the neighbour took a claw hammer to the caller's car mirror and said the next one
                was their head. The hammer's in his bin. Left face to face with nobody stepping in, he goes for the caller.
      boundary  a new fence, and a neighbour taking a saw to it. Nobody's lying: the old fence was a metre out for thirty years,
                and the survey by his gate says so. A civil matter: talk, not cuffs.
      parcels   the caller's deliveries keep vanishing. The neighbour has been taking them: the caller's dashcam saw him, the
                torn labels are in his recycling and a search finds the last one on him.
      wanted    a petty row over bins. The new neighbour's post comes in three names, and their ID shows a warrant. They may run.
    It's over when whoever's arrested has been taken in and the neighbour has been dealt with (let go, ticketed, warned, or got
    away) with the caller heard; or both have been heard and every unit has left.

    Points per location: walk them out in game with /c3rplace dispute (it writes the location in below).
]]

-- ─── the same in every story ────────────────────────────────────────────────────────────────────────────────────────
-- (press: a question asked while they're together gets a fresh answer once they're apart, not "like I said")
local CALLER_Q = {
    { id = 'c_what', label = 'What happened?', stress = true, press = true },
    { id = 'c_start', label = 'How did this start?', press = true },
    { id = 'c_threat', label = 'What exactly did they say to you?', stress = true, press = true },
    { id = 'c_before', label = 'Has there been trouble between you before?', press = true },
    { id = 'c_survey', label = 'Did you check where the boundary is before you put the fence up?', needs = { c_survey = true }, stress = true, press = true },
}
local NEIGHBOUR_Q = {
    { id = 'c_what', label = 'What happened?', stress = true, press = true },
    { id = 'c_start', label = 'What is this about?', press = true },
    { id = 'c_threat', label = 'Did you threaten them?', stress = true, press = true },
    { id = 'c_hammer', label = 'Your neighbour says you came at them with a hammer.', needs = { c_hammer = true }, stress = true, press = true },
    { id = 'c_parcel', label = 'Whose are the boxes in your recycling?', needs = { c_boxes = true }, stress = true, press = true },
    { id = 'c_name', label = 'Is that the name you go by?', needs = { c_names = true }, stress = true, press = true },
}
local WITNESS_Q = {
    { id = 'c_saw', label = 'Did you see what happened?' },
    { id = 'c_know', label = 'What are they like, the two of them?' },
}

local function pick(list) return list[math.random(#list)] end

-- Denies it until pressed `times` times, then admits it; once admitted, says so again.
local function cracks(times, deny, admit, again)
    local n = 0
    return function(o)
        if o.facts.c_admit then return again end
        n = n + 1
        return n >= times and admit or deny
    end
end

-- Kept together, every answer is shouted over by the other one. Apart (more than 10 m, or either cuffed or in a car), the
-- real answer.
local OTHER = { caller = 'neighbour', neighbour = 'caller' }
local HOT = {
    caller = { "Ask them! Go on, ask them what they did!", "I'm not saying anything with them stood there.", "You see? You see what I have to live next to?" },
    neighbour = { "Whatever they've told you, it's lies. All of it.", "I'm not doing this in front of them.", "Oh, here we go. Poor them." },
}
local JAB = {
    caller = { "Liar!", "Tell them what you did!", "That's not what happened and you know it!" },
    neighbour = { "Don't listen to a word of it!", "Here we go again!", "That's rubbish!" },
}
local function heated(c, who, lines)
    for q, calm in pairs(lines) do
        if q:sub(1, 2) == 'c_' then
            lines[q] = function(o)
                if not c:apart('caller', 'neighbour') and (c:health(OTHER[who]) or 0) > 100 then
                    c:say(OTHER[who], pick(JAB[OTHER[who]]))
                    return HOT[who]
                end
                if type(calm) == 'function' then return calm(o) end
                return calm
            end
        end
    end
    return lines
end

-- Living there: the usual "where are you headed / do you live here / your address" answered as someone at home.
local function at_home(c, point, lines)
    lines.where = lines.where or { "Nowhere. I live here." }
    lines.live = lines.live or { 'Right here.' }
    lines.address = lines.address or function() return { ('This house. On %s.'):format(c:street(point)) } end
    return lines
end

-- Gives someone a fact the officer found elsewhere: the question it opens is there the next time they're spoken to.
local function give(c, key, fact)
    local o = c:who(key)
    if not o then return end
    o.facts[fact] = 'yes'
    c:questions(key)
end

local function people(c, caller, neighbour, witness)
    c:person('caller', { at = 'caller', label = 'Caller', home = true, secret = 'clean', demeanor = caller.demeanor or 'rude',
        male = caller.male, scene = 'WORLD_HUMAN_STAND_IMPATIENT', questions = CALLER_Q, lines = at_home(c, 'caller', heated(c, 'caller', caller.lines)) })
    c:person('neighbour', { at = 'neighbour', label = 'Neighbour', home = 'neighbour', secret = neighbour.secret, demeanor = neighbour.demeanor or 'rude',
        male = neighbour.male, wanted = neighbour.wanted, items = neighbour.items, age = neighbour.age, scene = 'WORLD_HUMAN_STAND_IMPATIENT',
        questions = NEIGHBOUR_Q, lines = at_home(c, 'neighbour', heated(c, 'neighbour', neighbour.lines)) })
    c:person('witness', { at = 'witness', label = 'Witness', secret = 'clean', demeanor = 'chatty', age = { 55, 80 },
        scene = 'WORLD_HUMAN_STAND_MOBILE', questions = WITNESS_Q, lines = witness })
    c:vehicle('car', { at = 'car', model = 'stanier', make = 'Vapid', name = 'Stanier', color = 'Black', paint = 0,
        label = "The caller's car", owner = 'caller', locked = true })
end

local function evidence(c, fence, gate, car)
    c:clue('fence', { at = 'fence', label = 'The fence line', text = fence })
    c:clue('gate', { at = 'gate', label = 'By the neighbour\'s gate', prop = 'prop_cs_rub_binbag_01', text = gate })
    c:clue('car', { on = 'car', label = "The caller's car", text = car })
end

local function card(c)
    c:objective('apart', 'Separate them', { hint = 'Out of earshot of each other: more than 10 m apart.', blip = { 'caller', 'neighbour' } })
    c:objective('fence', 'Look along the fence line', { hint = 'Whatever they are arguing over.', blip = 'fence' })
    c:objective('witness', 'Talk to the neighbour across the road', { hint = 'They were watching.', blip = 'witness' })
    c:objective('caller', 'Hear the caller out', { after = { 'apart' }, blip = 'caller', hint = 'Where the neighbour cannot hear.' })
    c:objective('neighbour', 'Hear the neighbour out', { after = { 'apart' }, blip = 'neighbour', hint = 'Where the caller cannot hear.' })
    c:objective('weapon', 'Find what he swung', { hidden = true, blip = 'gate', hint = 'He got rid of it when he saw the lights.' })
    c:objective('plan', 'Read the survey', { hidden = true, blip = 'gate', hint = 'The neighbour says it shows where the line is.' })
    c:objective('boxes', 'Check his recycling', { hidden = true, blip = 'gate', hint = 'By his gate.' })
    c:objective('id', 'Find out who they really are', { hidden = true, blip = 'neighbour', hint = 'Their ID, or a name check.' })
    c:objective('decide', 'Deal with it: arrest, ticket or warn, or advise them both', { after = { 'caller', 'neighbour' }, who = 'all',
        blip = { 'neighbour', 'caller' } })
end

-- Done when: they're out of each other's earshot with a unit there; each says what happened while the other can't hear;
-- the fence is looked at; the witness says what they saw.
local function wire(c)
    c:on('tick', function()
        if not c:is_done('apart') and c:near(nil, 60.0) and c:apart('caller', 'neighbour') then c:done('apart') end
    end)
    c:on('act', function(who, action, arg)
        if action ~= 'ask' then return end
        if (who == 'caller' or who == 'neighbour') and arg == 'c_what' and c:apart('caller', 'neighbour') then c:done(who) end
        if who == 'witness' and arg == 'c_saw' then c:done('witness') end
    end)
    c:on('inspect', function(clue) if clue == 'fence' then c:done('fence') end end)
    local function out_of_it(who) -- (nobody left to hear: leaving ends it)
        if who == 'caller' or who == 'neighbour' then c:done(who) end
        if who == 'witness' then c:done('witness') end
    end
    c:on('dead', out_of_it)
    c:on('gone', out_of_it)
end

-- Found: the hidden objective on the card and done (it may be found before anyone says to look).
local function found(c, id)
    c:reveal(id)
    c:done(id)
end

-- Heard from the street as the first unit gets close.
local function shouting(c, lines)
    local said = false
    c:on('tick', function()
        if said or not c:near(lines[1][1], 30.0) then return end
        said = true
        for _, l in ipairs(lines) do c:say(l[1], l[2]) end
    end)
end

--[[ It's over when nobody arrested is still waiting to be taken in and the neighbour is dealt with (taken in, let go, ticketed,
     warned, got away, dead) with the caller dealt with or heard; or both have been heard and every unit has left.
     ends(out) -> the story's part of the MDT summary; what happened to each of them is added after it.
     out[person] = 'arrested' | 'released' | 'cited' | 'warning' | 'fled' | 'dead'; out.left = true. ]]
local function part(c, out, who)
    local s, how = c:name(who), out[who]
    if how == 'arrested' then return (' %s was arrested.'):format(s) end
    if how == 'cited' or how == 'warning' then return (' %s was given a %s.'):format(s, how == 'cited' and 'ticket' or 'warning') end
    if how == 'released' then return (' %s was spoken to and let go.'):format(s) end
    if how == 'fled' then return (' %s got away.'):format(s) end
    if how == 'dead' then return (' %s died at the scene.'):format(s) end
    return ''
end
local function resolve(c, ends)
    local out, taken, away_for, done = {}, {}, 0, false
    local LET_GO = { released = true, cited = true, warning = true, fled = true, dead = true }
    local function waiting()
        for k, v in pairs(out) do if v == 'arrested' and not taken[k] then return true end end
        return false
    end
    local function settled(who) return taken[who] or LET_GO[out[who]] end
    local function check()
        if done or waiting() then return end
        local dealt = settled('neighbour') and (settled('caller') or (c:is_done('caller') and not c:talking('caller')))
        if not (dealt or out.left) then return end
        done = true
        c:done('decide')
        c:finish(ends(out) .. part(c, out, 'neighbour') .. part(c, out, 'caller'))
    end
    c:on('act', function(who, action)
        if who ~= 'caller' and who ~= 'neighbour' then return end
        local o = c:who(who)
        if action == 'cuff' and o and o.cuffed then
            out[who] = 'arrested'
            c:custody(who)
            if who == 'neighbour' then c:done('decide') end
        elseif action == 'uncuff' and out[who] == 'arrested' then
            out[who] = nil
            c:hide('custody:' .. who)
        elseif (action == 'cite' or action == 'warn') and out[who] ~= 'arrested' then
            out[who] = action == 'cite' and 'cited' or 'warning'
        end
    end)
    c:on('custody', function(who) taken[who] = true end)
    c:on('gone', function(who)
        if who ~= 'caller' and who ~= 'neighbour' then return end
        if out[who] == 'arrested' then taken[who] = true
        elseif not out[who] then out[who] = 'fled' end
    end)
    c:on('dead', function(who)
        if who ~= 'caller' and who ~= 'neighbour' then return end
        out[who] = 'dead' -- (not taken in now, in cuffs or not)
        c:hide('custody:' .. who)
    end)
    c:on('contact_ended', function(who, outcome)
        if who ~= 'caller' and who ~= 'neighbour' then return end
        if out[who] == 'dead' then return end
        if out[who] == 'arrested' then
            local o = c:who(who)
            if o and o.cuffed then return end
            out[who] = nil -- (cuffs off with "get out of here": not under arrest any more)
            c:hide('custody:' .. who)
        end
        if outcome == 'fled' then out[who] = 'fled'
        elseif outcome == 'cited' or outcome == 'warning' then out[who] = outcome
        elseif outcome == 'released' and not out[who] then out[who] = 'released' end -- ('cancelled', walked off: nothing decided)
    end)
    c:on('tick', function()
        check()
        local here = c:near(nil, 80.0) or c:near('neighbour', 80.0) or c:talking()
        local through = (c:is_done('caller') or settled('caller')) and (c:is_done('neighbour') or settled('neighbour'))
            or taken.neighbour or out.neighbour == 'fled' -- (taken in, or gone: the caller left unheard is the officer's call)
        if through and not waiting() and not here then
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

local function list(on) return on[1] and (' Recorded: ' .. table.concat(on, ', ') .. '.') or '' end

Callout({
    id = 'dispute',
    name = 'Neighbour dispute',
    voice = 'call_dispute', -- (dispatch's line for it: lwk_control/tools/make_voice.py)
    priority = 3,
    weight = 1,
    enabled = true,
    reports = {
        'Caller reports a row with the neighbour over the fence. It is getting nasty and they want police there.',
        'Two neighbours shouting at each other in their front gardens. Caller says the other one threatened them.',
        "Neighbour dispute. Caller says the people next door won't leave it alone and they're worried it will turn physical.",
    },
    -- The points each location needs, in the order /c3rplace dispute walks you through them. The first is where the call is
    -- (units are on scene within Config.Callouts.arrive m of it).
    points = {
        { 'caller', 'The caller who rang it in: in their own front garden, at the fence or hedge between the two houses.' },
        { 'neighbour', 'The neighbour they are arguing with: on the other side of that fence, face to face with the caller, within 10 m.' },
        { 'fence', 'The fence line between the two gardens: on the ground at the spot they are arguing over.' },
        { 'gate', "The neighbour's front gate: on the ground by their bins." },
        { 'car', "The caller's car, on their drive or at the kerb outside. Sit in a car parked there.", 'car' },
        { 'witness', 'Someone across the road, on their own doorstep, watching. Nobody there? Press Z.', optional = true },
    },
    -- Add more with /c3rplace dispute in game (it writes them here).
    locations = {
        { street = 'East Mirror Dr', at = vector3(1257.17, -608.77, 69.20), points = {
            caller = vector4(1257.17, -608.77, 69.20, 349.5),
            neighbour = vector4(1255.57, -604.63, 69.25, 200.1),
            fence = vector4(1257.10, -606.07, 69.14, 210.6),
            gate = vector4(1259.93, -612.10, 69.54, 32.9),
            car = vector4(1261.14, -619.14, 68.45, 298.2),
        } },
        { street = 'Procopio Dr', at = vector3(42.55, 6657.40, 31.70), points = {
            caller = vector4(42.55, 6657.40, 31.70, 278.0),
            neighbour = vector4(48.60, 6658.20, 31.75, 98.0),
            fence = vector4(45.20, 6657.60, 31.67, 90.0),
            gate = vector4(50.09, 6649.33, 31.59, 40.0),
            car = vector4(22.93, 6660.40, 31.00, 180.0),
        } },
        { street = 'Algonquin Blvd', at = vector3(1865.80, 3804.40, 32.91), points = {
            caller = vector4(1865.80, 3804.40, 32.91, 117.0),
            neighbour = vector4(1863.00, 3802.80, 32.90, 297.0),
            fence = vector4(1864.40, 3803.60, 32.82, 117.0),
            gate = vector4(1858.20, 3794.00, 33.11, 45.0),
            car = vector4(1898.50, 3803.40, 31.80, 0.0),
        } },
    },

    stories = {
        -- ── A hammer, over the shared drive. ────────────────────────────────────────────────────────────────────────
        threat = {
            weight = 3,
            setup = function(c)
                local hammer = false -- (found in his bin: he can't keep denying it)
                local asked = 0
                people(c, { lines = {
                    c_what = { { "He came at me with a hammer. A claw hammer. Smashed my mirror off and said the next one was my head.", set = { c_hammer = 'yes' } } },
                    c_start = { "I parked across the end of the drive for ten minutes. Ten minutes, unloading the shopping. He came out already shouting." },
                    c_threat = { { "'The next one's your head.' Word for word. Then he saw your lights coming and threw the hammer in his bin.", set = { c_hammer = 'yes' } } },
                    c_before = { "Parking. Always parking. He thinks the shared drive is his." },
                }, male = true }, { male = true, secret = math.random() < .5 and 'drunk' or 'clean', lines = {
                    c_what = { "We had words about the drive. That's all. Words." },
                    c_start = { "They block the drive. Every day. Some of us have a job to get to." },
                    c_threat = cracks(3, { "I never threatened anybody. I raised my voice.", "Threatened? I told them to move their car." },
                        { { "...I lost my temper. I said things. I didn't mean them.", set = { c_admit = 'yes' } } },
                        { "I've said. I lost my temper." }),
                    c_hammer = function(o)
                        if o.facts.c_admit then return { "It's my hammer. I've said. I never touched them with it." } end
                        asked = asked + 1
                        if hammer or asked >= 3 then
                            return { { "...It's my hammer. I was fixing the gate. I went for the car, not them. I'd never hit them.", set = { c_admit = 'yes' } } }
                        end
                        return { "What hammer? Search me. Go on, search me." }
                    end,
                } }, {
                    c_saw = { { "The big fella was waving something at the other one. A hammer, I think. Then the car mirror went flying.", set = { c_hammer = 'yes' } } },
                    c_know = { "They've been at it for months over that drive. It was only a matter of time." },
                })
                evidence(c, 'A low fence down the middle of a shared drive. Shopping bags dropped at the end of it, a box of eggs smashed on the paving.',
                    'Bin bags by the gate. Shoved in the top of one: a claw hammer, with a sliver of black plastic caught in its claw.',
                    "The driver's wing mirror is hanging off by its wires, the glass all over the drive. Hit hard, from the side.")
                card(c)
                wire(c)
                shouting(c, { { 'neighbour', "Move it! Move it, or I'll move it for you!" }, { 'caller', "Don't you come near me!" } })
                c:on('fact', function(_, fact)
                    if fact ~= 'c_hammer' then return end
                    c:reveal('weapon')
                    give(c, 'neighbour', 'c_hammer')
                end)
                c:on('inspect', function(clue)
                    if clue == 'gate' then
                        hammer = true
                        found(c, 'weapon')
                        give(c, 'neighbour', 'c_hammer')
                    elseif clue == 'car' then
                        c:set('mirror', true)
                    end
                end)
                -- Left face to face with officers there and nobody stepping in, it turns physical. Shouted at to stop, half the
                -- time he does; the second time, or a taser, always; and it burns out by itself after half a minute.
                local wound, fighting, ordered, for_s = 0, false, false, 0
                local function stop(line)
                    if not fighting then return end
                    fighting = false
                    if c:who('neighbour') then c:task('neighbour', 'surrender') end
                    if c:who('caller') then c:task('caller', 'surrender') end
                    if line then c:say('neighbour', line) end
                    c:note('The fight was broken up')
                end
                c:on('tick', function()
                    if fighting then
                        if c:near('neighbour', 60.0) then for_s = for_s + 1 end
                        local h1, h2 = c:health('neighbour'), c:health('caller')
                        if for_s >= 30 or (h1 and h1 > 0 and h1 < 150) or (h2 and h2 > 0 and h2 < 150) then stop("Alright! Alright! I'm done!") end
                        return
                    end
                    if c:get('swung') or c:is_done('apart') then return end
                    if not c:near('neighbour', 30.0) or c:talking() then wound = 0 return end -- (someone stepping in calms it)
                    wound = wound + 1
                    if wound == 20 then c:say('neighbour', "Say that again. Go on. Say it to my face.") end
                    if wound < 40 then return end
                    fighting = true
                    c:set('swung', true)
                    c:task('neighbour', 'brawl', 'caller')
                    c:task('caller', 'brawl', 'neighbour')
                    c:dispatch('Units at the neighbour dispute: it has turned physical.')
                    c:note(('%s went for %s in front of officers'):format(c:name('neighbour'), c:name('caller')))
                end)
                c:on('hail', function(who)
                    if not fighting or (who ~= 'neighbour' and who ~= 'caller') then return end
                    if ordered or math.random() < .5 then stop("Alright! Alright! I'm done!")
                    else c:say('neighbour', "Stay out of it! This is between me and them!") end
                    ordered = true
                end)
                c:on('stunned', function(who)
                    if who ~= 'neighbour' and who ~= 'caller' then return end
                    c:set('tased', true)
                    stop("Okay! Okay! I'm done!")
                end)
                c:on('dead', function() stop() end)
                resolve(c, function(out)
                    local a, b = c:name('neighbour'), c:name('caller')
                    local on = {}
                    if hammer then on[#on + 1] = 'the hammer in his bin' end
                    if c:get('mirror') then on[#on + 1] = 'the smashed mirror' end
                    if c:who('witness') and c:who('witness').facts.c_hammer then on[#on + 1] = "the witness's account" end
                    if c:who('neighbour').facts.c_admit then on[#on + 1] = 'his admission' end
                    local text = ('Neighbour dispute over a shared drive: %s threatened %s with a claw hammer and smashed their car mirror.'):format(a, b)
                    if not (hammer or c:who('neighbour').facts.c_admit or c:who('caller').facts.c_hammer) then
                        text = ('Neighbour dispute over a shared drive between %s and %s.'):format(a, b)
                    end
                    if c:get('swung') then text = text .. (' %s went for %s in front of officers.'):format(a, b) end
                    if c:get('tased') then text = text .. ' A taser was used to stop it.' end
                    return text .. list(on)
                end)
            end,
        },

        -- ── A fence a metre out, for thirty years. ─────────────────────────────────────────────────────────────────────
        boundary = {
            weight = 3,
            setup = function(c)
                people(c, { demeanor = 'polite', lines = {
                    c_what = { "I put a new fence up last weekend. Today he's out there with a saw, cutting through it. My fence!" },
                    c_start = { "He says it's on his land. It's exactly where the old one was. I put it back where it always was." },
                    c_threat = { "He said he'd have the whole lot down by tonight. And me with it, if I got in the way." },
                    c_before = { "Never a cross word in five years. Then the fence." },
                    c_survey = cracks(2, { "A survey? I didn't need a survey. I went by the old fence." },
                        { { "...No. I didn't check. If that peg's right, then the old fence was wrong. For thirty years.", set = { c_admit = 'yes' } } },
                        { "I've said. I went by the old fence." }),
                } }, { male = true, secret = 'clean', lines = {
                    c_what = { { "It's on my land. I've got a survey that says so. I asked them to wait for it and they didn't.", set = { c_survey = 'yes' } } },
                    c_start = { { "The old fence was a metre over. Always was. I paid for a survey so we could do it properly. It's by my gate.", set = { c_survey = 'yes' } } },
                    c_threat = { "I said I'd take the part on my land down. My land. I never said I'd lay a finger on anyone." },
                } }, {
                    c_saw = { "The one in the cap was sawing at the fence, the other one was trying to get the saw off him. Nobody hit anybody." },
                    c_know = { { "Old Mr Hale put the first fence up in the nineties. Put it up crooked. Everyone said so at the time.", set = { c_crooked = 'yes' } } },
                })
                evidence(c, 'A new fence panel half sawn through, sawdust on the grass and a hand saw dropped beside it. A small orange survey peg pokes out of the lawn, a metre on the caller\'s side.',
                    "An open envelope from a land surveyor, tucked between the bin bags. The plan inside puts the boundary a metre into the caller's garden, marked with a peg.",
                    "Fence offcuts and a receipt from a builders' merchant on the back seat, dated last Saturday.")
                card(c)
                wire(c)
                shouting(c, { { 'neighbour', "It's MY land! Read the plan!" }, { 'caller', "Put that saw down! That's my fence!" } })
                local function survey()
                    c:reveal('plan')
                    give(c, 'caller', 'c_survey')
                end
                c:on('fact', function(_, fact) if fact == 'c_survey' then survey() end end)
                c:on('inspect', function(clue)
                    if clue == 'fence' then c:set('peg', true) survey() end
                    if clue == 'gate' then
                        c:set('plan', true)
                        found(c, 'plan')
                        give(c, 'caller', 'c_survey')
                    end
                end)
                resolve(c, function(out)
                    local a, b = c:name('neighbour'), c:name('caller')
                    local text = ('Neighbour dispute over a fence line between %s and %s: a civil matter.'):format(a, b)
                    if c:get('plan') or c:get('peg') then text = text .. (" The survey puts the new fence on %s's land."):format(a) end
                    if c:who('caller').facts.c_admit then text = text .. (' %s admitted not checking the boundary first.'):format(b) end
                    if out.neighbour == 'cited' then text = text .. (' %s cut into the fence before it was settled.'):format(a) end
                    if out.neighbour == 'arrested' or out.caller == 'arrested' then text = text .. ' An arrest was made over a civil matter.' end
                    return text
                end)
            end,
        },

        -- ── The parcels. ───────────────────────────────────────────────────────────────────────────────────────────────
        parcels = {
            weight = 2,
            setup = function(c)
                local dashcam, labels, asked = false, false, 0
                people(c, { demeanor = 'chatty', lines = {
                    c_what = { { "My parcels. Five this month, gone off my step. Today I saw him walk off with one. I went round and he slammed the door in my face.", set = { c_seen = 'yes' } } },
                    c_start = { "The parcels. The tracking says delivered, and there's nothing there. Every time." },
                    c_threat = { "He told me to get off his property or he'd put me off it." },
                    c_before = { "I asked him straight, a week ago. He said it was kids. So I put a camera in my car, pointed at my door." },
                } }, { male = true, secret = 'nervous', demeanor = 'polite', age = { 40, 65 },
                    items = { 'Boxed wireless earbuds, the delivery label addressed to the house next door' }, lines = {
                    c_what = { "They're accusing me of stealing. Me. I've lived here eleven years." },
                    c_start = { "Kids. It'll be kids. They go up and down this street on bikes all day." },
                    c_threat = { "I told them to get off my property. That's not a threat. That's my property." },
                    c_parcel = function(o)
                        if o.facts.c_admit then return { "I've said. I'll give it all back." } end
                        asked = asked + 1
                        local proof = (dashcam and 1 or 0) + (labels and 1 or 0) + (o.facts.found and 1 or 0)
                        if asked + proof >= 3 then
                            return { { "...I'll give them back. All of them. It's been a bad year. Please, not in front of the whole street.", set = { c_admit = 'yes' } } }
                        end
                        return { "Those are mine. I order a lot of things." }
                    end,
                } }, {
                    c_saw = { { "I saw him come out of their gate this afternoon with a box under his arm. I thought he was taking it in for them.", set = { c_seen = 'yes' } } },
                    c_know = { "He's a quiet man. Lost his job in the spring, I think. The other one's nice enough." },
                })
                evidence(c, "A low fence and a gate between the two front paths. The caller's front step is a few strides from the neighbour's gate.",
                    "Flattened delivery boxes in his recycling bag, the labels torn off. One label is only half gone: it has the caller's name and address on it.",
                    "A dashcam on the windscreen, aimed at the caller's front door. Played back: this afternoon, the neighbour walks up the path, lifts a parcel off the step and carries it home.")
                card(c)
                wire(c)
                shouting(c, { { 'caller', "I SAW you! I saw you take it!" }, { 'neighbour', "Get off my property!" } })
                c:on('fact', function(_, fact) if fact == 'c_seen' then c:reveal('boxes') end end)
                c:on('inspect', function(clue)
                    if clue == 'gate' then
                        labels = true
                        found(c, 'boxes')
                        give(c, 'neighbour', 'c_boxes')
                    elseif clue == 'car' then
                        dashcam = true
                        c:reveal('boxes')
                        give(c, 'neighbour', 'c_boxes')
                    end
                end)
                resolve(c, function(out)
                    local a, b = c:name('neighbour'), c:name('caller')
                    local on = {}
                    if dashcam then on[#on + 1] = 'the dashcam footage' end
                    if labels then on[#on + 1] = 'the torn labels in his recycling' end
                    if c:who('neighbour').facts.found then on[#on + 1] = 'the parcel he had on him' end
                    if c:who('neighbour').facts.c_admit then on[#on + 1] = 'his admission' end
                    if not on[1] then return ('Neighbour dispute over missing parcels. Nothing was found to show who took them.') end
                    return ("Neighbour dispute: %s had been taking %s's parcels."):format(a, b) .. list(on)
                end)
            end,
        },

        -- ── Bins, and a name that isn't theirs. ────────────────────────────────────────────────────────────────────────
        wanted = {
            weight = 2,
            setup = function(c)
                people(c, { lines = {
                    c_what = { "Their bins. On my bit of pavement, every week. I moved them back, and out they came screaming at me." },
                    c_start = { "Since they moved in. Six weeks. Bins, leaves, parking. Everything." },
                    c_threat = { "Said I'd regret touching their things. Said they know people." },
                    c_before = { { "I don't even know their name. The post that comes for that house is in three different names.", set = { c_names = 'yes' } } },
                } }, { wanted = true, lines = { -- (someone on file with a warrant: their gender is theirs, so nobody says he or she)
                    c_what = { "The bins. I put my bins out, they move my bins. I'm sick of it." },
                    c_start = { "They've had it in for me since the day I moved in." },
                    c_threat = { "I said they'd regret it. As in, I'll complain. To the council." },
                    c_name = cracks(2, { "My name's my name. What's that got to do with bins?" },
                        { { "...Look. I've had some trouble. I'm keeping my head down here. That's all.", set = { c_admit = 'yes' } } },
                        { "I've said. I'm keeping my head down." }),
                } }, {
                    c_saw = { "The new one came flying out at the other one over the bins. All mouth. Nobody touched anybody." },
                    c_know = { { "The new one keeps the curtains shut and only goes out after dark. Told me a different name to the one on their post.", set = { c_names = 'yes' } } },
                })
                evidence(c, "The strip of pavement in front of both houses. Wheelie bin tracks, and a spill of rubbish on the caller's side.",
                    'Bin bags by the gate, and post stuffed in on top: letters to this address in three different names. One is from a court.',
                    'A note under the wiper in capitals: TOUCH MY BINS AGAIN AND SEE. No name.')
                card(c)
                wire(c)
                shouting(c, { { 'neighbour', "Touch my bins again! Go on!" }, { 'caller', "They're on MY pavement!" } })
                local function names()
                    c:reveal('id')
                    give(c, 'neighbour', 'c_names')
                end
                c:on('fact', function(_, fact) if fact == 'c_names' then names() end end)
                c:on('inspect', function(clue) if clue == 'gate' then c:set('post', true) names() end end)
                -- Their ID: the warrant comes up, and they know it has. Now and then they run for it.
                local bolting = false
                c:on('act', function(who)
                    local o = c:who('neighbour')
                    if who ~= 'neighbour' or c:get('ided') or not (o and o.identified and o.person and o.identified.id == o.person.id) then return end
                    c:set('ided', true)
                    found(c, 'id')
                    bolting = not o.cuffed and math.random() < 0.35
                end)
                c:on('tick', function()
                    if not bolting then return end
                    bolting = false -- (a moment after the ID's handed over)
                    local o = c:who('neighbour')
                    if o and not o.cuffed and c:talking('neighbour') then
                        c:set('ran', true)
                        c:task('neighbour', 'flee')
                    end
                end)
                resolve(c, function(out)
                    local a = c:name('neighbour')
                    if not c:get('ided') then return 'A row over bins between neighbours, settled with words.' end
                    local text = ('A row over bins between neighbours. %s, who had moved in six weeks before, is wanted on a warrant.'):format(a)
                    if c:get('post') then text = text .. ' Post at the address came in three different names.' end
                    if c:get('ran') and out.neighbour ~= 'arrested' then text = text .. (' %s ran when identified.'):format(a) end
                    if out.neighbour ~= 'arrested' and out.neighbour ~= 'fled' and out.neighbour ~= 'dead' then text = text .. ' The warrant was not acted on.' end
                    return text
                end)
            end,
        },
    },
})
