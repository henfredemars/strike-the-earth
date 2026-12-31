# Choosing where to embark

A one-time job for a new fort. It is done by reading and clicking the screen.

```bash
bin/df-up
python3 tests/create_test_fort.py --main --choose-site   # new world, stops at the embark map
bin/dfctl embark.info                                    # only the panel for the site selected
bin/dfctl ui.text                                        # the whole screen: the map and buttons (large)
bin/df-click-label "Embark"                              # click a button by its text
bin/dfctl ui.click x=COL y=ROW                           # a spot on the map (column, row)
```

1. Click somewhere on the map, then `embark.info`. It names the region and lists climate,
   trees, water, soil, aquifer, metals, flux stone and the neighbours with their distance.
2. Compare several sites. "Find embark location" on the screen can search for you
   (click it again to close its panel before `embark.info`).
3. Click the site, then "Embark", then the map, then "Confirm" if a warning box appears.
   If the first map click only places the 4x4 rectangle, click the map again.
4. `python3 tests/create_test_fort.py --main --finish` arrives and saves, paused.

For buttons, use `df-click-label` rather than searching `ui.text` for them (`--last` picks
the lowest match, e.g. "Embark" or "Confirm"). `bin/df-wait "Play now"` waits for text to appear.

Right click zooms out (`bin/dfctl ui.click x=COL y=ROW button=right`). Without
`--choose-site` the script picks open, farmable ground itself, which suits the test fort.

**Required: goblins among the neighbours.** `embark.info` must list `Goblins` under
`Neighbors:`; if it does not, choose another site. They are always at war with us, and
without them the fort is never besieged and its defences are never tested. So plan
for it: walls or a bridge to shut the way in, and a trained squad before the fort is rich.

**What to prefer** (guidelines; say in `notes/EXPANSION_PLAN.md` what you chose and why):

- A climate that favours survival: not a glacier or desert, trees, soil, flowing water.
- Access to trade: dwarves at least, with a site within a few days' travel.
- Avoid necromancer towers nearby.
- Good to have: metal ore, flux stone. An aquifer is fine (we drain it).

A dangerous site is allowed, but we have no guidance for playing one yet: expect
attacks early.
