#!/usr/bin/env python3
"""Run one tasks.json task as a Hoplite cloud thread (coder role), open a PR, optionally merge.

Env: HOPLITE_API_KEY (hop_...), HOPLITE_PROJECT_ID (project bound to your GitHub repo).
Usage:
  python tools/hoplite_runner.py models
  python tools/hoplite_runner.py run T12 [--model claude-fable-5-2] [--reasoning high] [--merge] [--dry-run]
  python tools/hoplite_runner.py status <threadId>
Stdlib only. The tasks stay in tasks.json; only the coding happens in Hoplite.
"""
import argparse, json, os, sys, time, uuid, urllib.request, urllib.error
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BASE = os.environ.get("HOPLITE_BASE_URL", "https://api.hoplite.sh")
POLL = 10
TIMEOUT = 60 * 60


class ApiError(Exception):
    def __init__(self, code, text):
        super().__init__(f"HTTP {code}: {text}")
        self.code, self.text = code, text


def api(method, path, body=None, idem=False, soft=False):
    key = os.environ.get("HOPLITE_API_KEY")
    if not key:
        sys.exit("HOPLITE_API_KEY is not set")
    headers = {"X-Api-Key": key, "Content-Type": "application/json"}
    if idem:
        headers["Idempotency-Key"] = str(uuid.uuid4())
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(BASE + path, data=data, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        text = e.read().decode()[:600]
        if soft:
            raise ApiError(e.code, text)
        sys.exit(f"HTTP {e.code} {method} {path}: {text}")


def load_tasks():
    t = json.loads((ROOT / "tasks.json").read_text(encoding="utf-8"))
    return t, (t if isinstance(t, list) else t["tasks"])


def build_prompt(task):
    coder = (ROOT / "prompts" / "coder.md").read_text(encoding="utf-8")
    parts = [coder, "\n---\nTASK " + str(task["id"]) + ": " + task["title"], task["description"]]
    if task.get("files"):
        parts.append("Files: " + ", ".join(task["files"]))
    if task.get("acceptance"):
        acc = task["acceptance"]
        parts.append("Acceptance:\n" + (acc if isinstance(acc, str) else "\n".join("- " + str(a) for a in acc)))
    parts.append("\nWork on a branch, commit the change. Do not edit tasks.json, GDD.md or prompts/.")
    return "\n\n".join(parts)


def wait(thread_id):
    t0 = time.time()
    time.sleep(5)
    while time.time() - t0 < TIMEOUT:
        try:
            r = api("GET", f"/api/threads/{thread_id}/run-state", soft=True)["run"]
        except ApiError as e:
            if e.code == 404 and "run_not_found" in e.text:   # sandbox still starting, run not created yet
                print("  starting sandbox...", flush=True)
                time.sleep(POLL)
                continue
            sys.exit(f"HTTP {e.code} run-state: {e.text}")
        print(f"  run {r['status']}", flush=True)
        if r["status"] in ("completed", "failed", "cancelled"):
            return r
        time.sleep(POLL)
    sys.exit("timeout waiting for the run")


def start_thread(prompt, model, reasoning="high", title="agent task", speed=None):
    pid = os.environ.get("HOPLITE_PROJECT_ID")
    if not pid:
        sys.exit("HOPLITE_PROJECT_ID is not set")
    body = {"projectId": pid, "prompt": prompt, "title": title[:100], "model": model,
            "reasoning": {"mode": reasoning}}
    if speed:
        body["speed"] = speed
    th = api("POST", "/api/threads", body, idem=True)["thread"]
    print("  hoplite thread", th["id"], flush=True)
    return th["id"]


def follow_up(thread_id, content, model=None):
    body = {"content": content}
    if model:
        body["model"] = model
    api("POST", f"/api/threads/{thread_id}/messages", body, idem=True)
    return wait(thread_id)


def open_pr(thread_id, title):
    pr = api("POST", f"/api/threads/{thread_id}/pr", {"title": title[:100]}, idem=True)["pullRequest"]
    print("  PR", pr["url"], flush=True)
    return pr


def merge_pr(thread_id, pr, sha):
    m = api("POST", f"/api/threads/{thread_id}/pr/merge",
            {"pullRequestId": pr.get("id"), "expectedHeadSha": sha, "mergeMethod": "squash"}, idem=True)
    return m["mergeResult"]


def run_prompt(prompt, model, reasoning="high", title="agent task", merge=True, speed=None):
    """Create a thread, wait, open a PR, optionally squash-merge. Returns the agent's final message."""
    pid = os.environ.get("HOPLITE_PROJECT_ID")
    if not pid:
        sys.exit("HOPLITE_PROJECT_ID is not set")
    body = {"projectId": pid, "prompt": prompt, "title": title[:100], "model": model,
            "reasoning": {"mode": reasoning}}
    if speed:
        body["speed"] = speed
    th = api("POST", "/api/threads", body, idem=True)["thread"]
    print("  hoplite thread", th["id"], flush=True)
    r = wait(th["id"])
    if r["status"] != "completed":
        sys.exit(f"hoplite run {r['status']}")
    msg = (r.get("assistantMessage") or {}).get("content", "")
    pr = api("POST", f"/api/threads/{th['id']}/pr", {"title": title[:100]}, idem=True)["pullRequest"]
    print("  PR", pr["url"], flush=True)
    if merge:
        m = api("POST", f"/api/threads/{th['id']}/pr/merge",
                {"pullRequestId": pr.get("id"), "expectedHeadSha": pr["headSha"], "mergeMethod": "squash"}, idem=True)
        if not m["mergeResult"].get("merged") and not m["mergeResult"].get("queued"):
            sys.exit("merge failed: " + str(m["mergeResult"]))
    return msg


def cmd_run(a):
    pid = os.environ.get("HOPLITE_PROJECT_ID")
    if not pid:
        sys.exit("HOPLITE_PROJECT_ID is not set")
    whole, tasks = load_tasks()
    task = next((t for t in tasks if t["id"] == a.task), None)
    if not task:
        sys.exit("no such task " + a.task)
    body = {"projectId": pid, "prompt": build_prompt(task), "title": f"{task['id']}: {task['title']}"[:100],
            "model": a.model, "reasoning": {"mode": a.reasoning}}
    if a.speed:
        body["speed"] = a.speed
    if a.dry_run:
        print(json.dumps(body, ensure_ascii=False, indent=2)[:3000]); return
    th = api("POST", "/api/threads", body, idem=True)["thread"]
    print("thread", th["id"], "model", th.get("modelId"))
    r = wait(th["id"])
    if r["status"] != "completed":
        sys.exit(f"run {r['status']}")
    msg = (r.get("assistantMessage") or {}).get("content", "")
    print("agent:", msg[:800])
    pr = api("POST", f"/api/threads/{th['id']}/pr", {"title": f"{task['id']}: {task['title']}"[:100]}, idem=True)["pullRequest"]
    print("PR", pr["url"])
    if a.merge:
        m = api("POST", f"/api/threads/{th['id']}/pr/merge",
                {"pullRequestId": pr.get("id"), "expectedHeadSha": pr["headSha"], "mergeMethod": "squash"}, idem=True)
        print("merge", m["mergeResult"])
    print("Now locally: git pull")


def main():
    ap = argparse.ArgumentParser()
    sp = ap.add_subparsers(dest="cmd", required=True)
    sp.add_parser("models")
    r = sp.add_parser("run"); r.add_argument("task")
    r.add_argument("--model", default="claude-fable-5-2"); r.add_argument("--reasoning", default="high")
    r.add_argument("--speed", choices=["standard", "fast"]); r.add_argument("--merge", action="store_true")
    r.add_argument("--dry-run", action="store_true")
    s = sp.add_parser("status"); s.add_argument("thread")
    a = ap.parse_args()
    if a.cmd == "models":
        for m in api("GET", "/api/model-providers")["models"]:
            print(m["id"], "-", m["name"])
    elif a.cmd == "status":
        print(json.dumps(api("GET", f"/api/threads/{a.thread}/run-state")["run"], indent=2)[:2000])
    else:
        cmd_run(a)


if __name__ == "__main__":
    main()
