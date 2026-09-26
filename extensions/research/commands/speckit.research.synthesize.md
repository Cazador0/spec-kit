---
description: "Write synthesis.md from verified findings only"
scripts:
  sh: .specify/extensions/research/scripts/bash/research.sh
  ps: .specify/extensions/research/scripts/powershell/research.ps1
---

# Synthesize the Research

## User Input

```text
$ARGUMENTS
```

Consider the user input before proceeding (if not empty). It may set an audience, a length or a format.

## Engine

The research engine is `{SCRIPT}` (same `--flags` in Bash and PowerShell; prints JSON).

- It owns IDs, state and the ledger. Never edit engine-owned files by hand.
- Pipe JSON with a heredoc (Bash) or a here-string (PowerShell).

## Steps

1. Run `{SCRIPT} preflight`, then `{SCRIPT} phase synthesis`.
   - Synthesis requires the coverage and verification gates.
   - On `error`, report its `details`, suggest `/speckit.research.verify`, and stop.
2. Run `{SCRIPT} scaffold synthesis` to get `SYNTHESIS` from the template.
3. Read `SPEC` (the research questions and success criteria), then `findings.md`, `sources.md` and `decisions.md` in the topic directory.
4. **Write the synthesis** (constitution Article IV):
   - **Bottom line first:** answer the research questions in 3–5 sentences.
   - **Per RQ:** the key findings in plain language. Each factual sentence ends with its evidence, e.g. `(F004; S003, S007)`.
   - **Allowed findings:** use only **verified** findings. Conflicting findings may appear only under *Conflicts & Uncertainty*, with their decision (D###). Never cite unverified or superseded findings.
   - **Recommendations** tied to findings. **Method & limitations:** turns used, sources by grade, workers used, known gaps.
   - **Sources:** list every S### you cited, with title and URL (from `sources.md`).
   - Replace every `[FILL: ...]` marker.
5. **Gates:** run `{SCRIPT} check --gate synthesis` and fix every issue. Then run `{SCRIPT} check --gate integrity`.
6. Record the turn:

   ```bash
   {SCRIPT} record --input - <<'EOF'
   {"tasks_done": ["T099"],
    "turn": {"task": "T099", "intent": "Write the synthesis", "actions": ["write synthesis.md"],
             "learned": [{"text": "<one-line bottom line>", "refs": ["F###"]}], "next": "complete the topic"}}
   EOF
   ```

   Use the synthesis task id from `TASKS`.
7. Run `{SCRIPT} phase complete`, which requires the synthesis and integrity gates and every task done.
   - On `error`, report the remaining issues.
   - Never force completion without the user's explicit instruction and a `--reason`.

## Report

- The synthesis path, the bottom line, gate results, and the final `status`.
- Remind the user that `checklists/research-quality.md` is theirs to review.
