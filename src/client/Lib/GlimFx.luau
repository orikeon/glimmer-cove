--!strict
-- Rare-Glim sparkle aura (T156): a looping ParticleEmitter + soft PointLight on a built Glim model, for species whose
-- rarity is switched on in Config.GlimFx.Rarities. Standalone helper (CoveVisuals residents, pets, ...).
-- Emitters run at Rate 0 below Config.GlimFx.MinQuality; one Quality.onChanged subscription (made on first use)
-- updates every live emitter. Live emitters sit in a weak-keyed table and are dropped on cleanup / model Destroying.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Assets = require(Shared:WaitForChild("Assets"))
local GlimInfo = require(Shared:WaitForChild("GlimInfo"))

local GlimBuilder = require(script.Parent:WaitForChild("GlimBuilder"))
local Quality = require(script.Parent:WaitForChild("Quality"))

local G = Config.GlimFx

local GlimFx = {}

-- Live emitter -> its full (quality-on) Rate.
local live: { [ParticleEmitter]: number } = setmetatable({}, { __mode = "k" }) :: any
local subscribed = false

local function qualityOn(): boolean
	return Quality.level() >= G.MinQuality
end

local function refresh()
	local on = qualityOn()
	for emitter, rate in live do
		if emitter.Parent == nil then
			live[emitter] = nil
		else
			emitter.Rate = if on then rate else 0
		end
	end
end

local function subscribe()
	if subscribed then
		return
	end
	subscribed = true
	local _, err = Quality.onChanged(refresh)
	if err then
		warn(string.format(G.WarnWatch, tostring(err)))
	end
end

-- True when the species of `key` has an aura (its rarity is enabled in Config.GlimFx.Rarities).
function GlimFx.enabled(key: string): boolean
	local speciesId = GlimInfo.split(key)
	local species = GlimInfo.species(speciesId)
	return species ~= nil and G.Rarities[species.Rarity] == true
end

-- Adds the aura to `model` (built at `scale`) when `key`'s species has one; returns its cleanup, or nil when not.
-- The cleanup is idempotent and also runs by itself when the model is destroyed.
function GlimFx.attach(model: Model, key: string, scale: number): (() -> ())?
	if typeof(model) ~= "Instance" or type(key) ~= "string" or type(scale) ~= "number" or scale ~= scale then
		return nil
	end
	if scale <= 0 or not GlimFx.enabled(key) then
		return nil
	end
	local part = model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart", true)
	if part == nil then
		return nil
	end
	subscribe()

	local speciesId, variantId = GlimInfo.split(key)
	local _, accent = GlimBuilder.colors(speciesId, variantId)
	local color = accent:Lerp(GlimInfo.rarityColor(speciesId, accent), G.ColorBlend)

	local attachment = Instance.new("Attachment")
	attachment.Name = G.Name

	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = G.Name
	emitter.Color = ColorSequence.new(color)
	emitter.LightEmission = G.LightEmission
	emitter.Size = NumberSequence.new(G.Size * scale, 0)
	emitter.Lifetime = NumberRange.new(G.LifetimeMin * scale, G.LifetimeMax * scale)
	emitter.Speed = NumberRange.new(G.SpeedMin * scale, G.SpeedMax * scale)
	emitter.SpreadAngle = G.Spread
	local texture = Assets.get(G.TextureKey)
	if texture then
		emitter.Texture = texture
	end
	local rate = G.Rate * scale
	emitter.Rate = if qualityOn() then rate else 0
	emitter.Parent = attachment

	local light = Instance.new("PointLight")
	light.Name = G.Name
	light.Color = color
	light.Range = G.LightRange * scale
	light.Brightness = G.LightBrightness
	light.Shadows = false
	light.Parent = attachment

	attachment.Parent = part
	live[emitter] = rate

	local destroying: RBXScriptConnection? = nil
	local done = false
	local function cleanup()
		if done then
			return
		end
		done = true
		live[emitter] = nil
		if destroying then
			destroying:Disconnect()
			destroying = nil
		end
		attachment:Destroy()
	end
	destroying = model.Destroying:Connect(cleanup)
	return cleanup
end

return GlimFx
