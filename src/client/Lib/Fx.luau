--!strict
-- Pooled client effects (GDD 12.4): particle bursts, expanding rings, floating text.
-- Every instance lives in Workspace.Fx (client-only), is created once per pool and reused round-robin.
-- Pools are fixed-size (Config.Fx EmitterPool / RingPool / TextPool): slots are never checked out, so nothing has to
-- be returned and nothing grows; a reused slot cancels its previous tween(s) first.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local F = Config.Fx
local HIDDEN = CFrame.new(0, F.HiddenY, 0)
local VERTICAL = CFrame.Angles(0, 0, math.rad(F.RingRoll)) -- Cylinder axis is X; rotate it to Y

type EmitterSlot = { part: Part, emitter: ParticleEmitter }
type RingSlot = { part: Part, tween: Tween?, gen: number }
type TextSlot = { part: Part, gui: BillboardGui, label: TextLabel, stroke: UIStroke, tweens: { Tween }, gen: number }

local Fx = {}

local folder: Folder? = nil
local emitters: { EmitterSlot } = {}
local rings: { RingSlot } = {}
local texts: { TextSlot } = {}
local nextEmitter, nextRing, nextText = 0, 0, 0

local function getFolder(): Folder
	if folder and folder.Parent then
		return folder
	end
	local old = folder
	local f = Instance.new("Folder")
	f.Name = "Fx"
	f.Parent = Workspace
	folder = f
	-- The old folder was detached/destroyed: move every pooled part into the new one so effects stay visible.
	-- Pools whose parts were destroyed (Parent locked) are dropped and rebuilt lazily by their ensure* function.
	local function adopt(pool: { any }): boolean
		for _, slot in pool do
			local ok = pcall(function()
				slot.part.Parent = f
			end)
			if not ok then
				for _, other in pool do
					other.part:Destroy()
				end
				return false
			end
		end
		return true
	end
	if not adopt(emitters) then
		table.clear(emitters)
		nextEmitter = 0
	end
	if not adopt(rings) then
		table.clear(rings)
		nextRing = 0
	end
	if not adopt(texts) then
		table.clear(texts)
		nextText = 0
	end
	if old then
		old:Destroy()
	end
	return f
end

local function anchorPart(name: string): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = false
	p.CastShadow = false
	p.Transparency = 1
	p.Size = Vector3.one
	p.CFrame = HIDDEN
	return p
end

local function validPos(v: any): boolean
	return typeof(v) == "Vector3" and v == v
end

local function ensureEmitters()
	local parent = getFolder() -- also re-homes the pool if the folder was detached
	if #emitters > 0 then
		return
	end
	for i = 1, F.EmitterPool do
		local p = anchorPart("Burst" .. i)
		local e = Instance.new("ParticleEmitter")
		e.Rate = 0
		e.Enabled = true
		e.Lifetime = NumberRange.new(F.BurstLifeMin, F.BurstLifeMax)
		e.Speed = NumberRange.new(F.BurstSpeedMin, F.BurstSpeedMax)
		e.SpreadAngle = F.BurstSpread
		e.Size = NumberSequence.new(F.BurstSize, 0)
		e.LightEmission = F.BurstLight
		e.Parent = p
		p.Parent = parent
		table.insert(emitters, { part = p, emitter = e })
	end
end

local function ensureRings()
	local parent = getFolder() -- also re-homes the pool if the folder was detached
	if #rings > 0 then
		return
	end
	for i = 1, F.RingPool do
		local p = anchorPart("Ring" .. i)
		p.Shape = Enum.PartType.Cylinder
		p.Material = Enum.Material.Neon
		p.Size = Vector3.new(F.RingHeight, F.RingStartDiameter, F.RingStartDiameter)
		p.Parent = parent
		table.insert(rings, { part = p, tween = nil, gen = 0 })
	end
end

local function ensureTexts()
	local parent = getFolder() -- also re-homes the pool if the folder was detached
	if #texts > 0 then
		return
	end
	for i = 1, F.TextPool do
		local p = anchorPart("Text" .. i)
		local gui = Instance.new("BillboardGui")
		gui.Name = "FloatText"
		gui.Size = UDim2.fromOffset(F.TextSize.X, F.TextSize.Y)
		gui.AlwaysOnTop = true
		gui.LightInfluence = 0
		gui.ResetOnSpawn = false
		gui.Enabled = false
		gui.Adornee = p
		local label = Instance.new("TextLabel")
		label.Name = "Label"
		label.BackgroundTransparency = 1
		label.Size = UDim2.fromScale(1, 1)
		label.Font = Config.Ui.Font
		label.TextScaled = true
		label.Text = ""
		local stroke = Instance.new("UIStroke")
		stroke.Thickness = F.TextStroke
		stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
		stroke.Parent = label
		label.Parent = gui
		gui.Parent = p
		p.Parent = parent
		table.insert(texts, { part = p, gui = gui, label = label, stroke = stroke, tweens = {}, gen = 0 })
	end
end

function Fx.burst(position: Vector3, color: Color3, count: number)
	if not validPos(position) or typeof(color) ~= "Color3" or type(count) ~= "number" or count ~= count then
		return
	end
	local n = math.clamp(math.floor(count), 0, F.BurstMax)
	if n < 1 then
		return
	end
	ensureEmitters()
	nextEmitter = nextEmitter % #emitters + 1
	local slot = emitters[nextEmitter]
	slot.part.CFrame = CFrame.new(position)
	slot.emitter.Color = ColorSequence.new(color)
	slot.emitter:Emit(n)
end

function Fx.ring(position: Vector3, radius: number, color: Color3, seconds: number)
	if not validPos(position) or typeof(color) ~= "Color3" then
		return
	end
	if type(radius) ~= "number" or radius ~= radius or radius <= 0 then
		return
	end
	if type(seconds) ~= "number" or seconds ~= seconds or seconds <= 0 then
		return
	end
	ensureRings()
	nextRing = nextRing % #rings + 1
	local slot = rings[nextRing]
	if slot.tween then
		slot.tween:Cancel()
	end
	slot.gen += 1
	local gen = slot.gen
	local p = slot.part
	p.Color = color
	p.Size = Vector3.new(F.RingHeight, F.RingStartDiameter, F.RingStartDiameter)
	p.CFrame = CFrame.new(position) * VERTICAL
	p.Transparency = F.RingStartTransparency
	local d = 2 * radius
	local tween = TweenService:Create(p, TweenInfo.new(seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = Vector3.new(F.RingHeight, d, d),
		Transparency = 1,
	})
	slot.tween = tween
	tween.Completed:Once(function()
		if slot.gen == gen then
			slot.tween = nil
			p.CFrame = HIDDEN
		end
	end)
	tween:Play()
end

function Fx.floatText(position: Vector3, text: string, color: Color3)
	if not validPos(position) or type(text) ~= "string" or typeof(color) ~= "Color3" then
		return
	end
	ensureTexts()
	nextText = nextText % #texts + 1
	local slot = texts[nextText]
	-- Cancelling fires each old tween's Completed, so its Once handler is consumed (and ignored via gen).
	for _, t in slot.tweens do
		t:Cancel()
	end
	slot.gen += 1
	local gen = slot.gen
	slot.part.CFrame = CFrame.new(position)
	slot.gui.StudsOffset = Vector3.zero
	slot.label.Text = text
	slot.label.TextColor3 = color
	slot.label.TextTransparency = 0
	slot.stroke.Transparency = 0
	slot.gui.Enabled = true

	local info = TweenInfo.new(F.TextTime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	local rise = TweenService:Create(slot.gui, info, { StudsOffset = Vector3.new(0, F.TextRise, 0) })
	local fade = TweenService:Create(slot.label, info, { TextTransparency = 1 })
	local strokeFade = TweenService:Create(slot.stroke, info, { Transparency = 1 })
	slot.tweens = { rise, fade, strokeFade }
	rise.Completed:Once(function()
		if slot.gen == gen then
			slot.gui.Enabled = false
			slot.part.CFrame = HIDDEN
		end
	end)
	rise:Play()
	fade:Play()
	strokeFade:Play()
end

return Fx
