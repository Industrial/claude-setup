#!/usr/bin/env bash
# Refuse any tool call that would read a credential (claude-setup #5).
#
# settings.json's Read(...) deny rules cover native Read, Grep, Glob and the file
# commands Claude Code recognises in Bash. They cannot see the arguments of an MCP
# tool (a settings rule of the form mcp__server__tool(...) is dropped at load), so
# ctx_read, ctx_search, ctx_shell, roam-code, the git MCP and the fetch MCP would
# read ~/.ssh unhindered. This hook closes that, and re-checks the native tools too.
#
# The list of locations lives in credential-paths.txt beside this file. The same
# list is mirrored as Read(...) rules in settings.json; test-hooks.sh fails when
# the two drift apart.
#
# Wired in settings.json, not in the id-workflow plugin: the plugin that runs is an
# installed copy (~/.claude/plugins/cache/...) that only changes on a plugin
# update, so a guard there can be silently stale. settings.json is read from this
# checkout directly, so the guard is live the moment the checkout moves.
#
# How a call is judged. Every string in tool_input is looked at by its key:
#   - text keys (content, new_text, old_string, prompt, task, ...): skipped, they
#     are data written or asked, not paths read;
#   - url / uri: any file: URL is refused outright (the fetch MCP is for the web);
#   - command / cmd / code / script: split into words; each word that names a
#     covered path (after ~, $HOME, .., symlinks and globs) refuses the call;
#   - path keys (path, paths, file, file_path, root, repo_path, cwd, ...): always
#     resolved as a path;
#   - anything else: resolved as a path when it looks like one (no whitespace, and
#     starts with / ~ . $ or holds a /), plus the part after a ':' (git_show's
#     HEAD:secrets/x).
# A search-class call (Grep, Glob, ctx_search, ctx_tree, roam_*, ...) rooted at or
# above a covered directory (~, ~/.config, /) is refused too: it would walk into it.
# For Bash, the same applies to recursive readers (grep -r, rg, find, tar, rsync...).
#
# Limits, stated rather than hidden: this is text matching. A path assembled at run
# time (a variable, base64, a script file that opens it) gets past it. Only OS-level
# isolation (claude-setup #6, nixos-dotfiles #353) closes that.
#
# There is deliberately no escape variable.
#
# Wire protocol: PreToolUse JSON on stdin; deny JSON on stdout; silent exit 0 allows.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
list="${CLAUDE_CREDENTIAL_PATHS:-$here/credential-paths.txt}"

input="$(cat)"

if ! command -v jq >/dev/null 2>&1; then
    echo "guard-credential-reads: jq is missing, refusing the call (fail closed)" >&2
    exit 2
fi

deny() {
    jq -nc --arg reason "$1" \
        '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$reason}}'
    exit 0
}

tool_name="$(printf '%s' "$input" | jq -r '.tool_name // .toolName // empty' 2>/dev/null)" || tool_name=""
hook_cwd="$(printf '%s' "$input" | jq -r '.cwd // empty' 2>/dev/null)" || hook_cwd=""
[ -n "$hook_cwd" ] || hook_cwd="$PWD"

if ! printf '%s' "$input" | jq -e '(.tool_input // {}) | type == "object"' >/dev/null 2>&1; then
    case "$tool_name" in
        mcp__*) deny "Credential guard: could not parse this call's input, so it cannot be checked against the credential list. Refused (fail closed)." ;;
        *) exit 0 ;;
    esac
fi

[ -r "$list" ] || deny "Credential guard: the credential list ($list) is missing, so no call can be checked. Refused (fail closed)."

home="${HOME%/}"
HIT=""
HIT_KIND=""
CMD_DIRS=()

# ---- the list ----------------------------------------------------------------
# kind: H = under $HOME, A = absolute, W = anywhere; dir: 1 = directory entry.
entries_kind=()
entries_pat=()
entries_dir=()
entries_raw=()
# Exceptions ("!**/X"): names carved out of the anywhere-patterns (claude-setup #22).
except_pat=()
while IFS= read -r line || [ -n "$line" ]; do
    line="${line%%#*}"
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    [ -n "$line" ] || continue
    case "$line" in
        '!**/'*) except_pat+=("${line#\!\*\*/}") && continue ;;
        '!'*) continue ;;
    esac
    raw="$line"
    dir=0
    case "$line" in */) dir=1 && line="${line%/}" ;; esac
    case "$line" in
        '~/'*) kind=H && pat="$home/${line#\~/}" ;;
        '**/'*) kind=W && pat="${line#\*\*/}" ;;
        /*) kind=A && pat="$line" ;;
        *) continue ;;
    esac
    entries_kind+=("$kind")
    entries_pat+=("$pat")
    entries_dir+=("$dir")
    entries_raw+=("$raw")
done <"$list"

# The helpers below return through globals (HIT, ABS) rather than stdout: a
# command substitution forks, and a long heredoc command has hundreds of words.

# excepted <abs-path>: status 0 when the file's name is carved out by a "!" line
excepted() {
    local p="$1" e
    for e in "${except_pat[@]}"; do
        # shellcheck disable=SC2053
        if [[ $p == */$e ]]; then return 0; fi
    done
    return 1
}

# matches <abs-path>: status 0 on a hit, the entry in HIT
matches() {
    local p="$1" i pat
    for i in "${!entries_pat[@]}"; do
        pat="${entries_pat[$i]}"
        if [ "${entries_kind[$i]}" = W ]; then
            # shellcheck disable=SC2053
            if { [[ $p == */$pat ]] && ! excepted "$p"; } || { [ "${entries_dir[$i]}" = 1 ] && [[ $p == */$pat/* ]]; }; then
                HIT="${entries_raw[$i]}"
                HIT_KIND=W
                return 0
            fi
        else
            # shellcheck disable=SC2053
            if [[ $p == $pat ]] || [[ $p == $pat/* ]]; then
                HIT="${entries_raw[$i]}"
                HIT_KIND="${entries_kind[$i]}"
                return 0
            fi
        fi
    done
    return 1
}

# covers <abs-path>: status 0 when the path is at or above a covered directory
covers() {
    local p="${1%/}" i
    for i in "${!entries_pat[@]}"; do
        [ "${entries_kind[$i]}" != W ] || continue
        [ "${entries_dir[$i]}" = 1 ] || continue
        if [ -z "$p" ] || [[ "${entries_pat[$i]}" == "$p"/* ]]; then
            HIT="${entries_raw[$i]}"
            return 0
        fi
    done
    return 1
}

# absolute <path> <base>: the lexically normalised absolute path in ABS
absolute() {
    local p="$1" base="$2" s
    local -a out=() parts=()
    case "$p" in
        '~') p="$home" ;;
        '~/'*) p="$home/${p#\~/}" ;;
    esac
    p="${p//\$\{HOME\}/$home}"
    p="${p//\$HOME/$home}"
    case "$p" in /*) ;; *) p="$base/$p" ;; esac
    IFS=/ read -ra parts <<<"$p"
    for s in "${parts[@]}"; do
        case "$s" in
            '' | .) ;;
            ..) [ "${#out[@]}" -eq 0 ] || unset 'out[${#out[@]}-1]' ;;
            *) out+=("$s") ;;
        esac
    done
    ABS=""
    for s in "${out[@]}"; do ABS+="/$s"; done
    [ -n "$ABS" ] || ABS="/"
}

refuse() { # refuse <what> <entry>
    deny "Credential guard: refused, $1 is a credential location ($2 in ~/.claude/hooks/credential-paths.txt). Nothing ran. Agents do not read credentials through any tool: native Read/Grep/Glob, Bash, lean-ctx, roam-code, git or fetch. If a task truly needs one, stop and ask the user to do that step. Do not retry by another route."
}

# exists_for_command <raw> <abs>: status 0 when the word names a file that exists, at
# the call's base or under any directory the command cd's into (CMD_DIRS).
exists_for_command() {
    local raw="$1" abs="$2" d
    if [ -e "$abs" ] || [ -L "$abs" ]; then return 0; fi
    case "$raw" in /* | '~'*) return 1 ;; esac
    for d in "${CMD_DIRS[@]}"; do
        absolute "$raw" "$d"
        if [ -e "$ABS" ] || [ -L "$ABS" ]; then return 0; fi
    done
    return 1
}

# check_path <raw> <base> <walk: 1 = refuse roots at or above covered dirs too> [<in_cmd>]
# in_cmd=1: the word comes from a command string. An anywhere-pattern hit (**/.env,
# **/*.key, ...) then counts only when such a file exists: a word that names nothing
# cannot leak anything, and command text is full of words like `.env.FOO` (a jq path)
# or `id_rsa` (a grep pattern). Home and absolute entries (~/.ssh, /run/secrets) are
# refused whether or not the file exists.
# expand=0: the word is not expanded as a glob (quoted prose, see check_command).
check_path() {
    local raw="$1" base="$2" walk="$3" in_cmd="${4:-0}" expand="${5:-1}" abs real g n=0
    [ -n "$raw" ] || return 0
    absolute "$raw" "$base"
    abs="$ABS"
    if matches "$abs"; then
        if [ "$in_cmd" = 1 ] && [ "$HIT_KIND" = W ] && ! exists_for_command "$raw" "$abs"; then
            :
        else
            refuse "'$raw'" "$HIT"
        fi
    fi
    if [ -e "$abs" ] || [ -L "$abs" ]; then
        real="$(realpath -m -- "$abs" 2>/dev/null || true)"
        if [ -n "$real" ] && [ "$real" != "$abs" ] && matches "$real"; then
            refuse "'$raw' (it resolves to $real)" "$HIT"
        fi
    fi
    if [ "$walk" = 1 ] && covers "$abs"; then
        deny "Credential guard: refused, '$raw' is at or above a credential directory ($HIT), so a search or walk rooted there would read it. Nothing ran. Narrow the path to the directory you actually need."
    fi
    [ "$expand" = 1 ] || return 0
    case "$abs" in
        *[*?[]*)
            while IFS= read -r g; do
                [ -n "$g" ] || continue
                n=$((n + 1))
                [ "$n" -le 500 ] || break
                if matches "$g"; then refuse "'$raw' (the glob reaches $g)" "$HIT"; fi
                real="$(realpath -m -- "$g" 2>/dev/null || true)"
                if [ -n "$real" ] && matches "$real"; then refuse "'$raw' (the glob reaches $real)" "$HIT"; fi
            done < <(compgen -G "$abs" 2>/dev/null)
            ;;
    esac
    return 0
}

# check_command <command-text> <base>
check_command() {
    local cmd="$1" base="$2" walk=0 tok unq nl=$'\n' expand
    cmd="${cmd//\$\{HOME\}/$home}"
    cmd="${cmd//\$HOME/$home}"
    # Commands that read whole trees: a root at or above a credential directory
    # (~, ~/.config, /) walks into it.
    if printf '%s' "$cmd" | grep -Eq '(^|[;&|(`[:space:]])(rg|ag|ack|fd|find|tar|zip|7z|rsync)([[:space:]]|$)' ||
        printf '%s' "$cmd" | grep -Eq '(^|[;&|(`[:space:]])(grep|egrep|fgrep|cp|scp)[[:space:]]+(-[[:alnum:]]*[rR][[:alnum:]]*|--recursive|--dereference-recursive)' ||
        printf '%s' "$cmd" | grep -Eq '(^|[;&|(`[:space:]])cp[[:space:]]+(-[[:alnum:]]*a[[:alnum:]]*|--archive)'; then
        walk=1
    fi
    # Directories the command cd's into: relative words may resolve there too.
    CMD_DIRS=()
    while IFS= read -r tok; do
        [ -n "$tok" ] || continue
        absolute "$tok" "$base"
        CMD_DIRS+=("$ABS")
    done < <(printf '%s\n' "$cmd" | grep -oE '(^|[;&|(`[:space:]])(cd|pushd)[[:space:]]+[^;&|)[:space:]]+' | sed -E 's/^.*(cd|pushd)[[:space:]]+//' | tr -d "'\"")
    # The words the shell itself would see unquoted (claude-setup #22).
    unq="$nl$(printf '%s\n' "$cmd" | awk -v sq="'" -f "$here/unquoted.awk" | tr " \t\r\n'\"\`;|&<>(){}=,:" '\n' | sort -u)$nl"
    # Words are split on whitespace, quotes and shell punctuation, each distinct
    # word checked once. Flags and URL remnants (//host/...) are not paths.
    # A word with glob characters is expanded only when it holds a letter or digit
    # (a pattern such as '.env*' handed to find) or the shell itself would expand it
    # (it stands unquoted). A quoted run of punctuation, such as the `.**` left over
    # from markdown in a printf'd comment body, is prose (claude-setup #22).
    while IFS= read -r tok; do
        [ -n "$tok" ] || continue
        case "$tok" in -* | //*) continue ;; esac
        expand=1
        case "$tok" in
            *[[:alnum:]]*) ;;
            *) case "$unq" in *"$nl$tok$nl"*) ;; *) expand=0 ;; esac ;;
        esac
        check_path "$tok" "$base" "$walk" 1 "$expand"
    done < <(printf '%s\n' "$cmd" | tr " \t\r\n'\"\`;|&<>(){}=,:" '\n' | sort -u)
}

# ---- the call ------------------------------------------------------------------
walk_tool=0
case "$tool_name" in
    Grep | Glob | LS) walk_tool=1 ;;
    mcp__*search* | mcp__*tree* | mcp__*glob* | mcp__*compose* | mcp__*graph* | mcp__*__ctx_call | mcp__*overview* | mcp__*repomap* | mcp__roam-code__*) walk_tool=1 ;;
esac

base="$(printf '%s' "$input" | jq -r '.tool_input | (.repo_path // .cwd // (if (.root // ".") != "." then .root else null end)) // empty' 2>/dev/null)"
if [ -n "$base" ]; then
    absolute "$base" "$hook_cwd"
    base="$ABS"
else
    base="$hook_cwd"
fi

while IFS= read -r -d '' key && IFS= read -r -d '' val; do
    [ -n "$val" ] || continue
    case "$key" in
        content | new_text | old_text | new_string | old_string | text | body | description | prompt | message | title | replace | find | task | summary | reason | note | notes | comment | answer)
            continue
            ;;
        url | uri | href | source_url)
            case "$val" in
                [Ff][Ii][Ll][Ee]:*) deny "Credential guard: refused, file: URLs are not fetched ($val). The fetch tools are for the web; read local files with ctx_read, which checks the credential list." ;;
            esac
            continue
            ;;
        command | cmd | code | script | commands | shell)
            check_command "$val" "$base"
            continue
            ;;
        path | paths | file | files | file_path | filePath | notebook_path | filename | root | dir | directory | repo_path | repoPath | target | source | dest | destination | scriptPath | script_path | cwd | workdir | working_directory | project | project_root)
            w="$walk_tool"
            [ "$key" != cwd ] || w=0
            check_path "$val" "$base" "$w"
            continue
            ;;
    esac
    case "$val" in *[[:space:]]*) continue ;; esac
    case "$val" in
        /* | '~'* | .* | '$'* | */*) check_path "$val" "$base" "$walk_tool" ;;
    esac
    case "$val" in
        *:*)
            after="${val#*:}"
            case "$after" in
                '' | //*) ;;
                *) check_path "$after" "$base" 0 ;;
            esac
            ;;
    esac
done < <(printf '%s' "$input" | jq -j '
    (.tool_input // {})
    | paths(type == "string") as $p
    | getpath($p) as $v
    | (($p | map(select(type == "string")) | last) // "") as $k
    | "\($k)\u0000\($v)\u0000"' 2>/dev/null)

exit 0
