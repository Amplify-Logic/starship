#!/usr/bin/env bash
# The desk command: bin/fm-desk.py (`starship`).
#
# A fake herdr keeps a whole session (workspaces, tabs, panes and what each
# pane runs) in a JSON file and logs every call, so the desk's reading, its
# missing-only plan and its idempotence are checked against a session that
# changes as the desk acts. Fake bridge, Factory pane and factory-tab scripts
# add their panes to that session the way the real ones do; a fake process
# list stands in for the Herdr clients, a fake osascript for Terminal and a
# fake open for Ghostty. No real Herdr, Terminal or Ghostty is touched.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

TMP_ROOT=$(fm_test_tmproot fm-desk)
DESK="$ROOT/bin/fm-desk.py"
FAKE="$TMP_ROOT/fake"
mkdir -p "$FAKE/bin" "$FAKE/tools"

# --- the fake herdr ---------------------------------------------------------
cat > "$FAKE/bin/herdr" <<'PY'
#!/usr/bin/env python3
import json, os, sys
state_path = os.environ["FAKE_HERDR_STATE"]
args = sys.argv[1:]
with open(os.environ["FAKE_HERDR_CALLS"], "a") as log:
    log.write(" ".join(args) + "\n")
session = os.environ.get("HERDR_SESSION", "")
if args[:1] == ["--session"]:
    session, args = args[1], args[2:]
with open(state_path) as f:
    st = json.load(f)
def save():
    with open(state_path, "w") as f:
        json.dump(st, f)
def out(obj):
    print(json.dumps(obj))
def opt(name, default=None):
    return args[args.index(name) + 1] if name in args else default
def new_id(prefix):
    st["n"] += 1
    return "%s%d" % (prefix, st["n"])
def new_pane(tab, label=None, cmd="-zsh"):
    pane = {"pane_id": new_id("w:p"), "tab_id": tab["tab_id"], "label": label, "cmd": [cmd]}
    tab["panes"].append(pane)
    return pane
def tabs_of(wsid):
    return next(w for w in st["workspaces"] if w["workspace_id"] == wsid)["tabs"]
def all_tabs():
    return [t for w in st["workspaces"] for t in w["tabs"]]
def find_pane(pid):
    return next(p for t in all_tabs() for p in t["panes"] if p["pane_id"] == pid)
def resumed(p):
    """The real process standing in for an agent Herdr resumed in <p>, while it runs and Herdr shows it."""
    proc = p.get("resumed")
    if not proc or not proc.get("pid") or proc.get("hidden_reads", 0) > 0:
        return None
    try:
        os.kill(proc["pid"], 0)
    except OSError:
        return None
    return proc
if session != st["session"]:
    sys.stderr.write("fake herdr: no session %s\n" % session); sys.exit(1)
cmd = " ".join(args[:2])
if cmd == "session list":
    out({"sessions": [{"name": st["session"], "default": st["session"] == "default",
                       "running": st["running"], "socket_path": "/fake/%s.sock" % st["session"]}]})
    sys.exit(0)
if args[:1] == ["server"]:
    st["running"] = True
    # Herdr resumes each recorded agent itself once its server starts: a real
    # process stands in for it, so the desk's signal reaches something real.
    import subprocess
    for t in all_tabs():
        for p in t["panes"]:
            if p.get("resumed") and not p["resumed"].get("pid"):
                p["resumed"]["pid"] = subprocess.Popen(
                    p["resumed"].get("process", ["sleep", "300"]), stdin=subprocess.DEVNULL,
                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True).pid
    save(); sys.exit(0)
if not st["running"]:
    sys.stderr.write("fake herdr: server not running\n"); sys.exit(1)
if cmd == "workspace list":
    out({"result": {"workspaces": [{"workspace_id": w["workspace_id"], "label": w["label"]} for w in st["workspaces"]]}})
elif cmd == "workspace create":
    ws = {"workspace_id": new_id("w"), "label": opt("--label"), "tabs": []}
    tab = {"tab_id": new_id("w:t"), "label": "1", "panes": []}
    ws["tabs"].append(tab); st["workspaces"].append(ws)
    root = new_pane(tab)
    save(); out({"result": {"workspace": {"workspace_id": ws["workspace_id"]}, "tab": {"tab_id": tab["tab_id"]},
                            "root_pane": {"pane_id": root["pane_id"]}}})
elif cmd == "tab list":
    out({"result": {"tabs": [{"tab_id": t["tab_id"], "label": t["label"]} for t in tabs_of(opt("--workspace"))]}})
elif cmd == "tab create":
    tab = {"tab_id": new_id("w:t"), "label": opt("--label"), "panes": []}
    tabs_of(opt("--workspace")).append(tab); root = new_pane(tab)
    save(); out({"result": {"tab": {"tab_id": tab["tab_id"]}, "root_pane": {"pane_id": root["pane_id"]}}})
elif cmd == "tab rename":
    next(t for t in all_tabs() if t["tab_id"] == args[2])["label"] = args[3]
    save(); out({"result": {}})
elif cmd in ("tab focus", "tab get"):
    out({"result": {}})
elif cmd == "pane list":
    panes = []
    for t in tabs_of(opt("--workspace")):
        for p in t["panes"]:
            entry = {"pane_id": p["pane_id"], "tab_id": t["tab_id"], "label": p.get("label")}
            if p.get("agent_session"):
                entry["agent_session"] = p["agent_session"]
            if p.get("agent_status"):
                entry["agent_status"] = p["agent_status"]
            panes.append(entry)
    out({"result": {"panes": panes}})
elif cmd == "pane process-info":
    p = find_pane(opt("--pane"))
    proc = resumed(p)
    if p.get("resumed", {}).get("hidden_reads", 0) > 0:   # Herdr has not typed the resume yet
        p["resumed"]["hidden_reads"] -= 1; save()
    if proc:
        out({"result": {"process_info": {"foreground_processes": [
            {"pid": proc["pid"], "argv": proc["argv"], "cmdline": " ".join(proc["argv"])}]}}})
        sys.exit(0)
    # A shell whose startup file runs a command directly hands its foreground
    # to that command until the startup is done.
    cmds = [p["startup"]["cmd"]] if p.get("startup", {}).get("reads") else p["cmd"]
    out({"result": {"process_info": {"foreground_processes": [
        {"cmdline": c, "argv": c.split()} for c in cmds]}}})
elif cmd == "pane read":             # a pane's screen: its "screen", else a shell prompt
    p = find_pane(args[2])
    if p.get("startup", {}).get("reads"):  # still in its startup: nothing on screen for that many reads
        p["startup"]["reads"] -= 1; save(); sys.exit(0)
    if len(p.get("screens") or []) > 1:   # a shell still starting: one screen per read
        p["screen"] = p["screens"].pop(0); save()
    elif p.get("screens"):
        p["screen"] = p["screens"][0]
    if resumed(p):
        sys.stdout.write("%s\n" % " ".join(resumed(p)["argv"])); sys.exit(0)
    sys.stdout.write(p.get("screen", "lars@mac ~ % \n\n" if p["cmd"][0].lstrip("-") in ("zsh", "bash") else "%s\n" % p["cmd"][0]))
elif cmd == "pane run":
    p = find_pane(args[2])
    if not p.get("run_fails"):       # a command that refuses at once leaves the pane at its prompt
        p["cmd"] = [args[3]]
    save(); out({"result": {}})
elif cmd == "pane close":
    for t in all_tabs():
        t["panes"] = [p for p in t["panes"] if p["pane_id"] != args[2]]
    save(); out({"result": {}})
elif cmd == "plugin list":           # not tied to a session, as Herdr's own list is not
    wanted = opt("--plugin")
    ids = st.get("plugins", ["starship.bridge", "starship.factory"])
    out({"result": {"plugins": [{"plugin_id": i} for i in ids if wanted in (None, i)]}})
elif args[0] == "_add-plugin":        # fake install scripts: <plugin id>
    ids = st.setdefault("plugins", [])
    if args[1] not in ids:
        ids.append(args[1])
    save()
elif args[0] == "_add-pane":          # fake scripts: <tab> <label> <cmd>
    tab = next(t for t in all_tabs() if t["tab_id"] == args[1])
    new_pane(tab, args[2], args[3]); save()
elif args[0] == "_split":             # fake scripts: <pane> <cmd>, a new pane in that pane's tab
    tab = next(t for t in all_tabs() if any(p["pane_id"] == args[1] for p in t["panes"]))
    new_pane(tab, None, args[2]); save()
elif args[0] == "_add-tab":           # fake scripts: <workspace> <label> <cmd>
    tab = {"tab_id": new_id("w:t"), "label": args[2], "panes": []}
    tabs_of(args[1]).append(tab); new_pane(tab, None, args[3]); save(); print(tab["tab_id"])
else:
    sys.stderr.write("fake herdr: unknown call %s\n" % " ".join(args)); sys.exit(2)
PY
chmod +x "$FAKE/bin/herdr"

# --- fake bridge, Factory pane and factory tab scripts ----------------------
cat > "$FAKE/tools/fm-bridge-strip.sh" <<'SH'
#!/usr/bin/env bash
echo "bridge $* pane=${HERDR_PANE_ID:-}" >> "$FAKE_HERDR_CALLS"
[ "$1" != install ] || exec "$HERDR_BIN_PATH" _add-plugin starship.bridge
"$HERDR_BIN_PATH" _add-pane "$HERDR_TAB_ID" "Starship bridge" "bash ../../bin/fm-bridge-strip.sh run"
SH
cat > "$FAKE/tools/fm-factory-pane.sh" <<'SH'
#!/usr/bin/env bash
echo "factory-pane $* pane=${HERDR_PANE_ID:-}" >> "$FAKE_HERDR_CALLS"
[ "$1" != install ] || exec "$HERDR_BIN_PATH" _add-plugin starship.factory
"$HERDR_BIN_PATH" _add-pane "$HERDR_TAB_ID" "Factories" "bash ../../bin/fm-factory-pane.sh run"
SH
cat > "$FAKE/tools/fm-factory.py" <<'PY'
import os, subprocess, sys
names = dict(line.strip().split("=", 1) for line in open(os.environ["FAKE_FACTORY_NAMES"]) if "=" in line)
fid = sys.argv[2]
if sys.argv[1] == "workers":          # workers <fid> --page <pane>: a live copy of each running job
    page = sys.argv[sys.argv.index("--page") + 1]
    with open(os.environ["FAKE_HERDR_CALLS"], "a") as log:
        log.write("factory-workers %s page=%s\n" % (fid, page))
    for line in open(os.environ["FAKE_FACTORY_JOBS"]):
        job_fid, _, job = line.strip().partition("=")
        if job_fid == fid:
            subprocess.run([os.environ["HERDR_BIN_PATH"], "_split", page,
                            "bash x/fm-factory-pane.sh follow %s" % job], check=True)
    sys.exit(0)
with open(os.environ["FAKE_HERDR_CALLS"], "a") as log:
    log.write("factory-tab %s origin=%s\n" % (fid, os.environ.get("HERDR_TAB_ID", "")))
tab = subprocess.run([os.environ["HERDR_BIN_PATH"], "_add-tab", os.environ["HERDR_WORKSPACE_ID"], names[fid],
                      "bash x/fm-factory-pane.sh run --factory %s" % fid], check=True,
                     capture_output=True, text=True).stdout.strip()
# The real open-tab records the tab it opened and the session it lives in.
records = os.path.join(os.environ["FM_HOME"], "state", "factory", "tabs")
os.makedirs(records, exist_ok=True)
with open(os.path.join(records, fid), "w") as record:
    record.write("%s\n%s\n" % (tab, os.environ.get("HERDR_SOCKET_PATH", "")))
PY

# The fake web page launcher stands in for bin/fm-web.sh: status answers from
# a marker file, and open logs the call and starts it; with no browser it
# starts it but cannot open it, as the real one, and open --print prints a link.
cat > "$FAKE/tools/fm-web.sh" <<'SH'
#!/usr/bin/env bash
echo "web $* home=${FM_HOME:-}" >> "$FAKE_HERDR_CALLS"
case "$1" in
  status) [ -e "$FAKE_WEB_RUNNING" ] ;;
  open)
    [ -z "${FAKE_WEB_FAILS:-}" ] || { echo "fm-web: port in use" >&2; exit 1; }
    : > "$FAKE_WEB_RUNNING"
    if [ "${2:-}" = --print ]; then echo "http://127.0.0.1:8765/?code=fake"
    elif [ -n "${FAKE_WEB_NO_BROWSER:-}" ]; then echo "fm-web: no browser found; open it yourself" >&2; exit 1
    else echo "opened Starship as its own window"; fi ;;
  *) exit 2 ;;
esac
SH
chmod +x "$FAKE/tools/fm-web.sh"

# The fake fresh-session command stands in for bin/fm-primary-handoff.sh: it
# logs each step and answers from fresh.<step> in the home, else ready or asked.
cat > "$FAKE/tools/fm-primary-handoff.sh" <<'SH'
#!/usr/bin/env bash
echo "handoff $* home=${FM_HOME:-}" >> "$FAKE_HERDR_CALLS"
if [ -f "$FM_HOME/fresh.$2" ]; then cat "$FM_HOME/fresh.$2"; exit 3; fi
case "$2" in
  check) echo 'ready: The first mate can save what it learned and start a fresh session.' ;;
  ask) echo 'asked: The first mate saves what it learned, then starts the fresh session.' ;;
  *) exit 2 ;;
esac
SH
chmod +x "$FAKE/tools/fm-primary-handoff.sh"

# --- fake process list and Terminal -----------------------------------------
cat > "$FAKE/bin/osascript" <<'PY'
#!/usr/bin/env python3
import os, shlex, sys
script = sys.stdin.read()
args = sys.argv[2:]
if "do script" in script:
    with open(os.environ["FAKE_HERDR_CALLS"], "a") as log:
        log.write("terminal open %s\n" % "|".join(args))
    words = shlex.split(args[0])[1:]
    words[0] = "herdr"
    with open(os.environ["FAKE_PS"], "a") as ps:
        n = sum(1 for _ in open(os.environ["FAKE_PS"]))
        ps.write("%d 1 ttys%03d %s\n" % (900 + n, 100 + n, " ".join(words)))
    print("/dev/ttys%03d" % (100 + n))
else:
    print(open(os.environ["FAKE_TERMINAL_TABS"]).read(), end="")
PY
chmod +x "$FAKE/bin/osascript"

# The fake open stands in for `open -na Ghostty --args <ghostty args>`: it logs
# the call and the environment it was given, and adds the new Ghostty instance
# and the Herdr client in its window to the process list, as macOS would.
cat > "$FAKE/bin/open" <<'PY'
#!/usr/bin/env python3
import os, shlex, sys
args = sys.argv[1:]
with open(os.environ["FAKE_HERDR_CALLS"], "a") as log:
    log.write("ghostty open %s\n" % " ".join(args))
with open(os.environ["FAKE_HERDR_CALLS"] + ".env", "a") as log:
    log.write("".join("%s=%s\n" % item for item in sorted(os.environ.items())) + "--\n")
ghostty = args[args.index("--args") + 1:]
later_path = os.environ["FAKE_PS"] + ".later"
# Every process line so far, a slow client's included, so no pid is used twice.
n = sum(1 for path in (os.environ["FAKE_PS"], later_path) if os.path.exists(path) for _ in open(path))
with open(os.environ["FAKE_PS"], "a") as ps:
    ps.write("%d 1 ?? /Applications/Ghostty.app/Contents/MacOS/ghostty %s\n" % (800 + n, shlex.join(ghostty)))
    client = "%d %d ttys%03d herdr\n" % (802 + n, 801 + n, 200 + n)
    # Ghostty starts its command through login(1), so the client sits one process below it.
    ps.write("%d %d ttys%03d login -flp someone herdr\n" % (801 + n, 800 + n, 200 + n))
    if not os.environ.get("FAKE_GHOSTTY_SLOW"):
        ps.write(client)
if os.environ.get("FAKE_GHOSTTY_SLOW"):
    # A slow new instance: its window is up, but its Herdr client starts only later.
    with open(later_path, "a") as later:
        later.write(client)
PY
chmod +x "$FAKE/bin/open"

CASE=0
new_case() {  # <running:true|false>
  CASE=$((CASE + 1))
  C="$TMP_ROOT/case$CASE"
  mkdir -p "$C/home/config" "$C/home/state"
  export FM_HOME="$C/home" FAKE_HERDR_STATE="$C/state.json" FAKE_HERDR_CALLS="$C/calls" \
    FAKE_PS="$C/ps" FAKE_WEB_RUNNING="$C/web-running" FAKE_TERMINAL_TABS="$C/terminal" FAKE_FACTORY_NAMES="$C/factories" FAKE_FACTORY_JOBS="$C/jobs" \
    HERDR_BIN_PATH="$FAKE/bin/herdr" HERDR_CONFIG_PATH="$C/herdr-config.toml" \
    FM_DESK_BIN="$FAKE/tools" FM_DESK_PS="cat $C/ps" FM_DESK_OSASCRIPT="$FAKE/bin/osascript" FM_DESK_WAIT=3 \
    FM_DESK_OPEN="$FAKE/bin/open" FM_DESK_MACOS=26.0
  unset FAKE_WEB_FAILS FAKE_WEB_NO_BROWSER HERDR_SOCKET_PATH HERDR_PANE_ID HERDR_TAB_ID HERDR_WORKSPACE_ID HERDR_SESSION HERDR_ENV
  printf '{"session": "default", "running": %s, "workspaces": [], "n": 0}\n' "$1" > "$FAKE_HERDR_STATE"
  : > "$FAKE_HERDR_CALLS"; : > "$FAKE_PS"; : > "$FAKE_TERMINAL_TABS"; : > "$FAKE_FACTORY_JOBS"
  printf 'sample-shop=Sample Shop\nrecipe-box=Recipe Box\ngarden-journal=Garden Journal\n' > "$FAKE_FACTORY_NAMES"
  printf '[ui]\nwindow_title = "desk"\n\n[theme]\nname = "tokyo-night"\n' > "$HERDR_CONFIG_PATH"
}

layout() {  # [extra lines]
  {
    printf 'workspace = starship\nsidebar = collapsed\nfirstmate = firstmate claude-opus\n'
    printf 'tab = Sample Shop | factory sample-shop\ntab = Recipe Box | factory recipe-box\ntab = Notes\n'
    printf 'view = Big Profile | 13\nview = Small Profile | 10\n'
    [ -z "${1:-}" ] || printf '%s\n' "$1"
  } > "$FM_HOME/config/desk-layout"
}

desk() { python3 "$DESK" "$@"; }

# state_query <python expression over st>: read the fake session.
state_query() {
  python3 -c "import json,sys; st=json.load(open(sys.argv[1])); print($1)" "$FAKE_HERDR_STATE"
}

test_an_empty_session_gets_the_whole_desk_in_order() {
  new_case true
  layout
  local out
  out=$(desk open) || fail "open failed: $out"
  assert_contains "$out" "  done: make Herdr start with the sidebar collapsed
  done: create the workspace starship
  done: start the first mate (firstmate claude-opus)
  done: show the Starship bridge
  done: show the Factory pane
  done: open the Sample Shop tab
  done: open the Recipe Box tab
  done: open the Notes tab
  done: open view 1 in Terminal (profile Big Profile, size 13)
  done: open view 2 in Terminal (profile Small Profile, size 10)" "open did not build the whole desk in order"
  assert_contains "$out" "10 thing(s) started" "open did not report what it started"
  assert_equals "1|Sample Shop|Recipe Box|Notes" "$(state_query '"|".join(t["label"] for t in st["workspaces"][0]["tabs"])')" \
    "open did not build the tabs in layout order"
  assert_equals "firstmate claude-opus|Starship bridge|Factories" \
    "$(state_query '"|".join(p.get("label") or p["cmd"][0] for p in st["workspaces"][0]["tabs"][0]["panes"])')" \
    "the first tab is not the first mate, the bridge and the Factory pane"
  assert_grep "bridge open --pane w:p3" "$FAKE_HERDR_CALLS" "the bridge was not put above the first mate's pane"
  assert_grep "factory-pane open --pane w:p3" "$FAKE_HERDR_CALLS" "the Factory pane was not put beside the first mate"
  assert_grep "factory-tab sample-shop origin=w:t2" "$FAKE_HERDR_CALLS" "a factory tab did not open through open-tab from the first tab"
  assert_grep "terminal open exec $FAKE/bin/herdr|Big Profile|13" "$FAKE_HERDR_CALLS" "view 1 did not open with its profile and size"
  assert_grep "terminal open exec $FAKE/bin/herdr|Small Profile|10" "$FAKE_HERDR_CALLS" "view 2 did not open with its profile and size"
  assert_grep "tab focus w:t2" "$FAKE_HERDR_CALLS" "focus did not go back to the first tab"
  pass "desk: an empty session gets the whole desk, in layout order"
}

# While bin/fm-theme.sh has the workspace in light, Terminal is given the
# cream profile for the views beside the layout's own, which it keeps when it
# has no cream profile yet.
test_views_open_in_cream_while_the_workspace_is_light() {
  new_case true
  layout
  printf 'light\n' > "$FM_HOME/config/workspace-theme"
  local out
  out=$(desk open) || fail "open failed: $out"
  assert_contains "$out" "open view 1 in Terminal (profile Starship Cream, else Big Profile, size 13)" "view 1 is not named in cream"
  assert_grep "terminal open exec $FAKE/bin/herdr|Big Profile|13|Starship Cream" "$FAKE_HERDR_CALLS" "view 1 was not offered cream"
  assert_grep "terminal open exec $FAKE/bin/herdr|Small Profile|10|Starship Cream" "$FAKE_HERDR_CALLS" "view 2 was not offered cream"
  pass "desk: views open in the cream profile while the workspace is light"
}

test_a_second_run_changes_nothing() {
  new_case true
  layout
  desk open >/dev/null || fail "first open failed"
  cp "$FAKE_HERDR_STATE" "$C/after-first.json"
  : > "$FAKE_HERDR_CALLS"
  local out
  out=$(desk open) || fail "second open failed"
  assert_contains "$out" "The desk was already open; nothing changed." "a second run did not say it changed nothing"
  cmp -s "$FAKE_HERDR_STATE" "$C/after-first.json" || fail "a second run changed the session"
  assert_no_regex ' (create|run|focus) ' "$FAKE_HERDR_CALLS" "a second run created, ran or focused something"
  assert_no_grep "terminal open" "$FAKE_HERDR_CALLS" "a second run opened another Terminal view"
  pass "desk: a second run changes nothing"
}

test_every_herdr_call_names_the_default_session() {
  new_case true
  layout
  desk open >/dev/null || fail "open failed"
  local bad out
  bad=$(grep -v -E '^(--session default |bridge |factory-pane |factory-tab |terminal |_add-)' "$FAKE_HERDR_CALLS" || true)
  [ -z "$bad" ] || fail "a Herdr call did not name the session: $bad"
  : > "$FAKE_HERDR_CALLS"
  HERDR_SESSION=other HERDR_SOCKET_PATH=/live.sock HERDR_PANE_ID=w9:p9 HERDR_TAB_ID=w9:t9 desk open >/dev/null \
    || fail "a run from inside another pane failed"
  bad=$(grep -v -E '^--session default ' "$FAKE_HERDR_CALLS" || true)
  [ -z "$bad" ] || fail "a run from inside another pane reached another session: $bad"
  # The live guard's session seam takes only an isolated fm-lab- session.
  local status=0
  : > "$FAKE_HERDR_CALLS"
  out=$(FM_DESK_SESSION=live desk open 2>&1) || status=$?
  expect_code 2 "$status" "a session seam naming a session that is not fm-lab- was accepted"
  assert_contains "$out" "FM_DESK_SESSION must name an fm-lab- Herdr session" "the session seam refusal was not said"
  [ ! -s "$FAKE_HERDR_CALLS" ] || fail "a refused session seam still called Herdr"
  pass "desk: every Herdr call names the default session"
}

# A restart brings the layout back with plain shells where the plugin panes and
# factory pages ran, and Herdr itself resumes the recorded first mate.
restored_session() {
  cat > "$FAKE_HERDR_STATE" <<'JSON'
{"session": "default", "running": true, "n": 50, "workspaces": [
 {"workspace_id": "w1", "label": "starship", "tabs": [
  {"tab_id": "w1:t1", "label": "1", "panes": [
   {"pane_id": "w1:p2", "tab_id": "w1:t1", "label": "Starship bridge", "cmd": ["-zsh"]},
   {"pane_id": "w1:p1", "tab_id": "w1:t1", "label": null, "cmd": ["-zsh"],
    "agent_session": {"agent": "claude", "kind": "id", "value": "abc"}},
   {"pane_id": "w1:p3", "tab_id": "w1:t1", "label": "Factories", "cmd": ["-zsh"]}]},
  {"tab_id": "w1:t4", "label": "Sample Shop", "panes": [
   {"pane_id": "w1:p4", "tab_id": "w1:t4", "label": null, "cmd": ["-zsh"]},
   {"pane_id": "w1:p5", "tab_id": "w1:t4", "label": null, "cmd": ["-zsh"]}]},
  {"tab_id": "w1:t6", "label": "Recipe Box", "panes": [
   {"pane_id": "w1:p6", "tab_id": "w1:t6", "label": null, "cmd": ["vim notes.md"]}]},
  {"tab_id": "w1:t7", "label": "Notes", "panes": [
   {"pane_id": "w1:p7", "tab_id": "w1:t7", "label": null, "cmd": ["-zsh"]}]}]},
 {"workspace_id": "w2", "label": "a worker", "tabs": [
  {"tab_id": "w2:t1", "label": "1", "panes": [
   {"pane_id": "w2:p1", "tab_id": "w2:t1", "label": null, "cmd": ["-zsh"]}]}]}]}
JSON
}

test_a_restored_session_gets_its_dead_panes_started_in_place() {
  new_case true
  layout
  restored_session
  printf '1 1 ttys001 herdr\n2 1 ttys002 herdr --session default\n3 1 ?? herdr server\n' > "$FAKE_PS"
  local out
  out=$(desk open) || fail "open failed: $out"
  assert_contains "$out" "start the Starship bridge again in its pane" "the dead bridge pane was not restarted"
  assert_contains "$out" "start the Factory pane again in its pane" "the dead Factory pane was not restarted"
  assert_contains "$out" "start the Sample Shop page again in its tab" "the dead Sample Shop page was not restarted"
  assert_contains "$out" "note: the Recipe Box tab is showing something else; it was left as it is" \
    "a tab running something else was not reported"
  assert_grep "pane run w1:p2 exec env FM_HOME=$FM_HOME HERDR_BIN_PATH=$FAKE/bin/herdr bash $FAKE/tools/fm-bridge-strip.sh run" \
    "$FAKE_HERDR_CALLS" "the bridge was not restarted inside its own pane"
  assert_grep "pane run w1:p4 exec env FM_HOME=$FM_HOME HERDR_BIN_PATH=$FAKE/bin/herdr bash $FAKE/tools/fm-factory-pane.sh run --factory sample-shop --origin-tab w1:t1" \
    "$FAKE_HERDR_CALLS" "the Sample Shop page was not restarted in the tab's first pane"
  assert_no_grep "pane run w1:p1 " "$FAKE_HERDR_CALLS" "the pane Herdr resumes the first mate in was typed into"
  assert_no_grep "pane run w1:p5 " "$FAKE_HERDR_CALLS" "a second pane of a factory tab was typed into"
  assert_no_grep "pane run w1:p6 " "$FAKE_HERDR_CALLS" "a pane running something else was typed into"
  assert_no_grep "w2" "$FAKE_HERDR_CALLS" "another workspace was touched"
  assert_no_regex ' create ' "$FAKE_HERDR_CALLS" "a restored session had something created"
  assert_equals "--session default pane close w1:p5" "$(grep ' close ' "$FAKE_HERDR_CALLS")" \
    "something besides the factory tab's leftover shell was closed"
  assert_no_grep "terminal open" "$FAKE_HERDR_CALLS" "views were opened although two clients already show the session"
  pass "desk: a restored session gets its dead panes started in place, and nothing else"
}

# A Factory pane the home keeps hidden (bin/fm-factory-pane.sh hide) is
# neither shown on a new desk nor started again on a restored one, while the
# rest of the desk, its factory tabs included, fills in as ever; once shown
# again, the next run brings it back.
test_a_factory_pane_kept_hidden_stays_away() {
  new_case true
  layout
  printf 'hidden\n' > "$FM_HOME/config/factory-pane"
  local out
  out=$(desk open) || fail "open failed: $out"
  assert_contains "$out" "done: show the Starship bridge" "the bridge did not show"
  assert_not_contains "$out" "Factory pane" "a hidden Factory pane was shown"
  assert_no_grep "factory-pane open" "$FAKE_HERDR_CALLS" "a hidden Factory pane was opened"
  assert_grep "factory-tab sample-shop" "$FAKE_HERDR_CALLS" "a factory tab did not open"
  new_case true
  layout
  restored_session
  printf '1 1 ttys001 herdr\n2 1 ttys002 herdr --session default\n3 1 ?? herdr server\n' > "$FAKE_PS"
  printf 'hidden\n' > "$FM_HOME/config/factory-pane"
  out=$(desk open) || fail "open failed: $out"
  assert_contains "$out" "start the Starship bridge again in its pane" "the dead bridge pane was not restarted"
  assert_not_contains "$out" "Factory pane" "a hidden Factory pane was started again"
  assert_no_grep "pane run w1:p3 " "$FAKE_HERDR_CALLS" "a hidden Factory pane's shell was typed into"
  rm "$FM_HOME/config/factory-pane"
  : > "$FAKE_HERDR_CALLS"
  out=$(desk open) || fail "open failed: $out"
  assert_contains "$out" "start the Factory pane again in its pane" "a Factory pane shown again did not come back"
  pass "desk: a Factory pane kept hidden stays away on a new and a restored desk, and comes back once shown"
}

# `starship fresh` checks first, needs a yes, and only then asks the first
# mate; a refusal is said in plain words and starts nothing.
test_a_fresh_session_from_the_desk_asks_first() {
  local out status
  new_case true
  out=$(desk fresh </dev/null 2>&1) && status=0 || status=$?
  expect_code 2 "$status" "with no terminal and no yes, fresh should start nothing"
  assert_contains "$out" "A fresh session needs a yes" "the missing yes is not said"
  assert_no_grep "handoff fresh ask" "$FAKE_HERDR_CALLS" "fresh asked the first mate without a yes"
  : > "$FAKE_HERDR_CALLS"
  out=$(desk fresh --yes 2>&1) || fail "fresh --yes failed: $out"
  assert_contains "$out" "The first mate saves what it learned" "the ask's words were not printed"
  assert_equals "handoff fresh check --from desk home=$FM_HOME
handoff fresh ask --from desk home=$FM_HOME" "$(cat "$FAKE_HERDR_CALLS")" "fresh did not check, then ask, for this home"
  : > "$FAKE_HERDR_CALLS"
  printf 'refused: The first mate is in away or quiet mode. Come back first, then start a fresh session.\n' > "$FM_HOME/fresh.check"
  out=$(desk fresh --yes 2>&1) && status=0 || status=$?
  expect_code 3 "$status" "a refusal should exit 3"
  assert_contains "$out" "The first mate is in away or quiet mode." "the refusal's words were not printed"
  assert_no_grep "handoff fresh ask" "$FAKE_HERDR_CALLS" "a refused check went on to ask"
  pass "desk: starship fresh checks first, needs a yes, and says each refusal in plain words"
}

test_a_session_that_is_not_running_is_started_before_any_view() {
  new_case false
  layout
  local out first_view started
  out=$(desk open) || fail "open failed: $out"
  assert_contains "$out" "  done: start Herdr" "open did not say Herdr was started"
  started=$(grep -n -- '--session default server' "$FAKE_HERDR_CALLS" | head -1 | cut -d: -f1)
  first_view=$(grep -n 'terminal open' "$FAKE_HERDR_CALLS" | head -1 | cut -d: -f1)
  [ -n "$started" ] || fail "Herdr was not started"
  [ -n "$first_view" ] && [ "$started" -lt "$first_view" ] || fail "a view opened before Herdr was started"
  [ "$(state_query 'len(st["workspaces"])')" = 1 ] || fail "the started session did not get exactly one workspace"
  pass "desk: a session that is not running is started before any view attaches"
}

test_views_count_the_clients_already_showing_the_session() {
  new_case true
  layout
  printf '7 1 ttys007 /opt/bin/herdr --session default\n8 1 ttys008 herdr --session other\n9 1 ?? herdr server\n' > "$FAKE_PS"
  desk open >/dev/null || fail "open failed"
  assert_no_grep "Big Profile" "$FAKE_HERDR_CALLS" "view 1 was opened although a client already shows the session"
  assert_grep "terminal open exec $FAKE/bin/herdr|Small Profile|10" "$FAKE_HERDR_CALLS" "the missing second view was not opened"
  pass "desk: views count only the clients already showing this session"
}

test_a_busy_first_pane_is_never_typed_into() {
  new_case true
  layout
  desk open >/dev/null || fail "first open failed"
  python3 - "$FAKE_HERDR_STATE" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
st["workspaces"][0]["tabs"][0]["panes"][0]["cmd"] = ["htop"]
json.dump(st, open(sys.argv[1], "w"))
PY
  : > "$FAKE_HERDR_CALLS"
  local out
  out=$(desk open) || fail "open failed"
  assert_no_grep "pane run" "$FAKE_HERDR_CALLS" "a pane running something else was typed into"
  assert_contains "$out" "nothing changed" "a busy first-mate pane was treated as missing"
  pass "desk: a pane running something other than a shell is never typed into"
}

# A restored shell counts as a bare shell while it is still starting, and a
# shell whose owner has typed ahead is still the foreground; only the screen
# tells them apart from a shell waiting at an empty prompt.
set_screens() {  # <pane id>=<screen> ...: give panes of the fake session what they show
  python3 - "$FAKE_HERDR_STATE" "$@" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
screens = dict(arg.split("=", 1) for arg in sys.argv[2:])
for w in st["workspaces"]:
    for t in w["tabs"]:
        for p in t["panes"]:
            if p["pane_id"] in screens:
                p["screen"] = screens[p["pane_id"]]
json.dump(st, open(sys.argv[1], "w"))
PY
}

test_a_pane_with_input_typed_after_its_prompt_is_left_alone() {
  new_case true
  layout
  restored_session
  printf '1 1 ttys001 herdr\n2 1 ttys002 herdr --session default\n' > "$FAKE_PS"
  python3 - "$FAKE_HERDR_STATE" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
del st["workspaces"][0]["tabs"][0]["panes"][1]["agent_session"]
json.dump(st, open(sys.argv[1], "w"))
PY
  set_screens "w1:p1=lars@mac ~ % vim -u NONE
" "w1:p2=lars@mac ~ % ls
" "w1:p4=❯ git status
"
  local out
  out=$(desk open) || fail "open failed: $out"
  assert_no_grep "pane run w1:p1 " "$FAKE_HERDR_CALLS" "the first mate was typed after input waiting in its pane"
  assert_no_grep "pane run w1:p2 " "$FAKE_HERDR_CALLS" "the bridge was typed after input waiting in its pane"
  assert_no_grep "pane run w1:p4 " "$FAKE_HERDR_CALLS" "a factory page was typed after input waiting in its pane"
  assert_contains "$out" "note: the first mate's pane has input waiting or no prompt yet; it was left alone" \
    "typed-ahead input in the first mate's pane was not reported"
  assert_contains "$out" "note: the Starship bridge's pane has input waiting or no prompt yet; it was left alone" \
    "typed-ahead input in the bridge's pane was not reported"
  assert_contains "$out" "note: the Sample Shop tab's pane has input waiting or no prompt yet; it was left alone" \
    "typed-ahead input in a factory tab's pane was not reported"
  assert_grep "pane run w1:p3 " "$FAKE_HERDR_CALLS" "a pane at an empty prompt was not restarted"
  pass "desk: a pane with input typed after its prompt is left alone and reported"
}

test_a_shell_still_starting_is_left_alone() {
  new_case true
  layout
  restored_session
  printf '1 1 ttys001 herdr\n2 1 ttys002 herdr --session default\n' > "$FAKE_PS"
  set_screens "w1:p3=" "w1:p4=Last login: Sun Nov 15 09:12:01 on ttys004

"
  local out
  out=$(desk open) || fail "open failed: $out"
  assert_no_grep "pane run w1:p3 " "$FAKE_HERDR_CALLS" "a Factory pane whose shell shows nothing yet was typed into"
  assert_no_grep "pane run w1:p4 " "$FAKE_HERDR_CALLS" "a factory page whose shell shows no prompt yet was typed into"
  assert_contains "$out" "note: the Factory pane's pane has input waiting or no prompt yet; it was left alone" \
    "a Factory pane with no prompt yet was not reported"
  assert_contains "$out" "note: the Sample Shop tab's pane has input waiting or no prompt yet; it was left alone" \
    "a factory tab with no prompt yet was not reported"
  assert_grep "pane run w1:p2 " "$FAKE_HERDR_CALLS" "a pane at an empty prompt was not restarted"
  pass "desk: a shell still starting, with no prompt yet, is left alone and reported"
}

test_a_restored_shell_is_given_time_to_reach_its_prompt() {
  new_case true
  layout
  restored_session
  printf '1 1 ttys001 herdr\n2 1 ttys002 herdr --session default\n' > "$FAKE_PS"
  # Just after a restart every restored shell runs its startup at once: the
  # bridge's pane shows nothing for its first reads, then its prompt.
  python3 - "$FAKE_HERDR_STATE" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
bridge = st["workspaces"][0]["tabs"][0]["panes"][0]
bridge["screens"] = ["", "", "Last login: Sun Nov 15 09:12:01 on ttys004\n", "", "lars@mac ~ % \n"]
json.dump(st, open(sys.argv[1], "w"))
PY
  : > "$FAKE_PS"
  local out revive view
  # The desk stops waiting as soon as the prompt shows, so a generous limit
  # costs nothing here and keeps a slow, loaded machine from running it out.
  out=$(FM_DESK_WAIT=60 desk open) || fail "open failed: $out"
  assert_contains "$out" "start the Starship bridge again in its pane" "a shell that reached its prompt late was not restarted"
  revive=$(grep -n "pane run w1:p2 " "$FAKE_HERDR_CALLS" | head -1 | cut -d: -f1)
  view=$(grep -n "terminal open" "$FAKE_HERDR_CALLS" | head -1 | cut -d: -f1)
  [ -n "$revive" ] && [ -n "$view" ] && [ "$revive" -lt "$view" ] \
    || fail "a view opened while a restored shell was still starting"
  assert_not_contains "$out" "the Starship bridge's pane has input waiting" "a shell still starting was given up on"
  pass "desk: a restored shell is given time to reach its prompt, and views wait for it"
}

# A shell whose startup file runs a command directly (a slow tool, a
# sleep) shows that command, not the shell, in its foreground while the screen
# is still empty; it is starting too, not busy.
test_a_restored_shell_running_a_startup_command_is_waited_for() {
  new_case true
  layout
  restored_session
  python3 - "$FAKE_HERDR_STATE" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
main, shop = st["workspaces"][0]["tabs"][0], st["workspaces"][0]["tabs"][1]
del main["panes"][1]["agent_session"]
for pane in main["panes"] + shop["panes"][:1]:
    pane["startup"] = {"cmd": "sleep 6", "reads": 3}
json.dump(st, open(sys.argv[1], "w"))
PY
  : > "$FAKE_PS"
  local out pane revive view
  out=$(FM_DESK_WAIT=60 desk open) || fail "open failed: $out"
  assert_contains "$out" "start the first mate (firstmate claude-opus)" "a first mate pane running its startup was given up on"
  assert_contains "$out" "start the Starship bridge again in its pane" "a bridge pane running its startup was given up on"
  assert_contains "$out" "start the Factory pane again in its pane" "a Factory pane running its startup was given up on"
  assert_contains "$out" "start the Sample Shop page again in its tab" "a factory page running its startup was given up on"
  assert_not_contains "$out" "has input waiting or no prompt yet" "a pane that finished its startup was reported as left alone"
  view=$(grep -n "terminal open" "$FAKE_HERDR_CALLS" | head -1 | cut -d: -f1)
  for pane in w1:p1 w1:p2 w1:p3 w1:p4; do
    revive=$(grep -n "pane run $pane " "$FAKE_HERDR_CALLS" | head -1 | cut -d: -f1)
    [ -n "$revive" ] && [ -n "$view" ] && [ "$revive" -lt "$view" ] \
      || fail "a view opened before $pane finished its startup and was started"
  done
  pass "desk: a restored shell running a startup command is waited for, and views wait for it"
}

# open-tab splits a live copy of each running worker beside a factory's page,
# and Herdr brings those copies back as plain shells after a restart.
test_a_restored_factory_tab_gets_its_worker_copies_back() {
  new_case true
  layout
  restored_session
  printf '1 1 ttys001 herdr\n2 1 ttys002 herdr --session default\n' > "$FAKE_PS"
  printf 'sample-shop=shop-search\n' > "$FAKE_FACTORY_JOBS"
  python3 - "$FAKE_HERDR_STATE" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
shop = st["workspaces"][0]["tabs"][1]
shop["panes"] += [{"pane_id": "w1:p8", "tab_id": "w1:t4", "label": None, "cmd": ["-zsh"]},
                  {"pane_id": "w1:p9", "tab_id": "w1:t4", "label": None, "cmd": ["-zsh"], "screen": "lars@mac ~ % ls\n"}]
json.dump(st, open(sys.argv[1], "w"))
PY
  local out page closed workers
  out=$(desk open) || fail "open failed: $out"
  assert_contains "$out" "start the Sample Shop page again in its tab" "the dead Sample Shop page was not restarted"
  assert_grep "pane close w1:p5" "$FAKE_HERDR_CALLS" "a leftover idle shell beside the page was not closed"
  assert_grep "pane close w1:p8" "$FAKE_HERDR_CALLS" "a second leftover idle shell beside the page was not closed"
  assert_no_grep "pane close w1:p9" "$FAKE_HERDR_CALLS" "a leftover shell holding typed-ahead input was closed"
  assert_contains "$out" "note: a leftover pane in the Sample Shop tab is not a shell waiting at an empty prompt; it was left open" \
    "a leftover shell holding typed-ahead input was not reported"
  page=$(grep -n "pane run w1:p4 " "$FAKE_HERDR_CALLS" | head -1 | cut -d: -f1)
  closed=$(grep -n "pane close w1:p5" "$FAKE_HERDR_CALLS" | head -1 | cut -d: -f1)
  workers=$(grep -n "factory-workers sample-shop page=w1:p4" "$FAKE_HERDR_CALLS" | head -1 | cut -d: -f1)
  [ -n "$page" ] && [ -n "$closed" ] && [ -n "$workers" ] && [ "$page" -lt "$closed" ] && [ "$closed" -lt "$workers" ] \
    || fail "the page, the leftover shells and the worker copies were not handled in that order"
  assert_equals "page|-zsh|bash x/fm-factory-pane.sh follow shop-search" \
    "$(state_query '"|".join("page" if "fm-factory-pane.sh run" in p["cmd"][0] else p["cmd"][0] for p in st["workspaces"][0]["tabs"][1]["panes"])')" \
    "the Sample Shop tab is not its page, the kept shell and one worker copy"
  assert_equals "--session default pane close w1:p5
--session default pane close w1:p8" "$(grep ' close ' "$FAKE_HERDR_CALLS")" "a pane outside the restarted factory tab was closed"
  : > "$FAKE_HERDR_CALLS"
  out=$(desk open) || fail "second open failed: $out"
  assert_contains "$out" "The desk was already open; nothing changed." "a second run after the restart changed something"
  assert_no_grep "factory-workers" "$FAKE_HERDR_CALLS" "worker copies were added again to a tab whose page runs"
  pass "desk: a restored factory tab gets its leftover idle shells closed and its worker copies back"
}

# Only the panes the desk would type into or close are waited for.
test_a_pane_the_desk_would_not_touch_never_makes_it_wait() {
  new_case true
  layout
  desk open >/dev/null || fail "first open failed"
  python3 - "$FAKE_HERDR_STATE" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
tabs = st["workspaces"][0]["tabs"]
for tab, pid in ((tabs[0], "x:p1"), (tabs[1], "x:p2")):
    tab["panes"].append({"pane_id": pid, "tab_id": tab["tab_id"], "label": None, "cmd": ["-zsh"],
                         "screen": "lars@mac ~ % ls\n"})
json.dump(st, open(sys.argv[1], "w"))
PY
  : > "$FAKE_HERDR_CALLS"
  local out
  out=$(FM_DESK_WAIT=20 desk open) || fail "open failed: $out"
  # Waiting reads the desk again every second; a run that does not wait reads it once.
  assert_equals "1" "$(grep -c 'session list' "$FAKE_HERDR_CALLS")" \
    "the desk waited on shells it would neither type into nor close"
  assert_contains "$out" "The desk was already open; nothing changed." "a shell the desk does not touch changed the run"
  assert_no_regex ' (run|close) ' "$FAKE_HERDR_CALLS" "a shell holding typed-ahead input was typed into or closed"
  pass "desk: a shell the desk would not type into or close never makes it wait"
}

test_the_sidebar_setting_changes_only_its_own_line() {
  new_case true
  layout
  desk open >/dev/null || fail "open failed"
  assert_equals '[ui]
sidebar_start_collapsed = true
window_title = "desk"

[theme]
name = "tokyo-night"' "$(cat "$HERDR_CONFIG_PATH")" "the sidebar line was not added under [ui] alone"
  sed -i.bak 's/^sidebar = collapsed$/sidebar = open/' "$FM_HOME/config/desk-layout"
  desk open >/dev/null || fail "second open failed"
  assert_grep "sidebar_start_collapsed = false" "$HERDR_CONFIG_PATH" "an existing sidebar line was not changed in place"
  [ "$(grep -c sidebar_start_collapsed "$HERDR_CONFIG_PATH")" = 1 ] || fail "the sidebar line was duplicated"
  printf 'onboarding = false\n' > "$HERDR_CONFIG_PATH"
  sed -i.bak '/^sidebar = /d' "$FM_HOME/config/desk-layout"
  desk open >/dev/null || fail "third open failed"
  assert_equals 'onboarding = false' "$(cat "$HERDR_CONFIG_PATH")" "Herdr's config changed without a sidebar setting"
  sed -i.bak '1i\
sidebar = collapsed
' "$FM_HOME/config/desk-layout"
  desk open >/dev/null || fail "fourth open failed"
  assert_equals 'onboarding = false

[ui]
sidebar_start_collapsed = true' "$(cat "$HERDR_CONFIG_PATH")" "a config without [ui] did not get one"
  pass "desk: the sidebar setting changes only its own line of Herdr's config"
}

test_a_bad_or_missing_layout_stops_with_the_reason() {
  new_case true
  local out status
  out=$(desk open 2>&1); status=$?
  expect_code 2 "$status" "a missing layout"
  assert_contains "$out" "starship layout --save" "a missing layout did not say how to write one"
  printf 'workspace = starship\nview = Big | huge\n' > "$FM_HOME/config/desk-layout"
  out=$(desk open 2>&1); status=$?
  expect_code 2 "$status" "a bad view size"
  assert_contains "$out" "line 2: a view's font size is a whole number" "a bad line was not named"
  printf 'workspace = starship\ntab = Sample Shop | page sample-shop\n' > "$FM_HOME/config/desk-layout"
  out=$(desk open 2>&1); status=$?
  expect_code 2 "$status" "a bad tab"
  printf 'workspace = starship\nworkspace = other\n' > "$FM_HOME/config/desk-layout"
  out=$(desk open 2>&1); status=$?
  expect_code 2 "$status" "a setting given twice"
  assert_contains "$out" "workspace is set twice" "a repeated setting was not named"
  printf 'workspace = starship\nterminal = xterm\n' > "$FM_HOME/config/desk-layout"
  out=$(desk open 2>&1); status=$?
  expect_code 2 "$status" "an unknown terminal app"
  assert_contains "$out" "line 2: terminal is Terminal or Ghostty" "an unknown terminal app was not named"
  [ ! -s "$FAKE_HERDR_CALLS" ] || fail "a bad layout still reached Herdr"
  pass "desk: a bad or missing layout stops before Herdr with the reason"
}

test_layout_reads_the_running_desk_back() {
  new_case true
  layout
  desk open >/dev/null || fail "open failed"
  mkdir -p "$FM_HOME/state/factory/tabs"
  local shop recipes
  shop=$(state_query 'next(t["tab_id"] for t in st["workspaces"][0]["tabs"] if t["label"] == "Sample Shop")')
  recipes=$(state_query 'next(t["tab_id"] for t in st["workspaces"][0]["tabs"] if t["label"] == "Recipe Box")')
  # The factory's own tab records name each tab and the session it lives in;
  # a record from another session names the same tab id in vain.
  printf '%s\n/fake/default.sock\n' "$shop" > "$FM_HOME/state/factory/tabs/sample-shop"
  printf '%s\n/fake/default.sock\n' "$recipes" > "$FM_HOME/state/factory/tabs/recipe-box"
  printf '%s\n/fake/other.sock\n' "$shop" > "$FM_HOME/state/factory/tabs/garden-journal"
  printf '/dev/ttys100\tBig Profile\t13.0\n/dev/ttys101\tSmall Profile\t10\n/dev/ttys555\tBasic\t11\n' > "$FAKE_TERMINAL_TABS"
  local out
  out=$(desk layout) || fail "layout failed"
  assert_contains "$out" "workspace = starship
sidebar = collapsed
firstmate = firstmate claude-opus
tab = Sample Shop | factory sample-shop
tab = Recipe Box | factory recipe-box
tab = Notes
view = Big Profile | 13
view = Small Profile | 10" "layout did not read the desk back"
  assert_not_contains "$out" "Basic" "layout listed a Terminal tab that shows no Herdr client"
  printf '%s\n' "$out" > "$FM_HOME/config/desk-layout"
  : > "$FAKE_HERDR_CALLS"
  out=$(desk open) || fail "open on the read-back layout failed"
  assert_contains "$out" "nothing changed" "the read-back layout does not describe the running desk"
  pass "desk: layout reads the running desk back as a layout that opens it unchanged"
}

# Run from inside a Herdr pane, the desk hands a view none of that pane's
# environment: a Herdr client that inherits it refuses to start as nested.
test_views_open_in_ghostty_with_a_clean_environment() {
  new_case true
  layout "terminal = ghostty"
  local out env_log="$FAKE_HERDR_CALLS.env"
  out=$(HERDR_ENV=1 HERDR_PANE_ID=w:p9 TERM_PROGRAM=herdr TERM_PROGRAM_VERSION=0.9 FM_HERDR_PROJECT_KEY=x \
    desk open) || fail "open failed: $out"
  assert_contains "$out" "done: open view 1 in Ghostty (size 13)" "open did not name the Ghostty view"
  assert_contains "$out" "Ghostty has no Terminal profiles" "open did not say the profiles go unused"
  assert_grep "ghostty open -na Ghostty --args --quit-after-last-window-closed=true --window-save-state=never --font-size=13 -e $FAKE/bin/herdr" \
    "$FAKE_HERDR_CALLS" "view 1 did not open as a Ghostty instance attached to Herdr"
  assert_grep "--font-size=10 -e $FAKE/bin/herdr" "$FAKE_HERDR_CALLS" "view 2 did not open with its font size"
  assert_no_grep "terminal open" "$FAKE_HERDR_CALLS" "a view opened in Terminal although the layout names Ghostty"
  [ "$(grep -c '^--$' "$env_log")" = 2 ] || fail "Ghostty was not opened once per view"
  assert_no_regex "^(HERDR_ENV|HERDR_PANE_ID|HERDR_BIN_PATH|TERM_PROGRAM|FM_HERDR_)" "$env_log" \
    "a view inherited the environment of the Herdr pane the desk ran from"
  assert_grep "HERDR_CONFIG_PATH=$HERDR_CONFIG_PATH" "$env_log" "a view lost the Herdr config path"
  assert_grep "HOME=$HOME" "$env_log" "a view lost the ordinary environment"
  : > "$FAKE_HERDR_CALLS"
  out=$(desk open) || fail "second open failed"
  assert_contains "$out" "nothing changed" "a second open did not count the Ghostty views"
  # A Terminal tab on a Ghostty view's tty would show up if layout asked Terminal.
  awk 'NR == 3 { printf "/dev/%s\tBasic\t11\n", $3 }' "$FAKE_PS" > "$FAKE_TERMINAL_TABS"
  [ -s "$FAKE_TERMINAL_TABS" ] || fail "the fake Terminal tab for a Ghostty view was not written"
  out=$(desk layout) || fail "layout failed"
  assert_contains "$out" "terminal = Ghostty" "layout did not keep the terminal app"
  assert_contains "$out" "view = | 13
view = | 10" "layout did not read the Ghostty views back with their font sizes"
  assert_not_contains "$out" "Basic" "layout asked Terminal about Ghostty views"
  pass "desk: views open in Ghostty with their font size and without the Herdr pane's environment"
}

# A new Ghostty instance can be slow to start its Herdr client. Its window is
# already a view, so a run that meets it opens only the views still missing,
# rather than a second copy of the slow one: three views stay three windows.
test_a_slow_ghostty_view_is_never_opened_twice() {
  new_case true
  layout "terminal = ghostty
view = | 11"
  local out
  out=$(FAKE_GHOSTTY_SLOW=1 FM_DESK_WAIT=1 desk open 2>&1) && fail "open did not report the slow view: $out"
  assert_contains "$out" "view 1 in Ghostty (size 13) opened, but no Herdr client showed up in it" \
    "open did not name the view whose client is slow"
  [ "$(grep -c 'ghostty open' "$FAKE_HERDR_CALLS")" = 1 ] || fail "the first run did not open exactly one view"
  # Run again while that first window's client has still not started.
  out=$(desk open) || fail "the second open failed: $out"
  assert_not_contains "$out" "open view 1 " "a second run opened the slow view again"
  assert_contains "$out" "done: open view 2 in Ghostty (size 10)
  done: open view 3 in Ghostty (size 11)" "a second run did not open only the missing views"
  [ "$(grep -c 'ghostty open' "$FAKE_HERDR_CALLS")" = 3 ] || fail "three views did not open exactly three windows"
  cat "$FAKE_PS.later" >> "$FAKE_PS"
  out=$(desk open) || fail "the third open failed: $out"
  assert_contains "$out" "nothing changed" "a run after the slow client started changed something"
  [ "$(grep -c 'ghostty open' "$FAKE_HERDR_CALLS")" = 3 ] || fail "a window opened once every view was there"
  pass "desk: a Ghostty view whose client is slow to start is never opened twice"
}

test_terminal_without_24_bit_color_is_named_in_a_note() {
  new_case true
  layout
  local out note="Terminal on this macOS shows no 24-bit color"
  out=$(FM_DESK_MACOS=14.6 desk open) || fail "open failed"
  assert_contains "$out" "$note" "open on macOS 14 did not say Terminal shows no 24-bit color"
  : > "$FAKE_PS"
  out=$(FM_DESK_MACOS=26.0 desk open) || fail "open failed"
  assert_not_contains "$out" "$note" "open on a macOS whose Terminal shows 24-bit color still noted it"
  out=$(FM_DESK_MACOS=14.6 desk open) || fail "open failed"
  assert_not_contains "$out" "$note" "the note showed although no view was opened"
  pass "desk: Terminal without 24-bit color is named only when a view opens in it"
}

# open-tab names a factory's tab after the registry, which need not match the
# layout's label; the tab open-tab recorded is that factory's tab all the same.
test_a_factory_tab_is_found_by_its_record_whatever_its_label() {
  new_case true
  printf 'tab = Shop | factory sample-shop\n' > "$FM_HOME/config/desk-layout"
  local out
  out=$(desk open) || fail "first open failed: $out"
  assert_not_contains "$out" "has not shown up yet" "the opened factory tab was not recognised"
  assert_equals "1|Sample Shop" "$(state_query '"|".join(t["label"] for t in st["workspaces"][0]["tabs"])')" \
    "the factory tab was not opened once"
  : > "$FAKE_HERDR_CALLS"
  out=$(desk open) || fail "second open failed: $out"
  assert_contains "$out" "The desk was already open; nothing changed." "a factory tab labelled otherwise was opened again"
  assert_no_grep "factory-tab" "$FAKE_HERDR_CALLS" "open-tab ran again for a tab that is open"
  pass "desk: a factory tab is found by open-tab's record, whatever the layout labels it"
}

test_a_workspace_the_desk_creates_gets_its_main_tab_named() {
  new_case true
  layout "main = Bridge"
  local out
  out=$(desk open) || fail "open failed: $out"
  assert_grep "tab rename w:t2 Bridge" "$FAKE_HERDR_CALLS" "the new workspace's first tab was not named after main"
  assert_equals "Bridge|Sample Shop|Recipe Box|Notes" "$(state_query '"|".join(t["label"] for t in st["workspaces"][0]["tabs"])')" \
    "the main tab is not the first tab, named after main"
  assert_equals "firstmate claude-opus|Starship bridge|Factories" \
    "$(state_query '"|".join(p.get("label") or p["cmd"][0] for p in st["workspaces"][0]["tabs"][0]["panes"])')" \
    "the named main tab is not the first mate, the bridge and the Factory pane"
  : > "$FAKE_HERDR_CALLS"
  out=$(desk open) || fail "second open failed: $out"
  assert_contains "$out" "The desk was already open; nothing changed." "a second run with main set changed something"
  pass "desk: a workspace the desk creates gets its first tab named after main, and a second run changes nothing"
}

test_an_existing_tab_is_never_renamed_to_main() {
  new_case true
  layout
  desk open >/dev/null || fail "first open failed"
  printf 'main = Bridge\n' >> "$FM_HOME/config/desk-layout"
  : > "$FAKE_HERDR_CALLS"
  local out
  out=$(desk open) || fail "open with main set failed: $out"
  assert_contains "$out" "The desk was already open; nothing changed." "main set without a tab carrying it did not fall back to the first tab"
  assert_no_grep "rename" "$FAKE_HERDR_CALLS" "an existing tab was renamed"
  assert_equals "1" "$(state_query 'st["workspaces"][0]["tabs"][0]["label"]')" "the existing first tab lost its label"
  pass "desk: main falls back to the first tab and never renames an existing one"
}

test_a_renamed_main_tab_that_is_not_first_is_found_by_its_label() {
  new_case true
  cat > "$FAKE_HERDR_STATE" <<'JSON'
{"session": "default", "running": true, "n": 50, "workspaces": [
 {"workspace_id": "w1", "label": "starship", "tabs": [
  {"tab_id": "w1:t1", "label": "Scratch", "panes": [
   {"pane_id": "w1:p1", "tab_id": "w1:t1", "label": null, "cmd": ["-zsh"]}]},
  {"tab_id": "w1:t2", "label": "Bridge", "panes": [
   {"pane_id": "w1:p2", "tab_id": "w1:t2", "label": "Starship bridge", "cmd": ["bash ../../bin/fm-bridge-strip.sh run"]},
   {"pane_id": "w1:p3", "tab_id": "w1:t2", "label": null, "cmd": ["firstmate claude-opus"]},
   {"pane_id": "w1:p4", "tab_id": "w1:t2", "label": "Factories", "cmd": ["bash ../../bin/fm-factory-pane.sh run"]}]}]}]}
JSON
  printf 'main = Bridge\nfirstmate = firstmate claude-opus\ntab = Scratch\n' > "$FM_HOME/config/desk-layout"
  local out
  out=$(desk open) || fail "open failed: $out"
  assert_contains "$out" "The desk was already open; nothing changed." "a renamed main tab that is not first was not found"
  assert_no_regex ' (run|rename|create) ' "$FAKE_HERDR_CALLS" "the desk acted on a desk that is already open"
  out=$(desk layout) || fail "layout failed"
  assert_contains "$out" "main = Bridge" "layout did not name the main tab"
  assert_contains "$out" "tab = Scratch" "layout did not list the first tab beside the main tab"
  assert_not_contains "$out" "tab = Bridge" "layout listed the main tab as another tab"
  printf '%s\n' "$out" > "$FM_HOME/config/desk-layout"
  : > "$FAKE_HERDR_CALLS"
  out=$(desk open) || fail "open on the read-back layout failed: $out"
  assert_contains "$out" "nothing changed" "the read-back layout with main does not describe the running desk"
  pass "desk: a renamed main tab that is not first is found by its label and read back by layout"
}

test_install_command_links_starship_and_keeps_a_foreign_one() {
  new_case true
  local dir="$C/localbin" out status py
  py=$(command -v python3)
  # Another `starship` on PATH, such as the starship.rs shell prompt, is never
  # hidden behind the link nor left to hide it.
  mkdir -p "$C/prompt"; printf '#!/bin/sh\necho prompt\n' > "$C/prompt/starship"; chmod +x "$C/prompt/starship"
  out=$(PATH="$C/prompt:/usr/bin:/bin" FM_DESK_COMMAND_DIR="$dir" "$py" "$DESK" install-command 2>&1); status=$?
  expect_code 1 "$status" "another starship on PATH"
  assert_contains "$out" "is already on PATH ($C/prompt/starship)" "the starship on PATH was not named"
  [ ! -e "$dir/starship" ] && [ ! -L "$dir/starship" ] || fail "install-command linked over another starship on PATH"
  [ -L "$dir/onboard-starship" ] || fail "another starship on PATH kept onboard-starship from being linked"
  out=$(PATH="/usr/bin:/bin" FM_DESK_COMMAND_DIR="$dir" "$py" "$DESK" install-command) || fail "install-command failed: $out"
  [ -L "$dir/starship" ] || fail "install-command made no link"
  assert_equals "$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$DESK")" \
    "$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$dir/starship")" "the link does not point at the desk"
  out=$(PATH="$dir:/usr/bin:/bin" FM_DESK_COMMAND_DIR="$dir" "$py" "$DESK" install-command) \
    || fail "a second install-command failed"
  assert_contains "$out" "\`starship\` is already in place" "a second install-command did not see its own link"
  rm "$dir/starship"; printf 'other\n' > "$dir/starship"
  out=$(PATH="/usr/bin:/bin" FM_DESK_COMMAND_DIR="$dir" "$py" "$DESK" install-command 2>&1); status=$?
  expect_code 1 "$status" "a foreign starship"
  assert_equals "other" "$(cat "$dir/starship")" "a foreign starship command was replaced"
  pass "desk: install-command links starship and never replaces or shadows another one"
}

# Off macOS there is no Terminal to ask: layout reads the session without it
# and lists no Terminal views, where it used to fail on the missing osascript.
test_layout_off_macos_never_asks_terminal() {
  new_case true
  layout
  desk open >/dev/null || fail "open failed"
  printf '/dev/ttys100\tBig Profile\t13\n' > "$FAKE_TERMINAL_TABS"
  local out status
  out=$(FM_DESK_MACOS="" FM_DESK_OSASCRIPT="$C/no-such-osascript" desk layout 2>&1); status=$?
  expect_code 0 "$status" "layout off macOS"
  assert_contains "$out" "workspace = starship
sidebar = collapsed
firstmate = firstmate claude-opus" "layout off macOS did not read the session"
  assert_not_contains "$out" "view =" "layout off macOS listed Terminal views"
  assert_not_contains "$out" "could not be asked" "layout off macOS still asked Terminal"
  pass "desk: layout off macOS never asks Terminal"
}

# `layout --save` writes the layout file only once the reading succeeded, so a
# failed reading never leaves an empty file the way `layout > file` did.
test_layout_save_writes_the_file_only_on_success() {
  new_case false
  local path="$FM_HOME/config/desk-layout" out status
  out=$(desk layout --save 2>&1); status=$?
  expect_code 1 "$status" "saving a layout while Herdr is not running"
  [ ! -e "$path" ] || fail "a failed layout --save left a file at $path"
  new_case true
  layout
  desk open >/dev/null || fail "open failed"
  path="$FM_HOME/config/desk-layout"
  printf 'workspace = starship\nfirstmate = firstmate claude-opus\n' > "$path"
  out=$(FM_DESK_MACOS="" FM_DESK_OSASCRIPT="$C/no-such-osascript" desk layout --save 2>&1) \
    || fail "layout --save failed: $out"
  assert_contains "$out" "$path" "layout --save did not say where it wrote"
  assert_contains "$(cat "$path")" "workspace = starship
sidebar = collapsed
firstmate = firstmate claude-opus
tab = Sample Shop | factory sample-shop" "layout --save did not write the reading"
  : > "$FAKE_HERDR_CALLS"
  out=$(desk open) || fail "open on the saved layout failed"
  assert_contains "$out" "nothing changed" "the saved layout does not describe the running desk"
  pass "desk: layout --save writes the file only on success"
}

# A new home has never linked the bridge or Factory pane plugins into Herdr;
# the desk installs a missing one before it shows that pane, and only then.
test_missing_plugins_are_installed_before_their_panes_show() {
  new_case true
  layout
  python3 - "$FAKE_HERDR_STATE" <<'PY'
import json, sys
st = json.load(open(sys.argv[1])); st["plugins"] = []; json.dump(st, open(sys.argv[1], "w"))
PY
  local out
  out=$(desk open) || fail "open failed: $out"
  assert_contains "$out" "  done: install the Starship bridge plugin
  done: show the Starship bridge
  done: install the Factory pane plugin
  done: show the Factory pane" "open did not install each missing plugin before showing its pane"
  grep -qx "bridge install pane=" "$FAKE_HERDR_CALLS" || fail "the bridge plugin was not installed outside any pane"
  grep -qx "factory-pane install pane=" "$FAKE_HERDR_CALLS" || fail "the Factory pane plugin was not installed outside any pane"
  : > "$FAKE_HERDR_CALLS"
  out=$(desk open) || fail "second open failed"
  assert_contains "$out" "nothing changed" "a second open did not see the installed plugins"
  assert_no_grep "install" "$FAKE_HERDR_CALLS" "a second open installed a plugin again"
  pass "desk: a missing plugin is installed before its pane shows"
}

# onboard-starship is a new person's first start: with no key pressed it
# brings up the whole desk (Herdr, the first mate, the bridge strip and the
# Factory pane), the plain-language web page, and on a Mac one Terminal
# window on the desk, opened last so it is in front for Claude Code's first
# questions; it ends with a starter layout that plain `starship` then opens as is.
test_onboard_brings_up_the_whole_desk_and_the_web_page_at_once() {
  new_case false
  local out path="$FM_HOME/config/desk-layout"
  out=$(desk onboard < /dev/null) || fail "onboard failed: $out"
  assert_contains "$out" "  done: start Herdr
  done: create the workspace starship
  done: start the first mate (cd " "onboard did not start Herdr with the first mate"
  assert_contains "$out" "  done: show the Starship bridge" "onboard did not show the bridge strip"
  assert_contains "$out" "  done: show the Factory pane" "onboard did not show the Factory pane"
  assert_contains "$out" "  done: open your Starship web page" "onboard did not open the web page"
  assert_contains "$out" "  done: open view 1 in Terminal" "onboard did not open a window on a Mac"
  assert_not_contains "$out" "Press Enter" "onboard waited for a key"
  assert_grep "web open home=$FM_HOME" "$FAKE_HERDR_CALLS" "the web page was not opened for this home"
  local web view
  web=$(grep -n "^web open" "$FAKE_HERDR_CALLS" | cut -d: -f1)
  view=$(grep -n "^terminal open" "$FAKE_HERDR_CALLS" | cut -d: -f1)
  [ -n "$web" ] && [ -n "$view" ] && [ "$web" -lt "$view" ] || fail "the Terminal window did not open after the web page"
  assert_contains "$(cat "$path")" "workspace = starship
firstmate = cd $ROOT && FM_HOME=$FM_HOME bin/fm-primary.sh opus
view =" "the starter layout is not the desk onboarding built"
  : > "$FAKE_HERDR_CALLS"
  out=$(desk open) || fail "open on the starter layout failed: $out"
  assert_contains "$out" "nothing changed" "the starter layout does not describe the desk onboarding built"
  pass "desk: onboard brings up the whole desk and the web page at once, and leaves a layout starship opens unchanged"
}

# A running web page is never opened a second time, a web page that cannot
# start is a note rather than a failure, and an existing layout means the
# home is set up, so onboard changes nothing at all.
test_onboard_never_duplicates_what_is_already_there() {
  new_case false
  local out
  : > "$FAKE_WEB_RUNNING"
  out=$(desk onboard < /dev/null) || fail "onboard failed: $out"
  assert_contains "$out" "your Starship web page is already running; it was left as it is" "a running web page was not named"
  assert_no_grep "^web open" "$FAKE_HERDR_CALLS" "a running web page was opened again"
  rm -f "$FM_HOME/config/desk-layout" "$FAKE_WEB_RUNNING"
  : > "$FAKE_HERDR_CALLS"
  out=$(FAKE_WEB_FAILS=1 desk onboard < /dev/null) || fail "a web page that cannot start failed onboarding: $out"
  assert_contains "$out" "note: your Starship web page did not open" "a web page that cannot start was not named"
  assert_no_regex ' (workspace create|pane run) ' "$FAKE_HERDR_CALLS" "a second onboard redid the desk"
  [ -e "$FM_HOME/config/desk-layout" ] || fail "onboard did not write the layout although the desk is up"
  printf 'workspace = mine\n' > "$FM_HOME/config/desk-layout"
  : > "$FAKE_HERDR_CALLS"
  out=$(desk onboard < /dev/null) || fail "onboard with a layout failed: $out"
  assert_contains "$out" "Your desk is already set up" "onboard did not see the existing layout"
  assert_equals "workspace = mine" "$(cat "$FM_HOME/config/desk-layout")" "onboard changed an existing layout"
  [ ! -s "$FAKE_HERDR_CALLS" ] || fail "onboard reached Herdr or the web page although the desk is set up"
  pass "desk: onboard never opens a running web page again, survives one that cannot start, and leaves a set-up home alone"
}

# Off a Mac there is no Terminal window to open: the desk still comes up,
# the web page opens in a browser when there is one, its address is printed
# when there is none, and onboarding says how to see the first mate.
test_onboard_off_macos_brings_up_the_desk_and_the_web_page() {
  new_case false
  local out
  out=$(FM_DESK_MACOS="" desk onboard < /dev/null) || fail "onboard off macOS failed: $out"
  assert_contains "$out" "  done: start the first mate" "off macOS onboard did not start the first mate"
  assert_contains "$out" "  done: show the Starship bridge" "off macOS onboard did not show the bridge strip"
  assert_not_contains "$out" "open view" "off macOS onboarding opened a Terminal window"
  assert_contains "$out" "  done: open your Starship web page" "off macOS onboarding did not open the web page"
  assert_grep "web open home=$FM_HOME" "$FAKE_HERDR_CALLS" "off macOS the web page was not opened for this home"
  assert_contains "$out" "Open another terminal window and type \`herdr\` to see your first mate." "off macOS onboard did not say how to see the first mate"
  assert_not_contains "$(cat "$FM_HOME/config/desk-layout")" "view =" "off macOS the starter layout names a window"
  rm -f "$FM_HOME/config/desk-layout" "$FAKE_WEB_RUNNING"
  out=$(FM_DESK_MACOS="" FAKE_WEB_NO_BROWSER=1 desk onboard < /dev/null) || fail "onboard with no browser failed: $out"
  assert_contains "$out" "  note: no browser opened here; your Starship web page runs on this machine at http://127.0.0.1:8765/?code=fake, an address that opens only on this machine, and its sign-in link expires after two minutes" "with no browser onboarding did not print the web page's address"
  assert_not_contains "$out" "done: open your Starship web page" "with no browser onboarding claimed the web page opened"
  [ -e "$FM_HOME/config/desk-layout" ] || fail "with no browser onboarding did not finish"
  pass "desk: off macOS onboard brings up the desk, opens the web page or prints its address"
}

test_onboard_starship_runs_onboarding_by_its_name() {
  new_case false
  local dir="$C/localbin" out
  out=$(PATH="/usr/bin:/bin" FM_DESK_COMMAND_DIR="$dir" python3 "$DESK" install-command) || fail "install-command failed: $out"
  [ -L "$dir/onboard-starship" ] || fail "install-command did not link onboard-starship"
  out=$("$dir/onboard-starship" < /dev/null) || fail "onboard-starship failed: $out"
  assert_contains "$out" "  done: start the first mate" "onboard-starship did not start onboarding"
  rm -f "$FM_HOME/config/desk-layout"
  out=$(desk open 2>&1)
  assert_contains "$out" "run \`onboard-starship\` to set your desk up" "a missing layout does not point at onboard-starship"
  pass "desk: onboard-starship runs onboarding, and a missing layout points at it"
}

# After a reboot Herdr brings the first mate back itself, as plain
# `claude --resume <id>`: none of the profile the layout names, so Claude Code's
# own permission mode and no status bar. A real process stands in for that
# resumed session; Herdr shows it only after a few reads, as it types the resume
# into the restored shell a moment after its server starts.
rebooted_session() {  # <running:true|false> [agent status]
  python3 - "$FAKE_HERDR_STATE" "$1" "${2:-idle}" <<'PY'
import json, sys
st = {"session": "default", "running": sys.argv[2] == "true", "n": 50, "workspaces": [
 {"workspace_id": "w1", "label": "starship", "tabs": [
  {"tab_id": "w1:t1", "label": "1", "panes": [
   {"pane_id": "w1:p1", "tab_id": "w1:t1", "label": None, "cmd": ["-zsh"], "agent_status": sys.argv[3],
    "agent_session": {"agent": "claude", "kind": "id", "value": "1f0c-77aa"},
    "resumed": {"argv": ["claude", "--resume", "1f0c-77aa"], "hidden_reads": 2}},
   {"pane_id": "w1:p2", "tab_id": "w1:t1", "label": "Starship bridge", "cmd": ["bash ../../bin/fm-bridge-strip.sh run"]},
   {"pane_id": "w1:p3", "tab_id": "w1:t1", "label": "Factories", "cmd": ["bash ../../bin/fm-factory-pane.sh run"]}]}]}]}
json.dump(st, open(sys.argv[1], "w"))
PY
  printf 'workspace = starship\nfirstmate = firstmate claude-opus\nview = Big Profile | 13\n' > "$FM_HOME/config/desk-layout"
}

resumed_pid() { state_query 'st["workspaces"][0]["tabs"][0]["panes"][0]["resumed"].get("pid") or ""'; }

test_after_a_restart_the_first_mate_comes_back_through_its_profile() {
  new_case false
  rebooted_session false
  local out pid run first_view
  out=$(desk open) || fail "open failed: $out"
  pid=$(resumed_pid)
  [ -n "$pid" ] || fail "the fake Herdr did not resume the first mate when its server started"
  assert_contains "$out" "done: start the first mate (firstmate claude-opus) again through its profile, carrying on its conversation" \
    "the first mate Herdr resumed without its profile was not replaced"
  assert_grep "pane run w1:p1 firstmate claude-opus --resume 1f0c-77aa" "$FAKE_HERDR_CALLS" \
    "the first mate was not started through its profile on the same conversation"
  ! kill -0 "$pid" 2>/dev/null || { kill "$pid" 2>/dev/null; fail "the plain resumed session was not asked to quit"; }
  run=$(grep -n 'pane run w1:p1 ' "$FAKE_HERDR_CALLS" | head -1 | cut -d: -f1)
  first_view=$(grep -n 'terminal open' "$FAKE_HERDR_CALLS" | head -1 | cut -d: -f1)
  [ -n "$first_view" ] && [ "$run" -lt "$first_view" ] || fail "a view opened before the first mate was replaced"
  : > "$FAKE_HERDR_CALLS"
  out=$(desk open) || fail "second open failed: $out"
  assert_contains "$out" "The desk was already open; nothing changed." "a second run after the restart changed something"
  pass "desk: after a restart, the first mate Herdr resumed plainly comes back through its profile on the same conversation"
}

test_a_profile_that_refuses_after_a_restart_is_named_without_waiting() {
  new_case false
  rebooted_session false
  python3 - "$FAKE_HERDR_STATE" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
st["workspaces"][0]["tabs"][0]["panes"][0]["run_fails"] = True
json.dump(st, open(sys.argv[1], "w"))
PY
  local out
  out=$(desk open) || fail "open failed: $out"
  assert_grep "pane run w1:p1 firstmate claude-opus --resume 1f0c-77aa" "$FAKE_HERDR_CALLS" \
    "the first mate was not started through its profile on the same conversation"
  assert_contains "$out" "note: the first mate did not start again through its profile (\`firstmate claude-opus --resume 1f0c-77aa\`); its pane shows why" \
    "a profile that refused after the restart was not named"
  assert_not_contains "$out" "Herdr has not resumed the first mate's conversation yet" \
    "a profile that refused was reported as Herdr not having resumed yet"
  [ "$(grep -c 'pane run w1:p1 ' "$FAKE_HERDR_CALLS")" -eq 1 ] || fail "the first mate's pane was typed into again after its profile refused"
  assert_grep "terminal open" "$FAKE_HERDR_CALLS" "the views were not opened after the profile refused"
  pass "desk: a profile that refuses after a restart is named in a note, and the desk does not wait on Herdr"
}

test_a_resumed_first_mate_someone_may_use_is_left_alone_with_a_note() {
  local out pid
  # Herdr was already running, so someone may have used it since.
  new_case false
  rebooted_session false
  python3 "$FAKE/bin/herdr" --session default server
  python3 - "$FAKE_HERDR_STATE" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
st["workspaces"][0]["tabs"][0]["panes"][0]["resumed"]["hidden_reads"] = 0
json.dump(st, open(sys.argv[1], "w"))
PY
  out=$(desk open) || fail "open failed: $out"
  pid=$(resumed_pid)
  kill -0 "$pid" 2>/dev/null || fail "a resumed first mate that may be in use was stopped"
  kill "$pid" 2>/dev/null
  assert_no_grep "pane run w1:p1 " "$FAKE_HERDR_CALLS" "a resumed first mate that may be in use was typed into"
  assert_contains "$out" "note: the first mate came back as Herdr's plain resumed Claude Code session, without its profile (firstmate claude-opus), so it has Claude Code's own permission mode and no status bar; it was left alone because Herdr was already running when \`starship\` started, so someone may have used it since. To carry on the same conversation through the profile, quit it and run \`firstmate claude-opus --resume 1f0c-77aa\` in its pane" \
    "the plain resumed first mate was not named in a note"
  # Restarted by this run, but Herdr reports it busy.
  new_case false
  rebooted_session false working
  out=$(desk open) || fail "open failed: $out"
  pid=$(resumed_pid)
  kill -0 "$pid" 2>/dev/null || fail "a busy resumed first mate was stopped"
  kill "$pid" 2>/dev/null
  assert_no_grep "pane run w1:p1 " "$FAKE_HERDR_CALLS" "a busy resumed first mate was typed into"
  assert_contains "$out" "it was left alone because Herdr reports it busy" "a busy resumed first mate was not named"
  # Restarted by this run, but a window already shows the desk.
  new_case false
  rebooted_session false
  printf '7 1 ttys007 herdr --session default\n' > "$FAKE_PS"
  out=$(desk open) || fail "open failed: $out"
  pid=$(resumed_pid)
  kill -0 "$pid" 2>/dev/null || fail "a resumed first mate a window shows was stopped"
  kill "$pid" 2>/dev/null
  assert_contains "$out" "it was left alone because a window already shows the desk" "a watched resumed first mate was not named"
  pass "desk: a resumed first mate someone may be using is never stopped, only named in a note"
}

# winch_logger <log>: start a real process that writes a line to <log> on every
# SIGWINCH; sets LOGGER_PID once it is listening. It stands in for a Herdr client.
winch_logger() {
  : > "$1.ready"
  python3 -c '
import signal, sys, time
log = sys.argv[1]
signal.signal(signal.SIGWINCH, lambda *_: open(log, "a").write("winch\n"))
open(log + ".ready", "w").write("up\n")
while True:
    time.sleep(0.05)
' "$1" &
  LOGGER_PID=$!
  local i=0
  while [ ! -s "$1.ready" ] && [ "$i" -lt 100 ]; do sleep 0.05; i=$((i + 1)); done
  [ -s "$1.ready" ] || fail "the stand-in Herdr client did not start"
}

winches() { [ -f "$1" ] && wc -l < "$1" | tr -d ' ' || echo 0; }

test_repaint_asks_only_the_terminal_views_to_draw_again() {
  new_case true
  local in_terminal elsewhere other_session watch i
  winch_logger "$C/in-terminal.log"; in_terminal=$LOGGER_PID
  winch_logger "$C/elsewhere.log"; elsewhere=$LOGGER_PID
  winch_logger "$C/other-session.log"; other_session=$LOGGER_PID
  {
    printf '900 1 ?? /System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal\n'
    printf '901 900 ttys009 login -pfl owner /bin/bash -c exec -la zsh /bin/zsh\n'
    printf '902 901 ttys009 -zsh\n'
    printf '%s 902 ttys009 herdr\n' "$in_terminal"
    printf '910 1 ?? /Applications/Ghostty.app/Contents/MacOS/ghostty -e herdr\n'
    printf '%s 910 ttys010 herdr\n' "$elsewhere"
    printf '%s 902 ttys011 herdr --session other\n' "$other_session"
  } > "$FAKE_PS"
  FM_DESK_REPAINT_EVERY=0.2 python3 "$DESK" repaint --watch &
  watch=$!
  i=0
  while [ "$(winches "$C/in-terminal.log")" -lt 1 ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
  : > "$FAKE_PS"
  i=0
  while kill -0 "$watch" 2>/dev/null && [ "$i" -lt 30 ]; do sleep 0.1; i=$((i + 1)); done
  kill -0 "$watch" 2>/dev/null && { kill "$watch"; fail "the watch kept running after the last Terminal view closed"; }
  wait "$watch" 2>/dev/null
  sleep 0.1
  [ "$(winches "$C/in-terminal.log")" -ge 1 ] || fail "the client in a Terminal window was not asked to draw again"
  assert_equals 0 "$(winches "$C/elsewhere.log")" "a client outside Terminal was signalled"
  assert_equals 0 "$(winches "$C/other-session.log")" "a client of another session was signalled"
  kill "$in_terminal" "$elsewhere" "$other_session" 2>/dev/null
  wait "$in_terminal" "$elsewhere" "$other_session" 2>/dev/null
  pass "desk: the repaint watch asks only the Herdr clients in Terminal windows to draw again"
}

test_the_repaint_watch_keeps_going_until_the_terminal_view_closes() {
  new_case true
  local client watch second i
  winch_logger "$C/client.log"; client=$LOGGER_PID
  printf '900 1 ?? /System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal\n%s 900 ttys009 herdr\n' \
    "$client" > "$FAKE_PS"
  FM_DESK_REPAINT_EVERY=0.2 python3 "$DESK" repaint --watch &
  watch=$!
  i=0
  while [ "$(winches "$C/client.log")" -lt 3 ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
  [ "$(winches "$C/client.log")" -ge 3 ] || fail "the watch did not keep asking the Terminal view to draw again"
  FM_DESK_REPAINT_EVERY=0.2 python3 "$DESK" repaint --watch &
  second=$!
  i=0
  while kill -0 "$second" 2>/dev/null && [ "$i" -lt 30 ]; do sleep 0.1; i=$((i + 1)); done
  kill -0 "$second" 2>/dev/null && fail "a second watch kept running beside the first"
  : > "$FAKE_PS"
  i=0
  while kill -0 "$watch" 2>/dev/null && [ "$i" -lt 30 ]; do sleep 0.1; i=$((i + 1)); done
  kill -0 "$watch" 2>/dev/null && { kill "$watch"; fail "the watch kept running after the last Terminal view closed"; }
  wait "$watch" "$second" 2>/dev/null
  kill "$client" 2>/dev/null; wait "$client" 2>/dev/null
  pass "desk: the repaint watch runs once per home and stops with the last Terminal view"
}

test_open_starts_the_repaint_watch_only_for_a_terminal_view() {
  new_case true
  layout
  local client i
  desk open >/dev/null || fail "open failed"
  sleep 0.5
  [ -e "$FM_HOME/state/desk-repaint.lock" ] && fail "open started the repaint watch with no Terminal view"
  winch_logger "$C/client.log"; client=$LOGGER_PID
  printf '900 1 ?? /System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal\n' >> "$FAKE_PS"
  printf '%s 900 ttys009 herdr --session default\n' "$client" >> "$FAKE_PS"
  FM_DESK_REPAINT_EVERY=0.2 desk open >/dev/null || fail "the second open failed"
  i=0
  while [ "$(winches "$C/client.log")" -lt 2 ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
  [ "$(winches "$C/client.log")" -ge 2 ] || fail "open did not start the repaint watch for the Terminal view"
  : > "$FAKE_PS"
  sleep 0.6
  kill "$client" 2>/dev/null; wait "$client" 2>/dev/null
  pass "desk: open starts the repaint watch when a Terminal view shows the session"
}

fm_test_run \
  test_an_empty_session_gets_the_whole_desk_in_order \
  test_onboard_brings_up_the_whole_desk_and_the_web_page_at_once \
  test_onboard_never_duplicates_what_is_already_there \
  test_onboard_off_macos_brings_up_the_desk_and_the_web_page \
  test_onboard_starship_runs_onboarding_by_its_name \
  test_views_open_in_cream_while_the_workspace_is_light \
  test_a_second_run_changes_nothing \
  test_every_herdr_call_names_the_default_session \
  test_a_restored_session_gets_its_dead_panes_started_in_place \
  test_after_a_restart_the_first_mate_comes_back_through_its_profile \
  test_a_profile_that_refuses_after_a_restart_is_named_without_waiting \
  test_a_resumed_first_mate_someone_may_use_is_left_alone_with_a_note \
  test_a_factory_pane_kept_hidden_stays_away \
  test_a_fresh_session_from_the_desk_asks_first \
  test_a_session_that_is_not_running_is_started_before_any_view \
  test_views_count_the_clients_already_showing_the_session \
  test_a_busy_first_pane_is_never_typed_into \
  test_a_pane_with_input_typed_after_its_prompt_is_left_alone \
  test_a_shell_still_starting_is_left_alone \
  test_a_restored_shell_is_given_time_to_reach_its_prompt \
  test_a_restored_shell_running_a_startup_command_is_waited_for \
  test_a_restored_factory_tab_gets_its_worker_copies_back \
  test_a_pane_the_desk_would_not_touch_never_makes_it_wait \
  test_the_sidebar_setting_changes_only_its_own_line \
  test_a_bad_or_missing_layout_stops_with_the_reason \
  test_layout_reads_the_running_desk_back \
  test_layout_off_macos_never_asks_terminal \
  test_layout_save_writes_the_file_only_on_success \
  test_missing_plugins_are_installed_before_their_panes_show \
  test_views_open_in_ghostty_with_a_clean_environment \
  test_a_slow_ghostty_view_is_never_opened_twice \
  test_terminal_without_24_bit_color_is_named_in_a_note \
  test_a_factory_tab_is_found_by_its_record_whatever_its_label \
  test_a_workspace_the_desk_creates_gets_its_main_tab_named \
  test_an_existing_tab_is_never_renamed_to_main \
  test_a_renamed_main_tab_that_is_not_first_is_found_by_its_label \
  test_install_command_links_starship_and_keeps_a_foreign_one \
  test_repaint_asks_only_the_terminal_views_to_draw_again \
  test_the_repaint_watch_keeps_going_until_the_terminal_view_closes \
  test_open_starts_the_repaint_watch_only_for_a_terminal_view
