--!strict
-- Server-only decorative props (GDD 8, 10). Each tries its studio mesh first, else builds the
-- primitive fallback from assets.json. All functions may yield: call them from task.spawn.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local KelpLayout = require(Shared:WaitForChild("KelpLayout"))
local MeshFactory = require(Shared:WaitForChild("MeshFactory"))
local Perf = require(Shared:WaitForChild("Perf"))
local Geometry = require(script.Parent:WaitForChild("Geometry"))
local PropProbe = require(script.Parent:WaitForChild("PropProbe"))

local function hex(s: string): Color3
	return Color3.fromHex(s)
end

-- Visual identity only (mesh names, collision, colours from assets.json); every number lives in
-- Config.World.Props.
local WOOD = hex("#B9814F")
local LAMP = hex("#FFD86B")

local SPEC = {
	Rock = { Mesh = "beach_rock", Collide = true, Color = hex("#8D8478"), Variant = "cliff_rock" },
	Palm = { Mesh = "palm_tree", Collide = false, LeafColor = hex("#5DBB63") },
	Lantern = { Mesh = "lantern_post", Collide = false },
	-- Kelp colours (tint palette and block fallback) live in Config.World.Kelp.Palette (T82).
	Kelp = { Mesh = "kelp_stalk", Collide = false },
	Coral = {
		Mesh = "coral_cluster", Collide = false,
		Colors = { hex("#FF8FA3"), hex("#FFB067"), hex("#B58CFF") },
	},
}

local TUNE = Config.World.Props

local Props = {}

local function newModel(name: string, position: Vector3): Model
	local model = Instance.new("Model")
	model.Name = name
	model.WorldPivot = CFrame.new(position)
	return model
end

-- Tries the mesh; on success the model's bottom rests on `position`. Not parented yet. Also returns the built
-- height (0 when the mesh is missing) and the fitted scale k = built height / native bounding-box height (T101;
-- 1 when the mesh or its bounding box is missing).
local function tryMesh(mesh: string, size: Vector3, scale: number, collide: boolean, position: Vector3): (Model?, number, number)
	local model, builtSize = MeshFactory.build(mesh, size * scale, { Anchored = true, CanCollide = collide })
	if not model then
		return nil, 0, 1
	end
	local height = if builtSize then builtSize.Y else size.Y * scale
	model:PivotTo(CFrame.new(position + Vector3.new(0, height / 2, 0)))
	Perf.decor(model, collide)
	local box = MeshFactory.boundingBox(mesh)
	local k = if box and box.Y > 0 then height / box.Y else 1
	return model, height, k
end

local COLLIDER_NAME = "Collider"
local ARM_NAME = "ColliderArm"
local ADORN_NAME = "DebugAdornment"

export type ColliderSpec = { Offset: Vector2, Diameter: number, Height: number, Sink: number }

-- Collider base for `model`: its pivot with only position + yaw (no pitch / roll), lowered to the ground Y.
local function colliderBase(model: Model, groundY: number): CFrame
	local upright = MeshFactory.upright(model:GetPivot())
	local p = upright.Position
	return upright.Rotation + Vector3.new(p.X, groundY, p.Z)
end

-- Debug view (T102): a red AlwaysOnTop handle adornment on a collider, visible through the meshes. The collider
-- itself stays Transparency 1.
local function adorn(part: BasePart)
	if part:FindFirstChild(ADORN_NAME) then
		return
	end
	local a: HandleAdornment
	if part:IsA("Part") and (part :: Part).Shape == Enum.PartType.Cylinder then
		local cyl = Instance.new("CylinderHandleAdornment")
		cyl.Height = part.Size.X
		cyl.Radius = part.Size.Y / 2
		-- Adornment axis is its Z; the cylinder part's axis is its X (vertical in the world): turn Z onto X.
		cyl.CFrame = CFrame.Angles(0, math.pi / 2, 0)
		a = cyl
	else
		local box = Instance.new("BoxHandleAdornment")
		box.Size = part.Size
		a = box
	end
	a.Name = ADORN_NAME
	a.Adornee = part
	a.AlwaysOnTop = true
	a.ZIndex = TUNE.DebugZIndex
	a.Color3 = TUNE.DebugColor
	a.Transparency = TUNE.DebugTransparency
	a.Parent = part
end

local function debugOn(): boolean
	return RunService:IsStudio() and Workspace:GetAttribute(TUNE.DebugAttribute) == true
end

local function applyDebug()
	local on = debugOn()
	for _, inst in CollectionService:GetTagged(TUNE.ColliderTag) do
		if inst:IsA("BasePart") then
			if on then
				adorn(inst)
			else
				local existing = inst:FindFirstChild(ADORN_NAME)
				if existing then
					existing:Destroy()
				end
			end
		end
	end
end

-- Live toggle in Studio: workspace:SetAttribute("DebugColliders", true / false). Config DebugColliders is the
-- start value. Server-lifetime connections (this module is loaded once), so they are never disconnected.
if RunService:IsStudio() then
	if Workspace:GetAttribute(TUNE.DebugAttribute) == nil then
		Workspace:SetAttribute(TUNE.DebugAttribute, TUNE.DebugColliders)
	end
	Workspace:GetAttributeChangedSignal(TUNE.DebugAttribute):Connect(applyDebug)
	CollectionService:GetInstanceAddedSignal(TUNE.ColliderTag):Connect(function(inst: Instance)
		if debugOn() and inst:IsA("BasePart") then
			adorn(inst)
		end
	end)
end

-- Invisible, collidable, untouchable and tagged (T100, T102). Added after Perf.decor and never passed through it
-- (that would reset CanCollide). Not parented yet.
local function newCollider(name: string, shape: Enum.PartType, size: Vector3, cframe: CFrame): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Shape = shape
	part.Size = size
	part.CFrame = cframe
	part.Anchored = true
	part.CanCollide = true
	part.CanTouch = false
	-- The engine keeps CanCollide parts queryable anyway; set explicitly so it is obvious.
	part.CanQuery = true
	part.Transparency = 1
	part.CastShadow = false
	part.Massless = true
	part.Material = Enum.Material.SmoothPlastic
	CollectionService:AddTag(part, TUNE.ColliderTag)
	return part
end

-- Vertical cylinder whose axis passes through `axis` (Y ignored), from `bottomY` to `topY` (all in `frame`).
local function verticalCylinder(frame: CFrame, axis: Vector3, bottomY: number, topY: number, diameter: number): Part
	local length = topY - bottomY
	local centre = frame * CFrame.new(axis.X, (bottomY + topY) / 2, axis.Z)
	-- Cylinder axis is X: rotate it to Y.
	return newCollider(
		COLLIDER_NAME,
		Enum.PartType.Cylinder,
		Vector3.new(length, diameter, diameter),
		centre * CFrame.Angles(0, 0, math.pi / 2)
	)
end

-- One invisible vertical cylinder (T100, T101). `spec` Offset / Diameter / Height are in native mesh units (studs =
-- value * k), Offset relative to the model's bounding-box centre (MeshFactory pivots there, not on the post);
-- Sink is studs below `base` (not scaled). Round, so players slide around the post / trunk.
local function addCollider(model: Model, base: CFrame, spec: ColliderSpec, k: number): Part
	local d = spec.Diameter * k
	local axis = Vector3.new(spec.Offset.X * k, 0, spec.Offset.Y * k)
	local part = verticalCylinder(base, axis, -spec.Sink, spec.Height * k, d)
	part.Parent = model
	return part
end

local probeWarned = false

-- L-shaped lantern collider from the measured mesh (T102), placed with the model's upright pivot (bounding-box
-- centre, yaw only) so it follows any yaw. Post: from Sink below the ground up to Post.Top. Arm: a square block
-- from the post axis to the arm end, extended Diameter / 2 back so it overlaps the post. Nothing under the lamp.
local function addLanternColliders(model: Model, shape: PropProbe.Shape, height: number, sink: number): Part
	local pivot = MeshFactory.upright(model:GetPivot())
	local post = shape.Post
	local postPart = verticalCylinder(
		pivot,
		Vector3.new(post.X, 0, post.Z),
		-height / 2 - sink,
		post.Top,
		post.Diameter
	)
	postPart.Parent = model
	-- The caller only passes shapes with a non-zero arm (a missing arm is treated as a failed probe).
	local arm = shape.Arm
	assert(arm, "addLanternColliders needs a measured arm")
	local delta = arm.To - arm.From
	local dist = delta.Magnitude
	local dir = delta.Unit
	local from = arm.From - dir * (post.Diameter / 2)
	local centre = (from + arm.To) / 2
	newCollider(
		ARM_NAME,
		Enum.PartType.Block,
		Vector3.new(arm.Thickness, arm.Thickness, dist + post.Diameter / 2),
		pivot * CFrame.lookAt(centre, centre + dir)
	).Parent = model
	return postPart
end

-- Fallback (primitive) collider spec in studs (use with k = 1): centred on the primitive, PrimitivePad wider.
local function primitiveSpec(diameter: number, height: number, sink: number): ColliderSpec
	return {
		Offset = Vector2.zero,
		Diameter = diameter + TUNE.PrimitivePad,
		Height = height,
		Sink = sink,
	}
end

-- `hub` (T130): hub props (palm, lantern post, rock) stream as one unit (ModelStreamingMode Atomic) and carry the
-- Config.Loading.HubDecorTag, so the loading screen can wait for the whole model at its Config.World position.
-- Set before parenting so the model replicates atomic and tagged from its first frame. Zone decor passes nil.
local function finish(model: Model, parent: Instance, hub: boolean?): Model
	if hub then
		model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
		CollectionService:AddTag(model, Config.Loading.HubDecorTag)
	end
	model.Parent = parent
	return model
end

function Props.rock(position: Vector3, scale: number, parent: Instance, hub: boolean?): Model
	local s, t = SPEC.Rock, TUNE.Rock
	local meshModel = tryMesh(s.Mesh, t.Size, scale, s.Collide, position)
	if meshModel then
		return finish(meshModel, parent, hub)
	end
	local model = newModel("Rock", position)
	local size = t.Size * scale
	local style = Geometry.style("Slate", s.Color, s.Variant)
	Geometry.ball(position + Vector3.new(0, size.Y / 2, 0), size, style, model, s.Collide)
	return finish(model, parent, hub)
end

function Props.palm(position: Vector3, scale: number, parent: Instance, hub: boolean?): Model
	local s, t = SPEC.Palm, TUNE.Palm
	-- Leaves and trunk visuals never collide (s.Collide false); one invisible trunk collider does (T101). It stops
	-- under the crown on purpose, so players walk freely under the leaves.
	local meshModel, _, k = tryMesh(s.Mesh, t.Size, scale, s.Collide, position)
	if meshModel then
		addCollider(meshModel, colliderBase(meshModel, position.Y), t.Collider, k)
		return finish(meshModel, parent, hub)
	end
	-- Fallback: the same Palm.Collider spec with k = scale (native units = studs at scale 1). The primitive trunk
	-- and crown are centred on the collider offset (not on `position`), so the 1.9 wide collider fully covers the
	-- 1.6 wide trunk, like the mesh trunk which also stands at that offset from the box centre.
	local model = newModel("Palm", position)
	local trunkHeight = t.TrunkHeight * scale
	local trunkBase = position + Vector3.new(t.Collider.Offset.X * scale, 0, t.Collider.Offset.Y * scale)
	Geometry.cylinder(
		trunkBase + Vector3.new(0, trunkHeight / 2, 0),
		trunkHeight,
		t.TrunkDiameter * scale,
		Geometry.style("Wood", WOOD),
		model,
		s.Collide
	)
	local top = trunkBase + Vector3.new(0, trunkHeight, 0)
	local leafStyle = Geometry.style("SmoothPlastic", s.LeafColor)
	for i = 0, t.LeafCount - 1 do
		local yaw = CFrame.Angles(0, i * math.rad(90), 0)
		-- Leaf's long axis (X) points outward from the trunk top, tipped slightly down.
		local offset = (yaw * CFrame.new(t.LeafReach * scale, 0, 0)).Position
		local rotation = yaw * CFrame.Angles(0, 0, math.rad(-t.LeafDroop))
		Geometry.ball(top + offset, t.Leaf * scale, leafStyle, model, s.Collide, rotation)
	end
	-- Height 5 * scale stops well below the leaf balls at the trunk top, so walking under the crown stays free.
	addCollider(model, colliderBase(model, position.Y), t.Collider, scale)
	return finish(model, parent, hub)
end

local function topMostPart(model: Model): BasePart?
	local best: BasePart? = nil
	local bestY = -math.huge
	for _, d in model:GetDescendants() do
		-- Skip the invisible colliders (T100, T102): they may be taller than the lamp.
		if d:IsA("BasePart") and d.Name ~= COLLIDER_NAME and d.Name ~= ARM_NAME and d.Transparency < 1 then
			local y = d.Position.Y + d.Size.Y / 2
			if y > bestY then
				bestY = y
				best = d
			end
		end
	end
	return best
end

-- Measures the lantern mesh (T102) and returns the shape only when it has a usable arm: a mesh lantern always gets
-- exactly two measured colliders (post + arm), so a measurement without one (none found, two-sided, or zero length)
-- or a probe error counts as a failed probe.
local function measureLantern(mesh: string, target: Vector3): PropProbe.Shape?
	local ok, result = pcall(PropProbe.measureLantern, mesh, target)
	if not ok then
		warn(`[Props] lantern probe error: {result}`)
		return nil
	end
	local shape: PropProbe.Shape? = result
	if shape then
		local arm = shape.Arm
		if not arm or (arm.To - arm.From).Magnitude <= 0 then
			return nil
		end
	end
	return shape
end

-- `onVisible` (T133): called (same thread) right after the visible lantern is parented, before the collider probe
-- runs, so callers can treat the lantern as visible without waiting for the slow PropProbe measurement.
function Props.lanternPost(
	position: Vector3,
	scale: number,
	parent: Instance,
	hub: boolean?,
	onVisible: ((Model) -> ())?
): Model
	local s, t = SPEC.Lantern, TUNE.Lantern
	local model, height, k = tryMesh(s.Mesh, t.Size, scale, s.Collide, position)
	local spec: ColliderSpec = t.Collider
	local isMesh = model ~= nil
	if not model then
		local fallback = newModel("LanternPost", position)
		local postHeight = t.PostHeight * scale
		-- Primitive post sits exactly on `position`: offset 0, up to the post top below the lamp (studs, k = 1).
		spec = primitiveSpec(t.PostDiameter * scale, postHeight, t.Collider.Sink)
		k = 1
		Geometry.cylinder(
			position + Vector3.new(0, postHeight / 2, 0),
			postHeight,
			t.PostDiameter * scale,
			Geometry.style("Wood", WOOD),
			fallback,
			s.Collide
		)
		local lampSize = t.LampDiameter * scale
		Geometry.ball(
			position + Vector3.new(0, postHeight + lampSize / 2, 0),
			Vector3.new(lampSize, lampSize, lampSize),
			Geometry.style("Neon", LAMP),
			fallback,
			s.Collide
		)
		model = fallback
	end
	local built = model :: Model
	local top = topMostPart(built)
	if top then
		local light = Instance.new("PointLight")
		light.Range = t.LightRange
		light.Brightness = t.LightBrightness
		light.Color = LAMP
		light.Parent = top
	end
	-- Primitive: centred post collider (the primitive has no arm), final. Mesh: the T101 Config spec as a temporary
	-- collider until the probe below returns, UNVERIFIED (from the .obj, whose axes do not match the uploaded asset).
	local temporary = addCollider(built, colliderBase(built, position.Y), spec, k)
	finish(built, parent, hub)
	if onVisible then
		onVisible(built)
	end
	if not isMesh then
		return built
	end
	-- Mesh lanterns (T102): post + arm measured from the uploaded asset at the same target size tryMesh used. Runs
	-- after parenting (T133) so the slow probe never delays the visible lantern.
	local shape = measureLantern(s.Mesh, t.Size * scale)
	if not shape then
		-- Failed probe: the temporary T101 collider stays as the final one.
		if not probeWarned then
			probeWarned = true
			warn("[Props] lantern probe failed, using Config offset")
		end
		return built
	end
	if not built.Parent then
		-- Removed while the probe ran: nothing left to fit.
		return built
	end
	-- Swap without a yield in between: measured post + arm in, temporary collider out, so the lantern is never
	-- without a collider and never ends with both sets.
	local postPart = addLanternColliders(built, shape, height, t.Collider.Sink)
	temporary:Destroy()
	-- Self-check (T102): against the placed mesh (its own part frame + an upward ray), after parenting so the ray
	-- can see it.
	local ok, msg = PropProbe.verifyPlaced(shape, built, postPart)
	if not ok then
		warn("[Props] " .. msg)
	end
	return built
end

-- One kelp stalk from a KelpLayout.Stalk (T82) standing on the floor at baseY. color / color2 override the
-- block fallback palette (zone Params.Color / Color2; else Config.World.Kelp.Palette). Returns nil only for a
-- Detail stalk when the mesh is missing (the fallback is 3 parts per stalk, so detail stalks are skipped).
function Props.kelp(stalk: KelpLayout.Stalk, baseY: number, parent: Instance, color: Color3?, color2: Color3?): Model?
	local s, t, K = SPEC.Kelp, TUNE.Kelp, Config.World.Kelp
	local scale = stalk.Scale
	-- Base pivot: the foot, sunk SinkDepth * Scale into the floor, leaning by Lean towards LeanYaw and turned to
	-- Yaw. NOTE: this deliberate small lean about the foot is the one exception to MeshFactory's "props are never
	-- pitched" rule; that rule is about rotation baked into an uploaded asset, which still never happens here.
	local foot = CFrame.new(stalk.X, baseY - K.SinkDepth * scale, stalk.Z)
		* CFrame.Angles(0, stalk.LeanYaw, 0)
		* CFrame.Angles(stalk.Lean, 0, 0)
		* CFrame.Angles(0, stalk.Yaw - stalk.LeanYaw, 0)
	local meshModel, builtSize = MeshFactory.build(
		s.Mesh,
		t.Size * scale,
		{ Anchored = true, CanCollide = s.Collide, UseTexture = not stalk.Tinted }
	)
	if meshModel then
		-- NOTE: MeshFactory fits the mesh by its tightest axis; Props.Kelp.Size X equals the bounding box X, so
		-- builtSize is BoundingBox * Scale and this is BoundingBox * Scale * SizeMult (non-uniform proportions).
		local size = (builtSize or t.Size * scale) * stalk.SizeMult
		local part = meshModel:FindFirstChildWhichIsA("BasePart")
		if part and part:IsA("BasePart") then
			part.Size = size
			part.PivotOffset = CFrame.identity
			if stalk.Tinted and stalk.Tint then
				part.Color = stalk.Tint
			end
		end
		meshModel.Name = "Kelp"
		meshModel:PivotTo(foot * CFrame.new(0, size.Y / 2, 0))
		Perf.decor(meshModel, s.Collide, K.CastShadow)
		if stalk.Detail then
			CollectionService:AddTag(meshModel, Config.World.KelpDetailTag)
		end
		return finish(meshModel, parent)
	end
	if stalk.Detail then
		return nil
	end
	local model = newModel("Kelp", foot.Position)
	local seg = t.Segment * scale * stalk.SizeMult
	local styles = {
		Geometry.style("SmoothPlastic", color or K.Palette[1]),
		Geometry.style("SmoothPlastic", color2 or K.Palette[#K.Palette]),
	}
	for i, xOffset in t.Offsets do
		local offset = CFrame.new(xOffset * scale * stalk.SizeMult.X, seg.Y * (i - 0.5), 0)
		Geometry.block(seg, foot * offset, styles[(i - 1) % #styles + 1], model, s.Collide)
	end
	Perf.decor(model, s.Collide, K.CastShadow)
	return finish(model, parent)
end

function Props.coral(position: Vector3, scale: number, parent: Instance): Model
	local s, t = SPEC.Coral, TUNE.Coral
	local meshModel = tryMesh(s.Mesh, t.Size, scale, s.Collide, position)
	if meshModel then
		return finish(meshModel, parent)
	end
	local model = newModel("Coral", position)
	local count = #t.Heights
	for i, h in t.Heights do
		local height = h * scale
		local x = (i - (count + 1) / 2) * t.Spacing * scale
		Geometry.cylinder(
			position + Vector3.new(x, height / 2, 0),
			height,
			t.Diameter * scale,
			Geometry.style("SmoothPlastic", s.Colors[i]),
			model,
			s.Collide
		)
	end
	return finish(model, parent)
end

return Props
