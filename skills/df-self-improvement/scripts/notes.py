#!/usr/bin/env python3
"""Keep the fort notes short. Nothing is deleted: old text moves to *_ARCHIVE.md.

  python3 skills/df-self-improvement/scripts/notes.py checkpoint <<'EOF_NOTE'
  - Date: ...
  - Vitals: ...
  - What changed: ...
  - Next 3 goals: ...
  EOF_NOTE
  python3 skills/df-self-improvement/scripts/notes.py trim

checkpoint replaces the checkpoint in notes/PLAYTEST.md, archives every
section but the Friction Queue, open questions and playtest findings, then trims. trim moves the
oldest lessons (they are added at the top) out of notes/LESSONS.md.
"""
import os
import pathlib
import re
import sys

CHECKPOINT_LINES = 25
CHECKPOINT_CHARS = 3000
QUEUE_LINES = 40
LESSON_LINES = 150
KEEP = re.compile(r"friction queue|open questions|unsupported mechanics|harness bugs|what i learned", re.I)


def split(text):
    """(preamble, [section, ...]); a section starts at a "## " line outside code blocks."""
    parts, current, fenced = [], [], False
    for line in text.splitlines():
        if line.startswith("```"):
            fenced = not fenced
        if line.startswith("## ") and not fenced:
            parts.append(current)
            current = []
        current.append(line)
    parts.append(current)
    return "\n".join(parts[0]).strip(), ["\n".join(p).strip() for p in parts[1:]]


def join(preamble, sections):
    return "\n\n".join(x for x in [preamble, *sections] if x) + "\n"


def archive(path, sections):
    if not sections:
        return
    old = path.with_name(path.stem + "_ARCHIVE.md")
    preamble, earlier = split(old.read_text()) if old.exists() else (f"# Archived from {path.name}", [])
    old.write_text(join(preamble, sections + earlier))


def checkpoint(notes, body):
    body = body.strip()
    if not body:
        raise ValueError("no checkpoint text on stdin")
    lines = body.splitlines()
    if len(lines) > CHECKPOINT_LINES or len(body) > CHECKPOINT_CHARS:
        raise ValueError(f"checkpoint is {len(lines)} lines, {len(body)} characters; the limit is "
                         f"{CHECKPOINT_LINES} lines and {CHECKPOINT_CHARS} characters. Keep only what "
                         "the next session needs")
    if any(x.startswith("## ") for x in lines):
        raise ValueError('leave out "## " headings; this command writes the heading')
    path = notes / "PLAYTEST.md"
    preamble, sections = split(path.read_text() if path.exists() else "# Fort plan and checkpoint")
    kept = [s for s in sections if KEEP.search(s.splitlines()[0])]
    archive(path, [s for s in sections if s not in kept])
    path.write_text(join(preamble, [f"## Checkpoint\n\n{body}", *kept]))
    print(f"checkpoint written; {len(sections) - len(kept)} old section(s) moved to the archive")
    for s in kept:
        n = len(s.splitlines())
        if n > QUEUE_LINES:
            print(f"WARNING: '{s.splitlines()[0][3:]}' is {n} lines (limit {QUEUE_LINES}): "
                  "delete finished items and merge the rest")


def trim(notes):
    path = notes / "LESSONS.md"
    if not path.exists():
        return
    preamble, sections = split(path.read_text())
    size, keep = len(preamble.splitlines()), 0
    for s in sections:
        size += len(s.splitlines()) + 1
        if size > LESSON_LINES and keep:
            break
        keep += 1
    archive(path, sections[keep:])
    if sections[keep:]:
        path.write_text(join(preamble, sections[:keep]))
    print(f"lessons: kept {keep}, archived {len(sections) - keep}")


def main(argv):
    root = pathlib.Path(os.environ.get("DF_ROOT") or pathlib.Path(__file__).resolve().parents[3])
    notes = root / "notes"
    if argv not in (["checkpoint"], ["trim"]):
        print("usage: notes.py checkpoint|trim", file=sys.stderr)
        return 2
    notes.mkdir(exist_ok=True)
    try:
        if argv == ["checkpoint"]:
            checkpoint(notes, "" if sys.stdin.isatty() else sys.stdin.read())
            (notes / ".checkpoint-stamp").touch()   # turn.py stops asking for this season
        trim(notes)
    except ValueError as e:
        print(f"nothing changed: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
