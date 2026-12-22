---
name: git-rewrite
description: Squash, fix up, reword, split or drop commits on the current branch with `git history`, with a backup ref and a check that no content was lost.
argument-hint: "<what to change, e.g. squash the last 3 commits>"
disable-model-invocation: true
---

# Rewrite commits

`git history` is experimental and changes between releases: `reword` and
`split` need Git 2.54, `fixup` 2.55, `drop` 2.56 and `squash` 2.98. Run
`git history -h` to see what this machine has.

## 1. Check first

- Stop if a merge, rebase, cherry-pick or bisect is in progress (`git status`).
- Resolve the target to a hash and show the user `git log --oneline` of the
  range. Ask only if the target is ambiguous.
- Ask before rewriting the default branch, or commits other people build on.
- See which branches contain the oldest commit you will change, and where they
  are checked out:

  ```sh
  git for-each-ref --contains <commit> \
    --format='%(refname:short) %(worktreepath)' refs/heads
  ```

- Save a backup: `git update-ref refs/backup/<branch>-<YYYYMMDD-HHMMSS> HEAD`.

## 2. Always choose `--update-refs`

- **`--update-refs=head`** is the choice to make by default. It moves only the
  current branch.
- **`--update-refs=branches`** is Git's own default. It also moves every other
  branch that contains the commit. Use it for a stack, and only when none of
  those branches is checked out in another worktree. Git moves such a branch
  without updating that worktree's files, so the old content shows up there as
  staged changes.

Add `--dry-run` to print the ref updates without applying them.

## 3. Run it

`core.editor` is `true` on these machines. A command that opens an editor
therefore succeeds without changing the message, so pass the message through a
file. Lines that start with `#` are stripped from it.

| Goal | Command |
|---|---|
| Squash, new message | `GIT_EDITOR="cp /abs/msg" git history squash --update-refs=head <base>..<tip>` |
| Squash, keep the oldest message | `git history squash --no-edit --update-refs=head <base>..<tip>` |
| Add staged changes to a commit | `git history fixup --update-refs=head <commit>` |
| Reword | `GIT_EDITOR="cp /abs/msg" git history reword --update-refs=head <commit>` |
| Drop | `git history drop --update-refs=head <commit>` |
| Split | see below |

`<base>` is the commit just below the oldest one to squash.

**Split** moves the chosen hunks into a new commit placed before the original.
To move whole files, answer `a` once per file. The editor opens twice, for the
new commit first and then the original, so `GIT_EDITOR` must be a small script
that copies a different message on each call:

```sh
printf 'a\n' | GIT_EDITOR=/abs/two-messages.sh \
  git history split --update-refs=head <commit> -- <file>
```

**No `squash` subcommand (before 2.98):**

```sh
new=$(git commit-tree "<tip>^{tree}" -p <base> -F /abs/msg)
git rebase --no-update-refs --onto "$new" <tip>
```

`commit-tree` ignores `commit.gpgSign`, so add `-S` when that is on. It also
makes you the author. Set `GIT_AUTHOR_NAME`, `GIT_AUTHOR_EMAIL` and
`GIT_AUTHOR_DATE` from the oldest commit if someone else wrote it.

**When it refuses:** `git history` aborts, with nothing changed, if a replay
would conflict or would have to replay a merge commit. Use `git rebase` then
(`--rebase-merges` for merges).

## 4. Verify and report

- Squash, reword and split must not change content:
  `git diff --quiet <backup> HEAD`.
- For fixup and drop, read `git diff <backup> HEAD`. It must show only the
  intended change.
- Show `git range-diff <base> <backup> HEAD` or the new `git log --oneline`.
- Give the undo command, `git reset --keep <backup>`, and leave the backup ref.
- Push only if asked, with
  `git push --force-with-lease --force-if-includes`.
