--!strict
-- Co-op lighthouse meter, Glow Hour and Tide Haul (GDD 3.8, 12.3, 12.7).
-- Workspace attributes: LighthouseProgress (whole points), LighthouseGoal, GlowUntil (server time, 0 = off).
-- T117: pearl donations through the lighthouse prompt (raw points, capped per fill at Donate.MaxShare of the goal).
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Cosmetics = require(Shared:WaitForChild("Data"):WaitForChild("Cosmetics"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local WorldClock = require(Shared:WaitForChild("WorldClock"))
local WorldMods = require(Shared:WaitForChild("WorldMods"))
local ServerRoot = script.Parent.Parent
local Bus = require(ServerRoot:WaitForChild("Bus"))
local RateLimit = require(ServerRoot:WaitForChild("RateLimit"))
local DataService = require(script.Parent:WaitForChild("DataService"))
local StateService = require(script.Parent:WaitForChild("StateService"))
local StatService = require(script.Parent:WaitForChild("StatService"))
local EconomyService = require(script.Parent:WaitForChild("EconomyService"))

local L = Config.Lighthouse
local H = Config.Haul
local D = L.Donate

local LIGHTHOUSE_TAG = "Lighthouse"
local COSMETIC_KIND = "Cosmetic"
local RATE_KEY = "LighthouseDonate"
local ATTR_PROGRESS = "LighthouseProgress"
local ATTR_GOAL = "LighthouseGoal"
local ATTR_GLOW = "GlowUntil"
local SOURCE_LIGHTHOUSE = "lighthouse"
local SOURCE_HAUL = "haul"
local PHASE_LOW = "Low"
local SECONDS_PER_MINUTE = 60

local LighthouseService = {}

local progress = 0
local donated = 0 -- raw points donated with pearls in the current fill (all players together)
local contributors: { [Player]: boolean } = {}
local haulCounts: { [Player]: number } = {}
local prompts: { [ProximityPrompt]: boolean } = {}

local titleName = D.TitleId
for _, row in Cosmetics do
	if row.Id == D.TitleId then
		titleName = row.Name
	end
end

local function finite(n: any): boolean
	return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function goal(): number
	return L.BaseGoal + L.PerPlayer * #Players:GetPlayers()
end

-- Donation points still allowed in this fill (cap = floor(goal * MaxShare), recomputed as the goal changes).
local function donationRoom(): number
	return math.max(0, math.floor(goal() * D.MaxShare) - donated)
end

-- Whole points a donation may add: `want`, limited by the donation cap and by what the goal still needs.
local function donatable(want: number): number
	local toGoal = math.max(0, math.ceil(goal() - progress))
	return math.max(0, math.min(math.floor(want), donationRoom(), toGoal))
end

local function pressPoints(): number
	return donatable(D.PointsPerPress)
end

-- "3000" -> "3,000" (Config.Lighthouse.Donate.Separator).
local function groupDigits(n: number): string
	local s = tostring(math.floor(n))
	local count: number
	repeat
		s, count = s:gsub("^(-?%d+)(%d%d%d)", "%1" .. D.Separator .. "%2")
	until count == 0
	return s
end

local function refreshPrompts()
	local points = pressPoints()
	local text = if points <= 0
		then D.CapText
		else string.format(D.ActionText, groupDigits(points), groupDigits(points * D.PearlsPerPoint))
	for prompt in prompts do
		prompt.ActionText = text
	end
end

local function publishProgress()
	workspace:SetAttribute(ATTR_PROGRESS, math.floor(progress))
	refreshPrompts()
end

local function updateGoal()
	workspace:SetAttribute(ATTR_GOAL, goal())
	refreshPrompts()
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
	donated = 0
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

-- Donations (T117) ------------------------------------------------------------------------------------

local function toast(player: Player, text: string, kind: string)
	local ok, err = pcall(function()
		Remotes.event("Toast"):FireClient(player, { Text = text, Kind = kind })
	end)
	if not ok then
		warn(`[LighthouseService] toast failed: {tostring(err)}`)
	end
end

local function toastAll(text: string, kind: string)
	local ok, err = pcall(function()
		Remotes.event("Toast"):FireAllClients({ Text = text, Kind = kind })
	end)
	if not ok then
		warn(`[LighthouseService] toast failed: {tostring(err)}`)
	end
end

-- profile.stats with a numeric donations field (repairs old or broken shapes in place).
local function statsOf(profile: { [string]: any }): { [string]: any }
	if type(profile.stats) ~= "table" then
		profile.stats = { catches = 0, delivered = 0, lit = 0, donations = 0 }
	end
	local stats = profile.stats
	if not finite(stats.donations) or stats.donations < 0 then
		stats.donations = 0
	end
	return stats
end

-- Grants the Lightkeeper title once donations reach TitleAt (ownership is a set; a missing one is re-granted on load).
local function grantTitle(player: Player, profile: { [string]: any }, announce: boolean)
	if statsOf(profile).donations < D.TitleAt then
		return
	end
	local cosmetics = profile.cosmetics
	if type(cosmetics) == "table" and type(cosmetics.Owned) == "table" and cosmetics.Owned[D.TitleId] == true then
		return
	end
	EconomyService.grant(player, { Kind = COSMETIC_KIND, Id = D.TitleId }, D.RewardSource)
	if announce then
		toast(player, string.format(D.RewardText, titleName), "good")
	end
end

-- Spends pearls to add up to `points` raw points (no LighthouseMult / WorldMods) to the current fill. Limited by the
-- per-fill donation cap and by what the goal still needs; pearls are charged only for the points actually added.
-- The donor becomes a contributor of the fill. Returns the points added (0 = nothing happened, nothing charged).
function LighthouseService.donate(player: Player, points: number): number
	if not finite(points) or points < 1 or player.Parent ~= Players then
		return 0
	end
	local profile = DataService.get(player)
	if not profile then
		return 0
	end
	if donationRoom() <= 0 then
		toast(player, D.CapText, "info")
		return 0
	end
	local add = donatable(points)
	if add <= 0 then
		return 0
	end
	if not EconomyService.spendPearls(player, add * D.PearlsPerPoint, Config.Telemetry.Transactions.Lighthouse) then
		toast(player, D.NoPearlsText, "bad")
		return 0
	end

	donated += add
	progress += add
	contributors[player] = true
	local stats = statsOf(profile)
	stats.donations += add
	StateService.sync(player, "counts")
	toastAll(string.format(D.DonatedText, player.DisplayName, add), "info")
	grantTitle(player, profile, true)

	if progress >= goal() then
		light()
	else
		publishProgress()
	end
	return add
end

local function onPromptTriggered(player: Player)
	if player.Parent ~= Players or not RateLimit.check(player, RATE_KEY, D.RateInterval) then
		return
	end
	LighthouseService.donate(player, D.PointsPerPress)
end

local function hookLighthouse(model: Instance)
	local prompt = model:FindFirstChild(D.PromptName, true)
	if not prompt or not prompt:IsA("ProximityPrompt") or prompts[prompt] then
		return
	end
	prompts[prompt] = true
	prompt.Triggered:Connect(onPromptTriggered)
	prompt.Destroying:Connect(function()
		prompts[prompt] = nil
	end)
	refreshPrompts()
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

function LighthouseService.init()
	progress = 0
	donated = 0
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

	-- Donation prompt (T117): WorldService builds it inside the tagged lighthouse model (decorated in a later thread).
	CollectionService:GetInstanceAddedSignal(LIGHTHOUSE_TAG):Connect(hookLighthouse)
	for _, model in CollectionService:GetTagged(LIGHTHOUSE_TAG) do
		hookLighthouse(model)
	end
	DataService.onLoaded(function(player: Player, profile: { [string]: any })
		if player.Parent == Players then
			grantTitle(player, profile, false)
		end
	end)

	task.spawn(haulLoop)
end

return LighthouseService
