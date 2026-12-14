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
# Merged/closed PRs barely change; refetch them hourly.
DONE_TTL=3600
# Merged PRs in these repos get a 🚀 button to the back-office rollout page for their merge commit.
ROLLOUT_REPOS=" cloud "
ROLLOUT_URL="https://backoffice.internal.island.io/utilities/cloud-rollout/visibility?commitHash="

E=$'\e'
RESET="$E[0m"; GRAY="$E[90m"; WHITE="$E[37m"

now=$(date +%s)
# Unreadable cache renders as unknown (…), which still kicks a refresh that rewrites it.
{ [ -s "$CACHE" ] && jq -e . "$CACHE" >/dev/null 2>&1; } || CACHE=/dev/null

# One row per tracked PR; fields in the order of the `read` below.
emoji_map="$HERE/code-owner-emojis.tsv"
[ -r "$emoji_map" ] || emoji_map=/dev/null
rows=$(jq -Rr --argjson now "$now" --slurpfile cache "$CACHE" --rawfile emo "$emoji_map" \
          --arg osc8 "${STATUSLINE_PR_OSC8:-1}" '
  ($cache[0] // {}) as $c
  | ($emo | split("\n") | map(select(startswith("#") | not) | split("\t") | select(length == 2)
      | {(.[0]): .[1]}) | add // {}) as $emoji
  | split("\t") | select(.[0] != "") | .[0] as $u | (.[1] // "") as $label
  | ($c[$u] // {}) as $p
  | ($u | capture("github\\.com/(?<org>[^/]+)/(?<repo>[^/]+)/pull/(?<n>[0-9]+)")) as $m
  | def clean: gsub("[[:cntrl:]]"; "");
    (if $label != "" then ($label | if length > 20 then .[0:19] + "…" else . end)
     elif ($p.title // "") != "" then ($p.title | if length > 24 then .[0:23] + "…" else . end)
     else "" end | clean | if . == "" then "#" + $m.n else . end) as $name
  | [$u, $m.repo, $name, ($p.state // "-"), ($p.draft // false | tostring),
     ($p.review // "-"), ($p.ci // "-"), (if $p.fetched then $now - $p.fetched else -1 end),
     (if $p.missing then "1" else "0" end),
     ($p.merge_sha // "" | if test("^[0-9a-f]{40}$") then . else "-" end),
     (if $p.ci_fail == null then "-" else "\($p.ci_fail)/\($p.ci_pending)" end),
     "\($p.threads_human // 0)/\($p.threads_bot // 0)",
     # Each owner: island emoji (or @short-name), linked to its GitHub team/user page.
     ([$p.owners[]? | clean | select(test("^(user:)?[A-Za-z0-9_.-]+$"))
       | (if startswith("user:") then ltrimstr("user:") else . end) as $id
       | (if startswith("user:") then "https://github.com/\($id)"
          else "https://github.com/orgs/\($m.org)/teams/\($id)" end) as $href
       | ($id | sub("^rnd-"; "") | sub("-island$"; "")) as $short
       | ($emoji[$id] // ("@" + $short))
       | if $osc8 == "0" then . else "\u001b]8;;\($href)\u001b\\\(.)\u001b]8;;\u001b\\" end]
      | if length > 3 then .[0:3] + ["+\(length - 3)"] else . end | join(" ") | if . == "" then "-" else . end)]
  | map(tostring) | join("\u001f")' "$reg" 2>/dev/null)
err_at=$(jq -r '._meta.error_at // 0' "$CACHE" 2>/dev/null)
[ -n "$rows" ] || exit 0

link() {
  if [ "${STATUSLINE_PR_OSC8:-1}" = "0" ]; then printf '%s %s' "$2" "$GRAY$1$RESET"
  else printf '%s' "$E]8;;$1$E\\$2$E]8;;$E\\"; fi
}

out=""; stale_urls=(); unknown=0
while IFS=$'\x1f' read -r url repo name state draft review ci age missing merge_sha ci_counts threads owners; do
  ttl=$TTL; case "$state" in MERGED|CLOSED) ttl=$DONE_TTL ;; esac
  { [ "$age" -lt 0 ] || [ "$age" -ge "$ttl" ]; } && stale_urls+=("$url")
  # Chip background = review state.
  chip=""; marks=""
  if [ "$missing" = "1" ]; then marks="${GRAY}?${RESET}"
  elif [ "$state" = "-" ]; then marks="${GRAY}…${RESET}"; unknown=1
  elif [ "$state" = "MERGED" ]; then chip="$E[45;97m"
  elif [ "$state" = "CLOSED" ]; then chip="$E[100;37;9m"
  elif [ "$draft" = "true" ]; then chip="$E[100;97m"; name="✎ $name"
  else case "$review" in
      APPROVED)          chip="$E[42;30m" ;;
      CHANGES_REQUESTED) chip="$E[41;97m" ;;
      REVIEW_REQUIRED)   chip="$E[43;30m" ;;
      *)                 chip="$E[46;30m" ;;
    esac
  fi
  # Extras sit inside the chip, so they use emoji that keep their color on any background.
  extras=""
  if [ "$state" = "OPEN" ]; then
    if [ "$ci_counts" != "-" ]; then
      # Required checks: 🔴<failed> and/or 🟡<pending>, 🟢 when all passed.
      ci_fail=${ci_counts%/*}; ci_pending=${ci_counts#*/}
      [ "$ci_fail" -gt 0 ] && extras="🔴$ci_fail"
      [ "$ci_pending" -gt 0 ] && extras+="${extras:+ }🟡$ci_pending"
      [ "$ci" = "SUCCESS" ] && extras="🟢"
    else
      case "$ci" in
        SUCCESS)          extras="🟢" ;;
        FAILURE|ERROR)    extras="🔴" ;;
        PENDING|EXPECTED) extras="🟡" ;;
      esac
    fi
    # Unresolved review threads: 💬 opened by people, 🤖 by bots.
    t_human=${threads%/*}; t_bot=${threads#*/}
    [ "$t_human" -gt 0 ] 2>/dev/null && extras+="${extras:+ }💬$t_human"
    [ "$t_bot" -gt 0 ] 2>/dev/null && extras+="${extras:+ }🤖$t_bot"
    [ "$draft" != "true" ] && [ "$review" != "APPROVED" ] && [ "$owners" != "-" ] && extras+="${extras:+ }${owners}"
  fi
  if [ "$state" = "MERGED" ] && [ "$merge_sha" != "-" ] && [[ "$ROLLOUT_REPOS" == *" $repo "* ]]; then
    extras+="${extras:+ }$(link "$ROLLOUT_URL$merge_sha" "🚀")"
  fi
  if [ -n "$chip" ]; then
    # The chip's SGR stays active across the links, so one background spans the whole item.
    item="$(link "$url" "${chip} ${repo} $E[1m${name}$E[22m")${extras:+ $extras} ${RESET}"
  else
    item="$(link "$url" "${GRAY}${repo}${RESET} ${WHITE}${name}${RESET}") ${marks}"
  fi
  out="${out:+$out  }${item}"
done <<< "$rows"

# Flag a failing refresh (no auth, offline) so cached marks aren't trusted blindly.
if [ "${err_at:-0}" -gt 0 ]; then
  if [ "$unknown" -eq 1 ]; then out+=" ${GRAY}(gh unavailable)${RESET}"; else out+=" ${GRAY}(stale)${RESET}"; fi
fi

if [ "${#stale_urls[@]}" -gt 0 ]; then
  nohup bash "$HERE/pr-refresh.sh" "${stale_urls[@]}" >/dev/null 2>&1 &
fi

printf '%s\n' "${GRAY}PRs${RESET} $out"
