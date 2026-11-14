--!strict
-- Pearl upgrades (GDD 4.5). Cost of the next level = floor(Base * Growth ^ level + 0.5). Pure data.

export type Upgrade = {
	Id: string,
	Name: string,
	Line: string,
	Stat: string,
	Add: number?,
	Mult: number?,
	Max: number,
	Base: number,
	Growth: number,
}

local Upgrades: { Upgrade } = {
	{ Id = "bucket", Name = "Bigger Bucket", Line = "+1 bucket space", Stat = "BucketCap", Add = 1, Max = 15, Base = 25, Growth = 1.55 },
	{ Id = "scoop", Name = "Quick Hands", Line = "7% faster shell scooping", Stat = "HoldTime", Mult = 0.93, Max = 10, Base = 40, Growth = 1.6 },
	{ Id = "stride", Name = "Sea Legs", Line = "+0.6 walk speed", Stat = "WalkSpeed", Add = 0.6, Max = 10, Base = 60, Growth = 1.6 },
	{ Id = "pool", Name = "Pool Nook", Line = "+1 resident slot", Stat = "PoolSlots", Add = 1, Max = 9, Base = 120, Growth = 2.0 },
	{ Id = "clam", Name = "Pearl Clam", Line = "+30 min clam capacity", Stat = "ClamCapMinutes", Add = 30, Max = 12, Base = 80, Growth = 1.7 },
}

return Upgrades
