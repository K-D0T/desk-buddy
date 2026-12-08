#!/bin/bash
# SessionStart: make sure the Desk Buddy bridge is running (it outlives the session).
HERE="$(cd "$(dirname "$0")" && pwd)"
if { : > /dev/tcp/127.0.0.1/47321; } 2>/dev/null; then
  "$HERE/desk-buddy.sh" idle; exit 0                     # already running: wake the pet
fi
if ! /usr/bin/python3 -c "import termios" >/dev/null 2>&1; then
  echo '{"systemMessage": "Desk Buddy needs Python 3. Run: xcode-select --install, then restart Claude Code."}'
  exit 0
fi
/usr/bin/python3 "$HERE/bridge.py" --daemon </dev/null >/dev/null 2>&1
exit 0
