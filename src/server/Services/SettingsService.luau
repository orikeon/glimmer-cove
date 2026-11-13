--!strict
-- Player settings (T54): the two volume sliders (profile.Settings.Master / .Ambience, 0..1).
-- SetVolume(master, ambience) stores them; the "settings" state key sends the saved values to the client,
-- which applies them once when its state arrives. The values only affect the player's own audio.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local RateLimit = require(script.Parent.Parent:WaitForChild("RateLimit"))
local DataService = require(script.Parent:WaitForChild("DataService"))
local StateService = require(script.Parent:WaitForChild("StateService"))

type Profile = { [string]: any }

local S = Config.Settings
local STATE_KEY = "settings"
local RATE_KEY = "SetVolume"
local ARG_COUNT = 2

local SettingsService = {}

local function finite(v: any): boolean
	return typeof(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

-- Valid saved value or the default (old or damaged profiles).
local function stored(v: any): number
	if finite(v) then
		return math.clamp(v, 0, 1)
	end
	return S.Default
end

local function round(v: number): number
	return math.clamp(math.floor(v / S.SaveStep + 0.5) * S.SaveStep, 0, 1)
end

local function settingsOf(profile: Profile): { [string]: any }
	local settings = profile.Settings
	if type(settings) ~= "table" then
		settings = { Master = S.Default, Ambience = S.Default }
		profile.Settings = settings
	end
	return settings
end

local function onSetVolume(player: Player, ...: any)
	if select("#", ...) ~= ARG_COUNT then
		return
	end
	local master, ambience = ...
	if not finite(master) or not finite(ambience) then
		return
	end
	if master < 0 or master > 1 or ambience < 0 or ambience > 1 then
		return
	end
	if not RateLimit.check(player, RATE_KEY, S.RateInterval) then
		return
	end
	local profile = DataService.get(player)
	if not profile then
		return
	end
	local settings = settingsOf(profile)
	settings.Master = round(master)
	settings.Ambience = round(ambience)
	-- No sync back: the client already shows these values and applies the saved ones only once on join.
end

function SettingsService.init()
	StateService.provide(STATE_KEY, function(_player: Player, profile: Profile): any
		local settings = profile.Settings
		local t = if type(settings) == "table" then settings else {}
		return { Master = stored(t.Master), Ambience = stored(t.Ambience) }
	end)
end

function SettingsService.start()
	Remotes.event("SetVolume").OnServerEvent:Connect(onSetVolume)
end

return SettingsService
