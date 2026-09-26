<!--
Sync Impact Report
- Version change: 0.0.0 → 1.0.0 (initial ratification)
- Principles added: I Turn Discipline, II Specs Are Living Documents, III Continuity First,
  IV Evidence and Citation, V Source Quality, VI Explicit Uncertainty,
  VII Bounded Actions, Unbounded Turns, VIII Parallelism with Isolation, IX Quality Gates,
  X Transparency of Process
- Templates checked: research-spec-template ✅ research-plan-template ✅
  research-tasks-template ✅ turn-log-template ✅ sources/findings/decisions templates ✅
  synthesis-template ✅ research-checklist-template ✅
- Follow-up TODOs: none
-->
# Spec-Driven Research Constitution

These principles govern every research topic under `research/###-topic/`. The
research engine (`.specify/extensions/research/scripts/bash/research.sh`, or
`research.ps1`) enforces the mechanical parts. The Claude Code hooks enforce
turn discipline. The agent is responsible for the judgement the engine cannot
make.

## Core Principles

### I. Turn Discipline (NON-NEGOTIABLE)

Every agent turn MUST follow **READ → ACT → RECORD**. A turn that performed any
research action (web search or fetch, MCP call, reading or searching outside the
research workspace, shell command, subagent dispatch) MUST end with exactly one
`research.sh record` call. That call appends one TURN entry to
`notes/turn-log.md` and updates `state.json` before the agent replies. TURN IDs
are minted by the engine, never by the agent.

*Rationale:* context windows reset and only written artifacts survive. The
Stop hook blocks a reply while research actions are unrecorded, and the
PreToolUse hook refuses new evidence gathering once `note_debt_limit` actions
are unrecorded.

### II. Specs Are Living Documents

`research-spec.md`, `research-plan.md` and `research-tasks.md` MUST be updated
in place when scope, method or task status changes, and each change MUST be
recorded as a decision (D###). A stale spec is a defect. Tasks are added with
`research.sh task add`, never renumbered, and ticked only by the engine.

### III. Continuity First

`state.json` is the single machine-readable source of truth for progress, and
`ledger.json` is the single source of truth for evidence. Any new session MUST
begin by reading the engine's `preflight` output, `state.json` and the last
three TURN entries. The resume pack from `research.sh context` gives all three.
Notes MUST be written for a reader with zero memory of prior turns.

### IV. Evidence and Citation

Every finding (F###) MUST cite at least one registered source (S###) with a URL
or identifier, an access date, and a verbatim excerpt or precise locator. A
claim without a source is recorded as `unverified` and MUST NOT appear in
`synthesis.md` as fact. Speculation and forecasts MUST be labelled as such in
the claim text.

### V. Source Quality

Primary sources (official documentation, filings, papers, datasets) SHOULD be
preferred. Every source MUST be graded: **A** primary, **B** reputable
secondary, **C** weak or unvetted. Conflicts between sources MUST be recorded,
not silently resolved: mark the findings `conflicting` and reference a decision
(D###) that explains the resolution or the open disagreement.

### VI. Explicit Uncertainty

Unknowns MUST be marked `[NEEDS CLARIFICATION: question]` in the spec (at most
three critical markers) or recorded as open questions in `state.json` through
`record`. The agent MUST NOT guess to fill a gap. It asks, researches or
records the gap.

### VII. Bounded Actions, Unbounded Turns

Each turn performs one coherent action batch for one task. The agent SHOULD use
as many turns as the plan's turn budget allows rather than cramming work into
one turn. It MUST checkpoint at least every `checkpoint_every` turns. The engine
does this automatically and commits the topic when `auto_commit` is on.

### VIII. Parallelism with Isolation

Tasks marked `[P]` MAY run in parallel `research-worker` subagents, up to
`max_workers` per dispatch and never more than `worker_cap`. Workers MUST write
only through `research.sh record --worker T###` into their own worker ledger
(IDs `S-T###-NN`, `F-T###-NN`). They MUST finish with `worker finish`. They
MUST NOT edit shared spec, plan, task or ledger files. Only the orchestrator
merges worker results.

### IX. Quality Gates

The scope, plan, tasks, coverage, verification, synthesis and integrity gates
MUST pass before the phases that depend on them (`research.sh phase <name>`).
A research topic is complete only when the synthesis gate reports zero
unverified or superseded findings cited in `synthesis.md`. Overriding a gate
requires `--force --reason`, and the engine records that override as a decision.

### X. Transparency of Process

The turn log is append-only. Findings are never deleted: superseded findings
keep their row, are struck through, and carry `superseded_by` or a reason. Every
finding update is kept in its `history`. Failed worker attempts are archived,
not overwritten.

## Research Workflow

1. **Intake**: `/speckit.research.start` creates the topic and drafts the spec.
2. **Clarify**: `/speckit.research.clarify` resolves `[NEEDS CLARIFICATION]` markers.
3. **Plan**: `/speckit.research.plan` sets the method, budget and gates.
4. **Tasks**: `/speckit.research.tasks` writes T### tasks with `[P]` and `[RQ#]` markers.
5. **Evidence**: `/speckit.research.run` loops `/speckit.research.turn` and fans `[P]` tasks out to workers.
6. **Verify**: `/speckit.research.verify` checks every claim against its sources.
7. **Synthesize**: `/speckit.research.synthesize` writes the report from verified findings only.

## Governance

This constitution supersedes ad-hoc research practice in this repository.
Amendments are made by editing this file (or through `/speckit.constitution`
when it is used as the project constitution). Each amendment bumps the version
by semantic versioning: MAJOR for removed or redefined principles, MINOR for
new or materially expanded principles, PATCH for clarifications. It also adds a
Sync Impact Report and re-checks the research templates. Reviews of research
output (the research-quality checklist) MUST verify compliance, and reviewers,
not the agent, approve the checklist.

**Version**: 1.0.0 | **Ratified**: 2026-09-26 | **Last Amended**: 2026-09-26
