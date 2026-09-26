---
description: "Run exactly one READ → ACT → RECORD research turn"
scripts:
  sh: .specify/extensions/research/scripts/bash/research.sh
  ps: .specify/extensions/research/scripts/powershell/research.ps1
---

# Research Turn

## User Input

```text
$ARGUMENTS
```

Consider the user input before proceeding (if not empty). It may name a task (`T###`) or a focus for this turn.

## Engine

The research engine is `{SCRIPT}` (same `--flags` in Bash and PowerShell; prints JSON).

- It owns IDs, state, the ledger and the turn log. Never invent IDs. Never hand-edit `state.json`, `ledger.json`, the rendered `*.md` views or `notes/turn-log.md`.
- Pipe JSON:
  - Bash: `{SCRIPT} record --input - <<'EOF' … EOF`
  - PowerShell: `@' … '@ | {SCRIPT} record --input -`

## Protocol

Follow these steps in order (constitution Articles I–IV).

### 1. READ

1. Run `{SCRIPT} preflight`. If `STATUS` is not `active`, stop and tell the user: resume the topic, or start one.
2. On the first turn of this session, read `CONSTITUTION`.
3. Run `{SCRIPT} context`. It prints the state summary and the last TURN entries; read them. They are your memory.
4. If `TOOL_CALLS_SINCE_NOTE` > 0, an earlier turn left research unrecorded. Record that first (step 3) before doing anything new.
5. Choose **one** task:
   - the `T###` named in the user input, else `NEXT_TASK`;
   - if `NEXT_TASK` is null and `UNMERGED_WORKERS` is non-empty, this turn merges them (see step 3, `merge_workers`);
   - if `NEXT_TASK` is null and only `RUNNING_WORKERS` remain, report that the workers are still running and stop;
   - if nothing is open, suggest `/speckit.research.verify` and stop.
6. Read the task line in `TASKS` and the relevant RQ in `SPEC`.

### 2. ACT (one coherent batch for one task)

- Plan 1–6 research tool calls (web search, fetch, read, MCP). Issue independent calls in parallel.
- Prefer primary sources (grade A). For every source you will rely on, capture:
  - title;
  - URL or identifier;
  - type: docs, paper, dataset, filing, repo, news, blog, forum, interview or other;
  - grade: A, B or C;
  - a **verbatim excerpt**: the sentence that supports the claim.
- Keep the batch small enough to record completely. If the PreToolUse hook refuses a call because of note debt, go straight to RECORD.

### 3. RECORD (exactly one engine call)

```bash
{SCRIPT} record --input - <<'EOF'
{
  "sources": [
    {"key": "a", "title": "…", "url": "https://…", "type": "docs", "grade": "A", "excerpt": "verbatim quote"}
  ],
  "findings": [
    {"key": "f1", "claim": "one atomic, checkable claim", "sources": ["a"], "confidence": "high", "rq": "RQ1"}
  ],
  "finding_updates": [],
  "decisions": [],
  "tasks_done": ["T010"],
  "open_questions": ["…"],
  "turn": {
    "task": "T010",
    "intent": "why this turn exists",
    "actions": ["WebSearch: \"…\"", "WebFetch: https://…"],
    "learned": [{"text": "what you learned", "refs": ["f1", "a"]}],
    "next": "T011 — first concrete action"
  }
}
EOF
```

Rules for the payload:

- `key`s are local handles. The engine mints S###, F### and D### and returns them in `MINTED`. You may also cite existing IDs, and `S-T###-NN` / `F-T###-NN` IDs from workers you are merging.
- **Findings:**
  - A finding cites at least one source. Without one it is stored as `unverified` and cannot appear in the synthesis as fact.
  - Label speculation and forecasts in the claim text.
  - Conflicting sources: set `"status": "conflicting"`, add a decision explaining the conflict, and reference it with `"decision": "<key or D###>"`.
  - Replacing an old finding: add `{"id": "F004", "status": "superseded", "superseded_by": "f1", "note": "why"}` to `finding_updates`. Never delete.
- **Tasks:** `tasks_done` lists a task only when its output exists. To merge finished workers, add `"merge_workers": ["T010", "T011"]`.
- **Open questions:** `open_questions` replaces the stored list, so include the questions that are still open.
- **Notes for a stranger:** `turn.learned` has one bullet per fact with its refs. `turn.next` names the next task and the first concrete action. Write both for a reader with no memory of this session.
- If the engine answers with `error`, fix every item in `details` and re-run. Nothing was written.
- Scope or method change: if a gate fails, or the plan or spec must change, STOP. Record a decision explaining why, update the spec or plan in the same turn, and report. Never continue silently (Articles II and IX).

### 4. REPORT

- `TURN_ID`, then what changed (`MINTED`, `MERGED`, `TASKS_DONE`), then `NEXT_TASK`, `LOOP` and `BUDGET_REMAINING`.
- **Next:**
  - `LOOP` = `CONTINUE`: `/speckit.research.turn` again, or `/speckit.research.run` to loop.
  - `LOOP` = `DONE`: `/speckit.research.verify`.
  - `LOOP` = `BUDGET`: tell the user the turn budget is spent.
  - Claude Code skills: `/speckit-research-turn`, `/speckit-research-run`, `/speckit-research-verify`.
