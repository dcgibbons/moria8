# Moria8 Player Guide

This guide is intentionally more practical than the manual. It covers the first
few hours of play and preparation for the deep dungeon: how to stop dying to
avoidable mistakes, how to evaluate characters, and which systems are easy to
underestimate.

## First Town Visit

Before entering the dungeon, buy the boring things:

- Food.
- Light fuel or a spare light source.
- Basic armor if you start fragile.
- A ranged option if your class can use one well.
- Escape or healing consumables when you can afford them.

The General Store solves food and light. The Armory and Weaponsmith solve early
equipment. The Temple, Alchemy Shop, and Magic Shop are where many emergency
items appear. The Black Market can be excellent but is expensive. The Home is
storage, not a normal store.

## Beginner Character Choices

Warrior is the simplest class: strong combat, no magic management. It teaches
movement, corridors, stairs, food, light, and equipment without asking you to
learn spell tempo immediately.

Priest and Paladin are more forgiving than Mage when you want magic and
survivability together. Mage is powerful but fragile. Rogue and Ranger reward
players who use missiles, devices, and utility magic.

Race matters. Half-Troll and Dwarf make sturdier front-line characters.
Halfling, Elf, and Gnome lean more toward searching, devices, and magic play,
but can be less forgiving in direct fights.

## Early Dungeon Rules

Fight in corridors. Open rooms let several monsters reach you at once. If a
room wakes up, back into a passage or leave.

Leave earlier than you think. If you are out of healing, low on light, hungry,
or carrying unknown dangerous items, return to town. Stairs are a tool.

Search dead ends. Secret doors and traps are a major part of Moria. Use `S` for
one search turn, `0` + count + `S` for a fixed number of searches (stopping early
if you find something or are disturbed), or `#` to toggle search mode when you
want continuous searching.

Do not run while unsure. `SHIFT` + direction is useful for explored corridors,
but it is not a substitute for paying attention.

Search adjacent chests (`S`) before opening (`O`), disarm any revealed chest
traps (`SHIFT+D`), and bash locked chests (`CTRL+B`) only when you are ready for
any remaining traps.

Use `SHIFT+S` to quick-save in place without leaving the dungeon before risky
rooms or stairs; use `CTRL+X` when you want to save and return to the title
menu.

## Magic Learning

Use `F` to study when eligible. Use `M` for mage spells and `P` for prayers.
Books matter: carrying the wrong book can mean knowing that magic exists but
being unable to learn or use the next useful effect.

Magic users should protect their prime stat. Intelligence drives mage spell
learning and mana. Wisdom drives priest and paladin prayer learning and mana.

Do not treat every spell as an attack. Detection, light, teleport, curing,
removing curses, identifying items, and creating food often save more lives
than one more damage spell.

Area spells require positioning. Centering yourself before a room-light,
mapping, detection, or area-effect spell can change what the spell reaches.

## Equipment And Identification

Unknown equipment is a bargain only if you can survive the downside. Cursed
items can trap a slot until Remove Curse or equivalent help is available.

Heavy weapons can be bad for weak characters. A huge weapon that you cannot use
well may lower your real survival odds compared with a modest weapon you can
hit with reliably.

Identification is a power curve. Once potions, scrolls, wands, staffs, and
equipment are known, future finds become much safer and faster to use.

Your 12 equipment slots include a **Cloak**, **two ring slots** (left and right
hands), and a **secondary weapon** slot (`SHIFT+X`) for quickly swapping between
your primary weapon and a backup weapon or digging tool.

## Common Deaths

- Running out of light.
- Running out of food.
- Fighting in open rooms.
- Staying in the dungeon after healing is gone.
- Trying unknown consumables in combat.
- Wearing unidentified gear without a curse plan.
- Ignoring fast monsters.
- Letting casters or dragons keep line of effect.
- Diving deeper because the previous floor felt easy.

## When To Descend

Descend when you can kill common monsters on the current depth without spending
your emergency resources. If every ordinary fight costs a potion, scroll, or
near-death retreat, you are not ready to go deeper.

Better equipment, more levels, known consumables, and reliable escape options
are all valid reasons to return later instead of forcing progress.

## Preparing For The Deep Dungeon

Judge the next monster turn, including its speed. A fast creature may attack or
cast more than once before you act again. Armor helps against blows; a large
armor number does not make an elemental breath harmless. Detect creatures on
arrival, identify the dangerous ones, and choose an exit while you still have
the resources to reach it.

Word of Recall is a journey home with a delay, not an immediate escape from an
adjacent monster. Carry a way to break contact as well, such as teleportation.
After teleporting, heal and renew protection before returning to the fight.
Do not assume that losing sight of a dangerous creature removed the threat.

Experience drain can undo a long training trip. Keep Restore Life Levels and
avoid running through remembered drainers. Restore drained attributes too:
Constitution affects maximum HP, while Strength affects both weapon handling
and the supplies you can carry. A caster still needs room for books, food,
light, cures, and an escape kit. Equipment already worn also contributes to
carried weight.

Train where ordinary kills provide useful experience without consuming your
emergency resources. A floor full of creatures that award little or no XP is
a reason to move on, rather than a reason to keep clearing it indefinitely.

Elemental dragon breaths expand as radius-2 area blasts that can break doors
(fire and acid) and destroy vulnerable floor or unresisted pack items. On
80-column ports (`198x66`), levels support up to 48 active monsters at once, so
open rooms and summoners can crowd quickly.

## Preparing For The Balrog

Build a plan for the whole fight, not just its first breath. The Balrog has
3,000 HP, can paralyze, and can heal itself through Drain Mana. Free Action
and fire resistance solve different problems; prepare for both.

Permanent fire resistance, from suitable equipment, divides fire damage by
three. Temporary Resist Heat divides it by three again. Together they can
reduce a full-strength 1,000-point fire breath to 111 damage. Two permanent
sources do not multiply protection this way. Keep the temporary effect running:
the return to equipment alone can turn a manageable fight lethal. Speed also
matters because the Balrog can take multiple actions before your next turn;
**Haste** and **Slow** timers track independently, so hasting remains effective
even if a monster tries to slow you.

Allow for more than 3,000 damage from your attacks. Each MP stolen by Drain
Mana heals the Balrog by six HP. A caster loses both offense and mana needed
for healing or protection; even a character whose main attack uses no mana
can feed it with an unused mana bar.

Reserve enough healing, mana, and protection for repeated attacks, failed
spells, and emergency actions. Invulnerability buys attack turns but has a
variable duration. Keep extra protection and an escape ready for its expiry;
do not assume every potion lasts the same time. Keep an escape separate from the
resources you intend to spend finishing the fight.

Healing potions are valuable for prayer users too: they preserve offensive
mana and do not suffer prayer failure. A Potion of Healing restores up to
1,000 HP and cures blindness, confusion, and poison. Smaller cure-wounds
potions remain useful for status cures after their healing becomes modest.
Restore sight before trying to read an escape scroll.

## Choosing An Endgame Attack

| Class | A demonstrated route | What to watch |
| --- | --- | --- |
| Warrior | Melee with temporary protection and combat buffs. | Compare weapon weight, accuracy, damage, and multiple blows. A large weapon is not automatically the better weapon. |
| Mage | Haste Self and effective elemental attacks, with Restore Mana. | The Balrog resists fire; frost attacks were effective in the winning campaign. Account for mana drain and keep protection funded. |
| Priest | Orb of Draining against evil, with healing and resistance renewal. | Spending every mana point on Orbs leaves none for the other prayers in the plan. Healing potions preserve that mana. |
| Paladin | Prayer attacks or melee, according to the character's equipment and mana. | A hybrid does not have to use melee exclusively; a winning paladin relied on Orb of Draining. |
| Ranger | Melee, missiles, and spells chosen for their actual damage. | Weak spells can waste turns when the weapon beside the target is much stronger. |
| Rogue | Weapons and devices for damage, utility magic for preparation and escape. | Carrying a large stack of ammunition does not make shooting better than a strong melee attack. |

Positioning is part of the attack. A monster that can pass through walls may
stand in a wall that blocks your projectile. Draw it onto open ground instead
of repeatedly firing or walking into the blocked square.

## What The Winning Campaign Demonstrated

The playtesting campaign recorded Balrog victories for 29 enrolled C64
race/class combinations. These runs used checkpoint and resume chains and
different game and bot versions. Gnome Priest and Halfling Mage were not
enrolled in that campaign. The results establish useful winning routes, not
fresh-character win rates or a ranking of the easiest races.

Preparation included substantial shopping and repeated returns to town to
refresh stores. This demonstrates that the supplies can support a winning
plan; it does not establish a convenient shopping burden or a minimum winning
kit. The bots' level-40 dive policy and exact potion or ammunition reserves
are planning choices, not requirements imposed by the game.
