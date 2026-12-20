--[[
    c3r callout: MISSING PERSON.

    Someone hasn't come home, and the person who reported it is waiting outside the house. The report is the same every time,
    and so is the card: the caller, the house and the place they were last seen (three units can take one each). A lead (the
    witness's "that way", their phone pinged by dispatch, or something of theirs on the ground) points to where they are.
    What's really happened is one of four stories:
      fall      out for their run, they slipped down a bank and broke an ankle; they're calling for help, and paramedics take them
      runaway   a teenager walked out after a row at home; they'll only go back once they're talked round
      wandered  an older person with dementia let themselves out, on their way to a job they retired from decades ago
      driver    a teenager went off with an adult they met online, drinking in that adult's car
    It's dealt with when they've been found and seen to (paramedics, walked home, an ambulance, or left where they are), the
    driver (if any) has been dealt with, anyone arrested has been taken in and the caller has been told; or the caller has been
    heard, the house and the last place checked and every unit has left.

    Points per location: walk them out in game with /c3rplace missing (it writes the location in below).
]]

local CALLER_Q = {
    { id = 'c_who', label = 'Who is missing?' },
    { id = 'c_last', label = 'When did you last see them?' },
    { id = 'c_going', label = 'Where were they going?' },
    { id = 'c_phone', label = 'Do they have a phone on them?' },
    { id = 'c_worry', label = 'Has anything happened lately?', stress = true, press = true },
    { id = 'c_news', label = 'We have found them.', needs = { c_found = true } },
}
local WITNESS_Q = {
    { id = 'c_saw', label = 'Have you seen this person today?' },
    { id = 'c_way', label = 'Which way did they go?' },
    { id = 'c_with', label = 'Were they with anyone?' },
}
local SUBJECT_Q = {
    { id = 'c_ok', label = 'Are you alright?' },
    { id = 'c_family', label = 'Your family is looking for you.', stress = true },
    { id = 'c_why', label = 'Why did you leave?', stress = true, press = true },
    { id = 'c_home', label = "Let's get you home.", needs = { c_walk = true }, press = true },
}
local DRIVER_Q = {
    { id = 'c_who', label = 'Who are you?', stress = true },
    { id = 'c_age', label = 'How old is the person with you?', stress = true, press = true },
    { id = 'c_where', label = 'Where were you taking them?', stress = true },
}
local ELDERLY = { 'a_m_o_genstreet_01', 'a_f_o_genstreet_01' }
-- The driver's car (driver story). Spawn names and makes as in hitrun.lua; paint ids from docs.fivem.net's vehicle colours.
local CARS = {
    { model = 'fugitive', make = 'Cheval', name = 'Fugitive' },
    { model = 'tailgater', make = 'Obey', name = 'Tailgater' },
    { model = 'intruder', make = 'Karin', name = 'Intruder' },
}
local PAINTS = { { 'Black', 0 }, { 'Silver', 4 }, { 'Red', 27 }, { 'Dark blue', 62 }, { 'White', 111 } }

-- Denies it until pressed `times` times, then admits it (sets `fact`); once admitted, says so again.
local function cracks(times, deny, admit, again, fact)
    fact = fact or 'c_admit'
    local n = 0
    return function(o)
        if o.facts[fact] then return again end
        n = n + 1
        return n >= times and admit or deny
    end
end

local function card(c)
    c:objective('caller', 'Talk to the caller', { hint = 'Outside their home. Get a name and a description.', blip = 'caller' })
    c:objective('last', 'Check where they were last seen', { hint = 'Somebody there may have seen them.', blip = 'witness' })
    c:objective('home', 'Check the house', { hint = 'What did they take, and what did they leave behind?', blip = 'home' })
    c:objective('find', 'Search where the lead points', { hidden = true, who = 'all', blip = 'area', hint = 'They may be out of sight: look around.' })
    c:objective('medic', 'Call paramedics', { hidden = true, who = 'all', blip = 'subject', hint = 'Radio for an ambulance from beside them.' })
    c:objective('bring', 'Get them home', { hidden = true, who = 'all', blip = 'subject', hint = 'Talk them round, then walk them back to the caller.' })
    c:objective('tell', 'Let the caller know', { hidden = true, who = 'all', blip = 'caller', hint = 'Still waiting at the house.' })
    c:objective('decide', 'Deal with the driver: arrest, ticket or warn, or let them go', { hidden = true, who = 'all' })
end

--[[ Done when: the caller's said who it is, the witness has been asked, the house has been looked at. A lead (the witness's way,
     the phone ping, the thing on the ground) puts 'find' on the card; reaching them (8 m, or talking to them or the driver) is
     seen(). Once they agree to go home they walk to the caller, and meeting them there is home(); WALK s without getting there
     (no path, stuck) and they're sent on their own: 'sent'. Cuffed, taken by an ambulance, dead, gone or run off, the walk's off. ]]
local WALK = 150
local function alive(c, key) return (c:health(key) or 0) > 100 end -- (in the world and alive: safe to move or speak)
local function wire(c, s)
    local walk_left = 0
    local function stop_walk() c:set('walking', false) end
    local function lead()
        if c:get('seen') or c:get('lead') then return end
        c:set('lead', true)
        c:reveal('find')
        c:waypoint('area')
    end
    local function seen(quiet) -- (quiet: they're not there to speak, taken or gone)
        if c:get('seen') then return end
        c:set('seen', true)
        c:done('find')
        c:waypoint(nil)
        c:reveal('tell')
        c:reveal(s.hurt and 'medic' or 'bring')
        local o = c:who('caller')
        if o then
            o.facts.c_found = 'yes'
            c:questions('caller')
        end
        if s.reached and not quiet and alive(c, 'subject') then s.reached(c) end
    end
    local function home()
        c:set('home', true)
        stop_walk()
        c:done('bring')
        c:done('tell')
        c:task('subject', 'scene')
        local o = c:who('caller')
        if o then o.facts.c_told = 'yes' end
        if o and not o.cuffed and alive(c, 'caller') then c:say('caller', s.reunite) end
        c:note('Brought back to the caller')
    end
    local ping -- (s until dispatch has the phone's last mast)
    c:on('act', function(who, action, arg)
        local o = c:who(who)
        if who == 'subject' and action == 'cuff' and o and o.cuffed then stop_walk() end
        if action ~= 'ask' then return end
        if who == 'caller' and arg == 'c_who' then c:done('caller') end
        if who == 'witness' and (arg == 'c_saw' or arg == 'c_way') then c:done('last') end
    end)
    c:on('contact_ended', function(who, outcome) if who == 'subject' and outcome == 'fled' then stop_walk() end end)
    c:on('custody', function(who) -- (taken in before they were heard: nothing more to hear)
        if who == 'caller' then c:done('caller') c:done('tell') end
        if who == 'witness' then c:done('last') end
    end)
    c:on('fact', function(who, fact)
        if fact == 'c_way' then lead() end
        if fact == 'c_phone' and not ping then ping = 30 end
        if fact == 'c_told' and who == 'caller' then c:done('tell') end
        if fact == 'c_home' and who == 'subject' and not c:get('home') then
            c:set('walking', true)
            walk_left = WALK
            c:task('subject', 'go', 'caller') -- (once the talking's over)
        end
    end)
    c:on('inspect', function(clue)
        if clue == 'home' then c:done('home') end
        if clue == 'area' then lead() end
    end)
    c:on('contact', function(who)
        if who == 'subject' or who == 'other' then seen() end
    end)
    c:on('tick', function()
        if c:near('subject', 8.0) then seen() end
        if ping then
            ping = ping - 1
            if ping == 0 and s.phone and not c:get('seen') then
                c:dispatch(s.phone:format(c:street('area')))
                c:note(('Their phone last connected near %s'):format(c:street('area')))
                lead()
            end
        end
        if not c:get('walking') or c:talking('subject') then return end
        if not alive(c, 'subject') then return stop_walk() end
        -- ponytail: walking is the only way home; one who can't get through is sent on alone after WALK s (the summary says
        -- so). A taxi option would get them there.
        walk_left = walk_left - 1
        if not c:apart('subject', 'caller') or (c:distance('subject', 'caller') or 99) < 12.0 then home()
        elseif walk_left <= 0 then
            stop_walk()
            c:set('sent', true)
            c:done('bring')
            c:note('Sent home on foot')
        end
    end)
    c:on('aid', function(who, what)
        if who == 'subject' and (what == 'hospital' or what == 'treated') then
            stop_walk()
            seen(true)
            c:done('medic')
            c:done('bring')
        end
    end)
    c:on('gone', function(who)
        if who == 'subject' then stop_walk() seen(true) end
        if who == 'caller' then c:done('caller') c:done('tell') end
        if who == 'witness' then c:done('last') end
    end)
    c:on('dead', function(who)
        if who == 'subject' then stop_walk() end
        if who == 'caller' then c:done('caller') c:done('tell') end
        if who == 'witness' then c:done('last') end
    end)
end

--[[ It's over when they've been found and seen to (paramedics for someone hurt; walked home, taken by an ambulance, let go,
     run off or taken in for anyone else), the driver (if any) has been dealt with, everyone arrested has been taken in and the
     caller's been told; or the caller's been heard, the house and the last place checked and every unit has left.
     out[person] = 'arrested' | 'released' | 'cited' | 'warning' | 'fled' | 'dead' | 'hospital' | 'treated'; out.left = true. ]]
local function resolve(c, s)
    local out, taken, away_for, done = {}, {}, 0, false
    local LET_GO = { released = true, cited = true, warning = true, fled = true, dead = true }
    local SEEN = { hospital = true, treated = true, dead = true }
    local function waiting()
        for k, v in pairs(out) do if v == 'arrested' and not taken[k] then return true end end
        return false
    end
    local function subject_done()
        if s.hurt then return SEEN[out.subject] or taken.subject end
        return c:get('home') or c:get('sent') or LET_GO[out.subject] or SEEN[out.subject] or taken.subject
    end
    local function driver_done() return not s.driver or taken.other or LET_GO[out.other] end
    local function check()
        if done or waiting() then return end
        if not (out.left or (c:get('seen') and subject_done() and driver_done() and c:is_done('tell'))) then return end
        done = true
        c:done('decide')
        c:done('bring')
        c:finish(s.report(out))
    end
    c:on('act', function(who, action)
        local o = c:who(who)
        if action == 'cuff' and o and o.cuffed then
            out[who] = 'arrested'
            c:custody(who)
            if who == 'other' then c:hide('decide') end -- (off the card, not done: they can be uncuffed)
            if who == 'caller' then c:done('tell') end
        elseif action == 'uncuff' and out[who] == 'arrested' then
            out[who] = nil
            c:hide('custody:' .. who)
            if who == 'other' and s.driver then c:reveal('decide') end
        end
    end)
    c:on('custody', function(who)
        taken[who] = true
        if who == 'other' then c:done('decide') end
        if who == 'subject' then c:done('bring') end
    end)
    c:on('contact_ended', function(who, outcome)
        if out[who] == 'arrested' or SEEN[out[who]] then return end
        if outcome == 'fled' or ((outcome == 'released' or outcome == 'cited' or outcome == 'warning')
            and not (who == 'subject' and (c:get('walking') or s.hurt))) then -- (on their way home: let them walk)
            out[who] = outcome
            if who == 'other' then c:done('decide') end
            if who == 'subject' then c:done('bring') end
            if who == 'caller' and outcome == 'fled' then c:done('tell') end
        end
    end)
    c:on('aid', function(who, what)
        if who == 'subject' and (what == 'hospital' or what == 'treated') then out.subject = what end
    end)
    c:on('gone', function(who)
        if out[who] == 'arrested' then taken[who] = true end
        if who == 'caller' then c:done('tell') end
        if (who == 'subject' or who == 'other') and not out[who] and not (who == 'subject' and c:get('home')) then
            out[who] = who == 'subject' and s.hurt and 'hospital' or 'fled' -- (an ambulance the call didn't hear about, or away)
            if who == 'other' then c:done('decide') end
        end
    end)
    c:on('dead', function(who)
        -- ponytail: someone killed on the call counts as dealt with at once; nothing waits for the coroner
        out[who] = 'dead'
        c:hide('custody:' .. who)
        if who == 'caller' then c:done('tell') end
        if who == 'other' then c:done('decide') end
    end)
    c:on('tick', function() -- (everything's dealt with in any order: one place to look)
        check()
        local here = c:near(nil, 80.0) or c:near('caller', 80.0) or c:near('subject', 80.0) or c:near('other', 80.0)
            or c:near('witness', 80.0) or c:talking()
        if c:is_done('caller') and c:is_done('last') and c:is_done('home') and not waiting() and not here then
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
    local n, how = c:name(who), out[who]
    if how == 'arrested' then return (' %s was arrested.'):format(n) end
    if how == 'cited' or how == 'warning' then return (' %s was given a %s.'):format(n, how == 'cited' and 'ticket' or 'warning') end
    if how == 'released' then return (' %s was spoken to and let go.'):format(n) end
    if how == 'fled' then return (' %s got away.'):format(n) end
    if how == 'hospital' then return (' %s was taken to hospital.'):format(n) end
    if how == 'treated' then return (' %s was seen by paramedics at the scene.'):format(n) end
    if how == 'dead' then return (' %s died at the scene.'):format(n) end
    return ''
end

--[[ One story, from its table. s = { what (the summary's opening), kin ({ if male, if female }: who they are to the caller),
     who (the caller's c_who: %s their name, %s kin, %s what they look like), age, model? ({ male, female }), look, hurt?,
     vitals?, injuries?, secret?, demeanor?, phone? (dispatch's ping: %s the street; nil: no phone on them), caller, witness,
     lines (the subject's), home, area (clue texts), home_prop?, area_prop?, reunite (the caller's line), reached? (c),
     driver? ({ lines, items }), setup? (c) } ]]
local function play(c, s)
    local male = math.random() < .5
    s.caller.c_who = function()
        return { { s.who:format(c:name('subject'), s.kin[male and 1 or 2], s.look), set = { c_name = 'yes' } } }
    end
    if s.phone then
        s.caller.c_phone = s.caller.c_phone or { { "Yes, always. Here's the number. They just aren't picking up.", set = { c_phone = 'yes' } } }
    end
    s.caller.where = s.caller.where or { "Here. I'm not going anywhere until they're home." }
    c:person('caller', { at = 'caller', label = 'Caller', home = true, family = true, age = s.caller_age or { 35, 60 }, secret = 'clean',
        demeanor = 'nervous', items = {}, scene = 'WORLD_HUMAN_STAND_MOBILE', questions = CALLER_Q, lines = s.caller })
    s.witness.where = s.witness.where or { "I work here. I'm here all day." }
    c:person('witness', { at = 'lastseen', label = 'Witness', age = { 20, 60 }, secret = 'clean', demeanor = 'chatty', items = {},
        scene = 'WORLD_HUMAN_SMOKING', questions = WITNESS_Q, lines = s.witness })
    c:person('subject', { at = 'found', label = 'Person', male = male, model = s.model and s.model[male and 1 or 2], home = true,
        family = true, age = s.age, secret = s.secret or 'clean', demeanor = s.demeanor or 'nervous', pockets = s.pockets,
        items = {}, injured = s.hurt, vitals = s.vitals, injuries = s.injuries, facts = not s.hurt and { c_walk = 'yes' } or nil,
        scene = not s.hurt and 'WORLD_HUMAN_STAND_IMPATIENT' or nil, questions = SUBJECT_Q, lines = s.lines })
    c:clue('home', { at = 'home', label = 'Their home', prop = s.home_prop, text = s.home })
    c:clue('area', { at = 'area', label = 'Something on the ground', prop = s.area_prop, text = s.area })
    card(c)
    s.report = s.report or function(out)
        local name = c:name('subject')
        local text = ('Missing person: %s was not found.'):format(name)
        if c:get('seen') then
            local how = part(c, out, 'subject')
            if c:get('home') then how = (' %s was walked home to the caller.'):format(name)
            elseif c:get('sent') then how = (' %s was sent home on foot.'):format(name)
            elseif how == '' then how = (' %s was left where they were found.'):format(name) end
            text = s.what .. how
        end
        if s.driver then text = text .. (out.other and part(c, out, 'other') or ' The driver was not dealt with.') end
        for _, key in ipairs({ 'caller', 'witness' }) do -- (only if something happened to them)
            if out[key] then text = text .. part(c, out, key) end
        end
        local o = c:who('caller')
        if c:get('home') or not c:get('seen') then -- (the reunion says it all; nothing to tell)
        elseif o.facts.c_told then text = text .. ' The caller was told.'
        else text = text .. ' The caller was not told.' end
        if s.note and c:is_done('home') then text = text .. ' ' .. s.note end
        return text
    end
    wire(c, s)
    if s.setup then s.setup(c) end
    resolve(c, s)
end

Callout({
    id = 'missing',
    name = 'Missing person',
    voice = 'call_missing', -- (dispatch's line for it: lwk_control/tools/make_voice.py)
    priority = 2,
    weight = 1,
    enabled = true,
    reports = {
        "Caller reports a family member hasn't come home and isn't answering their phone. Caller is waiting at the house.",
        "Report of a missing person. Last seen earlier today. The caller is very worried.",
        "Caller says someone they live with went out hours ago and never came back.",
    },
    -- The points each location needs, in the order /c3rplace missing walks you through them ('car': sit in a car).
    -- The first is where the call is (units are on scene within Config.Callouts.arrive m of it). Keep the rest within
    -- about 250 m of it, and 'found' near 'area': they walk home from there.
    points = {
        { 'caller', 'The caller, on the pavement or the drive outside the missing person\'s home.' },
        { 'home', 'The home: the front door or a window, on the ground beside it. What is found at the house lies here.' },
        { 'lastseen', 'Where they were last seen, 100 to 250 m away: a shop front, a bus stop or a park gate. A witness stands here.' },
        { 'area', 'Where the lead points, 100 to 250 m from the house: the edge of a path, a bench or a car park. Something of theirs lies here.' },
        { 'found', 'Where they are: 15 to 40 m from the lead\'s spot and out of sight of it (down a bank, behind a wall or a building).' },
        { 'car', 'A car parked within 10 m of where they are. Sit in a car parked there. No road there? Press Z.', 'car', optional = true },
    },
    -- Add more with /c3rplace missing in game (it writes them here). This one is a rough placeholder (the house on Grove St,
    -- the LTD on Grove St and behind it): place real ones before relying on it.
    locations = {
        { street = 'Grove St', at = vector3(118.13, -1945.35, 20.69), streets = { lastseen = 'Grove St', area = 'Davis Ave', found = 'Davis Ave', car = 'Davis Ave' }, points = {
            caller = vector4(118.13, -1945.35, 20.69, 84.6),
            home = vector4(106.35, -1953.22, 20.72, 330.2),
            lastseen = vector4(-47.90, -1757.60, 29.42, 50.0),
            area = vector4(-40.00, -1735.00, 29.30, 320.0),
            found = vector4(-25.00, -1725.00, 29.30, 140.0),
            car = vector4(-30.00, -1728.00, 29.00, 230.0),
        } },
        { street = 'West Mirror Drive', at = vector3(1014.31, -464.28, 63.90), points = {
            caller = vector4(1014.31, -464.28, 63.90, 335.1),
            home = vector4(1020.08, -464.41, 63.90, 152.5),
            lastseen = vector4(1152.65, -328.75, 69.21, 188.1),
            area = vector4(1142.45, -368.99, 67.05, 6.9),
            found = vector4(1131.46, -390.95, 67.22, 202.7),
        } },
        { street = 'Procopio Dr', at = vector3(-226.45, 6386.88, 31.54), streets = { found = 'Cascabel Ave' }, points = {
            caller = vector4(-226.45, 6386.88, 31.54, 3.5),
            home = vector4(-221.68, 6379.21, 31.50, 163.6),
            lastseen = vector4(-195.29, 6430.53, 31.42, 355.9),
            area = vector4(-171.68, 6448.79, 31.49, 301.5),
            found = vector4(-147.73, 6438.08, 31.50, 312.1),
        } },
    },

    stories = {
        -- ── A fall on their run. ─────────────────────────────────────────────────────────────────────────────────
        fall = {
            weight = 3,
            setup = function(c)
                play(c, {
                    what = 'Missing person: found injured after a fall while out running.',
                    kin = { 'husband', 'wife' },
                    who = "%s. My %s. Running gear, earbuds. %s. They went out for their run this morning and never came back.",
                    look = 'Fit, about my height',
                    age = { 26, 48 },
                    hurt = true,
                    vitals = 'Conscious, cold and in a lot of pain. The left ankle is badly broken, and they have been lying here for hours.',
                    injuries = { { 'lleg', 'fracture' } },
                    phone = "Dispatch: their phone is still on. It last connected near %s, and it hasn't moved for hours.",
                    caller = {
                        c_last = { "Seven this morning. Out the door with a banana. They're always back by eight." },
                        c_going = { "Their usual run. Past the shop on the corner, then round the back way." },
                        c_worry = { "No. Nothing. They're fit, they run every day. That's what scares me." },
                        c_news = { { "Hurt? Their ankle? Oh, thank God, I thought... Can I go with them to the hospital?", set = { c_told = 'yes' } } },
                    },
                    witness = {
                        c_saw = { "Yeah! The runner. Comes past every morning, waves. Went by about seven, same as always." },
                        c_way = function(_) return { { ("Round the back, towards %s. That's their loop."):format(c:street('area')), set = { c_way = 'yes' } } } end,
                        c_with = { "No, on their own. Always on their own, earbuds in." },
                    },
                    lines = {
                        c_ok = { "No! My ankle. I went over on the edge and slid all the way down. I can't stand." },
                        c_family = { "Oh no. They'll be going out of their mind. I couldn't reach my phone." },
                        c_why = { "Leave? I didn't! I was running. I slipped." },
                        where = { "Nowhere. I can't move." },
                    },
                    home = 'Their running shoes are gone from the rack, and so is their water bottle. Keys gone. Nothing else out of place.',
                    area = 'Their phone, face down in the dirt at the edge of the path, screen cracked and still on. Below it the ground is torn up where someone slid down the bank.',
                    area_prop = 'prop_npc_phone_02',
                    reunite = "Oh, thank God.",
                    reached = function(cc) cc:say('subject', "Oh, thank God. Down here. I can't walk.") end,
                    setup = function(cc)
                        local next_call = 0 -- (heard from a little way off, before anyone gets there)
                        cc:on('tick', function(t)
                            if cc:get('seen') or t < next_call or not cc:near('subject', 40.0) then return end
                            next_call = t + 20
                            cc:say('subject', "Help! Is anyone there? Down here!")
                        end)
                    end,
                })
            end,
        },

        -- ── A teenager who walked out. ───────────────────────────────────────────────────────────────────────────
        runaway = {
            weight = 3,
            setup = function(c)
                play(c, {
                    what = 'Missing person: a teenager who ran away after a row at home.',
                    kin = { 'son', 'daughter' },
                    who = "%s. My %s. Sixteen. %s. Wasn't in their room this morning.",
                    look = 'Hoodie, backpack',
                    age = { 15, 17 },
                    caller_age = { 38, 55 },
                    model = { 'a_m_y_skater_01', nil },
                    demeanor = 'rude',
                    pockets = { 'Backpack: clothes, a phone charger and $140 in cash' },
                    phone = "Dispatch: their phone was switched off just after nine. It last connected near %s.",
                    caller = {
                        c_last = { "Last night. They went to bed early. Slammed the door." },
                        c_going = { "I don't know! School, I thought. School rang to say they never turned up." },
                        c_worry = cracks(2, { "Nothing. They're a good kid. They wouldn't just go." },
                            { { "...We had a row. Last night. I took their phone off them for a week and said some things. They must have taken it back.", set = { c_row = 'yes' } } },
                            { "I told you. We had a row." }, 'c_row'),
                        c_news = { { "You found them? Are they alright? ...Tell them I'm not angry. Just please bring them home.", set = { c_told = 'yes' } } },
                    },
                    witness = {
                        c_saw = { "The kid with the backpack? Yeah. Bought an energy drink and sat outside on the kerb for ages. Looked like they'd been crying." },
                        c_way = function(_) return { { ("Off towards %s, about an hour ago. Head down."):format(c:street('area')), set = { c_way = 'yes' } } } end,
                        c_with = { "No. On their own. On the phone a bit, then they just switched it off and stared at it." },
                    },
                    lines = {
                        c_ok = { "I'm fine. Did they send you? Great." },
                        c_family = { "Good. Let them worry for once." },
                        c_why = cracks(2, { "Because I wanted to. I'm sixteen, I can go where I want." },
                            { { "...They took my phone. They read my messages. They never listen to anything I say.", set = { c_admit = 'yes' } } },
                            { "I told you. They never listen." }),
                        c_home = cracks(2, { "I'm not going back there." },
                            { { "...Fine. But I'm not saying sorry first.", set = { c_home = 'yes' } } },
                            { "I said fine. I'm going." }, 'c_home'),
                        where = { "Nowhere. Wherever. Not there." },
                        live = { "With them. For now." },
                    },
                    home = 'Their bedroom window is open and the drawers are half empty. The piggy bank has been smashed, and there is a note screwed up in the bin: "You never listen."',
                    area = 'An empty energy drink can and a bus ticket from this morning, beside a bench. Someone has sat here for a while.',
                    area_prop = 'ng_proc_sodacan_01a',
                    reunite = "Come here. I'm sorry. I'm so sorry. Come here.",
                    reached = function(cc) cc:say('subject', "Oh great. Who called you?") end,
                })
            end,
        },

        -- ── Wandered off, back in another decade. ────────────────────────────────────────────────────────────────
        wandered = {
            weight = 2,
            setup = function(c)
                play(c, {
                    what = 'Missing person: an older person with dementia who had wandered from home.',
                    kin = { 'father', 'mother' },
                    who = "%s. My %s. %s. They've got dementia, and the front door was open when I got back from the shop.",
                    look = 'Dressing gown, slippers',
                    age = { 74, 88 },
                    caller_age = { 40, 60 },
                    model = ELDERLY,
                    demeanor = 'polite',
                    caller = {
                        c_last = { "An hour ago? I popped to the shop for twenty minutes. Twenty minutes." },
                        c_going = { "Nowhere! They don't go anywhere. Some days they think it's forty years ago. They talk about the factory." },
                        c_phone = { { "No. It's on the kitchen side, I've just found it. They never take it.", set = { c_nophone = 'yes' } } },
                        c_worry = { "Their memory's been getting worse. Last week they tried to catch the bus to work. They retired in ninety-one." },
                        c_news = { { "Oh, thank God. Thank you. Were they scared? They get so scared when they don't know where they are.", set = { c_told = 'yes' } } },
                    },
                    witness = {
                        c_saw = { "Older person in a dressing gown? Yes! Asked me which bus goes to the factory. I didn't know what to tell them." },
                        c_way = function(_) return { { ("Shuffled off towards %s. I should have kept them talking."):format(c:street('area')), set = { c_way = 'yes' } } } end,
                        c_with = { "No, nobody. That's what worried me." },
                    },
                    lines = {
                        c_ok = { "Oh, I'm fine, officer. I'm late for my shift, that's all." },
                        c_family = { "My family? They're at home. I've got to get to work first." },
                        c_why = { "Leave? I'm going to work. Have I missed the bus?" },
                        c_home = { { "Home? ...Yes. Yes, I'm tired. Will they be there? I'd like that.", set = { c_home = 'yes' } } },
                        name = { "It's on my badge. For the factory. Have you seen my badge?" },
                        where = { "The factory. On Elysian Island. I've been there thirty years." },
                    },
                    home = 'The front door was left wide open. Their coat and keys are still on the hook, and their phone is on the kitchen side. A calendar on the fridge, every day crossed off in red.',
                    area = 'A wallet in the gutter. Inside: a bus pass that ran out in 1991, and a photo of a young family.',
                    area_prop = 'prop_ld_wallet_01',
                    reunite = "There you are. Come on, let's get you inside. It's alright.",
                    reached = function(cc)
                        cc:say('subject', "Hello, dear. Do you know which bus goes to the factory?")
                        cc:patient('subject') -- (or an ambulance can take them to be checked over)
                    end,
                })
            end,
        },

        -- ── Gone off with an adult they met online. ──────────────────────────────────────────────────────────────
        driver = {
            weight = 2,
            needs = { 'car' },
            setup = function(c)
                local car, paint = CARS[math.random(#CARS)], PAINTS[math.random(#PAINTS)]
                local driver_lines = {
                    c_who = { "A friend. Of the family. I'm giving them a lift." },
                    c_age = cracks(2, { "Eighteen. They told me eighteen." },
                        { { "...Fifteen. Alright? Nothing happened. We were just driving around.", set = { c_admit = 'yes' } } },
                        { "I told you. Nothing happened." }),
                    c_where = { "Nowhere. Food. Just driving around." },
                    where = { "Just driving." },
                }
                play(c, {
                    what = 'Missing person: a teenager found drinking with an adult they had met online, beside their car.',
                    kin = { 'son', 'daughter' },
                    who = "%s. My %s. Fifteen. %s. They said they were going to a friend's, and the friend's never heard of it.",
                    look = 'Small for their age, denim jacket',
                    age = { 15, 16 },
                    caller_age = { 38, 55 },
                    secret = 'drunk',
                    driver = true,
                    phone = "Dispatch: their phone was switched off this afternoon. It last connected near %s.",
                    caller = {
                        c_last = { "Lunchtime. They said they were going to a friend's. I rang the friend's mum. They were never there." },
                        c_going = { "A friend's, they said. A lie, it turns out." },
                        c_worry = { "They've been on that laptop till all hours. Messaging someone. They said it was a friend from school." },
                        c_news = { { "With who? An adult? In a car? ...Where are they? Is that person still there?", set = { c_told = 'yes' } } },
                    },
                    witness = {
                        c_saw = { "Young? Denim jacket? Yeah, waiting at the bus stop. Not for a bus, though." },
                        c_way = function(_) return { { ("Got in a car, and it went off towards %s."):format(c:street('area')), set = { c_way = 'yes' } } } end,
                        c_with = { { ("They got into a car. %s %s %s. Someone older driving. Not a parent, I'd say: they didn't get out to say hello.")
                            :format(paint[1]:match('^[AEIOU]') and 'An' or 'A', paint[1]:lower(), car.make .. ' ' .. car.name) } },
                    },
                    lines = {
                        c_ok = { "I'm fine. We're just hanging out." },
                        c_family = { "Oh my God. They called the police?" },
                        c_why = cracks(2, { "I didn't leave. I'm just out. With a friend." },
                            { { "...We met online. They said I could stay at theirs for a bit. They brought drinks. Am I in trouble?", set = { c_admit = 'yes' } } },
                            { "I told you. We met online." }),
                        c_home = cracks(2, { "I'm fine here. They said they'd take me home later." },
                            { { "...Okay. Can I just go home?", set = { c_home = 'yes' } } },
                            { "I want to go home." }, 'c_home'),
                        where = { "I don't know. They were driving." },
                    },
                    home = 'Their laptop is open on a chat with someone called "J". The last message: "I\'ll pick you up at the bus stop. Don\'t tell your parents." The profile photo is of someone much older.',
                    note = 'The chat on their laptop was noted for the investigation.',
                    area = 'Two empty bottles of cheap vodka by the kerb, and fresh tyre marks where a car pulled in.',
                    area_prop = 'prop_cs_beer_bot_01',
                    reunite = "Come here. Come here. You're not in trouble. You're home.",
                    reached = function(cc)
                        cc:reveal('decide')
                        cc:blip('decide', 'other')
                    end,
                    setup = function(cc)
                        local s = { model = car.model, make = car.make, name = car.name, color = paint[1], paint = paint[2] }
                        cc:vehicle('car', { at = 'car', model = s.model, make = s.make, name = s.name, color = s.color, paint = s.paint,
                            owner = 'other', locked = false, label = 'The car' })
                        cc:person('other', { at = 'car', seated = 'car', label = 'Driver', age = { 26, 40 }, secret = 'drunk', demeanor = 'nervous',
                            items = { 'Half-empty bottle of vodka', 'A phone in a teenager\'s case, switched off' }, questions = DRIVER_Q,
                            lines = driver_lines })
                    end,
                })
            end,
        },
    },
})
