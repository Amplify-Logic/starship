#!/usr/bin/env bash
# Real Antigravity (agy) guard for the desk floater's send into an agy first
# mate's chat box. bin/fm-composer-lib.sh reads agy's box from what agy draws
# (a bare `>` row between two rules, the `? for shortcuts` status row under
# it) and bin/fm-desk-voice.sh sends a message with line breaks as one
# bracketed paste, so this drives the installed agy in its interactive TUI on
# a private tmux server: an empty box reads empty, a typed draft reads pending
# and sends the message to the mailbox with the draft left alone, and a
# two-line message typed into the empty box arrives as one user turn, both
# lines in it. tests/fm-composer-lib.test.sh and tests/fm-deepgram-desk.test.sh
# pin the logic against real captures; this guard proves those agy facts
# against the agy installed here. It uses agy's own signed-in configuration as
# it is: the trust entry rides agy's session-only --settings, and it never
# changes HOME or starts a sign-in.
# Run explicitly with FM_DESK_VOICE_AGY_LIVE=1; it submits one short prompt.
# FM_AGY_LIVE_MODEL selects a model; without it agy uses its own default.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

fm_live_gate opt-in FM_DESK_VOICE_AGY_LIVE agy jq tmux

AGY_BIN=${FM_AGY_BIN:-$(command -v agy 2>/dev/null || true)}
[ -n "$AGY_BIN" ] && [ -x "$AGY_BIN" ] || fail "agy not found; install it or set FM_AGY_BIN"
VERSION=$("$AGY_BIN" --version 2>/dev/null | head -n 1)
DESK="$ROOT/bin/fm-desk-voice.sh"
SOCKET="fm-desk-agy-$$"
LAB=$(fm_test_tmproot fm-desk-agy-live)
LAB=$(cd "$LAB" && pwd -P)
DRAFT='KESTREL draft the owner has not sent'

t() { tmux -L "$SOCKET" "$@"; }
cleanup() {
  t kill-server >/dev/null 2>&1 || true
  fm_test_cleanup
}
trap cleanup EXIT

screen() { t capture-pane -p -t fm:0.0 2>/dev/null; }

# The composer verdict through the same backend code the floater uses,
# pointed at the private server.
composer_state() {
  TMUX="$(t display-message -p '#{socket_path}'),0,0" bash -c '
    . "$1/bin/fm-backend.sh"
    fm_backend_composer_state tmux fm:0.0' _ "$ROOT"
}

# A model name that carries its own level refuses --effort.
AGY_MODEL_ARGS="--effort low"
[ -z "${FM_AGY_LIVE_MODEL:-}" ] || AGY_MODEL_ARGS="--model $(printf '%q' "$FM_AGY_LIVE_MODEL")"

mkdir -p "$LAB/project" "$LAB/home/state" "$LAB/home/config" "$LAB/notify-bin"
SETTINGS=$(jq -cn --arg w "$LAB/project" '{trustedWorkspaces:[$w]}')
t new-session -d -s fm -x 120 -y 40 -c "$LAB/project" \
  "exec $(printf '%q' "$AGY_BIN") $AGY_MODEL_ARGS --settings $(printf '%q' "$SETTINGS") --dangerously-skip-permissions" \
  || fail "could not start agy in a private tmux server"

ready=0
for _ in $(seq 1 60); do
  if [ "$(composer_state)" = empty ]; then
    ready=1
    break
  fi
  sleep 1
done
[ "$ready" = 1 ] || fail "agy $VERSION never showed an empty chat box: $(screen | grep -v '^$' | tail -n 8)"
pass "desk send: real agy $VERSION's idle, empty chat box reads empty"

t display-message -p -t fm:0.0 '#{pane_pid}' > "$LAB/home/state/.lock"
# A send that falls back to the mailbox raises a macOS notification; a
# stand-in osascript keeps it off the owner's screen for a lab message.
printf '#!/bin/sh\nexit 0\n' > "$LAB/notify-bin/osascript"
chmod +x "$LAB/notify-bin/osascript"
send() {
  env -u TMUX -u TMUX_PANE -u HERDR_ENV -u HERDR_PANE_ID -u HERDR_SOCKET_PATH \
    PATH="$LAB/notify-bin:$PATH" FM_HOME="$LAB/home" FM_STATE_OVERRIDE="$LAB/home/state" \
    FM_DESK_VOICE_RING_DELAYS= "$DESK" send --source live-test "$1"
}

t send-keys -t fm:0.0 -l "$DRAFT"
sleep 1
[ "$(composer_state)" = pending ] || fail "agy $VERSION's typed draft did not read pending"
out=$(send 'Reply with only the word OSPREY') || fail "send failed: $out"
case "$out" in
  'mailbox: '*) ;;
  *) fail "agy $VERSION: a draft in the chat box must send the message to the mailbox, got: $out" ;;
esac
screen | grep -qF "> $DRAFT" || fail "agy $VERSION: the draft did not stay in the chat box: $(screen | grep -v '^$' | tail -n 6)"
! screen | grep -qF OSPREY || fail "agy $VERSION: the refused message reached the chat box"
pass "desk send: a draft in real agy $VERSION's chat box sends the message to the mailbox and stays put"

# Clear only the test's own invented draft to exercise an empty first mate.
t send-keys -t fm:0.0 C-u
sleep 1
[ "$(composer_state)" = empty ] || fail "agy $VERSION: the test draft did not clear"
# The first line alone asks for nothing, so an early Enter at the line break
# would answer before the second line arrives.
out=$(send $'Read both lines before you answer.\nReply with only the word HERON') || fail "send failed: $out"
case "$out" in
  'sent: tmux '*) ;;
  *) fail "agy $VERSION: expected the two-line message to be sent, got: $out" ;;
esac
answered=0
for _ in $(seq 1 90); do
  if screen | grep -q '^  HERON'; then
    answered=1
    break
  fi
  sleep 1
done
[ "$answered" = 1 ] || fail "agy $VERSION never answered the two-line message: $(screen | grep -v '^$' | tail -n 12)"
screen | grep -A1 -F '> Read both lines before you answer.' | grep -qF '  Reply with only the word HERON' \
  || fail "agy $VERSION: the two lines did not arrive as one user turn: $(screen | grep -v '^$' | tail -n 12)"
pass "desk send: real agy $VERSION takes a two-line message as one user turn, both lines kept"
