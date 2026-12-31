#!/usr/bin/env bash
# fm-supervisor-target-lib.sh - the single owner of supervisor-endpoint discovery.
#
# The away-mode daemon (bin/fm-supervise-daemon.sh) must know which pane (or,
# on t3code, which T3 thread) runs firstmate itself, both to inject escalations
# into it and, for the daemon, to validate that target at startup. The script-owned away launcher
# (bin/fm-afk-launch.sh) must resolve the SAME captain pane BEFORE it creates a
# separate, non-visible terminal for the daemon, so it can pass that pane in as
# FM_SUPERVISOR_TARGET (otherwise the daemon, running in its own terminal, would
# auto-discover its OWN pane and inject there instead of into the captain's).
#
# Because both callers need the identical resolution, it lives here once. The
# function names and precedence are unchanged from when this logic lived inline
# in bin/fm-supervise-daemon.sh, so its unit tests (tests/fm-daemon.test.sh)
# keep exercising the same names after the daemon sources this file.

# Default supervisor endpoint target/backend when nothing is configured or detected.
# "firstmate:0" is a tmux session:window name, so the bare fallback (nothing
# configured, nothing detected) assumes tmux - matching the daemon's pre-herdr
# behavior byte-for-byte when run outside both tmux and herdr.
FM_SUPERVISOR_TARGET_DEFAULT="firstmate:0"
FM_SUPERVISOR_BACKEND_DEFAULT="tmux"

# fm_supervisor_in_rex: this process runs directly inside a Rex block.
fm_supervisor_in_rex() {
  [ "${TERM_PROGRAM:-}" = rex ] && [ -n "${REX_BLOCK:-}" ]
}

# fm_supervisor_in_hc: this process carries an hc (herdr-core) terminal's
# marker pair.
fm_supervisor_in_hc() {
  [ -n "${HC_TERMINAL_ID:-}" ] && [ -n "${HC_TERMINAL_SOCKET:-}" ]
}

# fm_supervisor_hc_core_sock: the socket of the core an hc supervisor target's
# <session> names, resolved WITHOUT contacting hc, because any hc call starts a
# missing core. bin/fm-backend.sh's fm_backend_detect_hc_core_sock owns the
# layout (the FM_HC_SOCKET pin first, then hc's own per-session path).
fm_supervisor_hc_core_sock() {  # <session>
  HC_SESSION=$1 fm_backend_detect_hc_core_sock
}

# fm_supervisor_hc_core_live: <target>'s core is accepting connections now. An
# hc supervisor check runs this before any hc call, so a dead captain core
# reads as a gone endpoint instead of being started fresh by the read.
fm_supervisor_hc_core_live() {  # <target>
  local target=$1
  case "$target" in
    *:*) ;;
    *) return 1 ;;
  esac
  fm_backend_unix_sock_live "$(fm_supervisor_hc_core_sock "${target%%:*}")"
}

# fm_supervisor_hc_identity_check: the hc target discover_supervisor_target
# composed from this process's own terminal markers must name the core those
# markers came from. hc terminal addresses (`t7`) are per-core, so
# "${HC_SESSION:-default}:$HC_TERMINAL_ID" names the captain's terminal only
# when HC_TERMINAL_SOCKET is that session's live core socket; otherwise the
# same address on another core is some other terminal. The caller runs it only
# for a marker-composed target: an explicit FM_SUPERVISOR_TARGET is the
# operator's own claim. Prints the reason and returns 1 on a mismatch.
fm_supervisor_hc_identity_check() {  # <target>
  local target=$1 core
  fm_supervisor_in_hc || { printf 'no hc terminal markers to check %s against' "$target"; return 1; }
  core=$(fm_supervisor_hc_core_sock "${target%%:*}")
  if ! fm_backend_unix_sock_live "$HC_TERMINAL_SOCKET"; then
    printf 'the hc terminal core socket %s is not accepting connections' "$HC_TERMINAL_SOCKET"
    return 1
  fi
  if [ ! "$HC_TERMINAL_SOCKET" -ef "$core" ]; then
    printf 'the hc terminal core socket %s is not the core %s that session %s names, so %s would reach another terminal; set HC_SESSION to the session of this terminal or set FM_SUPERVISOR_TARGET' \
      "$HC_TERMINAL_SOCKET" "$core" "${target%%:*}" "$target"
    return 1
  fi
}

# discover_supervisor_target: resolve the endpoint running firstmate. Priority:
#   1. FM_SUPERVISOR_TARGET env (explicit override) - uses the exact tmux target
#      forms owned by bin/fm-backend.sh's fm_backend_target_exists header, a
#      herdr "<session>:<pane-id>" target, or a T3 thread id (paired with
#      discover_supervisor_backend to know which).
#   2. $TMUX_PANE - tmux sets this in every pane's environment; inherited by a
#      process launched from firstmate's own pane.
#   3. $HERDR_ENV=1 + $HERDR_PANE_ID - herdr injects both into every process it
#      manages a pane for; compose the "<session>:<pane-id>" target from
#      $HERDR_SESSION (defaulting to "default", mirroring bin/backends/herdr.sh's
#      fm_backend_herdr_session) and $HERDR_PANE_ID. Checked after $TMUX_PANE so a
#      tmux pane nested inside herdr still resolves to tmux, matching
#      fm_backend_detect's innermost-first rule.
#   4. TERM_PROGRAM=rex + $REX_BLOCK - resolve the block's session on the
#      server and compose the "<session-uuid>:<block-uuid>" target.
#      Checked after tmux and herdr, whose nested panes rewrite TERM_PROGRAM.
#   4c. $HC_TERMINAL_ID + $HC_TERMINAL_SOCKET - the core's own marker pair for
#      a process running inside an hc (herdr-core) terminal, including the
#      Herdr app's terminals; compose the "<session>:<terminal-address>"
#      target bin/backends/hc.sh records in meta's window= (session from
#      $HC_SESSION, defaulting to "default"). Checked after tmux, herdr, and
#      Rex, whose nested surfaces carry their own innermost markers. The
#      daemon proves the composed target names this terminal's own core
#      (fm_supervisor_hc_identity_check) before it trusts it.
#   4d. The live T3 thread running in this home (discover_supervisor_t3code_thread)
#      - T3 puts nothing into the agent's environment, so this is a cwd match
#      over T3's live threads, consulted only when t3code is explicitly
#      selected and a T3 credential is configured.
#   5. FM_SUPERVISOR_TARGET_DEFAULT - legacy tmux fallback (may not resolve if the
#      session is named differently). Returns 1 so the caller can warn.
discover_supervisor_target() {
  local rex_session t3_thread
  if [ -n "${FM_SUPERVISOR_TARGET:-}" ]; then
    printf '%s' "$FM_SUPERVISOR_TARGET"
    return 0
  fi
  if [ -n "${TMUX_PANE:-}" ]; then
    printf '%s' "$TMUX_PANE"
    return 0
  fi
  if [ "${HERDR_ENV:-}" = "1" ] && [ -n "${HERDR_PANE_ID:-}" ]; then
    printf '%s:%s' "${HERDR_SESSION:-default}" "$HERDR_PANE_ID"
    return 0
  fi
  if fm_supervisor_in_rex; then
    fm_backend_source rex || return 1
    rex_session=$(fm_backend_rex_launcher_session) || return 1
    fm_backend_rex_target "$rex_session" "$REX_BLOCK"
    return 0
  fi
  if fm_supervisor_in_hc; then
    printf '%s:%s' "${HC_SESSION:-default}" "$HC_TERMINAL_ID"
    return 0
  fi
  if t3_thread=$(discover_supervisor_t3code_thread); then
    printf '%s' "$t3_thread"
    return 0
  fi
  printf '%s' "$FM_SUPERVISOR_TARGET_DEFAULT"
  return 1
}

# discover_supervisor_t3code_thread: the t3code rule both resolvers share.
# Cheap gate first so a home that never selected t3code makes no T3 call:
# explicit t3code selection (fm_backend_explicit_name) and a T3 credential
# (which carries the server origin) must both be present. Then the adapter's cwd
# match over this home (bin/backends/t3code.sh
# fm_backend_t3code_thread_for_home): exactly one live thread prints its id;
# none or an unreadable server returns 1 silently; more than one returns 2
# after the adapter has named the ids on stderr. Anything but 0 falls through.
discover_supervisor_t3code_thread() {
  command -v fm_backend_source >/dev/null 2>&1 || return 1
  [ "$(fm_backend_explicit_name)" = t3code ] || return 1
  fm_backend_source t3code 2>/dev/null || return 1
  [ -s "$(fm_backend_t3code_token_file)" ] || return 1
  fm_backend_t3code_thread_for_home "${FM_HOME:-.}"
}

# discover_supervisor_backend: resolve the supervisor endpoint's BACKEND, independent
# of the target string so an explicit FM_SUPERVISOR_TARGET override still knows
# which primitives (tmux, herdr, rex, hc, or t3code) to dispatch through. Priority mirrors
# discover_supervisor_target and bin/fm-backend.sh's fm_backend_detect:
#   1. FM_SUPERVISOR_BACKEND env (explicit override).
#   2. $TMUX_PANE set - tmux.
#   3. $HERDR_ENV=1 (with $HERDR_PANE_ID present) - herdr.
#   4. TERM_PROGRAM=rex (with $REX_BLOCK present) - rex.
#   4c. $HC_TERMINAL_ID (with $HC_TERMINAL_SOCKET present) - hc.
#   4d. A live T3 thread in this home - t3code (stderr quiet here; the target
#      resolver reports an ambiguity once).
#   5. FM_SUPERVISOR_BACKEND_DEFAULT (tmux) - matches the target fallback. Returns 1.
discover_supervisor_backend() {
  if [ -n "${FM_SUPERVISOR_BACKEND:-}" ]; then
    printf '%s' "$FM_SUPERVISOR_BACKEND"
    return 0
  fi
  if [ -n "${TMUX_PANE:-}" ]; then
    printf 'tmux'
    return 0
  fi
  if [ "${HERDR_ENV:-}" = "1" ] && [ -n "${HERDR_PANE_ID:-}" ]; then
    printf 'herdr'
    return 0
  fi
  if fm_supervisor_in_rex; then
    printf 'rex'
    return 0
  fi
  if fm_supervisor_in_hc; then
    printf 'hc'
    return 0
  fi
  if discover_supervisor_t3code_thread >/dev/null 2>&1; then
    printf 't3code'
    return 0
  fi
  printf '%s' "$FM_SUPERVISOR_BACKEND_DEFAULT"
  return 1
}

# Optional state/.primary-pane hint for desk sends, never ownership authority.
# The current owner publishes inherited routing keys in private schema-1
# JSON. Reads return the process start identity, then sorted KEY=value lines.
# The caller must still prove that the pane contains the lock holder.
_FM_SUPERVISOR_LIB_DIR=$(dirname "${BASH_SOURCE[0]}")
fm_supervisor_publish_primary_pane() (  # <state-dir>
  local pid
  # shellcheck source=bin/fm-session-lock-lib.sh
  . "$_FM_SUPERVISOR_LIB_DIR/fm-session-lock-lib.sh"
  [ -f "$1/.lock" ] && [ ! -L "$1/.lock" ] || return 1
  pid=$(cat "$1/.lock") || return 1
  fm_session_lock_owned_by_self "$1" || return 1
  _fm_supervisor_primary_pane_record publish "$1" "$pid"
)

fm_supervisor_read_primary_pane() {  # <state-dir> <holder-pid>
  _fm_supervisor_primary_pane_record read "$1" "$2"
}

_fm_supervisor_primary_pane_record() {
  python3 - "$@" <<'PYCODE'
import json, os, re, secrets, stat, subprocess, sys

action, state, pid = sys.argv[1:]
note = ".primary-pane"
tmux = {"TMUX", "TMUX_PANE"}
herdr = {"HERDR_ENV", "HERDR_PANE_ID", "HERDR_SESSION", "HERDR_SOCKET_PATH"}

def require(ok):
    if not ok:
        raise ValueError("invalid primary pane record")

def absolute(path):
    return path.startswith("/") and not path.startswith("//") and os.path.normpath(path) == path

def owned_file(s, private):
    return (stat.S_ISREG(s.st_mode) and s.st_uid == os.getuid() and s.st_nlink == 1
            and not s.st_mode & (0o077 if private else 0o022))

def read_file(name, private=False):
    fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory)
    with os.fdopen(fd, encoding="utf-8") as f:
        require(owned_file(os.fstat(f.fileno()), private))
        data = f.read(8193)
        require(len(data) <= 8192)
        return data

def identity():
    os.kill(int(pid), 0)
    if sys.platform.startswith("linux"):
        with open("/proc/" + pid + "/stat") as f:
            fields = f.read().rsplit(")", 1)[1].split()
        require(fields[0] not in ("Z", "X"))
        return "starttime=" + fields[19]
    start = subprocess.check_output(["ps", "-p", pid, "-o", "lstart="],
                                    env=dict(os.environ, LC_ALL="C", TZ="UTC0"),
                                    text=True).strip()
    require(bool(start) and "\n" not in start)
    return "lstart=" + start

def lock_matches():
    require(read_file(".lock").rstrip("\n") == pid)

def unique_object(pairs):
    obj = {}
    for key, value in pairs:
        require(key not in obj)
        obj[key] = value
    return obj

def validate_route(route):
    require(isinstance(route, dict))
    for value in route.values():
        require(isinstance(value, str) and 0 < len(value) <= 1024 and value.isprintable())
    if set(route) == tmux:
        socket = route["TMUX"]
        require(re.fullmatch(r"/[^,]+,[0-9]+,[0-9]+", socket))
        require(absolute(socket.split(",")[0]) and re.fullmatch(r"%[0-9]+", route["TMUX_PANE"]))
    else:
        require(set(route) <= herdr and route.get("HERDR_ENV") == "1")
        require(re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.:-]*", route.get("HERDR_PANE_ID", "")))
        require(re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.-]*", route.get("HERDR_SESSION", "default")))
        require("HERDR_SOCKET_PATH" not in route or absolute(route["HERDR_SOCKET_PATH"]))

def note_safe_if_present():
    try:
        require(owned_file(os.stat(note, dir_fd=directory, follow_symlinks=False), private=True))
    except FileNotFoundError:
        pass

try:
    require(absolute(state) and re.fullmatch(r"[1-9][0-9]{0,9}", pid))
    directory = os.open(state, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    s = os.fstat(directory)
    require(s.st_uid == os.getuid() and not s.st_mode & 0o022)
    lock_matches()
    start = identity()
    if action == "publish":
        keys = tmux if os.environ.get("TMUX_PANE") else herdr
        route = {key: os.environ[key] for key in keys if os.environ.get(key)}
        validate_route(route)
        note_safe_if_present()
        tmp = ".primary-pane-" + secrets.token_hex(8)
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600, dir_fd=directory)
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                json.dump(dict(schema=1, pid=pid, start=start, route=route), f)
                f.write("\n")
            note_safe_if_present()
            require(identity() == start)
            lock_matches()
            os.replace(tmp, note, src_dir_fd=directory, dst_dir_fd=directory)
        finally:
            try:
                os.unlink(tmp, dir_fd=directory)
            except FileNotFoundError:
                pass
    else:
        require(action == "read")
        record = json.loads(read_file(note, private=True), object_pairs_hook=unique_object)
        require(isinstance(record, dict) and set(record) == {"schema", "pid", "start", "route"})
        require(type(record["schema"]) is int and record["schema"] == 1)
        require(record["pid"] == pid and record["start"] == start)
        validate_route(record["route"])
        require(identity() == start)
        lock_matches()
        print(start)
        for key, value in sorted(record["route"].items()):
            print(key + "=" + value)
except (OSError, ValueError, OverflowError, IndexError, RecursionError, subprocess.SubprocessError):
    sys.exit(1)
PYCODE
}
