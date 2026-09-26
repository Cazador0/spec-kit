---
description: "Report progress, gates, workers and open questions"
scripts:
  sh: .specify/extensions/research/scripts/bash/research.sh
  ps: .specify/extensions/research/scripts/powershell/research.ps1
---

# Research Status

## User Input

```text
$ARGUMENTS
```

The input may name a topic, ask for all topics ("all"), or ask a question about the research.

## Steps

This command is read-only: it never records a turn and never changes state.

1. **All topics:** if the user asked for all topics, run `{SCRIPT} list`.
2. **Status:** otherwise run `{SCRIPT} status`, or `{SCRIPT} --dir "<topic>" status` for a named topic.
3. **Gate detail:** when the user wants detail on the gates, run `{SCRIPT} check`. It updates only the gate cache.
4. **Research questions:** if the user asked a question about the research itself, answer from the evidence files in the topic directory (`findings.md`, `sources.md`, `decisions.md`, `synthesis.md` when present).
   - Cite F### and S### IDs.
   - Say so when a claim is only `unverified`.

## Report

Show the status block as printed, then a one-line recommendation for the next command:

- phase `evidence` → `/speckit.research.run`
- phase `verify` → `/speckit.research.verify`
- phase `synthesis` → `/speckit.research.synthesize`
- status `paused` → `/speckit.research.resume`
- Claude Code skills use `/speckit-research-*`.
