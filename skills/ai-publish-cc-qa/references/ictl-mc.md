# ICTL + Management Console

Run every `./ictl` call **outside the Bash sandbox** (`dangerouslyDisableSandbox`). Never call ictl
from a Monitor loop. macOS has no `timeout`; use `perl -e 'alarm N; exec @ARGV' ./ictl ...` instead.
Read the repo docs before driving: `apps/ictl/README.md`, `apps/ictl/docs/commands/{mc,pw,host,extension,setup}.md`
and the repo skills `.claude/skills/{ictl-mc,open-mc,start-mc-dev-server,override-feature-flags}`.

## Where ictl is

- `./ictl` sits at the root of an **apps** checkout (a symlink to `tools/ictl.sh`). It is not on PATH.
- Use a checkout on recent main (`<ICTL_CHECKOUT>` in facts). An old checkout lacks `setup` /
  `seed-policy`. Refresh it:
  ```bash
  cd <ICTL_CHECKOUT> && git fetch -q origin main && git checkout -q --detach origin/main && pnpm install --frozen-lockfile
  ```
- To create one: `git -C ~/work/apps worktree add --detach <path> origin/main`, then `pnpm install`.
  Symlinking another checkout's `node_modules` fails (esbuild can't resolve).
- Each worktree keeps its own host state in `<worktree>/.ictl/state/`. `host status` shows `local`
  or `global (other worktree)`.

## Get a browser

Try A first (Or's profile, attached), then B, then C.

**A. Attach to Or's running Canary.** Or opens Canary on the allowed profile (facts), signs in, and
ticks `chrome://inspect/#remote-debugging` → "Allow remote debugging for this browser instance".
Only a human can tick it.
```bash
ICTL_ATTACH_APPROVAL_TIMEOUT_MS=900000 ./ictl host attach --browser=island-canary   # Or clicks the approval prompt
./ictl host status   # "island-canary · running · local · :<port> · pid N"
```

**B. ictl launches Or's profile.** It worked on one profile and failed on another whose tenant policy
blocks remote debugging (facts). Ask before quitting Or's Canary:
```bash
osascript -e 'quit app "Island Canary"'; for i in $(seq 1 30); do pgrep -f "Island Canary.app/Contents/MacOS" >/dev/null || break; sleep 1; done
./ictl launch --headed --browser=island-canary --profile="$HOME/Library/Application Support/IslandCanary/<Profile N>"
# run_in_background; wait for "[ictl-host] ready". "came up without a CDP endpoint, relaunching (attempt 2 of 2)" is normal.
```
`--profile` takes the "Profile Path" shown on `island://version`. Always pass `--headed`.

**C. open-island-canary (staging or a fresh profile).**
```bash
<skill>/scripts/open-browser.sh staging
./ictl host attach --cdp=http://127.0.0.1:9334   # prod profile port 9333
./ictl doctor
```
A fresh profile needs `ictl setup seed-policy`, which downloads `policy_serializer` from S3. Or's
role was refused there ("No access"), so treat fresh profiles as unproven and use A or B.

Reuse a browser that another worktree's host launched:
`./ictl attach --cdp=ws://localhost:<port>/devtools/browser/<id>` (find it with `./ictl status` or `ps`).
`--session` and `--cdp` are mutually exclusive.

## MC: deployed vs PR under test

- **Deployed MC:** `./ictl pw goto https://management.island.io/<TENANT>/<path>`.
- **Unmerged MC PR:** check out the PR head detached in **your own** worktree
  (`git fetch -q origin pull/<n>/head && git checkout -q --detach <sha>`), and check that
  `node_modules` isn't a symlink to another branch. Then:
  ```bash
  DISABLE_MONACO=true ./scripts/mc-dev-server.sh start    # background; first compile 2-5 min; per-worktree port
  ICTL_PW_TIMEOUT_MS=90000 ./ictl mc open --port=<port>   # https://management.island.io/#luis-port=<port>
  ```
  - `mc open` exit codes: 0 means ready ("MC open, Luis attached to localhost:<port>"). 2 means login
    is required: ask Or (`logged-in` / `cancel`), then re-run. 1 means Luis did not attach: re-run
    (it can lose a race with page load).
  - "Execution context was destroyed" also means re-run.
  - Never run `pnpm start`. A stale `tmp/mc-dev-server/server.log` can look "running", so start the
    server explicitly.
- `./ictl mc status` prints URL, Logged in, Tenant, User (home tenant), Luis, Dev server and Mock
  writes. Read the Tenant line every time.
- **Writes:** `./ictl mc mock-writes on|log|off` answers `/api/v1` writes locally. Use it unless Or OKs
  real saves (backend QA needs real saves).

## Verbs that worked

```bash
./ictl host status | host logs | host stop ; ./ictl doctor ; ./ictl extension status
./ictl extension load <unpacked-dir>        # e.g. Luis / Quick Flag copied from another profile (drop _metadata)
./ictl flags get <flag>                     # extension-side flag value
./ictl mc search "<words>"                  # needs Luis: numbered [Pages]/[Settings] hits
./ictl mc go "<words>" --pick=N --wait-for="<text>"
./ictl mc flags get <flag>                  # what LD serves this tenant (MC)
./ictl mc flags set <flag> true             # Quick Flag override: MC FRONTEND ONLY, needs the Quick Flag extension
./ictl pw goto <url> | pw reload | pw tab-list | pw tab-new <url> | pw tab-select N
./ictl pw --raw snapshot > s.yml            # a11y tree with refs
./ictl pw click <ref> | pw fill <ref|selector> "text" | pw type "text" | pw press Escape | pw hover <ref>
./ictl pw wait-for-text "<text>"
./ictl pw upload --click="text=Click to browse for files" /abs/file.svg
./ictl pw screenshot --filename=/abs/path.png [--full-page]    # a bare positional path is read as a selector
./ictl pw console error > console.txt
./ictl pw run-code --timeout=90000 "async page => { ...; return ... }"
```

**Snapshot → ref → act.** Refs are frame-prefixed (`f21e424`), not `e12`. Re-snapshot after every
action, because refs go stale.
```bash
ref=$(./ictl pw --raw snapshot | grep -m1 'button "Pending Changes"' | grep -oE 'ref=[a-z0-9]+' | cut -d= -f2); ./ictl pw click $ref
```

**run-code notes.** The function runs in Node, so use `page.url()`, not `location`. Default timeout is
30 s. Locators that worked:
- `getByRole('button',{name:'Create'})`
- `getByPlaceholder(...)`
- `getByText('Any Source',{exact:true})`
- `getByRole('dialog').last()`
- `locator('[row-id="<uuid>"]')`
- `input[name=...]` (`getByLabel` failed on MC forms)

Other run-code recipes:
- Capture API traffic inside an action with `page.on('response', ...)`, filtered on `/api/v1/...`.
- Read MC state with
  `page.evaluate(async () => (await fetch('/api/v1/<Controller>', {credentials:'include'})).json())`.
- Write requests need the XSRF header:
  ```js
  const tok = decodeURIComponent((document.cookie.match(/(?:^|; )XSRF-TOKEN=([^;]*)/)||[])[1]||'');
  fetch('/api/v1/<path>', {method:'POST', credentials:'include', headers:{'content-type':'application/json','X-XSRF-TOKEN':tok}, body: JSON.stringify(body)})
  ```
- See which APIs the page called:
  `performance.getEntriesByType('resource').map(e=>e.name.split('?')[0]).filter(n=>/api\/v1/.test(n))`.

## MC pages (prod, tenant in path)

| Page | Path under `https://management.island.io/<TENANT>` |
|---|---|
| AI Publish policies (rules) | `/ai-productivity/ai-publish/policies/settings`; rule `/.../ai-publish-browser-policy/<ruleId>`; new `/.../create`; default rule `/.../default?section=AiPublish` |
| Cloud Environment | `/ai-productivity/ai-publish/cloud-environment` (drawers `?provider=aws|gcp&env=<id>|new`) |
| Deployments (approvals, deletions) | `/ai-productivity/ai-publish/deployments` |
| Applications library | `/ai-productivity/ai-publish/ai-applications` |
| Integrations | `/ai-productivity/ai-publish/integrations/tools` and `/integrations/models` |
| Other tools tabs (negative checks) | `/ai-productivity/island-chat/integrations/tools`, `/ai-productivity/ai-automate/integrations/tools`, `/ai-security/ai-gateway/mcp-integrations` |

Hand-built URLs can silently redirect to the dashboard. Prefer `mc go`, or
`page.goto(new URL('/<TENANT>/...', page.url()).href)`. Without Luis, `mc search` fails
(`window.helpers.searchFeature is not available`); derive paths from
`libs/management/navigation-tree/src/*routes.ts`.

## Recipes

**AI Publish rule (create or edit).**
1. Policies → `Create` → `textbox "Name"` = `zz-<ticket>`.
2. Source: `Any Source` (ask first) or Specific Sources.
3. Find a setting with `textbox "Search for a specific setting"`. Its region name is the setting id:
   ```bash
   ./ictl pw snapshot | grep -n -A12 'region "<SettingId>"'
   ```
   Click `button "Override"` or `Select...`, then the option ref. Options look like `"<Type> - <name>"`.
4. Settings seen: `AiPublishCustomerCloudEnvironment` ("Cloud Environment for New Apps"),
   `AiPublishCustomerCloudAllowedIntegrations` ("Integrations Bring Your Own Cloud Apps Can Use",
   empty by default), `AiPublishModelProvider` / `AiPublishAllowedModels` / `AiPublishDefaultModel`
   (LLM providers; the rule won't save without a Default Model), plus per-feature
   `AiPublishCustomerCloud*` settings.
5. Change Priority → position 1, then `Create` / `Save Changes`.

**Apply.**
1. `button "Pending Changes"` opens a dialog.
2. Check that only your entries are listed:
   `[...document.querySelectorAll('[role=dialog]')].pop().innerText`. Pending changes from other
   sessions pile up; list them to Or before applying.
3. `Apply Changes` → confirm `Apply changes` → toast "Changes applied successfully", and the badge
   reads 0. (The numeric bell badge is notifications, not pending changes.)
4. Apps and the MCP see nothing until Apply, then ~5-10 min of policy cache.

**Deployment approval (only when the feature uses approval mode).**
1. Deployments → the row with "Pending approval" opens the drawer.
2. `button "Choose"` → `Approve` / `Reject`; Reject takes a reason (`pw fill <ref> "<reason>"`).
3. `button "Apply"`.
4. Screenshot the drawer. An admin can't approve their own submission.

**Integration fixture.** Card → `Create Integration` → name, base URL. For the API key field: the agent
clicks it, then AskUserQuestion; Or pastes the key in the browser. Then `Test Integration` →
`Save Changes` → Apply. "Test Integration" passing does not prove the app's call works (it only
checks the token exchange).

## Failures and fixes

| Symptom | Fix |
|---|---|
| `chrome://inspect` stuck on "starting..." | restart the browser; quit any policy-blocked profile in the same Canary |
| host waits for CDP approval and errors after 300 s | Or clicks Allow; set `ICTL_ATTACH_APPROVAL_TIMEOUT_MS=900000` |
| `no running host found` | the host died (browser closed, Mac slept): re-attach; MC session likely expired too |
| `upstream CDP closed ... re-attached host` | auto re-attach is fine; re-run `mc open` (and `mock-writes on`, which resets) |
| `Quick Flag: timeout` | Quick Flag not installed: load it with `extension load`, or edit `libs/management/feature-flags/src/lib/ai-experience-flags-default-values.ts` in the dev-server worktree (local only, never commit). Backend flags need LD, not Quick Flag |
| `run-code timed out after 30000ms` | `--timeout=90000`; keep calls step-sized |
| tab renderer "wedged" | `pw tab-list`, wait, `pw tab-select 0` |
| `pw console` attach timeout | `./ictl pw detach`, retry; `pw kill` clears wedges |
| dev-server error overlay blocks clicks | `page.evaluate(() => document.querySelectorAll('#webpack-dev-server-client-overlay').forEach(e => e.remove()))` |
| file input missing | it is created on click: `pw upload --click=...` |
| `page.route` stubs never hit | data came from the query cache: cold-load; `unrouteAll` + reload to see real data |
| `Invalid antiforgery token` | add the `X-XSRF-TOKEN` header (above) |
| MC session `SessionReachedMaxAge` / tab on `login.island.io` | Or signs in again |
| MC opens on the admin's home tenant | `./ictl mc tenant <TENANT>` |
| Or used the same Canary window; unsaved form lost | ask before re-driving |

## Cleanup

```bash
./ictl mc mock-writes off
./ictl pw run-code "async page => { await page.unrouteAll({ behavior: 'ignoreErrors' }) }"
./scripts/mc-dev-server.sh stop
./ictl host stop
```
