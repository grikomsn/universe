# Agent Guidelines

Repo structure: `scripts/`, `fixes/`, `.config/fish/`, `darwin.lnk/`, `linux.lnk/`, `fleet/` (multi-machine management entrypoint, see `fleet/AGENTS.md`; skill in `fleet/skill`, linked at `.agents/skills/fleet`; private inventory in git-ignored `fleet/fleet.toml`, tracked example at `fleet/fleet.example.toml`)

## Commands

```bash
lnk pull                      # apply dotfiles
lnk pull -H darwin           # macOS only
lnk pull -H linux            # Linux only
brew bundle --global         # update Homebrew packages
bash scripts/vscode.sh        # setup VS Code-compatible editors
bash scripts/vscode-migrate.sh # migrate filesystem links
bash scripts/vscode-sync.sh   # sync extensions
bash scripts/vscode-bisect.sh # check drift
bash scripts/skills-restore.sh # restore skills from .agents/.skill-lock.json
bash scripts/skills-link.sh   # link personal skills into extra Claude profiles (~/.claude_*/skills)
bash scripts/claude-memory-sync.sh # sync Claude auto-memories across ~/.claude and ~/.claude_*/ (canonical: ~/.claude/memories)
python3 scripts/claude-memory-sync-peers.py [--dry-run] # two-way sync of that store with fleet peers over rex (3-way merge, backups in ~/.cache/claude-memory-sync)
python3 scripts/claude-json-clean.py [--apply] # prune dead projects/worktree sessions/repo paths/bridge placeholders from ~/.claude*/.claude.json (dry run by default)
bash scripts/completions.sh   # regenerate gitignored fish completions
bash scripts/spotlight-exclude.sh [PATH...] # exclude noisy folders from Spotlight via mdexclude (installs it if missing)
bash scripts/unstable/headless-x11.sh register|deregister|status # virtual X11 display (Xvfb + openbox) on headless Linux
bash scripts/unstable/vnc-tailscale-only.sh register|deregister|status [--ssh] # allow VNC (and SSH) only from the tailnet: pf on macOS, firewalld on Linux
bash scripts/prized-t3.sh up|attach|detach|status|down NAME # Prized box as a linked T3 env here + on fleet main machines (via rex)
t3 workflow start prized-box --key NAME --input '{"name":"NAME"}' # same, as a durable T3 workflow (.t3/workflows)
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

- Never run `install.sh`, `sysprefs.sh`, `fonts.sh` (destructive, require sudo)
- Preserve gitconfig signing
