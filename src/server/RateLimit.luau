--!strict
-- Per-player, per-key minimum interval between accepted calls (GDD 12.3). Cleared on leave.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local RateLimit = {}

local lastAccepted: { [Player]: { [string]: number } } = {}

-- Returns true (and records now) when the call is allowed.
function RateLimit.check(player: Player, key: string, minInterval: number?): boolean
	local interval = minInterval or Config.Remote.DefaultInterval
	local now = os.clock()
	local entries = lastAccepted[player]
	if not entries then
		if player.Parent ~= Players then
			return false -- already left; do not recreate an entry that would never be freed
		end
		entries = {}
		lastAccepted[player] = entries
	end
	local last = entries[key]
	if last and now - last < interval then
		return false
	end
	entries[key] = now
	return true
end

Players.PlayerRemoving:Connect(function(player: Player)
	lastAccepted[player] = nil
end)

return RateLimit
