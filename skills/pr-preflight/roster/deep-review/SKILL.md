---
name: deep-review
description: Use when reviewing a pull request, branch, or diff in any repo, or self-reviewing before opening a PR - hunting bugs, security holes, duplicated code, re-implemented utils, and convention violations. Triggers on "review this PR", "review my branch", "deep review", "/deep-review <PR url|number>".
---

# Deep Review

Built from ~1,100 review comments taeer-mayzels left plus ~2,800 comments (human and Bugbot/Claude) on taeer's own PRs, across apps, cloud, automation, infra, helm, lambdas and ai-apps. The checklist is the record of what has actually slipped through review before. Treat it as a minimum.

**Core rule:** a review is complete when every changed file has been checked against every section of `checklist.md`, and every finding has been verified against the real code. The output is a ranked list of findings plus a coverage ledger that shows this was done.

## 1. Gather context

1. Resolve the target: PR URL or number → `gh pr view <n> --json title,body,state,mergedAt,baseRefName,headRefName,files,url`, then `gh pr diff <n>`. If it is already merged, say so at the top of the report and frame findings as follow-ups. For a branch, use `git diff $(git merge-base origin/main HEAD)...HEAD`. With no target, use the current branch's PR, or the uncommitted diff.
2. Read the PR description. Every behavior it claims is a spec to check against the code (checklist A13).
   - For code the PR removes or changes in meaning, find the PR that introduced it: `git log -S'<symbol>' --format='%h %s' origin/main -- <dir>`, then `gh pr view <that PR> --json body`. Its description and test plan tell you why the code existed and what relied on it.
   - For every PR in another repo that the description names (a companion, a workaround it replaces), check `gh pr view <n> --repo <owner/repo> --json state,mergedAt`. A merged workaround or an unmerged companion can make the change useless or broken.
3. Load the repo's rules: `AGENTS.md`, `CLAUDE.md`, `.claude/rules/*.md`, `.cursor/rules`, plus any nested `AGENTS.md` near the changed files. A rule that file states overrides this skill.
4. Load `repos/<repo-name>.md` from this skill's directory (repo name from `git remote get-url origin`). If there is none, check that repo's section in `repos/others.md`. For a repo with no notes yet, create a file for it at the end (step 6).
5. Read each changed file **in full**, not just the hunks. Most bugs found earlier were in code next to the hunk: a sibling branch, a caller, the cleanup path.

## 2. Plan coverage

List every changed file (skip lockfiles and generated files, but flag a generated file whose diff was edited by hand). Then:

- **≤15 files and ≤1,500 changed lines:** review it yourself, file by file.
- **Larger:** split the files into groups of about 8 by area, and send one subagent per group with:
  - the file list
  - the PR description
  - the instruction to "first read `~/.claude/skills/deep-review/checklist.md`, `~/.claude/skills/deep-review/repos/<repo>.md` and the repo rule files, then apply every checklist section and every repo fact to each file, do not edit files, and return findings plus a per-file ledger"

  Subagents don't inherit your context, so if you only list the repo facts file without telling them to read it, they skip it. Also send one **cross-cutting** subagent that covers only A1 (siblings and callers), A12 (deploy skew), A13 (spec vs code) and C (reuse) across the whole diff.
  - Dispatch every subagent in **one message with `run_in_background: false`**, so the call returns only when all of them have finished.
  - **Don't write the report until every group's ledger is back.** If a group fails or returns without a ledger, run it again, or review those files yourself.
  - A ledger row that says "not reviewed" means the review is not finished. It is not a result you can report.

## 3. Review

For each file, go through `checklist.md` sections A–K in order. Skip a section only when it cannot apply (e.g. J for a TSX file), and record the skip in the ledger. The checks that have caught the most real bugs, in order:

1. **Siblings and callers.** Grep every caller, sibling path and consumer of the changed symbol, enum, flag or rule. Did they all get the change?
2. **Failure paths.** After every caught error, what still runs?
3. **Flag off.** Is behavior byte-identical to main?
4. **Loaded before used.** Is data loaded before it is acted on or saved?
5. **Contracts.** Do names and shapes match on both sides?
6. **Empty input.** What happens with `[]`, `''`, `0`, `null` or `undefined`?
7. **Reuse.** Before accepting any new helper, type, hook or component, search for an existing one with `grep -rn` / `rg` over `libs/`, `utils/` and `common/`. Name the existing symbol and its path when you flag it.

## 4. Verify every finding

Before reporting a finding, open the code and confirm it: trace the actual call, check that the guard really is missing, and confirm the util really exists at that path. When a reply says a comment was fixed in a commit, confirm that commit is an ancestor of the PR head (`git merge-base --is-ancestor`); a force-push leaves the reply pointing at a sha that is not on the branch (cloud#38301 cited `9c9c812`, and the tests were on `ab0944a`). Drop anything you cannot confirm, or label it **Question** ("Is X intended?"). When the PR description says it removes or loosens a control on purpose (an authz check, a validation, a limit), report it as a **Question** about who signed off and what the trade-off is, not as a bug, and suggest a safer alternative if there is one. A false positive costs the author time and makes the next review less trusted.

## 5. Report

```
## Review: <PR title> (<url>)

### Findings
1. [CRITICAL|HIGH|MEDIUM|LOW|NIT] <category> - <file>:<line>
   What: <one sentence>
   Why it matters: <the concrete failure scenario: input/state → wrong result>
   Fix: <specific change; name the existing util or sibling to copy from>
...

### Questions
- <unverifiable concerns, phrased as questions>

### Coverage ledger
| File | Sections checked | Skipped (why) | Findings |
|------|------------------|---------------|----------|
```

Before sending, check that the ledger has one row for every changed file in the diff (lockfiles and generated files can share a row). A missing file means you go back to step 3. Rank by severity. Keep each finding short. Skip praise and summaries of what the PR does. If the user asks, post the findings as inline comments with the `essentials:pr-comment` skill. Draft them and get approval before posting.

## 6. Improve this skill (every run, do not skip)

After the report, and again whenever the user or a later reviewer reacts to it:

- **Missed issue:** if a human, Bugbot or the user found something this review missed, add the general check to the matching section of `checklist.md`, in one line with a short real example `(repo#PR)`.
- **False positive:** if the user rejected a finding, add it to `checklist.md` → "Known false positives" so it is not raised again.
- **New repo fact:** if you learned a repo-specific util, convention or owner, add it to `repos/<repo>.md`. Create the file if needed.
- **Log it:** append one line to `learnings.md`: `YYYY-MM-DD repo#PR - what changed in the skill`.

Do not edit when nothing new was learned. Keep checklist lines generic: "flag X when Y", not a story about one PR.

**Periodic re-mine:** every few weeks, or when the user asks to "refresh the review skill", run `python3 ~/.claude/skills/deep-review/scripts/mine_reviews.py --since <last date in learnings.md>`. It needs network access for `gh`. Distill the output into checklist and repo updates the same way.
