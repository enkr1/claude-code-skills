---
name: github-pr
description: One PR skill for the whole feature→integration→release flow. Reads the current branch and auto-routes — a feature branch runs the finish pipeline (simplify→review→tests→verify→E2E→commit→PR→close issue) to the integration branch; the integration branch runs the release pipeline (changelog→commit→draft PR) to the release branch. Pairs with the github-issue skill. Triggers on "/github-pr", "submit to dev", "PR to dev", "release PR", "merge to main", "dev → main", or when done with a feature/fix.
---

# /github-pr — Auto-routing PR pipeline

One skill, two pipelines, selected by the branch you're on. No credentials: auth is your own `gh`.

## 0. Load config + route

```bash
# Config lives next to this skill (copy config.example.json → config.json).
CFG="${CLAUDE_SKILL_DIR}/config.json"   # read every value with a default fallback
BRANCH=$(git branch --show-current)
```

Read `config.json` (fall back to `config.example.json` defaults for any missing key):
`app_dir` (default `.`), `integration_branch` (default `dev`), `release_branch` (default `main`),
`assignee`, `reviewer`, `close_sweep`, `verify.*` commands, `test_policy`, `i18n_locales`, `deploy.*`, `release.*`.

**Route by branch:**

| Current branch | Route | Pipeline |
|----------------|-------|----------|
| `release_branch` (e.g. `main`) | **ABORT** | "You're on the release branch. Nothing to PR from here." |
| `integration_branch` (e.g. `dev`) | **RELEASE** | integration → release (§B) |
| anything else (feature/fix) | **FEATURE** | feature → integration (§A) |

Announce the route: `github-pr: FEATURE mode (branch → dev)` or `github-pr: RELEASE mode (dev → main)`.

## Flag parsing (FEATURE mode)

- `--skip-simplify` / `--skip-review` / `--skip-tests` / `--skip-e2e` / `--skip-issue` — skip that phase. Combinable.
- `--draft` — open the PR as draft (RELEASE mode defaults to draft when `release.draft` is true).

---

# §A — FEATURE mode (feature branch → integration branch)

Pipeline: **simplify → review → tests → verify → E2E → commit → PR → close issue → watch deploy**, hard gates between phases. Read [references/feature.md](references/feature.md) IN FULL before starting; do not run it from memory. It holds pre-flight, Phases 1-9, the PR body template and the `gh pr create` rules (no `--json` flag, lowercase labels, `--label cc-local`).

---

# §B — RELEASE mode (integration branch → release branch)

Cut the release PR from integration to release (changelog → `Closes #N` collection → RRG block → draft PR). Read [references/release.md](references/release.md) IN FULL before starting. Never merge a release PR, and keep it a draft while any RRG box is unticked.

---

# Shared hard rules

- **Uniform PR fields, always:** gitmoji-first title, `--assignee`, `--label`, correct `--base`, `--reviewer` when configured. This is the whole point of one skill — every PR comes out identically shaped.
- **No AI-signature trailer** in any commit or PR body (no `Co-Authored-By`, no "Generated with Claude Code").
- **Tests**: the change's own test files run red then green without asking; a wider run only when the owner said run tests, and never the full suite locally unless `test_policy: full` (single file or defer to CI). Say plainly which tests were not run.
- **Stop at the open PR by default; the human is the merge gate.** Only merge/close (Phase 8 merge) when the user has said to, or the project's flow explicitly auto-merges feature PRs. Never merge a release PR.
- **Bug-fix PRs must be reproduced-then-verified on a running build** (Phase 5 hard gate), never shipped on source plausibility.
- **`git add <explicit paths>` only** — never `git add .`/`-a` (sweeps unrelated files).
- **Pre-flight hygiene** on PR title + body before creating: no em-dashes, no leaked team-member names / git-author names (use roles), only the configured `assignee` handle.

## On disk
- `skills/github-pr/SKILL.md`: this skill. `config.json` (gitignored) holds your project values; copy it from `config.example.json`.
- Composes `simplify`, `comprehensive-review`, `commit`, and (if configured) a `github-issue` helper. **Degrade rule:** a missing composed dep → skip that phase with a note, never hard-fail the pipeline.
