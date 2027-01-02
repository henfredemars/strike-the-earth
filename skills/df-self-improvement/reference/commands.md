# Command cheat sheet

Run from the project folder. `X Y Z` are map coordinates and `UNIT`, `BLD`, `JOB`
and so on are ids: take real ones from your own fort.

- Form: `bin/dfctl <operation> key=value ...`. Lists need quotes: `labors='["MINE"]'`.
- Find any other operation: `bin/dfctl catalog | grep -i WORD`
- A name ending in `_ui` works through the game's screen, so it may move the view or
  close an open panel.
- `x,y` is the top-left corner. `z` is the level; a lower number is deeper.
- **Several at once: put them in one `turn.py` call** (see `SKILL.md`), without
  `bin/dfctl`. Run one alone only to look something up.

**A well** gives water all year, which the hospital must have: a patient who
cannot walk is given water only, never booze.

1. Parts: an empty bucket, a chain (forge, "make iron chain") or rope (clothier), a
   block (mason) and a mechanism (mechanic). Make them first from the most valuable
   materials you have (a gold, silver or steel chain; metal blocks or a fine
   mechanism): dwarves enjoy a fine well. `build.well` uses the most valuable free
   one of each and lists them as `parts`.
2. Find water: a pool, brook or cavern lake, seen with `world.map depth=true`; 3/7
   or deeper. Not salt water, and not stagnant if you can help it.
3. Make the hole on a floor tile straight above the water, beside floor you can
   walk on: `designate.rect mode=channel x=X y=Y z=Z width=1 height=1`. Every
   level between must be open: a floor or ramp below stops the bucket (remove it
   too). If water is one level down the dig is refused until `confirm=true`: look
   first that it cannot rise above the floor you stand on.
4. `build.well x=X y=Y z=Z`, then check `build.list type=Well` shows `water` found.

**Swimming creatures can come up a well** into the fort. Where the water could
hold any (caverns, rivers, lakes), put the well in a small room with a lockable
door, or better, fill a cistern of your own through a wall grate in
the supply tunnel (`build.furniture type=GrateWall`). A floor grate, bars or
hatch under the well stops the bucket, and a building destroyer can break a grate.

Over a cavern, treat the shaft as a breach (`PLAYBOOK.md`, "Caverns"): put it in a
small walled room with a lockable door, away from the main stairwell.

**Looking without raw Lua.** `units.list` gives each dwarf's `job` and `conditions`
(Thirsty, Dehydrated, Hungry, Starving, Drowsy). `world.reachable x= y= z=` says who
cannot walk there. `world.map ... depth=true` draws water as its depth. `world.tile
x1= y1= z1= x2= y2= z2=` lists many tiles at once; never loop over single tiles.

**Short output.** Add `brief=true` to any command to get plain tables, not JSON:
`bin/dfctl units.list fields=id,name,profession brief=true`. No need to parse JSON
yourself. For a summary of the whole fort, run `turn.py --days 0 </dev/null`.

## Look

```bash
bin/dfctl fort.vitals                          # health of the fort
bin/dfctl fort.status                          # overview; full=true lists every job and zone
bin/dfctl core.announcements limit=20 reports_limit=0
bin/dfctl jobs.list type=Dig                   # leave out type= for all jobs
bin/dfctl units.list                           # citizens and their ids
bin/dfctl units.list citizens=false            # everyone on the map: animals, wildlife, visitors
bin/dfctl units.detail id=UNIT
bin/dfctl units.roster skill=MASON              # who should be my mason; idle=true, or no filter
bin/dfctl units.suggest_labors                  # labor gaps; you decide
bin/dfctl fort.history                          # one row per season
bin/dfctl build.list type=Workshop             # building ids
bin/dfctl items.list type=BARREL empty=true owned_only=true
bin/dfctl world.map x=X y=Y z=Z radius=15        # see the area; never loop over world.tile
bin/dfctl world.find_spot x=X y=Y z=Z radius=15 width=3 height=3
bin/dfctl world.reachable x=X y=Y z=Z
```

Before there is a fort, `bin/dfctl embark.info` reads the selected site's panel (`embark.md`).

On menus with no command of their own, click by label instead of reading the whole screen:
`bin/df-click-label "Okay"` (`--last` for the lowest match, `--timeout SECONDS`), and
`bin/df-wait "Play now"` to wait for text. Both take `--profile test`; without it,
this and every other command means the real fort.
After `ui.click` or `ui.press`, `bin/dfctl --wait ui.frame` returns once the game has drawn
the result; don't sleep instead.

## Ask less, get less back

List operations filter for you. Use this instead of piping replies into Python:

```bash
bin/dfctl jobs.list count_by=type
bin/dfctl items.list type=BARREL where='forbidden=false,in_job=false' fields=id,description
bin/dfctl zone.list where=type=Bedroom,assigned_unit_id=null fields=id,pos
```

`where` takes `=`, `!=`, `~` (contains), `<`, `>`; dots reach inside (`pos.z=155`).
Conditions on different fields must all hold. Several `=` (or `~`) on one field mean
any of them: `where='type=WEAPON,type=HELM'`, `where='description~thread,description~cloth'`.
`limit` cuts the matches, after filtering.

## Why isn't it happening?

Try this before reading source or writing Lua:

```bash
bin/dfctl jobs.explain id=JOB
bin/dfctl jobs.explain building_id=BLD
bin/dfctl jobs.explain item_id=ITEM
bin/dfctl jobs.cancel id=JOB                    # cancel a stale or unwanted job
```

## What did I do before?

```bash
bin/dflog op=zone.create profile=main last=10    # also grep=TEXT, failed=true, op=workshop.*
```

Never read `logs/actions.jsonl` directly: it is very large.

## Dig and gather

Priority: **1 is most urgent, 7 is least.** Use 3 for rooms, 7 for bulk stone.

```bash
bin/dfctl designate.rect mode=mine x=X y=Y z=Z width=5 height=5 priority=3
bin/dfctl designate.rect mode=clear x1=X y1=Y z1=Z x2=X2 y2=Y2 z2=Z
bin/dfctl designate.rect mode=remove_construction x=X y=Y z=Z width=1 height=3   # take down built walls, floors, stairs
bin/dfctl designate.trees count=5
bin/dfctl designate.gather count=20
bin/dfctl designate.progress x1=X y1=Y z1=Z x2=X2 y2=Y2 z2=Z   # still marked or being worked
```

Other modes: `channel upstair downstair updownstair ramp smooth engrave`.
No preview needed: read `changed` and `skipped` in the reply. All skipped means those
tiles are already dug or the coordinates are wrong. Use `clear` to undo.

## Build

`world.find_spot` doesn't know the wagon route: a clear tile inside the entrance
tunnel counts as a spot, so check the place it returns.
Find a clear spot first with `world.find_spot`. `found: false` means there is no room
that size nearby: dig one, or search with a larger `radius`.

```bash
bin/dfctl build.workshop type=Craftsdwarfs x=X y=Y z=Z
bin/dfctl build.furniture type=Bed x=X y=Y z=Z       # Table Chair Door Coffin...
bin/dfctl build.construction type=Wall x=X y=Y z=Z   # Floor Ramp ...
bin/dfctl build.farm_plot x=X y=Y z=Z width=3 height=3
bin/dfctl build.farm_set_crop id=PLOT crop="plump helmet"   # once built; then check build.list type=FarmPlot
bin/dfctl stockpile.create x=X y=Y z=Z width=5 height=5 categories='["all"]'
bin/dfctl stockpile.list                             # ids and categories; stockpile.remove id=ID removes
# zones may not share a tile: the game penalises it, and zone.create refuses
# a room is worth what its zone covers: paint the whole room, table, chair and bed included,
# never just the furniture's own tile
bin/dfctl zone.create type=Dormitory x=X y=Y z=Z width=5 height=5
bin/dfctl zone.create type=Office x=X y=Y z=Z width=3 height=3 assigned_unit_id=UNIT
bin/dfctl zone.create type=MeetingHall location=hospital x=X y=Y z=Z width=5 height=5   # also tavern|temple|library
bin/dfctl build.furniture type=Bed zone_id=ZONE count=10   # fill free floor in a dormitory
bin/dfctl zone.assign_unit id=ZONE unit_id=UNIT      # assign a bedroom or office; zone.remove id=ZONE removes
bin/dfctl build.remove id=0                          # deconstruct
```

**Stockpiles:** `categories` takes broad names (`food`, `wood`, `stone`, `goods`...) or
narrow ones such as `seeds`, `booze`, `flux`, `ironbars` or `preparedmeals`;
`stockpile.presets` lists them. `stockpile.set_categories ... mode=set` keeps only what you
name. New food piles allow a barrel per tile and goods piles a bin per tile;
`stockpile.configure id=ID barrels= bins= wheelbarrows=` changes that (a stone pile hauls
faster with wheelbarrows), and older piles may still allow none.
`stockpile.link from=ID to=ID` feeds a pile or workshop from another (`remove=true` undoes
it); with `links_only=true` a pile is used only through its links. For example, a `booze`
pile beside the dining hall with `from=STILL to=PILE`.

**Make containers for your stockpiles.** Bins and barrels hold far more in the same space,
and wheelbarrows move heavy things (stone, wood) much faster. Order a number of bins and
wheelbarrows for the piles you have, more as you add piles, and check that each pile is
set to use them. Wheelbarrows help only when there are enough:
a pile that uses them only hauls with as many dwarves at once as
it is allowed wheelbarrows, so allow more than one on a busy stone pile.

**Low food with plenty of plots? Count the spawn.** A tile is planted only if there is a
seed of its crop (`items.list type=SEEDS`), and seeds come back only when a plant is brewed,
processed or eaten raw, never when cooked. A big stock of uneaten plants holds its seeds
locked up: brew some, past the drink order's usual limit, to get the seed back. Then turn
surplus drink back into food: let the kitchen cook it (`kitchen.set_cooking what=drinks
cook=true`, with seeds and crops still excluded) and order meals; a meal needs at least one
solid ingredient besides the drink. Add plots only as fast as the seed supply grows, grow
more than one crop, and have other food sources.

**A new farm plot has no crop**, even with `crop=` on `build.farm_plot`. Wait until
it is built, then `build.farm_set_crop`.

**Choose the spot by the crop.** Farming needs soil or muddy floor, and outdoors the
ground differs from tile to tile: a forest site can be mostly mountain, where nothing
grows. `world.find_spot ... crop=turnip` finds ground that takes it, and `world.tile`
lists what grows on a tile.

**Every `build.` placement needs its materials free now**, or it is refused: not
in another building, forbidden, a trader's, or promised to an unfinished one.
Make or gather them first. `plan.apply` instead waits for them, and orders
missing furniture and mechanisms.

Workshops need the right labor, not just a builder: see `troubleshooting.md`.

## Make things

One-off job at a workshop (no manager needed):

```bash
bin/dfctl workshop.list_jobs building_id=BLD filter=barrel
bin/dfctl workshop.preflight building_id=BLD job="make rock crafts"   # want ready: true
bin/dfctl workshop.add_job building_id=BLD job="make rock crafts" count=3
```

Common job names, exactly as typed. This is not the full list: for what each
industry can make (trade goods, gems, animals, glass) see `industry.md`.

| Workshop | `job=` |
| --- | --- |
| Carpenters (wood) | `construct bed`, `construct door`, `construct table`, `construct throne` (a chair), `construct chest`, `construct bin`, `construct coffin`, `make barrel` |
| Masons (stone) | `construct door`, `construct table`, `construct throne`, `construct chest`, `construct coffin` |
| Craftsdwarfs | `make rock crafts` |
| Still | `brew drink from plant` |

Wooden barrels are `make barrel`; shields and training weapons are `make wooden shield`,
`make wooden training axe` (also sword, spear).

Standing order (needs a manager with an office):

```bash
bin/dfctl nobles.manager_status                 # want ready: true
bin/dfctl workorder.add job=MakeBarrel amount_total=2 material_category='["wood"]'
bin/dfctl workorder.add job=CustomReaction reaction=BREW_DRINK_FROM_PLANT amount_total=1 frequency=Daily item_conditions='[{"condition":"AtMost","value":100,"item_type":"DRINK"}]'
bin/dfctl workorder.list
bin/dfctl workorder.cancel id=ORDER             # or all=true
bin/dfctl workorder.apply_set name=basics       # drink, pots, beds, doors, chests, charcoal, soap, clothes; rerun as the fort grows
bin/dfctl workorder.apply_set name=exports      # standing daily rock crafts and mugs; rerun after adding workshops
```

Raise the drink `value` as the fort grows. Use `AtMost`; `LessThan` did not trigger.

## People

```bash
bin/dfctl units.set_labor id=UNIT labors='["BREWER","PLANT"]' enabled=true
bin/dfctl units.apply_preset preset=stonecrafter unit_ids='[UNIT]'
bin/dfctl nobles.list vacant_only=true            # exact position codes (MANAGER, BROKER, CHIEF_MEDICAL_DWARF...)
bin/dfctl nobles.assign position=MANAGER unit_id=UNIT
bin/dfctl nobles.vacate position=BROKER
bin/dfctl units.profile id=UNIT                   # personality, for picking soldiers or nobles
```

Military setup and gear:

```bash
bin/dfctl military.squads
bin/dfctl military.squad_create name="Axe Guard"
bin/dfctl military.assign squad_id=SQUAD unit_id=UNIT               # military.unassign unit_id=UNIT removes
bin/dfctl military.assign_barracks squad_id=SQUAD building_id=ZONE train=true
bin/dfctl military.set_routine squad_id=SQUAD routine=constant_training   # off_duty, staggered, constant_training, ready
bin/dfctl military.set_uniform squad_id=SQUAD template_id=1 weapon_subtype="battle axe"   # copy a uniform template to a squad, lock one weapon type
bin/dfctl military.equip unit_id=UNIT item_id=ITEM                  # assign a specific item to that unit's uniform slot
```

Templates ask for metal. Wooden shields are the better choice (lightest, and they block as
well): add `shield_material=wood` to `set_uniform`. `armor_material=leather` works the same way.

Soldiers collect a new uniform over the next few days; `military.squads` shows what each
holds. The game may swap a `military.equip` pick for something better. If a soldier stays
bare though the gear is free, `military.unassign` and `military.assign` them again.

Squad orders, one per squad at a time, held until cancelled:

```bash
bin/dfctl military.gear_report                          # who lacks what, and what is free
bin/dfctl military.auto_equip                           # hand out the best free gear (squad_id= for one)
bin/dfctl items.steel                                   # steel inputs in stock, and what is missing
bin/dfctl military.station squad_id=SQUAD x=X y=Y z=Z   # go there and hold, e.g. inside the entrance
bin/dfctl military.kill squad_id=SQUAD unit_id=UNIT     # or unit_ids='[1,2]'; a hostile or wild animal
bin/dfctl military.cancel_orders squad_id=SQUAD         # send them back to their routine
```

Station and kill orders warn of a DROWNING RISK when the way goes through deep water:
change the post rather than override it. Station unarmed recruits inside, never out to meet an enemy. A merchant or visitor needs
`force=true`, and killing one can start a war. Soldiers won't kill the fort's own animals.

A timid, untrained soldier runs away instead of attacking, even armed. Pick brave ones
(`units.profile`) or train them first: some Discipline is enough to hold them.

Avoid `replace=true` and never leave out `unit_ids` on presets: they wipe labors or
change everybody. Never turn `MINE` off on a miner; they drop the pick.

Standing orders (the game's own automation switches):

```bash
bin/dfctl core.standing_orders brief=true                             # every order, its setting and choices
bin/dfctl core.set_standing_order name=auto_collect_webs setting=off  # keep off: it sends civilians into danger
```

### Marksdwarves

**Never the first squad.** The first is melee (axes or swords; war hammers if the
metal is poor). Add crossbows as a second squad once that one is armed.

**1. Make the gear** (`industry.md`, "Archery"): per soldier a crossbow, a quiver and
at least 3 bolt jobs (`make wooden bolts`, 25 a stack). One stack is soon spent.

**2. Form the squad,** in this order:

```bash
bin/dfctl nobles.assign position=MILITIA_CAPTAIN unit_id=UNIT     # its leader; no leader, no bolts
bin/dfctl military.squad_create name="Bolts"                      # note the squad id
bin/dfctl military.assign squad_id=SQUAD unit_id=UNIT             # each other member
bin/dfctl military.set_uniform squad_id=SQUAD template_id=2 weapon_subtype=crossbow   # AFTER the members
bin/dfctl military.set_ammo squad_id=SQUAD amount=250 material=any   # one line: train and fight with it
```

- Members must not have `MINE`, `CUTWOOD` or `HUNT`: their tool keeps the crossbow out
  of their hands.
- `set_uniform` equips only members already in the squad, with gear that already
  exists. **Run it again** after adding a member or making more crossbows or quivers.
- With metal bolts, save them for fighting: `material=wood combat=false`, then
  `material=metal training=false add=true`. With no metal bolts, don't do this: the
  squad would have nothing to fight with.

**3. Train:**

```bash
bin/dfctl zone.create type=Barracks x=X y=Y z=Z width=5 height=5  # training needs this, not just a range
bin/dfctl build.furniture type=ArcheryTarget x=X+6 y=Y z=Z
bin/dfctl zone.create type=ArcheryRange x=X y=Y z=Z width=7 height=1 shoot_from=left   # targets on the far side
bin/dfctl military.assign_barracks squad_id=SQUAD building_id=BARRACKS train=true
bin/dfctl military.assign_barracks squad_id=SQUAD building_id=RANGE train=true
bin/dfctl military.set_routine squad_id=SQUAD routine=constant_training
```

**4. Ready?** In `military.squads` every member's `weapon` slot has something `assigned`,
and the ammo line's `assigned` (stacks) is at least one per member.

**5. Put them in a pillbox or tower,** built before you need it, covering the entrance.
In the open they get caught by melee attackers and die; use them there only if you
must. A pillbox is closed on every side, with fortifications towards the enemy and its
only way in from inside the fort. **Fortifications are mandatory:** without
them it doesn't work, since a plain wall blocks their shots and an opening lets
attackers in. Underground, a pillbox is a firing gallery:

```text
hall (enemies walk here)    . . . . . . .
firing wall                 # F F F F F #     F = fortification
gallery, 1 wide             # . . . . . S     S = stair down from inside the fort
                            # # # # # # #     solid ground all round
```

- Dig it in solid ground. Soldiers stationed at a tile spread a few tiles around it,
  walls or not; solid ground leaves them nowhere else to stand.
- The wall: leave it as stone and `designate.rect mode=smooth`, then
  `mode=fortification`; in soil, dig it out and `build.construction type=Fortification`.
- The hall must not lead into the gallery, or attackers walk round to them.
- Make it as long as the squad is big.
- Draw it as a plan and turns finish it: `.` for the hall and gallery, `F` for the
  firing wall between them, `W` to close any gap.
- Above ground (not yet tried): a tower or walled box of `build.construction` walls
  with fortifications facing out, a floor overhead against fliers, and stairs up from
  inside.

**6. In a fight:**

- `military.station squad_id=SQUAD x=X y=Y z=Z` on the middle of the gallery, early:
  they have to walk there. Check where each is (`units.detail`): a new soldier must
  stand against the fortification to shoot through it, and one may end up elsewhere.
- Don't use `military.kill` from cover: it sends them after the target.
- **Watch the bolts.** Out of them, soldiers leave the post, and green ones flee. Have
  the stock made beforehand; don't count on resupply mid-fight.
- Afterwards `military.cancel_orders`.

**Hunters** need the same crossbow, quiver and bolts, take bolts first (`hunter_ammo` in
`military.squads`), and don't hunt without them.

**Fortifications** elsewhere: `designate.rect mode=smooth` on a natural stone wall,
wait until it is smoothed, then `mode=fortification`. Or `build.construction type=Fortification`.

Animals:

```bash
bin/dfctl units.animals                              # species, sex, age, pet, uses, pasture; counts by species
bin/dfctl zone.create type=Pen x=X y=Y z=Z width=10 height=10      # a pasture, on grass
bin/dfctl zone.assign_animal id=ZONE unit_ids='[1,2,3]'            # caged ones are let out; without id= it takes them out
bin/dfctl units.set_slaughter unit_ids='[4]'                       # enabled=false to unmark
bin/dfctl units.set_gelding unit_ids='[5]'                         # stops a male breeding; enabled=false
bin/dfctl units.set_training unit_ids='[6]' train=war              # or hunting, none
bin/dfctl units.set_adoption unit_ids='[7]'                        # let a dwarf adopt it; enabled=false
```

A zone that is switched off is not used: `zone.set_active all=true`. Grazers need grass or
they starve, so always make a pasture bigger than they seem to need: they must not eat it
faster than it grows back. Enlarge it as the herd grows. Keep a breeding pair or two of a species (one male is
enough for many females) and butcher surplus males; a Butchers workshop does the work.
`units.animals` shows each one's `uses` (grazer, milk, eggs), marks and `trainable`.
What to build for milk, wool and eggs: `industry.md`, "Animals".

```bash
bin/dfctl fort.attention brief=true              # wounded, petitions, squad size, unarmed soldiers, loose artifacts, open alerts
bin/dfctl petitions.list brief=true              # who is asking for what
bin/dfctl petitions.answer_ui id=N answer=approve   # or answer=deny
```

`fort.attention` is already in the turn report. Approving a residency adds a
**resident**, not a citizen: they count in the population and use food and drink,
but can't join squads or own rooms, and need no bedroom (they may ask for
citizenship years later).
Approve for the skills or the tavern, not for soldiers. Approving a temple or
guildhall promises to build it.

## Kitchen

```bash
bin/dfctl kitchen.list brief=true                      # what may be cooked, and which give seeds
bin/dfctl kitchen.set_cooking what=crops cook=false    # or seeds, drinks, or a name
```

Eating a crop raw or brewing it leaves a seed; cooking it does not. It covers what is in
stock, so run it again when a new kind of crop arrives (the turn report says so).

## The outpost liaison

A liaison from your civilization usually comes with the autumn dwarf caravan
and waits for your leader. When they are ready the game shows a DIPLOMACY box,
and nothing more happens until it is opened.

Why bother: it is the one chance to shape **next year's** caravan.

- **Requests** encourage future caravans to prioritize items the fort needs, in
  exchange for a high markup on what you asked for. Ask for what the fort cannot
  make or gather itself (bars with no ore, an anvil if you have none, wood with no trees, cloth,
  leather, drink, pets and livestock), not for things you already have.
- Requests are by category and cover every kind in it. `Wood` is every log,
  `Bars` every metal, `Fuel` wood, charcoal, coke and coal stone, `Food` meat,
  fish, cheese, eggs and plants (drink is its own, `Drinks`), `Cloth` all cloth
  and thread, `Clothing` garments, `Armor` and `Weapons` all of theirs. `Anvils`
  and `Picks` stand alone: losing them stops the forges or the digging.
  Categories can overlap; the latest request for an item wins.
  `diplomacy.status` lists them.
- **What they want** is the other half: `diplomacy.finish_ui` returns the goods
  they will pay extra for next year. Making those gets more for each trade.

```sh
bin/dfctl diplomacy.status                      # is one waiting, what is requested
bin/dfctl diplomacy.meet_ui                     # open the box, read up to the request page
bin/dfctl diplomacy.request category=Wood               # priority 4; priority=0 removes
bin/dfctl diplomacy.items category=Cloth                # what a category covers
bin/dfctl diplomacy.finish_ui                   # done: what was requested and what they want
```

With `bin/df-fixtures on`, a waiting meeting or a guildhall request is saved to
`test-fixture-saves/` for the tests (a few at most); expect a short pause.
Never load one over the real fort.

**Becoming a barony** (the liaison offers it) brings more trade wagons, and a noble or two
who will want fine rooms and issue mandates. Choose a baron whose preferences are few and
cheap to meet, or who has none. Good: likes wooden things, on a forest map. Bad: likes
anvils (a fort needs few, and they cost bars better used elsewhere). Worst: likes things
the fort cannot make or get at all.
The best baron wants for nothing, is compassionate and cares about others, is highly
socially aware and stays happy. Avoid anyone prone to depression, and soldiers.
**Never put any noble in the military**, barons included.

```sh
bin/dfctl diplomacy.offer_ui answer=accept      # or decline, once meet_ui reports an offer
bin/dfctl diplomacy.candidates                  # who could be chosen, the least demanding first
bin/dfctl diplomacy.elevate_ui unit_id=N        # then requests and finish_ui as usual
```

The title is announced some weeks later; `nobles.list` then shows the baron, whose rooms
`nobles.demands` lists with the other nobles'.

Requests can only be set while the request page is open.

## The dead

Each dead dwarf needs a coffin in a tomb zone of their own (`zone.create type=Tomb` over
that one coffin), or an engraved slab that has been built. Otherwise
they can rise as a ghost. The turn report lists who is waiting.

```sh
bin/dfctl memorial.list
bin/dfctl memorial.engrave unit_id=N          # needs a blank slab, a manager and a Craftsdwarfs
bin/dfctl build.furniture type=Slab item_id=ITEM x= y= z=   # once it is engraved
```

## Nobles, petitions and room value

```bash
bin/dfctl nobles.demands                     # mandates, item demands, rooms required
bin/dfctl nobles.rooms_ui unit_id=UNIT       # each room's value, the value needed, furniture pending
bin/dfctl zone.locations                     # temples, guildhalls, taverns: value and staff
bin/dfctl zone.assign_role location=ID role=TAVERN_KEEPER unit_id=UNIT
bin/dfctl petitions.list                     # asking, and promised but not yet provided
```

**Room value** comes from what is in the room and how fine it is. To raise it: add more
furniture (statues, cabinets, chests, extra tables and chairs), use better materials and
better craftsdwarves, smooth and engrave walls and floor, or make the room larger. Room
levels run from "Meager" up; `nobles.rooms_ui` says what each has and needs.

**Give temples, guildhalls, taverns and the like far more space than they need now.** The
value asked of them rises a lot as they grow, and it takes floor space to hold the furniture
that provides it. Room to expand costs little to dig early and is hard to add once the
neighbouring rooms are built.

**Nobles.** A position may require an office, bedroom, dining room or tomb of a given
level. A **mandate** orders items made, or forbids exporting them, within a time limit;
a **demand** is for an item in their rooms. Ignoring them makes the noble unhappy and a
failed mandate can get dwarves punished. Make the items early (`workorder.add`).

**Petitions: know what you promise before approving.**

| Petition | Approving means | Done when |
| --- | --- | --- |
| Residency | A visitor joins the fort | At once |
| Temple or guildhall | Build it and reach its value (2,000; 10,000 for a grand one; more on a hard economy), within about a year. A temple is only counted once its priesthood is recognized (`zone.assign_priest`). | `petitions.list` gives `missing` for each promise |
| Priest or other post | Appoint a member to that position | The post is filled |

For a temple or guildhall: dig a room, `zone.create type=MeetingHall location=temple petition=ID`
(the id dedicates it to the god they asked for), or `location=guildhall profession=...` with
the petition's `profession_hall`. Then furnish until `zone.locations` shows the value. Deny what you
cannot build.

A guild that petitions again for a hall you already have was probably never told of it
(halls made by an older `zone.create`): run `zone.link_guildhalls` instead of denying.

`zone.assign_role` fills a location's post: TAVERN_KEEPER, SCHOLAR, SCRIBE, and in a
hospital (once there is a chief medical dwarf) DOCTOR, DIAGNOSTICIAN, SURGEON or
BONE_DOCTOR. A hospital needs a DOCTOR (or all three specialists); the chief medical
dwarf is not one. A dwarf holds one such post at a time. Performers are the exception:
`zone.assign_role_ui ... role=PERFORMER`.

**Artifacts on display:** an unplaced artifact can be stolen. Artifact furniture is
built like any other. Anything else goes on a pedestal, which takes one stone, wood or
metal (a display case also needs a glass or gem window):

```bash
bin/dfctl workorder.add job=MakeTool item_subtype=ITEM_TOOL_PEDESTAL material=INORGANIC
bin/dfctl build.furniture type=DisplayFurniture x=X y=Y z=Z
bin/dfctl build.display id=PEDESTAL item_id=ITEM    # ids: fort.attention, build.list
```

Time passes while a dwarf carries it over. `assigned=false` takes it off again.

**Priests:** `zone.assign_priest location=ID unit_id=UNIT` recognizes the priesthood and
appoints an adult follower of the temple's religion. It needs a temple dedicated to a religion, worth 2,000 (a
shrine is not enough), with 10 worshippers; `zone.locations` shows the religion, members
and priests. Precious-metal statues (gold, platinum) and artifacts on display reach the
value with far fewer pieces than ordinary furniture. The game recounts the value only
every week or so.

`replace=true` puts someone else in a filled post. A temple complex (worth 10,000) can also
have a high priest: `zone.recognize_high_priest_ui location=ID` creates the post, and the game
moves a seated priest up into it. After that, `zone.assign_priest ... post=high_priest`
chooses the holder.

**Founding a temple to a chosen faith:** `zone.religions` lists what citizens follow and how
many follow each. Pass `religion=ID` or `deity=ID` to `zone.create ... location=temple`;
without either, the temple is open to all. Only a temple to a religion can have priests, so
pick the religion with the most followers (10 are needed).

## Defense and depot

```bash
bin/dfctl build.bridge x=X y=Y z=Z width=3 height=1 direction=up
bin/dfctl build.trap type=Lever x=X y=Y z=Z name="Entry Bridge Lever"
bin/dfctl build.link_lever lever_id=LEVER target_id=BRIDGE    # both built, 2 mechanisms spare; a dwarf does it
bin/dfctl build.pull_lever id=LEVER to=raise              # or to=lower; nothing is pulled if already so
bin/dfctl fort.lockdown x=X y=Y z=Z                       # under attack: alert, raise bridges, post squads
bin/dfctl fort.readiness                                  # gaps in the defences
bin/dfctl fort.design_secure x=X y=Y z=Z                  # IF bridges were up, could anything walk in?
bin/dfctl build.lock_door id=DOOR locked=true            # instant
bin/dfctl build.screw_pump x=X y=Y z=Z from=north        # read troubleshooting.md "Flooding" first
bin/dfctl build.pump id=PUMP manual=true                 # plan where the water goes; false stops
bin/dfctl build.construction type=ReinforcedWall x=X y=Y z=Z    # 2 blocks + 1 IRON bar (material= other metal)
bin/dfctl build.trade_depot x=X y=Y z=Z            # 5x5 of clear floor
bin/dfctl world.depot_access                           # want wagons: true
# a lowered bridge does not block wagons (it can even be their way across); a raised one can
```

**Wild animals are not a siege.** Agitated animals are listed apart, with how near
they are. Keep work away from them and post a squad if they come close; don't raise
bridges and shut your own dwarves out.

**Under attack.** The turn report shows UNDER ATTACK: enemies, which can reach a
lever, whether each bridge is UP or DOWN, the alert and the squads.

1. `fort.lockdown x=X y=Y z=Z`, the post being inside, behind the bridge.
2. `wait days=0.5`, then repeat it until every bridge is UP. A lever that would catch
   or shut out anyone waits; `force=true risk_units=N` seals anyway at their cost.
3. Keep the alert on and ill-equipped soldiers behind the bridge until no enemy is in
   sight. Flyers ignore bridges: post soldiers where they would come down.
4. Afterwards: `build.pull_lever id=L to=lower`, end the alert, treat the wounded,
   bury the dead, and run `fort.readiness`.

**Bridges kill.** `build.pull_lever` refuses to raise one while a dwarf is on or
beside it, or would be shut away from the lever; wait or move them. Overriding takes
`force=true risk_units=N`, N being how many units the refusal lists.

**Check the design** with `fort.design_secure`, giving a tile inside (beside the stairs).
It does not say the fort is sealed now: `bridges_now` shows which bridges are up. It
treats every lever-linked bridge as raised (`assume_raised=[ids]` picks others, `[]` none),
shows the `way_in` as the points where it turns, and says which levers are `inside`
and how many `steps` away. It only knows walking over seen tiles: flyers, climbers,
swimmers and door breakers can still get in.

**Custom work details** let a smith, brewer or other craft be specialized:

```bash
bin/dfctl units.create_work_detail name=Smiths labors='["FORGE_WEAPON","FORGE_ARMOR"]'
bin/dfctl units.assign_work_detail detail=Smiths unit_id=UNIT
bin/dfctl units.set_dedicated unit_id=UNIT               # now they only smith
bin/dfctl units.set_work_detail_labors detail=Smiths labors='["FORGE_WEAPON"]'
bin/dfctl units.delete_work_detail detail=Smiths         # release specialized dwarves first
```

Civilian-alert burrow (keep **nobody assigned** to it; add new safe rooms as the fort grows):

```bash
bin/dfctl burrow.create name="Safe"
bin/dfctl burrow.add_rect name="Safe" x1=X1 y1=Y1 z1=Z x2=X2 y2=Y2 z2=Z   # add=false removes
bin/dfctl burrow.civalert name="Safe" enabled=true        # register for civilian alerts
bin/dfctl burrow.civalert active=true                     # sound alarm; active=false clears
bin/dfctl burrow.list
```

## Your own design: draw it, check it, build it

For rooms, or a whole entrance. Draw one level as text, anchored at the drawing's top-left
tile, in a file such as `notes/hall.json`:

```json
{"name": "hall", "x": 105, "y": 93, "z": 161,
 "rows": ["#######",
          "..1...a",
          "#######"]}
```

| Draw | For |
| --- | --- |
| `.` | floor to dig |
| `>` `<` `X` | stairs down, up, both |
| `^` | a ramp already there, kept |
| `#` or space | left alone |
| `1`-`4` | a drawbridge (a filled rectangle); `a`-`d` the lever that pulls it |
| `L` | a lever not linked yet |
| `M` | trade depot, a 5x5 block |
| `W` | a wall: built on open floor; rock already there counts |
| `F` | a fortification: carved from stone that is there, else built (soil is dug out first) |
| `B` `D` `A` `C` `N` `O` `K` | bed, door, table, chair, cabinet, chest, coffin |

```bash
bin/dfctl --file notes/hall.json plan.check    # faults first; fix the drawing (does not save)
bin/dfctl --file notes/hall.json plan.apply    # saves the plan, marks the digging, places what it can
bin/dfctl plan.drop name=hall                  # give it up; turns stop carrying it on
bin/dfctl plan.check name=hall                 # look again: tree roots only show once dug
```

`plan.check` faults walls that would close in a space with no way out, and notes digging
that nothing leads to (this level only). `W` and `F` are started after the drawing's digging, and need logs, blocks or boulders
where they are built. `walls_left` in `plan.check` counts them. `world.map` draws
workshops and furnaces as `W` and `F`: blank them out of a copied map.

`turn.py` does not take `--file`: run `bin/dfctl --file notes/hall.json plan.apply` once
outside `turn.py` to save and start the drawing. After that, `turn.py` carries every
unfinished plan on as time passes and lists it under UNFINISHED. To wait for a saved plan
inside `turn.py`: `hall = plan.apply name=hall`, then `wait days=N for=$hall`. Turns never
re-mark digging: if marks were cancelled (damp stone), look first, then run
`plan.apply name=hall` yourself.

### Bedrooms

A bedroom must be one dwarf's own, with a bed and a door, away from digging and tree
cutting. A chest or cabinet raises its value. The rest is your design. **Suggestions,
to adapt or ignore:** rows off a corridor; small clusters around a stairwell; a ring
around a dining hall on the level above or below; a few larger rooms for nobles.
Dwarves have favourite materials, a distant second concern that is rarely worth
following except for nobles.

**Smooth the stone first** (a choice, not a rule). Once a room is dug, and before its
furniture goes in, `designate.rect mode=smooth` its floor and walls: the room is worth
more and pleasanter, but takes longer to be ready. Only natural stone can be smoothed,
not soil or built walls, so dig bedrooms in a stone layer if you mean to. Worth it when
beds are not short.

**Engraving** (`mode=engrave`, on smoothed stone) adds more, and its quality follows the
engraver's skill, so give it to a skilled one, trained or arrived with the migrants. To
train one, have them smooth and then engrave walls and floor you have no other use for,
such as mined-out stone galleries. Engravings add to fort wealth wherever they are, and
wealth draws attackers: keep the army in step.

One worked example, ten rooms along a corridor, each bed, chest, door. Dig stairs down
to the corridor's level first, next to one end of it:

```json
{"name": "bedrooms", "x": 40, "y": 50, "z": 161,
 "rows": ["B#B#B#B#B",
          "O#O#O#O#O",
          "D#D#D#D#D",
          ".........",
          "D#D#D#D#D",
          "O#O#O#O#O",
          "B#B#B#B#B"]}
```

`plan.apply` queues one-off manager orders for furniture and mechanisms the fort is short of
(`order=false` to stop that), so it needs a manager and the workshops it names. A bed that is
alone in a room with a door gets its Bedroom zone once built; beds sharing a room don't.

Buildings are placed before their materials exist, and wait for them. A bridge one tile
deep rises north, or east if it is tall; choose with `"raise": {"1": "west"}`. Tree roots
underground mean felling the trees above, which can leave holes in the ceiling: check again
afterwards. The seal and wagon checks look at this level only.

## Trade

`bin/dfctl trade.status` says where things stand and gives the **next step**. In order:

```bash
bin/dfctl nobles.assign position=BROKER unit_id=UNIT   # once; pick someone not busy
bin/dfctl trade.goods brief=true                       # what you can sell, dearest first
bin/dfctl trade.haul goods=crafts                      # or type=SMALLGEM (cut gems), or ids=[1,2]; value=2000 stops there
bin/dfctl trade.call_broker                            # then let a day or two pass
bin/dfctl trade.open_ui                                   # once trade.status says broker_at_depot: true
bin/dfctl trade.list side=theirs brief=true limit=500  # their goods; side=ours for yours; type=BAR narrows
bin/dfctl trade.list side=theirs type=CAGE             # their animals: species, sex, uses
bin/dfctl trade.offer_ui buy=FOOD,CLOTH,SEEDS dry_run=true   # their types, most wanted first
bin/dfctl trade.offer_ui buy=FOOD,CLOTH,SEEDS pay=1.5        # buys what our goods can pay for
bin/dfctl trade.offer_ui give=[101,102] take=[2001]       # or pick ids from trade.list
bin/dfctl trade.close_ui                                  # when done
```

- Buy egg layers (`eggs` in `uses`) if the fort has no hens, and the missing sex of a
  species you want to breed (`industry.md`, "Egg layers", "Breeding for meat").
- `trade.offer_ui` answers `accepted`, `refused` or `counter_offer`. Offer goods worth
  about **1.5 times** what you take.
- After a `counter_offer`: `trade.offer_ui accept=true` takes it (they asked for the ids
  in `they_also_want`), or send a different offer.
- Do these as soon as the caravan arrives: it leaves after some weeks.
- `bin/dfctl ui.dismiss_popup` reads and closes a full-screen message.

## Pause, save, clear

```bash
bin/dfctl core.pause
bin/dfctl --wait core.save
bin/dfctl core.clear_announcements ids='[NOTICE]'
bin/dfctl ui.press key=LEAVESCREEN     # close a panel that blocks pulsing or saving
```

Let time pass with `turn.py`, not `core.pulse`: a raw pulse skips every "cancels"
notice, even "Interrupted by Goblin". One day is 1200 ticks, about 6 seconds.

## Ready-made turns

Fill in your coordinates and ids (do the sums: `X+2` is not valid input), then
send as one call. Combine freely.

Dig a room, then furnish it:

```
room = designate.rect mode=mine x=X y=Y z=Z width=6 height=5 priority=3
wait days=4 for=$room
zone.create type=Dormitory x=X y=Y z=Z width=6 height=5
build.furniture type=Bed x=X y=Y z=Z
build.furniture type=Bed x=X+2 y=Y z=Z
```

**Stairs.** Dig `updownstair`; through rock you can keep going down for ever. Only the
top, on the surface, is a `downstair`. (A plain `upstair` can't be extended, and is
only needed when *building* stairs up into open air.) One command marks a whole column.

**Go deeper for stone** (tested). The top levels are often soil. `X Y` is the top tile
of your stairs and `Z` the surface level:

```
world.aquifer action=drain all=true
s = designate.rect mode=updownstair x1=X y1=Y z1=Z-6 x2=X y2=Y+1 z2=Z-2 priority=1
wait days=4 for=$s
```

Then dig a room beside the stairs at a lower level (`room = designate.rect mode=mine ...`)
and check `items.list type=BOULDER`. No boulders means it is still soil: go lower.

**Water:** `world.aquifer action=list all=true` shows what is left, by level. A dig
that warns `AQUIFER` holds time: drain, and resend the waits.

**A new fort: the first three turns.** Run `bin/dfctl units.list` for a dwarf's
`position` (x, y, z). `Z-1` is one level down. Do the sums yourself and type numbers.

First add a second miner (there are spare picks). Pick someone with no farming,
wood or other key skill from `bin/dfctl units.roster`, then:
`bin/dfctl units.assign_work_detail detail=Miners unit_id=UNIT`

**Plan the entrance before you dig anything.** The stairwell goes at its inner end,
and a stairwell dug first cannot be moved. The layout is your choice; it must:

- go down from the surface by a ramp 3 wide (wagons cannot use stairs);
- run underground, 3 wide, as the only way in, with length enough to add a
  drawbridge and traps later (`curriculum.md`, Stage 2);
- hold the 5x5 trade depot inside;
- put the stairwell behind the depot, with room beyond it for the fort.

Some ideas. Take one, change it or do better, and fit it to the ground you have:

- **Straight:** ramp, a tunnel about 10 long, the depot as a hall, stairs just past
  it. Quickest to dig (tried: wagons get in).
- **Dog-leg:** turn the tunnel once or twice, so attackers cannot shoot down it and
  the turn can take traps.
- **Gatehouse:** a room beside the tunnel near the way in, for a barracks or ambush.
- **Long haul:** widen the tunnel to 5 where a general stockpile can sit beside it.

Say in `notes/PLAYTEST.md` which you chose and why.

How the digging works: `designate.rect mode=channel` on surface tiles (`z=Z`)
removes their floor and leaves a ramp on the level below. Dig the rest at `Z-1`,
with `designate.rect` or your own drawing (`plan.check`, `plan.apply`: see "Your
own design"). A dig can only be marked once something dug or open touches it,
hence the order: ramp, tunnel, stairs, rooms.

**Only if the site is very hostile** (enemies or dangerous beasts already about):
dig stairs straight down as a temporary way in, get everyone below, then build the
real entrance and seal the temporary one (`build.construction type=Floor`).

Turn 1 (run with `--days 0`): wood, then the entrance. Hunting and fishing are turned off because those
dwarves wander outside alone, and web collection because it sends them into danger. Draining every aquifer first (allowed) means no dig
can flood; surface water stays. Replace each `...` with your own design; `X Y` is
then the top tile of your stairs, at `Z-1`.

```
world.aquifer action=drain all=true
units.set_work_detail_mode detail=Hunters mode=NobodyDoesThis
units.set_work_detail_mode detail=Fisherdwarves mode=NobodyDoesThis
core.set_standing_order name=auto_collect_webs setting=off
build.remove id=0
designate.trees count=10
ramp = designate.rect mode=channel x=... y=... z=Z width=... height=... priority=1
wait days=3 for=$ramp
tunnel = designate.rect mode=mine x=... y=... z=Z-1 width=... height=... priority=1
wait days=4 for=$tunnel
stairs = designate.rect mode=updownstair x=X y=Y z=Z-1 width=1 height=2 priority=1
wait days=3 for=$stairs
room = designate.rect mode=mine x=X+1 y=Y-3 z=Z-1 width=7 height=7 priority=2
wait days=4 for=$room
```

Once the depot's 5x5 is dug out (not just marked), `build.trade_depot x=.. y=.. z=Z-1`
at its top-left tile, then check `world.depot_access` says `wagons: true`.

Turns 1 and 2 have several `for=` waits and may hit the per-call wall-time limit if
digging takes long: pass `--days 0` and resend whatever `turn.py` lists under `NOT DONE`.
The room positions in turns 2 and 3 assume the fort spreads east of the stairs; move them
to suit your design.

Turn 2 (run with `--days 0`): farm (needs soil), still, carpenter, storage, dormitory dig. A workshop
queue holds 10 jobs; `add_job` queues what fits and reports `queue=N/10`. Barrels come before brewing: the starting ones are full.

```
plot = build.farm_plot x=X+1 y=Y-3 z=Z-1 width=3 height=3
still = build.workshop type=Still x=X+5 y=Y-3 z=Z-1
carp = build.workshop type=Carpenters x=X+1 y=Y+1 z=Z-1
stockpile.create x=X+5 y=Y+1 z=Z-1 width=3 height=3 categories='["all"]'
dorm = designate.rect mode=mine x=X+1 y=Y+4 z=Z-1 width=7 height=5 priority=3
wait days=4 for=$plot
build.farm_set_crop id=$plot crop="plump helmet"
wait days=4 for=$carp
workshop.add_job building_id=$carp job="make barrel" count=3
workshop.add_job building_id=$carp job="construct bed" count=7
wait days=4 for=$dorm
```

Turn 3 (run with `--days 0`): beds and drink. `STILL` is the still's id from turn 2.
Any bed still being crafted will fail placement and appear under `NOT DONE`—resend those
lines next turn, and queue an 8th bed for a spare.

```
wait days=2
zone.create type=Dormitory x=X+1 y=Y+4 z=Z-1 width=7 height=5
build.furniture type=Bed x=X+1 y=Y+5 z=Z-1
build.furniture type=Bed x=X+3 y=Y+5 z=Z-1
build.furniture type=Bed x=X+5 y=Y+5 z=Z-1
build.furniture type=Bed x=X+7 y=Y+5 z=Z-1
build.furniture type=Bed x=X+1 y=Y+7 z=Z-1
build.furniture type=Bed x=X+3 y=Y+7 z=Z-1
build.furniture type=Bed x=X+5 y=Y+7 z=Z-1
workshop.add_job building_id=STILL job="brew drink from plant" count=3
```

If a step fails or warns `damp stone`, there is water in that layer: see
"Nobody is digging" in `troubleshooting.md`.

Keep everyone busy:

```
workshop.add_job building_id=BLD job="make rock crafts" count=5
designate.gather count=30
designate.trees count=5
designate.rect mode=mine x=X2 y=Y2 z=Z width=10 height=10 priority=7
```
