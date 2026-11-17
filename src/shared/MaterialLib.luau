--!strict
-- Looks up MaterialVariants baked into MaterialService (place file) and applies them to parts.
local MaterialService = game:GetService("MaterialService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local MaterialLib = {}

local available: {[string]: Enum.Material} = {}

-- Variants are baked into MaterialService in the place file (see README); never created at runtime.
-- Returns the baked variant's base material, or nil when it is missing.
local function lookup(name: string): Enum.Material?
	local cached = available[name]
	if cached then
		return cached
	end
	local child = MaterialService:FindFirstChild(name)
	if child and child:IsA("MaterialVariant") then
		local ok, base = pcall(function()
			return child.BaseMaterial
		end)
		if ok and base then
			available[name] = base
			return base
		end
	end
	return nil
end

-- Applies the baked variant (tinted Config.Materials.VariantTint) and returns true; otherwise (variant missing or
-- the write failed, with a warning) applies the fallback material / colour and returns false.
function MaterialLib.apply(part: BasePart, name: string, fallbackMaterial: Enum.Material, fallbackColor: Color3): boolean
	local base = lookup(name)
	if base then
		local ok, err = pcall(function()
			part.Material = base
			part.MaterialVariant = name
			part.Color = Config.Materials.VariantTint
		end)
		if ok then
			return true
		end
		warn("[MaterialLib] apply failed for " .. name .. ": " .. tostring(err))
	end
	pcall(function()
		part.Material = fallbackMaterial
		part.MaterialVariant = ""
		part.Color = fallbackColor
	end)
	return false
end

return MaterialLib
