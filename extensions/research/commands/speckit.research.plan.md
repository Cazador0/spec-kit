---
description: "Produce research-plan.md: method, sources, budget and gates"
scripts:
  sh: .specify/extensions/research/scripts/bash/research.sh
  ps: .specify/extensions/research/scripts/powershell/research.ps1
---

# Plan the Research

## User Input

```text
$ARGUMENTS
```

Consider the user input before proceeding (if not empty). It may constrain budget, sources or tools.

## Engine

The research engine is `{SCRIPT}` (same `--flags` in Bash and PowerShell; prints JSON).

- It owns IDs, state and the ledger. Never edit engine-owned files by hand.
- Pipe JSON with a heredoc (Bash) or a here-string (PowerShell).

## Steps

1. Run `{SCRIPT} preflight`. Parse `SPEC`, `PLAN`, `CONSTITUTION`, `TURN_BUDGET` and `STATUS`. Stop if `STATUS` is not `active`.
2. Run `{SCRIPT} phase plan`, which requires the scope gate. If it returns `error`, report its `details` and suggest `/speckit.research.clarify`, then stop.
3. Read `SPEC` and the constitution.
4. Run `{SCRIPT} scaffold plan` to create `PLAN` from the template, then fill every `[FILL: ...]`:
   - **Source strategy per RQ**, in priority order: official documentation, papers, filings, datasets, reputable secondary sources, then everything else.
   - **Tools actually available in this session**: web search and fetch, local files, MCP servers. Do not plan around tools you do not have.
   - **Turn budget**: use `TURN_BUDGET` unless the user asked otherwise. Keep the configured checkpoint cadence.
   - **Parallel workers**:
     - 1–2 for narrow questions, 3–5 for broad landscape scans. Never exceed `worker_cap`.
     - Multi-agent runs cost many times more tokens than a single agent, so scale workers with complexity.
   - **Constitution Check**:
     - Tick each item you have actually satisfied.
     - If `.claude/settings.json` has no research hooks, leave Art. I unticked and write "instructions-only mode".
   - **Phase 0**: turn every remaining `[NEEDS CLARIFICATION]` into an unknown with a way to resolve it.
   - **Phase 1**: per RQ, the queries, sources and expected artifacts.
   - **Risks & Deviations**: justify any exception to the constitution.
5. **Gate:** run `{SCRIPT} check --gate plan` and fix until `PASS` is `true`.
6. Record the turn, with one decision per method choice that could be questioned later (e.g. "exclude vendor blogs for RQ2"):

   ```bash
   {SCRIPT} record --input - <<'EOF'
   {"decisions": [{"decision": "<method choice>", "alternatives": "<rejected option>", "rationale": "<why>", "affects": "research-plan.md"}],
    "turn": {"task": "none", "intent": "Plan the research", "actions": ["draft research-plan.md"],
             "learned": [], "next": "tasks"}}
   EOF
   ```

## Report

- Plan path, source strategy summary, budget, worker count, and gate status.
- **Next:** `/speckit.research.tasks` (Claude Code skills: `/speckit-research-tasks`).
