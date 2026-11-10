--!strict
-- Human-readable text for reward rows ({ Kind, Amount?, Id? }).

local Config: any = require(script.Parent:WaitForChild("Config"))
local Format = require(script.Parent:WaitForChild("Format"))

export type Reward = { Kind: string, Amount: number?, Id: string? }

local COSMETIC_PREFIX: { [string]: string } = {
	Title = "Title: ",
	Trail = "Trail: ",
	Bubble = "Bubble: ",
}

-- Kind -> Config table name and display prefix (Cosmetic prefix comes from the row's Slot).
local CATALOG: { [string]: { tableName: string, prefix: string } } = {
	Cosmetic = { tableName = "Cosmetics", prefix = "" },
	Decor = { tableName = "Decor", prefix = "Decor: " },
	Charm = { tableName = "Charms", prefix = "Charm: " },
	Tool = { tableName = "Tools", prefix = "Tool: " },
}

local RewardText = {}

local function findRow(tableName: string, id: string): any?
	local rows = Config[tableName]
	if type(rows) ~= "table" then
		return nil
	end
	for _, row in rows do
		if type(row) == "table" and row.Id == id then
			return row
		end
	end
	return nil
end

function RewardText.describe(reward: Reward, level: number): string
	local amount = reward.Amount or 0
	local kind = reward.Kind

	if kind == "Pearls" then
		return Format.number(amount) .. " pearls"
	elseif kind == "PearlsPerLevel" then
		return Format.number(amount * level) .. " pearls"
	elseif kind == "StarShells" then
		return Format.number(amount) .. " Star Shells"
	elseif kind == "Stars" then
		return Format.number(amount) .. " Tide Stars"
	elseif kind == "Xp" then
		return Format.number(amount) .. " XP"
	end

	local catalog = CATALOG[kind]
	local id = reward.Id or ""
	if catalog == nil then
		return if id ~= "" then id else kind
	end

	local row = findRow(catalog.tableName, id)
	if row == nil or type(row.Name) ~= "string" then
		return id
	end

	local prefix = catalog.prefix
	if kind == "Cosmetic" then
		prefix = if type(row.Slot) == "string" then COSMETIC_PREFIX[row.Slot] or "" else ""
	end
	return prefix .. row.Name
end

function RewardText.list(rewards: { Reward }, level: number): string
	local parts: { string } = {}
	for _, reward in rewards do
		table.insert(parts, RewardText.describe(reward, level))
	end
	return table.concat(parts, ", ")
end

return RewardText
