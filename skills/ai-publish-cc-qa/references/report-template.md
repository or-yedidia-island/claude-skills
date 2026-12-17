# Vault report and run log

Location: `~/work/research/<slug>/`. Commit by explicit path only
(`git -C ~/work/research add <paths> && git -C ~/work/research commit -q -m "<slug>: <summary>" -- <paths>`).
If `index.lock` is held by another worker, retry. Before committing, grep the entry for any secret you
used (`grep -rlF "$SECRET" <entry>`).

## report.md (plan; Results get prepended after the run)

```markdown
# <Feature> E2E (<ticket>): plan

## Results            <!-- added after the run -->
Verdict: <one line, e.g. "works end to end in prod with the flag on; 2 findings">
| # | Finding | Severity (rollout / bug / design gap / env / observability / known) |
| Phase | Case | Result | Evidence |
Skipped: <case: why>. Open questions for Or: <...>. End state: <what was kept, setting values left>.

## TL;DR
Env facts (deployed SHAs, flag state, tenant, env, LZ version), corrections to the brief, blockers.

## 0. Ground truth
| Surface | Behavior on <deployed sha> | Exact string | file:line |

## 1. Preconditions
Deploy landed · flags (name, code default, current, target) · tooling (ictl, MCP identity, AWS/gcloud login).

## 2. Fixtures
| Id | Type | Name (zz-<ticket>-...) | Fields | Purpose |

## 3. Probe app
Name, env, island.app.json capabilities, routes (each returns non-secret facts only).

## 4. Phases   <!-- only the dimensions that apply -->
P1 <dimension>: <case>: Action → Expected
...

## 5. Cleanup
Apps, rules, integrations, LD PRs, external apps, local secrets. Mark what Or may want to keep.

## 6. Asks for Or
Numbered decisions, recommended option first (env, LD method, money, approvals, real accounts).
```

## scratch/run-<date>.md

```markdown
## Preconditions
- prod images: management <sha>, ai-publish <sha>, mcp-gateway <sha> (helm tag + job #<n> consoleText)
- flags: <flag> on for <TENANT> (PR #<n>, gitops-apply <time>)
- MCP identity: <how checked>; MC tenant line: <TENANT>

## P<n> <case>
- HH:MMZ <action> → deploymentId <id>
- status <status>/<stage>/<phase>; failureCode <code>; failureReason "<verbatim>"
- live op after: <result>
- PASS | FAIL | finding F<n>
```

## scratch/STATE.md (write before compaction)

Env (tenant, env, LZ version), rules and their current settings, fixtures and ids, apps and versions,
LD PRs and state, done cases, next case, anything waiting on Or.
