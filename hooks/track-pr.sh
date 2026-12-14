#!/bin/bash
# PostToolUse(Bash): after `gh pr create`, track the new PR on this session's
# status line and ask the agent to give it a short label.

input=$(cat)
# Cheap prefilter: most Bash calls never mention it, so skip jq entirely.
case "$input" in *"gh pr create"*) ;; *) exit 0 ;; esac

cmd=$(printf '%s' "$input" | jq -r '.tool_input.command // ""')
# A real invocation, not a grep/printf whose quoted argument merely mentions it.
bare=$(printf '%s' "$cmd" | sed -E "s/'[^']*'//g; s/\"[^\"]*\"//g")
re='(^|[[:space:];&|(])gh[[:space:]]+pr[[:space:]]+create([[:space:];&|)]|$)'
[[ "$bare" =~ $re ]] || exit 0
session=$(printf '%s' "$input" | jq -r '.session_id // ""')
[ -n "$session" ] || exit 0
urls=$(printf '%s' "$input" | jq -r '.tool_response | if type=="object" then (.stdout // "") + "\n" + (.stderr // "") else tostring end' \
  | grep -oE 'https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[0-9]+' | awk '!seen[$0]++')
[ -n "$urls" ] || exit 0

TRACK="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/statusline/pr-track.sh"
added=()
for url in $urls; do
  bash "$TRACK" --session "$session" add "$url" >/dev/null 2>&1 && added+=("$url")
done
[ "${#added[@]}" -gt 0 ] || exit 0

msg="Now shown on Or's status line: ${added[*]}. Label each in Or's shorthand (see the pr-track skill): bash $TRACK label <url> <label>"
jq -n --arg m "$msg" '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: $m}}'
