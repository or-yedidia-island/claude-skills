# Verify

## Deploy landed (before any testing)

Cloud main auto-deploys to prod: build, then `release-<sha>`, then the prod deploy job (canary region
first), ~1.5-2.5 h after merge when green. A failed build skips prod, and the next green build carries
the commits.
```bash
cd ~/work/cloud-helm-configurations && git fetch -q origin main
for s in management ai-publish mcp-gateway; do for e in prod staging; do
  t=$(git show origin/main:services/$s/$e.yaml | grep -m1 -E '^\s*tag:' | awk '{print $2}' | tr -d '"'); c=${t#*-}
  (cd ~/work/cloud; git cat-file -e "$c^{commit}" 2>/dev/null || git fetch -q origin "$c"
   git merge-base --is-ancestor <merge-sha> "$c" && echo "$s $e $t OK" || echo "$s $e $t MISSING"); done; done
```
- If `~/work/cloud` is shallow (`git rev-parse --is-shallow-repository`), `merge-base` gives false
  MISSING. Check the content at the deployed SHA instead: `git grep -c "<string from the PR>" <sha> -- services`.
- The helm tag is the desired state. Also check the prod deploy job ran its deploy stage. Credentials
  come from the env (`JENKINS_USER` / `JENKINS_TOKEN`); never print them:
  ```bash
  curl -gs -u "$JENKINS_USER:$JENKINS_TOKEN" "<JENKINS>/job/<PROD_DEPLOY_JOB>/api/json?tree=builds[number,result,building,timestamp,actions[parameters[name,value]]]{0,8}"
  curl -gs -u "$JENKINS_USER:$JENKINS_TOKEN" "<JENKINS>/job/<PROD_DEPLOY_JOB>/<n>/consoleText" | grep -E 'Stage "|skipped due|ERROR|FAILED'
  ```
  Builds can be SUCCESS while the "Deploy to Prod" stage was **skipped**.
- Is the build running? Coralogix `deployment_version` first seen per cluster:
  ```
  source logs | filter $l.subsystemname == 'ai-publish' && $d.cluster_name == 'prod-us-east-1' && $d.deployment_version != null | groupby $d.deployment_version:string as v aggregate min($m.timestamp) as first, max($m.timestamp) as last, count() as n | orderby first asc
  ```
- Staging: `curl -s https://api.staging.island.io/services/<svc>/api/v1/AppInfo/version` returns
  `commit`. Prod has no version endpoint. `git tag --contains` is no proof (failed builds are tagged).
- Waiting: a background loop every 300 s until all prod tags contain the SHA, then poll the job every
  120 s.

## Status and reachability

- `ai_publish_status`: status/stage/phase plus failureReason/failureCode verbatim. A negative passes
  when the text equals the ground-truth string **and** a live op still works afterwards.
- **In the browser, from inside the app frame.** Island wraps the app in
  `chrome-extension://<ext>/ai-app/index.html?id=<customAppId>`:
  ```bash
  ./ictl pw goto "<app url>"
  ./ictl pw run-code --timeout=90000 "async page => { const f = page.frames().find(fr => fr.url().includes('<app host part>')); if (!f) return page.frames().map(fr => fr.url()); await f.waitForLoadState(); return await f.evaluate(async () => { const r = await fetch('/api/<probe>'); return r.status + ' ' + (await r.text()); }); }"
  ```
  - The first eval can return "" while the app loads.
  - Not shared: "Access denied ... You don't have access to this app."
  - A new GCP app may open only after a browser restart (the extension caches the app list).
  - GCP can show a denied page for ~30 s after the first publish while the invoker grant propagates.
- **No user involved:** the signed webhook (`publish-probe-app.md`).
- **Outside-in, no token:**
  ```bash
  curl -sS -i https://$H/ | head                 # 302 to https://launch.island.io/?island-access-denied#...
  curl -sS -i https://$H/api/<route> | head      # 401 {"ok":false,"error":{"code":"unauthorized"}}
  curl -s https://$H/_island/health              # {"ok":true}
  ```
  The first request after go-live may be a 500 (cold start).
- **Caches when testing a change after live:**
  - policy rule: ~5-10 min after Apply
  - API-key connection: refreshes within 20 min (calls at +0 / +1 min still show the old value); don't
    redeploy mid-wait
  - OAuth access token: served until near expiry (it outlived a kill switch), so force a refresh to
    test switches
  - a header name is baked in at build
  - the runtime grant is the live version's declared list

## Coralogix

- Prod cloud services (`ai-publish`, `management`, `external-integration-auth`, `authentication`) are in
  `<CX_PROD_US>`. Staging is `<CX_STAGING_US>`; Prod EU is `<CX_PROD_EU>` (CC deploys of EU tenants
  were also seen in Prod US). The default Browser toolkits hold extension logs only. Toolkit names are
  in facts.
- Call shape. The dates are snake_case: camelCase fails with "Missing required argument 'start_date'".
  ```
  ToolSearch select:mcp__claude_ai_Island_MCP_Gateway__island_execute_<CX_PROD_US>_read_tool
  {"tool_name":"<CX_PROD_US>_query_dataprime","arguments":{"query":"source logs | ...","start_date":"<ISO Z>","end_date":"<ISO Z>","limit":50}}
  ```
  Wide scans take up to 5 min, so narrow the window. On "Failed to call custom MCP server", retry or
  shrink the window.
- **Fields:**
  - service `$l.subsystemname`, tenant `$d.tenantId`
  - app `$d.CustomAppId` (deploy path) or `$d.appId` (runtime path)
  - `$d.DeploymentId`, `$d.correlationId`, `$d.logGroup`, `$d.exception`, `$d.cluster_name`,
    `$d.deployment_version`, `$d.CloudEnvironmentId`, `$d.Provider`
  - severity `$m.severity == ERROR|WARNING|INFO`
  - exclude request lines with `!($d.message:string ~ 'Request =>')`

**Deploy lifecycle checkpoints** (AiPublish):
- AWS: `Customer Cloud build URLs signed` → `deployment enqueued` → `security scan completed` →
  `app build succeeded` → `deployment enqueued` (Release) → `app database ensured` →
  `migrations applied` → `deployment completed` | `deployment failed` (WARN, `$d.exception`).
- GCP adds `app build started`, then "isn't on its Island hostname yet, trying again shortly" (repeats),
  then `Island DNS change submitted` and `GCP app serves on its Island hostname`.
- Teardown: `app stack deletion requested` (`StackStatus`) → `teardown retry scheduled` →
  `stack delete confirmed` / `resources torn down`. Giving up shows
  `teardown cannot finish and is not retried` (ERROR).
- Integrations: `Customer Cloud app integration connect started|connected|refreshed|connect refused|key fetched`.
  Fields: `accessMode` (Interactive | OfflineForUser | OfflineAppOnly), `integrationId`, `hasKey`.
  Never key text.

**Queries that worked:**
```
source logs | filter $l.subsystemname == 'ai-publish' && $d.tenantId:string == '<TENANT>' | choose $m.timestamp, $m.severity, $d.message:string as msg, $d.CloudEnvironmentId:string as env, $d.Provider:string as prov | orderby $m.timestamp desc | limit 25
source logs | filter ($l.subsystemname == 'ai-publish' || $l.subsystemname == 'management') && $d.tenantId:string == '<TENANT>' && $m.severity != INFO | choose $m.timestamp, $l.subsystemname, $m.severity, $d.message:string as msg | orderby $m.timestamp desc | limit 15
source logs | wildfind '<customAppId>' | choose $m.timestamp, $l.subsystemname, $d.message, $d.level, $d.exception | orderby $m.timestamp asc
source logs | filter $l.subsystemname == 'ai-publish' && $d.correlationId == '<corr>' | choose $m.timestamp, $m.severity, substr($d.message:string,0,260) as msg | orderby $m.timestamp
source logs | filter $l.subsystemname == 'ai-publish' && $d.tenantId == '<TENANT>' && $d.message:string ~ 'deployment failed' | choose $m.timestamp as ts, $d.CustomAppId as app, $d.Work as work, substr($d.exception:string, 0, 1400) as ex
source logs | filter $d.message ~ 'Customer Cloud app integration' && $d.tenantId == '<TENANT>' | limit 30
source logs | filter $l.subsystemname == 'ai-publish' && $d ~~ 'security scan' | groupby $d.message:string as msg agg count() as n | orderby n desc | limit 15
source logs | filter ($l.subsystemname == 'ai-publish' || $l.subsystemname == 'authentication') && $d.tenantId:string == '<TENANT>' && ($d ~~ 'AiAppToken' || $d ~~ 'Claims') | choose $m.timestamp, $l.subsystemname, $m.severity, $d.message:string as msg | orderby $m.timestamp desc | limit 15
```
To check a feature's own lines, filter on `$d.tenantId == '<TENANT>'`, match its message text from the
ground truth, `choose` the fields, and confirm there are ids and no secrets.

**DataPrime gotchas:**

| Error | Fix |
|---|---|
| union types on `$d.message` / `$d.level` / `$d.status` | cast: `$d.message:string`, `$d.status:number` |
| `expected keyword '['` on `x in [...]` | `||` chain or `.matches(/^(a|b)$/)` |
| `unknown function countif` | `create x from if(cond,1,0)` + `sum(x)` |
| `unknown function substring` | `substr(x, 0, n)` |
| `!~` / negating `.contains` | `!($d.message:string ~ '...')` |
| tokens under 4 bytes not indexed (`~~`) | search a longer phrase or the full id |
| out of memory | shard by tenant-name range or shrink the window |
| `archiveWarning missingData` | window crosses retention: don't trust a 0 |
| result saved to a file | `jq -r .result F | jq ...` (records can be JSON or a TOON string) |
Groupby timestamps come back as ns epoch: `date -u -r <first 10 digits>`.

Noise ERRORs in ai-publish to ignore: `Received exception while fetching user-content-ai-apps-max-file-size-mb`,
`Invalid evaluation context when evaluating flag cloud-validate-database-cross-tenants-verdict`.
Also noise: `Google call failed` 16-21 times at a GCP build start (IAM propagation), and
"app account can't write logs yet".

## Sentry

Only log level Error and above reaches Sentry. CC deploy failures (`CustomerCloudDeployException`) log
at **Warn**, so they never show up. Use Sentry only for unexpected exceptions.
- Gateway `island_execute_SENTRY_read_tool`, org `<SENTRY_ORG>`, project `<SENTRY_PROJECT>`.
- `SENTRY_GET_ORGANIZATION_ISSUE_DETAILS {"organization_id_or_slug":"<org>","issue_id":"<SHORT-ID>"}` takes
  short ids.
- `SENTRY_RETRIEVE_ISSUE_EVENTS_BY_ID` needs an **integer** `issue_id`.
- `SENTRY_RETRIEVE_PROJECT_ISSUES_LIST {"project_id_or_slug":"<project>","query":"..."}` takes
  `statsPeriod` of `''`, `24h` or `14d` only.
- Org-wide event search returns 403.
- Tags `tenantId`, `release`, `correlationId` join to Coralogix.

## AWS (read-only, `AWS_PROFILE=<SANDBOX_PROFILE>`, us-east-1)

```bash
F=$(aws lambda list-functions --query "Functions[?contains(FunctionName,'<appId8>')].FunctionName" --output text)
aws logs filter-log-events --log-group-name /aws/lambda/$F --start-time $(( ($(date +%s)-600)*1000 )) --filter-pattern '"error"'
aws cloudformation describe-stack-events --stack-name island-app-<key>-<appId> --max-items 10
aws cloudformation describe-stack-events --stack-name <s> --query 'StackEvents[?ResourceStatus==`DELETE_FAILED`]|[0:5].[Timestamp,LogicalResourceId,ResourceStatusReason]' --output table
aws iam list-roles --query "Roles[?contains(RoleName,'<appId8>')].RoleName"
aws scheduler list-schedule-groups --name-prefix island-app-<key>; aws scheduler list-schedules --group-name island-app-<key>-<appId>
aws rds describe-db-clusters --query 'DBClusters[?starts_with(DBClusterIdentifier,`island-ai-publish`)].[DBClusterIdentifier,HttpEndpointEnabled,Status]' --output text
aws cloudtrail lookup-events --lookup-attributes AttributeKey=ResourceName,AttributeValue=<res> --start-time <t0> --end-time <t1> --output json | jq -r '.Events[] | "\(.EventTime) \(.EventName) \(.Username)"'
```
- An empty `UPDATE_ROLLBACK_COMPLETE: .` reason means: read the stack events.
- CC build logs stay in the customer's artifacts bucket (unproven how to read them).
- Expired SSO means Or runs `aws sso login --profile <SANDBOX_PROFILE>`.

## GCP

See `environments.md` for resources. Logs:
```bash
gcloud logging read 'resource.type="cloud_run_revision" AND resource.labels.service_name="island-front-<sfx>" AND timestamp>="<T>"' --project $P --limit 60 --format='value(timestamp.date("%H:%M:%S"),httpRequest.status,httpRequest.requestUrl,jsonPayload.message)'
gcloud logging read 'resource.type="cloud_run_revision" AND resource.labels.service_name="island-app-<appKey>" AND severity>=WARNING' --project $P --limit 20 --freshness=15m
gcloud workflows executions list island-identity-broker-<sfx> --location $R --project $P --limit 3 --format='value(startTime.date("%H:%M:%S"),state)'
```
Token-leak check: over the last N hours of front and app logs, count JWT-like `eyJ...` and
`Bearer <20+ chars>`. Expect 0.
