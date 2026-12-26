# Curriculum: what to work on next

Find the first stage with an unticked box. Work down that list. Glance at the next
stage's "Killers" so they don't surprise you. Read the wiki pages for your stage
the first time you reach it, and add what you learn to `docs/PLAYBOOK.md`.

## Stage 0: Choose a site (new forts only)

- [ ] Same world as the last fort, unless there is a good reason
- [ ] Not a glacier, desert or evil biome
- [ ] Has trees, soil, and running or underground water
- [ ] Metal ore, ideally flux stone; note any aquifer (we may drain it)

**Killers:** a frozen or barren site starves you months later.
**Wiki:** Embark, Biome, Aquifer

## Stage 1: First two seasons

- [ ] Wagon taken apart (`build.remove`) for wood
- [ ] Underground room with an `all` stockpile, away from the entrance
- [ ] 8 beds in a dormitory, with space to add more
- [ ] Indoor farm with a crop **set and confirmed**; 3x3 to start, then 3x12 or more
- [ ] Still, spare barrels, and drinks rising
- [ ] Dining hall in `chair table table chair` rows
- [ ] Manager with an office; `nobles.manager_status` says `ready: true`
- [ ] Rock crafts being made for trade

**Killers:** farm with no crop, no empty barrels, everything left on the surface.
**Wiki:** Quickstart guide, Farming, Brewing, Work orders, Stockpile

## Stage 2: Entrance, migrants, first caravan

- [ ] Entrance 3 tiles wide, **ramps not stairs** (wagons can't use stairs)
- [ ] Two drawbridges about 20 tiles apart, linked to clearly named levers, tested
- [ ] Order from outside in: bridge, hall, bridge, barracks, depot, 3x3 stairs
- [ ] Civilian-alert burrow covers all safe rooms, with **nobody assigned** to it
- [ ] Beds, food and drink for **double** your population before migrants arrive
- [ ] Trade depot; `world.depot_access` says `wagons: true`; broker assigned
- [ ] First trade done: sell crafts; buy food, metal bars, logs, cloth
- [ ] Two miners, two or more Craftsdwarfs workshops, spare picks

**Killers:** migrants arriving to no beds; bridges crushing dwarves.
**Wiki:** Trade, Bridge, Lever, Burrow, Immigration

## Stage 3: Happy and stable (year 2)

- [ ] Coffins placed in a Tomb zone **before** anyone dies
- [ ] Temple and tavern in use; one general temple with no set god
- [ ] Private 1x3 bedrooms (bed and door) being added steadily
- [ ] Hospital: beds, table, traction bench, thread, cloth, soap, clean water, chief
      medical dwarf
- [ ] One of each core workshop, plus some cloth, leather, gems, bone, bars and wood,
      ready for strange moods
- [ ] Nobles' room demands met
- [ ] Median happiness is rising, and nobody is close to breaking

**Killers:** unburied dead become ghosts; a failed mood; ignoring the unhappiest dwarf.
**Wiki:** Stress, Need, Strange mood, Health care, Ghost, Noble

## Stage 4: Metal, clothes, soldiers (years 2-3)

- [ ] New clothes: pig tails -> Farmers -> Loom -> Clothiers. Old ones wear out now.
- [ ] Smelter and forge running, with charcoal or coal
- [ ] Armor, shields and weapons made at home; extra picks
- [ ] A small full-time squad training constantly. Soldiers do no civilian work, and
      never choose their own weapons.
- [ ] Caverns explored only behind something you can seal

**Killers:** rotten clothes ruining everyone's mood; an unsealed cavern.
**Wiki:** Clothing, Metal industry, Military quickstart, Caverns

## Stage 5: Large fort (year 3+, 50+ dwarves)

- [ ] Survived a siege behind the bridges, then cleaned up and buried the dead
- [ ] Anyone bitten by a werebeast is isolated before the next full moon
- [ ] Watching for vampires (drained bodies, dwarves who never eat or drink)
- [ ] Game speed kept up: fewer animals, tidy stockpiles

**Killers:** slow decline nobody noticed. Do the seasonal check every time.
**Wiki:** Siege, Werebeast, Vampire, Justice, Maximizing framerate

## Practice on the test fort first

For something dangerous and new (bridges, squads, caverns), spend a few minutes on the
throwaway fort. Only one fort runs at a time, so save and stop `main` first:

```bash
bin/df-down --profile main && bin/df-up --test && bin/df-open --test
# ...try it, using: bin/dfctl --profile test ...
bin/df-down --profile test && bin/df-up && bin/df-open
```

Write what you learned in `docs/PLAYBOOK.md`. Never copy test saves to `saves/`.
