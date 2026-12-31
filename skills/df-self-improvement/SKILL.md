---
name: df-self-improvement
description: Play the real Dwarf Fortress game in this project through bin/dfctl and get better at it over time. Use when asked to play, continue, check on, or improve at Dwarf Fortress, or to improve its dfctl tools. Gives a one-call turn loop that batches commands, a priority list, and a short lesson habit.
---

# Dwarf Fortress: play, learn, repeat

Goal: a fort that **grows, stays happy, and survives**, played better each session.
Work in the project root, two folders above the one holding this file. That
folder is often a symlink, so resolve it with `-P`:

```bash
cd -P "<folder containing this SKILL.md>/../.."
```

Paths below are relative to the project root unless they start with `reference/`
or `scripts/`, which are in this skill's folder. The game stays paused except
during a pulse.

## Hard rules

1. **Play fair on the real fort (`main`).** Only do what a normal player could.
   No spawning, teleporting, revealing the map, or editing stats. Only exception,
   in every fort: draining aquifers with `world.aquifer`. Cheats are for the `test` fort only.
   Never run `reveal hell` anywhere.
2. **Let time pass only with `turn.py` (below).** Never loop it from a script of your
   own: read every report yourself.
3. **Unsure? Stay paused.** Pausing is free. Search `docs/` and `notes/`, then the wiki.
4. **Keep playing until the user says stop or hold.** Saving or reporting is not a
   reason to stop. If you need a decision, make a safe, reversible choice, write
   it in `notes/QUESTIONS.md`, and continue. On "hold": check `paused: true`, then
   change nothing.

## After a summary or compaction

A summary keeps the goal and loses the rules. Before the next action: reload this
skill, run `hostname` (each machine has its own fort, and a summary can name the
wrong one), and run `bin/dfctl core.status` to see where the game really is.

## Start of session

1. `bin/df-up && bin/df-open` (loads the latest save, paused).
   If it prints `no saves found`, there is no fort yet. Make one:
   `python3 tests/create_test_fort.py --main` (a few minutes; despite its name,
   `--main` makes the real fort). To choose the site yourself, as you normally
   should, follow `reference/embark.md`. Then start at stage 1 of the curriculum.
   Then `bin/df-fixtures on`, always: while you play, it saves forts that the
   tests need and cannot stage.
2. `mkdir -p notes && cp -n docs/templates/* notes/`, then `head -60 notes/EXPANSION_PLAN.md` for where the fort stands and what is next.
   Notes go stale: if they disagree with the game, trust the game.
3. `bin/dfctl fort.status` for the full picture (long; once per session or season).
4. Open `reference/curriculum.md` and read **only your current stage**.
5. Keep `reference/commands.md` handy: copy commands from it, don't guess them.

## The turn loop: one call per turn

Commands are instant; stopping to think between them is what costs time. So plan a
whole turn, then send it as **one call** to `turn.py`. It does the steps, lets time
pass, and reports what changed and what needs attention.

```bash
T=skills/df-self-improvement/scripts/turn.py
python3 $T --days 2 <<'EOF'
designate.trees count=5
spot = world.find_spot x=X y=Y z=Z radius=20 width=3 height=3
shop = build.workshop type=Craftsdwarfs at=$spot
wait days=2 for=$shop
workshop.add_job building_id=$shop job="make rock crafts" count=5
EOF
```

- A step is any line from `commands.md` without `bin/dfctl`.
- A step `goal house the migrants before winter` is shown on screen to whoever is watching
  and kept until you change it. Send it when your aim changes.
- All `*_ui` commands work as steps too. Commands that take `--file` (such as a new
  `plan.apply`) run with `bin/dfctl` outside `turn.py` first.
- `name = step` saves the result. Then `$name` is its id and `at=$name` its place.
- `wait days=2 for=$shop` waits for what that step in the same call made: a building, or
  a `room = designate.rect ...`. It says so if it was cancelled instead.
- An ordinary call takes at most 6 plain days: `wait days=N` lines (without `for=`) and
  `--days` add up—use `--days 0` when `wait` lines already cover the turn, or total > 6
  switches into a long turn. Waits with `for=` run slower, so only about 5 days of them
  fit; resend what is left.
- **Long turn** (7 to 28 days), for a calm fort: both order sets in place, food and drink
  healthy, nobody wounded, nothing hostile in sight. It runs in the background; call
  `python3 $T --wait` until it prints the report. Don't start anything else meanwhile.
  It stops by itself at any notice or new trouble. Don't write your own turn loop.
- When the report says `CHECKPOINT DUE`, do "Every season" (below) before the next turn.
- `for="Dig"` waits for the whole fort's new Dig jobs, so it won't end beside a bulk dig.

**1. PICK** from the last report (first turn: run it with `--days 0` and no steps).
Take the first line that is true, then add work for the lines below it too:

| # | If you see | Do |
| --- | --- | --- |
| 1 | Attack, death, injury, flooding, someone going berserk | Emergency: see below |
| 2 | A warning or a "cancels" notice | Look it up in `reference/troubleshooting.md` |
| 2b | Wounded, a petition waiting, or the squad small or without gear | Deal with it this turn: `reference/commands.md` (People, Build) |
| 3 | Drink is low | Brew. Needs plants **and** an empty barrel or pot. |
| 4 | Food is low | Plant or `designate.gather`; hens with nest boxes add a steady supply. Don't cook seeds or crops. |
| 5 | More beds needed | Make and place beds |
| 6 | Worst mood is unhappy | Check `fort.vitals` and fix the top need |
| 7 | Dwarves are idle | Queue crafts, digging or hauling |
| 8 | None of the above | Next unfinished items in your curriculum stage |

**2. PREDICT** in one sentence: "When this returns, ___ will be done."

**3. SEND** the turn. If it says `STOPPED`, time has stopped too: deal with the
reason first. Fix and resend the `NOT DONE` lines that still make sense. A `FAIL`
line skips only itself and what depends on it. `WAIT ... still unfinished` is not
an error: read the job lines under it. `COULD DO NEXT` is work for this turn.

`UNFINISHED` lists things started and not completed: finish or remove them.

**4. COMPARE** with your prediction. Wrong: find out why and write a lesson (below).
Routine notices are cleared once reported. Clear others you have dealt with, by id, with
`core.clear_announcements`.

**How big should a turn be?** Start with about 5 steps and `--days 2`. Two correct
predictions in a row: go bigger, up to 20 steps and `--days 6`. A wrong prediction
or a stop: halve it. Unrelated jobs belong in the same turn.

**Emergency.** Any notice that isn't routine stops the clock at once, so you can
react. Stay paused and think. Then use small turns, 1-3 steps with `--days 0.1`,
until it is over. Do the same whenever you raise a bridge or open a cavern.

**Stuck?** If the same fix fails twice, stop repeating it. Use
`reference/troubleshooting.md`, then the wiki, then try something different.

## Let the fort run itself

Work queued inside the game costs you no turns:

- **Standing orders** for drink and barrels, once the manager is ready
  (`commands.md`, "Standing order"). Do this early.
- **Deep queues:** 5-10 jobs per workshop, and several workshops of a kind.
- **One big low-priority dig** (`priority=7`), so miners always have work.
- **Whole areas at once:** designate every room of a plan in one turn, no preview.

Check materials before a deep queue: ten jobs with no wood is ten cancellations.

## Learning: how you get better

**Before anything new** (first bridge, first squad, first trade...), spend a minute:

```bash
grep -n -i -A6 "bridge" docs/*.md notes/*.md   # what we already know
```

If that isn't enough, read the page on `https://dwarffortresswiki.org/`. Then ask:
"How could this kill the fort?" `docs/STRATEGY.md` holds the user's own rules, and
they win over everything except the hard rules above.

**After a surprise**, add this to the top of `notes/LESSONS.md`:

```
## YYYY-MM-DD - short title
- Expected / got:
- Cause:
- Rule: WHEN <situation>, DO <action>, CHECK <what proves it worked>
```

- Log surprises only, not routine progress.
- If the rule will hold in any fort, put its one line in `docs/PLAYBOOK.md` too,
  without names, ids or coordinates. Search first: improve an existing rule rather
  than adding a second one.
- **Made a mistake the playbook already covers?** The rule is too vague. Rewrite it.
- If the user corrects you, record it in `docs/STRATEGY.md` right away.

## Every season, and after each migrant wave

1. Run `fort.history`: is population, mood, food, drink or export sliding?
   Then `units.roster` and `units.suggest_labors`: give newcomers work.
2. Answer: **"What will kill this fort next season?"** Make that your next goal.
3. Save: `bin/dfctl --wait core.save`, check `paused: true`, then `bin/df-save`.
4. Write the checkpoint with the script, never by editing the file. It takes 25
   lines at most, replaces the old one and moves old notes to `notes/*_ARCHIVE.md`:

   ```bash
   python3 skills/df-self-improvement/scripts/notes.py checkpoint <<'EOF_NOTE'
   - Date: ...
   - Vitals: ...
   - What changed: ...
   - Next 3 goals: ...
   EOF_NOTE
   ```
5. **Improve one thing.** What cost the most turns or stops this season? Sharpen or
   merge its rule in `docs/PLAYBOOK.md`, delete rules that proved wrong, or add a
   ready-made turn that worked to `reference/commands.md`.
6. Keep playing. This loop runs by itself; don't wait for approval between seasons.

To end a session: do steps 3 and 4, then `bin/df-down`.

## If the fort fails

Fewer than half of peak population alive means the fort has **failed**. Pause and
write its postmortem in `notes/FORT_POSTMORTEMS.md` (template inside), looking for
early causes as well as the final blow. Put the top 1-3 rules in the playbook. Then
back up the failed fort (`bin/df-save`), stop (`bin/df-down`), and start a new one
(prefer a new site in the same world when possible; if creating a new world, move the
old save out of `saves/` first so `bin/df-open` loads the new fort, then follow
`reference/embark.md` with `python3 tests/create_test_fort.py --main --choose-site`),
and tell the user you did.

Losing is fine; losing the same way twice is not.

## Missing a tool?

Add one line to the Friction Queue in `notes/EXPANSION_PLAN.md` and play on. Only
stop to build tools when play is blocked, or the queue has 3 or more items that
keep costing you time. Then follow `reference/tool-building.md`.

## Reference files (open only when needed)

| File | Open it when |
| --- | --- |
| `reference/commands.md` | You need a command, or want to draw a room or entrance (`plan.check`, `plan.apply`) |
| `reference/troubleshooting.md` | Something isn't happening, or a job was cancelled |
| `reference/embark.md` | A new fort: where to settle |
| `reference/curriculum.md` | You need the next goal (read one stage) |
| `reference/industry.md` | You want to make something (job chains), or to learn animals, glass or archery |
| `reference/tool-building.md` | You are changing `dfctl` itself |
| `docs/DFHACK.md` (in the project) | DFHack internals; search it with grep |
