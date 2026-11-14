--!strict
-- Glim picture for UI (Journal cells, catch card): a ViewportFrame showing GlimBuilder's model of one species
-- in one variant, seen from the front-right. The ViewportFrame is created and parented at once; the model is
-- built in a separate thread (mesh loading may yield) and dropped if the frame was destroyed meanwhile.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local GlimBuilder = require(script.Parent:WaitForChild("GlimBuilder"))

-- Camera set: Scale = model scale for GlimBuilder.build, Yaw/Pitch in degrees, Distance in studs.
export type View = { Scale: number, Yaw: number, Pitch: number, Distance: number }

local P = Config.Panel

local GlimIcon = {}

-- The Journal's view (Config.Panel); callers with a different icon size pass their own set.
GlimIcon.JournalView = {
	Scale = P.JournalGlimScale,
	Yaw = P.JournalCamYaw,
	Pitch = P.JournalCamPitch,
	Distance = P.JournalCamDistance,
} :: View

local function alive(viewport: ViewportFrame): boolean
	return viewport.Parent ~= nil
end

function GlimIcon.create(speciesId: string, variantId: string, parent: Instance, view: View?): ViewportFrame
	local v = view or GlimIcon.JournalView
	local viewport = Instance.new("ViewportFrame")
	viewport.Name = "Viewport"
	viewport.BackgroundTransparency = 1
	viewport.BorderSizePixel = 0
	viewport.Size = UDim2.fromScale(1, 1)
	viewport.Parent = parent

	task.spawn(function()
		local ok, model = pcall(GlimBuilder.build, speciesId, variantId, v.Scale)
		if not ok then
			warn(`[GlimIcon] build failed for {speciesId}: {tostring(model)}`)
			return
		end
		if not alive(viewport) then
			model:Destroy()
			return
		end
		local center = model:GetBoundingBox().Position
		local yaw = math.rad(v.Yaw)
		local pitch = math.rad(v.Pitch)
		-- Front is -Z; yaw swings the camera towards +X (front-right), pitch lifts it.
		local offset = Vector3.new(math.sin(yaw) * math.cos(pitch), math.sin(pitch), -math.cos(yaw) * math.cos(pitch))
			* v.Distance
		local camera = Instance.new("Camera")
		camera.CFrame = CFrame.lookAt(center + offset, center)
		camera.Parent = viewport
		viewport.CurrentCamera = camera
		model.Parent = viewport
	end)

	return viewport
end

return GlimIcon
