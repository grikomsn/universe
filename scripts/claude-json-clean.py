#!/usr/bin/env python3
"""Prune stale state from ~/.claude.json and every ~/.claude_*/.claude.json.

Usage: claude-json-clean.py [--apply]   (default is a dry run)

Removes:
  - projects.<path> entries whose local directory no longer exists
    (ssh:host:path entries are remote and are only reported, never removed)
  - activeWorktreeSession entries whose worktree directory is gone
  - githubRepoPaths entries that point at missing directories
  - replBridgePlaceholders left behind by processes that are no longer running

Backs up each changed file to ~/.cache/claude-json-clean/<timestamp>/ and
writes atomically. Claude sessions write this file too, so close long-running
sessions first if a removed entry keeps coming back.
"""

import json
import os
import shutil
import subprocess
import sys
from datetime import datetime

home = os.path.expanduser("~")
apply = "--apply" in sys.argv[1:]
stamp = datetime.now().strftime("%Y%m%d-%H%M%S")


def config_paths():
    paths = [f"{home}/.claude.json"]
    for entry in sorted(os.listdir(home)):
        if entry.startswith(".claude_") and os.path.isdir(f"{home}/{entry}"):
            paths.append(f"{home}/{entry}/.claude.json")
    return [p for p in paths if os.path.isfile(p)]


def proc_start(pid):
    try:
        out = subprocess.run(
            ["ps", "-o", "lstart=", "-p", str(pid)], capture_output=True, text=True
        ).stdout
    except OSError:
        return None
    return " ".join(out.split()) or None


def placeholder_alive(entry):
    pid = entry.get("pid")
    if not isinstance(pid, int):
        return False
    started = proc_start(pid)
    if started is None:
        return False
    # A recycled PID belongs to a different process; compare start times.
    want = entry.get("procStart")
    return want is None or " ".join(want.split()) == started


def clean(path):
    with open(path) as f:
        data = json.load(f)
    removed = []

    projects = data.get("projects", {})
    for key in list(projects):
        if key.startswith("ssh:"):
            print(f"  skip (remote) projects[{key}]")
        elif not os.path.isdir(key):
            removed.append(f"projects[{key}]")
            del projects[key]
        else:
            wt = projects[key].get("activeWorktreeSession")
            if isinstance(wt, dict) and not os.path.isdir(wt.get("worktreePath") or ""):
                removed.append(f"projects[{key}].activeWorktreeSession -> {wt.get('worktreePath')}")
                del projects[key]["activeWorktreeSession"]

    repos = data.get("githubRepoPaths", {})
    for repo in list(repos):
        keep = [p for p in repos[repo] if os.path.isdir(p)]
        for p in repos[repo]:
            if p not in keep:
                removed.append(f"githubRepoPaths[{repo}] -> {p}")
        if keep:
            repos[repo] = keep
        else:
            del repos[repo]

    holders = data.get("replBridgePlaceholders", {})
    for key in list(holders):
        if not placeholder_alive(holders[key]):
            removed.append(f"replBridgePlaceholders[{key}] (pid {holders[key].get('pid')})")
            del holders[key]

    for line in removed:
        print(f"  remove {line}")
    if not removed or not apply:
        return len(removed)

    backup_dir = f"{home}/.cache/claude-json-clean/{stamp}"
    os.makedirs(backup_dir, exist_ok=True)
    rel = os.path.relpath(path, home).replace("/", "__")
    shutil.copy2(path, f"{backup_dir}/{rel}")

    tmp = f"{path}.clean-{os.getpid()}"
    with open(tmp, "w") as f:
        json.dump(data, f, indent=2)
        f.write("\n")
    os.chmod(tmp, os.stat(path).st_mode & 0o777)
    os.replace(tmp, path)
    return len(removed)


total = 0
for path in config_paths():
    print(path.replace(home, "~"))
    total += clean(path)

if total == 0:
    print("nothing to clean")
elif apply:
    print(f"removed {total} entries; backups in ~/.cache/claude-json-clean/{stamp}/")
else:
    print(f"{total} entries would be removed; rerun with --apply")
