# Engram research notes — what this fork contributed

This repository was read as a **research input** for building *Engram*, a
local-first agentic application with OS-inspired tiered memory. Nothing here was
modified: that research phase was explicitly read-only, and this file is the only
change on this branch.

The application lives in `Cazador0/mem0` at `examples/engram/`, branch
`claude/agentic-framework-research-7yr94s`. Full architecture:
`examples/engram/docs/HANDOFF-SPEC.md`.

This repo contributed **governance**: how an agent is held to written principles
without those principles being quietly diluted.

## What was harvested, and where it landed

| Pattern found here | Source read | Where it is in Engram |
|---|---|---|
| **Constitution + gates, justify-or-fix** — a semver'd principles document loaded into every planning run; plans pass a Constitution Check gate; violations are either removed or explicitly justified, never silently accepted | `templates/plan-template.md`, `templates/commands/constitution.md` | `examples/engram/constitution.md` (7 principles, semver'd, ratified/amended footer) plus `src/orchestration/gates.ts`. The gate runs **in code**: `propose_plan` carries `gate_results: [{principle, pass, justification?}]`, and `executeStep` rejects an unjustified failure — or one naming a principle that is not in `constitution.md` — back to the model as an `ok:false` tool_response |
| **Marker-delimited managed region holding a POINTER, never a copy**, with upsert handling all four corruption states | `src/specify_cli/integrations/base.py:468-481` | Spec §8(d–e), and realized in `src/bootstrap.ts` — the read-only `constitution` core block contains only version + digest + an instruction to read the file. The prompt lists principle *titles* so gates can name them, but the constitution body is never inlined |
| **`[NEEDS CLARIFICATION]` budgeted-uncertainty protocol** — mark ambiguity with typed markers instead of guessing, under a hard budget, prioritized scope > security > UX > technical | `templates/commands/specify.md`, `templates/commands/clarify.md` | The `needs_clarification` intent: max 3 markers, each with 2–5 options, a recommended choice, and an `impact` enum of exactly `scope \| security \| ux \| technical` |
| **Deterministic scripts do the mechanics; the LLM gets JSON** — filesystem/git/numbering logic never runs in the model's head | `scripts/bash/common.sh`, `scripts/bash/create-new-feature.sh` | The same division: integer refs are minted and resolved in code (`buildRefMap`), scope is applied structurally by the stores, dedup is an xxHash64 comparison, and retrieval is pre-fetched deterministically. The model chooses *what* to do, never computes identity |
| **Checkpointed run state with PAUSED gates that park instead of failing** when no human is attached | `src/specify_cli/workflows/engine.py`, `workflows/steps/gate/__init__.py` | The event log *is* the checkpoint, and `break`-class intents park the thread durably. A gated `memory_delete` records the call, breaks, and is replayed verbatim on approval |
| **Verified end-to-end workflow shape** `specify → gate → plan → tasks → implement` with `on_reject: abort` | `workflows/speckit/workflow.yml` | The reference for wiring gates into a planning phase, now implemented via `propose_plan` |

## Considered and deliberately not adopted

- **Hash-manifest file ownership** (`src/specify_cli/integrations/manifest.py`) —
  sha256 per installed file so upgrades skip user-modified ones. Excellent, and
  the right design for a CLAUDE.md *generator*; Engram's CLAUDE.md is currently
  hand-maintained, so there is nothing to own yet. Recorded in the spec's roadmap
  rather than half-built.
- **Task grammar with `[P]`/`[US1]` labels and a story-phased DAG**
  (`templates/tasks-template.md`) — Engram's unit of work is a thread, not a
  task file; the parallel-safety marker has no analogue when every loop entry is
  serialized behind a per-thread lock.
- **The whitelist expression sandbox** (`src/specify_cli/workflows/expressions.py`)
  — a genuinely good ~300-line answer to "templating without `eval`", but Engram
  has no user-authored templates to evaluate.
- **Layered template resolution with replace/prepend/append/wrap strategies**
  and **checklists as "unit tests for English"** — both presuppose a document
  pipeline Engram does not have.

## One thing worth stealing back

Spec-kit's gate discipline assumes a human reads the justification. Engram's
version is machine-checked in `evaluateGateResults`, which also rejects gates
citing principles that do not exist — the failure mode where a model grades
itself against a rule nobody wrote.

## Reading the result

Memory tiering, extraction and scoring come from mem0; the loop from
12-factor-agents; the storage substrate from bun; subagent discipline from
BMAD-METHOD. `HANDOFF-SPEC.md` §2 attributes every pattern to its source.
