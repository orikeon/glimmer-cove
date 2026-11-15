--!strict
-- Loadout (GDD 5.2, 5.3, 5.8): tool sidegrades per family, charms in Derived.CharmSlots slots, presets.
-- Remotes BuyGear, EquipGear, SavePreset, ApplyPreset. No tool or charm touches spawn or variant odds.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local ToolsData = require(Shared:WaitForChild("Data"):WaitForChild("Tools"))
local CharmsData = require(Shared:WaitForChild("Data"):WaitForChild("Charms"))
local Bus = require(script.Parent.Parent:WaitForChild("Bus"))
local RateLimit = require(script.Parent.Parent:WaitForChild("RateLimit"))
local DataService = require(script.Parent:WaitForChild("DataService"))
local StateService = require(script.Parent:WaitForChild("StateService"))
local StatService = require(script.Parent:WaitForChild("StatService"))
local EconomyService = require(script.Parent:WaitForChild("EconomyService"))
local CatchService = require(script.Parent:WaitForChild("CatchService"))
local AbilityService = require(script.Parent:WaitForChild("AbilityService"))

type Profile = { [string]: any }
type ToolRow = ToolsData.Tool
type CharmRow = CharmsData.Charm
type ToolMods = CatchService.ToolMods

local KIND_TOOL = "Tool"
local KIND_CHARM = "Charm"
local NOT_ENOUGH_TEXT = "Not enough pearls"
local TOOL_MOD_FIELDS: { string } =
	{ "HoldMult", "XpMult", "PearlMult", "CooldownMult", "RadiusMult", "DurationMult", "PowerMult" }
local CHARM_MULT_FIELDS: { string } = {
	"XpMult", "PearlMult", "PoolMult", "LighthouseMult", "NightXpMult", "DayXpMult", "BuddyXpMult", "SoloXpMult",
}

local TOOLS = Config.Tools :: { ToolRow }
local CHARMS = Config.Charms :: { CharmRow }
local LOADOUT = Config.Loadout

local LoadoutService = {}

local toolById: { [string]: ToolRow } = {}
for _, row in TOOLS do
	toolById[row.Id] = row
end
local charmById: { [string]: CharmRow } = {}
for _, row in CHARMS do
	charmById[row.Id] = row
end

local function toast(player: Player, text: string, kind: string)
	local ok, err = pcall(function()
		Remotes.event("Toast"):FireClient(player, { Text = text, Kind = kind })
	end)
	if not ok then
		warn(`[LoadoutService] toast failed: {tostring(err)}`)
	end
end

local function levelOf(profile: Profile): number
	return if type(profile.level) == "number" then profile.level else 1
end

local function isIndex(value: any): boolean
	return typeof(value) == "number" and value == value and value % 1 == 0
end

local function validId(value: any): boolean
	return typeof(value) == "string" and #value <= Config.Remote.MaxStringLen
end

-- Repairs the saved shapes this service owns (GDD 12.9) and returns them.
local function toolsOf(profile: Profile): { Owned: { [string]: any }, Equipped: { [string]: any } }
	local t = profile.tools
	if type(t) ~= "table" then
		t = {}
		profile.tools = t
	end
	if type(t.Owned) ~= "table" then
		t.Owned = {}
	end
	if type(t.Equipped) ~= "table" then
		t.Equipped = {}
	end
	return t
end

local function charmsOf(profile: Profile): { Owned: { [string]: any }, Equipped: { any } }
	local c = profile.charms
	if type(c) ~= "table" then
		c = {}
		profile.charms = c
	end
	if type(c.Owned) ~= "table" then
		c.Owned = {}
	end
	if type(c.Equipped) ~= "table" then
		c.Equipped = {}
	end
	return c
end

local function presetsOf(profile: Profile): { any }
	if type(profile.presets) ~= "table" then
		profile.presets = {}
	end
	return profile.presets
end

function LoadoutService.ownsTool(profile: Profile, row: ToolRow): boolean
	return toolsOf(profile).Owned[row.Id] == true or (row.Price == 0 and levelOf(profile) >= row.Level)
end

local function ownsCharm(profile: Profile, row: CharmRow): boolean
	return charmsOf(profile).Owned[row.Id] == true
end

local function neutralMods(): ToolMods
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

-- Mods of the equipped, owned tool of `family` merged over neutral 1s (GDD 5.2).
function LoadoutService.toolMods(player: Player, family: string): ToolMods
	local out = neutralMods()
	local profile = DataService.get(player)
	if not profile then
		return out
	end
	local id = toolsOf(profile).Equipped[family]
	local row = if type(id) == "string" then toolById[id] else nil
	if not row or row.Family ~= family or not LoadoutService.ownsTool(profile, row) then
		return out
	end
	local mods = (row.Mods :: any) :: { [string]: number? }
	local dyn = out :: any
	for _, field in TOOL_MOD_FIELDS do
		local value = mods[field]
		if type(value) == "number" then
			dyn[field] = value
		end
	end
	return out
end

-- StatService source: charms in slots 1..CharmSlots, per-family tool hold, preset slots.
local function statSource(player: Player, profile: Profile, d: StatService.Derived)
	local equipped = charmsOf(profile).Equipped
	local seen: { [string]: boolean } = {}
	local dyn = d :: any
	for slot = 1, d.CharmSlots do
		local id = equipped[slot]
		local row = if type(id) == "string" then charmById[id] else nil
		if not row or seen[row.Id] or not ownsCharm(profile, row) then
			continue
		end
		seen[row.Id] = true
		local mods = (row.Mods :: any) :: { [string]: number? }
		local bucketAdd = mods.BucketAdd
		if type(bucketAdd) == "number" then
			d.BucketCap += bucketAdd
		end
		local speedAdd = mods.SpeedAdd
		if type(speedAdd) == "number" then
			d.WalkSpeed += speedAdd
		end
		for _, field in CHARM_MULT_FIELDS do
			local mult = mods[field]
			if type(mult) == "number" then
				dyn[field] *= mult
			end
		end
	end

	for _, family in LOADOUT.Families do
		d.ToolHold[family] = LoadoutService.toolMods(player, family).HoldMult
	end

	if levelOf(profile) >= Config.Unlocks.Presets then
		d.PresetSlots = LOADOUT.Presets
	end
end

local function afterChange(player: Player)
	StatService.recompute(player)
	AbilityService.resync(player)
	StateService.sync(player, "tools", "charms", "presets")
end

local function onBuyGear(player: Player, kind: any, id: any)
	if (kind ~= KIND_TOOL and kind ~= KIND_CHARM) or not validId(id) or #id == 0 then
		return
	end
	if not RateLimit.check(player, "BuyGear", LOADOUT.RateInterval) then
		return
	end
	local profile = DataService.get(player)
	if not profile then
		return
	end

	local price: number
	local owned: { [string]: any }
	if kind == KIND_TOOL then
		local row = toolById[id]
		if not row or levelOf(profile) < row.Level or LoadoutService.ownsTool(profile, row) then
			return
		end
		price = row.Price
		owned = toolsOf(profile).Owned
	else
		local row = charmById[id]
		if not row or levelOf(profile) < row.Level or ownsCharm(profile, row) then
			return
		end
		price = row.Price
		owned = charmsOf(profile).Owned
	end

	if not EconomyService.spendPearls(player, price, Config.Telemetry.Transactions.Loadout) then
		toast(player, NOT_ENOUGH_TEXT, "bad")
		return
	end
	owned[id] = true
	afterChange(player)
end

local function onEquipGear(player: Player, kind: any, id: any, slot: any)
	if (kind ~= KIND_TOOL and kind ~= KIND_CHARM) or not validId(id) then
		return
	end
	if not RateLimit.check(player, "EquipGear", LOADOUT.RateInterval) then
		return
	end
	local profile = DataService.get(player)
	if not profile then
		return
	end

	if kind == KIND_TOOL then
		local row = toolById[id]
		if not row or not LoadoutService.ownsTool(profile, row) then
			return
		end
		-- Charge time before the swap at the old tool's cooldown (T80).
		AbilityService.settle(player)
		toolsOf(profile).Equipped[row.Family] = row.Id
		afterChange(player)
		return
	end

	local slots = StatService.get(player).CharmSlots
	if not isIndex(slot) or slot < 1 or slot > slots then
		return
	end
	local equipped = charmsOf(profile).Equipped
	for i = 1, slot - 1 do
		if equipped[i] == nil then
			equipped[i] = ""
		end
	end
	if id == "" then
		equipped[slot] = ""
		afterChange(player)
		return
	end
	local row = charmById[id]
	if not row or not ownsCharm(profile, row) then
		return
	end
	-- Already in another slot: move it (empty the old slot) in the same request (T110).
	for i = 1, slots do
		if i ~= slot and equipped[i] == id then
			equipped[i] = ""
		end
	end
	equipped[slot] = id
	afterChange(player)
end

local function presetIndex(player: Player, index: any): number?
	if not isIndex(index) or index < 1 or index > StatService.get(player).PresetSlots then
		return nil
	end
	return index
end

local function onSavePreset(player: Player, index: any)
	if not isIndex(index) or not RateLimit.check(player, "SavePreset", LOADOUT.RateInterval) then
		return
	end
	local profile = DataService.get(player)
	local i = presetIndex(player, index)
	if not profile or not i then
		return
	end
	local presets = presetsOf(profile)
	for gap = 1, i - 1 do
		if presets[gap] == nil then
			presets[gap] = false
		end
	end
	presets[i] = {
		Tools = table.clone(toolsOf(profile).Equipped),
		Charms = table.clone(charmsOf(profile).Equipped),
	}
	afterChange(player)
end

local function onApplyPreset(player: Player, index: any)
	if not isIndex(index) or not RateLimit.check(player, "ApplyPreset", LOADOUT.RateInterval) then
		return
	end
	local profile = DataService.get(player)
	local i = presetIndex(player, index)
	if not profile or not i then
		return
	end
	local entry = presetsOf(profile)[i]
	if type(entry) ~= "table" then
		return
	end

	-- Charge time before the swap at the old tools' cooldowns (T80).
	AbilityService.settle(player)

	-- Tools: only rows that still exist, match the family and are owned.
	local presetTools = if type(entry.Tools) == "table" then entry.Tools else {}
	local toolsEquipped = toolsOf(profile).Equipped
	for _, family in LOADOUT.Families do
		local id = presetTools[family]
		local row = if type(id) == "string" then toolById[id] else nil
		if row and row.Family == family and LoadoutService.ownsTool(profile, row) then
			toolsEquipped[family] = row.Id
		end
	end

	-- Charms: only slots within CharmSlots; "" clears, owned ids equip, anything else keeps the current slot.
	local presetCharms = if type(entry.Charms) == "table" then entry.Charms else {}
	local equipped = charmsOf(profile).Equipped
	local slots = StatService.get(player).CharmSlots
	local nextSlots: { string } = {}
	for slot = 1, slots do
		local current = equipped[slot]
		local value = if type(current) == "string" then current else ""
		local id = presetCharms[slot]
		if id == "" then
			value = ""
		elseif type(id) == "string" then
			local row = charmById[id]
			if row and ownsCharm(profile, row) then
				value = row.Id
			end
		end
		nextSlots[slot] = value
	end
	-- Never leave the same charm in two slots (a kept slot may collide with an applied one).
	local seen: { [string]: boolean } = {}
	for slot = 1, slots do
		local value = nextSlots[slot]
		if value ~= "" then
			if seen[value] then
				nextSlots[slot] = ""
			else
				seen[value] = true
			end
		end
		equipped[slot] = nextSlots[slot]
	end
	afterChange(player)
end

-- Reward kinds Tool and Charm (GDD 12.3): mark the id owned.
local function grantTool(player: Player, reward: EconomyService.Reward, _source: string)
	local profile = DataService.get(player)
	local id = reward.Id
	if not profile or type(id) ~= "string" or not toolById[id] then
		warn(`[LoadoutService] unknown tool reward "{tostring(id)}"`)
		return
	end
	toolsOf(profile).Owned[id] = true
	StateService.sync(player, "tools")
end

local function grantCharm(player: Player, reward: EconomyService.Reward, _source: string)
	local profile = DataService.get(player)
	local id = reward.Id
	if not profile or type(id) ~= "string" or not charmById[id] then
		warn(`[LoadoutService] unknown charm reward "{tostring(id)}"`)
		return
	end
	charmsOf(profile).Owned[id] = true
	StateService.sync(player, "charms")
end

local function provideTools(_player: Player, profile: Profile): any
	local t = toolsOf(profile)
	local owned: { [string]: boolean } = {}
	for id, value in t.Owned do
		if value == true then
			owned[id] = true
		end
	end
	for _, row in TOOLS do
		if LoadoutService.ownsTool(profile, row) then
			owned[row.Id] = true
		end
	end
	return { Owned = owned, Equipped = table.clone(t.Equipped) }
end

local function provideCharms(_player: Player, profile: Profile): any
	local c = charmsOf(profile)
	return { Owned = table.clone(c.Owned), Equipped = table.clone(c.Equipped) }
end

local function providePresets(_player: Player, profile: Profile): any
	return table.clone(presetsOf(profile))
end

function LoadoutService.init()
	CatchService.setToolModsProvider(LoadoutService.toolMods)
	StatService.addSource("loadout", statSource)
	EconomyService.registerKind(KIND_TOOL, grantTool)
	EconomyService.registerKind(KIND_CHARM, grantCharm)
	StateService.provide("tools", provideTools)
	StateService.provide("charms", provideCharms)
	StateService.provide("presets", providePresets)
end

function LoadoutService.start()
	Remotes.event("BuyGear").OnServerEvent:Connect(onBuyGear)
	Remotes.event("EquipGear").OnServerEvent:Connect(onEquipGear)
	Remotes.event("SavePreset").OnServerEvent:Connect(onSavePreset)
	Remotes.event("ApplyPreset").OnServerEvent:Connect(onApplyPreset)
	-- Free tools become owned by level, so the client view changes on level up.
	Bus.on(function(player: Player, event: string)
		if event == "LevelUp" then
			StateService.sync(player, "tools")
		end
	end)
end

return LoadoutService
