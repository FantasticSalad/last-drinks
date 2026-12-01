#!/usr/bin/env bash
# session-start.sh: a SessionStart hook. Gives Claude a line or two of context:
# - in a linked worktree: which worktree and branch this session is on;
# - with the guard on, in or under the repos folder: the rule that each session works on a branch
#   and worktree of its own, and the command that starts one;
# - when earlier closes left ideas in the ideas file: how many, and where.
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
said=""

if top=$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null) && [ -f "$top/.git" ]; then
  gitdir=$(git -C "$top" rev-parse --git-dir 2>/dev/null)
  case "$gitdir" in
    */worktrees/*)
      if branch=$(git -C "$top" symbolic-ref -q --short HEAD 2>/dev/null); then
        printf 'last-drinks: this session is in the worktree %s, on branch %s. At the end, "close session" lands it or parks it.\n' "$(canon "$top")" "$branch"
        said=1
      fi ;;
  esac
fi

if [ -z "$said" ] && [ "$(lower "$(cfg guard)")" = on ]; then
  root=$(cfg_path repos)
  if [ -n "$root" ] && inside "$cwd" "$root"; then
    printf 'last-drinks: sessions on this machine each work on a branch and worktree of their own. Before your first edit in a repo under %s, run: bash "%s" start <repo> <slug>, and work only in the worktree it prints. At the end, "close session" lands it or parks it.\n' "$root" "$script"
  fi
fi

n=$(ideas_waiting)
case "$n" in ''|*[!0-9]*) n=0 ;; esac
if [ "$n" -gt 0 ]; then
  printf 'last-drinks: %s idea(s) from earlier closes are waiting in %s. Mention any that bear on what the user asks for; do not start on them unasked.\n' "$n" "$(ideas_file)"
fi
exit 0
