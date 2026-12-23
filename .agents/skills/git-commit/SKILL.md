---
name: git-commit
description: Stage and commit changes to git with a reviewed, Conventional-Commits message generated from the actual diff. Use this whenever the user wants to commit, save, or check in changes — phrasings like "commit this", "commit these changes", "save my work to git", "add and commit", even when they don't name the skill.
---

# Git Commit

Create a clean, Conventional-Commits commit from the **actual diff**, always getting user
confirmation before staging or committing.

## Hard rules

1. **Inspect ground truth first.** Check `git status`, `git diff`, `git diff --staged`,
   and `git branch --show-current` — and read any untracked files to be committed. If
   there is nothing to commit, stop and tell the user.
2. **Never stage unsafe files.** Watch for secrets (API keys, `.env`, private keys), large
   binaries/build artifacts, conflict markers, or generated directories that should be
   gitignored (`node_modules/`, `.venv/`, etc.). If found, stop and ask the user to
   resolve them before proceeding.
3. **Stage deliberately.** Never blindly run `git add -A` or `git add .`. If unrelated
   changes are present and the user didn't specify scope, ask whether to include them,
   split them, or commit only what's already staged.
4. **Confirm before writing to git history.** Before running `git add` or `git commit`,
   show the user:
   - the current branch (flag it and offer to branch first if it's `main`/`master` or a
     protected/release branch),
   - the exact list of files to commit, and
   - the full proposed commit message.

   Wait for explicit confirmation. If the user asks for adjustments, revise and confirm
   again.
5. **Commit only — never push.** After committing, report the short hash, subject, and
   branch, then stop. If a pre-commit hook fails or modifies files, report what happened
   and let the user decide rather than retrying in a loop.

## Commit message style

- Write in **English** using Conventional Commits:
  `type(optional scope): imperative summary`
  (`feat`, `fix`, `docs`, `style`, `refactor`, `perf`, `test`, `build`, `ci`, `chore`,
  `revert`).
- Subject: imperative mood, ≤ 50 characters, no trailing period.
- Body: explain **what** changed and **why** (not how); wrap around 72 characters; omit
  for trivial one-line changes. Include footers (e.g. `Refs: #123`, `BREAKING CHANGE:`)
  only when relevant.
