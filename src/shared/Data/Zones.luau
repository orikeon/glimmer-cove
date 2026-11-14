--!strict
-- Zone rows (GDD 7.2) with walkable geometry pieces (GDD 8). Pure data.
--
-- Tilted floors (T59, one tide direction T64): every Slab descends towards +Z, the open sea (GDD 8), by
-- Config.World.PlateauTiltDeg (or its own TiltDeg), so the waterline sweeps across the whole map in one
-- direction as the tide moves. `Seaward` is always "+Z" (or omitted, which means "+Z").
-- Reference rule: a slab keeps its nominal Top at the MID of its Z extent (TiltRef, a world Z coordinate,
-- defaults to that mid). Slabs that sit side by side (seam along X) share one plane: same Top, TiltRef and
-- tilt. A north neighbour meets its south neighbour either on that same plane or through ONE full-width
-- ramp, never a step. Ramp ends and Quad corners whose Y equals a slab's nominal Top are snapped onto that
-- slab's tilted top at build time (ZoneUtil.snapPoint), so ramps stay flush. Area.Y is the nominal floor
-- height only: code that needs the floor at a point uses ZoneUtil.floorY(zoneId, x, z).
--
-- Resulting heights at tan(1.5 deg): kelp/coral/shore plane 4.25 (Z -60) .. -0.25 (Z 112);
-- mangrove/sunset plane 4.25 (Z -186) .. 1.27 (Z -72), joined to the kelp/coral north edge (4.25) by a
-- full-width bank ramp (Z -72..-60) in the zone's own floor material (T68; sand_dry stays on the island ramps); flats/glass plane -0.95 (Z 124) .. -3.05 (Z 204) .. -5.30 (Z 290).
-- All of it is under High (4.5) and dry at Low (-6); the shelf stays the flat sea floor (-10), dry only at
-- Spring low (-12).
--
-- Seabed ramps (T69): every open outer zone edge has a full-width ramp down to the sea floor (-10) in the
-- zone's own floor material, 30 studs out (10 at the south edge, where the sea floor ends), at most
-- 25.4 degrees like the T68 walk-outs. One ramp per straight stretch of the edge (long tilted stretches are
-- split in two so the twisted build stays cheap); the high corners use Y 2 / -2 and snap onto the slab
-- edge. Convex corners are hip Quads (high corner first, the rest on the sea floor); the concave corner
-- between Coral Terraces and the Shell Flats west side is two Quads. Seabed spawn areas (Shell Flats,
-- Id "shelf" so they roll the deep shelf species) cover the bare sea floor around the zones, SpringOnly.

export type Piece = {
	Kind: string, -- "Slab" | "Ramp" | "Quad"
	-- Slab
	MinX: number?,
	MaxX: number?,
	MinZ: number?,
	MaxZ: number?,
	Top: number?,
	Bottom: number?,
	Seaward: string?, -- direction the top descends; always "+Z" (default), see the one-direction rule above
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
	-- Seabed area (T69): nodes sit on bare sea floor only (ZoneUtil.seabedFloorY), MinSpacing across areas.
	Seabed: boolean?,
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

-- Seabed ramp pieces (T69) in a zone's own floor style.
type Style = { Material: string, Color: Color3, Variant: string }

local FLATS_STYLE: Style = { Material = "Sand", Color = SAND_WET, Variant = "sand_wet" }
local KELP_STYLE: Style = { Material = "Ground", Color = KELP_FLOOR, Variant = "kelp_floor" }
local CORAL_STYLE: Style = { Material = "Limestone", Color = CORAL_STONE, Variant = "coral_stone" }
local MANGROVE_STYLE: Style = { Material = "Ground", Color = MANGROVE_FLOOR, Variant = "kelp_floor" }
local SUNSET_STYLE: Style = { Material = "Limestone", Color = SUNSET_STONE, Variant = "coral_stone" }
local GLASS_STYLE: Style = { Material = "Sand", Color = GLASS_SAND, Variant = "glass_sand" }

local function ramp(from: Vector3, to: Vector3, width: number, style: Style): Piece
	return {
		Kind = "Ramp",
		From = from,
		To = to,
		Width = width,
		Material = style.Material,
		Color = style.Color,
		Variant = style.Variant,
	}
end

local function quad(corners: { Vector3 }, style: Style): Piece
	return {
		Kind = "Quad",
		Corners = corners,
		Material = style.Material,
		Color = style.Color,
		Variant = style.Variant,
	}
end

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
			-- Seabed ramps (T69) along the west side X -120 (Z 112..220) down to the sea floor at X -150.
			-- Concave corner with the Coral Terraces south ramp: two quads, split at Z 124 where the shore ramp
			-- meets the flats slab. -4.1512 = the coral south ramp's east side at Z 124 (-0.252 -> -10 over 30).
			-- Corner order fixed (rectangles: c2 - c1 == c3 - c4).
			quad({
				Vector3.new(-120, 2, 112),
				Vector3.new(-150, 2, 112),
				Vector3.new(-150, -4.1512, 124),
				Vector3.new(-120, -2, 124),
			}, FLATS_STYLE),
			quad({
				Vector3.new(-120, -2, 124),
				Vector3.new(-150, -4.1512, 124),
				Vector3.new(-150, -10, 142),
				Vector3.new(-120, -2, 142),
			}, FLATS_STYLE),
			-- Along the flats slab (Z 142..204).
			ramp(Vector3.new(-120, -2, 173), Vector3.new(-150, -10, 173), 62, FLATS_STYLE),
			-- Beside the flats -> shelf ramp (Z 204..220): hip, high corner first.
			quad({
				Vector3.new(-120, -2, 204),
				Vector3.new(-150, -10, 204),
				Vector3.new(-150, -10, 220),
				Vector3.new(-120, -10, 220),
			}, FLATS_STYLE),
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
			-- Seabed areas (T69): the bare sea floor around every zone, 2 studs clear of ramp feet and walls.
			-- Id "shelf" so they roll the shelf's deep species (Data/Glims lists species per area Id); no area
			-- multipliers, so the shelf itself stays the premium spot. Low counts follow the shelf density
			-- (10 per 232 x 64, about 1 per 1485 sq studs); High 0 like every sea floor area. Total 31.
			-- North band beyond the north ramps (716 x 6).
			{ Id = "shelf", MinX = -358, MaxX = 358, MinZ = -224, MaxZ = -218, Y = -10, Nodes = { Low = 3, High = 0 }, SpringOnly = true, Seabed = true },
			-- North of the pit behind the plots, between the two walk-out corners (156 x 26).
			{ Id = "shelf", MinX = -78, MaxX = 78, MinZ = -214, MaxZ = -188, Y = -10, Nodes = { Low = 3, High = 0 }, SpringOnly = true, Seabed = true },
			-- West strip beyond the Sunset Reef / Coral Terraces ramps (6 x 354).
			{ Id = "shelf", MinX = -358, MaxX = -352, MinZ = -214, MaxZ = 140, Y = -10, Nodes = { Low = 1, High = 0 }, SpringOnly = true, Seabed = true },
			-- South-west sea floor, north half (206 x 76) and south half up to the shelf (236 x 76).
			{ Id = "shelf", MinX = -358, MaxX = -152, MinZ = 144, MaxZ = 220, Y = -10, Nodes = { Low = 10, High = 0 }, SpringOnly = true, Seabed = true },
			{ Id = "shelf", MinX = -358, MaxX = -122, MinZ = 222, MaxZ = 298, Y = -10, Nodes = { Low = 12, High = 0 }, SpringOnly = true, Seabed = true },
			-- East strip beyond the Mangrove Maze / Kelp Shallows / Glass Flats ramps (6 x 512).
			{ Id = "shelf", MinX = 352, MaxX = 358, MinZ = -214, MaxZ = 298, Y = -10, Nodes = { Low = 2, High = 0 }, SpringOnly = true, Seabed = true },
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
			-- Seabed ramps (T69) along the east edge X 320 (Z -60..112, 4.252 -> -0.252) down to X 350, in two.
			ramp(Vector3.new(320, 2, -17), Vector3.new(350, -10, -17), 86, KELP_STYLE),
			ramp(Vector3.new(320, 2, 69), Vector3.new(350, -10, 69), 86, KELP_STYLE),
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
			-- Seabed ramps (T69) along the west edge X -320 (Z -60..112) down to X -350, in two.
			ramp(Vector3.new(-320, 2, -17), Vector3.new(-350, -10, -17), 86, CORAL_STYLE),
			ramp(Vector3.new(-320, 2, 69), Vector3.new(-350, -10, 69), 86, CORAL_STYLE),
			-- South-west corner hip (X -350..-320, Z 112..142), high corner first.
			quad({
				Vector3.new(-320, 2, 112),
				Vector3.new(-350, -10, 112),
				Vector3.new(-350, -10, 142),
				Vector3.new(-320, -10, 142),
			}, CORAL_STYLE),
			-- Along the south edge Z 112 (-0.252, level) down to Z 142, X -320..-150; X -150..-120 is the
			-- concave corner pair in Shell Flats.
			ramp(Vector3.new(-235, 2, 112), Vector3.new(-235, -10, 142), 170, CORAL_STYLE),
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
			-- Mangrove floor slab: own south-descending plane with the kelp height range,
			-- 4.252 at Z -186 down to 1.267 at Z -72 (TiltRef -100).
			{
				Kind = "Slab",
				MinX = 120,
				MaxX = 320,
				MinZ = -186,
				MaxZ = -72,
				Top = 2,
				Bottom = -10,
				Seaward = "+Z",
				TiltRef = -100,
				Material = "Ground",
				Color = MANGROVE_FLOOR,
				Variant = "kelp_floor",
			},
			-- Tab north of the island's north-east corner (same plane as the floor slab).
			{
				Kind = "Slab",
				MinX = 110,
				MaxX = 120,
				MinZ = -186,
				MaxZ = -172,
				Top = 2,
				Bottom = -10,
				Seaward = "+Z",
				TiltRef = -100,
				Material = "Ground",
				Color = MANGROVE_FLOOR,
				Variant = "kelp_floor",
			},
			-- Full-width bank ramp up to the Kelp Shallows north edge (snaps to 1.267 -> 4.252, 14 degrees).
			-- Drawn in the zone's own floor material (T68), not wet sand.
			{
				Kind = "Ramp",
				From = Vector3.new(220, 2, -72),
				To = Vector3.new(220, 2, -60),
				Width = 200,
				Material = "Ground",
				Color = MANGROVE_FLOOR,
				Variant = "kelp_floor",
			},
			-- Bank corner between the island side and the bank ramp (Z -72..-60).
			{
				Kind = "Ramp",
				From = Vector3.new(110, 6, -66),
				To = Vector3.new(120, 2, -66),
				Width = 12,
				Material = "Sand",
				Color = SAND_DRY,
				Variant = "sand_dry",
			},
			-- North apron along the island east side (Z -160..-72).
			{
				Kind = "Ramp",
				From = Vector3.new(110, 6, -116),
				To = Vector3.new(120, 2, -116),
				Width = 88,
				Material = "Sand",
				Color = SAND_DRY,
				Variant = "sand_dry",
			},
			-- Hip patch around the island's north-east corner (snapped 6 / 3.885 / 3.885 / 3.571).
			-- Corner order fixed.
			{
				Kind = "Quad",
				Corners = {
					Vector3.new(110, 6, -160),
					Vector3.new(110, 2, -172),
					Vector3.new(120, 2, -172),
					Vector3.new(120, 2, -160),
				},
				Material = "Sand",
				Color = SAND_DRY,
				Variant = "sand_dry",
			},
			-- Walk-out from the pit behind the plots (sea floor -10) up the whole platform edge at X 110, from
			-- the tab's outer corner (Z -186) to the island skirt (Z -161), in the zone's floor material (T68).
			-- Two pieces because that edge kinks at Z -172 (tab top -> hip patch): a ramp up to the tab edge
			-- (4.252 / 3.885) over 30 studs, at most 25.4 degrees, no step...
			{
				Kind = "Ramp",
				From = Vector3.new(80, -10, -179),
				To = Vector3.new(110, 2, -179),
				Width = 14,
				Material = "Ground",
				Color = MANGROVE_FLOOR,
				Variant = "kelp_floor",
			},
			-- ...and a quad up to the hip patch's pit-side edge (3.885 at Z -172 -> 5.824 at Z -161, on its line
			-- from 3.885 to the island corner's 6 at Z -160). It stops at the skirt (Z -161) so the island's north
			-- edge still drops onto open sea floor (Config.World.SeaFloorOpen "back"), never onto a ramp.
			-- Corner order fixed (a rectangle: c2 - c1 == c3 - c4).
			{
				Kind = "Quad",
				Corners = {
					Vector3.new(80, -10, -172),
					Vector3.new(110, 2, -172),
					Vector3.new(110, 5.824, -161),
					Vector3.new(80, -10, -161),
				},
				Material = "Ground",
				Color = MANGROVE_FLOOR,
				Variant = "kelp_floor",
			},
			-- Seabed ramps (T69) along the east edge X 320 down to X 350: the floor slab (Z -186..-72, in two)
			-- and the bank ramp (Z -72..-60, 1.267 -> 4.252).
			ramp(Vector3.new(320, 2, -157.5), Vector3.new(350, -10, -157.5), 57, MANGROVE_STYLE),
			ramp(Vector3.new(320, 2, -100.5), Vector3.new(350, -10, -100.5), 57, MANGROVE_STYLE),
			ramp(Vector3.new(320, 2, -66), Vector3.new(350, -10, -66), 12, MANGROVE_STYLE),
			-- North-east corner hip (X 320..350, Z -216..-186), high corner first.
			quad({
				Vector3.new(320, 2, -186),
				Vector3.new(350, -10, -186),
				Vector3.new(350, -10, -216),
				Vector3.new(320, -10, -216),
			}, MANGROVE_STYLE),
			-- Along the north edge Z -186 (4.252, level) of the floor slab and tab, X 110..320, down to Z -216
			-- (the sea floor was extended north for it, Config.World.SeaFloor).
			ramp(Vector3.new(215, 2, -186), Vector3.new(215, -10, -216), 210, MANGROVE_STYLE),
			-- Hip in front of the walk-out ramp's north side (X 80..110), so the north ramp runs to the corner.
			quad({
				Vector3.new(110, 2, -186),
				Vector3.new(110, -10, -216),
				Vector3.new(80, -10, -216),
				Vector3.new(80, -10, -186),
			}, MANGROVE_STYLE),
		},
		Areas = {
			{ Id = "maze", MinX = 128, MaxX = 312, MinZ = -178, MaxZ = -76, Y = 2, Nodes = { Low = 14, High = 10 } },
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
			-- Reef floor slab (must stay the FIRST piece: the Terraces decorator reads the first Slab).
			-- Same plane as Mangrove Maze: 4.252 at Z -186 down to 1.267 at Z -72 (TiltRef -100).
			{
				Kind = "Slab",
				MinX = -320,
				MaxX = -120,
				MinZ = -186,
				MaxZ = -72,
				Top = 2,
				Bottom = -10,
				Seaward = "+Z",
				TiltRef = -100,
				Material = "Limestone",
				Color = SUNSET_STONE,
				Variant = "coral_stone",
			},
			-- Tab north of the island's north-west corner (same plane as the floor slab).
			{
				Kind = "Slab",
				MinX = -120,
				MaxX = -110,
				MinZ = -186,
				MaxZ = -172,
				Top = 2,
				Bottom = -10,
				Seaward = "+Z",
				TiltRef = -100,
				Material = "Limestone",
				Color = SUNSET_STONE,
				Variant = "coral_stone",
			},
			-- Full-width bank ramp up to the Coral Terraces north edge (snaps to 1.267 -> 4.252, 14 degrees).
			-- Drawn in the zone's own stone (T68), not wet sand.
			{
				Kind = "Ramp",
				From = Vector3.new(-220, 2, -72),
				To = Vector3.new(-220, 2, -60),
				Width = 200,
				Material = "Limestone",
				Color = SUNSET_STONE,
				Variant = "coral_stone",
			},
			-- Bank corner between the island side and the bank ramp (Z -72..-60).
			{
				Kind = "Ramp",
				From = Vector3.new(-110, 6, -66),
				To = Vector3.new(-120, 2, -66),
				Width = 12,
				Material = "Sand",
				Color = SAND_DRY,
				Variant = "sand_dry",
			},
			-- North apron along the island west side (Z -160..-72).
			{
				Kind = "Ramp",
				From = Vector3.new(-110, 6, -116),
				To = Vector3.new(-120, 2, -116),
				Width = 88,
				Material = "Sand",
				Color = SAND_DRY,
				Variant = "sand_dry",
			},
			-- Hip patch around the island's north-west corner (snapped 6 / 3.885 / 3.885 / 3.571).
			-- Corner order fixed.
			{
				Kind = "Quad",
				Corners = {
					Vector3.new(-110, 6, -160),
					Vector3.new(-110, 2, -172),
					Vector3.new(-120, 2, -172),
					Vector3.new(-120, 2, -160),
				},
				Material = "Sand",
				Color = SAND_DRY,
				Variant = "sand_dry",
			},
			-- Walk-out from the pit behind the plots up the whole platform edge at X -110 (Z -186 .. -161), in the
			-- zone's stone (T68); mirror of the Mangrove Maze pair: a ramp up to the tab edge...
			{
				Kind = "Ramp",
				From = Vector3.new(-80, -10, -179),
				To = Vector3.new(-110, 2, -179),
				Width = 14,
				Material = "Limestone",
				Color = SUNSET_STONE,
				Variant = "coral_stone",
			},
			-- ...and a quad up to the hip patch's pit-side edge (3.885 at Z -172 -> 5.824 at Z -161), stopping at
			-- the skirt. Corner order fixed (a rectangle: c2 - c1 == c3 - c4).
			{
				Kind = "Quad",
				Corners = {
					Vector3.new(-80, -10, -172),
					Vector3.new(-110, 2, -172),
					Vector3.new(-110, 5.824, -161),
					Vector3.new(-80, -10, -161),
				},
				Material = "Limestone",
				Color = SUNSET_STONE,
				Variant = "coral_stone",
			},
			-- Seabed ramps (T69), mirror of Mangrove Maze: west edge X -320 down to X -350 (floor slab in two,
			-- bank ramp), north-west corner hip, north edge Z -186 down to Z -216, hip at the walk-out corner.
			ramp(Vector3.new(-320, 2, -157.5), Vector3.new(-350, -10, -157.5), 57, SUNSET_STYLE),
			ramp(Vector3.new(-320, 2, -100.5), Vector3.new(-350, -10, -100.5), 57, SUNSET_STYLE),
			ramp(Vector3.new(-320, 2, -66), Vector3.new(-350, -10, -66), 12, SUNSET_STYLE),
			quad({
				Vector3.new(-320, 2, -186),
				Vector3.new(-350, -10, -186),
				Vector3.new(-350, -10, -216),
				Vector3.new(-320, -10, -216),
			}, SUNSET_STYLE),
			ramp(Vector3.new(-215, 2, -186), Vector3.new(-215, -10, -216), 210, SUNSET_STYLE),
			quad({
				Vector3.new(-110, 2, -186),
				Vector3.new(-110, -10, -216),
				Vector3.new(-80, -10, -216),
				Vector3.new(-80, -10, -186),
			}, SUNSET_STYLE),
		},
		Areas = {
			{ Id = "reef", MinX = -312, MaxX = -128, MinZ = -178, MaxZ = -76, Y = 2, Nodes = { Low = 12, High = 12 } },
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
		-- Glass rocks (T65): the Flats decorator restyles every rock part with these optional overrides.
		Params = {
			Rocks = 18,
			Seed = 31,
			RockColor = hex("#9FE3F5"),
			RockMaterial = "Glass",
			RockTransparency = 0.35,
		},
		-- Every piece is glass sand (T65): Sand tinted GLASS_SAND with its own `glass_sand` variant (until it
		-- is baked MaterialLib falls back to the tinted Sand), so it no longer looks like Shell Flats.
		Pieces = {
			-- Ramp down from the south edge of Kelp Shallows
			{
				Kind = "Ramp",
				From = Vector3.new(220, 2, 112),
				To = Vector3.new(220, -2, 124),
				Width = 200,
				Material = "Sand",
				Color = GLASS_SAND,
				Variant = "glass_sand",
			},
			-- Main glass floor; on the Shell Flats flats plane (TiltRef 164 = flats mid) instead of its own mid.
			{
				Kind = "Slab",
				MinX = 136,
				MaxX = 320,
				MinZ = 124,
				MaxZ = 290,
				Top = -2,
				Bottom = -10,
				Seaward = "+Z",
				TiltRef = 164,
				Material = "Sand",
				Color = GLASS_SAND,
				Variant = "glass_sand",
			},
			-- West strip on the same plane as the Shell Flats flats slab it touches at X 120 (Z 124..204).
			{
				Kind = "Slab",
				MinX = 120,
				MaxX = 136,
				MinZ = 124,
				MaxZ = 204,
				Top = -2,
				Bottom = -10,
				Seaward = "+Z",
				TiltRef = 164,
				Material = "Sand",
				Color = GLASS_SAND,
				Variant = "glass_sand",
			},
			-- Corner patch (snapped -3.047 / -3.047 / -3.466 / -10). Corner order fixed: triangle 1-2-3
			-- continues the glass floor, triangle 1-3-4 folds down to the foot of the Shell Flats ramp (31 deg).
			{
				Kind = "Quad",
				Corners = {
					Vector3.new(120, -2, 204),
					Vector3.new(136, -2, 204),
					Vector3.new(136, -2, 220),
					Vector3.new(120, -10, 220),
				},
				Material = "Sand",
				Color = GLASS_SAND,
				Variant = "glass_sand",
			},
			-- Shelf ramp along the west flank (X 120..136, Z 220..290): from the shelf (-10) up to the glass
			-- floor (-3.466 .. -5.299), 16 to 22 degrees.
			{
				Kind = "Ramp",
				From = Vector3.new(120, -10, 255),
				To = Vector3.new(136, -2, 255),
				Width = 70,
				Material = "Sand",
				Color = GLASS_SAND,
				Variant = "glass_sand",
			},
			-- Seabed ramps (T69) along the east edge X 320 down to X 350: beside the ramp from Kelp Shallows
			-- (Z 112..124, -0.252 -> -0.953; a quad, its two high corners snap onto different slabs)...
			quad({
				Vector3.new(320, -2, 124),
				Vector3.new(350, -10, 124),
				Vector3.new(350, -10, 112),
				Vector3.new(320, 2, 112),
			}, GLASS_STYLE),
			-- ...and along the main glass floor (Z 124..290, -0.953 -> -5.299), in two.
			ramp(Vector3.new(320, -2, 165.5), Vector3.new(350, -10, 165.5), 83, GLASS_STYLE),
			ramp(Vector3.new(320, -2, 248.5), Vector3.new(350, -10, 248.5), 83, GLASS_STYLE),
			-- South-east corner hip (X 320..350, Z 290..300), high corner first.
			quad({
				Vector3.new(320, -2, 290),
				Vector3.new(350, -10, 290),
				Vector3.new(350, -10, 300),
				Vector3.new(320, -10, 300),
			}, GLASS_STYLE),
			-- Along the south edge Z 290 (-5.299, level) of the main floor, X 136..320: the sea floor ends at
			-- Z 300, so this ramp is 10 studs long (4.7 down, 25.2 degrees).
			ramp(Vector3.new(228, -2, 290), Vector3.new(228, -10, 300), 184, GLASS_STYLE),
			-- South end of the shelf ramp (X 120..136, -10 -> -5.299 at Z 290): hip, high corner first.
			quad({
				Vector3.new(136, -2, 290),
				Vector3.new(136, -10, 300),
				Vector3.new(120, -10, 300),
				Vector3.new(120, -10, 290),
			}, GLASS_STYLE),
		},
		Areas = {
			{ Id = "glass", MinX = 142, MaxX = 314, MinZ = 130, MaxZ = 284, Y = -2, Nodes = { Low = 18, High = 6 } },
		},
	},
}

return Zones
