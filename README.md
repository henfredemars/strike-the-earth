# Dwarf Fortress for agents

Lets a coding agent (or you) play Dwarf Fortress Classic 53.18 through DFHack
53.18-r1. The game runs in a rootless, on-demand Podman container and is driven
mainly through named Lua operations (`bin/dfctl`), with a browser view for
watching or stepping in.

The game and DFHack are **not** included: `bin/df-fetch` downloads them from their
publishers and checks them against `vendor/SHA256SUMS`. They have their own
licenses. The MIT `LICENSE` covers this repository only.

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

Linux, rootless Podman, Python 3, Bash and curl.

## Setup

```bash
git clone https://github.com/henfredemars/strike-the-earth.git dwarf-fortress
cd dwarf-fortress
bin/df-build                      # fetches the archives, builds the image

# make a disposable test world and check everything works
bin/df-up --test
python3 tests/create_test_fort.py
python3 tests/run_tests.py
python3 tests/test_bin.py
```

For a real fort: `bin/df-up`, create the world and embark in the browser view
(`bin/df-url`), save, and from then on load it with `bin/df-up && bin/df-open`.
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
`military`, `nobles`, `fort`, `ui` and, in the test profile only, `test`.

## How it works

- Two profiles, one at a time: `main` (`saves/`, container `df`) and `test`
  (`test-saves/`, container `df-test`, cheats allowed). Both use port 6080.
- `bin/dfctl` writes a request into `run/`, `dfhack-run` executes it, and the
  reply comes back as JSON. Lua reloads on every call. Actions are logged to
  `logs/`.
- The browser view is bound to `127.0.0.1` with no password; DFHack's RPC port
  is never published.
- The real fort is played fairly: only what a normal player could do, with one
  exception for aquifers. See `AGENTS.md`.

## Testing

Both suites fail if an operation or command has no test. Run the operation suite
on a freshly created world after a version change: `military.squad_create` can
only succeed once per world.

## Known gaps

- No squad orders, standing orders or animal slaughter operations yet.
- Stockpiles can be edited by category preset only.
- Native forced-pause popups need the browser view.
- Restoring a snapshot is manual: stop, then unpack it over the save folder.
