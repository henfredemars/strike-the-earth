#!/usr/bin/env python3
"""Score a finished fort: one JSON line.

    python3 tests/bench/score.py "saves/autosave 3" --model NAME --harness-commit SHA

Loads a *copy* of the save in the test container, reads it, and stops without
touching the original. No container may be running. Peak population and deaths
come from run/fort-vitals-state.json (or --state), so it must hold that run's entry.
The line is printed and appended to backups/bench/scores.jsonl.
"""
import argparse
import datetime
import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
STATE = ROOT / "test-state" / "run" / "fort-vitals-state.json"
OUT = ROOT / "backups" / "bench" / "scores.jsonl"


def sh(args, env=None, timeout=180):
    p = subprocess.run(args, cwd=ROOT, env=env, capture_output=True, text=True, timeout=timeout)
    if p.returncode:
        raise SystemExit(f"{' '.join(args)} failed:\n{p.stdout}{p.stderr}")
    return p.stdout


def read(op, env):
    return json.loads(sh([str(ROOT / "bin" / "dfctl"), "--profile", "test", "--no-log", op], env))["data"]


def score(vitals, status):
    pop, exports = vitals["population"], vitals["exports"]
    return {
        "fort": status.get("fort"),
        "date": vitals["date"],
        "population": pop["alive"],
        "peak_population": pop["peak"],
        "deaths": pop["deaths_tracked"],
        "exported_value": vitals["wealth"]["exported"],
        "trade_goods_in_stock": exports["goods_count"],
        "trade_goods_value": exports["goods_value"],
        "created_wealth": vitals["wealth"]["created"],
        "mood": vitals["happiness"]["median_category"],
    }


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("save", type=pathlib.Path, help="save folder holding world.sav")
    ap.add_argument("--model", required=True)
    ap.add_argument("--harness-commit", required=True, help="commit the run was played with")
    ap.add_argument("--state", type=pathlib.Path, help="state file saved with that run")
    args = ap.parse_args()
    if not (args.save / "world.sav").is_file():
        raise SystemExit(f"no world.sav in {args.save}")
    if "df-test" in sh(["podman", "ps", "--format", "{{.Names}}"]).split():
        raise SystemExit("the test game is running; stop it first (bin/df-down --test)")

    keep = {p: p.read_bytes() if p.exists() else None for p in (STATE,)}
    work = pathlib.Path(tempfile.mkdtemp(prefix="score-", dir=ROOT / "backups" / "bench"))
    env = dict(os.environ, DF_SAVE_DIR=str(work), DF_PROFILE="test")
    try:
        shutil.copytree(args.save, work / "autosave 1")
        if args.state:
            STATE.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(args.state, STATE)
        sh([str(ROOT / "bin" / "df-up"), "--test"], env)
        sh([str(ROOT / "bin" / "df-open"), "--test"], env)
        status = read("core.status", env)
        line = score(read("fort.vitals", env), status)
    finally:
        # podman stop, not df-down: df-down saves, and there is nothing to keep
        subprocess.run(["podman", "stop", "-t", "10", "df-test"], capture_output=True)
        subprocess.run(["podman", "rm", "-f", "df-test"], capture_output=True)
        for path, data in keep.items():
            if data is None:
                path.unlink(missing_ok=True)
            else:
                path.write_bytes(data)
        shutil.rmtree(work, ignore_errors=True)

    line = {"scored": datetime.date.today().isoformat(), "model": args.model,
            "harness_commit": args.harness_commit, **line}
    text = json.dumps(line)
    with OUT.open("a") as f:
        f.write(text + "\n")
    print(text)


if __name__ == "__main__":
    sys.exit(main())
