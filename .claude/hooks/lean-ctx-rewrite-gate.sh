#!/usr/bin/env bash
# lean-ctx's Bash rewrite hook, except under the sandbox profile (claude-setup #6).
#
# `lean-ctx hook rewrite` turns `git push ...`, `gh ...` and dozens of other commands into
# `lean-ctx -c '<command>'`. Under the sandbox that defeats `sandbox.excludedCommands`: the
# rewritten text no longer matches `git push *`, so the push runs sandboxed and fails (ssh
# refuses the store-owned config inside the namespace). Measured 2026-12-01.
#
# A settings overlay cannot remove a hook, only add one, so the profile cannot switch the
# rewrite off by itself. This gate does: the profile exports CLAUDE_SANDBOX_PROFILE (its
# `env` and .claude/bin/claude-sandboxed both set it), and the gate then passes every command
# through untouched. Without the variable it is exactly the old hook.
set -uo pipefail

if [ -n "${CLAUDE_SANDBOX_PROFILE:-}" ]; then
    cat >/dev/null
    exit 0
fi

LEAN_CTX_BIN="${LEAN_CTX_BIN:-/run/current-system/sw/bin/lean-ctx}"
[ -x "$LEAN_CTX_BIN" ] || { cat >/dev/null; exit 0; }
exec "$LEAN_CTX_BIN" hook rewrite
