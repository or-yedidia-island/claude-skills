#!/bin/bash
# One GraphQL call for all given PR URLs, merged into the shared cache. Always run
# detached; usage: pr-refresh.sh [--force] <url>...  (--force skips the error backoff)

PR_STATE_DIR="${PR_STATE_DIR:-$HOME/.claude/statusline-state/prs}"
CACHE="$PR_STATE_DIR/cache.json"
LOCK="$PR_STATE_DIR/refresh.lock"
ERROR_BACKOFF=60
FRESH=60   # pr-segment TTL

force=0
[ "$1" = "--force" ] && { force=1; shift; }

urls=()
for u in "$@"; do
  [[ "$u" =~ ^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[0-9]+$ ]] && urls+=("$u")
done
[ "${#urls[@]}" -gt 0 ] || exit 0

mkdir -p "$PR_STATE_DIR" || exit 0

# The lock holds its owner's PID; a lock whose owner is gone (or is >5 min old) is stale.
take_lock() {
  mkdir "$LOCK" 2>/dev/null && { echo $$ > "$LOCK/pid"; return 0; }
  local pid age
  pid=$(cat "$LOCK/pid" 2>/dev/null)
  age=$(( $(date +%s) - $(stat -f %m "$LOCK" 2>/dev/null || stat -c %Y "$LOCK" 2>/dev/null || date +%s) ))
  if { [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; } || [ "$age" -gt 300 ]; then
    rm -rf "$LOCK"
  fi
  return 1
}
got_lock=0
for _ in $(seq 100); do take_lock && { got_lock=1; break; }; sleep 0.2; done
[ "$got_lock" -eq 1 ] || exit 0
WORK=$(mktemp -d "${TMPDIR:-/tmp}/pr-refresh.XXXXXX") || { rm -rf "$LOCK"; exit 0; }
trap '[ "$(cat "$LOCK/pid" 2>/dev/null)" = "$$" ] && rm -rf "$LOCK"; rm -rf "$WORK"' EXIT
now=$(date +%s)

[ -s "$CACHE" ] && jq -e . "$CACHE" >/dev/null 2>&1 || echo '{}' > "$CACHE"
if [ "$force" -eq 0 ]; then
  last_err=$(jq -r '._meta.error_at // 0' "$CACHE")
  [ $(( now - last_err )) -lt "$ERROR_BACKOFF" ] && exit 0
  # Every redraw during a refresh queues another one; skip what got fetched while we waited.
  fresh=$(jq -r --argjson t "$((now - FRESH))" 'to_entries[] | select((.value.fetched? // 0) > $t) | .key' "$CACHE")
  keep=()
  for u in "${urls[@]}"; do grep -qxF "$u" <<< "$fresh" || keep+=("$u"); done
  [ "${#keep[@]}" -gt 0 ] || exit 0
  urls=("${keep[@]}")
fi

GH=$(command -v gh || { [ -x /opt/homebrew/bin/gh ] && echo /opt/homebrew/bin/gh; } || { [ -x /usr/local/bin/gh ] && echo /usr/local/bin/gh; })
# gh with a timeout. An expired GITHUB_TOKEN in the env overrides gh's keyring login (401).
gh_t() { local t=$1; shift; perl -e 'alarm shift; exec @ARGV' "$t" env -u GITHUB_TOKEN -u GH_TOKEN "$GH" "$@"; }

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

# The response lives in a file: with CODEOWNERS blobs and paged checks it can outgrow argv.
RESP="$WORK/resp.json"
err=""
if [ -z "$GH" ]; then
  err="gh not found"
else
  # stderr stays out: on partial errors (one unresolvable repo) gh still prints usable .data.
  gh_t 15 api graphql -f query="$q" > "$WORK/raw" 2> "$WORK/stderr"
  if ! jq -ce 'select(.data | type == "object")' "$WORK/raw" > "$RESP" 2>/dev/null; then
    err=$(head -c 200 "$WORK/stderr" | tr '\n' ' '); err=${err:-gh api graphql failed}
    rm -f "$RESP"
  fi
fi

# Big PRs have >100 checks; page the rest in, or required checks past 100 look missing.
CP='.commits.nodes[0].commit.statusCheckRollup.contexts'
for i in "${!urls[@]}"; do
  [ -s "$RESP" ] || break
  for _ in 1 2 3 4 5; do
    cursor=$(jq -r --arg p "p$i" ".data[\$p]$CP.pageInfo | select(.hasNextPage) | .endCursor" "$RESP")
    [ -n "$cursor" ] || break
    gh_t 15 api graphql -f query="{x:resource(url:\"${urls[$i]}\"){... on PullRequest{
             commits(last:1){nodes{commit{statusCheckRollup{contexts(first:100,after:\"$cursor\"){${CTX//NUM/${urls[$i]##*/}}}}}}}}}}" \
      > "$WORK/page" 2>/dev/null
    jq -e ".data.x$CP.nodes" "$WORK/page" >/dev/null 2>&1 || break
    jq -c --slurpfile pg "$WORK/page" --arg p "p$i" \
      ".data[\$p]$CP.nodes += \$pg[0].data.x$CP.nodes | .data[\$p]$CP.pageInfo = \$pg[0].data.x$CP.pageInfo" \
      "$RESP" > "$WORK/merged" && mv -f "$WORK/merged" "$RESP"
  done
done

urls_json=$(printf '%s\n' "${urls[@]}" | jq -R . | jq -sc .)
repos_json=$(printf '%s\n' $repos | jq -R . | jq -sc .)
OWNER_IDS='def owner_ids: [.reviewRequests.nodes[]? | select(.asCodeOwner) | .requestedReviewer
                           | if .slug then .slug elif .login then "user:" + .login else empty end];'

# Requested code owners narrowed to those owning a file in the current diff ({} on failure).
echo '{}' > "$WORK/owners.json"
if [ -s "$RESP" ]; then
  jq --argjson urls "$urls_json" --argjson repos "$repos_json" "$OWNER_IDS"'
    .data as $d
    | {prs: (reduce range(0; $urls|length) as $i ({};
              ($d["p\($i)"]) as $p | if $p == null then . else
              .[$urls[$i]] = {
                requested: ($p | owner_ids),
                files: (if ($p.files.totalCount // 999) <= 100 then [$p.files.nodes[].path] else null end)}
              end)),
       codeowners: (reduce range(0; $repos|length) as $j ({};
              ($d["r\($j)"]) as $r | .[$repos[$j]] = ($r.a.text // $r.b.text // $r.c.text // null)))}' "$RESP" \
    | python3 -I "$(dirname "${BASH_SOURCE[0]}")/codeowners_filter.py" > "$WORK/owners.raw" 2>/dev/null
  jq -e 'type == "object"' "$WORK/owners.raw" >/dev/null 2>&1 && mv -f "$WORK/owners.raw" "$WORK/owners.json"
  # Only the filter needed the CODEOWNERS text.
  jq -c '.data |= with_entries(select(.key | startswith("p")))' "$RESP" > "$WORK/slim" && mv -f "$WORK/slim" "$RESP"
fi

# Required checks per repo@base from rulesets. GitHub's rollup ignores required checks
# that have not reported yet, so they must be listed explicitly. Cached for an hour.
jq -c '._rules // {}' "$CACHE" > "$WORK/rules.json" 2>/dev/null || echo '{}' > "$WORK/rules.json"
if [ -s "$RESP" ]; then
  pairs=$(jq -r --argjson urls "$urls_json" '
    range(0; $urls|length) as $i | .data["p\($i)"] | select(. != null)
    | "\($urls[$i] | split("/")[3:5] | join("/"))@\(.baseRefName)"' "$RESP" | sort -u)
  for key in $pairs; do
    fetched=$(jq -r --arg k "$key" '.[$k].fetched // 0' "$WORK/rules.json")
    [ $(( now - fetched )) -lt 3600 ] && continue
    ctx=$(gh_t 10 api "repos/${key%@*}/rules/branches/${key#*@}" \
          --jq '[.[] | select(.type == "required_status_checks") | .parameters.required_status_checks[].context] | unique' 2>/dev/null)
    printf '%s' "$ctx" | jq -e 'type == "array"' >/dev/null 2>&1 || ctx=null
    # A failed fetch keeps the last known list and retries on the next refresh.
    jq -c --arg k "$key" --argjson c "$ctx" --argjson now "$now" \
      '.[$k] = (if $c == null then ((.[$k] // {contexts: null}) | .fetched = 0) else {fetched: $now, contexts: $c} end)' \
      "$WORK/rules.json" > "$WORK/rules.tmp" && mv -f "$WORK/rules.tmp" "$WORK/rules.json"
  done
fi
[ -s "$RESP" ] || echo 'null' > "$RESP"

# PRs no session tracks any more are dropped from the shared cache.
tracked=$(cat "$PR_STATE_DIR"/sessions/*.tsv 2>/dev/null | cut -f1 | sort -u | jq -R . | jq -sc .)

tmp="$CACHE.tmp.$$"
jq --argjson urls "$urls_json" --argjson now "$now" --arg err "$err" --slurpfile resp "$RESP" \
   --slurpfile owners "$WORK/owners.json" --slurpfile rules "$WORK/rules.json" \
   --argjson tracked "$tracked" "$OWNER_IDS"'
  def cstate:
    if .__typename == "CheckRun" then
      (if .status != "COMPLETED" then "pending"
       elif (.conclusion | IN("SUCCESS", "NEUTRAL", "SKIPPED")) then "pass" else "fail" end)
    else
      (if .state == "SUCCESS" then "pass" elif (.state | IN("PENDING", "EXPECTED")) then "pending" else "fail" end)
    end;
  # Worst state over REQUIRED checks only; a required check with no run yet is pending.
  # A base with no required checks at all (stacked PRs) falls back to the whole rollup.
  def required_ci($p; $url):
    ([$p.commits.nodes[0].commit.statusCheckRollup.contexts.nodes[]?
      | {name: (.name // .context), s: cstate, req: (.isRequired // false)}]) as $ctx
    | ((($rules[0]["\($url | split("/")[3:5] | join("/"))@\($p.baseRefName)"].contexts // [])
        + [$ctx[] | select(.req) | .name]) | unique) as $req
    | if ($req | length) == 0 then
        {ci: ($p.commits.nodes[0].commit.statusCheckRollup.state // null), ci_fail: null, ci_pending: null}
      else
        [$req[] as $n | [$ctx[] | select(.name == $n) | .s]
         | if length == 0 then "pending" elif index("fail") then "fail"
           elif index("pending") then "pending" else "pass" end] as $st
        | {ci: (if ($st | index("fail")) then "FAILURE" elif ($st | index("pending")) then "PENDING" else "SUCCESS" end),
           ci_fail: ([$st[] | select(. == "fail")] | length),
           ci_pending: ([$st[] | select(. == "pending")] | length)}
      end;
  # Unresolved review threads, split by who opened them (bots: cursor[bot], claude[bot], ...).
  def threads($p):
    [$p.reviewThreads.nodes[]? | select(.isResolved | not) | .comments.nodes[0].author
     | (.__typename == "Bot" or ((.login // "") | endswith("[bot]")))] as $t
    | {threads_human: ([$t[] | select(. | not)] | length), threads_bot: ([$t[] | select(.)] | length)};
  $resp[0] as $r
  | with_entries(select((.key | startswith("http") | not) or (.key | IN($tracked[]))))
  | ._rules = $rules[0]
  | if $err != "" then ._meta.error = $err | ._meta.error_at = $now
    else del(._meta.error, ._meta.error_at)
      | reduce range(0; $urls|length) as $i (.;
          ($r.data["p\($i)"]) as $p
          | .[$urls[$i]] = (if $p == null then {fetched: $now, missing: true}
              else {fetched: $now, number: $p.number, title: $p.title, state: $p.state,
                    draft: $p.isDraft, review: $p.reviewDecision, repo: $p.repository.name,
                    merge_sha: ($p.mergeCommit.oid // null),
                    owners: ($owners[0][$urls[$i]] // ($p | owner_ids))}
                   + required_ci($p; $urls[$i]) + threads($p) end))
    end' "$CACHE" > "$tmp" 2>/dev/null && mv -f "$tmp" "$CACHE" || rm -f "$tmp"
