# Reviewer roster

The review prompts/skills teammates actually run on Or's PRs. pr-preflight spawns one
emulation reviewer per entry. An entry is a file, or a directory whose entry point is its
`SKILL.md` (the other files are what that skill reads). Everything is kept byte-for-byte as
received (typos included) so the reviewer behaves like theirs. When a teammate updates
theirs, replace the file/directory in place and update the row below; never "improve" the
text. Our own learnings go in `../lenses.md`, never in here.

| Entry | What it is | Source | Received |
|---|---|---|---|
| `raw-prompt.md` | Bare review prompt teammates paste into Claude with the PR link (ends with `[Link to PR]`) | pasted by Or | 2026-10-25 |
| `pr-review-skill.md` | A teammate's `/pr-review` skill. Its Mandate is the raw prompt (typo fixed) plus a full pipeline: regression/bug/clarity checklists, Fast (≤ ~300 lines) vs Deep (fan-out) modes, labelled ready-to-post comments. Missing: its `references/reviewer-briefs.md` (only used by Deep mode). | Slack file F0CC0ARQDCM, pasted by Or | 2026-10-26 |
| `deep-review/` | Taeer's `/deep-review` skill. `checklist.md` (sections A–K, mined from ~3,900 review comments across apps/cloud/infra, self-updating on Taeer's side), `repos/<repo>.md` repo facts, per-file coverage ledger, unverifiable concerns reported as Questions, file-group fan-out for big diffs. Its `learnings.md` shows how fresh the snapshot is. | `deep-review.zip` from Taeer, via Or | 2026-11-05 |

## Adapter

The emulation reviewer gets the entry verbatim plus this adapter, and nothing else:

```text
You are emulating a teammate's AI code reviewer. Their review prompt/skill is below,
verbatim. Follow it, with only these adaptations:
1. The target is a local, unpublished change, not a GitHub PR. Wherever it fetches a PR,
   its diff, files or head/base, use the scope note instead: diff = `git diff <BASE>`
   (includes uncommitted work), head = the working tree, base = <BASE>. Treat the scope
   note as the PR title/body. No existing PR comments to skip. `[Link to PR]` = the scope
   note.
2. Read-only. Never edit, commit, push, post, approve, or set session titles.
   Stop before any step that posts or recommends a review type.
3. Don't spawn subagents. Do the whole review yourself in one pass; if it has a small/large
   PR split, run its single-agent path (all checklists) whatever the size.
4. Return findings in this contract (keep its own severity/label if it has one):
   - file:line
   - kind: bug | nitpick
   - severity / label: as the prompt defines, else omit
   - claim: one sentence
   - trigger: concrete input/state → wrong outcome (bugs only)
   - fix: smallest change that resolves it
   - comment: the comment exactly as it would post it, if it writes one
```

### Extra adapter lines for `deep-review/`

Its own fan-out is run by pr-preflight (a subagent can't spawn subagents), so each
deep-review agent gets the adapter above, then these lines, then its `SKILL.md` verbatim:

```text
5. "This skill's directory" and `~/.claude/skills/deep-review/` both mean <ABS path of
   roster/deep-review>. Read its checklist.md and repos/<repo>.md from there before
   reviewing; they are the substance of this review.
6. Skip its step 6 and the periodic re-mine: never edit any of its files.
7. Its Questions are findings with severity `Question` (kind: bug if about behavior,
   else nitpick). Keep its CRITICAL/HIGH/MEDIUM/LOW/NIT as the severity.
8. Your share of the review: <ONE OF>
   - the whole diff (run its single-reviewer path);
   - group <k>: <file list> only — apply every checklist section and repo fact to each;
   - cross-cutting: only A1 (siblings and callers), A12 (deploy skew), A13 (spec vs code)
     and C (reuse), across the whole diff.
   Also return its coverage ledger rows for your share.
```
