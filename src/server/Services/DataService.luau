--!strict
-- Loads, autosaves and saves player profiles (GDD 12.3, 12.9).
-- Failed loads give a temporary profile that is never written.
local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local ProfileTemplate = require(script.Parent.Parent:WaitForChild("ProfileTemplate"))

type Profile = ProfileTemplate.Profile
type Callback = (player: Player, profile: Profile) -> ()

local LOAD_FAILED_TEXT = "Could not load your save. This session will not be saved."

local DataService = {}

local store: DataStore? = nil
local profiles: { [Player]: Profile } = {}
local temporary: { [Player]: boolean } = {} -- never saved
local loading: { [Player]: boolean } = {}
local saving: { [Player]: boolean } = {}
local leavingDone: { [Player]: boolean } = {}
local loadedCallbacks: { Callback } = {}
local leavingCallbacks: { Callback } = {}
local started = false

local function keyFor(player: Player): string
	return "p_" .. tostring(player.UserId)
end

-- Runs fn in pcall up to Config.Data.Retries times with exponential backoff between attempts.
local function withRetry(label: string, fn: () -> any, keepGoing: (() -> boolean)?): (boolean, any)
	local lastErr: any = nil
	for attempt = 1, Config.Data.Retries do
		local ok, result = pcall(fn)
		if ok then
			return true, result
		end
		lastErr = result
		warn(`[DataService] {label} attempt {attempt}/{Config.Data.Retries} failed: {tostring(result)}`)
		if attempt < Config.Data.Retries then
			task.wait(Config.Data.BackoffBase * 2 ^ (attempt - 1))
			if keepGoing and not keepGoing() then
				break
			end
		end
	end
	return false, lastErr
end

local function hasStringKey(t: { [any]: any }): boolean
	for k in t do
		if type(k) == "string" then
			return true
		end
	end
	return false
end

-- Copies missing template keys into target. Recurses only into dictionary-like template tables
-- when the loaded value is also a table; arrays and empty tables are never filled.
local function deepFill(target: { [any]: any }, template: { [any]: any })
	for key, value in template do
		local current = target[key]
		if current == nil then
			target[key] = value -- template tables are fresh per ProfileTemplate.new() call
		elseif type(value) == "table" and type(current) == "table" and hasStringKey(value) then
			deepFill(current, value)
		end
	end
end

local function runCallback(kind: string, cb: Callback, player: Player, profile: Profile)
	local ok, err = pcall(cb, player, profile)
	if not ok then
		warn(`[DataService] {kind} callback error: {tostring(err)}`)
	end
end

local function toast(player: Player, text: string, kind: string)
	local ok, err = pcall(function()
		Remotes.event("Toast"):FireClient(player, { Text = text, Kind = kind })
	end)
	if not ok then
		warn(`[DataService] toast failed: {tostring(err)}`)
	end
end

local function loadProfile(player: Player)
	if profiles[player] or loading[player] then
		return
	end
	loading[player] = true

	local profile: Profile? = nil
	local ds = store
	if ds then
		local key = keyFor(player)
		local ok, result = withRetry(`load {key}`, function()
			return ds:GetAsync(key)
		end, function()
			return player.Parent == Players
		end)
		if ok then
			if result == nil then
				profile = ProfileTemplate.new()
			elseif type(result) == "table" then
				deepFill(result, ProfileTemplate.new())
				profile = result
			else
				-- NOTE: unexpected non-table value; keep it untouched in the store by using a temporary profile.
				warn(`[DataService] {key} holds a {type(result)}, using a temporary profile`)
			end
		end
	end

	loading[player] = nil
	if player.Parent ~= Players then
		return -- left while loading
	end

	local loaded: Profile
	if profile then
		loaded = profile
	else
		loaded = ProfileTemplate.new()
		temporary[player] = true
		toast(player, LOAD_FAILED_TEXT, "bad")
	end

	profiles[player] = loaded
	for _, cb in loadedCallbacks do
		task.spawn(runCallback, "onLoaded", cb, player, loaded)
	end
end

local function saveProfile(player: Player, profile: Profile): boolean
	if temporary[player] then
		return false
	end
	local ds = store
	if not ds then
		return false
	end

	-- One write per player at a time.
	while saving[player] do
		task.wait()
	end
	saving[player] = true

	profile.lastSeen = os.time()
	local key = keyFor(player)
	local ok = withRetry(`save {key}`, function()
		ds:SetAsync(key, profile)
		return nil
	end)

	saving[player] = nil
	return ok
end

local function runLeaving(player: Player, profile: Profile)
	if leavingDone[player] then
		return
	end
	leavingDone[player] = true
	for _, cb in leavingCallbacks do
		runCallback("onLeaving", cb, player, profile)
	end
end

local function onPlayerRemoving(player: Player)
	local profile = profiles[player]
	if profile then
		runLeaving(player, profile)
		saveProfile(player, profile)
	end
	profiles[player] = nil
	temporary[player] = nil
	loading[player] = nil
	leavingDone[player] = nil -- saving[player] is always released by saveProfile itself
end

function DataService.get(player: Player): Profile?
	return profiles[player]
end

function DataService.onLoaded(fn: Callback)
	table.insert(loadedCallbacks, fn)
	for player, profile in profiles do
		task.spawn(runCallback, "onLoaded", fn, player, profile)
	end
end

function DataService.onLeaving(fn: Callback)
	table.insert(leavingCallbacks, fn)
end

-- True when the player's profile is never written (failed load or no DataStore).
function DataService.isTemporary(player: Player): boolean
	return temporary[player] == true
end

-- Yields. Returns true when the profile was written.
function DataService.save(player: Player): boolean
	local profile = profiles[player]
	if not profile then
		return false
	end
	return saveProfile(player, profile)
end

function DataService.init()
	local ok, result = pcall(function()
		return DataStoreService:GetDataStore(Config.Game.DataStore)
	end)
	if ok and result then
		store = result
	else
		warn(`[DataService] no DataStore ({tostring(result)}); every profile is temporary`)
	end
end

function DataService.start()
	if started then
		return
	end
	started = true

	Players.PlayerAdded:Connect(loadProfile)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		task.spawn(loadProfile, player)
	end

	task.spawn(function()
		while true do
			task.wait(Config.Data.AutosaveInterval)
			for player in profiles do
				if not temporary[player] then
					task.spawn(DataService.save, player)
				end
			end
		end
	end)

	game:BindToClose(function()
		local pending = 0
		for player, profile in profiles do
			pending += 1
			task.spawn(function()
				runLeaving(player, profile)
				saveProfile(player, profile)
				pending -= 1
			end)
		end
		local deadline = os.clock() + Config.Data.CloseWaitSeconds
		while pending > 0 and os.clock() < deadline do
			task.wait()
		end
	end)
end

return DataService
