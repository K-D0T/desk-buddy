#!/bin/bash
# Tells the Desk Buddy bridge which pose to show. Never blocks or fails Claude Code.
# Also passes along which chat it came from (the hook's session_id), so holding the
# buddy's puck can type into the chat you used last.
#
# Some words get a closer look at the hook's JSON:
#   work   -> "work:search", "work:edit" or "work:run" depending on the tool
#   party  -> only sent when a git push or PR merge just succeeded
#   oops   -> not sent when you interrupted the tool yourself
STATE="$1"; [ -z "$STATE" ] && exit 0
JSON=""
[ ! -t 0 ] && JSON="$(cat | tr -d '\n')"
field() { printf '%s' "$JSON" | sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" | head -1; }

case "$STATE" in
  work)
    case "$(field tool_name)" in
      Read|Grep|Glob|LS|WebFetch|WebSearch|NotebookRead|ToolSearch) STATE="work:search" ;;
      Edit|MultiEdit|Write|NotebookEdit) STATE="work:edit" ;;
      Bash|PowerShell|BashOutput) STATE="work:run" ;;
    esac ;;
  party)
    # The first "command" field is the tool input (the output comes later in the JSON).
    CMD="$(printf '%s' "$JSON" | sed -n 's/.*"tool_input"[[:space:]]*:[[:space:]]*{[[:space:]]*"command"[[:space:]]*:[[:space:]]*"\(\([^"\\]\|\\.\)*\)".*/\1/p' | head -1)"
    [ -z "$CMD" ] && CMD="$(printf '%s' "$JSON" | grep -o '"command"[[:space:]]*:[[:space:]]*"\([^"\\]\|\\.\)*"' | head -1)"
    printf '%s' "$CMD" | grep -Eq '(^|[^a-z])git( -C [^ ]+)? push|gh pr merge' || exit 0 ;;
  oops)
    printf '%s' "$JSON" | grep -Eq '"is_interrupt"[[:space:]]*:[[:space:]]*true' && exit 0 ;;
esac

SID="$(printf '%s' "$JSON" | sed -n 's/.*"session_id"[[:space:]]*:[[:space:]]*"\([A-Za-z0-9-]*\)".*/\1/p')"
# macOS: the app this chat runs in (Terminal, iTerm, VS Code, ...), so it can be brought back to the front.
APPID="${__CFBundleIdentifier:--}"
LINE="$STATE"; [ -n "$SID" ] && LINE="$STATE $SID $APPID"
{ printf '%s\n' "$LINE" > /dev/tcp/127.0.0.1/47321; } 2>/dev/null
exit 0
