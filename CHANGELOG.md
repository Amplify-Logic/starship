# Changelog

Changes that affect a Starship home set up before they shipped, and what to do about each.
A new home needs none of this: [ONBOARDING.md](ONBOARDING.md) already covers it.

New entries go under `## Unreleased` at the top.
Before a release is cut, that heading becomes the release's name, such as `## starship-2026.11`, or `## starship-2026.11.1` for a fix release, above a fresh empty `## Unreleased`.
A release's notes are exactly its own section here, and a home on the [release channel](docs/fork-configuration.md#update-channel-configupdate-channel) reads the sections of the releases it moves past.

## Unreleased

- **You can talk freely with Starship from the web page.** A new Freestyle button at the top starts a spoken conversation, alone or with others in the room: Starship tells the voices apart, answers on the screen within a few seconds from your notes, and passes real work to your first mate.
  It is off until you turn it on: press the button and the page says what is missing, usually a Deepgram key ([docs/freestyle.md](docs/freestyle.md)).
- **Your first mate no longer asks about tool versions at session start.** The notice that Claude Code is newer than the version Starship was checked with now shows only in a maintainer's home, and small updates of the helper tools (no-mistakes and the AXI tools) come along when you say "update starship", with no separate yes for each ([configuration](docs/fork-configuration.md#standing-upstream-watch-configupstream-watch)).
  A Herdr or treehouse upgrade is still raised and booked with you, because it needs a moment with no workers running.
  Nothing to do: the next "update starship" brings the helper tools up to date.
- **A teammate can join the team's shared add-on on a Mac.** The Mac setup line now takes the same `--addon <owner>/<repo>` ending the Linux one has, and before the first project the first mate asks whether your team gave you a team repository and fetches it when you name it ([Working with Starship as a team](docs/teams-and-add-ons.md#joining-your-teams-add-on)).
  Nothing changes for a home already set up: it keeps the add-on it has, because a home runs one.
- **The first-hour checklist now also guides joining a teammate's tailnet and setting up voice.** Below the counted steps, `~/starship/bin/fm-first-hour.sh` shows optional lines for Tailscale (signed in, on the inviter's tailnet), Remote Login (SSH), a Deepgram key, and the spoken voice, each with what to do next ([ONBOARDING.md](ONBOARDING.md#joining-a-teammates-starship-tailscale-and-remote-login)).
  When spoken replies stay silent, `~/starship/bin/fm-speak.sh --check` names the missing piece, such as no `shaper` line in `config/speak` or a shaper whose dry run fails, and speaks nothing.
  Nothing changes for a home already set up.
- **`onboard-starship` now opens a new desk all at once, web page included.** On a Mac it starts your first mate in Herdr with the bridge strip and the Factory pane, opens your Starship web page, and brings a Terminal window to the front, with no step-by-step questions; it no longer waits for Enter before each part ([desk](docs/desk.md)). Off a Mac it opens the web page too, or prints its address when there is no browser.
  Nothing changes for a home already set up: with a `config/desk-layout` it still changes nothing, and `~/starship/bin/fm-web.sh open` opens the web page whenever you want it.
- **A weekly plain "what changed" page is available.** Nothing changes until you opt in: put `enabled = true` in `~/starship/config/weekly-changes` and run `bin/fm-weekly-changes-schedule.sh install`, and every Monday morning a local page lists each project's changes from the week by their short summary, with the changelog highlights and a link to each change ([configuration](docs/fork-configuration.md#weekly-changes-page-configweekly-changes)).
  The newest page is `data/weekly-changes/latest.html`, and the web page's This week button opens it.
- **Merges are now answered on the Factory pane, and the phone tap page no longer carries them.** A PR waiting for your merge word shows its In short, See it, You need to and Risk lines right beside the keep choice, on the pane and on the web mirror; the tap page lists ready merges as not on it, and a merge tap from an older page changes nothing.
  To merge from the phone again, create `config/tap-desk-merges` in your home ([configuration](docs/fork-configuration.md#phone-tap-desk-configtap-desk)).
- **Starship's PRs now open with a short plain section.** In short, See it, You need to and Risk come first, the technical detail is folded, and the test results and pipeline history sit in one closed Validation block with raw logs kept on the machine that ran them.
  Nothing changes for your own projects until you opt one in: copy Starship's PR template and its two `pr:` settings into that project ([configuration](docs/fork-configuration.md#pr-text)).
- **A new Mac sets up with one line, and the first conversation suits someone in their first week.** `curl -fsSL https://raw.githubusercontent.com/Amplify-Logic/starship/main/bin/fm-mac-setup.sh | bash` checks Homebrew, Node and jq first, then installs every tool before Herdr or the first mate opens ([ONBOARDING.md step 2](ONBOARDING.md#2-install-everything-terminal-before-anything-else-opens)); `bin/fm-linux-setup.sh` now installs the whole toolchain too.
  The first mate now asks your name plainly, what your work is about, and lets the first report read a folder of your own work when you have no repository.
  Nothing changes for a home already set up; `~/starship/bin/fm-first-hour.sh` shows the new first-hour checklist, and `bin/fm-bootstrap.sh install-missing` installs anything your home still lacks, from a plain terminal.
- **`starship` is now part of every setup, with `onboard-starship` beside it for a guided first start.** `bin/fm-herdr-setup.sh` now adds both commands; `onboard-starship` sets a new desk up one step at a time and ends with a starter desk layout, so plain `starship` opens it from then on.
  On a home set up earlier, run `~/starship/bin/fm-desk.py install-command` once to get both ([desk](docs/desk.md)).
- **A Mothership card now hears when an investigation, guide or draft it asked for is finished.** Work that ends in a report rather than a change used to leave its card at "Work has started."; cleaning up its scout with the report kept now settles the card with one fixed line that it finished with a report you hold, never the report's words, and a project in `config/private-projects` still tells no room anything.
  A scout whose task is still held for your decision when it is cleaned up does not settle its card yet: that card stays at "Work has started." even after your answer closes the task.
  To give the room a link to the report, name it as `mothership-report: <https-url>` in the task's body ([configuration](docs/fork-configuration.md#mothership-monitoring-configmothership-monitor)).
- **A home with a Mothership link now shows its work on the room's Ships view.** Work for a project you shared with a room, through that room's allow-list, appears there as it starts, waits, is blocked or fails, is about to land and lands, and leaves the view when it is dropped; work for any other project, or for a project in `config/private-projects`, never leaves your home, whatever a room's allow-list says.
  Nothing changes for a home with no Mothership link, and to share less, take the project out of that room's allow-list ([configuration](docs/fork-configuration.md#mothership-monitoring-configmothership-monitor)).
- **Your first mate can watch a Mothership room for you.** Nothing changes until you switch a room on: say "turn on Mothership monitoring for <room>", or run `bin/fm-procevent-mothership.sh on <room>`, and a new request to your ship, an answer or a message in that room reaches you within about a minute.
  It needs a Mothership link new enough to keep its own place in the room; `on` says so when yours needs updating ([configuration](docs/fork-configuration.md#mothership-monitoring-configmothership-monitor)).
- **"update starship" can follow named monthly releases.** By default nothing changes: your home still takes the newest Starship.
  To move only to a named monthly release with notes, `echo release > ~/starship/config/update-channel`; your next update then moves your home forward onto the latest release, and a home already newer than it stays where it is until a newer release passes it, since an update never moves a home back; `bin/fm-update.sh --step-back` takes it back to the latest release ([configuration](docs/fork-configuration.md#update-channel-configupdate-channel)).
- **Thinking level follows your plan.** With no `config/primary-effort`, the first mate now thinks at your plan's level ([ONBOARDING.md step 3](ONBOARDING.md#3-get-starship-and-start-your-first-mate)), so a Pro home drops from `xhigh` to `medium`.
  To keep the old depth, `echo xhigh > ~/starship/config/primary-effort`, then start it again; on Pro that uses your allowance much faster.
- **Your home may still run in tmux.** Homes set up before Herdr became the default stay on tmux, and the guide's `herdr` steps do not apply to them.
  Keep using tmux as before, or switch when no worker is running: in `~/starship` run `bin/fm-herdr-setup.sh` and `echo herdr > config/backend`, then open Herdr and start your first mate there ([ONBOARDING.md step 3](ONBOARDING.md#3-get-starship-and-start-your-first-mate)).
- **Starter settings are not copied in.** Only a brand-new home gets them; copy them yourself with the lines under [starter settings](ONBOARDING.md#optional-starter-settings-and-the-call-recorder).
- **"update starship" skips a home with stray or changed files.** A file of yours inside `~/starship`, outside its private folders, or a change to a Starship file, makes the update skip your home as a "dirty working tree".
  `git -C ~/starship status --short` lists them.
  A line starting with `??` is a file of yours: move it out of `~/starship`.
  A line starting with `M` is a Starship file you changed: save a copy elsewhere if you want it, then `git -C ~/starship restore <path>`.
  Then say "update starship" again.
