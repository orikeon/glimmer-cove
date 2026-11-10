--!strict
-- Optional shop: one gamepass card + one developer product card, and a boost timer chip.
-- Always visible; cards whose id in Monetization is 0 show a disabled "Coming soon" button.
local ContextActionService = game:GetService("ContextActionService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Monetization = require(Shared:WaitForChild("Monetization"))
local Lib = script.Parent.Parent:WaitForChild("Lib")
local Ui = require(Lib:WaitForChild("Ui"))
local Responsive = require(Lib:WaitForChild("Responsive"))

local MonetizationUi = {}

local PANEL_NAME = "Boosts"
local CLOSE_ACTION = "MonetizationUiClose"
local CLOSE_ACTION_PRIORITY = Enum.ContextActionPriority.High.Value + 1
local TWEEN_TIME = Config.SideMenu.TweenTime
local CLOSED_SCALE = Config.SideMenu.ClosedScale
local PADDING = Config.SideMenu.Padding
local CLOSE_BUTTON_SIZE = Config.SideMenu.CloseButtonSize
local UI = Config.MonetizationUi
local MONETIZATION = Config.Monetization
local PANEL_SIZE = UI.PanelSize
local TITLE_HEIGHT = UI.TitleHeight
local CARD_HEIGHT = UI.CardHeight
local CARD_GAP = UI.CardGap
local BUY_SIZE = UI.BuySize
local FOOTER_HEIGHT = UI.FooterHeight
local BUTTON_ORDER = UI.ButtonOrder
local CHIP_SIZE = UI.ChipSize
local CHIP_GAP = UI.ChipGap
local PROMPT_COOLDOWN = UI.PromptCooldown
local GRAY = Color3.fromHex("#5A6070")

local OWNS_ATTR = "OwnsDoubleShards"
local BOOST_ATTR = "TankBoostUntil"

local localPlayer = Players.LocalPlayer

type Card = {
	kind: string,
	desc: TextLabel,
	button: TextButton,
}

local started = false
local conns: { RBXScriptConnection } = {}
local gui: ScreenGui? = nil
local panel: CanvasGroup? = nil
local panelScale: UIScale? = nil
local chip: Frame? = nil
local chipLabel: TextLabel? = nil
local cards: { Card } = {}
local activeTween: Tween? = nil
local isOpen = false
local openRunId = 0
local lastPrompt = 0
local timerRunId = 0

local function numAttr(name: string): number
	local v = localPlayer:GetAttribute(name)
	return if type(v) == "number" then v else 0
end

local function boostRemaining(): number
	return math.max(0, numAttr(BOOST_ATTR) - workspace:GetServerTimeNow())
end

local function clockText(seconds: number): string
	local s = math.ceil(seconds)
	return string.format("%d:%02d", s // 60, s % 60)
end

local passDesc = string.format(
	"Permanent x%d shard sell value (stacks with rebirths). Daily rewards unchanged.",
	MONETIZATION.DoubleShardsMult
)
local boostDesc = string.format(
	"x%d collect value for %d minutes. Buy again to extend.",
	MONETIZATION.TankBoostMult,
	MONETIZATION.TankBoostSeconds // 60
)

local function refreshCards()
	for _, card in cards do
		if card.kind == "pass" then
			local enabled = Monetization.passEnabled()
			local owned = enabled and localPlayer:GetAttribute(OWNS_ATTR) == true
			card.button.Text = if not enabled then "Coming soon" elseif owned then "OWNED" else "BUY"
			card.button.BackgroundColor3 = if owned or not enabled then GRAY else Ui.colors.Good
			card.button.Active = enabled and not owned
			card.button.AutoButtonColor = enabled and not owned
			card.desc.Text = passDesc
		else
			local enabled = Monetization.productEnabled()
			local left = if enabled then boostRemaining() else 0
			card.button.Text = if enabled then "BUY" else "Coming soon"
			card.button.BackgroundColor3 = if enabled then Ui.colors.Good else GRAY
			card.button.Active = enabled
			card.button.AutoButtonColor = enabled
			card.desc.Text = if left > 0 then string.format("ACTIVE: %s left. %s", clockText(left), boostDesc) else boostDesc
		end
	end
end

local function refreshChip()
	local left = boostRemaining()
	if chip and chipLabel then
		chip.Visible = left > 0
		chipLabel.Text = string.format("x%d COLLECT %s", MONETIZATION.TankBoostMult, clockText(left))
	end
end

local function startTimer()
	timerRunId += 1
	local runId = timerRunId
	task.spawn(function()
		while runId == timerRunId and boostRemaining() > 0 do
			refreshChip()
			if isOpen then
				refreshCards()
			end
			task.wait(1)
		end
		if runId == timerRunId then
			refreshChip()
			refreshCards()
		end
	end)
end

local function onBuy(card: Card)
	local t = os.clock()
	if t - lastPrompt < PROMPT_COOLDOWN then
		return
	end
	lastPrompt = t
	if card.kind == "pass" then
		local id = Monetization.Passes.DoubleShards
		if id == 0 or localPlayer:GetAttribute(OWNS_ATTR) == true then
			return
		end
		pcall(function()
			MarketplaceService:PromptGamePassPurchase(localPlayer, id)
		end)
	else
		local id = Monetization.Products.TankBoost
		if id == 0 then
			return
		end
		pcall(function()
			MarketplaceService:PromptProductPurchase(localPlayer, id)
		end)
	end
end

local function playTween(open: boolean)
	local p, s = panel, panelScale
	if p == nil or s == nil then
		return
	end
	if activeTween then
		activeTween:Cancel()
	end
	Ui.tween(s, TWEEN_TIME, { Scale = if open then 1 else CLOSED_SCALE })
	activeTween = Ui.tween(p, TWEEN_TIME, { GroupTransparency = if open then 0 else 1 })
end

local function close()
	if not isOpen then
		return
	end
	isOpen = false
	openRunId += 1
	local runId = openRunId
	ContextActionService:UnbindAction(CLOSE_ACTION)
	if Ui.openPanelName() == PANEL_NAME then
		Ui.setOpenPanel(nil)
	end
	playTween(false)
	task.delay(TWEEN_TIME, function()
		if runId == openRunId and gui then
			gui.Enabled = false
		end
	end)
end

local function open()
	if isOpen or gui == nil then
		return
	end
	isOpen = true
	openRunId += 1
	Ui.setOpenPanel(PANEL_NAME)
	refreshCards()
	gui.Enabled = true
	if panel and panelScale then
		panel.GroupTransparency = 1
		panelScale.Scale = CLOSED_SCALE
	end
	playTween(true)
	if boostRemaining() > 0 then
		startTimer()
	end
	ContextActionService:BindActionAtPriority(CLOSE_ACTION, function(_, state: Enum.UserInputState)
		if state == Enum.UserInputState.Begin then
			close()
		end
		return Enum.ContextActionResult.Sink
	end, false, CLOSE_ACTION_PRIORITY, Enum.KeyCode.Escape, Enum.KeyCode.ButtonB)
end

local function buildCard(parent: Instance, kind: string, title: string, order: number)
	local root = Ui.frame({
		Name = "Card_" .. kind,
		Size = UDim2.new(1, 0, 0, CARD_HEIGHT),
		LayoutOrder = order,
		Parent = parent,
	})
	Ui.corner(root)

	Ui.label({
		Name = "Name",
		Position = UDim2.fromOffset(12, 8),
		Size = UDim2.new(1, -(BUY_SIZE.X + 36), 0, 26),
		Text = title,
		TextColor3 = Ui.colors.Accent,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = root,
	})
	local desc = Ui.label({
		Name = "Desc",
		Position = UDim2.fromOffset(12, 38),
		Size = UDim2.new(1, -(BUY_SIZE.X + 36), 0, 48),
		TextTransparency = 0.15,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = root,
	})
	Ui.hintText(desc)

	local button = Ui.button({
		Name = "Buy",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -12, 0.5, 0),
		Size = UDim2.fromOffset(BUY_SIZE.X, BUY_SIZE.Y),
		BackgroundColor3 = Ui.colors.Good,
		Text = "BUY",
		Parent = root,
	})
	Ui.corner(button)

	local card: Card = { kind = kind, desc = desc, button = button }
	table.insert(cards, card)
	table.insert(conns, button.Activated:Connect(function()
		onBuy(card)
	end))
end

local function build()
	local screen = Ui.screen("MonetizationUi")
	screen.DisplayOrder = Config.SideMenu.PanelDisplayOrder
	screen.Enabled = false
	gui = screen

	local p = Instance.new("CanvasGroup")
	p.Name = "Panel"
	p.AnchorPoint = Vector2.new(0.5, 0.5)
	p.Position = UDim2.fromScale(0.5, 0.5)
	p.Size = UDim2.fromOffset(PANEL_SIZE.X, PANEL_SIZE.Y)
	p.BackgroundColor3 = Ui.colors.Panel
	p.BackgroundTransparency = Ui.colors.PanelTransparency
	p.BorderSizePixel = 0
	p.GroupTransparency = 1
	p.Parent = screen
	Ui.fitPanel(p, PANEL_SIZE)
	Ui.corner(p)
	Ui.stroke(p)
	panel = p

	local scale = Instance.new("UIScale")
	scale.Scale = CLOSED_SCALE
	scale.Parent = p
	panelScale = scale

	Ui.label({
		Name = "Title",
		Position = UDim2.fromOffset(PADDING, 8),
		Size = UDim2.new(1, -(PADDING * 2 + CLOSE_BUTTON_SIZE), 0, TITLE_HEIGHT - 8),
		Text = "BOOSTS",
		TextColor3 = Ui.colors.Accent,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = p,
	})

	local closeButton = Ui.button({
		Name = "Close",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -PADDING, 0, 8),
		Size = UDim2.fromOffset(CLOSE_BUTTON_SIZE, CLOSE_BUTTON_SIZE),
		BackgroundColor3 = Ui.colors.Bad,
		Text = "X",
		Parent = p,
	})
	Ui.corner(closeButton)
	table.insert(conns, closeButton.Activated:Connect(close))

	local list = Instance.new("Frame")
	list.Name = "List"
	list.BackgroundTransparency = 1
	list.BorderSizePixel = 0
	list.Position = UDim2.fromOffset(PADDING, TITLE_HEIGHT + 8)
	list.Size = UDim2.new(1, -PADDING * 2, 0, 2 * CARD_HEIGHT + CARD_GAP)
	list.Parent = p
	local layout = Instance.new("UIListLayout")
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, CARD_GAP)
	layout.Parent = list

	buildCard(list, "pass", "2x Shards", 1)
	buildCard(list, "boost", "Tank Boost", 2)

	Ui.label({
		Name = "Footer",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -8),
		Size = UDim2.new(1, -PADDING * 2, 0, FOOTER_HEIGHT),
		Text = "Optional extras - everything can be earned for free!",
		TextTransparency = 0.3,
		Parent = p,
	})
end

local function chipAnchor(): Vector2
	return if Responsive.isTouch() then Vector2.zero else Vector2.new(0.5, 0)
end

local function chipPosition(): UDim2
	if Responsive.isTouch() then
		-- Right of the goal card (same row) so the chip never overlaps it on narrow phones.
		local goal = Responsive.goalPosition()
		local goalSize = Responsive.goalSize()
		return UDim2.fromOffset(
			goal.X.Offset + goalSize.X + CHIP_GAP * 2,
			goal.Y.Offset + (goalSize.Y - CHIP_SIZE.Y) / 2
		)
	end
	return UDim2.new(0.5, 0, 0, Responsive.pillBottom() + CHIP_GAP)
end

local function buildChip()
	local screen = Ui.screen("BoostHud")
	local frame = Ui.frame({
		Name = "BoostChip",
		AnchorPoint = chipAnchor(),
		Position = chipPosition(),
		Size = UDim2.fromOffset(CHIP_SIZE.X, CHIP_SIZE.Y),
		Visible = false,
		Parent = screen,
	})
	Ui.corner(frame, CHIP_SIZE.Y // 2)
	Ui.stroke(frame, Ui.colors.Good)
	Responsive.track(frame)
	chip = frame
	chipLabel = Ui.label({
		Name = "Text",
		Position = UDim2.fromOffset(8, 3),
		Size = UDim2.new(1, -16, 1, -6),
		TextColor3 = Ui.colors.Good,
		Parent = frame,
	})
	Responsive.onChanged(function()
		frame.AnchorPoint = chipAnchor()
		frame.Position = chipPosition()
	end)
end

function MonetizationUi.start()
	if started then
		return
	end
	started = true

	build()

	local button = Ui.sideButton("BoostsButton", "BOOSTS", BUTTON_ORDER)
	table.insert(conns, button.Activated:Connect(function()
		if isOpen then
			close()
		else
			open()
		end
	end))
	table.insert(conns, Ui.onOtherPanelOpened(PANEL_NAME, close))

	table.insert(conns, localPlayer:GetAttributeChangedSignal(OWNS_ATTR):Connect(refreshCards))

	if Monetization.productEnabled() then
		buildChip()
		table.insert(conns, localPlayer:GetAttributeChangedSignal(BOOST_ATTR):Connect(function()
			refreshChip()
			refreshCards()
			startTimer()
		end))
		refreshChip()
		startTimer()
	end
	refreshCards()
end

return MonetizationUi
