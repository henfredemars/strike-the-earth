#!/usr/bin/env python3
"""notes.py on throwaway notes. No container needed."""
import os
import pathlib
import subprocess
import sys
import tempfile

SCRIPT = pathlib.Path(__file__).resolve().parent.parent / "skills/df-self-improvement/scripts/notes.py"


def run(root, command, text=""):
    return subprocess.run([sys.executable, str(SCRIPT), command], input=text, capture_output=True,
                          text=True, env={**os.environ, "DF_ROOT": str(root)})


def main():
    with tempfile.TemporaryDirectory() as tmp:
        notes = pathlib.Path(tmp) / "notes"
        notes.mkdir()
        plan, lessons = notes / "PLAYTEST.md", notes / "LESSONS.md"
        plan.write_text("# Plan\n\n## Checkpoint (old)\n- old state\n\n## Status\n- stale\n\n"
                        "## Friction Queue\n- a tool\n\n## What I learned\n- a finding\n")
        lessons.write_text("# Lessons\n\n" + "".join(f"## lesson {i}\n" + "- x\n" * 20 for i in range(12)))

        too_long = run(tmp, "checkpoint", "- x\n" * 26)
        assert too_long.returncode == 1 and "old state" in plan.read_text(), too_long

        ok = run(tmp, "checkpoint", "- new state\n")
        assert ok.returncode == 0, ok
        text = plan.read_text()
        assert "new state" in text and "a tool" in text and "a finding" in text and "old state" not in text and "stale" not in text, text
        old = (notes / "PLAYTEST_ARCHIVE.md").read_text()
        assert "old state" in old and "stale" in old, old

        kept, moved = lessons.read_text(), (notes / "LESSONS_ARCHIVE.md").read_text()
        assert len(kept.splitlines()) <= 150 and "lesson 0\n" in kept, kept
        assert "lesson 11\n" in moved and (kept + moved).count("## lesson") == 12, moved

        before = lessons.read_text()
        assert run(tmp, "trim").returncode == 0 and lessons.read_text() == before
    print("ok   notes.py")


if __name__ == "__main__":
    main()
