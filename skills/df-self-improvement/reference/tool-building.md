# Building dfctl tools

Do this in batches, not one tweak at a time. Aim for about 80% playing, 20% tools.

## Is it worth building?

Yes, if play is:

1. **Blind**: you can't see something you need to decide, or
2. **Blocked**: a normal player could do it and `dfctl` can't, or
3. **Repetitive**: you've done the same chain of commands 3 or more times.

Do one blocker, or 2-5 queue items, per session. Nothing for stages you haven't
reached. Best value first:

1. One call that replaces several (batches, combined status, safe routines)
2. Missing player controls
3. Missing warnings

If you aren't confident in Lua, leave it in the Friction Queue and keep playing.

## Steps

1. **Start the test fort** beside the real one, which can stay up:
   `bin/df-up --test && bin/df-open --test`. Name it in every command
   (`bin/dfctl --profile test ...`). Both games use this checkout's `bin/` and
   `lua/`, so do not play the real fort on half-finished code.
2. **Look up the real DFHack names.** Don't guess fields. Inside the container:
   `podman exec df-test ls /opt/df/hack` (`docs/`, `lua/`, `scripts/`).
   Also grep `docs/DFHACK.md`.
3. **Write the test first** in `tests/run_tests.py`. It should fail. A new `bin/`
   command gets one in `tests/test_bin.py`.
4. **Write the operation** in `lua/dfctl/ops/<family>.lua`, with an entry in
   `M._meta`. Lua is loaded once: after every edit, restart the test game
   (`bin/df-down --profile test && bin/df-up --test && bin/df-open --test`).
   While working, `python3 tests/run_tests.py <part of a group name>` runs just that group.
5. **Run the affected tests:** `python3 tests/run_tests.py <group>` for changed ops
   (the full suite is slow; run it only for broad changes), `python3 tests/test_bin.py`
   for `bin/` changes, and `python3 tests/test_turn.py` / `python3 tests/test_notes.py`
   for skill script changes (no container needed). Fix the cause of any failure.
   Never weaken a test to make it pass.
6. **Finish:** `bin/df-down --test`. Restart the real game so it loads the new
   Lua (`bin/df-down && bin/df-up && bin/df-open`), and try the new operation
   there, as a player would.
7. **Record it:** remove the queue item, add the command to `reference/commands.md`,
   note which calls it replaces. Commit only if the user asked you to.

## Every operation must

- Do only what a player could do. Cheats stay in `test.*`, on the test fort.
- **Fail loudly.** Bad input gives an error that lists the valid choices. Never fall
  back to a default silently. Use `util.bool_arg`, `util.integer`, `util.number`,
  `util.require_tile` and `util.require_rect`.
- Need an explicit target for anything destructive. An empty list is an error.
- Return what changed (before and after), and warn if it probably won't work.
- Say plainly what couldn't be tested.

`scripts/turn.py` in this skill only calls `dfctl`, so new operations work in it
straight away. Its `ROUTINE` list holds the notices that do **not** stop the clock.
Add to it only when a notice has proved harmless; never add a danger.

Clean up test buildings, and leave no `lua/zz*.lua` probe files behind.
