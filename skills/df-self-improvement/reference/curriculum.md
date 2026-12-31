# Curriculum: what to work on next

Advice here follows the wiki's Quickstart guide, limited to what `dfctl` can do.

Find the first stage with an unticked box. Work down that list. Glance at the next
stage's "Killers" so they don't surprise you. Read the wiki pages for your stage
the first time you reach it, and add what you learn to `docs/PLAYBOOK.md`.

## Stage 0: Choose a site (new forts only)

How to look around and choose: `embark.md`. Apart from the goblins, these are
preferences: choose otherwise if you have a reason, and write it down.

- [ ] Same world as the last fort, unless there is a good reason
- [ ] A climate that favours survival; access to trade (dwarves at least)
- [ ] **Required:** `Goblins` among the neighbours (`embark.info`), so defences get
      tested; choose another site without them. Expect attacks: walls or a bridge,
      and soldiers in training early
- [ ] No necromancer towers nearby
- [ ] Not a glacier, desert or evil biome
- [ ] Has trees, soil, and running or underground water
- [ ] Metal ore, ideally flux stone; note any aquifer (we may drain it)

**Killers:** a frozen or barren site starves you months later.
**Wiki:** Embark, Biome, Aquifer

## Stage 1: First two seasons

New fort? Start with the three tested turns in `commands.md` ("A new fort"), then
tick off what is left. The top layers are often soil: farm there, and then go
deeper for the stone that crafts and dining furniture need (`commands.md`, "Go deeper
for stone").

- [ ] Entrance planned **before the first dig** and dug first, with the stairwell at
      its inner end (`commands.md`, "A new fort"). Very hostile site only: a temporary
      stair down first, the real entrance straight after
- [ ] Trade depot inside the entrance
- [ ] Animals from the embark seen to: grazers pastured on grass (`units.animals`,
      `industry.md`, "Animals")
- [ ] Hens or other egg layers, if the fort has them, given nest boxes; if not, buy
      some from a caravan (`industry.md`, "Egg layers")
- [ ] Animals that don't graze moved into an enclosed room indoors (a pasture is no
      fence)
- [ ] A pair of dogs or other meat animals penned together to breed (`industry.md`,
      "Breeding for meat")
- [ ] Decide what the outdoor pasture is for when an invader comes. A pasture keeps animals
      in but keeps nothing out. Either put it inside the raised bridge line, walled, with
      its own way in from the fort, so the animals are safe and can still be tended; or,
      while other priorities are more pressing, accept that they will die if attacked
- [ ] Wagon taken apart (`build.remove`) for wood
- [ ] Hunters and Fisherdwarves set to `NobodyDoesThis`; two miners
- [ ] Specialise: give each key craft (mining, masonry, carpentry, brewing, farming,
      stonecraft) to one or two dwarves who have the skill or a liking for it
      (`units.roster skill=`, `units.profile`), so skill builds up
- [ ] Early on, give each dwarf many labors: there are no hands to spare. As the fort
      grows, trim them and dedicate dwarves to a job whenever you can spare them: skilled
      workers are faster and better. A dwarf who sticks to one duty does much higher
      quality work, and specialising is one of the best things about a larger fort: finer
      goods, worth more. Dedicated planters are the usual case and raise farm
      output a lot: `units.set_work_detail_mode detail=Planters mode=OnlySelectedDoesThis`,
      then `units.assign_work_detail detail=Planters unit_id=N` for at least two (one
      lost or busy dwarf must not stop the farms). Then lock each to that work with
      `units.set_dedicated unit_id=N`, so they are not pulled off to haul. Locking in takes
      dwarves to spare: starting out it is usually practical only for a miner and maybe a
      planter. Extend it to the other critical roles (a skilled stonecutter or engraver)
      as the fort can afford it
- [ ] Refuse stockpile outside, 5x5, away from the door
      (`stockpile.create ... categories='["refuse"]'`): rot indoors makes miasma
- [ ] Underground room with an `all` stockpile, away from the entrance
- [ ] 8 beds in a dormitory, with space to add more
- [ ] Once there is a kitchen, keep seeds out of it:
      `kitchen.set_cooking what=crops cook=false` (cooking a crop gives no seed back)
- [ ] Indoor farm with a crop **set after it was built** and confirmed
      (`build.list type=FarmPlot`); 3x3 to start, then 3x12 or more
- [ ] Still, spare barrels (make them before brewing), and drinks rising
- [ ] Dining hall in `chair table table chair` rows
- [ ] Manager (`nobles.assign position=MANAGER unit_id=UNIT`) with an Office zone
      holding a chair and table; `nobles.manager_status` says `ready: true`
- [ ] Tables, chairs and doors queued early; offices for manager and bookkeeper
- [ ] A second 3x3 farm with other crops, using `season=` on `build.farm_set_crop`
      (e.g. sweet pods spring and summer, pig tails autumn, plump helmets winter;
      each needs its own seeds): variety keeps dwarves content
- [ ] Drinks and food each about 10 per dwarf
- [ ] Rock crafts being made for trade

**Killers:** farm with no crop, no empty barrels, everything left on the surface.
**Wiki:** Quickstart guide, Farming, Brewing, Work orders, Stockpile

## Stage 2: Defend the entrance, migrants, first caravan

- [ ] Before the second and third seasons: spare beds. The first two waves of
      migrants bring about 5-15 each
- [ ] Stone-fall or cage traps in the entry hall (`build.trap type=StoneFallTrap`,
      needs mechanisms). Never on the wagon route: traps block wagons
- [ ] The entrance from Stage 1 is still 3 wide with **ramps, not stairs** (wagons
      can't use stairs)
- [ ] One entrance only. Doors can be locked (`build.lock_door`) but some monsters break
      them; a raised bridge they cannot
- [ ] Two drawbridges about 20 tiles apart, linked to clearly named levers, tested
      Raise one when a threat is too big for your squads to fight: many armed
      invaders, say, against a few soldiers (one or two wild animals are a job for
      the squad). Dwarves shut
      outside may die, so call the civilian alert first and give them time to get
      in; but a dwarf must walk to the lever, so don't leave it late. Nobody may be
      on or beside a bridge when it moves.
- [ ] Finished, from outside in: ramp, bridge, hall, bridge, barracks, depot, stairs
- [ ] Civilian-alert burrow covers all safe rooms, with **nobody assigned** to it
      (add new rooms as the fort grows, so work carries on during an alert)
- [ ] Beds, food and drink for **double** your population before migrants arrive
- [ ] Check `units.profile` before choosing soldiers or appointing nobles
- [ ] One recruit; from 10 dwarves, 15-20% of the fort under arms (see Stage 4 for the rules).
      This first squad is melee (axes or swords; hammers if the metal is poor), never
      crossbows
- [ ] Soldiers kept in their armor, ready to respond: a `constant_training` or `ready`
      routine (`military.set_routine`), not `off_duty`
- [ ] `world.depot_access` says `wagons: true`; broker assigned
- [ ] First trade when the caravan comes (autumn): crafts for what the fort needs.
      No purchase is automatic: check stocks first (an anvil only if
      `items.list type=ANVIL` shows none). Good examples: metal
      bars and weapons or armor for the squad; cloth and leather for clothes; food,
      drink and seeds if stocks are low; wood if trees are scarce. Start with
      `bin/dfctl trade.status`
- [ ] Their caged animals checked for egg layers and breeding pairs
      (`industry.md`, "Egg layers" and "Breeding for meat")
- [ ] Two miners, two or more Craftsdwarfs workshops, spare picks

**Killers:** migrants arriving to no beds; bridges crushing dwarves.
**Wiki:** Trade, Bridge, Lever, Burrow, Immigration

## Stage 3: Happy and stable (year 2)

- [ ] Bedrooms at least 8 tiles from digging and tree cutting (noise)
- [ ] No gold crafting, engraving or other fast wealth until there is an army:
      wealth draws attacks
- [ ] Tombs ready **before** anyone dies. A Tomb zone is for **one** dead dwarf, so make a
      room of many small tombs: like tiny bedrooms with no bed, say a chest with the coffin
      behind it, a door if you like
- [ ] Consider a small jail, deep underground in a throwaway, low-value part of the fort, and
      a sheriff, before there is a crime (`troubleshooting.md`, "A jail")
- [ ] Temple and tavern in use; one general temple with no set god. Dig temples and
      guildhalls far larger than needed now: they will have to be worth much more later,
      and that takes room for furniture
- [ ] A private bedroom for every adult, plus a spare, added as dwarves arrive. A
      bedroom needs to be one dwarf's own, with a bed and a door, away from noise.
      Shape and layout are yours (ideas in `commands.md`, "Bedrooms")
- [ ] Consider smoothing bedroom stone before the furniture goes in, and engraving it once
      there is a skilled engraver and an army to guard the added wealth (same section)
- [ ] Hospital: beds, table, traction bench, thread, cloth, soap, clean water, chief
      medical dwarf, and a DOCTOR appointed to the hospital
- [ ] One of each core workshop, plus some cloth, leather, gems, bone, bars and wood,
      ready for strange moods
- [ ] Nobles' rooms, demands and mandates met (`nobles.demands`; `commands.md`,
      "Nobles, petitions and room value"). Read that before approving any petition
- [ ] Median happiness is rising, and nobody is close to breaking

**Killers:** unburied dead become ghosts; a failed mood; ignoring the unhappiest dwarf.
**Wiki:** Stress, Need, Strange mood, Health care, Ghost, Noble

## Stage 4: Metal, clothes, soldiers (years 2-3)

- [ ] New clothes: pig tails -> Farmers -> Loom -> Clothiers. Old ones wear out now.
- [ ] Smelter and forge running, with charcoal or coal
- [ ] Armor, shields and weapons made at home; extra picks
- [ ] If there is sand: consider glass (`industry.md`, "Glass")
- [ ] Full-time squads training constantly, 15-20% of the fort. Soldiers do no civilian work, and
      never choose their own weapons.
- [ ] Judge the number by the threat: more for a dangerous neighbourhood and more as wealth grows
      (riches draw attackers), fewer only if the site is quiet and the fort poor. Armed and trained
      soldiers count for more than extra bare recruits
- [ ] Recruits are not miners, woodcutters or hunters (their tools clash with the
      uniform). Give every soldier at least a helmet
- [ ] A Barracks zone with the squad assigned (`military.assign_barracks`) and a
      training routine (`military.set_routine`)
- [ ] A second squad, only once the melee squad is armed: marksdwarves behind fortifications (`commands.md`, "Marksdwarves"): crossbows, quivers, bolts, an ArcheryRange, and a leader
- [ ] Caverns explored only behind something you can seal

**Killers:** rotten clothes ruining everyone's mood; an unsealed cavern.
Exact job names for these chains, and for animals, glass and bolts: `industry.md`.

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
throwaway fort. It runs beside the real one; name it in every command:

```bash
bin/df-up --test && bin/df-open --test
# ...try it, using: bin/dfctl --profile test ...
bin/df-down --test
```

Write what you learned in `docs/PLAYBOOK.md`. Never copy test saves to `saves/`.
