#!/usr/bin/env python3
"""fm-starview-bridge.py - the core of the Starship to Starview bridge.

bin/fm-starview-bridge.sh owns the contract (its header) and is the entry
point; docs/starview-bridge.md is the operator guide. This file reads what
waits on the captain in this Starship home, words one note per new item, and
drops each note into the running Starview through Starview's own command,
`infinitary-axi note`, pointed at Starview's data folder so it can never reach
an installed Infinitary. With `answers = yes` it also reads back the choice
the captain made on a decision's Starview card and hands it to Starship's
guarded answer intake.

Subcommands: poll [--verbose] [--budget <seconds>], sample, status.
"""

import argparse
import fcntl
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import time

CONFIG_KEYS = ("enabled", "app", "launcher", "answers")
APP_FOLDERS = {"dev": "starview-dev", "release": "starview"}
APP_BUNDLES = {"dev": "Starview Dev.app", "release": "Starview.app"}
LEDGER_SCHEMA = "fm-starview-bridge.v1"
SOURCE = "starship"
MAX_SENDS = 5
# Reading answers back: at most this many closed cards are read per poll, and
# a card still unanswered this long after its note is no longer looked for.
MAX_READS = 8
ANSWER_WINDOW = 30 * 24 * 3600
# Recording one answer in Starship takes about two to five seconds. Answers
# are read only until SEND_RESERVE seconds of the poll are left for new notes,
# and a card is read only while READ_ALLOWANCE seconds for its read and
# ANSWER_NEEDS for its answer remain before that. Every read and step while
# reading answers is bounded by that same deadline.
ANSWER_STEPS = {"open": 8, "answer": 20, "settle": 10}
ANSWER_NEEDS = 8
SETTLE_NEEDS = 2
READ_ALLOWANCE = 3
# Answer reads that run out of time are reported on the third since a card's
# record was last read.
SLOW_READS_REPORTED = 3
SEND_RESERVE = 6
# The least budget that both lists the cards and fits one answer.
ANSWERS_MIN_BUDGET = SEND_RESERVE + ANSWER_NEEDS + READ_ALLOWANCE + 2
OPTION_MAX = 160
NOTE_MAX = 500
FALLBACK_OPTION = "Accept"
KEEP_OPEN = "Keep open"
ANSWER_LINE = "starview-bridge: answers from Starview: "
CHOOSERS = {"host": "Starview", "firstmate": "Starview's first mate", "crewmate": "a crewmate",
            "frame": "the card's own script"}
TITLE_MAX = 200
SLUG = re.compile(r"^[a-z0-9][a-z0-9._-]*$")
PR_URL = re.compile(r"^https://[^/\s]+/[^/\s]+/[^/\s]+/pull/\d+$")
# The variables Starview's launcher reads besides INFINITARY_DATA: a task's
# key makes it refuse at once, and the old inbox folder or another data
# folder would send the note somewhere else.
CLEARED_ENV = (
    "INFINITARY_AXI_KEY", "FM3000_AXI_KEY", "INFINITARY_AXI_ADDRESS",
    "FM3000_AXI_ADDRESS", "INFINITARY_INBOX", "INFINITARY_DATA",
)


class Problem(Exception):
    """A problem worth the captain's eye; the check reports it once."""


class TimedOut(Problem):
    """A Starship step that did not finish within its limit."""


class Slow(Problem):
    """A Starview read that did not finish within its limit."""


class Closed(Exception):
    """Starview is not open: nothing is sent and nothing is reported."""


def env_path(name, default):
    return os.environ.get(name) or default


HOME = os.environ.get("FM_HOME", "")
STATE = env_path("FM_STATE_OVERRIDE", os.path.join(HOME, "state"))
CONFIG_DIR = env_path("FM_CONFIG_OVERRIDE", os.path.join(HOME, "config"))
CONFIG_FILE = os.path.join(CONFIG_DIR, "starview-bridge")
ROOT = os.environ.get("FM_STARVIEW_BRIDGE_ROOT") or os.environ.get("FM_ROOT", "")
LEDGER_DIR = os.path.join(STATE, "starview-bridge")
LEDGER = os.path.join(LEDGER_DIR, "sent.json")
APP_SUPPORT = env_path(
    "FM_STARVIEW_BRIDGE_APP_SUPPORT",
    os.path.join(os.path.expanduser("~"), "Library", "Application Support"),
)


# ---------------------------------------------------------------- config

def read_config():
    """The switch file, config/starview-bridge. No file means off."""
    conf = {"enabled": "no", "app": "dev", "launcher": "", "answers": "no"}
    try:
        with open(CONFIG_FILE, encoding="utf-8") as handle:
            lines = handle.read().splitlines()
    except FileNotFoundError:
        return conf
    except OSError as err:
        raise Problem(f"config/starview-bridge cannot be read ({err.strerror})")
    for number, raw in enumerate(lines, 1):
        line = raw.split("#", 1)[0].strip()
        if not line:
            continue
        key, sep, value = line.partition("=")
        key, value = key.strip(), value.strip()
        if not sep:
            raise Problem(f"config/starview-bridge line {number}: expected key = value")
        if key not in CONFIG_KEYS:
            raise Problem(f"config/starview-bridge line {number}: unknown key {key}")
        conf[key] = value
    if conf["enabled"] not in ("yes", "no"):
        raise Problem(f"config/starview-bridge: enabled must be yes or no, not {conf['enabled']}")
    if conf["answers"] not in ("yes", "no"):
        raise Problem(f"config/starview-bridge: answers must be yes or no, not {conf['answers']}")
    if conf["app"] not in APP_FOLDERS:
        raise Problem(f"config/starview-bridge: app must be dev or release, not {conf['app']}")
    if conf["launcher"]:
        conf["launcher"] = os.path.expanduser(conf["launcher"])
    return conf


# ---------------------------------------------------------------- Starview's door

def data_folder(conf):
    return os.path.join(APP_SUPPORT, APP_FOLDERS[conf["app"]])


def find_launcher(conf):
    """Starview's own copy of its command, never one inside Infinitary.app."""
    if conf["launcher"]:
        candidates = [conf["launcher"]]
    else:
        bundle = APP_BUNDLES[conf["app"]]
        candidates = [
            os.path.join(root, bundle, "Contents", "Resources", "axi-bin", "infinitary-axi")
            for root in ("/Applications", os.path.join(os.path.expanduser("~"), "Applications"))
        ]
        if HOME:
            candidates.append(os.path.join(HOME, "projects", "starview", "resources", "axi-bin", "infinitary-axi"))
    for path in candidates:
        if "infinitary.app" in path.lower():
            raise Problem(f"the launcher {path} is Infinitary's own, so nothing was sent")
        if os.path.basename(path) != "infinitary-axi":
            raise Problem(f"the launcher {path} must be Starview's infinitary-axi")
        if os.path.isfile(path) and os.access(path, os.X_OK):
            return path
    raise Problem("Starview's command (infinitary-axi) was not found; set launcher in config/starview-bridge")


def door_port(folder):
    """The port the running Starview wrote into its data folder, or Closed."""
    door = os.path.join(folder, "local-door")
    try:
        with open(os.path.join(door, "address"), encoding="utf-8") as handle:
            address = handle.readline().strip()
    except OSError:
        raise Closed()
    match = re.fullmatch(r"127\.0\.0\.1:(\d{1,5})", address)
    if not match or not os.access(os.path.join(door, "key"), os.R_OK):
        raise Closed()
    return match.group(1)


def door_owner(port):
    """The program listening on the door's port, as the system names it."""
    fixed = os.environ.get("FM_STARVIEW_BRIDGE_DOOR_OWNER")
    if fixed is not None:
        return fixed
    try:
        pids = subprocess.run(
            ["lsof", "-nP", "-a", f"-iTCP@127.0.0.1:{port}", "-sTCP:LISTEN", "-t"],
            capture_output=True, text=True, timeout=10, check=False,
        ).stdout.split()
    except (OSError, subprocess.TimeoutExpired):
        pids = []
    if not pids:
        return ""
    try:
        return subprocess.run(
            ["ps", "-o", "comm=", "-p", pids[0]],
            capture_output=True, text=True, timeout=10, check=False,
        ).stdout.strip()
    except (OSError, subprocess.TimeoutExpired):
        return ""


def check_door(conf):
    """The launcher, the data folder, and proof the door is Starview's."""
    launcher = find_launcher(conf)
    folder = data_folder(conf)
    port = door_port(folder)
    owner = door_owner(port)
    if not owner:
        # A door file with nothing listening is a Starview that quit uncleanly.
        raise Closed()
    lowered = owner.lower()
    if "infinitary.app" in lowered or "starview" not in lowered:
        raise Problem(
            f"the program at Starview's door is not Starview ({os.path.basename(owner)}), so nothing was sent"
        )
    return launcher, folder


def starview(conf, args, what, timeout=20):
    """Run Starview's command through its own door; answers its JSON or raises."""
    launcher, folder = check_door(conf)
    env = {key: value for key, value in os.environ.items() if key not in CLEARED_ENV}
    env["INFINITARY_DATA"] = folder
    try:
        done = subprocess.run(
            [launcher, *args],
            capture_output=True, text=True, timeout=timeout, env=env, cwd=folder, check=False,
        )
    except subprocess.TimeoutExpired:
        raise Slow(f"Starview did not answer {what} within {timeout}s")
    except OSError as err:
        raise Problem(f"Starview's command could not run ({err.strerror})")
    out = (done.stdout or "") + (done.stderr or "")
    if done.returncode == 0:
        try:
            return json.loads(done.stdout)
        except ValueError:
            raise Problem(f"Starview answered {what} with something that is not JSON")
    if "NO_CHANNEL" in out:
        raise Closed()
    raise Problem(f"Starview refused {what}: {last_words(out)}")


def send_note(conf, words, request_id):
    """Drop one note into Starview; answers its receipt or raises."""
    receipt = starview(conf, ["note", "--json", "--request-id", request_id, "--source", SOURCE, words], "the note")
    if isinstance(receipt, dict) and isinstance(receipt.get("event"), str):
        return receipt
    raise Problem("Starview answered a note without an event id")


def last_words(text):
    for line in reversed(text.strip().splitlines()):
        line = line.strip()
        if line.startswith("error:"):
            return line[len("error:"):].strip()
    lines = [line for line in text.strip().splitlines() if line.strip()]
    return lines[-1].strip() if lines else "no answer"


# ---------------------------------------------------------------- what waits on the captain

def run_starship(args, timeout, what):
    try:
        done = subprocess.run(
            args, capture_output=True, text=True, timeout=timeout,
            stdin=subprocess.DEVNULL, check=False,
        )
    except subprocess.TimeoutExpired:
        # No seconds figure: the time left differs on every check, and the check
        # reports a problem only when its words change, so one slow episode
        # must read the same each time.
        raise TimedOut(f"{what} ran past the check's time budget; it carries on at the next check")
    except OSError as err:
        raise Problem(f"{what} failed ({err.strerror})")
    return done


def owner_calls(timeout):
    """fm_owner_calls, the one list of what waits on the captain."""
    lib = os.path.join(ROOT, "bin", "fm-fleet-status-lib.sh")
    script = '. "$1" || exit 1; fm_owner_calls "$2"'
    done = run_starship(["bash", "-c", script, "fm-starview-bridge", lib, STATE], timeout, "reading Starship's calls")
    if done.returncode != 0:
        raise Problem("Starship's list of what waits on you could not be read")
    calls = []
    for line in done.stdout.splitlines():
        fields = line.split("\t")
        if fields[0] in ("decision", "merge") and len(fields) >= 2 and SLUG.match(fields[1]):
            calls.append({"kind": fields[0], "id": fields[1]})
        elif fields[0] == "mate-merge" and len(fields) >= 4 and PR_URL.match(fields[3]):
            calls.append({"kind": "mate-merge", "mate": fields[1], "child": fields[2], "url": fields[3]})
    return calls


def decision_shapes(ids, timeout):
    """Each held decision's lifecycle identity and title, as the tap page reads them."""
    if not ids:
        return {}
    done = run_starship([os.path.join(ROOT, "bin", "fm-tap-desk.sh"), "shapes", *ids], timeout, "reading the held decisions")
    try:
        shapes = json.loads(done.stdout)
    except ValueError:
        raise Problem("the held decisions could not be read")
    out = {}
    for row in shapes.get("decisions", []):
        if isinstance(row, dict) and isinstance(row.get("id"), str):
            options = row.get("options") if isinstance(row.get("options"), list) else []
            out[row["id"]] = {
                "identity": str(row.get("identity") or ""),
                "title": str(row.get("title") or ""),
                "options": [one_line(o, OPTION_MAX) for o in options if isinstance(o, str) and o.strip()],
                "recommended": one_line(row.get("recommended_option") or "", OPTION_MAX),
            }
    return out


NO_FIELDS = {"title": "", "repo": "", "kind": ""}


def task_fields(task_id, timeout=15):
    """The task's title, repo and kind from the backlog, or None when it cannot be read."""
    done = run_starship([os.path.join(ROOT, "bin", "fm-tasks-axi.sh"), "show", task_id, "--full"], timeout,
                    "reading the backlog")
    if done.returncode != 0:
        return None
    fields = dict(NO_FIELDS)
    for line in done.stdout.splitlines():
        match = re.match(r"^\s+(title|repo|kind): (.*)$", line)
        if not match or fields[match.group(1)]:
            continue
        value = match.group(2).strip()
        if value.startswith('"'):
            try:
                value = json.loads(value)
            except ValueError:
                value = value.strip('"')
        fields[match.group(1)] = "" if value == "-" else str(value)
    return fields


def task_meta(task_id):
    meta = {}
    try:
        with open(os.path.join(STATE, f"{task_id}.meta"), encoding="utf-8") as handle:
            for line in handle:
                key, sep, value = line.rstrip("\n").partition("=")
                if sep:
                    meta[key] = value
    except OSError:
        pass
    return meta


def project_name(value):
    return value.rstrip("/").split("/")[-1] if value else ""


def item_key(call, shape):
    if call["kind"] == "decision":
        return f"d:{call['id']}:{shape.get('identity', '')}"
    if call["kind"] == "merge":
        return f"m:{call['id']}:{call['url']}"
    return f"mm:{call['mate']}:{call['child']}:{call['url']}"


def one_line(text, limit=TITLE_MAX):
    text = " ".join(str(text).split())
    return text if len(text) <= limit else text[: limit - 1] + "…"


def card_id(key):
    """The stable id a decision's choice card is asked to carry."""
    return "starship-" + hashlib.sha256(key.encode("utf-8")).hexdigest()[:12]


def choices_for(shape):
    """The answers a decision's card offers: its recorded options, else Accept."""
    return list(shape.get("options") or []) or [FALLBACK_OPTION]


def words_for(call, shape, fields, card=""):
    """The note's plain words: what waits, the project, the item, where to answer."""
    lead = "From Starship, for your information only."
    tail = ("Starview only shows it: please put it on one card for me and start no work on it. "
            "Starship stays the place to answer.")
    if call["kind"] == "decision":
        title = one_line(shape.get("title") or fields["title"] or call["id"])
        project = fields["repo"] or "no project"
        if card:
            choices = choices_for(shape)
            listed = "; ".join(f"{n}. {c}" for n, c in enumerate(choices, 1))
            pick = shape.get("recommended") if shape.get("recommended") in choices else ""
            return (f"From Starship: a decision is waiting for you, to answer on a card. Project: {project}. "
                    f"Decision: {title}. Card id: {card}. Choices: {listed}; or {KEEP_OPEN}. "
                    f"Recommended: {pick or KEEP_OPEN}. Something else: your own words. "
                    "Starship records your choice and acts on it; start no work on it here.")
        return (f"{lead} A decision is waiting for you. Project: {project}. Decision: {title}. "
                f"Answer it in Starship: in the chat, on the Factory pane or on the tap page. {tail}")
    if call["kind"] == "merge":
        meta = task_meta(call["id"])
        title = one_line(fields["title"] or call["id"])
        project = project_name(meta.get("project", "")) or fields["repo"] or "no project"
        return (f"{lead} A pull request is ready for your merge word. Project: {project}. "
                f"Pull request: {title}, {call['url']}. Give the merge word in Starship: in the chat or on the Factory pane. {tail}")
    return (f"{lead} A pull request from second mate {call['mate']} is ready for your merge word. "
            f"Task: {call['child']}. Pull request: {call['url']}. "
            f"Give the merge word in Starship: in the chat or on the Factory pane. {tail}")


def request_id(key):
    return "starship-" + hashlib.sha256(key.encode("utf-8")).hexdigest()[:32]


# ---------------------------------------------------------------- the sent-ledger

def read_ledger():
    try:
        with open(LEDGER, encoding="utf-8") as handle:
            data = json.load(handle)
    except FileNotFoundError:
        return None
    except (OSError, ValueError):
        raise Problem("state/starview-bridge/sent.json cannot be read")
    if not isinstance(data, dict) or not isinstance(data.get("items"), dict):
        raise Problem("state/starview-bridge/sent.json is not a sent-ledger")
    return data


def write_private(path, text):
    os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix=".tmp.", dir=os.path.dirname(path))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(text)
        os.chmod(tmp, 0o600)
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def lock():
    """One poll at a time, so the check and a poll by hand never race an answer."""
    os.makedirs(LEDGER_DIR, mode=0o700, exist_ok=True)
    handle = open(os.path.join(LEDGER_DIR, ".lock"), "a", encoding="utf-8")
    fcntl.flock(handle, fcntl.LOCK_EX)
    return handle


def write_ledger(data):
    os.makedirs(LEDGER_DIR, mode=0o700, exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix=".sent.", dir=LEDGER_DIR)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            json.dump(data, handle, indent=2, sort_keys=True)
            handle.write("\n")
        os.chmod(tmp, 0o600)
        os.replace(tmp, LEDGER)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def now():
    raw = os.environ.get("FM_STARVIEW_BRIDGE_NOW")
    return int(raw) if raw and raw.isdigit() else int(time.time())


# ---------------------------------------------------------------- answers from Starview

def norm(text):
    return " ".join(re.sub(r"[^a-z0-9]+", " ", str(text).lower()).split())


def read_choice(past, item):
    """What the captain chose on a closed card, as Starship's words.

    Answers (kind, option, note, why): kind is option, other, keep, or
    nothing (closed without an answer this bridge can record).
    """
    ending = past.get("ending") if isinstance(past.get("ending"), dict) else {}
    how = str(ending.get("how") or "")
    if how != "chose":
        return "nothing", "", "", f"the card was closed without a choice ({how or 'unknown'})"
    action, label = str(ending.get("actionId") or ""), str(ending.get("label") or "")
    if action == "settled-by-reply":
        # Its author marked the captain's reply as settling it: the captain's
        # last line in the card's thread is the answer, as Starview reads it.
        messages = past.get("messages") if isinstance(past.get("messages"), list) else []
        said = [line["text"] for line in messages
                if isinstance(line, dict) and line.get("who") == "captain" and isinstance(line.get("text"), str)]
        words = one_line(said[-1], NOTE_MAX) if said else ""
        return ("other", "", words, "") if words else ("nothing", "", "", "settled by a reply with no words")
    by = str(ending.get("by") or "")
    if by != "captain":
        return "nothing", "", "", f"{CHOOSERS.get(by, 'someone other than you')} chose on the card, not you"
    choices = item.get("choices") or [FALLBACK_OPTION]
    by_name = {norm(c): c for c in choices}

    def match(text):
        n = norm(text)
        if n in by_name:
            return by_name[n]
        found = re.fullmatch(r"(?:option|choice) (\d+)", n)
        if found and 1 <= int(found.group(1)) <= len(choices):
            return choices[int(found.group(1)) - 1]
        return ""

    answers = past.get("answers") if isinstance(past.get("answers"), list) else []
    written, picked = [], []
    for answer in answers:
        if not isinstance(answer, dict):
            continue
        if isinstance(answer.get("written"), str) and answer["written"].strip():
            written.append(answer["written"].strip())
        if answer.get("skipped") or answer.get("name") == "anything_else":
            continue
        for value in (answer.get("labels") or []) + (answer.get("values") or []):
            if isinstance(value, str):
                picked.append(value)
    note = one_line(" / ".join(written), NOTE_MAX)
    if action == "app-decline":
        return "nothing", "", "", "you declined the card in Starview"
    if norm(KEEP_OPEN) in (norm(action), norm(label)):
        return "keep", "", note, ""
    option = match(action) or match(label)
    if not option:
        for value in picked:
            if norm(value) == norm(KEEP_OPEN):
                return "keep", "", note, ""
            option = match(value)
            if option:
                break
    if option:
        return "option", option, note, ""
    if note:
        return "other", "", note, ""
    return "nothing", "", "", f"the choice {label or action or '(none)'} is not one of the decision's answers"


def run_hold(args, timeout, what):
    return run_starship([os.path.join(ROOT, "bin", "fm-captain-hold.sh"), *args], timeout, what)


def still_open(task_id, timeout):
    """The call's lifecycle identity while it waits on the captain, else ''."""
    done = run_hold(["open", task_id, "--identity"], timeout, f"reading whether {task_id} still waits on you")
    if done.returncode == 0:
        return done.stdout.strip()
    if done.returncode in (1, 3):
        return ""
    raise Problem(f"whether {task_id} still waits on you could not be read")


def decision_words(kind, option, note, cid, at):
    lines = []
    if kind == "option":
        lines.append(f"Chosen option: {option}")
        if note:
            lines.append(f"Note: {note}")
    else:
        lines.append(f"The owner's own answer: {note}")
    stamp = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(at))
    lines.append(f"Answered by the owner on a Starview card ({cid}) at {stamp}, through the Starship bridge.")
    return "\n".join(lines) + "\n"


def left(deadline, limit):
    """Seconds a step may take: its own limit, cut to what is left before deadline."""
    return max(1, min(limit, int(deadline - time.monotonic())))


def apply_choice(item, cid, kind, option, note, at, deadline):
    """Record one choice through Starship's guarded answer; answers (outcome, detail, final)."""
    task_id, identity = item["id"], item["identity"]
    if kind == "nothing":
        return "ignored", note, True
    if kind == "keep":
        current = still_open(task_id, left(deadline, ANSWER_STEPS["open"]))
        if not current:
            return "ignored", "it no longer waits on you in Starship: answered there, or closed", True
        if current != identity:
            return "ignored", "the question changed in Starship since the card was made", True
        return "kept", "it stays held in Starship", True
    release = item["release"]
    text = decision_words(kind, option, note, cid, at)
    digest = hashlib.sha256(text.encode("utf-8")).hexdigest()[:12]
    path = os.path.join(LEDGER_DIR, "answers", f"{task_id}.{digest}.txt")
    write_private(path, text)
    summary = (f"Chose {option} on a Starview card" if kind == "option" else "Answered in their own words on a Starview card")
    args = ["answer", task_id, "--decision-file", path, "--expect-identity", identity, "--summary", one_line(summary, 280)]
    if release:
        args.append("--release")
    limit = left(deadline, ANSWER_STEPS["answer"])
    try:
        done = run_hold(args, limit, f"answering {task_id}")
    except TimedOut:
        return ("unconfirmed", f"Starship did not confirm the answer within {limit}s; "
                f"check whether {task_id} was answered", True)
    if done.returncode == 3:
        return ("ignored", "it no longer waits on you in Starship with the question the card showed: "
                "answered there, closed, or asked again", True)
    if done.returncode != 0:
        return "refused", last_words((done.stderr or "") + (done.stdout or "")), False
    outcome = "answered, work resumes" if release else "answered"
    settled = False
    if deadline - time.monotonic() >= SETTLE_NEEDS:
        try:
            settled = run_starship([os.path.join(ROOT, "bin", "fm-procevent-mothership.sh"), "settle", task_id],
                               left(deadline, ANSWER_STEPS["settle"]),
                               "the Mothership room step").returncode == 0
        except Problem:
            settled = False
    if not settled:
        return outcome, "its Mothership room step did not finish; bin/fm-procevent-mothership.sh settle tries again", True
    return outcome, "", True


def open_card_ids(conf, deadline):
    listed = starview(conf, ["card", "list", "--json", "--limit", "200"], "the card list", left(deadline, 20))
    cards = listed.get("cards") if isinstance(listed, dict) else None
    return {card["id"] for card in (cards if isinstance(cards, list) else [])
            if isinstance(card, dict) and isinstance(card.get("id"), str)}


def past_card(conf, cid, deadline):
    """A closed card's record, read so that ANSWER_NEEDS seconds are still left after it."""
    answered = starview(conf, ["api", "inf:cards:past", cid, "--json"], "a closed card",
                        left(deadline - ANSWER_NEEDS, 20))
    value = answered.get("value") if isinstance(answered, dict) else None
    return value if isinstance(value, dict) else None


def describe(item):
    answer = item["answer"]
    words = {"answered": "answered", "answered, work resumes": "answered, its work resumes",
             "kept": "kept open", "ignored": "ignored", "unconfirmed": "sent"}.get(answer["outcome"], answer["outcome"])
    what = f"{item['id']} {words}"
    if answer.get("option"):
        what += f' "{answer["option"]}"'
    elif answer.get("kind") == "other":
        what += " in your own words"
    if answer.get("detail") and answer["outcome"] in ("ignored", "unconfirmed"):
        what += f" ({answer['detail']})"
    elif answer.get("note"):
        what += " (with a note)"
    return what


def ran_out(ledger, refusals):
    """Count an answer read that ran out of time; the third since a card record was read is a problem."""
    ledger["slow_reads"] = ledger.get("slow_reads", 0) + 1
    write_ledger(ledger)
    if ledger["slow_reads"] >= SLOW_READS_REPORTED:
        refusals.append(f"Starview ran out of time reading its cards {SLOW_READS_REPORTED} times since a card's record "
                        "was last read; "
                        "the answers on its cards wait")


def read_answers(conf, ledger, deadline, verbose, refusals):
    """Read each closed choice card once and hand its answer to Starship.

    The card looked at least recently first, at most MAX_READS a poll, so
    every pending card is reached within a few polls. Each recorded outcome
    prints its wake line at once; an answer Starship refused for now (the
    away record) goes to refusals and is read again next poll.
    """
    pending = [
        (key, item) for key, item in ledger["items"].items()
        if item.get("card") and isinstance(item.get("release"), bool) and "answer" not in item and now() - int(item.get("at", 0)) <= ANSWER_WINDOW
    ]
    if not pending:
        return
    try:
        open_cards = open_card_ids(conf, deadline)
    except Closed:
        return
    except Slow:
        ran_out(ledger, refusals)
        return
    reads = 0
    for key, item in sorted(pending, key=lambda pair: pair[1].get("looked_at", 0)):
        if reads >= MAX_READS or deadline - time.monotonic() < ANSWER_NEEDS + READ_ALLOWANCE:
            break
        cid = "card-fm-" + item["card"]
        if cid in open_cards:
            continue
        reads += 1
        try:
            past = past_card(conf, cid, deadline)
        except Closed:
            break
        except Slow:
            item["looked_at"] = time.time()
            ran_out(ledger, refusals)
            break
        if ledger.pop("slow_reads", None) is not None:
            write_ledger(ledger)
        if deadline - time.monotonic() < ANSWER_NEEDS:
            break
        item["looked_at"] = time.time()
        write_ledger(ledger)
        if past is None:
            continue
        kind, option, note, why = read_choice(past, item)
        ending = past.get("ending") if isinstance(past.get("ending"), dict) else {}
        at = int(ending.get("at", 0)) // 1000 if str(ending.get("at", "")).isdigit() else now()
        outcome, detail, final = apply_choice(item, cid, kind, option, note if kind != "nothing" else why, at, deadline)
        if verbose:
            print(f"starview-bridge: {item['id']}: {outcome}{': ' + detail if detail else ''}")
        if not final:
            refusals.append(f"Starship refused the Starview answer to {item['id']}: {detail}")
            continue
        item["answer"] = {"at": now(), "card_id": cid, "kind": kind, "option": option,
                          "note": note, "outcome": outcome, "detail": detail or (why if kind == "nothing" else "")}
        write_ledger(ledger)
        if not verbose:
            print(ANSWER_LINE + describe(item)
                  + ". Act on it as on a tap-page answer", flush=True)


# ---------------------------------------------------------------- commands

def current_items(deadline):
    """Every call waiting now that a note can be written for, keyed."""
    calls = owner_calls(max(5, int(deadline - time.monotonic())))
    decision_ids = [c["id"] for c in calls if c["kind"] == "decision"]
    remaining = max(5, int(deadline - time.monotonic()))
    shapes = decision_shapes(decision_ids, remaining)
    items = []
    for call in calls:
        shape = shapes.get(call.get("id", ""), {})
        if call["kind"] == "decision" and not shape:
            continue  # no longer an open captain call by the time it was read
        if call["kind"] == "merge":
            url = task_meta(call["id"]).get("pr", "")
            if not PR_URL.match(url):
                continue  # its pull request URL is not recorded yet; a later poll sends it
            call["url"] = url
        items.append((item_key(call, shape), call, shape))
    return items


def poll(args):
    conf = read_config()
    if conf["enabled"] != "yes":
        if args.verbose:
            print("starview-bridge: off (config/starview-bridge enabled = yes turns it on)")
        return 0
    with lock():
        return locked_poll(args, conf)


def locked_poll(args, conf):
    deadline = time.monotonic() + args.budget
    ledger = read_ledger()
    refusals = []
    if ledger is not None and conf["answers"] == "yes":
        if args.budget < ANSWERS_MIN_BUDGET:
            refusals.append(f"a budget of {args.budget}s is too short to read answers from Starview "
                            f"(it needs at least {ANSWERS_MIN_BUDGET}s); the cards wait")
        else:
            try:
                read_answers(conf, ledger, deadline - SEND_RESERVE, args.verbose, refusals)
            except Problem as err:
                refusals.append(str(err))
    send_new(args, conf, ledger, deadline)
    if refusals:
        raise Problem(refusals[0])
    return 0


def send_new(args, conf, ledger, deadline):
    items = current_items(deadline)
    if ledger is None:
        # Turning the bridge on shows what is new from then on, not every
        # call already waiting.
        ledger = {"schema": LEDGER_SCHEMA, "items": {}, "baseline_at": now()}
        for key, call, _shape in items:
            ledger["items"][key] = {"at": now(), "baseline": True, "kind": call["kind"]}
        write_ledger(ledger)
        if args.verbose:
            print(f"starview-bridge: turned on; {len(items)} call(s) already waiting were noted, not sent")
        return 0
    new = [(key, call, shape) for key, call, shape in items if key not in ledger["items"]]
    sent = []
    closed = False
    for key, call, shape in new[:MAX_SENDS]:
        if time.monotonic() > deadline:
            break
        fields = task_fields(call["id"]) if "id" in call else NO_FIELDS
        card = card_id(key) if call["kind"] == "decision" and conf["answers"] == "yes" else ""
        if fields is None and card:
            continue  # whether answering resumes its work is not known yet; a later poll sends it
        fields = fields or NO_FIELDS
        words = words_for(call, shape, fields, card)
        try:
            receipt = send_note(conf, words, request_id(key))
        except Closed:
            closed = True
            break
        entry = {"at": now(), "event": receipt["event"], "kind": call["kind"]}
        if card:
            # The card this note asks for, and what Starship will accept from it.
            entry.update({"card": card, "id": call["id"], "identity": shape.get("identity", ""),
                          "choices": choices_for(shape), "release": fields["kind"] not in ("", "captain")})
        ledger["items"][key] = entry
        write_ledger(ledger)
        sent.append(key)
    if args.verbose:
        if sent:
            print(f"starview-bridge: sent {len(sent)} note(s) to Starview")
        waiting = len(new) - len(sent)
        if closed:
            print(f"starview-bridge: Starview is not open; {waiting} note(s) wait for it")
        elif waiting:
            print(f"starview-bridge: {waiting} note(s) carry over to the next check")
        if not new:
            print("starview-bridge: nothing new")
    return 0


def sample(_args):
    conf = read_config()
    words = ("From Starship, for your information only. This is a sample note from the Starship bridge, "
             "sent by fm-starview-bridge.sh test. Please put it on one card for me and start no work on it. "
             "Nothing is waiting.")
    try:
        receipt = send_note(conf, words, f"starship-sample-{now()}")
    except Closed:
        print(f"starview-bridge: Starview is not open (no door in {data_folder(conf)}), so no sample was sent")
        return 1
    print(f"starview-bridge: sample note sent to Starview as {receipt['event']} "
          f"(rules listening: {receipt.get('listening', '?')})")
    if conf["enabled"] != "yes":
        print("starview-bridge: the bridge itself is off; config/starview-bridge enabled = yes turns it on")
    return 0


def status(_args):
    conf = read_config()
    print(f"enabled: {conf['enabled']}")
    print(f"answers: {conf['answers']} (choices made on Starview cards {'are' if conf['answers'] == 'yes' else 'are not'} read back)")
    print(f"app: {conf['app']} (data folder {data_folder(conf)})")
    try:
        launcher = find_launcher(conf)
        print(f"launcher: {launcher}")
    except Problem as err:
        print(f"launcher: {err}")
    try:
        port = door_port(data_folder(conf))
        owner = door_owner(port)
        print(f"door: 127.0.0.1:{port}, held by {owner or 'nothing (Starview is not open)'}")
    except Closed:
        print("door: none (Starview is not open)")
    ledger = read_ledger()
    if ledger is None:
        print("ledger: none yet")
    else:
        items = ledger["items"].values()
        sent = sum(1 for item in items if not item.get("baseline"))
        print(f"ledger: {sent} note(s) sent, {len(ledger['items']) - sent} noted when it was turned on")
        cards = [item for item in ledger["items"].values() if item.get("card")]
        if cards:
            done = sum(1 for item in cards if "answer" in item)
            print(f"choice cards: {len(cards)} asked for, {done} read back")
    return 0


def main(argv):
    parser = argparse.ArgumentParser(prog="fm-starview-bridge.py")
    sub = parser.add_subparsers(dest="command", required=True)
    p_poll = sub.add_parser("poll")
    p_poll.add_argument("--verbose", action="store_true")
    p_poll.add_argument("--budget", type=int, default=60)
    sub.add_parser("sample")
    sub.add_parser("status")
    args = parser.parse_args(argv)
    if not HOME:
        print("fm-starview-bridge: FM_HOME is not set", file=sys.stderr)
        return 2
    try:
        return {"poll": poll, "sample": sample, "status": status}[args.command](args)
    except Problem as err:
        print(f"starview-bridge: {err}")
        return 3


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
