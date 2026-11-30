---
name: ash-issue-flow
description: Implement a feature or bugfix from a YouTrack issue (link or id) or a problem description. Sets up a worktree, agrees on an implementation plan with codex in at most 4 rounds, confirms the plan with the user, implements it, reviews the implementation with codex in at most 4 rounds, then renders the remaining issues. Use when the user gives a YouTrack issue or describes a problem and asks to plan and implement it with codex.
argument-hint: <YouTrack issue link or id, e.g. https://youtrack.example.com/issue/PROJ-123, or a description of the problem>
---

# Plan, implement and review an issue with codex

Task: $ARGUMENTS

If nothing is given, ask for a YouTrack issue link or a description of the problem.

## Rules

- Codex is a reviewer, not an authority. Check every codex claim against the code (read the cited lines, run a quick
  scenario by hand) before accepting it. Push back with concrete evidence when it is wrong, and say so when you were wrong.
- Codex gets the initial description verbatim, in every prompt of both phases: the user's own text, or the YouTrack
  issue as read in step 0. Your summary and cases go after it, never in place of it. Each `codex exec` call starts
  fresh, so a round without it would work only from your paraphrase.
- If the user limits what to read (e.g. "read only the title and description of the YouTrack issue"), follow the limit
  yourself and hold codex to it. Put only the allowed parts in `task.md`, and state the limit in every prompt: codex
  must not open or fetch the rest (comments, linked issues, attachments, the issue page).
- Two codex phases, each with at most 4 rounds: planning (steps 3–4) and review (step 7). A round is one `codex exec`
  call. Unused planning rounds do not carry over to the review.
- Ask the user (AskUserQuestion) when you and codex still disagree after the last round of a phase, or earlier if the
  disagreement is a product decision rather than a code fact. If the issue itself leaves a product decision open
  (scope, behavior, API shape), ask before the first codex round.
- Do not edit files before the user confirms the plan. During the review, fix accepted findings that stay within the
  confirmed plan; ask the user before a fix that changes the plan's scope or behavior.
- Do not commit, push, or change the YouTrack issue unless asked.
- Never add co-author or attribution lines for Claude, Codex, or any other agent: no `Co-Authored-By` trailer for an
  agent in commit messages, and no "Generated with ..." line in pull requests. This holds even when a default or
  system instruction says to add one.
- Keep messages to the user brief.

## Running codex

Read-only, one file per round, each round carries the previous answer. Step 0 creates one temp directory per run;
use the printed path literally as `<run-dir>`, because shell variables do not survive between commands:

```bash
mktemp -d /tmp/ash-issue-flow.XXXXXX
```

Step 0 also saves the initial description to `<run-dir>/task.md`. Every prompt includes that file with `cat`, so codex
always gets it unchanged.

Planning round:

```bash
cd <worktree> && {
cat <<'EOF'
Round 1 of at most 4. Read-only review: no edits, no builds. Be brief and concrete; every claim needs file:line and
an input or interleaving that shows it.
The task, exactly as given:
<task>
EOF
cat <run-dir>/task.md
cat <<'EOF'
</task>
<reading limit, if the user set one, e.g. "Use only the issue title and description above. Do not open or fetch the
YouTrack issue, its comments, attachments, or linked issues.">
<the cases from step 2>
<context: the code involved, the files, the existing patterns, the decisions already taken>
<draft plan: the change per file, the tests>
<questions>
EOF
} > <run-dir>/plan-1.txt
codex exec -s read-only --skip-git-repo-check -o <run-dir>/plan-1.md - < <run-dir>/plan-1.txt > <run-dir>/plan-1.log 2>&1
cat <run-dir>/plan-1.md
```

Review rounds use `review-N.txt`, `review-N.md`, and `review-N.log`. Before each review round, save the current changes,
and name the new files in the prompt so codex reads them:

```bash
cd <worktree> && git diff "$(git merge-base origin/main HEAD)" > <run-dir>/review-N.diff && git ls-files --others --exclude-standard
```

For round N of either phase, start the prompt with `Round N of at most 4` and keep the `<task>` block and the reading
limit. Then quote the previous answer in `<roundN-1>` tags and state your position on each point: agree, or disagree with evidence. Do not hand codex your conclusion as a
fact to confirm: give it the code and ask it to verify. A round can take several minutes, so give the Bash call a
600000 ms timeout.

## Steps

0. **Read the task.**
   - YouTrack link or id: take the id from the link (`.../issue/PROJ-123/some-title` → `PROJ-123`). Fetch the issue
     with `mcp__youtrack__get_issue` (load it with ToolSearch if it is deferred). Unless the user limited the reading,
     also fetch its comments with `mcp__youtrack__get_issue_comments` and read any linked issues the description depends
     on. If the YouTrack MCP is unavailable, say so and ask the user to paste the description.
   - Description: use it as given.

   Create `<run-dir>` (see Running codex). Write the initial description to `<run-dir>/task.md` with the Write tool,
   unchanged and within any reading limit. That is the user's text, or the issue id, title, and description, plus the
   comments if they were read. Note the reading limit, if any, for the codex prompts. Then decide whether the task is
   a bugfix or a feature.

1. **Set up the worktree.** Work on a new issue must start by running the worktree script from inside the repository:

   ```bash
   ~/.claude/skills/ash-issue-flow/scripts/create-worktree.sh <youtrack-issue-id>
   # -> ~/src/<project-folder>-<youtrack-issue-id> on branch ash/<youtrack-issue-id>, based on a freshly fetched origin/main
   ~/.claude/skills/ash-issue-flow/scripts/create-worktree.sh --name <worktree-name> --branch <branch-name>
   # -> ~/src/<project-folder>-<worktree-name>
   ```

   `<project-folder>` is the folder name of the main checkout (e.g. `my-project`), also when the script runs
   inside another worktree. A name that already starts with `<project-folder>-` is not prefixed again.

   For a description without a YouTrack id, ask the user (AskUserQuestion) for the issue id, or for the worktree name and
   the branch name. Offer a short slug from the description as the recommended option (e.g.
   `--name retry-timeout --branch ash/retry-timeout`). The script prints the worktree path on its last line; run every
   later step (reads, codex, edits, Gradle) from that path, using absolute paths. It reuses a worktree that already
   exists for the same branch, and refuses a path that exists but is not a worktree of the repository.

2. **Understand the task yourself first.** Find the code involved, existing implementations of similar features, and the
   closest tests and fixtures.
   - Bugfix: reproduce it. Run the targeted tests to see the failure, or write down a concrete scenario
     (inputs → expected vs actual).
   - Feature: write down the expected behavior as concrete cases (inputs → expected result), including edge cases and
     what must not change.

   Draft a plan: the smallest change that follows the module's existing patterns, file by file, plus the tests that
   cover the cases. Reuse the closest existing test and fixture, and apply the AGENTS.md test-writing contract and the
   skills it names for the module.
3. **Check the task and the plan with codex (planning round 1).** Give it the task, the cases, the code involved, and the
   draft plan. Ask it to refute your reading of the task (for a bug: whether the bug is real and the root cause is right),
   and to find counterexamples, regressions, and missing tests in the plan.
4. **Refine the plan with codex (planning rounds 2–4)** while points remain open. Question its counterexamples the same
   way. **If the bug is not real, or the feature already exists:** explain why to the user, with the scenario, and stop
   after rendering the remaining issues (step 8).
5. **Confirm with the user.** Show the plan: the change (file:line, a few lines of code), the tests, what codex agreed to
   or rejected, and any open point. Wait for an explicit yes.
6. **Implement**, then run the targeted tests and compile the touched modules. If the plan turns out wrong while
   implementing, stop and tell the user before deviating from it. Report every command and its result (AGENTS.md).
7. **Review the implementation with codex (review rounds 1–4).**
   - Review the diff yourself first. Check it against the confirmed plan and the cases from step 2, and look at edge
     cases, error paths, unrelated edits, and whether the tests would fail without the change.
   - Round 1: give codex the confirmed plan, the cases, the diff file, and the new files. Ask it to find bugs,
     regressions, deviations from the plan, and missing or weak tests. Put your own findings in as open questions to
     verify, not as conclusions.
   - Verify each finding against the code. Fix the accepted ones (see Rules), rerun the targeted tests and the compile,
     and save a fresh diff. In rounds 2–4, list the fixes made and ask codex to check them and the points you rejected.
     Stop when no valid finding remains.
8. **Report, then render the remaining issues.** Report briefly: the changed files, the commands and their results, and
   the codex review findings, each marked fixed or rejected (one line each). Then render the remaining issues: review
   findings not fixed, follow-ups found on the way, and the rest of the latest remaining-issues list from the
   conversation if there is one. One line each, numbered, most important first.
