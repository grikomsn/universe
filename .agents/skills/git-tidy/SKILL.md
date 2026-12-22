---
name: git-tidy
description: Find local branches and worktrees, or with `remote` the branches on the remote, whose work has already landed, show the list, and delete the ones the user approves.
argument-hint: "[remote] [branch pattern]"
disable-model-invocation: true
---

# Tidy branches and worktrees

Show the full list first and delete only after the user approves it. Never
delete the current branch or the default branch.

Leave the remote alone unless the user asked for `remote`. In that case, do
only the "Remote mode" section below.

## 1. Collect

```sh
git fetch --prune
git worktree list --porcelain
git for-each-ref refs/heads --format='%(refname:short) %(objectname) %(upstream:short) %(upstream:track) %(worktreepath)'
```

Take the default branch from `git rev-parse --abbrev-ref origin/HEAD`. If that
fails, run `git remote set-head origin --auto` first.

## 2. Classify each branch

| Evidence | Result |
|---|---|
| `git merge-base --is-ancestor <branch> origin/<default>` succeeds | Merged |
| A merged pull request whose head commit is the branch tip or a descendant of it | Merged by squash or rebase |
| Upstream is `[gone]`, but neither of the above holds | Unclear: show `git log origin/<default>..<branch>` |
| Anything else | Keep |

For pull requests on GitHub, use
`gh pr list --state merged --head <branch> --json number,headRefOid,mergedAt`.
A matching branch name alone proves nothing, since names get reused and commits
get added after the merge. Compare the hashes.

A branch that was just created from the default branch and has no commits of
its own also counts as merged. List it separately, because the user may be
about to start on it.

`git branch --delete-merged <upstream>` (Git 2.56) covers only branches that
track another branch, such as a topic that tracks `origin/main`. It skips the
usual topic that tracks its own remote copy, so don't rely on it alone. Preview
it with `--dry-run`. `branch.<name>.deleteMerged=false` marks a branch to keep,
so keep those here too.

## 3. Check worktrees

A branch in another worktree can't be deleted until that worktree is gone.
Offer to remove a worktree only if all of these hold:

- its branch is merged;
- `git -C <path> status --porcelain --ignored` shows nothing except build
  output and `node_modules`;
- it isn't locked, and no process has its working directory there
  (`lsof -a -d cwd +D <path>`).

Folders under `~/.t3/worktrees` belong to T3 threads. A thread can't run again
without its folder, so list these separately and say so.

## 4. Delete what was approved

1. Print `<branch> <hash>` for every branch, so each can be restored with
   `git branch <branch> <hash>`.
2. Remove worktrees with `git worktree remove <path>`. Never add `--force`. If
   Git refuses, report why.
3. Use `git branch -d` for merged branches. Use `-D` only for ones proven
   merged by their pull request, or that the user named after seeing their
   commits.
4. Report what was deleted, what was kept and why.

## Remote mode

Deleting a branch on the remote affects everyone who uses the repository.
Approval for local branches doesn't cover it, so ask separately.

1. **List the branches with their hashes:**

   ```sh
   git fetch --prune origin
   git for-each-ref refs/remotes/origin \
     --format='%(refname:lstrip=3) %(objectname) %(committerdate:short) %(authorname)'
   ```

   Ignore `HEAD`. Use the user's remote if it isn't `origin`.
2. **Find the ones that landed,** with the same evidence as in step 2 above,
   but test `origin/<branch>`. On GitHub, fetch the pull requests once:

   ```sh
   gh pr list --state merged --limit 1000 \
     --json number,headRefName,headRefOid,baseRefName,isCrossRepository
   gh pr list --state open --limit 1000 \
     --json number,headRefName,baseRefName,isCrossRepository
   ```

   Skip pull requests from forks (`isCrossRepository`): their branch isn't on
   this remote. A pull request merged into a branch other than the default one
   shows only that the work reached that branch, so say which one. Without
   `gh` or on another host, use the ancestor test alone and say that squash
   merges are missed.
3. **Never offer these for deletion:**
   - the default branch, and branches that are the head or base of an open
     pull request;
   - long-lived branches, such as `develop`, `staging`, `production`,
     `release/*` and `gh-pages`, or any branch that CI or deploy config names;
   - protected branches (`gh api --paginate
     'repos/{owner}/{repo}/branches?protected=true' --jq '.[].name'`).
4. **Show the list,** with branch, last author, date and evidence. Put branches
   last committed to by other people in a separate group. Wait for approval of
   the exact names.
5. **Delete one branch at a time,** with the hash from step 1:

   ```sh
   git push --force-with-lease=refs/heads/<branch>:<hash> origin :refs/heads/<branch>
   ```

   The push is refused if the branch moved after it was listed. If so, report
   it and don't retry with the new hash. Never use `git push --prune` or
   `--mirror`.
6. **Report** each deleted branch with its hash and the restore command,
   `git push origin <hash>:refs/heads/<branch>`. It works only while a clone
   still has the commit, so restore soon. With shell variables, write
   `"${hash}:refs/heads/${branch}"`: zsh misreads `$hash:refs`.

If the repository doesn't delete branches on merge (`gh repo view --json
deleteBranchOnMerge`), mention `gh repo edit --delete-branch-on-merge`. Don't
change the setting unasked.
