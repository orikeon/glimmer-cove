#!/usr/bin/env python3
"""
Roblox factory: Opus (creative director / planner) -> Sonnet (coder) -> Haiku (reviewer).

Usage:
    python orchestrate.py run              # plan (if needed) + build all pending tasks
    python orchestrate.py plan             # only Opus: GDD.md + tasks.json
    python orchestrate.py build            # only coder/reviewer loop over pending tasks
    python orchestrate.py polish           # Opus reads the result and adds polish tasks
    python orchestrate.py assets           # generate textures/meshes via your HF Spaces, list what to upload/pick
    --max-meshes N     (assets) at most N new meshes per run, default 8 (a mesh costs roughly 1-2 min of ZeroGPU time)
    python orchestrate.py import           # upload generated textures to Roblox through the Studio MCP server, write IDs
    --limit N --variant blend|inpaint --dry-run --base-url URL --port N   (import options; start with --limit 1)
    python orchestrate.py materials        # Studio's generate_material for every `material` in assets.json, IDs + Materials.luau written
    polish --brief "text" [--brief-only]   Opus adds quality tasks; with --brief-only ONLY tasks for that direction
    --limit N --dry-run --redo NAME...     (materials options; start with --limit 1)
    --redo NAME... [--rewrite ["what was wrong"]]   regenerate; --rewrite lets Opus rewrite those prompts first
    python orchestrate.py meshes           # Studio's generate_mesh for every mesh with source "studio" in assets.json, IDs + Meshes.luau written
    --limit N --dry-run --redo NAME... --adopt   (meshes options; --adopt converts planned `generate` meshes to `studio`)
    python orchestrate.py status           # show task table
    python orchestrate.py liveops [--days 14] [--brief "focus"]   # fetch Roblox analytics, planner writes LIVEOPS.md + new tasks
    python orchestrate.py ask "is it intended that X?" [--image shot.png ...]   # read-only advisor: GDD + DECISIONS.md + code -> verdict

Options:
    --brief "text"     optional hint for Opus (default: Opus invents everything)
    --max-tasks N      stop after N tasks in this run
    --no-escalate      do not hand failing tasks back to Opus
"""
import argparse
import functools
import http.server
import json
import re
import os
import subprocess
import sys
import threading
from pathlib import Path

ROOT = Path(__file__).parent.resolve()
PROMPTS = ROOT / "prompts"
TASKS_FILE = ROOT / "tasks.json"
GDD_FILE = ROOT / "GDD.md"
ASSETS_JSON = ROOT / "assets.json"
ASSETS_MD = ROOT / "ASSETS.md"
ASSETS_LUAU = ROOT / "src" / "shared" / "Assets.luau"
LOCAL = ROOT / "assets_local"

MODELS = {"planner": "opus", "coder": "sonnet", "reviewer": "haiku", "importer": "haiku", "materializer": "sonnet", "meshmaker": "sonnet", "sounder": "sonnet", "advisor": "opus"}
for _r in list(MODELS):  # override per role: MODEL_PLANNER="hoplite:claude-fable-5-2", MODEL_CODER=opus ...
    MODELS[_r] = os.environ.get("MODEL_" + _r.upper(), MODELS[_r])
MAX_ROUNDS = 3          # coder <-> reviewer rounds per task
MAX_DIFF_CHARS = 60_000

STUDIO_MCP = os.environ.get("STUDIO_MCP", "Roblox_Studio")  # name your Claude Code gave the Studio MCP server (`claude mcp list`)

TOOLS = {
    "planner": "Read,Write,Edit,Glob,Grep",
    "coder": "Read,Write,Edit,Glob,Grep,Bash(git status:*),Bash(git diff:*),Bash(git log:*),Bash(git rm:*),Bash(git mv:*)",
    "reviewer": "Read,Glob,Grep",
    "advisor": "Read,Glob,Grep",
    "importer": ",".join(f"mcp__{STUDIO_MCP}__{t}" for t in ("upload_image", "list_roblox_studios", "set_active_studio")),
    "materializer": ",".join(f"mcp__{STUDIO_MCP}__{t}" for t in (
        "generate_material", "execute_luau", "inspect_instance", "screen_capture", "list_roblox_studios", "set_active_studio")),
    "meshmaker": ",".join(f"mcp__{STUDIO_MCP}__{t}" for t in (
        "generate_mesh", "execute_luau", "inspect_instance", "screen_capture", "list_roblox_studios", "set_active_studio")),
    "sounder": ",".join(f"mcp__{STUDIO_MCP}__{t}" for t in (
        "search_asset", "execute_luau", "list_roblox_studios", "set_active_studio")),
}

total_cost = 0.0


# --------------------------------------------------------------------------- helpers
def claude(role: str, prompt: str, max_turns: int = 40, model: str | None = None) -> str:
    """Run one headless Claude Code call with the model/system prompt of `role`."""
    global total_cost
    use = model or MODELS[role]
    if use.startswith("hoplite:"):
        return hoplite_call(role, prompt, use.split(":", 1)[1])
    cmd = [
        "claude", "-p",
        "--model", use,
        "--output-format", "json",
        "--permission-mode", "acceptEdits",
        "--max-turns", str(max_turns),
        "--allowedTools", TOOLS[role],
        "--append-system-prompt", (PROMPTS / f"{role}.md").read_text(encoding="utf-8"),
    ]
    print(f"\n[{role}:{use}] working...", flush=True)
    proc = subprocess.run(cmd, input=prompt, cwd=ROOT, capture_output=True, text=True,
                          encoding="utf-8", errors="replace")
    if proc.returncode != 0 and not proc.stdout.strip():
        sys.exit(f"claude failed ({proc.returncode}):\n{proc.stderr}")
    try:
        data = json.loads(proc.stdout)
    except json.JSONDecodeError:
        sys.exit(f"cannot parse claude output:\n{proc.stdout[:2000]}\n{proc.stderr[:2000]}")
    if data.get("is_error"):
        sub, turns = data.get("subtype"), data.get("num_turns")
        if sub == "error_max_turns":
            sys.exit(f"claude error: [{role}] hit max_turns={max_turns} after {turns} turns "
                     f"(raise the task's \"max_turns\" field or split the task)")
        sys.exit(f"claude error ({sub}, {turns} turns): {data.get('result')}")
    cost = data.get("total_cost_usd") or 0.0
    total_cost += cost
    print(f"[{role}] done (${cost:.3f}, total ${total_cost:.3f})", flush=True)
    return data.get("result", "")


def hoplite_call(role: str, prompt: str, model: str) -> str:
    """Run a role in a Hoplite cloud thread: push -> thread -> PR -> merge -> pull. File-producing roles only."""
    sys.path.insert(0, str(ROOT / "tools"))
    import hoplite_runner
    print(f"\n[{role}:hoplite/{model}] working...", flush=True)
    subprocess.run(["git", "add", "-A"], cwd=ROOT, check=False)
    subprocess.run(["git", "-c", "user.name=roblox-factory", "-c", "user.email=factory@local",
                    "commit", "-qm", f"wip before {role}"], cwd=ROOT, check=False)
    if subprocess.run(["git", "push", "-q"], cwd=ROOT).returncode != 0:
        sys.exit("git push failed: Hoplite works from the GitHub repo (set up `origin` first)")
    full = (PROMPTS / f"{role}.md").read_text(encoding="utf-8") + "\n\n---\n" + prompt
    msg = hoplite_runner.run_prompt(full, model, title=f"{role}", merge=True)
    if subprocess.run(["git", "pull", "-q", "--ff-only"], cwd=ROOT).returncode != 0:
        sys.exit("git pull failed after Hoplite merge")
    return msg


def git(*args: str, check: bool = True) -> str:
    p = subprocess.run(
        ["git", "-c", "user.name=roblox-factory", "-c", "user.email=factory@local", *args],
        cwd=ROOT, capture_output=True, text=True, encoding="utf-8", errors="replace",
    )
    if check and p.returncode != 0:
        sys.exit(f"git {' '.join(args)} failed:\n{p.stderr}")
    return p.stdout


def push(enabled: bool = True) -> None:
    """Push to `origin` if configured. Never stops the build: failures are only printed."""
    if not enabled or not git("remote", check=False).strip():
        return
    try:
        p = subprocess.run(
            ["git", "push", "origin", "HEAD"], cwd=ROOT, capture_output=True, text=True,
            encoding="utf-8", errors="replace", timeout=120,
            env={**os.environ, "GIT_TERMINAL_PROMPT": "0"},
        )
    except subprocess.TimeoutExpired:
        print("[push] timed out (will retry after the next task)")
        return
    if p.returncode == 0:
        print("[push] ok")
    else:
        print(f"[push] failed, commits stay local; push manually later:\n{(p.stderr or p.stdout).strip()[:600]}")


def ensure_git() -> None:
    if not (ROOT / ".git").exists():
        git("init", "-q")
        git("add", "-A")
        git("commit", "-q", "-m", "chore: initial scaffold", check=False)


def load_tasks() -> list[dict]:
    if not TASKS_FILE.exists():
        return []
    data = json.loads(TASKS_FILE.read_text(encoding="utf-8"))
    return data["tasks"] if isinstance(data, dict) else data


def save_tasks(tasks: list[dict]) -> None:
    TASKS_FILE.write_text(json.dumps({"tasks": tasks}, ensure_ascii=False, indent=2), encoding="utf-8")


def extract_json(text: str) -> dict | None:
    m = re.search(r"\{.*\}", text, re.S)
    if not m:
        return None
    try:
        return json.loads(m.group(0))
    except json.JSONDecodeError:
        return None


def print_status() -> None:
    tasks = load_tasks()
    if not tasks:
        print("no tasks yet")
        return
    for t in tasks:
        print(f"[{t.get('status', 'pending'):>9}] {t['id']}  {t['title']}")


# --------------------------------------------------------------------------- stages
def stage_plan(brief: str) -> None:
    prompt = (
        "MODE: PLAN\n"
        "Create GDD.md and tasks.json in the project root as described in your instructions.\n"
        + (f"Creative brief from the human: {brief}\n" if brief else
           "The human gave no brief: invent the game yourself. Make it distinctive and fun.\n")
    )
    claude("planner", prompt, max_turns=30)
    tasks = load_tasks()
    if not tasks:
        sys.exit("planner did not produce tasks.json")
    for t in tasks:
        t.setdefault("status", "pending")
    save_tasks(tasks)
    git("add", "-A")
    git("commit", "-q", "-m", "docs: GDD and task plan (opus)", check=False)
    print(f"\nplan ready: {len(tasks)} tasks")


def stage_polish(brief: str = "", brief_only: bool = False) -> None:
    prompt = (
        "MODE: POLISH\n"
        "Read GDD.md, tasks.json and the code under src/. Judge the game as a player would: "
        "is the core loop fun, is feedback juicy (sounds, tweens, particles, UI), is progression paced well? "
        "Append 5-10 NEW tasks (status 'pending', ids continuing the numbering) that raise the quality bar. "
        "Do not touch existing tasks."
    )
    if brief and brief_only:
        prompt = (
            "MODE: POLISH\n"
            "Read GDD.md, assets.json, tasks.json and the code under src/. Append ONLY the new tasks (status 'pending', ids continuing "
            "the numbering) and assets.json entries needed to deliver the direction below. Do NOT add any other polish or improvement "
            "tasks, even good ideas. Keep it minimal (usually 2-6 tasks). Do not touch existing tasks.\n"
            f"\nDIRECTION FROM THE USER:\n{brief}\n"
        )
    elif brief:
        prompt += f"\nMANDATORY EXTRA DIRECTION FROM THE USER (cover it with tasks and assets.json entries):\n{brief}\n"
    claude("planner", prompt, max_turns=30)
    git("add", "-A")
    git("commit", "-q", "-m", "docs: polish tasks (opus)", check=False)


def run_task_cloud(task: dict, model: str, escalate: bool) -> bool:
    """Coder in a Hoplite sandbox (PR branch), reviewer locally on the PR diff, merge on LGTM."""
    sys.path.insert(0, str(ROOT / "tools"))
    import hoplite_runner as H
    git("add", "-A")
    git("commit", "-q", "-m", "wip before cloud task", check=False)
    if subprocess.run(["git", "push", "-q"], cwd=ROOT).returncode != 0:
        sys.exit("git push failed: Hoplite works from the GitHub repo (set up `origin`)")
    base = git("rev-parse", "HEAD").strip()
    prompt = (
        (PROMPTS / "coder.md").read_text(encoding="utf-8") + "\n\n---\n"
        f"TASK {task['id']}: {task['title']}\n\n{task['description']}\n\n"
        f"Files to touch: {', '.join(task.get('files', [])) or 'your call'}\n"
        "Acceptance criteria:\n- " + "\n- ".join(task.get("acceptance", [])) + "\n"
        "\nCommit your work on the thread branch. Do not edit tasks.json, GDD.md or prompts/.\n"
    )
    title = f"{task['id']}: {task['title']}"
    print(f"\n=== {task['id']} {task['title']}  [cloud coder {model}]")
    tid = H.start_thread(prompt, model, title=title)
    r = H.wait(tid)
    if r["status"] != "completed":
        print(f"[cloud] run {r['status']}"); return False
    pr = H.open_pr(tid, title)
    for rnd in range(1, MAX_ROUNDS + 1):
        git("fetch", "-q", "origin", pr["headRef"])
        head = git("rev-parse", "FETCH_HEAD").strip()
        diff = git("diff", f"{base}...{head}")
        if not diff.strip():
            feedback = "You made no changes. Implement the task and commit."
        else:
            review_prompt = (
                f"Review this diff for TASK {task['id']}: {task['title']}\n\n"
                f"Acceptance criteria:\n- " + "\n- ".join(task.get("acceptance", [])) + "\n\n"
                f"DIFF:\n{diff[:MAX_DIFF_CHARS]}\n"
            )
            verdict = extract_json(claude("reviewer", review_prompt, max_turns=15))
            if verdict and verdict.get("verdict") == "LGTM":
                res = H.merge_pr(tid, pr, head)
                if not (res.get("merged") or res.get("queued")):
                    print("[cloud] merge failed:", res); return False
                git("pull", "-q", "--ff-only")
                print(f"[ok] {task['id']} approved and merged")
                return True
            issues = (verdict or {}).get("issues") or ["Reviewer output was unparseable; re-check the task."]
            feedback = "\n".join(f"- {i}" for i in issues)
            print(f"[review] changes requested:\n{feedback}")
        if rnd == MAX_ROUNDS:
            break
        r = H.follow_up(tid, "REVIEWER FEEDBACK (fix all of it, commit on the same branch):\n" + feedback)
        if r["status"] != "completed":
            return False
    print(f"[cloud] {task['id']} not approved after {MAX_ROUNDS} rounds; PR left open: {pr['url']}")
    return False


def run_task(task: dict, escalate: bool) -> bool:
    if MODELS["coder"].startswith("hoplite:"):
        return run_task_cloud(task, MODELS["coder"].split(":", 1)[1], escalate)
    feedback = ""
    for rnd in range(1, MAX_ROUNDS + 1):
        print(f"\n=== {task['id']} {task['title']}  (round {rnd}/{MAX_ROUNDS})")
        coder_prompt = (
            f"TASK {task['id']}: {task['title']}\n\n{task['description']}\n\n"
            f"Files to touch: {', '.join(task.get('files', [])) or 'your call'}\n"
            f"Acceptance criteria:\n- " + "\n- ".join(task.get("acceptance", [])) + "\n"
        )
        if feedback:
            coder_prompt += f"\nREVIEWER FEEDBACK FROM THE PREVIOUS ROUND (fix all of it):\n{feedback}\n"
        claude("coder", coder_prompt, max_turns=int(task.get("max_turns", 40)))

        git("add", "-A")
        diff = git("diff", "--cached")
        if not diff.strip():
            feedback = "You made no changes. Implement the task."
            continue

        review_prompt = (
            f"Review the staged diff for TASK {task['id']}: {task['title']}\n\n"
            f"Acceptance criteria:\n- " + "\n- ".join(task.get("acceptance", [])) + "\n\n"
            f"DIFF:\n{diff[:MAX_DIFF_CHARS]}\n"
        )
        verdict = extract_json(claude("reviewer", review_prompt, max_turns=15))
        if verdict and verdict.get("verdict") == "LGTM":
            git("commit", "-q", "-m", f"feat({task['id']}): {task['title']}")
            print(f"[ok] {task['id']} approved")
            return True
        issues = (verdict or {}).get("issues") or ["Reviewer output was unparseable; re-check the task."]
        feedback = "\n".join(f"- {i}" for i in issues)
        print(f"[review] changes requested:\n{feedback}")

    if escalate:
        print(f"[escalate] {task['id']} -> opus")
        claude(
            "planner",
            "MODE: UNBLOCK\n"
            f"Task {task['id']} ({task['title']}) failed {MAX_ROUNDS} coder/reviewer rounds.\n"
            f"Description: {task['description']}\n"
            f"Latest reviewer issues:\n{feedback}\n"
            "Fix the code in src/ yourself so the task's acceptance criteria are met. Keep the change minimal.",
            max_turns=30,
            model=os.environ.get("MODEL_UNBLOCK", "opus"),
        )
        git("add", "-A")
        git("commit", "-q", "-m", f"fix({task['id']}): opus escalation", check=False)
        return True
    return False


def stage_build(max_tasks: int | None, escalate: bool, auto_push: bool = True, allow_dirty: bool = False) -> None:
    ensure_git()
    if not allow_dirty:
        # Every round does `git add -A`, so stray files would land in the task diff and the reviewer rejects the task.
        dirty = [ln for ln in git("status", "--porcelain").splitlines() if ln[3:].strip() != "tasks.json"]
        if dirty:
            sys.exit("Uncommitted changes would be swept into the next task's diff:\n  " + "\n  ".join(dirty[:20])
                     + ("\n  ..." if len(dirty) > 20 else "")
                     + "\nCommit them first (git add -A && git commit -m \"chore: tooling\" && git push), "
                       "or `git restore` / `git clean` them, or pass --allow-dirty.")
    done_this_run = 0
    while True:
        tasks = load_tasks()
        pending = [t for t in tasks if t.get("status", "pending") == "pending"]
        if not pending or (max_tasks is not None and done_this_run >= max_tasks):
            break
        task = pending[0]
        ok = run_task(task, escalate)
        task["status"] = "done" if ok else "blocked"
        save_tasks(tasks)
        git("add", "-A")
        git("commit", "-q", "-m", f"chore: task {task['id']} -> {task['status']}", check=False)
        push(auto_push)
        done_this_run += 1
    print_status()
    print(f"\ntotal cost this run: ${total_cost:.2f}")



def load_assets() -> list[dict]:
    if not ASSETS_JSON.exists():
        return []
    data = json.loads(ASSETS_JSON.read_text(encoding="utf-8"))
    return data["assets"] if isinstance(data, dict) else data


def render_assets_md(assets: list[dict]) -> None:
    rows = ["# Asset manifest (generated from assets.json, do not edit)", "",
            "| name | kind | source | spec | prompt / search | fallback |", "|---|---|---|---|---|---|"]
    for a in assets:
        how = a.get("prompt") or "; ".join(a.get("search", []))
        rows.append(f"| {a['name']} | {a['kind']} | {a.get('source', '')} | {a.get('spec', '')} | {how} | {a.get('fallback', '')} |")
    ASSETS_MD.write_text("\n".join(rows) + "\n", encoding="utf-8")


def stage_assets(max_meshes: int = 8) -> None:
    assets = load_assets()
    if not assets:
        sys.exit("no assets.json yet (run `plan` first)")
    render_assets_md(assets)
    tools = ROOT / "tools"
    meshes_done = 0
    for a in assets:
        if a.get("source") != "generate":
            continue
        name, kind = a["name"], a["kind"]
        if kind == "texture":
            out = LOCAL / "textures" / f"{name}.png"
            cmd = [sys.executable, str(tools / "gen_texture.py"), name, a["prompt"],
                   "--size", str(a.get("size", 1024)), "--normal", "--seamless", "both"]
        elif kind == "mesh":
            out = LOCAL / "meshes" / f"{name}.glb"
            cmd = [sys.executable, str(tools / "gen_mesh.py"), name, a["prompt"],
                   "--faces", str(a.get("faces", 8000))]
        else:
            continue
        if out.exists():
            continue
        if kind == "mesh" and meshes_done >= max_meshes:
            print(f"[assets] mesh limit ({max_meshes}) reached, skipping '{name}'. Rerun later (daily ZeroGPU quota).")
            continue
        print(f"\n[assets] generating {kind} '{name}'", flush=True)
        rc = subprocess.run(cmd, cwd=ROOT, env={**os.environ, "PYTHONUTF8": "1"}).returncode
        if rc == 75:
            print("[assets] ZeroGPU quota exhausted: stopping. Rerun `assets` later, finished files are kept.")
            break
        if rc != 0:
            print(f"[assets] FAILED: {name} (rerun `assets` to retry)")
        elif kind == "mesh":
            meshes_done += 1

    lua = ASSETS_LUAU.read_text(encoding="utf-8") if ASSETS_LUAU.exists() else ""
    todo_up, todo_pick = [], []
    for a in assets:
        if f'["{a["name"]}"]' in lua:
            continue
        if a.get("source") == "generate":
            f = LOCAL / ("textures" if a["kind"] == "texture" else "meshes")
            f = f / (a["name"] + (".png" if a["kind"] == "texture" else ".glb"))
            if f.exists():
                todo_up.append((a["name"], f))
        else:
            todo_pick.append(a)
    print("\n=== Upload to Roblox (Studio -> Asset Manager -> Import), then `python tools/set_id.py <name> <id>`")
    for name, f in todo_up:
        print(f"  {name}: {f}")
    print("\n=== Pick from Creator Store (free; meshes/images/sounds from anyone, nothing with scripts)")
    for a in todo_pick:
        print(f"  {a['name']} [{a['kind']}]: {' | '.join(a.get('search', []))}")


MATERIALS_JSON = ROOT / "materials.json"
MATERIALS_LUAU = ROOT / "src" / "shared" / "Materials.luau"
MAP_KEYS = {"ColorMap": "color", "NormalMap": "normal", "RoughnessMap": "roughness", "MetalnessMap": "metalness"}


def _enum_tail(v: object) -> str:
    return str(v).split(".")[-1]


def write_materials_luau(mats: dict) -> None:
    rows = []
    for name, m in sorted(mats.items()):
        rows.append(f'\t["{name}"] = {{ Base = "{m["Base"]}", StudsPerTile = {m["StudsPerTile"]}, Pattern = "{m["Pattern"]}" }},')
    MATERIALS_LUAU.parent.mkdir(parents=True, exist_ok=True)
    MATERIALS_LUAU.write_text(
        "--!strict\n-- GENERATED by `python orchestrate.py materials`. Do not edit.\n"
        "-- Map IDs live in Assets.luau under <name>_color / _normal / _roughness / _metalness.\n"
        "local Materials: {[string]: {Base: string, StudsPerTile: number, Pattern: string}} = {\n"
        + "\n".join(rows) + "\n}\n\nreturn Materials\n", encoding="utf-8")


def stage_materials(limit: int | None, dry_run: bool, redo: list[str] | None = None, rewrite: str | None = None) -> None:
    """Generate MaterialVariants with Studio's `generate_material` and record their map IDs in the project."""
    sys.path.insert(0, str(ROOT / "tools"))
    from set_id import set_one  # noqa: E402

    if rewrite is not None and redo and not dry_run:
        names = ", ".join(redo)
        why = f" The user's complaint: {rewrite}" if rewrite.strip() else ""
        claude(
            "planner",
            "MODE: REWRITE ASSET PROMPTS\n"
            f"In assets.json rewrite ONLY the `prompt` field (and `base` if the surface type calls for another Enum.Material) of these `material` entries: {names}.\n"
            "The previous generations looked like tiles/mosaic instead of natural surfaces. Follow the material rules in prompts/planner.md "
            f"(continuous natural noise-like surface, explicit negatives, colour carried by palette not pattern).{why}\n"
            "Change nothing else in the file; keep it valid JSON.",
            max_turns=10,
        )
    lua = ASSETS_LUAU.read_text(encoding="utf-8") if ASSETS_LUAU.exists() else ""
    redo_set = set(redo or [])
    todo = [a for a in load_assets()
            if a.get("kind") == "material" and (a["name"] in redo_set or f'["{a["name"]}_color"]' not in lua)]
    missing = redo_set - {a["name"] for a in todo}
    if missing:
        print(f"[materials] --redo names not found as `material` in assets.json: {', '.join(sorted(missing))}")
    if limit:
        todo = todo[:limit]
    if not todo:
        print("[materials] nothing to generate (no `material` entries without IDs in assets.json)")
        return
    lines = [f"- name: {a['name']}\n  base: {a.get('base', 'Ground')}\n  prompt: {a['prompt']}" for a in todo]
    prompt = "Generate these materials.\n\n" + "\n".join(lines) + "\n"
    if dry_run:
        print(f"[materials] dry run, MCP server '{STUDIO_MCP}'. Prompt:\n{prompt}")
        return
    data = extract_json(claude("materializer", prompt, max_turns=40))
    if not data or not isinstance(data.get("materials"), dict):
        sys.exit("[materials] no usable JSON. Is Studio open with 'Enable Studio as MCP server' on "
                 f"and is the server named '{STUDIO_MCP}' in `claude mcp list`?")
    mats = json.loads(MATERIALS_JSON.read_text(encoding="utf-8")) if MATERIALS_JSON.exists() else {}
    known = {a["name"] for a in todo}
    done = 0
    for name, m in data["materials"].items():
        color = re.sub(r"\D", "", str(m.get("ColorMap", "")))
        if name not in known or not color:
            print(f"[materials] skipped {name!r}: unexpected name or no ColorMap")
            continue
        for key, suffix in MAP_KEYS.items():
            digits = re.sub(r"\D", "", str(m.get(key, "")))
            if digits:
                set_one(f"{name}_{suffix}", digits)
        mats[name] = {"Base": _enum_tail(m.get("BaseMaterial", "Ground")),
                      "StudsPerTile": int(float(m.get("StudsPerTile", 10) or 10)),
                      "Pattern": _enum_tail(m.get("MaterialPattern", "Organic"))}
        print(f"[materials] {name}: {m.get('note', '')}")
        cands = [{k: re.sub(r"\D", "", str(c.get(k, ""))) for k in ("ColorMap", "NormalMap", "RoughnessMap", "MetalnessMap")}
                 | {"Index": int(c.get("Index", i))}
                 for i, c in enumerate(m.get("Candidates") or []) if isinstance(c, dict) and re.sub(r"\D", "", str(c.get("ColorMap", "")))]
        if cands:
            store = json.loads(CANDIDATES_JSON.read_text(encoding="utf-8")) if CANDIDATES_JSON.exists() else {}
            store[name] = cands
            CANDIDATES_JSON.write_text(json.dumps(store, indent=2), encoding="utf-8")
            print(f"[materials] {name}: {len(cands)} candidate(s) saved. Compare: python orchestrate.py materials --pick {name}")
        done += 1
    for name, why in (data.get("errors") or {}).items():
        print(f"[materials] failed {name}: {why}")
    MATERIALS_JSON.write_text(json.dumps(mats, indent=2), encoding="utf-8")
    write_materials_luau(mats)
    print(f"[materials] {done}/{len(todo)} done. Materials.luau updated. Check one in Studio before running the rest.")


CANDIDATES_JSON = ROOT / "materials_candidates.json"


def stage_pick(items: list[str]) -> None:
    """`--pick NAME` writes a Studio snippet that lays the saved candidates side by side; `--pick NAME=N` records candidate N."""
    sys.path.insert(0, str(ROOT / "tools"))
    from set_id import set_one  # noqa: E402

    store = json.loads(CANDIDATES_JSON.read_text(encoding="utf-8")) if CANDIDATES_JSON.exists() else {}
    mats = json.loads(MATERIALS_JSON.read_text(encoding="utf-8")) if MATERIALS_JSON.exists() else {}
    for item in items:
        name, _, n = item.partition("=")
        cands = store.get(name)
        if not cands:
            print(f"[pick] no saved candidates for {name!r}: run `materials --redo {name}` first (candidates are saved from now on)")
            continue
        if n:
            hit = next((c for c in cands if str(c["Index"]) == n.strip()), None)
            if not hit:
                print(f"[pick] {name}: no candidate {n}; have {[c['Index'] for c in cands]}")
                continue
            for key, suffix in MAP_KEYS.items():
                if hit.get(key):
                    set_one(f"{name}_{suffix}", hit[key])
            print(f"[pick] {name}: candidate {n} recorded. Re-run tools/bake_materials.luau in Studio and save the place.")
            continue
        m = mats.get(name, {})
        rows = ",\n".join(
            "\t{ index = %d, color = %s, normal = %s, rough = %s, metal = %s }" % (
                c["Index"], *[f'"rbxassetid://{c[k]}"' if c.get(k) else "nil" for k in ("ColorMap", "NormalMap", "RoughnessMap", "MetalnessMap")])
            for c in cands)
        lua = f"""-- Paste into the Studio Command Bar (edit mode). Lays out every candidate of {name} as a 30x30 slab.
-- Look at Workspace.MaterialPreview (select it, press F), pick the best, then: python orchestrate.py materials --pick {name}=<index>
-- Afterwards delete Workspace.MaterialPreview and the preview_* variants in MaterialService.
local MS = game:GetService("MaterialService")
local folder = workspace:FindFirstChild("MaterialPreview") or Instance.new("Folder")
folder.Name = "MaterialPreview"
folder.Parent = workspace
local base = Enum.Material.{m.get('Base', 'Ground')}
local cands = {{
{rows}
}}
for i, c in cands do
	local v = Instance.new("MaterialVariant")
	v.Name = "preview_{name}_" .. c.index
	v.BaseMaterial = base
	v.StudsPerTile = {m.get('StudsPerTile', 10)}
	v.MaterialPattern = Enum.MaterialPattern.{m.get('Pattern', 'Organic')}
	if c.color then v.ColorMap = c.color end
	if c.normal then v.NormalMap = c.normal end
	if c.rough then v.RoughnessMap = c.rough end
	if c.metal then v.MetalnessMap = c.metal end
	v.Parent = MS
	local p = Instance.new("Part")
	p.Name = "{name}_" .. c.index
	p.Anchored = true
	p.Size = Vector3.new(30, 1, 30)
	p.Position = Vector3.new((i - 1) * 34, 30, 0)
	p.Material = base
	p.MaterialVariant = v.Name
	p.Parent = folder
end
print("MaterialPreview: " .. #cands .. " slab(s) for {name}")
"""
        out = ROOT / "tools" / f"preview_{name}.luau"
        out.write_text(lua, encoding="utf-8")
        print(f"[pick] {out.relative_to(ROOT).as_posix()} written: paste it into the Studio Command Bar, compare, then --pick {name}=<index>")


MESHES_JSON = ROOT / "meshes.json"
MESHES_LUAU = ROOT / "src" / "shared" / "Meshes.luau"


def _num(v: object) -> str:
    return f"{float(v):.5g}"


def _safe(name: str) -> str:
    return re.sub(r"[^A-Za-z0-9_]", "_", str(name))


def write_meshes_luau(meshes: dict) -> None:
    out = ["--!strict",
           "-- GENERATED by `python orchestrate.py meshes`. Do not edit.",
           "-- Asset IDs live in Assets.luau under <Key>_mesh / <Key>_texture. Part CFrame is relative to the model pivot.",
           "export type MeshPartInfo = { Name: string, Key: string, Size: Vector3, CFrame: CFrame }",
           "export type MeshInfo = { BoundingBox: Vector3, Parts: {MeshPartInfo} }",
           "local Meshes: {[string]: MeshInfo} = {"]
    for name, m in sorted(meshes.items()):
        bb = ", ".join(_num(x) for x in m["BoundingBox"])
        out.append(f'\t["{name}"] = {{\n\t\tBoundingBox = Vector3.new({bb}),\n\t\tParts = {{')
        for part in m["parts"]:
            size = ", ".join(_num(x) for x in part["Size"])
            cf = ", ".join(_num(x) for x in part["CFrame"])
            out.append(f'\t\t\t{{ Name = "{part["name"]}", Key = "{part["key"]}", Size = Vector3.new({size}), CFrame = CFrame.new({cf}) }},')
        out.append("\t\t},\n\t},")
    out += ["}", "", "return Meshes", ""]
    MESHES_LUAU.parent.mkdir(parents=True, exist_ok=True)
    MESHES_LUAU.write_text("\n".join(out), encoding="utf-8")


MESH_CANDIDATES_JSON = ROOT / "meshes_candidates.json"


def _clean_parts(raw_parts: object) -> list[dict] | None:
    """Validate one candidate's parts from the agent's JSON; None when anything is incomplete."""
    parts = []
    for pt in raw_parts if isinstance(raw_parts, list) else []:
        if not isinstance(pt, dict):
            return None
        mesh_id = re.sub(r"\D", "", str(pt.get("MeshId", "")))
        if not mesh_id or len(pt.get("CFrame", [])) != 12 or len(pt.get("Size", [])) != 3:
            return None
        entry = {"name": _safe(pt.get("name", "part")), "MeshId": mesh_id,
                 "TextureID": re.sub(r"\D", "", str(pt.get("TextureID", ""))),
                 "Size": pt["Size"], "CFrame": pt["CFrame"]}
        if isinstance(pt.get("triangles"), (int, float)):
            entry["triangles"] = int(pt["triangles"])
        parts.append(entry)
    return parts or None


def _record_mesh(name: str, cand: dict, meshes_known: dict) -> None:
    """Write one candidate as THE mesh `name`: IDs into Assets.luau, geometry into meshes.json."""
    sys.path.insert(0, str(ROOT / "tools"))
    from set_id import set_one  # noqa: E402

    for pt in cand["parts"]:
        pt["key"] = f"{name}__{pt['name']}"
        set_one(f"{pt['key']}_mesh", pt["MeshId"])
        if pt["TextureID"]:
            set_one(f"{pt['key']}_texture", pt["TextureID"])
    meshes_known[name] = {"BoundingBox": cand["BoundingBox"], "parts": [
        {k: v for k, v in pt.items() if k not in ("MeshId", "TextureID", "triangles")} for pt in cand["parts"]]}


def stage_mesh_pick(items: list[str]) -> None:
    """`--pick NAME` writes a Studio snippet laying the saved candidates side by side; `--pick NAME=N` records candidate N."""
    store = json.loads(MESH_CANDIDATES_JSON.read_text(encoding="utf-8")) if MESH_CANDIDATES_JSON.exists() else {}
    meshes_known = json.loads(MESHES_JSON.read_text(encoding="utf-8")) if MESHES_JSON.exists() else {}
    changed = False
    for item in items:
        name, _, n = item.partition("=")
        cands = store.get(name)
        if not cands:
            print(f"[pick] no saved candidates for {name!r}: run `meshes --redo {name}` first")
            continue
        if n:
            hit = next((c for c in cands if str(c["Index"]) == n.strip()), None)
            if not hit:
                print(f"[pick] {name}: no candidate {n}; have {[c['Index'] for c in cands]}")
                continue
            _record_mesh(name, json.loads(json.dumps(hit)), meshes_known)
            changed = True
            print(f"[pick] {name}: candidate {n} recorded ({hit.get('note', '')}).")
            continue
        rows = []
        for c in cands:
            part_rows = ",\n".join(
                '\t\t{ mesh = "rbxassetid://%s", tex = %s, size = Vector3.new(%s), cf = CFrame.new(%s) }' % (
                    pt["MeshId"], f'"rbxassetid://{pt["TextureID"]}"' if pt.get("TextureID") else "nil",
                    ", ".join(_num(x) for x in pt["Size"]), ", ".join(_num(x) for x in pt["CFrame"]))
                for pt in c["parts"])
            rows.append("\t{ index = %d, parts = {\n%s\n\t} }" % (c["Index"], part_rows))
        rows_joined = ",\n".join(rows)
        lua = f"""-- Paste into the Studio Command Bar (edit mode). Lays out every candidate of {name} in a row at Y = 10.
-- Look at Workspace.MeshPreview (select it, press F), pick the best, then: python orchestrate.py meshes --pick {name}=<index>
-- Afterwards delete Workspace.MeshPreview.
local AssetService = game:GetService("AssetService")
local folder = workspace:FindFirstChild("MeshPreview") or Instance.new("Folder")
folder.Name = "MeshPreview"
folder.Parent = workspace
local cands = {{
{rows_joined}
}}
for i, c in cands do
	local model = Instance.new("Model")
	model.Name = "{name}_" .. c.index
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
print("MeshPreview: " .. #cands .. " candidate(s) of {name}")
"""
        out = ROOT / "tools" / f"preview_mesh_{name}.luau"
        out.write_text(lua, encoding="utf-8")
        print(f"[pick] {out.relative_to(ROOT).as_posix()} written ({len(cands)} candidates; the agent preferred #{store.get('_pick', {}).get(name, '?')}). "
              f"Paste it into the Studio Command Bar, compare, then --pick {name}=<index>")
    if changed:
        MESHES_JSON.write_text(json.dumps(meshes_known, indent=2), encoding="utf-8")
        write_meshes_luau(meshes_known)
        print("[pick] Meshes.luau updated.")


def stage_meshes(limit: int | None, dry_run: bool, redo: list[str] | None = None, adopt: bool = False) -> None:
    """Generate meshes with Studio's `generate_mesh` and record part IDs/offsets in the project."""
    sys.path.insert(0, str(ROOT / "tools"))
    from set_id import set_one  # noqa: E402

    if adopt:  # switch planned meshes from our TRELLIS pipeline (`generate`) to Studio's generate_mesh (`studio`)
        raw = json.loads(ASSETS_JSON.read_text(encoding="utf-8"))
        items = raw["assets"] if isinstance(raw, dict) else raw
        names = [a["name"] for a in items if a.get("kind") == "mesh" and a.get("source") == "generate"]
        print(f"[meshes] adopting {len(names)} mesh(es) as source=studio: {', '.join(names) or '-'}")
        if names and not dry_run:
            for a in items:
                if a["name"] in names:
                    a["source"] = "studio"
            ASSETS_JSON.write_text(json.dumps(raw, ensure_ascii=False, indent=2), encoding="utf-8")
            render_assets_md(load_assets())
    meshes_known = json.loads(MESHES_JSON.read_text(encoding="utf-8")) if MESHES_JSON.exists() else {}
    redo_set = set(redo or [])
    todo = [a for a in (load_assets() if not (adopt and dry_run) else
                        [{**a, "source": "studio"} if a.get("kind") == "mesh" and a.get("source") == "generate" else a
                         for a in load_assets()])
            if a.get("kind") == "mesh" and a.get("source") == "studio"
            and (a["name"] in redo_set if redo_set else a["name"] not in meshes_known)]
    missing = redo_set - {a["name"] for a in todo}
    if missing:
        print(f"[meshes] --redo names not found as `studio` meshes in assets.json: {', '.join(sorted(missing))}")
    if limit:
        todo = todo[:limit]
    if not todo:
        print('[meshes] nothing to generate (no mesh with "source": "studio" lacking data in assets.json)')
        return
    lines = [f"- name: {a['name']}\n  variants: {int(a.get('variants', 2))}\n  prompt: {a['prompt']}\n  intended size in studs: {a.get('spec', 'n/a')}" for a in todo]
    prompt = "Generate these meshes.\n\n" + "\n".join(lines) + "\n"
    if dry_run:
        print(f"[meshes] dry run, MCP server '{STUDIO_MCP}'. Prompt:\n{prompt}")
        return
    data = extract_json(claude("meshmaker", prompt, max_turns=max(40, 30 * len(todo))))
    if not data or not isinstance(data.get("meshes"), dict):
        sys.exit("[meshes] no usable JSON. Is Studio open with 'Enable Studio as MCP server' on "
                 f"and is the server named '{STUDIO_MCP}' in `claude mcp list`?")
    known = {a["name"] for a in todo}
    store = json.loads(MESH_CANDIDATES_JSON.read_text(encoding="utf-8")) if MESH_CANDIDATES_JSON.exists() else {}
    picks: dict = store.get("_pick", {})
    done = 0
    for name, m in data["meshes"].items():
        cands = []
        for i, c in enumerate(m.get("candidates") or []):
            parts = _clean_parts(c.get("parts")) if isinstance(c, dict) else None
            if parts and len(c.get("BoundingBox", [])) == 3:
                cands.append({"Index": int(c.get("Index", i)), "BoundingBox": c["BoundingBox"],
                              "note": str(c.get("note", "")), "parts": parts})
        if name not in known or not cands:
            print(f"[meshes] skipped {name!r}: unexpected name or no complete candidate")
            continue
        pick = next((c for c in cands if str(c["Index"]) == str(m.get("Pick"))), cands[0])
        store[name] = cands
        picks[name] = pick["Index"]
        _record_mesh(name, json.loads(json.dumps(pick)), meshes_known)
        print(f"[meshes] {name}: {len(cands)} candidate(s), recorded #{pick['Index']} ({len(pick['parts'])} part(s)). {pick['note']}")
        budget = next((int(a.get("budget", 0)) for a in todo if a["name"] == name), 0)
        for c in cands:
            tri = sum(pt.get("triangles", 0) for pt in c["parts"])
            flag = f"  OVER budget {budget}: needs tools/blender_clean_mesh.py --tris {budget}" if budget and tri > budget else ""
            print(f"[meshes]   #{c['Index']}: {tri or '?'} triangles{flag}")
        if len(cands) > 1:
            print(f"[meshes] {name}: compare with `python orchestrate.py meshes --pick {name}`")
        done += 1
    store["_pick"] = picks
    MESH_CANDIDATES_JSON.write_text(json.dumps(store, indent=2), encoding="utf-8")
    for name, why in (data.get("errors") or {}).items():
        print(f"[meshes] failed {name}: {why}")
    MESHES_JSON.write_text(json.dumps(meshes_known, indent=2), encoding="utf-8")
    write_meshes_luau(meshes_known)
    print(f"[meshes] {done}/{len(todo)} done. Meshes.luau updated. Check one in Studio before running the rest.")


SOUNDS_JSON = ROOT / "sounds.json"
SOUNDS_MD = ROOT / "SOUNDS.md"
SOUNDS_PICK = ROOT / "sounds_pick.txt"


def write_sounds_files(known: dict, assets: list[dict], searched: set[str] | None = None) -> None:
    """Human-readable shortlist (SOUNDS.md) + a ready-to-apply file with the top candidate of each sound."""
    spec = {a["name"]: a for a in assets if a.get("kind") == "sound"}
    md = ["# Sound shortlist (generated by `python orchestrate.py sounds`, do not edit)", "",
          "Listen to each candidate (open the link, or Studio -> Toolbox -> Audio -> search by title). "
          "Put the ID you choose into `sounds_pick.txt` (`name=ID`), then run `python tools/set_ids.py sounds_pick.txt`.", ""]
    # Keep the IDs the human already typed: only sounds searched in THIS run get a fresh first-candidate guess.
    old_pick: dict[str, str] = {}
    if SOUNDS_PICK.exists():
        for ln in SOUNDS_PICK.read_text(encoding="utf-8").splitlines():
            if ln.strip() and not ln.lstrip().startswith("#") and "=" in ln:
                k, _, v = ln.partition("=")
                old_pick[k.strip()] = v.strip()
    searched = searched or set()
    pick = ["# name=ID. The FIRST candidate is pre-filled as a guess. Change it after listening, delete a line to skip the sound.",
            "# Apply with: python tools/set_ids.py sounds_pick.txt"]
    for name, entry in known.items():
        a = spec.get(name, {})
        md += [f"## {name}", f"_{a.get('spec', '')}_  ", f"{entry.get('note', '')}", "",
               "| # | title | creator | sec | loads | link |", "|---|---|---|---|---|---|"]
        for i, c in enumerate(entry.get("candidates", []), 1):
            link = f"https://create.roblox.com/store/asset/{c['id']}"
            md.append(f"| {i} | {c.get('title', '')} | {c.get('creator', '')} | {c.get('duration', '')} | "
                      f"{'yes' if c.get('verified') else '?'} | {link} |")
        md.append("")
        cands = entry.get("candidates", [])
        if name in old_pick and name not in searched:
            pick.append(f"{name}={old_pick[name]}")
        else:
            pick.append(f"{name}={cands[0]['id'] if cands else ''}")
    SOUNDS_MD.write_text("\n".join(md) + "\n", encoding="utf-8")
    SOUNDS_PICK.write_text("\n".join(pick) + "\n", encoding="utf-8")


def stage_sounds(limit: int | None, dry_run: bool, redo: list[str] | None = None) -> None:
    """Search the Creator Store through Studio's `search_asset` and shortlist audio candidates for every planned sound."""
    assets = load_assets()
    known = json.loads(SOUNDS_JSON.read_text(encoding="utf-8")) if SOUNDS_JSON.exists() else {}
    lua = ASSETS_LUAU.read_text(encoding="utf-8") if ASSETS_LUAU.exists() else ""
    redo_set = set(redo or [])
    todo = [a for a in assets if a.get("kind") == "sound"
            and (a["name"] in redo_set or (a["name"] not in known and f'["{a["name"]}"]' not in lua))]
    missing = redo_set - {a["name"] for a in todo}
    if missing:
        print(f"[sounds] --redo names not found as sounds in assets.json: {', '.join(sorted(missing))}")
    if limit:
        todo = todo[:limit]
    if not todo:
        print("[sounds] nothing to search (all sounds already shortlisted or have an ID). Use --redo NAME to search again.")
        return
    lines = [f"- name: {a['name']}\n  spec: {a.get('spec', 'n/a')}\n  search queries: {' | '.join(a.get('search', [])) or 'make your own'}"
             for a in todo]
    prompt = "Find candidates for these sounds.\n\n" + "\n".join(lines) + "\n"
    if dry_run:
        print(f"[sounds] dry run, MCP server '{STUDIO_MCP}'. Prompt:\n{prompt}")
        return
    data = extract_json(claude("sounder", prompt, max_turns=80))
    if not data or not isinstance(data.get("sounds"), dict):
        sys.exit("[sounds] no usable JSON. Is Studio open with 'Enable Studio as MCP server' on "
                 f"and is the server named '{STUDIO_MCP}' in `claude mcp list`?")
    wanted = {a["name"] for a in todo}
    done = 0
    for name, entry in data["sounds"].items():
        cands = []
        for c in entry.get("candidates", []):
            cid = re.sub(r"\D", "", str(c.get("id", "")))
            if cid:
                cands.append({**c, "id": cid})
        if name not in wanted or not cands:
            print(f"[sounds] skipped {name!r}: unexpected name or no usable candidates")
            continue
        known[name] = {"note": entry.get("note", ""), "candidates": cands}
        print(f"[sounds] {name}: {len(cands)} candidate(s). {entry.get('note', '')}")
        done += 1
    for name, why in (data.get("errors") or {}).items():
        print(f"[sounds] failed {name}: {why}")
    SOUNDS_JSON.write_text(json.dumps(known, ensure_ascii=False, indent=2), encoding="utf-8")
    write_sounds_files(known, assets, searched={n for n in data["sounds"] if n in wanted})
    print(f"[sounds] {done}/{len(todo)} done. Open SOUNDS.md, listen, edit sounds_pick.txt, then: python tools/set_ids.py sounds_pick.txt")


def _serve(directory: Path, port: int) -> http.server.ThreadingHTTPServer:
    class Quiet(http.server.SimpleHTTPRequestHandler):
        def log_message(self, *args, **kwargs):  # no per-request console noise
            pass

    handler = functools.partial(Quiet, directory=str(directory))
    srv = http.server.ThreadingHTTPServer(("127.0.0.1", port), handler)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return srv


def stage_import(limit: int | None, variant: str, dry_run: bool, base_url: str | None, port: int) -> None:
    """Upload generated textures with the Studio MCP `upload_image` tool and record the IDs in Assets.luau."""
    sys.path.insert(0, str(ROOT / "tools"))
    from set_id import set_one  # noqa: E402
    from set_ids import normalize  # noqa: E402

    lua = ASSETS_LUAU.read_text(encoding="utf-8") if ASSETS_LUAU.exists() else ""
    todo: list[tuple[str, str]] = []  # (name, path relative to assets_local)
    for a in load_assets():
        if a.get("kind") != "texture" or a.get("source") != "generate" or f'["{a["name"]}"]' in lua:
            continue
        for fname in ((f"{a['name']}_{variant}.png",) if variant != "blend" else ()) + (f"{a['name']}.png",):
            if (LOCAL / "textures" / fname).exists():
                todo.append((a["name"], f"textures/{fname}"))
                break
    if limit:
        todo = todo[:limit]
    if not todo:
        print("[import] nothing to upload (no generated textures without an ID)")
        return

    base = (base_url or f"http://127.0.0.1:{port}").rstrip("/")
    lines = [f"- name: {n}\n  url: {base}/{rel}" for n, rel in todo]
    prompt = ("Upload these images and report the asset IDs.\n\n" + "\n".join(lines) + "\n")
    if dry_run:
        print(f"[import] dry run, would use MCP server '{STUDIO_MCP}'. Prompt:\n{prompt}")
        return

    if not base_url:
        _serve(LOCAL, port)
        print(f"[import] serving {LOCAL} on {base}")
    data = extract_json(claude("importer", prompt, max_turns=12))
    if not data or not isinstance(data.get("ids"), dict):
        sys.exit("[import] no usable JSON from the importer. Is Studio open with 'Enable Studio as MCP server' on, "
                 f"and is the server named '{STUDIO_MCP}' in `claude mcp list`? (set STUDIO_MCP if not)")
    known = {n for n, _ in todo}
    done = 0
    for key, val in data["ids"].items():
        name = normalize(Path(str(key)).name)
        digits = re.sub(r"\D", "", str(val))
        if name not in known or not digits:
            print(f"[import] skipped unexpected result {key!r}: {val!r}")
            continue
        set_one(name, digits)
        done += 1
    for key, why in (data.get("errors") or {}).items():
        print(f"[import] failed {key}: {why}")
    print(f"[import] {done}/{len(todo)} IDs recorded. Check one texture in Studio before running the rest.")


# --------------------------------------------------------------------------- main
def stage_liveops(days: int, brief: str) -> None:
    """Pull real Roblox analytics, then let the planner write LIVEOPS.md and append tasks (MODE: LIVEOPS)."""
    ensure_git()
    fetch = ROOT / "tools" / "fetch_analytics.py"
    r = subprocess.run([sys.executable, str(fetch), "--days", str(days)], cwd=ROOT)
    snaps = sorted((ROOT / "analytics").glob("*/summary.md"))
    if r.returncode != 0 or not snaps:
        sys.exit("analytics fetch failed. Check: source env.sh (ROBLOX_API_KEY, ROBLOX_UNIVERSE_ID of THIS game), "
                 "then python tools/fetch_analytics.py --check")
    latest = snaps[-1].relative_to(ROOT).as_posix()
    prev = snaps[-2].relative_to(ROOT).as_posix() if len(snaps) > 1 else "none"
    prompt = (
        "MODE: LIVEOPS\n"
        f"Latest snapshot: {latest}\nPrevious snapshot: {prev}\n"
        f"Window: last {days} days.\n"
        "Follow the LIVEOPS rules in your instructions: write LIVEOPS.md and append tasks to tasks.json."
    )
    if brief:
        prompt += f"\nFOCUS FROM THE HUMAN: {brief}\n"
    claude("planner", prompt, max_turns=40)
    git("add", "-A")
    git("commit", "-q", "-m", "docs: liveops report and tasks", check=False)
    print("\nDone. Read LIVEOPS.md, review the new pending tasks, then run build as usual.")


def stage_ask(question: str, images: list[str]) -> None:
    """Read-only advisor: answers whether observed behaviour is intended, from GDD + DECISIONS.md + code."""
    if not question.strip():
        sys.exit('usage: python orchestrate.py ask "your question" [--image path.png ...]')
    model = MODELS["advisor"]
    if model.startswith("hoplite:"):
        print("[advisor] Hoplite roles are file-producing; using local opus instead.")
        model = "opus"
    prompt = f"QUESTION FROM THE PLAYTESTER:\n{question.strip()}\n"
    shots = [str(Path(i).resolve()) for i in images]
    if shots:
        prompt += "\nSCREENSHOTS (open with Read):\n" + "\n".join(f"- {s}" for s in shots) + "\n"
    answer = claude("advisor", prompt, max_turns=25, model=model)
    print("\n" + answer.strip() + "\n")


def main() -> None:
    for stream in (sys.stdout, sys.stderr):  # Windows consoles default to cp1252; tasks contain symbols like the lightning bolt
        try:
            stream.reconfigure(encoding="utf-8", errors="replace")
        except Exception:
            pass
    ap = argparse.ArgumentParser()
    ap.add_argument("command", choices=["run", "plan", "build", "polish", "status", "assets", "import", "materials", "meshes", "sounds", "ask", "liveops"])
    ap.add_argument("question", nargs="*", help="(ask) the question, quoted")
    ap.add_argument("--image", action="append", default=[], help="(ask) screenshot path, repeatable")
    ap.add_argument("--days", type=int, default=14, help="(liveops) analytics window in days")
    ap.add_argument("--brief", default="")
    ap.add_argument("--brief-only", action="store_true", help="(polish) add ONLY the tasks for --brief, no general polish")
    ap.add_argument("--max-tasks", type=int, default=None)
    ap.add_argument("--no-escalate", action="store_true")
    ap.add_argument("--pick", nargs="+", default=None, help="(materials/meshes) NAME = preview snippet for saved candidates, NAME=N = record candidate N")
    ap.add_argument("--allow-dirty", action="store_true", help="(build) skip the clean-working-tree check")
    ap.add_argument("--no-push", action="store_true", help="do not git push after each task")
    ap.add_argument("--max-meshes", type=int, default=8)
    ap.add_argument("--redo", nargs="+", default=None, help="(materials/meshes/sounds) regenerate these even if they already have data")
    ap.add_argument("--rewrite", nargs="?", const="", default=None,
                    help="(materials, with --redo) let Opus rewrite those prompts first; optional text = what you disliked")
    ap.add_argument("--adopt", action="store_true", help="(meshes) turn planned source=generate meshes into source=studio first")
    ap.add_argument("--limit", type=int, default=None, help="(import/materials) at most N items")
    ap.add_argument("--variant", default="blend", choices=["blend", "inpaint"], help="(import) which texture variant to upload")
    ap.add_argument("--dry-run", action="store_true", help="(import/materials) print what would be done")
    ap.add_argument("--base-url", default=None, help="(import) public URL prefix of assets_local/ instead of the local server")
    ap.add_argument("--port", type=int, default=8765, help="(import) port of the local file server")
    a = ap.parse_args()

    if a.command == "status":
        print_status()
        return
    if a.command == "liveops":
        stage_liveops(a.days, a.brief)
        return
    if a.command == "ask":
        stage_ask(" ".join(a.question), a.image)
        return
    if a.command == "assets":
        stage_assets(a.max_meshes)
        return
    if a.command == "meshes" and a.pick:
        stage_mesh_pick(a.pick)
        return
    if a.command == "meshes":
        stage_meshes(a.limit, a.dry_run, a.redo, a.adopt)
        return
    if a.command == "sounds":
        stage_sounds(a.limit, a.dry_run, a.redo)
        return
    if a.command == "materials" and a.pick:
        stage_pick(a.pick)
        return
    if a.command == "materials":
        stage_materials(a.limit, a.dry_run, a.redo, a.rewrite)
        return
    if a.command == "import":
        stage_import(a.limit, a.variant, a.dry_run, a.base_url, a.port)
        return

    ensure_git()
    if a.command in ("run", "plan") and (a.command == "plan" or not load_tasks()):
        stage_plan(a.brief)
    if a.command == "polish":
        stage_polish(a.brief, a.brief_only)
    if a.command in ("run", "build"):
        stage_build(a.max_tasks, escalate=not a.no_escalate, auto_push=not a.no_push, allow_dirty=a.allow_dirty)


if __name__ == "__main__":
    main()
