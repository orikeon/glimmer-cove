--!strict
-- Bloom is expensive on mobile / low graphics levels: disable or weaken the server-configured
-- BloomEffect according to the player's graphics quality. Numbers live in Config.Lighting.
-- Started automatically: src/client/Main.client.luau requires every ModuleScript in
-- Controllers/ and calls init() then start() on each.
local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local GraphicsQuality = {}

local started = false
local conns: { RBXScriptConnection } = {}
local boundBloom: BloomEffect? = nil

-- Enum.QualityLevel.Automatic has value -1: treat touch devices as low-end, desktops as full quality.
local function currentLevel(): number
	local value = settings().Rendering.QualityLevel.Value
	if value <= Enum.QualityLevel.Automatic.Value then
		return if UserInputService.TouchEnabled and not UserInputService.MouseEnabled then 1 else 21
	end
	return value
end

local function apply(bloom: BloomEffect)
	local q = Config.Lighting.Quality
	local base = Config.Lighting.Bloom
	local level = currentLevel()
	if level < q.BloomOffBelow then
		bloom.Enabled = false
	elseif level < q.BloomWeakBelow then
		bloom.Enabled = true
		bloom.Intensity = base.Intensity * q.BloomWeakMult
		bloom.Size = math.max(1, math.floor(base.Size * q.BloomWeakMult))
	else
		bloom.Enabled = true
		bloom.Intensity = base.Intensity
		bloom.Size = base.Size
	end
end

local function bind(bloom: BloomEffect)
	if boundBloom == bloom then
		return
	end
	boundBloom = bloom
	apply(bloom)
end

function GraphicsQuality.init() end

function GraphicsQuality.start()
	if started then
		return
	end
	started = true

	local function refresh()
		local bloom = Lighting:FindFirstChildOfClass("BloomEffect")
		if bloom then
			boundBloom = nil
			bind(bloom)
		end
	end

	-- The server creates the BloomEffect; it may replicate after this script starts.
	table.insert(
		conns,
		Lighting.ChildAdded:Connect(function(child: Instance)
			if child:IsA("BloomEffect") then
				bind(child)
			end
		end)
	)
	table.insert(conns, settings().Rendering:GetPropertyChangedSignal("QualityLevel"):Connect(refresh))
	refresh()
end

return GraphicsQuality
