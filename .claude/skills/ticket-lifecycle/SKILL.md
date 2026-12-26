---
name: ticket-lifecycle
description: >-
  Drive one ticket on a GitHub Projects board from Ready to Deployed unattended: move the
  card as work progresses, ingest and diagnose the issue, do the work in an auto-cleaned,
  light git worktree off the base branch (no install, no local gates: the PR's CI is the
  gate), open the PR with auto-merge armed, comment a rundown with the PR link on the
  ticket, wait for the merge, confirm the deploy actually contains it, then move the card
  to Deployed. Defaults to the Industrial board (github.com/users/Industrial/projects/3,
  base `main`); any board, repo, base branch and deploy watcher is an env profile. Use
  when handed a ticket number with "run the lifecycle", "take #123 from Ready to
  Deployed", "work the board ticket 123", "take this ticket to a PR".
tags: [github, projects, board, delivery, deploy, worktree, autonomous]
---

# ticket-lifecycle — Ready → Deployed, one ticket, unattended

One ticket, one merged PR, one confirmed deploy, and the board card moved at each step:

| Stage | Card moves to | Done when |
|---|---|---|
| 0 Preflight | — | token has `project` scope, card is in **Ready** |
| 1 Start | **In Progress** | a light worktree exists (no install, no gates) |
| 2 Work | — | ingest, diagnose, plan, implement, review — inside the worktree |
| 3 PR | **In Review** | PR open, auto-merge armed, rundown with the PR link on the ticket |
| 4 Merge | — | `watch-pr.sh` exits `0`: the PR's CI is the quality gate |
| 5 Cleanup | — | worktree removed |
| 6 Deploy | **Deployed** | `$DEPLOY_WATCH` exits `0`, deploy comment posted |

## What invoking this skill means

Invoking it **is** the human gate. ID PROTOCOL rail 3 ("do not enter EXECUTE until the user
approves the plan") is satisfied by the invocation itself: this is the `plan+implement in one
pass` case the rail carves out. Say so once when you self-approve, then keep moving. Do not
stop to ask "shall I proceed?" between stages.

Everything else in the rails still binds: declare `[ID:<MODE>] lane:<lane>` on the first line
of every reply, advance modes explicitly, satisfy each exit checklist. Hand back to the human
only for the stop conditions at the bottom.

## Profiles

Every knob is env. With nothing set you get the owner's profile:

| Env | Default | Read by |
|---|---|---|
| `BOARD_OWNER` | `Industrial` | `board.sh` |
| `BOARD_OWNER_TYPE` | `user` (`org` for an organisation board, `auto` tries org then user) | `board.sh` |
| `BOARD_NUMBER` | `3` | `board.sh` |
| `BOARD_FIELD` | `Status` | `board.sh` |
| `BOARD_REPO` | `Industrial/nixos-dotfiles` | `board.sh`, `worktree.sh`, every `--repo` below |
| `BOARD_GH_TOKEN` | unset (use `GH_TOKEN` / the gh login) | `board.sh` only |
| `BASE_BRANCH` | `main` | `worktree.sh`, the deploy watcher, every base branch below |
| `DEPLOY_WATCH` | `bin/watch-fleet` (a script in the default repo) | Stage 6 |
| `DEPLOY_URL` | unset | Stage 6's ticket comment (where the reporter retests) |

The default board is https://github.com/users/Industrial/projects/3, on its built-in `Status`
field, with the columns **Ready, In Progress, In Review, Deployed**. Its token is the
`Industrial` account's, which covers repo and board once it has the `project` scope, so
`BOARD_GH_TOKEN` stays unset:

```bash
export GH_TOKEN="$(gh auth token --user Industrial)"
```

`BOARD_GH_TOKEN` is for a board whose account differs from the repo's: set it to the board
account's token and `board.sh` uses it for its own gh calls, while `GH_TOKEN` keeps serving
every other one.

Another repo runs the same lifecycle by exporting its profile before Stage 0. For example, an
organisation board whose PRs land on `develop` and deploy through Coolify:

```bash
export BOARD_OWNER=acme BOARD_OWNER_TYPE=org BOARD_NUMBER=7 BOARD_REPO=acme/webapp \
       BASE_BRANCH=develop DEPLOY_URL=https://test.acme.example \
       DEPLOY_WATCH="bash $S/watch-deploy.sh" \
       DEPLOY_SSH=deploy@test-host DEPLOY_HEALTH_HOST=test.acme.example
```

A profile that keeps its repo's checkout as the working directory can also `export
GH_REPO=$BOARD_REPO`, so the plain `gh issue` / `gh pr` calls in the helper scripts address the
right repo from anywhere.

## Paths and tooling

```bash
S=~/.claude/skills/ticket-lifecycle/scripts
```

| Script | Does |
|---|---|
| `board.sh` | `check` / `columns` / `status <n>` / `move <n> <col>[|<alt>…]` on the board |
| `worktree.sh` | `open` / `path` / `close` / `gc` one light worktree per ticket |
| `ingest-ticket.sh` | the issue, every comment and every attachment into `.tmp/tickets/<n>/` |
| `watch-pr.sh` | a PR from "checks running" to **merged**, failing logs into `.tmp/ci/` |
| `watch-deploy.sh` | one deploy watcher: a Coolify host over SSH (needs `DEPLOY_SSH`, `DEPLOY_HEALTH_HOST`) |

Every script needs `gh` and `jq`. When `gh` is only on PATH inside the repo's dev environment,
run the scripts through that environment's wrapper from the **main checkout** (for example
`bin/with-devenv bash $S/<script> …`, or `devenv shell -- bash $S/<script> …`). Scripts write
only under `.tmp/` in the current checkout, so the write-path guard never fires.

### Harness constraints

| Need | Use | Never |
|---|---|---|
| Run anything | `ctx_shell` | native `Bash` where it is hook-denied |
| Read code | `ctx_read` / `ctx_search` / `ctx_compose` | native `Read` / `Grep` |
| **Look at a screenshot** | **native `Read` on the `.png`/`.jpg`/`.pdf` path** | `ctx_read` — it has no vision path |
| Write or edit a file | `ctx_patch` (`op=create` / `op=replace_unique`) | native `Write` / `Edit` where hook-denied |
| Download an attachment | `ingest-ticket.sh` | inline `curl -o` in `ctx_shell` (guard-denied) |
| Scratch files | `.tmp/` in the working tree | `/tmp/claude-*` (guard-denied) |

`ctx_shell` refuses commands that write files, which is why the helpers are scripts: it will
happily *run* a script that writes. Mode changes:
`bash ~/.claude/harness/plugins/id-workflow/hooks/id-state.sh set <MODE> --lane <lane>`.

### Worktrees are light: CI is the gate

A ticket worktree is a **checkout and nothing more**. No dependency install, no dev-shell
entry, no local lint, typecheck, test or coverage run inside it. The PR's CI runs every one of
those gates, and Stage 4 waits on that CI. This keeps a worktree to a few seconds and a few
megabytes, so many tickets can run side by side. Three rules follow from it:

1. **Never enter the dev shell inside a worktree.** A shell whose entry installs git hooks
   (devenv with prek, for one) re-installs the shared hooks with `--config=<that
   worktree>/…`, which breaks every commit in every checkout once the worktree is gone. Run
   `git` natively in the worktree. Run `gh` and this skill's scripts from the **main
   checkout's** environment: `(cd "$HOME_TREE" && <env wrapper> gh pr create --repo "$BOARD_REPO" --head <branch> …)`.
2. **Commit and push with `--no-verify`.** The hooks in `.git/hooks` are shared by every
   worktree, and they would run the repo's gates against a worktree that has nothing
   installed. They would fail on the missing install, not on the change. Skipping them is
   safe here only because the PR's CI runs the same gates. Never use `--no-verify` outside a
   light worktree.
3. **Read and edit code only.** Static tools that need no install still help: `git diff`,
   `git grep`, reading neighbouring tests. Anything that needs an install (a test run, a type
   checker, a linter) is CI's job. When you need to know whether a change passes, push and
   read the CI log. Do not install to find out.

### Columns

The columns are the options of `$BOARD_FIELD`. Names are matched with case, spacing,
punctuation and emoji ignored, and `move` takes `A|B|C` alternatives, so a column renamed
from "In review" to "👀 Review" is handled by the list below rather than by editing the script.

| Logical stage | `board.sh move` argument |
|---|---|
| Ready (precondition) | `Ready|Todo|To do` |
| In Progress | `In Progress|Doing|WIP` |
| In Review | `In Review|Review|PR` |
| Deployed | `Deployed|Staging|On Staging|Released` |

`move` exits `3` when no column matches. For **In Progress** and **In Review** that is not a
failure — the board may not have that column; log it and continue. For **Deployed** it is a
stop: run `board.sh columns`, report the real names, and hand back.

---

## Stage 0 — Preflight

```bash
bash $S/board.sh check              # exit 10 = no `project` scope → stop, see "Access" below
bash $S/board.sh status <n>         # must print the Ready column
gh issue view <n> --repo "$BOARD_REPO" --json state,title,assignees
```

- Card not in **Ready** → stop and say where it is. Do not pull work from Backlog on your own
  initiative, and do not restart a ticket that is already In Progress unless the user said to
  (then reuse its worktree/branch — `worktree.sh open` does that). When the user names the
  tickets explicitly ("work #182–#190"), that *is* the pull: move each through
  `board.sh move <n> Ready` as you start it, and say so once.
- The ticket asks for a design choice rather than a fix (a "to discuss" marker, "to be
  decided", competing options in the comments) → do not build a guess. Comment the specific
  decisions needed, numbered so they can be answered inline, leave the card where it is, and
  move on to the next ticket.
- Issue closed → stop.
- Assign yourself: `gh issue edit <n> --repo "$BOARD_REPO" --add-assignee @me`.
- **Rework.** A card back in Ready after it was in Deployed is rework, not a fresh ticket. The
  comments after the last deploy comment are the new requirement. Read them first, and treat
  the earlier PR as what was already tried. `worktree.sh open` sees the old branch's PR merged
  and cuts a fresh branch off the current base, so the rework never builds on stale history.
  To list what came back: timeline queries for `PROJECT_V2_ITEM_STATUS_CHANGED_EVENT` whose
  `previousStatus` is the Deployed column.

## Stage 1 — Start

```bash
bash $S/board.sh move <n> 'In Progress|Doing|WIP'
HOME_TREE=$(git rev-parse --show-toplevel)       # the checkout you started in; Stage 5 returns here
WT=$(bash $S/worktree.sh open <n> <slug> fix)     # feat|chore when that is the change
cd "$WT"
```

`<slug>` is 2–5 kebab-case words from the issue title. The worktree is created under
`.tmp/worktrees/gh-<n>` of the **current** checkout, on a new branch `<type>/gh-<n>-<slug>`
off `origin/$BASE_BRANCH` (an existing unmerged branch for the ticket is reused).

There is **no bootstrap step**. `open` leaves submodules uninitialised; pass `--submodules`
only if the ticket edits a submodule. See "Worktrees are light" above.

**From here until Stage 5, `git` and file edits run in `$WT`. `gh` and the scripts run from
`$HOME_TREE`'s environment** (rule 1 above). Re-`cd` if a shell resets.

## Stage 2 — Work

### 2a Ingest (ORIENT)

```bash
(cd "$HOME_TREE" && bash $S/ingest-ticket.sh <n>)
```

Writes `.tmp/tickets/<n>/`: `ticket.json`, `ticket.md` (body + every comment in order),
`attachments.tsv` (provenance manifest), and every attachment on disk as `att-NN.<ext>`.

1. `ctx_read` `ticket.md` — the whole conversation, not just the body. Tickets are often
   refined in the comments; the last comment usually carries the real requirement.
2. Native-`Read` the attachments that carry signal — the ones the newest comments point at,
   and any the text refers to. Cap it around ten. An annotated screenshot's circle *is* the
   bug report.
3. Follow cross-references: any `#123` in body or comments, plus linked PRs
   (`gh pr list --repo "$BOARD_REPO" --search <n>`). A prior PR against the same ticket tells
   you what was already tried.
4. `/skills` — list **reviewed** vs **using** by path. `/quality` — restate the ask in its
   sharpest correct form, naming the surfaces in play.
5. Set the lane: one file / one module → `tiny`; single-PR feature or bug fix → `normal`;
   migrations, cross-component, public API → `heavy`.

Exit ORIENT with: sharp ask, named files, lane, and the ticket's acceptance behaviour in one
sentence — *what the reporter will do to check you fixed it*.

### 2b Diagnose (RESEARCH)

Read-only. `ctx_compose` first, then vctx `symbols` / `uses` / `impact` on the symbols
the ticket implicates. Produce: the phenomenon, ranked hypotheses, the cheapest disproof for
each, and the current behaviour of the code you believe is at fault — quoted, with
`path:line`.

Where the expected behaviour is genuinely unstated, derive it from the comments, the
neighbouring behaviour and the domain, write it as one explicit assumption, and carry that
sentence verbatim into the plan, the PR body and the ticket comment. Do not stall on it, and
do not silently pick one.

### 2c Plan (PLAN)

- `tiny`: inline plan — leaves, files, AC per leaf.
- `normal`: a light Maestro task from the ticket, AC drawn from its acceptance behaviour,
  contract listing the paths you will touch.
- `heavy`: `/plan-hierarchically`, mission + execution overlay, then continue.

Every leaf needs paths, an acceptance criterion, and the CI gate that proves it.

**The coverage leaf is mandatory.** A fix ships with a test that fails before it and passes
after — extend the existing test that walks this path, else add one beside its neighbours
(an end-to-end spec for a user journey, a unit test for a unit of logic; say which and why).
You cannot watch it fail locally in a light worktree, so state in the PR body why it fails on
`origin/$BASE_BRANCH` (the assertion and the line it contradicts). CI shows it passing with
the fix. If you cannot say why it would fail first, you have not understood the bug yet.

### 2d Execute (EXECUTE)

State the approval once:

> Plan approved under `ticket-lifecycle` (invocation = human gate, PROTOCOL rail 3 single-pass).

Implement contracted paths only via `ctx_patch`. Amend the contract if scope legitimately
grows; do not smuggle drive-by refactors past it. Execute **all** leaves: partial delivery is
a stop condition, not a milestone. No local gates (rule 3).

### 2e Review (REVIEW)

A reading pass: falsify the diff against the ticket's acceptance behaviour, not against your
plan. Fan out `id-review-lens` (ac, correctness, scope, tests) when the diff is more than a
couple of files. FAIL → back to EXECUTE with a concrete fix list. If `origin/$BASE_BRANCH`
moved while you worked, `git fetch origin "$BASE_BRANCH" && git rebase "origin/$BASE_BRANCH"`
before pushing.

## Stage 3 — PR, auto-merge, rundown on the ticket

Commit in the repo's shape — `type(scope): summary (#<n>)`, a body explaining the *why*, then
the trailers the repo uses. Write the message, the PR body and the ticket comment to files
under `.tmp/tickets/<n>/` rather than heredocs: the shell guard reads words such as "find"
inside a quoted message as commands.

```bash
git -C "$WT" commit --no-verify -F .tmp/tickets/<n>/commit-msg.txt
git -C "$WT" push --no-verify -u origin <type>/gh-<n>-<slug>
cd "$HOME_TREE"
gh pr create --repo "$BOARD_REPO" --base "$BASE_BRANCH" --head <type>/gh-<n>-<slug> \
  --title "<type>(<scope>): <summary> (#<n>)" --body-file .tmp/tickets/<n>/pr-body.md
gh pr merge <pr> --repo "$BOARD_REPO" --auto --squash     # never --admin
```

The PR body: prose first (what changed, what is deliberately untouched, the assumption from
2b, why the new test fails without the fix), then **`Refs #<n>`, never `Closes`/`Fixes
#<n>`**. A closing keyword closes the issue on merge, and a board's "Item closed" workflow then
moves the card to Done — skipping Deployed and racing this skill. The reporter closes the
ticket after retesting.

Two auto-merge refusals are normal: **"Auto-merge is not allowed for this repository"** —
drop `--auto`, `watch-pr.sh` merges on green; **"Pull request is in clean status"** — it is
mergeable now, so `gh pr merge <pr> --squash`. Never pass `--admin`.

Post the rundown, then move the card:

```bash
gh issue comment <n> --repo "$BOARD_REPO" --body-file .tmp/tickets/<n>/ticket-comment.md
bash $S/board.sh move <n> 'In Review|Review|PR'
```

The rundown is for the reporter, who may not be an engineer. Five parts, short: **PR** (the
link, first line) · **Diagnosis** in their vocabulary · **Change** — what now happens instead
· **Assumptions** — every expected-behaviour call you made, easy to correct · **Verification**
— what CI ran, and what they should do to confirm. No mode names, no tracker jargon.

## Stage 4 — Wait for the merge

```bash
bash $S/watch-pr.sh <pr> --interval 30 --timeout-min 45
```

Run it through `ctx_shell` with `run_in_background: true` and `timeout_ms: 3000000`, then poll
with `background_action: "status"`. Only exit `0` continues.

| Exit | Meaning | What you do |
|---|---|---|
| `0` | merged | continue |
| `1` | red — failing logs in `.tmp/ci/pr-<pr>-run-<id>.log` | fix in `$WT`, commit and push with `--no-verify`, re-arm |
| `2` | timed out | re-arm once, then hand back |
| `3` | no checks ever appeared | check the workflow triggers; hand back |
| `4` | green, merge blocked for a human (`REVIEW_REQUIRED`, conflict, draft) | report it, **leave the card in In Review**, keep the worktree, stop — re-invoking resumes here |
| `5` | PR closed without merging | stop |

**This watch is the quality gate.** Every lint, type, test and coverage failure surfaces here
first, because nothing ran locally. On red, `ctx_search` the log for the failing assertion
rather than reading it whole, and check whether the same check already fails on the base
(`gh run list --repo "$BOARD_REPO" --branch "$BASE_BRANCH" --limit 5`): if it does, say so in
the PR and do not chase it. **Three red rounds is the limit**, then stop, post what you know
on the PR, and hand back. Never get to green by weakening the check — no skipped test, no
loosened assertion, no `continue-on-error`.

On merge, capture the squash commit:

```bash
MERGE_SHA=$(gh pr view <pr> --repo "$BOARD_REPO" --json mergeCommit --jq .mergeCommit.oid)
```

## Stage 5 — Clean up the worktree

```bash
cd "$HOME_TREE"        # not the main repo: the worktree lives under THIS checkout's .tmp/
bash $S/worktree.sh close <n>
```

`close` refuses (exit `1`) on uncommitted changes, or commits not on the remote that are not
on the base branch either — that is unpushed work, so report it rather than forcing. It never
deletes a branch. `worktree.sh gc` sweeps every ticket worktree whose PR is merged — run it at
the end of a session that ran several tickets, or after a crashed run.

The worktree is cleaned on a stop **after** the merge. On a stop **before** the merge it is
kept on purpose: it holds the work a human needs to look at.

## Stage 6 — Confirm the deploy, then Deployed

Merged is not deployed. `$DEPLOY_WATCH` waits until the target actually runs a commit that
contains the merge commit:

```bash
$DEPLOY_WATCH "$MERGE_SHA" [watcher flags]
```

- **Default (`bin/watch-fleet`, in Industrial/nixos-dotfiles):** waits until the fleet host
  runs a configuration built from a commit containing `$MERGE_SHA`, then runs the probe:
  `bin/watch-fleet "$MERGE_SHA" --host <host> --probe '<cmd>'`. Pick a probe that exercises
  the change.
- **`bash $S/watch-deploy.sh`:** a Coolify-deployed app. Asks the Coolify API on
  `$DEPLOY_SSH` for deployments, succeeds when the newest one containing the merge commit has
  `finished` and `/healthz` for `$DEPLOY_HEALTH_HOST` answers 200.

Every watcher shares one exit table:

| Exit | Meaning | What you do |
|---|---|---|
| `0` | Deployed and healthy | Move to Deployed, comment, finish |
| `1` | The deploy containing it **failed**, or the probe failed | Stop. Comment on the PR (not the ticket) with what failed; leave the card in In Review |
| `2` | Timed out | Re-arm once; second timeout → hand back with the last line it printed |
| `3` | Host / API unreachable | Stop; the host, key or sudo is the problem, not the change |

A profile with no deploy step (a library, docs) sets `DEPLOY_WATCH=true` and says so in the
comment.

On `0`:

```bash
bash $S/board.sh move <n> 'Deployed|Staging|On Staging|Released'
gh issue comment <n> --repo "$BOARD_REPO" --body "Deployed${DEPLOY_URL:+ to $DEPLOY_URL} in \`${MERGE_SHA:0:9}\` (PR #<pr>). Ready to retest."
```

Then report: ticket, PR, merge sha, the watcher's line, the board move, and any assumption
from the rundown still awaiting the reporter. **Do not close the ticket.**

---

## Many tickets at once

Light worktrees exist to make this cheap: one subagent per ticket, each in its own
`.tmp/worktrees/gh-<n>`, all running Stages 0–6 concurrently.

- **The orchestrator does the board work first, serially:** preflight (`board.sh check`
  once), assignment, and the Ready-column triage. It skips tickets assigned to someone else
  unless told otherwise. Each subagent then owns exactly one ticket, its worktree and its PR.
- **Brief each subagent with the profile env and the light-worktree rules verbatim** (no
  install, no dev shell in the worktree, `--no-verify`, `gh` from the main checkout).
- **Overlapping tickets** (same files) go to one agent, sequentially, or the second PR is cut
  after the first merges.
- **Deploys are shared.** A later deploy can contain several tickets; every watcher accepts a
  deployed commit that *contains* the merge commit. Let each agent run its own Stage 6, or
  have the orchestrator watch the last merge once and move every card it contains.
- **Stop conditions stay per ticket.** One ticket stopping for a human does not stop the others.
- Finish with `worktree.sh gc` from the main checkout.

## Access — why Stage 0 can fail with exit 10

GitHub Projects (v2) is only reachable with the classic OAuth scope `project` (`read:project`
to read). The default `gh auth login` does not grant it, so the API answers
`INSUFFICIENT_SCOPES`. One-time fix, by a human, in a terminal:

```bash
gh auth refresh -h github.com -s project      # browser device flow; keeps existing scopes
gh auth status                                 # Token scopes now include 'project'
```

On an organisation board the account also needs **Write** on the project itself — org
membership alone gives Read by default (Project → ⋯ → Settings → Manage access). For an
unattended host use a fine-grained PAT owned by the board's account: *Projects: Read and
write*, plus *Contents, Issues, Pull requests: Read and write* and *Actions, Checks: Read* on
`$BOARD_REPO`. Export it as `GH_TOKEN` (or `BOARD_GH_TOKEN` when it serves the board only).

## Stop and ask the human

- `board.sh check` exits `10` — the token cannot see the board.
- The card is not in Ready at Stage 0.
- No column matches Deployed.
- Working tree carries unrelated changes — never fold someone else's work into your commit.
- The fix requires a data migration, deletes data, touches secrets/auth boundaries, or breaks
  a public API.
- The ticket, after ingest *and* research, has no derivable expected behaviour — genuinely
  contradictory requirements, not merely an unfilled template.
- The lane turns out to be `heavy` and the plan wants more than one PR.
- `watch-pr.sh` exits `3`, `4` or `5`; three red CI rounds; the deploy watcher exits `1`, `3`,
  or `2` twice.
- `worktree.sh close` refuses.

Everything short of those: decide, state the assumption, keep going.

## Failure modes

| Symptom | Cause | Fix |
|---|---|---|
| `gh: command not found` | outside the repo's dev environment | run through its wrapper from the main checkout, or `nix shell nixpkgs#gh --command …` |
| Screenshot "unreadable" | you tried `ctx_read` on a `.png` | native `Read` — the routing hook allows image paths through on purpose |
| `ctx_shell` refuses your download | write-doctrine guard hits `curl -o` and redirects | run `ingest-ticket.sh`; never inline the curl |
| Write denied `[ID:<MODE>] blocks this write` | editing outside EXECUTE/SHIP | advance the mode; never shell around the ban |
| PR opened against the wrong base | assumed GitHub's default branch | `--base "$BASE_BRANCH"`, always |
| Entering the dev shell modified a file you never touched | a shell-entry hook ran a formatter over the tree | `git checkout -- <file>` before committing — unless the format check fails on the base too; then carry the fix as its own `style:` commit and say why |
| Every commit/push in every checkout fails after cleanup | dev-shell entry in the worktree re-installed the shared hooks with `--config=<worktree>/…` | `worktree.sh close` repoints them at the main checkout; for a worktree removed by hand, `sed -i 's#<wt>/#<main>/#' "$(git rev-parse --git-common-dir)"/hooks/*` |
| A watcher "succeeded" but the PR is still open or the deploy unconfirmed | its output was piped (`… \| tail`), so the exit code you saw is `tail`'s | redirect to a log and `echo "exit=$?"`; the exit tables only hold for the script's own code |
| CI red after a long run with no failed step; "The hosted runner lost communication" | the runner died, not a test | `gh run rerun <run-id> --failed` once and re-arm; counts toward three red rounds only if it recurs |
| `gh pr checks` exits 8 | checks still pending, not a failure | keep watching; that is what `watch-pr.sh` does |
| Attachment row says `DOWNLOAD-FAILED` | link expired or the asset needs a session cookie | ask the reporter to re-attach; do not guess the content |
| Card jumped to Done on merge | PR said `Closes #n` | use `Refs #n`; move the card back to Deployed after the deploy |
| `move` exit 3 on In Progress / In Review | board has no such column | log it and carry on |
| Deploy watcher sits at "no deployment contains …" | the deployer skipped a tick (deploy in flight) or is stopped | report it; do not trigger deploys yourself |
| Deploy watcher exit 3 | `sudo -n` or the SSH key is not available to this session | hand back; never prompt for credentials |
