#!/usr/bin/env python3
"""Generate a low-poly textured mesh: text -> object image (FLUX.2 klein) -> GLB (TRELLIS.2).

    python tools/gen_mesh.py treasure_chest "cartoon wooden treasure chest with gold trim" --faces 6000

Output (assets_local/meshes/):
    <name>.glb          mesh with PNG texture(s)
    <name>_source.png   the intermediate object image (check that it is what you wanted)
"""
import argparse
import json
import shutil
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from _hf import LOCAL, MESH_SPACE, TEXTURE_SPACE, client, predict  # noqa: E402

from gradio_client import handle_file  # noqa: E402


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("name")
    ap.add_argument("prompt")
    ap.add_argument("--faces", type=int, default=8000, help="target face count after decimation")
    ap.add_argument("--texture", type=int, default=1024, choices=[1024, 2048])
    ap.add_argument("--resolution", default="1024", choices=["512", "1024", "1536"])
    ap.add_argument("--seed", type=int, default=-1)
    ap.add_argument("--image", help="skip generation and use this object image instead")
    ap.add_argument("--no-clean", action="store_true", help="skip the CPU hole-filling cleanup")
    a = ap.parse_args()

    out_dir = LOCAL / "meshes"
    out_dir.mkdir(parents=True, exist_ok=True)

    if a.image:
        src_img = a.image
    else:
        img_path = predict(client(TEXTURE_SPACE), a.prompt, a.seed, 4, api_name="/generate_object_image")
        src_img = out_dir / f"{a.name}_source.png"
        shutil.copy(img_path, src_img)

    glb_path = predict(
        client(MESH_SPACE),
        handle_file(str(src_img)), a.seed, a.resolution, a.faces, a.texture, api_name="/generate_mesh",
    )
    dst = out_dir / f"{a.name}.glb"
    shutil.copy(glb_path, dst)

    try:  # optional cleanup + sanity check if trimesh is installed
        import trimesh
        if not a.no_clean:
            from mesh_clean import clean_glb
            st = clean_glb(dst)
            print(f"[mesh] cleanup: filled {st['filled']} holes, left {st['skipped']} big ones, "
                  f"faces {st['faces_before']} -> {st['faces_after']}")
            if st["skipped"]:
                print("[mesh] big holes remain: try another --seed / source image, or fix in Blender (Fill Holes)")
        scene = trimesh.load(dst, force="scene")
        geoms = list(scene.geometry.values())
        faces = sum(g.faces.shape[0] for g in geoms)
        print(f"[mesh] {dst}  faces={faces}  parts={len(geoms)}")
        if faces == 0:
            sys.exit("empty mesh, try another seed")
        if faces > 20000:
            print(f"[mesh] WARNING {faces} faces: Roblox imports ~21k triangles max, decimate in Blender (Decimate modifier)")
    except ImportError:
        print(f"[mesh] {dst}")

    (out_dir / f"{a.name}.json").write_text(
        json.dumps({"prompt": a.prompt, "faces": a.faces, "texture": a.texture, "seed": a.seed}, indent=2),
        encoding="utf-8",
    )


if __name__ == "__main__":
    main()
