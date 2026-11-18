--!strict
-- Environment (T164): which experience this code runs in, decided once at require time from game.GameId (the
-- universe id, NEVER game.PlaceId) plus RunService:IsStudio(). Pure: requires no project module, so Config can
-- require it. Same result on server and client.

local RunService = game:GetService("RunService")

-- Universe ids from the Creator Hub URL .../experiences/<id>/overview (compare with game.GameId).
local Universes = {
	Live = 10775715652,
	Staging = 10777551829,
}

export type Universe = "Live" | "Staging" | "Unknown"
export type Name = "Live" | "Staging" | "Unknown" | "Studio"

local gameId = game.GameId

local universe: Universe = if gameId == Universes.Live
	then "Live"
	elseif gameId == Universes.Staging then "Staging"
	else "Unknown" -- 0 (unpublished Studio place) or any other universe

local isStudio = RunService:IsStudio()

local Env = {
	Universes = Universes,
	GameId = gameId,
	Universe = universe,
	IsStudio = isStudio,
	Name = (if isStudio then "Studio" else universe) :: Name,
	IsLive = universe == "Live" and not isStudio,
}

-- Picks the value for the current environment: Studio (when in Studio and given), else Live in the Live universe,
-- else Staging (Unknown behaves like Staging: the safe side, nothing live-only).
function Env.pick<T>(byEnv: { Live: T, Staging: T, Studio: T? }): T
	if isStudio and byEnv.Studio ~= nil then
		return byEnv.Studio :: T
	end
	if universe == "Live" then
		return byEnv.Live
	end
	return byEnv.Staging
end

return Env
