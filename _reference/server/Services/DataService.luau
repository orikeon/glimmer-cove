--!strict
local Players = game:GetService("Players")
local DataStoreService = game:GetService("DataStoreService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

export type DailyState = {
	lastClaimDay: number,
	streak: number,
	questDay: number,
	progress: { [string]: number },
	claimed: { [string]: boolean },
}

export type Profile = {
	v: number,
	sparks: number,
	lifetime: number,
	golden: number,
	upgrades: { [string]: number },
	zones: { number },
	tutorialDone: boolean,
	rebirths: number,
	collection: { [string]: number },
	sets: { number },
	daily: DailyState,
	purchases: { [string]: number }, -- processed developer-product PurchaseIds -> unix time
	boostUntil: number, -- TankBoost end (workspace:GetServerTimeNow() scale); 0 = none
	noSave: boolean?,
}

type Callback = (player: Player, profile: Profile) -> ()

local SCHEMA_VERSION = 2

local DataService = {}

local store: DataStore? = nil
local profiles: { [Player]: Profile } = {}
local loading: { [Player]: boolean } = {}
local saving: { [Player]: boolean } = {}
local callbacks: { Callback } = {}
local started = false

local function isRetryable(err: any): boolean
	local message = string.lower(tostring(err))
	if string.find(message, "studioaccesstoapisnotallowed", 1, true) or string.find(message, "studio access to apis is not allowed", 1, true) then
		return false
	end
	local code = string.match(message, "^%s*(%d+)")
	if code and Config.Data.TransientCodes[code] then
		return true
	end
	for _, marker in Config.Data.TransientMarkers do
		if string.find(message, marker, 1, true) then
			return true
		end
	end
	return false
end

local function keyFor(userId: number): string
	return "u_" .. tostring(userId)
end

local function getStore(): DataStore?
	if store then
		return store
	end
	local ok, result = pcall(function()
		return DataStoreService:GetDataStore(Config.Data.StoreName)
	end)
	if ok and result then
		store = result
		return store
	end
	warn(string.format("[DataService] GetDataStore failed: %s", tostring(result)))
	return nil
end

local function defaultProfile(): Profile
	local upgrades: { [string]: number } = {}
	for _, id in Config.Upgrades.Order do
		upgrades[id] = 0
	end
	return {
		v = SCHEMA_VERSION,
		sparks = 0,
		lifetime = 0,
		golden = 0,
		upgrades = upgrades,
		zones = { 1 },
		tutorialDone = false,
		rebirths = 0,
		collection = {} :: { [string]: number },
		sets = {} :: { number },
		daily = {
			lastClaimDay = 0,
			streak = 0,
			questDay = 0,
			progress = {} :: { [string]: number },
			claimed = {} :: { [string]: boolean },
		},
		purchases = {} :: { [string]: number },
		boostUntil = 0,
	}
end

local function cleanNumber(value: any, default: number): number
	if type(value) == "number" and value == value and value >= 0 and value < math.huge then
		return value
	end
	return default
end

-- Fill missing keys with defaults, drop unknown upgrade ids, sanitize values.
local function reconcile(raw: any): Profile
	local profile = defaultProfile()
	if type(raw) ~= "table" then
		return profile
	end

	profile.sparks = cleanNumber(raw.sparks, 0)
	profile.lifetime = cleanNumber(raw.lifetime, 0)
	profile.golden = cleanNumber(raw.golden, 0)
	if type(raw.tutorialDone) == "boolean" then
		profile.tutorialDone = raw.tutorialDone
	end

	if type(raw.upgrades) == "table" then
		for _, id in Config.Upgrades.Order do
			local level = cleanNumber(raw.upgrades[id], 0)
			profile.upgrades[id] = math.clamp(math.floor(level), 0, Config.Upgrades.MaxLevel)
		end
	end

	if type(raw.zones) == "table" then
		local valid: { [number]: boolean } = { [1] = true }
		for _, zoneId in raw.zones do
			if type(zoneId) == "number" and Config.Zones[zoneId] ~= nil and zoneId == math.floor(zoneId) then
				valid[zoneId] = true
			end
		end
		local zones: { number } = {}
		for zoneId in valid do
			table.insert(zones, zoneId)
		end
		table.sort(zones)
		profile.zones = zones
	end

	profile.rebirths = math.clamp(math.floor(cleanNumber(raw.rebirths, 0)), 0, Config.Rebirth.MaxRebirths)

	if type(raw.collection) == "table" then
		for _, rare in Config.ShardLog.Types do
			local count = raw.collection[rare.Id]
			if count ~= nil then
				local n = math.floor(cleanNumber(count, 0))
				if n > 0 then
					profile.collection[rare.Id] = n
				end
			end
		end
	end

	if type(raw.sets) == "table" then
		local seen: { [number]: boolean } = {}
		for _, zoneId in raw.sets do
			if type(zoneId) == "number" and zoneId == math.floor(zoneId) and Config.Zones[zoneId] ~= nil and not seen[zoneId] then
				seen[zoneId] = true
				table.insert(profile.sets, zoneId)
			end
		end
		table.sort(profile.sets)
	end

	if type(raw.daily) == "table" then
		local d = raw.daily
		profile.daily.lastClaimDay = math.floor(cleanNumber(d.lastClaimDay, 0))
		profile.daily.streak = math.floor(cleanNumber(d.streak, 0))
		profile.daily.questDay = math.floor(cleanNumber(d.questDay, 0))
		local rawProgress = if type(d.progress) == "table" then d.progress else {}
		local rawClaimed = if type(d.claimed) == "table" then d.claimed else {}
		for _, quest in Config.Daily.Quests do
			profile.daily.progress[quest.Id] = math.floor(cleanNumber(rawProgress[quest.Id], 0))
			profile.daily.claimed[quest.Id] = rawClaimed[quest.Id] == true
		end
	end

	profile.boostUntil = cleanNumber(raw.boostUntil, 0)
	if type(raw.purchases) == "table" then
		for id, at in raw.purchases do
			if type(id) == "string" then
				profile.purchases[id] = cleanNumber(at, 0)
			end
		end
	end

	return profile
end

-- Builds a plain table for storage (no runtime-only flags).
local function serialize(profile: Profile): { [string]: any }
	local upgrades: { [string]: number } = {}
	for id, level in profile.upgrades do
		upgrades[id] = level
	end
	return {
		v = profile.v,
		sparks = profile.sparks,
		lifetime = profile.lifetime,
		golden = profile.golden,
		upgrades = upgrades,
		zones = table.clone(profile.zones),
		tutorialDone = profile.tutorialDone,
		rebirths = profile.rebirths,
		collection = table.clone(profile.collection),
		sets = table.clone(profile.sets),
		daily = {
			lastClaimDay = profile.daily.lastClaimDay,
			streak = profile.daily.streak,
			questDay = profile.daily.questDay,
			progress = table.clone(profile.daily.progress),
			claimed = table.clone(profile.daily.claimed),
		},
		purchases = table.clone(profile.purchases),
		boostUntil = profile.boostUntil,
	}
end

local function fireLoaded(player: Player, profile: Profile)
	for _, cb in callbacks do
		task.spawn(function()
			local ok, err = pcall(cb, player, profile)
			if not ok then
				warn(string.format("[DataService] onLoaded callback error: %s", tostring(err)))
			end
		end)
	end
end

local function loadProfile(player: Player)
	if profiles[player] or loading[player] then
		return
	end
	loading[player] = true

	local profile: Profile? = nil
	local key = keyFor(player.UserId)
	local ds = getStore()

	if ds then
		local maxAttempts = math.min(Config.Data.Retries, Config.Data.LoadMaxAttempts)
		local budgetEnd = os.clock() + math.min(Config.Spawn.DataWaitTimeout, Config.Data.LoadBudgetSeconds)
		for attempt = 1, maxAttempts do
			local ok, result = pcall(function()
				return ds:GetAsync(key)
			end)
			if ok then
				profile = reconcile(result)
				break
			end
			if not isRetryable(result) then
				warn(string.format("[DataService] data store unavailable for %s (%s); using defaults without saving", player.Name, tostring(result)))
				break
			end
			warn(string.format("[DataService] load attempt %d/%d failed for %s: %s", attempt, maxAttempts, player.Name, tostring(result)))
			local backoff = Config.Data.BackoffBase * 2 ^ (attempt - 1)
			-- Never block longer than the spawn budget: give up and continue with defaults.
			if attempt >= maxAttempts or os.clock() + backoff >= budgetEnd then
				break
			end
			task.wait(backoff)
			if player.Parent ~= Players then
				break
			end
		end
	end

	loading[player] = nil

	if player.Parent ~= Players then
		-- Left while loading; nothing to keep or save.
		return
	end

	if not profile then
		profile = defaultProfile()
		profile.noSave = true
		warn(string.format("[DataService] using defaults (noSave) for %s", player.Name))
	end

	profiles[player] = profile
	fireLoaded(player, profile)
end

function DataService.get(player: Player): Profile?
	return profiles[player]
end

function DataService.onLoaded(callback: Callback)
	table.insert(callbacks, callback)
	for player, profile in profiles do
		task.spawn(function()
			local ok, err = pcall(callback, player, profile)
			if not ok then
				warn(string.format("[DataService] onLoaded callback error: %s", tostring(err)))
			end
		end)
	end
end

-- Saves the player's profile. Yields. Returns true on success.
local function saveProfile(player: Player, profile: Profile): boolean
	if profile.noSave then
		return false
	end
	local ds = getStore()
	if not ds then
		return false
	end

	-- Per-player lock: wait until free, then claim in the same step (no yield
	-- between the check and the claim), so writes never overlap.
	while saving[player] do
		task.wait(Config.Data.LockPollSeconds)
	end
	saving[player] = true
	local key = keyFor(player.UserId)
	local success = false

	for attempt = 1, Config.Data.Retries do
		-- Re-serialize every attempt so we write the latest state.
		local data = serialize(profile)
		local ok, err = pcall(function()
			ds:UpdateAsync(key, function()
				return data
			end)
		end)
		if ok then
			success = true
			break
		end
		warn(string.format("[DataService] save attempt %d/%d failed for %s: %s", attempt, Config.Data.Retries, player.Name, tostring(err)))
		if not isRetryable(err) then
			break
		end
		if attempt < Config.Data.Retries then
			task.wait(Config.Data.BackoffBase * 2 ^ (attempt - 1))
		end
	end

	saving[player] = nil
	return success
end

function DataService.save(player: Player): boolean
	local profile = profiles[player]
	if not profile then
		return false
	end
	return saveProfile(player, profile)
end

local function onPlayerRemoving(player: Player)
	-- Capture the profile first: save may yield behind an in-flight autosave.
	local profile = profiles[player]
	if profile then
		saveProfile(player, profile)
	end
	if profiles[player] == profile then
		profiles[player] = nil
	end
	loading[player] = nil
	saving[player] = nil
end

function DataService.start()
	if started then
		return
	end
	started = true

	Players.PlayerAdded:Connect(function(player)
		task.spawn(loadProfile, player)
	end)
	Players.PlayerRemoving:Connect(function(player)
		task.spawn(onPlayerRemoving, player)
	end)

	-- Players who joined before the service started.
	for _, player in Players:GetPlayers() do
		task.spawn(loadProfile, player)
	end

	-- Autosave loop.
	task.spawn(function()
		while true do
			task.wait(Config.Data.AutosaveInterval)
			for _, player in Players:GetPlayers() do
				if profiles[player] then
					task.spawn(DataService.save, player)
				end
			end
		end
	end)

	game:BindToClose(function()
		local pending = 0
		for player in profiles do
			pending += 1
			task.spawn(function()
				DataService.save(player)
				pending -= 1
			end)
		end
		local deadline = os.clock() + Config.Data.CloseWaitSeconds
		while pending > 0 and os.clock() < deadline do
			task.wait(Config.Data.LockPollSeconds)
		end
	end)
end

return DataService
