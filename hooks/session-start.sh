#!/usr/bin/env bash
# session-start.sh: a SessionStart hook. Gives Claude one line of context:
# - in a linked worktree: which worktree and branch this session is on;
# - with the guard on, in or under the repos folder: the rule that each session works on a branch
#   and worktree of its own, and the command that starts one.
# Otherwise it prints nothing. It always exits 0, so it can never stop a session starting.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 0
# shellcheck source=../skills/last-drinks/scripts/config.sh
. "$HERE/../skills/last-drinks/scripts/config.sh" 2>/dev/null || exit 0

payload=$(cat 2>/dev/null) || payload=""
cwd=$(json_string "$payload" cwd | tr '\\' '/')
[ -n "$cwd" ] && [ -d "$cwd" ] || cwd=$PWD
cwd=$(canon "$cwd")
script="$(canon "$HERE/../skills/last-drinks/scripts")/last-drinks.sh"

if top=$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null) && [ -f "$top/.git" ]; then
  gitdir=$(git -C "$top" rev-parse --git-dir 2>/dev/null)
  case "$gitdir" in
    */worktrees/*)
      branch=$(git -C "$top" symbolic-ref -q --short HEAD 2>/dev/null) || exit 0
      printf 'last-drinks: this session is in the worktree %s, on branch %s. At the end, "close the session" lands it or parks it.\n' "$(canon "$top")" "$branch"
      exit 0 ;;
  esac
fi

[ "$(lower "$(cfg guard)")" = on ] || exit 0
root=$(cfg_path repos)
[ -n "$root" ] || exit 0
inside "$cwd" "$root" || exit 0
printf 'last-drinks: sessions on this machine each work on a branch and worktree of their own. Before your first edit in a repo under %s, run: bash "%s" start <repo> <slug>, and work only in the worktree it prints. At the end, "close the session" lands it or parks it.\n' "$root" "$script"
exit 0
