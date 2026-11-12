--!strict
-- Creator Analytics reporting (T51, T52): onboarding funnel, custom events, economy events, panel opens and
-- the Store funnel. Observes only: never changes gameplay values, never grants anything.
-- Its only remote is PanelEvent (client -> server), validated against Config.Telemetry.Panels.
-- Every AnalyticsService call goes through safeCall (pcall, detached thread, skipped when disabled or left).
local AnalyticsService = game:GetService("AnalyticsService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local ZoneUtil = require(Shared:WaitForChild("ZoneUtil"))
local ServerRoot = script.Parent.Parent
local Bus = require(ServerRoot:WaitForChild("Bus"))
local RateLimit = require(ServerRoot:WaitForChild("RateLimit"))
local DataService = require(script.Parent:WaitForChild("DataService"))

local T = Config.Telemetry
local EVENTS = T.Events
local BUS = T.Bus
local FUNNEL = T.StoreFunnel
local PANELS = T.Panels :: { [string]: boolean }

type Profile = { [string]: any }
type Fields = { [string]: string }
type StepRow = { Step: number, Name: string, OnJoin: boolean?, Bus: string?, NeedsLevel: boolean? }
type FunnelStep = { Step: number, Name: string }

-- Enum reads are pcall-wrapped so a missing enum can never make this module fail to load.
-- If unavailable the keys are nil and custom fields are simply omitted.
local function fieldKey(name: string): string?
	local ok, key = pcall(function(): string
		return ((Enum :: any).AnalyticsCustomFieldKeys[name] :: EnumItem).Name
	end)
	return if ok then key else nil
end

local CF1 = fieldKey("CustomField01")
local CF2 = fieldKey("CustomField02")
local CF3 = fieldKey("CustomField03")

local function setField(fields: Fields, key: string?, value: string?)
	if key and value then
		fields[key] = value
	end
end

local TelemetryService = {}

local stepsByBus: { [string]: { StepRow } } = {}
local joinSteps: { StepRow } = {}
local funnelSessions: { [Player]: string } = {} -- Store funnel session id per player, replaced on each Opened

local function active(player: Player): boolean
	return T.Enabled == true and typeof(player) == "Instance" and player.Parent == Players
end

-- The single entry point for AnalyticsService. Runs detached so a yield or error never reaches gameplay.
local function safeCall(player: Player, fn: () -> ())
	if not active(player) then
		return
	end
	task.spawn(function()
		if not active(player) then
			return
		end
		local ok, err = pcall(fn)
		if not ok then
			warn(`[TelemetryService] analytics call failed: {tostring(err)}`)
		end
	end)
end

local function telemetryOf(profile: Profile): { [string]: any }
	local t = profile.telemetry
	if type(t) ~= "table" then
		t = { steps = {}, sessions = 0, firstSeen = 0 }
		profile.telemetry = t
	end
	if type(t.steps) ~= "table" then
		t.steps = {}
	end
	if type(t.sessions) ~= "number" then
		t.sessions = 0
	end
	if type(t.firstSeen) ~= "number" then
		t.firstSeen = 0
	end
	return t
end

-- NOTE: steps are keyed by tostring(step) instead of the raw number: a sparse numeric table
-- (e.g. steps 1, 2, 4) cannot be saved to a DataStore.
local function logStep(player: Player, row: StepRow)
	local profile = DataService.get(player)
	if not profile or not active(player) then
		return
	end
	local steps = telemetryOf(profile).steps
	local key = tostring(row.Step)
	if steps[key] == true then
		return
	end
	steps[key] = true
	local step, name = row.Step, row.Name
	safeCall(player, function()
		AnalyticsService:LogOnboardingFunnelStepEvent(player, step, name)
	end)
end

-- Unthrottled send; callers apply their own rate limit.
local function sendCustom(player: Player, name: string, value: number, fields: Fields?)
	if not active(player) then
		return
	end
	safeCall(player, function()
		if fields and next(fields) ~= nil then
			AnalyticsService:LogCustomEvent(player, name, value, fields)
		else
			AnalyticsService:LogCustomEvent(player, name, value)
		end
	end)
end

-- Throttled per event name (Config.Telemetry.MinInterval).
local function logCustom(player: Player, name: string, value: number, fields: Fields?)
	if not active(player) then
		return
	end
	if not RateLimit.check(player, T.RateKeyPrefix .. name, T.MinInterval) then
		return
	end
	sendCustom(player, name, value, fields)
end

local function str(value: any): string?
	if type(value) == "string" and value ~= "" then
		return value
	end
	return nil
end

local function zoneIdOf(player: Player): string?
	local character = player.Character
	local root = if character then character.PrimaryPart else nil
	if not root then
		return nil
	end
	local zone = ZoneUtil.zoneAt(root.Position)
	return if zone then zone.Id else nil
end

local function onBusEvent(player: Player, event: string, _amount: number, ctx: { [string]: any }?)
	if not active(player) or type(event) ~= "string" then
		return
	end
	local c: { [string]: any } = if type(ctx) == "table" then ctx else {}

	local rows = stepsByBus[event]
	if rows then
		for _, row in rows do
			if row.NeedsLevel then
				local level = c.Level
				if type(level) ~= "number" or level < T.OnboardingLevel then
					continue
				end
			end
			logStep(player, row)
		end
	end

	local count = T.CountValue
	if event == BUS.Catch then
		local fields: Fields = {}
		setField(fields, CF1, str(c.ZoneId))
		setField(fields, CF2, str(c.Rarity))
		setField(fields, CF3, if c.IsNew == true then T.NewValue else T.DupeValue)
		logCustom(player, EVENTS.CatchGlim, count, fields)
	elseif event == BUS.Deliver then
		local pearls = if type(c.Pearls) == "number" then c.Pearls else 0
		local fields: Fields = {}
		setField(fields, CF1, zoneIdOf(player))
		logCustom(player, EVENTS.Delivery, pearls, fields)
	elseif event == BUS.LevelUp then
		if type(c.Level) == "number" then
			logCustom(player, EVENTS.LevelUp, c.Level)
		end
	elseif event == BUS.QuestClaim then
		logCustom(player, EVENTS.QuestClaim, count)
	elseif event == BUS.LighthouseLit then
		logCustom(player, EVENTS.LighthouseLit, count)
	elseif event == BUS.Ability then
		local fields: Fields = {}
		setField(fields, CF1, str(c.Family))
		logCustom(player, EVENTS.AbilityUsed, count, fields)
	elseif event == BUS.Splash then
		logCustom(player, EVENTS.Splash, count)
	elseif event == BUS.Gift then
		logCustom(player, EVENTS.Gift, count)
	end
	-- Any other Bus event is ignored.
end

local function onLoaded(player: Player, profile: Profile)
	local t = telemetryOf(profile)
	t.sessions += 1
	if t.firstSeen == 0 then
		t.firstSeen = os.time()
	end
	for _, row in joinSteps do
		logStep(player, row)
	end
	local fields: Fields = {}
	setField(fields, CF1, tostring(t.sessions))
	logCustom(player, EVENTS.SessionStart, T.CountValue, fields)
end

-- Reports a currency flow. field: the profile balance field that changed (e.g. "pearls"); it is mapped to an
-- analytics currency via Config.Telemetry.CurrencyByField and reported only when that equals Config.Telemetry.Currency.
-- isSource: true for income, false for spending. Balance is read from that same field after the change.
-- NOTE: the spec signature is economy(player, isSource, amount, transactionType, itemSku?); the balance field was
-- added as the second argument so the reported currency and balance always match. Never yields, never errors.
function TelemetryService.economy(
	player: Player,
	field: string,
	isSource: boolean,
	amount: number,
	transactionType: string,
	itemSku: string?
)
	if not active(player) or type(amount) ~= "number" or amount ~= amount or amount <= 0 then
		return
	end
	if type(field) ~= "string" then
		return
	end
	local currency: string? = (T.CurrencyByField :: { [string]: string })[field]
	if currency == nil or currency ~= T.Currency then
		return
	end
	local currencyName: string = currency
	local profile = DataService.get(player)
	if not profile then
		return
	end
	local value = profile[field]
	local balance = if type(value) == "number" then value else 0
	local flow = if isSource then Enum.AnalyticsEconomyFlowType.Source else Enum.AnalyticsEconomyFlowType.Sink
	local kind = if type(transactionType) == "string" and transactionType ~= "" then transactionType else T.Transactions.Other
	local sku = if type(itemSku) == "string" and itemSku ~= "" then itemSku else nil
	safeCall(player, function()
		if sku then
			AnalyticsService:LogEconomyEvent(player, flow, currencyName, amount, balance, kind, sku)
		else
			AnalyticsService:LogEconomyEvent(player, flow, currencyName, amount, balance, kind)
		end
	end)
end

-- Store funnel ---------------------------------------------------------------------------------------

local function newFunnelSession(player: Player): string
	local id = HttpService:GenerateGUID(false)
	funnelSessions[player] = id
	return id
end

local function logFunnel(player: Player, row: FunnelStep, sessionId: string, sku: string?)
	local funnelName: string = FUNNEL.Name
	local step, stepName = row.Step, row.Name
	local fields: Fields = {}
	setField(fields, CF1, sku)
	safeCall(player, function()
		if next(fields) ~= nil then
			AnalyticsService:LogFunnelStepEvent(player, funnelName, sessionId, step, stepName, fields)
		else
			AnalyticsService:LogFunnelStepEvent(player, funnelName, sessionId, step, stepName)
		end
	end)
end

-- Steps 2 and 3: reuse the open session, or start one when the Store panel was never opened (e.g. a prompt
-- shown from elsewhere).
local function logStoreStep(player: Player, row: FunnelStep, sku: any)
	if not active(player) then
		return
	end
	local skuName = str(sku)
	if skuName and #skuName > T.MaxNameLength then
		skuName = nil
	end
	local sessionId = funnelSessions[player] or newFunnelSession(player)
	logFunnel(player, row, sessionId, skuName)
end

-- The profile field whose analytics currency is Config.Telemetry.Currency (e.g. "pearls"); nil if none.
local function reportedField(): string?
	for field, currency in T.CurrencyByField :: { [string]: string } do
		if currency == T.Currency then
			return field
		end
	end
	return nil
end

-- Step 2 'PromptShown'. Called by MonetizationService before a pass or product prompt. Never yields.
function TelemetryService.storePrompt(player: Player, sku: string)
	logStoreStep(player, FUNNEL.PromptShown, sku)
end

-- Step 3 'Purchased'. Called by MonetizationService when a purchase is granted. pearls: the reported currency
-- the grant added (0 or nil when it granted none); when positive it is also logged as an IAP economy Source.
-- NOTE: the spec signature is storePurchased(player, sku); pearls was added so the economy Source is logged
-- from here, keeping MonetizationService's telemetry calls to storePrompt and storePurchased only.
-- NOTE: a store grant of kind "Pearls" is also reported by EconomyService.addPearls (transaction = grant source);
-- no store row grants pearls today, so nothing is double counted.
function TelemetryService.storePurchased(player: Player, sku: string, pearls: number?)
	logStoreStep(player, FUNNEL.Purchased, sku)
	local field = reportedField()
	if field and type(pearls) == "number" and pearls > 0 then
		local skuName = str(sku)
		TelemetryService.economy(player, field, true, pearls, T.Tx.IAP, skuName)
	end
end

-- Panel telemetry -------------------------------------------------------------------------------------

local function onPanelEvent(player: Player, panel: any)
	if typeof(panel) ~= "string" or #panel == 0 or #panel > T.MaxNameLength then
		return
	end
	if PANELS[panel] ~= true then
		return -- unknown names are dropped silently
	end
	-- Keyed per panel (bounded by the whitelist) so opening another panel never drops the Store 'Opened' step.
	if not RateLimit.check(player, T.PanelRateKey .. panel, T.PanelInterval) then
		return
	end
	if not active(player) then
		return
	end
	local fields: Fields = {}
	setField(fields, CF1, panel)
	-- Already rate limited per panel above; the shared per-name MinInterval would undercount PanelOpen.
	sendCustom(player, EVENTS.PanelOpen, T.CountValue, fields)
	if panel == FUNNEL.Panel then
		logFunnel(player, FUNNEL.Opened, newFunnelSession(player), nil)
	end
end

local function onPlayerRemoving(player: Player)
	funnelSessions[player] = nil
end

function TelemetryService.init()
	for _, row in (T.Onboarding :: any) :: { StepRow } do
		if row.OnJoin then
			table.insert(joinSteps, row)
		end
		local busName = row.Bus
		if busName then
			local list = stepsByBus[busName]
			if not list then
				list = {}
				stepsByBus[busName] = list
			end
			table.insert(list, row)
		end
	end
end

function TelemetryService.start()
	DataService.onLoaded(onLoaded)
	Bus.on(onBusEvent)
	Remotes.event("PanelEvent").OnServerEvent:Connect(onPanelEvent)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
end

return TelemetryService
