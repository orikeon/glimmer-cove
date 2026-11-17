--!strict
-- Data-driven zone builder (GDD 7.2, 8): build creates a zone row's Slab/Ramp/Quad pieces;
-- decorate runs the decorator registered for its Archetype in its own thread.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local KelpLayout = require(Shared:WaitForChild("KelpLayout"))
local Signal = require(Shared:WaitForChild("Signal"))
local ZoneUtil = require(Shared:WaitForChild("ZoneUtil"))
local Geometry = require(script.Parent:WaitForChild("Geometry"))
local Props = require(script.Parent:WaitForChild("Props"))

type ZoneRow = ZoneUtil.ZoneRow
export type Decorator = (zone: ZoneRow, folder: Folder) -> ()

local ZoneBuilder = {}

local decorators: { [string]: Decorator } = {}

function ZoneBuilder.register(archetype: string, fn: Decorator)
	decorators[archetype] = fn
end

-- Build completion (T71) ----------------------------------------------------------------------
-- Nodes must only be placed once every surface a player can stand on exists: the pieces (built in
-- WorldService.init) AND the decorators' collidable rocks / mesas, which run in their own threads and may
-- yield for seconds on mesh loads. "Built" = every Config.Zones row went through build and its decorator
-- (if any) returned. Then Workspace.World gets Config.World.BuiltAttribute = true and `built` fires once.

local builtZones: { [string]: boolean } = {}
local decoratedZones: { [string]: boolean } = {}
local isBuilt = false
local builtSignal = Signal.new()

local function checkBuilt()
	if isBuilt then
		return
	end
	for _, zone in Config.Zones do
		if not builtZones[zone.Id] or not decoratedZones[zone.Id] then
			return
		end
	end
	isBuilt = true
	Geometry.root():SetAttribute(Config.World.BuiltAttribute, true)
	builtSignal:Fire()
end

-- True once every zone's pieces and decorators exist.
function ZoneBuilder.isBuilt(): boolean
	return isBuilt
end

-- Runs fn (in its own thread) once the world is built; immediately when it already is.
function ZoneBuilder.onBuilt(fn: () -> ())
	if isBuilt then
		task.spawn(fn)
		return
	end
	builtSignal:Once(fn)
end

-- Yields until the world is built or `timeout` seconds pass. Returns whether it is built.
function ZoneBuilder.waitBuilt(timeout: number): boolean
	if isBuilt then
		return true
	end
	local thread = coroutine.running()
	local finished = false
	local connection = builtSignal:Once(function()
		if not finished then
			finished = true
			task.spawn(thread, true)
		end
	end)
	task.delay(timeout, function()
		if not finished then
			finished = true
			connection:Disconnect()
			task.spawn(thread, false)
		end
	end)
	return coroutine.yield() == true
end

local SLAB = "Slab"
local RAMP = "Ramp"
local QUAD = "Quad"

local function tag(part: BasePart?)
	if part then
		CollectionService:AddTag(part, Config.World.PieceTag)
	end
end

local function tagAll(parts: { BasePart })
	for _, part in parts do
		tag(part)
	end
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

-- Largest skin thickness whose lowest point stays above the sea floor's underside (T68): a skin hanging
-- under a corner at minY never shows below the map.
local function skinLimit(minY: number): number
	local W = Config.World
	return math.max(minY - (W.SeaFloor.Top - W.SeaFloor.Thickness) - W.FillInset, W.FillInset)
end

type Strip = { Sa: number, Sb: number, From: number, To: number }

-- Surface height at (t, s) of the piece's rectangle frame: read from its facets through ZoneUtil.pieceTop,
-- so the builder has no surface formula of its own (T74). Every (t, s) passed in lies on the footprint.
local function makeHeight(piece: any, c: { Vector3 }, run: Vector3, across: Vector3): (t: number, s: number) -> number
	local origin = flat(c[4])
	return function(t: number, s: number): number
		local p = origin + run * t + across * s
		return ZoneUtil.pieceTop(piece, p.X, p.Z) or math.min(c[1].Y, c[2].Y, c[3].Y, c[4].Y)
	end
end

-- n base strips across the piece (n a multiple of the k facet strips, so each base strip lies inside one facet
-- strip), each with a straight base line (height From at t = 0, To at t = 1) that stays at least FillInset
-- under the surface everywhere in the strip. Inside a facet strip [fa, fb] the surface is two planes split
-- by its diagonal A -> C (t = (fb - s) / (fb - fa)), and surface minus a line is linear on each, so checking
-- the base strip corners and the two diagonal crossings is exact. Also returns the largest height of the
-- surface above any base line (how thick the skin must be).
local function planStrips(height: (number, number) -> number, n: number, k: number): ({ Strip }, number)
	local inset = Config.World.FillInset
	local m = n // k
	local strips: { Strip } = {}
	local maxGap = 0
	for i = 1, n do
		local sa, sb = (i - 1) / n, i / n
		local f = (i - 1) // m + 1
		local fa, fb = (f - 1) / k, f / k
		local points = {
			{ 0, sa },
			{ 0, sb },
			{ 1, sa },
			{ 1, sb },
			{ (fb - sa) / (fb - fa), sa },
			{ (fb - sb) / (fb - fa), sb },
		}
		local ys = table.create(#points)
		for j, p in points do
			ys[j] = height(p[1], p[2])
		end
		local from = math.min(ys[1], ys[2])
		local to = math.min(ys[3], ys[4])
		local drop = 0
		for j, p in points do
			drop = math.max(drop, from + (to - from) * p[1] - ys[j])
		end
		from -= drop + inset
		to -= drop + inset
		for j, p in points do
			maxGap = math.max(maxGap, ys[j] - (from + (to - from) * p[1]))
		end
		table.insert(strips, { Sa = sa, Sb = sb, From = from, To = to })
	end
	return strips, maxGap
end

-- Twisted ramp or rectangular quad (T68, replaces the T62 thick triangles that hung below the sea floor
-- and past the footprint): per strip a WedgePart (vertical sides, horizontal bottom) on an upright column
-- down to the sea floor, all inside the footprint (outer sides FillInset in so no faces are coplanar), plus
-- a thin skin of one exact triangle per facet (ZoneUtil.pieceFacets, T74: twisted Ramps are cut into narrow
-- strips so neighbouring facets differ by at most FacetMaxDeg). style2 (a Quad's Material2 style) skins the
-- triangle (c1, c3, c4). Returns false when the footprint is not a rectangle.
local function buildTwisted(
	zoneId: string,
	piece: any,
	c: { Vector3 },
	style: Geometry.Style,
	style2: Geometry.Style?,
	folder: Instance
): boolean
	local W = Config.World
	local run, across = ZoneUtil.rectFrame(c)
	local facets = ZoneUtil.pieceFacets(piece)
	if not run or not across or not facets then
		return false
	end
	local k = ZoneUtil.pieceStrips(piece)
	local height = makeHeight(piece, c, run, across)
	local m = 1
	local strips, gap = planStrips(height, k * m, k)
	while gap > W.RampMaxGap and k * (m + 1) <= W.RampStripMax do
		m += 1
		strips, gap = planStrips(height, k * m, k)
	end
	local acrossLen = across.Magnitude
	local edge = W.FillInset / acrossLen
	local origin = flat(c[4])
	for i, strip in strips do
		local sa = if i == 1 then strip.Sa + edge else strip.Sa
		local sb = if i == #strips then strip.Sb - edge else strip.Sb
		local base = origin + across * ((sa + sb) / 2)
		local width = (sb - sa) * acrossLen
		local from = base + Vector3.new(0, strip.From, 0)
		local to = base + run + Vector3.new(0, strip.To, 0)
		if math.abs(strip.To - strip.From) > W.SeamEpsilon then
			tag(Geometry.wedgeRamp(from, to, width, style, folder))
		end
		tag(Geometry.column(from, to, width, math.min(strip.From, strip.To), style, folder))
	end
	local minY = math.min(c[1].Y, c[2].Y, c[3].Y, c[4].Y)
	local limit = skinLimit(minY)
	if gap > limit then
		warn(`[ZoneBuilder] {zoneId}: twisted piece skin capped at {limit} studs, base gap {gap}`)
	end
	local thickness = math.min(gap + W.RampSkin, limit)
	-- With one strip the facets are exactly {c1, c2, c3}, {c1, c3, c4}; style2 only ever applies to the second.
	local single = #facets == 2
	for index, tri in facets do
		local skinStyle = if style2 and single and index == 2 then style2 else style
		tagAll(Geometry.triangle(tri[1], tri[2], tri[3], thickness, skinStyle, folder))
	end
	return true
end

-- Hip corner (T69): a rectangular quad whose only corner above the sea floor top is c1 or c3 (on the c1-c3
-- diagonal ZoneUtil.pieceTop splits along), the other three lying on the sea floor top. Its two triangles then
-- meet in a ridge from that high corner P to the opposite corner, and the surface is
-- H * min(1 - u, 1 - v) (u along P -> c2, v along P -> c4, both 0..1). The straight strip bases of
-- buildTwisted cannot follow that ridge, so here every strip along v gets an upright column from the P edge
-- out to the ridge and a wedge from the ridge down to the far edge: both exactly FillInset under the surface
-- at the strip's far side, inside the footprint, nothing below the sea floor top. Skin as in buildTwisted.
-- Returns false when the quad is not such a hip.
local function buildHip(zoneId: string, c: { Vector3 }, style: Geometry.Style, folder: Instance): boolean
	local W = Config.World
	local eps, sea, inset = W.SeamEpsilon, W.SeaFloor.Top, W.FillInset
	local run, across = ZoneUtil.rectFrame(c)
	if not run or not across then
		return false
	end
	local high: number? = nil
	for i, corner in c do
		if corner.Y > sea + eps then
			if high ~= nil then
				return false
			end
			high = i
		elseif corner.Y < sea - eps then
			return false
		end
	end
	if high ~= 1 and high ~= 3 then
		return false
	end
	local p = c[high :: number]
	local uVec, vVec = flat(c[2] - p), flat(c[4] - p)
	local la, lb = uVec.Magnitude, vVec.Magnitude
	local uDir, vDir = uVec.Unit, vVec.Unit
	local h = p.Y - sea
	local n = math.clamp(math.ceil(h / W.HipMaxGap), 1, W.RampStripMax)
	local origin = flat(p)
	local edge = inset / lb
	local uEnd = la * (1 - inset / h)
	for i = 1, n do
		local vb = i / n
		local sa = if i == 1 then (i - 1) / n + edge else (i - 1) / n
		local sb = if i == n then vb - edge else vb
		local top = h * (1 - vb) - inset
		if top > inset then
			local base = origin + vDir * ((sa + sb) / 2 * lb)
			local width = (sb - sa) * lb
			local ridge = base + uDir * (la * vb)
			tag(Geometry.column(base, ridge, width, sea + top, style, folder))
			local from = ridge + Vector3.new(0, sea + top, 0)
			local to = base + uDir * uEnd + Vector3.new(0, sea, 0)
			tag(Geometry.wedgeRamp(from, to, width, style, folder))
		end
	end
	local gap = h / n + inset
	local limit = skinLimit(sea)
	if gap + W.RampSkin > limit then
		warn(`[ZoneBuilder] {zoneId}: hip skin capped at {limit} studs, base gap {gap}`)
	end
	tagAll(Geometry.quad(c[1], c[2], c[3], c[4], math.min(gap + W.RampSkin, limit), style, folder))
	return true
end

-- Twisted ramp or quad. Hip corners (T69) use buildHip, other rectangular footprints (all current data) buildTwisted. Any other outline keeps
-- the T62 build: two flush triangles thick enough to reach below the lowest corner (now capped by skinLimit
-- so they never show under the sea floor), plus a fill under them from the sea floor, kept FillInset inside
-- the footprint and under the lowest corner so no visible faces are coplanar.
-- NOTE (T74): style2 (a Quad's Material2 / Color2 / Variant2) is applied by buildTwisted only; buildHip and the
-- T62 fallback stay unchanged and skin in the main style (no hip or non-rectangular Quad in Data/Zones has one).
local function buildSolidQuad(
	zoneId: string,
	piece: any,
	corners: { Vector3 },
	style: Geometry.Style,
	style2: Geometry.Style?,
	folder: Instance
)
	if buildHip(zoneId, corners, style, folder) or buildTwisted(zoneId, piece, corners, style, style2, folder) then
		return
	end
	local W = Config.World
	local c1, c2, c3, c4 = corners[1], corners[2], corners[3], corners[4]
	local minY = math.min(c1.Y, c2.Y, c3.Y, c4.Y)
	local maxY = math.max(c1.Y, c2.Y, c3.Y, c4.Y)
	local thickness = math.min((maxY - minY) + W.RampThickness, skinLimit(minY))
	tagAll(Geometry.quad(c1, c2, c3, c4, thickness, style, folder))
	local minX, maxX, minZ, maxZ = ZoneUtil.pieceBounds(piece)
	if minX and maxX and minZ and maxZ then
		local inset = W.FillInset
		tag(Geometry.fill(minX + inset, maxX - inset, minZ + inset, maxZ - inset, minY - inset, style, folder))
	end
end

-- Corners come from ZoneUtil.pieceCorners (snapped onto slab tops there, T59/T60):
-- c1 = from+side, c2 = to+side, c3 = to-side, c4 = from-side.
local function buildRamp(zoneId: string, piece: any, corners: { Vector3 }, width: number, style: Geometry.Style, folder: Instance)
	local c1, c2, c3, c4 = corners[1], corners[2], corners[3], corners[4]
	local eps = Config.World.SeamEpsilon
	if math.abs(c1.Y - c4.Y) <= eps and math.abs(c2.Y - c3.Y) <= eps then
		-- Both ends level across the width: a solid wedge standing on a fill down to the sea floor (T62).
		local from, to = (c1 + c4) / 2, (c2 + c3) / 2
		tag(Geometry.wedgeRamp(from, to, width, style, folder))
		local minX, maxX, minZ, maxZ = ZoneUtil.pieceBounds(piece)
		if minX and maxX and minZ and maxZ then
			tag(Geometry.fill(minX, maxX, minZ, maxZ, math.min(from.Y, to.Y), style, folder))
		end
	else
		-- An end lies on a slab edge that slopes across the ramp (island -> Kelp / Coral, walk-outs): T68 build.
		buildSolidQuad(zoneId, piece, corners, style, nil, folder)
	end
end

local function buildPiece(zone: ZoneRow, index: number, piece: any, folder: Instance)
	local style = Geometry.style(piece.Material, piece.Color, piece.Variant)
	if piece.Kind == SLAB then
		local minX, maxX, minZ, maxZ = piece.MinX, piece.MaxX, piece.MinZ, piece.MaxZ
		local top, bottom = piece.Top, piece.Bottom
		if minX and maxX and minZ and maxZ and top and bottom then
			-- Tilted towards the sea (T59); slabTop only reads the coordinate along the slab's axis.
			local axis = ZoneUtil.slabAxis(piece)
			local loX, hiX = math.min(minX, maxX), math.max(minX, maxX)
			local loZ, hiZ = math.min(minZ, maxZ), math.max(minZ, maxZ)
			local topAtMin = ZoneUtil.slabTop(piece, loX, loZ)
			local topAtMax = ZoneUtil.slabTop(piece, hiX, hiZ)
			tag(Geometry.tiltedSlab(minX, maxX, minZ, maxZ, axis, topAtMin, topAtMax, bottom, style, folder))
			return
		end
	elseif piece.Kind == RAMP then
		-- NOTE: a ramp whose horizontal run is within SeamEpsilon has no outline (pieceCorners returns nil):
		-- it would be a vertical wall with no walkable top, so it is skipped as invalid and the built world
		-- never has a surface that ZoneUtil.groundY / floorY do not know about. No current row is affected.
		local corners = ZoneUtil.pieceCorners(piece)
		local width = piece.Width
		if corners and width then
			buildRamp(zone.Id, piece, corners, width, style, folder)
			return
		end
	elseif piece.Kind == QUAD then
		local c = ZoneUtil.pieceCorners(piece)
		if c then
			-- Optional second style (T74) for the skin triangle (c1, c3, c4), only when all three fields are set.
			local material2, color2, variant2 = piece.Material2, piece.Color2, piece.Variant2
			local style2 = if material2 and color2 and variant2 then Geometry.style(material2, color2, variant2) else nil
			buildSolidQuad(zone.Id, piece, c, style, style2, folder)
			return
		end
	end
	warn(`[ZoneBuilder] {zone.Id}: piece {index} ({tostring(piece.Kind)}) is invalid, skipped`)
end

-- Persistent ground silhouette (T126): the child Model Config.Perf.GroundModelName of `parent` (created on first
-- use) with ModelStreamingMode Persistent, so big walkable geometry never streams out on any client. Callers
-- find pieces by tag or as descendants of Workspace.World, so the extra level changes no lookup.
function ZoneBuilder.groundModel(parent: Instance): Model
	local name = Config.Perf.GroundModelName
	local found = parent:FindFirstChild(name)
	if found and found:IsA("Model") then
		return found
	end
	local model = Instance.new("Model")
	model.Name = name
	model.ModelStreamingMode = Enum.ModelStreamingMode.Persistent
	model.Parent = parent
	return model
end

-- Builds only the walkable primitive pieces (never yields; safe from init). The pieces go into the zone
-- folder's persistent Ground model; decorators get the zone folder itself, so their props stream normally.
function ZoneBuilder.build(zone: ZoneRow): Folder
	local folder = Geometry.folder("Zone_" .. zone.Id)
	local ground = ZoneBuilder.groundModel(folder)
	for index, piece in zone.Pieces do
		buildPiece(zone, index, piece, ground)
	end
	builtZones[zone.Id] = true
	return folder
end

-- Runs the decorator registered for zone.Archetype in its own thread (decorators may yield on meshes).
-- Call from start, not init. The zone counts as decorated when the decorator returns (or fails: a failed
-- decorator builds nothing more, so waiting longer would not change the surface).
function ZoneBuilder.decorate(zone: ZoneRow, folder: Folder)
	local decorator = decorators[zone.Archetype]
	if not decorator then
		decoratedZones[zone.Id] = true
		checkBuilt()
		return
	end
	task.spawn(function()
		local ok, err = pcall(decorator, zone, folder)
		if not ok then
			warn(`[ZoneBuilder] {zone.Id}: decorator {zone.Archetype} failed: {err}`)
		end
		decoratedZones[zone.Id] = true
		checkBuilt()
	end)
end

type RockStyle = { Material: Enum.Material?, Color: Color3?, Transparency: number? }

-- Optional rock overrides from Params (T65): RockColor (Color3), RockMaterial (Enum.Material name; an
-- unknown name is ignored), RockTransparency (number). Returns nil when the zone sets none of them.
local function rockStyle(params: { [string]: any }): RockStyle?
	local color: Color3? = if typeof(params.RockColor) == "Color3" then params.RockColor else nil
	local transparency: number? = if type(params.RockTransparency) == "number" then params.RockTransparency else nil
	local material: Enum.Material? = nil
	local name = params.RockMaterial
	if type(name) == "string" then
		local ok, value = pcall(function()
			return (Enum.Material :: any)[name]
		end)
		if ok and typeof(value) == "EnumItem" and value.EnumType == Enum.Material then
			material = value
		end
	end
	if not (color or transparency or material) then
		return nil
	end
	return { Material = material, Color = color, Transparency = transparency }
end

local function restyleRock(model: Model, style: RockStyle)
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			if style.Material then
				d.Material = style.Material
				d.MaterialVariant = ""
			end
			if style.Color then
				d.Color = style.Color
			end
			if d:IsA("MeshPart") then
				-- The baked texture would hide the restyled colour / material.
				d.TextureID = ""
			end
			if style.Transparency then
				d.Transparency = style.Transparency
			end
		end
	end
end

-- Flats: seeded scattered rocks resting on the area floors (points outside every area are skipped).
-- Restyling happens after Props.rock, so the rng call sequence (and every rock position) is unchanged.
ZoneBuilder.register("Flats", function(zone: ZoneRow, folder: Folder)
	local rng = Random.new(zone.Params.Seed or 0)
	local count = zone.Params.Rocks or 0
	local rect = zone.Rect
	local scaleRange = Config.World.FlatsRockScale
	local style = rockStyle(zone.Params :: { [string]: any })
	for _ = 1, count do
		local x = rng:NextNumber(rect.MinX, rect.MaxX)
		local z = rng:NextNumber(rect.MinZ, rect.MaxZ)
		local scale = rng:NextNumber(scaleRange.Min, scaleRange.Max)
		local area = ZoneUtil.areaAt(zone, Vector3.new(x, 0, z))
		if area then
			local rock = Props.rock(Vector3.new(x, ZoneUtil.floorY(zone.Id, x, z), z), scale, folder)
			if style then
				restyleRock(rock, style)
			end
		end
	end
end)

-- Kelp (T82): the thicket / maze stalks of KelpLayout.forZone (the same stalks SpawnService hides Glims beside),
-- each on the floor at ZoneUtil.floorY; then seeded rocks at random points inside the first area's bounds, from
-- their own Random.new(Seed + Kelp.RockSeedOffset). Params.Color / Params.Color2 are the stalk tint palette (in
-- KelpLayout) and the block fallback colours.
ZoneBuilder.register("Kelp", function(zone: ZoneRow, folder: Folder)
	local area = zone.Areas[1]
	if not area then
		return
	end
	local params = zone.Params :: { [string]: any }
	local seed = if type(params.Seed) == "number" then params.Seed else 0
	local rocks = if type(params.Rocks) == "number" then params.Rocks else 0
	local color: Color3? = if typeof(params.Color) == "Color3" then params.Color else nil
	local color2: Color3? = if typeof(params.Color2) == "Color3" then params.Color2 else nil
	local W = Config.World

	for _, stalk in KelpLayout.forZone(zone) do
		Props.kelp(stalk, ZoneUtil.floorY(zone.Id, stalk.X, stalk.Z), folder, color, color2)
	end

	local rng = Random.new(seed + W.Kelp.RockSeedOffset)
	local function point(): Vector3
		local x = rng:NextNumber(area.MinX, area.MaxX)
		local z = rng:NextNumber(area.MinZ, area.MaxZ)
		return Vector3.new(x, ZoneUtil.floorY(zone.Id, x, z), z)
	end

	for _ = 1, rocks do
		local position = point()
		local scale = rng:NextNumber(W.KelpRockScale.Min, W.KelpRockScale.Max)
		Props.rock(position, scale, folder)
	end
end)

-- Terraces: a grid of collidable mesas centred in zone.Rect, standing on the first area's floor.
-- height = level * Step, level = ((ix + iz) % Levels) + 1 (GDD 8): diagonal staircases rising one
-- Step per neighbour. The wrap from Levels back to 1 is an intended cliff; every mesa above
-- level 1 still has a neighbour one Step lower, so all are reachable by normal jumps.
-- Coral clusters sit on mesa tops where (ix + TerracesCoralRowStride * iz) % TerracesCoralEvery == 0.
ZoneBuilder.register("Terraces", function(zone: ZoneRow, folder: Folder)
	local area = zone.Areas[1]
	local slab: any = nil
	for _, piece in zone.Pieces do
		if piece.Kind == "Slab" then
			slab = piece
			break
		end
	end
	if not area or not slab then
		return
	end
	local params = zone.Params
	local cell, mesa, step, levels = params.Cell, params.Mesa, params.Step, params.Levels
	if not (cell and mesa and step and levels) or cell <= 0 or levels <= 0 then
		warn(`[ZoneBuilder] {zone.Id}: Terraces params incomplete, skipped`)
		return
	end
	local W = Config.World
	local rect = zone.Rect
	local cols = math.floor((rect.MaxX - rect.MinX) / cell)
	-- NOTE: GDD 8 describes a 5 x 4 grid, but the task formula on the coral_terraces Rect
	-- (200 x 172, Cell 34) yields 5 x 5; the formula is followed so the grid stays data-driven.
	local rows = math.floor((rect.MaxZ - rect.MinZ) / cell)
	local startX = (rect.MinX + rect.MaxX) / 2 - cols * cell / 2 + cell / 2
	local startZ = (rect.MinZ + rect.MaxZ) / 2 - rows * cell / 2 + cell / 2
	local style = Geometry.style(slab.Material, slab.Color, slab.Variant)
	local half = mesa / 2

	local function floorAt(x: number, z: number): number
		return ZoneUtil.floorY(zone.Id, x, z)
	end

	for ix = 0, cols - 1 do
		for iz = 0, rows - 1 do
			local level = ((ix + iz) % levels) + 1
			local h = level * step
			local x = startX + ix * cell
			local z = startZ + iz * cell
			-- Tilted floor (T59): the flat mesa top is h above the floor at its centre, and the block reaches
			-- down to the lowest floor corner so no gap shows under its downhill side.
			-- NOTE: neighbouring mesa tops now differ by Step plus up to Cell * tan(PlateauTiltDeg) (about
			-- 0.9 studs at 1.5 deg), still well inside a normal jump.
			local top = floorAt(x, z) + h
			local low = math.min(
				floorAt(x - half, z - half),
				floorAt(x + half, z - half),
				floorAt(x - half, z + half),
				floorAt(x + half, z + half)
			)
			local height = math.max(top - low, h)
			local block =
				Geometry.block(Vector3.new(mesa, height, mesa), CFrame.new(x, top - height / 2, z), style, folder, true)
			if (ix + W.TerracesCoralRowStride * iz) % W.TerracesCoralEvery == 0 then
				Props.coral(Vector3.new(x, top, z), W.TerracesCoralScale, folder)
			else
				-- T86: a mesa without coral is a node surface (SpawnService onDecor ignores the tag); mesas with a
				-- coral cluster stay plain decor so no node spawns inside the cluster.
				CollectionService:AddTag(block, W.SpawnSurfaceTag)
			end
		end
	end
end)

return ZoneBuilder
