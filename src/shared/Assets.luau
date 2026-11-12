--!strict
local IDS: {[string]: string} = {
	-- IDS-BEGIN
	["sand_dry_color"] = "rbxassetid://130761868184537",
	["sand_dry_normal"] = "rbxassetid://99780688091230",
	["sand_dry_roughness"] = "rbxassetid://126612272654942",
	["sand_dry_metalness"] = "rbxassetid://132978327670183",
	["sand_wet_color"] = "rbxassetid://73287552213848",
	["sand_wet_normal"] = "rbxassetid://93661526472583",
	["sand_wet_roughness"] = "rbxassetid://100737911174181",
	["sand_wet_metalness"] = "rbxassetid://137736745875817",
	["seabed_deep_color"] = "rbxassetid://99865729024814",
	["seabed_deep_normal"] = "rbxassetid://81807715171471",
	["seabed_deep_roughness"] = "rbxassetid://131732333927363",
	["seabed_deep_metalness"] = "rbxassetid://134853345256248",
	["island_grass_color"] = "rbxassetid://81216426292348",
	["island_grass_normal"] = "rbxassetid://106290682947865",
	["island_grass_roughness"] = "rbxassetid://130086846926435",
	["island_grass_metalness"] = "rbxassetid://77862673272021",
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
	["dock_planks_color"] = "rbxassetid://89997850413010",
	["dock_planks_normal"] = "rbxassetid://98150160239864",
	["dock_planks_roughness"] = "rbxassetid://132692714486493",
	["dock_planks_metalness"] = "rbxassetid://76922939726937",
	-- IDS-END
}

local Assets = {}

function Assets.get(name: string): string?
	return IDS[name]
end

return Assets
