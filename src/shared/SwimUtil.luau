--!strict
-- Deep water float helpers (T89), shared so the client float (SwimController) and the server speed (T90) agree.
-- Depth = tide level minus the ground Y under a point; floating uses EnterDepth / ExitDepth hysteresis.
local Config = require(script.Parent:WaitForChild("Config"))

local S = Config.Swim

local SwimUtil = {}

-- Y of the first CanQuery surface straight below `origin` within RayLength, ignoring `ignore`; nil when nothing is hit.
function SwimUtil.groundY(origin: Vector3, ignore: { Instance }): number?
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = ignore
	params.IgnoreWater = true
	local result = workspace:Raycast(origin, Vector3.new(0, -S.RayLength, 0), params)
	if result == nil then
		return nil
	end
	return result.Position.Y
end

-- Water depth over `groundY` at tide `level`; no ground hit counts as infinitely deep.
function SwimUtil.depth(level: number, groundY: number?): number
	if groundY == nil then
		return math.huge
	end
	return level - groundY
end

-- Hysteresis: start floating above EnterDepth, stop below ExitDepth, otherwise keep the previous state.
function SwimUtil.shouldFloat(wasFloating: boolean, depth: number): boolean
	if not S.Enabled then
		return false
	end
	if wasFloating then
		return depth >= S.ExitDepth
	end
	return depth > S.EnterDepth
end

return SwimUtil
