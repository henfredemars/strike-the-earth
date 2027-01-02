# Playbook: verified game mechanics and rules

For Dwarf Fortress 53.18. Short rules that hold in any fort. Player preferences
are in `STRATEGY.md`; DFHack and `dfctl` internals are in `DFHACK.md`. Notes about
one particular fort belong in `notes/`, never here.

Add a rule only once it has held up in play, and merge it with an existing one
where possible.

## Embark

- Check biome, climate, water, soil, wood, ore and evil before committing: a flaw
  such as a glacier can doom a fort months later.
- Aquifers may always be drained with `world.aquifer` (see `AGENTS.md`). Damp
  stone cancels digging: drain with `all=true` (a partial drain floods the fort),
  designate again, and check the counts.

## Start

- First turn, before any time passes:
  `core.set_standing_order name=auto_collect_webs setting=off`, or dwarves walk off
  to gather cave webs, into danger.
- Deconstruct the wagon early (`build.remove id=0`) for wood.
- The fort's biome label does not hold for every tile. Check the ground takes the
  crop (`world.find_spot crop=`) before building a surface farm.
- Farm plots start with no crop, and `crop=` on `build.farm_plot` does not stick
  to an unbuilt plot. Set every season (`build.farm_set_crop`) after
  the plot is built, then read it back with `build.list type=FarmPlot`. Planting
  needs seeds and time to pass.
- Plump helmets and pig tails take about 25 days; cave wheat, sweet pods, quarry
  bushes and dimple cups about 42. Harvests stay on the plot if food stockpiles
  are full.
- `build.farm_plot` is at most 10 high: split bigger farms into two plots.

## Food and drink

- **Cooking destroys seeds.** While stocks are thin, don't cook seeds or crop
  plants (`kitchen.set_cooking what=crops cook=false`), and keep a reserve of seeds
  for each crop.
- When a crop's seed runs low, brew it even past the usual drink limit (brewing
  returns the seed), and cook the surplus drink into meals so it becomes food again.
- Brewing needs an unrotten fermentable item and an empty barrel or pot. Many
  wild leaves and fruits don't ferment. Plants and fruits are separate recipes.
- Trust `fort.vitals.supplies` and `items.list owned_only=true`. Unsold caravan
  goods left behind are flagged `trader` and are not yours. Counts can include
  withered and rotten items.
- Food emergency: several herbalists, large `designate.gather` batches, stop
  cooking, keep brewing from proven crops.

## Mining and materials

- Priority 1 is most urgent, 7 least. Use about 3 for rooms, 7 for bulk stone.
- A dig area needs a reachable neighbour. Include the doorway from the open
  corridor in the rectangle, or solid columns are skipped.
- Designations turn into Dig jobs on the next tick and the tile flags clear.
  Check `jobs.list type=Dig` after time passes. Cancel stale jobs that repeat
  "Inappropriate dig square".
- A stairway started from an open floor needs a down stair on top, not an
  up/down stair, or the dig is cancelled the same way.
- Mined stone is `BOULDER`. Keep ore for metal; use plain stone for crafts.
- Stone under workshops, walls or in stockpiles may be unusable to crafters.
  "Needs non-economic hard stone boulders" means: mine a fresh room.
- Judge wall or floor by tile shape, not tile type name: tree roots are walls.

## Workshops and labors

- A workshop is only built by a dwarf with **its own** labor;
  `BUILD_CONSTRUCTION` covers walls and floors. `build.workshop` reports
  `eligible_builders`, and `fort.vitals.warnings` flags blocked blueprints. The
  table is in the skill's `reference/troubleshooting.md`.
- Each workshop does one job at a time and queues at most 10. For more output,
  add workshops.
- Carpenters have `make barrel`. The "make wooden X" crafting reactions in the raws
  are adventure-mode only; fort shields and training weapons are ordinary jobs.
- Some workshops (Ashery, Leatherworks) need an **empty barrel** to finish
  building; if brewing has reserved every empty barrel the build cancels
  ("Needs empty barrel" / "unable to complete the Ashery"). Do not queue brew
  while those blueprints are unfinished; retry `build.workshop` once one is free.
- Keep one or two general haulers (`HAUL_*`), or construction jobs sit unclaimed.
- `units.apply_preset replace=true` wipes other labors. Keep
  `BUILD_CONSTRUCTION` on civilians.
- A dwarf may prefer another job type. If a job sits unclaimed, check for a
  matching labor and a competing one.
- Don't place a door, bed or chest before the item exists, or the blueprint is
  removed.

## Miners and tools

- The Miners work detail is restricted by default. A miner needs a claim on a
  pick, not just the labor. `units.assign_work_detail` gets
  them one, if a pick is free.
- Don't turn `MINE` off on a working miner: they drop the pick. Keep spares in a
  stockpile. Don't give your only miner craft labors.
- Woodcutters hold an axe; that dwarf won't mine meanwhile.
- `units.assign_work_detail detail=... unit_id=... enabled=false` takes a dwarf off a
  tool detail and frees the tool.

## Manager and work orders

- The manager needs an assigned office with a built table and chair, a path to
  it, free time, and a cooldown. `nobles.manager_status` lists what is missing.
- Generic construct orders need `material_category` (such as `["wood"]`) or
  `material`.
- Use `AtMost` for low-stock conditions; `LessThan` did not trigger for drink.
- Carpentry orders cancel with "Needs logs" if nobody is cutting wood.

## Zones, temples and hospitals

- A temple or library zone only counts with a location attached;
  `zone.create` does this. A temple needs about 25 clear tiles.
- A hospital is `zone.create type=MeetingHall location=hospital`. It wants beds,
  a table, a traction bench, thread, cloth, soap and clean water.
- A hospital needs a doctor appointed to it (`zone.assign_role location=ID
  role=DOCTOR unit_id=UNIT`); the chief medical dwarf is a different job and
  does NOT make the hospital functional. Appoint the chief medical dwarf first,
  then fill the DOCTOR post; verify `zone.locations` shows `staff` non-empty
  and the wounded/diagnosis alert clears. Beds + chief medical dwarf alone leave
  a wounded dwarf resting untreated and the game calling the hospital
  non-functional.
- Creating a new hospital location does not remove an existing
  one; check `zone.list` for multiple `HOSPITAL` locations. One hospital is
  usually enough for a fort — extra locations add walking for little value.
- Traction bench: `construct traction bench` at a Mechanics workshop (table,
  mechanism, chain), then `build.furniture type=TractionBench`.
- Check which zone owns a piece of furniture before deconstructing it.

## Burrows

- A dwarf assigned to a burrow works and moves **only** inside it, alert or not.
  Leave the civilian-alert burrow with nobody assigned, cover every safe room,
  and use `burrow.civalert` to activate it.

## Water and magma

Preventing a flood is far easier than fighting one (`STRATEGY.md`, "Flooding").

- Before designating near water or magma, map the whole dig plus a margin, on its
  level and the ones above and below (`world.map`). Keep at least 3 solid tiles
  away (an untested margin), and treat unseen ground near a river or brook as suspect.
- A damp stone or "Dangerous terrain" notice near water means stop: clear the
  remaining marks (`designate.rect mode=clear`) and look before letting time run.
- Give a wing that digs near water one narrow entrance that can be walled off,
  well away from the main stairwell.
- Never open a new way down, a drain included, without knowing where the water
  will go. A drain stair into an inhabited level drowns people.
- Before walling water off, check who is on the far side: a wall can shut dwarves
  in with it.
- Have a water source that does not freeze (a well) before anyone gets hurt. A
  patient who cannot walk drinks only water, and surface pools freeze in winter.
- Swimming creatures can climb a well into the fort. Feed it through a grate from
  open water, or shut it behind a door. Build it from the most valuable parts you
  have.
- Never keep the still and all the drink in one spot that a flood can reach. Put
  drink on the main living level, and a second source of water there (a well).
- After a flood or a new wall, check that every group of dwarves can still walk to
  drink and water (a `STRANDED` line; the drink count alone says nothing). A full
  stock under water helps nobody.
- A civilian alert holds dwarves in its burrow. Make sure the burrow has something
  to drink, and lift the alert once they are safe.

## Caverns

The caverns hold dangerous creatures, some of which fly or break doors.

- Plan the seal before digging down: one narrow way to the caverns, well away from
  the main stairwell, with a place to wall it off.
- On breaching, wall the way off at once (`build.construction type=Wall` or
  `Floor`), before anything else, and check that no other opening is left. A door
  or hatch is not a seal.
- Reopen only for a purpose, behind a drawbridge or walls, with soldiers at hand.

## Defense

- Bridge width runs along x and height along y; the direction picks the edge it
  raises to. Levers need a dwarf allowed to pull them, and bridges move about
  100 ticks after the pull.
- `build.link_lever` needs the lever and target fully built and 2 free mechanisms.
- Before pulling, check nobody is on or beside the bridge.
- After any reload, confirm bridges and levers in `fort.vitals.defense`. Never
  trust old notes about building ids.
- The trade depot is 5x5 on clear floor.
- From the wiki, not yet seen in play: invading diggers (trolls, blind cave ogres)
  dig through natural and built walls. A reinforced wall (2 building materials and
  1 metal bar a tile) lasts much longer. `build.construction type=ReinforcedWall`
  uses an iron bar unless `material=` says otherwise. `fort.design_secure` does not
  consider diggers.

## Military

- Set a uniform with one weapon type (`military.set_uniform`), then assign the
  actual items (`military.equip`). A template alone may only fetch the weapon.
  Check `military.squads` for the assigned ids.
- Worn clothing can block armor. As a last resort, disband and re-form the squad.

## Fuel and metal

- Forges and smelters burn only charcoal or coke, never raw coal boulders.
  Charcoal: one log at a wood furnace (`BURN_WOOD`). Coke: smelt bituminous
  coal or lignite, which needs some fuel first.
- Keep charcoal on a conditional order (the material token is `COAL:CHARCOAL`).
- The forge needs an anvil to build. Its job list covers each metal you have a bar
  of (`workshop.list_jobs building_id=N filter="iron pick"`, then `workshop.add_job`).
  Manager orders also work (`workorder.add job=MakeWeapon
  item_subtype=ITEM_WEAPON_SWORD_SHORT material="INORGANIC:IRON"`) but wait for
  approval.
- Make charcoal and smelt/forge in separate turns: a smelt or forge job with no
  charcoal/coke bar in stock cancels itself ("Needs refined coal").
- Steel: pig iron is 1 iron bar + 1 flux stone + 1 fuel; then 1 iron bar + 1 pig
  iron bar + 1 flux + 1 fuel makes 2 steel bars. A smelter without magma also
  burns fuel to run. Flux is calcite, chalk, dolomite, limestone or marble, as
  boulders: blocks don't count, so order it as stone and don't let masons cut it.

## Trade

- Keep the expedition leader idle and reachable while a caravan or liaison is
  present, and read notices after every resume. Don't stop for the day in the
  middle of a diplomat's visit.
- Flow: mark goods for the depot, request the broker, then Trade once the broker
  is there. `trade.status` names the next step.
- A broker who keeps hauling: cancel the current hauling job. The Haulers work
  detail overrides labor toggles.
- `trade.haul` marks every matching item and dwarves carry only a few per day;
  haul early or cap it with `value=`, and trade in batches as goods reach the
  depot instead of waiting for one huge haul.
- Aim for at least 50% trader profit; low offers are refused or countered.
- Check weight as well as value ("cannot possibly haul such a load"). Container
  contents add value. Light goods (crafts, gems) trade best.
- Looking for new income or food (gems, glass, eggs, breeding, cloth)? Read
  `skills/df-self-improvement/reference/industry.md`.

## Controls

- An open panel makes the game effectively paused and blocks pulsing and saving:
  `ui.press key=LEAVESCREEN`.
- The announcement buffer is finite: clear what you have handled.
- Check reachability and labor coverage before assuming a job will run.
