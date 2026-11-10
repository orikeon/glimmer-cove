--!strict
-- Creator allow-list. Put your own UserId(s) here, e.g. { 123456789 }. Empty by default.
-- Studio sessions are always treated as creator sessions.
local RunService = game:GetService("RunService")

local USER_IDS: { number } = { 10936921932 }

local Creators = {}

function Creators.isCreatorId(userId: number): boolean
	if RunService:IsStudio() then
		return true
	end
	return table.find(USER_IDS, userId) ~= nil
end

function Creators.isCreator(player: Player): boolean
	return Creators.isCreatorId(player.UserId)
end

return Creators
