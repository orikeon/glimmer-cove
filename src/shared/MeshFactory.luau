--!strict
-- Builds studio meshes from the generated Meshes module + Assets ids (<Key>_mesh / <Key>_texture).
local AssetService = game:GetService("AssetService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Assets = require(Shared:WaitForChild("Assets"))

-- PreciseCollision: Default collision fidelity (only for things the player must collide with precisely); otherwise Box.
-- CollisionFidelity (T102): overrides the Box / Default choice of PreciseCollision when set (e.g. a
-- PreciseConvexDecomposition probe). Write-protected after creation like RenderFidelity, so cached per value.
-- RenderFidelity: write-protected after creation, so it is part of the template (cached per value); default Automatic.
export type Opts = {
	Anchored: boolean?,
	CanCollide: boolean?,
	UseTexture: boolean?,
	PreciseCollision: boolean?,
	CollisionFidelity: Enum.CollisionFidelity?,
	RenderFidelity: Enum.RenderFidelity?,
}

type PartDef = { Name: string, Key: string, Size: Vector3, CFrame: CFrame }
type MeshDef = { BoundingBox: Vector3, Parts: {PartDef} }

local MeshFactory = {}

local templates: {[string]: MeshPart | false} = {}

local pending: {[string]: {thread}} = {}

local function loadDefs(): {[string]: MeshDef}
	local mod = Shared:FindFirstChild("Meshes")
	if not mod or not mod:IsA("ModuleScript") then
		return {}
	end
	local ok, result = pcall(require, mod)
	if not ok or type(result) ~= "table" then
		return {}
	end
	return result :: any
end

local defs = loadDefs()

local function getTemplate(key: string, collision: Enum.CollisionFidelity, fidelity: Enum.RenderFidelity): MeshPart?
	local cacheKey = key
	if collision ~= Enum.CollisionFidelity.Box then
		cacheKey ..= "|" .. collision.Name
	end
	if fidelity ~= Enum.RenderFidelity.Automatic then
		cacheKey ..= "|" .. fidelity.Name
	end
	local cached = templates[cacheKey]
	if cached ~= nil then
		if cached == false then
			return nil
		end
		return cached
	end
	local id = Assets.get(key .. "_mesh")
	if id == nil then
		return nil
	end
	-- A request for this key is already in flight: wait for it and share its result.
	local waiters = pending[cacheKey]
	if waiters then
		table.insert(waiters, coroutine.running())
		coroutine.yield()
		local done = templates[cacheKey]
		if done == nil or done == false then
			return nil
		end
		return done
	end
	local list: {thread} = {}
	pending[cacheKey] = list
	local ok, result = pcall(function()
		-- Fidelity is write-protected after creation: it must be passed in the options table.
		return AssetService:CreateMeshPartAsync(Content.fromUri(id), {
			CollisionFidelity = collision,
			RenderFidelity = fidelity,
		})
	end)
	local template: MeshPart? = nil
	if ok and typeof(result) == "Instance" and result:IsA("MeshPart") then
		template = result
		templates[cacheKey] = result
	else
		templates[cacheKey] = false
		warn("[MeshFactory] failed " .. key .. ": " .. tostring(result))
	end
	pending[cacheKey] = nil
	for _, thread in list do
		task.spawn(thread)
	end
	return template
end

local function fitScale(info: MeshDef, target: Vector3): number
	local bb = info.BoundingBox
	return math.min(
		target.X / math.max(bb.X, 0.001),
		target.Y / math.max(bb.Y, 0.001),
		target.Z / math.max(bb.Z, 0.001)
	)
end

-- Keeps only position + yaw of a base CFrame: props must never be pitched or rolled.
local function uprightBase(base: CFrame): CFrame
	local look = base.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	if flat.Magnitude < 1e-4 then
		return CFrame.new(base.Position)
	end
	return CFrame.lookAt(base.Position, base.Position + flat)
end

local function makePart(p: PartDef, scale: number, opts: Opts, rawBase: CFrame): MeshPart?
	local base = uprightBase(rawBase)
	local collision = opts.CollisionFidelity
		or (if opts.PreciseCollision == true then Enum.CollisionFidelity.Default else Enum.CollisionFidelity.Box)
	local template = getTemplate(p.Key, collision, opts.RenderFidelity or Enum.RenderFidelity.Automatic)
	if not template then
		return nil
	end
	-- The asset's own extents must match the upright Size recorded in Meshes.luau. A mismatch means
	-- the uploaded mesh has a rotation baked into its vertices (it would look tilted however we place it).
	local native = template.MeshSize
	if native.Magnitude > 0 and p.Size.Magnitude > 0 then
		local d = native.Unit - p.Size.Unit
		if math.max(math.abs(d.X), math.abs(d.Y), math.abs(d.Z)) > 0.1 then
			warn(("[MeshFactory] %s: asset extents %s differ from recorded %s (baked rotation?)"):format(
				p.Key,
				tostring(native),
				tostring(p.Size)
			))
		end
	end
	local m = template:Clone()
	local ok, err = pcall(function()
		m.Name = p.Name
		m.Size = p.Size * scale
		-- p.CFrame is relative to the model pivot (bounding-box centre).
		m.CFrame = base * (CFrame.new(p.CFrame.Position * scale) * p.CFrame.Rotation)
		m.Anchored = opts.Anchored ~= false
		m.CanCollide = opts.CanCollide ~= false
	end)
	if not ok then
		warn("[MeshFactory] part setup failed " .. p.Key .. ": " .. tostring(err))
		m:Destroy()
		return nil
	end
	-- Cosmetic write: a failure here must never abort the model.
	local texOk, texErr = pcall(function()
		if opts.UseTexture ~= false then
			local tex = Assets.get(p.Key .. "_texture")
			if tex then
				m.TextureID = tex
			end
		else
			m.TextureID = ""
		end
	end)
	if not texOk then
		warn("[MeshFactory] texture failed " .. p.Key .. ": " .. tostring(texErr))
	end
	return m
end

function MeshFactory.has(name: string): boolean
	local info = defs[name]
	if type(info) ~= "table" or type(info.Parts) ~= "table" or #info.Parts < 1 then
		return false
	end
	for _, p in info.Parts do
		if Assets.get(p.Key .. "_mesh") == nil then
			return false
		end
	end
	return true
end

-- Position + yaw of a CFrame (no pitch / roll), for callers placing extras relative to a model pivot (T101).
MeshFactory.upright = uprightBase

-- Native (unscaled) bounding box of a mesh from Meshes.luau, or nil when the mesh is unknown (T101). build()
-- returns BoundingBox * fitted scale, so callers can recover the scale as builtSize.Y / boundingBox.Y.
function MeshFactory.boundingBox(name: string): Vector3?
	local info = defs[name]
	if type(info) ~= "table" or typeof(info.BoundingBox) ~= "Vector3" then
		return nil
	end
	return info.BoundingBox
end

function MeshFactory.buildPart(name: string, target: Vector3, opts: Opts?): MeshPart?
	if not MeshFactory.has(name) then
		return nil
	end
	local info = defs[name]
	-- Single-part meshes only: multi-part meshes (e.g. canopy + trunk) must use build().
	if #info.Parts > 1 then
		return nil
	end
	local o: Opts = opts or {}
	local part = info.Parts[1]
	-- Placed at identity * (CFrame.new(pos * scale) * rotation), i.e. at its small offset from the
	-- pivot, NOT exactly at the origin. Callers must re-place it with a yaw-only CFrame.
	return makePart(part, fitScale(info, target), o, CFrame.identity)
end

function MeshFactory.build(name: string, target: Vector3, opts: Opts?): (Model?, Vector3?)
	if not MeshFactory.has(name) then
		return nil, nil
	end
	local o: Opts = opts or {}
	local info = defs[name]
	local scale = fitScale(info, target)
	local base = CFrame.identity

	local built: {MeshPart} = {}
	for _, p in info.Parts do
		local m = makePart(p, scale, o, base)
		if not m then
			for _, b in built do
				b:Destroy()
			end
			return nil, nil
		end
		table.insert(built, m)
	end

	local primary = built[1]
	for _, m in built do
		if m.Size.Magnitude > primary.Size.Magnitude then
			primary = m
		end
	end

	local model = Instance.new("Model")
	model.Name = name
	for _, m in built do
		m.Parent = model
	end
	local pivOk, pivErr = pcall(function()
		model.PrimaryPart = primary
		-- Pivot = bounding-box centre (model origin), expressed in the primary part's frame.
		primary.PivotOffset = primary.CFrame:ToObjectSpace(base)
		model:PivotTo(base)
	end)
	if not pivOk then
		warn("[MeshFactory] pivot failed " .. name .. ": " .. tostring(pivErr))
	end

	if o.Anchored == false then
		for _, m in built do
			if m ~= primary then
				local weld = Instance.new("WeldConstraint")
				weld.Part0 = primary
				weld.Part1 = m
				weld.Parent = m
			end
		end
	end

	return model, info.BoundingBox * scale
end

return MeshFactory
