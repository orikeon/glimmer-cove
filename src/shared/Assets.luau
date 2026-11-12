--!strict
local IDS: {[string]: string} = {
	-- IDS-BEGIN
	["sand_dry_color"] = "rbxassetid://103237220906299",
	["sand_dry_normal"] = "rbxassetid://95821356329706",
	["sand_dry_roughness"] = "rbxassetid://88179798110050",
	["sand_dry_metalness"] = "rbxassetid://117625457240328",
	["sand_wet_color"] = "rbxassetid://128415029804868",
	["sand_wet_normal"] = "rbxassetid://79969592095444",
	["sand_wet_roughness"] = "rbxassetid://135149792735199",
	["sand_wet_metalness"] = "rbxassetid://103901430302055",
	["seabed_deep_color"] = "rbxassetid://99865729024814",
	["seabed_deep_normal"] = "rbxassetid://81807715171471",
	["seabed_deep_roughness"] = "rbxassetid://131732333927363",
	["seabed_deep_metalness"] = "rbxassetid://134853345256248",
	["island_grass_color"] = "rbxassetid://73365908719112",
	["island_grass_normal"] = "rbxassetid://121697613620361",
	["island_grass_roughness"] = "rbxassetid://114821844239730",
	["island_grass_metalness"] = "rbxassetid://129196471009948",
	["cliff_rock_color"] = "rbxassetid://108903683639652",
	["cliff_rock_normal"] = "rbxassetid://83139238674806",
	["cliff_rock_roughness"] = "rbxassetid://93535112914794",
	["cliff_rock_metalness"] = "rbxassetid://88373842974426",
	["kelp_floor_color"] = "rbxassetid://81645494912389",
	["kelp_floor_normal"] = "rbxassetid://114378146805494",
	["kelp_floor_roughness"] = "rbxassetid://94262638134512",
	["kelp_floor_metalness"] = "rbxassetid://120000985919973",
	["coral_stone_color"] = "rbxassetid://88662842435460",
	["coral_stone_normal"] = "rbxassetid://94728409601093",
	["coral_stone_roughness"] = "rbxassetid://87996984562597",
	["coral_stone_metalness"] = "rbxassetid://104361762710731",
	["dock_planks_color"] = "rbxassetid://114954012375563",
	["dock_planks_normal"] = "rbxassetid://84040980513239",
	["dock_planks_roughness"] = "rbxassetid://120156940855153",
	["dock_planks_metalness"] = "rbxassetid://122315267606166",
	-- IDS-END
}

local Assets = {}

function Assets.get(name: string): string?
	return IDS[name]
end

return Assets
