--!strict
-- Catch rules, session bucket and catch XP (GDD 3.4, 3.5, 12.3). The server decides everything:
-- distance, bucket size, species and variant are never taken from the client.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local WorldClock = require(Shared:WaitForChild("WorldClock"))
local WorldMods = require(Shared:WaitForChild("WorldMods"))
local GlimInfo = require(Shared:WaitForChild("GlimInfo"))
local ZonesData = require(Shared:WaitForChild("Data"):WaitForChild("Zones"))
local ServerRoot = script.Parent.Parent
local Bus = require(ServerRoot:WaitForChild("Bus"))
local RateLimit = require(ServerRoot:WaitForChild("RateLimit"))
local Roll = require(ServerRoot:WaitForChild("Roll"))
local Util = require(ServerRoot:WaitForChild("Util"))
local DataService = require(script.Parent:WaitForChild("DataService"))
local StateService = require(script.Parent:WaitForChild("StateService"))
local StatService = require(script.Parent:WaitForChild("StatService"))
local ProgressService = require(script.Parent:WaitForChild("ProgressService"))

export type BucketItem = { s: string, v: string, p: number, l: number }

export type ToolMods = {
	HoldMult: number,
	XpMult: number,
	PearlMult: number,
	CooldownMult: number,
	RadiusMult: number,
	DurationMult: number,
	PowerMult: number,
}

export type ToolModsProvider = (player: Player, family: string) -> ToolMods

-- Node contract from SpawnService (GDD 12.3); only the fields read here are typed.
export type Node = {
	Zone: ZonesData.Zone,
	Area: ZonesData.Area,
	Part: BasePart,
	Tier: string,
	SpeciesId: string?,
	VariantId: string?,
	Alive: boolean,
	Consume: () -> (),
	[string]: any,
}

type Profile = { [string]: any }

local BUCKET_ATTRIBUTE = "Bucket"
local RATE_KEY = "catch"
local RARE_ORDER = 3 -- Rare or better (GDD 12.8)
local HIGH_GROUP = "High"
local FULL_TEXT = "Bucket full! Bring them home"
local XP_SOURCE = "catch"

local CatchService = {}

local buckets: { [Player]: { BucketItem } } = {}
local lastFullToast: { [Player]: number } = {}
local lastLevelToast: { [Player]: number } = {}
-- Nodes whose catch is in progress (set and cleared inside one tryCatch call, so it never grows).
local claiming: { [Node]: boolean } = {}
-- Second half of tryCatch (after the node is claimed); assigned below.
local commit: (
	Player,
	Node,
	Profile,
	BasePart,
	GlimInfo.SpeciesRow,
	GlimInfo.RarityRow,
	string,
	string,
	string,
	StatService.Derived,
	{ BucketItem }
) -> boolean

local function defaultToolMods(_player: Player, _family: string): ToolMods
	return {
		HoldMult = 1,
		XpMult = 1,
		PearlMult = 1,
		CooldownMult = 1,
		RadiusMult = 1,
		DurationMult = 1,
		PowerMult = 1,
	}
end

local toolModsProvider: ToolModsProvider = defaultToolMods

local toast = Util.toaster("CatchService")

-- Toast at most once per FullToastInterval per player and per kind of message.
local function throttledToast(store: { [Player]: number }, player: Player, text: string)
	local now = os.clock()
	local last = store[player]
	if last and now - last < Config.Catch.FullToastInterval then
		return
	end
	store[player] = now
	toast(player, text, "bad")
end

local rootOf = Util.rootOf

local function hasBuddy(player: Player, position: Vector3): boolean
	for _, other in Players:GetPlayers() do
		if other ~= player then
			local root = rootOf(other)
			if root and (root.Position - position).Magnitude <= Config.Catch.BuddyRadius then
				return true
			end
		end
	end
	return false
end

local function bucketOf(player: Player): { BucketItem }
	local bucket = buckets[player]
	if not bucket then
		bucket = {}
		if player.Parent == Players then
			buckets[player] = bucket
		end
	end
	return bucket
end

local function updateAttribute(player: Player)
	local bucket = buckets[player]
	local keys: { string } = {}
	if bucket then
		for _, item in bucket do
			table.insert(keys, GlimInfo.key(item.s, item.v))
		end
	end
	player:SetAttribute(BUCKET_ATTRIBUTE, table.concat(keys, ","))
end

local num = Util.num

function CatchService.setToolModsProvider(fn: ToolModsProvider)
	toolModsProvider = fn
end

function CatchService.toolMods(player: Player, family: string): ToolMods
	local ok, result = pcall(toolModsProvider, player, family)
	if ok and type(result) == "table" then
		return result
	end
	if not ok then
		warn(`[CatchService] tool mods provider failed: {tostring(result)}`)
	end
	return defaultToolMods(player, family)
end

function CatchService.getBucket(player: Player): { BucketItem }
	return bucketOf(player)
end

function CatchService.takeBucket(player: Player): { BucketItem }
	local items = buckets[player] or {}
	if player.Parent == Players then
		buckets[player] = {}
		player:SetAttribute(BUCKET_ATTRIBUTE, "")
		StateService.sync(player, "bucket")
	else
		buckets[player] = nil
	end
	return items
end

function CatchService.tryCatch(player: Player, node: Node): boolean
	-- 1. profile loaded
	local profile: Profile? = DataService.get(player)
	if not profile then
		return false
	end
	-- 2. node alive
	if not node or not node.Alive or claiming[node] then
		return false
	end
	-- 3. distance from the server-side character root
	-- NOTE: task T13 orders distance before the level check (GDD 3.4 lists level first);
	-- this way, players far away from a locked zone get no "Reach level" toast.
	local root = rootOf(player)
	local part = node.Part
	if not root or not part or (root.Position - part.Position).Magnitude > Config.Catch.MaxDistance then
		return false
	end
	-- 4. zone unlock level
	local zone = node.Zone
	local area = node.Area
	local level = num(profile.level, 1)
	if level < zone.UnlockLevel then
		throttledToast(lastLevelToast, player, `Reach level {zone.UnlockLevel} to catch here`)
		return false
	end
	-- 5. catch interval
	if not RateLimit.check(player, RATE_KEY, Config.Catch.MinInterval) then
		return false
	end
	-- 6. bucket space
	local derived = StatService.get(player)
	local bucket = bucketOf(player)
	if #bucket >= derived.BucketCap then
		throttledToast(lastFullToast, player, FULL_TEXT)
		return false
	end

	-- Species and variant (server decides).
	local row = if node.SpeciesId then GlimInfo.species(node.SpeciesId) else Roll.species(zone, area, node.Tier)
	if not row then
		return false
	end
	local rarity = Config.Glims.Rarity[row.Rarity]
	if not rarity then
		return false
	end
	local speciesId = row.Id
	local variantId = node.VariantId or Roll.variant(row)
	local key = GlimInfo.key(speciesId, variantId)

	-- Claim the node before the first yield (Bus listeners run inside addXp): from the Alive/claim check above to
	-- here nothing yields, so a concurrent tryCatch on the same node returns false. Consume stays after the fallible
	-- work, so an error still leaves the node alive; the claim is released on every path and the error re-raised.
	claiming[node] = true
	local ok, result = pcall(commit, player, node, profile, root, row, rarity, speciesId, variantId, key, derived, bucket)
	claiming[node] = nil
	if not ok then
		error(result, 0)
	end
	return result
end

commit = function(
	player: Player,
	node: Node,
	profile: Profile,
	root: BasePart,
	row: GlimInfo.SpeciesRow,
	rarity: GlimInfo.RarityRow,
	speciesId: string,
	variantId: string,
	key: string,
	derived: StatService.Derived,
	bucket: { BucketItem }
): boolean
	local zone = node.Zone
	local area = node.Area

	-- Journal.
	if type(profile.glims) ~= "table" then
		profile.glims = {}
	end
	local stats = Util.statsOf(profile)
	local before = num(profile.glims[key], 0)
	local isNew = before == 0
	local count = before + 1
	profile.glims[key] = count
	stats.catches = num(stats.catches, 0) + 1

	-- XP (GDD 3.4).
	local family = zone.Family
	local tool = CatchService.toolMods(player, family)
	local mods = WorldMods.get()
	local night = WorldClock.isNight()
	local high = WorldClock.tide().Group == HIGH_GROUP
	local rested = num(profile.rested, 0) > 0
	if rested then
		profile.rested = math.max(0, num(profile.rested, 0) - 1)
	end
	local masteryRank = if type(profile.masteryRank) == "table" then num(profile.masteryRank[family], 0) else 0
	local xp = rarity.Xp
		* zone.XpMult
		* (area.XpMult or 1)
		* (if isNew then Config.Levels.NewMult else 1)
		* derived.XpMult
		* tool.XpMult
		* (if night then derived.NightXpMult else derived.DayXpMult)
		* (if hasBuddy(player, root.Position) then derived.BuddyXpMult else derived.SoloXpMult)
		* (if rested then Config.Catch.RestedMult else 1)
		* (1 + Config.Catch.MasteryXpPerRank * masteryRank)
		* mods.Xp
	local xpGain = math.max(1, math.floor(xp + 0.5))
	ProgressService.addXp(player, xpGain, XP_SOURCE)

	-- Bucket (GDD 3.5): pearls fixed at catch time.
	local item: BucketItem = {
		s = speciesId,
		v = variantId,
		p = GlimInfo.releasePearls(key) * zone.PearlMult * (area.PearlMult or 1) * tool.PearlMult,
		l = GlimInfo.points(speciesId),
	}
	table.insert(bucket, item)

	node.Consume()

	local ok, err = pcall(function()
		Remotes.event("CatchResult"):FireClient(player, {
			Species = speciesId,
			Variant = variantId,
			IsNew = isNew,
			Xp = xpGain,
			Count = #bucket,
			Cap = derived.BucketCap,
			Bond = GlimInfo.stars(count),
		})
	end)
	if not ok then
		warn(`[CatchService] CatchResult failed: {tostring(err)}`)
	end

	updateAttribute(player)
	StateService.sync(player, "bucket", "glims", "counts")

	Bus.fire(player, "Catch", 1, {
		Species = speciesId,
		Variant = variantId,
		Rarity = row.Rarity,
		ZoneId = zone.Id,
		Family = family,
		IsNew = isNew,
		Night = night,
		High = high,
	})
	if rarity.Order >= RARE_ORDER then
		Bus.fire(player, "CatchRare", 1)
	end
	if night then
		Bus.fire(player, "CatchNight", 1)
	end
	if high then
		Bus.fire(player, "CatchHigh", 1)
	end
	Bus.fire(player, "CatchZone:" .. zone.Id, 1)
	if isNew then
		Bus.fire(player, "Discover", 1, { Key = key })
	end
	return true
end

local function onPlayerRemoving(player: Player)
	-- NOTE: deferred so DataService.onLeaving callbacks (e.g. the silent delivery before the save,
	-- GDD 3.5) can still read the bucket regardless of PlayerRemoving connection order.
	task.defer(function()
		buckets[player] = nil
		lastFullToast[player] = nil
		lastLevelToast[player] = nil
	end)
end

function CatchService.init()
	StateService.provide("bucket", function(player: Player, _profile: Profile): any
		local view: { { s: string, v: string } } = {}
		local bucket = buckets[player]
		if bucket then
			for _, item in bucket do
				table.insert(view, { s = item.s, v = item.v })
			end
		end
		return view
	end)
	StateService.provide("counts", function(_player: Player, profile: Profile): any
		return profile.stats
	end)
end

function CatchService.start()
	Players.PlayerRemoving:Connect(onPlayerRemoving)
end

return CatchService
