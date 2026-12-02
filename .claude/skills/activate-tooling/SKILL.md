---
name: activate-tooling
description: >-
  Activate and verify repo agent tooling (LeanCTX, Roam, Maestro, gh CLI, MCP servers). Use when starting a session or when a tool seems missing/unconfigured.
---

# activate-tooling

Checklist (from `.claude/commands/activate.md`):

1. **LeanCTX:** `devenv shell -- lean-ctx cheatsheet` (daily workhorse: read/search/edit/shell/tree).
2. **Code index:** `mcp__vctx__index` brings vctx's code index up to date (queries refuse a stale one).
3. **Maestro:** `devenv shell -- maestro status --json` (missions/tasks).
4. **GitHub CLI:** use `gh` for GitHub operations when needed.
5. Verify MCP servers from `.mcp.json` (vctx, lean-ctx, maestro, searxng, context7). roam-code is retired (nixos-dotfiles#661). Serena is removed — do not expect it, and do not re-add it.
6. If a server is down, see the `mcp-debug` skill.
