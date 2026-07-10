#!/usr/bin/env bash
# router-stats.sh — prove the router works. Aggregates the dispatch ledger (what the router
# routed) and the session transcript (actual tokens per model), then estimates tokens & dollars
# saved versus a baseline where everything had run on the main quality model.
#
# Usage:
#   router-stats.sh [--session ID | --all] [--transcript PATH] [--ledger PATH] [--json]
#
# All figures from the transcript are ACTUAL token counts; the "saved" figure is an ESTIMATE
# against the configured baseline model and the editable prices in router.config.json.
set -u

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${CLAUDE_PLUGIN_ROOT:-$(cd "$SELF_DIR/.." && pwd)}"
CONFIG="$ROOT/config/router.config.json"

have() { command -v "$1" >/dev/null 2>&1; }
if ! have jq; then echo "router-stats: jq is required." >&2; exit 1; fi

SCOPE="all"; SESSION=""; TRANSCRIPT=""; LEDGER=""; OUT="text"
while [ $# -gt 0 ]; do
  case "$1" in
    --session) SCOPE="session"; SESSION="${2:-}"; shift 2 ;;
    --all) SCOPE="all"; shift ;;
    --transcript) TRANSCRIPT="${2:-}"; shift 2 ;;
    --ledger) LEDGER="${2:-}"; shift 2 ;;
    --json) OUT="json"; shift ;;
    *) shift ;;
  esac
done

# shellcheck disable=SC2088  # the ~ is a jq default string, expanded below via ${LEDGER/#\~/...}
[ -n "$LEDGER" ] || LEDGER="$(jq -r '.telemetry.ledger_path // "~/.claude/router/dispatches.jsonl"' "$CONFIG" 2>/dev/null || echo "~/.claude/router/dispatches.jsonl")"
LEDGER="${LEDGER/#\~/$HOME}"
baseline="$(jq -r '.stats.baseline_model // "claude-opus-4-8"' "$CONFIG" 2>/dev/null || echo claude-opus-4-8)"

# --- dispatch counts by tier (from ledger) ---------------------------------------------------
dispatch_json='{}'
if [ -r "$LEDGER" ]; then
  dispatch_json="$(jq -s --arg scope "$SCOPE" --arg sid "$SESSION" '
    (if $scope=="session" and $sid!="" then map(select(.session==$sid)) else . end)
    | group_by(.tier) | map({(.[0].tier): length}) | add // {}' "$LEDGER" 2>/dev/null || echo '{}')"
fi

# --- locate transcript -----------------------------------------------------------------------
if [ -z "$TRANSCRIPT" ]; then
  # newest session JSONL under ~/.claude/projects
  TRANSCRIPT="$(ls -t "$HOME"/.claude/projects/*/*.jsonl 2>/dev/null | head -n1 || true)"
fi

# --- per-model token totals (from transcript) ------------------------------------------------
# Transcript is internal JSONL; be defensive about field locations.
usage_json='{}'
if [ -n "$TRANSCRIPT" ] && [ -r "$TRANSCRIPT" ]; then
  usage_json="$(jq -s '
    [ .[]
      | (.message // .) as $m
      | select(($m.model // "") != "" and ($m.usage // null) != null)
      | { model: $m.model,
          input:      ($m.usage.input_tokens // 0),
          cache_read: ($m.usage.cache_read_input_tokens // 0),
          cache_write:($m.usage.cache_creation_input_tokens // 0),
          output:     ($m.usage.output_tokens // 0) } ]
    | group_by(.model)
    | map({ (.[0].model): {
        input:       (map(.input)|add),
        cache_read:  (map(.cache_read)|add),
        cache_write: (map(.cache_write)|add),
        output:      (map(.output)|add) } })
    | add // {}' "$TRANSCRIPT" 2>/dev/null || echo '{}')"
fi

# --- cost math (jq does the arithmetic against config pricing) -------------------------------
report="$(jq -n \
  --argjson dispatch "$dispatch_json" \
  --argjson usage "$usage_json" \
  --arg baseline "$baseline" \
  --slurpfile cfg "$CONFIG" '
  ($cfg[0].pricing_usd_per_mtok) as $price
  | ($price[$baseline] // {input:5,output:25}) as $bp
  # cache reads priced at 0.1x input, cache writes at 1.25x input (Anthropic prompt-cache rates)
  | def cost($u; $p): ($u.input*$p.input + $u.cache_read*$p.input*0.1
                       + $u.cache_write*$p.input*1.25 + $u.output*$p.output) / 1000000;
    ($usage | to_entries | map(
      .key as $model | .value as $u
      | ($price[$model] // {input:0,output:0}) as $p
      | { model: $model,
          input: ($u.input + $u.cache_read + $u.cache_write), output: $u.output,
          cost: cost($u; $p),
          baseline_cost: cost($u; $bp) }
    )) as $rows
  | { baseline_model: $baseline,
      dispatches: $dispatch,
      models: $rows,
      totals: {
        actual_cost:   ($rows | map(.cost) | add // 0),
        baseline_cost: ($rows | map(.baseline_cost) | add // 0),
        input:         ($rows | map(.input) | add // 0),
        output:        ($rows | map(.output) | add // 0)
      } }
  | .totals.saved = (.totals.baseline_cost - .totals.actual_cost)
  | .totals.saved_pct = (if .totals.baseline_cost > 0
                         then (100 * .totals.saved / .totals.baseline_cost) else 0 end)
  ' 2>/dev/null || echo '{}')"

if [ "$OUT" = "json" ]; then
  printf '%s\n' "$report"
  exit 0
fi

# --- pretty text report ----------------------------------------------------------------------
printf '%s' "$report" | jq -r '
  def money: "$" + (.*100|round/100|tostring);
  def n: (tostring | . as $s | ($s|length) as $l
          | [range(0;$l)] | map($s[.:.+1]) | (reverse
          | to_entries | map(if (.key>0 and (.key%3==0)) then .value+"," else .value end)
          | reverse | join("")));
  "Model Router — session report",
  "==============================",
  "",
  "Dispatches by tier (from ledger):",
  ( (.dispatches | to_entries)
    | if length==0 then "  (none recorded yet)"
      else (.[] | "  " + (.key|(.+"           ")[0:11]) + "  " + (.value|tostring) + "×") end ),
  "",
  "Tokens & cost by model (from transcript):",
  ( (.models)
    | if length==0 then "  (no transcript usage found)"
      else (.[] | "  " + (.model|(.+"                    ")[0:20])
              + "  in "  + (.input|n)
              + "  out " + (.output|n)
              + "   " + (.cost|money)) end ),
  "",
  "Totals:",
  "  actual cost         " + (.totals.actual_cost|money),
  "  all-" + .baseline_model + " baseline  " + (.totals.baseline_cost|money),
  "  estimated saved     " + (.totals.saved|money)
      + "  (" + (.totals.saved_pct|.*10|round/10|tostring) + "%)",
  "",
  "Note: token counts are actual; the baseline/saved figures are estimates against the",
  "configured baseline model and the editable prices in config/router.config.json."
' 2>/dev/null || echo "router-stats: no data yet (run some routed work first)."
