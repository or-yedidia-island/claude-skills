# Smaller zeroabstraction repos: facts for review

Split a section into its own `repos/<name>.md` file once it grows past about 10 lines.

## automation (C# Selenium)
- Test names follow `Test_<Feature>_...`. Tests carry `[OwningTeam(IslandDod.BrowserExperience)]`.
- Service agents are named `Internal*ServiceAgent`. Use primary constructors and expression-bodied members, copying `InternalDeploymentsServiceAgent`.
- New swagger projects go under `02 Swagger` and reuse the project-type GUID. Keep GUIDs consistent between `ZA.Automation.sln` and `AutomationInfra.sln`.
- Flag:
  - Tests that write to prod but lack the `ProdMonitorOnly` category.
  - Shared mock flags that are never reset.
  - Setup guards that hard-fail where they should be `Inconclusive`.
  - Query calls with no time `from` value.
  - Short timeouts after SPA navigation.
  - Tests missing the `RequiresLiteBinary` or platform categories.

## cloud-helm-configurations
- Don't change image tags unless the change is intended.
- Flag:
  - Config copied from another region (wrong Snowflake account or vault paths).
  - Staging keys in `prod.yaml`.
  - Alerts without `environment:prod`.
  - CSP or CORS domains wrong for the China region.
  - Users that don't exist.

## infrastructure
- Prod and staging `scripts/` directories are byte-identical copies, so flag drift between them.
- Infra deploy flags should come from a cloud feature flag passed as an env var.
- Terraform: CloudFront `allowed_methods` only accepts certain combinations, and Lambda@Edge needs a `qualifier`.

## lambdas
- Keep `local-test.ts` thin by sharing helpers with `index.ts`.
- Flag:
  - Prod and staging deployed in one matrix without a `needs:` gate.
  - Lambdas that auto-deploy a handler that doesn't exist yet.
  - Raw upstream errors returned in 5xx responses.

## ai-apps
- Dependencies go in the app-level `package.json`, not the workspace root.
- Don't commit tooling config (`mcp.json`).
- Get branding from `getBrandingAssets`.

## breeze-context (agent skills and prompts)
- Slack bold is `*x*`, not `**x**`.
- Unknown custom tags do not render.
- A skill listed in `skills:` must include everything it calls.
- Routing and owner tables must match the canonical mapping.

## sync-server (Go)
- Every shared Redis client needs:
  - explicit `PoolSize` and timeouts
  - `ctx` threading
  - the cluster/standalone switch
- Request handlers detach with `context.WithoutCancel`, so a handler's work is never cancelled by `chi.Timeout(60s)` (which is synchronous: it writes 504 only after the handler returns) or by shutdown.
- `srv.Shutdown(serverCtx)` runs after a 60s sleep and `serverCtx` has no deadline, so a long synchronous handler blocks shutdown until the pod is killed.
- SDK retries: `retryMaxAttempts = 5`, `retryMaxBackoff = 5s` (`datastore/dynamo.go`), a few seconds in all. Long throttles need an app-level loop.
- The request context's logger is Warn-level (`setupLogger` sets `LogLevelCTXKey` to `zerolog.WarnLevel`), so `log.Ctx(reqCtx).Info()` is dropped. Use a `logging.Enrich*` context for Info lines.
- Staging pods have `terminationGracePeriodSeconds: 30` (including a 10s preStop), so SIGKILL lands during the 60s sleep before `srv.Shutdown`. Any code after the sleep never runs there.
- `ClearMultipleUsersData` passes tenant-stripped clientIDs to the datastore; LD attributes built from them carry no TenantID.
