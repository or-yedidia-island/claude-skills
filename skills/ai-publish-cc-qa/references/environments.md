# Cloud environments: routing, detection, landing zones, staging

The tenant's environments, accounts, projects, LZ ids and versions are in `env-facts.local.md`.

## How a new app's env is chosen

- The caller's AI Publish policy rule sets **"Cloud Environment for New Apps"**
  (`AiPublishCustomerCloudEnvironment`), and several envs may be allowed. With no assignment, the
  default is the **oldest env by creation date**, and it must be Connected.
- **An app stays pinned** to the env of its first deployment, and changing the rule never moves it.
  To test another env, publish a new app.
- A rule change takes effect after Apply plus ~5-10 min of policy cache. If an app lands in the wrong
  env, check this first.
- Refusals the resolver returns:
  - "No connected cloud environment. Connect a cloud environment in the Management Console first."
  - "The cloud environment your AI Publish policy assigns is not connected. Ask your admin to connect it or change the policy."
  - "The cloud environment your AI Publish policy assigns no longer exists. Ask your admin to change the policy."
  - "Your AI Publish policy could not be read, so the publish was not started. Try again in a few minutes."
  - `CustomerCloudEnvironmentChanged`: the env changed between upload and submit.
- Neither `ai_publish_submit` nor `scaffold` has an env parameter, and `ai_publish_ask_publish_questions`
  is not an env picker.
- **Routing recipe:**
  1. Override "Cloud Environment for New Apps" in your own `zz-<ticket>` rule (priority 1).
  2. Apply, then wait ~5 min in the background.
  3. Get a **new** prepare_assets and upload URL; the old ones keep the old env.
  4. Check the host, then publish.
  5. Revert the override and Apply.

  While it is set, the rule routes every matching user's new apps, so ask Or first.
- If the tenant's default env is a GCP spike without the runtime variables, every integration call
  returns `not_supported`. Route integration tests to AWS.

## Which env did the app land in?

1. **Before submit** (creates nothing), from the `ai_publish_get_upload_url` result:
   - **AWS:** `uploadUrl` is a FileTransfer link (`.../McpGateway/FileTransfer/...`) and the PUT
     needs `x-amz-checksum-sha256`.
   - **GCP:** `https://storage.googleapis.com/<project>-island-artifacts[-<sfx>]/...` signed by
     `island-deployer[-<sfx>]@<project>`. The project and LZ suffix are visible; the header is
     `x-goog-meta-island-sha256`.
   - The `connectionCheckUrl` host also gives the region: `api.island.io` is US,
     `api-eu-central-1.island.io` is EU.
2. **`ai_publish_status.url`:**
   - **GCP:** always `https://<app>.<tenantLabel>.islandpublish.ai`.
   - **AWS:** `https://<id>.execute-api.<region>.amazonaws.com`, unless the tenant-hostnames flag is on
     and the env has a ready Island certificate (then `<app>.<label>.islandpublish.ai`).
3. **DNS and headers:**
   ```bash
   dig +short <app>.<label>.islandpublish.ai     # CNAME <envId>.lz.islandpublish.ai. + the LB IP: the env id is in the name
   curl -sI -m 20 https://<host>/ | grep -iE "^(HTTP|server|via|x-amz|apigw|x-goog)"
   ```
   - GCP sends `server: Google Frontend` and `via: 1.1 google`; AWS execute-api sends
     `apigw-requestid`.
   - The `*.islandpublish.ai` wildcard resolves to CloudFront (V1), so a wrong name still resolves.
     Compare against the LB IP.
4. **Inside the app:** a `/api/runtime` probe route (`publish-probe-app.md`).
5. **Cloud resources:** AWS stack `island-app-<tenantKey>-<appId>`, Lambda `island-app-<tenantKey>-<appId>`.
   GCP Cloud Run service `island-app-<appKey>` (below).

The tenant key is the first 8 hex of sha256(tenantId): `printf '<tenant>' | shasum -a 256 | cut -c1-8`.
It names everything (`island-ai-publish-<key>` LZ stack, `-deployer` / `-build` roles, the Aurora
cluster, `island-app-<key>-*` stacks). The customer's LZ account is not logged by Island; read it from
the MC Cloud Environment drawer.

## AWS landing zone

Read-only, after Or runs `aws sso login --profile <SANDBOX_PROFILE>`. Never use a prod profile for LZ
work.
```bash
export AWS_PROFILE=<SANDBOX_PROFILE> AWS_REGION=us-east-1
aws cloudformation describe-stacks --query "Stacks[?starts_with(StackName,'island-ai-publish-') && !contains(StackName,'app')].{n:StackName,s:StackStatus,o:Outputs[?contains(OutputKey,'Version')||OutputKey=='TenantKey']}" --output table
aws cloudformation describe-stacks --stack-name island-ai-publish-<key> --query "Stacks[0].[StackStatus,LastUpdatedTime,Outputs[?OutputKey=='LandingZoneVersion'].OutputValue|[0]]" --output text
aws cloudformation describe-stacks --stack-name <stack> --query "Stacks[0].Parameters[?ParameterKey=='IslandPrincipalArn'].ParameterValue" --output text   # which Island env it trusts
aws cloudformation describe-stack-events --stack-name <stack> --max-items 5
```
- Feature outputs such as `<Feature>Supported` sit next to `LandingZoneVersion`.
- **Upgrading an LZ.** Or does this; it can cost money, since some versions add a NAT gateway.
  1. The LZ-version flag serves the target version for `<TENANT>` (LD UI, `launchdarkly.md`).
  2. In the MC: Cloud Environment → env → template.
  3. In the AWS console: CloudFormation → stack → Update stack → Replace template.
  4. Watch `describe-stacks` until `UPDATE_COMPLETE`.

  The MC offers whatever version LD serves the tenant. If the tenant matches an internal segment
  first, it gets an older version.
- **Creating an LZ fails because IAM names already exist:** these are orphans from an old stack
  deleted with retain (MC disconnect never deletes the LZ stack). Delete the orphans, then quick-create
  again.
- For staging/local LZ reuse in the sandbox account (one LZ per tenant), see
  `browser-experience:ai-publish-end-user-test` (`landing-zone.sh`).

## GCP landing zone

gcloud runs as Or. "Reauthentication failed" means Or runs `! gcloud auth login`. **Always pass
`--project`.**
```bash
P=<GCP_PROJECT>; R=<GCP_REGION>
gcloud storage cat gs://$P-island-lz-state-<sfx>/landing-zone/outputs.json | jq -c '{v:.LandingZoneVersion, peers:.PeerSuffixes}'
gcloud storage cat gs://$P-island-lz-state-<sfx>/landing-zone/inputs.json | jq -c '{tenant_id,region,network_mode,tenant_label}'
gcloud infra-manager deployments list --project $P --location $R --format='table(name.basename(),state,updateTime)'
gcloud run services list --project $P --format='value(metadata.name,metadata.labels.island-app-id)'
gcloud sql databases list --instance island-<tenantKey>-<sfx> --project $P --format='value(name)'
gcloud run services get-iam-policy island-app-<appKey> --region $R --project $P --format=json | jq -c .bindings
gcloud run services describe island-front-<sfx> --region $R --project $P --format=json \
  | jq -r '.spec.template.spec.containers[0].env[] | select(.name|test("TUNABLES|HOST|ISSUER|DENIED|AUDIENCE|TENANT")) | "\(.name)=\(.value // "(from secret)")"'
```
**setup.sh.** The MC shows the exact command, with a presigned bundle URL; never paste that URL.
- It normally runs in Cloud Shell as an Owner.
- Modes: install or re-run, `--cut-off`, `--stop-app=<appKey>`, `--start-app=<appKey>`,
  `--destroy`, `--force-unlock=<id>`. Pass `--suffix=<sfx>` when the project holds several LZs.
- A clean install takes ~15-25 min, and "Checking project" is silent for 1.5-4 min (not hung).
- After install, Or clicks **Validate** in the MC. The certificate goes from Verifying to ACTIVE in
  ~8-12 min:
  ```bash
  gcloud certificate-manager certificates list --project $P --format=json | jq -r '.[] | [(.name|split("/")[-1]), (.managed.state // "self")] | @tsv'
  echo | openssl s_client -connect <LB_IP>:443 -servername x.<label>.islandpublish.ai 2>/dev/null | openssl x509 -noout -subject
  ```
- A GCP tenant needs the 5 GCP flags (facts), and the browser must be restarted after flipping them.
- **Snapshot diff for isolation tests:** dump sorted one-line facts for SAs, WIF pools, Cloud Run
  services and their IAM, workflows, IM deployments, AR repos, SQL dbs and map entries, before and
  after each destructive step. Then `diff` them ("0 changed lines mention <other sfx>").

**Teardown.**
1. Delete the apps (two passes, ~15 min). If needed, force it with
   `gcloud workflows run island-identity-broker-<sfx> --location=$R --project $P --data='{"op":"delete","appId":"<appKey>"}'`.
2. Disconnect the env in the MC.
3. `setup.sh --destroy --project=$P --suffix=<sfx>`.
4. `gcloud storage rm -r --all-versions gs://<kept bucket>`.
5. Verify nothing is left.

## Staging (only when Or picks it)

- Staging gets cloud main only from the daily all-services deploy at 05:00Z, or from a branch deploy
  (`deploy-staging:cloud`, which overwrites whoever's branch is on that service; ping its owner). The
  MC frontend is a separate job (`management-frontend-deploy`).
- LD env is `test`. The tenant is `<STAGING_TENANT>`.
- Staging MCP:
  `claude mcp add --transport http -s local island-staging-enduser https://api.staging.island.io/services/mcp-gateway/api/v1/McpGateway/EndUser/Mcp`,
  then Or authenticates in `/mcp`.
- Live commit, no auth: `curl -s https://api.staging.island.io/services/<management|ai-publish|mcp-gateway>/api/v1/AppInfo/version`.
- Browser: `open-island-canary staging` (CDP 9334).
- **Unproven:** driving the staging MC end to end with ictl. The staging end user couldn't sign in to
  the staging MC, so Or drove those parts by hand. The sandbox LZ must trust staging
  (`ai-publish-end-user-test` §1).

## Unproven

Azure LZ, Island-hosted publishing via the MCP, and reading CC build logs (they sit in the customer's
artifacts bucket; Coralogix only carries the exception text).
