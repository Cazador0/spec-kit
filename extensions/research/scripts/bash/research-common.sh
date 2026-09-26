#!/usr/bin/env bash
# Spec-Driven Research engine — shared helpers (sourced by research.sh).
#
# Responsibilities: project/topic resolution, layered config, locking, atomic
# JSON writes, task-file parsing, ledger rendering, gate evaluation.
# Contract: extensions/research/docs/ARCHITECTURE.md

RESEARCH_ENGINE_VERSION="0.1.0"
RESEARCH_SOURCE_TYPES='["docs","paper","dataset","filing","repo","news","blog","forum","interview","other"]'
RESEARCH_PHASES='["intake","clarify","plan","tasks","evidence","verify","synthesis","complete"]'
RESEARCH_GATES='["scope","plan","tasks","coverage","verification","synthesis","integrity"]'

# ---------------------------------------------------------------------------
# Small utilities
# ---------------------------------------------------------------------------

_now() { date -u +%Y-%m-%dT%H:%M:%SZ; }
_today() { date -u +%Y-%m-%d; }

# Print a JSON error on stdout (agents parse stdout), a short line on stderr,
# and exit. Usage: _die "message" ['["detail", ...]']
_die() {
    local msg="$1" details="${2:-[]}"
    jq -n --arg e "$msg" --argjson d "$details" '{error: $e, details: $d}' 2>/dev/null \
        || printf '{"error": "%s"}\n' "$msg"
    printf 'research: %s\n' "$msg" >&2
    exit 1
}

_require_jq() {
    command -v jq >/dev/null 2>&1 || {
        printf '{"error": "jq is required by the research engine (https://jqlang.github.io/jq/)"}\n'
        printf 'research: jq is required\n' >&2
        exit 1
    }
}

# Write stdin to a file atomically.
_write_atomic() {
    local target="$1" tmp
    tmp="${target}.tmp.$$"
    cat > "$tmp" && mv -f "$tmp" "$target"
}

_is_int() { [[ "${1:-}" =~ ^[0-9]+$ ]]; }

# Relative path of $1 under $ROOT (falls back to $1).
_rel() {
    local p="$1"
    case "$p" in
        "$ROOT"/*) printf '%s' "${p#"$ROOT"/}" ;;
        *) printf '%s' "$p" ;;
    esac
}

# ---------------------------------------------------------------------------
# Project, extension and config resolution
# ---------------------------------------------------------------------------

_find_project_root() {
    if [ -n "${SPECKIT_PROJECT_ROOT:-}" ] && [ -d "${SPECKIT_PROJECT_ROOT}/.specify" ]; then
        (cd "$SPECKIT_PROJECT_ROOT" && pwd); return 0
    fi
    local dir="$PWD"
    while [ -n "$dir" ] && [ "$dir" != "/" ]; do
        if [ -d "$dir/.specify" ]; then printf '%s' "$dir"; return 0; fi
        dir="$(dirname "$dir")"
    done
    if [ -n "${CLAUDE_PROJECT_DIR:-}" ] && [ -d "${CLAUDE_PROJECT_DIR}/.specify" ]; then
        (cd "$CLAUDE_PROJECT_DIR" && pwd); return 0
    fi
    # Installed layout: <root>/.specify/extensions/research/scripts/bash
    local cand
    cand="$(cd "$SCRIPT_DIR/../../../../.." 2>/dev/null && pwd)" || cand=""
    if [ -n "$cand" ] && [ -d "$cand/.specify" ]; then printf '%s' "$cand"; return 0; fi
    printf '%s' "$PWD"
}

# Directory holding extension.yml, templates/, memory/ (installed copy first).
_find_ext_dir() {
    if [ -f "$ROOT/.specify/extensions/research/extension.yml" ]; then
        printf '%s' "$ROOT/.specify/extensions/research"; return 0
    fi
    (cd "$SCRIPT_DIR/../.." && pwd)
}

# Top-level scalar lookup in a flat YAML file: _yaml_get file key
_yaml_get() {
    local file="$1" key="$2" line
    [ -f "$file" ] || return 0
    line="$(grep -E "^${key}:[[:space:]]*" "$file" 2>/dev/null | head -n 1)" || true
    [ -n "$line" ] || return 0
    line="${line#*:}"
    line="$(printf '%s' "$line" | sed -E 's/[[:space:]]+#.*$//; s/^[[:space:]]+//; s/[[:space:]]+$//; s/\r$//')"
    line="${line#\"}"; line="${line%\"}"; line="${line#\'}"; line="${line%\'}"
    printf '%s' "$line"
}

# Layered config: env SPECKIT_RESEARCH_<KEY> → local yml → project yml → default.
_cfg() {
    local key="$1" def="${2:-}" env_name val f
    env_name="SPECKIT_RESEARCH_$(printf '%s' "$key" | tr '[:lower:]' '[:upper:]')"
    val="${!env_name:-}"
    if [ -n "$val" ]; then printf '%s' "$val"; return 0; fi
    for f in "$EXT_DIR/research-config.local.yml" "$EXT_DIR/research-config.yml"; do
        val="$(_yaml_get "$f" "$key")"
        if [ -n "$val" ]; then printf '%s' "$val"; return 0; fi
    done
    printf '%s' "$def"
}

_cfg_int() {
    local v
    v="$(_cfg "$1" "$2")"
    if _is_int "$v"; then printf '%s' "$v"; else printf '%s' "$2"; fi
}

_cfg_bool() {
    local v
    v="$(_cfg "$1" "$2" | tr '[:upper:]' '[:lower:]')"
    case "$v" in true|yes|1|on) printf 'true' ;; *) printf 'false' ;; esac
}

_engine_init() {
    _require_jq
    ROOT="$(_find_project_root)"
    EXT_DIR="$(_find_ext_dir)"
    RESEARCH_ROOT_REL="$(_cfg research_root research)"
    RESEARCH_ROOT="$ROOT/$RESEARCH_ROOT_REL"
    POINTER_DIR="$ROOT/.specify/research"
    POINTER="$POINTER_DIR/active.json"
    ENGINE_REL=".specify/extensions/research/scripts/bash/research.sh"
    if [ ! -f "$ROOT/$ENGINE_REL" ]; then
        ENGINE_REL="$(_rel "$SCRIPT_DIR/research.sh")"
    fi
}

# ---------------------------------------------------------------------------
# Templates
# ---------------------------------------------------------------------------

# Resolve a template: project override → installed extension → source tree.
_template_path() {
    local name="$1" cand
    for cand in \
        "$ROOT/.specify/templates/overrides/$name.md" \
        "$EXT_DIR/templates/$name.md" \
        "$SCRIPT_DIR/../../templates/$name.md"; do
        if [ -f "$cand" ]; then printf '%s' "$cand"; return 0; fi
    done
    return 1
}

# Render a template with the standard placeholders to stdout.
_render_template() {
    local name="$1" topic="$2" rid="$3" path
    path="$(_template_path "$name")" || return 1
    TOPIC_VALUE="$topic" RID_VALUE="$rid" DATE_VALUE="$(_today)" \
        awk '{
            gsub(/\[TOPIC\]/, ENVIRON["TOPIC_VALUE"]);
            gsub(/\[###-topic\]/, ENVIRON["RID_VALUE"]);
            gsub(/\[DATE\]/, ENVIRON["DATE_VALUE"]);
            print
        }' "$path"
}

# ---------------------------------------------------------------------------
# Topic resolution and the active pointer
# ---------------------------------------------------------------------------

# Echo the absolute topic dirs (numbered, containing state.json), sorted.
_list_topic_dirs() {
    [ -d "$RESEARCH_ROOT" ] || return 0
    local d
    for d in "$RESEARCH_ROOT"/[0-9]*-*; do
        [ -f "$d/state.json" ] && printf '%s\n' "$d"
    done | sort
}

# Resolve a --dir value: absolute path, root-relative path, research id, or number.
_resolve_dir_arg() {
    local arg="$1" d
    if [ -d "$arg" ] && [ -f "$arg/state.json" ]; then (cd "$arg" && pwd); return 0; fi
    if [ -d "$ROOT/$arg" ] && [ -f "$ROOT/$arg/state.json" ]; then (cd "$ROOT/$arg" && pwd); return 0; fi
    if [ -d "$RESEARCH_ROOT/$arg" ] && [ -f "$RESEARCH_ROOT/$arg/state.json" ]; then
        (cd "$RESEARCH_ROOT/$arg" && pwd); return 0
    fi
    if _is_int "$arg"; then
        local n=$((10#$arg))
        while IFS= read -r d; do
            local base num
            base="$(basename "$d")"; num="${base%%-*}"
            if _is_int "$num" && [ $((10#$num)) -eq "$n" ]; then printf '%s' "$d"; return 0; fi
        done < <(_list_topic_dirs)
    fi
    return 1
}

_pointer_dir() {
    [ -f "$POINTER" ] || return 1
    local rel
    rel="$(jq -r '.research_dir // empty' "$POINTER" 2>/dev/null)" || return 1
    [ -n "$rel" ] || return 1
    if [ -f "$ROOT/$rel/state.json" ]; then (cd "$ROOT/$rel" && pwd); return 0; fi
    return 1
}

# Topic for a command: --dir → SPECKIT_RESEARCH_DIR → pointer → newest non-complete.
_resolve_topic() {
    local explicit="${1:-}" d
    if [ -n "$explicit" ]; then
        _resolve_dir_arg "$explicit" && return 0
        return 1
    fi
    if [ -n "${SPECKIT_RESEARCH_DIR:-}" ]; then
        _resolve_dir_arg "$SPECKIT_RESEARCH_DIR" && return 0
    fi
    _pointer_dir && return 0
    local fallback=""
    while IFS= read -r d; do
        fallback="$d"
        if [ "$(jq -r '.status // ""' "$d/state.json" 2>/dev/null)" != "complete" ]; then
            printf '%s' "$d"; return 0
        fi
    done < <(_list_topic_dirs | sort -r)
    [ -n "$fallback" ] && { printf '%s' "$fallback"; return 0; }
    return 1
}

# Only the explicit pointer counts for hooks (never "newest topic").
_active_topic_for_hooks() {
    local d
    d="$(_pointer_dir)" || return 1
    [ "$(jq -r '.status // ""' "$d/state.json" 2>/dev/null)" = "active" ] || return 1
    printf '%s' "$d"
}

_set_pointer() {
    mkdir -p "$POINTER_DIR"
    jq -n --arg d "$(_rel "$1")" --arg t "$(_now)" \
        '{research_dir: $d, activated_at: $t}' | _write_atomic "$POINTER"
}

_clear_pointer() { rm -f "$POINTER"; }

# Populate TOPIC_* path variables for a topic directory.
_topic_vars() {
    TOPIC_DIR="$1"
    TOPIC_REL="$(_rel "$TOPIC_DIR")"
    TOPIC_ID="$(basename "$TOPIC_DIR")"
    STATE="$TOPIC_DIR/state.json"
    LEDGER="$TOPIC_DIR/ledger.json"
    SPEC="$TOPIC_DIR/research-spec.md"
    PLAN="$TOPIC_DIR/research-plan.md"
    TASKS="$TOPIC_DIR/research-tasks.md"
    TURN_LOG="$TOPIC_DIR/notes/turn-log.md"
    SYNTHESIS="$TOPIC_DIR/synthesis.md"
    WORKERS_DIR="$TOPIC_DIR/workers"
}

_require_topic() {
    local d
    d="$(_resolve_topic "${1:-}")" || _die "No research topic found. Create one with: $ENGINE_REL create --topic \"...\""
    _topic_vars "$d"
}

_constitution_path() {
    if [ -f "$ROOT/.specify/memory/research-constitution.md" ]; then
        printf '%s' ".specify/memory/research-constitution.md"
    elif [ -f "$EXT_DIR/memory/research-constitution.md" ]; then
        _rel "$EXT_DIR/memory/research-constitution.md"
    else
        printf '%s' ""
    fi
}

# ---------------------------------------------------------------------------
# Locking (mkdir-based: portable across Linux, macOS, Git Bash; interoperates
# with the PowerShell port which uses the same lock directory)
# ---------------------------------------------------------------------------

_LOCK_HELD=""

_lock() {
    local lockdir="$1/.lock" i=0
    while ! mkdir "$lockdir" 2>/dev/null; do
        i=$((i + 1))
        if [ $((i % 40)) -eq 0 ] && [ -n "$(find "$lockdir" -maxdepth 0 -mmin +1 2>/dev/null)" ]; then
            rm -rf "$lockdir" 2>/dev/null || true   # stale (> 1 min)
        fi
        if [ "$i" -ge 400 ]; then
            _die "Could not acquire lock $lockdir (another research process is running)"
        fi
        sleep 0.05
    done
    _LOCK_HELD="$lockdir"
    trap '_unlock' EXIT
}

_unlock() {
    if [ -n "$_LOCK_HELD" ]; then
        rmdir "$_LOCK_HELD" 2>/dev/null || rm -rf "$_LOCK_HELD" 2>/dev/null || true
        _LOCK_HELD=""
    fi
}

# ---------------------------------------------------------------------------
# State helpers
# ---------------------------------------------------------------------------

# Apply a jq filter to state.json in place. Usage: _state_update 'filter' [jq args...]
_state_update() {
    local filter="$1"; shift
    local out
    out="$(jq "$@" --arg __now "$(_now)" "($filter) | .updated_at = \$__now" "$STATE")" \
        || _die "state update failed"
    printf '%s\n' "$out" | _write_atomic "$STATE"
}

_state_get() { jq -r "$1" "$STATE"; }

# ---------------------------------------------------------------------------
# Task file parsing
# ---------------------------------------------------------------------------

# JSON array of tasks parsed from a research-tasks.md file.
# Each: {id, done, parallel, rq, deps, phase, evidence, line, desc}
_tasks_json() {
    local file="$1"
    if [ ! -f "$file" ]; then printf '[]'; return 0; fi
    jq -R -s '
      def pad($w): tostring as $s
        | if ($s | length) >= $w then $s
          else ([range(0; $w - ($s | length))] | map("0") | join("")) + $s end;
      def deps:
        ([capture("(?i)depends\\s+on\\s+(?<d>[^)\\n]*)")] | if length == 0 then ""
         else .[0].d end) as $d
        | ([$d | scan("T(\\d+)\\s*[-–]\\s*T(\\d+)")]
           | map(. as [$a, $b] | ($a | length) as $w
                 | [range(($a | tonumber); ($b | tonumber) + 1) | "T" + pad($w)])
           | add // []) as $ranges
        | ($d | gsub("T\\d+\\s*[-–]\\s*T\\d+"; "") | [scan("T\\d+")]) as $singles
        | ($ranges + $singles) | unique;
      split("\n") | map(sub("\r$"; "")) as $lines
      | reduce range(0; $lines | length) as $i ({phase: "", tasks: []};
          $lines[$i] as $l
          | if ($l | test("^##\\s")) then .phase = ($l | sub("^#+\\s*"; ""))
            elif ($l | test("^\\s*[-*]\\s+\\[[ xX]\\]\\s+T\\d+")) then
              ($l | capture("^\\s*[-*]\\s+\\[(?<mark>[ xX])\\]\\s+(?<id>T\\d+)(?<rest>.*)$")) as $m
              | .tasks += [{
                  id: $m.id,
                  done: ($m.mark != " "),
                  parallel: ($m.rest | test("\\[P\\]")),
                  rq: ([$m.rest | scan("\\[(RQ\\d+)\\]")] | if length > 0 then .[0][0] else null end),
                  deps: ($m.rest | deps),
                  phase: .phase,
                  line: $l,
                  desc: ($m.rest | sub("^\\s+"; ""))
                }]
            else . end)
      | .tasks
      | map(. + {evidence: ((.phase | test("verif|synth"; "i")) | not)})
    ' "$file"
}

# Compute scheduling info from tasks + state:
# {next_task, next_line, ready: [...], ready_parallel: [...], evidence_open, done, total}
_schedule_json() {
    local tasks_json="$1" max_workers="$2"
    jq -n --argjson tasks "$tasks_json" --slurpfile st "$STATE" --argjson mw "$max_workers" '
      ($st[0].workers // {}) as $w
      | ($tasks | map(.id)) as $all
      | ($tasks | map(select(.done)) | map(.id)) as $done
      | ($tasks | map(select(
            (.done | not)
            and ((($w[.id].status) // "") as $s | ($s == "running" or $s == "done") | not)
            and (((.deps | map(select(. as $d | $all | index($d) != null))) - $done) | length == 0)
        ))) as $ready
      | ($ready | map(select(.evidence))) as $ready_ev
      # Evidence work first: verification/synthesis tasks wait until the loop is done.
      | (if ($ready_ev | length) > 0 then $ready_ev
         elif ($tasks | map(select(.evidence and (.done | not))) | length) > 0 then []
         else $ready end) as $pick
      | {
          next_task: ($pick | if length > 0 then .[0].id else null end),
          next_line: ($pick | if length > 0 then .[0].line else null end),
          ready: ($ready | map(.id)),
          ready_parallel: ($ready_ev | map(select(.parallel)) | map(.id) | .[0:$mw]),
          evidence_open: ($tasks | map(select(.evidence and (.done | not))) | length),
          done: ($done | length),
          total: ($tasks | length)
        }'
}

# Mark tasks done in research-tasks.md (idempotent). Usage: _mark_tasks_done T001 T002
_mark_tasks_done() {
    [ "$#" -gt 0 ] || return 0
    [ -f "$TASKS" ] || return 0
    local ids="$*"
    IDS="$ids" awk '
      BEGIN { n = split(ENVIRON["IDS"], want, " "); for (i = 1; i <= n; i++) todo[want[i]] = 1 }
      {
        line = $0
        if (match(line, /^[ \t]*[-*][ \t]+\[ \][ \t]+T[0-9]+/)) {
          head = substr(line, RSTART, RLENGTH)
          id = head; sub(/^.*\][ \t]+/, "", id)
          if (id in todo) { sub(/\[ \]/, "[x]", line); delete todo[id] }
        }
        print line
      }' "$TASKS" | _write_atomic "$TASKS"
}

# ---------------------------------------------------------------------------
# Rendering (ledger.json → Markdown views)
# ---------------------------------------------------------------------------

# Template preamble: every line before the first table header row ("| ID |").
_template_preamble() {
    local name="$1" topic="$2" rid="$3"
    _render_template "$name" "$topic" "$rid" 2>/dev/null | awk '/^\|[[:space:]]*ID[[:space:]]*\|/ { exit } { print }'
}

_render_views() {
    local topic rid
    topic="$(_state_get '.topic // ""')"
    rid="$TOPIC_ID"
    {
        _template_preamble sources-template "$topic" "$rid" || true
        jq -r '
          def cell: tostring | gsub("\\|"; "\\|") | gsub("\r?\n"; "<br>");
          (.findings // []) as $f
          | "| ID | Title | URL / identifier | Type | Grade | Accessed | Excerpt / locator | Used by |",
            "|----|-------|------------------|------|-------|----------|-------------------|---------|",
            ((.sources // [])[] | . as $s
              | "| \(.id) | \(.title | cell) | \(.url | cell) | \(.type) | \(.grade) | \(.accessed) | \(.excerpt | cell) | \([$f[] | select((.sources // []) | index($s.id)) | .id] | join(", ")) |"),
            "",
            "_\((.sources // []) | length) sources · grade A: \([(.sources // [])[] | select(.grade == "A")] | length) · B: \([(.sources // [])[] | select(.grade == "B")] | length) · C: \([(.sources // [])[] | select(.grade == "C")] | length)_"
        ' "$LEDGER"
    } | _write_atomic "$TOPIC_DIR/sources.md"
    {
        _template_preamble findings-template "$topic" "$rid" || true
        jq -r '
          def cell: tostring | gsub("\\|"; "\\|") | gsub("\r?\n"; "<br>");
          def strike($on): if $on then "~~" + . + "~~" else . end;
          "| ID | Claim | Evidence | Confidence | Status | RQ |",
          "|----|-------|----------|------------|--------|----|",
          ((.findings // [])[] | (.status == "superseded") as $x
            | "| \(.id | strike($x)) | \(.claim | cell | strike($x)) | \((.sources // []) | join(", ")) | \(.confidence) | \(.status)\(if .superseded_by then " → " + .superseded_by else "" end)\(if .decision then " (" + .decision + ")" else "" end)\(if (.note // "") != "" then ": " + (.note | cell) else "" end) | \(.rq // "") |"),
          "",
          "_\((.findings // []) | length) findings · verified: \([(.findings // [])[] | select(.status == "verified")] | length) · unverified: \([(.findings // [])[] | select(.status == "unverified")] | length) · conflicting: \([(.findings // [])[] | select(.status == "conflicting")] | length) · superseded: \([(.findings // [])[] | select(.status == "superseded")] | length)_"
        ' "$LEDGER"
    } | _write_atomic "$TOPIC_DIR/findings.md"
    {
        _template_preamble decisions-template "$topic" "$rid" || true
        jq -r '
          def cell: tostring | gsub("\\|"; "\\|") | gsub("\r?\n"; "<br>");
          "| ID | Date | Decision | Alternatives | Rationale | Affects |",
          "|----|------|----------|--------------|-----------|---------|",
          ((.decisions // [])[] | "| \(.id) | \(.date) | \(.decision | cell) | \(.alternatives // "" | cell) | \(.rationale | cell) | \(.affects // "" | cell) |")
        ' "$LEDGER"
    } | _write_atomic "$TOPIC_DIR/decisions.md"
}

# Render workers/<task>-findings.md from a worker ledger and finish payload.
_render_worker_file() {
    local task="$1" wledger="$2" payload="$3" out="$4"
    jq -r --argjson p "$payload" --arg task "$task" --arg rid "$TOPIC_ID" --arg now "$(_now)" '
      def cell: tostring | gsub("\\|"; "\\|") | gsub("\r?\n"; "<br>");
      "# Worker findings — \($task)",
      "",
      "- **Research topic:** \($rid)",
      "- **Task:** \(.task_line // $task)",
      "- **Status:** \($p.status // "done")",
      "- **Finished:** \($now)",
      "",
      "## Summary",
      "",
      ($p.summary // "_No summary provided._"),
      "",
      "## Open questions",
      "",
      (if (($p.open_questions // []) | length) == 0 then "- none" else (($p.open_questions // [])[] | "- " + tostring) end),
      "",
      "## Sources",
      "",
      "| ID | Title | URL / identifier | Type | Grade | Accessed | Excerpt / locator |",
      "|----|-------|------------------|------|-------|----------|-------------------|",
      ((.sources // [])[] | "| \(.id) | \(.title | cell) | \(.url | cell) | \(.type) | \(.grade) | \(.accessed) | \(.excerpt | cell) |"),
      "",
      "## Findings",
      "",
      "| ID | Claim | Evidence | Confidence | Status | RQ |",
      "|----|-------|----------|------------|--------|----|",
      ((.findings // [])[] | "| \(.id) | \(.claim | cell) | \((.sources // []) | join(", ")) | \(.confidence) | \(.status) | \(.rq // "") |")
    ' "$wledger" | _write_atomic "$out"
}

# ---------------------------------------------------------------------------
# Turn log helpers
# ---------------------------------------------------------------------------

# Print the last N TURN entries (and any checkpoint markers among them).
_last_turn_entries() {
    local n="$1"
    [ -f "$TURN_LOG" ] || return 0
    awk -v n="$n" '
      /^### TURN-[0-9]+/ { starts[++c] = NR }
      { lines[NR] = $0 }
      END {
        if (c == 0) exit
        from = (c > n) ? starts[c - n + 1] : starts[1]
        for (i = from; i <= NR; i++) print lines[i]
      }' "$TURN_LOG"
}

# JSON array of TURN numbers present in the turn log, in order.
_turn_numbers_json() {
    if [ ! -f "$TURN_LOG" ]; then printf '[]'; return 0; fi
    grep -oE '^### TURN-[0-9]+' "$TURN_LOG" 2>/dev/null | sed -E 's/^### TURN-0*//; s/^$/0/' \
        | jq -R -s 'split("\n") | map(select(length > 0) | tonumber)'
}

_turn_id() { printf 'TURN-%04d' "$1"; }

# Commit the topic directory if auto_commit is on and git is usable.
# Prints "true" when a commit was made, "false" otherwise.
_git_commit_topic() {
    local msg="$1"
    if [ "$(_cfg_bool auto_commit true)" != "true" ]; then printf 'false'; return 0; fi
    command -v git >/dev/null 2>&1 || { printf 'false'; return 0; }
    git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1 || { printf 'false'; return 0; }
    git -C "$ROOT" add -- "$TOPIC_REL" >/dev/null 2>&1 || { printf 'false'; return 0; }
    if git -C "$ROOT" diff --cached --quiet -- "$TOPIC_REL" 2>/dev/null; then printf 'false'; return 0; fi
    if git -C "$ROOT" commit -q -m "$msg" -- "$TOPIC_REL" >/dev/null 2>&1; then
        printf 'true'
    else
        printf 'false'
    fi
}
