--!strict
-- Co-op lighthouse meter, Glow Hour and Tide Haul (GDD 3.8, 12.3, 12.7).
-- Workspace attributes: LighthouseProgress (whole points), LighthouseGoal, GlowUntil (server time, 0 = off).
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local WorldClock = require(Shared:WaitForChild("WorldClock"))
local WorldMods = require(Shared:WaitForChild("WorldMods"))
local ServerRoot = script.Parent.Parent
local Bus = require(ServerRoot:WaitForChild("Bus"))
local ProfileTemplate = require(ServerRoot:WaitForChild("ProfileTemplate"))
local DataService = require(script.Parent:WaitForChild("DataService"))
local StateService = require(script.Parent:WaitForChild("StateService"))
local StatService = require(script.Parent:WaitForChild("StatService"))
local EconomyService = require(script.Parent:WaitForChild("EconomyService"))

local L = Config.Lighthouse
local H = Config.Haul

local ATTR_PROGRESS = "LighthouseProgress"
local ATTR_GOAL = "LighthouseGoal"
local ATTR_GLOW = "GlowUntil"
local SOURCE_LIGHTHOUSE = "lighthouse"
local SOURCE_HAUL = "haul"
local PHASE_LOW = "Low"
local SECONDS_PER_MINUTE = 60

local LighthouseService = {}

local progress = 0
local contributors: { [Player]: boolean } = {}
local haulCounts: { [Player]: number } = {}

local function finite(n: any): boolean
	return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function goal(): number
	return L.BaseGoal + L.PerPlayer * #Players:GetPlayers()
end

local function publishProgress()
	workspace:SetAttribute(ATTR_PROGRESS, math.floor(progress))
end

local function updateGoal()
	workspace:SetAttribute(ATTR_GOAL, goal())
end

local function bannerAll(payload: { [string]: any })
	local ok, err = pcall(function()
		Remotes.event("Banner"):FireAllClients(payload)
	end)
	if not ok then
		warn(`[LighthouseService] banner failed: {tostring(err)}`)
	end
end

-- `_reason` is part of the API contract (GDD 12.3) for callers such as boosts; it does not change behaviour.
function LighthouseService.startGlow(seconds: number, _reason: string)
	if not finite(seconds) or seconds <= 0 then
		return
	end
	local current = workspace:GetAttribute(ATTR_GLOW)
	local currentUntil = if finite(current) then current :: number else 0
	workspace:SetAttribute(ATTR_GLOW, math.max(WorldClock.now(), currentUntil) + seconds)
end

local function rewardContributor(player: Player)
	EconomyService.grantAll(player, L.Rewards, SOURCE_LIGHTHOUSE)
	local profile = DataService.get(player)
	if profile then
		if type(profile.stats) ~= "table" then
			profile.stats = { catches = 0, delivered = 0, lit = 0 }
		end
		local lit = profile.stats.lit
		profile.stats.lit = (if finite(lit) then lit else 0) + 1
		StateService.sync(player, "counts")
	end
	Bus.fire(player, "LighthouseLit", 1)
end

-- Banner text derived from Config.Glow so it stays truthful when the multipliers or duration are retuned.
local function glowBannerText(): string
	local glow = Config.Glow
	local boosts = if glow.XpMult == glow.PearlMult
		then `x{glow.XpMult} XP and pearls`
		else `x{glow.XpMult} XP and x{glow.PearlMult} pearls`
	local minutes = math.floor(glow.Duration / SECONDS_PER_MINUTE)
	return `Glow Hour: {boosts} for {minutes} minutes`
end

local function light()
	progress = 0
	publishProgress()
	LighthouseService.startGlow(Config.Glow.Duration, SOURCE_LIGHTHOUSE)

	local rewarded: { Player } = {}
	for player in contributors do
		if player.Parent == Players then
			table.insert(rewarded, player)
		end
	end
	table.clear(contributors)
	for _, player in rewarded do
		local ok, err = pcall(rewardContributor, player)
		if not ok then
			warn(`[LighthouseService] reward failed for {player.Name}: {tostring(err)}`)
		end
	end

	bannerAll({
		Title = "The lighthouse is lit!",
		Text = glowBannerText(),
		Color = L.BannerColor,
		Duration = L.BannerDuration,
	})
end

function LighthouseService.contribute(player: Player, points: number)
	if not finite(points) or points <= 0 or player.Parent ~= Players then
		return
	end
	local scaled = points * StatService.get(player).LighthouseMult * WorldMods.get().Lighthouse
	if not finite(scaled) or scaled <= 0 then
		return
	end
	progress += scaled
	contributors[player] = true
	if progress >= goal() then
		light()
	else
		publishProgress()
	end
end

local function evaluateHaul()
	local top: Player? = nil
	local topCount = 0
	local qualified: { Player } = {}
	for _, player in Players:GetPlayers() do
		local count = haulCounts[player] or 0
		if count >= H.MinCatches then
			table.insert(qualified, player)
			if count > topCount then
				top, topCount = player, count
			end
		end
	end
	table.clear(haulCounts)

	if not top then
		return
	end
	bannerAll({
		Title = "Tide Haul",
		Text = `{top.DisplayName} caught the most this tide: {topCount} Glims`,
	})
	for _, player in qualified do
		local amount = if player == top then H.TopStars else H.Stars
		EconomyService.grant(player, { Kind = "Stars", Amount = amount }, SOURCE_HAUL)
	end
end

local function haulLoop()
	local previous = WorldClock.tide().Phase
	while true do
		task.wait(L.TickInterval)
		local phase = WorldClock.tide().Phase
		if previous == PHASE_LOW and phase ~= PHASE_LOW then
			local ok, err = pcall(evaluateHaul)
			if not ok then
				warn(`[LighthouseService] tide haul failed: {tostring(err)}`)
				table.clear(haulCounts)
			end
		end
		previous = phase
	end
end

local function onPlayerRemoving(player: Player)
	contributors[player] = nil
	haulCounts[player] = nil
	-- Players:GetPlayers() still includes the leaving player during PlayerRemoving.
	task.defer(updateGoal)
end

-- NOTE: SeasonService (GDD 12.3, later task) owns Tide Stars and will register the real "Stars" kind,
-- replacing this interim handler (and should then remove it from here). Until then stars are banked
-- in profile.season.stars so lighthouse and Tide Haul payouts are not lost; season rollover/tier
-- claims are SeasonService's job. No StateSync here: the "season" state key does not exist yet.
local function grantStars(player: Player, reward: EconomyService.Reward, _source: string)
	local amount = reward.Amount
	if not finite(amount) then
		return
	end
	local n = math.floor(amount :: number)
	if n <= 0 then
		return
	end
	local profile = DataService.get(player)
	if not profile then
		return
	end
	local season = profile.season
	if type(season) ~= "table" then
		season = ProfileTemplate.new().season
		profile.season = season
	end
	local stars = season.stars
	season.stars = (if finite(stars) then stars else 0) + n
end

function LighthouseService.init()
	EconomyService.registerKind("Stars", grantStars)
	progress = 0
	workspace:SetAttribute(ATTR_PROGRESS, 0)
	workspace:SetAttribute(ATTR_GLOW, 0)
	updateGoal()
end

function LighthouseService.start()
	Players.PlayerAdded:Connect(updateGoal)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	updateGoal()

	Bus.on(function(player: Player, event: string, _amount: number, ctx: { [string]: any }?)
		if event == "Deliver" then
			local points = if ctx then ctx.Points else nil
			if finite(points) then
				LighthouseService.contribute(player, points)
			end
		elseif event == "Catch" then
			if player.Parent == Players then
				haulCounts[player] = (haulCounts[player] or 0) + 1
			end
		end
	end)

	task.spawn(haulLoop)
end

return LighthouseService
