# Freestyle

Freestyle is a free spoken conversation with Starship.
Press **Freestyle** at the top of the [web page](web.md), then talk, alone or with others in the room.
Starship writes down who says what, and answers on the screen within a few seconds when you call it by name or leave a question open.
Press the button again to stop.

It is off in every home until someone turns it on.

## Turning it on

1. Get a Deepgram key and store it the way the desk floater does ([desk-floater.md](desk-floater.md#enablement)).
   Deepgram turns the speech into words.
2. Open the page with `bin/fm-web.sh open` and press **Freestyle**.
   The page says in plain words what is still missing.
3. Press **Turn Freestyle on**.
   This writes `enabled = true` to this home's private `config/freestyle`.
4. Press **Freestyle** again.
   The browser asks once whether the page may use the microphone.

Claude Code must be installed and signed in, because Starship answers through it.
Every setting is listed in [configuration](fork-configuration.md#freestyle-configfreestyle).

## Talking with it

- **Call it:** say "Starship" anywhere in a sentence.
  The page shows `Starship heard you` at once, with a soft sound, and the answer starts after you stop talking.
- **Leave a question open:** ask something and pause for about two and a half seconds.
  Starship answers if the question was not meant for somebody else in the room.
- **Otherwise it stays quiet** and only listens.
- **Stop an answer:** say its name again.
- **End it whenever you like:** the microphone goes off at once.
  A call Starship had already heard is still answered, and work you asked for is still passed on, before the summary is written; if that does not work within 20 seconds, the page says so.
  If the connection was down and your last words were not heard, the page says that too.
- **Keep talking:** if you go on before the first word shows, it starts over once with what you added.
- **Name the voices:** each voice gets a colour and a number.
  Click a voice to name it, or let people say "This is Alex" or "My name is Alex".
- **Look at the rest of the page:** press **Back to the page** or a project's tab.
  The microphone stays on, and the red button in the header says so, also when the header is folded.

It ends by itself when the page closes, or after half an hour in which nobody says a word.
It also ends when Deepgram refuses the connection or Claude cannot be kept running, and the page then says why.

## What it knows and can do

Starship answers in a Claude session of its own, started with the button and ended with it.
That session gets your preferences, what was learned, your projects, the open work and what is under way, and it can open the notes, plans and reports in the home's `data/` folder.

It is not the main first mate, and it can do less on purpose.
It only reads and talks: it changes no file, runs nothing, sends nothing and starts no work.
It is given a folder of its own with only what it may read: the `.md`, `.html`, `.txt` and `.csv` files of `data/`, up to four folders deep, looked through again every minute.
It starts talking before that folder is full: the newest files come first, and in a home with many thousands of files the oldest follow within about a quarter of a minute.
Left out are account and backup folders, earlier Freestyle conversations, hidden and linked files, and every file or folder whose name has a word such as key, token, secret or password in it, so a report named like that is not found either.

When you ask for real work, it says so in one line and passes the request to the main first mate's inbox.
The conversation goes on, and the request shows what became of it: passed on, being worked on, and then the outcome.
If it did not arrive, or that cannot be told, it says so.
An outcome that comes after you stop is shown when you read that conversation again.
The page cannot tell whose voice is the owner's, so a request made here never counts as a yes to a merge, a payment or a message.

## What goes where

| What | Where it goes |
| --- | --- |
| The sound of the microphone | Through this page's own server to Deepgram, while the button is red; asked not to be used for training |
| The words, and the records above | To Claude, through your own Claude sign-in |
| The words and a short summary | `data/freestyle/` on this computer, readable only by you, never committed |
| The sound afterwards | Nowhere; sound is never kept |
| The Deepgram key | Only from this page's server to Deepgram; never to the page, a command line or a file |

Tell everyone in the room before you start.

**Earlier conversations** in the page's Settings lists what is kept, each with **Read** and **Delete**.
One press on Delete removes that conversation and its summary at once.
A request already passed to the main first mate stays in its inbox.

## How fast it is, and what it costs

Measured on 1 January 2027 on a 16 GB Apple laptop in use, with speech made by two macOS voices, about 85 kB of the home's records given to Claude, and Claude Opus 5.6 on low effort.
The clock runs from the end of speech to the first word of the answer, over 24 questions, all answered.

| | Tries | Median | Slowest |
| --- | --- | --- | --- |
| All | 24 | 2.3 s | 4.1 s |
| Called by name | 18 | 2.3 s | 4.1 s |
| Called by name, answer looked up in a file | 3 | 2.8 s | 3.2 s |
| Open question, name not said | 3 | 3.7 s | 4.1 s |

- All of them were under the five second target.
  Three more runs of the whole flow in Chrome, 12 answers, took 1.7 to 3.7 seconds, and the page drew each first word within a few milliseconds of the server having it.
- Of that time, 0.9 seconds is a wait to be sure you have stopped, or 2.5 seconds after an open question.
- When it looks something up, the first words are often "Let me look", and the answer itself follows a second or two later.
- It can take longer than five seconds when people keep talking after calling it, when Claude or the connection is slow, or for the first question right after the press.
- These are clear synthetic voices in a quiet recording.
  A noisy room, people talking over each other or a far microphone will make words, voices and timing less sure.

Deepgram costs about $0.49 an hour at its pay-as-you-go prices of that day ($0.0048 a minute for live Nova-3, $0.0020 for telling voices apart and $0.0013 for name hints), or $0.66 at the regular price it listed beside them.
It counts the whole time the microphone is open, silence included.
The answers use your Claude plan.

## Why one open session

Two ways to answer were timed with the same model, effort and records, five to eight questions each.

| | First words |
| --- | --- |
| One headless Claude session kept open, which streams its words | 0.8 to 1.7 s |
| An interactive session, as a [direct-line second mate](direct-line.md) runs, read from its transcript | 1.6 to 2.2 s, and only once the whole message is written |

The second also needs the page's own read of the transcript and types into a terminal, so Freestyle uses the first.

## Limits

- Answers are written, not spoken.
- English by default; `language` in the settings takes another Deepgram language code, or `multi`.
- Spellings that `config/stt-vocabulary` rewrites for dictation are not rewritten here; its names are used as hints.
- A connection that drops or goes silent is opened again, and the last half minute of sound that was not written down yet is sent once more.
- After a dropped connection every voice counts as new, so nobody is taken for somebody else, and may need its name again.
- Stopping the page's server during a conversation keeps the words up to the last two seconds, but writes no summary.
- One conversation at a time, on this computer's own browser.

## Owners and checks

`bin/fm_freestyle.py`'s header owns the mechanics, the timing rules and what the session may do; `bin/fm_freestyle_page.py` owns what the page shows.
Handing work to another system than the main first mate is a class beside `Inbox` in `bin/fm_freestyle.py`.
`tests/fm-freestyle.test.sh` runs the whole flow against stand-ins, and `FM_FREESTYLE_LIVE=1 tests/fm-freestyle-live-e2e.test.sh` runs it with the real Deepgram, Claude Code and Chrome and prints the times; run that after an upgrade of any of them.
