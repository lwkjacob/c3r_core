Config = {}

Config.Debug = false -- true: F8 and the server console log what's dropped, picked up and bagged

-- Who can use it is c3r's call, no aces of its own: on duty as police in c3r. Evidence turns up where it really
-- happened (shots, someone hit, a fleeing car crashing or throwing something out), only near an officer on duty.
-- Pick it up (E), carry it to the back of any emergency vehicle, E again to bag it: it goes on your MDT report, and
-- the lab's result follows later.

Config.Reach = 1.5       -- metres from an item to pick it up
Config.BootReach = 2.0   -- metres from the back of an emergency vehicle to bag what you carry
Config.DrawDistance = 60.0 -- metres: evidence shows within this
Config.Minutes = 20      -- unbagged evidence is gone after this many minutes
Config.Near = 150.0      -- metres: evidence with no officer on duty this close for a minute is gone
Config.Cap = 80          -- most pieces of evidence out on the server at once (the oldest goes)

-- At night a flashlight pointed at evidence makes it glint, this far off (metres). 0: no glint.
Config.Glint = 8.0

-- The lab's result lands on the report this many minutes after bagging (a random time between the two).
Config.Lab = { min = 10, max = 20 }

-- Gunshot residue (Tests ▸ GSR swab on the E menu). Positive if they fired a gun in the last `minutes`, or c3r says
-- they carry a gun with one of `words` in its name (someone's story: "Pistol, recently fired").
Config.Gsr = { minutes = 120, words = { 'fired' } }

-- A fleeing driver throwing something out: once per chase, `chance` of it (0 to 1), `after` seconds into the chase
-- (a random time between the two). Only what c3r says is really in the car: an item with one of these words in its name.
Config.Toss = {
    chance = 0.5,
    after = { 20, 60 },
    drugs = { 'marijuana', 'powder', 'pills', 'crystals', 'joint', 'pipe', 'cocaine', 'meth', 'heroin', 'drug' },
    weapons = { 'pistol', 'revolver', 'gun', 'knife', 'switchblade' },
}

-- A fleeing car losing this much speed (metres a second) at once, after hitting something, leaves glass and paint.
Config.Crash = { drop = 8.0 }

-- Rebindable in Settings > Key Bindings > FiveM. c3r's own E does nothing while evidence is in reach.
Config.Keys = {
    use = 'E',
}

-- What each kind of evidence looks like. model: any prop (UNVERIFIED in game: swap it if it doesn't show).
-- hand: the prop carried to the car (nil: nothing in hand).
Config.Kinds = {
    casing = { label = 'Shell casings', model = 'w_pi_singleshot_shell', hand = 'w_pi_singleshot_shell' }, -- (pistols, SMGs, rifles...)
    shell = { label = 'Shotgun shells', model = 'prop_sgun_casing', hand = 'prop_sgun_casing' },
    blood = { label = 'Blood swab', decal = 1010 }, -- (GTA's blood splatter on the ground, not a prop; a swab: nothing in hand)
    debris = { label = 'Glass and paint from a car', model = 'v_ind_cs_hubcap', hand = 'v_ind_cs_hubcap' },
    drugs = { label = 'Thrown package', model = 'prop_meth_bag_01', hand = 'prop_meth_bag_01' },
    weapon = { label = 'Thrown weapon', model = 'w_pi_pistol', hand = 'w_pi_pistol' },
    gsr = { label = 'GSR kit' }, -- (nothing on the ground, nothing in hand)
}
