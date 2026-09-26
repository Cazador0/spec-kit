#!/usr/bin/env bash
# Spec-Driven Research — Claude Code hook handlers (sourced by research.sh).
#
#   research.sh hook <post-tool-use|pre-tool-use|stop|subagent-stop|session-start|pre-compact>
#
# stdin: the hook input JSON from Claude Code. stdout: hook output JSON (or
# nothing). Hooks act only when .specify/research/active.json points at a topic
# whose status is "active". Every handler FAILS OPEN: an internal error exits 0
# with no output and is appended to .specify/research/hook-errors.log.

HOOK_MODE=0

_hook_log_error() {
    local root dir
    root="${ROOT:-${CLAUDE_PROJECT_DIR:-$PWD}}"
    dir="$root/.specify/research"
    [ -d "$root/.specify" ] || return 0
    mkdir -p "$dir" 2>/dev/null || return 0
    printf '%s hook=%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" "$2" >> "$dir/hook-errors.log" 2>/dev/null || true
}

_hook_main() {
    local event="$1" input out rc=0
    input="$(cat 2>/dev/null || true)"
    [ -n "$input" ] || input='{}'
    HOOK_MODE=1
    out="$(_hook_dispatch "$event" "$input" 2>/dev/null)" || rc=$?
    if [ "$rc" -ne 0 ]; then
        _hook_log_error "$event" "handler failed (exit $rc)"
        return 0
    fi
    if [ -n "$out" ]; then printf '%s\n' "$out"; fi
    return 0
}

_hook_dispatch() {
    local event="$1" input="$2"
    command -v jq >/dev/null 2>&1 || return 0
    printf '%s' "$input" | jq empty >/dev/null 2>&1 || input='{}'
    _engine_init
    case "$event" in
        post-tool-use) _hook_post_tool_use "$input" ;;
        pre-tool-use) _hook_pre_tool_use "$input" ;;
        stop) _hook_stop "$input" ;;
        subagent-stop) _hook_subagent_stop "$input" ;;
        session-start) _hook_session_start "$input" ;;
        pre-compact) _hook_pre_compact "$input" ;;
        *) return 0 ;;
    esac
}

# Count research actions: web, MCP, subagent dispatch, reads/greps and shell
# commands that do not target the research workspace or the engine itself.
# Tool calls made inside subagents (agent_id present) never count: workers are
# gated by SubagentStop, and the parent's Agent call already counted once.
_hook_post_tool_use() {
    local input="$1" d count
    d="$(_active_topic_for_hooks)" || return 0
    _topic_vars "$d"
    count="$(printf '%s' "$input" | jq -r --arg root "$ROOT" --arg rr "$RESEARCH_ROOT_REL" '
      def bookkeeping_path:
        tostring as $p
        | ($p | test("(^|/)\\.specify(/|$)"))
          or ($p | startswith($rr + "/")) or ($p == $rr)
          or ($p | startswith($root + "/" + $rr + "/"))
          or ($p | startswith($root + "/.specify/"));
      if (.agent_id // "") != "" then 0
      else (.tool_name // "") as $t
        | if ($t == "WebSearch" or $t == "WebFetch" or $t == "Agent" or $t == "Task") then 1
          elif ($t | startswith("mcp__")) then 1
          elif ($t == "Read" or $t == "Grep" or $t == "Glob") then
            ((.tool_input.file_path // .tool_input.path // .tool_input.pattern // "") | tostring) as $p
            | if ($p != "") and ($p | bookkeeping_path) then 0 else 1 end
          elif ($t == "Bash" or $t == "PowerShell") then
            ((.tool_input.command // "") | tostring) as $c
            | if ($c | test("research\\.(sh|ps1)")) or ($c | test("\\.specify/"))
                 or ($c | test("(^|[\\s\"'"'"'=(])(\\./)?" + $rr + "/")) then 0 else 1 end
          else 0 end
      end')"
    [ "$count" = "1" ] || return 0
    _lock "$TOPIC_DIR"
    _state_update '.tool_calls_since_note = ((.tool_calls_since_note // 0) + 1) | .last_tool = $t' \
        --arg t "$(printf '%s' "$input" | jq -r '.tool_name // ""')"
}

# Deny further evidence gathering once note debt reaches note_debt_limit.
_hook_pre_tool_use() {
    local input="$1" d tool limit pending
    d="$(_active_topic_for_hooks)" || return 0
    _topic_vars "$d"
    [ -z "$(printf '%s' "$input" | jq -r '.agent_id // ""')" ] || return 0
    tool="$(printf '%s' "$input" | jq -r '.tool_name // ""')"
    case "$tool" in WebSearch|WebFetch|mcp__*) ;; *) return 0 ;; esac
    limit="$(_cfg_int note_debt_limit 12)"
    [ "$limit" -gt 0 ] || return 0
    pending="$(_state_get '.tool_calls_since_note // 0')"
    [ "$pending" -ge "$limit" ] || return 0
    jq -n --arg r "Spec-Driven Research note debt: $pending research tool calls since the last TURN entry for $TOPIC_ID (limit $limit, constitution Article I - Turn Discipline). Record what you have learned before gathering more: run \`$ENGINE_REL record --input -\` with a JSON payload {\"sources\": [...], \"findings\": [...], \"tasks_done\": [...], \"turn\": {\"task\", \"intent\", \"actions\", \"learned\", \"next\"}}, then retry this call." \
        '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $r}}'
}

# Block the end of a turn while research actions are unrecorded (bounded).
_hook_stop() {
    local input="$1" d pending blocks max
    d="$(_active_topic_for_hooks)" || return 0
    _topic_vars "$d"
    pending="$(_state_get '.tool_calls_since_note // 0')"
    [ "$pending" -gt 0 ] || return 0
    max="$(_cfg_int max_stop_blocks 2)"
    _lock "$TOPIC_DIR"
    blocks="$(_state_get '.stop_blocks // 0')"
    if [ "$blocks" -ge "$max" ]; then
        _state_update '.stop_blocks = 0
            | .violations = ((.violations // []) + [{at: $now, kind: "unrecorded-turn",
                detail: ($p + " research tool call(s) left unrecorded after " + $m + " reminder(s)")}])' \
            --arg now "$(_now)" --arg p "$pending" --arg m "$max"
        return 0
    fi
    _state_update '.stop_blocks = ((.stop_blocks // 0) + 1)'
    jq -n --arg r "Spec-Driven Research (constitution Article I - Turn Discipline): $pending research tool call(s) since the last TURN entry for $TOPIC_ID. Before finishing, record this turn with ONE engine call: \`$ENGINE_REL record --input -\` with a JSON payload {\"sources\": [...], \"findings\": [...], \"tasks_done\": [...], \"open_questions\": [...], \"turn\": {\"task\": \"T###\", \"intent\": \"...\", \"actions\": [...], \"learned\": [{\"text\": \"...\", \"refs\": [...]}], \"next\": \"...\"}}. If this work was unrelated to the research topic, run \`$ENGINE_REL pause\` instead." \
        '{decision: "block", reason: $r}'
}

# Keep a research worker running until it has run `worker finish`.
_hook_subagent_stop() {
    local input="$1" d atype tpath task="" st blocks running
    d="$(_active_topic_for_hooks)" || return 0
    _topic_vars "$d"
    atype="$(printf '%s' "$input" | jq -r '.agent_type // ""')"
    case "$atype" in research-worker|*:research-worker) ;; *) return 0 ;; esac
    tpath="$(printf '%s' "$input" | jq -r '.agent_transcript_path // ""')"
    tpath="${tpath/#\~/$HOME}"
    if [ -n "$tpath" ] && [ -f "$tpath" ]; then
        task="$(grep -o -m1 -E 'RESEARCH-WORKER-TASK: T[0-9]+' "$tpath" 2>/dev/null | head -n 1 | sed -E 's/.*: //')" || task=""
    fi
    if [ -z "$task" ]; then
        task="$(printf '%s' "$input" | jq -r '.last_assistant_message // ""' \
            | grep -o -m1 -E 'WORKER-DONE T[0-9]+' | head -n 1 | sed -E 's/WORKER-DONE //')" || task=""
    fi
    if [ -z "$task" ]; then
        running="$(jq -c '[(.workers // {}) | to_entries[] | select(.value.status == "running") | .key]' "$STATE")"
        if [ "$(printf '%s' "$running" | jq 'length')" -eq 1 ]; then
            task="$(printf '%s' "$running" | jq -r '.[0]')"
        fi
    fi
    [ -n "$task" ] || return 0
    st="$(jq -r --arg t "$task" '.workers[$t].status // ""' "$STATE")"
    [ "$st" = "running" ] || return 0
    _lock "$TOPIC_DIR"
    blocks="$(jq -r --arg t "$task" '.workers[$t].blocks // 0' "$STATE")"
    if [ "$blocks" -ge "$(_cfg_int max_stop_blocks 2)" ]; then
        _state_update '.workers[$t].status = "failed" | .workers[$t].finished_at = $now
            | .violations = ((.violations // []) + [{at: $now, kind: "worker-unfinished", detail: $t}])' \
            --arg t "$task" --arg now "$(_now)"
        return 0
    fi
    _state_update '.workers[$t].blocks = ((.workers[$t].blocks // 0) + 1)' --arg t "$task"
    jq -n --arg r "Research worker $task has not finished (constitution Article VIII). Record sources and findings with \`$ENGINE_REL --dir $TOPIC_REL record --worker $task --input -\`, then run \`$ENGINE_REL --dir $TOPIC_REL worker finish $task --input -\` with {\"summary\": \"...\", \"status\": \"done\"} (or \"failed\" if nothing usable was found). End your reply with: WORKER-DONE $task" \
        '{decision: "block", reason: $r}'
}

# Re-inject the resume pack on startup, resume, /clear and after compaction.
_hook_session_start() {
    local input="$1" d md paused=""
    if d="$(_active_topic_for_hooks)"; then
        _topic_vars "$d"
        md="$(_context_markdown "$(_cfg_int context_turns 3)")"
        jq -n --arg c "$md" '{hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: $c}}'
        return 0
    fi
    while IFS= read -r d; do
        [ -n "$d" ] || continue
        if [ "$(jq -r '.status // ""' "$d/state.json" 2>/dev/null)" = "paused" ]; then paused="$d"; fi
    done < <(_list_topic_dirs)
    [ -n "$paused" ] || return 0
    jq -n --arg id "$(basename "$paused")" --arg turn "$(jq -r '.turn // 0' "$paused/state.json")" \
        '{hookSpecificOutput: {hookEventName: "SessionStart",
          additionalContext: ("Spec-Driven Research: topic " + $id + " is paused after TURN " + $turn
            + ". Resume it with /speckit.research.resume (Claude Code skills: /speckit-research-resume).")}}'
}

# Checkpoint before compaction so nothing unrecorded is silently lost.
_hook_pre_compact() {
    local input="$1" d trigger
    d="$(_active_topic_for_hooks)" || return 0
    _topic_vars "$d"
    trigger="$(printf '%s' "$input" | jq -r '.trigger // "auto"')"
    _lock "$TOPIC_DIR"
    _do_checkpoint "pre-compact ($trigger)" >/dev/null
}
