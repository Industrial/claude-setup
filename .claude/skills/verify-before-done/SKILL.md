---
name: verify-before-done
description: Use before saying that something works, is fixed, passes or is done, and before a commit or PR.
tags: [id-workflow, verification]
---

# Verify before done

**No claim without output you just read.** Which command proves this claim? Run all of it, read the
output and the exit code, then say what it shows.

| Claim | Proof | Not proof |
|---|---|---|
| Tests pass | this run, 0 failures | an earlier run, "should pass" |
| It builds | the build exits 0 | the linter passes |
| The bug is fixed | the original symptom is gone | the code changed |
| The regression test works | it fails with the fix reverted | it passes |
| An agent finished | the diff, and the gate you reran | its report |
| Requirements met | each one checked by itself | the tests pass |
| Deployed | the running system carries the commit | the PR merged |

"Should", "probably" and "seems to" in a status line mean the command has not run yet. When something
could not be checked, say so and say why. A red gate reported plainly is useful; a green one that was
not run is not.

The Stop hook checks syntax, types and nearby suites of changed files when a turn ends. It is a net,
not the proof.

---
Distilled from verification-before-completion in [superpowers](https://github.com/obra/superpowers) (MIT, © 2025 Jesse Vincent).
