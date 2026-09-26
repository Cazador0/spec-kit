---
description: "Resolve [NEEDS CLARIFICATION] markers in the research spec"
scripts:
  sh: .specify/extensions/research/scripts/bash/research.sh
  ps: .specify/extensions/research/scripts/powershell/research.ps1
---

# Clarify the Research Spec

## User Input

```text
$ARGUMENTS
```

Consider the user input before proceeding (if not empty). It may name areas to focus on.

## Engine

The research engine is `{SCRIPT}` (same `--flags` in Bash and PowerShell; prints JSON).

- It owns IDs, state and the ledger. Never edit engine-owned files by hand.
- Pipe JSON with a heredoc (Bash) or a here-string (PowerShell).

## Steps

1. Run `{SCRIPT} preflight`. Parse `SPEC`, `PHASE` and `STATUS`. If `STATUS` is not `active`, tell the user to run `/speckit.research.resume` and stop.
2. Run `{SCRIPT} phase clarify`.
3. Read `SPEC`. Look for ambiguity in these categories, in priority order:
   1. Research question precision: what exactly counts as an answer?
   2. Scope boundaries: time range, geography, products, languages.
   3. Source constraints: paywalls, required or forbidden sources, recency.
   4. Success-criteria measurability.
   5. Decision context: who uses the answer, and by when.
   6. Terminology.

   Every existing `[NEEDS CLARIFICATION: …]` marker is a candidate.
4. Build **at most 5** questions. Keep only those whose answers change the research questions, the scope or the source strategy. Each question is either:
   - multiple choice: 2–5 options with your **recommended** option first and a one-line reason; or
   - a short answer of at most 5 words.
5. Ask **one question at a time**. After each answer:
   - Update `SPEC` in place: replace the marker, tighten the section, and add or adjust the RQ or scope line.
   - Append `- Q: <question> → A: <answer>` under `## Clarifications` / `### Session <YYYY-MM-DD>`, creating the headings once.
   - Stop early if the user says "done", "skip" or "proceed".
6. Run `{SCRIPT} check --gate scope` and fix any issues.
7. Record one turn:

   ```bash
   {SCRIPT} record --input - <<'EOF'
   {"decisions": [{"decision": "<what the answer fixed>", "rationale": "User clarification: <answer>", "affects": "research-spec.md"}],
    "open_questions": ["<markers still open>"],
    "turn": {"task": "none", "intent": "Clarify the research spec", "actions": ["asked N clarification questions"],
             "learned": [], "next": "plan"}}
   EOF
   ```

   Add one decision per answer that changed scope or questions.

## Report

- The number of questions asked and answered, the sections changed, and the markers still open.
- **Next:** `/speckit.research.plan` (Claude Code skills: `/speckit-research-plan`).
