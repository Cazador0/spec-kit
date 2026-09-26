---
description: "Rebuild context from state.json and the turn log after a reset"
scripts:
  sh: .specify/extensions/research/scripts/bash/research.sh
  ps: .specify/extensions/research/scripts/powershell/research.ps1
---

# Resume Research

## User Input

```text
$ARGUMENTS
```

The input may name a topic: an id such as `001-vector-db`, a number such as `1`, or a path.

## Engine

The research engine is `{SCRIPT}` (same `--flags` in Bash and PowerShell; prints JSON).

- It owns IDs, state and the ledger. Never edit engine-owned files by hand.
- Pipe JSON with a heredoc (Bash) or a here-string (PowerShell).

## Steps

1. **Select the topic.**
   - If the user named one, run `{SCRIPT} --dir "<topic>" activate`.
   - Otherwise run `{SCRIPT} list`. Pick the `*` (active) topic, or else the most recently updated topic that is not complete, and run `{SCRIPT} --dir "<id>" activate`.
   - If several candidates are plausible, ask the user which one.
2. **Rehydrate.** Run `{SCRIPT} context` and read it fully (state summary plus the last TURN entries), then read the `CONSTITUTION` path from `{SCRIPT} preflight`.
   - A SessionStart hook may already have injected this context. Reading it again is cheap.
3. **Recover orphans** (workers from a previous session have no live subagent):
   - For each `RUNNING_WORKERS` task, inspect `workers/T###-ledger.json`.
     - If it has sources: `{SCRIPT} worker finish T### --input -` with `{"summary": "Recovered after session reset; partial results", "status": "partial"}`. It is then merged in the next turn.
     - If it is empty: finish with `{"status": "failed", "summary": "Lost in session reset"}`. The task becomes ready again.
   - If `TOOL_CALLS_SINCE_NOTE` > 0, the previous session left research unrecorded. Record a recovery turn, `"intent": "Recover unrecorded work after reset"`, with whatever the turn log and ledger show was learned. Do not invent facts.
4. **Smoke test:** run `{SCRIPT} check --gate integrity` and report any issue.
5. Record a turn only if steps 3 or 4 changed anything.

## Report

- Topic, phase, TURN position, next task, open questions, and any recovered workers or violations.
- **Next:** the command for the current phase:
  - evidence → `/speckit.research.run`
  - verify → `/speckit.research.verify`
  - synthesis → `/speckit.research.synthesize`
  - Claude Code skills use `/speckit-research-*`.
