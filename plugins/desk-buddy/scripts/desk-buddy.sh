#!/bin/bash
# Tells the Desk Buddy bridge which pose to show. Never blocks or fails Claude Code.
# Also passes along which chat it came from (the hook's session_id), so holding the
# buddy's puck can type into the chat you used last.
STATE="$1"; [ -z "$STATE" ] && exit 0
SID=""
if [ ! -t 0 ]; then
  SID="$(cat | tr -d '\n' | sed -n 's/.*"session_id"[[:space:]]*:[[:space:]]*"\([A-Za-z0-9-]*\)".*/\1/p')"
fi
# macOS: the app this chat runs in (Terminal, iTerm, VS Code, ...), so it can be brought back to the front.
APPID="${__CFBundleIdentifier:--}"
LINE="$STATE"; [ -n "$SID" ] && LINE="$STATE $SID $APPID"
{ printf '%s\n' "$LINE" > /dev/tcp/127.0.0.1/47321; } 2>/dev/null
exit 0
