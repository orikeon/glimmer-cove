--!strict
local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local LightingService = {}

local function getOrCreate(className: string): Instance
	local existing = Lighting:FindFirstChild(className)
	if existing and existing:IsA(className) then
		return existing
	end
	local inst = Instance.new(className)
	inst.Name = className
	inst.Parent = Lighting
	return inst
end

function LightingService.init()
	local cfg = Config.Lighting

	local l = cfg.Lighting
	Lighting.ClockTime = l.ClockTime
	Lighting.Brightness = l.Brightness
	Lighting.ExposureCompensation = l.ExposureCompensation
	Lighting.Ambient = l.Ambient
	Lighting.OutdoorAmbient = l.OutdoorAmbient
	Lighting.EnvironmentDiffuseScale = l.EnvironmentDiffuseScale
	Lighting.EnvironmentSpecularScale = l.EnvironmentSpecularScale
	Lighting.GlobalShadows = l.GlobalShadows

	local a = cfg.Atmosphere
	local atmosphere = getOrCreate("Atmosphere") :: Atmosphere
	atmosphere.Density = a.Density
	atmosphere.Offset = a.Offset
	atmosphere.Color = a.Color
	atmosphere.Decay = a.Decay
	atmosphere.Glare = a.Glare
	atmosphere.Haze = a.Haze

	local b = cfg.Bloom
	local bloom = getOrCreate("BloomEffect") :: BloomEffect
	bloom.Intensity = b.Intensity
	bloom.Size = b.Size
	bloom.Threshold = b.Threshold

	local c = cfg.ColorCorrection
	local cc = getOrCreate("ColorCorrectionEffect") :: ColorCorrectionEffect
	cc.Saturation = c.Saturation
	cc.Contrast = c.Contrast
	cc.TintColor = c.TintColor

	local s = cfg.SunRays
	local sun = getOrCreate("SunRaysEffect") :: SunRaysEffect
	sun.Intensity = s.Intensity
	sun.Spread = s.Spread

	-- NOTE: Workspace.FallenPartsDestroyHeight is write-protected at runtime; set via $properties in default.project.json.
end

function LightingService.start() end

return LightingService
