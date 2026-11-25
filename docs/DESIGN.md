# Design

## The close is the product

Ending a session is where work gets lost. Claude Code has worktrees, and `/ship` opens and watches
a pull request, but nothing decides, at the end of a session, which work can land and which has
to wait for you, writes down why, and leaves the branch where the next session can pick it up.
Wrap-up skills that commit and write a handoff file are common; the ones seen don't choose between
landing and parking, or work across several sessions at once.

The rule that makes it work: **land by default, park only for a reason you can name.** How many
steps are left isn't a reason. A decision only the user should make is. So is a check that stays
red, a deploy, or a change to the rules that bound sessions.

## A skill the user triggers, not a hook

Claude Code gives a plugin's SessionEnd hook about 1.5 seconds, too little to run checks or
resolve a conflict. So the close is a skill: the user says "close the session" while the session
can still work. The hooks only guard and inform.

## Worktrees outside the repo

`start` puts a worktree at `<worktrees>/<branch with dashes>/<repo>`, by default in `.worktrees`
beside the clones. Inside the repo, a worktree gets picked up by searches, file watchers and test
discovery in the clone itself. Outside it, sessions in different repos that share a slug sit in
one folder, so a session that changed three repos has one place to look.

Claude Code's own worktrees live inside the repo, in `.claude/worktrees/`. The close lands them like
any other and leaves the folder, because the session is standing in it and Windows can't remove a
folder a process is using. Claude Code offers to remove it on exit.

## One session needs no worktree

Someone running one session in a plain clone shouldn't have to learn worktrees. `start --here`
makes the branch in the clone's own folder, carrying uncommitted work with it, and `finish` and
`park` switch that folder back to the default branch afterwards. The guard is off by default for
the same reason. Several sessions at once is the step up: turn the guard on and use `start`.

## Landing is a merge commit

Landing builds the merge with `git commit-tree`: the branch already holds the remote's default
branch, so the merge's tree is the branch's tree, and nothing is checked out to build it. The push
has no force. If the remote moved, the push is refused, and the helper fetches, merges again and
retries. Afterwards it fast-forwards the clone's own folder when that's on the default branch and
git can do it without touching uncommitted edits; otherwise it leaves the folder as it is.

Only session branches land: the ones the branch pattern makes, from any machine, and Claude Code's
`worktree-*`. A long-lived branch such as `develop` holds commits that aren't all meant for the
default branch, so landing one takes an explicit option, and the branch is never deleted. The merge's title names the
branch, so `git log --first-parent` on the default branch reads as a list of landed sessions.

A repo that needs reviews can land through squash-merged pull requests instead (`land: pr`), and a
repo the close shouldn't land at all can be set to park only.

## Checks before landing

A close runs the repo's own checks, found from its docs and CI. A repo can add one more, `before
landing`, which runs after the remote's default branch is merged in and before anything is pushed,
so it checks the tree that will land. It's a command in the settings file, not a script in the
plugin, because what to check is the repo's business.

## The settings file

Settings are a markdown file in the user's home folder, `~/.last-drinks/config.md`. They're per
machine (a branch prefix, where clones live), so they don't belong in Claude Code's own settings,
which users often sync. Markdown lets per-repo blocks and free-text close steps sit in one file
people can read. It's parsed with awk, never sourced.

## bash 3.2, and no jq or Python

macOS still ships bash 3.2, and Claude Code on Windows runs Git Bash. The scripts avoid newer bash
features, and CI runs them on all three systems. The hooks read Claude Code's JSON input with grep,
sed and awk, so they need nothing installed. On Windows every path is turned into `C:/x/y` form
before git sees it: Git Bash doesn't convert a `/c/...` path that holds an apostrophe, and profile
folders often have one.

## Origin

This plugin is the public form of tools its author has used since October 2026 to run several
Claude Code and Codex sessions across two machines.

| Private tools | This plugin | Why |
|---|---|---|
| A session script with the author's code folder, machine names, time zone and repo list written in | `repos`, `worktrees`, `prefix`, `tz` and `skip` settings, with defaults | A stranger's machine looks nothing like the author's |
| Two repos' landing gates written into the script | A `before landing` command per repo | What to check is each repo's business |
| A list of repos that land through pull requests | `land: pr` per repo, plus `land: park` | The same choice, as a setting |
| Merge titles naming the author's machine | An optional `label` setting, and `title: short` for repos strangers read | |
| A close procedure tied to the author's own records and review tools | One skill, with the user's own close steps as free text in the settings file | Nobody else has those tools |
| Worktrees only | Also a clone's own folder on a branch (`--here`), and Claude Code's own worktrees | One session shouldn't need worktrees |
| An edit guard in Python, keyed to a policy start date | A bash hook, off unless the user turns it on | Python isn't on every machine; one session doesn't need it |
| A secret check in Python | The same patterns in awk, or gitleaks when installed | No extra runtime |
| Dates in the author's own time zone, written in | The system's time zone, or a `tz` setting | |
