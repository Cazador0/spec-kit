---
description: "Generate research-tasks.md with [P] and [RQ#] markers"
scripts:
  sh: .specify/extensions/research/scripts/bash/research.sh
  ps: .specify/extensions/research/scripts/powershell/research.ps1
---

# Generate Research Tasks

## User Input

```text
$ARGUMENTS
```

Consider the user input before proceeding (if not empty).

## Engine

The research engine is `{SCRIPT}` (same `--flags` in Bash and PowerShell; prints JSON).

- It owns IDs, state and the ledger. Never edit engine-owned files by hand.
- Pipe JSON with a heredoc (Bash) or a here-string (PowerShell).

## Steps

1. Run `{SCRIPT} preflight`. Parse `SPEC`, `PLAN` and `TASKS`.
2. Run `{SCRIPT} phase tasks`, which requires the scope and plan gates. On `error`, report its `details` and stop.
3. Read `SPEC` and `PLAN`. Then run `{SCRIPT} scaffold tasks` and **rewrite `TASKS` completely** from the plan.
4. **Format.** Use exactly one line per task:
   `- [ ] T### [P] [RQ#] Description → output (depends on T###, T###)`
   - Group tasks under `## Phase N: <Name>` headings: Setup, Evidence (one or more phases), Verification, Synthesis.
     - Tasks under headings that contain "Verification" or "Synthesis" are excluded from the evidence loop.
   - **Numbering:**
     - Number with gaps per RQ (T010–T019 for RQ1, T020–T029 for RQ2 …).
     - Use T001–T009 for setup and Phase 0 unknowns, T090–T098 for verification, and T099 for synthesis.
   - `[P]`:
     - Mark a task `[P]` only when it uses independent sources and has no open dependency. A `[P]` task **must** carry `[RQ#]`.
     - A worker handles it end to end, so size it at 1–3 turns of work.
   - For each RQ with `[P]` tasks, add one merge/reconcile task that `depends on` them.
   - Add one task per Phase 0 unknown: "Research <unknown> for <topic>".
   - Add a verification task (T090) and a synthesis task (T099).
5. **Gate:** run `{SCRIPT} check --gate tasks` and fix until `PASS` is `true`. Run `{SCRIPT} task list` and confirm that `NEXT_TASK` and `READY_PARALLEL` look right.
6. Run `{SCRIPT} phase evidence`.
7. Record the turn:

   ```bash
   {SCRIPT} record --input - <<'EOF'
   {"turn": {"task": "none", "intent": "Generate research tasks", "actions": ["write research-tasks.md"],
             "learned": [], "next": "<NEXT_TASK> — <first action>"}}
   EOF
   ```

## Report

- Task counts per phase, the number of `[P]` tasks, `NEXT_TASK` and `READY_PARALLEL`.
- **Next:**
  - `/speckit.research.run` (loop) or `/speckit.research.turn` (one step).
  - Claude Code skills: `/speckit-research-run` / `/speckit-research-turn`.
