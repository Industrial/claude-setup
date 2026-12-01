#!/usr/bin/env bash
# Wait until a merged commit is actually running on a Coolify-deployed host.
#
# One deploy watcher a profile can point DEPLOY_WATCH at (see SKILL.md
# "Profiles"). It fits a repo whose base branch is deployed by Coolify, where a
# host-side poller notices the new sha and queues a deploy. "Merged" is not
# "deployed", and a public URL behind an auth proxy with a versionless /healthz
# cannot tell you either, so this asks Coolify itself, over SSH:
#
#   GET /api/v1/deployments/applications/<uuid>   → [{commit, status, …}]
#
# A deployment counts when its commit CONTAINS the merge commit (equal to it or
# a descendant on the base branch). A poller that skips ticks while a deploy is
# in flight often deploys our change inside someone else's later sha; that is
# still our change deployed. Then the origin's /healthz must answer 200.
#
# Usage:  watch-deploy.sh <merge-sha> [--interval 60] [--timeout-min 40]
# Env:    DEPLOY_SSH=<user@host> (required)  DEPLOY_HEALTH_HOST=<public hostname> (required)
#         BASE_BRANCH=main (the branch that deploys)
#         COOLIFY_TOKEN_FILE=/root/coolify-api-token  COOLIFY_APP_FILE=/root/coolify-app-uuid
#           (root-only files on the host, read with sudo -n)
#
# Exit:   0 deployed and healthy (prints the deployment line)
#         1 the newest deployment containing the commit FAILED and nothing newer is queued
#         2 timed out (no deployment containing it finished in time)
#         3 SSH / Coolify API unreachable on every attempt
#         64 usage
set -uo pipefail

sha=""; interval=60; timeout_min=40
while [ $# -gt 0 ]; do
    case "$1" in
        --interval) interval="${2:?}"; shift 2 ;;
        --timeout-min) timeout_min="${2:?}"; shift 2 ;;
        -*) echo "unknown flag $1" >&2; exit 64 ;;
        *) sha="$1"; shift ;;
    esac
done
[ -n "$sha" ] || { sed -n '17,21p' "$0" >&2; exit 64; }

host="${DEPLOY_SSH:-}"
health_host="${DEPLOY_HEALTH_HOST:-}"
if [ -z "$host" ] || [ -z "$health_host" ]; then
    echo "watch-deploy: set DEPLOY_SSH and DEPLOY_HEALTH_HOST (there are no defaults)" >&2; exit 64
fi
token_file="${COOLIFY_TOKEN_FILE:-/root/coolify-api-token}"
app_file="${COOLIFY_APP_FILE:-/root/coolify-app-uuid}"
base_branch="${BASE_BRANCH:-main}"
ssh_opts=(-o BatchMode=yes -o ConnectTimeout=15)
deadline=$(( $(date +%s) + timeout_min * 60 ))

git fetch -q origin "$base_branch" || true
sha="$(git rev-parse --verify "$sha^{commit}" 2>/dev/null)" || {
echo "watch-deploy: $sha is not a commit known here (fetch origin $base_branch?)" >&2; exit 64; }

# Logs are huge; strip them on the way out so only the summary crosses the wire
# when jq exists on the host, and locally otherwise.
fetch_deployments() {
    # The file paths expand here, on purpose; $T and $A expand on the host.
    # shellcheck disable=SC2029
    ssh "${ssh_opts[@]}" "$host" "
        T=\$(sudo -n cat '$token_file') && A=\$(sudo -n cat '$app_file') || exit 3
        curl -sf -H \"Authorization: Bearer \$T\" \"http://127.0.0.1:8000/api/v1/deployments/applications/\$A?take=15\"" |
    jq -c '[.deployments[] | {id, commit, status, created_at, updated_at}] | sort_by(.id) | reverse'
}

healthz() {
    # shellcheck disable=SC2029  # $health_host expands here, on purpose
    ssh "${ssh_opts[@]}" "$host" \
        "curl -sk -o /dev/null -w '%{http_code}' -H 'Host: $health_host' https://127.0.0.1/healthz"
}

contains() {  # does deployed commit $1 contain our sha?
    [[ "$1" =~ ^[0-9a-f]{40}$ ]] || return 1
    git cat-file -e "$1^{commit}" 2>/dev/null || git fetch -q origin "$base_branch" || true
    git merge-base --is-ancestor "$sha" "$1" 2>/dev/null
}

echo "watch-deploy: waiting for ${sha:0:9} on $host (timeout ${timeout_min}m)"
fails=0; last=""
while :; do
    if ! deps="$(fetch_deployments)" || [ -z "$deps" ]; then
        fails=$((fails + 1))
        echo "watch-deploy: Coolify API unreachable (attempt $fails)" >&2
        [ "$fails" -ge 5 ] && exit 3
    else
        fails=0
        verdict=""; line=""
        busy="$(jq -r '[.[] | select(.status == "queued" or .status == "in_progress")] | length' <<<"$deps")"
        # Newest first: the first deployment containing our commit decides.
        while IFS=$'\t' read -r id commit status updated; do
            if contains "$commit"; then
                line="deployment #$id ${commit:0:9} $status ($updated)"
                case "$status" in
                    finished) verdict=ok ;;
                    failed|cancelled*) verdict=failed ;;
                    *) verdict=pending ;;
                esac
                break
            fi
        done < <(jq -r '.[] | [.id, (.commit // ""), .status, .updated_at] | @tsv' <<<"$deps")

        [ "$line" != "$last" ] && [ -n "$line" ] && echo "watch-deploy: $line"
        last="$line"

        case "$verdict" in
            ok)
                code="$(healthz || true)"
                if [ "$code" = 200 ]; then echo "DEPLOYED: $line, /healthz 200"; exit 0; fi
                echo "watch-deploy: deployed but /healthz answered '${code:-nothing}', rechecking" >&2 ;;
            failed)
                # A failed deploy is not retried by the poller; only a newer push
                # will carry our commit again. If nothing is in flight, say so.
                if [ "$busy" = 0 ]; then echo "FAILED: $line" >&2; exit 1; fi ;;
            *) [ -z "$line" ] && echo "watch-deploy: no deployment contains ${sha:0:9} yet ($busy in flight)" ;;
        esac
    fi
    [ "$(date +%s)" -ge "$deadline" ] && { echo "TIMEOUT: ${last:-no deployment contains ${sha:0:9}}" >&2; exit 2; }
    sleep "$interval"
done
