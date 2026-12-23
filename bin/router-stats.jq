# Input: shipped config, user config, main-loop usage, then {"runs": [...], "asked": [...], "old": n}.
input as $a | input as $b | ($a * $b) as $c | input as $main | input as $in
| $c.pricing_usd_per_mtok as $prices | $c.stats.baseline_model as $baseline
# Exact id, or the same id with a date or [1m] suffix. An unknown model has no price, never $0.
| def price($id): [ $prices | to_entries[] | select(.key as $k | $id | startswith($k) and (.[($k | length):] | test("^(-\\d{8})?(\\[1m\\])?$"))) | .value ] | first;
  def cost($id): . as $u | price($id) as $p
    | if $p == null then null else (if $u.long and $p.long then $p.long else $p end)
        | (.input * ($u.input + 1.25 * $u.cache_write + 2 * $u.cache_write_1h) + .cache_read * $u.cache_read + .output * $u.output) / 1000000 end;
  def total: if any(. == null) then null else (add // 0) end;
  def tokens: .input + .cache_read + .cache_write + .cache_write_1h;
# A resumed subagent stops several times with a growing transcript: keep its last record only.
  ($in.runs | group_by(if .id == "" then .ts else .id end) | map(max_by(.ts))) as $runs
| [ $runs[] | . as $r | .usage[] | . + { tier: $r.tier, agent: $r.agent } ] as $used
| { baseline_model: $baseline,
    subagents: {
      runs: ($runs | length), unmeasured: ($runs | map(select(.usage == [])) | length), earlier_unmeasured: $in.old,
      rows: ($used | group_by([.tier, .agent, .model]) | map({ tier: .[0].tier, agent: .[0].agent, model: .[0].model,
          requests: (map(.requests) | add), prompt_tokens: (map(tokens) | add), output_tokens: (map(.output) | add),
          cost: (map(cost(.model)) | total), at_baseline: (map(cost($baseline)) | total) }) | sort_by(-(.at_baseline // 0))) },
    main_loop: ($main | group_by(.model) | map({ model: .[0].model, requests: (map(.requests) | add), prompt_tokens: (map(tokens) | add),
          output_tokens: (map(.output) | add), cost: (map(cost(.model)) | total) })),
    suggestions: ($in.asked | group_by(.tier) | map({ tier: .[0].tier, count: length }) | sort_by(-.count)),
    effort_signals: { up: ($in.asked | map(select(.effort_signal == "up")) | length), down: ($in.asked | map(select(.effort_signal == "down")) | length) } }
# Runs on a model without a price are left out of both sides, so they cannot fake a saving.
| ([ .subagents.rows[] | select(.cost != null and .at_baseline != null) ]) as $priced
| .subagents += { cost: ($priced | map(.cost) | add // 0), at_baseline: ($priced | map(.at_baseline) | add // 0) }
| .subagents.saved = (.subagents.at_baseline - .subagents.cost)
