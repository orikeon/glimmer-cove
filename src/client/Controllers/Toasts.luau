--!strict
-- Toast stack and queued banners under the pearl pill (GDD 9, 12.4, 12.5).
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local Lib = script.Parent.Parent:WaitForChild("Lib")
local Ui = require(Lib:WaitForChild("Ui"))
local Responsive = require(Lib:WaitForChild("Responsive"))
local Sound = require(Lib:WaitForChild("Sound"))

local Cfg = Config.Toasts
local DISPLAY_ORDER = Cfg.DisplayOrder
local TOAST_GAP_BELOW_BANNER = Cfg.GapBelowBanner
local TOAST_SIZE = Cfg.Size
local TOAST_SIZE_TOUCH = Cfg.SizeTouch
local TOAST_SPACING = Cfg.Spacing
local TOAST_SLIDE = Cfg.Slide
local TOAST_TWEEN = Cfg.TweenTime
local STRIPE_WIDTH = Cfg.StripeWidth
local TEXT_PAD = Cfg.TextPad
local BANNER_SIZE = Cfg.BannerSize
local BANNER_MAX_WIDTH_FRAC = Cfg.BannerMaxWidthFrac
local BANNER_DEFAULT_DURATION = Cfg.BannerDefaultDuration
local BANNER_MAX_DURATION = Cfg.BannerMaxDuration
local BANNER_FADE = Cfg.BannerFade
local BANNER_TITLE_FRAC = Cfg.BannerTitleFrac
local MAX_TEXT_LEN = Cfg.MaxTextLen

local KIND_COLORS: { [string]: Color3 } = {
	info = Ui.colors.Accent,
	good = Ui.colors.Good,
	bad = Ui.colors.Bad,
	event = Ui.colors.Accent,
}

type Toast = { holder: Frame, card: Frame, alive: boolean }
type BannerReq = { title: string, text: string, color: Color3, duration: number }

local Toasts = {}

local gui: ScreenGui? = nil
local stack: Frame? = nil
local active: { Toast } = {}
local order = 0
local queue: { BannerReq } = {}
local bannerRunning = false
local currentBanner: Frame? = nil
local started = false

local function toastSize(): Vector2
	return if Responsive.isTouch() then TOAST_SIZE_TOUCH else TOAST_SIZE
end

local function bannerWidth(): number
	local g = gui
	if g == nil then
		return BANNER_SIZE.X
	end
	local guiWidth = Responsive.guiSize(g).X
	if guiWidth <= 0 then
		return BANNER_SIZE.X
	end
	return math.min(BANNER_SIZE.X, guiWidth * BANNER_MAX_WIDTH_FRAC)
end

local function ensureGui(): (ScreenGui, Frame)
	local g = gui
	local s = stack
	if g and s then
		return g, s
	end
	local screen = Ui.screen("Toasts")
	screen.DisplayOrder = DISPLAY_ORDER
	local frame = Instance.new("Frame")
	frame.Name = "Stack"
	frame.BackgroundTransparency = 1
	frame.BorderSizePixel = 0
	frame.AnchorPoint = Vector2.new(0.5, 0)
	frame.AutomaticSize = Enum.AutomaticSize.Y
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, TOAST_SPACING)
	layout.Parent = frame
	frame.Parent = screen
	gui = screen
	stack = frame
	return screen, frame
end

local function layoutAll()
	local _, s = ensureGui()
	local size = toastSize()
	s.Position = UDim2.new(0.5, 0, 0, Responsive.bannerY() + TOAST_GAP_BELOW_BANNER)
	s.Size = UDim2.fromOffset(size.X, 0)
	for _, toast in active do
		toast.holder.Size = UDim2.fromOffset(size.X, size.Y)
	end
	local banner = currentBanner
	if banner then
		banner.Position = UDim2.new(0.5, 0, 0, Responsive.bannerY())
		banner.Size = UDim2.fromOffset(bannerWidth(), BANNER_SIZE.Y)
	end
end

-- `active` holds every toast whose instance still exists (including ones fading out),
-- so the cap counts everything on screen.
local function destroyToast(toast: Toast)
	toast.alive = false
	local index = table.find(active, toast)
	if index then
		table.remove(active, index)
	end
	if toast.holder.Parent ~= nil then
		toast.holder:Destroy()
	end
end

local function fadeOutToast(toast: Toast)
	if not toast.alive then
		return
	end
	toast.alive = false
	local holder = toast.holder
	if holder.Parent == nil then
		destroyToast(toast)
		return
	end
	local tween = Ui.tween(toast.card, TOAST_TWEEN, {
		Position = UDim2.fromOffset(0, -TOAST_SLIDE),
		BackgroundTransparency = 1,
	})
	tween.Completed:Once(function()
		destroyToast(toast)
	end)
	-- Safety net: destroy even if the tween is interrupted.
	task.delay(TOAST_TWEEN * 2, function()
		destroyToast(toast)
	end)
end

function Toasts.show(text: string, kind: string?)
	if type(text) ~= "string" or text == "" then
		return
	end
	local k = if type(kind) == "string" and KIND_COLORS[kind] then kind else "info"
	local _, s = ensureGui()

	-- Oldest first out (fading ones included, no fade), so at most MaxToasts are ever visible.
	while #active >= Config.Ui.MaxToasts do
		destroyToast(active[1])
	end

	local size = toastSize()
	order += 1

	local holder = Instance.new("Frame")
	holder.Name = "Toast"
	holder.BackgroundTransparency = 1
	holder.BorderSizePixel = 0
	holder.LayoutOrder = order
	holder.Size = UDim2.fromOffset(size.X, size.Y)

	local card = Ui.frame({
		Name = "Card",
		Size = UDim2.fromScale(1, 1),
		Position = UDim2.fromOffset(0, -TOAST_SLIDE),
		BackgroundTransparency = 1,
		ClipsDescendants = true,
		Parent = holder,
	})
	Ui.corner(card)

	local stripe = Ui.frame({
		Name = "Stripe",
		Size = UDim2.new(0, STRIPE_WIDTH, 1, 0),
		BackgroundColor3 = KIND_COLORS[k],
		BackgroundTransparency = 0,
		Parent = card,
	})
	Ui.corner(stripe)

	local label = Ui.label({
		Name = "Text",
		Position = UDim2.fromOffset(STRIPE_WIDTH + TEXT_PAD, 0),
		Size = UDim2.new(1, -(STRIPE_WIDTH + 2 * TEXT_PAD), 1, 0),
		Text = text,
		TextXAlignment = Enum.TextXAlignment.Center,
		Parent = card,
	})
	Ui.hintText(label)

	holder.Parent = s
	Responsive.track(holder)

	local toast: Toast = { holder = holder, card = card, alive = true }
	table.insert(active, toast)

	Ui.tween(card, TOAST_TWEEN, {
		Position = UDim2.fromOffset(0, 0),
		BackgroundTransparency = Ui.colors.PanelTransparency,
	})

	if k == "bad" then
		Sound.play("ui_error")
	end

	task.delay(Config.Ui.ToastDuration, function()
		fadeOutToast(toast)
	end)
end

local function showBanner(req: BannerReq)
	local g = ensureGui()
	local frame = Ui.frame({
		Name = "Banner",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, Responsive.bannerY()),
		Size = UDim2.fromOffset(bannerWidth(), BANNER_SIZE.Y),
		ZIndex = 2,
	})
	Ui.corner(frame)
	Ui.stroke(frame, req.color)

	local stripe = Ui.frame({
		Name = "Stripe",
		Size = UDim2.new(0, STRIPE_WIDTH, 1, 0),
		BackgroundColor3 = req.color,
		BackgroundTransparency = 0,
		ZIndex = 2,
		Parent = frame,
	})
	Ui.corner(stripe)

	local inner = UDim2.new(1, -(STRIPE_WIDTH + 2 * TEXT_PAD), BANNER_TITLE_FRAC, 0)
	Ui.label({
		Name = "Title",
		Position = UDim2.fromOffset(STRIPE_WIDTH + TEXT_PAD, 0),
		Size = inner,
		Text = req.title,
		TextColor3 = req.color,
		ZIndex = 2,
		Parent = frame,
	})
	local body = Ui.label({
		Name = "Body",
		Position = UDim2.new(0, STRIPE_WIDTH + TEXT_PAD, BANNER_TITLE_FRAC, 0),
		Size = UDim2.new(1, -(STRIPE_WIDTH + 2 * TEXT_PAD), 1 - BANNER_TITLE_FRAC, 0),
		Text = req.text,
		ZIndex = 2,
		Parent = frame,
	})
	Ui.hintText(body)

	frame.Parent = g
	Responsive.track(frame)
	currentBanner = frame
	Ui.pop(frame)

	task.wait(req.duration)

	local fade = Ui.tween(frame, BANNER_FADE, { BackgroundTransparency = 1 })
	for _, child in frame:GetDescendants() do
		if child:IsA("TextLabel") then
			Ui.tween(child, BANNER_FADE, { TextTransparency = 1 })
		elseif child:IsA("Frame") then
			Ui.tween(child, BANNER_FADE, { BackgroundTransparency = 1 })
		elseif child:IsA("UIStroke") then
			Ui.tween(child, BANNER_FADE, { Transparency = 1 })
		end
	end
	fade.Completed:Wait()
	if currentBanner == frame then
		currentBanner = nil
	end
	frame:Destroy()
end

local function runQueue()
	if bannerRunning then
		return
	end
	bannerRunning = true
	task.spawn(function()
		while #queue > 0 do
			local req = table.remove(queue, 1) :: BannerReq
			local ok, err = pcall(showBanner, req)
			if not ok then
				warn(`[Toasts] banner failed: {err}`)
				local b = currentBanner
				if b then
					b:Destroy()
					currentBanner = nil
				end
			end
		end
		bannerRunning = false
	end)
end

function Toasts.banner(title: string, text: string, color: Color3?, duration: number?)
	if type(title) ~= "string" or type(text) ~= "string" then
		return
	end
	local d = BANNER_DEFAULT_DURATION
	if type(duration) == "number" and duration == duration and duration > 0 then
		d = math.min(duration, BANNER_MAX_DURATION)
	end
	local c = if typeof(color) == "Color3" then color else Ui.colors.Accent
	table.insert(queue, { title = title, text = text, color = c, duration = d })
	runQueue()
end

local function clip(s: string): string
	return if #s > MAX_TEXT_LEN then string.sub(s, 1, MAX_TEXT_LEN) else s
end

function Toasts.start()
	if started then
		return
	end
	started = true
	ensureGui()
	layoutAll()
	Responsive.onChanged(layoutAll)

	Remotes.event("Toast").OnClientEvent:Connect(function(payload: any)
		if type(payload) ~= "table" or type(payload.Text) ~= "string" then
			return
		end
		local kind = if type(payload.Kind) == "string" then payload.Kind else nil
		Toasts.show(clip(payload.Text), kind)
	end)

	Remotes.event("Banner").OnClientEvent:Connect(function(payload: any)
		if type(payload) ~= "table" or type(payload.Title) ~= "string" or type(payload.Text) ~= "string" then
			return
		end
		local color = if typeof(payload.Color) == "Color3" then payload.Color else nil
		local duration = if type(payload.Duration) == "number" then payload.Duration else nil
		Toasts.banner(clip(payload.Title), clip(payload.Text), color, duration)
	end)
end

return Toasts
