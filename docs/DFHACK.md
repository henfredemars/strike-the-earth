# DFHack 53.18-r1 and `dfctl` internals

For changing `lua/dfctl`. **Search this with grep.** The operation list is
`bin/dfctl core.catalog`. Game rules are in `PLAYBOOK.md`.

## Validation conventions

- Fail loudly; never fall back to a default. `util.bool` returns nil for garbage,
  so use `util.bool_arg` and pass on its error. Use `util.integer`,
  `util.number`, `util.require_tile` and `util.require_rect` for bounds.
- Unknown enum or filter names are errors that list the choices.
- Destructive operations need an explicit target; empty id arrays are errors.
- A JSON `[]` arrives in Lua looking like `{}`: test array rejection with a
  non-empty array.

## Pause and time

- `ReadPauseState()` also reports paused when a panel covers the map; compare
  `df.global.pause_state`. `ESCAPE` is not a valid key; use `LEAVESCREEN`.
- Native forced-pause popups can't be dismissed with `gui.simulateInput`. Never
  run `reveal hell`, which queues several.
- `core.pulse` is asynchronous: use `--wait` or poll `core.pulse_state`. Its
  default ignore list skips every "cancels" notice, including interruptions by
  enemies; the skill's `turn.py` uses a narrower list.
- Scripted X clicks must hold the button briefly, or the game misses them.

## Designations and jobs

- Mining needs `flags.dig` and `block.flags.designated = true`; priority is kept
  in a block square event as `priority * 1000`. Forcing the block flag on a tile
  that already has a Dig job creates a duplicate.
- Iterate `df.global.world.jobs.list` with `utils.listpairs`.
- `build-now` skips buildings whose job filters still have a quantity above zero.

## Work details, labors and tools

- Tool claims live in `plotinfo.equipment.work_units` and `work_weapons`
  (parallel vectors, unit id to item id).
- Writing `work_detail.assigned_units` or `status.labors` does not trigger the
  tool-equipping pass; the in-game Work Details toggle does.
- Never call `dfhack.units.setAutomaticProfessions` for routine edits: it enables
  all unmanaged labors.

## Workshops and recipes

- `dfhack.workshops.getJobs` has no Craftsdwarf rock crafts (`MakeCrafts` with a
  `BOULDER` item, `non_economic` and `hard`), no Clothiers, and no forge metal
  gear. `workshop.lua` supplies the first two.
- Clothiers jobs use a CLOTH filter (quantity and minimum dimension 10000) and
  `job.material_category`; rope is `MakeChain`, bag `ConstructBag`.
- Match materials with `dfhack.job.isSuitableMaterial` using the item's own
  material. `isSuitableItem` with an unset material rejects real stone, and some
  flags (`edged`, `wood`, `stone`, `metal`, `gem`, `plant`) need direct checks.
- The traction bench recipe names a missing item type; dfctl maps it to
  `TRAPPARTS`.

## Manager orders for metal gear

Insert a `df.manager_order` into `world.manager_orders.all` with the next order
id, `frequency = OneTime`, `item_type = -1`, the itemdef subtype, and material
from `dfhack.matinfo.find`. `job_type` is `MakeArmor`, `MakeWeapon`,
`MakeGloves`, `MakeShoes`, `MakeShield` or `MakeHelm`/`MakePants`. Subtype ids
come from `raws.itemdefs` and vary by world, so look them up.

## Uniforms

`squad_position.equipment.uniform` has seven slots: armor, helm, pants, gloves,
shoes, shield, weapon. To make a dwarf wear an item, add its id to the slot spec
and to `equipment.assigned_items`, then set `equipment.update.<slot>` and
`unit.uniform.pickup_flags.update`. Default templates are in `entity.uniforms`.

## Zones, locations and buildings

- A Temple or Library civzone needs an abstract building in `site.buildings` with
  the zone id in `contents.building_ids`, plus `zone.site_id`,
  `zone.location_id`, then `uncategorize()` and `categorize(true)`. See DFHack's
  `internal/quickfort/zone.lua`.
- `df.civzone_type` has no Hospital; it is a location on a MeetingHall.
- Door lock is `door_flags.forbidden` (instant); the path cache may lag.
- Lever pulls are real jobs. Linking mirrors `advfort.lua`'s fake linking and
  only uses mechanisms not held by a building.
- Civilian alert: use the `reqscript('gui/civ-alert')` helpers, not the structs.

## Items and trade

- Item lists include off-map and caravan items. `items.list` and `items.stocks`
  hide items on unrevealed tiles; keep it that way. `flags.trader` marks
  merchant goods.
- `dfhack.items.getValue` ignores container contents; add them recursively.
- Depot state: `trade_flags.trader_requested` and the `TradeAtDepot` job.
