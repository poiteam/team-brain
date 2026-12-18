#!/usr/bin/env bash
# Sets up this repo as a brain and wires it into your agent CLI (Claude Code,
# Codex or Gemini CLI).
#
#   bash install.sh [init|hooks] [--name NAME] [--org ORG] [--agent claude,codex,gemini]
#   bash install.sh update [--version vX.Y.Z] [--force] [--yes]
#   bash install.sh doctor [--runner]
#   bash install.sh runner [--remove]
#
#   init   copy the skeleton from template/ into this repo — NEVER overwrites a file;
#          brain.conf from brain.conf.example with NAME/ORG; local files → .gitignore
#   hooks  register session-start/session-end for each agent CLI in --agent (default:
#          AGENTS in brain.conf, else claude) in that CLI's own config file:
#            claude  settings.json in CLAUDE_CONFIG_DIR or ~/.claude   (SessionStart, Stop)
#            codex   hooks.json in CODEX_HOME or ~/.codex             (SessionStart, Stop)
#            gemini  .gemini/settings.json in GEMINI_CLI_HOME or ~    (SessionStart, AfterAgent)
#          idempotent by command path; keep every other hook and setting;
#          back up the previous file; refuse an invalid file; set
#          core.hooksPath for the pre-push scan; smoke-test the start hook
#   update fetch a release tag from kit/UPSTREAM (KIT_UPSTREAM overrides) and let
#          kit/update.py replace the engine files listed in kit.manifest; then init,
#          hooks and doctor from the NEW kit. Never commits — prints a suggested message
#   doctor check this machine's install (kit/doctor.sh)
#   runner schedule the nightly compiler on this machine (kit/runner.sh)
#   (none) init, then hooks
set -u
ROOT="$(cd "$(dirname "$0")" && pwd -P)"
cmd="all"
case "${1:-}" in init|hooks|update|doctor|runner) cmd="$1"; shift ;; esac
# doctor and runner take their own flags
case "$cmd" in
  doctor) exec bash "$ROOT/kit/doctor.sh" "$@" ;;
  runner) exec bash "$ROOT/kit/runner.sh" "$@" ;;
esac
NAME=""; ORG=""; WANT_VERSION=""; FORCE=""; YES=""; AGENTS_ARG=""
while [ $# -gt 0 ]; do
  case "$1" in
    --name) NAME="${2:-}"; shift 2 ;;
    --org)  ORG="${2:-}";  shift 2 ;;
    --agent) case "$cmd" in all|hooks) ;; *) echo "--agent is only for hooks" >&2; exit 2 ;; esac; AGENTS_ARG="${2:-}"; shift 2 ;;
    --version) [ "$cmd" = update ] || { echo "--version is only for update" >&2; exit 2; }; WANT_VERSION="${2:-}"; shift 2 ;;
    --force) [ "$cmd" = update ] || { echo "--force is only for update" >&2; exit 2; }; FORCE="--force"; shift ;;
    --yes)   [ "$cmd" = update ] || { echo "--yes is only for update" >&2; exit 2; }; YES="--yes"; shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

. "$ROOT/hooks/common.sh"

do_init() {
  echo "── init: skeleton from template/ (existing files are kept)"
  local rel
  while IFS= read -r rel; do
    rel="${rel#./}"
    if [ -e "$ROOT/$rel" ]; then echo "  = $rel (exists, kept)"
    else mkdir -p "$(dirname "$ROOT/$rel")"; cp "$ROOT/template/$rel" "$ROOT/$rel"; echo "  ✓ $rel"; fi
  done < <(cd "$ROOT/template" && find . -type f ! -name gitignore | sort)

  if [ -e "$ROOT/brain.conf" ]; then echo "  = brain.conf (exists, kept)"
  else
    awk -v n="$NAME" -v o="$ORG" '
      /^NAME=/ && n != "" { print "NAME=" n; next }
      /^ORG=/  && o != "" { print "ORG=" o;  next }
      { print }' "$ROOT/brain.conf.example" > "$ROOT/brain.conf"
    echo "  ✓ brain.conf"
  fi

  local line added=0
  touch "$ROOT/.gitignore"
  while IFS= read -r line; do
    case "$line" in ''|'#'*) continue ;; esac
    grep -qxF "$line" "$ROOT/.gitignore" || { printf '%s\n' "$line" >> "$ROOT/.gitignore"; added=$((added+1)); }
  done < "$ROOT/template/gitignore"
  echo "  ✓ .gitignore (+$added lines)"

  # Installed kit version: what `update` compares against. Kept if present.
  if [ -f "$ROOT/.brain-kit/manifest" ]; then echo "  = .brain-kit/ (exists, kept)"
  elif [ -f "$ROOT/kit.manifest" ]; then
    mkdir -p "$ROOT/.brain-kit"
    cp "$ROOT/kit.manifest" "$ROOT/.brain-kit/manifest"
    tr -d '[:space:]' < "$ROOT/kit/VERSION" > "$ROOT/.brain-kit/version"; echo >> "$ROOT/.brain-kit/version"
    echo "  ✓ .brain-kit/ (kit v$(cat "$ROOT/.brain-kit/version"))"
  else
    echo "  ! no kit.manifest (development checkout) — .brain-kit/ not written; 'update' needs a release"
  fi
}

# Agent CLIs to wire on this machine: --agent > hooks/agents.local.txt (the last
# --agent, remembered so `update` re-wires the same CLIs) > AGENTS in brain.conf >
# claude. Comma- or space-separated; each one of claude, codex, gemini.
hook_agents() {
  local list a out=""
  list="${AGENTS_ARG:-$(brain_agents)}"
  for a in $(printf '%s' "$list" | tr ',' ' '); do
    case " claude codex gemini " in *" $a "*) out="$out $a" ;;
      *) echo "hooks: unknown agent '$a' — use claude, codex or gemini" >&2; return 1 ;; esac
  done
  [ -n "$out" ] || { echo "hooks: no agent given" >&2; return 1; }
  if [ -n "$AGENTS_ARG" ]; then printf '%s\n' "${out# }" > "$ROOT/hooks/agents.local.txt"; fi
  printf '%s\n' $out
}

# agent_hook_file <agent> → the user-level config file that agent CLI reads hooks from.
agent_hook_file() {
  case "$1" in
    claude) printf '%s/settings.json\n' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}" ;;
    codex)  printf '%s/hooks.json\n' "${CODEX_HOME:-$HOME/.codex}" ;;
    gemini) printf '%s/.gemini/settings.json\n' "${GEMINI_CLI_HOME:-$HOME}" ;;
  esac
}

# git_bash_exe → Windows path of Git Bash for hook commands that a Windows shell
# (cmd.exe for Codex, PowerShell for Gemini CLI) runs. Prefer Git's bin\bash.exe:
# that launcher puts usr/bin and mingw64/bin on PATH and keeps the working folder,
# which a bare usr\bin\bash.exe does not. Prints nothing if cygpath is missing.
git_bash_exe() {
  local m c
  command -v cygpath >/dev/null 2>&1 || return 1
  # Inside Git Bash /bin is a mount of /usr/bin, so find Git's own bin\bash.exe
  # through the Windows form of the root folder (C:/Program Files/Git/).
  m="$(cygpath -m /)"
  c="${m%/}/bin/bash.exe"
  if [ -f "$c" ]; then cygpath -w "$c"; return 0; fi
  c="$(command -v bash)" || return 1
  c="$(cygpath -w "$c")"
  case "$c" in *.exe|*.EXE) ;; *) c="$c.exe" ;; esac
  printf '%s\n' "$c"
}

do_hooks() {
  local agents agent file py win=0 gbash=""
  agents="$(hook_agents)" || return 1
  py="$(pick_python)" || { echo "hooks: no Python 3 found — cannot edit the agent config" >&2; return 1; }
  case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) win=1 ;; esac
  chmod +x "$ROOT"/hooks/*.sh "$ROOT/hooks/pre-push" "$ROOT"/compiler/*.sh 2>/dev/null || true
  for agent in $agents; do
  # Windows: Claude Code runs hook commands in Git Bash (pinned with "shell": "bash").
  # Codex runs them through cmd.exe and Gemini CLI through PowerShell, so their
  # commands start Git Bash by its full Windows path.
  if [ "$win" = 1 ] && [ "$agent" != claude ] && [ -z "$gbash" ]; then
    gbash="$(git_bash_exe)" || { echo "hooks ($agent): cannot find Git Bash (bash.exe) with cygpath — run this installer from Git Bash" >&2; return 1; }
  fi
  file="$(agent_hook_file "$agent")"
  if [ "$agent" = claude ]; then echo "── hooks: $file"; else echo "── hooks ($agent): $file"; fi
  # Codex reads AGENTS.md, Gemini CLI reads GEMINI.md (which imports AGENTS.md):
  # the session rules for work inside the brain repo. Claude Code reads neither,
  # so a Claude-only brain gets no new files. Never overwrites an existing file.
  if [ "$agent" != claude ]; then
    for f in AGENTS.md GEMINI.md; do
      if [ ! -e "$ROOT/$f" ] && [ -f "$ROOT/kit/agents/$f" ]; then cp "$ROOT/kit/agents/$f" "$ROOT/$f"; echo "  ✓ $f (commit it)"; fi
    done
  fi
  mkdir -p "$(dirname "$file")"
  "$py" - "$file" "$ROOT" "$win" "$agent" "$gbash" <<'PY' || return 1
import json, os, shutil, sys, time
path, root, win, agent, gbash = sys.argv[1], sys.argv[2], sys.argv[3] == "1", sys.argv[4], sys.argv[5]
data = {}
if os.path.exists(path):
    try:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
    except ValueError as e:
        print(f"  ✗ {path} is not valid JSON ({e}) — refusing to touch it; fix it and re-run", file=sys.stderr)
        sys.exit(3)
    if not isinstance(data, dict):
        print(f"  ✗ {path} is not a JSON object — refusing to touch it", file=sys.stderr)
        sys.exit(3)
hooks = data.setdefault("hooks", {})
changed = False
# Prune THIS brain's entries whose script is gone (a kit update removed or renamed
# it): the agent CLI would report a failing hook at every session. Others are kept.
prefix = f"{root}/hooks/"
for event in list(hooks):
    if not isinstance(hooks[event], list) or not all(isinstance(e, dict) for e in hooks[event]):
        continue  # Gemini keeps non-event keys here too (enabled: true, disabled: [names])
    kept_groups = []
    for e in hooks[event]:
        kept = []
        for h in e.get("hooks", []):
            c = h.get("command") or ""
            i = c.find(prefix)
            if i >= 0:
                name = c[i + len(prefix):].split('"')[0].split()[0] if c[i + len(prefix):].strip() else ""
                if not name or not os.path.exists(prefix + name):
                    print(f"  ✓ {event}: removed stale entry → {prefix}{name}")
                    changed = True
                    continue
            kept.append(h)
        if kept:
            kept_groups.append(dict(e, hooks=kept))
        elif e.get("hooks"):
            changed = True
    hooks[event] = kept_groups
# Per agent: (event, script, timeout). Claude and Codex count timeouts in seconds,
# Gemini CLI in milliseconds; Gemini's end-of-turn event is AfterAgent.
events = {
    "claude": (("SessionStart", "session-start.sh", 30), ("Stop", "session-end.sh", 15)),
    "codex":  (("SessionStart", "session-start.sh", 30), ("Stop", "session-end.sh", 15)),
    "gemini": (("SessionStart", "session-start.sh", 30000), ("AfterAgent", "session-end.sh", 15000)),
}[agent]
for event, script, timeout in events:
    target = f"{root}/hooks/{script}"
    group = hooks.setdefault(event, [])
    # Idempotent by COMMAND PATH, not by a marker we wrote: an entry added by hand
    # or by an older installer carries no marker, and looking for one would duplicate it.
    if any(target in (h.get("command") or "") for e in group for h in e.get("hooks", [])):
        print(f"  = {event}: already registered")
        continue
    # quoted: the command runs through a shell, and the brain path may contain spaces.
    # The scripts take the agent name as $1 to pick their output format; Claude's
    # entry carries none (the default format), so older installs stay identical.
    arg = "" if agent == "claude" else f" {agent}"
    hook = {"type": "command", "command": f'"{target}"{arg}', "timeout": timeout}
    if win and agent == "claude":  # Git Bash cannot exec a .sh directly; pin the shell to bash
        hook["command"] = f'bash "{target}"{arg}'
        hook["shell"] = "bash"
    elif win and agent == "codex":
        # Codex runs `%COMSPEC% /C "<command>"` (cmd.exe); stdin reaches bash as is.
        hook["command"] = f'"{gbash}" "{target}"{arg}'
    elif win and agent == "gemini":
        # Gemini CLI runs `powershell -NoProfile -NonInteractive -Command <command>`.
        # `&` runs a quoted program path; `$input |` hands the hook's JSON on stdin
        # to bash. Single quotes: no PowerShell expansion; ' is doubled inside.
        q = lambda s: "'" + s.replace("'", "''") + "'"
        hook["command"] = f"$input | & {q(gbash)} {q(target)}{arg}"
    if agent == "gemini":
        hook["name"] = "team-brain-" + script.split("-")[1].split(".")[0]
    if agent == "codex" and event == "SessionStart":
        # Codex cuts hook output at ~2,500 tokens by default; the script keeps its
        # own byte budget (START_BUDGET), so allow the whole of it through.
        hook["additionalContextLimit"] = 4000
        hook["statusMessage"] = "Loading the team brain"
    group.append({"hooks": [hook]})
    changed = True
    print(f"  ✓ {event}: registered")
if changed:
    if os.path.exists(path):
        backup = f"{path}.bak-{time.strftime('%Y%m%d%H%M%S')}"
        shutil.copy2(path, backup)
        print(f"  ✓ backup: {backup}")
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=2, ensure_ascii=False)
        f.write("\n")
    os.replace(tmp, path)
    if agent == "codex":
        print("  ! Codex runs new or changed hooks only after you trust them: open /hooks in Codex once")
PY
  done
  if git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
    git -C "$ROOT" config core.hooksPath hooks && echo "  ✓ git core.hooksPath = hooks (pre-push secret scan)"
  else
    echo "  ! not a git repo — run 'git init' and re-run 'bash install.sh hooks' for the pre-push scan"
  fi

  local name out
  name="$(conf NAME Brain)"
  out="$(cd "$ROOT" && BRAIN_OFFLINE=1 bash hooks/session-start.sh </dev/null 2>&1)"
  case "$out" in
    "=== $name — "*) echo "  ✓ smoke test passed: session-start prints the brain's context" ;;
    *) echo "  ✗ smoke test FAILED: session-start printed:" >&2; printf '%s\n' "$out" | head -5 >&2; return 1 ;;
  esac
}

do_update() {
  local py upstream tag cur tmp rc out
  py="$(pick_python)" || { echo "update: no Python 3 found" >&2; return 1; }
  [ -f "$ROOT/.brain-kit/manifest" ] || { echo "update: no .brain-kit/ — run 'bash install.sh init' first" >&2; return 1; }
  upstream="${KIT_UPSTREAM:-$(head -1 "$ROOT/kit/UPSTREAM" 2>/dev/null)}"
  [ -n "$upstream" ] || { echo "update: no upstream (kit/UPSTREAM is missing)" >&2; return 1; }
  if [ -n "$WANT_VERSION" ]; then
    tag="v${WANT_VERSION#v}"
  else
    out="$(git ls-remote --tags --refs "$upstream" 'v*' 2>&1)" || { echo "update: cannot reach $upstream" >&2; printf '%s\n' "$out" | tail -2 >&2; return 1; }
    # only plain vX.Y.Z releases — pre-release tags are never picked automatically
    tag="$(printf '%s\n' "$out" | sed -n 's|.*refs/tags/\(v[0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)$|\1|p' | sort -t. -k1.2,1n -k2,2n -k3,3n | tail -1)"
    [ -n "$tag" ] || { echo "update: no vX.Y.Z release tag at $upstream" >&2; return 1; }
  fi
  cur="v$(tr -d '[:space:]' < "$ROOT/.brain-kit/version" 2>/dev/null)"
  if [ "$cur" = "$tag" ]; then echo "already at $tag — nothing to change"; return 0; fi

  tmp="$(mktemp -d)"
  echo "── update: $cur → $tag from $upstream"
  if ! out="$(git -c advice.detachedHead=false clone -q --depth 1 --branch "$tag" "$upstream" "$tmp/kit" 2>&1)"; then
    echo "update: cannot fetch $tag from $upstream" >&2; printf '%s\n' "$out" | tail -2 >&2
    rm -rf "$tmp"; return 1
  fi
  if [ "v$(tr -d '[:space:]' < "$tmp/kit/kit/VERSION" 2>/dev/null)" != "$tag" ]; then
    echo "update: release $tag says kit/VERSION=$(cat "$tmp/kit/kit/VERSION" 2>/dev/null) — refusing a mislabelled release" >&2
    rm -rf "$tmp"; return 1
  fi
  "$py" "$ROOT/kit/update.py" --root "$ROOT" --source "$tmp/kit" $FORCE $YES
  rc=$?
  rm -rf "$tmp"
  [ "$rc" -eq 0 ] || return "$rc"
  [ "$cur" = "v$(tr -d '[:space:]' < "$ROOT/.brain-kit/version")" ] && return 0

  # the NEW kit finishes the job: new skeleton files, hook registration, health check
  bash "$ROOT/install.sh" init || return 1
  bash "$ROOT/install.sh" hooks || return 1
  if [ -f "$ROOT/kit/doctor.sh" ]; then bash "$ROOT/install.sh" doctor || echo "  ! doctor reported problems — see above"; fi
  echo
  echo "suggested commit: kit: update $cur → $tag"
  echo "  git add -A && git commit -m \"kit: update $cur → $tag\""
}

case "$cmd" in
  init)   do_init ;;
  hooks)  do_hooks ;;
  update) do_update ;;
  all)    do_init && do_hooks ;;
esac
