--!strict
local AssetService = game:GetService("AssetService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Assets = require(Shared:WaitForChild("Assets"))

local MeshFactory = {}

-- false = creation failed (cached failure); MeshPart = ready template
local templates: { [string]: MeshPart | false } = {}

local function getTemplate(assetName: string, size: Vector3): MeshPart?
	local cached = templates[assetName]
	if cached ~= nil then
		return if cached then cached else nil
	end

	local id = Assets.get(assetName)
	if id == nil then
		return nil -- not cached: the id may be filled in later
	end

	local ok, result = pcall(function()
		-- Fidelity is write-protected after creation: pass it in the options table.
		return AssetService:CreateMeshPartAsync(Content.fromUri(id), {
			CollisionFidelity = Enum.CollisionFidelity.Box,
			RenderFidelity = Enum.RenderFidelity.Automatic,
		})
	end)
	if not ok or typeof(result) ~= "Instance" or not result:IsA("MeshPart") then
		templates[assetName] = false
		return nil
	end

	local template = result :: MeshPart
	pcall(function()
		template.Size = size
	end)
	templates[assetName] = template
	return template
end

function MeshFactory.init() end

function MeshFactory.start() end

function MeshFactory.make(assetName: string, size: Vector3, fallback: () -> BasePart): BasePart
	local template = getTemplate(assetName, size)
	if template then
		local clone = template:Clone()
		local ok, err = pcall(function()
			clone.Size = size
		end)
		if not ok then
			warn("[MeshFactory] size failed " .. assetName .. ": " .. tostring(err))
			clone:Destroy()
			return fallback()
		end
		return clone
	end
	return fallback()
end

return MeshFactory
