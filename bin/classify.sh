#!/usr/bin/env bash
# classify.sh: the active core of the Guided Model Router.
#
#   Hook mode (default): reads a UserPromptSubmit JSON on stdin and prints a one-line routing hint.
#   CLI mode:            classify.sh --prompt "text" [--explain] prints the tier, or "ambiguous".
#
# FAIL-OPEN: an error, a missing jq, a disabled classifier or an ambiguous prompt gives no hint
# and exit 0. A wrong hint is worse than none, and the router must never block a turn.
set -u
# shellcheck source=bin/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

MODE="hook"; EXPLAIN=0; PROMPT=""
while [ $# -gt 0 ]; do
  case "$1" in
    --prompt)  MODE="cli"; PROMPT="${2:-}"; shift; [ $# -gt 0 ] && shift ;;
    --explain) EXPLAIN=1; shift ;;
    *) shift ;;
  esac
done

abstain() { [ "$MODE" = "cli" ] && echo "ambiguous"; exit 0; }

have jq || abstain

if [ "$MODE" = "cli" ]; then HOOK="$(printf '%s' "$PROMPT" | jqr -Rs '{prompt: .}')"; else HOOK="$(cat 2>/dev/null)"; fi

# Agents installed by the plugin are namespaced; a manual install uses their bare name.
PREFIX=""; [ -n "${CLAUDE_PLUGIN_ROOT:-}" ] && PREFIX="model-router:"

decide() {
  { router_configs; cat "$ROUTER_ROOT/config/rules.json" "$ROUTER_ROOT/config/model.json"; printf '%s' "$HOOK"; } \
    | jqr -nr -L "$ROUTER_ROOT/bin" --arg forced "$1" --arg prefix "$PREFIX" -f "$ROUTER_ROOT/bin/classify.jq" 2>/dev/null
}

# Optional, off by default: one small Haiku call decides an ambiguous prompt. This sends the
# prompt to the API with your key, and is capped at 6 seconds.
ask_haiku() {
  printf '%s' "$HOOK" | jqr -c --arg m "$1" '{
      model: $m, max_tokens: 400, output_config: {effort: "low"},
      system: "You route tasks. Reply with exactly one word: search, mechanical, standard, hard or complex. search = finding code or answers. mechanical = trivial, fully specified edit. standard = normal feature or tests. hard = subtle debugging, performance, architecture. complex = novel, ambiguous, open-ended.",
      messages: [{role: "user", content: .prompt}] }' 2>/dev/null \
    | curl -sS --max-time 6 https://api.anthropic.com/v1/messages -H "x-api-key: ${ANTHROPIC_API_KEY}" \
        -H "anthropic-version: 2023-06-01" -H "content-type: application/json" --data-binary @- 2>/dev/null \
    | jqr -r '[.content[]? | select(.type == "text") | .text] | join(" ")' 2>/dev/null \
    | tr '[:upper:]' '[:lower:]' | grep -oE 'search|mechanical|standard|hard|complex' | head -n 1
}

read_decision() { { IFS= read -r LOG; IFS= read -r HINT; IFS= read -r TIER; IFS= read -r NEXT; IFS= read -r SCORES; } <<EOF
$1
EOF
}

LOG=""; HINT=""; TIER=""; NEXT=""; SCORES=""
read_decision "$(decide "")"
[ -n "$TIER" ] || abstain

if [ -n "$NEXT" ] && [ -n "${ANTHROPIC_API_KEY:-}" ] && have curl; then
  forced="$(ask_haiku "${NEXT#fallback }")"
  [ -n "$forced" ] && read_decision "$(decide "$forced")"
fi

if [ "$MODE" = "cli" ]; then
  [ "$EXPLAIN" = 1 ] && echo "scores: ${SCORES:-none}" >&2
  echo "$TIER"
  exit 0
fi

[ -n "$LOG" ] && router_append classifications.jsonl "$LOG"
[ -n "$HINT" ] && printf '%s\n' "$HINT"
exit 0
