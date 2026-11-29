#!/usr/bin/env bash
# Behavior tests for Antigravity CLI (agy) as a firstmate PRIMARY and SECONDMATE
# harness (.agents/hooks.json, bin/fm-sessionstart-agy.sh,
# bin/fm-turnend-guard-agy.sh, bin/fm-turnend-guard.sh --agy,
# PreToolUse --agy seatbelts, session-lock agy ancestry, and supervision model).
# shellcheck disable=SC2016 # single quotes are deliberate: $FM_HOME expands inside the fake harness child
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

TMP_ROOT=$(fm_test_tmproot fm-agy-primary)
fm_git_identity fmtest fmtest@example.invalid

FAKEBIN=$(fm_fakebin "$TMP_ROOT")
CC_BIN=$(command -v cc 2>/dev/null || command -v gcc 2>/dev/null || true)
[ -n "$CC_BIN" ] || fail "a C compiler is required to build the fake agy process"
cat > "$TMP_ROOT/fake-agy.c" <<'C'
#include <errno.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

int main(int argc, char **argv) {
  int status;
  pid_t child;
  if (argc != 3 || strcmp(argv[1], "-c") != 0) return 64;
  child = fork();
  if (child < 0) return 70;
  if (child == 0) {
    execl("/bin/bash", "bash", "-c", argv[2], (char *)0);
    _exit(127);
  }
  while (waitpid(child, &status, 0) < 0) {
    if (errno != EINTR) return 71;
  }
  if (WIFEXITED(status)) return WEXITSTATUS(status);
  if (WIFSIGNALED(status)) return 128 + WTERMSIG(status);
  return 72;
}
C
"$CC_BIN" -o "$FAKEBIN/agy" "$TMP_ROOT/fake-agy.c" \
  || fail "could not build the fake agy process"
FAKE_AGY="$FAKEBIN/agy"

run_under_agy() {
  env -u CLAUDECODE -u CLAUDE_PID -u CLAUDE_CODE_SESSION_ID \
      -u CURSOR_AGENT -u CURSOR_INVOKED_AS \
      -u GEMINI_CLI -u ATLASSIAN_AGENT_TYPE -u ROVODEV_CLI \
      -u PI_CODING_AGENT -u FM_PI_HARNESS -u FM_OMP_HARNESS -u GROK_AGENT \
      "$@" "$FAKE_AGY" -c "$AGY_CHILD_CMD"
}

install_scripts() {
  local dir=$1 f
  mkdir -p "$dir/bin" "$dir/docs" "$dir/.agents"
  for f in fm-sessionstart-agy.sh fm-turnend-guard-agy.sh \
           fm-turnend-guard.sh fm-sessionstart-run.sh fm-sessionstart-nudge.sh \
           fm-arm-pretool-check.sh fm-cd-pretool-check.sh fm-subagent-pretool-check.sh \
           fm-claude-stop-autoarm.sh fm-hook-host-lib.sh \
           fm-primary-scope-lib.sh fm-supervision-lib.sh fm-wake-lib.sh fm-path-lib.sh \
           fm-session-lock-lib.sh fm-omp-process-lib.sh fm-cursor-lib.sh fm-gemini-lib.sh fm-hermes-process-lib.sh fm-operational-input.sh \
           fm-supervision-instructions.sh fm-harness.sh fm-lock.sh \
           fm-gate-refuse-lib.sh fm-afk-contract.sh fm-classify-lib.sh fm-timeout-lib.sh \
           fm-supervision-engine-lib.sh fm-lease-lib.sh; do
    if [ -f "$ROOT/bin/$f" ]; then
      cp "$ROOT/bin/$f" "$dir/bin/$f"
      chmod +x "$dir/bin/$f"
    fi
  done
  cp "$ROOT/bin/fm-arm-command-policy.mjs" "$dir/bin/fm-arm-command-policy.mjs"
  cp "$ROOT/bin/fm-cd-command-policy.mjs" "$dir/bin/fm-cd-command-policy.mjs"
  cp -R "$ROOT/docs/supervision-protocols" "$dir/docs/supervision-protocols"
  if [ -f "$ROOT/.agents/hooks.json" ]; then
    cp "$ROOT/.agents/hooks.json" "$dir/.agents/hooks.json"
  fi
}

make_primary_dir() {
  local dir=$1
  mkdir -p "$dir/state" "$dir/data" "$dir/config"
  git init -q -b main "$dir"
  git -C "$dir" commit -q --allow-empty -m init
  : > "$dir/AGENTS.md"
  install_scripts "$dir"
  printf '%s\n' "$dir"
}

install_digest_fixture() {
  local dir=$1
  cat > "$dir/bin/fm-session-start.sh" <<'SH'
#!/usr/bin/env bash
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_HOME="${FM_HOME:-$(cd "$SCRIPT_DIR/.." && pwd)}"
printf '%s\n' "$*" >> "$FM_HOME/state/digest-args"
"$SCRIPT_DIR/fm-lock.sh" || true
"$SCRIPT_DIR/fm-supervision-instructions.sh"
SH
  chmod +x "$dir/bin/fm-session-start.sh"
}

# An arm fixture standing in for bin/fm-watch-arm.sh, speaking its real output
# contract: a "watcher: ..." status line, then the watcher's reason line on an
# actionable close, or a FAILED line and a nonzero exit.
write_arm_fixture() {  # <dir> <kind>
  local dir=$1 kind=$2
  case "$kind" in
    actionable)
      cat > "$dir/bin/fm-watch-arm.sh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$$" >> "$FM_HOME/state/arm-ran"
printf 'watcher: started pid=%s (beacon fresh)\n' "$$"
printf 'signal: state/task1.status\n'
exit 0
SH
      ;;
    failed)
      cat > "$dir/bin/fm-watch-arm.sh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$$" >> "$FM_HOME/state/arm-ran"
printf 'watcher: FAILED - no live watcher with a fresh beacon\n'
exit 1
SH
      ;;
    slow-failed)
      cat > "$dir/bin/fm-watch-arm.sh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$$" >> "$FM_HOME/state/arm-ran"
sleep 1.5
printf 'watcher: FAILED - cycle ended without an actionable reason\n'
exit 1
SH
      ;;
    attached-close)
      cat > "$dir/bin/fm-watch-arm.sh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$$" >> "$FM_HOME/state/arm-ran"
printf 'watcher: attached pid=%s (beacon 1s)\n' "$$"
exit 0
SH
      ;;
    slow)
      cat > "$dir/bin/fm-watch-arm.sh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$$" >> "$FM_HOME/state/arm-ran"
printf 'watcher: started pid=%s (beacon fresh)\n' "$$"
i=0
while [ ! -e "$FM_HOME/state/arm-release" ] && [ "$i" -lt 600 ]; do
  sleep 0.05
  i=$((i + 1))
done
printf 'signal: state/task1.status\n'
exit 0
SH
      ;;
  esac
  chmod +x "$dir/bin/fm-watch-arm.sh"
}

# A supervision host fixture standing in for bin/fm-supervision-host.sh: it
# records its primary pin and arguments, then closes the way <kind> says.
write_host_fixture() {  # <dir> <kind>
  local dir=$1 kind=$2
  {
    printf '#!/usr/bin/env bash\n'
    printf 'printf "%%s\\t%%s\\n" "${FM_SUPERVISION_HOST_PRIMARY:-}" "$*" >> "$FM_HOME/state/host-ran"\n'
    case "$kind" in
      handback)
        printf 'printf "watcher: started pid=%%s (beacon fresh)\\n" "$$"\n'
        printf 'printf "stale: fixture-win needs a look\\n"\n'
        printf 'printf "supervision-host: the away session could not take this wake: fixture; this wake is yours\\n"\n'
        ;;
      stood-down)
        printf 'printf "supervision-host stood down: this session no longer owns supervision\\n"\n'
        ;;
    esac
    printf 'exit 0\n'
  } > "$dir/bin/fm-supervision-host.sh"
  chmod +x "$dir/bin/fm-supervision-host.sh"
}

make_healthy_watcher() {
  local dir=$1 pid=${2:-$$} identity
  mkdir -p "$dir/state/.watch.lock"
  [ -f "$dir/bin/fm-watch.sh" ] || {
    printf '#!/usr/bin/env bash\nexit 0\n' > "$dir/bin/fm-watch.sh"
    chmod +x "$dir/bin/fm-watch.sh"
  }
  identity=$(fm_test_pid_identity "$pid")
  printf '%s\n' "$pid" > "$dir/state/.watch.lock/pid"
  printf '%s\n' "$dir" > "$dir/state/.watch.lock/fm-home"
  printf '%s\n' "$dir/bin/fm-watch.sh" > "$dir/state/.watch.lock/watcher-path"
  printf '%s\n' "$identity" > "$dir/state/.watch.lock/pid-identity"
  : > "$dir/state/.last-watcher-beat"
}

# --- 1. .agents/hooks.json registration & CWD contract -----------------------

test_agents_hooks_json_registration_and_cwd_contract() {
  local reg dir cmd out status
  reg="$ROOT/.agents/hooks.json"
  [ -f "$reg" ] || fail "firstmate must ship a tracked .agents/hooks.json"
  # agy 1.4.9 reads every top-level key as a named hook spec and silently drops
  # the whole file on any other shape: SessionStart and Stop are flat handler
  # lists, PreToolUse is grouped under matcher/hooks.
  jq -e '
    type == "object" and length > 0
    and all(.[]; type == "object")
    and ([.[] | .SessionStart // empty | .[] | (.command | type) == "string"] | length > 0 and all)
    and ([.[] | .Stop // empty | .[] | (.command | type) == "string"] | length > 0 and all)
    and ([.[] | .PreToolUse // empty | .[] | (.matcher | type) == "string" and ([.hooks[].command | type == "string"] | length > 0 and all)] | length > 0 and all)
  ' "$reg" >/dev/null 2>&1 \
    || fail ".agents/hooks.json must be agy named hook specs with flat SessionStart/Stop and grouped PreToolUse handlers"
  jq -e '[.[] | .Stop // empty | .[] | select(.command | contains("fm-turnend-guard-agy.sh")) | .timeout] | length > 0 and all(. == 28800)' "$reg" >/dev/null 2>&1 \
    || fail ".agents/hooks.json Stop must allow the park the 28800s hook budget Cursor and Claude use"

  dir=$(make_primary_dir "$TMP_ROOT/hooks-cwd")
  install_digest_fixture "$dir"

  cmd=$(jq -r '[.[] | .SessionStart // empty | .[].command][0] // empty' "$reg")
  [ -n "$cmd" ] || fail "SessionStart hook command missing from .agents/hooks.json"

  AGY_CHILD_CMD='cd "$FM_HOME/.agents" && eval "$HOOK_CMD"'
  out=$(printf '{"sessionId":"s-1","conversationId":"c-1","workspacePaths":["%s"],"source":"new"}' "$dir" \
    | run_under_agy FM_HOME="$dir" HOOK_CMD="$cmd" 2>/dev/null)
  status=$?
  expect_code 0 "$status" "SessionStart hook command must succeed from .agents/ CWD"
  printf '%s' "$out" | jq -e '.injectSteps[0].systemMessage.systemMessage | length > 0' >/dev/null 2>&1 \
    || fail "SessionStart hook command from .agents/ CWD did not emit injectSteps JSON: $out"

  rm -f "$dir/state/.lock"
  AGY_CHILD_CMD='cd "$FM_HOME" && eval "$HOOK_CMD"'
  out=$(printf '{"sessionId":"s-1","conversationId":"c-1","workspacePaths":["%s"],"source":"new"}' "$dir" \
    | run_under_agy FM_HOME="$dir" HOOK_CMD="$cmd" 2>/dev/null)
  status=$?
  expect_code 0 "$status" "SessionStart hook command must succeed from repo root CWD"
  printf '%s' "$out" | jq -e '.injectSteps[0].systemMessage.systemMessage | length > 0' >/dev/null 2>&1 \
    || fail "SessionStart hook command from repo root CWD did not emit injectSteps JSON: $out"

  pass ".agents/hooks.json: valid JSON and hook commands resolve from both .agents/ and repo root"
}

# --- 2. bin/fm-sessionstart-agy.sh -------------------------------------------

test_sessionstart_agy_primary_secondmate_and_worktree_scope() {
  local dir out msg base sm wt
  dir=$(make_primary_dir "$TMP_ROOT/session-primary")
  install_digest_fixture "$dir"
  [ -x "$dir/bin/fm-sessionstart-agy.sh" ] || fail "bin/fm-sessionstart-agy.sh is missing or not executable"

  AGY_CHILD_CMD='"$FM_HOME/bin/fm-sessionstart-agy.sh"'
  out=$(printf '{"sessionId":"s-1","conversationId":"c-1","workspacePaths":["%s"],"source":"new"}' "$dir" \
    | run_under_agy FM_HOME="$dir" 2>/dev/null)
  [ -f "$dir/state/.lock" ] || fail "fm-sessionstart-agy.sh must acquire state/.lock in primary checkout"
  msg=$(printf '%s' "$out" | jq -r '.injectSteps[0].systemMessage.systemMessage // empty' 2>/dev/null)
  assert_contains "$msg" "SUPERVISION OPERATING INSTRUCTIONS - primary harness: agy" \
    "primary SessionStart must inject agy supervision instructions"

  base=$(make_primary_dir "$TMP_ROOT/session-base")
  sm="$TMP_ROOT/session-sm"
  fm_git_worktree "$base" "$sm" fm/agy-sm-home
  mkdir -p "$sm/state" "$sm/data" "$sm/config"
  : > "$sm/AGENTS.md"
  printf 'sm-agy\n' > "$sm/.fm-secondmate-home"
  install_scripts "$sm"
  install_digest_fixture "$sm"

  AGY_CHILD_CMD='"$FM_HOME/bin/fm-sessionstart-agy.sh"'
  out=$(printf '{"sessionId":"s-2","conversationId":"c-2","workspacePaths":["%s"],"source":"new"}' "$sm" \
    | run_under_agy FM_HOME="$sm" FM_ROOT_OVERRIDE="$sm" 2>/dev/null)
  [ -f "$sm/state/.lock" ] || fail "fm-sessionstart-agy.sh must acquire state/.lock in seeded secondmate worktree"
  msg=$(printf '%s' "$out" | jq -r '.injectSteps[0].systemMessage.systemMessage // empty' 2>/dev/null)
  assert_contains "$msg" "SUPERVISION OPERATING INSTRUCTIONS - primary harness: agy" \
    "secondmate SessionStart must inject agy supervision instructions"

  wt="$TMP_ROOT/session-crew-wt"
  git -C "$base" worktree add --quiet -b fm/agy-crew-wt "$wt"
  mkdir -p "$wt/state"
  : > "$wt/AGENTS.md"
  install_scripts "$wt"
  install_digest_fixture "$wt"

  AGY_CHILD_CMD='"$FM_HOME/bin/fm-sessionstart-agy.sh"'
  out=$(printf '{"sessionId":"s-3","conversationId":"c-3","workspacePaths":["%s"],"source":"new"}' "$wt" \
    | run_under_agy FM_HOME="$wt" FM_ROOT_OVERRIDE="$wt" 2>/dev/null)
  assert_equals "{}" "$out" "crewmate worktree without .fm-secondmate-home must emit {}"
  [ ! -e "$wt/state/.lock" ] || fail "crewmate worktree must not create state/.lock"

  pass "fm-sessionstart-agy: runs in primary and seeded secondmate homes, stands down with {} in crewmate worktree"
}

# --- 3. bin/fm-turnend-guard-agy.sh & bin/fm-turnend-guard.sh --agy ----------

run_agy_stop() {
  local dir=$1 payload=$2
  AGY_CHILD_CMD='
    printf "%s\n" "$$" > "$FM_HOME/state/.lock"
    "$FM_HOME/bin/fm-turnend-guard-agy.sh"
  '
  printf '%s' "$payload" | run_under_agy FM_HOME="$dir" FM_AGY_PARK_POLL=1 \
    FM_AGY_HISTORY_FILE="${FM_AGY_HISTORY_FILE:-$dir/no-agy-history.jsonl}" 2>/dev/null
}

test_turnend_guard_agy_actionable_wake_followup() {
  local dir payload out decision reason
  dir=$(make_primary_dir "$TMP_ROOT/stop-wake")
  [ -x "$dir/bin/fm-turnend-guard-agy.sh" ] || fail "bin/fm-turnend-guard-agy.sh is missing or not executable"
  : > "$dir/state/task1.meta"
  printf '2\n' > "$dir/state/.turnend-blocks"
  write_arm_fixture "$dir" actionable
  write_host_fixture "$dir" handback
  payload='{"sessionId":"s-1","conversationId":"c-1","executionNum":1,"terminationReason":"NO_TOOL_CALL"}'
  out=$(run_agy_stop "$dir" "$payload")
  decision=$(printf '%s' "$out" | jq -r '.decision // empty' 2>/dev/null)
  reason=$(printf '%s' "$out" | jq -r '.reason // empty' 2>/dev/null)
  assert_equals "continue" "$decision" "actionable wake must return decision=continue"
  assert_contains "$reason" "signal: state/task1.status" "reason must include the wake line"
  assert_contains "$reason" "bin/fm-wake-drain.sh" "reason must carry the drain instruction"
  [ -e "$dir/state/arm-ran" ] || fail "a home without config/supervision-host must park on bin/fm-watch-arm.sh"
  [ ! -e "$dir/state/host-ran" ] || fail "a home without config/supervision-host ran the supervision host"
  [ ! -e "$dir/state/.turnend-blocks" ] || fail "actionable wake must reset state/.turnend-blocks"
  pass "fm-turnend-guard-agy: actionable arm close returns continue decision and resets turnend-blocks"
}

test_turnend_guard_agy_supervision_host_park() {
  local dir payload out reason
  payload='{"sessionId":"s-1","conversationId":"c-1","executionNum":1,"terminationReason":"NO_TOOL_CALL"}'
  dir=$(make_primary_dir "$TMP_ROOT/stop-host")
  : > "$dir/state/task1.meta"
  : > "$dir/config/supervision-host"
  write_arm_fixture "$dir" actionable
  write_host_fixture "$dir" handback
  out=$(run_agy_stop "$dir" "$payload")
  [ ! -e "$dir/state/arm-ran" ] || fail "an opted-in home ran the plain arm"
  [ "$(cat "$dir/state/host-ran")" = "$(printf 'agy\tpark')" ] \
    || fail "the park must run the host as 'park' with the agy primary pin: $(cat "$dir/state/host-ran")"
  reason=$(printf '%s' "$out" | jq -r '.reason // empty' 2>/dev/null)
  assert_contains "$reason" "supervision-host: the away session could not take this wake" \
    "a handed-back wake must carry the supervision-host line"
  assert_contains "$reason" "stale: fixture-win needs a look" "a handed-back wake must carry the wake line"

  dir=$(make_primary_dir "$TMP_ROOT/stop-host-down")
  : > "$dir/state/task1.meta"
  : > "$dir/config/supervision-host"
  write_host_fixture "$dir" stood-down
  out=$(run_agy_stop "$dir" "$payload")
  assert_equals "{}" "$out" "a host that stood down must end the park with {}"
  pass "fm-turnend-guard-agy: an opted-in home parks on the supervision host with the agy pin"
}

test_turnend_guard_agy_park_timeout_rearms() {
  local dir payload out decision reason
  dir=$(make_primary_dir "$TMP_ROOT/stop-timeout")
  : > "$dir/state/task1.meta"
  write_arm_fixture "$dir" slow
  payload='{"sessionId":"s-1","conversationId":"c-1","executionNum":1,"terminationReason":"NO_TOOL_CALL"}'
  out=$(FM_AGY_PARK_TIMEOUT=1 run_agy_stop "$dir" "$payload")
  decision=$(printf '%s' "$out" | jq -r '.decision // empty' 2>/dev/null)
  reason=$(printf '%s' "$out" | jq -r '.reason // empty' 2>/dev/null)
  assert_equals "continue" "$decision" "park timeout must return decision=continue"
  assert_contains "$reason" "[supervision-park]" "park timeout reason must include [supervision-park]"
  ! kill -0 "$(cat "$dir/state/arm-ran")" 2>/dev/null || fail "park timeout must stop the arm child"

  dir=$(make_primary_dir "$TMP_ROOT/stop-timeout-total")
  : > "$dir/state/task1.meta"
  write_arm_fixture "$dir" slow-failed
  out=$(FM_AGY_PARK_TIMEOUT=2 run_agy_stop "$dir" "$payload")
  [ "$(wc -l < "$dir/state/arm-ran")" -eq 1 ] \
    || fail "FM_AGY_PARK_TIMEOUT must bound the total park, not grant each arm attempt a fresh budget"
  pass "fm-turnend-guard-agy: park timeout stops the arm and returns continue with [supervision-park]"
}

test_turnend_guard_agy_fleet_empty_and_healthy_close() {
  local dir payload out status
  payload='{"sessionId":"s-1","conversationId":"c-1","executionNum":1,"terminationReason":"NO_TOOL_CALL"}'
  dir=$(make_primary_dir "$TMP_ROOT/stop-empty")
  write_arm_fixture "$dir" actionable
  out=$(run_agy_stop "$dir" "$payload")
  status=$?
  expect_code 0 "$status" "empty fleet must exit 0"
  assert_equals "{}" "$out" "empty fleet must return {}"
  [ ! -e "$dir/state/arm-ran" ] || fail "empty fleet must not park"

  dir=$(make_primary_dir "$TMP_ROOT/stop-healthy")
  : > "$dir/state/task1.meta"
  printf '2\n' > "$dir/state/.turnend-blocks"
  write_arm_fixture "$dir" attached-close
  make_healthy_watcher "$dir" "$$"
  out=$(run_agy_stop "$dir" "$payload")
  assert_equals "{}" "$out" "a non-actionable close beside a healthy watcher must return {}"
  [ ! -e "$dir/state/.turnend-blocks" ] || fail "a healthy close must reset state/.turnend-blocks"
  pass "fm-turnend-guard-agy: returns {} when the fleet is empty or a healthy watcher owns the home"
}

test_turnend_guard_agy_non_normal_termination_reasons() {
  local dir reason_code payload out status
  dir=$(make_primary_dir "$TMP_ROOT/stop-reasons")
  : > "$dir/state/task1.meta"
  write_arm_fixture "$dir" actionable
  for reason_code in USER_CANCELED MAX_INVOCATIONS MAX_FORCED_INVOCATIONS MAX_TOKEN_BUDGET_EXCEEDED TERMINAL_STEP_TYPE INJECTED_RESPONSE; do
    payload=$(printf '{"sessionId":"s-1","conversationId":"c-1","executionNum":1,"terminationReason":"%s"}' "$reason_code")
    out=$(run_agy_stop "$dir" "$payload")
    status=$?
    expect_code 0 "$status" "terminationReason=$reason_code must exit 0"
    assert_equals "{}" "$out" "terminationReason=$reason_code must return {}"
    [ ! -e "$dir/state/arm-ran" ] || fail "terminationReason=$reason_code must not park"
  done
  pass "fm-turnend-guard-agy: non-normal terminationReason values pass through with {}"
}

# The Stop payload agy 1.5.18 sent for a turn its model call ended with a
# transport error (docs/verification/agy.md "Error-ended turn").
agy_error_payload() {  # [executionNum]
  jq -cn --argjson n "${1:-0}" '{conversationId:"c-1",executionNum:$n,
    terminationReason:"ERROR",continuationActive:false,fullyIdle:true,
    error:"generating and executing: transport error (NotFound, HTTP 404): Requested entity was not found.",
    hookEventName:"Stop",modelName:"fixture-model"}'
}

test_turnend_guard_agy_error_end_keeps_supervising() {
  local dir out decision reason
  dir=$(make_primary_dir "$TMP_ROOT/stop-error")
  : > "$dir/state/task1.meta"
  write_arm_fixture "$dir" actionable
  out=$(run_agy_stop "$dir" "$(agy_error_payload)")
  decision=$(printf '%s' "$out" | jq -r '.decision // empty' 2>/dev/null)
  reason=$(printf '%s' "$out" | jq -r '.reason // empty' 2>/dev/null)
  [ -e "$dir/state/arm-ran" ] || fail "an error-ended turn with work in flight must park on the watcher cycle"
  assert_equals "continue" "$decision" "an error-ended turn with work in flight must continue on the wake"
  assert_contains "$reason" "signal: state/task1.status" "the error-end continuation must carry the wake line"
  assert_contains "$reason" "bin/fm-wake-drain.sh" "the error-end continuation must carry the drain instruction"
  assert_contains "$reason" "error" "the error-end continuation must say the previous turn ended on an error"

  dir=$(make_primary_dir "$TMP_ROOT/stop-error-empty")
  write_arm_fixture "$dir" actionable
  out=$(run_agy_stop "$dir" "$(agy_error_payload)")
  assert_equals "{}" "$out" "an error-ended turn with nothing to supervise must return {}"
  [ ! -e "$dir/state/arm-ran" ] || fail "an error-ended turn with nothing to supervise must not park"

  dir=$(make_primary_dir "$TMP_ROOT/stop-error-afk")
  : > "$dir/state/task1.meta"
  : > "$dir/state/.afk"
  write_arm_fixture "$dir" actionable
  out=$(run_agy_stop "$dir" "$(agy_error_payload)")
  assert_equals "{}" "$out" "an error-ended turn in away mode must return {}"
  [ ! -e "$dir/state/arm-ran" ] || fail "an error-ended turn in away mode must not park"

  dir=$(make_primary_dir "$TMP_ROOT/stop-error-ceiling")
  : > "$dir/state/task1.meta"
  write_arm_fixture "$dir" actionable
  out=$(FM_AGY_TURNEND_LOOP_CEILING=4 run_agy_stop "$dir" "$(agy_error_payload 5)")
  assert_equals "{}" "$out" "an error-ended turn past the loop ceiling must return {}"
  [ ! -e "$dir/state/arm-ran" ] || fail "an error-ended turn past the loop ceiling must not park"

  # agy ends a /compact turn with TERMINAL_CUSTOM_HOOK; supervision resumes.
  dir=$(make_primary_dir "$TMP_ROOT/stop-compact")
  : > "$dir/state/task1.meta"
  write_arm_fixture "$dir" actionable
  out=$(run_agy_stop "$dir" '{"conversationId":"c-1","executionNum":0,"terminationReason":"TERMINAL_CUSTOM_HOOK","lastUserInput":"/compact"}')
  assert_equals "continue" "$(printf '%s' "$out" | jq -r '.decision // empty')" "a /compact turn end with work in flight must continue on the wake"
  [ -e "$dir/state/arm-ran" ] || fail "a /compact turn end with work in flight must park"
  [ ! -e "$dir/state/.agy-error-rewake" ] || fail "a /compact turn end must not be treated as an error end"
  pass "fm-turnend-guard-agy: error-ended and /compact turns keep supervising while supervision is needed"
}

test_turnend_guard_agy_error_end_paced() {
  local dir out decision start elapsed payload
  # A second error-end continuation inside the cooldown waits out the rest.
  dir=$(make_primary_dir "$TMP_ROOT/stop-error-pace")
  : > "$dir/state/task1.meta"
  write_arm_fixture "$dir" actionable
  out=$(FM_AGY_ERROR_REWAKE_COOLDOWN=60 run_agy_stop "$dir" "$(agy_error_payload)")
  assert_equals "continue" "$(printf '%s' "$out" | jq -r '.decision // empty')" "the first error end must continue at once"
  [ -e "$dir/state/.agy-error-rewake" ] || fail "an error-end continuation must record its pacing marker"
  touch -t "$(date -r "$(( $(date +%s) - 57 ))" +%Y%m%d%H%M.%S 2>/dev/null || date -d "@$(( $(date +%s) - 57 ))" +%Y%m%d%H%M.%S)" "$dir/state/.agy-error-rewake"
  start=$(date +%s)
  out=$(FM_AGY_ERROR_REWAKE_COOLDOWN=60 run_agy_stop "$dir" "$(agy_error_payload 1)")
  elapsed=$(( $(date +%s) - start ))
  decision=$(printf '%s' "$out" | jq -r '.decision // empty' 2>/dev/null)
  assert_equals "continue" "$decision" "a paced error end must still continue, never drop the wake"
  [ "$elapsed" -ge 2 ] || fail "a second error end inside the cooldown must wait out the remainder (waited ${elapsed}s)"

  # A normal end is never paced, even right after an error-end continuation.
  : > "$dir/state/.agy-error-rewake"
  payload='{"sessionId":"s-1","conversationId":"c-1","executionNum":2,"terminationReason":"NO_TOOL_CALL"}'
  start=$(date +%s)
  out=$(FM_AGY_ERROR_REWAKE_COOLDOWN=60 run_agy_stop "$dir" "$payload")
  elapsed=$(( $(date +%s) - start ))
  assert_equals "continue" "$(printf '%s' "$out" | jq -r '.decision // empty')" "a normal end must continue on the wake"
  [ "$elapsed" -lt 10 ] || fail "a normal end must not be paced by the error cooldown (waited ${elapsed}s)"

  # The need vanishing during the wait ends it silently.
  : > "$dir/state/.agy-error-rewake"
  ( sleep 1; rm -f "$dir/state/task1.meta" ) &
  out=$(FM_AGY_ERROR_REWAKE_COOLDOWN=60 run_agy_stop "$dir" "$(agy_error_payload 3)")
  wait
  assert_equals "{}" "$out" "a paced error end whose supervision need vanished must return {}"
  pass "fm-turnend-guard-agy: repeated error-end continuations are paced by FM_AGY_ERROR_REWAKE_COOLDOWN"
}

test_turnend_guard_agy_loop_ceiling() {
  local dir payload out decision reason
  dir=$(make_primary_dir "$TMP_ROOT/stop-ceiling")
  : > "$dir/state/task1.meta"
  write_arm_fixture "$dir" actionable
  payload='{"sessionId":"s-1","conversationId":"c-1","executionNum":4,"terminationReason":"NO_TOOL_CALL"}'
  out=$(FM_AGY_TURNEND_LOOP_CEILING=4 run_agy_stop "$dir" "$payload")
  decision=$(printf '%s' "$out" | jq -r '.decision // empty' 2>/dev/null)
  reason=$(printf '%s' "$out" | jq -r '.reason // empty' 2>/dev/null)
  assert_equals "continue" "$decision" "reaching the ceiling with work in flight must notify once"
  assert_contains "$reason" "CEILING REACHED" "the ceiling notice must name the ceiling"
  [ ! -e "$dir/state/arm-ran" ] || fail "the ceiling must not park"

  payload='{"sessionId":"s-1","conversationId":"c-1","executionNum":5,"terminationReason":"NO_TOOL_CALL"}'
  out=$(FM_AGY_TURNEND_LOOP_CEILING=4 run_agy_stop "$dir" "$payload")
  assert_equals "{}" "$out" "past the ceiling must return {}"
  [ ! -e "$dir/state/arm-ran" ] || fail "past the ceiling must not park"

  rm -f "$dir/state/task1.meta"
  payload='{"sessionId":"s-1","conversationId":"c-1","executionNum":4,"terminationReason":"NO_TOOL_CALL"}'
  out=$(FM_AGY_TURNEND_LOOP_CEILING=4 run_agy_stop "$dir" "$payload")
  assert_equals "{}" "$out" "reaching the ceiling with nothing to supervise must return {}"
  pass "fm-turnend-guard-agy: the loop ceiling notifies once while supervision is needed, then passes through"
}

test_turnend_guard_agy_supersession() {
  local dir payload first_pid waited first_out
  dir=$(make_primary_dir "$TMP_ROOT/stop-supersede")
  : > "$dir/state/task1.meta"
  write_arm_fixture "$dir" slow
  payload='{"sessionId":"s-1","conversationId":"c-1","executionNum":1,"terminationReason":"NO_TOOL_CALL"}'
  ( run_agy_stop "$dir" "$payload" > "$dir/state/first-out" ) &
  first_pid=$!
  waited=0
  while [ ! -s "$dir/state/.agy-park-owner" ] || [ ! -e "$dir/state/arm-ran" ]; do
    sleep 0.05
    waited=$((waited + 1))
    [ "$waited" -lt 100 ] || fail "first park never wrote state/.agy-park-owner"
  done
  printf 'superseded-owner\n' > "$dir/state/.agy-park-owner"
  wait "$first_pid" 2>/dev/null || true
  first_out=$(cat "$dir/state/first-out" 2>/dev/null || true)
  assert_equals "{}" "$first_out" "superseded park must return {}"
  ! kill -0 "$(cat "$dir/state/arm-ran")" 2>/dev/null || fail "a superseded park must stop its arm child"
  pass "fm-turnend-guard-agy: superseded park owner returns {}"
}

# agy holds every message that arrives while a Stop hook runs until the hook
# returns, so the park must yield to owner input waiting behind it (bin/
# fm-turnend-guard-agy.sh header "Owner input yields"). The fixtures mirror
# agy 1.5.19's on-disk shapes, read from real conversations: an empty
# undelivered/<id> entry beside messages/<id>.json per held message, a
# prompt-history line per submitted prompt (the launch prompt has none), and a
# USER_EXPLICIT USER_INPUT transcript step per delivered input that wraps the
# prompt's text in a <USER_REQUEST> block.
agy_conversation_fixture() {  # <dir> -> artifact dir; "start" and "hello" delivered, "hello" at 2026-11-28T05:27:43Z
  local art="$1/brain/conv-1"
  mkdir -p "$art/.system_generated/messages/undelivered" "$art/.system_generated/logs"
  : > "$art/.system_generated/logs/transcript.jsonl"
  agy_delivered_step "$art" start 2026-11-28T05:20:00Z
  agy_delivered_step "$art" hello 2026-11-28T05:27:43Z
  printf '%s\n' \
    '{"step_index":9,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-11-28T05:27:50Z","content":"hi"}' \
    '{"step_index":10,"source":"SYSTEM","type":"SYSTEM_MESSAGE","status":"DONE","created_at":"2026-11-28T05:40:00Z","content":"wake"}' \
    >> "$art/.system_generated/logs/transcript.jsonl"
  printf '%s\n' "$art"
}

agy_delivered_step() {  # <artifact-dir> <text> <created_at>
  jq -cn --arg t "$2" --arg at "$3" \
    '{source:"USER_EXPLICIT",type:"USER_INPUT",status:"DONE",created_at:$at,content:("<USER_REQUEST>\n" + $t + "\n</USER_REQUEST>\n<ADDITIONAL_METADATA>\nThe current local time is: " + $at + ".\n</ADDITIONAL_METADATA>")}' \
    >> "$1/.system_generated/logs/transcript.jsonl"
}

agy_history_line() {  # <conversationId> <epoch-ms> <display> [type]
  if [ -n "${4:-}" ]; then
    jq -cn --arg c "$1" --argjson t "$2" --arg d "$3" --arg y "$4" '{display:$d,timestamp:$t,workspace:"/w",conversationId:$c,type:$y}'
  else
    jq -cn --arg c "$1" --argjson t "$2" --arg d "$3" '{display:$d,timestamp:$t,workspace:"/w",conversationId:$c}'
  fi
}

agy_held_message() {  # <artifact-dir> <id> <sender>
  jq -cn --arg s "$3" '{sender:$s,content:"held"}' > "$1/.system_generated/messages/$2.json"
  : > "$1/.system_generated/messages/undelivered/$2"
}

wait_for_arm() {  # <dir>
  local waited=0
  while [ ! -e "$1/state/arm-ran" ]; do
    sleep 0.05
    waited=$((waited + 1))
    [ "$waited" -lt 200 ] || fail "the park never started its arm child"
  done
}

agy_stop_payload() {  # <artifact-dir>
  jq -cn --arg a "$1" '{conversationId:"c-1",artifactDirectoryPath:$a,executionNum:1,terminationReason:"NO_TOOL_CALL"}'
}

# A history-only signal may be a withdrawn prompt, so it ends the park with a
# brief [owner-input] continue that carries no watcher wake, never with {}.
assert_owner_input_continue() {  # <hook-output> <message>
  assert_equals "continue" "$(printf '%s' "$1" | jq -r '.decision // empty' 2>/dev/null)" "$2"
  assert_contains "$(printf '%s' "$1" | jq -r '.reason // empty')" "[owner-input]" "$2"
  case "$(printf '%s' "$1" | jq -r '.reason // empty')" in
    *signal:*) fail "$2: the owner-input continue must not carry a watcher wake" ;;
  esac
}

assert_wake_continue() {  # <hook-output> <message>
  assert_equals "continue" "$(printf '%s' "$1" | jq -r '.decision // empty' 2>/dev/null)" "$2"
  assert_contains "$(printf '%s' "$1" | jq -r '.reason // empty')" "signal: state/task1.status" "$2"
}

test_turnend_guard_agy_yields_to_waiting_owner_input() {
  local dir art hist payload out park_pid delivered_ms
  # 2026-11-28T05:27:43Z, when the fixture's "hello" was delivered.
  delivered_ms=1795843663000

  # Send Immediately: an owner message lands in undelivered/ while the park waits.
  dir=$(make_primary_dir "$TMP_ROOT/stop-input-undelivered")
  : > "$dir/state/task1.meta"
  write_arm_fixture "$dir" slow
  art=$(agy_conversation_fixture "$dir")
  hist="$dir/history.jsonl"
  agy_history_line c-1 "$((delivered_ms - 500))" hello > "$hist"
  payload=$(agy_stop_payload "$art")
  ( FM_AGY_HISTORY_FILE=$hist run_agy_stop "$dir" "$payload" > "$dir/state/park-out" ) &
  park_pid=$!
  wait_for_arm "$dir"
  agy_held_message "$art" msg-1 user
  wait "$park_pid" 2>/dev/null || true
  out=$(cat "$dir/state/park-out")
  assert_equals "{}" "$out" "a Send Immediately message waiting behind the park must end it with {}"
  [ ! -e "$dir/state/arm-release" ] || fail "the fixture arm was released, so the park did not yield on its own"
  ! kill -0 "$(cat "$dir/state/arm-ran")" 2>/dev/null || fail "a park that yields to owner input must stop its arm child"

  # Queue: only the prompt history records the message, written mid-park.
  dir=$(make_primary_dir "$TMP_ROOT/stop-input-history")
  : > "$dir/state/task1.meta"
  write_arm_fixture "$dir" slow
  art=$(agy_conversation_fixture "$dir")
  hist="$dir/history.jsonl"
  {
    agy_history_line c-1 "$((delivered_ms - 500))" " hello "
    agy_history_line c-1 "$((delivered_ms + 60000))" /settings slash_command
    agy_history_line c-2 "$((delivered_ms + 60000))" "other words"
  } > "$hist"
  payload=$(agy_stop_payload "$art")
  ( FM_AGY_HISTORY_FILE=$hist run_agy_stop "$dir" "$payload" > "$dir/state/park-out" ) &
  park_pid=$!
  wait_for_arm "$dir"
  sleep 1.2
  kill -0 "$park_pid" 2>/dev/null \
    || fail "a delivered prompt, a slash command, and another conversation must not end the park: $(cat "$dir/state/park-out")"
  agy_history_line c-1 "$(( $(date +%s) * 1000 ))" "owner words" >> "$hist"
  wait "$park_pid" 2>/dev/null || true
  out=$(cat "$dir/state/park-out")
  assert_owner_input_continue "$out" "a Queue-mode prompt submitted during the park must end it"
  ! kill -0 "$(cat "$dir/state/arm-ran")" 2>/dev/null || fail "a park that yields to owner input must stop its arm child"

  # Queue: a prompt submitted during the turn, after the last delivered input,
  # is already waiting when the turn ends, so the park never starts.
  dir=$(make_primary_dir "$TMP_ROOT/stop-input-before")
  : > "$dir/state/task1.meta"
  write_arm_fixture "$dir" slow
  art=$(agy_conversation_fixture "$dir")
  hist="$dir/history.jsonl"
  {
    agy_history_line c-1 "$((delivered_ms - 500))" hello
    agy_history_line c-1 "$((delivered_ms + 840000))" "owner words"
  } > "$hist"
  out=$(FM_AGY_HISTORY_FILE=$hist run_agy_stop "$dir" "$(agy_stop_payload "$art")")
  assert_owner_input_continue "$out" "a prompt queued before the turn ended must keep the park from starting"
  [ ! -e "$dir/state/arm-ran" ] || fail "the park started although owner input was already waiting"

  # Nothing waiting: the park still delivers the watcher's wake.
  dir=$(make_primary_dir "$TMP_ROOT/stop-input-none")
  : > "$dir/state/task1.meta"
  write_arm_fixture "$dir" slow
  art=$(agy_conversation_fixture "$dir")
  hist="$dir/history.jsonl"
  agy_history_line c-1 "$((delivered_ms - 500))" hello > "$hist"
  : > "$dir/state/arm-release"
  out=$(FM_AGY_HISTORY_FILE=$hist run_agy_stop "$dir" "$(agy_stop_payload "$art")")
  assert_wake_continue "$out" "with no owner input waiting the park must still deliver the wake"
  pass "fm-turnend-guard-agy: the park yields to owner input waiting behind it, under either Queued Messages setting"
}

# agy delivers queued prompts one turn at a time, so the first one's step is
# stamped after the second was submitted. The second must still end the next
# park instead of waiting behind it.
test_turnend_guard_agy_yields_to_each_queued_prompt() {
  local dir art hist out delivered_ms
  delivered_ms=1795843663000
  dir=$(make_primary_dir "$TMP_ROOT/stop-input-two-queued")
  : > "$dir/state/task1.meta"
  write_arm_fixture "$dir" slow
  art=$(agy_conversation_fixture "$dir")
  hist="$dir/history.jsonl"
  {
    agy_history_line c-1 "$((delivered_ms - 500))" hello
    agy_history_line c-1 "$((delivered_ms + 60000))" "first queued"
    agy_history_line c-1 "$((delivered_ms + 70000))" "second queued"
  } > "$hist"
  out=$(FM_AGY_HISTORY_FILE=$hist run_agy_stop "$dir" "$(agy_stop_payload "$art")")
  assert_owner_input_continue "$out" "two queued prompts must end the park"
  agy_delivered_step "$art" "first queued" 2026-11-28T05:30:00Z
  out=$(FM_AGY_HISTORY_FILE=$hist run_agy_stop "$dir" "$(agy_stop_payload "$art")")
  assert_owner_input_continue "$out" "the second queued prompt must still end the park after the first is delivered"
  [ ! -e "$dir/state/arm-ran" ] || fail "the park started although the second queued prompt was still waiting"
  agy_delivered_step "$art" "second queued" 2026-11-28T05:31:00Z
  : > "$dir/state/arm-release"
  out=$(FM_AGY_HISTORY_FILE=$hist run_agy_stop "$dir" "$(agy_stop_payload "$art")")
  assert_wake_continue "$out" "once every queued prompt is delivered the park must deliver the wake"
  pass "fm-turnend-guard-agy: the park yields until every queued prompt is delivered"
}

# A queued prompt pulled back out of the queue unsent is never delivered, and
# an idle first mate gets no later Stop call of its own. So the hook answers it
# with a short continue turn rather than {}, and that turn's own Stop parks and
# delivers the wake; so does a turn end after the owner's next message.
test_turnend_guard_agy_withdrawn_prompt_keeps_supervising() {
  local dir art hist out delivered_ms
  delivered_ms=1795843663000
  dir=$(make_primary_dir "$TMP_ROOT/stop-input-withdrawn")
  : > "$dir/state/task1.meta"
  write_arm_fixture "$dir" slow
  art=$(agy_conversation_fixture "$dir")
  hist="$dir/history.jsonl"
  {
    agy_history_line c-1 "$((delivered_ms - 500))" hello
    agy_history_line c-1 "$((delivered_ms + 60000))" "withdrawn words"
  } > "$hist"
  out=$(FM_AGY_HISTORY_FILE=$hist run_agy_stop "$dir" "$(agy_stop_payload "$art")")
  assert_owner_input_continue "$out" "a prompt that may be withdrawn must not end the turn with {}"
  [ ! -e "$dir/state/arm-ran" ] || fail "the park started although a queued prompt looked to be waiting"
  : > "$dir/state/arm-release"
  out=$(FM_AGY_HISTORY_FILE=$hist run_agy_stop "$dir" "$(agy_stop_payload "$art")")
  assert_wake_continue "$out" "the short turn's Stop must park and deliver the wake when the prompt was not delivered"
  out=$(FM_AGY_HISTORY_FILE=$hist run_agy_stop "$dir" "$(agy_stop_payload "$art")")
  assert_wake_continue "$out" "every later turn end must park despite the withdrawn prompt"
  agy_history_line c-1 "$((delivered_ms + 900000))" "next words" >> "$hist"
  agy_delivered_step "$art" "next words" 2026-11-28T05:42:43Z
  out=$(FM_AGY_HISTORY_FILE=$hist run_agy_stop "$dir" "$(agy_stop_payload "$art")")
  assert_wake_continue "$out" "after the owner's next delivered message the withdrawn prompt must still not end the park"
  pass "fm-turnend-guard-agy: a withdrawn queued prompt never leaves an idle first mate unsupervised"
}

# agy can rewrite a prompt's text on delivery (an @file mention, pasted text),
# so a delivered step whose text differs from its history line still settles
# it by time: the park must hold for its wake.
test_turnend_guard_agy_rewritten_prompt_counts_as_delivered() {
  local dir art hist out
  dir=$(make_primary_dir "$TMP_ROOT/stop-input-rewritten")
  : > "$dir/state/task1.meta"
  write_arm_fixture "$dir" slow
  art=$(agy_conversation_fixture "$dir")
  hist="$dir/history.jsonl"
  {
    agy_history_line c-1 1795843662500 hello
    agy_history_line c-1 1795843799400 "look at @notes.md"
  } > "$hist"
  agy_delivered_step "$art" "look at /w/notes.md" 2026-11-28T05:29:59Z
  : > "$dir/state/arm-release"
  out=$(FM_AGY_HISTORY_FILE=$hist run_agy_stop "$dir" "$(agy_stop_payload "$art")")
  assert_wake_continue "$out" "a delivered prompt agy rewrote must not end the park"
  pass "fm-turnend-guard-agy: a prompt agy rewrote on delivery still counts as delivered"
}

# agy's own background-task and timer notices land in undelivered/ too, under
# a "<conversationId>/task-<n>" sender. They are not the owner's message, so
# the park must keep waiting for its wake.
test_turnend_guard_agy_ignores_background_notice() {
  local dir art hist payload out park_pid
  dir=$(make_primary_dir "$TMP_ROOT/stop-input-background")
  : > "$dir/state/task1.meta"
  write_arm_fixture "$dir" slow
  art=$(agy_conversation_fixture "$dir")
  hist="$dir/history.jsonl"
  agy_history_line c-1 1795843662500 hello > "$hist"
  payload=$(agy_stop_payload "$art")
  ( FM_AGY_HISTORY_FILE=$hist run_agy_stop "$dir" "$payload" > "$dir/state/park-out" ) &
  park_pid=$!
  wait_for_arm "$dir"
  agy_held_message "$art" notice-1 c-1/task-3
  sleep 2.5
  kill -0 "$park_pid" 2>/dev/null \
    || fail "a background notice alone must not end the park: $(cat "$dir/state/park-out")"
  : > "$dir/state/arm-release"
  wait "$park_pid" 2>/dev/null || true
  out=$(cat "$dir/state/park-out")
  assert_wake_continue "$out" "the park must deliver its wake beside a background notice"
  pass "fm-turnend-guard-agy: agy's own background notice does not end the park"
}

test_turnend_guard_agy_bounded_repair_nag() {
  local dir payload out decision i
  dir=$(make_primary_dir "$TMP_ROOT/stop-nag")
  : > "$dir/state/task1.meta"
  payload='{"sessionId":"s-1","conversationId":"c-1","executionNum":1,"terminationReason":"NO_TOOL_CALL"}'
  for i in 1 2 3; do
    out=$(printf '%s' "$payload" | FM_HOME="$dir" FM_TURNEND_MAX_BLOCKS=3 bash "$dir/bin/fm-turnend-guard.sh" --agy 2>/dev/null)
    decision=$(printf '%s' "$out" | jq -r '.decision // empty' 2>/dev/null)
    assert_equals "continue" "$decision" "repair nag $i from fm-turnend-guard.sh --agy must return decision=continue"
  done
  out=$(printf '%s' "$payload" | FM_HOME="$dir" FM_TURNEND_MAX_BLOCKS=3 bash "$dir/bin/fm-turnend-guard.sh" --agy 2>/dev/null)
  assert_equals "{}" "$out" "4th block from fm-turnend-guard.sh --agy must fail open with {}"

  dir=$(make_primary_dir "$TMP_ROOT/stop-park-nag")
  : > "$dir/state/task1.meta"
  write_arm_fixture "$dir" failed
  for i in 1 2 3; do
    out=$(run_agy_stop "$dir" "$payload")
    decision=$(printf '%s' "$out" | jq -r '.decision // empty' 2>/dev/null)
    assert_equals "continue" "$decision" "repair nag $i from fm-turnend-guard-agy.sh must return decision=continue"
  done
  [ "$(wc -l < "$dir/state/arm-ran")" -eq 6 ] || fail "each failed park must make two bounded arm attempts"
  out=$(run_agy_stop "$dir" "$payload")
  assert_equals "{}" "$out" "4th block from fm-turnend-guard-agy.sh must fail open with {}"
  pass "fm-turnend-guard --agy & fm-turnend-guard-agy: bounded repair nag blocks 3 times then fails open with {}"
}

# --- 4. PreToolUse seatbelts (--agy mode) ------------------------------------

test_arm_pretool_check_agy() {
  local dir payload out status decision reason cmd
  dir=$(make_primary_dir "$TMP_ROOT/pretool-arm")

  payload='{"toolCall":{"name":"run_command","args":{"CommandLine":"bin/fm-watch.sh"}}}'
  out=$(printf '%s' "$payload" | FM_HOME="$dir" bash "$dir/bin/fm-arm-pretool-check.sh" --agy 2>/dev/null)
  status=$?
  expect_code 0 "$status" "fm-arm-pretool-check.sh --agy deny must exit 0"
  decision=$(printf '%s' "$out" | jq -r '.decision // empty' 2>/dev/null)
  reason=$(printf '%s' "$out" | jq -r '.reason // empty' 2>/dev/null)
  assert_equals "deny" "$decision" "fm-arm-pretool-check.sh --agy must deny a direct foreground watcher"
  assert_contains "$reason" "[watcher-direct]" "direct watcher deny must carry the shared policy code"

  make_healthy_watcher "$dir" "$$"
  for cmd in "git status" "bin/fm-watch-arm.sh --stop" "cat bin/fm-watch-arm.sh"; do
    payload=$(jq -cn --arg c "$cmd" '{toolCall:{name:"run_command",args:{CommandLine:$c}}}')
    out=$(printf '%s' "$payload" | FM_HOME="$dir" bash "$dir/bin/fm-arm-pretool-check.sh" --agy 2>/dev/null)
    status=$?
    expect_code 0 "$status" "fm-arm-pretool-check.sh --agy allow must exit 0 for: $cmd"
    [ -z "$out" ] || fail "fm-arm-pretool-check.sh --agy must allow '$cmd', got: $out"
  done
  pass "fm-arm-pretool-check --agy: denies through the shared policy and allows ordinary commands"
}

test_cd_pretool_check_agy() {
  local dir wt payload out status decision reason
  dir=$(make_primary_dir "$TMP_ROOT/pretool-cd")

  payload='{"toolCall":{"name":"run_command","args":{"CommandLine":"cd projects/demo"}}}'
  out=$(printf '%s' "$payload" | FM_HOME="$dir" bash "$dir/bin/fm-cd-pretool-check.sh" --agy 2>/dev/null)
  status=$?
  expect_code 0 "$status" "fm-cd-pretool-check.sh --agy deny must exit 0"
  decision=$(printf '%s' "$out" | jq -r '.decision // empty' 2>/dev/null)
  reason=$(printf '%s' "$out" | jq -r '.reason // empty' 2>/dev/null)
  assert_equals "deny" "$decision" "fm-cd-pretool-check.sh --agy must deny bare cd in primary checkout"
  assert_contains "$reason" "[persistent-cd]" "cd deny reason must contain [persistent-cd]"

  payload='{"toolCall":{"name":"run_command","args":{"CommandLine":"(cd projects/demo && pwd)"}}}'
  out=$(printf '%s' "$payload" | FM_HOME="$dir" bash "$dir/bin/fm-cd-pretool-check.sh" --agy 2>/dev/null)
  status=$?
  expect_code 0 "$status" "subshell cd must exit 0"
  [ -z "$out" ] || fail "subshell cd must produce empty stdout, got: $out"

  wt="$TMP_ROOT/pretool-cd-wt"
  fm_git_worktree "$dir" "$wt" fm/agy-cd-wt
  mkdir -p "$wt/state"
  : > "$wt/AGENTS.md"
  install_scripts "$wt"
  payload='{"toolCall":{"name":"run_command","args":{"CommandLine":"cd projects/demo"}}}'
  out=$(printf '%s' "$payload" | FM_HOME="$wt" FM_ROOT_OVERRIDE="$wt" bash "$wt/bin/fm-cd-pretool-check.sh" --agy 2>/dev/null)
  status=$?
  expect_code 0 "$status" "linked crewmate worktree cd check must exit 0"
  [ -z "$out" ] || fail "linked crewmate worktree cd check must be inert, got: $out"
  pass "fm-cd-pretool-check --agy: denies persistent cd in primary, allows subshell cd, inert in worktree"
}

test_subagent_pretool_check_agy() {
  local dir wt payload out status decision reason tool_name
  dir=$(make_primary_dir "$TMP_ROOT/pretool-subagent")

  payload='{"toolCall":{"name":"invoke_subagent","args":{"TypeName":"research"}}}'
  out=$(printf '%s' "$payload" | FM_HOME="$dir" bash "$dir/bin/fm-subagent-pretool-check.sh" --agy 2>/dev/null)
  status=$?
  expect_code 0 "$status" "fm-subagent-pretool-check.sh --agy deny must exit 0"
  decision=$(printf '%s' "$out" | jq -r '.decision // empty' 2>/dev/null)
  reason=$(printf '%s' "$out" | jq -r '.reason // empty' 2>/dev/null)
  assert_equals "deny" "$decision" "fm-subagent-pretool-check.sh --agy must deny invoke_subagent in primary checkout"
  assert_contains "$reason" "[subagent-dispatch]" "subagent deny reason must contain [subagent-dispatch]"

  for tool_name in manage_subagents manage_task; do
    payload=$(printf '{"toolCall":{"name":"%s","args":{"Action":"list"}}}' "$tool_name")
    out=$(printf '%s' "$payload" | FM_HOME="$dir" bash "$dir/bin/fm-subagent-pretool-check.sh" --agy 2>/dev/null)
    status=$?
    expect_code 0 "$status" "$tool_name must exit 0"
    [ -z "$out" ] || fail "$tool_name must be allowed as observe-only, got: $out"
  done

  wt="$TMP_ROOT/pretool-subagent-wt"
  fm_git_worktree "$dir" "$wt" fm/agy-subagent-wt
  mkdir -p "$wt/state"
  : > "$wt/AGENTS.md"
  install_scripts "$wt"
  payload='{"toolCall":{"name":"invoke_subagent","args":{"TypeName":"research"}}}'
  out=$(printf '%s' "$payload" | FM_HOME="$wt" FM_ROOT_OVERRIDE="$wt" bash "$wt/bin/fm-subagent-pretool-check.sh" --agy 2>/dev/null)
  status=$?
  expect_code 0 "$status" "linked crewmate worktree subagent check must exit 0"
  [ -z "$out" ] || fail "linked crewmate worktree subagent check must be inert, got: $out"
  pass "fm-subagent-pretool-check --agy: denies invoke_subagent, allows observe-only tools, inert in worktree"
}

# --- 5. Session lock agy ancestry & Supervision model ------------------------

test_session_lock_agy_ancestry_and_supervision_model() {
  local dir out model block repair
  dir=$(make_primary_dir "$TMP_ROOT/lock-ancestry")

  AGY_CHILD_CMD='
    . "$FM_HOME/bin/fm-session-lock-lib.sh"
    anc=$(fm_harness_ancestry_pid) || exit 11
    [ "$anc" = "$PPID" ] || exit 12
    fm_harness_pid_alive "$anc" || exit 13
    printf "%s\n" "$anc" > "$FM_HOME/state/.lock"
    fm_session_lock_owned_by_self "$FM_HOME/state" || exit 14
    printf "owned:%s\n" "$anc"
  '
  out=$(run_under_agy FM_HOME="$dir" 2>/dev/null)
  assert_contains "$out" "owned:" "session-lock-lib must resolve agy ancestry, liveness, and ownership"

  AGY_CHILD_CMD='
    . "$FM_HOME/bin/fm-wake-lib.sh"
    fm_supervision_model
  '
  model=$(run_under_agy FM_HOME="$dir" 2>/dev/null)
  assert_equals "autoarm" "$model" "fm_supervision_model must return autoarm when fm-harness.sh detects agy"

  block=$("$ROOT/bin/fm-supervision-instructions.sh" --harness agy 2>/dev/null || true)
  assert_contains "$block" "SUPERVISION OPERATING INSTRUCTIONS - primary harness: agy" \
    "fm-supervision-instructions.sh --harness agy must emit the agy header"
  assert_contains "$block" "Mode: Antigravity Stop-hook-owned supervision." \
    "fm-supervision-instructions.sh --harness agy must emit the Antigravity mode line"
  assert_contains "$block" "bin/fm-turnend-guard-agy.sh" \
    "fm-supervision-instructions.sh --harness agy must reference bin/fm-turnend-guard-agy.sh"

  repair=$("$ROOT/bin/fm-supervision-instructions.sh" --harness agy --repair-line 2>/dev/null || true)
  assert_contains "$repair" "Stop-hook park" \
    "fm-supervision-instructions.sh --harness agy --repair-line must mention Stop-hook park"

  pass "session-lock & supervision model: agy ancestry, autoarm model, and supervision instructions verified"
}

fm_test_run \
  test_agents_hooks_json_registration_and_cwd_contract \
  test_sessionstart_agy_primary_secondmate_and_worktree_scope \
  test_turnend_guard_agy_actionable_wake_followup \
  test_turnend_guard_agy_supervision_host_park \
  test_turnend_guard_agy_park_timeout_rearms \
  test_turnend_guard_agy_fleet_empty_and_healthy_close \
  test_turnend_guard_agy_non_normal_termination_reasons \
  test_turnend_guard_agy_error_end_keeps_supervising \
  test_turnend_guard_agy_error_end_paced \
  test_turnend_guard_agy_loop_ceiling \
  test_turnend_guard_agy_supersession \
  test_turnend_guard_agy_yields_to_waiting_owner_input \
  test_turnend_guard_agy_yields_to_each_queued_prompt \
  test_turnend_guard_agy_withdrawn_prompt_keeps_supervising \
  test_turnend_guard_agy_rewritten_prompt_counts_as_delivered \
  test_turnend_guard_agy_ignores_background_notice \
  test_turnend_guard_agy_bounded_repair_nag \
  test_arm_pretool_check_agy \
  test_cd_pretool_check_agy \
  test_subagent_pretool_check_agy \
  test_session_lock_agy_ancestry_and_supervision_model
