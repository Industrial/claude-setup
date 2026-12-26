#!/usr/bin/env bash
# SessionStart: re-inject ID state so a resume or a compaction cannot drop the rail.
#
# Compaction is the real target. Mid-task the mode lives in .tmp/id/state.json
# and in the model's context; after a compact only the file survives, and an
# agent that has forgotten it is in PLAN will spend its next turns arguing with
# a deny message it does not understand. SessionStart fires with source=compact
# right after, which is the documented place to put context back.
#
# Silent when ID is disengaged.
#
#   stdout : {"hookSpecificOutput":{"hookEventName":"SessionStart",
#             "additionalContext":"..."}}
set -euo pipefail

cat >/dev/null   # drain stdin

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
state="$repo/.tmp/id/state.json"

[ -f "$state" ] || exit 0

mode="$(jq -r '.mode // ""' "$state" 2>/dev/null || true)"
lane="$(jq -r '.lane // ""' "$state" 2>/dev/null || true)"
task="$(jq -r '.task // ""' "$state" 2>/dev/null || true)"
[ -n "$mode" ] || exit 0

mode_lc="$(printf '%s' "$mode" | tr '[:upper:]' '[:lower:]')"

case "$mode" in
    ORIENT|RESEARCH) writes="nothing outside .tmp/" ;;
    PLAN)            writes=".maestro/** (plans: .maestro/missions/<slug>.plan.md), .tmp/** only" ;;
    REVIEW)          writes=".maestro/**, .tmp/** only" ;;
    EXECUTE|SHIP)    writes="contract-scoped paths in the working tree" ;;
    *)               writes="unknown" ;;
esac

# The playbooks are the id-* skills. A skill shadows a command of the same name, so there
# is one text per mode (nixos-dotfiles#947).
skills="$HOME/.claude/skills"

ctx="ID workflow is ENGAGED — this session is mid-pipeline.

  mode: $mode
  lane: ${lane:-unset}
  task: ${task:-none claimed}
  may write: $writes  (enforced by ~/.claude/harness/plugins/id-workflow/hooks/guard-id-mode.sh)

Resume where the pipeline left off. Start a reply with '[ID:<MODE>] lane:<lane>' when either changes. Playbook: $skills/id-$mode_lc/SKILL.md. Rails: $skills/id-workflow/SKILL.md. Meet the playbook's exit criteria before advancing; do not enter EXECUTE without the human gate. Run '/id-<mode>' to move, or 'bash ~/.claude/harness/plugins/id-workflow/hooks/id-state.sh clear' if the work is finished and ID should disengage."

jq -nc --arg ctx "$ctx" \
    '{hookSpecificOutput:{hookEventName:"SessionStart",additionalContext:$ctx}}'
