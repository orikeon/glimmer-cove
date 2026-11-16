--!strict
-- Cosmetics (GDD 5.6, 12.7, 12.9): ownership, BuyCosmetic / EquipCosmetic remotes, and the Title tag and Trail that
-- the server builds on the character. Player attributes Title, Trail and Bubble hold the equipped ids.
-- Everything is deterministic: fixed Star Shell prices, fixed results.
-- Tide Market (T121): BuyMarket("Cosmetic", id) buys a market row (Pearls price, once) only on its UTC weekday
-- (Config.Market); market rows have no Star Shell Price, so BuyCosmetic never sells them.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local WorldClock = require(Shared:WaitForChild("WorldClock"))
local Bus = require(script.Parent.Parent:WaitForChild("Bus"))
local RateLimit = require(script.Parent.Parent:WaitForChild("RateLimit"))
local DataService = require(script.Parent:WaitForChild("DataService"))
local StateService = require(script.Parent:WaitForChild("StateService"))
local EconomyService = require(script.Parent:WaitForChild("EconomyService"))
local UpgradeService = require(script.Parent:WaitForChild("UpgradeService"))

type Profile = { [string]: any }

local STATE_KEY = "cosmetics"
local RULES = Config.CosmeticRules
local LOOK = Config.CosmeticLook
local TIDE = Config.TideRank
local RANK_ATTRIBUTE = "TideRank"
local TIDE_EVENT = "TideRank"
local COSMETIC_KIND = "Cosmetic"
local TITLE_TAG = "TitleTag"
local TRAIL_NAME = "StyleTrail"
local TRAIL_A0 = "StyleTrailA0"
local TRAIL_A1 = "StyleTrailA1"
local CLEAN_NAMES: { string } = { TITLE_TAG, TRAIL_NAME, TRAIL_A0, TRAIL_A1 }

local CosmeticService = {}

local rowById: { [string]: { [string]: any } } = {}
for _, row in Config.Cosmetics do
	rowById[row.Id :: string] = row
end

local validSlots: { [string]: boolean } = {}
for _, slot in RULES.Slots do
	validSlots[slot] = true
end

local applyToken: { [Player]: number } = {}

local function cosmeticsOf(profile: Profile): { [string]: any }
	local c = profile.cosmetics
	if type(c) ~= "table" then
		c = { Owned = {}, Equipped = {} }
		profile.cosmetics = c
	end
	if type(c.Owned) ~= "table" then
		c.Owned = {}
	end
	if type(c.Equipped) ~= "table" then
		c.Equipped = {}
	end
	return c
end

local function toast(player: Player, text: string, kind: string)
	local ok, err = pcall(function()
		Remotes.event("Toast"):FireClient(player, { Text = text, Kind = kind })
	end)
	if not ok then
		warn(`[CosmeticService] toast failed: {tostring(err)}`)
	end
end

local function equippedId(cosmetics: { [string]: any }, slot: string): string
	local id = cosmetics.Equipped[slot]
	if type(id) == "string" and rowById[id] ~= nil and cosmetics.Owned[id] == true then
		return id
	end
	return ""
end

-- Character visuals ---------------------------------------------------------------------------------

local function clearVisuals(character: Model)
	for _, name in CLEAN_NAMES do
		for _, child in character:GetChildren() do
			if child.Name == name then
				child:Destroy()
			end
		end
		-- Attachments live on the root part, the tag on the head.
		for _, part in character:GetChildren() do
			if part:IsA("BasePart") then
				local found = part:FindFirstChild(name)
				while found do
					found:Destroy()
					found = part:FindFirstChild(name)
				end
			end
		end
	end
end

local function escapeRich(s: string): string
	return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

-- Title tag text: the equipped title name, prefixed by a small star + Tide Rank when rank >= MinShownRank.
-- Fixed formats only, no player-typed text.
local function titleText(row: { [string]: any }?, rank: number): string
	local name = if row then escapeRich(row.Name :: string) else ""
	if rank < TIDE.MinShownRank then
		return name
	end
	local star = `<font color="#{TIDE.StarColor:ToHex()}">{string.format(TIDE.StarText, rank)}</font>`
	if name == "" then
		return star
	end
	return star .. TIDE.StarSeparator .. name
end

local function buildTitle(player: Player, token: number, character: Model, row: { [string]: any }?, rank: number)
	local head = character:WaitForChild("Head", LOOK.HeadWait)
	-- A newer apply may have started while we waited for the head: let that one build its own tag.
	if applyToken[player] ~= token or character.Parent == nil then
		return
	end
	if not head or not head:IsA("BasePart") or head:FindFirstChild(TITLE_TAG) then
		return
	end
	local gui = Instance.new("BillboardGui")
	gui.Name = TITLE_TAG
	gui.Size = UDim2.fromOffset(LOOK.TitleWidth, LOOK.TitleHeight)
	gui.StudsOffset = Vector3.new(0, LOOK.TitleOffset, 0)
	gui.MaxDistance = LOOK.TitleMaxDistance
	gui.AlwaysOnTop = false
	gui.Adornee = head

	local label = Instance.new("TextLabel")
	label.Name = "Title"
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = Enum.Font.FredokaOne
	label.TextScaled = true
	label.RichText = true
	label.Text = titleText(row, rank)
	label.TextColor3 = if row then row.Color :: Color3 else TIDE.StarColor
	label.Parent = gui

	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.new(0, 0, 0)
	stroke.Thickness = LOOK.TitleStrokeThickness
	stroke.Parent = label

	gui.Parent = head
end

local function buildTrail(player: Player, token: number, character: Model, row: { [string]: any })
	local root = character:WaitForChild("HumanoidRootPart", LOOK.RootWait)
	if applyToken[player] ~= token or character.Parent == nil then
		return
	end
	if not root or not root:IsA("BasePart") or root:FindFirstChild(TRAIL_NAME) then
		return
	end
	local a0 = Instance.new("Attachment")
	a0.Name = TRAIL_A0
	a0.Position = Vector3.new(0, LOOK.TrailHalfHeight, LOOK.TrailBackOffset)
	a0.Parent = root
	local a1 = Instance.new("Attachment")
	a1.Name = TRAIL_A1
	a1.Position = Vector3.new(0, -LOOK.TrailHalfHeight, LOOK.TrailBackOffset)
	a1.Parent = root

	local color = row.Color :: Color3
	local color2 = if typeof(row.Color2) == "Color3" then row.Color2 :: Color3 else color
	local trail = Instance.new("Trail")
	trail.Name = TRAIL_NAME
	trail.Attachment0 = a0
	trail.Attachment1 = a1
	trail.Color = ColorSequence.new(color, color2)
	trail.Lifetime = LOOK.TrailLifetime
	trail.Transparency = NumberSequence.new(0, 1)
	trail.LightEmission = LOOK.TrailLightEmission
	trail.Parent = root
end

local function applyToCharacter(player: Player, character: Model, titleId: string, trailId: string, rank: number)
	local token = (applyToken[player] or 0) + 1
	applyToken[player] = token
	clearVisuals(character)
	local titleRow = rowById[titleId]
	if titleRow or rank >= TIDE.MinShownRank then
		buildTitle(player, token, character, titleRow, rank)
	end
	-- A newer apply may have started while buildTitle waited for the head.
	if applyToken[player] ~= token or character.Parent == nil then
		return
	end
	local trailRow = rowById[trailId]
	if trailRow then
		buildTrail(player, token, character, trailRow)
	end
end

local function apply(player: Player)
	local profile = DataService.get(player)
	if not profile then
		return
	end
	local cosmetics = cosmeticsOf(profile)
	local titleId = equippedId(cosmetics, "Title")
	local trailId = equippedId(cosmetics, "Trail")
	local bubbleId = equippedId(cosmetics, "Bubble")
	local rank = UpgradeService.tideRankOf(profile)
	player:SetAttribute("Title", titleId)
	player:SetAttribute("Trail", trailId)
	player:SetAttribute("Bubble", bubbleId)
	player:SetAttribute(RANK_ATTRIBUTE, rank)
	local character = player.Character
	if character then
		task.spawn(applyToCharacter, player, character, titleId, trailId, rank)
	end
end

-- Tide Rank rewards (T115): owns every Cosmetic reward of each reached rank that is not owned yet. Ownership is a
-- set, so a reward is never duplicated; a missing one (old profile, failed save) is re-granted on load.
-- announce: toast each newly granted reward (on rank-up, not on load). Returns true when anything was granted.
local function grantRankRewards(player: Player, profile: Profile, announce: boolean): boolean
	local rank = UpgradeService.tideRankOf(profile)
	local owned = cosmeticsOf(profile).Owned
	local granted = false
	for need, rewards in TIDE.Rewards do
		if need > rank then
			continue
		end
		for _, reward in rewards do
			local id = reward.Id
			if reward.Kind ~= COSMETIC_KIND or type(id) ~= "string" then
				continue
			end
			local row = rowById[id]
			if not row or owned[id] == true then
				continue
			end
			owned[id] = true
			granted = true
			if announce then
				toast(player, string.format(TIDE.RewardText, row.Name :: string), "good")
			end
		end
	end
	return granted
end

local function onBus(player: Player, event: string, _amount: number, _ctx: { [string]: any }?)
	if event ~= TIDE_EVENT then
		return
	end
	local profile = DataService.get(player)
	if not profile then
		return
	end
	if grantRankRewards(player, profile, true) then
		StateService.sync(player, STATE_KEY)
	end
	apply(player)
end

-- Ownership and remotes -----------------------------------------------------------------------------

function CosmeticService.own(player: Player, id: string)
	local profile = DataService.get(player)
	if not profile or type(id) ~= "string" or rowById[id] == nil then
		return
	end
	cosmeticsOf(profile).Owned[id] = true
	StateService.sync(player, STATE_KEY)
end

local function onBuy(player: Player, id: any)
	if typeof(id) ~= "string" or #id == 0 or #id > Config.Remote.MaxStringLen then
		return
	end
	if not RateLimit.check(player, "BuyCosmetic", RULES.RateInterval) then
		return
	end
	local profile = DataService.get(player)
	local row = rowById[id]
	if not profile or not row then
		return
	end
	local price = row.Price
	if type(price) ~= "number" then
		return
	end
	if cosmeticsOf(profile).Owned[id] == true then
		return
	end
	if not EconomyService.spendShells(player, price) then
		toast(player, RULES.NoShellsText, "bad")
		return
	end
	CosmeticService.own(player, id)
end

-- BuyMarket(kind, id): DecorService handles kind "Decor"; this handler only takes cosmetics.
local MARKET = Config.Market

local function onMarket(player: Player, kind: any, id: any)
	if kind ~= MARKET.CosmeticKind then
		return
	end
	if typeof(id) ~= "string" or #id == 0 or #id > Config.Remote.MaxStringLen then
		return
	end
	if not RateLimit.check(player, "BuyMarket", MARKET.RateInterval) then
		return
	end
	local profile = DataService.get(player)
	local row = rowById[id]
	local byId = MARKET.Lookup[MARKET.CosmeticKind]
	local days = if byId then byId[id] else nil
	if not profile or not row or days == nil then
		return
	end
	local price = row.Pearls
	if type(price) ~= "number" then
		return
	end
	if table.find(days, WorldClock.weekday() + 1) == nil then
		toast(player, MARKET.NotTodayText, "bad")
		return
	end
	if cosmeticsOf(profile).Owned[id] == true then
		toast(player, MARKET.OwnedText, "bad")
		return
	end
	if not EconomyService.spendPearls(player, price, Config.Telemetry.Transactions.Market) then
		toast(player, MARKET.NoPearlsText, "bad")
		return
	end
	CosmeticService.own(player, id)
end

local function onEquip(player: Player, slot: any, id: any)
	if typeof(slot) ~= "string" or validSlots[slot] ~= true then
		return
	end
	if typeof(id) ~= "string" or #id > Config.Remote.MaxStringLen then
		return
	end
	if not RateLimit.check(player, "EquipCosmetic", RULES.RateInterval) then
		return
	end
	local profile = DataService.get(player)
	if not profile then
		return
	end
	local cosmetics = cosmeticsOf(profile)
	if id ~= "" then
		local row = rowById[id]
		if not row or row.Slot ~= slot or cosmetics.Owned[id] ~= true then
			return
		end
	end
	cosmetics.Equipped[slot] = id
	apply(player)
	StateService.sync(player, STATE_KEY)
end

local function provide(_player: Player, profile: Profile): any
	local c = cosmeticsOf(profile)
	return { Owned = table.clone(c.Owned), Equipped = table.clone(c.Equipped) }
end

local function hookPlayer(player: Player)
	player.CharacterAdded:Connect(function()
		apply(player)
	end)
end

function CosmeticService.init()
	StateService.provide(STATE_KEY, provide)
	EconomyService.registerKind("Cosmetic", function(player: Player, reward: EconomyService.Reward, _source: string)
		if type(reward.Id) == "string" then
			CosmeticService.own(player, reward.Id)
		end
	end)
end

function CosmeticService.start()
	Remotes.event("BuyCosmetic").OnServerEvent:Connect(onBuy)
	Remotes.event("EquipCosmetic").OnServerEvent:Connect(onEquip)
	Remotes.event("BuyMarket").OnServerEvent:Connect(onMarket)
	DataService.onLoaded(function(player: Player, profile: Profile)
		if grantRankRewards(player, profile, false) then
			StateService.sync(player, STATE_KEY)
		end
		apply(player)
	end)
	Bus.on(onBus)
	Players.PlayerAdded:Connect(hookPlayer)
	for _, player in Players:GetPlayers() do
		hookPlayer(player)
	end
	Players.PlayerRemoving:Connect(function(player: Player)
		applyToken[player] = nil
	end)
end

return CosmeticService
