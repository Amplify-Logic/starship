#!/usr/bin/env bash
# fm-starview-bridge.sh - tell Starview what waits on the captain in this
# Starship home: each ready pull request and each held decision becomes one
# note in the running Starview, which shows it on a card. With `answers = yes`
# a decision's card offers its answers, and the choice made on it comes back
# to Starship's guarded answer intake.
#
# Usage:
#   fm-starview-bridge.sh check     the standing watcher check (bounded; prints answers and problems)
#   fm-starview-bridge.sh arm       write and register state/starview-bridge.check.sh
#   fm-starview-bridge.sh disarm    remove the check shim and its trust binding
#   fm-starview-bridge.sh poll      one poll by hand, saying what it sent
#   fm-starview-bridge.sh test      send one sample note to Starview now
#   fm-starview-bridge.sh status    the switches, Starview's door and the sent-ledger
#   fm-starview-bridge.sh --help
#
# WHAT IT SENDS. Each poll reads the owner's calls exactly as the bridge strip,
# the Factory pane and the tap page count them (bin/fm-fleet-status-lib.sh
# fm_owner_calls): each live decision held for the
# captain, each task whose pull request is ready for the merge word, and each
# pull request a second mate has ready. A decision's title and lifecycle
# identity come from `bin/fm-tap-desk.sh shapes`, its project from the
# backlog; a merge's pull request and project from the task's state/<id>.meta.
# A merge whose state/<id>.meta has no full pull request URL yet is left for a
# later poll, so its one note always carries the URL.
# Each new item becomes one note in plain words: what is waiting, the project,
# the decision's title or the pull request's title and full URL, and that the
# answer is given in Starship (chat, Factory pane or tap page). A note carries
# the title the captain already sees, and with `answers = yes` a decision's
# answer options, never its reason or body, so no private detail travels
# further than the title and options do. Starship stays the only one that
# acts: merges are always answered in Starship, and a decision's choice made
# in Starview is only handed back to Starship's own answer intake (ANSWERS
# FROM STARVIEW below). At most five notes go per poll; the rest carry over.
#
# STARVIEW'S DOOR. A note goes through Starview's own command, infinitary-axi
# (the name it keeps from Infinitary), run as `infinitary-axi note --json
# --request-id <id> --source starship <words>` with INFINITARY_DATA set to
# Starview's own data folder (`starview-dev` for Starview Dev, the default, or
# `starview`), so the launcher reads Starview's local door and never the
# `infinitary` folder an installed Infinitary uses. Before each note the
# program listening on that door's port is read with lsof; a door held by
# anything that is not Starview, or by Infinitary.app, is refused and nothing
# is sent. A launcher inside Infinitary.app is refused too. With no door
# (Starview closed) nothing is sent or reported, and the notes wait.
#
# NO DUPLICATES. state/starview-bridge/sent.json, the sent-ledger, keeps the
# key of every item sent: a decision by its task id and hold identity (a
# re-held question is a new item), a merge by its task id and PR URL, a second
# mate's PR by mate, child and URL. Each note's --request-id is a hash of
# that key, so Starview itself records a repeat only once. The first poll
# after the switch is turned on (no sent-ledger yet) notes every call already
# waiting without sending it, so only calls held or made ready after that
# become notes.
#
# ANSWERS FROM STARVIEW (answers = yes). A held decision's note then asks for
# a choice card instead: it carries the decision's title, a card id
# (`starship-` and twelve hex digits of the item's hash), its answers (the
# options tap-desk shapes reads for it, else Accept) plus Keep open, which one
# is recommended, and room for the captain's own words. The task's kind is
# read from the backlog with the note; a decision whose task cannot be read
# waits for a later poll, so a work item is never closed by mistake. The
# Starview Inbox rule the operator guide gives turns that into a decision card
# with that id. A note
# is information to Starview's first mate, never an instruction, so the rule
# (the captain's own words in Starview's Settings) is what makes the card.
# Each poll first reads back the cards asked for, each only by the exact id
# `card-fm-<card id>`: `infinitary-axi card list --json` says whether it is
# still open, and `infinitary-axi api inf:cards:past <card> --json`, Starview's
# read-only record of a closed card, says how it ended: who chose, the button
# pressed, the questions answered and any words written. Only the captain's
# own choice counts: a choice made by Starview, its first mate, a crewmate or
# the card's own script records nothing. A choice that names one of the
# decision's answers records that answer; words alone (Something else or the
# card's own field) record those words as the captain's own answer, and a card
# its author marked as settled by the captain's reply records the captain's
# last line in its thread; words beside a choice go with it as a note; Keep
# open records nothing and leaves the decision held; a card declined, or
# ended any other way, records nothing. Each answer goes
# through `fm-captain-hold.sh answer --expect-identity <the identity the card
# was made for>`, the compare-and-answer the phone tap page uses, with
# `--release` for a held work item (not kind captain) so its work resumes, and then `fm-procevent-mothership.sh settle <id>`; this script
# never edits a backlog or hold file. A decision already answered in Starship,
# no longer held, or re-held with a new question is not answered: the
# Starview choice is ignored and reported. Each card is read once: the
# sent-ledger keeps its outcome, so reading it again records nothing. An
# answer Starship refuses for now (the away record blocks a release) is read
# again next poll and reported once. A card not closed within 30 days is no
# longer looked for. The card looked at least recently is read first, at most
# 8 per poll, so every card is reached within a few polls whether or not
# Starview made the others. Answers are read only until 6 seconds of the
# poll's budget are left for new notes, a card is read only while 11 seconds
# remain before that (3 for its read, 8 for its answer) and its record must
# come back with those 8 seconds still left for its answer (else it waits,
# unrecorded, for the next poll), and every Starview read and
# Starship step while reading answers stops by then, so the 6 seconds stay for new notes and the rest
# wait for the next poll. An answer Starship does not confirm by then is
# recorded as sent, not confirmed, and its line asks firstmate to check the
# task. A budget under 19 seconds, too short to list the cards and fit one
# answer, is reported. Before each Starview read the door check (lsof and ps,
# up to 10 seconds each) runs first; it is not bounded by the answer-reading
# deadline, so a slow door check can run into the 6 seconds kept for new
# notes. A Starview read that runs out of time while reading answers, the
# card list or a card, is counted in the sent-ledger, and only a card read
# that succeeds starts the count again; a card list that succeeds does not.
# The third since a card's record was last read is reported, once, even when
# they were days apart. A card whose read runs out of time moves behind the
# others so it does not block them. Any other
# problem reading answers (Starview refusing a read, a Starship step timing
# out) is reported once. None of them stops new notes.
# Starview never starts work from a decision: as soon as each outcome is
# recorded the check prints one line for it starting `starview-bridge:
# answers from Starview:`, which wakes firstmate to act on it as on a tap-page
# answer. With Starview closed nothing is read and the decision waits in
# Starship. With `answers = no` nothing is read back and notes stay one-way.
#
# THE SWITCH. Private, gitignored config/starview-bridge: `key = value` lines,
# `#` comments; an unknown key is refused. No file means off.
#   enabled  = yes | no       the bridge's switch, exactly yes or no (default
#                             no); any other value is refused
#   answers  = yes | no       read the captain's choices back from decision
#                             cards (default no); exactly yes or no
#   app      = dev | release  which Starview: Starview Dev (default) or Starview
#   launcher = <path>         Starview's infinitary-axi, when not found in
#                             /Applications, ~/Applications or
#                             projects/starview/resources/axi-bin
# `test` sends its sample whatever `enabled` says, so the door can be tried
# before the bridge is turned on.
#
# THE CHECK. `arm` writes state/starview-bridge.check.sh, a byte-static shim
# that runs `check`, and binds it with fm-check-register.sh, so the watcher
# runs it on its slow-check cadence. A sent note prints nothing. The check
# prints the `starview-bridge: answers from Starview:` line whenever answers
# were read back, and one line starting `starview-bridge:` for a problem worth
# the captain's eye (a door that is not Starview's, Starview's command switched
# off, a broken config, the poll failing or timing out), once until it
# clears. While the switch is off the check reads nothing and prints nothing.
#
# Environment overrides (tests): FM_STARVIEW_BRIDGE_PYTHON,
# FM_STARVIEW_BRIDGE_ROOT (the Starship checkout whose calls are read),
# FM_STARVIEW_BRIDGE_APP_SUPPORT, FM_STARVIEW_BRIDGE_DOOR_OWNER,
# FM_STARVIEW_BRIDGE_NOW, FM_STARVIEW_BRIDGE_CHECK_BUDGET (seconds, 5..25,
# default 22).
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"
export FM_ROOT FM_HOME
STATE="${FM_STATE_OVERRIDE:-$FM_HOME/state}"
CHECK_ID=starview-bridge
CHECK_SHIM="$STATE/$CHECK_ID.check.sh"
CHECK_TRUST="$STATE/$CHECK_ID.check-trust"
REGISTER_BIN="$SCRIPT_DIR/fm-check-register.sh"
PYTHON_BIN=${FM_STARVIEW_BRIDGE_PYTHON:-python3}
CORE="$SCRIPT_DIR/fm-starview-bridge.py"
MAX_LINE=400

# shellcheck source=bin/fm-timeout-lib.sh
. "$SCRIPT_DIR/fm-timeout-lib.sh"
# shellcheck source=bin/fm-pr-lib.sh
. "$SCRIPT_DIR/fm-pr-lib.sh"
# shellcheck source=bin/fm-line-cap-lib.sh
. "$SCRIPT_DIR/fm-line-cap-lib.sh"
# shellcheck source=bin/fm-check-lib.sh
. "$SCRIPT_DIR/fm-check-lib.sh"

usage() {
  sed -n '8,15p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
  printf '\nThe header of %s owns the full contract; docs/starview-bridge.md is the operator guide.\n' "${BASH_SOURCE[0]}"
}

die_usage() {
  printf 'fm-starview-bridge: %s\n' "$1" >&2
  usage >&2
  exit 2
}

core() {
  "$PYTHON_BIN" "$CORE" "$@"
}

CHECK_TIMEOUT=${FM_CHECK_TIMEOUT:-30}
case "$CHECK_TIMEOUT" in
  ''|*[!0-9]*|0) CHECK_TIMEOUT=30 ;;
esac

action_check() {
  local budget=${FM_STARVIEW_BRIDGE_CHECK_BUDGET:-22} out rc=0 line problem="" answer marker="$STATE/starview-bridge/check-problem"
  case "$budget" in
    ''|*[!0-9]*) budget=22 ;;
  esac
  [ "$budget" -ge 5 ] || budget=5
  [ "$budget" -le 25 ] || budget=25
  # The core stops starting new notes at its budget; the timer is the backstop
  # inside the watcher's own bound.
  [ "$budget" -le $((CHECK_TIMEOUT - 5)) ] || budget=$((CHECK_TIMEOUT - 5))
  [ "$budget" -ge 1 ] || budget=1
  out=$(FM_STATE_OVERRIDE="$STATE" fm_run_timed $((budget + 3)) "$PYTHON_BIN" "$CORE" poll --budget "$budget" 2>&1) || rc=$?
  # Answers read back from Starview wake firstmate every time: each is new.
  while IFS= read -r answer; do
    fm_cap_line_var "$answer" "$MAX_LINE"
    printf '%s\n' "$FM_LINE_CAP_LINE"
  done < <(printf '%s\n' "$out" | sed -n '/^starview-bridge: answers from Starview: /p')
  if [ "$rc" -eq 124 ]; then
    problem="starview-bridge: reading Starship's calls ran past the check's time budget; it carries on at the next check"
  elif [ "$rc" -eq 3 ]; then
    problem=$(printf '%s\n' "$out" | sed -n '/^starview-bridge: /p' | sed '/^starview-bridge: answers from Starview: /d' | sed -n '1p')
    [ -n "$problem" ] || problem="starview-bridge: the poll failed"
  elif [ "$rc" -ne 0 ]; then
    problem="starview-bridge: the poll failed: $(printf '%s\n' "$out" | sed -n '$p')"
  fi
  if [ -n "$problem" ]; then
    line=
    if [ "$(cat "$marker" 2>/dev/null)" != "$problem" ]; then
      line=$problem
      mkdir -p "$STATE/starview-bridge" && printf '%s\n' "$problem" > "$marker"
    fi
  else
    rm -f -- "$marker"
    line=
  fi
  if [ -n "$line" ]; then
    fm_cap_line_var "$line" "$MAX_LINE"
    printf '%s\n' "$FM_LINE_CAP_LINE"
  fi
  return 0
}

# The home is embedded already resolved, because the watcher runs the shim from
# its own working directory and a relative spelling would send the check to a
# different home, or to none at all.
shim_content() {
  local home=$1
  printf '%s\n' \
    '#!/usr/bin/env bash' \
    '# Auto-generated by fm-starview-bridge.sh - Starship to Starview note bridge shim.' \
    '# The watcher validates these bytes, then dispatches the trusted check script.' \
    "export FM_HOME=$(printf '%q' "$home")" \
    "exec $(printf '%q' "$SCRIPT_DIR/fm-starview-bridge.sh") check"
}

# Write the shim the way this repo writes its other trusted check shims: the
# guards run before anything is written, so a symlink at the shim path is
# refused instead of followed, and the bytes arrive by rename so the watcher
# never reads a half-written shim and rejects it as unauthenticated.
SHIM_WRITE_TMP=

shim_write() {
  local want=$1 device tmp
  [ -d "$STATE" ] && [ ! -L "$STATE" ] || return 1
  device=$(fm_pr_file_device "$STATE") || return 1
  [ -n "$device" ] || return 1
  fm_pr_regular_destination_on_device_or_absent "$CHECK_SHIM" "$device" || return 1
  if [ -e "$CHECK_SHIM" ] && [ "$(fm_pr_file_mode "$CHECK_SHIM")" = 700 ] \
    && [ "$(cat "$CHECK_SHIM" 2>/dev/null)" = "$want" ]; then
    return 0
  fi
  tmp=$(umask 077; mktemp "$STATE/.fm-starview-bridge-check.XXXXXX" 2>/dev/null) || return 1
  SHIM_WRITE_TMP=$tmp
  if ! printf '%s\n' "$want" > "$tmp" \
    || ! chmod 0700 "$tmp" \
    || ! fm_pr_private_file_valid "$tmp" 700 "$device"; then
    rm -f -- "$tmp"
    SHIM_WRITE_TMP=
    return 1
  fi
  if ! fm_pr_regular_destination_on_device_or_absent "$CHECK_SHIM" "$device" \
    || ! mv -f -- "$tmp" "$CHECK_SHIM"; then
    rm -f -- "$tmp"
    SHIM_WRITE_TMP=
    return 1
  fi
  SHIM_WRITE_TMP=
  fm_pr_private_file_valid "$CHECK_SHIM" 700 "$device"
}

# An unregistered shim is not inert: the watcher rejects it on every cycle and
# wakes firstmate about unauthenticated state checks. So a failed or
# interrupted arm never leaves a shim without a matching trust binding.
arm_rollback() {
  [ -z "$SHIM_WRITE_TMP" ] || rm -f -- "$SHIM_WRITE_TMP"
  SHIM_WRITE_TMP=
  fm_custom_check_registered "$STATE" "$CHECK_ID" || rm -f -- "$CHECK_SHIM"
}

# shellcheck disable=SC2329  # Registered by action_arm's signal trap.
arm_interrupted() {
  arm_rollback
  printf 'fm-starview-bridge: arming was interrupted, so state/%s.check.sh is not armed\n' "$CHECK_ID" >&2
  exit 1
}

action_arm() {
  local want home out
  command -v "$PYTHON_BIN" >/dev/null 2>&1 || {
    printf 'fm-starview-bridge: %s is required to arm the starview-bridge check\n' "$PYTHON_BIN" >&2
    return 1
  }
  mkdir -p "$STATE" || return 1
  case "$FM_HOME" in
    /*) home=$FM_HOME ;;
    *)
      home=$(CDPATH='' cd -- "$FM_HOME" 2>/dev/null && pwd -P) || {
        printf 'fm-starview-bridge: cannot resolve FM_HOME %s\n' "$FM_HOME" >&2
        return 1
      }
      ;;
  esac
  # A config the core refuses would make every check fail, so arming checks it first.
  out=$(FM_HOME="$home" core status 2>&1) || {
    printf 'fm-starview-bridge: %s\n' "$(printf '%s\n' "$out" | sed -n '$p' | sed 's/^starview-bridge: //')" >&2
    return 1
  }
  want=$(shim_content "$home")
  # The shim exists unbound from the rename until the register returns, so a
  # signal in that window rolls back the same way a failure does.
  trap arm_interrupted HUP INT TERM
  if ! shim_write "$want"; then
    trap - HUP INT TERM
    arm_rollback
    printf 'fm-starview-bridge: could not write %s\n' "$CHECK_SHIM" >&2
    return 1
  fi
  if ! FM_HOME="$home" "$REGISTER_BIN" "$CHECK_ID" >/dev/null; then
    trap - HUP INT TERM
    rm -f -- "$CHECK_SHIM"
    printf 'fm-starview-bridge: could not register %s\n' "$CHECK_SHIM" >&2
    return 1
  fi
  trap - HUP INT TERM
  printf 'armed: state/%s.check.sh\n' "$CHECK_ID"
  return 0
}

action_disarm() {
  rm -f -- "$CHECK_SHIM" "$CHECK_TRUST"
  printf 'disarmed: state/%s.check.sh (sent-ledger kept)\n' "$CHECK_ID"
  return 0
}

case "${1:-}" in
  check) action_check ;;
  arm) action_arm ;;
  disarm) action_disarm ;;
  poll) core poll --verbose ;;
  test) core sample ;;
  status) core status ;;
  -h|--help) usage ;;
  '') die_usage "an action is required" ;;
  *) die_usage "unknown action: $1" ;;
esac
