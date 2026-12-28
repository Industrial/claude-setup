---
id: id-v-ecosystem
name: id-v-ecosystem
description: >-
  Context for building on Tom's id_v ecosystem: the agent stack (vpilot,
  vatlas, vagent, vgateway), id_vbdd BDD trees and change files, id_vcov
  coverage, equilibrium releases, and the repo conventions. Use before
  creating, changing or testing any Industrial/id_v* repo or tool, or adding a
  tool that talks to the stack.
tags: []
related_skills: [designing-with-id-effect, id-effect, fleet-rust-tooling]
---

# id_v ecosystem

The full reference is `docs/ecosystem/id-v-ecosystem.md` in Industrial/nixos-dotfiles (`/home/tom/.dotfiles/docs/ecosystem/id-v-ecosystem.md`). Read it before larger work. This page holds what you need on every task.

## The parts

| Repo | Role | Build against |
|---|---|---|
| id_vpilot | Daemon driving Claude Code TTY sessions (host / microVM), graph, API, mesh | `vpilot` CLI, `$XDG_RUNTIME_DIR/vpilot/api.sock`, graph `ws://127.0.0.1:7817` (token in `…/graph.token`), mesh udp 7818 |
| id_vatlas | `vatlas`, the native graph UI (Blitz, CPU renderer; never `--gpu` on drakkar) | window, `vatlas --act … --on HOST/ID`, `--screenshot`, `--test-driver` (NDJSON) |
| id_vagent | A microVM slot per session; `--export` brings the branch back | `vagent run --slot N --branch B --repo URL` |
| id_vgateway | The VMs' LLM gateway on the operator's live login | 10.233.N.1:3129 |
| id_vbdd | BDD library + `vbdd`: interaction model, typed trees, change files, model coverage | `Driver` / `DriverFactory` capabilities, DSL |
| id_vcov | `.vlt` line coverage from llvm-cov via `.rs.map`; no exclusions | `id_vcov check --lcov F`, `coverage.toml` (`min`) |
| equilibrium | Keeps dependees on latest releases; release PRs | repos listed in `hosts/drakkar/configuration.nix` |

The nixos-dotfiles repo pins each tool to a release tag (`flake.nix`), and vdeploy deploys merges to main: muninn first, then drakkar and mimir.

## Rules for every id_v change

1. **Voltaic + id_effect only**: a single crate, flat `src/*.vlt`, `voltaic-driver =3.1.0`. Put every impure edge (PTY, socket, clock, GPU, VM) behind a capability with a test Layer.
2. **Spec first.** New behaviour starts as a change file `changes/NNNN-slug.vlt` plus its scenarios in `spec/features/<area>.vlt`. They run expected-fail until implemented; a pass while still expected-fail is an error.
3. **Every way in is in `spec/model.vlt`**, and a lint keeps it equal to the source. A new handler, event, timer, animation or CLI flag needs a model entry and a scenario.
4. **Bars:** `vbdd coverage` at 100% of the model's entries, (entry, state) pairs and keyframes; `id_vcov` at 95% or more of `.vlt` lines, with no exclusions.
5. **Run:** `devenv shell -- check`, `-- bdd`, `-- coverage`. Do local builds until done, then one PR; CI confirms.
6. **Release:** merge equilibrium's release PR. crates.io needs `bin/with-devenv bin/secret-to-github crates-io-token CARGO_REGISTRY_TOKEN Industrial/<repo>`.
7. **Add a new repo to equilibrium's list and pin it in `flake.nix`.** A host-facing tool gets a feature under `features/…` with an assay. Host facts go in `common/fleet.nix`.

## Working rules on Tom's machines

- Agent work runs as **vpilot sessions** that Tom can see in vatlas: `vpilot start DIR --branch B --backend host`, then `vpilot send ID "brief"`.
- Run every build as `systemd-run --user --scope -q --slice=agents.slice -p MemoryMax=6G -p MemorySwapMax=0 -- <cmd>`, with `CARGO_BUILD_JOBS=8`. Use your own small `CARGO_TARGET_DIR` (`CARGO_INCREMENTAL=0`, no debug info) and delete it after merging. Check `free -g` and `df -h /home` first.
- **Never:**
  - sudo or system restarts on hosts;
  - reading credential files (a guard refusal is final);
  - deleting branches;
  - disturbing mimir's `trader` processes.
- gh for Industrial/*: `GH_TOKEN=$(gh auth token --user Industrial)`.
- Restarting the vpilot service ends every session; `vpilot resume ID` continues one.
