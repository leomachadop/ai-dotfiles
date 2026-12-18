---
name: pr
description: Open or update a pull request for the current branch. Validates tests and linters, enforces Conventional Commits, pushes the branch, and runs gh pr create with a concise summary and validation checklist. Use when the user asks to create, open, update, or prepare a PR.
---

# Pull Request Workflow

Create a clean, validated pull request for the current branch.

## 1. Check the branch

- Run `git status` and `git branch --show-current`.
- If on `main`, stop and create a feature or fix branch (`feat/<short-name>` or `fix/<short-name>`) before committing.
- Make sure the working tree changes belong to this PR; do not stage unrelated files.

## 2. Understand the change

- Run `git log --oneline main..HEAD` and `git diff --stat main...HEAD`.
- Read the full diff (`git diff main...HEAD`) so the PR summary is accurate.

## 3. Validate

- Run the project's tests, linters, and type checks. Discover them from the repository (`package.json`, `Makefile`, `pyproject.toml`, `pom.xml`, `build.gradle`, CI config).
- Fix failures before proceeding. Do not open a PR with failing checks unless the user explicitly accepts it.

## 4. Commit remaining work

- Use Conventional Commits: `feat:`, `fix:`, `docs:`, `refactor:`, `chore:`, `test:`.
- Verify the staged diff contains no secrets, `.env` files, or build artifacts.

## 5. Push

- Run `git push -u origin <branch>`.
- Never force-push to `main`; use `--force-with-lease` only on your own branch when truly needed.

## 6. Create or update the PR

- Check for an existing PR: `gh pr view --json number,url,title`.
- If none exists, run `gh pr create --base main --title "<type>: <summary>" --body "<body>"`.
- If one exists, update it with `gh pr edit` instead of creating a duplicate.
- The PR body must contain:
  - **Summary**: concise bullets describing what changed and why.
  - **Validation**: checklist of the tests, linters, and manual checks actually run, with results.
  - A short note on anything intentionally left out or needing reviewer attention.
- End the body with: `🤖 Generated with [Claude Code](https://claude.com/claude-code)`

## 7. Report

- Return the PR URL to the user and summarize the validation results honestly.
