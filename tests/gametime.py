"""Waiting for the game to do something, measured on the game's own clock.

A pulse ends at its tick count or at its wall-clock limit, whichever comes first, so
a number of pulses promises no amount of game time: a busy host delivers less."""
import time

YEAR = 403200   # ticks
PULSE = 600


def play(call, done, ticks: int) -> bool:
    """Run the game until done() is true or `ticks` of game time have passed.
    call(op, args) returns the reply's data. Returns done()."""
    def clock() -> int:
        date = call("core.status", {})["date"]
        return date["year"] * YEAR + date["tick"]

    start = last = clock()
    stuck = 0
    while not done():
        left = start + ticks - last
        if left <= 0:
            return False
        call("ui.dismiss_popup", {})
        call("core.pulse", {"ticks": min(PULSE, left), "seconds": 5, "bail_on_notice": False})
        while call("core.pulse_state", {})["active"]:
            time.sleep(0.25)
        now = clock()
        stuck = stuck + 1 if now == last else 0
        if stuck >= 20:
            raise AssertionError("game time is not passing")
        last = now
    return True
