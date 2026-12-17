# Case library: past CC QA runs

Worked examples, not a template. Each run picked the dimensions its surfaces needed. Full plans,
run logs and findings are in the vault paths given.

## Offline access to integrations (no signed-in user)

- **Vault:** `~/work/research/cc-offline-access-e2e/` (report, `scratch/run-*.md`, `STATE.md`, screenshots).
- **Surfaces:** backend gate (flag), MC setting (Off / Admin approval / On), manifest
  (`offlineIntegrations`), app runtime, logs.
- **Dimensions picked, all passed:**
  - Flag gating: off refused at Deploy; on works.
  - Runtime happy path via the signed webhook: users, connected, token cached, forced refresh, API
    key, bad signature → 401.
  - Runtime negatives: key on an OAuth integration, undeclared id, wrong user, unknown user, each
    with its exact code.
  - Logs: `accessMode` values, no secrets.
  - Manifest validation: offline id not in integrations; duplicate id.
  - Approval/hold, because the setting has an Admin approval value: same list not held, narrower list
    not held, an added integration held; reject reason surfaces; approve works.
  - Setting Off after live: live app keeps working, republish refused, rollback blocked.
  - Kill switch: an LD variation flip, then restore.
- **Skipped:** garbage setting values, and the 429 path (the rate-limit flag was absent, so the mode
  was logging-only).
- **Exact strings (examples of ground-truth pass criteria):**
  - "Offline access is not available to this organization's apps yet; remove capabilities.offlineIntegrations from island.app.json."
  - "island.app.json lists integration <id> in capabilities.offlineIntegrations but not in capabilities.integrations; an offline integration must also be declared there."
  - RejectedByPolicy `OfflineAccessNotAllowed`: "...the organization's AI Publish setting Offline Access to Integrations is Off for its apps..."
  - Kill switch: "Offline access is switched off for this organization's apps".
- **Lessons:**
  - The MC setting section was hidden (missing category flag).
  - The prerequisite webhooks feature was off in prod and needed its own targeting.
  - A cached OAuth token outlived the kill switch.
  - The review drawer showed "Integrations: Not read" on versions held after build.
  - The refusal log lacked app/integration ids.

## Scheduled jobs

- **Vault:** `~/work/research/cc-schedules-e2e/` (also `scratch/ground-truth-{cloud,mc-ui}.md`, `scratch/probe/`).
- **Surfaces:** backend gate, MC setting (Allow Scheduled Jobs) plus a jobs tab and logs in MC,
  manifest (`schedules`), app runtime (template marker), LZ template (AWS v19+, GCP v16+).
- **Dimensions:**
  - Flag gating.
  - Setting values: Disabled → `SchedulesNotAllowed`.
  - Env/LZ gate: old LZ → `SchedulesUnsupportedLandingZone`; Or upgraded the LZ, then pass.
  - Manifest validation: 6-field cron, `L`, both day fields, bad TZ, bad name, duplicate, 11 jobs.
  - Old-template marker.
  - Runtime: jobs fire; read results back through the webhook.
  - Cloud resources: AWS Scheduler group/schedules, `-sched` role, Lambda logs.
  - Offline calls from inside a job.
  - Then retries / at-least-once, approval hold (EveryVersion), redeploy keeps jobs, setting off after
    live, flag kill, removing jobs, teardown, GCP.
- **Exact strings:**
  - "This account's landing zone does not support scheduled jobs yet. Update the landing zone stack..."
  - "capabilities.schedules[0].cron '0 9 1 * 1' restricts both day of month and day of week; restrict only one and leave the other *..."
  - "capabilities.schedules lists 11 jobs; an app can have at most 10."
- **Lessons:**
  - The MC category was `visible: never`, so only the all-settings flag showed it.
  - The LZ gate runs before the setting check, so the setting refusal appears only after the upgrade.
  - The MC offered the LZ version LD served an internal segment (older), not the newest.
  - AGENTS.md said jobs can't call integrations, but offline calls from jobs worked.
  - The local cloud clone was shallow (false "not deployed").
  - Needed a `::timestamptz` cast in the RDS Data API.

## Customer Cloud LLM / model providers

- **Vault:** `~/work/research/cc-llm-manual-test-plan/` (report + `scratch/run-*.md`).
- **Surfaces:** backend gate (a new server-side flag), MC model-provider integrations plus rule
  settings (`AiPublishModelProvider`, `AiPublishAllowedModels`, `AiPublishDefaultModel`), MCP text
  (`get_integration` fields/rules/models), app runtime.
- **Dimensions:** flag gating (off cases never ran: Or had already turned it on), MCP answer shape per
  integration kind, runtime per provider (key provider, gateway with `/v1` normalization, keyless
  private gateway), negatives (undeclared id → `integration_not_allowed`), change after live (removing
  an id from the rule: the live app still works; republishing with it still succeeds because only
  **added** ids are checked).
- **Lessons:**
  - The tenant default env was GCP, so every call returned `not_supported` until routed to AWS.
  - The flag was shipped inert and Or targeted it in the LD UI (R13 at the time).
  - The private-gateway models picker was empty (filed as a follow-up).
  - Fixtures were kept for demos.

## MC custom API integrations (MC frontend PR, plus an app)

- **Vault/handoff:** `~/work/handoffs/IL-173573-prod-fe-test-plan.md` and `~/work/handoffs/IL-173573-prod-test-run/results.md`
  (older run kept in handoffs; new runs go in the vault).
- **Surfaces:** MC UI (tested through the local dev server + Luis against the prod backend), the
  backend Discover endpoint, MCP text, app runtime.
- **Dimensions:**
  - MC: gating per page and absence from other pages' pickers; create/validate/edit/delete
    (validation messages verbatim); OAuth discovery success and failure paths; console errors; dark
    mode.
  - App: API-key echo route, base URL change without republish (≤20 min cache), header change (baked
    at build), OAuth before and after Connect.
- **Lessons:**
  - The MCP was signed in to the wrong tenant.
  - The first app landed on GCP, so it was republished as a new AWS app.
  - "Test Integration" passed while the app call got a 403 `insufficient_scope`.
  - The delete dialog ignored AI Publish rule usage (an FE fix in the PR).
  - Pending changes from older sessions blocked the app from seeing integrations.

## Multi-environment per tenant (env routing and pinning)

- **Surfaces:** env routing (policy rule assigns user → env), MCP upload, status URL.
- **Dimensions:**
  - Each user → their env (AWS user → AWS, GCP user → GCP), switching the MCP identity between
    publishes.
  - Pinning: after reassigning in the rule plus a 10 min wait, an update to the old app stays on AWS
    (S3 upload, same execute-api URL) while a new app goes to GCP.
  - Skipped: the no-assignment default, and the disconnect refusal.
- **Proof used:** upload URL host, `status.url`, `dig` (env id in the CNAME), response headers, a
  `/api/runtime` route.

## Multi-LZ in one GCP project, and GCP E2E

- **Surfaces:** LZ template (`setup.sh` modes, suffixed names, peers), cert/DNS, app front.
- **Dimensions:**
  - Two LZs side by side, each with its own names; the peer prompt.
  - `--stop-app` without `--suffix` is refused.
  - A shared cert across maps.
  - Validate both tenants, each LB serving only its own cert.
  - Publish per tenant.
  - Cut-off of one LZ with the other unaffected (snapshot diff), then reinstall + `--start-app`.
  - Stop/start one app.
  - MC delete with the peer present (two passes).
  - Front negatives (forged headers stripped, size and time limits, cross-app token refused).
- **Lessons:**
  - Submit timed out on every GCP first publish, but the deployment existed.
  - A new GCP tenant was missing 3 of the 5 GCP flags (each gives a distinct denied symptom).
  - TF state was lost when the first apply failed outside Cloud Shell.
  - The broker needed `--start-app` after a cut-off.
