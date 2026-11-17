--!strict
-- Catch, delivery and level-up feedback (GDD 9 Feedback, 12.5): reveal card above the HUD bars,
-- floating XP text, banner and sounds. Everything is presentation only; values come from the server.
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Format = require(Shared:WaitForChild("Format"))
local GlimInfo = require(Shared:WaitForChild("GlimInfo"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local Lib = script.Parent.Parent:WaitForChild("Lib")
local Fx = require(Lib:WaitForChild("Fx"))
local GlimIcon = require(Lib:WaitForChild("GlimIcon"))
local Responsive = require(Lib:WaitForChild("Responsive"))
local Sound = require(Lib:WaitForChild("Sound"))
local Ui = require(Lib:WaitForChild("Ui"))

local Toasts = require(script.Parent:WaitForChild("Toasts"))

local V = Config.Visuals
local H = Config.Hud

-- Layout and timing live in Config.Visuals.Card.
local C = V.Card
local DISPLAY_ORDER: number = C.DisplayOrder
local CARD_SIZE: Vector2 = C.Size
local CARD_GAP: number = C.Gap
local PAD: number = C.Pad
local LINE1_FRAC: number = C.LineFrac
local MAX_BOND = #Config.Glims.Bond.Thresholds
local RARE_ORDER = Config.Glims.Rarity.Rare.Order
local FLOAT_ABOVE: number = C.FloatAbove
local LEVEL_BANNER_TIME: number = C.LevelBannerTime
local ICON_VIEW: GlimIcon.View = {
	Scale = C.IconGlimScale,
	Yaw = C.IconYaw,
	Pitch = C.IconPitch,
	Distance = C.IconDistance,
}
local NORMAL = "normal"

local J = Config.Juice
local PLOT_TAG = "CovePlot"

type PearlSlot = { frame: Frame, tween: Tween?, gen: number }

local CatchFx = {}

local pearls: { PearlSlot } = {}
local glowStroke: UIStroke? = nil
local glowTween: Tween? = nil

local gui: ScreenGui? = nil
local card: Frame
local stroke: UIStroke
local icon: Frame
local line1: TextLabel
local line2: TextLabel
local line3: TextLabel
local iconViewport: ViewportFrame? = nil
local cardGen = 0
local started = false

local function num(v: any): number
	return if type(v) == "number" and v == v and v > -math.huge and v < math.huge then v else 0
end

local function str(v: any): string
	return if type(v) == "string" then v else ""
end

local function layout()
	if gui == nil then
		return
	end
	card.Position = UDim2.new(0.5, 0, 1, -(Responsive.barBottom() + H.BarSize.Y + CARD_GAP))
	card.Size = UDim2.fromOffset(CARD_SIZE.X, CARD_SIZE.Y)
end

local function build(screen: ScreenGui)
	card = Ui.frame({ Name = "Card", AnchorPoint = Vector2.new(0.5, 1), Visible = false, Parent = screen })
	Ui.corner(card)
	stroke = Ui.stroke(card, Ui.colors.Accent)

	local side = CARD_SIZE.Y - 2 * PAD
	icon = Ui.frame({
		Name = "Icon",
		Position = UDim2.fromOffset(PAD, PAD),
		Size = UDim2.fromOffset(side, side),
		BackgroundTransparency = 0,
		Parent = card,
	})
	Ui.corner(icon)

	local x = PAD + side + PAD
	local width = CARD_SIZE.X - x - PAD
	local inner = CARD_SIZE.Y - 2 * PAD
	local h1 = inner * LINE1_FRAC
	local hRest = (inner - h1) / 2
	local function line(name: string, y: number, h: number): TextLabel
		return Ui.label({
			Name = name,
			Position = UDim2.fromOffset(x, y),
			Size = UDim2.fromOffset(width, h),
			Text = "",
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = card,
		})
	end
	line1 = line("Name", PAD, h1)
	line2 = line("Detail", PAD + h1, hRest)
	line3 = line("Reward", PAD + h1 + hRest, hRest)
	Responsive.track(card)

	-- Pearl icons: created once here, reused round-trip on every delivery.
	for i = 1, J.PearlIcons do
		local pearl = Ui.frame({
			Name = "Pearl" .. i,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.fromOffset(J.PearlSize, J.PearlSize),
			BackgroundColor3 = J.PearlColor,
			BackgroundTransparency = 0,
			Visible = false,
			Parent = screen,
		})
		Ui.corner(pearl, J.PearlSize // 2)
		table.insert(pearls, { frame = pearl, tween = nil, gen = 0 })
	end
end

-- Full-screen edge glow in its own fullscreen ScreenGui (no UIScale, no insets). Created once.
local function buildGlow()
	local screen = Ui.screen("EdgeGlow", true)
	screen.DisplayOrder = J.EdgeGlowDisplayOrder
	local thickness = J.EdgeGlowThickness
	-- NOTE: a Border-mode UIStroke is drawn outside the frame, so a frame covering exactly the screen would put
	-- the whole stroke off-screen. The frame is inset by the stroke thickness so the stroke lands on the edges.
	local frame = Ui.frame({
		Name = "Glow",
		Position = UDim2.fromOffset(thickness, thickness),
		Size = UDim2.new(1, -2 * thickness, 1, -2 * thickness),
		BackgroundTransparency = 1,
		Active = false,
		Parent = screen,
	})
	local s = Ui.stroke(frame, Ui.colors.Accent, thickness)
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Transparency = 1
	glowStroke = s
end

local function clearIcon()
	local viewport = iconViewport
	iconViewport = nil
	if viewport then
		viewport:Destroy()
	end
end

-- NOTE: the "catch toast" is this reveal card (raised here on CatchResult), not Toasts.show: no generic
-- toast is sent for a catch, so the Glim picture goes into the card's existing icon slot.
-- `glim` = species/variant ids to draw in the icon slot (catches); nil keeps the plain colour square (deliveries).
local function showCard(color: Color3, title: string, detail: string, reward: string, duration: number,
	glim: { species: string, variant: string }?)
	cardGen += 1
	local gen = cardGen
	clearIcon()
	if glim then
		icon.BackgroundColor3 = C.IconBg
		-- GlimIcon builds the model in its own thread, so the card appears without waiting for it.
		iconViewport = GlimIcon.create(glim.species, glim.variant, icon, ICON_VIEW)
	else
		icon.BackgroundColor3 = color
	end
	stroke.Color = color
	line1.Text = title
	line1.TextColor3 = color
	line2.Text = detail
	line3.Text = reward
	card.Visible = true
	Ui.pop(card)
	task.delay(duration, function()
		if cardGen == gen then
			card.Visible = false
			clearIcon()
		end
	end)
end

local function characterTop(): Vector3?
	local character = Players.LocalPlayer.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	if root and root:IsA("BasePart") then
		return root.Position + Vector3.new(0, FLOAT_ABOVE, 0)
	end
	return nil
end

local function edgeGlow(color: Color3)
	local s = glowStroke
	if s == nil then
		return
	end
	if glowTween then
		glowTween:Cancel()
	end
	s.Color = color
	s.Transparency = J.EdgeGlowTransparency
	glowTween = Ui.tween(s, J.EdgeGlowTime, { Transparency = 1 })
end

local function flyPearls()
	if gui == nil then
		return
	end
	local from = UDim2.new(0.5, 0, 1, -(Responsive.barBottom() + H.BarSize.Y / 2))
	local to = UDim2.new(0.5, 0, 0, Responsive.pillTop() + Responsive.pillSize().Y / 2)
	for i, slot in pearls do
		if slot.tween then
			slot.tween:Cancel()
			slot.tween = nil
		end
		slot.gen += 1
		local gen = slot.gen
		slot.frame.Visible = false
		task.delay((i - 1) * J.PearlStagger, function()
			if slot.gen ~= gen then
				return
			end
			slot.frame.Position = from
			slot.frame.Visible = true
			local tween = Ui.tween(slot.frame, J.PearlFlyTime, { Position = to }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
			slot.tween = tween
			tween.Completed:Once(function()
				if slot.gen == gen then
					slot.tween = nil
					slot.frame.Visible = false
				end
			end)
		end)
	end
end

-- Top of the local player's home pool, if that plot is streamed in.
local function homePoolTop(): Vector3?
	local plot = Players.LocalPlayer:GetAttribute("PlotIndex")
	if type(plot) ~= "number" then
		return nil
	end
	for _, inst in CollectionService:GetTagged(PLOT_TAG) do
		if inst:IsA("Model") and inst:GetAttribute("PlotIndex") == plot then
			local pool = inst:FindFirstChild("Pool")
			if pool and pool:IsA("BasePart") then
				return pool.Position + Vector3.new(0, pool.Size.Y / 2 + J.PoolBurstLift, 0)
			end
			return nil
		end
	end
	return nil
end

local function onCatch(payload: any)
	if type(payload) ~= "table" then
		return
	end
	local speciesId = str(payload.Species)
	local variantId = str(payload.Variant)
	if speciesId == "" then
		return
	end
	local isNew = payload.IsNew == true
	local xp = math.floor(num(payload.Xp))
	local bond = math.clamp(math.floor(num(payload.Bond)), 0, MAX_BOND)

	local sp = GlimInfo.species(speciesId)
	local rarityName = if sp then sp.Rarity else ""
	local rarity = GlimInfo.rarityRow(speciesId)
	local color = if rarity then rarity.Color else Ui.colors.Text
	local rare = rarity ~= nil and rarity.Order >= RARE_ORDER

	local detail = if isNew then `{rarityName} NEW!` else `{rarityName} Bond {bond}/{MAX_BOND}`
	local variant = if variantId ~= "" then variantId else NORMAL
	local name = GlimInfo.displayName(GlimInfo.key(speciesId, variant))
	showCard(
		color,
		name,
		detail,
		`+{Format.number(xp)} XP`,
		if rare then V.CardTimeRare else V.CardTime,
		{ species = speciesId, variant = variant }
	)

	Sound.play("catch_pop")
	if isNew or rare then
		Sound.play("rare_reveal")
		edgeGlow(color)
	end
	local top = characterTop()
	if top then
		Fx.floatText(top, `+{Format.number(xp)} XP`, H.XpColor)
	end
end

local function onDeliver(payload: any)
	if type(payload) ~= "table" then
		return
	end
	local count = if type(payload.Items) == "table" then #payload.Items else 0
	local pearlCount = math.floor(num(payload.Pearls))
	local full = payload.Full == true
	local noun = if count == 1 then "Glim" else "Glims"
	showCard(
		Ui.colors.Accent,
		`Delivered {count} {noun}`,
		`+{Format.number(pearlCount)} pearls`,
		if full then "Full bucket bonus!" else "",
		V.CardTime
	)
	Sound.play("deliver_chime")
	flyPearls()
	local poolTop = homePoolTop()
	if poolTop then
		Fx.burst(poolTop, J.PoolBurstColor, J.PoolBurstCount)
	end
end

local function onLevelUp(payload: any)
	if type(payload) ~= "table" then
		return
	end
	local level = math.floor(num(payload.Level))
	local unlocks: { string } = {}
	if type(payload.Unlocks) == "table" then
		for _, u in payload.Unlocks do
			if type(u) == "string" then
				table.insert(unlocks, u)
			end
		end
	end
	Toasts.banner("Level " .. level .. "!", table.concat(unlocks, " | "), Ui.colors.Accent, LEVEL_BANNER_TIME)
	Sound.play("level_up")
	for i = 1, J.LevelBursts do
		task.delay((i - 1) * J.LevelBurstGap, function()
			local top = characterTop()
			if top then
				Fx.burst(top, Ui.colors.Accent, J.LevelBurstCount)
			end
		end)
	end
end

function CatchFx.init()
	if gui ~= nil then
		return
	end
	local screen = Ui.screen("CatchFx")
	screen.DisplayOrder = DISPLAY_ORDER
	gui = screen
	build(screen)
	buildGlow()
	layout()
	Responsive.onChanged(layout)
end

function CatchFx.start()
	if started or gui == nil then
		return
	end
	started = true
	Remotes.event("CatchResult").OnClientEvent:Connect(onCatch)
	Remotes.event("DeliverResult").OnClientEvent:Connect(onDeliver)
	Remotes.event("LevelUp").OnClientEvent:Connect(onLevelUp)
end

return CatchFx
