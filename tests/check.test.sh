#!/usr/bin/env bash
# Tests for `last-drinks.sh check`, the scan of staged changes for secret-shaped values:
#
#   bash tests/check.test.sh
#
# The fixtures are made-up values, assembled at run time, so this file itself holds nothing a
# secret scanner would match. The built-in patterns are tested (LAST_DRINKS_GITLEAKS=off). When
# gitleaks is installed, one more case checks that its findings come out as file and line only.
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

if command -v gitleaks >/dev/null 2>&1; then
  git -C "$R" commit -q -m "base" 2>/dev/null
  TOKEN="gh""p_Zq3Xr8Lm2Pd7Vt1Ns6Kw9Bh4Jc5Fy0Ga7Ue2Rb"
  printf 'one\nauth = %s\n' "$TOKEN" > "$R/leak.txt"; git -C "$R" add leak.txt
  out=$(env LAST_DRINKS_GITLEAKS=auto bash "$S" check "$R" 2>&1); rc=$?
  desc="with gitleaks: a token stops it, reported as file:line: [rule]"
  ok_if grep -q '^leak.txt:2: \[' <<<"$out"
  case "$out" in *"$TOKEN"*|*Zq3Xr8*) leaked=y ;; *) leaked="" ;; esac
  desc="...with no part of the value"; ok_if [ "$rc$leaked" = 1 ]
else
  echo "skip: gitleaks isn't installed here, so its output format isn't tested"
fi

printf '\n%d of %d passed\n' "$((n - fails))" "$n"
[ "$fails" = 0 ]
