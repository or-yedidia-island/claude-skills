#!/bin/bash
# Prints this session's PR line for the status line (nothing if no PRs tracked).
# Reads only local files; a stale cache triggers a detached pr-refresh.sh.

session="$1"
[ -n "$session" ] || exit 0
PR_STATE_DIR="${PR_STATE_DIR:-$HOME/.claude/statusline-state/prs}"
reg="$PR_STATE_DIR/sessions/$session.tsv"
[ -s "$reg" ] || exit 0
CACHE="$PR_STATE_DIR/cache.json"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TTL=60
# Merged PRs in these repos get a 🚀 button to the back-office rollout page for their merge commit.
ROLLOUT_REPOS=" cloud "
ROLLOUT_URL="https://backoffice.internal.island.io/utilities/cloud-rollout/visibility?commitHash="

E=$'\e'
RESET="$E[0m"; GRAY="$E[90m"; WHITE="$E[37m"; GREEN="$E[32m"; YELLOW="$E[33m"; RED="$E[31m"; MAGENTA="$E[35m"

now=$(date +%s)
cache='{}'
[ -s "$CACHE" ] && cache=$(cat "$CACHE" 2>/dev/null)

# One row per tracked PR: url, repo, display name, state, draft, review, ci, age.
rows=$(jq -Rr --argjson now "$now" --arg cache "$cache" '
  ($cache | fromjson? // {}) as $c
  | split("\t") | select(.[0] != "") | .[0] as $u | (.[1] // "") as $label
  | ($c[$u] // {}) as $p
  | ($u | capture("github\\.com/[^/]+/(?<repo>[^/]+)/pull/(?<n>[0-9]+)")) as $m
  | def clean: gsub("[[:cntrl:]]"; "");
    (if $label != "" then $label
     elif ($p.title // "") != "" then ($p.title | if length > 24 then .[0:23] + "…" else . end)
     else "" end | clean | if . == "" then "#" + $m.n else . end) as $name
  | [$u, $m.repo, $name, ($p.state // "-"), ($p.draft // false | tostring),
     ($p.review // "-"), ($p.ci // "-"), (if $p.fetched then $now - $p.fetched else -1 end),
     (if $p.missing then "1" else "0" end),
     ($p.merge_sha // "" | if test("^[0-9a-f]{40}$") then . else "-" end)]
  | map(tostring) | join("\u001f")' "$reg" 2>/dev/null)
[ -n "$rows" ] || exit 0

link() {
  if [ "${STATUSLINE_PR_OSC8:-1}" = "0" ]; then printf '%s %s' "$2" "$GRAY$1$RESET"
  else printf '%s' "$E]8;;$1$E\\$2$E]8;;$E\\"; fi
}

out=""; stale_urls=(); unknown=0
while IFS=$'\x1f' read -r url repo name state draft review ci age missing merge_sha; do
  { [ "$age" -lt 0 ] || [ "$age" -ge "$TTL" ]; } && stale_urls+=("$url")
  marks=""
  if [ "$missing" = "1" ]; then marks="${GRAY}?${RESET}"
  elif [ "$state" = "-" ]; then marks="${GRAY}…${RESET}"; unknown=1
  elif [ "$state" = "MERGED" ]; then marks="${MAGENTA}◆${RESET}"
  elif [ "$state" = "CLOSED" ]; then marks="${GRAY}⊘${RESET}"
  else
    if [ "$draft" = "true" ]; then marks="${GRAY}✎${RESET}"
    else case "$review" in
      APPROVED)          marks="${GREEN}✓${RESET}" ;;
      CHANGES_REQUESTED) marks="${RED}✗${RESET}" ;;
      REVIEW_REQUIRED)   marks="${YELLOW}◌${RESET}" ;;
      *)                 marks="${GRAY}◌${RESET}" ;;
    esac; fi
    case "$ci" in
      SUCCESS)          marks+="${GREEN}●${RESET}" ;;
      FAILURE|ERROR)    marks+="${RED}●${RESET}" ;;
      PENDING|EXPECTED) marks+="${YELLOW}●${RESET}" ;;
    esac
  fi
  if [ "$state" = "MERGED" ] && [ "$merge_sha" != "-" ] && [[ "$ROLLOUT_REPOS" == *" $repo "* ]]; then
    marks+=" $(link "$ROLLOUT_URL$merge_sha" "🚀")"
  fi
  item=$(link "$url" "${GRAY}${repo}${RESET} ${WHITE}${name}${RESET}")
  out="${out:+$out${GRAY} · ${RESET}}${item} ${marks}"
done <<< "$rows"

# Flag a failing refresh (no auth, offline) so cached marks aren't trusted blindly.
err_at=$(printf '%s' "$cache" | jq -r '._meta.error_at // 0' 2>/dev/null)
[ "${err_at:-0}" -gt 0 ] && [ "$unknown" -eq 0 ] && out+=" ${GRAY}(stale)${RESET}"
[ "${err_at:-0}" -gt 0 ] && [ "$unknown" -eq 1 ] && out+=" ${GRAY}(gh unavailable)${RESET}"

if [ "${#stale_urls[@]}" -gt 0 ]; then
  nohup bash "$HERE/pr-refresh.sh" "${stale_urls[@]}" >/dev/null 2>&1 &
fi

printf '%s\n' "${GRAY}PRs${RESET} $out"
