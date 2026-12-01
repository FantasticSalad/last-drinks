# leak-scan.awk: secret-shaped values in the added lines of a unified diff (git diff -U0).
#
#   git diff --cached -U0 | awk -f leak-scan.awk
#
# Prints "<file>:<line>: [<kind>]" for each added line that matches: the first kind that matches,
# and nothing of the line itself, so no part of a value reaches the screen or a transcript. Line
# numbers come from the hunk headers. It uses no {n,m} repetition, which some awks lack: the
# repeated character classes are built in BEGIN.

function rep(s, n,   r, i) { r = ""; for (i = 0; i < n; i++) r = r s; return r }
function more(s, n) { return rep(s, n) s "*" }        # s, n or more times

BEGIN {
  W = "[A-Za-z0-9_-]"
  B = "(^|[^A-Za-z0-9_])"                             # what a word boundary would be
  n = 0
  label[++n] = "private key";        re[n] = "-----BEGIN [A-Z ]*PRIVATE KEY( BLOCK)?-----"
  label[++n] = "API key";            re[n] = B "sk-(ant-|proj-)?" more(W, 20)
  label[++n] = "GitHub token";       re[n] = B "(gh[pousr]_" more("[A-Za-z0-9]", 30) "|github_pat_" more("[A-Za-z0-9_]", 20) ")"
  label[++n] = "AWS key";            re[n] = B "(AKIA|ASIA)" rep("[0-9A-Z]", 16) "([^0-9A-Za-z]|$)"
  label[++n] = "Google API key";     re[n] = B "AIza" rep(W, 35)
  label[++n] = "Google OAuth value"; re[n] = B "(ya29[.]" more(W, 20) "|1//0" more(W, 30) "|GOCSPX-" more(W, 20) ")"
  label[++n] = "Slack token";        re[n] = B "xox[abprs]-" more("[0-9A-Za-z-]", 10)
  label[++n] = "Telegram bot token"; re[n] = B rep("[0-9]", 8) "[0-9]?[0-9]?:" rep(W, 35) "([^A-Za-z0-9_-]|$)"
  label[++n] = "JWT";                re[n] = B "eyJ" more(W, 10) "[.]eyJ" more(W, 10) "[.]"
  label[++n] = "bearer token";       re[n] = B "Bearer[ \t]+" more("[A-Za-z0-9._~+/-]", 20)
  N = n
}

# A literal given to a secret-sounding name, such as password, DB_PASSWORD, githubToken,
# aws_secret_access_key or "api-key": quoted (8 or more characters), or bare (12 or more, with a
# digit). Not counted: names that describe a secret rather than hold one (token_url,
# secret_name, password_label), values that are references or code (${X}, os.environ[...],
# calls), ALL_CAPS names, file names and URLs.
function assigned(t,   low, start, m, ident, rest, q, j, c, val) {
  low = tolower(t)
  if (!match(low, /(^|[^a-z0-9_.-])[a-z0-9_.-]*(password|passwd|secret|token|api[_-]?key|access[_-]?key|client[_-]?secret)[a-z0-9_.-]*["']?[ \t]*(:[ \t]*[a-z][a-z0-9_.<>]*[ \t]*)?[=:][ \t]*/)) return 0
  start = RSTART + RLENGTH
  m = substr(low, RSTART, RLENGTH)
  if (m ~ /^[^a-z0-9_.-]/) m = substr(m, 2)
  match(m, /^[a-z0-9_.-]+/)
  ident = substr(m, 1, RLENGTH)
  if (ident ~ /(name|names|url|uri|endpoint|label|file|filename|path|dir|type|field|header|prefix|suffix|env|var|id|ref|count|len|length|ttl|expiry|expires|hint|placeholder|desc|description|policy|scope|scopes)$/) return 0
  rest = substr(t, start)
  q = substr(rest, 1, 1)
  if (q == "\"" || q == "'") {
    val = ""
    for (j = 2; j <= length(rest); j++) { c = substr(rest, j, 1); if (c == q) break; val = val c }
    if (j > length(rest) || length(val) < 8) return 0
  } else {
    val = ""
    for (j = 1; j <= length(rest); j++) { c = substr(rest, j, 1); if (index(" \t\"';,", c)) break; val = val c }
    if (length(val) < 12 || val !~ /[0-9]/) return 0
  }
  for (j = 1; j <= length(val); j++) if (index(" \t$<>{}()[]", substr(val, j, 1))) return 0
  if (val ~ /^[A-Z0-9_]+$/) return 0
  if (tolower(val) ~ /^[a-z][a-z0-9+.-]*:\/\//) return 0
  if (tolower(val) ~ /[.](json|txt|md|py|ya?ml|toml|env|pem|key|csv|log|db)$/) return 0
  return 1
}

# Inside a hunk, every line is content until the hunk's own counts run out, so an added line
# that starts "++ " (a "+++ " line) is scanned, never taken for the next file's header.
(old_left > 0 || new_left > 0) {
  c = substr($0, 1, 1)
  if (c == "+") {
    new_left--
    text = substr($0, 2)
    for (i = 1; i <= N; i++) if (match(text, re[i])) { print path ":" line ": [" label[i] "]"; line++; next }
    if (assigned(text)) print path ":" line ": [assigned secret]"
    line++
    next
  }
  if (c == "-") { old_left--; next }
  if (c == " ") { old_left--; new_left--; line++; next }
  if (c == "\\") next                                 # "\ No newline at end of file"
  old_left = 0; new_left = 0                          # not hunk content after all
}
/^\+\+\+ / { path = substr($0, 5); if (substr(path, 1, 2) == "b/") path = substr(path, 3); next }
/^@@ / {
  # @@ -a,b +c,d @@: b old lines and d new ones follow (1 when a count is left out), and the
  # first of the new ones is line c of the new file.
  h = $0; sub(/^@@ -/, "", h)
  o = h; sub(/ .*$/, "", o)
  w = h; sub(/^[^ ]* \+/, "", w); sub(/ .*$/, "", w)
  old_left = (index(o, ",") ? substr(o, index(o, ",") + 1) : 1) + 0
  new_left = (index(w, ",") ? substr(w, index(w, ",") + 1) : 1) + 0
  line = (index(w, ",") ? substr(w, 1, index(w, ",") - 1) : w) + 0
  next
}
