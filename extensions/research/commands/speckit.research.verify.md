---
description: "Verify every finding against its sources and run the evidence gates"
scripts:
  sh: .specify/extensions/research/scripts/bash/research.sh
  ps: .specify/extensions/research/scripts/powershell/research.ps1
---

# Verify the Evidence

## User Input

```text
$ARGUMENTS
```

Consider the user input before proceeding (if not empty).

## Engine

The research engine is `{SCRIPT}` (same `--flags` in Bash and PowerShell; prints JSON).

- It owns IDs, state and the ledger. Never edit engine-owned files by hand.
- Pipe JSON with a heredoc (Bash) or a here-string (PowerShell).

## Steps

1. Run `{SCRIPT} preflight`, then `{SCRIPT} phase verify`.
   - Verification requires every evidence task done and every worker merged.
   - On `error`, report its `details`, suggest `/speckit.research.run`, and stop.
2. Run `{SCRIPT} check --gate verification` and `{SCRIPT} check --gate coverage`. Keep both issue lists.
3. **Choose what to check:**
   - every `unverified` and `conflicting` finding;
   - every finding cited by a recommendation-critical RQ (P1);
   - at least 20% of the remaining verified findings (minimum 5), chosen at random.
4. **Check each finding.** Compare the claim with the cited sources' excerpts in `ledger.json` / `sources.md`. Re-fetch a source when its excerpt does not clearly support the claim.
   - **Supported:** add the finding to `finding_updates` with `"status": "verified"`. Use `"add_sources"` when you found extra support.
   - **Contradicted:**
     - add a corrected finding;
     - supersede the old one: `{"id": "F###", "status": "superseded", "superseded_by": "<new key>", "note": "…"}`.
   - **Genuinely disputed:** set `"status": "conflicting"` and add a decision explaining the dispute (Article V).
   - Record in batches: one `record` call per batch of about 5 findings, each a full turn with `"task": "T090"`.
5. **Close coverage gaps** (Article IX; the append-only convergence loop):
   - For every coverage issue, add a task with `{SCRIPT} task add --phase "Evidence" --desc "<what is missing>" --rq RQ# [--parallel]`.
   - Then stop and hand back to `/speckit.research.run`. Verification resumes once the loop is `DONE` again.
6. Re-run both gates until they pass. In the final `record`, include `"tasks_done": ["T090"]` (use the verification task id from `TASKS`).
7. **Reviewer checklist:** run `{SCRIPT} scaffold checklist` and fill its `[FILL: ...]` header only. **Do not tick items**: the checklist belongs to the reviewer.

## Report

- Findings checked, confirmed, superseded and marked conflicting; tasks added; coverage and verification gate results.
- **Next:**
  - `/speckit.research.synthesize` when both gates pass, otherwise `/speckit.research.run`.
  - Claude Code skills: `/speckit-research-synthesize` / `/speckit-research-run`.
