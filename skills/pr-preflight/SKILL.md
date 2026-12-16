---
name: pr-preflight
description: Pre-publish PR defense. Before pushing or opening a PR, run the same AI review teammates and review bots run on Or's PRs, then hand the predicted comments to comments-triage (auto-fix trivial, ask about plan-level bugs, pre-draft replies for nitpicks we skip). Use on "/pr-preflight", "preflight this", "what will reviewers say", or at a review gate before opening a PR.
---

# pr-preflight

Predict the review comments this change will get and deal with them before anyone sees the PR.
Teammates point their Claude at Or's PRs with the prompts/skills in `roster/`; cursor[bot]
and claude[bot] also review. Their comments are mostly nitpicks, some real bugs, never about the
plan. `lenses.md` holds the patterns they actually post.

Never post to GitHub. comments-triage commits its fixes, and pushes them only when the
branch already has an open PR.

## 0. Scope

Review the changes you made in this session; you know which files and why. If invoked
cold (no changes of your own in context), use the branch diff including uncommitted work:

```bash
BASE="$(git merge-base origin/main HEAD)"
git diff "$BASE" --stat
git diff "$BASE"
```

Write a short scope note for the reviewers: repo path, base SHA, changed files, and one
sentence on the intent. Don't give them your reasoning about why the code is correct.

## 1. Parallel reviewers

One teammate-emulation reviewer per roster entry, plus the bug hunter and the nitpick lens.
Spawn them all in one message with the Agent tool (`general-purpose`), fresh context each.
Give every one: the scope note, the command to get the diff, permission to read the whole
repo, read-only (no edits), and this output contract:

```
For each finding:
- file:line
- kind: bug | nitpick
- severity / label: the reviewer's own, if it has one
- claim: one sentence
- trigger: concrete input/state → wrong outcome (bugs only)
- fix: smallest change that resolves it
- comment: the comment as it would be posted, if the reviewer writes one
```

- **(a) Teammate emulation, one per entry in `roster/`** (except `README.md`) — the entry
  verbatim (a directory entry's `SKILL.md`), preceded by the adapter in `roster/README.md`
  and the scope note. Add nothing else.
  - **`deep-review/`** also gets its extra adapter lines (README) and runs its own split:
    ≤15 changed files and ≤1,500 changed lines (skip lockfiles/generated) → one agent for
    the whole diff. Larger → one agent per group of ~8 files by area, plus one
    cross-cutting agent. All of them go out in the same message as the other reviewers.
- **(b) Bug hunter** — "Find real bugs a bot like Cursor Bugbot would post." Include the
  Lens B table and Known false positives from `lenses.md`. Every finding needs a trigger;
  no style comments.
- **(c) Nitpick lens** — "Predict the nitpicks a teammate's AI review will post." Include
  the Lens C table and Known false positives from `lenses.md`. Search the repo for
  existing helpers, duplicates, and the old copy of anything the diff re-implements.

Wait for every reviewer. A deep-review group that comes back without its ledger rows
didn't finish: run it again once, else note the files it missed in the report.

## 2. Triage

Drop findings that match an entry in `lenses.md` → Known false positives, and list them in
the report as "dropped (known false positive)".

Run the `comments-triage` skill on the rest, source `predicted`, with the reviewer each
came from (roster entry name, b or c). Keep the roster reviewer's own severity/label and
drafted comment; agreement between reviewers raises confidence. It verifies and dedupes
them, fixes the trivial ones, asks Or about the hard ones, and drafts DEFEND replies. Add a
line to its report listing reviewers that found nothing.

## 3. Learn

1. **Save the predictions** so `pr-comments` can later compare them with the real review:
   ```bash
   P="$(git rev-parse --git-common-dir)/pr-preflight"; mkdir -p "$P"
   # write "$P/$(git branch --show-current | tr / -).md", overwriting an older run
   ```
   One line per finding after dedup: `file:line | kind | reviewer(s) | claim | outcome`
   (Fixed / HARD → Or's decision / Defend / dropped false positive). Put the date and HEAD
   SHA at the top.
2. **False positives.** Triage items defended because the finding is *wrong* (trigger not
   reachable, the helper it suggests doesn't exist or doesn't fit, behavior is intended) —
   not nitpicks we merely chose to skip — are candidates for Known false positives. Don't
   ask Or; decide yourself. Record the ones generic enough to recur on other PRs (write
   each as a generic one-line entry); skip one-offs tied to this PR's facts. Append them to
   `lenses.md` → Known false positives, log one line in `learnings.md`, and list what you
   recorded in the report.
