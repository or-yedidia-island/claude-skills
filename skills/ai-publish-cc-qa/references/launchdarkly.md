# LaunchDarkly for CC QA

- LD project `default`. Env `production` = prod, env `test` = staging. CC flags are read with the
  context attribute `tenantId`.
- Writes go only through PRs to `zeroabstraction/launchdarkly-config` (merge applies them), except the
  LD-UI-only flags listed below.
- The flag catalog for CC features, and the segment `<TENANT>` belongs to, are in
  `env-facts.local.md`.
- Related skills: `essentials:launchdarkly-flags` (repo rules, routes, approvers) and
  `ld-default-rules` (Or's default rules on a new flag).

## Read the current state

1. **From git** (works even when LD APIs rate-limit). UI edits are exported back by the
   "Sync live LaunchDarkly snapshot" job about every 10 min:
   ```bash
   cd ~/work/launchdarkly-config && git fetch -q origin main
   git log -3 --format='%h %cI %s' origin/main -- teams/<team>/production/<flag>.generated.tf
   git show origin/main:teams/<team>/production/<flag>.generated.tf | grep -n -E "^  on |<TENANT>|context_targets|variation = "
   ```
2. **LD MCP via the Island gateway:**
   `island_execute_CUSTOM_LAUNCHDARKLYMCP_tool {"tool_name":"get-feature-flag","arguments":{"projectKey":"default","featureFlagKey":"<flag>","env":"production"}}`.
   A local `mcp__LaunchDarkly__*` server (if installed) has `get-feature-flag`,
   `get-flag-status-across-environments` and `get-audit-log-entries`. It hit "You've exceeded the
   API rate limit".
3. **REST, GET only**, if `$LAUNCHDARKLY_API_KEY` is set. Never echo it; sleep 1-2 s between calls:
   ```bash
   curl -sS -H "Authorization: $LAUNCHDARKLY_API_KEY" "https://app.launchdarkly.com/api/v2/flags/default/<flag>?env=production" \
     | jq -c '. as $f | {on:.environments.production.on, rules:[.environments.production.rules[]?|{val:(if .variation!=null then $f.variations[.variation].value else "rollout" end),desc:.description,c:[.clauses[]|{a:.attribute,v:.values}]}]}'
   ```
4. **MC frontend view:** `./ictl mc flags get <flag>`.

Check flag state **before** the flag-off baseline: Or may already have turned it on.

## Target the tenant (GitOps)

1. Use a **separate worktree**. The main checkout carries other sessions' files and macOS
   case-collision artifacts (`teams/ios/...`, `teams/untagged/...`):
   ```bash
   cd ~/work/launchdarkly-config && git fetch -q origin main
   git worktree add -q -b <ticket>-<what> ~/work/worktrees/launchdarkly-config/<ticket>-<what> origin/main
   ```
2. In `teams/<team>/production/<flag>.generated.tf`, set `on = false` to `on = true` and insert a rule
   **at the top of `rules = [`**. `<TENANT>` is in an internal-tenants segment, so a rule below the
   release rules never matches ("Internal release" serves off first):
   ```hcl
       {
         description = "<TENANT>: <feature> E2E test (<ticket>)"
         clauses = [
           {
             attribute = "tenantId"
             op        = "in"
             values    = ["<TENANT>"]
           },
         ]
         variation = 0 # true
       },
   ```
   Edit with a small script that asserts exactly one `  on            = false` and one `  rules = [\n`.
   Commit message: `target <TENANT>: <what>`. Stage explicit paths only (zsh does not word-split `$F`).
3. Open the PR. A repo hook forces drafts:
   ```bash
   gh pr create --draft --repo zeroabstraction/launchdarkly-config --base main --head <branch> --title "target <TENANT>: <flag>" --body-file <f>
   gh pr ready <n> --repo zeroabstraction/launchdarkly-config && gh pr merge <n> --repo zeroabstraction/launchdarkly-config --auto --squash
   ```
   Checks: bot-za `approve`, `flag-file-rules`, `terraform-validate`, `plan (<team>)`,
   `atlantis/plan`. Merge is often under a minute.
4. **Wait for `gitops-apply` on the merge SHA** before testing (~1-1.5 min). Run it in the background:
   ```bash
   until s=$(gh run list --repo zeroabstraction/launchdarkly-config --branch main --limit 6 --json name,status,conclusion,headSha \
     --jq '.[] | select(.headSha|startswith("<sha9>")) | select(.name=="gitops-apply") | "\(.status) \(.conclusion)"') && [[ "$s" == completed* ]]; do sleep 15; done; echo "$s"
   ```
   Backend reads take effect right after apply (a kill-switch refusal showed 8 s later). A flag that
   changes MCP text needs a new MCP session.

If `flag-file-rules` (R13) refuses a tenant rule above the release rules, ship the file inert and
have Or add the tenant rule above "Internal release" in the LD UI. An older run hit this; later runs
merged top-of-list tenant rules fine.

## Create a new flag (inert)

Use this when the feature's flag doesn't exist yet.
- Option A, `new_flag.py` (needs a venv, because system python lacks `hcl2`):
  ```bash
  python3 -m venv <scratch>/ldvenv && <scratch>/ldvenv/bin/pip -q install -r scripts/requirements-gitops.txt
  <scratch>/ldvenv/bin/python scripts/new_flag.py --team <team> --key <flag> --name "<name>" --description "<what reads it, how to target>" \
    --release gradual-rollout --temporary --risk high --maintainer-id <LD_MAINTAINER_ID> --tag COMPONENT_ai-publish --tag <OWNER_TAG>
  ```
- Option B: copy a sibling flag's 3 files (`teams/<team>/`, `production/`, `test/`) with
  `sed` renaming the key and the terraform id.
- Validate locally after a fresh `git fetch` (a stale main gave wrong rule answers):
  `<venv>/bin/python scripts/gitops.py check-files --base origin/main --head HEAD` and
  `terraform fmt -check <files>`.
- PR title `create: <flag>`. Targeting is a **second** PR (the repo refuses a new flag whose release
  rules serve anything but off).

## Flags only the LD UI can change

Some flags have `lifecycle { ignore_changes = [rules, fallthrough, ...] }`, so git edits don't apply.
The LZ-version flags and the "all settings" flag are examples (list in facts). Ask Or, with a
multiSelect, to set them in the LD UI: prod env, `tenantId in [<TENANT>]` above "Internal release".
- LZ version flags decide which template version the MC offers. Check variation labels against
  values: one variation was mislabeled.

## MC settings visibility

A new MC setting category is hidden unless one of these holds:
- its `visible` is `always`
- its flag `browser-settings-category-<CategoryId>` is on for the tenant
- the category is `visible: never` and the "all settings" flag is on

A missing flag means hidden. Check every new setting's visibility before testing it.

## Kill switch and restore

- **Flip off:** change the tenant rule's `variation = 0 # true` to `variation = 1 # false`, open a
  PR, mark it ready with auto-merge, wait for `gitops-apply`, then test.
- **Restore:** the reverse edit, as a separate PR.
- **Cleanup:** one PR removing the `<TENANT>` rules. The flags stay inert.

Label LD PRs on the status line: `bash ~/.claude/statusline/pr-track.sh label <pr-url> "<label>"`.
