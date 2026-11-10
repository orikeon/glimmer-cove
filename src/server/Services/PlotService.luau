--!strict
-- Cove plots (GDD 3.6, 3.10, 12.3, 12.7): builds the 8 plots, gives each joining player the lowest
-- free one, moves returning players home on spawn, frees plots on leave and serves GoHome.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local ServerRoot = script.Parent.Parent
local RateLimit = require(ServerRoot:WaitForChild("RateLimit"))
local CoveBuilder = require(ServerRoot:WaitForChild("World"):WaitForChild("CoveBuilder"))
local DataService = require(script.Parent:WaitForChild("DataService"))
local StateService = require(script.Parent:WaitForChild("StateService"))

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
end

return PlotService
