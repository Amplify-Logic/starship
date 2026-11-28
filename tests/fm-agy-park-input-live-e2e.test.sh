#!/usr/bin/env bash
# Opt-in live guard for the Antigravity (agy) Stop-hook park yielding to owner
# input (bin/fm-turnend-guard-agy.sh header "Owner input yields").
#
# agy holds a message typed while a Stop hook runs until the hook returns, so
# the park must notice it on disk and stand down. Where agy records it is a
# vendor surface: the conversation's messages/undelivered/ entry under Send
# Immediately, and the prompt-history line under Queue. tests/fm-agy-primary.test.sh
# pins the logic against fixtures; this guard proves both settings against the
# installed agy in its interactive TUI, on a private tmux server. For each
# setting it parks a first mate home on a real watcher, types a message, and
# requires the reply to arrive and the next turn end to park again.
# It uses agy's own signed-in configuration as it is: it never changes HOME or
# the stored settings file (the trust entry and the setting ride agy's
# session-only --settings) and never starts a sign-in, and the throwaway home
# registers no host supervision sentinel.
# FM_AGY_LIVE_MODEL selects a model; without it agy uses its own default.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

fm_live_gate opt-in FM_AGY_PARK_INPUT_LIVE,FM_AGY_PARK_INPUT_LIVE_E2E agy jq tmux

AGY_BIN=${FM_AGY_BIN:-$(command -v agy 2>/dev/null || true)}
[ -n "$AGY_BIN" ] && [ -x "$AGY_BIN" ] \
  || fail "agy not found; install it or set FM_AGY_BIN"
AGY_VERSION=$("$AGY_BIN" --version 2>/dev/null | head -n 1)

LAB=$(mktemp -d "${TMPDIR:-/tmp}/fm-agy-park-input-live.XXXXXX") || fail "could not create isolated agy lab"
LAB=$(cd "$LAB" && pwd -P)
HOME_DIR="$LAB/home"
SOCK="fm-agy-park-input-$$"
cleanup() {
  tmux -L "$SOCK" kill-server >/dev/null 2>&1 || true
  [ -x "$HOME_DIR/bin/fm-supervision-sentinel.sh" ] \
    && FM_HOME="$HOME_DIR" "$HOME_DIR/bin/fm-supervision-sentinel.sh" disarm >/dev/null 2>&1
  [ -x "$HOME_DIR/bin/fm-watch-arm.sh" ] && FM_HOME="$HOME_DIR" "$HOME_DIR/bin/fm-watch-arm.sh" --stop >/dev/null 2>&1
  rm -rf -- "$LAB"
}
trap cleanup EXIT

# A model name that carries its own level refuses --effort.
AGY_MODEL_ARGS="--effort low"
[ -z "${FM_AGY_LIVE_MODEL:-}" ] || AGY_MODEL_ARGS="--model $(printf '%q' "$FM_AGY_LIVE_MODEL")"

mkdir -p "$HOME_DIR"
(cd "$ROOT" && tar --exclude=.git --exclude=state --exclude=projects --exclude=node_modules -cf - .) \
  | (cd "$HOME_DIR" && tar -xf -) \
  || fail "could not stage the working tree into the throwaway home"
git init -q -b main "$HOME_DIR"
git -C "$HOME_DIR" add -A >/dev/null 2>&1 || true
git -C "$HOME_DIR" -c user.email=fmtest@example.invalid -c user.name=fmtest \
  commit -q -m "live-e2e fixture" >/dev/null 2>&1 || true
mkdir -p "$HOME_DIR/state" "$HOME_DIR/data" "$HOME_DIR/config"

pane() { tmux -L "$SOCK" capture-pane -p -J -t park 2>/dev/null; }

wait_for() {  # <seconds> <description> <command...>
  local limit=$1 what=$2 i=0
  shift 2
  until "$@"; do
    i=$((i + 1))
    [ "$i" -lt $((limit * 2)) ] \
      || fail "agy $AGY_VERSION: $what within ${limit}s; pane: $(pane | grep -v '^$' | tail -n 12)"
    sleep 0.5
  done
}

parked() { [ -s "$HOME_DIR/state/.agy-park-owner" ] && [ -e "$HOME_DIR/state/.last-watcher-beat" ]; }
replied() { pane | grep -q "$1"; }
reparked() { parked && [ "$(cat "$HOME_DIR/state/.agy-park-owner" 2>/dev/null)" != "$1" ]; }

for MODE in send-immediately queue; do
  tmux -L "$SOCK" kill-server >/dev/null 2>&1 || true
  FM_HOME="$HOME_DIR" "$HOME_DIR/bin/fm-watch-arm.sh" --stop >/dev/null 2>&1 || true
  rm -f "$HOME_DIR/state/.lock" "$HOME_DIR/state/.agy-park-owner" "$HOME_DIR/state/.last-watcher-beat"
  : > "$HOME_DIR/state/live-task.meta"
  SETTINGS=$(jq -cn --arg w "$HOME_DIR" --arg q "$MODE" '{trustedWorkspaces:[$w],queuedMessages:$q}')
  PIECE="$$x${#MODE}"
  TOKEN="PARK$PIECE"
  tmux -L "$SOCK" new-session -d -s park -x 220 -y 60 -c "$HOME_DIR" \
    "exec env -u FM_ROOT_OVERRIDE -u FM_STATE_OVERRIDE FM_SUPERVISION_SENTINEL_MODE=off FM_HOME=$(printf '%q' "$HOME_DIR") $(printf '%q' "$AGY_BIN") --prompt-interactive 'Reply with exactly the word READY and nothing else, without running any command.' $AGY_MODEL_ARGS --settings $(printf '%q' "$SETTINGS") --dangerously-skip-permissions" \
    || fail "could not start agy on a private tmux server"
  tmux -L "$SOCK" display -p -t park '#{pane_pid}' > "$HOME_DIR/state/.lock"

  wait_for 180 "the first turn end never parked on a real watcher ($MODE)" parked
  OWNER=$(cat "$HOME_DIR/state/.agy-park-owner")
  sleep 2
  tmux -L "$SOCK" send-keys -t park -l "Join the two pieces PARK and $PIECE with nothing between them, and reply with only the joined text. Do not run any command."
  sleep 1
  tmux -L "$SOCK" send-keys -t park Enter
  wait_for 120 "a message typed under $MODE never reached the model while the turn end was parked" replied "$TOKEN"
  pass "agy park live ($AGY_VERSION): under $MODE the park yields and the message typed behind it is answered"
  wait_for 120 "the turn end after the answered message never parked again ($MODE)" reparked "$OWNER"
  pass "agy park live ($AGY_VERSION): under $MODE the next turn end parks again, so supervision stays armed"
  tmux -L "$SOCK" send-keys -t park /quit Enter
  sleep 2
done
rm -f "$HOME_DIR/state/live-task.meta"
