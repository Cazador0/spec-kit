---
description: "Pause the active research topic and idle the enforcement hooks"
scripts:
  sh: .specify/extensions/research/scripts/bash/research.sh
  ps: .specify/extensions/research/scripts/powershell/research.ps1
---

# Pause Research

## User Input

```text
$ARGUMENTS
```

## Steps

1. Run `{SCRIPT} preflight`.
2. **Record unrecorded work first.** If `TOOL_CALLS_SINCE_NOTE` > 0, record it with one engine call before pausing (constitution Article I):

   ```bash
   {SCRIPT} record --input - <<'EOF'
   {"turn": {"task": "<task or none>", "intent": "Record pending work before pausing", "actions": ["…"],
             "learned": [{"text": "…", "refs": []}], "next": "<where to pick up>"}}
   EOF
   ```

3. Run `{SCRIPT} pause`. The topic's status becomes `paused` and the active pointer is cleared, so the Claude Code hooks stop enforcing. The SessionStart hook will show a one-line reminder.

## Report

- The paused topic, its last TURN, and how to continue: `/speckit.research.resume` (Claude Code skills: `/speckit-research-resume`).
