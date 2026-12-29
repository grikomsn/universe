#!/usr/bin/env bash

set -euo pipefail

# migrate.sh - move this machine's lnk repo onto a rewritten remote history
# (git filter-repo, force push) and re-sync the dotfiles.
#
# Works in place: git-ignored files such as fleet/fleet.toml and Snatch's live
# folder stay where they are. The old commits stay on a backup branch, git
# refuses to touch files with uncommitted changes, and `lnk pull` keeps real
# files that block a link as *.lnk-backup.
#
# Usage: migrate.sh [--force]
# When both sides have commits the other lacks, it only reports them; --force
# then switches to the remote's history.

repo="$HOME/.config/lnk"
force=0

case "${1:-}" in
"") ;;
--force) force=1 ;;
*)
  echo "Usage: $0 [--force]" >&2
  exit 2
  ;;
esac

git -C "$repo" remote get-url origin >/dev/null || {
  echo "no lnk repo with an origin remote at $repo" >&2
  exit 1
}
cd "$repo"

git fetch --quiet origin
git remote set-head origin --auto >/dev/null
remote="$(git symbolic-ref --short refs/remotes/origin/HEAD)"
branch="$(git branch --show-current)"
if [[ "$branch" != "${remote#origin/}" ]]; then
  echo "on branch '${branch:-detached}'; switch to ${remote#origin/} first" >&2
  exit 1
fi

ahead="$(git rev-list --count "$remote..HEAD")"
behind="$(git rev-list --count "HEAD..$remote")"

if ((ahead && behind == 0)); then
  echo "Only unpushed commits here ($ahead); nothing to migrate."
  exit 0
fi

if ((ahead && behind)); then
  echo "Histories differ: $ahead commit(s) only here, $behind only on $remote."
  if ((force == 0)); then
    echo "Newest commits that are only here:"
    git --no-pager log --oneline -10 "$remote..HEAD"
    echo "If the remote was rewritten, rerun with --force to switch to it." >&2
    echo "If these are just unpushed commits, merge or rebase them instead." >&2
    exit 1
  fi
  old_head="$(git rev-parse HEAD)"
  backup="pre-migrate-$(date +%Y%m%d-%H%M%S)"
  # --keep, not --hard: stop instead of overwriting uncommitted changes.
  git reset --keep "$remote"
  git branch --no-track "$backup" "$old_head"
  echo "Switched to $remote; the old commits are on branch $backup."
fi

lnk pull
case "$(uname -s)" in
Darwin) lnk pull -H darwin ;;
Linux) lnk pull -H linux ;;
esac
