#!/bin/bash
# SessionStart: make sure the Desk Buddy bridge is running (it outlives the session).
HERE="$(cd "$(dirname "$0")" && pwd)"
STATE_DIR="$HOME/.claude/desk-buddy"

running() { { : > /dev/tcp/127.0.0.1/47321; } 2>/dev/null; }
# The hook's JSON names this chat; pass it on so the bridge knows the chat right away.
INPUT=""; [ ! -t 0 ] && INPUT="$(cat)"
wake() { printf '%s' "$INPUT" | "$HERE/desk-buddy.sh" idle; }

if running; then
  # A bridge from an older plugin version keeps running after an update: replace it.
  if [ "$(cat "$STATE_DIR/bridge.where" 2>/dev/null)" != "$HERE" ] && [ "$(uname -s)" = Darwin ]; then
    pkill -f "desk-buddy.*/scripts/bridge.py" 2>/dev/null
    for _ in 1 2 3 4 5 6 7 8 9 10; do running || break; sleep 0.3; done
  elif [ "$(cat "$STATE_DIR/bridge.where" 2>/dev/null)" != "$(cygpath -m "$HERE" 2>/dev/null)" ] && \
       case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) true;; *) false;; esac; then
    powershell.exe -NoProfile -Command \
      "Get-CimInstance Win32_Process -Filter \"Name='powershell.exe'\" | Where-Object { \$_.CommandLine -like '*desk-buddy*bridge.ps1*' } | ForEach-Object { Stop-Process -Id \$_.ProcessId -Force }" \
      </dev/null >/dev/null 2>&1
    for _ in 1 2 3 4 5 6 7 8 9 10; do running || break; sleep 0.3; done
  fi
  if running; then wake; exit 0; fi   # already running: wake the pet
fi

case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*)                                  # Windows (Git Bash): PowerShell bridge
    PS1="$(cygpath -w "$HERE/bridge.ps1")"
    powershell.exe -NoProfile -ExecutionPolicy Bypass -Command \
      "Start-Process powershell.exe -WindowStyle Hidden -ArgumentList '-NoProfile','-STA','-ExecutionPolicy','Bypass','-File','\"$PS1\"'" \
      </dev/null >/dev/null 2>&1
    ;;
  Darwin)                                                # macOS: Python bridge
    if ! /usr/bin/python3 -c "import termios" >/dev/null 2>&1; then
      echo '{"systemMessage": "Desk Buddy needs Python 3. Run: xcode-select --install, then restart Claude Code."}'
      exit 0
    fi
    /usr/bin/python3 "$HERE/bridge.py" --daemon </dev/null >/dev/null 2>&1
    for _ in 1 2 3 4 5 6 7 8 9 10; do running && break; sleep 0.3; done
    wake
    ;;
  *)                                                     # Linux: Python bridge if available
    command -v python3 >/dev/null && python3 "$HERE/bridge.py" --daemon </dev/null >/dev/null 2>&1
    ;;
esac
exit 0
