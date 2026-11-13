-- Paste into the Studio Command Bar (edit mode). Lays out every candidate of glim_shell in a row at Y = 10.
-- Look at Workspace.MeshPreview (select it, press F), pick the best, then: python orchestrate.py meshes --pick glim_shell=<index>
-- Afterwards delete Workspace.MeshPreview.
local AssetService = game:GetService("AssetService")
local folder = workspace:FindFirstChild("MeshPreview") or Instance.new("Folder")
folder.Name = "MeshPreview"
folder.Parent = workspace
local cands = {
	{ index = 0, parts = {
		{ mesh = "rbxassetid://127046849368324", tex = "rbxassetid://83194394321861", size = Vector3.new(2.997, 2.7167, 3.4), cf = CFrame.new(-0.0045547, -0.0025158, -0.0012188, -0.99912, 0, -0.041834, 0, 1, 0, 0.041834, 0, -0.99912) }
	} },
	{ index = 1, parts = {
		{ mesh = "rbxassetid://90734146787487", tex = "rbxassetid://116414791555345", size = Vector3.new(3.2817, 2.4327, 3.4), cf = CFrame.new(-0.00074768, -0.0050116, -0.0028172, -0.99912, 0, -0.041834, 0, 1, 0, 0.041834, 0, -0.99912) }
	} },
	{ index = 2, parts = {
		{ mesh = "rbxassetid://104919200765337", tex = "rbxassetid://136659750167702", size = Vector3.new(2.8222, 2.4553, 3.4), cf = CFrame.new(-0.0040817, -0.0036669, -0.0041142, -0.99912, 0, -0.041834, 0, 1, 0, 0.041834, 0, -0.99912) }
	} }
}
for i, c in cands do
	local model = Instance.new("Model")
	model.Name = "glim_shell_" .. c.index
	local origin = CFrame.new((i - 1) * 24, 10, 0)
	for _, p in c.parts do
		local ok, part = pcall(function()
			return AssetService:CreateMeshPartAsync(Content.fromUri(p.mesh))
		end)
		if ok and part then
			part.Anchored = true
			part.Size = p.size
			part.CFrame = origin * p.cf
			if p.tex then part.TextureID = p.tex end
			part.Parent = model
		else
			warn("candidate " .. c.index .. ": mesh failed to load " .. p.mesh)
		end
	end
	model.Parent = folder
end
print("MeshPreview: " .. #cands .. " candidate(s) of glim_shell")
