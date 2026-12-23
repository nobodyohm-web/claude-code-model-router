#!/usr/bin/env bash
# Install or upgrade the Guided Model Router in ~/.claude without the plugin system.
#
#   ./install.sh [--locale en|fr] [--profile quality-first|balanced|max-savings] [--dry-run]
#
# Safe to run again. Your model is only changed when you pass --profile. Put your own settings in
# ~/.claude/router/config.json: this script never touches that file.
set -euo pipefail

CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RB="$CLAUDE_DIR/model-router"
LOCALE="en"; PROFILE=""; DRY=0
BEGIN="<!-- model-router:begin (managed by install.sh — do not edit inside) -->"
END="<!-- model-router:end -->"

while [ $# -gt 0 ]; do
  case "$1" in
    --locale)  LOCALE="${2:-}"; shift; [ $# -gt 0 ] && shift ;;
    --profile) PROFILE="${2:-}"; shift; [ $# -gt 0 ] && shift ;;
    --dry-run) DRY=1; shift ;;
    -h|--help) sed -n '2,7s/^# \{0,1\}//p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done

command -v jq >/dev/null 2>&1 || { echo "ERROR: jq is required (brew install jq, apt install jq, winget install jqlang.jq)." >&2; exit 1; }
STUB="$SRC/locales/stub.$LOCALE.md"
[ -r "$STUB" ] || { echo "ERROR: no policy for locale '$LOCALE'." >&2; exit 1; }
MODEL=""
if [ -n "$PROFILE" ]; then
  MODEL="$(jq -r --arg p "$PROFILE" '.profiles[$p].model // empty' "$SRC/config/router.config.json" | tr -d '\r')"
  [ -n "$MODEL" ] || { echo "ERROR: unknown profile '$PROFILE'." >&2; exit 1; }
fi
SETTINGS="$CLAUDE_DIR/settings.json"
if [ -s "$SETTINGS" ] && ! jq -e 'type == "object"' "$SETTINGS" >/dev/null 2>&1; then
  echo "ERROR: $SETTINGS is not valid JSON. Nothing was changed." >&2; exit 1
fi

echo "Installing the Guided Model Router in $CLAUDE_DIR"
if [ "$DRY" = 1 ]; then
  echo "  [dry run] scripts and config   -> $RB"
  echo "  [dry run] 7 agents, 2 skills   -> $CLAUDE_DIR/agents, $CLAUDE_DIR/skills"
  echo "  [dry run] policy ($LOCALE)          -> $CLAUDE_DIR/CLAUDE.md, between the model-router markers"
  echo "  [dry run] 2 hooks${MODEL:+, model $MODEL}      -> $SETTINGS (a .bak copy is kept)"
  exit 0
fi

mkdir -p "$RB/bin" "$RB/config" "$CLAUDE_DIR/agents" "$CLAUDE_DIR/skills/model-router" "$CLAUDE_DIR/skills/router-stats" "$CLAUDE_DIR/router"
if [ -f "$RB/config/router.config.json" ] && ! cmp -s "$SRC/config/router.config.json" "$RB/config/router.config.json"; then
  cp "$RB/config/router.config.json" "$RB/config/router.config.json.bak"
  echo "  previous config kept: $RB/config/router.config.json.bak"
fi
rm -f "$RB/bin/log-dispatch.sh"   # version 2
cp "$SRC"/bin/* "$RB/bin/"; chmod +x "$RB"/bin/*.sh
cp "$SRC"/config/*.json "$RB/config/"
cp "$SRC"/agents/*.md "$CLAUDE_DIR/agents/"
cp "$SRC/skills/model-router/SKILL.md" "$CLAUDE_DIR/skills/model-router/SKILL.md"
RB="$RB" awk '{ while (i = index($0, "${CLAUDE_PLUGIN_ROOT}")) $0 = substr($0, 1, i - 1) ENVIRON["RB"] substr($0, i + 21); print }' \
  "$SRC/skills/router-stats/SKILL.md" > "$CLAUDE_DIR/skills/router-stats/SKILL.md"
echo "  scripts, config, agents and skills installed"

# Policy: replace our block if it is there, otherwise add it at the end.
MD="$CLAUDE_DIR/CLAUDE.md"; touch "$MD"; tmp="$(mktemp)"
awk 'index($0, "<!-- model-router:begin") { skip = 1 } !skip { print } index($0, "<!-- model-router:end") { skip = 0 }' "$MD" \
  | awk '{ line[NR] = $0 } NF { last = NR } END { for (i = 1; i <= last; i++) print line[i] }' > "$tmp"
{ [ -s "$tmp" ] && echo; echo "$BEGIN"; cat "$STUB"; echo "$END"; } >> "$tmp"
cat "$tmp" > "$MD"; rm -f "$tmp"
echo "  policy written to CLAUDE.md ($LOCALE)"

# Settings: our hooks are replaced, everything else stays. Version 2 pinned Haiku 4.5, which cost
# ten times more than the current Haiku: that exact value is removed.
tmp="$(mktemp)"; base="$SETTINGS"
if [ -s "$SETTINGS" ]; then cp "$SETTINGS" "$SETTINGS.bak"; else base="$tmp.base"; echo '{}' > "$base"; fi
ROUTER_BIN="$RB/bin" ROUTER_MODEL="$MODEL" jq '
  def clean: map(select((.hooks // []) | any(.[]; (.command // "") | test("model-router/bin/(classify|log-dispatch|log-run)\\.sh")) | not));
  .hooks = (.hooks // {} | with_entries(.value |= clean) | with_entries(select(.value != [])))
  | .hooks.UserPromptSubmit += [{hooks: [{type: "command", command: ("\"" + env.ROUTER_BIN + "/classify.sh\""), timeout: 10}]}]
  | .hooks.SubagentStop += [{hooks: [{type: "command", command: ("\"" + env.ROUTER_BIN + "/log-run.sh\""), timeout: 20}]}]
  | (if env.ROUTER_MODEL != "" then .model = env.ROUTER_MODEL else . end)
  | (if .env.ANTHROPIC_DEFAULT_HAIKU_MODEL? == "claude-haiku-4-5" then del(.env.ANTHROPIC_DEFAULT_HAIKU_MODEL) | (if .env == {} then del(.env) else . end) else . end)
' "$base" > "$tmp"
cat "$tmp" > "$SETTINGS"; rm -f "$tmp" "$tmp.base"
echo "  hooks added to settings.json"
pinned="$(jq -r '.env.ANTHROPIC_DEFAULT_HAIKU_MODEL? // empty' "$SETTINGS" | tr -d '\r')"
[ -z "$pinned" ] || echo "  note: your settings pin Haiku to $pinned; remove ANTHROPIC_DEFAULT_HAIKU_MODEL to follow the current Haiku"

echo "Done. Restart Claude Code."
echo "Check: \"$RB/bin/classify.sh\" --prompt 'where is the config loaded'   (prints: search)"
