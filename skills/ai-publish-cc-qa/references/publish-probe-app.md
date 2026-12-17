# Publishing probe apps with the island-ai-publish MCP

Follow the server's own instructions and the scaffold's `AGENTS.md` over this file. If a step only
worked because of outside knowledge, that's a finding against the server text. Don't run the full
app locally (`npm run dev`). `npm run package` is the build check.

## Reuse before scaffolding

- Each user may hold 5 CC apps (`ai_publish_suggest_name` refuses: "You have reached your limit of 5
  Customer Cloud apps..."). Prefer `ai_publish_update` on an existing probe app.
- A probe app kept from past runs (path in facts) already has offline integrations, a signed webhook,
  scheduled jobs and a `job_runs` table. Refresh its template when the feature changed the template
  (below).
- An app is **pinned to the env it was first deployed in**. To test another env, publish under a new
  name: copy with `rsync -a --exclude node_modules --exclude .island --exclude frontend/dist src/ dst/`,
  then `sed` the name in `island.app.json`, `package.json` and `package-lock.json`.

## New app sequence

1. `ai_publish_list_apps {}`: tenant sanity check and free slot.
2. `ai_publish_suggest_name {"appName":"zz-<ticket>-probe"}` returns `valid`, `hostSuffix` and
   `connectionCheckUrl`. GET it: `curl -s --max-time 15 "<connectionCheckUrl>"` should print `ok`.
   **Show the name to Or and wait for approval** (a server rule).
3. `ai_publish_scaffold_app {"appName":...}` returns a `downloadUrl` (expires in ~10 min; never paste
   it):
   ```bash
   curl -sS --max-time 60 -o <scratch>/tpl.tar.gz '<downloadUrl>' && tar -tzf <scratch>/tpl.tar.gz | grep -E '^\.\./|^/' | head -2
   tar -xzf <scratch>/tpl.tar.gz && rm <scratch>/tpl.tar.gz && cat <app>/island.app.json
   ```
   If the feature changed the template, wait until prod serves the new template.
4. `ai_publish_list_integrations {}` / `ai_publish_get_integration {"integrationId":"<id>"}` give
   kind, `call`, `fields`, `header`, `baseUrl` and rules. Re-check right before building, because
   other sessions delete fixtures.
5. Edit `island.app.json` and add one probe route per behavior. Never edit `backend/src/island/`.
   Add no new npm dependencies.
6. Build:
   ```bash
   npm install --no-audit --no-fund && npm run package   # the template ships no lockfile, so `npm ci` fails
   grep -c "<runtime marker>" .island/index.mjs          # optional: the feature's runtime marker is bundled
   ```
7. `find frontend/public -type f -size +4096k`, then
   `ai_publish_prepare_assets {"appName":...,"files":[...]}` returns a `prepareId` (one per upload).
8. Scan, zip and hash:
   ```bash
   grep -rIl -E "sk-|AKIA|BEGIN PRIVATE" --exclude-dir=node_modules --exclude-dir=.island .
   Z=<scratch>/<app>-<case>.zip; rm -f $Z
   zip -qr $Z . -x 'node_modules/*' -x '*/node_modules/*' -x '.island/*' -x 'frontend/dist/*' -x '.git/*' -x '.env' -x '*.env'
   stat -f %z $Z; openssl dgst -sha256 -binary $Z | base64
   ```
9. `ai_publish_get_upload_url {"appName","prepareId","sha256":"<b64>","sizeBytes":N}` returns
   `uploadId` and `uploadUrl`. **Check the env now**: an AWS URL is a FileTransfer link with
   `x-amz-checksum-sha256`, a GCP URL is `storage.googleapis.com/<project>-island-artifacts-...`
   (see `environments.md`). Wrong env? Stop: fix the rule, wait out the cache, and get a **new**
   prepareId and upload URL.
10. Upload (expect 200):
    ```bash
    # AWS
    curl -sS -o /dev/null -w '%{http_code}\n' -X PUT "<uploadUrl>" -H "x-amz-checksum-sha256: <b64>" -H 'Content-Type: application/octet-stream' --data-binary @$Z
    # GCP
    curl -sS -o /dev/null -w '%{http_code}\n' -X PUT "<uploadUrl>" -H "x-goog-meta-island-sha256: <b64>" -H 'Content-Type: application/octet-stream' --data-binary @$Z
    ```
    Use `curl --upload-file` for very large zips (`--data-binary` loads the zip into memory).
11. Optionally call `ai_publish_ask_publish_questions {"appName"}`. It returned `asked:false` in every
    run; it is not an env picker.
12. Submit:
    ```json
    {"appName","uploadId","displayName","icon":{"svg":"<svg ...>"},
     "description":{"summary","data","audience","reach"}, "previewDecision":"skipped_by_user"}
    ```
    - A new app needs an approved preview or `previewDecision: "skipped_by_user"`. Ask Or (they have
      skipped it every time; the preview shows only the mock frontend).
    - `description.data` must be at most 100 chars.
13. Poll `ai_publish_status {"deploymentId"}` after `autoCheckAfterSeconds`, with a background sleep
    of 90-300 s. A build plus deploy takes ~4-8 min (GCP is slower).

Updates: new prepare_assets → zip → upload URL → PUT →
`ai_publish_update {"appName","uploadId","versionDescription":"<case id + what>"}`.
Same app id, same URL.

## Status fields

`status` (Building | Failed | RejectedByPolicy | PendingApproval | Rejected | Succeeded), `phase`,
`stage` (Build | Deploy | Approval | Live), `scanState`, `failureReason`, `failureCode`, `failureLog`,
`url`, `myAppsUrl`, `myAppsLaunchUrl`, `securityScan{...}`, `deletion`, `autoCheckAfterSeconds`,
`instructions`.
- Template scan noise: a SAST High in `scripts/package.mjs` and a Medium `uuid` dependency. The scan
  still shows Passed. Ignore them.
- RejectedByPolicy can keep `phase: "Building app"` (cosmetic).
- Policy refusals carry instructions like "This publish didn't go live: ... only an admin can change
  that. ... Retrying won't help."

## island.app.json

Template:
```json
{"schemaVersion":1,"name":"<app>","runtime":"nodejs22","accessDeniedRedirect":true,
 "capabilities":{"database":true,"integrations":[]},
 "frontend":{"dist":"frontend/dist"},"backend":{"entry":"backend/src/index.ts"},"migrations":"migrations"}
```
Capability shapes used so far:
```json
"integrations": ["<integration guid>", ...],
"offlineIntegrations": ["<guid also listed in integrations>"],
"webhooks": [{"name": "probe"}],
"schedules": [{"name": "tick", "cron": "* * * * *", "timezone": "UTC"}]
```
For manifest negatives:
- Keep a known-good copy (`cp island.app.json <scratch>/island.app.json.good`) and restore it after
  each negative.
- Edit with small `python3` json load/dump scripts, one variant per case.
- After a failed republish, call a live op to prove the live version is untouched.

## Probe code patterns

- **Return only codes, statuses and non-secret facts** (field names, `hasKey`, an email, values masked
  `v.slice(0,2)+'****'+v.slice(-2)`). Never return tokens, keys or raw provider bodies.
- **Integrations** (from `./island`): `getApiKeyConnection(c, id)` returns `{fields}`, and
  `getOAuthConnection(c, id)` returns a token. On failure catch `IslandIntegrationError` and return
  `{code}` with 403. Codes seen:
  - `not_supported`: GCP env without runtime vars
  - `connect_required`: OAuth not connected
  - `integration_not_allowed`: undeclared or unapproved
  - `reconnect_required`
  - provider-side `insufficient_scope`
- **Harmless provider calls:**
  - echo APIs: `https://httpbin.org/anything` or `https://postman-echo.com/get`, sending the key in
    the configured header
  - Gmail `GET https://gmail.googleapis.com/gmail/v1/users/me/profile` returns `{emailAddress}`
  - GitLab `/api/v4/user`, GitHub `/user`
  - OpenAI chat with `max_tokens: 5`, on a spend-capped key Or typed
- **No-user entry point (signed webhook):**
  ```ts
  app.webhook('probe', hmacVerifier({ secret: async () => (await getSecret('probe')) ?? '', header: 'x-probe-signature' }),
    async ({ body, db }) => runProbe(db, (body ?? {}) as ProbeRequest, 'webhook'))
  ```
  - URL: `POST <app-url>/api/_public/probe`.
  - Generate the secret locally (`umask 077; openssl rand -hex 32 > <scratch>/probe-webhook-secret`).
    Or pastes it on the app's Webhooks page (`https://launch.island.io/?island-page=app-webhooks&app-id=<appId>`).
  - The app caches the secret for ~60 s.
  - Keep the secret only in the session scratchpad, and grep the vault for it before committing.
  - Signer:
    ```bash
    SIG=$(printf '%s' "$BODY" | openssl dgst -sha256 -hmac "$SECRET" -hex | awk '{print $NF}')
    curl -s --max-time 40 -w '\nHTTP %{http_code}\n' -X POST "$URL" -H 'Content-Type: application/json' -H "x-probe-signature: $SIG" --data-raw "$BODY"
    ```
    A bad signature returns 401 `invalid_signature`.
- **Offline APIs:** `listConnectedUsers`, `isConnectedFor`, `getOAuthConnectionFor`,
  `getApiKeyConnectionOffline`. To force a real Island refresh, expire the row in
  `__island_integration_tokens`. When you copy rows for a fake user, use an explicit column list and
  `ON CONFLICT DO UPDATE`: a naive UPDATE renames the real grant.
- **Jobs:** `app.schedule('<name>', async ({ name, scheduledFor, db }) => ...)`, registered before
  `export const handler = app.handler`. Write a `job_runs` row first (attempt count), then the result.
  Read the rows back through the signed webhook.
- **RDS Data API:** ISO string params arrive as text, so cast with `${iso}::timestamptz`.
- **Env proof:** add `GET /api/runtime` returning
  `cloud = K_SERVICE ? 'gcp' : (AWS_LAMBDA_FUNCTION_NAME||AWS_EXECUTION_ENV) ? 'aws' : 'unknown'`
  plus the region.
- **Connect button:** `window.open('/api/_island/oauth/start?integrationId=' + id)`. Or clicks it and
  consents.

## Refresh an existing app's template

```bash
git -C ~/work/cloud archive <prod-sha> services/AiPublish/ZA.Services.AiPublish.Logic/CustomerCloud/Source/AppTemplate | tar -x -C <tmp>
```
Diff against the app, back up the old `backend/src/island`, then replace `backend/src/island`,
`AGENTS.md` and `CLAUDE.md`. A template refresh makes older versions non-rollbackable
(`blockedReason: MigratedSince`).

## Versions, rollback, sharing, delete

- `ai_publish_list_versions {"appName"}` lists versions with `label`, `isLive`, `status`,
  `canRollback`, `blockedReason` and `needsApproval`.
- `ai_publish_rollback {"appName","deploymentId"}`: the first call returns `needsConfirmation` and a
  `confirmationCode`. Ask Or, then call again with the code.
- `ai_publish_get_access {"appName"}` and
  `ai_publish_share {"appName","addPeople":["<browser identity>"]}`. Share with the **browser Island
  identity** (facts), not the MC admin email: that comes back in `notApplied`.
- `ai_publish_delete {"appName"}`: the first call returns a confirmation token, the second call with
  `confirmationToken` puts it in "Pending admin approval", and **Or approves** on the Deployments page
  (the auto-mode classifier blocks the agent from approving its own deletion).

## Publish failures seen

| Symptom | Handling |
|---|---|
| `ai_publish_submit` "The operation timed out." (every GCP first publish) | don't resubmit: the deployment exists. `ai_publish_list_apps` → deploymentId → `ai_publish_status`. A retry says "The previous ai_publish_submit for this upload is still running" |
| "Every upload for this app needs a prepareId" | call `ai_publish_prepare_assets` first |
| "A new app needs an approved preview..." | ask Or, then `previewDecision: "skipped_by_user"` |
| `prepare_assets`: "No connected cloud environment..." | wrong tenant in the MCP, or no Connected env |
| `CustomerCloudEnvironmentChanged` | env changed between upload and submit: new prepare, upload, submit |
| RejectedByPolicy "The app uses integrations its publisher may not use..." | the integration isn't in the rule's allowlist, or the cache is stale; only ids **added** versus live are checked |
| MCP call "still running ... moved to background" | wait for the notification |
