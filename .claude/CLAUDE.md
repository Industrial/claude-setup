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

- **Look**: `mcp__vctx__read` (`signatures` for an outline, `lines:N-M` for a part), `search`, `tree`, `glob`.
  A plain `cat`, `sed -n`, `grep`, `rg`, `ls` or `find` in Bash becomes the same thing through a hook; pipes and
  compound commands do not, so prefer vctx for those.
- **Change**: native Edit and Write. Edit needs a native Read of that file first, so use native Read for
  files you are about to edit and for images and PDFs.
- **Refused** by the credential guard is final. Do not try another route; if the task needs a credential, ask.

## Shell

Native Bash. A hook pipes build, test and git output through `vrun filter`, which removes progress noise and keeps
every error. When it left something out it prints the path of the raw output: read that instead of running again, and
do not add your own `| tail`, which skips the filter and loses the errors.

Library and framework APIs: context7's `query-docs`, not memory and not a web search.
