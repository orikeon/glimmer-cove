--!strict
-- Social (GDD 3.9, 3.10, 15 rule 7): pool splashes, Friendship Shell gifts, VisitCove and the friends pool bonus.
-- Every reward is a fixed grant from Config.Social; nothing is ever removed from or moved between players.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local WorldClock = require(Shared:WaitForChild("WorldClock"))

local ServerRoot = script.Parent.Parent
local RateLimit = require(ServerRoot:WaitForChild("RateLimit"))
local Bus = require(ServerRoot:WaitForChild("Bus"))
local DataService = require(script.Parent:WaitForChild("DataService"))
local StateService = require(script.Parent:WaitForChild("StateService"))
local StatService = require(script.Parent:WaitForChild("StatService"))
local EconomyService = require(script.Parent:WaitForChild("EconomyService"))
local ProgressService = require(script.Parent:WaitForChild("ProgressService"))
local PlotService = require(script.Parent:WaitForChild("PlotService"))
local CoveService = require(script.Parent:WaitForChild("CoveService"))

type Profile = { [string]: any }
type Social = { day: number, gifts: { [string]: boolean }, splashes: { [string]: boolean } }
type Pair = { a: Player, b: Player }

local S = Config.Social
local STATE_KEY = "social"
local PROMPT_NAME = "SplashPrompt"
local SOURCE_SPLASH = "splash"
local SOURCE_GIFT = "gift"

local SocialService = {}

local friendCount: { [Player]: number } = {}
local friendPairs: { [string]: Pair } = {} -- pairKey -> both players, only for confirmed friendships
local checkedPairs: { [string]: boolean } = {} -- pairKey -> check started (avoids duplicate lookups)

-- Helpers -------------------------------------------------------------------------------------------

local function fill(text: string, name: string?, n: number?): string
	local out = text
	if name ~= nil then
		out = out:gsub("{name}", function()
			return name
		end)
	end
	if n ~= nil then
		out = out:gsub("{n}", function()
			return tostring(n)
		end)
	end
	return out
end

local function toast(player: Player, text: string, kind: string)
	local ok, err = pcall(function()
		Remotes.event("Toast"):FireClient(player, { Text = text, Kind = kind })
	end)
	if not ok then
		warn(`[SocialService] toast failed: {tostring(err)}`)
	end
end

local function countKeys(t: { [string]: boolean }): number
	local n = 0
	for _ in t do
		n += 1
	end
	return n
end

-- Returns today's social record, resetting it when the UTC day index changed.
local function today(profile: Profile): Social
	local social = profile.social
	if type(social) ~= "table" then
		social = { day = 0, gifts = {}, splashes = {} }
		profile.social = social
	end
	if type(social.gifts) ~= "table" then
		social.gifts = {}
	end
	if type(social.splashes) ~= "table" then
		social.splashes = {}
	end
	local dayIndex = WorldClock.dayIndex()
	if social.day ~= dayIndex then
		social.gifts = {}
		social.splashes = {}
		social.day = dayIndex
	end
	return social :: Social
end

local function bonusFor(player: Player): number
	return math.min(S.FriendBonusMax, S.FriendBonus * (friendCount[player] or 0))
end

local function validUserId(userId: any): boolean
	return typeof(userId) == "number" and userId == userId and userId > 0 and userId % 1 == 0
end

-- A loaded player in this server other than `sender`, or nil.
local function otherPlayer(sender: Player, userId: number): Player?
	local target = Players:GetPlayerByUserId(userId)
	if not target or target == sender or target.Parent ~= Players then
		return nil
	end
	return target
end

-- Splash --------------------------------------------------------------------------------------------

local function onSplash(player: Player, index: number)
	local owner = PlotService.ownerOf(index)
	if not owner or owner == player or owner.Parent ~= Players then
		return
	end
	local visitorProfile = DataService.get(player)
	if not visitorProfile or not DataService.get(owner) then
		return
	end
	local social = today(visitorProfile)
	local key = tostring(owner.UserId)
	if social.splashes[key] then
		toast(player, S.SplashRepeatText, "info")
		return
	end
	if countKeys(social.splashes) >= S.SplashPerDay then
		toast(player, S.SplashLimitText, "info")
		return
	end
	social.splashes[key] = true

	CoveService.addMinutes(owner, S.SplashMinutes)
	ProgressService.addXp(player, S.SplashXp, SOURCE_SPLASH)
	EconomyService.grant(player, { Kind = "Stars", Amount = S.SplashStars }, SOURCE_SPLASH)
	Bus.fire(player, "Splash", 1)
	toast(owner, fill(S.SplashOwnerText, player.DisplayName, S.SplashMinutes), "good")
	toast(player, fill(S.SplashVisitorText, nil, S.SplashXp), "good")
	StateService.sync(player, STATE_KEY)
end

local function addSplashPrompt(index: number)
	local plot = PlotService.getPlotByIndex(index)
	if not plot then
		return
	end
	local pool = plot.Pool
	local old = pool:FindFirstChild(PROMPT_NAME)
	if old then
		old:Destroy()
	end
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = PROMPT_NAME
	prompt.ActionText = S.SplashAction
	prompt.ObjectText = S.SplashObject
	prompt.HoldDuration = S.SplashHold
	prompt.MaxActivationDistance = S.SplashDistance
	prompt.RequiresLineOfSight = false
	prompt.Parent = pool
	prompt.Triggered:Connect(function(player: Player)
		onSplash(player, index)
	end)
end

-- Gifts and visits ----------------------------------------------------------------------------------

local function onSendGift(sender: Player, userId: any)
	if not validUserId(userId) then
		return
	end
	if not RateLimit.check(sender, "SendGift", Config.Remote.DefaultInterval) then
		return
	end
	local target = otherPlayer(sender, userId)
	if not target then
		return
	end
	local senderProfile = DataService.get(sender)
	if not senderProfile or not DataService.get(target) then
		return
	end
	local social = today(senderProfile)
	local key = tostring(target.UserId)
	if social.gifts[key] then
		toast(sender, fill(S.GiftRepeatText, target.DisplayName), "info")
		return
	end
	if countKeys(social.gifts) >= S.GiftPerDay then
		toast(sender, S.GiftLimitText, "info")
		return
	end
	social.gifts[key] = true

	EconomyService.grant(target, { Kind = "PearlsPerLevel", Amount = S.GiftPearlsPerLevel }, SOURCE_GIFT)
	EconomyService.grant(target, { Kind = "Stars", Amount = S.GiftStarsTarget }, SOURCE_GIFT)
	EconomyService.grant(sender, { Kind = "Stars", Amount = S.GiftStarsSender }, SOURCE_GIFT)
	Bus.fire(sender, "Gift", 1)
	toast(target, fill(S.GiftReceivedText, sender.DisplayName), "good")
	toast(sender, fill(S.GiftSentText, target.DisplayName), "good")
	StateService.sync(sender, STATE_KEY)
end

local function onVisitCove(player: Player, userId: any)
	if not validUserId(userId) then
		return
	end
	local target = otherPlayer(player, userId)
	if not target then
		return
	end
	local plot = PlotService.getPlot(target)
	if not plot then
		return
	end
	if not RateLimit.check(player, "travel", Config.Travel.Cooldown) then
		return
	end
	PlotService.teleportTo(player, plot)
end

-- Friends bonus -------------------------------------------------------------------------------------

local function pairKey(a: Player, b: Player): string
	local x, y = a.UserId, b.UserId
	if x > y then
		x, y = y, x
	end
	return `{x}:{y}`
end

local function applyBonus(player: Player)
	if player.Parent ~= Players or not DataService.get(player) then
		return
	end
	StatService.recompute(player)
	-- PoolMult changed; recompute only syncs "stats", so push the new pool rate/cap and the social state too.
	CoveService.refresh(player)
	StateService.sync(player, STATE_KEY)
end

-- Returns (lookupSucceeded, areFriends). A failed lookup must not be treated as "not friends".
local function isFriend(player: Player, other: Player): (boolean, boolean)
	local ok, result = pcall(function(): any
		return (player :: any):IsFriendsWithAsync(other.UserId)
	end)
	if not ok then
		ok, result = pcall(function(): any
			return (player :: any):IsFriendsWith(other.UserId)
		end)
	end
	if not ok then
		return false, false
	end
	return true, result == true
end

local function bothPresent(player: Player, other: Player, key: string): boolean
	return player.Parent == Players and other.Parent == Players and checkedPairs[key] == true
end

local function checkFriends(player: Player)
	for _, other in Players:GetPlayers() do
		if other == player then
			continue
		end
		local key = pairKey(player, other)
		if checkedPairs[key] then
			continue
		end
		checkedPairs[key] = true
		task.spawn(function()
			local ok, friends = false, false
			for attempt = 1, Config.Social.FriendCheckAttempts do
				ok, friends = isFriend(player, other)
				-- Either may have left while the lookup yielded.
				if ok or not bothPresent(player, other, key) then
					break
				end
				if attempt < Config.Social.FriendCheckAttempts then
					task.wait(Config.Social.FriendCheckRetryDelay)
					if not bothPresent(player, other, key) then
						break
					end
				end
			end
			if not ok then
				-- Lookup kept failing: forget the pair so the next checkFriends pass (next join) re-checks it.
				if bothPresent(player, other, key) then
					checkedPairs[key] = nil
				end
				return
			end
			if not friends or not bothPresent(player, other, key) then
				return
			end
			if friendPairs[key] then
				return
			end
			friendPairs[key] = { a = player, b = other }
			friendCount[player] = (friendCount[player] or 0) + 1
			friendCount[other] = (friendCount[other] or 0) + 1
			applyBonus(player)
			applyBonus(other)
		end)
	end
end

local function onPlayerRemoving(player: Player)
	friendCount[player] = nil
	local affected: { [Player]: boolean } = {}
	for key, pair in friendPairs do
		if pair.a == player or pair.b == player then
			friendPairs[key] = nil
			local other = if pair.a == player then pair.b else pair.a
			affected[other] = true
		end
	end
	for key in checkedPairs do
		local ids = string.split(key, ":")
		local mine = tostring(player.UserId)
		if ids[1] == mine or ids[2] == mine then
			checkedPairs[key] = nil
		end
	end
	-- Recount remaining players from the pair set.
	for other in affected do
		local count = 0
		for _, pair in friendPairs do
			if pair.a == other or pair.b == other then
				count += 1
			end
		end
		friendCount[other] = if count > 0 then count else nil
		applyBonus(other)
	end
end

-- State ---------------------------------------------------------------------------------------------

local function provide(player: Player, profile: Profile): any
	local social = today(profile)
	local gifted: { [string]: boolean } = {}
	for key in social.gifts do
		gifted[key] = true
	end
	return {
		GiftsLeft = math.max(0, S.GiftPerDay - countKeys(social.gifts)),
		SplashesLeft = math.max(0, S.SplashPerDay - countKeys(social.splashes)),
		Gifted = gifted,
		Friends = friendCount[player] or 0,
		FriendBonus = bonusFor(player),
	}
end

function SocialService.init()
	StateService.provide(STATE_KEY, provide)
	StatService.addSource("friends", function(player: Player, _profile: Profile, d: StatService.Derived)
		d.PoolMult *= 1 + bonusFor(player)
	end)
end

function SocialService.start()
	for index = 1, #Config.Cove.Centers do
		addSplashPrompt(index)
	end

	Remotes.event("SendGift").OnServerEvent:Connect(onSendGift)
	Remotes.event("VisitCove").OnServerEvent:Connect(onVisitCove)

	Players.PlayerAdded:Connect(function(player: Player)
		task.spawn(checkFriends, player)
	end)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		task.spawn(checkFriends, player)
	end
end

return SocialService
