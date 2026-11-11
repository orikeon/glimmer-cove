--!strict
-- Server-only cove decor builder (GDD 5.7). Every archetype is a handful of primitive Parts (at most 8)
-- recoloured from the row: Color is the main colour, Color2 the accent. No meshes, no asset ids.
-- The model stands on `cframe` (ground point) and faces its look direction (-Z). All parts are anchored
-- and tuned by Perf.decor (through Geometry); only the parts marked collide below are solid.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Geometry = require(script.Parent:WaitForChild("Geometry"))

type Style = Geometry.Style
type Builder = (model: Model, base: CFrame, main: Color3, accent: Color3) -> ()

local S = Config.DecorShapes
local UPRIGHT = CFrame.Angles(0, 0, math.pi / 2) -- Roblox cylinders run along X; this stands them up
local SOLID = true
local GHOST = false

local function plain(color: Color3): Style
	return Geometry.style(S.Material, color)
end

local function glow(color: Color3): Style
	return Geometry.style(S.GlowMaterial, color)
end

-- Vertical cylinder whose centre sits at local (x, y, z) of `base`.
local function cylinder(model: Model, base: CFrame, x: number, y: number, z: number, height: number, diameter: number, style: Style, collide: boolean): Part
	local part = Geometry.cylinder(Vector3.zero, height, diameter, style, model, collide)
	part.CFrame = base * CFrame.new(x, y, z) * UPRIGHT
	return part
end

local function block(model: Model, base: CFrame, offset: CFrame, size: Vector3, style: Style, collide: boolean): Part
	return Geometry.block(size, base * offset, style, model, collide)
end

local function ball(model: Model, base: CFrame, offset: CFrame, size: Vector3, style: Style, collide: boolean): Part
	local cf = base * offset
	return Geometry.ball(cf.Position, size, style, model, collide, cf.Rotation)
end

local function uniform(d: number): Vector3
	return Vector3.new(d, d, d)
end

local BUILDERS: { [string]: Builder } = {}
local ORDER = { "Lantern", "Flag", "Palm", "Bench", "Buoy", "Sandcastle", "Arch", "Fountain" }

-- 2 parts: post + glowing bulb with a light.
BUILDERS.Lantern = function(model, base, main, accent)
	local c = S.Lantern
	cylinder(model, base, 0, c.PostHeight / 2, 0, c.PostHeight, c.PostDiameter, plain(main), GHOST)
	local bulb = ball(model, base, CFrame.new(0, c.PostHeight + c.Bulb / 2, 0), uniform(c.Bulb), glow(accent), GHOST)
	local light = Instance.new("PointLight")
	light.Range = c.LightRange
	light.Brightness = c.LightBrightness
	light.Color = accent
	light.Parent = bulb
end

-- 3 parts: pole, cloth hanging off the top to the side, tip ball.
BUILDERS.Flag = function(model, base, main, accent)
	local c = S.Flag
	-- NOTE: the spec lists a fixed wood pole (#B9814F), but decor is coloured only from the row, so the pole
	-- takes the row's main Color.
	cylinder(model, base, 0, c.PoleHeight / 2, 0, c.PoleHeight, c.PoleDiameter, plain(main), GHOST)
	local clothX = c.PoleDiameter / 2 + c.Cloth.X / 2
	local clothY = c.PoleHeight - c.Cloth.Y / 2
	block(model, base, CFrame.new(clothX, clothY, 0), c.Cloth, plain(accent), GHOST)
	ball(model, base, CFrame.new(0, c.PoleHeight + c.Tip / 2, 0), uniform(c.Tip), plain(main), GHOST)
end

-- 5 parts: trunk + leaves fanned around the top, tilted down.
BUILDERS.Palm = function(model, base, main, accent)
	local c = S.Palm
	cylinder(model, base, 0, c.TrunkHeight / 2, 0, c.TrunkHeight, c.TrunkDiameter, plain(main), GHOST)
	-- NOTE: a 4.5-stud leaf centred further out than LeafOffset would push the crown past the 6 x 6 footprint,
	-- so the leaves overlap at the trunk top and reach about 3 studs out.
	local top = CFrame.new(0, c.TrunkHeight, 0)
	local tilt = CFrame.Angles(0, 0, -math.rad(c.LeafTilt))
	for i = 0, c.LeafCount - 1 do
		local yaw = CFrame.Angles(0, math.rad(c.LeafStep * i), 0)
		local offset = top * yaw * CFrame.new(c.LeafOffset, 0, 0) * tilt
		ball(model, base, offset, c.Leaf, plain(accent), GHOST)
	end
end

-- 4 parts: solid seat on two legs, backrest behind (+Z) so a sitter faces forward.
BUILDERS.Bench = function(model, base, main, accent)
	local c = S.Bench
	block(model, base, CFrame.new(0, c.SeatHeight + c.Seat.Y / 2, 0), c.Seat, plain(main), SOLID)
	local legX = c.Seat.X / 2 - c.Leg.X
	for _, side in { -1, 1 } do
		block(model, base, CFrame.new(side * legX, c.Leg.Y / 2, 0), c.Leg, plain(accent), GHOST)
	end
	local backY = c.SeatHeight + c.Seat.Y + c.Backrest.Y / 2
	local backZ = c.Seat.Z / 2 - c.Backrest.Z / 2
	block(model, base, CFrame.new(0, backY, backZ), c.Backrest, plain(main), GHOST)
end

-- 3 parts: ball on the ground, band round its middle, short top post.
BUILDERS.Buoy = function(model, base, main, accent)
	local c = S.Buoy
	local mid = c.Ball / 2
	ball(model, base, CFrame.new(0, mid, 0), uniform(c.Ball), plain(main), GHOST)
	cylinder(model, base, 0, mid, 0, c.BandHeight, c.BandDiameter, plain(accent), GHOST)
	cylinder(model, base, 0, c.Ball + c.TopHeight / 2, 0, c.TopHeight, c.TopDiameter, plain(accent), GHOST)
end

-- 7 parts: solid base, four corner towers, centre keep, flag on the keep.
BUILDERS.Sandcastle = function(model, base, main, accent)
	local c = S.Sandcastle
	block(model, base, CFrame.new(0, c.Base.Y / 2, 0), c.Base, plain(main), SOLID)
	local cornerX = c.Base.X / 2 - c.TowerDiameter / 2
	local cornerZ = c.Base.Z / 2 - c.TowerDiameter / 2
	local towerY = c.Base.Y + c.TowerHeight / 2
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			cylinder(model, base, sx * cornerX, towerY, sz * cornerZ, c.TowerHeight, c.TowerDiameter, plain(main), GHOST)
		end
	end
	cylinder(model, base, 0, c.Base.Y + c.KeepHeight / 2, 0, c.KeepHeight, c.KeepDiameter, plain(main), GHOST)
	block(model, base, CFrame.new(0, c.Base.Y + c.KeepHeight + c.Flag.Y / 2, 0), c.Flag, plain(accent), GHOST)
end

-- 4 parts: two solid pillars, beam across the top, ball on the beam centre.
BUILDERS.Arch = function(model, base, main, accent)
	local c = S.Arch
	for _, side in { -1, 1 } do
		cylinder(model, base, side * c.PillarGap / 2, c.PillarHeight / 2, 0, c.PillarHeight, c.PillarDiameter, plain(main), SOLID)
	end
	block(model, base, CFrame.new(0, c.PillarHeight + c.Beam.Y / 2, 0), c.Beam, plain(accent), GHOST)
	ball(model, base, CFrame.new(0, c.PillarHeight + c.Beam.Y + c.Ball / 2, 0), uniform(c.Ball), plain(accent), GHOST)
end

-- 4 parts: solid basin, water disc on it, pillar, glowing ball on top.
BUILDERS.Fountain = function(model, base, main, accent)
	local c = S.Fountain
	cylinder(model, base, 0, c.BasinHeight / 2, 0, c.BasinHeight, c.BasinDiameter, plain(main), SOLID)
	local water = cylinder(model, base, 0, c.BasinHeight + c.WaterHeight / 2, 0, c.WaterHeight, c.WaterDiameter, plain(accent), GHOST)
	water.Transparency = c.WaterTransparency
	cylinder(model, base, 0, c.BasinHeight + c.PillarHeight / 2, 0, c.PillarHeight, c.PillarDiameter, plain(main), GHOST)
	local ballY = c.BasinHeight + c.PillarHeight + c.Ball / 2
	ball(model, base, CFrame.new(0, ballY, 0), uniform(c.Ball), glow(accent), GHOST)
end

local function fallback(model: Model, base: CFrame, main: Color3)
	ball(model, base, CFrame.new(0, S.FallbackBall / 2, 0), uniform(S.FallbackBall), plain(main), GHOST)
end

local function colorOf(value: any): Color3
	if typeof(value) == "Color3" then
		return value
	end
	return S.FallbackColor
end

local DecorBuilder = {}

function DecorBuilder.archetypes(): { string }
	return table.clone(ORDER)
end

-- Builds the row's archetype standing on `cframe` and parents it to `parent`. Never returns an empty Model:
-- unknown archetypes (or a builder error) yield a single ball in the row's main colour.
function DecorBuilder.build(row: { [string]: any }, cframe: CFrame, parent: Instance): Model
	local model = Instance.new("Model")
	model.Name = if typeof(row.Id) == "string" then row.Id else "Decor"
	local main = colorOf(row.Color)
	local accent = colorOf(row.Color2)
	local builder = if typeof(row.Archetype) == "string" then BUILDERS[row.Archetype] else nil
	if builder then
		local ok, err = pcall(builder, model, cframe, main, accent)
		if not ok then
			warn("[DecorBuilder] " .. model.Name .. " failed: " .. tostring(err))
			model:ClearAllChildren()
			fallback(model, cframe, main)
		end
	else
		fallback(model, cframe, main)
	end
	model.Parent = parent
	return model
end

return DecorBuilder
