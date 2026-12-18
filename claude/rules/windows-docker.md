---
paths:
  - "**/*.ps1"
  - "**/*.psm1"
  - "**/docker-compose*.yml"
  - "**/Dockerfile*"
---

# Windows & Docker

## PowerShell
- Target Windows PowerShell 5.1 as well as PowerShell 7. Never assume PS 7-only syntax (`??`, `??=`, `&&`, `||`, ternary `? :`, `ForEach-Object -Parallel`).
- Avoid `Expand-Archive -Force` quirks on PS 5.1; prefer `[System.IO.Compression.ZipFile]::ExtractToDirectory` for zip extraction.
- Under `$ErrorActionPreference = 'Stop'`, native commands such as `docker` and `docker compose` can write progress to `stderr`, which PS 5.1 may turn into a terminating error.
  - Wrap native calls: temporarily set `$ErrorActionPreference = 'Continue'` (or redirect `2>&1`), capture `$LASTEXITCODE` explicitly, then restore and act on the exit code.
  ```powershell
  function Invoke-Native {
      param([string]$FilePath, [string[]]$Arguments)
      $previous = $ErrorActionPreference
      $ErrorActionPreference = 'Continue'
      try {
          & $FilePath @Arguments 2>&1 | ForEach-Object { "$_" }
          $code = $LASTEXITCODE
      } finally {
          $ErrorActionPreference = $previous
      }
      if ($code -ne 0) { throw "$FilePath exited with code $code" }
  }
  ```
- Use `$PSScriptRoot` and `Join-Path` for paths; never depend on the current working directory.
- Make scripts idempotent: check before creating, overwriting, or deleting.

## Docker
- Never overwrite an existing `.env` file; create it from `.env.example` only when it is missing.
- Never delete host state or mounted data directories (volumes, databases, uploads).
- Never run `docker compose down -v`, `docker volume rm`, or similar volume-destroying commands without explicit confirmation.
- Keep secrets out of Dockerfiles and compose files; pass them via environment variables or Docker secrets.
- Pin image tags when practical; avoid `latest` in production compose files.
