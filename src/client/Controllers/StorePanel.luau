--!strict
-- Store panel (GDD 13, 15 rules 4, 6, 9): one card per Config.Store row stating the Robux price and every
-- Contents line before its button. Passes tab: game passes; Boosts tab: developer products, a boost status
-- line and the optional, player-initiated rewarded video row. Codes tab (T165): promo code input (RedeemPromo,
-- redeemed and granted by PromoService). The client grants nothing: buttons only open
-- Roblox purchase prompts (or fire WatchAd); every effect is applied by the server. Id 0 = "Coming soon" and
-- MarketplaceService is never called. No badges, no timers on offers, no limited-time wording.
local AdService = game:GetService("AdService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Format = require(Shared:WaitForChild("Format"))
local WorldMods = require(Shared:WaitForChild("WorldMods"))

local Lib = script.Parent.Parent:WaitForChild("Lib")
local Ui = require(Lib:WaitForChild("Ui"))
local Panel = require(Lib:WaitForChild("Panel"))
local Read = require(Lib:WaitForChild("Read"))

local State = require(script.Parent:WaitForChild("State"))

type Row = { Key: string, Id: number, Price: number, Name: string, Line: string, Contents: { string } }

local P = Config.Panel
local M = Config.Monetization
local PASSES = (Config.Store.Passes :: any) :: { Row }
local PRODUCTS = (Config.Store.Products :: any) :: { Row }

local PR = Config.Promos
local PT = PR.Text
local TAB_PASSES = "Passes"
local TAB_BOOSTS = "Boosts"
local TAB_CODES = PT.Tab
local CODE_STRIP = "[^A-Z0-9]" -- characters removed while typing (the server trims and validates again)
local KEY_SEASON = "season_premium"
local FOOTER_TEXT = "Everything here is optional. Purchases never change which Glims appear."
local PREMIUM_HEADER = "This season's premium rewards:"
local BULLET = "- "
local STATUS_SEP = "    "

local localPlayer = Players.LocalPlayer

local StorePanel = {}

StorePanel.panel = (nil :: any) :: Panel.PanelObj

local areas: { [string]: Frame } = {}
local statusLabel: TextLabel? = nil
local adAvailable = false
local adCheck = 0 -- generation of the latest availability check; stale results are ignored
local tickToken = 0
local rebuildQueued = false
local started = false
local codeBox: TextBox? = nil
local redeemBusy = false

local tbl = Read.tbl

-- Status ---------------------------------------------------------------------------------------------

local function statusText(): string
	local parts: { string } = {}
	local left = Read.num(tbl(State.get("boosts")).PearlUntil) - os.time()
	if left > 0 then
		table.insert(parts, `Tide Snack active: {Format.time(left)}`)
	end
	if WorldMods.glowActive() then
		table.insert(parts, "Glow Hour active")
	end
	return table.concat(parts, STATUS_SEP)
end

local function updateStatus()
	local label = statusLabel
	if label == nil or label.Parent == nil then
		return
	end
	local text = statusText()
	label.Text = text
	label.Visible = text ~= ""
end

-- Widgets --------------------------------------------------------------------------------------------

local function styleDisabled(button: TextButton)
	button.Active = false
	button.AutoButtonColor = false
	button.BackgroundColor3 = P.Disabled
	button.TextColor3 = Ui.colors.Text
end

local function textLine(parent: GuiObject, name: string, text: string, y: number, color: Color3?): TextLabel
	local label = Ui.label({
		Name = name,
		Text = text,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(P.RowTextPad, y),
		Size = UDim2.new(1, -P.RowTextPad * 2, 0, P.StoreLine),
		Parent = parent,
	})
	if color then
		label.TextColor3 = color
	end
	return label
end

-- Opens a Roblox prompt for an enabled id only (Id 0 never reaches MarketplaceService); `what` names it in the warning.
local function prompt(id: number, what: string, open: (number) -> ())
	if not Read.positiveInt(id) then
		return
	end
	local ok, err = pcall(open, id)
	if not ok then
		warn(`[StorePanel] {what} prompt failed: {tostring(err)}`)
	end
end

local function promptPassId(id: number)
	prompt(id, "pass", function(passId: number)
		MarketplaceService:PromptGamePassPurchase(localPlayer, passId)
	end)
end

-- T160: prompts the Config.Store.Passes row with this Key. False (MarketplaceService never called) when there is
-- no such row or its Id is 0 (disabled).
function StorePanel.promptPass(key: string): boolean
	for _, row in PASSES do
		if row.Key == key then
			if not Read.positiveInt(row.Id) then
				return false
			end
			promptPassId(row.Id)
			return true
		end
	end
	return false
end

local function promptProduct(id: number)
	prompt(id, "product", function(productId: number)
		MarketplaceService:PromptProductPurchase(localPlayer, productId)
	end)
end

-- Builds one card: name, price, every Contents line, optional extra lines, then the button.
-- ownedText ~= nil shows a disabled owned button; Id 0 shows a disabled "Coming soon"; else Buy -> onBuy.
local function card(list: ScrollingFrame, order: number, row: Row, extra: { string }, ownedText: string?, onBuy: (id: number) -> ())
	local lines: { { text: string, color: Color3? } } = {
		{ text = row.Name, color = Ui.colors.Accent },
		{ text = `{tostring(row.Price)} Robux`, color = Ui.colors.Good },
	}
	local headerCount = #lines -- name and price stay full-size; everything after is hint text
	for _, text in row.Contents do
		table.insert(lines, { text = BULLET .. text })
	end
	for _, text in extra do
		table.insert(lines, { text = text, color = P.SubText })
	end

	local buttonHeight = P.ButtonMin.Y
	local height = P.RowInset * 2 + P.StoreLine * #lines + P.RowInset + buttonHeight
	local frame = Panel.row(list, height)
	frame.Name = `Card_{row.Key}`
	frame.LayoutOrder = order

	for i, line in lines do
		local label = textLine(frame, `Line{i}`, line.text, P.RowInset + P.StoreLine * (i - 1), line.color)
		if i > headerCount then
			Ui.hintText(label)
		end
	end

	local text = if ownedText then ownedText elseif row.Id == 0 then "Coming soon" else "Buy"
	local button = Panel.button(frame, text, Vector2.new(P.StoreButtonWidth, buttonHeight))
	button.Name = "Action"
	button.AnchorPoint = Vector2.new(1, 1)
	button.Position = UDim2.new(1, -P.RowInset, 1, -P.RowInset)
	if ownedText == nil and Read.positiveInt(row.Id) then
		button.BackgroundColor3 = Ui.colors.Good
		button.TextColor3 = P.DarkText
		local id = row.Id
		button.Activated:Connect(function()
			onBuy(id)
		end)
	else
		styleDisabled(button)
	end
end

local function adText(): string
	local minutes = M.SnackSeconds // P.StoreSecondsPerMinute
	-- Same constant CoveService applies while boosts.pearlUntil is active, so the text cannot drift.
	local mult = Config.Cove.PearlBoostMult
	return `Watch a short video: Tide Snack (pool pearls x{mult} for {minutes} minutes)`
end

local rebuild: () -> ()

local function adRow(list: ScrollingFrame, order: number)
	local height = Panel.rowHeight()
	local frame = Panel.row(list, height)
	frame.Name = "RewardedVideo"
	frame.LayoutOrder = order
	local buttonWidth = math.max(P.StoreAdButtonWidth, P.ButtonMin.X)
	local label = Ui.label({
		Name = "Text",
		Text = adText(),
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(P.RowTextPad, 0),
		Size = UDim2.new(1, -(P.RowTextPad + buttonWidth + P.RowInset * 2), 1, 0),
		Parent = frame,
	})
	Ui.hintText(label)
	local button = Panel.button(frame, "Watch", Vector2.new(buttonWidth, height - P.RowInset * 2))
	button.Name = "Watch"
	button.AnchorPoint = Vector2.new(1, 0.5)
	button.Position = UDim2.new(1, -P.RowInset, 0.5, 0)
	button.Activated:Connect(function()
		if not adAvailable then
			return
		end
		adAvailable = false
		adCheck += 1
		rebuild()
		Remotes.event("WatchAd"):FireServer()
	end)
end

-- Tabs -----------------------------------------------------------------------------------------------

local function freshList(tabName: string): ScrollingFrame?
	local area = areas[tabName]
	if area == nil then
		return nil
	end
	local old = area:FindFirstChild("List")
	local canvas = if old and old:IsA("ScrollingFrame") then old.CanvasPosition else Vector2.zero
	area:ClearAllChildren()
	local list = Panel.list(area)
	task.defer(function()
		if list.Parent then
			list.CanvasPosition = canvas
		end
	end)
	return list
end

local function buildPasses()
	local list = freshList(TAB_PASSES)
	if list == nil then
		return
	end
	local owned = tbl(State.get("passes"))
	for i, row in PASSES do
		card(list, i, row, {}, if owned[row.Key] == true then "Owned" else nil, promptPassId)
	end
end

local function buildBoosts()
	local list = freshList(TAB_BOOSTS)
	if list == nil then
		return
	end
	local order = 0
	local function nextOrder(): number
		order += 1
		return order
	end

	local status = Ui.label({
		Name = "Status",
		Text = "",
		TextColor3 = Ui.colors.Accent,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.new(1, 0, 0, P.StoreStatusHeight),
		LayoutOrder = nextOrder(),
		Parent = list,
	})
	statusLabel = status
	updateStatus()

	if adAvailable and tbl(State.get("store")).AdsEnabled == true then
		adRow(list, nextOrder())
	end

	local season = tbl(State.get("season"))
	for _, row in PRODUCTS do
		if row.Key == KEY_SEASON then
			local extra: { string } = {}
			local premium = season.Premium
			if type(premium) == "table" and #premium > 0 then
				table.insert(extra, PREMIUM_HEADER)
				for _, entry in ipairs(premium) do
					local text = tbl(entry).Text
					if type(text) == "string" and text ~= "" then
						table.insert(extra, BULLET .. text)
					end
				end
			end
			card(list, nextOrder(), row, extra, if season.HasPremium == true then "Owned this season" else nil, promptProduct)
		else
			card(list, nextOrder(), row, {}, nil, promptProduct)
		end
	end
end

rebuild = function()
	buildPasses()
	buildBoosts()
end

local function queueRebuild()
	if rebuildQueued then
		return
	end
	rebuildQueued = true
	task.defer(function()
		rebuildQueued = false
		if StorePanel.panel.isOpen() then
			rebuild()
		end
	end)
end

local function buildTab(body: Frame): Frame
	local area = Instance.new("Frame")
	area.Name = "Content"
	area.BackgroundTransparency = 1
	area.BorderSizePixel = 0
	area.Size = UDim2.new(1, 0, 1, -(P.StoreFooterHeight + P.ListPadding))
	area.Parent = body

	local footer = Ui.label({
		Name = "Footer",
		Text = FOOTER_TEXT,
		TextColor3 = P.SubText,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, P.StoreFooterHeight),
		Parent = body,
	})
	Ui.hintText(footer)
	return area
end

-- Codes tab (T165) -----------------------------------------------------------------------------------
-- Built once (never rebuilt, so typed text survives state changes). The client only sends the text; the server
-- validates, redeems and grants.

-- Uppercase, A-Z0-9 only, at most Config.Promos.MaxLength characters.
local function cleanCode(text: string): string
	local cleaned = string.upper(text):gsub(CODE_STRIP, "")
	return string.sub(cleaned, 1, PR.MaxLength)
end

local function buildCodes(body: Frame)
	local list = Panel.list(body)
	local buttonWidth = math.max(P.StoreButtonWidth, P.ButtonMin.X)
	local rowHeight = P.ButtonMin.Y + P.RowInset * 2

	local intro = Ui.label({
		Name = "Intro",
		Text = PT.Intro,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.new(1, 0, 0, P.StoreLine),
		LayoutOrder = 1,
		Parent = list,
	})
	Ui.hintText(intro)

	local row = Panel.row(list, rowHeight)
	row.Name = "Input"
	row.LayoutOrder = 2

	local box = Instance.new("TextBox")
	box.Name = "Code"
	box.Text = ""
	box.PlaceholderText = PT.Placeholder
	box.PlaceholderColor3 = PR.Ui.BoxPlaceholder
	box.ClearTextOnFocus = false
	box.Font = Config.Ui.Font
	box.TextColor3 = Ui.colors.Text
	box.TextScaled = true
	box.TextXAlignment = Enum.TextXAlignment.Left
	box.BackgroundColor3 = PR.Ui.BoxBg
	box.BorderSizePixel = 0
	box.Position = UDim2.fromOffset(P.RowInset, P.RowInset)
	-- Inset on both sides of the box plus the gap before the button.
	box.Size = UDim2.new(1, -(buttonWidth + P.RowInset + P.RowInset * 2), 1, -P.RowInset * 2)
	local sizeLimit = Instance.new("UITextSizeConstraint")
	sizeLimit.MaxTextSize = Config.Ui.MaxTextSize
	sizeLimit.MinTextSize = Config.Ui.MinTextSize
	sizeLimit.Parent = box
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, P.RowTextPad)
	pad.PaddingRight = UDim.new(0, P.RowTextPad)
	pad.Parent = box
	Ui.corner(box)
	box.Parent = row
	codeBox = box

	box:GetPropertyChangedSignal("Text"):Connect(function()
		local cleaned = cleanCode(box.Text)
		if cleaned ~= box.Text then
			box.Text = cleaned
			box.CursorPosition = #cleaned + 1
		end
	end)

	local button = Panel.button(row, PT.Redeem, Vector2.new(buttonWidth, P.ButtonMin.Y))
	button.Name = "Redeem"
	button.AnchorPoint = Vector2.new(1, 0.5)
	button.Position = UDim2.new(1, -P.RowInset, 0.5, 0)
	local readyColor = button.BackgroundColor3
	local readyTextColor = button.TextColor3

	local result = Ui.label({
		Name = "Result",
		Text = "",
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.new(1, 0, 0, P.StoreLine * PR.Ui.ResultLines),
		LayoutOrder = row.LayoutOrder + 1,
		Parent = list,
	})
	Ui.hintText(result)

	local function setBusy(busy: boolean)
		redeemBusy = busy
		button.Text = if busy then PT.Redeeming else PT.Redeem
		if busy then
			styleDisabled(button)
		else
			button.Active = true
			button.AutoButtonColor = true
			button.BackgroundColor3 = readyColor
			button.TextColor3 = readyTextColor
		end
	end

	local function redeem()
		if redeemBusy then
			return
		end
		local code = box.Text
		if code == "" then
			return
		end
		setBusy(true)
		task.spawn(function()
			local ok, response = pcall(function(): any
				return Remotes.func("RedeemPromo"):InvokeServer(code)
			end)
			local reply = if ok then tbl(response) else {}
			local text = Read.str(reply.Text, PT.NoReply)
			result.Text = text
			result.TextColor3 = if reply.Ok == true then Ui.colors.Good else Ui.colors.Bad
			if not ok then
				warn(`[StorePanel] RedeemPromo failed: {tostring(response)}`)
			end
			setBusy(false)
		end)
	end

	button.Activated:Connect(redeem)
	box.FocusLost:Connect(function(enterPressed: boolean)
		if enterPressed then
			redeem()
		end
	end)
end

-- Opens the Store on the Codes tab; prefill (optional) is put in the code box (cleaned like typed text).
function StorePanel.openCodes(prefill: string?)
	local panel = StorePanel.panel
	if panel == nil then
		return
	end
	panel.open()
	panel.setTab(TAB_CODES)
	local box = codeBox
	if box and type(prefill) == "string" then
		box.Text = cleanCode(prefill)
	end
end

-- Open: ad check and status tick ---------------------------------------------------------------------

local function checkAd()
	adCheck += 1
	local gen = adCheck
	adAvailable = false
	if tbl(State.get("store")).AdsEnabled ~= true then
		return
	end
	task.spawn(function()
		local ok, result = pcall(function(): any
			return (AdService :: any):GetAdAvailabilityNowAsync((Enum :: any).AdFormat.RewardedVideo)
		end)
		if gen ~= adCheck or not StorePanel.panel.isOpen() then
			return
		end
		if not ok then
			warn(`[StorePanel] ad availability check failed: {tostring(result)}`)
			return
		end
		-- GetAdAvailabilityNowAsync returns the AdAvailabilityResult enum item itself.
		if result == (Enum :: any).AdAvailabilityResult.IsAvailable then
			adAvailable = true
			buildBoosts()
		end
	end)
end

local function startTick()
	tickToken += 1
	local token = tickToken
	task.spawn(function()
		while token == tickToken and StorePanel.panel.isOpen() do
			updateStatus()
			task.wait(P.StoreTick)
		end
	end)
end

local function onOpen()
	checkAd()
	rebuild()
	startTick()
end

-- Lifecycle ------------------------------------------------------------------------------------------

function StorePanel.init()
	local panel = Panel.create({ Name = "Store", Title = "Cove Store", Tabs = { TAB_PASSES, TAB_BOOSTS, TAB_CODES } })
	StorePanel.panel = panel
	-- Never add a badge to this button (GDD 13).
	Panel.sideButton("Store", "Store", P.SideOrder.Store, panel)
	areas[TAB_PASSES] = buildTab(panel.Tabs[TAB_PASSES])
	areas[TAB_BOOSTS] = buildTab(panel.Tabs[TAB_BOOSTS])
	buildCodes(panel.Tabs[TAB_CODES])
	panel.onOpen(onOpen)
	rebuild()
end

function StorePanel.start()
	if started then
		return
	end
	started = true
	State.onChanged("passes", queueRebuild)
	State.onChanged("season", queueRebuild)
	State.onChanged("boosts", queueRebuild)
	State.onChanged("store", function(value: any)
		if tbl(value).AdsEnabled ~= true then
			adAvailable = false
		end
		queueRebuild()
	end)
end

return StorePanel
