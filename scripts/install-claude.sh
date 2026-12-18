#!/usr/bin/env bash
#
# ai-dotfiles - Claude Code installer (Linux/macOS)
#
# Syncs claude/ from this repository into ~/.claude:
#   claude/CLAUDE.md -> ~/.claude/CLAUDE.md
#   claude/rules/**  -> ~/.claude/rules/**
#   claude/skills/** -> ~/.claude/skills/**
#
# Only files listed in ~/.claude/.ai-dotfiles-manifest.json are ever
# overwritten or removed. Unrelated Claude Code files (settings.json,
# credentials, projects, history, user rules and skills) are never touched.

set -euo pipefail

TOOL_NAME="ai-dotfiles"
MANIFEST_NAME=".ai-dotfiles-manifest.json"

MODE="copy"
TARGET="${HOME}/.claude"
DRY_RUN=0
UNINSTALL=0

OLD_MANAGED=()
NEW_MANAGED=()
SOURCE_FILES=()
SOURCE_ROOT=""

usage() {
  cat <<'EOF'
Usage: install-claude.sh [options]

Install, update, or uninstall the ai-dotfiles Claude Code configuration.

Options:
  --mode <copy|symlink>  How files are installed (default: copy).
                         symlink links to this repository; requires a local clone.
  --target <dir>         Target Claude directory (default: $HOME/.claude).
  --dry-run              Show planned actions without changing anything.
  --uninstall            Remove only files managed by this repository.
  -h, --help             Show this help.

Examples:
  ./install.sh
  ./install.sh --mode symlink
  ./install.sh --dry-run
  ./install.sh --uninstall
EOF
}

die() {
  printf 'Error: %s\n' "$*" >&2
  exit 1
}

log_step() {
  printf '[%s] %s\n' "$1" "$2"
}

normalize_dir() {
  local p="$1"
  case "$p" in
    /*|[A-Za-z]:/*) ;;
    *) p="$PWD/$p" ;;
  esac
  while [ "${#p}" -gt 1 ] && [ "${p%/}" != "$p" ]; do
    p="${p%/}"
  done
  printf '%s\n' "$p"
}

# --- Argument parsing -------------------------------------------------------

while [ $# -gt 0 ]; do
  case "$1" in
    --mode)
      [ $# -ge 2 ] || die "--mode requires a value (copy or symlink)"
      MODE="$2"
      shift 2
      ;;
    --mode=*)
      MODE="${1#*=}"
      shift
      ;;
    --target)
      [ $# -ge 2 ] || die "--target requires a path"
      TARGET="$2"
      shift 2
      ;;
    --target=*)
      TARGET="${1#*=}"
      shift
      ;;
    --dry-run|-n)
      DRY_RUN=1
      shift
      ;;
    --uninstall)
      UNINSTALL=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      die "Unknown option: $1 (use --help)"
      ;;
  esac
done

case "$MODE" in
  copy|symlink) ;;
  *) die "Invalid --mode '$MODE' (expected copy or symlink)" ;;
esac

TARGET="$(normalize_dir "$TARGET")"
MANIFEST_PATH="$TARGET/$MANIFEST_NAME"

# --- Manifest helpers -------------------------------------------------------

manifest_has_valid_tool() {
  local file="$1"
  grep -Eq '"tool"[[:space:]]*:[[:space:]]*"ai-dotfiles"' "$file"
}

manifest_read_files() {
  local file="$1"
  sed -n '/"managedFiles"[[:space:]]*:[[:space:]]*\[/,/\]/p' "$file" \
    | sed -n 's/^[[:space:]]*"\([^"]*\)"[,]\{0,1\}[[:space:]]*$/\1/p'
}

load_manifest() {
  local file="$1"
  OLD_MANAGED=()
  if [ ! -f "$file" ]; then
    return 1
  fi
  if ! manifest_has_valid_tool "$file"; then
    die "Manifest '$file' was not created by $TOOL_NAME. Refusing to continue."
  fi
  local content line
  content="$(manifest_read_files "$file")" || true
  while IFS= read -r line; do
    if [ -n "$line" ]; then
      OLD_MANAGED+=("$line")
    fi
  done <<< "$content"
  return 0
}

write_manifest() {
  local tmp="$MANIFEST_PATH.tmp.$$"
  local i=0 count="${#NEW_MANAGED[@]}" rel
  {
    printf '{\n'
    printf '  "tool": "%s",\n' "$TOOL_NAME"
    printf '  "schemaVersion": 1,\n'
    printf '  "mode": "%s",\n' "$MODE"
    printf '  "managedFiles": [\n'
    for rel in ${NEW_MANAGED[@]+"${NEW_MANAGED[@]}"}; do
      i=$((i + 1))
      if [ "$i" -lt "$count" ]; then
        printf '    "%s",\n' "$rel"
      else
        printf '    "%s"\n' "$rel"
      fi
    done
    printf '  ]\n'
    printf '}\n'
  } > "$tmp"
  mv -f "$tmp" "$MANIFEST_PATH"
}

validate_relative_path() {
  local rel="$1"
  if [ -z "$rel" ]; then
    die "Invalid manifest entry: empty path."
  fi
  case "$rel" in
    /*|[A-Za-z]:/*)
      die "Invalid manifest entry '$rel': absolute paths are not allowed."
      ;;
  esac
  case "/$rel/" in
    */../*)
      die "Invalid manifest entry '$rel': path traversal is not allowed."
      ;;
  esac
}

# --- File helpers -----------------------------------------------------------

array_contains() {
  local needle="$1"
  shift
  local item
  for item in "$@"; do
    if [ "$item" = "$needle" ]; then
      return 0
    fi
  done
  return 1
}

path_exists() {
  local p="$1"
  [ -e "$p" ] || [ -L "$p" ]
}

path_points_to() {
  local link="$1" expected="$2"
  [ -L "$link" ] || return 1
  local actual
  actual="$(readlink "$link")" || return 1
  case "$actual" in
    /*|[A-Za-z]:/*) ;;
    *) actual="$(dirname "$link")/$actual" ;;
  esac
  [ "$actual" = "$expected" ]
}

remove_entry() {
  local p="$1"
  if [ -L "$p" ]; then
    rm -f "$p"
  elif [ -d "$p" ]; then
    die "Refusing to remove directory '$p'; expected a file or symlink."
  elif [ -e "$p" ]; then
    rm -f "$p"
  fi
}

new_backup_path() {
  local path="$1"
  local stamp candidate n=1
  stamp="$(date +%Y%m%d-%H%M%S)"
  candidate="${path}.bak.${stamp}"
  while [ -e "$candidate" ] || [ -L "$candidate" ]; do
    candidate="${path}.bak.${stamp}-${n}"
    n=$((n + 1))
  done
  printf '%s\n' "$candidate"
}

backup_existing() {
  local dest="$1"
  local backup
  backup="$(new_backup_path "$dest")"
  if [ -L "$dest" ] && [ ! -e "$dest" ]; then
    printf 'dangling symlink originally pointed to: %s\n' "$(readlink "$dest")" > "$backup"
  else
    cp -f "$dest" "$backup"
  fi
  printf '%s\n' "$backup"
}

prune_empty_parents() {
  local file="$1"
  local rules_dir="$TARGET/rules"
  local skills_dir="$TARGET/skills"
  local d
  d="$(dirname "$file")"
  while [ "$d" != "$rules_dir" ] && [ "$d" != "$skills_dir" ] && [ "$d" != "$TARGET" ] && [ "$d" != "/" ] && [ "$d" != "." ]; do
    case "$d" in
      "$rules_dir"/*|"$skills_dir"/*) ;;
      *) break ;;
    esac
    rmdir "$d" 2>/dev/null || break
    d="$(dirname "$d")"
  done
}

# --- Source files -----------------------------------------------------------

collect_source_files() {
  SOURCE_FILES=()
  local script_dir
  script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  SOURCE_ROOT="$(cd "$script_dir/.." && pwd)"
  local claude_dir="$SOURCE_ROOT/claude"
  if [ ! -f "$claude_dir/CLAUDE.md" ]; then
    die "Cannot find '$claude_dir/CLAUDE.md'. Run this script from a clone of the ai-dotfiles repository (or use install.sh)."
  fi
  SOURCE_FILES+=("CLAUDE.md")
  local sub dir listing line
  for sub in rules skills; do
    dir="$claude_dir/$sub"
    [ -d "$dir" ] || continue
    listing="$(cd "$dir" && find . -type f | sed 's|^\./||' | LC_ALL=C sort)"
    while IFS= read -r line; do
      if [ -n "$line" ]; then
        SOURCE_FILES+=("$sub/$line")
      fi
    done <<< "$listing"
  done
}

desired_action() {
  # Prints one of: create, update, unchanged, backup-and-create
  local dest="$1" src="$2" is_managed="$3"
  if ! path_exists "$dest"; then
    printf 'create\n'
    return 0
  fi
  if [ -d "$dest" ] && [ ! -L "$dest" ]; then
    die "Cannot install '$dest': a directory exists at that path."
  fi
  local is_link=0 points=0
  if [ -L "$dest" ]; then
    is_link=1
    if path_points_to "$dest" "$src"; then
      points=1
    fi
  fi
  if [ "$MODE" = "symlink" ]; then
    if [ "$is_link" -eq 1 ] && [ "$points" -eq 1 ]; then
      printf 'unchanged\n'
      return 0
    fi
    if [ "$is_managed" -eq 1 ] || [ "$points" -eq 1 ]; then
      printf 'update\n'
      return 0
    fi
    printf 'backup-and-create\n'
    return 0
  fi
  if [ "$is_link" -eq 1 ]; then
    if [ "$is_managed" -eq 1 ] || [ "$points" -eq 1 ]; then
      printf 'update\n'
      return 0
    fi
    printf 'backup-and-create\n'
    return 0
  fi
  if cmp -s "$src" "$dest"; then
    printf 'unchanged\n'
    return 0
  fi
  if [ "$is_managed" -eq 1 ]; then
    printf 'update\n'
    return 0
  fi
  printf 'backup-and-create\n'
}

can_create_symlinks() {
  local dir probe_src probe_link result=1
  dir="$(mktemp -d "${TMPDIR:-/tmp}/ai-dotfiles-linktest.XXXXXX" 2>/dev/null)" || return 1
  probe_src="$dir/source.txt"
  probe_link="$dir/link.txt"
  printf 'probe\n' > "$probe_src"
  if ln -s "$probe_src" "$probe_link" 2>/dev/null && [ -L "$probe_link" ]; then
    result=0
  fi
  rm -rf "$dir"
  return "$result"
}

# --- Commands ---------------------------------------------------------------

do_uninstall() {
  if ! load_manifest "$MANIFEST_PATH"; then
    printf 'No manifest found at %s. Nothing to uninstall.\n' "$MANIFEST_PATH"
    return 0
  fi
  local rel dest removed=0
  # Validate every manifest entry before removing anything.
  for rel in ${OLD_MANAGED[@]+"${OLD_MANAGED[@]}"}; do
    validate_relative_path "$rel"
  done
  for rel in ${OLD_MANAGED[@]+"${OLD_MANAGED[@]}"}; do
    dest="$TARGET/$rel"
    if path_exists "$dest"; then
      if [ "$DRY_RUN" -eq 1 ]; then
        log_step "dry-run" "remove $rel"
      else
        remove_entry "$dest"
        prune_empty_parents "$dest"
        log_step "remove" "$rel"
      fi
      removed=$((removed + 1))
    fi
  done
  if [ "$DRY_RUN" -eq 1 ]; then
    log_step "dry-run" "remove $MANIFEST_NAME"
    printf 'Dry run complete. No changes were made.\n'
  else
    rm -f "$MANIFEST_PATH"
    log_step "remove" "$MANIFEST_NAME"
    printf 'Uninstalled %d managed file(s) from %s.\n' "$removed" "$TARGET"
  fi
}

do_install() {
  collect_source_files
  load_manifest "$MANIFEST_PATH" || true

  for rel in ${OLD_MANAGED[@]+"${OLD_MANAGED[@]}"}; do
    validate_relative_path "$rel"
  done

  if [ "$MODE" = "symlink" ] && [ "$DRY_RUN" -eq 0 ]; then
    if ! can_create_symlinks; then
      die "Symlink mode requires permission to create symbolic links. Enable symlink support or use --mode copy."
    fi
  fi

  local rel src dest parent action backup is_managed
  local created=0 updated=0 unchanged=0 backed_up=0 removed=0

  printf 'ai-dotfiles - Claude Code installer\n'
  printf '  source : %s\n' "$SOURCE_ROOT"
  printf '  target : %s\n' "$TARGET"
  printf '  mode   : %s\n' "$MODE"
  if [ "$DRY_RUN" -eq 1 ]; then printf '  dry-run: yes\n'; else printf '  dry-run: no\n'; fi

  if [ "$DRY_RUN" -eq 0 ] && [ ! -d "$TARGET" ]; then
    mkdir -p "$TARGET"
  fi

  NEW_MANAGED=()
  for rel in ${SOURCE_FILES[@]+"${SOURCE_FILES[@]}"}; do
    src="$SOURCE_ROOT/claude/$rel"
    dest="$TARGET/$rel"
    parent="$(dirname "$dest")"
    is_managed=0
    if array_contains "$rel" ${OLD_MANAGED[@]+"${OLD_MANAGED[@]}"}; then
      is_managed=1
    fi
    action="$(desired_action "$dest" "$src" "$is_managed")"
    NEW_MANAGED+=("$rel")
    case "$action" in
      unchanged)
        if [ "$DRY_RUN" -eq 1 ]; then
          log_step "dry-run" "unchanged $rel"
        else
          log_step "unchanged" "$rel"
        fi
        unchanged=$((unchanged + 1))
        ;;
      *)
        if [ "$DRY_RUN" -eq 1 ]; then
          if [ "$action" = "backup-and-create" ]; then
            backup="$(new_backup_path "$dest")"
            log_step "dry-run" "backup $rel -> $(basename "$backup")"
          fi
          if [ "$action" = "update" ]; then
            log_step "dry-run" "update $rel"
          else
            log_step "dry-run" "create $rel"
          fi
        else
          mkdir -p "$parent"
          if [ "$action" = "backup-and-create" ]; then
            backup="$(backup_existing "$dest")"
            log_step "backup" "$rel -> $(basename "$backup")"
            backed_up=$((backed_up + 1))
            remove_entry "$dest"
            action="create"
          fi
          if [ "$action" = "update" ]; then
            remove_entry "$dest"
            log_step "update" "$rel"
            updated=$((updated + 1))
          else
            log_step "create" "$rel"
            created=$((created + 1))
          fi
          if [ "$MODE" = "symlink" ]; then
            ln -s "$src" "$dest"
          else
            cp -f "$src" "$dest"
          fi
        fi
        ;;
    esac
  done

  # Remove files that were managed by a previous run but no longer exist in the repository.
  for rel in ${OLD_MANAGED[@]+"${OLD_MANAGED[@]}"}; do
    if array_contains "$rel" ${NEW_MANAGED[@]+"${NEW_MANAGED[@]}"}; then
      continue
    fi
    dest="$TARGET/$rel"
    if path_exists "$dest"; then
      if [ "$DRY_RUN" -eq 1 ]; then
        log_step "dry-run" "remove $rel"
      else
        remove_entry "$dest"
        prune_empty_parents "$dest"
        log_step "remove" "$rel (no longer in repository)"
      fi
      removed=$((removed + 1))
    fi
  done

  if [ "$DRY_RUN" -eq 1 ]; then
    log_step "dry-run" "write manifest $MANIFEST_NAME"
    printf 'Dry run complete. %d file(s) would be managed.\n' "${#NEW_MANAGED[@]}"
    return 0
  fi

  write_manifest
  log_step "manifest" "$MANIFEST_NAME (${#NEW_MANAGED[@]} managed files)"
  printf 'Done. %d created, %d updated, %d unchanged, %d backed up, %d removed.\n' "$created" "$updated" "$unchanged" "$backed_up" "$removed"
}

if [ -f "$TARGET" ]; then
  die "Target '$TARGET' is a file, not a directory."
fi

if [ "$UNINSTALL" -eq 1 ]; then
  do_uninstall
  exit 0
fi

do_install
