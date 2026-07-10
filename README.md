# The Guided Model Router

A token-economical, quality-first **model & effort router** for [Claude Code](https://claude.com/claude-code) — now an installable plugin that actively nudges every turn, proves what it saved, and never blocks you.

Claude Code has no built-in router that switches models by task complexity. v1 of this project added one as a static prompt: a triage table the main model was supposed to remember. v2 makes routing **active**: a hook classifies every prompt and injects a one-line hint, pinned subagents enforce the actual model swap, and `/router-stats` shows the real dispatches, tokens, and estimated dollars saved.

## The ladder

| Task | Tier | Agent |
|------|------|-------|
| broad search / grep / "where is X" | Haiku · low | `Explore` |
| 1-file edit, rename, format, known command | Haiku · low | `quick-haiku` |
| standard feature / refactor / tests | Sonnet · medium | `worker-sonnet` (parallel-friendly) |
| subtle bug / architecture / perf, well-posed | Opus · high | inline or `deep-opus` |
| complex / novel / ambiguous, or a failed tier | **Fable · xhigh** | `deep-fable` |

Default main model is **Opus 4.8 / high effort** (quality-first). Three postures are available (below); the ladder and its agents are identical across all of them — only the starting rung moves.

## What's new in v2

**Active routing, not a memorized table.** A `UserPromptSubmit` hook (`bin/classify.sh`) reads every prompt, scores it against local heuristics in `config/rules.json` (pattern match, zero API cost), and — if the result is ambiguous — can optionally fall back to one tiny Haiku call. It then injects a one-line routing hint into context: *"this looks like standard → consider dispatching `worker-sonnet`."* The main model doesn't have to remember the ladder anymore; it gets reminded every turn. The hook is fail-open by design: any error, missing dependency, or disabled classifier means no hint and a clean exit — it never blocks or slows a turn.

**Proof, not a promise.** A `PreToolUse(Task)` hook (`bin/log-dispatch.sh`) logs every subagent dispatch to a local JSONL ledger. Run `/router-stats` and it aggregates that ledger with actual token usage parsed from the session transcript, then reports dispatches per tier, real tokens and cost per model, and an estimated dollar amount saved versus an all-Opus baseline.

**Ships as a plugin.** Install from a marketplace in two commands, or keep using the manual script if you don't want the plugin system. Ships with an English stub by default; a French locale is available in `locales/`.

**Configurable end to end.** Every tier's agent/model/effort, three ready-made postures, classifier knobs, and per-model pricing live in `config/router.config.json`; the classifier's pattern rules live in `config/rules.json`. Model IDs live only in that one config file, so there are no dated model IDs scattered through prompts to rot.

## Why it saves tokens (for you and for Anthropic)

Two mechanisms, not just "a cheaper model":

1. **Cheaper tier per task** — searches and mechanical edits run on Haiku instead of the flagship, standard work runs on Sonnet, and Opus/Fable are spent only where they earn it.
2. **Context isolation (the big one)** — a subagent reads files in *its own* context and returns only a short conclusion. Those file contents never enter the main thread, so every later turn stays cheap. File-heavy work is pushed into disposable contexts.

v2 adds a third lever: **active enforcement**. In v1, savings depended on the main model remembering to delegate. In v2, the classifier hint nudges it every turn, and `/router-stats` shows whether the nudge is actually being followed. In a local mixed-workload test session, actual spend came in at roughly half of what the same session would have cost running everything on Opus — see the sample report below.

Fixed overhead is kept deliberately small: the always-loaded stub is about 15 lines per turn, and the classifier hook is a fast local shell script per prompt (no network call unless the prompt is ambiguous and the Haiku fallback is enabled).

## Install

### As a plugin (recommended)

```
/plugin marketplace add nobodyohm-web/claude-code-model-router
/plugin install model-router
```

That's it — the agents, skill, hooks, and config load automatically. Restart Claude Code if prompted.

### Manual install

```bash
git clone https://github.com/nobodyohm-web/claude-code-model-router && cd claude-code-model-router
./install.sh          # idempotent; supports --dry-run to preview changes
# then restart Claude Code
```

`./uninstall.sh` reverses it cleanly. Use this path if you're not on a Claude Code build with plugin support, or prefer to vendor the files directly into `~/.claude`.

Either way, work normally afterwards — the router routes on its own. Force a tier by naming its agent ("use `deep-fable` for this").

## Prove it: `/router-stats`

```
$ /router-stats

Model Router — session report
==============================

Dispatches by tier (from ledger):
  search       6×
  standard     3×
  complex      1×

Tokens & cost by model (from transcript):
  claude-haiku-4-5      in 42,300  out 3,100    $0.06
  claude-sonnet-5       in 61,800  out 9,400     $0.33
  claude-fable-5        in 8,200   out 2,600     $0.11

Totals:
  actual cost         $0.40
  all-claude-opus-4-8 baseline  $0.82
  estimated saved     $0.42  (51.6%)

Note: token counts are actual; the baseline/saved figures are estimates against the
configured baseline model and the editable prices in config/router.config.json.
```

Token counts come straight from the session transcript — they're real. The baseline and the dollar figures are an *estimate*: they replay the same actual token counts against the price of the configured baseline model (`claude-opus-4-8` by default), using the editable prices in `config/router.config.json`. Change the prices, change the baseline, and the report changes with them — it's not a billed number from Anthropic.

## Configure

Everything lives in `config/router.config.json` (tiers → agent/model/effort, classifier knobs, pricing) and `config/rules.json` (the classifier's pattern rules, one weighted rule set per tier).

| Profile | `model` | `effortLevel` | Note |
|---------|---------|----------------|------|
| `quality-first` (default) | `opus[1m]` | `high` | Opus orchestrates, delegates down, escalates to Fable. |
| `balanced` | `sonnet[1m]` | `medium` | Sonnet orchestrates, Opus is the hard tier, Fable for complex. |
| `max-savings` | `haiku` | `low` | Haiku pilots and delegates almost everything upward. |

Switch profiles by setting `"profile"` in `config/router.config.json`, or hand-edit `model`/`effortLevel` in `settings.json` directly — the agents and rules are identical across postures, only the starting rung moves.

Other useful knobs, all in `config/router.config.json`:

- `classifier.enabled` / `classifier.inject_hint` — turn the active hook on/off without uninstalling.
- `classifier.haiku_fallback` — whether ambiguous prompts get one small Haiku call (needs `ANTHROPIC_API_KEY`).
- `classifier.confidence_margin` / `classifier.min_prompt_chars` — how decisive a match must be, and how short a prompt can be before it's skipped entirely.
- `telemetry.enabled` / `telemetry.ledger_path` — where dispatches are logged for `/router-stats`.
- `pricing_usd_per_mtok` — per-model input/output prices used for the cost estimate; edit these to match your actual plan.

## How it works

- **Stub** (`locales/stub.en.md`, appended into `CLAUDE.md` by `install.sh`, or auto-loaded as a plugin) — the always-on ladder table, so routing is visible every turn without a lookup.
- **Agents** (`agents/*.md`) — five tiered subagents, each pinned to a `model` + `effort`. Loaded only when dispatched, so the rich guardrails in their bodies cost nothing until they run.
- **Skill** (`skills/model-router/SKILL.md`) — the full policy: decision procedure, escalation protocol, parallelism and supervision guidance, anti-patterns. Lazy-loaded, zero cost until consulted.
- **Hooks** (`hooks/hooks.json`) — `UserPromptSubmit` runs `bin/classify.sh` (the active classifier); `PreToolUse(Task)` runs `bin/log-dispatch.sh` (the dispatch ledger).
- **`bin/` scripts** — `classify.sh` (heuristics + optional Haiku fallback, fail-open), `log-dispatch.sh` (append-only JSONL logger), `router-stats.sh` (aggregates the ledger and transcript into the report above).
- **`config/`** — `router.config.json` (tiers, profiles, classifier knobs, pricing) and `rules.json` (classifier pattern rules). The single source of truth for every model ID, so nothing rots when a model is renamed.
- **`skills/router-stats/SKILL.md`** — wires the `/router-stats` command to `bin/router-stats.sh` and adds the "these are estimates" caveat automatically.
- **`.claude-plugin/`** — `plugin.json` and `marketplace.json`, so the whole thing installs as a single Claude Code plugin.
- Quality gates: `tests/*.bats` exercise the classifier's routing decisions against a labeled prompt corpus, and GitHub Actions runs them (plus shellcheck) on every push.

## Notes / limits

- **No mid-session model swap exists in Claude Code.** A hook cannot change the model the main conversation is running on — that's an API-level constraint, not a bug here. Enforcement in v2 is therefore two-layered: pinned-model subagents (the only place the model actually changes) plus the injected hint (the only lever that influences the *main* model's own behavior). The router steers; it doesn't override.
- **The dollar figure is an estimate.** `/router-stats` computes actual token counts from the transcript, then prices them against the baseline model and the rates in `config/router.config.json` — both of which you can edit. Treat "saved" as directionally accurate, not a reconciled invoice.
- **The Haiku fallback needs `ANTHROPIC_API_KEY`.** Without it, the classifier still runs — it just relies on the local heuristics in `rules.json` and abstains (no hint) on genuinely ambiguous prompts instead of calling out to Haiku.
- **Fixed overhead per turn:** the always-loaded stub is roughly 15 lines, and the classifier hook runs one fast local script per prompt. Both are designed to cost less than the first delegated search repays.
- The plugin ships with an English stub by default (`locales/stub.en.md`); a French version is in `locales/stub.fr.md` if you prefer to route in French — routing behavior itself is language-independent.
- No secrets or project data are included — this is pure editor configuration plus a local, append-only telemetry ledger under `~/.claude/router/`.
