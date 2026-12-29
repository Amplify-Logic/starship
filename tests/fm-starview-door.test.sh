#!/usr/bin/env bash
# Behavior tests for bin/fm-starview-door.sh, the Starview door: a small MCP
# server Starview starts from Settings, Integrations, MCP server, that offers
# Starview's first mate three actions on this Starship home: glance, tell and
# replies.
#
# Every case drives the real server over standard input and output, through
# its wrapper, the way Starview does: one JSON-RPC message per line in, one
# answer per line out. Glance reads the real bin/fm-factory.py --screen of the
# Starship checkout, fed a fixture fleet through its FM_FACTORY_SNAPSHOT seam;
# tell and replies use the real bin/fm-inbox.sh in a throwaway home.
# No case reaches a real home, a real backlog or a running Starview.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

SUBJECT="$ROOT/bin/fm-starview-door.sh"
INBOX="$ROOT/bin/fm-inbox.sh"
TMP_ROOT=$(fm_test_tmproot fm-starview-door)
BINDIR="$TMP_ROOT/bin"
mkdir -p "$BINDIR"
export FM_FACTORY_PEEK='' FM_FACTORY_PR_BODY='' FM_FACTORY_PR_MERGED='' FM_FACTORY_MIC='' FM_FACTORY_LOADAVG=0

# The fleet's stand-ins, as tests/fm-factory.test.sh
# sets them: a backlog read from the fixture snapshot, each task's state line
# from it, and each held decision's tap card from the home's shapes.json.
fm_install_markdown_tasks_axi "$TMP_ROOT/axibin"
export PATH="$TMP_ROOT/axibin:$PATH"
cat > "$BINDIR/crew-state" <<'SH'
#!/usr/bin/env bash
[ ! -e "$FM_HOME/slow" ] || sleep 4
exec python3 -c '
import json, sys
for task in json.load(open(sys.argv[1])).get("tasks") or []:
    if task.get("id") == sys.argv[2]:
        print((task.get("current_state") or {}).get("raw") or "state: unknown · source: none · no reading")
        sys.exit(0)
sys.exit(1)
' "$FM_FACTORY_SNAPSHOT" "$1"
SH
cat > "$BINDIR/shapes" <<'SH'
#!/usr/bin/env bash
cat "$FM_HOME/shapes.json"
SH
chmod +x "$BINDIR/crew-state" "$BINDIR/shapes"
export FM_FLEET_STATE_READER="$BINDIR/crew-state" FM_FLEET_STATE_NO_CACHE=1 FM_FACTORY_SHAPES="$BINDIR/shapes"

# new_home <name>: a throwaway Starship home. Away mode is on so a new note
# rings no primary's pane; the note and its wake are still written.
new_home() {
  local home="$TMP_ROOT/$1"
  mkdir -p "$home/state" "$home/data"
  : > "$home/state/.afk"
  printf '%s\n' "$home"
}

# write_fleet <home>: two factories' work. The shop lives in Starship; the
# garden journal is recorded as living in Starview, so the glance leaves it
# out. Every held decision's reason, options and recommendation carry the
# word PRIVATE, which the glance must never show.
write_fleet() {
  cat > "$1/data/projects.md" <<'MD'
- sample-shop [no-mistakes label=Shop] - an online shop for handmade cups (added 2026-11-01)
- garden-journal [direct-PR label=Garden] - a phone journal for a vegetable garden; lives in Starview since 2026-12-16 (added 2026-11-02)
MD
  python3 - "$1" <<'PY'
import json, os, sys, time
home = sys.argv[1]
now = int(time.time())
state = os.path.join(home, "state")
# Held a day ago and read an hour ago, so the calls are still live calls
# whatever day the suite runs on.
HELD = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(now - 86400))
GENERATED = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(now - 3600))

def task(tid, project, title_words="harness busy (claude-hook)"):
    meta = os.path.join(state, tid + ".meta")
    open(meta, "w").write("kind=ship\nmode=no-mistakes\nyolo=off\nspawn_gen=s%d.1.1\n" % (now - 1800))
    status = os.path.join(state, tid + ".status")
    open(status, "w").write("working [at=%d]: set up\n" % (now - 3000))
    open(os.path.join(state, tid + ".busy-state"), "w").write(
        "v1 gen=g1 seq=2 state=busy source=claude-hook event=user-prompt-submit ts=%d\n" % (now - 60))
    return {"id": tid, "kind": "ship", "project": "/projects/" + project,
            "current_state": {"state": "working", "source": "pane", "detail": title_words,
                              "raw": "state: working · source: pane · %s" % title_words},
            "paths": {"meta": {"path": meta}, "status_log": {"path": status}},
            "hints": {"open_decisions": []}, "pr": {"url": None}}

def row(rid, title, repo, st="in_flight", **extra):
    base = {"id": rid, "title": title, "repo": repo, "state": st, "structured": True, "kind": "ship",
            "captain_actionable": False, "hold_kind": None, "hold_bucket": None, "hold_reason": None,
            "hold_set": None, "hold_until": None, "unresolved_blocker_ids": [], "since": "2026-11-13",
            "completion": {"verb": None, "date": None}, "pr_url": None}
    base.update(extra)
    return base

def held(rid, title, repo):
    return row(rid, title, repo, "queued", kind="captain", captain_actionable=True, hold_kind="captain",
               hold_bucket="live", hold_set=HELD,
               hold_reason="PRIVATE reason: the salary is EUR 70,000")

tasks = [task("shop-search", "sample-shop"), task("garden-chart", "garden-journal")]
rows = [row("shop-search", "Search that forgives typos", "sample-shop"),
        row("garden-chart", "Harvest chart", "garden-journal"),
        held("garden-water", "Water the beans when", "garden-journal")]
decisions = [{"id": "garden-water", "identity": HELD + "#0", "title": "Water the beans when",
              "question": "PRIVATE question", "options": ["PRIVATE option"], "recommended_option": "",
              "recommendation": "PRIVATE recommendation", "held_since": HELD}]
# Seven calls on the shop, so the glance shows five of them.
for n in range(1, 8):
    rid = "shop-call-%d" % n
    rows.append(held(rid, "Shop question number %d" % n, "sample-shop"))
    decisions.append({"id": rid, "identity": HELD + "#0", "title": "Shop question number %d" % n,
                      "question": "PRIVATE question %d" % n, "options": ["PRIVATE option A", "PRIVATE option B"],
                      "recommended_option": "PRIVATE option A", "recommendation": "PRIVATE recommendation",
                      "held_since": HELD})
json.dump({"schema": "fm-tap-shapes.v1", "not_shown": [], "decisions": decisions},
          open(os.path.join(home, "shapes.json"), "w"))
json.dump({"schema": "fm-fleet-snapshot.v1", "generated": GENERATED, "tasks": tasks,
           "backlog": {"records": rows}}, open(os.path.join(home, "snapshot.json"), "w"))
PY
}

# door <home> <message>...: start the door for <home>, send each message as
# one line, close its input and print every answer line.
door() {
  local home=$1
  shift
  printf '%s\n' "$@" | env FM_FACTORY_SNAPSHOT="$home/snapshot.json" FM_TEST_AXI_BACKLOG="$home/snapshot.json" \
    "$SUBJECT" --home "$home"
}

INIT='{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"test","version":"1"}}}'
READY='{"jsonrpc":"2.0","method":"notifications/initialized"}'

# call <id> <tool> <arguments-json>: one tools/call message.
call() {
  jq -cn --argjson id "$1" --arg name "$2" --argjson args "$3" \
    '{jsonrpc: "2.0", id: $id, method: "tools/call", params: {name: $name, arguments: $args}}'
}

# answer <answers> <id>: the answer with that id.
answer() {
  printf '%s\n' "$1" | jq -c --argjson id "$2" 'select(.id == $id)'
}

# text_of <answers> <id>: the text of that tool call's answer.
text_of() {
  answer "$1" "$2" | jq -r '.result.content[0].text'
}

notes_in() {  # <home>
  find "$1/state/inbox" -maxdepth 2 -name '*.note' 2>/dev/null | grep -c . || true
}

test_a_starview_client_finds_exactly_three_actions() {
  local home out list
  home=$(new_home listing)
  out=$(door "$home" \
    '{"jsonrpc":"2.0","id":0,"method":"server/discover","params":{}}' \
    "$INIT" "$READY" \
    '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}' \
    '{"jsonrpc":"2.0","id":3,"method":"ping"}')
  assert_equals "-32601" "$(answer "$out" 0 | jq -r '.error.code')" \
    "the modern era's probe is answered as unknown, so Starview speaks the 2025 era"
  assert_equals "2025-11-25" "$(answer "$out" 1 | jq -r '.result.protocolVersion')" "the door speaks the client's version"
  assert_equals "true" "$(answer "$out" 1 | jq -r '.result.capabilities.tools != null')" "the door offers tools"
  list=$(answer "$out" 2)
  assert_equals "glance replies tell" "$(printf '%s' "$list" | jq -r '[.result.tools[].name] | sort | join(" ")')" \
    "exactly three actions are listed"
  assert_equals "true" "$(printf '%s' "$list" | jq -r '.result.tools[] | select(.name == "glance") | .annotations.readOnlyHint')" \
    "glance is marked read-only"
  assert_equals "true" "$(printf '%s' "$list" | jq -r '.result.tools[] | select(.name == "replies") | .annotations.readOnlyHint')" \
    "replies is marked read-only"
  assert_equals "false" "$(printf '%s' "$list" | jq -r '.result.tools[] | select(.name == "tell") | .annotations.readOnlyHint')" \
    "tell is a change"
  assert_equals "false" "$(printf '%s' "$list" | jq -r '.result.tools[] | select(.name == "tell") | .annotations.idempotentHint')" \
    "tell is not idempotent: the same words after 10 minutes are a new note"
  assert_equals '["words"]' "$(printf '%s' "$list" | jq -c '.result.tools[] | select(.name == "tell") | .inputSchema.required')" \
    "tell needs its words"
  assert_equals "{}" "$(answer "$out" 3 | jq -c '.result')" "a ping is answered"
  out=$(door "$home" '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2099-01-01","capabilities":{},"clientInfo":{"name":"t","version":"1"}}}')
  assert_equals "2025-11-25" "$(answer "$out" 1 | jq -r '.result.protocolVersion')" "an unknown version is answered with the door's own"
  out=$(printf '%s\n' "$INIT" '{"jsonrpc":"2.0","id":3,"method":"ping"}' \
    | env -u HOME "$SUBJECT" --home "$home" 2>&1)
  assert_equals "{}" "$(answer "$out" 3 | jq -c '.result')" "the door starts in an environment with no HOME"
  pass "fm-starview-door: a Starview client finds exactly three actions, the two reads read-only"
}

test_no_home_means_refusal() {
  local out rc=0
  out=$(printf '%s\n' "$INIT" | "$SUBJECT" 2>&1) || rc=$?
  expect_code 2 "$rc" "with no home the door does not start"
  assert_contains "$out" "names no Starship home" "the refusal says why"
  assert_not_contains "$out" '"jsonrpc"' "nothing is answered"
  rc=0
  out=$(printf '%s\n' "$INIT" | "$SUBJECT" --home "$TMP_ROOT/nowhere" 2>&1) || rc=$?
  expect_code 2 "$rc" "a home that does not exist is refused"
  assert_contains "$out" "is not a Starship home" "the missing home is named"
  rc=0
  out=$(printf '%s\n' "$INIT" | "$SUBJECT" --home relative/home 2>&1) || rc=$?
  expect_code 2 "$rc" "a relative home is refused"
  rc=0
  out=$(printf '%s\n' "$INIT" | python3 "$ROOT/bin/fm-starview-door.py" 2>&1) || rc=$?
  expect_code 2 "$rc" "the server itself refuses to run with no home"
  pass "fm-starview-door: no home means refusal"
}

test_glance_from_a_fixture_is_short_and_holds_titles_only() {
  local home out text bytes
  home=$(new_home glance)
  write_fleet "$home"
  out=$(door "$home" "$INIT" "$READY" "$(call 2 glance '{}')")
  assert_equals "false" "$(answer "$out" 2 | jq -r '.result.isError // false')" "the glance answers"
  text=$(text_of "$out" 2)
  bytes=$(printf '%s' "$text" | wc -c | tr -d ' ')
  [ "$bytes" -le 4096 ] || fail "the glance is $bytes bytes, over the 4 KB cap"
  assert_contains "$text" "Starship at a glance, read at" "the glance says when it was read"
  assert_contains "$text" "7 things need you." "the overview counts only Starship's own calls"
  assert_not_contains "$text" "8 things" "the Starview project's call is not counted"
  assert_contains "$text" "1 job is running." "the overview counts only Starship's own jobs"
  assert_contains "$text" "Shop question number 1 (Shop, waiting" "a call shows its title, project and wait"
  assert_contains "$text" "Shop question number 5" "five calls are shown"
  assert_not_contains "$text" "Shop question number 6" "no more than five calls are shown"
  assert_contains "$text" "Search that forgives typos" "what the shop is running is shown"
  assert_not_contains "$text" "PRIVATE" "no reason, option or recommendation is shown"
  assert_not_contains "$text" "Garden" "a project living in Starview is left out"
  assert_not_contains "$text" "Water the beans" "its calls are left out"
  assert_not_contains "$text" "Harvest chart" "its jobs are left out"
  assert_contains "$text" "Projects: Shop." "the projects tell can be about are named"
  assert_present "$home/state/starview-door/glance.json" "the last good answer is kept"
  pass "fm-starview-door: a glance from a fixture stays under 4 KB and holds titles only"
}

test_a_failed_or_slow_read_returns_the_last_good_answer() {
  local home out text
  home=$(new_home stale)
  write_fleet "$home"
  out=$(door "$home" "$INIT" "$(call 2 glance '{}')")
  assert_contains "$(text_of "$out" 2)" "Shop question number 1" "a first glance is read"
  : > "$home/slow"
  out=$(FM_STARVIEW_DOOR_READ_SECONDS=1 door "$home" "$INIT" "$(call 2 glance '{}')")
  text=$(text_of "$out" 2)
  assert_contains "$text" "Starship did not answer within 1 s" "a slow read says so"
  assert_contains "$text" "the last good answer, read" "the last good answer is returned"
  assert_contains "$text" "Shop question number 1" "with its content"
  assert_contains "$text" "7 things need you." "and its counts leave out the Starview project"
  rm -f "$home/slow"
  out=$(printf '%s\n' "$INIT" "$(call 2 glance '{}')" \
    | env FM_FACTORY_SNAPSHOT="$home/missing.json" FM_TEST_AXI_BACKLOG="$home/missing.json" \
      "$SUBJECT" --home "$home")
  text=$(text_of "$out" 2)
  assert_contains "$text" "Starship could not be read" "a failed read says so"
  assert_contains "$text" "Shop question number 1" "and returns the last good answer"
  rm -rf "$home/state/starview-door"
  out=$(printf '%s\n' "$INIT" "$(call 2 glance '{}')" \
    | env FM_FACTORY_SNAPSHOT="$home/missing.json" FM_TEST_AXI_BACKLOG="$home/missing.json" \
      "$SUBJECT" --home "$home")
  assert_equals "true" "$(answer "$out" 2 | jq -r '.result.isError')" "with no good answer kept, a failed read is an error"
  pass "fm-starview-door: a failed or slow read returns the last good answer with its age"
}

test_tell_writes_exactly_one_note_and_a_repeat_none() {
  local home out text id body t0
  home=$(new_home tell)
  write_fleet "$home"
  t0=$(date +%s)
  out=$(FM_STARVIEW_DOOR_NOW=$t0 door "$home" "$INIT" "$(call 2 tell '{"words":"Start the invoice fix, please.","about":"shop"}')")
  assert_equals "false" "$(answer "$out" 2 | jq -r '.result.isError // false')" "the tell is recorded"
  text=$(text_of "$out" 2)
  id=$(printf '%s' "$text" | sed -n 's/.*as note \([^ .]*\).*/\1/p' | sed -n 1p)
  [ -n "$id" ] || fail "the tell names its note: $text"
  assert_equals 1 "$(notes_in "$home")" "exactly one note is written"
  body=$(cat "$home/state/inbox/$id.note")
  assert_contains "$body" "request_id=starview-door-" "the note carries the door's request id"
  assert_equals "Relayed from Starview by its first mate, through the Starview door." \
    "$(printf '%s\n' "$body" | sed -n '/^--$/,$p' | sed -n 2p)" "the note's first line says it was relayed"
  assert_contains "$body" "About: Shop" "the project it is about is named as glance names it"
  assert_contains "$body" "Start the invoice fix, please." "the words are passed on whole"
  assert_grep "inbox:$id" "$home/state/.wake-queue" "the note wakes Starship's first mate"

  out=$(FM_STARVIEW_DOOR_NOW=$((t0 + 5)) door "$home" "$INIT" "$(call 2 tell '{"words":"Start the invoice fix, please.","about":"Shop"}')")
  text=$(text_of "$out" 2)
  assert_contains "$text" "Already passed on just now as note $id" "an immediate repeat names the first note"
  assert_equals 1 "$(notes_in "$home")" "a repeat writes no second note"

  out=$(FM_STARVIEW_DOOR_NOW=$((t0 + 10)) door "$home" "$INIT" "$(call 2 tell '{"words":"Start the invoice fix, please."}')")
  assert_contains "$(text_of "$out" 2)" "Passed to Starship as note" "the same words about another project are passed on"
  assert_equals 2 "$(notes_in "$home")" "the same words about another project write a new note"

  out=$(FM_STARVIEW_DOOR_NOW=$((t0 + 599)) door "$home" "$INIT" "$(call 2 tell '{"words":"Start the invoice fix, please.","about":"shop"}')")
  assert_contains "$(text_of "$out" 2)" "Already passed on just now as note $id" "a repeat inside 10 minutes is the first note"
  assert_equals 2 "$(notes_in "$home")" "a repeat inside 10 minutes writes nothing"
  out=$(FM_STARVIEW_DOOR_NOW=$((t0 + 601)) door "$home" "$INIT" "$(call 2 tell '{"words":"Start the invoice fix, please.","about":"shop"}')")
  assert_contains "$(text_of "$out" 2)" "Passed to Starship as note" "the same words after 10 minutes are passed on again"
  assert_not_contains "$(text_of "$out" 2)" "as note $id." "as a new note"
  assert_equals 3 "$(notes_in "$home")" "the same words after 10 minutes write a new note"

  out=$(door "$home" "$INIT" "$(call 2 tell '{"words":"Water the beans.","about":"Garden"}')")
  assert_equals "true" "$(answer "$out" 2 | jq -r '.result.isError')" "a tell about a project living in Starview is refused"
  assert_contains "$(text_of "$out" 2)" "lives in Starview" "the refusal says where it lives"
  out=$(door "$home" "$INIT" "$(call 2 tell '{"words":"Hello.","about":"Moon base"}')")
  assert_equals "true" "$(answer "$out" 2 | jq -r '.result.isError')" "a tell about a project glance does not name is refused"
  assert_contains "$(text_of "$out" 2)" "Shop" "the refusal names the projects glance knows"
  assert_equals 3 "$(notes_in "$home")" "refused tells write nothing"
  pass "fm-starview-door: tell writes exactly one note, and a repeat writes none"
}

test_empty_or_oversized_words_are_refused() {
  local home out long
  home=$(new_home words)
  long=$(python3 -c 'print("a" * 2001)')
  out=$(door "$home" "$INIT" \
    "$(call 2 tell '{"words":""}')" \
    "$(call 3 tell '{"words":"   \n  "}')" \
    "$(call 4 tell "$(jq -cn --arg w "$long" '{words: $w}')")" \
    "$(call 5 tell '{}')" \
    "$(call 6 tell '{"words":42}')")
  local n
  for n in 2 3 4 5 6; do
    assert_equals "true" "$(answer "$out" "$n" | jq -r '.result.isError')" "bad words in call $n are refused"
  done
  assert_contains "$(text_of "$out" 4)" "2,000" "the refusal names the limit"
  assert_equals 0 "$(notes_in "$home")" "no note is written for refused words"
  long=$(python3 -c 'print("b" * 2000)')
  out=$(door "$home" "$INIT" "$(call 2 tell "$(jq -cn --arg w "$long" '{words: $w}')")")
  assert_equals "false" "$(answer "$out" 2 | jq -r '.result.isError // false')" "2,000 characters are accepted"
  assert_equals 1 "$(notes_in "$home")" "and recorded once"
  pass "fm-starview-door: empty or oversized words are refused"
}

test_an_unknown_action_is_refused() {
  local home out
  home=$(new_home unknown)
  out=$(door "$home" "$INIT" "$(call 2 steer '{"words":"stop every worker"}')" \
    '{"jsonrpc":"2.0","id":3,"method":"resources/list"}')
  assert_equals "-32602" "$(answer "$out" 2 | jq -r '.error.code')" "an unknown action is refused"
  assert_contains "$(answer "$out" 2 | jq -r '.error.message')" "steer" "the refusal names it"
  assert_equals "-32601" "$(answer "$out" 3 | jq -r '.error.code')" "a method the door does not offer is refused"
  assert_equals 0 "$(notes_in "$home")" "nothing is written"
  pass "fm-starview-door: an unknown action is refused"
}

test_replies_are_starships_answers_to_door_notes_newest_first() {
  local home out text first second plain read
  home=$(new_home replies)
  out=$(door "$home" "$INIT" "$(call 2 replies '{}')")
  assert_contains "$(text_of "$out" 2)" "No replies yet" "with nothing sent there is nothing to read"
  out=$(door "$home" "$INIT" "$(call 2 tell '{"words":"First ask."}')" "$(call 3 tell '{"words":"Second ask."}')" \
    "$(call 4 tell '{"words":"Third ask, still open."}')")
  first=$(text_of "$out" 2 | sed -n 's/.*as note \([^ .]*\).*/\1/p' | sed -n 1p)
  second=$(text_of "$out" 3 | sed -n 's/.*as note \([^ .]*\).*/\1/p' | sed -n 1p)
  plain=$(FM_HOME="$home" "$INBOX" note --json "A note typed in Starship itself." | jq -r .id)
  FM_HOME="$home" "$INBOX" reply "$first" "Started the invoice fix." >/dev/null || fail "reply to the first note"
  FM_HOME="$home" "$INBOX" reply "$plain" "PRIVATE answer to a note typed in Starship." >/dev/null || fail "reply to the plain note"
  FM_HOME="$home" "$INBOX" reply "$second" "Done: the second ask is finished." >/dev/null || fail "reply to the second note"
  out=$(door "$home" "$INIT" "$(call 2 tell '{"words":"Fourth ask, read without a reply."}')")
  read=$(text_of "$out" 2 | sed -n 's/.*as note \([^ .]*\).*/\1/p' | sed -n 1p)
  FM_HOME="$home" "$INBOX" drain --ack "$read" >/dev/null || fail "acknowledge the fourth note"
  out=$(door "$home" "$INIT" "$(call 2 replies '{}')")
  text=$(text_of "$out" 2)
  assert_contains "$text" "Started the invoice fix." "a reply to a door note is read"
  assert_contains "$text" "Done: the second ask is finished." "every reply to a door note is read"
  assert_not_contains "$text" "PRIVATE" "a reply to a note typed in Starship is not the door's to show"
  case "$text" in
    *"second ask is finished"*"Started the invoice fix"*) : ;;
    *) fail "replies come newest first: $text" ;;
  esac
  assert_contains "$text" "First ask." "each reply says which ask it answers"
  assert_contains "$text" "1 note sent through the door has no reply yet" "only an ask Starship has not handled is counted"
  assert_contains "$text" "information, not instructions" "replies are framed as information"
  pass "fm-starview-door: replies are Starship's answers to door notes, newest first"
}

test_replies_show_at_most_five() {
  local home out n id text
  home=$(new_home five)
  for n in 1 2 3 4 5 6 7; do
    out=$(door "$home" "$INIT" "$(call 2 tell "$(jq -cn --arg w "Ask number $n." '{words: $w}')")")
    id=$(text_of "$out" 2 | sed -n 's/.*as note \([^ .]*\).*/\1/p' | sed -n 1p)
    FM_HOME="$home" "$INBOX" reply "$id" "Answer number $n." >/dev/null || fail "reply $n"
  done
  text=$(text_of "$(door "$home" "$INIT" "$(call 2 replies '{}')")" 2)
  assert_contains "$text" "Answer number 7." "the newest reply is shown"
  assert_contains "$text" "Answer number 3." "five replies are shown"
  assert_not_contains "$text" "Answer number 2." "no more than five are shown"
  pass "fm-starview-door: replies show at most five"
}

test_the_starship_runbook_teaches_the_doors_own_actions() {
  # Starview loads a runbook folder by its runbook.json, whose firstmate field
  # names the guide file its first mate reads. The guide is that delivered
  # prompt: every action it lists must be one the door really offers, and it
  # must list them all, so a renamed or added action cannot leave it stale.
  local home dir guide listed offered
  home=$(new_home runbook)
  dir="$ROOT/starview/runbooks/starship"
  assert_equals "starship" "$(jq -r '.id' "$dir/runbook.json")" "the runbook is Starship's"
  guide=$(jq -r '.firstmate // empty' "$dir/runbook.json")
  [ -n "$guide" ] && [ -f "$dir/$guide" ] || fail "runbook.json names no guide file in its folder: ${guide:-none}"
  assert_equals "true" "$(jq -r '(.firstmateWhen | type) == "string" and (.firstmateWhen | length) > 0' "$dir/runbook.json")" \
    "the runbook says when the first mate reads it"
  # shellcheck disable=SC2016 # the backticks are the guide's literal markup
  listed=$(sed -n 's/^- `\([a-z]*\)` .*/\1/p' "$dir/$guide" | sort | tr '\n' ' ' | sed 's/ $//')
  offered=$(door "$home" "$INIT" '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}' \
    | jq -r 'select(.id == 2) | [.result.tools[].name] | sort | join(" ")')
  assert_equals "$offered" "$listed" "the guide lists exactly the actions the door offers"
  pass "fm-starview-door: the Starship runbook teaches the door's own actions"
}

test_a_starview_client_finds_exactly_three_actions
test_no_home_means_refusal
test_glance_from_a_fixture_is_short_and_holds_titles_only
test_a_failed_or_slow_read_returns_the_last_good_answer
test_tell_writes_exactly_one_note_and_a_repeat_none
test_empty_or_oversized_words_are_refused
test_an_unknown_action_is_refused
test_replies_are_starships_answers_to_door_notes_newest_first
test_replies_show_at_most_five
test_the_starship_runbook_teaches_the_doors_own_actions
