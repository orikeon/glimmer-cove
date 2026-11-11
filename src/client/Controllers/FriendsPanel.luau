--!strict
-- Friends panel (GDD 3.9, 3.10, 9): daily gift/splash counters and the friends bonus from the `social` state key,
-- plus one row per other player in the server with Visit (VisitCove) and Gift (SendGift) buttons.
-- Display only: the server validates every gift and visit; buttons only send a number userId.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Format = require(Shared:WaitForChild("Format"))

local Lib = script.Parent.Parent:WaitForChild("Lib")
local Ui = require(Lib:WaitForChild("Ui"))
local Panel = require(Lib:WaitForChild("Panel"))
local Sound = require(Lib:WaitForChild("Sound"))

local State = require(script.Parent:WaitForChild("State"))

local P = Config.Panel
local STATE_KEY = "social"
local MAIN_TAB = "Main"
local HINT_TEXT = "Walk to a friend's pool and Splash it to help it make pearls."
local EMPTY_TEXT = "Nobody else is here yet. Friends make the lighthouse fill faster."
local CONFIRM_SOUND = "ui_confirm"

local localPlayer = Players.LocalPlayer

local FriendsPanel = {}

FriendsPanel.panel = (nil :: any) :: Panel.PanelObj

local content: Frame? = nil
local giftsLabel: TextLabel? = nil
local splashLabel: TextLabel? = nil
local bonusLabel: TextLabel? = nil
local rebuildQueued = false
local visitReadyAt = 0
local prevGiftsLeft: number? = nil
local playerConns: { [Player]: RBXScriptConnection } = {}
-- Players still listed by GetPlayers() during PlayerRemoving; hidden from the list right away.
local leaving: { [Player]: boolean } = {}
local started = false

-- Safe readers --------------------------------------------------------------------------------------

local function num(v: any): number
	return if type(v) == "number" and v == v then v else 0
end

local function tbl(v: any): { [any]: any }
	return if type(v) == "table" then v else {}
end

local function levelOf(player: Player): number?
	local stats = player:FindFirstChild("leaderstats")
	local level = if stats then stats:FindFirstChild("Level") else nil
	if level and (level:IsA("IntValue") or level:IsA("NumberValue")) then
		return (level :: any).Value
	end
	return nil
end

local function otherPlayers(): { Player }
	local out: { Player } = {}
	local present: { [Player]: boolean } = {}
	for _, player in Players:GetPlayers() do
		present[player] = true
		if player ~= localPlayer and not leaving[player] then
			table.insert(out, player)
		end
	end
	-- Forget leavers once Players no longer lists them.
	for player in leaving do
		if not present[player] then
			leaving[player] = nil
		end
	end
	table.sort(out, function(a: Player, b: Player): boolean
		return string.lower(a.DisplayName) < string.lower(b.DisplayName)
	end)
	return out
end

-- Header ---------------------------------------------------------------------------------------------

local function updateHeader()
	local social = tbl(State.get(STATE_KEY))
	local gifts = giftsLabel
	if gifts then
		gifts.Text = `Gifts left today: {Format.number(num(social.GiftsLeft))}`
	end
	local splash = splashLabel
	if splash then
		splash.Text = `Splashes left: {Format.number(num(social.SplashesLeft))}`
	end
	local bonus = bonusLabel
	if bonus then
		local percent = math.round(num(social.FriendBonus) * P.PercentScale)
		bonus.Text = `Friend bonus: +{percent}% pool pearls`
	end
end

local function buildHeader(body: Frame)
	local line = P.FriendsHeaderLine
	local header = Instance.new("Frame")
	header.Name = "Header"
	header.BackgroundTransparency = 1
	header.BorderSizePixel = 0
	header.Size = UDim2.new(1, 0, 0, line * P.FriendsHeaderLines)
	header.Parent = body

	giftsLabel = Ui.label({
		Name = "Gifts",
		Text = "",
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.new(0.5, 0, 0, line),
		Parent = header,
	})
	splashLabel = Ui.label({
		Name = "Splashes",
		Text = "",
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.new(0.5, 0, 0, line),
		Parent = header,
	})
	bonusLabel = Ui.label({
		Name = "Bonus",
		Text = "",
		TextColor3 = Ui.colors.Accent,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(0, line),
		Size = UDim2.new(1, 0, 0, line),
		Parent = header,
	})
	local hint = Ui.label({
		Name = "Hint",
		Text = HINT_TEXT,
		TextColor3 = P.SubText,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(0, line * 2),
		Size = UDim2.new(1, 0, 0, line),
		Parent = header,
	})
	Ui.hintText(hint)

	local area = Instance.new("Frame")
	area.Name = "Content"
	area.BackgroundTransparency = 1
	area.BorderSizePixel = 0
	area.Position = UDim2.fromOffset(0, line * P.FriendsHeaderLines + P.ListPadding)
	area.Size = UDim2.new(1, 0, 1, -(line * P.FriendsHeaderLines + P.ListPadding))
	area.Parent = body
	content = area
end

-- Rows -----------------------------------------------------------------------------------------------

local function styleDisabled(button: TextButton)
	button.Active = false
	button.AutoButtonColor = false
	button.BackgroundColor3 = P.Disabled
	button.TextColor3 = Ui.colors.Text
end

local function visitReady(): boolean
	return os.clock() >= visitReadyAt
end

local queueRebuild: () -> ()

local function onVisit(userId: number)
	if not visitReady() then
		return
	end
	visitReadyAt = os.clock() + Config.Travel.Cooldown
	Remotes.event("VisitCove"):FireServer(userId)
	queueRebuild()
	task.delay(Config.Travel.Cooldown, queueRebuild)
	FriendsPanel.panel.close()
end

local function playerRow(list: ScrollingFrame, order: number, player: Player, social: { [any]: any })
	local height = Panel.rowHeight()
	local frame = Panel.row(list, height)
	frame.Name = `Player{player.UserId}`
	frame.LayoutOrder = order

	local buttonWidth = math.max(P.FriendsButtonWidth, P.ButtonMin.X)
	local right = (buttonWidth + P.RowInset) * 2 + P.RowInset
	local textWidth = UDim2.new(1, -(P.RowTextPad + right), 0, 0)

	Ui.label({
		Name = "Name",
		Text = player.DisplayName,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(P.RowTextPad, 0),
		Size = textWidth + UDim2.fromScale(0, P.UpgradeNameFrac),
		Parent = frame,
	})
	local parts: { string } = {}
	local level = levelOf(player)
	if level then
		table.insert(parts, `Lv {Format.number(level)}`)
	end
	local plotIndex = player:GetAttribute("PlotIndex")
	if type(plotIndex) == "number" then
		table.insert(parts, `Cove {plotIndex}`)
	end
	local sub = Ui.label({
		Name = "Info",
		Text = table.concat(parts, "    "),
		TextColor3 = P.SubText,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.new(0, P.RowTextPad, P.UpgradeNameFrac, 0),
		Size = textWidth + UDim2.fromScale(0, 1 - P.UpgradeNameFrac),
		Parent = frame,
	})
	Ui.hintText(sub)

	local userId = player.UserId
	local size = Vector2.new(buttonWidth, height - P.RowInset * 2)

	local gifted = tbl(social.Gifted)[tostring(userId)] == true
	local giftOpen = not gifted and num(social.GiftsLeft) > 0
	local gift = Panel.button(frame, if gifted then "Sent" else "Gift", size)
	gift.Name = "Gift"
	gift.AnchorPoint = Vector2.new(1, 0.5)
	gift.Position = UDim2.new(1, -P.RowInset, 0.5, 0)
	if giftOpen then
		gift.BackgroundColor3 = Ui.colors.Good
		gift.TextColor3 = P.DarkText
		gift.Activated:Connect(function()
			Remotes.event("SendGift"):FireServer(userId)
		end)
	else
		styleDisabled(gift)
	end

	local visit = Panel.button(frame, "Visit", size)
	visit.Name = "Visit"
	visit.AnchorPoint = Vector2.new(1, 0.5)
	visit.Position = UDim2.new(1, -(P.RowInset * 2 + buttonWidth), 0.5, 0)
	if visitReady() then
		visit.Activated:Connect(function()
			onVisit(userId)
		end)
	else
		styleDisabled(visit)
	end
end

local function rebuild()
	updateHeader()
	local area = content
	if area == nil then
		return
	end
	local old = area:FindFirstChild("List")
	local canvas = if old and old:IsA("ScrollingFrame") then old.CanvasPosition else Vector2.zero
	area:ClearAllChildren()

	local others = otherPlayers()
	if #others == 0 then
		local empty = Ui.label({
			Name = "Empty",
			Text = EMPTY_TEXT,
			TextColor3 = P.SubText,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.new(1, 0, 0, P.FriendsEmptyHeight),
			Parent = area,
		})
		empty.TextWrapped = true
		return
	end

	local social = tbl(State.get(STATE_KEY))
	local list = Panel.list(area)
	for i, player in others do
		playerRow(list, i, player, social)
	end
	list.CanvasPosition = canvas
end

-- Coalesces several triggers (state patch + join) into one rebuild.
queueRebuild = function()
	if rebuildQueued then
		return
	end
	rebuildQueued = true
	task.defer(function()
		rebuildQueued = false
		rebuild()
	end)
end

-- Players --------------------------------------------------------------------------------------------

local function onPlayerAdded(player: Player)
	if player == localPlayer or playerConns[player] ~= nil then
		return
	end
	playerConns[player] = player:GetAttributeChangedSignal("PlotIndex"):Connect(queueRebuild)
	queueRebuild()
end

local function onPlayerRemoving(player: Player)
	leaving[player] = true
	local conn = playerConns[player]
	if conn then
		conn:Disconnect()
		playerConns[player] = nil
	end
	queueRebuild()
end

local function onSocial(value: any)
	local left = num(tbl(value).GiftsLeft)
	local prev = prevGiftsLeft
	if prev ~= nil and left < prev then
		Sound.play(CONFIRM_SOUND)
	end
	prevGiftsLeft = left
	queueRebuild()
end

-- Lifecycle ------------------------------------------------------------------------------------------

function FriendsPanel.init()
	local panel = Panel.create({ Name = "Friends", Title = "Friends in the Cove" })
	FriendsPanel.panel = panel
	Panel.sideButton("Friends", "Friends", P.SideOrder.Friends, panel)
	buildHeader(panel.Tabs[MAIN_TAB])
	panel.onOpen(rebuild)
	rebuild()
end

function FriendsPanel.start()
	if started then
		return
	end
	started = true
	-- Seed so the first sync never plays a sound.
	local social = State.get(STATE_KEY)
	if type(social) == "table" then
		prevGiftsLeft = num(social.GiftsLeft)
	end
	State.onChanged(STATE_KEY, onSocial)

	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
	end
	rebuild()
end

return FriendsPanel
