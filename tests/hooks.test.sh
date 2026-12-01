#!/usr/bin/env bash
# Tests for the plugin's hooks, fed JSON the way Claude Code sends it:
#
#   bash tests/hooks.test.sh
#
# guard.sh (PreToolUse) and session-start.sh (SessionStart), against throwaway repos in a
# temporary folder that is removed at the end.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
GUARD="$HERE/../hooks/guard.sh"
START="$HERE/../hooks/session-start.sh"
# shellcheck source=../skills/last-drinks/scripts/config.sh
. "$HERE/../skills/last-drinks/scripts/config.sh"
BOX=$(mktemp -d "${TMPDIR:-/tmp}/ld-hooks.XXXXXX") || exit 2
BOX=$(canon "$BOX")
[ -n "$BOX" ] && [ -d "$BOX" ] || { echo "no sandbox folder" >&2; exit 2; }
trap 'cd / && rm -rf "$BOX"' EXIT
printf '[user]\n\tname = Test\n\temail = test@example.invalid\n[commit]\n\tgpgsign = false\n[init]\n\tdefaultBranch = main\n' > "$BOX/gitconfig"
export GIT_CONFIG_GLOBAL="$BOX/gitconfig" GIT_CONFIG_NOSYSTEM=1 LAST_DRINKS_HOME="$BOX/home"
mkdir -p "$BOX/home" "$BOX/code" "$BOX/elsewhere"
on_config() { printf '%s\n' '## Settings' "- repos: $BOX/code" "- guard: ${1:-on}" > "$BOX/home/config.md"; }
on_config on

n=0; fails=0
pass() { n=$((n + 1)); printf 'ok   %s\n' "$1"; }
fail() { n=$((n + 1)); fails=$((fails + 1)); printf 'FAIL %s\n' "$1"; [ -z "${got:-}" ] || printf '%s\n' "$got" | sed 's/^/     | /'; }

make_repo() {  # <folder>
  git init -q -b main "$1"
  printf 'one\n' > "$1/a.txt"; printf 'local.env\nbuild/\n' > "$1/.gitignore"
  git -C "$1" add a.txt .gitignore; git -C "$1" commit -q -m init
}
make_repo "$BOX/code/app"
git -C "$BOX/code/app" worktree add -q -b s/feat "$BOX/code/.worktrees/s-feat/app"
make_repo "$BOX/elsewhere/other"
make_repo "$BOX/code/it's here"
mkdir -p "$BOX/code/notes"

esc() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }
edit_json() {  # <tool> <path> [cwd] [content]
  local key=file_path
  [ "$1" != NotebookEdit ] || key=notebook_path
  printf '{"session_id":"abc","transcript_path":"/x/t.jsonl","cwd":"%s","hook_event_name":"PreToolUse","tool_name":"%s","tool_input":{"%s":"%s","content":"%s"}}' \
    "$(esc "${3:-$BOX}")" "$1" "$key" "$(esc "$2")" "$(esc "${4:-x}")"
}
# guard_is <description> <expected exit> <json>
guard_is() {
  local rc
  got=$(printf '%s' "$3" | bash "$GUARD" 2>&1); rc=$?
  if [ "$rc" = "$2" ]; then pass "$1"; else got="exit $rc: $got"; fail "$1"; fi
}

# --- guard
guard_is "an edit to a tracked file in the clone's own folder is refused" 2 "$(edit_json Edit "$BOX/code/app/a.txt")"
got=$(edit_json Edit "$BOX/code/app/a.txt" | bash "$GUARD" 2>&1 >/dev/null)
case "$got" in *"start \""*"app\" <slug>"*) pass "...and the reason gives the start command for that repo" ;; *) fail "...and the reason gives the start command for that repo" ;; esac
got=$(edit_json Edit "$BOX/code/app/a.txt" | bash "$GUARD" 2>/dev/null)
if [ -z "$got" ]; then pass "...on stderr only"; else fail "...on stderr only"; fi
guard_is "a new file there is refused (git would track it)" 2 "$(edit_json Write "$BOX/code/app/new.txt")"
guard_is "a new file in a new folder there is refused" 2 "$(edit_json Write "$BOX/code/app/src/deep/new.txt")"
guard_is "a file git ignores there is allowed" 0 "$(edit_json Write "$BOX/code/app/local.env")"
guard_is "a file in an ignored folder that doesn't exist yet is allowed" 0 "$(edit_json Write "$BOX/code/app/build/out.txt")"
guard_is "a file in a worktree is allowed" 0 "$(edit_json Edit "$BOX/code/.worktrees/s-feat/app/a.txt")"
guard_is "a file in a repo outside the repos folder is allowed" 0 "$(edit_json Edit "$BOX/elsewhere/other/a.txt")"
guard_is "a file in a plain folder under the repos folder is allowed" 0 "$(edit_json Write "$BOX/code/notes/n.md")"
guard_is "a relative path is read from the session's folder" 2 "$(edit_json Edit "a.txt" "$BOX/code/app")"
guard_is "MultiEdit is covered" 2 "$(edit_json MultiEdit "$BOX/code/app/a.txt")"
guard_is "NotebookEdit's notebook_path is covered" 2 "$(edit_json NotebookEdit "$BOX/code/app/nb.ipynb")"
guard_is "a repo folder with a space and an apostrophe is covered" 2 "$(edit_json Edit "$BOX/code/it's here/a.txt")"
guard_is "a file_path key inside the content doesn't count" 0 \
  "$(edit_json Write "$BOX/code/.worktrees/s-feat/app/b.txt" "$BOX" "{\"file_path\": \"$BOX/code/app/a.txt\"}")"
# The same, with the content first: only JSON escaping tells the two keys apart.
guard_is "...even when the content comes before the real key" 0 \
  "$(printf '{"cwd":"%s","tool_name":"Write","tool_input":{"content":"%s","file_path":"%s"}}' "$(esc "$BOX")" \
     "$(esc "{\"file_path\": \"$BOX/code/app/a.txt\"}")" "$(esc "$BOX/code/.worktrees/s-feat/app/b.txt")")"
guard_is "a path that steps out of a worktree with .. through missing folders is covered" 2 \
  "$(edit_json Write "$BOX/code/.worktrees/s-feat/app/nope/../../../../app/a.txt")"
if [ "$IS_WIN" = 1 ]; then
  guard_is "a Windows path with backslashes is covered" 2 "$(edit_json Edit "$(cygpath -w "$BOX/code/app/a.txt")")"
  guard_is "a Git Bash /c/ path is covered" 2 "$(edit_json Edit "$(cygpath -u "$BOX/code/app/a.txt")")"
  guard_is "a path in another letter case is covered" 2 "$(edit_json Edit "$(printf '%s' "$BOX/code/APP/a.txt")")"
fi
guard_is "input that isn't JSON is allowed (fails open)" 0 "this is not json"
guard_is "an empty input is allowed" 0 ""
on_config off
guard_is "with the guard off, everything is allowed" 0 "$(edit_json Edit "$BOX/code/app/a.txt")"
printf '%s\n' '## Settings' '- guard: on' > "$BOX/home/config.md"
guard_is "with the guard on but no repos setting, everything is allowed" 0 "$(edit_json Edit "$BOX/code/app/a.txt")"
rm "$BOX/home/config.md"
guard_is "with no settings file, everything is allowed" 0 "$(edit_json Edit "$BOX/code/app/a.txt")"
on_config on

# --- session start
start_json() { printf '{"session_id":"abc","cwd":"%s","hook_event_name":"SessionStart","source":"startup"}' "$(esc "$1")"; }
start_says() {  # <description> <cwd> <text expected, or "" for nothing>
  local rc
  got=$(start_json "$2" | bash "$START" 2>&1); rc=$?
  if [ "$rc" != 0 ]; then got="exit $rc: $got"; fail "$1"; return; fi
  if [ -z "$3" ]; then
    if [ -z "$got" ]; then pass "$1"; else fail "$1"; fi
  else
    case "$got" in *"$3"*) pass "$1" ;; *) fail "$1" ;; esac
  fi
}
start_says "in a worktree, start-up names the worktree's branch" "$BOX/code/.worktrees/s-feat/app" "on branch s/feat"
start_says "in a clone's own folder with the guard on, it gives the rule and the command" "$BOX/code/app" "start <repo> <slug>"
start_says "in the repos folder itself, too" "$BOX/code" "start <repo> <slug>"
start_says "outside the repos folder it says nothing" "$BOX/elsewhere/other" ""
on_config off
start_says "with the guard off it says nothing in a clone's own folder" "$BOX/code/app" ""
start_says "...but still names a worktree's branch" "$BOX/code/.worktrees/s-feat/app" "on branch s/feat"
on_config on
got=$(cd "$BOX/code/app" && printf 'not json' | bash "$START" 2>&1); rc=$?
if [ "$rc" = 0 ] && case "$got" in *"start <repo>"*) true ;; *) false ;; esac; then
  pass "with input it can't read, it uses the folder it runs in"
else
  fail "with input it can't read, it uses the folder it runs in"
fi
got=$(printf '' | bash "$START" 2>&1); rc=$?
if [ "$rc" = 0 ]; then pass "it always exits 0"; else fail "it always exits 0"; fi
printf '# Ideas from closes\n\n- [ ] one (app, from a close on 2026-01-02)\n- [x] done (from a close on 2026-01-02)\n- [ ] two (from a close on 2026-01-03)\n- [ ] my own note\n' > "$BOX/home/ideas.md"
on_config off
start_says "with ideas waiting, start-up says how many unticked ones closes left" "$BOX/elsewhere/other" "2 idea(s) from earlier closes are waiting"
start_says "...alongside a worktree's branch" "$BOX/code/.worktrees/s-feat/app" "2 idea(s) from earlier closes"
rm "$BOX/home/ideas.md"
start_says "with none waiting, it says nothing about ideas" "$BOX/elsewhere/other" ""
on_config on

printf '\n%d of %d passed\n' "$((n - fails))" "$n"
[ "$fails" = 0 ]
