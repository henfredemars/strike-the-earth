# Dwarf Fortress for agents

Lets a coding agent, a program, or you play Dwarf Fortress Classic 53.18 through
DFHack 53.18-r1. The game runs in a rootless, on-demand Podman container and is
driven mainly through named Lua operations (`bin/dfctl`), with an optional web
browser view included.

The game and DFHack are **not** included: `bin/df-fetch` downloads them from
their publishers and checks them against `vendor/SHA256SUMS`. They come under
their own licenses, which you must accept to use them. The MIT `LICENSE` covers
this repository only.

![The agent's goal note on the game screen, above a dining hall, workshops and a row of bedrooms](docs/images/agent-goal.png)

*DeepSeek V4.1 Flash's own goal, shown over the fort it was building.*

![The full game screen mid-turn: Gemini 4 Helium's goal note over a seven-dwarf outpost with a walled entrance tunnel, workshops and stockpiles](docs/images/agent-goal-screen.png)

*The full game screen mid-turn: Gemini 4 Helium's goal note and current steps
over the seven-dwarf outpost it was building.*

## Harness features

`bin/dfctl core.catalog` lists every operation with its description.

**See the fort via DFHack scripting**

- Vitals, supplies, wealth and a season-by-season history.
- Decisions (`fort.attention`): wounded, petitions, squad size and gear,
  unpastured animals, zones left switched off, unburied dead, unsolved crimes,
  stranded citizens, hospitals short of a doctor or supplies, and more.
- Notices and reports, jobs, buildings, units, items, stockpiles and zones.
- Text map rendering (with water depth) and supply-chain tracing (`jobs.explain`).
- By default, the camera automatically follows what the agent views or changes.
- Agent activity and goal visibility integrated directly into the UI.

**Manage the fort**

- Animals (pasture, slaughter, geld, war and hunting training, adoption), glass
  making, and archery (ranges, squad ammunition, fortifications).
- Dig, fell trees and gather plants; place workshops, furniture, constructions,
  bridges, traps and levers; lay out farms, stockpiles, zones and burrows.
- Build wells and screw pumps, and take down built walls, floors and stairs.
- Queue workshop jobs and manager orders, including standing orders.
- Draw rooms as a grid of characters: `plan.check` finds faults, and
  `plan.apply` digs and builds them, ordering furniture and zoning bedrooms.
- Set labors and work details, dedicate a dwarf to theirs, and appoint positions,
  including location posts such as a hospital's doctor.
- Form, equip and train squads, give them move and kill orders, and raise a
  civilian alert.
- Call the broker, haul goods to the depot, trade, and answer petitions.
- Meet the outpost liaison, send trade requests and make the fort a barony.
- Work crime cases: interrogate, read the reports and convict.
- Lay ghosts to rest with engraved memorial slabs.

**Develop while you play**

- A real fort and a disposable test fort run at the same time, each with its own
  saves, settings, logs and browser view, so new commands can be built and tested
  during a long game.
- Situations that cannot be staged are saved from real play as test fixtures.

**Adapted to LLMs**

- The skill's `turn.py` runs a whole turn in one call, making the game practical
  for text-based AI agents.
- Time runs in bounded pulses and stops on a notice or danger. Turns of over 6
  days, up to 28, run in the background and only while the fort is stable. A
  job cancellation stops time once; for two weeks its repeats are only listed.
- Digging, removals and room plans near deep water or any magma are refused
  unless confirmed, and on damp or warm stone `turn.py` clears the nearby dig
  marks.
- A `goal ...` line and a summary of the turn are shown on the game screen for
  whoever is watching. To hide the box, turn off `agent-note.note` in DFHack's
  control panel.

Most actions modify the game's data structures directly through DFHack, just as
the matching UI would. A few operations still drive the UI, because the game
does more on a click than can safely be reproduced: trading, petition answers,
liaison meetings, convictions, appointing performers, recognizing a high priest,
and reading a dwarf's room requirements.

## Start here: the agent skill

The repository ships a skill, `skills/df-self-improvement/`, that teaches an
agent to play: it batches a whole turn into one call, keeps priorities and fort
notes, and learns from surprises between sessions. It aims for economic
productivity first and a fort that looks good second. After [setup](#setup), link
it into your agent's skill folder from the project root:

```bash
ln -s "$PWD/skills/df-self-improvement" <skills dir>/
```

Then ask the agent to run the DF self-improvement skill.

## Requirements

- Linux on x86_64 (the game and DFHack are x86_64 builds).
- Rootless Podman, Python 3, Bash, curl and git.
- A web browser (recommended) to watch or interact.
- About 1 GB of disk for the image and downloads, plus room for saves and logs:
  a late-game fort's saves take about 100 MB. Snapshots in `backups/` add up, at
  about 90 MB each late in a game (a few days of play can reach 3 GB), so delete
  old ones now and then.

The game, its display and screen reading all run inside the container (Debian
trixie).

Known working environment:

| Host | Podman | Python | Bash |
| --- | --- | --- | --- |
| Fedora Linux 45, x86_64 | 6.2.1 | 3.15.3 | 5.3 |

## Setup

```bash
git clone https://github.com/henfredemars/strike-the-earth.git dwarf-fortress
cd dwarf-fortress
bin/df-build                      # fetches the archives, builds the image

# make a disposable test world and check everything works
bin/df-up --test
python3 tests/create_test_fort.py
python3 tests/run_tests.py
python3 tests/test_turn.py        # needs no container
bin/df-down --profile test
python3 tests/test_bin.py         # starts and stops the test container itself
```

The slower runners print every command as it happens and each failure's
traceback, and keep the whole replies in `logs/tests/`; `-q` prints only the
results and failures.

For a real fort, run `bin/df-up`, then either create the world and embark
yourself in the browser view (`bin/df-url`) and save, or let
`python3 tests/create_test_fort.py --main` do it for you. From then on, load it
with `bin/df-up && bin/df-open`. Copy the note templates once with
`mkdir -p notes && cp -n docs/templates/* notes/`. Run `bin/df-fixtures on` to
collect [test fixtures](#test-fixtures) as you play.

### Starting a new fort

Move the old fort's saves and notes aside first. Otherwise the new world is made
beside the old one, and the old checkpoint is read as the new fort's.

```bash
bin/df-down
bin/df-save                       # snapshot the old fort
old=backups/old-fort-$(date +%Y%m%d-%H%M%S)
mkdir -p "$old" && mv saves notes "$old"/
bin/df-up
python3 tests/create_test_fort.py --main
mkdir -p notes && cp docs/templates/* notes/
```

Copy back any lessons or playtest findings that still apply.

## Browser view

The game screen is served to your browser while a container is running. Start
one (`bin/df-up`, or `bin/df-up --test`), then on the same machine open the real
fort at <http://localhost:6080/vnc.html?autoconnect=1&resize=scale>, or the test
fort at the same address with port `6090`.

`bin/df-url` (`bin/df-url --test`) prints the address. There is nothing to install and no password,
and you can click and type in the game as usual. It only listens on
`127.0.0.1`. To watch from another computer, open an SSH tunnel from that
computer, keep it running, and use the same address there (`6090` for the test
fort):

```bash
ssh -N -L 6080:127.0.0.1:6080 user@game-machine
```

If an agent is playing, your clicks act on the same game, so ask the agent to
step aside before making changes. 

## Directory layout

| Path | Contents |
| --- | --- |
| `bin/` | Host commands |
| `lua/` | The `dfctl` operations, run inside DFHack |
| `container/`, `Containerfile` | Image definition |
| `tests/` | `run_tests.py` (operations), `test_bin.py` (host commands), `test_fixtures.py` (saved forts), `bench/score.py` (score a finished fort) and others |
| `skills/df-self-improvement/` | Agent skill: the turn loop, commands, troubleshooting |
| `docs/` | Strategy, game rules, DFHack internals, note templates |
| `notes/` | Your own fort's notes (not committed) |

## Commands

| Command | Purpose |
| --- | --- |
| `bin/df-fetch` | Download and verify the game and DFHack |
| `bin/df-build` | Build the image |
| `bin/df-up [--test]` | Start the container |
| `bin/df-open [--test]` | Load the latest save, paused |
| `bin/df-down [--test]` | Save and stop |
| `bin/df-save [--test]` | Snapshot the save folder into `backups/` |
| `bin/df-restore [--test] SNAPSHOT` | Restore a snapshot (while stopped); replaced saves are kept |
| `bin/df-fixtures [on\|off]` | Collect saved forts for tests while playing (off by default); list them |
| `bin/df-status`, `bin/df-logs`, `bin/df-url` | State, logs, browser address |
| `bin/dfctl <op> [key=value…]` | Run one operation; `bin/dfctl catalog` lists them |
| `bin/dflog [op=…] [last=N]` | Search the action log, one line per call |
| `bin/df-screen`, `df-ocr`, `df-wait`, `df-click-label` | Read the screen |
| `bin/df-click`, `df-key`, `df-type` | Raw input, as a last resort |

### `dfctl` operations

Arguments can be `key=value` pairs, a JSON object, `--stdin` or `--file`.
Replies are `{ok, op, data}` or `{ok: false, op, error}`, sometimes with
`warnings`. List operations also take `where=`, `fields=` and `count_by=`, and
`bin/dfctl core.catalog` lists every operation with its description.

| Group | Purpose |
| --- | --- |
| `core` | Catalog, pause/pulse/save, announcements, standing orders |
| `fort` | Vitals, attention (pending decisions), status, season-by-season history |
| `world` | Text map, tile inspection, scans, pathing, aquifer draining, depot access |
| `units` | Dwarves, skills/roster, labors and work details, animals and slaughter |
| `designate` | Dig rectangles, remove constructions, fell trees, gather plants, designation progress |
| `plan` | Check, apply, list and drop character-grid room plans |
| `build` | Workshops, furniture, constructions, farms, bridges, traps, levers, doors, wells, screw pumps |
| `stockpile` | Create, list, remove, presets, containers, links, contents |
| `zone` | Activity zones, bedrooms, pastures, locations/temples and their posts, priests |
| `burrow` | Create burrows, assign units, raise civilian alerts |
| `jobs` | List, inspect, cancel or suspend jobs, explain stuck jobs (`jobs.explain`) |
| `workorder` | Manager work orders and preset order sets |
| `workshop` | Workshop job queues and preflight checks |
| `kitchen` | Cooking and brewing permissions |
| `items` | Stock counts, item lists and details, item flags |
| `military` | Squads, barracks, uniforms and equipment, station and kill orders |
| `nobles` | Noble positions, mandates/demands, room requirements |
| `trade` | Caravan status, haul goods to the depot, call broker, trade screen |
| `diplomacy` | Liaison meetings, trade requests, barony |
| `petitions` | List and answer petitions |
| `justice` | Crime cases, interrogations and their reports, convictions |
| `memorial` | Unburied dead and engraved memorial slabs |
| `embark` | Read the panel for a site on the embark map |
| `ui` | Screen text, dismiss popups, click/key fallback, agent goal note |
| `test` | Fixture and cheat ops (test profile only) |

## How it works

- Two profiles, which can run at the same time:

  | | `main` (the real fort) | `test` (disposable, cheats allowed) |
  | --- | --- | --- |
  | Container | `df` | `df-test` |
  | Saves | `saves/` | `test-saves/` |
  | Settings, run files, logs | `config/`, `run/`, `logs/` | the same under `test-state/` |
  | Browser port | 6080 | 6090 |

  Commands mean the real fort unless told otherwise: `--test` as the first word of
  a `df-*` wrapper, `--profile test` for `dfctl` and `turn.py`, or
  `DF_PROFILE=test`. Both games run the same `lua/` and `bin/`.
- `bin/dfctl` writes a request into `run/`, `dfhack-run` executes it, and the
  reply comes back as JSON; both files are then deleted. Lua is loaded once, so
  restart the game after changing it or pulling changes. Actions are logged to
  `logs/`.
- The browser view is bound to `127.0.0.1` with no password; DFHack's RPC port
  is never published.
- The real fort is played fairly (only what a normal player could do), with two
  approved exceptions: draining aquifers, and placing buildings before their
  materials exist (DFHack's `buildingplan`). See `AGENTS.md`.

### Container communication

`turn.py` loads `dfctl` once and keeps one `podman exec` session open for the
whole turn. Only request IDs and exit statuses go through the pipe; requests
and replies are files in `run/`, which both sides can see.

```
 agent
   │  steps for one turn
   ▼
        HOST                                   CONTAINER "df"
┌──────────────────────┐                  ┌─────────────────────────────┐
│ turn.py              │                  │ sh loop (started once)      │
│  └─ dfctl (imported) │                  │                             │
│                      │  1. write        │                             │
│                      ├────────► run/req-ID.json ───────┐              │
│                      │  2. "ID limit"   │              ▼              │
│                      ├───────── pipe ──►│ read ─► dfhack-run dfctl ID │
│                      │                  │              │       ▲      │
│                      │                  │              ▼       │      │
│                      │                  │        Lua in Dwarf Fortress│
│                      │                  │              │              │
│                      │  4. read, delete │              │              │
│                      │◄──────── run/res-ID.json ◄──────┘              │
│                      │  3. "ID status"  │                             │
│                      │◄──────── pipe ───┤ echo                        │
└──────────────────────┘                  └─────────────────────────────┘
```

A single `bin/dfctl` command takes the same path, with a session of its own. A
request that gets no answer is never sent again, since it may already have run.

## Testing

`test_turn.py`, `test_session.py` and `test_notes.py` need no container. The two
container suites, `run_tests.py` and `test_bin.py`, fail if an operation or
command has no test (apart from a few listed exceptions). Run the operation
suite on a freshly created world after a version change:
`military.squad_create` can only succeed once per world.

## Test fixtures

Some situations cannot be staged in the test world: a liaison's meeting, a
request for a land holder, a real guild petition, an unburied body, a crime.
With `bin/df-fixtures on`, playing saves it to `test-fixture-saves/` when it
happens (up to three of a kind), and `python3 tests/test_fixtures.py` tries the
harness on those that exist. The saves stay out of git; a missing one is
reported as skipped.

The first test fort `tests/create_test_fort.py` embarks is kept there too, as
`test-start.tar.gz`. To reset a used test world, stop the game and run
`bin/df-restore --test test-fixture-saves/test-start.tar.gz`. Running
`create_test_fort.py` again loads it instead of generating a world (`--new` to
make another).

## Known gaps

- Trading, petitions, meetings and convictions still depend on clicking the
  screen in places.
- Making the fort a barony works and is tested on a saved meeting
  (`tests/test_fixtures.py land-holder`). The later elevations, to county and duchy,
  have not been seen.
- The automated tests cannot reach the ten worshippers and temple values
  required to recognize a priest or high priest; both were verified by hand on
  the test fort with cheats.
- Guildhall promises have been fulfilled in play: two real guild petitions were
  satisfied once their halls were worth over 2,000 (platinum statues did most of
  it). A faked guild's hall worth 2,259 still showed "No established guild", so
  the test fort cannot stage this; the `guildhall-asked` and
  `guildhall-uncounted` test fixtures remain for checking it. Temple promises
  work too: recognizing the priesthood (`zone.assign_priest`) fulfills them,
  verified by hand on a copy of a real fort.
- Wanted, not supported yet: weapon traps (`build.trap` refuses them), setting
  what triggers a pressure plate, minecart tracks and siege engines. Levers,
  bridges, stone-fall and cage traps are supported.
- Screw pumps are worked by hand only: powering them with water wheels or
  windmills is not supported, and they should not yet be used on magma, since
  `build.screw_pump` does not pick magma-safe parts.
- Also wanted:
  - `fort.secure`: with the chosen bridges raised, can anything walk from
    outside to the stairs (show the way in), and is each lever safe and quick to
    reach. Nothing checks this now: a real fort's second bridge can be walked
    around through the depot hall.
  - `build.pull_lever` raising a bridge: name who would be shut out or is on or
    beside it and ask for `confirm=true`; say who will pull and how far they walk.
  - `fort.attention`: visible thieving creatures, which take goods left outside.
  - For all three: report only what the player can see. No ambushing or hidden
    units, nothing on unrevealed tiles, and no answer that hints at them.
- `units.set_dedicated` locks a dwarf to their work details. Crafts that are in no
  default work detail (smithing, brewing and so on) cannot be dedicated to yet:
  that needs commands to make custom work details.
- Nothing warns when a crop set on a plot is out of seed: a fort with 187 plot
  tiles had one plump helmet spawn left and its food fell behind.
- The turn report names unburied dead but does not warn that there is no tomb
  after the first year.
- Theft: a stolen item cannot be recovered through any command. The skill's
  troubleshooting notes cover prevention and response.
