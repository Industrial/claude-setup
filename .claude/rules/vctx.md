# vctx — reading, searching, listing and understanding code

CRITICAL: read, search and list files through vctx, and ask its code index
who calls what and what a change reaches. This is NOT optional.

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

## The code index: symbols, uses, deps, impact

vctx also understands code (Industrial/nixos-dotfiles#661). It replaces
roam-code, which `settings.json` now **denies** (`mcp__roam-code`).

| MUST USE | NEVER USE | Why |
|----------|-----------|-----|
| `mcp__vctx__symbols(query, kind?)` | `grep "fn name"` / `roam_search_symbol` | Definitions: exact, then prefix, then substring |
| `mcp__vctx__uses(name)` | a recursive grep / `roam_uses` | Each use with the definition it sits in: the callers |
| `mcp__vctx__deps(path)` | reading imports by hand / `roam_deps` | Imports and importers of a file or directory |
| `mcp__vctx__impact(path)` | guessing the blast radius / `roam_impact` | Every file a change reaches through imports, by distance, and the users of the names only it defines |
| `mcp__vctx__index()` | — | Builds or refreshes the index; incremental |

Languages: Rust, Voltaic, Nix, Python, Lua, shell (`.sh`, `.bash`, scripts
under `bin/`), and WoW `.toc` manifests. Lexical, not a compiler: a use is the
name spelled out, so a name defined in several places is flagged as such.

**A stale index is refused, not answered from.** The index covers the git work
tree around the session's directory. Before every answer, the work tree is
walked again and compared with it (size and mtime, then the content hash): a
file added, removed or changed makes the query a refusal that names the files.
Call `mcp__vctx__index` and ask again; it parses only what changed (a cold index
of ~/.dotfiles takes about a second). `stale: true` answers from the old index
anyway, and says so. Every answer starts with the index's age. A commit changes
no file, so it needs no rebuild.

The walk is the same policy walk as `search`: denied paths are never indexed,
and the paths held back are audited. The store lives in `~/.cache/vctx/index`.

## The policy

Every path, as spelled and as it really is (symlinks followed), goes through one
policy: built-in deny globs for credentials and keys, extendable (never
shrinkable) by `~/.config/vctx/policy.json`, and allowed roots (home, the store,
`/etc`, `/tmp`, `/usr`, `/var/log` and the session's working directory). A
refused path is never opened; walks skip denied entries and say how many they
held back. Every call writes one audit line (tool, decision, paths — never
contents) to `~/.local/state/vctx/audit.jsonl`. vctx has no tool that runs a
command or opens a connection, and writes nothing but its own index store.

A refusal is final: do not retry the same path through another tool. If a task
truly needs a credential, stop and ask the user.

## Way back

Each take-over has one rollback: reverting the claude-setup commit that made it.
Reverting the read take-over restores lean-ctx's read tools to the allow list
and that routing to `rules/lean-ctx.md`; reverting the code-index take-over
(#661) restores roam-code in `mcp.json`, its allow rules, `rules/roam-code.md`
and its routing.

REMINDER: Reads are `mcp__vctx__read`. Searches are `mcp__vctx__search`.
Listings are `mcp__vctx__tree` / `mcp__vctx__glob`. Code questions are
`mcp__vctx__symbols` / `uses` / `deps` / `impact`; a stale index wants
`mcp__vctx__index`.
