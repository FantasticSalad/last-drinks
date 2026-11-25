#!/usr/bin/env bash
# guard.sh: a PreToolUse hook for Edit, Write, MultiEdit and NotebookEdit.
#
# With the guard setting on, it refuses an edit to a file git tracks, or would track, in a clone's
# own folder under the repos setting: the folder every session on this machine shares. Each
# session edits in a worktree of its own instead (last-drinks.sh start). Files git ignores there,
# such as .env files and local data, can still be edited, and worktrees and folders outside the
# repos setting aren't touched.
#
# It fails open: no settings file, the guard off, an input it can't read, a path outside the repos
# folder or a git error all allow the call. Exit 2 refuses it and tells Claude why. Shell commands
# aren't covered, so this is a speed bump, not a sandbox (SECURITY.md).
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 0
# shellcheck source=../skills/last-drinks/scripts/config.sh
. "$HERE/../skills/last-drinks/scripts/config.sh" 2>/dev/null || exit 0

payload=$(cat 2>/dev/null) || exit 0
[ "$(lower "$(cfg guard)")" = on ] || exit 0
root=$(cfg_path repos)
{ [ -n "$root" ] && [ -d "$root" ]; } || exit 0

raw=$(json_string "$payload" file_path)
[ -n "$raw" ] || raw=$(json_string "$payload" notebook_path)
[ -n "$raw" ] || exit 0
raw=$(printf '%s' "$raw" | tr '\\' '/')
case "$raw" in
  /*|[A-Za-z]:/*) path="$raw" ;;
  *) cwd=$(json_string "$payload" cwd | tr '\\' '/'); [ -n "$cwd" ] || exit 0; path="$cwd/$raw" ;;
esac

# Resolve . and .. by name first, so a path through a folder that doesn't exist can't step out of
# a worktree into a clone's own folder before the walk below finds a folder that does.
lexnorm() {
  local p="$1" lead="" res="" part rest
  case "$p" in
    [A-Za-z]:/*) lead="${p%%/*}"; p="${p#*/}" ;;
    /*) p="${p#/}" ;;
    *) return 1 ;;
  esac
  rest="$p/"
  while [ -n "$rest" ]; do
    part="${rest%%/*}"; rest="${rest#*/}"
    case "$part" in
      ""|.) ;;
      ..) res="${res%/*}" ;;
      *) res="$res/$part" ;;
    esac
  done
  printf '%s%s' "$lead" "${res:-/}"
}
path=$(lexnorm "$path") || exit 0

# The nearest folder that exists: a new file's folder may not exist yet.
dir=$(dirname "$path")
while [ ! -d "$dir" ]; do
  parent=$(dirname "$dir")
  [ "$parent" != "$dir" ] || exit 0
  dir="$parent"
done
# git gets the canonical folder: Git Bash doesn't convert a /c/... path holding an apostrophe.
cdir=$(canon "$dir")
path="$cdir/${path#"$dir"/}"
top=$(git -C "$cdir" rev-parse --show-toplevel 2>/dev/null) || exit 0
[ -d "$top/.git" ] || exit 0              # a linked worktree or a submodule: its .git is a file
inside "$top" "$root" || exit 0
git -C "$top" check-ignore -q -- "$path" 2>/dev/null
[ $? = 1 ] || exit 0                      # 0: git ignores it; anything else: git couldn't say

script="$(canon "$HERE/../skills/last-drinks/scripts")/last-drinks.sh"
printf '%s\n' "last-drinks guard: $path is in $(canon "$top"), the clone's own folder, which every session on this machine shares. Start a branch and worktree of your own first: bash \"$script\" start \"$(canon "$top")\" <slug>, then make this edit to the same file in the worktree it prints. Files git ignores can still be edited here." >&2
exit 2
