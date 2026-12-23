# Changelog

All notable changes to the Guided Model Router are documented here.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and the project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [3.1.0] — 2026-12-23

### Changed
- **Prompts up to 600 characters are now read by a small trained model** instead of patterns.
  On held-out prompts written by another model family it finds 78% of the useful ones
  instead of 39%, with 62 right hints out of 63. It runs inside the same jq call.
- Conversation ("yes, keep it", feedback, questions about the assistant) is a class of its
  own and gets no hint, nor a call to the optional Haiku fallback.
- New setting `classifier.min_confidence`. `confidence_margin` now applies to long prompts only.

### Added
- `tools/train.py` and `tools/corpus/`, to retrain the model with the standard library only.
  Held-out prompts are checked in CI.

### Known limits
- Some short design questions in French that 3.0 recognised get no hint.

## [3.0.0] — 2026-12-23

Measured routing, current models, and Windows support.

### Changed
- **Subagent tokens are measured, not estimated.** A `SubagentStop` hook reads each
  subagent's transcript and records the model that answered and its tokens.
  `/router-stats` now compares real token counts with the baseline model.
- **Current models and prices:** Haiku 5.5, Sonnet 5.6, Opus 5.6 and Fable 5.2, with
  cache prices and the higher Haiku price above 100k prompt tokens. An unknown model
  shows "no price" instead of $0.
- **Your settings live in `~/.claude/router/config.json`** and survive updates.
- The Haiku fallback is off by default, as the 2.1.0 notes said it was.
- Each prompt is scored in one jq call instead of one process per pattern (0.49 s to
  0.06 s on the author's Mac).
- `install.sh` no longer changes your main model unless you pass `--profile`, and
  upgrades an existing install in place.

### Fixed
- **Windows:** no rule ever matched, because `jq.exe` ends its lines with CR, and French
  patterns failed without a UTF-8 locale. Reported and diagnosed by @edgeza (#4, #5).
- Setting any option to `false` had no effect.
- With the plugin, the router's own agents were logged as "custom / unknown", hints named
  agents without their `model-router:` prefix, the policy was never loaded, and
  `/router-stats` pointed to a path that only exists in a manual install.
- The cost of the main conversation counted a message once per transcript line.
- The installer pinned Haiku 4.5. That pin is removed on upgrade.
- Patterns could match in the middle of a word.
- `uninstall.sh` left two agents behind. Hook paths with spaces are now quoted.

### Removed
- `log-dispatch.sh`, `settings.snippet.json`, the estimated tokens and effort multipliers,
  and these config keys: `telemetry.ledger_path`, `telemetry.classifications_path`,
  `profile`. The JSON of `router-stats.sh --json` has a new shape. Records written by
  version 2 are kept and counted, but not priced.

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

[3.1.0]: https://github.com/nobodyohm-web/claude-code-model-router/releases/tag/v3.1.0
[3.0.0]: https://github.com/nobodyohm-web/claude-code-model-router/releases/tag/v3.0.0
[2.2.0]: https://github.com/nobodyohm-web/claude-code-model-router/releases/tag/v2.2.0
[2.1.0]: https://github.com/nobodyohm-web/claude-code-model-router/releases/tag/v2.1.0
[2.0.0]: https://github.com/nobodyohm-web/claude-code-model-router
