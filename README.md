# claude-code-model-router

A token-economical, quality-first **model & effort router** for [Claude Code](https://claude.com/claude-code).

Claude Code has no built-in router that switches models by task complexity. This config adds one: the main model triages **every non-trivial task** and delegates it to the cheapest tier that still meets the quality bar — escalating to the flagship (Fable 5) only when a task is genuinely complex. Flagship quality where it matters, Haiku economy everywhere else.

## The ladder

| Task | Tier | Agent |
|------|------|-------|
| broad search / grep / "where is X" | Haiku · low | `Explore` |
| 1-file edit, rename, format, known command | Haiku · low | `quick-haiku` |
| standard feature / refactor / tests | Sonnet · medium | `worker-sonnet` (parallel-friendly) |
| subtle bug / architecture / perf, well-posed | Opus · high | inline or `deep-opus` |
| complex / novel / ambiguous, or a failed tier | **Fable · xhigh** | `deep-fable` |

Default main model is **Opus 4.8 / high effort** (quality-first). Flip one line in `settings.json` for a cheaper posture (below).

## Why it saves tokens

Two mechanisms, not just "a cheaper model":

1. **Cheaper tier per task** — searches and mechanical edits run on Haiku instead of the flagship.
2. **Context isolation (the big one)** — a subagent reads files in *its own* context and returns only a short conclusion. Those file contents never enter the main thread, so every later turn stays cheap. File-heavy work is pushed into disposable contexts.

Fixed overhead is kept deliberately small: the always-loaded triage stub + five one-line agent descriptions total ~600 tokens/turn — repaid by the first delegated search.

## How it works

- **`CLAUDE.md` stub** (always loaded) — the triage table above; makes routing automatic every turn.
- **`agents/*.md`** — five tiered subagents, each pinned to a `model` + `effort`. Loaded only when dispatched; the rich guardrails live in the agent body, so they cost nothing until the agent runs.
- **`skills/model-router/SKILL.md`** — the full policy (decision procedure, escalation protocol, parallelism & supervision, anti-patterns). Lazy: zero token cost until consulted.
- **`settings.json` keys** — default `model`, `effortLevel`, and a pinned Haiku model for the cheap tier.

## Install

```bash
git clone <this-repo> && cd claude-code-model-router
./install.sh          # copies into ~/.claude, merges settings.json (a backup is made)
# then restart Claude Code
```

Work normally afterwards — the router delegates on its own. Force a tier by naming its agent ("use `deep-fable` for this").

## Change posture (one line in `~/.claude/settings.json`)

| Posture | `model` | `effortLevel` |
|---------|---------|---------------|
| Quality-first (default) | `opus[1m]` | `high` |
| Balanced / cheaper | `sonnet[1m]` | `medium` |
| Max savings | `haiku` | `low` |

The agents and policy are identical across postures — only the starting rung moves.

## Notes / caveats

- The routing stub (`claude-md-snippet.md`) is in French (matches the author's setup); translate it if you prefer — routing behavior is language-independent.
- Per-agent `effort:` is honored by Claude Code ≥ 2.1.x; on older builds it is ignored harmlessly and the `model:` pin still applies.
- `agents/Explore.md` overrides the built-in `Explore` so broad searches run on Haiku. Delete just that file to keep the built-in behavior.
- No secrets or project data are included — this is pure editor configuration.
