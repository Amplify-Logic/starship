# Proposal: shorter always-loaded instructions upstream

This is a written proposal for the upstream firstmate project, kept here until the owner decides to send it.
Nothing in it has been sent.

## Summary

Starship has already trimmed the instruction text it owns: its own skill descriptions, its own lines in `AGENTS.md`, and the worker-instruction blocks it added to `bin/fm-brief.sh` and `bin/fm-dod-lib.sh`.
The rest of the always-loaded text is upstream's, and editing it only in Starship would make every weekly catch-up merge harder.
This proposal lists the same kind of trims for upstream's text, so they can land once, upstream, and reach every fork.

The aim comes from published guidance on agent-harness anti-patterns:

- less text loaded into every session;
- a goal and a finish line instead of prescribed steps;
- no emphatic all-caps;
- no incident stories inside always-loaded rules.

Every trim keeps its safety boundary: only the wording gets shorter.

Decisions for upstream:

1. Cap skill descriptions at about 250 characters, with full trigger lists in each skill's body. Recommended: yes.
2. Trim the `AGENTS.md` sections listed below by pointing to their existing single owners. Recommended: yes.
3. Shorten the upstream worker-instruction blocks listed below. Recommended: yes.
4. Do not add a time or token budget to worker instructions. Recommended: agree; no record shows jobs overrunning for want of one.

## 1. Skill descriptions

Every skill description is loaded into every session, so its length is paid by every session.
Upstream's skills carry 7,658 characters of descriptions; 13 of them are longer than 250 characters.

| Skill | Characters |
|---|---|
| bootstrap-diagnostics | 835 |
| updatefirstmate | 755 |
| harness-adapters | 459 |
| bearings | 395 |
| stuck-crewmate-recovery | 387 |
| firstmate-self-repo | 360 |
| lavish-url | 355 |
| afk | 351 |
| fmx-respond | 324 |
| stow | 294 |
| process-event-sources | 277 |
| captain-hold-lifecycle | 269 |
| quiet | 254 |

The proposed shape, already used by Starship's own skills:

- The description names the load triggers in one or two sentences of about 250 characters.
- An exhaustive list, such as the 30 diagnostic labels in `bootstrap-diagnostics`, moves into a "When to load" section at the top of the body, where a search still finds every trigger.
- "Owns ..." sentences that restate the body are dropped from the description.

## 2. AGENTS.md

Rough savings are bytes divided by four, per session.

| Where | Change | Saving |
|---|---|---|
| Preamble, address bullets | three bullets instead of eight | ~330 |
| Section 4, profile choice | one pointer to `quota-array-dispatch`, which already calls itself the single owner | ~510 |
| Section 4, capability and effort | halve | ~150 |
| Section 9, internal-terms table | one rule plus three examples; the table moves to a doc | ~345 |
| Section 9, final-message rule | keep the rule, drop the "protocol regression example" story | ~130 |
| Section 7, freshness gate | keep the rule, drop the "eight hours earlier" story | ~60 |
| Section 7, delivery and merge authority | remove repeats of "only on the captain's explicit word" | ~250 |
| Section 8, wake handling | defer to the supervision block printed at session start | ~150 |
| Section 1, shared-material and role paragraph | tighten | ~180 |
| **Total** | about 15% of the file | **~2,100** |

## 3. Worker instructions

These blocks are rendered into every ship or scout worker's instructions by `bin/fm-brief.sh` and `bin/fm-dod-lib.sh`.

| Block | Change | Saving per worker |
|---|---|---|
| Herdr "not enabled" section | move the check into `bin/fm-spawn.sh`; it is an instruction to the supervisor that the worker cannot act on | ~90 |
| Status rule (2.6 KB) | about 1 KB | ~400 |
| Shared-infrastructure rule (2.0 KB) | about 0.9 KB, keeping both shared things and the daemon-error test | ~280 |
| Steering inbox (1.4 KB) | one reader command; the record format stays in `bin/fm-task-inbox-lib.sh` | ~230 |
| No-mistakes drive-call block (3.3 KB) | about 1.3 KB | ~500 |

The same blocks carry the remaining emphatic all-caps: "HARD SAFETY GATE", "STOP - do not branch or commit here", "NEVER pass `--yes`", and "The move IS the acknowledgement".
Plain "never" and "stop" carry the same rule.

The task part of a brief should ask for a goal, why it matters, when it is done, and what is out of scope.
Starship's scaffold now does this under `## Firstmate spec`; a scout promotion's ship-time spec could take the same four parts.

## 4. No time budget

A time budget was considered and is not proposed.
Effort is already set per job, waits are declared, and a stuck worker is already caught by monitoring.
Wall-clock time also counts a closed laptop lid, queued checks and pipeline rounds as the worker's time, so a budget would fire on exactly the cases that are not overruns.
A finish line per task, as in section 3, gives the planning benefit without new machinery.
