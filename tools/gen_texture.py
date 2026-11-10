#!/usr/bin/env python3
"""Generate a seamless texture via your private Space (FLUX.2 klein).

    python tools/gen_texture.py stone_wall "mossy stone wall, stylized hand-painted" --size 1024 --normal

Output (assets_local/textures/):
    <name>.png          albedo / color map (tileable)
    <name>_tiled.png    2x2 tiling preview: LOOK AT IT before uploading
    <name>_normal.png   optional approximate normal map (derived from brightness, tile-safe)
"""
import argparse
import json
import shutil
import sys
from pathlib import Path

import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
from _hf import LOCAL, TEXTURE_SPACE, client, predict  # noqa: E402


def normal_from_albedo(img: Image.Image, strength: float = 2.0, flip_green: bool = False) -> Image.Image:
    g = np.asarray(img.convert("L"), dtype=np.float32) / 255.0
    dx = (np.roll(g, -1, axis=1) - np.roll(g, 1, axis=1)) * strength  # np.roll wraps: stays tileable
    dy = (np.roll(g, -1, axis=0) - np.roll(g, 1, axis=0)) * strength
    if flip_green:
        dy = -dy
    n = np.dstack([-dx, -dy, np.ones_like(g)])
    n /= np.linalg.norm(n, axis=2, keepdims=True)
    return Image.fromarray(((n * 0.5 + 0.5) * 255).astype(np.uint8))


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("name")
    ap.add_argument("prompt")
    ap.add_argument("--size", type=int, default=1024, choices=[512, 1024, 2048])
    ap.add_argument("--seed", type=int, default=-1)
    ap.add_argument("--seamless", default="blend", choices=["blend", "inpaint", "both", "none"],
                    help="blend = math cross-fade, always tiles (default); inpaint = model repairs the seams, no ghosting but not guaranteed; both = write both")
    ap.add_argument("--normal", action="store_true", help="also write an approximate normal map")
    ap.add_argument("--flip-green", action="store_true", help="flip normal map Y if lighting looks inverted")
    a = ap.parse_args()

    out_dir = LOCAL / "textures"
    out_dir.mkdir(parents=True, exist_ok=True)

    c = client(TEXTURE_SPACE)
    modes = ["blend", "inpaint"] if a.seamless == "both" else [a.seamless]
    for i, mode in enumerate(modes):
        tex_path, tiled_path = predict(c, a.prompt, a.size, a.seed, 4, mode, api_name="/generate_texture")
        suffix = "" if i == 0 else f"_{mode}"
        shutil.copy(tex_path, out_dir / f"{a.name}{suffix}.png")
        shutil.copy(tiled_path, out_dir / f"{a.name}{suffix}_tiled.png")
    dst = out_dir / f"{a.name}.png"
    if a.normal:
        normal_from_albedo(Image.open(dst), flip_green=a.flip_green).save(out_dir / f"{a.name}_normal.png")
    (out_dir / f"{a.name}.json").write_text(
        json.dumps({"prompt": a.prompt, "size": a.size, "seamless": a.seamless, "seed": a.seed}, indent=2),
        encoding="utf-8",
    )
    print(f"[texture] {dst}")


if __name__ == "__main__":
    main()
