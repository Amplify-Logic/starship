#!/usr/bin/env bash
# Behavior tests for the Claude login lapse alert (bin/fm-login-lapse.sh).
#
# The regression this pins: a Claude login reached its time limit while the
# owner was away. Every Claude turn after that ended in a StopFailure whose
# payload carried error "authentication_failed" ("Login reached its time limit
# - Please run /login"), every worker stopped, and nothing told the owner for
# hours. The hook must turn that turn-end event into exactly one alert per
# lapse, through the configured active-alert channels, and clear the lapse
# once a turn ends normally again.
#
# Delivery runs through the real one-shot alert owner
# (bin/fm-supervise-daemon.sh --active-alert) with a `command:` channel in the
# fixture home's config/wedge-alarm that only appends to a file, so no test
# posts a real notification.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

TMP_ROOT=$(fm_test_tmproot fm-login-lapse)
fm_git_identity fmtest fmtest@example.invalid
unset FM_HOME CLAUDE_CONFIG_DIR FM_WEDGE_ALARM_CHANNEL FM_WEDGE_ALARM_EXEC FM_WEDGE_ALARM_TITLE \
  FM_STATE_OVERRIDE FM_CONFIG_OVERRIDE FM_ROOT_OVERRIDE GROK_AGENT GROK_HOOK_EVENT || true

# A home whose only alert channel records "<title>\t<summary>" per delivery.
make_home() {  # <dir>
  local dir=$1
  mkdir -p "$dir/state" "$dir/config"
  printf '%s\n' "command:printf '%s\t%s\n' \"\$FM_WEDGE_ALARM_TITLE\" \"\$1\" >> '$dir/alerts.log'" \
    > "$dir/config/wedge-alarm"
  printf '%s\n' "$dir"
}

# A genuine primary checkout carrying this branch's bin/, for the tracked
# .claude/settings.json entries, which resolve the home from their own root.
make_primary() {  # <dir>
  local dir=$1
  make_home "$dir" >/dev/null
  git init -q "$dir"
  git -C "$dir" commit -q --allow-empty -m init
  : > "$dir/AGENTS.md"
  cp -R "$ROOT/bin" "$dir/bin"
  printf '%s\n' "$dir"
}

stop_failure() {  # <error> [message]
  jq -cn --arg e "$1" --arg m "${2:-Login reached its time limit · Please run /login}" \
    '{session_id:"s1",hook_event_name:"StopFailure",error:$e,last_assistant_message:$m}'
}

stop_ok() {
  jq -cn '{session_id:"s1",hook_event_name:"Stop",stop_hook_active:false,last_assistant_message:"done"}'
}

# Fire the worker-style hook, which names its home's state and config.
fire() {  # <home> <payload>
  printf '%s\n' "$2" | "$ROOT/bin/fm-login-lapse.sh" hook --state "$1/state" --config "$1/config"
}

alert_count() { [ -f "$1/alerts.log" ] && wc -l < "$1/alerts.log" | tr -d ' ' || echo 0; }

test_a_lapsed_login_alerts_once_and_says_what_to_do() {
  local home out
  home=$(make_home "$TMP_ROOT/once")
  fire "$home" "$(stop_failure authentication_failed)" || fail "the hook must exit 0"
  [ "$(alert_count "$home")" = 1 ] || fail "a lapsed login must send one alert, saw $(alert_count "$home")"
  out=$(cat "$home/alerts.log")
  case "$out" in
    *"CLAUDE LOGIN LAPSED"*) ;;
    *) fail "the alert must carry the login-lapse title, got: $out" ;;
  esac
  case "$out" in
    *"/login"*) ;;
    *) fail "the alert must say to run /login, got: $out" ;;
  esac
  # Every other worker and the primary hit the same wall; one lapse, one alert.
  fire "$home" "$(stop_failure authentication_failed)"
  fire "$home" "$(stop_failure authentication_failed)"
  [ "$(alert_count "$home")" = 1 ] || fail "later turn ends in the same lapse must not alert again, saw $(alert_count "$home")"
  pass "a lapsed login sends one alert per lapse that says to run /login"
}

test_the_login_message_alone_is_enough() {
  local home
  home=$(make_home "$TMP_ROOT/message-only")
  fire "$home" "$(stop_failure unknown "Login reached its time limit · Please run /login")"
  [ "$(alert_count "$home")" = 1 ] || fail "the /login message must count as a lapse without the error code"
  pass "the login message carries the verdict when the error code is missing"
}

test_other_turn_failures_stay_silent() {
  local home
  home=$(make_home "$TMP_ROOT/other-errors")
  fire "$home" "$(stop_failure server_error "API Error: 500")"
  fire "$home" "$(stop_failure rate_limit "You have hit your limit")"
  fire "$home" "$(stop_ok)"
  [ "$(alert_count "$home")" = 0 ] || fail "only a lapsed login may alert, saw $(alert_count "$home")"
  [ "$("$ROOT/bin/fm-login-lapse.sh" status --state "$home/state")" = "no lapsed login" ] \
    || fail "other failures must leave no lapse record"
  pass "server errors, usage limits and normal turn ends send nothing"
}

test_a_working_login_clears_the_lapse() {
  local home
  home=$(make_home "$TMP_ROOT/clear")
  fire "$home" "$(stop_failure authentication_failed)"
  "$ROOT/bin/fm-login-lapse.sh" status --state "$home/state" | grep -q ' lapsed since=' \
    || fail "status must report the open lapse"
  fire "$home" "$(stop_ok)"
  "$ROOT/bin/fm-login-lapse.sh" status --state "$home/state" | grep -q ' lapsed since=' \
    && fail "a normal turn end must clear the lapse"
  fire "$home" "$(stop_failure authentication_failed)"
  [ "$(alert_count "$home")" = 2 ] || fail "a new lapse after a working login must alert again, saw $(alert_count "$home")"
  pass "a normal turn end clears the lapse, and the next lapse alerts again"
}

test_a_failed_delivery_is_retried() {
  local home
  home=$(make_home "$TMP_ROOT/retry")
  printf '%s\n' 'command:exit 1' > "$home/config/wedge-alarm"
  fire "$home" "$(stop_failure authentication_failed)"
  printf '%s\n' "command:printf '%s\t%s\n' \"\$FM_WEDGE_ALARM_TITLE\" \"\$1\" >> '$home/alerts.log'" \
    > "$home/config/wedge-alarm"
  fire "$home" "$(stop_failure authentication_failed)"
  [ "$(alert_count "$home")" = 1 ] || fail "an alert that could not be sent must be tried again, saw $(alert_count "$home")"
  fire "$home" "$(stop_failure authentication_failed)"
  [ "$(alert_count "$home")" = 1 ] || fail "once sent, the lapse must not alert again"
  pass "an alert that could not be sent is tried again at the next failed turn"
}

test_each_account_lapses_on_its_own() {
  local home out
  home=$(make_home "$TMP_ROOT/accounts")
  fire "$home" "$(stop_failure authentication_failed)"
  printf '%s\n' "$(stop_failure authentication_failed)" | CLAUDE_CONFIG_DIR="$TMP_ROOT/second-account" \
    "$ROOT/bin/fm-login-lapse.sh" hook --state "$home/state" --config "$home/config"
  [ "$(alert_count "$home")" = 2 ] || fail "a second account's lapse must alert on its own, saw $(alert_count "$home")"
  out=$(tail -n 1 "$home/alerts.log")
  case "$out" in
    *"CLAUDE_CONFIG_DIR=$TMP_ROOT/second-account"*) ;;
    *) fail "a pinned account's alert must say how to sign that account in, got: $out" ;;
  esac
  # The ordinary account working again says nothing about the second one.
  fire "$home" "$(stop_ok)"
  printf '%s\n' "$(stop_failure authentication_failed)" | CLAUDE_CONFIG_DIR="$TMP_ROOT/second-account" \
    "$ROOT/bin/fm-login-lapse.sh" hook --state "$home/state" --config "$home/config"
  [ "$(alert_count "$home")" = 2 ] || fail "another account's working login must not clear this lapse"
  pass "each Claude account lapses and clears on its own"
}

# The primary's tracked .claude/settings.json entries resolve the home from
# their own checkout, alert on a lapsed StopFailure, and clear on Stop.
test_tracked_primary_entries_alert_and_clear() {
  local dir cmd
  dir=$(make_primary "$TMP_ROOT/primary")
  cmd=$(jq -r '[.hooks.StopFailure[].hooks[] | select(.command | contains("fm-login-lapse.sh"))] | if length == 1 then .[0].command else empty end' \
    "$ROOT/.claude/settings.json")
  [ -n "$cmd" ] || fail "the primary must register the login lapse hook once on StopFailure"
  printf '%s\n' "$(stop_failure authentication_failed)" | CLAUDE_PROJECT_DIR="$dir" bash -c "$cmd" \
    || fail "the tracked StopFailure entry must exit 0"
  [ "$(alert_count "$dir")" = 1 ] || fail "the primary's lapsed turn must alert, saw $(alert_count "$dir")"
  cmd=$(jq -r '[.hooks.Stop[].hooks[] | select(.command | contains("fm-login-lapse.sh"))] | if length == 1 then .[0].command else empty end' \
    "$ROOT/.claude/settings.json")
  [ -n "$cmd" ] || fail "the primary must register the login lapse hook once on Stop"
  printf '%s\n' "$(stop_ok)" | CLAUDE_PROJECT_DIR="$dir" bash -c "$cmd" || fail "the tracked Stop entry must exit 0"
  "$dir/bin/fm-login-lapse.sh" status | grep -q ' lapsed since=' && fail "the primary's normal turn end must clear the lapse"
  pass "the primary's tracked entries alert on a lapsed login and clear on a normal turn end"
}

# A worker worktree of this repository loads the same tracked settings; there
# the tracked entry stays inert, because the worker's own hooks report to its
# home.
test_tracked_entry_is_inert_outside_a_primary() {
  local proj wt cmd
  proj="$TMP_ROOT/inert-project"
  wt="$TMP_ROOT/inert-worktree"
  make_primary "$proj" >/dev/null
  git -C "$proj" add -A >/dev/null && git -C "$proj" commit -qm files
  git -C "$proj" worktree add -q "$wt" >/dev/null 2>&1 || fail "could not make the fixture worktree"
  make_home "$wt" >/dev/null
  cmd=$(jq -r '.hooks.StopFailure[].hooks[] | select(.command | contains("fm-login-lapse.sh")) | .command' \
    "$ROOT/.claude/settings.json")
  printf '%s\n' "$(stop_failure authentication_failed)" | CLAUDE_PROJECT_DIR="$wt" bash -c "$cmd"
  [ "$(alert_count "$wt")" = 0 ] || fail "the tracked entry must stay inert in a worker worktree"
  pass "the tracked entry stays inert in a worker worktree"
}

# A secondmate home loads its own tracked settings beside the spawn-written
# hook that already reports to the launching home, so the tracked entry must
# not send a second alert from the secondmate home.
test_tracked_entry_is_inert_in_a_secondmate_home() {
  local proj sm cmd
  proj="$TMP_ROOT/sm-project"
  sm="$TMP_ROOT/sm-home"
  make_primary "$proj" >/dev/null
  git -C "$proj" add -A >/dev/null && git -C "$proj" commit -qm files
  git -C "$proj" worktree add -q "$sm" >/dev/null 2>&1 || fail "could not make the fixture secondmate home"
  make_home "$sm" >/dev/null
  printf 'sm-lapse\n' > "$sm/.fm-secondmate-home"
  cmd=$(jq -r '.hooks.StopFailure[].hooks[] | select(.command | contains("fm-login-lapse.sh")) | .command' \
    "$ROOT/.claude/settings.json")
  printf '%s\n' "$(stop_failure authentication_failed)" | CLAUDE_PROJECT_DIR="$sm" bash -c "$cmd"
  [ "$(alert_count "$sm")" = 0 ] || fail "the tracked entry must stay inert in a secondmate home"
  [ -d "$sm/state/login-lapse" ] && fail "the tracked entry must record nothing in a secondmate home"
  pass "the tracked entry stays inert in a secondmate home"
}

fm_test_run \
  test_a_lapsed_login_alerts_once_and_says_what_to_do \
  test_the_login_message_alone_is_enough \
  test_other_turn_failures_stay_silent \
  test_a_working_login_clears_the_lapse \
  test_a_failed_delivery_is_retried \
  test_each_account_lapses_on_its_own \
  test_tracked_primary_entries_alert_and_clear \
  test_tracked_entry_is_inert_outside_a_primary \
  test_tracked_entry_is_inert_in_a_secondmate_home
