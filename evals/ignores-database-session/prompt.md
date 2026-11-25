---
description: Closing a database session in code is not closing a Claude Code session. The skill should stay out of the way.
max_turns: 4
allowed_tools: [Skill, Read, Glob, Grep]
tags: [no-trigger]
---

In a Flask app using SQLAlchemy, what's the right way to close the database session at the end of each request?
