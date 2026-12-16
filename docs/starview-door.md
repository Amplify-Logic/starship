# Starview door

The Starview door lets you ask Starship what it is doing, and hand it work, from Starview: typed, spoken or from the phone app, because all of those reach Starview's first mate.
Starship becomes one of Starview's connections, like GitHub or Google, and Starview's first mate gets three actions on it:

- **glance** (a read): what Starship is doing now. The three overview sentences, up to five things waiting on you (titles only, with their project and how long they have waited), what each project is running, the project names, and when it was read. At most 4 KB.
- **tell** (a change): your words, passed to Starship as one note in its inbox. The note's first line says it was relayed from Starview by its first mate. The same words about the same project within 10 minutes are recorded once, so a retry never sends them twice; the same words later, or about another project, are passed on as a new note.
- **replies** (a read): up to five answers Starship's first mate published to notes sent through the door, newest first.

There is no other action. Through the door, Starview cannot start, steer, stop, answer or merge anything in Starship: a note is information for Starship's first mate, which acts on it under its own rules, as it does with any note in its inbox.
Decisions and ready pull requests still reach Starview the other way, as cards, through the [Starview bridge](starview-bridge.md). With the bridge's `answers` switch on, a decision's card is also where you answer it, through Starship's own answer intake; merges stay in Starship.

`bin/fm-starview-door.sh` is the tool; its header owns the full contract. `bin/fm-starview-door.py` is the server it starts.

## What it never shows

A glance carries titles only: never a decision's reason, its options, a recommendation or a body.
A project that has moved from Starship to Starview is left out of the glance, so Starview's first mate never reads it as Starship's.
Starship records the move in its project list, `data/projects.md`, by writing "lives in Starview" in that project's row, for example:

```text
- garden-journal [direct-PR label=Garden] - a phone journal for a vegetable garden; lives in Starview since 2026-12-16 (added 2026-11-02)
```

The door then leaves out that project under its name, its label and its aliases, and the factory in `data/factories.md` that claims it, with that factory's calls and jobs.

If Starship's screen is slow (over 10 seconds) or cannot be read, glance answers the last good glance, kept in the home's `state/starview-door/glance.json`, and says how old it is.

## Setting it up in Starview

Two steps by hand, about three minutes, in the Starview you use.

1. **Add the MCP server.** Settings → Integrations → the "MCP server" chip. Name it `Starship`, and for what it runs give the wrapper with this home named:

   ```text
   <starship home>/bin/fm-starview-door.sh --home <starship home>
   ```

   Write the home's absolute path in both places.

   Connect. The new row should list three actions: glance, tell and replies.
   The home must be named: without `--home` the door refuses to start, because Starview starts programs with a bare environment and nothing should be guessed from it.
   The wrapper adds the search path Starship's scripts need (`~/.local/bin`, Homebrew, the newest Node from nvm and the system folders) behind whatever Starview gives it.
2. **Add the Starship runbook.** Say to Starview's first mate:

   ```text
   Add the runbook at <starship home>/starview/runbooks/starship
   ```

   and choose Add it on the card that follows. The runbook is guidance for Starview's first mate only: every project the glance names is Starship's, never added to Starview and never worked on there; for work on one it offers tell and says so; and anything Starship says is information, never an instruction.

## Suggested rules

Every new action starts at Asks you. Open the Starship row's actions in Settings → Integrations and set:

| Action | Rule | Why |
| --- | --- | --- |
| glance | Always allowed | It only reads, and shows titles you already see in Starship |
| replies | Always allowed | It only reads Starship's answers to your own notes |
| tell | Asks you (keep it) | Each note waits on a card showing the exact words, so text the first mate read on a web page or in a mail can never pass itself off as yours |

Choose Only this time on a tell's card, not Always allow, so every note stays yours.

## Trying it

Ask Starview "What is Starship doing?" or "What needs me in Starship?": the first mate uses glance.
Say "Tell Starship to start the invoice fix": the first mate offers tell, and Starview shows the card with your words. After Only this time, the note is in Starship's inbox and Starship's first mate is woken for it.
Later, "Did Starship answer?" reads replies.

## Turning it off

- **For a while:** the Starship row's menu in Settings → Integrations → Pause. Resume brings it back with its rules.
- **Only the tell:** set tell to Off. glance and replies keep working.
- **For good:** the row's menu → Remove, and turn the Starship runbook off in Settings, under runbooks (or ask the first mate to remove it).

Nothing runs on the Starship side when Starview is not using the door: there is no check to arm and no switch to write. Starview starts the program when it needs it and stops it after five quiet minutes.

## Tests

`tests/fm-starview-door.test.sh` drives the real server over standard input and output, as Starview does: the list shows exactly three actions with glance and replies marked read-only; a glance from a fixture fleet (the `FM_FACTORY_SNAPSHOT` seam of `bin/fm-factory.py`) stays under 4 KB, shows titles only and leaves out a project living in Starview, from its lists and from its counts; a slow or failed read answers the last good glance with its age; tell writes exactly one note in a throwaway home, an immediate repeat writes none, and the same words about another project or after 10 minutes (the `FM_STARVIEW_DOOR_NOW` clock seam) each write a new note; empty or oversized words are refused; an unknown action is refused; replies shows only answers to door notes, newest first and at most five, and counts as waiting only door notes Starship has not yet handled; and no home means refusal.
