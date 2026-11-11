--!strict
-- Catch, delivery and level-up feedback (GDD 9 Feedback, 12.5): reveal card above the HUD bars,
-- floating XP text, banner and sounds. Everything is presentation only; values come from the server.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Format = require(Shared:WaitForChild("Format"))
local GlimInfo = require(Shared:WaitForChild("GlimInfo"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local Lib = script.Parent.Parent:WaitForChild("Lib")
local Fx = require(Lib:WaitForChild("Fx"))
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

local CatchFx = {}

local gui: ScreenGui? = nil
local card: Frame
local stroke: UIStroke
local icon: Frame
local line1: TextLabel
local line2: TextLabel
local line3: TextLabel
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
end

local function showCard(color: Color3, title: string, detail: string, reward: string, duration: number)
	cardGen += 1
	local gen = cardGen
	icon.BackgroundColor3 = color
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
	local name = GlimInfo.displayName(GlimInfo.key(speciesId, if variantId ~= "" then variantId else "normal"))
	showCard(color, name, detail, `+{Format.number(xp)} XP`, if rare then V.CardTimeRare else V.CardTime)

	Sound.play("catch_pop")
	if isNew or rare then
		Sound.play("rare_reveal")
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
	local pearls = math.floor(num(payload.Pearls))
	local full = payload.Full == true
	local noun = if count == 1 then "Glim" else "Glims"
	showCard(
		Ui.colors.Accent,
		`Delivered {count} {noun}`,
		`+{Format.number(pearls)} pearls`,
		if full then "Full bucket bonus!" else "",
		V.CardTime
	)
	Sound.play("deliver_chime")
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
end

function CatchFx.init()
	if gui ~= nil then
		return
	end
	local screen = Ui.screen("CatchFx")
	screen.DisplayOrder = DISPLAY_ORDER
	gui = screen
	build(screen)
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
