include "features";
# Input: shipped config, user config, rules, model, hook JSON. Output, one per line:
#   1. the ledger line, or empty   2. the hook output, or empty   3. the tier or "ambiguous"
#   4. "fallback" when the optional Haiku call should decide      5. the scores, for --explain
# $forced is the tier chosen by that call, $prefix is the plugin namespace of the agents.
input as $shipped | input as $user | input as $rules | input as $model | input as $hook
| ($shipped * $user) as $c
| ($hook.prompt // "" | tostring) as $prompt
| ($prompt | if length > 6000 then .[:4000] + " " + .[-2000:] else . end | gsub("\\s+"; " ")) as $text
# A pattern must start at a word boundary: "just a" must not match "adjust a".
| def hits: [ .[]? | select(. as $re | try ($text | test("(?:^|[^\\p{L}\\p{N}_])(?:" + $re + ")"; "i")) catch false) ] | length;
  ["low", "medium", "high", "xhigh", "max"] as $levels
| ($prompt | length) as $chars
| if ($c.classifier.enabled | not) or $chars < $c.classifier.min_prompt_chars
     or ($prompt | test("^\\s*(/[A-Za-z][\\w:-]*(\\s|$)|<)"))   # slash command or system message
  then "", "", "ambiguous", "", ""
  else
    [ $rules.rules[] | .weight as $w | { tier, score: ((.patterns | hits) * $w) } ]
  | (if $chars > 1200 then map(if .tier == "complex" then .score += 2 elif .tier == "hard" then .score += 1 else . end) else . end)
  | . as $scores
  | sort_by(-.score) as $s
  # The model reads short prompts, the kind it was trained on. Longer ones are left to the patterns.
  | (if $chars <= 600 then $prompt | predict($model) else null end) as $guess
  | (if $forced != "" then $forced
     elif $guess then (if $guess[0].p >= $c.classifier.min_confidence then $guess[0].class else null end)
     elif $s[0].score > 0 and $s[0].score - $s[1].score >= $c.classifier.confidence_margin then $s[0].tier
     else null end) as $verdict
  | (if $verdict == "none" then null else $verdict end) as $tier   # "none": no advice is needed
  | $c.tiers[$tier // ""] as $t
  | ((if ($rules.effort_signals.up | hits) > 0 then 1 else 0 end)
     - (if ($rules.effort_signals.down | hits) > 0 then 1 else 0 end)) as $step
  | (if $t then $levels[([0, ([4, ($levels | index($t.effort)) + $step] | min)] | max)] else "" end) as $wanted
  | (if $t and $wanted != $t.effort then $c.effort_variants[$tier][$wanted] else null end) as $variant
  | ($variant // $t) as $pick
  | (if $c.telemetry.enabled and $c.telemetry.log_classifications then
       { ts: (now | todate), session: ($hook.session_id // "unknown"), event: "classify", tier: ($tier // "ambiguous"),
         model: ($pick.model // ""), agent: ($pick.agent // ""), chars: $chars, effort: ($pick.effort // ""),
         effort_default: ($t.effort // ""), effort_signal: (if $t == null or $step == 0 then "none" elif $step > 0 then "up" else "down" end),
         effort_enforced: ($variant != null) } | tojson
     else "" end),
    (if $t and $c.classifier.inject_hint then
       ("`" + $prefix + $pick.agent + "`") as $agent
       | { hookSpecificOutput: { hookEventName: "UserPromptSubmit", additionalContext:
           ("Model-router hint: this request looks like " + $t.label + " → "
            + (if $tier == "hard" then "handle it inline if you are on a strong model, or dispatch " + $agent
               else "consider dispatching " + $agent end)
            + " (" + $pick.model + " · " + $pick.effort + "). This is a heuristic suggestion: follow the model-router policy, and ignore it if it is wrong or the task is a trivial one-off.") } } | tojson
     else "" end),
    ($tier // "ambiguous"),
    (if $verdict == null and $c.classifier.haiku_fallback then "fallback " + $c.classifier.fallback_model else "" end),
    (if $guess then $guess | map("\(.class)=\(.p * 100 | round)%") else $scores | map("\(.tier)=\(.score)") end | join(" "))
  end
