#!/usr/bin/env python3
"""Play one Dwarf Fortress turn in a single call: do steps, let time pass, report.

  python3 skills/df-self-improvement/scripts/turn.py [--days N] <<'EOF_STEPS'
  designate.trees count=5
  spot = world.find_spot x=X y=Y z=Z radius=20 width=3 height=3
  shop = build.workshop type=Still at=$spot
  wait days=2 for=$shop
  workshop.add_job building_id=$shop job="brew drink from plant" count=3
  EOF_STEPS

Each step is a dfctl command without "bin/dfctl". "name = step" keeps its result:
$name is its id, at=$name its x y z, $name.key any other field. A step that fails
is skipped, with any step that needs its result, and the rest of the turn goes on.
No time passes if a defence step (military, burrow, lever, lock) failed or warned.
A notice or other danger while time runs stops everything, paused.
A line "goal <your aim>" is kept and shown on the game screen to whoever is watching.
More than 6 days (up to 28) is a long turn: only for a stable fort, run in the
background. Read it with: turn.py --wait
It only runs ordinary dfctl operations, so the fair-play rules are unchanged.
"""
import argparse
import fcntl
import importlib.machinery
import importlib.util
import json
import os
import pathlib
import re
import shlex
import signal
import subprocess
import sys
import time

DAY = 1200            # ticks
CHUNK = 1200          # look at the fort at least once a day
MAX_DAYS = 6.0        # per ordinary call
LONG_DAYS = 28.0      # per long turn
BUDGET = 95.0         # wall seconds; most agent shells stop a command at 120
SQUAD_FROM, SQUAD_PERCENT = 10, (15, 20)   # share of dwarves under arms, once there are ten
LOW_DRINK = 5         # per citizen
LOW_FOOD = 10
# Notices that do not stop the clock. Everything else does, at once. dfctl's own
# default skips every "cancels ..." notice, which would hide "Interrupted by Goblin",
# so list only routine reasons here. If unsure about one, leave it out.
OLD_NOTICE_DAYS = 84
THIEF_NEAR = 40   # tiles from a dwarf; farther off and empty-handed, it can wait
ROUTINE = ["has been completed", "has been slaughtered",   # butchering is on purpose
           "has been appointed to the position", "has become a ",
           ": Dismayed", ": Seeking Infant",           # passing moments, not a job that needs help
           "(Tame) has died of old age",
           " has grown to become ",                    # young animals and children
           " has given birth to ",
           "there is nothing to catch in the", "eeds ", "tem inaccessible",
           "nappropriate dig square", "ob item misplaced", "etting something to eat",
           "etting something to drink", "oing to sleep",
           "have embarked on their journey",
           "cancels Update stockpile records: Need office",
           " is visiting.", "is visiting",
           "attracted no migrants this season", "You have struck ",
           # arrivals the report names anyway; a caravan or liaison still stops the clock
           "migrants have arrived", "are unloading their goods",
           "You have found ", "has created a masterpiece",
           "has formed a ", "has grown attached to ",
           # weather and seasons
           "The weather has cleared", "snow storm has come", "It has started raining",
           "It has started snowing", "Spring has arrived", "It is now summer",
           "Autumn has come", "Winter is upon you", "has arrived on the calendar"]
# A cancellation stops the clock once; repeats of the same reason then wait this long.
# An interruption is keyed by who interrupted, so a new kind of intruder still stops.
MUTE_DAYS = 14
# these are a new event every time, so they always stop
NEVER_MUTE = ("stone located", "dangerous terrain", "combat", "unconscious", "drown", "magma")
BLOCKED = {"core.pulse", "core.save"}
# Host-side UI macros that bin/dfctl runs itself, so they are not in the catalog.
BUTTONS = {"trade.open_ui", "trade.offer_ui", "trade.close_ui",
           "petitions.answer_ui", "diplomacy.meet_ui", "diplomacy.finish_ui",
           "diplomacy.offer_ui", "diplomacy.elevate_ui", "justice.convict_ui",
           "nobles.rooms_ui", "zone.assign_role_ui", "zone.recognize_high_priest_ui"}
# Alert groups worth naming; weather, masterpieces and the like would bury them.
ALERTS = ("COMBAT", "UNDERGROUND", "MOOD", "AGREEMENT", "TRADE", "NOBLE", "MILITARY")
# Steps that queue work or change the fort (used for the batching advice).
WORK_PREFIXES = ("workshop.add_job", "workorder.add", "workorder.apply_set", "workorder.cancel",
                 "designate.", "build.", "plan.apply",
                 "stockpile.create", "stockpile.set_categories", "stockpile.configure", "stockpile.link", "stockpile.remove",
                 "zone.create", "zone.assign_unit", "zone.assign_animal", "zone.assign_priest",
                 "zone.assign_role", "zone.assign_role_ui", "zone.recognize_high_priest_ui", "zone.set_active", "zone.remove",
                 "burrow.", "military.", "nobles.assign", "nobles.vacate",
                 "units.set_labor", "units.assign_work_detail", "units.set_dedicated", "units.set_work_detail_mode",
                 "units.apply_preset", "units.set_slaughter", "units.set_gelding", "units.set_adoption",
                 "units.set_training",
                 "kitchen.set_cooking", "trade.haul", "trade.call_broker", "trade.offer_ui",
                 "petitions.answer_ui", "diplomacy.request", "diplomacy.finish_ui",
                 "diplomacy.offer_ui", "diplomacy.elevate_ui")


# If one of these fails or warns, the fort may be less safe than the plan assumed,
# so no time passes until it has been looked at.
GUARDED = ("fort.lockdown", "military.", "burrow.", "build.pull_lever", "build.lock_door", "world.aquifer")
FURNITURE = (("BED", "beds"), ("DOOR", "doors"), ("TABLE", "tables"), ("CHAIR", "chairs"))


# how a dig close to water or magma is refused (util.FLUID_REFUSED in the Lua)
FLUID_REFUSED = "REFUSED, liquid nearby"


# the game's notices when a miner uncovers water or magma behind the rock
STRUCK = ("damp stone located", "warm stone located")
STRUCK_RADIUS = 5


def guarded(op, args):
    return op.startswith(GUARDED) or (op == "designate.rect" and args.get("mode") == "clear")


GOAL_STALE = 56       # game days (two months) before the report asks if the goal still holds


def summary(parsed, days):
    """A few words on what this turn's steps do, for the on-screen note."""
    said = []
    for _, op, raw in parsed:
        kind = raw.get("type", "")
        if op == "designate.trees":
            text = "fell trees"
        elif op == "designate.gather":
            text = "gather plants"
        elif op.startswith("designate.") and raw.get("mode") == "remove_construction":
            text = "remove constructions"
        elif op.startswith("designate.") and raw.get("mode") != "clear" and op != "designate.progress":
            text = "dig"
        elif op in ("build.remove", "build.rename", "build.list", "build.pull_lever", "build.link_lever"):
            text = {"build.pull_lever": "pull a lever", "build.link_lever": "link a lever"}.get(op)
        elif op.startswith("build."):
            text = f"build {kind or op[6:].replace('_', ' ')}"
        elif op == "workshop.add_job":
            text = raw.get("job", "queue jobs")
        elif op in ("workorder.add", "workorder.apply_set"):
            text = "set work orders"
        elif op == "plan.apply":
            text = f"build the {raw.get('name') or (raw.get('$name') or 'drawn')} plan"
        elif op == "zone.create":
            text = f"zone a {kind}"
        elif op == "stockpile.create":
            text = "lay out a stockpile"
        elif op.startswith("military.") and op != "military.squads":
            text = "see to the squad"
        elif op.startswith("trade.") and op not in ("trade.status", "trade.goods", "trade.list"):
            text = "trade with the caravan"
        else:
            text = None
        if text and text not in said:
            said.append(text)
    if len(said) > 5:
        said = said[:5] + [f"{len(said) - 5} more things"]
    later = f"then {days:g} day{'' if days == 1 else 's'} pass" if days else ""
    return "; ".join(said + ([later] if later else []))[:200]


def goal_line(note):
    if not note.get("goal"):
        return 'GOAL: none set. Say what you are aiming for with a step: goal <a few words>'
    days = note.get("goal_age_days") or 0
    return f"GOAL: {note['goal']} (set {days} days ago)"


def stale_goal(note):
    """What to do about a goal that has stood too long, or None."""
    days = note.get("goal_age_days") or 0
    if note.get("goal") and days >= GOAL_STALE:
        return f"your goal is {days} days old: restate or change it with a step: goal <a few words>"
    return None


class Stop(Exception):
    pass


class Unfinished(Exception):
    """A wait ran out of days with its jobs still there. Not a failure."""


def load_dfctl(path):
    """bin/dfctl as a module, so one turn shares one session with the container."""
    loader = importlib.machinery.SourceFileLoader("dfctl", str(path))
    module = importlib.util.module_from_spec(importlib.util.spec_from_loader("dfctl", loader))
    loader.exec_module(module)
    return module


class Turn:
    def __init__(self, root, profile):
        self.profile = ["--profile", profile] if profile else []
        self.dfctl = None      # loaded at the first call
        self.root = root
        self.names = {}
        self.t0 = time.monotonic()
        self.ticks = 0
        self.long = False       # a long turn: no time budget, stricter stops
        self.old_jobs = set()   # Dig jobs that existed when the turn began
        # sums of count x ticks over every look, for idle shares
        self.idle = self.dwarves = self.empty = self.shops = 0
        self.plans = {}         # name -> the latest plan.apply reply for each unfinished drawing
        # which cancellations have already stopped the clock, and when
        self.notice_log = root / "run" / f"turn-notices-{profile or os.environ.get('DF_PROFILE') or 'main'}.json"

    def op(self, name, args=None, wait=False):
        quiet = ["--no-log"] if name in ("fort.vitals", "core.announcements", "core.catalog",
                                         "designate.progress", "fort.attention") else []
        argv = self.profile + quiet + (["--wait", "--wait-timeout", "60"] if wait else [])
        try:
            self.dfctl = self.dfctl or load_dfctl(self.root / "bin/dfctl")
            return self.dfctl.invoke(argv + [name, json.dumps(args or {})])[0]
        except (Exception, SystemExit) as e:   # one bad call must not end the turn
            return {"ok": False, "error": f"{type(e).__name__}: {e}"[-300:]}

    def need(self, name, args=None, wait=False):
        r = self.op(name, args, wait)
        if not r.get("ok"):
            raise Stop(f"{name}: {r.get('error')}")
        return r

    def look(self):
        v = self.need("fort.vitals")["data"]
        ops = v["operations"]
        ops["jobs_by_type"] = ops["jobs_by_type"] or {}   # an empty Lua table arrives as []
        a = self.need("core.announcements", {"limit": 200, "reports_limit": 0})["data"]
        notices = {(n["id"], n.get("repeat_count") or 0): n["text"] for n in a["announcements"]}
        return v, notices

    # ---- steps ----
    def value(self, text):
        m = re.fullmatch(r"\$(\w+)(?:\.(\w+))?", text)
        if not m:
            try:
                return json.loads(text)
            except ValueError:
                return text
        data = self.names.get(m[1])
        if data is None:
            raise Stop(f"${m[1]} is not set by an earlier step")
        key = m[2] or "id"
        if data.get(key) is None:
            raise Stop(f"${m[1]} has no '{key}' (it has: {', '.join(sorted(data))})")
        return data[key]

    def parse(self, line):
        m = re.match(r"(\w+)\s*=\s*(?=[a-z])(.*)", line)
        name, body = (m[1], m[2]) if m else (None, line)
        words = shlex.split(body, comments=True)
        if words and words[0].endswith("dfctl"):
            words = words[1:]
        bad = [w for w in words[1:] if "=" not in w]
        if not words or bad:
            raise Stop(f"expected: operation key=value ... (problem: {bad or line})")
        return name, words[0], dict(w.split("=", 1) for w in words[1:])

    def step(self, line):
        name, op, raw = self.parse(line)
        args = {}
        for k, v in raw.items():
            if k == "at":
                ref = v.lstrip("$")
                for axis in "xyz":
                    args[axis] = self.value(f"${ref}.{axis}")
            else:
                args[k] = self.value(v)
        r = self.need(op, args)
        data = r.get("data")
        data = data if isinstance(data, dict) else {}
        if op == "world.find_spot" and not data.get("found"):
            why = ", ".join(f"{k} {n}" for k, n in sorted((data.get("rejected") or {}).items()))
            raise Stop(f"no clear spot that size nearby (rejected: {why}); "
                       "look with world.map, dig one or use a larger radius")
        if isinstance(data.get("created"), dict):
            data = {**data, **data["created"]}
        if name:
            self.names[name] = data
        shown = ["id=%s" % data["id"]] if "id" in data else []
        if op == "world.find_spot":
            shown = ["at %(x)s,%(y)s,%(z)s" % data]
        shown += [f"{k}={data[k]}" for k in ("changed", "skipped", "marked", "count", "ready", "removed")
                  if isinstance(data.get(k), (int, bool))]
        if data.get("queue"):   # a workshop holds 10 jobs
            shown.append(f"added={data.get('added')} queue={data['queue']}")
            if data.get("not_added"):
                shown.append(f"NOT added={data['not_added']}")
        if data.get("not_in_season"):
            shown.append("not planted in " + ",".join(data["not_in_season"]))
        if data.get("note") and op == "build.pull_lever":
            shown.append(data["note"])
        print(f"  ok   {line}" + (f"   -> {' '.join(shown)}" if shown else ""))
        if op == "fort.lockdown":
            for x in data.get("waiting") or []:
                print(f"       NOT YET: {x} Then repeat fort.lockdown")
        warnings = list(r.get("warnings") or [])
        if op == "designate.rect" and args.get("mode") != "clear" and data.get("changed") == 0 and data.get("skipped"):
            warnings.append("NOTHING was marked: the tiles are already dug, or no dug tile touches them "
                            "yet (dig stairs or a corridor first, wait, then designate again; or draw the whole "
                            "wing at once and use plan.apply, which digs it in stages)")
        for w in warnings:
            print(f"       WARNING: {w}")
        if any(w.startswith("AQUIFER") for w in warnings):
            return "aquifer"
        return bool(warnings)

    def fill(self, line):
        """Swap in values already known, so a leftover step can be pasted into a new call."""
        def at(m):
            d = self.names.get(m[1])
            return "x=%(x)s y=%(y)s z=%(z)s" % d if d and "z" in d else m[0]

        def ref(m):
            d = self.names.get(m[1]) or {}
            v = d.get(m[2] or "id")
            return m[0] if v is None else str(v)
        return re.sub(r"\$(\w+)(?:\.(\w+))?", ref, re.sub(r"\bat=\$?(\w+)", at, line))

    def play(self, lines, days=0, ok_warnings=False):
        """Run the steps. Returns (why everything halted or None, lines not done).

        A failed step is left out and the rest go on. After a failed or warned
        defence step no time passes; after an unfinished wait no defence step runs.
        """
        not_done, hold, unfinished, halted = [], None, False, None
        todo = lines + ([f"wait days={days:g}"] if days else [])
        for i, line in enumerate(todo):
            name, op, raw = self.parse(line)
            if op == "wait":
                if halted:
                    return halted, not_done + [x for x in todo[i:] if x in lines]
                if hold and not ok_warnings:
                    return (f"no time has passed: {hold}. Fix it, or resend with --ok-warnings",
                            not_done + [x for x in todo[i:] if x in lines])
                job, made = raw.get("for"), None
                if job and job.startswith("$"):
                    job, made = None, self.names.get(job[1:])
                    if made is None:
                        print(f"  SKIP {line}   (the step that sets {raw['for']} did not succeed)")
                        unfinished = True
                        not_done.append(line)
                        continue
                elif job and job.isdigit():
                    job, made = None, {"id": int(job)}
                try:
                    target = self.target(made) if made else None
                    self.run(float(raw.get("days", 2)), job, target)
                    print(f"  ok   {line}")
                except Unfinished as e:
                    unfinished = True
                    print(f"  WAIT {e}")
                    if made and "waiting" in made:
                        print(f"       waiting on: {'; '.join(self.plans.get(made['name'], made)['waiting'])}")
                    else:
                        self.explain("Construct Building" if made and "bounds" not in made
                                     else "Dig" if made else job)
                except (Stop, ValueError) as e:
                    if not str(e).startswith("new warning"):
                        return e, not_done + [x for x in todo[i:] if x in lines]
                    # the steps up to the next wait take no time, and often answer the warning
                    halted, unfinished = e, True
                    print(f"  WAIT {e}")
                    not_done += [line] if line in lines else []
                continue
            if unfinished and guarded(op, raw):
                print(f"  SKIP {line}   (an earlier wait is unfinished)")
                not_done.append(line)
                continue
            self.names.pop(name, None)
            try:
                result = self.step(line)
                if result == "aquifer":
                    hold = "a dig touches an aquifer (drain it: world.aquifer action=drain all=true)"
                elif result and guarded(op, raw):
                    hold = f"'{op}' gave a WARNING"
                elif op == "world.aquifer" and raw.get("action") == "drain" and raw.get("all") == "true" \
                        and raw.get("dry_run") != "true" and hold and "aquifer" in hold:
                    hold = None
            except (Stop, ValueError) as e:
                print(f"  FAIL {line}\n       {e}")
                not_done.append(line)
                if FLUID_REFUSED in str(e):
                    # not overridden by --ok-warnings: the rest of the turn assumed this dig
                    rest = [x for x in todo[i + 1:] if x in lines]
                    return f"'{op}' was refused: liquid nearby. No time has passed since", not_done + rest
                if guarded(op, raw):
                    hold = f"'{op}' failed"
        return halted, not_done

    def clear_routine(self, notices):
        """Drop the routine notices once reported, so they need not be cleared by hand."""
        done = [i for (i, _), text in notices.items() if any(r in text for r in ROUTINE)]
        if done:
            self.op("core.clear_announcements", {"ids": done})

    def retire_old(self):
        """Take down notices over a season old, which otherwise pile up on screen."""
        self.op("core.clear_announcements", {"older_than_days": OLD_NOTICE_DAYS})

    # ---- saved drawings ----
    def advance_plans(self):
        """Place and link whatever each unfinished drawing is now ready for."""
        for p in (self.op("plan.list").get("data") or {}).get("plans") or []:
            if not p["done"]:
                r = self.op("plan.apply", {"name": p["name"], "auto": True})
                self.plans[p["name"]] = r.get("data") or {"waiting": [f"could not go on: {r.get('error')}"]}

    def plan_lines(self):
        out = []
        for name, p in sorted(self.plans.items()):
            text = f"plan {name} is finished" if p.get("done") else f"plan {name}: {'; '.join(p.get('waiting') or [])}"
            if p.get("problems"):
                text += f". PROBLEMS: {'; '.join(p['problems'])}"
            out.append(text)
        return out

    # ---- waits ----
    def target(self, made):
        """A check that says whether what one step created is finished."""
        if "waiting" in made and "name" in made:   # a plan.apply step
            def planned():
                r = self.need("plan.apply", {"name": made["name"], "auto": True})["data"]
                self.plans[made["name"]] = r
                return r["done"]
            return planned
        if "bounds" in made:
            return self.dug(made)
        if "id" not in made:
            raise Stop("for=$name needs a step that designates a rectangle or places a building")
        return self.built(made)

    def dug(self, made):
        def tiles():
            return self.need("designate.progress", made["bounds"])["data"]
        first = tiles()
        if not first["remaining"]:
            raise Unfinished("nothing is marked there to wait for")
        # gathering and engraving leave the tile type as it was, so can't be checked
        checked = made.get("mode") not in ("gather", "engrave")

        def done():
            now = tiles()
            lost = sum(1 for a, b in zip(first["tiles"], now["tiles"])
                       if checked and a.startswith("p:") and b == "-:" + a[2:])
            if lost:
                raise Unfinished(f"{lost} tiles lost their designation without being worked (cancelled)")
            return not now["remaining"]
        return done

    def built(self, made):
        def done():
            rows = self.need("build.list", {"limit": 1000})["data"]["buildings"]
            b = next((b for b in rows if b["id"] == made["id"]), None)
            if b is None:
                # a finished construction stops being a building and becomes the tile
                if made.get("type") == "Construction":
                    if self.need("world.tile", {**made["pos"], "auto_reveal": False})["data"]["type"].startswith("Constructed"):
                        return True
                raise Unfinished(f"building {made['id']} was cancelled or removed")
            return b["build_stage"] >= b["max_build_stage"]
        done()   # fail at once if the id is wrong
        return done

    # ---- time ----
    def run(self, days, job=None, target=None):
        """Let time pass. Returns why it ended; raises Stop when a decision is needed."""
        left = int(days * DAY)
        self.clear_screen()
        v0, _ = self.look()
        v = v0
        if self.long:
            a0 = self.need("fort.attention")["data"]
            why = unstable(v0, a0)
            if why:
                raise Stop(f"not stable enough for a long turn: {'; '.join(why)}. "
                           f"Fix that, or ask for at most {MAX_DAYS:g} days")
        if target and target():
            return
        while left > 0:
            if not self.long and time.monotonic() - self.t0 > BUDGET - 15:
                raise Stop("out of time for one call; run again to continue")
            n = min(left, 300 if job or target else CHUNK)
            quiet = muted(self.notice_log, v.get("fort"), day_number(v["date"])) if "date" in v else {}
            res = self.need("core.pulse", {"ticks": n, "seconds": max(5, n // 40),
                                           "bail_on_notice": True,
                                           "default_ignore_notices": False,
                                           "ignore_notices": ROUTINE + sorted(quiet)}, wait=True).get("wait_result") or {}
            if not res.get("paused") or not res.get("raw_paused"):
                self.op("core.pause")
                raise Stop("the game did not pause by itself; it has been paused now")
            ran = max(0, res.get("ticks_elapsed") or 0)  # calendar ticks, not frames
            self.ticks += ran
            left -= max(ran, 1)
            if res.get("reason") == "notice":
                notices = res.get("notices") or []
                texts = [x["text"] for x in notices]
                now = self.look()[0]
                if "date" in now:
                    remember(self.notice_log, now.get("fort"), day_number(now["date"]), texts)
                raise Stop("NOTICE: " + brief_notice(texts) + self.stop_digging(notices))
            v, _ = self.look()
            self.advance_plans()
            self.sample(v, ran)
            self.check(v0, v)
            if self.long:
                why = worsened(v0, v, a0, self.need("fort.attention")["data"])
                if why:
                    raise Stop(why)
                day = self.ticks // DAY
                if day and day % 7 == 0 and ran:
                    s = v["supplies"]
                    print(f"  ... day {day}: drink {s['drinks_units']}, food {s['food_units_total']}, "
                          f"idle {v['operations']['idle_citizens']}", flush=True)
            if target and target():
                return
            if job and not self.jobs_left(job, v):
                return
        if target:
            raise Unfinished(f"it is still unfinished after {days:g} days")
        if job:
            raise Unfinished(f"'{job}' jobs are still unfinished after {days:g} days")

    def stop_digging(self, notices):
        """On damp or warm stone, take the dig marks away around it. The game drops only
        the one tile, and the miners would carry on beside it. Returns what was done."""
        struck = [n for n in notices if any(s in n["text"].lower() for s in STRUCK)]
        if not struck:
            return ""
        size = (self.op("core.status").get("data") or {}).get("map_size") or {}
        done = []
        for n in struck:
            p = n.get("pos")
            if not p or not size:
                done.append("the spot is unknown, so NOTHING was cleared: stop the dig with mode=clear")
                continue
            r = STRUCK_RADIUS
            reply = self.op("designate.rect", {
                "mode": "clear",
                "x1": max(0, p["x"] - r), "x2": min(size["x"] - 1, p["x"] + r),
                "y1": max(0, p["y"] - r), "y2": min(size["y"] - 1, p["y"] + r),
                "z1": max(0, p["z"] - 1), "z2": min(size["z"] - 1, p["z"] + 1)})
            where = f"{p['x']},{p['y']},{p['z']}"
            if reply.get("ok"):
                done.append(f"DIGGING STOPPED: {reply['data'].get('changed', 0)} mark(s) within {r} tiles of {where} "
                            "cleared. Look with world.map before marking there again")
            else:
                done.append(f"could NOT clear the dig marks near {where}: {reply.get('error')}")
        return " | " + "; ".join(done)

    def clear_screen(self):
        """Time can't pass behind a message box, the trade screen or an open menu."""
        for text in (self.op("ui.dismiss_popup").get("data") or {}).get("text") or []:
            print(f"  MESSAGE (now closed): {' '.join(text.split())}")
        if (self.op("trade.status").get("data") or {}).get("trade_screen_open"):
            self.op("trade.close_ui")
        # Escape closes help boxes, alerts and menus; a meeting waits on a choice
        for _ in range(4):
            focus = str((self.op("core.status").get("data") or {}).get("focus") or "dwarfmode/Default")
            if focus == "dwarfmode/Default" or "Diplomacy" in focus:
                return
            print(f"  CLOSED an open screen: {focus}")
            self.op("ui.press", {"key": "LEAVESCREEN"})

    def trade_line(self):
        """What to do about a caravan, while there is one."""
        t = self.op("trade.status").get("data") or {}
        here = [c for c in t.get("caravans") or [] if c.get("state") in ("Approaching", "AtDepot")]
        if not here:
            return None
        c = here[0]
        return (f"caravan {c['state']}, {c.get('days_left')} days before it leaves, "
                f"{t.get('goods_at_depot')} of your goods at the depot. Next: {t.get('next_step')}. "
                "While trading, check their animals (trade.list side=theirs type=CAGE): egg layers "
                "and breeding pairs are worth buying")

    def attention(self):
        r = self.op("fort.attention")
        saved = (r.get("data") or {}).get("fixture_saved")
        if saved:
            print(f"  (collected a test fort: {saved})")
        if not r.get("ok"):
            print(f"  (could not check what needs attention: {r.get('error')})")
        return r.get("data") or {}

    def sample(self, vitals, ticks):
        o = vitals["operations"]
        shops = o.get("workshops") or {}
        self.idle += o.get("idle_citizens", 0) * ticks
        self.dwarves += vitals["population"]["alive"] * ticks
        self.empty += shops.get("empty", 0) * ticks
        self.shops += shops.get("built", 0) * ticks

    def idle_share(self):
        """How idle the fort was while time ran, or None if none did."""
        if not self.dwarves:
            return None
        text = f"idle {100 * self.idle / self.dwarves:.0f}% of dwarf-days"
        if self.shops:
            text += f"; workshops empty {100 * self.empty / self.shops:.0f}%"
        return text

    def jobs_left(self, job, vitals):
        if job != "Dig" or not self.old_jobs:
            return vitals["operations"]["jobs_by_type"].get(job)
        rows = self.need("jobs.list", {"type": job, "limit": 2000})["data"]["jobs"] or []
        return [j for j in rows if j["id"] not in self.old_jobs]

    def explain(self, job):
        """Say why jobs of one type may not be getting done."""
        r = self.op("jobs.list", {"type": job, "limit": 2000})
        jobs = (r.get("data") or {}).get("jobs") or []
        for j in jobs[:3]:
            why = (self.op("jobs.explain", {"id": j["id"]}).get("data") or {}).get("why") or []
            print(f"       job {j['id']}: " + ("; ".join(why) or "has a worker and materials: give it time"))
        if len(jobs) > 3:
            print(f"       ... and {len(jobs) - 3} more: bin/dfctl jobs.list type=\"{job}\"")

    def suggestions(self, vitals):
        """Concrete things that could be queued next turn."""
        out = []
        idle = []
        for kind in ("Workshop", "Furnace"):
            data = self.op("build.list", {"type": kind, "limit": 1000}).get("data") or {}
            idle += [f"{b.get('name') or b.get('kind') or kind} {b['id']}" for b in data.get("buildings") or []
                     if not b.get("jobs") and (b.get("build_stage") or 0) >= (b.get("max_build_stage") or 0)]
        if idle:
            out.append("idle workshops: " + ", ".join(idle[:10]) + (" ..." if len(idle) > 10 else ""))
        if not any(k.startswith(("Dig", "Carve")) for k in vitals["operations"]["jobs_by_type"]):
            out.append("no digging queued")
        spare = []
        for item_type, label in FURNITURE:
            data = self.op("items.list", {"type": item_type, "owned_only": True, "limit": 5000}).get("data") or {}
            n = sum(1 for i in data.get("items") or []
                    if not (i.get("in_building") or i.get("in_job") or i.get("forbidden")))
            if n:
                spare.append(f"{n} {label}")
        if spare:
            out.append("furniture made but not placed: " + ", ".join(spare))
        return out

    def unfinished_work(self):
        """Things started and never completed, which are easy to forget after a long session."""
        zones = (self.op("zone.list").get("data") or {}).get("zones") or []
        boxes = (self.op("build.list", {"type": "Box", "limit": 1000}).get("data") or {}).get("buildings") or []

        def inside(b, z):
            return b["pos"]["z"] == z["pos"]["z"] and all(
                z["pos"][a] <= b["pos"][a] < z["pos"][a] + z[size] for a, size in (("x", "width"), ("y", "height")))

        def ids(rows):
            return ", ".join(str(r["id"]) for r in rows[:10]) + (" ..." if len(rows) > 10 else "")

        rooms = [z for z in zones if z.get("type") == "Bedroom"]
        unowned = [z for z in rooms if z.get("assigned_unit_id") is None]
        bare = [z for z in rooms if not any(inside(b, z) for b in boxes)]
        hospitals = {}
        for z in zones:
            if z.get("location_type") == "HOSPITAL":
                hospitals.setdefault(z.get("location_id"), z)
        farms = (self.op("build.list", {"type": "FarmPlot", "limit": 1000}).get("data") or {}).get("buildings") or []
        fallow = [f for f in farms if f.get("plant_ids") and all(i < 0 for i in f["plant_ids"])]
        out = []
        if fallow:
            out.append(f"{len(fallow)} farm plots have no crop (ids {ids(fallow)}); once built, use build.farm_set_crop")
        if unowned:
            out.append(f"{len(unowned)} bedrooms have no owner (zones {ids(unowned)})")
        if bare:
            out.append(f"{len(bare)} bedrooms have no chest (zones {ids(bare)})")
        if len(hospitals) > 1:
            out.append(f"{len(hospitals)} hospitals (zones {ids(list(hospitals.values()))}); one is usually enough")
        return out

    @staticmethod
    def check(a, b):
        if b["population"]["alive"] < a["population"]["alive"]:
            raise Stop("population fell: someone died or left")
        def kind(w):
            return re.sub(r"\d+", "#", w)   # a count going up or down is the same warning
        old = {kind(w) for w in a["warnings"]}
        new = [w for w in b["warnings"] if kind(w) not in old and not w.startswith("excluded")]
        if new:
            raise Stop("new warning: " + " | ".join(new))
        for label, key, low in (("drink", "drinks_units", LOW_DRINK), ("food", "food_units_total", LOW_FOOD)):
            if a["supplies"][key] >= low * a["population"]["alive"] and \
               b["supplies"][key] < low * b["population"]["alive"]:
                raise Stop(f"{label} has fallen below {low} per dwarf")


def siege_lines(now):
    """The picture while enemies are on the map, and what to do about it."""
    s = now.get("siege")
    if not s:
        return []
    out = [f"{s['total']} enemies in sight; {s['reach_lever']} can walk to a bridge lever now"
           + (f"; {s['fliers']} fly, which raised bridges don't stop" if s.get("fliers") else "")]
    for e in s.get("nearest_rows") or []:
        out.append(f"{e['name']} (id {e['id']}) at {e['x']},{e['y']},{e['z']}"
                   + (", CAN REACH a lever" if e.get("reaches_lever") else "") + (", flies" if e.get("flies") else ""))
    for lv in s.get("bridges") or []:
        for b in lv.get("bridges") or []:
            state = "UP" if b["raised_now"] else "DOWN (open)"
            if b["will_be_raised"] != b["raised_now"]:
                state += ", moving or queued to " + ("raise" if b["will_be_raised"] else "lower")
            out.append(f"bridge {b['id']} (lever {lv['lever']}): {state}")
    if not s.get("bridges"):
        out.append("no lever-linked bridge")
    alert = s.get("alert") or {}
    out.append("civilian alert " + ("ON" if alert.get("active") else "OFF")
               + ("" if alert.get("burrows") else " (no burrow set)"))
    for q in s.get("squads") or []:
        out.append(f"squad {q['id']}: {q['members']} members, order {q.get('order') or 'none'}")
    bare = now.get("soldiers_missing_gear") or []
    if bare:
        out.append(f"{len(bare)} soldier(s) missing gear: keep them behind a raised bridge")
    out.append("to seal and hold: fort.lockdown x=X y=Y z=Z (a post inside, behind the bridge); repeat until every bridge is UP")
    return out


def attention_lines(before, now):
    """What fort.attention found, as things to do; and a line naming the open alerts."""
    def some(rows, text):
        return "; ".join(text(r) for r in rows[:6]) + (f"; and {len(rows) - 6} more" if len(rows) > 6 else "")

    def count(n, word):
        return f"{n} {word}{'' if n == 1 else 's'}"

    todo = []
    for g in now.get("stranded") or []:
        todo.append(f"STRANDED: {count(g['count'], 'citizen')} cut off from the largest group, near "
                    f"{g['x']},{g['y']},{g['z']} ({some(g['names'], str)}). They may have no way to food or drink")
    for s in now.get("seedless") or []:
        todo.append(f"{s['crop']}: {s['seeds']} seed(s) left for {s['tiles']} plot tiles. Stop cooking or eating them "
                    "raw (kitchen.list), brew to get seeds back, buy some, or set another crop")
    thieves = now.get("thieves") or []
    close = [t for t in thieves if t.get("carrying") or t.get("tiles") is None or t["tiles"] <= THIEF_NEAR]
    if close:
        todo.append("THIEF, act now: they grab and escape, and what leaves the map is gone for good: "
                    + some(close, lambda t: f"{t['name']} at {t['x']},{t['y']},{t['z']}" + (" CARRYING something" if t.get("carrying") else ""))
                    + ". Bring goods in, shut the way, or station soldiers")
    far = [t for t in thieves if t not in close]
    if far:
        todo.append("thief far off, carrying nothing (watch, don't chase): "
                    + some(far, lambda t: f"{t['name']} {t['tiles']} tiles from anyone at {t['x']},{t['y']},{t['z']}"))
    for b in now.get("stuck_builds") or []:
        todo.append(f"suspended: {b['type']} {b['id']} ({b['item']}) at {b['x']},{b['y']},{b['z']}. Something may be "
                    "in the way: jobs.explain, or build.remove it")
    for m in now.get("moods") or []:
        who = f"{m['name']} is in a {m['mood'].lower()} mood"
        if m.get("days"):
            who += f" ({m['days']} days so far)"
        if m.get("working"):
            todo.append(f"{who} and is at work: leave them be")
            continue
        if not m.get("building_id"):
            todo.append(f"{who} and has no workshop yet: build the kind they want (troubleshooting.md)")
            continue
        def want(w):
            have = []
            if w.get("usable") is not None:
                have.append(f"{w['usable']} free in the fort" if w["usable"] else "none free in the fort")
            if w.get("held"):
                have.append(f"{w['held']} worn or carried by someone")
            if w.get("on_caravan"):
                have.append(f"{w['on_caravan']} on the caravan: trade for it")
            return f"{w['count']} {w['item']}" + (f" ({', '.join(have)})" if have else "")

        wants = ", ".join(want(w) for w in m.get("waiting_for") or [])
        todo.append(f"{who} at {m.get('workshop') or 'a workshop'} (building {m['building_id']})"
                    + (f", waiting for: {wants}. Supply it now or they will die or go mad" if wants
                       else ", gathering materials"))
    for w in now.get("wildlife") or []:
        todo.append(f"wild, not a siege: {w['count']} x {w['name']}{' (flies)' if w.get('flies') else ''}, the nearest "
                    f"{w.get('tiles', '?')} tiles from a dwarf at {w.get('x')},{w.get('y')},{w.get('z')}. Don't seal the fort for "
                    "animals: keep work away, and post a squad only if they come close")
    hurt = now.get("wounded") or []
    if hurt:
        def state(u):
            words = [f"needs {', '.join(u['needs'])}"] if u.get("needs") else []
            words += [w for w, key in (("bleeding", "bleeding"), ("in pain", "in_pain")) if u.get(key)]
            return f"{u['name']} ({', '.join(words)})"
        todo.append(f"{len(hurt)} wounded: {some(hurt, state)}"
                    + ("" if now.get("hospital") else
                       ". There is no hospital: zone.create type=MeetingHall location=hospital"))
    if now.get("hospitals_without_doctor"):
        where = ", ".join(str(i) for i in now["hospitals_without_doctor"])
        todo.append(f"no doctor at hospital location {where} (the chief medical dwarf does not count): "
                    "zone.assign_role location=N role=DOCTOR unit_id=N")
    if now.get("hospital_short"):
        how = {"water": "water (build.well)", "bucket": "a bucket", "thread": "thread", "cloth": "cloth",
               "soap": "soap"}
        why = now.get("soap_blockers") or []
        todo.append("the hospital has no " + ", ".join(how[k] for k in now["hospital_short"])
                    + ": stock it before someone is hurt"
                    + (". No soap because: " + "; ".join(why) if why else ""))
    if now.get("petitions_pending"):
        def petition(p):
            wants = (p.get("wants") or p.get("kind") or "?").replace("_", " ").lower()
            if p.get("profession_hall"):
                wants += f" for {p['profession_hall'].lower()}s"
            if wants == "residency":
                wants += " (a resident can't join squads, and needs no bedroom)"
            if p.get("needs_value"):
                wants += f" worth {p['needs_value']}"
            return f"id {p['id']}: {p.get('who') or 'someone'} wants {wants}"

        asked = now.get("petitions") or []
        todo.append(f"{count(now['petitions_pending'], 'petition')} waiting for an answer "
                    "(petitions.answer_ui id=N answer=approve|deny)" + (f": {some(asked, petition)}" if asked else ""))
    dip = now.get("diplomat")
    if dip and dip.get("ready"):
        todo.append(f"{dip.get('visitor') or 'a liaison'} is ready to meet"
                    + (f" (about {dip['days_left']} days left)" if dip.get("days_left") else "")
                    + ": diplomacy.meet_ui, ask next year's caravan to prioritize what the fort needs (at a high markup) with diplomacy.request, then diplomacy.finish_ui, which says what they will pay extra for")
    elif dip:
        fixes = []
        if dip.get("leader_is_broker"):
            fixes.append("appoint another broker (nobles.vacate position=BROKER, nobles.assign)")
        todo.append(f"a diplomat is waiting to meet {dip.get('leader') or 'your leader'}"
                    + (": " + "; ".join(fixes) if fixes else ""))
    nobles = now.get("nobles") or {}
    for m in nobles.get("mandates") or []:
        what = f"make {m['remaining']} {m['item']}" if m["kind"] == "Make" else f"{m['kind'].lower()} mandate on {m['item']}"
        todo.append(f"mandate from {m.get('who') or 'a noble'}: {what}, about {m['days_left']} days left")
    for d in nobles.get("demands") or []:
        todo.append(f"{d['who']} demands a {d['item']}, about {d['days_left']} days left")
    for r in nobles.get("rooms") or []:
        if not r["has_one"]:
            todo.append(f"{r['who']} has no {r['room']} and needs at least a {r['needs']}: "
                        "zone.create, zone.assign_unit")
    for a in now.get("agreements") or []:
        if a.get("missing"):
            todo.append(f"promised a {a['wants'].lower()} to {a.get('who') or 'petitioners'}: "
                        + "; ".join(a["missing"]))
    crops = now.get("kitchen") or []
    if crops:
        todo.append(f"the kitchen may cook {count(len(crops), 'crop')} and lose the seed "
                    f"({some(crops, str)}): kitchen.set_cooking what=crops cook=false")
    raw = now.get("soldiers_missing_gear") or []
    if raw:
        todo.append(f"{count(len(raw), 'soldier')} without full gear: "
                    + some(raw, lambda u: f"{u['name']} ({', '.join(u['missing'])})"))
    pop, soldiers = now.get("population", 0), now.get("soldiers")
    low, high = (-(-pop * percent // 100) for percent in SQUAD_PERCENT)   # rounded up
    if soldiers is not None and pop >= SQUAD_FROM and soldiers < low:
        todo.append(f"the squad is behind: {count(soldiers, 'soldier')} for {pop} dwarves, want at least "
                    f"{low if low == high else f'{low}-{high}'} (15-20%), more in a dangerous place or a rich fort: "
                    "military.squad_create, military.assign")
    if now.get("zones_off"):
        todo.append(f"{count(now['zones_off'], 'zone')} switched off, so unused: zone.set_active all=true")
    for r in now.get("full_refuse") or []:
        todo.append(f"refuse pile {r['id']} is nearly full ({r['used']} of {r['tiles']} tiles), so refuse "
                    "is left to rot where it lies: add another with stockpile.create categories='[\"refuse\"]', outdoors or "
                    "in a room by itself reached only by a door or hatch")
    grazers = now.get("unpastured_grazers") or []
    if grazers:
        todo.append(f"{count(len(grazers), 'grazing animal')} without a pasture, which can starve "
                    f"(ids {', '.join(str(i) for i in grazers[:8])}): zone.create type=Pen on grass, "
                    "zone.assign_animal")
    for o in now.get("squad_orders") or []:
        if o.get("type") == "station":
            p = o["pos"]
            what = f"is posted at {p['x']},{p['y']},{p['z']}"
        else:
            what = f"has a kill order, {count(o.get('targets_left', 0), 'target')} left"
        todo.append(f"squad {o['squad_id']} {what}; it stays so until military.cancel_orders "
                    f"squad_id={o['squad_id']}")
    crimes = now.get("crimes") or {}
    if crimes.get("unsolved"):
        todo.append(f"{count(crimes['unsolved'], 'crime')} unsolved: justice.cases, then justice.interrogate "
                    "case=N unit_id=N" + ("" if crimes.get("officer")
                                          else ". There is no sheriff to do it: nobles.assign position=SHERIFF"))
    dead = now.get("unhonoured_dead") or []
    if dead:
        todo.append(f"{len(dead)} dead not laid to rest, who haunt the fort as ghosts: "
                    + some(dead, lambda d: f"{d['name']} (unit {d['unit_id']}{', a ghost now' if d.get('ghost') else ''})")
                    + ". Give each a Tomb zone with a coffin, sharing no tile with another zone, or memorial.engrave unit_id=N")
    loose = now.get("loose_artifacts") or []
    waiting = [i for i in loose if i.get("display_id") is None]
    if waiting:
        todo.append(f"{count(len(waiting), 'artifact')} unplaced, open to theft: "
                    + some(waiting, lambda i: f"{i['name']} (item {i.get('id')}{', outside' if i.get('outside') else ''})")
                    + ". Put it on a pedestal (build.display id=BUILDING item_id=ITEM), "
                      "or build it with build.furniture if it is furniture")
    todo += stone_lines(now.get("stone") or {})
    brew = now.get("brewing") or {}
    if brew.get("order_limit") is not None and brew.get("manager") is False:
        todo.append("there are work orders but no manager: nobles.assign position=MANAGER unit_id=UNIT")
    if brew.get("stills"):
        if brew.get("order_limit") is None:
            todo.append("no standing drink order: workorder.apply_set name=basics")
        elif brew["order_limit"] < 8 * pop:
            todo.append(f"the drink order stops at {brew['order_limit']}, too low for {pop} dwarves: "
                        "workorder.apply_set name=basics")
    total = {r["kind"]: r["count"] for r in now.get("alerts") or []}
    old = {r["kind"]: r["count"] for r in before.get("alerts") or []}
    fresh = total.get("COMBAT", 0) - old.get("COMBAT", 0)
    if fresh > 0:
        todo.append(f"{count(fresh, 'new combat report')}: core.announcements, and see who is hurt")
    named = ", ".join(f"{k} {total[k]}" for k in ALERTS if k in total)
    return todo, named or None


def unstable(vitals, attention):
    """Why this fort shouldn't be left to run for long; empty if it may."""
    pop = vitals["population"]["alive"]
    s = vitals["supplies"]
    why = [w for w in vitals["warnings"] if not w.startswith("excluded")]
    if s["drinks_units"] < LOW_DRINK * pop:
        why.append("drink is low")
    if s["food_units_total"] < LOW_FOOD * pop:
        why.append("food is low")
    limit = (attention.get("brewing") or {}).get("order_limit")
    if limit is None or limit < 8 * pop:
        why.append("no drink order big enough (workorder.apply_set name=basics)")
    if not (attention.get("brewing") or {}).get("manager"):
        why.append("no manager to run the orders (nobles.assign position=MANAGER)")
    if attention.get("hostiles"):
        why.append(f"{attention['hostiles']} hostile creatures in sight")
    if attention.get("wounded"):
        why.append("someone is wounded")
    return why


def worsened(v0, v, a0, a):
    """Something a long turn should stop for that no notice need announce."""
    if a.get("hostiles", 0) > a0.get("hostiles", 0):
        return "a hostile creature came into sight"
    if {t["id"] for t in a.get("thieves") or []} - {t["id"] for t in a0.get("thieves") or []}:
        return "a thief came into sight: act now, before it escapes with goods"
    if sum(w["count"] for w in a.get("wildlife") or []) > sum(w["count"] for w in a0.get("wildlife") or []):
        return "a dangerous wild animal came into sight"
    if {u["id"] for u in a.get("wounded") or []} - {u["id"] for u in a0.get("wounded") or []}:
        return "someone was wounded"
    if a.get("petitions_pending", 0) > a0.get("petitions_pending", 0):
        return "a new petition is waiting"
    if a.get("stressed", 0) > a0.get("stressed", 0):
        return "another dwarf became badly stressed"
    pop = v["population"]["alive"]
    if v["operations"]["idle_citizens"] * 2 >= pop > v0["operations"]["idle_citizens"] * 2:
        return "half the fort has run out of work"
    if (a.get("stone") or {}).get("usable", 99) < 10 <= (a0.get("stone") or {}).get("usable", 0):
        return "crafters have run out of usable stone: queue digging"
    return None


def stone_lines(s):
    """What is holding back stone goods, if anything."""
    if not s:
        return []
    if s["usable"] < 10:
        return [f"only {s['usable']} boulders that crafters may use ({s['miners']} miners, {s['picks']} picks): "
                "keep a large dig going, with 4-6 miners and spare picks"]
    have = f"{s['usable']} usable boulders"
    if not s["craft_workshops"]:
        return [f"{have} and no craft workshop: build.workshop type=Craftsdwarfs"]
    if not s["crafters"]:
        return [f"{have} and nobody does stone crafts: units.set_labor labors='[\"STONE_CRAFT\"]'"]
    if not s["craft_orders"] and s["idle_craft_workshops"]:
        return [f"{have} and idle craft workshops: workorder.apply_set name=exports"]
    return []


CANCEL = re.compile(r"^(.+?) cancels (.+)$")


def mute_key(text):
    """The part of a cancellation that its repeats share, or None if it must always stop."""
    m = CANCEL.match(text)
    if not m or any(w in text.lower() for w in NEVER_MUTE):
        return None
    reason = re.search(r": (Interrupted by [^.]+)", m[2])
    return f": {reason[1]}." if reason else f"cancels {m[2]}"


def day_number(date):
    return date["year"] * 336 + date["month"] * 28 + date["day"]


def muted(path, fort, today):
    """The cancellations this fort already stopped for lately, as {notice part: day}."""
    try:
        record = json.loads(path.read_text())
    except (AttributeError, OSError, ValueError):
        return {}
    if record.get("fort") != fort:
        return {}
    # a day ahead of now means an older save was loaded
    return {k: d for k, d in record["stopped"].items() if 0 <= today - d < MUTE_DAYS}


def remember(path, fort, today, texts):
    keys = [k for k in map(mute_key, texts) if k]
    if keys:
        path.parent.mkdir(exist_ok=True)
        stopped = {**muted(path, fort, today), **dict.fromkeys(keys, today)}
        path.write_text(json.dumps({"fort": fort, "stopped": stopped}))


def collapse(items):
    """(id, text) notices as lines, oldest first: one per cancelled job and reason."""
    groups = {}
    for i, text in items:
        m = CANCEL.match(text)
        key = m[2] if m else (i, text)
        g = groups.pop(key, [])   # popped so the group moves to its latest place
        g.append((i, text))
        groups[key] = g
    lines = []
    for key, g in groups.items():
        if len(g) == 1:
            lines.append(f"[{g[0][0]}] {g[0][1]}")
        else:
            ids = ",".join(str(i) for i, _ in g[:8]) + (",..." if len(g) > 8 else "")
            lines.append(f"[{ids}] {len(g)} times, cancels {key}")
    return lines


def brief_notice(texts):
    """The notices that stopped a turn, repeats said once."""
    lines = collapse(list(enumerate(texts)))
    return " | ".join(re.sub(r"^\[[\d,.]+\] ", "", x) for x in lines)


def gone_since(a, b):
    before = [d["unit_id"] for d in a["population"].get("recent_deaths") or []]
    return [d["name"] for d in b["population"].get("recent_deaths") or [] if d["unit_id"] not in before]


def report(a, seen, b, notices, ticks, share=None, trade=None, attention=({}, {}), stale=None):
    d, s0, s1, o = b["date"], a["supplies"], b["supplies"], b["operations"]
    pop = b["population"]["alive"]
    print(f"\nNOW  year {d['year']} month {d['month']} day {d['day']} "
          f"({ticks / DAY:.1f} days passed), paused")
    residents = b["population"].get("residents")
    print(f"  dwarves {pop} (peak {b['population']['peak']}"
          + (f"; {residents} of them residents: no squads, no bedrooms needed" if residents else "") + "), "
          + ("" if share else f"idle {o['idle_citizens']}, ") + f"mood {b['happiness']['median_category']}, worst {b['happiness']['p10_worst_category']}")
    keys = (("drink", "drinks_units"), ("food", "food_units_total"), ("seeds", "seeds_units"),
            ("brewable", "brewable_units"), ("empty barrels", "empty_food_containers"), ("wood", "wood"), ("stone", "boulders"),
            ("goods", "finished_goods"))
    print("  " + ", ".join(f"{n} {s1[k]}" + (f" ({s1[k] - s0[k]:+d})" if s1[k] != s0[k] else "")
                           for n, k in keys))
    if s1.get("approximate"):
        print(f"  (stock {s1.get('rounded_because') or 'counts are rounded'})")
    if share:
        print(f"  {share}")
    w, x = b["wealth"], b["exports"]
    print(f"  wealth {w['created']}, exported {w['exported']}; trade goods {x['goods_count']} "
          f"worth {x['goods_value']} ({x['made_this_season']} made this season)")
    new = b["population"]["alive"] - a["population"]["alive"]
    if new > 0:
        print(f"  {new} new dwarves: check units.roster and units.suggest_labors")
    print("  jobs: " + (", ".join(f"{k} x{n}" for k, n in sorted(o["jobs_by_type"].items())) or "none"))
    found, open_alerts = attention_lines(*attention)
    if open_alerts:
        print(f"  open alerts: {open_alerts}")

    todo = []
    if b["population"]["below_fail_threshold"]:
        todo.append("fewer than half of peak population is alive: the fort has FAILED")
    todo += [w for w in b["warnings"] if not w.startswith("excluded")]
    gone = gone_since(a, b)
    if gone:
        todo.append(f"GONE, died or left: {', '.join(gone)}. Find out why before the next turn")
    if trade:
        todo.append(trade)
    todo += found
    if stale:
        todo.append(stale)
    if s1["drinks_units"] < LOW_DRINK * pop:
        todo.append(f"drink is low ({s1['drinks_units']} for {pop} dwarves)")
    if s1["food_units_total"] < LOW_FOOD * pop:
        todo.append(f"food is low ({s1['food_units_total']} for {pop} dwarves)")
    if b["beds"]["shortfall"] > 0:
        todo.append(f"{b['beds']['shortfall']} more beds needed")
    unmet = [n for n in (b.get("happiness") or {}).get("top_unmet_needs") or [] if n["count"] * 3 >= pop]
    if unmet:
        todo.append("unmet needs: " + ", ".join(f"{n['need']} ({n['count']} dwarves)" for n in unmet[:3])
                    + ": see troubleshooting.md")
    if o["idle_citizens"] * 3 >= pop:
        todo.append(f"{o['idle_citizens']} dwarves are idle: queue more work")
    under = siege_lines(attention[1])
    if under:
        print("UNDER ATTACK")
        for x in under:
            print(f"  - {x}")
    print("ATTENTION" + ("" if todo else "  nothing urgent: work on your curriculum stage"))
    for t in todo:
        print(f"  - {t}")
    fresh = [(i, t) for (i, n), t in notices.items() if (i, n) not in seen]
    old = [(i, t) for (i, n), t in notices.items() if (i, n) in seen]
    for title, items in (("NEW NOTICES", fresh), ("OLDER NOTICES, not cleared", old)):
        if items:
            print(title)
            lines = collapse(items)
            for line in lines[-12:]:
                print(f"  {line}")
            if len(lines) > 12:
                print(f"  ... and {len(lines) - 12} more: bin/dfctl core.announcements limit=200")


def plain_days(turn, lines):
    """Days that are sure to pass: waits with no for=, which can't end early."""
    parsed = [turn.parse(x) for x in lines]
    return sum(float(raw.get("days", 2)) for _, op, raw in parsed if op == "wait" and "for" not in raw)


def checkpoint_due(root, profile, date, now):
    """True from the start of a new season until notes.py writes a checkpoint."""
    record = root / "run" / f"turn-season-{profile or 'main'}.json"
    season = date["year"] * 4 + date["month"] // 3
    try:
        old = json.loads(record.read_text())
    except (OSError, ValueError):
        old = {"season": season, "since": 0}   # first turn: nothing to report yet
    since = old["since"] if old["season"] == season else now
    record.parent.mkdir(exist_ok=True)
    record.write_text(json.dumps({"season": season, "since": since}))
    stamp = root / "notes" / ".checkpoint-stamp"
    return since > (stamp.stat().st_mtime if stamp.exists() else 0)


def lesson_due(root, profile, gone, now):
    """The names to learn from, from a death or departure until LESSONS.md is written."""
    record = root / "run" / f"turn-lesson-{profile or 'main'}.json"
    try:
        old = json.loads(record.read_text())
    except (OSError, ValueError):
        old = {"since": 0, "names": []}
    lessons = root / "notes" / "LESSONS.md"
    if old["names"] and lessons.exists() and lessons.stat().st_mtime > old["since"]:
        old = {"since": 0, "names": []}
    if gone:
        old = {"since": now, "names": (old["names"] + gone)[-10:]}
    record.parent.mkdir(exist_ok=True)
    record.write_text(json.dumps(old))
    return old["names"]


def turn_files(root, profile):
    profile = profile or os.environ.get("DF_PROFILE")
    stem = root / "run" / f"turn-{profile or 'main'}"
    return stem.with_suffix(".lock"), stem.with_suffix(".log")


def take(lock):
    """The open lock file if no turn holds it, else None. Freed when its holders exit."""
    lock.parent.mkdir(exist_ok=True)
    f = lock.open("a")
    try:
        fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        f.close()
        return None
    return f


def start_background(lines, held, log):
    with log.open("w") as out:
        child = subprocess.Popen([sys.executable, "-u", __file__, *sys.argv[1:], "--detached"],
                                 stdin=subprocess.PIPE, stdout=out, stderr=subprocess.STDOUT, text=True,
                                 pass_fds=[held.fileno()], start_new_session=True)
    child.stdin.write("".join(x + "\n" for x in lines))
    child.stdin.close()
    print(f"LONG TURN started in the background (process {child.pid})", flush=True)


def follow(lock, log, budget=BUDGET - 10):
    """Show a background turn's report once it ends, or how far it has got."""
    end = time.monotonic() + budget
    while True:
        free = take(lock)
        if free:
            free.close()
            text = log.read_text(errors="replace") if log.exists() else "no background turn to show"
            print(text)
            return 1 if re.search(r"^(STOPPED|NOT DONE)", text, re.M) else 0
        if time.monotonic() > end:
            print(log.read_text(errors="replace"), end="")
            print("STILL RUNNING: call turn.py --wait")
            return 0
        time.sleep(2)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--days", type=float, default=0,
                    help=f"days to run after the steps, 0 to {LONG_DAYS:g}; over {MAX_DAYS:g} runs in the background")
    ap.add_argument("--wait", action="store_true", help="wait for a background turn and show its report")
    ap.add_argument("--detached", action="store_true", help=argparse.SUPPRESS)
    ap.add_argument("--ok-warnings", action="store_true", help="let time pass even if a step gave a warning")
    ap.add_argument("--profile", choices=["main", "test"])
    ns = ap.parse_args()
    if not 0 <= ns.days <= LONG_DAYS:
        ap.error(f"--days must be between 0 and {LONG_DAYS:g}")
    # This script lives in <project>/skills/<skill>/scripts/, possibly reached through a link.
    root = pathlib.Path(os.environ.get("DF_ROOT") or pathlib.Path(__file__).resolve().parents[3])
    lock, log = turn_files(root, ns.profile)
    if ns.wait:
        return follow(lock, log)
    lines = [] if sys.stdin.isatty() else [x.strip() for x in sys.stdin]
    lines = [x for x in lines if x and not x.startswith("#")]
    goals = [x for x in lines if re.match(r"goal(\s|$)", x)]
    steps = [x for x in lines if x not in goals]
    held = None
    if not ns.detached:   # a background turn inherits its parent's lock
        held = take(lock)
        if not held:
            print("STOPPED before doing anything: a turn is still running; see it with turn.py --wait")
            return 1
    turn = Turn(root, ns.profile)

    try:
        # Catch typing mistakes before anything changes.
        known = {o["name"] for o in turn.need("core.catalog")["data"]["operations"]}
        for line in steps:
            _, op, raw = turn.parse(line)
            if op in BLOCKED:
                raise Stop(f"{op} is not a step. Use 'wait days=N' or --days for time")
            if op == "wait":
                if set(raw) - {"days", "for"} or not 0 < float(raw.get("days", 2)) <= MAX_DAYS:
                    raise Stop(f"use: wait days=N [for=$name or for=\"Job type\"], N up to {MAX_DAYS:g}")
            elif op not in known | BUTTONS:
                raise Stop(f"unknown operation: {op}")
        total = plain_days(turn, steps) + ns.days
        if total > LONG_DAYS:
            raise Stop(f"this turn asks for {total:g} days (wait days=N lines plus --days); "
                       f"the limit is {LONG_DAYS:g}. Use one or the other")
        turn.long = total > MAX_DAYS
        if turn.long and not ns.detached:
            start_background(lines, held, log)   # goal lines go along
            held.close()   # the background turn still holds the lock
            return follow(lock, log)
        if turn.long:
            def stop(*_):
                turn.op("core.pause")
                print("STOPPED: the turn was killed; the game is paused", flush=True)
                os._exit(1)
            signal.signal(signal.SIGTERM, stop)
            signal.signal(signal.SIGINT, stop)
        parsed = [turn.parse(x) for x in steps]
        doing = summary([p for p in parsed if p[1] != "wait"], total)
        said = {"goal": goals[-1][4:].strip().strip('"')[:200]} if goals else {}
        if doing:
            said["doing"] = doing
        note = turn.need("ui.agent_note", said).get("data") or {}
        before, seen = turn.look()
        noticed = turn.attention()
        if any(turn.parse(x)[2].get("for") == "Dig" for x in steps if turn.parse(x)[1] == "wait"):
            rows = turn.need("jobs.list", {"type": "Dig", "limit": 2000})["data"]["jobs"] or []
            turn.old_jobs = {j["id"] for j in rows}
            if rows:
                print(f"note: {len(rows)} Dig jobs already under way will not be waited for")
    except (Stop, ValueError) as e:
        print(f"STOPPED before doing anything: {e}")
        return 1

    if steps:
        print("STEPS")
    problem, not_done = turn.play(steps, ns.days, ns.ok_warnings)
    if problem:
        print(f"STOPPED: {problem}")
    if not_done:
        print("NOT DONE (fix the cause, then resend these):")
        for x in not_done:
            print(f"  {turn.fill(x)}")
    try:
        after, notices = turn.look()
        report(before, seen, after, notices, turn.ticks, turn.idle_share(), turn.trade_line(),
               (noticed, turn.attention()), stale_goal(note))
        turn.clear_routine(notices)
        turn.retire_old()
        if checkpoint_due(root, ns.profile, after["date"], time.time()):
            print("CHECKPOINT DUE (new season): run fort.history and units.roster, then write it:\n"
                  "  python3 skills/df-self-improvement/scripts/notes.py checkpoint   (see SKILL.md, \"Every season\")")
            print("  Also run fort.thoughts: what lifts and lowers mood, and what could you add or fix for it?")
            for x in (turn.op("fort.readiness").get("data") or {}).get("gaps") or []:
                print(f"  DEFENCE GAP: {x}")
        gone = gone_since(before, after)
        lost = lesson_due(root, ns.profile, gone, time.time())
        if lost:
            print(f"LESSON DUE ({', '.join(lost)} died or left): find the cause, then add it to notes/LESSONS.md\n"
                  "  (see SKILL.md, \"Learning\"). A tool that hid it goes in the Friction Queue of notes/PLAYTEST.md")
        turn.advance_plans()
        print(goal_line(note))
        undone = turn.plan_lines() + turn.unfinished_work()
        if undone:
            print("UNFINISHED")
            for x in undone:
                print(f"  - {x}")
        ideas = turn.suggestions(after)
        if ideas:
            print("COULD DO NEXT")
            for x in ideas:
                print(f"  - {x}")
    except Stop as e:
        print(f"could not read the fort: {e}")
        return 1
    wait_step = any(turn.parse(x)[1] == "wait" for x in steps)
    if ns.days > 0 or wait_step:
        jobs = sum(1 for x in steps if turn.parse(x)[1].startswith(WORK_PREFIXES))
        if jobs <= 1:
            print(f"ADVICE: only {jobs} work step(s) this turn. Batch more independent "
                  "jobs/steps (up to ~5, or 20 once predictions hold) in one call so time "
                  "passes once; add a 'wait days=N for=\"Job\"' step to fill gaps.")
    return 1 if problem or not_done else 0


if __name__ == "__main__":
    sys.exit(main())
