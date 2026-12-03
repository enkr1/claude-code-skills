# Claude Code Skills

Skills I built for my own Claude Code workflow and kept reaching for. Sharing them here in case they help you too.

```
/plugin marketplace add enkr1/claude-code-skills
/plugin install enkr-skills@enkr-skills
```

## Skills

| Skill | What it does |
|-------|--------------|
| [**threads**](skills/threads/SKILL.md) | A branching task tracker that never drops a ball: per-chat trees, an all-chats view, auto-reinjected so Claude never forgets. |
| [**commit**](skills/commit/SKILL.md) | Gitmoji and conventional commits, with anti-AI-signature rules. |
| [**comprehensive-review**](skills/comprehensive-review/SKILL.md) | Staff-engineer ship gate: reviews the design, composes the built-in `/code-review` for the diff, then gives one decisive verdict. |
| [**council**](skills/council/SKILL.md) | Karpathy's llm-council on a Claude subscription alone: stance seats answer blind, critique each other anonymously, then a chairman gives one call plus a ledger of every disagreement. No OpenRouter. |
| [**md2pdf**](skills/md2pdf/SKILL.md) | Markdown to clean, print-ready PDF via pandoc and headless Chromium (no LaTeX). Cross-browser, batch, with em-dash and page-count checks. |
| [**github-issue**](skills/github-issue/SKILL.md) | Full issue lifecycle with org-native Type/Priority/Effort fields + a Project board: create/start/end set every field via `gh` + GraphQL (no `--type` gap). Credential-free (uses your own `gh auth`); copy `config.example.json` to your own `config.json`. |
| [**github-pr**](skills/github-pr/SKILL.md) | One PR skill that reads your branch and auto-routes: a feature branch runs the finish pipeline (simplify → review → tests → verify → E2E → commit → PR → close issue) to your integration branch; the integration branch cuts a release PR to main. Every PR comes out identically shaped. Config-driven, credential-free; pairs with github-issue. |
| [**bughunt**](skills/bughunt/SKILL.md) | One bug from issue number to PR: starts the issue, root-causes it, audits the whole bug class, then fixes, tests and verifies it on a running build before opening the PR to your integration branch. Chains github-issue, github-pr and comprehensive-review plus a root-cause skill such as superpowers' `systematic-debugging` instead of reimplementing them. Invocation-only: `/bughunt <issue#>`. |
| [**enqueue**](skills/enqueue/SKILL.md) | Writes a handoff doc while the work is still happening (where you stood, what is half-applied, the one next action) and queues it for a later session only when you ask. Pairs with dequeue. Ships its queue helper, `scripts/hd.sh` (bash and jq). |
| [**dequeue**](skills/dequeue/SKILL.md) | Pops the top handoff in a fresh session and carries on from it, one item per run, and acks it only once the work is on origin. Pairs with enqueue and runs on its `scripts/hd.sh`. |

---

## ✦ threads: never lose a task thread again

A branching task tracker that lives inside Claude Code, built for ADHD and nonlinear work. You dump branching ideas faster than you can file them; threads captures each one into a tree, reminds Claude of your open threads on every prompt so it stops forgetting, and never drops a ball.

**`here`** is your default glance, just where you are and one layer around it:

```
  threads · web-app                         6 open · 0 parked
  ───────────────────────────────────────────────────────────
  … ship v2 › payments
  ▸ ● refund flow
     ├─ ○ proration math
     └─ ○ webhook retry  (+3 deeper)
  ───────────────────────────────────────────────────────────
```

**`all`** zooms out to every chat's full tree, grouped by project:

```
  threads · all                             2 chats · 5 open
  ───────────────────────────────────────────────────────────
  ◆ dashboard · ship v2
  ○ ship v2
  ├─ ○ write tests
▸ └─ ● fix auth redirect
  ◆ side-project · launch
  ○ launch
▸ └─ ● wire up payments
  ───────────────────────────────────────────────────────────
```

- **Per-chat trees:** each conversation is its own tree with its own "you are here" (`▸`). Chats never tangle.
- **Auto-reinjected:** a `UserPromptSubmit` hook feeds your open threads back into context every turn. This is the part a plain markdown skill cannot do, and it is why Claude stops forgetting parked work.
- **No dropped balls:** a task leaves the tree only when it is `done` or you kill it. Never silently. Stale ones are flagged, not deleted.
- **Self-pruning:** finishing a parent (`done`) shifts its children up to the grandparent and drops the parent, so the tree stays shallow and shows only what is still open. `compact` runs that sweep across a whole backlog at once; done leaves stay as `✓`.

Glyphs: `▸` here, `●` active, `○` paused, `✓` done, `✕` blocked, `◦` snoozed.

### Use it by talking

"switch to X", "bt" / "backtrack", "done", "snooze X", "where am i", or just dumping new tasks all drive it. Or call the CLI directly:

```
threads  capture "<name>" | switch "<q>" | bt | done [q] | snooze "<q>" [days] | compact | here (default) | all
```

### Install threads

```
/plugin marketplace add enkr1/claude-code-skills
/plugin install enkr-skills@enkr-skills
```

Then restart Claude Code. The plugin wires threads' two hooks itself through `hooks/hooks.json`: `UserPromptSubmit` recalls this chat's open threads each turn, and `PreCompact` brings them back on the first turn after a compaction. Plugin hooks reach the model from Claude Code 2.1.326 ([claude-code#12151](https://github.com/anthropics/claude-code/issues/12151)), so on an older version use the linked install below.

> **Linked or copied into `~/.claude/skills` instead?** Run `node ~/.claude/skills/threads/install.mjs` once: it adds the same two hooks to your `settings.json` (backed up, append-only, idempotent) and does nothing under a plugin install, so the hooks never run twice. To uninstall, delete those two hook blocks. If you ran it on a plugin install before 1.2.0, delete the threads hook it added, since the plugin now wires its own.

### Statusline (optional)

threads ships a one-line "where am i" for the Claude Code statusline (`statusline/threads-statusline.mjs`). To show it, add this to your statusline script, passing the chat's `session_id`. The path is the plugin's marketplace copy, which keeps its place when the plugin updates (linked or copied into `~/.claude/skills`, use `~/.claude/skills/threads/statusline/threads-statusline.mjs`):

```bash
SID=$(jq -r '.session_id // empty')
TH=$(THREADS_SESSION="$SID" node ~/.claude/plugins/marketplaces/enkr-skills/skills/threads/statusline/threads-statusline.mjs 2>/dev/null)
if [ -n "$TH" ] && [ "$TH" != "threads: idle" ]; then printf "\n%s" "$TH"; fi
exit 0
```

> **The `exit 0` is not optional.** If a statusline script exits non-zero, Claude Code blanks the entire bar. A trailing `&&` chain that short-circuits when there is nothing to show is an easy way to exit 1 by accident, so always end the script with `exit 0`. If `node` is not on the statusline's PATH (for example under nvm), use the absolute node path.

Local-first: state is a single JSON file at `~/.claude/threads.json`. No network, no account.

---

## ✦ commit: gitmoji + conventional commits

| Skill | Description |
|-------|-------------|
| [commit](skills/commit/SKILL.md) | Gitmoji + conventional commits with anti-AI-signature rules |

Enforces a clean, single-line format `<emoji> <type>(<scope>): <description>`, with a "Must Look Human" section that strips `Co-Authored-By` and "Generated with Claude Code" so commits read like you wrote them.

```
✨ feat(auth): add OAuth2 PKCE flow for mobile clients
🐛 fix(api): prevent race condition on concurrent profile updates (#163)
```

---

## ✦ comprehensive-review: a staff-engineer ship gate

Not another code reviewer, it **composes** the built-in `/code-review` and adds what it lacks. Run it before you ship:

1. **Design review** (when no code exists yet), critique the approach before you build. `/code-review` cannot do this.
2. **Code review**, delegates the diff to `/code-review` (its effort tiers, cloud review, `--fix`).
3. **Self-verify**, every finding must survive being argued against, so it does not cry wolf.
4. **Verdict**, one decision: REJECT / NEEDS WORK / APPROVE, plus what is blocking ship.

For a raw diff review, call `/code-review` directly. Use this when you want design judgment plus a go/no-go.

---

## ✦ council: llm-council without OpenRouter

[Karpathy's llm-council](https://github.com/karpathy/llm-council) gets a better answer by asking four different models, letting them rank each other blind, and having a chairman synthesise. That needs API credit on top of your subscription. council runs the same three stages on Claude subagents alone:

1. **Seats answer blind.** The chairman pulls context once into a brief with no lean in it, then 3 to 5 seats answer in parallel, each from an assigned stance (sceptic, steelman, pre-mortem, track record, maintainer, cold reader, ...).
2. **Anonymised critique.** Each seat critiques and ranks the others as Response A, B, C. It never sees its own answer, because same-model seats recognise themselves.
3. **Verdict, not a blend.** One call, a ledger of every split and how it was settled, the ranking tally, and the one fact that would flip it. Unanimous seats get flagged as one opinion counted N times.

Stances replace model diversity, which is the honest limit: same-model seats share blind spots. Add "with gemini" (or any non-Claude CLI) for one genuinely different seat, sent a brief stripped of personal detail. About 2N+1 calls per run, invocation-only (`/council <decision>`).

---

## ✦ md2pdf: Markdown → print-ready PDF

No LaTeX, no fiddling. One command turns a `.md` into a clean PDF, using pandoc plus a headless Chromium renderer (the same engine your browser prints with).

```bash
md2pdf.sh answers.md submission.pdf   # explicit output
md2pdf.sh notes.md                    # → notes.pdf next to it
md2pdf.sh a.md b.md c.md              # batch, each → its own .pdf
```

Built for graded submissions: it **warns on em dashes** (the AI tell), **reports the page count** and flags going over 2 pages, and auto-detects whatever Chromium-family browser you have (`CHROME_BIN` to force one). Restyle every PDF by editing a single `scripts/md2pdf.css`.

---

## ✦ github-pr: one PR skill for the whole flow

You don't have a "PR to dev" skill and a separate "release to main" skill. You have **one** skill that reads the branch you're on and picks the pipeline for you:

```
/github-pr
  ├─ on a feature branch  →  FEATURE pipeline  →  PR to your integration branch (dev)
  ├─ on the integration branch  →  RELEASE pipeline  →  draft PR to main
  └─ on main  →  refuses (nothing to PR from here)
```

The **FEATURE** pipeline is a finish line with hard gates between phases, each must pass before the next:

```
simplify → review → tests → verify → E2E → commit → PR → close issue → watch deploy
```

It detects what your project actually supports (i18n, skeleton components, unit tests, lint, a browser for E2E) and only runs the checks that apply, so the same skill drops into a plain repo or a batteries-included one. Bug-fix PRs get a **hard gate**: reproduce the break, then confirm it gone on a running build, never ship a fix on "looks right."

The **RELEASE** pipeline cuts a `dev → main` PR: analyses the commit range, handles the changelog the way *you* configure (`auto` = let CI generate notes, `manual` = maintain a `CHANGELOG.md`, or `none`), verifies every commit made it into the PR body, and opens it as a draft so a human still holds the merge.

Why one skill instead of two: **every PR comes out identically shaped.** Gitmoji-first title, the right base branch, assignee, label, reviewer, a consistent body template, and a hygiene pass (no em dashes, no leaked names) all live in one place, so they can't drift apart the way two copies do.

Config-driven and credential-free (your own `gh auth`). Everything project-specific, app directory, branch names, locales, deploy-watch command, lives in a gitignored `config.json`; copy `config.example.json` and fill in your own. Pairs with [**github-issue**](skills/github-issue/SKILL.md), it closes the linked issue and sets its board fields when the PR merges.

## Contributing

Skills that solve real problems are welcome.

1. Fork this repo
2. Create `skills/<your-skill-name>/SKILL.md` ([Agent Skills Spec](https://github.com/anthropics/skills/blob/main/spec/skill-authoring.md))
3. Open a PR describing the problem it solves, example usage, and why it beats doing it by hand

**Quality bar:** opinionated (take a stance), compact (under 500 words; reference docs in a `references/` subdir), no secrets, and actually tested across sessions.

## Prior art and inspiration

threads is far from the first to think about this. With thanks to the work it learned from or shares ideas with:

- **[Discovery Trees](https://softwareascraft.com/adhd/discovery-trees-visualizing-tasks/)** articulate the ADHD branching-task pattern (branch off a tangent, return to the parent when it is done). That is the mental model threads automates.
- **[Beads](https://github.com/steveyegge/beads)** by Steve Yegge treats a dependency graph as agent memory, the bar for durable, agent-owned task state.
- **[Task Master](https://github.com/eyaltoledano/claude-task-master)** and **[Claude Code PM](https://github.com/automazeio/ccpm)** are prior art for task management inside Claude Code.
- Claude Code's **[hooks](https://code.claude.com/docs/en/hooks)** (`UserPromptSubmit` context injection) are what make the every-turn reinjection possible.

Missed an attribution? Open an issue and I will add it.

## License

MIT
