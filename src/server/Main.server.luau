--!strict
-- Server entry point: creates remotes, then loads services in ORDER (GDD 12.2).
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
local Env = require(Shared:WaitForChild("Env"))

print(`[Env] {Env.Name} (GameId {Env.GameId}, Universe {Env.Universe})`)

Remotes.setup()

-- Later tasks append service names here.
local ORDER: { string } = {
	"DataService",
	"StateService",
	"StatService",
	"EconomyService",
	"ProgressService",
	"WorldService",
	"PlotService",
	"CatchService",
	"SpawnService",
	"CoveService",
	"PetService",
	"LightingService",
	"UpgradeService",
	"AbilityService",
	"LighthouseService",
	"QuestService",
	"LoginService",
	"SeasonService",
	"LoadoutService",
	"MasteryService",
	"SetService",
	"CosmeticService",
	"DecorService",
	"SocialService",
	"MonetizationService",
	"PromoService",
	"TelemetryService",
	"SettingsService",
	"SafetyService",
}

type Module = { init: (() -> ())?, start: (() -> ())? }
type Loaded = { name: string, module: Module }

local servicesFolder = script.Parent:FindFirstChild("Services")
local loaded: { Loaded } = {}

for _, name in ORDER do
	local moduleScript = if servicesFolder then servicesFolder:FindFirstChild(name) else nil
	if not moduleScript or not moduleScript:IsA("ModuleScript") then
		warn(`[Main] service "{name}" missing, skipped`)
		continue
	end
	local ok, result = pcall(require, moduleScript)
	if not ok then
		warn(`[Main] require "{name}" failed: {result}`)
		continue
	end
	if type(result) ~= "table" then
		warn(`[Main] service "{name}" did not return a table, skipped`)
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

-- Server start functions run one after another and must not yield.
for _, entry in loaded do
	local start = entry.module.start
	if start then
		local ok, err = pcall(start)
		if not ok then
			warn(`[Main] {entry.name}.start failed: {err}`)
		end
	end
end
