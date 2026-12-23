#!/usr/bin/env bash
# router-stats.sh: which model did the work, with how many tokens, and what that cost.
#
#   router-stats.sh [--session ID] [--all] [--json]
#
#   --session ID   only this session (its main conversation is read from its transcript)
#   --all          every recorded subagent run; combined with --session, the main conversation
#                  shown is still that session's
#
# Subagent tokens are measured from each subagent's own transcript when it stops.
set -u
# shellcheck source=bin/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
have jq || { echo "router-stats: jq is required." >&2; exit 1; }

SESSION=""; SCOPE=""; OUT="text"
while [ $# -gt 0 ]; do
  case "$1" in
    --session) SESSION="${2:-}"; [ -n "$SCOPE" ] || SCOPE="session"; shift; [ $# -gt 0 ] && shift ;;
    --all)     SCOPE="all"; shift ;;
    --json)    OUT="json"; shift ;;
    -h|--help) sed -n '2,11s/^# \{0,1\}//p' "$0"; exit 0 ;;
    *) echo "router-stats: unknown option $1" >&2; exit 2 ;;
  esac
done
[ "$SCOPE" = "session" ] && [ -n "$SESSION" ] || SCOPE="all"

projects="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects"
if [ -n "$SESSION" ]; then
  transcript="$(ls "$projects"/*/"$SESSION".jsonl 2>/dev/null | head -n 1)"
else
  # shellcheck disable=SC2012  # transcript names are UUIDs
  transcript="$(ls -t "$projects"/*/*.jsonl 2>/dev/null | head -n 1)"
fi
main="[]"
[ -n "$transcript" ] && main="$(jqr -cnR --argjson main true -f "$ROUTER_ROOT/bin/usage.jq" < "$transcript" 2>/dev/null)"

# Damaged lines are skipped one by one instead of losing the whole ledger.
read_ledger() { [ -r "$ROUTER_HOME/$1" ] && cat "$ROUTER_HOME/$1"; echo; }
ledgers="$({ read_ledger runs.jsonl; read_ledger classifications.jsonl; read_ledger dispatches.jsonl; } \
  | jqr -cnR --arg scope "$SCOPE" --arg sid "$SESSION" '
    reduce (inputs | fromjson? | select(type == "object" and ($scope == "all" or .session == $sid))) as $x ({runs: [], asked: [], old: 0};
      if $x.event == "run" then .runs += [$x] elif $x.event == "classify" then .asked += [$x | {tier, effort_signal}]
      elif $x.event == "dispatch" then .old += 1 else . end)')"

report="$({ router_configs; printf '%s\n%s\n' "${main:-[]}" "$ledgers"; } | jqr -n -f "$ROUTER_ROOT/bin/router-stats.jq")" \
  || { echo "router-stats: could not build the report." >&2; exit 1; }

if [ "$OUT" = "json" ]; then printf '%s\n' "$report"; exit 0; fi

printf '%s' "$report" | jqr -r '
  def money: if . == null then "no price" elif . > 0 and . < 0.005 then "<$0.01" else (. * 100 | round) as $n
    | (if $n < 0 then "-" else "" end) + "$" + (($n | fabs) / 100 | floor | tostring) + "." + (("0" + (($n | fabs) % 100 | tostring))[-2:]) end;
  def big: if . >= 1000000 then (. / 100000 | round / 10 | tostring) + "M" elif . >= 1000 then (. / 1000 | round | tostring) + "k" else tostring end;
  def pad($w): . + (" " * ([1, $w - length] | max));
  def row($cells; $widths): "  " + ([range(0; $cells | length) as $i | $cells[$i] | pad($widths[$i])] | join(""));
  [12, 20, 20, 10, 10, 10, 10] as $w | [20, 10, 10, 10, 10] as $v
  | "Model Router: who did the work", "",
    "Subagents, measured from their transcripts",
    (if .subagents.rows == [] then "  nothing measured yet: runs appear here once a subagent has finished"
     else row(["tier", "agent", "model", "prompt", "output", "cost", "on " + .baseline_model]; $w),
       (.subagents.rows[] | row([.tier, .agent, .model, (.prompt_tokens | big), (.output_tokens | big), (.cost | money), (.at_baseline | money)]; $w)),
       "", "  \(.subagents.runs) run(s), \(.subagents.cost | money). The same tokens on \(.baseline_model): \(.subagents.at_baseline | money).",
       (if .subagents.saved >= 0 then "  Saved: \(.subagents.saved | money)" else "  Extra cost: \(-.subagents.saved | money) (stronger models than the baseline were used)" end)
     end),
    (if .subagents.unmeasured > 0 then "  \(.subagents.unmeasured) run(s) had no readable transcript and are not priced." else empty end),
    (if .subagents.earlier_unmeasured > 0 then "  \(.subagents.earlier_unmeasured) dispatch(es) logged by version 2 are not priced: tokens were not measured then." else empty end),
    "", "Main conversation",
    (if .main_loop == [] then "  no transcript found"
     else row(["model", "prompt", "output", "cost"]; $v), (.main_loop[] | row([.model, (.prompt_tokens | big), (.output_tokens | big), (.cost | money)]; $v)) end),
    "", "Hints given",
    (if .suggestions == [] then "  none yet" else (.suggestions[] | "  " + (.tier | pad(12)) + (.count | tostring)) end),
    "", "Tokens are measured. Costs use the API list prices in the config, not your bill."'
