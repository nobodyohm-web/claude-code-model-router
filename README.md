# The Guided Model Router

A model and effort router for Claude Code. It suggests the cheapest Claude model that can do each task, runs that task on a subagent pinned to the model, and measures the tokens it really used.

[![CI](https://github.com/nobodyohm-web/claude-code-model-router/actions/workflows/ci.yml/badge.svg)](https://github.com/nobodyohm-web/claude-code-model-router/actions/workflows/ci.yml)

## The ladder

| Task | Model, effort | Agent |
|------|------|-------|
| broad search, "where is X" | Haiku, low | `Explore` |
| fully specified edit, rename, format, known command | Haiku, low | `quick-haiku` |
| standard feature, refactor, tests | Sonnet, medium | `worker-sonnet` |
| subtle bug, performance, well-posed architecture | Opus, high | inline, or `deep-opus` |
| novel or ambiguous work, substantial plans, or a tier that failed | Fable, xhigh | `deep-fable` |

Agents use the aliases `haiku`, `sonnet`, `opus` and `fable`, so they follow Claude Code to each new model.

## Install

You need [jq](https://jqlang.org) and a recent Claude Code. On Windows you also need Git Bash.

```
/plugin marketplace add nobodyohm-web/claude-code-model-router
/plugin install model-router@model-router
```

Restart Claude Code, then work as usual.

<details>
<summary>Manual install, without the plugin system</summary>

```bash
git clone https://github.com/nobodyohm-web/claude-code-model-router && cd claude-code-model-router
./install.sh --dry-run     # shows what would change
./install.sh               # --locale fr for French, --profile balanced to also set the main model
```

`./install.sh` also upgrades an older install. `./uninstall.sh` removes it. Use the plugin or the manual install, not both: you would get every hint twice.
</details>

## What it does

1. **At session start**, the plugin adds a short routing policy (about 20 lines).
2. **On each prompt**, a small word model (English and French, no network, about 0.07 s) guesses the kind of work and adds a one-line hint. An unclear prompt gets no hint. Prompts above 600 characters are matched against [patterns](config/rules.json) instead.
3. **When a subagent stops**, a script reads its transcript and records the model that answered and its tokens.

Words like "quickly" or "carefully" also move the effort by one step: a well-scoped hard task goes to `deep-opus-medium`, a delicate standard one to `worker-sonnet-high`.

The router advises, it does not force. Claude Code cannot change the model of the main conversation from a hook, so savings come only from the work that is delegated. If anything fails, the scripts stay silent and your prompt goes through.

## See what it saved

Run `/model-router:router-stats` (or `/router-stats` with the manual install). Add `--all` for the whole history.

```
Subagents, measured from their transcripts
  tier        agent               model               prompt    output    cost      on claude-opus-5-6
  search      Explore             claude-haiku-5-5    200k      0         $0.10     $0.80
  standard    worker-sonnet       claude-sonnet-5-6   100k      20k       $0.40     $0.80

  2 run(s), $0.50. The same tokens on claude-opus-5-6: $1.60.
  Saved: $1.10
```

This sample uses round numbers to show the layout. Tokens are measured. Costs use the API list prices in the config: they are not your bill, and a stronger model might have used more or fewer tokens for the same task.

## Configure

Put your settings in `~/.claude/router/config.json`. They are merged over [the defaults](config/router.config.json) and survive updates. For example:

```json
{
  "locale": "fr",
  "classifier": { "min_confidence": 0.75 },
  "telemetry": { "enabled": false }
}
```

| Setting | Default | Effect |
|---|---|---|
| `locale` | `en` | language of the policy added by the plugin: `en` or `fr` |
| `inject_policy` | `true` | add the policy at session start (plugin) |
| `classifier.enabled` | `true` | turn hints and policy off without uninstalling |
| `classifier.min_confidence` | `0.6` | how sure the model must be before a hint is given, from 0 to 1 |
| `classifier.confidence_margin` | `2` | the same for long prompts: lead of the best pattern match |
| `classifier.haiku_fallback` | `false` | let a small Haiku call decide unclear prompts (see Privacy) |
| `telemetry.enabled` | `true` | write the usage records |
| `stats.baseline_model` | `claude-opus-5-6` | model used for the comparison |
| `pricing_usd_per_mtok` | list prices | prices per million tokens |

The model and effort of a tier are set in its agent file, in `agents/`.

## Privacy

Everything runs on your machine. The records in `~/.claude/router/` hold dates, session ids, tiers, models, token counts and the length of your prompts, never their text.

One option changes that: with `haiku_fallback` on and `ANTHROPIC_API_KEY` set, unclear prompts are sent to the Anthropic API, billed to your key, with a six-second limit. It is off by default.

## How good are the hints?

| Test prompts, never used for training | Hints right, 3.0 | Hints right, 3.1 | Useful prompts found, 3.0 | 3.1 |
|---|---|---|---|---|
| 120 written by Claude | 24 of 29 | 93 of 93 | 24% | 93% |
| 94 written by Gemma | 31 of 33 | 62 of 63 | 39% | 78% |

The training prompts are synthetic and were written by Claude, so the second row is the more honest one. Real conversations are harder: in long chats with a general assistant, where few messages ask for coding work, hints are rare and about half of them are not useful. Ignore a hint that looks wrong, or raise `min_confidence`.

To teach it your own wording, add lines to `tools/corpus/train.jsonl` and run `python3 tools/train.py`.

## Development

```bash
bats tests/
shellcheck -x -S warning bin/*.sh install.sh uninstall.sh
claude plugin validate .
```

The tests run on Linux, macOS and Windows for each pull request. See the [changelog](CHANGELOG.md).

## License

MIT
