#!/usr/bin/env python3
"""Soften visible seams in a generated texture without any GPU/quota (numpy + pillow only).

    python tools/seam_fix.py assets_local/textures/copper_ground_inpaint.png
    python tools/seam_fix.py assets_local/textures/copper_ground.png --level 0.5

Steps (all circular-safe, so a texture that already tiles at its borders keeps tiling):
  1. steps:  measures the brightness/colour jump across the centre cross (where the `inpaint` variant leaves its seam)
             and ramps it away smoothly on both sides. Keeps all fine detail, nothing gets blurred.
  2. level:  optional (--level 0.5), removes slow tone drift over the whole image.
  3. soften: optional (--soften), blurs a narrow band at the cross. Last resort: it leaves a visible soft stripe.
Writes <name>_fixed.png and <name>_fixed_tiled.png (2x2 preview) next to the input and prints seam scores:
a score near 1.0 means the seam is as smooth as the rest of the image, 3+ is clearly visible.
It cannot reconnect cracks that break at the seam; if those bother you, use the `blend` variant or another seed.
"""
import argparse
from pathlib import Path

import numpy as np
from PIL import Image


def circ_blur(a: np.ndarray, sigma: float) -> np.ndarray:
    """Gaussian blur with wrap-around borders (FFT), so tiling is preserved."""
    h, w = a.shape[:2]
    fy = np.fft.fftfreq(h)[:, None]
    fx = np.fft.fftfreq(w)[None, :]
    k = np.exp(-2 * (np.pi ** 2) * (sigma ** 2) * (fx ** 2 + fy ** 2))
    out = np.empty_like(a, dtype=np.float64)
    for c in range(a.shape[2]):
        out[..., c] = np.real(np.fft.ifft2(np.fft.fft2(a[..., c]) * k))
    return out


def level(img: np.ndarray, sigma_frac: float, strength: float) -> np.ndarray:
    sigma = max(img.shape[:2]) * sigma_frac
    low = circ_blur(img, sigma)
    return img - strength * (low - low.mean(axis=(0, 1)))


def cross_weight(h: int, w: int, width: float) -> np.ndarray:
    ys = np.arange(h)[:, None]
    xs = np.arange(w)[None, :]
    wy = np.exp(-((ys - h / 2) ** 2) / (2 * (width / 2) ** 2))
    wx = np.exp(-((xs - w / 2) ** 2) / (2 * (width / 2) ** 2))
    return np.maximum(wy, wx)[..., None]


def smooth_cross(img: np.ndarray, width: float) -> np.ndarray:
    wt = cross_weight(img.shape[0], img.shape[1], width)
    return img * (1 - wt) + circ_blur(img, width / 2) * wt


def fix_steps(img: np.ndarray, decay_frac: float, strip: int = 6) -> np.ndarray:
    """Cancel the tone jump across the centre lines with a smooth, exponentially fading ramp."""
    out = img.copy()
    for axis in (1, 0):  # 1 = vertical seam (columns), 0 = horizontal seam (rows)
        a = out if axis == 1 else out.transpose(1, 0, 2)
        h, w = a.shape[:2]
        c = w // 2
        d = a[:, c:c + strip].mean(axis=1) - a[:, c - strip:c].mean(axis=1)  # (h, 3) jump per row
        d = circ_blur(d[:, None, :], max(h * 0.04, 2.0))[:, 0, :]  # smooth along the seam, no per-row noise
        L = decay_frac * w
        x = np.arange(w)
        right = np.exp(-np.clip(x - c + 0.5, 0, None) / L) * (x >= c)
        left = np.exp(-np.clip(c - 0.5 - x, 0, None) / L) * (x < c)
        corr = (right + left)[None, :, None] * 0.5 * d[:, None, :]
        a = a + corr * np.where(x >= c, -1, 1)[None, :, None]
        out = a if axis == 1 else a.transpose(1, 0, 2)
    return out


def seam_scores(img: np.ndarray) -> dict:
    """Mean abs jump across a line, divided by the mean jump between ordinary neighbouring lines."""
    g = img.mean(axis=2)
    h, w = g.shape
    base_v = np.abs(np.diff(g, axis=1)).mean() + 1e-9
    base_h = np.abs(np.diff(g, axis=0)).mean() + 1e-9
    return {
        "centre vertical": float(np.abs(g[:, w // 2] - g[:, w // 2 - 1]).mean() / base_v),
        "centre horizontal": float(np.abs(g[h // 2] - g[h // 2 - 1]).mean() / base_h),
        "wrap left-right": float(np.abs(g[:, 0] - g[:, -1]).mean() / base_v),
        "wrap top-bottom": float(np.abs(g[0] - g[-1]).mean() / base_h),
    }


def report(tag: str, img: np.ndarray) -> None:
    print(tag + ": " + ", ".join(f"{k} {v:.2f}" for k, v in seam_scores(img).items()))


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("path")
    ap.add_argument("--level", type=float, default=0.0, help="optional global tone levelling strength (e.g. 0.5)")
    ap.add_argument("--no-steps", action="store_true", help="skip the jump cancelling at the centre cross")
    ap.add_argument("--decay", type=float, default=0.08, help="how far the ramp reaches, fraction of image size")
    ap.add_argument("--soften", action="store_true", help="also blur a narrow band at the cross (leaves a soft stripe)")
    ap.add_argument("--level-sigma", type=float, default=0.12, help="levelling scale as a fraction of image size")
    ap.add_argument("--cross-width", type=float, default=0.04, help="cross band width as a fraction of image size")
    a = ap.parse_args()

    src = Path(a.path)
    rgba = Image.open(src).convert("RGBA")
    alpha = np.array(rgba)[..., 3]
    img = np.array(rgba.convert("RGB"), dtype=np.float64)
    h, w = img.shape[:2]
    report("before", img)

    out = img.copy()
    if not a.no_steps:
        out = fix_steps(out, a.decay)
    if a.level > 0:
        out = level(out, a.level_sigma, a.level)
    if a.soften:
        out = smooth_cross(out, a.cross_width * max(h, w))
    out = np.clip(out, 0, 255)
    report("after ", out)

    res = Image.fromarray(out.astype(np.uint8), "RGB")
    if (alpha != 255).any():
        res = Image.merge("RGBA", (*res.split(), Image.fromarray(alpha)))
    dst = src.with_name(src.stem + "_fixed.png")
    res.save(dst)
    tile = Image.new(res.mode, (w * 2, h * 2))
    for i in range(2):
        for j in range(2):
            tile.paste(res, (i * w, j * h))
    tile.save(src.with_name(src.stem + "_fixed_tiled.png"))
    print(f"wrote {dst} and {dst.stem}_tiled.png (check the tiled preview for a grid pattern)")


if __name__ == "__main__":
    main()
