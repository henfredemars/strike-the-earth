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

**Gaps (no command yet):** fishing and hunting areas, brewing restrictions,
stone-use permissions.

**Order of effort:** drink and food, then beds and furniture, then trade goods and
traps, then cloth, then metal. Metal needs ore and fuel, so it comes late.
