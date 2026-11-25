# Repository work

Work on a branch, never directly on the default branch. Run `bash tests/run-all.sh` before every
commit, and `claude plugin validate --strict .` when the manifests, hooks or the skill change.

Everything outside `docs/internal` must be fit to publish at every commit: no personal names,
paths, machines or private repository names. `tests/public-scan.sh` checks it on every run.
Public files never link into `docs/internal`.

Use synthetic fixtures only: the tests build throwaway repos in a temporary folder, and assemble
any secret-shaped value at run time. Don't change user settings, rewrite published history, or
publish a release; publication is separately gated, and `docs/internal` holds the release record.

Keep the scripts working on bash 3.2: no negative array indexes, no `${var,,}` or `${var^^}`, no
`mapfile`, no associative arrays, arrays declared with `local -a name; name=(...)`, and an empty
array expanded as `${a[@]+"${a[@]}"}`. Pass git a canonical path (`canon`): Git Bash doesn't
convert a `/c/...` path that holds an apostrophe. awk regexes use no `{n,m}`.

Cloud sessions work only on their assigned branch and end with a commit note: Branch, State,
Checks, Next.
