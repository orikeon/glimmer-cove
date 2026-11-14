--!strict
-- Server-only primitive builders for the generated world (GDD 8, 10).
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local MaterialLib = require(Shared:WaitForChild("MaterialLib"))
local Perf = require(Shared:WaitForChild("Perf"))
local ZoneUtil = require(Shared:WaitForChild("ZoneUtil"))

export type Style = { Material: Enum.Material, Color: Color3, Variant: string? }

local ROOT_NAME = "World"

local Geometry = {}

local rootFolder: Folder? = nil

function Geometry.root(): Folder
	local existing = rootFolder
	if existing and existing.Parent then
		return existing
	end
	local found = Workspace:FindFirstChild(ROOT_NAME)
	if found and found:IsA("Folder") then
		rootFolder = found
		return found
	end
	local folder = Instance.new("Folder")
	folder.Name = ROOT_NAME
	folder.Parent = Workspace
	rootFolder = folder
	return folder
end

function Geometry.folder(name: string): Folder
	local root = Geometry.root()
	local found = root:FindFirstChild(name)
	if found and found:IsA("Folder") then
		return found
	end
	local folder = Instance.new("Folder")
	folder.Name = name
	folder.Parent = root
	return folder
end

function Geometry.style(materialName: string, color: Color3, variant: string?): Style
	local ok, material = pcall(function()
		return (Enum.Material :: any)[materialName]
	end)
	local resolved: Enum.Material = Enum.Material.SmoothPlastic
	if ok and typeof(material) == "EnumItem" then
		resolved = material :: any
	else
		warn("[Geometry] unknown material " .. materialName .. ", using SmoothPlastic")
	end
	return { Material = resolved, Color = color, Variant = variant }
end

local function finish(part: BasePart, size: Vector3, cframe: CFrame, style: Style, parent: Instance, collide: boolean?)
	part.Anchored = true
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Size = size
	part.CFrame = cframe
	local variant = style.Variant
	if variant then
		MaterialLib.apply(part, variant, style.Material, style.Color)
	else
		part.Material = style.Material
		part.Color = style.Color
	end
	Perf.decor(part, collide ~= false)
	part.Parent = parent
end

local function make(shape: Enum.PartType, size: Vector3, cframe: CFrame, style: Style, parent: Instance, collide: boolean?): Part
	local part = Instance.new("Part")
	part.Shape = shape
	finish(part, size, cframe, style, parent, collide)
	return part
end

function Geometry.block(size: Vector3, cframe: CFrame, style: Style, parent: Instance, collide: boolean?): Part
	return make(Enum.PartType.Block, size, cframe, style, parent, collide)
end

-- Axis-aligned block between the given bounds (Y from bottom to top).
function Geometry.slab(minX: number, maxX: number, minZ: number, maxZ: number, top: number, bottom: number, style: Style, parent: Instance): Part
	local size = Vector3.new(math.abs(maxX - minX), math.abs(top - bottom), math.abs(maxZ - minZ))
	local center = Vector3.new((minX + maxX) / 2, (top + bottom) / 2, (minZ + maxZ) / 2)
	return Geometry.block(size, CFrame.new(center), style, parent, true)
end

-- Tilted slab whose top face passes through both points (thickness defaults to Config.World.RampThickness).
function Geometry.ramp(from: Vector3, to: Vector3, width: number, style: Style, parent: Instance, thickness: number?): Part
	local depth = thickness or Config.World.RampThickness
	local size = Vector3.new(width, depth, (to - from).Magnitude)
	local cframe = CFrame.lookAt((from + to) / 2, to) * CFrame.new(0, -depth / 2, 0)
	return Geometry.block(size, cframe, style, parent, true)
end

-- Zone floor slab tilted along one axis (T59): its top is topAtMin at the min edge of `axis` ("X" or "Z")
-- and topAtMax at the max edge, and its top face projects exactly onto the X/Z bounds, so coplanar
-- neighbours meet without a gap. It is at least as thick as needed for its bottom to reach `bottom` at
-- the high end (no gap shows underneath; the low end sinks into the sea floor).
function Geometry.tiltedSlab(
	minX: number,
	maxX: number,
	minZ: number,
	maxZ: number,
	axis: string,
	topAtMin: number,
	topAtMax: number,
	bottom: number,
	style: Style,
	parent: Instance
): Part
	local cx, cz = (minX + maxX) / 2, (minZ + maxZ) / 2
	local from, to, width
	if axis == "X" then
		from = Vector3.new(math.min(minX, maxX), topAtMin, cz)
		to = Vector3.new(math.max(minX, maxX), topAtMax, cz)
		width = math.abs(maxZ - minZ)
	else
		from = Vector3.new(cx, topAtMin, math.min(minZ, maxZ))
		to = Vector3.new(cx, topAtMax, math.max(minZ, maxZ))
		width = math.abs(maxX - minX)
	end
	local thickness = math.max(math.max(topAtMin, topAtMax) - bottom, Config.World.RampThickness)
	return Geometry.ramp(from, to, width, style, parent, thickness)
end

local function wedge(size: Vector3, cframe: CFrame, style: Style, parent: Instance): WedgePart
	local part = Instance.new("WedgePart")
	finish(part, size, cframe, style, parent, true)
	return part
end

-- Solid ramp whose two ends are level across the width (T62): one WedgePart whose sloped face passes
-- through both end lines, whose bottom is horizontal at the lower end height and whose vertical face
-- stands under the higher end. Roblox wedge convention (as in Geometry.triangle): vertical face at local
-- +Z, slope rising from the bottom edge at local -Z. With rise <= SeamEpsilon it is a level RampThickness block.
function Geometry.wedgeRamp(from: Vector3, to: Vector3, width: number, style: Style, parent: Instance): BasePart
	local low, high = from, to
	if to.Y < from.Y then
		low, high = to, from
	end
	local rise = high.Y - low.Y
	local flat = Vector3.new(high.X - low.X, 0, high.Z - low.Z)
	local run = flat.Magnitude
	if rise <= Config.World.SeamEpsilon or run <= Config.World.SeamEpsilon then
		-- NOTE: a ramp with no horizontal run cannot be a wedge (it would be a wall); ZoneUtil.pieceCorners
		-- already rejects such pieces, so this branch only guards against a degenerate CFrame.
		return Geometry.ramp(from, to, width, style, parent)
	end
	local dir = flat / run
	local mid = (low + high) / 2
	local centre = Vector3.new(mid.X, low.Y + rise / 2, mid.Z)
	return wedge(Vector3.new(width, rise, run), CFrame.lookAt(centre, centre - dir), style, parent)
end

-- Axis-aligned solid block from Config.World.SeaFloor.Top up to `top` over the rectangle (T62).
-- Builds nothing and returns nil when that height is within Config.World.FillInset.
function Geometry.fill(minX: number, maxX: number, minZ: number, maxZ: number, top: number, style: Style, parent: Instance): Part?
	local bottom = Config.World.SeaFloor.Top
	if top - bottom <= Config.World.FillInset then
		return nil
	end
	return Geometry.slab(minX, maxX, minZ, maxZ, top, bottom, style, parent)
end

-- Upright block from Config.World.SeaFloor.Top up to `top` under the horizontal segment a-b (Y ignored),
-- `width` wide across it (T68): the vertical-sided base under one strip of a twisted ramp, so nothing leaves
-- the piece footprint or goes below the sea floor. Builds nothing and returns nil when that height is
-- within Config.World.FillInset or the segment / width has no length.
function Geometry.column(a: Vector3, b: Vector3, width: number, top: number, style: Style, parent: Instance): Part?
	local W = Config.World
	local bottom = W.SeaFloor.Top
	local height = top - bottom
	local run = Vector3.new(b.X - a.X, 0, b.Z - a.Z)
	local length = run.Magnitude
	if height <= W.FillInset or length <= W.SeamEpsilon or width <= W.SeamEpsilon then
		return nil
	end
	local centre = Vector3.new((a.X + b.X) / 2, bottom + height / 2, (a.Z + b.Z) / 2)
	return Geometry.block(Vector3.new(width, height, length), CFrame.lookAt(centre, centre + run), style, parent, true)
end

-- Solid triangle whose upper face is exactly the triangle a-b-c (two WedgeParts, `thickness` below it).
-- Used where a ramp joins a tilted slab edge, so its two ends are not parallel (a twisted quad).
function Geometry.triangle(a: Vector3, b: Vector3, c: Vector3, thickness: number, style: Style, parent: Instance): { BasePart }
	local ab, ac, bc = b - a, c - a, c - b
	local abd, acd, bcd = ab:Dot(ab), ac:Dot(ac), bc:Dot(bc)
	-- Reorder so b-c is the longest edge; a is then the apex above it.
	if abd > acd and abd > bcd then
		c, a = a, c
	elseif acd > bcd and acd > abd then
		a, b = b, a
	end
	ab, ac, bc = b - a, c - a, c - b
	local right = ac:Cross(ab).Unit
	local up = bc:Cross(right).Unit
	local back = bc.Unit
	local height = math.abs(ab:Dot(up))
	-- Each wedge is centred on the triangle plane along `right`; sink it by half its thickness along the
	-- upward normal so its top face lies in the plane.
	local normal = if right.Y >= 0 then right else -right
	local sink = -normal * (thickness / 2)
	local first = wedge(
		Vector3.new(thickness, height, math.abs(ab:Dot(back))),
		CFrame.fromMatrix((a + b) / 2 + sink, right, up, back),
		style,
		parent
	)
	local second = wedge(
		Vector3.new(thickness, height, math.abs(ac:Dot(back))),
		CFrame.fromMatrix((a + c) / 2 + sink, -right, up, -back),
		style,
		parent
	)
	return { first, second }
end

-- Quad a-b-c-d (corners in order around the edge) as two flush triangles; works for twisted quads.
function Geometry.quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, thickness: number, style: Style, parent: Instance): { BasePart }
	local parts = Geometry.triangle(a, b, c, thickness, style, parent)
	for _, part in Geometry.triangle(a, c, d, thickness, style, parent) do
		table.insert(parts, part)
	end
	return parts
end

-- Floor height of a zone at X/Z (tilted slabs, T59). Shared implementation: ZoneUtil.floorY.
function Geometry.floorY(zoneId: string, x: number, z: number): number
	return ZoneUtil.floorY(zoneId, x, z)
end

-- Vertical cylinder centred on `center`.
function Geometry.cylinder(center: Vector3, height: number, diameter: number, style: Style, parent: Instance, collide: boolean?): Part
	local size = Vector3.new(height, diameter, diameter)
	local cframe = CFrame.new(center) * CFrame.Angles(0, 0, math.rad(90))
	return make(Enum.PartType.Cylinder, size, cframe, style, parent, collide)
end

local function isUniform(size: Vector3): boolean
	return math.abs(size.X - size.Y) < 1e-3 and math.abs(size.Y - size.Z) < 1e-3
end

-- Ellipsoid centred on `center` (optionally rotated by `rotation`).
-- NOTE: Roblox forces Ball-shaped Parts to a uniform Size, so a stretched ball (e.g. a 7x4x6 rock) is a
-- Block Part with a Sphere SpecialMesh filling its Size; it renders as the ellipsoid and collides as its box.
function Geometry.ball(center: Vector3, size: Vector3, style: Style, parent: Instance, collide: boolean?, rotation: CFrame?): Part
	local cframe = CFrame.new(center) * (rotation or CFrame.identity)
	if isUniform(size) then
		return make(Enum.PartType.Ball, size, cframe, style, parent, collide)
	end
	local part = make(Enum.PartType.Block, size, cframe, style, parent, collide)
	local mesh = Instance.new("SpecialMesh")
	mesh.MeshType = Enum.MeshType.Sphere
	mesh.Parent = part
	return part
end

return Geometry
