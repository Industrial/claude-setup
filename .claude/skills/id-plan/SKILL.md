---
name: id-plan
description: ID PLAN mode. A path-grounded plan with checkable criteria, then stop for approval.
argument-hint: "[what to plan]"
tags: [id-workflow]
---

# ID PLAN

Writable: `.maestro/**` and `.tmp/**`. The plan goes in `.maestro/missions/<slug>.plan.md`.

| Lane | Artifact |
|---|---|
| tiny | acceptance criteria inline |
| normal | `.maestro/specs/<slug>.md`, then `maestro task from-spec` |
| heavy | `plan-hierarchically`: spec, mission, execution overlay |

- Every leaf has one intention, files you verified exist, criteria a command can check, and that
  command. A plan that cites a file that does not exist is worse than none.
- Name the test that will fail first for each behaviour.
- State blast radius and rollback for a public API, a migration, auth, or anything deployed.
- Split along revert boundaries: what would be reverted alone lands alone.
- A genuinely open design: two or three `id-workflow:id-architect` agents on different framings, then
  pick on the merits. Cheaper than iterating one plan five times.
- `maestro plan check` reads `.maestro/missions/<slug>.plan-check.yaml` (`intendedFiles`,
  `proofSet: []`, `riskClass`), never the human plan, and only once a task is claimed.

Leave when: you attacked your own plan (which leaf is most likely wrong?), presented it, and **the
user approved it**. A partial or conditional yes is a revision request.

$ARGUMENTS
