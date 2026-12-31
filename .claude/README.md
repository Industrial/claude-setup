# Claude Code harness

What this layer does, and why each piece exists. Cursor and Hermes read the same conventions
from `AGENTS.md` and `.cursor/`; this layer adds the enforcement Claude Code can do and the
other two cannot.

This directory is the payload of the `features/ai/claude-code` dotfiles feature. Once
`bin/link-files-nixos` has run, `~/.claude` is a symlink to it and this is the system-wide
harness — the same relationship `features/ai/hermes-agent` has with `~/.hermes`.

## Where things live

The enforcement layer is packaged as a plugin so a second repository can install it instead of
copying it:

```
harness/
  .claude-plugin/marketplace.json  makes this directory a marketplace
  plugins/id-workflow/             the plugin — one copy of every script
    .claude-plugin/plugin.json
    hooks/hooks.json               the only hook wiring
    hooks/*.sh                     guards, mode state, formatter, verification gate
    agents/id-*.md                 the five tool-scoped subagents
    statusline.sh
settings.json                      permissions, statusline, plugin declaration, skillOverrides
mcp.json                           the MCP servers, all Nix-installed binaries (see "MCP servers")
commands/                          only what has no skill of the same name (/mcp-debug)
skills/                            every skill, one tree, 48 of them
skills.manifest                    which of them carry a description in the roster
```

One level up, in the feature itself:

```
bin/link-files-nixos   makes ~/.claude point here
bin/vendor-skills      rebuilds the skill trees from their sources
bin/check-payload      the invariant suite — run it before the switch
collisions.tsv         which copy wins when two sources share a skill name
renames.tsv            source directories whose basename is a bad skill name
```

`check-payload` is referenced here and by `skills.manifest` but does not exist in this payload;
nothing currently enforces the roster budget automatically.

`settings.json` carries none of the plugin's hooks (only vctx's, vrun's and vcheck's, see "Routing"); `extraKnownMarketplaces` and `enabledPlugins` declare
the plugin instead. Claude Code does **not** auto-install a declared plugin
([#23737](https://github.com/anthropics/claude-code/issues/23737), closed as a duplicate of a
not-planned bug), so the plugin has to be installed once by hand. Until it is, there are no
rails at all — that is the cost of the single-mechanism wiring.

The `/id*` playbooks are skills (`skills/id/`, `skills/id-<mode>/`), not commands. Until 2026-12-26
each existed as a command and as a thin skill, and **a skill wins over a command of the same name**, so
the detailed commands (the four-lens review among them) never ran. There is one text per mode now, and
`test-hooks.sh` fails when a command is shadowed again (nixos-dotfiles#947).

## MCP servers

Every server in `mcp.json` is a **binary that a Nix feature installs**, so its version is
locked by the dotfiles flake (and moves only through a reviewed lock bump). No package runner
fetches a floating version at session start. `bin/check-mcp-pins mcp.json` enforces this (no
`@latest`, no `npx`/`bunx`/`uvx` package without an exact version, no command given as a
path), and `test-hooks.sh` runs it (claude-setup #7).

| Server | Command | Source (Industrial/nixos-dotfiles) | How the version is locked and updated |
|---|---|---|---|
| vctx | `vctx mcp` | `rust/tools/vctx` (our own, Voltaic + id_effect), installed by `features/ai/vctx` | Built from the flake's source and its `Cargo.lock` |
| vscript | `vscript mcp` | Industrial/id_vscript, installed by `features/ai/vscript` (#1061) | Tag-pinned flake input, moved by equilibrium |
| context7 | `context7-mcp` | `features/ai/context7/package.nix` | Fixed hash in `package.nix` |
| maestro | `maestro` | `features/ai/maestro/package.nix` | Fixed hash in `package.nix` |
| searxng | `mcp-searxng` | `features/ai/mcp-searxng/package.nix` | Fixed hash in `package.nix` (was an unversioned `bunx mcp-searxng`) |
| vweb | `vweb mcp` | Industrial/id_vweb, installed by `features/ai/vweb` (#1067) | Tag-pinned flake input, moved by equilibrium |
| vdocs | `vdocs mcp` | Industrial/id_vdocs, installed by `features/ai/vdocs` (#1066) | Tag-pinned flake input, moved by equilibrium |
| vdap | `vdap mcp` | Industrial/id_vdap, installed by `features/ai/vdap` (#1070) | Tag-pinned flake input, moved by equilibrium |
| vmem | `vmem mcp` | Industrial/id_vmem, installed by `features/ai/vmem` (#1068) | Tag-pinned flake input, moved by equilibrium |
| vedit | `vedit mcp` | Industrial/id_vedit, installed by `features/ai/vedit` (#1060) | Tag-pinned flake input, moved by equilibrium |
| vrun | `vrun mcp` | Industrial/id_vrun, installed by `features/ai/vrun` (#1062) | Tag-pinned flake input, moved by equilibrium |

The agent toolbelt (nixos-dotfiles#1072) went in additively: its servers sat beside the built-ins, with
only their read-only tools allowed (vdocs `search`, `item`, `index`; vmem `recall`, `lint`; vdap
`stack`, `vars`). A tool takes over a built-in once a same-tasks replay shows it no worse; then the
built-in is denied, the tool is allowed, and one claude-setup commit does both, so reverting it is the
way back.

Take-overs, one commit each:

- **vedit** (2026-12-30) denies Read, Edit, Write, MultiEdit and NotebookRead and allows
  `mcp__vedit__read`, `edit`, `write` and `symbol` (NotebookEdit stays). Its write tools get the same
  rails as Edit and Write: the plugin runs `guard-write-paths.sh`, `guard-id-mode.sh` and
  `format-after-edit.sh` on `mcp__vedit__(edit|write|symbol)` (a `symbol` with op `show` is a read and
  passes them), and vcheck runs after them. vctx's PostToolUse re-read stub keys on native Read and is
  dormant while Read is denied; vedit keeps its own views per session instead. It stays wired for the
  way back.
- **vrun** (2026-12-30) denies Bash and allows `mcp__vrun__run`, `jobs`, `wait`, `output` and `kill`.
  The `Bash` deny also removes Monitor (Claude Code drops it when a rule denies Bash); a watch is a
  background `run` and `wait`/`output` on the job, polled, with no push of each line. vrun applies the
  `Bash(...)` rules of every settings file to each command itself (a whole-tool `Bash` deny is read as
  this switch, not as "deny every command"); an ask goes to the user as an MCP elicitation form, and is
  refused where nobody can answer (`claude -p`). Every Bash hook runs on `mcp__vrun__run` with the same
  semantics: the vctx credential guard (matcher `mcp__.*`, and vrun runs it again on the command as a
  Bash call), `guard-bash.sh` (branch-deletion ban, unbounded reads, devenv rule), and `vrun hook
  pre-tool-use`, which for `mcp__vrun__run` leaves the session's permission mode for the server
  (shift+tab is seen per call). The id-* agents get the vrun tools instead of Bash. Bash's hooks and
  `Bash(...)` rules stay for the way back: revert this commit.

### Routing: vctx and vrun (Industrial/nixos-dotfiles#355, #661, #662)

Prose did not route. With "mandatory" rules in three files, 15% of read, search and list calls went
through vctx in December 2026 and the rest were Bash `cat`, `grep` and `ls`. So hooks **rewrite** the
call; a refusal would cost a round trip that re-reads the whole context.

| Hook in `settings.json` | Does |
|---|---|
| `vctx hook pre-tool-use --rewrite` | The credential guard (see "Credentials"); then a plain read, search or listing in Bash becomes the vctx command |
| `vctx hook post-tool-use` | A native Read of an unchanged file already in context answers in one line, never twice in a row (dormant while Read is denied, see "MCP servers") |
| `vctx hook pre-compact` | Forgets what was read, so the first Read after a compaction is whole |
| `vrun hook pre-tool-use` | The output of build, test and git commands is piped through `vrun filter`, which removes progress noise, keeps every error, and saves the full output when it left something out (Bash, for the way back); on `mcp__vrun__run` it changes nothing and leaves the session's permission mode for the server |
| `vcheck hook post-tool-use` | After Edit, Write, MultiEdit or a vedit tool, the new diagnostics on the changed lines come back as context; nothing new, no output (#1064) |

Both rewrites pass through anything they cannot translate exactly. For vctx that is most reads: of 29,556
Bash calls in the transcripts 10,624 start with a reader and 1,137 are plain; the rest are pipes and
compound commands. So the hook reaches about 4% of Bash calls, and the credential guard all of them.

A rewritten call is judged by permission rules in its new form. A rule such as `Bash(cat *)` in `deny` or
`ask` no longer matches a rewritten `cat`; write such rules for `vctx read` too. The credential
guard is not affected: it runs before the rewrite, on the original command.

Retired, each with one way back (revert the claude-setup commit, enable the dotfiles feature):

- **roam-code** (#661): vctx's code index answers its questions.
- **lean-ctx** (#662): its reads went to vctx, its shell compression to vrun, its writes to native Edit
  and Write (a `ctx_patch` result echoed the diff and was 17 times as long). It was lossy (20 of 729
  grep hits, `git log` without authors) and refused commands outside its allowlist. It is also in
  `disabledMcpjsonServers`, because every start of its server writes its hooks into `settings.json`.
- **WebFetch and WebSearch** (nixos-dotfiles#1072): denied, vweb `fetch` and `search` took over. The
  credential hook judges a `fetch` URL as it judged WebFetch's (`file:` URLs into the list are
  refused). Claude Code's built-in `web-fetch` subagent is not ours and is WebFetch-only, so it cannot
  fetch while WebFetch is denied; call vweb `fetch` directly.


Removed on 2026-12-01: `playwright` (`bunx @playwright/mcp@latest`) and `questdb`. Neither was
registered on any host. Projects that use them declare them in their own `.mcp.json`.

## Plugins

`settings.json` declares which plugins are enabled and where they come from
(`extraKnownMarketplaces`). The plugin caches (`plugins/cache/`, `plugins/marketplaces/`) and
Claude Code's install state (`installed_plugins.json`, `known_marketplaces.json`,
`install-counts-cache.json`) are **not tracked** (claude-setup #8). They are fetched third-party
content and hold machine paths, which don't belong in a public repo.

After a fresh clone, or right after moving an existing checkout past the commit that untracked
them (git deletes the formerly tracked cache files on that update), run:

```bash
.claude/bin/bootstrap-plugins          # reinstalls every plugin enabled in settings.json
```

`id-workflow` installs from the local `industrial` marketplace (`.claude/harness`), with no network.

**Language servers are off** (`pyright-lsp`, `typescript-lsp` and `rust-analyzer-lsp` are all
`false`), in line with `CLAUDE.md`'s "no language server": code understanding is vctx's code index.
To bring one back for a project, flip its `enabledPlugins` key to `true`.

## Design premise

Cursor enforces workflow with prose the agent agrees to follow. Claude Code has three mechanisms
prose does not: **PreToolUse hooks** (deny the tool call), **subagents with tool allowlists**
(remove the capability), and a **statusline** (make state visible). So the ID workflow port is not a
transliteration of the Cursor pack — it converts that pack's soft rails into hard ones and reads the
playbooks from `skills/id-*/SKILL.md`.

## Hooks

| Hook | Event | What it does | Escape hatch |
|---|---|---|---|
| `guard-bash.sh` | PreToolUse (Bash, vrun `run`, vscript `run`) | Blocks git branch deletion (never bypassable, in vscript scripts too) and unbounded reads; in a devenv project, requires `bin/with-devenv` (or `devenv shell --`) in front of toolchain commands, judged by command position; vrun's `run` gets all of it, vscript's only the ban | routing only |
| `guard-write-paths.sh` | PreToolUse (writes) | Confines every write to the working tree; redirects scratch to `.tmp/` | `CLAUDE_ALLOW_OUTSIDE_WRITES=1` |
| `guard-id-mode.sh` | PreToolUse (writes) | Enforces the ID write ban for the current mode | `CLAUDE_ALLOW_ID_WRITES=1` |
| `id-mode-from-prompt.sh` | UserPromptSubmit | Sets ID mode when you type `/id…`, parses `lane:` and `tsk-` | — |
| `session-scratch-dir.sh` | SessionStart | Creates `.tmp/` and overrides the harness `/tmp` scratchpad instruction | — |
| `session-id-context.sh` | SessionStart | Re-injects mode/lane/task after resume or compaction | — |
| `format-after-edit.sh` | PostToolUse | Formats what was just edited | — |
| `stop-verify-gate.sh` | Stop | Refuses to end a turn on code that does not parse, lint, check or pass the suite beside it | `CLAUDE_SKIP_STOP_GATE=1` |
| `vctx hook pre-tool-use` (vctx, wired in `settings.json`) | PreToolUse (reads, Bash, every MCP tool) | Refuses any call that would read a credential location of vctx's policy; see "Credentials" | none |
| `test-guard-bash.sh` | — | The suite for `guard-bash.sh` | — |
| `test-hooks.sh` | — | The suite for all of the above: `bash ~/.claude/harness/plugins/id-workflow/hooks/test-hooks.sh` | — |

Every hook above except one is restrictive — it denies a write, blocks a tool, confines a path.
`stop-verify-gate.sh` is the exception and the only one that closes a loop: it makes the session
verify its own work instead of asking it to. By the type of the files that changed:

| Changed | `lint` | `types` |
|---|---|---|
| `.ts`, `.js` and kin | `bun run oxlint` where defined | `bun run typecheck` where defined |
| `.nix` | `nix-instantiate --parse` | `assay run` on the `*.assay.nix` beside it |
| `.sh`, `.bash` | `bash -n` | |
| `.rs`, `.vlt` | | `cargo check` in the crate |

It judges the work tree the session is in (a linked worktree included), caches a green run per file
content, skips recon modes, and hands control back after three blocks on an unchanged tree. A missing
tool or one that takes over `CLAUDE_STOP_GATE_TIMEOUT` (120) seconds lets the turn end. It is deliberately not wired to `definitively run pre-commit`: those programs contain
`llm:` nodes that would spawn a nested Claude to grade this one. Tests are an opt-in tier —
`CLAUDE_STOP_GATE=lint,types,tests` — because a gate slow enough to annoy gets switched off.
Set `CLAUDE_STOP_GATE_DEBUG=1` to trace cache hits.

Hooks are snapshotted at session start. After editing one, restart Claude Code (`/hooks` shows what
is currently loaded).

## ID workflow

State lives in `.tmp/id/state.json` — mode, lane, claimed task — and is the single source of truth
for the guard, the statusline, and session re-injection. No state file means ID is disengaged and
nothing is restricted; a session that never types `/id` behaves like an unhooked one.

```
/id            enter ORIENT and auto-route
/id-orient   /id-research   /id-plan   /id-execute   /id-review   /id-ship
bash ~/.claude/harness/plugins/id-workflow/hooks/id-state.sh show | set <MODE> [--lane L] [--task T] | clear
```

What each mode may write — enforced, not requested:

| Mode | Writable |
|---|---|
| ORIENT, RESEARCH | `.tmp/**` |
| PLAN | `.tmp/**`, `.maestro/**` |
| REVIEW | `.tmp/**`, `.maestro/**` |
| EXECUTE, SHIP | anything in the working tree |

Known limit: the ban covers file-write **tools**. Shell command strings are not inspected, so
a `sed -i` would slip through. That was a deliberate scope decision, not an oversight — guarding
arbitrary shell reliably is harder than the hole is wide.

## Subagents

| Agent | Model | Writes | Use in |
|---|---|---|---|
| `id-researcher` | inherit | none | ORIENT, RESEARCH — fan out per subsystem or hypothesis |
| `id-architect` | inherit | planning artifacts | PLAN — run several on competing framings |
| `id-implementer` | inherit | code | EXECUTE — one self-contained leaf each |
| `id-reviewer` | inherit | evidence | REVIEW, SHIP — adjudicates, cannot patch |
| `id-review-lens` | haiku | none | REVIEW — four in parallel: ac, correctness, scope, tests |

The read-only ones are read-only in their tool list, so the mode's write ban holds even if a prompt
tries to talk them out of it. They have Bash for git and the gates; that is prose, not a lock.

## Commands

`commands/` holds only `/mcp-debug`. Every other `/name` is a skill. Do not add a command with the name
of a skill: it would never run.

## Skills

Every skill is here as real content — 48 of them in **one tree**, `skills/`, vendored from four
sources. None are symlinks and none need `.cursor/` or `.hermes/` to be present.

Nothing moves. There is no `skill-library/` directory and no sync script. Both existed to
reconcile `.cursor/skills` and `.hermes/skills` into a roster; those source trees are gone, so
the machinery that merged them went too.

What is still rationed is the **roster**: Claude Code loads every listed skill's name and
description at session start, and that listing is finite.

**The budget is characters, not entries.** The roster is a concatenation of every name and
description, and it is *truncated*, not trimmed entry-by-entry: it stops mid-word and everything
after the cut arrives as a bare slug. Measured at 81 entries / 26,629 chars, the cut landed
around position 73 — `scrutinize` (505 ch) and `system-design` (700 ch) arrived bare while `tdd`
at position 78 survived on a 75-char description. The ceiling sits near 21,000 chars. An earlier
note here claimed a 90-*entry* ceiling enforced by `check-payload`; both were wrong — that script
has never existed in this payload, and 90 short descriptions fit where 81 long ones did not.

Membership is a **flag, not a location**:

- **On the roster** — named in `skills.manifest`. Description loaded at session start,
  auto-invocable. 9 entries.
- **Off the roster** — `"user-invocable-only"` in `settings.json` under `skillOverrides`. Still
  installed, still `/name`-invocable, still readable by path; it simply does not spend roster
  budget. 38 entries. Search the tree with `grep -l -i <topic> .claude/skills/*/SKILL.md`.
- **Deleted** — 33 skills that taught general software craft the model already performs natively:
  commit conventions, rebase and merge resolution, ADR format, clean/hexagonal architecture, DDD
  theory, generic React and Playwright guidance, design taste. See `skills.manifest` for the bar.
  On 2026-12-26 a further 178 went: every skill no transcript on disk (2026-11-20 onwards, 1,045
  transcripts) had invoked, by Skill tool or slash command, except the `id-*` and `maestro*` rails
  and the three practices added that day. Git history has them; restore one with
  `git checkout <commit>^ -- .claude/skills/<name>` and give it a manifest or override entry.

**Identity is the directory name, not the frontmatter `name:`.** 28 skills disagree between the
two — `dev-caches-cleanup` declares `linux-dev-caches-cleanup`, the `id-effect-*` family declares
`id_effect-*`. Key both `skills.manifest` and `skillOverrides` on the directory name, or the
override silently fails to match and the skill quietly keeps its roster slot.

Promote by adding the directory name to `skills.manifest` and deleting its `skillOverrides`
entry; demote by the reverse. Both files, every time — that pairing is the only invariant, and
nothing on disk changes either way.

No file carries a generated list of skills. An embedded index goes stale the moment a skill is
added or renamed; reading the tree is always correct.

## Vendoring, and the fork it creates

The skills came from `~/.dotfiles/.cursor/skills` (191), the hermes tree (79), `~/.maestro/skills`
(6) and the pre-dotfiles `~/.claude` (2) — 278 `SKILL.md` files, 262 unique names after dedupe.

They are copied, not linked, because this payload is the primary AI setup and has to work in any
repository, including ones with no `.cursor/` checkout. The consequence is worth stating plainly:

**`.cursor/skills` is a git submodule pointing at `github.com/Industrial/cursor-setup`, and
copying 191 skills out of it forks them.** Upstream changes no longer arrive on their own. The
refresh path is `bin/vendor-skills`, which re-runs the whole vendoring; it is the reason the
vendoring is a script rather than a one-off `cp -r`. What should happen to `.cursor/skills` in
the long run — become downstream of this payload, or be retired — is still open.

Two smaller consequences:

- The six `maestro-*` skills are **generated** by the maestro CLI into `~/.maestro/skills/`.
  Vendoring captured them at a point in time; they will go stale when maestro updates. Re-run
  `bin/vendor-skills` after upgrading it.
- Some vendored skill bodies reference `.cursor/...` paths internally. Those references were not
  rewritten — 229 skill bodies is a separate job — so a skill may occasionally point at a path
  that does not exist in the current project. The `.cursor/skills/...` paths some bodies cite are
  already dead: skills live at `.cursor/.claude/skills/`, and `.cursor/skills/` does not exist.
- **Nested `SKILL.md` files sit inside other skills**, and that is deliberate. `id-effect` is a
  collection whose body links its parts by relative path (`id_effect-fundamentals/SKILL.md`), so
  the parts have to travel with the parent. Those same parts are also vendored as top-level
  skills — `id-effect-fundamentals` — so they are findable by name. The content exists twice.
  Claude Code only scans one level deep, so the nested copies never reach the roster, and
  `bin/vendor-skills` rewrites both from the one source on every run. Editing the payload by hand
  is what would make them diverge — edit the source and re-vendor instead.

Name conflicts are resolved by two files rather than by copy order. `collisions.tsv` records
which copy wins when two sources ship different skills under one name, with the reasoning.
`renames.tsv` fixes source directories whose basename would be a useless roster entry — a
mikro-orm skill living in `entities/`, a playwright one in `pom/`. Names stay plain: no
`cursor-` or `hermes-` prefixes, ever.

```
bin/vendor-skills             apply
bin/vendor-skills --dry-run   report, write nothing
bin/vendor-skills --check     fail if the payload is missing a source skill
bin/check-payload             every invariant above, asserted
```

## Statusline

`statusline.sh` renders `[ID:MODE] lane:… · task · branch · ±dirty`, colour-coded by how much the
mode permits (green recon, yellow planning, cyan write-enabled). With ID disengaged it falls back to
model and branch. It reads one JSON file and two git plumbing calls — never call `maestro` from it,
that costs ~200 ms per render.

## Credentials: denied on every read path

No agent tool reads a credential (claude-setup #5). There is one list, vctx's built-in policy
(nixos-dotfiles `rust/tools/vctx/src/policy.vlt`, #660; `vctx policy` prints it with the
host's additions). It covers:
- `~/.ssh` and `~/.gnupg`;
- age and sops keys;
- private keys anywhere (`id_*`, `*.key`, `*.pem`, `*.p12`, `*.age`);
- `~/.config/gh` and `~/.netrc`;
- registry and cloud tokens;
- agent tokens and state (`.credentials.json`, `~/.claude.json`, vctx's audit log);
- `.env` and `.env.*` anywhere;
- decrypted secrets (`/run/secrets*`, `/run/agenix*`, `/var/lib/sops-nix`, `*.decrypted*`) and `/etc/shadow`;
- keyrings, browser profiles and chat-app profiles.

Committed env templates (`.env*.example`, `.env*.sample`, `.env*.template`) are not credentials
(claude-setup #22). The sops-encrypted files in a repository's `secrets/` stay readable, because
they are ciphertext.

Three mechanisms enforce the list, because no one of them covers every route alone:

| Mechanism | Covers |
|---|---|
| `settings.json` `permissions.deny`: `Read(...)` rules, the output of `vctx export read-rules` | the file commands Claude Code recognises in Bash (`cat`, `head`, `sed`, ...); the reads Claude Code makes for itself (the Artifact tool uploading a page's files), which these rules gate; native Read, refused by a PreToolUse hook on `^Read$` that points at vedit (not a whole-tool deny, which also refused those own reads); native Grep and Glob, which vctx took over |
| vedit's own check (`judged` in id_vedit `src/live.vlt`, vctx's policy as a library) | every path `read`, `edit`, `write` and `symbol` open; `test-hooks.sh` checks that the hook refuses every `Read(...)` rule's location for vedit too |
| `vctx hook pre-tool-use`, wired in `settings.json` as a PreToolUse hook on `Read\|Grep\|Glob\|LS\|Bash\|Monitor\|WebFetch\|NotebookRead\|mcp__.*` | every word of a Bash or Monitor command; every path, URL and command argument of every MCP tool (vctx, vedit, git, fetch, ...); `file:` URLs; globs, `~`, `$HOME`, `..` and symlinks that reach the list; searches rooted at or above a listed directory |
| vctx's own tools (`read`, `search`, `tree`, `glob`) | every path they open, as spelled and as resolved; walks skip denied entries |

Permission rules can't see MCP arguments: a `mcp__server__tool(...)` rule is dropped at load. Without
the hook, an MCP shell or read tool would reach `~/.ssh` unhindered. `test-hooks.sh` checks three things:
- each route is denied against a fake home with planted fake credentials, by running
  `settings.json`'s own hook command;
- the `Read(...)` rules equal `vctx export read-rules`;
- the hook's matcher covers every read tool.

CI installs a vctx pinned by `VCTX_REV` in `hook-tests.yml`.

The hook is wired in `settings.json`, not in the plugin. The plugin that runs is an installed copy
that changes only on a plugin update, while `settings.json` is read from this checkout. The hook has
no escape variable, and it fails closed in four cases:
- vctx is missing (the shell's `|| exit 2`);
- the vctx policy file is broken;
- an MCP call's input does not parse;
- vctx answers anything but allow or deny.

**Rollout order:** a host must run a vctx that has `hook` before a claude-setup that calls it goes
live. An older vctx answers "unknown command", and the wiring turns that into a refusal of every call.

In command text (Bash, Monitor):
- An anywhere glob (`.env`, `*.key`, `id_rsa*`, ...) counts only when such a file exists, either
  here or under a directory the command `cd`s into. A word that names nothing can't leak anything,
  and command text is full of words like `.env.FOO` (a jq path) or `id_rsa` (a grep pattern).
- A quoted run of punctuation (the `.**` left over from markdown in a `printf`'d body) is prose,
  not a glob. Quoted strings and here-documents that hold `$(` or a backtick are code, and are
  checked.
- Home and absolute entries (`~/.ssh`, `/run/secrets`) are refused whether or not the file exists.

Path arguments of tools stay strict.

The template exceptions can't be expressed as native rules. Claude Code reads a `!` rule relative to
the working directory, so it carves nothing out of a `//` rule. Native Read of `.env.example`
therefore stays refused; the hook and vctx allow it.

What it does **not** stop:
- a path assembled at run time (a variable, an encoding, a script file that opens it) passes a
  textual check;
- MCP servers and hooks run with the operator's full access.

Only OS-level isolation closes that: the sandbox (claude-setup #6) for Bash, and per-session
microVMs (nixos-dotfiles #353) for everything. Anything an agent read before the list existed may
still sit in the saved full outputs of vrun (`~/.local/state/vrun`).

To add a location:
1. Add it to `builtin_deny` in vctx's `policy.vlt` and land that in nixos-dotfiles.
2. Regenerate `settings.json`'s `Read(...)` rules from `vctx export read-rules` and the sandbox's
   `credentials.files` from `vctx export sandbox`.
3. Bump `VCTX_REV` in `hook-tests.yml`.
4. Run `test-hooks.sh`.

For a single host, `~/.config/vctx/policy.json` adds globs that the hook and vctx enforce at run
time.
## Sandbox profile (opt-in, off by default)

Claude Code's Bash sandbox (bubblewrap + socat, declared by nixos-dotfiles#588) is available as
a **named profile**, not as the default (claude-setup #6). Start a session under it with:

```
~/.claude/bin/claude-sandboxed [claude args...]     # from inside a linked git worktree
```

The wrapper exports `CLAUDE_SANDBOX_PROFILE=strict` and `LEAN_CTX_DISABLED=1` and adds
[`sandbox/strict.json`](sandbox/strict.json) with `--settings`. The profile sets:

- **Strict mode.** `enabled`, `failIfUnavailable`, and `allowUnsandboxedCommands: false` (no
  unsandboxed retry, which bypass mode would otherwise grant without a prompt).
- **Network.** `strictAllowlist`: hosts off the allowlist are refused, not prompted. The
  allowlist is GitHub, the Nix caches, crates.io and npm.
- **Credentials.** `credentials.files` denies every literal location of vctx's policy
  (`vctx export sandbox`), plus `~/.claude/.credentials.json`, inside the sandbox.
- **Writes.** Beyond the working directory and `$TMPDIR`: `~/.cache/nix`, and the
  devenv state.
- **Excluded commands.** `git push *`, `gh *` and `bin/with-devenv gh *` run unsandboxed, with
  the operator's credentials. This is a documented hole until #354's GitHub App tokens.
- **Unix sockets.** `allowAllUnixSockets: true`. The seccomp filter is installed here, and
  `nix` needs the daemon socket.
- **Denied MCP tools.** mcp-debugger's launch tools: MCP servers run outside the
  sandbox, so these would be a way around it. Shell goes through native Bash in this profile.

**The vrun rewrite.** vrun's hook turns `git push` into `set -o pipefail; git push 2>&1 | vrun filter tools`. Under the sandbox that
defeats `excludedCommands`: the rewritten push runs sandboxed, and ssh fails. `claude-sandboxed` exports
`VRUN_DISABLED=1`, which hooks inherit, and the profile's `env` sets it too.

**Measured** on drakkar, 2026-12-01 (Claude Code 2.1.330): headless `claude -p` sessions, one
workload each, plus an interactive bypass session in a pty.

| Workload | Under the profile |
|---|---|
| a refused write (`touch ~/x`), headless and interactive | fails at once with `Read-only file system`, **no stall** |
| `/tmp` write | refused (use `$TMPDIR` or the repo's `.tmp/`) |
| reading a credential (`~/.ssh/…`) | `No such file or directory` |
| `curl` to a host off the list | refused by the proxy (403) |
| `git ls-remote https://github.com/…` | works |
| `nix eval .#…`, `nix build nixpkgs#hello` | works (needs `~/.cache/nix` writable and Unix sockets) |
| `bin/with-devenv assay run …` | works |
| `bin/with-devenv gh api user` (excluded) | works |
| commit inside a linked worktree | works |
| `git push` | works only with the vrun rewrite off (rewritten, it runs sandboxed and ssh fails) |
| `git worktree add` from a main checkout | **fails**: the main checkout's `.git` stays read-only even when listed in `allowWrite` |
| `ssh host …` | **fails**: inside the namespace the store-owned `ssh_config.d` has a "bad owner", and `~/.ssh` is denied |
| `git status` in the working directory | shows `.bashrc`, `.gitconfig`, `.profile`, `.vscode`, `.idea` … as untracked: the sandbox mounts protective placeholders there. They exist only inside the sandbox, but `git add -A` would stage them, so stage explicit paths |

The wave-1 stall (#6, "violations stall instead of failing") did not reproduce on any workload,
headless or interactive.

**Why it is not the default:**

- `git worktree add` from the main checkout and every `ssh` to a fleet host fail inside the
  sandbox. Those are the core of the dotfiles workflow. Excluding them (`ssh *`,
  `git worktree *`) would run them unsandboxed, and `git worktree add` runs hooks.
- MCP servers and hooks stay unsandboxed by design.
- `allowAllUnixSockets` reopens the Nix daemon. The operator is a trusted Nix user, so a
  sandboxed `nix build` can still escape (until nixos-dotfiles#342).

Per-session agent microVMs (nixos-dotfiles#353/#443) are the real boundary. This profile is a
stopgap for a session whose work fits inside it. Rollback: stop using the wrapper; the default
is untouched.
## Settings

`settings.json` is committed and shared. `settings.local.json` is per-machine and gitignored; keep
session-specific permission grants there, not in the shared file.
