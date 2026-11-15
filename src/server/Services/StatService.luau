--!strict
-- Derived player stats (GDD 12.3): Config.Base -> upgrades -> registered sources -> finalize.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local SwimUtil = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SwimUtil"))
local WorldClock = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("WorldClock"))
local DataService = require(script.Parent:WaitForChild("DataService"))
local StateService = require(script.Parent:WaitForChild("StateService"))

export type Derived = {
	BucketCap: number,
	HoldTime: number,
	WalkSpeed: number,
	PoolSlots: number,
	ClamCapMinutes: number,
	XpMult: number,
	PearlMult: number,
	PoolMult: number,
	LighthouseMult: number,
	NightXpMult: number,
	DayXpMult: number,
	BuddyXpMult: number,
	SoloXpMult: number,
	CharmSlots: number,
	DecorSlots: number,
	PresetSlots: number,
	AutoCollect: boolean,
	ToolHold: { [string]: number },
	HoldTimes: { [string]: number },
}

type Profile = { [string]: any }
type SourceFn = (player: Player, profile: Profile, d: Derived) -> ()
type Source = { name: string, fn: SourceFn }
type Temp = { add: number, expiry: number, token: number }

local FAMILIES: { string } = { "Net", "Bell", "Wand" }

local StatService = {}

local sources: { Source } = {}
local stored: { [Player]: Derived } = {}
local temps: { [Player]: Temp } = {}
local charConns: { [Player]: RBXScriptConnection } = {}
local removeConns: { [Player]: RBXScriptConnection } = {}
-- T90: server-side deep water float flag (same SwimUtil hysteresis as the client SwimController).
local swimming: { [Player]: boolean } = {}
local swimLoopStarted = false
local tempToken = 0

local function charmSlotsFor(level: number): number
	local slots = 0
	for unlockKey, count in Config.CharmSlots do
		local unlockLevel = (Config.Unlocks :: any)[unlockKey]
		if type(unlockLevel) == "number" and level >= unlockLevel and count > slots then
			slots = count
		end
	end
	return slots
end

-- Step (a): base values from Config.
local function base(level: number): Derived
	local b = Config.Base
	return {
		BucketCap = b.BucketCap,
		HoldTime = b.HoldTime,
		WalkSpeed = b.WalkSpeed,
		PoolSlots = b.PoolSlots,
		ClamCapMinutes = b.ClamCapMinutes,
		XpMult = 1,
		PearlMult = 1,
		PoolMult = 1,
		LighthouseMult = 1,
		NightXpMult = 1,
		DayXpMult = 1,
		BuddyXpMult = b.BuddyXpMult,
		SoloXpMult = 1,
		CharmSlots = charmSlotsFor(level),
		DecorSlots = b.DecorSlots,
		PresetSlots = b.PresetSlots,
		AutoCollect = false,
		ToolHold = {},
		HoldTimes = {},
	}
end

-- Step (d): clamps and per-family hold times.
local function finalize(d: Derived)
	d.BucketCap = math.max(Config.Base.BucketCapMin, math.floor(d.BucketCap))
	d.WalkSpeed = math.clamp(d.WalkSpeed, Config.Base.WalkMin, Config.Base.WalkMax)
	-- T83 (kelp Glims need Chime): Quick Hands (d.HoldTime) and the tool HoldMult only speed up the families in
	-- Config.Catch.HoldBonusFamilies (Net: shell scooping); every other family takes the flat base hold.
	-- d.HoldTime itself keeps the upgraded value for its other readers.
	local bonusFamilies = Config.Catch.HoldBonusFamilies
	local holdTimes: { [string]: number } = {}
	for _, family in FAMILIES do
		holdTimes[family] = if bonusFamilies[family]
			then d.HoldTime * (d.ToolHold[family] or 1)
			else Config.Base.HoldTime
	end
	d.HoldTimes = holdTimes
end

local function levelOf(profile: Profile?): number
	local level = if profile then profile.level else nil
	return if type(level) == "number" then level else 1
end

local function tempAdd(player: Player): number
	local t = temps[player]
	if t and os.clock() < t.expiry then
		return t.add
	end
	return 0
end

-- Derived WalkSpeed (already clamped in finalize) + Dash temp add, times Swim.SpeedMult while floating.
-- The swim result is deliberately not clamped to WalkMin..WalkMax (T90).
local function walkSpeedFor(player: Player): number
	local speed = StatService.get(player).WalkSpeed + tempAdd(player)
	return speed * (if swimming[player] then Config.Swim.SpeedMult else 1)
end

local function applyWalkSpeed(player: Player)
	local character = player.Character
	if not character then
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.WalkSpeed = walkSpeedFor(player)
	end
end

local function onCharacterAdded(player: Player, character: Model)
	swimming[player] = nil
	task.spawn(function()
		local humanoid = character:WaitForChild("Humanoid", Config.Base.HumanoidWait)
		if humanoid and humanoid:IsA("Humanoid") and player.Character == character then
			humanoid.WalkSpeed = walkSpeedFor(player)
		end
	end)
end

-- One pass of the shared swim loop: recompute every living character's float flag, re-apply speed on change.
local function checkSwimming()
	local level = WorldClock.tide().Level
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
		local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
		local wasSwimming = swimming[player] == true
		local nowSwimming = false
		if character and humanoid and humanoid.Health > 0 and root and root:IsA("BasePart") then
			local groundY = SwimUtil.groundY(root.Position, { character })
			local standHeight = SwimUtil.standHeight(humanoid, root)
			nowSwimming = SwimUtil.shouldFloat(wasSwimming, SwimUtil.depth(level, groundY), standHeight)
		end
		if nowSwimming ~= wasSwimming then
			swimming[player] = if nowSwimming then true else nil
			applyWalkSpeed(player)
		end
	end
end

-- Single shared loop for all players (not one per player).
local function startSwimLoop()
	if swimLoopStarted then
		return
	end
	swimLoopStarted = true
	task.spawn(function()
		while true do
			task.wait(Config.Swim.ServerCheckInterval)
			local ok, err = pcall(checkSwimming)
			if not ok then
				warn(`[StatService] swim check failed: {tostring(err)}`)
			end
		end
	end)
end

local function watchPlayer(player: Player)
	if charConns[player] then
		return
	end
	charConns[player] = player.CharacterAdded:Connect(function(character: Model)
		onCharacterAdded(player, character)
	end)
	removeConns[player] = player.CharacterRemoving:Connect(function()
		swimming[player] = nil
	end)
	local character = player.Character
	if character then
		onCharacterAdded(player, character)
	end
end

local function onPlayerRemoving(player: Player)
	local conn = charConns[player]
	if conn then
		conn:Disconnect()
	end
	charConns[player] = nil
	local removeConn = removeConns[player]
	if removeConn then
		removeConn:Disconnect()
	end
	removeConns[player] = nil
	stored[player] = nil
	temps[player] = nil
	swimming[player] = nil
end

function StatService.addSource(name: string, fn: SourceFn)
	for _, source in sources do
		if source.name == name then
			warn(`[StatService] source "{name}" replaced`)
			source.fn = fn
			return
		end
	end
	table.insert(sources, { name = name, fn = fn })
end

function StatService.recompute(player: Player)
	local profile = DataService.get(player)
	if not profile then
		return
	end

	-- (a) base
	local d = base(levelOf(profile))

	-- (b) upgrades
	local upgrades = if type(profile.upgrades) == "table" then profile.upgrades else {}
	local dyn = d :: any
	for _, row in Config.Upgrades do
		local raw = upgrades[row.Id]
		local level = if type(raw) == "number" then raw else 0
		local add = row.Add
		if add then
			dyn[row.Stat] += add * level
		end
		local mult = row.Mult
		if mult then
			dyn[row.Stat] *= mult ^ level
		end
	end

	-- (c) sources in registration order
	for _, source in sources do
		local ok, err = pcall(source.fn, player, profile, d)
		if not ok then
			warn(`[StatService] source "{source.name}" failed: {tostring(err)}`)
		end
	end

	-- (d) finalize, store, apply, sync
	finalize(d)
	if player.Parent ~= Players then
		return
	end
	stored[player] = d
	applyWalkSpeed(player)
	StateService.sync(player, "stats")
end

function StatService.get(player: Player): Derived
	local d = stored[player]
	if d then
		return d
	end
	local fallback = base(levelOf(DataService.get(player)))
	finalize(fallback)
	return fallback
end

function StatService.setTempSpeed(player: Player, add: number, seconds: number)
	if type(add) ~= "number" or type(seconds) ~= "number" or seconds <= 0 or player.Parent ~= Players then
		return
	end
	tempToken += 1
	local token = tempToken
	temps[player] = { add = add, expiry = os.clock() + seconds, token = token }
	applyWalkSpeed(player)
	task.delay(seconds, function()
		local t = temps[player]
		if t and t.token == token then
			temps[player] = nil
			applyWalkSpeed(player)
		end
	end)
end

-- True while the server considers the player floating in deep water (T90; for quests / telemetry).
function StatService.isSwimming(player: Player): boolean
	return swimming[player] == true
end

function StatService.init()
	StateService.provide("stats", function(player: Player, _profile: Profile): any
		return StatService.get(player)
	end)
end

function StatService.start()
	Players.PlayerAdded:Connect(watchPlayer)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		watchPlayer(player)
	end
	startSwimLoop()

	DataService.onLoaded(function(player: Player, _profile: Profile)
		StatService.recompute(player)
		StateService.syncAll(player)
	end)
end

return StatService
