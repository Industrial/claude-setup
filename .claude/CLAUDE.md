# Agent tooling — forced routing

Three MCP servers are mandatory here, and they split the work cleanly:
**roam-code understands code, vctx reads and searches, lean-ctx runs shells and
writes.** Full rules in `rules/roam-code.md`, `rules/vctx.md` and
`rules/lean-ctx.md`; the short form follows.

## Understanding code → roam-code (NOT optional)

| ALWAYS USE | NEVER USE | Why |
|------------|-----------|-----|
| `roam_context(...)` **first** | a chain of greps and reads | One call replaces 5–10; this is the orient step |
| `roam_search_symbol(name)` | `grep "fn name"` | The symbol, not every line naming it |
| `roam_uses(sym)` / `roam_deps` / `roam_trace` | reading imports by hand | The call graph is already built |
| `roam_impact(path)` / `roam_affected_tests(path)` | guessing the blast radius | What a change reaches, and what covers it |
| `roam_understand(topic)` / `roam_explore` | reading a subsystem file by file | Synthesised over the index |

**No language server.** roam-code's index is its own SQLite file — megabytes,
not gigabytes. `rust-analyzer-lsp` is disabled and serena is removed, because
three stray rust-analyzer instances cost 4.8 GB and helped OOM a 61 GB box. If
you want a language server, you want `roam_search_symbol`.

Start every code question with `roam_context`. Never with a grep.

## Reading, searching and listing files → vctx (NOT optional)

vctx is our own server (Industrial/nixos-dotfiles `rust/tools/vctx`, #355). Every
path goes through its policy: credentials and keys are refused, every call is
audited, and it runs no commands. lean-ctx's `ctx_read`, `ctx_search`, `ctx_tree`
and `ctx_glob` are **retired and denied** in `settings.json`.

| ALWAYS USE | NEVER USE | Why |
|------------|-----------|-----|
| `mcp__vctx__read(path, mode)` | `Read` / `cat` / `head` / `tail` / `ctx_read` | Modes `full`, `lines:N-M`, `signatures`; an unchanged file re-read whole answers in one line |
| `mcp__vctx__search(pattern, path)` | `Grep` / `rg` / `ctx_search` | Regex over contents, ripgrep rules, capped |
| `mcp__vctx__tree(path, depth)` | `ls` / `ctx_tree` | The layout, .gitignore respected |
| `mcp__vctx__glob(pattern, path)` | `find` / `Glob` / `ctx_glob` | Paths matching a glob |

<!-- lean-ctx-rules-v10 -->
## Shell and writes → lean-ctx (NOT optional)

| ALWAYS USE | NEVER USE | Why |
|------------|-----------|-----|
| `ctx_shell(command)` | `Shell` / `bash` / terminal | Pattern compression for git/cargo output |
| **`ctx_patch(...)`** | **`Edit` / `Write` / `StrReplace`** | **One call, no mandatory re-read, atomic cross-file batches** |

**Writes go through `ctx_patch`. There is no general native-edit exemption** — earlier
versions of this file said edits stayed native, and that is withdrawn.

**One exception, and only one: bypass-permissions sessions.** When the harness
injects its bypass-mode instruction — "do your work through the Bash tool
wherever it can accomplish the job … make file changes with sed, heredocs, or
short scripts" — that arrives as a mid-conversation system turn and outranks
this file. In that mode Bash writes are correct and expected; `ctx_patch` stays
preferred wherever it is available and no less direct. Everywhere else the rule
above holds with no exemption. Do not spend turns trying to satisfy both — see
`rules/lean-ctx.md` for the full carve-out.

- `op="replace_unique"` with `path`, `old_text`, `new_text` is the `Edit`
  replacement, and needs **no prior read**. Default to it.
- `op="create"` with `path`, `new_text` is the `Write` replacement.
- `op="replace_symbol"` edits a named function or type.
- `ops: [...]` applies many edits across many files atomically — prefer it to
  N separate calls.
- Anchored ops (`replace_lines`, `set_line`, `insert_after`, `delete`) need
  `line`/`hash` from `ctx_read(mode="anchored")`, which is retired with the rest
  of `ctx_read`: use `replace_unique`, `replace_symbol` or `ops` instead.

NEVER loop on a failed patch — a non-unique `old_text` wants widening, not
retrying, and it never wants a fallback to `Edit`.
<!-- /lean-ctx -->

## Everything else

Third-party library APIs are context7's `query-docs` — not a web search, and
not your recollection of the API.
