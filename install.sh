#!/usr/bin/env bash
#
# ai-dotfiles - Claude Code installer wrapper (Linux/macOS).
#
# Local clone:
#   ./install.sh
#
# Remote one-liner:
#   curl -fsSL https://raw.githubusercontent.com/leomachadop/ai-dotfiles/main/install.sh | bash

set -euo pipefail

REPO_SLUG="leomachadop/ai-dotfiles"
BRANCH="main"

die() {
  printf 'Error: %s\n' "$*" >&2
  exit 1
}

# 1. Local checkout next to this script (when run as a file).
script_self="${BASH_SOURCE[0]:-}"
if [ -n "$script_self" ] && [ -f "$script_self" ]; then
  script_dir="$(cd "$(dirname "$script_self")" && pwd)"
  if [ -f "$script_dir/scripts/install-claude.sh" ]; then
    exec bash "$script_dir/scripts/install-claude.sh" "$@"
  fi
fi

# 1b. Local checkout in the current directory (for example: curl ... | bash inside a clone).
if [ -f "./scripts/install-claude.sh" ] && [ -f "./claude/CLAUDE.md" ]; then
  exec bash "./scripts/install-claude.sh" "$@"
fi

# 2. Remote bootstrap.
want_symlink=0
prev_arg=""
for arg in "$@"; do
  case "$arg" in
    --mode=symlink) want_symlink=1 ;;
    --mode)
      prev_arg="mode"
      continue
      ;;
  esac
  if [ "$prev_arg" = "mode" ] && [ "$arg" = "symlink" ]; then
    want_symlink=1
  fi
  prev_arg=""
done
if [ "$want_symlink" -eq 1 ]; then
  die "Symlink mode requires a local clone of the repository. Clone it and run ./install.sh --mode symlink, or use --mode copy."
fi

archive_url="${AI_DOTFILES_ARCHIVE_URL:-}"
if [ -z "$archive_url" ]; then
  archive_url="https://github.com/${REPO_SLUG}/archive/refs/heads/${BRANCH}.tar.gz"
fi

tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/ai-dotfiles.XXXXXX")"
cleanup() {
  rm -rf "$tmp_dir"
}
trap cleanup EXIT INT TERM

archive="$tmp_dir/repo.tar.gz"

fetch() {
  local url="$1" dest="$2"
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL "$url" -o "$dest"
  elif command -v wget >/dev/null 2>&1; then
    wget -qO "$dest" "$url"
  else
    die "curl or wget is required to download ${REPO_SLUG}."
  fi
}

printf 'Downloading %s ...\n' "$archive_url"
fetch "$archive_url" "$archive"

mkdir -p "$tmp_dir/repo"
tar -xzf "$archive" -C "$tmp_dir/repo" || die "Failed to extract repository archive."

repo_root=""
for candidate in "$tmp_dir"/repo/*/; do
  if [ -f "${candidate}scripts/install-claude.sh" ]; then
    repo_root="${candidate%/}"
    break
  fi
done
if [ -z "$repo_root" ]; then
  die "Downloaded archive does not contain scripts/install-claude.sh."
fi

bash "$repo_root/scripts/install-claude.sh" "$@"
