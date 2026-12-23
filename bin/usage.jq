# Raw transcript lines in, usage per model out. Claude Code writes one line per content block and
# repeats the usage on each, so lines are grouped by message id. Requests above 100k prompt tokens
# are kept apart, because some models charge more for them. $main skips subagent lines.
[ inputs | fromjson? | select(type == "object") | select(($main | not) or (.isSidechain != true)) | .message?
  | select(type == "object" and .usage != null and (.model // "") != "" and .model != "<synthetic>") ]
| group_by(.id) | map(last)
| map(.usage as $u | ($u.cache_creation.ephemeral_1h_input_tokens? // 0) as $h
    | { model, output: ($u.output_tokens // 0), input: ($u.input_tokens // 0), cache_read: ($u.cache_read_input_tokens // 0),
        cache_write_1h: $h, cache_write: (($u.cache_creation_input_tokens // 0) - $h) }
    | .long = (.input + .cache_read + .cache_write + .cache_write_1h > 100000))
| group_by([.model, .long])
| map({ model: .[0].model, long: .[0].long, requests: length, input: (map(.input) | add), cache_read: (map(.cache_read) | add),
        cache_write: (map(.cache_write) | add), cache_write_1h: (map(.cache_write_1h) | add), output: (map(.output) | add) })
