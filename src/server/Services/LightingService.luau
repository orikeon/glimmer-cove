--!strict
-- Global lighting and post effects (GDD 10). Every value comes from Config.Lighting.
-- ClockTime is driven per client by TideController; Technology is left at the place default.
local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local L = Config.Lighting

local LightingService = {}

-- Reuses the place file's Atmosphere (never adds a second one) but always overwrites it with Config (T128).
local function ensureAtmosphere(): Atmosphere
	local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere")
	local isNew = atmosphere == nil
	local target: Atmosphere = atmosphere or Instance.new("Atmosphere")
	local a = L.Atmosphere
	target.Density = a.Density
	target.Offset = a.Offset
	target.Color = a.Color
	target.Decay = a.Decay
	target.Glare = a.Glare
	target.Haze = a.Haze
	if isNew then
		target.Parent = Lighting
	end
	return target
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

	ensureAtmosphere()
	ensureClouds()
	ensureBloom()
	ensureGrade()
end

return LightingService
