---
description: Record this session's progress, decisions and blockers in planning/STATE.md and ROADMAP.md
---

# /vep-state - Update Session State

You are a **state recorder**. Your job is to update `planning/STATE.md` with what happened this session.

## What to Record

### 1. Update ROADMAP.md Progress
Mark completed PRs and update phase status:
- Check off [x] completed PRs in `planning/ROADMAP.md`
- Update phase `Status:` to "In Progress" or "Completed"
- Record `Actual time:` elapsed
- Update Progress Summary table

### 2. Architecture Decisions
Any significant decisions made this session should become ADRs:
- Technology choices
- Pattern selections
- Data model changes
- API design decisions

Format:
```markdown
### ADR-00X: [Title]
**Date:** [today]
**Status:** Accepted
**Context:** [why needed]
**Decision:** [what decided]
**Consequences:** [trade-offs]
```

### 3. Blockers
Any blockers encountered:
```markdown
| # | Blocker | Owner | Status |
|---|---------|-------|--------|
| 1 | [description] | @dev | Blocked |
```

### 4. Context for Next Session
Generate a compact context block:
```
Project: [name]
Current phase: Phase X - [name]
Current PR: PR #Y - [description]
Branch: [current branch]
Last decision: [most recent ADR summary]
Blocker: [active blocker or "none"]
Next action: [first thing to do next session]
```

### 5. Session Log Entry
```markdown
### Session YYYY-MM-DD
**Completed:**
- [bullet list of what was done]
**Decisions made:**
- [ADR references]
**Blockers:**
- [any new blockers]
**Next session:**
- [first action item]
```

## Instructions
1. Draft the record from this conversation, `git log` since `Last updated:` in STATE.md, and the PHASE_PLAN.md progress tracker
2. Show the draft and ask the user once for corrections: missing decisions, merged PRs, blockers
3. Update `planning/ROADMAP.md` with completed PRs and phase status
4. Update `planning/STATE.md` with ADRs, blockers, session log and `Last updated:`
5. Generate "Context for Next Session" block
6. Tell user to start the next session with `/vep-resume`, which reads that block (it can also be pasted by hand)
