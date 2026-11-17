--!strict
-- Server-only cove upgrade visuals (T120). Builds the shown level of every Config.CoveUpgradeTracks track into the
-- plot model (Folder Config.CoveUpgrades.FolderName, one Model per track), or restores the default look. Purely
-- visual: nothing here touches the Pool part's position / size, PoolCenter, the clam anchor, Anchors or any stat,
-- so pool production, delivery and resident placement are unchanged.
--  * fence: a ring along the pad edge (Config layout) with openings at the front path and the back;
--  * pool: a pool shape inside the default rim reach; the round rim / water are hidden while it shows;
--  * annex: one building in the back strip (Config.CoveUpgrades.Annex); its props sit in a Detail Model tagged
--    DetailTag (the client hides it on other players' plots at low graphics);
--  * pad: the pad part's material / colour plus a flat path strip; clam (T125): the default clam visual is only
--    hidden (never restyled) and a skin is built in its place: the pearl-less Clam.SkinMesh (or a primitive shell
--    while it has no MeshId) in the skin material / colour plus one pearl ball.
-- Visual parts never collide; invisible Collider boxes stand only where a player could walk into a fence or an
-- annex wall (in CoveUpgrades.ColliderGroup, ignored by follower ground rays). Pool shape rims (low, like the
-- default rim), the fountain column / arch pillars and the boat shed floor collide.
-- Lamps (NightLampTag) are built dark; the client lights them at night. Nothing here animates.
-- apply() never yields (the clam skin mesh loads in its own task) and rebuilds only the tracks whose shown level
-- changed.
local CollectionService = game:GetService("CollectionService")
local PhysicsService = game:GetService("PhysicsService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local MeshFactory = require(Shared:WaitForChild("MeshFactory"))
local Geometry = require(script.Parent:WaitForChild("Geometry"))
local CoveBuilder = require(script.Parent:WaitForChild("CoveBuilder"))

type Plot = CoveBuilder.Plot
type Style = Geometry.Style
type Builder = (model: Model, base: CFrame) -> ()

local CU = Config.CoveUpgrades
local C = Config.Cove
local F = CU.Fence
local LAYOUT = F.Layout
local PS = CU.Pool
local AX = CU.Annex

local UPRIGHT = CFrame.Angles(0, 0, math.pi / 2) -- Roblox cylinders run along X; this stands them up
local ALONG_Z = CFrame.Angles(0, math.pi / 2, 0) -- lays a cylinder's axis along -Z (towards a lookAt target)
local SOLID = true
local GHOST = false
local DEFAULT = ""
local HIDDEN = 1

local TRACK_FENCE = "fence"
local TRACK_POOL = "pool"
local TRACK_ANNEX = "annex"
local TRACK_PAD = "pad"
local TRACK_CLAM = "clam"

local CoveUpgradeBuilder = {}

-- Valid level ids per track ("" = default is always valid).
local levelsOf: { [string]: { [string]: boolean } } = {}
for _, track in Config.CoveUpgradeTracks do
	local set: { [string]: boolean } = { [DEFAULT] = true }
	for _, level in track.Levels do
		set[level.Id] = true
	end
	levelsOf[track.Id] = set
end

local style = Geometry.style

local COLLIDER_STYLE = style(CU.ColliderMaterial, CU.ColliderColor)

-- T122: colliders get their own collision group that ignores the client follower ground-ray group, so followers
-- never stand on top of an invisible box. Characters (Default group) still collide with it. Registered once here
-- (groups replicate to clients).
local colliderGroupReady = false
do
	local ok, err = pcall(function()
		for _, name in { CU.ColliderGroup, CU.RayGroup } do
			if not PhysicsService:IsCollisionGroupRegistered(name) then
				PhysicsService:RegisterCollisionGroup(name)
			end
		end
		PhysicsService:CollisionGroupSetCollidable(CU.ColliderGroup, CU.RayGroup, false)
	end)
	colliderGroupReady = ok
	if not ok then
		warn(`[CoveUpgradeBuilder] collision groups: {tostring(err)}`)
	end
end

local function up(y: number): Vector3
	return Vector3.new(0, y, 0)
end

local function uniform(d: number): Vector3
	return Vector3.new(d, d, d)
end

-- Primitive helpers: every position is local to `base` (plot origin or annex centre). --------------------------

local function block(parent: Instance, base: CFrame, offset: CFrame, size: Vector3, s: Style, collide: boolean?): Part
	return Geometry.block(size, base * offset, s, parent, collide == true)
end

-- Upright cylinder centred on local `at`.
local function cylinder(parent: Instance, base: CFrame, at: Vector3, height: number, diameter: number, s: Style, collide: boolean?): Part
	local part = Geometry.cylinder(Vector3.zero, height, diameter, s, parent, collide == true)
	part.CFrame = base * CFrame.new(at) * UPRIGHT
	return part
end

local function ball(parent: Instance, base: CFrame, at: Vector3, size: Vector3, s: Style): Part
	local cf = base * CFrame.new(at)
	return Geometry.ball(cf.Position, size, s, parent, GHOST, cf.Rotation)
end

-- Horizontal cylinder from local `a` to local `b`.
local function rod(parent: Instance, base: CFrame, a: Vector3, b: Vector3, diameter: number, s: Style): Part
	local part = Geometry.cylinder(Vector3.zero, (b - a).Magnitude, diameter, s, parent, GHOST)
	part.CFrame = base * CFrame.lookAt((a + b) / 2, b) * ALONG_Z
	return part
end

-- Invisible solid box (the only colliding part of fences and annex walls).
local function collider(parent: Instance, base: CFrame, offset: CFrame, size: Vector3): Part
	local part = Geometry.block(size, base * offset, COLLIDER_STYLE, parent, SOLID)
	part.Name = CU.ColliderName
	part.Transparency = HIDDEN
	part.CastShadow = false
	if colliderGroupReady then
		part.CollisionGroup = CU.ColliderGroup
	end
	return part
end

-- Lamp ball with a PointLight, built dark (LampDayMaterial, light off); the client lights it at night.
local function lamp(parent: Instance, base: CFrame, at: Vector3, diameter: number, color: Color3, range: number, brightness: number): Part
	local part = ball(parent, base, at, uniform(diameter), style(CU.LampDayMaterial, color))
	part.Name = CU.LampName
	local light = Instance.new("PointLight")
	light.Range = range
	light.Brightness = brightness
	light.Color = color
	light.Enabled = false
	light.Parent = part
	CollectionService:AddTag(part, CU.NightLampTag)
	return part
end

local function detailModel(model: Model): Model
	local detail = Instance.new("Model")
	detail.Name = CU.DetailName
	detail.Parent = model
	CollectionService:AddTag(detail, CU.DetailTag)
	return detail
end

-- Frame on the centreline of a run at height y, looking from A to B (local -Z along the run).
local function runFrame(run: Config.FenceRun, y: number): CFrame
	local mid = (run.A + run.B) / 2
	return CFrame.lookAt(mid + up(y), run.B + up(y))
end

local function runLength(run: Config.FenceRun): number
	return (run.B - run.A).Magnitude
end

-- Two roof slabs pitched `pitch` degrees, meeting in a ridge over local Z centerZ; the slabs start at the wall
-- tops (topY at +-halfDepth) and reach `overhang` past them. Returns the ridge height.
local function pitchedRoof(
	parent: Instance,
	base: CFrame,
	centerZ: number,
	halfDepth: number,
	overhang: number,
	pitch: number,
	width: number,
	thickness: number,
	topY: number,
	s: Style
): number
	local angle = math.rad(pitch)
	local span = halfDepth + overhang
	local ridgeY = topY + halfDepth * math.tan(angle)
	local length = span / math.cos(angle)
	local y = ridgeY - span / 2 * math.tan(angle)
	for _, side in { -1, 1 } do
		local offset = CFrame.new(0, y, centerZ + side * span / 2) * CFrame.Angles(side * angle, 0, 0)
		block(parent, base, offset, Vector3.new(width, thickness, length), s)
	end
	return ridgeY
end

-- Ridge rod along local X across the whole roof width, at height y over local Z z.
local function ridge(parent: Instance, base: CFrame, y: number, z: number, width: number, diameter: number, s: Style)
	rod(parent, base, Vector3.new(-width / 2, y, z), Vector3.new(width / 2, y, z), diameter, s)
end

local BUILDERS: { [string]: Builder } = {}

-- Fences ---------------------------------------------------------------------------------------------------

local function fencePosts(withMid: boolean): { Vector3 }
	local list: { Vector3 } = {}
	for _, group in { LAYOUT.Corners, LAYOUT.GapPosts } do
		for _, p in group do
			table.insert(list, p)
		end
	end
	if withMid then
		for _, p in LAYOUT.MidPosts do
			table.insert(list, p)
		end
	end
	return list
end

-- One invisible collider per run, Thickness wide and ColliderHeight tall, closing the corners.
local function fenceColliders(model: Model, base: CFrame)
	for _, run in LAYOUT.Runs do
		local size = Vector3.new(F.Thickness, F.ColliderHeight, runLength(run) + F.Thickness)
		collider(model, base, runFrame(run, F.ColliderHeight / 2), size)
	end
end

-- Round posts plus one horizontal rod per run at railHeight (rope posts, pearl rail).
local function postsAndRods(model: Model, base: CFrame, withMid: boolean, postHeight: number, postDiameter: number, post: Style, railHeight: number, railDiameter: number, rail: Style)
	for _, p in fencePosts(withMid) do
		cylinder(model, base, p + up(postHeight / 2), postHeight, postDiameter, post)
	end
	for _, run in LAYOUT.Runs do
		rod(model, base, run.A + up(railHeight), run.B + up(railHeight), railDiameter, rail)
	end
end

BUILDERS.rope_posts = function(model, base)
	local c = F.RopePosts
	local post = style(c.PostMaterial, c.PostColor)
	local rope = style(c.RopeMaterial, c.RopeColor)
	postsAndRods(model, base, true, c.PostHeight, c.PostDiameter, post, c.RopeHeight, c.RopeDiameter, rope)
	fenceColliders(model, base)
end

BUILDERS.woven_fence = function(model, base)
	local c = F.WovenFence
	local post = style(c.PostMaterial, c.PostColor)
	local panel = style(c.PanelMaterial, c.PanelColor)
	for _, p in fencePosts(true) do
		block(model, base, CFrame.new(p + up(c.PostHeight / 2)), Vector3.new(c.PostSize, c.PostHeight, c.PostSize), post)
	end
	for _, run in LAYOUT.Runs do
		local size = Vector3.new(c.PanelThickness, c.PanelHeight, runLength(run))
		block(model, base, runFrame(run, c.PanelBottom + c.PanelHeight / 2), size, panel)
	end
	fenceColliders(model, base)
end

BUILDERS.coral_wall = function(model, base)
	local c = F.CoralWall
	local wall = style(c.WallMaterial, c.WallColor)
	local knob = style(c.KnobMaterial, c.KnobColor)
	for _, run in LAYOUT.Runs do
		local size = Vector3.new(c.Thickness, c.Height, runLength(run) + c.Thickness)
		block(model, base, runFrame(run, c.Height / 2), size, wall)
	end
	for _, p in fencePosts(true) do
		ball(model, base, p + up(c.Height), c.Knob, knob)
	end
	fenceColliders(model, base)
end

BUILDERS.pearl_rail = function(model, base)
	local c = F.PearlRail
	local post = style(c.PostMaterial, c.PostColor)
	local rail = style(c.RailMaterial, c.RailColor)
	postsAndRods(model, base, false, c.PostHeight, c.PostDiameter, post, c.RailHeight, c.RailDiameter, rail)
	for _, p in LAYOUT.GapPosts do
		lamp(model, base, p + up(c.PostHeight + c.Lamp / 2), c.Lamp, c.LampColor, c.LightRange, c.LightBrightness)
	end
	fenceColliders(model, base)
end

-- Pool shapes (centred on Cove.Local.Pool) -------------------------------------------------------------------

local POOL_AT = Vector3.new(C.Local.Pool.X, 0, C.Local.Pool.Z)

local function water(model: Model, base: CFrame, at: Vector3, top: number, diameter: number, height: number): Part
	local part = cylinder(model, base, at + up(top - height / 2), height, diameter, style(PS.WaterMaterial, PS.WaterColor))
	part.Transparency = PS.WaterTransparency
	return part
end

-- The round rim of a pool shape, standing on the ground like the default rim (collides).
local function poolRim(model: Model, base: CFrame, diameter: number)
	cylinder(model, base, POOL_AT + up(C.RimHeight / 2), C.RimHeight, diameter, style(PS.RimMaterial, PS.RimColor), SOLID)
end

local function onCircle(radius: number, degrees: number): Vector3
	local a = math.rad(degrees)
	return Vector3.new(math.sin(a) * radius, 0, math.cos(a) * radius)
end

BUILDERS.clover = function(model, base)
	local c = PS.Clover
	local rim = style(PS.RimMaterial, PS.RimColor)
	local shell = style(c.ShellMaterial, c.ShellColor)
	local step = 360 / c.Lobes
	for i = 0, c.Lobes - 1 do
		local lobe = POOL_AT + onCircle(c.LobeOffset, step * i)
		local lift = i * PS.StackLift -- overlapping lobes: lift each a hair against z-fighting
		cylinder(model, base, lobe + up(C.RimHeight / 2 + lift), C.RimHeight, c.RimDiameter, rim, SOLID)
		water(model, base, lobe, C.PoolTopAbove + lift, c.WaterDiameter, C.PoolHeight)
		ball(model, base, POOL_AT + onCircle(c.ShellRadius, step * i + step / 2) + up(C.RimHeight), c.Shell, shell)
	end
end

BUILDERS.cascade = function(model, base)
	local c = PS.Cascade
	poolRim(model, base, c.LowerRim)
	local shimmer = { water(model, base, POOL_AT, C.PoolTopAbove, c.LowerWater, C.PoolHeight) }
	cylinder(model, base, POOL_AT + up(c.UpperRimHeight / 2), c.UpperRimHeight, c.UpperRim, style(c.UpperMaterial, c.UpperColor), SOLID)
	table.insert(shimmer, water(model, base, POOL_AT, c.UpperWaterTop, c.UpperWater, C.PoolHeight))
	local fallY = (c.UpperWaterTop + C.PoolTopAbove) / 2
	local fall = block(model, base, CFrame.new(POOL_AT + Vector3.new(0, fallY, c.FallZ)), c.Fall, style(PS.WaterMaterial, c.FallColor))
	fall.Transparency = c.FallTransparency
	table.insert(shimmer, fall)
	local foamAt = POOL_AT + Vector3.new(0, C.PoolTopAbove, c.FallZ + c.Foam.Z / 2)
	ball(model, base, foamAt, c.Foam, style(PS.WaterMaterial, c.FoamColor))
	local rock = style(c.RockMaterial, c.RockColor)
	local step = 360 / c.Rocks
	for i = 0, c.Rocks - 1 do
		ball(model, base, POOL_AT + onCircle(c.RockRadius, step * i + step / 2) + up(C.RimHeight), c.Rock, rock)
	end
	for _, part in shimmer do
		CollectionService:AddTag(part, CU.ShimmerTag)
	end
end

BUILDERS.grand_fountain_pool = function(model, base)
	local c = PS.Fountain
	local stone = style(c.StoneMaterial, c.StoneColor)
	local accent = style(c.AccentMaterial, c.AccentColor)
	poolRim(model, base, c.Rim)
	water(model, base, POOL_AT, C.PoolTopAbove, c.Water, C.PoolHeight)
	cylinder(model, base, POOL_AT + up(c.ColumnHeight / 2), c.ColumnHeight, c.ColumnDiameter, stone, SOLID)
	cylinder(model, base, POOL_AT + up(c.ColumnHeight + c.BowlHeight / 2), c.BowlHeight, c.BowlDiameter, stone)
	water(model, base, POOL_AT, c.ColumnHeight + c.BowlHeight + PS.StackLift, c.BowlWater, c.BowlHeight)
	ball(model, base, POOL_AT + up(c.ColumnHeight + c.BowlHeight + c.Spout / 2), uniform(c.Spout), accent)
	-- Arch over the back of the pool: two pillars on the rim, a beam and a keystone pearl.
	local o = c.PillarOffset
	for _, side in { -1, 1 } do
		cylinder(model, base, POOL_AT + Vector3.new(side * o.X, c.PillarHeight / 2, o.Z), c.PillarHeight, c.PillarDiameter, stone, SOLID)
	end
	block(model, base, CFrame.new(POOL_AT + Vector3.new(0, c.PillarHeight + c.Beam.Y / 2, o.Z)), c.Beam, stone)
	ball(model, base, POOL_AT + Vector3.new(0, c.PillarHeight + c.Beam.Y + c.Keystone / 2, o.Z), uniform(c.Keystone), accent)
	local step = 360 / c.Urns
	for i = 0, c.Urns - 1 do
		ball(model, base, POOL_AT + onCircle(c.UrnRadius, c.UrnAngle + step * i) + up(C.RimHeight + c.Urn.Y / 2), c.Urn, accent)
	end
end

-- Annex buildings (local to Annex.Center, front +Z) -----------------------------------------------------------

local function annexBase(base: CFrame): CFrame
	return base * CFrame.new(AX.Center)
end

BUILDERS.beach_hut = function(model, plotBase)
	local base = annexBase(plotBase)
	local c = AX.BeachHut
	local wall = style(c.WallMaterial, c.WallColor)
	local trim = style(c.TrimMaterial, c.TrimColor)
	local roof = style(c.RoofMaterial, c.RoofColor)
	local body = c.Body
	local bodyAt = CFrame.new(0, body.Y / 2, c.BodyZ)
	block(model, base, bodyAt, body, wall)
	collider(model, base, bodyAt, body)
	local front = c.BodyZ + body.Z / 2
	block(model, base, CFrame.new(0, c.Door.Y / 2, front + c.Door.Z / 2), c.Door, trim)
	local glass = style(CU.PlainMaterial, c.WindowColor)
	for _, side in { -1, 1 } do
		block(model, base, CFrame.new(side * c.WindowX, c.WindowY, front + c.Window.Z / 2), c.Window, glass)
	end
	local ridgeY = pitchedRoof(model, base, c.BodyZ, body.Z / 2, c.RoofOverhang, c.RoofPitch, c.RoofWidth, c.RoofThickness, body.Y, roof)
	ridge(model, base, ridgeY, c.BodyZ, c.RoofWidth, c.Ridge, trim)
	-- Porch: deck, two posts at its front corners, awning on the posts.
	local porch = c.Porch
	block(model, base, CFrame.new(0, porch.Y / 2, front + porch.Z / 2), porch, trim)
	local postX = porch.X / 2 - c.PorchPost.X / 2
	local postZ = front + porch.Z - c.PorchPost.Z / 2
	for _, side in { -1, 1 } do
		block(model, base, CFrame.new(side * postX, c.PorchPost.Y / 2, postZ), c.PorchPost, trim)
	end
	block(model, base, CFrame.new(0, c.PorchPost.Y + c.Awning.Y / 2, front + c.Awning.Z / 2), c.Awning, roof)
	-- Detail: surfboard leaning by the porch, lantern under the awning, barrel.
	local detail = detailModel(model)
	local board = CFrame.new(c.SurfboardX, c.Surfboard.Y / 2, front + porch.Z / 2) * CFrame.Angles(0, 0, math.rad(c.SurfboardTilt))
	block(detail, base, board, c.Surfboard, style(CU.PlainMaterial, c.SurfboardColor))
	lamp(detail, base, Vector3.new(0, c.PorchPost.Y - c.Lantern / 2, postZ), c.Lantern, c.LampColor, c.LightRange, c.LightBrightness)
	cylinder(detail, base, Vector3.new(c.BarrelX, c.BarrelHeight / 2, front + porch.Z / 2), c.BarrelHeight, c.BarrelDiameter, trim)
end

BUILDERS.lookout_tower = function(model, plotBase)
	local base = annexBase(plotBase)
	local c = AX.LookoutTower
	local wood = style(c.WoodMaterial, c.WoodColor)
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			block(model, base, CFrame.new(sx * c.LegSpread, c.Leg.Y / 2, sz * c.LegSpread), c.Leg, wood)
		end
	end
	local spread = 2 * c.LegSpread
	collider(model, base, CFrame.new(0, c.Leg.Y / 2, 0), Vector3.new(spread + c.Leg.X, c.Leg.Y, spread + c.Leg.Z))
	local p = c.Platform
	block(model, base, CFrame.new(0, c.Leg.Y + p.Y / 2, 0), p, wood)
	local floorTop = c.Leg.Y + p.Y
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			local at = CFrame.new(sx * c.RoofPostSpread, floorTop + c.RoofPostHeight / 2, sz * c.RoofPostSpread)
			block(model, base, at, Vector3.new(c.RoofPost, c.RoofPostHeight, c.RoofPost), wood)
		end
	end
	local roofY = floorTop + c.RoofPostHeight
	ball(model, base, Vector3.new(0, roofY, 0), c.Roof, style(c.RoofMaterial, c.RoofColor))
	-- Detail: railings, flag, ladder.
	local detail = detailModel(model)
	local railY = floorTop + c.RailHeight / 2
	local t = c.RailThickness
	for _, side in { -1, 1 } do
		block(detail, base, CFrame.new(0, railY, side * (p.Z / 2 - t / 2)), Vector3.new(p.X, c.RailHeight, t), wood)
		block(detail, base, CFrame.new(side * (p.X / 2 - t / 2), railY, 0), Vector3.new(t, c.RailHeight, p.Z), wood)
	end
	local poleBottom = roofY + c.Roof.Y / 2
	cylinder(detail, base, Vector3.new(0, poleBottom + c.FlagPoleHeight / 2, 0), c.FlagPoleHeight, c.FlagPoleDiameter, wood)
	local flagAt = Vector3.new(c.Flag.X / 2 + c.FlagPoleDiameter / 2, poleBottom + c.FlagPoleHeight - c.Flag.Y / 2, 0)
	block(detail, base, CFrame.new(flagAt), c.Flag, style(c.FlagMaterial, c.FlagColor))
	local ladderZ = p.Z / 2 + c.LadderRail / 2
	for _, side in { -1, 1 } do
		local at = CFrame.new(side * c.LadderWidth / 2, floorTop / 2, ladderZ)
		block(detail, base, at, Vector3.new(c.LadderRail, floorTop, c.LadderRail), wood)
	end
	for i = 1, c.Rungs do
		local at = CFrame.new(0, floorTop * i / (c.Rungs + 1), ladderZ)
		block(detail, base, at, Vector3.new(c.LadderWidth, c.Rung, c.Rung), wood)
	end
end

BUILDERS.glim_greenhouse = function(model, plotBase)
	local base = annexBase(plotBase)
	local c = AX.GlimGreenhouse
	local frame = style(c.FrameMaterial, c.FrameColor)
	local b = c.Base
	block(model, base, CFrame.new(0, b.Y / 2, 0), b, style(c.BaseMaterial, c.BaseColor))
	local wallY = b.Y + c.WallHeight / 2
	local glassStyle = style(c.GlassMaterial, c.GlassColor)
	local panes: { Part } = {}
	for _, side in { -1, 1 } do
		table.insert(panes, block(model, base, CFrame.new(0, wallY, side * (b.Z / 2 - c.Glass / 2)), Vector3.new(b.X, c.WallHeight, c.Glass), glassStyle))
		local sideSize = Vector3.new(c.Glass, c.WallHeight, b.Z - 2 * c.Glass)
		table.insert(panes, block(model, base, CFrame.new(side * (b.X / 2 - c.Glass / 2), wallY, 0), sideSize, glassStyle))
	end
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			local at = CFrame.new(sx * (b.X / 2 - c.Post / 2), wallY, sz * (b.Z / 2 - c.Post / 2))
			block(model, base, at, Vector3.new(c.Post, c.WallHeight, c.Post), frame)
		end
	end
	local roofModel = Instance.new("Model")
	roofModel.Name = "Roof"
	roofModel.Parent = model
	local ridgeY = pitchedRoof(roofModel, base, 0, b.Z / 2, c.RoofOverhang, c.RoofPitch, c.RoofWidth, c.Glass, b.Y + c.WallHeight, glassStyle)
	for _, d in roofModel:GetChildren() do
		if d:IsA("Part") then
			table.insert(panes, d)
		end
	end
	for _, pane in panes do
		pane.Transparency = c.GlassTransparency
	end
	ridge(model, base, ridgeY, 0, c.RoofWidth, c.Ridge, frame)
	block(model, base, CFrame.new(0, b.Y + c.Door.Y / 2, b.Z / 2 + c.Door.Z / 2), c.Door, frame)
	collider(model, base, CFrame.new(0, (b.Y + c.WallHeight) / 2, 0), Vector3.new(b.X, b.Y + c.WallHeight, b.Z))
	-- Detail: planters with glowing sea plants, two hanging night lamps.
	local detail = detailModel(model)
	local planter = style(c.PlanterMaterial, c.PlanterColor)
	for i, sx in { -1, 0, 1 } do
		local x = sx * c.PlanterX
		block(detail, base, CFrame.new(x, b.Y + c.Planter.Y / 2, c.PlanterZ), c.Planter, planter)
		local color = c.PlantColors[(i - 1) % #c.PlantColors + 1]
		ball(detail, base, Vector3.new(x, b.Y + c.Planter.Y + c.Plant / 2, c.PlanterZ), uniform(c.Plant), style(c.PlantMaterial, color))
	end
	for _, side in { -1, 1 } do
		local at = Vector3.new(side * c.LampX, b.Y + c.WallHeight - c.LampDrop, 0)
		lamp(detail, base, at, c.Lamp, c.LampColor, c.LightRange, c.LightBrightness)
	end
end

BUILDERS.boat_shed = function(model, plotBase)
	local base = annexBase(plotBase)
	local c = AX.BoatShed
	local wall = style(c.WallMaterial, c.WallColor)
	local trim = style(c.TrimMaterial, c.TrimColor)
	-- Solid floor (T122): players walking in stand on it instead of sinking their feet into it.
	block(model, base, CFrame.new(0, c.Floor.Y / 2, 0), c.Floor, trim, SOLID)
	local wallY = c.WallHeight / 2
	local back = CFrame.new(0, wallY, -(c.Depth / 2 - c.Wall / 2))
	local backSize = Vector3.new(c.Width, c.WallHeight, c.Wall)
	block(model, base, back, backSize, wall)
	collider(model, base, back, backSize)
	local sideSize = Vector3.new(c.Wall, c.WallHeight, c.Depth)
	local pillarSize = Vector3.new(c.Pillar, c.WallHeight, c.Pillar)
	for _, side in { -1, 1 } do
		local sideAt = CFrame.new(side * (c.Width / 2 - c.Wall / 2), wallY, 0)
		block(model, base, sideAt, sideSize, wall)
		collider(model, base, sideAt, sideSize)
		local pillarAt = CFrame.new(side * (c.Width / 2 - c.Pillar / 2), wallY, c.Depth / 2 - c.Pillar / 2)
		block(model, base, pillarAt, pillarSize, trim)
		collider(model, base, pillarAt, pillarSize)
	end
	local lintelZ = c.Depth / 2 - c.Lintel.Z / 2
	block(model, base, CFrame.new(0, c.WallHeight - c.Lintel.Y / 2, lintelZ), c.Lintel, trim)
	local roof = style(c.RoofMaterial, c.RoofColor)
	local ridgeY = pitchedRoof(model, base, 0, c.Depth / 2, c.RoofOverhang, c.RoofPitch, c.RoofWidth, c.RoofThickness, c.WallHeight, roof)
	ridge(model, base, ridgeY, 0, c.RoofWidth, c.Ridge, trim)
	-- Detail: boat with two seats, oars against the back wall, crates, buoys on the side walls, rope coil, lantern.
	local detail = detailModel(model)
	ball(detail, base, Vector3.new(0, c.HullLift, 0), c.Hull, style(c.HullMaterial, c.HullColor))
	for _, side in { -1, 1 } do
		block(detail, base, CFrame.new(0, c.HullLift + c.Seat.Y / 2, side * c.SeatZ), c.Seat, trim)
	end
	local tilt = math.rad(c.OarTilt)
	local backInner = -(c.Depth / 2 - c.Wall)
	for _, side in { -1, 1 } do
		local at = CFrame.new(side * c.OarX, c.Oar.Z / 2 * math.sin(tilt), backInner + c.Oar.Z / 2 * math.cos(tilt))
		block(detail, base, at * CFrame.Angles(tilt, 0, 0), c.Oar, trim)
	end
	local crate = style(c.TrimMaterial, c.CrateColor)
	block(detail, base, CFrame.new(c.CrateX, c.Crate / 2, c.CrateZ), uniform(c.Crate), crate)
	block(detail, base, CFrame.new(c.CrateX, c.Crate + c.Crate / 2, c.CrateZ), uniform(c.Crate), crate)
	local buoy = style(CU.PlainMaterial, c.BuoyColor)
	for _, side in { -1, 1 } do
		ball(detail, base, Vector3.new(side * (c.Width / 2 - c.Wall - c.Buoy / 2), c.BuoyY, 0), uniform(c.Buoy), buoy)
	end
	cylinder(detail, base, Vector3.new(c.CoilX, c.CoilHeight / 2, c.CrateZ), c.CoilHeight, c.CoilDiameter, style(CU.PlainMaterial, c.CoilColor))
	local lampAt = Vector3.new(0, c.WallHeight - c.Lintel.Y - c.Lantern / 2, lintelZ)
	lamp(detail, base, lampAt, c.Lantern, c.LampColor, c.LightRange, c.LightBrightness)
end

-- Pad paths: a flat strip from the pad front edge to the pool rim, centred on PathX. ------------------------

local PAD = CU.Pad

local function padPath(levelId: string): Builder
	return function(model, base)
		local s = PAD.Styles[levelId]
		local fromZ = C.Local.Pool.Z + PS.Reach
		local toZ = C.PadMax.Z
		local size = Vector3.new(PAD.PathWidth, PAD.PathThickness, toZ - fromZ)
		local at = CFrame.new(PAD.PathX, PAD.PathLift + PAD.PathThickness / 2, (fromZ + toZ) / 2)
		block(model, base, at, size, style(s.PathMaterial, s.PathColor)).Name = "Path"
	end
end

for levelId in PAD.Styles do
	BUILDERS[levelId] = padPath(levelId)
end

-- Restyled default parts (pad, rim, pool water) ---------------------------------------------------------------

type Saved = {
	Material: Enum.Material,
	Variant: string,
	Color: Color3,
	Transparency: number,
	Collide: boolean,
	Query: boolean,
	Texture: string?,
}

-- T125: a plain (strong) table. A weak-keyed table lost entries while the part still existed (an Instance's Lua
-- proxy is not a strong reference), so restore() found nothing. Entries are removed again in restore().
local saved: { [BasePart]: Saved } = {}

local function remember(part: BasePart)
	if saved[part] then
		return
	end
	saved[part] = {
		Material = part.Material,
		Variant = part.MaterialVariant,
		Color = part.Color,
		Transparency = part.Transparency,
		Collide = part.CanCollide,
		Query = part.CanQuery,
		Texture = if part:IsA("MeshPart") then part.TextureID else nil,
	}
end

local function restore(part: BasePart)
	local s = saved[part]
	if not s then
		return
	end
	saved[part] = nil
	part.Material = s.Material
	part.MaterialVariant = s.Variant
	part.Color = s.Color
	part.Transparency = s.Transparency
	part.CanCollide = s.Collide
	part.CanQuery = s.Query
	if part:IsA("MeshPart") and s.Texture ~= nil then
		part.TextureID = s.Texture
	end
end

local function restyle(part: BasePart, s: Style)
	remember(part)
	part.MaterialVariant = ""
	part.Material = s.Material
	part.Color = s.Color
	if part:IsA("MeshPart") then
		part.TextureID = ""
	end
end

local function applyPad(plot: Plot, levelId: string)
	local s = PAD.Styles[levelId]
	if s then
		restyle(plot.Pad, style(s.Material, s.Color))
	else
		restore(plot.Pad)
	end
end

local function applyPool(plot: Plot, levelId: string)
	if levelId == DEFAULT then
		restore(plot.Rim)
		restore(plot.Pool)
		return
	end
	-- The Pool part stays (delivery, splash prompt and residents use it); only its look goes.
	for _, part in { plot.Rim, plot.Pool } do
		remember(part)
		part.Transparency = HIDDEN
	end
	plot.Rim.CanCollide = false
	plot.Rim.CanQuery = false
end

-- Build-time checks (warn only) ---------------------------------------------------------------------------------

-- The four axis-aligned flat points at distance r from `center` (enough for the circle / rect checks below).
local function rimPoints(center: Vector3, r: number): { Vector3 }
	local points: { Vector3 } = {}
	for _, d in { Vector3.xAxis, -Vector3.xAxis, Vector3.zAxis, -Vector3.zAxis } do
		table.insert(points, center + d * r)
	end
	return points
end

-- Flat (X/Z) points bounding `part` in world space: box corners, or the rim points of round shapes.
local function flatPoints(part: BasePart): { Vector3 }
	local cf, size = part.CFrame, part.Size
	local round = part:FindFirstChildOfClass("SpecialMesh") ~= nil
		or (part:IsA("Part") and (part.Shape == Enum.PartType.Ball or part.Shape == Enum.PartType.Cylinder))
	local axis = cf.XVector
	local upright = math.abs(axis.Y) > math.max(math.abs(axis.X), math.abs(axis.Z))
	local isCylinder = part:IsA("Part") and part.Shape == Enum.PartType.Cylinder
	if round and isCylinder and upright then
		return rimPoints(cf.Position, size.Y / 2) -- upright disc
	end
	if round and not isCylinder then
		return rimPoints(cf.Position, math.max(size.X, size.Z) / 2)
	end
	local points: { Vector3 } = {}
	local h = size / 2
	for _, sx in { -1, 1 } do
		for _, sy in { -1, 1 } do
			for _, sz in { -1, 1 } do
				table.insert(points, cf:PointToWorldSpace(Vector3.new(sx * h.X, sy * h.Y, sz * h.Z)))
			end
		end
	end
	return points
end

local function audit(plot: Plot, trackId: string, model: Model)
	local parts: { BasePart } = {}
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			table.insert(parts, d)
		end
	end
	local cap = CU.PartCaps[trackId]
	if cap ~= nil and #parts > cap then
		warn(`[CoveUpgradeBuilder] plot {plot.Index} {trackId}: {#parts} parts (cap {cap})`)
	end
	local tol = CU.BuildTolerance
	local origin = plot.Center
	local minX, maxX, minZ, maxZ = C.PadMin.X, C.PadMax.X, C.PadMin.Z, C.PadMax.Z
	if trackId == TRACK_ANNEX then
		minX, maxX = AX.Center.X - AX.Size.X / 2, AX.Center.X + AX.Size.X / 2
		minZ, maxZ = AX.Center.Z - AX.Size.Z / 2, AX.Center.Z + AX.Size.Z / 2
	end
	for _, part in parts do
		for _, p in flatPoints(part) do
			local x, z = p.X - origin.X, p.Z - origin.Z
			local out = x < minX - tol or x > maxX + tol or z < minZ - tol or z > maxZ + tol
			if trackId == TRACK_POOL then
				out = Vector3.new(x - POOL_AT.X, 0, z - POOL_AT.Z).Magnitude > PS.Reach + tol
			end
			if out then
				warn(`[CoveUpgradeBuilder] plot {plot.Index} {trackId}: {part.Name} reaches out of its area`)
				break
			end
		end
	end
end

-- Public ----------------------------------------------------------------------------------------------------------

local function folderOf(plot: Plot): Instance
	local folder = plot.Model:FindFirstChild(CU.FolderName)
	if folder == nil then
		local created = Instance.new("Folder")
		created.Name = CU.FolderName
		created.Parent = plot.Model
		folder = created
	end
	return folder :: Instance
end

local function clearTrack(plot: Plot, trackId: string)
	local folder = plot.Model:FindFirstChild(CU.FolderName)
	if folder == nil then
		return
	end
	local old = folder:FindFirstChild(trackId)
	while old do
		old:Destroy()
		old = folder:FindFirstChild(trackId)
	end
end

-- Clam skins (T125) -------------------------------------------------------------------------------------------------
-- The default clam Visual (CoveBuilder: textured pearl_clam or the primitive fallback) is never restyled: while a
-- skin shows, its BaseParts are only made invisible (original Transparency kept in Clam.HiddenAttr on each part).
-- The skin itself lives in the clam track Model (FolderName / clam), destroyed on every rebuild and reset.

local CLAM = CU.Clam
local VISUAL_NAME = "Visual" -- CoveBuilder's name for the default clam visual
local PEARL_STYLE = style(CLAM.PearlMaterial, CLAM.PearlColor)

local function clamVisual(plot: Plot): Instance?
	return plot.Clam:FindFirstChild(VISUAL_NAME)
end

-- Hide (true) or show (false) the default clam Visual; only Transparency changes.
local function hideDefaultClam(plot: Plot, hide: boolean)
	local visual = clamVisual(plot)
	if visual == nil then
		return
	end
	for _, d in visual:GetDescendants() do
		if not d:IsA("BasePart") then
			continue
		end
		local original = d:GetAttribute(CLAM.HiddenAttr)
		if hide then
			if type(original) ~= "number" then
				d:SetAttribute(CLAM.HiddenAttr, d.Transparency)
			end
			d.Transparency = HIDDEN
		elseif type(original) == "number" then
			d.Transparency = original
			d:SetAttribute(CLAM.HiddenAttr, nil)
		end
	end
end

-- Ground point under the clam (the invisible anchor part stands on it, CoveBuilder).
local function clamGround(plot: Plot): Vector3
	return plot.Clam.Position - up(plot.Clam.Size.Y / 2)
end

-- Pivot for the skin mesh: the default Visual's pivot when it is the mesh clam (same place and size); otherwise
-- (Visual not built yet, or the primitive fallback whose pivot sits on the ground) where CoveBuilder centres the
-- mesh clam: on the ground under the anchor, lifted by half the built height.
local function skinPivot(plot: Plot, height: number): CFrame
	local visual = clamVisual(plot)
	if visual ~= nil and visual:IsA("Model") and visual:FindFirstChildWhichIsA("MeshPart", true) ~= nil then
		return visual:GetPivot()
	end
	return CFrame.new(clamGround(plot) + up(height / 2))
end

-- Fills `model` with the skin: SkinMesh painted flat in the style + ONE pearl ball. May yield (mesh load).
local function buildClamSkin(model: Model, plot: Plot, s: Style)
	local mesh, builtSize = MeshFactory.build(CLAM.SkinMesh, C.Clam, { Anchored = true, CanCollide = false, UseTexture = false })
	local pearlAt: CFrame
	if mesh then
		local pivot = skinPivot(plot, if builtSize then builtSize.Y else C.Clam.Y)
		mesh:PivotTo(pivot)
		for _, d in mesh:GetDescendants() do
			if d:IsA("BasePart") then
				d.MaterialVariant = ""
				d.Material = s.Material
				d.Color = s.Color
			end
		end
		mesh.Name = CLAM.ShellName
		mesh.Parent = model
		model.WorldPivot = pivot
		pearlAt = pivot * CFrame.new(CLAM.PearlOffset)
	else
		-- No SkinMesh MeshId yet: one flattened shell (Cove.ClamShell) on the ground with the pearl half sunk into
		-- it, as CoveBuilder's fallback, so every skin shows and stays within PartCaps.clam = 2.
		local ground = clamGround(plot)
		local shell = C.ClamShell
		Geometry.ball(ground + up(shell.Y / 2), shell, s, model, GHOST).Name = CLAM.ShellName
		model.WorldPivot = CFrame.new(ground)
		pearlAt = CFrame.new(ground + up(shell.Y))
	end
	local pearl = Geometry.ball(pearlAt.Position, uniform(C.ClamPearl), PEARL_STYLE, model, GHOST)
	pearl.Name = CLAM.PearlName
	pearl.CastShadow = false
end

-- Build generation per plot: a skin finished after a newer apply / reset is thrown away (never two skins).
local clamGen: { [Model]: number } = {}

local function applyClam(plot: Plot, levelId: string)
	local gen = (clamGen[plot.Model] or 0) + 1
	clamGen[plot.Model] = gen
	clearTrack(plot, TRACK_CLAM)
	local entry = CLAM.Styles[levelId]
	if entry == nil then
		hideDefaultClam(plot, false)
		return
	end
	local s = style(entry.Material, entry.Color)
	-- MeshFactory may yield on the first load; apply() must not, so the skin is built in its own task.
	task.spawn(function()
		local model = Instance.new("Model")
		model.Name = TRACK_CLAM
		local ok, err = pcall(buildClamSkin, model, plot, s)
		if clamGen[plot.Model] ~= gen or plot.Model.Parent == nil then
			model:Destroy()
			return
		end
		if not ok then
			warn(`[CoveUpgradeBuilder] {levelId} failed on plot {plot.Index}: {tostring(err)}`)
			model:Destroy()
			hideDefaultClam(plot, false) -- never leave a plot without a visible clam
			return
		end
		clearTrack(plot, TRACK_CLAM)
		hideDefaultClam(plot, true)
		model.Parent = folderOf(plot)
		audit(plot, TRACK_CLAM, model)
	end)
end

-- The default Visual is built in its own task (CoveBuilder): when it arrives, re-apply the shown skin (hides it
-- and aligns the skin to its pivot).
local clamHooked: { [Model]: boolean } = {}

local function hookClam(plot: Plot)
	if clamHooked[plot.Model] then
		return
	end
	clamHooked[plot.Model] = true
	plot.Clam.ChildAdded:Connect(function(child)
		if child.Name ~= VISUAL_NAME then
			return
		end
		local shown = plot.Model:GetAttribute(CU.ShownAttributePrefix .. TRACK_CLAM)
		if type(shown) == "string" and CLAM.Styles[shown] ~= nil then
			applyClam(plot, shown)
		end
	end)
end

local function buildTrack(plot: Plot, trackId: string, levelId: string)
	local folder = folderOf(plot)
	clearTrack(plot, trackId)
	if trackId == TRACK_PAD then
		applyPad(plot, levelId)
	elseif trackId == TRACK_POOL then
		applyPool(plot, levelId)
	elseif trackId == TRACK_CLAM then
		hookClam(plot)
		applyClam(plot, levelId)
		return
	end
	local builder = BUILDERS[levelId]
	if levelId == DEFAULT or builder == nil then
		return
	end
	local base = CFrame.new(plot.Center)
	local model = Instance.new("Model")
	model.Name = trackId
	model.WorldPivot = base
	local ok, err = pcall(builder, model, base)
	if not ok then
		warn(`[CoveUpgradeBuilder] {levelId} failed on plot {plot.Index}: {tostring(err)}`)
		model:Destroy()
		if trackId == TRACK_POOL then
			applyPool(plot, DEFAULT) -- never leave a plot without a visible pool
		end
		return
	end
	model.Parent = folder
	audit(plot, trackId, model)
end

-- Shows `shown[trackId]` (a level id, "" or missing = default) on every track of `plot`. Unknown ids show the
-- default. Only tracks whose shown level changed are rebuilt. Never yields.
function CoveUpgradeBuilder.apply(plot: Plot, shown: { [string]: string })
	for _, track in Config.CoveUpgradeTracks do
		local id = shown[track.Id]
		if type(id) ~= "string" or not levelsOf[track.Id][id] then
			id = DEFAULT
		end
		local attr = CU.ShownAttributePrefix .. track.Id
		local current = plot.Model:GetAttribute(attr)
		if (if type(current) == "string" then current else DEFAULT) == id then
			continue
		end
		plot.Model:SetAttribute(attr, id)
		local ok, err = pcall(buildTrack, plot, track.Id, id)
		if not ok then
			warn(`[CoveUpgradeBuilder] track {track.Id} on plot {plot.Index}: {tostring(err)}`)
		end
	end
end

-- Back to the default look on every track (the owner left).
function CoveUpgradeBuilder.reset(plot: Plot)
	CoveUpgradeBuilder.apply(plot, {})
end

return CoveUpgradeBuilder
