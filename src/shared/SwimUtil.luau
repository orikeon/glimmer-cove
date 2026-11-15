--!strict
-- Deep water float helpers (T89), shared so the client float (SwimController) and the server speed (T90) agree.
-- Depth = tide level minus the ground Y under a point; floating uses a per-avatar hysteresis (T91): start when the
-- head would be under water, stop when the feet of a floating character reach the ground.
local Config = require(script.Parent:WaitForChild("Config"))

local S = Config.Swim

local SwimUtil = {}

-- Y of the first CanQuery surface straight below `origin` within RayLength, ignoring `ignore`; nil when nothing is hit.
function SwimUtil.groundY(origin: Vector3, ignore: { Instance }): number?
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = ignore
	params.IgnoreWater = true
	-- Non-collidable CanQuery parts (kelp stalks, coral clusters, decor) must not shorten the measured depth.
	params.RespectCanCollide = true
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

-- Root Y above the ground when standing (same formula as SafetyService); recompute per check, HipHeight changes
-- with avatar scaling.
function SwimUtil.standHeight(humanoid: Humanoid, root: BasePart): number
	return humanoid.HipHeight + root.Size.Y / 2
end

-- Depth below which a floating character's feet reach the ground (it stands instead of floating).
function SwimUtil.exitDepth(standHeight: number): number
	return standHeight + S.FloatDepth
end

-- Depth above which the head would be under water by EnterMargin; never closer than MinGap to the exit depth.
function SwimUtil.enterDepth(standHeight: number): number
	return math.max(standHeight + S.HeadAbove + S.EnterMargin, SwimUtil.exitDepth(standHeight) + S.MinGap)
end

-- Hysteresis: start floating above enterDepth, stop below exitDepth, otherwise keep the previous state.
function SwimUtil.shouldFloat(wasFloating: boolean, depth: number, standHeight: number): boolean
	if not S.Enabled then
		return false
	end
	if wasFloating then
		return depth >= SwimUtil.exitDepth(standHeight)
	end
	return depth > SwimUtil.enterDepth(standHeight)
end

return SwimUtil
