"""Shared fixtures for the Spec-Driven Research extension tests.

Every behavioural test runs against both engine implementations: the Bash+jq
engine and its PowerShell port. The PowerShell variant is skipped when ``pwsh``
is not on PATH.
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
from pathlib import Path
from typing import Any

import pytest

PROJECT_ROOT = Path(__file__).resolve().parents[3]
EXT_DIR = PROJECT_ROOT / "extensions" / "research"

HAS_BASH = shutil.which("bash") is not None
HAS_JQ = shutil.which("jq") is not None
HAS_PWSH = shutil.which("pwsh") is not None

_GIT_ENV = {
    "GIT_AUTHOR_NAME": "Test User",
    "GIT_AUTHOR_EMAIL": "test@example.com",
    "GIT_COMMITTER_NAME": "Test User",
    "GIT_COMMITTER_EMAIL": "test@example.com",
}

SPEC_FILLED = """# Research Spec: Vector DBs

## Research Questions

- **RQ1 (P1)**: Which vector databases support hybrid search? — *Why it matters*: engine choice
- **RQ2 (P2)**: What p99 latency do they reach at 10M vectors? — *Why it matters*: SLOs

## Success Criteria

- **SC-001**: every RQ has verified findings
"""

TASKS_FILE = """# Research Tasks

## Phase 1: Setup

- [ ] T001 Confirm scope

## Phase 2: Evidence

- [ ] T010 [P] [RQ1] Official docs for hybrid search → workers/T010-findings.md
- [ ] T011 [P] [RQ2] Public benchmarks → workers/T011-findings.md
- [ ] T012 [RQ1] Merge T010–T011 findings (depends on T010, T011)

## Phase 3: Verification

- [ ] T090 Verify every F###

## Phase 4: Synthesis

- [ ] T099 Write synthesis.md
"""

PLAN_FILLED = """# Research Plan

## Constitution Check

- [x] Art. I turn discipline
"""


def _clean_env() -> dict[str, str]:
    env = {k: v for k, v in os.environ.items()
           if not k.startswith("SPECKIT_") and k != "CLAUDE_PROJECT_DIR"}
    env.update(_GIT_ENV)
    return env


class Engine:
    """Runs one engine implementation inside a throwaway project."""

    def __init__(self, kind: str, project: Path) -> None:
        self.kind = kind
        self.project = project
        base = project / ".specify" / "extensions" / "research" / "scripts"
        if kind == "bash":
            self.cmd = ["bash", str(base / "bash" / "research.sh")]
        else:
            self.cmd = ["pwsh", "-NoProfile", "-NonInteractive", "-File", str(base / "powershell" / "research.ps1")]

    def raw(self, *args: str, stdin: str | None = None, env: dict[str, str] | None = None,
            cwd: Path | None = None) -> subprocess.CompletedProcess:
        full_env = _clean_env()
        if env:
            full_env.update(env)
        return subprocess.run(
            [*self.cmd, *args], cwd=cwd or self.project, input=stdin,
            capture_output=True, text=True, env=full_env, timeout=120,
        )

    def run(self, *args: str, payload: Any = None, stdin: str | None = None,
            env: dict[str, str] | None = None, expect_ok: bool = True) -> Any:
        if payload is not None:
            stdin = json.dumps(payload)
        proc = self.raw(*args, stdin=stdin, env=env)
        if expect_ok:
            assert proc.returncode == 0, (
                f"{self.kind} {' '.join(args)} failed ({proc.returncode})\n"
                f"stdout: {proc.stdout}\nstderr: {proc.stderr}"
            )
        text = proc.stdout.strip()
        try:
            return json.loads(text)
        except json.JSONDecodeError:
            return text

    def fail(self, *args: str, payload: Any = None, stdin: str | None = None,
             env: dict[str, str] | None = None) -> dict:
        if payload is not None:
            stdin = json.dumps(payload)
        proc = self.raw(*args, stdin=stdin, env=env)
        assert proc.returncode != 0, f"expected failure, got success: {proc.stdout}"
        return json.loads(proc.stdout.strip())

    def hook(self, event: str, data: Any, env: dict[str, str] | None = None) -> Any:
        stdin = data if isinstance(data, str) else json.dumps(data)
        proc = self.raw("hook", event, stdin=stdin,
                        env={"CLAUDE_PROJECT_DIR": str(self.project), **(env or {})})
        assert proc.returncode == 0, f"hook must fail open: {proc.stderr}"
        text = proc.stdout.strip()
        return json.loads(text) if text else None

    # -- helpers -------------------------------------------------------------

    def topic(self, name: str = "Vector database landscape 2026", short: str = "vector-db") -> Path:
        out = self.run("create", "--topic", name, "--short-name", short)
        return Path(out["RESEARCH_DIR"])

    def state(self, topic: Path) -> dict:
        return json.loads((topic / "state.json").read_text(encoding="utf-8"))

    def ledger(self, topic: Path) -> dict:
        return json.loads((topic / "ledger.json").read_text(encoding="utf-8"))


def make_project(root: Path, *, git: bool = False) -> Path:
    project = root / "proj"
    (project / ".specify").mkdir(parents=True)
    shutil.copytree(EXT_DIR, project / ".specify" / "extensions" / "research",
                    ignore=shutil.ignore_patterns("__pycache__", "*.pyc", "dist", ".venv"))
    if git:
        subprocess.run(["git", "init", "-q"], cwd=project, check=True)
        subprocess.run(["git", "commit", "--allow-empty", "-q", "-m", "seed"],
                       cwd=project, check=True, env=_clean_env())
    return project


ENGINE_PARAMS = [
    pytest.param("bash", id="bash",
                 marks=pytest.mark.skipif(not (HAS_BASH and HAS_JQ), reason="bash+jq not available")),
    pytest.param("pwsh", id="pwsh",
                 marks=pytest.mark.skipif(not HAS_PWSH, reason="pwsh not available")),
]


@pytest.fixture(params=ENGINE_PARAMS)
def engine(request, tmp_path: Path) -> Engine:
    return Engine(request.param, make_project(tmp_path))


@pytest.fixture(params=ENGINE_PARAMS)
def git_engine(request, tmp_path: Path) -> Engine:
    return Engine(request.param, make_project(tmp_path, git=True))


def seed_topic(eng: Engine) -> Path:
    """A topic with a filled spec, plan and task list."""
    topic = eng.topic()
    (topic / "research-spec.md").write_text(SPEC_FILLED, encoding="utf-8")
    (topic / "research-plan.md").write_text(PLAN_FILLED, encoding="utf-8")
    (topic / "research-tasks.md").write_text(TASKS_FILE, encoding="utf-8")
    return topic


def turn(task: str = "T001", **extra: Any) -> dict:
    return {"task": task, "intent": "test intent", "actions": ["WebSearch: q"],
            "learned": [], "next": "continue", **extra}
