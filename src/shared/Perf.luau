--!strict
-- Cheap-world helpers: apply anchoring/collision/touch/query/shadow settings to decorative parts.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local Perf = {}

local function tune(part: BasePart, collide: boolean, shadowOverride: boolean?)
	part.Anchored = true
	part.CanCollide = collide
	part.CanTouch = false
	part.CanQuery = collide -- solid decor stays raycastable (camera/ground checks); pure visuals are not
	local extent = math.max(part.Size.X, part.Size.Y, part.Size.Z)
	if shadowOverride ~= nil then
		part.CastShadow = shadowOverride
	else
		part.CastShadow = extent > Config.Perf.ShadowMaxExtent -- small decor casts no shadow
	end
	-- NOTE: MeshPart Collision/RenderFidelity are write-protected after creation; MeshFactory sets them at creation.
end

-- Applies to `inst` and all BaseParts below it. collide=false for things the player never touches.
function Perf.decor(inst: Instance, collide: boolean, shadowOverride: boolean?)
	if inst:IsA("BasePart") then
		tune(inst, collide, shadowOverride)
	end
	for _, d in inst:GetDescendants() do
		if d:IsA("BasePart") then
			tune(d, collide, shadowOverride)
		end
	end
end

return Perf
