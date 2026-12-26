---
name: id-workflow
description: >
  Industrial Delivery (ID): the rails behind /id. Modes ORIENT, RESEARCH, PLAN, EXECUTE, REVIEW,
  SHIP with write bans per mode, a human gate before EXECUTE, and Maestro as the tracker. Use when
  the user starts /id or an /id-* mode, or asks for planned, gated delivery.
tags: [id-workflow, orchestration, maestro]
---

# ID Workflow: the rails

```
ORIENT → RESEARCH → PLAN → EXECUTE → REVIEW → SHIP
         ↑______________|         ↑____FAIL____|
```

| Mode | Playbook | May write | Leave when | Agent |
|---|---|---|---|---|
| ORIENT | `/id-orient` | `.tmp/` | ask sharp, lane set | `id-workflow:id-researcher` |
| RESEARCH | `/id-research` | `.tmp/` | enough to plan | `id-workflow:id-researcher` |
| PLAN | `/id-plan` | `.maestro/`, `.tmp/` | the user approved the plan | `id-workflow:id-architect` |
| EXECUTE | `/id-execute` | contracted paths | criteria met, evidence recorded | `id-workflow:id-implementer` |
| REVIEW | `/id-review` | `.maestro/`, `.tmp/` | verdict | `id-workflow:id-review-lens` ×4, then you or `id-workflow:id-reviewer` |
| SHIP | `/id-ship` | git, gh, Maestro state | merged, and deployed where that applies | main session |

## Rules

1. **The mode is a fact on disk**: `.tmp/id/state.json`, set by the `/id-*` prompt hook, shown in the
   statusline, restored after compaction. `guard-id-mode.sh` denies a write the mode does not allow.
   While ID is engaged, start a reply with `[ID:<MODE>] lane:<lane>` when the mode or lane changes.
   In a session that never engaged ID, declare nothing.
2. **Human gate.** No EXECUTE before the user approves the plan that was put in front of them, or
   asks for plan and implementation in one pass. `ticket-lifecycle` is such a request. A new plan
   needs a new approval.
3. **Maestro is the only tracker** for task state. No TODO files, no second story system.
4. **Claim without a worktree**: `maestro task claim <id> --agent <name> --skip-worktree`. The MCP
   `maestro_task_claim` has no such flag and makes one.
5. **Test first, evidence before claims.** `test-first` in EXECUTE, `verify-before-done` before any
   statement that something works, `systematic-debugging` for any failure you did not expect.
6. **Exit criteria** live at the end of each playbook. Meet them before moving on.

Set or clear the mode by hand:

```
bash ~/.claude/harness/plugins/id-workflow/hooks/id-state.sh show | set <MODE> [--lane L] [--task T] | clear
```

## Lanes

| Lane | When | Path |
|---|---|---|
| `tiny` | one file or module, unambiguous | ORIENT → EXECUTE → REVIEW → SHIP; acceptance criteria inline |
| `normal` | one PR | all modes; a light Maestro task |
| `heavy` | several PRs, a migration, a public API | all modes; `plan-hierarchically`, mission, execution overlay |

Raise the lane when the blast radius grows (`vctx impact` tells you). Never lower it past an
approval without saying so.

## Toolchain

Run a repo's tools through its `bin/with-devenv <cmd>` when it has one, `devenv shell -- <cmd>` when
it has only a `devenv.nix`. `maestro`, `gh`, `git` and `vctx` come from the host and need neither.

## If Maestro is missing or its gate is broken

A tool that fails on every input is a tool bug. Prove it once on an artifact you did not touch, check
by hand against the exit criteria, and record the substitution in the plan and the commit body.

Several sessions in one checkout, foreign files in the index, hooks failing on someone else's work:
`references/shared-checkout.md` and `references/live-shared-checkout-execution.md`.
