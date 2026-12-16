#!/usr/bin/env bash
# fm-starview-door.sh - the Starview door: let Starview's first mate ask this
# Starship home what it is doing and hand it work, as one of Starview's
# connections (Settings, Integrations, MCP server).
#
# Usage:
#   fm-starview-door.sh --home <starship home>
#   fm-starview-door.sh --help
#
# WHAT IT IS. A small MCP server over standard input and output: Starview
# starts it as a child program and speaks MCP's 2025 protocol era to it, one
# JSON-RPC message per line. bin/fm-starview-door.py is the server. It offers
# exactly three actions, and no other:
#   glance   read-only. What Starship is doing, from `bin/fm-factory.py
#            --screen` (fm-factory-screen.v1), in at most 4 KB: the three
#            overview sentences, up to five Needs-you titles with their project
#            and how long they have waited, what each project is running, the
#            project names, and the time it was read. Titles only: never a
#            reason, an option, a recommendation or a body. A project whose
#            row in data/projects.md says "lives in Starview" (and a factory in
#            data/factories.md that claims one) is left out, so Starview never
#            reads it as Starship's. A read slower than 10 s, or one that fails,
#            answers the last good glance (state/starview-door/glance.json) with
#            its age.
#   tell     a change. Takes `words` (1 to 2,000 characters) and an optional
#            `about` (a project name glance gave). Records one note through
#            `bin/fm-inbox.sh note --request-id starview-door-<hash> --json`,
#            whose first line says it was relayed from Starview by its first
#            mate. The same words about the same project within 10 minutes
#            reuse one request id (kept in state/starview-door/tells.json), so
#            a retry is recorded once; the same words later, or about another
#            project, are a new note. Answers the note's id.
#   replies  read-only. Up to five replies Starship's first mate published to
#            notes sent through the door (request id starview-door-*), newest
#            first, from `bin/fm-inbox.sh receipts`, and how many still wait.
# It cannot start, steer, stop, answer or merge anything in Starship: tell's
# note is information for Starship's first mate, who acts under its own rules.
#
# THE HOME. --home names the Starship home, an absolute folder with a state/
# folder; with none, or another, the door refuses to start (exit 2). Starview
# starts programs with a bare environment, so nothing is guessed from it.
# The door runs the Starship code it sits in: bin/fm-factory.py and
# bin/fm-inbox.sh beside it, with FM_HOME set to that home.
#
# THE SEARCH PATH. Starship's scripts need bash, python3, jq and tasks-axi.
# The door keeps the PATH it was given and adds, behind it, each of these that
# exists: ~/.local/bin, /opt/homebrew/bin, /usr/local/bin, the newest
# ~/.nvm/versions/node/*/bin, and the system folders. With no HOME set, the
# two home folders are skipped.
#
# docs/starview-door.md is the operator guide: adding it to Starview, the
# Starship runbook (starview/runbooks/starship/) and turning it off.
#
# Environment: FM_STARVIEW_DOOR_PYTHON (default python3),
# FM_STARVIEW_DOOR_READ_SECONDS (glance's read budget, default 10),
# FM_STARVIEW_DOOR_NOW (tests only: the clock tell's 10-minute window reads,
# in epoch seconds).
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() {
  sed -n '6,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
  printf '\nThe header of %s owns the full contract; docs/starview-door.md is the operator guide.\n' "${BASH_SOURCE[0]}"
}

refuse() {
  printf 'fm-starview-door: %s\n' "$1" >&2
  exit 2
}

home=
while [ "$#" -gt 0 ]; do
  case "$1" in
    --home) [ "$#" -ge 2 ] || refuse "--home needs a folder"; home=$2; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) refuse "unknown argument: $1 (usage: fm-starview-door.sh --home <starship home>)" ;;
  esac
done

[ -n "$home" ] || refuse "names no Starship home; start it as fm-starview-door.sh --home <starship home>"
case "$home" in
  /*) ;;
  *) refuse "$home is not a Starship home: name it by its absolute path" ;;
esac
[ -d "$home/state" ] || refuse "$home is not a Starship home (no state/ folder)"

add_path() {  # <folder>: put it behind the PATH when it exists and is missing
  [ -d "$1" ] || return 0
  case ":$PATH:" in
    *":$1:"*) ;;
    *) PATH="${PATH:+$PATH:}$1" ;;
  esac
}
user_home=${HOME:-}
nvm_bin=
local_bin=
if [ -n "$user_home" ]; then
  local_bin=$user_home/.local/bin
  for dir in "$user_home"/.nvm/versions/node/*/bin; do
    [ -d "$dir" ] && nvm_bin=$(printf '%s\n%s\n' "$nvm_bin" "$dir" | sed '/^$/d' | sort -V | tail -n 1)
  done
fi
for dir in "$local_bin" /opt/homebrew/bin /usr/local/bin "$nvm_bin" /usr/bin /bin /usr/sbin /sbin; do
  [ -z "$dir" ] || add_path "$dir"
done
export PATH

FM_HOME=$home
export FM_HOME
exec "${FM_STARVIEW_DOOR_PYTHON:-python3}" "$SCRIPT_DIR/fm-starview-door.py" --home "$home" --root "$(cd "$SCRIPT_DIR/.." && pwd)"
