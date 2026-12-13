#!/bin/bash
# One GraphQL call for all given PR URLs, merged into the shared cache. Always run
# detached; usage: pr-refresh.sh [--force] <url>...  (--force skips the error backoff)

PR_STATE_DIR="${PR_STATE_DIR:-$HOME/.claude/statusline-state/prs}"
CACHE="$PR_STATE_DIR/cache.json"
LOCK="$PR_STATE_DIR/refresh.lock"
ERROR_BACKOFF=60

force=0
[ "$1" = "--force" ] && { force=1; shift; }

urls=()
for u in "$@"; do
  [[ "$u" =~ ^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[0-9]+$ ]] && urls+=("$u")
done
[ "${#urls[@]}" -gt 0 ] || exit 0

mkdir -p "$PR_STATE_DIR" || exit 0
now=$(date +%s)

# A lock older than 60s belongs to a dead refresh.
if [ -d "$LOCK" ]; then
  lock_age=$(( now - $(stat -f %m "$LOCK" 2>/dev/null || stat -c %Y "$LOCK" 2>/dev/null || echo "$now") ))
  [ "$lock_age" -gt 60 ] && rmdir "$LOCK" 2>/dev/null
fi
got_lock=0
for _ in $(seq 25); do mkdir "$LOCK" 2>/dev/null && { got_lock=1; break; }; sleep 0.2; done
[ "$got_lock" -eq 1 ] || exit 0
trap 'rmdir "$LOCK" 2>/dev/null' EXIT

[ -s "$CACHE" ] && jq -e . "$CACHE" >/dev/null 2>&1 || echo '{}' > "$CACHE"
if [ "$force" -eq 0 ]; then
  last_err=$(jq -r '._meta.error_at // 0' "$CACHE")
  [ $(( now - last_err )) -lt "$ERROR_BACKOFF" ] && exit 0
fi

GH=$(command -v gh || { [ -x /opt/homebrew/bin/gh ] && echo /opt/homebrew/bin/gh; } || { [ -x /usr/local/bin/gh ] && echo /usr/local/bin/gh; })

CTX='pageInfo{hasNextPage endCursor} nodes{__typename
     ... on CheckRun{name status conclusion isRequired(pullRequestNumber:NUM)}
     ... on StatusContext{context state isRequired(pullRequestNumber:NUM)}}'
F="... on PullRequest{number title state isDraft reviewDecision baseRefName repository{name} mergeCommit{oid}
   reviewRequests(first:20){nodes{asCodeOwner requestedReviewer{... on User{login} ... on Team{slug}}}}
   files(first:100){totalCount nodes{path}}
   reviewThreads(first:100){nodes{isResolved comments(first:1){nodes{author{__typename login}}}}}
   commits(last:1){nodes{commit{statusCheckRollup{state contexts(first:100){$CTX}}}}}}"
B='... on Blob{text}'
q="{"
for i in "${!urls[@]}"; do q+=" p$i:resource(url:\"${urls[$i]}\"){${F//NUM/${urls[$i]##*/}}}"; done
repos=$(printf '%s\n' "${urls[@]}" | cut -d/ -f4,5 | sort -u)
j=0
for r in $repos; do
  q+=" r$j:repository(owner:\"${r%%/*}\",name:\"${r#*/}\"){
        a:object(expression:\"HEAD:.github/CODEOWNERS\"){$B}
        b:object(expression:\"HEAD:CODEOWNERS\"){$B}
        c:object(expression:\"HEAD:docs/CODEOWNERS\"){$B}}"
  j=$((j + 1))
done
q+=" }"

err=""
if [ -z "$GH" ]; then
  err="gh not found"
else
  # An expired GITHUB_TOKEN in the env overrides gh's keyring login (401), so drop it.
  resp=$(perl -e 'alarm shift; exec @ARGV' 15 env -u GITHUB_TOKEN -u GH_TOKEN "$GH" api graphql -f query="$q" 2>&1)
  if ! printf '%s' "$resp" | jq -e '.data' >/dev/null 2>&1; then
    err=$(printf '%s' "$resp" | head -c 200 | tr '\n' ' ')
    resp=""
  fi
fi

# Big PRs have >100 checks; page the rest in, or required checks past 100 look missing.
CP='.commits.nodes[0].commit.statusCheckRollup.contexts'
for i in "${!urls[@]}"; do
  [ -n "$resp" ] || break
  for _ in 1 2 3 4 5; do
    cursor=$(printf '%s' "$resp" | jq -r --arg p "p$i" ".data[\$p]$CP.pageInfo | select(.hasNextPage) | .endCursor")
    [ -n "$cursor" ] || break
    page=$(perl -e 'alarm shift; exec @ARGV' 15 env -u GITHUB_TOKEN -u GH_TOKEN "$GH" api graphql -f query="{x:resource(url:\"${urls[$i]}\"){... on PullRequest{
             commits(last:1){nodes{commit{statusCheckRollup{contexts(first:100,after:\"$cursor\"){${CTX//NUM/${urls[$i]##*/}}}}}}}}}}" 2>/dev/null)
    printf '%s' "$page" | jq -e ".data.x$CP.nodes" >/dev/null 2>&1 || break
    resp=$(printf '%s' "$resp" | jq --argjson pg "$page" --arg p "p$i" \
      ".data[\$p]$CP.nodes += \$pg.data.x$CP.nodes | .data[\$p]$CP.pageInfo = \$pg.data.x$CP.pageInfo")
  done
done

urls_json=$(printf '%s\n' "${urls[@]}" | jq -R . | jq -s .)
repos_json=$(printf '%s\n' $repos | jq -R . | jq -s .)

# Requested code owners narrowed to those owning a file in the current diff ({} on failure).
owners_json='{}'
if [ -n "$resp" ]; then
  owners_json=$(printf '%s' "$resp" | jq --argjson urls "$urls_json" --argjson repos "$repos_json" '
    .data as $d
    | {prs: (reduce range(0; $urls|length) as $i ({};
              ($d["p\($i)"]) as $p | if $p == null then . else
              .[$urls[$i]] = {
                requested: [$p.reviewRequests.nodes[]? | select(.asCodeOwner) | .requestedReviewer
                            | if .slug then .slug elif .login then "user:" + .login else empty end],
                files: (if ($p.files.totalCount // 999) <= 100 then [$p.files.nodes[].path] else null end)}
              end)),
       codeowners: (reduce range(0; $repos|length) as $j ({};
              ($d["r\($j)"]) as $r | .[$repos[$j]] = ($r.a.text // $r.b.text // $r.c.text // null)))}' \
    | python3 -I "$(dirname "${BASH_SOURCE[0]}")/codeowners_filter.py" 2>/dev/null)
  printf '%s' "$owners_json" | jq -e 'type == "object"' >/dev/null 2>&1 || owners_json='{}'
fi

# Required checks per repo@base from rulesets. GitHub's rollup ignores required checks
# that have not reported yet, so they must be listed explicitly. Cached for an hour.
rules_json=$(jq -c '._rules // {}' "$CACHE" 2>/dev/null || echo '{}')
if [ -n "$resp" ]; then
  pairs=$(printf '%s' "$resp" | jq -r --argjson urls "$urls_json" '
    range(0; $urls|length) as $i | .data["p\($i)"] | select(. != null)
    | "\($urls[$i] | split("/")[3:5] | join("/"))@\(.baseRefName)"' | sort -u)
  for key in $pairs; do
    fetched=$(printf '%s' "$rules_json" | jq -r --arg k "$key" '.[$k].fetched // 0')
    [ $(( now - fetched )) -lt 3600 ] && continue
    ctx=$(perl -e 'alarm shift; exec @ARGV' 10 env -u GITHUB_TOKEN -u GH_TOKEN "$GH" api "repos/${key%@*}/rules/branches/${key#*@}" \
          --jq '[.[] | select(.type == "required_status_checks") | .parameters.required_status_checks[].context] | unique' 2>/dev/null)
    printf '%s' "$ctx" | jq -e 'type == "array"' >/dev/null 2>&1 || ctx=null
    rules_json=$(printf '%s' "$rules_json" | jq -c --arg k "$key" --argjson c "$ctx" --argjson now "$now" \
                 '.[$k] = {fetched: (if $c == null then 0 else $now end), contexts: $c}')
  done
fi

tmp="$CACHE.tmp.$$"
jq --argjson urls "$urls_json" --argjson now "$now" --arg err "$err" --arg resp "${resp:-null}" \
   --argjson owners "$owners_json" --argjson rules "$rules_json" '
  def cstate:
    if .__typename == "CheckRun" then
      (if .status != "COMPLETED" then "pending"
       elif (.conclusion | IN("SUCCESS", "NEUTRAL", "SKIPPED")) then "pass" else "fail" end)
    else
      (if .state == "SUCCESS" then "pass" elif (.state | IN("PENDING", "EXPECTED")) then "pending" else "fail" end)
    end;
  # Worst state over REQUIRED checks only; a required check with no run yet is pending.
  def required_ci($p; $url):
    ([$p.commits.nodes[0].commit.statusCheckRollup.contexts.nodes[]?
      | {name: (.name // .context), s: cstate, req: (.isRequired // false)}]) as $ctx
    | ($rules["\($url | split("/")[3:5] | join("/"))@\($p.baseRefName)"].contexts) as $ruled
    | if $ruled == null and ([$ctx[] | select(.req)] | length) == 0 then
        {ci: ($p.commits.nodes[0].commit.statusCheckRollup.state // null),
         ci_fail: null, ci_pending: null, ci_total: null}
      else
        ((($ruled // []) + [$ctx[] | select(.req) | .name]) | unique) as $req
        | [$req[] as $n | [$ctx[] | select(.name == $n) | .s]
           | if length == 0 then "pending" elif index("fail") then "fail"
             elif index("pending") then "pending" else "pass" end] as $st
        | {ci: (if ($req | length) == 0 then null elif ($st | index("fail")) then "FAILURE"
                elif ($st | index("pending")) then "PENDING" else "SUCCESS" end),
           ci_fail: ([$st[] | select(. == "fail")] | length),
           ci_pending: ([$st[] | select(. == "pending")] | length), ci_total: ($req | length)}
      end;
  # Unresolved review threads, split by who opened them (bots: cursor[bot], claude[bot], ...).
  def threads($p):
    [$p.reviewThreads.nodes[]? | select(.isResolved | not) | .comments.nodes[0].author
     | (.__typename == "Bot" or ((.login // "") | endswith("[bot]")))] as $t
    | {threads_human: ([$t[] | select(. | not)] | length), threads_bot: ([$t[] | select(.)] | length)};
  ($resp | fromjson? // null) as $r
  | ._meta.attempt = $now
  | ._rules = $rules
  | if $err != "" then ._meta.error = $err | ._meta.error_at = $now
    else del(._meta.error, ._meta.error_at)
      | reduce range(0; $urls|length) as $i (.;
          ($r.data["p\($i)"]) as $p
          | .[$urls[$i]] = (if $p == null then {fetched: $now, missing: true}
              else {fetched: $now, number: $p.number, title: $p.title, state: $p.state,
                    draft: $p.isDraft, review: $p.reviewDecision, repo: $p.repository.name,
                    merge_sha: ($p.mergeCommit.oid // null),
                    owners: ($owners[$urls[$i]] // [$p.reviewRequests.nodes[]? | select(.asCodeOwner)
                             | .requestedReviewer
                             | if .slug then .slug elif .login then "user:" + .login else empty end])}
                   + required_ci($p; $urls[$i]) + threads($p) end))
    end' "$CACHE" > "$tmp" 2>/dev/null && mv -f "$tmp" "$CACHE" || rm -f "$tmp"
