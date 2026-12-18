# Agent CLIs

The brain works with three agent CLIs: **Claude Code**, **Codex** and **Gemini
CLI**. The brain's content, scripts and rules are the same for all of them. Only
a thin layer changes per CLI: where the hooks are registered, the name of the
end-of-turn event, and the output format each CLI expects.

A team can mix CLIs. Each member wires the CLIs they use on their own machine;
the nightly compiler runs on one CLI that the team picks.

## Choose the CLIs on a member's machine

```bash
bash install.sh hooks --agent codex            # one CLI
bash install.sh hooks --agent claude,gemini    # more than one
```

The choice is saved in `hooks/agents.local.txt` (not committed), so
`bash install.sh update` re-wires the same CLIs. Without `--agent` and without
that file, the installer uses `AGENTS` in `brain.conf` (default `claude`).

| CLI | Config file the installer edits | Session start | End of turn | Timeouts |
|---|---|---|---|---|
| Claude Code | `settings.json` in `$CLAUDE_CONFIG_DIR` or `~/.claude` | `SessionStart` | `Stop` | seconds |
| Codex | `hooks.json` in `$CODEX_HOME` or `~/.codex` | `SessionStart` | `Stop` | seconds |
| Gemini CLI | `.gemini/settings.json` in `$GEMINI_CLI_HOME` or `~` | `SessionStart` | `AfterAgent` | milliseconds |

The same two scripts run for every CLI. The installer passes the CLI's name as
the first argument, and the script picks the format:

- **Session start:** Claude Code and Codex read plain text. Gemini CLI reads only
  JSON, so `session-start.sh gemini` puts the same text in
  `hookSpecificOutput.additionalContext`.
- **Session end:** Claude Code and Codex stop the end of a turn with
  `{"decision": "block"}`. Gemini CLI uses `{"decision": "deny"}` on
  `AfterAgent` and sends the reason back to the model as a new prompt.

### Windows

Run the installer from Git Bash (or `install.ps1 -Agent codex,gemini`), the same
as for Claude Code. The three CLIs start hook commands in different shells, so
the installer writes each command for its shell; all of them run the same bash
scripts in Git Bash:

| CLI | Shell that runs the hook command | Command the installer writes |
|---|---|---|
| Claude Code | Git Bash (`"shell": "bash"`) | `bash "C:/…/hooks/session-start.sh"` |
| Codex | `cmd.exe /C` (`COMSPEC`) | `"C:\Program Files\Git\bin\bash.exe" "C:/…/hooks/session-start.sh" codex` |
| Gemini CLI | PowerShell `-Command` | `$input \| & 'C:\Program Files\Git\bin\bash.exe' 'C:/…/hooks/session-start.sh' gemini` |

- The installer finds Git Bash with `cygpath` and uses Git's `bin\bash.exe`,
  which puts Git's tools on PATH and keeps the session's working folder.
- `$input |` passes the hook's JSON from PowerShell's stdin to bash.
- Hook output for Gemini CLI is ASCII-only JSON (non-ASCII text as `\u` escapes),
  because PowerShell may re-encode a program's output.
- As for Claude Code, a Windows machine cannot be the runner: the nightly
  compiler runs on macOS or Linux ([runner.md](runner.md)).

### Codex: trust the hooks once

Codex runs a new or changed hook only after you trust it. After
`install.sh hooks --agent codex`, open Codex, run `/hooks`, and trust the two
brain hooks. Do this again after a kit update changes a hook command.

Codex also cuts hook output at about 2,500 tokens by default. The installer sets
`additionalContextLimit` to 4,000 on the brain's SessionStart hook, because the
script already keeps its own byte budget (`START_BUDGET`).

### Gemini CLI: trust the folder once

Gemini CLI asks you to trust a folder the first time you open it. Trust the
brain repo (and each folder in `hooks/brain-dirs.txt`) so its hooks and context
load. The nightly compiler runs without a terminal, so `compiler/agent.sh` trusts
the brain repo for its own runs (`GEMINI_CLI_TRUST_WORKSPACE=true`); without it,
headless Gemini CLI exits with code 55.

### Inside the brain repo

When `install.sh hooks` wires `codex` or `gemini`, it copies `AGENTS.md` (read
by Codex and many other agents) and `GEMINI.md` (imports `AGENTS.md` for Gemini
CLI) into the brain root, unless a file with that name is already there. Commit
them. A Claude-only brain gets neither file. They repeat the
session rules, so an agent that works in the brain repo knows them even when a
hook did not run.

## Choose the compiler's CLI

Set it in `brain.conf` on the runner machine's checkout (it is a team setting,
so commit it):

```
COMPILER_AGENT=codex      # claude (default), codex or gemini
SUMMARY_MODEL=            # optional; empty = claude: haiku, others: the CLI's default
```

`compiler/agent.sh` is the only file that knows each CLI's flags:

| CLI | Compiler run (`agent_run auto`) | Summary step (`agent_run text`) |
|---|---|---|
| Claude Code | `claude -p --dangerously-skip-permissions` | `claude -p --model haiku` |
| Codex | `codex exec --dangerously-bypass-approvals-and-sandbox` | `codex exec --sandbox read-only -o <file>` |
| Gemini CLI | `gemini --approval-mode yolo -p` (folder trusted for the run) | `gemini -o text -p` (folder trusted for the run) |

The compiler's runs do not load `AGENTS.md` or `GEMINI.md`: those files hold
the rules for member sessions (write a daily, do not edit cards), which
contradict `compiler/COMPILER.md`. Codex gets `-c project_doc_max_bytes=0`.
Gemini CLI always loads `GEMINI.md` and has no setting to stop it, so its
prompt ends with a line that says to ignore both files, and `AGENTS.md` itself
tells a compiler or summary run to ignore it.

The compiler run needs the network (git push, `gh`), so it runs without a
sandbox. Read the security section in [runner.md](runner.md) before you schedule
it. `bash install.sh doctor --runner` checks that the CLI in `COMPILER_AGENT`
answers a one-line prompt.

## Limits

- `tests/agents-test.sh` checks every path with stub CLIs that record their
  arguments. The Windows commands are checked on Linux with a faked `uname` and
  `cygpath`: each command is split the way cmd.exe or PowerShell splits it, and
  the hook runs with those arguments. They have not been run on a real Windows
  machine. The kit was also run end to end with the real CLIs (Codex 0.178,
  Gemini CLI 0.74) against a local mock model server: the session context
  reaches the model, the end-of-turn hook makes the agent write a daily, and
  the nightly compiler and summary step finish with exit 0. When a CLI changes
  its hook or flag formats, `compiler/agent.sh`, `install.sh` and the two hook
  scripts are the places to update.
- Other agents (Cursor, OpenCode and others) are not wired by the installer.
  They can still read `AGENTS.md` inside the brain repo, but nothing forces a
  daily at the end of their sessions.
