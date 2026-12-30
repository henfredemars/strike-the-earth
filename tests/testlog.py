"""What the slow tests print while they run: every step as it happens, so a
failure can be understood from the run that found it.

The console shows each command on one cut line and each failure's traceback in
full; logs/tests/ keeps every command with its whole reply. -q leaves only the
results and the tracebacks on the console (the log is the same).
"""
from __future__ import annotations

import pathlib
import sys
import time
import traceback

ROOT = pathlib.Path(__file__).resolve().parent.parent
WIDTH = 200

_quiet = False
_log = None
_start = time.monotonic()


def begin(suite: str, argv: list) -> list:
    """Open the log and return argv without -q."""
    global _quiet, _log
    _quiet = "-q" in argv
    sys.stdout.reconfigure(line_buffering=True)
    folder = ROOT / "logs" / "tests"
    folder.mkdir(parents=True, exist_ok=True)
    path = folder / f"{suite}-{time.strftime('%Y%m%d-%H%M%S')}.log"
    _log = path.open("w", buffering=1)
    result(f"full log: {path}")
    return [a for a in argv if a != "-q"]


def result(text: str) -> None:
    """A line that is always printed."""
    print(text)
    if _log:
        _log.write(text + "\n")


def step(command: str, rc: int = 0, output: str = "", began: float | None = None) -> None:
    """One command run by a test, with what it answered."""
    now = time.monotonic()
    line = f"{now - _start:7.1f}s  {command}"
    end = "" if began is None else f" ({now - began:.1f}s)"
    if _log:
        _log.write(f"{line} -> rc={rc}{end}\n{output.rstrip()}\n")
    if not _quiet:
        reply = " ".join(output.split())
        answer = "ok" if rc == 0 else f"rc={rc} {reply}"
        print(f"{line[:WIDTH]} -> {answer[:WIDTH]}{end}")


def failure() -> None:
    """The traceback of the exception being handled."""
    result(traceback.format_exc().rstrip())
