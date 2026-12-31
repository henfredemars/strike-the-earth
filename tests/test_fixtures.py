#!/usr/bin/env python3
"""The harness on saved forts whose situation cannot be staged in the test world.

The saves are too large for git and depend on what has happened in play, so they
are collected into test-fixture-saves/ while playing (bin/df-fixtures on). A fixture
not collected yet is reported as skipped.

usage: python3 tests/test_fixtures.py [-q] [NAME ...]

Each runs from a throwaway save folder; test-saves/ is not touched. Every command
is printed as it happens and kept in logs/tests/; -q prints only the results.
"""
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import time
import re

import gametime
import testlog

ROOT = pathlib.Path(__file__).resolve().parent.parent

def sh(*cmd):
    began = time.monotonic()
    p = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True)
    testlog.step(" ".join(cmd), p.returncode, p.stdout + p.stderr, began)
    p.check_returncode()


def call(op, args=None, expect_ok=True):
    began = time.monotonic()
    r = subprocess.run([str(ROOT / "bin" / "dfctl"), "--profile", "test", op, json.dumps(args or {})],
                       capture_output=True, text=True)
    testlog.step(f"dfctl {op} {json.dumps(args or {})}", r.returncode, r.stdout + r.stderr, began)
    out = json.loads(r.stdout)
    assert out.get("ok") is expect_ok, (op, args, out)
    return out.get("data") or out


def liaison_meeting():
    assert call("diplomacy.status")["waiting"], "the saved fort has no meeting waiting"
    assert "fixture_saved" not in call("fort.attention"), "the test profile must not collect"
    met = call("diplomacy.meet_ui")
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


def land_holder():
    assert call("diplomacy.status")["waiting"], "the saved fort has no meeting waiting"
    met = call("diplomacy.meet_ui")
    assert "official land" in met["offer"] and "offer_ui" in met["next_step"], met
    call("diplomacy.finish_ui", expect_ok=False)
    call("diplomacy.candidates", expect_ok=False)
    call("diplomacy.offer_ui", {"answer": "maybe"}, expect_ok=False)
    assert call("diplomacy.offer_ui", {"answer": "accept"})["choosing_land_holder"]
    rows = call("diplomacy.candidates", {"limit": 500})["candidates"]
    assert len(rows) > 15 and all("likes_items" in r for r in rows), rows[:2]
    call("diplomacy.elevate_ui", {"unit_id": 999999}, expect_ok=False)
    soldier = next((r for r in rows if r.get("in_squad")), None)
    if soldier:
        call("diplomacy.elevate_ui", {"unit_id": soldier["unit_id"]}, expect_ok=False)
    # far down the list, so that it has to be scrolled to
    chosen = max((r for r in rows if not r.get("in_squad")), key=lambda r: r["index"])
    done = call("diplomacy.elevate_ui", {"unit_id": chosen["unit_id"]})
    assert done["elevated"] == chosen["name"] and done["categories"], done
    call("diplomacy.finish_ui")
    baron = lambda: [a for a in call("nobles.list")["assignments"] if a.get("land_holder")]
    pass_days(300, baron)   # the title is announced some weeks later
    held = baron()
    assert held and held[0]["position"] == "BARON" and held[0]["unit_id"] == chosen["unit_id"], held
    squads = call("military.squads")["squads"]
    if squads:
        refused = call("military.assign", {"unit_id": chosen["unit_id"], "squad_id": squads[0]["id"]}, expect_ok=False)
        assert "noble" in str(refused), refused


def guildhall_asked():
    rows = call("petitions.list")["petitions"] or []
    pid = next(p["id"] for p in rows if p["wants"] == "GUILDHALL")
    call("petitions.answer_ui", {"id": pid, "answer": "approve"})
    assert pid in {p["id"] for p in call("petitions.list")["promised"]}


def guildhall_uncounted():
    rows = call("petitions.list")["promised"] or []
    row = next(p for p in rows if p["wants"] == "GUILDHALL")
    assert str((row.get("missing") or [""])[0]).startswith("nothing seen"), row


def unburied_dead():
    dead = call("memorial.list")["unhonoured"]
    assert dead and all(d.get("ghost") for d in dead), dead
    order = call("memorial.engrave", {"unit_id": dead[0]["unit_id"]})
    assert order["order_id"] is not None, order
    call("memorial.engrave", {"unit_id": 999999}, expect_ok=False)
    # the saved fort buried nobody because one large tomb covers every coffin
    zones = call("zone.list")["zones"]
    tombs = [z for z in zones if z["type"] == "Tomb"]
    big = max(tombs, key=lambda z: z["width"] * z["height"])
    at = dict(big["pos"], type="Tomb", width=1, height=1)
    refused = call("zone.create", at, expect_ok=False)
    assert "overlaps" in str(refused), refused
    call("zone.remove", {"id": big["id"]})
    if not pass_days(30, lambda: not call("memorial.list")["unhonoured"]):
        raise AssertionError(f"still unburied: {call('memorial.list')}")


def pass_days(days: int, until) -> bool:
    return gametime.play(call, until, days * 1200)


def open_crime():
    cases = call("justice.cases")["cases"]
    unsolved = [c for c in cases if c["status"] == "unsolved"]
    assert unsolved and not any("criminal" in c for c in cases), cases
    case = unsolved[-1]["case"]
    people = [u for u in call("units.list", {"limit": 500})["units"]
              if u.get("squad_id") is None and not re.search("Baby|Child", u["name"])]
    officer, suspect = people[0]["id"], people[-1]["id"]
    if not call("justice.cases").get("officer"):
        posts = [a for a in call("nobles.list")["assignments"]
                 if a["position"] in ("SHERIFF", "CAPTAIN_OF_THE_GUARD")]
        call("nobles.assign", {"position": posts[0]["position"], "unit_id": officer})
    had = call("justice.reports")["count"]
    call("justice.interrogate", {"case": 999999, "unit_id": suspect}, expect_ok=False)
    call("justice.interrogate", {"case": case, "unit_id": 999999}, expect_ok=False)
    call("justice.interrogate", {"case": case, "unit_id": suspect})
    call("justice.interrogate", {"case": case, "unit_id": suspect}, expect_ok=False)
    assert pass_days(30, lambda: call("justice.reports")["count"] > had), call("justice.cases")
    assert call("justice.reports")["reports"][0]["text"]
    done = call("justice.convict_ui", {"case": case, "unit_id": suspect})
    assert done["status"] == "closed" and done["accused"], done
    call("justice.convict_ui", {"case": case, "unit_id": suspect}, expect_ok=False)


CHECKS = {"liaison-meeting": liaison_meeting, "land-holder": land_holder, "unburied-dead": unburied_dead,
          "open-crime": open_crime,
          "guildhall-asked": guildhall_asked, "guildhall-uncounted": guildhall_uncounted}


def stop() -> None:
    subprocess.run(["podman", "stop", "-t", "5", "df-test"], capture_output=True)


def run_on(archive: pathlib.Path, check) -> None:
    """Load a saved real fort into the test profile and check it."""
    with tempfile.TemporaryDirectory(prefix="df-fixture-") as work:
        sh("tar", "-C", work, "-xzf", str(archive))
        stop()
        os.environ["DF_SAVE_DIR"] = str(pathlib.Path(work) / "saves")
        try:
            sh("bin/df-up", "--test")
            sh("bin/df-open", "--test")
            check()
        finally:
            stop()
            del os.environ["DF_SAVE_DIR"]


def main(argv: list) -> int:
    names = testlog.begin("test_fixtures", argv)
    unknown = set(names) - set(CHECKS)
    if unknown:
        print(f"unknown fixture: {', '.join(sorted(unknown))} (known: {', '.join(CHECKS)})")
        return 2
    failed = 0
    for name in names or CHECKS:
        archives = sorted((ROOT / "test-fixture-saves").glob(f"{name}--*.tar.gz"))
        if not archives:
            testlog.result(f"SKIP  {name}: not collected yet")
        for archive in archives:
            try:
                testlog.result(f"=== {archive.name}")
                run_on(archive, CHECKS[name])
                testlog.result(f"PASS  {archive.name}")
            except Exception as exc:  # noqa: BLE001
                failed += 1
                testlog.failure()
                testlog.result(f"FAIL  {archive.name}: {exc!r}")
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
