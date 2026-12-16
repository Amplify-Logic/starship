# Verification: the agy (Antigravity CLI) full harness adapter

Active empirical facts for firstmate's agy adapter.
The skill tree rooted at [`.agents/skills/harness-adapters/SKILL.md`](../../.agents/skills/harness-adapters/SKILL.md) owns the operating facts through [`references/harness/agy.md`](../../.agents/skills/harness-adapters/references/harness/agy.md); this record owns how they were established and what is still unproven.

## Subject

| Field | Value |
|---|---|
| Version | `agy 1.2.0`; the send-confirmation timing below was re-measured on `agy 1.2.1` (2026-09-12) |
| Verified | 2026-09-10 |
| Binary | `/home/andpod/.local/bin/agy`, an ELF 64-bit Go-compiled single executable |
| Platform | Linux x64 (Arch, kernel 7.2.3) |
| macOS process name | `agy 1.5.20` on macOS arm64 (2026-12-02): `/opt/homebrew/bin/agy` launches a process that `ps -axo pid,comm` reports as `antigravity`; nothing else in this record was re-verified on macOS |
| Backend | Herdr, in an isolated non-`default` lab session (`fm-lab-firstmate-agy-ad-*` via `bin/fm-herdr-lab.sh`); the live `default` session was unchanged throughout |

Every command below ran inside the disposable firstmate task worktree or the named Herdr lab session.
No captain fleet state was touched.

## Detection: ancestry only, no marker

```
$ agy --version
1.2.0
```

A live TUI's `/proc/<pid>/environ` carries no `AGY_*` or `ANTIGRAVITY_*` variable.
It does carry `AGENT=1` and `CLAUDECODE=1`, both inherited from the launching environment, so neither is an agy identity and neither is promoted to a marker.
Herdr's `pane process-info` for the same pane reports the foreground process as `name=agy` with `argv=["agy", ...]`, and `ps -o comm=` reports `agy`.
On macOS, agy 1.5.20 installed through Homebrew runs as a process that `ps -axo pid,comm` reports as `antigravity`.
`bin/fm-harness.sh` matches the anchored process names `agy` and `antigravity`, and the spawn clears `CLAUDECODE`, `PI_CODING_AGENT`, `GROK_AGENT`, and `FM_PI_HARNESS` at the launch boundary.
`tests/fm-agy-harness.test.sh` pins the anchored match, the rejection of unrelated names containing the fragment, and that an inherited `CLAUDECODE` never outranks a real `agy` ancestor once the spawn clears it.

### The antigravity binary name and the sandbox init (2026-11-12, agy 1.5.6 via mise, Linux x64)

A mise install ships the executable as `antigravity-cli/<ver>/antigravity`, with `agy` a symlink to it.
Linux names a process after the file name it was executed by, so the same binary reports a different process name depending on how it was started: `agy` through the symlink, `antigravity` through the real file name.

```
$ ls -l ~/.local/share/mise/installs/antigravity-cli/1.5.6/
agy -> antigravity
antigravity
$ ps -o comm=,args= -p <pid>    # started as .../antigravity-cli/latest/agy
agy             /home/<user>/.local/share/mise/installs/antigravity-cli/latest/agy
$ ps -o comm=,args= -p <pid>    # started as .../antigravity-cli/1.5.6/antigravity
antigravity     /home/<user>/.local/share/mise/installs/antigravity-cli/1.5.6/antigravity
```

The binary's Linux command sandbox re-executes its jail init through `/proc/self/exe` (the binary carries the `exec /proc/self/exe: %v` error string beside its `jail.Linux` configuration), and the kernel names such a process `exe` while argv[0] keeps the antigravity binary path.
`exe` is generic, so that name alone does not identify agy.
One rule, owned by `bin/fm-agy-process-lib.sh` and used by `bin/fm-harness.sh`, `bin/fm-session-lock-lib.sh`, `bin/fm-agent-process-lib.sh`, and `bin/backends/tmux.sh`: process name `agy` or `antigravity` is agy; process name `exe` is agy only when argv[0] has the basename `agy` or sits under a path component named exactly `antigravity-cli`.
A bare `exe` with no argv[0] is never agy.
The session lock does not anchor on an `exe` init while an `agy` or `antigravity` process is its direct parent; it anchors on that parent, the pid it used before `exe` was recognized, and falls back to the init only when no agy parent is visible.
`tests/fm-agy-harness.test.sh` pins these shapes and the rejection of unrelated `exe` and `antigravityd` processes.

### The sandbox init observed live (2026-12-08, agy 1.5.25, Linux x64)

Real agy run with `--sandbox --print`, from a mise-shaped install path containing a space and again through a symlink to `/usr/bin/agy`, executing a tool command that printed its own process chain:

```
45 comm=bash argv0=bash
1  comm=exe  argv0=<tmp>/home/John Doe/.local/share/mise/installs/antigravity-cli/1.5.25/antigravity.<n>.old
```

With `--sandbox`, the tool command runs in a PID namespace whose pid 1 is the jail init: process name `exe`, argv[0] the resolved binary path (`/usr/bin/agy` when started through that symlink), and no `agy` or `antigravity` parent visible from inside.
`bin/fm-harness.sh` run from that command prints `agy`.
Without `--sandbox`, the tool command's ancestor is the `antigravity` process itself and no `exe` init appears.
Whether one init serves a whole session or a single command was not measured.

Known limitation: the session-lock walk from inside a sandboxed command has only the init to anchor on, so it prints the namespace-local pid `1`.
That pid names a different process outside the namespace, so a lock written from inside a sandboxed command would record a pid that host-side readers resolve to the host's init.
The walk-past-`exe` rule above applies only where an agy parent is visible, which this sandbox shape never offers.
The `.<n>.old` suffix is agy's self-update renaming the running binary; the argv[0] still sits under `antigravity-cli`.
This limitation predates the argv[0] rule: in the `/usr/bin/agy` run the walk anchored on pid `1` before the rule existed, and the rule extends the same anchor to an install under a path containing a space, where the walk previously found no harness at all.
Handling a namespace-local anchor differently is not implemented.

## Launch: positional prompt-interactive with auto-submit

```
$ agy --prompt-interactive "Reply with exactly AGY_LIVE_PROBE_OK and nothing else" --model gemini-3.8-flash-low --effort low --dangerously-skip-permissions
```

The brief submitted itself with no extra Enter, the turn ran, and the reply rendered in the pane.
A second launch into the same directory answered a fresh prompt the same way, so the shape is repeatable, not a first-run accident.
The footer rendered `Gemini 3.8 Flash · low`, proving both flags were accepted together.

## Trust dialog: pre-registered before launch, gated on a busy turn as the backstop

A first launch in a fresh worktree shows this dialog:

```
Accessing workspace:

/home/andpod/.treehouse/firstmate-7bab20/1/firstmate/agy-probe-tmp

Do you trust the contents of this project?

Antigravity CLI requires permission to read, edit, and execute files here.

> Yes, I trust this folder
  No, exit
```
`agy --help` (1.2.0) lists no trust flag or pre-registration command, but agy honours a `trustedWorkspaces` entry written to `~/.gemini/antigravity-cli/settings.json` ahead of launch.
Verified under a throwaway `HOME` holding a copy of `~/.gemini` (the real settings file was never written): a folder appended to that array by hand launched `--prompt-interactive` straight into its turn and rendered the reply with no dialog, while an unregistered sibling folder launched the same way parked on the dialog.
agy compares the pane's logical working directory, not its resolved path: a symlinked cwd whose real path alone was registered still parked on the dialog, so `bin/fm-agy-trust.sh` records both the logical path and its resolved form when they differ.
`bin/fm-spawn.sh` runs that helper before launch at the same point it pre-registers claude trust; the helper applies the same structural scope test (a linked worktree of the spawning project, never a primary checkout, a subdirectory, a plain directory, or the home directory), preserves every other key in the store, and writes atomically with a fingerprint check.
A failed registration is a stderr warning rather than a refusal, because agy's dialog preselects the safe answer and the gate below can answer it.
Two supervised Herdr runs in treehouse worktrees completed file-writing turns while the dialog was still unanswered at observation time (worker file and `done:` status line both verified on disk before Enter was ever sent to those panes).
Isolated runs in untrusted `/tmp` directories never reached the workspace until Enter: the turn spun through exploratory tool calls in agy's own scratch directory instead, and only the queued prompt ran after the answer.
One run left unanswered for several minutes wrote its file to agy's scratch directory instead of the workspace once finally answered.
The mechanism behind the difference was not established; path, backend, and latency were all varied across runs without isolating a single cause.
The spawn therefore does not depend on it: after pre-registration, `bin/fm-spawn.sh` runs a post-launch readiness gate (`agy_wait_for_working`) in the rovo/kimi launch-then-confirm shape as the backstop.
It polls the pane capture, answers the dialog with a single Enter the first time the `Do you trust the contents of this project?` text renders, and reports success only once `fm_busy_classify` returns a busy verdict for the pane (Herdr's native `working` status or the pinned `esc to cancel` status row).
Because Herdr's native `working` verdict is known to coexist with an unanswered dialog, the gate is strict about order: a busy verdict counts as ready only when the worktree was pre-registered before launch or the dialog has already been seen and answered; on an unregistered path it keeps polling for the dialog instead of accepting the early busy verdict.
When the brief cannot be confirmed to run within the window (an answered dialog never turns busy, a pre-trusted pane never turns busy, or an unregistered pane never shows the dialog), the spawn fails, records `failed:` in the task status, and closes the endpoint so no orphan worker survives outside task control.
`tests/fm-agy-harness.test.sh` covers the helper's registration and scope refusals against a throwaway store, and drives a fake pane whose dialog decision reads the store the spawn just wrote: the pre-trusted launch with no dialog, a dialog that renders anyway answered exactly once, the premature busy verdict on an unregistered path waiting for the dialog, and both fail-and-close paths.

## Model and effort

```
$ agy models
Fetching available models...
gemini-3.8-flash-high	Gemini 3.8 Flash (High)
gemini-3.8-flash-medium	Gemini 3.8 Flash (Medium)
gemini-3.8-flash-low	Gemini 3.8 Flash (Low)
...
```

`agy --help` documents `--effort` as `low|medium|high` and `--model` as the model for the session.
The bare `gemini-3.8-flash` id from this home's previous config is not listed; only the suffixed `-high`, `-medium`, and `-low` variants are.
`bin/fm-spawn.sh`'s `agy_model_validate` refuses a requested id a reachable `agy models` listing omits, and launches unvalidated with a stderr notice when the listing is unreachable.
The listing is a remote fetch (`Fetching available models...`), so the probe runs with stdin detached under the shared hard bound from `bin/fm-timeout-lib.sh` (15 seconds by default, `FM_AGY_MODELS_TIMEOUT`; a non-positive or non-numeric value clamps back to that default); a stalled fetch or a sign-in prompt is cut off and falls through to the unvalidated launch instead of blocking the spawn before any pane exists.
Print mode (`agy -p "Reply with exactly: AGY_PRINT_PROBE_OK" --model gemini-3.8-flash-low`) returned the exact reply with exit 0 in about 8 seconds, proving the credential path without a pane.

## Busy state: the pinned status row, unknown on absence

Mid-turn the pane rendered the status row and a spinner line at once:

```
⣯  Generating...
└ Tip: When reviewing a file edit, press f to see the full diff.
...
esc to cancel                                                           Gemini 3.8 Flash · low
```

The completed turn showed the reply, then the idle composer:

```
>
──────────────────────────────────────────────────────────────────────────────
? for shortcuts                                                         Gemini 3.8 Flash · low
```

`fm_busy_agy_tail_busy` and the delivery guard in `bin/fm-composer-lib.sh` match the `esc to cancel` token alone: the TUI pins that status row to the bottom of the pane for the whole turn, and the idle row replaces it with `? for shortcuts`.
The `Generating...` spinner word is deliberately not a signal: it is a free-floating output line, so ordinary worker output such as `Generating report...` would otherwise classify an idle worker as busy or acknowledge a submit that did not land.
No busy phase without the status row was observed live; every captured mid-turn frame carried it.
`fm_busy_classify` reports `unknown agy-regex` when the token is absent, because a long turn can scroll the marker out of the captured tail.
The signature is hardcoded with no environment override, so a stray variable can never change worker-state classification.
Herdr's own registry agreed throughout: `agent get` reported `agent_status=working` mid-turn and `idle` after, so on Herdr the native verdict carries busy with no new code.

## Orca startup and busy reads

For agy on Orca, the readiness gate and the busy classifier read the rendered frame.
Orca's accumulated output stream can omit the pinned footer, and a screen request with `source=screen-unavailable` cannot establish readiness or busy state.
On 2026-12-02, a live capture comparison on macOS with Orca 1.4.286 and agy 1.5.22 showed `esc to cancel` on the rendered screen during a busy turn and `? for shortcuts` when idle.
Neither footer was present in the corresponding accumulated output.

```sh
orca terminal read --terminal "$terminal" --screen --json
orca terminal read --terminal "$terminal" --limit 2000 --json
```

The first command returned `result.terminal.source=screen` with the footer in `result.terminal.tail`.
The second returned `result.terminal.source=stream` with no footer and `truncated=false`.
The portable regression runs the real `bin/fm-spawn.sh` with a fake Orca CLI and passes the stream to `fm_busy_classify` as the supervisor does.
It verifies that a footer present only in the rendered frame confirms startup and classifies busy, and that a fallback stream carrying a busy footer is refused by both paths.

```text
$ bash tests/fm-spawn-orca-worktree.test.sh
ok - agy on Orca: spawn and busy classification require a rendered screen
```

## Interrupt and exit

A single `Escape` sent mid-turn through `herdr pane send-keys` cancelled it and printed this row, with the composer back at idle and no repolluted text:

```
  ⎿  Interrupted · What should Antigravity CLI do instead?
```

Sending `/quit` plus Enter exited the process; the pane closed under the `exec` launch, and Herdr reported the pane gone.
`bin/fm-control-lib.sh` records `Escape` once, no clear key, no ack source, and `/quit` for agy.

## Backend liveness: Herdr recognizes agy, tmux names it

```
$ herdr agent get w2:p1 --session fm-lab-firstmate-agy-ad-1599574-8823
{"result":{"agent":{"agent":"agy","agent_status":"idle",...,"agent_session":{"agent":"agy","kind":"id","source":"herdr:antigravity_cli",...}}}}
```

Herdr tracks agy natively (`antigravity-cli` integration, detected as `agent=agy`), so `fm_backend_herdr_pane_agent_state` returns `live` for every registered agy status and no exit-detection hardening was needed.
The tmux adapter classifies the anchored process names `agy` and `antigravity` as `agent` through the shared name vocabulary in `bin/fm-agent-process-lib.sh`, the muse/omp precedent for short bare-word names; `exe` reads as `agent` only with the argv[0] evidence above.
agy is included in the session-lock name vocabulary in `bin/fm-session-lock-lib.sh` (`FM_HARNESS_RE` and `FM_HARNESS_NAMES`), recognizing an agy ancestor process as a verified session-lock holder.

## Composer: read only with agy's identity

agy draws its chat box as a bare `>` row between two full-width `─` rules, a typed draft after the glyph and its wrapped or pasted lines on the rows beneath, then one status row.
That status row reads `? for shortcuts` only while the box is empty and no turn runs; it becomes `esc to cancel` mid-turn and goes blank as soon as anything is typed.
An empty box may show agy's mode hint after the glyph, such as `Auto mode: edits & safe commands auto-approved (shift+tab to cycle)` or `Plan mode: research & plan only (shift+tab to cycle)`, in a grey the ghost strip keeps.
While a background command runs, agy adds a task panel between the box and the status row, closed by a third rule, one `● [12:59:15] sleep 120 running` row per task.
A bracketed paste keeps its line breaks in one message, and a long one shows as `[Pasted text #1 1345 chars]`.
Captured on 2026-12-13 with agy 1.5.30 on Herdr 0.9.5 (`pane read --source visible`, plain and `--format ansi`) and in tmux (`capture-pane -p -e`); the captures, cut below the sign-in banner, are `tests/fixtures/composer-agy/`.

`>` is a shell glyph, so the shared classifier reads it as `unknown` under the dead-shell rule unless the backend's identity probe names agy (Herdr `agent get` reports `agent=agy`; the tmux probe reads the foreground process `agy`).
With that identity `_fm_composer_agy_verdict` in `bin/fm-composer-lib.sh` reads typed text as `pending`, and reads `empty` only when the box holds nothing but the mode hint, the status row is `? for shortcuts`, and the identity status is not working or blocked; Herdr reports `unknown` before agy's first turn, which the status row then decides.
A running turn reads `unknown`.
`tests/fm-composer-lib.test.sh` pins each captured state, and `bin/fm-desk-voice.sh` uses the reader to type the desk floater's and the web page's messages straight into an idle agy first mate (`docs/desk-floater.md`).

```text
$ FM_DESK_VOICE_AGY_LIVE=1 bin/fm-test-run.sh tests/fm-desk-voice-agy-live-e2e.test.sh
ok - desk send: real agy 1.5.30's idle, empty chat box reads empty
ok - desk send: a draft in real agy 1.5.30's chat box sends the message to the mailbox and stays put
ok - desk send: real agy 1.5.30 takes a two-line message as one user turn, both lines kept
```

Steering still confirms delivery: the Herdr submit core leads with the native `idle`-to-`working` transition, which agy performs, and the delivery footer regex covers the tmux path.
agy renders the busy footer late for that confirm loop - about 1.5 s after Enter for a short steer and 4-5 s for a realistic longer brief, measured live on `agy 1.2.1` (2026-09-12) against the shared budget's 3 x 0.4 s - so `bin/fm-send.sh` gives agy typed targets a longer default submit-confirm budget (20 retries, about 8 s at the default cadence); an explicit `FM_SEND_RETRIES` still wins and every other harness keeps the shared 3-retry default.
`tests/fm-send-agy-confirm.test.sh` pins the raised default and `tests/fm-agy-harness.test.sh` pins the Herdr transition path.

## Supervised task: spawn, steer, relaunch, and exit through the new path

A trivial scout ran end to end through `bin/fm-spawn.sh --harness agy` against the same isolated lab session: `spawned agy-e2e1 harness=agy kind=scout` with a treehouse-provisioned worktree, `--model gemini-3.8-flash-low`, and `--effort low` all recorded in task metadata.
The worker wrote its worktree file and appended `done: agy e2e turn complete` to its status file, which lives outside the worktree, proving prompt processing, tool execution, outside-workspace file access, and a new completion event.
Durable steering held: a `bin/fm-send.sh` message landed in the task inbox, the worker appended the steered lines to both files, and its inbox record moved to `handled/`.
Same-copy relaunch held: `bin/fm-control.sh relaunch --note` replaced the worker in place on the identical worktree, model, and effort, the replacement verified both prior lines intact and appended `relaunched: done`.
Exit held: `bin/fm-control.sh exit` stopped the worker, the registry returned `agent_not_found`, and the pane remained a lone shell in the worktree with all work intact.
No automatic quota failover was exercised or claimed; every handoff above was an explicit supervised relaunch.

## Primary and secondmate integration

Primary and persistent secondmate execution is verified through native `.agents/hooks.json` integration.
Session-open digest injection is implemented by `bin/fm-sessionstart-agy.sh` on the `SessionStart` event.
PreToolUse seatbelts enforce execution safety through `bin/fm-arm-pretool-check.sh --agy`, `bin/fm-cd-pretool-check.sh --agy`, and `bin/fm-subagent-pretool-check.sh --agy`.
In primary and secondmate homes, watcher commands are classified by the shared arm-command policy, `cd` commands are denied in favor of absolute paths or `cwd`, and subagent invocations (`invoke_subagent`, `define_subagent`) are denied while inspection tools (`manage_subagents`, `manage_task`) remain permitted.
The PR text check runs there too, through `bin/fm-pr-text-pretool-check.sh --agy` on `run_command`.
On agy 1.5.18 (macOS, 2026-11-28) the run_command payload carried the command in `toolCall.args.CommandLine` with `&` escaped as `\u0026`, beside a top-level `cwd`, and a hook printing `{"decision":"deny","reason":"..."}` stopped the call and handed the model the reason verbatim.
In a scratch first mate home with a one-word list and a fake `gh` answering every repository as public, `agy -p` asked to run `gh pr create --repo example-org/public-demo --title '<listed word> ...' --body x` replied with the check's refusal, and the fake logged only the check's `repo view` read, never the `pr create`; the same request with a clean title ran.
`tests/fm-pr-text-guard.test.sh` pins the registration, the payload translation and the deny shape.
Supervision continuity by default uses synchronous Stop-hook parking via `bin/fm-turnend-guard-agy.sh`, running `bin/fm-watch-arm.sh` (or the supervision host) which waits under the 28800s hook timeout until woken by an incoming event (bounded only when the optional `FM_AGY_PARK_TIMEOUT` is set) and falls back to bounded repair nagging via `bin/fm-turnend-guard.sh --agy`.
Session lock verification recognizes `agy` process ancestry via `bin/fm-session-lock-lib.sh`.

### Stop hook termination reasons (agy 1.5.18, 2026-11-28, macOS arm64)

agy's built-in hook reference (`strings` of the binary) documents the Stop payload's `terminationReason` as the name of the executor's termination enum value without its `EXECUTOR_TERMINATION_REASON_` prefix, with an `error` field present when the turn stopped on an error.
Each value below was observed live with a Stop hook that only recorded its stdin, in a scratch workspace outside every firstmate home, signed in with the host's existing agy configuration.

- Error end: a local CONNECT proxy (`HTTPS_PROXY`) cut and refused `daily-cloudcode-pa.googleapis.com` after the model's first tool call, and agy printed `Error: agent executor error: generating and executing: request failed: Post "https://daily-cloudcode-pa.googleapis.com/v1internal:streamGenerateContent?alt=sse": Forbidden`.
  The Stop hook received `"terminationReason":"ERROR"`, `"executionNum":0`, `"continuationActive":false`, `"fullyIdle":true`, and that message in `"error"`.
  A provider HTTP 404 end (`transport error (NotFound, HTTP 404)`) records the same reason: the conversation's executor record holds `termination_reason` 1, which the binary's enum descriptor maps to `ERROR`.
- A Stop hook answering that error end with `{"decision":"continue","reason":"..."}` re-entered the loop: the next Stop arrived with `"terminationReason":"NO_TOOL_CALL"` and `"executionNum":1`.
- `/compact`: `agy -p "/compact" --conversation <id>` ended with `"terminationReason":"TERMINAL_CUSTOM_HOOK"`.
- Esc: pressing Escape in a tmux session (private socket, `--settings` carrying `trustedWorkspaces` so the stored trust list stayed unchanged) while the turn showed `esc to cancel` printed `Interrupted · What should Antigravity CLI do instead?` and ran no Stop hook.

`tests/fm-agy-primary.test.sh` pins the hook's verdict for each reason, and the live guard below drives the error end through the real hook.

### Owner input while the Stop hook parks (agy 1.5.19, 2026-11-28, macOS arm64)

Observed live with the host's signed-in agy in its interactive TUI on a private tmux session, in scratch workspaces outside every firstmate home.
A Stop hook that only recorded its stdin and slept 180 seconds held a message typed behind it under `"queuedMessages": "send-immediately"`: the composer showed `Sending to agent...` and `Press up to edit queued messages`, the hook received no signal and ran its full 180 seconds, and only then did agy run the message's turn and the next Stop hook.
So Send Immediately does not break the park.
agy's own changelog (`strings` of the binary) says the same: the setting's message "joins the current turn and the agent reads it after its current step".
While held, the message was on disk in two places: an empty `<artifactDirectoryPath>/.system_generated/messages/undelivered/<id>` beside `messages/<id>.json` (`"sender":"user"`), and a line in `~/.gemini/antigravity-cli/history.jsonl` carrying the payload's `conversationId` and a millisecond `timestamp`; on delivery agy removed the `undelivered/` entry, marked the id in `messages/read.json`, and wrote a `USER_EXPLICIT` `USER_INPUT` step to `.system_generated/logs/transcript.jsonl` whose `created_at` has whole seconds.
A message queued with `alt+m` (the opposite of the setting, so `Queue`) reached only the history file, both during the park and when typed during a turn that then ended into the park; slash commands are history lines with `"type":"slash_command"`.
A background command's completion notice landed in `undelivered/` too (`"sender":"<conversationId>/task-<n>"`) and was held the same way; it is not the owner's message, so the park now keeps waiting beside one.
With `bin/fm-turnend-guard-agy.sh` parked on a long-running arm in a scratch first mate home, each of a Send Immediately message, a Queue message typed during the park, and a Queue message typed before the turn ended ended the park with `{}` within about three seconds; agy answered each one, and the following turn end parked again.
In real conversations the transcript step's `content` wraps the prompt's text in a `<USER_REQUEST>` block, the launch prompt has no history line, and the original trial's two queued prompts were delivered as one merged prompt with its own history line, so the hook pairs history prompts with delivered inputs by text, then by time for a text agy rewrote, and treats a prompt older than a delivered one as settled.
The Queue-mode runs above predate the hook's current answer to a history-only signal: it now ends the park with a brief `[owner-input]` `{"decision":"continue"}` instead of `{}`, so that a prompt withdrawn unsent cannot leave an idle first mate with no park. Whether agy delivers a queued prompt into a turn that a Stop hook's continue starts is not yet checked live.

`tests/fm-agy-primary.test.sh` pins the yield against agy-shaped fixtures, and the live guard drives both settings through the real hook on a real watcher.
The output below came from the earlier hook, which answered a Queue-mode signal with `{}`; it does not cover the current `[owner-input]` continue under `queue`, and running `tests/fm-agy-park-input-live-e2e.test.sh` again under `queue` would settle that:

```
FM_AGY_PARK_INPUT_LIVE=1 FM_AGY_LIVE_MODEL=gemini-3.8-flash-low bin/fm-test-run.sh tests/fm-agy-park-input-live-e2e.test.sh
ok - agy park live (1.5.19): under send-immediately the park yields and the message typed behind it is answered
ok - agy park live (1.5.19): under send-immediately the next turn end parks again, so supervision stays armed
ok - agy park live (1.5.19): under queue the park yields and the message typed behind it is answered
ok - agy park live (1.5.19): under queue the next turn end parks again, so supervision stays armed
```

## Plain-language reply check

Verified on 2026-11-28 with agy 1.5.18 on macOS, signed in, in throwaway workspaces only.
agy runs a workspace's `Stop` hooks one after another and waits for each, and a first `Stop` hook that prints `{}` does not cancel a later one's `{"decision":"continue",...}`: a scratch pair of hooks returned `FIRST_OK` and then, after the second hook's continue, `QUOKKA-77`.
At `Stop`, the file named by the payload's `transcriptPath` already holds the turn's final reply as the content of its last `PLANNER_RESPONSE` step.
A `PreInvocation` hook's `{"injectSteps":[{"systemMessage":{"systemMessage":"..."}}]}` reaches the model on the next call, including the call that follows a `Stop` continue, and the interactive chat showed only the model's reply, never the injected text.
`PreInvocation`'s `invocationNum` restarts at 0 for each new user message in one process.
A model name carrying its own level, such as `gemini-4-neon-medium`, refuses `--effort` (`--model gemini-4-neon-medium conflicts with --effort=low`).

The live guard drives one agy process through two turns with `--input-format stream-json`, as an interactive first mate holds one process:

```
FM_AGY_PLAIN_LANGUAGE_LIVE=1 FM_AGY_LIVE_MODEL=gemini-3.8-flash-low bin/fm-test-run.sh tests/fm-agy-plain-language-live-e2e.test.sh
ok - agy plain-language live (1.5.18): the Stop hook reads the final reply from agy's transcript
ok - agy plain-language live (1.5.18): the next model call receives the notice once
FM_AGY_PLAIN_LANGUAGE_LIVE=1 FM_AGY_LIVE_MODEL=gemini-4-neon-medium bin/fm-test-run.sh tests/fm-agy-plain-language-live-e2e.test.sh
ok - agy plain-language live (1.5.18): the Stop hook reads the final reply from agy's transcript
ok - agy plain-language live (1.5.18): the next model call receives the notice once
```

`tests/fm-agy-plain-language.test.sh` pins the logic against agy-shaped fixtures through the tracked `.agents/hooks.json`.

## Web page conversation reading

Verified on 2026-11-28 with agy 1.5.19 on macOS, signed in, in throwaway workspaces only.
Every `PreInvocation` payload carries `conversationId` and `transcriptPath`, the absolute path of `<conversationId>/.system_generated/logs/transcript_full.jsonl` under `~/.gemini/antigravity-cli/brain/`.
Each line of that file is one step, written once it is done: `USER_INPUT` (the owner's words inside `<USER_REQUEST>`, then agy's own metadata), `PLANNER_RESPONSE` (reply `content` and any `tool_calls`, each a `name` and `args` with no id), `GENERIC` (one per tool call, in call order, `ERROR` status or an `error` field on failure), `SYSTEM_MESSAGE`, `CHECKPOINT` (a compaction's summary) and `ERROR_MESSAGE` (a failed model call, its text in `error`).
A command that goes on in the background writes its `GENERIC` step with status `RUNNING`, and that line is never rewritten.
agy drops operational input's U+2063 mark from the transcript, though `lastUserInput` keeps it.
After Esc stops a turn mid-command, agy writes no step for that command.

The live guard runs one command and reads the page's conversation while the agy process still holds the throwaway home's lock:

```
FM_AGY_WEB_TRANSCRIPT_LIVE=1 FM_AGY_LIVE_MODEL=gemini-3.8-flash-low bin/fm-test-run.sh tests/fm-agy-web-transcript-live-e2e.test.sh
ok - agy web transcript live (1.5.19): a model call records the conversation and its transcript
ok - agy web transcript live (1.5.19): the page shows the words, the command with its output, and the reply
FM_AGY_WEB_TRANSCRIPT_LIVE=1 FM_AGY_LIVE_MODEL=gemini-4-neon-medium bin/fm-test-run.sh tests/fm-agy-web-transcript-live-e2e.test.sh
ok - agy web transcript live (1.5.19): a model call records the conversation and its transcript
ok - agy web transcript live (1.5.19): the page shows the words, the command with its output, and the reply
```

`tests/fm-agy-session-hook.test.sh` and `tests/fm-web.test.sh` pin the logic against agy-shaped fixtures.

## Interactive background supervision

On 2026-11-30, `agy --version` printed `1.5.20` on macOS.
In tmux, `agy --dangerously-skip-permissions` ran against a throwaway home opted in with `config/agy-async`, one registered custom check, and an empty fleet.
Running `bin/fm-agy-rewake.sh register` in the registration turn enabled the wake channel, and the CLI returned to the `? for shortcuts` idle footer with the watcher still running.
A new message received a reply in 4 seconds.
A custom-check event woke the conversation, which ran `bin/fm-wake-drain.sh` and its generated acknowledgement before the next background cycle started.
Closing agy stopped the rewaker and its watcher arm.
A separate direct `agy agentapi send-message` probe without the tool-provided credential returned `rpc error: code = Unauthenticated desc = unauthenticated: missing CSRF token`.

Refresh both the default synchronous park and the opt-in interactive background path with this prompt-submitting guard:

```sh
FM_AGY_PRIMARY_LIVE_E2E=1 bin/fm-test-run.sh tests/fm-agy-primary-live-e2e.test.sh
```

When agy requires its signed-in user home, also set `FM_AGY_LIVE_USE_LOGIN_HOME=1`.
The guard supplies workspace trust through session-only settings and runs the Firstmate hooks in temporary project homes.
On macOS with agy 1.5.20, running the guard with that option printed `ok - agy 1.5.20 live: background supervision leaves the composer idle, accepts typing, and delivers a watcher wake`.

## What is still unproven

The unauthenticated failure mode was never observed; this host's agy runs signed in, so any auth prompt is a fail-loud credential blocker, not a handled dialog.
No slash-skill invocation form was verified, so skill invocation stays natural language.
`--continue` was never exercised, and `--conversation` was used only to run `/compact` on an existing conversation for the termination-reason check above, never to resume work; recovery uses deterministic relaunch from the brief on disk.

## Refreshing this record

Run the portable suite and the live guard after any agy upgrade, because the process name, marker set, trust dialog text, and rendered busy/interrupt text are all vendor-controlled surfaces that the spawn gate and the busy fallback match verbatim:

```
bin/fm-test-run.sh tests/fm-agy-harness.test.sh
FM_AGY_SIGNALS_LIVE=1 bin/fm-test-run.sh tests/fm-agy-signals-live-e2e.test.sh
FM_AGY_PRIMARY_LIVE=1 bin/fm-test-run.sh tests/fm-agy-primary-live-e2e.test.sh
FM_AGY_PLAIN_LANGUAGE_LIVE=1 bin/fm-test-run.sh tests/fm-agy-plain-language-live-e2e.test.sh
FM_AGY_PARK_INPUT_LIVE=1 bin/fm-test-run.sh tests/fm-agy-park-input-live-e2e.test.sh
FM_AGY_WEB_TRANSCRIPT_LIVE=1 bin/fm-test-run.sh tests/fm-agy-web-transcript-live-e2e.test.sh
```
