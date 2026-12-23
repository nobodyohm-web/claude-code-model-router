#!/usr/bin/env bash
# log-run.sh: SubagentStop hook. Records what a subagent really used: the model that answered and
# the tokens it consumed, read from the subagent's own transcript. Never blocks, always exits 0.
set -u
# shellcheck source=bin/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
have jq || exit 0

HOOK="$(cat 2>/dev/null)"
transcript="$(printf '%s' "$HOOK" | jqr -r '.agent_transcript_path // empty' 2>/dev/null)"
case "$transcript" in "~"*) transcript="$HOME${transcript#\~}" ;; esac

usage="[]"
if [ -n "$transcript" ] && [ -r "$transcript" ]; then
  usage="$(jqr -cnR --argjson main false -f "$ROUTER_ROOT/bin/usage.jq" < "$transcript" 2>/dev/null)"
fi

line="$({ router_configs; printf '%s' "$HOOK"; printf '\n%s' "${usage:-[]}"; } | jqr -cn '
  input as $a | input as $b | ($a * $b) as $c | input as $h | (input? // []) as $usage
  | (($h.agent_type // "") | ltrimstr("model-router:")) as $agent
  | select($c.telemetry.enabled and $agent != "")
  | ([ ($c.tiers | to_entries[] | select(.value.agent == $agent) | .key),
       ($c.effort_variants | to_entries[] | .key as $t | .value[] | select(.agent == $agent) | $t) ] | first // "other") as $tier
  | { ts: (now | todate), session: ($h.session_id // "unknown"), event: "run", id: ($h.agent_id // ""), agent: $agent,
      tier: $tier, effort: ($h.effort.level? // ""), usage: $usage }' 2>/dev/null)"
[ -n "$line" ] && router_append runs.jsonl "$line"
exit 0
