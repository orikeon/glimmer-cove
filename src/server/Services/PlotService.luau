--!strict
-- Cove plots (GDD 3.6, 3.10, 12.3, 12.7): builds the 8 plots, gives each joining player the lowest
-- free one, moves returning players home on spawn, frees plots on leave and serves GoHome.
-- Cove upgrades (T120, pearl sink, purely visual): profile.cove = { owned = { [trackId] = highest owned level index },
-- shown = { [trackId] = level id or "" } } (Config.CoveUpgradeTracks). BuyCoveUpgrade(track) buys the next level in
-- order for its Data price; ShowCoveUpgrade(track, levelId) shows any owned level or "" (default). The shown looks
-- are built into the owner's plot by World/CoveUpgradeBuilder when the plot is assigned / the profile loads and on
-- every change; a released plot goes back to the default look. Nothing here touches stats, the pool rate, delivery
-- or residents.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local ServerRoot = script.Parent.Parent
local RateLimit = require(ServerRoot:WaitForChild("RateLimit"))
local World = ServerRoot:WaitForChild("World")
local CoveBuilder = require(World:WaitForChild("CoveBuilder"))
local CoveUpgradeBuilder = require(World:WaitForChild("CoveUpgradeBuilder"))
local DataService = require(script.Parent:WaitForChild("DataService"))
local StateService = require(script.Parent:WaitForChild("StateService"))
local EconomyService = require(script.Parent:WaitForChild("EconomyService"))

export type Plot = CoveBuilder.Plot
type AssignedCallback = (player: Player, plot: Plot) -> ()

local PlotService = {}

local plots: { Plot } = {}
local owners: { [number]: Player } = {}
local playerPlot: { [Player]: number } = {}
local assignedCallbacks: { AssignedCallback } = {}
local characterConns: { [Player]: RBXScriptConnection } = {}

local function runCallback(fn: AssignedCallback, player: Player, plot: Plot)
	task.spawn(function()
		local ok, err = pcall(fn, player, plot)
		if not ok then
			warn(`[PlotService] onAssigned callback failed: {err}`)
		end
	end)
end

-- Cove upgrades (T120) ---------------------------------------------------------------------------------------

type Profile = { [string]: any }
type Cove = { owned: { [string]: number }, shown: { [string]: string } }

local CU = Config.CoveUpgrades
local COVE_KEY = "cove"
local DEFAULT_LOOK = ""
local trackById: { [string]: { [string]: any } } = {}
local levelIndex: { [string]: { [string]: number } } = {}
for _, track in Config.CoveUpgradeTracks do
	trackById[track.Id] = track :: any
	local index: { [string]: number } = {}
	for i, level in track.Levels do
		index[level.Id] = i
	end
	levelIndex[track.Id] = index
end

-- profile.cove, normalised in place: owned = whole number 0..#levels per known track, shown = an owned level id or
-- "" per known track; unknown tracks and bad values are dropped.
local function coveOf(profile: Profile): Cove
	local cove = profile.cove
	if type(cove) ~= "table" then
		cove = {}
		profile.cove = cove
	end
	local owned: { [string]: number } = {}
	local shown: { [string]: string } = {}
	local rawOwned = if type(cove.owned) == "table" then cove.owned else {}
	local rawShown = if type(cove.shown) == "table" then cove.shown else {}
	for _, track in Config.CoveUpgradeTracks do
		local n = rawOwned[track.Id]
		local count = if type(n) == "number" and n == n then math.clamp(math.floor(n), 0, #track.Levels) else 0
		owned[track.Id] = count
		local id = rawShown[track.Id]
		local at = if type(id) == "string" then levelIndex[track.Id][id] else nil
		shown[track.Id] = if at ~= nil and at <= count then id else DEFAULT_LOOK
	end
	cove.owned = owned
	cove.shown = shown
	return cove :: Cove
end

local function toast(player: Player, text: string, kind: string)
	local ok, err = pcall(function()
		Remotes.event("Toast"):FireClient(player, { Text = text, Kind = kind })
	end)
	if not ok then
		warn(`[PlotService] toast failed: {tostring(err)}`)
	end
end

-- Builds the owner's shown looks into their plot (no-op until both the plot and the profile exist).
local function applyCove(player: Player)
	local index = playerPlot[player]
	local profile = DataService.get(player)
	local plot = if index then plots[index] else nil
	if not plot or not profile or owners[plot.Index] ~= player then
		return
	end
	CoveUpgradeBuilder.apply(plot, coveOf(profile).shown)
end

local function onBuyCoveUpgrade(player: Player, trackId: any)
	if typeof(trackId) ~= "string" or #trackId == 0 or #trackId > Config.Remote.MaxStringLen then
		return
	end
	if not RateLimit.check(player, "BuyCoveUpgrade", CU.RateInterval) then
		return
	end
	local track = trackById[trackId]
	local profile = DataService.get(player)
	if not track or not profile then
		return
	end
	local cove = coveOf(profile)
	local owned = cove.owned[trackId]
	local level = track.Levels[owned + 1]
	if level == nil then
		toast(player, CU.MaxedText, "bad")
		return
	end
	if not EconomyService.spendPearls(player, level.Pearls, Config.Telemetry.Transactions.CoveUpgrade) then
		toast(player, CU.NoPearlsText, "bad")
		return
	end
	cove.owned[trackId] = owned + 1
	if CU.ShowOnBuy then
		cove.shown[trackId] = level.Id
	end
	StateService.sync(player, COVE_KEY)
	applyCove(player)
	toast(player, string.format(CU.BoughtText, level.Name), "good")
end

local function onShowCoveUpgrade(player: Player, trackId: any, levelId: any)
	if typeof(trackId) ~= "string" or #trackId == 0 or #trackId > Config.Remote.MaxStringLen then
		return
	end
	if typeof(levelId) ~= "string" or #levelId > Config.Remote.MaxStringLen then
		return
	end
	if not RateLimit.check(player, "ShowCoveUpgrade", CU.RateInterval) then
		return
	end
	local profile = DataService.get(player)
	if not trackById[trackId] or not profile then
		return
	end
	local cove = coveOf(profile)
	if levelId ~= DEFAULT_LOOK then
		local at = levelIndex[trackId][levelId]
		if at == nil or at > cove.owned[trackId] then
			return -- unknown or not owned
		end
	end
	if cove.shown[trackId] == levelId then
		return
	end
	cove.shown[trackId] = levelId
	StateService.sync(player, COVE_KEY)
	applyCove(player)
end

local function setOwnerAttributes(plot: Plot, userId: number, name: string)
	plot.Model:SetAttribute("OwnerUserId", userId)
	plot.Model:SetAttribute("OwnerName", name)
end

local function liftedSpawn(plot: Plot): CFrame
	return plot.SpawnCFrame + Vector3.new(0, Config.Character.SpawnLift, 0)
end

local function assign(player: Player)
	if playerPlot[player] or player.Parent ~= Players then
		return
	end
	for index, plot in plots do
		if owners[index] == nil then
			owners[index] = player
			playerPlot[player] = index
			setOwnerAttributes(plot, player.UserId, player.DisplayName)
			CoveBuilder.setSignText(plot, `{player.DisplayName}'s Cove`)
			player:SetAttribute("PlotIndex", index)
			StateService.sync(player, "plot")
			applyCove(player) -- T120 (no-op until the profile loads; DataService.onLoaded applies it then)
			for _, fn in assignedCallbacks do
				runCallback(fn, player, plot)
			end
			return
		end
	end
	warn(`[PlotService] no free plot for {player.Name}`)
end

local function release(player: Player)
	local index = playerPlot[player]
	playerPlot[player] = nil
	if not index then
		return
	end
	if owners[index] == player then
		owners[index] = nil
	end
	local plot = plots[index]
	if plot then
		local model = plot.Model
		setOwnerAttributes(plot, 0, "")
		model:SetAttribute("Residents", "")
		model:SetAttribute("Pending", 0)
		CoveBuilder.setSignText(plot, Config.Cove.FreeText)
		CoveUpgradeBuilder.reset(plot) -- T120: the next owner starts from the default look
	end
end

local function onCharacterAdded(player: Player, character: Model)
	local ok, err = pcall(function()
		local deadline = os.clock() + Config.Character.DataWait
		while os.clock() < deadline do
			if player.Parent ~= Players or player.Character ~= character then
				return
			end
			if DataService.get(player) ~= nil and character:IsDescendantOf(Workspace) then
				break
			end
			task.wait(Config.Character.DataPoll)
		end
		local profile = DataService.get(player)
		if not profile or player.Character ~= character or not character:IsDescendantOf(Workspace) then
			return
		end
		local stats = (profile :: any).stats
		local catches = if type(stats) == "table" then stats.catches else nil
		if type(catches) == "number" and catches > 0 then
			local plot = PlotService.getPlot(player)
			if plot then
				character:PivotTo(liftedSpawn(plot))
			end
		end
	end)
	if not ok then
		warn(`[PlotService] spawn placement failed for {player.Name}: {err}`)
	end
	if player.Parent == Players then
		player:SetAttribute("SpawnReady", true)
	end
end

local function onPlayerAdded(player: Player)
	assign(player)
	if not characterConns[player] then
		characterConns[player] = player.CharacterAdded:Connect(function(character: Model)
			onCharacterAdded(player, character)
		end)
	end
	local existing = player.Character
	if existing then
		task.spawn(onCharacterAdded, player, existing)
	end
end

local function onPlayerRemoving(player: Player)
	local conn = characterConns[player]
	if conn then
		conn:Disconnect()
		characterConns[player] = nil
	end
	release(player)
end

function PlotService.getPlot(player: Player): Plot?
	local index = playerPlot[player]
	return if index then plots[index] else nil
end

function PlotService.getPlotByIndex(i: number): Plot
	return plots[i]
end

function PlotService.ownerOf(i: number): Player?
	return owners[i]
end

-- Also fires for players already holding a plot.
function PlotService.onAssigned(fn: AssignedCallback)
	table.insert(assignedCallbacks, fn)
	for player, index in playerPlot do
		local plot = plots[index]
		if plot then
			runCallback(fn, player, plot)
		end
	end
end

function PlotService.teleportTo(player: Player, plot: Plot)
	local character = player.Character
	if character and character:IsDescendantOf(Workspace) then
		character:PivotTo(liftedSpawn(plot))
	end
end

function PlotService.teleportHome(player: Player)
	local plot = PlotService.getPlot(player)
	if plot then
		PlotService.teleportTo(player, plot)
	end
end

function PlotService.init()
	for index = 1, #Config.Cove.Centers do
		plots[index] = CoveBuilder.build(index)
	end
	StateService.provide("plot", function(player: Player, _profile: { [string]: any }): any
		return playerPlot[player] or 0
	end)
	StateService.provide(COVE_KEY, function(_player: Player, profile: Profile): any
		local cove = coveOf(profile)
		return { owned = table.clone(cove.owned), shown = table.clone(cove.shown) }
	end)
end

function PlotService.start()
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end

	Remotes.event("GoHome").OnServerEvent:Connect(function(player: Player)
		if not RateLimit.check(player, "travel", Config.Travel.Cooldown) then
			return
		end
		PlotService.teleportHome(player)
	end)

	Remotes.event("BuyCoveUpgrade").OnServerEvent:Connect(onBuyCoveUpgrade)
	Remotes.event("ShowCoveUpgrade").OnServerEvent:Connect(onShowCoveUpgrade)
	DataService.onLoaded(function(player: Player, _profile: Profile)
		if player.Parent == Players then
			applyCove(player)
		end
	end)
end

return PlotService
