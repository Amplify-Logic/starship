#!/usr/bin/env bash
# Antigravity (agy) Stop hook for primary supervision (.agents/hooks.json).
#
# Antigravity evaluates project-local .agents/hooks.json (Stop event) at the
# end of every agent turn and awaits the hook synchronously. By default this
# hook parks the turn boundary on a tracked child, modeled on
# bin/fm-turnend-guard-cursor.sh. When a home opts in with config/agy-async
# (see docs/configuration.md), the hook hands the cycle to bin/fm-agy-rewake.sh
# and ends the turn with {}, requesting channel registration once via a bounded
# [supervision-register] follow-up when needed, and falling back to the
# synchronous park if async supervision cannot start. The synchronous park
# tracks a child:
#   - bin/fm-watch-arm.sh, or bin/fm-supervision-host.sh park when the home
#     runs the supervision host (fm_supervision_host_enabled ... agy).
#   - The child is polled every FM_AGY_PARK_POLL seconds (default 2) and the
#     park waits on it under the 28800s hooks.json timeout, so an idle cycle
#     spends no model turn. Only when FM_AGY_PARK_TIMEOUT is set to a positive
#     number of seconds, and that total wait across every attempt passes with
#     the child still running, is the child stopped and
#     {"decision":"continue","reason":"[supervision-park] ..."} returned so the
#     next turn boundary parks again.
#   - An actionable close (a signal:/stale:/check:/heartbeat line, or a
#     supervision-host: line in host mode) resets state/.turnend-blocks and
#     returns {"decision":"continue","reason":"<wake>"} on stdout.
#   - A non-actionable close beside a verified healthy watcher, or a host that
#     stood down, ends the turn with {}.
#   - When the park cannot establish supervision after bounded attempts, the
#     shared bin/fm-turnend-guard.sh --agy owns the bounded repair nag.
#
# Shared turn-end guards:
#   - Stand down in crewmate/scout linked worktrees (fm_primary_scope_matches).
#   - Park on a normal end (terminationReason NO_TOOL_CALL, or absent), on the
#     end of a /compact turn (TERMINAL_CUSTOM_HOOK; firstmate registers no
#     model-call hook that could end a turn this way),
#     and on an error end (ERROR: agy's model call failed, for example a provider
#     HTTP 404 or a transport failure; the payload's "error" field holds the
#     message). Pass every other terminationReason through with {} without
#     parking, including USER_CANCELED (the person stopped the turn) and the
#     MAX_* limits. An Esc interrupt runs no Stop hook at all, so supervision
#     stays down after one until the next turn end.
#   - Error-end pacing: when the provider is still failing, every continuation
#     after an error end can end on another error at once, so the
#     continuations an error end delivers are paced to one per
#     FM_AGY_ERROR_REWAKE_COOLDOWN seconds (default 300), recorded by
#     state/.agy-error-rewake. One inside the window waits out the remainder
#     and is then delivered, never dropped; it ends with {} instead when the
#     park is superseded, the lock moves, away mode starts, or supervision is
#     no longer needed meanwhile. A normal end is never paced.
#   - Verify session-lock ownership via bin/fm-session-lock-lib.sh so a
#     read-only or foreign session never steals supervision.
#   - At executionNum == the loop ceiling (default 180, overridable via
#     FM_AGY_TURNEND_LOOP_CEILING) with supervision still needed, return one
#     loud ceiling notice; past the ceiling, pass through with {}.
#   - Record a unique claim in state/.agy-park-owner before parking and yield
#     cleanly with {} if a newer Stop hook superseded this park while waiting.
#   - Owner input yields: agy holds every message that arrives while a Stop
#     hook runs until the hook returns, under either Queued Messages setting
#     (Queue or Send Immediately), so the park stands down as soon as one is
#     waiting, agy then delivers it, and the next turn end parks again. Two
#     independent signals each carry that verdict:
#       - An entry in the conversation's <artifactDirectoryPath>/
#         .system_generated/messages/undelivered/ directory whose
#         messages/<id>.json has "sender":"user" (a Send Immediately message)
#         ends the park with {}. agy's own background-task and timer notices
#         land there too, under another sender, and never end the park.
#       - An owner prompt in agy's prompt history (FM_AGY_HISTORY_FILE,
#         default ~/.gemini/antigravity-cli/history.jsonl) for this
#         conversationId that is still waiting (a Queue-mode message, which
#         reaches nothing else on disk). Slash commands are not prompts. Each
#         prompt pairs with a delivered owner input, a USER_EXPLICIT
#         USER_INPUT step in .system_generated/logs/transcript.jsonl: first by
#         its text against the step's <USER_REQUEST> block, then, for a text
#         agy rewrote, with a leftover step stamped at or after it (the step's
#         created_at has whole seconds, so through the end of its second). So
#         several queued prompts keep the park yielding until every one is
#         delivered. agy delivers in order, so a prompt older than a delivered
#         one is settled too (it was withdrawn, or agy merged it into a later
#         one). When the transcript cannot be read, only prompts newer than
#         this hook count.
#     A history prompt may also have been pulled back out of the queue unsent,
#     and then {} would leave an idle first mate with no turn and no park. So
#     a history-only signal ends the park with a brief
#     {"decision":"continue","reason":"[owner-input] ..."} instead: agy can
#     deliver a queued prompt into that turn, and after a withdrawn one the
#     short turn ends and its own Stop parks. The continue is bounded:
#     state/.agy-history-yield records the prompts it yielded to and the
#     delivered-input count at that moment, and while no new owner input has
#     been delivered since, those prompts no longer end a park.
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"
STATE="${FM_STATE_OVERRIDE:-$FM_HOME/state}"
CONFIG="${FM_CONFIG_OVERRIDE:-$FM_HOME/config}"
GRACE=${FM_GUARD_GRACE:-300}
WATCH="$SCRIPT_DIR/fm-watch.sh"
ARM_ATTEMPTS=2

POLL=${FM_AGY_PARK_POLL:-2}
PARK_TIMEOUT=${FM_AGY_PARK_TIMEOUT:-0}
LOOP_CEILING=${FM_AGY_TURNEND_LOOP_CEILING:-180}
ERROR_REWAKE_COOLDOWN=${FM_AGY_ERROR_REWAKE_COOLDOWN:-300}
case "$POLL" in ''|*[!0-9]*|0) POLL=2 ;; esac
case "$PARK_TIMEOUT" in ''|*[!0-9]*) PARK_TIMEOUT=0 ;; esac
case "$LOOP_CEILING" in ''|*[!0-9]*|0) LOOP_CEILING=180 ;; esac
case "$ERROR_REWAKE_COOLDOWN" in ''|*[!0-9]*) ERROR_REWAKE_COOLDOWN=300 ;; esac
ERROR_REWAKE_COOLDOWN=$((10#$ERROR_REWAKE_COOLDOWN))

allow_stop() {
  printf '{}\n'
  exit 0
}

continue_turn() {  # <reason>
  jq -cn --arg r "$1" '{decision:"continue",reason:$r}'
  exit 0
}

# shellcheck source=bin/fm-primary-scope-lib.sh
. "$SCRIPT_DIR/fm-primary-scope-lib.sh"
# shellcheck source=bin/fm-supervision-lib.sh
. "$SCRIPT_DIR/fm-supervision-lib.sh"
# shellcheck source=bin/fm-wake-lib.sh
. "$SCRIPT_DIR/fm-wake-lib.sh"
# shellcheck source=bin/fm-session-lock-lib.sh
. "$SCRIPT_DIR/fm-session-lock-lib.sh"
# shellcheck source=bin/fm-supervision-engine-lib.sh
. "$SCRIPT_DIR/fm-supervision-engine-lib.sh"

PAYLOAD=$(cat 2>/dev/null || true)
[ -n "$PAYLOAD" ] || allow_stop
command -v jq >/dev/null 2>&1 || allow_stop

fm_primary_scope_matches "$FM_ROOT" "$STATE" || allow_stop

TERM_REASON=$(printf '%s' "$PAYLOAD" | jq -r '.terminationReason // empty' 2>/dev/null || true)
ERROR_END=0
case "$TERM_REASON" in
  ''|NO_TOOL_CALL|TERMINAL_CUSTOM_HOOK) ;;
  ERROR) ERROR_END=1 ;;
  *) allow_stop ;;
esac
ERROR_REWAKE_MARKER="$STATE/.agy-error-rewake"
ERROR_NOTE="The previous turn ended on a model or transport error, not by choice; supervision continues.
"
PARK_OWNER=

# Before a continuation that follows an error end, wait out what remains of
# the previous error-end continuation's cooldown, then record this one (header
# "Error-end pacing"). A normal end returns at once.
error_end_pace() {
  local m remaining
  [ "$ERROR_END" -eq 1 ] || return 0
  m=$(fm_sup_stat_mtime "$ERROR_REWAKE_MARKER" 2>/dev/null || true)
  if [ -n "$m" ]; then
    remaining=$(( m + ERROR_REWAKE_COOLDOWN - $(date +%s) ))
    while [ "$remaining" -gt 0 ]; do
      if [ -n "$PARK_OWNER" ] && ! park_still_ours; then allow_stop; fi
      [ -z "$PARK_OWNER" ] || agy_yield_to_input
      fm_session_lock_owned_by_self "$STATE" || allow_stop
      [ -e "$STATE/.afk" ] && allow_stop
      fm_supervision_needed "$STATE" "$GRACE" || allow_stop
      sleep "$POLL"
      remaining=$(( m + ERROR_REWAKE_COOLDOWN - $(date +%s) ))
    done
  fi
  mkdir -p "$STATE" 2>/dev/null || true
  : > "$ERROR_REWAKE_MARKER" 2>/dev/null || true
}

EXEC_NUM=$(printf '%s' "$PAYLOAD" | jq -r 'if (.executionNum | type) == "number" then (.executionNum | floor | tostring) else "" end' 2>/dev/null || true)

if ! fm_session_lock_owned_by_self "$STATE"; then
  LOCK_PID=$(cat "$STATE/.lock" 2>/dev/null || true)
  fm_session_pid_valid "$LOCK_PID" || allow_stop
  fm_harness_pid_alive "$LOCK_PID" && allow_stop
  "$SCRIPT_DIR/fm-lock.sh" >/dev/null 2>&1 || allow_stop
  fm_session_lock_owned_by_self "$STATE" || allow_stop
fi

# Away mode owns the watcher and its own triage; never park and never wake.
[ -e "$STATE/.afk" ] && allow_stop

# The ceiling bounds hook-driven turns. Reaching it while supervision is still
# needed is told once, loudly, instead of supervision going quiet unannounced.
if [ -n "$EXEC_NUM" ] && [ "$EXEC_NUM" -ge "$LOOP_CEILING" ]; then
  [ "$EXEC_NUM" -eq "$LOOP_CEILING" ] || allow_stop
  fm_supervision_needed "$STATE" "$GRACE" || allow_stop
  error_end_pace
  continue_turn "FIRSTMATE SUPERVISION FOLLOW-UP CEILING REACHED - this session has taken $EXEC_NUM consecutive hook-driven turns, so automatic wake delivery stops here to bound the loop. Queued wakes stay durable: run bin/fm-wake-drain.sh, handle them, and run its exact WAKE_ACK_REQUIRED command. Supervision resumes automatically at the next turn end after the captain's next message."
fi

if ! fm_supervision_needed "$STATE" "$GRACE"; then
  rm -f "$STATE/.turnend-blocks" 2>/dev/null || true
  allow_stop
fi

mkdir -p "$STATE" 2>/dev/null || true

# Opt-in asynchronous supervision (config/agy-async -> bin/fm-agy-rewake.sh):
# end the turn now and let a detached rewaker own the watcher cycle, delivering
# an actionable close back into this conversation so the CLI stays idle and
# captain messages are never queued behind a park. Antigravity hands the send
# channel only to tool commands, so a missing or stale channel costs one short
# registration turn. Without config/agy-async, or when registration or rewaker
# startup fails, execution falls through to the default synchronous park.
if [ -e "$CONFIG/agy-async" ]; then
  CONV_ID=$(printf '%s' "$PAYLOAD" | jq -r '.conversationId // empty' 2>/dev/null || true)
  if [ -n "$CONV_ID" ]; then
    # Supersede any older synchronous park still waiting in this home.
    printf 'async:%s\n' "$$" > "$STATE/.agy-park-owner" 2>/dev/null || true
    ENSURE_RC=0
    "$SCRIPT_DIR/fm-agy-rewake.sh" ensure "$CONV_ID" || ENSURE_RC=$?
    if [ "$ENSURE_RC" -eq 0 ]; then
      rm -f "$STATE/.turnend-blocks" 2>/dev/null || true
      allow_stop
    fi
    if [ "$ENSURE_RC" -eq 3 ]; then
      ASKED_FILE="$STATE/.agy-rewake-asked"
      ASKED=$(awk -v c="$CONV_ID" '$1 == c { print $2; exit }' "$ASKED_FILE" 2>/dev/null || true)
      case "$ASKED" in ''|*[!0-9]*) ASKED=0 ;; esac
      if [ "$ASKED" -lt 1 ]; then
        printf '%s 1\n' "$CONV_ID" > "$ASKED_FILE" 2>/dev/null || true
        FAILED_NOTICE_FILE="$STATE/.agy-rewake-delivery-failed"
        FAILED_NOTICE=
        if [ -f "$FAILED_NOTICE_FILE" ] && [ ! -L "$FAILED_NOTICE_FILE" ]; then
          FAILED_NOTICE=$(cat "$FAILED_NOTICE_FILE" 2>/dev/null || true)
          rm -f "$FAILED_NOTICE_FILE" 2>/dev/null || true
        fi
        if [ -n "$FAILED_NOTICE" ]; then
          continue_turn "[supervision-register] Firstmate housekeeping: prior background wake delivery failed ($FAILED_NOTICE). Tell the captain about this delivery failure, run bin/fm-agy-rewake.sh register to restore the local wake channel, and run bin/fm-wake-drain.sh to handle any queued wakes (including the undelivered wake) before ending your turn. Do not run bin/fm-watch-arm.sh."
        fi
        continue_turn "[supervision-register] Firstmate housekeeping, not a captain request: run exactly this one command, then end your turn with a one-line reply such as \"Captain, background supervision is on.\": bin/fm-agy-rewake.sh register
It records this conversation's local wake channel so firstmate supervision runs in the background while this session stays idle. Do not run bin/fm-watch-arm.sh."
      fi
    fi
  fi
fi

PARK_OWNER_FILE="$STATE/.agy-park-owner"
PARK_OWNER="$$:$(date +%s):${RANDOM:-0}"
printf '%s\n' "$PARK_OWNER" > "$PARK_OWNER_FILE"

park_still_ours() {
  [ "$(cat "$PARK_OWNER_FILE" 2>/dev/null || true)" = "$PARK_OWNER" ]
}

# Owner input waiting behind the park (header "Owner input yields").
AGY_HISTORY=${FM_AGY_HISTORY_FILE:-${HOME:-}/.gemini/antigravity-cli/history.jsonl}
AGY_CONV_ID=$(printf '%s' "$PAYLOAD" | jq -r '.conversationId // empty | strings' 2>/dev/null || true)
AGY_ARTIFACT_DIR=$(printf '%s' "$PAYLOAD" | jq -r '.artifactDirectoryPath // empty | strings' 2>/dev/null || true)
AGY_MESSAGES=
[ -z "$AGY_ARTIFACT_DIR" ] || AGY_MESSAGES="$AGY_ARTIFACT_DIR/.system_generated/messages"
AGY_YIELD_FILE="$STATE/.agy-history-yield"
AGY_SINCE_MS=$(( $(date +%s) * 1000 ))
# agy holds every input while this hook runs, so the delivered inputs are read
# once: a JSON array of {t: normalized request text, at: last ms of the step's
# second}, or null when unreadable.
AGY_DELIVERED=
if [ -n "$AGY_ARTIFACT_DIR" ] && [ -r "$AGY_ARTIFACT_DIR/.system_generated/logs/transcript.jsonl" ]; then
  AGY_DELIVERED=$( { grep -F USER_EXPLICIT "$AGY_ARTIFACT_DIR/.system_generated/logs/transcript.jsonl" 2>/dev/null || true; } \
    | jq -cn '[inputs | select(.source == "USER_EXPLICIT" and .type == "USER_INPUT" and (.content | type) == "string")
        | {t: (.content | (capture("<USER_REQUEST>\n(?<r>[\\s\\S]*?)\n</USER_REQUEST>").r // .)
                | gsub("\\s+"; " ") | ltrimstr(" ") | rtrimstr(" ")),
           at: (((.created_at | fromdateiso8601?) // 0) * 1000 + 999 | floor)}]' 2>/dev/null)
fi
[ -n "$AGY_DELIVERED" ] || AGY_DELIVERED=null
AGY_STALE='[]'
if [ "$AGY_DELIVERED" != null ] && [ -n "$AGY_CONV_ID" ]; then
  AGY_STALE=$(jq -c --arg c "$AGY_CONV_ID" --argjson d "$AGY_DELIVERED" \
    'if .conversationId == $c and .delivered == ($d | length) then [.prompts[]? | numbers] else [] end' \
    "$AGY_YIELD_FILE" 2>/dev/null)
  [ -n "$AGY_STALE" ] || AGY_STALE='[]'
fi

# 0: an owner message is held in undelivered/; 2: only a history prompt is
# waiting; 1: nothing is waiting.
agy_input_waiting() {
  local f pending
  if [ -n "$AGY_MESSAGES" ]; then
    for f in "$AGY_MESSAGES"/undelivered/*; do
      [ -e "$f" ] || continue
      jq -e '.sender == "user"' "$AGY_MESSAGES/${f##*/}.json" >/dev/null 2>&1 && return 0
    done
  fi
  [ -n "$AGY_CONV_ID" ] && [ -s "$AGY_HISTORY" ] || return 1
  pending=$( { grep -F -- "$AGY_CONV_ID" "$AGY_HISTORY" 2>/dev/null || true; } \
    | jq -cn --arg c "$AGY_CONV_ID" --argjson delivered "$AGY_DELIVERED" --argjson stale "$AGY_STALE" --argjson since "$AGY_SINCE_MS" '
        def norm: gsub("\\s+"; " ") | ltrimstr(" ") | rtrimstr(" ");
        [inputs | select(.conversationId == $c and .type == null and (.timestamp | type) == "number" and (.display | type) == "string")]
        | sort_by(.timestamp) as $p
        | if $delivered == null then [$p[] | select(.timestamp > $since) | .timestamp]
          else
            (reduce range(0; $p | length) as $i ({left: $delivered, hit: []};
              ($p[$i].display | norm) as $t
              | ([.left | to_entries[] | select(.value.t == $t) | .key] | first) as $k
              | if $k == null then . else .left |= del(.[$k]) | .hit += [$i] end)) as $a
            | (reduce range(0; $p | length) as $i ($a;
              if (.hit | index([$i])) != null then . else
                $p[$i].timestamp as $ts
                | ([.left | to_entries[] | select(.value.at >= $ts) | .key] | first) as $k
                | if $k == null then . else .left |= del(.[$k]) | .hit += [$i] end
              end)) as $m
            | [$p[(($m.hit | max) // -1) + 1:][] | .timestamp | select(. as $t | $stale | index([$t]) | not)]
          end' 2>/dev/null)
  [ -n "$pending" ] && [ "$pending" != "[]" ] || return 1
  if [ "$AGY_DELIVERED" != null ]; then
    jq -cn --arg c "$AGY_CONV_ID" --argjson d "$AGY_DELIVERED" --argjson s "$AGY_STALE" --argjson p "$pending" \
      '{conversationId: $c, delivered: ($d | length), prompts: ($s + $p)}' > "$AGY_YIELD_FILE" 2>/dev/null || true
  fi
  return 2
}

# Stand down for owner input waiting behind the park; return when none is.
agy_yield_to_input() {
  local rc=0
  agy_input_waiting || rc=$?
  case "$rc" in
    0) allow_stop ;;
    2) continue_turn "[owner-input] The captain may have a message queued behind this turn end. Do nothing else in this turn: if a message from the captain arrives, answer it; otherwise end your turn at once without a reply." ;;
  esac
}

ARM_OUT=
ARM_PID=
ACTIONABLE=0
HEALTHY=0
HOST_MODE=0
ACTIONABLE_RE='^(signal:|stale:|check:|heartbeat($|:))'
if fm_supervision_host_enabled "$CONFIG" agy; then
  HOST_MODE=1
  ACTIONABLE_RE='^(signal:|stale:|check:|heartbeat($|:)|supervision-host:)'
fi

# Never leave a park child or its capture file behind, on any exit path.
trap '[ -n "$ARM_PID" ] && kill "$ARM_PID" 2>/dev/null; [ -n "$ARM_OUT" ] && rm -f "$ARM_OUT" 2>/dev/null; :' EXIT

agy_yield_to_input

waited=0
attempt=0
while [ "$attempt" -lt "$ARM_ATTEMPTS" ]; do
  [ "$PARK_TIMEOUT" -eq 0 ] || [ "$waited" -lt "$PARK_TIMEOUT" ] || break
  attempt=$((attempt + 1))
  ARM_OUT=$(mktemp "$STATE/.agy-park-output.XXXXXX") || { ARM_OUT=; break; }
  if [ "$HOST_MODE" -eq 1 ]; then
    FM_SUPERVISION_HOST_PRIMARY=agy "$SCRIPT_DIR/fm-supervision-host.sh" park >"$ARM_OUT" 2>&1 &
  else
    "$SCRIPT_DIR/fm-watch-arm.sh" >"$ARM_OUT" 2>&1 &
  fi
  ARM_PID=$!
  while kill -0 "$ARM_PID" 2>/dev/null; do
    # Stand down when a newer Stop claimed the baton, the session lock moved,
    # away mode started and its daemon now owns the watcher, or owner input is
    # waiting behind the park.
    if ! park_still_ours || ! fm_session_lock_owned_by_self "$STATE" || [ -e "$STATE/.afk" ]; then
      allow_stop
    fi
    agy_yield_to_input
    if [ "$PARK_TIMEOUT" -gt 0 ] && [ "$waited" -ge "$PARK_TIMEOUT" ]; then
      kill "$ARM_PID" 2>/dev/null
      ARM_PID=
      error_end_pace
      continue_turn "[supervision-park] No actionable wake arrived within ${PARK_TIMEOUT}s while supervision is still needed. End your turn briefly so the Antigravity Stop hook can re-park on the next turn boundary."
    fi
    sleep "$POLL"
    waited=$((waited + POLL))
  done
  HOST_RC=0
  wait "$ARM_PID" 2>/dev/null || HOST_RC=$?
  ARM_PID=

  park_still_ours || allow_stop
  [ -e "$STATE/.afk" ] && allow_stop

  if grep -Eq "$ACTIONABLE_RE" "$ARM_OUT" 2>/dev/null; then
    ACTIONABLE=1
    break
  fi

  if [ "$HOST_MODE" -eq 1 ]; then
    # The host stood down because this session no longer owns supervision.
    grep -q '^supervision-host stood down:' "$ARM_OUT" 2>/dev/null && allow_stop
    # A host that died without a close is retried so the next host can stop
    # what it left and own a fresh cycle.
    if [ "$HOST_RC" -gt 128 ] || [ ! -s "$ARM_OUT" ]; then
      rm -f "$ARM_OUT" 2>/dev/null
      ARM_OUT=
      continue
    fi
  fi

  # A non-actionable close is benign when another verified watcher already owns
  # this home and is still beating inside the shared grace window.
  if fm_watcher_healthy "$STATE" "$WATCH" "$GRACE" "$FM_HOME"; then
    HEALTHY=1
    break
  fi
  [ "$attempt" -lt "$ARM_ATTEMPTS" ] || break
  rm -f "$ARM_OUT" 2>/dev/null
  ARM_OUT=
done

# The need may have vanished while parked: nothing left to supervise.
if ! fm_supervision_needed "$STATE" "$GRACE"; then
  rm -f "$STATE/.turnend-blocks" 2>/dev/null || true
  allow_stop
fi

if [ "$ACTIONABLE" -eq 1 ]; then
  if [ "$HOST_MODE" -eq 1 ]; then
    WAKE=$(awk '/^supervision-host:/ { print; next } /^(signal:|stale:|check:|heartbeat)/ && shown++ < 8' "$ARM_OUT" 2>/dev/null)
  else
    WAKE=$(grep -E '^(signal:|stale:|check:|heartbeat)' "$ARM_OUT" 2>/dev/null | head -8)
  fi
  rm -f "$STATE/.turnend-blocks" 2>/dev/null || true
  error_end_pace
  [ "$ERROR_END" -eq 1 ] || ERROR_NOTE=
  continue_turn "${ERROR_NOTE}firstmate watcher wake - one supervision event needs a handling turn now.
$WAKE

Run bin/fm-wake-drain.sh first, handle the wake, then run its exact WAKE_ACK_REQUIRED --ack-through command. Until that post-handling acknowledgement, interruption leaves the wake durable for idempotent re-handling. This Stop hook owns watcher continuity: when the handling turn ends, the next needed cycle parks automatically - do NOT run bin/fm-watch-arm.sh after an ordinary wake."
fi

if [ "$HEALTHY" -eq 1 ]; then
  rm -f "$STATE/.turnend-blocks" 2>/dev/null || true
  allow_stop
fi

# The park could not establish supervision: the shared guard owns the bounded
# repair nag and its {} fail-open.
printf '%s' "$PAYLOAD" | "$SCRIPT_DIR/fm-turnend-guard.sh" --agy
exit 0
