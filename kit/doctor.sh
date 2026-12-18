#!/usr/bin/env bash
# Why does this brain not work on this machine? One line per check:
#   OK   <check>[ — detail]      FAIL <check> — <how to fix>      SKIP <check> — <why>
# Exit 0 when nothing FAILs. Run it as `bash install.sh doctor [--runner]`;
# paste its output into any issue you open.
#
#   --runner   also check what the nightly compiler needs on this machine:
#              gh login, a GitHub remote, a logged-in agent CLI (COMPILER_AGENT),
#              the schedule.
# The agent CLIs checked are the ones wired on this machine (brain_agents in
# hooks/common.sh: hooks/agents.local.txt > AGENTS in brain.conf > claude).
# BRAIN_OFFLINE=1 skips the one network check (latest kit version).
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
. "$ROOT/hooks/common.sh"
RUNNER=0
for a in "$@"; do
  case "$a" in --runner) RUNNER=1 ;; *) echo "unknown argument: $a" >&2; exit 2 ;; esac
done

fails=0
ok()   { printf 'OK   %s\n' "$*"; }
bad()  { printf 'FAIL %s — %s\n' "$1" "$2"; fails=$((fails+1)); }
skip() { printf 'SKIP %s — %s\n' "$1" "$2"; }

# --- tools
command -v git >/dev/null 2>&1 && ok git || bad git "install git (Windows: Git for Windows, which also brings Git Bash)"
PY="$(pick_python || true)"
[ -n "$PY" ] && ok "python3 — $("$PY" --version 2>&1)" || bad python3 "install Python 3 (on Windows the Microsoft Store 'python' stub does not count)"
AGENTS_HERE="$(brain_agents)"
for a in $AGENTS_HERE; do
  case "$a" in
    claude) hint="install Claude Code (the 'claude' CLI) and make sure it is on PATH" ;;
    codex)  hint="install Codex (npm i -g @openai/codex) and make sure 'codex' is on PATH" ;;
    gemini) hint="install Gemini CLI (npm i -g @google/gemini-cli) and make sure 'gemini' is on PATH" ;;
    *) bad "agent $a" "unknown agent in AGENTS / hooks/agents.local.txt — use claude, codex or gemini"; continue ;;
  esac
  command -v "$a" >/dev/null 2>&1 && ok "$a" || bad "$a" "$hint"
done

# --- this brain's configuration
name="$(conf NAME '')"
if [ -f "$BRAIN/brain.conf" ] && [ -n "$name" ]; then ok "brain.conf — $name"
else bad brain.conf "run 'bash install.sh init' (brain.conf missing or NAME empty)"; fi

kit_contract="$(tr -d '[:space:]' < "$ROOT/kit/CONTRACT" 2>/dev/null)"
have="$(conf CONTRACT_VERSION '')"
if [ -z "$have" ]; then
  bad contract "brain.conf has no CONTRACT_VERSION — add 'CONTRACT_VERSION=$kit_contract' (docs/kit/contracts.md)"
elif [ "$have" = "$kit_contract" ]; then ok "contract — v$have"
elif [ "$have" -lt "$kit_contract" ] 2>/dev/null; then
  bad contract "your content follows contract v$have, the kit expects v$kit_contract: apply the steps in CHANGELOG.md, then set CONTRACT_VERSION=$kit_contract"
else
  bad contract "your content follows contract v$have, newer than this kit (v$kit_contract): run 'bash install.sh update'"
fi

# --- hook registration, per agent CLI
for a in $AGENTS_HERE; do
  case "$a" in
    claude) label=settings.json;        settings="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json" ;;
    codex)  label="codex hooks.json";    settings="${CODEX_HOME:-$HOME/.codex}/hooks.json" ;;
    gemini) label="gemini settings.json"; settings="${GEMINI_CLI_HOME:-$HOME}/.gemini/settings.json" ;;
    *) continue ;;
  esac
if [ -z "$PY" ]; then skip "$label" "needs Python 3"
elif [ ! -f "$settings" ]; then
  if [ "$a" = claude ]; then bad "$label" "$settings does not exist — run 'bash install.sh hooks'"
  else bad "$label" "$settings does not exist — run 'bash install.sh hooks --agent $a'"; fi
else
  why="$("$PY" - "$settings" "$BRAIN" "$a" <<'PY'
import json, os, sys
path, brain, agent = sys.argv[1], sys.argv[2], sys.argv[3]
fix = "bash install.sh hooks" + ("" if agent == "claude" else f" --agent {agent}")
try:
    d = json.load(open(path, encoding="utf-8"))
except ValueError as e:
    print(f"{path} is not valid JSON ({e}) — fix it, then run '{fix}'"); sys.exit(0)
end_event = "AfterAgent" if agent == "gemini" else "Stop"
for event, script in (("SessionStart", "session-start.sh"), (end_event, "session-end.sh")):
    target = f"{brain}/hooks/{script}"
    cmds = [h.get("command") or "" for e in d.get("hooks", {}).get(event, []) for h in e.get("hooks", [])]
    if not any(target in c for c in cmds):
        print(f"no {event} hook for this brain ({target}) — run '{fix}'"); sys.exit(0)
    if not os.path.isfile(target):
        print(f"{target} is missing — run 'bash install.sh update' or restore it from git"); sys.exit(0)
PY
)"; prc=$?
  # fail closed: a crashed check is a FAIL, never an empty (= OK) answer
  if [ "$prc" -ne 0 ]; then bad "$label" "could not check $settings (python exited $prc)"
  elif [ -z "$why" ]; then ok "$label"
  else bad "$label" "$why"; fi
fi
done

[ "$(git -C "$BRAIN" config core.hooksPath 2>/dev/null)" = "hooks" ] && ok pre-push \
  || bad pre-push "the pre-push secret scan is not wired — run 'bash install.sh hooks'"

budget="$(conf START_BUDGET 8000)"
out="$(cd "$BRAIN" && BRAIN_OFFLINE=1 bash hooks/session-start.sh </dev/null 2>&1)"
size="$(printf '%s' "$out" | LC_ALL=C wc -c | tr -d ' ')"
case "$out" in
  "=== $name — "*)
    if [ "$size" -le "$budget" ]; then ok "session-start — $size/$budget bytes"
    else bad session-start "printed $size bytes, over START_BUDGET=$budget"; fi ;;
  *) bad session-start "did not print the brain's header; first line: $(printf '%s' "$out" | head -1)" ;;
esac

# --- kit version (the only network check)
installed="$(tr -d '[:space:]' < "$BRAIN/.brain-kit/version" 2>/dev/null)"
if [ "${BRAIN_OFFLINE:-0}" = "1" ]; then skip "kit version" "offline (BRAIN_OFFLINE=1)"
elif [ -z "$installed" ]; then
  if [ -f "$BRAIN/kit.manifest" ]; then bad "kit version" "no .brain-kit/version — run 'bash install.sh init'"
  else skip "kit version" "development checkout (no kit.manifest)"; fi
else
  upstream="${KIT_UPSTREAM:-$(head -1 "$BRAIN/kit/UPSTREAM" 2>/dev/null)}"
  latest="$(GIT_TERMINAL_PROMPT=0 git -c http.lowSpeedLimit=1 -c http.lowSpeedTime=10 ls-remote --tags --refs "$upstream" 'v*' 2>/dev/null \
    | sed -n 's|.*refs/tags/\(v[0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)$|\1|p' | sort -t. -k1.2,1n -k2,2n -k3,3n | tail -1)"
  if [ -z "$latest" ]; then skip "kit version" "v$installed installed; upstream unreachable ($upstream)"
  elif [ "$latest" = "v$installed" ]; then ok "kit version — v$installed (latest)"
  else ok "kit version — v$installed installed, $latest available: bash install.sh update"; fi
fi

# --- runner: what the nightly compiler needs
host_os="${RUNNER_OS:-$(uname -s | tr '[:upper:]' '[:lower:]')}"
case "$host_os" in
  mingw*|msys*|cygwin*)
    if [ "$RUNNER" -eq 1 ]; then
      bad runner "Windows is not a runner platform in this version — run the nightly compiler on a macOS or Linux machine (docs/kit/runner.md)"
      RUNNER=0
    fi ;;
esac
if [ "$RUNNER" -eq 1 ]; then
  if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then ok gh
  else bad gh "install the GitHub CLI and run 'gh auth login' (the compiler opens and merges PRs)"; fi
  url="$(git -C "$BRAIN" remote get-url origin 2>/dev/null)"
  [ -n "$url" ] && ok "remote — $url" || bad remote "the brain has no 'origin' remote — push it to a private GitHub repo"
  # The compiler's agent (COMPILER_AGENT, default claude) must answer a one-line
  # prompt without a login screen — cron and launchd have no terminal to show one on.
  cagent="$(conf COMPILER_AGENT claude)"
  if [ "$cagent" = claude ]; then   # unchanged from before multi-agent support
  if [ -z "$PY" ] || ! command -v claude >/dev/null 2>&1; then
    bad "claude login" "needs python3 and claude (see above)"
  elif BRAIN_HOOKS_OFF=1 "$PY" - <<'PY'
import os, subprocess, sys
env = dict(os.environ); env.pop("ANTHROPIC_API_KEY", None)   # the run uses the subscription
try:
    r = subprocess.run(["claude", "-p", "reply with OK"], capture_output=True, text=True, timeout=60, env=env)
except (OSError, subprocess.TimeoutExpired):
    sys.exit(1)
sys.exit(0 if r.returncode == 0 and "OK" in r.stdout else 1)
PY
  then ok "claude login"
  else bad "claude login" "'claude -p' did not answer — run 'claude' once on this machine and log in"; fi
  elif [ ! -f "$ROOT/compiler/agent.sh" ]; then
    skip "$cagent login" "compiler/agent.sh not installed"
  elif [ -z "$PY" ] || ! command -v "$cagent" >/dev/null 2>&1; then
    bad "$cagent login" "needs python3 and the '$cagent' CLI (COMPILER_AGENT in brain.conf)"
  elif BRAIN_HOOKS_OFF=1 "$PY" - "$ROOT" "$cagent" <<'PY'
import subprocess, sys
root, agent = sys.argv[1], sys.argv[2]
script = '. "$1/hooks/common.sh"; . "$1/compiler/agent.sh"; BRAIN_AGENT="$2" agent_run text "reply with OK"'
try:
    r = subprocess.run(["bash", "-c", script, "doctor", root, agent], capture_output=True, text=True, timeout=120)
except (OSError, subprocess.TimeoutExpired):
    sys.exit(1)
sys.exit(0 if r.returncode == 0 and "OK" in r.stdout else 1)
PY
  then ok "$cagent login"
  else bad "$cagent login" "the '$cagent' CLI did not answer — run '$cagent' once on this machine and log in"; fi
  if [ -f "$ROOT/kit/runner.sh" ]; then
    if bash "$ROOT/kit/runner.sh" --status >/dev/null 2>&1; then ok schedule
    else bad schedule "the nightly run is not scheduled — run 'bash install.sh runner'"; fi
  else
    skip schedule "kit/runner.sh not installed"
  fi
fi

exit $(( fails > 0 ))
