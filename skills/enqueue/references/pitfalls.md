# Enqueue: pitfalls and full checklist

## Quick reference

| Situation | Do |
|---|---|
| Work finished and shipped | No handoff. Commit messages carry it. |
| Work unfinished, ending session | CLOSE the open doc, then `/clear` |
| Context nearly full, task alive | CLOSE, then `/clear`. Beats `/compact`, and the artifact outlives the session. |
| Same task, next day | CLOSE → `/clear` → `/dequeue <slug>` in the new session |
| Resuming an item mid-queue | `/dequeue <slug>`. Jumping the queue is allowed, silent starvation is not. |
| Reasoning worth keeping but task done | A memory or a plan doc, not a handoff |
| Work you will not touch for a week | A Google Task. Not a handoff doc. |
| Second topic raised mid-session | Its own doc, right then (~150 tokens). Not a bullet inside the current one. |

## Common mistakes

**Writing the doc at the end.** This is the one the write-through design exists to kill. A doc rebuilt at 150k context costs 15-20k tokens and re-verifies facts that were free to record when they landed. OPEN early, APPEND as you go.

**Using Edit to append.** Edit requires Reading the whole doc back into context first. That is roughly 7,000 tokens against 150 for `hd.sh`. The script exists for exactly this.

**Writing to a temp path.** `mktemp` output is gone tomorrow and invisible to search. It goes in `~/.claude/handoffs/`.

**Leading with history.** A successor's attention is spent top-down, so completed work sitting above the next action costs the most valuable part of it. History belongs under State, compressed.

**Passing speculation off as fact.** Writing "X is caused by Y" when Y was inferred, not checked, sends the successor down a path you never validated. Prefix it `**Unverified:**` or check it before it goes in.

**Copying what a file already holds.** Plans, diffs and issues are already durable. Link them. The handoff is only for what would otherwise be lost. The exception is acceptance criteria: when the next action is to check something, "correct" has to be stated, not linked.

**A Preflight check that can never hit.** An "expect nothing" check passes just as silently when it is broken, so run it once against something it must catch before shipping it. Two that matched nothing on this Mac (2026-10-15): `git log --since=2026-10-15` with no time fills in the current clock time and skips that morning, so write `--since="2026-10-15 00:00"`; and macOS git's basic regex has no `\|`, so alternation needs `-E` with a bare `|`.

**Ending without showing it.** The user cannot correct a document they have not seen, and after `/clear` it is too late.

**Writing a specification into a handoff.** A handoff holds SESSION STATE: where you were standing, preflight, the branch, what is half-applied, the one next action. The test is whether the content survives the task finishing, so "the stamp already ran on prod" belongs here and "delivery starts a package, not payment" belongs in `docs/feature-<name>.md` with the handoff pointing at it.

**Letting the doc grow past 8KB.** At that size it is a spec wearing a handoff's clothes. Move it into the repo and point at it. If it is on its third round of amendments, the task is bigger than a session and needs splitting, not a better handoff.

## Full review checklist

**Does every input Next action needs already exist?** Name the source of each number, field, endpoint and file it tells the successor to use. A step lifted from a mock is the usual failure: the mock had fake data, so the step reads as buildable while nothing in the app produces it.

**An open question with no default is a blocker; decide it at close.** Record the call and its reasoning, or put it in Authority with Next action's first line saying the work stops until the owner answers. Parked with neither, the successor stalls on a doc that looked complete.

The rest earns its keep when the work is tangled or a previous handoff on this task already went wrong.

- Could you start work from Preflight plus Next action alone, and would you know when it is done?
- Does Done when still describe what the user wants, after every scope change they made this session?
- If you found the work half-finished, would you know whether to complete it or stop?
- Does every claim in State say how it was checked, and could that check actually prove it?
- Is anything asserted that you did not actually verify?
- Is anything here already in a file you could have pointed at instead?
- Does Preflight check the artifact the next action operates on, and does every mismatch land on an action rather than "look into it"?
- Is anything hedged in one section and asserted flatly in another?
- Does every ask the user made this session appear in the doc, or have a stated reason for not appearing?

## The close inventory

**Every close, no exceptions.** The old gate ("only when the doc was not maintained write-through") was self-assessed, and the session that had lost a thread was exactly the session that judged itself fine. Misses cluster past 200k context, where recall is weakest, so read the session's own messages back off disk rather than recalling them:

```bash
jq -rn -f <skill-dir>/asks.jq ~/.claude/projects/*/<session-id>.jsonl
```

`<skill-dir>` is the base directory this skill loaded from. `-n` is required, and the script errors without it rather than printing a partial inventory that reads like a complete one. The session id is the last path segment of the scratchpad directory named in the system prompt. Output is deduped and in order; harness lines (system reminders, task notifications, compact-summary injections, teammate messages) are already stripped, and a user message over 4000 characters is truncated with a `…[+N chars]` marker rather than dropped, because dropping one is how an ask goes missing. One line is one message, and a single message routinely carries several separate asks, so work at the level of the ask rather than the line.

**Dispose of every ask out loud**, one ASCII marker each, the same three `hd.sh ack` enforces on the doc's own open bullets:

| Marker | Means |
|---|---|
| `DONE` | handled this session, and say what landed |
| `MOVED <slug \| docs/feature-<name>.md \| todo file>` | carried, and to exactly where |
| `DROPPED <reason>` | deliberately not carried, with the reason |

An ask you cannot classify is carried, never dropped. A slash command the harness echoed back is not an ask.

## Never `mktemp` for a handoff

A temp path is gone tomorrow, outside git, and invisible to conversation search, which is every property a handoff exists to have. Moved here from SKILL.md 2026-09-11 to make room for the close-time input check; the rule is unchanged.
