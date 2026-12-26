---
name: test-first
description: Use when implementing a feature or fixing a bug, before writing the implementation.
tags: [id-workflow, testing]
---

# Test first

**No production code without a test you watched fail.** If you did not see it fail, you do not know
that it tests the right thing.

1. **Red.** One small test for one behaviour, named after the behaviour, against real code. Before
   writing it, name the production change that would make it fail.
2. **Watch it fail**, for the expected reason: the behaviour is missing, not a typo or a build error.
   It passes at once? It tests something that already works. Fix the test.
3. **Green.** The simplest code that passes. Nothing the test does not ask for.
4. **Run the whole suite**, not only your file. Name every failure you see, including those you did
   not cause.
5. **Refactor** while green. Then the next behaviour.

A bug fix starts with a test that reproduces the bug. Code written before its test: set it aside and
write it again from the test. Keeping it open as a reference is testing afterwards.

| Thought | Answer |
|---|---|
| "Too simple to test" | Then the test takes a minute. |
| "I will add tests after" | A test that passes at once proves nothing, and checks what you built, not what was needed. |
| "I tried it by hand" | No record, no rerun when the code changes. |
| "Rewriting wastes the hours" | They are spent either way. Unproven code is the waste. |
| "It is hard to test" | It will be hard to use. Change the interface. |

In these repos: Nix takes an `*.assay.nix` claim beside the module, Voltaic a `test` block, Rust
`#[test]`, a hook or shell script a case in its suite.

Not for: throwaway probes in `.tmp/`, generated files, pure configuration with nothing to assert, prose.

---
Distilled from test-driven-development in [superpowers](https://github.com/obra/superpowers) (MIT, © 2025 Jesse Vincent).
