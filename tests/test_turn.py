#!/usr/bin/env python3
"""turn.py's step handling, with the game replaced by stubs. No container needed."""
import contextlib
import importlib.util
import io
import os
import pathlib
import sys
import tempfile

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

    def run(self, days, job=None, target=None):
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


def caravan_is_reported_and_message_boxes_are_closed():
    class Caravan(turn.Turn):
        def __init__(self, state):
            super().__init__(ROOT, None)
            self.state, self.ran = state, []

        def op(self, name, args=None, wait=False):
            self.ran.append(name)
            if name == "ui.dismiss_popup":
                return {"ok": True, "data": {"dismissed": 1, "text": ["A caravan  has arrived."]}}
            return {"ok": True, "data": {"caravans": [{"state": self.state, "days_left": 9}],
                                         "goods_at_depot": 0, "next_step": "trade.haul goods=crafts",
                                         "trade_screen_open": True}}

    t = Caravan("AtDepot")
    assert "9 days" in t.trade_line() and "trade.haul" in t.trade_line(), t.trade_line()
    assert "type=CAGE" in t.trade_line(), t.trade_line()
    assert Caravan("Leaving").trade_line() is None
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        t.clear_screen()
    assert "A caravan has arrived." in out.getvalue() and "trade.close_ui" in t.ran, (out.getvalue(), t.ran)


def open_screens_are_closed_but_not_a_meeting():
    class Screen(turn.Turn):
        def __init__(self, *focus):
            super().__init__(ROOT, None)
            self.focus, self.keys = list(focus), 0

        def op(self, name, args=None, wait=False):
            if name == "core.status":
                return {"ok": True, "data": {"focus": self.focus[0]}}
            if name == "ui.press":
                self.keys += 1
                self.focus = self.focus[1:] or self.focus
            return {"ok": True, "data": {}}

    for focus, keys in ((("dwarfmode/Default",), 0), (("dwarfmode/Stocks/dwarfmode/Help", "dwarfmode/Default"), 1),
                        (("dwarfmode/Diplomacy/Requests",), 0), (("title",), 4)):
        t = Screen(*focus)
        with contextlib.redirect_stdout(io.StringIO()):
            t.clear_screen()
        assert t.keys == keys, (focus, t.keys)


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


def new_warning_stops_time_but_not_the_steps_that_answer_it():
    class Warns(Fake):
        def run(self, days, job=None, target=None):
            self.waits += 1
            raise turn.Stop("new warning: no crop set for spring")

    lines = ["wait days=4", "build.farm_set_crop id=7", "build.pull_lever id=3", "wait days=1", "designate.trees"]
    t = Warns()
    with contextlib.redirect_stdout(io.StringIO()):
        problem, left = t.play(lines, days=1)
    assert "new warning" in str(problem) and t.waits == 1 and t.ran == ["build.farm_set_crop"], (problem, t.ran)
    assert left == [lines[0]] + lines[2:], left


def notice_stops_everything():
    lines = ["wait days=1", "designate.trees count=5"]
    t, problem, left = play(lines, notice=True)
    assert "goblin" in str(problem) and left == lines and not t.ran


def a_cancellation_stops_once_for_a_while():
    thirst = "Urist, Child cancels Give water: No water source."
    assert turn.mute_key(thirst) == "cancels Give water: No water source."
    kea = turn.mute_key("Urist, Miner cancels Drink: Interrupted by a kea.")
    assert kea == ": Interrupted by a kea."
    assert kea not in "Urist, Miner cancels Drink: Interrupted by a Goblin."
    for always in ("Urist, Miner cancels Dig: Damp stone located.", "Urist cancels Drink: Interrupted by combat.",
                   "Some migrants have arrived."):
        assert turn.mute_key(always) is None, always
    log = pathlib.Path(tempfile.mkdtemp()) / "turn-notices.json"
    turn.remember(log, "Here", 100, [thirst])
    assert list(turn.muted(log, "Here", 113)) == ["cancels Give water: No water source."]
    assert not turn.muted(log, "Here", 114)        # two weeks on, say it again
    assert not turn.muted(log, "Here", 99)         # an older save was loaded
    assert not turn.muted(log, "Elsewhere", 101)


def a_missing_hospital_store_is_said():
    why = {"hospital_short": ["soap"], "soap_blockers": ["no lye", "no tallow or oil"]}
    assert "No soap because: no lye; no tallow or oil" in turn.attention_lines({}, why)[0][0]
    todo, _ = turn.attention_lines({}, {"hospital_short": ["water", "soap"]})
    assert any("no water (build.well), soap" in x for x in todo), todo


def thieves_and_missing_seed_are_said():
    now = {"seedless": [{"crop": "plump helmet", "seeds": 1, "tiles": 187}],
           "thieves": [{"id": 3, "name": "kea", "x": 1, "y": 2, "z": 3}]}
    text = "\n".join(turn.attention_lines({}, now)[0])
    assert "plump helmet: 1 seed(s) left for 187" in text and "kea at 1,2,3" in text, text


def animals_growing_up_is_routine():
    assert any(r in "An animal has grown to become a Stray Horse." for r in turn.ROUTINE)


def a_dwarf_who_is_gone_is_said():
    def vitals(deaths):
        return {"date": {"year": 1, "month": 1, "day": 1}, "warnings": [], "beds": {"shortfall": 0},
                "population": {"alive": 7, "peak": 8, "below_fail_threshold": False, "recent_deaths": deaths},
                "supplies": {k: 100 for k in ("drinks_units", "food_units_total", "seeds_units", "brewable_units",
                                              "empty_food_containers", "wood", "boulders", "finished_goods")},
                "happiness": {"median_category": "Content", "p10_worst_category": "Content"},
                "wealth": {"created": 0, "exported": 0},
                "exports": {"goods_count": 0, "goods_value": 0, "made_this_season": 0},
                "operations": {"idle_citizens": 0, "jobs_by_type": {}}}

    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        turn.report(vitals([]), set(), vitals([{"unit_id": 649, "name": "Olin"}]), {}, 1200)
    assert "GONE, died or left: Olin" in out.getvalue(), out.getvalue()


def a_bookkeeper_without_an_office_is_routine():
    assert any(r in "Urist, Bookkeeper cancels Update stockpile records: Need office." for r in turn.ROUTINE)


def a_strange_mood_says_what_it_waits_for():
    def line(**mood):
        base = {"name": "Lor", "mood": "Fey", "days": 12, "building_id": 7, "workshop": "Mason's Workshop",
                "working": False, "waiting_for": []}
        return turn.attention_lines({}, {"moods": [{**base, **mood}]})[0][0]

    short = line(waiting_for=[{"count": 3, "item": "rock boulder"}])
    assert "12 days" in short and "waiting for: 3 rock boulder" in short and "building 7" in short, short
    assert "gathering" in line()
    assert "leave them be" in line(working=True)
    assert "no workshop" in line(building_id=None)


def a_birth_is_routine():
    assert any(r in "The Stray Sow (Tame) has given birth to a piglet." for r in turn.ROUTINE)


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


class Site(turn.Turn):
    """The real run() and play(), over a fake fort. Each pulse is one day."""
    def __init__(self, dug_on=1, cancelled=False, building_gone=False, built_on=1, old_digs=()):
        super().__init__(ROOT, None)
        self.dug_on, self.cancelled, self.building_gone, self.built_on = dug_on, cancelled, building_gone, built_on
        self.old_digs, self.day, self.ran = old_digs, 0, []

    def op(self, name, args=None, wait=False):
        self.ran.append(name)
        data = {}
        if name == "fort.vitals":
            data = {"population": {"alive": 7}, "warnings": [], "operations": {"jobs_by_type": []},
                    "supplies": {"drinks_units": 99, "food_units_total": 99}}
        elif name == "core.announcements":
            data = {"announcements": []}
        elif name == "core.pulse":
            self.day += 1
            return {"ok": True, "wait_result": {"paused": True, "raw_paused": True, "ticks_elapsed": turn.DAY}}
        elif name == "designate.rect":
            data = {"mode": "mine", "changed": 2, "bounds": {"x1": 1, "y1": 1, "z1": 1, "x2": 2, "y2": 1, "z2": 1}}
        elif name == "designate.progress":
            done = self.day >= self.dug_on
            after = "p:Wall" if not done else "-:Wall" if self.cancelled else "-:Floor"
            data = {"remaining": 0 if done else 2, "tiles": [after, after]}
        elif name == "build.workshop":
            data = {"id": 7}
        elif name == "build.list":
            stage = 3 if self.day >= self.built_on else 0
            data = {"buildings": [] if self.building_gone else
                    [{"id": 7, "type": "Workshop", "build_stage": stage, "max_build_stage": 3}]}
        elif name == "jobs.list":
            data = {"jobs": [{"id": i} for i in self.old_digs]}
        return {"ok": True, "data": data}


ROOM = "room = designate.rect x=1 y=1 z=1 width=2 height=1"


def room_wait_ends_when_the_room_is_dug():
    lines = [ROOM, "wait days=4 for=$room", "build.pull_lever id=3"]
    t, problem, left = play_site(lines, old_digs=(1,))   # an endless bulk dig elsewhere
    assert problem is None and not left and t.day == 1 and "build.pull_lever" in t.ran, (problem, left, t.day)


def removed_designation_is_not_success():
    t, problem, left = play_site([ROOM, "wait days=4 for=$room", "build.pull_lever id=3"], cancelled=True)
    assert left == ["build.pull_lever id=3"] and "build.pull_lever" not in t.ran, (problem, left)


def building_wait():
    lines = ["shop = build.workshop type=Still", "wait days=4 for=$shop", "build.pull_lever id=3"]
    t, problem, left = play_site(lines, built_on=2)
    assert problem is None and not left and t.day == 2, (problem, left, t.day)
    t, problem, left = play_site(lines, building_gone=True)
    assert left == [lines[2]], (problem, left)
    assert t.fill(lines[1]) == "wait days=4 for=7", t.fill(lines[1])


def failed_step_skips_its_wait():
    t = Site()
    with contextlib.redirect_stdout(io.StringIO()):
        problem, left = t.play(["wait days=1 for=$room", "designate.trees count=5"])
    assert problem is None and left == ["wait days=1 for=$room"] and "designate.trees" in t.ran, (problem, left)


def older_dig_jobs_are_not_waited_for():
    t = Site(old_digs=(1, 2))
    t.old_jobs = {1, 2}
    with contextlib.redirect_stdout(io.StringIO()):
        problem, left = t.play(['wait days=4 for="Dig"'])
    assert problem is None and not left and t.day == 1, (problem, left, t.day)


def idle_share_covers_the_whole_turn():
    class Idle(Site):
        def op(self, name, args=None, wait=False):
            r = super().op(name, args, wait)
            if name == "fort.vitals":   # idle only on the first of four days
                r["data"]["operations"].update(idle_citizens=7 if self.day == 1 else 0,
                                               workshops={"built": 4, "empty": 2})
            return r

    t = Idle()
    with contextlib.redirect_stdout(io.StringIO()):
        t.play([], days=4)
    assert t.idle_share() == "idle 25% of dwarf-days; workshops empty 50%", t.idle_share()
    assert Site().idle_share() is None


def nothing_marked_and_fallow_farms_are_said_out_loud():
    class Skipped(Fake):
        def op(self, name, args=None, wait=False):
            if name == "designate.rect":
                return {"ok": True, "data": {"changed": 0, "skipped": 9}}
            if name == "build.list" and (args or {}).get("type") == "FarmPlot":
                return {"ok": True, "data": {"buildings": [{"id": 1, "plant_ids": [-1, -1, -1, -1]},
                                                           {"id": 2, "plant_ids": [5, 5, 5, 5]}]}}
            return {"ok": True, "data": {}}

    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        Skipped().play(["designate.rect mode=mine x=1 y=1 z=1 width=3 height=3"])
    assert "NOTHING was marked" in out.getvalue(), out.getvalue()
    assert Skipped().unfinished_work() == [
        "1 farm plots have no crop (ids 1); once built, use build.farm_set_crop"], Skipped().unfinished_work()


def a_changed_count_is_not_a_new_warning():
    def fort(*warnings):
        return {"population": {"alive": 7}, "warnings": list(warnings),
                "supplies": {"drinks_units": 99, "food_units_total": 99}}
    turn.Turn.check(fort("low wood: 0 log(s)"), fort("low wood: 3 log(s)"))
    try:
        turn.Turn.check(fort(), fort("low wood: 3 log(s)"))
    except turn.Stop:
        return
    raise AssertionError("a warning that appeared did not stop the turn")


def an_aquifer_dig_holds_time_until_drained():
    class Wet(Fake):
        def op(self, name, args=None, wait=False):
            r = super().op(name, args, wait)
            if name == "designate.rect":
                r["warnings"] = ["AQUIFER: 3 water-bearing tiles"]
            return r

    lines = ["designate.rect mode=mine x=1 y=1 z=1 width=2 height=2", "wait days=1"]
    t = Wet()
    with contextlib.redirect_stdout(io.StringIO()):
        problem, left = t.play(lines)
    assert "aquifer" in problem and t.waits == 0 and left == lines[1:], (problem, left)
    t = Wet()
    with contextlib.redirect_stdout(io.StringIO()):
        problem, left = t.play([lines[0], "world.aquifer action=drain all=true", lines[1]])
    assert problem is None and not left and t.waits == 1, (problem, left)


def a_dig_refused_for_liquid_stops_the_turn():
    class Near(Fake):
        def op(self, name, args=None, wait=False):
            if name == "designate.rect":
                return {"ok": False, "error": turn.FLUID_REFUSED + ": WATER NEARBY"}
            return super().op(name, args, wait)

    lines = ["designate.rect mode=mine x=1 y=1 z=1 width=2 height=2", "designate.trees count=1", "wait days=1"]
    t = Near()
    with contextlib.redirect_stdout(io.StringIO()):
        problem, left = t.play(lines, ok_warnings=True)   # not something to wave through
    assert "refused" in problem and t.waits == 0 and not t.ran and left == lines, (problem, left, t.ran)


def damp_stone_clears_the_digging_around_it():
    class Damp(turn.Turn):
        def __init__(self):
            super().__init__(ROOT, None)
            self.cleared = []

        def op(self, name, args=None, wait=False):
            if name == "designate.rect":
                self.cleared.append(args)
                return {"ok": True, "data": {"changed": 4}}
            return {"ok": True, "data": {"map_size": {"x": 100, "y": 100, "z": 50}}}

    t = Damp()
    said = t.stop_digging([{"text": "Digging designation cancelled: damp stone located.",
                            "pos": {"x": 2, "y": 50, "z": 10}}])
    assert "DIGGING STOPPED" in said and t.cleared == [
        {"mode": "clear", "x1": 0, "x2": 7, "y1": 45, "y2": 55, "z1": 9, "z2": 11}], (said, t.cleared)
    assert t.stop_digging([{"text": "A vile force of darkness has arrived!"}]) == "" and len(t.cleared) == 1
    assert "NOTHING was cleared" in t.stop_digging([{"text": "warm stone located"}])


def only_plain_waits_count_toward_the_day_limit():
    lines = ["wait days=6", 'wait days=4 for="Dig"', "wait"]
    assert turn.plain_days(Fake(), lines) == 8, turn.plain_days(Fake(), lines)


def weather_is_routine():
    for text in ("Autumn has arrived on the calendar.", "The weather has cleared.", "A snow storm has come.", "Autumn has come."):
        assert any(r in text for r in turn.ROUTINE), text
    assert not any(r in "It is raining blood!" for r in turn.ROUTINE)


def checkpoint_is_asked_for_until_written():
    with tempfile.TemporaryDirectory() as tmp:
        root = pathlib.Path(tmp)
        spring, summer = {"year": 100, "month": 2}, {"year": 100, "month": 3}
        assert not turn.checkpoint_due(root, None, spring, 1000)
        assert turn.checkpoint_due(root, None, summer, 2000)
        assert turn.checkpoint_due(root, None, summer, 3000)
        stamp = root / "notes" / ".checkpoint-stamp"
        stamp.parent.mkdir()
        stamp.touch()
        os.utime(stamp, (4000, 4000))
        assert not turn.checkpoint_due(root, None, summer, 5000)


def a_death_asks_for_a_lesson_until_one_is_written():
    with tempfile.TemporaryDirectory() as tmp:
        root = pathlib.Path(tmp)
        assert turn.lesson_due(root, None, [], 1000) == []
        assert turn.lesson_due(root, None, ["Urist"], 2000) == ["Urist"]
        assert turn.lesson_due(root, None, [], 3000) == ["Urist"]
        lessons = root / "notes" / "LESSONS.md"
        lessons.parent.mkdir()
        lessons.touch()
        os.utime(lessons, (4000, 4000))
        assert turn.lesson_due(root, None, [], 5000) == []
    for text in ("Some migrants have arrived.", "Merchants have arrived and are unloading their goods."):
        assert any(x in text for x in turn.ROUTINE), text
    assert not any(x in "A caravan from Solon has arrived." for x in turn.ROUTINE)


def attention_is_put_into_words():
    quiet = {"wounded": [], "petitions_pending": 0, "soldiers_missing_gear": [], "loose_artifacts": [],
             "alerts": [], "hospital": True}
    assert turn.attention_lines(quiet, quiet) == ([], None)
    now = dict(quiet, hospital=False, petitions_pending=2,
               wounded=[{"id": 4, "name": "Urist", "needs": ["diagnosis"], "bleeding": True}],
               soldiers_missing_gear=[{"id": 5, "name": "Inod", "missing": ["body armour", "shield"]}],
               loose_artifacts=[{"id": 6, "name": "iron battle axe", "outside": True}],
               alerts=[{"kind": "COMBAT", "count": 5}, {"kind": "WEATHER", "count": 9}])
    todo, open_alerts = turn.attention_lines(dict(quiet, alerts=[{"kind": "COMBAT", "count": 2}]), now)
    text = "\n".join(todo)
    for part in ("Urist (needs diagnosis, bleeding)", "no hospital", "petitions.answer_ui", "2 petitions",
                 "Inod (body armour, shield)", "iron battle axe", "outside", "3 new combat reports"):
        assert part in text, (part, text)
    assert open_alerts == "COMBAT 5", open_alerts
    cut = dict(quiet, stranded=[{"count": 2, "names": ["Urist", "Inod"], "x": 1, "y": 2, "z": 3}])
    assert "STRANDED: 2 citizens" in turn.attention_lines(quiet, cut)[0][0]
    empty = turn.attention_lines(quiet, dict(quiet, hospitals_without_doctor=[7]))[0]
    assert len(empty) == 1 and "no doctor at hospital location 7" in empty[0], empty


def a_squad_behind_the_population_is_said():
    def lines(soldiers, pop):
        return "\n".join(turn.attention_lines({}, {"soldiers": soldiers, "population": pop})[0])
    assert "1 soldier for 33 dwarves, want at least 5-7" in lines(1, 33)
    assert "0 soldiers for 10 dwarves, want at least 2 (15-20%)" in lines(0, 10)
    assert lines(6, 33) == "" and lines(0, 9) == ""
    assert lines(0, 100).endswith("military.squad_create, military.assign")


def grazers_without_a_pasture_are_said():
    text = "\n".join(turn.attention_lines({}, {"unpastured_grazers": [3, 4]})[0])
    for part in ("2 grazing animals without a pasture", "ids 3, 4", "zone.assign_animal"):
        assert part in text, (part, text)
    assert "zone.set_active all=true" in turn.attention_lines({}, {"zones_off": 1})[0][0]


def the_turn_is_summed_up_and_the_goal_asked_for():
    steps = [(None, "designate.rect", {}), (None, "designate.gather", {}), (None, "build.workshop", {"type": "Still"}),
             (None, "units.list", {}), (None, "plan.apply", {"name": "hall"})]
    assert turn.summary(steps, 3) == "dig; gather plants; build Still; build the hall plan; then 3 days pass"
    assert turn.summary([(None, "fort.vitals", {})], 0) == ""
    for ui_op in ("nobles.rooms_ui", "zone.assign_role_ui", "zone.recognize_high_priest_ui"):
        assert ui_op in turn.BUTTONS, ui_op
    assert "none set" in turn.goal_line({})
    assert turn.goal_line({"goal": "beds", "goal_age_days": 2}) == "GOAL: beds (set 2 days ago)"
    assert turn.stale_goal({"goal": "beds", "goal_age_days": 55}) is None
    assert "56 days old" in turn.stale_goal({"goal": "beds", "goal_age_days": 56})
    assert turn.stale_goal({"goal_age_days": 90}) is None


def a_standing_squad_order_is_said():
    orders = [{"squad_id": 9, "type": "station", "pos": {"x": 1, "y": 2, "z": 3}},
              {"squad_id": 10, "type": "kill", "targets_left": 1}]
    text = "\n".join(turn.attention_lines({}, {"squad_orders": orders})[0])
    for part in ("squad 9 is posted at 1,2,3", "military.cancel_orders squad_id=9", "1 target left"):
        assert part in text, (part, text)


def saved_plans_are_carried_on_and_reported():
    class Plans(turn.Turn):
        def __init__(self):
            super().__init__(ROOT, None)
            self.asked = []

        def op(self, name, args=None, wait=False):
            self.asked.append((name, args))
            if name == "plan.list":
                return {"ok": True, "data": {"plans": [{"name": "hall", "done": False}, {"name": "old", "done": True},
                                                       {"name": "rooms", "done": False}]}}
            if args["name"] == "hall":
                return {"ok": True, "data": {"name": "hall", "done": False, "waiting": ["tiles still to be dug (4)"],
                                             "problems": ["tree roots"]}}
            return {"ok": True, "data": {"name": "rooms", "done": True, "waiting": [], "problems": []}}

    t = Plans()
    t.advance_plans()
    assert [a for n, a in t.asked if n == "plan.apply"] == [{"name": "hall", "auto": True}, {"name": "rooms", "auto": True}]
    text = "\n".join(t.plan_lines())
    assert "plan hall: tiles still to be dug (4). PROBLEMS: tree roots" in text and "plan rooms is finished" in text, text
    assert "old" not in text
    wait = t.target({"name": "rooms", "waiting": [], "done": False})
    assert wait() is True


def stone_limit_is_named():
    base = {"usable": 50, "miners": 2, "picks": 2, "crafters": 2, "craft_workshops": 1,
            "idle_craft_workshops": 1, "craft_orders": 0}
    for change, part in (({"usable": 3}, "2 miners"), ({"craft_workshops": 0}, "type=Craftsdwarfs"),
                         ({"crafters": 0}, "STONE_CRAFT"), ({}, "apply_set name=exports")):
        lines = turn.stone_lines(dict(base, **change))
        assert len(lines) == 1 and part in lines[0], (change, lines)
    assert turn.stone_lines(dict(base, craft_orders=2)) == []
    assert turn.stone_lines(dict(base, idle_craft_workshops=0)) == []


def outgrown_drink_order_is_said():
    def lines(**brewing):
        return "\n".join(turn.attention_lines({}, {"brewing": brewing, "population": 40})[0])
    assert "no standing drink order" in lines(stills=1)
    assert "stops at 200" in lines(stills=1, order_limit=200)
    assert lines(stills=1, order_limit=400) == "" and lines(stills=0) == ""


def long_turns_need_a_stable_fort():
    def fort(drink=999, idle=0):
        return {"population": {"alive": 10}, "warnings": [], "operations": {"idle_citizens": idle},
                "supplies": {"drinks_units": drink, "food_units_total": 999}}
    calm = {"brewing": {"order_limit": 100, "manager": True}, "hostiles": 0, "wounded": [], "stressed": 0, "petitions_pending": 0}
    assert turn.unstable(fort(), calm) == []
    for vitals, change in ((fort(drink=1), {}), (fort(), {"brewing": {}}), (fort(), {"brewing": {"order_limit": 100}}), (fort(), {"hostiles": 1}),
                           (fort(), {"wounded": [{"id": 1}]})):
        assert turn.unstable(vitals, dict(calm, **change)), change
    assert turn.worsened(fort(), fort(), calm, calm) is None
    for change in ({"hostiles": 1}, {"wounded": [{"id": 1}]}, {"stressed": 1}, {"petitions_pending": 1}):
        assert turn.worsened(fort(), fort(), calm, dict(calm, **change)), change
    assert turn.worsened(fort(), fort(), dict(calm, stone={"usable": 50}), dict(calm, stone={"usable": 4}))
    assert turn.worsened(fort(), fort(idle=5), calm, calm)
    assert turn.worsened(fort(idle=8), fort(idle=8), calm, calm) is None


def only_one_turn_at_a_time():
    with tempfile.TemporaryDirectory() as tmp:
        lock, log = turn.turn_files(pathlib.Path(tmp), "test")
        held = turn.take(lock)
        assert held and turn.take(lock) is None
        log.write_text("so far\n")
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            turn.follow(lock, log, budget=0)
        assert "so far" in out.getvalue() and "STILL RUNNING" in out.getvalue()
        held.close()
        again = turn.take(lock)
        assert again
        again.close()


def play_site(lines, **kw):
    t = Site(**kw)
    with contextlib.redirect_stdout(io.StringIO()):
        problem, left = t.play(lines)
    return t, problem, left


def an_attack_is_laid_out():
    assert turn.siege_lines({}) == []
    now = {"siege": {"total": 47, "reach_lever": 3, "fliers": 2, "alert": {"active": False, "burrows": 1},
                     "nearest_rows": [{"id": 9, "name": "goblin", "x": 1, "y": 2, "z": 3, "reaches_lever": True}],
                     "bridges": [{"lever": 44, "bridges": [{"id": 43, "raised_now": False, "will_be_raised": True}]}],
                     "squads": [{"id": 90, "members": 10}]},
           "soldiers_missing_gear": [{"id": 1}]}
    text = "\n".join(turn.siege_lines(now))
    for said in ("47 enemies", "raised bridges don't stop", "CAN REACH", "bridge 43 (lever 44): DOWN (open), moving",
                 "alert OFF", "order none", "missing gear", "fort.lockdown"):
        assert said in text, (said, text)


def wild_animals_are_not_a_siege():
    birds = {"wildlife": [{"name": "Agitated Giant Lovebird", "count": 7, "flies": True, "tiles": 90, "x": 0, "y": 7, "z": 9}]}
    text = "\n".join(turn.attention_lines({}, birds)[0])
    assert "not a siege" in text and "7 x Agitated Giant Lovebird (flies)" in text, text
    assert turn.siege_lines(birds) == []


def a_new_thief_stops_the_turn():
    thief = {"thieves": [{"id": 7, "name": "raccoon", "x": 1, "y": 2, "z": 3}]}
    assert "act now" in turn.worsened({}, {}, {}, thief)
    assert "THIEF, act now" in turn.attention_lines({}, thief)[0][0]


def a_far_empty_thief_can_wait():
    far = {"thieves": [{"id": 7, "name": "kea", "x": 1, "y": 2, "z": 3, "tiles": 90}]}
    text = "\n".join(turn.attention_lines({}, far)[0])
    assert "watch, don't chase" in text and "act now" not in text, text
    far["thieves"][0]["carrying"] = True
    assert "act now" in turn.attention_lines({}, far)[0][0]


TESTS = [a_far_empty_thief_can_wait, a_new_thief_stops_the_turn, wild_animals_are_not_a_siege, an_attack_is_laid_out, a_cancellation_stops_once_for_a_while, a_missing_hospital_store_is_said, attention_is_put_into_words, open_screens_are_closed_but_not_a_meeting, long_turns_need_a_stable_fort, only_one_turn_at_a_time, a_squad_behind_the_population_is_said, the_turn_is_summed_up_and_the_goal_asked_for, a_standing_squad_order_is_said, grazers_without_a_pasture_are_said, saved_plans_are_carried_on_and_reported, outgrown_drink_order_is_said, stone_limit_is_named, caravan_is_reported_and_message_boxes_are_closed, an_aquifer_dig_holds_time_until_drained, a_dig_refused_for_liquid_stops_the_turn, damp_stone_clears_the_digging_around_it, only_plain_waits_count_toward_the_day_limit,
         weather_is_routine, checkpoint_is_asked_for_until_written, a_death_asks_for_a_lesson_until_one_is_written,
         a_changed_count_is_not_a_new_warning, nothing_marked_and_fallow_farms_are_said_out_loud, animals_growing_up_is_routine, idle_share_covers_the_whole_turn, room_wait_ends_when_the_room_is_dug, removed_designation_is_not_success, building_wait,
         failed_step_skips_its_wait, older_dig_jobs_are_not_waited_for, unfinished_rooms_and_extra_hospitals_are_listed, failed_step_skips_only_its_dependents, defence_failure_holds_time,
         ordinary_warning_does_not_hold_time, unfinished_wait_goes_on_but_skips_defence,
         notice_stops_everything, a_dwarf_who_is_gone_is_said, a_bookkeeper_without_an_office_is_routine, a_strange_mood_says_what_it_waits_for, a_birth_is_routine]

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
