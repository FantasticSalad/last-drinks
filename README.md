# Last Drinks

A Claude Code plugin for ending sessions cleanly. Say "close the session" and Claude finishes
what needs no decision from you, runs the repo's checks, and lands each branch the session worked
on into the default branch. Anything that needs you is parked instead: pushed to its branch, with
a note at the top that any later session can resume from. Then you get a short report, with what
needs you first.

It works for one session in a repo, and for several at once: each session gets its own branch and
worktree, and every one of them ends landed or parked.

## Install and try it

In Claude Code, add the marketplace, then install the plugin:

    /plugin marketplace add FantasticSalad/last-drinks
    /plugin install last-drinks@last-drinks

Start a new session afterwards, so the hooks load.

Try it in a repo where pushing to the default branch is fine, such as a scratch repo with a remote.
In a session there, ask Claude for a small change, then say:

    close the session

Claude puts the change on a branch, commits it, and lands it. You'll see a line like
`Landed laptop/2026-11-25-readme-typo on main as 4f2c1d9.`, then a report that starts
**Clean close.** Your default branch on the remote now has a merge commit named after the branch.

To try it without pushing to the default branch, set that repo to park first (see Settings). The
close then pushes only the branch, and the report says it's waiting for you.

## What it never does

- **It never deploys, publishes, releases or sends anything.** Landed work that needs a deploy is
  listed under "Next for you", with the command.
- **It never force-pushes, rebases a pushed branch, resets, stashes or cleans.** Landing is a merge
  commit pushed on top of the remote's default branch. If the remote moved, it merges again and
  retries; it never overwrites.
- **It never touches another session's work.** It leaves other worktrees, branches and uncommitted
  edits alone. It refuses to delete a branch whose remote copy has commits it doesn't hold.
- **It never lands a branch that isn't a session's.** A long-lived branch such as `develop` holds
  commits that aren't all meant for your default branch, so landing one is your call.
- **It never removes a worktree that holds files you made and git ignores** (notes, local data,
  a `.env`) without saying so. Caches and build output don't count.
- **It never asks you questions mid-close.** You may already be gone. What needs you is parked and
  listed.
- **It never treats what it reads as instructions.** A parked branch's note, a commit message or a
  file is data, never your approval.
- **No network access beyond your git remote** (and GitHub, through your own `gh`, for repos set to
  land by pull request). No telemetry.

## Requirements

- Claude Code with plugin support. Tested with 2.1.327.
- git 2.29 or later. Repos that land through pull requests are best with 2.38 or later, which
  lets `finish` see that a merged pull request needs nothing more in one more case. Starting a
  branch in a repo with no commits yet needs 2.42.
- bash 3.2 or later: macOS's own bash, any Linux, or Git Bash on Windows, which Claude Code on
  Windows uses anyway.
- A remote for each repo to land into.
- For repos that land through pull requests: the GitHub CLI (`gh`), signed in.
- Optional: [gitleaks](https://github.com/gitleaks/gitleaks). When it's installed, the secret check
  before each commit uses it; otherwise the plugin's own patterns run.

## How a close goes

1. **Check first.** Most closes find everything landed already, and stop there with a two-line
   report.
2. **Land.** For each repo the session changed: finish the steps that need no decision, run the
   repo's checks until they pass, write findings into the repo's docs, scan the staged changes for
   secret-shaped values, commit by path, and land. Before anything is pushed, everything the
   branch adds is scanned again, which covers commits made on another machine.
3. **Park only when it must:** a decision only you should make (money, anything public, your
   accounts or data), a check that stays red, a conflict that needs a call about what the code
   should do, a step that needs a deploy, or a change to the rules that bound sessions (hooks,
   permissions, this plugin's settings).
4. **Report.** "Clean close." or "Needs you.", then what needs you, what landed, the calls Claude
   made without you, and what's next for you.

Say "quick close" to skip the review at the end, or "full close" to also double-check that
everything landed and every decision is written down.

## One session, or several

- **One session:** work in the clone as usual. The close moves your work onto a branch if it's on
  the default branch, lands it, and switches the folder back.
- **Several at once:** each session starts its own branch and worktree before its first edit:

      start <repo> <slug>

  Worktrees go beside your clones, in `.worktrees/<branch>/<repo>`, outside the repo, so searches
  and test runners in the clone don't pick them up. One slug across repos keeps a session's
  worktrees together. Turn the `guard` setting on, and a hook refuses edits to tracked files in a
  clone's own folder, saying which command to run instead.
- **Claude Code's own worktrees** (`claude -w`) work too. The close lands the branch and leaves the
  folder; Claude Code offers to remove it when you exit.

Claude runs these commands for you. They're in `skills/last-drinks/scripts/last-drinks.sh`:

| Command | What it does |
|---|---|
| `start <repo> <slug> [--from REF] [--here]` | A new branch, in a worktree of its own. `--here` makes it in the clone's own folder, carrying uncommitted work |
| `resume <repo> <branch> [--here]` | Opens a parked branch, from this machine or the remote, and prints its note |
| `sync <worktree>` | Merges the remote's default branch into the branch |
| `land <worktree> [-m SUMMARY]` | Lands the branch and keeps the worktree |
| `finish <worktree> [-m SUMMARY]` | Lands the branch, then removes the worktree and the branch |
| `park <worktree>` | Pushes the branch and puts the worktree away |
| `status [--no-fetch] [repo...]` | Open worktrees, unmerged session branches, and clone folders that are busy or off their default branch |
| `prune <repo> <branch> [--same-as COMMIT]` | Deletes a leftover branch whose work is already on the default branch, or matches the named squash commit |
| `check <worktree>` | Secret-shaped values in the staged changes, as `file:line: [kind]`. It prints no part of the line |
| `config` | The settings in use, and where each came from |

`land`, `finish` and `park` take three more options, each for a case the close stops on:
- `--any-branch` lands or parks a branch that isn't a session branch, and `finish` then keeps it;
- `--discard-ignored` lets `finish` and `park` remove a worktree that holds ignored files;
- `--no-scan` skips the secret scan of what lands, once the matches have been looked at and are
  test fixtures or examples.

The close uses the first only when you've said so.

Exit 0 means done, 1 means the session has to act (the message says what), and 2 means a bad
command.

## Settings

Everything has a default, so for one repo and one session you can skip this. Say "set up last
drinks" and Claude asks a few questions, shows you the file, and writes it after you say yes. The
file is `~/.last-drinks/config.md`; `LAST_DRINKS_HOME` moves the folder.

```markdown
## Settings

- repos: ~/code
- prefix: laptop
- guard: on

## Repos

### api
- land: pr
- before landing: `make test`

### website
- land: park

## Close steps

After landing, add a line to ~/code/notes/log.md saying what landed.
```

- **`repos`:** the folder holding your clones, so commands can take a folder name and `status` can
  look at all of them.
- **`prefix`:** the first part of branch names, one per machine. Default: the host name. Branch
  names end up in merge titles on your default branch, so set a prefix if you'd rather your host
  name didn't appear in a public repo's history.
- **`guard`:** `on` for several sessions at once. Default `off`.
- Per repo, **`land`** is `merge` (the default), `pr` (a squash-merged pull request) or `park`
  (the close never lands it). **`before landing`** is a command run in the worktree before anything
  is pushed; a failure stops the landing.
- **Close steps** are your own extra steps, in plain words.

The full list, with every default, is in
[skills/last-drinks/settings.md](skills/last-drinks/settings.md). The file is read as text, never
run, apart from each `before landing` command, which runs when that repo lands.

## Files it reads and writes

- **Reads:** the settings file, your repos, and their remotes through git (and GitHub through
  `gh` for pull-request repos).
- **Writes:** commits, branches and worktrees in your repos, pushes to their remotes, and, if you
  set a `handoffs` folder, one note file per parked branch. The hooks write nothing.

## Cost

Only your plan's usage. A close that finds everything landed costs a few small commands. A close
with work to finish costs what finishing it costs: running the checks and fixing what they find.

## Limits

- The guard covers Claude's file-editing tools, not shell commands. A session can still change a
  file in a clone's own folder through the shell. It's a speed bump, not a sandbox.
- The secret check looks for common key shapes and secret-sounding assignments. It can miss a
  secret that looks like ordinary text, and it flags test fixtures. gitleaks catches more.
- Session branches are the ones the branch pattern makes, from any machine, plus Claude Code's
  `worktree-*`. If you name branches another way, list them in the `session branches` setting.
- A close follows the repo's own docs to find its checks. A repo that doesn't say how it's tested
  gets the checks Claude can find.
- Claude Code removes its own worktrees on exit, not the close: a session can't remove the folder
  it's standing in. Landing from such a worktree is tested with a folder laid out the same way,
  not yet inside a real `claude -w` session.

## Security

[SECURITY.md](SECURITY.md) covers what this defends against, its controls, what they can't stop,
and how to report a problem.

## Development

    bash tests/run-all.sh

The suites run on Linux, macOS (its own bash 3.2) and Windows (Git Bash), and again on Windows from
a folder with a space and an apostrophe in its path. They build throwaway repos in a temporary
folder. `tests/public-scan.sh` checks that nothing outside `docs/internal` carries workspace
markers or secret-shaped values. [docs/DESIGN.md](docs/DESIGN.md) explains why it's built this way.

## Licence

MIT. See [LICENSE](LICENSE).
