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
| Traps, levers, bridge links | mine stone -> `Mechanics` `construct mechanisms` |
| Cloth | farm pig tails -> `Farmers` `process plants` -> `Loom` `weave plant thread cloth` -> `Clothiers` `Make cloth shirt`, `Make cloth trousers`, `Make pair of cloth shoes`, `Make cloth bag` |
| Leather | animal hide -> `Tanners` `tan a hide` -> `Leatherworks` `construct backpack`, `construct quiver`, `construct waterskin` |
| Fuel | wood -> `WoodFurnace` `make charcoal` (or `Smelter` `make coke from lignite` / `make coke from bituminous coal`) |
| Metal bars | ore + fuel -> `Smelter` `smelt hematite` (and other `smelt ...` jobs) |
| Weapons, armour | bars + fuel -> `MetalsmithsForge`. Job names depend on your bars: read `workshop.list_jobs` once you have some. |

**Buy what you can't make** (anvil first): see the Trade section of `commands.md`.

**Butchering & kitchen controls:** mark surplus animals with `units.set_slaughter`
(needs a `Butchers` workshop), and keep seeds out of meals with `kitchen.set_cooking`
(both in `commands.md`).

## Animals

| You want | Needs |
| --- | --- |
| Meat, hide, bone | `units.set_slaughter` -> `Butchers` (by itself) -> `Tanners` `tan a hide` |
| Cheese | an adult female milker and an empty bucket: `Farmers` `milk creature`, then `make cheese` |
| Yarn | a shearable animal: `Farmers` `shear creature`, `spin thread` -> `Loom` `weave yarn cloth` |
| Eggs | `build.furniture type=NestBox` inside the pasture of an egg layer. To hatch eggs, keep a male and forbid them (`items.set_flag`) |
| Honey, wax | make a hive, then `build.furniture type=Hive` outdoors. A beekeeper (`BEEKEEPING`) fills it from a wild honey bee colony, if the map has one (untested) |

- Nest boxes and hives: `Craftsdwarfs` `make rock nest box`, `make rock hive`.
- Cages and animal traps: `Carpenters` `make cage`, `make animal trap`.
- Labors: `MILK`, `MAKE_CHEESE`, `SHEARER`, `SPINNER`, `BUTCHER`, `TANNER`, `ANIMALTRAIN`.
- Milking can be a repeating manager order: `workorder.add job=MilkCreature frequency=Daily`.

## Glass

Glass makes furniture, windows, pots and traps from sand, for a fort short of stone or wood.

1. **Find sand:** `world.scan find=sand x=X y=Y z=Z radius=50`. Not every site has any;
   without it there is no green or clear glass. Look on the soil levels you dig through.
2. `zone.create type=SandCollection` on it.
3. **Bags**, empty: `Clothiers` `Make cloth bag`, or `Leatherworks` `construct leather bag`.
4. `build.workshop type=GlassFurnace` (fire-safe stone). It burns charcoal or coke;
   `MagmaGlassFurnace` needs none.
5. At the furnace: `collect sand`, then `make green glass door` (also `blocks`, `table`,
   `throne`, `chest`, `cabinet`, `statue`, `window`, `goblet`, `large pot`, `cage`,
   `corkscrew`, `serrated disc`..., see `workshop.list_jobs`). `make raw green glass` is for gem cutting.

Clear glass also needs pearlash (made from wood ash, or traded for). Crystal glass
needs rough rock crystal and pearlash, no sand.

## Archery

| You want | Chain |
| --- | --- |
| Wooden bolts | `Craftsdwarfs` `make wooden bolts` (training) |
| Bone bolts | butcher an animal -> `Craftsdwarfs` `make bone bolts` |
| Metal bolts | `workorder.add job=MakeAmmo item_subtype=ITEM_AMMO_BOLTS material=INORGANIC:IRON` |
| Crossbows | `Bowyers` `make wooden crossbow` or `make bone crossbow`; metal by `workorder.add job=MakeWeapon item_subtype=ITEM_WEAPON_CROSSBOW` |
| Quivers | `Leatherworks` `construct quiver` |

Arming and training them: `commands.md`, "Marksdwarves and hunters".

**Gaps (no command yet):** fishing areas, putting animals in cages or chains, brewing restrictions,
stone-use permissions.

**Order of effort:** drink and food, then beds and furniture, then trade goods and
traps, then cloth, then metal. Metal needs ore and fuel, so it comes late.
