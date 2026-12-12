# Desk

The desk is your whole Starship workspace in Herdr, opened by one command: `starship`.
It starts Herdr's default session or attaches to it when it is already running, fills in whatever your desk layout names that is missing, and opens the windows that show the session, in macOS Terminal or Ghostty.
Run it again and it changes nothing, so it is safe to run whenever you sit down.
`bin/fm-desk.py` owns the commands, and its header is the exact reference; the [desk layout](fork-configuration.md#desk-layout-configdesk-layout) owns what the desk holds.

## Set it up

`bin/fm-herdr-setup.sh`, the setup every home runs, puts two commands in `~/.local/bin` through `bin/fm-desk.py install-command`: `starship` and `onboard-starship`.
It links neither over another command by that name, such as the starship.rs shell prompt, already in that folder or on your PATH, since the link would hide that one or be hidden by it; the setup names the one it kept and still succeeds.

**New to Starship:** run `onboard-starship`.
With nothing to press or choose, it brings up the whole desk at once:

1. Herdr with your first mate in one pane, the [bridge strip](bridge-strip.md) across its top and the [Factory pane](factory-pane.md) beside it.
2. Your [web page](web.md), through `bin/fm-web.sh open`; one already running for this home is left as it is, with no browser to open it in its address is printed instead, and one that cannot start is named in a note without stopping the rest.
3. On a Mac, one Terminal window on the desk, opened last so it is in front for Claude Code's first questions; elsewhere it tells you to open another terminal window and type `herdr` to see it.
4. A starter `config/desk-layout` for that desk, so plain `starship` opens it from then on.

Your first mate then leads its first conversation with you.
If it stops partway, run it again: what is already there is kept, and with a layout already there it changes nothing.

**Already set up the way you like:** with your desk open, `starship layout --save` reads it from the running Herdr session into `config/desk-layout`, writing the file only once the reading succeeded; then fill in the first mate's launch command, such as `firstmate claude-opus`, which a reading cannot tell.

Then run `starship`; it names each thing it opens and notes anything it left alone.
Without a layout it opens nothing and points you at `onboard-starship`.

## What it opens

- Your workspace, made when no workspace carries its label.
- In the main tab, the one the layout names as `main` or else the workspace's first: the first mate, the [bridge strip](bridge-strip.md) across the top, and the [Factory pane](factory-pane.md) beside the first mate.
  When Herdr has no plugin installed for the bridge strip or the Factory pane, as on a new home, the desk installs it first.
  A Factory pane you [keep hidden](factory-pane.md#hide-it-and-bring-it-back) is left out, and is not started again after a restart.
- Every other tab the layout names, in order; a factory tab opens through the Factory pane's own tab opener, so pressing `enter` on that factory later finds the same tab, and the desk finds it again by that opener's record even when its label differs from the layout's.
- One window per view, each attached to the same session with its own font size, until as many Herdr clients show the session as the layout names views.
  The layout's `terminal` picks the app: Terminal by default, where each view also gets its Terminal profile, or Starship's cream profile while the [workspace theme](fork-configuration.md#workspace-theme-configworkspace-theme) is light and Terminal has it, or Ghostty, where each view is its own Ghostty instance that quits when its window closes.
  A view never inherits the environment of a Herdr pane you run `starship` from, since a Herdr client that does refuses to start as a nested Herdr.
- With `sidebar` set, Herdr's sidebar starts collapsed or open in every window the desk opens.

Each window is a full Herdr client of the same session, so they mirror each other and you can switch between them, for example a large font for showing someone the setup and a small one for working.

While a Terminal window shows the session, the desk also keeps it clean of stray dark lines across the pane borders.
Terminal redraws only the rows that change, and with a font that has no line-drawing characters of its own, such as B612 Mono, the border on a redrawn row no longer meets the one above it.
So a small background watch, started by `starship` or `onboard-starship` and one per home at a time, asks each Terminal window's Herdr client every 3 seconds to draw its whole screen again, without clearing it first and without disturbing the programs in the panes; it stops when no Terminal window shows the session, and Ghostty windows are left alone.
A row that keeps changing, such as Claude Code's spinner during a long reply, can still show its line between two repaints.

## What it never does

It never restarts or moves a pane, tab or workspace, never renames one it did not just create, and never touches another workspace, including the workers' own.
The one agent it stops is the first mate Herdr resumed without its profile after a restart, under the rules in [After a restart](#after-a-restart).
It closes only one kind of pane: an idle leftover shell in a factory tab whose page it is starting again after a restart; it never closes any other pane, tab or workspace.
It starts something in a pane, or closes one, only when that pane is an idle shell: the shell itself is waiting there, Herdr records no agent in it, and the pane's last line is the shell's prompt with nothing typed after it.
Such a pane still starting up, as every restored pane is just after a restart, gets up to 30 seconds (`FM_DESK_WAIT`) to reach its prompt, and no view opens meanwhile; panes the desk would neither start something in nor close are never waited for.
A pane with no agent that runs a command but shows nothing on screen yet, as a shell does while its startup file runs a command that has not printed anything yet, counts as still starting up too.
A pane holding typed-ahead input is left alone, and a tab or pane running anything else is left as it is; both are named in a note.
Tabs it adds go at the end; it does not reorder tabs you moved.

## A fresh session

`starship fresh` asks the first mate to save what it learned and start a new, empty session, the same as the web page's Fresh session button and the bridge strip's `↻ Fresh session` mark ([primary-handoff.md](primary-handoff.md#fresh-session)).
It checks first, asks `y/N`, and says each refusal in plain words; `starship fresh --yes` skips the question.

## After a restart

When Herdr's server stops, as at a reboot, Herdr restores the saved layout itself but brings every pane back as a plain shell, except agent panes it resumes through its own agent integration, such as the first mate under Claude Code.
The desk starts the server, then starts the bridge strip, the Factory pane and each factory page again inside their own panes, and starts the first mate only when its pane came back as an idle shell with no agent to resume.

Herdr resumes the first mate as plain `claude --resume <conversation>`, without the profile the layout's `firstmate` names: no status bar, and Claude Code's own permission mode instead of the one the home chose ([primary permission mode](fork-configuration.md#primary-permission-mode-configprimary-permission-mode)).
So when `firstmate` starts a profile (through `firstmate` or `bin/fm-primary.sh`), the desk waits for that resumed session, asks it to quit, and starts the layout's command again with `--resume <conversation>`, so the first mate carries on the same conversation through its profile.
It does this only when nobody can have used the resumed session yet: this run of `starship` started Herdr, no window shows the desk, and Herdr does not report it busy.
Otherwise it leaves the session running and says in a note why, with the command that carries the conversation on through the profile once you quit it.
If the profile refuses to start (for example over an unknown [primary permission mode](fork-configuration.md#primary-permission-mode-configprimary-permission-mode)), the desk names that in a note and leaves the pane at its prompt, where the refusal shows.
In each factory tab whose page it starts again, it closes the other panes that came back as idle shells at an empty prompt, which are the live worker copies, and opens a fresh live copy of each worker still at work beside the page, through the Factory pane's own worker split (`docs/factory-pane.md` says which workers get one); any other pane in that tab is left open and named in a note.
It starts the server before any view attaches, because a Herdr client attaching to an empty session makes a workspace of its own.

## Limits

- The views open in macOS Terminal or Ghostty; with Terminal's "prefer tabs" setting they open as tabs of one window.
  Off macOS, `starship layout` lists no Terminal views, since there is no Terminal to ask.
- Terminal shows 24-bit color only from macOS 26 on, so on an older macOS the colored badges of the bridge strip and the Factory pane show as blank boxes; set `terminal = Ghostty` there, and the desk says so in a note when it opens a Terminal view.
- The desk fills in one workspace, the one the layout names.
- A view opens only when fewer Herdr clients show the session than the layout names views, whatever app those clients run in.
  A Ghostty window the desk opened counts as a view even before its Herdr client has started, so running `starship` again while a new window is still slow to start never opens a second copy of it.
