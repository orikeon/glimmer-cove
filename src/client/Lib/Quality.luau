--!strict
-- Player graphics level (moved verbatim from NodeVisuals.qualityLevel, T82) and its change signal (T135).
-- Shared by NodeVisuals, KelpDetail, CoveVisuals and Horizon.
local UserInputService = game:GetService("UserInputService")

local Quality = {}

-- Player graphics level on the Enum.SavedQualitySetting 1..10 scale, read lazily per call from
-- UserGameSettings.SavedQualityLevel (the global settings function is Plugin-only and errors in a LocalScript). Automatic = 1 on
-- touch-only devices, 10 otherwise. Any lookup error or non-number value counts as full quality (10), so the
-- quality check can never break or disable the animation.
function Quality.level(): number
	local full = Enum.SavedQualitySetting.QualityLevel10.Value
	local ok, value = pcall(function(): any
		return UserSettings():GetService("UserGameSettings").SavedQualityLevel.Value
	end)
	if not ok or typeof(value) ~= "number" then
		return full
	end
	if value <= Enum.SavedQualitySetting.Automatic.Value then
		return if UserInputService.TouchEnabled and not UserInputService.MouseEnabled
			then Enum.SavedQualitySetting.QualityLevel1.Value
			else full
	end
	return value
end

-- Calls fn whenever the player changes the graphics level (UserGameSettings.SavedQualityLevel); fn re-reads
-- Quality.level() itself. Returns the connection so a caller can disconnect it. pcall-safe like Quality.level:
-- NOTE: when the settings service is unavailable no connection exists, so it returns nil plus the error text and
-- the caller warns with its own tag (keeps each controller's original Output line).
function Quality.onChanged(fn: () -> ()): (RBXScriptConnection?, string?)
	local connection: RBXScriptConnection? = nil
	local ok, err = pcall(function()
		local settings = UserSettings():GetService("UserGameSettings")
		connection = settings:GetPropertyChangedSignal("SavedQualityLevel"):Connect(fn)
	end)
	if not ok then
		return nil, tostring(err)
	end
	return connection, nil
end

return Quality
