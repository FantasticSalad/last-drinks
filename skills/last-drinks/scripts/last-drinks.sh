#!/usr/bin/env bash
# last-drinks.sh: one branch per coding session, landed or parked when the session ends.
#
#   start  <repo> <slug> [--from REF] [--here]   a new branch, in its own worktree (in place with --here)
#   resume <repo> <branch> [--here]              open a branch that already exists, here or on origin
#   sync   <worktree>                            merge origin's default branch into the branch
#   land   <worktree> [-m SUMMARY] [--any-branch] [--no-scan]   merge the branch into the default branch, push
#   finish <worktree> [-m SUMMARY] [--any-branch] [--no-scan] [--discard-ignored]
#                                                land, then remove the worktree and the branch
#   park   <worktree> [--any-branch] [--no-scan] [--discard-ignored]   push the branch, put the worktree away
#   status [--no-fetch] [repo...]                open worktrees and unmerged session branches
#   prune  <repo> <branch> [--same-as COMMIT]    delete a leftover branch whose work is on the default
#   check  <worktree>                            look for secret-shaped values in the staged changes
#   idea   "<text>" [--repo NAME]                 note an idea or lesson for later, in the ideas file
#   config                                       the settings in use, and where each came from
#
# <repo> is a path to a clone, or a folder name under the repos setting. <worktree> is the
# folder start printed. A worktree Claude Code made, or the clone's own folder on a branch of
# its own, works too. Settings: ~/.last-drinks/config.md (LAST_DRINKS_HOME moves the folder).
#
# It never force-pushes, rebases, resets, stashes or cleans, and never touches uncommitted work
# that isn't in the folder it was given. Landing is a merge commit pushed to the default branch.
# Exit 0 when done, 1 when the session has to act (the message says what), 2 for a bad command.
set -u

SCRIPTS=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=config.sh
. "$SCRIPTS/config.sh"
SCRIPT_PATH="$(canon "$SCRIPTS")/last-drinks.sh"
SELF="bash \"$SCRIPT_PATH\""

die() { printf 'last-drinks: %s\n' "$*" >&2; exit 1; }
bad() { printf 'last-drinks: %s\n' "$*" >&2; exit 2; }
say() { printf '%s\n' "$*"; }
show() { canon "$1"; }

# A fetch that only fetches: no automatic maintenance (repacking, pruning), no submodules.
fetch() {
  [ -n "$1" ] || die "internal: no repo path"
  git -C "$1" fetch -q --prune --no-auto-maintenance --recurse-submodules=no origin \
    || die "git fetch failed in $(show "$1")"
}
has_origin() { git -C "$1" remote | grep -qx origin; }

default_branch() {  # <repo dir>; empty when it can't tell
  local d c
  d=$(git -C "$1" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)
  if [ -n "$d" ]; then
    # Only when origin still has that branch: stale_head_or_die covers the other case.
    git -C "$1" rev-parse -q --verify "refs/remotes/$d" >/dev/null && printf '%s' "${d#origin/}"
    return 0
  fi
  for c in main master; do
    if git -C "$1" rev-parse -q --verify "refs/remotes/origin/$c" >/dev/null; then printf '%s' "$c"; return 0; fi
  done
}
# origin/HEAD naming a branch origin no longer has (the remote renamed its default branch):
# guessing would land on the wrong branch, so stop and say how to fix it.
stale_head() {  # <repo dir>; prints the missing branch when origin/HEAD is stale
  local d
  d=$(git -C "$1" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null) || return 0
  git -C "$1" rev-parse -q --verify "refs/remotes/$d" >/dev/null || printf '%s' "$d"
}
stale_head_or_die() {  # <repo dir>
  local d
  d=$(stale_head "$1")
  [ -z "$d" ] || die "in $(show "$1"), origin/HEAD points at $d, which origin no longer has (was its default branch renamed?). Update it: git -C \"$(show "$1")\" remote set-head origin -a, then run this again"
}
# A new repo: no origin yet, or an origin with no branches. Its default branch is the clone's own
# branch (main when HEAD says nothing). Prints nothing otherwise.
new_repo_default() {
  local d
  if has_origin "$1" && [ -n "$(git -C "$1" ls-remote --heads origin 2>/dev/null)" ]; then return 0; fi
  d=$(git -C "$1" symbolic-ref -q --short HEAD)
  printf '%s' "${d:-main}"
}

# main_checkout_of <folder in a repo>: the clone's own folder, the one that holds .git.
main_checkout_of() {
  local common abs
  common=$(git -C "$1" rev-parse --git-common-dir 2>/dev/null) || die "$(show "$1") isn't inside a git repo"
  abs=$(cd "$1" 2>/dev/null && cd "$common" 2>/dev/null && pwd -P) || die "can't find the git folder of $(show "$1")"
  [ "$(basename "$abs")" = .git ] || die "$(show "$1") keeps its git folder elsewhere ($(show "$abs")), which last-drinks doesn't handle"
  canon "$(dirname "$abs")"
}
# repo_dir <name or path>: the main checkout it means.
repo_dir() {
  local arg="$1" root
  [ -n "$arg" ] || bad "which repo? Pass the path to a clone, or a folder name under the repos setting"
  if [ -d "$arg" ]; then
    arg=$(canon "$arg")   # git on Windows can't take a /c/... path that holds an apostrophe
    git -C "$arg" rev-parse --git-dir >/dev/null 2>&1 || die "$(show "$arg") isn't a git clone"
    main_checkout_of "$arg"
    return
  fi
  case "$arg" in
    */*|*\\*|.*) die "$(show "$arg") isn't a git clone" ;;
  esac
  root=$(cfg_path repos)
  [ -n "$root" ] || die "'$arg' isn't a folder here, and the repos setting is empty. Pass the path to the clone, or set repos in $(show "$LD_CONFIG")"
  [ -d "$root/$arg" ] && git -C "$root/$arg" rev-parse --git-dir >/dev/null 2>&1 || die "$(show "$root/$arg") isn't a git clone"
  main_checkout_of "$root/$arg"
}
wt_root_for() {  # <main checkout> -> where its session worktrees go
  local r
  r=$(cfg_path worktrees)
  [ -n "$r" ] || r=$(canon "$(dirname "$1")/.worktrees")
  printf '%s' "$r"
}

# The branch-name pattern, with {prefix}, {date} and {slug} filled in.
host_prefix() {
  local h
  h=$(lower "${COMPUTERNAME:-${HOSTNAME:-$(hostname 2>/dev/null)}}")
  h=${h%%.*}
  h=$(printf '%s' "$h" | tr -c 'a-z0-9-' '-' | sed 's/^-*//; s/-*$//')
  printf '%s' "${h:-session}"
}
today() {
  local tz
  tz=$(cfg tz)
  if [ -n "$tz" ]; then TZ="$tz" date +%F; else date +%F; fi
}
branch_name() {  # <slug>
  local pattern prefix b
  pattern=$(cfg branch); [ -n "$pattern" ] || pattern="{prefix}/{date}-{slug}"
  prefix=$(cfg prefix); [ -n "$prefix" ] || prefix=$(host_prefix)
  b="$pattern"
  b="${b//\{prefix\}/$prefix}"
  b="${b//\{date\}/$(today)}"
  b="${b//\{slug\}/$1}"
  git check-ref-format --branch "$b" >/dev/null 2>&1 || die "the branch pattern '$pattern' gives '$b', which git won't take as a branch name"
  printf '%s' "$b"
}
# Globs that name session branches. By default, the branch pattern with any prefix, date and slug
# (so another machine's session branches count), and always Claude Code's worktree-<name>.
session_globs() {
  local g
  g=$(cfg "session branches")
  if [ -z "$g" ]; then
    g=$(cfg branch); [ -n "$g" ] || g="{prefix}/{date}-{slug}"
    g="${g//\{prefix\}/*}"
    g="${g//\{date\}/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]}"
    g="${g//\{slug\}/*}"
  fi
  printf '%s worktree-*' "$(printf '%s' "$g" | tr ',' ' ')"
}
is_session_branch() {  # <branch>
  local g
  set -f
  for g in $(session_globs); do
    # shellcheck disable=SC2254
    case "$1" in $g) set +f; return 0 ;; esac
  done
  set +f
  return 1
}

# Worktree path -> WT, REPO (main checkout), NAME, BRANCH, DEF (default branch) and KIND: here (the
# clone's own folder), claude (a worktree Claude Code made) or worktree (any other).
wt_info() {
  local top
  [ -d "$1" ] || die "no such folder: $(show "$1")"
  WT=$(canon "$1")
  top=$(git -C "$WT" rev-parse --show-toplevel 2>/dev/null) || die "$(show "$WT") isn't inside a git worktree"
  [ "$(norm "$top")" = "$(norm "$WT")" ] || die "pass the worktree's top folder: $(show "$top")"
  REPO=$(main_checkout_of "$WT")
  NAME=$(basename "$REPO")
  BRANCH=$(git -C "$WT" symbolic-ref -q --short HEAD) || die "$(show "$WT") isn't on a branch (detached HEAD)"
  stale_head_or_die "$REPO"
  DEF=$(default_branch "$REPO")
  if [ -z "$DEF" ]; then
    has_origin "$REPO" || die "$NAME has no origin yet, so there's nowhere to land or park. Create the remote repo, then: git -C \"$(show "$REPO")\" remote add origin <url>, and run this again. Until then the work stays on $BRANCH in $(show "$WT")"
    DEF=$(new_repo_default "$REPO")
    [ -n "$DEF" ] || die "can't tell the default branch of $(show "$REPO")"
  fi
  if [ "$(norm "$REPO")" = "$(norm "$WT")" ]; then
    KIND=here
    [ "$BRANCH" != "$DEF" ] || die "$(show "$WT") is on $DEF itself. Work goes on a branch of its own: $SELF start \"$(show "$WT")\" <slug> --here"
  else
    case "$(norm "$WT")" in */.claude/worktrees/*) KIND=claude ;; *) KIND=worktree ;; esac
    [ "$BRANCH" != "$DEF" ] || die "$(show "$WT") is on $DEF itself. A session's worktree is on a branch of its own"
  fi
}

clean_or_die() {
  local dirty
  if git -C "$WT" rev-parse -q --verify MERGE_HEAD >/dev/null; then
    die "a merge is in progress in $(show "$WT"). Finish it (git -C \"$(show "$WT")\" add <files>, then commit --no-edit) or abort it (merge --abort), then run this again"
  fi
  dirty=$(git -C "$WT" status --porcelain)
  if [ -n "$dirty" ]; then
    printf '%s\n' "$dirty" | sed 's/^/  /' >&2
    die "$(show "$WT") has uncommitted changes (above). If the secret check named one of these files, don't commit, delete, move or stash it to get past this: leave the worktree as it is, unpushed, and tell the user. Otherwise commit them by path, or remove them, then run this again"
  fi
}

# Fast-forward the clone's own folder when it's on its default branch and git can do that without
# touching uncommitted edits. Otherwise say so and leave it: someone may be using it.
refresh_main() {  # <repo dir> <default branch>
  local cur behind
  cur=$(git -C "$1" symbolic-ref -q --short HEAD)
  if [ "$cur" != "$2" ]; then
    say "  $(show "$1") is on ${cur:-a detached HEAD}, not $2: left alone."
    return 0
  fi
  if ! git -C "$1" rev-parse -q --verify HEAD >/dev/null; then  # a new repo's folder, no commits yet
    git -C "$1" rev-parse -q --verify "origin/$2" >/dev/null || return 0
    if git -C "$1" merge -q --ff-only "origin/$2" >/dev/null 2>&1; then
      say "  $(show "$1") had no commits: it now has origin/$2."
    else
      say "  $(show "$1") has no commits, and files in it are in the way of origin/$2: left alone. Look at them, then: git -C \"$(show "$1")\" merge --ff-only origin/$2"
    fi
    return 0
  fi
  behind=$(git -C "$1" rev-list --count "HEAD..origin/$2" 2>/dev/null) || return 0
  [ "$behind" != 0 ] || return 0
  if git -C "$1" merge -q --ff-only "origin/$2" >/dev/null 2>&1; then
    say "  Fast-forwarded $(show "$1") by $behind commit(s)."
  else
    say "  Couldn't fast-forward $(show "$1") (uncommitted edits or local commits are in the way): left alone."
  fi
}

worktree_list() {  # <repo dir> -> "path<TAB>branch<TAB>flag" per worktree, the main checkout first
  git -C "$1" worktree list --porcelain | awk '
    /^worktree / { if (p != "") print p "\t" b "\t" f; p = substr($0, 10); b = "(detached)"; f = "" }
    /^branch /   { b = substr($0, 8); sub(/^refs\/heads\//, "", b) }
    /^prunable/  { f = "prunable" }
    END          { if (p != "") print p "\t" b "\t" f }'
}
worktree_of() {  # <repo dir> <branch> -> the path where that branch is checked out, if anywhere
  worktree_list "$1" | awk -F '\t' -v b="$2" '$2 == b { print $1; exit }'
}

hints() {  # <worktree>
  [ ! -f "$1/pyproject.toml" ] || say "Python: set up the worktree's own environment before running tests (it doesn't share the clone's)."
  [ ! -f "$1/package.json" ] || say "Node: install packages in the worktree before running anything."
  say "Not in the worktree: files git ignores (.env files, local data, virtual environments). Those stay in $(show "$REPO")."
}

# Removes $WT, then its session folder when that's empty and directly under the worktrees folder.
remove_worktree() {
  local out session_dir
  session_dir=$(dirname "$WT")
  cd "$REPO" 2>/dev/null || cd / || true
  if ! out=$(git -C "$REPO" worktree remove "$WT" 2>&1); then
    printf '%s\n' "$out" >&2
    die "couldn't remove $(show "$WT"). A shell, editor or test run with a file or folder open there blocks it: close it and run this again. If the folder is already half gone: git -C \"$(show "$REPO")\" worktree prune, then delete what's left"
  fi
  if [ -e "$WT" ]; then
    say "  git let go of the worktree, but $(show "$WT") is still there: something git doesn't own is inside (a link or a junction?). Look before deleting it."
  fi
  if [ "$(norm "$(dirname "$session_dir")")" = "$(norm "$(wt_root_for "$REPO")")" ]; then
    rmdir "$session_dir" 2>/dev/null || true
  fi
}

# Merge origin/$DEF into $BRANCH in $WT. 0 = done (MERGED_IN says how many commits came in),
# 1 = conflict, left in the worktree for the session to resolve.
MERGED_IN=0
merge_default() {
  local files
  MERGED_IN=$(git -C "$WT" rev-list --count "HEAD..origin/$DEF")
  [ "$MERGED_IN" != 0 ] || return 0
  if git -C "$WT" merge -q --no-edit "origin/$DEF" >/dev/null 2>&1; then
    say "Merged $MERGED_IN new commit(s) from origin/$DEF into $BRANCH."
    return 0
  fi
  files=$(git -C "$WT" diff --name-only --diff-filter=U)
  if [ -z "$files" ]; then
    git -C "$WT" merge --abort >/dev/null 2>&1
    die "merging origin/$DEF into $BRANCH failed with no conflict to resolve. Run 'git -C \"$(show "$WT")\" merge origin/$DEF' to see why"
  fi
  say "Conflict merging origin/$DEF into $BRANCH, in:"
  printf '%s\n' "$files" | sed 's/^/  /'
  say "Resolve them in $(show "$WT"). Where both sides added lines (table rows, list items), keep both."
  say "Then: git -C \"$(show "$WT")\" add <files> && git -C \"$(show "$WT")\" commit --no-edit, and run the same command again."
  say "To back out instead: git -C \"$(show "$WT")\" merge --abort"
  return 1
}

# The repo's own check before anything is pushed: its "before landing" setting, run in the
# worktree after origin/$DEF is merged in. A failure refuses the landing.
land_gates() {
  local cmd rc
  cmd=$(cfg_repo "$NAME" "before landing")
  [ -n "$cmd" ] || return 0
  say "Before landing: running $cmd"
  ( cd "$WT" && LD_WORKTREE="$WT" LD_REPO="$REPO" LD_BRANCH="$BRANCH" LD_DEFAULT="$DEF" LD_BASE="origin/$DEF" \
      bash -c "$cmd" ) 2>&1 | sed 's/^/  | /'
  rc=${PIPESTATUS[0]}
  [ "$rc" = 0 ] || die "the before-landing check failed (exit $rc, above), so $BRANCH isn't landed"
  if [ -n "$(git -C "$WT" status --porcelain)" ]; then
    git -C "$WT" status --porcelain | sed 's/^/  /' >&2
    die "the before-landing check changed files in the worktree (above), so the tree it checked isn't the one that would land. Nothing was pushed. A check shouldn't edit files: commit the changes if they belong, or remove them, then land again"
  fi
  say "Before landing: passed."
}

# Secret-shaped values. gitleaks reads what it can when it's installed, and the built-in patterns read
# what it doesn't: everything when it isn't there or stopped part way, and otherwise the files git
# calls binary, which gitleaks passes over without a word. SCAN_OUT gets "file:line: [kind]" for
# each, never any of the line itself, and from gitleaks " in commit <sha>" for a commit that isn't
# pushed yet. SCAN_TOOL says what looked. 0 clean, 1 found some, 2 couldn't run.
#   scan_changes <worktree> staged       the staged lines
#   scan_changes <worktree> all          everything HEAD holds (a first push, with nothing on origin)
#   scan_changes <worktree> <ref>...     what HEAD adds beyond every one of these refs
SCAN_OUT=""; SCAN_TOOL=""
scan_changes() {
  local rc=2 found="" more which=all-files
  # A replace ref on this machine shows git other content than the push sends.
  local -x GIT_NO_REPLACE_OBJECTS=1
  SCAN_TOOL=built-in
  if [ "$(lower "${LAST_DRINKS_GITLEAKS:-auto}")" != off ] && command -v gitleaks >/dev/null 2>&1; then
    found=$(scan_gitleaks "$@"); rc=$?
    [ "$rc" = 2 ] || { which=binary; SCAN_TOOL=gitleaks; }
  fi
  more=$(scan_builtin "$which" "$@"); rc=$?
  SCAN_OUT=$found
  [ -z "$found" ] || [ -z "$more" ] || SCAN_OUT="$SCAN_OUT"$'\n'
  SCAN_OUT="$SCAN_OUT$more"
  [ "$rc" != 2 ] || return 2
  [ -z "$SCAN_OUT" ]
}

# The config keys of the file converters (textconv) set up for a repo, one a line. Git for Windows
# comes with one for Word, PDF and RTF files.
converters() { git -C "$1" config --name-only --get-regexp '^diff\..*\.textconv$' 2>/dev/null | sort -u; }

# The same changes through gitleaks. 0 clean, 1 found some, 2 it didn't run or didn't read
# everything: a line on stderr says which, and what it did find is printed all the same.
scan_gitleaks() {
  local wt="$1" mode="$2" report log out rc why=""; shift
  report=$(mktemp "${TMPDIR:-/tmp}/last-drinks-scan.XXXXXX") || return 2
  log=$(mktemp "${TMPDIR:-/tmp}/last-drinks-scan.XXXXXX") || { rm -f "$report"; return 2; }
  (
    cd "$wt" || exit 2
    # gitleaks reads what `git diff` and `git log -p` print, and the user's display settings change
    # that: with colour always on it reads nothing and calls it clean, and others hide the first
    # commit, name the wrong file or line, or lose the commit. So they're set back for it, after any
    # settings already passed this way. That needs git 2.31; before it, the checks on the log below
    # stand. Settings given to an outer git with -c would win over these, so they're left out.
    unset GIT_CONFIG_PARAMETERS GIT_DIFF_OPTS
    n=${GIT_CONFIG_COUNT:-0}
    use() { export "GIT_CONFIG_KEY_$n=$1" "GIT_CONFIG_VALUE_$n=$2"; n=$((n + 1)); export GIT_CONFIG_COUNT="$n"; }
    use color.ui false; use color.diff false
    use diff.noprefix false; use diff.mnemonicPrefix false; use diff.srcPrefix a/; use diff.dstPrefix b/
    use diff.interHunkContext 0
    use log.showRoot true; use log.showSignature false; use log.date default; use format.pretty medium
    # A converter shows something other than what's committed, or fails and ends the scan. git log can
    # be told to skip them. gitleaks takes no options for git diff, so for staged lines each one
    # hands the file over as it is, and git isn't to keep a copy of what it hands over.
    if [ "$mode" = staged ]; then
      while IFS= read -r key; do
        [ -z "$key" ] || { use "$key" cat; use "${key%.textconv}.cachetextconv" false; }
      done < <(converters .)
      set -- --staged
    elif [ "$mode" = all ]; then
      set -- --log-opts="--no-textconv --no-ext-diff HEAD --"
    else
      set -- --log-opts="--no-textconv --no-ext-diff HEAD --not $* --"
    fi
    gitleaks git "$@" --redact --no-banner --no-color --exit-code 9 --report-format json --report-path "$(canon "$report")"
  ) >"$log" 2>&1; rc=$?
  # gitleaks exits 0 when git stopped part way, or gave it nothing it could read. Its log says so.
  # None of the log is printed: git's errors in it can quote anything.
  if [ "$rc" != 0 ] && [ "$rc" != 9 ]; then why="couldn't run here (exit $rc)"
  elif grep -qE '(^|[^A-Za-z]|\[[0-9;]*m)(ERR|FTL)([^A-Za-z]|$)' "$log"; then why="couldn't read everything here"
  elif grep -q 'scanned ~0 bytes' "$log"; then why="read nothing here"
  elif [ "$mode" != staged ] && grep -qE '(^|[^0-9])0 commits scanned' "$log"; then why="read nothing here"
  fi
  rm -f "$log"
  if [ "$rc" = 9 ]; then
    # The report holds each finding's File, StartLine, RuleID and Commit (empty for staged lines);
    # Match and Secret are redacted, and none of it but those four fields is printed. Their order
    # has changed between gitleaks versions, so a finding is printed when the next one starts, or
    # at the end. One that lacks a field is still listed: a session decides by the places named,
    # so none may go missing. The commit matters because the line is the file's as of that
    # commit: a later one may have taken the value out, and the push still carries it.
    out=$(awk -F'"' '
      function finding() {
        if (file == "" && line == "" && rule == "") return
        if (file == "") file = "(file not given)"
        if (line == "") line = "?"
        if (rule == "") rule = "secret"
        if (commit != "") commit = " in commit " substr(commit, 1, 7)
        print file ":" line ": [" rule "]" commit
        file = ""; line = ""; rule = ""; commit = ""
      }
      /^[ \t]*[{]/          { finding() }
      /^[ \t]*"StartLine":/ { line = $0; gsub(/[^0-9]/, "", line) }
      /^[ \t]*"File":/      { file = $4 }
      /^[ \t]*"RuleID":/    { rule = $4 }
      /^[ \t]*"Commit":/    { commit = $4 }
      END                   { finding() }' "$report")
    printf '%s\n' "${out:-(gitleaks found something; its report gave no location)}"
  fi
  rm -f "$report"
  if [ -n "$why" ]; then
    say "gitleaks $why, so the built-in patterns are used." >&2
    return 2
  fi
  [ "$rc" = 0 ]
}

# The same changes through the built-in patterns, printed the same way: in every file, or only in
# the ones git calls binary.
scan_builtin() {  # <all-files|binary> <worktree> <staged, all, or refs>
  local which="$1" wt="$2" out more ref base empty first rec listed=0; local -a BINARY; shift 2
  BINARY=()
  while IFS= read -r -d '' rec; do
    case "$rec" in f*) BINARY+=("${rec#f}") ;; done) listed=1 ;; esac
  done < <(binary_files "$wt" "$@")
  [ "$listed" = 1 ] || return 2
  if [ "$1" = staged ]; then
    out=$(scan_diff "$which" "$wt" --cached) || return 2
  else
    empty=$(git -C "$wt" hash-object -t tree /dev/null) || return 2   # the empty tree
    if [ "$1" = all ]; then
      out=$(scan_diff "$which" "$wt" "$empty" HEAD) || return 2
    else
      # Each diff starts where HEAD left that ref, so a line the ref has dropped since isn't taken
      # for one the branch adds. With no such commit, everything HEAD holds counts. A place has to
      # come up against every ref: a line merged in from one of them is on origin already.
      out=""; first=1
      for ref; do
        base=$(git -C "$wt" merge-base "$ref" HEAD 2>/dev/null) || base=$empty
        more=$(scan_diff "$which" "$wt" "$base" HEAD) || return 2
        if [ "$first" = 1 ]; then
          out=$more; first=0
        else
          # Both lists go in on standard input, a blank line between them. As an argument, a long
          # one is refused by the system, and the empty result would read as clean.
          out=$(printf '%s\n' "$more" "" "$out" | awk '
            $0 == ""  { second = 1; next }
            !second   { seen[$0] = 1; next }
            $0 in seen') || return 2
        fi
        [ -n "$out" ] || break
      done
    fi
  fi
  [ -n "$out" ] || return 0
  printf '%s\n' "$out"
  return 1
}
# Every file git calls binary in what a scan covers, each as "f<path>" and a NUL, then "done" if git
# could say. gitleaks passes over these: pictures and programs, but also UTF-16 text and files a
# .gitattributes marks -diff. For a push, a file counts if any commit shows it as binary, because
# gitleaks reads commit by commit, or if the whole change does, because a merge isn't shown.
binary_files() {  # <worktree> <staged, all, or refs>
  local wt="$1" empty base ref; shift
  if [ "$1" = staged ]; then
    binary_in "$wt" diff --cached || return
  else
    empty=$(git -C "$wt" hash-object -t tree /dev/null) || return
    if [ "$1" = all ]; then
      binary_in "$wt" log --format= HEAD && binary_in "$wt" diff "$empty" HEAD || return
    else
      binary_in "$wt" log --format= HEAD --not "$@" || return
      for ref; do
        base=$(git -C "$wt" merge-base "$ref" HEAD 2>/dev/null) || base=$empty
        binary_in "$wt" diff "$base" HEAD || return
      done
    fi
  fi
  printf 'done\0'
}
binary_in() {  # <worktree> <diff|log> <its arguments...>
  local wt="$1" cmd="$2" rec tab=$'\t' nl=$'\n' names=0 binary=""; shift 2
  # Renames and copies are followed, as gitleaks' git may follow them: a binary file renamed to one
  # git reads as text shows as neither. One is a record with no path, then the old path and the new.
  git -C "$wt" -c log.showRoot=true -c log.showSignature=false -c diff.renames=copies "$cmd" --numstat -z \
    --no-color --no-ext-diff --no-textconv "$@" -- |
    while IFS= read -r -d '' rec; do
      if [ "$names" -gt 0 ]; then
        names=$((names - 1))
        [ -z "$binary" ] || printf 'f%s\0' "$rec"
        continue
      fi
      while [ "${rec#"$nl"}" != "$rec" ]; do rec=${rec#"$nl"}; done
      [ -n "$rec" ] || continue
      binary=""; case "$rec" in "-$tab-$tab"*) binary=1 ;; esac
      rec=${rec#*"$tab"}; rec=${rec#*"$tab"}
      if [ -z "$rec" ]; then names=2
      elif [ -n "$binary" ]; then printf 'f%s\0' "$rec"
      fi
    done
  [ "${PIPESTATUS[0]}" = 0 ]
}

# The places in one diff, each once. Files are read as text whatever git makes of them, so what's
# scanned is what's committed. One git calls binary is read as its converter shows it too, which
# can reach inside a PDF.
scan_diff() {  # <all-files|binary> <worktree> <git diff arguments...>
  local which="$1" wt="$2" path size=0 st; local -a some; shift 2
  some=()
  {
    if [ "$which" = all-files ]; then places "$wt" --text --no-textconv "$@" -- || exit 2; fi
    if [ "${#BINARY[@]}" != 0 ]; then
      # A few files at a time: Windows limits how long a command can be.
      for path in "${BINARY[@]}" ""; do
        if [ "${#some[@]}" != 0 ] && { [ -z "$path" ] || [ "$size" -gt 8000 ]; }; then
          scan_binary "$which" "$wt" "$@" -- "${some[@]}" || exit 2
          some=(); size=0
        fi
        [ -z "$path" ] || { some+=("$path"); size=$((size + ${#path} + 1)); }
      done
    fi
  } | awk '!seen[$0]++'
  st="${PIPESTATUS[*]}"
  [ "$st" = "0 0" ]
}
scan_binary() {  # <all-files|binary> <worktree> <git diff arguments...> -- <files...>
  local which="$1" wt="$2" path empty; local -a args new; shift 2
  if [ "$which" = binary ]; then places "$wt" --text --no-textconv "$@" || return 2; fi
  [ -n "$(converters "$wt")" ] || return 0
  places "$wt" --textconv --diff-filter=d "$@" 2>/dev/null && return 0
  # git stops at the first file its converter fails on, so they're taken one by one. The converter
  # can fail on the copy a file replaces, so one that fails is tried once more as it is now, whole.
  empty=$(git -C "$wt" hash-object -t tree /dev/null) || return 2
  new=("$empty" HEAD); [ "$1" != --cached ] || new=(--cached "$empty")
  args=()
  while [ "$1" != -- ]; do args+=("$1"); shift; done
  shift
  for path; do
    places "$wt" --textconv --diff-filter=d "${args[@]}" -- "$path" 2>/dev/null ||
      places "$wt" --textconv "${new[@]}" -- "$path" 2>/dev/null ||
      say "git's converter failed on $(printf '%s' "$path" | LC_ALL=C tr '[:cntrl:]' '?'), so it was read only as it's stored." >&2
  done
  return 0
}
places() {  # <worktree> <git diff arguments...>: the built-in patterns over the lines one diff adds
  local wt="$1" key st; local -a plain; shift
  plain=(-c diff.noprefix=false -c diff.mnemonicPrefix=false -c diff.srcPrefix=a/ -c diff.dstPrefix=b/)
  while IFS= read -r key; do
    [ -z "$key" ] || plain+=(-c "${key%.textconv}.cachetextconv=false")
  done < <(converters "$wt")
  # leak-scan.awk takes \001 for a NUL, which not every awk can read, so a real \001 moves up one.
  # Any step that fails is a scan that couldn't run.
  git -C "$wt" --literal-pathspecs "${plain[@]}" diff -U0 --no-color --no-ext-diff "$@" |
    LC_ALL=C tr '\000\001' '\001\002' | LC_ALL=C awk -f "$SCRIPTS/leak-scan.awk"
  st="${PIPESTATUS[*]}"
  [ "$st" = "0 0 0" ]
}

# Before pushing, to land or to park: scan what the push adds, which may include commits made on
# another machine or in a cloud session that no check ever saw.
scan_secrets() {  # <land|park> <all, or the refs on origin that the push adds to>
  local verb="$1" rc; shift
  if [ "$NOSCAN" = 1 ]; then
    say "Secret scan of what $BRANCH would $verb: skipped (--no-scan)."
    return 0
  fi
  scan_changes "$WT" "$@"; rc=$?
  case "$rc" in
    0) ;;
    1) printf '%s\n' "$SCAN_OUT" | sed 's/^/  /' >&2
       die "what $BRANCH would $verb has secret-shaped values (above), so nothing was pushed. Don't open those files in a session, or show those commits: that copies the value into it. Run $verb again with --no-scan only if this session added every line named and made up what's on it, or the user has looked and says none is real. Otherwise don't land it and don't park it, because both push it: leave $BRANCH and $(show "$WT") as they are and tell the user. Taking the value out of the branch's history is their call" ;;
    *) [ -z "$SCAN_OUT" ] || printf '%s\n' "$SCAN_OUT" | sed 's/^/  /' >&2
       die "the secret scan of what $BRANCH would $verb couldn't run, so nothing was pushed. Leave $BRANCH as it is and tell the user. Run $verb again with --no-scan only once they've looked at the changes and say so" ;;
  esac
}
scan_landing() {  # [all]: everything HEAD holds, for a first push
  scan_secrets land "${1:-origin/$DEF}"
  scan_public land "${1:-origin/$DEF}"
}

# With the doxblock plugin set up (its hook copy in the doxblock folder) and the doxblock setting
# not off, a repo doxblock calls public gets doxblock's scan of what the branch would add, before
# anything is pushed. A finding stops the landing or the park, and the branch stays local and
# unpushed: parking would push it, and a push to a public repo publishes it. --no-scan doesn't
# skip this; it's for the secret scan's false alarms.
doxblock_script() { printf '%s/bin/doxblock.sh' "${DOXBLOCK_HOME:-$HOME/.doxblock}"; }
scan_public() {  # <land|park> <base, or all>
  local dx url out rc range
  dx=$(doxblock_script)
  [ -f "$dx" ] || return 0
  [ "$(lower "$(cfg doxblock)")" != off ] || return 0
  url=$(git -C "$WT" remote get-url origin 2>/dev/null) || return 0
  bash "$dx" is-public "$url" >/dev/null 2>&1; rc=$?
  case "$rc" in
    0) ;;
    1) return 0 ;;
    *) die "doxblock couldn't tell whether origin is public, so nothing was pushed and $BRANCH stays local and unpushed. Run: bash \"$(canon "$dx")\" is-public \"$url\" to see why" ;;
  esac
  range="$2..HEAD"; [ "$2" != all ] || range=HEAD
  out=$(bash "$dx" scan "$WT" "$range" 2>&1); rc=$?
  case "$rc" in
    0) say "doxblock: what $BRANCH adds is clear for a public repo." ;;
    1) printf '%s\n' "$out" | grep '^  ' | sed 's/^/  /' >&2
       die "doxblock found personal or private material in what $BRANCH would $1 to a public repo (above, by place), so nothing was pushed. $BRANCH stays local and unpushed: don't park it, because a park pushes the branch. Fixing it means rewriting those commits, which is the user's call" ;;
    *) printf '%s\n' "$out" | sed 's/^/  /' >&2
       die "doxblock's scan couldn't run (above), so nothing was pushed and $BRANCH stays local and unpushed" ;;
  esac
}

merge_title() {
  local label style
  style=$(lower "$(cfg_repo "$NAME" title)")
  if [ "$style" = short ]; then
    printf 'Merge %s' "$(printf '%s' "$BRANCH" | sed -E 's#^[^/]+/##; s#^[0-9]{4}-[0-9]{2}-[0-9]{2}-##')"
    return
  fi
  label=$(cfg label)
  if [ -n "$label" ]; then printf 'Merge %s (landed on %s)' "$BRANCH" "$label"; else printf 'Merge %s' "$BRANCH"; fi
}

# Land with a merge commit on top of origin/$DEF. The branch already holds origin/$DEF
# (merge_default), so the merge's tree is the branch's tree, and commit-tree builds it without
# touching any working folder. Never a rebase or a force push.
land_merge() {
  local ahead try commit out came_in=0 title before heads
  if ! git -C "$WT" rev-parse -q --verify "refs/remotes/origin/$DEF" >/dev/null; then
    # An origin with no branches yet: this branch becomes its first $DEF. A push to a missing
    # branch can't overwrite anything. Only when origin really has no branches.
    heads=$(git -C "$REPO" ls-remote --heads origin) || die "can't reach origin to see its branches"
    [ -z "$heads" ] || die "origin has branches, but none called $DEF. Check its default branch (git -C \"$(show "$REPO")\" remote set-head origin -a), then run this again"
    git -C "$WT" rev-parse -q --verify HEAD >/dev/null || die "$BRANCH has no commits yet: nothing to land"
    land_gates
    scan_landing all
    git -C "$WT" push -q origin "HEAD:refs/heads/$DEF" || die "the first push of $DEF to origin failed"
    fetch "$REPO"
    git -C "$REPO" remote set-head origin "$DEF" >/dev/null 2>&1 || true
    say "Landed $BRANCH as origin's first $DEF ($(git -C "$WT" rev-parse --short HEAD)): it had no branches yet."
    return 0
  fi
  ahead=$(git -C "$WT" rev-list --count "origin/$DEF..HEAD")
  if [ "$ahead" = 0 ]; then
    say "Nothing to land: $BRANCH has no commits that origin/$DEF lacks."
    return 0
  fi
  title=$(merge_title)
  for try in 1 2 3; do
    merge_default || exit 1
    came_in=$((came_in + MERGED_IN))
    # Check the tree that will land: the first time round, and again if origin/$DEF brought more.
    if [ "$try" = 1 ] || [ "$MERGED_IN" != 0 ]; then land_gates; scan_landing; fi
    git -C "$WT" merge-base --is-ancestor "origin/$DEF" HEAD || die "origin/$DEF isn't in $BRANCH after merging it; stopping"
    before=$(git -C "$WT" rev-parse "origin/$DEF")
    if [ -n "$SUMMARY" ]; then
      commit=$(git -C "$WT" commit-tree "HEAD^{tree}" -p "origin/$DEF" -p HEAD -m "$title" -m "$SUMMARY") || die "git commit-tree failed"
    else
      commit=$(git -C "$WT" commit-tree "HEAD^{tree}" -p "origin/$DEF" -p HEAD -m "$title") || die "git commit-tree failed"
    fi
    if out=$(git -C "$WT" push -q origin "$commit:refs/heads/$DEF" 2>&1); then
      git -C "$WT" merge -q --ff-only "$commit" >/dev/null 2>&1 || die "landed as $(printf '%.7s' "$commit"), but couldn't move $BRANCH onto it"
      fetch "$REPO"
      say "Landed $BRANCH on $DEF as $(printf '%.7s' "$commit")."
      if [ "$came_in" != 0 ]; then
        say "  $came_in commit(s) from origin/$DEF came in on the way. If they touch what you changed, run the checks again."
      fi
      return 0
    fi
    case "$out" in
      *non-fast-forward*|*"fetch first"*|*"stale info"*|*"cannot lock ref"*|*"failed to update ref"*|*"incorrect old value"*)
        # Another landing got there first, or is landing right now. Retry only once origin has
        # moved; otherwise the refusal is something else.
        fetch "$REPO"
        if [ "$(git -C "$WT" rev-parse "origin/$DEF")" = "$before" ]; then
          sleep 2; fetch "$REPO"
          if [ "$(git -C "$WT" rev-parse "origin/$DEF")" = "$before" ]; then
            printf '%s\n' "$out" >&2
            die "the push to origin/$DEF was refused (above), and origin/$DEF hasn't moved"
          fi
        fi
        say "origin/$DEF moved while landing; trying again ($try of 3)." ;;
      *)
        printf '%s\n' "$out" >&2
        die "the push to origin/$DEF was refused (above)" ;;
    esac
  done
  die "couldn't land after 3 tries: origin/$DEF keeps moving. Run this again in a minute"
}

# "STATE HEADSHA BASE" of the pull request gh finds for $BRANCH (an open one first, else the newest).
pr_head_state() {
  (cd "$WT" && gh pr view "$BRANCH" --json state,headRefOid,baseRefName \
    --jq '.state + " " + .headRefOid + " " + .baseRefName') 2>/dev/null
}
# A pull request counts as landed only when it merged into $DEF at this branch's HEAD. After a
# land and more commits, or a branch name used again, gh finds the older merged one, and the
# commits since aren't on $DEF.
pr_merged() { [ "$(pr_head_state)" = "MERGED $(git -C "$WT" rev-parse HEAD) $DEF" ]; }
# True when merging HEAD into origin/$DEF would leave $DEF's tree as it is.
adds_nothing() {
  local tree
  # The usual case (a land, then a sync that brought only $DEF's commits) needs no merge-tree.
  [ "$(git -C "$WT" rev-parse "HEAD^{tree}")" != "$(git -C "$WT" rev-parse "origin/$DEF^{tree}")" ] || return 0
  tree=$(git -C "$WT" merge-tree --write-tree "origin/$DEF" HEAD 2>/dev/null) || return 1   # git 2.38+
  [ "$(printf '%s\n' "$tree" | head -n 1)" = "$(git -C "$WT" rev-parse "origin/$DEF^{tree}")" ]
}
# origin/$BRANCH holds commits this worktree lacks: a suggestion accepted or "Update branch" on
# the forge, or another session that resumed and pushed. A push would be refused; say why.
remote_ahead_or_die() {
  local remote
  remote=$(git -C "$REPO" rev-parse -q --verify "refs/remotes/origin/$BRANCH") || return 0
  git -C "$WT" merge-base --is-ancestor "$remote" HEAD && return 0
  die "origin/$BRANCH has commits that $(show "$WT") doesn't (a suggestion or \"Update branch\" on the website, or another session's push?). See them: git -C \"$(show "$WT")\" log HEAD..origin/$BRANCH. Merge them in, run the checks, then run this again"
}

# Repos set to land through pull requests: push, open the pull request if there isn't one, and
# squash-merge it.
land_pr() {
  local ahead url title number
  local -a subject
  command -v gh >/dev/null 2>&1 || die "$NAME lands through pull requests, and that needs the GitHub CLI (gh)"
  ahead=$(git -C "$WT" rev-list --count "origin/$DEF..HEAD")
  if [ "$ahead" = 0 ]; then
    say "Nothing to land: $BRANCH has no commits that origin/$DEF lacks."
    return 0
  fi
  remote_ahead_or_die
  merge_default || exit 1
  land_gates
  scan_landing
  git -C "$WT" push -q -u origin "$BRANCH" || die "couldn't push $BRANCH"
  url=$( (cd "$WT" && gh pr view "$BRANCH" --json url,state --jq 'select(.state == "OPEN") | .url') 2>/dev/null)
  if [ -z "$url" ]; then
    if [ -n "$SUMMARY" ]; then
      url=$(cd "$WT" && gh pr create --base "$DEF" --head "$BRANCH" --title "$SUMMARY" \
        --body "Session branch \`$BRANCH\`, landed with last-drinks.") || die "gh pr create failed"
    else
      url=$(cd "$WT" && gh pr create --base "$DEF" --head "$BRANCH" --fill) || die "gh pr create failed"
    fi
  fi
  # Name the squash commit after the pull request. Without --subject, GitHub uses a one-commit
  # pull request's own commit subject. Address it by URL: a reused name has an older one too.
  title=$( (cd "$WT" && gh pr view "$url" --json title --jq .title) 2>/dev/null)
  number=$( (cd "$WT" && gh pr view "$url" --json number --jq .number) 2>/dev/null)
  subject=()
  if [ -n "$title" ] && [[ "$number" =~ ^[0-9]+$ ]]; then subject=(--subject "$title (#$number)"); fi
  if (cd "$WT" && gh pr merge "$url" --squash ${subject[@]+"${subject[@]}"} >/dev/null); then
    fetch "$REPO"
    say "Landed $BRANCH on $DEF: squash-merged $url"
  else
    die "opened $url but couldn't merge it yet (checks still running, or a review required). Wait for them (gh pr checks $url --watch), then run this again"
  fi
}

land_mode() {  # merge, pr or park, from the repo's "land" setting
  local m
  m=$(lower "$(cfg_repo "$NAME" land)")
  case "$m" in
    ""|merge) printf merge ;;
    pr|"pull request"|pull-request) printf pr ;;
    park|"park only") printf park ;;
    *) die "the land setting for $NAME is '$m'; use merge, pr or park" ;;
  esac
}
refuse_park_only() {
  [ "$(land_mode)" != park ] || die "$NAME is set to park only, so last-drinks doesn't land it. Park it ($SELF park \"$(show "$WT")\") and merge it yourself"
}

# Only a session's own branch is landed, parked or deleted: one the session branches globs match.
# A long-lived branch such as develop holds commits that aren't all meant for the default branch.
session_or_die() {  # <what: land, finish or park>
  [ "$ANY" = 1 ] && return 0
  is_session_branch "$BRANCH" && return 0
  die "$BRANCH isn't a session branch (those match: $(session_globs)), so last-drinks won't $1 it: it may be a long-lived branch whose commits aren't all meant for $DEF. That's the user's call. If they say so, run this again with --any-branch"
}

# Files git ignores in $WT that aren't caches or build output. Removing a worktree deletes ignored
# files without a word, and a session's worktree is where local notes and outputs live.
is_regenerable() {  # <path from git ls-files --directory>
  local part
  local IFS=/
  set -f
  for part in ${1%/}; do
    case "$part" in
      .venv|venv|node_modules|__pycache__|.pytest_cache|.mypy_cache|.ruff_cache|.tox|.nox|.cache|.next|.nuxt|.parcel-cache|.turbo|.gradle|dist|build|target|coverage|htmlcov|.coverage|.eggs|*.egg-info|.ipynb_checkpoints|.DS_Store|Thumbs.db|*.pyc)
        set +f; return 0 ;;
    esac
  done
  set +f
  return 1
}
keep_ignored_or_die() {
  local keep f
  [ "$DISCARD" = 1 ] && return 0
  keep=""
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    is_regenerable "$f" || keep="$keep$f"$'\n'
  done < <(git -C "$WT" ls-files --others --ignored --exclude-standard --directory 2>/dev/null)
  [ -n "$keep" ] || return 0
  printf '%s' "$keep" | head -n 20 | sed 's/^/  /' >&2
  die "$(show "$WT") holds files git ignores (above), which removing the worktree would delete. Nothing was landed or removed. Move any worth keeping out of the worktree, then run this again with --discard-ignored"
}

parse_wt_m() {  # <worktree> [-m SUMMARY] [--any-branch] [--discard-ignored] [--no-scan]
  WTARG=""; SUMMARY=""; ANY=0; DISCARD=0; NOSCAN=0
  while [ $# -gt 0 ]; do
    case "$1" in
      -m) { [ $# -ge 2 ] && [ -n "$2" ]; } || bad "-m needs a one-line summary"
          SUMMARY="$2"; shift 2 ;;
      --any-branch) ANY=1; shift ;;
      --discard-ignored) DISCARD=1; shift ;;
      --no-scan) NOSCAN=1; shift ;;
      -*) bad "unknown option: $1" ;;
      *)  [ -z "$WTARG" ] || bad "one worktree at a time"
          WTARG="$1"; shift ;;
    esac
  done
  [ -n "$WTARG" ] || bad "which worktree? Pass the path that start printed ($SELF status lists them)"
}

cmd_start() {
  local name="" slug="" from="" here=0 repo def branch wt base cur
  while [ $# -gt 0 ]; do
    case "$1" in
      --from) [ $# -ge 2 ] || bad "--from needs a value"; from="$2"; shift 2 ;;
      --here) here=1; shift ;;
      -*) bad "start: unknown option $1" ;;
      *) if [ -z "$name" ]; then name="$1"; elif [ -z "$slug" ]; then slug="$1"; else bad "start: too many arguments"; fi
         shift ;;
    esac
  done
  { [ -n "$name" ] && [ -n "$slug" ]; } || bad "usage: $SELF start <repo> <slug> [--from REF] [--here]"
  # The default pattern puts the date in front, so a slug that starts with one would carry it twice.
  if [[ "$slug" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}-(.+)$ ]]; then
    slug="${BASH_REMATCH[1]}"
    say "The branch name gets the date by itself, so the slug is $slug."
  fi
  [[ "$slug" =~ ^[a-z0-9][a-z0-9-]{0,39}$ ]] || bad "slug '$slug': lowercase letters, digits and dashes, at most 40 characters"
  repo=$(repo_dir "$name") || exit $?   # die inside $(...) only ends the subshell
  REPO="$repo"; name=$(basename "$repo")
  branch=$(branch_name "$slug") || exit $?
  wt="$(wt_root_for "$repo")/$(printf '%s' "$branch" | tr '/' '-')/$name"
  if [ "$here" = 0 ] && [ -e "$wt" ]; then
    if [ "$(git -C "$wt" symbolic-ref -q --short HEAD 2>/dev/null)" = "$branch" ]; then
      say "Already started: $branch"
      say "Worktree: $(show "$wt")"
      return 0
    fi
    die "$(show "$wt") already exists but isn't on $branch. Look at it, or pick another slug"
  fi
  ! has_origin "$repo" || fetch "$repo"
  stale_head_or_die "$repo"
  def=$(default_branch "$repo")
  if git -C "$repo" rev-parse -q --verify "refs/heads/$branch" >/dev/null \
     || git -C "$repo" rev-parse -q --verify "refs/remotes/origin/$branch" >/dev/null; then
    die "branch $branch already exists (another session's?). Pick another slug, or open it with: $SELF resume \"$(show "$repo")\" $branch"
  fi
  if [ "$here" = 1 ]; then
    # One session in the clone's own folder: a branch in place, carrying any uncommitted work.
    [ -n "$def" ] || def=$(new_repo_default "$repo")
    cur=$(git -C "$repo" symbolic-ref -q --short HEAD)
    if [ "$cur" != "$def" ]; then
      if [ -n "$cur" ] && is_session_branch "$cur"; then
        die "$(show "$repo") is already on the session branch $cur: work there, and the close lands it"
      fi
      die "$(show "$repo") is on ${cur:-a detached HEAD}, not $def. That isn't a session branch, so the close won't land it. Ask the user what to do with it, or start a worktree instead: $SELF start \"$(show "$repo")\" $slug"
    fi
    if [ -n "$from" ]; then
      git -C "$repo" switch -q -c "$branch" "$from" || die "couldn't start $branch from $from in $(show "$repo")"
    else
      git -C "$repo" switch -q -c "$branch" || die "couldn't start $branch in $(show "$repo")"
    fi
    say "Started $branch in $(show "$repo") itself, from ${from:-its $def}. Uncommitted work came along."
    say "Worktree: $(show "$repo")"
    return 0
  fi
  if [ -z "$def" ]; then
    # A new repo (no origin, or an empty one): start from its local default branch, or as an empty
    # branch when it has no commits at all. land pushes origin's first default branch.
    def=$(new_repo_default "$repo")
    [ -n "$def" ] || die "can't tell the default branch of $(show "$repo")"
    if [ -z "$from" ]; then
      if git -C "$repo" rev-parse -q --verify "refs/heads/$def" >/dev/null; then from=$def; else from=--orphan; fi
    fi
    say "$name has no branches on origin yet: starting from $( [ "$from" = --orphan ] && printf 'an empty branch' || printf '%s' "$from")."
  fi
  base="${from:-origin/$def}"
  mkdir -p "$(dirname "$wt")" || die "can't create $(show "$(dirname "$wt")")"
  if [ "$base" = --orphan ]; then
    git -C "$repo" worktree add -q --orphan -b "$branch" "$wt" || die "git worktree add --orphan failed (it needs git 2.42 or later)"
    base="nothing (an empty branch)"
  else
    git -C "$repo" rev-parse -q --verify "$base^{commit}" >/dev/null || die "no such base: $base"
    git -C "$repo" worktree add -q --no-track -b "$branch" "$wt" "$base" || die "git worktree add failed"
  fi
  wt=$(canon "$wt")
  refresh_main "$repo" "$def"
  say "Started $branch from $base ($(git -C "$wt" rev-parse -q --short --verify HEAD || printf 'no commits yet'))."
  say "Worktree: $(show "$wt")"
  say "Use that folder for every read, edit, test run and git command. Commit by path."
  hints "$wt"
}

cmd_resume() {
  local name="" branch="" here=0 repo def at wt cur
  while [ $# -gt 0 ]; do
    case "$1" in
      --here) here=1; shift ;;
      -*) bad "resume: unknown option $1" ;;
      *) if [ -z "$name" ]; then name="$1"; elif [ -z "$branch" ]; then branch="$1"; else bad "resume: too many arguments"; fi
         shift ;;
    esac
  done
  { [ -n "$name" ] && [ -n "$branch" ]; } || bad "usage: $SELF resume <repo> <branch> [--here]"
  repo=$(repo_dir "$name") || exit $?
  REPO="$repo"; name=$(basename "$repo")
  fetch "$repo"
  stale_head_or_die "$repo"
  def=$(default_branch "$repo")
  [ -n "$def" ] || die "can't tell the default branch of $(show "$repo")"
  [ "$branch" != "$def" ] || die "$def is the default branch. Start a session branch instead: $SELF start \"$(show "$repo")\" <slug>"
  at=$(worktree_of "$repo" "$branch")
  if [ -n "$at" ]; then
    say "Already open: $branch"
    say "Worktree: $(show "$at")"
    return 0
  fi
  if [ "$here" = 1 ]; then
    cur=$(git -C "$repo" symbolic-ref -q --short HEAD)
    [ "$cur" = "$def" ] || die "$(show "$repo") is on ${cur:-a detached HEAD}, not $def: leave it, or resume in a worktree (without --here)"
    [ -z "$(git -C "$repo" status --porcelain)" ] || die "$(show "$repo") has uncommitted changes: resume in a worktree (without --here), or deal with them first"
    if git -C "$repo" rev-parse -q --verify "refs/heads/$branch" >/dev/null; then
      git -C "$repo" switch -q "$branch" || die "couldn't switch to $branch"
    elif git -C "$repo" rev-parse -q --verify "refs/remotes/origin/$branch" >/dev/null; then
      git -C "$repo" switch -q --track -c "$branch" "origin/$branch" || die "couldn't switch to $branch"
    else
      die "no branch $branch here or on origin"
    fi
    wt="$repo"
  else
    wt="$(wt_root_for "$repo")/$(printf '%s' "$branch" | tr '/' '-')/$name"
    [ ! -e "$wt" ] || die "$(show "$wt") exists but isn't a worktree of $branch. Look at it first"
    mkdir -p "$(dirname "$wt")" || die "can't create $(show "$(dirname "$wt")")"
    if git -C "$repo" rev-parse -q --verify "refs/heads/$branch" >/dev/null; then
      git -C "$repo" worktree add -q "$wt" "$branch" || die "git worktree add failed"
    elif git -C "$repo" rev-parse -q --verify "refs/remotes/origin/$branch" >/dev/null; then
      git -C "$repo" worktree add -q --track -b "$branch" "$wt" "origin/$branch" || die "git worktree add failed"
    else
      rmdir "$(dirname "$wt")" 2>/dev/null
      die "no branch $branch here or on origin"
    fi
    wt=$(canon "$wt")
  fi
  if git -C "$repo" rev-parse -q --verify "refs/remotes/origin/$branch" >/dev/null; then
    if git -C "$wt" merge-base --is-ancestor HEAD "origin/$branch"; then
      git -C "$wt" merge -q --ff-only "origin/$branch" >/dev/null 2>&1 && say "Brought $branch up to origin/$branch."
    elif ! git -C "$wt" merge-base --is-ancestor "origin/$branch" HEAD; then
      say "Warning: $branch here and origin/$branch have both moved. Merge origin/$branch in before going on."
    fi
  fi
  [ "$here" = 1 ] || refresh_main "$repo" "$def"
  say "Resumed $branch at $(git -C "$wt" rev-parse --short HEAD)."
  say "Worktree: $(show "$wt")"
  say "Its last commit, the note the previous session left:"
  git -C "$wt" log -1 --format='%h %ad %an%n%B' --date=short | sed 's/^/  | /'
  [ "$here" = 1 ] || hints "$wt"
}

cmd_sync() {
  [ $# -eq 1 ] || bad "usage: $SELF sync <worktree>"
  wt_info "$1"
  clean_or_die
  fetch "$REPO"
  merge_default || exit 1
  [ "$MERGED_IN" != 0 ] || say "$BRANCH already has everything on origin/$DEF."
}

cmd_land() {
  parse_wt_m "$@"
  wt_info "$WTARG"
  clean_or_die
  session_or_die land
  refuse_park_only
  fetch "$REPO"
  if [ "$(land_mode)" = pr ]; then land_pr; else land_merge; fi
  [ "$KIND" = here ] || refresh_main "$REPO" "$DEF"
}

# Delete origin/$BRANCH, under a lease on the commit checked, so a push since then survives.
delete_remote_branch() {  # <sha it was at>
  [ -n "$1" ] || return 0
  git -C "$REPO" push -q --force-with-lease="refs/heads/$BRANCH:$1" origin --delete "$BRANCH" >/dev/null 2>&1 \
    || say "  Couldn't delete origin/$BRANCH (it may have moved since the check): look at it, then delete it yourself."
}

cmd_finish() {
  local landed=0 st="" head="" base="" remote_sha="" keep=0
  parse_wt_m "$@"
  wt_info "$WTARG"
  clean_or_die
  session_or_die finish
  refuse_park_only
  [ "$KIND" != worktree ] || keep_ignored_or_die
  # A branch landed with --any-branch isn't a session's to delete: it lands, and stays.
  is_session_branch "$BRANCH" || keep=1
  fetch "$REPO"
  if [ "$(land_mode)" = pr ]; then
    if [ "$(git -C "$WT" rev-list --count "origin/$DEF..HEAD")" = 0 ] || pr_merged; then landed=1; fi
    if [ "$landed" = 0 ]; then
      read -r st head base <<<"$(pr_head_state)"
      if [ "$st" = MERGED ] && [ "$base" = "$DEF" ] && adds_nothing; then
        say "$BRANCH's pull request merged at $(printf '%.7s' "$head"), and nothing since then adds to $DEF: nothing new to land."
        landed=1
      else
        if [ "$st" = MERGED ]; then
          say "An earlier pull request for $BRANCH merged, but not this commit into $DEF. What's here isn't on $DEF, so it goes in a new one."
        fi
        land_pr
        if [ "$(git -C "$WT" rev-list --count "origin/$DEF..HEAD")" = 0 ] || pr_merged; then landed=1; fi
      fi
    fi
    [ "$landed" = 1 ] || die "$BRANCH isn't merged yet; nothing removed"
  else
    git -C "$WT" merge-base --is-ancestor HEAD "origin/$DEF" 2>/dev/null || land_merge
    git -C "$WT" merge-base --is-ancestor HEAD "origin/$DEF" || die "$BRANCH still isn't on origin/$DEF; nothing removed"
  fi
  # Delete origin/$BRANCH only if everything on it is in HEAD: another session may have resumed
  # this branch and pushed commits there since this worktree last did.
  fetch "$REPO"
  if remote_sha=$(git -C "$REPO" rev-parse -q --verify "refs/remotes/origin/$BRANCH"); then
    git -C "$WT" merge-base --is-ancestor "$remote_sha" HEAD \
      || die "origin/$BRANCH has commits that $(show "$WT") doesn't (another session resumed it and pushed?), so nothing was removed. See them: git -C \"$(show "$WT")\" log HEAD..origin/$BRANCH. Merge them in and land again, or find out whose they are"
  else
    remote_sha=""
  fi
  [ "$keep" = 0 ] || remote_sha=""
  case "$KIND" in
    here)
      git -C "$WT" switch -q "$DEF" || die "landed, but couldn't switch $(show "$WT") back to $DEF"
      git -C "$WT" merge -q --ff-only "origin/$DEF" >/dev/null 2>&1 || say "  $DEF here couldn't be fast-forwarded to origin/$DEF: left as it is."
      if [ "$keep" = 1 ]; then
        say "Finished $BRANCH: it's on $DEF, and $(show "$WT") is back on $DEF. $BRANCH isn't a session branch, so it stays."
      else
        git -C "$REPO" branch -q -D "$BRANCH" >/dev/null 2>&1 || say "  Couldn't delete the local branch $BRANCH: delete it yourself."
        delete_remote_branch "$remote_sha"
        say "Finished $BRANCH: $(show "$WT") is back on $DEF, and the branch is deleted."
      fi ;;
    claude)
      delete_remote_branch "$remote_sha"
      say "Finished $BRANCH: it's on $DEF. This worktree is Claude Code's own, and the session is standing in it,"
      say "  so it stays for now. When you exit Claude Code, choose to remove it." ;;
    *)
      refresh_main "$REPO" "$DEF"
      remove_worktree
      if [ "$keep" = 1 ]; then
        say "Finished $BRANCH: it's on $DEF, and the worktree is removed. $BRANCH isn't a session branch, so it stays."
      else
        git -C "$REPO" branch -q -D "$BRANCH" >/dev/null 2>&1 || say "  Couldn't delete the local branch $BRANCH: delete it yourself."
        delete_remote_branch "$remote_sha"
        say "Finished $BRANCH: worktree and branch removed."
      fi ;;
  esac
}

cmd_park() {
  local -a refs; local ref
  parse_wt_m "$@"
  [ -z "$SUMMARY" ] || bad "park takes no -m: the branch's last commit message is its note"
  wt_info "$WTARG"
  clean_or_die
  session_or_die park
  [ "$KIND" != worktree ] || keep_ignored_or_die
  fetch "$REPO"
  remote_ahead_or_die
  # What the push would add: beyond the branch's own copy on origin and beyond the default branch,
  # whose lines a sync brings in and which are on origin already.
  refs=()
  for ref in "$BRANCH" "$DEF"; do
    if git -C "$WT" rev-parse -q --verify "refs/remotes/origin/$ref" >/dev/null; then refs+=("origin/$ref"); fi
  done
  [ "${#refs[@]}" != 0 ] || refs=(all)
  scan_secrets park "${refs[@]}"
  scan_public park "${refs[0]}"
  git -C "$WT" push -q -u origin "$BRANCH" || die "couldn't push $BRANCH; nothing removed"
  say "Parked $BRANCH at $(git -C "$WT" rev-parse --short HEAD), pushed to origin."
  say "Its last commit message, which is what the next session reads:"
  git -C "$WT" log -1 --format='%B' | sed 's/^/  | /'
  case "$KIND" in
    here)
      git -C "$WT" switch -q "$DEF" || die "parked, but couldn't switch $(show "$WT") back to $DEF"
      git -C "$WT" merge -q --ff-only "origin/$DEF" >/dev/null 2>&1 || true
      say "$(show "$WT") is back on $DEF."
      say "Resume with: $SELF resume \"$(show "$REPO")\" $BRANCH --here" ;;
    claude)
      say "This worktree is Claude Code's own. When you exit, removing it is safe: the branch is on origin."
      say "Resume with: $SELF resume \"$(show "$REPO")\" $BRANCH" ;;
    *)
      remove_worktree
      say "Resume with: $SELF resume \"$(show "$REPO")\" $BRANCH" ;;
  esac
}

# Delete a leftover branch only when its work is already in the default branch: merged (an
# ancestor of origin/<default>), or squash-merged as the named commit (that commit is on
# origin/<default> and makes the same change as the branch). Each copy, local and on origin, is
# checked. Never the default branch, never one a worktree has checked out.
patch_of() { git -C "$1" diff "$2" "$3" | git patch-id --stable | cut -d' ' -f1; }
cmd_prune() {
  local name="" branch="" same="" repo def wt tip base ahead remote_sha
  local -a tips
  tips=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --same-as) [ $# -ge 2 ] && [ -n "$2" ] || bad "--same-as needs a commit"; same="$2"; shift 2 ;;
      -*) bad "prune: unknown option $1" ;;
      *) if [ -z "$name" ]; then name="$1"; elif [ -z "$branch" ]; then branch="$1"; else bad "prune: too many arguments"; fi
         shift ;;
    esac
  done
  { [ -n "$name" ] && [ -n "$branch" ]; } || bad "usage: $SELF prune <repo> <branch> [--same-as COMMIT]"
  repo=$(repo_dir "$name") || exit $?
  fetch "$repo"
  stale_head_or_die "$repo"
  def=$(default_branch "$repo")
  [ -n "$def" ] || die "can't tell the default branch of $(show "$repo")"
  { [ "$branch" != "$def" ] && [ "$branch" != HEAD ]; } || die "won't delete $branch"
  wt=$(worktree_of "$repo" "$branch")
  [ -z "$wt" ] || die "$branch is checked out in $(show "$wt"): finish or park it from there instead"
  if git -C "$repo" rev-parse -q --verify "refs/heads/$branch" >/dev/null; then tips+=("refs/heads/$branch"); fi
  if git -C "$repo" rev-parse -q --verify "refs/remotes/origin/$branch" >/dev/null; then tips+=("refs/remotes/origin/$branch"); fi
  [ ${#tips[@]} -gt 0 ] || die "no branch $branch here or on origin"
  if [ -n "$same" ]; then
    same=$(git -C "$repo" rev-parse -q --verify "$same^{commit}") || die "no such commit: $same"
    git -C "$repo" merge-base --is-ancestor "$same" "origin/$def" || die "$(printf '%.7s' "$same") isn't on origin/$def; nothing deleted"
  fi
  for tip in "${tips[@]}"; do
    git -C "$repo" merge-base --is-ancestor "$tip" "origin/$def" && continue
    ahead=$(git -C "$repo" rev-list --count "origin/$def..$tip")
    [ -n "$same" ] || die "${tip#refs/} has $ahead commit(s) that origin/$def lacks; nothing deleted. If it was squash-merged, pass --same-as <the squash commit>"
    base=$(git -C "$repo" merge-base "$same^" "$tip") || die "${tip#refs/} shares no history with $(printf '%.7s' "$same"); nothing deleted"
    [ "$(patch_of "$repo" "$base" "$tip")" = "$(patch_of "$repo" "$same^" "$same")" ] \
      || die "${tip#refs/} doesn't make the same change as $(printf '%.7s' "$same"); nothing deleted. Compare: git -C \"$(show "$repo")\" diff $(printf '%.7s' "$same") ${tip#refs/}"
  done
  # The remote copy goes first, under a lease on the commit just checked, so a push made since
  # the fetch survives. If that fails, nothing is deleted.
  if remote_sha=$(git -C "$repo" rev-parse -q --verify "refs/remotes/origin/$branch"); then
    git -C "$repo" push -q --force-with-lease="refs/heads/$branch:$remote_sha" origin --delete "$branch" >/dev/null 2>&1 \
      || die "couldn't delete origin/$branch (did it move since the check?); nothing deleted"
    say "Deleted origin/$branch."
  fi
  if git -C "$repo" rev-parse -q --verify "refs/heads/$branch" >/dev/null; then
    git -C "$repo" branch -q -D "$branch" || die "couldn't delete the local $branch"
    say "Deleted the local $branch."
  fi
}

status_repo() {  # <main checkout>; prints only when there's something to report
  local repo="$1" name def cur dirty path branch flag wdirty ahead where ref day subject b merged root
  local -a out
  out=()
  name=$(basename "$repo")
  b=$(stale_head "$repo")
  if [ -n "$b" ]; then
    say "$name ($(show "$repo")):"
    say "  origin/HEAD points at $b, which origin no longer has: git -C \"$(show "$repo")\" remote set-head origin -a"
    return 0
  fi
  def=$(default_branch "$repo")
  [ -n "$def" ] || return 1
  root=$(wt_root_for "$repo")
  cur=$(git -C "$repo" symbolic-ref -q --short HEAD)
  dirty=$(git -C "$repo" status --porcelain 2>/dev/null | wc -l | tr -d ' ')
  [ "$cur" = "$def" ] || out+=("  the clone's own folder is on ${cur:-a detached HEAD}, not $def")
  [ "$dirty" = 0 ] || out+=("  the clone's own folder has $dirty uncommitted file(s)")
  while IFS="$(printf '\t')" read -r path branch flag; do
    [ -n "$path" ] || continue
    [ "$(norm "$path")" != "$(norm "$repo")" ] || continue
    if [ "$flag" = prunable ]; then
      out+=("  worktree $(show "$path") is gone from disk: git -C \"$(show "$repo")\" worktree prune")
      continue
    fi
    wdirty=$(git -C "$path" status --porcelain 2>/dev/null | wc -l | tr -d ' ')
    ahead=$(git -C "$path" rev-list --count "origin/$def..HEAD" 2>/dev/null) || ahead="?"
    where=""
    inside "$path" "$root" || where=", outside $(show "$root")"
    out+=("  worktree [$branch] $(show "$path"): $ahead commit(s) not on $def, $wdirty uncommitted$where")
  done < <(worktree_list "$repo")
  while IFS="$(printf '\t')" read -r ref day subject; do
    b="${ref#refs/remotes/origin/}"
    { [ "$b" != HEAD ] && [ "$b" != "$def" ]; } || continue
    is_session_branch "$b" || continue
    out+=("  origin/$b ($day): $subject")
  done < <(git -C "$repo" for-each-ref --no-merged="refs/remotes/origin/$def" \
             --format='%(refname)%09%(committerdate:short)%09%(subject)' refs/remotes/origin 2>/dev/null)
  merged=""
  while IFS= read -r b; do
    b="${b#refs/remotes/origin/}"
    { [ -n "$b" ] && [ "$b" != HEAD ] && [ "$b" != "$def" ]; } || continue
    is_session_branch "$b" || continue
    merged="$merged $b"
  done < <(git -C "$repo" for-each-ref --merged="refs/remotes/origin/$def" --format='%(refname)' refs/remotes/origin 2>/dev/null)
  [ -z "$merged" ] || out+=("  merged already, can be deleted from origin:$merged")
  while IFS= read -r b; do
    [ -n "$b" ] || continue
    is_session_branch "$b" || continue
    [ -z "$(worktree_of "$repo" "$b")" ] || continue
    if ! git -C "$repo" rev-parse -q --verify "refs/remotes/origin/$b" >/dev/null; then
      out+=("  $b: on this machine only, with no worktree (parked here, or left behind)")
    elif [ "$(git -C "$repo" rev-list --count "origin/$b..$b")" != 0 ]; then
      out+=("  $b: has commits origin/$b lacks, with no worktree")
    fi
  done < <(git -C "$repo" for-each-ref --format='%(refname:short)' refs/heads 2>/dev/null)
  [ ${#out[@]} -gt 0 ] || return 1
  say "$name ($(show "$repo")):"
  printf '%s\n' "${out[@]}"
}

cmd_status() {
  local fetch_first=1 d name shown=0 root skip r
  local -a repos
  repos=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --no-fetch) fetch_first=0; shift ;;
      -*) bad "usage: $SELF status [--no-fetch] [repo...]" ;;
      *) r=$(repo_dir "$1") || exit $?; repos+=("$r"); shift ;;
    esac
  done
  if [ ${#repos[@]} = 0 ]; then
    root=$(cfg_path repos)
    if [ -n "$root" ] && [ -d "$root" ]; then
      skip=" $(cfg skip | tr ',' ' ') "
      for d in "$root"/*/; do
        name=$(basename "$d")
        [ -d "$root/$name/.git" ] || continue
        case "$skip" in *" $name "*) continue ;; esac
        repos+=("$(canon "$root/$name")")
      done
    elif git rev-parse --git-dir >/dev/null 2>&1; then
      repos+=("$(main_checkout_of .)")
    else
      die "no repos to look at: run this inside a clone, name one ($SELF status <repo>), or set repos in $(show "$LD_CONFIG")"
    fi
  fi
  if [ ${#repos[@]} = 0 ]; then   # bash before 4.4 can't expand an empty array under set -u
    say "No clones in $(show "$root") (skip leaves out: $(cfg skip | tr ',' ' '))."
    return 0
  fi
  if [ "$fetch_first" = 1 ]; then
    for r in "${repos[@]}"; do
      has_origin "$r" || continue
      git -C "$r" fetch -q --prune --no-auto-maintenance --recurse-submodules=no origin >/dev/null 2>&1 &
    done
    wait
  fi
  for r in "${repos[@]}"; do status_repo "$r" && shown=1; done
  [ "$shown" = 1 ] || say "No session worktrees, unmerged session branches or busy clone folders."
  say ""
  say "Session branches here match: $(session_globs). A branch's last commit message says what it's for: git -C <repo> log -1 origin/<branch>"
}

# Secret-shaped values in the staged lines (scan_changes). Prints "file:line: [kind]", never any of
# the line. 0 clean, 1 found some, 2 couldn't run.
cmd_check() {
  local wt top rc
  [ $# -eq 1 ] || bad "usage: $SELF check <worktree>"
  [ -d "$1" ] || { printf 'last-drinks: no such folder: %s\n' "$(show "$1")" >&2; exit 2; }
  wt=$(canon "$1")
  top=$(git -C "$wt" rev-parse --show-toplevel 2>/dev/null) || { printf 'last-drinks: %s\n' "$(show "$wt") isn't a git worktree" >&2; exit 2; }
  wt=$(canon "$top")   # all of it, when given a folder inside
  scan_changes "$wt" staged; rc=$?
  case "$rc" in
    0) say "check: nothing secret-shaped in the staged changes ($SCAN_TOOL)." ;;
    1) printf '%s\n' "$SCAN_OUT"
       printf 'last-drinks: the staged lines above may hold a secret, so stop before committing. Don'"'"'t open or print those files in a session: that copies the value into it. Commit them only if this session added every line named and made up the value on it (a test fixture, an example). A key that a command generated counts as real. Unstage any other file, leave it where it is, and tell the user its place and kind.\n' >&2
       exit 1 ;;
    *) [ -z "$SCAN_OUT" ] || printf '%s\n' "$SCAN_OUT"
       printf 'last-drinks: the scan couldn'"'"'t run in %s\n' "$(show "$wt")" >&2; exit 2 ;;
  esac
}

# Record one idea or lesson from a close as an unticked line in the ideas file, so a later
# session, or a Burn My Usage run whose wishlist that file is, can pick it up. One line each,
# checked for secret-shaped values first, because the file usually lives outside any repo.
cmd_idea() {
  local repo="" text="" f day hit
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) { [ $# -ge 2 ] && [ -n "$2" ]; } || bad "--repo needs a name"; repo="$2"; shift 2 ;;
      --) shift; { [ $# -eq 1 ] && [ -z "$text" ]; } || bad "idea: after --, pass the text as one quoted argument"
          text="$1"; shift ;;
      -*) bad "idea: unknown option $1 (to start the text with a dash, put -- before it)" ;;
      *) [ -z "$text" ] || bad "idea: pass the text as one quoted argument"; text="$1"; shift ;;
    esac
  done
  [ -n "$text" ] || bad "usage: $SELF idea \"<what to change, and why>\" [--repo NAME]"
  text=$(printf '%s' "$text" | tr '\r\n\t' '   ' | sed 's/  */ /g; s/^ //; s/ $//')
  [ -n "$text" ] || bad "the idea is empty"
  [ "${#text}" -le 500 ] || bad "keep an idea to one line of 500 characters or fewer"
  case "$repo" in *[!A-Za-z0-9._-]*) bad "--repo takes a folder name: letters, digits, dots, dashes and underscores" ;; esac
  hit=$(printf '+++ b/idea\n@@ -0,0 +1 @@\n+%s\n' "$text" | awk -f "$SCRIPTS/leak-scan.awk")
  [ -z "$hit" ] || die "that idea looks like it holds a secret (${hit##*: }), so it wasn't written. Describe the problem without the value"
  f=$(ideas_file)
  mkdir -p "$(dirname "$f")" || die "can't create $(show "$(dirname "$f")")"
  if [ ! -f "$f" ]; then
    printf '# Ideas from closes\n\nEach line is something a close found worth changing. Tick it, delete it, or hand it to a session.\n\n' > "$f" \
      || die "can't create $(show "$f")"
  fi
  day=$(today)
  # A file someone else keeps (a wishlist) may not end in a newline; don't glue onto its last line.
  if [ -s "$f" ] && [ -n "$(tail -c 1 "$f")" ]; then
    printf '\n' >> "$f" || die "can't write to $(show "$f")"
  fi
  printf -- '- [ ] %s (%sfrom a close on %s)\n' "$text" "${repo:+$repo, }" "$day" >> "$f" || die "can't write to $(show "$f")"
  say "Noted in $(show "$f"): $(ideas_waiting) idea(s) from closes now waiting there."
}

cmd_config() {
  local k v src
  say "Settings file: $(show "$LD_CONFIG") ($([ -f "$LD_CONFIG" ] && printf 'present' || printf 'not there yet: the defaults below apply'))"
  for k in repos worktrees prefix branch tz label guard skip "session branches" handoffs ideas noticeboard doxblock; do
    v=$(cfg "$k"); src="settings file"
    if [ -z "$v" ]; then
      src="default"
      case "$k" in
        worktrees) v="beside each clone, in .worktrees" ;;
        prefix) v=$(host_prefix) ;;
        branch) v="{prefix}/{date}-{slug}" ;;
        tz) v="the system's" ;;
        guard) v="off" ;;
        "session branches") v=$(session_globs) ;;
        ideas) v=$(ideas_file) ;;
        noticeboard) v="on, when the noticeboard plugin is set up" ;;
        doxblock) v="on, when the doxblock plugin is set up ($(canon "$(doxblock_script)") $([ -f "$(doxblock_script)" ] && printf 'found' || printf 'not found'))" ;;
        *) v="(none)" ;;
      esac
    fi
    say "  $k: $v ($src)"
  done
  say "A new branch today would be named like: $(branch_name example)"
}

cmd="${1:-help}"
[ $# -eq 0 ] || shift
case "$cmd" in
  start)  cmd_start "$@" ;;
  resume) cmd_resume "$@" ;;
  sync)   cmd_sync "$@" ;;
  land)   cmd_land "$@" ;;
  finish) cmd_finish "$@" ;;
  park)   cmd_park "$@" ;;
  status) cmd_status "$@" ;;
  prune)  cmd_prune "$@" ;;
  check)  cmd_check "$@" ;;
  idea)   cmd_idea "$@" ;;
  config) cmd_config "$@" ;;
  help|-h|--help) awk 'NR > 1 && /^set -u/ { exit } NR > 1 { sub(/^# ?/, ""); print }' "$0" ;;
  *) bad "unknown command '$cmd' (try: $SELF help)" ;;
esac
