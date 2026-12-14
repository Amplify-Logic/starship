#!/usr/bin/env bash
# tests/fm-web-select-chrome-live-e2e.test.sh - live guard proving a short
# drag-selection in the web page's chat copies exactly what was dragged over
# while the conversation keeps growing.
#
# Why this file exists: while the agent works, bin/fm-web.py's page rebuilt
# every chat message on each poll. A rebuild during a drag removes the node
# the selection started in, so the browser restarts the selection at the top
# of the chat and a copy takes every earlier message with it. The page now
# holds chat redraws while a button is down in the chat or a selection ends
# there, and catches up once the selection clears. Only real mouse input in a
# real browser makes a native selection, so this drives headless Chrome over
# the DevTools protocol with trusted mouse events.
#
# It launches its own Chrome for Testing with a throwaway profile, never the
# owner's browser, and stops only the processes it started, by recorded PID.
# Without Chrome for Testing or node it reports a capability skip.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

fm_live_gate default-on FM_WEB_SELECT_CHROME_LIVE node python3 curl

pass() { printf 'ok - %s\n' "$1"; }
note() { printf '# %s\n' "$1"; }

CHROME=${FM_WEB_SELECT_CHROME:-}
if [ -z "$CHROME" ]; then
  for candidate in "$HOME"/.cache/puppeteer/chrome/*/chrome-mac*/"Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing" \
    "$HOME"/.cache/puppeteer/chrome/*/chrome-linux*/chrome; do
    [ -x "$candidate" ] && CHROME=$candidate
  done
fi
[ -n "$CHROME" ] && [ -x "$CHROME" ] || { printf 'skip: live: no Chrome for Testing build found\n'; exit 0; }
node -e 'process.exit(typeof WebSocket==="function"?0:1)' 2>/dev/null \
  || { printf 'skip: live: node has no built-in WebSocket\n'; exit 0; }

DRAGS=${FM_WEB_SELECT_DRAGS:-8}
PHRASE='quiet harbor phrase to copy'
SESSION=11111111-2222-3333-4444-555555555555

LAB='' SERVER='' GROWER='' BROWSER=''
cleanup() {
  local pid
  for pid in "$GROWER" "$BROWSER" "$SERVER"; do
    [ -n "$pid" ] || continue
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  done
  # The server's own background refreshes can still write into the lab
  # for a moment after it stops, so the removal retries briefly.
  [ -n "$LAB" ] || return 0
  for _ in 1 2 3 4 5; do
    rm -rf "$LAB" 2>/dev/null
    [ -e "$LAB" ] || return 0
    sleep 0.5
  done
}
fail() { printf 'not ok - %s\n' "$1" >&2; cleanup; exit 1; }
trap cleanup EXIT

note "node $(node --version), Chrome $CHROME"

LAB=$(mktemp -d "${TMPDIR:-/tmp}/fm-web-select-live.XXXXXX") || fail "cannot create the guard lab"
HOME_DIR=$LAB/home
CONVO=$HOME_DIR/claude/projects/-fake-project/$SESSION.jsonl
mkdir -p "$HOME_DIR/state" "$HOME_DIR/data" "${CONVO%/*}"
printf '%s\n' "$$" > "$HOME_DIR/state/.lock"
printf '%s\n' "$SESSION" > "$HOME_DIR/state/.lock-session"
# Five earlier question and answer pairs, each answer marked EARLIER-n, then
# the reply whose phrase the drags select.
for n in 1 2 3 4 5; do
  printf '{"type":"user","uuid":"u%s","origin":{"kind":"human"},"message":{"role":"user","content":"Question number %s?"}}\n' "$n" "$n"
  printf '{"type":"assistant","uuid":"a%s","message":{"id":"msg_%s","role":"assistant","content":[{"type":"text","text":"Answer %s holds EARLIER-%s words that must never reach a copy."}]}}\n' "$n" "$n" "$n" "$n"
  printf '{"type":"system","subtype":"turn_duration","uuid":"s%s","durationMs":10}\n' "$n"
done > "$CONVO"
printf '{"type":"user","uuid":"u6","origin":{"kind":"human"},"message":{"role":"user","content":"Last question?"}}\n' >> "$CONVO"
printf '{"type":"assistant","uuid":"a6","message":{"id":"msg_6","role":"assistant","content":[{"type":"text","text":"The %s sits here, then more words follow."}]}}\n' "$PHRASE" >> "$CONVO"

HOME="$HOME_DIR" CLAUDE_CONFIG_DIR="$HOME_DIR/claude" python3 "$ROOT/bin/fm-web.py" serve --home "$HOME_DIR" --root "$ROOT" --port 0 >"$LAB/serve.log" 2>&1 &
SERVER=$!
PORT=''
for _ in $(seq 1 50); do
  PORT=$(sed -n 's/^listening on 127\.0\.0\.1:\([0-9][0-9]*\)$/\1/p' "$LAB/serve.log")
  [ -n "$PORT" ] && break
  sleep 0.1
done
[ -n "$PORT" ] || fail "the web server did not start: $(cat "$LAB/serve.log")"
TOKEN=$(head -n 1 "$HOME_DIR/state/web/token")

"$CHROME" --headless=new --user-data-dir="$LAB/profile" --remote-debugging-port=0 --no-first-run \
  --no-default-browser-check --disable-breakpad --disable-crash-reporter --window-size=1200,900 "http://127.0.0.1:$PORT/?token=$TOKEN" >"$LAB/chrome.log" 2>&1 &
BROWSER=$!
CDP_PORT=''
for _ in $(seq 1 100); do
  [ -s "$LAB/profile/DevToolsActivePort" ] && CDP_PORT=$(head -n 1 "$LAB/profile/DevToolsActivePort")
  [ -n "$CDP_PORT" ] && break
  sleep 0.1
done
[ -n "$CDP_PORT" ] || fail "Chrome did not open its DevTools port: $(tail -n 5 "$LAB/chrome.log")"

# A working agent: a tool call and its result join the conversation every 0.7 s.
(
  i=0
  while :; do
    i=$((i + 1))
    printf '{"type":"assistant","uuid":"t%s","message":{"id":"msg_t%s","role":"assistant","content":[{"type":"tool_use","id":"toolu_%s","name":"Bash","input":{"command":"echo step %s"}}]}}\n' "$i" "$i" "$i" "$i"
    printf '{"type":"user","uuid":"r%s","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_%s","content":"step %s"}]}}\n' "$i" "$i" "$i"
    sleep 0.7
  done >> "$CONVO"
) &
GROWER=$!

cat > "$LAB/drive.mjs" <<'JS'
const [cdpPort, phrase, drags] = [process.argv[2], process.argv[3], Number(process.argv[4])];
const sleep = ms => new Promise(r => setTimeout(r, ms));
const targets = await (await fetch(`http://127.0.0.1:${cdpPort}/json/list`)).json();
const page = targets.find(t => t.type === 'page');
const ws = new WebSocket(page.webSocketDebuggerUrl);
await new Promise((ok, bad) => { ws.onopen = ok; ws.onerror = bad; });
let next = 0; const waiters = new Map();
ws.onmessage = e => { const m = JSON.parse(e.data); if (waiters.has(m.id)) { waiters.get(m.id)(m); waiters.delete(m.id); } };
const send = (method, params = {}) => new Promise(ok => { const id = ++next; waiters.set(id, ok); ws.send(JSON.stringify({ id, method, params })); });
const run = async expr => {
  const m = await send('Runtime.evaluate', { expression: expr, awaitPromise: true, returnByValue: true });
  if (m.error || m.result.exceptionDetails) throw new Error(JSON.stringify(m.error || m.result.exceptionDetails));
  return m.result.result.value;
};
const mouse = (type, x, y, buttons) => send('Input.dispatchMouseEvent',
  { type, x, y, button: type === 'mouseMoved' ? (buttons ? 'left' : 'none') : 'left', buttons, clickCount: 1 });
const out = (k, v) => console.log(`${k}=${v}`);

for (let i = 0; i < 100 && !(await run(`!!document.getElementById('items')`)); i++) await sleep(100);
await run(`(()=>{window.__rebuilds=0;new MutationObserver(()=>{window.__rebuilds++;})
  .observe(document.getElementById('items'),{childList:true});})()`);
for (let i = 0; i < 100 && !(await run(`document.getElementById('items').textContent.includes(${JSON.stringify(phrase)})`)); i++) await sleep(100);
const before = await run('window.__rebuilds');
await sleep(2500);
out('growing', (await run('window.__rebuilds')) > before ? 'yes' : 'no');

// The phrase's first and last characters, scrolled into view, in viewport pixels.
const locate = `(()=>{const p=${JSON.stringify(phrase)};const w=document.createTreeWalker(document.getElementById('items'),NodeFilter.SHOW_TEXT);
  let n;while((n=w.nextNode())&&!n.data.includes(p));if(!n)return null;const at=n.data.indexOf(p);
  n.parentElement.scrollIntoView({block:'center'});const r=document.createRange();
  r.setStart(n,at);r.setEnd(n,at+1);const a=r.getBoundingClientRect();
  r.setStart(n,at+p.length-1);r.setEnd(n,at+p.length);const b=r.getBoundingClientRect();
  return {x0:a.left+1,y0:(a.top+a.bottom)/2,x1:b.right-1,y1:(b.top+b.bottom)/2};})()`;
const wrong = [];
let during = 0;
for (let d = 0; d < drags; d++) {
  await run('getSelection().removeAllRanges()');
  await sleep(2000);  // let the cleared chat catch up first
  const at = await run(locate);
  if (!at) { wrong.push(`drag ${d + 1}: phrase not on screen`); continue; }
  await mouse('mouseMoved', at.x0, at.y0, 0);
  await mouse('mousePressed', at.x0, at.y0, 1);
  const start = await run('window.__rebuilds');
  for (let s = 1; s <= 20; s++) {
    await sleep(75);
    await mouse('mouseMoved', at.x0 + (at.x1 - at.x0) * s / 20, at.y0 + (at.y1 - at.y0) * s / 20, 1);
  }
  await mouse('mouseReleased', at.x1, at.y1, 0);
  await sleep(300);
  during += (await run('window.__rebuilds')) - start;
  const got = await run('getSelection().toString()');
  if (got !== phrase) wrong.push(`drag ${d + 1}: ${JSON.stringify(got.slice(0, 80))} (${got.length} chars)`);
}
out('drags', drags);
out('rebuilds_during_drags', during);
out('wrong', wrong.length ? wrong.join(' | ') : 'none');

// A held selection stays put; once cleared, the chat catches up.
const held = await run('window.__rebuilds');
await sleep(4000);
out('held_rebuilds', (await run('window.__rebuilds')) - held);
out('held_text', (await run('getSelection().toString()')) === phrase ? 'intact' : 'changed');
await run('getSelection().removeAllRanges()');
const cleared = await run('window.__rebuilds');
await sleep(4000);
out('after_clear', (await run('window.__rebuilds')) > cleared ? 'caught-up' : 'stuck');
ws.close();
JS

RESULT=$(node "$LAB/drive.mjs" "$CDP_PORT" "$PHRASE" "$DRAGS" 2>&1) || fail "the drag driver failed: $RESULT"
field() { printf '%s\n' "$RESULT" | sed -n "s/^$1=//p"; }

assert_equals "yes" "$(field growing)" "the chat redraws while the conversation grows"
pass "the chat redraws while the conversation grows"
assert_equals "none" "$(field wrong)" "every drag selects exactly the phrase"
assert_equals "0" "$(field rebuilds_during_drags)" "no chat redraw lands during a drag"
pass "$DRAGS drags over one phrase each select exactly that phrase while the conversation grows"
assert_equals "0" "$(field held_rebuilds)" "no redraw while a selection is held"
assert_equals "intact" "$(field held_text)" "a held selection stays intact"
pass "a held selection holds the chat still and stays intact"
assert_equals "caught-up" "$(field after_clear)" "the chat catches up once the selection clears"
pass "the chat catches up once the selection clears"
