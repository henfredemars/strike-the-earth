#!/usr/bin/env python3
"""Smoke tests for the host commands in bin/, against the test profile only.

Run with no Dwarf Fortress container needed beforehand: the test starts
df-test, loads the test fort, exercises each command and stops it again.
Refuses to run while the real fortress container is up.
"""
from __future__ import annotations

import hashlib
import importlib.machinery
import importlib.util
import json
import os
import pathlib
import runpy
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time

import testlog

ROOT = pathlib.Path(__file__).resolve().parent.parent
BIN = ROOT / "bin"
ENV = {**os.environ, "DF_PROFILE": "test"}


def run(cmd: str, *args, rc: int = 0, env: dict | None = None, stdin: str | None = None, timeout=180) -> str:
    began = time.monotonic()
    p = subprocess.run([str(BIN / cmd), *map(str, args)], capture_output=True, text=True,
                       errors="replace", env={**ENV, **(env or {})}, input=stdin, timeout=timeout)
    testlog.step(" ".join([cmd, *map(str, args)]), p.returncode, p.stdout + p.stderr, began)
    assert p.returncode == rc, f"{cmd} {args}: rc={p.returncode} want {rc}\n{p.stdout[-600:]}{p.stderr[-600:]}"
    return p.stdout + p.stderr


def status() -> dict:
    return json.loads(run("dfctl", "core.status"))["data"]


def running(container: str) -> bool:
    p = subprocess.run(["podman", "inspect", "-f", "{{.State.Running}}", container],
                       capture_output=True, text=True)
    return p.stdout.strip() == "true"


def focus_becomes(prefix: str) -> bool:
    for _ in range(600):
        if status()["focus"].startswith(prefix):
            return True
        time.sleep(0.25)
    return False


def pause_becomes(value: bool) -> bool:
    for _ in range(600):
        if status()["raw_paused"] is value:
            return True
        time.sleep(0.25)
    return False


def map_view():
    run("dfctl", "ui.press", "key=LEAVESCREEN") if status()["focus"] != "dwarfmode/Default" else None
    assert focus_becomes("dwarfmode/Default"), status()["focus"]


# One test per command, named after it. Order matters: up, open, ..., down.

def df_build():
    # Stub podman so the check never replaces the working image.
    with tempfile.TemporaryDirectory() as d:
        stub = pathlib.Path(d) / "podman"
        stub.write_text('#!/bin/sh\necho "STUB podman $*"\n')
        stub.chmod(0o755)
        out = run("df-build", env={"PATH": f"{d}:{os.environ['PATH']}"})
    assert ": OK" in out and "STUB podman build -t localhost/dfhack:" in out, out


def df_fetch():
    # A stand-in tree and a stub curl: no network, and vendor/ is left alone.
    with tempfile.TemporaryDirectory() as d:
        root = pathlib.Path(d)
        (root / "bin").mkdir()
        (root / "vendor").mkdir()
        shutil.copy(BIN / "df-fetch", root / "bin" / "df-fetch")
        name = "df_test.tar.bz2"
        good = hashlib.sha256(b"payload").hexdigest()
        (root / "vendor" / "SHA256SUMS").write_text(f"{good}  {name}\n")
        curl = root / "curl"
        curl.write_text('#!/bin/sh\nwhile [ "$1" != -o ]; do shift; done\nprintf %s "$PAYLOAD" > "$2"\n')
        curl.chmod(0o755)

        def fetch(payload):
            env = {**ENV, "PATH": f"{d}:{os.environ['PATH']}", "PAYLOAD": payload}
            return subprocess.run([str(root / "bin" / "df-fetch")], env=env, capture_output=True, text=True)

        bad = fetch("tampered")
        assert bad.returncode != 0 and "mismatch" in bad.stderr, bad
        assert [p.name for p in (root / "vendor").iterdir()] == ["SHA256SUMS"], "bad download kept"
        ok = fetch("payload")
        assert ok.returncode == 0 and (root / "vendor" / name).read_bytes() == b"payload", ok
        again = fetch("tampered")
        assert again.returncode == 0 and "already present" in again.stdout, again


def turn_script():
    script = ROOT / "skills" / "df-self-improvement" / "scripts" / "turn.py"
    env = {k: v for k, v in ENV.items() if k != "DF_ROOT"}
    p = subprocess.run([sys.executable, str(script), "--profile", "test", "--days", "0.1"],
                       input="fort.vitals\n", capture_output=True, text=True, env=env,
                       cwd="/", timeout=180)
    assert p.returncode == 0 and "ok   fort.vitals" in p.stdout, p.stdout[-800:] + p.stderr[-800:]
    assert pause_becomes(True), "turn.py left the game running"


def df_up():
    out = run("df-up", "--test")
    assert "is up" in out and running("df-test"), out


def df_open():
    out = run("df-open", "--test")
    assert "loaded" in out and status()["map_loaded"] and status()["paused"], out


def dfctl():
    assert json.loads(run("dfctl", "catalog"))["data"]["count"] > 0
    assert json.loads(run("dfctl", "units.list", "limit=1"))["data"]["units"]
    assert json.loads(run("dfctl", "--stdin", "units.list", stdin='{"limit": 1}'))["ok"]
    with tempfile.NamedTemporaryFile("w", suffix=".json") as f:
        f.write('{"limit": 1}')
        f.flush()
        assert json.loads(run("dfctl", "--file", f.name, "units.list"))["ok"]
    run("dfctl", "no.such_op", rc=1)
    counted = json.loads(run("dfctl", "units.list", "count_by=alive"))["data"]
    assert sum(counted["counts"].values()) == counted["matched"] > 0, counted
    one = json.loads(run("dfctl", "units.list", "fields=id"))["data"]["units"][0]
    picked = json.loads(run("dfctl", "units.list", f"where=id={one['id']}", "fields=id"))["data"]["units"]
    table = run("dfctl", "units.list", "fields=id", "brief=true")
    assert "units (" in table and f"  {one['id']}" in table and "{" not in table, table
    assert picked == [one], picked
    assert "no row has field" in run("dfctl", "units.list", "where=bogus=1", rc=1)
    assert "does not take where" in run("dfctl", "core.pause", "where=a=1", rc=1)


def dflog():
    with tempfile.NamedTemporaryFile("w", suffix=".jsonl") as f:
        for i, ok in ((1, True), (2, False)):
            f.write(json.dumps({"ts": f"2000-01-0{i}T00:00:00", "profile": "test", "op": "zone.create",
                                "args": {"n": i}, "ok": ok, "data": {"big": "x" * 999}, "error": "nope"}) + "\n")
        f.flush()
        env = {**ENV, "DF_LOG": f.name}
        out = run("dflog", "op=zone.*", env=env)
        assert "(2 of 2 matching)" in out and max(map(len, out.splitlines())) < 500, out
        assert "(1 of 1 matching)" in run("dflog", "failed=true", env=env)
    run("dflog", "bogus=1", rc=2)


def df_status():
    out = run("df-status")
    assert "Container: Up" in out and "HTTP 200" in out, out


def df_url():
    out = run("df-url")
    assert "vnc.html" in out and "df-test" in out and ":6090/" in out, out
    # unasked, every wrapper means the real fort, and --test the test one
    unset = {"DF_PROFILE": ""}
    assert ":6080/" in run("df-url", env=unset) and ":6090/" in run("df-url", "--test", env=unset)


def df_logs():
    assert "=====" in run("df-logs")


def df_screen():
    start = time.time()
    path = pathlib.Path(run("df-screen").strip())
    assert path.read_bytes()[:4] == b"\x89PNG" and path.stat().st_mtime >= start - 1, path


def df_ocr():
    map_view()
    run("df-screen")
    out = run("df-ocr")
    assert "Outpost" in out or "Food" in out, out[:300]


def df_wait():
    map_view()
    assert "Stocks" in run("df-wait", "--profile", "test", "--timeout", 5, "Stocks")
    run("df-wait", "--profile", "test", "--timeout", 1, "no-such-label-zzz", rc=1)


def df_click_label():
    map_view()
    run("df-click-label", "--profile", "test", "--timeout", 5, "Stocks")
    assert focus_becomes("dwarfmode/Stocks"), status()["focus"]
    map_view()


def df_click():
    map_view()
    size = subprocess.run(["podman", "exec", "--env", "DISPLAY=:99", "df-test", "xdotool", "getdisplaygeometry"],
                          capture_output=True, text=True, check=True).stdout.split()
    run("df-click", 20, int(size[1]) - 26)  # the citizens button, in the bottom left corner
    assert focus_becomes("dwarfmode/Info"), status()["focus"]
    map_view()


def df_key():
    map_view()
    run("df-key", "space")
    assert pause_becomes(False), "space did not unpause"
    run("df-key", "space")
    assert pause_becomes(True), "space did not pause again"


def df_type():
    map_view()
    run("df-type", " ")
    assert pause_becomes(False), "typed space did not unpause"
    run("df-type", " ")
    assert pause_becomes(True), "typed space did not pause again"


def df_save():
    backups = ROOT / "backups"
    before = set(backups.glob("test-saves-*.tar.gz"))
    run("df-save")
    new = set(backups.glob("test-saves-*.tar.gz")) - before
    assert len(new) == 1, new
    archive = new.pop()
    try:
        with tarfile.open(archive) as t:
            assert any(n.endswith("world.sav") for n in t.getnames())
    finally:
        archive.unlink()


def df_down():
    start = time.time()
    out = run("df-down", "--profile", "test")
    assert "stopped df-test" in out and not running("df-test"), out
    assert any(p.stat().st_mtime >= start - 1 for p in (ROOT / "test-saves").rglob("world.sav")), "not saved"
    run("dfctl", "core.status", rc=2)


def crash_logs_are_kept():
    """A game that dies on its own leaves its logs behind when it is started again."""
    logs = ROOT / "test-state" / "logs"
    run("df-up", "--test")
    subprocess.run(["podman", "kill", "df-test"], capture_output=True, check=True)
    before = set(logs.glob("crash-*"))
    try:
        assert "did not stop cleanly" in run("df-up", "--test")
        new = set(logs.glob("crash-*")) - before
        assert len(new) == 1, new
        kept = new.pop()
        assert (kept / "exit-code").read_text().strip() == "137" and (kept / "stderr.log").exists(), list(kept.iterdir())
    finally:
        for d in set(logs.glob("crash-*")) - before:
            shutil.rmtree(d)
        run("df-down", "--profile", "test")


def liaison_window_is_read_at_any_size():
    tool = runpy.run_path(str(BIN / "dfctl"), run_name="dfctl_lib")
    said = "Liaison: a long line that reaches well past the small box above the window."

    def screen(width: int, left: int, above: int) -> list:
        pad, wide = " " * left, max(width, len(said) + 4)
        inner = wide - 2
        rows = [pad + "\u250c" + "\u2500" * 9 + "\u2510"] * above   # another box, same column
        rows += [pad + "\u250c" + "\u2500" * inner + "\u2510"]
        for text in ("", " " + said, "", " \u250c" + "\u2500" * 8 + "\u2510", " \u2502 Okay   \u2502"):
            rows.append(pad + "\u2502" + text.ljust(inner) + "\u2502")
        return rows

    for width, left, above in ((80, 0, 0), (120, 4, 1), (250, 37, 6)):
        assert tool["dialogue_text"](screen(width, left, above)) == said, (width, left, above)
    assert tool["dialogue_text"](["no window here"]) == ""


def df_restore():
    backups, saves = ROOT / "backups", ROOT / "test-saves"
    with tempfile.TemporaryDirectory() as d:
        d = pathlib.Path(d)
        (d / "test-saves" / "region9").mkdir(parents=True)
        (d / "test-saves" / "region9" / "world.sav").write_text("x")
        good, bad = d / "good.tar.gz", d / "bad.tar.gz"
        with tarfile.open(good, "w:gz") as t:
            t.add(d / "test-saves", "test-saves")
        with tarfile.open(bad, "w:gz") as t:
            t.add(d / "test-saves", "elsewhere")
        assert "never go into the real fort" in run("df-restore", good, rc=1)
        assert "not a df-save snapshot" in run("df-restore", "--test", bad, rc=1)
        run("df-restore", "--test", d / "missing.tar.gz", rc=1)
        # swap the small stand-in in, then put the test world back
        before = set(backups.glob("test-replaced-*"))
        run("df-restore", "--test", good)
        aside = (set(backups.glob("test-replaced-*")) - before).pop()
        try:
            assert (saves / "region9" / "world.sav").read_text() == "x"
            assert any(aside.rglob("world.sav")), "the old saves were not kept"
        finally:
            shutil.rmtree(saves)
            aside.rename(saves)


def df_fixtures():
    """Off by default, only the real fort, never twice."""
    loader = importlib.machinery.SourceFileLoader("df_fixtures", str(BIN / "df-fixtures"))
    mod = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
    loader.exec_module(mod)
    with tempfile.TemporaryDirectory() as d:
        mod.DIR, mod.FLAG = pathlib.Path(d) / "fixtures", pathlib.Path(d) / "run" / "collect"
        old = os.environ.pop("DF_FIXTURES", None)
        try:
            want = lambda occasion, profile="main": mod.wanted("land-holder", profile, occasion)
            assert not want("y1"), "collecting must start off"
            mod.main(["on"])
            assert want("y1") and not want("y1", "test")
            mod.DIR.mkdir()
            for year in range(mod.LIMIT):
                mod.path("land-holder", f"y{year}").write_bytes(b"x")
                assert not want(f"y{year}"), "one copy per occasion"
            assert not want("y99"), "no more than LIMIT of a kind"
            os.environ["DF_FIXTURES"] = "0"
            assert not mod.wanted("liaison-meeting", "main", "y1")
            del os.environ["DF_FIXTURES"]
            mod.main(["off"])
            assert not mod.enabled()
        finally:
            if old is not None:
                os.environ["DF_FIXTURES"] = old
    assert "liaison-meeting" in run("df-fixtures")
    run("df-fixtures", "sideways", rc=2)


TESTS = [df_fixtures, liaison_window_is_read_at_any_size, df_build, df_fetch, df_up, df_open, dfctl, dflog, df_status, df_url, df_logs, df_screen, df_ocr, df_wait,
         df_click_label, df_click, df_key, df_type, turn_script, df_save, df_down,
         crash_logs_are_kept, df_restore]   # these two need the game stopped


def main() -> int:
    testlog.begin("test_bin", sys.argv[1:])
    if running("df-test"):
        run("df-down", "--profile", "test")
    failed, reasons = [], {}
    commands = {p.name for p in BIN.iterdir() if p.is_file() and p.name != "df-common.sh"}
    untested = commands - {t.__name__.replace("_", "-") for t in TESTS}
    if untested:
        failed.append("coverage")
        reasons["coverage"] = f"bin commands without a test: {sorted(untested)}"
        print(f"FAIL  coverage: {reasons['coverage']}")
    try:
        for t in TESTS:
            name = t.__name__.replace("_", "-")
            testlog.result(f"=== {name}")
            began = time.monotonic()
            try:
                t()
                testlog.result(f"PASS  {name} ({time.monotonic() - began:.1f}s)")
            except Exception as e:  # noqa: BLE001
                failed.append(name)
                reasons[name] = str(e)
                testlog.failure()
                testlog.result(f"FAIL  {name} ({time.monotonic() - began:.1f}s): {e}")
    finally:
        if running("df-test"):
            run("df-down", "--profile", "test")
    print(f"\n{len(TESTS) - len([f for f in failed if f != 'coverage'])} passed, {len(failed)} failed")
    for name in failed:   # again at the end, where a shortened log still shows them
        first = (reasons[name].splitlines() or [""])[0]
        print(f"  FAIL  {name}: {first[:200]}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
