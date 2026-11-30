---
name: refine
description: >-
  Make the owner's change to how their Starship works straight away, on their own layer, when the owner says "Refine: <what>" or invokes /refine, including when they want to keep a choice an update changed.
  Lands a preference in the home's own records, a behavior change in the home's private add-on, and only offers a shared pull request afterwards.
user-invocable: true
metadata:
  internal: true
---

# refine

One word does it.
When the owner says "Refine: <what>" (or `/refine <what>`), make that change yourself, now, on the owner's own layer, then tell them in one line what changed.
The owner's own layer is everything an update never overwrites: the home's private records and settings, and the home's private add-on ([Private add-on](../../../docs/fork-configuration.md#private-add-on-configaddon)).
That is also how the owner keeps a choice when an update brings one they do not like: the refine that restores their way lives on their layer, so the next update keeps it.

## How to do it

1. Read the request and decide what it means yourself.
   Never offer a menu or ask the owner to pick an option.
   Ask one short plain question only when the request is too vague to act on at all.
2. Put the change in the first place below that fits, and make it there now.
3. Apply it in this session too, where you can: follow a new preference or instruction from your next reply, and read a new or changed add-on skill now rather than waiting for a new session to list it.
4. Tell the owner in one line what changed and where it lives, in plain words.
   Then offer, once, to share it with everyone who uses Starship as a pull request, unless the change is personal to this owner, such as their name, tone, accounts or people, which never goes public.
   Do not raise the offer again for that refine.

## Where the change goes

- **A preference or way of working**, such as how you talk to them, what to always or never do, or what to show them: the home's captain preferences, routed as `AGENTS.md` section 6 says (`data/captain.md` unless a declared memory tier owns it), after reading what is there and updating it in place.
- **A setting that already exists**, such as a theme, a schedule, or a feature switched on or off: the home's own `config/` file for it, as [configuration](../../../docs/configuration.md) and [fork configuration](../../../docs/fork-configuration.md) describe.
- **A change to how Starship behaves or looks for this home**, such as a new command or skill, a step at startup, a hook, or the desk floater's colours: the home's private add-on, in this repository's layout, always as an entry at a hook or plugin point and never as an edit to Starship's code.
  A skill is `.agents/skills/<name>/SKILL.md`, a hook is `hooks/<point>/<name>` (`bin/fm-addon.sh` owns the hook points), and the desk floater's look and reply defaults are lines in `desk-floater/settings` ([Your own look](../../../docs/desk-floater.md#your-own-look)).
  An add-on skill with the name of an opt-in skill replaces it, and an add-on hook with the name of a built-in hook replaces that hook.
  Write it this way:
  1. Run `bin/fm-refine.sh ready`.
     On `refine: ready: <checkout>`, edit the files in that checkout.
     On `refine: not here: <reason>`, edit nothing there and go to the last item of this list.
  2. Run `bin/fm-refine.sh land "<one plain line saying what changed>"`.
     It commits the change in the add-on, relinks the add-on's skills and saves the commit to the add-on's own private origin.
     A change to `desk-floater/settings` also restarts a running desk floater, which reads them only at launch, and a `motion` or `stay` line clears the owner's earlier menu pick of it, so the refine takes effect.
     When it prints `refine: kept on this machine only: <reason>`, say so in your one line; the change still works here.
  `bin/fm-refine.sh --help` owns its guards and output.
- **A change that has no place on the owner's layer**, because it needs the shared Starship code itself and nothing above can hold it, or because `bin/fm-refine.sh ready` said why the add-on cannot take it: say so in one plain line and offer the pull request instead.
  When the surface simply has no hook or plugin point for that kind of change, the pull request to offer adds the smallest generic one, so that this refine and every later one of its kind become add-on entries with no further code change.
  Never edit shared, tracked Starship files to land a refine.

## Sharing it as a pull request

When the owner says yes to sharing, that yes is the one-task contribution consent [`firstmate-self-repo`](../firstmate-self-repo/SKILL.md) describes, for that one change only.
File it as an ordinary ship task on the Starship project and send it down the normal delivery path, where the worker moves the change into the shared layout and the leak check keeps anything personal out.
The refine stays on the owner's layer meanwhile, so it keeps working whether or not the pull request lands.

## Updates keep it

`/updatefirstmate` fast-forwards the add-on from its own origin and never touches the home's private records or settings, so every refine survives an update.
A catch-up merges upstream into the shared Starship code only, so it never touches the owner's layer either.
To take a refine back, the owner says so with another refine; each add-on refine is one commit in the add-on's history.
