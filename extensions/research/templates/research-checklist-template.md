# Research Quality Checklist: [TOPIC]

**Research ID**: [###-topic] | **Created**: [DATE] | **Reviewer**: [FILL: name]

<!--
  "Unit tests for the research." Reviewer-owned: the agent prepares this list
  but MUST NOT tick items on its own behalf (constitution Governance). Automated
  counterparts are listed after each item.
-->

## Coverage

- [ ] CHK001 Every research question has at least one verified finding (`check --gate coverage`)
- [ ] CHK002 Each RQ draws on at least the planned number of distinct sources (`check --gate coverage`)
- [ ] CHK003 Grade-A (primary) sources back the claims the recommendations depend on

## Evidence

- [ ] CHK004 No unverified claim appears in synthesis.md (`check --gate synthesis`)
- [ ] CHK005 Spot-check: 5 random findings match the excerpts of their cited sources
- [ ] CHK006 Conflicting findings reference decisions that explain the resolution (`check --gate verification`)

## Process

- [ ] CHK007 TURN ids in the turn log are contiguous with no gaps (`check --gate integrity`)
- [ ] CHK008 Superseded findings are struck through with a reason, none deleted
- [ ] CHK009 Scope or method changes are recorded as decisions
- [ ] CHK010 No violations remain unexplained in state.json (`status`)

## Synthesis

- [ ] CHK011 The bottom line answers the research questions directly
- [ ] CHK012 Limitations and open questions are stated, not hidden
