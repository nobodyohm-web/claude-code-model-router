#!/usr/bin/env bats
# Hermetic: every test runs in its own CLAUDE_CONFIG_DIR and never touches the real ~/.claude.

bats_require_minimum_version 1.5.0

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  export CLAUDE_CONFIG_DIR="$BATS_TEST_TMPDIR/claude home"   # the space is deliberate
  mkdir -p "$CLAUDE_CONFIG_DIR/router" "$CLAUDE_CONFIG_DIR/projects/p"
  DATA="$CLAUDE_CONFIG_DIR/router"
  unset CLAUDE_PLUGIN_ROOT MODEL_ROUTER_CONFIG ANTHROPIC_API_KEY
}

tier() { run "$ROOT/bin/classify.sh" --prompt "$1"; [ "$status" -eq 0 ]; [ "$output" = "$2" ] || { echo "$1 -> $output, expected $2"; return 1; }; }
hook() { jq -nc --arg p "$1" '{session_id: "s1", prompt: $p}' | "$ROOT/bin/classify.sh"; }
last() { tail -n 1 "$DATA/$1" | jq -e "$2"; }
user_config() { printf '%s' "$1" > "$DATA/config.json"; }

# --- classifier ---------------------------------------------------------------------------------

@test "classify: English prompts, one per tier" {
  tier "where is the auth token validated" search
  tier "rename the variable userId to accountId across auth.ts" mechanical
  tier "implement a new /health endpoint and add tests for it" standard
  tier "why does checkout occasionally hit a race condition under load" hard
  tier "think hard: rearchitect the whole billing system from scratch" complex
}

@test "classify: French prompts, one per tier" {
  tier "où est validé le token d'authentification" search
  tier "renomme la variable userId en accountId" mechanical
  tier "implémente un nouvel endpoint de santé et ajoute des tests" standard
  tier "pourquoi ce test échoue par intermittence" hard
  tier "propose une nouvelle architecture pour tout le module de paiement, avec un plan de migration" complex
}

@test "classify: accents match without a UTF-8 locale, in capitals too" {
  export LC_ALL=C
  tier "où est validé le token d'authentification" search
  tier "OÙ EST VALIDÉ LE TOKEN D'AUTHENTIFICATION" search
}

@test "classify: short, unclear, slash-command and system prompts are ambiguous" {
  tier "hi" ambiguous
  tier "" ambiguous
  tier "tell me something nice about this project" ambiguous
  tier "/review where is the auth token validated" ambiguous
  tier "<task-notification> find all the usages of foo </task-notification>" ambiguous
}

@test "classify: patterns start at a word boundary" {
  tier "the prename step and the regrepping are fine as they are" ambiguous
}

@test "classify: a very long prompt is handled" {
  long="$(printf 'lorem ipsum %.0s' $(seq 1 20000))"
  run bash -c 'jq -nc --arg p "$0" "{prompt: \$p}" | "$1/bin/classify.sh"' "${long:0:90000}" "$ROOT"
  [ "$status" -eq 0 ]
}

# Prompts the model never saw. The Gemma file comes from another model family than the training data.
@test "classify: held-out prompts, at least 90% right hints, few missed" {
  while read -r file found; do
    jq -n -L "$ROOT/bin" --argjson found "$found" 'include "features"; input as $m
      | [ inputs | .label as $l | (.prompt | predict($m)[0]) | { l: $l, t: (if .p >= 0.6 and .class != "none" then .class else null end) } ] as $r
      | ($r | map(select(.t)) | length) as $hints | ($r | map(select(.t == .l)) | length) as $right
      | [$hints, $right, ($r | map(select(.l != "none")) | length)] | debug | $right / $hints >= 0.9 and $right / .[2] >= $found' \
      "$ROOT/config/model.json" "$ROOT/tools/corpus/$file" | grep -q true
  done <<< $'held-out.jsonl 0.85\nheld-out-gemma.jsonl 0.7'
}

@test "hook: a clear prompt gets a hint and a ledger line" {
  run hook "implement a new /health endpoint and add tests for it"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.hookSpecificOutput.hookEventName == "UserPromptSubmit" and (.hookSpecificOutput.additionalContext | contains("`worker-sonnet` (sonnet · medium)"))'
  last classifications.jsonl '.tier == "standard" and .session == "s1" and (has("prompt") | not)'
}

@test "hook: with the plugin, hints name the namespaced agent" {
  export CLAUDE_PLUGIN_ROOT="$ROOT"
  run hook "where is the auth token validated"
  [[ "$output" == *'`model-router:Explore`'* ]]
}

@test "hook: broken input, broken user config and missing jq never block" {
  run bash -c "printf 'not json' | '$ROOT/bin/classify.sh'"
  [ "$status" -eq 0 ]; [ -z "$output" ]
  user_config '{ broken'
  tier "where is the auth token validated" search
  command() { [ "${2:-}" = jq ] && return 1; builtin command "$@"; }; export -f command   # hide jq
  run "$ROOT/bin/classify.sh" --prompt "where is the auth token validated"
  [ "$status" -eq 0 ]; [ "$output" = "ambiguous" ]
}

@test "CLI mode writes no ledger" {
  tier "where is the auth token validated" search
  [ ! -e "$DATA/classifications.jsonl" ]
}

@test "effort: signals move the effort by one step" {
  hook "quickly debug why this deadlock happens intermittently" >/dev/null
  last classifications.jsonl '.agent == "deep-opus-medium" and .effort == "medium" and .effort_default == "high" and .effort_signal == "down" and .effort_enforced'
  hook "carefully add tests for the JSON parser" >/dev/null
  last classifications.jsonl '.agent == "worker-sonnet-high" and .effort == "high" and .effort_signal == "up"'
  hook "quickly but carefully add tests for the JSON parser" >/dev/null
  last classifications.jsonl '.agent == "worker-sonnet" and .effort_signal == "none"'
  hook "carefully design a novel architecture from scratch for this ambiguous system" >/dev/null
  last classifications.jsonl '.effort == "xhigh" and .effort_signal == "up" and (.effort_enforced | not)'
  hook "find out why two workers deadlock when I adjust a lock timeout" >/dev/null
  last classifications.jsonl '.tier == "hard" and .effort_signal == "none"'
}

# --- user config: "false" really disables -------------------------------------------------------

@test "config: every switch can be turned off" {
  user_config '{"classifier": {"enabled": false}}'
  run hook "where is the auth token validated"; [ -z "$output" ]; [ ! -e "$DATA/classifications.jsonl" ]
  user_config '{"classifier": {"inject_hint": false}}'
  run hook "where is the auth token validated"; [ -z "$output" ]; [ -s "$DATA/classifications.jsonl" ]
  rm "$DATA/classifications.jsonl"
  user_config '{"telemetry": {"enabled": false}}'
  run hook "where is the auth token validated"; [ -n "$output" ]; [ ! -e "$DATA/classifications.jsonl" ]
  jq -nc '{session_id: "s1", agent_id: "a", agent_type: "quick-haiku"}' | "$ROOT/bin/log-run.sh"
  [ ! -e "$DATA/runs.jsonl" ]
}

@test "fallback: off by default, and decides when enabled" {
  mkdir "$BATS_TEST_TMPDIR/fake"
  printf '#!/usr/bin/env bash\ncat > "%s/sent.json"\necho '"'"'{"content":[{"type":"thinking","thinking":"hard?"},{"type":"text","text":"Standard"}]}'"'"'\n' "$BATS_TEST_TMPDIR" > "$BATS_TEST_TMPDIR/fake/curl"
  chmod +x "$BATS_TEST_TMPDIR/fake/curl"
  export PATH="$BATS_TEST_TMPDIR/fake:$PATH" ANTHROPIC_API_KEY=test
  tier "the login page and the session cookie" ambiguous
  [ ! -e "$BATS_TEST_TMPDIR/sent.json" ]
  user_config '{"classifier": {"haiku_fallback": true}}'
  tier "the login page and the session cookie" standard
  jq -e '.model == "claude-haiku-5-5" and .messages[0].content == "the login page and the session cookie"' "$BATS_TEST_TMPDIR/sent.json"
}

# --- Windows ------------------------------------------------------------------------------------

@test "windows: a jq that ends its lines with CR changes nothing" {
  mkdir "$BATS_TEST_TMPDIR/crlf"
  printf '#!/usr/bin/env bash\nset -o pipefail\n"%s" "$@" | sed "s/$/$(printf "\\r")/"\n' "$(command -v jq)" > "$BATS_TEST_TMPDIR/crlf/jq"
  chmod +x "$BATS_TEST_TMPDIR/crlf/jq"
  export PATH="$BATS_TEST_TMPDIR/crlf:$PATH"
  [ "$(jq -n '1' | od -An -c | tr -d ' ')" = '1\r\n' ]
  tier "where is the trust score computed, grep for it" search
  tier "implement a new /health endpoint and add tests for it" standard
  hook "where is the auth token validated" >/dev/null
  run ! grep -q $'\r' "$DATA/classifications.jsonl"
}

# --- measured runs ------------------------------------------------------------------------------

line() { jq -nc --arg id "$1" --arg m "$2" --argjson u "$3" --argjson side "${4:-true}" '{isSidechain: $side, message: {id: $id, model: $m, usage: $u}}'; }
stop() { jq -nc --arg a "$1" --arg t "$2" --arg id "${3:-a1}" '{session_id: "s1", agent_id: $id, agent_type: $a, agent_transcript_path: $t, effort: {level: "low"}}' | "$ROOT/bin/log-run.sh"; }

@test "log-run: measures each message once, for plugin and manual agent names" {
  t="$BATS_TEST_TMPDIR/agent.jsonl"
  { line m1 claude-haiku-5-5 '{"input_tokens": 10, "output_tokens": 1, "cache_creation_input_tokens": 100, "cache_creation": {"ephemeral_1h_input_tokens": 40}}'
    line m1 claude-haiku-5-5 '{"input_tokens": 10, "output_tokens": 5, "cache_creation_input_tokens": 100, "cache_creation": {"ephemeral_1h_input_tokens": 40}}'
    echo 'broken line'
    line m2 claude-haiku-5-5 '{"input_tokens": 2, "output_tokens": 7, "cache_read_input_tokens": 110}'; } > "$t"
  stop model-router:quick-haiku "$t"
  last runs.jsonl '.tier == "mechanical" and .agent == "quick-haiku" and .effort == "low"'
  last runs.jsonl '.usage == [{model: "claude-haiku-5-5", long: false, requests: 2, input: 12, cache_read: 110, cache_write: 60, cache_write_1h: 40, output: 12}]'
  stop deep-opus-medium "$t"; last runs.jsonl '.tier == "hard"'
  stop web-fetch "$BATS_TEST_TMPDIR/none.jsonl"; last runs.jsonl '.tier == "other" and .usage == []'
  run bash -c "echo broken | '$ROOT/bin/log-run.sh'"; [ "$status" -eq 0 ]
}

@test "stats: exact cost, long prompts, resumed agents, unknown models" {
  t="$BATS_TEST_TMPDIR/agent.jsonl"
  line m1 claude-sonnet-5-6 '{"input_tokens": 50000, "output_tokens": 10000}' > "$t"; stop worker-sonnet "$t" a1
  line m2 claude-sonnet-5-6 '{"input_tokens": 50000, "output_tokens": 10000}' >> "$t"; sleep 1; stop worker-sonnet "$t" a1
  line m3 claude-haiku-5-5 '{"input_tokens": 200000, "output_tokens": 0}' > "$t"; stop Explore "$t" a2
  line m4 claude-next-9 '{"input_tokens": 1000, "output_tokens": 10}' > "$t"; stop other "$t" a3
  line x claude-opus-5-6 '{"input_tokens": 1000000, "output_tokens": 0}' false > "$CLAUDE_CONFIG_DIR/projects/p/s1.jsonl"
  line x claude-opus-5-6 '{"input_tokens": 1000000, "output_tokens": 0}' false >> "$CLAUDE_CONFIG_DIR/projects/p/s1.jsonl"
  echo '{"event":"dispatch","session":"s1","tier":"standard"}' > "$DATA/dispatches.jsonl"
  echo 'damaged' >> "$DATA/runs.jsonl"
  run "$ROOT/bin/router-stats.sh" --session s1 --json
  [ "$status" -eq 0 ]
  near() { echo "$output" | jq -e --argjson v "$2" "($1) - \$v | fabs < 0.000001"; }
  near '.subagents.rows[] | select(.agent == "worker-sonnet") | .cost' 0.4          # 100k x $2 + 20k x $10
  near '.subagents.rows[] | select(.agent == "Explore") | .cost' 0.1                # 200k x $0.50, long-prompt price
  near '.subagents.at_baseline' 1.6                                                 # 0.8 + 0.8 on Opus
  near '.subagents.saved' 1.1
  near '.main_loop[0].cost' 4                                                       # repeated line counted once
  echo "$output" | jq -e '.subagents.runs == 3 and .subagents.earlier_unmeasured == 1 and (.subagents.rows[] | select(.model == "claude-next-9") | .cost == null)'
  run "$ROOT/bin/router-stats.sh" --session s1
  [[ "$output" == *"Saved: \$1.10"* ]]; [[ "$output" == *"no price"* ]]
}

@test "stats: an empty install gives a readable report" {
  run "$ROOT/bin/router-stats.sh" --session none
  [ "$status" -eq 0 ]; [[ "$output" == *"nothing measured yet"* ]]
}

# --- policy at session start --------------------------------------------------------------------

@test "session-start: adds the policy in the chosen language, with plugin names" {
  export CLAUDE_PLUGIN_ROOT="$ROOT"
  run "$ROOT/bin/session-start.sh"
  echo "$output" | jq -e '.hookSpecificOutput.additionalContext | contains("`model-router:Explore`") and contains("Model router")'
  user_config '{"locale": "fr"}'
  run "$ROOT/bin/session-start.sh"; [[ "$output" == *"Routeur de mod"* ]]
  user_config '{"inject_policy": false}'
  run "$ROOT/bin/session-start.sh"; [ "$status" -eq 0 ]; [ -z "$output" ]
}

# --- install and uninstall ----------------------------------------------------------------------

@test "install: upgrades version 2, keeps the user's settings, and can be undone" {
  S="$CLAUDE_CONFIG_DIR/settings.json"; M="$CLAUDE_CONFIG_DIR/CLAUDE.md"
  jq -n --arg b "$CLAUDE_CONFIG_DIR/model-router/bin" '{model: "sonnet", env: {ANTHROPIC_DEFAULT_HAIKU_MODEL: "claude-haiku-4-5", KEEP: "1"}, hooks: {
    PreToolUse: [{matcher: "Task", hooks: [{type: "command", command: ($b + "/log-dispatch.sh")}]}, {matcher: "Bash", hooks: [{type: "command", command: "mine.sh"}]}],
    UserPromptSubmit: [{hooks: [{type: "command", command: ($b + "/classify.sh")}]}]}}' > "$S"
  printf '# Mine\n\n<!-- model-router:begin (old) -->\nold policy\n<!-- model-router:end -->\n\n# Also mine\n' > "$M"
  run "$ROOT/install.sh"; [ "$status" -eq 0 ]
  run "$ROOT/install.sh" --locale fr; [ "$status" -eq 0 ]
  jq -e '.model == "sonnet" and .env == {KEEP: "1"} and (.hooks.UserPromptSubmit | length) == 1 and (.hooks.SubagentStop | length) == 1
         and [.hooks.PreToolUse[].hooks[].command] == ["mine.sh"]' "$S"
  [ "$(grep -c 'model-router:begin' "$M")" -eq 1 ]; grep -q "Routeur de mod" "$M"; run ! grep -q "old policy" "$M"
  grep -q "# Mine" "$M"; grep -q "# Also mine" "$M"
  run ! grep -q 'CLAUDE_PLUGIN_ROOT' "$CLAUDE_CONFIG_DIR/skills/router-stats/SKILL.md"
  # The installed hook command runs as written, even though its path contains a space.
  cmd="$(jq -r '.hooks.UserPromptSubmit[0].hooks[0].command' "$S" | tr -d '\r')"
  run bash -c "echo '{\"prompt\":\"where is the auth token validated\"}' | $cmd"; [[ "$output" == *'`Explore`'* ]]
  "$ROOT/install.sh" --profile balanced >/dev/null; jq -e '.model == "sonnet"' "$S"
  "$ROOT/install.sh" --profile quality-first >/dev/null; jq -e '.model == "opus"' "$S"
  run "$ROOT/uninstall.sh"; [ "$status" -eq 0 ]
  jq -e '(.hooks | keys) == ["PreToolUse"] and .env.KEEP == "1"' "$S"
  [ -z "$(ls "$CLAUDE_CONFIG_DIR/agents")" ]; [ ! -e "$CLAUDE_CONFIG_DIR/model-router" ]
  grep -q "# Also mine" "$M"; run ! grep -q "model-router" "$M"
}

@test "install: refuses broken settings and unknown options without writing" {
  echo '{ broken' > "$CLAUDE_CONFIG_DIR/settings.json"
  run "$ROOT/install.sh"; [ "$status" -eq 1 ]; [ ! -e "$CLAUDE_CONFIG_DIR/model-router" ]
  run "$ROOT/install.sh" --profile nope; [ "$status" -eq 1 ]
  run "$ROOT/install.sh" --nope; [ "$status" -eq 2 ]
  rm "$CLAUDE_CONFIG_DIR/settings.json"
  run "$ROOT/install.sh" --dry-run; [ "$status" -eq 0 ]; [ ! -e "$CLAUDE_CONFIG_DIR/model-router" ]
}

# --- consistency --------------------------------------------------------------------------------

@test "config: agents, config and versions agree" {
  while IFS=' ' read -r agent model effort; do
    grep -q "^name: $agent\$" "$ROOT/agents/$agent.md"; grep -q "^model: $model\$" "$ROOT/agents/$agent.md"; grep -q "^effort: $effort\$" "$ROOT/agents/$agent.md"
  done < <(jq -r '(.tiers[], .effort_variants[][]) | "\(.agent) \(.model) \(.effort)"' "$ROOT/config/router.config.json" | tr -d '\r')
  jq -e '.pricing_usd_per_mtok[.stats.baseline_model] and .pricing_usd_per_mtok[.classifier.fallback_model]' "$ROOT/config/router.config.json"
  v="$(jq -r .version "$ROOT/.claude-plugin/plugin.json" | tr -d '\r')"
  jq -e --arg v "$v" '.metadata.version == $v and .plugins[0].version == $v' "$ROOT/.claude-plugin/marketplace.json"
  grep -q "^## \[$v\]" "$ROOT/CHANGELOG.md"
}

@test "docs: prompts and policies name no model version" {
  run ! grep -rnE '(Haiku|Sonnet|Opus|Fable) [0-9]' "$ROOT/agents" "$ROOT/skills" "$ROOT/locales"
}

@test "rules: every pattern is valid and lower case" {
  jq -e '[.rules[].patterns[], .effort_signals[][]] | all(. as $p | try ("x" | test("(?:" + $p + ")"; "i") | true) catch false)' "$ROOT/config/rules.json"
}
