# Industry chains

What feeds what, with the exact names `dfctl` takes. Build with
`build.workshop type=TYPE`, then `workshop.add_job building_id=ID job="NAME"`.
A job being listed does not mean you have the material: build the chain from the left.

**Placement:** put each workshop close to the stockpile it draws from. Most lost
time in a fort is walking.

| You want | Chain: `TYPE` then `job=` |
| --- | --- |
| Drink | farm plot -> `Still` `brew drink from plant`. Needs an empty barrel or pot. |
| Better meals | `Kitchen` `prepare fine meal`. Cooking can use up plants and drink you meant to keep; watch stocks. |
| Wood goods | cut trees -> `Carpenters`: `construct bed`, `make barrel`, `construct bin`, `make bucket`, `construct splint`, `construct crutch`, `make wooden shield`, `make wooden training axe` |
| Stone goods | mine stone -> `Masons`: `construct door`, `construct table`, `construct throne`, `construct chest`, `construct cabinet`, `construct coffin`, `construct blocks`, `construct weapon rack`, `construct armor stand` |
| Trade goods | mine stone -> `Craftsdwarfs` `make rock crafts` -> `trade.haul goods=crafts` when a caravan is here |
| Cut gems | rough gems (from mining) -> `Jewelers` `cut gems`, labor `CUT_GEM`. Cheap to start and light to trade: `trade.haul type=SMALLGEM`. `encrust ... with gems` (setting) adds value to goods and furniture. A skilled setter can greatly raise export value (cut gems have no quality of their own). To train one first, `polish stones` (spare stone, nearly worthless) and set those into goods, then enable `ENCRUST_GEM` only on your best for real gems |
| Traps, levers, bridge links | mine stone -> `Mechanics` `construct mechanisms` |
| Cloth | farm pig tails -> `Farmers` `process plants` -> `Loom` `weave plant thread cloth` -> `Clothiers` `Make cloth shirt`, `Make cloth trousers`, `Make pair of cloth shoes`, `Make cloth bag` |
| Leather | animal hide -> `Tanners` `tan a hide` -> `Leatherworks` `construct backpack`, `construct quiver`, `construct waterskin` |
| Fuel | wood -> `WoodFurnace` `make charcoal` (or `Smelter` `make coke from lignite` / `make coke from bituminous coal`) |
| Metal bars | ore + fuel -> `Smelter` `smelt hematite` (and other `smelt ...` jobs) |
| Weapons, armour | bars + fuel -> `MetalsmithsForge`. Job names depend on your bars: read `workshop.list_jobs` once you have some. |

**What to export:** rock crafts are among the best, as stone is nearly free, but not
the only choice. Sell any real surplus: mechanisms, goblets, cloth and clothes,
leather goods, cut gems, glass, wood or metal goods, and prepared meals. Ask the
liaison's wishes: requested goods fetch more. `trade.haul goods=crafts` takes only
trinkets, toys, instruments and goblets; send the rest with `type=` or `ids=`.

**Buy what the fort needs and can't make**, checking stocks first (an anvil only if you have none): see the Trade section of `commands.md`.

**Butchering & kitchen controls:** mark surplus animals with `units.set_slaughter`
(needs a `Butchers` workshop), and keep seeds out of meals with `kitchen.set_cooking`
(both in `commands.md`).

## Animals

**Why:** meat, leather, bone, milk, wool and eggs that keep coming without mining.
Start small, once farms and drink are safe.

- **Grazers** eat grass where they stand and starve without enough: horses, mules,
  donkeys, cattle, water buffalo, yaks, sheep, goats, llamas, alpacas, reindeer,
  rabbits, cavies. Pasture them on grass, bigger animals on more of it, and move them
  if it is grazed bare. Dogs, cats, pigs and poultry need no pasture to eat.
- **Underground pasture:** fungus and moss grow on muddy or soil floors once the
  caverns have been breached, and grazers can eat that.
- **Crowding** causes fights, so give a big herd a big pasture or split it.
- **A pasture is not a fence.** Animals wander or flee out of it, and each time a
  dwarf gets a job to bring them back. For the long term, wall the pasture in, and
  move animals that don't graze (dogs, pigs, poultry) into a room inside the fort.
  A door cuts down straying but animals can slip through as dwarves use it; a locked
  door holds them, and keeps dwarves out too (no command sets "keep pets out").
- **Useful for:** milk from cattle, goats, pigs and others; wool from sheep, llamas
  and alpacas; eggs from poultry; war or hunting training for dogs.
- **Breeding:** an adult male and an uncaged female of one species, in the same pasture
  so they meet. Pregnancy takes 6 months, young grow up in about a year. It stops at
  50 adults of a species, or when most of them are young. Keep many females and a
  male or two (a few males never breed); geld or butcher the rest.
- **Pets** can't be butchered. Cats pick owners by themselves, so deal with surplus
  cats early. Offer only animals you won't want to eat for adoption.
- **War dogs** fight much better than plain ones; pasture some at the entrance as guards.

| You want | Needs |
| --- | --- |
| Meat, hide, bone | `units.set_slaughter` -> `Butchers` (by itself) -> `Tanners` `tan a hide`. Hides and meat rot: keep the shops and a refuse stockpile for corpses close together |
| Cheese | an adult female milker and an empty bucket: `Farmers` `milk creature`, then `make cheese` (milk isn't drunk as it is) |
| Yarn | a shearable animal: `Farmers` `shear creature`, `spin thread` -> `Loom` `weave yarn cloth` |
| Eggs | `build.furniture type=NestBox` in the pasture, one per hen; no male needed. Cook them in a `Kitchen`. For chicks, see "Egg layers" below |
| Honey, wax | make a hive, then `build.furniture type=Hive` outdoors. A beekeeper (`BEEKEEPING`) fills it from a wild honey bee colony, if the map has one (untested) |

- Nest boxes and hives: `Craftsdwarfs` `make rock nest box`, `make wooden nest box`,
  `make rock hive`, `make wooden hive`. Stone or wood is enough: don't spend metal
  bars on them.
- Cages and animal traps: `Carpenters` `make cage`, `make animal trap`.
- Labors: `MILK`, `MAKE_CHEESE`, `SHEARER`, `SPINNER`, `BUTCHER`, `TANNER`, `ANIMALTRAIN`.
- Milking can be a repeating manager order: `workorder.add job=MilkCreature frequency=Daily`.

### Egg layers

**Worth buying.** Chickens, ducks, geese, guineafowl, peafowl and turkeys feed
themselves without pasture and keep laying: one egg cooks as well as one piece of
meat, so over time a hen gives far more food than butchering it. Turkeys lay the
biggest clutches. A few hens are enough to start; add one male for chicks.

**Getting them:** at embark; from a caravan, caged (see below); or ask the liaison
with `diplomacy.request category=Pets` (`Eggs` there means eggs as food, not birds).

**Buying from a caravan:** with the trade screen open,
`trade.list side=theirs type=CAGE`. A cage with `animal` shows its species, sex and
`uses`; `eggs` in `uses` is a hen. Buy it with `trade.offer_ui`, giving only about
1.5 times its value (hens are cheap, and a pile of goods can be refused as too heavy).
It then appears in `units.animals`, `caged`.

**Setting them up:**

1. `zone.create type=Pen`, 3x3 is enough for a few birds, somewhere safe.
2. Make nest boxes, one per hen (`Craftsdwarfs` `make rock nest box` or `make wooden nest box`), and place them
   inside the pen (`build.furniture type=NestBox`).
3. `zone.assign_animal id=PEN unit_ids=...`. Caged birds too: a dwarf carries the cage
   over and lets them out. Building or removing the cage yourself does not free them.
4. Eggs follow; in testing, within ten days (`items.list type=EGG`).
5. To eat them: have a food stockpile to haul them to and a `Kitchen` with
   `prepare fine meal` queued. Hauling can take some days.
6. Chicks need a male and eggs left alone: put the boxes in a room with a door and
   `build.lock_door` once they are laid, unlock when they hatch (untested). Forbidding
   eggs by hand is usually too late, since a turn lasts days.

### Breeding for meat

Any tame species with an adult male and female can be farmed; leather and bone come
with the meat. **Dogs** are the easy start: they need no pasture to eat.

1. `units.animals`: `by_species` counts males, females and young. No pair? Buy the
   missing sex (above).
2. Put one male and the females in one small `Pen` (`zone.assign_animal`).
3. Wait. Pregnancy takes 6 months. The young appear in `units.animals` with
   `adult: false`, in the mother's pasture.
4. When they are grown (about a year), `units.set_slaughter` the surplus; grown ones
   give far more meat. Keep the breeders, and a spare male.
5. A `Butchers` workshop does the rest. War training (dogs) is for adults too.

## Glass

**Why:** furniture, windows, large pots (they hold drink like barrels), cages and trap
parts from sand, which never runs out; also valuable trade goods and rooms. Worth it
if the site has sand, best with magma for free heat. It can't make beds, barrels or bins.

- Green glass is worth twice most stone, clear five times, crystal ten. Green is the
  easy one. It can't make querns, millstones or slabs.
- Only pure sand works (tan, yellow, white, black or red), and one tile never runs out.
  Sandy loam and loamy sand don't count.
- `collect sand` is hauling work, not glassmaking, and it ties up the furnace meanwhile.
- Each green or clear item uses up a bag of sand (and fuel, except with magma).
  The bag comes back, so a few
  bags are enough if `collect sand` is queued along with the items.
- A dwarf in a strange mood may demand raw glass: once the furnace runs, make a few.

1. **Find sand:** search whole levels, not patches: `world.scan find=sand x1=0 y1=0 z1=Z x2=191 y2=191 z2=Z`
   (a 4x4 embark; `core.status` gives the map size). Not every site has any;
   without it there is no green or clear glass. Look on the soil levels you dig through.
2. `zone.create type=SandCollection` on it.
3. **Bags**, empty: `Clothiers` `Make cloth bag`, or `Leatherworks` `construct leather bag`.
4. `build.workshop type=GlassFurnace` (fire-safe stone). It burns charcoal or coke;
   `MagmaGlassFurnace` needs none.
5. At the furnace: `collect sand`, then `make green glass door` (also `blocks`, `table`,
   `throne`, `chest`, `cabinet`, `statue`, `window`, `goblet`, `large pot`, `cage`,
   `corkscrew`, `serrated disc`..., see `workshop.list_jobs`). `make raw green glass` is for gem cutting,
   and is what a moody dwarf means by "green glass rough".

Clear glass also needs pearlash (made from wood ash, or traded for). Crystal glass
needs rough rock crystal and pearlash, no sand.

## Archery

**Why:** marksdwarves hurt enemies before they reach your soldiers, and from behind
fortifications can fight without being reached. Hunters use the same gear to bring in meat.

- A marksdwarf shoots from about 20 tiles, and clubs with the crossbow once out of
  bolts or caught in melee. So keep bolts plentiful and don't send them into the open.
- **Stock bolts before forming the squad**: the wiki reports a bug where a squad formed
  with none may never pick them up.
- **Bolts:** wood and bone are cheap, fine for practice and unarmoured animals, and
  poor against armour. Save metal bolts for real fights. A log or a bone makes a
  small stack of several bolts.
- The crossbow's material matters little for shooting.
- **Defence:** put fortifications along the approach. Station marksdwarves directly
  behind them: below "accomplished" skill they can't shoot through from further back,
  and they often don't notice enemies from there. A corridor one tile wide forces this.
- Enemies touching a fortification can shoot in, so keep them off it with a ditch or
  by raising it (height costs some range). Elite enemy archers shoot through from afar.
- Carved fortifications keep a roof; built ones need a floor above to stop fliers.
- **Hunters** go out alone and may meet something dangerous: turn `HUNT` off when the
  surface isn't safe.

| You want | Chain |
| --- | --- |
| Wooden bolts | `Craftsdwarfs` `make wooden bolts` (training) |
| Bone bolts | butcher an animal -> `Craftsdwarfs` `make bone bolts` |
| Metal bolts | `workorder.add job=MakeAmmo item_subtype=ITEM_AMMO_BOLTS material=INORGANIC:IRON` |
| Crossbows | `Bowyers` `make wooden crossbow` or `make bone crossbow`; metal by `workorder.add job=MakeWeapon item_subtype=ITEM_WEAPON_CROSSBOW` |
| Quivers | `Leatherworks` `construct quiver` |

Forming, training and fighting with them: `commands.md`, "Marksdwarves". Never the
first squad.

**Gaps (no command yet):** fishing areas, putting animals in cages or chains, brewing restrictions,
stone-use permissions.

**Order of effort:** drink and food, then beds and furniture, then trade goods and
traps, then cloth, then metal. Metal needs ore and fuel, so it comes late.
