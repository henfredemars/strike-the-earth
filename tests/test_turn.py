#!/usr/bin/env python3
"""turn.py's step handling, with the game replaced by stubs. No container needed."""
import contextlib
import importlib.util
import io
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("turn", ROOT / "skills/df-self-improvement/scripts/turn.py")
turn = importlib.util.module_from_spec(spec)
spec.loader.exec_module(turn)


class Fake(turn.Turn):
    def __init__(self, fail=(), warn=(), stall=False, notice=False):
        super().__init__(ROOT, None)
        self.fail, self.warn, self.stall, self.notice = fail, warn, stall, notice
        self.ran, self.waits = [], 0

    def op(self, name, args=None, wait=False):
        if name in self.fail:
            return {"ok": False, "error": "nope"}
        self.ran.append(name)
        return {"ok": True, "data": {"id": 7}, "warnings": ["careful"] if name in self.warn else []}

    def run(self, days, job=None):
        self.waits += 1
        if self.notice:
            raise turn.Stop("NOTICE: goblin")
        if self.stall and job:
            raise turn.Unfinished("still there")

    def explain(self, job):
        pass


def play(lines, days=0, **kw):
    t = Fake(**kw)
    with contextlib.redirect_stdout(io.StringIO()):
        problem, left = t.play(lines, days)
    return t, problem, left


def failed_step_skips_only_its_dependents():
    lines = ["a = build.workshop type=Still", "workshop.add_job building_id=$a job=x",
             "designate.trees count=5", "wait days=1"]
    t, problem, left = play(lines, fail=("build.workshop",))
    assert problem is None and left == lines[:2], (problem, left)
    assert t.ran == ["designate.trees"] and t.waits == 1, t.ran


def defence_failure_holds_time():
    lines = ["military.equip id=1", "designate.trees count=5", "wait days=1"]
    for kw in ({"fail": ("military.equip",)}, {"warn": ("military.equip",)}):
        t, problem, left = play(lines, days=2, **kw)
        assert problem and t.waits == 0 and "designate.trees" in t.ran, (problem, t.ran)
        assert lines[2] in left, left


def ordinary_warning_does_not_hold_time():
    t, problem, left = play(["designate.trees count=5"], days=1, warn=("designate.trees",))
    assert problem is None and not left and t.waits == 1


def unfinished_wait_goes_on_but_skips_defence():
    lines = ['wait days=1 for="Link"', "build.pull_lever id=3", "designate.trees count=5"]
    t, problem, left = play(lines, days=1, stall=True)
    assert problem is None and left == [lines[1]] and t.ran == ["designate.trees"], (problem, left, t.ran)
    assert t.waits == 2


def notice_stops_everything():
    lines = ["wait days=1", "designate.trees count=5"]
    t, problem, left = play(lines, notice=True)
    assert "goblin" in str(problem) and left == lines and not t.ran


def unfinished_rooms_and_extra_hospitals_are_listed():
    def room(i, x, owner=None):
        return {"id": i, "type": "Bedroom", "pos": {"x": x, "y": 0, "z": 1}, "width": 1, "height": 3,
                "assigned_unit_id": owner}

    def ward(i, location):
        return {"id": i, "type": "MeetingHall", "location_type": "HOSPITAL", "location_id": location}

    class Rooms(Fake):
        def op(self, name, args=None, wait=False):
            data = {"zones": [room(1, 0, owner=9), room(2, 2), ward(3, 1), ward(4, 2)]} if name == "zone.list" \
                else {"buildings": [{"id": 5, "pos": {"x": 0, "y": 2, "z": 1}}]}
            return {"ok": True, "data": data}

    out = Rooms().unfinished_work()
    assert out == ["1 bedrooms have no owner (zones 2)", "1 bedrooms have no chest (zones 2)",
                   "2 hospitals (zones 3, 4); one is usually enough"], out


TESTS = [unfinished_rooms_and_extra_hospitals_are_listed, failed_step_skips_only_its_dependents, defence_failure_holds_time,
         ordinary_warning_does_not_hold_time, unfinished_wait_goes_on_but_skips_defence,
         notice_stops_everything]

if __name__ == "__main__":
    failed = 0
    for fn in TESTS:
        try:
            fn()
            print("ok  ", fn.__name__)
        except Exception as e:
            failed += 1
            print("FAIL", fn.__name__, e)
    print(f"{len(TESTS) - failed}/{len(TESTS)} passed")
    sys.exit(1 if failed else 0)
