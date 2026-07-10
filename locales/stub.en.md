## Model & effort router (auto — quality-first, tokens saved)

Default = **Opus 4.8** · `high`. **Route every non-trivial task to the cheapest tier that still holds quality** (details → skill `model-router`):

| Task | Tier | Agent |
|---|---|---|
| broad search / grep / "where is X" | Haiku·low | `Explore` |
| 1-file edit, rename, format, known cmd | Haiku·low | `quick-haiku` |
| standard feature / refactor / tests, self-contained | Sonnet·med | `worker-sonnet` (// ok) |
| subtle debug / architecture / perf, well-posed | Opus·high | inline or `deep-opus` (//) |
| complex / novel / ambiguous, or tier failed | Fable·xhigh | `deep-fable` |

Delegate mechanical/bulk work down, keep hard reasoning on Opus, escalate to **Fable** for genuinely complex work or any tier that failed — never retry the same one. Effort follows the tier; a trivial one-off stays inline (spawning would cost more than it saves).

A per-turn routing hint is injected automatically (`UserPromptSubmit` classifier, advisory only); run `/router-stats` to see actual dispatches and savings.
