# Known failures, traps and noise

Use this to tell "the test setup is wrong" and "known noise" apart from a real finding.

## Setup traps (they burned past runs)

| Symptom | Cause | Fix |
|---|---|---|
| App or prepare lands in the wrong tenant; `get_access` says "App <id> was not found." | the island-ai-publish MCP is signed in to another tenant (once a real one) | check `list_apps` and the `suggest_name` host before scaffolding; Or re-auths `/mcp` (sometimes twice) |
| Integrations return `not_supported` | app landed in a GCP env without runtime vars (the tenant default) | route to AWS with the rule override; the app is pinned, so republish under a new name |
| Fresh upload URL still in the old env after changing the rule | existing apps stay pinned, or the policy cache hasn't refreshed | new app name, or wait ~5-10 min and get a new prepareId and upload URL |
| `list_integrations` doesn't show a new or edited integration | MC change not Applied, or the policy cache | Pending Changes → Apply (list the entries first), wait 5-10 min |
| Integration "not one this organization lets apps use" | not in the rule's "Integrations Bring Your Own Cloud Apps Can Use" (empty by default), or edited the wrong setting ("AI Platform Integrations" is for LLM providers) | override the right setting in your rule |
| A new MC setting section is missing | category flag off, or the category is `visible: never` | `launchdarkly.md` "MC settings visibility" |
| Backend still refuses after `ictl mc flags set` | Quick Flag only changes the MC frontend | target the flag via launchdarkly-config |
| Flag-off baseline unexpectedly on | Or already turned the flag on | read the git-synced state before the baseline |
| Fixtures gone mid-run | another session's cleanup deleted them | re-check `list_integrations` and the rules before each phase |
| A prerequisite feature is off in prod (e.g. webhooks) | the feature depends on another gated feature | plan extra LD targeting, or drop that capability from the probe |
| A setting value has no effect | picking the default value doesn't register as an override | pick a non-default value, or compare against the default rule |
| Rule won't save | the LLM settings need a Default Model | set it, or don't touch those settings |
| MC admin can't open the app | MC admin identity ≠ browser Island identity | share with the browser identity (facts) |
| Gate text only shows up on the 2nd try | gates run in order (LZ version gate at build before the policy setting check) | test the later gate after clearing the earlier one |
| Agent blocked from approving its own deletion, or from creating an Any-Source rule | auto-mode classifier | ask Or (AskUserQuestion); Or approves |

## Tooling traps

| Symptom | Fix |
|---|---|
| `sleep N; cmd` blocked | `run_in_background` sleep or an until-loop |
| zsh: `git add $F` pathspec error | explicit paths (or `${=F}`); quote globs |
| background Explore agent can't write files | parent saves its output |
| agent died "Not logged in" / AWS or gcloud SSO expired | Or re-logs in; redo inline |
| Mac slept overnight | ictl host dead, MC session expired, Claude login expired: re-attach, Or signs in |
| the status-line watcher posts a stale notice for a merged LD PR | noise |

## Product failures seen in prod (real, mostly fixed)

| Symptom (where) | Cause / status |
|---|---|
| `ai_publish_submit` times out on a GCP first publish (every time) | the deployment is created anyway: `list_apps` → `status`, don't resubmit |
| Denied page for ~30 s after a GCP first publish (front logs `cloud run refused` 403) | invoker grant propagation: reload after a minute |
| New GCP app opens only after a browser restart | the extension caches the app list (~5-10 min) |
| GCP app denied page that persists | missing tenant GCP flags (facts), old extension, or per-app tokens off. Check Coralogix for `AiAppToken` (none means the extension never asked) |
| GCP first deploy in a new project: `invalid bucket "<num>-<loc>-blueprint-config-<hex>"` | Infra Manager's random artifacts bucket, fixed in the LZ template. Workaround: extra binding |
| setup.sh "Workflows service agent does not exist" | first Workflows use in a new project: re-run the same command |
| setup.sh "Checking project" silent for minutes | ~50 serial gcloud calls: not hung |
| Org policy `sql.managed.restrictPublicIp` blocks public network mode | install private |
| Apps don't start after a re-install following `--cut-off` | run `--start-app=<appKey> --suffix=<sfx>` |
| MC app delete leaves SA / repo / DB for ~15 min | two-pass teardown (retry every 900 s): wait before calling it a leak |
| AWS app has no islandpublish.ai hostname | by design unless tenant-hostnames is on and the cert is ready; that flag on an old LZ broke deploys (needs a newer LZ) |
| `Customer Cloud deployment failed` with `Build FAILED ... npm run package` (exit 1, or 254 for a missing file) | the app's own code; the next upload fixes it |
| `could not assume ... -deployer (AccessDenied)` | LZ stack gone or redeploying, or wrong ExternalId/principal: reconnect the Cloud Environment |
| `HttpEndpointNotEnabledException` | the LZ Aurora cluster was deleted out of band |
| Teardown `DELETE_FAILED` repeated, then `teardown cannot finish` | reason not logged: read the stack events in the customer account |
| AWS LZ create: IAM names exist | orphans from an old stack deleted with retain |
| `security scan could not run` / `source is too large for its security scan` | Cycode timeout or size: non-blocking |
| STS `Rate exceeded` on GetUpload / StartBuild | AssumeRole throttling: one-off |
| Security scan `NotScanned` on some tenants | scan not enabled there |

## Findings patterns worth checking on every new CC feature

- MC setting section hidden by a missing category flag or `visible: never`.
- The review drawer shows a field as "Not read" for a version held after build (checks skipped on held
  versions).
- A cached token outlives a kill switch.
- A refusal log line lacks the app or integration id.
- The MCP status text for a held version says "before it builds" and names no reason.
- AGENTS.md claims something the runtime contradicts (test the claim).
- LD variation labels don't match their values.
