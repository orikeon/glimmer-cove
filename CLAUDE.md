# Project conventions (Roblox + Rojo + Luau)

## Layout (see default.project.json)
- `src/shared/`  -> ReplicatedStorage.Shared   (ModuleScripts used by both sides: Config, Remotes, util)
- `src/server/`  -> ServerScriptService.Server (server logic)
- `src/client/`  -> StarterPlayer.StarterPlayerScripts.Client (client logic, UI)

## Rojo file naming
- `Name.luau`         -> ModuleScript
- `Name.server.luau`  -> Script
- `Name.client.luau`  -> LocalScript
- `init.luau` inside a folder makes the folder itself the ModuleScript
- `Name.model.json`   -> a static Instance tree

## Code rules
- Every file starts with `--!strict`.
- Server is authoritative: money, XP, damage, inventory, progression live on the server only.
- Every remote handler validates `typeof`/range of every argument and rate-limits where abusable.
- Use `task.wait`, `task.spawn`, `task.delay`. Never `wait`, `spawn`, `delay`.
- Client: `WaitForChild` for anything that replicates; never assume it exists.
- Disconnect connections you no longer need; clean up on `Players.PlayerRemoving`.
- DataStore: wrap in `pcall`, retry with backoff, save on `PlayerRemoving` and `game:BindToClose`. Studio may have API access off, so fail soft.
- Tag objects with `CollectionService` instead of scanning Workspace.
- Constants and tuning numbers live in `src/shared/Config.luau`, never as magic numbers in logic.
- Everything must work with zero asset IDs: build visuals from Instances in code, assets are optional upgrades (see Asset policy).
- Small modules, one responsibility, return a table.

## Asset policy
- Allowed from anyone (free Creator Store or own/generated uploads): **meshes, images/textures/decals, sounds**. Used only as plain properties: `MeshPart.MeshId`, `TextureID`/`Texture`, `Decal.Texture`, `Sound.SoundId`, `AudioPlayer.Asset`.
- Anything that can contain scripts (Models, Tools, Packages, plugins) is forbidden unless made by Roblox itself or an official Roblox partner. Default: do not use any; build in code.
- Never `InsertService:LoadAsset` a community asset, never `require(<number>)`.
- All IDs live in `src/shared/Assets.luau`: `Assets.get(name): string?` returns `"rbxassetid://..."` or nil. The human fills the IDs (list in `ASSETS.md`, generated from `assets.json`). Callers must handle nil with a fallback (primitive Part, silence).
- `Assets.luau` MUST have exactly this shape (a tool edits the marked block):
  ```lua
  --!strict
  local IDS: {[string]: string} = {
  	-- IDS-BEGIN
  	-- IDS-END
  }

  local Assets = {}

  function Assets.get(name: string): string?
  	return IDS[name]
  end

  return Assets
  ```
  Never edit lines between the markers by hand.
- Never hardcode `rbxassetid://` anywhere except `Assets.luau`.
- Materials (`kind: material` in assets.json): the human/orchestrator records the map IDs in `Assets.luau` as `<name>_color`, `<name>_normal`, `<name>_roughness`, `<name>_metalness`, and `src/shared/Materials.luau` is GENERATED (name -> Base, StudsPerTile, Pattern): never edit it by hand. Build `MaterialVariant`s in code from those two sources; skip a variant when its `_color` ID is nil.

## Agents
- Do not edit `GDD.md`, `tasks.json` or `prompts/` unless you are the planner.
- Meshes (`kind: mesh`, `source: studio`): IDs are recorded in `Assets.luau` as `<Key>_mesh` / `<Key>_texture` per MeshPart, and `src/shared/Meshes.luau` is GENERATED (name -> BoundingBox, Parts with Key/Size/CFrame): never edit it by hand. Build instances in code with `AssetService:CreateMeshPartAsync` (pcall, cached, fallback to primitives when an ID is nil).
