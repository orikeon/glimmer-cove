--!strict
-- Zone rows (GDD 7.2) with walkable geometry pieces (GDD 8). Pure data.
--
-- Tilted floors (T59): every Slab descends towards its Seaward side ("+Z", "-Z", "+X", "-X") by
-- Config.World.PlateauTiltDeg (or its own TiltDeg), so the waterline sweeps across it as the tide moves.
-- Reference rule: a slab keeps its nominal Top at the MID of its extent along the seaward axis
-- (TiltRef, a world X or Z coordinate, defaults to that mid). A slab that touches a neighbour without a
-- ramp instead sets TiltRef so both tops lie on one plane (or meet at a ridge), otherwise the seam would
-- step. Ramp ends whose Y equals a slab's nominal Top are snapped onto that slab's tilted top at build
-- time (ZoneUtil.snapPoint), so ramps stay flush. Area.Y is the nominal floor height only: code that needs the
-- floor at a point uses ZoneUtil.floorY(zoneId, x, z).
--
-- Resulting heights at tan(1.5 deg): kelp/coral/shore plane 4.25 (Z -60) .. -0.25 (Z 112);
-- mangrove/sunset 4.25 (ridge at Z -60) .. 0.95 (Z -186); flats/glass plane -0.95 (Z 124) .. -3.05 (Z 204)
-- .. -5.30 (Z 290). All of it is under High (4.5) and dry at Low (-6); the shelf stays the flat sea floor
-- (-10), dry only at Spring low (-12).

export type Piece = {
	Kind: string, -- "Slab" | "Ramp" | "Quad"
	-- Slab
	MinX: number?,
	MaxX: number?,
	MinZ: number?,
	MaxZ: number?,
	Top: number?,
	Bottom: number?,
	Seaward: string?, -- "+Z" (default) | "-Z" | "+X" | "-X": direction the top descends
	TiltRef: number?, -- X or Z (along Seaward) where the top equals Top; default the slab's mid
	TiltDeg: number?, -- override of Config.World.PlateauTiltDeg (keep 1-2)
	-- Ramp
	From: Vector3?,
	To: Vector3?,
	Width: number?,
	-- Quad = exactly four top corners in order around the outline; the surface is the two triangles
	-- 1-2-3 and 1-3-4; a corner Y is snapped like a ramp end.
	Corners: { Vector3 }?,
	-- All kinds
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
	Y: number, -- nominal floor height; the tilted floor at a point is ZoneUtil.floorY(zoneId, x, z)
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
	-- Numbers, plus optional Color3 overrides (Kelp: Color / Color2 for the stalks).
	Params: { [string]: any },
	Pieces: { Piece },
	Areas: { Area },
}

local function hex(s: string): Color3
	return Color3.fromHex(s)
end

local SAND_DRY = hex("#F4D9A0")
local SAND_WET = hex("#D9B77E")
local KELP_FLOOR = hex("#6FA37A")
local CORAL_STONE = hex("#F2B8A8")
local MANGROVE_FLOOR = hex("#7A9A6A")
local SUNSET_STONE = hex("#F2A58C")
local GLASS_SAND = hex("#CFE8F2")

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
				Color = SAND_DRY,
				Variant = "sand_dry",
			},
			-- Shore slab; touches Kelp Shallows / Coral Terraces at X +-120 without a ramp, so it shares their
			-- plane (TiltRef 26 = mid of their Z -60..112 floor) instead of its own mid.
			{
				Kind = "Slab",
				MinX = -120,
				MaxX = 120,
				MinZ = 62,
				MaxZ = 112,
				Top = 2,
				Bottom = -10,
				Seaward = "+Z",
				TiltRef = 26,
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
			-- Flats slab (nominal Top at its own mid, Z 164)
			{
				Kind = "Slab",
				MinX = -120,
				MaxX = 120,
				MinZ = 124,
				MaxZ = 204,
				Top = -2,
				Bottom = -10,
				Seaward = "+Z",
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
	{
		Id = "kelp_shallows",
		Name = "Kelp Shallows",
		Order = 2,
		UnlockLevel = 4,
		CatchType = "Lure",
		Family = "Bell",
		Archetype = "Kelp",
		Rect = { MinX = 120, MaxX = 320, MinZ = -60, MaxZ = 112 },
		XpMult = 1.6,
		PearlMult = 1.6,
		Respawn = 8,
		Params = { Stalks = 45, Rocks = 12, Seed = 11 },
		Pieces = {
			-- Kelp floor slab (descends south towards the glass flats ramp; nominal Top at its mid, Z 26)
			{
				Kind = "Slab",
				MinX = 120,
				MaxX = 320,
				MinZ = -60,
				MaxZ = 112,
				Top = 2,
				Bottom = -10,
				Seaward = "+Z",
				Material = "Ground",
				Color = KELP_FLOOR,
				Variant = "kelp_floor",
			},
			-- East apron: one sand ramp along the whole island east side this zone touches (Z -60..50);
			-- its low corners snap onto the kelp floor (4.252 at Z -60, 1.372 at Z 50).
			{
				Kind = "Ramp",
				From = Vector3.new(110, 6, -5),
				To = Vector3.new(120, 2, -5),
				Width = 110,
				Material = "Sand",
				Color = SAND_DRY,
				Variant = "sand_dry",
			},
			-- South-east corner patch joining apron south end, kelp floor edge, shore slab edge and the beach
			-- ramp's east end (snapped 6 / 1.372 / 1.057 / 1.057). Corner order fixed: both triangles start
			-- at the island corner.
			{
				Kind = "Quad",
				Corners = {
					Vector3.new(110, 6, 50),
					Vector3.new(120, 2, 50),
					Vector3.new(120, 2, 62),
					Vector3.new(110, 2, 62),
				},
				Material = "Sand",
				Color = SAND_DRY,
				Variant = "sand_dry",
			},
		},
		Areas = {
			{ Id = "grove", MinX = 128, MaxX = 312, MinZ = -52, MaxZ = 104, Y = 2, Nodes = { Low = 6, High = 16 } },
		},
	},
	{
		Id = "coral_terraces",
		Name = "Coral Terraces",
		Order = 3,
		UnlockLevel = 7,
		CatchType = "Bubble",
		Family = "Wand",
		Archetype = "Terraces",
		Rect = { MinX = -320, MaxX = -120, MinZ = -60, MaxZ = 112 },
		XpMult = 2.4,
		PearlMult = 2.4,
		Respawn = 6,
		Params = { Cell = 34, Mesa = 30, Step = 5, Levels = 4, Seed = 7 },
		Pieces = {
			-- Coral stone floor slab (descends south; nominal Top at its mid, Z 26)
			{
				Kind = "Slab",
				MinX = -320,
				MaxX = -120,
				MinZ = -60,
				MaxZ = 112,
				Top = 2,
				Bottom = -10,
				Seaward = "+Z",
				Material = "Limestone",
				Color = CORAL_STONE,
				Variant = "coral_stone",
			},
			-- West apron: one sand ramp along the whole island west side this zone touches (Z -60..50);
			-- its low corners snap onto the coral floor (4.252 at Z -60, 1.372 at Z 50).
			{
				Kind = "Ramp",
				From = Vector3.new(-110, 6, -5),
				To = Vector3.new(-120, 2, -5),
				Width = 110,
				Material = "Sand",
				Color = SAND_DRY,
				Variant = "sand_dry",
			},
			-- South-west corner patch joining apron south end, coral floor edge, shore slab edge and the beach
			-- ramp's west end (snapped 6 / 1.372 / 1.057 / 1.057). Corner order fixed: both triangles start
			-- at the island corner.
			{
				Kind = "Quad",
				Corners = {
					Vector3.new(-110, 6, 50),
					Vector3.new(-120, 2, 50),
					Vector3.new(-120, 2, 62),
					Vector3.new(-110, 2, 62),
				},
				Material = "Sand",
				Color = SAND_DRY,
				Variant = "sand_dry",
			},
		},
		Areas = {
			{ Id = "terraces", MinX = -312, MaxX = -128, MinZ = -52, MaxZ = 104, Y = 2, Nodes = { Low = 12, High = 12 } },
		},
	},
	-- Content wave 2 (GDD 14): reuses the Kelp archetype north of Kelp Shallows.
	{
		Id = "mangrove_maze",
		Name = "Mangrove Maze",
		Order = 4,
		UnlockLevel = 12,
		CatchType = "Lure",
		Family = "Bell",
		Archetype = "Kelp",
		Rect = { MinX = 120, MaxX = 320, MinZ = -186, MaxZ = -60 },
		XpMult = 3.4,
		PearlMult = 3.4,
		Respawn = 8,
		Params = { Stalks = 60, Rocks = 16, Seed = 23, Color = hex("#5E8C4A"), Color2 = hex("#3D6B3A") },
		Pieces = {
			-- Mangrove floor slab; touches the north edge of Kelp Shallows at Z -60 (same Top, no ramp).
			-- Descends north (towards the sea strip at the north wall) from a ridge at that seam:
			-- TiltRef -146 mirrors the kelp mid (Z 26) around Z -60, so both tops meet at the same height.
			{
				Kind = "Slab",
				MinX = 110,
				MaxX = 320,
				MinZ = -186,
				MaxZ = -60,
				Top = 2,
				Bottom = -10,
				Seaward = "-Z",
				TiltRef = -146,
				Material = "Ground",
				Color = MANGROVE_FLOOR,
				Variant = "kelp_floor",
			},
		},
		Areas = {
			{ Id = "maze", MinX = 128, MaxX = 312, MinZ = -178, MaxZ = -68, Y = 2, Nodes = { Low = 14, High = 10 } },
		},
	},
	-- Content wave 3 (GDD 14): reuses the Terraces archetype north of Coral Terraces.
	{
		Id = "sunset_reef",
		Name = "Sunset Reef",
		Order = 5,
		UnlockLevel = 16,
		CatchType = "Bubble",
		Family = "Wand",
		Archetype = "Terraces",
		Rect = { MinX = -320, MaxX = -120, MinZ = -186, MaxZ = -60 },
		XpMult = 5,
		PearlMult = 5,
		Respawn = 6,
		Params = { Cell = 34, Mesa = 30, Step = 5, Levels = 4, Seed = 13 },
		Pieces = {
			-- Reef floor slab; touches the north edge of Coral Terraces at Z -60 (same Top, no ramp).
			-- Ridge at that seam like Mangrove Maze (TiltRef -146 mirrors the coral mid Z 26 around Z -60).
			{
				Kind = "Slab",
				MinX = -320,
				MaxX = -110,
				MinZ = -186,
				MaxZ = -60,
				Top = 2,
				Bottom = -10,
				Seaward = "-Z",
				TiltRef = -146,
				Material = "Limestone",
				Color = SUNSET_STONE,
				Variant = "coral_stone",
			},
		},
		Areas = {
			{ Id = "reef", MinX = -312, MaxX = -128, MinZ = -178, MaxZ = -68, Y = 2, Nodes = { Low = 12, High = 12 } },
		},
	},
	-- Content wave 3 (GDD 14): reuses the Flats archetype south of Kelp Shallows.
	{
		Id = "glass_flats",
		Name = "Glass Flats",
		Order = 6,
		UnlockLevel = 20,
		CatchType = "Scoop",
		Family = "Net",
		Archetype = "Flats",
		Rect = { MinX = 120, MaxX = 320, MinZ = 112, MaxZ = 290 },
		XpMult = 7,
		PearlMult = 7,
		Respawn = 5,
		GlowChance = 0.1,
		Params = { Rocks = 18, Seed = 31 },
		Pieces = {
			-- Ramp down from the south edge of Kelp Shallows
			{
				Kind = "Ramp",
				From = Vector3.new(220, 2, 112),
				To = Vector3.new(220, -2, 124),
				Width = 200,
				Material = "Sand",
				Color = GLASS_SAND,
				Variant = "sand_wet",
			},
			-- Glass flats slab; touches the Shell Flats flats slab at X 120 without a ramp, so it shares that
			-- plane (TiltRef 164 = flats mid) instead of its own mid.
			{
				Kind = "Slab",
				MinX = 120,
				MaxX = 320,
				MinZ = 124,
				MaxZ = 290,
				Top = -2,
				Bottom = -10,
				Seaward = "+Z",
				TiltRef = 164,
				Material = "Sand",
				Color = GLASS_SAND,
				Variant = "sand_wet",
			},
		},
		Areas = {
			{ Id = "glass", MinX = 126, MaxX = 314, MinZ = 130, MaxZ = 284, Y = -2, Nodes = { Low = 18, High = 6 } },
		},
	},
}

return Zones
