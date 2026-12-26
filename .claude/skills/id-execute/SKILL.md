---
name: id-execute
description: ID EXECUTE mode. Implement one approved leaf inside its contract, test first.
argument-hint: "[tsk-id or what to build]"
tags: [id-workflow]
---

# ID EXECUTE

1. Confirm the gate was passed: approval, or a request to plan and implement.
2. Tracked work: `maestro task claim <id> --agent <name> --skip-worktree`, then
   `maestro_contract_show`. If scope really grows, amend the contract; never widen silently.
3. Work in a worktree of your own when the repo lands work by PR (see `/id-ship`).
4. Each behaviour: `test-first`. Each surprise: `systematic-debugging`.
5. No drive-by refactors. The diff reads as one intention. Small commits.
6. Run the repo's gate and read its output. Take the command from the repo's AGENTS.md; in
   `.dotfiles` it is `bin/dev test <target>` while working and `bin/dev check` before pushing.
7. Tracked work: `maestro_evidence_record` after each gate, one per `dw-*` criterion.
   `maestro task verify <id> --json` with `"verdict":"PASS"` is what unlocks shipping.

## Briefing an agent

Leaves on disjoint files go to `id-workflow:id-implementer` agents in parallel. An agent knows only
its brief, and everything it prints back stays in your context.

- One task per dispatch. Give the goal, the reason, the paths, the criteria, the gate command, and
  what you already ruled out. Point at files; do not paste them.
- State what it must not do: other sessions' files, pushes, hosts, anything outward-facing.
- Choose the model on purpose: a cheap one for a complete spec in one or two files, the session's
  for judgment. Too cheap costs more, because it takes more turns.
- Ask for results in a file under `.tmp/` and a short summary with commands and exit codes.
- Its report is a claim. Read the diff and rerun the gate before you build on it.

Leave when: criteria met, evidence recorded, gate green. Then REVIEW.

$ARGUMENTS
