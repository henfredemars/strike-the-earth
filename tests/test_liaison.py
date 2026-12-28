#!/usr/bin/env python3
"""The liaison's meeting, on a saved fort where one is waiting to be opened.

A meeting cannot be staged in the test world, and the save is too large for git,
so it lives in backups/liaison-popup-save (a copy of a test-saves directory taken
while the DIPLOMACY box was showing). Without it this test is skipped.

The test profile's saves are moved aside while it runs, then put back.
"""
import json
import pathlib
import shutil
import subprocess

ROOT = pathlib.Path(__file__).resolve().parent.parent
FIXTURE = ROOT / "backups" / "liaison-popup-save"
SAVES, ASIDE = ROOT / "test-saves", ROOT / "backups" / "test-saves-aside"


def sh(*cmd):
    subprocess.run(cmd, cwd=ROOT, capture_output=True, check=True)


def call(op, args=None, expect_ok=True):
    r = subprocess.run([str(ROOT / "bin" / "dfctl"), "--profile", "test", op, json.dumps(args or {})],
                       capture_output=True, text=True)
    out = json.loads(r.stdout)
    assert out.get("ok") is expect_ok, (op, args, out)
    return out.get("data") or out


def check():
    assert call("diplomacy.status")["waiting"], "the saved fort has no meeting waiting"
    seen = ROOT / call("fort.attention")["snapshot"]   # kept even if opened by hand
    assert seen.stat().st_size > 1_000_000
    assert "snapshot" not in call("fort.attention"), "one copy per meeting"
    seen.unlink()
    met = call("diplomacy.meet_ui")
    snapshot = ROOT / met["snapshot"]
    assert snapshot.stat().st_size > 1_000_000, met
    snapshot.unlink()   # a copy of the fixture, not worth keeping
    assert any("liaison" in page for page in met["said"]), met["said"]
    fuel = call("diplomacy.items", {"category": "Fuel"})["items"]
    wood = call("diplomacy.items", {"category": "Wood"})["items"]
    assert set(wood) < set(fuel), fuel
    assert set(fuel) - set(wood) <= {"Coal", "Charcoal", "Coke", "Lignite", "Bituminous Coal"}, fuel
    assert call("diplomacy.request", {"category": "Fuel"})["items"] == len(fuel)
    listed = [r["category"] for r in call("diplomacy.status")["requested"]]
    assert listed == ["Fuel", "Wood"], listed
    call("diplomacy.request", {"category": "Fuel", "priority": 0})
    print("fuel beyond wood:", sorted(set(fuel) - set(wood)))
    arms = call("diplomacy.items", {"category": "Weapons"})["items"]
    print("weapons:", arms)
    # our own civilization's arms only: nothing dwarves cannot make and train with
    assert arms and not {"Whips", "Scourges", "Morningstars", "Pikes", "Bows", "Blowguns"} & set(arms), arms
    armor = call("diplomacy.items", {"category": "Armor"})["items"]
    garments = call("diplomacy.items", {"category": "Clothing"})["items"]
    print("armor:", armor, "\nclothing:", garments)
    assert "Breastplates" in armor and "Breastplates" not in garments and "Socks" in garments, (armor, garments)
    cloth = call("diplomacy.items", {"category": "Cloth"})["total"]
    assert call("diplomacy.request", {"category": "cloth"})["items"] == cloth > 3
    logs = call("diplomacy.request", {"category": "Wood", "priority": 2})["items"]
    assert logs == call("diplomacy.items", {"category": "Wood"})["total"] > 1
    call("diplomacy.request", {"category": "Leather"})
    call("diplomacy.request", {"category": "Leather", "priority": 0})
    call("diplomacy.request", {"category": "ClothSilk"}, expect_ok=False)   # part of Cloth
    for name in ("Food", "Bars", "Clothing", "Armor", "Weapons"):
        call("diplomacy.request", {"category": name})
        call("diplomacy.request", {"category": name, "priority": 0})
    call("diplomacy.request", {"category": "Food", "priority": 9}, expect_ok=False)
    status = call("diplomacy.status")
    wanted = {r["category"]: (r["priority"], r["items"]) for r in status["requested"]}
    assert wanted == {"Cloth": (4, cloth), "Wood": (2, logs)}, wanted
    # every category's names match the screen's row counts
    for category in status["categories"]:
        call("diplomacy.items", {"category": category})
    said = " ".join(call("diplomacy.finish_ui")["said"])
    # the game's own summary of the agreement names what was asked for
    assert "requested, priced at" in said, said
    assert not call("diplomacy.status")["screen_open"]


def main() -> int:
    if not FIXTURE.is_dir():
        print(f"SKIP: no saved meeting at {FIXTURE}")
        return 0
    assert not ASIDE.exists(), f"{ASIDE} is left from an earlier run: restore it to {SAVES} first"
    subprocess.run(["podman", "stop", "-t", "5", "df-test"], capture_output=True)
    if SAVES.exists():
        SAVES.rename(ASIDE)
    try:
        shutil.copytree(FIXTURE, SAVES)
        sh("bin/df-up", "--test")
        sh("bin/df-open", "--test")
        check()
        print("PASS: liaison meeting")
    finally:
        subprocess.run(["podman", "stop", "-t", "5", "df-test"], capture_output=True)
        shutil.rmtree(SAVES, ignore_errors=True)
        if ASIDE.exists():
            ASIDE.rename(SAVES)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
