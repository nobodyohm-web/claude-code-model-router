#!/usr/bin/env bats
# Bats test suite for the Guided Model Router v2 scripts (bin/classify.sh, bin/log-dispatch.sh,
# bin/router-stats.sh). Hermetic: every test that touches the filesystem uses its own temp dir
# under $BATS_TMPDIR and never writes into the repo or the real ~/.claude ledger.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  export CLAUDE_PLUGIN_ROOT="$ROOT"
}

# --- classify.sh: CLI mode, one test per tier -------------------------------------------------

@test "classify: search tier" {
  run "$ROOT/bin/classify.sh" --prompt "where is the auth token validated"
  [ "$status" -eq 0 ]
  [ "$output" = "search" ]
}

@test "classify: mechanical tier" {
  run "$ROOT/bin/classify.sh" --prompt "rename the variable userId to accountId across auth.ts"
  [ "$status" -eq 0 ]
  [ "$output" = "mechanical" ]
}

@test "classify: standard tier" {
  run "$ROOT/bin/classify.sh" --prompt "implement a new /health endpoint and add tests for it"
  [ "$status" -eq 0 ]
  [ "$output" = "standard" ]
}

@test "classify: hard tier" {
  run "$ROOT/bin/classify.sh" --prompt "why does checkout occasionally hit a race condition under load"
  [ "$status" -eq 0 ]
  [ "$output" = "hard" ]
}

@test "classify: complex tier" {
  run "$ROOT/bin/classify.sh" --prompt "think hard: rearchitect the whole billing system from scratch"
  [ "$status" -eq 0 ]
  [ "$output" = "complex" ]
}

@test "classify: ambiguous (too short / no signal)" {
  run "$ROOT/bin/classify.sh" --prompt "hi"
  [ "$status" -eq 0 ]
  [ "$output" = "ambiguous" ]
}

# --- classify.sh: fail-open on malformed hook stdin -------------------------------------------

@test "classify: fail-open on malformed JSON stdin (hook mode)" {
  run bash -c "printf 'not json' | '$ROOT/bin/classify.sh'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# --- classify.sh: hook mode emits additionalContext -------------------------------------------

@test "classify: hook mode emits additionalContext for a routable prompt" {
  run bash -c "printf '%s' '{\"prompt\":\"implement a new /health endpoint and add tests for it\"}' | '$ROOT/bin/classify.sh'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"additionalContext"* ]]
}

# --- log-dispatch.sh: isolated ledger via temp CLAUDE_PLUGIN_ROOT -----------------------------

@test "log-dispatch: Explore Task dispatch appends a search-tier ledger line" {
  local tmproot="$BATS_TMPDIR/router-root-$$-$RANDOM"
  local ledger="$tmproot/ledger.jsonl"
  mkdir -p "$tmproot/config"
  command -v jq >/dev/null 2>&1 || skip "jq not installed"
  jq --arg lp "$ledger" '.telemetry.ledger_path = $lp' "$ROOT/config/router.config.json" \
    > "$tmproot/config/router.config.json"

  run bash -c "CLAUDE_PLUGIN_ROOT='$tmproot' '$ROOT/bin/log-dispatch.sh' <<< '{\"session_id\":\"s1\",\"tool_name\":\"Task\",\"tool_input\":{\"subagent_type\":\"Explore\"}}'"
  [ "$status" -eq 0 ]
  [ -f "$ledger" ]
  grep -q '"tier":"search"' "$ledger"

  rm -rf "$tmproot"
}

@test "log-dispatch: dispatching a variant agent logs effort and resolves the tier" {
  command -v jq >/dev/null 2>&1 || skip "jq not installed"
  local tmproot="$BATS_TMPDIR/router-root-$$-$RANDOM"
  local ledger="$tmproot/ledger.jsonl"
  mkdir -p "$tmproot/config"
  jq --arg lp "$ledger" '.telemetry.ledger_path = $lp' "$ROOT/config/router.config.json" \
    > "$tmproot/config/router.config.json"

  run bash -c "CLAUDE_PLUGIN_ROOT='$tmproot' '$ROOT/bin/log-dispatch.sh' <<< '{\"session_id\":\"s1\",\"tool_name\":\"Task\",\"tool_input\":{\"subagent_type\":\"deep-opus-medium\"}}'"
  [ "$status" -eq 0 ]
  [ -f "$ledger" ]
  run jq -e '.tier=="hard" and .model=="claude-opus-4-8" and .effort=="medium"' "$ledger"
  [ "$status" -eq 0 ]

  rm -rf "$tmproot"
}

@test "log-dispatch: non-subagent tool input writes nothing and exits 0" {
  local tmproot="$BATS_TMPDIR/router-root-$$-$RANDOM"
  local ledger="$tmproot/ledger.jsonl"
  mkdir -p "$tmproot/config"
  command -v jq >/dev/null 2>&1 || skip "jq not installed"
  jq --arg lp "$ledger" '.telemetry.ledger_path = $lp' "$ROOT/config/router.config.json" \
    > "$tmproot/config/router.config.json"

  run bash -c "CLAUDE_PLUGIN_ROOT='$tmproot' '$ROOT/bin/log-dispatch.sh' <<< '{\"session_id\":\"s1\",\"tool_name\":\"Bash\"}'"
  [ "$status" -eq 0 ]
  [ ! -f "$ledger" ]

  rm -rf "$tmproot"
}

# --- router-stats.sh: ledger drives the "who did what" table + savings estimate ---------------

@test "router-stats: --json groups dispatches by tier/model with counts" {
  command -v jq >/dev/null 2>&1 || skip "jq not installed"
  local ledger="$BATS_TMPDIR/ledger-$$-$RANDOM.jsonl"
  printf '%s\n' \
    '{"session":"s1","event":"dispatch","subagent_type":"Explore","tier":"search","model":"claude-haiku-4-5"}' \
    '{"session":"s1","event":"dispatch","subagent_type":"Explore","tier":"search","model":"claude-haiku-4-5"}' \
    '{"session":"s1","event":"dispatch","subagent_type":"worker-sonnet","tier":"standard","model":"claude-sonnet-5"}' \
    > "$ledger"

  run "$ROOT/bin/router-stats.sh" --ledger "$ledger" --transcript /dev/null --json
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -r '.dispatches.total')" = "3" ]
  [ "$(printf '%s' "$output" | jq -r '.dispatches.rows[] | select(.tier=="search") | .count')" = "2" ]
  [ "$(printf '%s' "$output" | jq -r '.dispatches.rows[] | select(.tier=="search") | .model')" = "claude-haiku-4-5" ]

  rm -f "$ledger"
}

@test "router-stats: --json estimates positive savings for cheaper-tier dispatches" {
  command -v jq >/dev/null 2>&1 || skip "jq not installed"
  local ledger="$BATS_TMPDIR/ledger-$$-$RANDOM.jsonl"
  printf '%s\n' \
    '{"session":"s1","event":"dispatch","subagent_type":"worker-sonnet","tier":"standard","model":"claude-sonnet-5"}' \
    > "$ledger"

  run "$ROOT/bin/router-stats.sh" --ledger "$ledger" --transcript /dev/null --json
  [ "$status" -eq 0 ]
  saved="$(printf '%s' "$output" | jq -r '.dispatches.est_saved')"
  [ "$(awk -v s="$saved" 'BEGIN{print (s>0)}')" = "1" ]

  rm -f "$ledger"
}

@test "router-stats: --json carries effort on dispatch rows" {
  command -v jq >/dev/null 2>&1 || skip "jq not installed"
  local ledger="$BATS_TMPDIR/ledger-$$-$RANDOM.jsonl"
  printf '%s\n' \
    '{"session":"s1","event":"dispatch","subagent_type":"deep-opus-medium","tier":"hard","model":"claude-opus-4-8","effort":"medium"}' \
    '{"session":"s1","event":"dispatch","subagent_type":"deep-opus","tier":"hard","model":"claude-opus-4-8","effort":"high"}' \
    > "$ledger"
  run "$ROOT/bin/router-stats.sh" --ledger "$ledger" --transcript /dev/null --json
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -r '[.dispatches.rows[].effort] | sort | join(",")')" = "high,medium" ]
  rm -f "$ledger"
}

@test "router-stats: lower effort yields a larger estimated saving" {
  command -v jq >/dev/null 2>&1 || skip "jq not installed"
  local a="$BATS_TMPDIR/a-$$-$RANDOM.jsonl" b="$BATS_TMPDIR/b-$$-$RANDOM.jsonl"
  printf '%s\n' '{"session":"s","event":"dispatch","subagent_type":"deep-opus-medium","tier":"hard","model":"claude-opus-4-8","effort":"medium"}' > "$a"
  printf '%s\n' '{"session":"s","event":"dispatch","subagent_type":"deep-opus","tier":"hard","model":"claude-opus-4-8","effort":"high"}' > "$b"
  sa="$("$ROOT/bin/router-stats.sh" --ledger "$a" --transcript /dev/null --json | jq -r '.dispatches.est_saved')"
  sb="$("$ROOT/bin/router-stats.sh" --ledger "$b" --transcript /dev/null --json | jq -r '.dispatches.est_saved')"
  [ "$(awk -v x="$sa" -v y="$sb" 'BEGIN{print (x>y)}')" = "1" ]
  rm -f "$a" "$b"
}

# --- classify.sh: French prompts route (rules.json ships FR patterns per tier) ----------------

@test "classify: French search tier" {
  run "$ROOT/bin/classify.sh" --prompt "où est validé le token d'authentification"
  [ "$status" -eq 0 ]
  [ "$output" = "search" ]
}

@test "classify: French mechanical tier" {
  run "$ROOT/bin/classify.sh" --prompt "renomme la variable userId en accountId"
  [ "$status" -eq 0 ]
  [ "$output" = "mechanical" ]
}

@test "classify: French standard tier" {
  run "$ROOT/bin/classify.sh" --prompt "implémente un nouvel endpoint de santé et ajoute des tests"
  [ "$status" -eq 0 ]
  [ "$output" = "standard" ]
}

@test "classify: French hard tier" {
  run "$ROOT/bin/classify.sh" --prompt "pourquoi ce test échoue par intermittence"
  [ "$status" -eq 0 ]
  [ "$output" = "hard" ]
}

@test "classify: French complex tier" {
  run "$ROOT/bin/classify.sh" --prompt "quelle est la meilleure approche pour ré-architecturer ce système"
  [ "$status" -eq 0 ]
  [ "$output" = "complex" ]
}

# --- classify.sh: per-request classification ledger (hook mode only) --------------------------

@test "classify: hook mode logs a classification line to the derived ledger" {
  command -v jq >/dev/null 2>&1 || skip "jq not installed"
  local tmproot="$BATS_TMPDIR/router-root-$$-$RANDOM"
  mkdir -p "$tmproot/config"
  jq --arg lp "$tmproot/ledger.jsonl" '.telemetry.ledger_path = $lp' "$ROOT/config/router.config.json" \
    > "$tmproot/config/router.config.json"
  cp "$ROOT/config/rules.json" "$tmproot/config/rules.json"

  run bash -c "CLAUDE_PLUGIN_ROOT='$tmproot' '$ROOT/bin/classify.sh' <<< '{\"session_id\":\"s1\",\"prompt\":\"implement a new /health endpoint and add tests for it\"}'"
  [ "$status" -eq 0 ]
  [ -f "$tmproot/classifications.jsonl" ]
  grep -q '"event":"classify"' "$tmproot/classifications.jsonl"
  grep -q '"tier":"standard"' "$tmproot/classifications.jsonl"

  rm -rf "$tmproot"
}

@test "classify: CLI mode does not write a classification ledger" {
  command -v jq >/dev/null 2>&1 || skip "jq not installed"
  local tmproot="$BATS_TMPDIR/router-root-$$-$RANDOM"
  mkdir -p "$tmproot/config"
  jq --arg lp "$tmproot/ledger.jsonl" '.telemetry.ledger_path = $lp' "$ROOT/config/router.config.json" \
    > "$tmproot/config/router.config.json"
  cp "$ROOT/config/rules.json" "$tmproot/config/rules.json"

  run bash -c "CLAUDE_PLUGIN_ROOT='$tmproot' '$ROOT/bin/classify.sh' --prompt 'implement a new /health endpoint and add tests for it'"
  [ "$status" -eq 0 ]
  [ ! -f "$tmproot/classifications.jsonl" ]

  rm -rf "$tmproot"
}

# --- config: effort keys (effort_signals, effort_variants, effort_output_multiplier) ----------

@test "config: effort keys are present and well-formed" {
  command -v jq >/dev/null 2>&1 || skip "jq not installed"
  run jq -e '.effort_signals.up and .effort_signals.down' "$ROOT/config/rules.json"
  [ "$status" -eq 0 ]
  run jq -e '.effort_variants.hard.medium.agent == "deep-opus-medium"
            and .effort_variants.standard.high.agent == "worker-sonnet-high"' "$ROOT/config/router.config.json"
  [ "$status" -eq 0 ]
  run jq -e '.stats.effort_output_multiplier.high == 1.0' "$ROOT/config/router.config.json"
  [ "$status" -eq 0 ]
}

@test "config: variant agent files exist with pinned model+effort" {
  grep -q 'model: opus'   "$ROOT/agents/deep-opus-medium.md"
  grep -q 'effort: medium' "$ROOT/agents/deep-opus-medium.md"
  grep -q 'model: sonnet' "$ROOT/agents/worker-sonnet-high.md"
  grep -q 'effort: high'  "$ROOT/agents/worker-sonnet-high.md"
}

# --- classify.sh: effort modulation (orthogonal to tier) --------------------------------------

_classify_hook() {  # $1=prompt  -> prints ledger path contents
  command -v jq >/dev/null 2>&1 || skip "jq not installed"
  local tmproot="$BATS_TMPDIR/router-root-$$-$RANDOM"
  mkdir -p "$tmproot/config"
  jq --arg lp "$tmproot/ledger.jsonl" '.telemetry.ledger_path = $lp' "$ROOT/config/router.config.json" \
    > "$tmproot/config/router.config.json"
  cp "$ROOT/config/rules.json" "$tmproot/config/rules.json"
  CLAUDE_PLUGIN_ROOT="$tmproot" "$ROOT/bin/classify.sh" >/dev/null <<EOF
{"session_id":"t","prompt":"$1"}
EOF
  cat "$tmproot/classifications.jsonl" 2>/dev/null
  rm -rf "$tmproot"
}

@test "effort: down signal on a hard prompt routes deep-opus-medium" {
  run _classify_hook "quickly debug why this deadlock happens intermittently"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.effort=="medium" and .effort_default=="high" and .effort_signal=="down" and .effort_enforced==true and .agent=="deep-opus-medium"'
}

@test "effort: up signal on a standard prompt routes worker-sonnet-high" {
  run _classify_hook "carefully add tests for the JSON parser"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.effort=="high" and .effort_default=="medium" and .effort_signal=="up" and .effort_enforced==true and .agent=="worker-sonnet-high"'
}

@test "effort: conflicting up+down cancels to tier default (no variant)" {
  run _classify_hook "quickly but carefully add tests for the JSON parser"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.effort=="medium" and .effort_signal=="none" and .effort_enforced==false'
}

@test "effort: up on a complex prompt with no variant keeps default, logs the signal" {
  run _classify_hook "carefully design a novel architecture from scratch for this ambiguous system"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.effort=="xhigh" and .effort_signal=="up" and .effort_enforced==false'
}

@test "effort: 'just a' does not falsely match inside 'adjust a' (no false downgrade)" {
  run _classify_hook "debug the intermittent deadlock, adjust a lock ordering assumption"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.tier=="hard" and .effort_signal=="none" and .effort=="high"'
}

@test "effort: 'roughly' does not falsely match inside 'thoroughly' (up signal survives)" {
  run _classify_hook "thoroughly add tests for the JSON parser"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.tier=="standard" and .effort_signal=="up" and .agent=="worker-sonnet-high"'
}
