--!strict
-- One-time EDIT-MODE bake: creates MaterialVariants under MaterialService.
-- Run ONCE in Studio (not in play mode) via the Command Bar: paste this whole file, press Enter,
-- then save the place. Rojo must be connected so ReplicatedStorage.Shared.Materials / Assets exist.
-- Must be done BEFORE checking that the ground uses baked variants. Safe to re-run (updates in place).
local MaterialService = game:GetService("MaterialService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local shared = ReplicatedStorage:WaitForChild("Shared")
-- require() caches module results for the whole Studio session, so after Rojo syncs new IDs a plain
-- require still returns the OLD table. Cloning the ModuleScript gives a fresh, uncached copy.
local function freshRequire(name: string): any
	local src = shared:WaitForChild(name) :: ModuleScript
	local copy = src:Clone()
	copy.Parent = nil
	return require(copy)
end

local Materials = freshRequire("Materials")
local Assets = freshRequire("Assets")

local MAPS = {
	{ prop = "ColorMap", suffix = "_color" },
	{ prop = "NormalMap", suffix = "_normal" },
	{ prop = "RoughnessMap", suffix = "_roughness" },
	{ prop = "MetalnessMap", suffix = "_metalness" },
}

local function bakeOne(name: string, def: any)
	local found = MaterialService:FindFirstChild(name)
	local variant: MaterialVariant
	if found and found:IsA("MaterialVariant") then
		variant = found
	else
		if found then
			found:Destroy()
		end
		variant = Instance.new("MaterialVariant")
		variant.Name = name
		variant.Parent = MaterialService
	end
	local base = (Enum.Material :: any)[def.Base]
	local pattern = (Enum.MaterialPattern :: any)[def.Pattern]
	assert(base ~= nil, "invalid Base " .. tostring(def.Base))
	assert(pattern ~= nil, "invalid Pattern " .. tostring(def.Pattern))
	variant.BaseMaterial = base
	variant.StudsPerTile = def.StudsPerTile
	variant.MaterialPattern = pattern
	for _, map in MAPS do
		(variant :: any)[map.prop] = Assets.get(name .. map.suffix) or ""
	end
	print("[bake_materials] " .. name .. " ColorMap = " .. variant.ColorMap)
end

local baked, skipped, failed = 0, 0, 0
for name, def in Materials do
	if not Assets.get(name .. "_color") then
		warn("[bake_materials] skip " .. name .. ": no " .. name .. "_color id in Assets.luau")
		skipped += 1
		continue
	end
	local ok, err = pcall(bakeOne, name, def)
	if ok then
		baked += 1
	else
		failed += 1
		warn("[bake_materials] failed " .. tostring(name) .. ": " .. tostring(err))
	end
end

print(string.format("[bake_materials] baked %d variants, skipped %d, failed %d. Now save the place.", baked, skipped, failed))
