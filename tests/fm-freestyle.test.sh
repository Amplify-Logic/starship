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
# environment; two voices told apart and named; the name heard mid-sentence;
# an answer after a call, after an open question, and the quiet choice; people
# talking on before and during an answer; work handed over and its outcome
# shown; what is kept, deleted and refused; a dropped connection; a refused
# key; Claude stopping; and a code update that waits for the conversation.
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
home = os.path.dirname(os.getcwd())
args = sys.argv[1:]
prompt = open(args[args.index("--system-prompt-file") + 1]).read()
with open(os.path.join(home, "claude.start"), "a") as out:
    out.write(json.dumps({"args": args, "cwd": os.getcwd(), "env": dict(os.environ), "prompt": prompt}) + "\n")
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
    slow = 0
    if "Write only: ready" in asked:
        say = "ready"
    elif "Write its summary" in asked:
        say = "A lake trip\n\nTwo people planned a trip."
    elif "build" in asked:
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

cat > "$TMP_ROOT/drive.py" <<'PY'
import base64, concurrent.futures, glob, hashlib, http.client, json, os, re, shutil, socket, stat, struct, subprocess, sys, threading, time
from urllib.parse import parse_qs, urlparse

ROOT, TMP = sys.argv[1], sys.argv[2]
KEY = "test-deepgram-key-123"


class Ears:
    """Deepgram's live endpoint: accepts the sound and says what it is told to."""

    def __init__(self, refuse=0):
        self.refuse, self.asks, self.sound, self.conn = refuse, [], 0, None
        self.server = socket.create_server(("127.0.0.1", 0))
        self.url = "ws://127.0.0.1:%d/v1/listen" % self.server.getsockname()[1]
        threading.Thread(target=self.serve, daemon=True).start()

    def serve(self):
        while True:
            conn, _ = self.server.accept()
            head = b""
            while b"\r\n\r\n" not in head:
                head += conn.recv(4096)
            lines = head.decode().split("\r\n")
            headers = dict(line.split(": ", 1) for line in lines[1:] if ": " in line)
            self.asks.append((lines[0].split(" ")[1], headers))
            if self.refuse:
                conn.sendall(b"HTTP/1.1 %d No\r\nContent-Length: 0\r\n\r\n" % self.refuse)
                conn.close()
                continue
            accept = base64.b64encode(hashlib.sha1((headers["Sec-WebSocket-Key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest())
            conn.sendall(b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: " + accept + b"\r\n\r\n")
            self.sound, self.conn = 0, conn
            self.hear(conn)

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
            elif b"CloseStream" in data:
                conn.sendall(b"\x88\x00")
                conn.close()
                return

    def send(self, message):
        data = json.dumps(message).encode()
        self.conn.sendall(b"\x81" + (bytes([len(data)]) if len(data) < 126 else b"\x7e" + struct.pack(">H", len(data))) + data)

    def say(self, *parts, final=True, done=True):
        """Each part is (speaker, words); the last word ends now."""
        words = [(who, word) for who, said in parts for word in said.split()]
        end = self.sound / 32000
        timed = [{"word": w.lower(), "punctuated_word": w, "speaker": who, "start": max(0, end - 0.1 * (len(words) - i)),
                  "end": max(0, end - 0.1 * (len(words) - i - 1))} for i, (who, w) in enumerate(words)]
        self.send({"type": "Results", "is_final": final, "speech_final": final and done,
                   "channel": {"alternatives": [{"transcript": " ".join(w for _, w in words), "words": timed}]}})


class Page:
    """The page's part: signs in, follows the events and sends silence as sound."""

    def __init__(self, name, ears=None, config="enabled = true\n", key=KEY, code=None):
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
        self.server = subprocess.Popen([sys.executable, code or os.path.join(ROOT, "bin/fm-web.py"), "serve", "--home", self.home, "--root", ROOT,
                                        "--port", "0"], env=env, stdout=open(self.log, "w"), stderr=subprocess.STDOUT)
        SERVERS.append(self.server)
        self.port = int(until(lambda: re.search(r"listening on 127\.0\.0\.1:(\d+)", open(self.log).read()), "the server starts").group(1))
        self.headers = {}
        answer = self.call("GET", "/?token=" + self.read("state/web/token").strip(), raw=True)
        self.headers["Cookie"] = answer[1].getheader("Set-Cookie").split(";")[0]
        self.html = self.call("GET", "/", raw=True)[2].decode()
        self.headers["X-FM-CSRF"] = re.search(r'data-csrf="([^"]+)"', self.html).group(1)
        self.events, self.talking = [], False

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
            self.call("POST", "/api/freestyle/audio?id=" + self.id, b"\0\0" * 1600, raw=True)
            time.sleep(0.1)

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
        return until(lambda: self.saw("ended"), "the conversation is saved")[0]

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
    assert "Read(./accounts/**)" in args[args.index("--disallowedTools") + 1], args
    same(os.path.realpath(started["cwd"]), os.path.realpath(page.home + "/data"), "it sits in the notes")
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
    page.start(sound=True)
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
    import wave
    with wave.open(page.home + "/data/freestyle/%s/sound.wav" % page.id) as sound:
        same((sound.getframerate(), sound.getnchannels()), (16000, 1), "the sound, asked for, is kept")
        assert sound.getnframes() > 16000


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
    for name in ("fm-web.py", "fm_freestyle.py", "fm_freestyle_page.py"):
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
         people_talk_on_before_and_during_an_answer, a_dropped_connection_comes_back, a_refused_key_ends_it_plainly,
         a_claude_that_cannot_start_ends_it_plainly,
         only_the_signed_in_page_can_listen_in, a_code_update_waits_for_the_conversation]
failed = 0
try:
    # The cases mostly wait, so a few run side by side, each on its own home and port.
    with concurrent.futures.ThreadPoolExecutor(3) as pool:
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
