#!/usr/bin/env python3
"""Integration tests for dfctl against the disposable test profile.

Run after `bin/df-up --test` and with a test fortress loaded and paused.
Name groups to run only those, e.g. `python3 tests/run_tests.py supply brew`
(any part of a group name). Some groups rely on earlier ones, and only a run of
everything checks op coverage, so finish with the full suite.

It prints every call as it happens and keeps the whole replies in logs/tests/
(see testlog.py); -q prints only the results and failures.

The test world is disposable; these tests freely use player actions and may
leave harmless fixtures behind. They never target the main profile.
"""
from __future__ import annotations

import importlib.machinery
import importlib.util
import json
import re
import os
import pathlib
import signal
import subprocess
import sys
import time
import uuid

import gametime
import testlog

ROOT = pathlib.Path(__file__).resolve().parent.parent
DFCTL = str(ROOT / "bin" / "dfctl")
PROFILE = "test"
# Timestream's target while testing; real forts run at 200. The machine may not
# reach it, but whatever it gains shortens every wait on the game.
TEST_FPS = 300

passed = 0
failed = 0
failures: list[str] = []
succeeded: set[str] = set()  # ops with at least one successful call (coverage guard)


def load_dfctl():
    loader = importlib.machinery.SourceFileLoader("dfctl", DFCTL)
    module = importlib.util.module_from_spec(importlib.util.spec_from_loader("dfctl", loader))
    loader.exec_module(module)
    return module


# In this process, so every call shares one session to the container: a process
# and a `podman exec` per call took most of the run. test_bin.py covers the
# command line itself.
dfctl = load_dfctl()


def cli(cmd: list, check: bool = False, **_) -> subprocess.CompletedProcess:
    """subprocess.run() for a dfctl command line, without the subprocess."""
    began = time.monotonic()
    try:
        response, rc, _brief = dfctl.invoke([str(a) for a in cmd[1:]])
        out = dfctl.render(response)
    except (Exception, SystemExit) as e:  # noqa: BLE001
        rc, out = 1, f"{type(e).__name__}: {e}"
    asked = [str(a) for a in cmd[1:]]
    for flag in ("--profile", "--timeout"):
        if flag in asked:
            del asked[asked.index(flag):asked.index(flag) + 2]
    testlog.step("dfctl " + " ".join(asked), rc, out, began)
    if check and rc:
        raise AssertionError(f"dfctl {cmd[1:]} failed (rc={rc}): {out[-500:]}")
    return subprocess.CompletedProcess(cmd, rc, out, "")


def call(op: str, args: dict | None = None, expect_ok: bool = True, timeout: float = 40):
    cmd = [DFCTL, "--profile", PROFILE, "--timeout", str(timeout), op]
    if args:
        cmd.append(json.dumps(args))
    proc = cli(cmd)
    try:
        resp = json.loads(proc.stdout)
    except Exception:
        resp = {"ok": False, "error": f"bad reply rc={proc.returncode}: {proc.stdout[-500:]}"}
    if expect_ok and not resp.get("ok"):
        raise AssertionError(f"{op} failed: {resp.get('error')}\n{resp.get('trace','')[:800]}")
    if not expect_ok and resp.get("ok"):
        raise AssertionError(f"{op} unexpectedly succeeded: {resp.get('data')}")
    if resp.get("ok"):
        succeeded.add(op)
    return resp


def check(name: str, fn):
    global passed, failed
    testlog.result(f"=== {name}")
    began = time.monotonic()
    try:
        fn()
        passed += 1
        testlog.result(f"PASS  {name} ({time.monotonic() - began:.1f}s)")
    except Exception as e:  # noqa: BLE001
        failed += 1
        failures.append(f"{name}: {e}")
        testlog.failure()
        testlog.result(f"FAIL  {name} ({time.monotonic() - began:.1f}s): {e}")


def test_core_status():
    r = call("core.status")["data"]
    assert r["world_loaded"] and r["map_loaded"] and r["fortress_mode"], r
    assert r["fort"], "no fort loaded"
    assert r["paused"] is True, f"test fort must start paused, got {r['paused']}"
    call("core.pause")
    assert call("core.status")["data"]["paused"] is True


def test_catalog():
    ops = {o["name"] for o in call("core.catalog")["data"]["operations"]}
    required = {
        "core.status", "core.pulse", "world.tile", "world.scan", "units.list",
        "units.set_labor", "units.labor_snapshot", "units.restore_labors", "units.work_details",
        "designate.rect", "designate.list", "stockpile.create",
        "zone.create", "build.workshop", "build.farm_plot", "build.furniture",
        "build.construction", "jobs.list", "jobs.cancel", "workorder.add",
        "items.list", "items.set_flag", "military.squads", "military.assign",
        "burrow.create", "burrow.remove", "ui.click", "ui.text", "test.create_item",
        "core.announcements", "stockpile.contents",
        "nobles.list", "nobles.assign", "nobles.vacate", "nobles.manager_status",
        "workshop.list_jobs", "workshop.add_job", "workshop.preflight", "jobs.detail",
        "world.reachable", "world.find_spot", "world.map", "build.farm_set_crop",
        "stockpile.set_categories", "designate.trees", "designate.gather",
        "ui.reveal", "build.lock_door", "core.clear_announcements",
        "units.profile", "burrow.civalert", "build.rename", "build.bridge",
        "build.trap", "build.pull_lever", "build.link_lever", "fort.lockdown", "fort.readiness",
        "build.trade_depot", "world.aquifer", "fort.vitals",
        "fort.status",
        "military.assign_barracks", "military.set_routine",
    }
    missing = required - ops
    assert not missing, f"missing operations: {sorted(missing)}"
    retired = {"core.batch", "core.screen", "core.unpause", "world.info", "world.overview",
               "designate.room", "ui.click_px", "items.bulk_set_flag", "workorder.clear",
               "units.labors", "military.rename_squad", "test.teleport", "build.furnace"}
    assert not retired & ops, f"retired operations are back: {sorted(retired & ops)}"
    # Test-only ops are present because this is the test profile.
    assert "test.command" in ops


def test_bookkeeper():
    call("test.set_bookkeeper", {"precision": 0})
    rough = call("items.stocks")["data"]
    supplies = call("fort.vitals")["data"]["supplies"]
    call("test.set_bookkeeper", {"precision": 100000})
    exact = call("items.stocks")["data"]
    assert rough["approximate"] and supplies["approximate"] and not exact.get("approximate"), (rough, exact)
    assert rough["total_items"] % 10 == 0 and abs(rough["total_items"] - exact["total_items"]) * 10 <= exact["total_items"] + 50
    assert all(v % 10 == 0 for v in supplies.values() if type(v) is int and v != supplies["trader_items_excluded"]), supplies


def test_world():
    info = call("core.status")["data"]
    assert info["world"] and info["map_size"], info
    scan = call("world.scan", {"x": 20, "y": 20, "z": ov_z(), "radius": 5})["data"]
    assert scan["scanned"] == 121 and scan["counts"], scan
    # soil counts whatever its shape: the surface is soil floor and grass
    # every sample: on a hilly site the first ones are all walls
    soil = call("world.scan", {"x": 96, "y": 96, "z": ov_z(), "radius": 40, "find": "soil",
                               "sample_limit": 100000})["data"]
    assert soil["counts"].get("soil") and soil["samples"]["soil"], soil["counts"]
    assert any(s["shape"] == "FLOOR" for s in soil["samples"]["soil"]), soil["samples"]
    t = call("world.tile", call("units.list", {"limit": 1})["data"]["units"][0]["position"])["data"]
    buried = call("world.tile", {"x": 2, "y": 2, "z": 5})["data"]
    assert buried["hidden"] and "material" not in buried and "type" not in buried, buried
    assert t["shape"] and t["type"], t
    u0 = call("units.list", {"limit": 1})["data"]["units"][0]
    up = u0["position"]
    r = call("world.reachable", up)["data"]
    assert r["reachable"] is True, r
    fs = call("world.find_spot", {"x": up["x"], "y": up["y"], "z": up["z"], "radius": 6,
                                  "width": 2, "height": 2})["data"]
    assert "found" in fs and "scanned" in fs, fs
    if fs.get("found"):
        assert fs.get("reachability_checked") is True and fs.get("reachable") is True, fs
        assert call("world.reachable", {"x": fs["x"], "y": fs["y"], "z": fs["z"]})["data"]["reachable"] is True, fs
    m = call("world.map", {"x": up["x"], "y": up["y"], "z": up["z"], "radius": 4})["data"]
    header, grid = m["rows"][:3], [r["row"] for r in m["rows"][3:]]
    columns = [int("".join(digits)) for digits in zip(*(r["row"] for r in header))]
    assert columns == list(range(m["x1"], m["x2"] + 1)), m   # the labels give the whole x
    assert len(grid) == m["rows"][-1]["y"] - m["rows"][3]["y"] + 1, m
    assert all(len(r) == m["x2"] - m["x1"] + 1 for r in grid), m
    assert set("".join(grid)) == set(m["legend"]) and "@" in m["legend"], m
    big = call("world.map", {"x1": 0, "y1": 0, "z1": up["z"], "x2": 120, "y2": 5, "z2": up["z"]},
               expect_ok=False)
    assert "too large" in (big.get("error") or ""), big
    aq = call("world.aquifer", {"action": "list", "x1": 10, "y1": 10, "z1": ov_z(),
                                 "x2": 20, "y2": 20, "z2": ov_z()})["data"]
    assert "aquifer_tiles_before" in aq and aq["dry_run"] is False, aq
    every = call("world.aquifer", {"action": "list", "all": True})["data"]
    assert every["aquifer_tiles_before"] == sum(v["tiles"] for v in every["levels"] or []), every
    bad_aq = call("world.aquifer", {"action": "bogus"}, expect_ok=False)
    # a stair column starting under somebody's feet is reachable however deep it goes
    at = call("units.list", {"limit": 1})["data"]["units"][0]["position"]
    col = call("designate.rect", {"mode": "updownstair", "x1": at["x"], "y1": at["y"], "z1": at["z"] - 3,
                                  "x2": at["x"], "y2": at["y"], "z2": at["z"] - 1, "dry_run": True})["data"]
    assert col.get("area_reachable") is not False, col
    assert "action" in (bad_aq.get("error") or ""), bad_aq
    rev = call("ui.reveal", {"x": 20, "y": 20, "z": ov_z(), "center": True})["data"]
    assert rev["view"]["z"] == ov_z(), rev
    assert call("core.status")["data"]["map_view"]["z"] == ov_z(), rev


_SURFACE_Z = None


def ov_z():
    global _SURFACE_Z
    if _SURFACE_Z is None:
        us = call("units.list", {"limit": 1})["data"]["units"]
        assert us and us[0]["position"], "no citizen position"
        _SURFACE_Z = us[0]["position"]["z"]
    return _SURFACE_Z


def labors(uid: int) -> set[str]:
    return set(call("units.detail", {"id": uid})["data"]["labors"])


def test_units():
    units = call("units.list", {"limit": 3})["data"]["units"]
    assert units and units[0]["id"], units
    uid = units[0]["id"]
    d = call("units.detail", {"id": uid})["data"]
    assert d["name"] and isinstance(d["labors"], list)
    # nothing the player cannot see is listed
    others = call("units.list", {"citizens": False, "limit": 2000})["data"]["units"]
    ids = ",".join(str(u["id"]) for u in others)
    assert others and lua_line(f"local n=0 for _,i in ipairs({{{ids}}}) do if dfhack.units.isHidden(df.unit.find(i)) "
                               "then n=n+1 end end print(n)") == "0"
    was_on = "MINE" in labors(uid)
    call("units.set_labor", {"id": uid, "labors": ["MINE"], "enabled": not was_on})
    assert ("MINE" in labors(uid)) == (not was_on), "labor toggle did not take effect"
    call("units.set_labor", {"id": uid, "labors": ["MINE"], "enabled": was_on})
    call("units.apply_preset", {"preset": "miner", "unit_ids": [uid]})
    assert "MINE" in labors(uid)
    # Replace mode must not strip BUILD_CONSTRUCTION (stalled builds/deconstructs).
    call("units.apply_preset", {"preset": "miner", "unit_ids": [uid], "replace": True})
    enabled_after = labors(uid)
    assert {"MINE", "BUILD_CONSTRUCTION"} <= enabled_after, enabled_after
    # Work-detail membership/mode edits must only affect the detail's allowed
    # labors; they must never reset the unit's labor matrix (setAutomaticProfessions
    # used to enable all unmanaged labors).
    wds = call("units.work_details")["data"]["work_details"]
    wd = next(w for w in wds if w["name"] == "Hunters")
    uid2 = next(u["id"] for u in call("units.list", {"limit": 50})["data"]["units"]
                if u["id"] not in wd["assigned_units"])
    before_l = labors(uid2)
    before_m = list(wd["assigned_units"])
    wr = call("units.assign_work_detail", {"detail": "Hunters", "unit_id": uid2, "enabled": True})["data"]
    assert wr["after"] == sorted(before_m + [uid2]), wr
    after_l = labors(uid2)
    allowed = set(wd["allowed_labors"])
    assert after_l - before_l <= allowed, (after_l - before_l, allowed)
    assert before_l - after_l == set(), (before_l - after_l)
    call("units.set_work_detail_mode", {"detail": "Hunters", "mode": "OnlySelectedDoesThis"})
    assert labors(uid2) == after_l
    call("units.assign_work_detail", {"detail": "Hunters", "unit_id": uid2, "enabled": False})
    added = sorted(after_l - before_l)
    if added:
        call("units.set_labor", {"id": uid2, "labors": added, "enabled": False})
    assert labors(uid2) == before_l
    # Bulk labor toggle (e.g. clearing a manager's labors).
    enabled_before = sorted(labors(uid))
    call("units.set_labor", {"id": uid, "all": True, "enabled": False})
    assert not labors(uid)
    if enabled_before:
        call("units.set_labor", {"id": uid, "labors": enabled_before, "enabled": True})
        assert labors(uid) == set(enabled_before)
    # Labor snapshot/restore protects against DF UI actions that reset every
    # citizen's labor matrix (e.g. Work Details tool equipping).
    snap = call("units.labor_snapshot")["data"]
    assert snap["count"] >= 1 and any(u["id"] == uid for u in snap["units"]), snap
    before_labors = labors(uid)
    probe_labor = "MINE"
    call("units.set_labor", {"id": uid, "labors": [probe_labor],
                             "enabled": probe_labor not in before_labors})
    assert labors(uid) != before_labors, "labor probe did not change the unit"
    restored = call("units.restore_labors", {"snapshot": snap})["data"]
    assert restored["restored"] == snap["count"], restored
    assert labors(uid) == before_labors, "restore_labors did not restore labors"
    bad_snap = call("units.restore_labors", {}, expect_ok=False)
    assert "snapshot" in (bad_snap.get("error") or ""), bad_snap
    # Work-detail listing exposes assignment and allowed labor metadata.
    wds2 = call("units.work_details")["data"]["work_details"]
    assert wds2 and all("allowed_labors" in w and "assigned_units" in w for w in wds2), wds2[:1]
    # "nobody does this" takes the labor away from a dwarf who has it
    fish = next(w for w in wds2 if "FISH" in w["allowed_labors"])
    call("units.set_labor", {"id": uid, "labors": ["FISH"], "enabled": True})
    try:
        r = call("units.set_work_detail_mode", {"detail": fish["name"], "mode": "NobodyDoesThis"})["data"]
        assert r["labors_disabled"] >= 1 and "FISH" not in labors(uid), r
    finally:
        call("units.set_work_detail_mode", {"detail": fish["name"], "mode": fish["mode"]})
        call("units.restore_labors", {"snapshot": snap})
    # "Only selected" takes the labor from everyone else, and from whoever leaves.
    planters = next(w for w in call("units.work_details")["data"]["work_details"] if w["name"] == "Planters")
    other = next(u["id"] for u in call("units.roster")["data"]["units"]
                 if u["id"] != uid and u["id"] not in planters["assigned_units"])
    call("units.set_labor", {"id": other, "labors": ["PLANT"], "enabled": True})
    try:
        call("units.assign_work_detail", {"detail": "Planters", "unit_id": uid})
        call("units.set_work_detail_mode", {"detail": "Planters", "mode": "OnlySelectedDoesThis"})
        assert "PLANT" in labors(uid) and "PLANT" not in labors(other)
        call("units.assign_work_detail", {"detail": "Planters", "unit_id": uid, "enabled": False})
        assert "PLANT" not in labors(uid)
    finally:
        if uid in planters["assigned_units"]:
            call("units.assign_work_detail", {"detail": "Planters", "unit_id": uid})
        call("units.set_work_detail_mode", {"detail": "Planters", "mode": planters["mode"]})
        call("units.restore_labors", {"snapshot": snap})
    prof = call("units.profile", {"id": uid})["data"]
    assert len(prof.get("traits", {})) > 10 and prof.get("needs") is not None, prof
    assert prof.get("physical_attributes") and prof.get("mental_attributes"), prof
    assert not call("units.detail", {"id": 9999999}, expect_ok=False)["ok"]


def stock_materials():
    """Logs, stone and mechanisms to build with: placement is refused without them."""
    for item, material, count in (("WOOD", "PLANT:OAK:WOOD", 10), ("BOULDER", "INORGANIC:GRANITE", 6),
                                  ("TRAPPARTS", "INORGANIC:GRANITE", 3)):
        call("test.create_item", {"item": item, "material": material, "count": count})


def find_spot(w, h):
    info = call("core.status")["data"]["map_size"]
    z = ov_z()
    res = call("world.find_spot", {"x1": 3, "y1": 3, "z1": z,
                                   "x2": info["x"] - 4, "y2": info["y"] - 4, "z2": z,
                                   "width": w, "height": h, "check_reachability": True})["data"]
    if not res.get("found"):
        raise AssertionError(f"no free {w}x{h} floor spot found: {res}")
    return res["x"], res["y"]


def heal_citizens():
    """Test-only: real injuries from the squad test would upset later tests."""
    for u in call("units.list", {"limit": 2000})["data"]["units"]:
        call("test.command", {"command": "full-heal", "args": ["-unit", u["id"]]})


def find_diggable_wall(info):
    """A wall the designator accepts, at or below the citizens' level (flat
    embarks have none on the surface). Halves the area to avoid probing tile by tile."""
    def count(x1, y1, x2, y2, z):
        return call("designate.rect", {"mode": "mine", "x1": x1, "y1": y1, "z1": z,
                                       "x2": x2, "y2": y2, "z2": z, "dry_run": True})["data"]["changed"]

    def search(x1, y1, x2, y2, z):
        # Reachability is judged over the whole rectangle, so a count can
        # promise walls that neither half delivers: try both, and back out.
        if not count(x1, y1, x2, y2, z):
            return None
        if x1 == x2 and y1 == y2:
            return x1, y1, z
        if x2 - x1 >= y2 - y1:
            mid = (x1 + x2) // 2
            halves = (x1, y1, mid, y2), (mid + 1, y1, x2, y2)
        else:
            mid = (y1 + y2) // 2
            halves = (x1, y1, x2, mid), (x1, mid + 1, x2, y2)
        return search(*halves[0], z) or search(*halves[1], z)

    step = 64  # designate.rect is limited to 5000 tiles per call
    for z in range(ov_z(), max(ov_z() - 12, -1), -1):
        for bx in range(2, info["x"] - 2, step):
            for by in range(2, info["y"] - 2, step):
                found = search(bx, by, min(bx + step - 1, info["x"] - 3), min(by + step - 1, info["y"] - 3), z)
                if found:
                    return found
    raise AssertionError("no reachable wall tile found for designation test")


def test_designations():
    info = call("core.status")["data"]["map_size"]
    x, y, z = find_diggable_wall(info)
    rect = {"mode": "mine", "x1": x, "y1": y, "z1": z, "x2": x, "y2": y, "z2": z}
    dry = call("designate.rect", {**rect, "dry_run": True})["data"]
    assert dry["dry_run"] and dry["changed"] == 1 and dry.get("reachability_checked"), dry
    assert call("world.tile", {"x": x, "y": y, "z": z})["data"]["dig"] == "No", "dry run changed the tile"
    res = call("designate.rect", rect)["data"]
    assert res["changed"] == 1, res
    assert res.get("priority") == 3 and res.get("preflight"), res
    assert "miners_with_mine_labor" in res["preflight"] and "pickaxes" in res["preflight"], res["preflight"]
    assert res.get("revealed") is True, res
    t_after = call("world.tile", {"x": x, "y": y, "z": z})["data"]
    assert t_after["dig"] == "Default" and t_after.get("block_designated") is True, t_after
    assert t_after.get("dig_priority") == 3, t_after
    badp = call("designate.rect", {**rect, "priority": 8, "dry_run": True}, expect_ok=False)
    assert "priority" in (badp.get("error") or ""), badp
    listed = call("designate.list", {"x1": x, "y1": y, "z1": z, "x2": x, "y2": y, "z2": z})["data"]
    assert listed["counts"].get("dig") == 1, listed
    call("ui.reveal", {"x": 0, "y": 0, "z": z, "center": True})
    view_before = call("core.status")["data"]["map_view"]
    cleared = call("designate.rect", {**rect, "mode": "clear", "auto_reveal": False})["data"]
    assert cleared["changed"] == 1 and cleared.get("revealed") is None, cleared
    assert isinstance(cleared.get("canceled_jobs"), int), cleared
    # Mining an already-open floor tile must be skipped, never designated.
    ufloor = call("units.list", {"limit": 1})["data"]["units"][0]["position"]
    fskip = call("designate.rect", {"mode": "mine", "x1": ufloor["x"], "y1": ufloor["y"], "z1": ufloor["z"],
                                    "x2": ufloor["x"], "y2": ufloor["y"], "z2": ufloor["z"],
                                    "dry_run": True, "check_reachability": False})["data"]
    assert fskip["changed"] == 0 and fskip["skip_reasons"].get("not a solid wall") == 1, fskip
    view_after = call("core.status")["data"]["map_view"]
    assert view_after == view_before, (view_before, view_after)
    assert call("world.tile", {"x": x, "y": y, "z": z})["data"]["dig"] == "No"
    # Clear must cancel any Dig job for the tile, and re-designating afterwards
    # must not leave duplicate Dig jobs behind.
    def dig_jobs_at(tx, ty, tz, zz):
        return [j for j in call("jobs.list", {"limit": 800})["data"]["jobs"]
                if j["name"] == "Dig" and j["pos"] == {"x": tx, "y": ty, "z": tz}]
    assert call("designate.rect", rect)["data"]["changed"] == 1
    jobs1 = dig_jobs_at(x, y, z, z)
    cleared2 = call("designate.rect", {**rect, "mode": "clear"})["data"]
    assert cleared2["changed"] == 1, cleared2
    if jobs1:
        assert cleared2["canceled_jobs"] >= len(jobs1), (jobs1, cleared2)
    assert len(dig_jobs_at(x, y, z, z)) == 0, "clear left a Dig job behind"
    assert call("designate.rect", rect)["data"]["changed"] == 1
    jobs2 = dig_jobs_at(x, y, z, z)
    assert len(jobs2) <= 1, f"duplicate Dig jobs after re-designation: {jobs2}"
    call("designate.rect", {**rect, "mode": "clear"})
    # High-level tree chopping picks reachable trunks (or reports none on treeless embarks).
    u0 = call("units.list", {"limit": 1})["data"]["units"][0]
    up = u0["position"]
    tr = call("designate.trees", {"count": 2, "x": up["x"], "y": up["y"], "z": up["z"],
                                  "radius": 25, "dry_run": True})["data"]
    assert "tree_trunks_scanned" in tr and "designated" in tr, tr
    assert "remaining_unmarked_reachable" in tr and "low_tree_warning" in tr, tr
    low = call("designate.trees", {"count": 1, "x": up["x"], "y": up["y"], "z": up["z"],
                                   "radius": 25, "dry_run": True, "warn_remaining": 9999})
    assert low["data"]["low_tree_warning"] is True or low["data"]["tree_trunks_scanned"] == 0, low
    if low["data"]["tree_trunks_scanned"] > 0:
        assert any("rationing" in w for w in low.get("warnings", [])), low
    if tr["tree_trunks_scanned"] > 0 and tr["designated"] > 0:
        applied = call("designate.trees", {"count": 2, "x": up["x"], "y": up["y"], "z": up["z"], "radius": 25})["data"]
        assert applied["designated"] >= 1 and applied["trees"], applied
        for t in applied["trees"]:
            call("designate.rect", {"mode": "clear", "x1": t["x"], "y1": t["y"], "z1": t["z"],
                                    "x2": t["x"], "y2": t["y"], "z2": t["z"]})
    everywhere = call("designate.gather", {"count": 1, "radius": 0, "dry_run": True})["data"]
    assert everywhere["shrubs_scanned"] > 0 and everywhere["designated"] == 1, everywhere
    gr = call("designate.gather", {"count": 1, "x": up["x"], "y": up["y"], "z": up["z"],
                                   "radius": 25, "dry_run": True})["data"]
    assert "shrubs_scanned" in gr and "designated" in gr, gr
    if gr["shrubs_scanned"] > 0 and gr["designated"] > 0:
        gapp = call("designate.gather", {"count": 1, "x": up["x"], "y": up["y"], "z": up["z"], "radius": 25})["data"]
        assert gapp["designated"] >= 1 and gapp["plants"], gapp
        for t in gapp["plants"]:
            call("designate.rect", {"mode": "clear", "x1": t["x"], "y1": t["y"], "z1": t["z"],
                                    "x2": t["x"], "y2": t["y"], "z2": t["z"]})


def test_stockpile_and_zone():
    z = ov_z()
    x, y = find_spot(2, 2)
    name = "test-stock-" + uuid.uuid4().hex[:6]
    sp = call("stockpile.create", {"x": x, "y": y, "z": z, "width": 2, "height": 2,
                                   "categories": ["food", "wood"], "name": name})["data"]
    assert sp["id"] <= 0 or isinstance(sp["id"], int)
    listed_sp = next(s for s in call("stockpile.list")["data"]["stockpiles"] if s["id"] == sp["id"])
    assert "food" in listed_sp.get("categories", []) and "wood" in listed_sp.get("categories", []), listed_sp
    sc = call("stockpile.set_categories", {"id": sp["id"], "categories": ["wood"], "mode": "disable"})["data"]
    assert "wood" not in sc["categories_after"] and "food" in sc["categories_after"], sc
    t = call("world.tile", {"x": x, "y": y, "z": z})["data"]
    assert t.get("building", {}).get("type") == "Stockpile", t
    rm = call("stockpile.remove", {"id": sp["id"]})["data"]
    assert rm["removed"], rm
    assert not any(s["id"] == sp["id"] for s in call("stockpile.list")["data"]["stockpiles"])

    # narrow presets, containers and links
    assert "seeds" in call("stockpile.presets")["data"]["narrow"]
    pile = lambda i: next(s for s in call("stockpile.list")["data"]["stockpiles"] if s["id"] == i)
    piles = []
    for cats in (["food"], ["seeds"]):
        x, y = find_spot(2, 2)
        piles.append(call("stockpile.create", {"x": x, "y": y, "z": z, "width": 2, "height": 2,
                                               "categories": cats})["data"]["id"])
    a, b = piles
    assert pile(a)["barrels"] == 4 and pile(b)["barrels"] == 4 and pile(a)["bins"] == 0, pile(a)
    call("stockpile.set_categories", {"id": b, "categories": ["booze"], "mode": "enable"})
    call("stockpile.set_categories", {"id": b, "categories": ["seeds"], "mode": "disable"})
    call("stockpile.set_categories", {"id": b, "categories": ["everything"], "mode": "disable"}, expect_ok=False)
    call("stockpile.configure", {"id": b}, expect_ok=False)
    call("stockpile.configure", {"id": b, "barrels": 5}, expect_ok=False)
    set_ = call("stockpile.configure", {"id": b, "barrels": 1, "links_only": True, "name": "drinks"})["data"]
    assert set_["barrels"] == 1 and set_["links_only"] and set_["name"] == "drinks", set_
    x, y = find_spot(3, 3)
    call("test.create_item", {"item": "WOOD", "material": "PLANT:OAK:WOOD"})
    shop = call("build.workshop", {"type": "Still", "x": x, "y": y, "z": z})["data"]["id"]
    call("test.finish_building", {"id": shop})
    assert call("stockpile.link", {"from": a, "to": b})["data"]["changed"] is True
    assert call("stockpile.link", {"from": a, "to": b})["data"]["changed"] is False
    call("stockpile.link", {"from": b, "to": shop})
    call("stockpile.link", {"from": shop, "to": a})
    call("stockpile.link", {"from": shop, "to": shop}, expect_ok=False)
    call("stockpile.link", {"from": a, "to": 999999}, expect_ok=False)
    assert pile(a)["gives_to"] == [b] and pile(a)["takes_from_workshops"] == [shop], pile(a)
    assert pile(b)["takes_from"] == [a] and pile(b)["gives_to_workshops"] == [shop], pile(b)
    call("stockpile.link", {"from": a, "to": b, "remove": True})
    assert "gives_to" not in pile(a) and "takes_from" not in pile(b)
    for i in piles:
        assert call("stockpile.remove", {"id": i})["data"]["removed"]
    call("build.remove", {"id": shop})

    # General/all preset works for an underground general stockpile pit.
    x, y = find_spot(1, 1)
    sp_all = call("stockpile.create", {"x": x, "y": y, "z": z, "width": 1, "height": 1,
                                       "categories": ["all"], "name": "test-general-" + uuid.uuid4().hex[:6]})["data"]
    listed_all = next(s for s in call("stockpile.list")["data"]["stockpiles"] if s["id"] == sp_all["id"])
    assert len(listed_all.get("categories", [])) >= 2, listed_all
    assert call("stockpile.remove", {"id": sp_all["id"]})["data"]["removed"] is True
    # Targeted bucket and lye presets load successfully (used by soap making).
    for cat, preset_file in (("buckets", "buckets"), ("lye", "miscliquid")):
        x, y = find_spot(1, 1)
        sp_cat = call("stockpile.create", {
            "x": x, "y": y, "z": z, "width": 1, "height": 1,
            "categories": [cat], "name": "test-" + cat + "-" + uuid.uuid4().hex[:6],
        })["data"]
        listed_cat = next(s for s in call("stockpile.list")["data"]["stockpiles"]
                          if s["id"] == sp_cat["id"])
        assert preset_file in sp_cat.get("categories", []), sp_cat
        assert listed_cat.get("categories"), listed_cat
        assert call("stockpile.remove", {"id": sp_cat["id"]})["data"]["removed"] is True

    x, y = find_spot(2, 2)
    zname = "test-bedroom-" + uuid.uuid4().hex[:6]
    uid = call("units.list", {"limit": 1})["data"]["units"][0]["id"]
    zone = call("zone.create", {"type": "Bedroom", "x": x, "y": y, "z": z, "width": 2, "height": 2,
                                "name": zname, "assigned_unit_id": uid})["data"]
    assert zone["type"] == "Bedroom" and zone["assigned_unit_id"] == uid, zone
    assert any(zz["id"] == zone["id"] for zz in call("zone.list")["data"]["zones"])
    zp = zone["pos"]
    one = {"x1": zp["x"], "y1": zp["y"], "z1": zp["z"], "x2": zp["x"], "y2": zp["y"], "z2": zp["z"],
           "check_reachability": False}
    inside = call("world.find_spot", one)["data"]
    out = call("world.find_spot", {**one, "allow_zones": False})["data"]
    assert out["found"] is False and out["rejected"], out
    assert inside["found"] is True or "zone" not in inside["rejected"], inside
    # no two zones share a tile
    taken = call("zone.create", {"type": "Tomb", "x": x + 1, "y": y + 1, "z": z, "width": 1, "height": 1},
                 expect_ok=False)
    assert "overlaps" in taken["error"], taken
    rmz = call("zone.remove", {"id": zone["id"]})["data"]
    assert rmz["removed"], rmz
    # Temple zone auto-attaches a generic no-deity location abstract building;
    # removing the zone removes the location too.
    tx, ty = find_spot(3, 3)
    tzone = call("zone.create", {"type": "Temple", "x": tx, "y": ty, "z": z, "width": 3, "height": 3,
                                 "name": "test-temple-" + uuid.uuid4().hex[:6]})["data"]
    assert tzone.get("location_id") is not None, tzone
    assert "temple" in (tzone.get("location_type") or "").lower(), tzone
    zl = next(zz for zz in call("zone.list")["data"]["zones"] if zz["id"] == tzone["id"])
    assert zl.get("location_id") == tzone["location_id"], zl
    trm = call("zone.remove", {"id": tzone["id"]})["data"]
    assert trm["removed"] and trm.get("removed_location") is True, trm
    bad_loc = call("zone.create", {"type": "Temple", "x": tx, "y": ty, "z": z, "width": 3, "height": 3,
                                   "location": "bogus"}, expect_ok=False)
    assert "location" in (bad_loc.get("error") or "").lower(), bad_loc
    bad_guild = call("zone.create", {"type": "MeetingHall", "x": tx, "y": ty, "z": z, "width": 3, "height": 3,
                                     "location": "guildhall"}, expect_ok=False)
    assert "profession" in (bad_guild.get("error") or "").lower(), bad_guild

    bname = "testburrow" + uuid.uuid4().hex[:6]
    b = call("burrow.create", {"name": bname})["data"]
    assert b["name"] == bname
    add = call("burrow.add_rect", {"name": bname, "x1": x, "y1": y, "z1": z, "x2": x, "y2": y, "z2": z})["data"]
    assert add["changed"] == 1, add
    assert any(bb["name"] == bname for bb in call("burrow.list")["data"]["burrows"])
    a = call("burrow.assign_unit", {"name": bname, "unit_id": uid})["data"]
    assert a["assigned"] is True, a
    ca = call("burrow.civalert", {"name": bname, "enabled": True, "active": True})["data"]
    assert ca["active"] is True and b["id"] in ca.get("burrows", []), ca
    confined = call("burrow.assign_unit", {"name": bname, "unit_id": uid}, expect_ok=False)
    assert "civilian-alert burrow" in confined["error"], confined
    ca2 = call("burrow.civalert", {"name": bname, "enabled": False, "active": False})["data"]
    assert ca2["active"] is False, ca2
    # Burrow cleanup: leftover test burrows confine assigned units and silently
    # block out-of-burrow work (e.g. mining). Verify removal clears the unit.
    rm = call("burrow.remove", {"name": bname})["data"]
    assert rm["removed"] is True and rm["cleared_units"] >= 1, rm
    assert not any(bb["name"] == bname for bb in call("burrow.list")["data"]["burrows"])
    assert not any(bid == b["id"] for bid in call("units.detail", {"id": uid})["data"].get("burrows", []))
    badrm = call("burrow.remove", {"name": bname}, expect_ok=False)
    assert "no burrow" in (badrm.get("error") or ""), badrm


def test_build_and_jobs():
    stock_materials()
    z = ov_z()
    x, y = find_spot(3, 3)
    w = call("build.workshop", {"type": "Carpenters", "x": x, "y": y, "z": z})["data"]
    assert w["type"] == "Workshop" and w["jobs"] >= 1, w
    assert w["id"] in {b["id"] for b in call("build.list", {"type": "Workshop"})["data"]["buildings"]}
    jobs = call("jobs.list", {"building_id": w["id"]})["data"]["jobs"]
    assert jobs and jobs[0]["id"], jobs
    jd = call("jobs.detail", {"id": jobs[0]["id"]})["data"]
    assert jd["id"] == jobs[0]["id"]
    canc = call("jobs.cancel", {"id": jobs[0]["id"]})["data"]
    assert canc["cancelled"], canc
    assert not any(j["id"] == jobs[0]["id"] for j in call("jobs.list", {"building_id": w["id"]})["data"]["jobs"])

    # Direct workshop task queueing uses DFHack recipe filters.
    wdefs = call("workshop.list_jobs", {"building_id": w["id"], "filter": "barrel"})["data"]
    assert wdefs["count"] > 0 and any(j["name"] == "make barrel" for j in wdefs["jobs"]), wdefs
    pf = call("workshop.preflight", {"building_id": w["id"], "job": "make barrel"})["data"]
    assert pf["job_type"] == "MakeBarrel" and pf["filters"] and "ready" in pf, pf
    # Only what the game's menu offers: no adventure-mode recipes (they need an
    # edged tool), and shields and training weapons are the ordinary jobs.
    offered = {j["name"]: j["job_type"] for j in call("workshop.list_jobs", {"building_id": w["id"]})["data"]["jobs"]}
    assert "make wooden barrel" not in offered, offered
    assert offered["make wooden shield"] == "MakeShield", offered
    assert offered["make wooden training axe"] == "MakeWeapon", offered
    assert offered["make wooden pipe section"] == "MakePipeSection", offered
    assert offered["make enormous wooden corkscrew"] == "MakeTrapComponent", offered
    assert pf.get("exclude_trader") is True and isinstance(pf.get("trader_items_excluded"), int), pf
    pf_all = call("workshop.preflight", {"building_id": w["id"], "job": "make barrel",
                                         "exclude_trader": False})["data"]
    assert pf_all.get("exclude_trader") is False, pf_all
    add = call("workshop.add_job", {"building_id": w["id"], "job": "make barrel"})["data"]
    assert add["added"] == 1 and add["job_type"] == "MakeBarrel", add
    assert add.get("preflight") and "ready" in add["preflight"], add
    made_id = add["jobs"][0]["id"]
    assert "unknown" not in add["jobs"][0]["label"].lower(), add
    assert made_id in {j["id"] for j in call("jobs.list", {"building_id": w["id"]})["data"]["jobs"]}
    mdetail = call("jobs.detail", {"id": made_id})["data"]
    assert mdetail["required_items"], mdetail
    assert any("WOOD" == (it.get("item_type") or "") for it in mdetail["required_items"]), mdetail
    call("jobs.cancel", {"id": made_id})
    # Synonyms for single-material shops: drop redundant material word, make/construct alike.
    syn = call("workshop.add_job", {"building_id": w["id"], "job": "make wooden barrel"})["data"]
    assert syn["added"] == 1 and syn["job_type"] == "MakeBarrel", syn
    call("jobs.cancel", {"id": syn["jobs"][0]["id"]})
    # A queue holds 10: ask for more than fits and get what fits.
    call("workshop.add_job", {"building_id": w["id"], "job": "make wooden shield", "count": 4})
    part = call("workshop.add_job", {"building_id": w["id"], "job": "make wooden training axe", "count": 8})["data"]
    assert (part["added"], part["not_added"], part["queue"]) == (6, 2, "10/10"), part
    full = call("workshop.add_job", {"building_id": w["id"], "job": "make barrel"}, expect_ok=False)
    assert "full" in full["error"], full
    for j in call("jobs.list", {"building_id": w["id"]})["data"]["jobs"]:
        if j["id"] != jobs[0]["id"] and j["job_type"] != "ConstructBuilding":
            call("jobs.cancel", {"id": j["id"]})

    # Farm plot, furniture, and construction placement create building jobs.
    # A plot takes only the crops the game's menu would offer on that ground.
    size = call("core.status")["data"]["map_size"]
    spot = call("world.find_spot", {"x1": 3, "y1": 3, "z1": z, "x2": size["x"] - 4, "y2": size["y"] - 4,
                                    "z2": z, "width": 2, "height": 2, "crop": "turnip"})["data"]
    assert spot["found"], spot
    x, y = spot["x"], spot["y"]
    tile = call("world.tile", {"x": x, "y": y, "z": z})["data"]
    crops = tile["farm_crops"]
    assert crops["with_seeds"] or crops["without_seeds"], tile
    cave = {"x": x, "y": y, "z": z, "width": 2, "height": 2, "crop": "plump helmet"}
    refused = call("build.farm_plot", cave, expect_ok=False)
    assert "cannot grow" in refused["error"], refused
    fp = call("build.farm_plot", {**cave, "crop": "turnip"})["data"]
    assert fp["type"] == "FarmPlot" and fp.get("crops") and fp["crops"][0], fp
    fc = call("build.farm_set_crop", {"id": fp["id"], "crop": "turnip", "season": "winter"})["data"]
    assert fc["crops_by_season"]["winter"] and fc["plant_ids"][3] >= 0, fc
    refused = call("build.farm_set_crop", {"id": fp["id"], "crop": "plump helmet"}, expect_ok=False)
    assert "cannot grow" in refused["error"], refused
    fp_list = call("build.list", {"type": "FarmPlot"})["data"]["buildings"]
    fp_b = next(b for b in fp_list if b["id"] == fp["id"])
    assert fp_b.get("crops") and fp_b["crops"][1] and fp_b["crops"][3], fp_b
    # a built plot with nothing set for this season is warned about
    call("test.finish_building", {"id": fp["id"]})
    for mode in ("smooth", "engrave"):  # either would strip the soil under the plot
        res = call("designate.rect", {**{k: cave[k] for k in ("x", "y", "z", "width", "height")},
                                      "mode": mode, "auto_reveal": False})["data"]
        assert res["changed"] == 0 and res["skip_reasons"] == {"farm plot": 4}, res
    ring = {"mode": "smooth", "x": x - 1, "y": y - 1, "z": z, "width": 4, "height": 4, "auto_reveal": False}
    refused = call("designate.rect", ring, expect_ok=False)
    assert "confirm=true" in refused["error"], refused
    assert call("designate.rect", {**ring, "dry_run": True})["warnings"]
    res = call("designate.rect", {**ring, "confirm": True})["data"]
    assert res["changed"] > 0 and res["skip_reasons"]["farm plot"] == 4, res
    call("designate.rect", {**ring, "mode": "clear"})
    call("build.farm_set_crop", {"id": fp["id"], "crop": "none"})
    warnings = call("fort.vitals")["data"]["warnings"]
    assert any(f"farm plot {fp['id']}: no crop set" in w for w in warnings), warnings
    # nothing to set on a flooded plot
    wet = f"dfhack.maps.getTileFlags({cave['x']},{cave['y']},{cave['z']}).flow_size="
    lua_line(wet + "4; print('ok')")
    try:
        warnings = call("fort.vitals")["data"]["warnings"]
        assert not any(f"farm plot {fp['id']}:" in w for w in warnings), warnings
    finally:
        lua_line(wet + "0; print('ok')")
    blocked = call("build.construction", {"type": "Wall", "x": cave["x"], "y": cave["y"], "z": cave["z"]},
                   expect_ok=False)
    assert f"taken by FarmPlot {fp['id']}" in blocked["error"], blocked
    call("build.farm_set_crop", {"id": fp["id"], "crop": "turnip"})
    x, y = find_spot(1, 1)
    nest = call("build.furniture", {"type": "NestBox", "x": x, "y": y, "z": z}, expect_ok=False)
    assert "nest box" in nest["error"], nest
    call("test.create_item", {"item": "BED", "material": "PLANT:OAK:WOOD"})
    bed = call("build.furniture", {"type": "Bed", "x": x, "y": y, "z": z})["data"]
    assert bed["type"] == "Bed" and bed["jobs"] >= 1, bed
    x, y = find_spot(1, 1)
    call("test.create_item", {"item": "DOOR", "material": "PLANT:OAK:WOOD"})
    door = call("build.furniture", {"type": "Door", "x": x, "y": y, "z": z})["data"]
    assert door["type"] == "Door", door
    locked = call("build.lock_door", {"id": door["id"], "locked": True})["data"]
    assert locked["locked"] is True and locked["closed"] is True, locked
    dl = next(b for b in call("build.list", {"type": "Door"})["data"]["buildings"] if b["id"] == door["id"])
    assert dl.get("locked") is True, dl
    unlocked = call("build.lock_door", {"id": door["id"], "locked": False})["data"]
    assert unlocked["locked"] is False, unlocked
    rn = call("build.rename", {"id": door["id"], "name": "Test Door Name"})["data"]
    assert rn["after"] == "Test Door Name", rn
    call("build.remove", {"id": door["id"]})
    # Lever/trap, bridge, lever pull job.
    x, y = find_spot(1, 1)
    lev = call("build.trap", {"type": "Lever", "x": x, "y": y, "z": z, "name": "Test Lever"})["data"]
    assert lev["trap_type"] == "Lever" and lev["name"] == "Test Lever", lev
    pull = call("build.pull_lever", {"id": lev["id"], "now": True})["data"]
    assert pull["queued"] is True and pull["job_id"], pull
    call("jobs.cancel", {"id": pull["job_id"]})
    call("build.remove", {"id": lev["id"]})
    x, y = find_spot(3, 1)
    br = call("build.bridge", {"x": x, "y": y, "z": z, "width": 3, "height": 1, "direction": "up"})["data"]
    assert br["type"] == "Bridge" and br["width"] == 3 and br.get("direction_name") == "Up", br
    call("build.remove", {"id": br["id"]})
    x, y = find_spot(1, 1)
    # A constructed floor needs a floor/ramp tile; if this spot rejects it, try another.
    placed = None
    for _ in range(8):
        try:
            placed = call("build.construction", {"type": "Floor", "x": x, "y": y, "z": z})["data"]
            break
        except AssertionError:
            x, y = find_spot(1, 1)
    assert placed and placed["type"] == "Construction", placed
    # A reinforced wall takes the metal asked for (iron unless told), not whatever bar is nearest.
    stock_materials()
    call("test.create_item", {"item": "BAR", "material": "INORGANIC:SILVER"})
    call("test.create_item", {"item": "BAR", "material": "INORGANIC:IRON"})
    x, y = find_spot(1, 1)
    odd = call("build.construction", {"type": "ReinforcedWall", "x": x, "y": y, "z": z, "material": "GRANITE"},
               expect_ok=False)
    assert "not a metal" in odd["error"], odd
    strong = call("build.construction", {"type": "ReinforcedWall", "x": x, "y": y, "z": z})["data"]
    assert strong["material"] == "IRON", strong
    wants = lua_line(f"for _,f in ipairs(df.building.find({strong['id']}).jobs[0].job_items.elements) do "
                     "if f.item_type==df.item_type.BAR then print(dfhack.matinfo.decode(f.mat_type,f.mat_index):getToken()) end end")
    assert wants == "INORGANIC:IRON", wants
    call("build.remove", {"id": strong["id"]})
    # Trade Depot is 5x5 (3x3 rejected), furnace placement, rock-crafts recipe.
    bad_dep = call("build.trade_depot", {"x": x, "y": y, "z": z, "width": 3, "height": 3}, expect_ok=False)
    assert "width" in (bad_dep.get("error") or ""), bad_dep
    x, y = find_spot(5, 5)
    dep = call("build.trade_depot", {"x": x, "y": y, "z": z})["data"]
    assert dep["type"] == "TradeDepot" and dep["width"] == 5 and dep["height"] == 5 and dep["jobs"] >= 1, dep
    call("build.remove", {"id": dep["id"]})
    x, y = find_spot(3, 3)
    stock_materials()   # the buildings above used the first lot up
    fur = call("build.workshop", {"type": "WoodFurnace", "x": x, "y": y, "z": z})["data"]
    assert fur["type"] == "Furnace" and fur["furnace_type"] == "WoodFurnace" and fur["jobs"] >= 1, fur
    bad_fur = call("build.workshop", {"type": "NotAFurnace", "x": x, "y": y, "z": z}, expect_ok=False)
    assert "furnace type" in (bad_fur.get("error") or ""), bad_fur
    call("build.remove", {"id": fur["id"]})
    x, y = find_spot(3, 3)
    cw = call("build.workshop", {"type": "Craftsdwarfs", "x": x, "y": y, "z": z})["data"]
    cdefs = call("workshop.list_jobs", {"building_id": cw["id"], "filter": "rock"})["data"]
    assert any(j["name"] == "make rock crafts" and j["job_type"] == "MakeCrafts" for j in cdefs["jobs"]), cdefs
    cpf = call("workshop.preflight", {"building_id": cw["id"], "job": "make rock crafts"})["data"]
    assert cpf["job_type"] == "MakeCrafts" and len(cpf["filters"]) == 1, cpf
    call("build.remove", {"id": cw["id"]})

    # Custom-reaction reagent filters: the lye container must carry the
    # [CONTAINS:lye] reagent index, and the contained lye must not be emitted
    # as a separate job item (otherwise the game cancels with "Needs 1 lye").
    x, y = find_spot(3, 3)
    soapshop = call("build.workshop", {"type": "SoapMaker", "x": x, "y": y, "z": z})["data"]
    sdefs = call("workshop.list_jobs", {"building_id": soapshop["id"], "filter": "soap from tallow"})["data"]
    assert any(j["name"] == "make soap from tallow" and j["job_type"] == "CustomReaction"
               for j in sdefs["jobs"]), sdefs
    sadd = call("workshop.add_job", {"building_id": soapshop["id"],
                                     "job": "make soap from tallow"})["data"]
    assert sadd["added"] == 1 and sadd["job_type"] == "CustomReaction", sadd
    sdetail = call("jobs.detail", {"id": sadd["jobs"][0]["id"]})["data"]
    reqs = sdetail["required_items"]
    assert len(reqs) == 2, reqs
    container = next((it for it in reqs if it.get("contains") == [0]), None)
    assert container and container.get("reagent_index") == 1, reqs
    assert any(it.get("reagent_index") == 2 and it.get("item_type") == "GLOB" for it in reqs), reqs
    assert all(it.get("reaction_id", -1) > 0 for it in reqs), reqs
    call("jobs.cancel", {"id": sadd["jobs"][0]["id"]})
    call("build.remove", {"id": soapshop["id"]})

    # Mechanics: construct traction bench preflight must not crash on
    # material-less items and must enforce the mechanism (TRAPPARTS) filter.
    x, y = find_spot(3, 3)
    mech = call("build.workshop", {"type": "Mechanics", "x": x, "y": y, "z": z})["data"]
    mdefs = call("workshop.list_jobs", {"building_id": mech["id"], "filter": "traction"})["data"]
    tb = next((j for j in mdefs["jobs"] if j["name"] == "construct traction bench"), None)
    assert tb and any("TRAPPARTS" in it for it in tb["items"]), mdefs
    tpf = call("workshop.preflight", {"building_id": mech["id"], "job": "construct traction bench"})["data"]
    assert tpf["job_type"] == "ConstructTractionBench" and len(tpf["filters"]) == 3, tpf
    reqs = [f["required"] for f in tpf["filters"]]
    assert any("TABLE" in r for r in reqs) and any("TRAPPARTS" in r for r in reqs) and any("CHAIN" in r for r in reqs), reqs
    tadd = call("workshop.add_job", {"building_id": mech["id"], "job": "construct traction bench"})["data"]
    mmech = call("workshop.add_job", {"building_id": mech["id"], "job": "construct mechanisms"})["data"]["jobs"][0]
    assert "rock" in mmech["label"].lower() and "unknown" not in mmech["label"].lower(), mmech
    call("jobs.cancel", {"id": mmech["id"]})
    tdetail = call("jobs.detail", {"id": tadd["jobs"][0]["id"]})["data"]
    assert any(it.get("item_type") == "TRAPPARTS" for it in tdetail["required_items"]), tdetail
    call("jobs.cancel", {"id": tadd["jobs"][0]["id"]})
    call("build.remove", {"id": mech["id"]})
    x, y = find_spot(1, 1)
    call("test.create_item", {"item": "TRACTION_BENCH", "material": "PLANT:OAK:WOOD"})
    tbench = call("build.furniture", {"type": "TractionBench", "x": x, "y": y, "z": z})["data"]
    assert tbench["type"] == "TractionBench" and tbench["jobs"] >= 1, tbench
    call("build.remove", {"id": tbench["id"]})

    # Specialized workshops need a dwarf with the workshop labor enabled;
    # placement and fort.vitals must warn loudly when nobody qualifies.
    off_units = []
    try:
        for u in call("units.list", {"limit": 50})["data"]["units"]:
            ud = call("units.detail", {"id": u["id"]})["data"]
            if "CLOTHESMAKER" in ud["labors"]:
                call("units.set_labor", {"id": u["id"], "labors": ["CLOTHESMAKER"], "enabled": False})
                off_units.append(u["id"])
        x, y = find_spot(3, 3)
        bw = call("build.workshop", {"type": "Clothiers", "x": x, "y": y, "z": z})
        assert bw["data"]["eligible_builders"] == 0, bw
        assert any("CLOTHESMAKER" in w for w in (bw.get("warnings") or [])), bw
        clid = bw["data"]["id"]
        v = call("fort.vitals")["data"]
        pend = next((p for p in v.get("workshop_construction", []) if p["building_id"] == clid), None)
        assert pend and pend["workshop_type"] == "Clothiers" and pend["eligible_builders"] == 0, v.get("workshop_construction")
        assert any("Clothiers" in w and "CLOTHESMAKER" in w for w in v["warnings"]), v["warnings"]
        call("build.remove", {"id": clid})
    finally:
        for uid in off_units:
            call("units.set_labor", {"id": uid, "labors": ["CLOTHESMAKER"], "enabled": True})

    rem = call("build.remove", {"id": w["id"]})["data"]
    assert rem["removed"] or rem["queued"], rem

    # Work order happy path (manager assignment is not required to enqueue).
    before = call("workorder.list")["data"]["count"]
    # Generic construct orders without material are malformed and must be rejected.
    malformed = call("workorder.add", {"job": "ConstructTable", "amount_total": 1}, expect_ok=False)
    assert "material_category" in (malformed.get("error") or ""), malformed
    assert call("workorder.list")["data"]["count"] == before, "malformed order was left behind"
    wo = call("workorder.add", {"job": "MakeBarrel", "amount_total": 1, "material_category": ["wood"]})["data"]
    assert wo["created"]["job"] == "MakeBarrel" and wo["order_count"] == before + 1, wo
    assert "wooden barrel" in (wo["created"].get("display_name") or "").lower(), wo
    oid = wo["created"]["id"]
    counted = call("workorder.add", {"job": "MakeBarrel", "count": 3, "material_category": ["wood"]})["data"]["created"]
    assert counted["amount_total"] == 3, counted
    call("workorder.cancel", {"id": counted["id"]})
    for bad in ({"job": "MakeBarrel", "amount": 3}, {"job": "MakeBarrel", "count": 1, "amount_total": 1},
                {"order": {"job": "MakeBarrel"}, "count": 1}, {"job": "EngraveSlab", "hist_figure": -5}):
        call("workorder.add", bad, expect_ok=False)
    assert any(o["id"] == oid for o in call("workorder.list")["data"]["orders"])
    cwo = call("workorder.cancel", {"id": oid})["data"]
    assert cwo["cancelled"] and cwo["remaining"] == before, cwo
    # Conditional order (e.g. make barrels only when empty barrels are low).
    cond = call("workorder.add", {"job": "MakeBarrel", "amount_total": 1, "frequency": "Daily",
                                  "material_category": ["wood"],
                                  "item_conditions": [{"condition": "lessthan", "value": 2,
                                                       "item_type": "BARREL", "flags": ["empty"]}]})["data"]
    cid = cond["created"]["id"]
    assert cond["created"].get("item_conditions"), cond
    ic = cond["created"]["item_conditions"][0]
    assert ic["condition"] == "LessThan" and ic["value"] == 2 and ic["item_type"] == "BARREL"
    assert "empty" in (ic.get("flags") or []), ic
    listed = next(o for o in call("workorder.list")["data"]["orders"] if o["id"] == cid)
    assert listed.get("item_conditions") and listed["frequency"] == "Daily", listed
    call("workorder.cancel", {"id": cid})
    badcond = call("workorder.add", {"job": "MakeBarrel", "amount_total": 1, "material_category": ["wood"],
                                     "item_conditions": [{"condition": "Bogus", "value": 1}]}, expect_ok=False)
    assert "condition" in (badcond.get("error") or "").lower(), badcond
    assert call("workorder.list")["data"]["count"] == before
    bad = call("workorder.add", {"job": "NotARealJob"}, expect_ok=False)
    assert not bad["ok"]


def test_forge_jobs():
    """The forge offers jobs for the metals in stock, and the game carries them out."""
    stock_materials()
    call("test.create_item", {"item": "ANVIL", "material": "INORGANIC:IRON"})
    x, y = find_spot(3, 3)
    forge = call("build.workshop", {"type": "MetalsmithsForge", "x": x, "y": y, "z": ov_z()})["data"]["id"]
    try:
        call("test.finish_building", {"id": forge})
        call("test.create_item", {"item": "BAR", "material": "INORGANIC:IRON", "count": 8})
        call("test.create_item", {"item": "BAR", "material": "COAL:CHARCOAL", "count": 4})
        names = {j["name"] for j in call("workshop.list_jobs", {"building_id": forge})["data"]["jobs"]}
        assert {"make iron pick", "make iron short sword", "make iron breastplate", "make iron table",
                "make iron anvil", "make iron bolts"} <= names, sorted(names)[:40]
        assert not any(" gold " in n for n in names), "offers a metal the fort has no bar of"
        bad = call("workshop.add_job", {"building_id": forge, "job": "make cheese"}, expect_ok=False)
        assert "filter=" in bad["error"], bad
        for name in ("make iron pick", "make iron table"):
            added = call("workshop.add_job", {"building_id": forge, "job": name})["data"]
            assert added["preflight"]["ready"], added

        def queue():
            return [j for j in call("jobs.list", {"building_id": forge})["data"]["jobs"]
                    if j["job_type"] != "ConstructBuilding"]

        def tables():
            return call("items.list", {"type": "TABLE", "limit": 100,
                                       "where": "mat_type=0"})["data"]["matched"]

        assert play(lambda: not queue(), 12000), queue()
        assert tables(), "no metal table was made"
    finally:
        call("build.remove", {"id": forge})


def test_workshop_brew_and_nobles():
    # a new chief medical dwarf gets the doctor's labors, which the game leaves off
    doctor = call("units.list", {"limit": 1})["data"]["units"][0]["id"]
    was = labors(doctor)
    medical = ["DIAGNOSE", "SURGERY", "BONE_SETTING", "SUTURING", "DRESSING_WOUNDS"]
    call("units.set_labor", {"id": doctor, "labors": medical, "enabled": False})
    try:
        call("nobles.assign", {"position": "CHIEF_MEDICAL_DWARF", "unit_id": doctor})
        assert set(medical) <= labors(doctor), labors(doctor)
    finally:
        call("nobles.vacate", {"position": "CHIEF_MEDICAL_DWARF"})
        call("units.set_labor", {"id": doctor, "labors": medical, "enabled": False})
        if was & set(medical):
            call("units.set_labor", {"id": doctor, "labors": sorted(was & set(medical)), "enabled": True})
    stock_materials()
    z = ov_z()
    x, y = find_spot(3, 3)
    still = call("build.workshop", {"type": "Still", "x": x, "y": y, "z": z})["data"]
    defs = call("workshop.list_jobs", {"building_id": still["id"]})["data"]
    brew = next((j for j in defs["jobs"] if j["name"] == "brew drink from plant"), None)
    assert brew and brew["job_type"] == "CustomReaction", defs
    pf = call("workshop.preflight", {"building_id": still["id"], "job": "brew drink from plant"})["data"]
    assert len(pf["filters"]) == 2 and isinstance(pf.get("warnings"), list), pf
    add = call("workshop.add_job", {"building_id": still["id"], "job": "brew drink from plant"})["data"]
    assert add["added"] == 1 and add.get("preflight"), add
    bid = add["jobs"][0]["id"]
    detail = call("jobs.detail", {"id": bid})["data"]
    items = detail["required_items"]
    assert len(items) == 2, detail
    assert any("unrotten" in (it.get("flags") or []) for it in items), items
    assert any("empty" in (it.get("flags") or []) and "food_storage" in (it.get("flags") or []) for it in items), items
    assert all(it.get("reaction_id") is not None for it in items), items
    call("jobs.cancel", {"id": bid})
    call("build.remove", {"id": still["id"]})

    # Noble assignment: assign an available position idempotently, then vacate.
    units = call("units.list", {"limit": 10})["data"]["units"]
    assert units, "no units"
    uid = units[0]["id"]
    nl = call("nobles.list")["data"]
    assert nl["assignments"], nl
    ms = call("nobles.manager_status")["data"]
    assert "manager_assigned" in ms and isinstance(ms.get("issues"), list), ms
    pos = next((a for a in nl["assignments"] if a.get("vacant") and a.get("position")), None)
    if pos:
        r = call("nobles.assign", {"position": pos["position"], "unit_id": uid})["data"]
        assert r["assigned"] is True, r
        r2 = call("nobles.assign", {"position": pos["position"], "unit_id": uid})["data"]
        assert r2["already_assigned"] is True, r2
        v = call("nobles.vacate", {"position": pos["position"]})["data"]
        assert v["vacated"] is True, v

    # A captain's post is made new: left at army controller 0, the holder leaves the map.
    made = call("nobles.assign", {"position": "MILITIA_CAPTAIN", "unit_id": uid})["data"]["assignment"]
    army = lua_line("for _,a in ipairs(df.historical_entity.find(df.global.plotinfo.group_id).positions.assignments) do "
                    f"if a.id=={made['assignment_id']} then print(a.assigned_army_controller_id) end end")
    assert army.strip() == "-1", army
    call("nobles.vacate", {"position": "MILITIA_CAPTAIN"})
    # take the new post out again: a later squad must not be built on an empty one
    lua_line("local l=df.historical_entity.find(df.global.plotinfo.group_id).positions.assignments "
             f"for i=#l-1,0,-1 do if l[i].id=={made['assignment_id']} then l:erase(i) end end print('ok')")


def test_items():
    stocks = call("items.stocks")["data"]
    assert stocks["total_items"] > 0 and stocks["categories"], stocks
    items = call("items.list", {"source": "in_play", "limit": 5})["data"]["items"]
    if not items:
        items = call("items.list", {"limit": 5})["data"]["items"]
    assert items, "no items found"
    iid = items[0]["id"]
    d = call("items.detail", {"id": iid})["data"]
    assert d["id"] == iid and isinstance(d["flags"], list), d
    barrels = call("items.list", {"type": "BARREL", "limit": 10})["data"]
    if barrels["items"]:
        b0 = barrels["items"][0]
        assert b0.get("container") is True and "empty" in b0, b0
        bd = call("items.detail", {"id": b0["id"]})["data"]
        assert isinstance(bd.get("contained_items"), list), bd
        emptyb = call("items.list", {"type": "BARREL", "empty": True, "limit": 10})["data"]
        assert emptyb["count"] <= barrels["count"], emptyb
    before = any(f == "forbid" for f in d["flags"])
    r = call("items.set_flag", {"id": iid, "flag": "forbid", "enabled": not before})["data"]
    assert r["after"] == (not before), r
    d2 = call("items.detail", {"id": iid})["data"]
    assert ("forbid" in d2["flags"]) == (not before)
    call("items.set_flag", {"id": iid, "flag": "forbid", "enabled": before})
    assert not call("items.detail", {"id": 999999999}, expect_ok=False)["ok"]
    # Owned-only filtering flags and excludes trader-flagged caravan leftovers.
    owned = call("items.list", {"owned_only": True, "limit": 50})["data"]
    assert owned.get("owned_only") is True and isinstance(owned.get("trader_excluded"), int), owned
    assert all(not it.get("trader") for it in owned["items"]), owned["items"][:3]
    alias = call("items.list", {"exclude_trader": True, "limit": 10})["data"]
    assert alias.get("owned_only") is True, alias


def test_military():
    squads = call("military.squads")["data"]["squads"]
    if not squads:
        created = call("military.squad_create", {"name": "Test Guard"})
        squads = call("military.squads")["data"]["squads"]
        assert squads, f"no squad after create: {created}"
    sid = squads[0]["id"]
    members = {m["unit_id"] for m in squads[0]["members"]}
    citizens = call("units.list", {"limit": 20})["data"]["units"]
    candidate = next((u["id"] for u in citizens if u["id"] not in members), None)
    if candidate is None:
        return
    a = call("military.assign", {"unit_id": candidate, "squad_id": sid})["data"]
    assert a["added"] is True, a
    squad = next(s for s in call("military.squads")["data"]["squads"] if s["id"] == sid)
    assert candidate in {m["unit_id"] for m in squad["members"]}, squad
    # Barracks assignment and routine controls.
    z = ov_z()
    bx, by = find_spot(3, 3)
    bz = call("zone.create", {"type": "Barracks", "x": bx, "y": by, "z": z, "width": 3, "height": 3,
                              "name": "Test Mil Barracks"})["data"]
    ab = call("military.assign_barracks", {"squad_id": sid, "building_id": bz["id"],
                                           "sleep": False, "train": True})["data"]
    assert ab["assigned"] is True and ab["barracks"], ab
    room = next(b for b in ab["barracks"] if b["building_id"] == bz["id"])
    assert room["train"] is True and room["sleep"] is False, room
    sq2 = next(s for s in call("military.squads")["data"]["squads"] if s["id"] == sid)
    assert any(b["building_id"] == bz["id"] and b["train"] for b in sq2["barracks"]), sq2
    assert call("military.set_routine", {"squad_id": sid, "routine": "constant_training"})["data"]["after_index"] == 2
    sq3 = next(s for s in call("military.squads")["data"]["squads"] if s["id"] == sid)
    assert sq3["routine_index"] == 2 and "Constant" in (sq3["routine"] or ""), sq3
    assert call("military.set_routine", {"squad_id": sid, "routine": "ready"})["data"]["after_index"] == 3
    assert call("military.set_routine", {"squad_id": sid, "routine": "off_duty"})["data"]["after_index"] == 0
    assert call("military.set_routine", {"squad_id": sid, "routine": "bogus"}, expect_ok=False)["ok"] is False
    # Clear barracks flags and remove test zone.
    ab2 = call("military.assign_barracks", {"squad_id": sid, "building_id": bz["id"],
                                            "sleep": False, "train": False,
                                            "indiv_eq": False, "squad_eq": False})["data"]
    assert ab2["assigned"] is False and ab2["barracks"] == [], ab2
    call("zone.remove", {"id": bz["id"]})
    u = call("military.unassign", {"unit_id": candidate})["data"]
    assert u["removed"] is True, u



def play(done, ticks: int) -> bool:
    """Run the game until done() or `ticks` of game time: see gametime.py."""
    return gametime.play(lambda op, args: call(op, args)["data"], done, ticks)


def lua_line(code):
    """One line printed by Lua in the test container: for what no operation shows."""
    out = subprocess.run(["podman", "exec", "-w", "/opt/df", "df-" + PROFILE, "./dfhack-run", "lua", code],
                         capture_output=True, text=True, check=True).stdout
    testlog.step(f"lua {code}", 0, out)
    return re.sub(r"\x1b\[[0-9;]*m", "", out).split()[-1]


def test_squad_orders():
    """station, kill and cancel_orders write what the squad screen writes, and soldiers obey."""
    squad = call("military.squads")["data"]["squads"][0]
    sid = squad["id"]
    citizens = call("units.list", {"limit": 100})["data"]["units"]
    if not squad["members"]:
        call("military.assign", {"unit_id": citizens[-1]["id"], "squad_id": sid})
    soldier = next(s for s in call("military.squads")["data"]["squads"] if s["id"] == sid)["members"][0]["unit_id"]

    def order():
        return next(s for s in call("military.squads")["data"]["squads"] if s["id"] == sid).get("order")

    x, y = find_spot(3, 3)
    post = {"x": x + 1, "y": y + 1, "z": ov_z()}
    call("military.station", dict(post, squad_id=sid))
    assert order() == {"type": "station", "pos": post}, order()
    assert call("fort.attention")["data"]["squad_orders"][0]["squad_id"] == sid
    def where():
        return next(u for u in call("units.list", {"limit": 100})["data"]["units"] if u["id"] == soldier)["position"]

    def there():   # the soldier walks to the post
        at = where()
        return at["z"] == post["z"] and max(abs(at["x"] - post["x"]), abs(at["y"] - post["y"])) <= 3

    assert play(there, 6000), f"soldier {soldier} at {where()}, never reached {post}"

    # a post ringed by deep water: the soldier can't get there dry, and is warned of it
    ring = [(post["x"] + i, post["y"] + j) for i in (-1, 0, 1) for j in (-1, 0, 1) if i or j]

    def water(t, depth):
        lua_line(f"local d=dfhack.maps.getTileFlags({t[0]},{t[1]},{post['z']}); d.flow_size={depth}; "
                 "d.liquid_type=df.tile_liquid.Water; print('ok')")

    dry = call("military.station", dict(post, squad_id=sid))
    assert "DROWNING" not in str(dry.get("warnings")), dry
    try:
        for t in ring:
            water(t, 5)
        wet = call("military.station", dict(post, squad_id=sid))
        assert "DROWNING RISK" in str(wet["warnings"]) and "5/7" in str(wet["warnings"]), wet
    finally:
        for t in ring:
            water(t, 0)

    said = call("military.kill", {"squad_id": sid, "unit_id": citizens[0]["id"]}, expect_ok=False)
    assert "your own" in said["error"], said
    call("military.kill", {"squad_id": sid, "unit_id": 99999999}, expect_ok=False)
    # the smallest one: the soldier may be unarmed, and runs from a big animal
    pet = int(lua_line("local best for _,u in ipairs(df.global.world.units.active) do if dfhack.units.isAlive(u) and "
                       "dfhack.units.isTame(u) and dfhack.units.isFortControlled(u) and dfhack.units.isAnimal(u) "
                       "and (not best or u.body.size_info.size_cur < best.body.size_info.size_cur) "
                       "then best=u end end print(best.id)"))
    said = call("military.kill", {"squad_id": sid, "unit_id": pet}, expect_ok=False)
    assert "own animals" in said["error"], said
    # turned wild (a test-only edit), the same animal is a fair target and the soldier goes for it.
    # A timid dwarf with no training runs from it instead, so (test-only) give this one Discipline.
    lua_line(f"require('utils').insert_or_update(df.unit.find({soldier}).status.current_soul.skills, "
             "{new=true, id=df.job_skill.DISCIPLINE, rating=5}, 'id'); print('ok')")
    lua_line(f"local u=df.unit.find({pet}); u.flags1.tame=false; u.civ_id=-1; "
             "u.training_level=df.animal_training_level.WildUntamed; print('ok')")
    given = call("military.kill", {"squad_id": sid, "unit_id": pet})["data"]["order"]
    assert given["type"] == "kill" and given["targets"][0]["unit_id"] == pet, given
    for _ in range(20):
        cli([DFCTL, "--profile", PROFILE, "--no-log", "--wait", "core.pulse", "ticks=50",
                        "seconds=5", "bail_on_notice=false"], capture_output=True, check=True)
        goal = lua_line(f"local g=df.unit.find({soldier}).path.goal; print(df.unit_path_goal[g])")
        # walking over, charging, or already there and landing blows
        if goal in ("ChaseOpponent", "ChaseOpponentFlood", "ChargeAttack") or lua_line(
                f"local u=df.unit.find({pet}); print(dfhack.units.isDead(u) or #u.body.wounds > 0)") == "true":
            break
    else:
        raise AssertionError(f"soldier {soldier} never went after {pet}: {goal}")
    assert call("military.cancel_orders", {"squad_id": sid})["data"]["cancelled"] == 1
    assert order() is None and not call("fort.attention")["data"]["squad_orders"]
    heal_citizens()


def test_animals():
    """units.animals lists the fort's animals; slaughter marks and pastures can be set and undone."""
    listed = call("units.animals")["data"]
    assert listed["count"] == len(listed["animals"]) > 0 and listed["by_species"], listed
    beast = next(a for a in listed["animals"] if a["tame"] and not a.get("pet"))

    def row():
        return next(a for a in call("units.animals")["data"]["animals"] if a["id"] == beast["id"])

    citizen = call("units.list", {"limit": 1})["data"]["units"][0]["id"]
    call("units.set_slaughter", {"unit_id": citizen}, expect_ok=False)
    # the game offers no way to butcher a pet, so neither may we
    call("test.set_pet", {"id": beast["id"], "owner": citizen})
    try:
        refused = call("units.set_slaughter", {"unit_id": beast["id"]}, expect_ok=False)
        assert "pet" in refused["error"] and not row().get("slaughter"), refused
    finally:
        call("test.set_pet", {"id": beast["id"]})
    call("units.set_slaughter", {"unit_ids": [beast["id"]]})
    assert row()["slaughter"] is True
    call("units.set_slaughter", {"unit_id": beast["id"], "enabled": False})
    assert not row().get("slaughter")

    x, y = find_spot(4, 4)
    pens = [call("zone.create", {"type": "Pen", "x": x + dx, "y": y, "z": ov_z(), "width": 2,
                                 "height": 2})["data"]["id"] for dx in (0, 2)]
    try:
        def zone(i):
            return next(z for z in call("zone.list")["data"]["zones"] if z["id"] == i)

        assert zone(pens[0])["active"] is True, zone(pens[0])
        call("zone.set_active", {"id": pens[0], "active": False})
        assert zone(pens[0])["active"] is False and call("fort.attention")["data"]["zones_off"] >= 1
        assert pens[0] in call("zone.set_active", {"all": True})["data"]["changed"]
        assert zone(pens[0])["active"] is True and not call("fort.attention")["data"]["zones_off"]
        call("zone.assign_animal", {"unit_id": citizen, "id": pens[0]}, expect_ok=False)
        for pen in pens:   # moving leaves only the new pasture
            call("zone.assign_animal", {"unit_id": beast["id"], "id": pen})
            assert row()["pasture"] == pen, row()
        assert lua_line(f"print(#df.building.find({pens[0]}).assigned_units .. '/' .. "
                        f"#df.building.find({pens[1]}).assigned_units)") == "0/1"
        assert beast["id"] not in (call("fort.attention")["data"]["unpastured_grazers"] or [])
        call("zone.assign_animal", {"unit_id": beast["id"]})
        assert not row().get("pasture"), row()
    finally:
        for pen in pens:
            call("zone.remove", {"id": pen})


def test_caged_animal_release():
    """A caged animal assigned to a pasture is let out by a dwarf; a cage is never reported as a pasture."""
    def pulse_until(done):
        assert play(done, 12000), "the dwarves did not get to it"

    animals = call("units.animals")["data"]["animals"]
    beast = next(a for a in animals if a["tame"] and not a.get("pet") and not a.get("caged"))

    def row():
        return next(a for a in call("units.animals")["data"]["animals"] if a["id"] == beast["id"])

    stock_materials()
    call("test.create_item", {"item": "CAGE", "material": "PLANT:OAK:WOOD"})
    x, y = find_spot(3, 3)
    cage = call("build.furniture", {"type": "Cage", "x": x + 1, "y": y + 1, "z": ov_z()})["data"]["id"]
    pen = None
    try:
        pulse_until(lambda: lua_line(f"local b=df.building.find({cage}); "
                                     "print(b:getBuildStage()==b:getMaxBuildStage())") == "true")
        # fixture: what assigning an animal on the built cage's screen records
        lua_line(f"local u=df.unit.find({beast['id']}); u.general_refs:insert('#', "
                 f"{{new=df.general_ref_building_civzone_assignedst, building_id={cage}}}); "
                 f"df.building.find({cage}).assigned_units:insert('#', u.id); print('ok')")
        pulse_until(lambda: row().get("caged"))
        assert not row().get("pasture"), row()
        call("zone.assign_animal", {"unit_id": beast["id"]}, expect_ok=False)
        x, y = find_spot(3, 3)
        pen = call("zone.create", {"type": "Pen", "x": x, "y": y, "z": ov_z(), "width": 3,
                                   "height": 3})["data"]["id"]
        call("zone.assign_animal", {"unit_id": beast["id"], "id": pen})
        assert row()["pasture"] == pen
        pulse_until(lambda: not row().get("caged"))
    finally:
        if pen is not None:
            call("zone.assign_animal", {"unit_id": beast["id"]}, expect_ok=not row().get("caged"))
            call("zone.remove", {"id": pen})
        call("build.remove", {"id": cage})


def test_fluid_warning():
    """A dig near water or magma the player can see is refused unless confirmed."""
    x, y = find_spot(7, 3)
    z = ov_z()

    def liquid(depth, kind="Water", hidden="false"):
        lua_line(f"local b=dfhack.maps.getTileBlock({x + 4},{y + 1},{z}); local d=b.designation[{(x + 4) % 16}][{(y + 1) % 16}]; "
                 f"d.flow_size={depth}; d.liquid_type=df.tile_liquid.{kind}; d.hidden={hidden}; print('ok')")

    def dig():
        args = {"mode": "channel", "x": x + 1, "y": y + 1, "z": z, "width": 1, "height": 1, "dry_run": True}
        out = cli([DFCTL, "--profile", PROFILE, "designate.rect", json.dumps(args)]).stdout
        assert json.loads(out)["ok"], out
        return out

    def refused(op, args):
        return call(op, args, expect_ok=False)["error"]

    spot = {"mode": "channel", "x": x + 1, "y": y + 1, "z": z, "width": 1, "height": 1}
    drawing = {"name": "t-wet", "x": x + 4, "y": y + 1, "z": z - 1, "rows": ["."]}   # right under the liquid

    def saved():
        return [p["name"] for p in call("plan.list")["data"]["plans"]]

    for name in set(saved()) & {"t-wet", "t-magma"}:   # drawings outlive a restored test world
        call("plan.drop", {"name": name})
    try:
        assert "NEARBY" not in dig()
        liquid(2)   # shallow water is ignored
        assert "NEARBY" not in dig()
        liquid(3)
        assert "WATER NEARBY" in dig()
        liquid(1, "Magma")   # magma never is
        assert "MAGMA NEARBY" in dig()
        liquid(5)   # three tiles away
        near = dig()
        assert "WATER NEARBY" in near and "5/7" in near and '"changed": 1' in near, near
        tile = {"x1": x + 4, "y1": y + 1, "z1": z, "x2": x + 4, "y2": y + 1, "z2": z}
        found = call("world.scan", {**tile, "find": "liquid"})["data"]
        assert found["counts"].get("liquid") == 1, found   # plain water counts
        liquid(7, "Magma")
        assert "MAGMA NEARBY" in dig()
        drawn = call("world.map", {**tile, "x2": x + 5})["data"]
        magma_row = drawn["rows"][-1]["row"]
        assert "!" in magma_row or "@" in magma_row, drawn   # a dwarf standing there is drawn over it
        plan = call("plan.check", {"name": "t-magma", "x": x + 4, "y": y + 1, "z": z, "rows": ["."]})["data"]
        assert any("magma" in p for p in plan["problems"] + plan["notes"]), plan
        error = refused("designate.rect", spot)
        assert "REFUSED, liquid nearby" in error and "confirm=true" in error, error
        assert not call("designate.progress", {"x1": x + 1, "y1": y + 1, "z1": z,
                                               "x2": x + 1, "y2": y + 1, "z2": z})["data"]["remaining"]
        # under the liquid's level counts too, and a drawing is refused whole
        assert "REFUSED, liquid nearby" in refused("plan.apply", drawing)
        assert "t-wet" not in saved()
        assert call("designate.rect", {**spot, "confirm": True})["data"]["changed"] == 1
        call("designate.rect", {**spot, "mode": "clear"})
        liquid(7, hidden="true")
        assert "NEARBY" not in dig(), "gave away a hidden tile"
    finally:
        liquid(0)


def test_looking_without_lua():
    """What the player sees of dwarves, depth and tiles, so nobody needs raw Lua."""
    u = call("units.list")["data"]["units"][0]
    lua_line(f"local u=df.unit.find({u['id']}); thirst=u.counters2.thirst_timer; u.counters2.thirst_timer=60000; print('ok')")
    try:
        seen = [r for r in call("units.list")["data"]["units"] if r["id"] == u["id"]][0]
        assert "Dehydrated" in seen["conditions"], seen
    finally:
        lua_line(f"df.unit.find({u['id']}).counters2.thirst_timer=thirst; print('ok')")
    p = u["position"]
    there = call("world.reachable", p)["data"]
    assert there["citizens_who_can"] >= 1, there
    box = {"x1": p["x"], "y1": p["y"], "z1": p["z"], "x2": p["x"] + 1, "y2": p["y"] + 1, "z2": p["z"]}
    rows = call("world.tile", box)["data"]["tiles"]
    assert len(rows) == 4 and rows[0]["shape"], rows
    assert call("world.tile", {**box, "count_by": "shape"})["data"]["counts"]
    assert "limit 400" in call("world.tile", {**box, "x2": p["x"] + 30, "y2": p["y"] + 30}, expect_ok=False)["error"]
    lua_line(f"dfhack.maps.getTileFlags({p['x']},{p['y']},{p['z']}).flow_size=3; print('ok')")
    try:
        deep = call("world.map", {**box, "depth": True})["data"]
        assert "3" in deep["rows"][3]["row"] or "@" in deep["rows"][3]["row"], deep
    finally:
        lua_line(f"dfhack.maps.getTileFlags({p['x']},{p['y']},{p['z']}).flow_size=0; print('ok')")


def test_long_reply_tip():
    big = call("items.list", {"limit": 200})
    assert "count_by=" in big.get("tip", ""), list(big)
    assert "tip" not in call("items.list", {"limit": 200, "fields": "id"})


def test_well():
    """A well goes over a hole with water below, not on a floor."""
    stock_materials()
    x, y = find_spot(3, 3)
    z = ov_z()
    open_id = lua_line("print(df.tiletype.OpenSpace)").strip()
    floor_id = lua_line(f"print(dfhack.maps.getTileType({x + 1},{y + 1},{z}))").strip()
    old_below = lua_line(f"print(dfhack.maps.getTileType({x + 1},{y + 1},{z - 1}))").strip()

    def tile(tz, tt, water):
        lua_line(f"local b=dfhack.maps.getTileBlock({x + 1},{y + 1},{tz}); local i,j={(x + 1) % 16},{(y + 1) % 16}; "
                 f"b.tiletype[i][j]={tt}; local d=b.designation[i][j]; d.flow_size={water}; d.liquid_type=false; "
                 "d.hidden=false; print('ok')")

    hole = {"x": x + 1, "y": y + 1, "z": z}
    well = None
    call("test.create_item", {"item": "BLOCKS", "material": "GRANITE", "count": 3})
    for item, mat in (("BUCKET", "PLANT:OAK:WOOD"), ("CHAIN", "INORGANIC:IRON"), ("TRAPPARTS", "INORGANIC:GRANITE")):
        call("test.create_item", {"item": item, "material": mat})
    try:
        on_floor = call("build.well", hole, expect_ok=False)
        assert "mode=channel" in on_floor["error"], on_floor
        assert "mode=channel" in call("build.furniture", {"type": "Well", **hole}, expect_ok=False)["error"]
        tile(z, open_id, 0)
        tile(z - 1, floor_id, 7)
        call("test.create_item", {"item": "TRAPPARTS", "material": "INORGANIC:PLATINUM"})
        well = call("build.well", hole)["data"]
        assert any("platinum" in p["item"] for p in well["parts"]) and len(well["parts"]) == 4, well
        assert well["type"] == "Well" and well["water"]["found"] and well["water"]["depth"] == 7, well
        listed = [b for b in call("build.list", {"type": "Well"})["data"]["buildings"] if b["id"] == well["id"]]
        assert listed and listed[0]["water"]["z"] == z - 1, listed
        built = lambda: next(b for b in call("build.list", {"type": "Well"})["data"]["buildings"]
                             if b["id"] == well["id"])
        assert play(lambda: built()["build_stage"] == built()["max_build_stage"], 6000), built()   # a dwarf builds it
        tile(z - 1, floor_id, 0)
        dry = [b for b in call("build.list", {"type": "Well"})["data"]["buildings"] if b["id"] == well["id"]]
        assert dry[0]["water"]["found"] is False, dry
    finally:
        if well:
            call("build.remove", {"id": well["id"]})
        tile(z, floor_id, 0)
        tile(z - 1, old_below, 0)


def test_remove_construction():
    """Built walls and floors are taken down by a dwarf; unbuilt ones are cancelled."""
    stock_materials()
    x, y = find_spot(5, 3)
    z = ov_z()
    wall, floor, plan = (x, y + 1), (x + 2, y + 1), (x + 4, y + 1)

    def at(tile, **more):
        return {"mode": "remove_construction", "x": tile[0], "y": tile[1], "z": z, "width": 1, "height": 1, **more}

    def exists(tile):
        return lua_line(f"print(dfhack.constructions.findAtTile({tile[0]},{tile[1]},{z}) ~= nil)") == "true"

    def pending(tile):
        return call("designate.progress", {"x1": tile[0], "y1": tile[1], "z1": z,
                                           "x2": tile[0], "y2": tile[1], "z2": z})["data"]["remaining"]

    def water(depth):
        lua_line(f"local b=dfhack.maps.getTileBlock({wall[0] + 1},{wall[1]},{z}); "
                 f"b.designation[{(wall[0] + 1) % 16}][{wall[1] % 16}].flow_size={depth}; print('ok')")

    for tile, kind in ((wall, "Wall"), (floor, "Floor")):
        made = call("build.construction", {"type": kind, "x": tile[0], "y": tile[1], "z": z})["data"]
        call("test.finish_building", {"id": made["id"]})
    early = call("designate.rect", at(wall))["data"]   # no time has passed since it was built
    assert early["changed"] == 0 and any("instant" in r for r in early["skip_reasons"]), early
    assert play(lambda: not call("build.list", {"type": "Construction"})["data"]["buildings"], 100)
    none = call("designate.rect", at((x + 1, y + 1)))["data"]
    assert none["changed"] == 0 and "no construction" in none["skip_reasons"], none

    water(3)
    try:
        dry = cli([DFCTL, "--profile", PROFILE, "designate.rect", json.dumps(at(wall, dry_run=True))])
        assert "WATER OR MAGMA" in dry.stdout, dry.stdout
        assert "REFUSED" in call("designate.rect", at(wall), expect_ok=False)["error"]
    finally:
        water(0)
    assert not pending(wall), "a dry run left a mark"
    assert call("designate.rect", at(wall))["data"]["changed"] == 1
    assert pending(wall)
    assert call("designate.rect", at(wall, mode="clear"))["data"]["changed"] == 1
    assert not pending(wall)

    for tile in (wall, floor):
        assert call("designate.rect", at(tile))["data"]["changed"] == 1, tile
    assert play(lambda: not exists(wall) and not exists(floor), 6000), "not taken down"
    assert not pending(wall) and not pending(floor)

    call("build.construction", {"type": "Wall", "x": plan[0], "y": plan[1], "z": z})
    assert call("designate.rect", at(plan))["data"]["changed"] == 1
    assert play(lambda: not call("build.list", {"type": "Construction"})["data"]["buildings"], 100)
    assert not exists(plan)


def test_screw_pump():
    """A pump is placed from real parts, a dwarf works it, and the water moves."""
    stock_materials()
    x, y = find_spot(3, 6)
    z = ov_z()
    col = x + 1
    pump = {"x": col, "y": y + 2, "z": z, "from": "north"}   # source one down at y+1, outlet y+4

    # a full 1x1 cistern under an open shaft, beside the input tile
    def tile(tz, shape, depth):
        lua_line(f"local b=dfhack.maps.getTileBlock({col},{y + 1},{tz}); local i,j={col}%16,{y + 1}%16; "
                 f"b.tiletype[i][j]=df.tiletype.{shape}; local d=b.designation[i][j]; d.flow_size={depth}; "
                 "d.liquid_type=df.tile_liquid.Water; d.hidden=false; "
                 "dfhack.maps.enableBlockUpdates(b,true,true); print('ok')")

    def built():
        return next(b for b in call("build.list", {"type": "ScrewPump"})["data"]["buildings"] if b["id"] == made)

    def working():
        return any(j["job_type"] == "OperatePump" for j in call("jobs.list", {"limit": 1000})["data"]["jobs"])

    shapes = [lua_line(f"print(df.tiletype[dfhack.maps.getTileType({col},{y + 1},{tz})])") for tz in (z, z - 1)]
    tile(z, "OpenSpace", 0)
    tile(z - 1, "StoneFloor1", 7)
    made = None
    try:
        bad = call("build.screw_pump", {**pump, "from": "up"}, expect_ok=False)
        assert "north" in bad["error"], bad
        call("test.create_item", {"item": "BLOCKS", "material": "GRANITE", "count": 3})   # other sites may claim some
        for item, mat in (("PIPE_SECTION", "PLANT:OAK:WOOD"),
                          ("TRAPCOMP:ITEM_TRAPCOMP_ENORMOUSCORKSCREW", "PLANT:OAK:WOOD")):
            call("test.create_item", {"item": item, "material": mat})
        placed = call("build.screw_pump", pump)["data"]
        made = placed["id"]
        assert placed["from"] == "north" and placed["source"]["depth"] == 7, placed
        assert placed["output"]["y"] == y + 3 and placed["outlet"]["y"] == y + 4, placed
        early = call("build.pump", {"id": made, "manual": True}, expect_ok=False)
        assert "fully built" in early["error"], early
        assert play(lambda: built()["build_stage"] == built()["max_build_stage"], 6000), built()
        call("build.pump", {"id": made}, expect_ok=False)
        on = call("build.pump", {"id": made, "manual": True})["data"]
        assert on["pump_manually"] and not on["was_manual"], on
        assert play(lambda: built()["outlet"].get("depth", 0) > 0, 6000), built()
        off = call("build.pump", {"id": made, "manual": False})["data"]
        assert off["was_manual"] and not off["pump_manually"], off
        assert play(lambda: not working(), 3000), "the Operate Pump job stayed after manual=false"
    finally:
        if made is not None:
            call("build.remove", {"id": made})
        for tz, shape in zip((z, z - 1), shapes):
            tile(tz, shape, 0)
        # what was pumped out spreads; later tests expect dry ground
        lua_line(f"for x={x - 2},{x + 4} do for y={y - 2},{y + 8} do local b=dfhack.maps.getTileBlock(x,y,{z}); "
                 "b.designation[x%16][y%16].flow_size=0 end end; print('ok')")


def test_plan_walls():
    """W and F are checked and built from a drawing; walls that would shut someone in are faulted."""
    stock_materials()
    x, y = find_spot(7, 7)
    z = ov_z()

    def check(rows):
        return call("plan.check", {"name": "t-walls", "x": x, "y": y, "z": z, "rows": rows})["data"]

    ring = ["#######", "#WWWWW#", "#W...W#", "#W...W#", "#W...W#", "#WWFWW#", "#######"]
    shut = check(ring)
    assert any("no way out" in p for p in shut["problems"]), shut
    assert shut["walls_left"] == 16, shut
    call("plan.apply", {"name": "t-walls", "x": x, "y": y, "z": z, "rows": ring}, expect_ok=False)
    for gap in (["#######", "#WWWWW#", "#W...W#", "#W...W#", "#W...W#", "#WW.WW#", "#######"],
                ["#######", "#WWWWW#", "#W...W#", "#W.>.W#", "#W...W#", "#WWFWW#", "#######"]):
        open_ = check(gap)
        assert not any("no way out" in p for p in open_["problems"]), open_
    try:
        made = call("plan.apply", {"name": "t-walls", "x": x, "y": y, "z": z, "rows": ["#W", "#F"]})["data"]
        assert made["placed"] == 2 and not made["done"], made
        assert "t-walls" in [p["name"] for p in call("plan.list")["data"]["plans"]]
        assert "autosave" not in lua_line(
            "for _,f in ipairs(dfhack.filesystem.listdir('/opt/df-run/plans')) do "
            "if f:find('t%-walls') then print((f:gsub(' ', '_'))) end end")
    finally:
        for b in call("build.list", {"type": "Construction"})["data"]["buildings"]:
            if b["pos"]["x"] == x + 1 and b["pos"]["y"] in (y, y + 1):
                call("build.remove", {"id": b["id"]})
        call("plan.drop", {"name": "t-walls"})


def test_glass_husbandry_archery():
    """Glass, animal and archery jobs are listed; their orders and zones are set and refused as they should be."""
    stock_materials()
    stock_materials()
    built = []

    def shop(op, kind):
        x, y = find_spot(3, 3)
        made = call(op, {"type": kind, "x": x, "y": y, "z": ov_z()})["data"]["id"]
        built.append(made)
        call("test.finish_building", {"id": made})
        return made

    def jobs(building):
        return {j["name"] for j in call("workshop.list_jobs", {"building_id": building})["data"]["jobs"]}

    try:
        for op, kind, wanted in (
                ("build.workshop", "GlassFurnace", {"collect sand", "make raw green glass", "make green glass door",
                                                   "make clear glass window", "make crystal glass table"}),
                ("build.workshop", "Farmers", {"milk creature", "shear creature", "make cheese", "spin thread"}),
                ("build.workshop", "Craftsdwarfs", {"make wooden bolts", "make bone bolts", "make rock nest box",
                                                    "make rock hive", "make bone crafts",
                                                    "make wooden nest box", "make wooden hive"}),
                ("build.workshop", "Bowyers", {"make wooden crossbow", "make bone crossbow"}),
                ("build.workshop", "Jewelers", {"cut gems", "polish stones",
                                                "encrust finished goods with gems"})):
            made = shop(op, kind)
            assert wanted <= jobs(made), (kind, wanted - jobs(made))
            if kind == "GlassFurnace":
                call("test.create_item", {"item": "BAR", "material": "COAL:CHARCOAL", "count": 2})
                lua_line("local u=dfhack.units.getCitizens()[1]; local s=dfhack.matinfo.find('INORGANIC:SAND_TAN'); "
                         "local c=dfhack.matinfo.find('PLANT:GRASS_TAIL_PIG:THREAD'); "
                         "local bag=dfhack.items.createItem(u,df.item_type.BAG,-1,c.type,c.index)[1]; "
                         "local sand=dfhack.items.createItem(u,df.item_type.POWDER_MISC,-1,s.type,s.index)[1]; "
                         "print(dfhack.items.moveToContainer(sand,bag))")
                ready = call("workshop.preflight", {"building_id": made, "job": "make green glass door"})["data"]
                assert ready["ready"], ready
            if kind == "Farmers":
                farmers = made
            if kind == "Craftsdwarfs":
                lost = call("workshop.add_job", {"building_id": farmers, "job": "make nest box"}, expect_ok=False)
                assert f'"make wooden nest box" at building_id={made}' in lost["error"], lost
                call("test.create_item", {"item": "WOOD", "material": "PLANT:OAK:WOOD", "count": 2})
                boxes = lambda: int(lua_line(
                    "local n=0; for _,i in ipairs(df.global.world.items.other.TOOL) do "
                    "if i.subtype.id=='ITEM_TOOL_NEST_BOX' and dfhack.matinfo.decode(i).material.flags.WOOD "
                    "then n=n+1 end end; print(n)"))
                before = boxes()
                call("workshop.add_job", {"building_id": made, "job": "make wooden nest box"})
                assert play(lambda: boxes() > before, 6000), jobs(made)   # a dwarf makes it
            if kind == "Jewelers":
                call("test.create_item", {"item": "BOULDER", "material": "INORGANIC:GRANITE", "count": 2})
                polished = lambda: int(lua_line(
                    "local n=0; for _,i in ipairs(df.global.world.items.other.SMALLGEM) do "
                    "if dfhack.matinfo.decode(i).material.flags.IS_STONE then n=n+1 end end; print(n)"))
                before = polished()
                call("workshop.add_job", {"building_id": made, "job": "polish stones"})
                assert play(lambda: polished() > before, 6000), "no stone was polished"
                # a setter can practise on what was polished
                call("test.create_item", {"item": "FIGURINE", "material": "INORGANIC:GRANITE"})
                decorated = lambda: int(lua_line(
                    "local n=0; for _,i in ipairs(df.global.world.items.other.IN_PLAY) do "
                    "local ok,m=pcall(function() return #i.improvements end); if ok then n=n+m end end; print(n)"))
                before = decorated()
                call("workshop.add_job", {"building_id": made, "job": "encrust finished goods with gems"})
                assert play(lambda: decorated() > before, 6000), "nothing was set with the stone"
    finally:
        for made in built:
            call("build.remove", {"id": made})

    animals = call("units.animals")["data"]["animals"]
    beast = next(a for a in animals if a["tame"] and not a.get("pet"))
    female = next(a for a in animals if a["sex"] == "female")

    def row(unit):
        return next(a for a in call("units.animals")["data"]["animals"] if a["id"] == unit)

    call("units.set_gelding", {"unit_id": female["id"]}, expect_ok=False)
    call("units.set_gelding", {"unit_id": female["id"], "enabled": False})
    call("units.set_adoption", {"unit_id": beast["id"]})
    assert row(beast["id"])["adoption"] is True
    call("units.set_adoption", {"unit_id": beast["id"], "enabled": False})
    assert not row(beast["id"]).get("adoption")
    dog = next((a for a in animals if "war" in (a.get("trainable") or [])), None)
    assert dog, "no animal of the embark can be war trained"
    call("units.set_training", {"unit_id": dog["id"], "train": "war"})
    assert row(dog["id"])["training"] == "war"
    call("units.set_training", {"unit_id": dog["id"], "train": "hunting"})
    assert row(dog["id"])["training"] == "hunting"
    call("units.set_training", {"unit_id": dog["id"], "train": "none"})
    assert not row(dog["id"]).get("training")
    call("units.set_training", {"unit_id": dog["id"], "train": "dance"}, expect_ok=False)

    squads = call("military.squads")["data"]["squads"]
    assert squads, "needs the squad from the military tests"
    sid = squads[0]["id"]
    # whoever takes the commanding post leads the squad; without a leader it gets no ammunition
    if not squads[0]["leader"]:
        free = next(u["id"] for u in call("units.list", {"limit": 100})["data"]["units"]
                    if u["id"] not in {m["unit_id"] for s in squads for m in s["members"]})
        call("nobles.assign", {"position": "MILITIA_COMMANDER", "unit_id": free})
        squads = call("military.squads")["data"]["squads"]
    sid = next(s["id"] for s in squads if s["leader"])
    one = call("military.set_ammo", {"squad_id": sid, "amount": 50, "material": "wood", "training": False})["data"]
    [line] = one["ammo"]
    assert (line["ammo"], line["amount"], line["material"], line["training"]) == ("bolts", 50, "wood", False), one
    two = call("military.set_ammo", {"squad_id": sid, "add": True})["data"]["ammo"]
    assert [a["material"] for a in two] == ["wood", "any"], two
    call("military.set_ammo", {"squad_id": sid, "material": "cheese"}, expect_ok=False)
    assert not call("military.set_ammo", {"squad_id": sid, "clear": True})["data"]["ammo"]

    x, y = find_spot(5, 3)
    z = ov_z()
    call("zone.create", {"type": "ArcheryRange", "x": x, "y": y, "z": z, "width": 5, "height": 1},
         expect_ok=False)
    call("test.create_item", {"item": "TOOL:ITEM_TOOL_HIVE", "material": "INORGANIC:GRANITE", "count": 1})
    hive = call("build.furniture", {"type": "Hive", "x": x + 4, "y": y + 1, "z": z})["data"]["id"]
    call("build.remove", {"id": hive})
    target = call("build.furniture", {"type": "ArcheryTarget", "x": x + 4, "y": y, "z": z})["data"]["id"]
    ranged = call("zone.create", {"type": "ArcheryRange", "x": x, "y": y, "z": z, "width": 5, "height": 1,
                                  "shoot_from": "left"})["data"]["id"]
    sand = call("zone.create", {"type": "SandCollection", "x": x, "y": y + 2, "z": z, "width": 2,
                                "height": 1})
    try:
        assert call("military.assign_barracks", {"squad_id": sid, "building_id": ranged})["data"]["assigned"]
        call("military.assign_barracks", {"squad_id": sid, "building_id": ranged, "train": False})
        call("world.scan", {"x": x, "y": y, "z": z, "radius": 5, "find": "sand"})
        refused = call("designate.rect", {"mode": "fortification", "x": x, "y": y + 1, "z": z,
                                          "width": 1, "height": 1})["data"]
        assert not refused["changed"], refused
    finally:
        for zone in (ranged, sand["data"]["id"]):
            call("zone.remove", {"id": zone})
        call("build.remove", {"id": target})


def test_standing_orders():
    """Each standing order reads and sets as its button's setting."""
    def all_orders():
        return {o["name"]: o for o in call("core.standing_orders")["data"]["orders"]}

    before = all_orders()
    assert len(before) > 40 and all(o["setting"] in o["choices"].split("|") for o in before.values()), before
    webs = before["auto_collect_webs"]["setting"]
    try:
        r = call("core.set_standing_order", {"name": "auto_collect_webs", "setting": "off"})["data"]
        assert r["before"] == webs and r["setting"] == "off", r
        assert lua_line("print(df.global.standing_orders_auto_collect_webs)") == "0"
        call("core.set_standing_order", {"name": "forbid_own_dead", "setting": "sieges"})
        assert lua_line("print(df.global.standing_orders_forbid_own_dead)") == "2"
    finally:
        for name in ("auto_collect_webs", "forbid_own_dead"):
            call("core.set_standing_order", {"name": name, "setting": before[name]["setting"]})
    call("core.set_standing_order", {"name": "auto_collect_webs", "setting": "maybe"}, expect_ok=False)
    call("core.set_standing_order", {"name": "nonsense", "setting": "on"}, expect_ok=False)


def test_tool_work_detail():
    """Joining the Miners detail gets a dwarf a pick, and leaving it gives the pick back."""
    def claimed():
        return {c["unit_id"] for c in call("fort.vitals")["data"]["work_equipment"]["claims"] or []}

    def run_until(done):
        assert play(done, 12000), f"claims: {claimed()}"

    who = next(u["id"] for u in call("units.list", {"limit": 100})["data"]["units"] if u["id"] not in claimed())
    call("test.create_item", {"item": "WEAPON", "subtype": "ITEM_WEAPON_PICK", "material": "INORGANIC:IRON", "count": 1})
    call("units.assign_work_detail", {"detail": "Miners", "unit_id": who})
    try:
        run_until(lambda: who in claimed())
    finally:
        call("units.assign_work_detail", {"detail": "Miners", "unit_id": who, "enabled": False})
        call("units.set_labor", {"id": who, "labors": "MINE", "enabled": False})
    run_until(lambda: who not in claimed())


def test_dedicate():
    """A dedicated dwarf does only their work details' jobs, and can be released."""
    taken = {i for d in call("units.work_details")["data"]["work_details"] for i in d["assigned_units"] or []}
    who = next(u["id"] for u in call("units.list", {"limit": 100})["data"]["units"] if u["id"] not in taken)

    def labors():
        return lua_line(f"local u=df.unit.find({who}) local t={{}} for i=0,#u.status.labors-1 do "
                        "if u.status.labors[i] then t[#t+1]=df.unit_labor[i] end end print(','..table.concat(t,','))")

    def detail(on):
        call("units.assign_work_detail", {"detail": "Planters", "unit_id": who, "enabled": on})

    r = call("units.set_dedicated", {"unit_id": who}, expect_ok=False)
    assert "no work detail" in r["error"], r
    detail(True)
    try:
        r = call("units.set_dedicated", {"unit_id": who})["data"]
        assert r["dedicated"] and r["work_details"] == ["Planters"], r
        assert labors() == ",PLANT", labors()
        call("core.pulse", {"ticks": 100, "bail_on_notice": False})
        pulse_over()
        call("core.pause")
        assert labors() == ",PLANT", "the game gave labors back: " + labors()
        assert call("units.detail", {"id": who})["data"]["dedicated"] is True
    finally:
        r = call("units.set_dedicated", {"unit_id": who, "enabled": False})["data"]
        detail(False)
    assert "HAUL_STONE" in r["labors_enabled"], r
    assert "dedicated" not in call("units.detail", {"id": who})["data"]


def test_custom_work_detail():
    """A custom detail gives its labors, lets a dwarf specialize, and takes them back."""
    taken = {i for d in call("units.work_details")["data"]["work_details"] for i in d["assigned_units"] or []}
    who = next(u["id"] for u in call("units.list", {"limit": 100})["data"]["units"] if u["id"] not in taken)

    def labors():
        return set(call("units.detail", {"id": who})["data"]["labors"])

    call("units.set_labor", {"id": who, "labors": ["FORGE_WEAPON", "FORGE_ARMOR"], "enabled": False})
    assert "built in" in call("units.delete_work_detail", {"detail": "Miners"}, expect_ok=False)["error"]
    assert "unknown labor" in call("units.create_work_detail", {"name": "Bad", "labors": "NOPE"},
                                   expect_ok=False)["error"]
    made = call("units.create_work_detail", {"name": "Test smiths", "labors": ["FORGE_WEAPON"]})["data"]
    try:
        assert made["mode"] == "OnlySelectedDoesThis" and made["allowed_labors"] == ["FORGE_WEAPON"], made
        assert "taken" in call("units.create_work_detail", {"name": "test smiths", "labors": "BREWER"},
                               expect_ok=False)["error"]
        call("units.assign_work_detail", {"detail": "Test smiths", "unit_id": who})
        call("units.set_dedicated", {"unit_id": who})
        assert "set_dedicated" in call("units.delete_work_detail", {"detail": "Test smiths"}, expect_ok=False)["error"]
        r = call("units.set_work_detail_labors", {"detail": "Test smiths", "labors": "FORGE_ARMOR"})["data"]
        assert r["labors_disabled"] == 1 and labors() == {"FORGE_ARMOR"}, (r, labors())
        call("core.pulse", {"ticks": 100, "bail_on_notice": False})
        pulse_over()
        call("core.pause")
        assert labors() == {"FORGE_ARMOR"}, labors()
    finally:
        call("units.set_dedicated", {"unit_id": who, "enabled": False})
        gone = call("units.delete_work_detail", {"detail": "Test smiths"})["data"]
    assert gone["units"] == [who] and "FORGE_ARMOR" not in labors(), (gone, labors())
    assert "Test smiths" not in [d["name"] for d in call("units.work_details")["data"]["work_details"]]


def test_secure():
    """A walled yard is secure only with its bridge up, and the lever warns who it would shut out."""
    stock_materials()
    x, y = find_spot(7, 7)
    z = ov_z()
    wall = lua_line("print(df.tiletype.StoneWall)").strip()
    ring = [(x + i, y + j) for i in range(1, 6) for j in range(1, 6) if i in (1, 5) or j in (1, 5)]
    door = (x + 3, y + 1)
    old = {}

    def tile(t, tt):
        return lua_line(f"local b=dfhack.maps.getTileBlock({t[0]},{t[1]},{z}); local i,j={t[0] % 16},{t[1] % 16}; "
                        f"print(b.tiletype[i][j]); b.tiletype[i][j]={tt}; "
                        "df.global.world.reindex_pathfinding=true").strip()

    bridge = lever = None
    for t in ring:
        if t != door:
            old[t] = tile(t, wall)
    try:
        bridge = call("build.bridge", {"x": door[0], "y": door[1], "z": z, "width": 1, "height": 1,
                                       "direction": "up"})["data"]["id"]
        lever = call("build.trap", {"type": "Lever", "x": x + 3, "y": y + 4, "z": z})["data"]["id"]
        for i in (bridge, lever):
            call("test.finish_building", {"id": i})
        call("core.pulse", {"ticks": 1, "bail_on_notice": False})
        pulse_over()
        call("core.pause")
        inside = {"x": x + 3, "y": y + 3, "z": z}
        up = call("fort.design_secure", {**inside, "assume_raised": [bridge]})["data"]
        assert up["secure_if_raised"] and up["assumed_raised"] == [bridge] and "way_in" not in up, up
        assert up["bridges_now"] == [{"id": bridge, "raised_now": False}], up
        down = call("fort.design_secure", {**inside, "assume_raised": []})["data"]
        assert not down["secure_if_raised"] and len(down["way_in"]) >= 2, down
        assert "not a built bridge" in call("fort.design_secure", {**inside, "assume_raised": [lever]}, expect_ok=False)["error"]
        call("build.link_lever", {"lever_id": lever, "target_id": bridge})
        linked = lambda: call("fort.design_secure", inside)["data"]
        assert play(lambda: bridge in linked()["assumed_raised"], 12000), linked()
        mine = next(row for row in linked()["levers"] if row["id"] == lever)
        assert mine["inside"] and mine["steps"] >= 1, linked()
        assert "to=raise" in call("build.pull_lever", {"id": lever}, expect_ok=False)["error"]
        low = call("build.pull_lever", {"id": lever, "to": "lower"})["data"]
        assert not low["queued"] and low["note"] == "already lowered", low
        refused = call("build.pull_lever", {"id": lever, "to": "raise"}, expect_ok=False)
        assert "shut away" in refused["error"] and "risk_units=N" in refused["error"], refused
        for wrong in ({"force": True}, {"force": True, "risk_units": 999}, {"risk_units": 1}):
            call("build.pull_lever", {"id": lever, "to": "raise", **wrong}, expect_ok=False)

        def forced():   # the test doesn't parse the names: it tries counts until one matches
            for n in range(1, 60):
                try:
                    return call("build.pull_lever", {"id": lever, "to": "raise", "force": True, "risk_units": n})["data"]
                except AssertionError:
                    pass
            raise AssertionError("no risk_units matched")
        gaps = " | ".join(call("fort.readiness")["data"]["gaps"])
        others = len(call("fort.design_secure", inside)["data"]["assumed_raised"]) > 1
        assert ("only one bridge" in gaps) != others, gaps
        held = call("fort.lockdown")["data"]
        assert any("shut away" in w for w in held["waiting"]), held
        r = forced()
        assert r["queued"] and r["bridges"][0]["will_be_raised"] and not r["bridges"][0]["raised_now"], r
        twice = call("build.pull_lever", {"id": lever, "to": "raise"})["data"]
        assert not twice["queued"] and "under way" in twice["note"], twice
        call("jobs.cancel", {"id": r["job_id"]})
        # an enemy in sight (test-only: a pet marked as an invader) shows the siege and guards the orders
        pet = lua_line("for _,u in ipairs(df.global.world.units.active) do if dfhack.units.isAlive(u) and "
                       "dfhack.units.isVisible(u) and dfhack.units.isAnimal(u) and "
                       "dfhack.maps.getWalkableGroup(xyz2pos(dfhack.units.getPosition(u)))>0 then print(u.id) break end end").strip()
        was = lua_line(f"local u=df.unit.find({pet}); print(tostring(u.flags1.active_invader)..','..tostring(u.flags1.tame)"
                       "..','..u.civ_id); u.flags1.active_invader=true; u.flags1.tame=false; u.civ_id=-1").strip().split(",")
        try:
            siege = call("fort.attention")["data"]["siege"]
            assert siege["total"] >= 1 and bridge in [b["id"] for row in siege["bridges"] for b in row["bridges"]], siege
            name = "safe" + uuid.uuid4().hex[:6]
            call("burrow.create", {"name": name})
            try:
                call("burrow.add_rect", {"name": name, "x1": inside["x"], "y1": inside["y"], "z1": z,
                                         "x2": inside["x"], "y2": inside["y"], "z2": z})
                call("burrow.civalert", {"name": name, "active": True})
                assert "enemies are in sight" in call("burrow.civalert", {"active": False}, expect_ok=False)["error"]
                call("burrow.civalert", {"active": False, "confirm": True})
            finally:
                call("burrow.remove", {"name": name})
            up = forced()
            assert "enemies are in sight" in call("build.pull_lever", {"id": lever, "to": "lower"}, expect_ok=False)["error"]
            call("jobs.cancel", {"id": up["job_id"]})
            if not call("military.squads")["data"]["squads"]:   # a fresh test world has none
                call("military.squad_create", {"name": "Test Guard"})
            squad = call("military.squads")["data"]["squads"][0]
            if not squad["members"]:
                citizen = call("units.list", {"limit": 100})["data"]["units"][-1]["id"]
                call("military.assign", {"unit_id": citizen, "squad_id": squad["id"]})
            at = lua_line(f"local x,y,z=dfhack.units.getPosition(df.unit.find({pet})); print(x..','..y..','..z)").split(",")
            post = {"squad_id": squad["id"], "x": int(at[0]), "y": int(at[1]), "z": int(at[2])}
            bare = [u["id"] for u in call("fort.attention")["data"]["soldiers_missing_gear"] or []]
            members = next(s for s in call("military.squads")["data"]["squads"] if s["id"] == squad["id"])["members"]
            if any(m["unit_id"] in bare for m in members):
                assert "ill-equipped" in call("military.station", post, expect_ok=False)["error"]
            call("military.station", dict(post, confirm=True))
            call("military.cancel_orders", {"squad_id": squad["id"]})
        finally:
            lua_line(f"local u=df.unit.find({pet}); u.flags1.active_invader={was[0]}; u.flags1.tame={was[1]}; "
                     f"u.civ_id={was[2]}; print('ok')")
    finally:
        for i in (lever, bridge):
            if i is not None:
                call("build.remove", {"id": i})
        for t, tt in old.items():
            tile(t, tt)


def test_statue_blocks_the_way():
    """A statue is refused where it would seal a tile off, and allowed against a wall."""
    stock_materials()
    x, y = find_spot(5, 5)
    z = ov_z()
    wall = lua_line("print(df.tiletype.StoneWall)").strip()
    old = {}
    try:
        # a dead end one wide: walls on both sides and across the far end
        for tx, ty in [(x + i, y + j) for i in range(0, 5) for j in (1, 3)] + [(x + 4, y + 2)]:
            old[(tx, ty)] = lua_line(
                f"local b=dfhack.maps.getTileBlock({tx},{ty},{z}); local i,j={tx % 16},{ty % 16}; "
                f"print(b.tiletype[i][j]); b.tiletype[i][j]={wall}; df.global.world.reindex_pathfinding=true").strip()
        call("test.create_item", {"item": "STATUE", "material": "INORGANIC:GRANITE"})
        call("core.pulse", {"ticks": 1, "bail_on_notice": False})
        pulse_over()
        call("core.pause")
        r = call("build.furniture", {"type": "Statue", "x": x + 2, "y": y + 2, "z": z}, expect_ok=False)
        assert "cut off" in r["error"], r
        made = call("build.furniture", {"type": "Statue", "x": x + 2, "y": y + 4, "z": z})["data"]
        call("build.remove", {"id": made["id"]})
    finally:
        for (tx, ty), tt in old.items():
            lua_line(f"local b=dfhack.maps.getTileBlock({tx},{ty},{z}); b.tiletype[{tx % 16}][{ty % 16}]={tt}; "
                     "df.global.world.reindex_pathfinding=true; print('ok')")


def test_thoughts():
    r = call("fort.thoughts", {"limit": 3})["data"]
    for side in ("lifting", "lowering"):
        rows = r[side] or []
        assert len(rows) <= 3, r
        for row in rows:
            assert row["thought"] and "[" not in row["thought"] and 1 <= row["dwarves"] <= row["times"], row
    assert r["lifting"], "a fort with citizens has had some good thought this season"


def test_theft_and_seed_warnings():
    """fort.attention names visible thieving creatures and crops with no seed left."""
    def attention():
        return call("fort.attention")["data"]

    pet = lua_line("for _,u in ipairs(df.global.world.units.active) do if dfhack.units.isAlive(u) and "
                   "dfhack.units.isVisible(u) and not dfhack.units.isCitizen(u) then print(u.id) break end end").strip()
    assert pet, "no visible non-citizen on the map"
    flip = (f"local u=df.unit.find({pet}); local f=df.creature_raw.find(u.race).caste[u.caste].flags; "
            "local tame,was=u.flags1.tame,f.CURIOUS_BEAST_ITEM; ")
    old = lua_line(flip + "u.flags1.tame=false; f.CURIOUS_BEAST_ITEM=true; print(tostring(tame)..','..tostring(was))").split(",")
    try:
        assert int(pet) in [t["id"] for t in attention()["thieves"]], attention()["thieves"]
    finally:
        lua_line(flip + f"u.flags1.tame={old[0]}; f.CURIOUS_BEAST_ITEM={old[1]}; print('ok')")

    x, y = find_spot(3, 3)
    plot = call("build.farm_plot", {"x": x, "y": y, "z": ov_z()})["data"]["id"]
    try:
        call("test.finish_building", {"id": plot})
        # a crop nothing in stock can seed, set straight on the plot
        name = lua_line(f"local b=df.building.find({plot}); local have={{}} for _,it in ipairs("
                        "df.global.world.items.other.SEEDS) do have[it.mat_index]=true end "
                        "for i,p in ipairs(df.global.world.raws.plants.all) do if not have[i] then "
                        "b.plant_id[df.global.cur_season]=i; print((p.name:gsub(' ','_'))) break end end").replace("_", " ")
        row = [s for s in attention()["seedless"] if s["crop"] == name]
        assert row and row[0]["seeds"] == 0 and row[0]["tiles"] >= 9, attention()["seedless"]
    finally:
        call("build.remove", {"id": plot})

    # a refuse pile is named once items cover 80% of it (4 of these 4, not 3)
    x, y = find_spot(2, 2)
    pile = call("stockpile.create", {"x": x, "y": y, "z": ov_z(), "width": 2, "height": 2,
                                     "categories": ["refuse"]})["data"]["id"]
    away = call("units.list", {"limit": 1})["data"]["units"][0]["position"]
    try:
        full = lambda: [r for r in attention()["full_refuse"] or [] if r["id"] == pile]
        # an earlier run may have left things on this floor
        for item in call("stockpile.contents", {"id": pile})["data"]["items"] or []:
            call("test.move_item", {"id": item["id"], **away})
        made = [call("test.create_item", {"item": "BOULDER", "material": "INORGANIC:GRANITE"})["data"]
                for _ in range(4)]
        ids = [i for m in made for i in m["ids"]]
        for n, item in enumerate(ids):
            assert bool(full()) == (n >= 4), (n, full())
            call("test.move_item", {"id": item, "x": x + n % 2, "y": y + n // 2, "z": ov_z()})
        assert full() == [{"id": pile, "used": 4, "tiles": 4}], full()
        for item in ids:
            call("test.move_item", {"id": item, **away})
    finally:
        call("stockpile.remove", {"id": pile})


def test_agent_note():
    """The note is kept with the fort, and the overlay draws it on the map."""
    leave_menus()
    lua_line("dfhack.run_command('overlay','rescan'); dfhack.run_command('overlay','enable','agent-note.note'); print('ok')")
    note = call("ui.agent_note", {"goal": "Zweibeds before winter", "doing": "dig; build Still"})["data"]
    assert note["goal_age_days"] == 0 and note["doing"] == "dig; build Still", note
    assert call("ui.agent_note")["data"]["goal"] == "Zweibeds before winter"

    def screen(with_note: bool) -> str:
        def look():
            text = "\n".join(call("ui.text")["data"]["lines"])
            return text if ("Zweibeds" in text) == with_note else None
        return wait_until(look, f"the overlay never {'showed' if with_note else 'dropped'} the note")

    shown = screen(True)
    assert "Zweibeds before winter" in shown and "Now: dig; build Still" in shown, shown[:1500]
    call("ui.agent_note", {"goal": "", "doing": ""})
    screen(False)


def test_military_uniform_and_equip():
    squads = call("military.squads")["data"]["squads"]
    if not squads:
        call("military.squad_create", {"name": "Test Guard"})
        squads = call("military.squads")["data"]["squads"]
    assert squads, "no squad available for uniform test"
    sid = squads[0]["id"]
    members = {m["unit_id"] for m in squads[0]["members"]}
    added = None
    if not members:
        citizens = call("units.list", {"limit": 20})["data"]["units"]
        candidate = next((u["id"] for u in citizens if u["id"] not in members), None)
        assert candidate is not None, "no citizen to assign"
        call("military.assign", {"unit_id": candidate, "squad_id": sid})
        added = candidate
    squad = next(s for s in call("military.squads")["data"]["squads"] if s["id"] == sid)
    assert squad["members"], squad
    mid = squad["members"][0]["unit_id"]
    # The report and the hand-out: nothing twice, nothing another soldier holds.
    call("military.set_uniform", {"squad_id": sid, "template_id": 1, "weapon_subtype": "battle axe"})
    call("test.create_item", {"item": "WEAPON", "material": "IRON", "subtype": 2, "count": 1})
    call("test.create_item", {"item": "HELM", "material": "IRON", "subtype": 0, "count": 1})
    rows = call("military.gear_report", {"squad_id": sid})["data"]["soldiers"]
    picks = [p["item_id"] for row in rows for p in row["picks"] or []]
    assert picks and len(picks) == len(set(picks)), rows
    done = call("military.auto_equip", {"squad_id": sid})["data"]
    assert done["assigned"] == len(picks) and not done["failed"], done
    assert call("military.auto_equip", {"squad_id": sid})["data"]["assigned"] == 0
    # what is still missing is suggested in steel once there is a bar of it
    before = call("military.auto_equip", {"squad_id": sid})["data"]["suggested_orders"] or []
    assert all(o.endswith("INORGANIC:IRON") for o in before), before
    call("test.create_item", {"item": "BAR", "material": "INORGANIC:STEEL"})
    after = call("military.auto_equip", {"squad_id": sid})["data"]["suggested_orders"] or []
    assert after and all(o.endswith("INORGANIC:STEEL") for o in after), (before, after)
    steel = call("items.steel")["data"]
    call("test.create_item", {"item": "BOULDER", "material": "INORGANIC:CALCITE"})
    assert call("items.steel")["data"]["flux_boulders"] == steel["flux_boulders"] + 1, steel
    # Create one armor piece for the equip test.
    call("test.create_item", {"item": "ARMOR", "material": "IRON", "subtype": 1, "count": 1})
    armors = call("items.list", {"type": "ARMOR", "name": "iron mail shirt", "limit": 500})["data"]["items"]
    assert armors, "test armor item not found"
    armor_id = max(i["id"] for i in armors)
    # Bad input is loud.
    assert call("military.set_uniform", {"squad_id": sid, "template": "No Such Template"}, expect_ok=False)["ok"] is False
    assert call("military.set_uniform", {"squad_id": sid, "template_id": 1, "weapon_subtype": "spoon"}, expect_ok=False)["ok"] is False
    assert call("military.set_uniform", {"squad_id": sid}, expect_ok=False)["ok"] is False
    # Assign the metal-armor template, locking the squad weapon to battle axe.
    r = call("military.set_uniform", {"squad_id": sid, "template_id": 1, "weapon_subtype": "battle axe"})["data"]
    assert r["positions_updated"] >= 1 and r["weapon_subtype"] == 1, r
    # templates ask for metal; a wooden shield has to be asked for
    call("military.set_uniform", {"squad_id": sid, "template_id": 1, "shield_material": "wool"}, expect_ok=False)
    call("military.set_uniform", {"squad_id": sid, "template_id": 1, "weapon_subtype": "battle axe",
                                  "shield_material": "wood"})
    wooden = call("test.create_item", {"item": "SHIELD:ITEM_SHIELD_SHIELD", "material": "PLANT:OAK:WOOD"})["data"]
    shield_id = wooden["ids"][0]
    assert call("military.equip", {"unit_id": mid, "item_id": shield_id})["data"]["equipped"]
    call("military.set_uniform", {"squad_id": sid, "template_id": 1, "weapon_subtype": "battle axe"})
    refused = call("military.equip", {"unit_id": mid, "item_id": shield_id}, expect_ok=False)
    assert "shield_material" in refused["error"], refused
    sq = next(s for s in call("military.squads")["data"]["squads"] if s["id"] == sid)
    mem = next(m for m in sq["members"] if m["unit_id"] == mid)
    assert mem.get("uniform"), mem
    slots = {s["slot"]: s for s in mem["uniform"]["slots"]}
    assert 0 in slots and 6 in slots, slots
    weapon_spec = slots[6]["specs"][0]
    assert weapon_spec["item_type"] == "WEAPON" and weapon_spec["item_subtype"] == 1, weapon_spec
    assert weapon_spec["indiv_choice"] == {"any": False, "melee": False, "ranged": False}, weapon_spec
    # Assign the specific armor item.
    e = call("military.equip", {"unit_id": mid, "item_id": armor_id})["data"]
    assert e["equipped"] is True and e["slot"] == 0 and armor_id in e["assigned"], e
    sq2 = next(s for s in call("military.squads")["data"]["squads"] if s["id"] == sid)
    mem2 = next(m for m in sq2["members"] if m["unit_id"] == mid)
    slots2 = {s["slot"]: s for s in mem2["uniform"]["slots"]}
    assert armor_id in slots2[0]["specs"][0]["assigned"], slots2[0]
    assert armor_id in mem2["uniform"]["assigned_items"], mem2["uniform"]
    # Re-assigning the same item is idempotent; bad targets fail loudly.
    e2 = call("military.equip", {"unit_id": mid, "item_id": armor_id})["data"]
    assert e2.get("already") is True, e2
    assert call("military.equip", {"unit_id": mid, "item_id": 999999999}, expect_ok=False)["ok"] is False
    assert call("military.equip", {"unit_id": 999999999, "item_id": armor_id}, expect_ok=False)["ok"] is False
    # A second soldier must not be handed what the first one holds, not even
    # after the game has had time to equip them.
    def held():
        sq = next(s for s in call("military.squads")["data"]["squads"] if s["id"] == sid)
        return {m["unit_id"]: {i for slot in (m.get("uniform") or {}).get("slots", [])
                               for spec in slot["specs"] for i in spec["assigned"]}
                for m in sq["members"]}
    other = next(u["id"] for u in call("units.list", {"limit": 20})["data"]["units"]
                 if u["id"] not in held() and u.get("squad_id") is None)
    call("military.assign", {"unit_id": other, "squad_id": sid})
    call("military.set_uniform", {"squad_id": sid, "template_id": 1, "weapon_subtype": "battle axe"})
    assert not any(held().values()), held()  # reapplying hands everything back first
    def play_until(done) -> None:
        for _ in range(12):
            call("core.pulse", {"seconds": 5})
            pulse_over()
            if done(held()):
                return

    play_until(lambda g: any(g.values()))
    gear = held()
    assert any(gear.values()) and not (gear[mid] & gear[other]), gear  # the fort has few items
    call("military.equip", {"unit_id": mid, "item_id": armor_id})
    play_until(lambda g: armor_id in g[mid])
    gear = held()
    assert armor_id in gear[mid] and not (gear[mid] & gear[other]), gear
    # Leaving the squad frees the gear for someone else.
    call("military.unassign", {"unit_id": mid})
    call("military.equip", {"unit_id": other, "item_id": armor_id, "replace": True})
    call("military.unassign", {"unit_id": other})
    call("military.assign", {"unit_id": mid, "squad_id": sid})
    call("military.equip", {"unit_id": mid, "item_id": armor_id})
    # Gear upgrade: replace=true swaps the slot's assigned items.
    call("test.create_item", {"item": "ARMOR", "material": "IRON", "subtype": 1, "count": 1})
    armors2 = call("items.list", {"type": "ARMOR", "name": "iron mail shirt", "limit": 500})["data"]["items"]
    armor2_id = max(i["id"] for i in armors2)
    assert armor2_id != armor_id, (armor_id, armor2_id)
    er = call("military.equip", {"unit_id": mid, "item_id": armor2_id, "replace": True})["data"]
    assert er["assigned"] == [armor2_id] and armor_id in er["removed"], er
    assert call("military.equip", {"unit_id": mid, "item_id": armor_id, "replace": "maybe"}, expect_ok=False)["ok"] is False
    # Clear the uniform and confirm the assigned items are gone.
    c = call("military.set_uniform", {"squad_id": sid, "clear": True})["data"]
    assert c["cleared"] >= 1, c
    sq3 = next(s for s in call("military.squads")["data"]["squads"] if s["id"] == sid)
    mem3 = next(m for m in sq3["members"] if m["unit_id"] == mid)
    assert mem3["uniform"]["slots"] == [] and mem3["uniform"]["assigned_items"] == [], mem3["uniform"]
    assert call("military.equip", {"unit_id": mid, "item_id": armor_id}, expect_ok=False)["ok"] is False
    if added is not None:
        call("military.unassign", {"unit_id": added})

def test_fort_vitals():
    v = call("fort.vitals")["data"]
    assert v["fort"] and v["date"] and v["population"]["alive"] > 0, v
    assert "median_category" in v["happiness"] and isinstance(v["happiness"]["categories"], dict), v["happiness"]
    assert "built" in v["beds"] and "shortfall" in v["beds"], v["beds"]
    for k in ("drinks_items", "drinks_units", "plants_units", "empty_food_containers",
              "wood", "free_logs", "boulders", "mechanisms", "finished_goods", "meals_units",
              "food_units_total", "trader_items_excluded"):
        assert k in v["supplies"] and isinstance(v["supplies"][k], (int, float)), (k, v["supplies"])
    assert v["supplies"].get("own_only") is True, v["supplies"]
    assert v["supplies"]["free_logs"] <= v["supplies"]["wood"], v["supplies"]
    if v["supplies"]["free_logs"] < 20:
        assert any("low free wood supply" in w for w in v["warnings"]), v["warnings"]
    assert "jobs_total" in v["operations"] and "idle_citizens" in v["operations"], v["operations"]
    assert "plots" in v.get("farms", {}) and "planting_jobs" in v["farms"], v.get("farms")
    assert isinstance(v.get("labor_coverage"), dict) and "BUILD_CONSTRUCTION" in v["labor_coverage"], v.get("labor_coverage")
    assert isinstance(v.get("warnings"), list), v.get("warnings")
    we = v.get("work_equipment")
    assert isinstance(we, dict) and isinstance(we.get("claims"), list), we
    assert isinstance(we.get("burrowed_units"), list), we
    assert "bridges" in v["defense"] and "levers" in v["defense"], v["defense"]
    tr = v.get("trade")
    assert isinstance(tr, dict), tr
    for k in ("depots", "depot_count", "trader_requested", "trade_at_depot_jobs",
              "trade_at_depot_unassigned", "broker", "caravans", "warnings"):
        assert k in tr, (k, tr)
    v2 = call("fort.vitals")["data"]
    assert v2["population"]["peak"] >= v["population"]["peak"], (v, v2)


# the game reports the weather whenever it likes, which would end a pulse early
WEATHER = ["weather", "raining", "snow"]


def test_pulse():
    call("core.pause")
    bad = call("core.pulse", {"seconds": 1, "until": "bogus:1"}, expect_ok=False)
    assert "unknown until condition" in (bad.get("error") or ""), bad
    before = call("core.status")["data"]
    assert before["paused"] is True
    r = call("core.pulse", {"seconds": 0.4})["data"]
    assert r["started"] is True, r
    pulse_over()
    after = call("core.status")["data"]
    assert after["paused"] is True, f"pulse did not auto-pause: {after['paused']}"
    ps = call("core.pulse_state")["data"]
    assert ps["active"] is False and ps["reason"] == "wall_clock", ps
    delta = after["frame_counter"] - before["frame_counter"]
    assert 0 < delta < 120, f"pulse advanced an unexpected number of frames: {delta}"
    # ticks are calendar ticks, even when timestream moves several per frame.
    proc = cli([DFCTL, "--profile", PROFILE, "--no-log", "--wait", "core.pulse",
                           json.dumps({"ticks": 600, "seconds": 60, "bail_on_notice": True})],
                          capture_output=True, text=True, timeout=90)
    st = json.loads(proc.stdout)["wait_result"]
    assert st["reason"] == "ticks" and 600 <= st["ticks_elapsed"] < 630, st
    # --wait + until condition: stops as soon as the condition is met.
    src = json.dumps({"seconds": 5, "until": "jobs_empty:999999"})
    proc = cli([DFCTL, "--profile", PROFILE, "--no-log", "--wait", "core.pulse", src],
                          capture_output=True, text=True, timeout=25)
    resp = json.loads(proc.stdout)
    assert resp.get("ok"), resp
    assert resp.get("wait_result", {}).get("reason") == "condition", resp
    assert resp["wait_result"].get("until_spec") == "jobs_empty:999999", resp
    assert call("core.status")["data"]["paused"] is True
    # A new notice bails a waiting pulse early (default bail_on_notice for until).
    r = call("core.pulse", {"seconds": 10, "until": "job_present:999999", "ignore_notices": WEATHER})["data"]
    assert r.get("bail_on_notice") is True, r
    call("test.announce", {"text": "EMERGENCY: someone found dead"})
    ps = pulse_over()
    assert ps["active"] is False and ps["reason"] == "notice", ps
    assert ps.get("notice") and "found dead" in ps["notice"]["text"], ps
    assert call("core.status")["data"]["paused"] is True
    # Clear addressed announcements by id and verify they leave the buffer.
    call("test.announce", {"text": "CLEARME-announcement-test"})
    anns = call("core.announcements", {"limit": 100})["data"]["announcements"]
    hit = next((a for a in anns if "CLEARME-announcement-test" in a["text"]), None)
    assert hit and hit.get("id") is not None, anns
    clr = call("core.clear_announcements", {"ids": [hit["id"]], "dry_run": True})["data"]
    assert clr["removed"] >= 1 and clr["dry_run"] is True, clr
    clr = call("core.clear_announcements", {"text": "CLEARME-announcement-test"})["data"]
    assert clr["removed"] >= 1 and clr["dry_run"] is False, clr
    anns2 = call("core.announcements", {"limit": 100})["data"]["announcements"]
    assert not any("CLEARME-announcement-test" in a["text"] for a in anns2), anns2
    # Default non-emergency blacklist ignores routine job failures like Needs bed.
    call("core.pulse", {"seconds": 0.5, "until": "job_present:999999", "ignore_notices": WEATHER})
    call("test.announce", {"text": "Urist cancels Construct building: Needs bed."})
    ps = pulse_over()
    assert ps["active"] is False and ps["reason"] == "wall_clock", ps
    assert call("core.status")["data"]["paused"] is True
    # ignore_notices adds custom routine substrings.
    call("core.pulse", {"seconds": 0.5, "until": "job_present:999999",
                        "ignore_notices": WEATHER + ["found dead"]})
    call("test.announce", {"text": "Routine notice: someone was found dead (ignored)"})
    ps = pulse_over()
    assert ps["active"] is False and ps["reason"] == "wall_clock", ps
    assert call("core.status")["data"]["paused"] is True


def test_composite_and_loud_validation():
    st = call("fort.status", {"limit": 3, "jobs_limit": 5})["data"]
    for key in ("status", "vitals", "notices", "jobs", "nobles", "zones"):
        assert key in st, (key, st.keys())
    assert st["status"]["fort"] and "by_name" in st["jobs"], st["status"]
    assert "active" in st["nobles"] and "vacant_active" in st["nobles"], st["nobles"]
    # Notices include reports, and clearing removes matching entries from both.
    call("test.announce", {"text": "REPORT-CLEAR-TEST"})
    an = call("core.announcements", {"limit": 200, "reports_limit": 200})["data"]
    assert any("REPORT-CLEAR-TEST" in x["text"] for x in an["announcements"]), an
    assert any("REPORT-CLEAR-TEST" in x["text"] for x in an["reports"]), an
    cl = call("core.clear_announcements", {"text": "REPORT-CLEAR-TEST"})["data"]
    assert cl["removed_announcements"] >= 1 and cl["removed_reports"] >= 1, cl
    an2 = call("core.announcements", {"limit": 200, "reports_limit": 200})["data"]
    assert not any("REPORT-CLEAR-TEST" in x["text"] for x in an2["announcements"] + an2["reports"])
    # all=true clears both finite buffers completely (and warns if combined).
    call("test.announce", {"text": "ALL-CLEAR-TEST"})
    cl_all = call("core.clear_announcements", {"all": True, "text": "ignored"})["data"]
    assert cl_all["remaining_announcements"] == 0 and cl_all["remaining_reports"] == 0, cl_all
    an3 = call("core.announcements", {"limit": 10, "reports_limit": 10})["data"]
    assert an3["visible_total"] == 0 and an3["report_total"] == 0, an3
    assert an3["alert_total"] == 0, an3
    # A test announcement creates a clickable alert; clearing it by text must
    # clear the alert entry too, not just the announcement/report buffers.
    call("test.announce", {"text": "ALERT-CLEAR-TEST"})
    al = call("core.announcements", {"limit": 50, "reports_limit": 50})["data"]
    assert al["alert_total"] >= 1, al
    cl_alert = call("core.clear_announcements", {"text": "ALERT-CLEAR-TEST"})["data"]
    assert cl_alert["removed_alert_ids"] >= 1, cl_alert
    al2 = call("core.announcements", {"limit": 50, "reports_limit": 50})["data"]
    assert al2["alert_total"] == 0, al2
    # Notices age out by game days: a fresh one stays, a past one goes with its alert.
    call("test.announce", {"text": "AGE-CLEAR-TEST"})
    kept = call("core.clear_announcements", {"older_than_days": 84, "dry_run": True,
                                             "verbose": True})["data"]
    assert not any("AGE-CLEAR-TEST" in c["text"] for c in kept["cleared"]), kept
    call("core.pulse", {"ticks": 100, "seconds": 5, "bail_on_notice": False})
    pulse_over()
    gone = call("core.clear_announcements", {"older_than_days": 0})["data"]
    assert gone["removed"] >= 2 and gone["removed_alert_ids"] >= 1, gone
    assert call("core.announcements", {"limit": 50})["data"]["alert_total"] == 0, gone
    # Exact item type filtering; unknown types fail loudly instead of substring matching.
    pl = call("items.list", {"type": "PLANT", "limit": 100})["data"]
    assert all(i["type"] == "PLANT" for i in pl["items"]), pl["items"][:3]
    pg = call("items.list", {"type": "PLANT_GROWTH", "limit": 100})["data"]
    assert all(i["type"] == "PLANT_GROWTH" for i in pg["items"]), pg["items"][:3]
    badt = call("items.list", {"type": "BOGUS"}, expect_ok=False)
    assert "unknown item type" in (badt.get("error") or ""), badt
    # Burrow assignment warns loudly about confinement side effect.
    uid = call("units.list", {"limit": 1})["data"]["units"][0]["id"]
    bname = "WarnBurrowTest" + uuid.uuid4().hex[:6]
    call("burrow.create", {"name": bname})
    resp = call("burrow.assign_unit", {"name": bname, "unit_id": uid})
    assert resp.get("warnings") and "restricts" in resp["warnings"][0], resp
    off = call("burrow.assign_unit", {"name": bname, "unit_id": uid, "enabled": False})
    assert not off.get("warnings"), off
    rmw = call("burrow.remove", {"name": bname})["data"]
    assert rmw["removed"] is True, rmw


def test_clothiers_and_trade_telemetry():
    stock_materials()
    z = ov_z()
    # Clothiers definitions are supplied locally (DFHack 53.18-r1 omits the
    # workshop from its recipe table); verify menu-like definitions and add_job.
    x, y = find_spot(3, 3)
    w = call("build.workshop", {"type": "Clothiers", "x": x, "y": y, "z": z})["data"]
    cid = w["id"]
    try:
        defs = call("workshop.list_jobs", {"building_id": cid, "filter": "silk"})["data"]
        assert defs["count"] >= 18, defs
        by_name = {j["name"]: j for j in defs["jobs"]}
        assert by_name["Make silk shirt"]["job_type"] == "MakeArmor", by_name
        assert by_name["Make silk bag"]["job_type"] == "ConstructBag", by_name
        assert by_name["Make silk rope"]["job_type"] == "MakeChain", by_name
        assert len(by_name["Sew silk image"]["items"]) == 2, by_name
        pf = call("workshop.preflight", {"building_id": cid, "job": "Make silk shirt"})["data"]
        assert pf["job_type"] == "MakeArmor" and pf["filters"], pf
        assert pf["filters"][0]["required"].startswith("CLOTH"), pf
        add = call("workshop.add_job", {"building_id": cid, "job": "Make silk shirt"})["data"]
        assert add["added"] == 1 and add["job_type"] == "MakeArmor", add
        jid = add["jobs"][0]["id"]
        jd = call("jobs.detail", {"id": jid})["data"]
        assert jd["job_type"] == 100 and jd.get("item_subtype") == 4, jd
        assert any(it.get("item_type") == "CLOTH" for it in jd["required_items"]), jd
        call("jobs.cancel", {"id": jid})
    finally:
        call("build.remove", {"id": cid})

    # Trade depot + broker telemetry is present in vitals and fort.status.
    x, y = find_spot(5, 5)
    dep = call("build.trade_depot", {"x": x, "y": y, "z": z})["data"]
    try:
        v = call("fort.vitals")["data"]
        tr = v["trade"]
        assert tr["depot_count"] >= 1 and any(d["id"] == dep["id"] for d in tr["depots"]), tr
        assert isinstance(tr["trader_requested"], bool), tr
        assert isinstance(tr["trade_at_depot_jobs"], list), tr
        assert isinstance(tr["trade_at_depot_unassigned"], int), tr
        assert isinstance(tr["caravans"], list), tr
        st = call("fort.status", {"limit": 1, "jobs_limit": 1})["data"]
        assert "trade" in st["vitals"], st
    finally:
        call("build.remove", {"id": dep["id"]})

    # Rock-crafts preflight must not false-negative on real non-economic stone
    # (DFHack's isSuitableItem misfires on material flags such as hard).
    ci = call("test.create_item", {"item": "BOULDER", "material": "MICROCLINE", "count": 1})["data"]
    assert ci.get("created", 0) >= 1, ci
    x, y = find_spot(3, 3)
    cw = call("build.workshop", {"type": "Craftsdwarfs", "x": x, "y": y, "z": z})["data"]
    try:
        pf = call("workshop.preflight", {"building_id": cw["id"], "job": "make rock crafts"})["data"]
        assert pf["ready"] is True and pf["filters"][0]["matching_items"] >= 1, pf
    finally:
        call("build.remove", {"id": cw["id"]})

    # Mason's and Mechanic's jobs leave restricted stone (ore, fuel, flux) alone.
    for shop, job in (("Masons", "construct blocks"), ("Mechanics", "construct mechanisms")):
        x, y = find_spot(3, 3)
        ws = call("build.workshop", {"type": shop, "x": x, "y": y, "z": z})["data"]
        try:
            ask = {"building_id": ws["id"], "job": job}
            before = call("workshop.preflight", ask)["data"]["filters"][0]
            assert "non_economic" in before["required"], before
            call("test.create_item", {"item": "BOULDER", "material": "INORGANIC:CASSITERITE"})
            after = call("workshop.preflight", ask)["data"]["filters"][0]
            assert after["matching_items"] == before["matching_items"], (before, after)
        finally:
            call("build.remove", {"id": ws["id"]})


def test_invalid_usage_safety():
    """Invalid argument types, missing identifiers, and impossible targets must
    fail loudly instead of being silently ignored or coerced into a different
    action (safety checks for agent/human callers)."""
    # a misspelled argument is refused, not dropped
    r = call("units.list", {"citizens_only": False}, expect_ok=False)
    assert "citizens_only" in r["error"] and "citizens" in r["error"].split("takes:")[1], r
    r = call("designate.trees", {"cuont": 5}, expect_ok=False)
    assert "unknown argument: cuont" in r["error"], r

    def bad(op, args, needle):
        r = call(op, args, expect_ok=False)
        err = (r.get("error") or "").lower()
        assert needle.lower() in err, f"{op} args={args}: expected {needle!r}, got {err!r}"
        return r

    z = ov_z()
    units = call("units.list", {"limit": 3})["data"]["units"]
    assert units, "no units for invalid-usage tests"
    uid = units[0]["id"]

    # Boolean and count validation on listing/labor operations.
    bad("workorder.add", {"job": "MakeBreastplate"}, "job=MakeArmor")
    bad("units.list", {"citizens": "maybe"}, "citizens must be boolean")
    bad("units.list", {"alive": "maybe"}, "alive must be boolean")
    bad("units.list", {"limit": 0}, "limit must be >=")
    bad("units.set_labor", {"id": uid, "labors": ["MINE"], "all": "maybe"}, "all must be boolean")
    bad("units.set_labor", {"id": uid, "labors": []}, "labors must not be empty")
    bad("units.set_labor", {"id": uid, "labors": ["NOT_A_LABOR"]}, "unknown labor")
    bad("units.apply_preset", {"preset": "miner", "replace": "maybe"}, "replace must be boolean")
    bad("units.apply_preset", {"preset": "miner", "unit_ids": []}, "unit_ids must not be empty")
    bad("units.apply_preset", {"preset": "miner", "unit_ids": "1"}, "unit_ids must be an array")
    bad("units.apply_preset", {"preset": "not_a_preset"}, "unknown preset")

    # Destructive/ambiguous job and work-order operations must require a target.
    before_orders = call("workorder.list")["data"]["count"]
    bad("workorder.cancel", {}, "id is required")
    bad("workorder.cancel", {"id": 9999999}, "no manager order with id")
    assert call("workorder.list")["data"]["count"] == before_orders
    jobs = call("jobs.list", {"limit": 5})["data"]["jobs"]
    if jobs:
        bad("jobs.suspend", {"id": jobs[0]["id"], "suspended": "maybe"}, "suspended must be boolean")
    bad("jobs.list", {"limit": "bogus"}, "limit must be a number")
    bad("jobs.list", {"manager_only": "maybe"}, "manager_only must be boolean")
    bad("jobs.list", {"worker_id": "abc"}, "worker_id must be a number")

    # Item filters/listings reject unknown enums and non-boolean switches.
    bad("items.list", {"source": "magic"}, "source must be")
    bad("items.list", {"category": "bogus"}, "unknown item category")
    bad("items.list", {"forbid": "maybe"}, "forbid must be boolean")
    bad("items.list", {"empty": "maybe"}, "empty must be boolean")
    bad("items.list", {"in_job": "maybe"}, "in_job must be boolean")
    bad("items.list", {"owned_only": "maybe"}, "owned_only")
    bad("items.list", {"flag": 123}, "flag must be a string")
    bad("items.list", {"limit": 0}, "limit must be >=")
    bad("items.set_flag", {"id": 1, "flag": "bogus", "enabled": True}, "flag must be one of")
    bad("items.set_flag", {"flag": "forbid"}, "exactly one of id or ids")
    bad("workorder.cancel", {"all": True, "id": 1}, "not both")
    bad("designate.rect", {"x": 1, "y": 1, "z": 1, "x1": 1, "width": 2, "height": 2}, "not both")
    bad("designate.rect", {"x": 1, "y": 1, "z": 1, "width": 2}, "height")
    bad("build.workshop", {"type": "Nope", "x": 1, "y": 1, "z": 1}, "Smelter")
    bad("items.set_flag", {"ids": [], "flag": "forbid", "enabled": True}, "ids must not be empty")
    bad("items.set_flag", {"ids": [1, "bad"], "flag": "forbid", "enabled": True}, "ids[2] must be a number")

    # Designation/tile bounds and switches.
    bad("designate.rect", {"mode": "bogus", "x1": 1, "y1": 1, "z1": z, "x2": 1, "y2": 1, "z2": z},
        "unknown mode")
    bad("designate.rect", {"mode": "mine", "x1": 1, "y1": 1, "z1": z, "x2": 1, "y2": 1, "z2": z,
                           "dry_run": "maybe"}, "dry_run must be boolean")
    bad("designate.rect", {"mode": "mine", "x1": 1, "y1": 1, "z1": z, "x2": 1, "y2": 1, "z2": z,
                           "check_reachability": "maybe"}, "check_reachability must be boolean")
    bad("designate.rect", {"mode": "mine", "x1": 1, "y1": 1, "z1": z, "x2": 1, "y2": 1, "z2": z,
                           "priority": 0}, "priority must be >=")
    bad("designate.list", {"x1": "bad"}, "x1 must be a number")
    bad("designate.list", {"x1": 999999}, "x1 must be <=")
    bad("designate.list", {"sample_limit": "bad"}, "sample_limit must be a number")
    bad("designate.gather", {"count": 1, "dry_run": "maybe"}, "dry_run must be boolean")
    bad("designate.gather", {"count": 1, "check_reachability": "maybe"}, "check_reachability must be boolean")
    bad("designate.trees", {"count": 1, "dry_run": "maybe"}, "dry_run must be boolean")
    bad("designate.trees", {"count": 1, "check_reachability": "maybe"}, "check_reachability must be boolean")

    bad("world.scan", {"x1": 0, "y1": 0, "z1": z, "x2": 1, "y2": 1, "z2": z, "find": "bogus"},
        "unknown find category")
    bad("world.scan", {"x1": 0, "y1": 0, "z1": z, "x2": 1, "y2": 1, "z2": z, "sample_limit": -1},
        "sample_limit must be >=")
    bad("world.scan", {"x1": 0, "y1": 0, "z1": z, "x2": 999999, "y2": 1, "z2": z},
        "outside the map")
    bad("world.scan", {"x": 999999, "y": 0, "z": z, "radius": 2}, "outside the map")
    bad("world.find_spot", {"x1": 0, "y1": 0, "z1": z, "x2": 10, "y2": 10, "z2": z,
                            "check_reachability": "maybe"}, "check_reachability must be boolean")
    bad("world.find_spot", {"x1": 0, "y1": 0, "z1": z, "x2": 10, "y2": 10, "z2": z, "x": "bad"},
        "x must be a number")
    bad("world.aquifer", {"action": "list", "x1": 0, "y1": 0, "z1": z, "x2": 999999, "y2": 1, "z2": z},
        "outside the map")

    # UI and notice wrappers.
    bad("ui.click", {"x": 99999, "y": 99999}, "outside")
    bad("ui.reveal", {"x": 20, "y": 20, "z": z, "center": "maybe"}, "center must be boolean")
    bad("core.announcements", {"limit": "bogus"}, "limit must be a number")
    bad("core.clear_announcements", {"all": "maybe"}, "all must be boolean")
    bad("fort.status", {"limit": "bogus"}, "limit must be a number")
    bad("fort.status", {"jobs_limit": 0}, "jobs_limit must be >=")
    bad("core.pulse", {"default_ignore_notices": "maybe"}, "default_ignore_notices must be boolean")
    bad("core.pulse", {"ignore_notices": [123]}, "ignore_notices[1] must be a string")
    bad("core.pulse", {"ignore_notices": 123}, "ignore_notices must be a string or an array")

    # Placement helpers must reject footprints outside the map and bad switches.
    bad("stockpile.create", {"x": 99999, "y": 99999, "z": z, "width": 2, "height": 2,
                             "categories": ["food"]}, "outside the map")
    bad("stockpile.create", {"x": 0, "y": 0, "z": z, "width": 2, "height": 2,
                             "categories": ["bogus"]}, "unknown stockpile category")
    sps = call("stockpile.list")["data"]["stockpiles"]
    if sps:
        bad("stockpile.set_categories", {"id": sps[0]["id"], "categories": ["all"], "mode": "disable"},
            "name what to disable")
    bad("zone.create", {"type": "Bedroom", "x": 99999, "y": 99999, "z": z, "width": 2, "height": 2},
        "outside the map")
    bad("zone.create", {"type": "NotAZone", "x": 0, "y": 0, "z": z, "width": 2, "height": 2},
        "unknown civzone type")
    bad("build.workshop", {"type": "Masons", "x": 99999, "y": 99999, "z": z}, "outside the map")
    bad("build.list", {"type": "NotABuilding"}, "unknown building type")
    bad("build.list", {"limit": 0}, "limit must be >=")
    fx, fy = find_spot(1, 1)
    bad("build.workshop", {"type": "Masons", "x": fx, "y": fy, "z": z,
                           "allow_unreachable": "maybe"}, "allow_unreachable must be boolean")

    # Burrows and nobles.
    bad("burrow.civalert", {}, "specify name")
    bname = "SafetyTest" + uuid.uuid4().hex[:6]
    call("burrow.create", {"name": bname})
    try:
        bad("burrow.add_rect", {"name": bname, "x1": 0, "y1": 0, "z1": z, "x2": 1, "y2": 1, "z2": z,
                                "add": "maybe"}, "add must be boolean")
        bad("burrow.add_rect", {"name": bname, "x1": 99999, "y1": 0, "z1": z, "x2": 99999, "y2": 1,
                                "z2": z}, "outside the map")
    finally:
        call("burrow.remove", {"name": bname})
    bad("nobles.list", {"vacant_only": "maybe"}, "vacant_only must be boolean")
    nl = call("nobles.list")["data"]["assignments"]
    if nl:
        bad("nobles.vacate", {"position": nl[0]["position"], "assignment_id": "bad"},
            "assignment_id must be a number")

    # All valid-looking calls should still work (guards didn't over-reject).
    assert call("items.list", {"limit": 1, "owned_only": True})["ok"]
    assert call("units.list", {"limit": 1, "citizens": "true"})["ok"]
    assert call("jobs.list", {"limit": 1})["ok"]


def test_test_only_ops():
    # These are test-profile-only and may use cheats. Deliberately avoid
    # `reveal hell`: it opens the underworld and queues forced-pause popups.
    r = call("test.command", {"command": "remove-stress"})
    assert r["ok"], r
    bad = call("test.command", {"command": "rm", "args": ["-rf", "/"]}, expect_ok=False)
    assert not bad["ok"]


def focus() -> str:
    return call("core.status")["data"]["focus"]


def wait_until(check, why: str, tries: int = 1200):
    """The first true result of check(). Counts tries rather than seconds, so a
    loaded or sleeping host only makes it take longer."""
    for _ in range(tries):
        value = check()
        if value:
            return value
        time.sleep(0.25)
    raise AssertionError(why)


def pulse_over() -> dict:
    """core.pulse_state once no pulse is running."""
    def ended():
        state = call("core.pulse_state")["data"]
        return state if not state["active"] else None
    return wait_until(ended, "the pulse never ended")


def frames_drawn() -> None:
    proc = cli([DFCTL, "--profile", PROFILE, "--no-log", "--wait", "ui.frame"], capture_output=True, text=True, timeout=600)
    assert proc.returncode == 0, proc.stdout + proc.stderr


def leave_menus():
    for _ in range(4):
        if focus() == "dwarfmode/Default":
            return
        call("ui.press", {"key": "LEAVESCREEN"})
        frames_drawn()
    raise AssertionError(f"could not return to the map view, focus={focus()}")


def test_ui_input():
    # Only the embark map has a site panel; with a fort loaded it must refuse.
    drawn = call("ui.frame")["data"]["drawn_at"]
    frames_drawn()
    assert call("ui.frame")["data"]["drawn_at"] != drawn, "no new frame was drawn"
    r = call("embark.info", expect_ok=False)
    assert "not on the embark map" in str(r), r
    leave_menus()
    size = call("core.status")["data"]["window"]
    t = call("ui.text")["data"]
    assert t["height"] == size["height"] and len(t["lines"]) == t["height"], t["height"]
    assert call("core.status")["data"]["fort"] in t["text"], t["lines"][:3]
    # Bottom-left toolbar button (citizens) opens the info panel.
    call("ui.click", {"x": 2, "y": size["height"] - 2})
    frames_drawn()
    assert focus().startswith("dwarfmode/Info"), focus()
    leave_menus()
    try:
        call("ui.press", {"key": "D_PAUSE"})
        assert call("core.status")["data"]["paused"] is False, "D_PAUSE did not unpause"
    finally:
        call("core.pause")


def test_zone_assign_and_job_suspend():
    stock_materials()
    z = ov_z()
    x, y = find_spot(2, 2)
    zone = call("zone.create", {"type": "Bedroom", "x": x, "y": y, "z": z, "width": 2, "height": 2})["data"]
    try:
        uid = call("units.list", {"limit": 1})["data"]["units"][0]["id"]
        r = call("zone.assign_unit", {"id": zone["id"], "unit_id": uid})["data"]
        assert r["assigned_unit_id"] == uid, r
        listed = next(q for q in call("zone.list")["data"]["zones"] if q["id"] == zone["id"])
        assert listed["assigned_unit_id"] == uid, listed
        bad = call("zone.assign_unit", {"id": zone["id"], "unit_id": 9999999}, expect_ok=False)
        assert "no unit" in bad["error"], bad
    finally:
        call("zone.remove", {"id": zone["id"]})

    x, y = find_spot(3, 3)
    shop = call("build.workshop", {"type": "Masons", "x": x, "y": y, "z": z})["data"]
    try:
        jid = call("jobs.list", {"building_id": shop["id"]})["data"]["jobs"][0]["id"]
        assert call("jobs.suspend", {"id": jid})["data"]["suspended"] is True
        assert call("jobs.detail", {"id": jid})["data"]["suspended"] is True
        built = call("build.list", {"type": "Workshop"})["data"]["buildings"]
        assert next(b for b in built if b["id"] == shop["id"])["suspended"] is True, built
        assert call("jobs.suspend", {"id": jid, "suspended": False})["data"]["suspended"] is False
    finally:
        call("build.remove", {"id": shop["id"]})


def test_stockpile_contents():
    z = ov_z()
    pos = call("units.list", {"limit": 1})["data"]["units"][0]["position"]
    occupied = call("world.tile", pos)["data"].get("building")
    if occupied:  # leftover fixture under the first citizen: move onto clear floor
        x, y = find_spot(1, 1)
        pos = {"x": x, "y": y, "z": z}
        uid = call("units.list", {"limit": 1})["data"]["units"][0]["id"]
        call("test.command", {"command": "teleport", "args": ["-unit", uid, "-x", x, "-y", y, "-z", z]})
    sp = call("stockpile.create", {**pos, "width": 1, "height": 1, "categories": ["all"]})["data"]
    try:
        before = call("stockpile.contents", {"id": sp["id"]})["data"]["count"]
        # Test items are created at the first citizen's feet, i.e. on the stockpile.
        call("test.create_item", {"item": "BOULDER", "material": "GRANITE", "count": 1})
        after = call("stockpile.contents", {"id": sp["id"]})["data"]
        assert after["count"] == before + 1 == len(after["items"]), after
        assert any(i["type"] == "BOULDER" for i in after["items"]), after
    finally:
        call("stockpile.remove", {"id": sp["id"]})


def test_link_lever_and_depot_access():
    stock_materials()
    z = ov_z()
    x, y = find_spot(1, 1)
    lever = call("build.trap", {"type": "Lever", "x": x, "y": y, "z": z})["data"]
    x, y = find_spot(3, 1)
    bridge = call("build.bridge", {"x": x, "y": y, "z": z, "width": 3, "height": 1, "direction": "up"})["data"]
    x, y = find_spot(5, 5)
    depot = call("build.trade_depot", {"x": x, "y": y, "z": z})["data"]
    try:
        early = call("build.link_lever", {"lever_id": lever["id"], "target_id": bridge["id"]}, expect_ok=False)
        assert "fully built" in early["error"], early
        for b in (lever, bridge):
            assert call("test.finish_building", {"id": b["id"]})["data"]["finished"] is True
        call("test.create_item", {"item": "TRAPPARTS", "material": "GRANITE", "count": 2})
        link = call("build.link_lever", {"lever_id": lever["id"], "target_id": bridge["id"]})["data"]
        assert link["target_type"] == "Bridge" and link["queued"], link
        # a job for a dwarf, not an instant link
        jobs = call("jobs.list", {"limit": 1000})["data"]["jobs"]
        assert link["job_id"] in {j["id"] for j in jobs}, jobs
        again = call("build.link_lever", {"lever_id": lever["id"], "target_id": bridge["id"]}, expect_ok=False)
        assert "already queued" in again["error"], again
        access = call("world.depot_access")["data"]
        assert access["depots"] >= 1, access
        assert isinstance(access["wagons"], bool) and isinstance(access["animals"], bool), access
        # one answer, from the live path, not the depot's stale flag
        trade = call("fort.vitals")["data"]["trade"]
        assert trade["wagons_accessible"] == access["wagons"], (trade, access)
        assert all("accessible" not in d for d in trade["depots"]), trade
    finally:
        # Built buildings are only queued for deconstruction; fine in the test world.
        for b in (lever, bridge, depot):
            call("build.remove", {"id": b["id"]})


def solid_origin(width, height):
    """A corner below the surface where a drawing that size is all unexcavated rock."""
    z = ov_z()
    info = call("core.status")["data"]["map_size"]
    for dz in (1, 2, 3, 4):
        for x in range(10, info["x"] - width - 10, 17):
            for y in range(10, info["y"] - height - 10, 17):
                rows = ["." * width] * height
                r = call("plan.check", {"name": "probe", "x": x - 1, "y": y - 1, "z": z - dz,
                                        "rows": ["." * (width + 2)] * (height + 2)})["data"]
                if not r["problems"] and not [n for n in r["notes"] if "nothing open leads" not in n] and r["to_dig"] == (width + 2) * (height + 2):
                    return x, y, z - dz
    raise AssertionError("no solid rock found")


def test_plan():
    """plan.check finds faults in a drawing; plan.apply digs and builds it, a stage per call."""
    stock_materials()
    leave_menus()
    x, y, z = solid_origin(9, 7)

    def check(rows, **more):
        return call("plan.check", dict({"name": "t", "x": x, "y": y, "z": z, "rows": rows}, **more))["data"]

    def said(result, part):
        assert any(part in p for p in result["problems"]), (part, result)

    said(check(["..Q.."]), "unknown character")
    said(check(["1.1", "..."]), "rectangle")
    said(check(["..a.."]), "no bridge 1")
    said(check(["MMM"]), "5x5")
    said(check([".....", ".MMMMM", ".MMMMM", ".MMMMM", ".MMMMM", ".MMMMM"]), "wagon")
    # a lever cut off from its bridge's far side is sealed in; with no bridge in the way it is not
    sealed = check(["a.1.."])
    assert not sealed["problems"], sealed
    call("plan.check", {"name": "never-given"}, expect_ok=False)
    assert check(["B#B", "D#D"])["furniture"] == {"Bed": 2, "Door": 2}

    # what the fort lacks is ordered once, however often the plan is applied
    def orders(job):
        return [o for o in call("workorder.list")["data"]["orders"] or [] if o["job"] == job]
    before = {o["id"] for o in orders("ConstructCabinet")}
    wanted = {"name": "t-order", "x": x, "y": y, "z": z, "rows": ["NNNNNNNNN"] * 5}
    one = call("plan.apply", wanted)["data"]
    two = call("plan.apply", {"name": "t-order"})["data"]
    try:
        assert not two.get("ordered"), (one, two)
        if one.get("ordered"):
            assert any("cabinet on order" in w for w in two["waiting"]), two
            assert len({o["id"] for o in orders("ConstructCabinet")} - before) == 1, (one, two)
        else:   # no workshop to order from
            assert any("build a Masons workshop" in w for w in one["waiting"]), one
    finally:
        for o in orders("ConstructCabinet"):
            if o["id"] not in before:
                call("workorder.cancel", {"id": o["id"]})
        call("plan.drop", {"name": "t-order"})
        call("designate.rect", {"x": x, "y": y, "z": z, "width": 9, "height": 5, "mode": "clear"})

    # solid rock is marked for digging, and the drawing is remembered
    first = call("plan.apply", {"name": "t-room", "x": x, "y": y, "z": z, "rows": ["...", ".B."]})["data"]
    assert first["marked"] == 6 and not first["done"] and first["waiting"], first
    again = call("plan.apply", {"name": "t-room"})["data"]
    assert again["marked"] == 0, again
    # a miner taking the job clears the mark: that tile is not marked a second time
    job = lua_line(f"local j=df.job:new() j.job_type=df.job_type.Dig j.pos:assign{{x={x},y={y},z={z}}} "
                   f"dfhack.job.linkIntoWorld(j,true) dfhack.maps.getTileFlags({x},{y},{z}).dig=0 print(j.id)")
    assert call("plan.apply", {"name": "t-room"})["data"]["marked"] == 0, job
    lua_line(f"for _,j in require('utils').listpairs(df.global.world.jobs.list) do "
             f"if j.id=={job} then dfhack.job.removeJob(j) break end end print(1)")
    assert call("plan.apply", {"name": "t-room"})["data"]["marked"] == 1, job
    call("designate.rect", {"x": x, "y": y, "z": z, "width": 3, "height": 2, "mode": "clear"})
    # an automatic pass never marks digging again: the game may have cancelled it for damp
    auto = call("plan.apply", {"name": "t-room", "auto": True})["data"]
    assert auto["marked"] == 0 and any("no longer marked" in w for w in auto["waiting"]), auto
    assert {"name": "t-room", "done": False} in call("plan.list")["data"]["plans"]
    call("plan.drop", {"name": "t-room"})
    assert "t-room" not in {p["name"] for p in call("plan.list")["data"]["plans"] or []}
    call("plan.drop", {"name": "t-room"}, expect_ok=False)

    # on open floor: furniture, a bridge and its lever are placed, then linked once built
    sx, sy = find_spot(5, 3)
    sz = ov_z()
    said(call("plan.check", {"name": "leak", "x": sx, "y": sy, "z": sz, "rows": ["a.1.."]})["data"], "seal")
    rows = ["C.A..", "", "a.1.."]
    plan = {"name": "t-floor", "x": sx, "y": sy, "z": sz, "rows": rows}
    for item in ("CHAIR", "TABLE", "BOULDER", "TRAPPARTS"):   # planned buildings wait for these
        call("test.create_item", {"item": item, "material": "INORGANIC:GRANITE", "count": 3})
    refused = call("plan.apply", plan, expect_ok=False)   # it has a leak
    assert "force=true" in refused["error"], refused
    placed = call("plan.apply", dict(plan, force=True))["data"]
    assert placed["placed"] == 4 and not placed["done"], placed
    built = [b for b in call("build.list", {"limit": 1000})["data"]["buildings"]
             if b["pos"]["z"] == sz and sx <= b["pos"]["x"] < sx + 5 and sy <= b["pos"]["y"] < sy + 3]
    try:
        assert len(built) == 4, built
        # the dwarves build them; buildingplan hands out materials only while the game runs
        ids = {b["id"] for b in built}
        def waiting():
            return [b for b in call("build.list", {"limit": 1000})["data"]["buildings"]
                    if b["id"] in ids and b["build_stage"] < b["max_build_stage"]]

        assert play(lambda: not waiting(), 40000), waiting()
        linked = call("plan.apply", {"name": "t-floor"})["data"]
        assert linked["links_queued"] == 1, linked
    finally:
        for b in built:
            call("build.remove", {"id": b["id"]})


def test_squad_create():
    before = len(call("military.squads")["data"]["squads"])
    if before == 0:
        made = call("military.squad_create", {"name": "Test Guard"})["data"]
        squads = call("military.squads")["data"]["squads"]
        assert made["created"] is True and [s["id"] for s in squads] == [made["id"]], (made, squads)
    else:
        # A test fort has one militia slot and squads cannot be removed.
        r = call("military.squad_create", {"name": "Extra Guard"}, expect_ok=False)
        assert "none available" in r["error"], r
        assert len(call("military.squads")["data"]["squads"]) == before


def test_trade():
    """A whole trade: caravan, hauling, broker, trade screen, offers. The depot and
    workshop are finished by a test cheat; everything after that is played."""
    import time

    def status():
        return call("trade.status")["data"]

    def run_until(what, done, days=30):
        for _ in range(days * 2):
            call("ui.dismiss_popup")
            if done(status()):
                return
            cli([DFCTL, "--profile", PROFILE, "--no-log", "--wait", "core.pulse",
                            json.dumps({"ticks": 600, "seconds": 30, "bail_on_notice": True})],
                           capture_output=True, text=True, timeout=90)
        raise AssertionError(f"{what}: {status()}")

    def rows(side):
        return call("trade.list", {"side": side, "limit": 2000})["data"]["items"]

    call("trade.close_ui")
    if not status().get("depot"):
        x, y = find_spot(5, 5)
        call("test.create_item", {"item": "WOOD", "material": "PLANT:OAK:WOOD", "count": 3})
        made = call("build.trade_depot", {"x": x, "y": y, "z": ov_z()})["data"]["id"]
        # Staged: waiting for dwarves to build it took most of this test's time.
        call("test.finish_building", {"id": made})
    def fresh(s):
        return any(c["state"] in ("Approaching", "AtDepot") and c["days_left"] >= 12 for c in s["caravans"])

    if not fresh(status()):
        # A leftover caravan would leave halfway through, and on some saves its merchants never
        # get off the map: drop it (a test-only edit) before calling a new one.
        lua_line("for _,u in ipairs(df.global.world.units.active) do if u.flags1.merchant then "
                 "u.flags1.inactive=true; u.flags1.left=true end end local c=df.global.plotinfo.caravans "
                 "for i=#c-1,0,-1 do c:erase(i) end print('ok')")
        call("test.command", {"command": "force", "args": ["Caravan", "player"]})
    run_until("caravan never arrived", lambda s: fresh(s) and s["caravans"][0]["state"] == "AtDepot")
    if not status().get("broker"):
        unit = call("units.list", {"limit": 1})["data"]["units"][0]["id"]
        call("nobles.assign", {"position": "BROKER", "unit_id": unit})
    call("test.create_item", {"item": "GOBLET", "material": "INORGANIC:GRANITE", "count": 8})
    assert call("trade.goods")["data"]["count"] >= 8
    # Goods lying in a workshop are on the game's move-goods screen too.
    x, y = find_spot(3, 3)
    call("test.create_item", {"item": "WOOD", "material": "PLANT:OAK:WOOD", "count": 1})
    shop = call("build.workshop", {"type": "Craftsdwarfs", "x": x, "y": y, "z": ov_z()})["data"]["id"]
    call("test.finish_building", {"id": shop})
    goblet = int(lua_line(f"local b=df.building.find({shop}) for _,it in ipairs(df.global.world.items.other.GOBLET) do "
                          "if not it.flags.in_job and not it.flags.trader and not it.flags.owned and "
                          "dfhack.items.moveToBuilding(it,b,df.building_item_role_type.TEMP) then print(it.id) break end end"))
    assert goblet in {r["id"] for r in call("trade.goods", {"limit": 2000})["data"]["items"]}, goblet
    assert call("trade.haul", {"goods": "crafts"})["data"]["marked"] >= 8
    call("trade.call_broker")
    run_until("broker or goods never reached the depot",
              lambda s: s["broker_at_depot"] and s["goods_at_depot"] >= 8 and not s["goods_being_hauled"])
    for _ in range(40):   # the merchants may still be unloading
        time.sleep(1)
        try:
            call("trade.open_ui")
            break
        except AssertionError as e:
            if "unloading" not in str(e):
                raise
        cli([DFCTL, "--profile", PROFILE, "--no-log", "--wait", "core.pulse", "ticks=600",
                        "seconds=5", "bail_on_notice=false"], capture_output=True, check=True)
    call("trade.open_ui")
    ours, theirs = rows("ours"), rows("theirs")
    short = call("trade.list", {"limit": 1})
    assert short["data"]["returned"] == 1 and any("rows shown" in w for w in short["warnings"]), short
    assert len(ours) >= 8 and theirs and all(r["value"] > 0 for r in ours), (len(ours), len(theirs))
    for r in theirs:   # what a caravan cages varies
        if "animal" in r:
            assert r["type"] == "CAGE" and r["animal"]["species"] and r["animal"]["sex"], r
    mine = [r["id"] for r in ours]
    cheap = min((r for r in theirs if r["value"] * 2 <= sum(o["value"] for o in ours)), key=lambda r: r["value"])
    picked = call("trade.select_ui", {"give": mine[:1], "take": [cheap["id"]]})["data"]
    assert picked["give_value"] > 0 and picked["take_value"] > 0, picked
    call("trade.select_ui", {"give": [999999999], "take": []}, expect_ok=False)
    kind = cheap["type"]
    plan = call("trade.offer_ui", {"buy": kind, "dry_run": True})["data"]
    assert plan["buying"][kind] >= 1 and plan["offering"] >= plan["cost"] * 1.5 and plan["take"], plan
    for bad in ({"buy": "NOSUCHTHING"}, {"buy": kind, "pay": 0.5}, {"buy": kind, "give": mine[:1]}):
        call("trade.offer_ui", bad, expect_ok=False)
    dear = max(theirs, key=lambda r: r["value"])
    assert call("trade.offer_ui", {"give": mine[:1], "take": [dear["id"]]})["data"]["result"] == "refused"
    done = call("trade.offer_ui", {"give": mine, "take": [cheap["id"]]})["data"]
    assert done["result"] == "accepted", done
    assert cheap["id"] not in {r["id"] for r in rows("theirs")}
    call("trade.close_ui")
    assert call("core.status")["data"]["focus"] == "dwarfmode/Default"


def test_save():
    leave_menus()
    before = time.time()
    r = call("core.save")["data"]
    assert r["requested"] is True, r
    deadline = time.monotonic() + 600
    saves = ROOT / "test-saves"
    while time.monotonic() < deadline:
        written = any(p.stat().st_mtime >= before - 1 for p in saves.rglob("world.sav"))
        if written and call("core.status")["data"]["raw_paused"]:
            return
        time.sleep(0.75)
    raise AssertionError("no new world.sav plus auto-pause within 60s of core.save")


def test_explain():
    stock_materials()
    bad = call("jobs.explain", {}, expect_ok=False)
    assert "exactly one" in bad["error"], bad
    for key in ("id", "item_id", "building_id"):
        r = call("jobs.explain", {key: 99999999}, expect_ok=False)
        assert "no " in r["error"], r

    item = call("items.list", {"type": "BOULDER", "forbid": False, "in_job": False, "limit": 1})["data"]["items"][0]
    call("items.set_flag", {"id": item["id"], "flag": "forbid"})
    try:
        e = call("jobs.explain", {"item_id": item["id"]})["data"]
        assert any("forbidden" in w for w in e["why"]), e
    finally:
        call("items.set_flag", {"id": item["id"], "flag": "forbid", "enabled": False})

    x, y = find_spot(3, 3)
    w = call("build.workshop", {"type": "Carpenters", "x": x, "y": y, "z": ov_z()})["data"]
    try:
        e = call("jobs.explain", {"building_id": w["id"]})["data"]
        assert e["built"] is False and e["job_count"] == 1 and e["jobs"], e
        job = call("jobs.explain", {"id": e["jobs"][0]["id"]})["data"]
        assert isinstance(job["why"], list) and "requirements" in job, job
    finally:
        call("build.remove", {"id": w["id"]})


def test_supply_counts():
    def make(item, material):
        r = call("test.create_item", {"item": item, "material": material})["data"]
        assert r["created"] == 1, r

    before = supplies()
    make("TOOL:ITEM_TOOL_LARGE_POT", "INORGANIC:GRANITE")
    after = supplies()
    assert after["empty_food_containers"] == before["empty_food_containers"] + 1, (before, after)
    listed = call("items.list", {"category": "containers", "type": "TOOL", "empty": True})["data"]
    assert listed["items"] and listed["items"][0]["container"], listed

    before = supplies()
    make("PLANT_GROWTH", "PLANT:APPLE:LEAF")
    assert supplies()["food_units_total"] == before["food_units_total"], "an inedible leaf counted as food"

    for item, material, brew in (("PLANT_GROWTH", "PLANT:BERRIES_STRAW:FRUIT", 1),
                                 ("CHEESE", "CREATURE:COW:CHEESE", 0),
                                 ("EGG", "CREATURE:BIRD_CHICKEN:EGG_WHITE", 0)):
        before = supplies()
        make(item, material)
        after = supplies()
        assert after["food_units_total"] == before["food_units_total"] + 1, (item, before, after)
        assert after["brewable_units"] == before["brewable_units"] + brew, (item, before, after)

    for item in ("GOBLET", "SCEPTER"):
        before = supplies()
        listed = call("items.list", {"category": "finished_goods", "limit": 5000})["data"]["count"]
        make(item, "INORGANIC:GRANITE")
        assert supplies()["finished_goods"] == before["finished_goods"] + 1, item
        assert call("items.list", {"category": "finished_goods", "limit": 5000})["data"]["count"] == listed + 1, item


def test_brew_with_pot_only():
    """A large pot is enough to brew in, with every barrel out of use."""
    stock_materials()
    call("test.create_item", {"item": "TOOL:ITEM_TOOL_LARGE_POT", "material": "INORGANIC:GRANITE"})
    call("test.create_item", {"item": "PLANT_GROWTH", "material": "PLANT:BERRIES_STRAW:FRUIT"})
    x, y = find_spot(3, 3)
    still = call("build.workshop", {"type": "Still", "x": x, "y": y, "z": ov_z()})["data"]
    rows = call("items.list", {"type": "BARREL", "limit": 5000})["data"]["items"]
    barrels = [b["id"] for b in rows
               if "forbid" not in call("items.detail", {"id": b["id"]})["data"]["flags"]]
    try:
        for i in barrels:
            call("items.set_flag", {"id": i, "flag": "forbid", "enabled": True})
        pf = call("workshop.preflight", {"building_id": still["id"], "job": "brew drink from fruit"})["data"]
        assert barrels and pf["ready"] is True, pf
    finally:
        for i in barrels:
            call("items.set_flag", {"id": i, "flag": "forbid", "enabled": False})
        call("build.remove", {"id": still["id"]})


def test_designate_progress():
    x, y, z = find_diggable_wall(call("core.status")["data"]["map_size"])
    bounds = {"x1": x, "y1": y, "z1": z, "x2": x, "y2": y, "z2": z}
    call("designate.rect", {**bounds, "mode": "clear"})
    before = call("designate.progress", bounds)["data"]
    assert before["remaining"] == 0 and before["tiles"][0].startswith("-:"), before
    call("designate.rect", {**bounds, "mode": "mine"})
    marked = call("designate.progress", bounds)["data"]
    assert marked["remaining"] == 1 and marked["tiles"][0] == "p:" + before["tiles"][0][2:], marked
    call("designate.rect", {**bounds, "mode": "clear"})
    assert not call("designate.progress", {"x1": 1}, expect_ok=False)["ok"]


def test_looks_and_alerts():
    """A look takes the camera along; a cleared notice takes its alert button with it."""
    z = ov_z()

    def view():
        return call("core.status")["data"]["map_view"]

    for op, args in (("world.tile", {"x": 20, "y": 20, "z": z}),
                     ("world.map", {"x": 60, "y": 60, "z": z, "radius": 5}),
                     ("world.scan", {"x": 20, "y": 60, "z": z, "radius": 5}),
                     ("world.find_spot", {"x": 60, "y": 20, "z": z, "radius": 5})):
        call("ui.reveal", {"x": 100, "y": 100, "z": z, "center": True})
        before = view()
        call(op, {**args, "auto_reveal": False})
        assert view() == before, (op, "moved with auto_reveal off")
        call(op, args)
        assert view() != before, (op, "did not move the camera")

    empty = ("local n=0 for _,a in ipairs(df.global.world.status.announcement_alert) do "
             "if #a.announcement_id+#a.report_unid==0 then n=n+1 end end print(n)")
    call("test.announce", {"text": "A test notice to clear."})
    mine = [a["id"] for a in call("core.announcements", {"limit": 200})["data"]["announcements"]
            if "test notice to clear" in a["text"]]
    cleared = call("core.clear_announcements", {"ids": mine})["data"]
    assert cleared["removed"] and lua_line(empty) == "0", cleared
    call("core.clear_announcements", {"all": True})
    assert lua_line("print(#df.global.world.status.announcement_alert)") == "0"


def test_kitchen_nobles_locations():
    """Cooking bans, mandates, the Rooms tab and what locations are worth."""
    call("test.create_item", {"item": "PLANT:MUSHROOM_HELMET_PLUMP:STRUCTURAL",
                              "material": "PLANT:MUSHROOM_HELMET_PLUMP:STRUCTURAL"})

    def helmets():
        rows = call("kitchen.list")["data"]["ingredients"]
        return next(r for r in rows if "plump helmet" in r["name"] and r["type"] == "PLANT")

    call("kitchen.set_cooking", {"what": "plump helmet", "cook": True})
    assert helmets()["cook"] and helmets()["gives_seed"], helmets()
    changed = call("kitchen.set_cooking", {"what": "crops", "cook": False})["data"]["changed"]
    assert changed and not helmets()["cook"], changed
    assert call("kitchen.set_cooking", {"what": "no such thing", "cook": False}, expect_ok=False)

    before = len(call("nobles.demands")["data"]["mandates"])
    call("test.create_mandate")
    mandates = call("nobles.demands")["data"]["mandates"]
    assert len(mandates) == before + 1 and mandates[-1]["kind"] == "Make", mandates
    assert mandates[-1]["item"] == "door" and mandates[-1]["remaining"] == 2, mandates
    assert call("fort.attention")["data"]["nobles"]["mandates"]

    uid = call("units.list", {"limit": 1})["data"]["units"][0]["id"]
    sheet = json.loads(cli([DFCTL, "--profile", PROFILE, "nobles.rooms_ui", f"unit_id={uid}"]).stdout)
    assert sheet["ok"] and [r["room"] for r in sheet["data"]["rooms"]] == ["office", "bedroom", "dining", "tomb"], sheet
    assert all(r["value"] >= 0 and r["enough"] == (r["value"] >= r["needs_value"]) for r in sheet["data"]["rooms"]), sheet
    # the macro's two halves, called as operations so that coverage sees them
    call("nobles.room_sheet_ui", {"unit_id": uid})
    frames_drawn()
    call("nobles.room_sheet_read_ui")
    assert call("core.status")["data"]["focus"] == "dwarfmode/Default"
    taverns = lambda: [l for l in call("zone.locations")["data"]["locations"] if l["type"] == "INN_TAVERN"]
    if not taverns():
        x, y = find_spot(3, 3)
        call("zone.create", {"type": "MeetingHall", "location": "tavern", "x": x, "y": y, "z": ov_z(),
                             "width": 3, "height": 3})
    tavern, dwarf = taverns()[0], call("units.list")["data"]["units"][-1]
    def post(role, location=tavern["id"], **kw):
        return call("zone.assign_role", {"location": location, "role": role, "unit_id": dwarf["id"]}, **kw)

    holds = lambda: [s["role"] for s in taverns()[0]["staff"] if s["unit_id"] == dwarf["id"]]
    post("TAVERN_KEEPER", location=999999, expect_ok=False)
    post("DOCTOR", expect_ok=False)   # a hospital's post
    post("PERFORMER", expect_ok=False)
    post("TAVERN_KEEPER")
    assert holds() == ["TAVERN_KEEPER"], holds()
    assert post("TAVERN_KEEPER")["data"]["already"] is True
    spare = lua_line("local n=0 for _,o in ipairs(df.global.world.occupations.all) do "
                     f"if o.location_id=={tavern['id']} and o.site_id==df.global.plotinfo.site_id and o.unit_id==-1 "
                     "and o.type==df.occupation_type.TAVERN_KEEPER then n=n+1 end end print(n)")
    assert int(spare) >= 1, spare
    # a performer is clicked, and takes them off the post they held
    call("zone.assign_role_ui", {"location": tavern["id"], "role": "TAVERN_KEEPER", "unit_id": dwarf["id"]},
         expect_ok=False)
    call("zone.assign_role_ui", {"location": tavern["id"], "role": "PERFORMER", "unit_id": dwarf["id"]})
    assert holds() == ["PERFORMER"], holds()
    post("TAVERN_KEEPER")
    assert holds() == ["TAVERN_KEEPER"], holds()

    # a priest: only a temple to a religion, a follower, and only once it has the value
    temples = lambda: [l for l in call("zone.locations")["data"]["locations"] if l["type"] == "TEMPLE"]
    priest = {"unit_id": dwarf["id"]}
    r = call("zone.assign_priest", {"location": tavern["id"], **priest}, expect_ok=False)
    assert "organized religion" in r["error"], r
    had = {l["id"] for l in temples()}
    x, y = find_spot(3, 3)
    call("zone.create", {"type": "MeetingHall", "location": "temple", "x": x, "y": y, "z": ov_z(),
                         "width": 3, "height": 3})
    tid = next(l for l in temples() if l["id"] not in had)["id"]
    # test-only edits: dedicate it to a religion, and make the dwarf follow that religion
    # one no citizen follows and with no post here yet, so an earlier run on this fort does not matter
    religion = lua_line(
        "local used={} for _,u in ipairs(dfhack.units.getCitizens()) do "
        "local hf=df.historical_figure.find(u.hist_figure_id) "
        "for _,k in ipairs(hf and hf.entity_links or {}) do used[k.entity_id]=true end end "
        "for _,e in ipairs(df.global.world.entities.all) do local priestly=false "
        "for _,p in ipairs(e.positions.own) do priestly = priestly or p.code=='PRIEST' end "
        "for _,a in ipairs(e.positions.assignments) do if a.st_id==df.global.plotinfo.site_id then used[e.id]=true end end "
        "if e.type==df.historical_entity_type.Religion and priestly and not used[e.id] then "
        "for _,l in ipairs(df.global.world.world_data.active_site[0].buildings) do "
        f"if l.id=={tid} then l.deity_type=df.religious_practice_type.RELIGION_ENID l.deity_data.Religion=e.id "
        "end end print(e.id) break end end")
    assert religion.strip().isdigit(), f"no religion with a priest post in this world: {religion!r}"
    r = call("zone.assign_priest", {"location": tid, **priest}, expect_ok=False)
    assert "follows" in r["error"], r
    lua_line(f"local u=df.unit.find({dwarf['id']}) df.historical_figure.find(u.hist_figure_id).entity_links:insert('#',"
             f"{{new=df.histfig_entity_link_memberst,entity_id={religion},link_strength=100}}) print('ok')")
    r = call("zone.assign_priest", {"location": tid, **priest}, expect_ok=False)
    assert "until it is a temple" in r["error"], r
    holy = next(l for l in temples() if l["id"] == tid)["priesthood"]
    assert dwarf["id"] in [f["unit_id"] for f in holy["eligible"]], holy
    stranger = next(u for u in call("units.list")["data"]["units"] if u["id"] != dwarf["id"])
    r = call("zone.assign_priest", {"location": tid, "unit_id": stranger["id"]}, expect_ok=False)
    assert "these are: unit_id" in r["error"] and str(dwarf["id"]) in r["error"], r
    # ten worshippers are more than the test fort has: put the empty post there directly
    lua_line(f"local r=df.historical_entity.find({religion}) local a=df.entity_position_assignment:new() "
             "a.id=r.positions.next_assignment_id r.positions.next_assignment_id=a.id+1 "
             "for _,p in ipairs(r.positions.own) do if p.code=='PRIEST' then a.position_id=p.id end end "
             "a.st_id=df.global.plotinfo.site_id a.histfig=-1 a.histfig2=-1 "
             "r.positions.assignments:insert('#',a) print('ok')")
    assert call("zone.assign_priest", {"location": tid, **priest})["data"]["recognized_now"] is False
    holy = next(l for l in temples() if l["id"] == tid)["priesthood"]
    assert [p["unit_id"] for p in holy["priests"]] == [dwarf["id"]] and holy["members"] >= 1, holy
    assert call("zone.assign_priest", {"location": tid, **priest})["data"]["already"] is True

    # replacing the holder
    other = next(u for u in call("units.list")["data"]["units"] if u["id"] != dwarf["id"])
    lua_line(f"local u=df.unit.find({other['id']}) df.historical_figure.find(u.hist_figure_id).entity_links:insert('#',"
             f"{{new=df.histfig_entity_link_memberst,entity_id={religion},link_strength=100}}) print('ok')")
    r = call("zone.assign_priest", {"location": tid, "unit_id": other["id"]}, expect_ok=False)
    assert "replace=true" in r["error"], r
    assert call("zone.assign_priest", {"location": tid, "unit_id": other["id"], "replace": True})["data"]["replaced"]
    holy = next(l for l in temples() if l["id"] == tid)["priesthood"]
    assert [p["unit_id"] for p in holy["priests"]] == [other["id"]], holy

    # no high priest post until it is recognized, and that takes a temple complex
    r = call("zone.assign_priest", {"location": tid, **priest, "post": "high_priest"}, expect_ok=False)
    assert "recognize_high_priest_ui" in r["error"], r
    call("zone.assign_priest", {"location": tid, **priest, "post": "pope"}, expect_ok=False)
    r = call("zone.high_priest_ui", {"location": tid}, expect_ok=False)
    assert "temple complex" in r["error"], r
    r = call("zone.recognize_high_priest_ui", {"location": tid}, expect_ok=False)
    assert "temple complex" in r["error"], r
    call("zone.high_priest_ui", {"location": 999999}, expect_ok=False)
    # test-only edit: call it a temple complex, to pass the checks (nothing is clicked)
    lua_line(f"for _,l in ipairs(df.global.world.world_data.active_site[0].buildings) do if l.id=={tid} then "
             "l:getContents().location_tier=2 end end print('ok')")
    assert call("zone.high_priest_ui", {"location": tid})["data"]["zone"]

    # founding a temple to a chosen faith
    faiths = call("zone.religions")["data"]
    assert any(f["religion"] == int(religion) for f in faiths["religions"]), faiths
    x, y = find_spot(3, 3)
    where = {"type": "MeetingHall", "location": "temple", "x": x, "y": y, "z": ov_z(), "width": 3, "height": 3}
    call("zone.create", {**where, "religion": 999999}, expect_ok=False)
    had = {l["id"] for l in temples()}
    call("zone.create", {**where, "religion": int(religion)})
    new = next(l for l in temples() if l["id"] not in had)
    assert new["priesthood"]["religion"], new


def test_furniture_needs_an_item():
    """Placing more furniture than the fort has is refused, not left to be cancelled."""
    z = ov_z()

    def place():
        x, y = find_spot(1, 1)
        return cli([DFCTL, "--profile", PROFILE, "build.furniture",
                    json.dumps({"type": "Slab", "x": x, "y": y, "z": z})])

    placed = []
    try:
        for _ in range(20):   # use up whatever slabs there are
            r = json.loads(place().stdout)
            if not r["ok"]:
                break
            placed.append(r["data"]["id"])
        assert "needs 1 slab, 0 unclaimed" in r["error"], r
        call("test.create_item", {"item": "SLAB", "material": "INORGANIC:GRANITE"})
        x, y = find_spot(1, 1)
        at = {"type": "Slab", "x": x, "y": y, "z": z}
        call("build.furniture", dict(at, material="platinum"), expect_ok=False)
        call("build.furniture", dict(at, item_id=999999999), expect_ok=False)
        picked = call("build.furniture", dict(at, material="granite"))["data"]
        assert "granite" in picked["item"] and picked["item_id"] >= 0, picked
        call("build.remove", {"id": picked["id"]})
        assert call("memorial.list")["data"]["unhonoured"] is not None
        call("memorial.engrave", {"unit_id": 999999999}, expect_ok=False)
        # a crime cannot be staged: tests/test_fixtures.py covers the rest
        assert call("justice.cases")["data"]["cases"] is not None
        assert call("justice.reports")["data"]["reports"] is not None
        call("justice.interrogate", {"case": 999999, "unit_id": 1}, expect_ok=False)
        call("justice.conviction_target", {"case": 999999, "unit_id": 1}, expect_ok=False)
        r = json.loads(place().stdout)
        assert r["ok"], r
        placed.append(r["data"]["id"])
        again = json.loads(place().stdout)
        assert "needs 1 slab" in again["error"] and "already promised" in again["error"], again
    finally:
        for i in placed:
            call("build.remove", {"id": i})


def test_build_needs_materials():
    """No placement the fort can't supply: the game would cancel it and the building vanishes."""
    z = ov_z()
    held = [i["id"] for kind in ("WOOD", "BLOCKS", "BAR", "BOULDER")
            for i in call("items.list", {"type": kind, "limit": 1000})["data"]["items"]
            if not i["forbidden"]]
    built = []

    def place(op, args, w=1, h=1):
        x, y = find_spot(w, h)
        r = json.loads(cli([DFCTL, "--profile", PROFILE, op,
                            json.dumps({**args, "x": x, "y": y, "z": z})]).stdout)
        if r["ok"]:
            built.append(r["data"]["id"])
        return r

    bridge = {"width": 3, "height": 1, "direction": "up"}
    try:
        call("items.set_flag", {"ids": held, "flag": "forbid", "enabled": True})
        before = call("build.list")["data"]["count"]
        for op, args, size in (("build.bridge", bridge, (3, 1)), ("build.workshop", {"type": "Masons"}, (3, 3)),
                               ("build.construction", {"type": "Floor"}, (1, 1))):
            r = place(op, args, *size)
            assert not r["ok"] and "building material" in r["error"], (op, r)
        assert call("build.list")["data"]["count"] == before, "a refused placement left a building"
        call("test.create_item", {"item": "WOOD", "material": "PLANT:OAK:WOOD"})
        r = place("build.trade_depot", {}, 5, 5)
        assert not r["ok"] and "needs 3" in r["error"] and "1 unclaimed" in r["error"], r
        assert place("build.bridge", bridge, 3, 1)["ok"]
        r = place("build.construction", {"type": "Floor"})
        assert not r["ok"] and "already promised" in r["error"], r   # the log is the bridge's
    finally:
        for i in built:
            call("build.remove", {"id": i})
        call("items.set_flag", {"ids": held, "flag": "forbid", "enabled": False})


def supplies():
    return call("fort.vitals")["data"]["supplies"]


def test_hidden_items_not_counted():
    before = supplies()
    r = call("test.create_item", {"item": "BOULDER", "material": "GRANITE"})["data"]
    seen = supplies()
    assert seen["boulders"] == before["boulders"] + 1, (before, seen)
    assert call("world.tile", {"x": 2, "y": 2, "z": 5})["data"]["hidden"] is True
    call("test.move_item", {"id": r["ids"][0], "x": 2, "y": 2, "z": 5})
    assert supplies()["boulders"] == before["boulders"], "an item on an undiscovered tile was counted"


def test_roster_and_labor_gaps():
    rows = call("units.roster")["data"]["units"]
    assert rows and all({"id", "name", "idle", "skills", "posts"} <= set(r) and ("labors" in r) != ("labors_off" in r)
                        for r in rows), rows
    skilled = call("units.roster", {"skill": "MINING"})["data"]["units"]
    levels = [r["level"] for r in skilled]
    assert skilled and levels == sorted(levels, reverse=True) and skilled[0]["skills"][0].startswith("MINING "), skilled
    by_labor = call("units.roster", {"skill": "MINE"})["data"]["units"]
    assert [r["id"] for r in by_labor] == [r["id"] for r in skilled], (by_labor, skilled)
    assert all(r["idle"] for r in call("units.roster", {"idle": True})["data"]["units"])
    assert "MINING" in call("units.roster", {"skill": "nonsense"}, expect_ok=False)["error"]

    snap = call("units.labor_snapshot")["data"]
    try:
        for r in rows:
            call("units.set_labor", {"id": r["id"], "labors": ["MINE", "BREWER"], "enabled": False})
        gaps = " | ".join(call("units.suggest_labors")["data"]["gaps"])
        assert "nobody can brew" in gaps and "has MINE off" in gaps, gaps
        call("units.set_labor", {"id": skilled[0]["id"], "labors": ["MINE"], "enabled": True})
        gaps = " | ".join(call("units.suggest_labors")["data"]["gaps"])
        assert "has MINE off" not in gaps, gaps
    finally:
        call("units.restore_labors", {"snapshot": snap})


def test_wealth_and_exports():
    v = call("fort.vitals")["data"]
    assert v["wealth"]["created"] > 0 and {"imported", "exported"} <= set(v["wealth"]), v["wealth"]
    before = v["exports"]
    call("test.create_item", {"item": "GOBLET", "material": "INORGANIC:GRANITE"})
    after = call("fort.vitals")["data"]["exports"]
    assert after["goods_count"] == before["goods_count"] + 1, (before, after)
    assert after["goods_value"] > before["goods_value"], (before, after)
    assert after["made_this_season"] == before["made_this_season"] + 1, (before, after)
    assert {"with_work", "without_work"} <= set(after["craft_workshops"]) and "caravans" in after, after
    assert {"built", "empty"} <= set(call("fort.vitals")["data"]["operations"]["workshops"])
    new = call("test.create_item", {"item": "GOBLET", "material": "INORGANIC:GRANITE"})["data"]["ids"][0]
    call("core.pulse", {"ticks": 200, "seconds": 5, "bail_on_notice": False})
    pulse_over()
    age = call("items.detail", {"id": new})["data"]["age"]
    assert 15 <= age <= 25, f"item age after 200 ticks is {age}, expected about 20"


def test_migrants_and_history():
    state_path = ROOT / "test-state" / "run" / "fort-vitals-state.json"
    v = call("fort.vitals")["data"]
    state = json.loads(state_path.read_text())
    key = next(k for k in state if k.startswith(v["fort"] + "|"))
    # forget one citizen, so the next look sees an arrival
    gone = next(iter(state[key]["known_ids"]))
    del state[key]["known_ids"][gone]
    state[key]["waves"] = []
    state_path.write_text(json.dumps(state))
    v = call("fort.vitals")["data"]
    wave = v["population"]["last_wave"]
    assert wave["arrivals"] + wave["births"] == 1, wave
    assert v["beds"]["free_for_arrivals"] == max(0, v["beds"]["built"] - v["population"]["alive"]), v["beds"]
    rows = call("fort.history")["data"]["seasons"]
    row = rows[-1]
    assert row["season"].startswith(str(v["date"]["year"])) and row["population"] == v["population"]["alive"], rows
    for k in ("arrivals", "exported", "wealth", "mood", "food", "drink", "bedrooms"):
        assert k in row, (k, row)


def test_attention():
    """fort.attention against fixtures: a patient, a loose artifact, soldiers without gear."""
    leave_menus()
    a = call("fort.attention")["data"]
    assert isinstance(a["stranded"], (list, dict)), a   # warn-stranded loads and answers
    assert isinstance(a["hospital"], bool), a
    assert not a["hospitals_without_doctor"] or a["hospital"], a

    # a hospital is staffed by its own doctor, not by the chief medical dwarf
    x, y = find_spot(3, 3)
    call("zone.create", {"type": "MeetingHall", "location": "hospital", "x": x, "y": y, "z": ov_z(),
                         "width": 3, "height": 3})
    hospital = max(l["id"] for l in call("zone.locations")["data"]["locations"] if l["type"] == "HOSPITAL")
    medic = call("units.list")["data"]["units"][0]["id"]
    call("nobles.assign", {"position": "CHIEF_MEDICAL_DWARF", "unit_id": medic})
    assert hospital in call("fort.attention")["data"]["hospitals_without_doctor"]
    call("zone.assign_role", {"location": hospital, "role": "DOCTOR", "unit_id": medic})
    assert hospital not in (call("fort.attention")["data"]["hospitals_without_doctor"] or [])

    # a hospital with nothing to nurse with is said before anyone is hurt
    short = lambda: set(call("fort.attention")["data"]["hospital_short"] or [])
    call("test.create_item", {"item": "BUCKET", "material": "PLANT:OAK:WOOD"})
    assert "bucket" not in short(), short()
    stored = lua_line("local n=0 for _,i in ipairs(df.global.world.items.other.BAR) do "
                      "local m=dfhack.matinfo.decode(i); if m and m.material.flags.SOAP then n=n+1 end end print(n)")
    assert ("soap" in short()) == (stored == "0"), (stored, short())
    if stored == "0":   # and why: each missing link is named
        why = " ".join(call("fort.attention")["data"]["soap_blockers"])
        assert any(w in why for w in ("no Soap Maker", "no lye", "no tallow", "makings are there")), why
        call("workorder.add", {"job": "MakeAsh", "amount_total": 1})
        call("workorder.add", {"job": "CustomReaction", "reaction": "RENDER_FAT", "amount_total": 1})
    call("test.create_item", {"item": "BAR", "material": "CREATURE:DWARF:SOAP"})
    assert "soap" not in short(), short()
    assert call("fort.vitals")["data"]["population"]["residents"] >= 0
    assert a["hostiles"] >= 0 and a["stressed"] >= 0, a
    citizens = call("units.list", {"limit": 2000})["data"]["units"]
    squad = {u["id"] for u in citizens if u.get("squad_id", -1) >= 0}
    assert {u["id"] for u in a["soldiers_missing_gear"] or []} <= squad, a
    assert a["soldiers"] == len(squad), a

    unit = citizens[-1]["id"]
    heal_citizens()
    call("test.set_health", {"id": unit})
    try:
        hurt = [u for u in call("fort.attention")["data"]["wounded"] if u["id"] == unit]
        assert hurt and "diagnosis" in hurt[0]["needs"], hurt
        # an unsized record crashes the game much later: see test.set_health
        assert lua_line(f"local u=df.unit.find({unit}) print(#u.health.body_part_flags == "
                        "#u.body.components.body_part_status)") == "true"
    finally:
        call("test.set_health", {"id": unit, "needs_diagnosis": False})
    assert unit not in {u["id"] for u in call("fort.attention")["data"]["wounded"] or []}

    item = call("test.create_item", {"item": "GOBLET", "material": "INORGANIC:GRANITE"})["data"]["ids"][0]
    call("test.set_artifact", {"id": item})
    try:
        assert item in {i["id"] for i in call("fort.attention")["data"]["loose_artifacts"]}
    finally:
        call("test.set_artifact", {"id": item, "artifact": False})


def test_display():
    """An artifact goes onto a built pedestal and leaves the unplaced list."""
    leave_menus()
    stock_materials()
    made = call("test.create_item", {"item": "TOOL:ITEM_TOOL_PEDESTAL", "material": "INORGANIC:GRANITE"})["data"]
    assert made["created"] == 1, made
    item = call("test.create_item", {"item": "GOBLET", "material": "INORGANIC:GRANITE"})["data"]["ids"][0]
    call("test.set_artifact", {"id": item})

    def pulse_until(done):
        return play(done, 30000)

    def listed():
        return [a for a in call("fort.attention")["data"]["loose_artifacts"] or [] if a["id"] == item]

    x, y = find_spot(1, 1)
    stand = call("build.furniture", {"type": "DisplayFurniture", "x": x, "y": y, "z": ov_z()})["data"]
    try:
        assert listed() and listed()[0]["type"] == "GOBLET", ("not listed at first", listed())
        call("build.display", {"id": stand["id"], "item_id": 99999999}, expect_ok=False)

        def built():
            return any(b["id"] == stand["id"] and b["build_stage"] == b["max_build_stage"]
                       for b in call("build.list", {"type": "DisplayFurniture"})["data"]["buildings"])
        assert pulse_until(built), "pedestal never built"
        r = call("build.display", {"id": stand["id"], "item_id": item})["data"]
        assert r["assigned"] and r["changed"], r
        assert listed()[0]["display_id"] == stand["id"], listed()
        assert pulse_until(lambda: not listed()), ("never placed", listed())
        assert call("build.display", {"id": stand["id"], "item_id": item, "assigned": False})["data"]["changed"]
        assert listed() and "display_id" not in listed()[0], ("after taking it off", listed(), lua_line(f"local i=df.item.find({item}) local f=i.flags print(('building=%s,job=%s,inv=%s,refs=%d'):format(f.in_building, f.in_job, f.in_inventory, #i.general_refs))"))
    finally:
        call("test.set_artifact", {"id": item, "artifact": False})
        call("build.remove", {"id": stand["id"]})


def test_strange_mood():
    """A forced mood is listed with what it wants, then taken away again."""
    leave_menus()
    assert not call("fort.attention")["data"]["moods"], "the test world already has a mood"
    # strangemood does nothing, silently, if the dwarf it picks is busy
    lua_line("for _,u in ipairs(dfhack.units.getCitizens()) do if not u.flags1.had_mood then "
             "if u.job.current_job then dfhack.job.removeJob(u.job.current_job) end "
             "dfhack.run_command('strangemood', '--force', '--type', 'fey', '--skill', 'stonecrafter', "
             "'--id', tostring(u.id)) break end end print('done')")
    try:
        moods = call("fort.attention")["data"]["moods"]
        assert len(moods) == 1 and moods[0]["mood"] == "Fey" and moods[0]["days"] == 0, moods
        assert moods[0]["waiting_for"] and not moods[0]["working"], moods
        assert call("fort.status")["data"]["moods"][0]["unit_id"] == moods[0]["unit_id"]
        assert call("units.detail", {"id": moods[0]["unit_id"]})["data"]["mood"] == "Fey"
    finally:
        # all of it: left with the flag and countdown, the dwarf goes insane days later
        lua_line("for _,u in ipairs(dfhack.units.getCitizens()) do if u.mood >= 0 then u.mood = -1 "
                 "u.flags1.has_mood = false u.job.mood_timeout = 0 u.job.mood_skill = -1 "
                 "if u.job.current_job then dfhack.job.removeJob(u.job.current_job) end end end print('done')")
    assert not call("fort.attention")["data"]["moods"]


def test_petitions():
    leave_menus()
    first = call("test.create_petition")["data"]["id"]
    second = call("test.create_petition")["data"]["id"]
    rows = {p["id"]: p for p in call("petitions.list")["data"]["petitions"]}
    assert rows[first]["kind"] == "Residency" and rows[first]["who"], rows
    assert call("fort.attention")["data"]["petitions_pending"] == len(rows)
    call("petitions.select_ui", {"id": first}, expect_ok=False)   # the screen is closed
    r = call("petitions.answer_ui", {"id": 999999, "answer": "deny"}, expect_ok=False)
    assert str(first) in r["error"], r
    call("petitions.answer_ui", {"id": first, "answer": "maybe"}, expect_ok=False)
    assert call("petitions.answer_ui", {"id": second, "answer": "deny"})["data"]["answer"] == "deny"
    assert call("petitions.answer_ui", {"id": first, "answer": "approve"})["data"]["answered"] == first
    left = {p["id"] for p in call("petitions.list")["data"]["petitions"] or []}
    assert not left & {first, second}, left
    assert focus() == "dwarfmode/Default", focus()
    # temple and guildhall requests: approved ones are listed as promised until built
    call("test.create_petition", {"kind": "nonsense"}, expect_ok=False)
    for kind, extra in (("temple", {"type": "Temple"}),
                        ("guildhall", {"type": "MeetingHall", "location": "guildhall", "profession": "MASON"})):
        pid = call("test.create_petition", {"kind": kind})["data"]["id"]
        row = {p["id"]: p for p in call("petitions.list")["data"]["petitions"]}[pid]
        assert row["wants"] == kind.upper() and row["needs_value"] == 2000, row
        answered = call("petitions.answer_ui", {"id": pid, "answer": "approve"})["data"]
        assert "fixture_saved" not in answered, "the test world must not become a fixture"
        promised = {p["id"]: p for p in call("petitions.list")["data"]["promised"]}
        assert pid in promised and not {first, second} & set(promised), promised
        # an earlier run may have left a matching place in this world
        if "best_value" not in promised[pid]:
            assert "zone.create" in promised[pid]["missing"][0], promised[pid]
        x, y = find_spot(3, 3)
        args = dict(extra, x=x, y=y, z=ov_z(), width=3, height=3)
        if kind == "temple":
            args["petition"] = pid
        zone = call("zone.create", args)["data"]
        assert zone.get("location_id") is not None, zone
        if kind == "temple":   # dedicated to the religion that asked, not to nobody
            place = {l["id"]: l for l in call("zone.locations")["data"]["locations"]}[zone["location_id"]]
            assert place.get("priesthood", {}).get("religion"), place
        missing = " ".join({p["id"]: p for p in call("petitions.list")["data"]["promised"]}[pid]["missing"])
        assert "worth" in missing and ("priesthood" in missing) == (kind == "temple"), missing


def test_guildhall_link():
    """A guildhall is recorded with its guild, as the Locations screen does it."""
    # The test fort has no guild of its own: lend it one from elsewhere in the world.
    guild, profession = lua_line(
        "for _,e in ipairs(df.global.world.entities.all) do if e.type==df.historical_entity_type.Guild "
        "and #e.guild_professions>0 then local site=df.global.plotinfo.site_id e.site_links:insert('#',"
        "{new=df.entity_site_link,target=site,entity_id=e.id,link_strength=100}) "
        "print(e.id..':'..df.profession[e.guild_professions[0].profession]) return end end").split(":")
    halls = lua_line(f"local e=df.historical_entity.find({guild}) local t={{}} for _,l in ipairs(e.site_links) do "
                     "if l.target==df.global.plotinfo.site_id then for _,p in ipairs(l.ab_profile) do t[#t+1]=p.id..'' end "
                     "end end print('['..table.concat(t,',')..']')")
    assert halls == "[]", halls

    def recorded() -> str:
        return lua_line(f"local e=df.historical_entity.find({guild}) local t={{}} for _,l in ipairs(e.site_links) do "
                        "if l.target==df.global.plotinfo.site_id then for _,p in ipairs(l.ab_profile) do "
                        "t[#t+1]=p.id..(p.purpose_flag.headquarters and 'h' or '') end end end "
                        "print('['..table.concat(t,',')..']')")

    try:
        x, y = find_spot(3, 3)
        zone = call("zone.create", {"type": "MeetingHall", "location": "guildhall", "profession": profession,
                                    "x": x, "y": y, "z": ov_z(), "width": 3, "height": 3})["data"]
        assert recorded() == f"[{zone['location_id']}h]", recorded()
        assert call("zone.link_guildhalls")["data"]["count"] == 0, "linked twice"
        # a hall the guild was never told about
        lua_line(f"for _,l in ipairs(df.historical_entity.find({guild}).site_links) do "
                 "while #l.ab_profile>0 do l.ab_profile:erase(0) end end print('ok')")
        linked = call("zone.link_guildhalls")["data"]["linked"]
        assert zone["location_id"] in [row["location"] for row in linked], linked
        assert f"{zone['location_id']}h" in recorded(), recorded()
        call("zone.remove", {"id": zone["id"]})
        assert str(zone["location_id"]) not in recorded(), recorded()
    finally:
        lua_line(f"local e=df.historical_entity.find({guild}) for i=#e.site_links-1,0,-1 do "
                 "if e.site_links[i].target==df.global.plotinfo.site_id then e.site_links:erase(i) end end print('ok')")


def test_stone_and_export_orders():
    stock_materials()
    leave_menus()
    before = call("fort.attention")["data"]["stone"]
    call("workorder.apply_set", {"name": "nonsense"}, expect_ok=False)
    if not before["craft_workshops"]:
        x, y = find_spot(3, 3)
        call("test.create_item", {"item": "BOULDER", "material": "INORGANIC:GRANITE", "count": 3})
        shop = call("build.workshop", {"type": "Craftsdwarfs", "x": x, "y": y, "z": ov_z()})["data"]["id"]
        call("test.finish_building", {"id": shop})
    call("test.create_item", {"item": "BOULDER", "material": "INORGANIC:GRANITE", "count": 5})
    s = call("fort.attention")["data"]["stone"]
    assert s["craft_workshops"] >= 1 and s["usable"] >= 5 and s["kinds"].get("granite", 0) >= 5, s
    first = call("workorder.apply_set", {"name": "exports"})["data"]["orders"]
    again = call("workorder.apply_set", {"name": "exports"})["data"]["orders"]
    assert [o["id"] for o in first] == [o["id"] for o in again], (first, again)
    assert {o["change"] for o in again} == {"already there"}, again
    rows = {o["id"]: o for o in call("workorder.list")["data"]["orders"]}
    assert all(rows[o["id"]]["state"] for o in first), rows
    for o in first:
        call("workorder.cancel", {"id": o["id"]})


def test_basic_orders():
    stock_materials()
    leave_menus()
    have = {b["id"] for b in call("build.list", {"type": "Workshop", "limit": 1000})["data"]["buildings"]}
    x, y = find_spot(3, 3)
    call("test.create_item", {"item": "BOULDER", "material": "INORGANIC:GRANITE", "count": 3})
    shop = call("build.workshop", {"type": "Clothiers", "x": x, "y": y, "z": ov_z()})["data"]["id"]
    assert shop not in have
    call("test.finish_building", {"id": shop})
    kept = {o["id"] for o in call("workorder.list")["data"]["orders"] or []}
    call("workorder.apply_set", {"name": "basics", "population": 0}, expect_ok=False)
    first = call("workorder.apply_set", {"name": "basics", "population": 20})["data"]
    made = {o["job"]: o["id"] for o in first["orders"]}
    assert {"shirts", "trousers", "shoes", "silk shirts", "yarn shirts", "yarn shoes"} <= set(made), first
    assert any(line.startswith("meals:") for line in first["skipped"]), first
    again = call("workorder.apply_set", {"name": "basics", "population": 20})["data"]["orders"]
    assert {o["id"] for o in again} == set(made.values()), (first, again)
    assert {o["change"] for o in again} == {"already there"}, again
    bigger = call("workorder.apply_set", {"name": "basics", "population": 120})["data"]["orders"]
    assert {o["id"] for o in bigger} == set(made.values()), bigger
    assert any(o["change"] != "already there" for o in bigger), bigger
    brewing = call("fort.attention")["data"]["brewing"]
    if "drink from plants" in made or "drink from fruit" in made:
        assert brewing["order_limit"] == 1200, brewing
    for i in set(made.values()) - kept:
        call("workorder.cancel", {"id": i})


def test_long_turn():
    """A background turn over 6 days: refused for a shaky fort, run for a calm one,
    stopped by a notice, and paused if killed."""
    import re
    turn = [sys.executable, str(ROOT / "skills/df-self-improvement/scripts/turn.py"), "--profile", PROFILE]

    def run(*args):
        return subprocess.run(turn + list(args), input="", capture_output=True, text=True, timeout=200)

    def finish(first):
        out = latest = first.stdout
        while "STILL RUNNING" in latest:
            latest = run("--wait").stdout
            out += latest
        return out

    def paused():
        return call("core.status")["data"]["paused"]

    leave_menus()
    heal_citizens()   # a long turn refuses to start with anyone hurt
    # and with a broker asked for and nobody going, which the trade tests can leave behind
    lua_line("for _,d in ipairs(df.global.world.buildings.other.TRADE_DEPOT) do "
             "d.trade_flags.trader_requested = false end print('done')")
    out = finish(run("--days", "8"))
    stocked = "not stable enough" not in out
    pop = len(call("units.list", {"limit": 2000})["data"]["units"])
    wood = call("test.create_item", {"item": "WOOD", "material": "PLANT:OAK:WOOD", "count": 30})["data"]["ids"]
    for kind, need in (("DRINK", 100), ("PLANT", 100)):
        rows = call("items.list", {"type": kind, "limit": 3000})["data"]["items"]
        row = next(r for r in rows if not (r["forbidden"] or r["trader"]))
        call("test.set_stack", {"id": row["id"], "size": need * pop})
    order = call("workorder.add", {"order": {
        "job": "CustomReaction", "reaction": "BREW_DRINK_FROM_PLANT", "amount_total": 1, "frequency": "Daily",
        "item_conditions": [{"condition": "AtMost", "value": 20 * pop, "item_type": "DRINK"}]}})["data"]["created"]["id"]
    call("nobles.assign", {"position": "MANAGER",
                           "unit_id": call("units.list", {"limit": 1})["data"]["units"][0]["id"]})
    still = None
    if not call("fort.attention")["data"]["brewing"]["stills"]:
        x, y = find_spot(3, 3)
        call("test.create_item", {"item": "BOULDER", "material": "INORGANIC:GRANITE", "count": 3})
        still = call("build.workshop", {"type": "Still", "x": x, "y": y, "z": ov_z()})["data"]["id"]
        call("test.finish_building", {"id": still})
    assert wood and (stocked or still is not None or pop), out

    out = finish(run("--days", "8"))
    assert "LONG TURN started" in out and "not stable" not in out, out
    days = float(re.search(r"\((\d+\.\d) days passed\), paused", out)[1])
    assert days >= 7.9 or "STOPPED" in out, out
    assert paused(), out

    child = subprocess.Popen(turn + ["--days", "20"], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, text=True)
    wait_until(lambda: call("core.pulse_state")["data"]["active"], "the long turn never started running")
    call("test.announce", {"text": "A test goblin waves."})
    out = child.communicate(timeout=200)[0]
    while "STILL RUNNING" in out:
        out = run("--wait").stdout
    assert "test goblin" in out and paused(), out

    child = subprocess.Popen(turn + ["--days", "20"], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, text=True)
    pid = int(re.search(r"process (\d+)", child.stdout.readline())[1])
    wait_until(lambda: call("core.pulse_state")["data"]["active"], "the long turn never started running")
    second = run("--days", "1")
    assert "still running" in second.stdout, second.stdout
    os.kill(pid, signal.SIGKILL)
    child.communicate(timeout=60)
    pulse_over()   # the game's own timer ends the day it was running
    assert paused(), "the game kept running after the turn was killed"
    call("workorder.cancel", {"id": order})


def test_diplomacy():
    status = call("diplomacy.status")["data"]
    assert not status["screen_open"], status
    logs = call("diplomacy.items", {"category": "Wood"})["data"]
    assert logs["total"] > 1, logs
    # every category's names can be built from the civilization's lists
    for category in ("Cloth", "Food", "Fuel", "Bars", "Anvils", "Picks", "Armor", "Clothing", "Leather", "Weapons", "Pets",
                     "Miscellaneous", "Tools", "CutGems", "Bags"):
        call("diplomacy.items", {"category": category})
    call("diplomacy.items", {"category": "Nonsense"}, expect_ok=False)
    call("diplomacy.request", {"category": "Wood"}, expect_ok=False)
    if not status.get("waiting"):
        call("diplomacy.meet_ui", expect_ok=False)
    call("diplomacy.finish_ui", expect_ok=False)
    # choosing a baron needs a meeting the test world cannot stage: tests/test_fixtures.py
    call("diplomacy.offer_ui", {"answer": "accept"}, expect_ok=False)
    call("diplomacy.candidates", expect_ok=False)
    call("diplomacy.scroll_ui", {"unit_id": 1}, expect_ok=False)
    call("diplomacy.elevate_ui", {"unit_id": 1}, expect_ok=False)


def test_every_op_has_a_passing_call():
    ops = {o["name"] for o in call("core.catalog")["data"]["operations"]}
    # squad_create can only succeed once per test world (see test_squad_create).
    # petitions.select_ui runs inside petitions.answer_ui, which test_petitions checks.
    # A liaison's meeting cannot be staged in the test world: tests/test_liaison.py
    # covers requesting and the meeting's buttons from a saved meeting.
    # embark.info only succeeds on the embark map, before there is a test fort.
    # Choosing a baron and engraving a slab need a saved fort: tests/test_fixtures.py
    untested = ops - succeeded - {"military.squad_create", "petitions.select_ui", "embark.info",
                                  "diplomacy.request", "diplomacy.meet_ui", "diplomacy.finish_ui",
                                  "diplomacy.candidates", "diplomacy.scroll_ui", "memorial.engrave",
                                  "justice.interrogate", "justice.conviction_target"}
    assert not untested, f"operations with no successful test call: {sorted(untested)}"


def speed_up() -> None:
    call("core.status")   # fails clearly if the container or fort is not there
    subprocess.run(["podman", "exec", "df-" + PROFILE, "/opt/df/dfhack-run", "timestream", "set", "fps",
                    str(TEST_FPS)], capture_output=True, check=True)


def main() -> int:
    wanted = testlog.begin("run_tests", sys.argv[1:])
    speed_up()
    leave_menus()  # an open menu blocks core.pulse and core.save
    call("core.pause")
    call("test.set_bookkeeper", {"precision": 100000})   # exact counts, unless a test says otherwise
    tests = [
        ("core.status", test_core_status),
        ("catalog", test_catalog),
        ("world", test_world),
        ("units", test_units),
        ("designations", test_designations),
        ("stockpile/zone/burrow", test_stockpile_and_zone),
        ("build/jobs/workorders", test_build_and_jobs),
        ("forge jobs", test_forge_jobs),
        ("workshop brew/nobles", test_workshop_brew_and_nobles),
        ("items", test_items),
        ("bookkeeper", test_bookkeeper),
        ("military squad create", test_squad_create),  # before anything that creates one
        ("military", test_military),
        ("military uniform/equip", test_military_uniform_and_equip),
        ("squad orders", test_squad_orders),
        ("animals", test_animals),
        ("caged animals", test_caged_animal_release),
        ("screw pump", test_screw_pump),
        ("remove construction", test_remove_construction),
        ("fluid warning", test_fluid_warning),
        ("well", test_well),
        ("looking without lua", test_looking_without_lua),
        ("long reply tip", test_long_reply_tip),
        ("plan walls", test_plan_walls),
        ("glass/husbandry/archery", test_glass_husbandry_archery),
        ("tool work detail", test_tool_work_detail),
        ("dedicate", test_dedicate),
        ("custom work detail", test_custom_work_detail),
        ("secure", test_secure),
        ("statue", test_statue_blocks_the_way),
        ("thoughts", test_thoughts),
        ("theft/seed warnings", test_theft_and_seed_warnings),
        ("agent note", test_agent_note),
        ("standing orders", test_standing_orders),
        ("fort vitals", test_fort_vitals),
        ("pulse auto-pause", test_pulse),
        ("composite/loud validation", test_composite_and_loud_validation),
        ("clothiers/trade telemetry", test_clothiers_and_trade_telemetry),
        ("invalid usage safety", test_invalid_usage_safety),
        ("test-only ops", test_test_only_ops),
        ("ui input", test_ui_input),
        ("zone assign/job suspend", test_zone_assign_and_job_suspend),
        ("stockpile contents", test_stockpile_contents),
        ("link lever/depot access", test_link_lever_and_depot_access),
        ("explain", test_explain),
        ("supply counts", test_supply_counts),
        ("brew with pot only", test_brew_with_pot_only),
        ("designate.progress", test_designate_progress),
        ("hidden items", test_hidden_items_not_counted),
        ("roster/labor gaps", test_roster_and_labor_gaps),
        ("wealth/exports", test_wealth_and_exports),
        ("migrants/history", test_migrants_and_history),
        ("trade", test_trade),
        ("attention", test_attention),
        ("strange mood", test_strange_mood),
        ("display", test_display),
        ("petitions", test_petitions),
        ("stone/export orders", test_stone_and_export_orders),
        ("basic orders", test_basic_orders),
        ("guildhall link", test_guildhall_link),
        ("long turn", test_long_turn),
        ("plan drawings", test_plan),
        ("looks and alerts", test_looks_and_alerts),
        ("kitchen/nobles/locations", test_kitchen_nobles_locations),
        ("furniture needs an item", test_furniture_needs_an_item),
        ("build needs materials", test_build_needs_materials),
        ("core.save", test_save),
        ("diplomacy", test_diplomacy),
        ("op coverage", test_every_op_has_a_passing_call),  # keep last
    ]
    if wanted:
        unknown = [w for w in wanted if not any(w in name for name, _ in tests)]
        if unknown:
            print(f"no group matches {unknown}; groups: {', '.join(name for name, _ in tests)}")
            return 2
        tests = [(name, fn) for name, fn in tests
                 if name != "op coverage" and any(w in name for w in wanted)]
    for name, fn in tests:
        check(name, fn)
    call("core.pause")
    print(f"\n{passed} passed, {failed} failed")
    if failures:
        print("\nFailures:")
        for f in failures:
            print(" -", f)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
