--!strict
-- Client entry point: loads controllers in ORDER (GDD 12.2). Every start runs in its own task.spawn.

-- Later tasks append controller names here.
local ORDER: { string } = {
	"State",
	"Toasts",
	"TideController",
	"Horizon",
	"SwimController",
	"Hud",
	"NodeVisuals",
	"KelpDetail",
	"CatchFx",
	"CoveVisuals",
	"PetVisuals",
	"GlimCard",
	"CovePanel",
	"JournalPanel",
	"GoalsPanel",
	"Badges",
	"EventBanner",
	"AbilityController",
	"PickupButton",
	"GearPanel",
	"FriendsPanel",
	"StorePanel",
	"PromoWelcome",
	"Tutorial",
	"Ambience",
	"SettingsPanel",
	"GamepadNav",
	"LayoutAudit",
}

type Module = { init: (() -> ())?, start: (() -> ())? }
type Loaded = { name: string, module: Module }

local controllersFolder = script.Parent:FindFirstChild("Controllers")
local loaded: { Loaded } = {}

for _, name in ORDER do
	local moduleScript = if controllersFolder then controllersFolder:FindFirstChild(name) else nil
	if not moduleScript or not moduleScript:IsA("ModuleScript") then
		warn(`[Main] controller "{name}" missing, skipped`)
		continue
	end
	local ok, result = pcall(require, moduleScript)
	if not ok then
		warn(`[Main] require "{name}" failed: {result}`)
		continue
	end
	if type(result) ~= "table" then
		warn(`[Main] controller "{name}" did not return a table, skipped`)
		continue
	end
	table.insert(loaded, { name = name, module = result :: Module })
end

for _, entry in loaded do
	local init = entry.module.init
	if init then
		local ok, err = pcall(init)
		if not ok then
			warn(`[Main] {entry.name}.init failed: {err}`)
		end
	end
end

for _, entry in loaded do
	local start = entry.module.start
	if start then
		task.spawn(function()
			local ok, err = pcall(start)
			if not ok then
				warn(`[Main] {entry.name}.start failed: {err}`)
			end
		end)
	end
end
