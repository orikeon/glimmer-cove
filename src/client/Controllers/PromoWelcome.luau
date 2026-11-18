--!strict
-- Welcome code card (T166). Shows a centred modal once while State "promoWelcome" holds a code (the server sends
-- false once the code is redeemed or the card was answered), the tutorial is done (State "tutorial" == true) and
-- no panel is open; otherwise it waits and re-checks every Config.Promos.Welcome.Retry seconds.
-- Redeem: opens Store -> Codes with the code prefilled (the player presses Redeem there); Later (also Escape /
-- ButtonB): just closes. Both fire PromoWelcomeSeen, so the card never shows again for this profile.
local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local Lib = script.Parent.Parent:WaitForChild("Lib")
local Ui = require(Lib:WaitForChild("Ui"))
local Panel = require(Lib:WaitForChild("Panel"))
local Responsive = require(Lib:WaitForChild("Responsive"))

local State = require(script.Parent:WaitForChild("State"))
local StorePanel = require(script.Parent:WaitForChild("StorePanel"))

local PR = Config.Promos
local TEXT = PR.Text
local W = PR.Welcome
local P = Config.Panel
local GUI_NAME = "PromoWelcome"
local BACK_ACTION = "PromoWelcomeBack"

local PromoWelcome = {}

local gui: ScreenGui? = nil
local card: Frame? = nil
local bodyLabel: TextLabel? = nil
local redeemButton: TextButton? = nil
local shownCode: string? = nil -- code of the card on screen, nil while hidden
local answered = false -- answered this session (the server flag may not have synced back yet)
local waiting = false
local escapeConn: RBXScriptConnection? = nil
local started = false

local function pendingCode(): string?
	local code = State.get("promoWelcome")
	if answered or type(code) ~= "string" or code == "" then
		return nil
	end
	return code
end

local function canShow(): boolean
	return pendingCode() ~= nil and State.get("tutorial") == true and Ui.openPanelName() == ""
end

local function fill(text: string, code: string): string
	-- Plain-text replace (the placeholder holds pattern characters).
	local first, last = string.find(text, PR.CodePlaceholder, 1, true)
	if first == nil or last == nil then
		return text
	end
	return string.sub(text, 1, first - 1) .. code .. string.sub(text, last + 1)
end

-- Card size in UI units: Width x Height, capped to the gui minus ScreenMargin on each side.
local function layout()
	local g = gui
	local c = card
	if g == nil or c == nil then
		return
	end
	local scale = Responsive.scale()
	local free = Responsive.guiSizePx(g) / (if scale > 0 then scale else 1) - Vector2.new(W.ScreenMargin, W.ScreenMargin) * 2
	c.Size = UDim2.fromOffset(math.min(W.Width, math.max(0, free.X)), math.min(W.Height, math.max(0, free.Y)))
end

local function hide()
	local g = gui
	if g then
		g.Enabled = false
	end
	shownCode = nil
	local conn = escapeConn
	if conn then
		conn:Disconnect()
		escapeConn = nil
	end
	ContextActionService:UnbindAction(BACK_ACTION)
	if GuiService.SelectedObject and g and GuiService.SelectedObject:IsDescendantOf(g) then
		GuiService.SelectedObject = nil
	end
end

local function markSeen()
	answered = true
	local ok, err = pcall(function()
		Remotes.event("PromoWelcomeSeen"):FireServer()
	end)
	if not ok then
		warn(`[PromoWelcome] PromoWelcomeSeen failed: {tostring(err)}`)
	end
end

local function onLater()
	if shownCode == nil then
		return
	end
	hide()
	markSeen()
end

local function onRedeem()
	local code = shownCode
	if code == nil then
		return
	end
	hide()
	markSeen()
	StorePanel.openCodes(code)
end

local function onBack(_: string, state: Enum.UserInputState, _: InputObject): Enum.ContextActionResult
	if state ~= Enum.UserInputState.Begin then
		return Enum.ContextActionResult.Pass
	end
	onLater()
	return Enum.ContextActionResult.Sink
end

local function build()
	local g = Ui.screen(GUI_NAME)
	g.DisplayOrder = W.DisplayOrder
	g.Enabled = false
	gui = g

	-- Full-screen dim that swallows clicks so nothing underneath (side menu, world) is pressed while the card is up.
	local backdrop = Ui.button({
		Name = "Backdrop",
		Text = "",
		AutoButtonColor = false,
		Selectable = false,
		BackgroundColor3 = W.Backdrop,
		BackgroundTransparency = W.BackdropTransparency,
		Size = UDim2.fromScale(1, 1),
		Parent = g,
	})
	backdrop.ZIndex = 1

	local c = Ui.frame({
		Name = "Card",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		ZIndex = backdrop.ZIndex + 1,
		Parent = g,
	})
	Ui.corner(c)
	Ui.stroke(c, Ui.colors.Accent)
	card = c

	local inner = Instance.new("Frame")
	inner.Name = "Inner"
	inner.BackgroundTransparency = 1
	inner.BorderSizePixel = 0
	inner.Position = UDim2.fromOffset(W.Pad, W.Pad)
	inner.Size = UDim2.new(1, -W.Pad * 2, 1, -W.Pad * 2)
	inner.ZIndex = c.ZIndex
	inner.Parent = c

	Ui.label({
		Name = "Title",
		Text = TEXT.WelcomeTitle,
		TextColor3 = Ui.colors.Accent,
		Size = UDim2.new(1, 0, 0, W.TitleHeight),
		ZIndex = c.ZIndex,
		Parent = inner,
	})

	local body = Ui.label({
		Name = "Body",
		Text = "",
		Position = UDim2.fromOffset(0, W.TitleHeight + W.Pad / 2),
		Size = UDim2.new(1, 0, 1, -(W.TitleHeight + W.ButtonsHeight + W.Pad)),
		ZIndex = c.ZIndex,
		Parent = inner,
	})
	Ui.hintText(body)
	bodyLabel = body

	local buttons = Instance.new("Frame")
	buttons.Name = "Buttons"
	buttons.BackgroundTransparency = 1
	buttons.BorderSizePixel = 0
	buttons.AnchorPoint = Vector2.new(0, 1)
	buttons.Position = UDim2.fromScale(0, 1)
	buttons.Size = UDim2.new(1, 0, 0, W.ButtonsHeight)
	buttons.ZIndex = c.ZIndex
	buttons.Parent = inner
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Horizontal
	list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	list.VerticalAlignment = Enum.VerticalAlignment.Center
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, W.ButtonGap)
	list.Parent = buttons

	local size = Vector2.new(W.ButtonWidth, W.ButtonsHeight)
	local redeem = Panel.button(buttons, TEXT.WelcomeRedeem, size)
	redeem.Name = "Redeem"
	redeem.LayoutOrder = 1
	redeem.ZIndex = c.ZIndex
	Panel.styleClaim(redeem)
	redeem.Name = "Redeem"
	redeem.Activated:Connect(onRedeem)
	redeemButton = redeem

	local later = Panel.button(buttons, TEXT.WelcomeLater, size)
	later.Name = "Later"
	later.LayoutOrder = 2
	later.ZIndex = c.ZIndex
	later.BackgroundColor3 = P.Disabled
	later.Activated:Connect(onLater)

	layout()
	Responsive.onChanged(layout)
	g:GetPropertyChangedSignal("AbsoluteSize"):Connect(layout)
end

local function show(code: string)
	if gui == nil then
		build()
	end
	local g = gui :: ScreenGui
	local body = bodyLabel
	if body then
		body.Text = fill(TEXT.WelcomeBody, code)
	end
	shownCode = code
	layout()
	g.Enabled = true

	escapeConn = UserInputService.InputBegan:Connect(function(input: InputObject)
		if input.KeyCode == Enum.KeyCode.Escape then
			onLater()
		end
	end)
	-- Above GamepadNav's ButtonB action (which would only close panels, none is open here).
	ContextActionService:BindActionAtPriority(BACK_ACTION, onBack, false, W.ActionPriority, Enum.KeyCode.ButtonB)
	if UserInputService.GamepadEnabled and redeemButton then
		GuiService.SelectedObject = redeemButton
	end
end

-- Waits until the card may show (tutorial done, no panel open), then shows it once. Stops when there is no
-- pending code any more. A panel opened during StartDelay pushes the card back to the next free moment.
local function waitAndShow()
	if waiting or shownCode ~= nil or pendingCode() == nil then
		return
	end
	waiting = true
	task.spawn(function()
		while pendingCode() ~= nil and shownCode == nil do
			if canShow() then
				task.wait(W.StartDelay)
				local code = pendingCode()
				if code and canShow() and shownCode == nil then
					show(code)
					break
				end
			else
				task.wait(W.Retry)
			end
		end
		waiting = false
	end)
end

local function onWelcomeChanged()
	-- Redeemed elsewhere (Store) or answered: drop a card that is still up, without firing again.
	if shownCode ~= nil and pendingCode() == nil then
		hide()
		return
	end
	waitAndShow()
end

function PromoWelcome.start()
	if started then
		return
	end
	started = true
	State.ready()
	State.onChanged("promoWelcome", onWelcomeChanged)
	State.onChanged("tutorial", waitAndShow)
	waitAndShow()
end

return PromoWelcome
