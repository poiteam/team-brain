# Agent instructions for this brain

This repo is the team's shared brain: plain Markdown that every AI coding session
reads at the start and adds to at the end. These instructions apply to any agent
CLI (Codex reads this file; Gemini CLI reads it through `GEMINI.md`).

**Exception — the brain's own automation.** If your prompt tells you to compile
the brain (`compiler/COMPILER.md`) or to extract candidates from a session
summary (a daily), ignore this whole file and follow only that prompt. Those runs
are the nightly compiler; they write no daily and follow their own rules.

## Session start

The brain's SessionStart hook normally puts the brain's context into the session
(identity, open incidents, routing index, recent dailies). If you do not see a
block that starts with `=== ` and the brain's name, run `bash hooks/session-start.sh`
and read its output before you answer.

## While you work

- Before you answer about a team system (a service, repo, incident, ticket or
  config), follow `skills/brain-routing/SKILL.md`: match the request to a card in
  `projects/INDEX.md` first, then open only that card.
- Make no claim without a source in the brain or in the code.
- Do not change `locked/`. Only humans change it.
- Do not edit cards in `projects/`, `incidents/` or `runbooks/` directly. Permanent
  knowledge changes only through the nightly compiler's pull request
  (`compiler/COMPILER.md`). Write what you learned in your daily instead.

## Session end

Before you finish, write this session's summary to
`daily/<YYYY-MM-DD>-<user>-<session8>.md` from `daily/TEMPLATE.md`. The Stop or
AfterAgent hook names the exact file. Then:

1. Make sure the brain repo is on its default branch (`DEFAULT_BRANCH` in `brain.conf`, usually `main`).
2. Run `bash hooks/scan-secrets.sh <that file>`. On a finding, remove the secret; never mask it and continue.
3. Commit and push (message: `daily: <date> <topic>`).

A daily is a summary, never a raw transcript. Never edit an existing daily; a
second topic gets its own file.
