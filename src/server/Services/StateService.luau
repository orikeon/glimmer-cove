--!strict
-- Client state view (GDD 12.3, 12.6): services provide keys, StateSync pushes patches, GetState serves the full table.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local Remotes = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Remotes"))
local RateLimit = require(script.Parent.Parent:WaitForChild("RateLimit"))
local DataService = require(script.Parent:WaitForChild("DataService"))

type Provider = (player: Player, profile: { [string]: any }) -> any

local RAW_KEYS: { string } = { "pearls", "shells", "level", "xp", "upgrades", "glims", "tutorial" }

local StateService = {}

local providers: { [string]: Provider } = {}

-- Builds { [key] = value } for the given keys; provider errors are warned and the key is left out.
local function collect(player: Player, profile: { [string]: any }, keys: { string }, warnMissing: boolean): { [string]: any }
	local patch: { [string]: any } = {}
	for _, key in keys do
		local fn = providers[key]
		if not fn then
			if warnMissing then
				warn(`[StateService] no provider for key "{key}"`)
			end
			continue
		end
		local ok, value = pcall(fn, player, profile)
		if ok then
			patch[key] = value
		else
			warn(`[StateService] provider "{key}" failed: {tostring(value)}`)
		end
	end
	return patch
end

local function allKeys(): { string }
	local keys: { string } = {}
	for key in providers do
		table.insert(keys, key)
	end
	return keys
end

local function send(player: Player, patch: { [string]: any })
	if next(patch) == nil or player.Parent ~= Players then
		return
	end
	local ok, err = pcall(function()
		Remotes.event("StateSync"):FireClient(player, patch)
	end)
	if not ok then
		warn(`[StateService] StateSync failed: {tostring(err)}`)
	end
end

function StateService.provide(key: string, fn: Provider)
	if providers[key] then
		warn(`[StateService] provider for "{key}" replaced`)
	end
	providers[key] = fn
end

function StateService.sync(player: Player, ...: string)
	local profile = DataService.get(player)
	if not profile then
		return
	end
	send(player, collect(player, profile, { ... }, true))
end

function StateService.syncAll(player: Player)
	local profile = DataService.get(player)
	if not profile then
		return
	end
	send(player, collect(player, profile, allKeys(), false))
end

function StateService.init()
	for _, key in RAW_KEYS do
		StateService.provide(key, function(_player: Player, profile: { [string]: any }): any
			return profile[key]
		end)
	end
end

function StateService.start()
	Remotes.func("GetState").OnServerInvoke = function(player: Player): { [string]: any }?
		if not RateLimit.check(player, "GetState", Config.Remote.GetStateInterval) then
			return nil
		end
		local profile = DataService.get(player)
		if not profile then
			return nil
		end
		return collect(player, profile, allKeys(), false)
	end
end

return StateService
