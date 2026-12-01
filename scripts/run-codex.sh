#!/usr/bin/env bash
# run-codex.sh — run one read-only codex round with a hard wall-clock cap.
#
# Usage: run-codex.sh <workdir> <prompt-file> <answer-file>
#   <workdir>      directory codex runs in (the issue worktree)
#   <prompt-file>  the round's prompt, piped to codex on stdin
#   <answer-file>  where codex writes its final message (e.g. <run-dir>/plan-1.md)
#   CODEX_TIMEOUT  cap in seconds (default 1800; 0 disables)
#   CODEX_MODEL, CODEX_EFFORT  optional pins; empty uses the codex config
#
# The transcript goes to <answer-file minus extension>.log, never to stdout. On success prints the
# answer. On failure prints the last 40 log lines and exits with codex's status (124: the cap fired).
#
# Codex runs in its own process group, so the cap and an interrupt of this script take down the
# whole codex process tree, not only the direct child.
set -euo pipefail

die() { echo "run-codex: $*" >&2; exit 2; }

WORKDIR="${1:-}" PROMPT="${2:-}" ANSWER="${3:-}"
[ -n "$ANSWER" ] || die "usage: run-codex.sh <workdir> <prompt-file> <answer-file>"
[ -d "$WORKDIR" ] || die "workdir not found: $WORKDIR"
[ -s "$PROMPT" ]  || die "prompt file missing or empty: $PROMPT"
command -v codex >/dev/null 2>&1 || die "codex is not on PATH"
TIMEOUT="${CODEX_TIMEOUT:-1800}"
[[ "$TIMEOUT" =~ ^[0-9]+$ ]] || die "CODEX_TIMEOUT must be a number of seconds: $TIMEOUT"

LOG="${ANSWER%.*}.log"
rm -f "$ANSWER"   # a stale answer must never pass for this round's

codex_round() {
  codex exec -s read-only --skip-git-repo-check --ephemeral -C "$WORKDIR" -o "$ANSWER" \
    ${CODEX_MODEL:+-m "$CODEX_MODEL"} \
    ${CODEX_EFFORT:+-c "model_reasoning_effort=\"$CODEX_EFFORT\""} \
    - < "$PROMPT" > "$LOG" 2>&1
}

FIRED="$(mktemp "${TMPDIR:-/tmp}/run-codex.XXXXXX")"
PID="" DOG=""
kill_group() { [ -z "$1" ] || kill "-$2" -- "-$1" 2>/dev/null || kill "-$2" "$1" 2>/dev/null || true; }
cleanup() { kill_group "$DOG" TERM; kill_group "$PID" TERM; rm -f "$FIRED"; }
trap cleanup EXIT
trap 'echo "run-codex: interrupted; codex stopped" >&2; exit 130' INT TERM HUP

set -m   # each background job below gets its own process group
codex_round &
PID=$!
if [ "$TIMEOUT" -gt 0 ]; then
  ( sleep "$TIMEOUT"
    echo fired > "$FIRED"
    kill -TERM -- "-$PID" 2>/dev/null
    sleep 5
    kill -KILL -- "-$PID" 2>/dev/null
  ) >/dev/null 2>&1 &
  DOG=$!
fi
set +m

RC=0
wait "$PID" || RC=$?
PID=""
[ -s "$FIRED" ] && RC=124

if [ "$RC" -eq 0 ] && [ -s "$ANSWER" ]; then
  cat "$ANSWER"
  [ -z "$(tail -c 1 "$ANSWER")" ] || echo
  exit 0
fi
[ "$RC" -eq 124 ] && echo "run-codex: codex exceeded CODEX_TIMEOUT=${TIMEOUT}s; its process tree was killed" >&2
[ "$RC" -eq 0 ] && { echo "run-codex: codex exited 0 but wrote no answer to $ANSWER" >&2; RC=1; }
echo "run-codex: codex failed (rc=$RC); last lines of $LOG:" >&2
tail -n 40 "$LOG" >&2 || true
exit "$RC"
