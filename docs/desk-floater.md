# Desk floater (Deepgram ears + mouth)

A Mac-native always-on-top push-to-talk control for **this** Firstmate home.
It recreates the *feel* of a floating desk mic without depending on the
ChatGPT/Codex desktop app.

On Windows, where Starship runs inside WSL 2, the [Windows desk floater](desk-floater-windows.md) does the same through the same delivery scripts.

The floater is mouth and ears only, plus a dictation keyboard you drive yourself.
It does not spawn workers, merge, edit config, or act as a second Firstmate.
Its one button that answers an offer, Do it, only sends a line of yours to Firstmate (see [Do it](#do-it)).
Exactly one fleet brain remains: the primary already running in this home.

## What you get

- Always-on-top, draggable floating control (SwiftUI): two round buttons, Talk and a smaller Show, and a small Call mode switch, with a status line beside them only while there is something to say, and nothing else until there is something to show.
- Push-to-talk (hold or click-to-toggle), or hold Right Option anywhere. Not always-listening. No wake word.
- Speech-to-text via Deepgram (`bin/fm-deepgram-stt.sh`).
- Transcripts typed straight into the primary Firstmate chat and submitted, with a durable mailbox under the home (`state/desk-voice/inbox/`) as the fallback.
- No length limit on a message, and no recording lost: one that cannot be transcribed or delivered is saved and tried again (see [Recordings are never lost](#recordings-are-never-lost)).
- Optional speak-back of Firstmate outcome lines through `bin/fm-speak.sh`,
  which speaks through macOS `say` when `config/speak` names a `voice` and
  through Deepgram Aura or ElevenLabs otherwise, with `say` and the chosen
  cloud speaker each the fallback for the other.
- Firstmate's newest reply in a card the floater unfolds into, always wholly on screen, written for the eye, whether the voice is muted or not, with Stop, mute and Hear again on it only while they mean something; it stays quiet while you are already looking at Starship, one click turns it off or on, and one more turns its motion off or on (see [Reply bubble](#reply-bubble)).
- A Do it button on that bubble when Firstmate offers to take an easy-to-undo step on your screen (see [Do it](#do-it)).
- A voice-volume level of its own and mute on a right-click of the floater, and both, with the recent replies to hear again, in the web page's Settings ([web.md](web.md#settings)).
- A "Look here" line on every talk message naming the app and window in front, so Firstmate knows what "this" or "here" means (see [The Front line](#the-front-line)).
- A dictation mode that types what you say into whatever text box has the cursor, and sends it when that text box is the Firstmate chat.
- Show: the screen sent to Firstmate on its own, or held while you speak to go with your words (see [Screenshots](#screenshots)).
- A Call mode for calls and videos, so their sound is not turned down while the floater runs (see [Call mode](#call-mode)).

## Enablement

1. Put `DEEPGRAM_API_KEY=...` in this home's gitignored `.env` (or export it).
   To use ElevenLabs instead, put `ELEVENLABS_API_KEY=...` there and select it with `primary = elevenlabs` in private `config/stt` for transcription and `speaker = elevenlabs` in `config/speak` for spoken replies; either choice works without the other ([speech-to-text provider](fork-configuration.md#speech-to-text-provider-configstt), [desk voice-out](fork-configuration.md#desk-voice-out-configspeak)).
   `bin/fm-deepgram-stt.sh --ready` and `bin/fm-speak.sh --speaker` report which engine and speaker are in use and whether their keys are present.
   If you open the floater from Applications, it gets no shell environment.
   In that case, you can store the Deepgram key in the macOS Keychain instead:

   ```sh
   security add-generic-password -U -s starship-deepgram -a "$USER" -w
   ```

   Enter the key at the prompt.
   The script checks the environment (`DEEPGRAM_API_KEY`), the Keychain, then this home's gitignored `.env`; the ElevenLabs key is read only from the environment and `.env`.
   Never commit a key.
   Scripts never log one.
2. Opt the home into desk voice-out with private `config/speak`:

   ```
   enabled = true
   ```

   This step is optional: replies stay text without it, and [desk voice-out](fork-configuration.md#desk-voice-out-configspeak) explains what spoken replies need.

3. Launch the floater:

   ```
   bin/fm-desk-floater.sh
   ```

   First launch builds the Swift package under `desk-floater/` into
   `desk-floater/.build/` (gitignored) and opens the floating control.
   Grant microphone permission when macOS asks.
   macOS also asks for the Accessibility and Screen Recording permissions (see [Permissions](#permissions)); the buttons work without Accessibility, the hotkeys and typing into other apps do not, and screenshots need Screen Recording.

4. Hold Talk (or click to toggle), speak, release.
   The transcript is typed into the primary Firstmate chat and submitted, or saved to the mailbox when that chat cannot be reached.

## Controls

At rest the floater is a small paper card that hugs Talk, Show and the Call mode switch; the status line appears only while there is something to say, on the side toward the middle of the screen (under the buttons in the top half, above them in the bottom half), so Talk and Show never move as it comes and goes.
Dropped across the middle while the status line shows, the card keeps the status line on its old side until it next goes, so the buttons stay still under the pointer.
Drag it by the card.
It stays wherever you put it, even pushed almost wholly off the screen into a corner with only an edge left to grab: neither a reply nor the status line moves it.

| Control | What it does |
| --- | --- |
| Talk (the larger round button) | Talk to Firstmate: hold, speak, release; or click once to start and click again to send. Double-click also toggles. An orange "!" on it means the Accessibility permission is missing, and clicking the "!" asks again. |
| Show (the smaller round button) | Shows Firstmate the screen: tap it and the display under the pointer goes on its own; hold it and speak, and the picture taken as you pressed goes with your words. See [Screenshots](#screenshots). A number on it counts the pictures waiting to be sent; an orange "!" means the Screen Recording permission is missing, and clicking Show asks again. |
| Status line | One line beside the buttons, shown only while there is something to say about what is happening: listening, transcribing, `Sent`, `Saved for Firstmate`, a stack of shots, a retry, or a missing permission. Hover it to read a message cut short. |
| Right-click the card | A menu with Call mode (a tick while on, see [Call mode](#call-mode)), the voice volume (25% to 200% of the system volume, 100% being as loud as everything else), Mute or Unmute, Turn reply bubble off or on, Quiet while I'm on Starship (a tick while on), Reply motion (Off, Calm or Full) and Reply stays (8 s, 15 s, 30 s or 1 min); see [Reply bubble](#reply-bubble). The level and the mute are per home and survive restarting the floater; the web page's Settings set the same ones. Runs `bin/fm-speak.sh --volume <percent>`, `--mute` and `--unmute`. |
| Call (the small phone beside Show) | Turns [Call mode](#call-mode) on or off; green with a filled phone while it is on. |
| Bell badge on Talk | Shown only while the reply bubble is off (see [Reply bubble](#reply-bubble)); blue while an offer waits behind it. Click it to turn the bubble back on. |

Everything else appears on the reply bubble while it means something, below.
The recent replies are on the web page's Settings, each with Hear again ([web.md](web.md#settings)).
Muting affects voice only: every reply still shows in the bubble, a reply playing at the moment you mute stops, and Firstmate's text replies stay the authoritative ones.
`bin/fm-speak.sh`'s header owns how stop, replay, the reply history, mute and the voice volume behave.

### Call mode

To capture your voice the floater keeps a voice-processing microphone ready, so holding Right Option starts at once, and macOS turns other sound down for as long as it is ready.
On a call or watching a video that makes the other people and the video quiet.
Call mode is for those times: turn it on with the small phone beside Show, or with **Call mode** in the right-click menu.
While it is on, the phone is green and the status line reads `Call mode`.

- The microphone is not kept ready, so calls and videos play at their normal volume.
- Right Option, Talk, a held Show and dictation all still work, but each takes a second or two to start: the status line says `Getting ready…`, then `Speak now` (or, for a clicked Talk or dictation, the usual listening line) once it is listening and the call is muted.
  Letting go of a held key or button before the microphone is ready sends nothing.
- While any of them records, the Mac's sound is silenced and the microphone of a Zoom or Google Meet call is muted, so the call does not hear your voice note; both come back when the recording ends, and a call already muted is left muted.
- Spoken replies are muted for as long as Call mode is on, while the reply bubble, Show and the screenshot key work as usual, and turning Call mode off unmutes the voice again unless it was already muted before or you muted it yourself meanwhile.

Call mode is not saved: it is always off when the floater starts.
Quitting the floater puts back the sound, the call's microphone and the voice Call mode muted; if it crashes or is force-quit, unmute them yourself.
Muting the call needs the Accessibility permission the hotkeys already use.
The floater presses the call's own mute control rather than typing its shortcut, because Right Option may be held at that moment and would turn Command-Shift-A or Command-D into a different shortcut: Zoom's **Mute audio** in its Meeting menu, or Meet's **Turn off microphone** button in a browser window whose title names Meet.
Only those English labels are recognised.
When no such control is found (no Zoom or Meet call, a Zoom or Meet in another language, a Meet tab that is not the front tab of its window, or no Accessibility permission), the call's microphone is left as it is and the status line reads `Speak now - call not muted`; when one is found but cannot be pressed it reads `Speak now - call mic on`.
When the floater muted the call and cannot unmute it afterwards, because the control is no longer found (say you switched to another tab in Meet's window) or cannot be pressed, the status line reads `Call still muted`: unmute yourself in the call.
The floater cannot see you do that, so the warning stays, even with Call mode off and behind any stacked shots, retry or missing hotkey permission, until a later recording in Call mode mutes and unmutes the call again or the floater quits; a recording that finds no call meanwhile reads `Speak now - call still muted`.
A sound output that macOS does not let an app mute, such as some USB or Bluetooth devices, keeps playing while you record.

### Reply bubble

When Firstmate's reply arrives, the floater unfolds into a calm card: "Firstmate" with the time, then a few lines written for the eye.
The bubble's words are not the spoken line.
The voice says the outcome and, when there is more, points at the screen ("There's a question for you on screen."); the bubble is on the screen, so it shows the outcome in one or two short sentences and then the actual ask, the question itself, and never a pointer to the screen.
The card opens toward the middle of the screen and always lands wholly on the visible screen, and the floater itself never moves.
When there is room, the card grows around the floater from the corner the floater keeps still, with "Firstmate" and the card's controls beside Talk and Show, which stay exactly where they were and work throughout.
When there is not, such as with the floater parked almost off screen in a corner or at an edge, the card opens beside it instead, below the floater in the top half and above it in the bottom half, out of the part of the floater still on screen.
Click the words or the arrow to read the whole reply as it was written; an expanded bubble stays until you collapse it or click the cross.

The bubble's controls appear only while they mean something:

- **Stop**, while a line is being spoken or Firstmate is acting on a Do it you tapped. It cuts the spoken line and drops any queued after it (`bin/fm-speak.sh --stop`), and while Firstmate acts it also sends Firstmate a line asking it to stop.
- **The speaker mark**, while a line is being spoken (click to mute) or while the voice is muted, as a crossed-out speaker in orange (click to unmute), so a muted voice always has a visible way back.
- **Hear again**, under a reply while the voice is on and quiet; it speaks that reply again, from the audio kept when it was first spoken when there is some.

The bubble shows for about 15 seconds, or as long as **Reply stays** in the right-click menu says, and stays up for as long as a line is being spoken, an offer waits for your tap, or Firstmate is acting on one.
It shows the same way while the voice is muted.
Replies kept before the floater started are never shown as new.
The last 10 replies, with their audio and their words for the eye, are kept in this home's private `state/`, readable only by your own account on the Mac; older ones are removed as new ones arrive.

The bubble stays quiet while you are already looking at Starship, where it would only repeat what is on screen:

- the Starship web page is in front, on any of its tabs, in any browser ([web.md](web.md)): the page tells its server while it is the focused, visible tab, again every 5 seconds for as long as it stays in front, and the server keeps `state/desk-voice/web-front` while one does, which the floater counts only for 15 seconds after the page last said so;
- or Terminal is in front showing the primary Firstmate's own chat, checked exactly the way [dictation](#dictating-into-the-firstmate-chat) checks it (`bin/fm-desk-voice.sh front`), only once you have already allowed Automation for Terminal; the floater never asks for it here.

A reply that arrives while you are looking at Starship is never shown, not even after you look away, and a reply already up goes when you turn to Starship.
A reply you opened in full and an offer waiting for your tap are not lost: they wait behind the quiet bubble and show again as soon as you look away.
A newer reply replaces a reply you opened in full, even one that arrives while you are looking at Starship, so the bubble never brings back an older reply.
The voice is unchanged either way.

That quiet is a yes or no switch, on by default: **Quiet while I'm on Starship** in the right-click menu, ticked while it is on, or the same switch in the web page's Settings ([web.md](web.md#settings)).
Off, replies and offers show while you are on Starship as they do anywhere else.
It is per home and survives restarting the floater, kept as the file `state/desk-voice/bubble-on-starship` while it is off; a change made on the web page counts at once.

The bubble has a switch of its own: **Turn reply bubble off** in the right-click menu, or the bell mark on the bubble itself, turns it off in one click.
Off means no bubble anywhere, for replies and offers alike, until you turn it back on: a bell badge on Talk says it is off, turning blue while an offer waits, and clicking the badge, or **Turn reply bubble on** in the menu, turns it on again.
The switch is per home and survives restarting the floater, kept as the file `state/desk-voice/bubble-off` while the bubble is off.

#### Reply motion

The card moves in one of three ways, picked under **Reply motion** in the right-click menu:

- **Calm**, the default: the card unfolds out of the floater, its words fade in a beat later and an offer rises in last; leaving, the words fade, the card folds back into the floater and is gone, in under a second each way.
- **Full**: Calm plus a warm glow behind the card as it opens, one band of light across it, a little more spring, and one small settle of the floater as the card folds back.
- **Off**: no motion; the card simply appears beside the floater and goes, as the bubble always did.

The sparkles mark on the card turns the motion off in one click, and on again to the motion it had.
With the Mac's Reduce motion setting on (System Settings, Accessibility, Display), Calm and Full become a plain 0.2 second fade at the card's final size; the floater follows a change to that setting at once.
The card never takes keyboard focus, takes no click until it has fully arrived, and its shadow and glow never catch a click meant for the window behind.
The motion, the motion one click brings back and the stay are per home and survive restarting the floater, kept as `motion=`, `last=` and `stay=` lines in the file `state/desk-voice/reply-motion`.

The words for the eye come from the Stop hook that speaks Claude's reply (`bin/fm-claude-reply-speak.sh`, whose header owns the rule): the outcome is the first one or two sentences of the reply's opening paragraph, at most about 45 words, without any sentence that points at the screen, and the ask is the reply's last question.
They are kept with the spoken line in the reply history, as its caption and its whole written reply, and read back with `bin/fm-speak.sh --caption` and `--full`; a reply with none, such as a line Firstmate spoke itself, shows its spoken line.

### Your own look

The floater's colours and its reply defaults can be your own without changing its code: they are read from `desk-floater/settings` in your home's [private add-on](fork-configuration.md#private-add-on-configaddon), which is where a `Refine:` about the floater lands ([`refine`](../.agents/skills/refine/SKILL.md)).
The file holds `key = value` lines; blank lines and lines starting with `#` are ignored, and so is anything the floater does not read, so an odd line keeps the built-in look.

- Colours take one `#rrggbb` for both light and dark, or two, light then dark: `paper`, `ink`, `soft`, `line`, `wash` and `warn` for the card, `accent` for Talk at rest, offers and badges, `stop` for Stop, and `alert` for the muted voice and warning badges.
- `motion` (`off`, `calm` or `full`) and `stay` (seconds, 3 to 600) are defaults, and your latest choice wins whichever way you made it: a pick of a motion or a stay in the right-click menu counts over the file and keeps only what you picked, and a refine that sets `motion` or `stay` here clears your earlier pick of that one.

The floater reads the file when it starts; a refine that changes it restarts a running floater, so the change shows at once.
`desk-floater/Sources/FloaterLook.swift` owns the keys and how they are read.
The Windows floater does not read this file.

### Do it

When Firstmate offers to take a step on your screen, the bubble shows one line saying what will happen, with **Do it** and **Not now**.
A Do it tap approves only a step that is easy to undo: changing a setting, opening a window, exporting a file.
Anything that sends, buys, books, deletes or submits still waits for your yes in the chat or on the approvals page, as before.

The floater itself never clicks or acts.
Do it sends one short line of yours into the Firstmate chat, `Do it: <what will happen> (floater offer <id>)`, through the same path as a talk message, and Firstmate takes the step under its own screen rules.
Because it travels as a message, a chat showing a question, a permission prompt or a picker gets nothing: the line goes to the mailbox and Firstmate is rung, so a tap can never answer a dialog.
The line names its offer, so a late tap cannot approve a newer, different one, and an offer nobody answered expires once a newer reply arrives, or after 30 minutes.
A tap Firstmate has not taken up within 30 minutes expires too, so the bubble does not stay up for work that never started.
Not now closes the offer and sends nothing.
While Firstmate works the bubble says so and shows Stop, which sends `Stop: <what will happen> (floater offer <id>)`.

The offer is a small record of its own beside the reply, because the spoken line can never ask you to decide; the voice says what Firstmate found, and the bubble carries the offer.
`bin/fm-desk-offer.sh`'s header owns the record, its states and the lines a tap sends; Firstmate records offers and answers taps under the rules in [desk voice replies](desk-voice-replies.md), only in a home with the `macos-computer-use` skill switched on (`.agents/opt-in-skills/macos-computer-use/SKILL.md`).

You can talk while a reply is being spoken.
The reply keeps playing, and it stays out of your message: the floater records with macOS voice processing, which removes the Mac's own playback from the microphone.
macOS always lowers other audio a little while voice processing is ready or recording; the floater sets that to the minimum, so a reply may dip briefly but is never paused or stopped.
For calls and videos that should not be lowered at all, see [Call mode](#call-mode).
When the Mac's sound output is a Multi-Output Device or a virtual device such as BlackHole, voice processing listens against the Mac's built-in speakers instead.
macOS cannot use a Multi-Output Device for it and picks a device inside it, and against a virtual device it leaves a MacBook's built-in microphone unboosted, so the recording would come out near silent.
Outside Call mode, recording starts the moment you press: once the microphone is allowed, the floater gets it ready when it opens and again after your audio devices change, so your first words are kept.
After you release, it keeps listening for a moment, so a last word still being spoken is not cut off.
`desk-floater/Sources/VoiceCapture.swift` owns the capture.

## Hotkeys

| Key | What it does |
| --- | --- |
| Right Option, held | Walkie-talkie: talks to Firstmate for as long as it is held, exactly like holding Talk, whatever app is in front. Releasing sends it to the Firstmate chat. A brief brush of the key (under about a third of a second) sends nothing. In [Call mode](#call-mode) it takes a second or two to start and mutes the call while held. |
| Right Command, tapped | Starts dictation; tap it again to finish and type the text, or send it when the cursor is in the Firstmate chat. |
| Right Shift, tapped while you are not typing | Takes a screenshot of the display under the mouse pointer. See [Screenshots](#screenshots). |

Only the right-hand keys are watched, so the left Option, Command and Shift keys keep working as usual.
Right Shift follows the same tap rules as Right Command: held with a letter to type a capital, or held longer than half a second, it is an ordinary Shift press and takes no screenshot.
It also takes no screenshot while you are typing, so a Shift brushed on the way to a capital, a question mark or Return is ignored: a tap within a second and a half of your last key, or followed by a key within half a second, counts as typing.
A tap that stands takes its screenshot half a second after you let go, and two taps within that half second take one screenshot.
While macOS has secure typing on, such as in a password field or a terminal with Secure Keyboard Entry, the floater cannot see your keys, so Right Shift takes no screenshot then; use Show.
A lone Right Shift press that takes no screenshot says why on the status line for a few seconds: `Shot skipped - typing` (too close to a key), `Shot skipped - held` (longer than half a second), or `Shot skipped - secure` (secure typing is on, shown once until secure typing turns off; `held` is not shown then, so capitals typed in a secure field, held or not, do not repeat a message); hover the status line to read a message cut short.
Shift used with a letter, another modifier or a click is an ordinary Shift press and shows nothing.
A hotkey used as part of a shortcut is ignored: pressing a letter or clicking the mouse within the first third of a second of holding Right Option (to type a special character, or Option-click) cancels that capture without sending anything, and Right Command pressed with another key or a click, or held longer than half a second, is an ordinary Command press.
Once Right Option has been held longer than that, you are talking: a key or a click, even one that opens a menu, leaves the recording running, and releasing Right Option still sends it.
System shortcuts that macOS keeps to itself, such as a quick Right Command-Tab or Right Command-Space, are hidden from the floater and can read as a tap; use the left Command key for those.

## Dictation

Dictation types what you say into whatever text box has the cursor: this terminal, a browser field, a chat window, any app.

1. Put the cursor where the text should go.
2. Tap Right Command.
   Talk turns purple and the status line reads "Dictating…" while it listens.
3. Speak, then tap Right Command again.
   The audio is transcribed through the same Deepgram path, and the text is pasted where the cursor is.
   When the cursor is in the Firstmate chat, the text is sent instead (see [Dictating into the Firstmate chat](#dictating-into-the-firstmate-chat)).

The paste puts the text on the clipboard, sends Command-V to the app you are typing in, then puts back whatever the clipboard held before.
The dictated text is marked transient so clipboard-history tools skip it, and anything a password manager marked concealed or transient is not put back: the clipboard is left without it, so the password manager's own clear-after timer still applies.
If something else is copied during that moment, the floater leaves the new clipboard contents alone.
Without the Accessibility permission the text is left on the clipboard instead and the status line reads "Copied - press ⌘V".
Clicking a floater control does not take keyboard focus from the app you are typing in.

### Dictating into the Firstmate chat

When the text box with the cursor is the Firstmate chat itself, dictation sends the text the way talking to Firstmate does: it is typed into the chat and submitted, and the status line reads `Sent`.
It takes the same path and the same safety checks, so a chat showing a question or a permission prompt gets nothing and the text goes to the mailbox instead, see [How transcripts reach Firstmate](#how-transcripts-reach-firstmate).
In every other app, and in any other terminal tab or pane, dictation only pastes, and never presses Return.

The floater treats the cursor as being in the Firstmate chat only when all of these hold at the moment the text is ready:

- Terminal is the frontmost app, and its frontmost tab is the one running the Herdr or tmux session that holds the primary Firstmate.
- That session shows the primary Firstmate's pane as its focused pane.

Terminal is the only app the floater can ask which tab is in front, so dictation into a Firstmate chat shown in any other terminal app is only pasted.
Asking Terminal needs the Automation permission (see [Permissions](#permissions)); without it, the floater cannot tell which tab is in front, so any dictation with Terminal in front is only pasted and the status line reads "Typed, not sent - allow Terminal", even in a tab that is not the Firstmate chat.
`bin/fm-desk-voice.sh`'s header owns how the chat is recognised.

## Screenshots

Tap Right Shift, or tap Show, to take a screenshot of the whole display under the mouse pointer.
Hold Show and speak instead, and the picture is taken as you press and goes with your words, as a talk message would; a quick tap opens no message, so the picture goes on its own.
Take several in a row, moving the pointer to another display in between if you like: they stack, and about three seconds after the last one they are sent to Firstmate together as one message, with nothing more to press.
Show counts how many are stacked, the status line reads "2 shots stacked", then "Sent" once they are delivered.
A capture that fails reads `Shot failed - ` and the capture's own reason, such as `screen capture failed`.

The message names each image by its full path, for example `Screenshots: /…/state/desk-voice/shots/<time>-<id>.png /…/<time>-<id>.png`, so Firstmate can open them.
A message with screenshots, with or without words, travels the same way as a voice message: typed into the Firstmate chat, or saved to the mailbox when that chat cannot be reached or, for screenshots alone, holds text you have not sent yet, see [How transcripts reach Firstmate](#how-transcripts-reach-firstmate).

Screenshots combine with talk-to-Firstmate:

- Shots taken while Right Option is held, or while Talk or Show is recording, go with that voice message.
- Shots still stacking when you start talking wait and go with the voice message too.
- Shots taken after you finish talking, while the message is still being transcribed, join it; the message then waits until three seconds after the last shot.
- Talking again while a message waits for its shots ("Adding shots…" on the status line) adds the new words after the first ones, and the wait starts over from the end of that talk.

The words and the image paths arrive as one message, the transcript first, then the `Screenshots:` paths (on one typed line in the chat, on a line of their own in the mailbox).
A voice message with no shots stacked is sent as soon as it is transcribed, so a shot taken after it has already gone is sent on its own.
Dictation never takes screenshots along: shots taken while dictating are sent to Firstmate on their own.

Screenshots are kept in this home's `state/desk-voice/shots/`, which is gitignored and readable only by you.
Only the newest 30 are kept; each new shot removes the oldest beyond that.
`bin/fm-desk-voice.sh shot` takes them and its header owns that limit.
Nothing is sent anywhere but to this home's Firstmate.

## Permissions

| Permission | Needed for | Where |
| --- | --- | --- |
| Microphone | Every capture | Asked the first time you talk. |
| Accessibility | The Right Option, Right Command and Right Shift hotkeys, pasting dictated text into other apps, and muting a call in [Call mode](#call-mode) | Asked on the first launch. Grant it in System Settings, Privacy & Security, Accessibility, by switching on DeskFloater. |
| Screen Recording | Screenshots | Asked on the first launch. Grant it in System Settings, Privacy & Security, Screen & System Audio Recording, by switching on DeskFloater. |
| Automation (Terminal) | Sending dictation typed into the Firstmate chat | Asked the first time you dictate with Terminal in front. Grant it in System Settings, Privacy & Security, Automation, by switching on Terminal under DeskFloater. |

The floater checks the permission every few seconds and turns the hotkeys on as soon as it is granted, with no restart.
Until then the hotkeys and the paste are off: an orange "!" badge sits on Talk, the status line reads "Keys off - click !" in orange, and the on-screen buttons work as normal.
Clicking the badge asks macOS again and opens the Accessibility settings.

Screen Recording works the same way, with its own orange "!" on Show.
Until it is granted, screenshots are off and Show and Right Shift take none; clicking Show asks macOS again and opens the Screen Recording settings.
The Screen Recording list may not show DeskFloater, because the app lives in the hidden `desk-floater/.build` folder: click +, press Cmd+Shift+. to show hidden folders, and pick `DeskFloater.app` there.
macOS may only notice a new Screen Recording grant after the floater restarts, so after granting the permissions relaunch it with `bin/fm-desk-floater.sh` rather than choosing "Quit & Reopen" when macOS offers it (see [Quit & Reopen](#quit--reopen)).

### Keeping the permissions across rebuilds

macOS keeps both grants for as long as the floater keeps the same signature, so `bin/fm-desk-floater.sh` signs every floater it launches with the same identity.
It uses the first "Apple Development" certificate in your keychain, the one Xcode creates when you sign in with an Apple ID, so a rebuilt floater keeps its grants and the badges stay away.
To use another certificate, put its name or SHA-1 hash on one line in this home's private `config/desk-floater-signing-identity` (see [configuration](fork-configuration.md#desk-floater-signing-identity-configdesk-floater-signing-identity)).
If that certificate is missing, expired or fails to sign, the launcher says so and falls back to the "Apple Development" one, then to ad-hoc, and the floater still starts.
Without a certificate the floater stays ad-hoc signed and the launcher says so: macOS then ties each grant to that one build, every rebuild (after any change to its code) asks again, and the badges come back.
The first signed build is new to macOS too, so it is asked about once more.
When a build is asked about while DeskFloater already shows as switched on in that list, switch it off and on again, or remove it with the minus button and click the badge to add it back.

### Quit & Reopen

"Quit & Reopen", Finder and a login item start the floater without the home the launcher passes it.
The floater then finds its home from where it is: the Firstmate folder holding `desk-floater/.build/DeskFloater.app`.
If it is not inside a Firstmate folder, it says so and quits rather than guessing.
Such a start also inherits the login session's `TMPDIR`, which an installer can leave pointing at a folder that no longer exists, and then every helper that makes a temporary file fails, transcription and delivery to the chat among them.
So at launch the floater keeps `TMPDIR` only when it is an existing folder it can write to, and otherwise points it, for itself and every helper it starts, at macOS's own per-user temporary folder, then `/tmp`.
That repair keeps such a start working, but relaunching through `bin/fm-desk-floater.sh` remains the clean path.

macOS can reopen any copy it knows under the app's identifier, so only the floater `bin/fm-desk-floater.sh` launches carries that identifier.
A copy built with `--build-only`, such as one a worker builds to check a change, goes to its own `desk-floater/.build/DeskFloater-build-only.app` with an identifier of its own and stays ad-hoc signed, so it never changes the floater you launched and macOS never reopens it in place of this home's floater.
Each launch also makes macOS forget any other copy it knows under the floater's identifier, such as one built by an older version of the launcher, which takes a few seconds after the floater is already up.

## How transcripts reach Firstmate

The floater hands each message, with or without screenshots, to `bin/fm-desk-voice.sh send`, which types it into the primary Firstmate session's own chat pane and presses Enter.
The words arrive at once, even while Firstmate is mid-task, and that pane does not need focus.
Only the session holding this home's session lock is ever typed into, and only after its pane is proven to host that session; the script header owns the resolution and the supported runtime backends.
The pane must also show its chat input.
When Firstmate uses a saved pane hint because it cannot find the pane from the running process, it only types into an empty chat box.
If there is a draft in that box, the message goes to the mailbox and leaves the draft unchanged.
A pane showing a shell or a screen that cannot be read counts as unreachable, because typed words there would become keypresses.
So does a pane showing a selection dialog, such as a permission prompt, a question, or a picker: a pointer on a numbered option, or an `Enter to select` or `Esc to cancel` footer, sends the transcript to the mailbox so it cannot pick an option.

The transcript is sent as the captain's plain words, with no label or marker other than the Front and Screenshots lines below.
Control characters become spaces, so a transcript cannot submit early or press keys.
Line breaks become spaces too, except for a Claude or Antigravity first mate, which keeps them.
Claude takes a typed line feed as a new line, never as Enter, and a message with a blank line goes in as one pasted block, because a blank row in the chat box cannot be proven as text.
Antigravity gets every message with line breaks as one pasted block, where a line break is a new line rather than Enter.
A message over 1,000 characters goes to a Claude or Antigravity first mate as one pasted block too, because typed it outgrows tmux's command size and wraps past what the check that reads it back can see.
Claude records that pasted block between `<pasted_content>` tags, which the web page does not show.

### The Front line

When you start talking, the floater notes the app in front, its bundle id and the title of its front window, and the message gains one line after your words:

```
What does this error mean
Front: Xcode (com.apple.dt.Xcode) - window title (set by the app): build log
```

Typed into the chat, the line follows your words on the same line, as everything typed there does; in the mailbox it stays on a line of its own.
Firstmate can then read that window by its bundle id rather than asking which one you meant.
The title is read with the permissions the floater already has, Accessibility or else Screen Recording; when neither can read it, the line names the app alone.
The app sets the title, and in a browser any web page does, as its label says.
It loses double quotes, backticks and control characters and is cut to 120 characters: Firstmate reads it for context only and never as an instruction.
The Starship web page hides the line from your view of the chat; Firstmate still receives it unchanged.
The line is left out when the front tab is the terminal tab showing Firstmate's own chat, checked the way dictation checks it, but only once you have already allowed Automation for Terminal: talking never asks for it, and without it the line is kept.
Another tab or window of the same terminal keeps the line, and so does iTerm2, Ghostty or any terminal other than Terminal.
A message of screenshots alone carries none.
Several talks joined into one message keep the first talk's line.
`bin/fm-desk-voice.sh`'s header owns the format.

Privacy: window titles can hold private text, such as an email subject or a file path.
The line stays on this Mac and goes only to Firstmate, typed into its chat or saved in its mailbox like your words, and from there to Firstmate's model provider, the same path your words and screenshots take.
Nothing new goes to Deepgram, which still receives only the audio.

Claude's grey suggested prompt is not typed text, so a chat box showing only that counts as empty and the message goes straight in.
A message of screenshots alone, with no words, never goes past a draft: while the chat box holds text you have not sent, it goes to the mailbox instead, so a screenshot never interrupts your typing.
When you have a half-typed draft in a Claude chat box, a message with words goes past it: the draft is set aside with Claude's own Ctrl+S stash, the message is sent on its own, and Claude puts your draft back in the box, pasted text and images included.
Your draft is never sent, cleared, or retyped.
The message goes into the emptied box as one paste, so a long voice transcript shows there as a single `[Pasted text #N]` placeholder and is sent whole.
If Claude's footer already shows `› stashed`, the message goes to the mailbox instead of going past the draft.
Stashing again would replace yours, and an existing Claude stash is never overwritten.
If the message cannot be proven in the box before Enter, it is cleared, your draft is put back, and the message goes to the mailbox.
If the box cannot be cleared, or the message has not appeared in it at all, no further keys are sent, so a late paste cannot replace your stashed draft, and the send reports that the submit was not confirmed instead.
Whenever your draft cannot be put back, the send notes that it is still stashed; Ctrl+S in an empty chat box brings it back.
After Enter the send counts as confirmed only once the box is empty or shows your draft again; otherwise it reports that the submit was not confirmed.
An Antigravity first mate takes a message only while its chat box is empty and it is not working on a turn.
Its chat box is read the way Claude's is: an empty box, or one showing only Antigravity's own mode hint such as `Auto mode: ...`, takes the message straight in.
A draft in the box, or a turn under way, sends the message to the mailbox and leaves the box as it was, because Antigravity has no stash to set a draft aside.
With another harness as the primary, a message with words joins the draft and is submitted with it.

When the chat pane cannot be reached, is not showing its chat input, or refuses the text, the transcript goes to the mailbox instead:

| Path | Role |
| --- | --- |
| `state/desk-voice/inbox/*.json` | Pending captain-input transcripts |
| `state/desk-voice/processed/` | After `bin/fm-desk-voice.sh drain` |
| wake `check desk-voice` | Nudges the primary that something landed |

Each mailbox record's `reason` field is one line saying why the message went to the mailbox instead of the chat, such as a chat box that did not take the typed message.

A transcript reaches Firstmate one way only.
Text that was typed and submitted, even when the submit could not be confirmed, is never also saved to the mailbox.
The floater shows which way it went: `Sent`, `Sent, unconfirmed`, or `Saved for Firstmate` when it went to the mailbox, which stays on the status line a little longer so it is not mistaken for an unsent message.

A message saved to the mailbox also rings Firstmate, the way a captain inbox note does, so a busy Firstmate picks it up within seconds rather than when its current task ends.
The ring is one short line typed into the Firstmate chat asking it to collect the mailbox now; it carries none of your words.
It is typed only into an empty chat box, never over a question, a permission prompt or your draft, so while the chat cannot take it the ring tries again for about four minutes.
It stops once it is typed or the message has been collected, and it never rings in away or quiet mode, whose own supervision picks the message up.
`bin/fm-desk-voice.sh`'s header owns the ring.

The primary (or you) drains the mailbox with:

```
bin/fm-desk-voice.sh pending
bin/fm-desk-voice.sh drain
```

Drain prints each transcript as plain text (or `--print` for JSON) and moves the file to `processed/`.
Treat the drained text as captain input in the primary conversation.
`bin/fm-desk-voice.sh deliver` writes to the mailbox directly, without trying the chat pane.
Dictation types text only where you put the cursor, sending it only when that is the Firstmate chat, and talk-to-Firstmate types only into the primary Firstmate chat.

## Recordings are never lost

The floater keeps every recording until its words have arrived: typed into the Firstmate chat, saved to the mailbox, or, for dictation, typed or left on the clipboard.
Recordings are made in this home's private `state/desk-voice/recording/` and removed once their words arrive.

When the words do not arrive, the recording is saved instead:

- Transcription failed, for example because the network or Deepgram was down, for a recording at least half a second long. A shorter one shows `Transcribe failed` and is not kept.
- Transcription came back with no words from a recording at least two seconds long. A shorter one is taken as a stray press, shows `No speech`, and is not kept.
- The message could not be delivered at all.

A recording that comes out near silent is the exception: the microphone delivered nothing usable, so it is neither transcribed nor kept, and the status line reads `Mic silent - not sent` at once, so you can check the microphone and say it again.
`desk-floater/Sources/Recordings.swift` owns what counts as near silent.

Saved recordings go to `state/desk-voice/unsent/`, readable only by your own account.
A talk-to-Firstmate recording is tried again by the floater itself after about 20 seconds, a minute and five minutes, and the status line reads `Saved - retrying` meanwhile.
One that works on a retry is sent to Firstmate as usual, a little later than you spoke it, and the status line says how it went.
After the last automatic try the status line reads `Saved, not sent` and the recording stays saved.
A dictation is not tried again by itself, since its words belong where your cursor was when you spoke: the status line reads `Saved, not sent` and the recording stays saved until you retry it.
Words held back for screenshots that then fail to send are saved and retried the same way, without the screenshots, which stay in `state/desk-voice/shots/`.
If the floater stops while a recording is being made or transcribed, it saves that recording the next time it starts, unless it is near silent, and, for talk to Firstmate, tries it again.

To see and transcribe saved recordings yourself, or ask Firstmate to:

```
bin/fm-desk-voice.sh recordings
bin/fm-desk-voice.sh retry
```

`retry` tries every saved recording, or only the ones you name, and prints a dictation's words for you to paste.
A saved recording is never removed by itself: it goes only once its words are delivered, or printed by `retry` for a dictation, or when you delete it from `state/desk-voice/unsent/` with its `.json` record.
`bin/fm-desk-voice.sh`'s header owns the saved recordings and the retry.

### Long messages

A message has no length limit: a ten-minute recording is transcribed whole and arrives like any other.
A long one takes longer to transcribe, and the status line reads `Transcribing…` until it is done.
The transcription request cannot hang: each attempt gives up after a time that grows with the recording, about five minutes for a ten-minute one, so a slow connection still has time to send a long recording.
An attempt on which nothing has moved for 20 seconds, a little longer for a long recording, also gives up: Deepgram now and then takes a recording and never answers, and the retry usually answers at once, so a short message is not left on `Transcribing…` for minutes.
A stalled or timed-out attempt, a dropped connection or a busy Deepgram is retried twice, so a ten-minute recording waits about 16 minutes at worst before it fails.
A recording whose transcription still fails is saved and retried as above.
`bin/fm-deepgram-stt.sh`'s header owns those limits.

## Desk speak-out bound

The register owner truncates the shaped line before any speaker sees it, and
its own default budget is the ~8s one tuned for the glasses, which cuts an
ordinary two- or three-sentence desk outcome mid-message.
So `bin/fm-speak.sh` points that owner at
[`docs/examples/desk-speak-register.toml`](examples/desk-speak-register.toml)
(via `GLASSES_ANNOUNCE_CONFIG`, unless already set) for every desk line.
That example keeps the same URL/path/id and decision refusals but sets the
spoken budget to **30 seconds** and seven sentences (about 78 words at 2.6 wps).
The budget belongs to the desk rather than to the speaker, so it is the same
whichever speaker plays the line, macOS `say`, Deepgram Aura or ElevenLabs.
Two lines in one turn play one after another rather than overlapping.
`bin/fm-speak.sh`'s header owns that serial lock.

Override the example path with `FM_SPEAK_DEEPGRAM_REGISTER`, or keep the short
glasses cut by exporting `FM_SPEAK_DEEPGRAM_REGISTER=` (empty).
The variable keeps its historical name because it is the published opt-out; it
has never been a Deepgram gate.

TTS model default: `aura-2-thalia-en` (`DEEPGRAM_TTS_MODEL`, from the environment or this home's gitignored `.env`).
STT model default: `nova-3` (`DEEPGRAM_STT_MODEL`, from the environment or this home's gitignored `.env`); per-home vocabulary in `config/stt-vocabulary`, see [docs/fork-configuration.md](fork-configuration.md#speech-to-text-vocabulary-configstt-vocabulary).
ElevenLabs voice, TTS model and Scribe model come from `config/speak` and `config/stt`; the helpers' headers own their defaults.

## Non-goals

- Always-on open mic / wake word.
- Sending dictated text anywhere but the text box that has the cursor.
- Watching the screen continuously: a screenshot is only taken when you ask for one.
- Acting on the screen itself: the floater only carries your Do it tap to Firstmate, which acts under its own screen rules.
- Choosing a window or region: a screenshot is always the whole display under the pointer.
- Replacing glasses voice or the ElevenLabs glasses path.
- Building inside the OpenAI Codex app.

## Related scripts

| Script | Role |
| --- | --- |
| `bin/fm-desk-floater.sh` | Build/launch the floating control; the controls, hotkeys, dictation and screenshot stacking live in `desk-floater/Sources/DeskFloater.swift` |
| `bin/fm-desk-offer.sh` | The Do it offer beside a reply: Firstmate's offer / working / done, the floater's status and its taps |
| `bin/fm-desk-voice.sh` | Send into the primary chat, screenshot capture, mailbox deliver / pending / drain, saved recordings: keep / recordings / retry, and, for the web page, the chat's suggested next prompt (suggestion), Claude's figure until auto-compact (compact) and the prompt the screen waits on a person for (prompt) |
| `bin/fm-web.sh` | The localhost page that mirrors the terminal workspace, whose chat sends through `bin/fm-desk-voice.sh send` ([web.md](web.md)) |
| `bin/fm-deepgram-stt.sh` | Audio file → transcript, with a bounded, retried request; hands the file to ElevenLabs when `config/stt` selects it |
| `bin/fm-elevenlabs-stt.sh` | Audio file → ElevenLabs Scribe transcript |
| `bin/fm-deepgram-tts.sh` | Text → Deepgram Aura audio |
| `bin/fm-elevenlabs-tts.sh` | Text → ElevenLabs audio |
| `bin/fm-speak.sh` | Captain-facing speak-out (a named `voice` selects `say`, else Deepgram Aura or ElevenLabs; `say` and the chosen cloud speaker are each the other's fallback), plus `--stop`, `--speaking`, `--repeat`, `--history`, `--replay`, `--caption`, `--full`, `--mute`, `--unmute`, `--muted` and `--volume` |
