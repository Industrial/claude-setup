---
name: activate
description: Check that the agent tooling of this machine works (vctx, vrun, Maestro, gh, MCP servers).
tags: [setup, health-check]
---

# Activate

Run these and report only what is broken, with the fix:

1. `mcp__vctx__index`, then `mcp__vctx__symbols` on a name you know.
2. `vrun -- git status` prints the status.
3. `maestro status --json`
4. `GH_TOKEN=$(gh auth token --user Industrial) gh auth status` for Industrial repos.
5. The servers in `~/.claude/mcp.json` answer: context7, searxng, maestro.

A missing binary means the host runs an older generation: compare `nixos-version
--configuration-revision` with `origin/main` of `.dotfiles`. Retired on purpose, do not re-add:
lean-ctx, roam-code, Serena.
