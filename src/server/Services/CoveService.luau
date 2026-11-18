--!strict
-- Cove economy (GDD 3.5, 3.6, 12.3, 12.7): bucket delivery at the own pool, residents, pool production
-- into the clam (online and offline), clam collection (prompt and AutoCollect) and the "traits" stat source.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local WorldMods = require(Shared:WaitForChild("WorldMods"))
local GlimInfo = require(Shared:WaitForChild("GlimInfo"))
local ServerRoot = script.Parent.Parent
local Bus = require(ServerRoot:WaitForChild("Bus"))
local Pets = require(ServerRoot:WaitForChild("Pets"))
local RateLimit = require(ServerRoot:WaitForChild("RateLimit"))
local Util = require(ServerRoot:WaitForChild("Util"))
local DataService = require(script.Parent:WaitForChild("DataService"))
local StateService = require(script.Parent:WaitForChild("StateService"))
local StatService = require(script.Parent:WaitForChild("StatService"))
local EconomyService = require(script.Parent:WaitForChild("EconomyService"))
local PlotService = require(script.Parent:WaitForChild("PlotService"))
local CatchService = require(script.Parent:WaitForChild("CatchService"))

type Profile = { [string]: any }

local C = Config.Cove
local P = Config.Pets
local PROMPT_NAME = "CollectPrompt"
local PROMPT_ACTION = "Collect"
local PROMPT_OBJECT = "Pearl Clam"
local RATE_SET_RESIDENT = "SetResident"
local RATE_CLAM = "clam"
local SOURCE_CLAM = "clam"
local SOURCE_DELIVER = "deliver"
local SECONDS_PER_MINUTE = 60
local EMPTY = ""

local CoveService = {}

local offlineGains: { [Player]: number } = {}
local lastAuto: { [Player]: number } = {}
-- T157: set by PetService (CoveService never requires it); called after a placed resident left its pet slot.
local petCleared: ((Player) -> ())? = nil

local num = Util.num

local function residentsOf(profile: Profile): { string }
	if type(profile.residents) ~= "table" then
		profile.residents = {}
	end
	return profile.residents
end

local function slotCount(player: Player): number
	return math.floor(StatService.get(player).PoolSlots)
end

local function residentAt(residents: { string }, slot: number): string
	local key = residents[slot]
	return if type(key) == "string" then key else EMPTY
end

-- Slots 1..PoolSlots, "" for empty (state key "residents").
-- T158: unlocked pet slots 1..n (Derived.PetSlots, clamped to the stored slots).
local function petSlotCount(d: StatService.Derived): number
	return math.clamp(math.floor(d.PetSlots), 0, P.MaxSlots)
end

local function slotView(player: Player, profile: Profile): { string }
	local residents = residentsOf(profile)
	local view: { string } = {}
	for slot = 1, slotCount(player) do
		view[slot] = residentAt(residents, slot)
	end
	return view
end

local function capOf(player: Player, rate: number): number
	return rate * StatService.get(player).ClamCapMinutes
end

-- Adds pearls to the clam; the cap limits growth but never lowers what is already stored.
-- A NaN / inf amount or cap (broken stats) adds nothing, so NaN never reaches profile.pendingPearls.
local function addCapped(profile: Profile, amount: number, cap: number): number
	local before = num(profile.pendingPearls, 0)
	if not Util.finite(amount) or not Util.finite(cap) then
		return 0
	end
	local gain = math.max(0, amount)
	local after = math.min(math.max(cap, before), before + gain)
	profile.pendingPearls = after
	return after - before
end

-- Writes the owner's plot attributes and syncs "pool".
local function publish(player: Player, profile: Profile)
	local plot = PlotService.getPlot(player)
	if plot then
		local residents = residentsOf(profile)
		local keys: { string } = {}
		for i = 1, #residents do
			keys[i] = residentAt(residents, i)
		end
		plot.Model:SetAttribute("Pending", math.floor(num(profile.pendingPearls, 0)))
		plot.Model:SetAttribute("Residents", table.concat(keys, ","))
	end
	StateService.sync(player, "pool")
end

function CoveService.rate(player: Player): number
	local profile = DataService.get(player)
	if not profile then
		return 0
	end
	local residents = residentsOf(profile)
	local glims = if type(profile.glims) == "table" then profile.glims else {}
	local sum = 0
	for slot = 1, slotCount(player) do
		local key = residentAt(residents, slot)
		if key ~= EMPTY then
			sum += GlimInfo.poolRate(key, num(glims[key], 0))
		end
	end
	-- T158: pets in unlocked slots give BonusMult x their resident rate. A key is never both a resident and a
	-- pet (T157), so nothing is counted twice; locked slots (> PetSlots) give nothing.
	local derived = StatService.get(player)
	local pets = Pets.petsOf(profile)
	for slot = 1, petSlotCount(derived) do
		local key = pets[slot]
		if key ~= EMPTY then
			sum += GlimInfo.poolRate(key, num(glims[key], 0)) * P.BonusMult
		end
	end
	local rate = sum * derived.PoolMult * WorldMods.get().Pearls
	local boosts = profile.boosts
	if type(boosts) == "table" and num(boosts.pearlUntil, 0) > os.time() then
		rate *= C.PearlBoostMult
	end
	return rate
end

function CoveService.accrue(player: Player)
	local profile = DataService.get(player)
	if not profile then
		return
	end
	local now = os.time()
	local last = num(profile.lastAccrue, 0)
	local dt = if last == 0 then 0 else math.max(0, now - last)
	local rate = CoveService.rate(player)
	addCapped(profile, rate * dt / SECONDS_PER_MINUTE, capOf(player, rate))
	profile.lastAccrue = now
	publish(player, profile)
end

function CoveService.addMinutes(player: Player, minutes: number)
	local profile = DataService.get(player)
	if not profile or type(minutes) ~= "number" or minutes ~= minutes or minutes <= 0 then
		return
	end
	local rate = CoveService.rate(player)
	addCapped(profile, rate * minutes, capOf(player, rate))
	publish(player, profile)
end

-- Re-syncs "residents" (slot count follows Derived.PoolSlots) and "pool" (rate/cap follow Derived stats).
-- Call after StatService.recompute changed stats outside a resident change, e.g. a Pool Nook upgrade.
function CoveService.refresh(player: Player)
	if not DataService.get(player) then
		return
	end
	StateService.sync(player, "residents")
	CoveService.accrue(player)
end

function CoveService.offlineGain(player: Player): number
	return offlineGains[player] or 0
end

local function collect(player: Player)
	local profile = DataService.get(player)
	if not profile then
		return
	end
	CoveService.accrue(player)
	local n = math.floor(num(profile.pendingPearls, 0))
	if n < 1 then
		return
	end
	EconomyService.addPearls(player, n, SOURCE_CLAM)
	profile.pendingPearls = num(profile.pendingPearls, 0) - n
	Bus.fire(player, "CollectPearls", 1, { Pearls = n })
	publish(player, profile)
end

local function deliverItems(player: Player, silent: boolean)
	local profile = DataService.get(player)
	if not profile then
		return
	end
	local items = CatchService.takeBucket(player)
	if #items == 0 then
		return
	end
	local derived = StatService.get(player)
	local full = #items >= derived.BucketCap
	local sumP, points = 0, 0
	local view: { { s: string, v: string } } = {}
	for _, item in items do
		sumP += num(item.p, 0)
		points += num(item.l, 0)
		table.insert(view, { s = item.s, v = item.v })
	end
	local pearls = sumP * derived.PearlMult * WorldMods.get().Pearls * (if full then C.FullBonus else 1)
	local paid = math.floor(pearls)
	EconomyService.addPearls(player, pearls, SOURCE_DELIVER)

	local stats = Util.statsOf(profile)
	stats.delivered = num(stats.delivered, 0) + #items

	Bus.fire(player, "Deliver", #items, { Points = points, Pearls = paid })
	if full then
		Bus.fire(player, "FullBucket", 1)
	end
	if not silent and player.Parent == Players then
		local ok, err = pcall(function()
			Remotes.event("DeliverResult"):FireClient(player, {
				Items = view,
				Pearls = paid,
				Full = full,
				Points = points,
			})
		end)
		if not ok then
			warn(`[CoveService] DeliverResult failed: {tostring(err)}`)
		end
	end
	StateService.sync(player, "counts")
end

function CoveService.deliver(player: Player)
	deliverItems(player, false)
end

-- Stores key in slot (gaps before it become ""), with accrual before and after the rate change.
-- vacate: a slot emptied in the same change (the key moves from there), so both slots update in one sync.
local function place(player: Player, profile: Profile, slot: number, key: string, vacate: number?)
	CoveService.accrue(player)
	local residents = residentsOf(profile)
	if vacate ~= nil and vacate ~= slot then
		residents[vacate] = EMPTY
	end
	for i = 1, slot - 1 do
		if type(residents[i]) ~= "string" then
			residents[i] = EMPTY
		end
	end
	residents[slot] = key
	StatService.recompute(player)
	StateService.sync(player, "residents")
	CoveService.accrue(player)
end

local function onSetResident(player: Player, slot: any, key: any)
	-- slot: whole number, range-checked against PoolSlots below; key: "" (empty the slot) or an owned glim key.
	if not Util.isInt(slot) or not Util.isString(key) then
		return
	end
	if not RateLimit.check(player, RATE_SET_RESIDENT) then
		return
	end
	local profile = DataService.get(player)
	if not profile then
		return
	end
	local slots = slotCount(player)
	if slot < 1 or slot > slots then
		return
	end
	local residents = residentsOf(profile)
	local from: number? = nil
	if key ~= EMPTY then
		if not GlimInfo.valid(key) then
			return
		end
		local glims = if type(profile.glims) == "table" then profile.glims else {}
		if num(glims[key], 0) < 1 then
			return
		end
		-- A key that sits in another slot moves here: that slot is emptied in the same change.
		for other = 1, slots do
			if other ~= slot and residentAt(residents, other) == key then
				from = other
				break
			end
		end
	end
	if residentAt(residents, slot) == key then
		return
	end
	-- T157: a key is a resident or a pet, never both. Cleared before place, so its first accrue still runs
	-- at the old stats and its recompute already sees the empty pet slot.
	local wasPet = key ~= EMPTY and Pets.clear(profile, key)
	place(player, profile, slot, key, from)
	local callback = petCleared
	if wasPet and callback then
		callback(player)
	end
end

-- T157: empties every pool slot holding key (an active slot through place, so pool accrual and the
-- "residents" sync stay correct). Returns true when a slot changed.
function CoveService.removeResident(player: Player, key: string): boolean
	local profile = DataService.get(player)
	if not profile or key == EMPTY then
		return false
	end
	local residents = residentsOf(profile)
	local slots = slotCount(player)
	local active: number? = nil
	local changed = false
	for slot = 1, #residents do
		if residentAt(residents, slot) == key then
			if slot <= slots and active == nil then
				active = slot
			else
				residents[slot] = EMPTY -- inactive slot (or a duplicate): no effect on rate or stats
				changed = true
			end
		end
	end
	if active then
		place(player, profile, active, EMPTY)
		return true
	end
	return changed
end

-- T157: PetService registers its refresh here (avoids a CoveService -> PetService require cycle).
function CoveService.onPetCleared(fn: (Player) -> ())
	petCleared = fn
end

local function onDiscover(player: Player, ctx: { [string]: any }?)
	local key = if ctx then ctx.Key else nil
	if type(key) ~= "string" or key == EMPTY then
		return
	end
	local profile = DataService.get(player)
	if not profile then
		return
	end
	if Pets.slotOf(profile, key) then
		return -- T157: a pet never auto-joins the pool
	end
	local residents = residentsOf(profile)
	local slots = slotCount(player)
	for slot = 1, slots do
		if residentAt(residents, slot) == key then
			return
		end
	end
	for slot = 1, slots do
		if residentAt(residents, slot) == EMPTY then
			place(player, profile, slot, key)
			return
		end
	end
end

-- Adds the archetype trait of key's species to d, every value x mult.
local function addTrait(d: StatService.Derived, key: string, mult: number)
	local speciesId = GlimInfo.split(key)
	local trait = GlimInfo.trait(speciesId)
	if not trait then
		return
	end
	if trait.ClamMinutes then
		d.ClamCapMinutes += trait.ClamMinutes * mult
	end
	if trait.XpAdd then
		d.XpMult += trait.XpAdd * mult
	end
	if trait.LighthouseAdd then
		d.LighthouseMult += trait.LighthouseAdd * mult
	end
	if trait.SpeedAdd then
		d.WalkSpeed += trait.SpeedAdd * mult
	end
end

local function traitsSource(_player: Player, profile: Profile, d: StatService.Derived)
	local residents = if type(profile.residents) == "table" then profile.residents else {}
	for slot = 1, math.floor(d.PoolSlots) do
		local key = residentAt(residents, slot)
		if key ~= EMPTY then
			addTrait(d, key, 1)
		end
	end
end

-- T158: pets in unlocked slots add BonusMult x their trait values; locked slots (> PetSlots) give nothing.
-- NOTE: registered in start() (a separate "petTraits" source), because d.PetSlots is set by the "passes"
-- source, which MonetizationService registers in init after CoveService. Sources that run between "traits"
-- and "petTraits" (e.g. the Keeper pass ClamCapMinutes multiplier) therefore do not scale the pet trait values.
local function petTraitsSource(_player: Player, profile: Profile, d: StatService.Derived)
	local pets = Pets.petsOf(profile)
	for slot = 1, petSlotCount(d) do
		local key = pets[slot]
		if key ~= EMPTY then
			addTrait(d, key, P.BonusMult)
		end
	end
end

local function onLoaded(player: Player, profile: Profile)
	-- StatService registers its onLoaded (recompute) earlier in ORDER, so Derived already includes upgrades and traits.
	local last = num(profile.lastAccrue, 0)
	local now = os.time()
	local gained = 0
	if last > 0 then
		local away = math.min(math.max(0, now - last), C.OfflineMaxSeconds)
		local rate = CoveService.rate(player)
		gained = addCapped(profile, rate * away / SECONDS_PER_MINUTE * C.OfflineRate, capOf(player, rate))
	end
	offlineGains[player] = gained
	profile.lastAccrue = now
	StateService.sync(player, "residents")
	publish(player, profile)
end

local function onLeaving(player: Player, _profile: Profile)
	deliverItems(player, true)
	CoveService.accrue(player)
end

local function onClamTriggered(index: number, player: Player)
	if PlotService.ownerOf(index) ~= player then
		return
	end
	if not RateLimit.check(player, RATE_CLAM) then
		return
	end
	collect(player)
end

local function setupClamPrompts()
	for index = 1, #C.Centers do
		local plot = PlotService.getPlotByIndex(index)
		if not plot or not plot.Clam then
			warn(`[CoveService] plot {index} has no clam`)
			continue
		end
		local prompt = Instance.new("ProximityPrompt")
		prompt.Name = PROMPT_NAME
		prompt.ActionText = PROMPT_ACTION
		prompt.ObjectText = PROMPT_OBJECT
		prompt.HoldDuration = 0
		prompt.MaxActivationDistance = C.ClamPromptDistance
		prompt.RequiresLineOfSight = false
		prompt.Parent = plot.Clam
		prompt.Triggered:Connect(function(player: Player)
			onClamTriggered(index, player)
		end)
	end
end

local function accrueLoop()
	while true do
		task.wait(C.AccrueInterval)
		local now = os.time() -- wall clock, same as accrue
		for _, player in Players:GetPlayers() do
			if not DataService.get(player) then
				continue
			end
			local ok, err = pcall(function()
				CoveService.accrue(player)
				if StatService.get(player).AutoCollect then
					local last = lastAuto[player]
					if not last then
						lastAuto[player] = now
					elseif now - last >= C.AutoCollectInterval then
						lastAuto[player] = now
						collect(player)
					end
				end
			end)
			if not ok then
				warn(`[CoveService] accrue failed for {player.Name}: {tostring(err)}`)
			end
		end
	end
end

local function deliverLoop()
	while true do
		task.wait(C.DeliverInterval)
		for _, player in Players:GetPlayers() do
			if #CatchService.getBucket(player) == 0 then
				continue
			end
			local plot = PlotService.getPlot(player)
			local root = Util.rootOf(player)
			if plot and root and (root.Position - plot.PoolCenter).Magnitude <= C.DeliverRadius then
				local ok, err = pcall(CoveService.deliver, player)
				if not ok then
					warn(`[CoveService] deliver failed for {player.Name}: {tostring(err)}`)
				end
			end
		end
	end
end

function CoveService.init()
	StateService.provide("residents", function(player: Player, profile: Profile): any
		return slotView(player, profile)
	end)
	StateService.provide("pool", function(player: Player, profile: Profile): any
		local rate = CoveService.rate(player)
		local pending = num(profile.pendingPearls, 0)
		local cap = capOf(player, rate)
		return {
			Pending = math.floor(pending),
			Rate = rate,
			Cap = cap,
			-- Computed from the unfloored values: Cap can be fractional, so the floored Pending may never reach it.
			Full = cap > 0 and pending >= cap,
		}
	end)
	StatService.addSource("traits", traitsSource)
end

function CoveService.start()
	-- After every init, so "passes" (Derived.PetSlots) has already been registered and runs first.
	StatService.addSource("petTraits", petTraitsSource)
	setupClamPrompts()

	Remotes.event("SetResident").OnServerEvent:Connect(onSetResident)

	Bus.on(function(player: Player, event: string, _amount: number, ctx: { [string]: any }?)
		if event == "Discover" then
			onDiscover(player, ctx)
		elseif event == "BuyUpgrade" then
			-- UpgradeService fires this right after StatService.recompute (which only syncs "stats"),
			-- so PoolSlots / PoolMult / ClamCapMinutes changes reach "residents" and "pool" here.
			CoveService.refresh(player)
		end
	end)

	DataService.onLoaded(onLoaded)
	DataService.onLeaving(onLeaving)

	-- Plot attributes for players whose plot is assigned after their profile loaded.
	PlotService.onAssigned(function(player: Player, _plot)
		local profile = DataService.get(player)
		if profile then
			publish(player, profile)
		end
	end)

	Players.PlayerRemoving:Connect(function(player: Player)
		-- Deferred so DataService.onLeaving (silent delivery and final accrue) runs first.
		task.defer(function()
			offlineGains[player] = nil
			lastAuto[player] = nil
		end)
	end)

	task.spawn(accrueLoop)
	task.spawn(deliverLoop)
end

return CoveService
