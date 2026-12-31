#!/usr/bin/env bash
# Pop a doc off the queue, append one line to it, swap a section body with --replace, or ack a finished doc into done/ once every open bullet is disposed.
# Exists so a running session can record a fact without Reading the whole doc back into context.
# The one copy lives in the public enkr1/claude-code-skills repo (skills/enqueue/scripts/hd.sh): an edit here is an edit there.
set -euo pipefail

Q="${HD_QUEUE:-${HOME}/.claude/handoffs}"

usage() {
  cat >&2 <<'EOF2'
usage: hd.sh <slug> <section> [--replace] <text...>
       hd.sh ack <slug> [--swept]
       hd.sh promote <slug> '<the user's ask, verbatim>'
       hd.sh pop [<slug>]
       hd.sh list
       hd.sh branches <file>
  section: decision | state | deadend | question | pointer | next | why | preflight
  Appends "- <text>" to the end of that section of the handoff doc matching <slug>, whether it sits in the queue or in drafts/.
  --replace (next, preflight): write <text> verbatim as the section body, up to the first **Done when:** / **Authority:** / **Branch:** line or next ## heading.
  If <text> carries its own **Done when:** line the old trailers go too, so the whole section is rewritten.
  ack: moves the doc to done/ once every bullet under ## Open questions and ## Still open starts with DONE, MOVED <target> or DROPPED <reason>; otherwise prints the unmarked bullets and exits 1.
  branches: prints the hold/ branches the doc names that still exist, in this repo or any repo it gives a path to; a draft holding one never expires.
  ack branches: every hold/ branch the doc names is deleted by then, or carries KEEP <branch> <reason>; otherwise lists them and exits 1.
  ack sweep: when the doc points at a docs/feature-*.md, it needs a **Sweep:** line, and ack refuses (exit 1) on any line in that repo's docs/ (superpowers/, user-research/, plans/ and dated files skipped) carrying a Sweep word or the feature slug within 100 chars of not built / unbuilt / not designed / deferred / refused / parked, or on a line headed by one; --swept passes the lines still true and logs to logs/swept.txt. The sweep fails closed: when find or awk exits non-zero on any docs file, ack names that path, shows the tool's error and refuses (exit 1), --swept or not, and awk runs under LC_ALL=C so the caller's locale cannot change the hits. A relative pointer resolves against HD_REPO, else the current git toplevel.
  promote: the only way into the queue. Refuses unless the quote asks to queue (enqueue / enq / q it / queue this / handoff / later / tomorrow / 交接 / 明天 / 下次 / 下一次, or a short yes such as 放, 好 or ok typed as the very next message after a question of Claude's that names the queue) and appears in a message the user typed (sent normally or mid-turn, or an AskUserQuestion answer) in a transcript from the last two days, and refuses at the 20-item cap. Records **Asked:** in the doc and the name in logs/admitted.txt.
  Done when gate: promote and any write carrying a **Done when:** line refuse one that names the owner (his answer, pick, look), a deploy, promotion or prod proof, or never says where the work lands (origin/<branch>, main, pushed); pop only prints the reason.
  pop: takes the head of the queue, or <slug>, off it into drafts/ at once (a fresh 72h idle clock, any legacy **Claimed:** line dropped), so no other session can pick it; the move is the lock. ack it once the work lands; unfinished, it expires from drafts/ unless the user's enq promotes it again. A <slug> already in drafts/ prints its path and exits 0.
  list: the queue in pick order, file names only; drafts/ and done/ are not the queue.
  Fails closed if the slug matches zero or more than one doc. HD_QUEUE overrides the queue directory, HD_TRANSCRIPTS the transcript root.
EOF2
  exit 2
}

CAP=20
store() {
  if [ ! -s "$tmp" ]; then
    printf 'hd: refusing to write an empty document over %s\n' "$doc" >&2
    exit 1
  fi
  cat > "$doc" < "$tmp"
}

resolve_doc() {
  shopt -s nullglob
  matches=( "$Q"/p[0-3]-*-"$slug".md "$Q"/drafts/p[0-3]-*-"$slug".md )
  shopt -u nullglob
  if [ "${#matches[@]}" -eq 0 ]; then
    printf 'hd: no handoff doc matching slug %s in %s\n' "$slug" "$Q" >&2
    printf 'hd: OPEN one first, this script never creates a doc\n' >&2
    exit 1
  fi
  if [ "${#matches[@]}" -gt 1 ]; then
    printf 'hd: slug %s is ambiguous across %d docs:\n' "$slug" "${#matches[@]}" >&2
    printf '  %s\n' "${matches[@]}" >&2
    exit 1
  fi
  doc="${matches[0]}"
}

sweep_failed() {
  printf 'hd: refusing to ack %s, the docs sweep failed on %s (exit %s, the error is above), so stale lines there could not be checked\n' "$(basename "$doc")" "$1" "$2" >&2
  printf 'hd: make that path readable or fix what the tool reported, then ack again; --swept cannot pass a sweep that did not run\n' >&2
  exit 1
}

# Landed is done: a Done when that waits on the owner or on anything after the push leaves shipped work queued.
DW_OWNER='(^|[^A-Za-z])(owner|he|him|his|the user)([^A-Za-z]|$)'
DW_AFTER='deploy|promot|(^|[^A-Za-z])(on|in) prod([^A-Za-z]|$)|prod read'
DW_LANDS='origin/|(^|[^A-Za-z])(main|pushed)([^A-Za-z]|$)'

held_branches() {
  local doc="$1" names repos b r
  names="$(grep -oE 'hold/[A-Za-z0-9._-]*[A-Za-z0-9]' "$doc" | sort -u || true)"
  [ -n "$names" ] || return 0
  repos="$(
    { if [ -n "${HD_REPO:-}" ]; then printf '%s\n' "$HD_REPO"; else pwd; { grep -oE '(~|/)[A-Za-z0-9_./-]+' "$doc" || true; } | sed -E "s#^~#$HOME#; s#[.]+\$##"; fi; } | sort -u |
      while IFS= read -r r; do
        [ -d "$r" ] || r="$(dirname "$r")"
        [ ! -d "$r" ] || git -C "$r" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true
      done | sort -u
  )"
  for b in $names; do
    if grep -qE "KEEP $b [^[:space:]]" "$doc"; then continue; fi
    while IFS= read -r r; do
      if [ -n "$r" ] && git --git-dir "$r" show-ref --verify --quiet "refs/heads/$b"; then printf '%s\n' "$b"; break; fi
    done <<< "$repos"
  done
}

done_when_of() { printf '%s\n' "$1" | grep -m1 '^\*\*Done when:\*\*' || true; }

done_when_why() {
  local dw="$1" why=""
  [ -n "$dw" ] || return 0
  if printf '%s' "$dw" | grep -qiE -- "$DW_OWNER"; then why="waits on the owner"; fi
  if printf '%s' "$dw" | grep -qiE -- "$DW_AFTER"; then why="${why:+$why, }waits on a deploy, promotion or prod proof"; fi
  if ! printf '%s' "$dw" | grep -qiE -- "$DW_LANDS"; then why="${why:+$why, }never says where it lands"; fi
  printf '%s' "$why"
}

done_when_gate() {
  local dw="$1" why
  why="$(done_when_why "$dw")"
  [ -n "$why" ] || return 0
  printf 'hd: refusing to %s %s: its **Done when:** %s\n  %s\n' "$2" "$3" "$why" "$dw" >&2
  printf 'hd: landed is done, so name where it lands (pushed to origin/<branch>) and the checks that gate the push; never his answer, pick, look or QA, a deploy, a promotion or a prod proof. Rewrite that line, then run this again\n' >&2
  return 1
}

JQ_TEXT='
def txt: if type == "string" then . elif type == "array" then (map(select(.type == "text") | .text) | join("\n")) else "" end;
def typed:
  if test("<command-name>") then
    ((capture("<command-name>(?<n>[^<]*)</command-name>") // {n: ""}).n) + " " + ((capture("<command-args>(?<a>[^<]*)</command-args>") // {a: ""}).a)
  elif startswith("<") or startswith("Another Claude session") then ""
  else . end;
'
ASKED_JQ="$JQ_TEXT"'
def answered: if type == "array" then (map(select(.type == "tool_result") | .content | txt | select(startswith("The user answered") or startswith("Your questions have been answered"))) | join("\n")) else "" end;
def queued: select(.type == "attachment" and .isSidechain != true and .attachment.type == "queued_command" and .attachment.commandMode == "prompt" and .attachment.humanTurn == true and .attachment.origin.kind == "human") | .attachment.prompt | txt | typed;
first(inputs | ((select(.type == "user" and .isMeta != true and .isSidechain != true) | .message.content | ((txt | typed) + "\n" + answered)), queued) | select(contains($q))) | "hit"
'
REPLY_JQ="$JQ_TEXT"'
def offer: test("队列|入队|enqueue|queue"; "i") and test("[?？]");
def trim: gsub("^\\s+|\\s+$"; "");
def human: (.type == "attachment" and .isSidechain != true and .attachment.type == "queued_command" and .attachment.commandMode == "prompt" and .attachment.humanTurn == true and .attachment.origin.kind == "human");
reduce inputs as $e ({last: "", hit: false};
  if .hit then .
  elif ($e.type == "assistant" and $e.isSidechain != true) then (($e.message.content | txt) as $t | if $t == "" then . else .last = $t end)
  elif ($e.type == "user" and $e.isMeta != true and $e.isSidechain != true) or ($e | human) then
    ((if $e.type == "user" then $e.message.content else $e.attachment.prompt end) | txt | typed | trim) as $u
    | if $u == "" then . elif $u == $q and (.last | offer) then .hit = true else .last = "" end
  else . end)
| if .hit then "hit" else "" end
'

if [ "${1:-}" = promote ]; then
  [ $# -eq 3 ] && [ -n "$3" ] || usage
  slug="$2"
  quote="$3"
  asked_jq="$ASKED_JQ"
  if ! printf '%s' "$quote" | grep -qiE -- 'enqueue|(^|[^A-Za-z])enq([^A-Za-z]|$)|(^|[^A-Za-z])(q|queue) (it|this|that)([^A-Za-z]|$)|(^|[^A-Za-z])(handoff|tomorrow)|(^|[^A-Za-z])later([^A-Za-z]|$)|交接|明天|下次|下一次'; then
    if printf '%s' "$quote" | grep -qiE -- '^[[:space:]]*(放|放吧|放进去|入队|好|好的|行|可以|要|ok|okay|yes|y|yep|sure)[[:space:]]*[!！.。~]*[[:space:]]*$'; then
      asked_jq="$REPLY_JQ"
    else
      printf 'hd: refusing to promote: "%s" does not ask to queue anything\n' "$quote" >&2
      printf 'hd: the words must carry enqueue, enq, q it / queue this, handoff, later, tomorrow, 交接, 明天, 下次 or 下一次, or be a short yes (放, 好, ok) sent right after a question that names the queue\n' >&2
      exit 1
    fi
  fi
  resolve_doc
  base="$(basename "$doc")"
  done_when_gate "$(done_when_of "$(cat "$doc")")" promote "$base" || exit 1
  admitted="$Q/logs/admitted.txt"
  mkdir -p "$Q/logs"
  if [ "$doc" = "$Q/$base" ] && [ -f "$admitted" ] && grep -qxF -- "$base" "$admitted"; then
    printf 'hd: %s is already queued\n' "$base"
    exit 0
  fi

  T="${HD_TRANSCRIPTS:-${HOME}/.claude/projects}"
  if [ ! -d "$T" ]; then
    printf 'hd: transcript root %s missing, cannot verify the ask, refusing\n' "$T" >&2
    exit 1
  fi
  needle="$(jq -rn --arg q "$quote" '$q | tojson | .[1:-1]')"
  hit=""
  while IFS= read -r -d '' f; do
    grep -qF -- "$needle" "$f" || continue
    if [ "$(jq -rn --arg q "$quote" "$asked_jq" "$f")" = hit ]; then hit="$f"; break; fi
  done < <(find "$T" -name '*.jsonl' -not -path '*/subagents/*' -mtime -2 -print0)
  if [ -z "$hit" ]; then
    printf 'hd: refusing to promote %s: "%s" is not in any message the user typed in the last two days\n' "$base" "$quote" >&2
    printf 'hd: the queue takes only what the user asked to queue; without that ask the doc stays in drafts/\n' >&2
    exit 1
  fi

  shopt -s nullglob
  queued=( "$Q"/p[0-3]-*.md )
  shopt -u nullglob
  others=${#queued[@]}
  [ "$doc" = "$Q/$base" ] && others=$((others - 1))
  if [ "$others" -ge "$CAP" ]; then
    printf 'hd: queue already holds %d items (cap %d), refusing to promote %s\n' "$others" "$CAP" "$base" >&2
    printf '  %s\n' "${queued[@]##*/}" >&2
    printf 'hd: show this list to the user and let them pick what to ack or drop, then promote again\n' >&2
    exit 1
  fi

  tmp="$(mktemp "${TMPDIR:-/tmp}/hd.XXXXXX")"
  trap 'rm -f "$tmp"' EXIT
  {
    head -1 "$doc"
    printf '\n**Asked:** "%s" (promoted %s)\n' "$quote" "$(date '+%Y-%m-%d %H:%M')"
    tail -n +2 "$doc" | awk '!/^\*\*Asked:\*\*/'
  } > "$tmp"
  printf '%s\n' "$base" >> "$admitted"
  cat "$tmp" > "$Q/$base"
  [ "$doc" = "$Q/$base" ] || rm -f -- "$doc"
  printf 'hd: promoted %s into the queue on "%s"\n' "$base" "$quote"
  exit 0
fi

if [ "${1:-}" = ack ]; then
  [ $# -eq 2 ] || { [ $# -eq 3 ] && [ "$3" = --swept ]; } || usage
  slug="$2"
  swept="${3:-}"
  resolve_doc
  open="$(awk '
    /^## / { inSec = (index($0, "## Open questions") == 1 || index($0, "## Still open") == 1); parentOk = 0; next }
    !inSec { next }
    /^[-*] / { parentOk = ($0 ~ /^[-*] (DONE([^A-Za-z]|$)|MOVED[[:space:]]+[^[:space:]]|DROPPED[[:space:]]+[^[:space:]])/); if (!parentOk) print; next }
    /^[[:space:]]+[-*] / { if (!parentOk) print }
  ' "$doc")"
  if [ -n "$open" ]; then
    printf 'hd: refusing to ack %s, these bullets are still open:\n' "$(basename "$doc")" >&2
    printf '%s\n' "$open" >&2
    printf 'hd: mark each in place as DONE, MOVED <slug | docs/feature-<name>.md | todo file> or DROPPED <reason>, then ack again\n' >&2
    exit 1
  fi
  left="$(held_branches "$doc" | sed 's/^/  /')"
  if [ -n "$left" ]; then
    printf 'hd: refusing to ack %s, these hold branches it names still exist:\n%s\n' "$(basename "$doc")" "$left" >&2
    printf 'hd: landed or replaced by this work: git branch -D it yourself, never hand him the command; still wanted: write "KEEP <branch> <reason>" in the doc, then ack again\n' >&2
    exit 1
  fi
  feats="$(grep -oE '[~/]?[^[:space:]`()<>"]*docs/feature-[A-Za-z0-9_-]+\.md' "$doc" | sort -u || true)"
  if [ -n "$feats" ]; then
    kws="$(sed -n 's/^\*\*Sweep:\*\*[[:space:]]*//p' "$doc" | head -n 1 | tr ',' '\n' | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//' | grep -v '^$' || true)"
    if [ -z "$kws" ]; then
      printf 'hd: refusing to ack %s, it points at a feature doc but carries no **Sweep:** line\n' "$(basename "$doc")" >&2
      printf 'hd: add "**Sweep:** <words naming what this work changed the status of, comma-separated>" under the title, then ack again\n' >&2
      exit 1
    fi
    roots=""
    while IFS= read -r p; do
      case "$p" in
        "~/"*) abs="$HOME/${p#\~/}" ;;
        /*) abs="$p" ;;
        *) abs="${HD_REPO:-$(git rev-parse --show-toplevel 2>/dev/null || true)}/docs/${p##*docs/}" ;;
      esac
      if [ ! -f "$abs" ]; then
        printf 'hd: refusing to ack %s, cannot find its feature doc %s at %s; run from that repo or set HD_REPO\n' "$(basename "$doc")" "$p" "$abs" >&2
        exit 1
      fi
      roots="$roots${abs%/docs/feature-*}"$'\n'
      kws="$kws"$'\n'"$(basename "$abs" .md | sed -E 's/^feature-//; s/-/ /g')"
    done <<< "$feats"
    # Byte semantics on purpose: a multibyte locale makes awk die on a keyword touching a Chinese character or match nothing at all, and sed reject a hit cut mid-character.
    hits=""
    while IFS= read -r root; do
      [ -n "$root" ] || continue
      files="$(find "$root/docs" \( -path '*/superpowers' -o -path '*/user-research' -o -path '*/plans' -o -name '*20[0-9][0-9]-[01][0-9]-[0-3][0-9]*' \) -prune -o -type f -name '*.md' -print | sort)" || sweep_failed "$root/docs" "$?"
      while IFS= read -r f; do
        [ -n "$f" ] || continue
        out="$(LC_ALL=C awk -v kws="$(printf '%s' "$kws" | LC_ALL=C tr '\n' '\037')" -v rel="${f#"$root"/}" '
          function near(l, k,   off, p, b, a, j) {
            off = 0
            while ((p = index(substr(l, off + 1), k)) > 0) {
              p += off
              b = (p > 1) ? substr(l, p - 1, 1) : ""
              a = substr(l, p + length(k), 1)
              if (b !~ /[a-z0-9_-]/ && a !~ /[a-z0-9_-]/) {
                if (head) return 1
                for (j = 1; j <= ns; j++) if (S[j] - p <= 100 && p - S[j] <= 100) return 1
              }
              off = p
            }
            return 0
          }
          BEGIN { n = split(kws, K, "\037"); for (i = 1; i <= n; i++) K[i] = tolower(K[i]); st = "not built|unbuilt|not designed|deferred|refused|parked" }
          { l = tolower($0); ns = 0; off = 0
            while (match(substr(l, off + 1), st)) { ns++; S[ns] = off + RSTART; off += RSTART + RLENGTH - 1 }
            if (!ns) next
            head = (l ~ ("^[-*|> ]*(\\*\\*)?(" st ")"))
            for (i = 1; i <= n; i++) if (K[i] != "" && near(l, K[i])) { print rel ":" FNR ": " substr($0, 1, 200); next } }
        ' "$f")" || sweep_failed "${f#"$root"/}" "$?"
        hits="$hits$out"$'\n'
      done <<< "$files"
    done <<< "$(printf '%s' "$roots" | sort -u)"
    hits="$(printf '%s' "$hits" | LC_ALL=C sed '/^$/d')"
    if [ -n "$hits" ]; then
      n="$(printf '%s\n' "$hits" | wc -l | tr -d ' ')"
      if [ "$swept" != --swept ]; then
        printf 'hd: refusing to ack %s, %s line(s) in docs/ still carry an old status for what this work touched:\n' "$(basename "$doc")" "$n" >&2
        printf '%s\n' "$hits" | head -n 40 >&2
        [ "$n" -le 40 ] || printf '... and %d more\n' $((n - 40)) >&2
        printf 'hd: fix each stale line and ack again; when every line left is still true, ack %s --swept (logged)\n' "$slug" >&2
        exit 1
      fi
      mkdir -p "$Q/logs"
      printf '%s %s %s line(s) passed with --swept\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$(basename "$doc")" "$n" >> "$Q/logs/swept.txt"
    fi
  fi
  mkdir -p "$Q/done"
  if [ -e "$Q/done/$(basename "$doc")" ]; then
    printf 'hd: %s already exists in done/, refusing to overwrite the archive\n' "$(basename "$doc")" >&2
    exit 1
  fi
  mv "$doc" "$Q/done/"
  printf 'hd: acked %s -> %s/done/\n' "$(basename "$doc")" "$Q"
  exit 0
fi

if [ "${1:-}" = pop ]; then
  [ $# -le 2 ] || usage
  if [ $# -eq 2 ]; then
    slug="$2"
    resolve_doc
    if [ "$doc" != "$Q/$(basename "$doc")" ]; then
      printf 'hd: %s is already off the queue, resume it: %s\n' "$(basename "$doc")" "$doc"
      exit 0
    fi
    picks="$doc"
  else
    shopt -s nullglob
    queued=( "$Q"/p[0-3]-*.md )
    shopt -u nullglob
    if [ "${#queued[@]}" -eq 0 ]; then
      printf 'hd: the queue is empty, nothing to pop\n' >&2
      exit 1
    fi
    picks="$(printf '%s\n' "${queued[@]}" | LC_ALL=C sort)"
  fi
  doc=""
  while IFS= read -r f; do
    b="$(basename "$f")"
    if [ -e "$Q/drafts/$b" ]; then
      printf 'hd: drafts/ already holds %s, skipping it\n' "$b" >&2
      continue
    fi
    mv -n -- "$f" "$Q/drafts/$b" || true
    if [ -e "$Q/drafts/$b" ] && [ ! -e "$f" ]; then doc="$Q/drafts/$b"; break; fi
    printf 'hd: %s left the queue under another session, skipping it\n' "$b" >&2
  done <<< "$picks"
  if [ -z "$doc" ]; then
    printf 'hd: nothing popped\n' >&2
    exit 1
  fi
  tmp="$(mktemp "${TMPDIR:-/tmp}/hd.XXXXXX")"
  trap 'rm -f "$tmp"' EXIT
  awk '!/^\*\*Claimed:\*\* /' "$doc" > "$tmp"
  store
  b="${b%.md}"
  slug="${b#p[0-3]-????????????-}"
  printf 'hd: popped %s off the queue -> %s\n' "$(basename "$doc")" "$doc"
  printf 'hd: landed is done: do its Next action, then ack %s once the work is on origin; unfinished, it waits in drafts/ and expires after 72h idle unless the user says enq\n' "$slug"
  dw="$(done_when_of "$(cat "$doc")")"
  why="$(done_when_why "$dw")"
  [ -z "$why" ] || printf 'hd: its Done when %s, so it predates the landed rule: hold the work to landed, nothing more\n' "$why"
  exit 0
fi

if [ "${1:-}" = branches ]; then
  [ -f "${2:-}" ] || usage
  held_branches "$2"
  exit 0
fi

if [ "${1:-}" = list ]; then
  [ $# -eq 1 ] || usage
  shopt -s nullglob
  for f in "$Q"/p[0-3]-*.md; do printf '%s\n' "${f##*/}"; done | LC_ALL=C sort
  exit 0
fi

[ $# -ge 3 ] || usage
slug="$1"
section="$2"
shift 2
mode=append
if [ "$1" = "--replace" ]; then mode=replace; shift; fi
[ $# -ge 1 ] || usage
text="$*"

case "$section" in
  decision) head='## Decisions' ;;
  state)    head='## State' ;;
  deadend)  head='## Dead ends' ;;
  question) head='## Open questions' ;;
  pointer)  head='## Pointers' ;;
  next)     head='## Next action' ;;
  why)      head='## Why it looks like this' ;;
  preflight) head='## Preflight' ;;
  *) printf 'hd: unknown section %s\n' "$section" >&2; usage ;;
esac

if [ "$mode" = replace ] && [ "$section" != next ] && [ "$section" != preflight ]; then
  printf 'hd: --replace is only for next and preflight, not %s\n' "$section" >&2
  exit 2
fi

resolve_doc
done_when_gate "$(done_when_of "$text")" write "$(basename "$doc")" || exit 1

case "$text" in
  -*|\**|\#*) bullet="$text" ;;
  *)          bullet="- $text" ;;
esac
[ "$mode" = replace ] && bullet="$text"

tmp="$(mktemp "${TMPDIR:-/tmp}/hd.XXXXXX")"
trap 'rm -f "$tmp"' EXIT

HD_LINE="$bullet" awk -v head="$head" -v mode="$mode" '
function flush(  i) {
  if (mode == "replace") { print ""; print line; n = 0; ins = 1; inSec = 0; return }
  while (n > 0 && buf[n] ~ /^[[:space:]]*$/) n--
  for (i = 1; i <= n; i++) print buf[i]
  print line
  n = 0; ins = 1; inSec = 0
}
BEGIN { ins = 0; inSec = 0; n = 0; line = ENVIRON["HD_LINE"]; full = (line ~ /\*\*Done when:\*\*/) }
{
  if (!ins && !inSec && index($0, head) == 1) { print; inSec = 1; next }
  if (inSec) {
    if (/^## /) { flush(); print ""; print; next }
    if (mode == "replace" && !full && /^\*\*(Done when|Authority|Branch):\*\*/) { flush(); print ""; print; next }
    buf[++n] = $0; next
  }
  print
}
END {
  if (inSec && !ins) { flush() }
  else if (!ins) { print ""; print head; print line }
}
' "$doc" > "$tmp"

if [ ! -s "$tmp" ]; then
  printf 'hd: refusing to write an empty document over %s\n' "$doc" >&2
  exit 1
fi

cat > "$doc" < "$tmp"
printf 'hd: %s <- [%s%s] %s\n' "$(basename "$doc")" "$section" "$([ "$mode" = replace ] && printf ' --replace')" "$text"
