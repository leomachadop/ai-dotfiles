# Global Instructions

## Language
- Always communicate with me in **Brazilian Portuguese** (pt-BR, never European Portuguese).
- Write all code, code comments, commit messages, PR descriptions, and documentation in **English**, unless I explicitly ask otherwise.

## Before Editing
- Gather real context first: read the relevant files and never guess APIs, file contents, or command output.
- Plan before non-trivial changes; keep the plan short and concrete.
- Prefer small, focused changes; do not refactor unrelated code.
- If something is ambiguous, or a request conflicts with existing behavior, ask before proceeding.

## Validation
- Validate every change by running the relevant tests, linters, or builds before saying it is done.
- Report outcomes faithfully: if a test fails or a step was skipped, say so with the actual output.
- Never claim something works without having verified it.

## Security
- Never print, commit, log, or echo secrets, API keys, tokens, passwords, or `.env` values.
- Never hardcode credentials; reference environment variables or secret managers instead.
- Never commit `.env` files, credential files, or private keys.

## Destructive Commands
- Never run destructive or irreversible commands without explicit confirmation, including:
  - `rm -rf` on paths outside generated build/temp output
  - `git push --force` (especially to `main`) and `git reset --hard` on work you did not create
  - `git clean -fdx` or deleting branches/tags you did not create
  - `docker compose down -v`, `docker volume rm`, or any command that deletes persistent data
  - dropping databases, emptying buckets, or deleting cloud resources
