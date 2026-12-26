---
name: id-ship
description: ID SHIP mode. Land the work through worktree, PR, auto-merge, board and deploy.
argument-hint: "[tsk-id]"
tags: [id-workflow]
---

# ID SHIP

A repo's AGENTS.md wins over this page. Without other instructions, work lands by PR:

1. **Worktree**: `git worktree add .tmp/wt/<ticket>-<slug> -b <type>/<ticket>-<slug> origin/main`. The
   main checkout belongs to the user and to other sessions.
2. **Commits**: one logical change each, reason in the body, issue number in the subject.
3. **Push and PR**: `gh pr create` with what changed, why, and what was measured or tested. Reference
   the issue. Then `gh pr merge --auto --squash` where the repo allows auto-merge.
4. **Board**: In Progress when work starts, In Review with the PR open, Deployed once it is live.
5. **CI**: watch it in the background. Fix a red check at its cause; never weaken it.
6. **Deploy**: merged is not deployed. Where the repo deploys itself, confirm the running system
   carries the commit (`.dotfiles`: `bin/watch-fleet`; the revision is
   `nixos-version --configuration-revision`).
7. **Submodule** changed: bump the parent's gitlink in its own PR.
8. **Clean up**: `git worktree remove` your worktree. Never delete branches; `guard-bash.sh` refuses.
9. **Leftovers** become issues. Tracked work: `maestro task ship <id>`.
10. Disengage: `bash ~/.claude/harness/plugins/id-workflow/hooks/id-state.sh clear`

`ticket-lifecycle` automates all of this for one board ticket and has the scripts
(`board.sh`, `worktree.sh`, `watch-pr.sh`).

Leave when: merged, deployed and confirmed where that applies, board current, nothing uncommitted.

A gate that blocks because of work that is not yours, or several sessions in one checkout:
`~/.claude/skills/id-workflow/references/shared-checkout.md`.

$ARGUMENTS
