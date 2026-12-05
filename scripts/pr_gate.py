#!/usr/bin/env python3
"""The local pull-request gate: `just pr` (quick) and `just ci` (full).

It runs, in order, the checks the `check (stable, *)` jobs of
`.github/workflows/ci.yml` run, so a branch that passes here passes them
unless the runner differs. Each stage is named `CATEGORY: detail`. A stage's
output is captured and printed only when it fails; the gate stops at the
first failure and prints the command to rerun from there.

Every moon stage shares the workspace's `_build`, which moon locks, so the
stages run one after another: lanes would only wait on each other.

Tests run with a throwaway HOME, so nothing a test writes under `~` (session
stores, `~/.earthshine`) touches the real one. MOON_HOME keeps pointing at
the real toolchain.

One run per worktree: a second run in the same worktree refuses at once
(`_build/.pr-gate.lock`); a lock whose pid is gone is taken over.

One run per machine at a time, and a capped one. Each worktree has its own
`_build`, so every run compiles the whole workspace, and moon starts one job
per core: two runs in two worktrees put dozens of `moonc` processes on the
machine, which froze a 16 GB laptop. A run waits for the machine lock
(`~/.cache/earthshine/pr-gate.lock`, released by the kernel when its holder
exits) and passes `-j` (default 4, `--jobs` or EARTHSHINE_GATE_JOBS) to every
moon command that takes one.

Left to CI: the standalone-module publish checks (they need node and stage
copies of the modules), the desktop and browser end-to-end suites, and the
Windows and Linux desktop packages.
"""

from __future__ import annotations

import argparse
import dataclasses
import fcntl
import json
import re
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LOCK = ROOT / "_build" / ".pr-gate.lock"
EXIT_BUSY = 75  # EX_TEMPFAIL: nothing ran
MACHINE_LOCK = Path.home() / ".cache" / "earthshine" / "pr-gate.lock"
DEFAULT_JOBS = 4
# The moon subcommands that take `-j`; `info` and `cram test` do not.
MOON_JOB_COMMANDS = {"check", "test", "build", "run"}
CI_WORKFLOW = ROOT / ".github" / "workflows" / "ci.yml"
INTEGRATION_RUN = re.compile(r"^\s*moon run (tests/integration/[\w-]+\.mbtx) (\S+)\s*$")


def integration_runs(workflow: str) -> list[tuple[str, str]]:
    """The integration scripts CI runs, with the executable each is given, in CI's
    order, read from the workflow so the gate cannot drift from it."""
    runs = []
    for line in workflow.splitlines():
        match = INTEGRATION_RUN.match(line)
        if match and match.groups() not in runs:
            runs.append(match.groups())
    return runs


@dataclasses.dataclass(frozen=True)
class Stage:
    name: str
    command: tuple[str, ...]
    # Run with a throwaway HOME (tests and scripts that may write under ~).
    isolated_home: bool = False


def sh(script: str) -> tuple[str, ...]:
    return ("bash", "-eu", "-o", "pipefail", "-c", script)


def stages_for(scope: str) -> list[Stage]:
    """The plan of a scope, in order. `quick` is `just pr`; `full` adds the js and
    wasm test suites and the wasm TUI launch of the js/wasm CI jobs."""
    plan = [
        Stage(
            "PROMPTS: generated sources",
            sh(
                "moon run -j \"$GATE_JOBS\" scripts/md_to_mbt_string -- --check prompt/default_prompt.mbt.md prompt/generated_default_prompt.mbt\n"
                "moon run -j \"$GATE_JOBS\" scripts/md_to_mbt_string -- --check prompt/moonbit_syntax_and_api.mbt.md prompt/generated_moonbit_syntax_and_api.mbt"
            ),
        ),
        Stage("FORMAT: moon fmt", ("moon", "fmt", "--check")),
        Stage("CHECK: native", ("moon", "check", "--target", "native", "--deny-warn")),
        Stage("CHECK: js", ("moon", "check", "--target", "js", "--deny-warn")),
        Stage("CHECK: wasm", ("moon", "check", "--target", "wasm", "--deny-warn")),
        Stage(
            "INTERFACES: generated .mbti",
            sh(
                "moon info\n"
                "untracked=\"$(git ls-files --others --exclude-standard -- '*.mbti')\"\n"
                "if [ -n \"$untracked\" ] || ! git diff --quiet --ignore-blank-lines -- '*.mbti'; then\n"
                "  echo 'moon info changed interfaces; review and commit them:'\n"
                "  git status --short -- '*.mbti'\n"
                "  git diff --ignore-blank-lines -- '*.mbti'\n"
                "  exit 1\n"
                "fi"
            ),
        ),
        Stage(
            "VERSIONS: TUI in lockstep",
            sh(
                "root=\"$(sed -n 's/^version = \"\\(.*\\)\"$/\\1/p' moon.mod)\"\n"
                "tui=\"$(sed -n 's/^version = \"\\(.*\\)\"$/\\1/p' openseek_tui/moon.mod)\"\n"
                "if [ -z \"$root\" ] || [ \"$root\" != \"$tui\" ]; then\n"
                "  echo \"moon.mod is $root but openseek_tui/moon.mod is $tui; release them together\"; exit 1\n"
                "fi"
            ),
        ),
        Stage("WORKFLOWS: bundled scripts", ("moon", "run", "scripts/check-workflows.mbtx")),
        Stage(
            "WORKFLOWS: offline child contract",
            ("moon", "run", "tests/integration/workflows"),
            isolated_home=True,
        ),
        Stage("TEST: native", ("moon", "test", "--target", "native"), isolated_home=True),
        Stage(
            "CRAM: CLI docs",
            ("moon", "cram", "test", "tests/cram", "--shell", "bash"),
            isolated_home=True,
        ),
        Stage(
            "CRAM: TUI docs",
            ("moon", "cram", "test", "openseek_tui/tests/cram", "--shell", "bash"),
            isolated_home=True,
        ),
        Stage(
            "BUILD: engine and app server",
            ("moon", "build", ".", "desktop/backend/server", "--target", "native"),
        ),
        *(
            Stage(
                f"INTEGRATION: {Path(script).stem}",
                ("moon", "run", script, executable),
                isolated_home=True,
            )
            for script, executable in integration_runs(CI_WORKFLOW.read_text())
        ),
    ]
    if scope == "full":
        plan += [
            Stage("TEST: js", ("moon", "test", "--target", "js"), isolated_home=True),
            Stage("TEST: wasm", ("moon", "test", "--target", "wasm"), isolated_home=True),
            Stage(
                "BUILD: wasm TUI launch",
                sh(
                    "moon build -j \"$GATE_JOBS\" --target wasm --release openseek_tui\n"
                    "moonrun _build/wasm/release/build/moonbitlang/openseek_tui/openseek_tui.wasm -- --help >/dev/null"
                ),
                isolated_home=True,
            ),
        ]
    return plan


def select(plan: list[Stage], only: list[str], start: str | None) -> list[Stage]:
    """The stages to run: those whose names contain one of `only` (case-insensitive),
    or all; then from the first whose name contains `start`."""
    if only:
        wanted = [needle.lower() for needle in only]
        plan = [stage for stage in plan if any(needle in stage.name.lower() for needle in wanted)]
    if start is not None:
        names = [stage.name.lower() for stage in plan]
        index = next((i for i, name in enumerate(names) if start.lower() in name), None)
        if index is None:
            raise ValueError(f"no stage matches --from {start!r}")
        plan = plan[index:]
    if not plan:
        raise ValueError("no stage selected")
    return plan


def capped(command: tuple[str, ...], jobs: int) -> tuple[str, ...]:
    """`command` with `-j jobs` after the moon subcommand, when it takes one."""
    if len(command) > 1 and command[0] == "moon" and command[1] in MOON_JOB_COMMANDS:
        return (*command[:2], "-j", str(jobs), *command[2:])
    return command


def format_duration(seconds: float) -> str:
    total = int(round(seconds))
    if total < 60:
        return f"{total}s"
    return f"{total // 60}m {total % 60:02d}s"


# --- one run per worktree ---------------------------------------------------


def pid_alive(pid: int) -> bool:
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    return True


def read_holder(path: Path) -> dict | None:
    try:
        data = json.loads(path.read_text())
        return data if isinstance(data.get("pid"), int) else None
    except (OSError, ValueError, AttributeError):
        return None


def acquire(path: Path, command: str) -> bool:
    """Take the lock; False when a live run holds it (a message is printed)."""
    path.parent.mkdir(parents=True, exist_ok=True)
    record = json.dumps(
        {"pid": os.getpid(), "started": time.strftime("%Y-%m-%d %H:%M:%S"), "command": command}
    )
    for _ in range(2):
        try:
            fd = os.open(path, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o644)
        except FileExistsError:
            holder = read_holder(path)
            if holder is not None and pid_alive(holder["pid"]):
                print(
                    f"gate: another run holds this worktree (pid {holder['pid']}, started "
                    f"{holder['started']}, `{holder['command']}`); not started. If that pid is "
                    f"not a gate run, delete {path}",
                    file=sys.stderr,
                )
                return False
            print(f"gate: taking over a stale lock ({path})", file=sys.stderr)
            path.unlink(missing_ok=True)
            continue
        with os.fdopen(fd, "w") as handle:
            handle.write(record)
        return True
    return False


def wait_for_machine(path: Path, command: str):
    """Hold the machine-wide lock, waiting while another worktree's run has it.
    The open file is the lock: keep it until the run ends."""
    path.parent.mkdir(parents=True, exist_ok=True)
    handle = open(path, "a+")
    try:
        fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        handle.seek(0)
        holder = handle.read().strip() or "another run"
        print(f"gate: waiting for the run holding {path}: {holder}", file=sys.stderr, flush=True)
        fcntl.flock(handle, fcntl.LOCK_EX)
    handle.seek(0)
    handle.truncate()
    handle.write(f"pid {os.getpid()} in {ROOT}, `{command}`")
    handle.flush()
    return handle


# --- running -------------------------------------------------------------------


def environment(home: Path | None, jobs: int) -> dict[str, str]:
    env = dict(os.environ)
    env["GATE_JOBS"] = str(jobs)
    if home is not None:
        env.setdefault("MOON_HOME", str(Path.home() / ".moon"))
        env["HOME"] = str(home)
    return env


def run_stage(stage: Stage, home: Path, jobs: int) -> tuple[int, str, float]:
    started = time.monotonic()
    result = subprocess.run(
        capped(stage.command, jobs),
        cwd=ROOT,
        env=environment(home if stage.isolated_home else None, jobs),
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        errors="replace",
    )
    return result.returncode, result.stdout, time.monotonic() - started


def run(scope: str, plan: list[Stage], jobs: int) -> int:
    print(f"EARTHSHINE GATE  scope={scope}, stages={len(plan)}, jobs={jobs}", flush=True)
    started = time.monotonic()
    home = Path(tempfile.mkdtemp(prefix="earthshine-gate-home-"))
    try:
        for index, stage in enumerate(plan, 1):
            code, output, seconds = run_stage(stage, home, jobs)
            if code != 0:
                print(f"--- output of {stage.name}", flush=True)
                print(output.rstrip("\n"), flush=True)
                print(f"FAIL  {stage.name}, exit {code}, {format_duration(seconds)}", flush=True)
                print(
                    f"FAIL  gate, {index - 1}/{len(plan)} passed, {format_duration(time.monotonic() - started)}. "
                    f"Rerun from here: python3 scripts/pr_gate.py {scope} --from '{stage.name}'",
                    flush=True,
                )
                return code
            print(f"PASS  {stage.name}, {format_duration(seconds)}", flush=True)
        print(
            f"PASS  gate, {len(plan)}/{len(plan)} passed, {format_duration(time.monotonic() - started)}",
            flush=True,
        )
        return 0
    finally:
        shutil.rmtree(home, ignore_errors=True)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Run the Earthshine pull-request gate")
    parser.add_argument("scope", nargs="?", default="quick", choices=("quick", "full"))
    parser.add_argument("--only", action="append", default=[], help="run the stages whose names contain this text")
    parser.add_argument("--from", dest="start", help="start at the first stage whose name contains this text")
    parser.add_argument("--list", action="store_true", help="print the plan and run nothing")
    parser.add_argument(
        "--jobs",
        type=int,
        default=int(os.environ.get("EARTHSHINE_GATE_JOBS", DEFAULT_JOBS)),
        help=f"moon's parallel jobs per command (default {DEFAULT_JOBS}, or EARTHSHINE_GATE_JOBS)",
    )
    args = parser.parse_args(argv)
    if args.jobs < 1:
        parser.error("--jobs must be at least 1")
    try:
        plan = select(stages_for(args.scope), args.only, args.start)
    except ValueError as error:
        parser.error(str(error))
    if args.list:
        for stage in plan:
            home = " [isolated HOME]" if stage.isolated_home else ""
            print(f"{stage.name}{home}: {' '.join(capped(stage.command, args.jobs))}")
        return 0
    command = " ".join(["pr_gate.py", *(argv if argv is not None else sys.argv[1:])])
    if not acquire(LOCK, command):
        return EXIT_BUSY
    try:
        with wait_for_machine(MACHINE_LOCK, command):
            return run(args.scope, plan, args.jobs)
    finally:
        LOCK.unlink(missing_ok=True)


if __name__ == "__main__":
    sys.exit(main())
