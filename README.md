# Roblox factory: Opus -> Sonnet -> Haiku

| Role | Model | Does |
|---|---|---|
| Creative director + tech lead | Opus | invents the game, writes `GDD.md`, cuts `tasks.json`, polishes, unblocks |
| Coder | Sonnet | implements one task at a time in `src/` |
| Reviewer | Haiku | reviews the staged diff, answers LGTM or a list of issues |

Loop per task: coder -> reviewer -> (up to 3 rounds) -> commit. If it still fails, Opus fixes it itself.
Every task is a git commit, so you can roll back any step.

## Setup (once)
1. Install Claude Code and log in (`claude` works in the terminal).
2. Install Python 3.10+.
3. Install Rojo (https://rojo.space): via Rokit/Aftman, or the Rojo VS Code extension, plus the Rojo plugin in Roblox Studio.

## Run
```bash
cd roblox-factory
python orchestrate.py run                      # Opus invents the game, then builds everything
python orchestrate.py run --brief "cozy farming with a twist"   # optional hint
python orchestrate.py run --max-tasks 3        # try cheap first
python orchestrate.py status
python orchestrate.py polish && python orchestrate.py build     # extra quality pass
```

## Test in Studio
```bash
rojo serve
```
Then in Studio: Plugins -> Rojo -> Connect. Code from `src/` appears live. Press Play.
Build a place file: `rojo build -o game.rbxl`.

## Assets (textures, meshes, sounds)
Opus lists everything the game could use in `assets.json` (a readable `ASSETS.md` is generated). The game runs with no IDs; each asset is an optional upgrade.

```bash
pip install -r tools/requirements.txt     # once
hf auth login                              # once (private Spaces need your token)
python orchestrate.py assets               # generates textures/meshes, prints what to upload / pick
```
- **textures / meshes with `source: generate`**: made by your private Spaces `D1s0fy/game-texture-studio` (FLUX.2 klein, seamless) and `D1s0fy/trellis2-game-mesh` (TRELLIS.2, decimated GLB). Results land in `assets_local/`. Look at `*_tiled.png` for textures and at the GLB for meshes before uploading.
- **sounds and `source: creator-store`**: you pick free ones in the Creator Store (search queries are printed). Only meshes/images/sounds from anyone; nothing that contains scripts.
- **Upload**: Studio -> View -> Asset Manager -> Import (textures as images, GLB/FBX as meshes), copy the asset ID, then `python tools/set_id.py <name> <id>`. Rerun `build` or just press Play: the code picks the ID up through `Assets.get(name)`.
- You can also run the generators directly: `python tools/gen_texture.py name "prompt" --normal`, `python tools/gen_mesh.py name "prompt" --faces 6000`.
- `assets` writes BOTH variants for every texture (`<name>.png` = blend, `<name>_inpaint.png`). In a first test the blend variant of a stone texture showed visible ghosting (translucent double stones), so compare the two `_tiled.png` previews and keep the better one.
- Seamless: default `blend` always tiles (a cross-fade, can show faint ghosting on hard-edged patterns); `--seamless both` also writes `<name>_inpaint.png` where the model repairs the seams instead. Compare the `_tiled.png` previews and keep the better one.
- The normal maps are approximated from brightness (not true PBR). If lighting looks inverted add `--flip-green`.
- Meshes come out normalized to about 1 unit in size and single-part (one texture). After import, set the MeshPart `Size` to the real size in studs. Always look at the GLB in Studio first: orientation and the texture are not auto-checked.
- ZeroGPU quota: the calls run on YOUR daily quota. A mesh costs about 1-2 min of GPU time, a texture a few seconds. `assets` creates at most 8 new meshes per run (`--max-meshes N`) and stops cleanly when the quota is exhausted (exit code 75); already finished files are kept, rerun later and it continues where it stopped.
- The first call after idle is slow (ZeroGPU cold start). Mesh generation uses your ZeroGPU quota.

## Notes
- The runs use `--permission-mode acceptEdits` and a tool allowlist per role; nothing is run with `--dangerously-skip-permissions`.
- The reviewer reads code only. It cannot run the game, so playtest in Studio and feed problems back via `--brief` or by adding a task to `tasks.json`.
- Cost: Opus is used a few times (plan, polish, escalations); the bulk of tokens go to Sonnet and Haiku. The script prints cost per call.
- Edit `MODELS`, `MAX_ROUNDS` at the top of `orchestrate.py` to change the chain (e.g. Sonnet as reviewer for critical code).

## Baking materials and streaming
- **Run `tools/bake_materials.luau` once** (paste into the Studio Command Bar in edit mode, then save the place) before checking ground materials; without it MaterialLib falls back to plain Materials.
- `MaterialVariant`s cannot be created or edited by scripts at runtime. The bake script, for each entry in `src/shared/Materials.luau` with a `<name>_color` id in `Assets.luau`, creates a `MaterialVariant` named `<name>` under `MaterialService` (set `BaseMaterial`, `StudsPerTile`, `MaterialPattern`, `ColorMap`, `NormalMap`, `RoughnessMap`, `MetalnessMap`), then save the place. At runtime `MaterialLib` only looks them up with `MaterialService:FindFirstChild(name)` and falls back to the plain Material when missing.
- `Workspace.FallenPartsDestroyHeight` is set in `default.project.json` (`$properties`; the only source of the -400 value); mesh Collision/RenderFidelity are passed to `AssetService:CreateMeshPartAsync` at creation.
- With StreamingEnabled, keep gameplay-critical models (tanks, kiosks, machines, spawn area) `ModelStreamingMode = Persistent` so they never stream out.

## Mesh cleanup (CPU, no quota)
`tools/gen_mesh.py` runs `tools/mesh_clean.py` after download (needs `trimesh`): removes degenerate faces and closes
small real holes (UV seams are not counted as holes). Big holes are reported and left alone. Skip with `--no-clean`.
Roblox imports about 21k triangles per mesh; the script warns above 20k (decimate in Blender).
