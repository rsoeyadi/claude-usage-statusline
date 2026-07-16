#!/bin/bash
# Installs the Claude usage status line into ~/.claude and registers it
# in settings.json (existing settings are preserved; a .bak copy is made).
set -euo pipefail

command -v jq >/dev/null 2>&1 || { echo "jq is required: brew install jq"; exit 1; }

mkdir -p "$HOME/.claude"
cp "$(cd "$(dirname "$0")" && pwd)/statusline-usage.sh" "$HOME/.claude/statusline-usage.sh"
chmod +x "$HOME/.claude/statusline-usage.sh"

SETTINGS="$HOME/.claude/settings.json"
[ -f "$SETTINGS" ] || echo '{}' > "$SETTINGS"
cp "$SETTINGS" "$SETTINGS.bak"
jq '. + {statusLine: {type: "command", command: "~/.claude/statusline-usage.sh", refreshInterval: 60}}' \
  "$SETTINGS" > "$SETTINGS.tmp" && mv "$SETTINGS.tmp" "$SETTINGS"

echo "Installed. Start a new Claude Code session to see the status line."
