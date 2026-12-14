---
description: Control which PRs appear on Or's Claude Code status line (second line — a clickable chip per PR: repo + short label, colored by review state, with CI, review threads and pending code owners). Use whenever this session opens, takes over, or starts working on a PR; when Or says "track/show/add this PR", "untrack/remove/hide PR X", "rename/label the PR"; on "/pr-track". PRs opened via `gh pr create` are auto-tracked by a hook, but YOU still label them and add/remove any others.
argument-hint: "add <url|owner/repo#N> [label] | label <ref> <label> | rm <ref> | ls | clear"
---

The status line shows this session's tracked PRs as colored `repo label` chips, each a clickable link.
Or rarely remembers PR numbers — the **label** is how he recognizes a PR. Always set one.

```bash
T=~/.claude/statusline/pr-track.sh      # session = $CLAUDE_CODE_SESSION_ID automatically
bash $T add https://github.com/zeroabstraction/apps/pull/123 GCP-Hostnames
bash $T add zeroabstraction/cloud#41002 5a
bash $T label 41002 5b                  # ref: URL, owner/repo#N, repo#N, #N, N, or current label
bash $T rm 5b
bash $T ls
bash $T clear
```

If invoked as `/pr-track $ARGUMENTS`, run `bash $T $ARGUMENTS` and report the result in one line.

**Choosing a label:** Or's shorthand — the ticket/feature nickname he uses in conversation
(e.g. `5a`, `GCP-Hostnames`, `IL-1234`), 1–2 words, ≤ 16 chars. Not the full PR title. If the
task or Or already named it, reuse that name; if unsure, pick a short one and mention it.

**When to add/remove without being asked:** add PRs this session opens or is actively driving
(including ones created outside `gh pr create`, e.g. pushed via another tool or handed over by
Or). Remove a PR when Or says it's no longer relevant. Merged/closed PRs stay visible (magenta /
struck-through chip) until removed.

Each PR is a colored chip; the background is the review state: yellow = review required ·
green = approved · red = changes requested · cyan = no review needed · gray `✎` = draft ·
magenta = merged · gray struck-through = closed. Inside the chip (open PRs): CI over REQUIRED checks only
(repo rulesets + `isRequired`; not-yet-reported required checks count as pending): 🟢 all passed ·
🔴N = N required checks failed · 🟡N = N still pending (both can show). A base branch with
no required checks (e.g. stacked PRs) shows the overall check state instead. Then unresolved
review threads: 💬N opened by people · 🤖N opened by bots (cursor[bot], claude[bot], …). Then pending code owners as island emoji (`@name` if none; max 3, then `+N`), each
linked to its GitHub team page. Only owners of a file in the current diff are shown (stale
GitHub requests are dropped), and none once approved. Emoji map: `statusline/code-owner-emojis.tsv`
(Confluence RD "Islands"). 🚀 (merged `cloud` PRs) opens the back-office cloud-rollout visibility
page for the merge commit; the repo + label always link to the PR on GitHub.
Status refreshes in the background about every 60s (merged/closed: hourly) (`env -u GITHUB_TOKEN gh api graphql`); the
status line itself redraws every 15s (`statusLine.refreshInterval`).
