# vctx — reading, searching and listing files

CRITICAL: read, search and list files through vctx. This is NOT optional.

vctx is our own MCP server (Industrial/nixos-dotfiles `rust/tools/vctx`, issue
#355), Voltaic + id_effect, installed on every host with `profiles.ai` by
`features/ai/vctx`. It replaces lean-ctx's `ctx_read`, `ctx_search`, `ctx_tree`
and `ctx_glob`, which `settings.json` now **denies**.

## Tool mapping

| MUST USE | NEVER USE | Why |
|----------|-----------|-----|
| `mcp__vctx__read(path, mode)` | `Read` / `cat` / `head` / `tail` / `ctx_read` | Policy-checked, audited, capped |
| `mcp__vctx__search(pattern, path)` | `Grep` / `rg` / `ctx_search` | Regex over contents, ripgrep rules |
| `mcp__vctx__tree(path, depth)` | `ls` / `ctx_tree` | The layout, .gitignore respected |
| `mcp__vctx__glob(pattern, path)` | `find -name` / `Glob` / `ctx_glob` | Paths matching a glob |

## read modes

- `full` (default) — the whole text, cut at 2000 lines / 96 KiB with a note naming
  the next range. A file read whole earlier in the session and unchanged since
  answers in one line; pass `fresh: true` to get the text again (after a
  compaction, for instance).
- `lines:N-M` — a numbered range (`lines:N` one line, `lines:N-` to the end).
- `signatures` — a numbered outline of the declarations (Rust, Voltaic, Nix,
  Python, TS/JS, Go, Lua, shell, nushell, Elixir, Gleam, Markdown, TOML, YAML);
  follow it with `lines:N-M`.

Text comes back exactly as it is on disk, so it can be quoted in a `ctx_patch`
`replace_unique`.

## search, tree, glob

- `search`: `pattern` (Rust regex), `path` (default: the working directory),
  `include` (a glob; without `/` it matches the file name), `max_results`
  (default 100), `ignore_case`, `fixed_strings`, `hidden`.
- `tree`: `path`, `depth` (default 3), `hidden`.
- `glob`: `pattern` (`*.rs` matches names anywhere, `src/**/*.rs` paths), `path`,
  `hidden`.

## The policy

Every path, as spelled and as it really is (symlinks followed), goes through one
policy: built-in deny globs for credentials and keys, extendable (never
shrinkable) by `~/.config/vctx/policy.json`, and allowed roots (home, the store,
`/etc`, `/tmp`, `/usr`, `/var/log` and the session's working directory). A
refused path is never opened; walks skip denied entries and say how many they
held back. Every call writes one audit line (tool, decision, paths — never
contents) to `~/.local/state/vctx/audit.jsonl`. vctx has no tool that runs a
command, writes a file or opens a connection.

A refusal is final: do not retry the same path through another tool. If a task
truly needs a credential, stop and ask the user.

## Way back

The single rollback is reverting the claude-setup commit that made vctx the
default: it restores lean-ctx's read tools to the allow list and this routing to
`rules/lean-ctx.md`.

REMINDER: Reads are `mcp__vctx__read`. Searches are `mcp__vctx__search`.
Listings are `mcp__vctx__tree` / `mcp__vctx__glob`.
