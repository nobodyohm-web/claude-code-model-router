# Guided Model Router v2 — Design

**Date:** 2026-07-10
**Status:** Approved (carte blanche)

## Goal

Turn the static, prompt-only model router into an **active, measurable, adoptable** Claude Code
plugin that routes every task to the cheapest tier meeting the quality bar — saving tokens for the
user *and* for Anthropic — while spending Fable/Opus only where they earn it. Best of both worlds:
flagship quality where it matters, Haiku economy everywhere else, and now **proof** it works.

## Non-goals / honest limits

- **No mid-session main-model swap.** Claude Code fixes the main-loop model per session; no hook can
  change it. Enforcement = **pinned subagents** (a dispatch to `Explore` *runs* on Haiku) + **active
  nudging**. This is a hard platform constraint, designed around — not fought.
- **$ figures are estimates** vs an "all-Opus" baseline, from configurable pricing. Labeled as such.
- No PreToolUse *gate* (no blocking/asking). PreToolUse is used read-only, to **log** dispatches.

## Architecture — one Claude Code plugin

```
.claude-plugin/plugin.json     # manifest
marketplace.json               # installable from git: /plugin marketplace add <repo>
agents/*.md                    # 5 pinned tiers (Explore, quick-haiku, worker-sonnet, deep-opus, deep-fable)
skills/model-router/SKILL.md   # full routing policy (+ v2 active-layer section)
skills/router-stats/SKILL.md   # /router-stats command
hooks/hooks.json               # UserPromptSubmit -> classify ; PreToolUse(Task) -> log-dispatch
bin/classify.sh                # heuristic classifier + optional Haiku fallback ; fail-open
bin/log-dispatch.sh            # append one JSONL line per subagent dispatch
bin/router-stats.sh            # aggregate ledger + transcript -> report
config/router.config.json      # tiers, profiles, classifier + telemetry settings, pricing
config/rules.json              # editable heuristic signals
locales/stub.en.md, stub.fr.md # always-loaded triage stub (English default)
install.sh, uninstall.sh       # manual fallback for non-plugin users (idempotent, --dry-run)
tests/*.bats                   # classifier + install unit tests
.github/workflows/ci.yml       # run bats + shellcheck on push
```

## Components & contracts

### 1. Classifier (`bin/classify.sh`) — the active core
- **Hook mode:** reads `{prompt,...}` JSON on stdin (UserPromptSubmit). Lowercases the prompt,
  scores each tier by summing weights of matching `rules.json` patterns (POSIX ERE via `awk`).
  Picks the top tier. If top score is 0, prompt shorter than `min_prompt_chars`, or the lead over
  the runner-up is `< confidence_margin` → **ambiguous**.
  - Ambiguous + `haiku_fallback` + `ANTHROPIC_API_KEY` present → one tiny Haiku call classifies.
  - Otherwise abstain (inject nothing).
- **Output:** `{"hookSpecificOutput":{"hookEventName":"UserPromptSubmit","additionalContext":"Routing hint: <label> -> consider <agent> (<model>). You decide."}}`
- **Fail-open, always exit 0.** Any error, missing dep, or abstain → empty output, never blocks.
- **CLI/test mode:** `classify.sh --prompt "text"` prints just the tier (or `ambiguous`); `--explain`
  adds scores. Makes it unit-testable with no JSON/hook plumbing.
- **Deps:** `awk`+`sed` (always); `jq`+`curl` only for JSON I/O and the optional fallback.

### 2. Dispatch logger (`bin/log-dispatch.sh`) — PreToolUse(Task), read-only
- Reads the PreToolUse JSON, extracts `tool_input.subagent_type`, maps agent→tier via config,
  appends `{ts,session,subagent_type,tier,model}` to the ledger. Always allows (exit 0, no decision).

### 3. Stats (`bin/router-stats.sh`) + `/router-stats` skill
- Aggregates the ledger (dispatch counts per tier) and parses the session transcript JSONL for
  actual per-model token usage. Computes cost per tier from `pricing_usd_per_mtok`, and **estimated
  savings** = (cost if every token had run on the main/quality model) − (actual cost). Prints a
  compact report; all estimates labeled. OTEL (`claude_code.token.usage`, attr `model`,
  `query_source`) documented as the advanced source when the user runs a collector.

### 4. Robustness
- Model IDs live only in `config/router.config.json` (aliases where Claude Code accepts them);
  one documented place to update when models change.
- `profile` key (quality-first / balanced / max-savings) + `locale` (en/fr).
- `install.sh --dry-run`, `uninstall.sh`, dependency checks, idempotent stub append.
- `tests/*.bats` cover classifier routing table + fail-open; CI runs bats + shellcheck.

## Data flow (one turn)
1. User submits prompt → `UserPromptSubmit` → `classify.sh` injects a routing hint (or abstains).
2. Main model routes to a pinned subagent → `PreToolUse(Task)` → `log-dispatch.sh` records it.
3. Anytime: `/router-stats` → `router-stats.sh` reads ledger+transcript → savings report.

## Testing
- Unit: bats drives `classify.sh --prompt` across a labeled corpus (≥3 prompts per tier + ambiguous
  cases) asserting the routed tier; fail-open test with malformed input.
- Static: shellcheck on all `bin/*.sh` and `install.sh`/`uninstall.sh`.
- Integration smoke: pipe a sample UserPromptSubmit JSON through `classify.sh`, assert valid hook
  JSON; pipe a sample Task PreToolUse JSON through `log-dispatch.sh`, assert a ledger line appears.
