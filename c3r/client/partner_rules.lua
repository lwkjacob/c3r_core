--[[
    c3r — client: when the AI partner may shoot (client/partner.lua). Plain Lua, no natives, so the self-check runs it.
    The partner never fires first: only at someone who was seen firing (at anyone), or whom the officer fired at, in
    the last `quiet` ms, and who still has a gun in hand. Never at a player, another cop, the dead, the downed, or
    anyone who's given up.
]]

PartnerRules = {}

-- t = { player, police, dead, down (on the ground, tased), gave_up (cuffed, hands up, on their knees), armed (a gun in
-- hand), fired_at = GetGameTimer() of their last shot (or of the officer's at them), or nil }. Only bullets and
-- explosions count as a shot: a taser, a punch or a car never does (client/partner.lua's lethal).
function PartnerRules.may_fire(t, now, quiet)
    return type(t) == 'table' and not t.player and not t.police and not t.dead and not t.down and not t.gave_up
        and t.armed == true and type(t.fired_at) == 'number' and now >= t.fired_at and now - t.fired_at <= quiet
end

-- Orders that walk the partner up to someone: not while anyone's shooting (no running into the crossfire).
PartnerRules.CLOSE_IN = { cuff = true, frisk = true, escort = true, seat = true, search_car = true }
function PartnerRules.may_order(name, shots_on)
    return not (shots_on and PartnerRules.CLOSE_IN[name])
end
