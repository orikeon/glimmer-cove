--!strict
-- Global lighting and post effects (GDD 10). Every value comes from Config.Lighting.
-- ClockTime is driven per client by TideController; Technology is left at the place default.
local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local L = Config.Lighting

local LightingService = {}

local function ensureAtmosphere(): Atmosphere
	local existing = Lighting:FindFirstChildOfClass("Atmosphere")
	if existing then
		return existing
	end
	local atmosphere = Instance.new("Atmosphere")
	local a = L.Atmosphere
	atmosphere.Density = a.Density
	atmosphere.Offset = a.Offset
	atmosphere.Color = a.Color
	atmosphere.Decay = a.Decay
	atmosphere.Glare = a.Glare
	atmosphere.Haze = a.Haze
	atmosphere.Parent = Lighting
	return atmosphere
end

-- T127 Studio-only live tuning: mirror the Atmosphere numbers onto Workspace attributes and push any attribute
-- edit back into the Atmosphere. Atmosphere replicates, so a server-side edit reaches every client.
-- Never called on a live server (guarded by RunService:IsStudio() in init).
local function bindAtmosTuneHook(atmosphere: Atmosphere)
	local attrs = L.AtmosTuneAttrs
	local props: { [string]: string } = {
		Density = attrs.Density,
		Offset = attrs.Offset,
		Haze = attrs.Haze,
		Glare = attrs.Glare,
	}
	for prop, attrName in props do
		local current = (atmosphere :: any)[prop]
		workspace:SetAttribute(attrName, current)
		workspace:GetAttributeChangedSignal(attrName):Connect(function()
			local value = workspace:GetAttribute(attrName)
			if typeof(value) ~= "number" or value ~= value then
				warn(`[LightingService] {attrName} must be a number, ignored`)
				return
			end
			local ok, err = pcall(function()
				(atmosphere :: any)[prop] = value
			end)
			if not ok then
				warn(`[LightingService] could not apply {attrName}={value}: {err}`)
			end
		end)
	end
end

-- Terrain Clouds layer for the horizon (T94). Finds an existing Clouds first; skipped entirely when disabled.
local function ensureClouds(): Clouds?
	local c = L.Clouds
	if not c.Enabled then
		return nil
	end
	local terrain = workspace.Terrain
	local existing = terrain:FindFirstChildOfClass("Clouds")
	if existing then
		return existing
	end
	local clouds = Instance.new("Clouds")
	clouds.Cover = c.Cover
	clouds.Density = c.Density
	clouds.Color = c.Color
	clouds.Parent = terrain
	return clouds
end

local function ensureBloom(): BloomEffect
	local existing = Lighting:FindFirstChild("Bloom")
	if existing and existing:IsA("BloomEffect") then
		return existing
	end
	local bloom = Instance.new("BloomEffect")
	bloom.Name = "Bloom"
	bloom.Intensity = L.Bloom.Intensity
	bloom.Size = L.Bloom.Size
	bloom.Threshold = L.Bloom.Threshold
	bloom.Parent = Lighting
	return bloom
end

local function ensureGrade(): ColorCorrectionEffect
	local existing = Lighting:FindFirstChild("Grade")
	if existing and existing:IsA("ColorCorrectionEffect") then
		return existing
	end
	local grade = Instance.new("ColorCorrectionEffect")
	grade.Name = "Grade"
	grade.Saturation = L.Grade.Saturation
	grade.Contrast = L.Grade.Contrast
	grade.TintColor = L.Grade.Tint
	grade.Parent = Lighting
	return grade
end

function LightingService.init()
	Lighting.Brightness = L.Brightness
	Lighting.Ambient = L.Ambient
	Lighting.OutdoorAmbient = L.OutdoorAmbient
	Lighting.ColorShift_Top = L.ColorShiftTop
	Lighting.EnvironmentDiffuseScale = L.EnvironmentDiffuseScale
	Lighting.EnvironmentSpecularScale = L.EnvironmentSpecularScale
	Lighting.GlobalShadows = true
	Lighting.ShadowSoftness = L.ShadowSoftness
	Lighting.ExposureCompensation = L.Exposure

	local atmosphere = ensureAtmosphere()
	if RunService:IsStudio() then
		bindAtmosTuneHook(atmosphere)
	end
	ensureClouds()
	ensureBloom()
	ensureGrade()
end

return LightingService
