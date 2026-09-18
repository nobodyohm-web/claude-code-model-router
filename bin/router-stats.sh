#!/usr/bin/env bash
# router-stats.sh — show who actually did the work. Answers "was it Haiku, Sonnet, Opus, or
# Fable?" by leading with the dispatch ledger (every delegation, with its model), because in real
# Claude Code the main transcript is single-model: delegated subagent tokens do NOT land in it.
#
# Usage:
#   router-stats.sh [--session ID | --all] [--transcript PATH] [--ledger PATH] [--json]
#
# Two honest sources, never conflated:
#   * LEDGER   — every subagent dispatch (tier + model + count). This is the "who did what".
#   * TRANSCRIPT — token counts for the MAIN loop only (the model that piloted the session).
# The "kept off baseline" figure is an ESTIMATE: ledger dispatch counts × the rough per-tier token
# averages in config (stats.est_tokens_per_dispatch), priced against the baseline model. It is a
# proxy, not a measurement, precisely because subagent tokens are not in the transcript.
set -u

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${CLAUDE_PLUGIN_ROOT:-$(cd "$SELF_DIR/.." && pwd)}"
CONFIG="$ROOT/config/router.config.json"

have() { command -v "$1" >/dev/null 2>&1; }

# jq.exe writes stdout in TEXT mode on Windows, appending a CR to every value it emits, which
# corrupts every figure parsed below. Normalise once; see bin/classify.sh for the full
# explanation. jq's exit status is preserved so `|| echo <default>` fallbacks still fire.
# NOTE: must be the two-character escape '\r', not a literal CR — bash strips literal CRs while
# parsing a script, even inside quotes, leaving a no-op `tr -d ''`.
_JQ_BIN="$(command -v jq 2>/dev/null || true)"
jq() {
  [ -n "$_JQ_BIN" ] || return 127
  local _out _st
  _out="$("$_JQ_BIN" "$@")"; _st=$?
  [ "$_st" -eq 0 ] || return "$_st"
  { printf '%s' "$_out" | tr -d '\r'; echo; }
}

# Tests _JQ_BIN, not `have jq`: the wrapper above IS a function named jq, so `command -v jq`
# would succeed even with no jq installed.
if [ -z "$_JQ_BIN" ]; then echo "router-stats: jq is required." >&2; exit 1; fi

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

# --- dispatch rows by tier (from ledger) -----------------------------------------------------
disp_rows='[]'
if [ -r "$LEDGER" ]; then
  disp_rows="$(jq -s --arg scope "$SCOPE" --arg sid "$SESSION" '
    (if $scope=="session" and $sid!="" then map(select(.session==$sid)) else . end)
    | map(select(.event=="dispatch"))
    | group_by([.tier, .model, (.effort // "")])
    | map({tier: .[0].tier, model: (.[0].model // "?"), effort: (.[0].effort // ""), count: length})
    | sort_by(-.count)' "$LEDGER" 2>/dev/null || echo '[]')"
fi

# --- classification rows by tier (what the router SUGGESTED per request) ---------------------
# Separate honest source from the dispatch ledger: every classified prompt (incl. "ambiguous"),
# logged by classify.sh even when no subagent was dispatched. Path mirrors the dispatch ledger's
# directory unless telemetry.classifications_path overrides it.
CLOG="$(jq -r '.telemetry.classifications_path // ""' "$CONFIG" 2>/dev/null || echo "")"
if [ -z "$CLOG" ]; then
  # mirror classify.sh: derive from the CONFIG ledger_path, NOT $LEDGER (which --ledger can override).
  # shellcheck disable=SC2088  # the ~ is a jq default string, expanded below via ${cfg_led/#\~/...}
  cfg_led="$(jq -r '.telemetry.ledger_path // "~/.claude/router/dispatches.jsonl"' "$CONFIG" 2>/dev/null || echo "~/.claude/router/dispatches.jsonl")"
  cfg_led="${cfg_led/#\~/$HOME}"
  CLOG="$(dirname "$cfg_led")/classifications.jsonl"
else CLOG="${CLOG/#\~/$HOME}"; fi
clf_rows='[]'
if [ -r "$CLOG" ]; then
  clf_rows="$(jq -s --arg scope "$SCOPE" --arg sid "$SESSION" '
    (if $scope=="session" and $sid!="" then map(select(.session==$sid)) else . end)
    | group_by(.tier)
    | map({tier: .[0].tier, model: (.[0].model // ""), count: length})
    | sort_by(-.count)' "$CLOG" 2>/dev/null || echo '[]')"
fi

# --- effort distribution (from classifications ledger — the effort routed per request) -------
eff_dist='{}'
if [ -r "$CLOG" ]; then
  eff_dist="$(jq -s --arg scope "$SCOPE" --arg sid "$SESSION" '
    (if $scope=="session" and $sid!="" then map(select(.session==$sid)) else . end)
    | map(select(.event=="classify"))
    | { by_effort: (group_by(.effort // "") | map({effort:(.[0].effort // ""), count:length}) | sort_by(-.count)),
        modulated: (map(select((.effort_signal // "none")!="none")) | length),
        up:        (map(select(.effort_signal=="up")) | length),
        down:      (map(select(.effort_signal=="down")) | length),
        enforced:  (map(select(.effort_enforced==true)) | length),
        total:     length }' "$CLOG" 2>/dev/null || echo '{}')"
fi

# --- locate transcript (main loop) -----------------------------------------------------------
if [ -z "$TRANSCRIPT" ]; then
  TRANSCRIPT="$(ls -t "$HOME"/.claude/projects/*/*.jsonl 2>/dev/null | head -n1 || true)"
fi

# --- per-model token totals (from transcript) ------------------------------------------------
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

# --- assemble the report (jq does all arithmetic against config) -----------------------------
report="$(jq -n \
  --argjson disp "$disp_rows" \
  --argjson clf "$clf_rows" \
  --argjson eff "$eff_dist" \
  --argjson usage "$usage_json" \
  --slurpfile cfg "$CONFIG" '
  $cfg[0] as $c
  | ($c.stats.baseline_model // "claude-opus-4-8") as $baseline
  | ($c.pricing_usd_per_mtok // {}) as $price
  | ($price[$baseline] // {input:5,output:25}) as $bp
  | ($c.stats.est_tokens_per_dispatch // {}) as $est
  | ($c.stats.effort_output_multiplier // {low:0.4,medium:0.6,high:1.0,xhigh:1.4,max:1.8}) as $emul
  | def cost($u; $p; $om): (($u.input // 0)*$p.input + ($u.cache_read // 0)*$p.input*0.1
                       + ($u.cache_write // 0)*$p.input*1.25 + ($u.output // 0)*$p.output*$om) / 1000000;
    ($disp | map(.count) | add // 0) as $total
  | ($disp | map(
      .tier as $t | .model as $m | .count as $n | (.effort // "high") as $ef
      | ($est[$t] // {input:0,output:0}) as $e
      | ($price[$m] // {input:0,output:0}) as $p
      | ($emul[$ef] // 1.0) as $om
      | ($emul["high"] // 1.0) as $bom
      | . + { share: (if $total>0 then ($n/$total*100) else 0 end),
              est_saved: ($n * (cost($e;$bp;$bom) - cost($e;$p;$om))) }
    )) as $drows
  | ($usage | to_entries | map(
      .key as $model | .value as $u
      | ($price[$model] // {input:0,output:0}) as $p
      | { model: $model,
          input: (($u.input // 0) + ($u.cache_read // 0) + ($u.cache_write // 0)),
          output: ($u.output // 0),
          cost: cost($u; $p; 1.0) }
    )) as $mrows
  | ($clf | map(.count) | add // 0) as $ctotal
  | ($clf | map(.tier as $t | .count as $n
      | . + { share: (if $ctotal>0 then ($n/$ctotal*100) else 0 end) })) as $crows
  | { baseline_model: $baseline,
      classifications: { total: $ctotal, rows: $crows },
      dispatches: { total: $total, rows: $drows,
                    est_saved: ($drows | map(.est_saved) | add // 0) },
      effort_distribution: $eff,
      transcript: { models: $mrows,
                    total_cost: ($mrows | map(.cost) | add // 0) } }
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
  def pad($w): (. + ("                              "))[0:$w];

  "Model Router — who did the work",
  "================================",
  "",
  "Router suggestions per request (from classify.sh — the tier routed for each prompt):",
  ( if (.classifications.total // 0) == 0
    then "  (no classifications logged yet — send a few prompts; only very short ones are skipped)"
    else ( ("  " + ("tier"|pad(12)) + ("model"|pad(20)) + ("count"|pad(8)) + "share"),
           (.classifications.rows[]
             | "  " + (.tier|pad(12)) + ((.model // "-")|pad(20))
                    + ((.count|tostring)|pad(8)) + ((.share|round|tostring) + "%")),
           ("  " + ("total"|pad(12)) + (""|pad(20)) + ((.classifications.total|tostring)|pad(8))) )
    end ),
  "",
  "Delegations by tier (from ledger — this is who actually ran):",
  ( if (.dispatches.total // 0) == 0
    then "  (no dispatches recorded yet — is the log-dispatch hook installed? run install.sh)"
    else ( ("  " + ("tier"|pad(12)) + ("model"|pad(20)) + ("count"|pad(8)) + ("share"|pad(8)) + "effort"),
           (.dispatches.rows[]
             | "  " + (.tier|pad(12)) + (.model|pad(20))
                    + ((.count|tostring)|pad(8)) + (((.share|round|tostring) + "%")|pad(8))
                    + "  " + (.effort // "-")),
           ("  " + ("total"|pad(12)) + (""|pad(20)) + ((.dispatches.total|tostring)|pad(8))) )
    end ),
  "",
  "Effort distribution (from classify.sh — the effort routed per request):",
  ( if ((.effort_distribution.total // 0) == 0) then "  (no classifications logged yet)"
    else ( (.effort_distribution.by_effort[] | "  " + ((.effort // "-")|pad(12)) + ((.count|tostring)|pad(8))),
           ("  " + ("modulated"|pad(12)) + ((.effort_distribution.modulated|tostring)|pad(8))
                 + "(" + (.effort_distribution.up|tostring) + " up / " + (.effort_distribution.down|tostring)
                 + " down, " + (.effort_distribution.enforced|tostring) + " enforced)") )
    end ),
  "",
  "Main loop this session (from transcript — main model only, NOT subagents):",
  ( if (.transcript.models | length) == 0
    then "  (no transcript usage found)"
    else (.transcript.models[]
            | "  " + (.model|pad(20)) + " in " + (.input|n) + "  out " + (.output|n)
                   + "   " + (.cost|money)) end ),
  "",
  "Estimated tokens kept off " + .baseline_model + " (rough proxy):",
  "  ~" + (.dispatches.est_saved|money) + " saved by delegating "
        + ((.dispatches.total|tostring)) + " task(s) to cheaper tiers instead of the baseline.",
  "",
  "Note: delegation counts are exact (from the ledger). Transcript tokens cover the main loop",
  "only — subagent tokens live elsewhere — so the \"saved\" figure is an ESTIMATE from the per-tier",
  "averages in config/router.config.json (stats.est_tokens_per_dispatch), priced vs the baseline."
' 2>/dev/null || echo "router-stats: no data yet (run some routed work first)."
