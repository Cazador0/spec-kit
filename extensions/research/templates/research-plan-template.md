# Research Plan: [TOPIC]

**Research ID**: [###-topic] | **Date**: [DATE] | **Spec**: research-spec.md

<!--
  Filled in by the research plan command. Replace every [FILL: ...] marker; the
  plan gate fails while any remain or while the Constitution Check is missing.
-->

## Summary

[FILL: two or three sentences covering the research questions and the approach]

## Method Context

- **Source strategy**: [FILL: where evidence comes from, in priority order]
- **Tools**: [FILL: e.g. WebSearch, WebFetch, Read over a local corpus, MCP servers]
- **Turn budget**: [FILL: N] turns (config `turn_budget`), checkpoint every [FILL: M] turns
- **Parallel workers**: [FILL: K] (at most `worker_cap`; scale with question complexity, 3-5 for broad scans)
- **Grading rubric**: A = primary (official docs, filings, papers, datasets) · B = reputable secondary · C = weak or unvetted

## Constitution Check

*GATE: must pass before evidence gathering starts. Re-check after the task list exists.*

- [ ] Art. I Turn discipline: enforcement hooks installed (`research.sh setup --claude`) or instructions-only mode acknowledged
- [ ] Art. III Continuity: state.json and turn log present; resume procedure understood
- [ ] Art. IV Evidence: every finding cites at least one registered source with a verbatim excerpt
- [ ] Art. V Source quality: grading rubric above; conflicts are recorded as decisions
- [ ] Art. VII Budget: turn budget and checkpoint cadence set
- [ ] Art. VIII Parallelism: [P] tasks are independent; worker count within the cap
- [ ] Art. IX Gates: scope, coverage, verification and synthesis gates listed below

## Phase 0: Unknowns → research tasks

<!-- One task per [NEEDS CLARIFICATION] left in the spec: "Research {unknown} for {topic}". -->

- [FILL: unknown → how it will be resolved, or "None"]

## Phase 1: Evidence gathering

[FILL: for each RQ, the queries, sources and expected artifacts]

## Phase 2: Verification

Verify every F### against the excerpts of its cited sources. Resolve conflicts
or record them as decisions (D###). Supersede, never delete (Article X).

## Phase 3: Synthesis

Write synthesis.md from verified findings only (Article IV).

## Gates

| Gate | Passes when | Check |
|------|-------------|-------|
| Scope | spec has RQs and success criteria, at most 3 clarification markers, no [FILL] | `research.sh check --gate scope` |
| Coverage | each RQ has ≥1 verified finding and ≥ `min_sources_per_rq` distinct sources | `research.sh check --gate coverage` |
| Verification | no unverified live findings; conflicts reference decisions | `research.sh check --gate verification` |
| Synthesis | synthesis cites only verified findings; no [UNVERIFIED] | `research.sh check --gate synthesis` |

## Risks & Deviations

<!-- Justify any exception to the constitution here and record it as a decision. -->

| Deviation | Why needed | Simpler alternative rejected because |
|-----------|------------|--------------------------------------|
