#!/usr/bin/env bash
# log-dispatch.sh — PreToolUse(Task) hook. Read-only: records every subagent dispatch to a
# JSONL ledger so /router-stats can prove what the router actually did. Never blocks a tool
# call (no permission decision emitted); always exits 0 even on error.
set -u

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${CLAUDE_PLUGIN_ROOT:-$(cd "$SELF_DIR/.." && pwd)}"
CONFIG="$ROOT/config/router.config.json"

have() { command -v "$1" >/dev/null 2>&1; }
have jq || exit 0

RAW="$(cat 2>/dev/null || true)"
[ -n "$RAW" ] || exit 0

enabled="$(jq -r '.telemetry.enabled // true' "$CONFIG" 2>/dev/null || echo true)"
[ "$enabled" = "true" ] || exit 0

subagent="$(printf '%s' "$RAW" | jq -r '.tool_input.subagent_type // empty' 2>/dev/null || true)"
[ -n "$subagent" ] || exit 0   # not a subagent dispatch (or unknown shape) — ignore
session="$(printf '%s' "$RAW" | jq -r '.session_id // "unknown"' 2>/dev/null || echo unknown)"

# map agent -> tier/model/effort via config: search .tiers first, then .effort_variants; fall back to custom
resolve="$(jq -c --arg a "$subagent" '
  ( [ .tiers | to_entries[] | select(.value.agent==$a) | {tier:.key, model:.value.model, effort:(.value.effort // "")} ]
  + [ (.effort_variants // {}) | to_entries[] as $t | $t.value | to_entries[]
      | select(.value.agent==$a) | {tier:$t.key, model:.value.model, effort:(.value.effort // "")} ]
  ) | (first // {tier:"custom", model:"unknown", effort:""})' "$CONFIG" 2>/dev/null || echo '{"tier":"custom","model":"unknown","effort":""}')"
tier="$(printf '%s' "$resolve" | jq -r '.tier' 2>/dev/null || echo custom)"
model="$(printf '%s' "$resolve" | jq -r '.model' 2>/dev/null || echo unknown)"
effort="$(printf '%s' "$resolve" | jq -r '.effort' 2>/dev/null || echo "")"

# resolve ledger path (~ expansion)
# shellcheck disable=SC2088  # the ~ is a jq default string, expanded below via ${ledger/#\~/...}
ledger="$(jq -r '.telemetry.ledger_path // "~/.claude/router/dispatches.jsonl"' "$CONFIG" 2>/dev/null || echo "~/.claude/router/dispatches.jsonl")"
ledger="${ledger/#\~/$HOME}"
mkdir -p "$(dirname "$ledger")" 2>/dev/null || exit 0

ts="$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo unknown)"
jq -nc --arg ts "$ts" --arg s "$session" --arg a "$subagent" --arg t "$tier" --arg m "$model" --arg e "$effort" \
  '{ts:$ts,session:$s,event:"dispatch",subagent_type:$a,tier:$t,model:$m,effort:$e}' >> "$ledger" 2>/dev/null || true
exit 0
