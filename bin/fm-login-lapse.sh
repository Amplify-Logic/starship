#!/usr/bin/env bash
# fm-login-lapse.sh - send the owner one alert when a Claude login lapses, so
# hours of stopped work never pass silently.
#
# Usage:
#   fm-login-lapse.sh hook [--state <dir> --config <dir>]
#                                 Claude Stop/StopFailure hook; reads the hook
#                                 payload on stdin
#   fm-login-lapse.sh status [--state <dir>]
#                                 print each open lapse, or "no lapsed login"
#   fm-login-lapse.sh -h|--help
#
# WHY. A Claude login can reach its time limit while the owner is away. From
# then on every Claude turn, the first mate's and every worker's, ends at
# "Login reached its time limit - Please run /login" and stays stopped until
# someone runs /login on the machine. Nothing else in Starship notices, so the
# owner can come back to hours of work that never happened.
#
# DETECTION. Claude Code ends a failed turn with the StopFailure hook instead of
# Stop, and its payload names the failure in `error` (docs on the payload:
# .agents/skills/harness-adapters/references/harness/claude.md). A StopFailure
# whose `error` is "authentication_failed", or whose `last_assistant_message`
# says "Please run /login", is a lapsed login. Either signal alone carries the
# verdict, so no single vendor string is load-bearing. Any other StopFailure
# (a server error, a usage limit) is ignored. A Stop is a turn that completed,
# which proves the login works, so it clears the lapse.
#
# WHERE IT RUNS. Two registrations feed it:
#   - the primary's tracked .claude/settings.json runs `hook` with no options
#     on Stop and StopFailure; it resolves the home from its own checkout and
#     stays inert outside a genuine primary checkout, so a worker worktree of
#     this repository, which loads the same file, does nothing there, and it
#     stands down in a secondmate home too, whose lapse the spawn-written
#     hook below already reports to its launching home;
#   - bin/fm-spawn.sh writes `hook --state <home state> --config <home config>`
#     into every Claude crewmate, scout and secondmate launch, beside its busy
#     hooks, on both Stop and StopFailure, so the worker reports into the
#     home that launched it and its own normal turn ends, under whichever
#     account it runs, clear what it recorded. A secondmate's own workers are
#     launched from the secondmate home, so they report into that home.
# Both run as async hooks, so a slow notifier never holds a turn end.
#
# ONE ALERT PER LAPSE. The record is per home: each Firstmate home alerts at
# most once per lapse through its own config/wedge-alarm channels, so a lapse
# that also stops a secondmate's own workers alerts from that home too, which
# without a `command:` channel of its own is only a macOS banner. Within a home
# a lapse is kept per Claude account: the account is the
# hook process's CLAUDE_CONFIG_DIR, or the ordinary account when that is unset
# or ~/.claude. The first lapsed turn end of an account creates its record
# directory, state/login-lapse/<account key>/, holding `since` (epoch),
# `account` (the CLAUDE_CONFIG_DIR, empty for the ordinary account) and, once an
# alert went out, `delivered` (epoch). Every later lapsed turn end of that
# account that reports into this home sees `delivered` and sends nothing.
# A Stop under that same account removes the record; another account's Stop
# leaves it alone. One sender at a time holds `sending/` in the record (taken by
# mkdir; a holder older than 120 seconds is presumed dead and replaced).
#
# DELIVERY. The alert goes through the home's one active-alert owner,
# bin/fm-supervise-daemon.sh --active-alert, the same channels the supervision
# outage alarm uses (config/wedge-alarm; docs/wedge-alarm.md owns the
# directives, and its `command:` directive is how an alert reaches a phone). The
# title is "firstmate: CLAUDE LOGIN LAPSED", passed as FM_WEDGE_ALARM_TITLE,
# which a `command:` channel can read from its environment; the summary says to
# run /login on the machine, naming CLAUDE_CONFIG_DIR for a pinned account. An
# alert no channel delivered is not marked delivered, so the next lapsed turn
# end tries again. The owner's log is state/login-lapse/alert.log.
#
# A hook run never prints to stdout and always exits 0, so it can never change
# Claude's own lifecycle. Without jq it does nothing.
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
ALERT_TITLE='firstmate: CLAUDE LOGIN LAPSED'
SENDING_STALE_SECS=120

usage() {
  sed -n '5,11p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
  printf '\nThe header of %s owns the full contract.\n' "${BASH_SOURCE[0]}"
}

MODE=${1:-}
case "$MODE" in
  hook|status) shift ;;
  -h|--help) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac

STATE_ARG='' CONFIG_ARG=''
while [ "$#" -gt 0 ]; do
  case "$1" in
    --state) [ "$#" -ge 2 ] || { usage >&2; exit 2; }; STATE_ARG=$2; shift 2 ;;
    --config) [ "$#" -ge 2 ] || { usage >&2; exit 2; }; CONFIG_ARG=$2; shift 2 ;;
    *) usage >&2; exit 2 ;;
  esac
done

FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"
STATE="${STATE_ARG:-${FM_STATE_OVERRIDE:-$FM_HOME/state}}"
CONFIG="${CONFIG_ARG:-${FM_CONFIG_OVERRIDE:-$FM_HOME/config}}"
LAPSE_DIR="$STATE/login-lapse"

now() { date +%s; }

# The account this hook process speaks for: prints "<key>\t<config dir>",
# with key "default" and an empty dir for the ordinary account.
account_of_process() {
  local dir=${CLAUDE_CONFIG_DIR:-}
  dir=${dir%/}
  if [ -z "$dir" ] || [ "$dir" = "${HOME:-}/.claude" ]; then
    printf 'default\t\n'
    return 0
  fi
  printf 'acct-%s\t%s\n' "$(printf '%s' "$dir" | cksum | cut -d' ' -f1)" "$dir"
}

alert_summary() {  # <account dir or empty>
  if [ -z "$1" ]; then
    printf '%s\n' 'Claude stopped: the login on this machine has lapsed, so Claude work is paused. Run /login in Claude on the machine to start it again.'
  else
    printf 'Claude stopped: the login for the Claude account in %s has lapsed, so its work is paused. On the machine, run CLAUDE_CONFIG_DIR=%s claude, then /login, to start it again.\n' "$1" "$1"
  fi
}

# Take the record's sender slot; a holder older than SENDING_STALE_SECS is
# presumed dead and replaced. Returns 1 while a live sender holds it.
take_sending() {  # <record dir>
  local slot="$1/sending" mtime
  mkdir "$slot" 2>/dev/null && return 0
  mtime=$(stat -f %m "$slot" 2>/dev/null || stat -c %Y "$slot" 2>/dev/null) || return 1
  [ $(( $(now) - mtime )) -ge "$SENDING_STALE_SECS" ] || return 1
  rmdir "$slot" 2>/dev/null
  mkdir "$slot" 2>/dev/null
}

record_lapse() {
  local key dir rec summary
  IFS=$'\t' read -r key dir <<EOF
$(account_of_process)
EOF
  rec="$LAPSE_DIR/$key"
  mkdir -p "$LAPSE_DIR" 2>/dev/null || return 0
  if mkdir "$rec" 2>/dev/null; then
    now > "$rec/since"
    printf '%s\n' "$dir" > "$rec/account"
  fi
  [ -e "$rec/delivered" ] && return 0
  take_sending "$rec" || return 0
  summary=$(alert_summary "$dir")
  if FM_HOME="$FM_HOME" FM_CONFIG_OVERRIDE="$CONFIG" FM_WEDGE_ALARM_TITLE="$ALERT_TITLE" \
    FM_WEDGE_ALARM_LOG_FILE="$LAPSE_DIR/alert.log" \
    "$SCRIPT_DIR/fm-supervise-daemon.sh" --active-alert "$summary" "$rec" </dev/null >/dev/null 2>&1; then
    [ -d "$rec" ] && now > "$rec/delivered"
  fi
  rmdir "$rec/sending" 2>/dev/null
  return 0
}

clear_lapse() {
  local key dir
  [ -d "$LAPSE_DIR" ] || return 0
  IFS=$'\t' read -r key dir <<EOF
$(account_of_process)
EOF
  [ -d "$LAPSE_DIR/$key" ] || return 0
  rm -rf "${LAPSE_DIR:?}/$key"
}

run_hook() {
  local payload verdict
  payload=$(cat 2>/dev/null || true)
  command -v jq >/dev/null 2>&1 || return 0
  [ -n "$payload" ] || return 0
  if [ -z "$STATE_ARG" ]; then
    # shellcheck source=bin/fm-primary-scope-lib.sh
    . "$SCRIPT_DIR/fm-primary-scope-lib.sh"
    # shellcheck source=bin/fm-hook-host-lib.sh
    . "$SCRIPT_DIR/fm-hook-host-lib.sh"
    fm_primary_scope_matches "$FM_ROOT" "$STATE" || return 0
    fm_root_is_secondmate_home "$FM_ROOT" && return 0
    fm_hook_payload_is_foreign_host "$payload" && return 0
  fi
  [ -d "$STATE" ] || return 0
  verdict=$(printf '%s' "$payload" | jq -r '
    if (.transcript_path // "" | tostring | contains("/.pi/")) then "ignore"
    elif .hook_event_name == "Stop" then "clear"
    elif .hook_event_name == "StopFailure"
      and ((.error // "") == "authentication_failed"
        or ((.last_assistant_message // "") | tostring | test("Please run /login"))) then "lapse"
    else "ignore" end' 2>/dev/null) || return 0
  case "$verdict" in
    lapse) record_lapse ;;
    clear) clear_lapse ;;
  esac
  return 0
}

run_status() {
  local rec key since account delivered found=0
  for rec in "$LAPSE_DIR"/*/; do
    [ -d "$rec" ] || continue
    rec=${rec%/}
    key=${rec##*/}
    since=$(cat "$rec/since" 2>/dev/null || echo unknown)
    account=$(cat "$rec/account" 2>/dev/null || true)
    delivered=$(cat "$rec/delivered" 2>/dev/null || echo pending)
    printf '%s lapsed since=%s account=%s alert=%s\n' "$key" "$since" "${account:-ordinary}" "$delivered"
    found=1
  done
  [ "$found" = 1 ] || echo "no lapsed login"
}

case "$MODE" in
  hook) run_hook >/dev/null 2>&1; exit 0 ;;
  status) run_status ;;
esac
