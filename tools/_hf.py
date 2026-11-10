"""Shared helpers for the asset generation tools (run on YOUR machine, not by the agents)."""
import os
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LOCAL = ROOT / "assets_local"

# Your private ZeroGPU Spaces (override with env vars if you rename them)
TEXTURE_SPACE = os.environ.get("TEXTURE_SPACE", "D1s0fy/game-texture-studio")
MESH_SPACE = os.environ.get("MESH_SPACE", "D1s0fy/trellis2-game-mesh")


def token() -> str:
    tok = os.environ.get("HF_TOKEN") or os.environ.get("HUGGING_FACE_HUB_TOKEN")
    if not tok:
        try:
            from huggingface_hub import get_token
            tok = get_token()
        except Exception:
            tok = None
    if not tok:
        sys.exit("No Hugging Face token. Run `hf auth login` or set HF_TOKEN (needed for the private Spaces).")
    return tok


QUOTA_EXIT = 75  # exit code meaning "ZeroGPU quota exhausted, try later"


def predict(c, *args, **kwargs):
    """c.predict that turns a ZeroGPU quota error into a clean exit (code 75)."""
    try:
        return c.predict(*args, **kwargs)
    except Exception as exc:
        msg = str(exc).lower()
        if "quota" in msg or "zerogpu" in msg and "exceeded" in msg:
            print(f"ZeroGPU quota exhausted: {exc}", file=sys.stderr)
            sys.exit(QUOTA_EXIT)
        raise


def client(space: str):
    from gradio_client import Client
    return Client(space, token=token(), httpx_kwargs={"timeout": 1200})
