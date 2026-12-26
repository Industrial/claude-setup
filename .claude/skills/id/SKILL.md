---
name: id
description: Industrial Delivery. Enter ORIENT and route the task through the ID modes by lane.
argument-hint: "[what you want done]"
tags: [id-workflow, orchestration]
---

# /id

The prompt hook has set the mode to ORIENT. Read `~/.claude/skills/id-workflow/SKILL.md` for the
rails, then run `/id-orient`'s playbook on the task and keep going:

- `tiny` and unambiguous → EXECUTE → REVIEW → SHIP
- anything else → RESEARCH → PLAN → **stop for approval** → EXECUTE → REVIEW → SHIP

Load each mode's playbook (`~/.claude/skills/id-<mode>/SKILL.md`) when you enter it, not before. A
ticket on the board goes to `ticket-lifecycle` instead: it runs these modes unattended.

## Task

$ARGUMENTS
