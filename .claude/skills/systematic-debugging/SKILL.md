---
name: systematic-debugging
description: Use for any bug, failing test, broken build or unexpected behaviour, before proposing a fix.
tags: [id-workflow, debugging]
---

# Systematic debugging

**No fix before the cause.** A fix that hides the symptom is a second bug.

1. **Cause.** Read the whole error. Reproduce it reliably; if you cannot, gather more data instead of
   guessing. Look at what changed (`git log`, inputs, environment). Across components, log what goes
   in and out at each boundary, run once, and see where it breaks. Follow a bad value back to where it
   was made.
2. **Compare.** Find something similar that works. List every difference, however small.
3. **One hypothesis.** Write it down: "X, because Y". Test it with the smallest change, one variable
   at a time. Wrong? Undo it and form a new one. Never stack fixes.
4. **Fix.** A failing test first (`test-first`), one change at the source, then the original symptom
   and the whole suite (`verify-before-done`).

**Three failed fixes: stop.** Each fix that moves the problem elsewhere points at the design. Say so,
and discuss it before a fourth.

Signs that you skipped step 1: "quick fix for now", "let me try changing X", several changes in one
run, a list of fixes without a cause, "I do not fully understand it, but".

Waiting for something in a test: poll the condition, never sleep a guessed time. Performance questions
and choices between designs: `scientific-method`.

---
Distilled from systematic-debugging in [superpowers](https://github.com/obra/superpowers) (MIT, © 2025 Jesse Vincent).
