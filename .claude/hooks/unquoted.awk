# The shell command on stdin, with everything the shell never glob-expands blanked
# out (claude-setup #22): '...', $'...', "...", backslash escapes and here-document
# bodies. Newlines are kept, so the output lines up with the input.
#
# A double-quoted string or an unquoted-delimiter here-document holding a command
# substitution ($( or `) is kept whole: what runs inside it is code again, so the
# guard checks more, not less.
#
# Used by guard-credential-reads.sh as `awk -v sq="'" -f unquoted.awk`. Portable awk
# (gawk, mawk, busybox): no \x escapes, linear in the input.

# emit <char> <keep>: the character itself, or a blank in its place (newlines stay).
function emit(c, keep) { if (keep || c == "\n") printf "%s", c; else printf " " }

# span <from> <to> <keep>
function span(a, b, keep,   k) { for (k = a; k <= b; k++) emit(ch[k], keep) }

{ buf = buf $0 "\n" }

END {
    n = split(buf, ch, "")
    i = 1; nh = 0
    while (i <= n) {
        c = ch[i]
        if (c == "\\") { emit(c, 0); if (i < n) emit(ch[i + 1], 0); i += 2; continue }
        if (c == "$" && i < n && ch[i + 1] == sq) {
            j = i + 2
            while (j <= n && ch[j] != sq) { if (ch[j] == "\\") j++; j++ }
            span(i, j, 0); i = j + 1; continue
        }
        if (c == sq) {
            j = i + 1
            while (j <= n && ch[j] != sq) j++
            span(i, j, 0); i = j + 1; continue
        }
        if (c == "\"") {
            j = i + 1; code = 0
            while (j <= n && ch[j] != "\"") {
                if (ch[j] == "\\") j++
                else if (ch[j] == "`" || (ch[j] == "$" && ch[j + 1] == "(")) code = 1
                j++
            }
            span(i, j, code); i = j + 1; continue
        }
        if (c == "<" && ch[i + 1] == "<" && ch[i + 2] != "<") {
            # <<[-] [quote]WORD[quote]
            j = i + 2; tabs = 0; quoted = 0; word = ""
            if (ch[j] == "-") { tabs = 1; j++ }
            while (ch[j] == " " || ch[j] == "\t") j++
            if (ch[j] == sq || ch[j] == "\"" || ch[j] == "\\") { quoted = 1; j++ }
            while (j <= n && ch[j] ~ /[A-Za-z0-9_.-]/) { word = word ch[j]; j++ }
            if (word != "") {
                if (ch[j] == sq || ch[j] == "\"") j++
                nh++; hw[nh] = word; hq[nh] = quoted; ht[nh] = tabs
                span(i, j - 1, 1); i = j; continue
            }
        }
        if (c == "\n" && nh > 0) {
            emit(c, 1); i++
            for (h = 1; h <= nh; h++) {
                # The body runs to the line that is the delimiter.
                b0 = i; done = 0; code = 0
                while (i <= n && !done) {
                    line = ""
                    while (i <= n && ch[i] != "\n") { line = line ch[i]; i++ }
                    i++
                    cmp = line
                    if (ht[h]) sub(/^\t+/, "", cmp)
                    if (cmp == hw[h]) done = 1
                    else if (index(line, "`") || index(line, "$(")) code = 1
                }
                span(b0, (i > n ? n : i - 1), !hq[h] && code)
            }
            nh = 0; continue
        }
        emit(c, 1); i++
    }
}
