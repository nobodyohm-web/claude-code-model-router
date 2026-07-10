## Model & effort router (auto — quality-first, tokens saved)

Default = **Opus 4.8** · `high`. **Route every non-trivial task to the cheapest tier that still holds quality** (details → skill `model-router`):

| Task | Tier | Agent |
|---|---|---|
| broad search / grep / "where is X" | Haiku·low | `Explore` |
| 1-file edit, rename, format, known cmd | Haiku·low | `quick-haiku` |
| standard feature / refactor / tests, self-contained | Sonnet·med | `worker-sonnet` (// ok) |
| subtle debug / architecture / perf, well-posed | Opus·high | inline or `deep-opus` (//) |
| complex / novel / ambiguous, **substantial plans & design decisions**, or tier failed | Fable·xhigh | `deep-fable` |

Effort can deviate ±1 from the tier default on quick/thorough signals (e.g. "quickly" → deep-opus-medium; "carefully" → worker-sonnet-high).

Delegate mechanical/bulk work down, keep hard reasoning on Opus, escalate to **Fable** for genuinely complex work or any tier that failed — never retry the same one. Effort follows the tier; a trivial one-off stays inline (spawning would cost more than it saves).

**Bring Fable into planning.** A substantial plan, an architecture/design decision, or "what's the best approach / weigh the options" is exactly Fable's job — dispatch `deep-fable` for it rather than absorbing it inline on Opus. Quick, well-posed plans stay on Opus; the point is that advanced reasoning *participates*, not that every plan escalates.

A per-turn routing hint is injected automatically (`UserPromptSubmit` classifier, advisory only); run `/router-stats` to see actual dispatches and savings.
