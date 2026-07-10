# Effort decoupling & measurement — design

Status: approved for planning · Date: 2026-07-10 · Target release: v2.2.0 (backward-compatible)

## 1. Problem

The router treats **effort as a slave of the tier**: `search`/`mechanical`→low,
`standard`→medium, `hard`→high, `complex`→xhigh, hard-wired 1:1. Yet effort (reasoning
budget) and model are **orthogonal** economy levers:

- A `hard` task that is well-scoped could run at `medium` effort on Opus and save a large
  share of reasoning-output tokens.
- A `standard` task that is delicate could warrant `high` effort on Sonnet instead of
  escalating to a more expensive model.

Two concrete gaps today:

1. **No independent effort signal.** The classifier only chooses a tier; it never modulates
   effort on its own.
2. **Effort is never measured.** Neither `dispatches.jsonl` nor `classifications.jsonl`
   records it, and `/router-stats` never shows it — so effort cannot be piloted or *proven*
   to be well-managed, which is the explicit requirement driving this work.

## 2. Goals / non-goals

**Goals**
- Give the classifier a second, tier-orthogonal output: an **effort modulation ±1**.
- Enforce that modulation **only where a variant agent exists** ("targeted enforcement").
- Ship two variant agents with clear ROI: `deep-opus-medium` (economy) and
  `worker-sonnet-high` (power without a model bump).
- Log the effort in both ledgers and surface it in `/router-stats`, including a savings
  estimate that reflects effort (not just model).

**Non-goals (YAGNI)**
- No full tier×effort agent matrix.
- No `deep-fable-max` agent — `max` stays a manual `/effort` session override.
- No effort modulation where no variant is configured (the signal is still logged, but not
  enforced).
- No change to the advisory / fail-open nature of the classifier, and no attempt to change
  the main-loop or subagent effort from a hook (mechanically impossible).

## 3. Effort scale & modulation

Ordered scale with integer ranks:

```
low = 0 · medium = 1 · high = 2 · xhigh = 3 · max = 4
```

Tier defaults (unchanged): search=low, mechanical=low, standard=medium, hard=high,
complex=xhigh.

**Modulation** is a single net step in `[-1, +1]`:
- an `up` hit contributes +1, a `down` hit contributes −1
- `modulation = (any up ? +1 : 0) + (any down ? −1 : 0)` — already within [-1,+1] by
  construction. If both fire they cancel to 0 (ambiguous intent → keep the tier default).

`effort_final = clamp(default_rank + modulation, 0, 4)`, mapped back to a name.

## 4. Classifier changes

### 4.1 `config/rules.json` — new `effort_signals` block

Sibling to `rules` (does not affect tier scoring):

```json
"effort_signals": {
  "up":   ["soigneusement", "en profondeur", "sois rigoureux", "minutieux", "exhaustif",
           "ne rate rien", "thoroughly", "carefully", "be rigorous", "leave nothing", "in depth"],
  "down": ["rapidement", "vite fait", "juste un", "en gros", "grosso modo",
           "quick", "quickly", "just a", "roughly", "a quick"]
}
```

Patterns are POSIX ERE, matched against the same lowercased prompt used for tier scoring.

### 4.2 `bin/classify.sh` — decision + resolution

After the tier is decided (concrete tier only; `ambiguous` is never modulated):

1. Scan `effort_signals.up` / `.down`, compute the net modulation.
2. `effort_default` = tier default; `effort_final` = clamped default+modulation.
3. **Variant resolution:** look up `config.effort_variants[tier][effort_final]`.
   - Found and `effort_final != effort_default` → route that variant agent/model; `effort =
     effort_final`; `effort_enforced = true`.
   - Otherwise → keep the tier's default agent/model; `effort = effort_default`;
     `effort_enforced = false`.
4. The injected hint names both, e.g.:
   `"looks like hard but quick → deep-opus-medium (claude-opus-4-8 · medium)"`.

Fail-open contract is preserved: any error in effort logic falls back to the tier default and
never blocks the turn. Effort scanning runs only when a concrete tier was decided.

## 5. Variant agents & config

### 5.1 Agent files

- `agents/deep-opus-medium.md` — `model: opus`, `effort: medium`. Body: "strong-tier reasoning
  on a **tightened budget** — for hard-but-well-scoped work where a full `high` pass is
  overkill; if it proves harder than scoped, hand up to `deep-opus` (high) before escalating
  the model."
- `agents/worker-sonnet-high.md` — `model: sonnet`, `effort: high`. Body: "standard-tier model
  at **raised effort** — for delicate/tricky standard work that deserves more reasoning
  without paying for a bigger model; if it needs cross-file architecture, escalate to
  `deep-opus`."

### 5.2 `config/router.config.json` — `effort_variants`

```json
"effort_variants": {
  "hard":     { "medium": { "agent": "deep-opus-medium",   "model": "claude-opus-4-8", "effort": "medium" } },
  "standard": { "high":   { "agent": "worker-sonnet-high", "model": "claude-sonnet-5", "effort": "high" } }
}
```

Authoritative mapping for both `classify.sh` (resolution) and `log-dispatch.sh` (reverse
lookup). Adding a future variant = one agent file + one entry here, no code change.

### 5.3 `config/router.config.schema.json`

Document `effort_signals` (in the rules schema), `effort_variants`, and
`stats.effort_output_multiplier`.

## 6. Escalation rule

`deep-opus-medium` sits **below** the `hard` default. If it fails, escalate **effort first**:
retry the same class on `deep-opus` (Opus·high, the tier default) *before* bumping the model to
Fable. This is the intermediate rung the current policy lacks. `worker-sonnet-high` is already
at Sonnet's useful effort ceiling, so its failure escalates the **model** (to `hard`) per the
existing protocol. Documented in `SKILL.md`; not enforced in code (the main model applies it).

## 7. Measurement

### 7.1 Ledgers

`classifications.jsonl` gains: `effort` (applied), `effort_default`, `effort_signal`
(the **net** sign: `up` if modulation +1, `down` if −1, `none` if 0 — a cancelled up+down is
`none`), `effort_enforced` (bool: a variant was found and applied).

`dispatches.jsonl` gains: `effort`. `log-dispatch.sh` resolves the dispatched
`subagent_type` against `.tiers[].agent` **and** `.effort_variants[*][*].agent`, deriving
`tier` / `model` / `effort` from whichever matches (variant match wins). Unknown agents →
`effort: ""` (unchanged tolerance).

### 7.2 `/router-stats`

- **Dispatch table:** add an `effort` column (group by tier+model+effort).
- **New "Effort distribution" section:** counts per effort level, plus `N modulated (X up / Y
  down), M enforced` from the classifications ledger.
- **Effort-aware savings:** the per-dispatch cost estimate multiplies the **output** token
  component by `stats.effort_output_multiplier[effort]`. New config key with defaults
  `{ low:0.4, medium:0.6, high:1.0, xhigh:1.4, max:1.8 }` (editable, like every other price).
  The baseline stays Opus at its default-tier effort (`high` → 1.0), so "saved" now reflects
  both the cheaper model **and** the lighter effort. Old ledger lines without `effort` fall
  back to the tier-default effort so historical rows still price.

## 8. Backward compatibility

Purely additive. New config keys have built-in defaults; `classify.sh` /
`log-dispatch.sh` / `router-stats.sh` all tolerate their absence (fail-open / default). Old
ledger rows without effort fields are treated as tier-default effort. No migration needed;
existing installs keep working unchanged until the config is updated.

## 9. Testing (`tests/router.bats`)

New cases (hermetic, per existing pattern):
- effort `down` signal on a `hard` prompt → CLI tier still `hard`; hint/log show `medium` +
  `deep-opus-medium` (via a hook-mode assertion on the classifications ledger).
- effort `up` signal on a `standard` prompt → `worker-sonnet-high` / `high`.
- conflicting up+down → cancels to the tier default (`effort_enforced=false`).
- clamp: `up` on a `complex` (xhigh) prompt stays ≤ max and, with no variant, keeps the
  default (logged `effort_signal=up`, `effort_enforced=false`).
- `log-dispatch`: dispatching `deep-opus-medium` writes `"effort":"medium"` and resolves
  `tier=hard`.
- `router-stats --json`: effort column present; effort-multiplier changes the savings figure.

Target: keep CI green (shellcheck + bats). Suite grows from 19 to ~25 tests.

## 10. Docs

- `skills/model-router/SKILL.md`: add an "Effort as an independent lever" subsection (the ±1
  modulation, the two variants, effort-first escalation) and note the new ledger fields.
- `locales/stub.en.md` / `locales/stub.fr.md`: one line that effort can deviate from the tier
  default on quick/thorough signals.
- `README.md`: document the variants, the `effort_variants` /
  `stats.effort_output_multiplier` config keys, and the new `/router-stats` section.

## 11. File-by-file summary

| File | Change |
|------|--------|
| `config/rules.json` | + `effort_signals` block |
| `config/router.config.json` | + `effort_variants`, + `stats.effort_output_multiplier` |
| `config/router.config.schema.json` | document the three new keys |
| `bin/classify.sh` | effort modulation, variant resolution, richer hint, extra ledger fields |
| `bin/log-dispatch.sh` | resolve variant agents; log `effort` |
| `bin/router-stats.sh` | effort column, effort-distribution section, effort-aware savings |
| `agents/deep-opus-medium.md` | new |
| `agents/worker-sonnet-high.md` | new |
| `skills/model-router/SKILL.md`, `locales/stub.*`, `README.md` | docs |
| `tests/router.bats` | ~6 new tests |
| `.claude-plugin/{plugin,marketplace}.json` | bump to 2.2.0 at release |
