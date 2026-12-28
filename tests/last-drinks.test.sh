#!/usr/bin/env bash
# Tests for last-drinks.sh, against throwaway repos in a temporary folder. Run from anywhere:
#
#   bash tests/last-drinks.test.sh
#
# Each repo gets a local bare "origin", a clone that plays this machine, and a second clone that
# plays another machine or a cloud session. The pull-request path runs against a gh stand-in that
# records its calls; the real GitHub side isn't covered. Git runs with a settings file of its
# own, so the user's git settings (signing, hooks, line endings) can't change a result. The
# folder is removed at the end.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
S="$HERE/../skills/last-drinks/scripts/last-drinks.sh"
# shellcheck source=../skills/last-drinks/scripts/config.sh
. "$HERE/../skills/last-drinks/scripts/config.sh"
BOX=$(mktemp -d "${TMPDIR:-/tmp}/ld-test.XXXXXX") || exit 2
BOX=$(canon "$BOX")
[ -n "$BOX" ] && [ -d "$BOX" ] || { echo "no sandbox folder" >&2; exit 2; }
trap 'cd / && rm -rf "$BOX"' EXIT

printf '[user]\n\tname = Test\n\temail = test@example.invalid\n[commit]\n\tgpgsign = false\n[core]\n\tautocrlf = false\n[init]\n\tdefaultBranch = main\n' > "$BOX/gitconfig"
export GIT_CONFIG_GLOBAL="$BOX/gitconfig" GIT_CONFIG_NOSYSTEM=1
export LAST_DRINKS_HOME="$BOX/home" LAST_DRINKS_GITLEAKS=off
export DOXBLOCK_HOME="$BOX/no-doxblock"   # a real doxblock set up on this machine stays out of it
mkdir -p "$BOX/home" "$BOX/remote" "$BOX/seed" "$BOX/code" "$BOX/other" "$BOX/bin"
BIN="$BOX/bin"
if [ "$IS_WIN" = 1 ]; then BIN=$(cygpath -u "$BOX/bin"); fi
DAY=$(TZ=UTC0 date +%F)
printf '%s\n' '# last-drinks settings' '' '## Settings' '' "- repos: $BOX/code" '- prefix: b' '- tz: UTC0' \
  '- label: Test Box' '- session branches: b/*, claude/*, worktree-*' '' '## Repos' '' \
  '### prdemo' '- land: pr' '' '### gated' "- before landing: \`bash \"$BOX/gate.sh\"\`" '' \
  '### parkonly' '- land: park' '' '### public' '- title: short' > "$BOX/home/config.md"

n=0; fails=0
pass() { n=$((n + 1)); printf 'ok   %s\n' "$1"; }
fail() {
  n=$((n + 1)); fails=$((fails + 1)); printf 'FAIL %s\n' "$1"
  [ -z "${last:-}" ] || printf '%s\n' "$last" | sed 's/^/     | /'
  [ -z "${out:-}" ] || { printf '     output under test:\n'; printf '%s\n' "$out" | sed 's/^/     | /'; }
}
# `last` holds what the checked command printed; `out` holds the last-drinks output under test.
check()  { local d="$1"; shift; if last=$("$@" 2>&1); then pass "$d"; else fail "$d"; fi; }
refuse() { local d="$1"; shift; if last=$("$@" 2>&1); then fail "$d"; else pass "$d"; fi; }
not() { ! "$@"; }
run() { bash "$S" "$@"; }
has() { grep -q -- "$1" <<<"$out"; }
lacks() { ! grep -q -- "$1" <<<"$out"; }
is() { [ "$1" = "$2" ]; }
on_origin() { git --git-dir="$BOX/remote/$1.git" rev-parse -q --verify "refs/heads/$2" >/dev/null; }
origin_has() { git --git-dir="$BOX/remote/$1.git" show "$2:$3" 2>/dev/null | grep -qx -- "$4"; }  # <repo> <ref> <file> <line>
subject_of() { git --git-dir="$BOX/remote/$1.git" log -1 --format=%s "$2"; }
local_branch() { git -C "$1" rev-parse -q --verify "refs/heads/$2" >/dev/null; }

# A bare origin with one commit on <branch>, cloned into code/ (this machine) and other/.
make_repo() {  # <name> <default branch>
  git init -q --bare -b "$2" "$BOX/remote/$1.git"
  git init -q -b "$2" "$BOX/seed/$1"
  printf 'one\n' > "$BOX/seed/$1/a.txt"
  printf '| row |\n' > "$BOX/seed/$1/log.md"
  printf 'ignored.txt\nnode_modules/\n' > "$BOX/seed/$1/.gitignore"
  git -C "$BOX/seed/$1" add a.txt log.md .gitignore
  git -C "$BOX/seed/$1" commit -q -m init
  git -C "$BOX/seed/$1" push -q "$BOX/remote/$1.git" "$2"
  git clone -q "$BOX/remote/$1.git" "$BOX/code/$1"
  git clone -q "$BOX/remote/$1.git" "$BOX/other/$1"
}
commit_in() {  # <folder> <file> <text> <message>: append text to file and commit it
  printf '%s\n' "$3" >> "$1/$2"; git -C "$1" add "$2"; git -C "$1" commit -q -m "$4"
}
# Run from inside the sandbox (no repo above it), so a bug that reaches for "the current folder"
# fails here instead of touching a real repo.
cd "$BOX" || exit 2
if git rev-parse --git-dir >/dev/null 2>&1; then echo "the sandbox is inside a git repo; stopping" >&2; exit 2; fi
make_repo demo main
O="$BOX/other/demo"
WTS="$BOX/code/.worktrees"

# --- start
out=$(run start demo feat 2>&1); rc=$?
WT="$WTS/b-$DAY-feat/demo"
check "start makes the worktree beside the clones, in .worktrees" is "$rc$(test -d "$WT" && echo y)" 0y
check "start names the branch <prefix>/<date>-<slug>" is "$(git -C "$WT" symbolic-ref --short HEAD)" "b/$DAY-feat"
check "start prints the worktree" has "Worktree: $WT"
check "start doesn't push the branch" not on_origin demo "b/$DAY-feat"
out=$(run start demo feat 2>&1)
check "start again only says where it is" has "Already started"
refuse "start refuses a bad slug" run start demo Bad_Slug
refuse "start refuses a name that isn't a clone" run start nope feat
out=$(run start demo 2026-01-02-dated 2>&1)
check "start drops a date at the front of the slug" has "the slug is dated"
out=$(run status --no-fetch 2>&1)
check "status lists the worktree" has "worktree \[b/$DAY-feat\]"

# --- land
commit_in "$WT" a.txt two "edit a"
out=$(run land "$WT" -m "Summary line" 2>&1); rc=$?
check "land succeeds" is "$rc" 0
check "origin's main has the change" origin_has demo main a.txt two
check "the landing commit is named after the branch and the label" is "$(subject_of demo main)" "Merge b/$DAY-feat (landed on Test Box)"
check "the landing commit is a merge" is "$(git --git-dir="$BOX/remote/demo.git" log -1 --format=%p main | wc -w | tr -d ' ')" 2
check "the summary is its body" bash -c 'git --git-dir="$1" log -1 --format=%b main | grep -q "Summary line"' _ "$BOX/remote/demo.git"
check "land fast-forwards the clone's own folder" grep -q two "$BOX/code/demo/a.txt"
check "the branch now sits on the landed commit" is "$(git -C "$WT" rev-parse HEAD)" "$(git --git-dir="$BOX/remote/demo.git" rev-parse main)"
out=$(run land "$WT" 2>&1)
check "land with nothing new says so" has "Nothing to land"

# --- main moved on the other machine, in a different file
git -C "$O" pull -q; printf 'x\n' > "$O/b.txt"; git -C "$O" add b.txt; git -C "$O" commit -q -m "other machine"; git -C "$O" push -q
commit_in "$WT" a.txt three "edit a again"
out=$(run land "$WT" 2>&1); rc=$?
check "land merges in what the other machine pushed" is "$rc" 0
check "...and says it came in" has "came in on the way"
check "...and main has both" bash -c 'git --git-dir="$1" show main:b.txt >/dev/null && git --git-dir="$1" show main:a.txt | grep -q three' _ "$BOX/remote/demo.git"

# --- both sides append to the same table: conflict, resolve, land
git -C "$O" pull -q; commit_in "$O" log.md '| other row |' "other row"; git -C "$O" push -q
commit_in "$WT" log.md '| my row |' "my row"
out=$(run land "$WT" 2>&1); rc=$?
check "a conflict stops land with exit 1" is "$rc" 1
check "...naming the file" has "log.md"
refuse "land refuses while the merge is unresolved" run land "$WT"
printf '| row |\n| other row |\n| my row |\n' > "$WT/log.md"
git -C "$WT" add log.md; git -C "$WT" commit -q --no-edit
out=$(run land "$WT" 2>&1); rc=$?
check "land goes through once the conflict is resolved" is "$rc" 0
check "...with both rows on main" bash -c 'git --git-dir="$1" show main:log.md | grep -q "other row" && git --git-dir="$1" show main:log.md | grep -q "my row"' _ "$BOX/remote/demo.git"

# --- refusals
printf 'dirty\n' >> "$WT/a.txt"
refuse "land refuses uncommitted changes" run land "$WT"
git -C "$WT" checkout -q -- a.txt
printf 'new\n' > "$WT/untracked.txt"
refuse "land refuses untracked files" run land "$WT"
rm "$WT/untracked.txt"
out=$(run land "$BOX/code/demo" 2>&1); rc=$?
check "land refuses the clone's own folder on its default branch" is "$rc" 1
check "...and says how to start a branch there" has "--here"
refuse "finish refuses it too" run finish "$BOX/code/demo"
out=$(run land "$WT" -m 2>&1); rc=$?
check "-m with no summary is a bad command (exit 2)" is "$rc" 2
mkdir -p "$WT/sub"
out=$(run land "$WT/sub" 2>&1); rc=$?
check "land refuses a subfolder of the worktree, naming its top folder" is "$rc$(has 'top folder' && echo y)" 1y
rmdir "$WT/sub"

# --- someone's uncommitted edit in the clone's own folder
printf 'local edit\n' >> "$BOX/code/demo/a.txt"
commit_in "$WT" a.txt four "edit four"
out=$(run land "$WT" 2>&1); rc=$?
check "land works while the clone's folder holds someone's edit" is "$rc" 0
check "...and, with the edit in a file that's landing, leaves that folder alone" has "Couldn't fast-forward"
check "...with the edit intact" grep -q "local edit" "$BOX/code/demo/a.txt"
git -C "$BOX/code/demo" checkout -q -- a.txt
git -C "$BOX/code/demo" merge -q --ff-only origin/main
printf 'local edit\n' >> "$BOX/code/demo/log.md"
commit_in "$WT" a.txt four-b "edit four b"
out=$(run land "$WT" 2>&1); rc=$?
check "with the edit in another file, land fast-forwards the clone's folder" is "$rc$(has 'Fast-forwarded' && echo y)" 0y
check "...keeping the edit" grep -q "local edit" "$BOX/code/demo/log.md"
git -C "$BOX/code/demo" checkout -q -- log.md

# --- finish
commit_in "$WT" a.txt five "edit five"
out=$(run finish "$WT" 2>&1); rc=$?
check "finish lands and cleans up" is "$rc" 0
check "...the worktree is gone" test ! -e "$WT"
check "...the session folder is gone" test ! -e "$(dirname "$WT")"
check "...the worktrees folder stays" test -d "$WTS"
check "...the local branch is gone" not local_branch "$BOX/code/demo" "b/$DAY-feat"
check "...and main has the last commit" origin_has demo main a.txt five

# --- park, then resume
out=$(run start demo wip 2>&1)
W2="$WTS/b-$DAY-wip/demo"
printf 'wip\n' > "$W2/w.txt"; git -C "$W2" add w.txt; git -C "$W2" commit -q -m "WIP: thing" -m "State: half done"
out=$(run park "$W2" 2>&1); rc=$?
check "park succeeds" is "$rc" 0
check "...pushes the branch" on_origin demo "b/$DAY-wip"
check "...removes the worktree" test ! -e "$W2"
check "...shows the note in the last commit" has "State: half done"
check "...and says how to resume" has "resume"
out=$(run resume demo "b/$DAY-wip" 2>&1); rc=$?
check "resume brings it back" is "$rc$(test -f "$W2/w.txt" && echo y)" 0y
check "...and prints the note" has "half done"
out=$(run resume demo "b/$DAY-wip" 2>&1)
check "resume again only says where it is" has "Already open"
out=$(run finish "$W2" 2>&1); rc=$?
check "finish after resume lands it" is "$rc" 0
check "...and deletes the branch on origin" not on_origin demo "b/$DAY-wip"

# --- a cloud session's branch, only on origin
git -C "$O" pull -q
git -C "$O" switch -q -c claude/fix-typo
printf 'cloud\n' > "$O/c.txt"; git -C "$O" add c.txt
git -C "$O" commit -q -m "Fix typo" -m "State: done. Next: land it."
git -C "$O" push -q -u origin claude/fix-typo
git -C "$O" switch -q main
out=$(run status 2>&1)
check "status lists a session branch that's only on origin, with its subject" has "origin/claude/fix-typo (.*): Fix typo"
out=$(run resume demo claude/fix-typo 2>&1); rc=$?
W3="$WTS/claude-fix-typo/demo"
check "resume opens a branch that's only on origin" is "$rc$(test -f "$W3/c.txt" && echo y)" 0y
check "...and prints its note" has "Next: land it"
out=$(run sync "$W3" 2>&1); rc=$?
check "sync works" is "$rc" 0
out=$(run finish "$W3" -m "Cloud fix" 2>&1); rc=$?
check "finish lands the cloud branch" is "$rc" 0
check "...main has it" origin_has demo main c.txt cloud
check "...under a merge that names it" bash -c 'case "$1" in "Merge claude/fix-typo"*) ;; *) exit 1 ;; esac' _ "$(subject_of demo main)"
check "...and origin no longer has the branch" not on_origin demo claude/fix-typo

# --- branches status leaves out, and the skip setting
git -C "$O" push -q origin "main:refs/heads/release-train"
git -C "$O" switch -q -c feature-x; commit_in "$O" a.txt fx "feature x"; git -C "$O" push -q -u origin feature-x; git -C "$O" switch -q main
out=$(run status 2>&1)
check "status leaves out branches that aren't session branches" lacks "feature-x"
check "...and merged ones that aren't" lacks "release-train"

# --- a clone's own folder that someone switched to another branch
git -C "$BOX/code/demo" switch -q -c legacy-branch
out=$(run start demo offdef 2>&1)
check "start leaves an off-default clone folder alone" has "left alone"
out=$(run status --no-fetch 2>&1)
check "status flags it" has "own folder is on legacy-branch"
git -C "$BOX/code/demo" switch -q main
out=$(run finish "$WTS/b-$DAY-offdef/demo" 2>&1); rc=$?
check "finish with no commits just cleans up" is "$rc$(test -e "$WTS/b-$DAY-offdef" || echo gone)" 0gone
out=$(run finish "$WTS/b-$DAY-dated/demo" 2>&1)

# --- a branch name that's already taken
git -C "$O" push -q origin "main:refs/heads/b/$DAY-taken"
refuse "start refuses a branch that exists on origin" run start demo taken

# --- prune: delete a leftover branch only when its work is in main
git -C "$O" checkout -q main; git -C "$O" pull -q
git -C "$O" push -q origin "main:refs/heads/pm"                       # merged: main's own tip
git -C "$BOX/code/demo" fetch -q; git -C "$BOX/code/demo" branch -q pm origin/pm
git -C "$O" checkout -q -b pu; printf 'u\n' > "$O/u.txt"; git -C "$O" add u.txt; git -C "$O" commit -q -m unmerged
git -C "$O" push -q origin pu
git -C "$O" checkout -q main; git -C "$O" checkout -q -b ps; printf 's\n' > "$O/s.txt"; git -C "$O" add s.txt; git -C "$O" commit -q -m "squashed later"
git -C "$O" push -q origin ps
git -C "$O" checkout -q main; git -C "$O" merge -q --squash ps >/dev/null; git -C "$O" commit -q -m "Squash of ps (#3)"; git -C "$O" push -q origin main
SQ=$(git -C "$O" rev-parse HEAD)
git -C "$O" checkout -q -b pd; printf 'd\n' > "$O/d.txt"; git -C "$O" add d.txt; git -C "$O" commit -q -m different; git -C "$O" push -q origin pd
git -C "$O" checkout -q main
out=$(run prune demo pm 2>&1); rc=$?
check "prune deletes a merged branch" is "$rc" 0
check "...here and on origin" bash -c '! git -C "$1" rev-parse -q --verify refs/heads/pm && ! git --git-dir="$2" rev-parse -q --verify refs/heads/pm' _ "$BOX/code/demo" "$BOX/remote/demo.git"
out=$(run prune demo pu 2>&1); rc=$?
check "prune refuses a branch with work main lacks" is "$rc" 1
check "...and leaves it on origin" on_origin demo pu
out=$(run prune demo ps 2>&1); rc=$?
check "prune refuses a squash-merged branch without --same-as" is "$rc$(on_origin demo ps && echo y)" 1y
check "...and says how to name the squash commit" has "same-as"
out=$(run prune demo pd --same-as "$SQ" 2>&1); rc=$?
check "prune refuses --same-as a commit that makes a different change" is "$rc$(on_origin demo pd && echo y)" 1y
out=$(run prune demo ps --same-as "$SQ" 2>&1); rc=$?
check "prune deletes a branch that makes the same change as its squash commit" is "$rc" 0
check "...from origin" not on_origin demo ps
out=$(run start demo hold 2>&1)
out=$(run prune demo "b/$DAY-hold" 2>&1); rc=$?
check "prune refuses a branch a worktree has checked out" is "$rc" 1
refuse "prune refuses the default branch" run prune demo main

# --- master as the default branch
make_repo old master
out=$(run start old fix 2>&1)
W5="$WTS/b-$DAY-fix/old"
check "start finds master as the default branch" has "from origin/master"
commit_in "$W5" a.txt p "old fix"
out=$(run finish "$W5" 2>&1); rc=$?
check "finish lands into master and cleans up" is "$rc$(test -e "$W5" || echo gone)" 0gone
check "...and origin's master has the change" origin_has old master a.txt p

# --- the repo's "before landing" check
make_repo gated main
printf '%s\n' 'printf "%s|%s|%s|%s|%s\n" "$PWD" "$LD_BRANCH" "$LD_DEFAULT" "$LD_BASE" "$(basename "$LD_REPO")" >> "$GATE_LOG"' \
  'git log -1 --format=%s | grep -q fail && { echo "gate says no"; exit 3; }' \
  'git log -1 --format=%s | grep -q rewrite && echo rewritten >> a.txt' 'echo "gate says yes"' > "$BOX/gate.sh"
export GATE_LOG="$BOX/gate.log"
out=$(run start gated ok 2>&1); WG="$WTS/b-$DAY-ok/gated"
commit_in "$WG" a.txt g "fine"
out=$(run land "$WG" 2>&1); rc=$?
check "a passing before-landing check lands" is "$rc" 0
check "...shows its output" has "gate says yes"
check "...ran in the worktree with the branch, default and base" grep -q "b-$DAY-ok/gated|b/$DAY-ok|main|origin/main|gated" "$GATE_LOG"
commit_in "$WG" a.txt h "please fail"
out=$(run land "$WG" 2>&1); rc=$?
check "a failing before-landing check refuses" is "$rc" 1
check "...with its output and exit code" bash -c 'grep -q "gate says no" <<<"$1" && grep -q "exit 3" <<<"$1"' _ "$out"
check "...and nothing reaches main" not origin_has gated main a.txt h
out=$(run start gated rw 2>&1); WG2="$WTS/b-$DAY-rw/gated"
commit_in "$WG2" a.txt r "please rewrite"
out=$(run land "$WG2" 2>&1); rc=$?
check "a before-landing check that edits files refuses: it checked a different tree" is "$rc$(has 'changed files' && echo y)" 1y
check "...and nothing reaches main" not origin_has gated main a.txt r

# --- land: park (park only)
make_repo parkonly main
out=$(run start parkonly p 2>&1); WP="$WTS/b-$DAY-p/parkonly"
commit_in "$WP" a.txt q "parked work"
out=$(run land "$WP" 2>&1); rc=$?
check "a park-only repo refuses land" is "$rc" 1
check "...and says to park it" has "park only"
refuse "...and finish" run finish "$WP"
out=$(run park "$WP" 2>&1); rc=$?
check "...but parks" is "$rc$(on_origin parkonly "b/$DAY-p" && echo y)" 0y

# --- title: short (a repo whose history strangers read)
make_repo public main
out=$(run start public tidy 2>&1); WU="$WTS/b-$DAY-tidy/public"
commit_in "$WU" a.txt t "tidy"
out=$(run finish "$WU" 2>&1)
check "title: short names the merge after the slug only" is "$(subject_of public main)" "Merge tidy"

# --- one session in the clone's own folder (--here)
make_repo solo main
SO="$BOX/code/solo"
printf 'unsaved\n' >> "$SO/a.txt"
out=$(run start solo fix --here 2>&1); rc=$?
check "start --here makes a branch in the clone's own folder" is "$rc$(git -C "$SO" symbolic-ref --short HEAD)" "0b/$DAY-fix"
check "...carrying the uncommitted work" grep -q unsaved "$SO/a.txt"
check "...and makes no worktree" test ! -e "$WTS/b-$DAY-fix/solo"
git -C "$SO" commit -q -am "solo fix"
out=$(run land "$SO" 2>&1); rc=$?
check "land works from the clone's own folder" is "$rc" 0
check "...and leaves it on the branch" is "$(git -C "$SO" symbolic-ref --short HEAD)" "b/$DAY-fix"
commit_in "$SO" a.txt more "more solo"
out=$(run finish "$SO" 2>&1); rc=$?
check "finish from the clone's own folder lands" is "$rc" 0
check "...main has it" origin_has solo main a.txt more
check "...the folder is back on main, up to date" is "$(git -C "$SO" symbolic-ref --short HEAD) $(git -C "$SO" rev-parse HEAD)" "main $(git --git-dir="$BOX/remote/solo.git" rev-parse main)"
check "...and the branch is gone" not local_branch "$SO" "b/$DAY-fix"
out=$(run start solo later --here 2>&1)
commit_in "$SO" a.txt half "WIP: half"
out=$(run park "$SO" 2>&1); rc=$?
check "park from the clone's own folder pushes the branch" is "$rc$(on_origin solo "b/$DAY-later" && echo y)" 0y
check "...and puts the folder back on main" is "$(git -C "$SO" symbolic-ref --short HEAD)" main
check "...saying how to resume here" has "--here"
out=$(run resume solo "b/$DAY-later" --here 2>&1); rc=$?
check "resume --here switches the folder back to the branch" is "$rc$(git -C "$SO" symbolic-ref --short HEAD)" "0b/$DAY-later"
out=$(run start solo again --here 2>&1); rc=$?
check "start --here refuses when the folder is already on a branch" is "$rc" 1
out=$(run finish "$SO" 2>&1)

# --- a worktree Claude Code made (<repo>/.claude/worktrees/<name>, branch worktree-<name>)
make_repo cc main
CC="$BOX/code/cc"
git -C "$CC" worktree add -q -b worktree-tidy "$CC/.claude/worktrees/tidy" origin/main
WC="$CC/.claude/worktrees/tidy"
commit_in "$WC" a.txt cc "from claude code"
out=$(run finish "$WC" 2>&1); rc=$?
check "finish lands a worktree Claude Code made" is "$rc" 0
check "...main has it" origin_has cc main a.txt cc
check "...leaves the worktree for Claude Code to remove" test -d "$WC"
check "...and says so" has "Claude Code's own"
commit_in "$WC" a.txt cc2 "more"
out=$(run park "$WC" 2>&1); rc=$?
check "park pushes a Claude Code worktree's branch and leaves the folder" is "$rc$(on_origin cc worktree-tidy && echo y)$(test -d "$WC" && echo y)" 0yy

# --- a pull-request repo, through a gh stand-in that logs every call
make_repo prdemo main
GH_LOG="$BOX/gh.log"; export GH_LOG
printf '%s\n' '#!/usr/bin/env bash' 'printf "%s\n" "$*" >> "$GH_LOG"' 'case "$*" in' \
  '  "pr view"*"url,state"*) exit 0 ;;' \
  '  "pr create"*) echo https://example.invalid/pull/12 ;;' \
  '  "pr view"*"--json title"*) echo "Parser rewrite, final" ;;' \
  '  "pr view"*"--json number"*) echo 12 ;;' \
  '  "pr view"*"headRefOid"*) m="$GH_LOG.merged.$(printf "%s" "$3" | tr / -)"' \
  '    if [ -f "$m" ]; then echo "MERGED $(cat "$m") main"; elif [ -n "${FAKE_PR_STATE:-}" ]; then echo "$FAKE_PR_STATE ${FAKE_PR_HEAD:-} ${FAKE_PR_BASE:-main}"; else exit 1; fi ;;' \
  '  "pr merge"*) [ "${FAKE_MERGE_FAIL:-}" != 1 ] || exit 1' \
  '    git rev-parse HEAD > "$GH_LOG.merged.$(git symbolic-ref --short HEAD | tr / -)" ;;' \
  '  *) exit 1 ;;' 'esac' > "$BOX/bin/gh"
chmod +x "$BOX/bin/gh"
gh_run() { env PATH="$BIN:$PATH" bash "$S" "$@"; }
pr_creates() { grep -c "pr create --base main --head b/$DAY-$1" "$GH_LOG"; }
pr_land() {  # <slug>: start, commit, land; sets out, rc
  local w="$WTS/b-$DAY-$1/prdemo"
  run start prdemo "$1" >/dev/null 2>&1
  printf '%s\n' "$1" >> "$w/a.txt"; git -C "$w" commit -q -am "$1"
  out=$(gh_run land "$w" -m "$1" 2>&1); rc=$?
}
out=$(run start prdemo parser 2>&1); W7="$WTS/b-$DAY-parser/prdemo"
commit_in "$W7" a.txt x "WIP: parser rewrite"
out=$(gh_run land "$W7" -m "Parser rewrite, final" 2>&1); rc=$?
check "land opens and squash-merges a pull request when the repo is set to pr" is "$rc" 0
check "...naming the squash commit after the pull request, not the commit" \
  grep -qx -- "pr merge https://example.invalid/pull/12 --squash --subject Parser rewrite, final (#12)" "$GH_LOG"
pr_land again
WA="$WTS/b-$DAY-again/prdemo"
commit_in "$WA" a.txt more "more after landing"
c0=$(pr_creates again)
out=$(env FAKE_MERGE_FAIL=1 PATH="$BIN:$PATH" bash "$S" finish "$WA" 2>&1); rc=$?
check "finish after a land and more commits doesn't take the old merged PR as landed" is "$rc" 1
check "...says the earlier one merged, but not this commit" has "merged, but not this commit"
check "...opens a new one for the new commits" is "$(pr_creates again)" "$((c0 + 1))"
check "...and while that can't merge, keeps the worktree and the branch" bash -c 'test -d "$1" && git -C "$2" rev-parse -q --verify "refs/heads/$3" >/dev/null' _ "$WA" "$BOX/code/prdemo" "b/$DAY-again"
out=$(gh_run finish "$WA" 2>&1); rc=$?
check "once the new one merges at HEAD, finish lands and cleans up" is "$rc$(test -e "$WA" || echo gone)" 0gone
out=$(run start prdemo reused 2>&1); WR="$WTS/b-$DAY-reused/prdemo"
commit_in "$WR" a.txt reused "reused name"
out=$(env FAKE_PR_STATE=MERGED FAKE_PR_HEAD=0123456789abcdef0123456789abcdef01234567 FAKE_MERGE_FAIL=1 PATH="$BIN:$PATH" bash "$S" finish "$WR" 2>&1); rc=$?
check "a reused branch name: an old PR merged elsewhere isn't this branch's landing" is "$rc$(test -d "$WR" && echo y)" 1y
pr_land same
WS="$WTS/b-$DAY-same/prdemo"
c0=$(pr_creates same)
out=$(gh_run finish "$WS" 2>&1); rc=$?
check "the merged PR's head is HEAD: finish counts it landed and cleans up" is "$rc$(test -e "$WS" || echo gone)" 0gone
check "...with no new PR" is "$(pr_creates same)" "$c0"
pr_land syncd
WY="$WTS/b-$DAY-syncd/prdemo"
XO="$BOX/other/prdemo"
git -C "$XO" pull -q; commit_in "$XO" a.txt syncd "Squash of syncd (#40)"; git -C "$XO" push -q
out=$(run sync "$WY" 2>&1)
c0=$(pr_creates syncd)
out=$(gh_run finish "$WY" 2>&1); rc=$?
check "land, sync, finish: nothing new, so no new PR and a clean finish" is "$rc$(test -e "$WY" || echo gone)$(pr_creates syncd)" "0gone$c0"
check "...saying there's nothing new to land" has "nothing new to land"
out=$(run start prdemo otherbase 2>&1); WB="$WTS/b-$DAY-otherbase/prdemo"
commit_in "$WB" a.txt ob "other base"
out=$(env FAKE_PR_STATE=MERGED FAKE_PR_HEAD="$(git -C "$WB" rev-parse HEAD)" FAKE_PR_BASE=release FAKE_MERGE_FAIL=1 PATH="$BIN:$PATH" bash "$S" finish "$WB" 2>&1); rc=$?
check "a PR merged at HEAD but into another base isn't counted: the branch is kept" is "$rc$(test -d "$WB" && echo y)" 1y
pr_land moved
WM="$WTS/b-$DAY-moved/prdemo"
git -C "$XO" fetch -q; git -C "$XO" checkout -q -b moved-web "origin/b/$DAY-moved"
printf 'web\n' > "$XO/w.txt"; git -C "$XO" add w.txt; git -C "$XO" commit -q -m "Apply suggestion"
git -C "$XO" push -q origin "HEAD:refs/heads/b/$DAY-moved"; git -C "$XO" checkout -q main
commit_in "$WM" a.txt local "local more"
out=$(gh_run land "$WM" 2>&1); rc=$?
check "the PR branch moved on the website: land stops and says so" is "$rc$(has 'Update branch' && echo y)" 1y

# --- finish deletes origin/<branch> only when everything on it is in HEAD
out=$(run start demo rs 2>&1); WRS="$WTS/b-$DAY-rs/demo"
commit_in "$WRS" a.txt rs "rs"
git -C "$WRS" push -q origin "HEAD:refs/heads/b/$DAY-rs"
git -C "$O" fetch -q; git -C "$O" checkout -q -b rs-other "origin/b/$DAY-rs"
printf 'Y\n' > "$O/y.txt"; git -C "$O" add y.txt; git -C "$O" commit -q -m "another session's commit"
git -C "$O" push -q origin "HEAD:refs/heads/b/$DAY-rs"; git -C "$O" checkout -q main
out=$(run finish "$WRS" 2>&1); rc=$?
check "finish refuses when origin/<branch> has commits HEAD lacks (another session pushed them)" is "$rc" 1
check "...keeping the worktree" test -d "$WRS"
check "...and those commits on origin" git --git-dir="$BOX/remote/demo.git" cat-file -e "refs/heads/b/$DAY-rs:y.txt"
git -C "$WRS" merge -q --no-edit "origin/b/$DAY-rs"
out=$(run finish "$WRS" 2>&1); rc=$?
check "merged in, finish lands them and deletes origin/<branch>" is "$rc$(test -e "$WRS" || echo gone)" 0gone
check "...origin no longer has the branch" not on_origin demo "b/$DAY-rs"
check "...and main has the other session's commit" git --git-dir="$BOX/remote/demo.git" cat-file -e main:y.txt

# --- settings: a repo given by path with no repos setting, the branch pattern, the worktrees
# folder, skip, and config
mkdir -p "$BOX/home2" "$BOX/elsewhere"
printf '%s\n' '## Settings' '- branch: work/{slug}' "- worktrees: $BOX/wts" '- tz: UTC0' > "$BOX/home2/config.md"
git init -q --bare -b main "$BOX/remote/proj.git"
git clone -q "$BOX/remote/demo.git" "$BOX/elsewhere/proj"
git -C "$BOX/elsewhere/proj" remote set-url origin "$BOX/remote/proj.git"
git -C "$BOX/elsewhere/proj" push -q origin main
out=$(env LAST_DRINKS_HOME="$BOX/home2" bash "$S" start "$BOX/elsewhere/proj" path 2>&1); rc=$?
WE="$BOX/wts/work-path/proj"
check "start takes a path to the clone" is "$rc$(test -d "$WE" && echo y)" 0y
check "...names the branch from the pattern" is "$(git -C "$WE" symbolic-ref --short HEAD)" work/path
out=$(env LAST_DRINKS_HOME="$BOX/home2" bash "$S" start proj other 2>&1); rc=$?
check "a bare name with no repos setting is refused, saying why" is "$rc$(has 'repos setting' && echo y)" 1y
out=$(cd "$BOX/elsewhere/proj" && env LAST_DRINKS_HOME="$BOX/home2" bash "$S" status --no-fetch 2>&1); rc=$?
check "status with no repos setting looks at the repo it's run in" has "worktree \[work/path\]"
out=$(env LAST_DRINKS_HOME="$BOX/home2" bash "$S" status --no-fetch 2>&1); rc=$?
check "status outside a repo, with no repos setting, says what to do" is "$rc$(has 'no repos to look at' && echo y)" 1y
commit_in "$WE" a.txt e "elsewhere"
out=$(env LAST_DRINKS_HOME="$BOX/home2" bash "$S" finish "$WE" 2>&1); rc=$?
check "finish works with a worktrees setting" is "$rc$(test -e "$WE" || echo gone)" 0gone
printf '%s\n' '## Settings' '- branch: bad..{slug}' > "$BOX/home2/config.md"
out=$(env LAST_DRINKS_HOME="$BOX/home2" bash "$S" start "$BOX/elsewhere/proj" x 2>&1); rc=$?
check "a branch pattern that gives a bad name is refused" is "$rc$(has "won't take" && echo y)" 1y
mkdir -p "$BOX/home3"
printf '%s\n' '## Settings' "- repos: $BOX/code" '- skip: demo, old' '- prefix: b' '- tz: UTC0' > "$BOX/home3/config.md"
out=$(env LAST_DRINKS_HOME="$BOX/home3" bash "$S" status --no-fetch 2>&1)
check "skip leaves repos out of status" bash -c '! grep -q "^demo " <<<"$1" && ! grep -q "^old " <<<"$1"' _ "$out"
# --- ideas and lessons from a close
out=$(run idea "Cache the dependency install in CI; it took four minutes every run" --repo demo 2>&1); rc=$?
IDEAS="$BOX/home/ideas.md"
check "idea writes to ideas.md beside the settings file by default" is "$rc$(test -f "$IDEAS" && echo y)" 0y
check "...under a heading, made once" is "$(grep -c '^# Ideas from closes' "$IDEAS")" 1
check "...as an unticked line naming the repo and the date" grep -qxF -e "- [ ] Cache the dependency install in CI; it took four minutes every run (demo, from a close on $DAY)" "$IDEAS"
check "...and says how many are waiting" has "1 idea(s) from closes now waiting"
out=$(run idea $'two\nlines\tand  spaces' 2>&1)
check "a multi-line idea becomes one line, without a repo" grep -qxF -e "- [ ] two lines and spaces (from a close on $DAY)" "$IDEAS"
out=$(run idea "rotate the key $(printf 'AK')IAQQQQQQQQQQQQQQQQ in staging" 2>&1); rc=$?
check "an idea holding a secret-shaped value isn't written" is "$rc$(grep -c QQQQ "$IDEAS")" 10
check "...and the message names the kind, not the value" bash -c 'grep -q "AWS key" <<<"$1" && ! grep -q QQQQ <<<"$1"' _ "$out"
out=$(run idea "++ the deploy token is ghp_$(printf 'Q%.0s' 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32)" 2>&1); rc=$?
check "an idea starting with ++ is still scanned, and refused" is "$rc$(grep -c QQQQ "$IDEAS")" 10
out=$(run idea -- "--repo flag is unclear in the docs" 2>&1); rc=$?
check "text starting with a dash goes after --" is "$rc$(grep -c -e '- \[ \] --repo flag is unclear in the docs (from a close' "$IDEAS")" 01
out=$(run idea "fine" --repo 'bad/name' 2>&1); rc=$?
check "a --repo that isn't a folder name is a bad command (exit 2)" is "$rc" 2
out=$(run idea 2>&1); rc=$?
check "no text is a bad command (exit 2)" is "$rc" 2
mkdir -p "$BOX/home4b"
printf '%s\n' '## Settings' "- ideas: $BOX/burn/wishlist.md" > "$BOX/home4b/config.md"
mkdir -p "$BOX/burn"; printf '# Wishlist\n\n- [ ] my own item\n' > "$BOX/burn/wishlist.md"
out=$(env LAST_DRINKS_HOME="$BOX/home4b" bash "$S" idea "Add a retry to the flaky upload test" --repo web 2>&1); rc=$?
check "the ideas setting sends ideas to another file, such as a wishlist" is "$rc$(grep -c 'Add a retry to the flaky upload test (web, from a close on' "$BOX/burn/wishlist.md")" 01
check "...leaving what's there alone, with no heading added" is "$(head -n 1 "$BOX/burn/wishlist.md")|$(grep -c 'my own item' "$BOX/burn/wishlist.md")" "# Wishlist|1"
out=$(env LAST_DRINKS_HOME="$BOX/home4b" bash "$S" config 2>&1)
check "config shows where ideas go" has "ideas: .*wishlist.md (settings file)"
printf '# Wishlist\n\n- [ ] no newline at the end' > "$BOX/burn/wishlist.md"
out=$(env LAST_DRINKS_HOME="$BOX/home4b" bash "$S" idea "Second idea" 2>&1); rc=$?
check "a file with no newline at the end keeps its last line whole" is "$rc$(grep -cxF -e '- [ ] no newline at the end' "$BOX/burn/wishlist.md")$(grep -c '^- \[ \] Second idea (from a close on' "$BOX/burn/wishlist.md")" 011
mkdir -p "$BOX/home4c" "$BOX/cwd4c"
printf '%s\n' '## Settings' '- ideas: notes/ideas.md' > "$BOX/home4c/config.md"
out=$(cd "$BOX/cwd4c" && env LAST_DRINKS_HOME="$BOX/home4c" bash "$S" idea "Relative path idea" 2>&1); rc=$?
check "a relative ideas path is read from the settings folder, not the current one" is "$rc$(test -f "$BOX/home4c/notes/ideas.md" && echo y)$(test -e "$BOX/cwd4c/notes" || echo n)" 0yn

out=$(run config 2>&1); rc=$?
check "config shows the settings file and each setting's source" bash -c 'grep -q "Settings file:" <<<"$1" && grep -q "prefix: b (settings file)" <<<"$1" && grep -q "guard: off (default)" <<<"$1"' _ "$out"
check "...and a sample branch name" has "named like: b/$DAY-example"
out=$(env LAST_DRINKS_HOME="$BOX/nowhere" bash "$S" config 2>&1)
check "with no settings file, config says the defaults apply" has "not there yet"

# --- only session branches land, park or get deleted
git -C "$O" checkout -q main; git -C "$O" pull -q
git -C "$O" switch -q -c develop; commit_in "$O" a.txt dev "develop work"; git -C "$O" push -q -u origin develop; git -C "$O" switch -q main
git -C "$BOX/code/demo" fetch -q
git -C "$BOX/code/demo" worktree add -q -b develop "$WTS/develop/demo" origin/develop
WD="$WTS/develop/demo"
out=$(run finish "$WD" 2>&1); rc=$?
check "finish refuses a branch that isn't a session branch" is "$rc$(has "isn't a session branch" && echo y)" 1y
check "...leaving the worktree, and the branch on origin" bash -c 'test -d "$1" && git --git-dir="$2" rev-parse -q --verify refs/heads/develop >/dev/null' _ "$WD" "$BOX/remote/demo.git"
check "...and main without its commits" not origin_has demo main a.txt dev
refuse "land refuses it too" run land "$WD"
refuse "and park" run park "$WD"
out=$(run finish "$WD" --any-branch 2>&1); rc=$?
check "with --any-branch, finish lands it" is "$rc" 0
check "...main has its commits" origin_has demo main a.txt dev
check "...and the branch stays, here and on origin" bash -c 'git -C "$1" rev-parse -q --verify refs/heads/develop >/dev/null && git --git-dir="$2" rev-parse -q --verify refs/heads/develop >/dev/null' _ "$BOX/code/demo" "$BOX/remote/demo.git"
git -C "$BOX/code/demo" switch -q develop
out=$(run finish "$BOX/code/demo" 2>&1); rc=$?
check "the clone's own folder on a non-session branch: finish refuses" is "$rc" 1
out=$(run start demo onit --here 2>&1); rc=$?
check "...and start --here says it isn't a session branch" is "$rc$(has "isn't a session branch" && echo y)" 1y
git -C "$BOX/code/demo" switch -q main

# --- a remote that renamed its default branch leaves origin/HEAD pointing at nothing
make_repo renamed master
out=$(run start renamed before 2>&1); WRN="$WTS/b-$DAY-before/renamed"
commit_in "$WRN" a.txt rn "before the rename"
git --git-dir="$BOX/remote/renamed.git" branch -m master main
git --git-dir="$BOX/remote/renamed.git" symbolic-ref HEAD refs/heads/main
git -C "$BOX/code/renamed" fetch -q --prune
git -C "$BOX/code/renamed" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/master
out=$(run finish "$WRN" 2>&1); rc=$?
check "a stale origin/HEAD (the remote renamed its default branch) stops finish" is "$rc$(has 'set-head origin -a' && echo y)" 1y
check "...pushing nothing: no stray master on origin" not on_origin renamed master
check "...and keeping the worktree" test -d "$WRN"
out=$(run status --no-fetch renamed 2>&1)
check "status says how to fix it" has "set-head origin -a"
refuse "start refuses too" run start renamed after
git -C "$BOX/code/renamed" remote set-head origin -a >/dev/null 2>&1
out=$(run finish "$WRN" 2>&1); rc=$?
check "once origin/HEAD is fixed, finish lands on the new default branch" is "$rc" 0
check "...main has it" origin_has renamed main a.txt rn

# --- prune deletes origin's copy under a lease: a push made since its check survives
git -C "$O" checkout -q main; git -C "$O" pull -q
git -C "$O" push -q origin "main:refs/heads/oldbranch"
git -C "$O" checkout -q -b racer; commit_in "$O" a.txt racer "pushed while prune runs"; git -C "$O" checkout -q main
REAL_GIT=$(command -v git); export REAL_GIT
mkdir -p "$BOX/race"
printf '%s\n' '#!/usr/bin/env bash' \
  'case " $* " in *" --delete "*) "$REAL_GIT" -C "$RACE_CLONE" push -q origin "racer:refs/heads/$RACE_BRANCH" ;; esac' \
  'exec "$REAL_GIT" "$@"' > "$BOX/race/git"
chmod +x "$BOX/race/git"
RACE="$BOX/race"; [ "$IS_WIN" = 0 ] || RACE=$(cygpath -u "$BOX/race")
out=$(env PATH="$RACE:$PATH" RACE_CLONE="$O" RACE_BRANCH=oldbranch bash "$S" prune demo oldbranch 2>&1); rc=$?
check "prune refuses when origin's copy moved after its check" is "$rc$(has 'did it move' && echo y)" 1y
check "...and the commit pushed meanwhile is still on origin" origin_has demo oldbranch a.txt racer

# --- two landings at once: the one that loses retries once origin has moved
git -C "$O" checkout -q main; git -C "$O" pull -q
commit_in "$O" b.txt raced "landed by another session at the same moment"
mkdir -p "$BOX/lock"
printf '%s\n' '#!/usr/bin/env bash' \
  'if [ ! -e "$RACE_ONCE" ]; then' \
  '  case " $* " in *" push "*"refs/heads/main"*)' \
  '    : > "$RACE_ONCE"; "$REAL_GIT" -C "$RACE_CLONE" push -q origin main' \
  '    echo "error: cannot lock ref '"'"'refs/heads/main'"'"': is at 1111 but expected 2222" >&2; exit 1 ;;' \
  '  esac' \
  'fi' \
  'exec "$REAL_GIT" "$@"' > "$BOX/lock/git"
chmod +x "$BOX/lock/git"
LOCK="$BOX/lock"; [ "$IS_WIN" = 0 ] || LOCK=$(cygpath -u "$BOX/lock")
out=$(run start demo racing 2>&1); WK="$WTS/b-$DAY-racing/demo"
commit_in "$WK" a.txt racing "racing"
out=$(env PATH="$LOCK:$PATH" RACE_CLONE="$O" RACE_ONCE="$BOX/lock/once" bash "$S" land "$WK" 2>&1); rc=$?
check "a push refused with 'cannot lock ref' while origin moved is retried" is "$rc$(has 'moved while landing' && echo y)" 0y
check "...and main has both landings" bash -c 'git --git-dir="$1" show main:a.txt | grep -q racing && git --git-dir="$1" show main:b.txt | grep -q raced' _ "$BOX/remote/demo.git"
out=$(run finish "$WK" 2>&1)

# --- files git ignores in a worktree aren't deleted without a word
out=$(run start demo notes 2>&1); WN="$WTS/b-$DAY-notes/demo"
commit_in "$WN" a.txt notes "notes work"
printf 'keep me\n' > "$WN/ignored.txt"
mkdir -p "$WN/node_modules/x"; printf 'x\n' > "$WN/node_modules/x/i.js"
out=$(run finish "$WN" 2>&1); rc=$?
check "finish refuses while the worktree holds ignored files that aren't caches" is "$rc$(has 'ignored.txt' && echo y)" 1y
check "...not listing caches and build output" lacks "node_modules"
check "...landing nothing" not origin_has demo main a.txt notes
refuse "park refuses too" run park "$WN"
out=$(run finish "$WN" --discard-ignored 2>&1); rc=$?
check "with --discard-ignored, finish lands and removes the worktree" is "$rc$(test -e "$WN" || echo gone)" 0gone
out=$(run start demo cache 2>&1); WCA="$WTS/b-$DAY-cache/demo"
commit_in "$WCA" a.txt cache "cache only"
mkdir -p "$WCA/node_modules/y"; printf 'y\n' > "$WCA/node_modules/y/i.js"
out=$(run finish "$WCA" 2>&1); rc=$?
check "caches and build output alone don't hold up finish" is "$rc$(test -e "$WCA" || echo gone)" 0gone

# --- what lands is scanned for secrets first, including commits no check saw
out=$(run start demo leaky 2>&1); WL="$WTS/b-$DAY-leaky/demo"
printf 'aws_id = %s\n' "AK""IAQQQQQQQQQQQQQQQQ" > "$WL/conf.txt"
git -C "$WL" add conf.txt; git -C "$WL" commit -q -m "config"
out=$(run land "$WL" 2>&1); rc=$?
check "a branch that adds a secret-shaped value isn't landed" is "$rc$(has 'secret-shaped' && echo y)" 1y
check "...naming the file and line, not the value" bash -c 'grep -q "conf.txt:1: \[AWS key\]" <<<"$1" && ! grep -q QQQQQQ <<<"$1"' _ "$out"
check "...saying not to open the files in a session" bash -c 'grep -q "open those files in a session" <<<"$1" && ! grep -qi "look at" <<<"$1"' _ "$out"
check "...and nothing reaches main" bash -c '! git --git-dir="$1" show main:conf.txt >/dev/null 2>&1' _ "$BOX/remote/demo.git"
out=$(run finish "$WL" --no-scan 2>&1); rc=$?
check "with the value known to be made up, --no-scan lands it" is "$rc" 0

# --- a file the check names is left out of the commit: nothing may push the user to commit it
out=$(run start demo leftout 2>&1); WL="$WTS/b-$DAY-leftout/demo"
commit_in "$WL" fine.txt fine "the rest of the work"
printf 'aws_id = %s\n' "AK""IAQQQQQQQQQQQQQQQQ" > "$WL/conf2.txt"
for cmd in finish land park; do
  out=$(run "$cmd" "$WL" 2>&1); rc=$?
  check "$cmd refuses with a flagged file left out, and says not to commit it" \
    bash -c '[ "$2" = 1 ] && grep -q "secret check named one of these files, don.t commit" <<<"$1"' _ "$out" "$rc"
done
check "...with nothing pushed and the file kept" is "$(on_origin demo "b/$DAY-leftout" && echo pushed)$(test -f "$WL/conf2.txt" && echo kept)" kept

# --- a park pushes too, so it's scanned the same way
git -C "$WL" add conf2.txt; git -C "$WL" commit -q -m "WIP: config"
out=$(run park "$WL" 2>&1); rc=$?
check "a park that would push a secret-shaped value is stopped" is "$rc$(has 'secret-shaped' && echo y)" 1y
check "...naming the file and line, not the value" bash -c 'grep -q "conf2.txt:1: \[AWS key\]" <<<"$1" && ! grep -q QQQQQQ <<<"$1"' _ "$out"
check "...with nothing pushed and the worktree kept" is "$(on_origin demo "b/$DAY-leftout" && echo pushed)$(test -d "$WL" && echo kept)" kept
out=$(run park "$WL" --no-scan 2>&1); rc=$?
check "--no-scan parks it" is "$rc$(on_origin demo "b/$DAY-leftout" && echo pushed)" 0pushed
out=$(run resume demo "b/$DAY-leftout" 2>&1)
commit_in "$WL" fine.txt more "WIP: more"
out=$(run park "$WL" 2>&1); rc=$?
check "a second park scans only what it adds to the branch on origin" is "$rc" 0
out=$(run start parkonly leak3 2>&1); WL="$WTS/b-$DAY-leak3/parkonly"
printf 'aws_id = %s\n' "AK""IAQQQQQQQQQQQQQQQQ" > "$WL/conf3.txt"
git -C "$WL" add conf3.txt; git -C "$WL" commit -q -m "WIP: config"
out=$(run park "$WL" 2>&1); rc=$?
check "a park-only repo is scanned too" is "$rc$(on_origin parkonly "b/$DAY-leak3" && echo pushed)" 1

# --- a park's scan covers what the branch adds, not lines origin's default branch has or had.
# With the built-in patterns, and with gitleaks where it's installed.
make_repo scans main
SCO="$BOX/other/scans"
FIXTURE="auth = gh""p_Zq3Xr8Lm2Pd7Vt1Ns6Kw9Bh4Jc5Fy0Ga7Ue2Rb"
OWN="auth = gh""p_Mk4Tz9Qw6Hs1Cx8Ld3Vb5Ny7Rj2Gf0Pe4Ua6Ti"
modes=off; if command -v gitleaks >/dev/null 2>&1; then modes="off auto"; fi
for mode in $modes; do
  export LAST_DRINKS_GITLEAKS="$mode"
  commit_in "$SCO" "old-$mode.txt" "$FIXTURE" "a fixture"; git -C "$SCO" push -q origin main
  out=$(run start scans "dropped-$mode" 2>&1); WS="$WTS/b-$DAY-dropped-$mode/scans"
  git -C "$SCO" rm -q "old-$mode.txt"; git -C "$SCO" commit -q -m "drop the fixture"; git -C "$SCO" push -q origin main
  commit_in "$WS" "mine-$mode.txt" fine "WIP: mine"
  out=$(run park "$WS" 2>&1); rc=$?
  check "gitleaks $mode: a fixture the default branch has since dropped doesn't stop a park" \
    is "$rc$(on_origin scans "b/$DAY-dropped-$mode" && echo pushed)" 0pushed

  out=$(run start scans "back-$mode" 2>&1); WS="$WTS/b-$DAY-back-$mode/scans"
  commit_in "$WS" "mine-$mode.txt" fine "WIP: mine"
  out=$(run park "$WS" 2>&1)
  commit_in "$SCO" "new-$mode.txt" "$FIXTURE" "another fixture"; git -C "$SCO" push -q origin main
  out=$(run resume scans "b/$DAY-back-$mode" 2>&1); out=$(run sync "$WS" 2>&1)
  check "gitleaks $mode: (the resumed branch has the default branch's new fixture)" test -f "$WS/new-$mode.txt"
  commit_in "$WS" "mine-$mode.txt" more "WIP: more"
  out=$(run park "$WS" 2>&1); rc=$?
  check "gitleaks $mode: ...which doesn't stop the next park" is "$rc" 0
  out=$(run resume scans "b/$DAY-back-$mode" 2>&1)
  commit_in "$SCO" "newer-$mode.txt" "$FIXTURE" "and another"; git -C "$SCO" push -q origin main
  out=$(run sync "$WS" 2>&1); commit_in "$WS" "own-$mode.txt" "$OWN" "WIP: own"
  out=$(run park "$WS" 2>&1); rc=$?
  check "gitleaks $mode: a value the branch adds itself still stops it, and only that is named" \
    is "$rc$(has "own-$mode.txt:1: \[" && echo own)$(has "newer-$mode.txt" && echo newer)" 1own
done
if [ "$modes" != off ]; then
  # LAST_DRINKS_GITLEAKS is still auto here. gitleaks reads each commit, so it names a value the
  # files no longer hold: without the commit, whoever looks at that line sees nothing wrong.
  out=$(run start scans gone 2>&1); WS="$WTS/b-$DAY-gone/scans"
  commit_in "$WS" gone.txt "$OWN" "WIP: add it"; sha=$(git -C "$WS" rev-parse --short=7 HEAD)
  printf 'harmless\n' > "$WS/gone.txt"; git -C "$WS" add gone.txt; git -C "$WS" commit -q -m "WIP: take it out"
  out=$(run park "$WS" 2>&1); rc=$?
  check "gitleaks auto: a value a later commit took out is named with the commit that holds it" \
    is "$rc$(has "gone.txt:1: \[.*\] in commit $sha" && echo named)" 1named
fi
# The user's git display settings don't blind the scan of a push: colour always on, a first commit
# left out of the log, dates and commits shown another way.
cp "$BOX/gitconfig" "$BOX/gitconfig.plain"
for kv in color.ui=always log.showRoot=false log.date=relative format.pretty=oneline diff.noprefix=true "diff.conv.textconv=sh -c 'exit 1'"; do
  git config --global "${kv%%=*}" "${kv#*=}"
done
for mode in $modes; do
  export LAST_DRINKS_GITLEAKS="$mode"
  out=$(run start scans "odd-$mode" 2>&1); WS="$WTS/b-$DAY-odd-$mode/scans"
  mkdir -p "$WS/b"; printf '*.conv diff=conv\n' > "$WS/.gitattributes"; git -C "$WS" add .gitattributes
  commit_in "$WS" "b/odd.txt" "$OWN" "WIP: odd"; commit_in "$WS" odd.conv "$OWN" "WIP: odd too"
  out=$(run park "$WS" 2>&1); rc=$?
  check "gitleaks $mode, odd display settings: a park still stops, naming both files" \
    is "$rc$(has "b/odd.txt:1: \[" && echo one)$(has "odd.conv:1: \[" && echo two)" 1onetwo
  if [ "$mode" != off ]; then
    commit=$(git -C "$WS" log --no-color --format=%h --abbrev=7 -n 1 -- b/odd.txt)
    check "gitleaks $mode, ...and the commit that holds the first" has "b/odd.txt:1: \[.*\] in commit $commit"
  fi
  # A first push: the value is in the very first commit.
  git init -q --bare -b main "$BOX/remote/first-$mode.git"
  git init -q -b main "$BOX/first-$mode"; git -C "$BOX/first-$mode" remote add origin "$BOX/remote/first-$mode.git"
  commit_in "$BOX/first-$mode" root.txt "$OWN" "first"
  out=$(run start "$BOX/first-$mode" "first-$mode" 2>&1)
  out=$(run land "$(sed -n 's/^Worktree: //p' <<<"$out")" 2>&1); rc=$?
  check "gitleaks $mode, ...and so does a first push, whose first commit holds one" \
    is "$rc$(has "root.txt:1: \[" && echo named)$(on_origin "first-$mode" main && echo pushed)" 1named
done
cp "$BOX/gitconfig.plain" "$BOX/gitconfig"
# A script saved as UTF-16 is binary to git until the commit that saves it as plain text, and
# binary in that commit too, though the branch's overall change shows it as text.
utf16() { local i; printf '\377\376'; for ((i = 0; i < ${#1}; i++)); do printf '%s\000' "${1:$i:1}"; done; printf '\r\000\n\000'; }
for mode in $modes; do
  export LAST_DRINKS_GITLEAKS="$mode"
  out=$(run start scans "utf-$mode" 2>&1); WS="$WTS/b-$DAY-utf-$mode/scans"
  utf16 "nothing yet" > "$WS/s.ps1"; git -C "$WS" add s.ps1; git -C "$WS" commit -q -m "WIP: script"
  out=$(run park "$WS" 2>&1); rc=$?
  check "gitleaks $mode: a UTF-16 script with nothing in it parks" is "$rc" 0
  out=$(run resume scans "b/$DAY-utf-$mode" 2>&1)
  printf '%s\n' "$OWN" > "$WS/s.ps1"; git -C "$WS" add s.ps1; git -C "$WS" commit -q -m "WIP: as plain text"
  out=$(run park "$WS" 2>&1); rc=$?
  check "gitleaks $mode: a value added in the commit that saves it as plain text stops the next" \
    is "$rc$(has "s.ps1:1: \[" && echo named)" 1named
  # A file git calls binary, renamed in the next commit to one it reads as text.
  out=$(run start scans "moved-$mode" 2>&1); WS="$WTS/b-$DAY-moved-$mode/scans"
  printf '*.dat -diff\n' > "$WS/.gitattributes"; printf 'one\n%s\nthree\n' "$OWN" > "$WS/s.dat"
  git -C "$WS" add .gitattributes s.dat; git -C "$WS" commit -q -m "WIP: as .dat"
  git -C "$WS" mv s.dat s.txt; git -C "$WS" commit -q -m "WIP: renamed"
  out=$(run park "$WS" 2>&1); rc=$?
  check "gitleaks $mode: a binary file renamed to a text one is still read" is "$rc$(has "s.txt:2: \[" && echo named)" 1named
  # A replace ref shows git something else than the push sends.
  out=$(run start scans "swap-$mode" 2>&1); WS="$WTS/b-$DAY-swap-$mode/scans"
  commit_in "$WS" swap.txt "$OWN" "WIP: swap"
  git -C "$WS" replace "$(git -C "$WS" rev-parse HEAD:swap.txt)" "$(printf 'harmless\n' | git -C "$WS" hash-object -w --stdin)"
  out=$(run park "$WS" 2>&1); rc=$?
  check "gitleaks $mode: a replace ref doesn't hide a value" is "$rc$(has "swap.txt:1: \[" && echo named)" 1named
  git -C "$WS" replace -d "$(GIT_NO_REPLACE_OBJECTS=1 git -C "$WS" rev-parse HEAD:swap.txt)" >/dev/null
done
export LAST_DRINKS_GITLEAKS=off
# Places already on origin can't hide a new one, however many there are: this list is longer than
# Linux takes as one argument.
out=$(run start scans long 2>&1); WS="$WTS/b-$DAY-long/scans"
awk -v v="$FIXTURE" 'BEGIN { for (i = 1; i <= 4500; i++) print v }' > "$WS/many.txt"
git -C "$WS" add many.txt; git -C "$WS" commit -q -m "WIP: fixtures"
out=$(run park "$WS" --no-scan 2>&1); out=$(run resume scans "b/$DAY-long" 2>&1)
commit_in "$WS" own-long.txt "$OWN" "WIP: own"
out=$(run park "$WS" 2>&1); rc=$?
check "a new value is still named after 4,500 places already on origin" \
  is "$rc$(has "own-long.txt:1: \[" && echo own)$(has "many.txt" && echo many)" 1own

# --- status with a repos folder that holds no clones (bash before 4.4 can't expand an empty array)
mkdir -p "$BOX/emptyroot/notaclone" "$BOX/home4"
printf '%s\n' '## Settings' "- repos: $BOX/emptyroot" > "$BOX/home4/config.md"
out=$(env LAST_DRINKS_HOME="$BOX/home4" bash "$S" status --no-fetch 2>&1); rc=$?
check "status with no clones in the repos folder says so" is "$rc$(has 'No clones' && echo y)" 0y

# --- odds and ends
out=$(run help 2>&1)
check "help prints the commands" has "resume <repo> <branch>"
out=$(run frobnicate 2>&1); rc=$?
check "an unknown command is a bad command (exit 2)" is "$rc" 2

# --- a new repo: no origin and no commits, then an empty origin (last, so its repos never show
# up in an earlier section's status checks)
git init -q -b main "$BOX/code/fresh"
out=$(run start fresh first 2>&1); rc=$?
W8="$WTS/b-$DAY-first/fresh"
if git -C "$BOX/code/fresh" worktree add -h 2>&1 | grep -q -- --orphan; then
  check "start works in a repo with no origin and no commits" is "$rc$(test -d "$W8" && echo y)" 0y
  check "...on an empty branch" not git -C "$W8" rev-parse -q --verify HEAD
  printf 'f\n' > "$W8/f.txt"; git -C "$W8" add f.txt; git -C "$W8" commit -q -m "first file"
  out=$(run land "$W8" 2>&1); rc=$?
  check "land with no origin stops" is "$rc" 1
  check "...and says the remote comes first" has "no origin yet"
  git init -q --bare -b main "$BOX/remote/fresh.git"
  git -C "$BOX/code/fresh" remote add origin "$BOX/remote/fresh.git"
  out=$(run finish "$W8" 2>&1); rc=$?
  check "finish pushes origin's first main, then removes the worktree" is "$rc$(test -e "$W8" || echo gone)" 0gone
  check "...and main holds the branch's commit" origin_has fresh main f.txt f
  check "...and the empty clone folder gets it" test -f "$BOX/code/fresh/f.txt"
else
  echo "skip: git worktree add has no --orphan here (git before 2.42)"
fi
git init -q -b main "$BOX/code/fresh2"
printf 'l\n' > "$BOX/code/fresh2/l.txt"; git -C "$BOX/code/fresh2" add l.txt; git -C "$BOX/code/fresh2" commit -q -m local
out=$(run start fresh2 next 2>&1); rc=$?
check "start in a repo with local commits and no origin branches from its main" is "$rc$(test -f "$WTS/b-$DAY-next/fresh2/l.txt" && echo y)" 0y

# --- the doxblock pairing, against a stand-in for doxblock's script. Files in the sandbox set its
# answers: dx-public is is-public's exit code (0 public, 1 not, 2 can't tell), dx-scan is scan's.
DXH="$BOX/dxhome"
mkdir -p "$DXH/bin"
printf '%s\n' '#!/usr/bin/env bash' "box=\"$BOX\"" 'printf "%s\n" "$*" >> "$box/dx-log"' \
  'case "$1" in' '  is-public) exit "$(cat "$box/dx-public")" ;;' \
  '  scan) [ "$(cat "$box/dx-scan")" = 1 ] && echo "  abc1234 notes.txt:2: private repo name"; exit "$(cat "$box/dx-scan")" ;;' \
  'esac' 'exit 2' > "$DXH/bin/doxblock.sh"
dx_run() { DOXBLOCK_HOME="$DXH" bash "$S" "$@"; }
dx_set() { echo "$1" > "$BOX/dx-public"; echo "$2" > "$BOX/dx-scan"; : > "$BOX/dx-log"; }
make_repo dox main
dx_branch() {  # <slug>: a started branch with one commit; sets DW
  out=$(run start dox "$1" 2>&1); DW="$WTS/b-$DAY-$1/dox"
  commit_in "$DW" notes.txt "$1" "work on $1"
}
dx_set 0 1; dx_branch dxa
out=$(dx_run finish "$DW" 2>&1); rc=$?
check "doxblock: a finding stops finish" is "$rc" 1
check "...saying so, by place" has "notes.txt:2: private repo name"
check "...and that the branch stays local" has "stays local and unpushed"
check "...with nothing pushed" not on_origin dox "b/$DAY-dxa"
check "...main untouched on origin" is "$(subject_of dox main)" init
check "...and the worktree still there" test -d "$DW"
check "...having scanned what the branch adds" grep -q "^scan .* origin/main..HEAD" "$BOX/dx-log"
out=$(dx_run finish "$DW" --no-scan 2>&1); rc=$?
check "...and --no-scan doesn't skip it" is "$rc$(on_origin dox "b/$DAY-dxa" || echo n)" 1n
out=$(dx_run park "$DW" 2>&1); rc=$?
check "a finding stops park too" is "$rc$(on_origin dox "b/$DAY-dxa" || echo n)" 1n
check "...saying not to park it" has "don't park it"
dx_set 0 0
out=$(dx_run finish "$DW" 2>&1); rc=$?
check "a clean scan lands" is "$rc$(test -e "$DW" || echo gone)" 0gone
check "...and says so" has "clear for a public repo"
dx_set 1 1; dx_branch dxb
out=$(dx_run finish "$DW" 2>&1); rc=$?
check "a repo doxblock calls private isn't scanned" is "$rc" 0
check "...not even asked" not grep -q "^scan" "$BOX/dx-log"
dx_set 2 0; dx_branch dxc
out=$(dx_run finish "$DW" 2>&1); rc=$?
check "when doxblock can't tell, nothing is pushed" is "$rc$(on_origin dox "b/$DAY-dxc" || echo n)" 1n
check "...and it says so" has "couldn't tell whether origin is public"
dx_set 0 1
mkdir -p "$BOX/home-dxoff"
awk '{ print } /^## Settings/ { print "- doxblock: off" }' "$BOX/home/config.md" > "$BOX/home-dxoff/config.md"
out=$(LAST_DRINKS_HOME="$BOX/home-dxoff" dx_run finish "$DW" 2>&1); rc=$?
check "doxblock: off skips the scan" is "$rc" 0
check "...entirely" not grep -q "^is-public" "$BOX/dx-log"
dx_branch dxd
out=$(run finish "$DW" 2>&1); rc=$?
check "without doxblock set up, a landing is as before" is "$rc" 0

printf '\n%d of %d passed\n' "$((n - fails))" "$n"
[ "$fails" = 0 ]
