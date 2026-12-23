# Tests

Run `bats tests/` from the repo root. Needs [bats-core](https://github.com/bats-core/bats-core) 1.5 or
later and `jq`. Each test uses its own temporary `CLAUDE_CONFIG_DIR`, so your `~/.claude` is not touched.
