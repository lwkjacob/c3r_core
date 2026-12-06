-- c3r config: AI backup and the tow truck.

-- AI backup (lwk_control's radio: "I need an ambulance", "send a transport unit", "request backup", "air support"...).
-- Model names from FiveM's game references (docs.fivem.net/docs/game-references/). One unit of each kind at a time.
Config.Backup = {
    spawn = { 150.0, 210.0 },   -- m from the scene a unit appears, out of your sight
    speed = 25.0,               -- m/s on lights and siren (others drive at 15)
    timeout = 120,              -- s to get there; stuck in traffic, it turns up anyway
    arrive = 30.0,              -- m from where it parks (or from you) that counts as there: they stop, not circle the block
    fire_gap = 25.0,            -- m the fire truck stops from the fire, and no nearer
    job_timeout = 90,           -- s the work at the scene may take before they pack up
    pursuit = { light = 1, medium = 2, heavy = 3, max = 6 }, -- cars per request, and at most in a chase
    units = {
        police = { car = 'policet', crew = { 's_m_y_cop_01', 's_m_y_cop_01' }, lights = true },        -- prisoner transport
        ambulance = { car = 'ambulance', crew = { 's_m_m_paramedic_01', 's_m_m_paramedic_01' }, lights = true },
        fire = { car = 'firetruk', crew = { 's_m_y_fireman_01', 's_m_y_fireman_01' }, lights = true },
        coroner = { car = 'speedo', crew = { 's_m_m_doctor_01', 's_m_m_scientist_01' } },
        mechanic = { car = 'burrito3', crew = { 's_m_y_xmech_01' } },
        roadservice = { car = 'utillitruck3', crew = { 's_m_y_xmech_02' } },
        animalrescue = { car = 'pranger', crew = { 's_m_y_ranger_01' } },
        taxi = { car = 'taxi', crew = { 'a_m_y_stlat_01' } },
        pursuit = { cars = { 'police', 'police2', 'police3' }, crew = { 's_m_y_cop_01', 's_m_y_cop_01' }, lights = true },
        air = { car = 'polmav', crew = { 's_m_y_pilot_01' } },
    },
}
-- Each unit above can also say how it looks (all optional, any unit, the tow truck too):
--   livery = 1                             the vehicle's livery (on police cars, the decal set)
--   colours = { 111, 0 }                   paint: primary, secondary (GTA colour ids)
--   extras = { [1] = true, [2] = false }   the vehicle's extras on / off (light bars, push bars: depends on the car)
--   outfit = { [11] = { 0, 0 } }           what the crew wear: component = { drawable, texture }
--                                          (3 arms, 4 legs, 6 shoes, 8 undershirt, 9 vest, 11 jacket)
--   props = { [0] = { 1, 0 } }             hats and glasses: prop = { drawable, texture } (0 hat, 1 glasses)
-- e.g.  Config.Backup.units.police.livery = 2
Config.Backup.units.dot = { car = 'utillitruck2', crew = { 's_m_y_construct_01', 's_m_y_construct_02' } } -- road crew: sweeps debris off the road
Config.Backup.spikes = 0.5 -- in a car chase, how often a pursuit request's first car lays a Stop Stick up ahead (needs lwk_stopstick)

-- The tow truck: it comes up the road from `distance` m behind the car; stuck for `timeout_ms`, it turns up anyway.
Config.Tow = { truck = 'flatbed', driver = 's_m_m_trucker_01', distance = 120.0, timeout_ms = 90000 }
Config.Tow.tries = 3 -- failed tows of the same car before it's just removed

-- Your own AI partner (G ▸ Partner, or "partner, ..." on lwk_control's radio): rides with you, gets out with you, covers
-- you. Never shoots first: only at someone who has fired, or someone you fired at.
Config.Partner = {
    enabled = true,
    ped = 's_m_y_cop_01',          -- worn when they can't wear your uniform (copy_outfit off, or your model won't load)
    copy_outfit = true,            -- they spawn in your model and clothes
    weapon = 'WEAPON_COMBATPISTOL',
    felony_weapon = 'WEAPON_CARBINERIFLE', -- at the door on a felony stop
    accuracy = 45,                 -- 0-100
    armour = 50,
    health = 300,                  -- full health
    hurt = 230,                    -- at or under: they limp and hold where they are
    down = 160,                    -- at or under: down on the ground, a patient for the medics
    cooldown = 300,                -- s before you can have a new partner after yours is killed
    idle_after = 20,               -- s standing still beside you before they idle
    plate_delay = 4000,            -- ms from a stop starting to the plate being run
    quiet = 30000,                 -- ms after someone's last shot that the partner may still fire at them
    see = 60.0,                    -- m: how far off they notice someone shooting
    door = { 1.25, 0.35 },         -- where they stand on a felony stop, m right of / ahead of your car's middle (in the open door's V)
    window = { 0.55, 0.15 },       -- where they stand on a traffic stop, m out from the passenger side / ahead of the car's middle
}
