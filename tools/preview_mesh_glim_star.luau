-- Paste into the Studio Command Bar (edit mode). Lays out every candidate of glim_star in a row at Y = 10.
-- Look at Workspace.MeshPreview (select it, press F), pick the best, then: python orchestrate.py meshes --pick glim_star=<index>
-- Afterwards delete Workspace.MeshPreview.
local AssetService = game:GetService("AssetService")
local folder = workspace:FindFirstChild("MeshPreview") or Instance.new("Folder")
folder.Name = "MeshPreview"
folder.Parent = workspace
local cands = {
	{ index = 0, parts = {
		{ mesh = "rbxassetid://111316965593554", tex = "rbxassetid://77715444185968", size = Vector3.new(3.4, 3.2474, 1.3555), cf = CFrame.new(0.0039253, -0.0047951, 0.0035896, 0.97391, 0, 0.22692, 0, 1, 0, -0.22692, 0, 0.97391) }
	} },
	{ index = 1, parts = {
		{ mesh = "rbxassetid://131232317546811", tex = "rbxassetid://85470996050392", size = Vector3.new(3.4, 3.1444, 1.2381), cf = CFrame.new(0.0029354, -0.0050049, 0.0020294, 0.97391, 0, 0.22692, 0, 1, 0, -0.22692, 0, 0.97391) }
	} },
	{ index = 2, parts = {
		{ mesh = "rbxassetid://118311242798836", tex = "rbxassetid://75266718313480", size = Vector3.new(3.4, 3.1595, 1.3538), cf = CFrame.new(0.0035038, -0.0061989, 0.0025368, 0.97391, 0, 0.22692, 0, 1, 0, -0.22692, 0, 0.97391) }
	} }
}
for i, c in cands do
	local model = Instance.new("Model")
	model.Name = "glim_star_" .. c.index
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
print("MeshPreview: " .. #cands .. " candidate(s) of glim_star")
