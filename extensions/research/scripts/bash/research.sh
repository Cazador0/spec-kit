#!/usr/bin/env bash
# Spec-Driven Research engine (Bash + jq).
#
# The model decides WHAT to record; this engine decides identity (S###, F###,
# D###, T###, TURN-####), validates references, renders Markdown views,
# advances state and evaluates gates. Every agent-facing command prints JSON.
#
# Usage: research.sh <command> [args]      (run `research.sh help`)
# Contract: extensions/research/docs/ARCHITECTURE.md

set -euo pipefail

SCRIPT_DIR="$(CDPATH="" cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=research-common.sh
. "$SCRIPT_DIR/research-common.sh"
# shellcheck source=research-hooks.sh
. "$SCRIPT_DIR/research-hooks.sh"

OPT_DIR=""

# ---------------------------------------------------------------------------
# jq programs
# ---------------------------------------------------------------------------

# Validate a record payload against a ledger and mint IDs. Pure: returns the
# new ledger plus bookkeeping; the caller performs the writes.
_payload_program() {
cat <<'JQ'
def nz: (. != null) and ((type != "string") or (length > 0));
def pad($w): tostring as $s
  | if ($s | length) >= $w then $s
    else ([range(0; $w - ($s | length))] | map("0") | join("")) + $s end;
def maxnum($ids; $re): [ $ids[] | select(type == "string") | capture($re) | .n | tonumber ] | (max // 0);
def normurl: tostring | ascii_downcase | sub("#.*$"; "") | sub("/+$"; "");
def isdate: type == "string" and test("^\\d{4}-\\d{2}-\\d{2}$");
def arr: if . == null then [] elif type == "array" then . else [.] end;
def oneline: tostring | gsub("\r?\n"; " ");

($worker | length > 0) as $wm
| (if $turn_id == "" then null else $turn_id end) as $tid
| (if $wm then "S-" + $worker + "-" else "S" end) as $spre
| (if $wm then "F-" + $worker + "-" else "F" end) as $fpre
| (if $wm then 2 else 3 end) as $w
| ("^" + $spre + "(?<n>\\d+)$") as $sre
| ("^" + $fpre + "(?<n>\\d+)$") as $fre
| ($p | if type == "object" then . else {} end) as $P
| ($P.sources | arr) as $in_sources
| ($P.findings | arr) as $in_findings
| ($P.finding_updates | arr) as $in_updates
| ($P.decisions | arr) as $in_decisions
| ($P.tasks_done | arr | map(tostring)) as $in_tasks
| {
    errors: [], warnings: [], minted: $ext, dups: {},
    sources: ($L.sources // []), findings: ($L.findings // []), decisions: ($L.decisions // []),
    added_s: [], added_f: [], added_d: [], updated_f: [], turn: null
  }
| (if ($p | type) != "object" then .errors += ["payload must be a JSON object"] else . end)
| (if $wm then
     reduce ("decisions", "tasks_done", "merge_workers", "turn") as $k (.;
       if $P[$k] != null then .errors += ["\($k) is not allowed in a worker record (constitution Article VIII)"] else . end)
   else . end)
| ([ ($in_sources[], $in_findings[], $in_decisions[]) | objects | .key | select(. != null) ]) as $keys
| (if ($keys | length) != ($keys | unique | length)
     then .errors += ["payload keys must be unique across sources, findings and decisions"] else . end)
| (if ([ $keys[] | select((type != "string") or test("^(S|F|D|T)[-0-9]") or test("^TURN-")) ] | length) > 0
     then .errors += ["keys must be short handles such as \"a\" or \"f1\", not IDs"] else . end)

# ---- sources ---------------------------------------------------------------
| reduce ($in_sources | to_entries[]) as $e (.;
    $e.value as $s | "sources[\($e.key)]" as $at
    | if ($s | type) != "object" then .errors += ["\($at): must be an object"]
      else
        ([ (if ($s.title | nz) then empty else "\($at): title is required" end),
           (if ($s.url | nz) then empty else "\($at): url (or an identifier such as a DOI) is required" end),
           (if ($s.excerpt | nz) then empty else "\($at): excerpt (verbatim quote or locator) is required - constitution Article IV" end),
           (if (["A", "B", "C"] | index($s.grade)) != null then empty else "\($at): grade must be A, B or C - constitution Article V" end),
           (if ($types | index($s.type // "other")) != null then empty else "\($at): type must be one of \($types | join(", "))" end),
           (if (($s.accessed // $today) | isdate) then empty else "\($at): accessed must be YYYY-MM-DD" end)
         ]) as $errs
        | if ($errs | length) > 0 then .errors += $errs
          else
            ($s.url | normurl) as $nu
            | ([ .sources[] | select((.url | normurl) == $nu) ] | first) as $dup
            | if $dup != null then
                .dups[($s.key // $s.url | tostring)] = $dup.id
                | (if $s.key != null then .minted[$s.key] = $dup.id else . end)
              else
                ($spre + ((maxnum([.sources[].id]; $sre) + 1) | pad($w))) as $id
                | .sources += [{
                    id: $id, title: ($s.title | oneline), url: ($s.url | tostring),
                    type: ($s.type // "other"), grade: $s.grade,
                    accessed: ($s.accessed // $today), excerpt: ($s.excerpt | tostring),
                    turn: $tid, origin: (if $wm then $worker else null end)
                  }]
                | .added_s += [$id]
                | (if $s.key != null then .minted[$s.key] = $id else . end)
              end
          end
      end)

# ---- decisions (before findings so findings can reference them) -------------
| reduce ($in_decisions | to_entries[]) as $e (.;
    $e.value as $d | "decisions[\($e.key)]" as $at
    | if ($d | type) != "object" then .errors += ["\($at): must be an object"]
      elif (($d.decision | nz) and ($d.rationale | nz)) | not then
        .errors += ["\($at): decision and rationale are required"]
      else
        ("D" + ((maxnum([.decisions[].id]; "^D(?<n>\\d+)$") + 1) | pad(3))) as $id
        | .decisions += [{
            id: $id, date: $today, decision: ($d.decision | oneline),
            alternatives: ($d.alternatives // "" | oneline), rationale: ($d.rationale | oneline),
            affects: ($d.affects // "" | oneline), turn: $tid
          }]
        | .added_d += [$id]
        | (if $d.key != null then .minted[$d.key] = $id else . end)
      end)

# ---- findings ------------------------------------------------------------------
| reduce ($in_findings | to_entries[]) as $e (.;
    $e.value as $f | "findings[\($e.key)]" as $at | . as $acc
    | if ($f | type) != "object" then .errors += ["\($at): must be an object"]
      else
        ($f.sources | arr | map(tostring)) as $refs
        | ($refs | map(. as $r
            | if ($acc.minted[$r] // null) != null then $acc.minted[$r]
              elif ([$acc.sources[].id] | index($r)) != null then $r
              else null end)) as $resolved
        | ([ range(0; $refs | length) | select($resolved[.] == null) | $refs[.] ]) as $unknown
        | ($f.decision // null | if . == null then null else tostring end) as $dref
        | (if $dref == null then null
           elif ($acc.minted[$dref] // null) != null then $acc.minted[$dref]
           elif ([$acc.decisions[].id] | index($dref)) != null then $dref
           else "?" end) as $dec
        | ([ (if ($f.claim | nz) then empty else "\($at): claim is required" end),
             (if (["high", "medium", "low"] | index($f.confidence)) != null then empty else "\($at): confidence must be high, medium or low" end),
             (if (($f.rq // "") | tostring | test("^RQ\\d+$")) then empty else "\($at): rq is required (e.g. \"RQ1\")" end),
             (if ($f.rq != null) and (($rqs | length) > 0) and (($rqs | index($f.rq | tostring)) == null)
                then "\($at): \($f.rq) is not defined in research-spec.md" else empty end),
             (if ($f.status == null) or ((["verified", "unverified", "conflicting"] | index($f.status)) != null)
                then empty else "\($at): status must be verified, unverified or conflicting" end),
             (if ($unknown | length) > 0 then "\($at): unknown source reference(s) \($unknown | join(", ")) - register them in \"sources\" first" else empty end),
             (if $dec == "?" then "\($at): unknown decision reference \($dref)" else empty end)
           ]) as $errs
        | if ($errs | length) > 0 then .errors += $errs
          else
            ($resolved | unique) as $srcs
            | (if ($srcs | length) == 0 then "unverified" else ($f.status // "verified") end) as $status
            | (if (($srcs | length) == 0) and (($f.status // "verified") != "unverified")
                 then .warnings += ["\($at): no sources - recorded as unverified (constitution Article IV)"] else . end)
            | (if ($status == "conflicting") and ($dec == null)
                 then .warnings += ["\($at): conflicting finding without a decision - the verification gate will require one (Article V)"] else . end)
            | ($fpre + ((maxnum([.findings[].id]; $fre) + 1) | pad($w))) as $id
            | .findings += [{
                id: $id, claim: ($f.claim | oneline), sources: $srcs, confidence: $f.confidence,
                status: $status, rq: ($f.rq | tostring), turn: $tid, note: ($f.note // "" | oneline),
                superseded_by: null, decision: $dec, origin: (if $wm then $worker else null end)
              }]
            | .added_f += [$id]
            | (if $f.key != null then .minted[$f.key] = $id else . end)
          end
      end)

# ---- finding updates ------------------------------------------------------------
| reduce ($in_updates | to_entries[]) as $e (.;
    $e.value as $u | "finding_updates[\($e.key)]" as $at | . as $acc
    | (($u.id // "") | tostring) as $raw
    | (($acc.minted[$raw] // $raw)) as $fid
    | ([ $acc.findings[].id ] | index($fid)) as $idx
    | if ($u | type) != "object" then .errors += ["\($at): must be an object"]
      elif $idx == null then .errors += ["\($at): unknown finding \($raw)"]
      elif $wm and (($fid | startswith("F-" + $worker + "-")) | not) then
        .errors += ["\($at): workers may only update their own findings"]
      else
        $acc.findings[$idx] as $old
        | def ref($r; $pool): if $r == null then null
            else ($r | tostring) as $s
            | if ($acc.minted[$s] // null) != null then $acc.minted[$s]
              elif ($pool | index($s)) != null then $s
              else "?" end end;
          ref($u.superseded_by; [ $acc.findings[].id ]) as $sup
        | ref($u.decision; [ $acc.decisions[].id ]) as $dec
        | ($u.add_sources | arr | map(ref(.; [ $acc.sources[].id ]))) as $adds
        | ($u.status // $old.status) as $newstatus
        | (($old.sources + ($adds | map(select(. != "?")))) | unique) as $newsrcs
        | ([ (if ($u.status != null) and ((["verified", "unverified", "conflicting", "superseded"] | index($u.status)) == null)
                then "\($at): invalid status \($u.status)" else empty end),
             (if ($u.confidence != null) and ((["high", "medium", "low"] | index($u.confidence)) == null)
                then "\($at): invalid confidence \($u.confidence)" else empty end),
             (if $sup == "?" then "\($at): unknown superseded_by reference \($u.superseded_by)" else empty end),
             (if $dec == "?" then "\($at): unknown decision reference \($u.decision)" else empty end),
             (if ($adds | index("?")) != null then "\($at): unknown source reference in add_sources" else empty end),
             (if ($newstatus == "superseded") and ($sup == null) and ($old.superseded_by == null)
                 and ((($u.note // $old.note // "") | length) == 0)
                then "\($at): superseding requires superseded_by or a note - constitution Article X" else empty end),
             (if ($newstatus == "verified") and (($newsrcs | length) == 0)
                then "\($at): a finding without sources cannot be verified - constitution Article IV" else empty end)
           ]) as $errs
        | if ($errs | length) > 0 then .errors += $errs
          else
            ($old + {
                status: $newstatus,
                confidence: ($u.confidence // $old.confidence),
                sources: $newsrcs,
                note: (if $u.note != null then ($u.note | oneline) else $old.note end),
                superseded_by: ($sup // $old.superseded_by),
                decision: ($dec // $old.decision)
            }) as $new
            | .findings[$idx] = ($new + {history: (($old.history // []) + [{
                turn: $tid, date: $today,
                changes: ([ "status", "confidence", "sources", "note", "superseded_by", "decision" ]
                          | map(select($old[.] != $new[.]))
                          | map({key: ., value: {from: $old[.], to: $new[.]}}) | from_entries)
              }])})
            | .updated_f += [$fid]
          end
      end)

# ---- tasks ----------------------------------------------------------------------
| ([ $in_tasks[] | select(($tasks | index(.)) == null) ]) as $badtasks
| (if ($badtasks | length) > 0 then .errors += ["tasks_done: unknown task id(s) \($badtasks | join(", "))"] else . end)

# ---- turn -----------------------------------------------------------------------
| (if $wm then .
   elif $P.turn == null then
     (if $require_turn then .errors += ["turn is required: {\"task\", \"intent\", \"actions\", \"learned\", \"next\"}"] else . end)
   elif ($P.turn | type) != "object" then .errors += ["turn must be an object"]
   else
     . as $acc | $P.turn as $t
     | (($t.task // "none") | tostring) as $tk
     | ([ (if ($t.intent | nz) then empty else "turn.intent is required" end),
          (if ($t.next | nz) then empty else "turn.next is required (next task + first action)" end),
          (if ($tk == "none") or ($tk == "-") or ($tk == "") or (($tasks | index($tk)) != null)
             then empty else "turn.task \($tk) is not in research-tasks.md" end)
        ]) as $errs
     | ($t.learned | arr | map(if type == "object" then {text: (.text // "" | oneline), refs: (.refs | arr | map(tostring))}
                               else {text: (. | oneline), refs: []} end)) as $learned
     | ([ $acc.sources[].id ] + [ $acc.findings[].id ] + [ $acc.decisions[].id ]) as $pool
     | ($learned | map(.refs | map(. as $r
         | if ($acc.minted[$r] // null) != null then $acc.minted[$r]
           elif ($pool | index($r)) != null then $r
           else "?" + $r end))) as $lrefs
     | ([ $lrefs[][] | select(startswith("?")) | ltrimstr("?") ]) as $unk
     | if (($errs | length) > 0) or (($unk | length) > 0) then
         .errors += ($errs + (if ($unk | length) > 0 then ["turn.learned: unknown reference(s) \($unk | join(", "))"] else [] end))
       else
         .turn = {
           task: (if $tk == "" or $tk == "-" then "none" else $tk end),
           intent: ($t.intent | oneline),
           actions: ($t.actions | arr | map(oneline)),
           learned: [ range(0; $learned | length) | {text: $learned[.].text, refs: ($lrefs[.] | unique)} ],
           next: ($t.next | oneline)
         }
       end
   end)

# ---- result ---------------------------------------------------------------------
| {
    errors: .errors, warnings: .warnings,
    ledger: ($L + {sources: .sources, findings: .findings}
             + (if $wm then {} else {decisions: .decisions} end)),
    minted: (.minted | with_entries(select(.key as $k | ($ext | has($k)) | not))),
    duplicates: .dups,
    added: {sources: .added_s, findings: .added_f, decisions: .added_d},
    updated: (.updated_f | unique),
    tasks_done: $in_tasks,
    turn: .turn,
    open_questions: (if $P.open_questions == null then null else ($P.open_questions | arr | map(oneline)) end)
  }
JQ
}

# Merge finished worker ledgers into the main ledger, re-minting IDs.
_merge_program() {
cat <<'JQ'
def pad($w): tostring as $s
  | if ($s | length) >= $w then $s
    else ([range(0; $w - ($s | length))] | map("0") | join("")) + $s end;
def maxnum($ids; $re): [ $ids[] | select(type == "string") | capture($re) | .n | tonumber ] | (max // 0);
def normurl: tostring | ascii_downcase | sub("#.*$"; "") | sub("/+$"; "");
(if $turn_id == "" then null else $turn_id end) as $tid
| reduce $W[] as $wl ({ledger: $L, map: {}, merged: [], added_s: [], added_f: []};
    reduce ($wl.sources // [])[] as $s (.;
      ($s.url | normurl) as $nu
      | ([ .ledger.sources[] | select((.url | normurl) == $nu) ] | first) as $dup
      | if $dup != null then .map[$s.id] = $dup.id
        else
          ("S" + ((maxnum([.ledger.sources[].id]; "^S(?<n>\\d+)$") + 1) | pad(3))) as $id
          | .ledger.sources += [$s + {id: $id, origin: $wl.task, turn: ($tid // $s.turn)}]
          | .map[$s.id] = $id | .added_s += [$id]
        end)
    | reduce ($wl.findings // [])[] as $f (.;
        . as $acc
        | ("F" + ((maxnum([.ledger.findings[].id]; "^F(?<n>\\d+)$") + 1) | pad(3))) as $id
        | (($f.sources // []) | map($acc.map[.] // empty) | unique) as $srcs
        | .ledger.findings += [$f + {
            id: $id, sources: $srcs, origin: $wl.task, turn: ($tid // $f.turn),
            status: (if ($srcs | length) == 0 and $f.status != "superseded" then "unverified" else $f.status end)
          }]
        | .map[$f.id] = $id | .added_f += [$id])
    | .merged += [$wl.task])
| .map as $m
| .ledger.findings |= map(
    if ((.superseded_by // "") | startswith("F-")) then .superseded_by = ($m[.superseded_by] // .superseded_by) else . end)
JQ
}

# Render one TURN entry (Markdown) from the normalized turn object.
_turn_entry_program() {
cat <<'JQ'
def items($a): if ($a | length) == 0 then "none" else ($a | join(", ")) end;
"",
"### \($tid) — \($ts) — task \($t.task)",
"",
"- **Intent:** \($t.intent)",
"- **Actions:**" + (if ($t.actions | length) == 0 then " none recorded" else "" end),
($t.actions[] | "  - " + .),
"- **Learned:**" + (if ($t.learned | length) == 0 then " nothing new" else "" end),
($t.learned[] | "  - " + .text + (if (.refs | length) > 0 then " → " + (.refs | join(", ")) else "" end)),
"- **Ledger:** +\($added.sources | length) sources (\(items($added.sources))) · +\($added.findings | length) findings (\(items($added.findings))) · +\($added.decisions | length) decisions (\(items($added.decisions))) · updated: \(items($updated))",
(if ($merged | length) > 0 then "- **Workers merged:** \($merged | join(", ")) (+\($merged_added.sources | length) sources: \(items($merged_added.sources)) · +\($merged_added.findings | length) findings: \(items($merged_added.findings)))" else empty end),
"- **Tasks completed:** \(items($tasks_done))",
"- **Files updated:** \($files | join(", "))",
"- **Open questions:** \(if $open == null then "unchanged" elif ($open | length) == 0 then "none" else ($open | join(" · ")) end)",
"- **Next:** \($t.next)"
JQ
}

# Gate evaluation. Emits {gate: {pass, issues}} for every gate.
_check_program() {
cat <<'JQ'
def placeholders: [ scan("\\[(?:TOPIC|DATE|###-topic)\\]|\\[FILL:|FILL-OR-DELETE") ] | length;
def result($issues): {pass: (($issues | length) == 0), issues: $issues};
($ledger.findings // []) as $F
| ($ledger.sources // []) as $S
| ($ledger.decisions // []) as $D
| ([ $S[].id ]) as $sids
| ([ $F[] | select(.status != "superseded") ]) as $live
| {
    scope: (if $has_spec | not then result(["research-spec.md is missing"]) else result([
      (if ($rqs | length) == 0 then "no research questions (RQ#) found in research-spec.md" else empty end),
      (($spec | [ scan("\\[NEEDS CLARIFICATION") ] | length) as $n
        | if $n > 3 then "\($n) [NEEDS CLARIFICATION] markers (max 3) - run the clarify command" else empty end),
      (if ($spec | test("(?i)success criteria")) then empty else "research-spec.md has no Success Criteria section" end),
      (if ($spec | placeholders) > 0 then "research-spec.md still contains template placeholders" else empty end)
    ]) end),
    plan: (if $has_plan | not then result(["research-plan.md is missing"]) else result([
      (if ($plan | test("(?i)constitution check")) then empty else "research-plan.md has no Constitution Check section" end),
      (if ($plan | placeholders) > 0 then "research-plan.md still contains template placeholders" else empty end)
    ]) end),
    tasks: result([
      (if ($tasks | length) == 0 then "research-tasks.md has no T### tasks" else empty end),
      (if ($tasks_text | placeholders) > 0 then "research-tasks.md still contains [FILL] placeholders" else empty end),
      ($tasks[] | select(.parallel and .rq == null) | "\(.id) is a [P] task without an [RQ#] tag (workers need one)")
    ]),
    coverage: result([
      $rqs[] as $rq
      | ([ $live[] | select(.rq == $rq and .status == "verified") ]) as $vf
      | ([ $vf[].sources[] ] | unique) as $vs
      | (if ($vf | length) == 0 then "\($rq) has no verified finding" else empty end),
        (if ($vf | length) > 0 and ($vs | length) < $min_sources
           then "\($rq) cites \($vs | length) distinct source(s); needs \($min_sources)" else empty end)
    ]),
    verification: result([
      ($live[] | select(.status == "unverified") | "\(.id) is unverified - verify it, supersede it, or mark it conflicting"),
      ($live[] | select(.status == "conflicting" and (.decision == null)) | "\(.id) is conflicting but references no decision (Article V)"),
      ($F[] | . as $f | (.sources // [])[] | select(($sids | index(.)) == null) | "\($f.id) cites unknown source \(.)"),
      ($S[] | select(((.url // "") == "") or ((.excerpt // "") == "") or ((.accessed // "") == ""))
            | "\(.id) is missing url, excerpt or accessed date")
    ]),
    synthesis: (if $has_synthesis | not then result(["synthesis.md is missing"]) else
      ([ $synthesis | scan("\\bF\\d{3,}\\b") ] | unique) as $refs
      | result([
          (if ($refs | length) == 0 then "synthesis.md cites no findings (F###)" else empty end),
          ($refs[] as $r | ([ $F[] | select(.id == $r) ] | first) as $f
            | if $f == null then "synthesis.md cites unknown finding \($r)"
              elif ($f.status == "unverified") then "synthesis.md cites unverified finding \($r) (Article IV)"
              elif ($f.status == "superseded") then "synthesis.md cites superseded finding \($r)"
              else empty end),
          (if ($synthesis | test("\\[UNVERIFIED\\]")) then "synthesis.md contains [UNVERIFIED] claims" else empty end),
          (if ($synthesis | test("\\[NEEDS CLARIFICATION")) then "synthesis.md contains [NEEDS CLARIFICATION] markers" else empty end),
          (if ($synthesis | placeholders) > 0 then "synthesis.md still contains template placeholders" else empty end)
        ]) end),
    integrity: result([
      (if $turns != [range(1; ($state.turn // 0) + 1)]
         then "turn log TURN ids are not contiguous 1..\($state.turn // 0) (found \($turns | length) entries)" else empty end),
      (([ $S[].id ] | length) != ([ $S[].id ] | unique | length) | if . then "duplicate source ids in ledger" else empty end),
      (([ $F[].id ] | length) != ([ $F[].id ] | unique | length) | if . then "duplicate finding ids in ledger" else empty end),
      (($state.workers // {}) | to_entries[] | select(.value.status == "running" or .value.status == "done")
         | "worker \(.key) is \(.value.status) but not merged")
    ])
  }
JQ
}

# ---------------------------------------------------------------------------
# Payload application (the RECORD core). Caller must hold the topic lock.
# Usage: _apply_payload <payload-json> <worker-task|""> <require_turn: true|false>
# ---------------------------------------------------------------------------

_rqs_json() {
    if [ -f "$SPEC" ]; then
        grep -oE '\bRQ[0-9]+\b' "$SPEC" 2>/dev/null | sort -u | jq -R -s 'split("\n") | map(select(length > 0))'
    else
        printf '[]'
    fi
}

_apply_payload() {
    local payload="$1" wtask="$2" require_turn="$3"
    local tasks_json task_ids rqs ledger_file wstatus merge_list="" ext='{}' merged='[]' merged_added='{"sources":[],"findings":[]}'
    local base_ledger turn_n=0 turn_id="" result

    if ! printf '%s' "$payload" | jq -e 'type == "object"' >/dev/null 2>&1; then
        _die "payload must be a JSON object"
    fi

    tasks_json="$(_tasks_json "$TASKS")"
    task_ids="$(printf '%s' "$tasks_json" | jq -c 'map(.id)')"
    rqs="$(_rqs_json)"

    if [ -n "$wtask" ]; then
        wstatus="$(jq -r --arg t "$wtask" '.workers[$t].status // ""' "$STATE")"
        [ "$wstatus" = "running" ] || _die "Worker $wtask is not running (status: ${wstatus:-not dispatched}). Dispatch it first: $ENGINE_REL worker dispatch $wtask"
        ledger_file="$WORKERS_DIR/$wtask-ledger.json"
        [ -f "$ledger_file" ] || _die "Worker ledger missing: $(_rel "$ledger_file")"
    else
        ledger_file="$LEDGER"
        merge_list="$(printf '%s' "$payload" | jq -r '(.merge_workers // []) | if type == "array" then .[] else . end | tostring')"
    fi

    # A turn number is minted only for main-thread records that carry a turn.
    if [ -z "$wtask" ] && printf '%s' "$payload" | jq -e '.turn != null' >/dev/null 2>&1; then
        turn_n=$(( $(jq -r '.turn // 0' "$STATE") + 1 ))
        turn_id="$(_turn_id "$turn_n")"
    fi

    base_ledger="$(cat "$ledger_file")"

    # Merge finished workers first so the payload may reference their IDs.
    if [ -n "$merge_list" ]; then
        local t st wl_files=()
        while IFS= read -r t; do
            [ -n "$t" ] || continue
            st="$(jq -r --arg t "$t" '.workers[$t].status // ""' "$STATE")"
            case "$st" in
                done) wl_files+=("$WORKERS_DIR/$t-ledger.json") ;;
                merged) _die "Worker $t is already merged" ;;
                *) _die "Worker $t cannot be merged (status: ${st:-not dispatched}); it must run 'worker finish' first" ;;
            esac
        done <<< "$merge_list"
        local mres
        mres="$(jq -n --argjson L "$base_ledger" --arg turn_id "$turn_id" \
                --argjson W "$(jq -s '.' "${wl_files[@]}")" "$(_merge_program)")" \
            || _die "worker merge failed"
        base_ledger="$(printf '%s' "$mres" | jq -c '.ledger')"
        ext="$(printf '%s' "$mres" | jq -c '.map')"
        merged="$(printf '%s' "$mres" | jq -c '.merged')"
        merged_added="$(printf '%s' "$mres" | jq -c '{sources: .added_s, findings: .added_f}')"
    fi

    result="$(jq -n \
        --argjson p "$payload" \
        --argjson L "$base_ledger" \
        --argjson tasks "$task_ids" \
        --argjson rqs "$rqs" \
        --argjson types "$RESEARCH_SOURCE_TYPES" \
        --argjson ext "$ext" \
        --argjson require_turn "$require_turn" \
        --arg today "$(_today)" \
        --arg turn_id "$turn_id" \
        --arg worker "$wtask" \
        "$(_payload_program)")" || _die "payload validation crashed (is the payload well-formed?)"

    if [ "$(printf '%s' "$result" | jq '.errors | length')" -gt 0 ]; then
        printf '%s' "$result" | jq '{error: "record rejected; nothing was written", details: .errors, warnings: .warnings}'
        printf 'research: record rejected\n' >&2
        exit 1
    fi

    # ---- writes -------------------------------------------------------------
    local files=() tasks_done_json new_ledger
    new_ledger="$(printf '%s' "$result" | jq '.ledger')"
    if [ "$new_ledger" != "$(printf '%s' "$base_ledger" | jq '.')" ] || [ -n "$merge_list" ]; then
        printf '%s\n' "$new_ledger" | _write_atomic "$ledger_file"
        if [ -z "$wtask" ]; then
            _render_views
            files+=("ledger.json" "sources.md" "findings.md" "decisions.md")
        else
            files+=("workers/$wtask-ledger.json")
        fi
    fi

    tasks_done_json="$(printf '%s' "$result" | jq -c --argjson m "$merged" '(.tasks_done + $m) | unique')"
    if [ "$(printf '%s' "$tasks_done_json" | jq 'length')" -gt 0 ]; then
        # shellcheck disable=SC2046
        _mark_tasks_done $(printf '%s' "$tasks_done_json" | jq -r '.[]')
        files+=("research-tasks.md")
    fi

    if [ -n "$wtask" ]; then
        _state_update '.workers[$t].last_record_at = $now' --arg t "$wtask" --arg now "$(_now)"
        printf '%s' "$result" | jq --arg w "$wtask" '{
            WORKER: $w, MINTED: .minted, DUPLICATES: .duplicates, ADDED: .added,
            UPDATED: .updated, WARNINGS: .warnings}'
        return 0
    fi

    local sched next_task checkpoint=false committed=false budget every open_json has_turn
    has_turn="$( [ -n "$turn_id" ] && printf true || printf false )"
    budget="$(_cfg_int turn_budget 200)"
    every="$(_cfg_int checkpoint_every 10)"
    sched="$(_schedule_json "$(_tasks_json "$TASKS")" "$(_cfg_int max_workers 3)")"
    next_task="$(printf '%s' "$sched" | jq -r '.next_task // ""')"
    open_json="$(printf '%s' "$result" | jq -c '.open_questions')"

    if [ "$has_turn" = "true" ]; then
        files+=("notes/turn-log.md" "state.json")
        if [ "$every" -gt 0 ] && [ $((turn_n % every)) -eq 0 ]; then checkpoint=true; fi
        {
            printf '%s' "$result" | jq -r \
                --arg tid "$turn_id" --arg ts "$(_now)" \
                --argjson files "$(printf '%s\n' "${files[@]}" | jq -R -s 'split("\n") | map(select(length > 0)) | unique')" \
                --argjson merged "$merged" --argjson merged_added "$merged_added" \
                --argjson tasks_done "$tasks_done_json" --argjson open "$open_json" \
                '.turn as $t | .added as $added | .updated as $updated | '"$(_turn_entry_program)"
        } >> "$TURN_LOG"
    fi

    _state_update '
        (if $has_turn then
            .turn = $n | .last_turn_at = $now | .tool_calls_since_note = 0 | .stop_blocks = 0
         else . end)
        | .next_task = (if $next == "" then null else $next end)
        | (if $open != null then .open_questions = $open else . end)
        | .workers = (reduce $merged[] as $m ((.workers // {});
              .[$m] = ((.[$m] // {}) + {status: "merged", merged_at: $now})))
        | (if $cp then .last_checkpoint = $tid else . end)' \
        --argjson has_turn "$has_turn" --argjson n "$turn_n" --arg now "$(_now)" \
        --arg next "$next_task" --argjson open "$open_json" --argjson merged "$merged" \
        --argjson cp "$checkpoint" --arg tid "$turn_id"

    if [ "$checkpoint" = "true" ]; then
        committed="$(_git_commit_topic "research($TOPIC_ID): checkpoint $turn_id")"
    fi

    local loop
    loop="$(_loop_status)"
    printf '%s' "$result" | jq \
        --arg tid "$turn_id" --argjson n "$turn_n" --arg next "$next_task" \
        --argjson cp "$checkpoint" --argjson committed "$committed" \
        --argjson remaining "$(( budget - $(jq -r '.turn // 0' "$STATE") ))" \
        --argjson merged "$merged" --argjson merged_added "$merged_added" \
        --argjson tasks_done "$tasks_done_json" --arg loop "$loop" '{
          TURN_ID: (if $tid == "" then null else $tid end), TURN: (if $tid == "" then null else $n end),
          MINTED: .minted, DUPLICATES: .duplicates, ADDED: .added, UPDATED: .updated,
          MERGED: $merged, MERGED_ADDED: $merged_added, TASKS_DONE: $tasks_done,
          NEXT_TASK: (if $next == "" then null else $next end),
          CHECKPOINT: $cp, COMMITTED: $committed, BUDGET_REMAINING: $remaining,
          LOOP: $loop, WARNINGS: .warnings}'
}

# Read a JSON payload from --input <file|-> (default: stdin).
_read_payload() {
    local src="${1:--}"
    if [ "$src" = "-" ]; then cat; else
        [ -f "$src" ] || _die "Input file not found: $src"
        cat "$src"
    fi
}

# ---------------------------------------------------------------------------
# Loop status (CONTINUE | DONE | BUDGET | BLOCKED | PAUSED | NONE)
# ---------------------------------------------------------------------------

_loop_status() {
    [ -f "${STATE:-}" ] || { printf 'NONE'; return 0; }
    local status turn budget sched open running
    status="$(jq -r '.status // "active"' "$STATE")"
    case "$status" in
        paused) printf 'PAUSED'; return 0 ;;
        blocked) printf 'BLOCKED'; return 0 ;;
        complete) printf 'DONE'; return 0 ;;
    esac
    turn="$(jq -r '.turn // 0' "$STATE")"
    budget="$(_cfg_int turn_budget 200)"
    if [ "$turn" -ge "$budget" ]; then printf 'BUDGET'; return 0; fi
    sched="$(_schedule_json "$(_tasks_json "$TASKS")" "$(_cfg_int max_workers 3)")"
    open="$(printf '%s' "$sched" | jq -r '.evidence_open')"
    running="$(jq -r '[(.workers // {}) | to_entries[] | select(.value.status == "running" or .value.status == "done")] | length' "$STATE")"
    if [ "$(printf '%s' "$sched" | jq -r '.total')" -eq 0 ]; then printf 'CONTINUE'; return 0; fi
    if [ "$open" -eq 0 ] && [ "$running" -eq 0 ]; then printf 'DONE'; return 0; fi
    printf 'CONTINUE'
}

# ---------------------------------------------------------------------------
# Gate evaluation
# ---------------------------------------------------------------------------

# Prints the full gate JSON ({scope: {pass, issues}, ...}).
_evaluate_gates() {
    local spec="" plan="" synth="" has_spec=false has_plan=false has_synth=false
    [ -f "$SPEC" ] && { spec="$(cat "$SPEC")"; has_spec=true; }
    [ -f "$PLAN" ] && { plan="$(cat "$PLAN")"; has_plan=true; }
    [ -f "$SYNTHESIS" ] && { synth="$(cat "$SYNTHESIS")"; has_synth=true; }
    jq -n \
        --arg spec "$spec" --arg plan "$plan" --arg synthesis "$synth" \
        --argjson has_spec "$has_spec" --argjson has_plan "$has_plan" --argjson has_synthesis "$has_synth" \
        --argjson rqs "$(_rqs_json)" \
        --argjson tasks "$(_tasks_json "$TASKS")" \
        --arg tasks_text "$( [ -f "$TASKS" ] && cat "$TASKS" || true )" \
        --argjson ledger "$(cat "$LEDGER")" \
        --argjson state "$(cat "$STATE")" \
        --argjson turns "$(_turn_numbers_json)" \
        --argjson min_sources "$(_cfg_int min_sources_per_rq 2)" \
        "$(_check_program)"
}

# ---------------------------------------------------------------------------
# Commands
# ---------------------------------------------------------------------------

cmd_help() {
    cat <<EOF
Spec-Driven Research engine $RESEARCH_ENGINE_VERSION (bash)

Usage: research.sh <command> [--dir <topic>] [args]

  create --topic "<text>" [--short-name slug]   new research/###-slug topic (activates it)
  preflight                                     READ step: resolve topic, print state JSON
  record [--worker T###] [--input <file|->]     RECORD step: ledger + tasks + TURN + state (stdin JSON)
  source add --title --url --type --grade --excerpt [--accessed]
  finding add --claim --sources S001,S002 --confidence --rq [--status] [--note]
  finding update F### [--status] [--confidence] [--superseded-by F###] [--decision D###] [--note]
  decision add --decision --rationale [--alternatives] [--affects]
  task done T###... | task add --phase <text> --desc <text> [--parallel] [--rq RQ#] [--depends T###] | task list
  phase <intake|clarify|plan|tasks|evidence|verify|synthesis|complete> [--force --reason <text>]
  worker dispatch T###...|--auto | worker finish T### [--input] | worker merge T###...|--all | worker status
  check [--gate <scope|plan|tasks|coverage|verification|synthesis|integrity|all>] [--strict]
  status [--json] | list [--json] | context [--turns N] [--format md|hook] | loop-status [--json]
  scaffold <plan|tasks|synthesis|checklist|spec> [--force]   create a topic file from its template
  render | checkpoint [--reason <text>] | activate | pause
  setup [--claude] [--constitution] [--shell sh|ps] [--allow-headless] [--uninstall]
  hook <post-tool-use|pre-tool-use|stop|subagent-stop|session-start|pre-compact>
EOF
}

cmd_create() {
    local topic="" short=""
    while [ $# -gt 0 ]; do
        case "$1" in
            --topic) [ $# -ge 2 ] || _die "--topic needs a value"; topic="$2"; shift 2 ;;
            --topic=*) topic="${1#*=}"; shift ;;
            --short-name) [ $# -ge 2 ] || _die "--short-name needs a value"; short="$2"; shift 2 ;;
            --short-name=*) short="${1#*=}"; shift ;;
            --json) shift ;;
            *) topic="${topic:+$topic }$1"; shift ;;
        esac
    done
    topic="$(printf '%s' "$topic" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
    [ -n "$topic" ] || _die "Usage: research.sh create --topic \"<research topic>\" [--short-name slug]"

    local slug
    slug="$(printf '%s' "${short:-$topic}" | tr '[:upper:]' '[:lower:]' \
        | sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//' | cut -d- -f1-6 | cut -c1-48 | sed -E 's/-+$//')"
    [ -n "$slug" ] || slug="topic"

    mkdir -p "$RESEARCH_ROOT"
    local max=0 d base num
    while IFS= read -r d; do
        base="$(basename "$d")"; num="${base%%-*}"
        if _is_int "$num" && [ $((10#$num)) -gt "$max" ]; then max=$((10#$num)); fi
    done < <(find "$RESEARCH_ROOT" -mindepth 1 -maxdepth 1 -type d -name '[0-9]*-*' 2>/dev/null)
    local number rid dir
    number="$(printf '%03d' $((max + 1)))"
    rid="$number-$slug"
    dir="$RESEARCH_ROOT/$rid"
    [ ! -e "$dir" ] || _die "Topic directory already exists: $(_rel "$dir")"

    mkdir -p "$dir/notes" "$dir/workers" "$dir/checklists"
    : > "$dir/workers/.gitkeep"
    _topic_vars "$dir"

    _render_template research-spec-template "$topic" "$rid" > "$SPEC" \
        || _die "Template research-spec-template not found"
    _render_template turn-log-template "$topic" "$rid" > "$TURN_LOG" \
        || printf '# Turn Log — %s\n\n> Append-only. One entry per turn, written by the research engine.\n' "$topic" > "$TURN_LOG"

    local now
    now="$(_now)"
    jq -n --arg rid "$rid" --arg topic "$topic" --arg now "$now" '{
        schema: "speckit-research/state@1", research_id: $rid, topic: $topic,
        created_at: $now, updated_at: $now, status: "active", phase: "intake",
        turn: 0, last_turn_at: null, next_task: null, open_questions: [],
        last_checkpoint: null, tool_calls_since_note: 0, stop_blocks: 0,
        workers: {},
        gates: {scope: "pending", plan: "pending", tasks: "pending", coverage: "pending",
                verification: "pending", synthesis: "pending", integrity: "pending"},
        violations: []
      }' | _write_atomic "$STATE"
    jq -n '{schema: "speckit-research/ledger@1", sources: [], findings: [], decisions: []}' | _write_atomic "$LEDGER"
    _render_views
    _set_pointer "$dir"

    jq -n --arg rid "$rid" --arg dir "$dir" --arg spec "$SPEC" --arg state "$STATE" \
        --arg ledger "$LEDGER" --arg log "$TURN_LOG" --arg plan "$PLAN" --arg tasks "$TASKS" \
        --arg number "$number" --arg constitution "$(_constitution_path)" '{
          RESEARCH_ID: $rid, RESEARCH_DIR: $dir, NUMBER: $number, SPEC: $spec, PLAN: $plan,
          TASKS: $tasks, STATE: $state, LEDGER: $ledger, TURN_LOG: $log,
          CONSTITUTION: $constitution, ACTIVE: true}'
}

cmd_preflight() {
    while [ $# -gt 0 ]; do case "$1" in --json) shift ;; *) _die "Unknown preflight argument: $1" ;; esac; done
    _require_topic "$OPT_DIR"
    if [ "$(_state_get '.status')" = "active" ]; then _set_pointer "$TOPIC_DIR"; fi
    local tasks sched turn budget every limit pending
    tasks="$(_tasks_json "$TASKS")"
    sched="$(_schedule_json "$tasks" "$(_cfg_int max_workers 3)")"
    turn="$(_state_get '.turn // 0')"
    budget="$(_cfg_int turn_budget 200)"
    every="$(_cfg_int checkpoint_every 10)"
    limit="$(_cfg_int note_debt_limit 12)"
    pending="$(_state_get '.tool_calls_since_note // 0')"
    jq -n --slurpfile st "$STATE" --slurpfile lg "$LEDGER" --argjson sched "$sched" \
        --arg rid "$TOPIC_ID" --arg dir "$TOPIC_DIR" --arg spec "$SPEC" --arg plan "$PLAN" \
        --arg tasksf "$TASKS" --arg state "$STATE" --arg ledger "$LEDGER" --arg log "$TURN_LOG" \
        --arg synth "$SYNTHESIS" --arg constitution "$(_constitution_path)" --arg engine "$ENGINE_REL" \
        --argjson turn "$turn" --argjson budget "$budget" --argjson every "$every" \
        --argjson limit "$limit" --argjson pending "$pending" '
      $st[0] as $s | $lg[0] as $l | {
        RESEARCH_ID: $rid, RESEARCH_DIR: $dir, TOPIC: $s.topic,
        SPEC: $spec, PLAN: $plan, TASKS: $tasksf, STATE: $state, LEDGER: $ledger,
        TURN_LOG: $log, SYNTHESIS: $synth, CONSTITUTION: $constitution, ENGINE: $engine,
        STATUS: $s.status, PHASE: $s.phase,
        TURN: $turn, NEXT_TURN_ID: ("TURN-" + ((($turn + 1) | tostring) as $x | ("0000" + $x)[($x | length):])),
        TURN_BUDGET: $budget, BUDGET_REMAINING: ($budget - $turn),
        NEXT_TASK: $sched.next_task, NEXT_TASK_LINE: $sched.next_line,
        READY_PARALLEL: $sched.ready_parallel,
        RUNNING_WORKERS: [($s.workers // {}) | to_entries[] | select(.value.status == "running") | .key],
        UNMERGED_WORKERS: [($s.workers // {}) | to_entries[] | select(.value.status == "done") | .key],
        TOOL_CALLS_SINCE_NOTE: $pending, NOTE_DEBT_LIMIT: $limit,
        CHECKPOINT_DUE: (($every > 0) and ((($turn + 1) % $every) == 0)),
        LAST_CHECKPOINT: $s.last_checkpoint,
        OPEN_QUESTIONS: ($s.open_questions // []), GATES: ($s.gates // {}),
        VIOLATIONS: (($s.violations // []) | .[-3:]),
        COUNTS: {sources: ($l.sources | length), findings: ($l.findings | length),
                 decisions: ($l.decisions | length), tasks_done: $sched.done, tasks_total: $sched.total,
                 evidence_open: $sched.evidence_open}
      }'
}

cmd_record() {
    local input="-" worker=""
    while [ $# -gt 0 ]; do
        case "$1" in
            --input) [ $# -ge 2 ] || _die "--input needs a value"; input="$2"; shift 2 ;;
            --input=*) input="${1#*=}"; shift ;;
            --file) [ $# -ge 2 ] || _die "--file needs a value"; input="$2"; shift 2 ;;
            --worker) [ $# -ge 2 ] || _die "--worker needs a task id"; worker="$2"; shift 2 ;;
            --worker=*) worker="${1#*=}"; shift ;;
            --json|--stdin) shift ;;
            *) _die "Unknown record argument: $1" ;;
        esac
    done
    local payload
    payload="$(_read_payload "$input")"
    _require_topic "$OPT_DIR"
    _lock "$TOPIC_DIR"
    if [ -n "$worker" ]; then
        _apply_payload "$payload" "$worker" false
    else
        _apply_payload "$payload" "" true
    fi
}

# Build a single-item payload from flags and apply it without a turn entry.
cmd_source() {
    local action="${1:-}"; shift || true
    [ "$action" = "add" ] || _die "Usage: research.sh source add --title T --url U --type T --grade A|B|C --excerpt E [--accessed D] [--worker T###]"
    local obj='{}' worker=""
    while [ $# -gt 0 ]; do
        case "$1" in
            --title|--url|--type|--grade|--excerpt|--accessed)
                [ $# -ge 2 ] || _die "$1 needs a value"
                obj="$(printf '%s' "$obj" | jq --arg k "${1#--}" --arg v "$2" '.[$k] = $v')"; shift 2 ;;
            --worker) [ $# -ge 2 ] || _die "--worker needs a task id"; worker="$2"; shift 2 ;;
            --json) shift ;;
            *) _die "Unknown source argument: $1" ;;
        esac
    done
    _require_topic "$OPT_DIR"
    _lock "$TOPIC_DIR"
    _apply_payload "$(jq -n --argjson s "$obj" '{sources: [$s]}')" "$worker" false
}

cmd_finding() {
    local action="${1:-}"; shift || true
    local worker="" payload
    case "$action" in
        add)
            local obj='{}'
            while [ $# -gt 0 ]; do
                case "$1" in
                    --claim|--confidence|--rq|--status|--note|--decision)
                        [ $# -ge 2 ] || _die "$1 needs a value"
                        obj="$(printf '%s' "$obj" | jq --arg k "${1#--}" --arg v "$2" '.[$k] = $v')"; shift 2 ;;
                    --sources)
                        [ $# -ge 2 ] || _die "--sources needs a value"
                        obj="$(printf '%s' "$obj" | jq --arg v "$2" '.sources = ($v | split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(length > 0)))')"; shift 2 ;;
                    --worker) [ $# -ge 2 ] || _die "--worker needs a task id"; worker="$2"; shift 2 ;;
                    --json) shift ;;
                    *) _die "Unknown finding argument: $1" ;;
                esac
            done
            payload="$(jq -n --argjson f "$obj" '{findings: [$f]}')" ;;
        update)
            local fid="${1:-}"; shift || true
            [ -n "$fid" ] || _die "Usage: research.sh finding update F### [--status S] [--confidence C] [--superseded-by F###] [--decision D###] [--note N] [--add-sources S001,S002]"
            local obj
            obj="$(jq -n --arg id "$fid" '{id: $id}')"
            while [ $# -gt 0 ]; do
                case "$1" in
                    --status|--confidence|--note|--decision)
                        [ $# -ge 2 ] || _die "$1 needs a value"
                        obj="$(printf '%s' "$obj" | jq --arg k "${1#--}" --arg v "$2" '.[$k] = $v')"; shift 2 ;;
                    --superseded-by)
                        [ $# -ge 2 ] || _die "$1 needs a value"
                        obj="$(printf '%s' "$obj" | jq --arg v "$2" '.superseded_by = $v')"; shift 2 ;;
                    --add-sources)
                        [ $# -ge 2 ] || _die "$1 needs a value"
                        obj="$(printf '%s' "$obj" | jq --arg v "$2" '.add_sources = ($v | split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(length > 0)))')"; shift 2 ;;
                    --worker) [ $# -ge 2 ] || _die "--worker needs a task id"; worker="$2"; shift 2 ;;
                    --json) shift ;;
                    *) _die "Unknown finding argument: $1" ;;
                esac
            done
            payload="$(jq -n --argjson u "$obj" '{finding_updates: [$u]}')" ;;
        *) _die "Usage: research.sh finding add|update ..." ;;
    esac
    _require_topic "$OPT_DIR"
    _lock "$TOPIC_DIR"
    _apply_payload "$payload" "$worker" false
}

cmd_decision() {
    local action="${1:-}"; shift || true
    [ "$action" = "add" ] || _die "Usage: research.sh decision add --decision D --rationale R [--alternatives A] [--affects F]"
    local obj='{}'
    while [ $# -gt 0 ]; do
        case "$1" in
            --decision|--rationale|--alternatives|--affects)
                [ $# -ge 2 ] || _die "$1 needs a value"
                obj="$(printf '%s' "$obj" | jq --arg k "${1#--}" --arg v "$2" '.[$k] = $v')"; shift 2 ;;
            --json) shift ;;
            *) _die "Unknown decision argument: $1" ;;
        esac
    done
    _require_topic "$OPT_DIR"
    _lock "$TOPIC_DIR"
    _apply_payload "$(jq -n --argjson d "$obj" '{decisions: [$d]}')" "" false
}

cmd_task() {
    local action="${1:-list}"; shift || true
    _require_topic "$OPT_DIR"
    case "$action" in
        list)
            local tasks
            tasks="$(_tasks_json "$TASKS")"
            jq -n --argjson tasks "$tasks" --argjson sched "$(_schedule_json "$tasks" "$(_cfg_int max_workers 3)")" \
                '{TASKS: $tasks, NEXT_TASK: $sched.next_task, READY: $sched.ready, READY_PARALLEL: $sched.ready_parallel,
                  DONE: $sched.done, TOTAL: $sched.total, EVIDENCE_OPEN: $sched.evidence_open}' ;;
        done)
            [ $# -gt 0 ] || _die "Usage: research.sh task done T### [T###...]"
            _lock "$TOPIC_DIR"
            local ids known bad
            ids="$(printf '%s\n' "$@" | jq -R -s 'split("\n") | map(select(length > 0))')"
            known="$(_tasks_json "$TASKS" | jq -c 'map(.id)')"
            bad="$(jq -n --argjson ids "$ids" --argjson k "$known" '[$ids[] | select(($k | index(.)) == null)]')"
            [ "$(printf '%s' "$bad" | jq 'length')" -eq 0 ] || _die "Unknown task id(s)" "$bad"
            _mark_tasks_done "$@"
            local next
            next="$(_schedule_json "$(_tasks_json "$TASKS")" "$(_cfg_int max_workers 3)" | jq -r '.next_task // ""')"
            _state_update '.next_task = (if $n == "" then null else $n end)' --arg n "$next"
            jq -n --argjson ids "$ids" --arg n "$next" '{TASKS_DONE: $ids, NEXT_TASK: (if $n == "" then null else $n end)}' ;;
        add)
            local phase="" desc="" parallel=false rq="" depends=""
            while [ $# -gt 0 ]; do
                case "$1" in
                    --phase) [ $# -ge 2 ] || _die "--phase needs a value"; phase="$2"; shift 2 ;;
                    --desc|--description) [ $# -ge 2 ] || _die "--desc needs a value"; desc="$2"; shift 2 ;;
                    --parallel) parallel=true; shift ;;
                    --rq) [ $# -ge 2 ] || _die "--rq needs a value"; rq="$2"; shift 2 ;;
                    --depends) [ $# -ge 2 ] || _die "--depends needs a value"; depends="$2"; shift 2 ;;
                    --json) shift ;;
                    *) _die "Unknown task argument: $1" ;;
                esac
            done
            [ -n "$desc" ] || _die "Usage: research.sh task add --phase \"Phase 2\" --desc \"...\" [--parallel] [--rq RQ1] [--depends T010]"
            [ -f "$TASKS" ] || _die "research-tasks.md does not exist yet; run the tasks command first"
            _lock "$TOPIC_DIR"
            local newid line
            # Next free ID after the highest task in the target phase (e.g. T012
            # after T011 in "Phase 2"), falling back to the global maximum.
            newid="$(_tasks_json "$TASKS" | jq -r --arg ph "$phase" '
                ([.[].id | ltrimstr("T") | tonumber]) as $all
                | ([.[] | select(($ph != "") and (.phase | ascii_downcase | contains($ph | ascii_downcase)))
                        | .id | ltrimstr("T") | tonumber] | max) as $pmax
                | (if $pmax == null then (($all | max) // 0) + 1 else $pmax + 1 end) as $start
                | first(range($start; $start + 10000) | select(. as $n | $all | index($n) | not))
                | "T" + (tostring | if length < 3 then ("000" + .)[-3:] else . end)')"
            line="- [ ] $newid"
            [ "$parallel" = "true" ] && line="$line [P]"
            [ -n "$rq" ] && line="$line [$rq]"
            line="$line $desc"
            [ -n "$depends" ] && line="$line (depends on $depends)"
            # Insert after the last task line of the matching phase section (or append).
            PHASE="$phase" NEWLINE="$line" awk '
              BEGIN { ph = tolower(ENVIRON["PHASE"]) }
              { lines[NR] = $0 }
              /^##[ \t]/ { sec = tolower($0); insec = (ph != "" && index(sec, ph) > 0); if (insec) found = 1 }
              insec && /^[ \t]*[-*][ \t]+\[[ xX]\][ \t]+T[0-9]+/ { last = NR }
              END {
                if (!found || !last) { for (i = 1; i <= NR; i++) print lines[i]; print ENVIRON["NEWLINE"]; exit }
                for (i = 1; i <= NR; i++) { print lines[i]; if (i == last) print ENVIRON["NEWLINE"] }
              }' "$TASKS" | _write_atomic "$TASKS"
            local next
            next="$(_schedule_json "$(_tasks_json "$TASKS")" "$(_cfg_int max_workers 3)" | jq -r '.next_task // ""')"
            _state_update '.next_task = (if $n == "" then null else $n end)' --arg n "$next"
            jq -n --arg id "$newid" --arg line "$line" --arg n "$next" \
                '{TASK: $id, LINE: $line, NEXT_TASK: (if $n == "" then null else $n end)}' ;;
        *) _die "Usage: research.sh task list|done|add ..." ;;
    esac
}

cmd_scaffold() {
    local what="${1:-}" force=false
    [ $# -gt 0 ] && shift
    while [ $# -gt 0 ]; do case "$1" in --force) force=true; shift ;; *) shift ;; esac; done
    local tpl dest
    case "$what" in
        plan) tpl=research-plan-template; dest="research-plan.md" ;;
        tasks) tpl=research-tasks-template; dest="research-tasks.md" ;;
        synthesis) tpl=synthesis-template; dest="synthesis.md" ;;
        checklist) tpl=research-checklist-template; dest="checklists/research-quality.md" ;;
        spec) tpl=research-spec-template; dest="research-spec.md" ;;
        *) _die "Usage: research.sh scaffold <plan|tasks|synthesis|checklist|spec> [--force]" ;;
    esac
    _require_topic "$OPT_DIR"
    _lock "$TOPIC_DIR"
    local path="$TOPIC_DIR/$dest" created=false
    if [ ! -f "$path" ] || [ "$force" = "true" ]; then
        mkdir -p "$(dirname "$path")"
        _render_template "$tpl" "$(_state_get '.topic')" "$TOPIC_ID" > "$path.tmp.$$" \
            || { rm -f "$path.tmp.$$"; _die "Template $tpl not found"; }
        mv -f "$path.tmp.$$" "$path"
        created=true
    fi
    jq -n --arg p "$path" --arg t "$(_template_path "$tpl" || true)" --argjson c "$created" \
        '{PATH: $p, TEMPLATE: $t, CREATED: $c, NOTE: (if $c then "Replace every [FILL: ...] marker." else "File already existed; left unchanged (use --force to reset)." end)}'
}

# Gates required to enter each phase.
_phase_requirements() {
    case "$1" in
        plan) printf 'scope' ;;
        tasks) printf 'scope plan' ;;
        evidence) printf 'plan tasks' ;;
        verify) printf 'evidence-done' ;;
        synthesis) printf 'coverage verification' ;;
        complete) printf 'synthesis integrity all-tasks-done' ;;
        *) printf '' ;;
    esac
}

cmd_phase() {
    local target="" force=false reason=""
    while [ $# -gt 0 ]; do
        case "$1" in
            --force) force=true; shift ;;
            --reason) [ $# -ge 2 ] || _die "--reason needs a value"; reason="$2"; shift 2 ;;
            --json) shift ;;
            *) target="$1"; shift ;;
        esac
    done
    jq -e --arg p "$target" 'index($p) != null' <<< "$RESEARCH_PHASES" >/dev/null \
        || _die "Unknown phase '$target'" "$RESEARCH_PHASES"
    _require_topic "$OPT_DIR"
    _lock "$TOPIC_DIR"

    local reqs issues='[]' gates g
    reqs="$(_phase_requirements "$target")"
    if [ -n "$reqs" ]; then
        gates="$(_evaluate_gates)"
        for g in $reqs; do
            if [ "$g" = "all-tasks-done" ]; then
                local undone
                undone="$(_tasks_json "$TASKS" | jq -c '[.[] | select(.done | not) | .id]')"
                [ "$(printf '%s' "$undone" | jq 'length')" -eq 0 ] \
                    || issues="$(printf '%s' "$issues" | jq --argjson u "$undone" '. + ["[tasks] unchecked task(s): " + ($u | join(", "))]')"
            elif [ "$g" = "evidence-done" ]; then
                local open running
                open="$(_schedule_json "$(_tasks_json "$TASKS")" 1 | jq '.evidence_open')"
                running="$(jq '[(.workers // {}) | to_entries[] | select(.value.status == "running" or .value.status == "done")] | length' "$STATE")"
                [ "$open" -eq 0 ] || issues="$(printf '%s' "$issues" | jq --arg m "$open evidence task(s) still open" '. + [$m]')"
                [ "$running" -eq 0 ] || issues="$(printf '%s' "$issues" | jq --arg m "$running worker(s) not merged" '. + [$m]')"
            else
                issues="$(jq -n --argjson i "$issues" --argjson g "$gates" --arg k "$g" \
                    '$i + ($g[$k].issues | map("[" + $k + "] " + .))')"
                _state_update '.gates[$k] = (if $pass then "pass" else "fail" end)' \
                    --arg k "$g" --argjson pass "$(printf '%s' "$gates" | jq --arg k "$g" '.[$k].pass')"
            fi
        done
    fi

    local nissues decision_id=""
    nissues="$(printf '%s' "$issues" | jq 'length')"
    if [ "$nissues" -gt 0 ] && [ "$force" != "true" ]; then
        jq -n --arg p "$target" --argjson i "$issues" \
            '{error: ("Cannot enter phase " + $p + ": gate(s) failing (constitution Article IX). Fix the issues or use --force --reason."), details: $i}'
        exit 1
    fi
    if [ "$nissues" -gt 0 ]; then
        [ -n "$reason" ] || _die "--force requires --reason (deviations must be justified)"
        local res
        res="$(_apply_payload "$(jq -n --arg p "$target" --arg r "$reason" --argjson i "$issues" '{decisions: [{
            decision: ("Entered phase " + $p + " despite failing gates"),
            alternatives: "Fix the failing gates first",
            rationale: ($r + " | failing: " + ($i | join("; "))),
            affects: "state.json"}]}')" "" false)"
        decision_id="$(printf '%s' "$res" | jq -r '.ADDED.decisions[0] // ""')"
    fi

    _state_update '.phase = $p | (if $p == "complete" then .status = "complete" else . end)' --arg p "$target"
    if [ "$target" = "complete" ]; then
        local pd
        pd="$(_pointer_dir 2>/dev/null || true)"
        [ "$pd" = "$TOPIC_DIR" ] && _clear_pointer
    fi
    jq -n --arg p "$target" --argjson forced "$force" --argjson i "$issues" --arg d "$decision_id" \
        '{PHASE: $p, FORCED: ($forced and ($i | length) > 0), ISSUES: $i, DECISION: (if $d == "" then null else $d end)}'
}

cmd_worker() {
    local action="${1:-status}"; shift || true
    _require_topic "$OPT_DIR"
    case "$action" in
        status)
            jq '{WORKERS: (.workers // {})}' "$STATE" ;;
        dispatch)
            local auto=false ids=()
            while [ $# -gt 0 ]; do
                case "$1" in
                    --auto) auto=true; shift ;;
                    --json) shift ;;
                    *) ids+=("$1"); shift ;;
                esac
            done
            _lock "$TOPIC_DIR"
            local tasks sched cap maxw
            tasks="$(_tasks_json "$TASKS")"
            maxw="$(_cfg_int max_workers 3)"; cap="$(_cfg_int worker_cap 5)"
            [ "$maxw" -le "$cap" ] || maxw="$cap"
            sched="$(_schedule_json "$tasks" "$maxw")"
            if [ "$auto" = "true" ]; then
                mapfile -t ids < <(printf '%s' "$sched" | jq -r '.ready_parallel[]')
            fi
            [ "${#ids[@]}" -gt 0 ] || { jq -n '{WORKERS: [], NOTE: "no ready [P] tasks to dispatch"}'; return 0; }
            local running
            running="$(jq '[(.workers // {}) | to_entries[] | select(.value.status == "running")] | length' "$STATE")"
            [ $((running + ${#ids[@]})) -le "$cap" ] \
                || _die "Dispatching ${#ids[@]} worker(s) would exceed worker_cap=$cap ($running already running)"
            local t line out='[]' ready rq rqline wledger wfile brief
            ready="$(printf '%s' "$sched" | jq -c '.ready')"
            mkdir -p "$WORKERS_DIR"
            for t in "${ids[@]}"; do
                jq -e --arg t "$t" 'index($t) != null' <<< "$ready" >/dev/null \
                    || _die "Task $t is not ready for dispatch (unknown, done, already dispatched, or has open dependencies)"
            done
            for t in "${ids[@]}"; do
                line="$(printf '%s' "$tasks" | jq -r --arg t "$t" '.[] | select(.id == $t) | .line')"
                rq="$(printf '%s' "$tasks" | jq -r --arg t "$t" '.[] | select(.id == $t) | .rq // ""')"
                rqline=""
                if [ -n "$rq" ] && [ -f "$SPEC" ]; then
                    rqline="$(grep -m1 -E "\b$rq\b" "$SPEC" | sed -E 's/^[[:space:]]*[-*][[:space:]]*//' || true)"
                fi
                wledger="$WORKERS_DIR/$t-ledger.json"
                wfile="$WORKERS_DIR/$t-findings.md"
                if [ -f "$wledger" ]; then   # previous failed attempt: keep it (Article X)
                    mv "$wledger" "$WORKERS_DIR/$t-ledger.attempt-$(date -u +%Y%m%dT%H%M%SZ).json"
                fi
                jq -n --arg t "$t" --arg line "$line" \
                    '{schema: "speckit-research/worker-ledger@1", task: $t, task_line: $line, sources: [], findings: []}' \
                    | _write_atomic "$wledger"
                brief="$(cat <<EOF
RESEARCH-WORKER-TASK: $t
Research topic: $TOPIC_ID — $(_state_get '.topic')
Task: $line
Research question: ${rqline:-see research-spec.md}
Objective: gather primary evidence for this task only and record it through the research engine.
Output contract:
  1. Record sources and findings (one or more calls):
     $ENGINE_REL --dir $TOPIC_REL record --worker $t --input - <<'JSON'
     {"sources":[{"key":"a","title":"...","url":"...","type":"docs","grade":"A","excerpt":"verbatim quote"}],
      "findings":[{"claim":"...","sources":["a"],"confidence":"high","rq":"${rq:-RQ1}"}]}
     JSON
  2. Finish: $ENGINE_REL --dir $TOPIC_REL worker finish $t --input - <<'JSON'
     {"summary":"5-10 line summary","open_questions":["..."],"status":"done"}
     JSON
  3. Final reply, exactly: WORKER-DONE $t → $(_rel "$wfile")
Source guidance: prefer grade-A primary sources (official docs, papers, filings, datasets); grade every source; quote verbatim.
Boundaries: do not edit files directly (the engine writes everything); stay inside this task; never touch research-spec.md, research-plan.md, research-tasks.md or ledger.json.
EOF
)"
                out="$(printf '%s' "$out" | jq --arg t "$t" --arg ledger "$(_rel "$wledger")" --arg file "$(_rel "$wfile")" \
                    --arg brief "$brief" --arg line "$line" \
                    '. + [{TASK: $t, LINE: $line, LEDGER: $ledger, FINDINGS_FILE: $file, BRIEF: $brief}]')"
                _state_update '.workers[$t] = {status: "running", dispatched_at: $now, blocks: 0}' \
                    --arg t "$t" --arg now "$(_now)"
            done
            jq -n --argjson w "$out" '{WORKERS: $w, AGENT: "research-worker",
              NOTE: "Launch one research-worker subagent per entry, in parallel, passing BRIEF verbatim as its prompt."}' ;;
        finish)
            local t="${1:-}"; shift || true
            [ -n "$t" ] || _die "Usage: research.sh worker finish T### [--input <file|->]"
            local input="-"
            while [ $# -gt 0 ]; do
                case "$1" in
                    --input|--file) [ $# -ge 2 ] || _die "$1 needs a value"; input="$2"; shift 2 ;;
                    --json) shift ;;
                    *) _die "Unknown worker finish argument: $1" ;;
                esac
            done
            local payload st wledger nsrc wstatus
            payload="$(_read_payload "$input")"
            [ -n "$payload" ] || payload='{}'
            printf '%s' "$payload" | jq -e 'type == "object"' >/dev/null 2>&1 || _die "finish payload must be a JSON object"
            _lock "$TOPIC_DIR"
            st="$(jq -r --arg t "$t" '.workers[$t].status // ""' "$STATE")"
            [ "$st" = "running" ] || _die "Worker $t is not running (status: ${st:-not dispatched})"
            wledger="$WORKERS_DIR/$t-ledger.json"
            nsrc="$(jq '.sources | length' "$wledger")"
            wstatus="$(printf '%s' "$payload" | jq -r '.status // "done"')"
            case "$wstatus" in done|partial|failed) ;; *) _die "status must be done, partial or failed" ;; esac
            if [ "$wstatus" != "failed" ] && [ "$nsrc" -eq 0 ]; then
                _die "Worker $t has no registered sources; record at least one with 'record --worker $t' or finish with status \"failed\""
            fi
            _render_worker_file "$t" "$wledger" "$payload" "$WORKERS_DIR/$t-findings.md"
            local final="done"; [ "$wstatus" = "failed" ] && final="failed"
            _state_update '.workers[$t] = ((.workers[$t] // {}) + {status: $s, finished_at: $now, result: $r})' \
                --arg t "$t" --arg s "$final" --arg r "$wstatus" --arg now "$(_now)"
            jq -n --arg t "$t" --arg f "$(_rel "$WORKERS_DIR/$t-findings.md")" --arg s "$final" \
                --argjson n "$nsrc" --argjson nf "$(jq '.findings | length' "$wledger")" \
                '{WORKER: $t, STATUS: $s, FINDINGS_FILE: $f, SOURCES: $n, FINDINGS: $nf,
                  REPLY: ("WORKER-DONE " + $t + " → " + $f)}' ;;
        merge)
            local ids=() all=false
            while [ $# -gt 0 ]; do
                case "$1" in --all) all=true; shift ;; --json) shift ;; *) ids+=("$1"); shift ;; esac
            done
            if [ "$all" = "true" ]; then
                mapfile -t ids < <(jq -r '(.workers // {}) | to_entries[] | select(.value.status == "done") | .key' "$STATE")
            fi
            [ "${#ids[@]}" -gt 0 ] || { jq -n '{MERGED: [], NOTE: "no finished workers to merge"}'; return 0; }
            _lock "$TOPIC_DIR"
            _apply_payload "$(printf '%s\n' "${ids[@]}" | jq -R -s '{merge_workers: (split("\n") | map(select(length > 0)))}')" "" false ;;
        *) _die "Usage: research.sh worker dispatch|finish|merge|status ..." ;;
    esac
}

cmd_check() {
    local gate="all" strict=false
    while [ $# -gt 0 ]; do
        case "$1" in
            --gate) [ $# -ge 2 ] || _die "--gate needs a value"; gate="$2"; shift 2 ;;
            --gate=*) gate="${1#*=}"; shift ;;
            --strict) strict=true; shift ;;
            --json) shift ;;
            *) gate="$1"; shift ;;
        esac
    done
    if [ "$gate" != "all" ]; then
        jq -e --arg g "$gate" 'index($g) != null' <<< "$RESEARCH_GATES" >/dev/null \
            || _die "Unknown gate '$gate'" "$RESEARCH_GATES"
    fi
    _require_topic "$OPT_DIR"
    _lock "$TOPIC_DIR"
    local gates selected
    gates="$(_evaluate_gates)"
    if [ "$gate" = "all" ]; then selected="$gates"
    else selected="$(printf '%s' "$gates" | jq --arg g "$gate" '{($g): .[$g]}')"; fi
    _state_update '.gates = ((.gates // {}) + ($sel | with_entries(.value = (if .value.pass then "pass" else "fail" end))))' \
        --argjson sel "$selected"
    local out
    out="$(printf '%s' "$selected" | jq --arg rid "$TOPIC_ID" '{RESEARCH_ID: $rid, PASS: ([.[].pass] | all), GATES: .}')"
    printf '%s\n' "$out"
    if [ "$strict" = "true" ] && [ "$(printf '%s' "$out" | jq -r '.PASS')" != "true" ]; then exit 1; fi
}

cmd_status() {
    local json=false
    while [ $# -gt 0 ]; do case "$1" in --json) json=true; shift ;; *) shift ;; esac; done
    _require_topic "$OPT_DIR"
    local tasks sched
    tasks="$(_tasks_json "$TASKS")"
    sched="$(_schedule_json "$tasks" "$(_cfg_int max_workers 3)")"
    local data
    data="$(jq -n --slurpfile st "$STATE" --slurpfile lg "$LEDGER" --argjson sched "$sched" \
        --argjson budget "$(_cfg_int turn_budget 200)" --arg rid "$TOPIC_ID" --arg dir "$TOPIC_REL" \
        --arg loop "$(_loop_status)" --argjson active "$( [ "$(_pointer_dir 2>/dev/null || true)" = "$TOPIC_DIR" ] && printf true || printf false )" '
      $st[0] as $s | $lg[0] as $l | {
        RESEARCH_ID: $rid, DIR: $dir, TOPIC: $s.topic, STATUS: $s.status, PHASE: $s.phase, ACTIVE: $active,
        TURN: $s.turn, TURN_BUDGET: $budget, LAST_CHECKPOINT: $s.last_checkpoint,
        TOOL_CALLS_SINCE_NOTE: ($s.tool_calls_since_note // 0), LOOP: $loop,
        TASKS: {done: $sched.done, total: $sched.total, evidence_open: $sched.evidence_open,
                next: $sched.next_task, ready_parallel: $sched.ready_parallel},
        WORKERS: ($s.workers // {} | with_entries(.value = .value.status)),
        SOURCES: {total: ($l.sources | length),
                  A: ([$l.sources[] | select(.grade == "A")] | length),
                  B: ([$l.sources[] | select(.grade == "B")] | length),
                  C: ([$l.sources[] | select(.grade == "C")] | length)},
        FINDINGS: ($l.findings | group_by(.status) | map({key: .[0].status, value: length}) | from_entries
                   | . + {total: ($l.findings | length)}),
        DECISIONS: ($l.decisions | length),
        GATES: ($s.gates // {}), OPEN_QUESTIONS: ($s.open_questions // []),
        VIOLATIONS: ($s.violations // [] | length)
      }')"
    if [ "$json" = "true" ]; then printf '%s\n' "$data"; return 0; fi
    printf '%s' "$data" | jq -r '
      "Research \(.RESEARCH_ID) — \"\(.TOPIC)\" [\(.STATUS)] phase=\(.PHASE) loop=\(.LOOP)\(if .ACTIVE then " (active topic)" else "" end)",
      "Turns:    \(.TURN)/\(.TURN_BUDGET) · last checkpoint \(.LAST_CHECKPOINT // "none") · unrecorded tool calls \(.TOOL_CALLS_SINCE_NOTE)",
      "Tasks:    \(.TASKS.done)/\(.TASKS.total) done · evidence open \(.TASKS.evidence_open) · next \(.TASKS.next // "none") · ready [P] \(if (.TASKS.ready_parallel | length) > 0 then (.TASKS.ready_parallel | join(", ")) else "none" end)",
      "Workers:  \(if (.WORKERS | length) == 0 then "none" else (.WORKERS | to_entries | map(.key + "=" + .value) | join(", ")) end)",
      "Sources:  \(.SOURCES.total) (A \(.SOURCES.A) · B \(.SOURCES.B) · C \(.SOURCES.C))",
      "Findings: \(.FINDINGS.total) (\(.FINDINGS | del(.total) | to_entries | map(.key + " " + (.value | tostring)) | join(" · ")))",
      "Decisions: \(.DECISIONS) · violations \(.VIOLATIONS)",
      "Gates:    \(.GATES | to_entries | map(.key + "=" + (.value | ascii_upcase)) | join(" "))",
      "Open questions: \(if (.OPEN_QUESTIONS | length) == 0 then "none" else (.OPEN_QUESTIONS | join(" | ")) end)"'
}

cmd_list() {
    local json=false
    while [ $# -gt 0 ]; do case "$1" in --json) json=true; shift ;; *) shift ;; esac; done
    local active out='[]' d
    active="$(_pointer_dir 2>/dev/null || true)"
    while IFS= read -r d; do
        [ -n "$d" ] || continue
        out="$(printf '%s' "$out" | jq --slurpfile st "$d/state.json" --arg id "$(basename "$d")" \
            --arg dir "$(_rel "$d")" --argjson a "$( [ "$d" = "$active" ] && printf true || printf false )" \
            '. + [{RESEARCH_ID: $id, DIR: $dir, TOPIC: $st[0].topic, STATUS: $st[0].status,
                   PHASE: $st[0].phase, TURN: $st[0].turn, UPDATED_AT: $st[0].updated_at, ACTIVE: $a}]')"
    done < <(_list_topic_dirs)
    if [ "$json" = "true" ]; then printf '%s' "$out" | jq '{TOPICS: .}'; return 0; fi
    if [ "$(printf '%s' "$out" | jq 'length')" -eq 0 ]; then
        printf 'No research topics under %s/. Create one with: %s create --topic "..."\n' "$RESEARCH_ROOT_REL" "$ENGINE_REL"
        return 0
    fi
    printf '%s' "$out" | jq -r '.[] | "\(if .ACTIVE then "*" else " " end) \(.RESEARCH_ID)  [\(.STATUS)/\(.PHASE)] TURN \(.TURN)  \(.TOPIC)"'
}

# Markdown resume pack.
_context_markdown() {
    local n="$1" tasks sched
    tasks="$(_tasks_json "$TASKS")"
    sched="$(_schedule_json "$tasks" "$(_cfg_int max_workers 3)")"
    jq -r -n --slurpfile st "$STATE" --slurpfile lg "$LEDGER" --argjson sched "$sched" \
        --argjson budget "$(_cfg_int turn_budget 200)" --arg rid "$TOPIC_ID" --arg dir "$TOPIC_REL" \
        --arg engine "$ENGINE_REL" --arg constitution "$(_constitution_path)" '
      $st[0] as $s | $lg[0] as $l |
      "# Spec-Driven Research — resume context",
      "",
      "- **Topic:** \($rid) — \($s.topic) (`\($dir)/`)",
      "- **Status:** \($s.status) · **Phase:** \($s.phase) · **Turn:** \($s.turn)/\($budget) · **Last checkpoint:** \($s.last_checkpoint // "none")",
      "- **Unrecorded research tool calls:** \($s.tool_calls_since_note // 0)",
      "- **Next task:** \($sched.next_line // "none")",
      "- **Ready [P] tasks:** \(if ($sched.ready_parallel | length) > 0 then ($sched.ready_parallel | join(", ")) else "none" end) · **Workers:** \(($s.workers // {}) | to_entries | map(.key + "=" + .value.status) | if length > 0 then join(", ") else "none" end)",
      "- **Ledger:** \($l.sources | length) sources · \($l.findings | length) findings (\([$l.findings[] | select(.status == "unverified")] | length) unverified) · \($l.decisions | length) decisions",
      "- **Open questions:** \(if (($s.open_questions // []) | length) == 0 then "none" else ($s.open_questions | join(" | ")) end)",
      "- **Gates:** \(($s.gates // {}) | to_entries | map(.key + "=" + .value) | join(" "))",
      (if (($s.violations // []) | length) > 0 then "- **Recent violations:** \(($s.violations | .[-3:] | map(.kind + " (" + (.detail // "") + ")")) | join("; "))" else empty end),
      "",
      "Protocol (constitution Article I): READ `\($dir)/state.json` + the entries below → ACT on the next task (one batch) → RECORD with one engine call: `\($engine) record --input -` (JSON: sources, findings, tasks_done, turn).\(if $constitution == "" then "" else " Constitution: `" + $constitution + "`." end)"'
    local entries
    entries="$(_last_turn_entries "$n")"
    if [ -n "$entries" ]; then
        printf '\n## Last %s TURN entries\n%s\n' "$n" "$entries"
    fi
}

cmd_context() {
    local n="" format="md"
    while [ $# -gt 0 ]; do
        case "$1" in
            --turns) [ $# -ge 2 ] || _die "--turns needs a value"; n="$2"; shift 2 ;;
            --format) [ $# -ge 2 ] || _die "--format needs a value"; format="$2"; shift 2 ;;
            --json) format="hook"; shift ;;
            *) shift ;;
        esac
    done
    _is_int "$n" || n="$(_cfg_int context_turns 3)"
    _require_topic "$OPT_DIR"
    local md
    md="$(_context_markdown "$n")"
    if [ "$format" = "hook" ]; then
        jq -n --arg c "$md" '{hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: $c}}'
    else
        printf '%s\n' "$md"
    fi
}

cmd_loop_status() {
    local json=false
    while [ $# -gt 0 ]; do case "$1" in --json) json=true; shift ;; *) shift ;; esac; done
    local token="NONE"
    if d="$(_resolve_topic "$OPT_DIR" 2>/dev/null)"; then
        _topic_vars "$d"
        token="$(_loop_status)"
    fi
    if [ "$json" = "true" ]; then
        jq -n --arg t "$token" --arg rid "${TOPIC_ID:-}" '{LOOP: $t, RESEARCH_ID: (if $rid == "" then null else $rid end)}'
    else
        printf '%s\n' "$token"
    fi
}

cmd_render() {
    _require_topic "$OPT_DIR"
    _lock "$TOPIC_DIR"
    _render_views
    jq -n --arg d "$TOPIC_REL" '{RENDERED: [($d + "/sources.md"), ($d + "/findings.md"), ($d + "/decisions.md")]}'
}

# Checkpoint marker + git commit. Used by the command and the PreCompact hook.
_do_checkpoint() {
    local reason="$1" turn tid pending committed
    turn="$(_state_get '.turn // 0')"
    tid="$(_turn_id "$turn")"
    pending="$(_state_get '.tool_calls_since_note // 0')"
    printf '\n> [CHECKPOINT] %s — %s after %s; %s unrecorded research tool call(s) pending.\n' \
        "$(_now)" "$reason" "$tid" "$pending" >> "$TURN_LOG"
    _state_update '.last_checkpoint = $tid' --arg tid "$tid"
    committed="$(_git_commit_topic "research($TOPIC_ID): checkpoint $tid ($reason)")"
    jq -n --arg tid "$tid" --arg r "$reason" --argjson c "$committed" --argjson p "$pending" \
        '{CHECKPOINT: $tid, REASON: $r, COMMITTED: $c, PENDING_TOOL_CALLS: $p}'
}

cmd_checkpoint() {
    local reason="manual"
    while [ $# -gt 0 ]; do
        case "$1" in
            --reason) [ $# -ge 2 ] || _die "--reason needs a value"; reason="$2"; shift 2 ;;
            *) shift ;;
        esac
    done
    _require_topic "$OPT_DIR"
    _lock "$TOPIC_DIR"
    _do_checkpoint "$reason"
}

cmd_activate() {
    _require_topic "$OPT_DIR"
    _lock "$TOPIC_DIR"
    [ "$(_state_get '.status')" != "complete" ] || _die "Topic $TOPIC_ID is complete; it cannot be activated"
    _state_update '.status = "active"'
    _set_pointer "$TOPIC_DIR"
    jq -n --arg rid "$TOPIC_ID" --arg d "$TOPIC_REL" '{ACTIVE: $rid, DIR: $d}'
}

cmd_pause() {
    local d
    d="$(_resolve_topic "$OPT_DIR" 2>/dev/null)" || { jq -n '{PAUSED: null, NOTE: "no research topic"}'; return 0; }
    _topic_vars "$d"
    _lock "$TOPIC_DIR"
    if [ "$(_state_get '.status')" = "active" ]; then _state_update '.status = "paused"'; fi
    local pd
    pd="$(_pointer_dir 2>/dev/null || true)"
    [ "$pd" = "$TOPIC_DIR" ] && _clear_pointer
    jq -n --arg rid "$TOPIC_ID" --argjson p "$(_state_get '.tool_calls_since_note // 0')" \
        '{PAUSED: $rid, PENDING_TOOL_CALLS: $p, NOTE: "Enforcement hooks are idle until the topic is resumed."}'
}

cmd_setup() {
    local claude=false constitution=false shell="sh" headless=false uninstall=false
    while [ $# -gt 0 ]; do
        case "$1" in
            --claude) claude=true; shift ;;
            --constitution) constitution=true; shift ;;
            --shell) [ $# -ge 2 ] || _die "--shell needs sh or ps"; shell="$2"; shift 2 ;;
            --allow-headless) headless=true; shift ;;
            --uninstall) uninstall=true; shift ;;
            --all) claude=true; constitution=true; shift ;;
            --json) shift ;;
            *) _die "Unknown setup argument: $1" ;;
        esac
    done
    if [ "$claude" = "false" ] && [ "$constitution" = "false" ] && [ "$uninstall" = "false" ]; then
        claude=true; constitution=true
    fi
    case "$shell" in sh|ps) ;; *) _die "--shell must be sh or ps" ;; esac

    local changes='[]'
    _change() { changes="$(printf '%s' "$changes" | jq --arg c "$1" '. + [$c]')"; }

    local settings="$ROOT/.claude/settings.json" agent_src agent_dst
    agent_src="$EXT_DIR/claude/agents/research-worker.md"
    agent_dst="$ROOT/.claude/agents/research-worker.md"

    if [ "$uninstall" = "true" ]; then
        if [ -f "$settings" ]; then
            jq '
              def ours: (.command // "") | test("research\\.(sh|ps1)\"? hook ");
              if .hooks then
                .hooks |= (with_entries(.value |= (map(.hooks |= map(select(ours | not))) | map(select((.hooks | length) > 0))))
                           | with_entries(select((.value | length) > 0)))
              else . end
              | if .permissions.allow then
                  .permissions.allow |= map(select(. as $r | (($added | index($r)) == null)
                                                    and ($r | test("research\\.(sh|ps1)") | not)))
                else . end
            ' --argjson added "$( [ -f "$POINTER_DIR/claude-install.json" ] && jq -c '.added_permissions // []' "$POINTER_DIR/claude-install.json" || printf '[]' )" \
              "$settings" | _write_atomic "$settings"
            rm -f "$POINTER_DIR/claude-install.json"
            _change "removed research hooks from .claude/settings.json"
        fi
        if [ -f "$agent_dst" ] && grep -q 'speckit-research:agent' "$agent_dst"; then
            rm -f "$agent_dst"; _change "removed .claude/agents/research-worker.md"
        fi
        jq -n --argjson c "$changes" '{UNINSTALLED: true, CHANGES: $c}'
        return 0
    fi

    if [ "$constitution" = "true" ]; then
        local dst="$ROOT/.specify/memory/research-constitution.md"
        if [ -f "$dst" ]; then
            _change "kept existing .specify/memory/research-constitution.md"
        elif [ -f "$EXT_DIR/memory/research-constitution.md" ]; then
            mkdir -p "$(dirname "$dst")"
            cp "$EXT_DIR/memory/research-constitution.md" "$dst"
            _change "installed .specify/memory/research-constitution.md"
        fi
    fi

    if [ "$claude" = "true" ]; then
        mkdir -p "$ROOT/.claude/agents"
        if [ -f "$agent_src" ]; then
            if [ ! -f "$agent_dst" ] || grep -q 'speckit-research:agent' "$agent_dst"; then
                if ! cmp -s "$agent_src" "$agent_dst" 2>/dev/null; then
                    cp "$agent_src" "$agent_dst"
                    _change "installed .claude/agents/research-worker.md"
                fi
            else
                _change "kept user-modified .claude/agents/research-worker.md (no speckit-research marker)"
            fi
        fi
        local prefix
        if [ "$shell" = "ps" ]; then
            prefix='pwsh -NoProfile -File "${CLAUDE_PROJECT_DIR}/.specify/extensions/research/scripts/powershell/research.ps1"'
        else
            prefix='bash "${CLAUDE_PROJECT_DIR}/.specify/extensions/research/scripts/bash/research.sh"'
        fi
        local fragment
        fragment="$(jq -n --arg p "$prefix" '{
          PostToolUse: [{matcher: "^(WebSearch|WebFetch|Read|Grep|Glob|Bash|PowerShell|Agent|Task)$|^mcp__",
                         hooks: [{type: "command", command: ($p + " hook post-tool-use"), timeout: 10}]}],
          PreToolUse: [{matcher: "^(WebSearch|WebFetch)$|^mcp__",
                        hooks: [{type: "command", command: ($p + " hook pre-tool-use"), timeout: 10}]}],
          Stop: [{hooks: [{type: "command", command: ($p + " hook stop"), timeout: 30}]}],
          SubagentStop: [{matcher: "research-worker",
                          hooks: [{type: "command", command: ($p + " hook subagent-stop"), timeout: 30}]}],
          SessionStart: [{matcher: "startup|resume|clear|compact",
                          hooks: [{type: "command", command: ($p + " hook session-start"), timeout: 30}]}],
          PreCompact: [{hooks: [{type: "command", command: ($p + " hook pre-compact"), timeout: 60}]}]
        }')"
        mkdir -p "$ROOT/.claude"
        [ -f "$settings" ] || printf '{}\n' > "$settings"
        jq empty "$settings" 2>/dev/null || _die ".claude/settings.json is not valid JSON; fix it before running setup"
        local before_allow
        before_allow="$(jq -c '.permissions.allow // []' "$settings")"
        jq --argjson frag "$fragment" --argjson headless "$headless" '
          def ours: (.command // "") | test("research\\.(sh|ps1)\"? hook ");
          .hooks = (.hooks // {})
          | reduce ($frag | to_entries[]) as $e (.;
              .hooks[$e.key] = (((.hooks[$e.key] // [])
                                 | map(.hooks |= map(select(ours | not)))
                                 | map(select((.hooks | length) > 0))) + $e.value))
          | if $headless then
              .permissions.allow = (((.permissions.allow // []) + [
                  "Bash(bash .specify/extensions/research/scripts/bash/research.sh:*)",
                  "Bash(.specify/extensions/research/scripts/bash/research.sh:*)",
                  "WebSearch", "WebFetch",
                  "Read(research/**)", "Edit(research/**)", "Write(research/**)"
                ]) | unique)
            else . end
        ' "$settings" | _write_atomic "$settings"
        _change "merged research hooks into .claude/settings.json ($shell)"
        if [ "$headless" = "true" ]; then
            local added record="$POINTER_DIR/claude-install.json"
            added="$(jq -c --argjson b "$before_allow" '(.permissions.allow // []) - $b' "$settings")"
            mkdir -p "$POINTER_DIR"
            jq -n --argjson prev "$( [ -f "$record" ] && cat "$record" || printf '{}' )" --argjson a "$added" \
                '$prev + {added_permissions: ((($prev.added_permissions // []) + $a) | unique)}' | _write_atomic "$record"
            _change "added headless permission allow-rules for the research flow"
        fi
    fi
    jq -n --argjson c "$changes" --arg s "$shell" '{INSTALLED: true, SHELL: $s, CHANGES: $c,
      NOTE: "Restart Claude Code (or run /hooks) so the new hooks load."}'
}

# ---------------------------------------------------------------------------
# Dispatcher
# ---------------------------------------------------------------------------

main() {
    local args=() a
    while [ $# -gt 0 ]; do
        a="$1"
        case "$a" in
            --dir) [ $# -ge 2 ] || { printf '{"error": "--dir needs a value"}\n'; exit 1; }; OPT_DIR="$2"; shift 2 ;;
            --dir=*) OPT_DIR="${a#*=}"; shift ;;
            *) args+=("$a"); shift ;;
        esac
    done
    set -- "${args[@]+"${args[@]}"}"
    local cmd="${1:-help}"
    [ $# -gt 0 ] && shift

    if [ "$cmd" = "hook" ]; then
        _hook_main "${1:-}"
        exit 0
    fi

    _engine_init
    case "$cmd" in
        help|-h|--help) cmd_help ;;
        version|--version) printf '{"ENGINE": "bash", "VERSION": "%s"}\n' "$RESEARCH_ENGINE_VERSION" ;;
        create|new) cmd_create "$@" ;;
        preflight) cmd_preflight "$@" ;;
        record) cmd_record "$@" ;;
        source) cmd_source "$@" ;;
        finding) cmd_finding "$@" ;;
        decision) cmd_decision "$@" ;;
        task) cmd_task "$@" ;;
        phase) cmd_phase "$@" ;;
        worker) cmd_worker "$@" ;;
        check) cmd_check "$@" ;;
        status) cmd_status "$@" ;;
        list) cmd_list "$@" ;;
        context) cmd_context "$@" ;;
        loop-status) cmd_loop_status "$@" ;;
        render) cmd_render "$@" ;;
        scaffold) cmd_scaffold "$@" ;;
        checkpoint) cmd_checkpoint "$@" ;;
        activate|resume) cmd_activate "$@" ;;
        pause|deactivate) cmd_pause "$@" ;;
        setup) cmd_setup "$@" ;;
        *) _die "Unknown command '$cmd'. Run: research.sh help" ;;
    esac
}

main "$@"
