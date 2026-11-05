# Calibrated lenses

Distilled from real review comments on Or's PRs in `zeroabstraction/apps` (Aug–Oct 2026:
#38910–#45162). Two sources post almost everything: **AI bug bots** (cursor[bot] Bugbot,
claude[bot] via `@claude review`) and **teammates running a prompt/skill from `roster/`** in
their Claude. Nobody comments on the plan or high-level design.

This file learns (log every change in `learnings.md`): `pr-comments` adds a row when a real
comment shows a pattern preflight missed, and `pr-preflight` adds a Known false positive
when Or confirms a predicted finding was wrong. Rows stay generic ("flag X when Y") with
one real example.

## Lens B — bug hunter (Bugbot style)

Each finding names a concrete trigger → wrong outcome, usually spanning 2+ locations.
Severity High = user-visible breakage for the rest of a session; Medium = wrong behavior in
a reachable edge case.

| Bug class | Real example |
|---|---|
| State latched before the action succeeds | `initializedNotificationSent` set before `deliver` resolves; a failed send drops every later `notifications/initialized` |
| Cleanup on failure removes what a retry needs | re-init failure clears `initializeRequest`; client never re-sends `initialize`, so the session is bricked |
| Race between async callbacks / stale in-flight work | `refresh()` nulls `discoveryPromise` but old `discover()` callbacks still merge, so a stale empty result wins |
| Captured-at-call vs acted-at-invoke mismatch | browser `takeActiveTab` moves whatever tab is active at invoke time, not the tab captured earlier |
| Value snapshotted once and cached | feature flag read with default `false` on first `discover()`, locked in for the session |
| Error matched only at top level | `isRpcUnavailableError` checks `message`, but retries wrap the real error in `cause` |
| Local component state where a store already exists | connect status in `useState` while the sibling flow uses a store; remount shows Connect again |
| Side effect missing on the inverse path | disconnect updates UI but never refreshes the tools store; tools still offered to the model |
| Counting/guard covers only the old case | `isLastRemaining` counts Composio toolkits only; new MCP auth resumes while others are pending |
| Shared global resource breaks isolation | two tests share the named `oauth2-window` popup; both listeners accept one callback |
| Serializer leaks old/placeholder fields | form DTO still carries `*__secret` refs next to injected plaintext |
| Allowlist missing real-world variants | Dynamics URL validator accepts `dynamics.com` only; GCC High / DoD / China domains rejected |
| Optional input trusted | backend omits `authorizeUrl` → popup navigates to `"undefined"`, spinner for 5 minutes |
| Precedence lets a partial input win | headers map without `Authorization` overrides `token`, passes the gate with no auth header |
| Per-user cache not reset with the user | user switch resets `tokens` but not `failedFetchLog`; also a mint finishing after `clear()` persists old tokens |
| Regression in untouched callers | the diff changes a shared helper / contract; check every caller outside the diff |
| Guard line no test pins (mutation) | reviewer deleted `algorithms: ['RS256']`, the `exp` requirement, a double-release guard and a 413 pre-check one by one, and all 155 tests still passed (cloud #38967) |
| Ordered checks spend a shared budget first | app-wide rate bucket taken before the per-user one and never refunded, so one user over their cap drains the app for everyone (cursor[bot], #38967) |
| Preflight check narrower than a later command needs | org-policy check requires `run.allowedIngress` to allow `all` and `internal-and-cloud-load-balancing`, but `--cut-off` later sets `--ingress=internal`; that's rejected, so the cut-off and `--destroy` die (itielMaimon, cloud #39450) |
| Rerun after a partial failure hits a step that's no longer needed and dies | `--force-unlock` releases the lock, then the state push fails; a rerun's force-unlock fails on the missing lock and `set -e` exits before the push it still needs (itielMaimon, cloud #39450) |

Also check: specs that pass only because they mock the exact code path the bug lives in.

## Lens C — nitpicks (what teammates' Claude posts)

| Pattern | Real example |
|---|---|
| Layering: thin transport layer | "move this logic to the service, the RPC layer should be minimal" |
| Two APIs doing one job / misleading name | "this RPC makes switchToSidepanel misleading, keep one of them"; "do we really need a separate one from `authenticateToolkit`" |
| Reuse an existing helper/decorator | "can we use `@promiseAggregator` instead?" |
| Duplication: second copy instead of converting the first | new hook added, but `ExternalIntegrationConnectivityValidationFooter.tsx` still holds the identical block |
| Repeated constant / repeated check | "second time you declare this const"; "move the instance check back to the helper to avoid repeating it" |
| Extract a block / build a small helper | "extract this block to a function"; "helper that wraps an error in `{ jsonrpc: '2.0', id, error }`" |
| Unclear naming / unclear type purpose | "why does `McpAuthRequiredMarker` only hold integrationId, and the name isn't clear" |
| Naming convention | "all caps for a function name isn't intuitive" (pre-existing → optional) |
| Unhandled variant of an enum/mode | "what about api key generic MCP? we just know that if we got here it has to be OAuth?" |
| Fail fast instead of trusting a comment | throw when a required response field is missing |
| UI grouping by user mental model | "the user doesn't care if it's Composio or custom, all OAuth should sit together" |
| Non-blocking notes | "Non-blocking: once it reaches the 600s cap this keeps waking every 10 min" |

## Known false positives (do not raise)

Findings Or confirmed are wrong. Reviewers skip them; pr-preflight drops matches before
triage. Format: pattern — why it's fine (repo#PR).

- (none yet)
