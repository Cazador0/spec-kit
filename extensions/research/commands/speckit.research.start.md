---
description: "Create a research/###-topic workspace and draft research-spec.md"
scripts:
  sh: .specify/extensions/research/scripts/bash/research.sh
  ps: .specify/extensions/research/scripts/powershell/research.ps1
---

# Start a Research Topic

## User Input

```text
$ARGUMENTS
```

The text after the command is the research topic. You **MUST** use it.

- If it is empty and this command runs as the `after_plan` hook, build the topic from the current feature's unresolved unknowns: the `[NEEDS CLARIFICATION]` items still open in its `plan.md` or `research.md`.
- If there is still nothing to research, ask the user for a topic and stop.

## Engine

The research engine is `{SCRIPT}`. The Bash and PowerShell versions take the same `--flags` and print JSON.

- The engine owns identity and state. Never invent S###, F###, D###, T### or TURN-#### IDs yourself.
- Never hand-edit `state.json`, `ledger.json`, `sources.md`, `findings.md`, `decisions.md` or `notes/turn-log.md`.
- To pipe a JSON payload:
  - Bash: `{SCRIPT} record --input - <<'EOF' … EOF`
  - PowerShell: `@' … '@ | {SCRIPT} record --input -`

## Steps

1. **Create the workspace.**
   - Derive a 2–4 word kebab-case short name from the topic, keeping acronyms (e.g. `vector-db-landscape`).
   - Run `{SCRIPT} create --topic "<topic>" --short-name "<short-name>"`.
   - Parse `RESEARCH_ID`, `RESEARCH_DIR`, `SPEC` and `CONSTITUTION`. The new topic becomes the active topic, so the enforcement hooks now apply to it.
2. **Load the constitution** from `CONSTITUTION`. If that is empty, use `.specify/extensions/research/memory/research-constitution.md`. Articles III, IV and VI shape the spec.
3. **Draft the spec** at `SPEC` (already created from the template) and replace every `[FILL: ...]` marker:
   - **Research questions**: 2–6 questions `RQ1…RQn`, P1 first. Give each one a *why it matters* line naming the decision it informs. Keep each RQ answerable with evidence; split compound questions.
   - **Scope** (in and out), **success criteria** (keep SC-001 and SC-002, and add at least one domain-specific measurable criterion), **source strategy hints**, **assumptions**.
   - Keep at most **3** `[NEEDS CLARIFICATION: question]` markers, and only for unknowns that would change the research questions or scope. Pick informed defaults for everything else and list them under Assumptions. Delete the `FILL-OR-DELETE` marker if nothing is blocking.
4. **Gate:** run `{SCRIPT} check --gate scope`. Fix every issue and re-run until `PASS` is `true`.
5. **Record the turn** (constitution Article I) with one engine call:

   ```bash
   {SCRIPT} record --input - <<'EOF'
   {"decisions": [{"decision": "<scoping decision, if any>", "rationale": "<why>", "affects": "research-spec.md"}],
    "open_questions": ["<each NEEDS CLARIFICATION question, if any>"],
    "turn": {"task": "none", "intent": "Draft the research spec", "actions": ["create topic", "draft research-spec.md"],
             "learned": [], "next": "clarify (markers remain) or plan"}}
   EOF
   ```

   Omit `decisions` when you made none. If the engine answers with `error`, fix each item in `details` and re-run; nothing was written.
6. **Enforcement check:** if `.claude/settings.json` contains neither `research.sh" hook` nor `research.ps1" hook`, tell the user that per-turn notes are instruction-only until they run `/speckit.research.setup`.

## Report

- `RESEARCH_ID`, the spec path, the research questions, and any `[NEEDS CLARIFICATION]` markers.
- **Next:**
  - `/speckit.research.clarify` if markers remain, otherwise `/speckit.research.plan`.
  - Claude Code skills: `/speckit-research-clarify` / `/speckit-research-plan`.
