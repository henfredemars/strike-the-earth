# Strategy: the player's standing guidance

How the human player wants any fort played. It wins over everything except the
fair-play rules in `AGENTS.md`. Game mechanics are in `PLAYBOOK.md`.

## Goals and judgement

- Grow the population, raise median happiness, and keep dwarves alive. Merely
  not being wiped out is not enough.
- **Failure:** losing more than half of peak population. Abandon the fort, write
  a postmortem, and start again, preferably at a new site in the same world.
- Postmortems look back over the whole history, including the embark choice: the
  fatal flaw may be far older than the final blow.
- Any death, injury, mental break, stress rise, critical shortage, wasted migrant
  or bad plan is worth learning from, even if the fort survives.
- Forts decline slowly. Watch trends (stress, crowding, unmet needs and noble
  demands, food, drink, beds, labor gaps, weak defenses), not only notices.

## Pace and care

- In doubt: pause, think, read the wiki. Pausing costs nothing.
- Pause again on any surprise. When waiting on a condition, stop early on anything
  that might need a reaction.
- A thief needs an immediate response: they grab and escape, and what they carry off
  is gone. Send soldiers, shut the way or get the goods in at once.
- To stop a theft succeeding, raise the bridges or lock down very briefly, so the
  thief can't get out; reopen as soon as it is dealt with. A thief may be one of
  our own citizens and so not for killing: keep the way shut, recover the goods
  and handle them through justice.
- Never use `force=true` to raise a bridge for a simple thief: a bridge crushes
  whoever is on it, and no stolen item is worth a life. If the pull is refused,
  wait for the way to clear or stop the thief another way.
- A routine job cancellation is not an emergency, but it will not fix itself.
  Clear notices only once you have dealt with them.

## Layout

- Move everything underground: living, dining, workshops, stockpiles, farms and
  military. Leave only the defended entrance on the surface.
- A general stockpile dug early, away from the entrance, gets goods inside fast.
- Keep workshops near the stockpiles that feed them.
- Plan the entrance before the first dig and dig it first: the stairwell goes at
  its inner end, and the depot inside. Bridges and barracks can follow, if room is
  left for them. Only on a very hostile site dig a temporary way down first, get
  underground, and then build the entrance.
- Entrance, from outside in: drawbridge (raises to block), at least 20 tiles of
  3-wide hallway (a turn helps), a second "airlock" drawbridge, large barracks,
  trade depot, then a central stairwell. Most forts are planned around that
  stairwell — 3x3, or 1x2 — to spread traffic instead of concentrating it. If
  the terrain won't allow it, dig a second entrance and wall off the old one.
- One hospital is usually enough for a fort. Extra hospitals mean much more
  walking for little value; keep the single hospital near the central stairwell
  and the patients.
- Wagons need the route to the depot 3 wide with ramps, never stairs.
- Optional later: a 1-wide winding side exit full of stonefall traps, with its
  own bridge.
- Name every lever. Keep levers inside, reachable while the fort is sealed.

## Living space

- Start with an 8-bed dormitory and room to grow. Then give every adult a private
  bedroom (door and bed; a chest helps), plus a spare (residents need none). 1x3 rooms in rows along a
  corridor work well, but other designs that meet the need are welcome.
- Dining halls grow with the fort and can eventually exceed 50x50, since value
  improves moods. Every chair needs a table and every table a chair. Rows that
  expand well:

  ```
  S C T T C S
  S C T T C S      S = space, C = chair, T = table
  S C T T C S
  ```

- Always keep at least one temple dedicated to no particular god; more and
  dedicated temples help further.
- Completing petitions increases happiness and fort value.
- Always keep a refuse area, or remains rot and foul the air. Put it outdoors, or
  in a room by itself reached only by a door or hatch. Outdoors, away from doors
  and food, means no miasma, and losing access in a siege is survivable.

## Large forts

A large fort is one of over 110 dwarves. Food, drink, beds and defence still come
first; after them, surplus labor goes into quality of life and stronger works. An
idle dwarf is a wasted one.

- **Water and containers.** A large fort needs a well and hospital water early:
  dwarves die of thirst in bed with the stores full of drink. Keep empty buckets,
  barrels and pots spare.
- **Stone and wood.** Keep digging stone the crafters are allowed to use, and keep
  a wood and fuel surplus. Large forts starve their own workshops of both.
- **Metal.** Steel is the principal military metal. Iron is for industry, exports
  and reinforced walls (and for making the steel).
- **Reinforced walls** at the places a breach would matter most: the entrance, the
  outer shell, and against the caverns. Invading diggers can get through ordinary
  walls, natural or built. A wall can't be reinforced later, only replaced. Make
  sure the bar used is iron, not steel or anything precious.
- **Better bedrooms.** Move from bare 1x3 rooms to luxury ones, about 3x3: smoothed,
  then engraved by a skilled engraver, with a fine bed, chest, cabinet and a statue.
  Dig a new wing and move dwarves over as rooms are finished; the old rooms serve
  new migrants.
- **Train the makers.** Keep dedicated masons, carpenters, engravers and smiths
  working, so furniture and engravings get finer. Put the best work in bedrooms,
  the dining hall and temples.
- **Nobles' suites** (office, bedroom, dining room, tomb) are built ahead of the
  next promotion, not after the complaint.
- **Social places.** A tavern with a keeper, a library and temples for the common
  faiths, each roomy enough to grow. A great dining hall, smoothed and engraved.
- **Industry.** Beyond rock crafts: iron and steel goods, masterwork arms
  and armor, clothing for everyone, cut and set gems, prepared meals. Sell the
  surplus every caravan; goods in a stockpile help nobody.
- **Health and dignity.** A hospital with water and soap, a well indoors, and
  coffins or slabs ready before they are needed.
- Wealth draws bigger attacks: grow the army and defences along with it.

## Economy

- Economy first. Rock crafts are the first industry: stone is nearly free, and
  crafts and mugs trade well. Start metal once you find suitable ore.
- Exports and wealth attract migrants. Treat steady trade goods (crafts,
  mechanisms, spare cloth) as a top goal, especially while short-handed.
- Stone goods are among the best exports, not the only one: sell any real surplus.
- Workshops are cheap; skill and time are not. In year one build up to five of
  each crafting workshop, about one more than you have workers, so nobody waits.
- Prefer manager work orders for repeated or generic items: the manager spreads
  them across workshops. Use direct workshop jobs for one-offs.
- Conditional orders reduce micromanagement but still need upkeep. An
  unconditional order can be useful: "Needs logs" warns of a shortage.
- Keep fuel on a conditional order, and watch the wood it consumes.
- Keep one large lowest-priority dig running for a steady supply of stone and ore.
- Mining is effectively a lifetime job: keep dedicated miners and spare picks.
- When affordable, match labors to each dwarf's preferences.
- Nobles gain room and item demands as the fort grows; meet them.

## Farming, food, drink and clothing

- Farm indoors. A 3x3 plot is only a starter; plan 3x12 or more.
- Plump helmets are the backbone of fortress food. Always have some plots
  planting them, all year round.
- As soon as the fort can spare them, have dedicated planters who take no other
  jobs: roughly 7% of the fort, with at least 1.
- Consider disabling the cooking of tallow and oil until there is plenty of soap.
- Caravans never sell soap, so it must be made.
- Soap is not only for the hospital: dwarves who wash with it are happier and
  healthier. A little goes a long way, so keep some in stock, with a well or other water to wash at.
- Stone pots save wood when trees are scarce; wooden barrels are faster.
- When trees run low, ration wood. Beds usually come first.
- Clothes wear out, so home-made clothing matters by year three. Grow pig tails
  in season and keep seeds. Decide what to make from stocks and the wear on what
  dwarves are wearing. Export cloth only once clothes and spares are covered.

## Trade

- Ask for what you need and tell the liaison, so later caravans bring more.
- Buy what the fort needs now, not from a fixed list. Nothing is a must-buy, an
  anvil included: check what you have first. One working anvil is enough until
  you need a second forge.
- Good early buys: meat, metal bars, logs, basic clothing, instruments and toys.
  Skip early weapons and armor (cheaper from bars), jewelry and decorations.

## Military

- Start with one recruit. Military trades productivity for safety, but the squad
  must grow with the fort to meet attacks and hostile wildlife: about one soldier
  per five dwarves (6-8 by 33), equipped.
- Judge candidates by their profile. Avoid artistic, sickly or peace-loving
  dwarves; stress-prone ones only if willpower makes up for it. Don't recruit
  nobles, your only miner, or workers you depend on. Ask the player when unsure.
- Soldiers do no civilian work, and never choose their own weapons.
- At first: no uniform, no weapon, a barracks, constant training, always ready.
  Let them sleep and eat as they like.
- Once you can, forge your own gear. One weapon type per squad. Swords and battle
  axes are good all-rounders; use the best metal for edges. War hammers are the
  fallback when no good edge metal exists, since their mass is what counts.
- Copper is not recommended for edged weapons: it is soft, and soldiers may get
  attached to their weapons over time, which makes replacing them later harder.
- Training weapons are always a bad investment, because of that same attachment.
- Copper is limited in the military, so as soon as better metals are available,
  work to replace the squads' copper items.
- A large fort should be moving its squads into steel armor and edges. Secure the
  flux early, by digging or by asking the liaison for it, and until there is steel
  use the best metal there is.
- Steel goes to weapons first, edged weapons above all, before armor or any other
  use of it. The best steel weapons are short swords and battle axes.
- Don't waste steel on mandates: fill a noble's order in another material, and
  when queuing it name the metal so steel isn't taken.
- The first squad is always melee, never crossbows. Marksdwarves are a later,
  second squad.
- Keep marksdwarves inside a pillbox or tower. In the open they can be used, but
  melee attackers get to them and they are more likely to die. The pillbox or
  tower must have fortifications to work.
- Keep exploring by digging for ore and flux before invasions start.

## Defense and emergencies

- Drawbridges are nearly unbreakable but kill anyone near them when moved. Doors
  only delay.
- Check the design with `fort.design_secure` after any digging or building near the entrance,
  and test it about once a year, with nobody on or beside the bridges.
- Get everyone inside before sealing if you can. In a real threat, sealing early
  and losing a few can be the right choice.
- Turn automatic web collection off in the very first turn of a new fort: it sends
  civilians into danger, above all down into the caverns.
- The caverns are dangerous. Once breached, seal the way down from the main fort
  carefully and at once, so nothing can come up into it.
- A dig can open into a cavern or cave, and things climb up. Check seals and open
  routes after mining.

## Flooding

**Warning: fluids are very dangerous, magma most of all. Messing with them can
easily lose the run.** Don't move, tap or breach water or magma without a plan
for where it goes and how to stop it. Magma can be pumped only by a pump whose
parts are all magma-safe.

In this order:

1. **Save lives.** Get units out of the way as fast as possible. Prefer a
   civilian alert with a safe burrow; a temporary squad stationed somewhere dry
   also works. Commands: `troubleshooting.md` in the play skill, "Flooding".
2. **Contain** the water.
3. **Recover** the flooded area, only if it is wanted. Screw pumps can return the
   water once nothing is refilling it. A breach into something like a river may
   simply mean the area is lost.

## Fair information

- Use only what the player could see. Don't consult item or terrain listings from
  areas that have not been revealed.
- Cheap automation is welcome, but long multi-step sequences must stop at the
  first failure and report what changed.
- Camera following must be easy to turn off for someone watching.
- Don't push pending questions at the player; wait until asked.
