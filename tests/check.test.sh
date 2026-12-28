#!/usr/bin/env bash
# Tests for `last-drinks.sh check`, the scan of staged changes for secret-shaped values:
#
#   bash tests/check.test.sh
#
# The fixtures are made-up values, assembled at run time, so this file itself holds nothing a
# secret scanner would match. The built-in patterns are tested (LAST_DRINKS_GITLEAKS=off), then
# how a gitleaks report is read, from a stand-in. When gitleaks is installed, the last cases run
# the real one.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
S="$HERE/../skills/last-drinks/scripts/last-drinks.sh"
# shellcheck source=../skills/last-drinks/scripts/config.sh
. "$HERE/../skills/last-drinks/scripts/config.sh"
BOX=$(mktemp -d "${TMPDIR:-/tmp}/ld-check.XXXXXX") || exit 2
BOX=$(canon "$BOX")
[ -n "$BOX" ] && [ -d "$BOX" ] || { echo "no sandbox folder" >&2; exit 2; }
trap 'cd / && rm -rf "$BOX"' EXIT
printf '[user]\n\tname = Test\n\temail = test@example.invalid\n[init]\n\tdefaultBranch = main\n' > "$BOX/gitconfig"
export GIT_CONFIG_GLOBAL="$BOX/gitconfig" GIT_CONFIG_NOSYSTEM=1 LAST_DRINKS_HOME="$BOX/home" LAST_DRINKS_GITLEAKS=off

n=0; fails=0
pass() { n=$((n + 1)); printf 'ok   %s\n' "$1"; }
fail() { n=$((n + 1)); fails=$((fails + 1)); printf 'FAIL %s\n' "$1"; [ -z "${out:-}" ] || printf '%s\n' "$out" | sed 's/^/     | /'; }
ok_if() { if "$@" >/dev/null 2>&1; then pass "$desc"; else fail "$desc"; fi; }
not_in_out() { ! grep -q -- "$1" <<<"$out"; }
not_in_err() { ! grep -q -- "$1" "$BOX/err"; }
rep() { local s="" i=0; while [ "$i" -lt "$2" ]; do s="$s$1"; i=$((i + 1)); done; printf '%s' "$s"; }

R="$BOX/repo"
git init -q -b main "$R"
printf 'start\n' > "$R/base.txt"; git -C "$R" add base.txt; git -C "$R" commit -q -m init

# Each line should be caught. Assembled so no line of this file matches a pattern.
KEY_HEAD="-----BEGIN RSA PRIV""ATE KEY-----"
PGP_HEAD="-----BEGIN PGP PRIV""ATE KEY BLOCK-----"
API="sk""-ant-$(rep a1 15)"
GH="gh""p_$(rep Ab9 12)"
AWS="AK""IA$(rep Q 16)"
AWS_SECRET="$(rep 'Ab9/x+' 6)wxyz"
QUOTED="hunter2""hunter2"
BARE="abcd1234""efgh5678"
SHORTPW="pw4""pw4pw"
printf '%s\n' \
  "$KEY_HEAD" \
  "client = Client(\"$API\")" \
  "auth: $GH" \
  "aws_id = $AWS" \
  "password = \"$QUOTED\"" \
  "api_key: $BARE" \
  "DB_PASSWORD=$BARE" \
  "POSTGRES_PASSWORD: $BARE" \
  "GITHUB_TOKEN=$BARE" \
  "aws_secret_access_key = $AWS_SECRET" \
  "stripeSecretKey = \"$QUOTED\"" \
  "password: str = \"$QUOTED\"" \
  "const password: string = \"$QUOTED\";" \
  "$PGP_HEAD" \
  "secret = \"$SHORTPW\"" > "$R/hits.txt"
HITS=15
# Each line should pass.
printf '%s\n' \
  'token = os.environ["TOKEN"]' \
  'password: "${{ secrets.PW }}"' \
  'secret_file = "secret.json"' \
  'API_KEY = "MY_API_KEY"' \
  "label = \"task-$(rep x 30)\"" \
  'password = getpass()' \
  'tokens: 12' \
  'token_url = "https://auth.example.com/oauth/token"' \
  'secret_name = "prod-db-credentials"' \
  'password_label = "password"' \
  'password=${PW}' \
  'max_token_count = 4096' > "$R/fine.txt"

git -C "$R" add fine.txt
desc="lookalikes (environment reads, templates, file names, labels, URLs, calls) pass"
out=$(bash "$S" check "$R" 2>&1); rc=$?
ok_if [ "$rc" = 0 ]
git -C "$R" add hits.txt
out=$(bash "$S" check "$R" 2>&1); rc=$?
desc="secret-shaped values stop it with exit 1"; ok_if [ "$rc" = 1 ]
desc="...saying not to open the files in a session"; ok_if grep -q "Don't open or print those files in a session" <<<"$out"
desc="...and never to look at them"; ok_if bash -c '! grep -qi "look at" <<<"$1"' _ "$out"
hits=$(printf '%s\n' "$out" | grep -c '^hits.txt:[0-9][0-9]*: \[')
desc="...one line for each of the $HITS, as file:line: [kind] (got $hits)"; ok_if [ "$hits" = "$HITS" ]
desc="...with the right line numbers"; ok_if grep -q '^hits.txt:1: \[private key\]' <<<"$out"
desc="...the last one on line $HITS"; ok_if grep -q "^hits.txt:$HITS: \\[assigned secret\\]" <<<"$out"
for kind in "private key" "API key" "GitHub token" "AWS key" "assigned secret"; do
  desc="...labels a $kind"; ok_if grep -qF "[$kind]" <<<"$out"
done
leaked=""
for v in "$API" "$GH" "$AWS" "$AWS_SECRET" "$QUOTED" "$BARE" "$SHORTPW" "${SHORTPW%??}" "hunter" "abcd12"; do
  case "$out" in *"$v"*) leaked="$leaked $v" ;; esac
done
desc="...and prints no part of any value"; ok_if [ -z "$leaked" ]
desc="...and leaves the lookalikes alone"; ok_if not_in_out 'fine.txt'

# Two secrets on one line: neither may show.
git -C "$R" commit -q -m "fixtures" 2>/dev/null
printf '%s\n' "password = \"$QUOTED\"; client = Client(\"$API\")" > "$R/two.txt"; git -C "$R" add two.txt
out=$(bash "$S" check "$R" 2>&1); rc=$?
desc="a line with two secrets is caught"; ok_if [ "$rc" = 1 ]
case "$out" in *"$API"*|*"$QUOTED"*|*hunter*) leaked=y ;; *) leaked="" ;; esac
desc="...and shows neither"; ok_if [ -z "$leaked" ]
git -C "$R" commit -q -m "two" 2>/dev/null

# An added line that starts "++ " reads "+++ " in the diff, like a file header. It's content.
printf '%s\n' 'intro' "++ deploy key $GH" 'after' > "$R/plus.txt"; git -C "$R" add plus.txt
out=$(bash "$S" check "$R" 2>&1); rc=$?
desc="a line starting with ++ is scanned, not taken for a file header"; ok_if grep -q '^plus.txt:2: \[GitHub token\]' <<<"$out"
case "$out" in *"$GH"*) leaked=y ;; *) leaked="" ;; esac
desc="...and no part of it shows, as a file name or otherwise"; ok_if [ "$rc$leaked" = 1 ]
git -C "$R" commit -q -m "plus" 2>/dev/null

printf 'more\n' >> "$R/base.txt"; git -C "$R" add base.txt
out=$(bash "$S" check "$R" 2>&1); rc=$?
desc="only staged lines count, not what's already committed"; ok_if [ "$rc" = 0 ]
out=$(bash "$S" check "$BOX" 2>&1); rc=$?
desc="a folder that isn't a repo is exit 2 (couldn't run)"; ok_if [ "$rc" = 2 ]

# gitleaks' report, read from a stand-in that writes a canned one, so this runs without gitleaks.
# The order of a finding's fields has changed between versions: the rule was near the end, and
# 8.30 writes it first. Each finding has to come out with its own place either way.
mkdir -p "$BOX/bin"
printf '%s\n' '#!/usr/bin/env bash' 'while [ $# -gt 0 ]; do' \
  '  [ "$1" != --report-path ] || [ -z "${GL_REPORT:-}" ] || cp "$GL_REPORT" "$2"' '  shift' 'done' \
  '[ -z "${GL_SAW:-}" ] || git config --get-regexp "^(color|diff|log|mine)[.]" > "$GL_SAW"' \
  'printf "%s\n" "${GL_LOG:-}"' 'exit "${GL_EXIT:-9}"' > "$BOX/bin/gitleaks"
chmod +x "$BOX/bin/gitleaks"
BIN="$BOX/bin"; if [ "$IS_WIN" = 1 ]; then BIN=$(cygpath -u "$BOX/bin"); fi
finding() {  # <new|old> <file> <line> <rule> [<commit>]: one finding, its message quoting another field
  local msg="  \"Commit\": \"${5:-}\","'
  "Message": "a note that says \"File\": \"wrong.txt\", \"StartLine\": 99, \"Commit\": \"bad\"",'
  if [ "$1" = new ]; then
    printf ' {\n  "RuleID": "%s",\n  "StartLine": %s,\n  "EndLine": 77,\n  "Match": "REDACTED",\n  "File": "%s",\n%s\n  "Tags": []\n }' "$4" "$3" "$2" "$msg"
  else
    printf ' {\n  "StartLine": %s,\n  "EndLine": 77,\n  "Match": "REDACTED",\n  "File": "%s",\n%s\n  "Tags": [],\n  "RuleID": "%s"\n }' "$3" "$2" "$msg" "$4"
  fi
}
for order in new old; do
  { printf '[\n'; finding "$order" a.txt 1 rule-a; printf ',\n'; finding "$order" "dir/b c.txt" 22 rule-b 0123456789abcdef; printf ',\n'
    finding "$order" d.txt 3 rule-d; printf '\n]\n'; } > "$BOX/report-$order.json"
  out=$(env PATH="$BIN:$PATH" GL_REPORT="$BOX/report-$order.json" LAST_DRINKS_GITLEAKS=auto bash "$S" check "$R" 2>/dev/null); rc=$?
  desc="a gitleaks report, $order field order: each finding is named at its own place, with its commit if it has one"
  ok_if [ "$rc $out" = "1 a.txt:1: [rule-a]
dir/b c.txt:22: [rule-b] in commit 0123456
d.txt:3: [rule-d]" ]
done
{ printf '[\n'; finding new only.txt 5 rule-x; printf '\n]\n'; } > "$BOX/report-one.json"
out=$(env PATH="$BIN:$PATH" GL_REPORT="$BOX/report-one.json" LAST_DRINKS_GITLEAKS=auto bash "$S" check "$R" 2>/dev/null); rc=$?
desc="...and so is a single finding"; ok_if [ "$rc $out" = "1 only.txt:5: [rule-x]" ]
printf '[\n {\n  "RuleID": "rule-a",\n  "StartLine": 4\n },\n {\n  "RuleID": "rule-b",\n  "StartLine": 6,\n  "File": "b.txt"\n }\n]\n' > "$BOX/report-gap.json"
out=$(env PATH="$BIN:$PATH" GL_REPORT="$BOX/report-gap.json" LAST_DRINKS_GITLEAKS=auto bash "$S" check "$R" 2>/dev/null); rc=$?
desc="...and one with no file is still listed, and doesn't borrow the next one's"
ok_if [ "$rc $out" = "1 (file not given):4: [rule-a]
b.txt:6: [rule-b]" ]

# \001 stands for a NUL on the way to the patterns, so a real one mustn't be taken for it.
printf 'one\001two\npassword="%s"\001\n' "$QUOTED" > "$R/fix.log"; git -C "$R" add fix.log
out=$(bash "$S" check "$R" 2>/dev/null); rc=$?
desc="a \\001 in a text file doesn't hide a password beside it"; ok_if [ "$rc $out" = "1 fix.log:2: [assigned secret]" ]
git -C "$R" rm -q -f --cached fix.log; rm -f "$R/fix.log"

# A gitleaks that stopped part way, or read nothing, exits 0 all the same. Its log says so, and then
# the built-in patterns look too.
standin() { out=$(env PATH="$BIN:$PATH" LAST_DRINKS_GITLEAKS=auto "$@" bash "$S" check "$R" 2>"$BOX/err"); rc=$?; }
git -C "$R" commit -q -m "base" 2>/dev/null
printf 'one\nauth: %s\n' "$GH" > "$R/unread.txt"; git -C "$R" add unread.txt
FULL="9:46PM INF 0 commits scanned.
9:46PM INF scanned ~104 bytes (104 bytes) in 179ms"
EMPTY="9:46PM INF 0 commits scanned.
9:46PM INF scanned ~0 bytes (0) in 181ms"
ERR="9:46PM ERR [git] fatal: unable to read files to diff $AWS
9:46PM ERR error=\"stderr is not empty\"
$FULL"
standin GL_EXIT=0 GL_LOG="$EMPTY"
desc="a gitleaks that read nothing isn't clean: the built-in patterns look"; ok_if [ "$rc $out" = "1 unread.txt:2: [GitHub token]" ]
desc="...and a line says so"; ok_if grep -q "gitleaks read nothing here, so the built-in patterns are used" "$BOX/err"
standin GL_EXIT=0 GL_LOG="$ERR"
desc="nor is one that logged an error"; ok_if [ "$rc $out" = "1 unread.txt:2: [GitHub token]" ]
desc="...which says so, without quoting the log"; ok_if bash -c 'grep -q "gitleaks couldn.t read everything here" "$1" && ! grep -q "$2" "$1"' _ "$BOX/err" "$AWS"
standin GL_EXIT=0 GL_LOG="$(printf '9:46PM \033[1m\033[31mERR\033[0m\033[0m stderr is not empty\n%s' "$FULL")"
desc="...or logged it in colour"; ok_if [ "$rc $out" = "1 unread.txt:2: [GitHub token]" ]
standin GL_EXIT=9 GL_LOG="$ERR" GL_REPORT="$BOX/report-one.json"
desc="...and what it found before the error is named as well"; ok_if [ "$rc $out" = "1 only.txt:5: [rule-x]
unread.txt:2: [GitHub token]" ]
standin GL_EXIT=1
desc="a gitleaks that fails hands over to the built-in patterns"; ok_if [ "$rc $out" = "1 unread.txt:2: [GitHub token]" ]
standin GL_EXIT=0 GL_LOG="$FULL"
desc="one that read the lines and found nothing is taken at its word"; ok_if [ "$rc $out" = "0 check: nothing secret-shaped in the staged changes (gitleaks)." ]
git -C "$R" reset -q; rm -f "$R/unread.txt"; printf 'fine\n' > "$R/fine2.txt"; git -C "$R" add fine2.txt
standin GL_EXIT=9 GL_LOG="$ERR" GL_REPORT="$BOX/report-one.json"
desc="what it found before an error stops the commit when the patterns find nothing"; ok_if [ "$rc $out" = "1 only.txt:5: [rule-x]" ]
standin GL_EXIT=0 GL_LOG="$EMPTY"
desc="a clean answer from the patterns doesn't claim gitleaks looked"; ok_if [ "$rc $out" = "0 check: nothing secret-shaped in the staged changes (built-in)." ]

# The user's display settings change what git prints, so gitleaks gets them set back, and keeps any
# other setting passed the same way.
cp "$BOX/gitconfig" "$BOX/gitconfig.plain"
settings() { cp "$BOX/gitconfig.plain" "$BOX/gitconfig"; local kv; for kv; do git config --global "${kv%%=*}" "${kv#*=}"; done; }
settings color.ui=always color.diff=always diff.noprefix=true log.showRoot=false log.date=relative "diff.my conv.textconv=false"
if git -c color.ui=true --version >/dev/null 2>&1 && [ "$(GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=mine.kept GIT_CONFIG_VALUE_0=yes git config mine.kept)" = yes ]; then
  standin GL_EXIT=0 GL_LOG="$FULL" GL_SAW="$BOX/saw" GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=mine.kept GIT_CONFIG_VALUE_0=yes
  last_of() { grep "^$1 " "$BOX/saw" | tail -n 1; }
  desc="gitleaks runs with the display settings set back, and the user's others kept"
  ok_if [ "$(last_of color.ui)|$(last_of color.diff)|$(last_of diff.noprefix)|$(last_of log.showroot)|$(last_of log.date)|$(last_of 'diff.my conv.textconv')|$(last_of mine.kept)" = \
    "color.ui false|color.diff false|diff.noprefix false|log.showroot true|log.date default|diff.my conv.textconv cat|mine.kept yes" ]
else
  echo "skip: this git takes no settings from the environment (before 2.31)"
fi
git -C "$R" commit -q -m "fine2" 2>/dev/null

# The same made-up value under each setting, through the patterns and through the real gitleaks.
mkdir -p "$R/b"; printf '*.conv diff=conv\n' > "$R/.gitattributes"; git -C "$R" add .gitattributes; git -C "$R" commit -q -m "attributes"
TOKEN="gh""p_Zq3Xr8Lm2Pd7Vt1Ns6Kw9Bh4Jc5Fy0Ga7Ue2Rb"
printf 'one\nauth = %s\n' "$TOKEN" > "$R/b/plain.txt"; cp "$R/b/plain.txt" "$R/file.conv"; git -C "$R" add b/plain.txt file.conv
modes=off; if command -v gitleaks >/dev/null 2>&1; then modes="off auto"; fi
under() {  # <what the settings are> <setting=value>...
  local what="$1" mode; shift
  settings "$@"
  for mode in $modes; do
    out=$(env LAST_DRINKS_GITLEAKS="$mode" bash "$S" check "$R" 2>"$BOX/err"); rc=$?
    desc="gitleaks $mode, $what: both files are named, by the right path"
    ok_if [ "$rc $(printf '%s\n' "$out" | sed 's/: \[.*//' | sort -u | tr '\n' ' ')" = "1 b/plain.txt:2 file.conv:2 " ]
    # Otherwise the patterns could be covering for a gitleaks the setting still blinds.
    [ "$mode" = off ] || { desc="...by gitleaks itself"; ok_if not_in_err "built-in patterns are used"; }
  done
}
under "plain settings"
under "colour always on" color.ui=always
under "diff colour always on" color.diff=always
under "no path prefixes" diff.noprefix=true
under "prefixes named for what's compared" diff.mnemonicPrefix=true
under "prefixes of the user's own" diff.srcPrefix=old/ diff.dstPrefix=new/x/
under "a converter that shows something else" "diff.conv.textconv=echo hidden #"
under "a converter that fails" "diff.conv.textconv=sh -c 'echo broken >&2; exit 1'"
# What Git for Windows does with a Word file when the converter's own helper program is missing.
under "a converter that only complains" "diff.conv.textconv=sh -c 'echo helper not found >&2'"
under "an external diff program" diff.external=false
settings
# Settings given to an outer git, as an alias or a hook gets them.
for mode in $modes; do
  out=$(LD_S="$S" LD_R="$R" LAST_DRINKS_GITLEAKS="$mode" git -c color.ui=always -c "diff.conv.textconv=echo hidden #" \
    -c 'alias.ld=!bash "$LD_S" check "$LD_R"' -C "$R" ld 2>/dev/null); rc=$?
  desc="gitleaks $mode, settings given to an outer git: both files are named"
  ok_if [ "$rc $(printf '%s\n' "$out" | sed 's/: \[.*//' | sort -u | tr '\n' ' ')" = "1 b/plain.txt:2 file.conv:2 " ]
  out=$(env LAST_DRINKS_GITLEAKS="$mode" bash "$S" check "$R/b" 2>/dev/null); rc=$?
  desc="gitleaks $mode, given a folder inside the worktree: all of it is scanned"
  ok_if [ "$rc $(printf '%s\n' "$out" | sed 's/: \[.*//' | sort -u | tr '\n' ' ')" = "1 b/plain.txt:2 file.conv:2 " ]
done
# Two edits in one file: shown as one block, the line named would be the block's first.
git -C "$R" reset -q
printf '%s\n' 1 2 3 4 5 6 7 8 9 10 11 12 > "$R/lines.txt"; git -C "$R" add lines.txt; git -C "$R" commit -q -m "lines"
printf '%s\n' 1 changed 3 4 5 6 7 8 9 "auth = $TOKEN" 11 12 > "$R/lines.txt"; git -C "$R" add lines.txt
settings diff.interHunkContext=20 diff.context=5
for mode in $modes; do
  out=$(env GIT_DIFF_OPTS=-u5 LAST_DRINKS_GITLEAKS="$mode" bash "$S" check "$R" 2>/dev/null); rc=$?
  desc="gitleaks $mode, settings that join nearby changes: the value's own line is named"
  ok_if [ "$rc $(printf '%s\n' "$out" | sed 's/: \[.*//' | sort -u | tr '\n' ' ')" = "1 lines.txt:10 " ]
done
git -C "$R" reset -q; git -C "$R" checkout -q -- lines.txt; git -C "$R" add b/plain.txt file.conv
# A scan that can't run still names what it had found.
settings "diff.orderFile=$BOX/none"
standin GL_EXIT=9 GL_LOG="$ERR" GL_REPORT="$BOX/report-one.json"
desc="when the patterns can't run either, what gitleaks found is named and the answer is exit 2"; ok_if [ "$rc $out" = "2 only.txt:5: [rule-x]" ]
settings
git -C "$R" reset -q; rm -f "$R/b/plain.txt" "$R/file.conv"

# Files git calls binary, which its diff doesn't show and gitleaks passes over without a word.
utf16() {  # <line>...: the lines as UTF-16, the way PowerShell saves them
  local line i
  printf '\377\376'
  for line; do
    for ((i = 0; i < ${#line}; i++)); do printf '%s\000' "${line:$i:1}"; done
    printf '\r\000\n\000'
  done
}
hidden() {  # <what hides it> <file> <place>: the file is staged, and the token in it is found
  local mode
  git -C "$R" add -A
  for mode in $modes; do
    out=$(env LAST_DRINKS_GITLEAKS="$mode" bash "$S" check "$R" 2>/dev/null); rc=$?
    desc="gitleaks $mode, $1: the value is found"; ok_if grep -qF "$3: [" <<<"$out"
    desc="...and stops it, with no part of it shown"
    case "$out" in *"$TOKEN"*|*Zq3Xr8*) rc=leaked ;; esac
    ok_if [ "$rc" = 1 ]
  done
  git -C "$R" reset -q; rm -f "$R/$2" "$R/.git/info/attributes"
}
# Renamed to a name git reads as text, it shows as neither binary nor new. The other file is there
# so that gitleaks reads something.
printf 'fine\n' > "$R/beside.txt"
printf '*.dat -diff\n' > "$R/.git/info/attributes"
awk 'BEGIN { for (i = 1; i <= 60; i++) print "line", i }' > "$R/old.dat"; git -C "$R" add old.dat; git -C "$R" commit -q -m "dat"
git -C "$R" mv old.dat new.txt; printf 'auth = %s\n' "$TOKEN" >> "$R/new.txt"
git -C "$R" add -A
for mode in $modes; do
  out=$(LD_S="$S" LD_R="$R" LAST_DRINKS_GITLEAKS="$mode" git -c diff.renames=false -c 'alias.ld=!bash "$LD_S" check "$LD_R"' -C "$R" ld 2>/dev/null); rc=$?
  desc="gitleaks $mode, a renamed file, when an outer git was told not to follow renames: found"; ok_if [ "$rc$(grep -c 'new.txt:61: \[' <<<"$out" | sed 's/[1-9]/y/')" = 1y ]
done
hidden "a file marked -diff, renamed to one that isn't" new.txt new.txt:61
rm -f "$R/new.txt" "$R/beside.txt"; git -C "$R" checkout -q -- . 2>/dev/null; git -C "$R" rm -q -f old.dat; git -C "$R" commit -q -m "dat gone"
printf 'one\nauth = %s\n' "$TOKEN" > "$R/s.dat"; printf '*.dat -diff\n' > "$R/.git/info/attributes"
hidden "a file marked -diff" s.dat s.dat:2
utf16 "one" "auth = $TOKEN" > "$R/s.ps1"
desc="(the UTF-16 file is binary to git)"; git -C "$R" add s.ps1; ok_if [ "$(git -C "$R" diff --cached --numstat -- s.ps1 | cut -c1-3)" = "-	-" ]
hidden "a UTF-16 file" s.ps1 s.ps1:2
utf16 "one" "password = \"$QUOTED\"" > "$R/s.ps1"; hidden "a password in a UTF-16 file" s.ps1 s.ps1:2
# In a program, words like "password" sit beside text that isn't one. The key formats still count.
printf 'MZ\220\000\003\000\000\000\nEnter %s:\000\000%s\000\000more\000\n' password "$BARE" > "$R/tool.exe"; git -C "$R" add tool.exe
for mode in $modes; do
  out=$(env LAST_DRINKS_GITLEAKS="$mode" bash "$S" check "$R" 2>/dev/null); rc=$?
  desc="gitleaks $mode, a program that says 'password' isn't stopped"; ok_if [ "$rc" = 0 ]
done
printf 'MZ\220\000\003\000\000\000\nkey\000\000%s\000\000more\000\n' "$TOKEN" > "$R/tool.exe"
hidden "a token inside a program" tool.exe tool.exe:2
{ printf 'MZ\220\000\003\000\000\000\nkey\000\000\000'; utf16 "$TOKEN" | tail -c +3; } > "$R/tool.exe"
hidden "a token inside a program, as UTF-16" tool.exe tool.exe:2
settings diff.conv.binary=true
printf 'one\nauth = %s\n' "$TOKEN" > "$R/s.conv"; hidden "a driver that calls it binary" s.conv s.conv:2
settings core.bigFileThreshold=20
printf 'one\nauth = %s\n' "$TOKEN" > "$R/s.txt"; hidden "a low size limit for diffs" s.txt s.txt:2
# A converter can show what the file itself hides. rot13 and a NUL stand in for a compressed PDF.
rot13() { tr A-Za-z N-ZA-Mn-za-m; }
settings "diff.conv.textconv=sh -c 'grep -q broken \"\$1\" && exit 1; tr A-Za-z N-ZA-Mn-za-m < \"\$1\"' -" diff.conv.cachetextconv=true
{ printf 'one\000\n'; printf 'auth = %s\n' "$TOKEN" | rot13; } > "$R/s.conv"
hidden "a value only a converter shows" s.conv s.conv:2
desc="...and git kept no copy of what the converter showed"; ok_if [ -z "$(git -C "$R" for-each-ref refs/notes)" ]
# git stops at the first file a converter fails on.
printf 'broken\000\n' > "$R/a.conv"; { printf 'one\000\n'; printf 'auth = %s\n' "$TOKEN" | rot13; } > "$R/s.conv"; git -C "$R" add a.conv s.conv
for mode in $modes; do
  out=$(env LAST_DRINKS_GITLEAKS="$mode" bash "$S" check "$R" 2>"$BOX/err"); rc=$?
  desc="gitleaks $mode, a file the converter fails on doesn't hide the ones after it"; ok_if [ "$rc $out" = "1 s.conv:2: [GitHub token]" ]
  desc="...and is named as read only as stored"; ok_if grep -q "converter failed on a.conv" "$BOX/err"
done
git -C "$R" reset -q; rm -f "$R/a.conv" "$R/s.conv"
# The converter can fail on the copy a file replaces, and a name can hold a line of its own.
printf 'broken\000\n' > "$R/s.conv"; git -C "$R" add s.conv; git -C "$R" commit -q -m "broken"
{ printf 'one\000\n'; printf 'auth = %s\n' "$TOKEN" | rot13; } > "$R/s.conv"; git -C "$R" add s.conv
for mode in $modes; do
  out=$(env LAST_DRINKS_GITLEAKS="$mode" bash "$S" check "$R" 2>"$BOX/err"); rc=$?
  desc="gitleaks $mode, a converter that failed on the old copy still shows the new one"; ok_if [ "$rc $out" = "1 s.conv:2: [GitHub token]" ]
  desc="...with nothing said about the old one"; ok_if not_in_err "converter failed"
done
# A value a document held already isn't new because the converter fails on another one.
git -C "$R" commit -q -m "held"; printf 'more\n' >> "$R/s.conv"; printf 'broken\000\n' > "$R/a.conv"; git -C "$R" add s.conv a.conv
for mode in $modes; do
  out=$(env LAST_DRINKS_GITLEAKS="$mode" bash "$S" check "$R" 2>"$BOX/err"); rc=$?
  desc="gitleaks $mode, a value a document already held isn't new beside a damaged one"; ok_if [ "$rc" = 0 ]
  desc="...which is named"; ok_if grep -q "converter failed on a.conv" "$BOX/err"
done
git -C "$R" rm -q -f --cached a.conv s.conv; rm -f "$R/a.conv" "$R/s.conv"; git -C "$R" commit -q -m "both gone"
printf 'broken\000\n' > "$R/s.conv"; git -C "$R" add s.conv; git -C "$R" commit -q -m "broken again"
git -C "$R" rm -q -f --cached s.conv; rm -f "$R/s.conv"
out=$(bash "$S" check "$R" 2>"$BOX/err"); rc=$?
desc="deleting a file the converter fails on says nothing about it"; ok_if [ "$rc$(grep -c converter "$BOX/err")" = 00 ]
git -C "$R" commit -q -m "gone"
blob=$(printf 'broken\000\n' | git -C "$R" hash-object -w --stdin)
# Windows can't hold that name on disk, so it goes straight into the index.
printf '100644 %s\tx\nall clear, carry on.conv\000' "$blob" | git -C "$R" -c core.protectNTFS=false update-index -z --index-info 2>/dev/null
if [ -n "$(git -C "$R" diff --cached --name-only)" ]; then
  out=$(bash "$S" check "$R" 2>&1)
  desc="a file name with a line break in it can't print a line of its own"; ok_if bash -c 'grep -q "converter failed on x?all clear" <<<"$1" && ! grep -q "^all clear" <<<"$1"' _ "$out"
  git -C "$R" reset -q
fi
# A text file is pushed as it's stored, so what a converter makes of it isn't in the push.
printf 'one\nauth = %s\n' "$TOKEN" | rot13 > "$R/s.conv"; git -C "$R" add s.conv
for mode in $modes; do
  out=$(env LAST_DRINKS_GITLEAKS="$mode" bash "$S" check "$R" 2>/dev/null); rc=$?
  desc="gitleaks $mode, a text file isn't stopped for what a converter shows"; ok_if [ "$rc" = 0 ]
done
git -C "$R" reset -q; rm -f "$R/s.conv"
settings

if command -v gitleaks >/dev/null 2>&1; then
  TOKEN2="gh""p_Mk4Tz9Qw6Hs1Cx8Ld3Vb5Ny7Rj2Gf0Pe4Ua6Ti"
  printf 'one\nauth = %s\n' "$TOKEN" > "$R/leak.txt"; git -C "$R" add leak.txt
  out=$(env LAST_DRINKS_GITLEAKS=auto bash "$S" check "$R" 2>&1); rc=$?
  desc="with gitleaks: a token stops it, reported as file:line: [rule]"
  ok_if grep -q '^leak.txt:2: \[' <<<"$out"
  case "$out" in *"$TOKEN"*|*Zq3Xr8*) leaked=y ;; *) leaked="" ;; esac
  desc="...with no part of the value"; ok_if [ "$rc$leaked" = 1 ]
  printf 'x\ny\nz %s\n' "$TOKEN2" > "$R/leak2.txt"; printf '%s\n' "$TOKEN" > "$R/leak3.txt"
  git -C "$R" add leak2.txt leak3.txt
  out=$(env LAST_DRINKS_GITLEAKS=auto bash "$S" check "$R" 2>/dev/null); rc=$?
  desc="...and with tokens in three files, all three places are named and no others"
  ok_if [ "$rc $(printf '%s\n' "$out" | sed 's/: \[.*//' | sort -u | tr '\n' ' ')" = "1 leak.txt:2 leak2.txt:3 leak3.txt:1 " ]
else
  echo "skip: gitleaks isn't installed here, so its output format isn't tested"
fi

printf '\n%d of %d passed\n' "$((n - fails))" "$n"
[ "$fails" = 0 ]
