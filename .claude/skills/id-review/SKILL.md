---
name: id-review
description: ID REVIEW mode. Try to falsify the diff with four blind lenses, confirm each finding, give a verdict.
argument-hint: "[tsk-id, or blank for the working diff]"
tags: [id-workflow]
---

# ID REVIEW

Writable: `.maestro/**` and `.tmp/**`. Fixing a finding is EXECUTE work.

## 1. Four lenses, in parallel, in one message

Send four `id-workflow:id-review-lens` agents (Haiku, read-only), each with the acceptance criteria,
the diff range and one lens:

| Lens | Its only question |
|---|---|
| `ac` | Does the diff meet every criterion, literally? |
| `correctness` | Where does it break: edges, error paths, concurrency, empty input? |
| `scope` | What changed that nothing authorised? |
| `tests` | Which new behaviour has no test, and which test would still pass if the change were reverted? |

A `tiny` lane may take `ac` and `correctness` only.

## 2. Confirm every finding before it counts

A lens finding is a hypothesis, and cheap models over-report. For each one open the code and build
the failure: input, state, wrong result. Then sort it:

- **confirmed**: you reproduced it, or traced it line by line
- **dropped**: it cannot happen, was there before the diff, or a linter or CI job already catches it
- **suspicion**: neither; report it as one

Only confirmed findings fail the review. A large or risky diff: give the confirmed list to
`id-workflow:id-reviewer` for an independent verdict.

## 3. Verdict

Run the gate yourself (`verify-before-done`). Tracked work: `maestro_evidence_record`, then
`maestro_verdict_request`.

Leave when: each criterion was checked one by one, deviations are listed or stated as none, the gate
output was read. PASS → SHIP. FAIL → EXECUTE with the confirmed list.

$ARGUMENTS
