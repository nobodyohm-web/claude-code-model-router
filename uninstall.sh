#!/usr/bin/env bash
# Remove a manual (./install.sh) install of the Guided Model Router from ~/.claude.
# Leaves your own settings/hooks/CLAUDE.md content intact — only router-managed pieces go.
#
#   ./uninstall.sh [--dry-run]
#
set -euo pipefail

CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
DRY=0
[ "${1:-}" = "--dry-run" ] && DRY=1
[ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ] && { grep -E '^#( |$)' "$0" | sed 's/^# \{0,1\}//'; exit 0; } || true

RB="$CLAUDE_DIR/model-router"
SETTINGS="$CLAUDE_DIR/settings.json"
CLAUDE_MD="$CLAUDE_DIR/CLAUDE.md"
BEGIN="<!-- model-router:begin"     # match by prefix (the full line has a trailing note)
END="<!-- model-router:end -->"

say() { printf '  %s\n' "$*"; }
run() { if [ "$DRY" = 1 ]; then printf '  [dry-run] %s\n' "$*"; else eval "$*"; fi; }

echo "Uninstalling Guided Model Router from $CLAUDE_DIR"
[ "$DRY" = 1 ] && echo "  (dry run — no changes)"

# 1. scripts + config + ledger dir
run "rm -rf '$RB'"
say "removed $RB (bin, config)"

# 2. agents (only the five we ship) + our skills
for a in Explore quick-haiku worker-sonnet deep-opus deep-fable; do
  run "rm -f '$CLAUDE_DIR/agents/$a.md'"
done
run "rm -rf '$CLAUDE_DIR/skills/model-router' '$CLAUDE_DIR/skills/router-stats'"
say "removed 5 tier agents + model-router/router-stats skills"

# 3. strip the sentinel-wrapped stub from CLAUDE.md (leaves everything else)
if [ -f "$CLAUDE_MD" ] && grep -qF "$BEGIN" "$CLAUDE_MD" 2>/dev/null; then
  if [ "$DRY" = 1 ]; then
    say "[dry-run] would remove the model-router stub block from CLAUDE.md"
  else
    cp "$CLAUDE_MD" "$CLAUDE_MD.bak"
    awk -v b="$BEGIN" -v e="$END" '
      index($0,b){skip=1}
      skip==0{print}
      index($0,e){skip=0}
    ' "$CLAUDE_MD.bak" | awk 'NF||p{print} {p=NF}' > "$CLAUDE_MD"
    say "removed stub block from CLAUDE.md (backup: $CLAUDE_MD.bak)"
  fi
else
  say "no router stub found in CLAUDE.md"
fi

# 4. remove our hooks from settings.json (matched by our script paths), keep everything else
if [ -f "$SETTINGS" ] && command -v jq >/dev/null 2>&1; then
  if [ "$DRY" = 1 ]; then
    say "[dry-run] would strip router hooks (classify.sh/log-dispatch.sh) from settings.json"
  else
    cp "$SETTINGS" "$SETTINGS.bak"
    tmp="$(mktemp)"
    jq --arg rb "$RB" '
      def strip: map(select(((.hooks // []) | any(.[]; (.command // "") | startswith($rb))) | not));
      if .hooks then
        .hooks.UserPromptSubmit = ((.hooks.UserPromptSubmit // []) | strip)
        | .hooks.PreToolUse    = ((.hooks.PreToolUse // []) | strip)
        | (if (.hooks.UserPromptSubmit|length)==0 then del(.hooks.UserPromptSubmit) else . end)
        | (if (.hooks.PreToolUse|length)==0 then del(.hooks.PreToolUse) else . end)
        | (if (.hooks|length)==0 then del(.hooks) else . end)
      else . end
    ' "$SETTINGS.bak" > "$tmp" && mv "$tmp" "$SETTINGS"
    say "stripped router hooks from settings.json (backup: $SETTINGS.bak)"
    say "note: model/effortLevel/env keys were left as-is — edit settings.json if you want them gone."
  fi
fi

echo "Done. Restart Claude Code."
