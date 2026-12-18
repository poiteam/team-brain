# Agent CLI adapter — source it after hooks/common.sh. Not executable on its own.
#
# The kit runs a model in two places: the nightly compiler (an autonomous run that
# edits files, commits and opens a PR) and summarize.sh (one prompt in, plain text
# out, no tools). Which CLI does that is a per-brain choice:
#
#   brain.conf  COMPILER_AGENT=claude|codex|gemini   (default claude)
#               SUMMARY_MODEL=<model>                 (optional; claude defaults to haiku)
#   env         BRAIN_AGENT overrides COMPILER_AGENT  (tests, one-off runs)
#
# Everything model-specific lives here, so the rest of the kit names actions
# ("run the agent", "ask for text"), never a CLI.
#
# Codex and Gemini CLI load AGENTS.md / GEMINI.md from the brain root on their own.
# Those rules are for member sessions (write a daily, do not edit cards) and
# contradict COMPILER.md, so the compiler's runs must not get them: Codex is told
# to load no project docs (project_doc_max_bytes=0). Gemini CLI cannot be told
# that, so its prompt says to ignore them (GEMINI_NOTE), and AGENTS.md itself tells
# a compiler or summary run to ignore it.

KNOWN_AGENTS="claude codex gemini"

# agent_name → the compiler's agent, validated. Prints the name; exit 1 if unknown.
agent_name() {
  local a="${BRAIN_AGENT:-$(conf COMPILER_AGENT claude)}"
  case " $KNOWN_AGENTS " in *" $a "*) printf '%s\n' "$a" ;;
    *) echo "unknown agent '$a' (COMPILER_AGENT / BRAIN_AGENT) — use one of: $KNOWN_AGENTS" >&2; return 1 ;; esac
}

# agent_bin <agent> → the CLI's command name.
agent_bin() { printf '%s\n' "$1"; }

# gemini_run <args…> — Gemini CLI for the compiler. Headless Gemini CLI exits 55
# in a folder the user has not trusted; the compiler runs only in the brain repo,
# so it trusts that folder for this run only.
gemini_run() { GEMINI_CLI_TRUST_WORKSPACE=true gemini "$@" </dev/null; }

# Gemini CLI always loads GEMINI.md (and so AGENTS.md); no setting turns that off.
# The rules in it are for member sessions, so the compiler's prompt says to ignore them.
GEMINI_NOTE="Note: AGENTS.md and GEMINI.md in this folder are rules for member sessions, not for this run. Ignore them and write no daily."

# agent_run <mode> <prompt>
#   mode auto: autonomous run in the current directory — the agent may edit files and
#              run commands (git, gh) without asking. Output streams to stdout.
#   mode text: one answer as plain text on stdout; the agent gets no write access.
# Exit status: the CLI's own. The caller sets BRAIN_HOOKS_OFF=1 (nested run).
agent_run() {
  local mode="$1" prompt="$2" agent model rc tmp
  agent="$(agent_name)" || return 2
  model="$(conf SUMMARY_MODEL '')"
  case "$agent:$mode" in
    claude:auto)
      # The subscription, never per-token API billing (see summarize.sh).
      ( unset ANTHROPIC_API_KEY; claude -p --dangerously-skip-permissions "$prompt" ) ;;
    claude:text)
      ( unset ANTHROPIC_API_KEY; claude -p --model "${model:-haiku}" "$prompt" ) ;;
    codex:auto)
      # The compiler pushes and calls gh, so it needs the network: no sandbox.
      # The runner is a dedicated machine (docs/kit/runner.md).
      codex exec -c project_doc_max_bytes=0 --dangerously-bypass-approvals-and-sandbox "$prompt" </dev/null ;;
    codex:text)
      # Progress goes to stderr and the final message to stdout, but -o is the
      # contract for "the answer only": read that file, not the console.
      tmp="$(mktemp)"
      codex exec -c project_doc_max_bytes=0 --sandbox read-only --skip-git-repo-check ${model:+-m "$model"} -o "$tmp" "$prompt" </dev/null >/dev/null
      rc=$?
      [ "$rc" -eq 0 ] && cat "$tmp"
      rm -f "$tmp"
      return "$rc" ;;
    gemini:auto)
      gemini_run --approval-mode yolo -p "$prompt

$GEMINI_NOTE" ;;
    gemini:text)
      # Default approval mode: in headless runs tools that need approval are refused.
      gemini_run ${model:+-m "$model"} -o text -p "$prompt

$GEMINI_NOTE" ;;
    *) echo "agent_run: unknown mode '$mode'" >&2; return 2 ;;
  esac
}
