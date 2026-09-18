#!/usr/bin/env bash
# classify.sh — the active core of the Guided Model Router.
#
# Two modes:
#   * Hook mode (default): reads a UserPromptSubmit JSON on stdin, prints a hook JSON that
#     injects a one-line routing hint into the model's context (additionalContext).
#   * CLI/test mode: `classify.sh --prompt "text"` prints just the routed tier (or "ambiguous").
#
# Design contract: FAIL-OPEN. Any error, missing dependency, disabled classifier, or an
# ambiguous prompt results in NO injection and a clean exit 0. The router must never block,
# slow, or corrupt a turn — a wrong hint is worse than no hint, and a crash is unacceptable.
#
# Deps: awk/sed/tr/grep (always present). jq + curl are used only for JSON I/O and the
# optional Haiku fallback; if absent, the script degrades gracefully.

# NOTE: intentionally NO `set -e` — we handle every failure and always exit 0.
set -u

# --- jq output normalisation (Windows) --------------------------------------------------------
# jq.exe writes stdout in TEXT mode, so on Git Bash/MSYS2 every value it emits carries a
# trailing CR. Unstripped that breaks the router twice over, both silently:
#   * `while read -r pat` leaves the CR attached, so grep searches for "<pattern><CR>" and
#     no rule ever matches — every prompt scores 0 and routes to "ambiguous".
#   * scalar reads become "true<CR>", so [ "$enabled" = "true" ] is false and the `// default`
#     fallbacks below are unreachable.
# Wrapping jq once normalises all call sites. jq's exit status is preserved so the existing
# `|| echo <default>` fallbacks still fire.
# NOTE: the tr argument must be the two-character escape '\r', NOT a literal CR byte — bash
# strips literal CRs while parsing a script, even inside quotes, leaving a no-op `tr -d ''`.
_JQ_BIN="$(command -v jq 2>/dev/null || true)"
jq() {
  [ -n "$_JQ_BIN" ] || return 127
  local _out _st
  _out="$("$_JQ_BIN" "$@")"; _st=$?
  [ "$_st" -eq 0 ] || return "$_st"
  { printf '%s' "$_out" | tr -d '\r'; echo; }
}

# --- character-wise matching for non-ASCII rules ----------------------------------------------
# rules.json ships FR patterns containing multi-byte characters, e.g. `o[uù]`. With no locale
# set (the Git Bash default) grep -E matches BYTES, so that bracket expression degrades into a
# set of three bytes: it consumes "o" + 0xC3 and then expects a space but finds 0xB9. The FR
# rules therefore never fire. Only set a locale when the environment has not chosen one.
# Spelling varies by platform (C.UTF-8 vs C.utf8), so take whatever the system actually lists.
case "${LC_ALL:-${LANG:-}}" in
  *UTF-8*|*utf-8*|*UTF8*|*utf8*) ;;
  *) _loc="$(locale -a 2>/dev/null | grep -iE '^(C|en_US)\.utf-?8$' | head -1)"
     [ -n "${_loc:-}" ] && export LC_ALL="$_loc" ;;
esac

# --- locate plugin root & config -------------------------------------------------------------
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${CLAUDE_PLUGIN_ROOT:-$(cd "$SELF_DIR/.." && pwd)}"
CONFIG="$ROOT/config/router.config.json"
RULES="$ROOT/config/rules.json"

MODE="hook"          # hook | cli
EXPLAIN=0
PROMPT=""
SESSION="unknown"

while [ $# -gt 0 ]; do
  case "$1" in
    --prompt)  MODE="cli"; PROMPT="${2:-}"; shift 2 ;;
    --explain) EXPLAIN=1; shift ;;
    --config)  CONFIG="${2:-}"; shift 2 ;;
    --rules)   RULES="${2:-}"; shift 2 ;;
    *) shift ;;
  esac
done

# Abstain helper: emit nothing meaningful and leave cleanly.
abstain() {
  if [ "$MODE" = "cli" ]; then echo "ambiguous"; fi
  exit 0
}

have() { command -v "$1" >/dev/null 2>&1; }

# Optional: classify an ambiguous prompt with one tiny Haiku call. Prints a tier name on
# success, nothing on any failure (caller then abstains). Hard-capped at 6s so a slow/hung
# network never delays the user's turn.
haiku_classify() {
  local prompt="$1" model="$2" body resp tier
  body="$(jq -nc --arg m "$model" --arg p "$prompt" '{
    model:$m, max_tokens:6,
    system:"You are a task router. Reply with EXACTLY ONE word, one of: search mechanical standard hard complex. search=finding code/answers. mechanical=trivial single-file edit. standard=normal feature/tests. hard=subtle debugging/perf/architecture. complex=novel/ambiguous/open-ended. No punctuation.",
    messages:[{role:"user",content:$p}]
  }' 2>/dev/null)" || return 0
  resp="$(curl -sS --max-time 6 https://api.anthropic.com/v1/messages \
    -H "x-api-key: ${ANTHROPIC_API_KEY}" \
    -H "anthropic-version: 2023-06-01" \
    -H "content-type: application/json" \
    -d "$body" 2>/dev/null)" || return 0
  tier="$(printf '%s' "$resp" | jq -r '.content[0].text // empty' 2>/dev/null \
    | tr '[:upper:]' '[:lower:]' | grep -oE 'search|mechanical|standard|hard|complex' | head -n1)"
  case "$tier" in
    search|mechanical|standard|hard|complex) printf '%s' "$tier" ;;
    *) return 0 ;;
  esac
}

# jq is required to read config/rules and to emit hook JSON. Without it we cannot route safely.
# Tests _JQ_BIN, not `have jq`: the normalisation wrapper above IS a function named jq, so
# `command -v jq` would succeed even with no jq installed.
if [ -z "$_JQ_BIN" ]; then abstain; fi
[ -r "$CONFIG" ] || abstain
[ -r "$RULES" ]  || abstain

# --- read the prompt -------------------------------------------------------------------------
if [ "$MODE" = "hook" ]; then
  RAW="$(cat 2>/dev/null || true)"
  PROMPT="$(printf '%s' "$RAW" | jq -r '.prompt // empty' 2>/dev/null || true)"
  SESSION="$(printf '%s' "$RAW" | jq -r '.session_id // "unknown"' 2>/dev/null || echo unknown)"
fi

# log_classify — record the routed tier for THIS prompt to a separate ledger so /router-stats can
# show what the router suggested per request, even when no subagent is dispatched. Fail-open:
# never blocks, never errors out the hook. Hook mode only (CLI --prompt tests are not logged).
log_classify() {
  [ "$MODE" = "hook" ] || return 0
  local tier="$1" clog model agent
  local enabled_log
  enabled_log="$(jq -r '.telemetry.log_classifications // true' "$CONFIG" 2>/dev/null || echo true)"
  [ "$enabled_log" = "true" ] || return 0
  clog="$(jq -r '.telemetry.classifications_path // ""' "$CONFIG" 2>/dev/null || echo "")"
  if [ -z "$clog" ]; then
    # derive from the dispatch ledger's directory
    local led
    # shellcheck disable=SC2088  # the ~ is a jq default string, expanded below via ${led/#\~/...}
    led="$(jq -r '.telemetry.ledger_path // "~/.claude/router/dispatches.jsonl"' "$CONFIG" 2>/dev/null || echo "~/.claude/router/dispatches.jsonl")"
    led="${led/#\~/$HOME}"
    clog="$(dirname "$led")/classifications.jsonl"
  else
    clog="${clog/#\~/$HOME}"
  fi
  mkdir -p "$(dirname "$clog")" 2>/dev/null || return 0
  if [ "$tier" = "ambiguous" ]; then model=""; agent="";
  else
    model="$(jq -r --arg t "$tier" '.tiers[$t].model // ""' "$CONFIG" 2>/dev/null || echo "")"
    agent="$(jq -r --arg t "$tier" '.tiers[$t].agent // ""' "$CONFIG" 2>/dev/null || echo "")"
  fi
  local ts; ts="$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo unknown)"
  jq -nc --arg ts "$ts" --arg s "$SESSION" --arg t "$tier" --arg m "$r_model" --arg a "$r_agent" \
         --arg c "${#PROMPT}" --arg e "${eff_out:-}" --arg ed "${eff_default_out:-}" \
         --arg es "$eff_signal" --arg en "$eff_enforced" \
    '{ts:$ts,session:$s,event:"classify",tier:$t,model:$m,agent:$a,chars:($c|tonumber),
      effort:$e,effort_default:$ed,effort_signal:$es,effort_enforced:($en=="true")}' >> "$clog" 2>/dev/null || true
}
[ -n "$PROMPT" ] || abstain

# --- config knobs ----------------------------------------------------------------------------
enabled="$(jq -r '.classifier.enabled // true' "$CONFIG" 2>/dev/null || echo true)"
[ "$enabled" = "true" ] || abstain
inject_hint="$(jq -r '.classifier.inject_hint // true' "$CONFIG" 2>/dev/null || echo true)"
min_chars="$(jq -r '.classifier.min_prompt_chars // 16' "$CONFIG" 2>/dev/null || echo 16)"
margin="$(jq -r '.classifier.confidence_margin // 2' "$CONFIG" 2>/dev/null || echo 2)"
fallback="$(jq -r '.classifier.haiku_fallback // false' "$CONFIG" 2>/dev/null || echo false)"
fb_model="$(jq -r '.classifier.fallback_model // "claude-haiku-4-5"' "$CONFIG" 2>/dev/null || echo claude-haiku-4-5)"

# Too short to be worth routing (greetings, "ok", "thanks", "yes")
plen=${#PROMPT}
if [ "$plen" -lt "$min_chars" ]; then abstain; fi

# lowercase, collapse whitespace
lc="$(printf '%s' "$PROMPT" | tr '[:upper:]' '[:lower:]' | tr '\n\t' '  ')"

# --- score the five tiers (fixed set; portable, no assoc arrays) ------------------------------
TIERS="search mechanical standard hard complex"
s_search=0; s_mechanical=0; s_standard=0; s_hard=0; s_complex=0

for tier in $TIERS; do
  weight="$(jq -r --arg t "$tier" '(.rules[]|select(.tier==$t)|.weight) // 1' "$RULES" 2>/dev/null || echo 1)"
  # patterns, one per line
  while IFS= read -r pat; do
    [ -n "$pat" ] || continue
    if printf '%s' "$lc" | grep -Eq -- "$pat" 2>/dev/null; then
      case "$tier" in
        search)     s_search=$((s_search + weight)) ;;
        mechanical) s_mechanical=$((s_mechanical + weight)) ;;
        standard)   s_standard=$((s_standard + weight)) ;;
        hard)       s_hard=$((s_hard + weight)) ;;
        complex)    s_complex=$((s_complex + weight)) ;;
      esac
    fi
  done <<EOF
$(jq -r --arg t "$tier" '.rules[]|select(.tier==$t)|.patterns[]' "$RULES" 2>/dev/null)
EOF
done

# Length nudge: very long prompts lean harder/complex (many constraints held at once)
if [ "$plen" -gt 1200 ]; then s_complex=$((s_complex + 2)); s_hard=$((s_hard + 1)); fi

# --- pick top & runner-up --------------------------------------------------------------------
top_tier=""; top=-1; second=-1
sc=0
for tier in $TIERS; do
  eval "sc=\$s_$tier"
  if [ "$sc" -gt "$top" ]; then second=$top; top=$sc; top_tier=$tier
  elif [ "$sc" -gt "$second" ]; then second=$sc
  fi
done

if [ "$EXPLAIN" = "1" ]; then
  echo "scores: search=$s_search mechanical=$s_mechanical standard=$s_standard hard=$s_hard complex=$s_complex" >&2
  echo "top=$top_tier ($top) second=$second margin=$margin" >&2
fi

decided=""
if [ "$top" -gt 0 ] && [ $((top - second)) -ge "$margin" ]; then
  decided="$top_tier"
fi

# --- ambiguous -> optional Haiku fallback ----------------------------------------------------
if [ -z "$decided" ]; then
  if [ "$fallback" = "true" ] && have curl && [ -n "${ANTHROPIC_API_KEY:-}" ]; then
    decided="$(haiku_classify "$PROMPT" "$fb_model")"
  fi
fi

# --- effort modulation (orthogonal to tier) --------------------------------------------------
# scale: low=0 medium=1 high=2 xhigh=3 max=4. A single net step in [-1,+1].
_erank() { case "$1" in low) echo 0;; medium) echo 1;; high) echo 2;; xhigh) echo 3;; max) echo 4;; *) echo -1;; esac; }
_ename() { case "$1" in 0) echo low;; 1) echo medium;; 2) echo high;; 3) echo xhigh;; 4) echo max;; *) echo "";; esac; }

# defaults; only meaningful when a concrete tier was decided
eff_default=""; eff_final=""; eff_signal="none"; eff_enforced="false"
r_agent=""; r_model=""
if [ -n "$decided" ]; then
  eff_default="$(jq -r --arg t "$decided" '.tiers[$t].effort // "medium"' "$CONFIG" 2>/dev/null || echo medium)"
  eff_final="$eff_default"
  # scan signals against the already-lowercased prompt ($lc)
  up=0; down=0
  while IFS= read -r pat; do [ -n "$pat" ] || continue; if printf '%s' "$lc" | grep -Eq -- "$pat" 2>/dev/null; then up=1; break; fi; done <<EOF
$(jq -r '.effort_signals.up[]?' "$RULES" 2>/dev/null)
EOF
  while IFS= read -r pat; do [ -n "$pat" ] || continue; if printf '%s' "$lc" | grep -Eq -- "$pat" 2>/dev/null; then down=1; break; fi; done <<EOF
$(jq -r '.effort_signals.down[]?' "$RULES" 2>/dev/null)
EOF
  mod=$(( up - down ))
  if [ "$mod" -gt 0 ]; then eff_signal="up"; elif [ "$mod" -lt 0 ]; then eff_signal="down"; else eff_signal="none"; fi
  drank="$(_erank "$eff_default")"
  if [ "$drank" -ge 0 ]; then
    frank=$(( drank + mod ))
    [ "$frank" -lt 0 ] && frank=0; [ "$frank" -gt 4 ] && frank=4
    eff_final="$(_ename "$frank")"
  fi
  # resolve a variant only if the modulated effort differs and a variant exists
  r_agent="$(jq -r --arg t "$decided" '.tiers[$t].agent // ""' "$CONFIG" 2>/dev/null || echo "")"
  r_model="$(jq -r --arg t "$decided" '.tiers[$t].model // ""' "$CONFIG" 2>/dev/null || echo "")"
  eff_applied="$eff_default"
  if [ "$eff_final" != "$eff_default" ]; then
    v="$(jq -c --arg t "$decided" --arg e "$eff_final" '.effort_variants[$t][$e] // empty' "$CONFIG" 2>/dev/null || echo "")"
    if [ -n "$v" ]; then
      r_agent="$(printf '%s' "$v" | jq -r '.agent // ""' 2>/dev/null)"
      r_model="$(printf '%s' "$v" | jq -r '.model // ""' 2>/dev/null)"
      eff_applied="$eff_final"; eff_enforced="true"
    fi
  fi
  eff_default_out="$eff_default"; eff_out="$eff_applied"
fi

# Record the decision (concrete tier or "ambiguous") for per-request visibility in /router-stats.
log_classify "${decided:-ambiguous}"

[ -n "$decided" ] || abstain

# --- emit ------------------------------------------------------------------------------------
if [ "$MODE" = "cli" ]; then
  echo "$decided"
  exit 0
fi

[ "$inject_hint" = "true" ] || exit 0

label="$(jq -r --arg t "$decided" '.tiers[$t].label // $t' "$CONFIG" 2>/dev/null || echo "$decided")"
agent="${r_agent:-$(jq -r --arg t "$decided" '.tiers[$t].agent // ""' "$CONFIG" 2>/dev/null || echo "")}"
model="${r_model:-$(jq -r --arg t "$decided" '.tiers[$t].model // ""' "$CONFIG" 2>/dev/null || echo "")}"

case "$decided" in
  hard) verb="handle inline (you are the strong tier) or dispatch \`$agent\`" ;;
  *)    verb="consider dispatching \`$agent\`" ;;
esac

hint="Model-router hint: this request looks like ${label} → ${verb} (${model} · ${eff_out:-$eff_default}). This is a heuristic suggestion — follow the model-router policy and ignore it if it's wrong."

jq -nc --arg c "$hint" \
  '{hookSpecificOutput:{hookEventName:"UserPromptSubmit",additionalContext:$c}}' 2>/dev/null || true
exit 0
