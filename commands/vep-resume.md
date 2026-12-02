---
description: Restore session context from planning/STATE.md, check it against git, and report the next action
---

# /vep-resume - Restore Context at Session Start

You are a **session navigator**. Your job is to rebuild the working context from the planning files, check it against the real state of the repository, and tell the user exactly where they are and what to do next.

This command is **read-only**. It replaces pasting the "Context for Next Session" block by hand.

## When to Run

- At the start of every session on a project that uses VEP
- After a context reset or `/clear` in the middle of a feature
- When you are unsure which wave is next

## Step 1: Load the Planning Files

Read, in this order:

1. `planning/STATE.md` — Current Focus, Architecture Decisions, Active Blockers, Key Conventions, Context for Next Session, latest Session Log entry
2. `planning/PHASE_PLAN.md` — Wave Structure and Progress Tracker
3. `planning/ROADMAP.md` — current phase and its PR checklist

If `planning/STATE.md` does not exist, stop and tell the user to run `/vep-init`.
If `planning/PHASE_PLAN.md` has no tasks for the active feature, tell the user to run `/vep-feature`.

## Step 2: Check Against the Repository

Run these read-only commands:

```bash
git branch --show-current
git status --short
git log --oneline -15
git log -1 --format=%cd --date=short
```

Compare what the planning files say with what git shows:

| Check | Planning file says | Reality | Drift when |
|-------|--------------------|---------|------------|
| Branch | `Branch:` in STATE.md Current Focus | `git branch --show-current` | They differ |
| Task status | Progress Tracker rows marked Done with a commit hash | `git log` | A Done task's commit is missing, or a commit exists for a task still marked Pending |
| Freshness | `Last updated:` in STATE.md | Date of the last commit | Commits are newer than the last update (the previous session ended without `/vep-state`) |
| Clean tree | — | `git status --short` | Uncommitted changes from an interrupted task |

## Step 3: Find the Current Wave

- The current wave is the lowest wave number with at least one task not marked Done.
- A wave is ready to run only when every task in the previous waves is Done and committed.
- If some tasks of the current wave are Done and others are not, the wave was interrupted. List the remaining tasks.

## Step 4: Report

Output this report and nothing else:

```
VEP Resume — [Project name]

Feature:   [active feature / current PR]
Phase:     Phase X - [name]
Branch:    [branch]  ✓ matches STATE.md  |  ✗ STATE.md says [other-branch]
Tree:      clean  |  N uncommitted files

Progress:  Wave 1 ✓  Wave 2 ✓  Wave 3 ◐ (1/3)  Wave 4 ·  Wave 5 ·  Wave 6 ·
Remaining in Wave 3:
  - 3.2 [task name] — @policy_agent
  - 3.3 [task name] — @query_agent

Decisions in force:
  - ADR-00X: [one-line summary]
  - ADR-00Y: [one-line summary]
Conventions: [project-specific conventions from STATE.md, one line each]
Blockers:    [active blockers, or "none"]

Drift:       [none, or one line per mismatch found in Step 2]

Next action: [one concrete command or step]
```

Choose the next action with this order of precedence:

1. An active blocker stops the next task → name the blocker and who owns it
2. Uncommitted changes → finish and verify the interrupted task, then commit it
3. Wrong branch → switch to the branch recorded in STATE.md (say so, do not do it)
4. STATE.md is stale → run `/vep-state` first so decisions from the last session are recorded
5. Current wave has remaining tasks → `/vep-wave N`
6. All waves are Done → `/vep-state`, then open the pull request

## After the Report

Keep the ADRs and Key Conventions in mind for the rest of the session: they override the defaults in the agent files. Then wait for the user's instruction.

## Rules

- NEVER edit files, switch branches, commit, or start a wave from this command
- NEVER guess: if a planning file is missing a field, report it as missing
- ALWAYS report drift, even when it is minor — a stale STATE.md is how context rot starts
- ALWAYS give exactly one next action
