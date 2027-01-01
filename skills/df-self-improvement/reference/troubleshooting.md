# Troubleshooting: "why isn't it happening?"

Find your symptom, check the causes **in order**, fix, pulse, look again.

## Any job nobody is doing

1. Did you pulse since ordering it? Jobs only appear once time passes.
2. Is the labor on for someone? `bin/dfctl units.suggest_labors` lists the gaps;
   `bin/dfctl units.roster skill=MASON` shows who to give it to. Then
   `bin/dfctl units.set_labor id=UNIT labors='["MASON"]' enabled=true`.
3. Can they reach it? `bin/dfctl world.reachable x=.. y=.. z=..`
4. Is the material there? Workshops: `workshop.preflight`.
5. Is anyone stuck in a burrow? A burrowed dwarf works **only** inside it. Look at
   `fort.vitals` -> `work_equipment.burrowed_units`.
6. Is everyone busy, asleep or hauling? See `operations.idle_citizens`.

## Workshop stays unbuilt

A workshop needs a dwarf with **its own** labor. `BUILD_CONSTRUCTION` is not enough
(it does cover walls and floors). Any one labor from the row will do:

| Workshop | Labor | Workshop | Labor |
| --- | --- | --- | --- |
| Carpenters | CARPENTER | Clothiers | CLOTHESMAKER |
| Masons | MASON | Loom | WEAVER |
| Craftsdwarfs | STONE_CRAFT, WOOD_CRAFT, BONE_CARVE | Leatherworks | LEATHER |
| Mechanics, Millstone | MECHANIC | Tanners | TANNER |
| Still | BREWER | Dyers | DYER |
| Kitchen | COOK | Jewelers | CUT_GEM, ENCRUST_GEM |
| Butchers | BUTCHER | Bowyers | BOWYER |
| Farmers | PROCESS_PLANT, MILK, MAKE_CHEESE | Siege | SIEGECRAFT |
| Fishery | FISH, CLEAN_FISH | Kennels | ANIMALTRAIN, ANIMALCARE, TRAPPER |
| Quern | MILLER | Ashery | POTASH_MAKING, LYE_MAKING |
| MetalsmithsForge, MagmaForge | FORGE_WEAPON, FORGE_ARMOR, FORGE_FURNITURE, METAL_CRAFT | | |

If levers or traps stay unbuilt, turn on `MECHANIC`. If walls, bridges or furniture
stay unbuilt, turn on `BUILD_CONSTRUCTION` and the `HAUL_*` labors for one or two civilians.

## Nobody is digging

1. No Dig jobs after a pulse? The tiles can't be reached yet, or are already floor.
2. "Damp stone" notice? Digging was cancelled near water. Drain every aquifer
   (allowed): `bin/dfctl world.aquifer action=drain all=true`, then designate again.
   Don't drain only a small area: the rest flows in. Draining does not remove water
   that is already there.
3. A miner listed in `fort.vitals` -> `work_equipment.miners_without_claim` has no
   pick. Run `bin/dfctl units.assign_work_detail detail=Miners unit_id=UNIT`; they
   claim one as time passes, if a pick is free.
4. Is the only miner doing crafts? Remove their craft labors, not `MINE`.
5. "Inappropriate dig square" repeating? Old jobs: list with `jobs.list type=Dig`
   and `jobs.cancel` them.
6. A building that stays unbuilt with `suspended` in `build.list` ("Cannot reach
   site")? Once a dwarf can walk there, find its job with
   `jobs.list suspended_only=true` and run `jobs.suspend id=JOB suspended=false`.

## Cancelled jobs

| Notice says needs... | Cause and fix |
| --- | --- |
| empty container / barrel | No empty barrel or pot. `make barrel` at a Carpenters. |
| unrotten fermentable plant | Leaves and many fruits don't brew. Grow plump helmets, pig tails, cave wheat. Fruit uses its own brew job. |
| hard stone boulders | Ore and coal don't count, and stone trapped under buildings can't be used. Mine a fresh room. |
| edged logs | An adventure-mode recipe (old job). Cancel it and queue the job again. |
| logs / bed | Real shortage. Cut trees; beds come first when wood is scarce. |
| refined coal | Turn on `BURN_WOOD` and make charcoal at a WoodFurnace. |

## Work orders don't start

`nobles.manager_status` lists the `issues`. The manager needs an assigned Office
with a built table and chair, a clear path, few other labors, and time to work.
For something urgent, skip the manager and use `workshop.add_job`.

## Food or drink is dropping

1. Trust `fort.vitals.supplies`. Wide item lists include caravan and off-map goods.
2. Do the farms have a crop? `build.list type=FarmPlot`. Crops can come up blank.
3. Any seeds and planters? `supplies.seeds_units`, `farms.planters`.
4. **Stop cooking plants and seeds.** Cooking destroys seeds, so nothing can regrow.
5. Is the food stockpile full? Harvests then rot in the field. Add a stockpile.
6. Emergency: turn on `HERBALIST` for several dwarves and
   `designate.gather count=80`. You can also butcher surplus livestock (`units.animals`,
   `units.set_slaughter`, plus a `Butchers` workshop).

## The game won't pulse or save

`panel_obscures_map: true` means a menu, help box or alert is open:
`ui.press key=LEAVESCREEN` closes it (the turn loop does this by itself). A meeting
screen needs `diplomacy.finish_ui` instead. If something still will not close, use
the browser view (`bin/df-url`).

## Unhappy dwarves

Look at `happiness.worst_three` and `top_unmet_needs`:

| Need | Give them |
| --- | --- |
| PrayOrMeditate | Temple zone, 25+ clear floor tiles |
| DrinkAlcohol | More drinks, and variety |
| CraftObject, PracticeSkill, StayOccupied | More workshops and queued jobs |
| AcquireObject | Finished crafts in a stockpile, `HAUL_ITEM` on |
| EatGoodMeal | Cooked meals, only once seeds are safe |
| MartialTraining, Fight | Only soldiers can meet these; not worth a draft |

Also: private bedrooms, a big dining hall (every chair needs a table), and burying
the dead quickly.

## Caravan or diplomat visiting

Run `bin/dfctl trade.status` and do what `next_step` says (commands: the Trade
section of `commands.md`). Trade through those commands, not by clicking the screen.
- `no finished trade depot`: build one now; merchants wait only some weeks.
- Broker never arrives: they are busy (often a meeting). Appoint someone else:
  `nobles.vacate position=BROKER`, then `nobles.assign`.
- A diplomat meets your expedition leader or mayor. Keep them free: make someone else
  the broker, or the meeting can fail ("a diplomat ... has left
  unhappy") or the broker never reaches the depot.
- A meeting that is ready waits behind a DIPLOMACY box and does not open by itself:
  `diplomacy.meet_ui` (commands: the outpost liaison).

## Marksdwarves don't train or carry no bolts

No crossbow or quiver: run `military.set_uniform` again, now that the gear exists.
Then check `military.squads`: `leader` must be true, `ammo` must have a line, and the squad
needs a Barracks as well as an ArcheryRange. No soldier may have `MINE`, `CUTWOOD` or
`HUNT`. Every soldier needs a quiver, and there must be bolts left after the hunters.
If all that holds, it may be a known game bug hitting squads formed when the fort had
no bolts: keep bolts in stock before `military.squad_create`.

## Theft and crime

**Outsiders and animals** (kobolds, snatchers, keas, raccoons, macaques) take one
item, or a child, and run for the map edge; what leaves the map is gone. A squad is
usually too slow: keep goods indoors, put a guard animal at the entrance, and use
traps. A kobold sneaks past traps and locked doors, but not a closed door linked to
a lever.

**A citizen taking an artifact** (`CRIME` alert) has usually been talked into it by
a visitor. Act while they are still on the map:

- Close **every** way out, and check that it really is closed: a raised bridge that
  can be walked around holds nobody.
- Appoint a sheriff if there is none (`nobles.assign position=SHERIFF`); without one
  nobody is investigated or punished. At 50 dwarves with a mayor the post becomes
  captain of the guard.
- The sheriff (later captain of the guard) does the interrogating, and success turns on
  their social skills against the suspect's: appoint someone who can **intimidate and
  persuade**, and judge intent (`units.profile` shows skills).
- Then work the case. **Interrogating does no harm** beyond lost time, so question the
  carrier, the suspect visitor and, with any case unsolved, other new arrivals: that is
  how a plot and its leader come out.
- **Convict only when you are confident who did it**, and leave the case unsolved rather
  than guess: it cannot be undone. A visitor may flee before punishment.

```sh
bin/dfctl justice.cases                              # what is known, and who the sheriff is
bin/dfctl justice.interrogate case=N unit_id=UNIT    # held over the following days
bin/dfctl justice.reports                            # what was learned
bin/dfctl justice.convict_ui case=N unit_id=UNIT
```

- Punishment can kill: a jail (a Dungeon zone with cages or chains) avoids a
  beating, and a weak sheriff hits less hard. Put a metal helm on anyone to be beaten.

### A jail

Without one, every sentence becomes a beating. A few places are enough (the guard
asks for about one per ten dwarves).

Put it somewhere dreary and easily forgotten: a bare, deep corner off the busy routes,
unsmoothed and unadorned. A jail is not a place others should pass through or linger in.
Guards and feeders still have to be able to walk there.

1. **Make the restraints:** ropes (`Make cloth rope` at a Clothiers, or a silk or
   yarn one), metal chains, or cages (`workshop.list_jobs` shows what a workshop
   makes).
2. `zone.create type=Dungeon` over the room.
3. Build them inside it: `build.furniture type=Chain x=X y=Y z=Z` (or `type=Cage`).
4. A chained prisoner can use what is beside them: put a bed, table and chair within
   reach, with food and drink close by. A caged one must be fed and watered by others,
   and a chained one can break loose in a tantrum.

The sheriff also wants a modest office, bedroom and dining room, and a chest,
cabinet, weapon rack and armor stand.

## Strange moods

`fort.attention`, `fort.status` and the turn report name the moody dwarf, the
workshop they claimed and what they still wait for. Supply it at once: waiting
too long kills them. With no workshop yet, build the kind their craft uses
(mason, carpenter, craftsdwarf, mechanic, jeweler, forge, glass furnace,
tanner, loom, clothier, leather, bowyer). Once at work, leave them alone.
Glass, silk, shell and leather are the ones a fort most often lacks.

If nothing can get it in time, the dwarf will go mad, and some turn violent.
Consider stationing a squad beside them beforehand
(`military.station squad_id=SQUAD x=X y=Y z=Z`), so a berserk one is put down
before they hurt others. Send them back after (`military.cancel_orders`).
**Do not order an attack on a moody dwarf** (`military.kill`) before they turn
violent on their own: they are still a citizen, and killing one deliberately can
cause serious loyalty and retaliation trouble. A stationed squad deals with them
by itself once they are a threat.

## Flooding

A dig or construction removal close to water (3/7 or deeper) or any magma is refused: nothing is marked,
and the turn stops there. Look first (`world.map`, this level and those above and
below). Only if it is really safe, or really meant, add `confirm=true`.

When a miner strikes damp or warm stone, the turn stops and `turn.py` clears the
dig marks within 5 tiles. Find out what is behind the rock before marking again.

"Clean patient: No water source" or a thirsty patient: there is no water a bucket
can reach. Build a well (`commands.md`, "A well"). Surface pools freeze in winter,
and barrels of booze do not help a patient.

A `STRANDED` line is DFHack's warning that citizens cannot walk to the largest
group. Either side may be the one without food or drink: check both, and give
them a way through before anything else.

**Warning: fluids are very dangerous, magma most of all, and can easily lose the
fort.** Before any dig, channel or pump that touches them: know the source, where
the fluid will go, and how to stop it, and get everyone clear.

The order of priorities is in `docs/STRATEGY.md`. Use 1-3 step turns with `--days 0.1`.

**1. Get everyone out.** The safe burrow must be somewhere the water can't reach
(higher is safer), with a dry route to it. Keep nobody assigned to it.

```bash
bin/dfctl burrow.list
bin/dfctl burrow.create name="Safe"
bin/dfctl burrow.add_rect name="Safe" x1=X1 y1=Y1 z1=Z x2=X2 y2=Y2 z2=Z
bin/dfctl burrow.civalert name="Safe" enabled=true
bin/dfctl burrow.civalert active=true      # active=false once it is over
```

Soldiers, or anyone the alert doesn't move: station their squad somewhere dry
(`military.station`). A temporary squad also works for civilians
(`military.squad_create`, `military.assign`); release its members afterwards with
`military.unassign`. Check positions to confirm people actually left.

**2. Contain.** Close the water off from the dry side (`build.construction
type=Wall`), without sealing anyone in. Check that levels below aren't filling.

A built wall or floor is not a building any more: `build.remove` can't touch it. Use
`designate.rect mode=remove_construction` (add `dry_run=true` to look first), and
check what water it is holding back before you do.

**3. Recover, if wanted.** Screw pumps lift the water back out. First confirm the
source is stopped, or you are pumping a river.

**Plan where the water goes before you build.** It does not vanish: it pours out
beside the pump, on the pump's level, one level above the water. Without a place
for it, it floods somewhere else or backs up until the pump stops moving anything.

- **Pick a destination:** a sealed, dug-out tank or an unused level below the outlet
  (channel or stairs down to it), the outdoors, or back into the river it came from
  if that is safe.
- **Big enough:** each tile holds 7/7. As a rough check, give it at least as many
  tiles as there are flooded tiles, counting depth; spread thinly over a floor,
  water slowly evaporates.
- **Keep it apart:** no open route from the destination back to the cleared area,
  the stairwell or anywhere anyone lives. Wall or door off the outlet first.
- **A higher destination** needs another pump per level.

**Then place and run it.** The pump is two tiles in a line. `x,y,z` is the input
tile, where the operator stands, and `from=` is the side it draws from. For
`from=north`:

```
y-1   open space (channel it), water one level down   <- source
y     input: the operator stands here, on dry floor   <- x,y,z
y+1   output: blocks the way
y+2   where the water pours out                        <- outlet, leads to the destination
```

```bash
bin/dfctl workshop.add_job building_id=CARPENTER job="make wooden pipe section"
bin/dfctl workshop.add_job building_id=CARPENTER job="make enormous wooden corkscrew"
# the third part is one block (a mason's or carpenter's "construct blocks")
bin/dfctl build.screw_pump x=X y=Y z=Z from=north     # reply shows source and outlet; read the warnings
bin/dfctl build.pump id=PUMP manual=true              # once built; manual=false stops it
```

Run 1-3 step turns. Each time, `build.list type=ScrewPump` shows the depth at the
source and outlet; also check the destination and the levels below with `world.map`.
Stop (`manual=false`) if water appears anywhere unplanned. A source under 2/7 can't
be pumped; what is left evaporates. **Don't pump magma with `dfctl` yet.**
It needs a block, corkscrew and pipe section that are all magma-safe, and
`build.screw_pump` takes whatever parts are free. Powering pumps
with water wheels or windmills is not supported by `dfctl` yet.
