#!/usr/bin/env bash
# create-worktree.sh — create (or reuse) a worktree for one issue, on its own branch, based on origin/<base>.
#
# Usage: create-worktree.sh <youtrack-issue-id> [worktree-name] [branch-name]
#        create-worktree.sh --name <worktree-name> --branch <branch-name>
#   worktree-name defaults to the issue id; the worktree goes to $WORKTREE_ROOT/<project-folder>-<worktree-name>
#                 (default ~/src), where <project-folder> is the folder name of the main checkout
#   branch-name   defaults to "ash/<issue-id>"
#   BASE_BRANCH   defaults to the remote's default branch (main)
#
# Run it from inside the repository (any checkout of it). Prints the worktree path on the last line.
#
# Safe by design: never touches an existing directory that is not a worktree of this repo, reuses an
# existing branch instead of resetting it, and never changes the main checkout.
set -euo pipefail

die() { echo "create-worktree: $*" >&2; exit 1; }

ISSUE="" NAME="" BRANCH=""
while [ $# -gt 0 ]; do
  case "$1" in
    --name)   NAME="${2:-}"; shift 2 ;;
    --branch) BRANCH="${2:-}"; shift 2 ;;
    -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
    -*) die "unknown option: $1" ;;
    *)
      if   [ -z "$ISSUE" ];  then ISSUE="$1"
      elif [ -z "$NAME" ];   then NAME="$1"
      elif [ -z "$BRANCH" ]; then BRANCH="$1"
      else die "too many arguments"; fi
      shift ;;
  esac
done

if [ -n "$ISSUE" ]; then
  [[ "$ISSUE" =~ ^[A-Za-z][A-Za-z0-9_]*-[0-9]+$ ]] || die "'$ISSUE' does not look like a YouTrack issue id (e.g. PROJ-123)"
  ISSUE="$(printf '%s' "$ISSUE" | tr '[:lower:]' '[:upper:]')"
  NAME="${NAME:-$ISSUE}"
  BRANCH="${BRANCH:-ash/$ISSUE}"
fi
[ -n "$NAME" ] && [ -n "$BRANCH" ] || die "give a YouTrack issue id, or both --name and --branch"
git check-ref-format --branch "$BRANCH" >/dev/null 2>&1 || die "'$BRANCH' is not a valid branch name"

# The main checkout, even when called from inside another worktree.
COMMON_DIR="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || die "not inside a git repository"
ROOT="$(dirname "$COMMON_DIR")"

# <project-folder>-<name>; a name that already carries the prefix is kept as is
PROJECT="$(basename "$ROOT")"
case "$NAME" in "$PROJECT"-*) ;; *) NAME="$PROJECT-$NAME" ;; esac
[[ "$NAME" =~ ^[A-Za-z0-9._-]+$ ]] || die "worktree name '$NAME' may contain only letters, digits, '.', '_' and '-'"

WORKTREE_ROOT="${WORKTREE_ROOT:-$HOME/src}"
WT="$WORKTREE_ROOT/$NAME"

registered_branch_of() {  # prints the branch checked out at worktree $1, or nothing if $1 is not a worktree of this repo
  git -C "$ROOT" worktree list --porcelain | awk -v want="$1" '
    /^worktree / { cur = substr($0, 10) }
    /^branch /   { if (cur == want) { sub("^branch refs/heads/", ""); print; exit } }'
}

# Reuse an existing worktree when it is ours and on the right branch.
if [ -e "$WT" ]; then
  wt_branch="$(registered_branch_of "$WT")"
  [ -n "$wt_branch" ] || die "'$WT' exists and is not a worktree of $ROOT; pick another name"
  [ "$wt_branch" = "$BRANCH" ] || die "'$WT' is a worktree on branch '$wt_branch', not '$BRANCH'"
  echo "reusing worktree: $WT (branch $BRANCH)"
  echo "$WT"
  exit 0
fi

# A branch can be checked out in only one worktree.
other="$(git -C "$ROOT" worktree list --porcelain | awk -v b="branch refs/heads/$BRANCH" '
  /^worktree / { cur = substr($0, 10) } $0 == b { print cur; exit }')"
[ -z "$other" ] || die "branch '$BRANCH' is already checked out at '$other'"

REMOTE=origin
git -C "$ROOT" remote get-url "$REMOTE" >/dev/null 2>&1 || die "no '$REMOTE' remote"
BASE_BRANCH="${BASE_BRANCH:-$(git -C "$ROOT" symbolic-ref --quiet --short "refs/remotes/$REMOTE/HEAD" 2>/dev/null | sed "s|^$REMOTE/||")}"
BASE_BRANCH="${BASE_BRANCH:-main}"

echo "fetching $REMOTE/$BASE_BRANCH ..."
git -C "$ROOT" fetch -q "$REMOTE" "$BASE_BRANCH"

mkdir -p "$WORKTREE_ROOT"
if git -C "$ROOT" show-ref --verify --quiet "refs/heads/$BRANCH"; then
  echo "branch '$BRANCH' exists; checking it out as is"
  git -C "$ROOT" worktree add "$WT" "$BRANCH"
else
  git -C "$ROOT" worktree add --no-track -b "$BRANCH" "$WT" "$REMOTE/$BASE_BRANCH"
fi

[ "$(git -C "$WT" rev-parse --abbrev-ref HEAD)" = "$BRANCH" ] || die "worktree '$WT' is not on '$BRANCH'"
echo "created worktree: $WT (branch $BRANCH, from $(git -C "$WT" log --oneline -1))"
echo "$WT"
