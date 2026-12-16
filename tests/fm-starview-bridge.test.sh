#!/usr/bin/env bash
# Behavior tests for bin/fm-starview-bridge.sh, the bridge that drops a note
# into Starview for each ready pull request and held decision, and, with
# `answers = yes`, reads the captain's choice on a decision's card back into
# Starship.
#
# Every case drives the real entry point against a scratch home and a fake
# Starview: a scratch application-support folder with its local door and a
# fake `infinitary-axi` launcher that logs each note and, like Starview's
# inbox, records a repeated request id only once, lists the open cards a test
# made from a note, and answers a closed card's record as `inf:cards:past`
# does. The one-way cases use a fake Starship checkout whose fm_owner_calls,
# tap-desk shapes and tasks-axi show answer from files; the answer cases run
# end to end on the real Starship checkout, with a real backlog in the scratch
# home. No case reaches a real app or a real home's backlog.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

SUBJECT="$ROOT/bin/fm-starview-bridge.sh"
TMP_ROOT=$(fm_test_tmproot fm-starview-bridge)
FAKES="$TMP_ROOT/fakes"
NOW=1797000000
STARVIEW_OWNER="/Applications/Starview Dev.app/Contents/MacOS/Starview Dev"
mkdir -p "$FAKES/launcher" "$FAKES/root/bin"

# The fake Starship checkout. Each reader answers from the home's calls/ folder:
#   calls/owner-calls   fm_owner_calls lines
#   calls/shapes.json   {"decisions": [...]}, filtered to the ids asked for
#   calls/owner-calls-delay, calls/shapes-delay   seconds that reader sleeps first
#   calls/<id>.show     what tasks-axi show <id> --full prints
cat > "$FAKES/root/bin/fm-fleet-status-lib.sh" <<'SH'
fm_owner_calls() {
  [ ! -e "$FM_HOME/calls/owner-calls-fail" ] || return 1
  [ ! -e "$FM_HOME/calls/owner-calls-slow" ] || sleep 7
  [ ! -e "$FM_HOME/calls/owner-calls-delay" ] || sleep "$(cat "$FM_HOME/calls/owner-calls-delay")"
  cat "$FM_HOME/calls/owner-calls" 2>/dev/null
  return 0
}
SH
cat > "$FAKES/root/bin/fm-tap-desk.sh" <<'SH'
#!/usr/bin/env bash
[ "$1" = shapes ] || exit 2
shift
[ ! -e "$FM_HOME/calls/shapes-delay" ] || sleep "$(cat "$FM_HOME/calls/shapes-delay")"
python3 - "$FM_HOME/calls/shapes.json" "$@" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
ids = set(sys.argv[2:])
print(json.dumps({"schema": "fm-tap-shapes.v1",
                  "decisions": [d for d in data["decisions"] if d["id"] in ids],
                  "not_shown": []}))
PY
SH
cat > "$FAKES/root/bin/fm-tasks-axi.sh" <<'SH'
#!/usr/bin/env bash
[ "$1" = show ] || exit 2
cat "$FM_HOME/calls/$2.show" 2>/dev/null || exit 1
SH
chmod +x "$FAKES/root/bin/fm-tap-desk.sh" "$FAKES/root/bin/fm-tasks-axi.sh"

# The fake Starview launcher, named as Starview's own. It reads its door from
# $INFINITARY_DATA the way the real one does, so a note sent anywhere else
# finds no door. In the data folder:
#   notes.jsonl   each note recorded: request id, source, words, data folder
#   command-off   present: the command is switched off in Starview's Settings
#   list-slow     present: Starview takes 25 seconds to list its open cards
#   past-off      present: Starview refuses to read a closed card
#   past-slow     present: Starview takes 9 seconds to read a closed card (the
#                 card it names, or every card when it is empty)
cat > "$FAKES/launcher/infinitary-axi" <<'PY'
#!/usr/bin/env python3
import json, os, sys
data = os.environ.get("INFINITARY_DATA", "")
if os.environ.get("INFINITARY_AXI_KEY"):
    print("error: infinitary-axi is for you, never for the crew\ncode: REFUSED"); sys.exit(1)
if not data or not os.path.exists(os.path.join(data, "local-door", "address")):
    print("error: Infinitary is not open, so infinitary-axi cannot reach it\ncode: NO_CHANNEL"); sys.exit(1)
if os.path.exists(os.path.join(data, "command-off")):
    print("error: infinitary-axi is off in Settings → Integrations.\ncode: REFUSED"); sys.exit(1)
args = sys.argv[1:]
cards = os.path.join(data, "cards")
if args[:2] == ["card", "list"]:
    assert "--json" in args, args
    if os.path.exists(os.path.join(data, "list-slow")):
        import time; time.sleep(25)
    listed = json.load(open(os.path.join(cards, "open.json"))) if os.path.exists(os.path.join(cards, "open.json")) else []
    print(json.dumps({"cards": [dict(card, kind="decision", **{"from": "your first mate"}) for card in listed],
                      "count": "%d of %d" % (len(listed), len(listed))})); sys.exit(0)
if args[:2] == ["api", "inf:cards:past"]:
    assert "--json" in args, args
    if os.path.exists(os.path.join(data, "past-off")):
        print("error: inf:cards:past is not open to infinitary-axi\ncode: REFUSED"); sys.exit(1)
    if os.path.exists(os.path.join(data, "past-slow")):
        slow = open(os.path.join(data, "past-slow")).read().strip()
        if slow in ("", args[2]):
            import time; time.sleep(9)
    with open(os.path.join(data, "past-reads.log"), "a") as handle:
        handle.write(args[2] + "\n")
    past = os.path.join(cards, "past", args[2] + ".json")
    value = json.load(open(past)) if os.path.exists(past) else None
    print(json.dumps({"channel": "inf:cards:past", "value": value})); sys.exit(0)
assert args[0] == "note" and "--json" in args, args
rid = args[args.index("--request-id") + 1]
source = args[args.index("--source") + 1]
words = args[-1]
log = os.path.join(data, "notes.jsonl")
seen = [json.loads(l) for l in open(log)] if os.path.exists(log) else []
earlier = [n for n in seen if n["request_id"] == rid]
if earlier:
    print(json.dumps({"event": earlier[0]["event"], "recorded": False, "duplicate": True, "listening": 1})); sys.exit(0)
event = "ev-%04d" % (len(seen) + 1)
with open(log, "a") as handle:
    handle.write(json.dumps({"event": event, "request_id": rid, "source": source, "words": words, "data": data}) + "\n")
print(json.dumps({"event": event, "recorded": True, "listening": 1}))
PY
chmod +x "$FAKES/launcher/infinitary-axi"

# new_home <name>: a scratch home with the bridge switched on, Starview Dev
# open (its door written) and no calls yet.
new_home() {
  local home="$TMP_ROOT/$1"
  mkdir -p "$home/state" "$home/config" "$home/calls" "$home/support/starview-dev/local-door"
  printf 'enabled = yes\nlauncher = %s\n' "$FAKES/launcher/infinitary-axi" > "$home/config/starview-bridge"
  open_starview "$home" starview-dev
  : > "$home/calls/owner-calls"
  printf '{"decisions": []}\n' > "$home/calls/shapes.json"
  printf '%s\n' "$home"
}

open_starview() {  # <home> <folder>
  mkdir -p "$1/support/$2/local-door"
  printf '127.0.0.1:45123\n' > "$1/support/$2/local-door/address"
  printf 'secret\n' > "$1/support/$2/local-door/key"
}

# run <home> <args...>: the subject in <home>, with the fakes and Starview's door held by Starview.
run() {
  local home=$1
  shift
  env FM_HOME="$home" FM_STARVIEW_BRIDGE_ROOT="$FAKES/root" \
    FM_STARVIEW_BRIDGE_APP_SUPPORT="$home/support" \
    FM_STARVIEW_BRIDGE_DOOR_OWNER="${DOOR_OWNER:-$STARVIEW_OWNER}" \
    FM_STARVIEW_BRIDGE_NOW="$NOW" "$SUBJECT" "$@"
}

# add_decision <home> <id> <identity> <title> <repo>: hold it.
add_decision() {
  printf 'decision\t%s\n' "$2" >> "$1/calls/owner-calls"
  python3 - "$1/calls/shapes.json" "$2" "$3" "$4" <<'PY'
import json, sys
path, tid, identity, title = sys.argv[1:]
data = json.load(open(path))
data["decisions"] = [d for d in data["decisions"] if d["id"] != tid]
data["decisions"].append({"id": tid, "identity": identity, "title": title,
                          "question": "Private reason: the salary is EUR 70,000 and the login is secret."})
json.dump(data, open(path, "w"))
PY
  printf 'task:\n  id: %s\n  title: "%s"\n  hold_reason: "Private reason: the salary is EUR 70,000."\n  repo: %s\n' \
    "$2" "$4" "$5" > "$1/calls/$2.show"
}

# add_merge <home> <id> <pr-url> <title> <project>
add_merge() {
  printf 'merge\t%s\n' "$2" >> "$1/calls/owner-calls"
  printf 'project=/homes/x/projects/%s\npr=%s\n' "$5" "$3" > "$1/state/$2.meta"
  printf 'task:\n  id: %s\n  title: "%s"\n  repo: %s\n' "$2" "$4" "$5" > "$1/calls/$2.show"
}

notes() {  # <home> [folder]
  grep -c . "$1/support/${2:-starview-dev}/notes.jsonl" 2>/dev/null || printf '0\n'
}

note_words() {  # <home> <n>
  sed -n "${2}p" "$1/support/starview-dev/notes.jsonl" | python3 -c 'import json,sys; print(json.load(sys.stdin)["words"])'
}

# turned_on <home>: the first poll after the switch, which notes what already waits.
turned_on() {
  run "$1" check >/dev/null
}

test_help_and_usage() {
  local out rc=0
  out=$("$SUBJECT" --help 2>&1) || rc=$?
  expect_code 0 "$rc" "--help exits 0"
  assert_contains "$out" "fm-starview-bridge.sh test" "--help lists test"
  rc=0
  out=$("$SUBJECT" bogus 2>&1) || rc=$?
  expect_code 2 "$rc" "an unknown action exits 2"
  assert_contains "$out" "unknown action" "an unknown action is named"
  pass "fm-starview-bridge: help and usage"
}

test_off_by_default_and_the_switch_stops_it() {
  local home out
  home=$(new_home off)
  rm -f "$home/config/starview-bridge"
  add_decision "$home" held-one-d1 "2026-12-01T10:00:00Z#0" "Pick the colour" starship
  out=$(run "$home" check)
  assert_equals "" "$out" "with no config the check prints nothing"
  assert_absent "$home/state/starview-bridge/sent.json" "with no config nothing is read or recorded"
  assert_contains "$(run "$home" status)" "enabled: no" "status says it is off"
  assert_contains "$(run "$home" poll)" "starview-bridge: off" "a poll by hand says it is off"

  printf 'enabled = yes\nlauncher = %s\n' "$FAKES/launcher/infinitary-axi" > "$home/config/starview-bridge"
  turned_on "$home"
  add_decision "$home" held-two-d1 "2026-12-02T10:00:00Z#0" "Pick the font" starship
  printf 'enabled = no\nlauncher = %s\n' "$FAKES/launcher/infinitary-axi" > "$home/config/starview-bridge"
  out=$(run "$home" check)
  assert_equals "" "$out" "a switched-off check prints nothing"
  assert_equals 0 "$(notes "$home")" "turning the switch off stops the notes"
  printf 'enabled = yes\nlauncher = %s\n' "$FAKES/launcher/infinitary-axi" > "$home/config/starview-bridge"
  run "$home" check >/dev/null
  assert_equals 1 "$(notes "$home")" "turned back on, the call that waited is sent"
  pass "fm-starview-bridge: off by default, and the switch stops it"
}

test_turning_on_notes_what_already_waits() {
  local home out
  home=$(new_home baseline)
  add_decision "$home" old-call-d1 "2026-11-01T10:00:00Z#0" "An old question" starship
  out=$(run "$home" poll)
  assert_contains "$out" "1 call(s) already waiting were noted, not sent" "the first poll says it noted the waiting calls"
  assert_equals 0 "$(notes "$home")" "calls already waiting when it is turned on are not sent"
  add_decision "$home" new-call-d1 "2026-12-10T10:00:00Z#0" "A new question" starship
  run "$home" check >/dev/null
  assert_equals 1 "$(notes "$home")" "a call held after it was turned on is sent"
  assert_contains "$(note_words "$home" 1)" "A new question" "the sent note is the new call"

  home=$(new_home old-backfill)
  printf 'backfill = yes\n' >> "$home/config/starview-bridge"
  out=$(run "$home" check)
  assert_contains "$out" "starview-bridge: config/starview-bridge line 3: unknown key backfill" "there is no backfill option"
  pass "fm-starview-bridge: turning it on notes what already waits"
}

test_enabled_is_exactly_yes_or_no() {
  local home out word
  home=$(new_home spellings)
  add_decision "$home" spelt-call-d1 "2026-12-11T09:00:00Z#0" "A question" starship
  for word in 1 on true YES; do
    printf 'enabled = %s\nlauncher = %s\n' "$word" "$FAKES/launcher/infinitary-axi" > "$home/config/starview-bridge"
    out=$(run "$home" check)
    assert_contains "$out" "starview-bridge: config/starview-bridge: enabled must be yes or no, not $word" "enabled = $word is refused"
    assert_absent "$home/state/starview-bridge/sent.json" "enabled = $word does not turn the bridge on"
  done
  printf 'launcher = %s\n' "$FAKES/launcher/infinitary-axi" > "$home/config/starview-bridge"
  assert_contains "$(run "$home" status)" "enabled: no" "a missing enabled key means off"
  pass "fm-starview-bridge: enabled is exactly yes or no"
}

test_a_decision_makes_exactly_one_plain_note() {
  local home out words
  home=$(new_home decision)
  turned_on "$home"
  add_decision "$home" font-pick-d1 "2026-12-11T09:00:00Z#0" "Which font for the bridge page" starship-site
  out=$(run "$home" check)
  assert_equals "" "$out" "a sent note prints nothing"
  assert_equals 1 "$(notes "$home")" "a held decision makes one note"
  words=$(note_words "$home" 1)
  assert_contains "$words" "A decision is waiting for you." "the note says what is waiting"
  assert_contains "$words" "Project: starship-site." "the note names the project"
  assert_contains "$words" "Decision: Which font for the bridge page." "the note carries the decision's title"
  assert_contains "$words" "Answer it in Starship" "the note says where to answer"
  assert_contains "$words" "start no work on it" "the note asks Starview to start no work"
  assert_not_contains "$words" "EUR" "nothing from the decision's reason travels"
  assert_not_contains "$words" "secret" "nothing from the decision's question travels"
  assert_grep '"source": "starship"' "$home/support/starview-dev/notes.jsonl" "the note names Starship as its source"
  assert_grep "\"data\": \"$home/support/starview-dev\"" "$home/support/starview-dev/notes.jsonl" "the note went through Starview Dev's own data folder"

  run "$home" check >/dev/null
  run "$home" check >/dev/null
  assert_equals 1 "$(notes "$home")" "the same decision is never sent twice"
  assert_contains "$(run "$home" status)" "ledger: 1 note(s) sent" "status counts the sent note"

  python3 - "$home/state/starview-bridge/sent.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
data["items"] = {}
json.dump(data, open(sys.argv[1], "w"))
PY
  run "$home" check >/dev/null
  assert_equals 1 "$(notes "$home")" "even with the ledger's entry lost, Starview records the same request once"

  add_decision "$home" font-pick-d1 "2026-12-12T09:00:00Z#0" "Which font for the bridge page" starship-site
  run "$home" check >/dev/null
  assert_equals 2 "$(notes "$home")" "a re-held question is a new item"
  pass "fm-starview-bridge: a held decision makes exactly one plain note"
}

test_a_ready_pull_request_makes_one_note_with_its_url() {
  local home words url=https://github.com/example-org/example/pull/42
  home=$(new_home merge)
  turned_on "$home"
  add_merge "$home" bridge-page-b1 "$url" "Add the bridge page" example
  printf 'mate-merge\tlaptop\tlaptop-fix-f1\thttps://github.com/example-org/example/pull/43\t1797000000\n' >> "$home/calls/owner-calls"
  run "$home" check >/dev/null
  assert_equals 2 "$(notes "$home")" "a ready PR and a second mate's ready PR make one note each"
  words=$(note_words "$home" 1)
  assert_contains "$words" "A pull request is ready for your merge word." "the note says a PR is ready"
  assert_contains "$words" "Project: example." "the note names the project"
  assert_contains "$words" "Pull request: Add the bridge page, $url." "the note carries the title and full URL"
  assert_contains "$words" "Give the merge word in Starship" "the note says where to answer"
  words=$(note_words "$home" 2)
  assert_contains "$words" "second mate laptop" "a second mate's PR names the mate"
  assert_contains "$words" "https://github.com/example-org/example/pull/43" "a second mate's PR carries its URL"
  run "$home" check >/dev/null
  assert_equals 2 "$(notes "$home")" "ready PRs are never sent twice"
  pass "fm-starview-bridge: a ready pull request makes one note with its full URL"
}

test_a_merge_waits_for_its_pull_request_url() {
  local home words url=https://github.com/example-org/example/pull/44
  home=$(new_home merge-no-pr)
  turned_on "$home"
  add_merge "$home" early-ready-b1 "$url" "Ready before its URL" example
  printf 'project=/homes/x/projects/example\n' > "$home/state/early-ready-b1.meta"
  run "$home" check >/dev/null
  assert_equals 0 "$(notes "$home")" "a merge with no pull request URL recorded sends nothing yet"
  printf 'project=/homes/x/projects/example\npr=not-a-url\n' > "$home/state/early-ready-b1.meta"
  run "$home" check >/dev/null
  assert_equals 0 "$(notes "$home")" "a merge whose pr is not a full pull request URL sends nothing yet"
  printf 'project=/homes/x/projects/example\npr=%s\n' "$url" > "$home/state/early-ready-b1.meta"
  run "$home" check >/dev/null
  assert_equals 1 "$(notes "$home")" "once the URL is recorded the merge makes its note"
  words=$(note_words "$home" 1)
  assert_contains "$words" "Pull request: Ready before its URL, $url." "the note carries the full URL"
  run "$home" check >/dev/null
  assert_equals 1 "$(notes "$home")" "and it is sent only once"
  pass "fm-starview-bridge: a merge waits for its pull request URL"
}

test_at_most_five_notes_a_poll() {
  local home n
  home=$(new_home many)
  turned_on "$home"
  for n in 1 2 3 4 5 6 7; do
    add_decision "$home" "many-call-d$n" "2026-12-0${n}T10:00:00Z#0" "Question $n" starship
  done
  run "$home" check >/dev/null
  assert_equals 5 "$(notes "$home")" "a poll sends at most five notes"
  assert_contains "$(run "$home" poll)" "sent 2 note(s)" "the rest go on the next poll"
  assert_equals 7 "$(notes "$home")" "every call is sent once in the end"
  pass "fm-starview-bridge: at most five notes a poll, the rest carry over"
}

test_never_infinitary() {
  local home out
  home=$(new_home infinitary)
  turned_on "$home"
  # An installed Infinitary has its own folder and door; Starview Dev is closed.
  rm -rf "$home/support/starview-dev/local-door"
  open_starview "$home" infinitary
  add_decision "$home" door-call-d1 "2026-12-11T09:00:00Z#0" "A question" starship
  out=$(run "$home" check)
  assert_equals "" "$out" "a closed Starview is quiet"
  assert_equals 0 "$(notes "$home" infinitary)" "a note never goes to Infinitary's folder"
  assert_contains "$(run "$home" poll)" "Starview is not open; 1 note(s) wait for it" "the note waits for Starview"

  open_starview "$home" starview-dev
  out=$(DOOR_OWNER=/Applications/Infinitary.app/Contents/MacOS/Infinitary run "$home" check)
  assert_contains "$out" "starview-bridge: the program at Starview's door is not Starview (Infinitary), so nothing was sent" "a door held by Infinitary is refused"
  assert_equals 0 "$(notes "$home")" "nothing is sent through a door Infinitary holds"
  out=$(DOOR_OWNER=/usr/bin/python3 run "$home" check)
  assert_contains "$out" "is not Starview (python3)" "a door held by any other program is refused"
  out=$(DOOR_OWNER=/usr/bin/python3 run "$home" check)
  assert_equals "" "$out" "the same problem is reported only once"
  run "$home" check >/dev/null
  assert_equals 1 "$(notes "$home")" "once Starview holds its door the note goes"

  home=$(new_home infinitary-launcher)
  mkdir -p "$home/Infinitary.app/Contents/Resources/axi-bin"
  cp "$FAKES/launcher/infinitary-axi" "$home/Infinitary.app/Contents/Resources/axi-bin/"
  printf 'enabled = yes\nlauncher = %s\n' "$home/Infinitary.app/Contents/Resources/axi-bin/infinitary-axi" > "$home/config/starview-bridge"
  out=$(run "$home" test)
  assert_contains "$out" "is Infinitary's own, so nothing was sent" "a launcher inside Infinitary.app is refused"
  assert_equals 0 "$(notes "$home")" "nothing is sent with Infinitary's launcher"
  pass "fm-starview-bridge: never reaches Infinitary, only a door Starview holds"
}

test_the_sample_note_and_problems() {
  local home out
  home=$(new_home sample)
  printf 'enabled = no\nlauncher = %s\n' "$FAKES/launcher/infinitary-axi" > "$home/config/starview-bridge"
  out=$(run "$home" test) || fail "test must succeed: $out"
  assert_contains "$out" "sample note sent to Starview as ev-0001" "test sends one sample note"
  assert_contains "$out" "the bridge itself is off" "test says the bridge itself is off"
  assert_contains "$(note_words "$home" 1)" "This is a sample note" "the sample says what it is"

  printf 'enabled = yes\nlauncher = %s\n' "$FAKES/launcher/infinitary-axi" > "$home/config/starview-bridge"
  turned_on "$home"
  touch "$home/support/starview-dev/command-off"
  add_decision "$home" off-call-d1 "2026-12-11T09:00:00Z#0" "A question" starship
  out=$(run "$home" check)
  assert_contains "$out" "starview-bridge: Starview refused the note: infinitary-axi is off in Settings → Integrations." "Starview's command switched off is reported"
  assert_equals "" "$(run "$home" check)" "and reported only once"
  rm -f "$home/support/starview-dev/command-off"
  run "$home" check >/dev/null
  assert_equals 2 "$(notes "$home")" "once the command is on the note goes"

  rm -rf "$home/support/starview-dev/local-door"
  out=$(run "$home" test 2>&1) && fail "test must fail while Starview is closed"
  assert_contains "$out" "Starview is not open" "test says Starview is not open"

  printf 'enabeld = yes\n' > "$home/config/starview-bridge"
  out=$(run "$home" check)
  assert_contains "$out" "starview-bridge: config/starview-bridge line 1: unknown key enabeld" "a broken config is reported"

  printf 'enabled = yes\nlauncher = %s\n' "$FAKES/launcher/infinitary-axi" > "$home/config/starview-bridge"
  open_starview "$home" starview-dev
  touch "$home/calls/owner-calls-fail"
  out=$(run "$home" check)
  assert_contains "$out" "starview-bridge: Starship's list of what waits on you could not be read" "an unreadable list of calls is reported"
  pass "fm-starview-bridge: the sample note, and problems reported once"
}

test_one_slow_read_episode_is_reported_once() {
  local home out
  home=$(new_home slow)
  turned_on "$home"
  touch "$home/calls/owner-calls-slow"
  out=$(FM_STARVIEW_BRIDGE_CHECK_BUDGET=5 run "$home" check)
  assert_contains "$out" "starview-bridge: reading Starship's calls" "a slow read is reported"
  assert_equals "" "$(FM_STARVIEW_BRIDGE_CHECK_BUDGET=6 run "$home" check)" "the same slow read under another budget is not reported again"
  rm -f "$home/calls/owner-calls-slow"
  assert_equals "" "$(run "$home" check)" "a good check reports nothing"
  touch "$home/calls/owner-calls-slow"
  out=$(FM_STARVIEW_BRIDGE_CHECK_BUDGET=5 run "$home" check)
  assert_contains "$out" "starview-bridge: reading Starship's calls" "a new slow episode after a good check is reported again"
  pass "fm-starview-bridge: one slow-read episode is reported once"
}

test_a_poll_cut_off_by_the_backstop_reads_as_the_same_slow_read() {
  local home out
  home=$(new_home backstop)
  add_decision "$home" backstop-call-d1 "2026-12-15T09:00:00Z#0" "Pick a colour" starship
  turned_on "$home"
  touch "$home/calls/owner-calls-slow"
  out=$(FM_STARVIEW_BRIDGE_CHECK_BUDGET=5 run "$home" check)
  assert_contains "$out" "starview-bridge: reading Starship's calls" "a slow read is reported"
  rm -f "$home/calls/owner-calls-slow"
  printf '4\n' > "$home/calls/owner-calls-delay"
  printf '7\n' > "$home/calls/shapes-delay"
  assert_equals "" "$(FM_STARVIEW_BRIDGE_CHECK_BUDGET=5 run "$home" check)" "a poll the backstop cuts off is the same slow read, not a new problem"
  rm -f "$home/calls/owner-calls-delay" "$home/calls/shapes-delay"
  assert_equals "" "$(run "$home" check)" "a good check reports nothing"
  printf '4\n' > "$home/calls/owner-calls-delay"
  printf '7\n' > "$home/calls/shapes-delay"
  out=$(FM_STARVIEW_BRIDGE_CHECK_BUDGET=5 run "$home" check)
  assert_contains "$out" "starview-bridge: reading Starship's calls ran past the check's time budget" "the backstop's own episode is reported in the same words"
  pass "fm-starview-bridge: a poll cut off by the backstop reads as the same slow read"
}

test_arm_binds_the_check_and_disarm_removes_it() {
  local home out
  home=$(new_home arm)
  out=$(FM_HOME="$home" "$SUBJECT" arm 2>&1) || fail "arm must succeed: $out"
  assert_contains "$out" "armed: state/starview-bridge.check.sh" "arm names the shim"
  assert_present "$home/state/starview-bridge.check-trust" "arm binds the shim for the watcher"
  assert_contains "$(cat "$home/state/starview-bridge.check.sh")" "fm-starview-bridge.sh check" "the shim runs the check"
  out=$(FM_HOME="$home" "$SUBJECT" disarm 2>&1) || fail "disarm must succeed: $out"
  assert_absent "$home/state/starview-bridge.check.sh" "disarm removes the shim"
  assert_absent "$home/state/starview-bridge.check-trust" "disarm removes the trust binding"

  home=$(new_home arm-typo)
  printf 'enabeld = yes\n' > "$home/config/starview-bridge"
  out=$(FM_HOME="$home" "$SUBJECT" arm 2>&1) && fail "arm must refuse a config the check would fail on"
  assert_contains "$out" "unknown key enabeld" "the refused key is named"
  assert_absent "$home/state/starview-bridge.check.sh" "a refused arm leaves no shim"
  pass "fm-starview-bridge: arm binds the check, disarm removes it"
}

# ---------------------------------------------------------------- answers from Starview, end to end
#
# These cases run the bridge on the real Starship checkout ($ROOT): a real backlog
# in the scratch home, real holds through bin/fm-captain-hold.sh, the real
# owner-calls list and tap-desk shapes, and the real guarded answer. Only
# Starview is a fake, and its first mate is played by make_card: it reads the
# card id from the note, as the Inbox rule asks it to.

ANSWER_HOME=''

# new_answer_home <name>: a scratch home with a real empty backlog, the
# bridge and its answers switched on, and Starview Dev open.
new_answer_home() {
  ANSWER_HOME="$TMP_ROOT/$1"
  mkdir -p "$ANSWER_HOME/data" "$ANSWER_HOME/state" "$ANSWER_HOME/config" "$ANSWER_HOME/support"
  fm_test_tasks_toml "$ANSWER_HOME/.tasks.toml"
  printf '## In flight\n\n## Queued\n\n## Done\n' > "$ANSWER_HOME/data/backlog.md"
  printf 'enabled = yes\nanswers = yes\nlauncher = %s\n' "$FAKES/launcher/infinitary-axi" > "$ANSWER_HOME/config/starview-bridge"
  open_starview "$ANSWER_HOME" starview-dev
}

home_env() {
  env FM_HOME="$ANSWER_HOME" FM_ROOT_OVERRIDE="$ROOT" FM_STATE_OVERRIDE="$ANSWER_HOME/state" \
    FM_DATA_OVERRIDE="$ANSWER_HOME/data" FM_CONFIG_OVERRIDE="$ANSWER_HOME/config" "$@"
}

bridge() {  # <args...>: the subject on the real Starship checkout (or $BRIDGE_ROOT)
  home_env FM_STARVIEW_BRIDGE_ROOT="${BRIDGE_ROOT:-$ROOT}" FM_STARVIEW_BRIDGE_APP_SUPPORT="$ANSWER_HOME/support" \
    FM_STARVIEW_BRIDGE_DOOR_OWNER="$STARVIEW_OWNER" FM_STARVIEW_BRIDGE_NOW="$NOW" "$SUBJECT" "$@"
}

hold() { home_env "$ROOT/bin/fm-captain-hold.sh" "$@"; }
tasks() { home_env "$ROOT/bin/fm-tasks-axi.sh" "$@"; }
task_full() { tasks show "$1" --full; }
task_state() { task_full "$1" | sed -n 's/^  state: //p' | head -1; }
# How many answers the task's resolution records hold.
answers_recorded() { task_full "$1" | grep -o 'Resolution recorded by fm-captain-hold' | grep -c . || true; }
past_reads() { grep -c . "$ANSWER_HOME/support/starview-dev/past-reads.log" 2>/dev/null || printf '0\n'; }
answer_note() { note_words "$ANSWER_HOME" "$1"; }

# make_card <n> [title]: Starview's first mate makes note <n>'s card, with the
# card id the note asks for, and prints that card's id.
make_card() {
  local words id
  words=$(answer_note "$1")
  id=$(printf '%s\n' "$words" | sed -n 's/.*Card id: \(starship-[0-9a-f]*\)\..*/\1/p')
  [ -n "$id" ] || fail "note $1 asks for no card id: $words"
  open_card "card-fm-$id" "${2:-A decision from Starship}"
  printf 'card-fm-%s\n' "$id"
}

open_card() {  # <card-id> <title>
  python3 - "$ANSWER_HOME/support/starview-dev/cards/open.json" "$1" "$2" <<'PY'
import json, os, sys
path, cid, title = sys.argv[1:]
os.makedirs(os.path.dirname(path), exist_ok=True)
cards = json.load(open(path)) if os.path.exists(path) else []
cards.append({"id": cid, "title": title})
json.dump(cards, open(path, "w"))
PY
}

# press <card-id> <action-id> <label> [answers-json] [how] [by] [messages-json]:
# the card ends (by the captain unless another chooser is named); it leaves
# the open list and Starview keeps its past record, with the card's thread.
press() {
  python3 - "$ANSWER_HOME/support/starview-dev/cards" "$1" "$2" "$3" "${4:-[]}" "${5:-chose}" "${6:-captain}" "${7:-[]}" "$NOW" <<'PY'
import json, os, sys
folder, cid, action, label, answers, how, by, messages, now = sys.argv[1:]
path = os.path.join(folder, "open.json")
cards = [c for c in json.load(open(path)) if c["id"] != cid] if os.path.exists(path) else []
json.dump(cards, open(path, "w"))
os.makedirs(os.path.join(folder, "past"), exist_ok=True)
ending = {"how": how, "at": int(now) * 1000, "by": by}
if how == "chose":
    ending.update({"actionId": action, "label": label})
past = {"id": cid, "author": "firstmate", "title": "A decision from Starship", "meta": "", "body": "<p>x</p>",
        "actions": [], "ending": ending, "answers": json.loads(answers), "messages": json.loads(messages)}
json.dump(past, open(os.path.join(folder, "past", cid + ".json"), "w"))
PY
}

skip_answers_unless_runtime() {
  command -v node >/dev/null 2>&1 && command -v tasks-axi >/dev/null 2>&1 && return 0
  printf 'skip: fm-starview-bridge answers need node and tasks-axi\n'
  return 1
}

test_answers_off_keeps_notes_one_way() {
  local home out
  home=$(new_home one-way)
  turned_on "$home"
  add_decision "$home" one-way-d1 "2026-12-11T09:00:00Z#0" "A question" starship
  run "$home" check >/dev/null
  assert_contains "$(note_words "$home" 1)" "Answer it in Starship" "with answers off a decision's note stays one-way"
  assert_not_contains "$(note_words "$home" 1)" "Card id:" "with answers off no choice card is asked for"
  assert_no_grep '"card"' "$home/state/starview-bridge/sent.json" "with answers off no card is looked for"
  assert_contains "$(run "$home" status)" "answers: no" "status says answers are off"
  printf 'enabled = yes\nanswers = maybe\nlauncher = %s\n' "$FAKES/launcher/infinitary-axi" > "$home/config/starview-bridge"
  out=$(run "$home" check)
  assert_contains "$out" "starview-bridge: config/starview-bridge: answers must be yes or no, not maybe" "answers takes exactly yes or no"
  pass "fm-starview-bridge: with answers off the bridge stays one-way"
}

test_a_choice_card_waits_until_its_task_can_be_read() {
  local home
  home=$(new_home unread-task)
  printf 'answers = yes\n' >> "$home/config/starview-bridge"
  turned_on "$home"
  add_decision "$home" unread-d1 "2026-12-11T09:00:00Z#0" "A question" starship
  mv "$home/calls/unread-d1.show" "$home/calls/unread-d1.hidden"
  run "$home" check >/dev/null
  assert_equals 0 "$(notes "$home")" "no choice card is asked for while its task cannot be read"
  mv "$home/calls/unread-d1.hidden" "$home/calls/unread-d1.show"
  run "$home" check >/dev/null
  assert_equals 1 "$(notes "$home")" "once its task can be read the note goes"
  assert_contains "$(note_words "$home" 1)" "Card id: starship-" "and it asks for the choice card"
  pass "fm-starview-bridge: a choice card waits until its task can be read"
}

test_a_budget_too_short_for_answers_is_reported() {
  local home out
  home=$(new_home short-budget)
  printf 'answers = yes\n' >> "$home/config/starview-bridge"
  turned_on "$home"
  add_decision "$home" short-d1 "2026-12-11T09:00:00Z#0" "A question" starship
  out=$(FM_STARVIEW_BRIDGE_CHECK_BUDGET=18 run "$home" check)
  assert_contains "$out" "starview-bridge: a budget of 18s is too short to read answers from Starview" "a budget that can never read an answer is reported"
  assert_equals 1 "$(notes "$home")" "new notes still go"
  assert_equals "" "$(FM_STARVIEW_BRIDGE_CHECK_BUDGET=18 run "$home" check)" "and it is reported once"
  assert_equals "" "$(FM_STARVIEW_BRIDGE_CHECK_BUDGET=19 run "$home" check)" "a budget of 19 seconds reads answers"
  pass "fm-starview-bridge: a budget too short for answers is reported"
}

test_a_choice_on_a_starview_card_is_recorded_once() {
  local out card words
  new_answer_home answer-once
  bridge check >/dev/null
  hold hold pick-route --title "Choose the route" \
    --reason "Choose: route north; OR route south. Recommendation: route north. Private: the budget is EUR 9,000." \
    --repo sample >/dev/null || fail "could not hold the decision"
  out=$(bridge check)
  assert_equals "" "$out" "sending the decision's note prints nothing"
  words=$(answer_note 1)
  assert_contains "$words" "Decision: Choose the route." "the note carries the decision's title"
  assert_contains "$words" "Choices: 1. route north; 2. route south; or Keep open." "the note carries the decision's real answers"
  assert_contains "$words" "Starship records your choice and acts on it" "the note says Starship records and acts"
  assert_not_contains "$words" "EUR" "nothing else from the decision's reason travels"
  card=$(make_card 1)

  out=$(bridge check)
  assert_equals "" "$out" "an open card has no answer yet"
  assert_equals 0 "$(past_reads)" "an open card is not read as closed"
  hold open pick-route >/dev/null || fail "the decision must still wait while its card is open"

  press "$card" option-2 "route south" '[{"name":"anything_else","values":[],"changed":true,"written":"south has the better view"}]'
  out=$(bridge check)
  assert_contains "$out" 'starview-bridge: answers from Starview: pick-route answered "route south" (with a note)' "the check wakes firstmate with the answer"
  assert_equals "done" "$(task_state pick-route)" "the answer closes the decision in Starship"
  assert_contains "$(task_full pick-route)" "Chosen option: route south" "Starship records the chosen option"
  assert_contains "$(task_full pick-route)" "Note: south has the better view" "the captain's words go with it as a note"
  assert_contains "$(task_full pick-route)" "Answered by the owner on a Starview card ($card" "the record says it came from Starview"
  assert_equals 1 "$(answers_recorded pick-route)" "the answer is recorded once"

  out=$(bridge check)
  assert_equals "" "$out" "reading again wakes no one"
  out=$(bridge poll)
  assert_equals 1 "$(answers_recorded pick-route)" "reading again records no second answer"
  assert_equals 1 "$(past_reads)" "a card already read is never read again"
  assert_contains "$(bridge status)" "choice cards: 1 asked for, 1 read back" "status counts the cards read back"
  pass "fm-starview-bridge: a choice on a Starview card is recorded once in Starship"
}

test_an_answer_given_in_starship_first_wins() {
  local out card
  new_answer_home starship-first
  bridge check >/dev/null
  hold hold plain-q --title "Should we do the thing" --reason "Should we do the thing?" --repo sample >/dev/null \
    || fail "could not hold the decision"
  bridge check >/dev/null
  assert_contains "$(answer_note 1)" "Choices: 1. Accept; or Keep open." "a decision with no recorded options offers Accept and Keep open"
  card=$(make_card 1)
  printf 'Not now; ask again in spring.\n' > "$ANSWER_HOME/decision.txt"
  hold answer plain-q --decision-file "$ANSWER_HOME/decision.txt" >/dev/null || fail "the answer in Starship must land"
  press "$card" accept Accept
  out=$(bridge check)
  assert_contains "$out" 'plain-q ignored "Accept" (it no longer waits on you in Starship with the question the card showed: answered there, closed, or asked again)' "the later Starview answer is reported as ignored"
  assert_equals 1 "$(answers_recorded plain-q)" "only Starship's own answer is recorded"
  assert_not_contains "$(task_full plain-q)" "Starview card" "nothing from Starview is recorded"
  assert_equals "" "$(bridge check)" "the ignored answer is reported once"
  pass "fm-starview-bridge: an answer given in Starship first wins, the Starview one is ignored"
}

test_own_words_keep_open_and_a_changed_question() {
  local out card
  new_answer_home words-keep
  bridge check >/dev/null
  hold hold words-q --title "Name the album" --reason "What should the album be called?" --repo sample >/dev/null
  hold hold keep-q --title "Pick a date" --reason "Choose: Friday; OR Monday." --repo sample >/dev/null
  hold hold moved-q --title "Pick a venue" --reason "Choose: the hall; OR the park." --repo sample >/dev/null
  bridge check >/dev/null
  assert_equals 3 "$(notes "$ANSWER_HOME")" "three decisions make three choice notes"

  card=$(make_card 1)
  press "$card" answer Send '[{"name":"answer","values":[],"changed":true,"written":"Call it Night Train"}]'
  card=$(make_card 2)
  press "$card" keep-open "Keep open"
  card=$(make_card 3)
  hold hold moved-q --reason "Choose: the hall; OR the park; OR the boat." >/dev/null
  press "$card" option-1 "the hall"
  # A check records the answers its time allows; the rest come at the next.
  out=$(bridge check; bridge check; bridge check)
  assert_contains "$out" "words-q answered in your own words" "words alone are the captain's own answer"
  assert_contains "$out" "keep-q kept open" "keep open is reported"
  assert_contains "$out" 'moved-q ignored "the hall" (it no longer waits on you in Starship with the question the card showed: answered there, closed, or asked again)' "a changed question ignores the old card's answer"
  assert_equals 3 "$(printf '%s\n' "$out" | grep -c '^starview-bridge: answers from Starview: ')" "each answer wakes firstmate once, with its own line"
  assert_contains "$(task_full words-q)" "The owner's own answer: Call it Night Train" "the captain's own words are recorded as the answer"
  assert_equals "done" "$(task_state words-q)" "the own-words answer closes the decision"
  hold open keep-q >/dev/null || fail "keep open leaves the decision held in Starship"
  assert_equals 0 "$(answers_recorded keep-q)" "keep open records no answer"
  hold open moved-q >/dev/null || fail "the changed question still waits"
  assert_equals 0 "$(answers_recorded moved-q)" "the old card's answer is not recorded"
  assert_contains "$(answer_note 4)" "Choices: 1. the hall; 2. the park; 3. the boat; or Keep open." "the re-held question gets a new card"
  pass "fm-starview-bridge: own words, keep open, and a changed question"
}

test_held_work_resumes_and_a_refusal_is_retried() {
  local out card
  new_answer_home work-item
  bridge check >/dev/null
  tasks add build-it "Build the widget" --kind ship --repo sample >/dev/null
  hold hold build-it --reason "Choose: build it now; OR wait." >/dev/null || fail "could not hold the work item"
  bridge check >/dev/null
  card=$(make_card 1 "Build the widget")
  bridge check >/dev/null
  press "$card" option-1 "build it now"
  : > "$ANSWER_HOME/state/.afk"
  out=$(bridge check)
  assert_contains "$out" "starview-bridge: Starship refused the Starview answer to build-it: " "a refused answer is reported"
  hold open build-it >/dev/null || fail "a refused answer leaves the work item held"
  assert_equals "" "$(bridge check)" "and reported only once"
  rm -f "$ANSWER_HOME/state/.afk"
  out=$(bridge check)
  assert_contains "$out" 'build-it answered, its work resumes "build it now"' "once allowed, the answer lands and the work resumes"
  hold open build-it >/dev/null && fail "the work item must no longer be held"
  assert_equals 1 "$(answers_recorded build-it)" "the retried answer is recorded once"
  pass "fm-starview-bridge: held work resumes, and a refused answer is tried again"
}

# slow_answer_root <dir>: a Starship checkout like $ROOT whose captain-hold
# answer lands but does not return for a long time.
slow_answer_root() {
  local f
  mkdir -p "$1/bin"
  for f in "$ROOT"/*; do
    [ "$(basename "$f")" = bin ] || ln -sfn "$f" "$1/$(basename "$f")"
  done
  for f in "$ROOT"/bin/*; do
    ln -sfn "$f" "$1/bin/$(basename "$f")"
  done
  rm -f "$1/bin/fm-captain-hold.sh"
  # shellcheck disable=SC2016 # The stand-in's own "$1" and "$@" expand when it runs.
  printf '#!/usr/bin/env bash\nif [ "$1" = answer ]; then %q "$@"; sleep 40 >/dev/null 2>&1; exit 0; fi\nexec %q "$@"\n' \
    "$ROOT/bin/fm-captain-hold.sh" "$ROOT/bin/fm-captain-hold.sh" > "$1/bin/fm-captain-hold.sh"
  chmod +x "$1/bin/fm-captain-hold.sh"
}

test_an_unconfirmed_answer_asks_firstmate_to_check() {
  local out card
  new_answer_home unconfirmed
  bridge check >/dev/null
  hold hold slow-q --title "Pick a path" --reason "Choose: left; OR right." --repo sample >/dev/null
  bridge check >/dev/null
  card=$(make_card 1)
  press "$card" option-2 right
  slow_answer_root "$ANSWER_HOME/root"
  out=$(BRIDGE_ROOT="$ANSWER_HOME/root" bridge check)
  assert_contains "$out" 'starview-bridge: answers from Starview: slow-q sent "right" (Starship did not confirm the answer within ' "an unconfirmed answer wakes firstmate to check it"
  assert_contains "$out" "s; check whether slow-q was answered)" "its line asks firstmate to check the task"
  assert_not_contains "$out" "ran past the check's time budget" "an unconfirmed answer is not a problem of the poll"
  assert_equals "done" "$(task_state slow-q)" "the answer did land in Starship"
  assert_equals "" "$(bridge check)" "it is reported once, never as ignored later"
  assert_equals 1 "$(answers_recorded slow-q)" "it is recorded once"
  pass "fm-starview-bridge: an answer Starship does not confirm in time asks firstmate to check it"
}

test_a_slow_card_read_leaves_the_card_for_the_next_check() {
  local out card slow n
  new_answer_home slow-read
  bridge check >/dev/null
  hold hold a-late --title "Pick a coat" --reason "Choose: wool; OR linen." --repo sample >/dev/null
  hold hold b-next --title "Pick a hat" --reason "Choose: cap; OR beret." --repo sample >/dev/null
  hold hold c-open --title "Pick a scarf" --reason "Choose: red; OR grey." --repo sample >/dev/null
  bridge check >/dev/null
  slow=$(make_card 1)
  press "$slow" option-1 wool
  card=$(make_card 2)
  press "$card" option-2 beret
  make_card 3 >/dev/null
  printf '%s\n' "$slow" > "$ANSWER_HOME/support/starview-dev/past-slow"
  # With 19 seconds, the time for answers ends 13 seconds in, so a card's read
  # gets about 4 seconds and the coat card's 9 second read runs out of time.
  out=$(FM_STARVIEW_BRIDGE_CHECK_BUDGET=19 bridge check)
  assert_equals "" "$out" "a card read that runs out of time records and reports nothing"
  hold open a-late >/dev/null || fail "the slow card's decision still waits in Starship"
  out=$(FM_STARVIEW_BRIDGE_CHECK_BUDGET=19 bridge check)
  assert_contains "$out" 'b-next answered "beret"' "the slow card does not block the card behind it"
  # The hat card's read succeeded, so the count started again; the coat card's
  # reads keep running out of time and the third is reported, once.
  out=$(FM_STARVIEW_BRIDGE_CHECK_BUDGET=19 bridge check)
  assert_equals "" "$out" "a card read that succeeded started the count again"
  for n in 1 2 3; do
    out="$out
$(FM_STARVIEW_BRIDGE_CHECK_BUDGET=19 bridge check)"
  done
  assert_equals 1 "$(printf '%s\n' "$out" | grep -c '^starview-bridge: Starview ran out of time reading its cards 3 times since a card')" \
    "three card reads that run out of time are reported once"
  assert_equals 0 "$(answers_recorded a-late)" "nothing is answered while its read runs out of time"
  rm -f "$ANSWER_HOME/support/starview-dev/past-slow"
  assert_contains "$(bridge check)" 'a-late answered "wool"' "once Starview reads it in time the answer is recorded"

  # The scarf card stays open, so each poll lists the cards but reads no card.
  # A card list that runs out of its 20 second limit counts; one that succeeds
  # does not start the count again. These run as polls by hand, which have no
  # outer timer.
  : > "$ANSWER_HOME/support/starview-dev/list-slow"
  for n in 1 2; do
    assert_not_contains "$(bridge poll)" "ran out of time" "card list timeout $n of a run is not reported"
  done
  rm -f "$ANSWER_HOME/support/starview-dev/list-slow"
  assert_not_contains "$(bridge poll)" "ran out of time" "a card list read in time reports nothing"
  : > "$ANSWER_HOME/support/starview-dev/list-slow"
  assert_contains "$(bridge poll)" "starview-bridge: Starview ran out of time reading its cards 3 times since a card's record was last read" "a good card list does not start the count again, so the third timeout is reported"
  rm -f "$ANSWER_HOME/support/starview-dev/list-slow"
  hold open c-open >/dev/null || fail "the open card's decision still waits in Starship"
  pass "fm-starview-bridge: a slow card read waits, never blocks the others, and is reported the third time"
}

test_a_refused_card_read_never_stops_new_notes() {
  local out
  new_answer_home read-refused
  bridge check >/dev/null
  hold hold first-q --title "Pick a cup" --reason "Choose: tea; OR coffee." --repo sample >/dev/null
  bridge check >/dev/null
  : > "$ANSWER_HOME/support/starview-dev/past-off"
  hold hold second-q --title "Pick a plate" --reason "Choose: round; OR square." --repo sample >/dev/null
  out=$(bridge check)
  assert_contains "$out" "starview-bridge: Starview refused a closed card: inf:cards:past is not open to infinitary-axi" "a refused card read is reported"
  assert_equals 2 "$(notes "$ANSWER_HOME")" "the new decision's note is still sent"
  assert_contains "$(answer_note 2)" "Decision: Pick a plate." "the note sent is the new decision's"
  assert_equals "" "$(bridge check)" "the refused read is reported once"
  pass "fm-starview-bridge: a refused card read never stops new notes"
}

test_only_the_captains_own_choice_counts() {
  local out card
  new_answer_home not-captain
  bridge check >/dev/null
  hold hold mate-q --title "Pick a road" --reason "Choose: the coast; OR the hills." --repo sample >/dev/null
  hold hold frame-q --title "Pick a song" --reason "Choose: the first; OR the second." --repo sample >/dev/null
  hold hold reply-q --title "Name the boat" --reason "What should the boat be called?" --repo sample >/dev/null
  bridge check >/dev/null
  card=$(make_card 1)
  press "$card" option-1 "the coast" '[]' chose firstmate
  card=$(make_card 2)
  press "$card" option-2 "the second" '[]' chose frame
  card=$(make_card 3)
  # The first mate marks the captain's reply as settling the card; the reply is in its thread.
  press "$card" settled-by-reply "Settled by your reply" '[]' chose firstmate \
    '[{"id":1,"cardId":"x","who":"captain","text":"Call it Sea Glass","at":1},{"id":2,"cardId":"x","who":"firstmate","text":"Noted, Sea Glass it is.","at":2}]'
  out=$(bridge check)
  assert_contains "$out" "mate-q ignored (Starview's first mate chose on the card, not you)" "the first mate's choice is not the captain's"
  assert_contains "$out" "frame-q ignored (the card's own script chose on the card, not you)" "the card's own script's choice is not the captain's"
  assert_contains "$out" "reply-q answered in your own words" "a card settled by the captain's reply is answered"
  assert_equals 3 "$(printf '%s\n' "$out" | grep -c '^starview-bridge: answers from Starview: ')" "each answer wakes firstmate with its own line"
  hold open mate-q >/dev/null || fail "the first mate's choice leaves the decision held"
  hold open frame-q >/dev/null || fail "the script's choice leaves the decision held"
  assert_equals 0 "$(answers_recorded mate-q)" "nothing is recorded for the first mate's choice"
  assert_equals 0 "$(answers_recorded frame-q)" "nothing is recorded for the script's choice"
  assert_contains "$(task_full reply-q)" "The owner's own answer: Call it Sea Glass" "the captain's reply is recorded as the answer"
  assert_not_contains "$(task_full reply-q)" "Noted" "the first mate's line is not the captain's answer"
  pass "fm-starview-bridge: only the captain's own choice counts"
}

test_only_the_card_with_the_asked_for_id_is_read() {
  local out card
  new_answer_home exact-id
  bridge check >/dev/null
  hold hold id-q --title "Pick a lamp" --reason "Choose: brass; OR steel." --repo sample >/dev/null
  bridge check >/dev/null
  card=$(answer_note 1 | sed -n 's/.*Card id: \(starship-[0-9a-f]*\)\..*/\1/p')
  open_card card-fm-lamp-call "Pick a lamp [$card]"
  open_card card-fm-lamp-other "Lamp, again [$card]"
  press card-fm-lamp-other option-1 brass
  out=$(bridge check)
  assert_equals "" "$out" "a card with another id is never read as the answer, open or closed"
  press card-fm-lamp-call option-2 steel
  assert_equals "" "$(bridge check)" "not even once it closes"
  assert_no_grep "card-fm-lamp-" "$ANSWER_HOME/support/starview-dev/past-reads.log" "only the asked-for card id is read"
  hold open id-q >/dev/null || fail "the decision still waits in Starship"
  assert_equals 0 "$(answers_recorded id-q)" "nothing is recorded"
  card=$(make_card 1)
  press "$card" option-1 brass
  assert_contains "$(bridge check)" 'id-q answered "brass"' "the card with the asked-for id is the answer"
  pass "fm-starview-bridge: only the card with the asked-for id is read"
}

test_cards_never_made_do_not_starve_newer_ones() {
  local n card old out reads
  new_answer_home never-made
  bridge check >/dev/null
  hold hold old-q --title "The oldest one" --reason "Choose: yes; OR no." --repo sample >/dev/null
  bridge check >/dev/null
  old=$(make_card 1)
  for n in 1 2 3 4 5 6 7 8 9 10; do
    hold hold "aa-q$n" --title "Open question $n" --reason "Choose: yes; OR no." --repo sample >/dev/null
  done
  bridge check >/dev/null
  bridge check >/dev/null
  # A minute later, one more decision, whose card Starview does make.
  hold hold zz-q --title "The one with a card" --reason "Choose: yes; OR no." --repo sample >/dev/null
  NOW=$((NOW + 60)) bridge check >/dev/null
  assert_equals 12 "$(notes "$ANSWER_HOME")" "twelve decisions make twelve notes"
  card=$(make_card 12)
  press "$card" option-1 yes
  press "$old" option-2 no
  : > "$ANSWER_HOME/support/starview-dev/past-reads.log"
  out=$(bridge check)
  reads=$(past_reads)
  [ "$reads" -le 8 ] || fail "one check reads at most eight cards, not $reads"
  out="$out
$(bridge check)"
  assert_contains "$out" 'zz-q answered "yes"' "older cards never made do not block a newer card's answer"
  assert_contains "$out" 'old-q answered "no"' "newer cards never made do not block an older card's answer"
  pass "fm-starview-bridge: cards never made do not starve newer ones"
}

test_starview_closed_leaves_the_decision_waiting() {
  local out card
  new_answer_home closed
  bridge check >/dev/null
  hold hold closed-q --title "Pick a colour" --reason "Choose: red; OR blue." --repo sample >/dev/null
  bridge check >/dev/null
  card=$(make_card 1)
  press "$card" option-1 red
  rm -rf "$ANSWER_HOME/support/starview-dev/local-door"
  out=$(bridge check)
  assert_equals "" "$out" "with Starview closed nothing is read or reported"
  assert_equals 0 "$(past_reads)" "with Starview closed no card is read"
  hold open closed-q >/dev/null || fail "with Starview closed the decision waits in Starship"
  open_starview "$ANSWER_HOME" starview-dev
  assert_contains "$(bridge check)" 'closed-q answered "red"' "once Starview is open the answer is read"

  hold hold gone-q --title "Pick a size" --reason "Choose: small; OR large." --repo sample >/dev/null
  bridge check >/dev/null
  card=$(make_card 2)
  press "$card" app-decline Decline
  assert_contains "$(bridge check)" "gone-q ignored (you declined the card in Starview)" "a declined card records nothing"
  hold open gone-q >/dev/null || fail "a declined card leaves the decision waiting"
  pass "fm-starview-bridge: with Starview closed or a card declined, the decision waits in Starship"
}

test_help_and_usage
test_off_by_default_and_the_switch_stops_it
test_turning_on_notes_what_already_waits
test_enabled_is_exactly_yes_or_no
test_a_decision_makes_exactly_one_plain_note
test_a_ready_pull_request_makes_one_note_with_its_url
test_a_merge_waits_for_its_pull_request_url
test_at_most_five_notes_a_poll
test_never_infinitary
test_the_sample_note_and_problems
test_one_slow_read_episode_is_reported_once
test_a_poll_cut_off_by_the_backstop_reads_as_the_same_slow_read
test_arm_binds_the_check_and_disarm_removes_it
test_answers_off_keeps_notes_one_way
test_a_choice_card_waits_until_its_task_can_be_read
test_a_budget_too_short_for_answers_is_reported
if skip_answers_unless_runtime; then
  test_a_choice_on_a_starview_card_is_recorded_once
  test_an_answer_given_in_starship_first_wins
  test_own_words_keep_open_and_a_changed_question
  test_held_work_resumes_and_a_refusal_is_retried
  test_only_the_captains_own_choice_counts
  test_only_the_card_with_the_asked_for_id_is_read
  test_cards_never_made_do_not_starve_newer_ones
  test_an_unconfirmed_answer_asks_firstmate_to_check
  test_a_refused_card_read_never_stops_new_notes
  test_a_slow_card_read_leaves_the_card_for_the_next_check
  test_starview_closed_leaves_the_decision_waiting
fi
