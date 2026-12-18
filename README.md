# team-brain

A shared, git-backed memory for a team's AI coding sessions. Every agent session
in your repos — Claude Code, Codex or Gemini CLI — starts with what the team already knows — recent work,
open incidents, known traps — and ends by writing down what it learned. A nightly
compiler turns those notes into reviewed cards through pull requests. It is plain
Markdown in a private repo you own; hooks and CI enforce the habits so nobody has
to remember them.

Built and run in production at Poilabs.

## Use this template — do not fork

Click **Use this template → Create a new repository** and make the new repo
**private**. Do not fork: GitHub keeps a fork of a public repo public, and your
brain will fill up with your team's systems, customers and incidents.

## Quickstart

On each team member's machine, in a clone of your new private repo:

```bash
bash install.sh --name Atlas --org "Acme"    # skeleton, Claude Code hooks, pre-push scan
bash install.sh doctor                       # every line should say OK
```

On Windows, from PowerShell (it checks for Git Bash and Python 3, then runs the same installer):

```powershell
powershell -ExecutionPolicy Bypass -File install.ps1 -Name Atlas -Org "Acme"
```

Commit what `init` created, push, and open an agent session in the brain
repo: ask "who are you?". Then pick **one** machine to run the nightly compiler —
see [docs/kit/runner.md](docs/kit/runner.md).

## Using Codex (GPT models) or Gemini CLI

The brain works the same with **Codex** (OpenAI's coding agent, GPT models) and
**Gemini CLI** (Google, Gemini models) as with Claude Code. Each member picks the
CLIs they use. A team can mix them: everyone reads and writes the same brain.

**1. Install the CLI and sign in once.**

```bash
npm install -g @openai/codex          # Codex → then run: codex
npm install -g @google/gemini-cli     # Gemini CLI → then run: gemini
```

**2. Wire the brain's hooks into it**, in your clone of the brain:

```bash
bash install.sh hooks --agent codex            # Codex only
bash install.sh hooks --agent gemini           # Gemini CLI only
bash install.sh hooks --agent claude,codex,gemini   # all three
```

On a new machine, add `--agent` to the first install instead:
`bash install.sh --name Atlas --org "Acme" --agent codex`. On Windows:
`install.ps1 -Name Atlas -Org "Acme" -Agent codex,gemini`.

The installer writes the hooks to each CLI's own config file
(`~/.codex/hooks.json`, `~/.gemini/settings.json`) and keeps everything else in
it. It also adds `AGENTS.md` and `GEMINI.md` to the brain root, with the session
rules for these CLIs; commit them. The choice is saved on your machine, so
`bash install.sh update` wires the same CLIs again.

**3. Approve once in the CLI.**

- **Codex:** open `codex` in the brain repo, run `/hooks`, and trust the two
  team-brain hooks. Codex does not run a new hook before you trust it.
- **Gemini CLI:** open `gemini` in the brain repo and trust the folder when it
  asks. Do the same in each project folder listed in `hooks/brain-dirs.txt`.

**4. Check it.** Run `bash install.sh doctor`: the `codex` / `gemini` lines and
`codex hooks.json` / `gemini settings.json` should say OK. Then open a session
in the brain repo and ask "who are you?". The answer comes from the brain.

**Nightly compiler on Codex or Gemini (optional).** The compiler uses Claude by
default. To run it with another CLI, set this in `brain.conf`, commit it, and
sign in to that CLI on the runner machine:

```
COMPILER_AGENT=codex     # or gemini
SUMMARY_MODEL=           # optional: a cheaper model for the summary step
```

Then run `bash install.sh doctor --runner` on the runner. The compiler runs on
macOS or Linux only, for every CLI.

Details, Windows notes and limits: [Agent CLIs](docs/kit/agents.md).

## Updating

```bash
bash install.sh update      # latest release; --version vX.Y.Z to pin one
```

`update` replaces only the kit's own files (listed in `kit.manifest`), shows what
it will change and asks before writing. Your cards, dailies, `locked/`,
`brain.conf` and this README are never touched. It does not commit: review the
diff and commit it yourself.

## Documentation

- [Getting started](docs/kit/getting-started.md) — set up the brain for a team
- [Daily flow](docs/kit/daily-flow.md) — what happens in a session, at night, in a PR
- [Runner](docs/kit/runner.md) — the nightly compiler machine
- [Agent CLIs](docs/kit/agents.md) — Claude Code, Codex and Gemini CLI
- [Content contracts](docs/kit/contracts.md) — the formats the kit reads
- [Reference](docs/kit/reference.md) — every file, hook and rule in the kit

Problems: run `bash install.sh doctor` and include its output in the issue.

## License

MIT — see [LICENSE](LICENSE). Contributions: [CONTRIBUTING.md](CONTRIBUTING.md).
