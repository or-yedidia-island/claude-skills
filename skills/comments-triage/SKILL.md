---
name: comments-triage
description: Triage a list of code review comments on Or's change - verify each against the code, auto-fix and push trivial ones, ask Or about plan-level bugs one by one, and draft short replies in Or's voice. Called by pr-preflight (predicted comments) and pr-comments (real PR comments); also use directly when Or hands over review comments and says "triage these".
---

# comments-triage

Input: a list of review comments, each with as much of this as the caller has:
`file:line`, author or reviewer source, the comment text / claim, trigger → outcome (bugs),
suggested fix, thread ref (comment id + thread id, real PR comments only).

Also know the **source**:
- `predicted` (from pr-preflight): nobody has posted these yet.
- `pr` (from pr-comments): real comments on an open PR.

Never post anything; the caller handles posting. Fixes get committed, and pushed when the
branch has an open PR, without asking (§3).

## 1. Verify

Always read the code around each comment before judging it; never guess what it does.
- Merge comments that point at the same root cause.
- Bugs: confirm the trigger is reachable. Not reachable, or already fixed → DEFEND with the
  reason.
- "Use X instead" / "there's already a helper" / "duplicate of Y": search the repo and
  confirm X exists and actually fits. The evidence goes in the reply.
- Outdated threads: check whether the current code still has the issue.

## 2. Buckets

**TRIVIAL**: needs no input from Or. About one line, or a verified bug with one obvious fix
(a small guard is fine). Doesn't change the plan or add new state, abstraction, or file.

**HARD**: the fix is non-trivial, changes the plan, or exposes a hole in it.

**DEFEND**: nitpicks we choose not to act on, false positives, and HARD items Or chose to
skip.

Uncertain whether something is TRIVIAL or HARD → it's HARD.

## 3. Act

First note which files already have uncommitted changes (`git status --porcelain`).

- TRIVIAL: apply the fix now. Check imports and references still hold. Validate it (tests/lint
  for the touched code); fails → undo it and treat it as HARD.
- HARD: don't fix it yet. Ask Or about each one separately with `AskUserQuestion`:
  file:line, the comment, trigger → outcome, then 2–3 fix options with the recommended one
  first (always include "Skip, defend it"). Apply what Or picks.
- DEFEND: one-line reason each.
- Commit: once HARD items are settled, one chain:
  `git add <touched files> && git commit -m "..."` (no AI attribution). Leave out files
  that had uncommitted changes before triage; their fixes stay uncommitted.
- Push: only if the current branch is an open PR's head (`gh pr view --json headRefName`
  matches `git branch --show-current`): `git push origin HEAD`. Rejected → don't pull,
  rebase or force-push; report it unpushed.

## 4. Replies

Draft replies with the `or-voice` skill:
- `predicted`: DEFEND items only (pre-written, in case a reviewer raises them).
- `pr`: every item. Fixed ones say what changed ("fixed", or "fixed, now X does Y");
  DEFEND ones say why we're not changing it, backed by what step 1 found.

Rules for every reply:
- As short as possible: one line, often a few words.
- Spell out abbreviations nobody on the team uses day-to-day. Common ones stay (MCP, PR,
  RPC, UI, API, OAuth). Never invent shorthand for code concepts.

## 5. Report

```
## comments-triage — <branch or PR#> (<n> comments)

### Fixed (TRIVIAL)
- file:line — what was wrong → what changed  [@author or reviewer source]
  reply: "<draft>"            (pr only)

### Needs you (HARD)
- file:line — trigger → outcome  → decision: <Or's choice>
  reply: "<draft>"            (pr only)

### Defend (not changing)
- file:line — comment — why skipped
  reply: "<draft>"
```

Show each reply in its own ```` ```text ```` block so Or can copy it. Keep it terse. Name the
fix commit and whether it was pushed (or why not). Hand the caller the list of {thread ref, reply} pairs.
