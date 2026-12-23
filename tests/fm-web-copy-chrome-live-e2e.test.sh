#!/usr/bin/env bash
# tests/fm-web-copy-chrome-live-e2e.test.sh - live guard proving the Copy
# button on a text block in the web page's chat puts the block's exact words
# on the clipboard while the conversation keeps growing.
#
# Why this file exists: a numbered list selected by hand in the chat loses its
# numbers on copy, and a long line ran off the block's right edge. A fenced
# text block in a reply now wraps its lines and carries a Copy button, and
# Cmd+A or Ctrl+A inside it selects only that block. The clipboard, focus
# and selection are only real in a real browser, so this drives headless
# Chrome over the DevTools protocol with trusted mouse and key events, and
# checks the plain-http fallback by hiding the clipboard API.
#
# It launches its own Chrome for Testing with a throwaway profile, never the
# owner's browser, and stops only the processes it started, by recorded PID.
# Without Chrome for Testing or node it reports a capability skip.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

fm_live_gate default-on FM_WEB_COPY_CHROME_LIVE node python3 curl jq

pass() { printf 'ok - %s\n' "$1"; }
note() { printf '# %s\n' "$1"; }

CHROME=${FM_WEB_COPY_CHROME:-}
if [ -z "$CHROME" ]; then
  for candidate in "$HOME"/.cache/puppeteer/chrome/*/chrome-mac*/"Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing" \
    "$HOME"/.cache/puppeteer/chrome/*/chrome-linux*/chrome; do
    [ -x "$candidate" ] && CHROME=$candidate
  done
fi
[ -n "$CHROME" ] && [ -x "$CHROME" ] || { printf 'skip: live: no Chrome for Testing build found\n'; exit 0; }
node -e 'process.exit(typeof WebSocket==="function"?0:1)' 2>/dev/null \
  || { printf 'skip: live: node has no built-in WebSocket\n'; exit 0; }

SESSION=11111111-2222-3333-4444-555555555555
PHRASE='quiet harbor phrase to keep selected'
LONG=$(printf 'word%.0s' $(seq 1 60))
# The block: typed numbers, a blank line, characters HTML escapes, a line far
# wider than the chat and a trailing space, exactly as they must reach the clipboard.
BLOCK=$(printf '1. Open the panel\n2. Check that a > b & c < d\n\n3. Then %s ends here \n   indented "quoted" line' "$LONG")

LAB='' SERVER='' GROWER='' BROWSER=''
cleanup() {
  local pid
  for pid in "$GROWER" "$BROWSER" "$SERVER"; do
    [ -n "$pid" ] || continue
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  done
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

LAB=$(mktemp -d "${TMPDIR:-/tmp}/fm-web-copy-live.XXXXXX") || fail "cannot create the guard lab"
HOME_DIR=$LAB/home
CONVO=$HOME_DIR/claude/projects/-fake-project/$SESSION.jsonl
mkdir -p "$HOME_DIR/state" "$HOME_DIR/data" "${CONVO%/*}"
printf '%s\n' "$$" > "$HOME_DIR/state/.lock"
printf '%s\n' "$SESSION" > "$HOME_DIR/state/.lock-session"
{
  jq -nc --arg t $'Please paste this:\n\n```\nmine, not a reply\n```' \
    '{type:"user",uuid:"u1",origin:{kind:"human"},message:{role:"user",content:$t}}'
  jq -nc --arg t "The $PHRASE sits here." \
    '{type:"assistant",uuid:"a1",message:{id:"msg_1",role:"assistant",content:[{type:"text",text:$t}]}}'
  jq -nc --arg t $'Here is the note:\n\n```\n'"$BLOCK"$'\n```\n\nThat is all.' \
    '{type:"assistant",uuid:"a2",message:{id:"msg_2",role:"assistant",content:[{type:"text",text:$t}]}}'
} > "$CONVO"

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
const [cdpPort, origin, block, phrase] = process.argv.slice(2);
const sleep = ms => new Promise(r => setTimeout(r, ms));
const targets = await (await fetch(`http://127.0.0.1:${cdpPort}/json/list`)).json();
const page = targets.find(t => t.type === 'page');
const browser = await (await fetch(`http://127.0.0.1:${cdpPort}/json/version`)).json();
const open = url => new Promise((ok, bad) => { const ws = new WebSocket(url); ws.onopen = () => ok(ws); ws.onerror = bad; });
const wire = ws => { let next = 0; const waiters = new Map();
  ws.onmessage = e => { const m = JSON.parse(e.data); if (waiters.has(m.id)) { waiters.get(m.id)(m); waiters.delete(m.id); } };
  return (method, params = {}) => new Promise(ok => { const id = ++next; waiters.set(id, ok); ws.send(JSON.stringify({ id, method, params })); }); };
const ws = await open(page.webSocketDebuggerUrl), bws = await open(browser.webSocketDebuggerUrl);
const send = wire(ws), bsend = wire(bws);
const run = async expr => {
  const m = await send('Runtime.evaluate', { expression: expr, awaitPromise: true, returnByValue: true, userGesture: true });
  if (m.error || m.result.exceptionDetails) throw new Error(JSON.stringify(m.error || m.result.exceptionDetails));
  return m.result.result.value;
};
const out = (k, v) => console.log(`${k}=${JSON.stringify(v)}`);
await bsend('Browser.grantPermissions', { origin, permissions: ['clipboardReadWrite', 'clipboardSanitizedWrite'] });
await send('Emulation.setFocusEmulationEnabled', { enabled: true });
const click = async (x, y) => {
  await send('Input.dispatchMouseEvent', { type: 'mouseMoved', x, y, button: 'none', buttons: 0 });
  await send('Input.dispatchMouseEvent', { type: 'mousePressed', x, y, button: 'left', buttons: 1, clickCount: 1 });
  await send('Input.dispatchMouseEvent', { type: 'mouseReleased', x, y, button: 'left', buttons: 0, clickCount: 1 });
};
const key = async (k, keyCode, modifiers = 0, text = '') => {
  const code = k.length === 1 ? 'Key' + k.toUpperCase() : k;
  await send('Input.dispatchKeyEvent', { type: 'keyDown', key: k, code, windowsVirtualKeyCode: keyCode, modifiers, text });
  await send('Input.dispatchKeyEvent', { type: 'keyUp', key: k, code, windowsVirtualKeyCode: keyCode, modifiers });
};
const clip = () => run('navigator.clipboard.readText()');
const reset = () => run(`navigator.clipboard.writeText('-')`);
const btnAt = `(()=>{const b=document.querySelector('#items .msg.assistant button.copy');b.scrollIntoView({block:'center'});
  const r=b.getBoundingClientRect();return {x:r.left+r.width/2,y:r.top+r.height/2};})()`;
const words = `(document.querySelector('#items button.copy')||{}).textContent`;

for (let i = 0; i < 100 && !(await run(`!!document.querySelector('#items button.copy')`)); i++) await sleep(100);
await run(`(()=>{window.__rebuilds=0;new MutationObserver(()=>{window.__rebuilds++;})
  .observe(document.getElementById('items'),{childList:true});})()`);
const redrawn = async () => { const b = await run('window.__rebuilds'); for (let i = 0; i < 60; i++) { await sleep(100); if (await run('window.__rebuilds') > b) return true; } return false; };

out('buttons', await run(`[document.querySelectorAll('#items .msg.assistant button.copy').length,
  document.querySelectorAll('#items .msg.user button.copy').length].join(' ')`));
out('label', await run(`document.querySelector('#items button.copy').getAttribute('aria-label')`));
out('wraps', await run(`(()=>{const p=document.querySelector('#items .codebox pre');return p.clientWidth>0&&p.scrollWidth<=p.clientWidth+1;})()`));

// A mouse click on the button.
await reset();
let at = await run(btnAt);
await click(at.x, at.y);
await sleep(300);
out('click_copy', await clip());
out('click_words', await run(words));
await sleep(1800);
out('click_words_later', await run(words));
out('redraws_while_growing', await redrawn());

// By keyboard, with a selection held elsewhere and the chat scrolled: focus survives a redraw.
await reset();
await run(`(()=>{const w=document.createTreeWalker(document.getElementById('items'),NodeFilter.SHOW_TEXT);let n;
  while((n=w.nextNode())&&!n.data.includes(${JSON.stringify(phrase)}));const at=n.data.indexOf(${JSON.stringify(phrase)});
  const r=document.createRange();r.setStart(n,at);r.setEnd(n,at+${phrase.length});getSelection().removeAllRanges();getSelection().addRange(r);})()`);
await run(`document.querySelector('#items button.copy').focus()`);
const top = await run(`document.getElementById('log').scrollTop`);
await key('Enter', 13, 0, '\r');
await sleep(300);
out('key_copy', await clip());
out('key_selection', await run('getSelection().toString()'));
out('key_scroll', (await run(`document.getElementById('log').scrollTop`)) === top);
await run('getSelection().removeAllRanges()');
await run(`document.querySelector('#items button.copy').focus()`);
out('focus_redraw', await redrawn());
out('focus_kept', await run(`document.activeElement&&document.activeElement.matches('#items button.copy')`));

// Plain http to another device: no clipboard API, the browser's own copy command instead.
await reset();
await run(`Object.defineProperty(navigator,'clipboard',{value:undefined,configurable:true})`);
at = await run(btnAt);
await click(at.x, at.y);
await sleep(300);
out('fallback_words', await run(words));
await run(`delete navigator.clipboard`);
out('fallback_copy', await clip());

// A browser that refuses both says so plainly.
await sleep(1800);
await run(`Object.defineProperty(navigator,'clipboard',{value:undefined,configurable:true});
  window.__exec=document.execCommand;document.execCommand=()=>false;`);
at = await run(btnAt);
await click(at.x, at.y);
await sleep(300);
out('refused_words', await run(words));
out('refused_said', await run(`document.getElementById('result').textContent`));
await run(`delete navigator.clipboard;document.execCommand=window.__exec;`);

// Cmd+A and Ctrl+A after a click inside the block select only the block.
for (const [name, mod] of [['cmd', 4], ['ctrl', 2]]) {
  await run('getSelection().removeAllRanges()');
  const p = await run(`(()=>{const r=document.querySelector('#items .codebox pre').getBoundingClientRect();return {x:r.left+20,y:r.bottom-12};})()`);
  await click(p.x, p.y);
  await key('a', 65, mod);
  await sleep(100);
  out(`${name}_a`, await run('getSelection().toString()'));
}
await reset();
await run(`document.execCommand('copy')`);
out('selected_copy', await clip());
// Elsewhere Cmd+A is left to the browser.
await run('getSelection().removeAllRanges()');
const q = await run(`(()=>{const r=document.querySelector('#items .msg.assistant p').getBoundingClientRect();return {x:r.left+5,y:r.top+r.height/2};})()`);
await click(q.x, q.y);
await key('a', 65, 4);
await sleep(100);
out('elsewhere_block_only', (await run('getSelection().toString()')) === block);

// A second copy soon after the first keeps its Copied for its own full time,
// even when the first copy's timer runs out meanwhile.
await sleep(4500);
at = await run(btnAt);
await click(at.x, at.y);
await sleep(1000);
at = await run(btnAt);
await click(at.x, at.y);
await sleep(700);
out('again_words', await run(words));
ws.close(); bws.close();
JS

RESULT=$(node "$LAB/drive.mjs" "$CDP_PORT" "http://127.0.0.1:$PORT" "$BLOCK" "$PHRASE" 2>&1) || fail "the copy driver failed: $RESULT"
field() { printf '%s\n' "$RESULT" | sed -n "s/^$1=//p" | jq -r .; }
want=$BLOCK

assert_equals "1 0" "$(field buttons)" "only the reply's text block has a Copy button, not the owner's message"
assert_equals "Copy this text" "$(field label)" "the button has an accessible label"
assert_equals "true" "$(field wraps)" "long lines wrap inside the block"
pass "a reply's text block has one labelled Copy button and wraps its long lines"
assert_equals "$want" "$(field click_copy)" "a click copies the block's exact words"
assert_equals "Copied" "$(field click_words)" "the button says it copied"
assert_equals "Copy" "$(field click_words_later)" "the button goes back to Copy"
assert_equals "true" "$(field redraws_while_growing)" "the chat keeps redrawing as the conversation grows"
pass "a click copies the exact words, numbers, blank line, > and & intact, and the button says so"
assert_equals "$want" "$(field key_copy)" "Enter on the focused button copies the exact words"
assert_equals "$PHRASE" "$(field key_selection)" "the reader's selection elsewhere stays"
assert_equals "true" "$(field key_scroll)" "the reader's scroll position stays"
assert_equals "true" "$(field focus_redraw)" "a redraw happened while the button had the keyboard"
assert_equals "true" "$(field focus_kept)" "the button keeps the keyboard through a redraw"
pass "the keyboard copies too, keeping selection, scroll and focus through redraws"
assert_equals "Copied" "$(field fallback_words)" "without the clipboard API the fallback copies"
assert_equals "$want" "$(field fallback_copy)" "the fallback copies the exact words"
pass "over plain http, without the clipboard API, the fallback copies the exact words"
assert_equals "Not copied" "$(field refused_words)" "a refused copy says so on the button"
assert_contains "$(field refused_said)" "did not allow copying" "a refused copy says so plainly"
pass "a refused copy says so plainly"
assert_equals "$want" "$(field cmd_a)" "Cmd+A in the block selects only the block"
assert_equals "$want" "$(field ctrl_a)" "Ctrl+A in the block selects only the block"
assert_equals "$want" "$(field selected_copy)" "copying that selection takes the exact words, wrapping adds no breaks"
assert_equals "false" "$(field elsewhere_block_only)" "Cmd+A elsewhere is left to the browser"
pass "Cmd+A or Ctrl+A in a block selects only that block; elsewhere it is unchanged"
assert_equals "Copied" "$(field again_words)" "a second copy keeps its Copied after the first copy's time runs out"
pass "a second copy soon after the first keeps saying Copied for its own full time"
