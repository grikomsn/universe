---
name: git-conflicts
description: Resolve the conflicts of an in-progress merge, rebase, cherry-pick, revert or stash pop, check the result, and continue the operation.
argument-hint: "[path or guidance, e.g. prefer our lockfile]"
disable-model-invocation: true
---

# Resolve conflicts

Don't run `--abort`, `--skip`, `git reset` or `git checkout --ours/--theirs`
on whole paths unless the user agrees. They throw work away.

## 1. Understand both sides

- `git status` names the operation and the unmerged paths.
- `git diff` shows the conflicts. Markers use `zdiff3`: the part between
  `|||||||` and `=======` is the common ancestor, and lines that both sides
  share at the edges are moved outside the markers.
- `git log --merge -p -- <path>` shows the commits that touched the path.
- **Rebase swaps the sides.** During a rebase, "ours" (`HEAD`) is the branch
  you are rebasing onto and "theirs" is your own commit.

Say in a sentence what each side was trying to do before you edit.

## 2. Resolve

1. **Reused resolutions.** `rerere` is on, so Git may have filled in an earlier
   resolution. Review it. If it is wrong, run `git rerere forget <path>`, then
   `git checkout -m -- <path>`.
2. **Syntax-aware pass.** Preview with `mergiraf solve -p <path>`. If the
   output is right, run `mergiraf solve --keep-backup=false <path>`. Read the
   result even when it reports success: it can duplicate lines, such as
   imports.
3. **By hand.** Keep the intent of both sides. Ask the user when they
   contradict each other.
4. **Generated files.** For lockfiles, resolve the manifest first, then
   regenerate the lockfile with its package manager.

To start a file over, use `git checkout -m -- <path>`. It recreates the
conflict and discards your edits to that file. Git 2.98 also restores the
original branch names in the markers.

## 3. Check and stage

- Run the project's build, type check or relevant tests.
- Look for semantic conflicts outside the marked lines, such as a caller of a
  function the other side renamed.
- Stage with `git add --resolved` (Git 2.56). It stages only the conflicted
  paths and refuses if markers remain. On older versions, run
  `git diff --check`, then `git add <paths>`.

## 4. Continue

- Finish with `git merge|rebase|cherry-pick|revert --continue`. A rebase can
  stop again at the next commit, so repeat from step 1.
- `git stash pop` has no `--continue`. After a conflict the stash entry is
  kept. Drop it only after the user confirms the result.
- Report each file, how it was resolved, and which choices need a second look.
  Don't push unless asked.
