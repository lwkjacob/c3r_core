--[[ c3r — client: the badges in the world: a small round icon over whoever to talk to, evidence not looked at yet, a car
     a call is about, or the one being picked. Close by it's the icon, further off an amber dot. It fades in and out, and
     hides behind walls. The pictures are nui/img/badge/*.png, made by tools/make_badges.py. ]]

local TXD = 'c3r_badge'
-- rank: two on the same key (evidence on the car a call is about, the person picked), and the higher one shows.
-- always: the icon at any distance.
local ICONS = {
    talk = { rank = 1 }, car = { rank = 1 }, search = { rank = 2 },
    pick = { rank = 3, always = true }, bite = { rank = 3, always = true },
}
local NEAR, FAR = 17.0, 21.0 -- m: the icon up to NEAR, the dot from FAR, one turning into the other between them
local SIZE, SMALL, DOT = 0.036, 0.028, 0.0085 -- of the screen's height: the icon beside you, the icon at NEAR, the dot
local FADE = 5.0 -- a second: 5.0 = a fifth of a second to fade in or out

local txd = CreateRuntimeTxd(TXD)
for name in pairs(ICONS) do CreateRuntimeTextureFromImage(txd, name, ('nui/img/badge/%s.png'):format(name)) end
CreateRuntimeTextureFromImage(txd, 'dot', 'nui/img/badge/dot.png')

BadgeOff = nil -- the key of one to leave out: evidence with its prompt up, which is the badge opened (client/callouts.lua)

local badges, running = {}, false -- [key] = { icon, rank, pos, at (last asked for), alpha, seen, look_at }

-- Nothing solid (the map: walls, ground) between the camera and it.
local function in_sight(cam, p)
    local _, hit = GetShapeTestResult(StartExpensiveSynchronousShapeTestLosProbe(cam.x, cam.y, cam.z, p.x, p.y, p.z, 1, PlayerPedId(), 7))
    return hit ~= 1 and hit ~= true
end

local function sprite(name, size, aspect, alpha, r, g, b)
    if alpha > 0.01 then DrawSprite(TXD, name, 0.0, 0.0, size / aspect, size, 0.0, r, g, b, math.floor(alpha * 255)) end
end

local function draw()
    local now, step = GetGameTimer(), GetFrameTime() * FADE
    local cam, me, aspect = GetFinalRenderedCamCoord(), GetEntityCoords(PlayerPedId()), GetAspectRatio(false)
    local hidden = IsPauseMenuActive() or IsScreenFadedOut()
    for key, b in pairs(badges) do
        if now >= b.look_at then b.look_at, b.seen = now + 200, in_sight(cam, b.pos) end
        local asked = now - b.at < 100
        b.alpha = math.max(0.0, math.min(1.0, b.alpha + (asked and b.seen and step or -step)))
        if not asked and b.alpha <= 0.0 then
            badges[key] = nil
        elseif b.alpha > 0.0 and not hidden then
            local d = #(b.pos - me)
            local icon = ICONS[b.icon].always and 1.0 or math.max(0.0, math.min(1.0, (FAR - d) / (FAR - NEAR)))
            SetDrawOrigin(b.pos.x, b.pos.y, b.pos.z, 0)
            sprite('dot', DOT, aspect, b.alpha * (1.0 - icon), 240, 176, 64)
            sprite(b.icon, (SIZE - (SIZE - SMALL) * math.min(1.0, d / NEAR)) * (0.5 + 0.5 * icon), aspect, b.alpha * icon, 255, 255, 255)
            ClearDrawOrigin()
        end
    end
end

-- Show one at pos, this frame: call it every frame while it should be there, and it fades out once the calls stop.
-- key: what it's on (an entity, or any name of its own).
function Badge(key, icon, pos)
    local kind, now, b = ICONS[icon], GetGameTimer(), badges[key]
    if not kind or key == BadgeOff then return end
    if b and b.rank > kind.rank and now - b.at < 100 then return end
    if not b then
        b = { alpha = 0.0, look_at = 0, seen = false }
        badges[key] = b
    end
    b.icon, b.rank, b.pos, b.at = icon, kind.rank, pos, now
    if running then return end
    running = true
    CreateThread(function()
        while next(badges) do
            draw()
            Wait(0)
        end
        running = false
    end)
end

-- An add-on's (lwk_k9: who the dog would go for), every frame too.
exports('badge', function(key, icon, x, y, z)
    if type(x) == 'number' and type(y) == 'number' and type(z) == 'number' then Badge('addon:' .. tostring(key), icon, vector3(x, y, z)) end
end)
