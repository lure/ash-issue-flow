#!/usr/bin/env bash
# make-prompt.sh — assemble one codex round's prompt from the run directory, the same way every round.
#
# Usage: make-prompt.sh <run-dir> plan <round>
#        make-prompt.sh <run-dir> review <round> <worktree>
#
# Reads from <run-dir>:
#   task.md              the initial description, verbatim             (required)
#   limit.txt            the user's reading limit, as an instruction    (optional)
#   plan.md              the plan                                       (required)
#   <phase>-N.notes.md   this round's notes: context, positions, questions (required)
#   <phase>-<N-1>.md     the previous codex answer                      (required for round > 1)
# Every prompt also carries the skill's prompts/deployment.md (rollout and rollback constraints).
# Review rounds also save the worktree's changes against the merge base with origin's default
# branch to <run-dir>/review-N.diff and list the new (untracked) files.
#
# Writes <run-dir>/<phase>-N.txt and prints its path. Refuses a round outside 1-4.
set -euo pipefail

die() { echo "make-prompt: $*" >&2; exit 2; }
need() { [ -s "$1" ] || die "missing or empty: $1"; }

RUN="${1:-}" PHASE="${2:-}" N="${3:-}" WT="${4:-}"
[ -n "$N" ] || die "usage: make-prompt.sh <run-dir> plan|review <round> [worktree]"
[ -d "$RUN" ] || die "run dir not found: $RUN"
case "$PHASE" in plan|review) ;; *) die "phase must be 'plan' or 'review', got '$PHASE'" ;; esac
[[ "$N" =~ ^[1-4]$ ]] || die "round must be 1-4 (at most 4 rounds per phase), got '$N'"

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEMPLATE="$SKILL_DIR/prompts/$PHASE.md"
DEPLOYMENT="$SKILL_DIR/prompts/deployment.md"
NOTES="$RUN/$PHASE-$N.notes.md"
PREV="$RUN/$PHASE-$((N - 1)).md"
need "$TEMPLATE"; need "$DEPLOYMENT"; need "$RUN/task.md"; need "$RUN/plan.md"; need "$NOTES"
[ "$N" -eq 1 ] || need "$PREV"

if [ "$PHASE" = review ]; then
  [ -n "$WT" ] || die "review rounds need the worktree: make-prompt.sh <run-dir> review <round> <worktree>"
  git -C "$WT" rev-parse --is-inside-work-tree >/dev/null 2>&1 || die "not a git worktree: $WT"
  WT="$(cd "$WT" && pwd)"
  BASE="$(git -C "$WT" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null || echo origin/main)"
  MB="$(git -C "$WT" merge-base "$BASE" HEAD)" || die "no merge base between $BASE and HEAD in $WT"
  DIFF="$RUN/review-$N.diff"
  git -C "$WT" diff "$MB" > "$DIFF"
  NEW="$(git -C "$WT" ls-files --others --exclude-standard | sed "s|^|$WT/|")"
  [ -s "$DIFF" ] || [ -n "$NEW" ] || die "no changes against $BASE in $WT; nothing to review"
fi

OUT="$RUN/$PHASE-$N.txt"
{
  printf 'Round %s of at most 4.\n\n' "$N"
  cat "$TEMPLATE"
  printf '\n<deployment>\n'; cat "$DEPLOYMENT"; printf '</deployment>\n'
  printf '\nThe task, exactly as given:\n<task>\n'
  cat "$RUN/task.md"
  printf '\n</task>\n'
  if [ -s "$RUN/limit.txt" ]; then
    printf '\n<reading-limit>\n'; cat "$RUN/limit.txt"; printf '\n</reading-limit>\n'
  fi
  printf '\n<plan>\n'; cat "$RUN/plan.md"; printf '\n</plan>\n'
  if [ "$PHASE" = review ]; then
    printf '\n<changes>\nWorktree: %s\nDiff of the working tree against %s (merge base %s): %s\n' "$WT" "$BASE" "$MB" "$DIFF"
    if [ -n "$NEW" ]; then printf 'New files, not in the diff; read each one:\n%s\n' "$NEW"; fi
    printf '</changes>\n'
  fi
  if [ "$N" -gt 1 ]; then
    printf '\n<round%s>\n' "$((N - 1))"; cat "$PREV"; printf '\n</round%s>\n' "$((N - 1))"
  fi
  printf '\n<notes>\n'; cat "$NOTES"; printf '\n</notes>\n'
} > "$OUT"
echo "$OUT"
