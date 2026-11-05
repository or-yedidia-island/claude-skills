# zeroabstraction/apps: repo facts for review

Read the repo's `AGENTS.md` and `.claude/rules/*` first; they override this file. This file lists the conventions reviewers enforced most often in apps PRs.

## Utils: flag any hand-rolled version of these
- `@island/utils/coercion`: `isEmpty`, `isNotEmpty`, `isDefined`, `isUndefined`, `isNull`, `isNil`, `safeJsonParse`. Replace `.length > 0`, `!= null` and `=== undefined` with these (about 40 review comments). Never use raw `JSON.parse` on storage data.
- `@island/utils/typings`: `Nullable<T>` (not `T | null`), `SnakeCase`. Use `VoidFunction` instead of `() => void` and `noop` instead of `() => undefined`. Write `prop?: T`, never `prop?: T | undefined`.
- `@island/utils/url`: `isHttpUrl` (required before `href`/`window.open`), `tryParseUrl`, `matchSubdomain`, `isAllowedIslandPageUrl`.
- `@island/utils/strings`, `@island/utils/files` (`toBase64DataUri`, base64 helpers), `@island/utils/numbers` (`formatCompactNumber`), `@island/utils/constants` (`EMPTY_ARRAY`), `@island/utils/logger`, `@island/utils/decorators` (`synchronize`, `dedupSynchronize`). date-fns, lodash (`castArray`, `sortBy`) and `psl` are already dependencies.
- `removeIllegalFileCharacters` is in `@island/island/feature/file-policy/common`. Use `semVer` to compare versions (see `WaffleToolbarIconService`).
- `DestinationConditionUrlObjectsMatcher` matches policy destinations; never iterate URL lists. Use `effectiveBrowserContext` (from `EffectiveBrowserContextProvider`), not the raw browser context.

## React
- `@island/react/hooks`:
  - Prefer `useEvent` over `useCallback`/`useMemo`-returning-fn.
  - Use `useWindowEvent` instead of `addEventListener`.
  - Use `useLogger` instead of `console.error`.
  - Also available: `useOnceWhen`, `useLocalStorage`, `useClipboard`, `useOpenClose`, `useDropUploadFile`.
- Components call RPC through the `useMessaging((api) => ...)` hook. Do not call `useMessagingClient` or a raw client in components.
- Declare components as `function X(props: XProps) { const {...} = props }`, not as arrow consts and not with props destructured in the signature. One component per file.
- `cn()` comes from `@island/design-system/cdk`. Use it instead of template strings or ternary class names, and don't wrap a single class in `cn(...)`. Use the `s-N` size shorthand instead of `h-N w-N`. Prefer `p-0` / `w-px` / `rounded-md` over arbitrary values.
- A Typography `variant` plus Tailwind font utilities makes the variant dead, because of `important: '#body'`.
- Design system:
  - `@island/design-system/ids-button` is current; `@island/design-system/button` and `gallery` are deprecated.
  - Use DS `Badge`/`Tags`/`Chip`/`EmptyState`/`Autocomplete`/`Dropdown` before writing a custom one.
  - Lucide icons come before custom SVGs. Icon names follow the existing pattern (`close`, not `close-x`).
- Tokens:
  - MC tokens (`bg-interaction`, `text-content-secondary`) must not be used in browser DS code.
  - The browser DS uses `data-mode`/`BrowserThemeContext`.
  - Portals must keep the theme context.
- i18n: use `t()` with `keyPrefix` and short keys. Use `t('x', {returnObjects: true})` for lists.

## Extension (`apps/browser/*`, `libs/island/*`)
- Extension code must never import management code.
- Every change needs: a feature flag, a check of the Lite / iOS / Safari / Android variants, and a version gate when it uses new chrome APIs.
- DI (inversify):
  - Never `rebind` a shared symbol (e.g. `IBrowserContextOverrider`); rebind the specific one.
  - Lite modules bind the original class.
  - Don't change singleton scope without a reason.
  - `@optional()` hides wiring failures.
- Use `@boundMethod` for methods that are passed as callbacks. RPC args are positional with `sender` appended last, so pass `undefined` for optional args that are left out.
- Use `ITimer.register` (alarms) in the background instead of `setTimeout`. A `chrome.*` call inside a DI service goes through the provider/apiInvoker.
- Storage: `ISyncWithLocalFallbackStorageProvider.replicateBetweenLocalAndSyncStorage`. Do not add `*SyncOnly` methods.
- Page-side `useFeatureFlag(flag, fallback)` from `createFullScope` (`libs/browser/devkit/src/lib/messaging/createFeatureFlagHook.ts`) takes `flag: string` and infers the value type from `fallback`; a `declare global FeatureFlags.Flags` entry does not type it (only `createCommonRpcModulesMock` keys). It is a react-query `useQuery` with `staleTime: 60_000`, so `isPending` stays true through default retries.
- Use `getFeatureFlagSync` for flags (as `ThickAppService` does), not private boolean fields. Admin settings come from `dynamicSettingsProvider.get(key, default)`.
- The oxlint type-aware fixer strips `return await` and can rewrite `createContext` imports. Check whether such diffs were intended.
- Images: bundle a small JPG and load the full-quality image from the CDN. Never bundle a multi-MB PNG.
- `FeatureName` must be unique per EntryPoint name.
- Alerts: `libs/shared/alerts/{page,content-script}/src/lib/Alerts.tsx` are siblings and must stay in parity. `AlertsEntryPoint.getParentTabId(sender)` is safe only for extension alert-window senders.
- Block page `verdictReason`: a new reason must be wired into every reason check, not just the copy. `useOnRequestAccess` (`libs/shared/pages/block-page/src/lib/hooks/`) hides "request access" only for `devtools-policy`; `BlockVerdict` swaps copy per reason; a tenant `customHtml` block page overrides all reason copy.
- Waffle items that open a page in a tab: `IpaTroubleshootingToolbarButtonService` passes the click's `windowId` to `tabProvider.create`; `ScannerToolbarButtonService` doesn't. Both use `isActive: async () => false`.
- Feature-specific page redirects are registered by the owning feature's entry point via `IPageRedirectProvider.addPageRedirect` (SecureViewer, RDP, SMB, protocols), not inside `PageRedirectEntryPoint`.
- Shared RPC mocks: extend `createCommonRpcModulesMock` (`libs/island/browser-api/messaging/rpc/src/mock/mock.ts`). Don't paste mocks into each variant's `development-messaging-rpc-mock.ts`.

## Management Console
- `meta: { hideToast: true }` on a query or mutation skips `useReactQueryErrorHandler` entirely: no toast, no Sentry `logSomethingWentWrong`, no 401/403 `setError`. A silent background call needs its own log.
- AI Publish cloud env: `Validate?automatic=true` (cloud `AiPublishCloudEnvironmentLogic.Validate`) returns an Error result *without saving it*, but a Connected result still overwrites `LastValidatedAt`/`UpdatedDate`/`UpdatedByAuth0UserId`.
- Library layering (`type:module` / `type:page` / `type:feature`) is CI-enforced. Shared drawers go through `libs/management/drawer-registry`.
- Feature flags:
  - Names use the `management-` prefix.
  - Defaults live in `libs/management/feature-flags/src/lib/flags.ts` and `flags.json`.
  - Unreleased content-type flags default to `false`.
  - EC flags are named `enterprise-communication-display-${type}`.
- Tables:
  - `COMMON_COLUMN_CUSTOMIZERS` already covers `userName`.
  - Never use `__getCellRendererProps`; use `props.value`.
  - `generic-data-table` is owned by banuni.
- Analytics events are namespaced `nameSpace_action`. Renaming an event breaks dashboards.
- EC:
  - Use `EnterpriseCommunicationContentItem` (`@island/shared/enterprise-communication`) for union inference.
  - `common-settings.ts` holds shared settings.
  - There is one `EnterpriseCommunicationRpcModules`; don't add a parallel module.
  - Content renders on many surfaces at once: MC preview, homepage widget and modal, in-page card and modal, multi-step `StepBody`, control-center v2 `CardFooter` and v3 `useContentStatusCardModel`, and control-center drill-downs. A content-shape change must cover all of them. `AnalyticsContent.tsx` also reads `values` keys.
  - New items skip `dtoToForm`: `handleEntityChange` uses `getDefaultValues()`. Any seeding done in `dtoToForm` won't apply on create.
- An AND/OR connector rail (bracket + operator chip) already exists: `Connector.tsx` + `MatchingTypeTag.tsx` under `libs/management/modules/data-protection/src/lib/detector-groups/`. A `type:feature` lib cannot import it (`type:module`), so the shared home for a second copy is `libs/management/mc-components` (`type:feature`, importable from both).
- `CustomAppEntityDrawer` passes no `onSubmitError` to `EntityDrawerV2`, and `useEntityDrawer` only calls the one it is given. A zod error on a form path that no mounted input renders makes Save a silent no-op.
- Every `@island/design-system-tags` tag renders its label through `BaseTag` as `Typography as="button"`, so even a `readOnly` decorative tag is a focusable, enabled tab stop.
- Homepage logic belongs in `features/homepage`, not in `features-applications`.
- Permissions: `useWritePermission`/`useReadPermission` take a `ManagementFeature`, but cloud gates endpoints on a `PermissionType`. `Settings/features` only returns feature-level access. To check a UI gate against the backend, find the endpoint's `[RequiredPermission]` and look up which features grant that type in cloud `FeaturesPermissions.cs` (overlaps reduced with `Max`). One type can come from several features (`DeviceQueryExecution` was granted by both `DigitalExperience` and `DeviceQuery`, later moved to `DexRemoteActions`), so check every page that reads any of them (apps#38463).

## AI Apps SDK (`libs/ai-apps-sdk`, npm `ai-publish-sdk`)
- The SDK must not mention "Island" anywhere in code or docs. Keep the README minimal.
- RPC methods take and return objects. Bump the version (+1 from main) for every new method.
- Platform and version gating goes inside the service, not in `AiAppsRpc`. `generate.ts` is owned by omer-za.

## Back Office (`apps/back-office`)
- Every page uses `@island/design-system-ids-button` (`hierarchy`/`emphasis`/`label`); legacy `@island/design-system-button` survives only in `BackOfficeUserMenu` and a spec. Flag it in new files.
- AI Publish infra-rollout `getCandidates` fans out across all tenants and dedicated DBs (cloud `CollectForAllTenants`); flag a second component issuing its own copy of it.

## Process
- Draft PRs only, and the branch name must contain `IL-<n>`.
- Hand edits to generated code (`libs/api/*`, `libs/*-swagger/`) are rejected; regenerate instead.
- Never commit `docs/superpowers/*` plans or specs.
- Jest runs via SWC, which does not typecheck test constructor calls.
- **Chrome Web Store verdicts:** `ChromeWebstoreModifierService.getExtensionVerdict` (`libs/island/feature/chrome-webstore/chromium-common`) returns `ALLOWED` for any id whose length isn't 32, so a caller that takes ids from outside the store page must check `/^[a-p]{32}$/` first. It reads `extensionVerdictCache`, but only `executeModifyScript` writes to it, so a loop of calls repeats the policy and cloud lookups every time. The `chromeWebstore` RPC is registered on the runtime channel (`ChromeWebstoreEventHandler`, Lite entrypoint), so any extension page can call it (apps#46631).
- **lint-staged rewrites generated DTO indexes:** `lint-staged.config.mjs` runs `oxlint --fix --config .oxlintrc.type-aware.json`, whose own `ignorePatterns` does not exclude `libs/api/**`, so `typescript/consistent-type-exports` turns `export *` into `export type *` across a staged generated `dtos/index.ts`. VerifySwagger (`scripts/verify_cloud_pr.py`) only checks merge order, so nothing catches it until the next bot regen conflicts (apps#46341).
