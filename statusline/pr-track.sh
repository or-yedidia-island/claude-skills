#!/bin/bash
# Manage the PRs a Claude session shows on its status line (see usage below).
# Registry: one TSV per session (url<TAB>label) under PR_STATE_DIR/sessions.

usage() {
  cat <<'EOF'
pr-track — PRs shown on this Claude session's status line

  pr-track.sh [--session ID] add   <url|owner/repo#N> [label...]
  pr-track.sh [--session ID] label <ref> <label...>
  pr-track.sh [--session ID] rm    <ref>
  pr-track.sh [--session ID] ls
  pr-track.sh [--session ID] clear

<ref> = full URL, owner/repo#N, repo#N, #N / N, or the current label.
Session defaults to $CLAUDE_CODE_SESSION_ID (set by Claude Code in Bash).
EOF
}

PR_STATE_DIR="${PR_STATE_DIR:-$HOME/.claude/statusline-state/prs}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

die() { echo "pr-track: $*" >&2; exit 1; }

session="${CLAUDE_CODE_SESSION_ID:-}"
if [ "$1" = "--session" ]; then session="$2"; shift 2; fi
[ -n "$session" ] || die "no session id (pass --session or run inside Claude Code)"
case "$session" in */*|.*) die "bad session id: $session" ;; esac

cmd="$1"; shift
reg="$PR_STATE_DIR/sessions/$session.tsv"
mkdir -p "$PR_STATE_DIR/sessions" || die "cannot create $PR_STATE_DIR/sessions"
touch "$reg"

# owner/repo#N or a github PR URL (any /files, /checks... suffix) -> canonical URL
normalize() {
  local r="$1"
  if [[ "$r" =~ ^https?://github\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)/pull/([0-9]+) ]]; then
    echo "https://github.com/${BASH_REMATCH[1]}/${BASH_REMATCH[2]}/pull/${BASH_REMATCH[3]}"
  elif [[ "$r" =~ ^([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)#([0-9]+)$ ]]; then
    echo "https://github.com/${BASH_REMATCH[1]}/${BASH_REMATCH[2]}/pull/${BASH_REMATCH[3]}"
  fi
}

# Resolve a ref against the registry; prints the matching URL (must be unique).
resolve() {
  local r="$1" url hits
  url=$(normalize "$r")
  if [ -n "$url" ]; then grep -q -F "$url	" "$reg" && echo "$url"; return; fi
  hits=$(awk -F'\t' -v r="$r" '
    { n=$1; sub(/.*\/pull\//,"",n); repo=$1; sub(/\/pull\/.*/,"",repo); sub(/.*\//,"",repo) }
    $2==r || ("#"n)==r || n==r || (repo"#"n)==r { print $1 }' "$reg")
  [ "$(printf '%s\n' "$hits" | grep -c .)" -eq 1 ] && echo "$hits"
}

# Rewrite the registry atomically via a filter on stdin->stdout.
rewrite() { local tmp="$reg.tmp.$$"; "$@" < "$reg" > "$tmp" && mv -f "$tmp" "$reg"; }

set_label() { rewrite awk -F'\t' -v OFS='\t' -v u="$1" -v l="$2" '$1==u{$2=l}1'; }

kick_refresh() { nohup bash "$HERE/pr-refresh.sh" --force $(cut -f1 "$reg") >/dev/null 2>&1 & }

case "$cmd" in
  add)
    url=$(normalize "$1")
    [ -n "$url" ] || die "not a PR URL or owner/repo#N: $1"
    shift; label="$*"; label="${label//	/ }"
    if grep -q -F "$url	" "$reg"; then
      [ -n "$label" ] && set_label "$url" "$label"
    else
      printf '%s\t%s\n' "$url" "$label" >> "$reg"
    fi
    kick_refresh
    echo "tracking $url${label:+ as \"$label\"}"
    ;;
  label)
    url=$(resolve "$1"); [ -n "$url" ] || die "no unique tracked PR matches: $1"
    shift; label="$*"; label="${label//	/ }"
    set_label "$url" "$label"
    echo "labeled $url \"$label\""
    ;;
  rm)
    url=$(resolve "$1"); [ -n "$url" ] || die "no unique tracked PR matches: $1"
    rewrite awk -F'\t' -v u="$url" '$1!=u'
    echo "untracked $url"
    ;;
  ls)
    awk -F'\t' '{ printf "%s\t%s\n", $1, ($2=="" ? "(no label)" : $2) }' "$reg"
    ;;
  clear)
    : > "$reg"; echo "cleared"
    ;;
  *)
    usage; exit 1
    ;;
esac
