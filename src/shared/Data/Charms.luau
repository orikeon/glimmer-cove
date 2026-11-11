--!strict
-- Charms (GDD 5.3): global, equipped in up to Derived.CharmSlots slots; every charm has a plus and a minus.
-- BucketAdd/SpeedAdd are added, the *Mult fields multiply the matching Derived stat. Pure data.
-- No row changes spawn or variant odds (GDD 15, rule 3).

export type Mods = {
	BucketAdd: number?,
	SpeedAdd: number?,
	XpMult: number?,
	PearlMult: number?,
	PoolMult: number?,
	LighthouseMult: number?,
	NightXpMult: number?,
	DayXpMult: number?,
	BuddyXpMult: number?,
	SoloXpMult: number?,
}

export type Charm = {
	Id: string,
	Name: string,
	Level: number,
	Price: number,
	Line: string,
	Mods: Mods,
}

local Charms: { Charm } = {
	{ Id = "charm_tidewalker", Name = "Tidewalker", Level = 3, Price = 150, Line = "+2.5 speed, -1 bucket",
		Mods = { SpeedAdd = 2.5, BucketAdd = -1 } },
	{ Id = "charm_pockets", Name = "Deep Pockets", Level = 3, Price = 150, Line = "+3 bucket, -1.5 speed",
		Mods = { BucketAdd = 3, SpeedAdd = -1.5 } },
	{ Id = "charm_scholar", Name = "Scholar", Level = 3, Price = 150, Line = "+20% XP, -15% release pearls",
		Mods = { XpMult = 1.2, PearlMult = 0.85 } },
	{ Id = "charm_pearldiver", Name = "Pearl Diver", Level = 4, Price = 300, Line = "+25% release pearls, -10% XP",
		Mods = { PearlMult = 1.25, XpMult = 0.9 } },
	{ Id = "charm_nightowl", Name = "Night Owl", Level = 5, Price = 300, Line = "+40% XP at night, -10% by day",
		Mods = { NightXpMult = 1.4, DayXpMult = 0.9 } },
	{ Id = "charm_caretaker", Name = "Caretaker", Level = 6, Price = 500, Line = "+20% pool pearls, -1 bucket",
		Mods = { PoolMult = 1.2, BucketAdd = -1 } },
	{ Id = "charm_beacon", Name = "Beacon", Level = 6, Price = 500, Line = "x2 lighthouse points, -10% release pearls",
		Mods = { LighthouseMult = 2, PearlMult = 0.9 } },
	{ Id = "charm_buddy", Name = "Buddy", Level = 7, Price = 500, Line = "+25% XP near players, -8% alone",
		Mods = { BuddyXpMult = 1.25, SoloXpMult = 0.92 } },
	{ Id = "charm_moonwalker", Name = "Moonwalker", Level = 8, Price = 800, Line = "+25% XP at night, -1 speed",
		Mods = { NightXpMult = 1.25, SpeedAdd = -1 } },
	{ Id = "charm_hoarder", Name = "Hoarder", Level = 8, Price = 800, Line = "+5 bucket, -15% XP",
		Mods = { BucketAdd = 5, XpMult = 0.85 } },
	-- Content wave 3 (GDD 14)
	{ Id = "charm_explorer", Name = "Explorer", Level = 12, Price = 1500, Line = "+4 speed, -15% pool pearls",
		Mods = { SpeedAdd = 4, PoolMult = 0.85 } },
	{ Id = "charm_gardener", Name = "Pool Gardener", Level = 14, Price = 2000, Line = "+35% pool pearls, -15% XP",
		Mods = { PoolMult = 1.35, XpMult = 0.85 } },
	{ Id = "charm_lamplight", Name = "Lamplight", Level = 16, Price = 2500, Line = "x3 lighthouse points, -2 bucket",
		Mods = { LighthouseMult = 3, BucketAdd = -2 } },
}

return Charms
