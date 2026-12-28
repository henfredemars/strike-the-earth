#!/usr/bin/env python3
"""Create a fresh fort via label-driven UI fallback.

Requires `bin/df-up --test` to be running at the title screen with an empty
test-saves directory (or a world ready to create). Only drives the `test`
profile/container unless given --main, which makes the real fort in saves/
(requires `bin/df-up` instead).

To choose the site yourself: run with --choose-site, which makes the world and
stops at the embark map; pick a site and click Embark there (see
skills/df-self-improvement/reference/embark.md), then run with --finish.
"""
from __future__ import annotations

import json
import pathlib
import subprocess
import sys
import time

ROOT = pathlib.Path(__file__).resolve().parent.parent
DFCTL = str(ROOT / "bin" / "dfctl")
PROFILE = "main" if "--main" in sys.argv[1:] else "test"


def run(args, timeout=90):
    proc = subprocess.run(args, capture_output=True, text=True, timeout=timeout)
    return proc.returncode, proc.stdout, proc.stderr


def wait_label(*labels, timeout=90):
    cmd = [str(ROOT / "bin" / "df-wait"), "--profile", PROFILE, "--timeout", str(timeout), *labels]
    rc, out, err = run(cmd, timeout=timeout + 5)
    if rc != 0:
        print(out, err, file=sys.stderr)
        raise SystemExit(f"timed out waiting for label: {labels}")
    print(f"  seen: {out.strip()[:140]}")
    return out


def click_label(label, timeout=60, last=False):
    cmd = [str(ROOT / "bin" / "df-click-label"), "--profile", PROFILE, "--timeout", str(timeout)]
    if last:
        cmd.append("--last")
    cmd.append(label)
    rc, out, err = run(cmd, timeout=timeout + 5)
    if rc != 0:
        print(out, err, file=sys.stderr)
        raise SystemExit(f"failed to click label: {label}")
    print(f"  {out.strip()[:160]}")


def click_grid(x, y):
    rc, out, err = run([DFCTL, "--profile", PROFILE, "--timeout", "8", "ui.click", f"x={x}", f"y={y}"])
    if rc != 0:
        print(out, err, file=sys.stderr)
        raise SystemExit(f"ui.click {x},{y} failed")
    print(f"  clicked grid ({x},{y})")


def status():
    rc, out, _ = run([DFCTL, "--profile", PROFILE, "--no-log", "--timeout", "5", "core.status"])
    if rc != 0:
        return {}
    try:
        resp = json.loads(out)
    except json.JSONDecodeError:
        return {}
    return resp.get("data", {}) if resp.get("ok") else {}


def main() -> int:
    if "--finish" in sys.argv[1:]:
        return finish()
    st = status()
    if st.get("map_loaded"):
        print("a map is already loaded in this profile; refusing to overwrite it")
        return 1
    if st.get("screen") != "<type: viewscreen_titlest>":
        print(f"expected title screen, got {st.get('screen')}; resolve in noVNC first")
        return 1

    print("1. create world")
    click_label("Create new world")
    wait_label("Welcome to Dwarf Fortress", timeout=20)
    click_label("Okay")
    click_label("Create world")
    wait_label("Play now", timeout=150)
    click_label("Play now")
    wait_label("Fortress", timeout=90)
    click_label("Fortress")
    wait_label("Skip tutorial", timeout=90)
    click_label("Skip tutorial")
    wait_label("Okay", timeout=30)
    click_label("Okay")
    wait_label("Find embark location", timeout=30)

    if "--choose-site" in sys.argv[1:]:
        print("at the embark map: choose a site and click Embark, then run again with --finish "
              "(see skills/df-self-improvement/reference/embark.md)")
        return 0

    print("2. choose embark site")
    click_label("Find embark location")
    wait_label("Begin", timeout=20)
    click_label("Begin")
    wait_label("Searching", timeout=30)
    click_label("Stop")
    wait_label("Begin", timeout=20)
    # Close the search panel and pick the currently highlighted site.
    click_grid(75, 33)
    wait_label('Click "Embark" to place your fortress', timeout=20)
    click_label("Embark", last=True)
    wait_label("Click on the map to embark!", timeout=20)
    click_grid(60, 28)
    # A "Confirm" box appears only for sites with warnings; safe sites skip it.
    if wait_label("Confirm", "Play now", timeout=20).startswith("found 'Confirm'"):
        click_label("Confirm", last=True)

    return finish()


def finish() -> int:
    """From "Play now" after clicking Embark to a saved, paused fort."""
    print("3. embark")
    wait_label("Play now", timeout=60)
    click_label("Play now", last=True)
    wait_label("Okay", timeout=90)
    click_label("Okay", last=True)

    # Wait until the embark arrival dialog is gone and the map is loaded.
    deadline = time.monotonic() + 60
    while time.monotonic() < deadline:
        st = status()
        if st.get("map_loaded") and st.get("fortress_mode"):
            break
        time.sleep(0.5)
    else:
        raise SystemExit("map did not load")
    # Dismiss any remaining arrival popup if present.
    rc, out, _ = run([str(ROOT / "bin" / "df-wait"), "--profile", PROFILE, "--timeout", "2", "Okay"])
    if rc == 0:
        click_label("Okay", last=True, timeout=5)
    run([DFCTL, "--profile", PROFILE, "--timeout", "5", "core.pause"])
    st = status()
    print(f"loaded {PROFILE} fort: {st.get('fort')} ({st.get('world')}) paused={st.get('paused')} date={st.get('date')}")

    print("4. save the new fort")
    before = time.time()
    rc, out, err = run([DFCTL, "--profile", PROFILE, "--timeout", "10", "core.save"])
    if rc != 0:
        print(out, err, file=sys.stderr)
        return 1
    save_dir = ROOT / ("saves" if PROFILE == "main" else "test-saves")
    deadline = time.monotonic() + 40
    while time.monotonic() < deadline:
        newer = [p for p in save_dir.rglob("world.sav") if p.stat().st_mtime >= before - 1]
        if newer and status().get("paused") is True:
            print(f"saved: {newer[0]}")
            return 0
        time.sleep(0.75)
    print("warning: save file/auto-pause not confirmed within timeout", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())
