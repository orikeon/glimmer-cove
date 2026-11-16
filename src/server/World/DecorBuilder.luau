--!strict
-- Server-only cove decor builder (GDD 5.7). Every archetype is a handful of primitive Parts (at most
-- DecorShapes.MaxParts) recoloured from the row: Color is the main colour, Color2 the accent.
-- The model stands on `cframe` (ground point) and faces its look direction (-Z). All parts are anchored
-- and tuned by Perf.decor (through Geometry); only the parts marked collide below are solid.
-- T114: Grand rows build their archetype scaled up (capped at MaxFootprint) with a Neon ground ring and a light on
-- Lantern / Fountain. Wonder rows (Lighthouse, Carousel, Gazebo) have their own builders, at most WonderMaxParts
-- parts within WonderFootprint; the lighthouse uses the `lighthouse` mesh when its ids exist (primitive tower
-- otherwise). Motion is client-only: the carousel top is a Model tagged Motion.SpinTag and the lighthouse lamp a
-- part tagged Motion.BlinkTag (client/Controllers/CoveVisuals); nothing here animates.
-- T116: buildStatue makes a Glim statue's primitive pedestal; the client builds the statue Glim on its Top part.
-- T118: build takes optional Main / Accent colour overrides (decor dyes); statues are never dyed.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local DecorPrice = require(Shared:WaitForChild("DecorPrice"))
local MeshFactory = require(Shared:WaitForChild("MeshFactory"))
local Perf = require(Shared:WaitForChild("Perf"))
local Geometry = require(script.Parent:WaitForChild("Geometry"))

type Style = Geometry.Style
type Builder = (model: Model, base: CFrame, main: Color3, accent: Color3) -> ()

local S = Config.DecorShapes
local RULES = Config.DecorRules
local MOTION = S.Motion
local UPRIGHT = CFrame.Angles(0, 0, math.pi / 2) -- Roblox cylinders run along X; this stands them up
local SOLID = true
local GHOST = false
local GLOW_NAME = "Glow" -- the glowing part a Grand light attaches to
local TOWER_NAME = "Tower"
local LAMP_NAME = "Lamp"
local SPIN_NAME = "Spin"

local function plain(color: Color3): Style
	return Geometry.style(S.Material, color)
end

local function glow(color: Color3): Style
	return Geometry.style(S.GlowMaterial, color)
end

-- Vertical cylinder whose centre sits at local (x, y, z) of `base`.
local function cylinder(model: Model, base: CFrame, x: number, y: number, z: number, height: number, diameter: number, style: Style, collide: boolean): Part
	local part = Geometry.cylinder(Vector3.zero, height, diameter, style, model, collide)
	part.CFrame = base * CFrame.new(x, y, z) * UPRIGHT
	return part
end

local function block(model: Model, base: CFrame, offset: CFrame, size: Vector3, style: Style, collide: boolean): Part
	return Geometry.block(size, base * offset, style, model, collide)
end

local function ball(model: Model, base: CFrame, offset: CFrame, size: Vector3, style: Style, collide: boolean): Part
	local cf = base * offset
	return Geometry.ball(cf.Position, size, style, model, collide, cf.Rotation)
end

local function uniform(d: number): Vector3
	return Vector3.new(d, d, d)
end

local BUILDERS: { [string]: Builder } = {}
local ORDER = { "Lantern", "Flag", "Palm", "Bench", "Buoy", "Sandcastle", "Arch", "Fountain" }

-- 2 parts: post + glowing bulb with a light.
BUILDERS.Lantern = function(model, base, main, accent)
	local c = S.Lantern
	cylinder(model, base, 0, c.PostHeight / 2, 0, c.PostHeight, c.PostDiameter, plain(main), GHOST)
	local bulb = ball(model, base, CFrame.new(0, c.PostHeight + c.Bulb / 2, 0), uniform(c.Bulb), glow(accent), GHOST)
	bulb.Name = GLOW_NAME
	local light = Instance.new("PointLight")
	light.Range = c.LightRange
	light.Brightness = c.LightBrightness
	light.Color = accent
	light.Parent = bulb
end

-- 3 parts: pole, cloth hanging off the top to the side, tip ball.
BUILDERS.Flag = function(model, base, main, accent)
	local c = S.Flag
	-- NOTE: the spec lists a fixed wood pole (#B9814F), but decor is coloured only from the row, so the pole
	-- takes the row's main Color.
	cylinder(model, base, 0, c.PoleHeight / 2, 0, c.PoleHeight, c.PoleDiameter, plain(main), GHOST)
	local clothX = c.PoleDiameter / 2 + c.Cloth.X / 2
	local clothY = c.PoleHeight - c.Cloth.Y / 2
	block(model, base, CFrame.new(clothX, clothY, 0), c.Cloth, plain(accent), GHOST)
	ball(model, base, CFrame.new(0, c.PoleHeight + c.Tip / 2, 0), uniform(c.Tip), plain(main), GHOST)
end

-- 5 parts: trunk + leaves fanned around the top, tilted down.
BUILDERS.Palm = function(model, base, main, accent)
	local c = S.Palm
	cylinder(model, base, 0, c.TrunkHeight / 2, 0, c.TrunkHeight, c.TrunkDiameter, plain(main), GHOST)
	-- NOTE: a 4.5-stud leaf centred further out than LeafOffset would push the crown past the 6 x 6 footprint,
	-- so the leaves overlap at the trunk top and reach about 3 studs out.
	local top = CFrame.new(0, c.TrunkHeight, 0)
	local tilt = CFrame.Angles(0, 0, -math.rad(c.LeafTilt))
	for i = 0, c.LeafCount - 1 do
		local yaw = CFrame.Angles(0, math.rad(c.LeafStep * i), 0)
		local offset = top * yaw * CFrame.new(c.LeafOffset, 0, 0) * tilt
		ball(model, base, offset, c.Leaf, plain(accent), GHOST)
	end
end

-- 4 parts: solid seat on two legs, backrest behind (+Z) so a sitter faces forward.
BUILDERS.Bench = function(model, base, main, accent)
	local c = S.Bench
	block(model, base, CFrame.new(0, c.SeatHeight + c.Seat.Y / 2, 0), c.Seat, plain(main), SOLID)
	local legX = c.Seat.X / 2 - c.Leg.X
	for _, side in { -1, 1 } do
		block(model, base, CFrame.new(side * legX, c.Leg.Y / 2, 0), c.Leg, plain(accent), GHOST)
	end
	local backY = c.SeatHeight + c.Seat.Y + c.Backrest.Y / 2
	local backZ = c.Seat.Z / 2 - c.Backrest.Z / 2
	block(model, base, CFrame.new(0, backY, backZ), c.Backrest, plain(main), GHOST)
end

-- 3 parts: ball on the ground, band round its middle, short top post.
BUILDERS.Buoy = function(model, base, main, accent)
	local c = S.Buoy
	local mid = c.Ball / 2
	ball(model, base, CFrame.new(0, mid, 0), uniform(c.Ball), plain(main), GHOST)
	cylinder(model, base, 0, mid, 0, c.BandHeight, c.BandDiameter, plain(accent), GHOST)
	cylinder(model, base, 0, c.Ball + c.TopHeight / 2, 0, c.TopHeight, c.TopDiameter, plain(accent), GHOST)
end

-- 7 parts: solid base, four corner towers, centre keep, flag on the keep.
BUILDERS.Sandcastle = function(model, base, main, accent)
	local c = S.Sandcastle
	block(model, base, CFrame.new(0, c.Base.Y / 2, 0), c.Base, plain(main), SOLID)
	local cornerX = c.Base.X / 2 - c.TowerDiameter / 2
	local cornerZ = c.Base.Z / 2 - c.TowerDiameter / 2
	local towerY = c.Base.Y + c.TowerHeight / 2
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			cylinder(model, base, sx * cornerX, towerY, sz * cornerZ, c.TowerHeight, c.TowerDiameter, plain(main), GHOST)
		end
	end
	cylinder(model, base, 0, c.Base.Y + c.KeepHeight / 2, 0, c.KeepHeight, c.KeepDiameter, plain(main), GHOST)
	block(model, base, CFrame.new(0, c.Base.Y + c.KeepHeight + c.Flag.Y / 2, 0), c.Flag, plain(accent), GHOST)
end

-- 4 parts: two solid pillars, beam across the top, ball on the beam centre.
BUILDERS.Arch = function(model, base, main, accent)
	local c = S.Arch
	for _, side in { -1, 1 } do
		cylinder(model, base, side * c.PillarGap / 2, c.PillarHeight / 2, 0, c.PillarHeight, c.PillarDiameter, plain(main), SOLID)
	end
	block(model, base, CFrame.new(0, c.PillarHeight + c.Beam.Y / 2, 0), c.Beam, plain(accent), GHOST)
	ball(model, base, CFrame.new(0, c.PillarHeight + c.Beam.Y + c.Ball / 2, 0), uniform(c.Ball), plain(accent), GHOST)
end

-- 4 parts: solid basin, water disc on it, pillar, glowing ball on top.
BUILDERS.Fountain = function(model, base, main, accent)
	local c = S.Fountain
	cylinder(model, base, 0, c.BasinHeight / 2, 0, c.BasinHeight, c.BasinDiameter, plain(main), SOLID)
	local water = cylinder(model, base, 0, c.BasinHeight + c.WaterHeight / 2, 0, c.WaterHeight, c.WaterDiameter, plain(accent), GHOST)
	water.Transparency = c.WaterTransparency
	cylinder(model, base, 0, c.BasinHeight + c.PillarHeight / 2, 0, c.PillarHeight, c.PillarDiameter, plain(main), GHOST)
	local ballY = c.BasinHeight + c.PillarHeight + c.Ball / 2
	ball(model, base, CFrame.new(0, ballY, 0), uniform(c.Ball), glow(accent), GHOST).Name = GLOW_NAME
end

-- Wonders (T114) ------------------------------------------------------------------------------------

local WONDERS: { [string]: Builder } = {}

local function addLight(part: BasePart, range: number, brightness: number, color: Color3)
	local light = part:FindFirstChildOfClass("PointLight") or Instance.new("PointLight")
	light.Range = range
	light.Brightness = brightness
	light.Color = color
	light.Parent = part
end

-- Swaps the primitive tower for the lighthouse mesh once it loads (MeshFactory may yield), then sets the lamp on
-- the mesh top. Deferred so the model is parented first; a model rebuilt meanwhile (Parent nil) is left alone.
local function upgradeLighthouse(model: Model, base: CFrame)
	local c = S.Lighthouse
	local mesh, size = MeshFactory.build(c.Mesh, c.MeshSize, { Anchored = true, CanCollide = true })
	if mesh == nil or size == nil then
		return
	end
	local tower = model:FindFirstChild(TOWER_NAME)
	local lamp = model:FindFirstChild(LAMP_NAME)
	if model.Parent == nil or tower == nil or lamp == nil or not lamp:IsA("BasePart") then
		mesh:Destroy()
		return
	end
	mesh.Name = TOWER_NAME
	mesh:PivotTo(base * CFrame.new(0, c.PlinthHeight + size.Y / 2, 0))
	-- Tune each mesh part (shadow by extent, query on solid ones); MeshFactory already set Box collision fidelity.
	for _, d in mesh:GetDescendants() do
		if d:IsA("BasePart") then
			Perf.decor(d, d.CanCollide)
		end
	end
	tower:Destroy()
	mesh.Parent = model
	lamp.CFrame = base * CFrame.new(0, c.PlinthHeight + size.Y + c.Lamp / 2, 0)
end

-- 7 parts (primitive) or 3 (mesh): solid rock plinth, striped tower, gallery, blinking lamp, roof.
WONDERS.Lighthouse = function(model, base, main, accent)
	local c = S.Lighthouse
	cylinder(model, base, 0, c.PlinthHeight / 2, 0, c.PlinthHeight, c.PlinthDiameter, plain(c.PlinthColor), SOLID)
	local tower = Instance.new("Model")
	tower.Name = TOWER_NAME
	local y = c.PlinthHeight
	for i, diameter in c.Tiers do
		local color = if i % 2 == 1 then main else accent
		cylinder(tower, base, 0, y + c.TierHeight / 2, 0, c.TierHeight, diameter, plain(color), SOLID)
		y += c.TierHeight
	end
	cylinder(tower, base, 0, y + c.GalleryHeight / 2, 0, c.GalleryHeight, c.GalleryDiameter, plain(accent), GHOST)
	y += c.GalleryHeight
	ball(tower, base, CFrame.new(0, y + c.Lamp + c.Roof.Y / 2, 0), c.Roof, plain(accent), GHOST)
	tower.Parent = model
	local lamp = ball(model, base, CFrame.new(0, y + c.Lamp / 2, 0), uniform(c.Lamp), glow(c.LampColor), GHOST)
	lamp.Name = LAMP_NAME
	addLight(lamp, c.LightRange, c.LightBrightness, c.LampColor)
	CollectionService:AddTag(lamp, MOTION.BlinkTag)
	task.defer(function()
		local ok, err = pcall(upgradeLighthouse, model, base)
		if not ok then
			warn(`[DecorBuilder] lighthouse mesh failed: {tostring(err)}`)
		end
	end)
end

-- 12 parts: solid base disc and pole; the top (roof, cap, rods, seats) is a Model tagged Motion.SpinTag that the
-- client turns. Spinning parts never collide.
WONDERS.Carousel = function(model, base, main, accent)
	local c = S.Carousel
	cylinder(model, base, 0, c.BaseHeight / 2, 0, c.BaseHeight, c.BaseDiameter, plain(main), SOLID)
	cylinder(model, base, 0, c.BaseHeight + c.PoleHeight / 2, 0, c.PoleHeight, c.PoleDiameter, plain(accent), SOLID)
	local spin = Instance.new("Model")
	spin.Name = SPIN_NAME
	local roofBottom = c.BaseHeight + c.PoleHeight
	cylinder(spin, base, 0, roofBottom + c.RoofHeight / 2, 0, c.RoofHeight, c.RoofDiameter, plain(accent), GHOST)
	ball(spin, base, CFrame.new(0, roofBottom + c.RoofHeight, 0), c.Cap, plain(main), GHOST)
	local seatBottom = c.BaseHeight + c.SeatLift
	local seatTop = seatBottom + c.Seat.Y
	local rodHeight = roofBottom - seatTop
	for i = 1, c.SeatCount do
		local yaw = CFrame.Angles(0, 2 * math.pi * (i - 1) / c.SeatCount, 0)
		local color = c.SeatColors[(i - 1) % #c.SeatColors + 1]
		block(spin, base, yaw * CFrame.new(0, seatBottom + c.Seat.Y / 2, -c.SeatRadius), c.Seat, plain(color), GHOST)
		local at = yaw * Vector3.new(0, 0, -c.SeatRadius)
		cylinder(spin, base, at.X, seatTop + rodHeight / 2, at.Z, rodHeight, c.RodDiameter, plain(main), GHOST)
	end
	spin.WorldPivot = base
	spin.Parent = model
	CollectionService:AddTag(spin, MOTION.SpinTag)
end

-- 10 parts: solid floor disc, ring of pillars (no collision), ring disc, flattened dome, glowing pearl finial.
WONDERS.Gazebo = function(model, base, main, accent)
	local c = S.Gazebo
	cylinder(model, base, 0, c.FloorHeight / 2, 0, c.FloorHeight, c.FloorDiameter, plain(main), SOLID)
	for i = 1, c.PillarCount do
		local angle = 2 * math.pi * (i - 1) / c.PillarCount
		local x, z = math.sin(angle) * c.PillarRadius, math.cos(angle) * c.PillarRadius
		cylinder(model, base, x, c.FloorHeight + c.PillarHeight / 2, z, c.PillarHeight, c.PillarDiameter, plain(main), GHOST)
	end
	local ringBottom = c.FloorHeight + c.PillarHeight
	cylinder(model, base, 0, ringBottom + c.RingHeight / 2, 0, c.RingHeight, c.RingDiameter, plain(accent), GHOST)
	local ringTop = ringBottom + c.RingHeight
	ball(model, base, CFrame.new(0, ringTop, 0), c.Dome, plain(main), GHOST)
	local finialY = ringTop + c.Dome.Y / 2 + c.Finial / 2
	ball(model, base, CFrame.new(0, finialY, 0), uniform(c.Finial), glow(accent), GHOST)
end

-- Grand (T114) --------------------------------------------------------------------------------------

-- Scales the built archetype about its ground point (never past MaxFootprint), re-tunes shadows for the new
-- sizes, then adds the Neon ground ring and, on LightArchetypes, a light on the Glow part.
local function makeGrand(model: Model, base: CFrame, archetype: string, accent: Color3)
	local G = S.Grand
	model.WorldPivot = base
	local extents = model:GetExtentsSize()
	local widest = math.max(extents.X, extents.Z)
	local scale = S.GrandScale
	if widest > 0 then
		scale = math.min(scale, S.MaxFootprint / widest)
	end
	if scale > 1 then
		model:ScaleTo(scale)
		for _, d in model:GetDescendants() do
			if d:IsA("BasePart") then
				Perf.decor(d, d.CanCollide)
			end
		end
	end
	local ring = math.min(G.RingDiameter, S.MaxFootprint)
	cylinder(model, base, 0, G.RingHeight / 2, 0, G.RingHeight, ring, glow(accent), GHOST)
	local glowPart = model:FindFirstChild(GLOW_NAME)
	if G.LightArchetypes[archetype] and glowPart and glowPart:IsA("BasePart") then
		addLight(glowPart, G.LightRange, G.LightBrightness, accent)
	end
end

local function partCount(model: Model): number
	local n = 0
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			n += 1
		end
	end
	return n
end

-- Build-time budget check (warn only): part cap and X/Z footprint of the finished model.
local function audit(model: Model, base: CFrame, maxParts: number, footprint: number)
	local parts = partCount(model)
	if parts > maxParts then
		warn(`[DecorBuilder] {model.Name}: {parts} parts (cap {maxParts})`)
	end
	model.WorldPivot = base
	local extents = model:GetExtentsSize()
	if math.max(extents.X, extents.Z) > footprint + S.FootprintTolerance then
		warn(`[DecorBuilder] {model.Name}: footprint {extents.X} x {extents.Z} over {footprint}`)
	end
end

local function fallback(model: Model, base: CFrame, main: Color3)
	ball(model, base, CFrame.new(0, S.FallbackBall / 2, 0), uniform(S.FallbackBall), plain(main), GHOST)
end

local function colorOf(value: any): Color3
	if typeof(value) == "Color3" then
		return value
	end
	return S.FallbackColor
end

local DecorBuilder = {}

function DecorBuilder.archetypes(): { string }
	return table.clone(ORDER)
end

-- Glim statue pedestal (T116): solid Base / Plinth / Top blocks stacked on `cframe`. The Top part is tagged
-- Config.Statues.Tag with the species / variant attributes; the client builds the statue Glim on it.
function DecorBuilder.buildStatue(speciesId: string, variantId: string, cframe: CFrame, parent: Instance): Model
	local st = Config.Statues
	local c = st.Pedestal
	local model = Instance.new("Model")
	model.Name = "Statue"
	local style = Geometry.style(c.Material, c.Color)
	block(model, cframe, CFrame.new(0, c.Base.Y / 2, 0), c.Base, style, SOLID)
	local plinthY = c.Base.Y + c.Plinth.Y / 2
	block(model, cframe, CFrame.new(0, plinthY, 0), c.Plinth, style, SOLID)
	local topY = c.Base.Y + c.Plinth.Y + c.Top.Y / 2
	local top = block(model, cframe, CFrame.new(0, topY, 0), c.Top, Geometry.style(c.Material, c.TopColor), SOLID)
	top.Name = "Top"
	top:SetAttribute(st.SpeciesAttribute, speciesId)
	top:SetAttribute(st.VariantAttribute, variantId)
	CollectionService:AddTag(top, st.Tag)
	model.WorldPivot = cframe
	model.Parent = parent
	return model
end

-- Optional colour overrides (T118 dyes): Main / Accent replace the row's Color / Color2.
export type Colors = { Main: Color3?, Accent: Color3? }

-- Builds the row's archetype standing on `cframe` and parents it to `parent`. Never returns an empty Model:
-- unknown archetypes (or a builder error) yield a single ball in the row's main colour. `colors` (optional, T118)
-- overrides the main / accent colour; fixed part colours (lighthouse plinth and lamp, carousel seats) stay.
function DecorBuilder.build(row: { [string]: any }, cframe: CFrame, parent: Instance, colors: Colors?): Model
	local model = Instance.new("Model")
	model.Name = if typeof(row.Id) == "string" then row.Id else "Decor"
	local main = colorOf(if colors and colors.Main then colors.Main else row.Color)
	local accent = colorOf(if colors and colors.Accent then colors.Accent else row.Color2)
	local archetype = if typeof(row.Archetype) == "string" then row.Archetype else ""
	local tier = DecorPrice.tierOf(row)
	local isWonder = tier == RULES.WonderTier
	local builder = if isWonder then WONDERS[archetype] else BUILDERS[archetype]
	if builder then
		local build: Builder = builder
		local ok, err = pcall(function()
			build(model, cframe, main, accent)
			if tier == RULES.GrandTier then
				makeGrand(model, cframe, archetype, accent)
			end
		end)
		if ok then
			if isWonder then
				audit(model, cframe, S.WonderMaxParts, S.WonderFootprint)
			elseif tier == RULES.GrandTier then
				audit(model, cframe, S.MaxParts, S.MaxFootprint)
			end
		else
			warn("[DecorBuilder] " .. model.Name .. " failed: " .. tostring(err))
			model:ClearAllChildren()
			fallback(model, cframe, main)
		end
	else
		fallback(model, cframe, main)
	end
	model.Parent = parent
	return model
end

return DecorBuilder
