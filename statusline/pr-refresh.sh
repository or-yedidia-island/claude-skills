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

F='... on PullRequest{number title state isDraft reviewDecision repository{name} mergeCommit{oid}
   reviewRequests(first:20){nodes{asCodeOwner requestedReviewer{... on User{login} ... on Team{slug}}}}
   commits(last:1){nodes{commit{statusCheckRollup{state}}}}}'
q="{"
for i in "${!urls[@]}"; do q+=" p$i:resource(url:\"${urls[$i]}\"){$F}"; done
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

urls_json=$(printf '%s\n' "${urls[@]}" | jq -R . | jq -s .)
tmp="$CACHE.tmp.$$"
jq --argjson urls "$urls_json" --argjson now "$now" --arg err "$err" --arg resp "${resp:-null}" '
  ($resp | fromjson? // null) as $r
  | ._meta.attempt = $now
  | if $err != "" then ._meta.error = $err | ._meta.error_at = $now
    else del(._meta.error, ._meta.error_at)
      | reduce range(0; $urls|length) as $i (.;
          ($r.data["p\($i)"]) as $p
          | .[$urls[$i]] = (if $p == null then {fetched: $now, missing: true}
              else {fetched: $now, number: $p.number, title: $p.title, state: $p.state,
                    draft: $p.isDraft, review: $p.reviewDecision, repo: $p.repository.name,
                    merge_sha: ($p.mergeCommit.oid // null),
                    owners: [$p.reviewRequests.nodes[]? | select(.asCodeOwner)
                             | .requestedReviewer
                             | if .slug then .slug elif .login then "user:" + .login else empty end],
                    ci: ($p.commits.nodes[0].commit.statusCheckRollup.state // null)} end))
    end' "$CACHE" > "$tmp" 2>/dev/null && mv -f "$tmp" "$CACHE" || rm -f "$tmp"
