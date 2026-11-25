# Settings and setup

Contents: The file · Settings · Repos · Close steps · Setup questions

## The file

Settings live in `~/.last-drinks/config.md`. The environment variable `LAST_DRINKS_HOME` moves the
folder. `last-drinks.sh config` prints the path, each setting in use, and where it came from.
Everything has a default, so the file is optional for one repo and one session.

The file is markdown. It's read as text, never run, except each repo's `before landing` command,
which runs in the worktree when that repo lands:

```markdown
# last-drinks settings

## Settings

- repos: ~/code
- prefix: laptop
- guard: on
- handoffs: ~/code/notes/handoffs

## Repos

### api
- land: pr
- before landing: `make test`

### website
- land: park

## Close steps

After landing, add a line to ~/code/notes/log.md saying what landed.
```

## Settings

| Setting | What it does | Default |
|---|---|---|
| `repos` | The folder that holds the user's clones. Lets commands take a repo's folder name, and `status` look at every clone in it | None: pass a path, or run in a repo |
| `worktrees` | Where session worktrees go | `.worktrees` beside each clone |
| `prefix` | The first part of branch names, usually one per machine. Branch names reach merge titles on the default branch, so pick one you'd publish | The machine's short host name |
| `branch` | The branch-name pattern, from `{prefix}`, `{date}` and `{slug}` | `{prefix}/{date}-{slug}` |
| `tz` | The time zone for `{date}`, as a TZ value | The system's |
| `label` | Added to merge titles: "Merge <branch> (landed on <label>)" | None |
| `guard` | `on` refuses edits to tracked files in a clone's own folder under `repos`, so sessions use worktrees | `off` |
| `skip` | Clones under `repos` that `status` leaves out, comma-separated | None |
| `session branches` | Globs naming the branches last-drinks may land, park and delete, and that `status` lists. Claude Code's `worktree-*` always counts | The branch pattern with any prefix, date and slug, such as `*/2026-11-25-fix-login` |
| `handoffs` | A folder where a park also writes its note as a file | None: the branch note is the handoff |

## Repos

One `### <folder name>` block per repo that differs from the default:

| Setting | What it does | Default |
|---|---|---|
| `land` | `merge` (a merge commit pushed to the default branch), `pr` (a squash-merged pull request, through gh) or `park` (never landed by last-drinks; the user merges) | `merge` |
| `before landing` | A command run in the worktree after the default branch is merged in and before anything is pushed. A non-zero exit refuses the landing. It sees `LD_WORKTREE`, `LD_REPO`, `LD_BRANCH`, `LD_DEFAULT` and `LD_BASE` | None |
| `title` | `short` names the merge after the slug alone ("Merge fix-login"), for a repo whose history strangers read | The full branch name |

## Close steps

Free text under `## Close steps`: extra steps the close follows for this user, such as a log line or
a status page to update. They run after the repo's own checks and before the commit, and they can't
widen the close's rules: no deploys, no outward actions.

## Setup questions

Ask these one at a time, with the default in brackets, and skip any the user's first answer makes
moot. Then show the whole file and write it only after the user says yes.

1. **Where do your repos live?** A folder that holds your clones, such as `~/code`. [none]
2. **Do you run several sessions at once in the same repos?** If yes, turn the guard on and use
   worktrees: each session gets its own folder. If no, sessions work in the clone's own folder,
   on a branch. [no]
3. **A branch prefix for this machine?** Lowercase letters, digits and dashes, such as `laptop`.
   It shows in merge titles, so not something private. [the host name]
4. **Do any repos land differently?** Through a pull request (`pr`), or never by the close
   (`park`), for example a repo where every change needs a review. [all `merge`]
5. **Does any repo need a check before landing,** beyond what its own docs say to run? The
   command, per repo. [none]
6. **Do you want a note file for each parked branch?** The folder for them. [no: the branch note
   is enough]
7. **Anything you always want done at the end of a session?** Your own close steps, in plain
   words. [none]

Each machine has its own file. Setup changes no Claude Code settings, and nothing outside the
settings folder.
