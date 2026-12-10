#!/usr/bin/env python3
"""Merge shareable ~/.claude.json state into an extra Claude profile.

Usage: claude-json-sync.py TARGET_PROFILE   (e.g. .claude_pass)

Sources are the main profile's ~/.claude.json (if present) and every other
~/.claude_*/.claude.json on the machine. Copies onboarding/notice-suppression
flags, quietness maps, update prefs, githubRepoPaths and per-project config
(trust dialogs, MCP toggles) into the target's .claude.json. Never touches
identity fields, caches or usage stats; existing target values win inside
merged maps and flags are only set when missing. Backs up the target first.
Run after the target profile has been logged in once.
"""

import json
import os
import sys
from datetime import datetime

home = os.path.expanduser("~")
target = sys.argv[1]

FLAGS = [
    "hasCompletedOnboarding", "lastOnboardingVersion", "hasSeenAutoDefaultNotice",
    "additionalModelOptionsAnsweredAt", "groveChoiceSeenAt", "hasVisitedPasses",
    "lastReleaseNotesSeen", "lastClawdEntranceVersion", "mcpNeedsAuthNoticed",
    "officialMarketplaceAutoInstallAttempted", "officialMarketplaceAutoInstalled",
    "sonnet1m45MigrationComplete", "autoModeEnvSetup",
    "lowerAutoWindowAskedOf", "lowerAutoWindowToldTo",
]
MAPS = [
    "tipsHistory", "tipsHistoryByCommand", "tipLifetimeShownCounts",
    "seenNotifications", "passesUpsellSeenCount", "remoteControlUpsellSeenCount",
]
SCALARS = ["autoUpdates", "installMethod", "autoUpdatesProtectedForNative"]
PROJECT_FIELDS = [
    "allowedTools", "mcpContextUris", "mcpServers", "enabledMcpjsonServers",
    "disabledMcpjsonServers", "hasTrustDialogAccepted",
    "hasClaudeMdExternalIncludesApproved", "hasClaudeMdExternalIncludesWarningShown",
]

tpath = f"{home}/{target}/.claude.json"
ps = json.load(open(tpath))

sources = []
main = f"{home}/.claude.json"
if os.path.exists(main):
    sources.append(json.load(open(main)))
for entry in sorted(os.listdir(home)):
    if entry.startswith(".claude_") and entry != target and os.path.isdir(f"{home}/{entry}"):
        path = f"{home}/{entry}/.claude.json"
        if os.path.exists(path):
            sources.append(json.load(open(path)))

for key in FLAGS:
    for src in sources:
        if key in src and key not in ps:
            ps[key] = src[key]

for key in MAPS:
    for src in sources:
        v = src.get(key)
        if isinstance(v, dict):
            ps[key] = {**v, **ps.get(key, {})}

# Only carry over repo paths and projects that still exist on this machine, so
# entries pruned by claude-json-clean.py don't come back from another profile.
repos = ps.setdefault("githubRepoPaths", {})
for src in sources:
    for repo, paths in src.get("githubRepoPaths", {}).items():
        for p in paths:
            if os.path.isdir(p) and p not in repos.get(repo, []):
                repos.setdefault(repo, []).append(p)

for key in SCALARS:
    for src in sources:
        if key in src and key not in ps:
            ps[key] = src[key]

projects = ps.get("projects", {})
for src in sources:
    for path, pd in src.get("projects", {}).items():
        if path not in projects and not path.startswith("ssh:") and not os.path.isdir(path):
            continue
        entry = projects.setdefault(path, {})
        for field in PROJECT_FIELDS:
            if field in pd and field not in entry:
                entry[field] = pd[field]
ps["projects"] = projects

backup = f"{tpath}.bak-sync-{datetime.now().strftime('%Y%m%d-%H%M%S')}"
with open(tpath) as f:
    open(backup, "w").write(f.read())
with open(tpath, "w") as f:
    json.dump(ps, f, indent=2)

print(f"written; backup at {backup}; sources: {len(sources)}")
