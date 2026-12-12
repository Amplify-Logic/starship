#!/usr/bin/env bash
# Live guard for the desk's repaint (bin/fm-desk.py repaint --watch): what it relies on
# from a real Herdr client.
#
# macOS Terminal redraws a whole row when any cell in it changes, and with a
# font that has no box-drawing glyphs of its own (B612 Mono, for one) that
# partial redraw leaves a dark seam at the top of the row across every pane
# border it crosses. A click into a pane hides the seams because Herdr then
# rewrites every border cell. The desk instead sends each Terminal-hosted Herdr
# client SIGWINCH at an unchanged size, which only works because a Herdr client
# answers that signal by rewriting every cell of its screen:
#
#   1. each SIGWINCH adds one full repaint (top-left to the bottom-right corner);
#   2. that repaint never clears the screen first (no ESC[2J), so it cannot
#      flash blank;
#   3. the programs in the panes get no SIGWINCH, so none of them redraws.
#
# Terminal's own rendering cannot be checked here; this proves the Herdr half.
# Every Herdr call goes through one guarded named non-default lab session, and
# the only process signalled is this lab's own read-only `view` client. It
# submits no model prompts, so the shared live gate runs it wherever herdr, jq
# and python3 exist. Re-run it after every Herdr upgrade.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

LAB_HELPER=${HERDR_LAB_HELPER:-$ROOT/bin/fm-herdr-lab.sh}

fm_live_gate default-on FM_DESK_REPAINT_HERDR_LIVE_E2E herdr jq python3 pgrep

[ -x "$LAB_HELPER" ] || { echo "skip: Herdr lab helper not executable at $LAB_HELPER"; exit 0; }

TMP_ROOT=$(fm_test_tmproot fm-desk-repaint-herdr)
LAB_SESSION=$("$LAB_HELPER" name fm-desk-repaint)
COLS=120
ROWS=40

cleanup() {
  local status=$?
  "$LAB_HELPER" teardown "$LAB_SESSION" || status=1
  fm_test_cleanup
  exit "$status"
}
trap cleanup EXIT
"$LAB_HELPER" provision "$LAB_SESSION" || fail "could not provision the isolated Herdr lab"

lab() { "$LAB_HELPER" run "$LAB_SESSION" "$@"; }

# A pane program that counts the SIGWINCHes it gets.
cat > "$TMP_ROOT/count-winch.sh" <<'SH'
#!/bin/bash
trap 'echo winch >> "$1"' WINCH
echo up > "$1.ready"
while :; do sleep 0.1; done
SH
chmod +x "$TMP_ROOT/count-winch.sh"

ROOT_PANE=$(lab workspace create --cwd "$TMP_ROOT" --label repaint --focus | jq -er '.result.root_pane.pane_id') \
  || fail "could not create the lab workspace"
SIDE_PANE=$(lab pane split "$ROOT_PANE" --direction right --ratio 0.7 | jq -er '.result.pane.pane_id') \
  || fail "could not split the lab pane"
lab pane run "$ROOT_PANE" "bash $TMP_ROOT/count-winch.sh $TMP_ROOT/left" >/dev/null || fail "could not start the left pane program"
lab pane run "$SIDE_PANE" "bash $TMP_ROOT/count-winch.sh $TMP_ROOT/right" >/dev/null || fail "could not start the right pane program"
i=0
while { [ ! -e "$TMP_ROOT/left.ready" ] || [ ! -e "$TMP_ROOT/right.ready" ]; } && [ "$i" -lt 150 ]; do
  sleep 0.1
  i=$((i + 1))
done
[ -e "$TMP_ROOT/left.ready" ] && [ -e "$TMP_ROOT/right.ready" ] || fail "the pane programs did not start"

pane_winches() { cat "$TMP_ROOT/left" "$TMP_ROOT/right" 2>/dev/null | wc -l | tr -d ' '; }

# capture <out> <signals>: record one read-only client's bytes for 7 seconds,
# sending its own process <signals> SIGWINCHes from second 3 on, a second apart.
capture() {
  local out=$1 signals=$2 view pid n=0 i=0
  "$LAB_HELPER" view "$LAB_SESSION" --cols "$COLS" --rows "$ROWS" --seconds 7 --format raw-bytes > "$out" &
  view=$!
  sleep 3
  if [ "$signals" -gt 0 ]; then
    pid=
    while [ -z "$pid" ] && [ "$i" -lt 20 ]; do
      pid=$(pgrep -f "^herdr session attach $LAB_SESSION\$" | head -1)
      [ -n "$pid" ] || sleep 0.1
      i=$((i + 1))
    done
    [ -n "$pid" ] || fail "could not find the lab's own view client"
    while [ "$n" -lt "$signals" ]; do
      kill -WINCH "$pid" || fail "could not signal the lab's view client"
      n=$((n + 1))
      sleep 1
    done
  fi
  wait "$view" || fail "the lab view capture failed"
}

# repaints <raw>: "<full repaints> <full repaints that clear first> <clears after the first frame>".
repaints() {
  python3 - "$1" "$ROWS" "$COLS" <<'PY'
import sys
data, rows, cols = open(sys.argv[1], "rb").read(), int(sys.argv[2]), int(sys.argv[3])
corner = b"\x1b[%d;%dH\xe2\x94\x98" % (rows, cols)
frames = data.split(b"\x1b[?2026h")[1:]
full = [f for f in frames if b"\x1b[1;1H" in f and corner in f]
first = next((i for i, f in enumerate(frames) if f in full), 0)
print(len(full), sum(1 for f in full if b"\x1b[2J" in f),
      sum(1 for f in frames[first + 1:] if b"\x1b[2J" in f))
PY
}

capture "$TMP_ROOT/still.raw" 0
read -r STILL _ _ <<<"$(repaints "$TMP_ROOT/still.raw")"
[ "${STILL:-0}" -ge 1 ] || fail "a client attaching drew no full screen at all; the capture cannot be read"
BEFORE=$(pane_winches)
capture "$TMP_ROOT/signalled.raw" 2
read -r SIGNALLED _ LATER_CLEARS <<<"$(repaints "$TMP_ROOT/signalled.raw")"
AFTER=$(pane_winches)

[ "$SIGNALLED" -ge $((STILL + 2)) ] \
  || fail "two SIGWINCHes at an unchanged size did not add two full repaints ($STILL without, $SIGNALLED with)"
pass "herdr $(herdr --version 2>/dev/null | awk '{print $2}'): each SIGWINCH at an unchanged size repaints the whole client screen"
[ "$LATER_CLEARS" -eq 0 ] || fail "a repaint after the first frame cleared the screen first ($LATER_CLEARS times), which would flash"
pass "the repaint rewrites every cell without clearing the screen"
[ "$AFTER" -eq "$BEFORE" ] || fail "the pane programs got SIGWINCH from the client repaint ($BEFORE before, $AFTER after)"
pass "the programs in the panes get no SIGWINCH from the repaint"

