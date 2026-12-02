# lean-ctx — Context Engineering Layer
<!-- lean-ctx-rules-v10 -->

CRITICAL: ALWAYS use lean-ctx tools instead of native equivalents for shell
commands **and for writes**. This is NOT optional.

**Reads, searches and listings are no longer lean-ctx's.** `ctx_read`,
`ctx_search`, `ctx_tree` and `ctx_glob` are retired and denied in `settings.json`;
those operations go through vctx (`rules/vctx.md`, Industrial/nixos-dotfiles#355).

## Tool Mapping

| MUST USE | NEVER USE | Why |
|----------|-----------|-----|
| `ctx_shell(command)` | `Shell` / `bash` / terminal | Pattern compression for git/npm/cargo output |
| **`ctx_patch(...)`** | **`Edit` / `Write` / `StrReplace` / `NotebookEdit`** | **One call, no mandatory re-read, cross-file batches** |
| `mcp__vctx__read` / `search` / `tree` / `glob` | `ctx_read` / `ctx_search` / `ctx_tree` / `ctx_glob` (denied) | See `rules/vctx.md` |

## Writes go through ctx_patch

**There is no general native-edit exemption.** Earlier versions of this rule said reads
were lean-ctx's and edits stayed native. That is withdrawn: `ctx_patch` is the
write path for every file change.

### The one exception: bypass-permissions mode

The harness injects this into bypass-permissions sessions, mid-conversation:

> Do your work through the Bash tool wherever it can accomplish the job: read
> files with cat, head, or sed -n, search with grep and find, and make file
> changes with sed, heredocs, or short scripts, rather than using the dedicated
> Read, Edit, or Write tools.

That is in direct opposition to the paragraph above, and it **wins**: a system
turn delivered during the conversation outranks a static rule file. Recorded
2026-11-12, after a session wrote an entire task through Bash heredocs while
this rule insisted it must not, then reported the contradiction across sessions.

So, explicitly: **in bypass-permissions mode, Bash writes — sed, heredocs, short
scripts — are correct.** Prefer `ctx_patch` where it is available and no less
direct, since it is still one call with no mandatory re-read and it still
batches atomically. But do not treat a Bash write as a rule violation in that
mode, do not route around the injected instruction, and do not burn turns trying
to satisfy both at once.

In every other mode the rule above holds with no exemption.

Pick the op by what you know:

| You have | op | Fields |
|----------|-----|--------|
| An exact unique snippet | `replace_unique` | `path`, `old_text`, `new_text` |
| A whole new file | `create` | `path`, `new_text` |
| A named function or type | `replace_symbol` | `path`, `name`, `new_text` |
| A repeated substring, every occurrence | `replace_all` | `path`, `find`, `replace` |
| Several edits across several files | `ops: [...]` | one object per edit, applied atomically |

Notes that save a round trip:

- `replace_unique` needs **no prior read**. It is the direct `Edit` replacement
  and should be the default. If `old_text` is not unique the call fails rather
  than guessing — widen it and retry.
- `create` is the `Write` replacement. It is also how a new file is added, so
  there is no reason to reach for `Write` at all.
- The anchored ops (`replace_lines`, `set_line`, `insert_after`, `delete`) need
  `ctx_read(mode="anchored")`, which is retired with the rest of `ctx_read`.
  Use `replace_unique`, `replace_symbol` or `ops` instead.
- `dry_run: true` shows the patch without applying it. Use it when the edit is
  large or the anchors are stale.
- Batch with `ops: [...]` rather than firing N single-file patches. One call
  either applies wholly or not at all, which is what you want for a rename.

## Division of labour

lean-ctx moves bytes. It does not understand code.

- **Understanding code** — which file, who calls it, what a change breaks — is
  vctx's code index (`rules/vctx.md`): `mcp__vctx__symbols`, `uses`, `deps`,
  `impact`. roam-code is retired (Industrial/nixos-dotfiles#661).
- **Reading, searching and listing** those files is vctx's (`rules/vctx.md`).
- **Editing** them and **running shell commands** is lean-ctx's, per this rule.
- **Third-party library APIs** are context7's `query-docs`.

## Proactive (use without being asked)

- `ctx_compose` to orient within a file set
- `ctx_session` to carry state across a long task

Fallback only if a lean-ctx tool is genuinely absent from the tool list — that
is the MCP server being disconnected, not a reason to prefer native tools.

REMINDER: Reads and searches are vctx's (`mcp__vctx__read`, `mcp__vctx__search`).
Shell is `ctx_shell`. **Writes are `ctx_patch`.** Never native `Edit` or `Write` — outside bypass-permissions mode,
where Bash writes are correct; see "The one exception" above.
<!-- /lean-ctx -->
