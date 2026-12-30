# Choosing where to embark

A one-time job for a new fort. It is done by reading and clicking the screen.

```bash
bin/df-up
python3 tests/create_test_fort.py --main --choose-site   # new world, stops at the embark map
bin/dfctl ui.text                                        # the map, and the panel for the site shown
bin/dfctl ui.click x=COL y=ROW                           # column and row in that text
```

1. Click somewhere on the map. The panel names the region and lists climate, trees,
   water, soil, aquifer, metals, flux stone and the neighbours with their distance.
2. Compare several sites. "Find embark location" on the screen can search for you.
3. Click the site, then "Embark", then the map, then "Confirm" if a warning box appears.
   If the first map click only places the 4x4 rectangle, click the map again.
4. `python3 tests/create_test_fort.py --main --finish` arrives and saves, paused.

Right click zooms out (`bin/dfctl ui.click x=COL y=ROW button=right`). Without
`--choose-site` the script takes whatever is highlighted.

**What to prefer** (guidelines; say in `notes/EXPANSION_PLAN.md` what you chose and why):

- A climate that favours survival: not a glacier or desert, trees, soil, flowing water.
- Access to trade: dwarves at least, with a site within a few days' travel.
- No neighbour at war with us nearby. Goblins always are, so the farther the better;
  the same for necromancer towers.
- Good to have: metal ore, flux stone. An aquifer is fine (we drain it).

A dangerous site is allowed, but we have no guidance for playing one yet: expect
attacks early.
