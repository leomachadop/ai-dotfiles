# Git & Pull Requests

## Branching
- Always work on a feature or fix branch created from `main` (for example `feat/<short-name>` or `fix/<short-name>`).
- Never commit directly to `main`. If you are on `main`, create a branch before committing.
- Keep each branch focused on one change.

## Commits
- Follow Conventional Commits:
  - `feat:` new feature
  - `fix:` bug fix
  - `docs:` documentation only
  - `refactor:` code change that neither fixes a bug nor adds a feature
  - `test:` adding or fixing tests
  - `chore:` build, tooling, dependencies, maintenance
- Use the imperative mood, lowercase subject, no trailing period, subject under ~72 characters.
- Add a body explaining the "why" when it is not obvious from the diff.
- Commit only files related to the change; never stage secrets, `.env` files, or build artifacts.

## Pull Requests
- Open PRs with `gh pr create` targeting `main`.
- Use a Conventional Commit-style title and a body containing:
  - **Summary**: concise bullets describing what changed and why.
  - **Validation**: checklist of the tests, linters, and manual checks actually run.
- Never force-push to `main`; use `--force-with-lease` only on your own branch when necessary.
- Do not merge a PR unless explicitly asked.
