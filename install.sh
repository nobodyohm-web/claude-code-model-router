#!/usr/bin/env bash
# Install the Guided Model Router into ~/.claude WITHOUT using the plugin system
# (the plugin path is `/plugin marketplace add nobodyohm-web/claude-code-model-router`).
# This manual installer is for users who prefer plain config. Idempotent & non-destructive.
#
#   ./install.sh [--locale en|fr] [--dry-run]
#
set -euo pipefail

CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOCALE="en"
DRY=0
BEGIN="<!-- model-router:begin (managed by install.sh — do not edit inside) -->"
END="<!-- model-router:end -->"

while [ $# -gt 0 ]; do
  case "$1" in
    --locale) LOCALE="${2:-en}"; shift 2 ;;
    --dry-run) DRY=1; shift ;;
    -h|--help) grep -E '^#( |$)' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

RB="$CLAUDE_DIR/model-router"   # where bin/ and config/ land in manual mode
STUB="$SRC/locales/stub.$LOCALE.md"

say() { printf '  %s\n' "$*"; }
run() { if [ "$DRY" = 1 ]; then printf '  [dry-run] %s\n' "$*"; else eval "$*"; fi; }

echo "Installing Guided Model Router -> $CLAUDE_DIR  (locale: $LOCALE)${DRY:+}"
[ "$DRY" = 1 ] && echo "  (dry run — no changes will be written)"

# --- dependency checks -----------------------------------------------------------------------
if ! command -v jq >/dev/null 2>&1; then
  echo "ERROR: jq is required (used by the router scripts and this installer)." >&2
  echo "       Install jq (e.g. 'brew install jq' or 'apt install jq') and re-run." >&2
  exit 1
fi
if ! command -v curl >/dev/null 2>&1; then
  say "note: curl not found — the optional Haiku classifier fallback will be disabled (heuristics still work)."
fi
[ -r "$STUB" ] || { echo "ERROR: locale stub not found: $STUB" >&2; exit 1; }

# --- 1. bin/ + config/ -----------------------------------------------------------------------
run "mkdir -p '$RB/bin' '$RB/config' '$CLAUDE_DIR/agents' '$CLAUDE_DIR/skills/model-router' '$CLAUDE_DIR/skills/router-stats' '$CLAUDE_DIR/router'"
run "cp '$SRC'/bin/*.sh '$RB/bin/'"
run "chmod +x '$RB/bin/'*.sh"
run "cp '$SRC'/config/*.json '$RB/config/'"
say "scripts -> $RB/bin/ ; config -> $RB/config/"

# --- 2. agents + skills ----------------------------------------------------------------------
run "cp '$SRC'/agents/*.md '$CLAUDE_DIR/agents/'"
run "cp '$SRC'/skills/model-router/*.md '$CLAUDE_DIR/skills/model-router/'"
if [ -f "$SRC/skills/router-stats/SKILL.md" ]; then
  run "cp '$SRC/skills/router-stats/SKILL.md' '$CLAUDE_DIR/skills/router-stats/'"
fi
say "agents (5 tiers) + skills (model-router, router-stats) installed"

# --- 3. always-loaded stub (append once, wrapped in sentinels for clean uninstall) -----------
run "touch '$CLAUDE_DIR/CLAUDE.md'"
if [ "$DRY" = 0 ] && grep -qF "$BEGIN" "$CLAUDE_DIR/CLAUDE.md" 2>/dev/null; then
  say "CLAUDE.md stub already present, skipping"
else
  if [ "$DRY" = 1 ]; then
    say "[dry-run] would append the $LOCALE stub (wrapped in model-router sentinels) to CLAUDE.md"
  else
    { printf '\n%s\n' "$BEGIN"; cat "$STUB"; printf '\n%s\n' "$END"; } >> "$CLAUDE_DIR/CLAUDE.md"
    say "CLAUDE.md stub appended ($LOCALE)"
  fi
fi

# --- 4. settings.json: model/effort/env + hooks (idempotent deep merge) -----------------------
SETTINGS="$CLAUDE_DIR/settings.json"
CLASSIFY="$RB/bin/classify.sh"
LOGD="$RB/bin/log-dispatch.sh"

# Build the settings we want to ensure are present. Hooks are appended only if an entry with the
# same command doesn't already exist, so re-running never duplicates and never clobbers user hooks.
MERGE_PROGRAM='
  ($base * $snip)                                        # model/effort/env (snippet wins)
  | .hooks = (.hooks // {})
  | .hooks.UserPromptSubmit = ((.hooks.UserPromptSubmit // []) as $arr
      | if ($arr | any(.[]; (.hooks // []) | any(.[]; .command==$classify))) then $arr
        else $arr + [ {hooks:[{type:"command",command:$classify}]} ] end)
  | .hooks.PreToolUse = ((.hooks.PreToolUse // []) as $arr
      | if ($arr | any(.[]; (.hooks // []) | any(.[]; .command==$logd))) then $arr
        else $arr + [ {matcher:"Task",hooks:[{type:"command",command:$logd}]} ] end)
'

if [ "$DRY" = 1 ]; then
  say "[dry-run] would merge model/effort/env + hooks into $SETTINGS (classify: $CLASSIFY)"
else
  basefile="$(mktemp)"
  if [ -f "$SETTINGS" ]; then cp "$SETTINGS" "$SETTINGS.bak"; cp "$SETTINGS" "$basefile"; else echo '{}' > "$basefile"; fi
  tmp="$(mktemp)"
  jq -n \
    --slurpfile b "$basefile" \
    --slurpfile s "$SRC/settings.snippet.json" \
    --arg classify "$CLASSIFY" --arg logd "$LOGD" \
    "(\$b[0]) as \$base | (\$s[0]) as \$snip | $MERGE_PROGRAM" > "$tmp"
  mv "$tmp" "$SETTINGS"
  rm -f "$basefile"
  say "settings.json merged (model/effort/env + hooks)"
  [ -f "$SETTINGS.bak" ] && say "backup: $SETTINGS.bak"
fi

echo "Done. Restart Claude Code so the agents, skills, stub, and hooks load."
echo "Verify with:  $RB/bin/classify.sh --prompt 'where is the config loaded'   (should print: search)"
