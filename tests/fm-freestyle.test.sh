#!/usr/bin/env bash
# Behavior tests for Freestyle, the spoken conversation on the web page
# (bin/fm_freestyle.py, served by bin/fm-web.py; docs/freestyle.md).
#
# Each case runs the real page server on a home of its own, plays the page's
# part over HTTP, and stands in for the two services behind it: a local
# WebSocket server that answers as Deepgram's live endpoint does, and a claude
# command that speaks Claude Code's stream-json. Notes go through the real
# bin/fm-inbox.sh. Covered: off until turned on and plain about what is
# missing; the key stays out of the page, the command line and Claude's
# environment; two voices told apart and named, also when the live labels do not
# tell them apart, with what the page says when nothing does, a line moved
# by a press and a press that fails; no sound held after the end; the name heard mid-sentence;
# an answer after a call, after an open question, and the quiet choice; people
# talking on before and during an answer, and while Claude gets ready; work handed over and its outcome
# shown; a call heard just before the end still answered, with its work passed
# on and its outcome in the summary; last words that were not heard; work whose
# passing on fails, hangs or cannot be told; what Claude may read, and a home
# of many files that does not delay it; shared preferences that still reach
# second mates meanwhile; what is kept,
# deleted and refused; a dropped and a silent connection, and a quiet room; a
# refused key; Claude failing and stopping; one conversation ending while the
# next begins, also through the page's own script; and a code update that waits
# for the conversation.
# tests/fm-freestyle-live-e2e.test.sh proves the real services and a browser.
set -u

# shellcheck source=tests/lib.sh
# shellcheck disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

command -v python3 >/dev/null 2>&1 || { echo "skip: python3 not found"; exit 0; }

TMP_ROOT=$(fm_test_tmproot fm-freestyle)

cat > "$TMP_ROOT/claude" <<'PY'
#!/usr/bin/env python3
"""A stand-in claude: records how it was started and every message, and answers by rule."""
import json, os, queue, sys, threading, time
home = os.environ["HOME"]
args = sys.argv[1:]
files = sorted(os.path.relpath(os.path.join(at, name), ".") for at, _, names in os.walk(".") for name in names)
prompt = open(args[args.index("--system-prompt-file") + 1]).read()
with open(os.path.join(home, "claude.start"), "a") as out:
    out.write(json.dumps({"args": args, "cwd": os.getcwd(), "env": dict(os.environ), "prompt": prompt, "files": files}) + "\n")
if "broken" in args:
    sys.exit("claude: the account is signed out")
inbox, stopped = queue.Queue(), threading.Event()
def read():
    for line in sys.stdin:
        message = json.loads(line)
        if message["type"] == "control_request":
            stopped.set()
        else:
            inbox.put(message["message"]["content"])
    inbox.put(None)
threading.Thread(target=read, daemon=True).start()
def out(message):
    sys.stdout.write(json.dumps(message) + "\n")
    sys.stdout.flush()
def event(e):
    out({"type": "stream_event", "event": e})
while True:
    asked = inbox.get()
    if asked is None:
        break
    stopped.clear()
    with open(os.path.join(home, "claude.asked"), "a") as log:
        log.write(json.dumps(asked) + "\n")
    if "crash now" in asked:
        print("claude: the account is signed out")
        sys.exit(1)
    if "crash once" in asked and not os.path.exists(os.path.join(home, "crashed")):
        open(os.path.join(home, "crashed"), "w").close()
        print("claude: out of memory")
        sys.exit(1)
    slow = 0
    if "Write only: ready" in asked:
        say = "ready"
        stopped.wait(next((int(arg[6:]) for arg in args if arg.startswith("start-")), 0))
        if "penniless" in args:
            out({"type": "result", "subtype": "success", "is_error": True, "result": "Credit balance is too low"})
            continue
    elif "Write its summary" in asked:
        time.sleep(2 if "long goodbye" in asked else 0)
        say = "A lake trip\n\nTwo people planned a trip."
    elif "overload" in asked:
        out({"type": "result", "subtype": "error_during_execution", "is_error": True, "errors": ["Overloaded"]})
        continue
    elif "never mind" in asked:
        say = ""
    elif "forever" in asked:
        say = ""
        stopped.wait()
    elif "build" in asked:
        stopped.wait(1.5 if "ponder" in asked else 0)
        say = "I am passing that on.\n\n<handover>Build the packing page & list.</handover>"
    elif "arrange" in asked:
        say, slow = "On it.<handover>Arrange the chairs for all of the guests, near the window.</handover>", 0.05
    elif "each other" in asked:
        say = "(quiet)"
    elif "slowly" in asked:
        say, slow = "one two three four five six seven eight nine ten " * 20, 0.02
    elif "think hard" in asked and "about boats" not in asked:
        say = ""
        stopped.wait(20)
    else:
        say = "It is warm <b>in</b> June."
    event({"type": "content_block_start", "content_block": {"type": "text"}})
    for i in range(0, len(say), 3):
        if stopped.is_set():
            break
        event({"type": "content_block_delta", "delta": {"type": "text_delta", "text": say[i:i + 3]}})
        time.sleep(slow)
    out({"type": "result", "subtype": "error_during_execution" if stopped.is_set() else "success", "is_error": stopped.is_set(), "result": ""})
PY
chmod +x "$TMP_ROOT/claude"

# The page's own script on a small stand-in for the browser: takes the events
# the server sent, and prints what the page then shows.
cat > "$TMP_ROOT/page.js" <<'JS'
const fs = require('fs');
class El {
  constructor(tag) { this.tag = tag; this.kids = []; this.dataset = {}; this.cls = new Set(); this.acts = {}; this.own = ''; this.parentNode = null;
    this.classList = { add: c => this.cls.add(c), remove: c => this.cls.delete(c), contains: c => this.cls.has(c),
      toggle: (c, on) => on ? this.cls.add(c) : this.cls.delete(c) }; }
  set className(v) { this.cls.clear(); v.split(' ').filter(Boolean).forEach(c => this.cls.add(c)); }
  set textContent(v) { this.kids = []; this.own = String(v); }
  get textContent() { return this.own + this.kids.map(k => k.textContent).join(' '); }
  take(k) { if (k.parentNode) k.remove(); k.parentNode = this; return k; }
  appendChild(k) { this.kids.push(this.take(k)); return k; }
  insertBefore(k, old) { this.take(k); this.kids.splice(this.kids.indexOf(old), 0, k); }
  prepend(k) { this.kids.unshift(this.take(k)); }
  remove() { const p = this.parentNode; if (p) p.kids.splice(p.kids.indexOf(this), 1); this.parentNode = null; }
  replaceWith(k) { const p = this.parentNode; p.insertBefore(k, this); this.remove(); }
  replaceChildren(...all) { this.kids = []; this.own = ''; all.forEach(k => this.appendChild(k)); }
  setAttribute() {} focus() {}
  addEventListener(kind, act) { this.acts[kind] = act; }
  is(sel) { const [, tag, cls, attr] = sel.match(/^([a-z]*)(?:\.([\w-]+))?(?:\[([\w-]+)\])?$/);
    return (!tag || tag === this.tag) && (!cls || this.cls.has(cls)) && (!attr || this.dataset[attr.replace('data-', '')] !== undefined || this[attr] === true); }
  querySelectorAll(sel) { return this.kids.flatMap(k => (k.is(sel) ? [k] : []).concat(k.querySelectorAll(sel))); }
  byId(id) { return this.kids.map(k => k.id === id ? k : k.byId(id)).find(Boolean) || null; }
  querySelector(sel) { return this.querySelectorAll(sel)[0] || null; }
}
const byId = {}, get = id => byId[id] || (byId[id] = new El('div'));
['w'].forEach(c => { const e = new El('span'); e.className = c; get('fsBtn').appendChild(e); });
const body = new El('body'); body.dataset.csrf = 'x';
global.document = { getElementById: id => id === 'fsTrouble' || id === 'fsHint' ? get('fsLog').byId(id) : get(id), createElement: t => new El(t), body, title: 'Starship' };
global.window = { addEventListener() {} };
global.localStorage = { getItem: () => null, setItem() {} };
global.setInterval = () => 0;
let reply = { on: true, ready: true, sessions: [] };
global.fetch = async () => ({ ok: true, json: async () => reply });
let stream;
global.EventSource = class { constructor() { this.acts = {}; stream = this; } addEventListener(k, act) { this.acts[k] = act; } close() {} };
(0, eval)(fs.readFileSync(process.argv[2], 'utf8'));
setTimeout(async () => {
  let before = '', timers = new Map(), count = 0;
  const logs = [], settle = () => new Promise(go => setImmediate(go));
  global.setTimeout = act => { timers.set(++count, act); return count; };
  global.clearTimeout = id => timers.delete(id);
  for (const [i, [kind, what]] of JSON.parse(fs.readFileSync(0, 'utf8')).entries()) {
    if (kind === 'state') before = get('fsLog').textContent;
    if (kind === 'press move') { reply = what; get('fsLog').querySelector('.fs-move').kids[0].acts.click(); await settle(); await settle(); }
    else if (kind === 'time passes') { const due = [...timers.values()]; timers.clear(); due.forEach(act => act()); }
    else stream.acts[kind]({ data: JSON.stringify(what) });
    if (i === 0) get('fsShow').acts.click();
    logs.push(get('fsLog').textContent);
  }
  console.log(JSON.stringify({ before, logs, log: get('fsLog').textContent, voices: get('fsVoices').textContent, stage: get('fsStage').textContent }));
  process.exit(0);
}, 50);
JS

cat > "$TMP_ROOT/drive.py" <<'PY'
import base64, concurrent.futures, glob, hashlib, http.client, json, os, re, shutil, signal, socket, stat, struct, subprocess, sys, threading, time
from urllib.parse import parse_qs, urlparse

ROOT, TMP = sys.argv[1], sys.argv[2]
KEY = "test-deepgram-key-123"


class Ears:
    """Deepgram: accepts the live sound and says what it is told to. A recording
    gets a speaker for each value its samples have (Page.speak), all of them
    the same one while <apart> is False, and is refused while it is None. A
    value in <mixed> is taken for the other one it gives."""

    def __init__(self, refuse=0):
        self.refuse, self.asks, self.sound, self.conn, self.dead, self.down = refuse, [], 0, None, False, False
        self.apart, self.slow, self.again, self.mixed = None, 0, [], {}
        self.open = threading.Event()
        self.open.set()
        self.server = socket.create_server(("127.0.0.1", 0))
        self.url = "ws://127.0.0.1:%d/v1/listen" % self.server.getsockname()[1]
        threading.Thread(target=self.serve, daemon=True).start()

    def serve(self):
        while True:
            conn, _ = self.server.accept()
            if self.down:
                conn.close()
                continue
            head = b""
            while b"\r\n\r\n" not in head:
                head += conn.recv(4096)
            lines = head.partition(b"\r\n\r\n")[0].decode().split("\r\n")
            headers = dict(line.split(": ", 1) for line in lines[1:] if ": " in line)
            if lines[0].startswith("POST"):
                threading.Thread(target=self.recorded, args=(conn, lines[0].split(" ")[1], headers, head), daemon=True).start()
                continue
            self.asks.append((lines[0].split(" ")[1], headers))
            self.open.wait()
            if self.refuse:
                conn.sendall(b"HTTP/1.1 %d No\r\nContent-Length: 0\r\n\r\n" % self.refuse)
                conn.close()
                continue
            accept = base64.b64encode(hashlib.sha1((headers["Sec-WebSocket-Key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest())
            conn.sendall(b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: " + accept + b"\r\n\r\n")
            self.sound, self.conn, self.dead = 0, conn, False
            threading.Thread(target=self.hear, args=(conn,), daemon=True).start()

    def recorded(self, conn, path, headers, head):
        sound = head.partition(b"\r\n\r\n")[2]
        while len(sound) < int(headers["Content-Length"]):
            sound += conn.recv(65536)
        self.again.append((path, headers))
        time.sleep(self.slow)
        values, words = [], []
        for at in range(0, len(sound) - 1600, 1600):
            value = struct.unpack_from("<h", sound, at)[0]
            value = self.mixed.get(value, value)
            if value:
                values += [] if value in values else [value]
                words.append({"start": at / 32000, "end": at / 32000 + 0.05, "speaker": values.index(value) if self.apart else 0})
        answer = json.dumps({"results": {"channels": [{"alternatives": [{"words": words}]}]}}).encode()
        conn.sendall(b"HTTP/1.1 %s\r\nContent-Length: %d\r\n\r\n" % (b"500 No" if self.apart is None else b"200 OK", len(answer)) + answer)
        conn.close()

    def hear(self, conn):
        stream = conn.makefile("rb")
        while True:
            head = stream.read(2)
            if len(head) < 2:
                return
            size = head[1] & 127
            size = struct.unpack(">H", stream.read(2))[0] if size == 126 else struct.unpack(">Q", stream.read(8))[0] if size == 127 else size
            mask, data = stream.read(4), stream.read(size)
            data = bytes(b ^ mask[i % 4] for i, b in enumerate(data)) if head[0] & 15 == 1 else data
            if head[0] & 15 == 2:
                self.sound += size
            elif head[0] & 15 == 9 and not self.dead:
                conn.sendall(b"\x8a\x00")
            elif b"CloseStream" in data and not self.dead:
                conn.sendall(b"\x88\x00")
                conn.close()
                return

    def send(self, message):
        data = json.dumps(message).encode()
        self.conn.sendall(b"\x81" + (bytes([len(data)]) if len(data) < 126 else b"\x7e" + struct.pack(">H", len(data))) + data)

    def say(self, *parts, final=True, done=True, each=0.1):
        """Each part is (speaker, words); the last word ends now, and each took <each> seconds."""
        words = [(who, word) for who, said in parts for word in said.split()]
        end = self.sound / 32000
        timed = [{"word": w.lower(), "punctuated_word": w, "speaker": who, "start": max(0, end - each * (len(words) - i)),
                  "end": max(0, end - each * (len(words) - i - 1))} for i, (who, w) in enumerate(words)]
        self.send({"type": "Results", "start": 0, "duration": end, "is_final": final, "speech_final": final and done,
                   "channel": {"alternatives": [{"transcript": " ".join(w for _, w in words), "words": timed}]}})


class Page:
    """The page's part: signs in, follows the events and sends silence as sound."""

    def __init__(self, name, ears=None, config="enabled = true\n", key=KEY, code=None, root=ROOT):
        self.home = os.path.join(TMP, name)
        for part in ("state", "config", "data/accounts", "data/trips"):
            os.makedirs(os.path.join(self.home, part))
        self.write("config/stt-vocabulary", "Harbour Example\n")
        if config is not None:
            self.write("config/freestyle", config)
        self.write("data/captain.md", "Call me captain.\n")
        self.write("data/accounts/private.md", "ACCOUNT-SECRET\n")
        self.write("data/trips/plan.md", "the plan\n")
        self.write("data/backlog.md", "## Queued\n- [shed] Paint the shed\n\n## Done\n- [old] An old job\n")
        env = {k: v for k, v in os.environ.items() if not k.startswith(("FM_", "DEEPGRAM"))}
        env.update(HOME=self.home, FM_FREESTYLE_CLAUDE=os.path.join(TMP, "claude"), FM_WEB_CODE_CHECK_SECONDS="0.2",
                   FM_DEEPGRAM_ENV_FILE=os.path.join(self.home, ".env"), PYTHONDONTWRITEBYTECODE="1")
        if ears:
            env["FM_FREESTYLE_LISTEN_URL"] = ears.url
        self.write(".env", "DEEPGRAM_API_KEY=%s\n" % key if key else "")
        # The Mac's own Keychain is never read here.
        os.makedirs(os.path.join(self.home, "bin"))
        self.write("bin/security", "#!/bin/sh\nexit 44\n")
        os.chmod(os.path.join(self.home, "bin/security"), 0o755)
        env["PATH"] = os.path.join(self.home, "bin") + ":" + env["PATH"]
        self.log = os.path.join(self.home, "serve.log")
        self.server = subprocess.Popen([sys.executable, code or os.path.join(ROOT, "bin/fm-web.py"), "serve", "--home", self.home, "--root", root,
                                        "--port", "0"], env=env, stdout=open(self.log, "w"), stderr=subprocess.STDOUT)
        SERVERS.append(self.server)
        self.port = int(until(lambda: re.search(r"listening on 127\.0\.0\.1:(\d+)", open(self.log).read()), "the server starts").group(1))
        self.headers = {}
        answer = self.call("GET", "/?token=" + self.read("state/web/token").strip(), raw=True)
        self.headers["Cookie"] = answer[1].getheader("Set-Cookie").split(";")[0]
        self.html = self.call("GET", "/", raw=True)[2].decode()
        self.headers["X-FM-CSRF"] = re.search(r'data-csrf="([^"]+)"', self.html).group(1)
        self.events, self.talking, self.sent, self.voice, self.pace = [], False, 0, 0, 1

    def write(self, name, text):
        with open(os.path.join(self.home, name), "w") as out:
            out.write(text)

    def read(self, name):
        with open(os.path.join(self.home, name)) as handle:
            return handle.read()

    def lines(self, name):
        return [json.loads(line) for line in self.read(name).splitlines()]

    def call(self, method, path, body=None, raw=False, headers=None):
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=30)
        conn.request(method, path, json.dumps(body) if isinstance(body, dict) else body, self.headers if headers is None else headers)
        answer = conn.getresponse()
        data = answer.read()
        return (answer.status, answer, data) if raw else (answer.status, json.loads(data))

    def act(self, **ask):
        return self.call("POST", "/api/freestyle", ask)

    def start(self, **more):
        status, answer = self.act(do="start", rate=16000, **more)
        assert status == 200, answer
        self.id, self.talking = answer["id"], True
        threading.Thread(target=self.follow, daemon=True).start()
        threading.Thread(target=self.microphone, daemon=True).start()
        until(lambda: self.saw("state"), "the page follows")
        return answer

    def microphone(self):
        while self.talking:
            self.call("POST", "/api/freestyle/audio?id=" + self.id, struct.pack("<h", self.voice) * 1600 * self.pace, raw=True)
            self.sent += 3200 * self.pace
            time.sleep(0.1)

    def speak(self, ears, *parts, live=0):
        """People talk one after another, each as (person, words); the live labels give all of it to <live>."""
        for person, said in parts:
            self.voice, until_ = person * 1000, ears.sound + 9600 * self.pace * len(said.split())
            until(lambda: ears.sound >= until_, "the sound of it")
        self.voice = 0
        ears.say((live, " ".join(said for _, said in parts)), each=0.3 * self.pace)

    def lines_said(self):
        """(name, words) of each line, as the page's state has it."""
        events = self.call_state()
        names = {voice["n"]: voice["name"] for voice in events["voices"]}
        return [(names[item["voice"]], item["text"]) for item in events["items"] if item["kind"] == "said"]

    def turns(self):
        """lines_said, with what one person said in a row taken together: where a line ends also depends on the clock."""
        return in_turns(self.lines_said())

    def call_state(self):
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        conn.request("GET", "/api/freestyle/events", headers=self.headers)
        answer = conn.getresponse()
        line = b""
        while not line.startswith(b"data: "):
            line = answer.readline()
        conn.close()
        return json.loads(line[6:])["session"]

    def follow(self):
        conn = http.client.HTTPConnection("127.0.0.1", self.port)
        conn.request("GET", "/api/freestyle/events", headers=self.headers)
        answer, kind = conn.getresponse(), ""
        for line in answer:
            line = line.decode().strip()
            if line.startswith("event: "):
                kind = line[7:]
            elif line.startswith("data: "):
                self.events.append((kind, json.loads(line[6:])))

    def saw(self, event, **want):
        return [e for k, e in list(self.events) if k == event and all(e.get(name) == value for name, value in want.items())]

    def stop(self):
        self.talking = False
        assert self.act(do="stop")[0] == 200
        return until(lambda: self.saw("ended"), "the conversation is saved", 60)[0]

    def drawn(self, events):
        """What the page's own script shows after these events."""
        script = os.path.join(self.home, "freestyle.js")
        with open(script, "wb") as out:
            out.write(self.call("GET", "/freestyle.js", raw=True)[2])
        return json.loads(subprocess.run(["node", os.path.join(TMP, "page.js"), script], input=json.dumps(events), text=True, check=True,
                                         capture_output=True).stdout)

    def kept(self):
        return json.loads(self.read("data/freestyle/%s/session.json" % self.id))

    def troubles(self):
        return [e["trouble"] for e in self.saw("trouble") if e["trouble"]]

    def stop_and_forget(self):
        self.act(do="stop")
        until(lambda: self.saw("ended", talk=self.id), "it ends")

    def items(self, kind=None):
        """The conversation as the page would show it, from the events alone."""
        shown = {}
        for k, e in list(self.events):
            if k == "item":
                shown[e["id"]] = dict(e)
            elif k == "delta":
                shown[e["id"]]["text"] += e["text"]
        return [item for item in shown.values() if kind in (None, item["kind"])]


SERVERS = []


def until(check, what, limit=15):
    end = time.time() + limit
    while time.time() < end:
        found = check()
        if found:
            return found
        time.sleep(0.03)
    raise AssertionError("never happened: " + what)


def in_turns(lines):
    turns = []
    for name, said in lines:
        if turns and turns[-1][0] == name:
            said = turns.pop()[1] + " " + said
        turns.append((name, said))
    return turns


def same(got, want, what):
    assert got == want, "%s\n  got:  %r\n  want: %r" % (what, got, want)


def answers(page, count):
    return until(lambda: len([i for i in page.items("answer") if i["done"]]) >= count and page.items("answer"), "answer %d" % count)


def off_until_turned_on_and_plain_about_what_is_missing():
    page = Page("off", config=None, key="")
    about = page.call("GET", "/api/freestyle")[1]
    same((about["enabled"], about["ready"], about["on"], about["sessions"]), (False, False, False, []), "a new home is off")
    assert "no Deepgram key" in about["missing"][0] and "starship-deepgram" in about["missing"][0], about
    status, answer = page.act(do="start", rate=16000)
    same((status, answer["ok"]), (409, False), "nothing starts")
    assert not os.path.exists(page.home + "/data/freestyle"), "nothing is written"
    page.write("config/freestyle", "# mine\nenabled = false\neffort = medium\n")
    same(page.act(do="turn-on")[1]["enabled"], True, "the button turns it on")
    same(page.read("config/freestyle"), "# mine\neffort = medium\nenabled = true\n", "and keeps the other settings")
    same(page.act(do="start", rate=16000)[0], 409, "a missing key still stops it")
    page.write(".env", "DEEPGRAM_API_KEY=x\n")
    page.write("config/freestyle", "enabled = true\neffort = enormous\n")
    assert "effort = enormous" in page.act(do="start", rate=16000)[1]["said"], "a setting it cannot use is named"


def a_conversation_from_the_first_word_to_the_delete():
    ears = Ears()
    page = Page("whole", ears)
    page.start()
    until(lambda: page.saw("stage", stage="listening"), "it is ready")
    query = parse_qs(urlparse(ears.asks[0][0]).query)
    same((query["diarize"], query["interim_results"], query["encoding"], query["sample_rate"], query["mip_opt_out"]),
         (["true"], ["true"], ["linear16"], ["16000"], ["true"]), "what Deepgram is asked for")
    same(query["keyterm"], ["Harbour Example", "Starship"], "the home's words and the name are hints")
    same(ears.asks[0][1]["Authorization"], "Token " + KEY, "Deepgram gets the key")

    started = page.lines("claude.start")[0]
    args = started["args"]
    same(args[args.index("--tools") + 1], "Read,Grep,Glob", "it can only read")
    same(args[args.index("--setting-sources") + 1], "", "no hooks or settings are loaded, so no session start runs")
    same((args[args.index("--model") + 1], args[args.index("--effort") + 1]), ("claude-opus-5-6", "low"), "the default model")
    assert "--strict-mcp-config" in args and "--no-session-persistence" in args, args
    assert "Call me captain." in started["prompt"] and "Paint the shed" in started["prompt"] and "trips/plan.md" in started["prompt"]
    assert "An old job" not in started["prompt"] and "private.md" not in started["prompt"] and "ACCOUNT-SECRET" not in started["prompt"]
    assert KEY not in json.dumps(started) and KEY not in page.html, "the key stays with the server"
    assert not glob.glob(page.home + "/state/.lock*"), "no session lock is taken"

    ears.say((0, "We could go to the lake."), (1, "My name is Alex. In June."))
    until(lambda: len(page.items("said")) == 2, "two voices, two lines")
    same([v["name"] for v in page.saw("voices")[-1]["voices"]], ["Voice 1", "Alex"], "a voice names itself")
    time.sleep(1.2)
    same(page.items("answer"), [], "it stays out of their talk")
    same(page.act(do="name", voice=1, name=" Sam  Example ")[1]["ok"], True, "a click names the other")
    until(lambda: [v["name"] for v in page.saw("voices")[-1]["voices"]] == ["Sam Example", "Alex"], "both are named")
    same(page.act(do="name", voice=9, name="Nobody")[0], 400, "a voice that is not there")

    ears.say((1, "Starship, how"), final=False)
    until(lambda: page.saw("called"), "the name shows while the sentence is still going")
    same(page.saw("live")[-1]["live"], {"text": "Starship, how", "voice": 2}, "live words, with their voice")
    ears.say((1, "Starship, how warm is June?"))
    answer = answers(page, 1)[0]
    same((answer["text"], answer["why"]), ("It is warm <b>in</b> June.", "name"), "the answer")
    assert 0.8 < answer["seconds"] < 4, answer
    asked = page.lines("claude.asked")[1]
    for line in ("[Sam Example] We could go to the lake.", "[Alex] Starship, how warm is June?", "[Note: Voice 1 is Sam Example.]"):
        assert line in asked, asked

    ears.say((0, "Alex, do you and I know each other?"))
    time.sleep(4)
    same(len(page.items("answer")), 1, "a question for somebody else gets no words")
    ears.say((0, "How warm is the water?"))
    same(answers(page, 2)[1]["why"], "question", "an open question does")

    ears.say((1, "Starship, please build us a page."))
    answers(page, 3)
    same(page.items("answer")[2]["text"], "I am passing that on.", "the request itself never shows in the answer")
    handed = until(lambda: page.saw("item", kind="handover", state="sent"), "it reaches the inbox")[0]
    same((handed["ask"], handed["to"]), ("Build the packing page & list.", "the main first mate"), "what was passed on")
    note = open(glob.glob(page.home + "/state/inbox/%s.note" % handed["note"])[0]).read()
    assert "Build the packing page & list." in note and "Sam Example, Alex" in note and "never the owner's yes" in note, note
    inbox = lambda *args: subprocess.run([ROOT + "/bin/fm-inbox.sh"] + list(args), env=dict(os.environ, FM_HOME=page.home), check=True, capture_output=True)
    inbox("progress", handed["note"], "Started.")
    until(lambda: page.saw("item", kind="handover", state="working", progress=["Started."]), "progress shows")

    page.talking = False
    assert page.stop()["kept"], "it is kept"
    same(page.saw("ended")[0]["summary"], "A lake trip\n\nTwo people planned a trip.", "the summary")
    folder = page.home + "/data/freestyle/" + page.id
    same(sorted(os.listdir(folder)), ["conversation.md", "session.json"], "the words are kept and the sound is not")
    same([stat.S_IMODE(os.stat(p).st_mode) for p in (folder, folder + "/session.json", folder + "/conversation.md")], [0o700, 0o600, 0o600], "owner only")
    words = open(folder + "/conversation.md").read()
    assert "A lake trip" in words and "**Alex**: My name is Alex. In June. Starship, how warm is June?" in words and "**Starship**: I am passing that on." in words, words
    inbox("reply", handed["note"], "The page is ready.")
    kept = page.call("GET", "/api/freestyle/session?id=" + page.id)[1]
    same([(i["state"], i["reply"]) for i in kept["items"] if i["kind"] == "handover"], [("done", "The page is ready.")], "an outcome that came later")
    same([s["id"] for s in page.call("GET", "/api/freestyle")[1]["sessions"]], [page.id], "it is listed")
    for name in ("../../config", "..", "", "/etc"):
        same(page.act(do="delete", id=name)[0], 404, "only a conversation can be deleted, not %r" % name)
    same(page.act(do="delete", id=page.id)[1], {"ok": True, "sessions": []}, "one press deletes it")
    assert not os.path.exists(folder) and os.path.exists(page.home + "/config/freestyle")


def people_talk_on_before_and_during_an_answer():
    ears = Ears()
    page = Page("over", ears)
    page.start(sound=True)  # an option there is not
    until(lambda: page.saw("stage", stage="listening"), "it is ready")
    ears.say((0, "Starship, think hard"))
    until(lambda: page.saw("stage", stage="thinking"), "it starts on an answer")
    time.sleep(0.5)
    ears.say((0, "about boats and lakes."))
    same(answers(page, 1)[0]["text"], "It is warm <b>in</b> June.", "the added words start it over")
    same(len(page.items("answer")), 1, "and it answers once")
    ears.say((0, "Starship, count slowly."))
    until(lambda: len(page.items("answer")) == 2, "a long answer")
    time.sleep(0.3)
    ears.say((0, "Okay Starship,"), final=False)
    cut = until(lambda: [i for i in page.items("answer")[1:] if i["done"]], "its name stops it at once")[0]
    assert 0 < len(cut["text"]) < 500, cut
    ears.say((0, "Okay Starship, how warm is it?"))
    answers(page, 3)
    assert "nothing was passed on from it" in page.lines("claude.asked")[-1], "it knows its answer was cut"
    ears.say((0, "Starship, arrange the chairs."))
    until(lambda: [i for i in page.items("answer") if i["text"] == "On it."], "work is being passed on")
    time.sleep(0.2)
    ears.say((0, "Thank you Starship, and how warm is it?"))
    answers(page, 5)
    same([i["ask"] for i in page.items("handover")], ["Arrange the chairs for all of the guests, near the window."], "passing work on is never cut short")
    page.stop()
    same(sorted(os.listdir(page.home + "/data/freestyle/" + page.id)), ["conversation.md", "session.json"], "sound is never kept")


def a_call_heard_before_the_end_is_answered_and_its_work_passed_on():
    def asked_then_stopped(name, words, wait):
        ears = Ears()
        page = Page(name, ears)
        page.start()
        until(lambda: page.saw("stage", stage="listening"), "it is ready")
        ears.say((0, words))
        wait(page)
        ended = page.stop()
        same(page.call("POST", "/api/freestyle/audio?id=" + page.id, b"\0\0", raw=True)[0], 409, "the microphone is off")
        return page, ended
    for name, words, wait in (
            ("stop-pause", "Starship, please build us a page.", lambda page: until(lambda: page.items("said"), "the words")),
            ("stop-thinking", "Starship, ponder this and build it.", lambda page: until(lambda: page.saw("stage", stage="thinking"), "it thinks"))):
        page, ended = asked_then_stopped(name, words, wait)
        same([(i["state"], i["ask"]) for i in page.kept()["items"] if i["kind"] == "handover"],
             [("sent", "Build the packing page & list.")], name + ": the work is passed on and kept so")
        same(len(glob.glob(page.home + "/state/inbox/*.note")), 1, "once")
        asked = page.lines("claude.asked")
        assert words in asked[-2] and "Write its summary" in asked[-1], asked
        same((ended["summary"][:11], page.troubles()), ("A lake trip", []), "and all is well")
    page, _ = asked_then_stopped("stop-question", "How warm is the water?", lambda page: until(lambda: page.items("said"), "the words"))
    same(page.items("answer"), [], "an open question may go unanswered")


def a_last_call_that_takes_too_long_is_said_plainly():
    ears = Ears()
    page = Page("stop-limit", ears)
    page.start()
    until(lambda: page.saw("stage", stage="listening"), "it is ready")
    ears.say((0, "Starship, think forever."))
    until(lambda: page.items("said"), "the words")
    began = time.time()
    page.stop()
    assert time.time() - began < 35, "the wait has a limit"
    assert "nothing was passed on" in page.troubles()[-1], page.troubles()
    assert "nothing was passed on" in page.lines("claude.asked")[-1], "the summary knows"


def last_words_that_were_not_heard_are_said_plainly():
    for name, words in (("unheard-none", None), ("unheard-after", "We could go to the lake.")):
        ears = Ears()
        page = Page(name, ears)
        page.start()
        until(lambda: page.saw("stage", stage="listening"), "it is ready")
        if words:
            ears.say((0, words))
            until(lambda: page.items("said"), "the words")
            ears.dead = True  # it takes the sound and never answers again
        else:
            ears.down = True
            ears.conn.shutdown(socket.SHUT_RDWR)
            until(lambda: "dropped" in str(page.troubles()), "the connection is gone")
        time.sleep(0.5)
        same(page.stop()["kept"], bool(words), "only written words are kept")
        assert "last words were not heard, and nothing was passed on" in page.troubles()[-1], page.troubles()
        assert "Trying again" not in page.troubles()[-1], page.troubles()
        if words:
            assert "last words were not heard, and nothing was passed on" in page.lines("claude.asked")[-1], "the summary is told"
        if shutil.which("node"):
            shown = page.drawn(page.events)["log"]
            assert "last words were not heard" in shown and "Nothing was said" not in shown, shown


def a_connection_that_is_back_in_time_leaves_no_message():
    ears = Ears()
    page = Page("back", ears)
    page.start()
    until(lambda: page.saw("stage", stage="listening"), "it is ready")
    ears.say((0, "We could go to the lake."))
    until(lambda: page.items("said"), "the words")
    ears.open.clear()
    ears.conn.shutdown(socket.SHUT_RDWR)
    until(lambda: len(ears.asks) == 2, "it is connecting again")
    assert "Trying again" in page.troubles()[-1], page.troubles()
    threading.Timer(1, ears.open.set).start()
    page.stop()
    same(page.saw("trouble")[-1]["trouble"], "", "all was heard, so no message is left")


def talking_on_while_it_gets_ready_ends_in_one_answer():
    ears = Ears()
    page = Page("early", ears, config="enabled = true\nmodel = start-8\n")
    page.start()
    until(lambda: os.path.exists(page.home + "/claude.asked") and ears.conn, "it is getting ready")
    parts = ("Starship, tell me", "about the lake.", "Starship, and the boats,", "Starship, how warm is June?")
    for count, words in enumerate(parts, 1):
        ears.say((0, words))
        until(lambda: len(page.saw("stage", stage="thinking")) == count, "it would answer now", 4)
        time.sleep(0.4)
    same(len(page.lines("claude.asked")), 1, "all of it while Claude is still getting ready")
    same(answers(page, 1)[0]["text"], "It is warm <b>in</b> June.", "the answer")
    time.sleep(1)
    same((len(page.items("answer")), len(page.lines("claude.start")), page.troubles()), (1, 1, []), "one answer, from one Claude")
    asked = page.lines("claude.asked")
    same(len(asked), 2, "asked once")
    assert all(words in asked[1] for words in parts), asked
    page.stop()


def ending_while_it_gets_ready_keeps_the_summary():
    for name, seconds, words in (("early-question", 5, "How warm is the water?"), ("early-limit", 26, "Starship, how warm is June?")):
        ears = Ears()
        page = Page(name, ears, config="enabled = true\nmodel = start-%d\n" % seconds)
        page.start()
        until(lambda: os.path.exists(page.home + "/claude.asked") and ears.conn, "it is getting ready")
        ears.say((0, words))
        until(lambda: page.saw("stage", stage="thinking"), "it would answer now", 4)
        same(page.stop()["summary"][:11], "A lake trip", "the summary is written")
        asked = page.lines("claude.asked")
        same((len(page.lines("claude.start")), len(asked)), (1, 2), "by the same Claude, which got no dropped question")
        assert words in asked[1], "and knows the words"


def with_inbox(name, script, more=lambda page, ears: None):
    """A conversation that asks for work and is ended after <more>, with <script> run before the real inbox command."""
    root = os.path.join(TMP, name + "-root")
    os.makedirs(root + "/bin")
    for part in os.listdir(ROOT):
        if part not in ("bin", ".git"):
            os.symlink(os.path.join(ROOT, part), os.path.join(root, part))
    for part in os.listdir(ROOT + "/bin"):
        if part not in ("fm-inbox.sh", "__pycache__"):
            os.symlink(os.path.join(ROOT, "bin", part), os.path.join(root, "bin", part))
    with open(root + "/bin/fm-inbox.sh", "w") as out:
        out.write('#!/bin/sh\nreal="%s/bin/fm-inbox.sh"\n%s\nexec "$real" "$@"\n' % (ROOT, script))
    os.chmod(root + "/bin/fm-inbox.sh", 0o755)
    ears = Ears()
    page = Page(name, ears, root=root)
    page.start()
    until(lambda: page.saw("stage", stage="listening"), "it is ready")
    ears.say((0, "Starship, please build us a page."))
    until(lambda: page.items("handover"), "the work is on its way")
    more(page, ears)
    page.stop()
    return page


def a_restarted_claude_knows_what_became_of_the_work():
    def crash(page, ears):
        until(lambda: page.saw("item", kind="handover", state="failed"), "the work did not arrive")
        ears.say((0, "Starship, crash once and say how the page is going."))
        answers(page, 2)
    page = with_inbox("crash-told", '[ "$1" != note ] || exit 1', crash)
    asked = page.lines("claude.asked")
    again = [i for i, text in enumerate(asked) if "restarted" in text]
    same(len(again), 1, "it was started again once")
    assert "Could not be handed to the main first mate: Build the packing page & list." in asked[again[0]], asked[again[0]]
    assert "could not be passed to the main first mate; nothing was started" in asked[again[0] + 1], "the note it had not answered to is told again"

    def crash_later(page, ears):
        note = until(lambda: page.saw("item", kind="handover", state="sent"), "the work arrived")[0]["note"]
        subprocess.run([ROOT + "/bin/fm-inbox.sh", "reply", note, "The page is ready."], env=dict(os.environ, FM_HOME=page.home), check=True,
                       capture_output=True)
        until(lambda: page.saw("item", kind="handover", state="done"), "the outcome shows")
        ears.say((0, "Starship, how warm is June?"))
        answers(page, 2)
        ears.say((0, "Starship, crash once and say how the page is going."))
        answers(page, 3)
    page = with_inbox("crash-outcome", "", crash_later)
    earlier = [text for text in page.lines("claude.asked") if "restarted" in text][0]
    assert "Handed to the main first mate: Build the packing page & list. Since then: The page is ready." in earlier, earlier


def work_saved_before_the_inbox_hung_counts_as_passed_on():
    page = with_inbox("hanging", """case $1 in
      note) "$real" "$@" >/dev/null; exec sleep 90 ;;
      receipts) sleep 4 ;;
    esac""")
    handed = [i for i in page.kept()["items"] if i["kind"] == "handover"][0]
    same((handed["state"], [handed["note"]]), ("sent", [os.path.basename(p)[:-5] for p in glob.glob(page.home + "/state/inbox/*.note")]),
         "the note that is there is found")
    assert "nothing was started" not in page.lines("claude.asked")[-1], "and nobody is told otherwise"


def work_that_may_or_may_not_have_arrived_is_said_so():
    page = with_inbox("unsure", 'case $1 in note) "$real" "$@" >/dev/null; exit 1 ;; receipts) exit 1 ;; esac')
    same([i["state"] for i in page.kept()["items"] if i["kind"] == "handover"], ["unsure"], "it is kept as not known")
    asked = page.lines("claude.asked")[-1]
    assert "not known whether the request reached" in asked and "nothing was started" not in asked, asked
    assert "Not known whether it reached the main first mate" in page.read("data/freestyle/%s/conversation.md" % page.id)
    if shutil.which("node"):
        shown = page.drawn(page.events)["log"]
        assert "not known whether this reached the main first mate" in shown and "nothing was started" not in shown, shown


def the_end_waits_for_what_became_of_the_work():
    page = with_inbox("slow", '[ "$1" != note ] || sleep 2')
    handed = [i for i in page.kept()["items"] if i["kind"] == "handover"][0]
    assert handed["state"] == "sent" and handed["note"], handed
    page = with_inbox("failing", '[ "$1" != note ] || { sleep 1; exit 1; }')
    same([i["state"] for i in page.kept()["items"] if i["kind"] == "handover"], ["failed"], "it is kept as not passed on")
    same(page.items("handover")[0]["state"], "failed", "and shown so")
    assert "Could not be handed to the main first mate" in page.read("data/freestyle/%s/conversation.md" % page.id)
    assert "could not be passed to the main first mate" in page.lines("claude.asked")[-1], "the summary is told"


def claude_is_given_only_what_it_may_read():
    ears = Ears()
    page = Page("shelf", ears)
    readable = ["backlog.md", "captain.md", "fix-a1/page.html", "fix-a1/report.md", "notes/deep/idea.md", "trips/costs.csv", "trips/monkey.md", "trips/plan.md"]
    private = ["accounts/claude/team/login.md", "backups/old.md", "freestyle/2026-01-01-000000-abcdef/conversation.md", "bridge-view-passcode.txt",
               "deepgram_key.md", "notes/api-key.txt", "notes/API-KEY.md", "notes/Passwords.md", "notes/id_rsa.txt", "keys/deepgram.txt", "notes/door-token.md",
               "notes/client-secret.html", "notes/auth.json", "notes/id_ed25519", "notes/.env", "notes/.hidden.md"]
    for name in readable + private:
        if not os.path.exists(page.home + "/data/" + name):
            os.makedirs(os.path.dirname(page.home + "/data/" + name), exist_ok=True)
            page.write("data/" + name, "x\n")
    page.write("config/private.md", "x\n")
    os.symlink(page.home + "/config/private.md", page.home + "/data/notes/linked.md")
    page.start()
    until(lambda: page.saw("stage", stage="listening"), "it is ready")
    started = page.lines("claude.start")[0]
    there = lambda shelf: sorted(os.path.relpath(os.path.join(at, name), shelf) for at, _, names in os.walk(shelf) for name in names)
    until(lambda: there(started["cwd"]) == readable, "its folder holds the notes, plans, reports and backlog")
    time.sleep(0.5)
    same(there(started["cwd"]), readable, "and nothing else")
    for name in private + ["notes/linked.md"]:
        assert name not in started["prompt"], name + " is not even named"
    for name in readable:
        assert name in started["prompt"], name + " is named"
    ears.say((0, "Hello there."))
    until(lambda: page.items("said"), "the words")
    page.stop()
    assert not os.path.exists(started["cwd"]), "the folder goes with the conversation"
    same(page.read("data/trips/plan.md"), "the plan\n", "and the notes stay")

    sys.path.insert(0, ROOT + "/bin")
    from pathlib import Path
    import fm_freestyle
    data, shelf = Path(page.home) / "data", Path(page.home) / "shelf"
    shelf.mkdir()
    fill = lambda: fm_freestyle.fill_shelf(data, shelf, fm_freestyle.readable_files(data), lambda: True)
    fill()
    os.unlink(str(data / "trips/costs.csv"))
    page.write("data/notes/new.md", "new\n")
    page.write("data/plan.tmp", "a newer plan\n")
    os.replace(str(data / "plan.tmp"), str(data / "trips/plan.md"))
    fill()
    same(there(str(shelf)), sorted(set(readable) - {"trips/costs.csv"} | {"notes/new.md"}), "a later look adds and removes")
    same((shelf / "trips/plan.md").read_text(), "a newer plan\n", "and takes the newer words")


def shared_preferences_still_reach_second_mates_meanwhile():
    def pass_on(source, to):
        done = subprocess.run(["bash", "-c", '. "$1"; propagate_shared_captain_preferences "$2" "$3"', "bash",
                               ROOT + "/bin/fm-config-inherit-lib.sh", source, to], capture_output=True, text=True,
                              env={k: v for k, v in os.environ.items() if not k.startswith("FM_")})
        same((done.returncode, done.stderr), (0, ""), "the preferences are passed on")

    header = "main-authoritative, read-only in secondmate homes, must not be edited there\n" \
             "secondmates route new durable captain preferences to the main firstmate through marked status or a document pointer\n"
    page = Page("shared", Ears())
    page.write("data/captain-shared.md", header + "tea\n")
    page.start()
    until(lambda: page.saw("stage", stage="listening"), "it is ready")
    on_shelf = page.lines("claude.start")[0]["cwd"] + "/captain-shared.md"
    until(lambda: os.path.exists(on_shelf) and open(on_shelf).read() == header + "tea\n", "Claude can read the preferences")
    until(lambda: os.path.exists(os.path.dirname(on_shelf) + "/backlog.md"), "the notes are there")
    second = os.path.join(TMP, "shared-second/data")
    pass_on(page.home + "/data", second)
    same(open(second + "/captain-shared.md").read(), header + "tea\n", "a second mate gets them during a conversation")
    same(os.stat(on_shelf).st_mode & 0o077, 0, "only the owner can read the copy")

    sys.path.insert(0, ROOT + "/bin")
    from pathlib import Path
    import fm_freestyle
    data, shelf = Path(page.home) / "data", Path(page.home) / "shelf"
    shelf.mkdir()
    fill = lambda: fm_freestyle.fill_shelf(data, shelf, fm_freestyle.readable_files(data), lambda: True)
    fill()
    first = (shelf / "captain-shared.md").stat().st_ino
    fill()
    same((shelf / "captain-shared.md").stat().st_ino, first, "an unchanged file is left alone")
    main = os.path.join(TMP, "shared-main")
    os.mkdir(main)
    with open(main + "/captain-shared.md", "w") as out:
        out.write(header + "jam\n")
    pass_on(main, str(data))
    fill()
    same((shelf / "captain-shared.md").read_text(), header + "jam\n", "a home in a conversation takes new ones, and the next look shows them")
    pass_on(str(data), second)
    page.stop()


def a_home_of_many_files_does_not_delay_the_first_answer():
    # Each link takes 10 ms here, so on any disk the filling lasts 40 s, longer
    # than all the waits below together.
    ears, count = Ears(), 4000
    slow = os.path.join(TMP, "slow-links.py")
    with open(slow, "w") as out:
        out.write("""import os, runpy, sys, time
link = os.link
def slow_link(*args, **more):
    time.sleep(0.01)
    link(*args, **more)
os.link = slow_link
sys.path.insert(0, %r)
runpy.run_path(%r, run_name="__main__")
""" % (os.path.join(ROOT, "bin"), os.path.join(ROOT, "bin/fm-web.py")))
    page = Page("many", ears, code=slow)
    for i in range(count):
        folder = page.home + "/data/old-%d" % (i // 100)
        if i % 100 == 0:
            os.mkdir(folder)
        path = folder + "/%d.md" % i
        open(path, "w").close()
        os.utime(path, (1e9, 1e9))
    page.start()
    until(lambda: page.saw("stage", stage="listening"), "it is ready")
    shelf = page.lines("claude.start")[0]["cwd"]
    filled = lambda: sum(len(names) for _, _, names in os.walk(shelf))
    until(lambda: os.path.exists(shelf + "/trips/plan.md"), "the newest notes come first", 2)
    ears.say((0, "Starship, how warm is June?"))
    answers(page, 1)
    assert filled() < count, "it answers while the folder is still being filled"
    began = time.time()
    page.stop()
    took = time.time() - began
    assert took < 4, "ending does not wait for the filling: %.1f s" % took
    assert not os.path.exists(shelf), "and leaves no folder"


def an_answer_that_fails_is_said_or_asked_again():
    ears = Ears()
    page = Page("fails", ears)
    page.start()
    until(lambda: page.saw("stage", stage="listening"), "it is ready")
    ears.say((0, "Starship, overload."))
    until(lambda: "Overloaded" in str(page.troubles()), "the reason shows")
    ears.say((0, "Starship, never mind."))
    until(lambda: "Say its name to ask again" in str(page.troubles()[1:]), "no words at all is said too")
    ears.say((0, "Starship, crash once and tell me how warm June is."))
    until(lambda: "out of memory" in str(page.troubles()), "why it stopped shows")
    same(answers(page, 1)[0]["text"], "It is warm <b>in</b> June.", "the call is asked again by itself")
    assert 0.8 < page.items("answer")[0]["seconds"] < 30, page.items("answer")
    same(page.saw("trouble")[-1]["trouble"], "", "and the trouble is over")
    page.stop()

    page = Page("penniless", Ears(), config="enabled = true\nmodel = penniless\n")
    page.start()
    until(lambda: page.saw("ended"), "a Claude that cannot answer ends it")
    page.talking = False
    assert "Credit balance is too low" in str(page.troubles()), page.events
    same(page.saw("stage", stage="listening"), [], "and it never counted as ready")


def a_connection_that_goes_silent_is_opened_again_with_its_sound():
    ears = Ears()
    page = Page("stalled", ears)
    page.start()
    until(lambda: page.saw("stage", stage="listening"), "it is ready")
    time.sleep(1)
    ears.say((0, "Hello there."))
    until(lambda: page.items("said"), "the first line")
    ears.dead, heard = True, page.sent
    until(lambda: len(ears.asks) == 2, "it connects again", 20)
    unheard = page.sent - heard
    assert unheard > 32000 * 3, "there were seconds nobody heard"
    until(lambda: not ears.dead and ears.sound >= unheard - 6400, "they come again", 5)
    page.stop()


def a_quiet_room_keeps_its_connection():
    ears = Ears()
    page = Page("quiet", ears)
    page.start()
    until(lambda: page.saw("stage", stage="listening"), "it is ready")
    time.sleep(11)
    same((len(ears.asks), page.troubles()), (1, []), "one connection, and no trouble")
    page.stop()


def one_conversation_ends_while_the_next_begins():
    ears = Ears()
    page = Page("two", ears)
    page.start()
    until(lambda: page.saw("stage", stage="listening"), "it is ready")
    ears.say((0, "This is Sam. A long goodbye."))
    until(lambda: page.items("said"), "the words")
    first, page.talking = page.id, False
    page.act(do="stop")
    status, answer = page.act(do="start", rate=16000)
    same(status, 200, "the next one starts at once")
    page.id = answer["id"]
    until(lambda: page.saw("ended"), "the first is saved")
    until(lambda: page.saw("stage", stage="listening", talk=page.id), "the second is ready")
    events = list(page.events)
    started = [i for i, (k, e) in enumerate(events) if k == "state" and e["session"]["id"] == page.id][0]
    assert [e for k, e in events[started:] if e.get("talk") == first], "the first was still going on"
    same([k for k, e in events if k != "state" and e.get("talk") not in (first, page.id)], [], "every event names its conversation")
    if shutil.which("node"):
        # The same events again, with the first conversation's own words and voices repeated late.
        late = [(k, e) for k, e in events[:started] if k in ("item", "voices", "live")]
        shown = page.drawn(events + late)
        assert "goodbye" in shown["before"], shown
        assert "goodbye" not in shown["log"] and "Sam" not in shown["voices"], shown
        same(shown["stage"], "Listening", "the page shows the second one")
        assert "saved on this Mac and can be deleted" in shown["log"], shown
    page.stop_and_forget()


def two_people_the_live_labels_take_for_one_are_told_apart():
    ears = Ears()
    page = Page("apart", ears)
    page.start()
    until(lambda: page.saw("stage", stage="listening"), "it is ready")
    ears.apart = True
    page.speak(ears, (1, "This is Alex."), (2, "This is Sam."))
    until(lambda: page.lines_said() == [("Alex", "This is Alex."), ("Sam", "This is Sam.")], "two introductions in one breath are two people", 1)
    until(lambda: ears.again, "the sound is heard again")
    path, headers = ears.again[0]
    query = parse_qs(urlparse(path).query)
    same((query["diarize_model"], query["sample_rate"], query["mip_opt_out"], headers["Authorization"]),
         (["latest"], ["16000"], ["true"], "Token " + KEY), "what Deepgram is asked for")
    page.speak(ears, (2, "I came by bike."), (1, "I took the train today."), (2, "It was fast."))
    want = [("Alex", "This is Alex."), ("Sam", "This is Sam. I came by bike."), ("Alex", "I took the train today."), ("Sam", "It was fast.")]
    until(lambda: page.turns() == want, "a line that three people said is cut where the voice changes")
    same(len(page.call_state()["voices"]), 2, "and nobody is made up")
    same(page.saw("hint"), [], "there is nothing to ask for")
    if shutil.which("node"):
        shown = page.drawn(list(page.events))["log"]
        places = [shown.index(said) for said in ("This is Alex.", "I came by bike.", "I took the train today.", "It was fast.")]
        same(places, sorted(places), "the page keeps the order")
        assert "three" not in shown and shown.count("I took the train today.") == 1, shown

    # What Claude was told under the wrong name is put right with the next words.
    ears.slow = 3
    page.speak(ears, (1, "Starship, how warm is June?"))
    answers(page, 1)
    until(lambda: page.lines_said()[-1] == ("Alex", "Starship, how warm is June?"), "the line moves")
    page.speak(ears, (1, "Starship, and in July?"))
    answers(page, 2)
    asked = page.lines("claude.asked")[1:]
    assert "[Sam] Starship, how warm is June?" in asked[0], asked
    assert "“Starship, how warm is June?” was said by Alex, not Sam." in asked[1], asked
    page.stop()
    same([v["name"] for v in page.kept()["voices"]], ["Alex", "Sam"], "both are kept")


def what_it_needs_is_said_when_two_voices_sound_the_same():
    ears = Ears()
    page = Page("alike", ears)
    page.start()
    until(lambda: page.saw("stage", stage="listening"), "it is ready")
    ears.apart = False
    page.speak(ears, (1, "This is Alex."))
    until(lambda: ears.again, "one voice so far")
    page.speak(ears, (2, "Hi. This is Sam."))
    hint = until(lambda: page.saw("hint"), "it says what it needs")[0]["hint"]
    assert "Alex" in hint and "Sam" in hint and "Each of you, say a sentence or two." in hint, hint
    same(page.lines_said()[0], ("Alex", "This is Alex."), "the first name stays")
    same(page.lines_said()[1:], [("Sam", "Hi. This is Sam.")], "and the second has a line of its own")
    if shutil.which("node"):
        assert "Each of you, say a sentence or two." in page.drawn(list(page.events))["log"], "the page shows it"
    ears.apart = True
    page.speak(ears, (1, "I came in by train this morning."), (2, "And I live around the corner."))
    until(lambda: page.saw("hint")[-1]["hint"] == "", "and takes it back once it can tell")
    same([(name, said) for name, said in page.lines_said() if "I " in said],
         [("Alex", "I came in by train this morning."), ("Sam", "And I live around the corner.")], "with every line under the right name")
    page.stop()


def words_that_may_be_either_persons_stay_where_they_are():
    ears = Ears()
    page = Page("either", ears)
    page.start()
    until(lambda: page.saw("stage", stage="listening"), "it is ready")
    # Both introductions sound like one person, and whoever talks on sounds like another.
    ears.apart, ears.mixed = True, {2000: 1000}
    page.speak(ears, (1, "This is Alex."), (2, "This is Sam."), (3, "I came by the early train today."))
    hint = until(lambda: page.saw("hint"), "it says what it needs")[-1]["hint"]
    assert "Alex" in hint and "Sam" in hint, hint
    same(page.turns(), [("Alex", "This is Alex."), ("Sam", "This is Sam. I came by the early train today.")], "no line moves")
    same([v["name"] for v in page.call_state()["voices"]], ["Alex", "Sam"], "and nobody is made up")
    page.stop_and_forget()


def an_introduction_may_begin_with_and():
    ears = Ears()
    page = Page("and", ears)
    page.start()
    until(lambda: page.saw("stage", stage="listening"), "it is ready")
    ears.say((0, "This is Alex. And this is Sam, hello."))
    until(lambda: page.items("said"), "the words")
    same(page.turns(), [("Alex", "This is Alex."), ("Sam", "And this is Sam, hello.")], "in one message")
    ears.say((0, "And this is Kim."))
    until(lambda: "Kim" in str(page.turns()), "more words")
    same(page.turns()[-1], ("Kim", "And this is Kim."), "and in a message of its own")
    ears.say((0, "And my name is Lee."))
    until(lambda: "Lee" in str(page.turns()), "more words")
    same(page.turns()[-1], ("Lee", "And my name is Lee."), "also the other way to say it")
    page.stop_and_forget()


def one_press_puts_a_line_right():
    ears = Ears()
    page = Page("press", ears)
    page.start()
    until(lambda: page.saw("stage", stage="listening"), "it is ready")
    page.speak(ears, (1, "This is Alex."))
    until(lambda: page.items("said"), "the first line")
    page.speak(ears, (2, "My name is Sam."))
    assert "cannot check right now" in until(lambda: page.saw("hint"), "a listen that fails is not silent")[0]["hint"]
    time.sleep(6)
    page.speak(ears, (1, "I like boats."))
    wrong = until(lambda: [i for i in page.items("said") if i["text"] == "I like boats."], "a line under the last name")[0]
    same(page.lines_said()[-1][0], "Sam", "which is the wrong one")
    ears.apart = True
    same(page.act(do="move", item=wrong["id"], voice=1)[0], 200, "one press")
    same(page.lines_said()[-1], ("Alex", "I like boats."), "moves it")
    same(page.act(do="move", item=wrong["id"], voice=0)[0], 200, "or to somebody new")
    same(page.lines_said()[-1], ("Voice 3", "I like boats."), "with a voice of their own")
    same(page.act(do="move", item=wrong["id"], voice=1)[0], 200, "and back")
    same([v["name"] for v in page.call_state()["voices"]], ["Alex", "Sam"], "a voice nobody has is gone")
    for ask in ({"item": wrong["id"], "voice": 7}, {"item": "nothing", "voice": 1}, {"item": wrong["id"], "voice": True}, {"item": 3, "voice": 1}):
        same(page.act(do="move", **ask)[0], 400, "not %r" % ask)
    page.stop()
    same(page.act(do="move", item=wrong["id"], voice=2)[0], 400, "nor after the end")
    same(page.kept()["items"][-1]["voice"], 1, "it is kept as moved")


def an_old_line_put_right_leaves_who_is_talking_now():
    ears = Ears()
    page = Page("oldline", ears)
    page.start()
    until(lambda: page.saw("stage", stage="listening"), "it is ready")
    page.speak(ears, (1, "This is Alex."))
    page.speak(ears, (2, "My name is Sam."))
    time.sleep(6)
    page.speak(ears, (1, "I like boats."))
    wrong = until(lambda: [i for i in page.items("said") if i["text"] == "I like boats."], "Alex's line under Sam")[0]
    time.sleep(6)
    page.speak(ears, (2, "We sail on Sunday."))
    until(lambda: "We sail on Sunday." in page.turns()[-1][1], "Sam talks on")
    same(page.act(do="move", item=wrong["id"], voice=1)[0], 200, "the old line is put right")
    page.speak(ears, (2, "Bring a coat."))
    until(lambda: "Bring a coat." in page.turns()[-1][1], "Sam talks on after it")
    same(page.turns()[-2:], [("Alex", "I like boats."), ("Sam", "We sail on Sunday. Bring a coat.")], "and is still Sam")
    page.stop_and_forget()


def a_press_that_fails_says_so_for_a_moment():
    if not shutil.which("node"):
        return
    ears = Ears()
    page = Page("failedpress", ears)
    page.start()
    until(lambda: page.saw("stage", stage="listening"), "it is ready")
    ears.say((0, "This is Alex."))
    until(lambda: page.items("said"), "a line")
    refused = page.act(do="move", item="nothing", voice=0)[1]
    state = {"session": dict(page.call_state(), hint="Say a sentence or two.")}
    first, failed, later, again, moved = page.drawn([("state", state), ("press move", refused), ("time passes", None),
                                                     ("press move", refused), ("press move", {"ok": True})])["logs"]
    for shown, hint, error, when in ((first, 1, 0, "at first"), (failed, 0, 1, "after a failed press"), (later, 1, 0, "a moment later"),
                                     (again, 0, 1, "after another"), (moved, 1, 0, "after one that worked")):
        same((shown.count("Say a sentence or two."), shown.count(refused["said"])), (hint, error), "the hint and the error " + when)
    page.stop_and_forget()


def a_second_person_heard_late_is_one_new_voice():
    ears = Ears()
    page = Page("late", ears)
    page.start()
    until(lambda: page.saw("stage", stage="listening"), "it is ready")
    page.pace, ears.apart = 3, False
    alex, sam = "We could take the early train to the lake.", "I would rather drive there."
    page.speak(ears, (1, alex), (2, sam))
    until(lambda: len(ears.again) == 1, "one voice in the first listen")
    page.speak(ears, (1, "The train is cheaper."))
    until(lambda: len(ears.again) == 2, "and in the second")
    time.sleep(0.5)
    ears.apart = True
    page.speak(ears, (1, "It also leaves from just around the corner here."))
    until(lambda: len(ears.again) == 3, "the third tells them apart, and is outvoted")
    time.sleep(0.5)
    same([v["name"] for v in page.call_state()["voices"]], ["Voice 1"], "nobody without a word is shown")
    page.speak(ears, (1, "And it is quiet."))
    until(lambda: page.turns()[:2] == [("Voice 1", alex), ("Voice 2", sam)], "the fourth settles it")
    same(len(page.turns()), 3, "the rest stays with the first")
    same({v["name"] for e in page.saw("voices") for v in e["voices"]}, {"Voice 1", "Voice 2"}, "nobody else ever showed")
    page.stop_and_forget()


def the_last_words_are_heard_again_after_a_listen_under_way():
    ears = Ears()
    page = Page("lastwords", ears)
    page.start()
    until(lambda: page.saw("stage", stage="listening"), "it is ready")
    ears.apart = True
    page.speak(ears, (1, "This is Alex."), (2, "This is Sam."))
    until(lambda: len(ears.again) == 1, "both are known")
    time.sleep(0.5)
    ears.slow = 5
    page.speak(ears, (2, "I came by bike today."))
    until(lambda: len(ears.again) == 2, "a listen is under way")
    ears.slow = 0
    page.speak(ears, (1, "We leave on Sunday."))
    until(lambda: "We leave on Sunday." in page.turns()[-1][1], "the last words")
    same(page.turns()[-1][0], "Sam", "under the live label at first")
    page.stop()
    kept = page.kept()
    names = {voice["n"]: voice["name"] for voice in kept["voices"]}
    same(in_turns((names[item["voice"]], item["text"]) for item in kept["items"])[-1], ("Alex", "We leave on Sunday."), "kept under the right name")


# The real server, which on a signal writes down how much of the microphone's sound can be reached from its conversation.
REACHES = """
import gc, os, runpy, signal, struct, sys, types
sys.path.insert(0, os.path.dirname(sys.argv[1]))
def reach(*_):
    import fm_freestyle
    left = [o for o in gc.get_objects() if isinstance(o, fm_freestyle.Session)]
    seen, held = set(), 0
    while left:
        one = left.pop()
        if id(one) in seen or isinstance(one, (type, types.ModuleType, type(reach), type(sys._getframe()))):
            continue
        seen.add(id(one))
        if isinstance(one, (bytes, bytearray)):
            held += len(one) if struct.pack("<h", 1000) * 100 in one else 0
        left += gc.get_referents(one)
    with open(sys.argv[2] + ".part", "w") as out:
        out.write(str(held))
    os.replace(sys.argv[2] + ".part", sys.argv[2])
signal.signal(signal.SIGUSR1, reach)
code = sys.argv[1]
sys.argv = [code] + sys.argv[3:]
runpy.run_path(code, run_name="__main__")
"""


def no_sound_is_held_after_the_end():
    told = os.path.join(TMP, "reached")
    wrapper = os.path.join(TMP, "reaches.py")
    with open(wrapper, "w") as out:
        out.write(REACHES.replace("sys.argv[1]", repr(os.path.join(ROOT, "bin/fm-web.py"))).replace("sys.argv[2]", repr(told))
                  .replace("sys.argv[3:]", "sys.argv[1:]"))
    ears = Ears()
    page = Page("released", ears, code=wrapper)

    def reached():
        if os.path.exists(told):
            os.remove(told)
        page.server.send_signal(signal.SIGUSR1)
        until(lambda: os.path.exists(told), "the server looks")
        with open(told) as handle:
            return int(handle.read())

    page.start()
    until(lambda: page.saw("stage", stage="listening"), "it is ready")
    page.speak(ears, (1, "We could take the train."))
    line = until(lambda: page.items("said"), "a line")[0]
    same(page.act(do="move", item=line["id"], voice=0)[0], 200, "a voice with a sample")
    assert reached() > 32000, "the sound is held meanwhile"
    page.stop()
    same(reached(), 0, "none of it after the end")


def a_new_voice_gets_the_name_just_given_and_no_other():
    sys.path.insert(0, os.path.join(ROOT, "bin"))
    import fm_freestyle_voices as v

    def heard_as(samples_of, words, speaker_of):
        """judge on sound made of one value a person; words are (person, seconds, voice, sure, live label or else 0)."""
        sound, said = v.Sound(16000), []
        samples, at = v.Samples(sound), 0
        for person, seconds, voice, sure, *live in samples_of + words:
            end = sound.add(struct.pack("<h", person) * int(16000 * seconds))
            word = dict(text="Words.", start=at, end=end, voice=voice, sure=sure, line=1, live=(0, *(live or [0])))
            samples.learn(voice, [word]) if len(said) < len(samples_of) else None
            said.append(word)
            at = end
        recording = v.Recording(sound, samples, said[len(samples_of):])
        answer = []
        for place in range(0, len(recording.pcm) - 1600, 1600):
            value = struct.unpack_from("<h", recording.pcm, place)[0]
            if value:
                answer.append((place / 32000, place / 32000 + 0.05, speaker_of[value]))
        _, owner, alike = v.judge(recording, answer, [1, 2, 3, 4])
        return owner, {speaker: sorted(voices) for speaker, voices in alike.items()}

    # Persons 1 and 2 are Alex and Sam, whose sound so far is under one speaker; whoever 3 is has another.
    merged = {1: 0, 2: 0, 3: 1}
    same(heard_as([(1, 6, 1, 0)], [(2, 1.2, 2, v.LIKELY), (3, 3, 2, 0)], merged), ({0: 1, 1: 2}, {}), "Sam was just introduced, and then a new voice speaks")
    same(heard_as([(1, 6, 1, 0)], [(2, 1.2, 2, v.LIKELY), (3, 3, 3, 0, 1)], merged), ({0: 1, 1: 2}, {}), "also under a live label of its own")
    same(heard_as([(1, 6, 1, 0)], [(3, 3, 3, 0, 1), (2, 1.2, 2, v.LIKELY)], merged), ({0: 1, 1: 3}, {0: [1, 2]}), "but not somebody who was there before Sam")
    same(heard_as([(1, 6, 1, 0)], [(3, 3, 1, 0), (2, 1.2, 2, v.LIKELY)], merged), ({0: 1, 1: None}, {0: [1, 2]}), "also when the live label was Alex's")
    same(heard_as([(1, 6, 1, 0)], [(3, 0.3, 1, 0), (2, 1.2, 2, v.LIKELY), (3, 3, 2, 0)], merged), ({0: 1, 1: 2}, {}), "one short word before it does not count")
    same(heard_as([(1, 6, 1, 0)], [(3, 3, 2, 0, 1), (2, 1.2, 2, v.LIKELY, 1)], merged), ({0: 1, 1: 2}, {}), "what Sam said before giving the name is Sam's")

    same(heard_as([(1, 6, 1, 0)], [(2, 1.2, 2, v.LIKELY, 1), (3, 3, 1, 0)], merged), ({0: 1, 1: 2}, {}), "nor does it matter that Sam talks on under Alex's label")

    # As little is known of Alex as of Sam, so nobody can tell who talks on, whatever the live labels say.
    for alex, sam in ((1.5, 1.2), (1.2, 1.2), (1.2, 1.5)):
        names = [(1, alex, 1, v.LIKELY), (2, sam, 2, v.LIKELY, 1)]
        for when, talk in (("under Sam's label", [(3, 3, 2, 0, 1)]), ("under Alex's label", [(3, 3, 1, 0)]), ("under a label of its own", [(3, 3, 3, 0, 2)]),
                           ("after Alex, both under Alex's label", [(1, 5, 1, 0), (3, 3, 1, 0)]),
                           ("after Alex, each under their own label", [(1, 3, 1, 0), (3, 6, 2, 0, 1)])):
            owner, alike = heard_as([], names + talk, merged)
            same((1 in owner, alike), (False, {0: [1, 2], 1: [1, 2]}), "no line moves: somebody talks " + when)
        owner, alike = heard_as([], [(1, alex, 1, v.LIKELY), (2, sam, 2, v.LIKELY), (3, 3, 2, 0)], merged)
        same((1 in owner, alike), (False, {0: [1, 2], 1: [1, 2]}), "nor when one label had them all")
    # Nor when Sam, of whom far less is known, came too late to be who talked before.
    for alex in (1.2, 1.5, 1.8):
        owner, alike = heard_as([], [(1, alex, 1, v.LIKELY), (3, 3, 1, 0), (2, 0.8, 2, v.LIKELY)], merged)
        same((1 in owner, alike), (False, {0: [1, 2], 1: [1, 2]}), "somebody talks between the two names")
    # Nor with three people or more, also when the first is known well: no line moves and nobody is made up.
    for samples_of, first in (([], [(1, 1.2, 1, v.LIKELY)]), ([(1, 6, 1, 0)], [])):
        names = first + [(2, 1.2, 2, v.LIKELY), (2, 1.2, 3, v.LIKELY)]
        for talk in ([(3, 3, 3, 0)], [(3, 3, 2, 0)]):
            owner, alike = heard_as(samples_of, names + talk, merged)
            same((1 in owner, alike), (False, {0: [1, 2, 3], 1: [1, 2, 3]}), "one of three talks on")
    owner, alike = heard_as([], [(1, 1.2, 1, v.LIKELY), (1, 1.2, 2, v.LIKELY), (2, 1.2, 3, v.LIKELY), (2, 1.2, 4, v.LIKELY), (3, 3, 4, 0)], {1: 0, 2: 1, 3: 2})
    same((2 in owner, alike), (False, {0: [1, 2], 1: [3, 4], 2: [1, 2, 3, 4]}), "one of two pairs talks on")
    same(heard_as([], [(1, 3, 1, v.LIKELY), (2, 1.2, 2, v.LIKELY), (3, 3, 2, 0)], merged), ({0: 1, 1: 2}, {}), "far more is known of Alex")
    same(heard_as([(1, 6, 1, 0)], [(2, 5, 2, v.LIKELY), (3, 3, 3, 0, 1)], merged), ({0: 1, 1: 3}, {0: [1, 2]}), "nor once Sam is known well")


def a_voice_is_known_by_its_sample_later_on():
    sys.path.insert(0, os.path.join(ROOT, "bin"))
    import fm_freestyle_voices as v
    sound = v.Sound(16000)
    lay = lambda value, seconds: sound.add(struct.pack("<h", value) * int(16000 * seconds))
    word = lambda text, start, end, voice, sure=0: dict(text=text, start=start, end=end, voice=voice, sure=sure, line=1, live=(0, 0))
    samples = v.Samples(sound)
    lay(1, 5), lay(2, 5)
    samples.learn(1, [word("long", 0, 5, 1)])
    samples.learn(2, [word("long", 5, 10, 2)])
    for _ in range(20):
        lay(0, 10)
    same((len(sound.held) <= (v.KEEP_SECONDS + 21) * 32000, sound.cut(0, 5)), (True, b""), "only the last minutes of sound are held")
    lay(2, 2), lay(1, 2)
    words = [word("Good.", 210.1, 211.9, 3), word("Yes.", 212.1, 213.9, 3)]
    recording = v.Recording(sound, samples, words)
    heard = []
    for at in range(0, len(recording.pcm) - 1600, 1600):
        value = struct.unpack_from("<h", recording.pcm, at)[0]
        if value:
            heard.append((at / 32000, at / 32000 + 0.05, {1: 7, 2: 4}[value]))
    found, owner, alike = v.judge(recording, heard, [1, 2, 3])
    same([(said[0]["text"], owner[speaker]) for said, speaker in found], [("Good.", 2), ("Yes.", 1)], "each is known again")
    same(alike, {}, "and not mixed up")
    same(samples.seconds(1), 5, "a voice keeps its sample")
    samples.unlearn(0, 1)
    same((samples.seconds(1), samples.seconds(2)), (0, 5), "until its words turn out to be somebody else's")
    for said, want in (("This is Alex. This is Sam.", ["Alex", "Sam"]), ("This is Alex, this is Sam.", ["Alex", "Sam"]),
                       ("This is Alex and this is Sam.", ["Alex", "Sam"]), ("Hi, this is Sam speaking.", ["Sam"]),
                       ("This is Alex. And this is Sam, hello.", ["Alex", "Sam"]), ("And this is Sam.", ["Sam"]), ("And hi, this is Sam.", ["Sam"]),
                       ("It rains. And this is Sam.", ["Sam"]),
                       ("This is Alex and my name is Sam.", ["Alex", "Sam"]), ("This is Alex and hi, this is Sam.", ["Alex", "Sam"]),
                       ("This is Alex hi this is Sam.", ["Alex", "Sam"]), ("This is Alex my name's Sam.", ["Alex", "Sam"]), ("And this is great.", []), ("We went and this is June.", []),
                       ("My name's Alex.", ["Alex"]), ("I think this is June. This is great.", [])):
        same([name for _, _, name, _ in v.introductions([{"text": one} for one in said.split()])], want, said)
    # A greeting belongs to whoever gives a name after it, also when it names somebody else.
    for said, want in (("Hi Alex, this is Sam.", [(0, "Sam")]), ("Hey Alex this is Sam speaking.", [(0, "Sam")]),
                       ("Hello Alex, my name is Sam.", [(0, "Sam")]), ("Hi Alex. This is Sam.", [(0, "Sam")]),
                       ("Hi Alex! This is Sam.", [(0, "Sam")]), ("Hi Starship, this is Sam.", [(0, "Sam")]),
                       ("Hi, this is Sam.", [(0, "Sam")]), ("It rains. Hi Alex, this is Sam.", [(2, "Sam")]),
                       ("And hi Alex, this is Sam.", [(0, "Sam")]), ("Hi Alex, and this is Sam.", [(0, "Sam")]),
                       ("This is Alex. Hi Alex, this is Sam.", [(0, "Alex"), (3, "Sam")]),
                       ("This is Alex hi Alex this is Sam.", [(0, "Alex"), (3, "Sam")]),
                       ("This is Alex hello Alex my name is Sam.", [(0, "Alex"), (3, "Sam")]),
                       ("This is Alex hi this is Sam.", [(0, "Alex"), (3, "Sam")]),
                       ("This is Alex. Hi there, this is Sam.", [(0, "Alex"), (3, "Sam")]),
                       ("This is Alex, hi there, this is Sam.", [(0, "Alex"), (3, "Sam")]),
                       ("This is Alex hi there this is Sam.", [(0, "Alex"), (3, "Sam")]),
                       ("Hi there, this is Sam.", [(0, "Sam")]), ("Hey everyone, this is Sam.", [(0, "Sam")]),
                       ("Hi all, this is Sam.", [(0, "Sam")]), ("Hey guys, this is Sam.", [(0, "Sam")]),
                       ("Hi both, this is Sam.", [(0, "Sam")]), ("Hi again, this is Sam.", [(0, "Sam")]),
                       ("Hello everybody, my name is Sam.", [(0, "Sam")]),
                       ("Hi Alex and Jo, this is Sam.", [(0, "Sam")]), ("Hi Alex Smith, this is Sam.", [(0, "Sam")]),
                       ("Good morning, this is Sam.", [(0, "Sam")]), ("Good afternoon Alex, this is Sam.", [(0, "Sam")]),
                       ("This is Alex. Good evening everyone, my name is Sam.", [(0, "Alex"), (3, "Sam")]),
                       ("This is Alex good morning this is Sam.", [(0, "Alex"), (3, "Sam")]),
                       ("Hi, I think this is June.", []), ("Hi there, I think this is June.", []), ("Good morning, this is great.", []),
                       ("Hi Alex, this is great.", []), ("Hi " * 40, []), ("Hi there " * 40, []),
                       ("Good morning Alex and Jo, " * 40, [])):
        same([(first, name) for first, _, name, _ in v.introductions([{"text": one} for one in said.split()])], want, said)


def a_name_survives_a_dropped_connection():
    ears = Ears()
    page = Page("survives", ears)
    page.start()
    until(lambda: page.saw("stage", stage="listening"), "it is ready")
    ears.apart = True
    page.speak(ears, (1, "This is Alex."), (2, "This is Sam."))
    until(lambda: ears.again, "both are known")
    ears.conn.shutdown(socket.SHUT_RDWR)
    until(lambda: len(ears.asks) == 2, "it connects again")
    until(lambda: ears.sound > 3200, "sound flows again")
    page.speak(ears, (1, "Here I am again."))
    until(lambda: page.lines_said()[-1] == ("Alex", "Here I am again."), "the voice is known again")
    same([v["name"] for v in page.call_state()["voices"]], ["Alex", "Sam"], "and nobody is added")
    page.stop()


def a_dropped_connection_comes_back():
    ears = Ears()
    page = Page("dropped", ears)
    page.start()
    until(lambda: page.saw("stage", stage="listening"), "it is ready")
    ears.say((0, "This is Sam."))
    until(lambda: page.items("said"), "the first line")
    ears.conn.shutdown(socket.SHUT_RDWR)
    until(lambda: len(ears.asks) == 2, "it connects again")
    until(lambda: page.saw("trouble") and page.saw("trouble")[-1]["trouble"] == "", "and says so")
    until(lambda: ears.sound > 3200, "sound flows again")
    ears.say((0, "Starship, how warm is June?"))
    answers(page, 1)
    same([v["name"] for v in page.saw("voices")[-1]["voices"]], ["Sam", "Voice 2"], "nobody is taken for somebody else")
    ears.say((1, "This is Sam. Here I am."))
    until(lambda: "Here I am." in page.lines_said()[-1][1], "Sam under a new live label")
    same([v["name"] for v in page.call_state()["voices"]], ["Sam", "Voice 2"], "a label that turns out to be Sam is no voice of its own")
    ears.say((0, "Starship, crash now."))
    until(lambda: len(page.lines("claude.start")) == 2, "Claude is started again when it stops")
    until(lambda: "signed out" in str(page.saw("trouble")), "with its own words on the page")
    assert "[Sam] This is Sam." in until(lambda: [a for a in page.lines("claude.asked") if "restarted" in a], "it is told what was said")[0]
    page.stop()


def a_refused_key_ends_it_plainly():
    page = Page("refused", Ears(refuse=401))
    page.start()
    until(lambda: not page.call("GET", "/api/freestyle")[1]["on"], "the microphone is not wanted any more")
    page.talking = False
    until(lambda: os.listdir(page.home + "/data/freestyle") == [], "a conversation with no words leaves nothing")


def a_claude_that_cannot_start_ends_it_plainly():
    ears = Ears()
    page = Page("unstarted", ears, config="enabled = true\nmodel = broken\n")
    page.start()
    until(lambda: page.saw("ended"), "it ends")
    page.talking = False
    assert "signed out" in str(page.saw("trouble")), page.events
    same(len(page.lines("claude.start")), 2, "after one more try")


def only_the_signed_in_page_can_listen_in():
    ears = Ears()
    page = Page("guards", ears)
    same(page.call("GET", "/api/freestyle/events", raw=True, headers={})[0], 403, "the events need the sign-in")
    bare = {"Cookie": page.headers["Cookie"]}
    same(page.call("POST", "/api/freestyle", {"do": "start", "rate": 16000}, raw=True, headers=bare)[0], 403, "a start needs the page's header")
    page.start()
    same(page.act(do="start", rate=16000)[0], 409, "one conversation at a time")
    same(page.call("POST", "/api/freestyle/audio?id=" + page.id, b"\0\0", raw=True, headers=bare)[0], 403, "so does sound")
    same(page.call("POST", "/api/freestyle/audio?id=other", b"\0\0", raw=True)[0], 409, "sound for another conversation is refused")
    page.stop()
    same(page.read("state/web/web.log").count("freestyle/audio"), 2, "only the two refusals are logged, not every part of the sound")


def a_code_update_waits_for_the_conversation():
    code = os.path.join(TMP, "code")
    os.makedirs(code)
    for name in ("fm-web.py", "fm_freestyle.py", "fm_freestyle_page.py", "fm_freestyle_voices.py"):
        shutil.copy(os.path.join(ROOT, "bin", name), code)
    ears = Ears()
    page = Page("update", ears, code=code + "/fm-web.py")
    page.start()
    until(lambda: page.saw("stage", stage="listening"), "it is ready")
    with open(code + "/fm_freestyle.py", "a") as out:
        out.write("\n# a newer version\n")
    time.sleep(1.5)
    assert "restarting" not in open(page.log).read(), "the conversation is not cut off"
    ears.say((0, "Still here."))
    until(lambda: page.items("said"), "it goes on")
    page.stop()
    until(lambda: "changed on disk; restarting" in open(page.log).read(), "then the update is taken")


CASES = [off_until_turned_on_and_plain_about_what_is_missing, a_conversation_from_the_first_word_to_the_delete,
         people_talk_on_before_and_during_an_answer, a_call_heard_before_the_end_is_answered_and_its_work_passed_on,
         a_last_call_that_takes_too_long_is_said_plainly, the_end_waits_for_what_became_of_the_work,
         a_restarted_claude_knows_what_became_of_the_work,
         ending_while_it_gets_ready_keeps_the_summary, talking_on_while_it_gets_ready_ends_in_one_answer,
         a_connection_that_is_back_in_time_leaves_no_message, last_words_that_were_not_heard_are_said_plainly, work_saved_before_the_inbox_hung_counts_as_passed_on,
         work_that_may_or_may_not_have_arrived_is_said_so, a_home_of_many_files_does_not_delay_the_first_answer,
         claude_is_given_only_what_it_may_read, shared_preferences_still_reach_second_mates_meanwhile, an_answer_that_fails_is_said_or_asked_again,
         a_connection_that_goes_silent_is_opened_again_with_its_sound, a_quiet_room_keeps_its_connection,
         one_conversation_ends_while_the_next_begins, two_people_the_live_labels_take_for_one_are_told_apart,
         what_it_needs_is_said_when_two_voices_sound_the_same, words_that_may_be_either_persons_stay_where_they_are,
         an_introduction_may_begin_with_and, one_press_puts_a_line_right,
         an_old_line_put_right_leaves_who_is_talking_now, a_press_that_fails_says_so_for_a_moment, a_second_person_heard_late_is_one_new_voice,
         the_last_words_are_heard_again_after_a_listen_under_way, no_sound_is_held_after_the_end,
         a_new_voice_gets_the_name_just_given_and_no_other, a_voice_is_known_by_its_sample_later_on,
         a_name_survives_a_dropped_connection, a_dropped_connection_comes_back, a_refused_key_ends_it_plainly,
         a_claude_that_cannot_start_ends_it_plainly,
         only_the_signed_in_page_can_listen_in, a_code_update_waits_for_the_conversation]
failed = 0
try:
    # The cases mostly wait, so a few run side by side, each on its own home and port.
    with concurrent.futures.ThreadPoolExecutor(7) as pool:
        for case, run in [(case, pool.submit(case)) for case in CASES]:
            words = case.__name__.replace("_", " ")
            try:
                run.result()
                print("ok - " + words)
            except Exception as exc:
                failed = 1
                print("not ok - %s: %s: %s" % (words, type(exc).__name__, exc))
finally:
    for server in SERVERS:
        server.kill()
sys.stdout.flush()
os._exit(failed)
PY

python3 "$TMP_ROOT/drive.py" "$ROOT" "$TMP_ROOT" || fail "a Freestyle case failed"
