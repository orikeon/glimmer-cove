--!strict
-- Builds Glim models from primitives (GDD 10), upgraded to the glim_<archetype> mesh when its id exists.
-- Model space: origin at the body centre area, front is -Z. Callers pivot the returned Model.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local GlimInfo = require(Shared:WaitForChild("GlimInfo"))
local MeshFactory = require(Shared:WaitForChild("MeshFactory"))

local G = Config.Glim
local BLACK = Color3.new(0, 0, 0)
local WHITE = Color3.new(1, 1, 1)

type Look = { [string]: any }
type Kind = "Body" | "Accent" | "Eye"

local GlimBuilder = {}

function GlimBuilder.colors(speciesId: string, variantId: string): (Color3, Color3, Look)
	local sp = GlimInfo.species(speciesId)
	local body = if sp then sp.Color else G.Fallback
	local accent = if sp then sp.Accent else G.Fallback
	local v = GlimInfo.variant(variantId)
	local look: Look = if v and type(v.Look) == "table" then (v.Look :: any) else {}
	if typeof(look.Body) == "Color3" then
		body = look.Body
	end
	if type(look.BodyDarken) == "number" then
		local k = look.BodyDarken
		body = Color3.new(body.R * k, body.G * k, body.B * k)
	end
	if typeof(look.Accent) == "Color3" then
		accent = look.Accent
	end
	return body, accent, look
end

-- Shared builder state for one model.
type Ctx = {
	model: Model,
	scale: number,
	body: Color3,
	accent: Color3,
	look: Look,
}

local function style(p: BasePart, ctx: Ctx, kind: Kind, color: Color3)
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = false
	p.CastShadow = false
	p.Massless = true
	p.Material = Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Color = color
	if kind == "Accent" and ctx.look.AccentNeon == true then
		p.Material = Enum.Material.Neon
	elseif kind == "Body" then
		local r = ctx.look.Reflectance
		p.Reflectance = if type(r) == "number" then r else 0
	end
end

-- size / pos are scale-1 values in model space.
local function ball(ctx: Ctx, name: string, kind: Kind, size: Vector3, pos: Vector3, color: Color3): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Shape = Enum.PartType.Ball
	p.Size = size * ctx.scale
	p.CFrame = CFrame.new(pos * ctx.scale)
	style(p, ctx, kind, color)
	p.Parent = ctx.model
	return p
end

local function wedge(ctx: Ctx, name: string, kind: Kind, size: Vector3, pos: Vector3, color: Color3): WedgePart
	local p = Instance.new("WedgePart")
	p.Name = name
	p.Size = size * ctx.scale
	p.CFrame = CFrame.new(pos * ctx.scale)
	style(p, ctx, kind, color)
	p.Parent = ctx.model
	return p
end

local function uniform(d: number): Vector3
	return Vector3.new(d, d, d)
end

-- Two eyes on the front (-Z) surface of an ellipsoid body (centre / size in scale-1 units).
local function addEyes(ctx: Ctx, center: Vector3, size: Vector3)
	local half = size / 2
	local e = G.EyeSize
	for _, side in { -1, 1 } do
		local x = side * G.EyeX
		local y = G.EyeY
		local t = 1 - (x / half.X) ^ 2 - (y / half.Y) ^ 2
		local zSurface = -half.Z * math.sqrt(math.max(t, 0))
		local eyePos = center + Vector3.new(x, y, zSurface - (0.5 - G.EyeInset) * e)
		ball(ctx, "Eye", "Eye", uniform(e), eyePos, BLACK)
		local o = G.ShineOffset
		local shinePos = eyePos + Vector3.new(o.X * e, o.Y * e, -o.Z * e)
		ball(ctx, "Shine", "Eye", uniform(G.EyeShine), shinePos, WHITE)
	end
end

local function kindColor(ctx: Ctx, kind: string): (Kind, Color3)
	if kind == "Body" then
		return "Body", ctx.body
	end
	return "Accent", ctx.accent
end

type Shape = typeof(G.Shapes.Blob)

-- Primitive archetype from its Config.Glim.Shapes row: body, extra parts, optional ring, eyes.
local function buildPrimitive(ctx: Ctx, shape: Shape): BasePart
	local b = shape.Body
	local body = ball(ctx, "Body", "Body", b.Size, b.Pos, ctx.body)
	for _, part in shape.Parts do
		local kind, color = kindColor(ctx, part.Kind)
		if part.Shape == "Wedge" then
			wedge(ctx, part.Name, kind, part.Size, part.Pos, color)
		else
			ball(ctx, part.Name, kind, part.Size, part.Pos, color)
		end
	end
	local ring = shape.Ring
	if ring then
		local kind, color = kindColor(ctx, ring.Kind)
		for _, deg in ring.Angles do
			local a = math.rad(deg)
			local pos = b.Pos + Vector3.new(math.cos(a), math.sin(a), 0) * ring.Radius
			ball(ctx, ring.Name, kind, ring.Size, pos, color)
		end
	end
	addEyes(ctx, b.Pos, b.Size)
	return body
end

-- Mesh body (glim_<archetype>) + eyes + one accent Ball on top; nil when the mesh is unavailable.
local function buildMesh(ctx: Ctx, archetype: string): BasePart?
	local target = G.MeshSizes[archetype]
	local name = "glim_" .. string.lower(archetype)
	if target == nil or not MeshFactory.has(name) then
		return nil
	end
	local mp = MeshFactory.buildPart(name, target * ctx.scale, { Anchored = true, CanCollide = false, UseTexture = false })
	if mp == nil then
		return nil
	end
	mp.Name = "Body"
	mp.CFrame = CFrame.identity
	style(mp, ctx, "Body", ctx.body)
	mp.Parent = ctx.model
	local size = mp.Size / ctx.scale
	ball(ctx, "Tuft", "Accent", uniform(G.MeshAccent), Vector3.new(0, size.Y / 2, 0), ctx.accent)
	addEyes(ctx, Vector3.zero, size)
	return mp
end

function GlimBuilder.build(speciesId: string, variantId: string, scale: number): Model
	local s = if type(scale) == "number" and scale > 0 and scale == scale then scale else 1
	local model = Instance.new("Model")
	model.Name = "Glim"
	local sp = GlimInfo.species(speciesId)
	local bodyColor, accentColor, look = GlimBuilder.colors(speciesId, variantId)
	local ctx: Ctx = { model = model, scale = s, body = bodyColor, accent = accentColor, look = look }

	local shape = if sp then G.Shapes[sp.Archetype] else nil
	if sp == nil or shape == nil then
		-- Unknown species or archetype: plain grey Ball, never error.
		ctx.body = G.Fallback
		ctx.look = {}
		model.PrimaryPart = ball(ctx, "Body", "Body", uniform(G.FallbackSize), Vector3.zero, G.Fallback)
		return model
	end

	model.Name = sp.Id
	local body = buildMesh(ctx, sp.Archetype)
	if body == nil then
		body = buildPrimitive(ctx, shape)
	end
	model.PrimaryPart = body
	return model
end

return GlimBuilder
