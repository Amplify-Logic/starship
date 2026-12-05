#!/usr/bin/env python3
"""fm-desk.py - the `starship` desk command: open the owner's whole desk in Herdr.

One command starts Herdr's default session (or attaches to it when it is
already running), fills in
whatever the owner's desk layout names that is missing, and opens the windows
that show the session, in macOS Terminal or Ghostty. Run it again and it changes nothing.
docs/desk.md owns what the desk is and why; docs/configuration.md owns the
config/desk-layout format; this header owns the commands.

Usage:
  fm-desk.py [open]             open the desk: start or attach, fill in what is
                                missing, open the missing views
  fm-desk.py layout [--save]    print the running session as a desk layout file,
                                a starting config/desk-layout; with --save,
                                write it to config/desk-layout instead, only
                                once the reading succeeded. Off macOS it lists
                                no Terminal views, since there is no Terminal
                                to ask.
  fm-desk.py onboard            a new person's first start, also run as
                                `onboard-starship`: with no key to press, it
                                starts Herdr with the first mate, the bridge
                                strip and the Factory pane, then opens the web
                                page (bin/fm-web.sh open, unless it is already
                                running; with no browser it prints the address)
                                and, on a Mac, last one Terminal window on the
                                desk, so that window is in front; it ends by
                                writing a starter config/desk-layout. A web
                                page that cannot open is a note, not a
                                failure. With a layout already there it
                                changes nothing.
  fm-desk.py fresh [--yes]      a fresh first-mate session from the desk: asks
                                bin/fm-primary-handoff.sh fresh check, then
                                asks you to confirm (y/N) unless --yes says so
                                already, then `fresh ask --from desk`, which
                                asks the first mate to save what it learned
                                and start the fresh session. It prints each
                                answer's words; a refusal exits 3, and with no
                                terminal to ask and no --yes it starts nothing
                                and exits 2
  fm-desk.py repaint [--watch]  ask every Herdr client that shows the session in
                                a macOS Terminal window to draw its whole
                                screen again (SIGWINCH at an unchanged size),
                                which clears the stray dark lines Terminal
                                leaves across pane borders when it redraws only
                                the rows that changed; with --watch, keep doing
                                that every FM_DESK_REPAINT_EVERY seconds until
                                no such client is left, one watch per home at a
                                time (state/desk-repaint.lock). `open` and
                                `onboard` start the watch in the background
                                whenever a Terminal window shows the session
  fm-desk.py install-command    put `starship` and `onboard-starship` on PATH:
                                each in ~/.local/bin becomes a link to this
                                script, unless another command by that name is
                                there or already on PATH; bin/fm-herdr-setup.sh
                                runs it on every setup

The layout lives in the home's config/desk-layout. Without one, `open` stops
and points at `onboard-starship`.

What `open` does, in this order, re-reading Herdr after every step:
  1. With `sidebar` set, makes Herdr's config start the sidebar that way, before
     any view opens (Herdr reads it when a client starts).
  2. When the session is not running, starts its server in the background;
     Herdr restores the saved layout itself. Starting the server before any
     view attaches matters: a client attaching to an empty session makes a
     workspace of its own.
  3. Creates the workspace when no workspace has its label; with `main` set,
     names the new workspace's first tab after it.
  4. In the main tab (the tab labelled `main`, else the workspace's first
     tab): starts the first mate in a pane that is only
     an idle shell, shows the bridge strip and the Factory pane when missing
     (first installing its Herdr plugin when Herdr lists none by that id),
     and restarts either inside its own pane when that pane is only an idle
     shell (Herdr brings plugin panes back as plain shells after a restart).
     A Factory pane the home keeps hidden (config/factory-pane, set by
     bin/fm-factory-pane.sh hide) is neither shown nor started again.
     After a restart Herdr resumes the first mate itself as plain
     `claude --resume <id>`, without the layout's profile. When `firstmate`
     starts a profile (`firstmate` or bin/fm-primary.sh), the desk waits for
     that session (up to FM_DESK_WAIT, holding the views), sends its process
     SIGTERM once its process info still reads exactly that command, waits for
     the shell prompt, and types `<firstmate> --resume <id>`. It does so only
     when this run started the server, no Herdr client shows the session and
     Herdr does not report the agent working or blocked; otherwise it only
     notes it.
  5. Opens every missing tab; a factory tab opens through bin/fm-factory.py
     open-tab. An existing factory tab whose page pane is only an idle shell
     gets its page started again, its other panes that are only idle shells
     are closed (they are the worker copies Herdr brought back as plain
     shells), and bin/fm-factory.py workers splits a fresh live copy of each
     running worker beside the page. A factory tab is the tab open-tab
     recorded for that factory in this session, else the tab with its label.
  6. Opens windows until as many Herdr clients show the session as the layout
     names views, counting a Ghostty instance the desk opened whose client has
     not started yet as one of them, so a slow window is never opened twice.
     It waits for each new window's client before opening the next. Each view
     opens with its font size, in the layout's `terminal` app:
     Terminal through AppleScript (with the view's profile, or Starship's
     cream profile while bin/fm-theme.sh has the workspace in light and
     Terminal has that profile), or a new Ghostty
     instance through `open -na Ghostty --args`. Every view starts with this
     process's environment minus what a Herdr pane hands down (HERDR_*,
     TERM_PROGRAM and the like), since a Herdr client that inherits it refuses
     to start as a nested Herdr.
  7. Starts `repaint --watch` in the background when a Terminal window shows
     the session (a second one exits at once).
It never restarts or moves a pane, tab or workspace, never closes one except
the leftover idle shells of a factory tab whose page it restarts, never renames
one it did not just create, never starts anything in a pane that runs
something other than a shell, and never touches any other workspace. The one
process it stops is the plain first mate Herdr resumed, under step 4's rules.
A pane counts as an idle shell only when the bare shell itself is in its foreground
(a shell running a command is not) and Herdr records no agent in it. The desk
types into, or closes, an idle shell only when its screen also shows the
shell's prompt as the last line with nothing typed after it. It gives such a
pane still starting up FM_DESK_WAIT to reach its prompt, and opens no view
meanwhile; one that does not, or one holding typed-ahead input, is left alone
with a note. A pane with no agent that runs a command but shows nothing on
screen yet, as a shell running a command from its startup file does, counts as
still starting up too.

Environment:
  FM_HOME                 the home whose config/desk-layout is read (default:
                          this code root)
  HERDR_BIN_PATH          the Herdr binary (default: herdr on PATH)
  HERDR_CONFIG_PATH       Herdr's config file (default ~/.config/herdr/config.toml)
Test seams:
  FM_DESK_BIN             directory holding fm-bridge-strip.sh, fm-factory-pane.sh,
                          fm-primary-handoff.sh,
                          fm-factory.py and fm-web.sh (default: this script's
                          directory)
  FM_DESK_PS              process lister printing `pid ppid tty command` lines
                          (default: ps -axo pid=,ppid=,tty=,command=)
  FM_DESK_OSASCRIPT       AppleScript runner (default: osascript)
  FM_DESK_OPEN            macOS app launcher for Ghostty views (default: open)
  FM_DESK_MACOS           macOS version, for the Terminal color note and
                          whether there is a Terminal to ask (default: this
                          Mac's; empty off macOS)
  FM_DESK_COMMAND_DIR     where install-command links the commands (default
                          ~/.local/bin)
  FM_DESK_REPAINT_EVERY   seconds between two repaints of `repaint --watch`
                          (default 3)
  FM_DESK_WAIT            seconds to wait for a started server, a new view, the
                          first mate Herdr resumes, or the prompt of a starting
                          shell the desk would type into or close (default 30)
  FM_DESK_SESSION         an isolated fm-lab- Herdr session to use instead of
                          the default one, for a live guard; any other name
                          exits 2 before Herdr is touched
Exit: 0 on success; 1 when a step fails, with the reason on stderr; 2 on a usage
error or an unreadable layout.
"""

from __future__ import annotations

import fcntl
import json
import os
import platform
import re
import shlex
import shutil
import signal
import subprocess
import sys
import time
from typing import Any, Dict, List, Optional, Tuple

ROOT = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
SCRIPT = os.path.realpath(__file__)
ME = "starship"
ONBOARD = "onboard-starship"
SHELLS = {"zsh", "bash", "sh", "fish", "dash", "ksh", "tcsh", "csh", "nu"}
SESSION = "default"
# A test seam for a live guard: an isolated fm-lab- Herdr session in place of the
# default one. Any other name stops the desk before it touches Herdr.
_LAB_SESSION = os.environ.get("FM_DESK_SESSION", "")
if _LAB_SESSION:
    if not re.match(r"^fm-lab-[A-Za-z0-9][A-Za-z0-9_-]*$", _LAB_SESSION):
        sys.stderr.write("fm-desk: FM_DESK_SESSION must name an fm-lab- Herdr session, not %r\n" % _LAB_SESSION)
        sys.exit(2)
    SESSION = _LAB_SESSION
SINGLE_KEYS = ("workspace", "main", "sidebar", "firstmate", "terminal")
# The apps a view can open in, by the lowercase name the layout may use.
TERMINALS = {"terminal": "Terminal", "ghostty": "Ghostty"}
# Terminal shows 24-bit color only from this macOS major version on.
TERMINAL_TRUECOLOR_MACOS = 26
# Seconds between two repaints of the Terminal views (cmd_repaint).
REPAINT_EVERY = 3.0


class Failure(Exception):
    pass


class Refused(Exception):
    pass


def say(text: str) -> None:
    print(text, flush=True)


def home_dir() -> str:
    return os.environ.get("FM_HOME") or ROOT


def bin_dir() -> str:
    return os.environ.get("FM_DESK_BIN") or os.path.join(ROOT, "bin")


def wait_limit() -> float:
    raw = os.environ.get("FM_DESK_WAIT", "")
    try:
        return float(raw) if raw else 30.0
    except ValueError:
        return 30.0


# --------------------------------------------------------------------------
# The layout file
# --------------------------------------------------------------------------

def layout_path(home: str) -> str:
    return os.path.join(home, "config", "desk-layout")


def factory_hidden(home: str) -> bool:
    """The home keeps the Factory pane hidden: config/factory-pane starts with `hidden`
    (bin/fm-factory-pane.sh hide and show own it)."""
    try:
        with open(os.path.join(home, "config", "factory-pane"), encoding="utf-8") as handle:
            words = handle.read().split()
    except (OSError, UnicodeDecodeError):
        return False
    return bool(words) and words[0] == "hidden"


def parse_layout(text: str, where: str = "config/desk-layout") -> Dict[str, Any]:
    """Read a desk layout. docs/fork-configuration.md "Desk layout" owns the format."""
    layout: Dict[str, Any] = {
        "workspace": "starship", "main": "", "sidebar": "", "firstmate": "", "terminal": "Terminal",
        "tabs": [], "views": [],
    }
    seen = set()
    for number, raw in enumerate(text.splitlines(), 1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if "=" not in line:
            raise Refused("%s line %d: expected `key = value`" % (where, number))
        key, value = (part.strip() for part in line.split("=", 1))
        if key in SINGLE_KEYS:
            if key in seen:
                raise Refused("%s line %d: %s is set twice" % (where, number, key))
            seen.add(key)
        if key == "workspace":
            if not value:
                raise Refused("%s line %d: workspace needs a label" % (where, number))
            layout["workspace"] = value
        elif key == "main":
            if not value:
                raise Refused("%s line %d: main needs a tab label" % (where, number))
            layout["main"] = value
        elif key == "sidebar":
            if value not in ("collapsed", "open"):
                raise Refused("%s line %d: sidebar is collapsed or open" % (where, number))
            layout["sidebar"] = value
        elif key == "firstmate":
            layout["firstmate"] = value
        elif key == "terminal":
            if value.lower() not in TERMINALS:
                raise Refused("%s line %d: terminal is %s" % (where, number, " or ".join(TERMINALS.values())))
            layout["terminal"] = TERMINALS[value.lower()]
        elif key == "tab":
            label, _, kind = (part.strip() for part in value.partition("|"))
            if not label:
                raise Refused("%s line %d: a tab needs a label" % (where, number))
            factory = ""
            if kind:
                words = kind.split()
                if len(words) != 2 or words[0] != "factory":
                    raise Refused("%s line %d: a tab is `<label>` or `<label> | factory <id>`" % (where, number))
                factory = words[1]
            if any(tab["label"] == label for tab in layout["tabs"]):
                raise Refused("%s line %d: two tabs are labelled %s" % (where, number, label))
            layout["tabs"].append({"label": label, "factory": factory})
        elif key == "view":
            profile, _, size = (part.strip() for part in value.partition("|"))
            if size and not re.match(r"^[0-9]{1,3}$", size):
                raise Refused("%s line %d: a view's font size is a whole number" % (where, number))
            layout["views"].append({"profile": profile, "size": size})
        else:
            raise Refused("%s line %d: unknown setting %s" % (where, number, key))
    return layout


def load_layout(home: str) -> Dict[str, Any]:
    path = layout_path(home)
    try:
        with open(path, encoding="utf-8") as handle:
            text = handle.read()
    except FileNotFoundError:
        raise Refused("there is no desk layout at %s yet; run `%s` to set your desk up one step at a "
                      "time, or start from `%s layout --save` (docs/desk.md)" % (path, ONBOARD, ME))
    return parse_layout(text)


# --------------------------------------------------------------------------
# Herdr
# --------------------------------------------------------------------------

def herdr_bin() -> str:
    configured = os.environ.get("HERDR_BIN_PATH", "")
    if configured:
        return configured
    found = shutil.which("herdr")
    if not found:
        raise Failure("Herdr is not installed (no herdr on PATH); bin/fm-herdr-setup.sh installs it")
    return found


def base_env() -> Dict[str, str]:
    """This process's environment without the pane identity a Herdr pane hands down.

    The desk names the default session explicitly, so a run from inside some
    other pane never reaches that pane's session by accident.
    """
    env = dict(os.environ)
    for name in ("HERDR_SOCKET_PATH", "HERDR_PANE_ID", "HERDR_TAB_ID", "HERDR_WORKSPACE_ID", "HERDR_SESSION"):
        env.pop(name, None)
    return env


# What a Herdr pane hands the processes it runs, besides HERDR_*: none of it
# belongs to a view's own Herdr client, which refuses to start when it looks
# nested.
PANE_ENV = ("TERM", "TERM_PROGRAM", "TERM_PROGRAM_VERSION", "TERM_SESSION_ID", "COLORTERM", "TERMINFO")


def view_env() -> Dict[str, str]:
    """The environment a view starts with: this process's, minus everything a Herdr pane hands down."""
    return {name: value for name, value in os.environ.items()
            if name == "HERDR_CONFIG_PATH"
            or (name not in PANE_ENV and not name.startswith(("HERDR_", "FM_HERDR_")))}


class Herdr:
    def __init__(self) -> None:
        self.session = SESSION
        self.binary = herdr_bin()

    def call(self, *args: str, check: bool = True) -> Any:
        argv = [self.binary, "--session", self.session] + list(args)
        try:
            out = subprocess.run(argv, capture_output=True, text=True, timeout=30,
                                 env=base_env(), stdin=subprocess.DEVNULL)
        except (OSError, subprocess.SubprocessError) as error:
            raise Failure("Herdr could not be run: %s" % error)
        if out.returncode != 0:
            if not check:
                return None
            why = (out.stderr.strip() or out.stdout.strip() or "no reason given").splitlines()[-1]
            raise Failure("Herdr refused `%s`: %s" % (" ".join(args[:3]), why))
        try:
            return json.loads(out.stdout) if out.stdout.strip() else {}
        except ValueError:
            return {}

    def screen(self, pane_id: str) -> str:
        """The visible text of <pane_id>, or "" when Herdr cannot read it."""
        argv = [self.binary, "--session", self.session, "pane", "read", pane_id, "--source", "visible"]
        try:
            out = subprocess.run(argv, capture_output=True, text=True, timeout=30,
                                 env=base_env(), stdin=subprocess.DEVNULL)
        except (OSError, subprocess.SubprocessError):
            return ""
        return out.stdout if out.returncode == 0 else ""

    def session_entry(self) -> Optional[Dict[str, Any]]:
        data = self.call("session", "list", "--json", check=False) or {}
        for entry in data.get("sessions") or []:
            if entry.get("name") == self.session or (self.session == "default" and entry.get("default")):
                return entry
        return None


def result_list(data: Any, key: str) -> List[Dict[str, Any]]:
    node = (data or {}).get("result") or {}
    items = node.get(key) or []
    return [item for item in items if isinstance(item, dict)]


def plugin_title(manifest: str) -> str:
    """The title a plugin gives its pane, from its herdr-plugin.toml [[panes]] entry."""
    try:
        with open(manifest, encoding="utf-8") as handle:
            text = handle.read()
    except OSError:
        return ""
    match = re.search(r"^\[\[panes\]\][^\[]*?^title\s*=\s*\"([^\"]*)\"", text, re.M | re.S)
    return match.group(1) if match else ""


BRIDGE_TITLE = plugin_title(os.path.join(ROOT, "herdr-plugins", "starship-bridge", "herdr-plugin.toml"))
FACTORY_TITLE = plugin_title(os.path.join(ROOT, "herdr-plugins", "starship-factory", "herdr-plugin.toml"))
# The Herdr plugin behind each plugin pane, and the script whose `install` links it.
PLUGINS = {"bridge": ("starship.bridge", "fm-bridge-strip.sh", "the Starship bridge plugin"),
           "factory": ("starship.factory", "fm-factory-pane.sh", "the Factory pane plugin")}


def installed_plugins(herdr: "Herdr") -> Optional[set]:
    """The ids of the plugins Herdr lists, or None when it cannot say."""
    data = herdr.call("plugin", "list", "--json", check=False)
    if data is None:
        return None
    return {str(p.get("plugin_id")) for p in result_list(data, "plugins")}


# --------------------------------------------------------------------------
# Reading the desk as it is
# --------------------------------------------------------------------------

def processes() -> List[Tuple[str, str, str, List[str]]]:
    """(pid, parent pid, tty, command words) of every process running now."""
    lister = os.environ.get("FM_DESK_PS")
    argv = shlex.split(lister) if lister else ["ps", "-axo", "pid=,ppid=,tty=,command="]
    try:
        out = subprocess.run(argv, capture_output=True, text=True, timeout=10).stdout
    except (OSError, subprocess.SubprocessError):
        return []
    found = []
    for line in out.splitlines():
        parts = line.split(None, 3)
        if len(parts) < 4:
            continue
        try:
            words = shlex.split(parts[3])
        except ValueError:
            continue
        if words:
            found.append((parts[0], parts[1], parts[2], words))
    return found


def attaches(words: List[str]) -> bool:
    """True for a Herdr client command line that shows the desk's session (bare `herdr` is the default one)."""
    return os.path.basename(words[0]) == "herdr" and \
        words[1:] in ([["--session", SESSION], ["session", "attach", SESSION]] + ([[]] if SESSION == "default" else []))


def client_pids(procs: List[Tuple[str, str, str, List[str]]]) -> Dict[str, str]:
    """pid -> tty of the Herdr clients showing the default session in <procs>."""
    return {pid: tty for pid, _, tty, words in procs if tty not in ("??", "?", "-") and attaches(words)}


def herdr_clients() -> List[str]:
    """ttys of the Herdr clients showing the default session right now."""
    return list(client_pids(processes()).values())


def ghostty_instances(procs: List[Tuple[str, str, str, List[str]]]) -> List[Tuple[str, str]]:
    """(pid, font size) of each Ghostty instance the desk opened as a view ("" when it set no size)."""
    found = []
    for pid, _, _, words in procs:
        if os.path.basename(words[0]) != "ghostty" or "-e" not in words:
            continue
        if not attaches(words[words.index("-e") + 1:] or ["-"]):
            continue
        size = next((w.split("=", 1)[1] for w in words if w.startswith("--font-size=")), "")
        found.append((pid, size.split(".")[0]))
    return found


def ghostty_views() -> List[str]:
    """The font size of each Ghostty instance the desk opened as a view ("" when it set none)."""
    return [size for _, size in ghostty_instances(processes())]


def view_count() -> int:
    """How many views show the session, or are about to: every Herdr client, plus every
    Ghostty instance the desk opened whose Herdr client has not started yet.

    A new Ghostty instance can take a while to start its client, so counting clients
    alone would see one view too few and open it again.
    """
    procs = processes()
    parent = {pid: ppid for pid, ppid, _, _ in procs}
    clients = client_pids(procs)
    above_a_client = set()
    for pid in clients:
        seen = set()
        while pid in parent and pid not in seen:
            seen.add(pid)
            pid = parent[pid]
            above_a_client.add(pid)
    waiting = [pid for pid, _ in ghostty_instances(procs) if pid not in above_a_client]
    return len(clients) + len(waiting)


# --------------------------------------------------------------------------
# Keeping Terminal views clean
# --------------------------------------------------------------------------

def terminal_app(word: str) -> bool:
    """True for the command path of macOS Terminal itself."""
    return word.endswith("/Terminal.app/Contents/MacOS/Terminal")


def terminal_clients(procs: List[Tuple[str, str, str, List[str]]]) -> List[int]:
    """pids of the Herdr clients showing the default session inside a macOS Terminal window."""
    parent = {pid: ppid for pid, ppid, _, _ in procs}
    command = {pid: words for pid, _, _, words in procs}
    found = []
    for pid in client_pids(procs):
        seen = set()
        above = parent.get(pid)
        while above in parent and above not in seen:
            seen.add(above)
            if terminal_app(command[above][0]):
                found.append(int(pid))
                break
            above = parent[above]
    return found


def repaint_every() -> float:
    raw = os.environ.get("FM_DESK_REPAINT_EVERY", "")
    try:
        value = float(raw) if raw else REPAINT_EVERY
    except ValueError:
        value = REPAINT_EVERY
    return value if value > 0 else REPAINT_EVERY


def repaint(clients: List[int]) -> int:
    """Ask each Herdr client to draw its whole screen again; how many were asked.

    A Herdr client that gets SIGWINCH at an unchanged size rewrites every cell
    of its screen without clearing it first, and the panes inside get no
    signal, so nothing flickers and no program redraws.
    """
    asked = 0
    for pid in clients:
        try:
            os.kill(pid, signal.SIGWINCH)
            asked += 1
        except (ProcessLookupError, PermissionError):
            pass
    return asked


def cmd_repaint(watch: bool) -> int:
    if not watch:
        say("Asked %d Terminal view(s) to draw again." % repaint(terminal_clients(processes())))
        return 0
    state = os.path.join(home_dir(), "state")
    try:
        os.makedirs(state, exist_ok=True)
        lock = open(os.path.join(state, "desk-repaint.lock"), "a")
        fcntl.flock(lock.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        return 0  # another watch already keeps the views clean
    while True:
        clients = terminal_clients(processes())
        if not clients:
            return 0
        repaint(clients)
        time.sleep(repaint_every())


def keep_repainted(home: str) -> None:
    """Start the repaint watch in the background while a Terminal view shows the session."""
    if not terminal_clients(processes()):
        return
    env = base_env()
    env["FM_HOME"] = home
    try:
        subprocess.Popen([sys.executable, SCRIPT, "repaint", "--watch"], env=env, cwd="/",
                         stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                         start_new_session=True)
    except OSError as error:
        say("  note: Terminal views will not be kept clean of stray lines: %s" % error)


def bare_shell(cmdline: str) -> bool:
    """True for an interactive shell's own command line: -zsh, zsh, /bin/bash -l."""
    words = cmdline.split()
    if not words or os.path.basename(words[0]).lstrip("-") not in SHELLS:
        return False
    return all(word in ("-l", "-i", "-il", "-li", "--login") for word in words[1:])


# The characters an interactive shell's prompt ends in: zsh %, sh/bash $, a root
# #, plain >, and the glyphs of common prompt themes.
PROMPT_ENDS = ("%", "$", "#", ">", "\u276f", "\u279c")


def at_prompt(screen: str) -> bool:
    """True when the last non-blank line of <screen> ends in a shell prompt with nothing typed after it."""
    lines = [line for line in screen.splitlines() if line.strip()]
    return bool(lines) and lines[-1].rstrip().endswith(PROMPT_ENDS)


def classify(pane: Dict[str, Any], info: Any) -> Dict[str, Any]:
    """What a pane is doing, from its pane list entry and `pane process-info`.

    A shell that runs a command hands the terminal to that command's own
    process group, so the shell itself is among the foreground processes only
    while it waits at its prompt or runs its own startup. An idle pane is one
    whose foreground holds the bare shell and where Herdr records no agent
    (Herdr resumes a recorded agent itself after a restart). Whether its
    prompt is showing is read separately, see with_screen.
    """
    process_info = ((info or {}).get("result") or {}).get("process_info") if info is not None else None
    foreground = [proc for proc in (process_info or {}).get("foreground_processes") or [] if isinstance(proc, dict)]
    cmdlines = [str(proc.get("cmdline") or "") for proc in foreground]
    procs = [{"pid": proc.get("pid"), "argv": [str(word) for word in proc.get("argv") or []]} for proc in foreground]
    has_agent = bool(pane.get("agent") or pane.get("agent_session"))
    recorded = pane.get("agent_session") if isinstance(pane.get("agent_session"), dict) else {}
    return {
        "id": pane.get("pane_id"),
        "tab": pane.get("tab_id"),
        "label": pane.get("label") or "",
        "cmdlines": cmdlines,
        "procs": procs,
        "agent": has_agent,
        "idle": not has_agent and any(bare_shell(c) for c in cmdlines),
        # The Claude Code conversation Herdr recorded for this pane, which it
        # resumes itself after a restart.
        "claude_session": str(recorded.get("value") or "")
        if recorded.get("agent") == "claude" and recorded.get("kind") == "id" else "",
        "status": str(pane.get("agent_status") or ""),
    }


def with_screen(herdr: Herdr, pane: Dict[str, Any]) -> Dict[str, Any]:
    """<pane> marked free when it is idle and its screen ends at an empty shell prompt.

    An idle shell still runs its own startup before it shows a prompt, and
    input typed at the prompt waits there unseen by the process check; typing
    into either would mix the desk's command with the owner's.

    A shell whose startup file runs a command directly (a slow tool, a sleep)
    hands its foreground to that command before it has shown anything, so a
    pane with no agent, a foreground other than the shell or one of the
    desk's own scripts, and nothing on screen is marked starting.
    """
    maybe_starting = not pane["idle"] and not pane["agent"] and bool(pane["cmdlines"]) and \
        not runs(pane, "fm-bridge-strip.sh") and not runs(pane, "fm-factory-pane.sh")
    screen = herdr.screen(pane["id"]) if pane["idle"] or maybe_starting else ""
    pane["free"] = bool(pane["idle"]) and at_prompt(screen)
    pane["starting"] = maybe_starting and not screen.strip()
    return pane


def not_ready(pane: Dict[str, Any]) -> bool:
    """True for a shell not yet at an empty prompt: still starting, or holding typed-ahead input."""
    return bool(pane["idle"] and not pane["free"]) or bool(pane["starting"])


def busy_note(what: str) -> str:
    return "%s's pane has input waiting or no prompt yet; it was left alone" % what


def profile_launch(command: str) -> bool:
    """True when <command> ends by starting a first-mate profile: its last simple command runs
    `firstmate` or bin/fm-primary.sh, so `--resume <id>` can be added to it."""
    try:
        lexer = shlex.shlex(command, posix=True, punctuation_chars=True)
        lexer.whitespace_split = True
        words = list(lexer)
    except ValueError:
        return False
    tail: List[str] = []
    for word in words:
        if word in ("&&", ";", "||"):
            tail = []
        elif word and set(word) <= set("&|;<>()"):
            return False
        else:
            tail.append(word)
    program = [w for w in tail if not re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", w)]
    return bool(program) and os.path.basename(program[0]) in ("firstmate", "fm-primary.sh") and \
        not any(w == "--resume" or w.startswith("--resume=") for w in program)


def herdr_resumed_claude(pane: Dict[str, Any]) -> Optional[Dict[str, Any]]:
    """The process of the plain Claude Code session Herdr itself resumed in <pane> after a restart:
    exactly `claude --resume <the conversation Herdr recorded for the pane>`, which carries none of
    the first mate's profile (docs/desk.md "After a restart")."""
    session = pane.get("claude_session") or ""
    # Only a bare token is ever typed back into the pane, as bin/fm-primary.sh --resume also requires.
    if not re.match(r"^[A-Za-z0-9][A-Za-z0-9._-]*$", session):
        return None
    return next((p for p in pane.get("procs") or []
                 if p["argv"] == ["claude", "--resume", session] and p["pid"] is not None), None)


def plain_resume_note(layout: Dict[str, Any], session: str, why: str) -> str:
    return ("the first mate came back as Herdr's plain resumed Claude Code session, without its profile "
            "(%s), so it has Claude Code's own permission mode and no status bar; it was left alone because "
            "%s. To carry on the same conversation through the profile, quit it and run `%s --resume %s` in "
            "its pane" % (layout["firstmate"], why, layout["firstmate"], session))


def runs(pane: Dict[str, Any], marker: str, without: str = "") -> bool:
    return any(marker in c and (not without or without not in c) for c in pane["cmdlines"])


def is_bridge(pane: Dict[str, Any]) -> bool:
    return runs(pane, "fm-bridge-strip.sh run") or (bool(BRIDGE_TITLE) and pane["label"] == BRIDGE_TITLE)


def is_factory_pane(pane: Dict[str, Any]) -> bool:
    return runs(pane, "fm-factory-pane.sh run", without="--factory") or \
        (bool(FACTORY_TITLE) and pane["label"] == FACTORY_TITLE)


def main_tab(tabs: List[Dict[str, Any]], label: str) -> Optional[str]:
    """The id of the desk's main tab among <tabs>: the one labelled <label> when set, else the first."""
    named = next((t["id"] for t in tabs if label and t["label"] == label), None)
    return named or (tabs[0]["id"] if tabs else None)


def factory_tab(tabs: List[Dict[str, Any]], records: Dict[str, str], tab: Dict[str, Any]) -> Optional[str]:
    """The id of a layout's factory tab among <tabs>: the tab open-tab recorded, else the one with its label."""
    ids = {t["id"] for t in tabs}
    recorded = next((tid for tid, fid in records.items() if fid == tab["factory"] and tid in ids), None)
    return recorded or next((t["id"] for t in tabs if t["label"] == tab["label"]), None)


def survey(herdr: Herdr, layout: Dict[str, Any], home: str) -> Dict[str, Any]:
    """Everything the plan needs, read from Herdr, the factory tab records and the process list."""
    found: Dict[str, Any] = {"running": False, "socket": "", "workspace": None, "tabs": [], "main": None,
                             "factory_tabs": {}, "panes": {}, "views": view_count(), "plugins": None,
                             "factory_hidden": factory_hidden(home)}
    entry = herdr.session_entry()
    if not entry or not entry.get("running"):
        return found
    found["running"] = True
    found["plugins"] = installed_plugins(herdr)
    found["socket"] = str(entry.get("socket_path") or "")
    for workspace in result_list(herdr.call("workspace", "list"), "workspaces"):
        if workspace.get("label") == layout["workspace"]:
            found["workspace"] = workspace.get("workspace_id")
            break
    if not found["workspace"]:
        return found
    found["tabs"] = [{"id": t.get("tab_id"), "label": t.get("label") or ""}
                     for t in result_list(herdr.call("tab", "list", "--workspace", found["workspace"]), "tabs")]
    panes = result_list(herdr.call("pane", "list", "--workspace", found["workspace"]), "panes")
    main = found["main"] = main_tab(found["tabs"], layout["main"])
    records = factory_tab_records(home, found["socket"])
    found["factory_tabs"] = {t["factory"]: factory_tab(found["tabs"], records, t)
                             for t in layout["tabs"] if t["factory"]}
    wanted_tabs = set(found["factory_tabs"].values()) - {None}
    first_in_tab: Dict[str, str] = {}
    for pane in panes:
        first_in_tab.setdefault(pane.get("tab_id"), pane.get("pane_id"))
    for pane in panes:
        tab = pane.get("tab_id")
        # Only panes the plan may act on are inspected: the main tab's, and
        # the panes of factory tabs the layout names.
        if tab != main and tab not in wanted_tabs:
            continue
        info = herdr.call("pane", "process-info", "--pane", pane.get("pane_id"), check=False)
        found["panes"].setdefault(tab, []).append(with_screen(herdr, classify(pane, info)))
    found["first_in_tab"] = first_in_tab
    return found


# --------------------------------------------------------------------------
# The plan: what is missing, in order
# --------------------------------------------------------------------------

def step(kind: str, text: str, **extra: Any) -> Dict[str, Any]:
    item = {"kind": kind, "text": text}
    item.update(extra)
    item["key"] = json.dumps([kind] + [extra[k] for k in sorted(extra)], sort_keys=True)
    return item


def view_text(index: int, view: Dict[str, Any], terminal: str = "Terminal") -> str:
    parts = []
    if terminal == "Terminal":
        cream = cream_profile()
        if cream:
            parts.append("profile %s, else %s" % (cream, view["profile"] or "the default"))
        elif view["profile"]:
            parts.append("profile %s" % view["profile"])
    if view["size"]:
        parts.append("size %s" % view["size"])
    return "view %d in %s%s" % (index + 1, terminal, " (%s)" % ", ".join(parts) if parts else "")


def macos_major() -> int:
    """This Mac's macOS major version, 0 when unknown or not on macOS."""
    raw = os.environ.get("FM_DESK_MACOS")
    if raw is None:
        raw = platform.mac_ver()[0]
    try:
        return int(raw.split(".")[0])
    except ValueError:
        return 0


def plan(layout: Dict[str, Any], found: Dict[str, Any],
         sidebar_now: Optional[bool]) -> Tuple[List[Dict[str, Any]], List[str], bool]:
    """The steps `open` would take from this reading, notes it can only report, and whether a pane
    it would type into or close is an idle shell not yet at an empty prompt.

    A step marked held waits while such a pane may still be starting: every view, and a factory
    page restart whose leftover shells are not all at their prompt yet.
    """
    steps: List[Dict[str, Any]] = []
    notes: List[str] = []
    starting = False
    if layout["sidebar"]:
        want = layout["sidebar"] == "collapsed"
        if sidebar_now is not want:
            steps.append(step("sidebar", "make Herdr start with the sidebar %s" % layout["sidebar"], collapsed=want))
    if not found["running"]:
        steps.append(step("start", "start Herdr"))
        notes.append("the rest of the desk is filled in once Herdr is running")
        return steps, notes, starting

    workspace = found["workspace"]
    label = layout["workspace"]
    if not workspace:
        steps.append(step("workspace", "create the workspace %s" % label, label=label))
    main = found["main"] if workspace else None
    main_panes = found["panes"].get(main, []) if main else []
    bridge = next((p for p in main_panes if is_bridge(p)), None)
    factory = next((p for p in main_panes if is_factory_pane(p)), None)
    seat = next((p for p in main_panes if p is not bridge and p is not factory), None)

    profile = profile_launch(layout["firstmate"])
    resumed = herdr_resumed_claude(seat) if seat is not None and profile else None
    if not workspace:
        if layout["firstmate"]:
            steps.append(step("firstmate", "start the first mate (%s)" % layout["firstmate"], pane=None))
    elif seat is None:
        notes.append("the main tab of %s has no pane for the first mate; nothing was started" % label)
    elif resumed is not None:
        # Herdr resumed the first mate as plain Claude Code. It is replaced only when nobody can
        # have used it yet: this run restarted Herdr, Herdr reports it neither working nor
        # blocked, and no window shows the desk.
        why = ""
        if not found.get("restarted"):
            why = "Herdr was already running when `starship` started, so someone may have used it since"
        elif seat["status"] in ("working", "blocked"):
            why = "Herdr reports it busy"
        elif found["views"]:
            why = "a window already shows the desk, so someone may be typing into it"
        if why:
            notes.append(plain_resume_note(layout, seat["claude_session"], why))
        else:
            steps.append(step("firstmate-resume", "start the first mate (%s) again through its profile, carrying "
                              "on its conversation" % layout["firstmate"], pane=seat["id"], pid=resumed["pid"],
                              session=seat["claude_session"]))
    elif profile and found.get("restarted") and seat["claude_session"] and \
            not any(p["argv"] and os.path.basename(p["argv"][0]) == "claude" for p in seat["procs"]):
        if not found.get("replaced"):
            # Just restarted: Herdr is about to resume the recorded conversation in this pane.
            notes.append("Herdr has not resumed the first mate's conversation yet; nothing was started")
            starting = True
        elif any(bare_shell(c) for c in seat["cmdlines"]):
            notes.append("the first mate did not start again through its profile (`%s --resume %s`); its pane "
                         "shows why" % (layout["firstmate"], seat["claude_session"]))
    elif seat["idle"] and not layout["firstmate"]:
        notes.append("the first mate's pane is an idle shell; name its command as `firstmate =` in the layout")
    elif seat["free"]:
        steps.append(step("firstmate", "start the first mate (%s)" % layout["firstmate"], pane=seat["id"]))
    elif not_ready(seat) and layout["firstmate"]:
        notes.append(busy_note("the first mate"))
        starting = True

    for kind, pane, name in (("bridge", bridge, "the Starship bridge"), ("factory", factory, "the Factory pane")):
        if kind == "factory" and found.get("factory_hidden"):
            # Kept hidden (fm-factory-pane.sh hide): neither shown nor started again.
            continue
        if pane is None:
            plugin, _, what = PLUGINS[kind]
            if found["plugins"] is not None and plugin not in found["plugins"]:
                steps.append(step("plugin", "install %s" % what, plugin=kind))
            steps.append(step(kind, "show %s" % name, seat=seat["id"] if seat else None))
        elif pane["free"]:
            steps.append(step(kind + "-revive", "start %s again in its pane" % name, pane=pane["id"]))
        elif not_ready(pane):
            notes.append(busy_note(name))
            starting = True

    labels = {t["label"]: t["id"] for t in found["tabs"]}
    for tab in layout["tabs"]:
        tab_id = found["factory_tabs"].get(tab["factory"]) if tab["factory"] else labels.get(tab["label"])
        if tab_id is None:
            if tab["factory"]:
                steps.append(step("factory-tab", "open the %s tab" % tab["label"], factory=tab["factory"],
                                  label=tab["label"]))
            else:
                steps.append(step("tab", "open the %s tab" % tab["label"], label=tab["label"]))
            continue
        if not tab["factory"]:
            continue
        panes = found["panes"].get(tab_id, [])
        if any(runs(p, "fm-factory-pane.sh run") for p in panes):
            continue
        first = next((p for p in panes if p["id"] == found.get("first_in_tab", {}).get(tab_id)), None)
        if first is not None and first["free"]:
            others = [p for p in panes if p is not first]
            item = step("page-revive", "start the %s page again in its tab" % tab["label"],
                        pane=first["id"], factory=tab["factory"], main=main or "",
                        close=[p["id"] for p in others if p["free"]])
            item["kept"] = ["a leftover pane in the %s tab is not a shell waiting at an empty prompt; "
                            "it was left open" % tab["label"] for p in others if not p["free"]]
            item["held"] = any(not_ready(p) for p in others)
            starting = starting or item["held"]
            steps.append(item)
        elif first is not None and not_ready(first):
            notes.append(busy_note("the %s tab" % tab["label"]))
            starting = True
        else:
            notes.append("the %s tab is showing something else; it was left as it is" % tab["label"])

    terminal = layout["terminal"]
    for index in range(found["views"], len(layout["views"])):
        view = layout["views"][index]
        item = step("view", "open " + view_text(index, view, terminal), view=index)
        item["held"] = True
        # Reported once the view opened, like a step's own notes.
        item["kept"] = []
        if terminal == "Terminal" and 0 < macos_major() < TERMINAL_TRUECOLOR_MACOS:
            item["kept"].append("Terminal on this macOS shows no 24-bit color, so the bridge strip's and the "
                                "Factory pane's colored badges show as blank boxes; `terminal = Ghostty` in "
                                "the layout opens the views in Ghostty instead")
        if terminal != "Terminal" and view["profile"]:
            item["kept"].append("%s has no Terminal profiles; view %d's profile %s is not used"
                                % (terminal, index + 1, view["profile"]))
        steps.append(item)
    return steps, notes, starting


# --------------------------------------------------------------------------
# Herdr's sidebar setting
# --------------------------------------------------------------------------

def herdr_config_path() -> str:
    return os.environ.get("HERDR_CONFIG_PATH") or os.path.expanduser("~/.config/herdr/config.toml")


SIDEBAR_KEY = "sidebar_start_collapsed"


def sidebar_setting(text: str) -> Optional[bool]:
    section = ""
    for raw in text.splitlines():
        line = raw.split("#", 1)[0].strip()
        header = re.match(r"^\[([^\[\]]+)\]$", line)
        if header:
            section = header.group(1).strip()
            continue
        if section == "ui":
            match = re.match(r"^%s\s*=\s*(true|false)$" % SIDEBAR_KEY, line)
            if match:
                return match.group(1) == "true"
    return None


def with_sidebar(text: str, collapsed: bool) -> str:
    """<text> with [ui] sidebar_start_collapsed set, every other line kept."""
    value = "%s = %s" % (SIDEBAR_KEY, "true" if collapsed else "false")
    lines = text.splitlines()
    section, ui_at = "", None
    for index, raw in enumerate(lines):
        line = raw.split("#", 1)[0].strip()
        header = re.match(r"^\[([^\[\]]+)\]$", line)
        if header:
            section = header.group(1).strip()
            if section == "ui" and ui_at is None:
                ui_at = index
            continue
        if section == "ui" and re.match(r"^%s\s*=" % SIDEBAR_KEY, line):
            lines[index] = value
            return "\n".join(lines) + "\n"
    if ui_at is not None:
        lines.insert(ui_at + 1, value)
        return "\n".join(lines) + "\n"
    tail = "\n" if text and not text.endswith("\n") else ""
    return text + tail + ("\n" if text else "") + "[ui]\n" + value + "\n"


def read_sidebar() -> Optional[bool]:
    try:
        with open(herdr_config_path(), encoding="utf-8") as handle:
            return sidebar_setting(handle.read())
    except OSError:
        return None


def write_sidebar(collapsed: bool) -> None:
    path = herdr_config_path()
    try:
        with open(path, encoding="utf-8") as handle:
            text = handle.read()
    except FileNotFoundError:
        text = ""
    except OSError as error:
        raise Failure("Herdr's config could not be read: %s" % error)
    os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
    temp = path + ".desk-tmp"
    with open(temp, "w", encoding="utf-8") as handle:
        handle.write(with_sidebar(text, collapsed))
    os.replace(temp, path)


# --------------------------------------------------------------------------
# Views: Terminal windows or Ghostty instances
# --------------------------------------------------------------------------

OPEN_VIEW = r'''
on run argv
  set cmd to item 1 of argv
  set prof to item 2 of argv
  set fsize to item 3 of argv
  set cream to item 4 of argv
  set wasRunning to (application "Terminal" is running)
  tell application "Terminal"
    if cream is not "" then
      if exists settings set cream then set prof to cream
    end if
    if prof is not "" then
      if not (exists settings set prof) then error "Terminal has no profile named " & prof
    end if
    set t to missing value
    if not wasRunning then
      -- Terminal just started and may have opened its own empty window: use it.
      repeat 30 times
        if (count of windows) > 0 then exit repeat
        delay 0.1
      end repeat
      if (count of windows) is 1 then
        if not (busy of selected tab of window 1) then set t to do script cmd in selected tab of window 1
      end if
    end if
    if t is missing value then set t to do script cmd
    if prof is not "" then set current settings of t to settings set prof
    if fsize is not "" then set font size of t to (fsize as integer)
    activate
    return tty of t
  end tell
end run
'''

LIST_VIEWS = r'''
on run argv
  if not (application "Terminal" is running) then return ""
  set out to ""
  set sep to ASCII character 9
  tell application "Terminal"
    repeat with w in windows
      repeat with t in tabs of w
        set out to out & (tty of t) & sep & (name of current settings of t) & sep & (font size of t) & linefeed
      end repeat
    end repeat
  end tell
  return out
end run
'''


def launch(argv: List[str], app: str, script: Optional[str] = None) -> str:
    """Run an app launcher with the view environment; its output, or a Failure naming <app>."""
    try:
        out = subprocess.run(argv, input=script, capture_output=True, text=True, timeout=60, env=view_env())
    except (OSError, subprocess.SubprocessError) as error:
        raise Failure("%s could not be asked: %s" % (app, error))
    if out.returncode != 0:
        why = (out.stderr.strip() or "no reason given").splitlines()[-1]
        raise Failure("%s refused: %s" % (app, why))
    return out.stdout.strip()


def osascript(script: str, *args: str) -> str:
    runner = os.environ.get("FM_DESK_OSASCRIPT")
    argv = (shlex.split(runner) if runner else ["osascript"]) + ["-"] + list(args)
    return launch(argv, "Terminal", script)


def open_ghostty(size: str) -> None:
    """A new Ghostty instance whose one window is a Herdr client; it quits when that window closes."""
    runner = os.environ.get("FM_DESK_OPEN")
    argv = (shlex.split(runner) if runner else ["open"]) + [
        "-na", "Ghostty", "--args", "--quit-after-last-window-closed=true", "--window-save-state=never"]
    if size:
        argv.append("--font-size=%s" % size)
    launch(argv + ["-e", herdr_bin()], "Ghostty")


def cream_profile() -> str:
    """Starship's cream Terminal profile while the workspace is light, else nothing."""
    theme = subprocess.run(["bash", os.path.join(ROOT, "bin", "fm-theme.sh"), "terminal-profile"],
                           capture_output=True, text=True)
    return theme.stdout.strip() if theme.returncode == 0 else ""


def open_view(layout: Dict[str, Any], index: int) -> None:
    view = layout["views"][index]
    before = len(herdr_clients())
    if layout["terminal"] == "Ghostty":
        open_ghostty(view["size"])
    else:
        osascript(OPEN_VIEW, "exec " + shlex.quote(herdr_bin()), view["profile"], view["size"], cream_profile())
    deadline = time.time() + wait_limit()
    while time.time() < deadline:
        if len(herdr_clients()) > before:
            return
        time.sleep(0.3)
    raise Failure("%s opened, but no Herdr client showed up in it" % view_text(index, view, layout["terminal"]))


# --------------------------------------------------------------------------
# Doing each step
# --------------------------------------------------------------------------

def child_env(herdr: Herdr, found: Dict[str, Any], home: str, tab: str = "") -> Dict[str, str]:
    """The environment a pane of the desk's session would hand a script it runs."""
    env = base_env()
    env["FM_HOME"] = home
    env["HERDR_BIN_PATH"] = herdr.binary
    env["HERDR_SESSION"] = herdr.session
    if found.get("socket"):
        env["HERDR_SOCKET_PATH"] = found["socket"]
    if found.get("workspace"):
        env["HERDR_WORKSPACE_ID"] = found["workspace"]
    main = tab or found.get("main") or ""
    if main:
        env["HERDR_TAB_ID"] = main
    return env


def run_script(argv: List[str], env: Dict[str, str], what: str) -> None:
    try:
        out = subprocess.run(argv, capture_output=True, text=True, timeout=90, env=env, stdin=subprocess.DEVNULL)
    except (OSError, subprocess.SubprocessError) as error:
        raise Failure("%s failed: %s" % (what, error))
    if out.returncode != 0:
        why = (out.stderr.strip() or out.stdout.strip() or "no reason given").splitlines()[-1]
        raise Failure("%s failed: %s" % (what, why))


def pane_command(home: str, herdr: Herdr, *words: str) -> str:
    env = ["FM_HOME=%s" % home, "HERDR_BIN_PATH=%s" % herdr.binary]
    argv = ["exec", "env"] + env + list(words)
    return " ".join(shlex.quote(w) for w in argv)


def wait_running(herdr: Herdr) -> None:
    deadline = time.time() + wait_limit()
    while time.time() < deadline:
        entry = herdr.session_entry()
        if entry and entry.get("running") and herdr.call("workspace", "list", check=False) is not None:
            return
        time.sleep(0.3)
    raise Failure("Herdr did not start the %s session within %d seconds" % (herdr.session, wait_limit()))


def pane_looks(herdr: Herdr, pane_id: str) -> Dict[str, Any]:
    info = herdr.call("pane", "process-info", "--pane", pane_id, check=False)
    return classify({"pane_id": pane_id}, info)


def settle(ready: Any, limit: Optional[float] = None) -> bool:
    """Wait until <ready>() is true, at most FM_DESK_WAIT (or <limit>) seconds."""
    deadline = time.time() + (wait_limit() if limit is None else limit)
    while True:
        if ready():
            return True
        if time.time() >= deadline:
            return False
        time.sleep(0.3)


def tab_page_runs(herdr: Herdr, found: Dict[str, Any], home: str, wanted: Dict[str, Any]) -> bool:
    workspace = found["workspace"]
    tabs = [{"id": t.get("tab_id"), "label": t.get("label") or ""}
            for t in result_list(herdr.call("tab", "list", "--workspace", workspace, check=False), "tabs")]
    tab = factory_tab(tabs, factory_tab_records(home, found["socket"]), wanted)
    if not tab:
        return False
    panes = result_list(herdr.call("pane", "list", "--workspace", workspace, check=False), "panes")
    return any(runs(pane_looks(herdr, p.get("pane_id")), "fm-factory-pane.sh run")
               for p in panes if p.get("tab_id") == tab)


def replace_resumed_first_mate(item: Dict[str, Any], layout: Dict[str, Any], herdr: Herdr) -> None:
    """Stop the plain Claude Code session Herdr resumed in the first mate's pane, then start the
    first mate through its profile on the same conversation.

    The process is read again first and asked to quit only while it is still that exact
    `claude --resume <id>`. Claude Code quits on SIGTERM and leaves the pane at its shell prompt;
    one that does not is left running and the step fails, so nothing is forced.
    """
    pane, pid, session = item["pane"], item["pid"], item["session"]
    current = pane_looks(herdr, pane)
    if not any(p["pid"] == pid and p["argv"] == ["claude", "--resume", session] for p in current["procs"]):
        return
    try:
        os.kill(int(pid), signal.SIGTERM)
    except ProcessLookupError:
        pass
    except (OSError, ValueError) as error:
        raise Failure("the plain Claude Code session in the first mate's pane could not be asked to quit: %s" % error)
    if not settle(lambda: with_screen(herdr, pane_looks(herdr, pane))["free"]):
        raise Failure("the plain Claude Code session in the first mate's pane did not quit within %d seconds; "
                      "it was left running" % wait_limit())
    herdr.call("pane", "run", pane, "%s --resume %s" % (layout["firstmate"], shlex.quote(session)))
    settle(lambda: not pane_looks(herdr, pane).get("idle"), limit=min(wait_limit(), 5.0))


def execute(item: Dict[str, Any], layout: Dict[str, Any], herdr: Herdr, found: Dict[str, Any], home: str) -> None:
    kind = item["kind"]
    tools = bin_dir()
    if kind == "sidebar":
        write_sidebar(item["collapsed"])
    elif kind == "start":
        try:
            subprocess.Popen([herdr.binary, "--session", herdr.session, "server"], env=base_env(),
                             stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                             start_new_session=True)
        except OSError as error:
            raise Failure("Herdr could not be started: %s" % error)
        wait_running(herdr)
    elif kind == "workspace":
        made = herdr.call("workspace", "create", "--label", item["label"], "--cwd", home, "--no-focus")
        result = (made or {}).get("result") or {}
        first = (result.get("tab") or {}).get("tab_id")
        if layout["main"] and first:
            herdr.call("tab", "rename", first, layout["main"])
        root = result.get("root_pane") or {}
        # The first mate starts in the new workspace's first pane, so wait for
        # its shell's prompt before reading the desk again.
        if root.get("pane_id"):
            settle(lambda: with_screen(herdr, pane_looks(herdr, root["pane_id"]))["free"])
    elif kind == "firstmate":
        pane = item["pane"]
        if pane is None:
            raise Failure("the new workspace has no pane yet")
        herdr.call("pane", "run", pane, layout["firstmate"])
        settle(lambda: not pane_looks(herdr, pane).get("idle"), limit=min(wait_limit(), 5.0))
    elif kind == "firstmate-resume":
        replace_resumed_first_mate(item, layout, herdr)
    elif kind == "plugin":
        # Run outside any pane, so install only links the plugin and shows nothing.
        _, script, what = PLUGINS[item["plugin"]]
        run_script(["bash", os.path.join(tools, script), "install"], child_env(herdr, found, home),
                   "install %s" % what)
    elif kind in ("bridge", "factory"):
        if not item["seat"]:
            raise Failure("there is no pane to put %s beside" % ("the bridge" if kind == "bridge" else "the Factory pane"))
        script = "fm-bridge-strip.sh" if kind == "bridge" else "fm-factory-pane.sh"
        run_script(["bash", os.path.join(tools, script), "open", "--pane", item["seat"]],
                   child_env(herdr, found, home), item["text"])
    elif kind in ("bridge-revive", "factory-revive", "page-revive"):
        script = "fm-bridge-strip.sh" if kind == "bridge-revive" else "fm-factory-pane.sh"
        words = ["bash", os.path.join(tools, script), "run"]
        if kind == "page-revive":
            words += ["--factory", item["factory"], "--origin-tab", item["main"]]
        herdr.call("pane", "run", item["pane"], pane_command(home, herdr, *words))
        settle(lambda: runs(pane_looks(herdr, item["pane"]), script + " run"))
        if kind == "page-revive":
            for pane in item["close"]:
                herdr.call("pane", "close", pane)
            run_script([sys.executable, os.path.join(tools, "fm-factory.py"), "workers", item["factory"],
                        "--page", item["pane"]], child_env(herdr, found, home),
                       "the %s workers' live copies" % item["factory"])
    elif kind == "factory-tab":
        run_script([sys.executable, os.path.join(tools, "fm-factory.py"), "open-tab", item["factory"]],
                   child_env(herdr, found, home), item["text"])
        # Until its page runs, the new tab would read as an idle shell to restart.
        wanted = {"label": item["label"], "factory": item["factory"]}
        settle(lambda: tab_page_runs(herdr, found, home, wanted))
    elif kind == "tab":
        herdr.call("tab", "create", "--workspace", found["workspace"], "--label", item["label"], "--cwd", home)
    elif kind == "view":
        open_view(layout, item["view"])
    else:
        raise Failure("unknown step %s" % kind)


# Steps that change the layout inside the session; after any of them the desk
# hands focus back to the main tab, since opening a tab focuses it.
LAYOUT_KINDS = {"workspace", "firstmate", "firstmate-resume", "bridge", "factory", "bridge-revive", "factory-revive",
                "page-revive", "factory-tab", "tab"}


def fill(layout: Dict[str, Any], home: str, kinds: Optional[set] = None) -> Tuple[List[Dict[str, Any]], List[str]]:
    """Take every missing step of <layout> (only those whose step_kind is in <kinds>), one at a time.

    Returns the steps taken and the notes to report.
    """
    herdr = Herdr()
    done: List[Dict[str, Any]] = []
    taken = set()
    notes: List[str] = []
    kept: List[str] = []
    # One step at a time, reading the desk again after each, so every step
    # acts on what is really there. A step is never taken twice in one run:
    # one that still shows as missing afterwards is reported, not repeated.
    pending: List[Dict[str, Any]] = []
    starting_until: Optional[float] = None
    taken_count = 0
    restarted = replaced = False
    while True:
        found = survey(herdr, layout, home)
        found["restarted"] = restarted
        found["replaced"] = replaced
        steps, notes, starting = plan(layout, found, read_sidebar())
        if kinds is not None:
            steps = [item for item in steps if step_kind(item) in kinds]
        pending = [item for item in steps if item["key"] in taken]
        fresh = [item for item in steps if item["key"] not in taken]
        # A shell still running its startup shows no prompt yet, and just
        # after a restart every restored pane starts its shell at once; give
        # the shells the desk would type into or close FM_DESK_WAIT to reach
        # their prompt before leaving them alone. Held steps wait too: views,
        # so nobody can type into such a pane through a view meanwhile, and a
        # factory page restart, so its leftover shells can still be closed.
        if starting:
            starting_until = starting_until or time.time() + wait_limit()
            if time.time() < starting_until:
                fresh = [item for item in fresh if not item.get("held")]
                if not fresh:
                    time.sleep(1)
                    continue
        if not fresh:
            break
        taken_count += 1
        if taken_count > 64:
            raise Failure("the desk did not settle after 64 steps")
        item = fresh[0]
        execute(item, layout, herdr, found, home)
        restarted = restarted or item["kind"] == "start"
        replaced = replaced or item["kind"] == "firstmate-resume"
        taken.add(item["key"])
        done.append(item)
        kept += item.get("kept", [])
        say("  done: %s" % item["text"])
    for item in pending:
        notes.append("asked to %s, but it has not shown up yet" % item["text"])
    if any(item["kind"] in LAYOUT_KINDS for item in done):
        found = survey(herdr, layout, home)
        if found["main"]:
            herdr.call("tab", "focus", found["main"], check=False)
    return done, list(dict.fromkeys(kept + notes))


def cmd_open() -> int:
    home = home_dir()
    layout = load_layout(home)
    done, notes = fill(layout, home)
    keep_repainted(home)
    for note in notes:
        say("  note: %s" % note)
    if done:
        say("The desk is open: %d thing(s) started, everything else was already there." % len(done))
    else:
        say("The desk was already open; nothing changed.")
    return 0


# --------------------------------------------------------------------------
# Reading the running session into a layout file
# --------------------------------------------------------------------------

def factory_tab_records(home: str, socket: str) -> Dict[str, str]:
    """tab id -> factory id, from the tab records bin/fm-factory.py open-tab keeps."""
    records: Dict[str, str] = {}
    folder = os.path.join(home, "state", "factory", "tabs")
    try:
        names = sorted(os.listdir(folder))
    except OSError:
        return records
    for name in names:
        try:
            with open(os.path.join(folder, name), encoding="utf-8") as handle:
                lines = handle.read().split("\n")
        except OSError:
            continue
        if len(lines) >= 2 and lines[0] and lines[1] == socket:
            records[lines[0]] = name
    return records


def cmd_layout(save: bool = False) -> int:
    home = home_dir()
    try:
        current = load_layout(home)
    except Refused:
        current = parse_layout("")
    herdr = Herdr()
    entry = herdr.session_entry()
    if not entry or not entry.get("running"):
        raise Failure("the default Herdr session is not running, so there is no layout to read")
    socket = str(entry.get("socket_path") or "")
    workspaces = result_list(herdr.call("workspace", "list"), "workspaces")
    chosen = next((w for w in workspaces if w.get("label") == current["workspace"]), None)
    if chosen is None:
        chosen = next((w for w in workspaces if w.get("focused")), workspaces[0] if workspaces else None)
    if chosen is None:
        raise Failure("the default Herdr session has no workspace to read")
    wsid = chosen.get("workspace_id")
    tabs = [{"id": t.get("tab_id"), "label": t.get("label") or ""}
            for t in result_list(herdr.call("tab", "list", "--workspace", wsid), "tabs")]
    panes = result_list(herdr.call("pane", "list", "--workspace", wsid), "panes")
    main = main_tab(tabs, current["main"])
    main_label = next((t["label"] for t in tabs if t["id"] == main), "")
    main_panes = [{"label": p.get("label") or "", "cmdlines": [], "pane": p} for p in panes if p.get("tab_id") == main]
    seat = next((p["pane"] for p in main_panes if not is_bridge(p) and not is_factory_pane(p)), None)
    agent = ""
    if seat is not None:
        agent = str(seat.get("agent") or (seat.get("agent_session") or {}).get("agent") or "")
    records = factory_tab_records(home, socket)
    sidebar = read_sidebar()
    lines = ["# The desk `%s` opens (docs/desk.md), read from the running Herdr session." % ME,
             "workspace = %s" % chosen.get("label")]
    if main_label and not main_label.isdigit():
        lines.append("main = %s" % main_label)
    if sidebar is not None:
        lines.append("sidebar = %s" % ("collapsed" if sidebar else "open"))
    if current["terminal"] != "Terminal":
        lines.append("terminal = %s" % current["terminal"])
    if current["firstmate"]:
        lines.append("firstmate = %s" % current["firstmate"])
    else:
        hint = " (it runs %s now)" % agent if agent else ""
        lines.append("# firstmate = firstmate <profile>   the first mate's launch command%s" % hint)
    for tab in tabs:
        if tab["id"] == main:
            continue
        fid = records.get(tab["id"])
        lines.append("tab = %s%s" % (tab["label"], " | factory %s" % fid if fid else ""))
    clients = set(herdr_clients())
    if current["terminal"] == "Ghostty":
        for size in ghostty_views() if clients else []:
            lines.append("view =%s" % (" | %s" % size if size else ""))
    # Off macOS there is no Terminal to ask, so no Terminal view is listed.
    asks_terminal = clients and current["terminal"] == "Terminal" and macos_major() > 0
    listed = osascript(LIST_VIEWS) if asks_terminal else ""
    for row in listed.splitlines():
        parts = row.split("\t")
        if len(parts) < 3:
            continue
        tty = parts[0].replace("/dev/", "")
        if tty in clients:
            size = parts[2].split(".")[0].strip()
            lines.append("view = %s%s" % (parts[1], " | %s" % size if size else ""))
    if not save:
        say("\n".join(lines))
        return 0
    # Written only now, after the reading succeeded, so a failed reading never
    # leaves an empty or partial layout behind.
    path = layout_path(home)
    write_layout(path, "\n".join(lines) + "\n")
    say("The desk layout is saved in %s." % path)
    return 0


def write_layout(path: str, text: str) -> None:
    """Swap <text> in whole at <path>, so no reader sees a partial layout."""
    temp = path + ".desk-tmp"
    try:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(temp, "w", encoding="utf-8") as handle:
            handle.write(text)
        os.replace(temp, path)
    except OSError as error:
        raise Failure("the layout could not be written to %s: %s" % (path, error))


# --------------------------------------------------------------------------
# The `starship` command
# --------------------------------------------------------------------------

def link_command(folder: str, name: str) -> str:
    """Link <folder>/<name> to this script; the line to report. Raises Failure when another one is there."""
    link = os.path.join(folder, name)
    if os.path.islink(link) and os.path.realpath(link) == SCRIPT:
        return "`%s` is already in place (%s)." % (name, link)
    if os.path.lexists(link):
        raise Failure("%s already exists and is something else; it was left as it is" % link)
    other = shutil.which(name)
    if other and os.path.realpath(other) != SCRIPT:
        raise Failure("another `%s` is already on PATH (%s), such as the starship.rs shell prompt; a link at %s "
                      "would hide it or be hidden by it, so nothing was linked" % (name, other, link))
    os.makedirs(folder, exist_ok=True)
    os.symlink(SCRIPT, link)
    return "`%s` is now in place (%s -> %s)." % (name, link, SCRIPT)


def cmd_install_command() -> int:
    folder = os.environ.get("FM_DESK_COMMAND_DIR") or os.path.expanduser("~/.local/bin")
    refused = []
    # Each command is linked on its own, so another `starship` on PATH still
    # leaves `onboard-starship` in place.
    for name in (ME, ONBOARD):
        try:
            say(link_command(folder, name))
        except Failure as error:
            refused.append(str(error))
    if folder not in os.environ.get("PATH", "").split(":"):
        say("  note: %s is not on PATH in this shell" % folder)
    if refused:
        raise Failure("; ".join(refused))
    return 0


# --------------------------------------------------------------------------
# The `onboard-starship` command
# --------------------------------------------------------------------------

def firstmate_command(home: str) -> str:
    """The first mate's launch command, as a new home's setup page gives it."""
    words = "cd %s && " % shlex.quote(ROOT)
    if os.path.realpath(home) != os.path.realpath(ROOT):
        words += "FM_HOME=%s " % shlex.quote(home)
    return words + "bin/fm-primary.sh opus"


def starter_layout(home: str) -> Dict[str, Any]:
    """The desk a new person starts with: the first mate, and one window on it on a Mac."""
    text = "workspace = starship\nfirstmate = %s\n" % firstmate_command(home)
    if macos_major() > 0:
        text += "view =\n"
    return parse_layout(text)


def starter_text(layout: Dict[str, Any]) -> str:
    lines = ["# Your desk, written by `%s`; `%s` opens it (docs/desk.md)." % (ONBOARD, ME),
             "workspace = %s" % layout["workspace"], "firstmate = %s" % layout["firstmate"]]
    lines += ["view =" for _ in layout["views"]]
    return "\n".join(lines) + "\n"


# Every desk step onboarding takes before the web page opens; the Terminal
# window comes after it, so that window, where Claude Code asks its first
# questions, ends up in front.
ONBOARD_DESK_KINDS = {"sidebar", "start", "workspace", "firstmate", "plugin:bridge", "bridge",
                      "bridge-revive", "plugin:factory", "factory", "factory-revive"}


def step_kind(item: Dict[str, Any]) -> str:
    return "plugin:%s" % item["plugin"] if item["kind"] == "plugin" else item["kind"]


def open_web_page(home: str) -> None:
    """Open this home's plain-language web page (bin/fm-web.sh), unless it is already running."""
    script = os.path.join(bin_dir(), "fm-web.sh")
    env = dict(os.environ, FM_HOME=home)
    if subprocess.run(["bash", script, "status"], env=env, capture_output=True).returncode == 0:
        say("  note: your Starship web page is already running; it was left as it is")
        return
    out = subprocess.run(["bash", script, "open"], env=env, capture_output=True, text=True)
    if out.returncode != 0:
        link = subprocess.run(["bash", script, "open", "--print"], env=env, capture_output=True, text=True)
        if link.returncode == 0 and link.stdout.strip():
            say("  note: no browser opened here; your Starship web page runs on this machine at %s, "
                "an address that opens only on this machine, and its sign-in link expires after two minutes"
                % link.stdout.strip().splitlines()[-1])
            return
        why = (out.stderr.strip() or "no reason given").splitlines()[-1]
        say("  note: your Starship web page did not open (%s); `%s open` opens it later"
            % (why, os.path.join(ROOT, "bin", "fm-web.sh")))
        return
    say("  done: open your Starship web page")


def cmd_onboard() -> int:
    home = home_dir()
    path = layout_path(home)
    if os.path.exists(path):
        say("Your desk is already set up (%s); run `%s` to open it." % (path, ME))
        return 0
    layout = starter_layout(home)
    say("Welcome to Starship. This opens your whole desk: Herdr with your first mate, the bridge strip "
        "across the top and the Factory pane beside it, then your Starship web page%s." % (
            " and a Terminal window on the desk" if macos_major() > 0 else ""))
    notes = fill(layout, home, ONBOARD_DESK_KINDS)[1]
    open_web_page(home)
    notes += fill(layout, home)[1]
    keep_repainted(home)
    for note in dict.fromkeys(notes):
        say("  note: %s" % note)
    write_layout(path, starter_text(layout))
    say("  done: wrote %s" % path)
    if not layout["views"]:
        say("Open another terminal window and type `herdr` to see your first mate.")
    say("The first time, Herdr shows a short welcome; press Enter through it. "
        "Your first mate then leads a short first conversation with you.")
    command = ME
    found = shutil.which(ME)
    if not found or os.path.realpath(found) != SCRIPT:
        command = shlex.quote(os.path.join(ROOT, "bin", "fm-desk.py"))
    say("From now on, run `%s` whenever you sit down; it opens your desk again." % command)
    return 0


def fresh_step(home: str, step: str) -> Tuple[str, str]:
    """One step of bin/fm-primary-handoff.sh fresh: its `<state>: <words>` first line."""
    env = dict(os.environ)
    env["FM_HOME"] = home
    try:
        proc = subprocess.run([os.path.join(bin_dir(), "fm-primary-handoff.sh"), "fresh", step, "--from", "desk"],
                              env=env, capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=60)
    except (OSError, subprocess.SubprocessError) as error:
        raise Failure("a fresh session could not be asked for: %s" % error)
    state, _, words = (proc.stdout.splitlines() or [""])[0].partition(": ")
    if not words:
        raise Failure("a fresh session could not be asked for: %s" % (proc.stderr.strip() or "no answer"))
    return state, words


def cmd_fresh(yes: bool) -> int:
    home = home_dir()
    state, words = fresh_step(home, "check")
    if state != "ready":
        say(words)
        return 3
    if not yes:
        if not sys.stdin.isatty():
            say("A fresh session needs a yes: run `%s fresh` in a terminal, or `%s fresh --yes`." % (ME, ME))
            return 2
        sys.stdout.write("Start a fresh first mate session? It saves what this one learned first, "
                         "and everything under way carries over. [y/N] ")
        sys.stdout.flush()
        if sys.stdin.readline().strip().lower() not in ("y", "yes"):
            say("Nothing started.")
            return 0
    state, words = fresh_step(home, "ask")
    say(words)
    return 0 if state == "asked" else 3


def usage(stream: Any = sys.stderr) -> None:
    lines = __doc__.split("\n")
    start = next(i for i, line in enumerate(lines) if line.startswith("Usage:"))
    end = next(i for i, line in enumerate(lines) if line.startswith("The layout lives"))
    stream.write("\n".join(lines[start:end]).rstrip() + "\n")


def main(argv: List[str]) -> int:
    if os.path.basename(sys.argv[0]) == ONBOARD:
        argv = ["onboard"] + argv
    command = argv[0] if argv else "open"
    try:
        if command in ("-h", "--help", "help"):
            usage(sys.stdout)
            return 0
        if command == "open" and len(argv) <= 1:
            return cmd_open()
        if command == "layout" and argv[1:] in ([], ["--save"]):
            return cmd_layout(save=len(argv) == 2)
        if command == "fresh" and argv[1:] in ([], ["--yes"]):
            return cmd_fresh(yes=len(argv) == 2)
        if command == "install-command" and len(argv) == 1:
            return cmd_install_command()
        if command == "onboard" and len(argv) == 1:
            return cmd_onboard()
        if command == "repaint" and argv[1:] in ([], ["--watch"]):
            return cmd_repaint(watch=len(argv) == 2)
        usage()
        return 2
    except Refused as error:
        print("%s: %s" % (ME, error), file=sys.stderr)
        return 2
    except Failure as error:
        print("%s: %s" % (ME, error), file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        return 130


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
