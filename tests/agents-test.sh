#!/usr/bin/env bash
# Tests for agent-CLI independence: the same brain wired into Claude Code, Codex
# and Gemini CLI, and the compiler run through any of them (compiler/agent.sh).
# Run: bash tests/agents-test.sh   → exit 0 = all passed.
#
# Contracts pinned here (from each CLI's hook documentation):
#   codex   ~/.codex/hooks.json (CODEX_HOME); SessionStart + Stop; timeouts in
#           seconds; plain-text SessionStart output; Stop → {"decision":"block"}
#   gemini  ~/.gemini/settings.json (GEMINI_CLI_HOME); SessionStart + AfterAgent;
#           timeouts in milliseconds; stdout must be JSON only — SessionStart
#           context in hookSpecificOutput.additionalContext; AfterAgent retry is
#           {"decision":"deny","reason":…}
# Stub CLIs record their arguments: no network, no account.
set -u
. "$(dirname "$0")/lib.sh"

fresh() { # → $H (temp HOME), $B (kit copy, git repo, initialised as Atlas)
  H="$(new_home)"; B="$H/brain"; mkdir -p "$B"
  copy_kit "$B"
  g -C "$B" init -q
  ( cd "$B" && HOME="$H" bash install.sh init --name Atlas --org Acme ) >/dev/null 2>&1
}
inst() { ( cd "$B" && HOME="$H" bash install.sh "$@" ) >"$H/install.out" 2>&1; echo $?; }
# jq-free JSON probe: q <file> <python expression over d> → printed result
q() { python3 -c 'import json,sys; d=json.load(open(sys.argv[1], encoding="utf-8")); print(eval(sys.argv[2]))' "$1" "$2" 2>/dev/null; }
cmds() { q "$1" "' '.join(h.get('command','') for e in d.get('hooks',{}).get('$2',[]) for h in e.get('hooks',[]))"; }

# --- install.sh hooks --agent codex,gemini ---------------------------------------
fresh
rc="$(inst hooks --agent codex,gemini)"
[ "$rc" -eq 0 ] && pass "hooks --agent codex,gemini exits 0" || fail "hooks --agent codex,gemini" "rc=$rc $(tail -5 "$H/install.out")"
CX="$H/.codex/hooks.json"; GM="$H/.gemini/settings.json"
[ -f "$CX" ] && [ -f "$GM" ] && pass "writes ~/.codex/hooks.json and ~/.gemini/settings.json" || fail "writes both agent configs" "$(ls -a "$H")"
[ ! -e "$H/.claude/settings.json" ] && pass "claude settings not touched when not asked" || fail "claude settings not touched" "created"

case "$(cmds "$CX" SessionStart)" in *"\"$B/hooks/session-start.sh\" codex"*) pass "codex: SessionStart → session-start.sh codex" ;; *) fail "codex SessionStart" "$(cmds "$CX" SessionStart)" ;; esac
case "$(cmds "$CX" Stop)" in *"\"$B/hooks/session-end.sh\" codex"*) pass "codex: Stop → session-end.sh codex" ;; *) fail "codex Stop" "$(cmds "$CX" Stop)" ;; esac
[ "$(q "$CX" "d['hooks']['Stop'][0]['hooks'][0]['timeout']")" = "15" ] && pass "codex: timeout in seconds" || fail "codex timeout" "$(q "$CX" "d['hooks']['Stop'][0]['hooks'][0]")"
[ "$(q "$CX" "d['hooks']['SessionStart'][0]['hooks'][0]['additionalContextLimit']")" = "4000" ] \
  && pass "codex: SessionStart output limit raised above the 8 KB start budget" || fail "codex additionalContextLimit" "$(q "$CX" "d['hooks']['SessionStart']")"

case "$(cmds "$GM" SessionStart)" in *"\"$B/hooks/session-start.sh\" gemini"*) pass "gemini: SessionStart → session-start.sh gemini" ;; *) fail "gemini SessionStart" "$(cmds "$GM" SessionStart)" ;; esac
case "$(cmds "$GM" AfterAgent)" in *"\"$B/hooks/session-end.sh\" gemini"*) pass "gemini: AfterAgent → session-end.sh gemini" ;; *) fail "gemini AfterAgent" "$(cmds "$GM" AfterAgent)" ;; esac
[ -z "$(cmds "$GM" Stop)" ] && pass "gemini: no Stop event (Gemini has none)" || fail "gemini: no Stop" "$(cmds "$GM" Stop)"
[ "$(q "$GM" "d['hooks']['AfterAgent'][0]['hooks'][0]['timeout']")" = "15000" ] && pass "gemini: timeout in milliseconds" || fail "gemini timeout" "$(q "$GM" "d['hooks']['AfterAgent']")"
[ -n "$(q "$GM" "d['hooks']['SessionStart'][0]['hooks'][0]['name']")" ] && pass "gemini: hook has a name (shown in /hooks)" || fail "gemini hook name" "missing"

[ "$(cat "$B/hooks/agents.local.txt" 2>/dev/null)" = "codex gemini" ] && pass "--agent is remembered in hooks/agents.local.txt" || fail "agents.local.txt" "[$(cat "$B/hooks/agents.local.txt" 2>/dev/null)]"
grep -q '/hooks' "$H/install.out" && pass "tells the user to trust the hooks in Codex (/hooks)" || fail "codex trust note" "$(cat "$H/install.out")"
[ -f "$B/AGENTS.md" ] && grep -qx '@./AGENTS.md' "$B/GEMINI.md" && pass "codex/gemini: AGENTS.md and GEMINI.md copied to the brain root" || fail "context files copied" "$(ls "$B")"
grep -q "hooks: no agent\|No such file" "$H/install.out" && fail "install output has no error lines" "$(cat "$H/install.out")" || pass "install output has no error lines"

# re-run without --agent (what `update` does): same agents, no duplicates
cp "$CX" "$H/cx.before"; cp "$GM" "$H/gm.before"
rc="$(inst hooks)"
[ "$rc" -eq 0 ] && cmp -s "$CX" "$H/cx.before" && cmp -s "$GM" "$H/gm.before" \
  && pass "re-run uses agents.local.txt and changes nothing (idempotent)" || fail "idempotent re-run" "rc=$rc $(cat "$H/install.out")"
[ ! -e "$H/.claude/settings.json" ] && pass "re-run does not fall back to claude" || fail "re-run fell back to claude" "settings.json created"
rm -rf "$H"

# --- Gemini settings: other keys survive (hooks.enabled lives in the same object)
fresh; mkdir -p "$H/.gemini"
printf '{"theme":"Dracula","hooks":{"enabled":true,"disabled":["x"]}}\n' > "$H/.gemini/settings.json"
rc="$(inst hooks --agent gemini)"
[ "$rc" -eq 0 ] && [ "$(q "$H/.gemini/settings.json" "d['theme'], d['hooks']['enabled'], d['hooks']['disabled']")" = "('Dracula', True, ['x'])" ] \
  && pass "gemini: keeps the user's settings and hooks.enabled/disabled" || fail "gemini keeps settings" "rc=$rc $(cat "$H/.gemini/settings.json")"
# GEMINI_CLI_HOME / CODEX_HOME are honoured
mkdir -p "$H/alt"
( cd "$B" && HOME="$H" GEMINI_CLI_HOME="$H/alt" CODEX_HOME="$H/altcx" bash install.sh hooks --agent gemini,codex ) >/dev/null 2>&1
[ -f "$H/alt/.gemini/settings.json" ] && [ -f "$H/altcx/hooks.json" ] && pass "GEMINI_CLI_HOME and CODEX_HOME are honoured" || fail "config home env vars" "$(ls -R "$H/alt" "$H/altcx" 2>&1 | head)"
rm -rf "$H"

# --- Claude-only install: no new files, no agents.local.txt, no stray messages
fresh
rc="$(inst hooks)"
[ "$rc" -eq 0 ] && [ ! -e "$B/AGENTS.md" ] && [ ! -e "$B/GEMINI.md" ] && [ ! -e "$B/hooks/agents.local.txt" ] \
  && pass "claude-only: no AGENTS.md, GEMINI.md or agents.local.txt" || fail "claude-only adds no files" "rc=$rc $(ls "$B" "$B/hooks")"
[ ! -e "$H/.codex" ] && [ ! -e "$H/.gemini" ] && pass "claude-only: Codex and Gemini configs not created" || fail "claude-only touches other CLIs" "$(ls -a "$H")"
grep -qi "no such file\|error" "$H/install.out" && fail "claude-only: clean install output" "$(cat "$H/install.out")" || pass "claude-only: clean install output"
# an AGENTS.md the team already has is never overwritten
printf 'our own rules\n' > "$B/AGENTS.md"
inst hooks --agent codex >/dev/null
[ "$(cat "$B/AGENTS.md")" = "our own rules" ] && pass "an existing AGENTS.md is kept" || fail "existing AGENTS.md kept" "$(head -2 "$B/AGENTS.md")"
rm -rf "$H"

# --- Windows (Git Bash): Codex runs hook commands through cmd.exe /C, Gemini CLI
# through PowerShell -Command; both must start Git Bash by its Windows path.
# Faked here: uname says MINGW64, cygpath maps / to a Git folder WITH a space.
fresh; FB="$H/fakebin"; GIT="$H/Program Files/Git"; mkdir -p "$FB" "$GIT/bin"
printf '#!/bin/sh\necho MINGW64_NT-10.0\n' > "$FB/uname"
cp "$(command -v bash)" "$GIT/bin/bash.exe"
{ printf '#!/bin/sh\n'
  printf 'case "$1 $2" in\n'
  printf '  "-m /") echo "%s/" ;;\n' "$GIT"
  printf '  "-u /") echo "/" ;;\n'
  printf '  -w*) printf "%%s\\n" "$2" | tr / "\\\\\\\\" ;;\n'
  printf 'esac\n'; } > "$FB/cygpath"
chmod +x "$FB/uname" "$FB/cygpath"
WGB="$(printf '%s' "$GIT/bin/bash.exe" | tr / '\\')"
[ "$(PATH="$FB:$PATH" cygpath -w "$GIT/bin/bash.exe")" = "$WGB" ] && pass "test setup: fake cygpath -w gives a Windows path" || fail "fake cygpath" "$(PATH="$FB:$PATH" cygpath -w "$GIT/bin/bash.exe")"
( cd "$B" && HOME="$H" PATH="$FB:$PATH" bash install.sh hooks --agent claude,codex,gemini ) >"$H/install.out" 2>&1; rc=$?
[ "$rc" -eq 0 ] && pass "windows: hooks --agent claude,codex,gemini exits 0" || fail "windows install" "rc=$rc $(cat "$H/install.out")"
case "$(cmds "$H/.claude/settings.json" Stop)" in "bash \"$B/hooks/session-end.sh\"") pass "windows: claude entry unchanged (bash \"...\", no argument)" ;; *) fail "windows claude entry" "$(cmds "$H/.claude/settings.json" Stop)" ;; esac
[ "$(q "$H/.claude/settings.json" "d['hooks']['Stop'][0]['hooks'][0].get('shell')")" = "bash" ] && pass "windows: claude entry keeps shell=bash" || fail "windows claude shell" "missing"
cx_stop="$(q "$H/.codex/hooks.json" "d['hooks']['Stop'][0]['hooks'][0]['command']")"
[ "$cx_stop" = "\"$WGB\" \"$B/hooks/session-end.sh\" codex" ] && pass "windows codex: \"<Git bin bash.exe>\" \"<script>\" codex (cmd.exe form)" || fail "windows codex command" "[$cx_stop]"
gm_end="$(q "$H/.gemini/settings.json" "d['hooks']['AfterAgent'][0]['hooks'][0]['command']")"
[ "$gm_end" = "\$input | & '$WGB' '$B/hooks/session-end.sh' gemini" ] && pass "windows gemini: \$input | & '<bash.exe>' '<script>' gemini (PowerShell form)" || fail "windows gemini command" "[$gm_end]"
grep -qi "not supported on Windows" "$H/install.out" && fail "windows: no 'not supported' message" "$(cat "$H/install.out")" || pass "windows: no 'not supported' message"

# Split each command the way its shell does (cmd.exe: double quotes, backslashes
# literal; PowerShell: '...' with '' for a quote), then run the hook with those
# arguments and real hook input on stdin.
cat > "$H/argv.py" <<'PY'
import re, sys
kind, c = sys.argv[1], sys.argv[2]
if kind == "cmd":
    args = re.findall(r'"([^"]*)"|(\S+)', c)
    args = [a or b for a, b in args]
else:
    m = re.fullmatch(r"\$input \| & (.*)", c)
    args = [a.replace("''", "'") if a else b for a, b in re.findall(r"'((?:[^']|'')*)'|(\S+)", m.group(1))]
print("\n".join(args))
PY
run_split() { # <kind> <command> <stdin> → stdout of: bash <script> <agent>
  local exe s a
  exe="$(python3 "$H/argv.py" "$1" "$2" | sed -n 1p)"; s="$(python3 "$H/argv.py" "$1" "$2" | sed -n 2p)"; a="$(python3 "$H/argv.py" "$1" "$2" | sed -n 3p)"
  [ "$exe" = "$WGB" ] || { echo "program is [$exe], not Git Bash" >&2; return 1; }
  ( cd "$B" && USER=zeynep bash "$s" "$a" <<<"$3" )
}
printf '%s' "$(run_split cmd "$cx_stop" '{"session_id":"abcd1234-x","stop_hook_active":false}')" > "$H/w.json"
[ "$(q "$H/w.json" "d['decision']")" = "block" ] && pass "windows codex: split command runs session-end (block)" || fail "windows codex run" "$(cat "$H/w.json")"
printf '%s' "$(run_split ps "$gm_end" '{"session_id":"abcd1234-x","stop_hook_active":false}')" > "$H/w.json"
[ "$(q "$H/w.json" "d['decision']")" = "deny" ] && pass "windows gemini: split command runs session-end (deny)" || fail "windows gemini run" "$(cat "$H/w.json")"
LC_ALL=C grep -q "$(printf '[\200-\377]')" "$H/w.json" && fail "gemini end JSON is ASCII-only (PowerShell re-encodes)" "non-ASCII bytes" || pass "gemini end JSON is ASCII-only (PowerShell re-encodes)"
gm_start="$(q "$H/.gemini/settings.json" "d['hooks']['SessionStart'][0]['hooks'][0]['command']")"
printf '%s' "$(BRAIN_OFFLINE=1 run_split ps "$gm_start" '{}')" > "$H/w.json"
[ "$(q "$H/w.json" "d['hookSpecificOutput']['additionalContext'][:9]")" = "=== Atlas" ] && pass "windows gemini: split command runs session-start (JSON)" || fail "windows gemini start" "$(head -c 200 "$H/w.json")"
LC_ALL=C grep -q "$(printf '[\200-\377]')" "$H/w.json" && fail "gemini start JSON is ASCII-only" "non-ASCII bytes" || pass "gemini start JSON is ASCII-only"
# idempotent on Windows too
cp "$H/.codex/hooks.json" "$H/cx.b"; cp "$H/.gemini/settings.json" "$H/gm.b"
( cd "$B" && HOME="$H" PATH="$FB:$PATH" bash install.sh hooks ) >/dev/null 2>&1
cmp -s "$H/cx.b" "$H/.codex/hooks.json" && cmp -s "$H/gm.b" "$H/.gemini/settings.json" && pass "windows: re-run changes nothing" || fail "windows idempotent" "changed"
# a single quote in a path survives PowerShell quoting
[ "$(python3 "$H/argv.py" ps "\$input | & 'C:\\it''s\\bash.exe' 'C:/o''brien/hooks/x.sh' gemini" | sed -n 2p)" = "C:/o'brien/hooks/x.sh" ] \
  && pass "powershell quoting: ' in a path is doubled and restored" || fail "ps quoting" "$(python3 "$H/argv.py" ps "\$input | & 'a' 'C:/o''brien/x.sh' gemini")"
# no cygpath → clear error, nothing written for codex
rm -f "$FB/cygpath" "$H/.codex/hooks.json"
( cd "$B" && HOME="$H" PATH="$FB:/usr/bin:/bin" bash install.sh hooks --agent codex ) >"$H/install.out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && grep -q "cannot find Git Bash" "$H/install.out" && [ ! -e "$H/.codex/hooks.json" ] \
  && pass "windows without cygpath: clear error, nothing written" || fail "windows no cygpath" "rc=$rc $(cat "$H/install.out")"
rm -rf "$H"

# --- doctor, claude-only, settings.json missing: the original fix hint (no --agent)
fresh; mkdir -p "$H/stub"; printf '#!/bin/sh\necho OK\n' > "$H/stub/claude"; chmod +x "$H/stub/claude"
( cd "$B" && HOME="$H" PATH="$H/stub:$PATH" BRAIN_OFFLINE=1 bash install.sh doctor ) >"$H/doc.out" 2>&1
grep -qE "^FAIL settings.json — .* does not exist — run 'bash install.sh hooks'$" "$H/doc.out" \
  && pass "doctor (claude): missing settings.json → same hint as before" || fail "doctor claude hint" "$(grep settings "$H/doc.out")"
[ ! -e "$B/hooks/agents.local.txt" ] && pass "doctor writes no agents.local.txt" || fail "doctor wrote agents.local.txt" "exists"
rm -rf "$H"

# --- unknown agent: refuse, write nothing
fresh
rc="$(inst hooks --agent cursor)"
[ "$rc" -ne 0 ] && grep -q "unknown agent 'cursor'" "$H/install.out" && [ ! -e "$B/hooks/agents.local.txt" ] \
  && pass "unknown agent → error, nothing written" || fail "unknown agent" "rc=$rc $(cat "$H/install.out")"
rm -rf "$H"

# --- hook output formats ---------------------------------------------------------
H="$(new_home)"; B="$H/brain"; make_brain "$B"
out="$(cd "$B" && BRAIN_OFFLINE=1 bash hooks/session-start.sh gemini </dev/null)"
printf '%s' "$out" > "$H/start.json"
[ "$(q "$H/start.json" "d['hookSpecificOutput']['hookEventName']")" = "SessionStart" ] \
  && pass "session-start gemini → one JSON object (hookSpecificOutput)" || fail "session-start gemini JSON" "[$(printf '%s' "$out" | head -3)]"
case "$(q "$H/start.json" "d['hookSpecificOutput']['additionalContext'][:9]")" in "=== Atlas") pass "gemini additionalContext = the brain's context" ;; *) fail "gemini additionalContext" "$(q "$H/start.json" "d")" ;; esac
plain="$(cd "$B" && BRAIN_OFFLINE=1 bash hooks/session-start.sh </dev/null)"
[ "$(q "$H/start.json" "d['hookSpecificOutput']['additionalContext']")" = "$plain" ] \
  && pass "gemini context is byte-for-byte the plain output" || fail "gemini context = plain output" "differs"
case "$(cd "$B" && BRAIN_OFFLINE=1 bash hooks/session-start.sh codex </dev/null)" in "=== Atlas"*) pass "session-start codex → plain text" ;; *) fail "session-start codex" "not plain" ;; esac
mkdir -p "$H/elsewhere"
[ -z "$(cd "$H/elsewhere" && bash "$B/hooks/session-start.sh" gemini </dev/null)" ] && pass "gemini: silent outside the brain's directories" || fail "gemini silent outside" "printed"

end() { ( cd "$B" && USER=zeynep bash hooks/session-end.sh "$@" <<<'{"session_id":"abcd1234-x","stop_hook_active":false}' ); }
printf '%s' "$(end gemini)" > "$H/end.json"
[ "$(q "$H/end.json" "d['decision']")" = "deny" ] && pass "session-end gemini → decision deny (AfterAgent retry)" || fail "session-end gemini" "$(cat "$H/end.json")"
printf '%s' "$(end codex)" > "$H/end.json"
[ "$(q "$H/end.json" "d['decision']")" = "block" ] && pass "session-end codex → decision block" || fail "session-end codex" "$(cat "$H/end.json")"
[ -z "$( cd "$B" && bash hooks/session-end.sh gemini <<<'{"session_id":"abcd1234","stop_hook_active":true}')" ] \
  && pass "gemini: stop_hook_active → silent (no retry loop)" || fail "gemini stop_hook_active" "blocked"
rm -rf "$H"

# --- compiler/agent.sh: the CLI and flags per agent ------------------------------
H="$(new_home)"; B="$H/brain"; make_brain "$B"; mkdir -p "$H/bin"
for a in claude codex gemini; do
  cat > "$H/bin/$a" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$@" > "$H/$a.args"
printf 'key=%s hooks_off=%s trust=%s\n' "\${ANTHROPIC_API_KEY-UNSET}" "\${BRAIN_HOOKS_OFF-UNSET}" "\${GEMINI_CLI_TRUST_WORKSPACE-UNSET}" > "$H/$a.env"
prev=""; for x in "\$@"; do [ "\$prev" = "-o" ] && [ "$a" = codex ] && printf 'CANDIDATE: card-feed\nTARGET: billing-api\nBODY: from-$a\n' > "\$x"; prev="\$x"; done
[ "$a" = codex ] || printf 'CANDIDATE: card-feed\nTARGET: billing-api\nBODY: from-$a\n'
[ "$a" = codex ] && echo "progress noise that must not reach the answer"
exit 0
EOF
  chmod +x "$H/bin/$a"
done
printf -- '---\nauthor: t\n---\n## Traps\n- a trap\n' > "$H/daily.md"
summ() { PATH="$H/bin:$PATH" BRAIN_AGENT="$1" ANTHROPIC_API_KEY=sk-test bash "$B/compiler/summarize.sh" "$H/daily.md" 2>"$H/summ.err"; }

out="$(summ claude)"; case "$out" in *"BODY: from-claude"*"SOURCE: daily.md"*) pass "summarize via claude (default path unchanged)" ;; *) fail "summarize via claude" "[$out]" ;; esac
grep -qx -- '--model' "$H/claude.args" && grep -qx haiku "$H/claude.args" && pass "claude text mode: --model haiku" || fail "claude --model haiku" "$(cat "$H/claude.args")"
grep -q 'key=UNSET' "$H/claude.env" && pass "claude: ANTHROPIC_API_KEY unset (subscription)" || fail "claude key unset" "$(cat "$H/claude.env")"

out="$(summ codex)"
case "$out" in *"BODY: from-codex"*"SOURCE: daily.md"*) pass "summarize via codex: answer read from -o file" ;; *) fail "summarize via codex" "[$out]" ;; esac
case "$out" in *"progress noise"*) fail "codex: console output kept out of the answer" "[$out]" ;; *) pass "codex: console output kept out of the answer" ;; esac
head -1 "$H/codex.args" | grep -qx exec && grep -qx read-only "$H/codex.args" && pass "codex text mode: exec --sandbox read-only" || fail "codex text flags" "$(cat "$H/codex.args")"
grep -qx 'project_doc_max_bytes=0' "$H/codex.args" && pass "codex text mode: AGENTS.md not loaded (member rules ≠ compiler rules)" || fail "codex project docs off" "$(cat "$H/codex.args")"
grep -q 'hooks_off=1' "$H/codex.env" && pass "codex: nested run has BRAIN_HOOKS_OFF=1" || fail "codex hooks off" "$(cat "$H/codex.env")"

out="$(summ gemini)"
case "$out" in *"BODY: from-gemini"*) pass "summarize via gemini" ;; *) fail "summarize via gemini" "[$out]" ;; esac
grep -qx -- '-p' "$H/gemini.args" && grep -qx text "$H/gemini.args" && ! grep -qx yolo "$H/gemini.args" \
  && pass "gemini text mode: -p, -o text, no yolo" || fail "gemini text flags" "$(cat "$H/gemini.args")"
grep -q 'trust=true' "$H/gemini.env" && pass "gemini: headless run trusts the brain folder (else exit 55)" || fail "gemini trust" "$(cat "$H/gemini.env")"
grep -q 'are rules for member sessions, not for this run' "$H/gemini.args" && pass "gemini: prompt says to ignore AGENTS.md/GEMINI.md" || fail "gemini ignore note" "$(tail -3 "$H/gemini.args")"

printf 'NAME=Atlas\nORG=Acme\nSUMMARY_MODEL=gemini-flash-x\n' > "$B/brain.conf"
summ gemini >/dev/null; grep -qx gemini-flash-x "$H/gemini.args" && pass "SUMMARY_MODEL is passed with -m" || fail "SUMMARY_MODEL" "$(cat "$H/gemini.args")"
printf 'NAME=Atlas\nORG=Acme\nCOMPILER_AGENT=codex\n' > "$B/brain.conf"
rm -f "$H/codex.args"; out="$(PATH="$H/bin:$PATH" bash "$B/compiler/summarize.sh" "$H/daily.md" 2>/dev/null)"
[ -f "$H/codex.args" ] && pass "COMPILER_AGENT in brain.conf picks the CLI" || fail "COMPILER_AGENT from brain.conf" "codex not called"

out="$(summ cursor)"; rc=$?
[ "$rc" -ne 0 ] && grep -q "unknown agent 'cursor'" "$H/summ.err" && pass "unknown agent → summarize fails loudly" || fail "unknown agent in summarize" "rc=$rc $(cat "$H/summ.err")"

auto() { ( cd "$B" && PATH="$H/bin:$PATH" BRAIN_AGENT="$1" bash -c '. hooks/common.sh; . compiler/agent.sh; agent_run auto "do it"' ) >/dev/null 2>&1; }
auto codex;  grep -qx -- '--dangerously-bypass-approvals-and-sandbox' "$H/codex.args" && grep -qx 'project_doc_max_bytes=0' "$H/codex.args" && pass "codex auto mode: no approvals, network allowed (git push, gh)" || fail "codex auto flags" "$(cat "$H/codex.args")"
auto gemini; grep -qx -- '--approval-mode' "$H/gemini.args" && grep -qx yolo "$H/gemini.args" && grep -q 'trust=true' "$H/gemini.env" \
  && pass "gemini auto mode: --approval-mode yolo, folder trusted" || fail "gemini auto flags" "$(cat "$H/gemini.args" "$H/gemini.env")"
auto claude; grep -qx -- '--dangerously-skip-permissions' "$H/claude.args" && pass "claude auto mode unchanged" || fail "claude auto flags" "$(cat "$H/claude.args")"
rm -rf "$H"

# --- doctor checks the agents wired on this machine ------------------------------
fresh; mkdir -p "$H/stub"
for a in codex gemini; do printf '#!/bin/sh\necho OK\n' > "$H/stub/$a"; chmod +x "$H/stub/$a"; done
inst hooks --agent codex,gemini >/dev/null
SYS_PATH="$(dirname "$(command -v git)"):$(dirname "$(command -v python3)"):/usr/bin:/bin"
doc() { ( cd "$B" && HOME="$H" PATH="$H/stub:$SYS_PATH" BRAIN_OFFLINE=1 bash install.sh doctor "$@" ) >"$H/doc.out" 2>&1; echo $?; }
rc="$(doc)"
for c in codex gemini "codex hooks.json" "gemini settings.json"; do
  grep -qE "^OK +$c( |$)" "$H/doc.out" && pass "doctor: $c OK" || fail "doctor: $c OK" "$(grep -E "$c" "$H/doc.out")"
done
grep -qE '^(OK|FAIL) +claude( |$)' "$H/doc.out" && fail "doctor skips claude when it is not wired" "$(grep claude "$H/doc.out")" || pass "doctor skips claude when it is not wired"
[ "$rc" -eq 0 ] && pass "doctor: codex+gemini machine is healthy" || fail "doctor exit" "rc=$rc $(grep FAIL "$H/doc.out")"
python3 - "$H/.gemini/settings.json" <<'PY'
import json, sys
p = sys.argv[1]; d = json.load(open(p)); d["hooks"].pop("AfterAgent"); json.dump(d, open(p, "w"))
PY
rc="$(doc)"
[ "$rc" -eq 1 ] && grep -qE "^FAIL gemini settings.json — no AfterAgent hook.*--agent gemini" "$H/doc.out" \
  && pass "doctor: missing gemini AfterAgent → FAIL with the fix" || fail "doctor gemini missing hook" "rc=$rc $(grep gemini "$H/doc.out")"
rm -rf "$H"

finish
