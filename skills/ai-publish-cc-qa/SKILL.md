---
name: ai-publish-cc-qa
description: QA an AI Publish Customer Cloud (CC) feature end to end on prod, on Or's R&D tenant. Confirm the change is deployed, target its LaunchDarkly flags at the tenant, configure the Management Console with ICTL, route test apps to the right cloud environment through the AI Publish policy, publish minimal probe apps with the island-ai-publish MCP, verify with status, logs and cloud CLIs, write the run up in the research vault, then clean up. Use on "QA this CC feature", "E2E test <CC feature>", "test <capability> end to end in customer cloud", "/ai-publish-cc-qa".
---

# ai-publish-cc-qa

Built from Or's real CC QA runs (`references/case-library.md`). Commands in `references/` are ones
that worked in those runs; anything marked **unproven** never ran.

## First

1. Read `env-facts.local.md` next to this file. It is git-ignored and holds the tenant, identities,
   accounts, cloud environments, fixtures, flag catalog, log toolkits and Jenkins details. If it is
   missing, stop and ask Or. Placeholders below (`<TENANT>`, `<SANDBOX_PROFILE>`, `<CX_PROD_US>`, ...)
   come from it.
2. The run lives in the research vault: `~/work/research/<slug>/report.md` plus `scratch/`
   (`run-<date>.md`, `STATE.md`, `ground-truth-*.md`, `screenshots/`). A brain worker uses its
   `vault_entry`. Otherwise create the entry and add an `INDEX.md` row. Commit only your own paths.

## Rules (every run)

- **Target: prod `<TENANT>`.** Never another tenant: the MC admin's home tenant is a real one.
  Use staging only when Or picks it (`references/environments.md` "Staging").
- Name every test entity `zz-<ticket>-...` (rules, integrations, apps).
- **Ask before every state change** (AskUserQuestion, recommended option first): LD PR, MC save or
  apply, publish, approve or reject, delete, rollback, LZ change, anything that costs money. Or may
  batch them ("run P3-P5, ask only before Reject").
- **Only Or does these:** SSO/MFA sign-ins; pasting real keys and secrets (in the browser, never
  chat); OAuth consent; creating external OAuth apps; LD UI edits; approving deletions;
  `aws sso login` and `gcloud auth login`.
- No secrets in the vault, screenshots, chat or commits. Probe apps return codes and non-secret facts
  (field names, `hasKey`, masked values). Scaffold, upload and FileTransfer URLs carry tokens, so
  never paste them.
- Run waits in the background (`run_in_background` sleep or an until-loop). The harness blocks a
  foreground `sleep N; cmd`.
- Re-check shared state before each phase. Other sessions use the same tenant: they delete fixtures,
  leave pending changes and reuse Canary windows.

## 0. Intake

Collect the ticket, the PRs (cloud, apps, infrastructure, launchdarkly-config) with their merge
SHAs, the flags, and a one-line feature summary. Then mark which **surfaces** the feature touches.
They decide the plan.

| Surface | Signs |
|---|---|
| Backend publish gate | Management or AiPublish refuses on submit, build or deploy |
| MC UI / policy setting | apps PR under `libs/management`; a new `AiPublish*` setting |
| Manifest capability | a new key under `capabilities` in `island.app.json` |
| App runtime (template) | changes to the app template's `backend/src/island` |
| LZ template | AWS CloudFormation or GCP `setup.sh` change; an LZ version gate |
| MCP text | server instructions, tool descriptions, `get_integration` answers |
| Extension | apps extension code (app tokens, DNR rules, app list) |
| Env routing | cloud environment selection or pinning |

## 1. Facts and ground truth (read-only)

- **Deployed?** See `references/verify.md` "Deploy landed". If it isn't, stop and give Or the ETA
  (cloud main reaches prod ~1.5-2.5 h after merge when green).
- **Flag state:** `references/launchdarkly.md` "Read". Note each flag's code default.
- **Tenant state:**
  - `ai_publish_list_apps` (limit of 5 CC apps per user)
  - `ai_publish_list_integrations`
  - the cloud environments and their LZ versions (`references/environments.md`)
  - existing `zz-` rules
- **Ground truth** from the deployed SHA (`git show <sha>:<path>`; `gh pr diff <n>`). Hand cloud and
  MC to two read-only Explore agents in parallel. They can't write, so you save their output to
  `scratch/ground-truth-*.md`. Produce a table `Surface | Behavior | exact user-facing string |
  file:line`; the exact strings are the pass criteria.
- Correct the brief where the facts differ (PR already merged, a different LZ version required, a
  prerequisite feature still off in prod).

## 2. Plan, then the gate

Pick **only the dimensions that apply**. Write each case as **Action → Expected**, where Expected is
the ground-truth string. Use the skeleton in `references/report-template.md`.

| Dimension | Applies when | Typical cases |
|---|---|---|
| Flag gating | feature behind a flag | off: hidden or refused with exact text; on: works |
| MC surface | MC UI or setting | shown only where intended; validation; save, edit, delete; Pending → Apply; console errors; dark mode |
| Setting values | a rule setting | each value changes publish or runtime as coded (picking the default value is not an override) |
| Manifest validation | a capability in `island.app.json` | each invalid shape gives a build Failed with exact text; live version untouched |
| Runtime | app-visible behavior | one probe route per behavior; negatives (undeclared id, wrong user, not connected) with exact codes |
| Change after live | runtime reads policy or flags | change rule or flag after publish: live app vs republish; mind the caches |
| Approval / hold | **only** if the feature interacts with approval mode | held vs not held; reject reason reaches the publisher; approve, then it works |
| Kill switch | a flag is the off switch | flip off: refusal text, live behavior; flip back |
| Env / provider matrix | AWS and GCP differ, or an LZ version gates it | each provider; old LZ: gate text; upgrade, then pass |
| MCP text | server text changed | a **new** MCP session shows or omits it (instructions are read at initialize) |
| Logs | backend involved | Coralogix lines exist, carry ids, hold no secrets |
| Teardown | feature creates cloud resources | delete the app: resources go away (two passes, ~15 min) |

Isolate the variable: drop other capabilities from the probe that could mask a result (for example
webhooks while their flag is off). Caches to plan around: MC policy ~5-10 min after Apply, API-key
connection 20 min, OAuth tokens until expiry, MC flag changes need a new MCP session.

The plan ends with "Asks for Or". Gate with AskUserQuestion, and change nothing before Or approves.

## 3. Setup

1. **Identity checks.** Past runs were burned by both.
   - MCP: `ai_publish_list_apps` must match `<TENANT>`'s known apps, and the `ai_publish_suggest_name`
     `hostSuffix` / `connectionCheckUrl` host must fit. No tool names the tenant. If it's wrong, Or
     re-auths with `/mcp`.
   - MC: `./ictl mc status` must show `Tenant: <TENANT>`; if not, run `./ictl mc tenant <TENANT>`.
   - Note which browser identity opens the apps (the share target, from the facts file).
2. **Flags:** `references/launchdarkly.md` (one PR per change; wait for `gitops-apply`).
3. **Browser and MC:** `references/ictl-mc.md`. To test an unmerged MC PR, run the dev server on the
   PR head in your own worktree and attach Luis.
4. **Rule:** your own `zz-<ticket>` AI Publish rule at priority 1. Ask before choosing Any Source:
   while it is first, it routes every user's new apps. Set "Cloud Environment for New Apps"
   (`references/environments.md`) plus the feature's settings. Then Save → Pending Changes (check
   only yours are listed) → Apply, and wait ~5 min in the background before publishing.
5. **Probe app:** `references/publish-probe-app.md`. Check the upload URL host points at the intended
   env **before** submit.

## 4. Run and record

- One case at a time. Log it in `scratch/run-<date>.md` as you go: case id, deploymentId,
  status/stage/phase, failureReason/failureCode verbatim, op output, PASS/FAIL.
- Evidence goes in `scratch/screenshots/<case>-NN-<what>.png`, plus page snapshots (`.yml`) and
  Coralogix lines.
- Name each version after its case (`versionDescription` becomes the `ai_publish_list_versions` label).
- Before a compaction, write `scratch/STATE.md` (env, rules, fixtures, done, next).
- Record anything unexpected as a finding with request, response and expected. Don't fix backend code
  during QA. Fix MC frontend bugs in the PR under test only if Or OKs it.

## 5. Verify

Follow `references/verify.md`:
- `ai_publish_status` fields
- reachability: fetch from inside the app frame, the signed webhook, or outside-in curl
- Coralogix on `<CX_PROD_US>`: the deploy lifecycle plus the feature's own log lines
- AWS/GCP CLI checks of the resources

Use Sentry only for unexpected exceptions: CC deploy failures log at Warn and never reach it.

## 6. Report

- Prepend **Results** to `report.md`:
  - a verdict line
  - findings as `# | Finding | Severity`
  - the phase table
  - what was skipped, and why
  - open questions for Or
- Add the INDEX row and commit your own paths.
- Send a digest to the Lead, if there is one.
- If Or wants it, file all findings as one Jira follow-up (`essentials:write-jira-ticket`).

## 7. Cleanup

Ask before cleaning up: Or often keeps state for the next run. Offer this list:
- apps: `ai_publish_delete` takes two calls, then Or approves the deletion in the MC
- rule overrides: revert, or delete the rule, then Apply
- `zz-` integrations: remove them from rules first, Apply, delete, Apply
- LD targeting: one PR removing the tenant rules
- external OAuth apps and keys: Or removes them
- the ictl host and the dev server
- local webhook secret files
- `mock-writes off`

Record in `report.md` what was kept and the end state (for example, a setting left Off).

## References

| File | For |
|---|---|
| `references/ictl-mc.md` | browser attach/launch, `mc`/`pw` verbs, MC pages, rule recipe, Apply, approvals, ICTL failures |
| `references/launchdarkly.md` | read flag state, GitOps PRs to target the tenant, LD-UI-only flags, kill switch and restore |
| `references/publish-probe-app.md` | MCP publish sequence, `island.app.json` shapes, probe code patterns, refusals, versions, delete |
| `references/environments.md` | env routing and pinning, telling which env an app landed in, LZ inspection and upgrade, GCP `setup.sh`, staging |
| `references/verify.md` | deploy landed, status, reachability, Coralogix, Sentry, AWS/GCP CLI |
| `references/failure-modes.md` | known failures and noise, with fixes |
| `references/report-template.md` | vault `report.md` and run-log skeletons |
| `references/case-library.md` | past runs: surfaces, dimensions picked, lessons |
| `env-facts.local.md` | private values for the placeholders (git-ignored) |

Related skills:
- `browser-experience:open-island-canary` (browser)
- `essentials:launchdarkly-flags` and `ld-default-rules` (flags)
- `browser-experience:ai-publish-end-user-test` (staging/local publish, sandbox LZ reuse)
- `deploy-staging:cloud` (staging deploys)
