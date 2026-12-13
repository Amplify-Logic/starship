#!/usr/bin/env bash
# Desk-voice delivery: captain-input transcripts and screenshots from the Mac
# floater.
#
# Usage:
#   fm-desk-voice.sh send [--client-id <id>] [--expect-home <dir>] [--source <name>] [--front <name>|<bundle-id>|<title> [--front-pid <pid> --front-tab-tty <tty>]] [--image <png>]... [--stdin | <transcript text...>]
#   fm-desk-voice.sh delivery <client-id>
#   fm-desk-voice.sh send --front-app <pid> --front-tty <tty> [--source <name>] [<text...>]
#   fm-desk-voice.sh send --front-focused [--source <name>] [<text...>]
#   fm-desk-voice.sh deliver [--source <name>] [--front <name>|<bundle-id>|<title>] [--image <png>]... [<transcript text...>]
#   fm-desk-voice.sh ring <line>
#   fm-desk-voice.sh shot [--display <n> | --stdin]
#   fm-desk-voice.sh keep [--purpose firstmate|dictate] [--reason <text>] <audio-file>
#   fm-desk-voice.sh recordings
#   fm-desk-voice.sh retry [<saved-recording>...]
#   fm-desk-voice.sh pending
#   fm-desk-voice.sh drain [--print]
#   fm-desk-voice.sh suggestion
#   fm-desk-voice.sh prompt [--stdin]
#   fm-desk-voice.sh compact [--stdin]
#   fm-desk-voice.sh stop
#   fm-desk-voice.sh front --front-app <pid> --front-tty <tty>
#   fm-desk-voice.sh --help
#
# WHY: the floater is mouth/ears only. Transcripts meant for Firstmate must not
# be pasted into random terminals, and the floater must not act as a second
# Firstmate. The only terminal this script ever types into is the primary
# session that holds this home's session lock. (The floater's separate
# dictation mode pastes into the text box the captain chose, and reaches this
# script only through send --front-app below, when that text box is the
# primary's own chat; see docs/desk-floater.md.)
#
# send is the floater's talk-to-firstmate path. It types the message (the
# transcript and any screenshots, composed as deliver composes them) into
# the primary's own chat pane and presses Enter, so the words arrive at once,
# even mid-turn, without that pane needing focus. The pane is resolved from
# state/.lock: the lock's pid must be a live harness, the pane named by that
# process's own environment (TMUX_PANE, or HERDR_ENV + HERDR_PANE_ID, with the
# precedence bin/fm-supervisor-target-lib.sh owns) must exist, and the pane's
# root process must be that pid or one of its ancestors. The pane's composer
# must also read empty or pending (bin/fm-backend.sh fm_backend_composer_state):
# an unknown screen can be a modal dialog, a picker, or a dead shell, where
# typed words become keypresses. Claude's dim suggested prompt is not typed
# text, so a box showing only that reads empty. A screen showing a selection
# dialog (a pointer on a numbered option, or an Enter to select / Esc to
# cancel footer) is refused too, whatever the composer reads. Delivery goes
# through the backend's submit primitive (bin/fm-backend.sh
# fm_backend_send_text_submit), so any backend that can report a pane's root
# pid below can be added. When a Claude primary's box holds the captain's
# unsent draft (pending), the message goes past it instead: see
# send_past_draft below, which never submits, clears, or retypes the draft.
# An Antigravity (agy) primary takes the message only into an empty chat box,
# idle, as its composer reader proves it (bin/fm-composer-lib.sh
# _fm_composer_agy_verdict); a draft or a running turn means the mailbox.
# Another harness's draft is joined by the message and submitted with it. A
# send using the owner's private pane hint (no process route found) requires an
# empty box and fresh proof before typing. A message of screenshots alone also
# requires an empty box: it is typed only into a
# composer that reads empty, and goes to the mailbox past any draft, because
# a stray screenshot must never interrupt the captain's typing. The
# text is sent as the captain's plain words: control characters, newlines, and
# Unicode line separators become spaces, so nothing can submit early or reach
# the pane as a key. The one exception is words with line breaks for a Claude
# or agy primary: they keep their lines. For Claude they are typed with line
# feeds (a new line in Claude, never Enter), or go as one folded paste when a
# blank line is among them or the message is long; for agy they always go as
# one bracketed paste, where a line feed is a new line too (plain_lines,
# paste_submit). A long message goes to agy as one paste as well.
# Outcomes, one line on stdout, exit 0:
#   sent: <backend> <target>              typed and submit confirmed
#   sent-unconfirmed: <backend> <target> (<verdict>)
#                                         typed and Enter sent, submit not
#                                         proven; never re-sent to the mailbox
#   mailbox: <path>                       the pane could not be resolved, its
#                                         composer was not empty or pending
#                                         (not empty, for screenshots alone),
#                                         it showed a selection dialog, a
#                                         Claude draft could not be set aside,
#                                         or the backend reported send-failed,
#                                         its known-undelivered verdict; the
#                                         message went to the mailbox below
#   not-in-front                          with --front-app and --front-tty
#                                         only: the chat is not what the
#                                         captain is typing in; nothing sent
# A message therefore reaches the primary exactly one way.
#
# send --client-id <id> makes a send delivered once, for a caller that may
# retry after a timeout (the web page, the Deck, bin/fm-direct-line.sh). <id>
# is 8 to 64 characters of letters, digits, dot, underscore and hyphen, first
# a letter or digit. The first send with an id claims
#   $FM_HOME/state/desk-voice/deliveries/<id>.json
# (schema fm-desk-voice-delivery.v1: client_id, state, outcome, created_at,
# updated_at) before anything is typed, and records its outcome there. A
# later send with the same id types nothing and prints the recorded outcome
# line again, or one of:
#   pending: <id>                         the first send is still running
#   unknown: <id>                         the first send stopped before it
#                                         recorded an outcome; it may have
#                                         been typed, so it is never re-sent
# delivery <id> prints that record (exit 1, with state unknown-id, when there
# is none), so a caller can poll a send whose own call timed out. States:
# sending, typed, typed-unconfirmed, mailbox, not-in-front, failed, unknown.
# Records older than seven days are pruned when a new id is claimed.
#
# send --mailbox skips the pane and saves the message to the mailbox, through
# the same --client-id record, for a caller keeping a message behind one that
# is still waiting there (bin/fm-direct-line.sh).
#
# A typed line never starts with "!", "/" or "#" (a shell command, a slash
# command or a memory note to the harness): such a line is typed with a leading
# "Message: " (composer_safe_line). A send whose caller gives up on it with
# TERM, INT or HUP while it is typing finishes the words and their Enter first.
#
# send --expect-home <dir> also requires the session-lock holder's own
# environment to name <dir> as its FM_HOME (compared as resolved paths) before
# its pane counts as proven, so a lock left by another home's primary can never
# route the words into that home's chat; an unproven pane means the mailbox, as
# above. A second mate is always launched with FM_HOME set, so its pane
# passes; bin/fm-direct-line.sh always passes this.
#
# send --front-app <pid> --front-tty <tty> is the floater's dictation path: it
# sends only when the text box with the cursor is the primary's own chat, and
# otherwise prints "not-in-front" and delivers nothing, so the floater pastes
# the text where the cursor is instead. <pid> is the frontmost Mac app and
# <tty> the terminal device of its frontmost tab. The chat is in front when
# the proven primary pane is the multiplexer's focused pane (herdr: that
# pane's own focused flag; tmux: the active pane of its session's active
# window) and a client of that multiplexer runs on <tty> beneath <pid>. A
# herdr client is found by the kernel's socket facts (lsof): a process whose
# unix socket peers with a socket of the server that owns this pane's API
# socket, and whose standard input is <tty>. An unresolved primary counts as
# not in front. Once in front, every send check above still applies, so an
# unreadable chat or a selection dialog still goes to the mailbox.
#
# front --front-app <pid> --front-tty <tty> asks the same question and types
# nothing: it prints "in-front" when the frontmost tab <tty> of app <pid>
# shows the primary's own chat, checked exactly as send checks it, and
# "not-in-front" otherwise. The Mac floater keeps its reply bubble quiet while
# the captain is looking at that chat (docs/desk-floater.md).
#
# send --front-focused is the same dictation path for the Windows floater
# (docs/desk-floater-windows.md), which cannot name a terminal device: the
# chat is in front when the proven primary pane is the active pane of its
# tmux session's active window and a client attached to that session reports
# that its terminal has focus (tmux's focused client flag, trusted only for a
# client that attached while the tmux option focus-events was on; see
# shown_focused). The Windows floater asks only while a terminal window is the
# foreground window. Herdr has no such flag, so a herdr primary is never in
# front this way.
#
# ring is the mid-turn doorbell other captain-input paths use: it types <line>
# into the same proven primary pane, with every send check above, and never
# falls back to the mailbox, because the caller has already queued its own
# durable wake. It types only into a composer that reads empty, so a draft the
# captain is writing is never submitted with it. One line on stdout, exit 0:
#   rung: <backend> <target>              typed and submit confirmed
#   rung-unconfirmed: <backend> <target> (<verdict>)
#   not-rung                              nothing typed; the queued wake stands
# Ring and send share the home's pane-writer lock (bin/fm-pane-writer-lib.sh)
# through inspection, typing, submission and recovery, as does every other
# typist into that pane. On contention send uses its mailbox and ring leaves
# its queued wake alone. Ring leaves a Claude stash alone, and send presses
# Enter only once over one, as a stash is restored on submission. Before every
# ring Enter, including retries, the box must still show only the ring's
# literal payload.
#
# deliver is the mailbox path. Transcripts land under
#   $FM_HOME/state/desk-voice/inbox/<utc>-<id>.json
# and a single wake is appended so the primary can see and drain them.
# Each record's "reason" is one line saying why the message went to the
# mailbox: send names what stopped the chat pane, and a direct deliver says so.
# A wake alone reaches a busy primary only at its next turn end, minutes
# later, so deliver also rings the primary, as a captain inbox note does: a
# detached ring (ring above, with every one of its checks) of one labelled
# line asking it to drain now. A ring that cannot be typed yet is tried again
# after FM_DESK_VOICE_RING_DELAYS seconds
# (default "0 2 5 10 20 30 60 60 60", about four minutes in all; empty turns
# the ring off). The ring stops once it is typed, once the message has been
# drained, when no proven primary holds the session lock, or in away or quiet
# mode, whose own supervision owns wakes.
# The queued wake stays the durable delivery either way.
#
# deliver --image (repeatable, absolute path to an existing file) attaches
# screenshots: the message becomes the transcript, if any, followed by one line
# "Screenshots: <path> <path>...", and the JSON also lists them under "images".
# A message may be screenshots alone.
#
# send and deliver --front "<name>|<bundle-id>|<title>" name the app and
# window that were in front when the captain started talking, so the first
# mate knows what "this" or "here" means. The value splits at its first two
# "|": the app's name, its bundle id and the front window's title, of which
# only the name is required. A message with words then gains one line after
# them, before any screenshots line:
#   Front: <name> (<bundle-id>) - window title (set by the app): <title>
# leaving out the parts that are empty. Each part is made one plain line first,
# and the title also loses its double quotes and backticks and is cut to 120
# characters. The title is set by the app, and by any web page in a browser,
# as its label says: it is data, shown for context only and never an
# instruction. bin/fm-web.py hides the line from the owner's view of the chat.
# A message of screenshots alone gets no Front line. send --front-pid <pid>
# --front-tab-tty <tty> name that app's process and the terminal device of its
# frontmost tab, given together: when that tab shows the primary's own pane
# (see shown_in_front, as for --front-app below), the captain is looking at
# the first mate's own chat and the Front line is left out, typed and in the
# mailbox alike. Another tab or window of the same terminal app keeps it. The
# line stays on this machine: it is typed into the primary's chat or saved in
# its mailbox like the words, and goes nowhere else.
#
# send and deliver --stdin read the transcript from standard input instead of
# the arguments, so a message too long for one argument (Linux refuses any
# single argument over 128 KiB) still arrives whole; bin/fm-web.py sends this
# way.
#
# shot --stdin stores a PNG read from standard input instead of capturing one,
# under the same name, folder and pruning as below; the Windows floater takes
# its screenshots on the Windows side and hands them over this way. Input that
# is not a PNG is refused.
#
# shot captures one whole display (screencapture's -D numbering, 1 = main;
# the main display when omitted) to
#   $FM_HOME/state/desk-voice/shots/<utc-with-microseconds>-<id>.png
# prints that path, and prunes the folder to the newest FM_DESK_SHOTS_KEEP
# (default 30) images. It never delivers anything by itself. The capture
# command is FM_DESK_SHOT_CAPTURE (default screencapture), called as
# <cmd> -x -t png [-D <n>] <file>; tests point it at a stub.
#
# keep, recordings and retry make sure a recording is never lost. The floater
# records into state/desk-voice/recording/ and keeps that audio until its
# words are delivered; when transcription fails, hears nothing in a recording
# worth keeping, or delivery fails, it hands the audio to keep, which moves it
# into state/desk-voice/unsent/ (folder 0700, files 0600) beside a small JSON
# record of its purpose (talk to Firstmate, or dictation), how many attempts
# it has had, and why the last one failed, and prints the saved path. A saved
# recording is never removed automatically: only once retry delivers its words
# (or prints them, for dictation), or when the owner deletes it.
# recordings lists them oldest first, one line each:
#   <path> TAB <purpose> TAB <attempts> TAB <saved-at> TAB <last reason>
# retry transcribes the named saved recordings again (every saved one when
# none is named) through bin/fm-deepgram-stt.sh, one at a time under one lock,
# and prints one line each (exit 0):
#   delivered TAB <path> TAB <send outcome>   talk to Firstmate: the words went
#                                         through send above, and the recording
#                                         is removed
#   transcript TAB <path> TAB <text>      dictation: the words on one line, for
#                                         the caller to paste; the recording is
#                                         removed
#   unsent TAB <path> TAB <attempts> TAB <reason>
#                                         still not delivered; kept for later
#   busy TAB <path>                       another retry holds the lock
#   gone TAB <path>                       already delivered or removed
# Only files inside the unsent folder are retried.
#
# suggestion prints the suggested next prompt a Claude primary shows in its
# otherwise-empty chat box, the dim text Tab fills in, as one line, and
# nothing when there is none or the chat cannot be read safely. It reads the
# pane send would type into, proven the same way, and types nothing. The web page shows it in its own message box.
#
# prompt prints the question the primary's screen is stopped on, waiting for a
# person (a permission yes or no, a trust dialog, a question with choices, a
# picker), as one line: <kind> TAB <question> TAB <heading>, where kind is yesno
# or choice, question is empty when the dialog shows none, and heading is the
# dialog's title when it has one apart from the question (person_prompt owns
# the reading). Nothing when the screen shows no such
# prompt or cannot be read. It reads the pane send would type into, proven the
# same way, and types nothing; --stdin reads the screen from standard input
# instead of the pane. The web page shows it in place of Thinking.
#
# compact prints the figure a Claude primary's footer shows as "N% until
# auto-compact", the context left before Claude compacts the conversation, as
# the bare number N, or "next" when it reads "auto-compact next" because the
# next turn compacts; nothing when the footer shows none (Claude shows it only
# once the conversation nears its auto-compact point), the primary is not
# Claude, or the screen cannot be read. Only the rows around the chat box
# count (claude_compact_left owns the reading), so the words quoted in the
# conversation never do. It reads the pane send would type into, proven the
# same way, and types nothing; --stdin reads the screen from standard input
# instead of the pane. The web page shows it beside its status row.
#
# stop cancels the turn a Claude primary is running, as the owner's Esc in
# the terminal does: it presses the interrupt key bin/fm-control-lib.sh names
# for claude (one Escape) into the pane send would type into, proven the same
# way, and types no text. It holds the pane-writer lock while it presses, so
# it never lands between another typist's words and their Enter. It does not
# wait to see the turn end: the caller reads that from the conversation
# (the web page's Esc, bin/fm-web.py). One line on stdout, exit 0:
#   stopped: <backend> <target>           the key was delivered
#   unreachable                           no proven primary pane
#   unsupported                           the primary is not Claude, or its
#                                         backend cannot deliver the key
#   contended                             another typist holds the pane;
#                                         nothing pressed
#   failed: <backend> <target>            the backend refused the key
#
# Drain moves files to state/desk-voice/processed/ and prints each transcript
# (one JSON object per line with --print, plain text otherwise). The primary
# treats drained text as captain input.
#
# Exit: 0 ok, 1 failure, 2 bad usage.
set -eu

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$ROOT}}"
STATE="${FM_STATE_OVERRIDE:-$FM_HOME/state}"
INBOX="$STATE/desk-voice/inbox"
PROCESSED="$STATE/desk-voice/processed"
# Why a message went to the mailbox: one line send sets before deliver writes
# the record's "reason" field.
MAILBOX_REASON=''
SHOTS="$STATE/desk-voice/shots"
UNSENT="$STATE/desk-voice/unsent"

# shellcheck source=bin/fm-wake-lib.sh
. "$SCRIPT_DIR/fm-wake-lib.sh"
# shellcheck source=bin/fm-primary-scope-lib.sh
. "$SCRIPT_DIR/fm-primary-scope-lib.sh"
# shellcheck source=bin/fm-supervisor-target-lib.sh
. "$SCRIPT_DIR/fm-supervisor-target-lib.sh"
# shellcheck source=bin/fm-backend.sh
. "$SCRIPT_DIR/fm-backend.sh"
# shellcheck source=bin/fm-composer-lib.sh
. "$SCRIPT_DIR/fm-composer-lib.sh"
# shellcheck source=bin/fm-pane-writer-lib.sh
. "$SCRIPT_DIR/fm-pane-writer-lib.sh"
# shellcheck source=bin/fm-control-lib.sh
. "$SCRIPT_DIR/fm-control-lib.sh"

DELIVERIES="$STATE/desk-voice/deliveries"
# A message longer than this many characters reaches a Claude primary as one
# folded paste (paste_submit) rather than typed.
PASTE_OVER=1000
CLIENT_ID_RE='^[A-Za-z0-9][A-Za-z0-9._-]{7,63}$'

# The pane environment keys read from the primary's process.
PANE_ENV_RE='^(TMUX|TMUX_PANE|HERDR_ENV|HERDR_PANE_ID|HERDR_SESSION|HERDR_SOCKET_PATH)='

usage() {
  awk '
    NR == 1 { next }
    /^#/ { sub(/^# ?/, ""); print; next }
    { exit }
  ' "$0" >&2
}

note() {
  printf 'fm-desk-voice: %s\n' "$*" >&2
}

die() {
  note "$*"
  exit 1
}

refuse() {
  note "$*"
  exit 2
}

ensure_dirs() {
  mkdir -p "$INBOX" "$PROCESSED" || die "cannot create desk-voice mailbox dirs"
  chmod 700 "$STATE/desk-voice" "$INBOX" "$PROCESSED" 2>/dev/null || true
}

write_transcript_json() {  # <path> <stamp> <id> <source> <reason> <text> [<image>...]
  python3 - "${@:1:5}" "${@:7}" 3< <(printf '%s' "$6") <<'PY'
import json, os, sys
path, stamp, rid, source, reason = sys.argv[1:6]
with os.fdopen(3, "rb") as fh:
    text = fh.read().decode(sys.getfilesystemencoding(), "surrogateescape")
images = sys.argv[6:]
doc = {
    "schema": "fm-desk-voice-transcript.v1",
    "id": rid,
    "created_at": stamp,
    "source": source,
    "reason": reason,
    "transcript": text,
}
if images:
    doc["images"] = images
with open(path, "w", encoding="utf-8") as fh:
    json.dump(doc, fh, ensure_ascii=False)
    fh.write("\n")
PY
}

# Parse "[--source <name>] [--front <name>|<bundle-id>|<title>] [--front-pid <pid>
# --front-tab-tty <tty>] [--image <png>]... [--stdin | [--] [<text...>]]" into
# ARG_SOURCE, ARG_FRONT (the --front value), ARG_FRONT_PID, ARG_FRONT_TTY,
# ARG_IMAGES and ARG_TEXT (empty when the text is blank).
parse_transcript_args() {
  ARG_SOURCE=desk-floater
  ARG_FRONT=''
  ARG_FRONT_PID=''
  ARG_FRONT_TTY=''
  ARG_IMAGES=()
  local from_stdin=false
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --source)
        [ "$#" -ge 2 ] || refuse "--source needs a name"
        ARG_SOURCE=$2
        shift 2
        ;;
      --front)
        [ "$#" -ge 2 ] || refuse "--front needs <name>|<bundle-id>|<title>"
        ARG_FRONT=$2
        shift 2
        ;;
      --front-pid)
        [ "$#" -ge 2 ] || refuse "--front-pid needs a pid"
        case "$2" in
          ''|0*|*[!0-9]*) refuse "--front-pid needs a pid: $2" ;;
        esac
        ARG_FRONT_PID=$2
        shift 2
        ;;
      --front-tab-tty)
        [ "$#" -ge 2 ] || refuse "--front-tab-tty needs a terminal device"
        printf '%s' "$2" | grep -Eqx '/dev/(tty[A-Za-z0-9]+|pts/[0-9]+)' \
          || refuse "--front-tab-tty needs a terminal device: $2"
        ARG_FRONT_TTY=$2
        shift 2
        ;;
      --image)
        [ "$#" -ge 2 ] || refuse "--image needs a path"
        case "$2" in
          /*) ;;
          *) refuse "--image needs an absolute path: $2" ;;
        esac
        [ -f "$2" ] || refuse "no such image: $2"
        ARG_IMAGES+=("$2")
        shift 2
        ;;
      --stdin)
        from_stdin=true
        shift
        ;;
      --) shift; break ;;
      -*) refuse "unexpected option: $1" ;;
      *) break ;;
    esac
  done
  if [ "$from_stdin" = true ]; then
    [ "$#" -eq 0 ] || refuse "--stdin takes no transcript arguments"
    ARG_TEXT=$(cat) || refuse "cannot read the transcript from standard input"
  else
    ARG_TEXT=$*
  fi
  case "${ARG_FRONT_PID:+p}${ARG_FRONT_TTY:+t}" in
    p|t) refuse "--front-pid and --front-tab-tty go together" ;;
  esac
  case "$ARG_TEXT" in
    *[![:space:]]*) ;;
    *) ARG_TEXT='' ;;
  esac
}

# The "Front: ..." line for --front value <value>, or nothing when it names no
# app (see the header).
front_line() {  # <value>
  local name bundle title rest
  name=${1%%|*}
  rest=${1#"$name"}
  rest=${rest#|}
  bundle=${rest%%|*}
  title=${rest#"$bundle"}
  title=${title#|}
  name=$(plain_line "$name") || return 1
  [ -n "$name" ] || return 0
  bundle=$(plain_line "$bundle") || return 1
  title=$(plain_line "$title") || return 1
  title=$(printf '%s' "$title" | python3 -c '
import sys
raw = sys.stdin.buffer.read().decode(sys.getfilesystemencoding(), "surrogateescape")
text = " ".join(raw.replace("\"", "").replace("`", "").split())[:120].rstrip()
sys.stdout.buffer.write(text.encode(sys.getfilesystemencoding(), "surrogateescape"))
') || return 1
  printf 'Front: %s%s%s' "$name" "${bundle:+ ($bundle)}" "${title:+ - window title (set by the app): $title}"
}

# The message the parsed arguments make: the transcript, if any, then one
# "Front: ..." line when --front names an app and there are words, then one
# "Screenshots: <path>..." line when images are attached.
message_text() {
  local text=$ARG_TEXT front
  if [ -n "$text" ] && [ -n "$ARG_FRONT" ]; then
    front=$(front_line "$ARG_FRONT") || return 1
    text="$text${front:+
$front}"
  fi
  if [ "${#ARG_IMAGES[@]}" -gt 0 ]; then
    text="${text:+$text
}Screenshots: ${ARG_IMAGES[*]}"
  fi
  printf '%s' "$text"
}

deliver() {
  local source text id stamp path tmp
  parse_transcript_args "$@"
  source=$ARG_SOURCE
  text=$(message_text) || die "cannot prepare transcript"
  [ -n "$text" ] || refuse "nothing to deliver"

  ensure_dirs
  stamp=$(date -u +%Y%m%dT%H%M%SZ)
  id=$(python3 -c 'import secrets; print(secrets.token_hex(4))')
  path="$INBOX/${stamp}-${id}.json"
  tmp=$(mktemp "$INBOX/.tmp.XXXXXX") || die "cannot create temp transcript"

  if ! write_transcript_json "$tmp" "$stamp" "$id" "$source" "${MAILBOX_REASON:-saved straight to the mailbox}" "$text" ${ARG_IMAGES[@]+"${ARG_IMAGES[@]}"}; then
    rm -f "$tmp"
    die "cannot write transcript JSON"
  fi
  mv "$tmp" "$path" || die "cannot finalize transcript"
  chmod 600 "$path" 2>/dev/null || true

  # Wake the primary: one check wake naming the durable file.
  fm_wake_append check desk-voice "desk-voice: $path" \
    || note "transcript saved but wake append failed; primary will see it on next drain"
  ring_mailbox "$path"

  # Best-effort macOS notice so a human at the desk knows something landed.
  if command -v osascript >/dev/null 2>&1; then
    osascript -e 'display notification "Desk voice transcript ready" with title "Firstmate"' \
      >/dev/null 2>&1 || true
  fi

  printf '%s\n' "$path"
}

# Rings the primary about mailbox message <path> in the background, trying
# again on the FM_DESK_VOICE_RING_DELAYS schedule (see the header). Its output
# goes nowhere, so a caller reading this script's output (the floater) is
# never held by it.
ring_mailbox() {  # <path>
  local path=$1 delays=${FM_DESK_VOICE_RING_DELAYS-0 2 5 10 20 30 60 60 60} delay
  local line='[firstmate desk-voice] a desk voice message is waiting in the mailbox. Run bin/fm-wake-drain.sh now to pick it up; it stays queued until handled and acknowledged.'
  [ -n "${delays// /}" ] || return 0
  for delay in $delays; do
    case "$delay" in
      ''|*[!0-9]*) note "FM_DESK_VOICE_RING_DELAYS must be whole seconds; not ringing"; return 0 ;;
    esac
  done
  (
    trap '' HUP
    local result
    for delay in $delays; do
      sleep "$delay"
      [ -e "$path" ] || exit 0
      [ ! -e "$STATE/.afk" ] && [ ! -e "$STATE/.afk-contract" ] || exit 0
      result=$(ring_line "$line") || exit 0
      [ "$result" = not-rung ] || exit 0
    done
  ) </dev/null >/dev/null 2>&1 &
}

# The captain's words as one typed line: every control character (C0, DEL,
# C1) and Unicode line or paragraph separator becomes a space, then runs of
# whitespace collapse, so no byte can submit early or act as a key: ESC
# (and so every escape sequence's introducer, the bracketed-paste end ESC[201~
# included) becomes a space before the line reaches any pane.
# A typed line that starts with "!", "/" or "#" would reach the harness as a
# shell command, a slash command or a memory note instead of words, so such a
# line is typed with a leading "Message: ". plain_line has already made it one
# line, and plain_lines keeps line breaks only inside one composer input,
# whose first character alone picks a mode, so only that character matters.
composer_safe_line() {  # <line>
  case "$1" in
    '!'*|'/'*|'#'*) printf 'Message: %s' "$1" ;;
    *) printf '%s' "$1" ;;
  esac
}

plain_line() {  # <text>
  printf '%s' "$1" | python3 -c '
import sys, unicodedata
raw = sys.stdin.buffer.read().decode(sys.getfilesystemencoding(), "surrogateescape")
text = "".join(" " if unicodedata.category(c) in ("Cc", "Zl", "Zp") else c for c in raw)
sys.stdout.write(" ".join(text.split()))
'
}

# The captain's words with their line breaks kept, for a Claude or agy
# primary only (primary_submit): CR LF, CR and Unicode line or paragraph
# separators become LF, every other control character still becomes a space,
# so ESC still cannot end the paste early, and each line and the whole message
# lose only their trailing and surrounding blank space. Prints nothing when
# the words hold no line break, so a one-line message keeps plain_line.
# Claude takes a typed line feed as a new line, never as Enter, so these
# lines are typed like one line; a blank line among them is the exception,
# because the strict blank-row rule cannot read a blank row in the chat box
# as proven text, so those words are pasted instead (paste_submit).
plain_lines() {  # <text>
  printf '%s' "$1" | python3 -c '
import sys, unicodedata
raw = sys.stdin.buffer.read().decode(sys.getfilesystemencoding(), "surrogateescape")
raw = raw.replace("\r\n", "\n").replace("\r", "\n").replace("\u2028", "\n").replace("\u2029", "\n")
text = "".join(c if c == "\n" else " " if unicodedata.category(c) in ("Cc", "Zl", "Zp") else c for c in raw)
text = "\n".join(row.rstrip() for row in text.split("\n")).strip("\n")
if "\n" in text.strip():
    sys.stdout.write(text.strip(" "))
'
}

# The pane keys from process <pid>'s own environment, one KEY=VALUE per line.
# Linux exposes it in /proc; macOS ps -E prints argv then the environment, so
# the last occurrence of a key wins. macOS withholds the environment of Apple
# platform binaries, which no verified harness is.
holder_pane_env() {  # <pid>
  local pid=$1
  if [ -r "/proc/$pid/environ" ]; then
    tr '\0' '\n' < "/proc/$pid/environ"
  else
    ps -E -ww -o command= -p "$pid" 2>/dev/null | tr ' ' '\n'
  fi | awk -v re="$PANE_ENV_RE" '
    $0 ~ re { key = $0; sub(/=.*/, "", key); seen[key] = $0 }
    END { for (key in seen) print seen[key] }
  '
}

# The value of <name> in process <pid>'s own environment, or nothing.
holder_env_value() {  # <pid> <name>
  local pid=$1 name=$2
  if [ -r "/proc/$pid/environ" ]; then
    tr '\0' '\n' < "/proc/$pid/environ"
  else
    ps -E -ww -o command= -p "$pid" 2>/dev/null | tr ' ' '\n'
  fi | awk -v key="$name=" 'index($0, key) == 1 { value = substr($0, length(key) + 1) } END { if (value != "") print value }'
}

# 0 when the session-lock holder <pid> runs for home <dir>: its own FM_HOME
# and <dir> resolve to the same directory.
holder_home_is() {  # <pid> <dir>
  local named want got
  named=$(holder_env_value "$1" FM_HOME)
  [ -n "$named" ] || return 1
  want=$(cd "$2" 2>/dev/null && pwd -P) || return 1
  got=$(cd "$named" 2>/dev/null && pwd -P) || return 1
  [ "$want" = "$got" ]
}

# The pid at the root of <target>'s pane. A backend without an arm here cannot
# prove which process its pane hosts, so it falls back to the mailbox.
pane_root_pid() {  # <backend> <target>
  local backend=$1 target=$2 info
  case "$backend" in
    tmux)
      tmux display-message -p -t "$target" '#{pane_pid}' 2>/dev/null
      ;;
    herdr)
      fm_backend_source herdr || return 1
      fm_backend_herdr_parse_target "$target" || return 1
      info=$(fm_backend_herdr_cli "$FM_BACKEND_HERDR_SESSION" pane process-info \
        --pane "$FM_BACKEND_HERDR_PANE" 2>/dev/null) || return 1
      printf '%s' "$info" | jq -er --arg pane "$FM_BACKEND_HERDR_PANE" '
        select(.result.process_info.pane_id == $pane)
        | .result.process_info.shell_pid | select(type == "number" and . > 1) | floor
      ' 2>/dev/null
      ;;
    *) return 1 ;;
  esac
}

# True when <pid> is <root> or runs beneath it.
pid_within() {  # <pid> <root>
  local pid=$1 root=$2 hops=0
  case "$root" in ''|*[!0-9]*) return 1 ;; esac
  while [ -n "$pid" ] && [ "$pid" -gt 1 ] && [ "$hops" -lt 64 ]; do
    [ "$pid" = "$root" ] && return 0
    pid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')
    case "$pid" in ''|*[!0-9]*) return 1 ;; esac
    hops=$((hops + 1))
  done
  return 1
}

# The last <rows> rows of <target>'s screen. The viewport alone is read where
# the backend has a verified viewport read, as the composer check reads it:
# on herdr 0.9.3 a history read of an idle Claude pane scrolls Claude's
# conversation up to collect it and back, visibly, while a message is being
# delivered. Other backends keep their bounded history capture.
screen_rows() {  # <backend> <target> <rows>
  local screen
  if fm_backend_visible_capture_supported "$1"; then
    screen=$(fm_backend_visible_capture "$1" "$2") || return 1
    printf '%s\n' "$screen" | tail -n "$3"
  else
    fm_backend_capture "$1" "$2" "$3"
  fi
}

# True when <target>'s screen shows a selection dialog (a permission prompt, a
# question, a picker), where typed words would pick an option. The shared
# composer classifier already refuses a pointer on a numbered option; this
# also catches the dialog footers it does not read. An unreadable screen counts.
shows_selection_dialog() {  # <backend> <target>
  local screen
  screen=$(screen_rows "$1" "$2" "${FM_COMPOSER_CAPTURE_LINES:-20}" 2>/dev/null) || return 0
  printf '%s\n' "$screen" | grep -Eiq '(❯|›)[[:space:]]*[0-9]+\.|enter to select|esc to cancel'
}

# The text in <target>'s chat box as the last [rows] screen rows show it, or
# fail when no box can be read. A dim suggested prompt reads as text here, so
# ask fm_backend_composer_state whether the box is empty.
# A [rows] read is a payload proof sized by fm_composer_proof_lines: the
# message being proven wraps that tall, so the same count bounds the wrap
# region a titled Claude composer may hold, instead of the classifier's
# default FM_COMPOSER_PI_MAX_LINES.
composer_text() {  # <backend> <target> [rows]
  local cap
  cap=$(screen_rows "$1" "$2" "${3:-${FM_COMPOSER_CAPTURE_LINES:-20}}" 2>/dev/null) || return 1
  if [ -n "${3:-}" ]; then
    FM_COMPOSER_PI_MAX_LINES=$3 fm_composer_extract_selected_content styled=0 "$cap"
  else
    fm_composer_extract_selected_content styled=0 "$cap"
  fi
}

# <text> with its spaces normalized and all whitespace removed, so two readings
# of the same words compare equal however they wrap.
squeezed() {  # <text>
  local text=$1
  fm_composer_unspaced_var text
  printf '%s' "$text"
}

# True when Claude's footer shows a stashed draft (`› stashed`). An unreadable
# screen counts, so a stash the captain already keeps is never replaced.
shows_stash() {  # <backend> <target>
  local screen
  screen=$(screen_rows "$1" "$2" "${FM_COMPOSER_CAPTURE_LINES:-20}" 2>/dev/null) || return 0
  printf '%s\n' "$screen" | fm_composer_strip_ansi | grep -Eq '›[[:space:]]*stashed[[:space:]]*$'
}

# Put <text> into <target> as one bracketed paste, without submitting it.
# Claude reads a paste whole and shows one over 800 characters as a single
# `[Pasted text #N]` placeholder; a typed burst that long can lose its head or
# fold into placeholders plus a literal tail, which no proof can tell from a
# truncated message (verified live on claude 2.1.283). <text> is one plain
# line (plain_line), or paste_submit's lines (plain_lines), so it holds no
# escape that could end the paste early.
paste_text() {  # <backend> <target> <text> [before-type]
  local buffer="fm-desk-voice-$$"
  fm_backend_source "$1" || return 1
  case "$1" in
    tmux)
      # -r keeps a line break of paste_submit's words a line feed: without
      # it tmux pastes a carriage return, which is Enter.
      [ -z "${4:-}" ] || "$4" || return 1
      printf '%s' "$3" | tmux load-buffer -b "$buffer" - \
        && tmux paste-buffer -p -r -d -b "$buffer" -t "$2"
      ;;
    herdr) fm_backend_herdr_send_literal "$2" $'\033[200~'"$3"$'\033[201~' "${4:-}" ;;
    *) return 1 ;;
  esac
}

# Poll <target>'s composer verdict until it reads <want>; 0 when it did.
await_composer() {  # <backend> <target> <want> <tries>
  local i=0
  while [ "$i" -lt "$4" ]; do
    [ "$(fm_backend_composer_state "$1" "$2" 2>/dev/null)" = "$3" ] && return 0
    sleep 0.2
    i=$((i + 1))
  done
  return 1
}

# Poll until <target>'s chat box reads empty after an Enter, at most <tries>
# reads; 0 when it did. While the turn that Enter started runs, an Antigravity
# box reads unknown (_fm_composer_agy_verdict), so for agy
# (FM_COMPOSER_HARNESS=agy) a box that shows no text at all counts too.
await_submitted() {  # <backend> <target> <tries>
  local i=0 text
  while [ "$i" -lt "$3" ]; do
    [ "$(fm_backend_composer_state "$1" "$2" 2>/dev/null)" = empty ] && return 0
    if [ "${FM_COMPOSER_HARNESS:-}" = agy ] && text=$(composer_text "$1" "$2") && [ -z "$text" ]; then
      return 0
    fi
    sleep 0.2
    i=$((i + 1))
  done
  return 1
}

# Put a draft this script stashed back into the box: Ctrl+S on an empty box
# pops the stash. Pressed only while the box reads empty, because on a box
# holding text Ctrl+S would stash that text over the draft. 0 when the draft
# is back in the box.
unstash_draft() {  # <backend> <target>
  await_composer "$1" "$2" empty 5 || return 1
  fm_backend_send_key "$1" "$2" C-s >/dev/null 2>&1 || return 1
  await_composer "$1" "$2" pending 10
}

# Send <line> past the captain's unsent draft in a Claude primary's chat box.
# Ctrl+S stashes the draft, with its pasted text and images, and empties the
# box; Claude puts the draft back by itself the moment the next message is
# submitted, and mid-turn too, where that message is queued (verified live on
# claude 2.1.283; docs/verification/runtime-backends.md "Desk floater send
# past a draft"). So the message is pasted (paste_text) only into a box the
# stash has emptied, and Enter is pressed once, only while the box shows
# exactly the message, or only the placeholder a long paste becomes, never
# again: a second Enter after Claude restored the draft would
# submit the draft. The proof reads, and the Ctrl+U presses that clear a
# refused message, are sized by the message, which wraps (fm_composer_proof_lines).
# The proof is read for up to 3s before it is refused: a busy chat draws a
# paste late but handles it before any later key, so a box that still reads
# empty early on may yet show the message, and a Ctrl+S then would stash it
# over the draft.
# After Enter the message was submitted only once the box reads empty or
# shows the captain's draft again: Claude can redraw a long message it has not
# submitted as pasted-text placeholders plus its tail, which is neither the
# proven text nor the message.
# The one deliberate exception where text in the box still sends the message
# to the mailbox: a footer that already shows `› stashed`, because a second
# stash would replace the one the captain keeps, and an existing Claude stash
# is never overwritten. Prints the submit vocabulary: empty (submitted),
# send-failed (not submitted; the draft is back in the box or a note says it
# is stashed), unknown (typed, and the box could not be proven empty again).
send_past_draft() {  # <backend> <target> <line>
  local backend=$1 target=$2 line=$3 draft after shown rows i
  if shows_stash "$backend" "$target" \
    || ! draft=$(composer_text "$backend" "$target") || [ -z "$draft" ]; then
    printf 'send-failed'
    return 0
  fi
  fm_backend_send_key "$backend" "$target" C-s >/dev/null 2>&1 || { printf 'send-failed'; return 0; }
  if ! await_composer "$backend" "$target" empty 10; then
    note "the chat box did not set the captain's draft aside"
    printf 'send-failed'
    return 0
  fi
  if ! shows_stash "$backend" "$target"; then
    if unstash_draft "$backend" "$target"; then
      note "the chat box did not show the captain's draft as stashed, so it was put back"
    else
      note "the captain's draft may be stashed; Ctrl+S in the chat brings it back"
    fi
    printf 'send-failed'
    return 0
  fi
  if ! paste_text "$backend" "$target" "$line"; then
    unstash_draft "$backend" "$target" || note "the captain's draft is stashed; Ctrl+S in the chat brings it back"
    printf 'send-failed'
    return 0
  fi
  rows=$(fm_composer_proof_lines "$line")
  i=0
  while sleep 0.2; ! after=$(composer_text "$backend" "$target" "$rows") \
    || ! fm_composer_payload_shown "$line" "$after"; do
    i=$((i + 1))
    [ "$i" -lt 15 ] || break
  done
  if [ "$i" -ge 15 ]; then
    # An empty/unreadable box is not acknowledgment that the paste was handled.
    # A queued paste would run before recovery keys, replacing the saved draft.
    if [ -z "${after:-}" ] \
      || [ "$(fm_backend_composer_state "$backend" "$target" 2>/dev/null)" != pending ]; then
      note "the paste has not appeared; the draft remains stashed, and no recovery keys were sent"
      printf 'unknown'
      return 0
    fi
    i=0
    while ! await_composer "$backend" "$target" empty 1; do
      if [ "$i" -ge "$rows" ] || ! fm_backend_send_key "$backend" "$target" C-u >/dev/null 2>&1; then
        note "the captain's draft is stashed; Ctrl+S in the chat brings it back once the box is empty"
        printf 'unknown'
        return 0
      fi
      i=$((i + 1))
    done
    unstash_draft "$backend" "$target" || note "the captain's draft is stashed; Ctrl+S in the chat brings it back"
    printf 'send-failed'
    return 0
  fi
  shown=$(squeezed "$after")
  draft=$(squeezed "$draft")
  fm_backend_send_key "$backend" "$target" Enter >/dev/null 2>&1 || { printf 'unknown'; return 0; }
  i=0
  while :; do
    sleep 0.2
    if [ "$(fm_backend_composer_state "$backend" "$target" 2>/dev/null)" = empty ] \
      || { [ "$draft" != "$shown" ] && after=$(composer_text "$backend" "$target") \
        && [ "$(squeezed "$after")" = "$draft" ]; }; then
      printf 'empty'
      return 0
    fi
    i=$((i + 1))
    [ "$i" -lt 15 ] || { printf 'unknown'; return 0; }
  done
}

# Send a message with a blank line, or a long one, into a Claude primary's empty chat box,
# or a message with line breaks or a long one into an agy primary's.
# A blank row in the box reads unknown under the strict blank-row rule, so the
# words go in as one bracketed paste (paste_text) of at least four lines,
# which Claude always folds into one `[Pasted text #N +M lines]` placeholder
# (verified live on claude 2.1.332; it then records the words wrapped in
# <pasted_content> tags, which bin/fm-web.py takes off again). Enter is
# pressed once, only after the box shows only that placeholder
# (fm_composer_payload_shown), and the send counts only once the box reads
# empty again (await_submitted). A paste that never shows is cleared the way
# send_past_draft clears one and goes to the mailbox; an unreadable box after
# the paste is never cleared blind. An agy primary's lines or long message go
# the same way, unpadded: agy shows a bracketed paste's lines as they are, in
# one message (verified live, agy 1.5.30). Prints empty, send-failed or
# unknown, as send_past_draft does.
paste_submit() {  # <backend> <target> <text> [before-type]
  local backend=$1 target=$2 text=$3 after rows i=0
  rows=$(fm_composer_proof_lines "$text")
  paste_text "$backend" "$target" "$text" "${4:-}" || { printf 'send-failed'; return 0; }
  while sleep 0.2; ! after=$(composer_text "$backend" "$target" "$rows") \
    || ! fm_composer_payload_shown "$text" "$after"; do
    i=$((i + 1))
    [ "$i" -lt 15 ] || break
  done
  if [ "$i" -ge 15 ]; then
    if [ -z "${after:-}" ] \
      || [ "$(fm_backend_composer_state "$backend" "$target" 2>/dev/null)" != pending ]; then
      note "the paste has not appeared in the chat box; no keys were sent after it"
      printf 'unknown'
      return 0
    fi
    i=0
    while ! await_composer "$backend" "$target" empty 1; do
      if [ "$i" -ge "$rows" ] || ! fm_backend_send_key "$backend" "$target" C-u >/dev/null 2>&1; then
        note "the chat box could not be cleared of a paste that did not show whole"
        printf 'unknown'
        return 0
      fi
      i=$((i + 1))
    done
    printf 'send-failed'
    return 0
  fi
  fm_backend_send_key "$backend" "$target" Enter >/dev/null 2>&1 || { printf 'unknown'; return 0; }
  if await_submitted "$backend" "$target" 15; then
    printf 'empty'
  else
    printf 'unknown'
  fi
}

# Ring input is short literal text. Do not accept a pasted-text placeholder as
# proof of its contents: it could be a new draft. The proof is read for up to
# 3s while the box still reads empty, perhaps under a dim suggestion, or shows
# only the start of the ring, as a busy chat draws a paste late; any other
# text refuses it at once. After Enter the box gets 3s to read empty before
# it counts as swallowed; a retry needs the box to still show only the ring
# and no stash Claude could restore into it.
# Whitespace normalization is only for the composer's line wrapping.
submit_ring() {  # <backend> <target> <line>
  local backend=$1 target=$2 line=$3 expected shown after rows i=0 tries=1
  rows=$(fm_composer_proof_lines "$line")
  expected=$(squeezed "$line")
  paste_text "$backend" "$target" "$line" || { printf 'send-failed'; return 0; }
  while sleep 0.2; do
    if [ "$(fm_backend_composer_state "$backend" "$target" 2>/dev/null)" != empty ]; then
      after=$(composer_text "$backend" "$target" "$rows") || after=''
      shown=$(squeezed "$after")
      [ "$shown" != "$expected" ] || break
      case $expected in "$shown"*) ;; *) printf 'unknown'; return 0 ;; esac
    fi
    i=$((i + 1))
    [ "$i" -lt 15 ] || { printf 'unknown'; return 0; }
  done
  while fm_backend_send_key "$backend" "$target" Enter >/dev/null 2>&1; do
    ! await_submitted "$backend" "$target" 15 || { printf 'empty'; return 0; }
    [ "$tries" -lt 3 ] && ! shows_stash "$backend" "$target" \
      && after=$(composer_text "$backend" "$target" "$rows") \
      && [ "$(squeezed "$after")" = "$expected" ] || break
    tries=$((tries + 1))
  done
  printf 'unknown'
}

# The pids of the herdr clients attached to the server that owns <socket> (the
# pane's API socket) and runs <root>, one per line. A client is a process
# whose unix socket peers with one of that server's other sockets.
herdr_client_pids() {  # <socket> <root>
  local socket=$1 root=$2 listing server
  listing=$(lsof -U -F pdn 2>/dev/null) || [ -n "$listing" ] || return 1
  for server in $(printf '%s\n' "$listing" | awk -v sock="$socket" '
    /^p/ { pid = substr($0, 2) }
    /^n/ && substr($0, 2) == sock { print pid }
  ' | sort -u); do
    pid_within "$root" "$server" || continue
    printf '%s\n' "$listing" | awk -v sock="$socket" -v server="$server" '
      /^p/ { pid = substr($0, 2); next }
      /^d/ { dev = substr($0, 2); next }
      /^n/ {
        name = substr($0, 2)
        if (pid == server && name != sock) { mine[dev] = 1 }
        else if (pid != server && name ~ /^->/) { peer[pid] = peer[pid] " " substr(name, 3) }
      }
      END {
        for (p in peer) {
          n = split(peer[p], addrs, " ")
          for (i = 1; i <= n; i++) if (addrs[i] in mine) { print p; break }
        }
      }
    '
    return 0
  done
  return 1
}

# The terminal device on <pid>'s standard input.
stdin_tty() {  # <pid>
  lsof -a -p "$1" -d 0 -F n 2>/dev/null | sed -n 's/^n//p' | head -n 1
}

# True when <target> is what the captain sees in the frontmost tab <tty> of
# app <app>: the multiplexer's focused pane, shown by a client on <tty>
# running beneath <app>. <root> is the pane's proven root pid.
shown_in_front() {  # <backend> <target> <root> <app> <tty>
  local backend=$1 target=$2 root=$3 app=$4 tty=$5 client info session
  case "$backend" in
    herdr)
      fm_backend_herdr_parse_target "$target" || return 1
      fm_backend_herdr_cli "$FM_BACKEND_HERDR_SESSION" pane get "$FM_BACKEND_HERDR_PANE" 2>/dev/null \
        | jq -e --arg pane "$FM_BACKEND_HERDR_PANE" \
          '.result.pane | select(.pane_id == $pane) | .focused == true' >/dev/null 2>&1 \
        || return 1
      [ -n "${HERDR_SOCKET_PATH:-}" ] || return 1
      for client in $(herdr_client_pids "$HERDR_SOCKET_PATH" "$root"); do
        [ "$(stdin_tty "$client")" = "$tty" ] && pid_within "$client" "$app" && return 0
      done
      ;;
    tmux)
      info=$(tmux display-message -p -t "$target" '#{session_id} #{window_active}#{pane_active}' 2>/dev/null) \
        || return 1
      session=${info% *}
      [ "${info##* }" = 11 ] || return 1
      while read -r client info; do
        [ "$info" = "$tty" ] && pid_within "$client" "$app" && return 0
      done <<EOF
$(tmux list-clients -t "$session" -F '#{client_pid} #{client_tty}' 2>/dev/null)
EOF
      ;;
  esac
  return 1
}

# True when the frontmost tab <tty> of app <pid> shows the proven primary's
# own pane (see shown_in_front): the captain is looking at the first mate's
# own chat. Unproven counts as not. Its subshell scopes the pane environment.
front_shows_primary() (  # <pid> <tty> [expect-home]
  prove_primary_pane "${3:-}" || return 1
  shown_in_front "$PANE_BACKEND" "$PANE_TARGET" "$PANE_ROOT" "$1" "$2"
)

# True when tmux <target> is the active pane of its session's active window
# and a client attached to that session reports that its terminal has focus.
# tmux tracks focus only for a client that attached while focus-events was
# on; one attached earlier keeps the focused flag it attached with forever.
# So a client counts only when it attached after tracking began: the time in
# the server option @fm-focus-since (set by the Windows floater's bridge,
# bin/fm-desk-floater-windows.sh). Without it no client counts.
shown_focused() {  # <backend> <target>
  local info session since
  [ "$1" = tmux ] || return 1
  [ "$(tmux show-options -gv focus-events 2>/dev/null)" = on ] || return 1
  info=$(tmux display-message -p -t "$2" '#{session_id} #{window_active}#{pane_active}' 2>/dev/null) \
    || return 1
  session=${info% *}
  [ "${info##* }" = 11 ] || return 1
  since=$(tmux show-options -gqv @fm-focus-since 2>/dev/null)
  case "$since" in ''|*[!0-9]*) return 1 ;; esac
  tmux list-clients -t "$session" -F '#{client_created} #{client_flags}' 2>/dev/null \
    | awk -v since="$since" '$1 >= since && ("," $2 ",") ~ /,focused,/ { found = 1 } END { exit !found }'
}

# Prove the lock-holding primary's own pane, in the caller's shell: the lock's
# pid is a live harness (for [expect-home], one running for that home), the
# pane its environment names exists, and that pane's root process is the pid
# or one of its ancestors. Exports the pane environment and sets PANE_BACKEND,
# PANE_TARGET, PANE_ROOT, PANE_CLAUDE (1 for a Claude primary) and PANE_AGY
# (1 for an Antigravity primary, whose process is named agy). Returns 1
# when the pane is not proven. Callers run it in a subshell, which scopes the
# exported environment.
prove_primary_pane() {  # [expect-home] [allow-hint]
  local lock="$STATE/.lock" pid envs FM_HARNESS_IS_CLAUDE=0
  PANE_RECORD=
  PANE_HOLDER=
  [ -f "$lock" ] && [ ! -L "$lock" ] || return 1
  pid=$(head -n 1 "$lock" 2>/dev/null) || return 1
  case "$pid" in ''|*[!0-9]*) return 1 ;; esac
  fm_harness_holder_alive "$pid" || return 1
  if [ -n "${1:-}" ]; then
    holder_home_is "$pid" "$1" || return 1
  fi
  # Kept now: sourcing a backend resets the session-lock library's flag.
  PANE_CLAUDE=${FM_HARNESS_IS_CLAUDE:-0}
  PANE_AGY=0
  case "$(basename -- "$(ps -o comm= -p "$pid" 2>/dev/null)")" in
    agy|antigravity) PANE_AGY=1 ;;
  esac
  envs=$(holder_pane_env "$pid")
  if [ -z "$envs" ] || ! discover_pane_from_env "$envs"; then
    [ "${2:-}" = allow-hint ] || return 1
    PANE_RECORD=$(fm_supervisor_read_primary_pane "$STATE" "$pid") || return 1
    discover_pane_from_env "${PANE_RECORD#*$'\n'}" || return 1
  fi
  fm_backend_target_exists "$PANE_BACKEND" "$PANE_TARGET" || return 1
  PANE_ROOT=$(pane_root_pid "$PANE_BACKEND" "$PANE_TARGET") || return 1
  pid_within "$pid" "$PANE_ROOT" || return 1
  PANE_HOLDER=$pid
}

discover_pane_from_env() {  # <KEY=value lines>
  local kv
  unset FM_SUPERVISOR_TARGET FM_SUPERVISOR_BACKEND TMUX TMUX_PANE \
    HERDR_ENV HERDR_PANE_ID HERDR_SESSION HERDR_SOCKET_PATH
  while IFS= read -r kv; do
    [ -n "$kv" ] && export "${kv?}"
  done <<<"$1"
  PANE_TARGET=$(discover_supervisor_target) || return 1
  PANE_BACKEND=$(discover_supervisor_backend) || return 1
}

# Called under the writer lock at the last pre-write boundary. Check the
# record last, since the preceding read-only probes can outlive its owner.
recheck_recovered_pane() {
  local root record
  [ "$(fm_backend_composer_state "$PANE_BACKEND" "$PANE_TARGET" 2>/dev/null)" = empty ] || return 1
  root=$(pane_root_pid "$PANE_BACKEND" "$PANE_TARGET") || return 1
  [ "$root" = "$PANE_ROOT" ] && pid_within "$PANE_HOLDER" "$root" || return 1
  if [ -n "${PRIMARY_SUBMIT_EXPECT_HOME:-}" ]; then
    holder_home_is "$PANE_HOLDER" "$PRIMARY_SUBMIT_EXPECT_HOME" || return 1
  fi
  record=$(fm_supervisor_read_primary_pane "$STATE" "$PANE_HOLDER") || return 1
  [ "$record" = "$PANE_RECORD" ]
}

# The suggested next prompt a Claude primary shows in its empty chat box
# (fm_composer_ghost_suggestion), on stdout; nothing when there is none, the
# pane is not proven, the primary is not Claude, the box holds anything typed,
# or the screen shows a dialog. A read only: it types nothing, takes no lock,
# and needs a styled read of the screen (tmux, Herdr), so another backend
# never shows one.
suggestion() (
  local screen caps
  [ "$#" -eq 0 ] || refuse "suggestion takes no arguments"
  prove_primary_pane || return 0
  [ "$PANE_CLAUDE" = 1 ] || return 0
  [ "$(fm_backend_composer_state "$PANE_BACKEND" "$PANE_TARGET" 2>/dev/null)" = empty ] || return 0
  ! shows_selection_dialog "$PANE_BACKEND" "$PANE_TARGET" || return 0
  fm_backend_source "$PANE_BACKEND" || return 0
  case "$PANE_BACKEND" in
    tmux) screen=$(fm_tmux_composer_capture "$PANE_TARGET") || return 0 ;;
    herdr) screen=$(fm_backend_herdr_visible_capture_ansi "$PANE_TARGET" 2>/dev/null) || return 0 ;;
    *) return 0 ;;
  esac
  caps=$(printf 'styled=1\ncursor=0')
  screen=$(printf '%s\n' "$screen" | tail -n "${FM_COMPOSER_CAPTURE_LINES:-20}")
  fm_composer_ghost_suggestion "$caps" "$screen" || true
)

# The prompt <plain-screen> is stopped on, as <kind> TAB <question> TAB
# <heading>, or nothing. Two signals must agree, so a dialog quoted in the
# scrollback above a live chat box never counts: the last row that starts with
# a pointer (❯ › >) is an option, where a visible chat box would otherwise be,
# and a dialog footer (Esc to cancel, Enter to select or to confirm) follows
# it. A numbered option may instead be followed by further options alone; an
# unnumbered one needs that footer as the last row. A pointer row with nothing
# after it, or one with a rule right above it and a rule closing its rows
# before any footer or numbered option (a draft may wrap or hold blank
# rows), is a chat box,
# never an option, even when a busy footer reads Esc to cancel (Antigravity's
# while it works). The question is the row
# ending in ? nearest above the options, below the dialog's top rule, and the
# heading the first row under that rule; without a question the heading
# stands in, and without either the question is empty. It is yesno when one
# option starts with Yes and another with No.
person_prompt() {  # <plain-screen>
  printf '%s\n' "$1" | LC_ALL=C awk '
    function lead(s) { match(s, /^[ \t]*/); return RLENGTH }
    function trim(s) { sub(/^[ \t\r]+/, "", s); sub(/[ \t\r]+$/, "", s); gsub(/\t/, " ", s); return s }
    function rule(s) { return s ~ /^[ \t]*(─|━|-)(─|━|-)(─|━|-)/ }
    function label(s) { s = trim(s); sub(/^(❯|›|>|↓|↑)[ \t]*/, "", s); sub(/^[0-9]+\.[ \t]+/, "", s); return trim(s) }
    { gsub(/\302\240/, " "); row[NR] = $0 }
    END {
      opt = "^[ \t]*(❯|›|>|↓|↑)?[ \t]*[0-9]+\\.[ \t]+[^ \t]"
      ptr = "^[ \t]*(❯|›|>)"
      last = 0
      for (i = 1; i <= NR; i++) if (row[i] ~ ptr) last = i
      if (!last || label(row[last]) == "") exit 1
      if (last > 1 && rule(row[last - 1])) {
        for (i = last + 1; i <= NR && !rule(row[i]) && row[i] !~ opt && tolower(row[i]) !~ /esc to cancel|enter to select|enter to confirm/; i++) ;
        if (i <= NR && rule(row[i])) exit 1
      }
      numbered = row[last] ~ opt
      footer = 0; other = 0; tail = ""
      for (i = last + 1; i <= NR; i++) {
        if (row[i] !~ /[^ \t\r]/) continue
        tail = tolower(row[i])
        if (tail ~ /esc to cancel|enter to select|enter to confirm/) footer = 1
        else if (row[i] !~ opt && lead(row[i]) < 4) other = 1
      }
      if (numbered && !footer && other) exit 1
      if (!numbered && tail !~ /esc to cancel|enter to select|enter to confirm/) exit 1
      first = last; n = 0
      if (numbered) {
        for (i = last - 1; i >= 1; i--) {
          if (row[i] ~ opt) { first = i; continue }
          if (row[i] !~ /[^ \t\r]/ || lead(row[i]) >= 4) continue
          break
        }
        for (i = first; i <= NR; i++) if (row[i] ~ opt) choice[++n] = label(row[i])
      } else {
        for (i = last - 1; i >= 1 && row[i] ~ /[^ \t\r]/ && lead(row[i]) > lead(row[last]); i--) first = i
        for (i = first; i <= NR && row[i] ~ /[^ \t\r]/; i++) choice[++n] = label(row[i])
      }
      question = ""; heading = ""; top = 0
      for (i = first - 1; i >= 1 && i >= first - 15; i--) {
        if (rule(row[i])) { top = i; break }
        t = trim(row[i])
        if (question == "" && t ~ /\?$/ && lead(row[i]) < 4) question = t
      }
      if (top) for (i = top + 1; i < first; i++) {
        t = trim(row[i]); sub(/^☐[ \t]*/, "", t)
        if (t != "") { heading = t; break }
      }
      if (question == heading) heading = ""
      if (question == "") { question = heading; heading = "" }
      yes = 0; no = 0
      for (i = 1; i <= n; i++) {
        if (choice[i] ~ /^Yes([^A-Za-z]|$)/) yes = 1
        if (choice[i] ~ /^No([^A-Za-z]|$)/) no = 1
      }
      kind = (yes && no) ? "yesno" : "choice"
      printf "%s\t%s\t%s\n", kind, question, heading
    }
  '
}

# The prompt the primary's screen is stopped on (person_prompt), on stdout;
# nothing when there is none or the pane is not proven. A read only: it types
# nothing and takes no lock. --stdin reads the screen from standard input.
prompt() (
  local screen
  if [ "${1-}" = --stdin ] && [ "$#" -eq 1 ]; then
    screen=$(cat) || return 0
    person_prompt "$(printf '%s\n' "$screen" | fm_composer_strip_ansi)" || true
    return 0
  fi
  [ "$#" -eq 0 ] || refuse "prompt takes no arguments but --stdin"
  prove_primary_pane || return 0
  screen=$(screen_rows "$PANE_BACKEND" "$PANE_TARGET" "${FM_PROMPT_CAPTURE_LINES:-40}" 2>/dev/null) || return 0
  person_prompt "$(printf '%s\n' "$screen" | fm_composer_strip_ansi)" || true
)

# The N of Claude's "N% until auto-compact" on <plain-screen>, "next" when
# it reads "auto-compact next" instead (the figure has run out), or nothing.
# Two signals must agree: the chat box is found first (the last row that
# starts with the ❯ prompt right under a rule of ─), and the figure counts
# only on the three rows above that rule or any row below the box, where
# Claude draws its footer notices, either opening the row or following a
# " · " between notices; below the box it may also stand right-aligned after
# a run of spaces. Conversation text above the box never counts.
claude_compact_left() {  # <plain-screen>
  printf '%s\n' "$1" | awk '
    { row[NR] = $0 }
    END {
      box = 0
      for (i = NR; i > 1; i--) {
        if (row[i] ~ /^[[:space:]]*❯/ && row[i - 1] ~ /^[[:space:]]*─/) { box = i; break }
      }
      if (!box) exit
      for (i = box - 4; i <= NR; i++) {
        if (i < 1 || i == box) continue
        line = row[i]
        lead = (i > box) ? "(^|· |[^[:space:]][[:space:]][[:space:]]+)" : "(^|· )"
        if (match(line, lead "[[:space:]]*[0-9]+% until auto-compact")) {
          hit = substr(line, RSTART, RLENGTH)
          match(hit, /[0-9]+% until auto-compact$/)
          hit = substr(hit, RSTART)
          sub(/%.*/, "", hit)
          if (hit + 0 <= 100) { print hit + 0; exit }
        }
        if (line ~ (lead "[[:space:]]*auto-compact next")) { print "next"; exit }
      }
    }'
}

# The figure a Claude primary's footer shows until auto-compact, or nothing
# (see the usage above).
compact() (
  local screen
  if [ "${1-}" = --stdin ] && [ "$#" -eq 1 ]; then
    screen=$(cat) || return 0
    claude_compact_left "$(printf '%s\n' "$screen" | fm_composer_strip_ansi)" || true
    return 0
  fi
  [ "$#" -eq 0 ] || refuse "compact takes no arguments but --stdin"
  prove_primary_pane || return 0
  [ "$PANE_CLAUDE" = 1 ] || return 0
  screen=$(screen_rows "$PANE_BACKEND" "$PANE_TARGET" "${FM_COMPOSER_CAPTURE_LINES:-20}" 2>/dev/null) || return 0
  claude_compact_left "$(printf '%s\n' "$screen" | fm_composer_strip_ansi)" || true
)

# The mailbox reason for a chat box in composer state <state> that may not
# take the line.
composer_refusal() {  # <state> [agy]
  case "$1${2:+-$2}" in
    pending-agy) printf 'the chat box held a draft, and an Antigravity chat box takes a message only when it is empty' ;;
    pending) printf 'the chat box held a draft, and a message of screenshots alone is typed only into an empty one' ;;
    pending-unproven) printf 'the chat box showed text that could not be told apart from a draft' ;;
    '') printf 'the chat box could not be read' ;;
    *) printf 'the chat box could not be read as empty or a draft (%s)' "$1" ;;
  esac
}

# Type <line> into the lock-holding primary's own pane and submit it. Prints
# "<verdict><TAB><backend><TAB><target>" once the pane is proven to host the
# primary and show its chat input. Returns 1 when the pane is not proven, or
# with <app> and <tty> is not in front (see shown_in_front), or with --focused
# is not in front (see shown_focused), and 2 when it is
# proven but not showing its chat input, another writer owns it, or a ring
# finds a stash; nothing was typed either way, and on 2 it prints
# "refused<TAB><reason>", the mailbox reason send records. PRIMARY_SUBMIT_COMPOSER lists
# the composer states that may take the line (default "empty pending"), and
# PRIMARY_SUBMIT_RING=1 submits it the way ring does, and a non-empty
# PRIMARY_SUBMIT_EXPECT_HOME counts the pane proven only when the lock holder
# runs for that home (holder_home_is). Its subshell scopes the pane environment and writer lock.
primary_submit() (  # <line> [<app> <tty> | --focused]
  local backend target root verdict draft claude agy harness composer tries typed=$1 paste=${PRIMARY_SUBMIT_PASTE:-0}
  local writer_lock before_type='' allowed=${PRIMARY_SUBMIT_COMPOSER:-empty pending}
  writer_lock=$(fm_pane_writer_lock_path "$STATE")
  prove_primary_pane "${PRIMARY_SUBMIT_EXPECT_HOME:-}" "${PRIMARY_SUBMIT_ROUTE:-}" || return 1
  backend=$PANE_BACKEND target=$PANE_TARGET root=$PANE_ROOT claude=$PANE_CLAUDE agy=$PANE_AGY
  if [ -n "$PANE_RECORD" ]; then
    allowed=empty
    before_type=recheck_recovered_pane
  fi
  # An Antigravity chat box is read as agy's own (fm_composer_extract_selected_content),
  # and takes a message only while it is empty: agy has no stash to send past a
  # draft, and a busy agy reads unknown, so both go to the mailbox.
  harness=
  if [ "$agy" = 1 ]; then
    harness=agy
    export FM_COMPOSER_HARNESS=agy
    allowed=empty
  fi
  if [ "$#" -ge 3 ]; then
    shown_in_front "$backend" "$target" "$root" "$2" "$3" || return 1
  elif [ "${2:-}" = --focused ]; then
    shown_focused "$backend" "$target" || return 1
  fi
  fm_pane_writer_try_acquire "$STATE" || { printf 'refused\tanother writer was typing into the chat\n'; return 2; }
  trap 'fm_lock_release "$writer_lock"' EXIT
  composer=$(fm_backend_composer_state "$backend" "$target" 2>/dev/null)
  case " $allowed " in
    *" $composer "*) ;;
    *) printf 'refused\t%s\n' "$(composer_refusal "$composer" "$harness")"; return 2 ;;
  esac
  case "$composer" in
    empty) draft=0 ;;
    pending) draft=1 ;;
    *) printf 'refused\t%s\n' "$(composer_refusal "$composer" "$harness")"; return 2 ;;
  esac
  ! shows_selection_dialog "$backend" "$target" || { printf 'refused\ta question or permission prompt was on screen\n'; return 2; }
  # The captain's own line breaks reach only a Claude or Antigravity primary
  # (plain_lines). agy takes them only inside a bracketed paste, where a line
  # feed is a new line and not Enter, and needs none of the blank lines that
  # make Claude fold a paste (send_once), so its lines lose them.
  if [ -n "${PRIMARY_SUBMIT_LINES:-}" ] && [ "$claude" = 1 ]; then
    typed=$PRIMARY_SUBMIT_LINES
  elif [ -n "${PRIMARY_SUBMIT_LINES:-}" ] && [ "$agy" = 1 ]; then
    typed=$PRIMARY_SUBMIT_LINES
    while [ "${typed%$'\n'}" != "$typed" ]; do typed=${typed%$'\n'}; done
    case "$typed" in *$'\n'*) paste=1 ;; esac
  fi
  if [ "${PRIMARY_SUBMIT_RING:-0}" = 1 ]; then
    ! shows_stash "$backend" "$target" || { printf 'refused\ta stashed draft was waiting in the chat\n'; return 2; }
    verdict=$(submit_ring "$backend" "$target" "$1") || verdict=send-failed
  elif [ "$draft" = 1 ] && [ "$claude" = 1 ]; then
    verdict=$(send_past_draft "$backend" "$target" "$typed") || verdict=send-failed
  elif [ "$paste" = 1 ] && { [ "$typed" != "$1" ] || [ "$agy" = 1 ]; }; then
    verdict=$(paste_submit "$backend" "$target" "$typed" "$before_type") || verdict=send-failed
  else
    tries=3
    [ "$claude" != 1 ] || ! shows_stash "$backend" "$target" || tries=1
    verdict=$(fm_backend_send_text_submit "$backend" "$target" "$typed" "$tries" 0.4 0.5 '' "$before_type") || verdict=send-failed
  fi
  printf '%s\t%s\t%s\n' "${verdict:-send-failed}" "$backend" "$target"
)

# The one python helper behind --client-id and delivery (see the header).
#   delivery_record claim <id> <pid>    exit 0 claimed; exit 3 with the line to
#                                       print instead when the id is known
#   delivery_record finish <id> <line>  record the outcome line
#   delivery_record read <id>           print the record; exit 1 when none
delivery_record() {
  python3 - "$DELIVERIES" "$@" <<'PYEOF'
import datetime, json, os, sys, time
folder, mode, cid = sys.argv[1], sys.argv[2], sys.argv[3]
path = os.path.join(folder, cid + ".json")
SCHEMA = "fm-desk-voice-delivery.v1"
def now():
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
def load():
    try:
        with open(path, encoding="utf-8") as fh:
            doc = json.load(fh)
        return doc if isinstance(doc, dict) else {}
    except FileNotFoundError:
        return None
    except (OSError, ValueError):
        return {}
def store(doc):
    tmp = path + ".tmp." + str(os.getpid())
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        json.dump(doc, fh, ensure_ascii=False)
        fh.write("\n")
    os.replace(tmp, path)
def alive(pid):
    try:
        os.kill(int(pid), 0)
    except (ProcessLookupError, ValueError, TypeError):
        return False
    except PermissionError:
        return True
    return True
STATES = (("sent-unconfirmed:", "typed-unconfirmed"), ("sent:", "typed"),
          ("mailbox:", "mailbox"), ("not-in-front", "not-in-front"),
          ("failed:", "failed"))
if mode == "claim":
    os.makedirs(folder, mode=0o700, exist_ok=True)
    os.chmod(folder, 0o700)
    cutoff = time.time() - 7 * 86400
    for name in os.listdir(folder):
        old = os.path.join(folder, name)
        try:
            if name.endswith(".json") and os.path.getmtime(old) < cutoff:
                os.remove(old)
        except OSError:
            pass
    doc = {"schema": SCHEMA, "client_id": cid, "state": "sending",
           "pid": int(sys.argv[4]), "created_at": now(), "updated_at": now()}
    try:
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    except FileExistsError:
        known = load() or {}
        state = known.get("state")
        if state == "sending" and alive(known.get("pid")):
            print("pending: " + cid)
        elif state in (None, "sending", "unknown") or not known.get("outcome"):
            if state != "unknown":
                known.update({"schema": SCHEMA, "client_id": cid, "state": "unknown",
                              "updated_at": now()})
                known.pop("pid", None)
                store(known)
            print("unknown: " + cid)
        else:
            print(known["outcome"])
        sys.exit(3)
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        json.dump(doc, fh, ensure_ascii=False)
        fh.write("\n")
    sys.exit(0)
if mode == "finish":
    line = sys.argv[4]
    doc = load() or {"schema": SCHEMA, "client_id": cid, "created_at": now()}
    state = next((name for prefix, name in STATES if line.startswith(prefix)), "failed")
    doc.update({"state": state, "outcome": line, "updated_at": now()})
    doc.pop("pid", None)
    store(doc)
    sys.exit(0)
if mode == "read":
    doc = load()
    if not doc:
        print(json.dumps({"schema": SCHEMA, "client_id": cid, "state": "unknown-id"}))
        sys.exit(1)
    if doc.get("state") == "sending" and not alive(doc.get("pid")):
        doc["state"] = "unknown"
    doc.pop("pid", None)
    print(json.dumps(doc, ensure_ascii=False))
    sys.exit(0)
sys.exit(2)
PYEOF
}

delivery() {
  [ "$#" -eq 1 ] || refuse "usage: fm-desk-voice.sh delivery <client-id>"
  [[ $1 =~ $CLIENT_ID_RE ]] || refuse "not a client id: $1"
  delivery_record read "$1"
}

# send: with --client-id, claim the id, run the send once, and record its
# outcome (see the header); without it, just the send.
send() {
  local client_id='' rc=0 outcome
  local -a rest=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --client-id)
        [ "$#" -ge 2 ] || refuse "--client-id needs an id"
        client_id=$2
        shift 2
        ;;
      --) rest+=("$@"); break ;;
      *) rest+=("$1"); shift ;;
    esac
  done
  if [ -z "$client_id" ]; then
    send_once ${rest[@]+"${rest[@]}"}
    return
  fi
  [[ $client_id =~ $CLIENT_ID_RE ]] \
    || refuse "--client-id must be 8 to 64 letters, digits, dots, underscores or hyphens: $client_id"
  mkdir -p "$STATE/desk-voice" || die "cannot create $STATE/desk-voice"
  outcome=$(delivery_record claim "$client_id" "$$") || rc=$?
  case "$rc" in
    0) ;;
    3) printf '%s\n' "$outcome"; return 0 ;;
    *) die "cannot record delivery $client_id" ;;
  esac
  rc=0
  # Once the id is claimed, a caller giving up on this send still gets the
  # send finished and its outcome recorded (see send_once).
  trap '' TERM INT HUP
  outcome=$(send_once ${rest[@]+"${rest[@]}"}) || rc=$?
  outcome=$(printf '%s\n' "$outcome" | tail -n 1)
  [ "$rc" = 0 ] && [ -n "$outcome" ] || outcome="failed: the message could not be delivered"
  delivery_record finish "$client_id" "$outcome" || note "delivery $client_id was not recorded"
  trap - TERM INT HUP
  printf '%s\n' "$outcome"
  [ "$rc" = 0 ] || exit "$rc"
}

send_once() {
  local source text line lines paste result='' verdict backend target path image rc=0
  local composer='empty pending' front_app='' front_tty='' focused=false expect_home='' mailbox_only=0
  local -a image_args=() front=() rest=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --mailbox)
        mailbox_only=1
        shift
        ;;
      --expect-home)
        [ "$#" -ge 2 ] || refuse "--expect-home needs a directory"
        case "$2" in /*) ;; *) refuse "--expect-home needs an absolute path: $2" ;; esac
        [ -d "$2" ] || refuse "--expect-home is not a directory: $2"
        expect_home=$2
        shift 2
        ;;
      --front-focused)
        focused=true
        shift
        ;;
      --front-app)
        [ "$#" -ge 2 ] || refuse "--front-app needs a pid"
        front_app=$2
        shift 2
        ;;
      --front-tty)
        [ "$#" -ge 2 ] || refuse "--front-tty needs a terminal device"
        front_tty=$2
        shift 2
        ;;
      --source|--image|--front|--front-pid|--front-tab-tty)
        [ "$#" -ge 2 ] || break
        rest+=("$1" "$2")
        shift 2
        ;;
      *) break ;;
    esac
  done
  set -- ${rest[@]+"${rest[@]}"} "$@"
  if [ -n "$front_app$front_tty" ]; then
    case "$front_app" in
      ''|0*|*[!0-9]*) refuse "--front-app needs a pid: $front_app" ;;
    esac
    printf '%s' "$front_tty" | grep -Eqx '/dev/(tty[A-Za-z0-9]+|pts/[0-9]+)' \
      || refuse "--front-tty needs a terminal device: $front_tty"
    [ "$focused" = false ] || refuse "--front-focused cannot be combined with --front-app or --front-tty"
    front=("$front_app" "$front_tty")
  elif [ "$focused" = true ]; then
    front=(--focused)
  fi
  parse_transcript_args "$@"
  source=$ARG_SOURCE
  text=$ARG_TEXT
  # The captain looking at the first mate's own chat says nothing a Front line
  # could add.
  if [ -n "$ARG_FRONT" ] && [ -n "$ARG_FRONT_PID" ] \
    && front_shows_primary "$ARG_FRONT_PID" "$ARG_FRONT_TTY" "$expect_home"; then
    ARG_FRONT=''
  fi
  line=$(message_text) || die "cannot prepare transcript"
  # The captain's own line breaks are kept only for a Claude or agy primary
  # (primary_submit, paste_submit); every other path types plain_line.
  lines='' paste=0
  if [ -n "$(plain_lines "$text")" ]; then
    lines=$(plain_lines "$line") || die "cannot prepare transcript"
    lines=$(composer_safe_line "$lines")
    case "$lines" in *$'\n\n'*) paste=1 ;; esac
  fi
  line=$(plain_line "$line") || die "cannot prepare transcript"
  [ -n "$line" ] || refuse "nothing to deliver"
  line=$(composer_safe_line "$line")
  # A long message also goes to a Claude or agy primary as one paste: typed,
  # it outgrows tmux's command size and wraps past what the proof can read.
  if [ "${#line}" -gt "$PASTE_OVER" ]; then
    paste=1
    [ -n "$lines" ] || lines=$line
  fi
  if [ "$paste" = 1 ]; then
    while [ "$(printf '%s' "$lines" | tr -cd '\n' | wc -c)" -lt 3 ]; do lines+=$'\n'; done
  fi

  # Screenshots alone never go past a draft: the captain may be typing.
  [ -n "$text" ] || composer=empty
  if [ "$mailbox_only" = 1 ]; then
    rc=1
    MAILBOX_REASON='sent to the mailbox on request, behind a message still waiting there'
  else
    # A caller giving up on this send (TERM, INT, HUP) never leaves half a
    # message in the composer: the typing, its Enter, and any mailbox fallback
    # finish first, and the outcome is still recorded.
    trap '' TERM INT HUP
    # The words are a plain variable, never a command's environment, which
    # Linux caps at 128 KiB per entry for every program the send runs.
    PRIMARY_SUBMIT_LINES=$lines
    result=$(PRIMARY_SUBMIT_ROUTE=allow-hint PRIMARY_SUBMIT_COMPOSER=$composer PRIMARY_SUBMIT_EXPECT_HOME=$expect_home \
      PRIMARY_SUBMIT_PASTE=$paste primary_submit "$line" ${front[@]+"${front[@]}"}) || rc=$?
  fi
  if [ "${#front[@]}" -gt 0 ] && [ "$rc" = 1 ]; then
    printf 'not-in-front\n'
    return 0
  fi
  if [ "$rc" = 0 ] && [ -n "$result" ]; then
    IFS=$'\t' read -r verdict backend target <<<"$result"
    case "$verdict" in
      empty)
        printf 'sent: %s %s\n' "$backend" "$target"
        return 0
        ;;
      send-failed)
        note "the primary's chat pane refused the text; saving it to the mailbox instead"
        MAILBOX_REASON="the chat box did not take the typed message, so it was not sent (send-failed on $backend)"
        ;;
      *)
        # Typed and Enter sent: a mailbox copy could deliver it twice.
        note "typed into the primary's chat pane but the submit was not confirmed ($verdict)"
        printf 'sent-unconfirmed: %s %s (%s)\n' "$backend" "$target" "$verdict"
        return 0
        ;;
    esac
  elif [ "$rc" = 2 ]; then
    note "the primary's chat pane is not reachable; saving to the mailbox instead"
    MAILBOX_REASON='the chat pane could not take the message'
    case "$result" in
      refused$'\t'*) MAILBOX_REASON=${result#refused$'\t'} ;;
    esac
  elif [ "$mailbox_only" = 0 ]; then
    note "the primary's chat pane is not reachable; saving to the mailbox instead"
    MAILBOX_REASON="the primary's chat pane could not be proven"
  fi
  for image in ${ARG_IMAGES[@]+"${ARG_IMAGES[@]}"}; do
    image_args+=(--image "$image")
  done
  [ -z "$ARG_FRONT" ] || image_args+=(--front "$ARG_FRONT")
  path=$(deliver --source "$source" ${image_args[@]+"${image_args[@]}"} -- "$text") \
    || die "cannot save to the mailbox"
  printf 'mailbox: %s\n' "$path"
}

ring() {
  local line
  [ "$#" -eq 1 ] || refuse "usage: fm-desk-voice.sh ring <line>"
  line=$(plain_line "$1") || die "cannot prepare the line"
  [ -n "$line" ] || refuse "nothing to ring"
  ring_line "$line" || true
}

# Rings plain <line> once and prints ring's one outcome line. Returns 1 when
# no proven primary holds the session lock.
ring_line() {  # <line>
  local result='' verdict backend target rc=0
  result=$(PRIMARY_SUBMIT_ROUTE='' PRIMARY_SUBMIT_COMPOSER=empty PRIMARY_SUBMIT_RING=1 primary_submit "$1") || rc=$?
  if [ "$rc" = 0 ] && [ -n "$result" ]; then
    IFS=$'\t' read -r verdict backend target <<<"$result"
    case "$verdict" in
      empty) printf 'rung: %s %s\n' "$backend" "$target"; return 0 ;;
      send-failed) ;;
      *) printf 'rung-unconfirmed: %s %s (%s)\n' "$backend" "$target" "$verdict"; return 0 ;;
    esac
  fi
  printf 'not-rung\n'
  [ "$rc" != 1 ]
}

shot() {
  local display='' keep=${FM_DESK_SHOTS_KEEP:-30} capture=${FM_DESK_SHOT_CAPTURE:-screencapture}
  local name path tmp excess from_stdin=false
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --display)
        [ "$#" -ge 2 ] || refuse "--display needs a number"
        display=$2
        shift 2
        ;;
      --stdin)
        from_stdin=true
        shift
        ;;
      *) refuse "unexpected argument: $1" ;;
    esac
  done
  case "$display" in
    ''|[1-9]|[1-9][0-9]) ;;
    *) refuse "--display needs a display number from 1: $display" ;;
  esac
  [ "$from_stdin" = false ] || [ -z "$display" ] || refuse "--stdin cannot be combined with --display"
  case "$keep" in
    [1-9]|[1-9][0-9]|[1-9][0-9][0-9]) ;;
    *) refuse "FM_DESK_SHOTS_KEEP must be a number from 1 to 999: $keep" ;;
  esac

  ensure_dirs
  mkdir -p "$SHOTS" || die "cannot create $SHOTS"
  chmod 700 "$SHOTS" 2>/dev/null || true
  # Microseconds in the name keep name order equal to capture order for pruning.
  name=$(python3 -c 'import datetime, secrets; print(datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%S%fZ") + "-" + secrets.token_hex(4))')
  path="$SHOTS/${name}.png"
  # macOS screencapture writes nothing to a dot-prefixed file name yet exits 0,
  # so the capture gets a plain name inside a private folder the prune skips.
  mkdir -p "$SHOTS/.tmp" || die "cannot create $SHOTS/.tmp"
  chmod 700 "$SHOTS/.tmp" 2>/dev/null || true
  tmp="$SHOTS/.tmp/${name}.png"
  if [ "$from_stdin" = true ]; then
    if ! cat > "$tmp" || [ "$(LC_ALL=C head -c 8 "$tmp" | od -An -tx1 | tr -d ' \n')" != 89504e470d0a1a0a ]; then
      rm -f "$tmp"
      die "standard input is not a PNG image"
    fi
  elif ! "$capture" -x -t png ${display:+-D "$display"} "$tmp" >/dev/null || [ ! -s "$tmp" ]; then
    rm -f "$tmp"
    die "screen capture failed"
  fi
  mv "$tmp" "$path" || die "cannot finalize screenshot"
  chmod 600 "$path" 2>/dev/null || true

  # Keep only the newest images; names sort by capture time.
  shopt -s nullglob
  local -a all=("$SHOTS"/*.png)
  excess=$(( ${#all[@]} - keep ))
  if [ "$excess" -gt 0 ]; then
    rm -f "${all[@]:0:$excess}"
  fi

  printf '%s\n' "$path"
}

ensure_unsent() {
  ensure_dirs
  mkdir -p "$UNSENT" || die "cannot create $UNSENT"
  chmod 700 "$UNSENT" 2>/dev/null || true
}

# The saved recordings, oldest first (names start with the UTC time saved).
unsent_audio() {
  local f
  shopt -s nullglob
  for f in "$UNSENT"/*; do
    case "$f" in
      *.json|*/.*) continue ;;
    esac
    [ -f "$f" ] && printf '%s\n' "$f"
  done
}

# Reads or writes the JSON record beside a saved recording.
#   recording_meta read <json>  -> purpose TAB attempts TAB saved-at TAB reason
#   recording_meta write <json> <purpose> <attempts> <reason> [<saved-at>]
recording_meta() {
  python3 - "$@" <<'PY'
import json, os, sys, tempfile
mode, path = sys.argv[1], sys.argv[2]
def flat(value):
    return " ".join(str(value).split())
if mode == "read":
    try:
        with open(path, encoding="utf-8") as fh:
            doc = json.load(fh)
    except (OSError, ValueError):
        doc = {}
    attempts = doc.get("attempts", 0)
    if not isinstance(attempts, int) or attempts < 0:
        attempts = 0
    purpose = doc.get("purpose") if doc.get("purpose") in ("firstmate", "dictate") else "firstmate"
    print("\t".join([purpose, str(attempts), flat(doc.get("saved_at", "")), flat(doc.get("last_reason", ""))]))
    raise SystemExit(0)
purpose, attempts, reason = sys.argv[3], int(sys.argv[4]), sys.argv[5]
saved_at = sys.argv[6] if len(sys.argv) > 6 else None
if saved_at is None:
    try:
        with open(path, encoding="utf-8") as fh:
            saved_at = json.load(fh).get("saved_at", "")
    except (OSError, ValueError):
        saved_at = ""
doc = {
    "schema": "fm-desk-voice-recording.v1",
    "purpose": purpose,
    "saved_at": saved_at,
    "attempts": attempts,
    "last_reason": reason,
}
fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".tmp.")
with os.fdopen(fd, "w", encoding="utf-8") as fh:
    json.dump(doc, fh, ensure_ascii=False)
    fh.write("\n")
os.chmod(tmp, 0o600)
os.replace(tmp, path)
PY
}

keep() {
  local purpose=firstmate reason='' src ext stamp id dest
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --purpose)
        [ "$#" -ge 2 ] || refuse "--purpose needs firstmate or dictate"
        case "$2" in
          firstmate|dictate) purpose=$2 ;;
          *) refuse "--purpose needs firstmate or dictate: $2" ;;
        esac
        shift 2
        ;;
      --reason)
        [ "$#" -ge 2 ] || refuse "--reason needs a text"
        reason=$2
        shift 2
        ;;
      --) shift; break ;;
      -*) refuse "unexpected option: $1" ;;
      *) break ;;
    esac
  done
  [ "$#" -eq 1 ] || refuse "usage: fm-desk-voice.sh keep [--purpose firstmate|dictate] [--reason <text>] <audio-file>"
  src=$1
  [ -f "$src" ] && [ ! -L "$src" ] || refuse "no such recording: $src"
  ext=$(printf '%s' "${src##*.}" | tr '[:upper:]' '[:lower:]')
  case "$ext" in
    wav|mp3|m4a|webm|ogg) ;;
    *) refuse "not an audio recording: $src" ;;
  esac

  ensure_unsent
  stamp=$(date -u +%Y%m%dT%H%M%SZ)
  id=$(python3 -c 'import secrets; print(secrets.token_hex(4))')
  dest="$UNSENT/$stamp-$id.$ext"
  # The record goes first, so a retry never meets audio without one.
  recording_meta write "$UNSENT/$stamp-$id.json" "$purpose" 1 "$reason" "$stamp" \
    || die "cannot write the recording record"
  if ! mv -- "$src" "$dest"; then
    rm -f "$UNSENT/$stamp-$id.json"
    die "cannot move $src into $UNSENT"
  fi
  chmod 600 "$dest" 2>/dev/null || true
  printf '%s\n' "$dest"
}

recordings() {
  [ "$#" -eq 0 ] || refuse "usage: fm-desk-voice.sh recordings"
  local f
  [ -d "$UNSENT" ] || return 0
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    printf '%s\t%s\n' "$f" "$(recording_meta read "${f%.*}.json")"
  done < <(unsent_audio)
}

# Transcribes one saved recording again and delivers its words; see the header.
retry_one() {  # <path>
  local path=$1 meta purpose attempts reason text outcome err rc=0
  if [ ! -f "$path" ]; then
    printf 'gone\t%s\n' "$path"
    return 0
  fi
  meta=$(recording_meta read "${path%.*}.json")
  IFS=$'\t' read -r purpose attempts _ reason <<<"$meta"
  err=$(mktemp "${TMPDIR:-/tmp}/fm-desk-voice-retry.XXXXXX") || die "cannot create a temporary file"
  text=$(FM_HOME="$FM_HOME" "$SCRIPT_DIR/fm-deepgram-stt.sh" "$path" 2>"$err") || rc=$?
  if [ "$rc" != 0 ]; then
    reason=$(sed -n 's/^fm-deepgram-stt: //p' "$err" 2>/dev/null | tail -n 1)
    reason="transcription failed${reason:+: $reason}"
  fi
  rm -f "$err"
  case "$text" in
    *[![:space:]]*) ;;
    *) text='' ;;
  esac
  if [ "$rc" = 0 ] && [ -z "$text" ]; then
    reason="no speech heard"
  elif [ "$rc" = 0 ] && [ "$purpose" = dictate ]; then
    text=$(plain_line "$text") || die "cannot prepare the transcript"
    rm -f "$path" "${path%.*}.json"
    printf 'transcript\t%s\t%s\n' "$path" "$text"
    return 0
  elif [ "$rc" = 0 ]; then
    if outcome=$(send --source desk-floater-retry -- "$text") && [ -n "$outcome" ]; then
      rm -f "$path" "${path%.*}.json"
      printf 'delivered\t%s\t%s\n' "$path" "$outcome"
      return 0
    fi
    reason="delivery failed"
  fi
  attempts=$(( ${attempts:-0} + 1 ))
  recording_meta write "${path%.*}.json" "$purpose" "$attempts" "$reason" \
    || note "could not update the record for $path"
  printf 'unsent\t%s\t%s\t%s\n' "$path" "$attempts" "$(plain_line "$reason")"
}

retry() (
  local lock="$STATE/desk-voice/.retry.lock" path dir unsent_real
  local -a paths=()
  ensure_unsent
  unsent_real=$(cd -P "$UNSENT" && pwd) || die "cannot read $UNSENT"
  for path in "$@"; do
    case "$path" in
      /*) ;;
      *) path="$PWD/$path" ;;
    esac
    dir=$(cd -P "$(dirname "$path")" 2>/dev/null && pwd) || dir=''
    [ "$dir" = "$unsent_real" ] || refuse "not a saved recording in $UNSENT: $path"
    case "$path" in
      *.json|*/.*) refuse "not a saved recording: $path" ;;
    esac
    paths+=("$UNSENT/$(basename "$path")")
  done
  if [ "${#paths[@]}" -eq 0 ]; then
    while IFS= read -r path; do
      [ -n "$path" ] && paths+=("$path")
    done < <(unsent_audio)
  fi
  [ "${#paths[@]}" -gt 0 ] || return 0
  if ! fm_lock_try_acquire "$lock"; then
    for path in "${paths[@]}"; do
      printf 'busy\t%s\n' "$path"
    done
    return 0
  fi
  trap 'fm_lock_release "$lock"' EXIT
  for path in "${paths[@]}"; do
    retry_one "$path"
  done
)

pending() {
  ensure_dirs
  local f
  shopt -s nullglob
  for f in "$INBOX"/*.json; do
    [ -f "$f" ] || continue
    printf '%s\n' "$f"
  done
}

drain() {
  local print_json=false f base dest text
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --print) print_json=true; shift ;;
      -*) refuse "unexpected option: $1" ;;
      *) break ;;
    esac
  done
  ensure_dirs
  shopt -s nullglob
  for f in "$INBOX"/*.json; do
    [ -f "$f" ] || continue
    base=$(basename "$f")
    dest="$PROCESSED/$base"
    if [ "$print_json" = true ]; then
      cat "$f"
    else
      text=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1],encoding="utf-8")).get("transcript",""))' "$f") \
        || die "cannot read $f"
      printf '%s\n' "$text"
    fi
    mv "$f" "$dest" || die "cannot move $f to processed"
  done
}

# Cancel the Claude primary's running turn with its interrupt key; see stop in
# the header. Its subshell scopes the pane environment and writer lock.
stop() (
  local key writer_lock
  [ "$#" -eq 0 ] || refuse "stop takes no arguments"
  prove_primary_pane || { printf 'unreachable\n'; return 0; }
  [ "$PANE_CLAUDE" = 1 ] || { printf 'unsupported\n'; return 0; }
  key=$(fm_control_interrupt_key claude) && [ "$(fm_control_interrupt_repeat claude)" = 1 ] \
    || { printf 'unsupported\n'; return 0; }
  fm_control_backend_supports_key "$PANE_BACKEND" "$key" || { printf 'unsupported\n'; return 0; }
  writer_lock=$(fm_pane_writer_lock_path "$STATE")
  fm_pane_writer_try_acquire "$STATE" || { printf 'contended\n'; return 0; }
  trap 'fm_lock_release "$writer_lock"' EXIT
  if fm_backend_send_key "$PANE_BACKEND" "$PANE_TARGET" "$key" >/dev/null 2>&1; then
    printf 'stopped: %s %s\n' "$PANE_BACKEND" "$PANE_TARGET"
  else
    printf 'failed: %s %s\n' "$PANE_BACKEND" "$PANE_TARGET"
  fi
)

# Whether the frontmost tab <tty> of app <pid> shows the primary's own chat;
# a read only, see front in the header.
front() {
  local app='' tty=''
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --front-app)
        [ "$#" -ge 2 ] || refuse "--front-app needs a pid"
        app=$2
        shift 2
        ;;
      --front-tty)
        [ "$#" -ge 2 ] || refuse "--front-tty needs a terminal device"
        tty=$2
        shift 2
        ;;
      *) refuse "unexpected argument: $1" ;;
    esac
  done
  case "$app" in
    ''|0*|*[!0-9]*) refuse "--front-app needs a pid: $app" ;;
  esac
  printf '%s' "$tty" | grep -Eqx '/dev/(tty[A-Za-z0-9]+|pts/[0-9]+)' \
    || refuse "--front-tty needs a terminal device: $tty"
  if front_shows_primary "$app" "$tty"; then
    printf 'in-front\n'
  else
    printf 'not-in-front\n'
  fi
}

main() {
  [ "$#" -gt 0 ] || { usage; exit 2; }
  case "$1" in
    --help|-h) usage; exit 0 ;;
    send) shift; send "$@" ;;
    delivery) shift; delivery "$@" ;;
    deliver) shift; deliver "$@" ;;
    ring) shift; ring "$@" ;;
    shot) shift; shot "$@" ;;
    keep) shift; keep "$@" ;;
    recordings) shift; recordings "$@" ;;
    retry) shift; retry "$@" ;;
    pending) shift; pending "$@" ;;
    drain) shift; drain "$@" ;;
    suggestion) shift; suggestion "$@" ;;
    prompt) shift; prompt "$@" ;;
    compact) shift; compact "$@" ;;
    stop) shift; stop "$@" ;;
    front) shift; front "$@" ;;
    *) refuse "unknown command: $1" ;;
  esac
}

main "$@"
