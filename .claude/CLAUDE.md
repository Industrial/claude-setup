# Agent tooling

Hooks route most of this for you. What they cannot decide is which question you ask.

## Code questions go to vctx's index

| Question | Tool |
|---|---|
| Where is it defined? | `mcp__vctx__symbols(query)` |
| Who calls or uses it? | `mcp__vctx__uses(name)` |
| What does this file import, and what imports it? | `mcp__vctx__deps(path)` |
| What does a change here reach? | `mcp__vctx__impact(path)` |
| The index is stale, and the answer refused | `mcp__vctx__index()`, then ask again |

Start with these, not with a grep. They cover Rust, Voltaic, Nix, Python, Lua and shell, and match names, not types.
There is no language server, on purpose: rust-analyzer helped OOM this machine.

## Files

Native Read, Edit and Write are off: files are vedit's.

- **Read**: `mcp__vedit__read` (`lines`, `around`; images, PDFs and notebooks too). For an outline,
  `mcp__vctx__read` with `signatures`.
- **Find**: vctx `search`, `tree`, `glob`. A plain `cat`, `grep`, `ls` or `find` in a shell command becomes
  vctx; pipes and compound commands do not, so prefer vctx for those.
- **Change**: `mcp__vedit__edit` (ops name the line numbers `read` showed and the text there),
  `mcp__vedit__symbol` (a definition by name), `mcp__vedit__write` (new or whole files).
- **Refused** by the credential guard is final. Do not try another route; if the task needs a credential, ask.

## Web

WebFetch and WebSearch are off: `mcp__vweb__search` and `mcp__vweb__fetch` (`focus` keeps only what answers a
question; PDFs, crates.io and GitHub issues too). The built-in `web-fetch` agent cannot fetch; call vweb.

## Shell

Bash and Monitor are off: `mcp__vrun__run` runs a command (judged by the same Bash rules; an ask goes to the user
as a form), `background: true` gives a job for `wait`, `output`, `kill` and `jobs`. Its output comes back
without progress noise, every error kept; when something was left out it names the raw file: read that instead
of running again, and do not add your own `| tail`. `mcp__vscript__run` folds several reads, searches and
commands into one script.

Library and framework APIs, not memory and not a web search: Rust crates go to vdocs (`mcp__vdocs__search`, then
`mcp__vdocs__item`; the exact versions in Cargo.lock), everything else to context7's `query-docs`.
