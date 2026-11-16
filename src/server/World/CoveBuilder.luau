--!strict
-- Builds one cove plot from Config.Cove (GDD 3.6, 8, 12.3, 12.7). build() never yields: the clam
-- visual (mesh or primitive fallback) is made in its own task.spawn.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local MeshFactory = require(Shared:WaitForChild("MeshFactory"))
local Perf = require(Shared:WaitForChild("Perf"))
local ZoneUtil = require(Shared:WaitForChild("ZoneUtil"))
local Geometry = require(script.Parent:WaitForChild("Geometry"))

local function hex(s: string): Color3
	return Color3.fromHex(s)
end

export type Plot = {
	Index: number,
	Model: Model,
	Center: Vector3, -- plot origin on the ground level (not the pad centre since T119: see Config.Cove.PadMin / PadMax)
	PoolCenter: Vector3, -- pool top centre
	Pool: BasePart,
	Rim: BasePart, -- T120: hidden while a pool shape upgrade is shown
	Pad: BasePart, -- T120: restyled by the pad style upgrade
	Clam: BasePart,
	SpawnCFrame: CFrame,
	Anchors: { CFrame },
}

local C = Config.Cove

local PLOT_TAG = "CovePlot"
local CLAM_MESH = "pearl_clam"

-- Visual identity (GDD 8, 10).
local SAND = Geometry.style("Sand", hex("#F4D9A0"), "sand_dry")
local RIM = Geometry.style("Sand", hex("#D9B77E"))
local WATER = Geometry.style("SmoothPlastic", hex("#4FD0E0"))
local SHELL = Geometry.style("SmoothPlastic", hex("#E9DCFF"))
local PEARL = Geometry.style("Neon", hex("#FFFFFF"))
local WOOD = Geometry.style("Wood", hex("#B9814F"))
local PLANKS = Geometry.style("WoodPlanks", hex("#B9814F"), "dock_planks")
local SIGN_TEXT_COLOR = hex("#FFFFFF")

local CoveBuilder = {}

local function buildClamVisual(clam: BasePart, base: Vector3)
	local model, builtSize = MeshFactory.build(CLAM_MESH, C.Clam, { Anchored = true, CanCollide = false })
	if model then
		local height = if builtSize then builtSize.Y else C.Clam.Y
		model:PivotTo(CFrame.new(base + Vector3.new(0, height / 2, 0)))
		Perf.decor(model, false)
		model.Name = "Visual"
		model.Parent = clam
		return
	end
	local visual = Instance.new("Model")
	visual.Name = "Visual"
	visual.WorldPivot = CFrame.new(base)
	local shell = C.ClamShell
	-- Lower shell resting on the ground.
	Geometry.ball(base + Vector3.new(0, shell.Y / 2, 0), shell, SHELL, visual, false).Name = "Lower"
	-- Upper shell hinged at the back edge, opened towards +Z.
	local hinge = CFrame.new(base + Vector3.new(0, shell.Y, -shell.Z / 2))
	local upper = hinge * CFrame.Angles(-math.rad(C.ClamLidTilt), 0, 0) * CFrame.new(0, shell.Y / 2, shell.Z / 2)
	Geometry.ball(upper.Position, shell, SHELL, visual, false, upper.Rotation).Name = "Upper"
	-- Pearl half sunk into the lower shell.
	local p = C.ClamPearl
	local pearl = Geometry.ball(base + Vector3.new(0, shell.Y, 0), Vector3.new(p, p, p), PEARL, visual, false)
	pearl.Name = "Pearl"
	pearl.CastShadow = false
	visual.Parent = clam
end

local function buildSign(position: Vector3, parent: Instance)
	local sign = Instance.new("Model")
	sign.Name = "Sign"
	sign.WorldPivot = CFrame.new(position)
	local post = Geometry.cylinder(
		position + Vector3.new(0, C.SignPostHeight / 2, 0),
		C.SignPostHeight,
		C.SignPostDiameter,
		WOOD,
		sign,
		true
	)
	post.Name = "Post"
	local board = C.SignBoard
	local boardPos = position
		+ Vector3.new(0, C.SignPostHeight - board.Y / 2, C.SignPostDiameter / 2 + board.Z / 2)
	local boardPart = Geometry.block(board, CFrame.lookAt(boardPos, boardPos + Vector3.zAxis), PLANKS, sign, true)
	boardPart.Name = "Board"

	local gui = Instance.new("SurfaceGui")
	gui.Name = "SurfaceGui"
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.Parent = boardPart
	local label = Instance.new("TextLabel")
	label.Name = "Label"
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.TextScaled = true
	label.Font = Config.Ui.Font
	label.TextColor3 = SIGN_TEXT_COLOR
	label.Text = C.FreeText
	label.Parent = gui

	sign.Parent = parent
end

-- Sets the sign text of a built plot (no-op when the sign is missing).
function CoveBuilder.setSignText(plot: Plot, text: string)
	local sign = plot.Model:FindFirstChild("Sign")
	local board = sign and sign:FindFirstChild("Board")
	local gui = board and board:FindFirstChild("SurfaceGui")
	local label = gui and gui:FindFirstChild("Label")
	if label and label:IsA("TextLabel") then
		label.Text = text
	end
end

function CoveBuilder.build(index: number): Plot
	local center = C.Centers[index]
	assert(center, `[CoveBuilder] no centre for plot {index}`)
	-- T68: the pad is sunk into the ground, its top flush with the shared walkable surface (ZoneUtil.groundY)
	-- plus SurfaceLift against z-fighting; everything on the plot stands on g, so it all follows.
	local g = ZoneUtil.groundY(center.X, center.Z) + Config.World.SurfaceLift
	local ground = Vector3.new(center.X, g, center.Z)
	local function at(offset: Vector3): Vector3
		return ground + Vector3.new(offset.X, 0, offset.Z)
	end

	local model = Instance.new("Model")
	model.Name = `Cove{index}`
	model.WorldPivot = CFrame.new(ground)
	model.ModelStreamingMode = Enum.ModelStreamingMode.Persistent
	model:SetAttribute("PlotIndex", index)
	model:SetAttribute("OwnerUserId", 0)
	model:SetAttribute("OwnerName", "")
	model:SetAttribute("Residents", "")
	model:SetAttribute("Pending", 0)

	-- Pad: top face at g, local extents PadMin..PadMax (not centred on the origin, T119).
	local padMid = (C.PadMin + C.PadMax) / 2
	local pad = Geometry.block(
		Vector3.new(C.PadSizeX, C.PadThickness, C.PadSizeZ),
		CFrame.new(at(padMid) - Vector3.new(0, C.PadThickness / 2, 0)),
		SAND,
		model,
		true
	)
	pad.Name = "Pad"

	-- Pool rim (bottom at g) and water (top PoolTopAbove above g).
	local poolBase = at(C.Local.Pool)
	local rim = Geometry.cylinder(poolBase + Vector3.new(0, C.RimHeight / 2, 0), C.RimHeight, 2 * C.PoolRadius + C.RimExtra, RIM, model, true)
	rim.Name = "PoolRim"
	local poolTop = poolBase + Vector3.new(0, C.PoolTopAbove, 0)
	local pool = Geometry.cylinder(poolTop - Vector3.new(0, C.PoolHeight / 2, 0), C.PoolHeight, 2 * C.PoolRadius, WATER, model, false)
	pool.Name = "Pool"
	pool.Transparency = C.PoolTransparency
	pool.CanCollide = false

	-- Clam: invisible collidable anchor; the visual is attached later.
	local clamBase = at(C.Local.Clam)
	local clam = Geometry.block(C.Clam, CFrame.new(clamBase + Vector3.new(0, C.Clam.Y / 2, 0)), SHELL, model, true)
	clam.Name = "Clam"
	clam.Transparency = 1
	clam.CanCollide = true
	clam.CastShadow = false

	buildSign(at(C.Local.Sign), model)

	local decor = Instance.new("Folder")
	decor.Name = "Decor"
	decor.Parent = model

	-- T120: cove upgrade visuals (server/World/CoveUpgradeBuilder), one Model per track.
	local upgrades = Instance.new("Folder")
	upgrades.Name = Config.CoveUpgrades.FolderName
	upgrades.Parent = model

	CollectionService:AddTag(model, PLOT_TAG)
	model.Parent = Geometry.folder("Coves")

	task.spawn(function()
		local ok, err = pcall(buildClamVisual, clam, clamBase)
		if not ok then
			warn(`[CoveBuilder] clam visual for plot {index} failed: {err}`)
		end
	end)

	local anchors: { CFrame } = {}
	for _, offset in C.Anchors do
		table.insert(anchors, CFrame.new(at(offset)))
	end

	return {
		Index = index,
		Model = model,
		Center = ground,
		PoolCenter = poolTop,
		Pool = pool,
		Rim = rim,
		Pad = pad,
		Clam = clam,
		SpawnCFrame = CFrame.lookAt(at(C.Local.Spawn), poolBase),
		Anchors = anchors,
	}
end

return CoveBuilder
