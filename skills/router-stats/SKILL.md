---
name: router-stats
description: Show which models did the work, the tokens measured for each subagent, and the cost compared with the baseline model. Use when the user asks for router stats, savings, or "/router-stats".
argument-hint: "[--all] [--json]"
---

# router-stats

1. Run this command once. Add `--all` or `--json` at the end only if the user asked for the whole history or for JSON. What the user typed: $ARGUMENTS

   ```
   "${CLAUDE_PLUGIN_ROOT}/bin/router-stats.sh" --session "${CLAUDE_SESSION_ID}"
   ```

2. Show the output as it is, in a code block. Do not recompute the figures.
3. Add one line: tokens are measured, costs use the API list prices in the config and are not a bill.
