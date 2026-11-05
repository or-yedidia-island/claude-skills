# Deep Review Checklist

Each line is one check that has caught a real issue before. Apply every section to every changed file, and record the sections you skipped in the coverage ledger. Examples are `repo#PR`, where apps, cloud, and so on are `zeroabstraction/*`.

## A. Correctness: trace these, don't skim

1. **Siblings and missed callers (the most common bug).** When a rule, guard, flag, filter, audit field, cleanup or new enum value is added to one path, grep for every sibling and consumer and flag any that weren't updated:
   - Platform variants: desktop, Lite, iOS/Safari, Firefox and Android.
   - Old and new paths: legacy vs new, single vs batch RPC.
   - Data paths: list API, count, CSV export and query cache key.
   - Content variants such as Poll vs MultiStep, region vs desktop capture, download vs sign.
   - The clone or tenant DB.
   - Dedicated databases. A job whose tenant id starts with `cross-tenants-` is pinned to the public database (`DedicatedDatabaseProvider.IsDedicatedDatabase` returns false for that prefix). Scan dedicated databases with `ICrossTenantsAndDatabaseExecutor.CollectForAllTenants`, as `AiPublishInfraRolloutLogic.GetCandidates` does (cloud#38657).
   - Registries: switch/map/registry/DI bindings/router cases.

   - Removals and behavior changes have siblings too. When a guard, rule or behavior is removed or changed, grep docs, `.claude/skills/`, `ruler/`, runbooks, READMEs and tests for text that still describes the old behavior, and flag each one (cloud#36897 removed self-approval, but the ai-publish e2e skill still said the MCP user and console admin must differ).
   - When a PR compensates for duplicate rows (a race the unique index can't block, e.g. NULL subtype) at several read sites (oldest-first, group by id, expand revoke to every row), list every *write* path on the same entity and check each got the compensation. Ask for the partial unique index, which removes the need for all of them (cloud#37606: internal Revoke expanded across rows, browser `RevokeShare` did not, so a duplicate share kept granting access).
   - A new surface for an existing feature (an in-page card copying a homepage widget) must reproduce the sibling's defaults, limits and allowed values: a default max length, accepted link schemes, audit action types, 12h vs 24h time. Diff it against the sibling field by field.

   Examples: apps#43876 (in-page poll lacked the homepage's 1024 `maxAnswerLength` default, and dropped `island://` links), apps#31221 (desktop capture skipped the admin allowlist), apps#32173 (filter missing from CSV export and cache key), cloud#30606 (`EnsureFeatureEnabledAsync` missing on one entry point), apps#25281 (new type not in `CmsWidgetsMapping`).
2. **Success runs after failure.** After each caught error, `return false`, or `.catch(() => default)`, check what still runs: closing the UI, a success toast, analytics, a cooldown write, clearing a draft. Also flag:
   - A `try` that wraps both the real operation and unrelated bookkeeping, so the bookkeeping failing reports the operation as failed.
   - `fetch` without a `response.ok` check.

   - A shared "swallow if RPC unavailable" helper used by both fire-and-forget audits and user-visible submits. The submit then shows success for a write that was lost.
   - A `return await x()` in an RPC or handler that became a bare `x()`. The caller then resolves early and a rejection floats. The oxlint fixer or a bad rebase can strip it.

   Examples: apps#31221, ai-apps#100, apps#26763 (S3 PUT 403 not checked), apps#43876.
3. **Fail open vs fail closed.** In an auth, approval, policy or DLP gate, a `catch` or missing id must deny, not allow. Flag a blanket `.catch(() => undefined)`; catch only the known error. Examples: cloud#30606, apps#33929, apps#38252.
   - A status report that a PR names as the "stop here" gate (Management answers 412) must not go through a reporter that swallows transport errors for progress reports. Otherwise a lost 412 lets the work go on (cloud#37656 "Reading artifact" on the new deploy path). A gate input that is missing (no scan on a built report) must be treated as the worst case, not as clean.
4. **Optimistic or premature state.** Flag:
   - A flag, counter, "shown" mark or source set *before* the async step succeeds, with no rollback.
   - Code that acts on a query's placeholder or default before it has loaded, e.g. saving defaults over stored settings.
   - Optimistic rows the user can act on (rename or delete against a fake id), or that never clear.

   Examples: apps#34721, apps#41867, apps#31221, apps#32409.
5. **Lifecycle symmetry.** Every subscribe, listener, timer, interval, socket, port, MediaStream or bitmap needs a matching release on *every* path: error, tab close, SW restart, `destroy()`, kill switch/flag turned off, and self-teardown. In a state machine (held/shown/release), every exit must release the next item. Examples: apps#43876, apps#24341 (subscription created inside `combineLatest`), apps#29516 (socket leaked on failed connect), apps#35685.
   - Deleting the owner of a surface (a `SidepanelService`, a registered view) also deletes its close path. Ask what happens to instances already open when the update lands, and who closes them now (apps#45449).
   - In a proxy, a teardown guarded by "the client went away" (`if (!res.writableFinished) upstream.destroy()`) leaks the upstream request on every path where the *response* finishes first: an early 403/404/302 from the origin while the client's body is still uploading. `.pipe()` does not destroy its destination, so the socket is never returned and a few hundred such requests exhaust the agent. Use `pipeline()` in both directions, and destroy the upstream on every exit (cloud#38967).
   - A throw inside an event handler (`upstream.on('response', …)`) registered outside the request's own `.catch()` has no handler at all: with no `process.on('uncaughtException')` it kills the whole process, dropping every concurrent request (cloud#38967: `res.writeHead()` throws `ERR_HTTP_INVALID_STATUS_CODE` on an out-of-range upstream status).
6. **Races.** Flag:
   - Check-then-act, or read-modify-write on storage or the DB, with no lock, `@synchronize` or transaction.
   - A guard that is set *after* an `await`.
   - Two writers to one key.
   - A stale async result overwriting newer input (no cancellation or ignore flag).
   - A listener registered after data starts flowing.
   - Side effects inside `setState` updaters.
   - A missing `await`: a Promise is always truthy.

   - A "single-use" token implemented as Get then Remove: two concurrent requests both read it before either deletes. Gate on the delete's result (only the caller whose delete succeeded proceeds) (cloud#37714).
   - Work that a `[DisallowConcurrentExecution]` job used to do alone, now also called from an HTTP action ("drive it right away on Start"). The job no longer serializes it, so check what guards each step against a concurrent tick: claims, a row version, or nothing. Also bound the request's worst case (batch size x external calls) against the ingress timeout (cloud#38737).
   - An in-flight window that ends when an intermediate field is saved, while the caller still writes a value it captured earlier. The concurrent update commits, then gets overwritten, and a retry that keys off the already-updated field never repairs it (cloud#38547).

   Examples: cloud#27146, apps#36707, apps#30781, apps#19025.
   - A retry deadline that also counts time spent waiting on a shared rate limiter. With many callers on one limiter the wait alone uses up the budget, and the work gives up after the throttle has ended. Extend the deadline by the wait time (sync-server#286).
   - A new detached goroutine (`go func()` background job) with no `recover`. `net/http` recovers a panicking handler, but nothing recovers that goroutine, so one panic kills the process (sync-server#286).
7. **Stale state and identity.** Flag:
   - State that is not reset when an id or prop changes or a modal reopens.
   - A missing React `key` that leaks state between items.
   - A captured id later re-resolved from live state (focused tab, `getCurrentWindow`).
   - A cleanup that runs only on an explicit event, so it goes stale on navigation.

   Examples: apps#41867, apps#38251, apps#29164.
8. **Contract and name mismatch.** Check every literal key, enum member, DTO property, column, MIME type and export name against its consumer and the generated type. Flag:
   - zod or object schemas that strip undeclared fields.
   - Duplicate enum values.
   - Values that don't survive JSON RPC (ArrayBuffer, Date, Map, Blob).

   - A cache or store wrapper whose backend keys on the generic type argument: `ICacheProvider.GetInternalKey<TItem>` appends `typeof(TItem).FullName`, so `Increment<long>(k)` and `Remove<string>(k)` are different keys and the delete silently never fires. Check every operation on one logical key uses one `TItem`. A `Mock<I...CacheProvider>` cannot see this, and an in-memory fallback that keys on the raw string hides it, so the whole suite stays green while only production breaks (cloud#39381).
   - A new verifier, edge or consumer that *requires* a claim, header or audience: grep every minter and any claim whitelist on the signing side. If nothing produces it, every request fails closed, and the PR must name the minter change as a dependency (cloud#38967: front required `host` and a `readiness/` aud that nothing mints, and Authentication's `AllowedClaims` rejects `host`).
   - Also compare the exact claim *key*, not just the concept: the minter may namespace it (`{authority}/tenantId`) while the verifier reads a bare `tenantId`. Fixtures that sign the bare key keep tests green; build test tokens from what the real minter emits (cloud#38967).

   Examples: apps#26763 (`type` vs `mediaType`), apps#28211, apps#26853, cloud#18632, apps#29303.
9. **Empty, falsy and nullish values.** Flag:
   - `if (x)` where `0`, `''` or `[]` is valid (e.g. index 0).
   - `String(x) ?? y`, which is never nullish.
   - `|| undefined` on booleans.
   - `.length > 0` that blocks clearing a value.
   - `in: []` or SQL `IN ()`.
   - An empty filter meaning "all" in one place and "none" in another.
   - SQL `NOT (col = true)` on NULL.
   - `isNull` where `undefined` is possible.
   - `NaN` from `Number('')`.
   - `IsInEnum()` on a non-nullable enum. An omitted JSON field deserializes to `0`, and `IsInEnum` accepts that defined zero value (cloud#38657: missing `mode` stored as `Delegated`).

   Examples: apps#25083, apps#32173, cloud#23394, cloud#18824.
10. **Semantic inversion.** When a boolean setting is renamed or its default changes (Block→Allow), re-check every use, mock, default, UI label and backend enforcement. Example: apps#19290, cloud#16639.
11. **Counts, pagination and aggregation.** Flag:
    - A total computed from a different set than the rows shown.
    - A fixed `limit` with no paging or `totalCount`.
    - `Map.set` overwriting where accumulating was needed.
    - `slice(0,n)` with no sort.
    - Join fan-out that inflates counts.
    - Truncation that evicts the most important rows.

    Examples: apps#23054, apps#36758, apps#32635, cloud#37153.
   - A retry loop that handles a partial-failure field (`UnprocessedItems`, `FailedPutCount`) but returns on the call's error. DynamoDB `BatchWriteItem` returns `ProvisionedThroughputExceededException` as an error when *every* item in the batch is throttled, so the long retry budget never covers the full-throttle case; only the SDK's few attempts do (sync-server#286).
12. **Deploy skew and backward compatibility.** Ask what an *old* extension, engine, pod or DB does with the new payload. When a PR says two services "roll out in either order", check every new call in *both* directions, approvals and retries included, not just the main flow (cloud#37656: a new Management approval called a route an old AiPublish didn't have). Also check that an async step which now acts alone carries every id it needs, instead of relying on a field written only after an earlier sync response that can be lost (cloud#37656: the Built report had no `BuildId`). Flag:
    - Renamed keys with no overlap period.
    - Removed legacy paths.
    - Newly required fields.
    - Old schemas that strip new optional fields.
    - Missing migrations for a storage layout change.

    - A PR that deletes a client-side fallback (a `METHOD_NOT_FOUND` branch, a `hostCapabilities` probe, a "reply in chat instead" path) because the new path is better: the host is a separate deploy, so ask what the *old* host does. A capability flag that proves the host can *render* something is not proof it implements the new *call* (cloud#39381 dropped `ui/message` and the `hostCapabilities.message` probe, keeping only `showsCards`, which only checks the card mime type).
    - A backend change that returns less per call (first result now, rest on a follow-up) breaks the *old* frontend, which never makes the follow-up. Ask for a rollout order (frontend first) or a flag (cloud#37714).

    Examples: apps#41320, cloud#37172, apps#35685, apps#23557.
13. **Spec vs code.** Diff the PR description's claims (counts, fallbacks, dedup, defaults, "no behavior change") against the code. Examples: apps#28954, apps#30673, apps#30628.
    - "Analytics: reused `<event>`" or "gains a test": grep origin/main for an existing emitter or test. If the PR is the only sender, the event is new and needs a Lexicon entry (apps#46566).
14. **Flag off = main.** Grep that the flag key is actually read in the runtime that renders the feature. Code that is unreachable only because nothing produces its input yet is not "flag-gated". Trace the flag-off path: new logic, limits, effects, class swaps and copy changes must not run there. A kill switch must actually kill (`&&`, not `||`). Examples: apps#30628, apps#41867, apps#29972, apps#31221.
15. **Mutating shared or cached objects.** In-place edits of objects that came from a cache or reader need a clone. Example: apps#23602.
16. **Fallbacks silently changed.** When replacing a ternary, `??` or a default, check every branch, including the "no url" or empty case, against the old code. Flag a catch-all `_ =>` that maps unknown values to a real value. Example: apps#21766.
   - A reader that falls back to legacy fields when the new array is *empty* (not *missing*) resurrects a deleted value in the editor or preview, because the legacy fields are still in form state (apps#43082).
17. **One rule, many surfaces.** When a derived display rule (show X when count === 1 and not hidden) is computed separately on each surface (preview, homepage, in-page, control center v2/v3), make a table of every copy and diff each against the spec. Divergence at 0 and at max is the usual bug (apps#43082).
18. **Validation moved from schema to UI.** When a field definition with `maxLength` or `required` is replaced by a custom input, check that the zod schema still enforces it, and that the UI limit wasn't extended to types that had none (apps#43082).

## B. Security

1. **Server-side authz.** Any client-supplied id must be authorized against the caller (owned vs merely visible; whether the approver can self-approve). Flag RPC handlers that ignore the caller or sender when acting on handles. Examples: cloud#37053, cloud#35777, apps#29516.
   - A view or read grant on an endpoint that returns a credential (session token, password, RMM code). Compare it with the sibling join actions in the same controller (cloud#38603: `GetAgentSessionToken` is `read.view` while hub-token and ICE are `write.manage`).
   - Flag an authz predicate whose meaning is switched by a nullable or default argument (`tenantId: null` = "exclude tenant-wide link shares from edit rights"). The next caller passes the natural value and widens access silently. Ask for two named methods, one composing the other (cloud#38380).
2. **Tenant scoping.** Flag:
   - `Contains(tenantId)` or `Split('/')[1]`, which match substrings ("tenant1" matches "tenant10").
   - Cache keys without a tenant or user component.
   - Caches that are not cleared on identity change.
   - Data that may leak across tenants.

   Examples: cloud#22262, cloud#28382.
3. **URLs.** A user-supplied URL going into `href` or `window.open` needs scheme validation (`isHttpUrl`). Flag domain checks done with `includes` or a loose regex, and URL parsing that ignores `?` and `#`. Flag `sender.url` used as a trust signal, or query params read from it (`?parentTabId=`), when content scripts can call the handler: `sender.url` is then the page's own URL, which the page controls. Examples: apps#35433, apps#33605, cloud#34164, apps#43876.
   - A URL built by string concatenation from request data (API Gateway response mappings, `${context.path}`, templated `Location`) is not percent-encoded, so a raw `&` in the path adds query params to the target (cloud#37637).
4. **UI-only enforcement.** A hidden or disabled button is not enforcement. Check the service, backend, Enter-key path and keyboard shortcuts. Examples: apps#19327, apps#31221.
   - A tool or endpoint marked "app-only"/"internal" by a *metadata* field the client is trusted to honour (`_meta.ui.visibility: ["app"]`) is not enforcement either. Check the server's own admission predicate: if it gates only on session kind and a flag, the model can call the tool it was supposed not to see — which defeats a human-in-the-loop approval (cloud#39381 `ai_publish_card_action`).
5. **Policy bypass.** A new early return or handler must not skip the policy, DLP, print or download check. Examples: apps#34194, apps#33721.
6. **Secrets.** Flag:
   - Tokens stored in plaintext.
   - Bearer token headers scoped too broadly.
   - Secrets left after a feature is turned off.
   - Secrets committed in config or mocks.
   - Raw upstream errors returned in 5xx bodies.
   - Secrets that reach logs.

   Examples: apps#31533, apps#41175, lambdas#677.
7. **LLM input and output.** Flag:
   - User text put into a prompt without delimiters or an untrusted-data note.
   - Returned ids that are not validated against the ids supplied.
   - Output lists that are not clamped.
   - No input size budget.

   Example: cloud#35064.
8. **Injection.** Flag CSV formula injection, unescaped Slack or markup, and SQL built from strings. Examples: cloud#22505, cloud#34618.
9. **Permissions and limits.** Flag:
   - Wildcard manifest permissions.
   - Presigned URLs with no size or type limit.
   - Mutating endpoints marked with `Read` permission.
   - No resource cap or timeout.
   - A deny whose condition key exists only on some of the actions (Route 53 `route53:VPCs` is only on `CreateHostedZone` and `AssociateVPCWithHostedZone`). Sibling actions on the same resource, such as `ChangeResourceRecordSets` and `DeleteHostedZone` on `hostedzone/*`, still include private zones. Check the service authorization reference per action (cloud#38312).

   Examples: apps#29516, cloud#22262.

## C. Reuse and duplication (the largest category in taeer's own reviews)

1. Before accepting a new helper, type, hook, constant or component, **search the repo** for an existing one. Name it with its path in the finding. Typical misses: `isEmpty`/`isDefined`, URL parse/match, safe JSON parse, base64 converters, string/filename sanitizers, date formatting, clipboard/copy hooks, event-listener hooks, `semVer` comparison, and type helpers like `SnakeCase`.
2. Flag a near-copy of a sibling component, mapper or table, and name the original to extract from. Copies drift (apps#42860, apps#25973, cloud#35449).
   - Layering (`type:feature` cannot import `type:module`) is a reason to *extract*, not a reason to re-implement. Name the shared home that both tags can reach (apps#46989 redrew the data-protection AND/OR connector rail in a feature lib).
3. Flag the same block written 2 or more times in the PR. Ask for a helper or hook (apps#35780, apps#26036, apps#43082).
4. Use a design-system component, not raw HTML or a hand-rolled chip, badge, dropdown or dialog. Use library icons before a custom SVG.
5. Flag re-declared types. Import from the source and don't re-export.
6. Keep one source of truth for lists, prompts, path formulas and icon maps (apps#31832, apps#42880, apps#32316).
7. Prefer one generic method over per-type copies (`auditContentImpression`, `commonSettings`) (apps#21823, apps#27856).
8. Fix a shared bug once, in the shared function, not in every caller.
9. Flag a new data hook or request that duplicates one that is already in flight.

## D. Conventions and PR hygiene

1. **Repo rule files win.** Cite the rule file when flagging a violation of it.
2. **Out-of-scope changes.** Flag:
   - Unrelated formatting or import-style rewrites.
   - Lockfile, CI, husky or `tsconfig` noise.
   - Local config (`launch.json`, vite `host`).
   - Committed AI plans or specs (`docs/superpowers/*`).
   - Image-tag bumps.
   - Extension `package.json` / lockfile edits in a non-extension PR (often an undeclared dep that `pnpm install` added). They pull the PR into extension affected/automation; split them out (apps#46282).
   - Reverts of main left by a bad rebase.
   - Mock signature changes with no reason.
   - A generated file (`libs/api/**/dtos/index.ts`) rewritten by a lint-staged `--fix`. Run `git merge-tree --write-tree origin/main HEAD` to see if it already conflicts with a bot regen (apps#46341: 1980 lines `export *` → `export type *`).

   Ask to revert or split (apps#41867, apps#35940, apps#28211).
3. **Generated code.** It must match a regeneration exactly. Ask "was the generator re-run?" (swagger, NSwag, `*.g.cs`, analytics schema).
   - A hand-written "until regen" client method must sit in the swagger lib of the service that *hosts the controller*. Put in another service's lib, it is deleted by that lib's next regen and never regenerated there (apps#46631: an AiPublish route added to `cloud-swagger-extensions`).
4. **Comments.** Flag:
   - Filler that restates the code.
   - Multi-paragraph rationale.
   - Stale comments that contradict the code.
   - "Non-blocking" next to an `await`.
   - A TODO without a ticket.

   Keep only non-obvious "why" comments. Reviewers keep saying "too many claude comments".
5. **i18n.** Flag hard-coded user-visible strings: labels, titles, tooltips, counters and menu names. Plurals use `_count`. Avoid scary copy (for example "Alert") shown to customers. Flag "Placeholder" text left in.
6. **Structure.** Use one component per file. Put types in `types.ts`, consts in `consts.ts` and helpers in `utils.ts`. Name magic numbers and strings as consts. Put private helpers below the public API.
7. **Naming.**
   - Names must say what the thing is (a boolean as `isX`) and match their siblings.
   - Flag names that collide (`onSubmit` vs `onSubmitted`).
   - Flag names that lie (`now` holding a start date).
   - Factories should be `create*`.
   - Use one noun per concept.
8. **Feature flags.**
   - New behavior needs a flag and kill switch, both flag states tested, and the flag created in the flag service with a schema for object flags.
   - Name it with the sibling prefix.
   - Gate on version or platform when the flag alone isn't enough.
   - Remove leftover checks for permanent features.
9. **Debug leftovers.** Flag `console.log`, mocks with dev flags flipped on, duplicate JSON keys and TEMPORARY config blocks.
10. **Logging.** Use the repo logger, not `console.error`. Use a static message template plus parameters, not interpolation. A swallowed error must at least log. Flag logs that only add noise.
    - A throttled or deduplicating logger keyed on less than the fields it reports collapses per-entity events: a key of `message + reason` makes one broken app's "upstream refused" suppress every other app's for the whole window, so the first outage hides the rest. Check the key covers every id the message carries (cloud#38967).
11. **Public SDK and white-label.** Flag the company or brand name in a public SDK or white-label output. Bump the version for a new method.
12. **Layering.** Flag:
    - Logic placed in a messaging, contract, RPC-types or `types` lib. These hold types only; logic belongs in a common or feature lib.
    - A heavy barrel pulled into a contract lib.
    - Infra or entry-point code changed just to serve one app.

    Example: apps#43876 (`alertPriority.ts` in `libs/messaging`).
13. **Platform coverage.** Ask "what about mobile, Lite and older versions?" for new UI or for new browser APIs.

## E. Simplification

1. Flag dead code: unused exports, props, params, state, DI symbols, i18n keys, and registries with no consumer. Flag speculative fields with no UI.
2. Flag thin wrappers and pass-throughs (a service wrapping storage, a function wrapping a dictionary). Inline them.
3. Flag guards for impossible states (`isArray` on a required array, `?.` after a type guard, `?? undefined`).
4. Flag nested ternaries, `push`/`let` assembly and repeated branches. Use if/else above the JSX, filter/map over a config array, or a lookup map.
5. Flag one flag threaded through many branches. Split into two components and choose once in the parent.
6. Flag a boolean variant prop where a union is more extensible.
7. Prefer derived state over mirrored state. Lift state up instead of syncing it with a `useEffect`.
8. Use `??`, `?.` and `&&` in place of `||` or ternary fallbacks.

## F. Types

1. Flag `as X`, `as unknown as X`, `any`, `z.any()`, `z.custom<Wrong>()` and `Record<string, unknown>` where a real type exists. Fix the type once, upstream.
2. Flag a repeated inline object or union type. Extract it as a named type.
3. Flag `string` or `string[]` where an enum, union, branded or template type fits. Parse at the boundary.
4. Model distinct states as a discriminated union with an explicit tag, not as `'x' in obj` checks or a draft whose consumer must guess which field to read.
5. Write optional values the repo's way: `?:`, `Nullable<T>`, `VoidFunction`, `noop`.
6. Flag a union type with no runtime const to validate it against. Flag a `never` exhaustive default when the value comes from storage or the network.
7. Flag an `as const` that is redundant next to an explicit annotation. Flag `Partial<Record>` where a full `Record` fits.

## G. Tests

1. Flag a new branch, fallback, catch, flag state or security path that has no test.
2. Flag an assertion that would still pass if the fix were removed. Examples: a negative assertion that also holds on the happy path, a test that uses a proxy instead of the real contract, or `ThrowsAsync<Base>` that an older guard also satisfies (cloud#26139, apps#33769, apps#41728).
3. Flag a mock that sets a value the code no longer reads, a mock method name that doesn't match the code, inverted mock values after a semantic change, or fixtures that fail the new validator.
   - When a call switches to a mode where the backend stops persisting a result (`automatic=true`, dry-run, preview), read the backend and check that the spec's follow-up refetch mock no longer returns the persisted state. Otherwise the test passes on a UI change production never shows (apps#45509).
4. Flag a constructor or helper call not updated for new arguments. When a positional param is inserted before an optional one, grep every `new X(` in specs. Jest under SWC does not typecheck, so `undefined` silently lands on the wrong dependency (apps#30322).
5. Flag `as any` in specs. Flag test names that don't follow sibling naming. Flag tests that lock in the wrong behavior.
6. Component behavior belongs in unit tests. Use e2e only for real-browser blindspots. Flag a missing e2e test for logic that has no unit coverage.
7. Flag a new test config (`jest.config.js`) that inherits a stricter CI coverage gate than its sibling configs use, and doesn't set its own threshold.
8. Flag `[Theory]`/`it.each` cases or test branches that no longer reach different code after the change, so the parameters only pretend to cover something. Collapse them to one test or delete them (cloud#36897 kept `(sameUserId, sameEmail)` cases after the check they exercised was removed).
9. When a refactor recomposes an inline filter into reusable expressions (`AsQueryable().Where(active).Any(match)`), check there is a *negative* test for each composed piece (revoked, expired, wrong type). Positive-only tests still pass if one piece drops out of the translation (cloud#38380).
9a. In a "which one wins" test (most direct share, preferred row), check the expected winner is not also the one the tie-breaker picks (newest, first seeded). If the helper stamps a later `SharedAt` on each seed, a test where the winner is always seeded last still passes after the preference rule is swapped for plain newest-first (cloud#37606 `MostDirectShare`).
9b. For a security pin (`algorithms: ['RS256']`, `requiredClaims`, a double-release guard), delete the line and re-run the suite. Fixture keys with `alg` set, or helpers that always add `exp`, make the pin untestable, so the test still passes without it (cloud#38967).
9c. A negative fixture must differ from the valid one in exactly ONE field, and the hygiene assertion must cover every field the verifier checks — not just the one the case is named after. A token that is "another app's" *and* carries another `host` is refused by the host check first, so the audience pin it claims to test can be deleted and the case stays green. Diff the two claim sets key by key and require exactly the named difference (cloud#38967 `expectOnlyDifference` compared `host` only for `otherHost`/`expired`).
9d. A black-box suite's "negative control" (prove the cases can fail by running against a deliberately broken target) must cover every rule, not a subset: `--only E7,E12,E19,E24` against 20 rules leaves 16 with no evidence they can ever go red (cloud#38967).
9e. A forged-token case can be neutralised by an earlier parse: an `alg: none` token built with an empty signature segment (`header.payload.`) is rejected as a malformed bearer before any algorithm check runs, so the `none`/`None`/`NONE` variants all reach the same code and prove nothing about alg handling. Give the forgery a non-empty garbage signature (cloud#38967).
10. When logic does a pre-check outside a lock and re-checks under it with the same error, flag tests that only reach the outside check: they stay green if the under-lock re-check is deleted. Call the locked method directly with a stale id (cloud#38799 approve/reject/never-live re-checks).
11. When a PR adds an interface with a production implementation *and* a hand-written test fake, check the fake against the real class line by line: the suite runs on the fake, so every divergence is a blind spot, and the fake is usually the simpler (correct-looking) one. Flag a fake that re-implements a branch the production class also has (cloud#39381 `TestCardRequestValues` vs `EndUserCardRequestValues`: the fake keyed claim and release the same way, which is exactly the production bug).
12. Automation: flag shared mock flags that are not reset, missing category or tag attributes, and setup guards that hard-fail instead of being inconclusive.

## H. Performance

1. Flag independent `await`s run in series. Use `Promise.all`, but bound the fan-out and handle 429.
2. Flag fetching everything and then filtering or slicing on the client, especially for polled lists.
3. Flag an expensive check that runs before a cheap gate (for example, the verdict type).
4. Flag unmemoized arrays, objects or inline functions passed into deps or memoized children. Also flag a `useMemo`/`useCallback` that does nothing.
5. Flag the same data fetched twice, or a per-component IPC call that should be hoisted into a context.
6. Flag a static import that grows an every-page bundle or content script.
7. Flag per-call allocations that should be hoisted (serializer options, URL parsing in a loop).
8. Flag blobs or base64 stored in quota-limited storage. Flag non-serializable values in persisted caches.
9. Flag an unbounded result set loaded into memory (an export with millions of rows).

## I. React and frontend

1. Use `useEvent` for handlers instead of `useCallback`. Use `useWindowEvent`-style hooks instead of manual `addEventListener`. Flag `eslint-disable exhaustive-deps`.
2. Flag effects with no cleanup or ignore flag. Flag hooks called before an early return that uses their data. Flag `useMemo` keyed on a stable proxy (such as `formState`) that never recomputes. Flag a context hook used above its provider.
3. Flag a non-unique `key`. Give each conditional branch its own key when focus or state must not leak between them.
4. Events: flag a parent and child `onClick` with no `stopPropagation`. Flag `stopPropagation` that swallows Escape. Flag Escape closing the outer dialog instead of the inner dropdown. Flag an outside click that also triggers the gesture underneath.
5. Layout: flag a popover inside `overflow-hidden`. Flag `absolute` with no `relative` parent. Flag mixed styling (Tailwind, inline style and a CSS module). Flag arbitrary px values where tokens exist. Flag hex colors and dark mode not considered. Flag tokens from the wrong design system. Flag a portal that escapes the theme context.
6. Flag impressions or "View" events fired for hidden or occluded content.
7. Accessibility: flag a dialog with no name, an icon-only control with no label, and close or navigation still enabled while a mutation is pending.
   - Flag a decorative label built from an interactive primitive. A DS Tag renders its text as a `<button>`, so a purely visual chip repeated per row adds one dead tab stop each (apps#46989 `OperatorRail`'s And/Or tag). Render the text, not the control.
   - Flag a confirm dialog that closes only `onSuccess` while the mutation's error renders in the page behind it: on failure the modal just stops spinning and the error is hidden under the overlay (apps#46282 `DeleteRecordsDialog`).
8. Forms: flag defaults that violate the schema, number inputs that coerce `''` to 0, indices computed from `length` after a removal, and code that fights the form library.
   - Flag a new schema rule on a path the currently mounted UI has no input for (another flag branch, a hidden step): `handleSubmit` just no-ops, so Save does nothing and the user sees no error. Check the drawer/page passes an `onSubmitError`; most do not (apps#46989 added a cross-process duplicate check to the shared schema, invisible in the flag-off drawer).
   - A validation rule added to a shared schema applies retroactively to rows already saved under the looser rule. Ask what an existing record that violates the new rule does on its next edit (apps#46989: an app saved with two identical processes can no longer be saved at all, even to rename it).
9. Flag UI that jumps because data, settings or assets load asynchronously.

## J. Backend / .NET / SQL

1. Bad input must return 400 (`BadRequestException`), not an `ArgumentException` that becomes 500. Use narrow typed catches. Flag a `catch (Exception)` that returns empty and loses the error.
   - Flag `catch (BadRequestException)` around a call to another service's generated agent: the NSwag client throws `ClientApiException { StatusCode: 400 }`, so the branch is dead in production and the refusal falls into the generic catch. A Moq test or Aspire mock that throws `BadRequestException` hides it (cloud#38736 `DeleteStackMissingApps`).
2. Permissions: mutating endpoints need Write. Keep controllers lean, with logic in services.
3. Persisted enums need explicit numeric values. A new enum, policy or setting needs every registration: schema, seed or clone migration, validator, mapper, DI binding (including open generics) and the analytics router case.
4. Migrations:
   - The id must match the history table.
   - The SQL must match EF `Up()`.
   - The migration must be idempotent and retry-safe (`IF [NOT] EXISTS`), and backfills must be idempotent too.
   - The clone/snapshot must be updated.
   - The timestamp must be newer than main's.
   - The backfill must run before the unique index.
5. SQL:
   - ORDER BY and QUALIFY must reference columns that are selected.
   - Partition on id, not name.
   - Offset pagination needs ORDER BY.
   - A where-clause override must keep the time range.
   - Snowflake DDL uses `CREATE OR ALTER`, and pipes must keep existing columns.
6. Flag a per-tenant job loop where one failure aborts all tenants. Flag a soft failure that overwrites good cached data.
7. Logging uses a static template plus parameters. Explain contract or version bumps; a return-type change is MINOR.
8. Flag a route with a leading `/` that overrides the controller prefix. Flag a region-aware attribute missing next to multi-region CORS.
9. Flag mutable class references copied into another DTO. Flag a static in-memory dictionary in a multi-instance service.
10. External limits: Slack text lengths, URLs that already contain `?`, presigned URL expiry vs the reported expiry.
11. **Budget sums.** When a new sub-timeout is added to a pipeline whose overall deadline is validated as a sum of phase budgets (Deploy > Build + 2 x Stack), flag it if it is checked only against the total instead of being added to the sum. The worst case then eats the slack another phase relied on (cloud#37779: a 180 s artifact read left 0 of 3 min for migrations at the defaults).

## K. Infra / CI / config

1. Flag a prod deploy with no staging gate. Flag config copied from another region or env (wrong account, vault path, user or warehouse). Flag a change titled "staging" that lands in `prod.yaml`.
2. Flag a missing required config key, `Enabled: true` with an empty secret, or a Vault reference to a secret that doesn't exist.
3. Bash under `set -euo pipefail`: a grep with no match aborts the script, so add `|| true`. Prefer `tail` over `head` for error lines.
4. CI diffs: use the PR head sha and a full-depth fetch for merge-base.
5. Flag duplicated prod and staging scripts that should be shared.
6. A `--stop-agents-after` list must name the targets the scheduler actually runs under the repo's current `TYPECHECK_GATE` and `TSCB_RUN`, and must not name a target that run does not schedule. A listed-but-absent target holds agents; a running-but-unlisted target lets the stop fire early (apps#46195).
7. CloudFormation in-place switches: when an existing resource flips to a new target via `!If` (route → new integration/API), the target's siblings (stage, route, Lambda permission) must be in its `DependsOn` chain, or live traffic hits a half-built origin mid-update. Put the `DependsOn` on the conditional resource, since an unconditional one cannot depend on a resource whose condition is false (cloud#37637).

## Known false positives (do not raise)

- API Gateway domain retag via `apigateway:PUT` / `TagResource` on `/tags/*` alone. Updating tags also requires `apigateway:PATCH` on the domain name, so a `aws:ResourceTag` condition on that PATCH already blocks retagging a domain that does not already carry the caller's tag. Confirmed against the API Gateway tagging docs and a sandbox probe (cloud#38312).
- Hono: a `throw new HTTPException(…)` does NOT bypass a post-`await next()` middleware (a response-stamping middleware registered first still runs). `compose` wraps *each* frame in its own try/catch and calls `onError` there, assigning `context.res`, so every outer frame's `await next()` resolves normally. Only a non-`Error` throw (`throw 'boom'`) escapes, and that yields a 500 (cloud#38967).
- react-hook-form `useFieldArray` whose `name` is derived from a parent index (`procs.${i}.identifiers`) in a per-row child component. RHF's docs warn against a dynamic name, but 7.82 resyncs on the rename: after removing a non-last row the remaining children keep their own values and `append` targets the right path. Verified with a standalone spec (apps#46989).
- (Add entries here when the user rejects a finding. Use the format: pattern, why it's fine, repo#PR.)
