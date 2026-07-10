# Effort Decoupling & Measurement Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give the router an effort lever orthogonal to the tier — the classifier suggests an effort modulation (±1), two variant agents enforce it where it pays, and the effort is logged and shown in `/router-stats`.

**Architecture:** Additive changes to the three shell scripts (`classify.sh`, `log-dispatch.sh`, `router-stats.sh`), driven entirely by new config keys (`effort_signals`, `effort_variants`, `stats.effort_output_multiplier`). Two new agent markdown files. Fully backward-compatible: every new key has a default and every script tolerates its absence (fail-open).

**Tech Stack:** POSIX-ish bash + jq; bats for tests; JSON config. macOS/Linux.

## Global Constraints

- `classify.sh` is **fail-open**: any error, missing key, or missing dep → no hint, clean `exit 0`. Never `set -e`. Effort logic must not break this.
- `log-dispatch.sh` never blocks a tool call; always `exit 0`.
- All new config keys are optional with built-in script defaults; old ledger rows without effort fields must still price.
- Effort scale (ranks): `low=0 · medium=1 · high=2 · xhigh=3 · max=4`.
- Tier default efforts (already in config, do not change): search=low, mechanical=low, standard=medium, hard=high, complex=xhigh.
- Shell style: quote expansions; `# shellcheck disable=SC2088` above any line where `~` is a jq default string expanded later via `${var/#\~/$HOME}`.
- English for code, identifiers, docstrings, commit messages.
- Keep CI green: `shellcheck -S error bin/*.sh` (the CI severity — info/warning notes like SC2012/SC2088 do NOT fail CI, only `error` does) and `bats tests/router.bats`.
- Run all commands from repo root: `~/Desktop/Root/claude-code-model-router`.

---

### Task 1: Config foundation + variant agents

**Files:**
- Modify: `config/rules.json` (add `effort_signals`)
- Modify: `config/router.config.json` (add `effort_variants`, `stats.effort_output_multiplier`)
- Modify: `config/router.config.schema.json` (document the three keys)
- Create: `agents/deep-opus-medium.md`
- Create: `agents/worker-sonnet-high.md`

**Interfaces:**
- Produces:
  - `.effort_signals.up[]` / `.effort_signals.down[]` — POSIX ERE strings (in `rules.json`)
  - `.effort_variants[tier][effortName] = {agent, model, effort}` (in `router.config.json`)
  - `.stats.effort_output_multiplier[effortName] = number` (in `router.config.json`)
  - Agents `deep-opus-medium` (opus·medium), `worker-sonnet-high` (sonnet·high)

- [ ] **Step 1: Write the failing test**

Add to `tests/router.bats`:

```bash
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
```

- [ ] **Step 2: Run to verify it fails**

Run: `bats tests/router.bats -f "effort keys"`
Expected: FAIL (`.effort_signals` is null).

- [ ] **Step 3: Add `effort_signals` to `config/rules.json`**

Insert as a top-level sibling of `"rules"` (after the closing `]` of `rules`, before the final `}`):

```json
  ,"effort_signals": {
    "up": [
      "soigneusement", "en profondeur", "minutieu(x|se)", "exhausti(f|ve)",
      "sois (bien )?rigoureux", "ne rate rien", "prends ton temps",
      "thoroughly", "carefully", "be rigorous", "in depth", "leave nothing", "exhaustive"
    ],
    "down": [
      "rapidement", "vite fait", "juste un(e)?", "en gros", "grosso modo", "sans trop",
      "quick(ly)?", "just a", "roughly", "a quick", "don'?t overthink"
    ]
  }
```

- [ ] **Step 4: Add `effort_variants` and `effort_output_multiplier` to `config/router.config.json`**

Add `effort_variants` as a top-level key (e.g. after the `tiers` block):

```json
  "effort_variants": {
    "hard":     { "medium": { "agent": "deep-opus-medium",   "model": "claude-opus-4-8", "effort": "medium" } },
    "standard": { "high":   { "agent": "worker-sonnet-high", "model": "claude-sonnet-5", "effort": "high" } }
  },
```

Add `effort_output_multiplier` inside the existing `"stats"` object (sibling of `est_tokens_per_dispatch`):

```json
    "effort_output_multiplier": { "low": 0.4, "medium": 0.6, "high": 1.0, "xhigh": 1.4, "max": 1.8 },
```

- [ ] **Step 5: Document keys in `config/router.config.schema.json`**

Under `properties.stats.properties` add:

```json
        "effort_output_multiplier": { "type": "object", "additionalProperties": { "type": "number" } }
```

Add a top-level property (sibling of `tiers`):

```json
    "effort_variants": {
      "type": "object",
      "additionalProperties": {
        "type": "object",
        "additionalProperties": {
          "type": "object",
          "properties": {
            "agent":  { "type": "string" },
            "model":  { "type": "string" },
            "effort": { "type": "string" }
          }
        }
      }
    },
```

And document `effort_signals` in the rules schema file if one constrains `rules.json` (it does not in this repo — `rules.json` has no schema; skip if absent).

- [ ] **Step 6: Create `agents/deep-opus-medium.md`**

```markdown
---
name: deep-opus-medium
description: Strong-tier model (Opus) on a tightened reasoning budget (medium effort) — for hard-but-well-scoped work where a full high-effort pass is overkill. Escalate to deep-opus (high) before bumping the model.
model: opus
effort: medium
color: orange
---

You are the strong-reasoning model on a **deliberately tightened budget** (Opus 4.8, medium effort).

- Use for hard problems that are already well-scoped: the answer is knowable and a full high-effort pass would burn tokens for little gain.
- Still verify before concluding — form a hypothesis, check it — just don't over-explore.
- If the problem turns out deeper than scoped, hand up to `deep-opus` (Opus·high) first; escalate the model to `deep-fable` only if it is genuinely novel/open-ended.
- Report the reasoning, not just the conclusion.
```

- [ ] **Step 7: Create `agents/worker-sonnet-high.md`**

```markdown
---
name: worker-sonnet-high
description: Standard-tier model (Sonnet) at raised effort (high) — for delicate/tricky standard work that deserves more reasoning without paying for a bigger model. Escalate to deep-opus if it needs cross-file architecture.
model: sonnet
effort: high
color: green
---

You are the standard implementation model at **raised effort** (Sonnet 5, high effort).

- Use for standard-sized work that is delicate or subtle enough to warrant more reasoning, but does not need a larger model.
- Write or fix tests, implement self-contained slices, refactor within a known pattern — with extra care.
- If the task turns out to need multi-file architecture or a subtle cross-module root cause, escalate to `deep-opus` rather than grinding.
- Report what you changed and why.
```

- [ ] **Step 8: Validate JSON and run the tests**

Run:
```bash
for f in config/rules.json config/router.config.json config/router.config.schema.json; do jq empty "$f" || echo "BAD: $f"; done
bats tests/router.bats -f "config:"
```
Expected: no `BAD:` lines; both `config:` tests PASS.

- [ ] **Step 9: Commit**

```bash
git add config/ agents/deep-opus-medium.md agents/worker-sonnet-high.md tests/router.bats
git commit -m "Add effort config foundation and two effort-variant agents

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 2: Effort modulation + variant resolution in `classify.sh`

**Files:**
- Modify: `bin/classify.sh`
- Test: `tests/router.bats`

**Interfaces:**
- Consumes: `.effort_signals` (rules), `.effort_variants`, `.tiers[t].effort` (config) from Task 1.
- Produces: classification ledger rows now carry `effort`, `effort_default`, `effort_signal` (`up|down|none`), `effort_enforced` (bool); the injected hint names `(<model> · <effort>)` and the resolved (possibly variant) agent.

- [ ] **Step 1: Write the failing tests**

Add to `tests/router.bats` (hermetic helper mirrors the existing classification-ledger test):

```bash
# helper: run classify.sh in hook mode against an isolated config, echo the classifications ledger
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
```

- [ ] **Step 2: Run to verify they fail**

Run: `bats tests/router.bats -f "effort:"`
Expected: FAIL (ledger has no `effort_default` field yet).

- [ ] **Step 3: Add effort helpers and computation to `bin/classify.sh`**

Immediately **after** the line that finalizes the tier decision and the optional Haiku fallback block (i.e. right before the existing `# Record the decision ... log_classify ...`), insert:

```bash
# --- effort modulation (orthogonal to tier) --------------------------------------------------
# scale: low=0 medium=1 high=2 xhigh=3 max=4. A single net step in [-1,+1].
_erank() { case "$1" in low) echo 0;; medium) echo 1;; high) echo 2;; xhigh) echo 3;; max) echo 4;; *) echo -1;; esac; }
_ename() { case "$1" in 0) echo low;; 1) echo medium;; 2) echo high;; 3) echo xhigh;; 4) echo max;; *) echo "";; esac; }

# defaults; only meaningful when a concrete tier was decided
eff_default=""; eff_final=""; eff_signal="none"; eff_enforced="false"
r_agent="$agent"; r_model="$model"   # $agent/$model already resolved from the tier below in the hint block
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
```

- [ ] **Step 4: Extend `log_classify()` to record the effort fields**

Replace the `jq -nc ...` line inside `log_classify()` (the one that builds the classify record) with:

```bash
  jq -nc --arg ts "$ts" --arg s "$SESSION" --arg t "$tier" --arg m "$r_model" --arg a "$r_agent" \
         --arg c "${#PROMPT}" --arg e "${eff_out:-}" --arg ed "${eff_default_out:-}" \
         --arg es "$eff_signal" --arg en "$eff_enforced" \
    '{ts:$ts,session:$s,event:"classify",tier:$t,model:$m,agent:$a,chars:($c|tonumber),
      effort:$e,effort_default:$ed,effort_signal:$es,effort_enforced:($en=="true")}' >> "$clog" 2>/dev/null || true
```

Note: `log_classify` currently derives `model`/`agent` from `$tier`; it now uses the resolved `$r_model`/`$r_agent` globals set in Step 3 (they fall back to the tier values). For the `ambiguous` path (`decided` empty), `$r_model`/`$r_agent` stay empty and the effort fields are empty strings — acceptable.

- [ ] **Step 5: Enrich the injected hint**

In the hint-emission block, change the message to name model + effort and the resolved agent. Replace the existing `hint="..."` assignment with:

```bash
hint="Model-router hint: this request looks like ${label} → ${verb/$agent/$r_agent} (${r_model} · ${eff_out:-$eff_default}). This is a heuristic suggestion — follow the model-router policy and ignore it if it's wrong."
```

If the current code builds `verb` from `$agent`, set `agent="$r_agent"` before that block instead of the `${verb/...}` substitution — whichever is cleaner in the actual file. The goal: the hint's agent and `(model · effort)` reflect the resolved variant.

- [ ] **Step 6: Run the effort tests**

Run: `bats tests/router.bats -f "effort:"`
Expected: all four PASS.

- [ ] **Step 7: Run the full suite + shellcheck (no regressions)**

Run:
```bash
shellcheck bin/classify.sh
bats tests/router.bats
```
Expected: shellcheck clean; all tests PASS (existing tier/ambiguous/logging tests unaffected).

- [ ] **Step 8: Commit**

```bash
git add bin/classify.sh tests/router.bats
git commit -m "classify.sh: decouple effort from tier (±1 modulation + variant resolution)

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 3: Effort logging + variant reverse-lookup in `log-dispatch.sh`

**Files:**
- Modify: `bin/log-dispatch.sh`
- Test: `tests/router.bats`

**Interfaces:**
- Consumes: `.tiers[].agent`, `.effort_variants[*][*]` (config).
- Produces: `dispatches.jsonl` rows now include `effort`; variant agents resolve to their real `tier`/`model`/`effort`.

- [ ] **Step 1: Write the failing test**

Add to `tests/router.bats`:

```bash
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
```

- [ ] **Step 2: Run to verify it fails**

Run: `bats tests/router.bats -f "variant agent logs effort"`
Expected: FAIL (`deep-opus-medium` resolves to `custom`, no `effort` field).

- [ ] **Step 3: Resolve tier/model/effort from both tables**

In `bin/log-dispatch.sh`, replace the two lines that compute `tier` and `model` with a single combined resolution:

```bash
# map agent -> tier/model/effort via config: search .tiers first, then .effort_variants; fall back to custom
resolve="$(jq -c --arg a "$subagent" '
  ( [ .tiers | to_entries[] | select(.value.agent==$a) | {tier:.key, model:.value.model, effort:(.value.effort // "")} ]
  + [ (.effort_variants // {}) | to_entries[] as $t | $t.value | to_entries[]
      | select(.value.agent==$a) | {tier:$t.key, model:.value.model, effort:(.value.effort // "")} ]
  ) | (first // {tier:"custom", model:"unknown", effort:""})' "$CONFIG" 2>/dev/null || echo '{"tier":"custom","model":"unknown","effort":""}')"
tier="$(printf '%s' "$resolve" | jq -r '.tier' 2>/dev/null || echo custom)"
model="$(printf '%s' "$resolve" | jq -r '.model' 2>/dev/null || echo unknown)"
effort="$(printf '%s' "$resolve" | jq -r '.effort' 2>/dev/null || echo "")"
```

- [ ] **Step 4: Add `effort` to the ledger record**

Replace the final `jq -nc ... >> "$ledger"` line with:

```bash
jq -nc --arg ts "$ts" --arg s "$session" --arg a "$subagent" --arg t "$tier" --arg m "$model" --arg e "$effort" \
  '{ts:$ts,session:$s,event:"dispatch",subagent_type:$a,tier:$t,model:$m,effort:$e}' >> "$ledger" 2>/dev/null || true
```

- [ ] **Step 5: Run the test + shellcheck**

Run:
```bash
shellcheck bin/log-dispatch.sh
bats tests/router.bats -f "log-dispatch"
```
Expected: shellcheck clean; both log-dispatch tests PASS (the existing Explore test still logs `tier:search`, now also `effort:low`).

- [ ] **Step 6: Commit**

```bash
git add bin/log-dispatch.sh tests/router.bats
git commit -m "log-dispatch.sh: resolve effort-variant agents and log their effort

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 4: Effort in `/router-stats` — column, distribution, effort-aware savings

**Files:**
- Modify: `bin/router-stats.sh`
- Test: `tests/router.bats`

**Interfaces:**
- Consumes: `dispatches.jsonl` (`.effort`), `classifications.jsonl` (`.effort`, `.effort_signal`, `.effort_enforced`), `.stats.effort_output_multiplier` (config).
- Produces: JSON report gains `dispatches.rows[].effort`, `effort_distribution` block, and an effort-adjusted `est_saved`.

- [ ] **Step 1: Write the failing tests**

Add to `tests/router.bats`:

```bash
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
```

Note: same model, same tier — the ONLY difference is effort, so a positive delta proves the multiplier is wired in. (`deep-opus-medium` on Opus saves vs an Opus·high baseline because medium output is cheaper.)

- [ ] **Step 2: Run to verify they fail**

Run: `bats tests/router.bats -f "router-stats: (carries effort|lower effort)"`
Expected: FAIL (`.effort` absent on rows; savings identical).

- [ ] **Step 3: Group dispatch rows by tier+model+effort**

In `bin/router-stats.sh`, change the `disp_rows` jq so the group key and row include effort:

```bash
  disp_rows="$(jq -s --arg scope "$SCOPE" --arg sid "$SESSION" '
    (if $scope=="session" and $sid!="" then map(select(.session==$sid)) else . end)
    | map(select(.event=="dispatch"))
    | group_by([.tier, .model, (.effort // "")])
    | map({tier: .[0].tier, model: (.[0].model // "?"), effort: (.[0].effort // ""), count: length})
    | sort_by(-.count)' "$LEDGER" 2>/dev/null || echo '[]')"
```

- [ ] **Step 4: Fold the effort multiplier into the savings math**

In the report `jq -n` block, extend the cost helper and per-row saving. Replace the `def cost(...)` and the `est_saved` computation with:

```jq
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
```

The baseline keeps `high` effort (`$bom`), so `est_saved` now reflects both a cheaper model and a lighter effort. Rows without effort default to `high` (multiplier 1.0) → identical to pre-change pricing for old ledgers.

- [ ] **Step 5: Add the effort-distribution block from the classifications ledger**

After `clf_rows` is built, add an aggregate and include it in the report. Compute in shell:

```bash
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
```

Pass it into the `jq -n` report via `--argjson eff "$eff_dist"` and add `effort_distribution: $eff` to the output object.

- [ ] **Step 6: Render the effort section in the text report**

In the text-rendering jq, after the dispatch table block, add the effort column to the dispatch rows (append `+ "  " + (.effort // "-")` to each row line and an `effort` header), and add a new section:

```jq
  "",
  "Effort distribution (from classify.sh — the effort routed per request):",
  ( if ((.effort_distribution.total // 0) == 0) then "  (no classifications logged yet)"
    else ( (.effort_distribution.by_effort[] | "  " + ((.effort // "-")|pad(12)) + ((.count|tostring)|pad(8))),
           ("  " + ("modulated"|pad(12)) + ((.effort_distribution.modulated|tostring)|pad(8))
                 + "(" + (.effort_distribution.up|tostring) + " up / " + (.effort_distribution.down|tostring)
                 + " down, " + (.effort_distribution.enforced|tostring) + " enforced)") )
    end ),
```

- [ ] **Step 7: Run the tests + shellcheck**

Run:
```bash
shellcheck bin/router-stats.sh
bats tests/router.bats -f "router-stats"
```
Expected: shellcheck clean; all router-stats tests PASS (existing `--json groups`/`savings` tests still pass — old ledgers without effort default to `high`).

- [ ] **Step 8: Commit**

```bash
git add bin/router-stats.sh tests/router.bats
git commit -m "router-stats.sh: show effort column, effort distribution, effort-aware savings

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 5: Documentation

**Files:**
- Modify: `skills/model-router/SKILL.md`
- Modify: `locales/stub.en.md`, `locales/stub.fr.md`
- Modify: `README.md`

**Interfaces:** none (docs only).

- [ ] **Step 1: Add an "Effort as an independent lever" subsection to `SKILL.md`**

After the ladder table / decision procedure, insert:

```markdown
## Effort as an independent lever (v2.2)

Effort is no longer bolted to the tier. The classifier reads quick/thorough signals
(`config/rules.json` → `effort_signals`) and applies a **±1 modulation** to the tier's default
effort. Where a variant agent exists it is enforced:

- **hard + "quick/just"** → `deep-opus-medium` (Opus·medium): the answer is knowable, skip the
  full high-effort pass. If it fails, escalate **effort first** — retry on `deep-opus` (Opus·high)
  before bumping the model to Fable.
- **standard + "carefully/thoroughly"** → `worker-sonnet-high` (Sonnet·high): more reasoning
  without paying for a bigger model. If it needs cross-file architecture, escalate to `deep-opus`.

Where no variant exists the signal is still **logged** (visible in `/router-stats`) but not
enforced — data for adding future variants. The ledgers now carry the effort of every
classification and dispatch.
```

- [ ] **Step 2: Add one line to each stub**

`locales/stub.en.md` — after the ladder table:
```markdown
Effort can deviate ±1 from the tier default on quick/thorough signals (e.g. "quickly" → deep-opus-medium; "carefully" → worker-sonnet-high).
```

`locales/stub.fr.md` — the French equivalent:
```markdown
L'effort peut dévier de ±1 du défaut du tier selon les signaux « vite/à fond » (ex. « rapidement » → deep-opus-medium ; « soigneusement » → worker-sonnet-high).
```

- [ ] **Step 3: Update `README.md`**

In the config-knobs list, add:
```markdown
- `effort_variants` / `stats.effort_output_multiplier` — the tier×effort agents the classifier can route to, and the per-effort output-cost weights `/router-stats` uses to estimate effort-aware savings.
- `effort_signals` (in `rules.json`) — quick/thorough phrases that modulate effort ±1 independently of the tier.
```

In the `/router-stats` description, note the new "Effort distribution" section and effort column.

- [ ] **Step 4: Verify the docs contain the new content**

Run:
```bash
grep -q "Effort as an independent lever" skills/model-router/SKILL.md
grep -q "deep-opus-medium" locales/stub.en.md
grep -q "deep-opus-medium" locales/stub.fr.md
grep -q "effort_variants" README.md
echo "docs OK"
```
Expected: prints `docs OK` with no grep failures.

- [ ] **Step 5: Commit**

```bash
git add skills/model-router/SKILL.md locales/stub.en.md locales/stub.fr.md README.md
git commit -m "Document the decoupled effort lever, variants, and effort-aware stats

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 6: Version bump to 2.2.0

**Files:**
- Modify: `.claude-plugin/plugin.json`
- Modify: `.claude-plugin/marketplace.json`

**Interfaces:** none.

- [ ] **Step 1: Bump all three version strings**

Set `"version": "2.1.0"` → `"2.2.0"` in `.claude-plugin/plugin.json` and in **both** places in `.claude-plugin/marketplace.json` (`metadata.version` and `plugins[0].version`).

- [ ] **Step 2: Verify**

Run:
```bash
grep -rn '"version": "2\.' .claude-plugin/
jq empty .claude-plugin/plugin.json .claude-plugin/marketplace.json && echo "json ok"
```
Expected: three `2.2.0` lines; `json ok`.

- [ ] **Step 3: Full green gate before release**

Run:
```bash
shellcheck bin/*.sh
bats tests/router.bats
```
Expected: shellcheck clean; all tests PASS (suite now ~27 tests).

- [ ] **Step 4: Commit**

```bash
git add .claude-plugin/
git commit -m "Bump plugin version to 2.2.0

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

- [ ] **Step 5: (Release — do only when the user asks) push, tag, GitHub release**

```bash
git push origin main
git tag -a v2.2.0 -m "v2.2.0 — decoupled effort lever + effort measurement"
git push origin v2.2.0
gh release create v2.2.0 --repo nobodyohm-web/claude-code-model-router \
  --title "v2.2.0 — decoupled effort lever & effort measurement" --verify-tag \
  --notes "Effort is now orthogonal to the tier: ±1 modulation from quick/thorough signals, enforced via deep-opus-medium and worker-sonnet-high, logged in both ledgers and shown in /router-stats with an effort-aware savings estimate. Backward-compatible."
```

---

## Self-Review

**Spec coverage:**
- §3 effort scale/modulation → Task 2 Step 3 (helpers, clamp, net step). ✓
- §4 classifier (effort_signals, resolution, hint) → Task 1 Step 3, Task 2 Steps 3–5. ✓
- §5 variant agents + `effort_variants` + schema → Task 1 Steps 4–7. ✓
- §6 escalation rule → documented in Task 5 Step 1 (behavioral, not code). ✓
- §7 measurement (ledger fields, router-stats section, effort-aware savings) → Task 2 Step 4, Task 3 Steps 3–4, Task 4. ✓
- §8 backward compat → defaults in Task 4 Step 4 (effort→high fallback), tolerant resolution Task 3 Step 3. ✓
- §9 tests → Tasks 1–4 each ship their tests. ✓
- §10 docs → Task 5. ✓
- §11 file-by-file + version bump → Task 6. ✓

**Placeholder scan:** no TBD/TODO; every code step shows real bash/jq; every test shows real assertions. ✓

**Type/name consistency:** ledger field names (`effort`, `effort_default`, `effort_signal`, `effort_enforced`) identical across classify.sh (Task 2), tests, and router-stats aggregation (Task 4). Agent names `deep-opus-medium` / `worker-sonnet-high` identical across config (Task 1), classify resolution (Task 2), log-dispatch (Task 3), tests, docs. Config keys `effort_signals` / `effort_variants` / `stats.effort_output_multiplier` consistent throughout. ✓

**Known integration note for the implementer:** Task 2 Step 5 depends on the exact shape of the current hint block in `classify.sh` (variable names `label`, `verb`, `agent`, `model`). Read that block first and adapt the substitution so the hint prints the resolved `r_agent` and `(r_model · effort)`; the mechanism (string build vs. `${verb/…}`) is less important than the output.
