# Agent Guidelines

Repo structure: `scripts/` (`scripts/unstable/` for system-level, per-machine ones), `.config/fish/`, `darwin.lnk/`, `linux.lnk/`, `fleet/` (multi-machine management entrypoint, see `fleet/AGENTS.md`; new boxes start at `fleet/PROVISIONING.md`; VNC/SSH access to the desktops is in `fleet/REMOTE-ACCESS.md`; skill in `fleet/skill`, linked at `.agents/skills/fleet`; private inventory in git-ignored `fleet/fleet.toml`, tracked example at `fleet/fleet.example.toml`)

## Commands

```bash
lnk pull                      # apply dotfiles
lnk pull -H darwin           # macOS only
lnk pull -H linux            # Linux only
brew bundle --global         # update Homebrew packages
bash scripts/vscode.sh        # setup VS Code-compatible editors
bash scripts/vscode-migrate.sh # migrate filesystem links
bash scripts/vscode-sync.sh   # sync extensions
bash scripts/vscode-sync.sh --check # only show extension drift
bash scripts/skills-restore.sh # restore skills from .agents/.skill-lock.json
bash scripts/claude-memory-sync.sh # link ~/.claude/projects/*/memory into the canonical store ~/.claude/memories
python3 scripts/claude-memory-sync-peers.py [--dry-run] # two-way sync of that store with fleet peers over rex (3-way merge, backups in ~/.cache/claude-memory-sync)
python3 scripts/claude-json-clean.py [--apply] # prune dead projects/worktree sessions/repo paths/bridge placeholders from ~/.claude.json (dry run by default)
bash scripts/migrate.sh [--force] # after a remote history rewrite: switch to it in place, old commits kept on a backup branch
bash scripts/fish-history-cleanup.sh [--max-repetitions=N] [--dry-run] # dedupe fish history, with a backup (fish: fish-history-cleanup)
bash scripts/bash-link.sh    # link the current bash (Homebrew's on macOS) at /usr/local/bin/bash, one path for shared settings (sudo)
bash scripts/completions.sh   # regenerate gitignored fish completions
bash scripts/spotlight-exclude.sh [PATH...] # exclude noisy folders from Spotlight via mdexclude (installs it if missing)
bash scripts/unstable/doctor.sh [--strict] # check tooling, manifests, signing, SSH and Tailscale
bash scripts/unstable/headless-x11.sh register|deregister|status|vnc-on|vnc-off # virtual X11 display (Xvfb + openbox, or Xfce with register --desktop xfce) on headless Linux, optionally shared over tailnet-only VNC
bash scripts/unstable/vnc-tailscale-only.sh register|deregister|status [--ssh] # allow VNC (and SSH) only from the tailnet: pf on macOS, firewalld on Linux
bash scripts/unstable/tencent-debloat.sh apply|status # remove and block Tencent Cloud agents on a Debian VPS (Tencent Lighthouse and resellers)
bash scripts/unstable/webos-tailscale.sh register|deregister|status HOST # Tailscale on a rooted LG webOS TV over SSH, started by a Homebrew Channel boot hook
```

Validate + format after changes:

```bash
git ls-files '*.sh' | xargs -n 1 bash -n
git ls-files '*.sh' | xargs shfmt -w -i 2
git ls-files '*.sh' | xargs shellcheck -S warning
git ls-files '*.fish' | xargs -n 1 fish -n
git ls-files '*.fish' ':!:.config/fish/completions/*' | xargs fish_indent -w
node scripts/sort-keybinds.js  # after editing keybindings.json
```

## Repo Mechanics

- **Manifests**: `.lnk` (cross-platform), `.lnk.darwin`, `.lnk.linux` — list paths to symlink into `$HOME`
- Add dotfile: place in directory, add path to matching manifest
- Paths are `$HOME`-relative
- Prefer symlinks; use idempotent ops (`mkdir -p`, `ln -sf`)

## Style

- 2-space indent, single newline at EOF, no trailing whitespace
- Bash: `set -euo pipefail`, `[[ ... ]]`, `"$var"`
- Fish: `set -l` (local), `set -gx` (exported)
- `keybindings.json`: must be sorted; `settings.json`: JSONC

## Safety

- Never run `install.sh`, `sysprefs.sh`, `fonts.sh` (destructive, require sudo); `install.sh` is allowed only on a fresh box, following `fleet/PROVISIONING.md`
- Preserve gitconfig signing
