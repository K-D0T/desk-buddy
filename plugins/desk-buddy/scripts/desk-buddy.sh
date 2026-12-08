#!/bin/bash
# Tells the Desk Buddy bridge which pose to show. Never blocks or fails Claude Code.
STATE="$1"; [ -z "$STATE" ] && exit 0
{ printf '%s\n' "$STATE" > /dev/tcp/127.0.0.1/47321; } 2>/dev/null
exit 0
