#!/usr/bin/env bash
# Live guard: after a Herdr restart the desk brings the first mate back through
# its profile (live-harness-optin family).
#
# Herdr resumes a recorded Claude Code session itself when its server starts,
# as plain `claude --resume <id>`, which drops the profile the desk layout's
# `firstmate` names. bin/fm-desk.py recognises that exact resume from Herdr's
# own pane record and process info, so a stub cannot prove it: this guard runs
# real Claude Code in an isolated Herdr lab, first reproduces the plain resume
# after a guarded stop and restart, then stops the lab again and lets the real
# desk start it, and requires the first mate to come back through its stand-in
# profile on the same conversation. It fails naming the Claude Code and Herdr
# versions rather than degrading quietly.
#
# It submits one short prompt, so it is opt-in: run it with
# FM_DESK_RESTART_LIVE=1 after a Herdr or Claude Code upgrade, and before
# trusting a refreshed docs/verification/runtime-backends.md "Desk restart
# brings the first mate back through its profile" entry.
# Every Herdr call, the desk's own included, is routed through
# bin/fm-herdr-lab.sh; the desk reaches the lab through FM_DESK_SESSION and a
# wrapper that turns its server start into the helper's guarded provision.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LAB_HELPER=${HERDR_LAB_HELPER:-$ROOT/bin/fm-herdr-lab.sh}

fail() { printf 'not ok - %s\n' "$1" >&2; exit 1; }
pass() { printf 'ok - %s\n' "$1"; }

fm_live_gate opt-in FM_DESK_RESTART_LIVE herdr jq claude python3

[ -x "$LAB_HELPER" ] || fail "FM_DESK_RESTART_LIVE=1 but the Herdr lab helper is not executable at $LAB_HELPER"

# shellcheck source=tests/herdr-test-safety.sh
. "$ROOT/tests/herdr-test-safety.sh"
herdr_forget_inherited_pane

ORIGINAL_PATH=$PATH
SESSION=$("$LAB_HELPER" name desk-restart-live)
TMP_ROOT=$(mktemp -d "$(cd "${TMPDIR:-/tmp}" && pwd -P)/fm-desk-restart-live.XXXXXX")
WORK="$TMP_ROOT/work"
HOME_DIR="$TMP_ROOT/home"
TOOLS="$TMP_ROOT/tools"
mkdir -p "$WORK" "$HOME_DIR/config" "$HOME_DIR/state" "$TOOLS" "$TMP_ROOT/bin"
MODEL=${FM_DESK_RESTART_LIVE_MODEL:-claude-haiku-5-5}

cleanup() {
  local rc=$?
  trap - EXIT
  if ! PATH="$ORIGINAL_PATH" "$LAB_HELPER" teardown "$SESSION"; then
    rc=1
  fi
  rm -rf "$TMP_ROOT"
  exit "$rc"
}
trap cleanup EXIT

lab() { env PATH="$ORIGINAL_PATH" "$LAB_HELPER" run "$SESSION" "$@"; }

# The desk names its session first (`--session <name> ...`); its server start
# becomes the helper's guarded provision and every other call the helper's run.
cat > "$TMP_ROOT/bin/herdr" <<EOF
#!/usr/bin/env bash
set -u
[ "\${1:-}" = --session ] && [ "\${2:-}" = "$SESSION" ] || { echo "wrapper refused a call outside $SESSION" >&2; exit 97; }
shift 2
[ "\${1:-}" != server ] || exec env PATH="$ORIGINAL_PATH" "$LAB_HELPER" provision "$SESSION"
exec env PATH="$ORIGINAL_PATH" "$LAB_HELPER" run "$SESSION" "\$@"
EOF
# The stand-in profile: real Claude Code with the role name every first-mate
# profile passes, carrying on a conversation when the desk adds --resume.
cat > "$TMP_ROOT/bin/firstmate" <<EOF
#!/bin/sh
exec claude --model "$MODEL" --dangerously-skip-permissions --name FIRSTMATE "\$@"
EOF
# The bridge strip and Factory pane stay out of the lab.
printf '#!/bin/sh\nexit 0\n' > "$TOOLS/fm-bridge-strip.sh"
cp "$TOOLS/fm-bridge-strip.sh" "$TOOLS/fm-factory-pane.sh"
chmod +x "$TMP_ROOT/bin/herdr" "$TMP_ROOT/bin/firstmate" "$TOOLS"/*.sh
printf 'hidden\n' > "$HOME_DIR/config/factory-pane"
printf 'workspace = fm-desklive\nfirstmate = %s\n' "$TMP_ROOT/bin/firstmate" > "$HOME_DIR/config/desk-layout"

VERSION=$(PATH="$ORIGINAL_PATH" claude --version 2>/dev/null | head -1 || printf 'version-unknown')
HERDR_VER=$(PATH="$ORIGINAL_PATH" herdr --version 2>/dev/null | head -1 || printf 'herdr-unknown')
WHO="Claude Code ($VERSION) on $HERDR_VER"

"$LAB_HELPER" provision "$SESSION" || fail "could not provision the isolated Herdr lab"
WS_JSON=$(lab workspace create --cwd "$WORK" --label fm-desklive --no-focus) \
  || fail "could not create the lab workspace"
PANE=$(printf '%s' "$WS_JSON" | jq -er '.result.root_pane.pane_id') || fail "workspace create did not return a pane id"

lab pane run "$PANE" "$TMP_ROOT/bin/firstmate" >/dev/null || fail "could not start the stand-in first mate"
ready=0 trusted=0 i=0
while [ "$i" -lt 60 ]; do
  screen=$(lab pane read "$PANE" --source visible 2>/dev/null || true)
  case "$screen" in
    *'bypass permissions on'*) ready=1; break ;;
    *'Yes, I trust this folder'*)
      # The prompt preselects "No, exit"; move to "Yes" before confirming.
      if [ "$trusted" = 0 ]; then
        trusted=1
        lab pane send-keys "$PANE" down enter >/dev/null || fail "could not accept Claude's folder-trust prompt"
      fi
      ;;
  esac
  i=$((i + 1)); sleep 1
done
[ "$ready" = 1 ] || fail "$WHO never showed the stand-in first mate's composer"

# Claude Code saves a conversation only once it holds a message.
TOKEN="FMDESKLIVE$$x$RANDOM"
lab pane send-text "$PANE" "Reply with exactly $TOKEN and nothing else." >/dev/null || fail "could not type the prompt"
sleep 1
lab pane send-keys "$PANE" enter >/dev/null || fail "could not submit the prompt"
SID='' i=0
while [ "$i" -lt 60 ]; do
  screen=$(lab pane read "$PANE" --source recent --lines 80 2>/dev/null || true)
  SID=$(lab pane get "$PANE" | jq -r '.result.pane.agent_session | select(.agent == "claude" and .kind == "id") | .value // empty')
  [ "$(printf '%s\n' "$screen" | grep -F -c "$TOKEN" || true)" -ge 2 ] && [ -n "$SID" ] && break
  i=$((i + 1)); sleep 1
done
[ -n "$SID" ] || fail "$WHO: Herdr recorded no Claude Code conversation for the first mate's pane"

foreground() {  # the pane's foreground argv lines, one JSON array each
  lab pane process-info --pane "$PANE" 2>/dev/null | jq -c '.result.process_info.foreground_processes[]?.argv'
}
wait_for_argv() {  # <jq test over one argv array>; prints the matching argv
  local found='' i=0
  while [ "$i" -lt 60 ]; do
    found=$(foreground | jq -c "select($1)" 2>/dev/null | head -1)
    [ -n "$found" ] && { printf '%s\n' "$found"; return 0; }
    i=$((i + 1)); sleep 1
  done
  return 1
}

# The reproduction: a restart brings the first mate back as plain Claude Code.
"$LAB_HELPER" stop "$SESSION" >/dev/null || fail "could not stop the lab for the restart"
sleep 1
"$LAB_HELPER" provision "$SESSION" || fail "could not restart the lab"
plain=$(wait_for_argv ".[0] == \"claude\" and index(\"--resume\") != null") \
  || fail "$WHO: Herdr did not resume the first mate after a restart"
[ "$plain" = "[\"claude\",\"--resume\",\"$SID\"]" ] \
  || fail "$WHO: Herdr resumed the first mate as $plain, not the plain claude --resume $SID the desk recognises"
pass "live desk restart: $WHO resumes the first mate as plain claude --resume <id>, without its profile"

# The fix: the desk starts the stopped lab and brings the first mate back
# through its profile on the same conversation.
"$LAB_HELPER" stop "$SESSION" >/dev/null || fail "could not stop the lab for the desk's restart"
sleep 1
out=$(env PATH="$ORIGINAL_PATH" FM_HOME="$HOME_DIR" FM_DESK_SESSION="$SESSION" HERDR_BIN_PATH="$TMP_ROOT/bin/herdr" \
  FM_DESK_BIN="$TOOLS" FM_DESK_WAIT=60 python3 "$ROOT/bin/fm-desk.py" open 2>&1) \
  || fail "$WHO: the desk failed after the restart: $out"
case "$out" in
  *'again through its profile, carrying on its conversation'*) ;;
  *) fail "$WHO: the desk did not replace the plain resumed first mate: $out" ;;
esac
profiled=$(wait_for_argv "index(\"FIRSTMATE\") != null and index(\"--resume\") != null") \
  || fail "$WHO: the first mate did not come back through its profile after the desk ran: $(foreground)"
printf '%s' "$profiled" | jq -e --arg sid "$SID" '. as $a | ($a | index("--resume")) as $i | $a[$i + 1] == $sid' >/dev/null \
  || fail "$WHO: the first mate came back on another conversation: $profiled"
ok=0 i=0
while [ "$i" -lt 60 ]; do
  screen=$(lab pane read "$PANE" --source visible 2>/dev/null || true)
  case "$screen" in *'bypass permissions on'*) case "$screen" in *"$TOKEN"*) ok=1; break ;; esac ;; esac
  i=$((i + 1)); sleep 1
done
[ "$ok" = 1 ] || fail "$WHO: the first mate the desk started shows neither its profile's permission mode nor the earlier conversation"
pass "live desk restart: after a restart the desk brings the first mate back through its profile on the same conversation ($WHO)"
