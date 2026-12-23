## Model router

Send each non-trivial task to the cheapest tier that still holds quality (full policy: skill `model-router`).

| Task | Tier | Agent |
|---|---|---|
| broad search, "where is X" | Haiku, low | `Explore` |
| fully specified edit, rename, format, known command | Haiku, low | `quick-haiku` |
| standard feature, in-pattern refactor, tests | Sonnet, medium | `worker-sonnet` (delicate: `worker-sonnet-high`) |
| subtle bug, performance, well-posed architecture | Opus, high | inline, or `deep-opus` (well scoped: `deep-opus-medium`) |
| novel or ambiguous work, substantial plans and design decisions, or a tier that failed | Fable, xhigh | `deep-fable` |

- A trivial one-off stays inline: starting a subagent would cost more than it saves.
- Independent slices go out in parallel, in one turn.
- When a tier fails, move up one tier. Never retry the same one.
- Hints injected with a prompt are heuristics: ignore them when they are wrong.
