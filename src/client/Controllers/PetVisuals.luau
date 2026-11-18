--!strict
-- Pet visuals (T159): every player's pets (player attribute Config.Pets.Attribute, comma list, slot 1 = left shoulder,
-- slot 2 = right, "" = empty; published by server/Pets) rendered on all clients as small Glims hovering at the
-- shoulders. Models live in Workspace.<Config.Pets.FolderName>, built by GlimBuilder (anchored, no collisions,
-- CanQuery false) + GlimFx aura. One Heartbeat animates them: exp-lerp towards HumanoidRootPart.CFrame * offset,
-- snap when far, gentle bob and yaw sway. Other players' pets cull beyond RenderRadius of the camera; the own pets
-- hide in first person. Only changed slots rebuild; everything is destroyed on CharacterRemoving / PlayerRemoving.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local GlimInfo = require(Shared:WaitForChild("GlimInfo"))

local Lib = script.Parent.Parent:WaitForChild("Lib")
local Fx = require(Lib:WaitForChild("Fx"))
local GlimBuilder = require(Lib:WaitForChild("GlimBuilder"))
local GlimFx = require(Lib:WaitForChild("GlimFx"))

local P = Config.Pets
local FACE_EPSILON = Config.Visuals.Look.FaceEpsilon

local localPlayer = Players.LocalPlayer

type Pet = {
	key: string,
	slot: number,
	model: Model?,
	fx: (() -> ())?,
	cf: CFrame?, -- smoothed (un-bobbed) placement; nil until the first step snaps it to the target
	phase: number,
	shown: boolean,
	alive: boolean,
}

type PlayerEntry = {
	player: Player,
	conns: { RBXScriptConnection },
	root: BasePart?,
	head: BasePart?,
	pets: { [number]: Pet },
	charGen: number,
	alive: boolean,
}

local PetVisuals = {}

local people: { [Player]: PlayerEntry } = {}
local folder: Folder? = nil
local started = false
local rng = Random.new()

local function getFolder(): Folder
	local f = folder
	if f and f.Parent then
		return f
	end
	local created = Instance.new("Folder")
	created.Name = P.FolderName
	created.Parent = Workspace
	folder = created
	return created
end

local function trim(s: string): string
	return (string.match(s, "^%s*(.-)%s*$")) or ""
end

local function accentOf(key: string): Color3
	local speciesId, variantId = GlimInfo.split(key)
	local _, accent = GlimBuilder.colors(speciesId, variantId)
	return accent
end

local function slotCount(): number
	return math.min(P.MaxSlots, #P.Offsets)
end

-- Pet key per slot (1..slotCount), "" for an empty / locked slot or an unknown species.
local function petKeys(player: Player): { string }
	local out: { string } = {}
	local raw = player:GetAttribute(P.Attribute)
	local parts = if type(raw) == "string" then string.split(raw, P.ListSeparator) else {}
	for slot = 1, slotCount() do
		local key = trim(parts[slot] or "")
		if key ~= "" then
			local speciesId = GlimInfo.split(key)
			if GlimInfo.species(speciesId) == nil then
				key = ""
			end
		end
		out[slot] = key
	end
	return out
end

local function targetOf(root: BasePart, slot: number, now: number, phase: number): CFrame
	local base = root.CFrame * CFrame.new(P.Offsets[slot])
	-- Face the player's look direction (flattened so pets stay upright while swimming / tilting).
	local look = root.CFrame.LookVector
	local flatLook = Vector3.new(look.X, 0, look.Z)
	if flatLook.Magnitude <= FACE_EPSILON then
		flatLook = -Vector3.zAxis
	else
		flatLook = flatLook.Unit
	end
	local sway = math.sin((now + phase) * P.SwayRate) * math.rad(P.SwayAngle)
	local pos = base.Position
	return CFrame.lookAt(pos, pos + flatLook) * CFrame.Angles(0, sway, 0)
end

local function destroyPet(pet: Pet)
	pet.alive = false
	local cleanup = pet.fx
	pet.fx = nil
	if cleanup then
		cleanup()
	end
	local model = pet.model
	pet.model = nil
	if model then
		model:Destroy()
	end
end

local function clearPets(pe: PlayerEntry)
	for _, pet in pe.pets do
		destroyPet(pet)
	end
	table.clear(pe.pets)
end

-- True when this entry's pets should render this frame.
local function visibleFor(pe: PlayerEntry, root: BasePart, camPos: Vector3?): boolean
	if camPos == nil then
		return true
	end
	if pe.player == localPlayer then
		local head = pe.head
		local anchor = if head and head.Parent then head.Position else root.Position
		return (camPos - anchor).Magnitude > P.FirstPersonDistance
	end
	return (camPos - root.Position).Magnitude <= P.RenderRadius
end

local function cameraPos(): Vector3?
	local cam = Workspace.CurrentCamera
	return if cam then cam.CFrame.Position else nil
end

local function makePet(pe: PlayerEntry, slot: number, key: string): Pet
	local pet: Pet = {
		key = key,
		slot = slot,
		model = nil,
		fx = nil,
		cf = nil,
		phase = rng:NextNumber(0, P.BobPhaseMax),
		shown = false,
		alive = true,
	}
	local root = pe.root
	if root and visibleFor(pe, root, cameraPos()) then
		Fx.burst((root.CFrame * CFrame.new(P.Offsets[slot])).Position, accentOf(key), P.SpawnBurst)
	end
	local speciesId, variantId = GlimInfo.split(key)
	task.spawn(function()
		local ok, result = pcall(GlimBuilder.build, speciesId, variantId, P.Scale)
		if not ok then
			warn(string.format(P.BuildFailWarn, key, tostring(result)))
			return
		end
		-- GlimBuilder may yield while a mesh loads: drop the result if the pet was replaced or removed meanwhile.
		if not pet.alive then
			result:Destroy()
			return
		end
		result.Name = `{P.ModelNamePrefix}{pe.player.UserId}_{slot}`
		pet.model = result
		pet.fx = GlimFx.attach(result, key, P.Scale)
		local cf = pet.cf
		if cf then
			result:PivotTo(cf)
		end
		-- Parented by the next step once visible (culling decides).
		pet.shown = false
	end)
	return pet
end

-- Rebuilds only the slots whose key changed.
local function syncPets(pe: PlayerEntry)
	if pe.root == nil or not pe.alive then
		clearPets(pe)
		return
	end
	local keys = petKeys(pe.player)
	for slot = 1, slotCount() do
		local key = keys[slot]
		local old = pe.pets[slot]
		if old and old.key == key then
			continue
		end
		if old then
			destroyPet(old)
			pe.pets[slot] = nil
		end
		if key ~= "" then
			pe.pets[slot] = makePet(pe, slot, key)
		end
	end
end

local function dropCharacter(pe: PlayerEntry)
	pe.charGen += 1
	pe.root = nil
	pe.head = nil
	clearPets(pe)
end

local function onCharacter(pe: PlayerEntry, character: Model)
	dropCharacter(pe)
	local gen = pe.charGen
	task.spawn(function()
		local root = character:WaitForChild("HumanoidRootPart", P.RootWait)
		if pe.charGen ~= gen or not pe.alive then
			return
		end
		if root == nil or not root:IsA("BasePart") then
			return
		end
		pe.root = root
		local head = character:FindFirstChild("Head")
		pe.head = if head and head:IsA("BasePart") then head else nil
		syncPets(pe)
		if pe.head == nil then
			-- Head may replicate after the root: pick it up without blocking the pets.
			local late = character:WaitForChild("Head", P.RootWait)
			if pe.charGen == gen and pe.alive and late and late:IsA("BasePart") then
				pe.head = late
			end
		end
	end)
end

local function trackPlayer(player: Player)
	if people[player] ~= nil then
		return
	end
	local pe: PlayerEntry = {
		player = player,
		conns = {},
		root = nil,
		head = nil,
		pets = {},
		charGen = 0,
		alive = true,
	}
	people[player] = pe
	table.insert(pe.conns, player:GetAttributeChangedSignal(P.Attribute):Connect(function()
		syncPets(pe)
	end))
	table.insert(pe.conns, player.CharacterAdded:Connect(function(character: Model)
		onCharacter(pe, character)
	end))
	table.insert(pe.conns, player.CharacterRemoving:Connect(function()
		dropCharacter(pe)
	end))
	local character = player.Character
	if character then
		onCharacter(pe, character)
	end
end

local function untrackPlayer(player: Player)
	local pe = people[player]
	if pe == nil then
		return
	end
	people[player] = nil
	pe.alive = false
	for _, c in pe.conns do
		c:Disconnect()
	end
	table.clear(pe.conns)
	dropCharacter(pe)
end

-- Animation (single Heartbeat) ---------------------------------------------------------------

local function stepEntry(pe: PlayerEntry, now: number, alpha: number, camPos: Vector3?)
	local root = pe.root
	if root == nil or root.Parent == nil or next(pe.pets) == nil then
		return
	end
	local visible = visibleFor(pe, root, camPos)
	local parent = getFolder()
	for slot, pet in pe.pets do
		local target = targetOf(root, slot, now, pet.phase)
		local cf = pet.cf
		if cf == nil or (cf.Position - target.Position).Magnitude > P.SnapDistance then
			cf = target
		else
			cf = cf:Lerp(target, alpha)
		end
		pet.cf = cf
		local model = pet.model
		if model == nil then
			continue
		end
		if not visible then
			if pet.shown then
				model.Parent = nil
				pet.shown = false
			end
			continue
		end
		model:PivotTo(cf + Vector3.new(0, math.sin((now + pet.phase) * P.BobRate) * P.BobHeight, 0))
		if not pet.shown then
			model.Parent = parent
			pet.shown = true
		end
	end
end

local function step(dt: number)
	local now = os.clock()
	local alpha = 1 - math.exp(-P.FollowSpeed * dt)
	local camPos = cameraPos()
	for _, pe in people do
		stepEntry(pe, now, alpha, camPos)
	end
end

function PetVisuals.start()
	if started then
		return
	end
	started = true
	getFolder()

	Players.PlayerAdded:Connect(trackPlayer)
	Players.PlayerRemoving:Connect(untrackPlayer)
	for _, player in Players:GetPlayers() do
		trackPlayer(player)
	end

	RunService.Heartbeat:Connect(step)
end

return PetVisuals
