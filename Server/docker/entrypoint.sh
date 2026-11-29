#!/bin/sh
# Start im Container: Home für die Logins von Claude Code und Codex im Volume anlegen (übersteht Updates des Images).
set -e
mkdir -p "$HOME"
chmod 700 "$HOME" 2>/dev/null || true
exec "$@"
