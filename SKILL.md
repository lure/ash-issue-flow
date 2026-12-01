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
  issue as read in step 0. Your summary and cases go after it, never in place of it. `make-prompt.sh` includes
  `task.md` in every round; never build a codex prompt by hand.
- If the user limits what to read (e.g. "read only the title and description of the YouTrack issue"), follow the limit
  yourself and hold codex to it. Put only the allowed parts in `task.md`, and write the limit to `limit.txt`, so every
  prompt tells codex not to open or fetch the rest (comments, linked issues, attachments, the issue page).
- Every plan, change, and review must hold under the deployment constraints in
  `~/.claude/skills/ash-issue-flow/prompts/deployment.md`: old and new pods run together during a rollout, the
  new version can be rolled back, and a change that cannot be safe in one deploy is split across merges with a
  follow-up issue. Read that file in step 2. `make-prompt.sh` adds it to every codex prompt.
- Two codex phases, each with at most 4 rounds: planning (steps 3–4) and review (step 7). A round is one
  `run-codex.sh` call. Unused planning rounds do not carry over to the review.
- Ask the user (AskUserQuestion) when you and codex still disagree after the last round of a phase, or earlier if the
  disagreement is a product decision rather than a code fact. If the issue itself leaves a product decision open
  (scope, behavior, API shape), ask before the first codex round.
- Do not edit repository files before the user confirms the plan. During the review, fix accepted findings that stay
  within the confirmed plan; ask the user before a fix that changes the plan's scope or behavior.
- Do not commit, push, or change the YouTrack issue unless asked. Create a follow-up issue (step 8) only after the
  user's explicit yes.
- Never add co-author or attribution lines for Claude, Codex, or any other agent: no `Co-Authored-By` trailer for an
  agent in commit messages, and no "Generated with ..." line in pull requests. This holds even when a default or
  system instruction says to add one.
- Keep messages to the user brief.

## The run directory

Step 0 creates one temp directory per run with `mktemp -d /tmp/ash-issue-flow.XXXXXX`. Use the printed path
literally as `<run-dir>`, because shell variables do not survive between commands.

| File | Written by | Content |
|---|---|---|
| `task.md` | you, step 0 | the initial description, verbatim, within any reading limit |
| `limit.txt` | you, step 0, only when the user set a reading limit | the limit as an instruction to codex |
| `plan.md` | you, step 2; updated in step 4, and in step 7 when the user approves a change | the plan |
| `plan-N.notes.md`, `review-N.notes.md` | you, before each round | this round's notes (below) |
| `<phase>-N.txt`, `.md`, `.log`, `review-N.diff` | the scripts | prompt, codex answer, transcript, saved changes |

`plan.md` is the single plan: codex reviews it, the user confirms it, and the code review checks the diff against it.
It holds the cases from step 2, the change file by file, the tests, and the Rollout section. It lives outside the
repository, so it never shows up in the diff.

## Running a codex round

```bash
S=~/.claude/skills/ash-issue-flow/scripts; P="$($S/make-prompt.sh <run-dir> plan <N>)" && $S/run-codex.sh <worktree> "$P" <run-dir>/plan-<N>.md
S=~/.claude/skills/ash-issue-flow/scripts; P="$($S/make-prompt.sh <run-dir> review <N> <worktree>)" && $S/run-codex.sh <worktree> "$P" <run-dir>/review-<N>.md
```

- `make-prompt.sh` builds every prompt the same way: the round number, the reviewer instructions
  (`prompts/plan.md` or `prompts/review.md`), the deployment constraints, `task.md` verbatim, `limit.txt`, `plan.md`, for review rounds the saved
  diff and the new files, the previous codex answer, and your notes. It refuses a round above 4 and a missing input.
- `run-codex.sh` runs codex read-only, without saving a codex session, in the worktree. It caps the round at
  `CODEX_TIMEOUT` seconds (default 1800) and kills codex's whole process tree when the cap fires. The transcript goes
  to the `.log`; it prints only the answer, or the last 40 log lines and a non-zero exit (124 when the cap fired).
- Run the command with Bash `run_in_background` and wait for the completion notice; do not poll. A foreground call is
  cut off after 10 minutes.

Write the round's notes to `<run-dir>/<phase>-N.notes.md` with the Write tool before running it:

- Planning round 1: the code involved (file:line), the existing patterns, the decisions already taken, and the
  questions. For a bug, the scenario, and ask codex to refute it.
- Review round 1: what you checked, and your own findings as open questions.
- Later rounds: your position on each earlier finding by id (agree, or disagree with evidence), what changed in
  `plan.md` or in the code, and what is still open.

Do not hand codex your conclusion as a fact to confirm: give it the code and ask it to verify. Codex answers with a
verdict (approve or revise), a summary, and numbered findings (F1, F2, …), each with a severity, a confidence,
file:line, evidence, and a suggestion. Its instructions tell it not to nitpick, and in the planning phase not to block
on anything a compiler or the first test run would catch. A phase ends early when codex approves and you have no open
point.

## Steps

0. **Read the task.**
   - YouTrack link or id: take the id from the link (`.../issue/PROJ-123/some-title` → `PROJ-123`). Fetch the issue
     with `mcp__youtrack__get_issue` (load it with ToolSearch if it is deferred). Unless the user limited the reading,
     also fetch its comments with `mcp__youtrack__get_issue_comments` and read any linked issues the description depends
     on. If the YouTrack MCP is unavailable, say so and ask the user to paste the description.
   - Description: use it as given.

   Create `<run-dir>`. Write the initial description to `<run-dir>/task.md` with the Write tool, unchanged and within
   any reading limit. That is the user's text, or the issue id, title, and description, plus the comments if they were
   read. If the user set a reading limit, write it to `<run-dir>/limit.txt`, e.g. "Use only the issue title and
   description in <task>. Do not open or fetch the YouTrack issue, its comments, attachments, or linked issues." Then
   decide whether the task is a bugfix or a feature.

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

   Write the plan to `<run-dir>/plan.md`: the cases, then the smallest change that follows the module's existing
   patterns, file by file, then the tests that cover the cases. Reuse the closest existing test and fixture, and apply
   the AGENTS.md test-writing contract and the skills it names for the module. End with a **Rollout** section, checked
   against `prompts/deployment.md`:
   - while old and new pods run together: what each version reads and writes, and why both keep working;
   - after a rollback: why the old version works with what the new version has written, including migrations;
   - one merge or several: if several, this MR's step, and for each later step what to do, when it may start, and
     how to verify it. Those later steps become the follow-up issue in step 8.
3. **Check the task and the plan with codex (planning round 1).** In the notes, ask it to refute your reading of the
   task (for a bug: whether the bug is real and the root cause is right), and to find counterexamples, regressions, and
   missing tests in the plan.
4. **Refine the plan with codex (planning rounds 2–4)** while points remain open. Update `plan.md` with what you accept,
   and question its counterexamples the same way. **If the bug is not real, or the feature already exists:** explain
   why to the user, with the scenario, and stop after rendering the remaining issues (step 8).
5. **Confirm with the user.** Show the plan from `plan.md`: the change (file:line, a few lines of code), the tests, the
   Rollout section (with the follow-up steps, if any), what codex agreed to or rejected (by finding id), and any open
   point. Wait for an explicit yes. If the user changes the
   plan, update `plan.md`.
6. **Implement**, then run the targeted tests and compile the touched modules. If the plan turns out wrong while
   implementing, stop and tell the user before deviating from it. Report every command and its result (AGENTS.md).
   Comments say why, briefly: one or two lines on why the code does it this way and what breaks otherwise. Never
   restate what the code does, re-tell the issue, or narrate how the fix came about; anything that needs a paragraph
   belongs in the module's docs. Comment rules of the module (AGENTS.md or a skill it names) take precedence.
7. **Review the implementation with codex (review rounds 1–4).**
   - Review the diff yourself first. Check it against `plan.md` and its cases, and look at edge cases, error paths,
     unrelated edits, and whether the tests would fail without the change. Check it against `prompts/deployment.md`
     too, and that nothing the Rollout section defers to a later step slipped into this change.
   - Round 1: `make-prompt.sh` saves the current diff and lists the new files. In the notes, put your own findings as
     open questions to verify, not as conclusions.
   - Verify each finding against the code. Fix the accepted ones (see Rules), and rerun the targeted tests and the
     compile. In rounds 2–4, list the fixes made per finding id; the next round saves a fresh diff. Stop when no valid
     finding remains.
8. **Report, then render the remaining issues.** Report briefly: the changed files, the commands and their results, and
   the codex review findings, each marked fixed or rejected (one line each). Then render the remaining issues: review
   findings not fixed, follow-ups found on the way, and the rest of the latest remaining-issues list from the
   conversation if there is one. One line each, numbered, most important first.

   If the Rollout section has later steps, draft the follow-up YouTrack issue: a title, what must be done, when it may
   start (e.g. after this MR is deployed to production and a rollback to the previous version is no longer expected),
   how to verify it, and a reference to the current issue. Show the draft and ask (AskUserQuestion) whether to create
   it. On yes, create it in the current issue's project and link it to the current issue.
