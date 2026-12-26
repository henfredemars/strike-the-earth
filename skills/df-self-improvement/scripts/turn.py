#!/usr/bin/env python3
"""Play one Dwarf Fortress turn in a single call: do steps, let time pass, report.

  python3 skills/df-self-improvement/scripts/turn.py [--days N] <<'EOF_STEPS'
  designate.trees count=5
  spot = world.find_spot x=X y=Y z=Z radius=20 width=3 height=3
  shop = build.workshop type=Still at=$spot
  wait days=2 for="Construct Building"
  workshop.add_job building_id=$shop job="brew drink from plant" count=3
  EOF_STEPS

Each step is a dfctl command without "bin/dfctl". "name = step" keeps its result:
$name is its id, at=$name its x y z, $name.key any other field. Everything stops,
paused, at the first problem, and the steps not done are listed.
It only runs ordinary dfctl operations, so the fair-play rules are unchanged.
"""
import argparse
import json
import os
import pathlib
import re
import shlex
import subprocess
import sys
import time

DAY = 1200            # ticks
CHUNK = 1200          # look at the fort at least once a day
MAX_DAYS = 6.0        # per call
BUDGET = 95.0         # wall seconds; most agent shells stop a command at 120
LOW_DRINK = 5         # per citizen
LOW_FOOD = 10
# Notices that do not stop the clock. Everything else does, at once. dfctl's own
# default skips every "cancels ..." notice, which would hide "Interrupted by Goblin",
# so list only routine reasons here. If unsure about one, leave it out.
ROUTINE = ["has been completed", "has been appointed to the position", "has become a ",
           "there is nothing to catch in the", "eeds ", "tem inaccessible",
           "nappropriate dig square", "ob item misplaced", "etting something to eat",
           "etting something to drink", "oing to sleep",
           "will be leaving soon", "have embarked on their journey",
           " is visiting.", "is visiting",
           "attracted no migrants this season", "You have struck ",
           "You have found ", "has created a masterpiece",
           "has formed a ", "has grown attached to "]
BLOCKED = {"core.pulse", "core.save"}
# Steps that queue work or change the fort (used for the batching advice).
WORK_PREFIXES = ("workshop.add_job", "workorder.add", "designate.", "build.",
                 "stockpile.create", "stockpile.set_categories", "zone.create",
                 "zone.assign_unit", "military.")


class Stop(Exception):
    pass


class Turn:
    def __init__(self, root, profile):
        self.cmd = [str(root / "bin/dfctl")] + (["--profile", profile] if profile else [])
        self.root = root
        self.names = {}
        self.t0 = time.monotonic()
        self.ticks = 0

    def op(self, name, args=None, wait=False):
        quiet = ["--no-log"] if name in ("fort.vitals", "core.announcements", "core.catalog") else []
        cmd = self.cmd + quiet + (["--wait", "--wait-timeout", "60"] if wait else [])
        p = subprocess.run(cmd + [name, json.dumps(args or {})],
                           capture_output=True, text=True, cwd=self.root)
        try:
            return json.loads(p.stdout or p.stderr)
        except ValueError:
            return {"ok": False, "error": (p.stderr or p.stdout or "no reply").strip()[-300:]}

    def need(self, name, args=None, wait=False):
        r = self.op(name, args, wait)
        if not r.get("ok"):
            raise Stop(f"{name}: {r.get('error')}")
        return r

    def look(self):
        v = self.need("fort.vitals")["data"]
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
            raise Stop("no clear spot that size nearby; dig one or use a larger radius")
        if isinstance(data.get("created"), dict):
            data = {**data, **data["created"]}
        if name:
            self.names[name] = data
        shown = ["id=%s" % data["id"]] if "id" in data else []
        if op == "world.find_spot":
            shown = ["at %(x)s,%(y)s,%(z)s" % data]
        shown += [f"{k}={data[k]}" for k in ("changed", "skipped", "marked", "count", "ready", "removed")
                  if isinstance(data.get(k), (int, bool))]
        print(f"  ok   {line}" + (f"   -> {' '.join(shown)}" if shown else ""))
        for w in r.get("warnings") or []:
            print(f"       WARNING: {w}")
        return bool(r.get("warnings"))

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

    # ---- time ----
    def run(self, days, job=None):
        """Let time pass. Returns why it ended; raises Stop when a decision is needed."""
        left = int(days * DAY)
        v0, _ = self.look()
        while left > 0:
            if time.monotonic() - self.t0 > BUDGET - 15:
                raise Stop("out of time for one call; run again to continue")
            n = min(left, 300 if job else CHUNK)
            res = self.need("core.pulse", {"ticks": n, "seconds": max(5, n // 40),
                                           "bail_on_notice": True,
                                           "default_ignore_notices": False,
                                           "ignore_notices": ROUTINE}, wait=True).get("wait_result") or {}
            if not res.get("paused") or not res.get("raw_paused"):
                self.op("core.pause")
                raise Stop("the game did not pause by itself; it has been paused now")
            ran = max(0, (res.get("ended_frame") or 0) - (res.get("started_frame") or 0))
            self.ticks += ran
            left -= max(ran, 1)
            if res.get("reason") == "notice":
                texts = [x["text"] for x in res.get("notices") or []]
                raise Stop("NOTICE: " + " | ".join(texts))
            v, _ = self.look()
            self.check(v0, v)
            if job and not v["operations"]["jobs_by_type"].get(job):
                return
        if job:
            raise Stop(f"'{job}' jobs are still unfinished after {days:g} days")

    @staticmethod
    def check(a, b):
        if b["population"]["alive"] < a["population"]["alive"]:
            raise Stop("population fell: someone died or left")
        new = [w for w in b["warnings"] if w not in a["warnings"] and not w.startswith("excluded")]
        if new:
            raise Stop("new warning: " + " | ".join(new))
        for label, key, low in (("drink", "drinks_units", LOW_DRINK), ("food", "food_units_total", LOW_FOOD)):
            if a["supplies"][key] >= low * a["population"]["alive"] and \
               b["supplies"][key] < low * b["population"]["alive"]:
                raise Stop(f"{label} has fallen below {low} per dwarf")


def report(a, seen, b, notices, ticks):
    d, s0, s1, o = b["date"], a["supplies"], b["supplies"], b["operations"]
    pop = b["population"]["alive"]
    print(f"\nNOW  year {d['year']} month {d['month']} day {d['day']} "
          f"({ticks / DAY:.1f} days passed), paused")
    print(f"  dwarves {pop} (peak {b['population']['peak']}), idle {o['idle_citizens']}, "
          f"mood {b['happiness']['median_category']}, worst {b['happiness']['p10_worst_category']}")
    keys = (("drink", "drinks_units"), ("food", "food_units_total"), ("seeds", "seeds_units"),
            ("empty barrels", "empty_food_containers"), ("wood", "wood"), ("stone", "boulders"),
            ("goods", "finished_goods"))
    print("  " + ", ".join(f"{n} {s1[k]}" + (f" ({s1[k] - s0[k]:+d})" if s1[k] != s0[k] else "")
                           for n, k in keys))
    print("  jobs: " + (", ".join(f"{k} x{n}" for k, n in sorted(o["jobs_by_type"].items())) or "none"))

    todo = []
    if b["population"]["below_fail_threshold"]:
        todo.append("fewer than half of peak population is alive: the fort has FAILED")
    todo += [w for w in b["warnings"] if not w.startswith("excluded")]
    if s1["drinks_units"] < LOW_DRINK * pop:
        todo.append(f"drink is low ({s1['drinks_units']} for {pop} dwarves)")
    if s1["food_units_total"] < LOW_FOOD * pop:
        todo.append(f"food is low ({s1['food_units_total']} for {pop} dwarves)")
    if b["beds"]["shortfall"] > 0:
        todo.append(f"{b['beds']['shortfall']} more beds needed")
    if o["idle_citizens"] * 3 >= pop:
        todo.append(f"{o['idle_citizens']} dwarves are idle: queue more work")
    print("ATTENTION" + ("" if todo else "  nothing urgent: work on your curriculum stage"))
    for t in todo:
        print(f"  - {t}")
    fresh = [(i, t) for (i, n), t in notices.items() if (i, n) not in seen]
    old = [(i, t) for (i, n), t in notices.items() if (i, n) in seen]
    for title, items in (("NEW NOTICES", fresh), ("OLDER NOTICES, not cleared", old)):
        if items:
            print(title)
            for i, t in items[-12:]:
                print(f"  [{i}] {t}")
            if len(items) > 12:
                print(f"  ... and {len(items) - 12} more: bin/dfctl core.announcements limit=200")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--days", type=float, default=0, help=f"days to run after the steps, 0 to {MAX_DAYS:g}")
    ap.add_argument("--ok-warnings", action="store_true", help="let time pass even if a step gave a warning")
    ap.add_argument("--profile", choices=["main", "test"])
    ns = ap.parse_args()
    if not 0 <= ns.days <= MAX_DAYS:
        ap.error(f"--days must be between 0 and {MAX_DAYS:g}")
    # This script lives in <project>/skills/<skill>/scripts/, possibly reached through a link.
    root = pathlib.Path(os.environ.get("DF_ROOT") or pathlib.Path(__file__).resolve().parents[3])
    lines = [] if sys.stdin.isatty() else [x.strip() for x in sys.stdin]
    lines = [x for x in lines if x and not x.startswith("#")]
    turn = Turn(root, ns.profile)

    try:
        # Catch typing mistakes before anything changes.
        known = {o["name"] for o in turn.need("core.catalog")["data"]["operations"]}
        for line in lines:
            _, op, raw = turn.parse(line)
            if op in BLOCKED:
                raise Stop(f"{op} is not a step. Use 'wait days=N' or --days for time")
            if op == "wait":
                if set(raw) - {"days", "for"} or not 0 < float(raw.get("days", 2)) <= MAX_DAYS:
                    raise Stop(f"use: wait days=N [for=\"Job type\"], N up to {MAX_DAYS:g}")
            elif op not in known:
                raise Stop(f"unknown operation: {op}")
        before, seen = turn.look()
    except (Stop, ValueError) as e:
        print(f"STOPPED before doing anything: {e}")
        return 1

    problem, done, warned = None, 0, False
    try:
        if lines:
            print("STEPS")
        for line in lines + ([f"wait days={ns.days:g}"] if ns.days else []):
            _, op, raw = turn.parse(line)
            if op == "wait":
                if warned and not ns.ok_warnings:
                    raise Stop("a step gave a WARNING, so no time has passed since. "
                               "Fix it, or run the remaining steps with --ok-warnings")
                turn.run(float(raw.get("days", 2)), raw.get("for"))
                print(f"  ok   {line}")
            else:
                warned = turn.step(line) or warned
            done += 1
    except (Stop, ValueError) as e:
        problem = e
    if problem:
        print(f"STOPPED: {problem}")
        rest = lines[done:]
        if rest:
            print("NOT DONE (the first one is where it stopped):")
            for x in rest:
                print(f"  {turn.fill(x)}")
    try:
        after, notices = turn.look()
        report(before, seen, after, notices, turn.ticks)
    except Stop as e:
        print(f"could not read the fort: {e}")
        return 1
    wait_step = any(turn.parse(x)[1] == "wait" for x in lines)
    if ns.days > 0 or wait_step:
        jobs = sum(1 for x in lines if turn.parse(x)[1].startswith(WORK_PREFIXES))
        if jobs <= 1:
            print(f"ADVICE: only {jobs} work step(s) this turn. Batch more independent "
                  "jobs/steps (up to ~5, or 20 once predictions hold) in one call so time "
                  "passes once; add a 'wait days=N for=\"Job\"' step to fill gaps.")
    return 1 if problem else 0


if __name__ == "__main__":
    sys.exit(main())
