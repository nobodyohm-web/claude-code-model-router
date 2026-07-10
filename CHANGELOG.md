# Changelog

All notable changes to the Guided Model Router are documented here.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and the project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [2.2.0] — 2026-07-10

Decoupled effort lever and effort measurement.

### Added
- **Effort modulation (±1), independent of tier.** `config/rules.json` gains an
  `effort_signals` block: quick/thorough phrases (English and French, all anchored
  to word boundaries) nudge the reasoning effort up or down without changing the
  routed model.
- **Tier×effort agent variants.** `deep-opus-medium` (Opus at medium effort — economy
  on well-scoped hard work) and `worker-sonnet-high` (Sonnet at high effort — more
  power without switching model), wired through `effort_variants` in
  `config/router.config.json`.
- **Effort in both ledgers.** `classify.sh` and `log-dispatch.sh` now record the
  effort of every classification and dispatch.
- **Effort-aware `/router-stats`.** New "Effort distribution" section, an effort
  column on the delegation table, and savings re-weighted by
  `stats.effort_output_multiplier`.

### Fixed
- Effort-signal patterns were unanchored and matched substrings
  (`just a` inside `adjust a`, `roughly` inside `thoroughly`, the latter cancelling
  an up-signal). All patterns are now `\b`-anchored, with regression tests.

## [2.1.0] — 2026-07-10

French routing and per-request classification ledger.

### Added
- **French classifier patterns** across all five tiers, so French prompts route
  as well as English ones.
- **Haiku fallback** for genuinely ambiguous prompts (opt-in, needs
  `ANTHROPIC_API_KEY`).
- **Classification ledger.** `classify.sh` logs each prompt's routed tier to
  `classifications.jsonl`, so `/router-stats` can show what the router suggested
  per request even when nothing was delegated.

### Fixed
- Dead classifier rule (empty regex alternative rejected in POSIX ERE).
- Double-counted patterns duplicated across English and French rule sets.
- Classification ledger path is derived from config, not from the overridable
  `--ledger` flag.

## [2.0.0] — 2026-07-10

Active routing, shipped as a plugin.

### Added
- **Active classifier hook** (`UserPromptSubmit` → `bin/classify.sh`): scores every
  prompt against local heuristics and injects a one-line routing hint.
- **Dispatch ledger** (`PreToolUse(Task)` → `bin/log-dispatch.sh`) and the
  `/router-stats` report (per-tier delegation table, main-loop tokens, estimated
  savings).
- **Five pinned-model subagents** (`Explore`, `quick-haiku`, `worker-sonnet`,
  `deep-opus`, `deep-fable`) and three ready-made postures
  (`quality-first`, `balanced`, `max-savings`).
- **Plugin packaging** (`.claude-plugin/`), config-driven model IDs, English and
  French stubs, and a bats + shellcheck CI pipeline.

[2.2.0]: https://github.com/nobodyohm-web/claude-code-model-router/releases/tag/v2.2.0
[2.1.0]: https://github.com/nobodyohm-web/claude-code-model-router/releases/tag/v2.1.0
[2.0.0]: https://github.com/nobodyohm-web/claude-code-model-router
