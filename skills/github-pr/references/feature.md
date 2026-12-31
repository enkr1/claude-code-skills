# §A — FEATURE mode (feature branch → integration branch)

Pipeline: **simplify → review → tests → verify → E2E → commit → PR → close issue → watch deploy.** Hard gates between phases; each must pass before the next.

## Pre-flight (abort if any fail)

1. **On a feature branch.** Not `integration_branch`/`release_branch` (routing already guaranteed this).
2. **Rebase on latest integration.** `git fetch origin <integration>` → `git rebase origin/<integration>`. Conflicts → STOP, surface to user. Stale code = false confidence.
3. **Has changes.** `git status --short` + `git log <integration>..HEAD --oneline`. Nothing to submit → ABORT.
4. **Existing PR?** `gh pr list --head "$BRANCH" --base <integration> --json number,url`. If found → Phase 7 **updates** it, not create.
5. **Linked issue.** Extract first number from branch name; `gh issue view N` to verify. Valid → store for Phase 8; else Phase 8 auto-skips.
6. **Detect capabilities** (check once, enforce throughout). A check is auto-skipped with a note if the capability is absent:

   | Capability | Detect | Enforces |
   |------------|--------|----------|
   | i18n | `next-intl`/`i18next` in `package.json`, or a `messages/` locale dir | Phase 2 i18n audit + key parity |
   | Skeletons | `grep -rl "Skeleton" src/` finds `*Skeleton` | Phase 2 skeleton sync |
   | Unit tests | `vitest`/`jest` in `package.json` | Phase 3 write tests |
   | Lint | `eslint` in `package.json` or `.eslintrc*` | Phase 4 lint |
   | E2E/UI | changed `.tsx` with JSX | Phase 5 browser test |

Track a per-phase status (`done`/`skipped`/`failed`) for the final summary.

## Phase 1 — Simplify (`--skip-simplify`)
Invoke the `simplify` skill (if present): diff → parallel reuse/quality/efficiency review → fix valid issues. Re-run once if fixes applied (max 2 iterations). No `simplify` skill available → skip with note.

## Phase 2 — Review (`--skip-review`)
Invoke `comprehensive-review` (if present); it produces a Critical/Major/Minor report. Plus, when the capability was detected in pre-flight (NOT skippable when detected):

- **2a. i18n audit** — every changed `.tsx`: hardcoded user-facing string (JSX text, `placeholder`, `aria-label`, toast, error) not going through the i18n system → **Major**, must fix. When fixing, add the key to **all** `i18n_locales`.
- **2b. i18n key parity** — extract keys from each locale in `i18n_locales`, diff against the first (source of truth). Missing key → **Major**.
- **2c. skeleton sync** — changed component whose layout/structure changed AND has a `*Skeleton` → skeleton must be updated → **Major**.

Critical/Major (incl. i18n/skeleton) → fix, re-review (max 2). Minor-only → log in PR body, proceed. Pass = APPROVE, or NEEDS WORK with only Minor left.

## Phase 3 — Write tests (`--skip-tests`)
Write tests only for changed logic that guards data, money, permissions or a contract; never for markup, classNames, aria, element presence or layout (a UI test that goes red because the UI changed on purpose is deleted, not fixed). For such a file (excluding `.test.`/`.spec.`): find its test counterpart; create if missing, extend if the changed function is uncovered. Read sibling tests first to match the project's patterns. Test **behavior** — happy path, edge cases (empty/null/boundary), error handling. **Mock shapes must match real API responses** (fake-passing tests are worse than none).

**⚠️ Running tests: the change's own new or changed test files run red then green without asking, plus any other file the change could break; never the full suite locally.** Otherwise rely on `verify.typecheck` and say plainly in the PR body which tests were not run. Respect `test_policy`:
- `single-file-or-ci` (default): run **only the specific new/changed test file(s)** via `verify.test` with `{file}` substituted — **never** the whole suite locally (a large `vitest`/pool-workers suite melts RAM). If you can't isolate to a file, **defer to CI** and note it; don't run the full suite.
- `full`: the project's suite is safe to run locally — run `verify.test` without `{file}`.

Auto-skip when changes are purely config/docs/styles (no testable logic).

## Phase 4 — Verify (gate: all green)
Run in `app_dir`, in parallel where possible: `verify.typecheck`, `verify.lint`, `verify.build`, and (per `test_policy`) the change's own test files plus any wider run the owner asked for. Any fail → read error, fix, re-run failed check only (max 2 attempts, then STOP + surface).
- **4b. Security** — if `package.json`/lockfile changed: `npm audit --production`. Critical/High → **Major**, resolve or justify. Moderate/Low → note in PR body.
- **4c. Bundle delta** — if build output jumps >10%, note in PR body (informational, not a gate).
- **4d. Name the env you observed.** Before marking verify green, state which environment you checked (local dev / prod). A green `tsc`/`lint`/`build` is not observation. For non-`.tsx` changes that have a runtime surface (API route, script, backend logic, migration) and so skip Phase 5, actually exercise the changed path there (hit the endpoint, run the script) and report what you saw — never infer "works" from a clean build.

## Phase 5 — E2E browser test (`--skip-e2e`)
Auto-skip if no `.tsx` changed. **🚨 HARD GATE for bug-fix PRs (gitmoji 🐛 / label bug / branch `fix/*`): NOT skippable.** A bugfix must **reproduce the broken behavior, then confirm it gone on a real running build** before merge — green tsc/lint/build is not proof. Prefer the live deploy via Chrome MCP (reaches authed pages while the user's session is live; clear the service-worker + caches first so you test the fresh bundle), else have the user click through. State before (broken) and after (working) explicitly. Can't verify → STOP, don't merge on plausibility. (Born from a "fix" that shipped, merged, and deployed green without fixing the bug.)

Use Chrome MCP directly: new tab → navigate to affected pages → `read_page` renders → `read_console_messages` (no errors) → `read_network_requests` (no 4xx/5xx) → `gif_creator` evidence. Failures → fix, re-run (max 2).

## Phase 6 — Commit
Invoke the `commit` skill and follow it: a subject of 72 characters at most, a body with the context the diff cannot show, only relevant files staged, **no AI-signature trailer**. Nothing uncommitted → skip.

## Phase 7 — PR to integration
```bash
git push -u origin "$BRANCH"
```
Existing PR → `gh pr edit <N> --body ...` (and ensure `CC-local` is present — see below). Else create with **every required field** (this is what keeps PRs uniform):
```bash
gh pr create --base <integration_branch> --title "<gitmoji title>" \
  --assignee <assignee> [--reviewer <reviewer>] --label <type> --label CC-local --body "..."
```
`gh pr create` has NO `--json` flag (it errors and creates nothing): it prints the PR URL on success, so take the number from that URL, or run `gh pr view <url> --json number,state` after. Check a gh flag with `gh <cmd> --help` before using it, never assume `--json` exists. Labels are lowercase (`cc-local`, `ui/ux`): list them with `gh label list` first.
**ALWAYS add `--label CC-local`** (unless a human is running it) — a CC session opened
this PR, so it carries the CC-env label for the same traceability the linked issue has.
This was missed repeatedly; the PR is CC-generated just like the issue. Verify `CC-local`
is on the PR after create/edit — eyeball it, same rule as `issue.py start`.
**Title MUST start with a gitmoji** and stay under ~70 chars, derived from the branch commits. Body template:
```markdown
## Summary
- <what changed>

## Review
**Verdict:** <🔴 REJECT / 🟡 NEEDS WORK / 🟢 APPROVE> (or "Skipped")
<key findings>

## Test Coverage
- New tests: <count or "None needed"> · Files: <list>

## Verification
- [x] Type check · [x] Lint · [x] Build · [x] Tests (single-file/CI, or "not run") · [x] E2E (or "Skipped — no UI")

## Minor Issues (deferred)
<list or "None">

Closes #<issue>
```

**On `Closes #<issue>` here:** "closed" means "on `dev`", not "in prod" (decided 2026-09-24, reaffirmed 2026-09-29: `dev` is where all testing happens and an issue is a task ticket, not a dependency gate). GitHub only fires the keyword on the default branch, so a merge into `dev` does not close anything by itself. When config sets `close_sweep`, a sweep closes it instead: that script, run by your own SessionStart hook, closes each open issue named by `Closes|Fixes|Resolves #N` in a PR merged into `dev`, whoever merged it and wherever (2026-09-29, after hand-merged PRs left their issues open because Phase 8 only runs when this session merges). So write the keyword exactly (`Closes #N`, no backticks or line break before `#N`), use `Refs #N` for partial work that must stay open, and split a blocked backend half into its own backend-repo issue rather than holding the frontend issue open. RELEASE §B Step 2a still re-collects any stragglers.

**Tag `reviewed` (bright-green label) on the ISSUE** (and the PR). Reaching
Phase 7 means Phases 1–6 (simplify → review → tests → verify → E2E) all passed,
so mark the work review-gate-cleared:
```bash
gh issue edit <issue> --add-label reviewed   # PRIMARY: the issue is what the user scans for "ready to close"
gh pr edit <N> --add-label reviewed           # also mark the PR artifact
```
Because this skill stops at the open PR in review-gated mode (Phase 8 runs only
when the user says merge), a `reviewed` label on the still-OPEN issue is the
at-a-glance "reviewed, ready to close" signal on the board. Distinct from `done`
(= merged + closed). Do NOT add `reviewed` when review/verify was skipped or
NEEDS-WORK findings remain — the label must mean the full gate actually passed.

## Phase 8 — Issue lifecycle (`--skip-issue`)
Auto-skip if no linked issue. Else, **only when the user wants it merged** (this skill stops at an open PR by default if you're operating in review-gated mode — see the hard rules):
```bash
gh pr merge <N> --squash --delete-branch
<issue_helper> end <issue>          # sets end/target date, verifies fields (if issue_helper set)
gh issue close <issue> --comment "Shipped in PR #<N>. <pipeline table>"   # with close_sweep set, the sweep also catches merges done outside a session
git checkout <integration> && git pull && git branch -d "$BRANCH"
```

## Phase 9 — Watch deploy (non-blocking)
Only if the PR was merged AND `deploy.watch_cmd` is set AND `"integration"` ∈ `deploy.watch_on`. Run `deploy.watch_cmd` (with `{branch}`=integration) in the **background** so it self-notifies; print the summary immediately with `deploy: ⏳ watching`. Relay one line when it lands (`✅ <sha>` + URL) or surface the failing log URL immediately (a red integration deploy blocks the team). No `deploy.watch_cmd` → skip silently.
