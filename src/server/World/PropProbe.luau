--!strict
-- Measures prop colliders from the REAL uploaded mesh (T102). The local .obj axes do not match the uploaded asset
-- (Roblox import mirrors / rotates it), so offsets taken from the .obj put the lantern collider under the lamp.
-- Instead a PreciseConvexDecomposition copy of the asset is built far away at the exact fitted size and probed by
-- raycasts against that copy only. All results are in studs relative to the model pivot (bounding-box centre),
-- yaw 0. One measurement per mesh + size per server start; may yield.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local MeshFactory = require(Shared:WaitForChild("MeshFactory"))

local PROBE = Config.World.Props.Probe

-- Base: mesh cross-section at the lowest probe height (Heights[1]); one cell per Z sample that is inside the mesh,
-- XMin..XMax = entry points from -X / +X. verify() uses it as the "is there post under this X/Z" check.
export type BaseCell = { Z: number, XMin: number, XMax: number }
export type Shape = {
	Post: { X: number, Z: number, Diameter: number, Top: number },
	Arm: { From: Vector3, To: Vector3, Thickness: number }?,
	Base: { BaseCell },
	Height: number,
	-- The probe's primary MeshPart: name, size and CFrame relative to the probe pivot (set by probe()).
	Part: { Name: string, Size: Vector3, CFrame: CFrame }?,
}

-- One Z sample of a row: Hit when both rays (along -X and along +X) hit the probe.
type Cell = { Z: number, Hit: boolean, XMin: number, XMax: number }
-- A run of consecutive hit cells in one row.
type Run = { Lo: number, Hi: number, Cells: { Cell } }

local PropProbe = {}

local cache: { [string]: Shape | false } = {}
local pending: { [string]: { thread } } = {}

-- Casts the row at local height y: for each Z sample one ray along -X from beyond +X, and (only if that hits) one
-- along +X from beyond -X. Positions are local to `origin` (probe pivot, no rotation).
local function scanRow(params: RaycastParams, origin: Vector3, box: Vector3, y: number): { Cell }
	local cells: { Cell } = {}
	local halfX = box.X / 2 + PROBE.RayMargin
	local reach = Vector3.new(halfX * 2, 0, 0)
	local count = math.floor(box.Z / PROBE.Step)
	for i = 0, count do
		local z = -box.Z / 2 + i * PROBE.Step
		local fromPlus = Workspace:Raycast(origin + Vector3.new(halfX, y, z), -reach, params)
		local cell: Cell = { Z = z, Hit = false, XMin = 0, XMax = 0 }
		if fromPlus then
			local fromMinus = Workspace:Raycast(origin + Vector3.new(-halfX, y, z), reach, params)
			if fromMinus then
				cell.Hit = true
				cell.XMax = fromPlus.Position.X - origin.X
				cell.XMin = fromMinus.Position.X - origin.X
			end
		end
		table.insert(cells, cell)
	end
	return cells
end

local function runsOf(cells: { Cell }): { Run }
	local runs: { Run } = {}
	local current: Run? = nil
	for _, cell in cells do
		if cell.Hit then
			if current then
				current.Hi = cell.Z
				table.insert(current.Cells, cell)
			else
				current = { Lo = cell.Z, Hi = cell.Z, Cells = { cell } }
			end
		elseif current then
			table.insert(runs, current)
			current = nil
		end
	end
	if current then
		table.insert(runs, current)
	end
	return runs
end

local function longestRun(runs: { Run }): Run?
	local best: Run? = nil
	for _, run in runs do
		if not best or run.Hi - run.Lo > best.Hi - best.Lo then
			best = run
		end
	end
	return best
end

-- The run that contains z (within half a step), or nil.
local function runAt(runs: { Run }, z: number): Run?
	local slack = PROBE.Step / 2
	for _, run in runs do
		if z >= run.Lo - slack and z <= run.Hi + slack then
			return run
		end
	end
	return nil
end

local function xWidth(run: Run): number
	local w = 0
	for _, cell in run.Cells do
		w = math.max(w, cell.XMax - cell.XMin)
	end
	return w
end

local function measure(params: RaycastParams, origin: Vector3, box: Vector3): Shape?
	local bottom = -box.Y / 2

	-- Post: centre and diameter from the longest run at each probe height.
	local sumX, sumZ, rows = 0, 0, 0
	local diameter = 0
	local base: { BaseCell } = {}
	for i, fraction in PROBE.Heights do
		local cells = scanRow(params, origin, box, bottom + fraction * box.Y)
		local run = longestRun(runsOf(cells))
		if run then
			local runX = 0
			for _, cell in run.Cells do
				runX += (cell.XMin + cell.XMax) / 2
			end
			sumX += runX / #run.Cells
			sumZ += (run.Lo + run.Hi) / 2
			rows += 1
			diameter = math.max(diameter, run.Hi - run.Lo, xWidth(run))
		end
		if i == 1 then
			for _, cell in cells do
				if cell.Hit then
					table.insert(base, { Z = cell.Z, XMin = cell.XMin, XMax = cell.XMax })
				end
			end
		end
	end
	if rows == 0 then
		return nil
	end
	local postX, postZ = sumX / rows, sumZ / rows
	diameter += PROBE.Pad

	-- Arm: rows from the lowest probe height up to the top. NOTE: the spec's "Z range grows past 2 x Diameter" is
	-- measured on the run CONNECTED to the post, not on all hits of the row: the lamp hangs below the arm end with a
	-- gap to the post, so the full-row range would already grow at the lamp and mistake the lamp for the arm.
	local wide = PROBE.ArmFactor * diameter
	local armLow, armHigh = math.huge, -math.huge
	local plus, minus, armX = 0, 0, 0
	local y = bottom + PROBE.Heights[1] * box.Y
	local top = box.Y / 2
	while y <= top do
		local run = runAt(runsOf(scanRow(params, origin, box, y)), postZ)
		if run and run.Hi - run.Lo > wide then
			armLow = math.min(armLow, y)
			armHigh = math.max(armHigh, y)
			plus = math.max(plus, run.Hi - postZ)
			minus = math.max(minus, postZ - run.Lo)
			armX = math.max(armX, xWidth(run))
		end
		y += PROBE.YStep
	end

	local postTop = bottom + PROBE.TopFallback * box.Y
	local arm: { From: Vector3, To: Vector3, Thickness: number }? = nil
	if armLow < math.huge then
		postTop = armLow
		-- Clearly on one side: the other side reaches no further than the post itself.
		local farZ: number? = nil
		if plus > minus and minus <= diameter then
			farZ = postZ + plus
		elseif minus > plus and plus <= diameter then
			farZ = postZ - minus
		end
		if farZ then
			local bandLow = armLow - PROBE.YStep / 2
			local bandHigh = armHigh + PROBE.YStep / 2
			local midY = (bandLow + bandHigh) / 2
			arm = {
				From = Vector3.new(postX, midY, postZ),
				To = Vector3.new(postX, midY, farZ),
				Thickness = math.max(bandHigh - bandLow, armX) + PROBE.Pad,
			}
		end
	end

	return {
		Post = { X = postX, Z = postZ, Diameter = diameter, Top = postTop },
		Arm = arm,
		Base = base,
		Height = box.Y,
	}
end

-- Builds the probe, measures it and records its primary MeshPart (relative to the probe pivot) so verifyPlaced()
-- can map a placed lantern's mesh part back into the measurement frame. The whole body runs in a pcall: whatever
-- throws (build, PivotTo, Parent, measure), the probe model is destroyed and nil is returned, never an error.
local function probe(mesh: string, target: Vector3): Shape?
	local model: Model? = nil
	local ok, result = pcall(function(): Shape?
		local built, builtSize = MeshFactory.build(mesh, target, {
			Anchored = true,
			CanCollide = true,
			CollisionFidelity = Enum.CollisionFidelity.PreciseConvexDecomposition,
			UseTexture = false,
		})
		model = built
		if not built or not builtSize then
			return nil
		end
		built.Name = "PropProbe"
		local pivot = CFrame.new(PROBE.Origin)
		built:PivotTo(pivot)
		for _, d in built:GetDescendants() do
			if d:IsA("BasePart") then
				d.Transparency = 1
				d.CanQuery = true
			end
		end
		built.Parent = Workspace
		-- Let the spatial index pick up the new geometry before casting.
		task.wait()
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Include
		params.FilterDescendantsInstances = { built }
		local shape = measure(params, PROBE.Origin, builtSize)
		local primary = built.PrimaryPart
		if not shape or not primary then
			return nil
		end
		shape.Part = { Name = primary.Name, Size = primary.Size, CFrame = pivot:ToObjectSpace(primary.CFrame) }
		return shape
	end)
	local m = model
	if m then
		m:Destroy()
	end
	if not ok then
		warn("[PropProbe] probe failed " .. mesh .. ": " .. tostring(result))
		return nil
	end
	return result
end

-- Measures the lantern post + arm of `mesh` built at `target` (the same target size the prop uses). Cached per
-- mesh + target; concurrent callers share one measurement. Nil when the asset fails to load or no post is found.
function PropProbe.measureLantern(mesh: string, target: Vector3): Shape?
	local key = mesh .. "|" .. tostring(target)
	local cached = cache[key]
	if cached ~= nil then
		return if cached == false then nil else cached
	end
	local waiters = pending[key]
	if waiters then
		table.insert(waiters, coroutine.running())
		coroutine.yield()
		local done = cache[key]
		return if done then done else nil
	end
	local list: { thread } = {}
	pending[key] = list
	-- probe() catches its own errors; the outer pcall only guarantees waiters are always released.
	local ok, result = pcall(probe, mesh, target)
	local shape: Shape? = if ok then result else nil
	cache[key] = shape or false
	pending[key] = nil
	for _, thread in list do
		task.spawn(thread)
	end
	return shape
end

-- Self-check of a post collider. `colliderCFrame` is the collider's CFrame in the measurement frame (probe pivot,
-- yaw 0). Fails when its axis is more than Probe.Tolerance from the measured post centre in X/Z, or when there is
-- no mesh under the axis near the bottom (empty air under the lamp).
-- NOTE: the spec's "downward ray from above the box" would first hit the arm / lamp top even on the correct post,
-- and the probe is destroyed after measuring; the check uses the measured footprint at the lowest probe height
-- (Shape.Base) instead, which is what an upward ray from below the box would hit within that height.
-- verifyPlaced() feeds this from the PLACED mesh, so it is not a tautology of the placement code.
function PropProbe.verify(shape: Shape, colliderCFrame: CFrame): (boolean, string)
	local p = colliderCFrame.Position
	local post = shape.Post
	local off = Vector2.new(p.X - post.X, p.Z - post.Z).Magnitude
	if off > PROBE.Tolerance then
		return false,
			("lantern collider off the post by %.2f studs (collider %.2f, %.2f; post %.2f, %.2f)"):format(
				off,
				p.X,
				p.Z,
				post.X,
				post.Z
			)
	end
	local slack = PROBE.Step / 2
	for _, cell in shape.Base do
		if math.abs(cell.Z - p.Z) <= slack and p.X >= cell.XMin and p.X <= cell.XMax then
			return true, "ok"
		end
	end
	return false,
		("lantern collider off the post by %.2f studs: no mesh under the axis (collider %.2f, %.2f; post %.2f, %.2f)"):format(
			off,
			p.X,
			p.Z,
			post.X,
			post.Z
		)
end

-- Self-check against the PLACED lantern (reviewer T102): the measurement frame is rebuilt from the placed model's
-- own mesh part (its CFrame and the probe's recorded part offset), not from the pivot the colliders were placed
-- with, so a placed mesh with a different yaw, pivot or size than the probe fails. Then an upward ray from below
-- the placed box at the collider axis must hit the placed mesh within Post.Top of the bottom.
-- NOTE: the placed decor mesh uses Box collision fidelity and CanQuery false (Perf.decor); CanQuery is toggled on
-- for the cast only (no yield in between), and with Box fidelity the ray proves the axis is inside the placed
-- mesh's footprint; the precise "post, not air under the lamp" test is the Base footprint check in verify().
-- The ray is skipped (the frame check still runs) when the model is not under Workspace.
function PropProbe.verifyPlaced(shape: Shape, model: Model, collider: BasePart): (boolean, string)
	local info = shape.Part
	if not info then
		return false, "lantern collider unverified: probe recorded no mesh part"
	end
	local found = model:FindFirstChild(info.Name)
	if not found or not found:IsA("MeshPart") then
		return false, "lantern collider unverified: placed mesh part " .. info.Name .. " missing"
	end
	local part = found :: MeshPart
	local ds = part.Size - info.Size
	if math.max(math.abs(ds.X), math.abs(ds.Y), math.abs(ds.Z)) > PROBE.Tolerance then
		return false,
			("lantern collider off the post: placed mesh size %s differs from probed %s"):format(
				tostring(part.Size),
				tostring(info.Size)
			)
	end
	local frame = part.CFrame * info.CFrame:Inverse()
	local ok, msg = PropProbe.verify(shape, frame:ToObjectSpace(collider.CFrame))
	if not ok then
		return false, msg
	end
	if not model:IsDescendantOf(Workspace) then
		return true, "ok"
	end
	local meshParts: { Instance } = {}
	local queries: { [BasePart]: boolean } = {}
	for _, d in model:GetDescendants() do
		if d:IsA("MeshPart") then
			table.insert(meshParts, d)
			queries[d] = d.CanQuery
			d.CanQuery = true
		end
	end
	local axis = collider.Position
	local bottom = frame * Vector3.new(0, -shape.Height / 2, 0)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = meshParts
	local reach = PROBE.RayMargin + shape.Post.Top + shape.Height / 2
	local castOk, hit = pcall(function(): RaycastResult?
		return Workspace:Raycast(Vector3.new(axis.X, bottom.Y - PROBE.RayMargin, axis.Z), Vector3.new(0, reach, 0), params)
	end)
	for p, q in queries do
		p.CanQuery = q
	end
	if not castOk or not hit then
		local post = frame * Vector3.new(shape.Post.X, 0, shape.Post.Z)
		return false,
			("lantern collider off the post by %.2f studs: no placed mesh under the axis (collider %.2f, %.2f; post %.2f, %.2f)"):format(
				Vector2.new(axis.X - post.X, axis.Z - post.Z).Magnitude,
				axis.X,
				axis.Z,
				post.X,
				post.Z
			)
	end
	return true, "ok"
end

return PropProbe
