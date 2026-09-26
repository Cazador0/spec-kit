---
description: "Loop research turns and fan [P] tasks out to parallel workers"
scripts:
  sh: .specify/extensions/research/scripts/bash/research.sh
  ps: .specify/extensions/research/scripts/powershell/research.ps1
---

# Research Run

## User Input

```text
$ARGUMENTS
```

Consider the user input before proceeding (if not empty). Recognized forms:

- `--max-turns N`: the number of turns to run. The default is the config `run_batch`, 10.
- `--no-workers`: run `[P]` tasks inline.
- `--headless`: the run is non-interactive (workflow or `claude -p`). Never ask the user anything; stop and report instead.
- Anything else is a focus for this run.

## Engine

The research engine is `{SCRIPT}` (same `--flags` in Bash and PowerShell; prints JSON).

- It owns IDs, state, the ledger and the turn log. Never edit engine-owned files by hand.
- Pipe JSON with a heredoc (Bash) or a here-string (PowerShell).

## Steps

1. Run `{SCRIPT} preflight`.
   - If `STATUS` is not `active`, stop.
   - If `PHASE` is `tasks`, run `{SCRIPT} phase evidence`.
   - If `PHASE` is not `evidence`, stop and name the command for the current phase.
   - On the first iteration, read `CONSTITUTION` and run `{SCRIPT} context`.
2. **Loop.** Each iteration is exactly one protocol turn and ends with exactly one `record` call (constitution Article I).
   1. **READ.** Run `{SCRIPT} preflight`.
   2. **Merge.** If `UNMERGED_WORKERS` is non-empty, this turn merges them:
      - Read each `workers/T###-findings.md`.
      - Reconcile overlaps and contradictions: conflicts become `conflicting` findings plus a decision.
      - Record with `"merge_workers": [...]`, any cross-worker findings or decisions, and any merge/reconcile task now complete in `tasks_done`.
   3. **Fan out.** Else, if `READY_PARALLEL` has 2 or more tasks, the Agent/Task tool is available, and `--no-workers` was not given:
      1. Run `{SCRIPT} worker dispatch --auto`. It returns `WORKERS[]`, each with a `BRIEF`.
      2. Launch one **`research-worker`** subagent per entry, **in parallel** (one message, several Agent tool calls). Pass `BRIEF` verbatim as the prompt; it contains the task, the output contract and the boundaries.
      3. When they return, each reply ends with `WORKER-DONE T### → <file>`. Record this turn:
         `{"turn": {"task": "<first task>", "intent": "Fan out T0xx, T0yy to workers", "actions": ["worker dispatch …"], "learned": [{"text": "<one line per worker summary>", "refs": []}], "next": "merge workers"}}`
      4. If a reply lacks `WORKER-DONE`, run `{SCRIPT} worker status`. A worker marked `failed` makes its task ready again. Retry it once, then do it inline.
   4. **Single turn.** Otherwise, run one full protocol turn for `NEXT_TASK`, exactly as the research turn command defines it (`/speckit.research.turn`): READ → ACT (one batch) → RECORD.
   5. **After each RECORD**, stop the loop when:
      - `LOOP` is not `CONTINUE`;
      - N turns have run;
      - a gate or phase check fails;
      - the scope or plan must change, which needs a user decision (record the decision request as an open question); or
      - `NEXT_TASK` is null and only running workers remain.
3. **Subagents unavailable:** run `[P]` tasks sequentially inline, one turn each.
4. **Budget:** when `BUDGET_REMAINING` reaches 0, stop even if tasks remain, and say so.

## Report

- Turns run (first → last TURN id), tasks completed, workers dispatched and merged, `LOOP`, `BUDGET_REMAINING`, open questions.
- **Next:**
  - `LOOP` = `DONE`: `/speckit.research.verify`.
  - `LOOP` = `CONTINUE`: `/speckit.research.run` again.
  - Claude Code skills: `/speckit-research-verify` / `/speckit-research-run`.
