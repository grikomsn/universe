#!/usr/bin/env python3
"""Two-way sync of Claude auto-memories between this machine and its fleet peers.

Each machine keeps one canonical store, ~/.claude/memories/<project>/, which
claude-memory-sync.sh links into ~/.claude/projects/*/memory. This script syncs
those stores across machines over rex (`rex cp` and `rex run`, both in a throwaway
session the script creates on the peer and kills afterwards).

Project dirs are named after absolute paths (/Users/me/x -> -Users-me-x), so
projects are matched by their path relative to $HOME: -Users-me-x on macOS
pairs with -home-me-x on Linux. Projects outside $HOME are not synced.

Merge is three-way against the snapshot taken at the last sync with that peer
(~/.local/state/claude-memory-sync/<peer>/base), so edits and deletions on
either side propagate. When both sides changed a file: MEMORY.md is merged by
lines; any other file keeps the newer copy and the older one is saved under
~/.cache/claude-memory-sync/conflicts/. Every file overwritten or deleted, on
either machine, is first copied to ~/.cache/claude-memory-sync/bak/<ts>/.

Usage:
  claude-memory-sync-peers.py [--dry-run] [--peer REX_NODE ...] [--first-sync]

The merge base is stored per rex node name. If a peer has no base yet, the
script stops (a sync without a base would bring back files deleted on either
side); pass --first-sync to merge as a plain union anyway. After renaming a
peer's rex host label, rename its directory under the state dir instead.

Peers default to the main machines in fleet/fleet.toml that have a rex-node,
minus this machine.
"""
import argparse, hashlib, json, os, re, shutil, socket, subprocess, sys, tarfile, tempfile, time, uuid

HOME = os.path.expanduser("~")
STORE = os.path.join(HOME, ".claude/memories")
REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LOCAL_SH = os.path.join(REPO, "scripts/claude-memory-sync.sh")
STATE = os.path.join(HOME, ".local/state/claude-memory-sync")
CACHE = os.path.join(HOME, ".cache/claude-memory-sync")
TS = time.strftime("%Y%m%d-%H%M%S")
INDEX = "MEMORY.md"


def enc(path):
    return re.sub(r"[^A-Za-z0-9]", "-", path)


def to_portable(key, home):
    pre = enc(home)
    return "~" + key[len(pre):] if key.startswith(pre) else None


def from_portable(p, home):
    return enc(home) + p[1:]


def sha(path):
    with open(path, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()


def scan(root, home):
    """{portable/path: abspath} for regular, non-dot files at any depth."""
    out = {}
    if not os.path.isdir(root):
        return out
    for key in sorted(os.listdir(root)):
        d = os.path.join(root, key)
        port = to_portable(key, home) if home else key
        if key.startswith(".") or not port or not os.path.isdir(d):
            continue
        for cur, dirs, names in os.walk(d):
            dirs[:] = sorted(n for n in dirs if not n.startswith("."))
            for name in sorted(names):
                p = os.path.join(cur, name)
                if not name.startswith(".") and os.path.isfile(p):
                    out[f"{port}/{os.path.relpath(p, d)}"] = p
    return out


def backup(path, rel):
    dst = os.path.join(CACHE, "bak", TS, rel)
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    shutil.copy2(path, dst)


def put(src, dst, rel):
    if os.path.exists(dst):
        backup(dst, rel)
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    tmp = dst + ".cms-tmp"
    shutil.copy2(src, tmp)
    os.replace(tmp, dst)


def remove(path, rel):
    """Back up and delete a store file, then drop the folders that leaves empty."""
    backup(path, rel)
    os.remove(path)
    d = os.path.dirname(path)
    while d != STORE and not os.listdir(d):
        os.rmdir(d)
        d = os.path.dirname(d)


def stage_put(src, stage, rel):
    dst = os.path.join(stage, "put", rel)
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    shutil.copy2(src, dst)


# ---- peer side ----------------------------------------------------------
def peer_export(out):
    with tarfile.open(out, "w:gz") as t:
        man = {"home": HOME, "host": socket.gethostname()}
        mp = out + ".json"
        with open(mp, "w") as f:
            json.dump(man, f)
        t.add(mp, "manifest.json")
        os.remove(mp)
        for rel, p in scan(STORE, None).items():
            t.add(os.path.realpath(p), "store/" + rel)


def peer_apply(tgz):
    tmp = tempfile.mkdtemp()
    with tarfile.open(tgz) as t:
        t.extractall(tmp, filter="data")
    with open(os.path.join(tmp, "deletes.json")) as f:
        deletes = json.load(f)
    put_root = os.path.join(tmp, "put")
    for rel, _ in scan(put_root, None).items():
        put(os.path.join(put_root, rel), os.path.join(STORE, rel), rel)
    for rel in deletes:
        p = os.path.join(STORE, rel)
        if os.path.isfile(p):
            remove(p, rel)
    shutil.rmtree(tmp)


# ---- merge --------------------------------------------------------------
def read_lines(p):
    with open(p) as f:
        return f.read().splitlines()


def merge_index(lp, pp, bp):
    """3-way line merge: drop lines either side removed, keep lines either added."""
    L, P = read_lines(lp), read_lines(pp)
    B = set(read_lines(bp)) if bp else set()
    Ls, Ps = set(L), set(P)
    out = [ln for ln in L if ln in Ps or ln not in B]
    out += [ln for ln in P if ln not in Ls and ln not in B]
    return "\n".join(out).rstrip("\n") + "\n"


def plan(local, peer, base):
    """Return list of (rel, action, detail)."""
    acts = []
    for rel in sorted(set(local) | set(peer) | set(base)):
        lh = sha(local[rel]) if rel in local else None
        ph = sha(peer[rel]) if rel in peer else None
        bh = sha(base[rel]) if rel in base else None
        if lh == ph:
            continue
        if lh == bh:  # only peer changed
            acts.append((rel, "pull" if ph else "del-local", None))
        elif ph == bh:  # only local changed
            acts.append((rel, "push" if lh else "del-peer", None))
        elif lh is None:  # deleted here, changed there
            acts.append((rel, "pull", "kept peer edit over local delete"))
        elif ph is None:
            acts.append((rel, "push", "kept local edit over peer delete"))
        elif rel.endswith("/" + INDEX):
            acts.append((rel, "merge", None))
        else:
            newer = "pull" if os.path.getmtime(peer[rel]) > os.path.getmtime(local[rel]) else "push"
            acts.append((rel, newer, "conflict: kept newer, older saved"))
    return acts


# ---- rex transport ------------------------------------------------------
def rex(node, *args, timeout=120, check=True):
    r = subprocess.run(["rex", "-S", node, "--timeout", "30s", *args], capture_output=True, text=True, timeout=timeout)
    if check and r.returncode != 0:
        sys.exit(f"rex {args[0]} on {node} failed ({r.returncode}): {r.stderr.strip()[:200]}")
    return r


SESSIONS = {}


def rsession(node):
    """A dedicated session on the peer: `rex run` needs one, and the peer may have none."""
    if node not in SESSIONS:
        r = rex(node, "new", f"claude-memory-sync-{TS}", "--json")
        SESSIONS[node] = json.loads(r.stdout)["session_id"]
    return SESSIONS[node]


def rrun(node, cmd, log):
    r = rex(node, "run", "-s", rsession(node), "--wait", "--focus=false", "--shell=none", "--", "/bin/bash", "-c",
            f"{{ {cmd} ; }} > {log} 2>&1", timeout=600, check=False)
    return r.returncode


def rcp(node, src, dst):
    rex(node, "cp", "-s", rsession(node), src, dst)


def rcat(node, remote, local):
    rcp(node, ":" + remote, local)
    with open(local) as f:
        return f.read()


def peers_from_fleet():
    import tomllib
    p = os.path.join(REPO, "fleet/fleet.toml")
    if not os.path.exists(p):
        return []
    with open(p, "rb") as f:
        fl = tomllib.load(f)
    me = socket.gethostname().split(".")[0].lower()
    out = []
    for name in fl.get("fleet", {}).get("main", []):
        m = fl.get("machines", {}).get(name, {})
        names = {name.lower(), str(m.get("tailscale", "")).split(".")[0].lower()}
        if m.get("rex-node") and me not in names:
            out.append(m["rex-node"])
    return out


def sync_peer(node, dry, first_sync=False):
    print(f"== peer {node}")
    if not first_sync and not os.path.isdir(os.path.join(STATE, node, "base")):
        known = sorted(os.listdir(STATE)) if os.path.isdir(STATE) else []
        sys.exit(f"no merge base for {node} (known: {', '.join(known) or 'none'}); rename the matching "
                 f"dir under {STATE} if the peer's rex label changed, or pass --first-sync")
    tmp = tempfile.mkdtemp(prefix="cms-")
    # not /tmp: rex cp must leave 2 GB free, which a small tmpfs never has
    rt = f"/var/tmp/cms-{uuid.uuid4().hex[:12]}"
    rcp(node, os.path.abspath(__file__), f":{rt}-sync.py")
    rcp(node, LOCAL_SH, f":{rt}-local.sh")
    try:
        pre = "" if dry else f"bash {rt}-local.sh && "
        rc = rrun(node, f"{pre}/usr/bin/env python3 {rt}-sync.py --export {rt}-export.tgz", f"{rt}-log")
        log = rcat(node, f"{rt}-log", os.path.join(tmp, "log"))
        if log.strip():
            print("  peer: " + log.strip().replace("\n", "\n  peer: "))
        if rc != 0:
            sys.exit(f"peer export failed ({rc})")
        rcp(node, f":{rt}-export.tgz", os.path.join(tmp, "export.tgz"))
        with tarfile.open(os.path.join(tmp, "export.tgz")) as t:
            t.extractall(os.path.join(tmp, "peer"), filter="data")
        with open(os.path.join(tmp, "peer/manifest.json")) as f:
            phome = json.load(f)["home"]

        peer = scan(os.path.join(tmp, "peer/store"), phome)
        local = scan(STORE, HOME)
        bdir = os.path.join(STATE, node, "base")
        base = scan(bdir, None)
        acts = plan(local, peer, base)

        counts = {}
        for rel, a, note in acts:
            counts[a] = counts.get(a, 0) + 1
            print(f"  {a:10} {rel}" + (f"  ({note})" if note else ""))
        print(f"  {'DRY RUN: ' if dry else ''}{counts or 'in sync'}")
        if dry:
            return

        stage = os.path.join(tmp, "apply")
        deletes = []
        for rel, a, note in acts:
            port, name = rel.split("/", 1)
            lkey, pkey = from_portable(port, HOME), from_portable(port, phome)
            lpath = os.path.join(STORE, lkey, name)
            if a == "merge":
                merged = os.path.join(tmp, "merged")
                with open(merged, "w") as f:
                    f.write(merge_index(local[rel], peer[rel], base.get(rel)))
                put(merged, lpath, f"{lkey}/{name}")
                stage_put(lpath, stage, f"{pkey}/{name}")
            elif a == "pull":
                if note and note.startswith("conflict"):
                    put(local[rel], os.path.join(CACHE, "conflicts", TS, "local", lkey, name), "")
                put(peer[rel], lpath, f"{lkey}/{name}")
            elif a == "push":
                if note and note.startswith("conflict"):
                    put(peer[rel], os.path.join(CACHE, "conflicts", TS, "peer", pkey, name), "")
                stage_put(local[rel], stage, f"{pkey}/{name}")
            elif a == "del-local":
                remove(lpath, f"{lkey}/{name}")
            elif a == "del-peer":
                deletes.append(f"{pkey}/{name}")

        if os.path.isdir(os.path.join(stage, "put")) or deletes:
            os.makedirs(stage, exist_ok=True)
            with open(os.path.join(stage, "deletes.json"), "w") as f:
                json.dump(deletes, f)
            atgz = os.path.join(tmp, "apply.tgz")
            with tarfile.open(atgz, "w:gz") as t:
                for n in os.listdir(stage):
                    t.add(os.path.join(stage, n), n)
            rcp(node, atgz, f":{rt}-apply.tgz")
            rc = rrun(node, f"/usr/bin/env python3 {rt}-sync.py --apply {rt}-apply.tgz && bash {rt}-local.sh",
                      f"{rt}-log")
            if rc != 0:
                print(rcat(node, f"{rt}-log", os.path.join(tmp, "log")))
                sys.exit(f"peer apply failed ({rc}); local changes are applied, base not updated")

        # new base = the merged store, as seen from here
        nb = os.path.join(STATE, node, "base.new")
        shutil.rmtree(nb, ignore_errors=True)
        for rel, p in scan(STORE, HOME).items():
            os.makedirs(os.path.join(nb, os.path.dirname(rel)), exist_ok=True)
            shutil.copy2(p, os.path.join(nb, rel))
        shutil.rmtree(bdir, ignore_errors=True)
        os.makedirs(nb, exist_ok=True)
        os.replace(nb, bdir)
    finally:
        rrun(node, f"rm -f {rt}-sync.py {rt}-local.sh {rt}-export.tgz {rt}-apply.tgz {rt}-log", "/dev/null")
        shutil.rmtree(tmp, ignore_errors=True)
        sid = SESSIONS.pop(node, None)
        if sid:
            rex(node, "kill", sid, check=False)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--peer", action="append", help="rex node to sync with (repeatable)")
    ap.add_argument("--first-sync", action="store_true", help="merge with a peer that has no base yet (plain union)")
    ap.add_argument("--export", help=argparse.SUPPRESS)
    ap.add_argument("--apply", help=argparse.SUPPRESS)
    a = ap.parse_args()
    if a.export:
        return peer_export(a.export)
    if a.apply:
        return peer_apply(a.apply)

    peers = a.peer or peers_from_fleet()
    if not peers:
        sys.exit("no peers: pass --peer REX_NODE or add rex-node to fleet/fleet.toml")
    if not a.dry_run:
        subprocess.run(["bash", LOCAL_SH], check=True)
    for node in peers:
        sync_peer(node, a.dry_run, a.first_sync)
    if not a.dry_run:
        subprocess.run(["bash", LOCAL_SH], check=True)


if __name__ == "__main__":
    main()
