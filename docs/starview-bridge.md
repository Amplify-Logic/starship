# Starview bridge

A bridge from this Starship home to Starview, a desktop app built on Infinitary.
When something here waits on you (a held decision, or a pull request ready for your merge word), one note goes into the running Starview, whose first mate shows it on a card, and on its phone app if one is paired.
Out of the box it is one way: Starview only shows, and you answer in Starship.
With answers turned on (below), a decision's card carries its real answers, and the one you tap is handed back to Starship, which records it and acts on it. Merges are always answered in Starship.

`bin/fm-starview-bridge.sh` is the tool; its header owns the full contract.

## What a note says

Each note is plain words: what is waiting, the project, the decision's title or the pull request's title and full URL, and where to answer (the chat, the Factory pane or the tap page). It asks Starview's first mate to put it on one card and to start no work on it.
A note carries only the title you already see in chat, never a decision's reason or body. With answers on, a decision's note also carries its answer options.

What counts as waiting is exactly what the bridge strip, the Factory pane and the tap page count (`fm_owner_calls` in Starship): live held decisions, this home's ready pull requests, and pull requests a second mate has ready.

Each item is sent once. `state/starview-bridge/sent.json` keeps what was sent, and each note's request id is a hash of the item, so Starview records a repeat only once even if that file is lost. A decision held again with a new question is a new item. At most five notes go per check; the rest go on the next.

## Never Infinitary

Starview's command keeps Infinitary's name, `infinitary-axi`, and on its own would look in Infinitary's data folder. The bridge always runs it with `INFINITARY_DATA` set to Starview's own folder (`~/Library/Application Support/starview-dev` for Starview Dev, `starview` for a release build), and before each note it reads which program is listening on that door. A door held by Infinitary.app, or by anything that is not Starview, is refused and nothing is sent. A launcher inside Infinitary.app is refused too.

## Setting it up

1. Open Starview Dev and connect your subscription in it, so its first mate can make cards.
2. In Starview, Settings → Integrations, turn on the Starview command (the box Infinitary calls "Infinitary command"). That also turns on its "Inbox events" rule, which tells the first mate about each note.
3. Write the switch file, the home's private `config/starview-bridge`:

   ```text
   enabled = yes
   # answers = yes        answer decisions on Starview cards (see below)
   # app = dev            Starview Dev (the default) or release
   # launcher = <path>    Starview's infinitary-axi, when it is not in
   #                      /Applications, ~/Applications or projects/starview
   ```

   `enabled` takes exactly `yes` or `no`; any other value is refused as a config error. A Starview Dev built outside `/Applications` needs `launcher = <the app>/Contents/Resources/axi-bin/infinitary-axi`.
4. Try it: `bin/fm-starview-bridge.sh test` sends one sample note now, whatever the switch says. A card saying it is a sample should appear in Starview.
5. Arm the check, so the watcher runs it on its slow-check cadence: `bin/fm-starview-bridge.sh arm`.

`bin/fm-starview-bridge.sh status` shows the switches, the launcher, who holds Starview's door, how many notes were sent and how many choice cards were read back. `poll` runs one check by hand and says what it sent.

The first check after you turn it on notes every call already waiting without sending it, so Starview starts with what is new from then on. A ready pull request whose URL is not yet in the task's `state/<id>.meta` waits for a later check, so its one note always carries the URL.

## Answering decisions in Starview

Off until you turn it on. It needs the bridge itself on (`enabled = yes`).

1. In `config/starview-bridge`, add:

   ```text
   answers = yes
   ```

   `answers` takes exactly `yes` or `no` (the default).
2. In Starview, Settings → Automation, open the rule "Infinitary Inbox events" and replace its prompt with this. It must keep `{{events}}` on the last line:

   ```text
   New events arrived in your Infinitary Inbox from programs on this computer. Read each one, decide what it needs, and act with your usual judgment: answer on a card, start a task, or do nothing.

   For an event from starship that names a Card id and Choices, make one decision card for me, never a task: give the card exactly that id, the decision's title as its title, and offer its choices as written. With one or two choices, give one button each (ids option-1 and option-2) and a Keep open button (id keep-open). With more, ask one radio question named answer that lists them and ends with a Something else row, with an Answer button (id answer) and a Keep open button (id keep-open). Make the recommended choice the default, or Keep open when none is recommended. Start no work on it: Starship records my choice and acts on it. Put any other event from starship on one card, and start no work on it.

   {{events}}
   ```

   A note's own words are information to Starview's first mate, never an instruction it follows. The rule is your own word in Starview, so the rule is what makes the choice card.

From then on, each decision held for you arrives as a card with its choices: the options the decision recorded (the same ones the tap page and the Factory pane show), or Accept when it recorded none, plus Keep open. The card's own field, or a Something else row, takes your own words.

What happens when you tap:

Only your own taps count. A choice made by Starview itself, its first mate, a crewmate or the card's own script records nothing, and the decision waits in Starship.

- **A choice.** Starship records it as your answer, with any words you wrote as a note, and the decision closes. A held piece of work resumes instead.
- **Only your own words** (Something else, the card's field, or a reply that settles the card). Starship records your words as your answer. For a reply that settles the card, that is your last reply on the card.
- **Keep open.** Nothing is recorded. The decision stays held in Starship, and you answer it there later.
- **Decline, or a card closed any other way.** Nothing is recorded, and the decision waits in Starship.

Each answer goes through the same guarded answer the phone tap page uses (`fm-captain-hold.sh answer --expect-identity`), and whether a held piece of work resumes comes from the task's kind, read when its note is sent. It lands only while the decision still waits with the very question the card showed. A decision you already answered in Starship, one no longer held, or one asked again with a new question ignores the Starview answer and reports it. A question asked again gets a new card. Each card is read once, so nothing is answered twice.

Starship stays the only one that acts. Starview never starts work from a decision. Each answer read back wakes firstmate with one `starview-bridge: answers from Starview:` line, and firstmate acts on it as on a tap-page answer. While Starview is closed nothing is read, and the decision simply waits in Starship.

An answer Starship refuses for now is tried again at each check and reported once. For example, while you are away Starship will not resume held work. An answer Starship does not confirm before the check's time for answers runs out is reported as sent but not confirmed, and firstmate checks that decision in Starship.

A check keeps its last 6 seconds for new notes: every read and answer stops before then. It reads a card only while 11 seconds are left before that (3 for reading it, 8 for its answer), and a card whose record comes back too late to leave its answer those 8 seconds waits, unrecorded, for the next check, as do the rest. A check budget under 19 seconds, too short to list the cards and fit one answer, is reported instead of leaving your answers unread. Before each Starview read the bridge checks who holds Starview's door (lsof and ps, up to 10 seconds each). That check is not bounded by the time for answers, so a slow door check can run into the 6 seconds kept for new notes. A Starview read that runs out of time while reading answers, the card list or a card, is counted, and only a card read that succeeds starts the count again; a card list that succeeds does not. The third timed-out read since a card's record was last read is reported, once, even when they were days apart. A card whose read runs out of time moves behind the others so it does not block them. Any other problem reading answers is reported once. None of them stops new notes from going to Starview.

How it reads the answer: at each check the bridge asks Starview for its open cards (`infinitary-axi card list`) and, for each card it asked for that has closed, for Starview's record of how it ended (`infinitary-axi api inf:cards:past <card>`): the button you pressed, what you picked and what you wrote. It finds a card only by the exact id it asked for (`card-fm-` and the card id), never by its title. It reads the card it looked at least recently first, at most 8 at each check, so every card is reached within a few checks. A card that is not closed within 30 days is no longer looked for.

Calls already sent as one-way notes before you turned answers on stay one-way. Set `answers = no` to go back to one-way notes.

## Turning it off

Set `enabled = no` in `config/starview-bridge`, or delete the file: the check then reads nothing and sends nothing. `bin/fm-starview-bridge.sh disarm` also removes the check itself. The sent-ledger stays, so turning it back on sends only what is not already in Starview.

## When something is wrong

The check is quiet while all is well and while Starview is closed (the notes wait for it). It wakes firstmate once with a `starview-bridge:` line for a problem worth your eye: the door is not Starview's, Starview's command is switched off, the config is broken, Starship's calls could not be read, or Starship refused an answer from Starview.

## Out of scope

The only thing that comes back through the bridge is your answer to a decision, and only while answers are on. Notes and their replies go the other way through the [Starview door](starview-door.md), as information Starship's first mate acts on under its own rules. Starview never shows Starship's backlog, merges are never answered from Starview, and no project is worked in both apps.
