# shellcheck shell=bash
# lib.sh: shared by every router script. Source it, do not run it.
#
# Two rules keep the scripts portable (macOS, Linux, Git Bash on Windows):
#   * jq output always goes through `jqr`, which drops the CR that jq.exe appends to each line.
#   * prompts and JSON reach jq on stdin, never as arguments: Git Bash rewrites arguments that
#     look like paths ("/health" would become "C:/Program Files/Git/health").

ROUTER_ROOT="${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
ROUTER_HOME="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/router"
ROUTER_CONFIG="$ROUTER_ROOT/config/router.config.json"
# Your own settings. They are merged over the shipped file and survive every update.
ROUTER_USER_CONFIG="${MODEL_ROUTER_CONFIG:-$ROUTER_HOME/config.json}"

have() { command -v "$1" >/dev/null 2>&1; }

jqr() ( set -o pipefail; jq "$@" | tr -d '\r' )

# Print the shipped config, then the user's (or {} when it is missing or not valid JSON).
router_configs() {
  cat "$ROUTER_CONFIG"
  if [ -r "$ROUTER_USER_CONFIG" ] && jq -e 'type == "object"' "$ROUTER_USER_CONFIG" >/dev/null 2>&1; then
    cat "$ROUTER_USER_CONFIG"
  else
    echo '{}'
  fi
}

# Append one line to a file in the router's data folder.
router_append() {
  mkdir -p "$ROUTER_HOME" 2>/dev/null && printf '%s\n' "$2" >> "$ROUTER_HOME/$1" 2>/dev/null
}
