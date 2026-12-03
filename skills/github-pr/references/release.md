# §B — RELEASE mode (integration branch → release branch)

Cut a release PR from integration to release. Config `release.*` drives changelog handling, title, and draft.

## Pre-flight
```bash
git fetch origin <integration> <release>
git log <release>..<integration> --oneline        # commits to ship
git diff <release>..<integration> --stat | tail -1 # stats
```
Nothing ahead → ABORT ("release is up to date with integration").

## Step 1 — Changelog (per `release.changelog`)
- **`auto`** — CI generates release notes; **skip the manual changelog step entirely** (do NOT hand-write one). Proceed to Step 2.
- **`manual`** — append an entry to `release.changelog_path`, grouped by type (✨ Features / 🐛 Fixes / 🔒 Security / 🎨 Improvements / ⏪ Reverts / 📊 Stats), then commit + push it to integration:
  ```bash
  git add <changelog_path> && git commit -m "📝 docs(changelog): <summary>"
  ```
  Then push in its own Bash call, because a PreToolUse push guard judges the repo before the command runs and cannot see a commit made earlier in the same command:
  ```bash
  git push origin <integration>
  ```
- **`none`** — no changelog.

## Step 2 — Create the release PR
```bash
gh pr create --base <release_branch> --head <integration_branch> \
  --title "<release.title_prefix><Theme 1>, <Theme 2> & <Theme 3>" \
  --assignee <assignee> [--draft if release.draft] --body "..."
```
Body: summary · what's-new grouped by theme (with `#issue` refs) · stats table · collapsible full commit list grouped by type (`feat`/`fix`/`fix(security)`/`style`/`refactor`/`revert`/`docs`) with 7-char SHAs · **`Closes #N` lines for every shipped open issue (see Step 2a)** · **Release Regression Gate sign-off** (see Step 2b) · **expiring-scaffolding list** (see Step 2c). **No AI-signature trailer.**

## Step 2a — Collect closing issues (MANDATORY — this is where dev-line issues actually close)
GitHub only auto-closes an issue when a `Closes #N` keyword lands on the **default branch** (`release_branch`). Feature→integration PRs carry `Closes #N`, and where config sets `close_sweep`, that sweep already closed those at dev-merge, since closed = on `dev`. This step is the backstop for anything the sweep missed (older than its window, or a project without a sweep): the release PR body lists `Closes #N` for every issue in the range that is still OPEN. Do not rely on the per-commit `Closes` or the `#issue` refs in the what's-new section (refs alone don't close).

Build the list mechanically, never by eyeballing subjects (a `(#N)` in a subject is often a **PR** number, not an issue). Harvest from **two** sources and union them — the branch name is the reliable one, commit prose is the backfill:

```bash
# SOURCE 1 (primary, structured): issue number from every merged-PR branch in the range.
# Branch convention is {action}/{issue-number}-{context}, so the number is in the ref
# even when a commit forgot to cite it. This is what makes a missed `Refs #N` HARMLESS
# instead of silently invisible.
PR_NUMS=$(gh pr list --repo <owner/repo> --base <integration> --state merged \
  --json headRefName --jq '.[].headRefName' \
  | grep -oiE '^[a-z]+/([0-9]+)' | grep -oE '[0-9]+')
# (scope to the release window with --search "merged:>=<date-of-last-release>" if the list is long)

# SOURCE 2 (backfill): #N cited anywhere in the commit range — catches direct-to-dev
# commits (CSS/copy) that never went through a branch/PR but still reference an issue.
LOG_NUMS=$(git log <release>..<integration> --format="%s%n%b" | grep -oiE '#[0-9]+' | tr -d '#')

# UNION, dedupe, keep only OPEN ISSUES (drops PRs — gh issue view fails — and closed issues).
for n in $(printf '%s\n%s\n' "$PR_NUMS" "$LOG_NUMS" | sort -un); do
  st=$(gh issue view "$n" --json state --jq .state 2>/dev/null) && [ "$st" = "OPEN" ] && echo "Closes #$n"
done
```

**Non-feature veto (human confirm — do NOT auto-close blindly).** An OPEN issue in the range whose deliverable never reaches prod is NOT closed by shipping code — a research verdict, a test-checklist doc, an investigation task. Signal: its commits in the range touch only `docs/`/`*.md`, no runtime code. For each such issue, keep it as `Refs #N`, not `Closes #N`, and say why in the PR body. When unsure whether an issue is prod-shipping, surface it and ask rather than auto-closing (a wrong close is prod-visible and needs manual reopen). Ref: #988/#1008 stayed open through a release on purpose (2026-07-16).

Append the resulting `Closes #N` lines to the **end** of the PR body (one per line, blank line before the block). After create, **verify** GitHub registered them:
```bash
gh pr view <N> --json closingIssuesReferences --jq '.closingIssuesReferences[].number'
```
The printed set MUST equal your intended-close list (open shipping issues minus the non-feature veto). Empty when you expected closes = the keywords didn't parse (wrong base branch, or `Ref`/bare `#N` instead of `Closes`) — fix the body.

## Step 2b — Embed the Release Regression Gate / RRG (if `release.regression_gate` configured)
When `release.regression_gate` is set, append this exit-criteria block to the PR body verbatim (link the configured `doc` / `human_doc`; head it with `release.regression_gate.name` if set, e.g. "RRG"). This is the release's exit criteria: the goal is to confirm **no existing feature regressed as new features ship**.
```markdown
## ✅ RRG: Release Regression Gate (exit criteria — must all pass before merge)
Full steps: `<release.regression_gate.doc>` (🤖 bot) + `<release.regression_gate.human_doc>` (🤚 human)
- [ ] Pre-flight passed locally: `npx tsc --noEmit` + `npx eslint src` + `npm run build` (GitHub Actions is disabled org-wide for billing, so "CI green" is unsatisfiable and is NOT a gate; local verification is the gate)
- [ ] 🤖 Chrome MCP bot track run on the dev deploy — all P0 flows pass
- [ ] 🤚 Human track run (record audio, snap photo, upload, OAuth, payment, PWA) on iOS + Android + desktop
- [ ] Interaction matrix re-tested for every surface this release touched (correlated-bug check)
- [ ] Zero P0 regressions open
```

## Step 2c: List expiring scaffolding (informational, never a blocker)
The working model is: ship to integration so the team can look at it there, then clean up on the way to release. That keeps most demo scaffolding switch-free, which is the right default. Its weak point is that "then clean up" is a step someone has to remember, and a release carries a hundred-plus commits. This step replaces the memory with a grep.

Scan for the markers the codebase already uses, then split by path: the two halves ask different questions:

```bash
# Everything carrying an expiry marker.
HITS=$(grep -rniE "throwaway|delete once|remove once|TEMP HACK" src \
  --include="*.ts" --include="*.tsx" -l 2>/dev/null | sort -u)
# A: unlinked prototype routes. Safe to leave; delete when convenient.
echo "$HITS" | grep -E "/dev/" 
# B: shipping code. Each carries a condition; check whether it has now been met.
echo "$HITS" | grep -vE "/dev/"
```

Append to the PR body. Collapse a whole prototype tree to one line (five files under one `/dev/*` route is one decision, not five), and quote each B-half line's stated condition so the reviewer can judge it without opening the file:

```markdown
## 🧹 Expiring scaffolding (informational: none of this blocks the merge)
**Unlinked prototypes** (safe to ship; delete when convenient)
- [ ] `src/app/[locale]/dev/<route>/`: <what it was for>

**In shipping code** (each has a trigger; has it fired?)
- [ ] `path/to/file.ts:<line>`: "<the condition quoted from the comment>"
```

Never auto-delete and never gate the release on it. A reviewer decides per line. The point is that the list is in front of them, not that anything is enforced.

**When a gate beats this list.** Stand-in content a real user cannot distinguish from real output does not belong in this flow at all: it should be gated in code (hostname check, not `NODE_ENV`; the Vercel integration deploy is a production build). Reserve that for cases where a leak would mislead someone about a real person or real money. Everything milder rides this list.

## Step 3 — Verify completeness
Cross-check every commit is represented:
```bash
comm -23 <(git log <release>..<integration> --format="%h" | sort) \
         <(gh pr view <N> --json body --jq '.body' | grep -oE '[a-f0-9]{7}' | sort -u)
```
Any missing SHA → update the PR body.

## Step 4 — Draft + hand off
If `release.draft`: PR is draft (review gate). If `release.native_automerge` is false (default), **do NOT enable auto-merge** — leave it for manual review/merge. Optionally watch the release deploy (feature.md Phase 9 with `{branch}`=release, if `"release"` ∈ `deploy.watch_on`).

**Tag (if `release.tag` is `manual`):** right after the release PR merges, cut the tag and GitHub Release per [release-tag.md](release-tag.md). `auto` means a CI workflow does it; `none` skips.

**Regression-gate hold (if `release.regression_gate.block_until_checked`):** the release PR MUST stay a draft until every box in the Step 2b exit-criteria block is ticked. Never mark it ready-for-review, never enable auto-merge, and never merge it while any gate box is unchecked. Server-side branch protection is unavailable on this GitHub plan, so this hold IS the gate — do not bypass it. On hand-off, tell the human: "Release is drafted and held by the Regression Gate. Walk `<doc>` + `<human_doc>`, tick the boxes, then mark ready and merge."
