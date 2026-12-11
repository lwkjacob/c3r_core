-- lwk_evidence — shared: what an item is and what the lab says about it. Plain Lua (tools/test.lua runs it).
--   item = { id, kind ('casing' | 'blood' | 'debris' | 'drugs' | 'weapon' | 'gsr'), pos = { x, y, z }, label, street,
--            ties = { who = name } | { officer = callsign } | { vehicle = description } | {} (nobody on file),
--            positive (gsr), t (os.time), holder (src carrying it) }
-- The lab only ever names what `ties` says: whoever really caused it. Nothing here can point at anyone else.

Evidence = {}

function Evidence.dist(a, b)
    return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2)
end

-- An item's name -> 'weapon' | 'drugs' | nil, by Config.Toss's words (any case). Weapons first: "pistol in a bag".
function Evidence.kind_of(name, toss)
    if type(name) ~= 'string' then return nil end
    name = name:lower()
    for _, k in ipairs({ 'weapons', 'drugs' }) do
        for _, w in ipairs(toss[k] or {}) do
            if name:find(w:lower(), 1, true) then return k == 'weapons' and 'weapon' or 'drugs' end
        end
    end
    return nil
end

-- A c3r person record -> "First Last" | nil
function Evidence.name(p)
    if type(p) ~= 'table' or type(p.first) ~= 'string' then return nil end
    return ((p.first or '') .. ' ' .. (p.last or '')):match('^%s*(.-)%s*$')
end

-- Does any of `words` appear in any of `items` (any case)?
function Evidence.mentions(items, words)
    for _, it in ipairs(type(items) == 'table' and items or {}) do
        local s = type(it) == 'string' and it:lower()
        for _, w in ipairs(words or {}) do
            if s and s:find(w:lower(), 1, true) then return true end
        end
    end
    return false
end

-- The lab's result for one item.
function Evidence.lab(it)
    local t = it.ties or {}
    local k = it.kind
    if k == 'casing' or k == 'shell' then
        if t.officer then return ('Ballistics: fired from the weapon issued to %s.'):format(t.officer) end
        if t.who then return ('Ballistics: fired from a weapon linked to %s.'):format(t.who) end
        return 'Ballistics: no match on file.'
    elseif k == 'blood' then
        if t.officer then return ('DNA: Officer %s.'):format(t.officer) end
        if t.who then return ('DNA: %s.'):format(t.who) end
        return 'DNA: no match on file.'
    elseif k == 'debris' then
        if t.vehicle then return ('Paint and glass match a %s.'):format(t.vehicle) end
        return 'Paint and glass: no match on file.'
    elseif k == 'drugs' then
        return 'Confirmed controlled substance. ' .. (t.who and ('Prints: %s.'):format(t.who) or 'No prints on file.')
    elseif k == 'weapon' then
        return t.who and ('Prints on the weapon: %s.'):format(t.who) or 'Prints on the weapon: no match on file.'
    elseif k == 'gsr' then
        return it.positive and 'Gunshot residue: POSITIVE.' or 'Gunshot residue: negative.'
    end
    return 'No result.'
end
