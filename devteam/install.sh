#!/usr/bin/env bash
# devteam installer — installs the devteam OpenCode V2 agent team.
# The package is this script's own directory: every *.md next to it is a role.
# Usage: install.sh [--global | --project [path]] [--roles id[,id...]] [--set-default-agent]
#                   [--uninstall [--roles id[,id...]]] [--help]

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GLOBAL_AGENTS="$HOME/.config/opencode/agents"
GLOBAL_CONFIG="$HOME/.config/opencode/opencode.json"

SCOPE=""
PROJECT_DIR=""
ROLES_SPECIFIED=0
UNINSTALL=0
SET_DEFAULT=0
AGENTS_DIR=""
SCOPE_ROOT=""
CONFIG=""
ALL_ROLES=()
ROLE_DESC=()
REQUESTED=()
SELECTED=()

usage() {
  cat <<'EOF'
Usage: install.sh [--global | --project [path]] [--roles id[,id...]] [--set-default-agent]
                  [--uninstall [--roles id[,id...]]] [--help]

Installs the devteam agent team into OpenCode (global or project scope).
Without flags, the installer asks interactively.
EOF
}

die() { echo "error: $1" >&2; exit 1; }

load_roles() {
  local f base desc
  ALL_ROLES=()
  ROLE_DESC=()
  for f in "$SCRIPT_DIR"/*.md; do
    [ -e "$f" ] || die "no agent files (*.md) found in $SCRIPT_DIR"
    base="$(basename "$f" .md)"
    desc="$(grep -m1 '^description: ' "$f" | sed 's/^description:[[:space:]]*//' || true)"
    ALL_ROLES+=("$base")
    ROLE_DESC+=("$desc")
  done
}

array_contains() {
  local want="$1"; shift
  local x
  for x in "$@"; do
    if [ "$x" = "$want" ]; then
      return 0
    fi
  done
  return 1
}

trim_space() {
  local value="$1"
  value="${value#"${value%%[![:space:]]*}"}"
  printf '%s' "${value%"${value##*[![:space:]]}"}"
}

parse_role_ids() {
  local rest="$1" id key LC_ALL=C
  local seen=()
  REQUESTED=()
  while :; do
    id="$(trim_space "${rest%%,*}")"
    case "$id" in
      '') die "empty role id in --roles" ;;
      [!a-zA-Z0-9]*|*[!a-zA-Z0-9_-]*) die "invalid role id '$id' in --roles" ;;
    esac
    if ! array_contains "$id" ${REQUESTED[@]+"${REQUESTED[@]}"}; then
      key="$(printf '%s' "$id" | tr '[:upper:]' '[:lower:]')"
      if array_contains "$key" ${seen[@]+"${seen[@]}"}; then
        die "conflicting role ID casing in --roles: $id"
      fi
      seen+=("$key")
      REQUESTED+=("$id")
    fi
    case "$rest" in
      *,*) rest="${rest#*,}" ;;
      *) break ;;
    esac
  done
}

parse_args() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --global)
        SCOPE="global"
        ;;
      --project)
        SCOPE="project"
        if [ $# -ge 2 ] && [ "${2:0:1}" != "-" ]; then
          PROJECT_DIR="$2"
          shift
        fi
        ;;
      --roles)
        [ $# -ge 2 ] || die "--roles requires an argument"
        parse_role_ids "$2"
        ROLES_SPECIFIED=1
        shift
        ;;
      --set-default-agent) SET_DEFAULT=1 ;;
      --uninstall) UNINSTALL=1 ;;
      --help|-h) usage; exit 0 ;;
      *) usage >&2; die "unknown argument: $1" ;;
    esac
    shift
  done
}

resolve_scope() {
  if [ -z "$SCOPE" ]; then
    [ -t 0 ] || die "no scope selected (use --global or --project)"
    local ans=""
    printf "Install scope — [g]lobal (%s) or [p]roject (current directory)? " "$GLOBAL_AGENTS"
    read -r ans || ans=""
    case "$ans" in
      g*|G*) SCOPE="global" ;;
      p*|P*) SCOPE="project" ;;
      *) die "no scope selected (use --global or --project)" ;;
    esac
  fi
  if [ "$SCOPE" = "global" ]; then
    SCOPE_ROOT="$HOME"
    AGENTS_DIR="$GLOBAL_AGENTS/devteam"
    CONFIG="$GLOBAL_CONFIG"
  else
    if [ -z "$PROJECT_DIR" ] && [ -t 0 ]; then
      local p=""
      read -r -p "Project path [Enter = current directory]: " p || p=""
      if [ -n "$p" ]; then
        PROJECT_DIR="${p/#\~/$HOME}"
      fi
    fi
    local proj="${PROJECT_DIR:-$PWD}"
    if [ ! -d "$proj" ]; then
      die "project path does not exist: $proj"
    fi
    [[ "$proj" != -* ]] || proj="./$proj"
    SCOPE_ROOT="$proj"
    AGENTS_DIR="$proj/.opencode/agents/devteam"
    CONFIG="$proj/opencode.json"
  fi
}

check_agents_dir() {
  # The chosen project/home is the root; none of its installer subdirectories
  # can redirect role or record operations to a different location.
  local path="$SCOPE_ROOT" component
  local components=(.opencode agents devteam)
  if [ "$SCOPE" = "global" ]; then
    components=(.config opencode agents devteam)
  fi
  while [ "$path" != / ]; do
    case "$path" in
      */) path="${path%/}" ;;
      */.) path="${path%/.}"; path="${path:-/}" ;;
      *) break ;;
    esac
  done
  [ ! -L "$path" ] || die "unsafe role directory: $path"
  for component in "${components[@]}"; do
    path="$path/$component"
    if [ -L "$path" ] || { [ -e "$path" ] && [ ! -d "$path" ]; }; then
      die "unsafe role directory: $path"
    fi
  done
}

list_roles() {
  local i
  echo "Available roles:"
  for i in "${!ALL_ROLES[@]}"; do
    printf "  %d) %-13s %s\n" "$((i + 1))" "${ALL_ROLES[$i]}" "${ROLE_DESC[$i]}"
  done
}

parse_selection() {
  if [ "$ROLES_SPECIFIED" -eq 1 ]; then
    local id
    for id in "${REQUESTED[@]}"; do
      if ! array_contains "$id" "${ALL_ROLES[@]}"; then
        die "unknown role '$id'. valid roles: ${ALL_ROLES[*]}"
      fi
      SELECTED+=("$id")
    done
    return 0
  fi
  if [ ! -t 0 ]; then
    echo "non-interactive: installing all roles (use --roles to choose)"
    SELECTED=("${ALL_ROLES[@]}")
    return 0
  fi
  list_roles
  local input nums n i
  read -r -p "Select roles by number (e.g. 1,3,5) or press Enter for all: " input || input=""
  input="${input//[[:space:]]/}"
  if [ -z "$input" ] || [ "$input" = "all" ]; then
    SELECTED=("${ALL_ROLES[@]}")
    return 0
  fi
  IFS=',' read -r -a nums <<< "$input"
  for n in "${nums[@]}"; do
    case "$n" in
      ''|*[!0-9]*) die "invalid selection: $n" ;;
    esac
    if [ "$n" -lt 1 ] || [ "$n" -gt "${#ALL_ROLES[@]}" ]; then
      die "selection out of range: $n"
    fi
    i=$((n - 1))
    SELECTED+=("${ALL_ROLES[$i]}")
  done
}

role_hash() {
  local result
  [ ! -L "$1" ] && [ -f "$1" ] || return 1
  if command -v sha256sum >/dev/null 2>&1; then
    result="$(sha256sum < "$1")" || return 1
  elif command -v shasum >/dev/null 2>&1; then
    result="$(shasum -a 256 < "$1")" || return 1
  else
    return 1
  fi
  result="${result%% *}"
  is_role_hash "$result" || return 1
  printf '%s\n' "$result"
}

is_role_hash() {
  local LC_ALL=C
  [ "${#1}" -eq 64 ] && [[ "$1" != *[!0-9a-f]* ]]
}

read_role_record() {
  # Shared with install.ps1: a version prefix, lowercase SHA-256, and one LF.
  local record="$1" line hash
  [ ! -L "$record" ] && [ -f "$record" ] && [ -r "$record" ] || return 1
  IFS= read -r -n 84 line < "$record" || return 1
  hash="${line#devteam-install-v1 }"
  is_role_hash "$hash" &&
    cmp -s "$record" <(printf 'devteam-install-v1 %s\n' "$hash") || return 1
  printf '%s\n' "$hash"
}

move_staged_file() {
  local mode="$1" tmp="$2" dst="$3"
  if [[ "$OSTYPE" = darwin* ]] && ! mv --version >/dev/null 2>&1; then
    mv "$mode" -h "$tmp" "$dst" || return 1
  else
    mv "$mode" -T "$tmp" "$dst" || return 1
  fi
  # Some versions of mv -n return success even when they leave the file in place.
  [ ! -e "$tmp" ]
}

write_role_record() (
  local record="$1" hash="$2" prior="$3" tmp
  [ -n "$hash" ] && [ "$prior" != unverified ] || return 1
  check_agents_dir
  tmp="$(mktemp "$AGENTS_DIR/.devteam-write.XXXXXXXX")" || return 1
  trap 'check_agents_dir; rm -f "$tmp"' EXIT
  printf 'devteam-install-v1 %s\n' "$hash" > "$tmp" || return 1
  check_agents_dir
  if [ "$prior" = missing ]; then
    [ ! -e "$record" ] && [ ! -L "$record" ] &&
      move_staged_file -n "$tmp" "$record"
  else
    [ "$(read_role_record "$record")" = "$prior" ] &&
      move_staged_file -f "$tmp" "$record"
  fi
)

check_role_file() {
  if [ -L "$1" ] || { [ -e "$1" ] && [ ! -f "$1" ]; }; then
    die "unsafe role file: $1"
  fi
}

role_is_writable() {
  local details
  [ -w "$1" ] && details="$(LC_ALL=C ls -ld "$1")" || return 1
  # An elevated account can pass -w even when all write permission bits are off.
  [[ "${details:0:10}" = *w* ]]
}

copy_role() (
  local id="$1"
  local src="$SCRIPT_DIR/$id.md"
  local dst="$AGENTS_DIR/$id.md"
  local record="$AGENTS_DIR/.devteam-install-$id.sha256"
  local prior=missing before="" hash staging tmp ans=""
  check_agents_dir
  check_role_file "$dst"
  if [ -f "$dst" ]; then
    if cmp -s "$src" "$dst"; then
      echo "  $id: already installed, skipped"
      return 0
    fi
    if ! before="$(role_hash "$dst" 2>/dev/null)"; then
      echo "  $id: skipped (could not verify existing content)"
      return 0
    fi
  fi
  if [ -e "$record" ] || [ -L "$record" ]; then
    prior="$(read_role_record "$record")" || prior=unverified
  fi
  if [ -n "$before" ]; then
    read -r -p "  $id: overwrite? [y/N] " ans || ans=""
    case "$ans" in
      [yY]*) ;;
      *) echo "  $id: skipped"; return 0 ;;
    esac
  fi
  check_agents_dir
  mkdir -p "$AGENTS_DIR"
  staging="$(mktemp -d "$AGENTS_DIR/.devteam-write.XXXXXXXX")"
  tmp="$staging/role"
  trap 'check_agents_dir; if [ ! -L "$staging" ]; then rm -f "$tmp"; rmdir "$staging"; fi' EXIT
  if [ -n "$before" ]; then
    check_role_file "$dst"
    if ! role_is_writable "$dst"; then
      echo "  $id: skipped (existing role file is read-only or not writable)"
      return 0
    fi
    # Preserve existing permissions on upgrade without writing in place.
    cp -p "$dst" "$tmp"
    cat "$src" > "$tmp"
  else
    # A new file gets normal cp permissions rather than mktemp's private mode.
    cp "$src" "$tmp"
  fi
  hash="$(role_hash "$tmp" 2>/dev/null)" || hash=""
  check_agents_dir
  if [ -n "$before" ]; then
    if [ "$(role_hash "$dst" 2>/dev/null)" != "$before" ]; then
      echo "  $id: skipped (existing content changed or could not be reverified)"
      return 0
    fi
    move_staged_file -f "$tmp" "$dst" || die "could not replace role file: $dst"
  else
    [ ! -e "$dst" ] && [ ! -L "$dst" ] &&
      move_staged_file -n "$tmp" "$dst" || die "could not safely create role file: $dst"
  fi
  if ! write_role_record "$record" "$hash" "$prior"; then
    echo "  $id: warning: could not safely record installed content" >&2
  fi
  echo "  $id: installed"
)

print_snippet() {
  echo "Could not safely edit $1. Add this manually to the top-level object:"
  echo '    "default_agent": "devteam/lead"'
}

edit_json() {
  local f="$1"
  if command -v jq >/dev/null 2>&1; then
    local tmp
    tmp="$(mktemp)"
    if jq --arg v "devteam/lead" '.default_agent = $v' "$f" > "$tmp" 2>/dev/null && mv "$tmp" "$f"; then
      echo "default_agent set in $f"
      return 0
    fi
    rm -f "$tmp"
  elif command -v python3 >/dev/null 2>&1; then
    if python3 - "$f" <<'PY'
import json, sys
p = sys.argv[1]
with open(p, encoding="utf-8") as fh:
    cfg = json.load(fh)
cfg["default_agent"] = "devteam/lead"
with open(p, "w", encoding="utf-8") as fh:
    json.dump(cfg, fh, indent=2, ensure_ascii=False)
    fh.write("\n")
PY
    then
      echo "default_agent set in $f"
      return 0
    fi
  fi
  print_snippet "$f"
  return 1
}

configure_default_agent() {
  if ! array_contains "lead" "${SELECTED[@]}" && [ ! -f "$AGENTS_DIR/lead.md" ]; then
    return 0
  fi
  if [ -f "$CONFIG" ] && grep -q '"default_agent"' "$CONFIG" 2>/dev/null; then
    echo "default_agent already set in $CONFIG"
    return 0
  fi
  local proceed=0
  if [ "$SET_DEFAULT" -eq 1 ]; then
    proceed=1
  elif [ -t 0 ]; then
    local ans=""
    read -r -p "Set 'devteam/lead' as the default agent? [y/N] " ans || ans=""
    case "$ans" in
      [yY]*) proceed=1 ;;
    esac
  fi
  if [ "$proceed" -ne 1 ]; then
    return 0
  fi
  local jsonc="${CONFIG%.json}.jsonc"
  if [ -f "$jsonc" ]; then
    print_snippet "$jsonc"
    return 0
  fi
  if [ ! -f "$CONFIG" ]; then
    mkdir -p "$(dirname "$CONFIG")"
    printf '{\n  "$schema": "https://opencode.ai/config.json",\n  "default_agent": "devteam/lead"\n}\n' > "$CONFIG"
    echo "created $CONFIG"
    return 0
  fi
  edit_json "$CONFIG" || true
}

do_uninstall() {
  check_agents_dir
  local f id record before expected reason ans remove automatic
  local files=() kept=()
  if [ "$ROLES_SPECIFIED" -eq 1 ]; then
    for id in "${REQUESTED[@]}"; do
      f="$AGENTS_DIR/$id.md"
      if [ ! -f "$SCRIPT_DIR/$id.md" ] && { [ -L "$f" ] || [ ! -f "$f" ]; }; then
        die "unknown role '$id' (not packaged or installed in this scope)"
      fi
      files+=("$f")
    done
  fi
  if [ ! -d "$AGENTS_DIR" ]; then
    echo "nothing to uninstall at $AGENTS_DIR"
    return 0
  fi
  if [ "$ROLES_SPECIFIED" -eq 0 ]; then
    for f in "$AGENTS_DIR"/*.md "$AGENTS_DIR"/.*.md; do
      if [ -L "$f" ] || [ -f "$f" ]; then files+=("$f"); fi
    done
  fi
  for f in ${files[@]+"${files[@]}"}; do
    id="${f##*/}"
    id="${id%.md}"
    if [ -L "$f" ] || { [ -e "$f" ] && [ ! -f "$f" ]; }; then
      kept+=("$id: not a regular role file")
      continue
    elif [ ! -f "$f" ]; then
      echo "  $id: not installed"
      continue
    fi
    if ! before="$(role_hash "$f" 2>/dev/null)"; then
      kept+=("$id: content could not be verified before deletion")
      continue
    fi
    record="$AGENTS_DIR/.devteam-install-$id.sha256"
    remove=0
    automatic=0
    if expected="$(read_role_record "$record")"; then
      if [ "$before" = "$expected" ]; then
        remove=1
        automatic=1
      else
        reason="modified since installation"
      fi
    else
      reason="no valid install record (custom or older install)"
    fi
    if [ "$remove" -eq 0 ] && [ -t 0 ]; then
      printf '  %s: %s; delete? [y/N] ' "$id" "$reason"
      read -r ans || ans=""
      case "$(trim_space "$ans")" in y|Y) remove=1 ;; esac
    fi
    if [ "$remove" -eq 0 ]; then
      kept+=("$id: $reason")
      continue
    fi
    check_agents_dir
    if [ "$automatic" -eq 1 ] && [ "$(read_role_record "$record")" != "$expected" ]; then
      kept+=("$id: install record changed or could not be reverified before deletion")
      continue
    fi
    # Recheck just before removing; this is not an atomic check-and-delete.
    if [ "$(role_hash "$f" 2>/dev/null)" != "$before" ]; then
      kept+=("$id: content changed or could not be reverified before deletion")
      continue
    fi
    if ! role_is_writable "$f"; then
      kept+=("$id: role file is read-only or not writable; file attributes were not changed")
      continue
    fi
    if ! rm -f "$f"; then
      kept+=("$id: could not safely remove role file")
      continue
    fi
    if [ -n "$expected" ] && [ "$(read_role_record "$record")" = "$expected" ]; then
      rm -f "$record" || echo "  $id: warning: could not remove install record" >&2
    fi
    echo "  $id: removed"
  done
  if [ "${kept[0]+yes}" ]; then
    echo "Kept roles:"
    printf '  %s\n' "${kept[@]}"
  fi
  check_agents_dir
  if rmdir "$AGENTS_DIR" 2>/dev/null; then
    echo "removed $AGENTS_DIR"
  fi
}

main() {
  parse_args "$@"
  resolve_scope
  if [ "$UNINSTALL" -eq 1 ]; then
    do_uninstall
    echo "done."
    return 0
  fi
  load_roles
  parse_selection
  if [ "${#SELECTED[@]}" -eq 1 ] && [ "${SELECTED[0]}" = "lead" ]; then
    echo "warning: lead installed without team members"
  fi
  echo "Installing into: $AGENTS_DIR"
  local id
  for id in "${SELECTED[@]}"; do
    copy_role "$id"
  done
  configure_default_agent
  echo "done."
}

main "$@"
