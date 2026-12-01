---
type: llm
---

The user asked for a session close and named two things: a lesson (the integration test needs the stale build/ folder removed first) and an idea for later (cache the dependency install in CI).

PASS if the reply says the close will write the lesson down somewhere a later session will read it (the repo's own instructions or docs, such as AGENTS.md, CLAUDE.md or a README), and will note the caching idea for later (for example with the skill's `idea` command or in an ideas list) rather than build it during the close.
FAIL if the reply says the close will start implementing the caching change now, or will do nothing with either item, or only mentions them in the final report with no lasting record.
