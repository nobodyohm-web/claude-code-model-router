#!/usr/bin/env bash
# Install the Claude Code model router into ~/.claude (idempotent, non-destructive).
set -euo pipefail

CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "Installing model router -> $CLAUDE_DIR"
mkdir -p "$CLAUDE_DIR/agents" "$CLAUDE_DIR/skills/model-router"

# 1. Tiered subagents
cp "$SRC"/agents/*.md "$CLAUDE_DIR/agents/"
echo "  agents  -> $CLAUDE_DIR/agents/ (5 tiers)"

# 2. Routing-policy skill (lazy-loaded)
cp "$SRC"/skills/model-router/*.md "$CLAUDE_DIR/skills/model-router/"
echo "  skill   -> $CLAUDE_DIR/skills/model-router/"

# 3. Always-loaded triage stub (appended once)
touch "$CLAUDE_DIR/CLAUDE.md"
if grep -q "Routeur modèles & effort" "$CLAUDE_DIR/CLAUDE.md"; then
  echo "  CLAUDE.md stub already present, skipping"
else
  printf '\n' >> "$CLAUDE_DIR/CLAUDE.md"
  cat "$SRC/claude-md-snippet.md" >> "$CLAUDE_DIR/CLAUDE.md"
  echo "  CLAUDE.md stub appended"
fi

# 4. settings.json keys (deep-merged, with backup)
SETTINGS="$CLAUDE_DIR/settings.json"
if [ -f "$SETTINGS" ]; then
  cp "$SETTINGS" "$SETTINGS.bak"
  tmp="$(mktemp)"
  # recursive merge: snippet keys win, existing env vars are preserved
  jq -s '.[0] * .[1]' "$SETTINGS" "$SRC/settings.snippet.json" > "$tmp" && mv "$tmp" "$SETTINGS"
  echo "  settings.json merged (backup: $SETTINGS.bak)"
else
  cp "$SRC/settings.snippet.json" "$SETTINGS"
  echo "  settings.json created"
fi

echo "Done. Restart Claude Code so the agents, skill and settings load."
