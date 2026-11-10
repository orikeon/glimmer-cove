--!strict
-- Zone rows (GDD 7.2) with walkable geometry pieces (GDD 8). Pure data.

export type Piece = {
	Kind: string, -- "Slab" | "Ramp"
	-- Slab
	MinX: number?,
	MaxX: number?,
	MinZ: number?,
	MaxZ: number?,
	Top: number?,
	Bottom: number?,
	-- Ramp
	From: Vector3?,
	To: Vector3?,
	Width: number?,
	-- Both
	Material: string,
	Color: Color3,
	Variant: string,
}

export type Area = {
	Id: string,
	MinX: number,
	MaxX: number,
	MinZ: number,
	MaxZ: number,
	Y: number,
	Nodes: { Low: number, High: number },
	SpringOnly: boolean?,
	XpMult: number?,
	PearlMult: number?,
}

export type Zone = {
	Id: string,
	Name: string,
	Order: number,
	UnlockLevel: number,
	CatchType: string,
	Family: string,
	Archetype: string,
	Rect: { MinX: number, MaxX: number, MinZ: number, MaxZ: number },
	XpMult: number,
	PearlMult: number,
	Respawn: number,
	GlowChance: number?,
	Params: { [string]: number },
	Pieces: { Piece },
	Areas: { Area },
}

local function hex(s: string): Color3
	return Color3.fromHex(s)
end

local SAND_DRY = hex("#F4D9A0")
local SAND_WET = hex("#D9B77E")

local Zones: { Zone } = {
	{
		Id = "shell_flats",
		Name = "Shell Flats",
		Order = 1,
		UnlockLevel = 1,
		CatchType = "Scoop",
		Family = "Net",
		Archetype = "Flats",
		Rect = { MinX = -120, MaxX = 120, MinZ = 62, MaxZ = 290 },
		XpMult = 1,
		PearlMult = 1,
		Respawn = 5,
		GlowChance = 0.08,
		Params = { Rocks = 24, Seed = 3 },
		Pieces = {
			-- Beach ramp from the island down to the shore
			{
				Kind = "Ramp",
				From = Vector3.new(0, 6, 50),
				To = Vector3.new(0, 2, 62),
				Width = 220,
				Material = "Sand",
				Color = SAND_WET,
				Variant = "sand_wet",
			},
			-- Shore slab
			{
				Kind = "Slab",
				MinX = -120,
				MaxX = 120,
				MinZ = 62,
				MaxZ = 112,
				Top = 2,
				Bottom = -10,
				Material = "Sand",
				Color = SAND_DRY,
				Variant = "sand_dry",
			},
			-- Shore to flats
			{
				Kind = "Ramp",
				From = Vector3.new(0, 2, 112),
				To = Vector3.new(0, -2, 124),
				Width = 240,
				Material = "Sand",
				Color = SAND_WET,
				Variant = "sand_wet",
			},
			-- Flats slab
			{
				Kind = "Slab",
				MinX = -120,
				MaxX = 120,
				MinZ = 124,
				MaxZ = 204,
				Top = -2,
				Bottom = -10,
				Material = "Sand",
				Color = SAND_WET,
				Variant = "sand_wet",
			},
			-- Flats down to the shelf (sea floor)
			{
				Kind = "Ramp",
				From = Vector3.new(0, -2, 204),
				To = Vector3.new(0, -10, 220),
				Width = 240,
				Material = "Sand",
				Color = SAND_WET,
				Variant = "sand_wet",
			},
		},
		Areas = {
			{ Id = "shore", MinX = -116, MaxX = 116, MinZ = 62, MaxZ = 112, Y = 2, Nodes = { Low = 10, High = 10 } },
			{ Id = "flats", MinX = -116, MaxX = 116, MinZ = 124, MaxZ = 204, Y = -2, Nodes = { Low = 16, High = 0 } },
			{
				Id = "shelf",
				MinX = -116,
				MaxX = 116,
				MinZ = 224,
				MaxZ = 288,
				Y = -10,
				Nodes = { Low = 10, High = 0 },
				SpringOnly = true,
				XpMult = 2,
				PearlMult = 2,
			},
		},
	},
}

return Zones
