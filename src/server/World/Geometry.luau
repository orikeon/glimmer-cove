--!strict
-- Server-only primitive builders for the generated world (GDD 8, 10).
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local MaterialLib = require(Shared:WaitForChild("MaterialLib"))
local Perf = require(Shared:WaitForChild("Perf"))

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

local function make(shape: Enum.PartType, size: Vector3, cframe: CFrame, style: Style, parent: Instance, collide: boolean?): Part
	local part = Instance.new("Part")
	part.Shape = shape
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

-- Tilted slab whose top face passes through both points.
function Geometry.ramp(from: Vector3, to: Vector3, width: number, style: Style, parent: Instance): Part
	local thickness = Config.World.RampThickness
	local size = Vector3.new(width, thickness, (to - from).Magnitude)
	local cframe = CFrame.lookAt((from + to) / 2, to) * CFrame.new(0, -thickness / 2, 0)
	return Geometry.block(size, cframe, style, parent, true)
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
