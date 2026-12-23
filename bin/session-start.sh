#!/usr/bin/env bash
# session-start.sh: SessionStart hook, plugin installs only. A plugin cannot ship a CLAUDE.md, so
# this adds the short routing policy to the session. Fail-open: any problem means no policy.
set -u
# shellcheck source=bin/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
have jq || exit 0

locale="$(router_configs | jqr -nr 'input as $a | input as $b | $a * $b | if .classifier.enabled and .inject_policy then .locale else empty end' 2>/dev/null)"
case "$locale" in "" | *[!A-Za-z_-]*) exit 0 ;; esac
stub="$ROUTER_ROOT/locales/stub.$locale.md"
[ -r "$stub" ] || stub="$ROUTER_ROOT/locales/stub.en.md"

# The plugin's agents are namespaced. A bare "Explore" would be the built-in, more expensive one.
sed -E 's/`(Explore|quick-haiku|worker-sonnet|worker-sonnet-high|deep-opus|deep-opus-medium|deep-fable)`/`model-router:\1`/g' "$stub" 2>/dev/null \
  | jqr -Rsc '{hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: .}}' 2>/dev/null
exit 0
