--!strict
-- Zone rows (GDD 7.2) with walkable geometry pieces (GDD 8). Pure data.
--
-- Tilted floors (T59, ridge rule T76, DECISIONS 2026-11-14): every Slab descends by Config.World.PlateauTiltDeg
-- (or its own TiltDeg) so the waterline sweeps across it as the tide moves. Ridge rule: every Slab descends away
-- from the Z -60 ridge: the north row (mangrove_maze, sunset_reef) Seaward -Z, everything else +Z
-- (Config.World.SeawardByZone, checked by MapAudit.tilt). Slabs side by side (seam along X) share one plane.
-- Two slabs with different Seaward may only meet at their HIGH edges (a ridge), never at their low edges (a
-- valley). `Seaward` omitted means "+Z".
-- Reference rule: a slab keeps its nominal Top at TiltRef (a world coordinate along Seaward, default the
-- slab's mid). Slabs that sit side by side share Top, TiltRef and tilt. A north neighbour meets its south
-- neighbour on the same height (plane or ridge) or through ONE full-width ramp, never a step. Ramp ends and
-- Quad corners whose Y equals a slab's nominal Top are snapped onto that slab's tilted top at build time
-- (ZoneUtil.snapPoint), so ramps stay flush. Area.Y is the nominal floor height only: code that needs the
-- floor at a point uses ZoneUtil.floorY(zoneId, x, z).
--
-- Resulting heights at tan(1.5 deg): ridge 4.252 at Z -60; kelp/coral/shore plane 4.252 (Z -60) .. -0.25
-- (Z 112); mangrove/sunset plane 4.252 (Z -60, ridge) .. 0.953 (north edge, Z -186) (TiltRef -146);
-- flats/glass plane -0.95 (Z 124) .. -3.05 (Z 204) .. -5.30 (Z 290).
--
-- Biome materials at zone borders (T74, DECISIONS 2026-11-14): an island ramp or corner patch takes the floor
-- style of the zone it leads into (Kelp / Coral aprons, Mangrove / Sunset island-side aprons and hip
-- patches). sand_dry stays on the beach ramp and on the beach-side triangle (1-3-4, Material2) of the SE / SW
-- corner patches, so the material border follows their hip ridge. The concave seabed corner between Coral
-- Terraces and Shell Flats is coral stone (its two quads belong to coral_terraces). The pit behind the plots is
-- gone: a grass back ramp (hub ground style, 31.6 deg) climbs from the sea floor at Z -186 to the island at
-- Z -160 over X -80..80, and the T64/T68 walk-outs at X +-80..110 are kept and blended into it.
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
	Seaward: string?, -- direction the top descends; "+Z" (default) or "-Z" for the north row, see the ridge rule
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
	-- Quad only (T74): style of the skin triangle 1-3-4 when all three are set; the base and triangle 1-2-3
	-- use the main style.
	Material2: string?,
	Color2: Color3?,
	Variant2: string?,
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
	-- Numbers, plus optional Color3 overrides (Kelp: Color / Color2 = stalk tint palette; Kelp layout tables
	-- HedgeLength / ClumpSize { Min, Max } and ShapeWeights, see shared/KelpLayout).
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
-- Beach-side triangle of the SE / SW corner patches (T74), same as the beach ramp.
local BEACH_STYLE: Style = { Material = "Sand", Color = SAND_DRY, Variant = "sand_dry" }
-- Grass back ramp behind the plots (T74): same values as WorldService GRASS, the hub ground.
local HUB_STYLE: Style = { Material = "Grass", Color = hex("#7ED36F"), Variant = "island_grass" }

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

-- skin: optional style of triangle 1-3-4 (Material2 / Color2 / Variant2, T74).
local function quad(corners: { Vector3 }, style: Style, skin: Style?): Piece
	return {
		Kind = "Quad",
		Corners = corners,
		Material = style.Material,
		Color = style.Color,
		Variant = style.Variant,
		Material2 = if skin then skin.Material else nil,
		Color2 = if skin then skin.Color else nil,
		Variant2 = if skin then skin.Variant else nil,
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
			-- Seabed ramps (T69) along the west side X -120 (Z 142..220) down to the sea floor at X -150. The
			-- concave corner with the Coral Terraces south ramp (Z 112..142) is coral stone since T74: its two
			-- quads are the last pieces of coral_terraces.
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
			-- North of the grass back ramp behind the plots, between the two walk-out corners (156 x 26).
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
		Respawn = 6,
		-- Thicket (T82): dense clumps with glades between, the rest single stalks (shared/KelpLayout).
		Params = { Stalks = 140, Clumps = 20, ClumpSize = { Min = 4, Max = 8 }, Rocks = 12, Seed = 11 },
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
			-- East apron: one ramp along the whole island east side this zone touches (Z -60..50), in the kelp
			-- floor style it leads into (T74); its low corners snap onto the kelp floor (4.252 at Z -60, 1.372 at
			-- Z 50).
			ramp(Vector3.new(110, 6, -5), Vector3.new(120, 2, -5), 110, KELP_STYLE),
			-- South-east corner patch joining apron south end, kelp floor edge, shore slab edge and the beach
			-- ramp's east end (snapped 6 / 1.372 / 1.057 / 1.057). Corner order fixed: both triangles start
			-- at the island corner. A hip: triangle 1-2-3 continues the apron (kelp style), triangle 1-3-4 the
			-- beach ramp (dry sand, Material2), so the material border follows the ridge (T74).
			quad({
				Vector3.new(110, 6, 50),
				Vector3.new(120, 2, 50),
				Vector3.new(120, 2, 62),
				Vector3.new(110, 2, 62),
			}, KELP_STYLE, BEACH_STYLE),
			-- Seabed ramps (T69) along the east edge X 320 (Z -60..112, 4.252 -> -0.252) down to X 350, in two.
			ramp(Vector3.new(320, 2, -17), Vector3.new(350, -10, -17), 86, KELP_STYLE),
			ramp(Vector3.new(320, 2, 69), Vector3.new(350, -10, 69), 86, KELP_STYLE),
		},
		Areas = {
			{ Id = "grove", MinX = 128, MaxX = 312, MinZ = -52, MaxZ = 104, Y = 2, Nodes = { Low = 12, High = 18 } },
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
		Respawn = 4,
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
			-- West apron: one ramp along the whole island west side this zone touches (Z -60..50), in the coral
			-- stone it leads into (T74); its low corners snap onto the coral floor (4.252 at Z -60, 1.372 at Z 50).
			ramp(Vector3.new(-110, 6, -5), Vector3.new(-120, 2, -5), 110, CORAL_STYLE),
			-- South-west corner patch joining apron south end, coral floor edge, shore slab edge and the beach
			-- ramp's west end (snapped 6 / 1.372 / 1.057 / 1.057). Corner order fixed: both triangles start
			-- at the island corner. A hip: triangle 1-2-3 continues the apron (coral style), triangle 1-3-4 the
			-- beach ramp (dry sand, Material2), so the material border follows the ridge (T74).
			quad({
				Vector3.new(-110, 6, 50),
				Vector3.new(-120, 2, 50),
				Vector3.new(-120, 2, 62),
				Vector3.new(-110, 2, 62),
			}, CORAL_STYLE, BEACH_STYLE),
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
			-- concave corner pair below.
			ramp(Vector3.new(-235, 2, 112), Vector3.new(-235, -10, 142), 170, CORAL_STYLE),
			-- Concave seabed corner with the Shell Flats west seabed ramp (moved from shell_flats in T74, corners
			-- unchanged, coral stone: the coral / wet-sand border runs along X -120 and Z 142). Two quads, split
			-- at Z 124 where the shore ramp meets the flats slab. -4.1512 = the coral south ramp's east side at
			-- Z 124 (-0.252 -> -10 over 30). Corner order fixed (rectangles: c2 - c1 == c3 - c4).
			quad({
				Vector3.new(-120, 2, 112),
				Vector3.new(-150, 2, 112),
				Vector3.new(-150, -4.1512, 124),
				Vector3.new(-120, -2, 124),
			}, CORAL_STYLE),
			quad({
				Vector3.new(-120, -2, 124),
				Vector3.new(-150, -4.1512, 124),
				Vector3.new(-150, -10, 142),
				Vector3.new(-120, -2, 142),
			}, CORAL_STYLE),
		},
		Areas = {
			{ Id = "terraces", MinX = -312, MaxX = -128, MinZ = -52, MaxZ = 104, Y = 2, Nodes = { Low = 20, High = 20 } },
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
		Respawn = 6,
		-- Maze (T82): tall winding hedges (maze walls) plus a few clumps; Color / Color2 are the tint palette.
		Params = {
			Stalks = 170,
			Hedges = 9,
			HedgeLength = { Min = 9, Max = 15 },
			Clumps = 6,
			ClumpSize = { Min = 3, Max = 6 },
			ShapeWeights = { Tall = 0.5, Standard = 0.3, Bushy = 0.15, Sprig = 0.05 },
			Rocks = 16,
			Seed = 23,
			Color = hex("#5E8C4A"),
			Color2 = hex("#3D6B3A"),
		},
		Pieces = {
			-- Mangrove floor slab (T76): descends NORTH (-Z) from the Z -60 ridge it shares with Kelp Shallows,
			-- 4.252 at Z -60 down to 0.953 at Z -186 (TiltRef -146), so water leaves it towards the north seabed.
			{
				Kind = "Slab",
				MinX = 120,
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
			-- Tab north of the island's north-east corner (same plane as the floor slab: 1.319 .. 0.953).
			{
				Kind = "Slab",
				MinX = 110,
				MaxX = 120,
				MinZ = -186,
				MaxZ = -172,
				Top = 2,
				Bottom = -10,
				Seaward = "-Z",
				TiltRef = -146,
				Material = "Ground",
				Color = MANGROVE_FLOOR,
				Variant = "kelp_floor",
			},
			-- Apron along the island east side (Z -160..-60, T76: one piece instead of the T74 bank corner and
			-- north apron), in the zone's floor style. Snaps to 6 / 4.252 (Z -60) / 1.633 (Z -160) / 6: twisted,
			-- built in 11 strips (FacetMaxDeg).
			ramp(Vector3.new(110, 6, -110), Vector3.new(120, 2, -110), 100, MANGROVE_STYLE),
			-- Hip patch around the island's north-east corner (snapped 6 / 1.319 / 1.319 / 1.633), in the zone's
			-- floor style (T74). Corner order fixed.
			quad({
				Vector3.new(110, 6, -160),
				Vector3.new(110, 2, -172),
				Vector3.new(120, 2, -172),
				Vector3.new(120, 2, -160),
			}, MANGROVE_STYLE),
			-- The T64/T68 walk-outs up the platform edge at X 110 (tab Z -186..-172, hip patch Z -172..-160), kept
			-- and blended into the grass back ramp (T74): same footprint X 80..110, style, order and outer edges;
			-- only the inner edge at X 80 now follows the back ramp's line (-10 at Z -186, -1.3846 at Z -172,
			-- 6 at Z -160) instead of the old pit floor, so there is no wall between them. Rectangular Quads
			-- (corner order fixed: c2 - c1 == c3 - c4); triangle 1-2-3 of row 1 climbs to the tab (-10 -> 0.953
			-- over 30, 20.1 deg since T76), 1-3-4 of both rows follow the back-ramp edge, 1-2-3 of row 2 meets the
			-- hip patch. Row 1 (Z -186..-172) up to the tab edge (snapped 0.953 / 1.319, T76)...
			quad({
				Vector3.new(80, -10, -186),
				Vector3.new(110, 2, -186),
				Vector3.new(110, 2, -172),
				Vector3.new(80, -1.3846, -172),
			}, MANGROVE_STYLE),
			-- ...and row 2 (Z -172..-160) up to the hip patch's edge (1.319 -> 6), flush with the island top.
			quad({
				Vector3.new(110, 2, -172),
				Vector3.new(110, 6, -160),
				Vector3.new(80, 6, -160),
				Vector3.new(80, -1.3846, -172),
			}, MANGROVE_STYLE),
			-- Seabed ramps (T69) along the east edge X 320 down to X 350, the floor slab in three rows so the
			-- twisted strips stay short (T76: 0.953 -> 2.445 at Z -129 -> 3.938 at Z -72 -> 4.252 at Z -60).
			ramp(Vector3.new(320, 2, -157.5), Vector3.new(350, -10, -157.5), 57, MANGROVE_STYLE),
			ramp(Vector3.new(320, 2, -100.5), Vector3.new(350, -10, -100.5), 57, MANGROVE_STYLE),
			ramp(Vector3.new(320, 2, -66), Vector3.new(350, -10, -66), 12, MANGROVE_STYLE),
			-- North-east corner hip (X 320..350, Z -216..-186), high corner first (snapped 0.953).
			quad({
				Vector3.new(320, 2, -186),
				Vector3.new(350, -10, -186),
				Vector3.new(350, -10, -216),
				Vector3.new(320, -10, -216),
			}, MANGROVE_STYLE),
			-- Along the north edge Z -186 (0.953, level; 20.1 deg since T76) of the floor slab and tab, X 110..320,
			-- down to Z -216 (the sea floor was extended north for it, Config.World.SeaFloor).
			ramp(Vector3.new(215, 2, -186), Vector3.new(215, -10, -216), 210, MANGROVE_STYLE),
			-- Hip in front of the walk-out ramp's north side (X 80..110, high corner snapped 0.953), so the north
			-- ramp runs to the corner.
			quad({
				Vector3.new(110, 2, -186),
				Vector3.new(110, -10, -216),
				Vector3.new(80, -10, -216),
				Vector3.new(80, -10, -186),
			}, MANGROVE_STYLE),
			-- Grass back ramp behind the plots (T74, east half X 0..80): from the sea floor at Z -186 up to the
			-- island top at Z -160 (16 over 26, 31.6 deg), replacing the old pit. Both ends level: one WedgePart.
			ramp(Vector3.new(40, -10, -186), Vector3.new(40, 6, -160), 80, HUB_STYLE),
		},
		Areas = {
			{ Id = "maze", MinX = 128, MaxX = 312, MinZ = -178, MaxZ = -68, Y = 2, Nodes = { Low = 12, High = 18 } },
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
			-- Same plane as Mangrove Maze (T76): descends NORTH (-Z) from the Z -60 ridge shared with Coral
			-- Terraces, 4.252 at Z -60 down to 0.953 at Z -186 (TiltRef -146).
			{
				Kind = "Slab",
				MinX = -320,
				MaxX = -120,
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
			-- Tab north of the island's north-west corner (same plane as the floor slab: 1.319 .. 0.953).
			{
				Kind = "Slab",
				MinX = -120,
				MaxX = -110,
				MinZ = -186,
				MaxZ = -172,
				Top = 2,
				Bottom = -10,
				Seaward = "-Z",
				TiltRef = -146,
				Material = "Limestone",
				Color = SUNSET_STONE,
				Variant = "coral_stone",
			},
			-- Apron along the island west side (Z -160..-60, T76: one piece instead of the T74 bank corner and
			-- north apron), in the zone's stone. Snaps to 6 / 4.252 / 1.633 / 6: twisted, 11 strips.
			ramp(Vector3.new(-110, 6, -110), Vector3.new(-120, 2, -110), 100, SUNSET_STYLE),
			-- Hip patch around the island's north-west corner (snapped 6 / 1.319 / 1.319 / 1.633), in the zone's
			-- stone (T74). Corner order fixed.
			quad({
				Vector3.new(-110, 6, -160),
				Vector3.new(-110, 2, -172),
				Vector3.new(-120, 2, -172),
				Vector3.new(-120, 2, -160),
			}, SUNSET_STYLE),
			-- The T64/T68 walk-outs up the platform edge at X -110, kept and blended into the grass back ramp
			-- (T74); mirror of the Mangrove Maze pair (every X negated): same footprint X -110..-80, style, order
			-- and outer edges, only the inner edge at X -80 follows the back ramp's line. Row 1 (Z -186..-172)
			-- up to the tab edge (snapped 0.953 / 1.319, T76)...
			quad({
				Vector3.new(-80, -10, -186),
				Vector3.new(-110, 2, -186),
				Vector3.new(-110, 2, -172),
				Vector3.new(-80, -1.3846, -172),
			}, SUNSET_STYLE),
			-- ...and row 2 (Z -172..-160) up to the hip patch's edge (1.319 -> 6), flush with the island top.
			quad({
				Vector3.new(-110, 2, -172),
				Vector3.new(-110, 6, -160),
				Vector3.new(-80, 6, -160),
				Vector3.new(-80, -1.3846, -172),
			}, SUNSET_STYLE),
			-- Seabed ramps (T69), mirror of Mangrove Maze: west edge X -320 down to X -350 (floor slab in three
			-- rows, 0.953 .. 4.252 since T76), north-west corner hip, north edge Z -186 (0.953) down to Z -216,
			-- hip at the walk-out corner.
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
			-- Grass back ramp behind the plots (T74, west half X -80..0), mirror of the Mangrove Maze one.
			ramp(Vector3.new(-40, -10, -186), Vector3.new(-40, 6, -160), 80, HUB_STYLE),
		},
		Areas = {
			{ Id = "reef", MinX = -312, MaxX = -128, MinZ = -178, MaxZ = -68, Y = 2, Nodes = { Low = 20, High = 20 } },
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
