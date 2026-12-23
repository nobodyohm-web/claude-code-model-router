#!/usr/bin/env bash
# Remove a manual (./install.sh) install of the Guided Model Router.
#
#   ./uninstall.sh [--dry-run]
#
# Your settings, your other hooks, your CLAUDE.md and the router's data (~/.claude/router) stay.
set -euo pipefail

CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
RB="$CLAUDE_DIR/model-router"; SETTINGS="$CLAUDE_DIR/settings.json"; MD="$CLAUDE_DIR/CLAUDE.md"
DRY=0
case "${1:-}" in
  "") ;;
  --dry-run) DRY=1 ;;
  -h|--help) sed -n '2,6s/^# \{0,1\}//p' "$0"; exit 0 ;;
  *) echo "unknown option: $1" >&2; exit 2 ;;
esac

echo "Removing the Guided Model Router from $CLAUDE_DIR"
if [ "$DRY" = 1 ]; then
  echo "  [dry run] $RB, 7 agents, 2 skills, the CLAUDE.md block and the hooks would be removed"; exit 0
fi

if [ -s "$SETTINGS" ]; then
  command -v jq >/dev/null 2>&1 || { echo "ERROR: jq is required to remove the hooks. Nothing was changed." >&2; exit 1; }
  tmp="$(mktemp)"
  jq 'if .hooks then .hooks |= (with_entries(.value |= map(select((.hooks // [])
        | any(.[]; (.command // "") | test("model-router/bin/(classify|log-dispatch|log-run)\\.sh")) | not))) | with_entries(select(.value != [])))
        | (if .hooks == {} then del(.hooks) else . end) else . end' "$SETTINGS" > "$tmp"
  cp "$SETTINGS" "$SETTINGS.bak"; cat "$tmp" > "$SETTINGS"; rm -f "$tmp"
  echo "  hooks removed from settings.json (copy: settings.json.bak)"
fi
rm -rf "$RB" "$CLAUDE_DIR/skills/model-router" "$CLAUDE_DIR/skills/router-stats"
for a in Explore quick-haiku worker-sonnet worker-sonnet-high deep-opus deep-opus-medium deep-fable; do rm -f "$CLAUDE_DIR/agents/$a.md"; done
echo "  scripts, agents and skills removed"
if [ -f "$MD" ] && grep -qF "<!-- model-router:begin" "$MD"; then
  cp "$MD" "$MD.bak"
  awk 'index($0, "<!-- model-router:begin") { skip = 1 } !skip { print } index($0, "<!-- model-router:end") { skip = 0 }' "$MD.bak" \
    | awk '{ line[NR] = $0 } NF { last = NR } END { for (i = 1; i <= last; i++) print line[i] }' > "$MD"
  echo "  policy removed from CLAUDE.md (copy: CLAUDE.md.bak)"
fi
echo "Done. Restart Claude Code. Usage data is still in $CLAUDE_DIR/router: delete it if you want."
