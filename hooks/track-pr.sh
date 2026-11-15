#!/bin/bash
# PostToolUse(Bash): after `gh pr create`, track the new PR on this session's
# status line and ask the agent to give it a short label.

input=$(cat)
case "$input" in *"gh pr create"*) ;; *) exit 0 ;; esac

cmd=$(printf '%s' "$input" | jq -r '.tool_input.command // ""')
case "$cmd" in *"gh pr create"*) ;; *) exit 0 ;; esac
session=$(printf '%s' "$input" | jq -r '.session_id // ""')
url=$(printf '%s' "$input" | jq -r '.tool_response | if type=="object" then (.stdout // "") + "\n" + (.stderr // "") else tostring end' \
  | grep -oE 'https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[0-9]+' | tail -1)
[ -n "$session" ] && [ -n "$url" ] || exit 0

TRACK="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/statusline/pr-track.sh"
bash "$TRACK" --session "$session" add "$url" >/dev/null 2>&1 || exit 0

msg="PR $url is now shown on Or's status line. Give it a short label in Or's shorthand (e.g. \"5a\", \"GCP-Hostnames\") — the ticket/feature nickname, not the full title: bash ~/.claude/statusline/pr-track.sh label $url <label>"
jq -n --arg m "$msg" '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: $m}}'
