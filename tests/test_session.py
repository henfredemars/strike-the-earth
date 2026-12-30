#!/usr/bin/env python3
"""dfctl's session to the container, with a stub podman. No container needed."""
import importlib.machinery
import importlib.util
import json
import os
import pathlib
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.dont_write_bytecode = True
loader = importlib.machinery.SourceFileLoader("dfctl", str(ROOT / "bin/dfctl"))
dfctl = importlib.util.module_from_spec(importlib.util.spec_from_loader("dfctl", loader))
loader.exec_module(dfctl)

# Stands in for podman: runs the session's loop on the host, with a fake dfhack-run.
PODMAN = """#!/bin/sh
if [ "$1" = inspect ]; then cat "$STUB/running"; exit; fi
grep -q true "$STUB/running" || exit 125
echo start >> "$STUB/starts"
exec sh -c "$(printf '%s' "$6" | sed "s#/opt/df/dfhack-run#$STUB/dfhack-run#")"
"""
DFHACK = """#!/bin/sh
req="$RUN/req-$2.json"
grep -q hang "$req" && exec sleep 20
grep -q die "$req" && kill -9 $PPID $(ps -o ppid= $PPID) 2>/dev/null
grep -q silent "$req" && exit 3
printf '{"ok": true, "data": {"echo": %s}}' "$(cat "$req")" > "$RUN/res-$2.json"
"""


def main():
    with tempfile.TemporaryDirectory() as d:
        stub = pathlib.Path(d)
        for name, text in (("podman", PODMAN), ("dfhack-run", DFHACK)):
            (stub / name).write_text(text)
            (stub / name).chmod(0o755)
        (stub / "running").write_text("true\n")
        run_dir = dfctl.RUN_DIRS["df-test"] = stub / "run"
        run_dir.mkdir()
        os.environ.update(PATH=f"{d}:{os.environ['PATH']}", STUB=d, RUN=str(run_dir))
        starts = lambda: len((stub / "starts").read_text().split())
        ask = lambda op, **kw: dfctl.exchange("df-test", op, {}, **kw)

        for op in ("a", "b", "c"):
            assert ask(op)["data"]["echo"]["op"] == op
        assert starts() == 1, "the session was not reused"
        assert ask("silent")["error"] == "no response file produced"
        assert "timed out" in ask("hang", timeout=1)["error"]
        assert ask("after")["data"]["echo"]["op"] == "after" and starts() == 1
        assert not ask("die")["ok"]
        assert ask("again")["ok"] and starts() == 2, "a lost session was not replaced"
        dfctl._sessions["df-test"].busy = True   # as inside a signal handler
        assert ask("nested")["ok"] and starts() == 3
        dfctl.close_sessions()
        (stub / "running").write_text("false\n")
        try:
            ask("down")
            raise AssertionError("no error with the container stopped")
        except dfctl.NotRunning:
            pass
        left = list(run_dir.iterdir())
        assert not left, f"files left behind: {left}"
    dfctl.close_sessions()
    print("dfctl session: all passed")


if __name__ == "__main__":
    main()
