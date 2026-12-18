# ai-dotfiles

My personal, versioned source of truth for AI coding agent instructions, rules, and skills. One command installs them into Claude Code on any machine, and re-running it keeps everything updated without touching your other Claude Code data.

## Quick Start

**Windows** (PowerShell 5.1 or 7):

```powershell
irm https://raw.githubusercontent.com/leomachadop/ai-dotfiles/main/install.ps1 | iex
```

**Linux / macOS**:

```bash
curl -fsSL https://raw.githubusercontent.com/leomachadop/ai-dotfiles/main/install.sh | bash
```

Or clone the repo and run `.\install.ps1` (Windows) / `./install.sh` (Linux/macOS).

## What Gets Installed

| Repository file | Installed to | Notes |
| --- | --- | --- |
| `claude/CLAUDE.md` | `~/.claude/CLAUDE.md` | Global instructions: pt-BR replies, English artifacts, validation and safety rules |
| `claude/rules/git-and-pr.md` | `~/.claude/rules/git-and-pr.md` | Always loaded: branching, Conventional Commits, PR flow |
| `claude/rules/windows-docker.md` | `~/.claude/rules/windows-docker.md` | Loaded for `*.ps1`, `*.psm1`, `docker-compose*.yml`, `Dockerfile*` |
| `claude/rules/backend-java.md` | `~/.claude/rules/backend-java.md` | Loaded for `*.java`, `*.kt`, `pom.xml`, `build.gradle*` |
| `claude/rules/python-aws.md` | `~/.claude/rules/python-aws.md` | Loaded for `*.py`, `requirements*.txt`, `pyproject.toml` |
| `claude/skills/pr/SKILL.md` | `~/.claude/skills/pr/SKILL.md` | Skill `/pr`: validated PR creation workflow |
| `claude/skills/human-readme/SKILL.md` | `~/.claude/skills/human-readme/SKILL.md` | Skill `/human-readme`: rewrite docs for humans |

The installer also writes `~/.claude/.ai-dotfiles-manifest.json`, which records every file it manages.

## Usage

| Task | Windows | Linux / macOS |
| --- | --- | --- |
| Install or update | `.\install.ps1` | `./install.sh` |
| Preview changes (no writes) | `.\install.ps1 -DryRun` | `./install.sh --dry-run` |
| Uninstall managed files | `.\install.ps1 -Uninstall` | `./install.sh --uninstall` |
| Live-edit from a local clone | `.\install.ps1 -Mode Symlink` | `./install.sh --mode symlink` |
| Install to another directory | `.\install.ps1 -Target D:\my-claude` | `./install.sh --target ~/my-claude` |

- **Update:** re-run the installer. Unchanged files are skipped, changed managed files are updated, and managed files removed from the repo are cleaned up.
- **Flags on the one-liner (Linux / macOS):** `curl ... | bash -s -- --dry-run` (any flag works this way).
- **Modes:** `copy` is the default everywhere. `symlink` links to a local clone for live editing; it is not available from the remote one-liner, and on Windows it requires Developer Mode or an elevated prompt.

## Safety

- **Only managed files are touched.** The installer reads the manifest and only overwrites or removes paths listed there. Your `settings.json`, `settings.local.json`, credentials, `projects/`, `history.jsonl`, and any custom rules or skills are left alone.
- **Nothing is lost on overwrite.** If an existing `CLAUDE.md` (or a conflicting rule/skill file) was not installed by this repo, it is backed up to `<file>.bak.<timestamp>` first.
- **Dry run is write-free.** `-DryRun` / `--dry-run` creates no directories, files, backups, or manifest changes.
- **Uninstall is targeted.** `-Uninstall` / `--uninstall` removes only manifest-listed files, prunes empty managed skill folders, and keeps custom files and backups.
- **Symlink preflight.** If the system refuses symlinks, the installer stops before changing anything.

## Repository Layout

```text
claude/                   # Claude Code content installed into ~/.claude
  CLAUDE.md
  rules/*.md
  skills/<name>/SKILL.md
scripts/
  install-claude.ps1      # Windows installer (PowerShell 5.1 and 7+)
  install-claude.sh       # Linux/macOS installer (Bash)
install.ps1 / install.sh  # Thin wrappers: local clone or remote one-liner
tests/test_install.py     # Automated validation
```

The remote wrapper downloads the `main` archive to a temporary folder, runs the installer from there, and deletes the folder afterwards. Set `AI_DOTFILES_ARCHIVE_URL` to override the archive URL (mirrors, forks, offline tests).

## Development

```bash
python -m pip install pytest
python -m pytest -q
```

The suite checks PowerShell syntax (Windows PowerShell 5.1 and PowerShell 7 when available), Bash syntax, install and idempotency, dry-run, backups, preservation of unrelated files, manifest sync, uninstall, symlink mode, and the remote bootstrap flow. All installer tests use temporary directories and a temporary `HOME`; they never touch your real `~/.claude`.
