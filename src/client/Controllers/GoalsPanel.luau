--!strict
-- Goals panel (GDD 6.1-6.5, 9): Today tab (daily quests, Daily Trio, login streak), Week tab (weekly challenge,
-- weekday themes) and Season tab (Tide Stars, free and premium tracks). Display only: the server owns quest
-- progress, streaks and season claims; claims go through ClaimQuest / ClaimStreak / ClaimSeasonTier.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Format = require(Shared:WaitForChild("Format"))
local WorldClock = require(Shared:WaitForChild("WorldClock"))

local Lib = script.Parent.Parent:WaitForChild("Lib")
local Ui = require(Lib:WaitForChild("Ui"))
local Panel = require(Lib:WaitForChild("Panel"))
local Sound = require(Lib:WaitForChild("Sound"))

local State = require(script.Parent:WaitForChild("State"))

local P = Config.Panel
local TODAY_TAB = "Today"
local WEEK_TAB = "Week"
local SEASON_TAB = "Season"
local TRACK_FREE = "free"
local TRACK_PREMIUM = "premium"
local SEASON_NOTE = "Seasons come back. Unclaimed rewards are delivered when the season ends."
local WEEKDAY_SHORT: { string } = { "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" }
local CLAIM_SOUND = "quest_claim"

type TabView = { content: Frame, footer: TextLabel }

local GoalsPanel = {}

GoalsPanel.panel = (nil :: any) :: Panel.PanelObj

local todayView: TabView? = nil
local weekView: TabView? = nil
local seasonView: TabView? = nil
local seasonEndsLabel: TextLabel? = nil
local builtWeekday = -1
local rebuildQueued = false
local tickToken = 0
local started = false

-- Last seen "claimable" flag per claim (daily1..3, trio, weekly, streak); nil until first seen.
local prevClaimable: { [string]: boolean } = {}

-- Safe readers --------------------------------------------------------------------------------------

local function num(v: any): number
	return if type(v) == "number" and v == v then v else 0
end

local function tbl(v: any): { [any]: any }
	return if type(v) == "table" then v else {}
end

local function str(v: any): string
	return if type(v) == "string" then v else ""
end

local function isLocked(): boolean
	return num(State.get("level")) < Config.Unlocks.Goals
end

local function questClaimable(q: { [any]: any }): boolean
	return num(q.Progress) >= num(q.Target) and q.Claimed ~= true
end

-- Building blocks -----------------------------------------------------------------------------------

local function makeTabView(body: Frame, footerHeight: number?): TabView
	local height = footerHeight or P.GoalsFooterHeight
	local content = Instance.new("Frame")
	content.Name = "Content"
	content.BackgroundTransparency = 1
	content.BorderSizePixel = 0
	content.Size = UDim2.new(1, 0, 1, -(height + P.ListPadding))
	content.Parent = body

	local footer = Ui.label({
		Name = "Footer",
		Text = "",
		TextColor3 = P.SubText,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, height),
		Parent = body,
	})
	return { content = content, footer = footer }
end

-- Clears the tab content and returns the old scroll position so a rebuild does not jump.
local function clearContent(view: TabView): Vector2
	local old = view.content:FindFirstChild("List")
	local canvas = if old and old:IsA("ScrollingFrame") then old.CanvasPosition else Vector2.zero
	view.content:ClearAllChildren()
	return canvas
end

local function showLocked(view: TabView)
	clearContent(view)
	view.footer.Visible = false
	Ui.label({
		Name = "Locked",
		Text = `Reach level {Config.Unlocks.Goals} to unlock Goals`,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(1, 0, 0, P.GoalsSectionHeight),
		Parent = view.content,
	})
end

local function sectionLabel(list: ScrollingFrame, order: number, text: string, height: number): TextLabel
	return Ui.label({
		Name = "Section",
		Text = text,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.new(1, 0, 0, height),
		LayoutOrder = order,
		Parent = list,
	})
end

local function rightButton(frame: Frame, text: string, height: number): TextButton
	local button = Panel.button(frame, text, Vector2.new(P.GoalsRightWidth, height - P.RowInset * 2))
	button.AnchorPoint = Vector2.new(1, 0.5)
	button.Position = UDim2.new(1, -P.RowInset, 0.5, 0)
	return button
end

local function styleClaim(button: TextButton)
	button.Name = "Claim"
	button.BackgroundColor3 = Ui.colors.Good
	button.TextColor3 = P.DarkText
end

local function styleDone(button: TextButton)
	button.Name = "Done"
	button.Active = false
	button.AutoButtonColor = false
	button.BackgroundColor3 = P.Disabled
	button.TextColor3 = Ui.colors.Text
end

local function rightArea(): number
	return math.max(P.GoalsRightWidth, P.ButtonMin.X) + P.RowInset * 2
end

-- Right column: Claim (fires `onClaim`), Done (claimed) or the reward text.
local function claimColumn(frame: Frame, height: number, claimable: boolean, claimed: boolean, rewards: string, onClaim: () -> ())
	if claimable then
		local button = rightButton(frame, "Claim", height)
		styleClaim(button)
		button.Activated:Connect(onClaim)
	elseif claimed then
		styleDone(rightButton(frame, "Done", height))
	elseif rewards ~= "" then
		local label = Ui.label({
			Name = "Reward",
			Text = rewards,
			TextColor3 = Ui.colors.Accent,
			TextXAlignment = Enum.TextXAlignment.Right,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -P.RowInset, 0, 0),
			Size = UDim2.new(0, rightArea() - P.RowInset, 1, 0),
			Parent = frame,
		})
		Ui.hintText(label)
	end
end

-- Quest row: text over a progress bar with "p/target", claim column on the right.
local function questRow(list: ScrollingFrame, order: number, quest: { [any]: any }, rewards: string, onClaim: () -> ())
	local height = Panel.rowHeight()
	local frame = Panel.row(list, height)
	frame.Name = `Quest{order}`
	frame.LayoutOrder = order

	local info = Instance.new("Frame")
	info.Name = "Info"
	info.BackgroundTransparency = 1
	info.BorderSizePixel = 0
	info.Position = UDim2.fromOffset(P.RowTextPad, P.RowInset)
	info.Size = UDim2.new(1, -(P.RowTextPad + rightArea()), 1, -P.RowInset * 2)
	info.ClipsDescendants = true
	info.Parent = frame

	Ui.label({
		Name = "Text",
		Text = str(quest.Text),
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.fromScale(1, P.GoalsTextFrac),
		Parent = info,
	})

	local progress = num(quest.Progress)
	local target = num(quest.Target)
	local back = Ui.frame({
		Name = "Bar",
		BackgroundColor3 = P.GoalsBarBack,
		BackgroundTransparency = 0,
		Position = UDim2.fromScale(0, P.GoalsTextFrac),
		Size = UDim2.fromScale(1, 1 - P.GoalsTextFrac),
		Parent = info,
	})
	Ui.corner(back)
	local fill = Ui.frame({
		Name = "Fill",
		BackgroundColor3 = if quest.Claimed == true then P.Disabled else P.GoalsBarFill,
		BackgroundTransparency = 0,
		Size = UDim2.fromScale(if target > 0 then math.clamp(progress / target, 0, 1) else 0, 1),
		Parent = back,
	})
	Ui.corner(fill)
	local count = Ui.label({
		Name = "Count",
		Text = `{Format.number(progress)}/{Format.number(target)}`,
		Size = UDim2.fromScale(1, 1),
		ZIndex = back.ZIndex + 1,
		Parent = back,
	})
	Ui.stroke(count, P.DarkText)

	claimColumn(frame, height, questClaimable(quest), quest.Claimed == true, rewards, onClaim)
end

-- Today tab ----------------------------------------------------------------------------------------

local function claimQuest(kind: string, index: number)
	Remotes.event("ClaimQuest"):FireServer(kind, index)
end

local function buildStreak(list: ScrollingFrame, order: number): number
	local streak = tbl(State.get("streak"))
	local days = tbl(streak.Days)
	local nextDay = num(streak.NextDay)

	order += 1
	sectionLabel(list, order, `Daily streak: {Format.number(num(streak.Count))} days (week {Format.number(num(streak.Weeks) + 1)})`, P.GoalsSectionHeight)

	order += 1
	local chips = Instance.new("Frame")
	chips.Name = "Chips"
	chips.BackgroundTransparency = 1
	chips.BorderSizePixel = 0
	chips.Size = UDim2.new(1, 0, 0, P.GoalsChipHeight)
	chips.LayoutOrder = order
	chips.Parent = list
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, P.GoalsChipGap)
	layout.Parent = chips
	-- Room for the highlight stroke so the outer chips are not clipped.
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, P.GoalsChipStroke)
	pad.PaddingRight = UDim.new(0, P.GoalsChipStroke)
	pad.PaddingTop = UDim.new(0, P.GoalsChipStroke)
	pad.PaddingBottom = UDim.new(0, P.GoalsChipStroke)
	pad.Parent = chips

	local count = #days
	for i = 1, count do
		local chip = Ui.frame({
			Name = `Day{i}`,
			Size = UDim2.new(1 / count, -P.GoalsChipGap * (count - 1) / count, 1, 0),
			LayoutOrder = i,
			Parent = chips,
		})
		Ui.corner(chip)
		if i == nextDay then
			Ui.stroke(chip, Ui.colors.Accent, P.GoalsChipStroke)
		end
		Ui.label({
			Name = "Day",
			Text = `Day {i}`,
			Size = UDim2.fromScale(1, P.GoalsChipLabelFrac),
			Parent = chip,
		})
		local reward = Ui.label({
			Name = "Reward",
			Text = str(days[i]),
			TextColor3 = P.SubText,
			Position = UDim2.fromScale(0, P.GoalsChipLabelFrac),
			Size = UDim2.fromScale(1, 1 - P.GoalsChipLabelFrac),
			Parent = chip,
		})
		Ui.hintText(reward)
	end

	order += 1
	local height = Panel.rowHeight()
	if streak.CanClaim == true then
		local holder = Instance.new("Frame")
		holder.Name = "StreakAction"
		holder.BackgroundTransparency = 1
		holder.BorderSizePixel = 0
		holder.Size = UDim2.new(1, 0, 0, height)
		holder.LayoutOrder = order
		holder.Parent = list
		local button = Panel.button(holder, `Claim day {Format.number(nextDay)}`, Vector2.new(P.GoalsActionWidth, height - P.RowInset * 2))
		styleClaim(button)
		button.AnchorPoint = Vector2.new(0.5, 0.5)
		button.Position = UDim2.fromScale(0.5, 0.5)
		button.Activated:Connect(function()
			Remotes.event("ClaimStreak"):FireServer()
		end)
	else
		local later = sectionLabel(list, order, "Come back tomorrow", height)
		later.Name = "StreakAction"
		later.TextXAlignment = Enum.TextXAlignment.Center
		later.TextColor3 = P.SubText
	end

	order += 1
	local note = sectionLabel(list, order, "Missing up to two days never breaks your streak.", P.GoalsNoteHeight)
	note.Name = "Note"
	note.TextColor3 = P.SubText
	Ui.hintText(note)
	return order
end

local function buildToday()
	local view = todayView
	if view == nil then
		return
	end
	if isLocked() then
		showLocked(view)
		return
	end
	local canvas = clearContent(view)
	view.footer.Visible = true
	local list = Panel.list(view.content)
	local quests = tbl(State.get("quests"))
	local rewards = str(quests.DailyRewards)

	local order = 0
	for i, raw in tbl(quests.Daily) do
		if type(i) == "number" and type(raw) == "table" then
			order += 1
			questRow(list, order, raw, rewards, function()
				claimQuest("daily", i)
			end)
		end
	end

	-- Daily Trio bonus.
	order += 1
	local trio = tbl(quests.Trio)
	local height = Panel.rowHeight()
	local frame = Panel.row(list, height)
	frame.Name = "Trio"
	frame.LayoutOrder = order
	local trioText = Ui.label({
		Name = "Text",
		Text = "Finish all three: " .. str(quests.TrioRewards),
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(P.RowTextPad, 0),
		Size = UDim2.new(1, -(P.RowTextPad + rightArea()), 1, 0),
		Parent = frame,
	})
	Ui.hintText(trioText)
	local trioClaimed = trio.Claimed == true
	claimColumn(frame, height, trio.Ready == true and not trioClaimed, trioClaimed, "", function()
		claimQuest("trio", 0)
	end)

	buildStreak(list, order)
	list.CanvasPosition = canvas
end

-- Week tab -----------------------------------------------------------------------------------------

local function weekdayRow(list: ScrollingFrame, order: number, index: number, today: boolean)
	local day = Config.Weekdays[index]
	local height = Panel.rowHeight()
	local frame = Panel.row(list, height)
	frame.Name = `Weekday{index}`
	frame.LayoutOrder = order
	if today then
		Ui.stroke(frame, Ui.colors.Accent)
	end

	Ui.label({
		Name = "Day",
		Text = WEEKDAY_SHORT[index] or "",
		TextColor3 = if today then Ui.colors.Accent else Ui.colors.Text,
		Position = UDim2.fromOffset(P.RowTextPad, 0),
		Size = UDim2.new(0, P.GoalsDayColWidth, 1, 0),
		Parent = frame,
	})
	local left = P.RowTextPad + P.GoalsDayColWidth + P.RowTextPad
	Ui.label({
		Name = "Name",
		Text = (if today then "Today: " else "") .. day.Name,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(left, 0),
		Size = UDim2.new(1, -(left + P.RowTextPad), P.GoalsNameFrac, 0),
		Parent = frame,
	})
	local line = Ui.label({
		Name = "Line",
		Text = day.Line,
		TextColor3 = P.SubText,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.new(0, left, P.GoalsNameFrac, 0),
		Size = UDim2.new(1, -(left + P.RowTextPad), 1 - P.GoalsNameFrac, 0),
		Parent = frame,
	})
	Ui.hintText(line)
end

local function buildWeek()
	local view = weekView
	if view == nil then
		return
	end
	builtWeekday = WorldClock.weekday()
	if isLocked() then
		showLocked(view)
		return
	end
	local canvas = clearContent(view)
	view.footer.Visible = true
	local list = Panel.list(view.content)
	local quests = tbl(State.get("quests"))

	local order = 1
	local weekly = quests.Weekly
	if type(weekly) == "table" then
		questRow(list, order, weekly, str(quests.WeeklyRewards), function()
			claimQuest("weekly", 0)
		end)
	else
		local none = sectionLabel(list, order, "No weekly challenge right now", Panel.rowHeight())
		none.TextColor3 = P.Disabled
	end

	order += 1
	sectionLabel(list, order, "This week's tides", P.GoalsSectionHeight)
	local todayIndex = builtWeekday + 1
	for i = 1, #Config.Weekdays do
		order += 1
		weekdayRow(list, order, i, i == todayIndex)
	end
	list.CanvasPosition = canvas
end

-- Season tab ---------------------------------------------------------------------------------------

local function tierReached(season: { [any]: any }, tier: number): boolean
	local perTier = num(season.StarsPerTier)
	return perTier > 0 and num(season.Stars) >= tier * perTier
end

-- Premium tiers are never claimable without HasPremium (the server checks the same rule).
local function tierClaimable(season: { [any]: any }, track: string, tier: number, cell: { [any]: any }): boolean
	if cell.Claimed == true or not tierReached(season, tier) then
		return false
	end
	return track == TRACK_FREE or season.HasPremium == true
end

local function tierCell(row: ScrollingFrame, season: { [any]: any }, track: string, tier: number, cell: { [any]: any })
	local size = P.SeasonCell
	local inset = P.SeasonCellInset
	local claimed = cell.Claimed == true
	local claimable = tierClaimable(season, track, tier, cell)
	local locked = not claimed and not claimable

	local frame = Ui.frame({
		Name = `Tier{tier}`,
		Size = UDim2.fromOffset(size.X, size.Y),
		LayoutOrder = tier,
		Parent = row,
	})
	if locked then
		frame.BackgroundColor3 = P.SeasonLockedBg
	end
	Ui.corner(frame)

	Ui.label({
		Name = "Tier",
		Text = `Tier {tier}`,
		TextColor3 = if locked then P.SubText else Ui.colors.Text,
		Position = UDim2.fromOffset(inset, 0),
		Size = UDim2.new(1, -inset * 2, P.SeasonCellTierFrac, 0),
		Parent = frame,
	})
	-- Reward text is always shown, also for premium tiers before any purchase (GDD 6.4).
	local reward = Ui.label({
		Name = "Reward",
		Text = str(cell.Text),
		TextColor3 = Ui.colors.Accent,
		Position = UDim2.new(0, inset, P.SeasonCellTierFrac, 0),
		Size = UDim2.new(1, -inset * 2, P.SeasonCellTextFrac, 0),
		Parent = frame,
	})
	Ui.hintText(reward)

	local stateTop = P.SeasonCellTierFrac + P.SeasonCellTextFrac
	if claimable then
		local button = Panel.button(frame, "Claim", Vector2.new(size.X - inset * 2, size.Y * (1 - stateTop) - inset))
		styleClaim(button)
		button.AnchorPoint = Vector2.new(0.5, 1)
		button.Position = UDim2.new(0.5, 0, 1, -inset)
		button.ZIndex = frame.ZIndex + 1
		button.Activated:Connect(function()
			Remotes.event("ClaimSeasonTier"):FireServer(track, tier)
		end)
	else
		Ui.label({
			Name = "State",
			Text = if claimed then "Claimed" else `{Format.number(tier * num(season.StarsPerTier))} stars`,
			TextColor3 = if claimed then Ui.colors.Good else P.SubText,
			Position = UDim2.new(0, inset, stateTop, 0),
			Size = UDim2.new(1, -inset * 2, 1 - stateTop, -inset),
			Parent = frame,
		})
	end
end

local function trackRow(list: ScrollingFrame, order: number, season: { [any]: any }, track: string, title: string, canvas: Vector2?): number
	local titleHeight = P.SeasonTrackTitleHeight
	order += 1
	local head = Instance.new("Frame")
	head.Name = `{title}Title`
	head.BackgroundTransparency = 1
	head.BorderSizePixel = 0
	head.Size = UDim2.new(1, 0, 0, titleHeight)
	head.LayoutOrder = order
	head.Parent = list
	Ui.label({
		Name = "Title",
		Text = title,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.new(0, P.SeasonTrackTitleWidth, 1, 0),
		Parent = head,
	})
	if track == TRACK_PREMIUM and season.HasPremium ~= true then
		local unlock = Ui.label({
			Name = "Unlock",
			Text = "Unlock in the Store",
			TextColor3 = Ui.colors.Accent,
			TextXAlignment = Enum.TextXAlignment.Left,
			Position = UDim2.fromOffset(P.SeasonTrackTitleWidth, 0),
			Size = UDim2.new(1, -P.SeasonTrackTitleWidth, 1, 0),
			Parent = head,
		})
		Ui.hintText(unlock)
	end

	order += 1
	local row = Instance.new("ScrollingFrame")
	row.Name = `{title}Row`
	row.BackgroundTransparency = 1
	row.BorderSizePixel = 0
	row.Size = UDim2.new(1, 0, 0, P.SeasonCell.Y + P.ScrollBarThickness)
	row.CanvasSize = UDim2.new()
	row.AutomaticCanvasSize = Enum.AutomaticSize.X
	row.ScrollingDirection = Enum.ScrollingDirection.X
	row.ScrollBarThickness = P.ScrollBarThickness
	row.ScrollBarImageColor3 = Ui.colors.Accent
	row.LayoutOrder = order
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, P.SeasonCellGap)
	layout.Parent = row
	row.Parent = list

	local cells = tbl(season[if track == TRACK_FREE then "Free" else "Premium"])
	for t = 1, num(season.Tiers) do
		tierCell(row, season, track, t, tbl(cells[t]))
	end
	if canvas then
		row.CanvasPosition = canvas
	end
	return order
end

local function buildSeason()
	local view = seasonView
	if view == nil then
		return
	end
	seasonEndsLabel = nil
	if isLocked() then
		showLocked(view)
		return
	end
	-- Keep the horizontal scroll of both tracks across rebuilds.
	local rowCanvas: { [string]: Vector2 } = {}
	local oldList = view.content:FindFirstChild("List")
	if oldList then
		for _, child in oldList:GetChildren() do
			if child:IsA("ScrollingFrame") then
				rowCanvas[child.Name] = child.CanvasPosition
			end
		end
	end
	local canvas = clearContent(view)
	view.footer.Visible = true
	view.footer.Text = SEASON_NOTE

	local season = tbl(State.get("season"))
	local list = Panel.list(view.content)
	local lineHeight = P.GoalsSectionHeight

	local order = 1
	local header = sectionLabel(list, order, str(season.Name), lineHeight)
	header.Name = "SeasonName"
	header.TextColor3 = if typeof(season.Color) == "Color3" then season.Color else Ui.colors.Accent

	order += 1
	local ends = sectionLabel(list, order, "", lineHeight)
	ends.Name = "EndsIn"
	ends.TextColor3 = P.SubText
	seasonEndsLabel = ends

	local stars = num(season.Stars)
	local perTier = num(season.StarsPerTier)
	local tiers = num(season.Tiers)
	local reachedTiers = if perTier > 0 then math.floor(stars / perTier) else 0
	local nextText = if reachedTiers >= tiers then "All tiers reached" else `Next tier at {Format.number((reachedTiers + 1) * perTier)}`
	order += 1
	sectionLabel(list, order, `Tide Stars: {Format.number(stars)}    {nextText}`, lineHeight).Name = "Stars"

	order += 1
	local variant = sectionLabel(list, order, `This season: {str(season.VariantName)} Glims can appear anywhere. Seasons come back.`, lineHeight)
	variant.Name = "Variant"
	variant.TextColor3 = P.SubText
	Ui.hintText(variant)

	order = trackRow(list, order, season, TRACK_FREE, "Free", rowCanvas.FreeRow)
	trackRow(list, order, season, TRACK_PREMIUM, "Premium", rowCanvas.PremiumRow)
	list.CanvasPosition = canvas
end

-- Countdowns ---------------------------------------------------------------------------------------

local function dayHours(left: number): (number, number)
	local d = left // P.GoalsSecondsPerDay
	local h = (left % P.GoalsSecondsPerDay) // P.GoalsSecondsPerHour
	return d, h
end

local function updateFooters()
	local quests = tbl(State.get("quests"))
	local now = WorldClock.now()
	local today = todayView
	if today then
		today.footer.Text = `New quests in {Format.time(num(quests.DayEndsAt) - now)}`
	end
	local week = weekView
	if week then
		local d, h = dayHours(math.max(0, math.floor(num(quests.WeekEndsAt) - now)))
		week.footer.Text = `Resets in {d}d {h}h`
	end
	local ends = seasonEndsLabel
	if ends then
		local season = tbl(State.get("season"))
		local d, h = dayHours(math.max(0, math.floor(num(season.EndsAt) - now)))
		ends.Text = `Season changes in {d}d {h}h. Seasons come back.`
	end
end

local function rebuildAll()
	buildToday()
	buildWeek()
	buildSeason()
	updateFooters()
end

-- Several keys often change in one patch: coalesce them into one rebuild.
local function queueRebuild()
	if rebuildQueued then
		return
	end
	rebuildQueued = true
	task.defer(function()
		rebuildQueued = false
		rebuildAll()
	end)
end

-- Ticks only while the panel is open; a new open (or close) invalidates the previous loop.
local function startTicker()
	tickToken += 1
	local token = tickToken
	task.spawn(function()
		while token == tickToken and GoalsPanel.panel.isOpen() do
			updateFooters()
			-- The weekday highlight moves at UTC midnight even without a state patch.
			if WorldClock.weekday() ~= builtWeekday then
				queueRebuild()
			end
			task.wait(P.GoalsTick)
		end
	end)
end

-- Claim sounds ---------------------------------------------------------------------------------------

-- Records the new flag; true when this claim went from claimable to claimed.
local function track(key: string, claimable: boolean, claimed: boolean): boolean
	local justClaimed = prevClaimable[key] == true and claimed
	prevClaimable[key] = claimable
	return justClaimed
end

-- One sound per patch even if several claims landed together.
local function trackQuests(value: any)
	local quests = tbl(value)
	local any = false
	for i, raw in tbl(quests.Daily) do
		if type(i) == "number" and type(raw) == "table" then
			any = track(`daily{i}`, questClaimable(raw), raw.Claimed == true) or any
		end
	end
	local trio = tbl(quests.Trio)
	any = track("trio", trio.Ready == true and trio.Claimed ~= true, trio.Claimed == true) or any
	local weekly = quests.Weekly
	if type(weekly) == "table" then
		any = track("weekly", questClaimable(weekly), weekly.Claimed == true) or any
	else
		prevClaimable.weekly = nil
	end
	if any then
		Sound.play(CLAIM_SOUND)
	end
end

local function trackStreak(value: any)
	local canClaim = tbl(value).CanClaim == true
	if track("streak", canClaim, not canClaim) then
		Sound.play(CLAIM_SOUND)
	end
end

-- A tier "becomes claimed" when it was claimable in the previous patch and is claimed now.
local function trackSeason(value: any)
	local season = tbl(value)
	local any = false
	for _, trackName in { TRACK_FREE, TRACK_PREMIUM } do
		local cells = tbl(season[if trackName == TRACK_FREE then "Free" else "Premium"])
		for t = 1, num(season.Tiers) do
			local cell = tbl(cells[t])
			any = track(`season_{trackName}{t}`, tierClaimable(season, trackName, t, cell), cell.Claimed == true) or any
		end
	end
	if any then
		Sound.play(CLAIM_SOUND)
	end
end

-- Lifecycle ----------------------------------------------------------------------------------------

function GoalsPanel.init()
	local panel = Panel.create({ Name = "Goals", Title = "Goals", Tabs = { TODAY_TAB, WEEK_TAB } })
	GoalsPanel.panel = panel
	Panel.sideButton("Goals", "Goals", P.SideOrder.Goals, panel)

	todayView = makeTabView(panel.Tabs[TODAY_TAB])
	weekView = makeTabView(panel.Tabs[WEEK_TAB])
	local season = makeTabView(panel.addTab(SEASON_TAB), P.SeasonNoteHeight)
	Ui.hintText(season.footer)
	seasonView = season

	panel.onOpen(function()
		updateFooters()
		startTicker()
	end)
	rebuildAll()
end

function GoalsPanel.start()
	if started then
		return
	end
	started = true
	-- Seed the claimable flags so the first sync never plays a sound.
	trackQuests(State.get("quests"))
	trackStreak(State.get("streak"))
	trackSeason(State.get("season"))

	State.onChanged("season", function(value: any)
		trackSeason(value)
		queueRebuild()
	end)
	State.onChanged("quests", function(value: any)
		trackQuests(value)
		queueRebuild()
	end)
	State.onChanged("streak", function(value: any)
		trackStreak(value)
		queueRebuild()
	end)
	State.onChanged("level", queueRebuild)
	rebuildAll()
end

return GoalsPanel
