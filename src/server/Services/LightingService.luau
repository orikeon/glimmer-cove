--!strict
-- Global lighting and post effects (GDD 10). Every value comes from Config.Lighting.
-- ClockTime is driven per client by TideController; Technology is left at the place default.
local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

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
	ensureBloom()
	ensureGrade()
end

return LightingService
