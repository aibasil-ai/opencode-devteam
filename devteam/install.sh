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
ROLES_ARG=""
UNINSTALL=0
SET_DEFAULT=0
AGENTS_DIR=""
CONFIG=""
ALL_ROLES=()
ROLE_DESC=()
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
        ROLES_ARG="$2"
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
    AGENTS_DIR="$GLOBAL_AGENTS/devteam"
    CONFIG="$GLOBAL_CONFIG"
  else
    if [ -z "$PROJECT_DIR" ]; then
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
    AGENTS_DIR="$proj/.opencode/agents/devteam"
    CONFIG="$proj/opencode.json"
  fi
}

list_roles() {
  local i
  echo "Available roles:"
  for i in "${!ALL_ROLES[@]}"; do
    printf "  %d) %-13s %s\n" "$((i + 1))" "${ALL_ROLES[$i]}" "${ROLE_DESC[$i]}"
  done
}

parse_selection() {
  if [ -n "$ROLES_ARG" ]; then
    local ids id found
    IFS=',' read -r -a ids <<< "$ROLES_ARG"
    for id in "${ids[@]}"; do
      id="${id//[[:space:]]/}"
      [ -n "$id" ] || die "empty role id in --roles"
      found=0
      for x in "${ALL_ROLES[@]}"; do
        if [ "$id" = "$x" ]; then
          found=1
          break
        fi
      done
      if [ "$found" -ne 1 ]; then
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

copy_role() {
  local id="$1"
  local src="$SCRIPT_DIR/$id.md"
  local dst="$AGENTS_DIR/$id.md"
  if [ -f "$dst" ]; then
    if cmp -s "$src" "$dst"; then
      echo "  $id: already installed, skipped"
      return 0
    fi
    local ans=""
    read -r -p "  $id: overwrite? [y/N] " ans || ans=""
    case "$ans" in
      [yY]*) ;;
      *) echo "  $id: skipped"; return 0 ;;
    esac
  fi
  mkdir -p "$AGENTS_DIR"
  cp "$src" "$dst"
  echo "  $id: installed"
}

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
  if [ ! -d "$AGENTS_DIR" ]; then
    echo "nothing to uninstall at $AGENTS_DIR"
    return 0
  fi
  if [ -n "$ROLES_ARG" ]; then
    local ids id
    IFS=',' read -r -a ids <<< "$ROLES_ARG"
    for id in "${ids[@]}"; do
      id="${id//[[:space:]]/}"
      if [ -f "$AGENTS_DIR/$id.md" ]; then
        rm -f "$AGENTS_DIR/$id.md"
        echo "  $id: removed"
      else
        echo "  $id: not installed"
      fi
    done
    if [ -z "$(ls -A "$AGENTS_DIR" 2>/dev/null)" ]; then
      rmdir "$AGENTS_DIR"
      echo "removed $AGENTS_DIR"
    fi
  else
    rm -rf "$AGENTS_DIR"
    echo "removed $AGENTS_DIR"
  fi
}

main() {
  parse_args "$@"
  load_roles
  resolve_scope
  if [ "$UNINSTALL" -eq 1 ]; then
    do_uninstall
    echo "done."
    return 0
  fi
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
