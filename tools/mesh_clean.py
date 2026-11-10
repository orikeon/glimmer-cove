"""CPU-only mesh cleanup for generated GLBs (no GPU, no quota).

fill_holes() closes small real holes. UV seams are NOT holes: vertices are welded by position first,
so an edge that is only open because of a texture seam counts as closed.
Patches are triangle fans around the loop centre; the centre gets the average UV of the loop.
Large loops (missing panels) are left alone on purpose: a flat patch there would look worse than a gap.
"""
import numpy as np


def _boundary_loops(faces: np.ndarray, weld: np.ndarray) -> list[list[int]]:
    """Loops of welded vertex ids along real boundary edges (edges used by exactly one face)."""
    wf = weld[faces]
    he = np.stack([wf[:, [0, 1]], wf[:, [1, 2]], wf[:, [2, 0]]], axis=1).reshape(-1, 2)  # directed
    he = he[he[:, 0] != he[:, 1]]  # drop degenerate edges
    und = np.sort(he, axis=1)
    _, inv, cnt = np.unique(und, axis=0, return_inverse=True, return_counts=True)
    inv = inv.ravel()
    boundary = he[cnt[inv] == 1]
    nxt: dict[int, list[int]] = {}
    for a, b in boundary:
        nxt.setdefault(int(a), []).append(int(b))
    loops: list[list[int]] = []
    used: set[tuple[int, int]] = set()
    for a0, outs in list(nxt.items()):
        for b0 in outs:
            if (a0, b0) in used:
                continue
            loop, a, b = [a0], a0, b0
            used.add((a, b))
            ok = True
            while b != a0:
                loop.append(b)
                cands = [c for c in nxt.get(b, []) if (b, c) not in used]
                if not cands:  # open chain / non-manifold: give up on this loop
                    ok = False
                    break
                a, b = b, cands[0]
                used.add((a, b))
            if ok and len(loop) >= 3:
                loops.append(loop)
    return loops


def fill_holes(vertices: np.ndarray, faces: np.ndarray, uv: np.ndarray | None, max_loop: int = 64,
               max_size_frac: float = 0.25, decimals: int = 4):
    """Return (vertices, faces, uv, filled, skipped). A loop is filled if it has <= max_loop edges
    and its bounding-box diagonal is <= max_size_frac of the mesh's."""
    vertices = np.asarray(vertices, dtype=np.float64)
    faces = np.asarray(faces, dtype=np.int64)
    key = np.round(vertices, decimals)
    _, first, weld = np.unique(key, axis=0, return_index=True, return_inverse=True)
    weld = weld.ravel()
    diag = float(np.linalg.norm(vertices.max(0) - vertices.min(0))) or 1.0

    new_v, new_f, new_uv = [], [], []
    filled = skipped = 0
    base = len(vertices)
    for loop in _boundary_loops(faces, weld):
        orig = [int(first[w]) for w in loop]  # one real vertex per welded id
        pts = vertices[orig]
        size = float(np.linalg.norm(pts.max(0) - pts.min(0)))
        if len(loop) > max_loop or size > max_size_frac * diag:
            skipped += 1
            continue
        c = base + len(new_v)
        new_v.append(pts.mean(0))
        if uv is not None:
            new_uv.append(uv[orig].mean(0))
        n = len(loop)
        for i in range(n):  # boundary half-edge a->b came from a face, the patch uses b->a
            new_f.append([orig[(i + 1) % n], orig[i], c])
        filled += 1

    if new_v:
        vertices = np.vstack([vertices, np.array(new_v)])
        faces = np.vstack([faces, np.array(new_f, dtype=np.int64)])
        if uv is not None:
            uv = np.vstack([uv, np.array(new_uv)])
    return vertices, faces, uv, filled, skipped


def clean_glb(path, max_loop: int = 64) -> dict:
    """Clean a GLB in place (needs trimesh). Returns stats."""
    import trimesh

    scene = trimesh.load(str(path), force="scene")
    stats = {"filled": 0, "skipped": 0, "faces_before": 0, "faces_after": 0}
    for name, g in list(scene.geometry.items()):
        stats["faces_before"] += len(g.faces)
        g.update_faces(g.nondegenerate_faces())
        g.remove_unreferenced_vertices()
        uv = getattr(g.visual, "uv", None)
        v, f, uv2, filled, skipped = fill_holes(g.vertices, g.faces, uv, max_loop=max_loop)
        if filled:
            vis = g.visual
            if uv2 is not None and hasattr(vis, "material"):
                vis = trimesh.visual.TextureVisuals(uv=uv2, material=vis.material)
            scene.geometry[name] = trimesh.Trimesh(vertices=v, faces=f, visual=vis, process=False)
        stats["filled"] += filled
        stats["skipped"] += skipped
        stats["faces_after"] += len(scene.geometry[name].faces)
    scene.export(str(path), file_type="glb")
    return stats
