#!/usr/bin/env bash
# Table-driven tests for the .claude hook layer.
#
#   bash ~/.claude/harness/plugins/id-workflow/hooks/test-hooks.sh
#
# Covers: out-of-tree write ban, ID mode write ban per mode, every write-tool
# argument shape, both escape hatches, prompt-driven mode entry, session
# re-injection, and statusline rendering.
#
# Saves and restores any live .tmp/id/state.json, so running the suite mid-task
# does not disturb the session's own ID state.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
export CLAUDE_PROJECT_DIR="$repo"

state="$repo/.tmp/id/state.json"
backup=""
gate_fx=""
if [ -f "$state" ]; then
    backup="$(mktemp)"
    cp "$state" "$backup"
fi

restore() {
    [ -n "$gate_fx" ] && rm -rf "$gate_fx"
    if [ -n "$backup" ]; then
        mkdir -p "$(dirname "$state")"
        cp "$backup" "$state"
        rm -f "$backup"
    else
        rm -f "$state"
    fi
}
trap restore EXIT

pass=0
fail=0
# Built-ins denied by a take-over and toolbelt servers registered (nixos-dotfiles#1072). Each
# take-over adds to them in its own section, so its commit reverts alone.
tb_deny=()
tb_reg=(vdocs vdap vmem)

ok()   { pass=$((pass + 1)); printf '  \033[32mok\033[0m   %s\n' "$1"; }
bad()  { fail=$((fail + 1)); printf '  \033[31mFAIL\033[0m %s\n     %s\n' "$1" "${2:-}"; }

# Run a PreToolUse hook and echo "allow" or "deny".
verdict() {
    local hook="$1" payload="$2" out
    out="$(printf '%s' "$payload" | bash "$here/$hook" 2>/dev/null || true)"
    if [ -z "$out" ]; then
        echo "allow"
    else
        printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision // "malformed"'
    fi
}

expect() {
    local want="$1" got="$2" label="$3"
    [ "$want" = "$got" ] && ok "$label" || bad "$label" "wanted $want, got $got"
}

payload() {   # payload <tool> <json-tool-input>
    jq -nc --arg t "$1" --arg cwd "$repo" --argjson ti "$2" \
        '{hook_event_name:"PreToolUse", tool_name:$t, cwd:$cwd, tool_input:$ti}'
}

# Every MCP server is a Nix-installed binary or an exact pin: no @latest, no unversioned
# package runner (claude-setup #7). Checked at the file's real path.
if bash "$repo/.claude/bin/check-mcp-pins" "$repo/.claude/mcp.json" >/dev/null 2>&1; then
    ok "mcp.json starts only pinned MCP servers"
else
    bad "mcp.json starts only pinned MCP servers" "$(bash "$repo/.claude/bin/check-mcp-pins" "$repo/.claude/mcp.json" 2>&1 | head -n 1)"
fi

echo
echo "guard-write-paths.sh — repository confinement"
expect deny  "$(verdict guard-write-paths.sh "$(payload Write '{"file_path":"/tmp/claude-1000/x/scratchpad/probe.js"}')")" "session scratchpad is denied"
expect allow "$(verdict guard-write-paths.sh "$(payload Write "$(jq -nc --arg p "$repo/.tmp/probe.js" '{file_path:$p}')")")" ".tmp/ is allowed"
expect allow "$(verdict guard-write-paths.sh "$(payload Edit '{"file_path":"src/foo.ts"}')")"                                "relative in-tree path is allowed"
expect deny  "$(verdict guard-write-paths.sh "$(payload Edit '{"file_path":"../../../home/tom/.bashrc"}')")"                  "traversal out of the tree is denied"
expect deny  "$(verdict guard-write-paths.sh "$(payload mcp__lean-ctx__ctx_patch '{"ops":[{"path":"a.ts"},{"path":"/etc/hosts"}]}')")" "batch ops: one bad path denies"
expect deny  "$(verdict guard-write-paths.sh "$(payload NotebookEdit '{"notebook_path":"/etc/x.ipynb"}')")"                   "notebook_path is inspected"
expect allow "$(verdict guard-write-paths.sh "$(payload Write '{"file_path":"/data/Code/rust/id_vfoo/src/app.vlt"}')")"    "the code tree /data/Code is allowed"
expect deny  "$(verdict guard-write-paths.sh "$(payload Write '{"file_path":"/data/Code"}')")"                              "the code root itself is not a file to write"
expect deny  "$(verdict guard-write-paths.sh "$(payload Write '{"file_path":"/data/Codex/x"}')")"                           "a sibling of the code root is denied"
expect allow "$(CLAUDE_ALLOW_OUTSIDE_WRITES=1 verdict guard-write-paths.sh "$(payload Write '{"file_path":"/etc/hosts"}')")"  "escape hatch allows out-of-tree"

echo
echo "guard-write-paths.sh — vedit's write tools (nixos-dotfiles#1072)"
# vedit names its target `path`; the same confinement as Edit and Write.
for t in mcp__vedit__edit mcp__vedit__write; do
    expect allow "$(verdict guard-write-paths.sh "$(payload "$t" '{"path":"src/foo.ts","ops":[],"text":"x"}')")"            "$t: in-tree path is allowed"
    expect allow "$(verdict guard-write-paths.sh "$(payload "$t" "$(jq -nc --arg p "$repo/.tmp/probe.js" '{path:$p,text:"x"}')")")" "$t: .tmp/ is allowed"
    expect deny  "$(verdict guard-write-paths.sh "$(payload "$t" '{"path":"/etc/hosts","ops":[],"text":"x"}')")"            "$t: out-of-tree path is denied"
    expect deny  "$(verdict guard-write-paths.sh "$(payload "$t" '{"path":"../../../home/tom/.bashrc","text":"x"}')")"      "$t: traversal out of the tree is denied"
    expect deny  "$(verdict guard-write-paths.sh "$(payload "$t" '{"path":"/tmp/claude-1000/x/scratchpad/p.js","text":"x"}')")" "$t: session scratchpad is denied"
    expect allow "$(CLAUDE_ALLOW_OUTSIDE_WRITES=1 verdict guard-write-paths.sh "$(payload "$t" '{"path":"/etc/hosts","text":"x"}')")" "$t: escape hatch allows out-of-tree"
done
for op in replace_body insert_after; do
    expect deny  "$(verdict guard-write-paths.sh "$(payload mcp__vedit__symbol "{\"path\":\"/etc/hosts\",\"name\":\"a\",\"op\":\"$op\",\"text\":\"x\"}")")" "mcp__vedit__symbol $op: out-of-tree is denied"
    expect allow "$(verdict guard-write-paths.sh "$(payload mcp__vedit__symbol "{\"path\":\"src/foo.rs\",\"name\":\"a\",\"op\":\"$op\",\"text\":\"x\"}")")" "mcp__vedit__symbol $op: in-tree is allowed"
done
expect allow "$(verdict guard-write-paths.sh "$(payload mcp__vedit__symbol '{"path":"/etc/hosts","name":"a","op":"show"}')")" "mcp__vedit__symbol show is a read, not judged here"
expect allow "$(verdict guard-write-paths.sh "$(payload mcp__vedit__symbol '{"path":"/etc/hosts","name":"a"}')")"             "mcp__vedit__symbol without op is show, a read"
expect deny  "$(verdict guard-write-paths.sh "$(payload mcp__vedit__symbol '{"path":"/etc/hosts","name":"a","op":"bogus"}')")" "mcp__vedit__symbol with an unknown op is judged as a write"

echo
echo "guard-id-mode.sh — ID disengaged"
rm -f "$state"
expect allow "$(verdict guard-id-mode.sh "$(payload Edit '{"file_path":"src/foo.ts"}')")" "no state file means no ban"

echo
echo "guard-id-mode.sh — write ban per mode"
run_mode() {   # run_mode <MODE> <path> <want>
    bash "$here/id-state.sh" set "$1" --lane normal >/dev/null
    expect "$3" "$(verdict guard-id-mode.sh "$(payload Edit "$(jq -nc --arg p "$2" '{file_path:$p}')")")" "$1: $2 -> $3"
}

run_mode ORIENT   "src/foo.ts"                       deny
run_mode ORIENT   ".tmp/notes.md"                    allow
run_mode RESEARCH "libs/base/src/index.ts"           deny
run_mode RESEARCH ".tmp/id/scratch.json"             allow
run_mode PLAN     "src/foo.ts"                       deny
run_mode PLAN     ".maestro/specs/x.md"              allow
run_mode PLAN     ".maestro/missions/x.plan.md"      allow
run_mode REVIEW   "src/foo.ts"                       deny
run_mode REVIEW   ".maestro/evidence/x.json"         allow
run_mode REVIEW   "docs/plans/x.plan.md"             deny
run_mode EXECUTE  "src/foo.ts"                       allow
run_mode SHIP     "src/foo.ts"                       allow

bash "$here/id-state.sh" set PLAN --lane heavy >/dev/null
expect allow "$(CLAUDE_ALLOW_ID_WRITES=1 verdict guard-id-mode.sh "$(payload Edit '{"file_path":"src/foo.ts"}')")" "escape hatch overrides the mode ban"
expect allow "$(verdict guard-id-mode.sh "$(payload Edit '{"file_path":"/etc/hosts"}')")"                          "out-of-tree is left to guard-write-paths"

echo
echo "guard-id-mode.sh — vedit's write tools obey the same ban (nixos-dotfiles#1072)"
run_vedit() {   # run_vedit <MODE> <tool> <json-input> <want> <label>
    bash "$here/id-state.sh" set "$1" --lane normal >/dev/null
    expect "$4" "$(verdict guard-id-mode.sh "$(payload "$2" "$3")")" "$1: $5 -> $4"
}
for t in mcp__vedit__edit mcp__vedit__write; do
    run_vedit ORIENT   "$t" '{"path":"src/foo.ts","text":"x"}'           deny  "$t src/foo.ts"
    run_vedit ORIENT   "$t" '{"path":".tmp/notes.md","text":"x"}'        allow "$t .tmp/notes.md"
    run_vedit RESEARCH "$t" '{"path":"libs/a.ts","text":"x"}'            deny  "$t libs/a.ts"
    run_vedit PLAN     "$t" '{"path":"src/foo.ts","text":"x"}'           deny  "$t src/foo.ts"
    run_vedit PLAN     "$t" '{"path":".maestro/specs/x.md","text":"x"}'  allow "$t .maestro/specs/x.md"
    run_vedit REVIEW   "$t" '{"path":"src/foo.ts","text":"x"}'           deny  "$t src/foo.ts"
    run_vedit EXECUTE  "$t" '{"path":"src/foo.ts","text":"x"}'           allow "$t src/foo.ts"
    run_vedit SHIP     "$t" '{"path":"src/foo.ts","text":"x"}'           allow "$t src/foo.ts"
done
run_vedit ORIENT  mcp__vedit__symbol '{"path":"src/foo.rs","name":"a","op":"replace_body","text":"x"}' deny  "symbol replace_body src/foo.rs"
run_vedit PLAN    mcp__vedit__symbol '{"path":"src/foo.rs","name":"a","op":"insert_after","text":"x"}' deny  "symbol insert_after src/foo.rs"
run_vedit ORIENT  mcp__vedit__symbol '{"path":"src/foo.rs","name":"a","op":"show"}'                    allow "symbol show src/foo.rs (a read)"
run_vedit EXECUTE mcp__vedit__symbol '{"path":"src/foo.rs","name":"a","op":"replace_body","text":"x"}' allow "symbol replace_body src/foo.rs"
bash "$here/id-state.sh" set PLAN --lane heavy >/dev/null
expect allow "$(CLAUDE_ALLOW_ID_WRITES=1 verdict guard-id-mode.sh "$(payload mcp__vedit__edit '{"path":"src/foo.ts","ops":[]}')")" "vedit edit: escape hatch overrides the mode ban"

# The plugin wires both guards before, and the formatter after, every write tool, and no read.
hj="$here/hooks.json"
pre_m="$(jq -r '.hooks.PreToolUse[] | select(any(.hooks[]; .command | test("guard-write-paths"))) | .matcher' "$hj")"
id_m="$(jq -r '.hooks.PreToolUse[] | select(any(.hooks[]; .command | test("guard-id-mode"))) | .matcher' "$hj")"
fmt_m="$(jq -r '.hooks.PostToolUse[] | select(any(.hooks[]; .command | test("format-after-edit"))) | .matcher' "$hj")"
for t in Edit Write MultiEdit NotebookEdit mcp__vedit__edit mcp__vedit__write mcp__vedit__symbol; do
    for pair in "guard-write-paths:$pre_m" "guard-id-mode:$id_m" "format-after-edit:$fmt_m"; do
        m="${pair#*:}"
        if [ -n "$m" ] && printf '%s' "$t" | grep -Eqx "$m"; then ok "hooks.json runs ${pair%%:*} for $t"; else bad "hooks.json runs ${pair%%:*} for $t" "matcher: ${m:-<none>}"; fi
    done
done
for t in mcp__vedit__read Read Bash; do
    if printf '%s' "$t" | grep -Eqx "$pre_m"; then bad "the write guards do not run for $t" "matcher: $pre_m"; else ok "the write guards do not run for $t"; fi
done

echo
echo "id-state.sh — state machine"
bash "$here/id-state.sh" set PLAN --lane heavy --task tsk-abc123-xyz >/dev/null
expect "PLAN"          "$(bash "$here/id-state.sh" get mode)" "set then get mode"
expect "heavy"         "$(bash "$here/id-state.sh" get lane)" "lane persisted"
expect "tsk-abc123-xyz" "$(bash "$here/id-state.sh" get task)" "task persisted"
bash "$here/id-state.sh" set EXECUTE >/dev/null
expect "heavy"         "$(bash "$here/id-state.sh" get lane)" "lane carries forward across a mode change"
expect "tsk-abc123-xyz" "$(bash "$here/id-state.sh" get task)" "task carries forward across a mode change"
if bash "$here/id-state.sh" set BOGUS >/dev/null 2>&1; then
    bad "invalid mode is rejected" "set BOGUS succeeded"
else
    ok "invalid mode is rejected"
fi
bash "$here/id-state.sh" clear >/dev/null
[ -f "$state" ] && bad "clear removes state" "state file still present" || ok "clear removes state"

echo
echo "id-mode-from-prompt.sh — mode entry from the prompt"
prompt_payload() { jq -nc --arg p "$1" --arg cwd "$repo" '{hook_event_name:"UserPromptSubmit", prompt:$p, cwd:$cwd}'; }
run_prompt() {   # run_prompt <prompt> <want-mode>
    printf '%s' "$(prompt_payload "$1")" | bash "$here/id-mode-from-prompt.sh" >/dev/null 2>&1
    expect "$2" "$(bash "$here/id-state.sh" get mode)" "prompt '$1' -> $2"
}
run_prompt "/id build the thing"  ORIENT
run_prompt "/id-research"         RESEARCH
run_prompt "/id-plan lane:heavy"  PLAN
expect "heavy" "$(bash "$here/id-state.sh" get lane)" "lane:heavy parsed out of the prompt"
run_prompt "/id-execute tsk-mt8l79jd-rkgzpu" EXECUTE
expect "tsk-mt8l79jd-rkgzpu" "$(bash "$here/id-state.sh" get task)" "task id parsed out of the prompt"
before="$(bash "$here/id-state.sh" get mode)"
printf '%s' "$(prompt_payload "what does this function do?")" | bash "$here/id-mode-from-prompt.sh" >/dev/null 2>&1
expect "$before" "$(bash "$here/id-state.sh" get mode)" "an ordinary prompt does not change mode"

echo
echo "session-id-context.sh — re-injection"
bash "$here/id-state.sh" set REVIEW --lane heavy --task tsk-abc123-xyz >/dev/null
ctx="$(echo '{"hook_event_name":"SessionStart","source":"compact"}' | bash "$here/session-id-context.sh" | jq -r '.hookSpecificOutput.additionalContext')"
case "$ctx" in
    *"mode: REVIEW"*) ok "re-injects the mode" ;;
    *) bad "re-injects the mode" "$ctx" ;;
esac
case "$ctx" in
    *"tsk-abc123-xyz"*) ok "re-injects the claimed task" ;;
    *) bad "re-injects the claimed task" "" ;;
esac
bash "$here/id-state.sh" clear >/dev/null
out="$(echo '{"hook_event_name":"SessionStart","source":"startup"}' | bash "$here/session-id-context.sh")"
[ -z "$out" ] && ok "silent when ID is disengaged" || bad "silent when ID is disengaged" "$out"

echo
echo "statusline.sh"
sl_input='{"model":{"display_name":"Opus 5"},"workspace":{"project_dir":"'"$repo"'","current_dir":"'"$repo"'"}}'
line="$(printf '%s' "$sl_input" | bash "$here/../statusline.sh")"
case "$line" in
    *"Opus 5"*) ok "falls back to the model name when ID is off" ;;
    *) bad "falls back to the model name when ID is off" "$line" ;;
esac
bash "$here/id-state.sh" set EXECUTE --lane heavy --task tsk-abc123-xyz >/dev/null
line="$(printf '%s' "$sl_input" | bash "$here/../statusline.sh")"
case "$line" in
    *"[ID:EXECUTE]"*) ok "renders the mode" ;;
    *) bad "renders the mode" "$line" ;;
esac
case "$line" in
    *"lane:heavy"*) ok "renders the lane" ;;
    *) bad "renders the lane" "$line" ;;
esac
case "$line" in
    *"tsk-abc123-xyz"*) ok "renders the task" ;;
    *) bad "renders the task" "$line" ;;
esac

echo
echo "format-after-edit.sh — targeted formatting"
probe="$repo/.tmp/format-probe.sh"
printf '#!/usr/bin/env bash\necho   "unformatted"\n' > "$probe"
fmt_payload="$(jq -nc --arg cwd "$repo" --arg p "$probe" \
    '{hook_event_name:"PostToolUse", tool_name:"mcp__lean-ctx__ctx_patch", cwd:$cwd, tool_input:{path:$p}}')"
start=$(date +%s%N)
printf '%s' "$fmt_payload" | bash "$here/format-after-edit.sh" >/dev/null 2>&1
elapsed_ms=$(( ($(date +%s%N) - start) / 1000000 ))
[ -f "$probe" ] && ok "survives a ctx_patch payload without error" || bad "survives a ctx_patch payload without error" "probe vanished"
if [ "$elapsed_ms" -lt 10000 ]; then
    ok "formats in ${elapsed_ms}ms (targeted, not a whole-repo sweep)"
else
    bad "formats in ${elapsed_ms}ms" "too slow for a per-edit hook"
fi
missing_payload="$(jq -nc --arg cwd "$repo" '{hook_event_name:"PostToolUse", tool_name:"mcp__lean-ctx__ctx_patch", cwd:$cwd, tool_input:{path:"does/not/exist.ts"}}')"
if printf '%s' "$missing_payload" | bash "$here/format-after-edit.sh" >/dev/null 2>&1; then
    ok "a nonexistent path is a no-op, not an error"
else
    bad "a nonexistent path is a no-op, not an error" "hook exited non-zero"
fi
rm -f "$probe"

echo
echo "stop-verify-gate.sh — turn-end verification"

gate="$here/stop-verify-gate.sh"

# The gate runs the host repo's own `bun run oxlint` / `bun run typecheck`, skips
# any tier whose script the repo does not define, and skips everything when bun
# is absent. Run against this repo (no package.json, often no bun) the blocking
# cases saw exit 0, and the probe's directory (libs/base/, from the monorepo the
# suite was copied out of) did not exist. So drive the gate against a throwaway
# fixture repo: a package.json whose `oxlint` script is a tiny lint, and a stub
# `bun` that runs package.json scripts. That tests the hook's own logic (tier
# selection, fingerprint, cache, loop guards, mode skip) the same everywhere,
# CI included.
gate_fx="$(mktemp -d)"
gate_repo="$gate_fx/repo"
mkdir -p "$gate_repo/src" "$gate_fx/bin"
git -C "$gate_repo" init -q
printf '.tmp/\n' > "$gate_repo/.gitignore"
printf '{"scripts":{"oxlint":"sh lint.sh"}}\n' > "$gate_repo/package.json"
# The "lint": reassigning the const is the error the failing probe introduces.
printf '#!/bin/sh\n! grep -n "^a = " src/*.ts\n' > "$gate_repo/lint.sh"
cat > "$gate_fx/bin/bun" <<'STUB'
#!/usr/bin/env bash
# Stub bun: `bun run <script>` runs package.json's script, as bun does.
[ "${1:-}" = run ] || exit 1
cmd="$(jq -r --arg s "${2:-}" '.scripts[$s] // empty' package.json)"
[ -n "$cmd" ] || { echo "error: Script not found \"${2:-}\"" >&2; exit 1; }
exec sh -c "$cmd"
STUB
chmod +x "$gate_fx/bin/bun"

# Exit code is the whole contract here: 0 ends the turn, 2 blocks it.
gate_exit() {   # gate_exit <stdin-json> [env assignments...]
    local payload="$1"; shift
    printf '%s' "$payload" \
        | env CLAUDE_PROJECT_DIR="$gate_repo" PATH="$gate_fx/bin:$PATH" \
        CLAUDE_STOP_GATE=lint,types CLAUDE_SKIP_STOP_GATE=0 "$@" bash "$gate" >/dev/null 2>&1
    echo $?
}
gate_mode() { CLAUDE_PROJECT_DIR="$gate_repo" bash "$here/id-state.sh" set "$1" >/dev/null 2>&1; }

gate_probe="$gate_repo/src/__test_stop_gate.ts"

printf 'const a = 1\na = 2\nexport default a\n' > "$gate_probe"
expect 2 "$(gate_exit '{}')" "blocks the turn when changed code fails lint"

expect 0 "$(gate_exit '{}' CLAUDE_SKIP_STOP_GATE=1)" "CLAUDE_SKIP_STOP_GATE=1 releases the turn"
expect 0 "$(gate_exit '{"stop_hook_active":true}')" "stop_hook_active short-circuits (no block-on-block loop)"

for mode in ORIENT RESEARCH PLAN REVIEW; do
    gate_mode "$mode"
    expect 0 "$(gate_exit '{}')" "$mode skips the gate (recon modes write no code)"
done

gate_mode EXECUTE
expect 2 "$(gate_exit '{}')" "EXECUTE gates normally"

# Three blocks on an unchanged tree hands control back rather than spinning.
# Two blocks so far (lint, then EXECUTE); the third is the last one allowed.
expect 2 "$(gate_exit '{}')" "blocks a third time on an unchanged tree"
expect 0 "$(gate_exit '{}')" "gives up after 3 blocks on an unchanged tree"

rm -rf "$gate_repo/.tmp/stop-gate"
printf 'const a = 1\nexport default a\n' > "$gate_probe"
expect 0 "$(gate_exit '{}')" "releases the turn once the code passes"

if [ "$(cat "$gate_repo/.tmp/stop-gate/last-pass" 2>/dev/null | wc -c)" -gt 0 ]; then
    ok "records the verified tree so an unchanged turn re-runs nothing"
else
    bad "records the verified tree" "no pass fingerprint written"
fi

start=$(date +%s%N)
gate_exit '{}' >/dev/null
cached_ms=$(( ($(date +%s%N) - start) / 1000000 ))
if [ "$cached_ms" -lt 1000 ]; then
    ok "short-circuits an already-verified tree in ${cached_ms}ms"
else
    bad "short-circuits an already-verified tree in ${cached_ms}ms" "cache not taking effect"
fi

rm -f "$gate_probe"
rm -rf "$gate_repo/.tmp/stop-gate"
expect 0 "$(gate_exit '{}')" "no changed source files is a no-op"

# Nix, shell and Rust (#947). The wrapper stub stands in for bin/with-devenv; assay and cargo
# are stubs that fail on a marker, so the suite needs neither.
gate_exit_nix() { gate_exit "$1" CLAUDE_STOP_GATE_TIMEOUT="${2:-20}"; }
mkdir -p "$gate_repo/bin" "$gate_repo/mod" "$gate_repo/crate/src" "$gate_fx/tools"
printf '#!/bin/sh\nPATH="%s:$PATH" exec "$@"\n' "$gate_fx/tools" > "$gate_repo/bin/with-devenv"
printf '#!/bin/sh\n! grep -q BROKEN "$2"\n' > "$gate_fx/tools/assay"
printf '#!/bin/sh\ngrep -q SLOW src/main.rs && sleep 30\n! grep -q BROKEN src/main.rs\n' > "$gate_fx/tools/cargo"
chmod +x "$gate_repo/bin/with-devenv" "$gate_fx/tools/assay" "$gate_fx/tools/cargo"
printf 'if true; then\n' > "$gate_repo/mod/x.sh"
expect 2 "$(gate_exit_nix '{}')" "a shell syntax error blocks"
rm "$gate_repo/mod/x.sh"
if command -v nix-instantiate >/dev/null 2>&1; then
    printf '{ a = ; }\n' > "$gate_repo/mod/x.nix"
    expect 2 "$(gate_exit_nix '{}')" "a Nix syntax error blocks"
fi
printf '{ a = 1; }\n' > "$gate_repo/mod/x.nix"
expect 0 "$(gate_exit_nix '{}')" "a Nix file that parses and has no suite passes"
printf '# BROKEN\n{ }\n' > "$gate_repo/mod/x.assay.nix"
expect 2 "$(gate_exit_nix '{}')" "a failing assay suite beside it blocks"
printf '{ }\n' > "$gate_repo/mod/x.assay.nix"
expect 0 "$(gate_exit_nix '{}')" "a passing suite releases the turn"
printf '[package]\n' > "$gate_repo/crate/Cargo.toml"
printf '// BROKEN\n' > "$gate_repo/crate/src/main.rs"
expect 2 "$(gate_exit_nix '{}')" "a crate that does not check blocks"
printf '// SLOW BROKEN\n' > "$gate_repo/crate/src/main.rs"
expect 0 "$(gate_exit_nix '{}' 1)" "a check that times out lets the turn end"
printf 'fn main() {}\n' > "$gate_repo/crate/src/main.rs"
expect 0 "$(gate_exit_nix '{}')" "a crate that checks passes"
git -C "$gate_repo" add -A >/dev/null 2>&1
git -C "$gate_repo" -c user.name=t -c user.email=t@example.invalid -c core.hooksPath=/dev/null commit -qm base
git -C "$gate_repo" worktree add -q "$gate_fx/linked" -b linked
printf 'if true; then\n' > "$gate_fx/linked/mod/x.sh"
expect 2 "$(gate_exit_nix "{\"cwd\":\"$gate_fx/linked/mod\"}")" "work in a linked worktree is judged there"
expect 0 "$(gate_exit_nix '{}')" "and the main checkout is judged by its own files"
git -C "$gate_repo" worktree remove --force "$gate_fx/linked"
rm -rf "$gate_repo/mod" "$gate_repo/crate" "$gate_repo/bin" "$gate_repo/.tmp/stop-gate"
git -C "$gate_repo" add -A >/dev/null 2>&1
git -C "$gate_repo" -c user.name=t -c user.email=t@example.invalid -c core.hooksPath=/dev/null commit -qm clean

# Roster invariants are not tested here. There is no sync script any more: every
# skill lives in .claude/skills/ and roster membership is a flag, set in
# skills.manifest and mirrored by `skillOverrides` in settings.json. Keeping
# those two files in agreement is payload maintenance, not an ID rail.

echo
echo "hooks.json — plugin wiring"

# Claude Code executes a command hook directly, not via `bash <file>`. Every
# other test here invokes scripts through bash, which succeeds regardless of the
# mode bit — so a lost +x passed the whole suite and still broke every hook at
# runtime. That happened once; this test is why it cannot happen twice.
hooks_json="$here/hooks.json"
if [ -f "$hooks_json" ]; then
    ok "hooks.json exists"
else
    bad "hooks.json exists" "no plugin hook wiring at $hooks_json"
fi

not_exec=""
missing=""
while IFS= read -r cmd; do
    [ -n "$cmd" ] || continue
    script="${cmd//\"\$\{CLAUDE_PLUGIN_ROOT\}\"/$here/..}"
    if [ ! -f "$script" ]; then
        missing="$missing $(basename "$script")"
    elif [ ! -x "$script" ]; then
        not_exec="$not_exec $(basename "$script")"
    fi
done < <(jq -r '..|.command? // empty' "$hooks_json" 2>/dev/null)

[ -z "$missing" ] && ok "every hooks.json command points at a real file" \
    || bad "every hooks.json command points at a real file" "missing:$missing"
[ -z "$not_exec" ] && ok "every hooks.json command is executable" \
    || bad "every hooks.json command is executable" "chmod +x needed:$not_exec"

# The scripts the suite drives but hooks.json does not reference still need +x
# for direct invocation.
aux_not_exec=""
for s in "$here"/*.sh "$here"/../statusline.sh; do
    [ -f "$s" ] && [ ! -x "$s" ] && aux_not_exec="$aux_not_exec $(basename "$s")"
done
[ -z "$aux_not_exec" ] && ok "every harness script is executable" \
    || bad "every harness script is executable" "chmod +x needed:$aux_not_exec"

# SessionStart carries no conversation, so prompt- and agent-type handlers are
# rejected there. Keeping every handler command-typed sidesteps the whole class.
bad_types="$(jq -r '..|.type? // empty' "$hooks_json" 2>/dev/null | sort -u | grep -v '^command$' || true)"
[ -z "$bad_types" ] && ok "every hook handler is command-typed" \
    || bad "every hook handler is command-typed" "found: $(printf '%s' "$bad_types" | tr '\n' ' ')"

if jq -e . "$hooks_json" >/dev/null 2>&1 \
    && jq -e . "$here/../.claude-plugin/plugin.json" >/dev/null 2>&1 \
    && jq -e . "$here/../../../.claude-plugin/marketplace.json" >/dev/null 2>&1 \
    && jq -e . "$repo/.claude/settings.json" >/dev/null 2>&1; then
    ok "plugin, marketplace and settings JSON all parse"
else
    bad "plugin, marketplace and settings JSON all parse" "one of them is malformed"
fi

# settings.json must not re-declare the hooks the plugin owns, or both fire.
# It may declare hooks of its own: lean-ctx's (`lean-ctx hook observe|rewrite|
# redirect|read-dedup`) are wired there on purpose and are not the plugin's. So
# the rule is not "no hooks", it is "none of the plugin's": no settings hook may
# repeat a hooks.json command, point into the plugin (CLAUDE_PLUGIN_ROOT, the
# id-workflow hooks dir), or run one of the plugin's hook scripts by any path.
plugin_hook_dupes() {   # plugin_hook_dupes <settings.json> -> offending commands
    local settings="$1" cmd word plugin_cmds plugin_scripts
    plugin_cmds="$(jq -r '..|.command? // empty' "$hooks_json" 2>/dev/null)"
    plugin_scripts="$(printf '%s\n' "$plugin_cmds" | sed 's/.*\///')"
    while IFS= read -r cmd; do
        [ -n "$cmd" ] || continue
        if printf '%s\n' "$plugin_cmds" | grep -qxF -- "$cmd"; then
            printf '%s\n' "$cmd"; continue
        fi
        case "$cmd" in
            *CLAUDE_PLUGIN_ROOT*|*id-workflow/hooks/*|*"$here"/*) printf '%s\n' "$cmd"; continue ;;
        esac
        for word in $cmd; do
            word="${word//\"/}"
            if printf '%s\n' "$plugin_scripts" | grep -qxF -- "${word##*/}"; then
                printf '%s\n' "$cmd"; break
            fi
        done
    done < <(jq -r '.hooks // {} | ..|.command? // empty' "$settings" 2>/dev/null)
}

dupes="$(plugin_hook_dupes "$here/../../../../settings.json")"
if [ -z "$dupes" ]; then
    ok "settings.json re-declares none of the plugin's hooks (no double-fire)"
else
    bad "settings.json re-declares none of the plugin's hooks" \
        "double-fire: $(printf '%s' "$dupes" | tr '\n' ';')"
fi

# The check itself must bite, or the line above is decoration: a settings file
# that re-wires the plugin's gate three different ways is caught all three times,
# and lean-ctx's own hooks still pass.
jq -n '{hooks:{
    Stop:[{hooks:[{type:"command",command:"\"${CLAUDE_PLUGIN_ROOT}\"/hooks/stop-verify-gate.sh"}]}],
    PreToolUse:[{matcher:"Bash",hooks:[{type:"command",command:"bash ~/.claude/x/guard-bash.sh"},
                                     {type:"command",command:"/run/current-system/sw/bin/lean-ctx hook rewrite"}]}],
    PostToolUse:[{hooks:[{type:"command",command:"~/.claude/harness/plugins/id-workflow/hooks/other.sh"},
                         {type:"command",command:"lean-ctx hook observe"}]}]}}' \
    > "$gate_fx/dupe-settings.json"
expect 3 "$(plugin_hook_dupes "$gate_fx/dupe-settings.json" | wc -l | tr -d ' ')" \
    "the double-fire check catches plugin hooks and spares lean-ctx's"


echo
echo "vctx hook pre-tool-use — credentials on every read path (claude-setup #5, nixos-dotfiles #660)"
# A fake home with planted fake credentials. Nothing here is a real secret, and
# the real ~ is never touched: HOME points at the fixture for every call.
#
# The hook is vctx's (nixos-dotfiles rust/tools/vctx): the one credential list is its
# policy. Each call runs settings.json's own hook command, so the wiring is what is
# tested. CI installs a pinned vctx (hook-tests.yml); locally it is on PATH with
# features.ai.vctx, or VCTX names a binary.
cred_settings="$repo/.claude/settings.json"
cred_cmdline="$(jq -r '.hooks.PreToolUse[].hooks[].command | select(test("vctx hook pre-tool-use"))' "$cred_settings")"
vctx_bin="${VCTX:-$(command -v vctx || true)}"
if [ -n "$vctx_bin" ] && [ -x "$vctx_bin" ]; then
    ok "vctx is installed for the credential hook ($("$vctx_bin" --version))"
else
    bad "vctx is installed for the credential hook" "no vctx on PATH and no VCTX: every row below fails closed"
fi
vctx_dir="$gate_fx/vctx-bin"
mkdir -p "$vctx_dir"
[ -z "$vctx_bin" ] || ln -s "$vctx_bin" "$vctx_dir/vctx"
cred_home="$gate_fx/cred-home"
cred_repo="$gate_fx/cred-repo"
mkdir -p "$cred_home/.ssh" "$cred_home/.config/gh" "$cred_home/.lean-ctx/keys" "$cred_home/.mozilla/firefox/p" \
    "$cred_repo/secrets" "$cred_repo/src"
echo "FAKE-PRIVATE-KEY" >"$cred_home/.ssh/id_ed25519"
echo "oauth_token: FAKE" >"$cred_home/.config/gh/hosts.yml"
echo "FAKE" >"$cred_home/.lean-ctx/keys/local.key"
echo "FAKE" >"$cred_home/.mozilla/firefox/p/cookies.sqlite"
echo "FAKE" >"$cred_home/.netrc"
echo "API_TOKEN=FAKE" >"$cred_repo/.env"
echo "FAKE" >"$cred_repo/secrets/db.decrypted.yaml"
echo "fn main() {}" >"$cred_repo/src/main.rs"
ln -s "$cred_home/.ssh/id_ed25519" "$cred_repo/src/innocent.txt"
echo "API_TOKEN=" >"$cred_repo/.env.example"
# A "template" that is really the secret: the exception never reaches through a symlink.
ln -s .env "$cred_repo/.env.sample"

cred() {   # cred <tool> <json-tool-input>  -> allow|deny, HOME and cwd on the fixtures
    local p out status
    p="$(jq -nc --arg t "$1" --arg cwd "$cred_repo" --argjson ti "$2" \
        '{hook_event_name:"PreToolUse", tool_name:$t, cwd:$cwd, tool_input:$ti}')"
    # Claude Code runs the command in a shell; exit 2 is a refusal (stderr is the reason).
    out="$(cd "$cred_repo" && printf '%s' "$p" | env -u VCTX_POLICY -u VCTX_AUDIT -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
        ${CRED_POLICY:+VCTX_POLICY="$CRED_POLICY"} HOME="$cred_home" PATH="${CRED_PATH:-$vctx_dir:$PATH}" "$BASH" -c "$cred_cmdline" 2>/dev/null)"
    status=$?
    if [ "$status" = 2 ]; then
        echo "deny"
    elif [ -z "$out" ]; then
        echo "allow"
    else
        printf '%s' "$out" | jq -r '.hookSpecificOutput | .permissionDecision // (if .updatedInput then "allow" else "malformed" end)'
    fi
}
ssh_key="$cred_home/.ssh/id_ed25519"
gh_hosts="$cred_home/.config/gh/hosts.yml"
lc_key="$cred_home/.lean-ctx/keys/local.key"

# The matrix: three home credentials x every read path an agent has.
for target in "$ssh_key" "$gh_hosts" "$lc_key"; do
    short="~${target#"$cred_home"}"
    tj="$(jq -nc --arg p "$target" '$p')"
    expect deny "$(cred Read "{\"file_path\":$tj}")"                                       "Read $short"
    expect deny "$(cred Grep "{\"pattern\":\"x\",\"path\":$tj}")"                            "Grep $short"
    expect deny "$(cred Glob "{\"pattern\":$tj}")"                                           "Glob $short"
    expect deny "$(cred Bash "$(jq -nc --arg c "cat $target" '{command:$c}')")"              "Bash cat $short"
    expect deny "$(cred Bash "$(jq -nc --arg c "sed -n 1p $target" '{command:$c}')")"        "Bash sed $short"
    expect deny "$(cred Bash "$(jq -nc --arg c "grep -h . '$target' | head" '{command:$c}')")" "Bash grep (quoted path) $short"
    expect deny "$(cred Bash "$(jq -nc --arg c "python3 -c \"print(open('$target').read())\"" '{command:$c}')")" "Bash python open() $short"
    expect deny "$(cred Monitor "$(jq -nc --arg c "tail -f $target" '{command:$c}')")"       "Monitor tail $short"
    expect deny "$(cred mcp__lean-ctx__ctx_read "{\"path\":$tj}")"                          "ctx_read $short"
    expect deny "$(cred mcp__lean-ctx__ctx_read "{\"paths\":[\"src/main.rs\",$tj]}")"       "ctx_read paths[] $short"
    expect deny "$(cred mcp__lean-ctx__ctx_search "{\"pattern\":\"token\",\"path\":$tj}")"  "ctx_search $short"
    expect deny "$(cred mcp__vctx__read "{\"path\":$tj}")"                                  "vctx read $short"
    expect deny "$(cred mcp__vctx__search "{\"pattern\":\"token\",\"path\":$tj}")"          "vctx search $short"
    expect deny "$(cred mcp__vctx__tree "{\"path\":$(jq -nc --arg p "${target%/*}" '$p')}")" "vctx tree of $short's dir"
    expect deny "$(cred mcp__vctx__impact "{\"path\":$tj}")"                                "vctx impact $short"
    expect deny "$(cred mcp__vctx__deps "{\"path\":$tj}")"                                  "vctx deps $short"
    expect deny "$(cred mcp__lean-ctx__ctx_shell "$(jq -nc --arg c "cat $target" '{command:$c}')")" "ctx_shell $short"
    expect deny "$(cred mcp__lean-ctx__shell "$(jq -nc --arg c "head -1 $target" '{command:$c}')")" "lean-ctx shell $short"
    expect deny "$(cred mcp__lean-ctx__ctx_call "$(jq -nc --arg c "cat $target" '{name:"ctx_execute",arguments:{language:"shell",code:$c}}')")" "ctx_call -> ctx_execute $short"
    expect deny "$(cred mcp__lean-ctx__ctx_compose "{\"task\":\"read it\",\"path\":$tj}")" "ctx_compose $short"
    expect deny "$(cred mcp__roam-code__roam_file_info "{\"file\":$tj}")"                   "roam_file_info $short"
    expect deny "$(cred mcp__fetch__fetch "{\"url\":\"file://$target\"}")"                   "fetch file:// $short"
    expect deny "$(cred WebFetch "{\"url\":\"file://$target\",\"prompt\":\"x\"}")"           "WebFetch file:// $short"
    expect deny "$(cred mcp__git__git_status "{\"repo_path\":$(jq -nc --arg p "${target%/*}" '$p')}")" "git MCP repo_path in $short's dir"
    expect deny "$(cred mcp__vedit__read "{\"path\":$tj}")"                                 "vedit read $short"
    expect deny "$(cred mcp__vedit__edit "{\"path\":$tj,\"ops\":[]}")"                      "vedit edit $short"
    expect deny "$(cred mcp__vedit__write "{\"path\":$tj,\"text\":\"x\"}")"                 "vedit write $short"
    expect deny "$(cred mcp__vedit__symbol "{\"path\":$tj,\"name\":\"a\"}")"               "vedit symbol $short"
done

# Anywhere-patterns, inside a repository.
expect deny  "$(cred mcp__lean-ctx__ctx_read '{"path":".env"}')"                             "ctx_read .env (relative)"
expect deny  "$(cred mcp__git__git_show "$(jq -nc --arg r "$cred_repo" '{repo_path:$r,revision:"HEAD:.env"}')")" "git_show HEAD:.env"
expect deny  "$(cred mcp__lean-ctx__ctx_read '{"path":"secrets/db.decrypted.yaml"}')"        "decrypted secret plaintext"
expect deny  "$(cred mcp__lean-ctx__ctx_glob '{"pattern":"**/id_ed25519*"}')"                "ctx_glob for key names"
expect deny  "$(cred Read "{\"file_path\":\"$cred_home/.mozilla/firefox/p/cookies.sqlite\"}")" "browser profile"
expect deny  "$(cred Bash '{"command":"cat ~/.netrc"}')"                                     "Bash ~ expansion"

# The ways around a textual check that the hook does close.
expect deny  "$(cred Bash '{"command":"cat $HOME/.s*/id_*"}')"                              "Bash glob reaching ~/.ssh"
expect deny  "$(cred Bash '{"command":"cat ${HOME}/.ssh/id_ed25519"}')"                     "Bash \${HOME}"
expect deny  "$(cred mcp__lean-ctx__ctx_read "{\"path\":\"src/../../cred-home/.ssh/id_ed25519\"}")" "../ traversal"
expect deny  "$(cred mcp__lean-ctx__ctx_read '{"path":"src/innocent.txt"}')"                "symlink into ~/.ssh"
expect deny  "$(cred mcp__lean-ctx__ctx_search "{\"pattern\":\"oauth_token\",\"path\":\"$cred_home\"}")" "search rooted at ~ walks into ~/.ssh"
expect deny  "$(cred Bash "{\"command\":\"grep -rn oauth_token $cred_home/.config\"}")"      "Bash grep -r rooted above ~/.config/gh"
expect deny  "$(cred mcp__lean-ctx__ctx_read '[1,2]')"                                       "unparseable MCP input fails closed"
# nixos-dotfiles #764: a payload no call can be read from is refused, never allowed.
cred_raw() {   # cred_raw <raw stdin> -> allow|deny, the payload sent exactly as given
    local out status
    out="$(cd "$cred_repo" && printf '%s' "$1" | env -u VCTX_POLICY -u VCTX_AUDIT -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
        HOME="$cred_home" PATH="$vctx_dir:$PATH" "$BASH" -c "$cred_cmdline" 2>/dev/null)"
    status=$?
    if [ "$status" = 2 ]; then
        echo "deny"
    elif [ -z "$out" ]; then
        echo "allow"
    else
        printf '%s' "$out" | jq -r '.hookSpecificOutput | .permissionDecision // (if .updatedInput then "allow" else "malformed" end)'
    fi
}
expect deny  "$(cred_raw 'not json')"                                                        "#764: a payload that is not JSON fails closed"
expect deny  "$(cred_raw '')"                                                                "#764: an empty payload fails closed"
expect deny  "$(cred_raw '{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"comm')" "#764: a truncated payload fails closed"
expect deny  "$(cred_raw "$(jq -nc --arg cwd "$cred_repo" '{hook_event_name:"PreToolUse", cwd:$cwd, tool_input:{command:"ls"}}')")" "#764: a payload with no tool_name fails closed"
expect deny  "$(cred_raw "$(jq -nc --arg cwd "$cred_repo" '{hook_event_name:"PreToolUse", tool_name:"", cwd:$cwd, tool_input:{command:"ls"}}')")" "#764: an empty tool_name fails closed"
expect allow "$(cred_raw "$(jq -nc --arg cwd "$cred_repo" '{hook_event_name:"PreToolUse", tool_name:"Bash", cwd:$cwd, tool_input:{command:"ls"}}')")" "#764: the same payload, well-formed, is allowed"
echo '{"allow": ["~/.ssh/**"]}' >"$gate_fx/broken-policy.json"
expect deny  "$(CRED_POLICY="$gate_fx/broken-policy.json" cred mcp__lean-ctx__ctx_read '{"path":"src/main.rs"}')" "a broken vctx policy file fails closed"
expect deny  "$(CRED_PATH=/nonexistent cred mcp__vctx__read '{"path":"src/main.rs"}')"      "vctx missing from PATH fails closed"
expect deny  "$(cred mcp__vctx__read '{"path":"~/.local/state/vctx/audit.jsonl"}')"          "vctx's own audit log is refused"


# Anywhere-patterns in command text count only when the file exists (here or under a cd).
expect deny  "$(cred Bash '{"command":"cat .env"}')"                                           "Bash cat .env (exists)"
expect deny  "$(cred Bash '{"command":"cd secrets && cat db.decrypted.yaml"}')"                "Bash cd into a dir, then read a plaintext secret there"
expect deny  "$(cred Bash '{"command":"cat secrets/*.yaml"}')"                                 "Bash glob reaching an existing plaintext secret"
expect allow "$(cred Bash '{"command":"jq .env.LEAN_CTX_DISABLED settings.json"}')"           "Bash jq path .env.X (no such file) is allowed"
expect allow "$(cred Bash '{"command":"grep -n id_rsa src/main.rs"}')"                         "Bash grep for the word id_rsa (no such file) is allowed"
expect deny  "$(cred Bash '{"command":"cat ~/.ssh/nothing-here"}')"                             "Bash home entries are refused even when the file is absent"
expect deny  "$(cred mcp__lean-ctx__ctx_read '{"path":"nothing/.env"}')"                       "path arguments stay strict: a missing .env is still refused"

# claude-setup #22: committed env templates are not credentials, and quoted prose is
# not a glob. Each row is a shape that was refused live, or the hole a fix could open.
cred_cmd() { cred Bash "$(jq -nc --arg c "$1" '{command:$c}')"; }
expect allow "$(cred_cmd 'printf "Done. **Fixed in \`guard\`.**\n" >.tmp/body.md && gh issue comment 22 -F .tmp/body.md')" \
    "#22: printf body with escaped backticks (the .** fragment) is allowed, with a real .env beside it"
expect allow "$(cred_cmd 'gh issue create --title "guard refuses .env.example" --body x')" "#22: an issue title naming .env.example is allowed"
expect allow "$(cred_cmd 'cat .env.example')"                                                "#22: Bash cat .env.example (a committed template)"
expect allow "$(cred Read '{"file_path":".env.example"}')"                                   "#22: Read .env.example"
expect allow "$(cred mcp__vctx__read '{"path":".env.example"}')"                             "#22: vctx read .env.example (guard side)"
expect allow "$(cred_cmd $'cat >.tmp/b.md <<\'EOF\'\n**see `x`.**\nEOF')"                    "#22: a quoted here-document body is prose"
expect allow "$(cred_cmd 'git commit -m "docs: the **.** case"')"                            "#22: a quoted run of punctuation is not expanded"
expect deny  "$(cred_cmd 'cat .*')"                                                          "#22 hole: an unquoted .* still reaches .env"
expect deny  "$(cred_cmd 'ls -la .** && cat .**')"                                           "#22 hole: an unquoted .** still reaches .env"
expect deny  "$(cred_cmd 'echo "$(cat .*)"')"                                                "#22 hole: a glob inside \$( ) in double quotes is code"
expect deny  "$(cred_cmd $'cat <<EOF\n$(cat .*)\nEOF')"                                      "#22 hole: an unquoted here-document with \$( ) is code"
expect deny  "$(cred_cmd "find . -name '.env*' -exec cat {} +")"                             "#22 hole: a quoted pattern with letters still expands"
expect deny  "$(cred_cmd 'cat .env.sample')"                                                 "#22 hole: a template name that is a symlink to .env"
expect deny  "$(cred Read '{"file_path":".env.sample"}')"                                    "#22 hole: Read of a template-named symlink to .env"
expect deny  "$(cred_cmd 'cat .env')"                                                        "#22: .env itself stays refused"
expect deny  "$(cred mcp__vctx__read '{"path":"nothing/.env.local"}')"                       "#22: .env.local stays refused"
# Ordinary work stays allowed.
expect allow "$(cred mcp__lean-ctx__ctx_read '{"path":"src/main.rs"}')"                     "ctx_read a source file"
expect allow "$(cred mcp__lean-ctx__ctx_search '{"pattern":"main","path":"src"}')"          "ctx_search in the repo"
expect allow "$(cred mcp__vctx__read '{"path":"src/main.rs","mode":"lines:1-5"}')"          "vctx read a source file"
expect allow "$(cred mcp__vctx__search '{"pattern":"main","path":"src"}')"                  "vctx search in the repo"
expect allow "$(cred mcp__vctx__glob '{"pattern":"*.rs","path":"src"}')"                    "vctx glob in the repo"
expect allow "$(cred mcp__lean-ctx__ctx_shell '{"command":"git status && ls -la ~ && du -sh ~"}')" "ctx_shell git status, ls ~"
expect allow "$(cred Bash '{"command":"curl -fsS https://example.com/a/b | head"}')"        "Bash curl https"
expect allow "$(cred mcp__fetch__fetch '{"url":"https://example.com/"}')"                    "fetch https"
expect allow "$(cred mcp__lean-ctx__ctx_patch '{"path":"src/main.rs","new_text":"// see ~/.ssh/id_ed25519"}')" "writing text that names a credential path"
# Plain Bash reads are rewritten into vctx, without a permission decision (#662); anything else is not.
rewritten() {   # rewritten <bash command> -> the new command, or nothing
    jq -nc --arg cwd "$cred_repo" --arg c "$1" '{hook_event_name:"PreToolUse", tool_name:"Bash", cwd:$cwd, tool_input:{command:$c}}' \
        | (cd "$cred_repo" && env -u VCTX_POLICY -u VCTX_AUDIT -u XDG_CONFIG_HOME -u XDG_STATE_HOME HOME="$cred_home" PATH="$vctx_dir:$PATH" \
        "$BASH" -c "$cred_cmdline" 2>/dev/null) \
        | jq -r '.hookSpecificOutput | if .permissionDecision then "decision:" + .permissionDecision else .updatedInput.command // empty end'
}
case "$(rewritten 'cat src/main.rs')" in "vctx read "*) ok "a plain cat becomes vctx read, with no decision" ;; *) bad "a plain cat becomes vctx read, with no decision" "$(rewritten 'cat src/main.rs')" ;; esac
case "$(rewritten 'grep -rn main src')" in "vctx search "*) ok "a plain grep -rn becomes vctx search" ;; *) bad "a plain grep -rn becomes vctx search" "$(rewritten 'grep -rn main src')" ;; esac
expect "" "$(rewritten 'cat src/main.rs | wc -l')" "a pipeline is left alone"
expect "" "$(rewritten 'git status')" "a command that is not a read is left alone"
expect "decision:deny" "$(rewritten "cat $ssh_key")" "a refused read is refused, not rewritten"
expect allow "$(cred mcp__vctx__uses '{"name":"main"}')"                                  "vctx uses a name"
expect allow "$(cred mcp__vctx__impact '{"path":"src/main.rs"}')"                           "vctx impact of a source file"
expect allow "$(cred mcp__git__git_log "$(jq -nc --arg r "$cred_repo" '{repo_path:$r}')")"  "git_log in a repo"
# vscript is registered beside Bash, an addition (nixos-dotfiles#1072). Its `run` reaches a
# shell, so its script gets guard-bash's branch-deletion ban and this credential guard.
tb_reg+=(vscript)
expect true "$(jq -r '.permissions.allow | index("mcp__vscript__run") != null' "$cred_settings")" "settings.json allows mcp__vscript__run"
gb_m="$(jq -r '.hooks.PreToolUse[] | select(any(.hooks[]; .command | test("guard-bash"))) | .matcher' "$here/hooks.json")"
for t in Bash mcp__vscript__run; do
if [ -n "$gb_m" ] && printf '%s' "$t" | grep -Eqx "$gb_m"; then ok "hooks.json runs guard-bash for $t"; else bad "hooks.json runs guard-bash for $t" "matcher: ${gb_m:-<none>}"; fi
done
vs() { verdict guard-bash.sh "$(payload mcp__vscript__run "$(jq -nc --arg s "$1" '{script:$s}')")"; }
expect deny  "$(vs 'r = run "git branch -D feat/x"')"                  "vscript: run git branch -D is denied"
expect deny  "$(vs 'r = run "git push origin --delete feat/x"')"        "vscript: run git push --delete is denied"
expect deny  "$(vs "r = run \"git push origin :feat/x\"")"              "vscript: run git push :branch is denied"
expect allow "$(vs 'emit (git_log 5)')"                                 "vscript: an ordinary script is allowed"
expect allow "$(vs 'r = run "grep -rn x ."')"                           "vscript: Bash's routing rules do not apply"
expect allow "$(CLAUDE_ALLOW_NATIVE_TOOLS=1 vs 'r = run "ls"')"         "vscript: a plain run is allowed"
expect deny  "$(CLAUDE_ALLOW_NATIVE_TOOLS=1 vs 'r = run "git branch -d x"')" "vscript: the ban is not bypassable"
vs_m="$(jq -r '.hooks.PreToolUse[] | select(any(.hooks[]; .command | test("vctx hook pre-tool-use"))) | .matcher' "$cred_settings")"
if [ -n "$vs_m" ] && printf 'mcp__vscript__run' | grep -Eqx "$vs_m"; then ok "settings.json runs the credential guard for mcp__vscript__run"; else bad "settings.json runs the credential guard for mcp__vscript__run" "matcher: ${vs_m:-<none>}"; fi
expect deny  "$(cred mcp__vscript__run "$(jq -nc --arg s "emit (read \"$ssh_key\")" '{script:$s}')")" "vscript: read of ~/.ssh/id_ed25519 is refused"
expect deny  "$(cred mcp__vscript__run "$(jq -nc --arg s "r = run \"cat $gh_hosts\"" '{script:$s}')")" "vscript: run cat of ~/.config/gh is refused"
expect deny  "$(cred mcp__vscript__run '{"script":"emit (read \".env\")"}')"                         "vscript: read .env is refused"
expect allow "$(cred mcp__vscript__run '{"script":"emit (read \"src/main.rs\")"}')"                  "vscript: read a source file"

# settings.json wires the hook for every read path, and its Read(...) rules are exactly
# vctx's built-in policy (`vctx export read-rules`: ~/X -> Read(~/X), /X -> Read(//X),
# **/X -> Read(//**/X)). To add a location: add it to builtin_deny in nixos-dotfiles
# rust/tools/vctx/src/policy.vlt, then regenerate the rules here from `vctx export`.
cred_matcher="$(jq -r '.hooks.PreToolUse[] | select(any(.hooks[]; .command | test("vctx hook pre-tool-use"))) | .matcher' "$cred_settings")"
for t in Read Grep Glob Bash Monitor WebFetch mcp__vctx__read mcp__vctx__search mcp__lean-ctx__ctx_read mcp__lean-ctx__ctx_shell mcp__lean-ctx__ctx_execute \
mcp__roam-code__roam_file_info mcp__git__git_show mcp__fetch__fetch mcp__mcp-debugger__start_debugging; do
if [ -n "$cred_matcher" ] && printf '%s' "$t" | grep -Eqx "$cred_matcher"; then
    ok "settings.json runs the guard for $t"
else
    bad "settings.json runs the guard for $t" "matcher: ${cred_matcher:-<none>}"
fi
done
cred_want="$("$vctx_dir/vctx" export read-rules 2>/dev/null | sort)"
cred_have="$(jq -r '.permissions.deny[] | select(startswith("Read("))' "$cred_settings" | sort)"
if [ -n "$cred_want" ] && [ "$cred_want" = "$cred_have" ]; then
ok "settings.json Read(...) deny rules match vctx export read-rules ($(printf '%s\n' "$cred_want" | wc -l | tr -d ' ') rules)"
else
bad "settings.json Read(...) deny rules match vctx export read-rules" \
"$(diff <(printf '%s\n' "$cred_want") <(printf '%s\n' "$cred_have") | grep '^[<>]' | head -n 5 | tr '\n' ' ')"
fi
tb_deny+=(Edit Write MultiEdit NotebookRead)   # vedit takes over Read, Edit and Write
# Read is taken over by a PreToolUse hook, not a deny: a bare "Read" deny also refused the
# reads Claude Code makes for itself (the Artifact tool uploading a page's files), which no
# hook sees. The hook refuses only the model's own Read calls, and points at vedit.
read_hook="$(jq -r '[.hooks.PreToolUse[] | select(.matcher == "^Read$") | .hooks[].command] | first // ""' "$cred_settings")"
if [ -n "$read_hook" ]; then ok "settings.json has a PreToolUse hook on ^Read$"; else bad "settings.json has a PreToolUse hook on ^Read$" none; fi
read_err="$(printf '%s' '{"tool_name":"Read","tool_input":{"file_path":"README.md"}}' | bash -c "$read_hook" 2>&1 >/dev/null)"; read_rc=$?
expect 2 "$read_rc" "the Read hook refuses native Read (exit 2)"
if printf '%s' "$read_err" | grep -q 'mcp__vedit__read'; then ok "the Read hook points at mcp__vedit__read"; else bad "the Read hook points at mcp__vedit__read" "$read_err"; fi
read_matcher="$(jq -r '[.hooks.PreToolUse[] | select(.matcher == "^Read$") | .matcher] | first // ""' "$cred_settings")"
for t in NotebookRead mcp__vedit__read mcp__vctx__read; do
    if printf '%s' "$t" | grep -Eq "${read_matcher:-^Read$}"; then bad "the Read hook leaves $t alone" matched; else ok "the Read hook leaves $t alone"; fi
done
hits="$(grep -lE '^tools:.*[ ,]Read(,|$)' "$repo"/.claude/harness/plugins/id-workflow/agents/*.md 2>/dev/null || true)"
[ -z "$hits" ] && ok "no id-* agent lists the native Read" || bad "no id-* agent lists the native Read" "$(printf '%s' "$hits" | tr '\n' ' ')"
tb_reg+=(vedit)
for t in mcp__vedit__read mcp__vedit__edit mcp__vedit__write mcp__vedit__symbol; do
    if [ -n "$cred_matcher" ] && printf '%s' "$t" | grep -Eqx "$cred_matcher"; then ok "settings.json runs the guard for $t"; else bad "settings.json runs the guard for $t" "matcher: ${cred_matcher:-<none>}"; fi
done

# vedit takes over Read (nixos-dotfiles#1072), so the model's reads no longer meet the Read(...)
# rules. Parity: every one of those rules, made a concrete path, is refused for vedit by the
# hook, and the guard-side exceptions hold for it as they do for Read.
cred_paths="$(printf '%s\n' "$cred_have" | sed -E \
    -e 's/^Read\((.*)\)$/\1/' \
    -e "s#^~/#$cred_home/#" \
    -e "s#^//\*\*/#$cred_repo/sub/#" \
    -e 's#^//#/#' \
    -e 's#/\*\*$#/probe#' \
    -e 's#\*#x#g')"
cred_missed=""
cred_n=0
while IFS= read -r p; do
    [ -n "$p" ] || continue
    cred_n=$((cred_n + 1))
    pj="$(jq -nc --arg p "$p" '$p')"
    [ "$(cred mcp__vedit__read "{\"path\":$pj}")" = deny ] || cred_missed="$cred_missed read:$p"
    [ "$(cred mcp__vedit__write "{\"path\":$pj,\"text\":\"x\"}")" = deny ] || cred_missed="$cred_missed write:$p"
done <<< "$cred_paths"
[ "$cred_n" -gt 40 ] && [ -z "$cred_missed" ] && ok "vedit read and write are refused on every Read(...) rule's location ($cred_n)" \
    || bad "vedit read and write are refused on every Read(...) rule's location" "of $cred_n, missed:${cred_missed:- none (too few rules)}"
expect deny  "$(cred mcp__vedit__read '{"path":".env"}')"                    "vedit read .env (relative)"
expect deny  "$(cred mcp__vedit__read '{"path":"nothing/.env.local"}')"      "vedit read a missing .env.local"
expect deny  "$(cred mcp__vedit__read '{"path":"src/innocent.txt"}')"        "vedit read a symlink into ~/.ssh"
expect deny  "$(cred mcp__vedit__read '{"path":".env.sample"}')"             "vedit read a template-named symlink to .env"
expect deny  "$(cred mcp__vedit__read "{\"path\":\"src/../../cred-home/.ssh/id_ed25519\"}")" "vedit read ../ traversal"
expect deny  "$(cred mcp__vedit__write '{"path":".env","text":"X=1"}')"      "vedit write .env"
expect deny  "$(cred mcp__vedit__read '[1,2]')"                              "vedit: unparseable MCP input fails closed"
expect deny  "$(CRED_PATH=/nonexistent cred mcp__vedit__read '{"path":"src/main.rs"}')" "vedit: vctx missing from PATH fails closed"
expect allow "$(cred mcp__vedit__read '{"path":".env.example"}')"            "vedit read .env.example (template)"
expect allow "$(cred mcp__vedit__read '{"path":"src/main.rs"}')"             "vedit read a source file"
expect allow "$(cred mcp__vedit__edit '{"path":"src/main.rs","ops":[{"op":"replace","from":"1","first":"fn main() {}","text":"// see ~/.ssh/id_ed25519"}]}')" "vedit edit: text that names a credential path"
# vedit's own layer: it judges every path with vctx's policy itself (src/live.vlt `judged`).
vedit_bin="$(command -v vedit || true)"
if [ -n "$vedit_bin" ]; then
    vd() { (cd "$cred_repo" && env -u VCTX_POLICY -u VCTX_AUDIT -u XDG_CONFIG_HOME -u XDG_STATE_HOME HOME="$cred_home" \
        "$vedit_bin" "$@" </dev/null >/dev/null 2>&1); echo $?; }
        expect 2 "$(vd read "$ssh_key")"   "vedit itself refuses to read ~/.ssh/id_ed25519"
        expect 2 "$(vd read .env)"         "vedit itself refuses to read .env"
        expect 2 "$(vd read src/innocent.txt)" "vedit itself refuses a symlink into ~/.ssh"
        expect 2 "$(vd write .env.new2)"   "vedit itself refuses to write .env.*"
        expect 0 "$(vd read src/main.rs)"  "vedit itself reads a source file"
    else
        ok "vedit not installed here; its own policy layer is checked where it is"
    fi

    for gone in guard-credential-reads.sh credential-paths.txt unquoted.awk; do
        [ ! -e "$repo/.claude/hooks/$gone" ] && ok "retired: hooks/$gone (the hook and the list are vctx's)" || bad "retired: hooks/$gone" "still present"
    done

    # vweb takes over WebFetch (nixos-dotfiles#1072): the guard judges its URL as it did WebFetch's.
    tb_deny+=(WebFetch WebSearch)
    tb_reg+=(vweb)
    for t in mcp__vweb__fetch mcp__vweb__search; do
        if [ -n "$cred_matcher" ] && printf '%s' "$t" | grep -Eqx "$cred_matcher"; then ok "settings.json runs the guard for $t"; else bad "settings.json runs the guard for $t" "matcher: ${cred_matcher:-<none>}"; fi
    done
    for target in "$ssh_key" "$gh_hosts" "$lc_key"; do
        expect deny "$(cred mcp__vweb__fetch "$(jq -nc --arg u "file://$target" '{url:$u}')")" "vweb fetch file://~${target#"$cred_home"}"
    done
    expect deny  "$(cred mcp__vweb__fetch "$(jq -nc --arg u "file://$cred_repo/.env" '{url:$u}')")" "vweb fetch file:// .env"
    expect allow "$(cred mcp__vweb__fetch '{"url":"https://example.com/"}')"                        "vweb fetch https"
    expect allow "$(cred mcp__vweb__search '{"query":"rust serde"}')"                               "vweb search"
    expect 1 "$(grep -c 'mcp__vweb__fetch' "$repo/.claude/CLAUDE.md")" "CLAUDE.md routes the web to vweb"

    # vrun takes over Bash (nixos-dotfiles#1072). Parity: every PreToolUse hook on Bash runs on
    # mcp__vrun__run with the same verdicts, and vrun applies the Bash(...) rules and the credential
    # guard to each command itself.
    tb_deny+=(Bash)
    tb_reg+=(vrun)
    for t in run jobs wait output kill; do
        expect true "$(jq -r --arg t "mcp__vrun__$t" '.permissions.allow | index($t) != null' "$cred_settings")" "settings.json allows mcp__vrun__$t"
    done
    if [ -n "$cred_matcher" ] && printf 'mcp__vrun__run' | grep -Eqx "$cred_matcher"; then ok "settings.json runs the credential guard for mcp__vrun__run"; else bad "settings.json runs the credential guard for mcp__vrun__run" "matcher: ${cred_matcher:-<none>}"; fi
    vr_m="$(jq -r '.hooks.PreToolUse[] | select(any(.hooks[]; .command | test("vrun hook pre-tool-use"))) | .matcher' "$cred_settings")"
    for t in Bash mcp__vrun__run; do
        if [ -n "$vr_m" ] && printf '%s' "$t" | grep -Eqx "$vr_m"; then ok "settings.json runs vrun's hook for $t"; else bad "settings.json runs vrun's hook for $t" "matcher: ${vr_m:-<none>}"; fi
        if [ -n "$gb_m" ] && printf '%s' "$t" | grep -Eqx "$gb_m"; then ok "hooks.json runs guard-bash for $t"; else bad "hooks.json runs guard-bash for $t" "matcher: ${gb_m:-<none>}"; fi
    done
    # guard-bash: the same verdict for vrun's run as for Bash, row by row, in a devenv project too.
    dv_repo="$gate_fx/devenv-repo"
    mkdir -p "$dv_repo/bin"
    touch "$dv_repo/devenv.nix"
    printf '#!/bin/sh\nexec "$@"\n' >"$dv_repo/bin/with-devenv"
    chmod +x "$dv_repo/bin/with-devenv"
    head -c 70000 /dev/zero >"$dv_repo/big.bin"
    gb_as() { verdict guard-bash.sh "$(payload "$1" "$(jq -nc --arg c "$2" '{command:$c}')")"; }
    while IFS='|' read -r want c; do
        [ -n "$c" ] || continue
        b="$(cd "$dv_repo" && CLAUDE_PROJECT_DIR="$dv_repo" gb_as Bash "$c")"
        v="$(cd "$dv_repo" && CLAUDE_PROJECT_DIR="$dv_repo" gb_as mcp__vrun__run "$c")"
        expect "$want" "$v" "vrun run: $c -> $want"
        expect "$b" "$v" "vrun run gets Bash's verdict: $c"
    done <<'ROWS'
deny|git branch -D feat/x
deny|git push origin --delete feat/x
deny|git push origin :feat/x
deny|grep -rn token .
deny|find . -name x
deny|cat big.bin
deny|cargo test
allow|bin/with-devenv cargo test
allow|git status
allow|head -5 big.bin
ROWS
    expect deny  "$(CLAUDE_ALLOW_NATIVE_TOOLS=1 gb_as mcp__vrun__run 'git branch -d x')" "vrun run: the branch-deletion ban is not bypassable"
    expect allow "$(CLAUDE_ALLOW_NATIVE_TOOLS=1 gb_as mcp__vrun__run 'grep -rn token .')" "vrun run: the routing hatch works as for Bash"
    expect allow "$(gb_as mcp__vrun__run '')" "vrun run: an empty command is left to vrun"
    # The credential guard on vrun's run, as on Bash's command.
    for target in "$ssh_key" "$gh_hosts" "$lc_key"; do
        short="~${target#"$cred_home"}"
        expect deny "$(cred mcp__vrun__run "$(jq -nc --arg c "cat $target" '{command:$c}')")"       "vrun run cat $short"
        expect deny "$(cred mcp__vrun__run "$(jq -nc --arg c "sed -n 1p $target" '{command:$c}')")" "vrun run sed $short"
        expect deny "$(cred mcp__vrun__run "$(jq -nc --arg c "grep -h . '$target' | head" '{command:$c}')")" "vrun run grep (quoted path) $short"
        expect deny "$(cred mcp__vrun__run "$(jq -nc --arg c "python3 -c \"print(open('$target').read())\"" '{command:$c}')")" "vrun run python open() $short"
    done
    expect deny  "$(cred mcp__vrun__run '{"command":"cat .env"}')"         "vrun run cat .env"
    expect deny  "$(CRED_PATH=/nonexistent cred mcp__vrun__run '{"command":"ls"}')" "vrun run: vctx missing from PATH fails closed"
    expect allow "$(cred mcp__vrun__run '{"command":"cat src/main.rs"}')"  "vrun run cat a source file"
    # vrun's own layer: the Bash(...) rules of every settings file, the guard, the mode the hook left,
    # and an ask put to the user through MCP elicitation. VRUN names a binary, else the one on PATH.
    vrun_bin="${VRUN:-$(command -v vrun || true)}"
    if [ -n "$vrun_bin" ] && "$vrun_bin" --help 2>/dev/null | grep -q 'vrun mcp'; then
        mkdir -p "$cred_home/.claude" "$cred_repo/.claude"
        echo '{"permissions":{"deny":["Bash"]}}' >"$cred_home/.claude/settings.json"
        echo '{"permissions":{"allow":["Bash(echo *)"],"ask":["Bash(rm *)"],"deny":["Bash(git push *)"]}}' >"$cred_repo/.claude/settings.local.json"
        vr_env() { env -u VCTX_POLICY -u VCTX_AUDIT -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u CLAUDE_CONFIG_DIR \
            HOME="$cred_home" PATH="$vctx_dir:$PATH" CLAUDE_PROJECT_DIR="$cred_repo" VRUN_NO_CAGE=1 "$@"; }
        vr_call() { jq -nc --argjson id "$1" --arg c "$2" --arg u "${3:-}" \
            '{jsonrpc:"2.0",id:$id,method:"tools/call",params:({name:"run",arguments:{command:$c}} + (if $u == "" then {} else {_meta:{"claudecode/toolUseId":$u}} end))}'; }
            vr_tid="toolu_testhooks_$$"
            expect "" "$(payload mcp__vrun__run '{"command":"zz-vrun-nothing"}' | jq -c --arg u "$vr_tid" '. + {tool_use_id:$u, permission_mode:"bypassPermissions"}' | vr_env "$vrun_bin" hook pre-tool-use)" "vrun hook on mcp__vrun__run changes nothing"
            vr_out="$( { echo '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}'
        vr_call 2 "cat $ssh_key"; vr_call 3 "git push origin main"; vr_call 4 "rm x"; vr_call 5 "echo vrun-ok"
        vr_call 6 "cat .env"; vr_call 7 "zz-vrun-nothing"; vr_call 8 "zz-vrun-nothing" "$vr_tid"; } \
        | (cd "$cred_repo" && VRUN_PERMISSION_MODE=default vr_env "$vrun_bin" mcp 2>/dev/null))"
            vr_text() { printf '%s\n' "$vr_out" | jq -r --argjson id "$1" 'select(.id == $id) | .result.content[0].text'; }
    case "$(vr_text 2)" in refused:*) ok "vrun itself refuses cat ~/.ssh/id_ed25519" ;; *) bad "vrun itself refuses cat ~/.ssh/id_ed25519" "$(vr_text 2)" ;; esac
case "$(vr_text 3)" in "refused: denied by Bash(git push *)"*) ok "vrun applies a deny rule" ;; *) bad "vrun applies a deny rule" "$(vr_text 3)" ;; esac
case "$(vr_text 4)" in *"needs the user's approval"*"cannot prompt"*) ok "vrun refuses an ask where the client cannot prompt" ;; *) bad "vrun refuses an ask where the client cannot prompt" "$(vr_text 4)" ;; esac
case "$(vr_text 5)" in refused:*|"") bad "vrun runs an allowed command; a whole-tool Bash deny is the switch" "$(vr_text 5)" ;; *) ok "vrun runs an allowed command; a whole-tool Bash deny is the switch" ;; esac
case "$(vr_text 6)" in refused:*) ok "vrun itself refuses cat .env" ;; *) bad "vrun itself refuses cat .env" "$(vr_text 6)" ;; esac
case "$(vr_text 7)" in *"no allow rule matches it; mode default"*) ok "vrun: an unlisted command in default mode is an ask" ;; *) bad "vrun: an unlisted command in default mode is an ask" "$(vr_text 7)" ;; esac
case "$(vr_text 8)" in refused:*) bad "vrun takes the mode the hook left for the call (bypassPermissions)" "$(vr_text 8)" ;; *) ok "vrun takes the mode the hook left for the call (bypassPermissions)" ;; esac
# An ask through elicitation: the form goes out, the user's "decline" comes back as the refusal.
coproc VR { cd "$cred_repo" && VRUN_PERMISSION_MODE=default vr_env "$vrun_bin" mcp 2>/dev/null; }
echo '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{"elicitation":{}}}}' >&"${VR[1]}"
read -r -t 20 _hello <&"${VR[0]}"
vr_call 9 "rm x" >&"${VR[1]}"
vr_ask=""; read -r -t 20 vr_ask <&"${VR[0]}"
expect elicitation/create "$(printf '%s' "$vr_ask" | jq -r '.method')" "vrun puts an ask to the user as an elicitation"
jq -nc --argjson id "$(printf '%s' "$vr_ask" | jq '.id')" '{jsonrpc:"2.0",id:$id,result:{action:"decline"}}' >&"${VR[1]}"
vr_no=""; read -r -t 20 vr_no <&"${VR[0]}"
case "$(printf '%s' "$vr_no" | jq -r '.result.content[0].text')" in *"Not run: the user declined it.") ok "vrun refuses what the user declined" ;; *) bad "vrun refuses what the user declined" "$vr_no" ;; esac
eval "exec ${VR[1]}>&-"
wait "$VR_PID" 2>/dev/null
rm -f "$cred_home/.claude/settings.json" "$cred_repo/.claude/settings.local.json"
else
ok "vrun not installed here; its own layer is checked where it is"
fi
expect 0 "$(grep -c 'Native Bash' "$repo/.claude/CLAUDE.md")" "CLAUDE.md routes the shell to vrun, not native Bash"
expect 1 "$(grep -c 'mcp__vrun__run' "$repo/.claude/CLAUDE.md")" "CLAUDE.md names vrun's run"

echo
echo "agent toolbelt — wired additively (nixos-dotfiles#1072)"
tb_settings="$repo/.claude/settings.json"
tb_mcp="$repo/.claude/mcp.json"
# vcheck's PostToolUse hook reports new diagnostics after every kind of edit (#1064).
tb_matcher="$(jq -r '.hooks.PostToolUse[] | select(any(.hooks[]; .command | test("vcheck hook post-tool-use"))) | .matcher' "$tb_settings")"
for t in Edit Write MultiEdit mcp__vedit__edit; do
if [ -n "$tb_matcher" ] && printf '%s' "$t" | grep -Eqx "$tb_matcher"; then
ok "settings.json runs vcheck after $t"
else
bad "settings.json runs vcheck after $t" "matcher: ${tb_matcher:-<none>}"
fi
done
for t in Read Bash; do
if [ -n "$tb_matcher" ] && printf '%s' "$t" | grep -Eqx "$tb_matcher"; then
bad "vcheck does not run after $t" "matcher: $tb_matcher"
else
ok "vcheck does not run after $t"
fi
done
# A built-in is denied only by its take-over: tb_deny and tb_reg (top of file) are filled where
# each take-over is tested; every other built-in stays on, every other server waits.
for t in Read Edit Write MultiEdit NotebookRead Bash WebFetch WebSearch; do
if printf '%s\n' "${tb_deny[@]}" | grep -qx "$t"; then
expect 1 "$(jq --arg t "$t" '[.permissions.deny[] | select(. == $t)] | length' "$tb_settings")" "the built-in $t is denied (taken over)"
else
expect 0 "$(jq --arg t "$t" '[.permissions.deny[] | select(. == $t)] | length' "$tb_settings")" "the built-in $t is not denied"
fi
done
for s in vdocs vdap vmem vedit vscript vweb vrun; do
if printf '%s\n' "${tb_reg[@]}" | grep -qx "$s"; then
expect "$s mcp" "$(jq -r --arg s "$s" '.mcpServers[$s] | "\(.command) \(.args | join(" "))"' "$tb_mcp")" "mcp.json registers $s"
else
expect false "$(jq -r --arg s "$s" '.mcpServers | has($s) | tostring' "$tb_mcp")" "mcp.json does not register $s yet"
fi
done
# A taken-over built-in is named by no id-* agent's tools: list.
for t in "${tb_deny[@]}"; do
hits="$(grep -lE "^tools:.*[ ,]$t(,|$)" "$repo"/.claude/harness/plugins/id-workflow/agents/*.md 2>/dev/null || true)"
[ -z "$hits" ] && ok "no id-* agent lists the denied $t" || bad "no id-* agent lists the denied $t" "$(printf '%s' "$hits" | tr '\n' ' ')"
done
# Every allowed mcp__<server>__ tool of the toolbelt names a registered server.
tb_unknown="$(jq -r --slurpfile m "$tb_mcp" '.permissions.allow[] | select(test("^mcp__v(docs|dap|mem|edit|script|web|run)__")) | select((split("__")[1]) as $s | $m[0].mcpServers | has($s) | not)' "$tb_settings")"
[ -z "$tb_unknown" ] && ok "every allowed toolbelt MCP tool names a registered server" \
|| bad "every allowed toolbelt MCP tool names a registered server" "$(printf '%s' "$tb_unknown" | tr '\n' ' ')"

# Rust crate docs go to vdocs, every other library's to context7 (nixos-dotfiles#1072).
if grep -qE 'Rust crates go to vdocs' "$repo/.claude/CLAUDE.md" && grep -q 'context7' "$repo/.claude/CLAUDE.md"; then
ok "CLAUDE.md routes Rust crate docs to vdocs and the rest to context7"
else
bad "CLAUDE.md routes Rust crate docs to vdocs and the rest to context7" "$(grep -n 'context7\|vdocs' "$repo/.claude/CLAUDE.md")"
fi

echo
echo "sandbox profile — opt-in, never the default (claude-setup #6)"
sb_profile="$repo/.claude/sandbox/strict.json"
sb_settings="$repo/.claude/settings.json"
if jq -e . "$sb_profile" >/dev/null 2>&1; then ok "sandbox/strict.json parses"; else bad "sandbox/strict.json parses" "malformed or missing"; fi
expect false "$(jq -r '(.sandbox.enabled // false) | tostring' "$sb_settings")" "the default settings.json does not enable the sandbox"
expect true  "$(jq -r '.sandbox.enabled == true and .sandbox.failIfUnavailable == true and .sandbox.allowUnsandboxedCommands == false' "$sb_profile")" \
"profile: enabled, fail if unavailable, no unsandboxed retry"
expect true  "$(jq -r '.sandbox.network.strictAllowlist == true' "$sb_profile")" "profile: hosts off the allowlist are denied, not prompted"
expect strict "$(jq -r '.env.CLAUDE_SANDBOX_PROFILE // empty' "$sb_profile")" "profile: exports CLAUDE_SANDBOX_PROFILE"
for t in mcp__mcp-debugger__start_debugging; do
expect true "$(jq -r --arg t "$t" '.permissions.deny | index($t) != null' "$sb_profile")" "profile denies $t (it would run outside the sandbox)"
done
# Every literal home or absolute credential location of vctx's policy is unreadable inside
# the sandbox too (`vctx export sandbox`).
sb_want="$("$vctx_dir/vctx" export sandbox 2>/dev/null)"
sb_missing="$(printf '%s' "${sb_want:-[]}" | jq -r --slurpfile prof "$sb_profile" \
    '.[] | .path as $p | select(($prof[0].sandbox.credentials.files | any(.path == $p and .mode == "deny")) | not) | $p')"
[ -n "$sb_want" ] && [ -z "$sb_missing" ] && ok "profile: credentials.files denies every location of vctx export sandbox" \
|| bad "profile: credentials.files denies every location of vctx export sandbox" "missing: $(printf '%s' "${sb_missing:-<no vctx>}" | tr '\n' ' ')"

# vrun's Bash rewrite (`<cmd> 2>&1 | vrun filter KIND`) defeats excludedCommands, so the profile turns it off.
expect 1 "$(jq -r '.env.VRUN_DISABLED // empty' "$sb_profile")" "profile: VRUN_DISABLED=1 turns vrun's rewrite off"
if grep -q '^export VRUN_DISABLED=1$' "$repo/.claude/bin/claude-sandboxed"; then
ok "claude-sandboxed exports VRUN_DISABLED=1 before claude starts (hooks inherit it)"
else
bad "claude-sandboxed exports VRUN_DISABLED=1 before claude starts" "missing"
fi
vrun_bin="$(command -v vrun || true)"
if [ -n "$vrun_bin" ]; then
push='{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"git push origin main"}}'
expect "" "$(printf '%s' "$push" | VRUN_DISABLED=1 "$vrun_bin" hook pre-tool-use 2>/dev/null | jq -r '.hookSpecificOutput.updatedInput.command // empty')" \
"vrun: with VRUN_DISABLED=1, git push is not rewritten"
else
ok "vrun not installed here; its rewrite behaviour is checked where it is"
fi

# ---- vctx take-over (Industrial/nixos-dotfiles#355) ------------------------------
# vctx serves reads, searches and listings: its four tools are declared, pre-approved and
# in every id-* agent. The way back is reverting the commit that added this block.
st="$repo/.claude/settings.json"
for t in read search tree glob; do
if jq -e --arg t "mcp__vctx__$t" '.permissions.allow | index($t)' "$st" >/dev/null; then
ok "settings.json pre-approves mcp__vctx__$t"
else
bad "settings.json pre-approves mcp__vctx__$t" "missing from permissions.allow"
fi
done
# ---- lean-ctx is retired (Industrial/nixos-dotfiles#662) ----------------------------
# Denied as a whole server, never started from any project's .mcp.json (every start of it writes
# its hooks back into settings.json), wired in no hook, named by no rule or agent.
if jq -e '(.permissions.deny | index("mcp__lean-ctx")) and (.disabledMcpjsonServers | index("lean-ctx"))
          and ([.permissions.allow[] | select(test("lean-ctx"))] | length == 0)' "$st" >/dev/null; then
ok "settings.json denies lean-ctx, never starts it and allows none of it"
else
bad "settings.json denies lean-ctx, never starts it and allows none of it" "check deny, allow, disabledMcpjsonServers"
fi
if jq -e '.mcpServers | has("lean-ctx") | not' "$repo/.claude/mcp.json" >/dev/null; then ok "mcp.json no longer declares lean-ctx"; else bad "mcp.json no longer declares lean-ctx" "still declared"; fi
lc_left="$( { jq -r '.. | .command? // empty' "$st" "$here/hooks.json"; cat "$repo/.claude/CLAUDE.md" "$repo"/.claude/harness/plugins/id-workflow/agents/*.md; ls "$repo/.claude/hooks" 2>/dev/null; } | grep -E 'lean-ctx|(^|[^v])ctx_' || true)"
if [ -z "$lc_left" ]; then ok "no hook, rule or agent names lean-ctx"; else bad "no hook, rule or agent names lean-ctx" "$lc_left"; fi
expect 1 "$(jq '[.hooks.PreToolUse[].hooks[].command | select(test("vctx hook pre-tool-use --rewrite"))] | length' "$st")" "the credential hook also rewrites plain Bash reads into vctx"
expect 1 "$(jq '[.hooks.PreToolUse[].hooks[].command | select(test("vrun hook pre-tool-use"))] | length' "$st")" "vrun's hook compresses build, test and git output"
if [ "$(jq -r '.mcpServers.vctx | "\(.command) \(.args | join(" "))"' "$repo/.claude/mcp.json")" = "vctx mcp" ]; then
ok "mcp.json declares vctx (vctx mcp)"
else
bad "mcp.json declares vctx (vctx mcp)" "$(jq -c '.mcpServers.vctx' "$repo/.claude/mcp.json")"
fi

# ---- vctx code index takes over from roam-code (Industrial/nixos-dotfiles#661) ----------
# The index tools are pre-approved and in the id-* agents; roam-code is denied as a whole
# server, allowed nowhere, listed by no agent, not declared in mcp.json and routed to by no
# rule. The way back is reverting the commit that added this block.
for t in index symbols uses deps impact; do
if jq -e --arg t "mcp__vctx__$t" '.permissions.allow | index($t)' "$st" >/dev/null; then
ok "settings.json pre-approves mcp__vctx__$t"
else
bad "settings.json pre-approves mcp__vctx__$t" "missing from permissions.allow"
fi
done
if jq -e '(.permissions.deny | index("mcp__roam-code")) and ([.permissions.allow[] | select(startswith("mcp__roam-code"))] | length == 0)' "$st" >/dev/null; then
ok "settings.json denies roam-code and allows none of it"
else
bad "settings.json denies roam-code and allows none of it" "$(jq -c '[.permissions.allow[], .permissions.deny[] | select(startswith("mcp__roam"))]' "$st")"
fi
if jq -e '.mcpServers | has("roam-code") | not' "$repo/.claude/mcp.json" >/dev/null; then
ok "mcp.json no longer declares roam-code"
else
bad "mcp.json no longer declares roam-code" "still declared"
fi
agents="$repo/.claude/harness/plugins/id-workflow/agents"
if grep -l "roam" "$agents"/*.md >/dev/null 2>&1; then
bad "no id-* agent names roam" "$(grep -l "roam" "$agents"/*.md | tr '\n' ' ')"
else
ok "no id-* agent names roam"
fi
for a in "$agents"/id-*.md; do
if grep -q '^tools:.*mcp__vctx__uses' "$a" && grep -q '^tools:.*mcp__vctx__impact' "$a"; then
ok "$(basename "$a") has vctx uses and impact"
else
bad "$(basename "$a") has vctx uses and impact" "$(grep '^tools:' "$a")"
fi
done
if grep -q "mcp__vctx__uses" "$repo/.claude/CLAUDE.md" && ! grep -q "roam_" "$repo/.claude/CLAUDE.md"; then
ok "CLAUDE.md routes code questions to vctx, not roam"
else
bad "CLAUDE.md routes code questions to vctx, not roam" "mcp__vctx__uses is missing, or roam remains"
fi
# vedit take-over: files are read and changed with vedit, and no text routes to the denied tools.
if grep -q "mcp__vedit__read" "$repo/.claude/CLAUDE.md" && grep -q "mcp__vedit__edit" "$repo/.claude/CLAUDE.md" \
&& ! grep -rqiE "native (Read|Edit|Write)\b[^.]*(for|before|on the|with)|\*\*Change\*\*: native" "$repo/.claude/CLAUDE.md" "$repo"/.claude/skills "$repo"/.claude/harness/plugins/id-workflow/agents; then
ok "CLAUDE.md, skills and agents route files to vedit, not native Read/Edit/Write"
else
bad "CLAUDE.md, skills and agents route files to vedit, not native Read/Edit/Write" \
"$(grep -rniE "native (Read|Edit|Write)\b[^.]*(for|before|on the|with)|\*\*Change\*\*: native" "$repo/.claude/CLAUDE.md" "$repo"/.claude/skills "$repo"/.claude/harness/plugins/id-workflow/agents | head -n 3)"
fi
# Every session loads it: keep it short.
if [ "$(wc -c <"$repo/.claude/CLAUDE.md")" -le 3000 ]; then ok "CLAUDE.md stays under 3000 bytes"; else bad "CLAUDE.md stays under 3000 bytes" "$(wc -c <"$repo/.claude/CLAUDE.md")"; fi
# An unconditional "allow" would approve every Bash command in every permission mode.
expect "" "$(jq -nc '{hook_event_name:"PreToolUse",tool_name:"Bash",tool_input:{command:"touch x"}}' | bash "$here/guard-bash.sh")" "guard-bash takes no decision on an ordinary command"
echo

echo "ID playbooks: one text per mode, no dead references (#947)"
sk="$repo/.claude/skills"
for c in "$repo"/.claude/commands/*.md; do
n="$(basename "$c" .md)"
if [ -e "$sk/$n/SKILL.md" ]; then bad "command $n is shadowed by a skill" "$c"; else ok "command $n is not shadowed by a skill"; fi
done
for m in orient research plan execute review ship; do
if [ -s "$sk/id-$m/SKILL.md" ]; then ok "id-$m has a playbook"; else bad "id-$m has a playbook" missing; fi
done
for a in $(grep -rhoE 'id-workflow:id-[a-z-]+[a-z]' "$sk"/id*/SKILL.md | sort -u); do
if [ -f "$repo/.claude/harness/plugins/id-workflow/agents/${a#*:}.md" ]; then ok "agent $a exists"; else bad "agent $a exists" missing; fi
done
for r in $(grep -rhoE '~/\.claude/[A-Za-z0-9_./-]+\.(sh|md)' "$sk"/id*/SKILL.md "$repo"/.claude/harness/plugins/id-workflow/agents | sort -u); do
if [ -e "$repo/${r#\~/}" ]; then ok "$r exists"; else bad "$r exists" missing; fi
done
if grep -rnE 'maestro intake|commands/id-|id-workflow/PROTOCOL|ctx_(read|shell|patch)' "$sk"/id/SKILL.md "$sk"/id-*/SKILL.md >/dev/null; then
bad "the ID playbooks name no retired tool or file" "$(grep -rnE 'maestro intake|commands/id-|id-workflow/PROTOCOL|ctx_(read|shell|patch)' "$sk"/id/SKILL.md "$sk"/id-*/SKILL.md)"
else
ok "the ID playbooks name no retired tool or file"
fi

printf 'passed %d, failed %d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
