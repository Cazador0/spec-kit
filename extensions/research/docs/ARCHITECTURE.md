# Spec-Driven Research — Architecture and Engine Contract

This document is the contract shared by every layer of the research framework:
the Bash engine (`scripts/bash/research.sh`), its PowerShell port
(`scripts/powershell/research.ps1`), the Spec Kit command files, the Claude Code
hooks, the Spec Kit workflow, and the Claude Agent SDK runner. When they
disagree, this file wins; change it first.

## 1. Layers

```text
┌──────────────────────────────────────────────────────────────────────────┐
│ 5. Orchestration   workflows/research/workflow.yml  (Spec Kit engine)    │
│                    runner/  (Claude Agent SDK: lead + parallel workers)  │
├──────────────────────────────────────────────────────────────────────────┤
│ 4. Enforcement     Claude Code hooks → `research.sh hook <event>`        │
│                    PostToolUse counter · PreToolUse note-debt guard ·    │
│                    Stop gate · SubagentStop worker gate ·                │
│                    SessionStart re-inject · PreCompact checkpoint        │
├──────────────────────────────────────────────────────────────────────────┤
│ 3. Protocol        commands/speckit.research.*.md  (what the agent does) │
│                    memory/research-constitution.md (why; Articles I–X)   │
├──────────────────────────────────────────────────────────────────────────┤
│ 2. Engine          research.sh / research.ps1  (identity, validation,    │
│                    rendering, state machine, gates — never the model)    │
├──────────────────────────────────────────────────────────────────────────┤
│ 1. Artifacts       research/###-topic/  state.json · ledger.json ·       │
│                    notes/turn-log.md · *.md views · workers/             │
└──────────────────────────────────────────────────────────────────────────┘
```

The division of labour is fixed: **the model decides what to record; the engine
decides identity** (S###/F###/D###/T###/TURN-#### IDs), validates references,
renders Markdown views, advances state, and evaluates gates. Every engine
subcommand that an agent calls prints JSON on stdout.

## 2. Topic layout

```text
research/001-vector-db-landscape/
├── research-spec.md        WHAT/WHY: research questions (RQ#), scope, success criteria
├── research-plan.md        HOW: method, source strategy, budget, gates
├── research-tasks.md       T### checklist with [P] markers, grouped by "## Phase N: …"
├── state.json              machine state (source of truth for progress)   [engine-owned]
├── ledger.json             sources, findings, decisions (source of truth)   [engine-owned]
├── sources.md              rendered from ledger.json — do not edit           [engine-owned]
├── findings.md             rendered from ledger.json — do not edit           [engine-owned]
├── decisions.md            rendered from ledger.json — do not edit           [engine-owned]
├── notes/turn-log.md       append-only TURN entries                          [engine-owned]
├── workers/T010-ledger.json   worker-local ledger (S-T010-01, F-T010-01)     [engine-owned]
├── workers/T010-findings.md   rendered on `worker finish`                    [engine-owned]
├── checklists/research-quality.md   reviewer-owned checklist
└── synthesis.md            final report
```

The topic root defaults to `research/` (config `research_root`). Topics are
numbered independently of `specs/` so they never collide with SDD features.
`.specify/research/active.json` points at the active topic:

```json
{ "research_dir": "research/001-vector-db-landscape", "activated_at": "2026-09-26T12:00:00Z" }
```

Hooks do nothing unless this pointer exists **and** the topic's
`state.status` is `active`. `research.sh pause` removes the pointer.

## 3. `state.json`

```json
{
  "schema": "speckit-research/state@1",
  "research_id": "001-vector-db-landscape",
  "topic": "Vector database landscape 2026",
  "created_at": "2026-09-26T12:00:00Z",
  "updated_at": "2026-09-26T13:10:00Z",
  "status": "active",
  "phase": "evidence",
  "turn": 17,
  "last_turn_at": "2026-09-26T13:10:00Z",
  "next_task": "T012",
  "open_questions": ["Does X publish recall benchmarks?"],
  "last_checkpoint": "TURN-0010",
  "tool_calls_since_note": 0,
  "stop_blocks": 0,
  "workers": {
    "T010": { "status": "merged", "dispatched_at": "…", "finished_at": "…", "merged_at": "…" }
  },
  "gates": { "scope": "pass", "plan": "pass", "tasks": "pass",
             "coverage": "pending", "verification": "pending",
             "synthesis": "pending", "integrity": "pending" },
  "violations": [ { "at": "…", "kind": "unrecorded-turn", "detail": "3 tool calls" } ]
}
```

| Field | Values |
|---|---|
| `status` | `active` · `paused` · `blocked` · `complete` |
| `phase` | `intake` → `clarify` → `plan` → `tasks` → `evidence` → `verify` → `synthesis` → `complete` |
| `workers.*.status` | `running` → `done` → `merged` (or `failed`) |
| `gates.*` | `pending` · `pass` · `fail` |

Only the engine writes `state.json`. Counters (`turn`, `tool_calls_since_note`,
`stop_blocks`) are never edited by the model.

## 4. `ledger.json`

```json
{
  "schema": "speckit-research/ledger@1",
  "sources": [
    { "id": "S001", "title": "Official docs", "url": "https://…", "type": "docs",
      "grade": "A", "accessed": "2026-09-26", "excerpt": "verbatim quote or locator",
      "turn": "TURN-0003", "origin": null }
  ],
  "findings": [
    { "id": "F001", "claim": "…", "sources": ["S001", "S004"], "confidence": "high",
      "status": "verified", "rq": "RQ1", "turn": "TURN-0004", "note": "",
      "superseded_by": null, "decision": null, "origin": null }
  ],
  "decisions": [
    { "id": "D001", "date": "2026-09-26", "decision": "…", "alternatives": "…",
      "rationale": "…", "affects": "research-plan.md", "turn": "TURN-0002" }
  ]
}
```

| Field | Values / rule |
|---|---|
| `sources[].type` | `docs` `paper` `dataset` `filing` `repo` `news` `blog` `forum` `interview` `other` |
| `sources[].grade` | `A` primary · `B` reputable secondary · `C` weak (Article V) |
| `findings[].confidence` | `high` · `medium` · `low` |
| `findings[].status` | `verified` · `unverified` · `conflicting` · `superseded` |
| citation rule | a finding with zero sources is forced to `unverified` (Article IV) |
| dedup rule | a source whose URL already exists returns the existing ID (`duplicate: true`) |
| supersede rule | findings are never deleted; `superseded` requires `superseded_by` or a `note` (Article X) |

Worker ledgers (`workers/T###-ledger.json`) have the same shape with IDs
`S-T###-NN` / `F-T###-NN` and no decisions.

## 5. Engine CLI

Invocation: `research.sh <command> [args]` (Bash) or `research.ps1 <command>
[args]` (PowerShell). **Both accept the same GNU-style flags** (`--title`,
`--json`, …), so command files can be written once. Global flag:
`--dir <path>` targets a topic explicitly (otherwise: `SPECKIT_RESEARCH_DIR`
env → active pointer → most recently updated topic).

| Command | Purpose | Output |
|---|---|---|
| `create --topic T [--short-name S]` | new `research/###-slug/`, spec, state, ledger, views; activates | JSON paths |
| `preflight` | READ step: resolve + activate topic, summarize state | JSON (below) |
| `record [--worker T###] --input <file\|->` | RECORD step: atomic ledger + tasks + turn + state update | JSON |
| `source add …` / `finding add …` / `finding update F### …` / `decision add …` | fine-grained ledger edits (no turn entry) | JSON |
| `task done T###…` / `task add --phase P --desc D [--parallel] [--rq RQ#] [--depends T###]` / `task list` | task checklist ops (append-only adds) | JSON |
| `phase <name> [--force --reason R]` | gated phase transition (Article IX) | JSON |
| `worker dispatch T###…` | mark running, create worker ledger, emit briefs | JSON |
| `worker finish T### --input <file\|->` | render worker findings file, mark done | JSON |
| `worker merge T###…\|--all` | re-mint worker IDs into main ledger, mark task done | JSON |
| `worker status` | list workers | JSON |
| `check [--gate G] [--strict]` | evaluate gates (`scope plan tasks coverage verification synthesis integrity all`) | JSON |
| `status [--json]` | progress summary | text / JSON |
| `context [--turns N] [--format md\|hook]` | resume pack (state + last N TURN entries) | Markdown / hook JSON |
| `loop-status [--json]` | `CONTINUE` `DONE` `BUDGET` `BLOCKED` `PAUSED` `NONE` (always exit 0) | token |
| `render` | regenerate `sources.md`, `findings.md`, `decisions.md` | JSON |
| `checkpoint [--reason R]` | mark checkpoint; git-commit topic if `auto_commit` | JSON |
| `list [--json]` | all topics | text / JSON |
| `activate [--dir D]` / `pause` | set / clear the active pointer | JSON |
| `setup [--claude] [--constitution] [--shell sh\|ps] [--allow-headless] [--uninstall]` | install research constitution, Claude hooks, worker agent | JSON |
| `hook <event>` | Claude Code hook entrypoint (stdin = hook JSON) | hook JSON |

Errors print `{"error": "…", "details": [...]}` on stdout and exit non-zero,
so an agent can read and correct them. Nothing is written when validation fails.

### 5.1 `preflight` output

```json
{
  "RESEARCH_ID": "001-vector-db-landscape",
  "RESEARCH_DIR": "/abs/research/001-vector-db-landscape",
  "SPEC": "…/research-spec.md", "PLAN": "…/research-plan.md", "TASKS": "…/research-tasks.md",
  "STATE": "…/state.json", "LEDGER": "…/ledger.json", "TURN_LOG": "…/notes/turn-log.md",
  "SYNTHESIS": "…/synthesis.md", "CONSTITUTION": ".specify/memory/research-constitution.md",
  "STATUS": "active", "PHASE": "evidence",
  "TURN": 17, "NEXT_TURN_ID": "TURN-0018", "TURN_BUDGET": 200, "BUDGET_REMAINING": 183,
  "NEXT_TASK": "T012", "NEXT_TASK_LINE": "- [ ] T012 [RQ1] Merge …",
  "READY_PARALLEL": ["T020", "T021"], "RUNNING_WORKERS": ["T010"],
  "TOOL_CALLS_SINCE_NOTE": 0, "NOTE_DEBT_LIMIT": 12,
  "CHECKPOINT_DUE": false, "OPEN_QUESTIONS": [], "GATES": { "…": "…" },
  "COUNTS": { "sources": 23, "findings": 31, "decisions": 3, "tasks_done": 9, "tasks_total": 14 }
}
```

### 5.2 `record` payload (one call per turn)

```json
{
  "sources":   [ { "key": "a", "title": "…", "url": "https://…", "type": "docs",
                   "grade": "A", "excerpt": "…", "accessed": "2026-09-26" } ],
  "findings":  [ { "key": "f1", "claim": "…", "sources": ["a", "S003"],
                   "confidence": "high", "rq": "RQ1", "status": "verified" } ],
  "finding_updates": [ { "id": "F004", "status": "superseded", "superseded_by": "f1",
                         "note": "replaced by newer benchmark" } ],
  "decisions": [ { "decision": "…", "rationale": "…", "alternatives": "…", "affects": "…" } ],
  "merge_workers": ["T010", "T011"],
  "tasks_done": ["T012"],
  "open_questions": ["…"],
  "turn": {
    "task": "T012",
    "intent": "…",
    "actions": ["WebSearch: \"…\"", "WebFetch: https://…"],
    "learned": [ { "text": "…", "refs": ["f1", "a"] } ],
    "next": "T013 — fetch the vendor changelog"
  }
}
```

- `key`s are payload-local handles; the engine replaces them with minted IDs
  everywhere (`findings[].sources`, `finding_updates[].superseded_by`,
  `turn.learned[].refs`). References may also use existing IDs.
- Validation happens before any write: unknown refs, missing required fields,
  bad enums, or unknown task IDs reject the whole payload.
- On success the engine appends `TURN-{n+1}` to `notes/turn-log.md` (with the
  files it actually changed), sets `tool_calls_since_note = 0`,
  `stop_blocks = 0`, recomputes `next_task`, re-renders views, and
  checkpoints every `checkpoint_every` turns (git commit if `auto_commit`).
- `turn` is optional only when `--worker` is given (worker records are logged
  in the worker ledger, not the main turn log).

Output: `{ "TURN_ID": "TURN-0018", "TURN": 18, "MINTED": {"a": "S034", "f1": "F021"},
"ADDED": {...}, "TASKS_DONE": ["T012"], "NEXT_TASK": "T013", "CHECKPOINT": false,
"COMMITTED": false, "BUDGET_REMAINING": 182, "LOOP": "CONTINUE" }`.

## 6. Phases and gates (Article IX)

| Enter phase | Requires gate(s) |
|---|---|
| `clarify`, `plan` | `scope` — spec exists, ≥1 `RQ#`, ≤3 `[NEEDS CLARIFICATION` markers, has Success Criteria |
| `tasks` | `plan` — plan exists, has a Constitution Check, no `[TOPIC]`/`[DATE]` placeholders |
| `evidence` | `tasks` — ≥1 `T###` task line |
| `verify` | all evidence tasks done and no `running` workers |
| `synthesis` | `coverage` (each RQ has ≥1 verified finding and ≥`min_sources_per_rq` distinct sources) and `verification` (no `unverified` findings outside superseded; every cited source has URL, accessed date and excerpt) |
| `complete` | `synthesis` (synthesis cites only verified/conflicting findings, no `[UNVERIFIED]`, no placeholders) and `integrity` (TURN ids contiguous, all refs resolve, all workers merged or failed) |

Evidence tasks are tasks under any `## Phase` heading that does not mention
"Verification" or "Synthesis". `phase <name> --force --reason R` bypasses a
gate and records a decision (`D###`) — deviations are always written down.

## 7. Enforcement hooks (Claude Code)

| Event | Matcher | Behaviour |
|---|---|---|
| `PostToolUse` | `^(WebSearch\|WebFetch\|Read\|Grep\|Glob\|Bash\|PowerShell\|Agent\|Task)$\|^mcp__` | +1 `tool_calls_since_note` for research actions; ignores engine calls and reads of the topic or `.specify/` |
| `PreToolUse` | `^(WebSearch\|WebFetch)$\|^mcp__` | deny when `tool_calls_since_note ≥ note_debt_limit`: "record a TURN first" |
| `Stop` | — | `decision: block` while `tool_calls_since_note > 0`; after `max_stop_blocks` consecutive blocks it lets the turn end and records a violation |
| `SubagentStop` | `research-worker` | blocks a worker that has not run `worker finish` (task identified from `RESEARCH-WORKER-TASK: T###` in its transcript) |
| `SessionStart` | `startup\|resume\|clear\|compact` | injects `context --format hook` (state + last 3 TURNs + next task) |
| `PreCompact` | — | `checkpoint --reason pre-compact`, notes pending unrecorded calls in the turn log |

All hook handlers **fail open**: any internal error exits 0 silently and is
appended to `.specify/research/hook-errors.log`.

## 8. Workers (Article VIII)

1. Orchestrator: `worker dispatch T020 T021` → each worker gets a brief that
   begins with `RESEARCH-WORKER-TASK: T020` plus objective, output contract,
   source guidance and boundaries.
2. Worker (`.claude/agents/research-worker.md`, tools: WebSearch, WebFetch,
   Read, Grep, Glob, Bash — **no Edit/Write**): gathers evidence and records
   only through `record --worker T020`, then `worker finish T020`, and replies
   `WORKER-DONE T020 → research/…/workers/T020-findings.md`.
3. Orchestrator: `record` with `"merge_workers": ["T020","T021"]` → worker
   sources are de-duplicated by URL and re-minted as `S###`, findings as
   `F###` with `origin: "T020"`, and the tasks are checked off.

## 9. Configuration (`.specify/extensions/research/research-config.yml`)

| Key | Default | Meaning |
|---|---|---|
| `research_root` | `research` | where topics live |
| `turn_budget` | `200` | max TURNs per topic |
| `checkpoint_every` | `10` | checkpoint cadence (TURNs) |
| `auto_commit` | `true` | git-commit the topic at checkpoints |
| `max_workers` | `3` | parallel workers per dispatch |
| `worker_cap` | `5` | hard ceiling for `max_workers` |
| `note_debt_limit` | `12` | PreToolUse guard threshold (0 disables) |
| `max_stop_blocks` | `2` | Stop-hook blocks before letting the turn end |
| `min_sources_per_rq` | `2` | coverage gate threshold |
| `context_turns` | `3` | TURN entries in the resume pack |
| `run_batch` | `10` | TURNs per `/speckit.research.run` invocation |

Precedence: `SPECKIT_RESEARCH_<KEY>` env → `research-config.local.yml` →
`research-config.yml` → defaults above.
