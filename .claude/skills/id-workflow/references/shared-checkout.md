# Shared checkouts, broken gates and partial commits

Incident notes. Read this only when several sessions write in one checkout, a hook blocks a
commit for reasons that are not yours, or a commit swept in foreign files. In a worktree of
your own (the normal case, see `/id-ship`) none of it applies. The examples come from a Python
monorepo; the git behaviour is the same everywhere.


### Always-run pre-commit gates (moon / prek / devenv repos)
Repos generated from git-hooks.nix install prek hooks whose config sets
`always_run: true` — EVERY commit runs the full moon test+coverage gate
regardless of what is staged. If the repo gate is red, all commits block,
including docs-only ones.

1. Blocked? Prove the failures are PRE-EXISTING and ORTHOGONAL before doing
   anything else: reproduce the failing tests directly on HEAD and note the
   diff is docs/config-only.
2. Then commit with `git commit --no-verify` and record the evidence (failing
   test names, root-cause line, coverage number vs floor) in the commit
   message body so history explains why verification was skipped.
3. A BLOCKED hook run may still have mutated the working tree — formatters
   execute before the failing stage. After any failed commit attempt, run
   `git status`; revert collateral (formatter rewraps, JSON key reordering)
   with `git checkout -- <paths>`. File mtimes matching the commit-attempt
   time confirm origin.
4. Never silently skip verification: report the broken gate as follow-up work.

### Proving pre-existing gate failures (deadlock escape)

1. Blocked? First prove attribution on PRISTINE HEAD: `git worktree add /tmp/head-proof
   <HEAD-sha>`, then run ONLY the failing tests there. Failures that reproduce there
   are pre-existing; ones that pass there belong to uncommitted working-tree state —
   yours or another agent's WIP.
2. Shared checkout with a concurrent second agent: never `git add -A`; re-check
   `git log --oneline -3` immediately before every commit (HEAD moves); expect foreign
   uncommitted WIP to keep tree-wide runs red. Scope verification to your own change
   surface (`pytest <your-paths> -k 'not their_feature'`) and say so explicitly rather
   than repairing their in-flight files. THE INDEX IS ALSO SHARED STATE: entries another
   agent staged ride into your commit even when you pass explicit paths (real cases:
   a foreign `runner_container.py` deletion; foreign CandleService hunks inside three
   shared files of an otherwise-clean service-extraction commit). Run
   `git diff --cached --stat` right before committing and confirm EVERY listed path
   is yours. Preferred remedy is a PATHSPEC-LIMITED commit
   (`git commit -m ... -- <your paths>`), which takes only named paths and leaves
   unrelated staged entries staged; reach for `git restore --staged <foreign-path>`
   only when you can see the other agent is idle, because unstaging mid-flight can
   corrupt their in-flight operation.
3. A blocked hook run can still mutate STAGED files (formatters execute before the
   failing stage). Inspect the diff on staged paths and re-`git add` your own
   reformatted files before the bypass attempt.
4. After EVERY commit on the shared tree, run `git show --stat HEAD` and read every
   listed path: broad-path staging sweeps in foreign staged entries (real case:
   another session's `services/venue_service{,_test}.py` rode along inside an
   explicit-path commit because it was already staged). Accept harmless riders but
   disclose them; if a rider breaks the build, fix forward in your own follow-up.
5. When `SKIP=<hook>` env vars don't reach nested runners (moon/prek spawn their own
   git), commit ONCE with `git -c core.hooksPath=/dev/null commit` after step 1, and
   put the evidence in the message body: failing test names, root-cause line, HEAD sha
   where reproduction succeeded.

### Human gate in practice

Approval is PER PLAN, judged by the plan text actually put in front of the
user this session. A blanket "execute all waves" in the original request covers
that request's plan; a NEW plan produced later (new target, redesigned area)
needs its own explicit approval — offer it as a clear choice and if the user
says "show me the plan first / let's discuss", STOP in PLAN mode: print the
full plan in-chat (tables, waves, open decision points), invite edits, and do
not start EXECUTE until they approve the printed artifact. Do not fold
approval into an execute-immediately option without the plan being visible.

### Concurrent-execution collision (another session executes your plan)

Signal: `git mv` dies with `bad source` on paths verified minutes ago; tree diverges from
recon. NEVER retry the move — re-check state immediately (`git log --oneline -2`,
`git status --porcelain`, `ls`). Real case: contexts/execution dissolved by a parallel
session between this session's plan approval and wave-1 dispatch.

Protocol when a parallel session executed your planned work while you were starting:
1. Attribute: did HEAD advance? Committed or staged (`git diff --cached --stat`)?
   Unstaged edits on top of staged moves = they are STILL mid-flight.
2. Never touch their staged/unstaged state — no restores, no competing edits, even where
   scopes overlap yours. Their remap/`_CANON` additions may encode facts your plan missed
   (real case: their pickle remap proved a class WAS pickled where your plan claimed none).
3. Convert to read-only verification of THEIR in-flight state: import-residual greps,
   F821 over the affected surface, scoped pytest battery, logger/patch-string spot checks;
   attribute every failure (foreign file vs real defect vs scratch-env gap like a bare
   `.venv` missing deps) before reporting.
4. Annotate YOUR plan artifact with an "Outcome annotation" section: who executed it,
   deltas vs your placement table/user rulings (including where they went further than
   your REC), and residual gaps left for their closeout. Cancel your wave todos
   (status=cancelled, not completed).
5. Update the memory area-ledger entry so future sessions know the new layout.

Foreign staged COSMETIC hunks on your own surface (isort/format normalization riding in
their sweep): pure-format diffs ride along as disclosed riders — unstaging mid-flight
risks corrupting their operation (same doctrine as index contamination below). Distinguish
via `git diff --cached -- <path>`: reorder-only hunks = cosmetic; semantic hunks = escalate.

### Tracker-unavailable fallback

Worked examples for shared-checkout EXECUTE: index contamination catches,
bounded-splice edits, patch false-positives + partially-applied batch ops,
post-revert cache staleness, kwarg sweeps, facade absorption (free functions →
service methods without import cycles), four-shape test-cutover sweeps, and
duplicate near-name module disambiguation:
`references/live-shared-checkout-execution.md`.

Missing Maestro CLI/MCP is a deviation, not a blocker: write the plan artifact to a
PLAN-allowed location (e.g. `.maestro/missions/<slug>.plan.md`), track waves with the session todo
list, keep commits wave-sized, and state the deviation once in the plan plus each
commit body so REVIEW/SHIP retain an audit trail.

Same doctrine for BROKEN GATE TOOLS: a mandatory gate command failing for EVERY
input is a tool bug, not an artifact bug (real case: `maestro plan check` once
rejected ALL the then-current `.cursor/plans/*.plan.md` files — whole-file YAML multi-document
error at the frontmatter `---` close, repo-wide). Do NOT loop reformatting your
artifacts to appease the parser. Escape: (1) prove pre-existing + orthogonal by
running the gate once on a sibling mission's untouched plan file; (2) substitute
manual verification against the mode checklist; (3) record the substitution once
as a deviation in the execution overlay / commit trail so REVIEW sees why gate
output is absent.

### devenv-wrapped commands
Where a repo has no `bin/with-devenv`, commands go through `devenv shell -- …`, which emits
workspace-sync noise around real output. Use raw output mode and filter when reading results, but
prefer this robust pattern for anything whose output you need verbatim: run
`bash -c "<cmd> > /tmp/out.log 2>&1; echo exit=\$?; tail -N /tmp/out.log"` —
pipes/grep chains after devenv get swallowed by sync/hook noise, while the
temp-file + exit-code pattern always survives. Prefer re-reading the /tmp file
over lean-ctx firewalled-archive expansion for multi-part results: archives
expire between turns and truncate long output at the head. Long gates (>110s
foreground cap) auto-detach to background jobs — poll status instead of
re-running.

### Edit-tool discipline inside EXECUTE

Batch same-file edits as ONE ctx_patch `ops[]` call, but know its failure
semantics: one bad op (typo'd path, stale anchor) rejects the WHOLE batch
atomically, yet a transport-level error ("server unreachable") can mask ops
that DID apply — grep/read the region after ANY batch error before re-sending,
never assume nothing landed. And drive one file through one tool family per
wave: mixing native patch with ctx_patch on the same file invites inverted/
stale anchors and silent drift that only post-edit verification catches.


## Concurrent-agent discipline (shared working tree)

When another agent commits into the same repo while you execute:

1. **HEAD moves under you.** Re-run `git log --oneline -3` + `git status`
   immediately before every commit; never assume your session-start snapshot.
2. **Classify shared-file hunks before staging.** For every file both of you
   touched (`git diff <shared-file>`), decide mine/foreign per hunk. If their
   commit sweeps your staged hunks first (it happens), verify the swept
   content is equivalent (`git show HEAD:<file>`) and shrink your remaining
   path list instead of re-staging.
3. **Commit by explicit path list only** (`git commit -m ... -- <paths>`),
   never `git add -A`. Argument order matters: `-m` must precede `--`, or
   git parses the message as pathspecs.
4. **Foreign WIP breaks collection.** If the other agent's syntax-broken WIP
   file makes full-suite collection ERROR, run your scoped gate with
   `--ignore=<their test file>` and report the exclusion as foreign — do not
   fix or touch their files.
5. **Unique temp names for gate output.** Redirect pytest/ruff output INSIDE
   devenv commands to a file, and make it unique per run
   (`OUT=/tmp/gate_$$_<task>.txt`). A parallel agent overwrote a shared
   `/tmp/w1gate.txt` mid-session and nearly produced a false green verdict.
6. **Baseline is a snapshot, not a fact.** Capture Wave-0 failing test IDs,
   but expect baseline reds to disappear/appear as the other agent lands;
   compare against the CURRENT HEAD, not your morning notes.
7. **Prune the index before pathspec commits.** A prior blocked hook run or
   foreign staging leaves unrelated entries in the index; they ride into your
   commit unless you `git restore --staged <foreign-paths>` first, then verify
   with `git diff --cached --stat` that ONLY your paths remain.
8. **Untracked dirs need explicit `git add`.** `git commit -m msg --
   <untracked/path>` fails ("pathspec did not match") because commit takes
   working-tree content of TRACKED paths only — add your new package/files
   yourself, then prune anything else that staged along.
9. **Hook stash/rollback can eat your edits.** The prek hook stashes working-
   tree changes, runs gates, and restores; when it blocks mid-run it can
   silently revert YOUR uncommitted edits made between attempts (a landed
   ARCHITECTURE.md table vanished this way). After every blocked commit:
   `git status` on your touched files + re-grep your last edit; re-apply and
   re-commit if gone.

## Always-run hook gates (prek / moon repos)

Repos generated from git-hooks.nix install prek hooks whose config sets
`always_run: true`: EVERY commit runs the full moon test+coverage gate
regardless of what is staged. When the gate blocks on failures that are
PRE-EXISTING or FOREIGN (another agent's WIP):

1. Prove it first: reproduce the failing tests standalone at pure HEAD.
   A linked worktree (`git worktree add --detach /tmp/<unique>-proof HEAD`)
   does NOT evaluate the flake — run its tests with the main checkout's
   venv python (`.devenv/state/venv/bin/python -m pytest ...`) instead of
   devenv shell.
2. Then a SINGLE bypassed commit: `git -c core.hooksPath=/dev/null commit ...`
   with the evidence (failing test IDs, why foreign/pre-existing, gate name)
   recorded in the commit message body. Never silently skip; report the
   broken gate as follow-up.
3. After any blocked attempt, check `git status` — formatter stages may have
   mutated the tree mid-gate; revert collateral before retrying.

## Partial commits in shared trees

To commit only your paths while another agent holds staged entries:

```
git restore --staged <foreign-paths>     # prune foreign entries FIRST
git add <your-new-untracked-dir/files>   # untracked paths MUST be added
git diff --cached --stat                 # confirm ONLY your paths remain
git commit -m "<message>" -- <explicit/path>...
```

Takes the working-tree content of just those paths and ignores foreign
staged entries. Pitfalls:
- `-m` MUST come before `--` (reversed, git treats the message as pathspecs).
- `git commit ... -- <path>` fails outright ("pathspec did not match") for
  UNTRACKED paths — brand-new packages/dirs must be `git add`ed first, and
  that add may sweep in neighbors (questdb artifacts, foreign staged files),
  so re-run `git diff --cached --stat` and prune before committing.
- Verify beforehand that uncommitted deltas on your shared files contain no
  foreign hunks (`git diff <file>` + `git diff --cached --stat -- <paths>`).
- The prek hook stashes working-tree changes and restores them after the gate;
  a blocked run can silently REVERT your own uncommitted edits made between
  attempts. After any blocked commit, re-grep your last edit (an ARCHITECTURE.md
  table vanished this way) and re-apply before the next attempt.

## Concurrent-agent sweep recovery

If another agent's landed commit contains hunks of yours (they stage
shared files too): verify content equivalence via `git show HEAD:<file>`,
remove those paths from your commit list, and note the overlap in your
commit message. Do not re-commit identical content.
