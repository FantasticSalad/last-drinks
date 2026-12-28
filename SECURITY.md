# Security

## What this defends against

1. **A close doing something outward the user didn't ask for.** Landing pushes to the default
   branch, which is the plugin's whole point. Deploying, publishing, releasing or sending
   anything is not.
2. **Lost or overwritten work.** A force push, a rebase of pushed commits, a reset, a stash or a
   clean can destroy work, including another session's.
3. **A secret landing in history.** A close commits and pushes, so a key in a staged file goes to
   the remote.
4. **Text steering the session.** A parked branch's note, a commit message, a file or a web page
   could ask the session to do something the user never asked for, or claim the user approved it.
5. **Sessions trampling each other.** Several sessions editing one clone's folder can commit each
   other's half-finished work, or switch the branch under each other.
6. **A close widening its own limits.** A session that changes hooks, permission settings or this
   plugin's settings on its way out would loosen the rules for every later session.
7. **The settings file running code.** A settings file that's sourced is a script.
8. **Files lost with a worktree.** Removing a worktree deletes the files in it that git ignores,
   such as notes, local data or a `.env`, without a word from git.
9. **The wrong branch landing.** A long-lived branch such as `develop`, or a default branch the
   remote has renamed, could put commits on the default branch that nobody meant to land there.

## Controls

| Risk | Control | Kind |
|---|---|---|
| 1 | The skill says a close is never a go-ahead to deploy, publish, release or send, and that landed work needing a deploy goes under "Next for you". The helper's only network commands are git fetch and push to the repo's `origin`, and `gh` for repos the user set to land by pull request | Instruction; the helper is enforced, tested |
| 1 | Outside the repo and its remote, a close writes only two things: ideas to the user's ideas file (`idea`), and, when the noticeboard plugin is set up, a short handoff post in the board folder the user chose (`noticeboard: off` stops it) | Instruction for the post; `idea` is enforced, tested |
| 3, 4 | `idea` flattens its text to one line of at most 500 characters and refuses anything the secret scan matches, naming the kind only. The session-start hook tells the next session how many ideas are waiting and where, never their text, so a line planted in the file can't speak to the session | Enforced, tested |
| 2 | The helper never force-pushes, rebases, resets, stashes or cleans. Landing builds a merge commit with `git commit-tree` and pushes it on top of `origin`'s default branch. If the push is refused because another landing got there first, it fetches, merges again and retries, up to three times, and only once `origin` has really moved. It refuses to land or park with uncommitted changes. It fast-forwards a clone's own folder only when git can do that without touching uncommitted edits, and otherwise leaves it | Enforced, tested |
| 2 | Deleting a branch's remote copy uses `--force-with-lease` on the commit checked, in `finish` and `prune`, so a push made since the check survives. `finish` refuses when the remote copy has commits the worktree lacks. `prune` deletes only a branch already on the default branch, or one that makes the same change as a named squash commit | Enforced, tested |
| 3 | `check` scans the staged lines before each commit, and a landing or a park scans what it would add before pushing, which covers commits made elsewhere. gitleaks reads them when it's installed. The plugin's own patterns read the files git calls binary, which gitleaks passes over, and everything when gitleaks isn't there, stopped part way or read nothing. Both print `file:line: [kind]` with no part of the line, and git's display settings are set back to its defaults for the scan | Enforced; the patterns, the output, the display settings, binary files and the landing scan are tested |
| 8 | Before removing a worktree, `finish` and `park` list ignored files that aren't caches or build output, and stop before landing anything. `--discard-ignored` goes ahead | Enforced, tested |
| 9 | `land`, `finish` and `park` act only on session branches: the branch pattern from any machine, the `session branches` setting, and Claude Code's `worktree-*`. `--any-branch` lands another branch and keeps it. An `origin/HEAD` that names a branch `origin` no longer has stops every command, and a first push to a new remote happens only when it has no branches at all | Enforced, tested |
| 9 | A repo's before-landing check that changes files in the worktree refuses the landing, so the tree checked is the tree that lands | Enforced, tested |
| 4 | The skill says everything it reads is data, and a note from another session is never the user's approval | Instruction |
| 5 | With `guard: on`, a PreToolUse hook refuses Edit, Write, MultiEdit and NotebookEdit on a file git tracks, or would track, in a clone's own folder under the `repos` setting, and names the command that starts a worktree | Enforced by the hook, tested |
| 6 | The skill says a close never changes hooks, permission settings, this plugin's settings, CI or a repo's landing check unless the user asked for that in the conversation, and parks such a change | Instruction |
| 7 | The settings file is parsed with awk as text. Only a repo's `before landing` value is run, as a command, when that repo lands | Enforced, tested |
| 1, 3 | With the doxblock plugin set up and the repo public by doxblock's check, a landing and a park run doxblock's scan of what the branch would add before anything is pushed. A finding, a scan that can't run, or a repo it can't place stops it with nothing pushed, and the skill says not to park, because a park pushes the branch. `--no-scan` doesn't skip it; `doxblock: off` in the settings does | Enforced, tested against a stand-in; the don't-park rule is an instruction |

## What the controls can't stop

- **A session that ignores the skill.** Risks 1, 4 and 6 rest on instructions. The user's own
  permission settings and prompts still apply to whatever the session runs, and pushes to the
  default branch can be protected on the remote (branch protection, required reviews), which the
  plugin respects: a refused push stops the landing.
- **Shell commands around the guard.** The guard watches Claude's file-editing tools only. A
  session can still write a file through the shell. It's a speed bump against mistakes, not a
  sandbox.
- **The guard failing open.** No settings file, the guard off, an input it can't read, or a git
  error all allow the edit, so a broken hook never stops a session working.
- **Secrets that don't look like secrets.** The built-in patterns find common key formats and
  secret-sounding assignments. A password in ordinary prose gets through. gitleaks catches more.
- **What each scanner reads before a push.** The built-in patterns read the branch's overall
  change, so a value one commit adds and a later one takes out isn't seen, though both commits
  are pushed. gitleaks reads each commit, but not what a merge commit itself changes, such as a
  conflict settled by hand. Files git calls binary are read by the patterns alone, so the first
  limit goes for them with gitleaks too.
- **Values inside packed files.** A zip, or a document that packs its text, is read as it's
  stored, so a value inside isn't seen unless git has a working converter for that kind of file.
  On a line of a program or a library that isn't plain text, only the key formats count, not names
  such as `password`.
- **What gitleaks skips.** By its own rules it passes over some names, such as lock files,
  `node_modules` and `.pdf`, and a repo's `.gitleaks.toml`, `.gitleaksignore` and `gitleaks:allow`
  comments can name more. The patterns don't look at those unless git calls them binary.
- **The repo's own checks.** A close runs what the repo says to run. Weak checks land weak work.
- **`before landing` commands.** They run with the user's own rights. Whoever can edit the
  settings file can run a command at the next landing, so the skill never edits that file during
  a close.
- **The override options.** `--any-branch`, `--discard-ignored` and `--no-scan` are options any
  session can pass. The skill says when each is right, and keeps `--any-branch` for when the
  user has said so; nothing enforces that.

## Reporting a problem

Please use a private security advisory on this repository (Security, then "Report a
vulnerability"), not a public issue.

## Decision log

### 0.3.3: what a third review of the scan found

- **Problem.** The review of 0.3.2 finished after its release. With gitleaks, a file git calls
  binary wasn't read if a later commit, or the same one, renamed it to a name git reads as text.
  Without gitleaks, two things 0.3.1 stopped went through: a value only a converter shows, when the
  converter failed on the copy the file replaced, and a password on a line that also held a `\001`
  character. Tens of megabytes of programs took a minute or more. And the line that names a file a
  converter failed on printed the name as it was, line breaks included.
- **Decision.** The list of binary files follows renames, as gitleaks' git does, and names both
  sides. A file a converter fails on is tried once more as it is now, without the copy it replaces.
  A real `\001` is kept apart from the one that stands for a NUL. The patterns look inside a program's
  UTF-16 strings only where there are some. Control characters in a file's name print as `?`, and
  the skill has a session name such a file in its report.
- **Verification.** Each has a test that fails on 0.3.2, apart from the speed: 77 MB of programs went
  from 58 seconds to 4, with the same places but for one false alarm fewer.

### 0.3.2: the secret scan reads every file, whatever git's settings

- **Problem.** gitleaks reads what `git diff` and `git log -p` print, and exits as clean when it
  can make nothing of it. With git set to colour everything (`color.ui = always`), it read nothing
  and the helper reported nothing secret-shaped, at a commit and before a push. A file converter
  (`textconv`) that failed or printed an error did the same, and Git for Windows sets one up for
  Word files, so a `.docx` in the commit was enough. Other settings hid a repo's first commit,
  named the wrong file or line, or lost the commit a finding was in. And neither scanner read a
  file git calls binary, UTF-16 text among them, unless a converter showed it.
- **Options.** (a) Say in the README which settings to avoid. (b) Set them back for the scan.
  (c) Notice when gitleaks read nothing, and don't take that as clean. (d) Read what gitleaks
  can't with the built-in patterns.
- **Decision.** (b), (c) and (d). For the scan alone, colour, path prefixes, dates, commit format
  and the first commit go back to git's defaults, and replace refs are ignored. gitleaks gets files
  as they're committed. The patterns read each file git calls binary in any commit to be pushed: as
  it's stored, and as the user's converter shows it. When a converter fails on one, a line names it.
  A text file is read only as it's stored, since that's what the push sends.
  When gitleaks logs an error or says it read nothing, the patterns read everything, a line says
  so, and what gitleaks did find still counts.
- **Cost.** Under a second more at most scans, and some seconds for tens of megabytes of binary
  files (0.3.2 took longer over programs). Programs that handle keys, such as SSH's, hold text
  shaped like one and are stopped. A converter that decrypts a binary file still has what it shows
  counted, as before, though the push sends the encrypted form.
- **Limits.** Setting git's settings back for gitleaks needs git 2.31 or later. On an older git,
  only the check that it read something is left, and that needs a gitleaks that says how much.
- **Verification.** Tests put a made-up value in two files, under colour, prefix, converter and
  external-diff settings, and check that both files are named by the right path, with the patterns
  and with gitleaks where it's installed. Others hide it in a file marked `-diff`, a UTF-16 file,
  one over git's size limit, a program, one only a converter can read, one after a file the
  converter fails on, one with a replace ref, and one saved as UTF-16 in one commit and plain text
  in the next. Others check a park and a first push under several settings at once, and use a
  stand-in for a gitleaks that reads nothing, logs an error, or fails. An independent review went
  over it twice before release, and found most of these cases. The quicker patterns gave the same
  places as 0.3.1's on 40,000 made-up lines.

### 0.3.2: a value the session made up isn't searched for

- **Problem.** When the scan stopped on a value the session had made up, the skill gave it a
  `grep` for that value, to confirm the line named was its own. That puts a secret-shaped value in
  a command, and a session wrong about where the value came from would put a real secret in the
  conversation. An outside audit of the skill found it.
- **Options.** (a) Keep it, since the value is meant to be made up. (b) Search for something else
  on the line, which can print the line. (c) Drop the search, and go by what the session knows it
  wrote.
- **Decision.** (c). It carries on only if it added every line named and made up what's on it.
  A key a command generated counts as real, and so does a line in a file somebody else has also
  changed since the last commit. `--no-scan` has the same test.
- **Cost.** The user is asked about a few more false alarms.
- **Limits.** It's an instruction, like the rule it narrows.

### 0.3.1: each gitleaks finding is named at its own place

- **Problem.** The helper printed a finding when it reached the rule's name in gitleaks' report.
  gitleaks used to write that near the end of each finding, and now writes it first (seen in
  8.30.1), so each finding came out with the place of the one before. The first had no place, and
  the last file was never named. The commit still stopped, but whoever went by the places named
  could clear them all and miss a real secret in the file left out. The test passed because two
  rules matched its one line.
- **Options.** (a) Read the fields in the new order. (b) Read them in any order, and print a
  finding when the next one starts. (c) Use a JSON tool, which would be one more thing to install.
- **Decision.** (b). A finding that lacks a field is still listed, with the gap shown. One from a
  commit names the commit too, because a later commit may have taken the value out of the file
  while the push still carries it.
- **Verification.** Tests read canned reports in both orders, with one finding and with three, and
  with a missing file name. With gitleaks installed, a test puts tokens in three files and checks
  that all three places are named and no others, and another that a value a later commit took out
  is named with its commit.

### 0.3.1: a park is scanned for secrets before it pushes

- **Problem.** Landing scanned what the branch adds, but `park` pushed it unscanned, though the
  README said everything was scanned before a push. A secret committed without `check`, on a
  branch whose before-landing check failed, went to the remote by being parked. A repo set to
  park only was never scanned before a push.
- **Options.** (a) Say in the README that a park isn't scanned. (b) Scan a park the way a landing
  is scanned.
- **Decision.** (b), over what the push would add beyond both the branch's own copy on `origin` and
  the default branch. Lines the branch took from the default branch, when it left it or in a
  sync, are on `origin` already, so they don't stop a park. `--no-scan` skips it, as it does for
  a landing.
- **Verification.** Tests: a park with a secret-shaped value stops with nothing pushed and the
  worktree kept, in an ordinary repo and a park-only one; `--no-scan` parks it; a second park
  scans only what's new. A fixture the default branch has dropped, or one a sync brought in,
  doesn't stop a park, and a value the branch adds itself after a sync still does. Those run with
  the built-in patterns, and with gitleaks where it's installed.

### 0.3.1: a close doesn't open a file the secret scan names

- **Problem.** The scans print a place and a kind, never the value, so that a secret stays out of
  the session. The skill and the helper's messages then told the session to open each line and
  look, to tell a real secret from a test fixture. Opening it puts the value in the conversation
  and its transcript, which is what the scans avoid. An outside audit of the skill found it.
- **Options.** (a) Leave it, since a real secret is rare. (b) Print the line with the value
  masked. A mask that misses part of a value leaks it, which the first version of the scan did.
  (c) Decide without opening the line, and leave what can't be decided to the user.
- **Decision.** (c). A value the session made up itself isn't a secret. Any other match counts as
  one until the user has looked: before a commit, the file is left out and listed by place;
  before a push, nothing is pushed. `--no-scan` is for values the session made up, or the user's
  word in the conversation. The rule covers the whole file, because a private key is named by its
  first line and carries on below it.
- **Cost.** `finish`, `land` and `park` refuse a worktree with uncommitted changes, so one file
  left out keeps the whole branch on this machine until the user has looked, false alarms
  included. Their refusal now says not to commit or delete a file the check named.
- **Limits.** It's an instruction, like the rest of the skill. Nothing stops a session opening
  the file for another reason, or being wrong about which values it made up.
- **Verification.** Tests check that the messages at a commit and before a push say not to open
  the files and don't say to look at them, and that all three commands refuse with a flagged file
  left out and say not to commit it. An independent review found that refusal, the unscanned park
  and the private key case before release.

### 0.3.0: with doxblock, a finding keeps the branch local

- **Problem.** A close that parks whatever can't land would push a branch carrying personal or
  private material, and a push to a public repo publishes it. doxblock's own hook refuses that
  push, but only after the close has merged locally or decided to park, and with a message the
  close doesn't expect.
- **Options.** (a) Leave it to doxblock's hook. (b) Park as usual and rely on the hook refusing
  the park's push. (c) Run doxblock's scan before pushing anything, and on a finding stop with the
  branch local and unpushed, listed under "Needs you".
- **Decision.** (c), optional on both sides: it runs only when doxblock is set up, only for a
  repo doxblock calls public, and `doxblock: off` turns it off. The places it prints, never the
  matched text, go into the report. `--no-scan` stays the secret scan's switch alone, because a
  doxblock finding isn't a false alarm the close can judge.
- **Verification.** Tests against a stand-in for doxblock's script: a finding stops `finish` with
  nothing on origin and the worktree kept, `--no-scan` doesn't skip it, `park` is stopped too, a
  clean scan lands, a private repo isn't scanned, "can't tell" stops with nothing pushed, and
  `doxblock: off` and a machine without doxblock land as before.

### 0.2.0: a close writes down what it learned, and hands off on the noticeboard

- **Problem.** Lessons and ideas from a session lived only in a conversation about to be cleared,
  and a branch parked on one machine was invisible to a session starting on another, or in
  another tool, until someone ran `status` there.
- **Options.** (a) Put them in the report only. (b) Write lessons into the repo's own docs, which
  the next session reads, ideas into a file outside the repo, and the handoff onto the
  noticeboard when it's installed.
- **Decision.** (b). Ideas are one line each, checked for secret-shaped values before they're
  written, and appended to a file the user names (by default beside the settings file; a relative
  path is read from that folder, never from wherever the session is). The noticeboard post is the
  one thing a close sends outside the repo's remote, a file in the folder the user set up for
  that, with nothing secret in it. It asks for a reply so the next session's start announces it,
  and the closing session doesn't wait for one.
- **Verification.** Tests write ideas by default and to a named file, keep a file's last line
  whole when it has no final newline, read a relative path from the settings folder, flatten
  multi-line text, accept text after `--`, and refuse a secret, naming the kind and none of the
  value. Hook tests check the waiting count. An independent review before release found seven
  faults in this part, each reproduced and now fixed.

### 0.2.0: the secret scan reads each hunk by its own line counts

- **Problem.** The same review found that an added line starting `++ ` reads `+++ ` in a diff, so
  the scan took it for the next file's header. The line went unscanned, and a hit on the line
  after it printed the secret as the file name, breaking the rule that no part of a value is
  shown. `check`, the landing scan and `idea` all shared it.
- **Options.** (a) Take `+++ ` as a header only right after a `--- ` line, though a removed line
  `-- x` reads `--- x` too. (b) Count each hunk's lines from its `@@` header and read everything
  inside it as content.
- **Decision.** (b).
- **Verification.** A test stages `++ deploy key <token>` between two plain lines and checks it's
  reported as `plus.txt:2: [GitHub token]` with no part of the token anywhere in the output.
  Another refuses an idea that starts `++ ` and holds a token.

### 0.1.0: landing is a merge commit, never a rewrite

- **Problem.** Landing has to put a branch's work on the default branch while other sessions may
  be landing too, without losing anyone's commits.
- **Options.** (a) Rebase the branch and fast-forward. (b) Squash on the remote, through a pull
  request, for every repo. (c) Build a merge commit of the branch on top of the remote's default
  branch and push it without force.
- **Decision.** (c) by default, with (b) as a per-repo setting. A rejected push means the remote
  moved: fetch, merge again, retry. Nothing pushed is ever rewritten.
- **Verification.** Tests land while another clone pushes to the default branch, with and without
  a conflict, and check both sides' commits end up on it.

### 0.1.0: the guard is opt-in

- **Problem.** The guard stops parallel sessions sharing one folder, but it would block every
  edit for someone who runs one session in a plain clone.
- **Options.** (a) On by default. (b) Off by default; setup turns it on for people who run several
  sessions at once.
- **Decision.** (b). A single session works in the clone's own folder on a branch, and the close
  handles that folder too.
- **Verification.** Hook tests check that the guard allows everything with it off, without a
  `repos` setting, and without a settings file, and refuses tracked files with it on.

### 0.1.0: the hooks read Claude Code's input without jq or Python

- **Problem.** A hook needs the edited file's path from JSON input, and neither jq nor Python is
  on every machine Claude Code runs on.
- **Options.** (a) Require jq or Python. (b) Read the one string field with grep, sed and awk,
  and fail open on anything unexpected.
- **Decision.** (b). JSON escapes quotes inside strings, so a `file_path` key inside the content
  of a Write can't be taken for the real one.
- **Verification.** A test puts a `"file_path"` pointing into a guarded folder inside the content
  of a Write aimed at a worktree, and checks the hook allows it. Others feed Windows paths,
  relative paths, a path with a space and an apostrophe, and input that isn't JSON.

### 0.1.0: the secret scans print a location, never any of the line

- **Problem.** A scan that prints what it found puts the secret in the terminal and in the
  session's transcript. A first version cut the first match to six characters, and a review
  before release showed that a line with two secrets printed the second whole, and that a short
  password showed most of itself.
- **Options.** (a) Cut each match on the line. (b) Print `file:line: [kind]` and nothing of the
  line. gitleaks' own output prints the line with the value redacted, and its default output
  gives no location at all.
- **Decision.** (b), for the built-in patterns and for gitleaks, whose JSON report is read for the
  file, line and rule only.
- **Verification.** Tests stage fifteen made-up secrets, including two on one line, and check that
  no part of any value appears and that each line number is right; twelve lookalikes (environment
  reads, templates, file names, labels, URLs, calls) pass. With gitleaks installed, a test checks
  its findings come out the same way.

### 0.1.0: only session branches land, park or get deleted

- **Problem.** A review before release found that `finish` landed and then deleted whatever branch
  a folder was on: a clone on `develop` put all of develop on main and deleted develop locally and
  on the remote.
- **Options.** (a) Refuse the default branch only. (b) Act only on branches the session branch
  globs match, with an option for the rest that lands and never deletes.
- **Decision.** (b). The default globs come from the branch pattern with any prefix, so another
  machine's session branches count too.
- **Verification.** Tests check that `finish`, `land` and `park` refuse `develop` in a worktree and
  in a clone's own folder, and that `--any-branch` lands it and keeps the branch here and on the
  remote.

### 0.1.0: a stale origin/HEAD stops everything

- **Problem.** When a remote renames its default branch, `origin/HEAD` can go on naming the old
  one. The review showed the helper then reported a landing that only pushed a stray branch, and in
  a clone's own folder deleted the local `main`.
- **Options.** (a) Guess the default branch another way. (b) Stop, and give the one command that
  fixes it.
- **Decision.** (b), and a first push to a new remote now also needs the remote to have no
  branches at all.
- **Verification.** A test renames a remote's default branch and leaves `origin/HEAD` stale:
  `finish`, `start` and `status` stop with the fix, nothing is pushed, and after the fix `finish`
  lands on the new branch.

### 0.1.0: ignored files hold up a worktree's removal

- **Problem.** `git worktree remove` deletes ignored files without a word, and a session's worktree
  is where local notes and outputs sit.
- **Options.** (a) Keep every parked worktree. (b) List ignored files that aren't caches or build
  output, stop, and take an option to go ahead.
- **Decision.** (b). Caches and build output (dependency folders, virtual environments, test and
  type-checker caches, `dist`, `build`) don't hold anything up.
- **Verification.** Tests check that a note file stops `finish` and `park` before anything lands,
  that `node_modules` alone doesn't, and that `--discard-ignored` goes ahead.
