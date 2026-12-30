#!/usr/bin/env python3
"""Create a fresh fort via label-driven UI fallback.

Requires `bin/df-up --test` to be running at the title screen with an empty
test-saves directory (or a world ready to create). Only drives the `test`
profile/container unless given --main, which makes the real fort in saves/
(requires `bin/df-up` instead).

A test fort is only generated once: afterwards this loads the copy kept in
test-fixture-saves/test-start.tar.gz, replacing what is in test-saves/. --new
makes another world and keeps that one instead.

To choose the site yourself: run with --choose-site, which makes the world and
stops at the embark map; pick a site and click Embark there (see
skills/df-self-improvement/reference/embark.md), then run with --finish.
"""
from __future__ import annotations

import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = pathlib.Path(__file__).resolve().parent.parent
DFCTL = str(ROOT / "bin" / "dfctl")
PROFILE = "main" if "--main" in sys.argv[1:] else "test"
os.environ["DF_PROFILE"] = PROFILE


def run(args, timeout=90):
    proc = subprocess.run(args, capture_output=True, text=True, timeout=timeout)
    return proc.returncode, proc.stdout, proc.stderr


def wait_label(*labels, timeout=600):
    cmd = [str(ROOT / "bin" / "df-wait"), "--profile", PROFILE, "--timeout", str(timeout), *labels]
    rc, out, err = run(cmd, timeout=timeout + 5)
    if rc != 0:
        print(out, err, file=sys.stderr)
        raise SystemExit(f"timed out waiting for label: {labels}")
    print(f"  seen: {out.strip()[:140]}")
    return out


def click_label(label, timeout=600, last=False):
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


def drawn():
    """Wait for the game to draw what the last input did."""
    rc, out, err = run([DFCTL, "--profile", PROFILE, "--no-log", "--wait", "ui.frame"], timeout=600)
    if rc != 0:
        raise SystemExit(f"the game stopped drawing: {out}{err}")


def status():
    rc, out, _ = run([DFCTL, "--profile", PROFILE, "--no-log", "--timeout", "5", "core.status"])
    if rc != 0:
        return {}
    try:
        resp = json.loads(out)
    except json.JSONDecodeError:
        return {}
    return resp.get("data", {}) if resp.get("ok") else {}


def screen_text():
    rc, out, _ = run([DFCTL, "--profile", PROFILE, "--no-log", "--timeout", "8", "ui.text"])
    return json.loads(out)["data"]["text"] if rc == 0 else ""


def site_panel():
    rc, out, _ = run([DFCTL, "--profile", PROFILE, "--no-log", "--timeout", "8", "embark.info"])
    return json.loads(out)["data"]["site"] if rc == 0 else []


def suitable(site):
    """Open, farmable ground: the tests need clear floor for rooms and crops."""
    biome = next((site[i - 1] for i, line in enumerate(site) if line.startswith("Temperature:") and i), "")
    text = "\n".join(site)
    return (any(k in biome for k in ("Grassland", "Savanna", "Shrubland"))
            and ("Surroundings: Calm" in text or "Surroundings: Wilderness" in text)
            and "deep soil" in text.lower()
            and not any(k in text for k in ("Heavy aquifer", "River:", "Brook:", "Nearest site: Here")))


def zoom_out():
    for _ in range(3):
        if "Click the map to zoom in" in screen_text():
            return
        run([DFCTL, "--profile", PROFILE, "--timeout", "8", "ui.click", "x=60", "y=28", "button=right"])
        drawn()
    raise SystemExit("could not zoom back out on the embark map")


def find_site():
    """Look over the map for a suitable site; returns the spot clicked for it."""
    for wy in (28, 14, 42):
        for wx in (60, 35, 85, 20, 100):
            zoom_out()
            click_grid(wx, wy)   # zoom into this region
            for y in (28, 14, 42):
                for x in (55, 30, 80):
                    click_grid(x, y)
                    drawn()
                    if suitable(site_panel()):
                        print(f"  chosen: {' | '.join(site_panel())}")
                        return x, y
    raise SystemExit("no open, farmable site found; run with --choose-site, or make another world")


START = ROOT / "test-fixture-saves" / "test-start.tar.gz"


def restore_start() -> int:
    """Load the kept starting fort rather than generate another world."""
    print(f"loading the kept starting world, {START.relative_to(ROOT)} (--new makes another)")
    saves = ROOT / "test-saves"
    with tempfile.TemporaryDirectory(dir=ROOT / "test-fixture-saves") as work:
        rc, out, err = run(["tar", "-C", work, "-xzf", str(START)], timeout=300)
        if rc != 0:
            raise SystemExit(f"cannot unpack {START}: {err.strip()}")
        # the game reads its save folder when it starts, so restart it around the swap
        run([str(ROOT / "bin" / "df-down"), "--profile", "test"], timeout=300)
        shutil.rmtree(saves, ignore_errors=True)
        (pathlib.Path(work) / "test-saves").rename(saves)
    for cmd in (["df-up", "--test"], ["df-open", "--test"]):
        rc, out, err = run([str(ROOT / "bin" / cmd[0]), *cmd[1:]], timeout=600)
        if rc != 0:
            raise SystemExit(f"{cmd[0]} failed: {out}{err}")
    print(out.strip())
    return 0


def keep_start() -> None:
    """Keep the first test fort as embarked, so a used one can be reset to it."""
    if PROFILE != "test" or os.environ.get("DF_SAVE_DIR") or (START.exists() and "--new" not in sys.argv):
        return
    if len(list((ROOT / "test-saves").glob("region*"))) != 1:
        print("not keeping a starting world: test-saves holds more than this one")
        return
    rc, out, err = run([str(ROOT / "bin" / "df-save")], timeout=300)
    made = re.search(r"(/\S+\.tar\.gz)", out)
    if rc != 0 or not made:
        print(f"warning: could not keep the starting world: {err.strip()}", file=sys.stderr)
        return
    START.parent.mkdir(exist_ok=True)
    pathlib.Path(made.group(1)).rename(START)
    print(f"kept the starting world: {START.relative_to(ROOT)}")


def main() -> int:
    if "--finish" in sys.argv[1:]:
        return finish()
    st = status()
    if st.get("map_loaded"):
        print("a map is already loaded in this profile; refusing to overwrite it")
        return 1
    fresh = {"--new", "--choose-site"} & set(sys.argv)
    if PROFILE == "test" and START.exists() and not fresh and not os.environ.get("DF_SAVE_DIR"):
        return restore_start()
    if st.get("screen") != "<type: viewscreen_titlest>":
        print(f"expected title screen, got {st.get('screen')}; resolve in noVNC first")
        return 1

    print("1. create world")
    click_label("Create new world")
    wait_label("Welcome to Dwarf Fortress")
    click_label("Okay")
    click_label("Create world")
    wait_label("Play now")
    click_label("Play now")
    wait_label("Fortress")
    click_label("Fortress")
    wait_label("Skip tutorial")
    click_label("Skip tutorial")
    wait_label("Okay")
    click_label("Okay")
    wait_label("Find embark location")

    if "--choose-site" in sys.argv[1:]:
        print("at the embark map: choose a site and click Embark, then run again with --finish "
              "(see skills/df-self-improvement/reference/embark.md)")
        return 0

    print("2. choose embark site")
    x, y = find_site()
    click_label("Embark", last=True)
    wait_label("Click on the map to embark!")
    click_grid(x, y)
    drawn()
    # The first click may only place the 4x4 rectangle.
    if "Click on the map to embark!" in screen_text():
        click_grid(x, y)
    # A "Confirm" box appears only for sites with warnings; safe sites skip it.
    if wait_label("Confirm", "Play now").startswith("found 'Confirm'"):
        click_label("Confirm", last=True)

    return finish()


def finish() -> int:
    """From "Play now" after clicking Embark to a saved, paused fort."""
    print("3. embark")
    wait_label("Play now")
    click_label("Play now", last=True)
    wait_label("Okay")
    click_label("Okay", last=True)

    # Wait until the embark arrival dialog is gone and the map is loaded.
    deadline = time.monotonic() + 600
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
    save_dir = pathlib.Path((PROFILE == "test" and os.environ.get("DF_SAVE_DIR"))
                            or ROOT / ("saves" if PROFILE == "main" else "test-saves"))
    deadline = time.monotonic() + 600
    while time.monotonic() < deadline:
        newer = [p for p in save_dir.rglob("world.sav") if p.stat().st_mtime >= before - 1]
        if newer and status().get("paused") is True:
            print(f"saved: {newer[0]}")
            keep_start()
            return 0
        time.sleep(0.75)
    print("warning: save file/auto-pause not confirmed within timeout", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())
