---
name: pr-comments
description: Pull the unresolved review comments (teammates, cursor[bot], claude[bot]) from one of Or's PRs, triage them with comments-triage (auto-fix trivial, ask about plan-level bugs, draft replies in Or's voice), then post the approved replies and resolve the threads. Use on "/pr-comments", "triage the review comments", "go over what they commented on the PR", "handle the review on #123".
---

# pr-comments

## 1. Identify the PR

Usually you already know the PR from the conversation; use it. Otherwise parse the URL
Or gave, or take the current branch's PR (`gh pr view --json number -q .number`). No PR →
tell Or and stop. If the current branch isn't the PR's head
(`gh pr view "$PR" --json headRefName -q .headRefName`), tell Or and stop.

```bash
PR=<number>; REPO="$(gh repo view --json nameWithOwner --jq .nameWithOwner)"
```

## 2. Fetch unresolved threads

Thread `id` is for resolving; comment `databaseId` is for replying.

```bash
gh api graphql -F owner="${REPO%/*}" -F name="${REPO#*/}" -F pr="$PR" -f query='
query($owner:String!,$name:String!,$pr:Int!){repository(owner:$owner,name:$name){pullRequest(number:$pr){
  reviewThreads(first:100){nodes{id isResolved isOutdated comments(first:20){nodes{
    databaseId author{login} path line originalLine body url}}}}}}}' \
  --jq '.data.repository.pullRequest.reviewThreads.nodes[] | select(.isResolved|not)
        | {threadId: .id, outdated: .isOutdated, comments: [.comments.nodes[] | {id: .databaseId, author: .author.login, path, line, originalLine, url, body}]}'
gh pr view "$PR" --comments    # top-level review bodies + issue comments
```

Keep teammates, cursor[bot], claude[bot], and github-actions "Comment density" notes. Skip
the other CI/infra bots (devexisland, island-pr-bot, nx-cloud, alwaysmeticulous, the rest of
github-actions) and threads whose last reply is Or's own. Top-level review bodies with
concrete asks count too; they have no thread to reply in.

Tell Or how many comments were found and from whom.

## 3. Triage

Run the `comments-triage` skill on the list, source `pr`. One item per thread: file:line,
author, the first comment's text (plus later replies if they change the ask), thread id and
first comment id.

Comments from a teammate's `/pr-review` skill open with a bold label; use it as the kind
hint: `Regression` / `Bug` / `Security` / `Performance` / `Missing test` → bug,
`Suggestion` / `Nit` → nitpick, `Question` → unverified, check it and then treat as either.
Such a review may also put items on lines outside the diff into its body as
`path:line — text`; split those out as separate items.

## 4. Post

After triage, ask Or with `AskUserQuestion`: post all / pick which / don't post.
comments-triage pushes its fixes, but post "fixed" replies only if they're on GitHub:
`gh pr view "$PR" --json headRefOid -q .headRefOid` equals `git rev-parse HEAD` and triage
reported nothing unpushed. Otherwise say which fixes aren't pushed and skip their replies.

For each approved reply, reply in the thread (not a PR-level comment), then resolve it:

```bash
gh api "repos/$REPO/pulls/$PR/comments/<first_comment_id>/replies" -X POST -f body='<reply>'
gh api graphql -f query='mutation($id:ID!){resolveReviewThread(input:{threadId:$id}){thread{isResolved}}}' -F id='<thread_id>'
```

If a reply lands as a PR-level comment by mistake, delete it
(`gh api "repos/$REPO/issues/comments/<id>" -X DELETE`) and retry in the thread.
Top-level review bodies: reply with one PR comment only if Or wants to.

## 5. Calibrate pr-preflight

Teach pr-preflight what it missed. `~/.claude/skills/pr-preflight/lenses.md` holds the bug
classes (Lens B) and nitpick patterns (Lens C) it predicts; `learnings.md` next to it is the
change log.

1. Load the predictions preflight saved for this PR's branch, if it ran:
   ```bash
   HEAD_REF="$(gh pr view "$PR" --json headRefName -q .headRefName)"
   cat "$(git rev-parse --git-common-dir)/pr-preflight/$(echo "$HEAD_REF" | tr / -).md"
   ```
2. Match each real comment to a prediction with the same root cause (not just the same
   line). Unmatched = **missed**. A comment preflight predicted but Or chose to defend
   still counts as predicted.
3. For each missed comment that shows a reusable pattern (not a one-off product decision
   or a fact only this PR has), draft one generic row for Lens B (bug) or Lens C (nitpick),
   with this comment as the real example `(repo#PR)`. Skip ones an existing row already
   covers; that's a reviewer miss, not a lens gap.
4. Ask Or with `AskUserQuestion` (multiSelect, one option per drafted row, 4 per
   question) which to add.
   Append the picked rows to their table, and one line to `learnings.md`:
   `YYYY-MM-DD repo#PR - <rows added>`.

No predictions file → still do steps 3–4 against the lenses. In the recap, add one line:
"preflight predicted X of Y comments" (or "preflight didn't run").

## 6. Recap

| # | File | Comment | Action |
|---|------|---------|--------|
| 1 | `path:line` | brief summary | Fixed / Defended / Skipped, posted ✓ |

Mention the pushed fix commit, and any fix left unpushed.
