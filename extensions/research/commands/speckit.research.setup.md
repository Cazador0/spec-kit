---
description: "Install the research constitution, Claude Code hooks and research-worker agent"
scripts:
  sh: .specify/extensions/research/scripts/bash/research.sh
  ps: .specify/extensions/research/scripts/powershell/research.ps1
---

# Set Up Research Enforcement

## User Input

```text
$ARGUMENTS
```

Recognized arguments:

- `--shell ps`: hooks run the PowerShell engine.
- `--allow-headless`: adds allow-rules for unattended runs.
- `--uninstall`: removes the hooks and the agent.
- `--constitution-only`: installs the constitution without Claude Code changes.

## What gets installed

| Item | Where | Purpose |
|------|-------|---------|
| Research constitution | `.specify/memory/research-constitution.md` | Articles I–X; kept if the file already exists |
| `research-worker` subagent | `.claude/agents/research-worker.md` | Isolated worker for `[P]` tasks: web and read tools plus the engine, **no Edit/Write** |
| PostToolUse hook | `.claude/settings.json` | Counts unrecorded research actions (`tool_calls_since_note`) |
| PreToolUse hook | same | Refuses new web/MCP research calls once `note_debt_limit` actions are unrecorded |
| Stop hook | same | Blocks the end of a turn while research is unrecorded (bounded by `max_stop_blocks`) |
| SubagentStop hook | same | Keeps a `research-worker` running until it has run `worker finish` |
| SessionStart hook | same | Re-injects state and the last TURN entries on startup, resume, `/clear` and compaction |
| PreCompact hook | same | Checkpoints (and git-commits) the topic before compaction |

All hooks act only while a topic is **active**, and they fail open: an internal error never blocks you.

## Steps

1. **Pick the shell.** Use `--shell ps` when the user asked for PowerShell, or when `.specify/init-options.json` has `"script": "ps"`. Otherwise use `sh`.
2. **Headless permissions.** Include `--allow-headless` only if the user explicitly wants unattended runs (`specify workflow run research`, `claude -p`, or the Agent SDK runner). It adds allow-rules for the engine and for WebSearch/WebFetch, plus Read/Edit/Write under `research/**`. Explain this before running.
3. **Run the installer:**
   - Constitution only: `{SCRIPT} setup --constitution`.
   - Uninstall: `{SCRIPT} setup --uninstall`. It removes only what setup added and keeps the user's own hooks and permissions.
   - Otherwise: `{SCRIPT} setup --claude --constitution [--shell ps] [--allow-headless]`.
4. Report `CHANGES`.
5. Tell the user to restart Claude Code, or open `/hooks`, so the hooks load.

## Report

- What changed, and how to verify it: `/hooks` lists the six research hooks, and `{SCRIPT} status` shows the active topic.
