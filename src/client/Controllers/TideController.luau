--!strict
-- Client water plane, day/night and colour grade (GDD 3.1, 8, 10).
-- The sea is a local Part (never a server Part); its top face follows WorldClock.tide().Level.
local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Signal = require(Shared:WaitForChild("Signal"))
local WorldClock = require(Shared:WaitForChild("WorldClock"))
local WorldMods = require(Shared:WaitForChild("WorldMods"))

local W = Config.Water
local L = Config.Lighting

local TideController = {}

TideController.phaseChanged = Signal.new()
TideController.nightChanged = Signal.new()

local sea: Part? = nil
local bloom: BloomEffect? = nil
local grade: ColorCorrectionEffect? = nil

local underwater = false
local lastPhase: WorldClock.TidePhase? = nil
local lastNight: boolean? = nil
local waterColor: Color3 = W.Color
local elapsed = 0
-- Reused every update (WorldClock.tideInto) so the throttled Heartbeat allocates no tide table.
local tide: WorldClock.TideState = WorldClock.tide()
local seaLevel = tide.Level

function TideController.isUnderwater(): boolean
	return underwater
end

local function blendNumber(current: number, target: number, alpha: number): number
	return current + (target - current) * alpha
end

local function findEffects()
	local b = Lighting:WaitForChild("Bloom", W.EffectWait)
	if b and b:IsA("BloomEffect") then
		bloom = b
	else
		warn("[TideController] Lighting.Bloom not found")
	end
	local g = Lighting:WaitForChild("Grade", W.EffectWait)
	if g and g:IsA("ColorCorrectionEffect") then
		grade = g
	else
		warn("[TideController] Lighting.Grade not found")
	end
end

local function createSea(): Part
	local part = Instance.new("Part")
	part.Name = "Sea"
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.CastShadow = false
	part.Material = Enum.Material.SmoothPlastic
	part.Color = W.Color
	part.Transparency = W.Transparency
	part.Size = W.Size
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	seaLevel = WorldClock.tideInto(tide).Level
	part.CFrame = CFrame.new(0, seaLevel - W.Size.Y / 2, 0)
	part.Parent = workspace
	return part
end

local function update(dt: number)
	local part = sea
	if part == nil then
		return
	end

	WorldClock.tideInto(tide)
	local night = WorldClock.isNight()
	local alpha = math.clamp(W.BlendSpeed * dt, 0, 1)

	-- The level is constant through Low / High: move the sea only when it changed.
	if tide.Level ~= seaLevel then
		seaLevel = tide.Level
		part.CFrame = CFrame.new(0, seaLevel - W.Size.Y / 2, 0)
	end
	Lighting.ClockTime = WorldClock.clockTime()

	-- Lerp towards an equal colour returns it unchanged, so skip once the blend has arrived.
	local targetColor = if night then W.NightColor else W.Color
	if waterColor ~= targetColor then
		waterColor = waterColor:Lerp(targetColor, alpha)
		part.Color = waterColor
	end

	local b = bloom
	if b then
		b.Intensity = blendNumber(b.Intensity, if night then L.Bloom.NightIntensity else L.Bloom.Intensity, alpha)
	end

	local camera = workspace.CurrentCamera
	underwater = camera ~= nil and camera.CFrame.Position.Y < tide.Level

	local g = grade
	if g then
		local tint: Color3
		if underwater then
			tint = L.Grade.UnderwaterTint
		elseif WorldMods.glowActive() then
			tint = L.Grade.GlowTint
		else
			tint = L.Grade.Tint
		end
		if g.TintColor ~= tint then
			g.TintColor = tint
		end
	end

	-- First update records the state silently; later updates fire only on change.
	if lastPhase ~= nil and tide.Phase ~= lastPhase then
		-- Listeners get their own snapshot: `tide` is overwritten on the next update.
		TideController.phaseChanged:Fire(table.clone(tide))
	end
	lastPhase = tide.Phase

	if lastNight ~= nil and night ~= lastNight then
		TideController.nightChanged:Fire(night)
	end
	lastNight = night
end

function TideController.start()
	if sea ~= nil then
		return
	end
	sea = createSea()

	-- Effects replicate from the server; look them up once without blocking the water.
	task.spawn(findEffects)

	-- Lives as long as the client (start() runs once), so the connection is never disconnected.
	RunService.Heartbeat:Connect(function(step: number)
		elapsed += step
		if elapsed < W.UpdateInterval then
			return
		end
		local dt = elapsed
		elapsed = 0
		update(dt)
	end)
end

return TideController
