# Dwarf Fortress project rules

## Runtime

- Container `df` runs rootless Podman under `ai`, on demand only.
- Start: `bin/df-up [--test]`. Load the latest save: `bin/df-open [--test]`.
  Stop: `bin/df-down` (saves if a fort is loaded, waits for autosave, stops).
- Browser view: `bin/df-url` (noVNC on `127.0.0.1:6080`, local-only, no
  password). Never publish DFHack RPC (port 5000).
- Primary interface: `bin/dfctl` (JSON operations via DFHack Lua).
- Fallback: `bin/df-screen`, `bin/df-ocr`, `bin/df-key`, `bin/df-type`,
  `bin/df-click`; noVNC for the user to watch or intervene.
- Files: `lua/` (DFHack scripts), `config/`, `saves/` (real fortress),
  `test-saves/` (disposable test worlds), `run/` (screenshots, requests,
  responses), `logs/`, `vendor/` (pinned downloads + checksums). DF 53 saves
  under XDG data (`$HOME/.local/share/Bay 12 Games/Dwarf Fortress/save`); the
  profile save dir is mounted there, not at `/opt/df/save`.
- Control: `bin/dfctl <op> [json|key=value...]`; `bin/dfctl core.catalog` lists
  operations. Primary interface is Lua; `ui.click`/`ui.press` are fallbacks
  that drive DF viewscreens through `gui.simulateInput`. Native forced-pause
  popups (e.g. after `reveal hell`) are not reachable this way; use noVNC or
  avoid triggering them.

## Cheating boundary

These rules apply only to the agent actively playing the game. An agent doing
other work, such as answering the player's questions, reviewing a run or building
tools, is not bound by them.

**Player-equivalence for the real fortress.** Do not intentionally use DFHack
to give yourself access or abilities a normal player would not have.

Allowed without asking:

- Lua operations that perform actions a player can perform through the normal
  interface (designations, stockpiles, zones, buildings, labors, work orders,
  squads, etc.), including batched while paused.
- Reading state that the normal interface or announcements expose to the
  player.
- Pausing/unpausing and bounded pulses.

Not allowed in the real fortress without talking to the user first:

- Creating or deleting items from nothing, or spawning units.
- Teleporting or moving units to places they could not reach normally.
- Revealing hidden map tiles, ores, ambushers, or other undiscovered info.
- Editing skills, attributes, moods, health, professions, preferences.
- Instantly completing jobs/constructions, or bypassing materials, labor,
  equipment, or access requirements.
- Changing time, weather, or events.
- Using DFHack cheat or state-altering convenience tools just because present.

Gray areas (reading non-UI internal state, or shortcutting a UI-only flow) must
be raised before use. If approved, record the exception here with its scope.

**Approved exception, every fort:** draining aquifers with `world.aquifer`.
Managing them by hand is likely too hard for an agent. This covers aquifers only.

**Approved, every fort:** DFHack's `buildingplan`, to place furniture and buildings
before their materials exist. Dwarves must still make, haul and build with real items.

**Approved, every fort:** reading some numbers the screens may not show: each location's
value (`zone.locations`), the estimated days left on a mandate (`nobles.demands`), and
the value of a dwarf's rooms with the value required of them (`nobles.rooms_ui`).
This covers reading those only.

**Test/development/debug exception.** Disposable worlds under `test-saves/`
may use any DFHack cheats freely for fixtures and tests (spawning items,
teleporting, revealing, state edits). Never copy test saves or fixtures into
the real fortress. Test cheats must stay confined to test scripts/saves and be
clearly labeled. Do **not** run `reveal hell` even in test saves: it opens the
underworld and stacks native forced-pause popups; `test.command` no longer
allows reveal/unreveal. `test.*` operations are rejected unless the container
has `DF_TEST_MODE=1` (only `df-test`).

Implementation: `dfctl` exposes named operations only (no raw Lua/memory write
escape hatch); each operation is tagged `player_equivalent`; unapproved
operations stay out of the real-fortress catalog. Cheat tools are not wrapped.

## Building tools

This applies to anyone adding or changing an operation or command.

- **Reach the game through code; the UI is a fallback.** Read state from the game's
  structures and act on them with Lua. Drive the screen only when doing it in code
  isn't feasible: typically when the game does more on a click than we can safely
  reproduce. Say so in a comment at that spot. Writing state directly must have the
  same effect as the player's action, checked against what the click changes, and
  must reveal and grant nothing a player lacks.

## Play rules

These too apply only to the agent actively playing the game.

- **Pause is sacred.** Inspect state before and after every action; verify
  pause state rather than assuming it.
- **Bounded turns only:** let time pass through `skills/df-self-improvement/scripts/turn.py`, up to 6 days per call, or up to 28 as a background turn that `turn.py`
  allows only while the fort is stable. It stops at once on any non-routine
  notice; read its report and decide before the next turn. In danger (enemies,
  moving bridges, opening caverns, flooding) use `--days 0.1` turns. Never a
  blind autoplay loop; never leave the game running away from the keyboard.
- **Every click is a missing Lua operation.** Build the operation instead of
  relying on repeated screen scraping/xdotool. UI fallback is for gaps.
- **Observe through code first:** use `dfctl` status/overview/units/jobs, not
  screenshots, unless Lua cannot see it.
- **Designate whole plans.** Mark out a full planned area in one turn; no preview
  or approval needed. Check the result in the turn's report and fix what is off.
  Dig what the plan needs, not the map at random.
- **Verify buildings and work orders actually become jobs.** A queued order or
  unbuilt workshop is not a working economy; check jobs, materials, and labors.
- Build the core economy deliberately: manager, crops, brewing, stockpiles,
  workshops.
- Batch setup while paused is encouraged; time still advances in bounded turns.

## Operations and logs

- Never assume how long something takes: a container cannot know the host's load.
  Check for the state you need, wait a little and check again, for a number of
  tries that covers any realistic timing; only then treat it as broken. A fixed
  sleep followed by "it must be done" is a bug. For example, the host may even
  sleep during a run, so don't make assumptions based on load or wall clock time.
- Never assume the screen resolution or grid size. Read the current size, or find
  things by their labels (`bin/df-click-label`); don't hard-code pixel or tile
  positions on the screen.
- Keep `lua/` scripts and `bin/` wrappers in the project; do not hand-edit the
  installed game inside the image for fixes that belong in scripts/config.
- Test worlds are `test-saves/`; create/use them via test scripts only. The test
  game can run beside the real one (`--test` or `--profile test`; without it every
  command means the real fort). Both share `bin/` and `lua/`, so an unfinished edit
  can reach a real game in progress: host scripts at once, Lua when it is loaded.
  Run the suite with `bin/df-up --test && bin/df-open --test && python3
  tests/run_tests.py` (dfctl operations) and `python3 tests/test_bin.py`
  (`bin/` commands; starts and stops `df-test` itself). Both fail when an
  operation or command has no test, so add one with each new command. Save the test game via `bin/dfctl core.save` or
  `bin/df-down` before stopping.
- Log requests, responses, and significant actions under `logs/` (large replies
  are summarized). Search the action log with `bin/dflog`, not by reading it.
- Before risky changes or stopping, save via `core.save`/`bin/df-down` or
  snapshot the save directory with `bin/df-save`.
- A situation the test world cannot stage gets an entry in `bin/df-fixtures` and
  a check in `tests/test_fixtures.py`. Turn collecting on for real play
  (`bin/df-fixtures on`).

## Repository

- Never commit saves, backups, logs, `run/`, `config/`, or the game and DFHack
  (the `vendor/` archives). `.gitignore` covers them; don't force-add.
- Everything committed applies to any fort. Names, ids, coordinates, dates and
  the state of a particular fort go in `notes/` (ignored; copy
  `docs/templates/` there to start).
- `docs/STRATEGY.md` is the player's guidance, `docs/PLAYBOOK.md` verified game
  rules, `docs/DFHACK.md` internals.
- `skills/df-self-improvement/` is the source of truth for the play skill. Edit
  it here; other locations only link to it.
- Don't push without asking.
