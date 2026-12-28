# Dwarf Fortress for agents

Lets a coding agent (or you) play Dwarf Fortress Classic 53.18 through DFHack
53.18-r1. The game runs in a rootless, on-demand Podman container and is driven
mainly through named Lua operations (`bin/dfctl`), with a browser view for
watching or stepping in.

The game and DFHack are **not** included: `bin/df-fetch` downloads them from their
publishers and checks them against `vendor/SHA256SUMS`. They have their own
licenses. The MIT `LICENSE` covers this repository only.

![The agent's goal note on the game screen, above a dining hall, workshops and a row of bedrooms](docs/images/agent-goal.png)

*DeepSeek V4.1 Flash's own goal, shown over the fort it was building.*

## Harness features

What an agent can see and do: `bin/dfctl core.catalog` lists every operation with
its description.

**See the fort via DFHack scripting**

- Vitals, supplies, wealth and a season-by-season history.
- What needs a decision (`fort.attention`): wounded, petitions, squad size and gear,
  unpastured animals, zones left switched off and more.
- Notices and reports, jobs, buildings, units, items, stockpiles and zones.
- The map as text, and why a job, item or building is stuck (`jobs.explain`).
- The camera follows what the agent looks at or changes, for whoever is watching.

**Manage the fort**

- Dig, fell trees and gather plants; place workshops, furniture, constructions,
  bridges, traps and levers; lay out farms, stockpiles, zones and burrows.
- Queue workshop jobs and manager orders, including standing sets of them.
- Draw rooms as a grid of characters: `plan.check` finds faults, `plan.apply` digs
  and builds them, ordering furniture and zoning bedrooms.
- Set labors and work details, appoint nobles, change standing orders.
- Form, equip and train squads, give them move and kill orders, raise a civilian alert.
- Pasture animals and mark them for slaughter.
- Call the broker, haul goods to the depot, trade, and answer petitions.

**Play in turns**

- The skill's `turn.py` takes a whole turn in one call: steps, then time passing,
  then a report of what changed, what is unfinished and what to do next.
- Time runs in bounded pulses and stops on a notice or danger. Turns of over 6 days,
  up to 28, run in the background and only while the fort is stable.
- A `goal ...` line and a summary of the turn are shown on the game screen for
  whoever is watching. To hide the box, turn off `agent-note.note` in DFHack's
  control panel.

Most actions go straight to the game's data, as the matching button would. A few
(opening the trade screen, making an offer, answering a petition) still read the UI.

## Start here: the agent skill

The repository ships a skill, `skills/df-self-improvement/`, that teaches an
agent to play: it batches a whole turn into one call, keeps priorities and fort
notes, and learns from surprises between sessions. After [setup](#setup), link it
into your agent's skill folder, running this from the project root:

```bash
ln -s "$PWD/skills/df-self-improvement" <skills dir>/
```

Then ask the agent to run the DF self-improvement skill.

## Requirements

- Linux on x86_64 (the game and DFHack are x86_64 builds).
- Rootless Podman, Python 3, Bash, curl and git.
- A web browser, to watch or step in.
- About 1.5 GB of disk for the image and downloads, plus room for saves,
  screenshots and logs.
- Internet access for the first build: the game, DFHack, the Debian base image
  and its packages are downloaded.

The game, its display and screen reading all run inside the container (Debian
trixie), so the host needs no graphics libraries.

Environment it is known to run on:

| Host | Podman | Python | Bash |
| --- | --- | --- | --- |
| Fedora Linux 45, x86_64 | 6.2.1 | 3.15.3 | 5.3 |

Other distributions and older versions have not been tried.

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

For a real fort: `bin/df-up`, then either create the world and embark yourself in the
browser view (`bin/df-url`) and save, or let `python3 tests/create_test_fort.py --main`
do it. From then on load it with `bin/df-up && bin/df-open`.
Copy the note templates once: `mkdir -p notes && cp -n docs/templates/* notes/`.

## Browser view

The game screen is served to your browser while a container is running. Start one
(`bin/df-up`, or `bin/df-up --test`), then on the same machine open:

<http://localhost:6080/vnc.html?autoconnect=1&resize=scale>

`bin/df-url` prints this address. There is nothing to install and no password,
and you can click and type in the game as usual. It only listens on
`127.0.0.1`. To watch from another computer, open an SSH tunnel from that
computer, keep it running, and use the same address there:

```bash
ssh -N -L 6080:127.0.0.1:6080 user@game-machine
```

If an agent is playing, your clicks act on the same game, so tell it before you
step in.

## Layout

| Path | Contents |
| --- | --- |
| `bin/` | Host commands |
| `lua/` | The `dfctl` operations, run inside DFHack |
| `container/`, `Containerfile` | Image definition |
| `tests/` | `run_tests.py` (operations), `test_bin.py` (host commands) |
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
| `bin/df-down [--profile main\|test]` | Save and stop |
| `bin/df-save` | Snapshot the save folder into `backups/` |
| `bin/df-status`, `bin/df-logs`, `bin/df-url` | State, logs, browser address |
| `bin/dfctl <op> [key=value…]` | Run one operation; `bin/dfctl catalog` lists them |
| `bin/dflog [op=…] [last=N]` | Search the action log, one line per call |
| `bin/df-screen`, `df-ocr`, `df-wait`, `df-click-label` | Read the screen |
| `bin/df-click`, `df-key`, `df-type` | Raw input, as a last resort |

Arguments can be `key=value` pairs, one JSON object, `--stdin` or `--file`.
Replies are `{ok, op, data}` or `{ok: false, op, error}`, sometimes with
`warnings`. List operations also take `where=`, `fields=` and `count_by=`, and
`jobs.explain` says why a job, item or building is stuck. Operations are grouped as `core`, `world`, `units`, `designate`,
`stockpile`, `zone`, `burrow`, `build`, `jobs`, `workorder`, `workshop`, `items`,
`military`, `nobles`, `petitions`, `plan`, `trade`, `fort`, `ui` and, in the test
profile only, `test`.

## How it works

- Two profiles, one at a time: `main` (`saves/`, container `df`) and `test`
  (`test-saves/`, container `df-test`, cheats allowed). Both use port 6080.
- `bin/dfctl` writes a request into `run/`, `dfhack-run` executes it, and the
  reply comes back as JSON; both files are then deleted. Lua reloads on every
  call. Actions are logged to `logs/`.
- The browser view is bound to `127.0.0.1` with no password; DFHack's RPC port
  is never published.
- The real fort is played fairly: only what a normal player could do, with two
  approved exceptions: draining aquifers, and placing buildings before their
  materials exist (DFHack's `buildingplan`). See `AGENTS.md`.

### How the agent reaches the game

`turn.py` loads `dfctl` once and keeps one `podman exec` session open for the
whole turn. Only request ids and exit statuses go through the pipe; requests and
replies are files in `run/`, which both sides can see.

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

`test_turn.py`, `test_session.py` and `test_notes.py` need no container. The
two container suites, `run_tests.py` and `test_bin.py`, fail if an operation or
command has no test. Run the operation suite on a freshly created world after a
version change: `military.squad_create` can only succeed once per world.

## Known gaps

- Trading and petitions still depend on clicking the screen in places.
- Stockpiles can be edited by category preset only.
- Some of the game's forced-pause popups need the browser view.
- No commands for the outpost liaison's meeting, so the agent cannot ask for goods
  on next year's caravan. On a test copy the meeting stayed pending and its screen
  never opened, so there was nothing to build against. The turn report and
  troubleshooting now say how to keep the leader free for it.
- No command appoints a priest (`zone.assign_role_ui` covers location staff).
- Never tried against a real case: a temple dedicated with `zone.create petition=ID`,
  and the promised temple or guildhall entries in `petitions.list`.
- `world.depot_access` missed a bridge blocking the way (reported in Run 3, not
  yet checked).
- Buildings can be placed without materials, which the game's own menus do not
  allow; the job is then cancelled and the building vanishes. `build.trade_depot`
  and `build.bridge` only warn for now. Next fix: refuse in every build command,
  as `build.furniture` does. Count the materials each building's filters ask for,
  less those already promised to unfinished buildings (leave `plan.apply`, which
  waits for items on purpose). Tests that build must then create materials first.
- Restoring a snapshot is manual: stop, then unpack it over the save folder.
- Last, after the items above: a pass for code quality, simplification and
  readability.
