--!strict
-- Cove panel (GDD 9): Upgrades tab (GDD 4.5). Later tasks add the Pool and Decor tabs via CovePanel.panel.
-- The client only displays pearls and upgrade levels; purchases go through the BuyUpgrade remote.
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
local UPGRADES_TAB = "Upgrades"

type UpgradeRow = {
	id: string,
	max: number,
	base: number,
	growth: number,
	frame: Frame,
	level: TextLabel,
	buy: TextButton,
	lastLevel: number?,
}

local CovePanel = {}

CovePanel.panel = (nil :: any) :: Panel.PanelObj

local rows: { UpgradeRow } = {}
local started = false

local function pearls(): number
	local v = State.get("pearls")
	return if type(v) == "number" then v else 0
end

local function levelOf(id: string, max: number): number
	local upgrades = State.get("upgrades")
	if type(upgrades) ~= "table" then
		return 0
	end
	local raw = upgrades[id]
	if type(raw) ~= "number" or raw ~= raw then
		return 0
	end
	return math.clamp(math.floor(raw), 0, max)
end

-- GDD 4.5: cost of the next level, `level` is the current level (0 first).
local function costOf(row: UpgradeRow, level: number): number
	return math.floor(row.base * row.growth ^ level + 0.5)
end

local function refresh()
	local have = pearls()
	for _, row in rows do
		local level = levelOf(row.id, row.max)
		row.level.Text = `Lv {level}/{row.max}`
		if level >= row.max then
			row.buy.Text = "Max"
			row.buy.Active = false
			row.buy.AutoButtonColor = false
			row.buy.BackgroundColor3 = P.Disabled
			row.buy.TextColor3 = Ui.colors.Text
		else
			local cost = costOf(row, level)
			local affordable = have >= cost
			row.buy.Text = Format.number(cost)
			row.buy.Active = true
			row.buy.AutoButtonColor = true
			row.buy.BackgroundColor3 = if affordable then Ui.colors.Good else P.Disabled
			row.buy.TextColor3 = if affordable then P.DarkText else Ui.colors.Text
		end
		local last = row.lastLevel
		if last ~= nil and level > last then
			Sound.play("ui_confirm")
			Ui.pop(row.frame)
		end
		row.lastLevel = level
	end
end

local function onBuy(row: UpgradeRow)
	local level = levelOf(row.id, row.max)
	if level >= row.max then
		Sound.play("ui_error")
		return
	end
	if pearls() >= costOf(row, level) then
		Remotes.event("BuyUpgrade"):FireServer(row.id)
	else
		Sound.play("ui_error")
	end
end

local function buildRow(list: ScrollingFrame, index: number, data: { [string]: any }): UpgradeRow
	local height = Panel.rowHeight()
	local frame = Panel.row(list, height)
	frame.Name = data.Id
	frame.LayoutOrder = index

	-- Fixed-width columns from the right edge: [inset][Buy][inset][Level], the info column fills the rest,
	-- so the Buy button can never cover the level text on narrow panels.
	local buyWidth = math.max(P.BuyButtonWidth, P.ButtonMin.X)
	local buyArea = buyWidth + P.RowInset * 2
	local rightArea = buyArea + P.UpgradeLevelWidth

	local info = Instance.new("Frame")
	info.Name = "Info"
	info.BackgroundTransparency = 1
	info.BorderSizePixel = 0
	info.Position = UDim2.fromOffset(P.RowTextPad, 0)
	info.Size = UDim2.new(1, -(P.RowTextPad + rightArea), 1, 0)
	info.ClipsDescendants = true
	info.Parent = frame

	Ui.label({
		Name = "Name",
		Text = data.Name,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.fromScale(1, P.UpgradeNameFrac),
		Parent = info,
	})
	Ui.label({
		Name = "Line",
		Text = data.Line,
		TextColor3 = P.SubText,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromScale(0, P.UpgradeNameFrac),
		Size = UDim2.fromScale(1, 1 - P.UpgradeNameFrac),
		Parent = info,
	})

	local level = Ui.label({
		Name = "Level",
		Text = "",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -buyArea, 0, 0),
		Size = UDim2.new(0, P.UpgradeLevelWidth, 1, 0),
		Parent = frame,
	})

	local buy = Panel.button(frame, "", Vector2.new(buyWidth, height - P.RowInset * 2))
	buy.Name = "Buy"
	buy.AnchorPoint = Vector2.new(1, 0.5)
	buy.Position = UDim2.new(1, -P.RowInset, 0.5, 0)

	local row: UpgradeRow = {
		id = data.Id,
		max = data.Max,
		base = data.Base,
		growth = data.Growth,
		frame = frame,
		level = level,
		buy = buy,
		lastLevel = nil,
	}
	buy.Activated:Connect(function()
		onBuy(row)
	end)
	return row
end

function CovePanel.init()
	local panel = Panel.create({ Name = "Cove", Title = "Your Cove", Tabs = { UPGRADES_TAB } })
	CovePanel.panel = panel
	Panel.sideButton("Cove", "Cove", P.SideOrder.Cove, panel)

	local list = Panel.list(panel.Tabs[UPGRADES_TAB])
	for i, data in Config.Upgrades do
		table.insert(rows, buildRow(list, i, data :: any))
	end
end

function CovePanel.start()
	if started then
		return
	end
	started = true
	State.onChanged("upgrades", function()
		refresh()
	end)
	State.onChanged("pearls", function()
		refresh()
	end)
	refresh()
end

return CovePanel
