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
- Speed: each map load caps the game at 50 FPS and sets `timestream` to 200
  (`container/entrypoint.sh`). One frame is then up to 4 calendar ticks, so count
  time by the calendar (`ticks_elapsed`), never by `frame_counter`. Liquids and
  armies on the world map are not sped up, so they look slow.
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

## Custom reactions and job items

- `dfhack.workshops.getJobs` exposes raw reactions as `CustomReaction` jobs, but
  it drops the raw `[CONTAINS:...]` link and emits each contained reagent as a
  separate job item. For `make soap from tallow`, the game wants two job items:
  the lye **container** with `contains={0}` and the tallow glob; the lye itself
  is not a separate item. `workshop.add_job` copies `contains` from
  `world.raws.reactions`, skips contained reagents, and sets each item's
  `reaction_id` to the raw reaction `index`. A `jobs.detail` check should show
  the `contains` array on the container item.
- A manager workorder created with `job="CustomReaction"` and
  `reaction="MAKE_SOAP_FROM_TALLOW"` builds the correct job natively. Use it to
  isolate a suspected `workshop.add_job` problem from material or path issues.
- A `Needs 1 lye` cancel is not proof that the lye bucket is unreachable: check
  `world.reachable` and the job's `required_items`/`contains` shape first.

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

## Petitions

Answering stays with the game's Approve and Deny buttons (`petitions.answer_ui`). On a
test residency petition, pressing Approve removed it from `plotinfo.petitions`, cleared
the agreement's `petition_not_accepted` flag and added a history event. Doing that from
Lua would mean writing the event ourselves and guessing at what else the button does,
which other kinds of petition (not compared) may do differently.

## Commands that click the screen

Why each `_ui` command clicks rather than writes is noted above `MACROS` in
`bin/dfctl`. Update the note when adding one, or when a way to do it in code turns up.

## Items and trade

- Item lists include off-map and caravan items. `items.list` and `items.stocks`
  hide items on unrevealed tiles, as does
  `fort.vitals`; keep it that way. `flags.trader` marks
  merchant goods.
- `dfhack.items.getValue` ignores container contents; add them recursively.
- Depot state: `trade_flags.trader_requested` and the `TradeAtDepot` job.
- Setting `trader_requested` alone does not call the broker: `trade.call_broker` also makes
  the `TradeAtDepot` job (with a `building_holder` ref to the depot, linked into the world).
  The broker takes it like the button's job (checked 2026-12-27). The trade screen needs clicks:
  `trade.open_ui` and `trade.offer_ui` click the real buttons (in
  `bin/dfctl`, so the game can redraw in between).
- DFHack puts "are you sure?" boxes on trading and on leaving with items ticked.
- After a counter-offer, `main_interface.trade.counter_offer` stays true and the
  button reads "Accept Counteroffer" until the screen is closed.
- The full-screen message box is `world.status.popups`; `gui.simulateInput` does
  not close it, erasing the entry does (`ui.dismiss_popup`).
