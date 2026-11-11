--!strict
-- Tools (GDD 5.2): sidegrades per family. Mods apply only while catching or using the ability in a zone of
-- that family; missing mod fields mean 1. Price 0 tools are owned automatically from their Level. Pure data.
-- No row changes spawn or variant odds (GDD 15, rule 3).

export type Mods = {
	HoldMult: number?,
	XpMult: number?,
	PearlMult: number?,
	CooldownMult: number?,
	RadiusMult: number?,
	DurationMult: number?,
	PowerMult: number?,
}

export type Tool = {
	Id: string,
	Family: string,
	Name: string,
	Level: number,
	Price: number,
	Line: string,
	Mods: Mods,
}

local Tools: { Tool } = {
	{ Id = "net_trusty", Family = "Net", Name = "Trusty Net", Level = 1, Price = 0, Line = "Balanced.", Mods = {} },
	{ Id = "net_swift", Family = "Net", Name = "Swift Net", Level = 5, Price = 400,
		Line = "Faster scoops and Dash, 15% fewer release pearls.",
		Mods = { HoldMult = 0.6, PearlMult = 0.85, CooldownMult = 0.8 } },
	{ Id = "net_heavy", Family = "Net", Name = "Heavy Net", Level = 5, Price = 400,
		Line = "Slower scoops, 30% more release pearls.",
		Mods = { HoldMult = 1.35, PearlMult = 1.3 } },
	{ Id = "bell_brass", Family = "Bell", Name = "Brass Bell", Level = 4, Price = 0, Line = "Balanced.", Mods = {} },
	{ Id = "bell_wide", Family = "Bell", Name = "Wide Bell", Level = 8, Price = 900,
		Line = "Bigger Chime, shorter charm.",
		Mods = { RadiusMult = 1.4, DurationMult = 0.7 } },
	{ Id = "bell_long", Family = "Bell", Name = "Long Bell", Level = 8, Price = 900,
		Line = "Longer charm, slower recharge.",
		Mods = { DurationMult = 1.5, CooldownMult = 1.3 } },
	{ Id = "wand_reed", Family = "Wand", Name = "Reed Wand", Level = 7, Price = 0, Line = "Balanced.", Mods = {} },
	{ Id = "wand_gust", Family = "Wand", Name = "Gust Wand", Level = 10, Price = 1500,
		Line = "Higher Updraft, slower recharge.",
		Mods = { PowerMult = 1.3, CooldownMult = 1.3 } },
	{ Id = "wand_breeze", Family = "Wand", Name = "Breeze Wand", Level = 10, Price = 1500,
		Line = "Quicker Updraft, lower jump.",
		Mods = { CooldownMult = 0.6, PowerMult = 0.85 } },
	-- Content wave 2 (GDD 14)
	-- NOTE: XpMult 0.9 / PearlMult 1.1 added per review so each row has one mod below and one above neutral.
	{ Id = "bell_echo", Family = "Bell", Name = "Echo Bell", Level = 13, Price = 2500,
		Line = "Bigger, longer Chime, much slower recharge, 10% less XP.",
		Mods = { RadiusMult = 1.2, DurationMult = 1.2, CooldownMult = 1.5, XpMult = 0.9 } },
	{ Id = "bell_quick", Family = "Bell", Name = "Quick Bell", Level = 13, Price = 2500,
		Line = "Fast recharge, smaller Chime, 10% more release pearls.",
		Mods = { CooldownMult = 0.6, RadiusMult = 0.75, PearlMult = 1.1 } },
	-- Content wave 3 (GDD 14)
	{ Id = "net_feather", Family = "Net", Name = "Feather Net", Level = 20, Price = 6000,
		Line = "Very fast scoops, 15% less XP.",
		Mods = { HoldMult = 0.5, XpMult = 0.85 } },
	{ Id = "net_scholar", Family = "Net", Name = "Scholar Net", Level = 20, Price = 6000,
		Line = "25% more XP, slower scoops.",
		Mods = { XpMult = 1.25, HoldMult = 1.25 } },
	{ Id = "wand_storm", Family = "Wand", Name = "Storm Wand", Level = 16, Price = 4000,
		Line = "Huge Updraft, slow recharge.",
		Mods = { PowerMult = 1.5, CooldownMult = 1.6 } },
	{ Id = "wand_feather", Family = "Wand", Name = "Feather Wand", Level = 16, Price = 4000,
		Line = "Rapid small Updrafts.",
		Mods = { CooldownMult = 0.5, PowerMult = 0.7 } },
}

return Tools
