#importonce
#import "generation_busy_api.s"
// monster.s — Creature data & active monster table
//
// Resident active creature buffers.
// Dungeon rows are storage only: generated tier data must be loaded before
// dungeon creature selection/spawning. Town rows remain resident literal data.
// Active monster table: 32 slots x 12 bytes each.
// Spawn, find, remove subroutines for the monster system.

// ============================================================
// Constants
// ============================================================
#if HAL_LAYOUT_MAX_MONSTERS
.const MAX_MONSTERS      = hal_layout_max_monsters
#else
.const MAX_MONSTERS      = 32
#endif
.const MON_MULT_ADJ      = 7    // VMS mon_mult_adj: high value slows multiplication
.const MONSTER_ENTRY_SIZE = 12
.const MONSTER_TABLE_BYTES = MAX_MONSTERS * MONSTER_ENTRY_SIZE
.const TIER_DUNGEON_CREATURES    = 57 // Largest tier (tier 4)
.const CATALOG_DUNGEON_CREATURES = 32 // Catalog species slots (32 <= MAX_MONSTERS)
#if HAL_PLATFORM_MONSTER_CATALOG || COMPILE_EMBEDDED_DUNGEON_TEST_ROSTER
// A level holds at most MAX_MONSTERS live monsters, so at most that many
// species: the catalog and embedded-roster unit tests need no more dungeon
// rows (maintainer, 2026-11-05).
.const MAX_DUNGEON_CREATURES = CATALOG_DUNGEON_CREATURES
#else
.const MAX_DUNGEON_CREATURES = TIER_DUNGEON_CREATURES
#endif
.const MAX_TOWN_CREATURES    = 8  // Town creature slots
.const MAX_CREATURES         = MAX_DUNGEON_CREATURES + MAX_TOWN_CREATURES  // 65 (catalog: 40)
.const TOWN_CREATURE_BASE    = MAX_DUNGEON_CREATURES  // First town index = 57 (catalog: 32)
.const TOWN_CREATURE_COUNT   = 8  // All 8 umoria town creatures
.const NUM_SOA_FIELDS        = 23 // Number of SoA arrays for tier loading
.const CATALOG_EXT_FIELDS    = 8  // Phase 5 extended catalog SoA fields per species
.const EMPTY_SLOT        = $ff
.const MONS_LEVEL_MAX    = 40   // VMS max_mons_level: deeper creatures are the win creatures
.const MONS_MAX_SIGHT    = 20   // VMS max_sight

// Phase 5 attack packing masks (tools/extract_vms_creatures.py pack_attack):
//   cr_atkN_sides[3:0] = sides (0..14), cr_atkN_sides[7:4] = verb[4:1] (adesc >> 1)
//   cr_atkN_type[6:0]  = adtype (0..24, 99), cr_atkN_type[7] = verb[0] (adesc & 1)
.const ATK_SIDES_MASK    = $0f
.const ATK_TYPE_MASK     = $7f

// Attack effect type constants (VMS Moria 4.8 creature.inc make_attack 1..24, 99)
.const ATK_NONE        = 0
.const ATK_NORMAL      = 1     //  1: Normal damage (BTH 60, AC-reduced)
.const ATK_LOSE_STR    = 2     //  2: Lose STR (BTH -3)
.const ATK_CONFUSE     = 3     //  3: Confusion (BTH 10)
.const ATK_FEAR        = 4     //  4: Terrify / fear (BTH 10)
.const ATK_FIRE        = 5     //  5: Fire damage (BTH 10, fire_dam, MON-028)
.const ATK_ACID        = 6     //  6: Acid damage (BTH 0, acid_dam)
.const ATK_COLD        = 7     //  7: Cold damage (BTH 10, cold_dam)
.const ATK_LIGHT       = 8     //  8: Lightning damage (BTH 10, light_dam)
.const ATK_CORRODE     = 9     //  9: Corrosion gas (BTH 0, corrode_gas)
.const ATK_BLIND       = 10    // 10: Blindness (BTH 2)
.const ATK_PARALYZE    = 11    // 11: Paralysis (BTH 2)
.const ATK_STEAL_GOLD  = 12    // 12: Steal money (BTH 5 vs clvl, no HP dmg)
.const ATK_STEAL_ITEM  = 13    // 13: Steal object (BTH 2 vs clvl, no HP dmg)
.const ATK_POISON      = 14    // 14: Poison (BTH 5)
.const ATK_LOSE_DEX    = 15    // 15: Lose DEX (BTH 0)
.const ATK_LOSE_CON    = 16    // 16: Lose CON (BTH 0)
.const ATK_LOSE_INT    = 17    // 17: Lose INT (BTH 2)
.const ATK_LOSE_WIS    = 18    // 18: Lose WIS (BTH 0)
.const ATK_LOSE_EXP    = 19    // 19: Lose experience (BTH 5, dice = EXP, no HP dmg)
.const ATK_AGGRAVATE   = 20    // 20: Aggravate monsters (always hits, no HP dmg)
.const ATK_DISENCHANT  = 21    // 21: Disenchant equipment (BTH 20, no HP dmg)
.const ATK_EAT_FOOD    = 22    // 22: Eat food (BTH 5, no HP dmg)
.const ATK_EAT_LIGHT   = 23    // 23: Eat light fuel (BTH 5, no HP dmg)
.const ATK_EAT_CHARGES = 24    // 24: Eat wand/staff charges (BTH 15, no HP dmg)
.const ATK_BLANK       = 99    // 99: Blank / repelled attack

// Attack method/verb description IDs (VMS creature.inc:351-383 adesc 0..19)
.const ADESC_NONE      = 0     //  0: none / blank
.const ADESC_HITS      = 1     //  1: "hits you."
.const ADESC_BITES     = 2     //  2: "bites you."
.const ADESC_CLAWS     = 3     //  3: "claws you."
.const ADESC_STINGS    = 4     //  4: "stings you."
.const ADESC_TOUCHES   = 5     //  5: "touches you."
.const ADESC_KICKS     = 6     //  6: "kicks you."
.const ADESC_GAZES     = 7     //  7: "gazes at you."
.const ADESC_BREATHES  = 8     //  8: "breathes on you."
.const ADESC_SPITS     = 9     //  9: "spits on you."
.const ADESC_WAILS     = 10    // 10: "makes a horrible wail."
.const ADESC_EMBRACES  = 11    // 11: "embraces you."
.const ADESC_CRAWLS    = 12    // 12: "crawls on you."
.const ADESC_SPORES    = 13    // 13: "releases a cloud of spores."
.const ADESC_BEGS      = 14    // 14: "begs you for money."
.const ADESC_SLIMES    = 15    // 15: "You've been slimed!"
.const ADESC_CRUSHES   = 16    // 16: "crushes you."
.const ADESC_TRAMPLES  = 17    // 17: "tramples you."
.const ADESC_DROOLS    = 18    // 18: "drools on you."
.const ADESC_INSULTS   = 19    // 19: random insult ("insults you!", etc.)

// Active monster entry offsets (12 bytes per entry)
.const MX_X         = 0
.const MX_Y         = 1
.const MX_TYPE      = 2
.const MX_HP_LO     = 3
.const MX_HP_HI     = 4
.const MX_FLAGS     = 5
.const MX_SPEED_CNT = 6
.const MX_SLEEP_CUR = 7
.const MX_STUN      = 8
.const MX_CONFUSE   = 9
.const MX_RESERVED_0 = 10   // Reserved (unused; keeps 12-byte record & Save Format V2)
.const MX_RESERVED_1 = 11   // Reserved (unused; keeps 12-byte record & Save Format V2)

// Monster flags
.const MF_AWAKE     = $01
.const MF_CONFUSED  = $02
.const MF_PROVOKED  = $04   // Player attacked this monster; town creatures need this to fight back
.const MF_VISIBLE   = $08   // Current real sight; renderer authority
.const MF_DETECTED  = $10   // Timed Detect Monsters overlay; renderer authority

// Spell flag constants (needed by cr_spell_flags data below). Bit order is
// the dispatch order in monster_magic.s and the recall_spell_bit order.
.const MSF_WOUND_LIGHT   = $01 // Bit 0: Cause Light Wounds (3d8, save)
.const MSF_BREATH        = $02 // Bit 1: breath (HP/3)
.const MSF_SUMMON        = $04 // Bit 2: summon
.const MSF_TELEPORT      = $08 // Bit 3: teleport-to
.const MSF_BLIND         = $10 // Bit 4: blind (save)
.const MSF_CONFUSE       = $20 // Bit 5: confuse (save)
.const MSF_WOUND_SERIOUS = $40 // Bit 6: Cause Serious Wounds (8d8, save)
.const MSF_FEAR          = $80 // Bit 7: cause fear (save)

// cr_spell_chance (tools/parse_creatures.py map_spells): the upstream 1-in-N
// cast frequency, the breath element and Hold Person, which has no MSF bit.
.const MS_FREQ_MASK       = $0f // Bits 0-3: casts when randint(N) = 1 (VMS)
.const MS_BREATH_SHIFT    = 4   // Bits 4-6: the breath element, with MSF_BREATH
.const MS_BREATH_LIGHTNING = 1
.const MS_BREATH_GAS      = 2
.const MS_BREATH_ACID     = 3
.const MS_BREATH_FROST    = 4
.const MS_BREATH_FIRE     = 5
.const MS_BREATH_ALL      = 6   // Multi-Hued: each breath picks one of the five
.const MS_HOLD            = $80 // Bit 7: Hold Person (VMS spell 10)

// Phase 5 cr_spell_flags2 constants (monster_catalog_spec.json):
//   bits 0..4: extended monster spells; bits 5..7: extended VMS cmove flags
.const MSF2_BLINK         = $01 // Bit 0: Teleport Short / Blink (VMS spell 5, 0x000010)
.const MSF2_TELE_SELF     = $02 // Bit 1: Teleport Long / Self (VMS spell 6, 0x000020)
.const MSF2_SUMMON_UNDEAD = $04 // Bit 2: Summon Undead (VMS spell 15, 0x004000)
.const MSF2_SLOW          = $08 // Bit 3: Slow Person (VMS spell 16, 0x008000)
.const MSF2_DRAIN_MANA    = $10 // Bit 4: Drain Mana (VMS spell 17, 0x010000)
.const CM2_PHASE          = $20 // Bit 5: VMS CM_PHASE (0x040000) — moves through walls
.const CM2_EATS_OTHER     = $40 // Bit 6: VMS CM_EATS_OTHER (0x080000) — overrides weaker monsters
.const CM2_PICKS_UP       = $80 // Bit 7: VMS CM_PICKS_UP (0x100000) — picks up floor items

// Phase 5 cr_cdefense constants (monster_catalog_spec.json cat_cdefense):
//   bits 0..6: VMS cdefense7 vulnerabilities/immunities; bit 7: VMS CM_INVISIBLE
//   (Note: CF_UNDEAD owns $02 in cr_mflags and remains untouched.)
.const CD_FROST           = $01 // Bit 0: VMS CD_FROST (0x0010) — hurt by frost
.const CD_FIRE            = $02 // Bit 1: VMS CD_FIRE (0x0020) — hurt by fire
.const CD_POISON          = $04 // Bit 2: VMS CD_POISON (0x0040) — hurt by poison
.const CD_ACID            = $08 // Bit 3: VMS CD_ACID (0x0080) — hurt by acid
.const CD_LIGHT           = $10 // Bit 4: VMS CD_LIGHT (0x0100) — hurt by bright light
.const CD_STONE           = $20 // Bit 5: VMS CD_STONE (0x0200) — hurt by stone-to-mud
.const CD_NO_SLEEP        = $40 // Bit 6: VMS CD_NO_SLEEP (0x1000) — immune to sleep/charm/confuse
.const CD_INVISIBLE       = $80 // Bit 7: VMS CM_INVISIBLE (0x010000) — invisible monster

// ============================================================
// Active creature buffers — Struct-of-Arrays (65 entries)
//
// Layout: [0..56] = dungeon creatures (loaded from tier data)
//         [57..64] = town creatures (always resident)
// Indices [active_dungeon_count..56] are unused (zeroed).
// Town creatures at TOWN_CREATURE_BASE (57) are pre-populated below.
// ============================================================

// How many dungeon creatures are currently loaded in the active buffer.
// Startup owns no dungeon roster; tier loading activates rows 0..count-1.
#if COMPILE_EMBEDDED_DUNGEON_TEST_ROSTER
active_dungeon_count: .byte 26
#else
active_dungeon_count: .byte 0
#endif

// Display character (screen codes)
cr_display:
#if COMPILE_EMBEDDED_DUNGEON_TEST_ROSTER
    .byte $08, $12, $17, $13, $0b, $09, $0d, $03, $05, $0a  // 0-9
    .byte $17, $06, $12, $07, $02, $24, $0d, $03, $0d, $01  // 10-19
    .byte $0b, $01, $10, $10, $13, $0f                       // 20-25
    .fill MAX_DUNGEON_CREATURES - 26, 0                      // 26-56
#else
    .fill MAX_DUNGEON_CREATURES, 0                            // 0-56: loaded from tier data
#endif
    .byte $10, $10, $10, $10, $10, $10, $10, $10              // 57-64: town (P)

// Color
cr_color:
#if COMPILE_EMBEDDED_DUNGEON_TEST_ROSTER
    .byte COL_WHITE, COL_GREEN, COL_WHITE, COL_GREEN, COL_GREEN     // 0-4
    .byte COL_WHITE, COL_ORANGE, COL_GREEN, COL_GREEN, COL_YELLOW   // 5-9
    .byte COL_GREEN, COL_GREEN, COL_YELLOW, COL_LGREY, COL_ORANGE   // 10-14
    .byte COL_YELLOW, COL_GREY, COL_GREEN, COL_YELLOW, COL_LGREY    // 15-19
    .byte COL_RED, COL_WHITE, COL_CYAN, COL_LGREEN, COL_RED, COL_GREEN  // 20-25
    .fill MAX_DUNGEON_CREATURES - 26, 0                            // 26-56
#else
    .fill MAX_DUNGEON_CREATURES, 0                                  // 0-56: loaded from tier data
#endif
    .byte COL_LGREY, COL_LGREY, COL_LGREY, COL_LGREY, COL_CYAN, COL_LGREY, COL_CYAN, COL_RED  // 57-64: town

// Speed (0=slow/every-other-turn, 1=normal, 2=fast)
cr_speed:
#if COMPILE_EMBEDDED_DUNGEON_TEST_ROSTER
    .byte 1, 1, 0, 1, 1, 1, 1, 1, 1, 1                     // 0-9
    .byte 0, 1, 1, 2, 2, 0, 1, 2, 1, 1                     // 10-19
    .byte 1, 1, 1, 1, 1, 1                                  // 20-25
    .fill MAX_DUNGEON_CREATURES - 26, 0                    // 26-56
#else
    .fill MAX_DUNGEON_CREATURES, 0                           // 0-56: loaded from tier data
#endif
    .byte $09, $09, $09, $09, $01, $39, $09, $09             // 57-64: town (tier0.s)

// Movement/classification flags
.const CF_ATTACK_ONLY = $01
.const CF_UNDEAD      = $02
.const CF_EVIL        = $04
.const CF_ANIMAL      = $08
.const CF_DRAGON      = $10
.const CF_GROUP       = $20   // Pack creature: spawns extras, wakes neighbors
.const CF_BREEDER     = $40   // Multiplying creature: chance to clone each turn
// cr_speed: speed code in bits 0-1; Umoria CMOVE random-move bits kept in place
// in bits 3-5 (MON-013): CM_20_RANDOM $08, CM_40_RANDOM $10, CM_75_RANDOM $20.
.const CR_SPEED_MASK  = $03
.const CM_RANDOM_MOVE = $38
// cr_speed bit 7: upstream CD_MAX_HP (VMS cdefense $4000): spawns with N*S HP.
.const CR_MAX_HP      = $80
.const CF_INFRA       = $80   // Warm creature: visible to player infravision

cr_mflags:
#if COMPILE_EMBEDDED_DUNGEON_TEST_ROSTER
    .byte CF_EVIL, CF_ANIMAL, CF_ANIMAL|CF_BREEDER, CF_ANIMAL, CF_EVIL|CF_GROUP         // 0-4
    .byte CF_BREEDER, CF_ATTACK_ONLY, CF_ANIMAL, CF_ATTACK_ONLY, CF_ANIMAL|CF_GROUP     // 5-9
    .byte CF_ANIMAL|CF_BREEDER, CF_ANIMAL, CF_ANIMAL, CF_UNDEAD|CF_EVIL, CF_ANIMAL      // 10-14
    .byte 0, CF_ATTACK_ONLY|CF_BREEDER, CF_ANIMAL, CF_ATTACK_ONLY|CF_BREEDER, CF_ANIMAL // 15-19
    .byte CF_EVIL|CF_GROUP, CF_ANIMAL, CF_EVIL, CF_EVIL, CF_ANIMAL, CF_EVIL|CF_GROUP    // 20-25
    .fill MAX_DUNGEON_CREATURES - 26, 0                                                // 26-56
#else
    .fill MAX_DUNGEON_CREATURES, 0                                        // 0-56: loaded from tier data
#endif
    .byte $84, $80, $80, $80, $84, $80, $84, $80                          // 57-64: town (tier0.s)

// Creature level
cr_level:
#if COMPILE_EMBEDDED_DUNGEON_TEST_ROSTER
    .byte 2, 1, 1, 1, 1, 1, 2, 1, 1, 4                     // 0-9
    .byte 2, 2, 4, 3, 3, 4, 1, 2, 3, 2                     // 10-19
    .byte 3, 4, 4, 4, 5, 5                                  // 20-25
    .fill MAX_DUNGEON_CREATURES - 26, 0                    // 26-56
#else
    .fill MAX_DUNGEON_CREATURES, 0                          // 0-56: loaded from tier data
#endif
    .byte 0, 0, 0, 0, 0, 0, 0, 0                             // 57-64: town level 0

// Hit dice count (number of dice for HP)
cr_hd_num:
#if COMPILE_EMBEDDED_DUNGEON_TEST_ROSTER
    .byte 2, 1, 4, 3, 3, 3, 1, 3, 3, 3                     // 0-9
    .byte 6, 2, 2, 2, 2, 7, 1, 4, 8, 3                     // 10-19
    .byte 3, 5, 3, 4, 6, 5                                  // 20-25
    .fill MAX_DUNGEON_CREATURES - 26, 0                    // 26-56
#else
    .fill MAX_DUNGEON_CREATURES, 0                          // 0-56: loaded from tier data
#endif
    .byte 1, 1, 1, 1, 2, 2, 5, 7                             // 57-64: town

// Hit dice sides
cr_hd_sides:
#if COMPILE_EMBEDDED_DUNGEON_TEST_ROSTER
    .byte 5, 3, 4, 6, 7, 5, 1, 5, 6, 8                     // 0-9
    .byte 4, 8, 2, 5, 6, 8, 2, 4, 8, 6                     // 10-19
    .byte 6, 8, 6, 6, 8, 8                                  // 20-25
    .fill MAX_DUNGEON_CREATURES - 26, 0                    // 26-56
#else
    .fill MAX_DUNGEON_CREATURES, 0                          // 0-56: loaded from tier data
#endif
    .byte 4, 2, 4, 1, 8, 3, 8, 8                             // 57-64: town

// Armor class
cr_ac:
#if COMPILE_EMBEDDED_DUNGEON_TEST_ROSTER
    .byte 17, 4, 1, 30, 16, 7, 1, 10, 6, 16                // 0-9
    .byte  3, 8, 7, 15, 12, 24, 1, 4, 10, 20               // 10-19
    .byte 14, 20, 6, 10, 18, 16                             // 20-25
    .fill MAX_DUNGEON_CREATURES - 26, 0                    // 26-56
#else
    .fill MAX_DUNGEON_CREATURES, 0                          // 0-56: loaded from tier data
#endif
    .byte  1, 1, 1, 1, 8, 1, 20, 30                          // 57-64: town

// Base sleep value (higher = deeper sleeper)
cr_sleep:
#if COMPILE_EMBEDDED_DUNGEON_TEST_ROSTER
    .byte 10, 20, 10, 99, 10, 10,  0, 40, 10, 30           // 0-9
    .byte 10, 30, 30, 10, 40, 10,  0, 10, 99, 80           // 10-19
    .byte 20, 40, 10, 10, 30, 15                            // 20-25
    .fill MAX_DUNGEON_CREATURES - 26, 0                    // 26-56
#else
    .fill MAX_DUNGEON_CREATURES, 0                          // 0-56: loaded from tier data
#endif
    .byte 40,  0, 40, 50, 99,  0, 250, 250                   // 57-64: town

// Area affect radius (awareness factor); bit 7 = CD_OPEN_DOOR (door-capable)
// AAF values top out at 40 upstream, so bit 7 carries the door flag.
.const CD_OPEN_DOOR_BIT = $80
cr_aaf:
#if COMPILE_EMBEDDED_DUNGEON_TEST_ROSTER
    .byte 16,  8,  7,  4, 20|CD_OPEN_DOOR_BIT, 12,  2,  7,  2, 12           // 0-9 (Kobold)
    .byte  7, 12,  8,  8,  8,  3,  2,  5,  2,  8           // 10-19
    .byte 15, 10, 16|CD_OPEN_DOOR_BIT, 14|CD_OPEN_DOOR_BIT, 10, 16|CD_OPEN_DOOR_BIT  // 20-25 (Novice mage/priest, Orc shaman)
    .fill MAX_DUNGEON_CREATURES - 26, 0                    // 26-56
#else
    .fill MAX_DUNGEON_CREATURES, 0                          // 0-56: loaded from tier data
#endif
    .byte  4|CD_OPEN_DOOR_BIT,  6|CD_OPEN_DOOR_BIT, 10|CD_OPEN_DOOR_BIT, 10|CD_OPEN_DOOR_BIT, 10|CD_OPEN_DOOR_BIT, 10|CD_OPEN_DOOR_BIT, 10|CD_OPEN_DOOR_BIT, 10|CD_OPEN_DOOR_BIT  // 57-64: town (all door-capable upstream)

// Experience value (16-bit)
cr_xp_lo:
#if COMPILE_EMBEDDED_DUNGEON_TEST_ROSTER
    .byte 5, 1, 2, 2, 5, 2, 1, 2, 1, 8                     // 0-9
    .byte 3, 6, 1, 6, 4, 9, 1, 3, 9, 8                     // 10-19
    .byte 12, 15, 18, 16, 25, 22                            // 20-25
    .fill MAX_DUNGEON_CREATURES - 26, 0                    // 26-56
#else
    .fill MAX_DUNGEON_CREATURES, 0                          // 0-56: loaded from tier data
#endif
    .fill 8, 0                                               // 57-64: town 0 XP
cr_xp_hi:
#if COMPILE_EMBEDDED_DUNGEON_TEST_ROSTER
    .fill 26, 0                                              // 0-25
    .fill MAX_DUNGEON_CREATURES - 26, 0                      // 26-56
#else
    .fill MAX_DUNGEON_CREATURES, 0                          // 0-56: loaded from tier data
#endif
    .fill 8, 0                                               // 57-64: town 0 XP

// Attack 0 dice
cr_atk0_dice:
#if COMPILE_EMBEDDED_DUNGEON_TEST_ROSTER
    .byte 1, 1, 1, 1, 1, 1, 0, 1, 0, 1                     // 0-9
    .byte 1, 1, 1, 1, 1, 1, 1, 1, 1, 1                     // 10-19
    .byte 1, 2, 1, 1, 2, 1                                  // 20-25
    .fill MAX_DUNGEON_CREATURES - 26, 0                    // 26-56
#else
    .fill MAX_DUNGEON_CREATURES, 0                          // 0-56: loaded from tier data
#endif
    .byte 0, 0, 0, 0, 1, 0, 1, 2                             // 57-64: town
cr_atk0_sides:
#if COMPILE_EMBEDDED_DUNGEON_TEST_ROSTER
    .byte 1, 2, 2, 1, 6, 2, 0, 2, 0, 6                     // 0-9
    .byte 3, 3, 3, 1, 2, 4, 4, 1, 4, 4                     // 10-19
    .byte 4, 4, 6, 5, 6, 8                                  // 20-25
    .fill MAX_DUNGEON_CREATURES - 26, 0                    // 26-56
#else
    .fill MAX_DUNGEON_CREATURES, 0                          // 0-56: loaded from tier data
#endif
#if HAL_PLATFORM_MONSTER_CATALOG
    .byte $70, $90, $70, $70, $06, $70, $0a, $06            // 32-39: town (verb[4:1]<<4 | sides)
#else
    .byte 0, 0, 0, 0, 6, 0, 10, 6                            // 57-64: town
#endif

// Attack 0 type
cr_atk0_type:
#if COMPILE_EMBEDDED_DUNGEON_TEST_ROSTER
    .byte ATK_NORMAL, ATK_NORMAL, ATK_POISON, ATK_NORMAL, ATK_NORMAL      // 0-4
    .byte ATK_NORMAL, ATK_AGGRAVATE, ATK_NORMAL, ATK_PARALYZE, ATK_NORMAL // 5-9
    .byte ATK_CORRODE, ATK_NORMAL, ATK_POISON, ATK_FEAR, ATK_NORMAL       // 10-14
    .byte ATK_NORMAL, ATK_CONFUSE, ATK_NORMAL, ATK_NORMAL, ATK_NORMAL     // 15-19
    .byte ATK_NORMAL, ATK_NORMAL, ATK_NORMAL, ATK_NORMAL, ATK_NORMAL, ATK_NORMAL // 20-25
    .fill MAX_DUNGEON_CREATURES - 26, 0                                  // 26-56
#else
    .fill MAX_DUNGEON_CREATURES, 0                                        // 0-56: loaded from tier data
#endif
#if HAL_PLATFORM_MONSTER_CATALOG
    .byte $01, $01, $01, $01, $81, $01, $81, $81            // 32-39: town (verb[0]<<7 | adtype)
#else
    .byte ATK_NORMAL, ATK_NORMAL, ATK_NORMAL, ATK_NORMAL, ATK_NORMAL, ATK_NORMAL, ATK_NORMAL, ATK_NORMAL // 57-64: town
#endif

// Attack slot 1 (type, dice, sides — 0 = no second attack)
cr_atk1_type:
#if COMPILE_EMBEDDED_DUNGEON_TEST_ROSTER
    .byte ATK_NORMAL, 0, 0, 0, 0, 0, 0, ATK_NORMAL, 0, 0   // 0-9
    .byte          0, 0, 0, 0, 0, ATK_POISON, 0, 0, 0, 0   // 10-19
    .byte          0, 0, 0, 0, 0, 0                          // 20-25
    .fill MAX_DUNGEON_CREATURES - 26, 0                    // 26-56
#else
    .fill MAX_DUNGEON_CREATURES, 0                          // 0-56: loaded from tier data
#endif
#if HAL_PLATFORM_MONSTER_CATALOG
    .byte $80 | ATK_STEAL_GOLD, 0, 0, 0, $80 | ATK_STEAL_ITEM, 0, 0, 0 // 32-39: Urchin/Rogue steal
#else
    .byte ATK_NORMAL, 0, 0, 0, ATK_NORMAL, 0, 0, 0           // 57-64: town
#endif
cr_atk1_dice:
#if COMPILE_EMBEDDED_DUNGEON_TEST_ROSTER
    .byte 1, 0, 0, 0, 0, 0, 0, 1, 0, 0                     // 0-9
    .byte 0, 0, 0, 0, 0, 2, 0, 0, 0, 0                     // 10-19
    .byte 0, 0, 0, 0, 0, 0                                  // 20-25
    .fill MAX_DUNGEON_CREATURES - 26, 0                    // 26-56
#else
    .fill MAX_DUNGEON_CREATURES, 0                          // 0-56: loaded from tier data
#endif
    .fill 8, 0                                               // 57-64: town
cr_atk1_sides:
#if COMPILE_EMBEDDED_DUNGEON_TEST_ROSTER
    .byte 1, 0, 0, 0, 0, 0, 0, 2, 0, 0                     // 0-9
    .byte 0, 0, 0, 0, 0, 4, 0, 0, 0, 0                     // 10-19
    .byte 0, 0, 0, 0, 0, 0                                  // 20-25
    .fill MAX_DUNGEON_CREATURES - 26, 0                    // 26-56
#else
    .fill MAX_DUNGEON_CREATURES, 0                          // 0-56: loaded from tier data
#endif
#if HAL_PLATFORM_MONSTER_CATALOG
    .byte $20, 0, 0, 0, $20, 0, 0, 0                        // 32-39: ADESC_TOUCHES (5)
#else
    .fill 8, 0                                               // 57-64: town
#endif

// Spells: 1-in-N frequency, breath element, Hold Person (MS_* above)
cr_spell_chance:
#if COMPILE_EMBEDDED_DUNGEON_TEST_ROSTER
    .byte  0,  0,  0,  0,  0,  0,  0,  0,  0,  0           // 0-9
    .byte  0,  0,  0,  0,  0,  0,  0,  0,  0,  0           // 10-19
    .byte 3, 0, 2, 3, 4 | MS_BREATH_FIRE << MS_BREATH_SHIFT, 3   // 20-25 (24: Giant salamander)
    .fill MAX_DUNGEON_CREATURES - 26, 0                    // 26-56
#else
    .fill MAX_DUNGEON_CREATURES, 0                          // 0-56: loaded from tier data
#endif
    .fill 8, 0                                               // 57-64: town

// Spell flags (bitmask of available spells)
cr_spell_flags:
#if COMPILE_EMBEDDED_DUNGEON_TEST_ROSTER
    .byte  0,  0,  0,  0,  0,  0,  0,  0,  0,  0           // 0-9
    .byte  0,  0,  0,  0,  0,  0,  0,  0,  0,  0           // 10-19
    .byte MSF_WOUND_LIGHT                                   // 20: Kobold shaman
    .byte 0                                                  // 21: Giant white ant lion
    .byte MSF_WOUND_LIGHT | MSF_CONFUSE | MSF_BLIND         // 22: Novice mage
    .byte MSF_WOUND_LIGHT | MSF_FEAR | MSF_SUMMON           // 23: Novice priest
    .byte MSF_BREATH                                        // 24: Giant salamander
    .byte MSF_WOUND_LIGHT | MSF_CONFUSE                     // 25: Orc shaman
    .fill MAX_DUNGEON_CREATURES - 26, 0                    // 26-56
#else
    .fill MAX_DUNGEON_CREATURES, 0                          // 0-56: loaded from tier data
#endif
    .fill 8, 0                                               // 57-64: town

// Name pointer tables (lo/hi)
cr_name_lo:
#if COMPILE_EMBEDDED_DUNGEON_TEST_ROSTER
    .byte <crn_0,  <crn_1,  <crn_2,  <crn_3,  <crn_4       // 0-4
    .byte <crn_5,  <crn_6,  <crn_7,  <crn_8,  <crn_9       // 5-9
    .byte <crn_10, <crn_11, <crn_12, <crn_13, <crn_14       // 10-14
    .byte <crn_15, <crn_16, <crn_17, <crn_18, <crn_19       // 15-19
    .byte <crn_20, <crn_21, <crn_22, <crn_23, <crn_24, <crn_25  // 20-25
#else
    .fill 26, 0                                              // 0-25: loaded from tier data
#endif
    .fill MAX_DUNGEON_CREATURES - 26, 0                      // 26-56: loaded from tier data
    .byte <crn_t0, <crn_t1, <crn_t2, <crn_t3, <crn_t4, <crn_t5, <crn_t6, <crn_t7 // 57-64: town
cr_name_hi:
#if COMPILE_EMBEDDED_DUNGEON_TEST_ROSTER
    .byte >crn_0,  >crn_1,  >crn_2,  >crn_3,  >crn_4       // 0-4
    .byte >crn_5,  >crn_6,  >crn_7,  >crn_8,  >crn_9       // 5-9
    .byte >crn_10, >crn_11, >crn_12, >crn_13, >crn_14       // 10-14
    .byte >crn_15, >crn_16, >crn_17, >crn_18, >crn_19       // 15-19
    .byte >crn_20, >crn_21, >crn_22, >crn_23, >crn_24, >crn_25  // 20-25
#else
    .fill 26, 0                                              // 0-25: loaded from tier data
#endif
    .fill MAX_DUNGEON_CREATURES - 26, 0                      // 26-56: loaded from tier data
    .byte >crn_t0, >crn_t1, >crn_t2, >crn_t3, >crn_t4, >crn_t5, >crn_t6, >crn_t7 // 57-64: town
cr_name_tables_end:

// Phase 5 extended creature SoA columns (8 arrays x MAX_CREATURES; +320 B on
// catalog ports). Contiguous in exact cat_ext_record[0..7] order so cat_fetch
// copies 8 bytes by stepping zp_ptr1 by MAX_CREATURES; zero-initialized in
// !HAL_PLATFORM_MONSTER_CATALOG unit-test builds so legacy tier1..4.s blobs
// remain untouched.
cr_atk2_type:     .fill MAX_CREATURES, 0
cr_atk2_dice:     .fill MAX_CREATURES, 0
cr_atk2_sides:    .fill MAX_CREATURES, 0
cr_atk3_type:     .fill MAX_CREATURES, 0
cr_atk3_dice:     .fill MAX_CREATURES, 0
cr_atk3_sides:    .fill MAX_CREATURES, 0
cr_spell_flags2:
#if HAL_PLATFORM_MONSTER_CATALOG
    .fill MAX_DUNGEON_CREATURES, 0
    .fill MAX_TOWN_CREATURES, CM2_PICKS_UP          // VMS 0..7 town NPCs: 0x100000
#else
    .fill MAX_CREATURES, 0
#endif
cr_cdefense:
#if HAL_PLATFORM_MONSTER_CATALOG
    .fill MAX_DUNGEON_CREATURES, 0
    .fill MAX_TOWN_CREATURES, CD_FROST | CD_FIRE    // VMS 0..7 town NPCs: 0x0030
#else
    .fill MAX_CREATURES, 0
#endif
cr_ext_tables_end:

// Treasure flags (cr_treasure, tier SoA field after cr_spell_flags) and the
// kill-time drop queue. Ports defining MONSTER_DEATH_EXTERNAL import it into
// another always-visible segment.
#if !MONSTER_DEATH_EXTERNAL
#import "monster_death.s"
#endif

// Name strings (screen codes, null-terminated)
// Embedded dungeon names are available only to tests that explicitly opt in.
#if COMPILE_EMBEDDED_DUNGEON_TEST_ROSTER
crn_0:  .text "White Harpy" ; .byte 0
crn_1:  .text "Giant White Mouse" ; .byte 0
crn_2:  .text "White Worm Mass" ; .byte 0
crn_3:  .text "Large White Snake" ; .byte 0
crn_4:  .text "Kobold" ; .byte 0
crn_5:  .text "White Icky Thing" ; .byte 0
crn_6:  .text "Shrieker Mushroom" ; .byte 0
crn_7:  .text "Giant White Centipede" ; .byte 0
crn_8:  .text "Floating Eye" ; .byte 0
crn_9:  .text "Jackal" ; .byte 0
crn_10: .text "Green Worm Mass" ; .byte 0
crn_11: .text "Giant Frog" ; .byte 0
crn_12: .text "Giant White Rat" ; .byte 0
crn_13: .text "Poltergeist" ; .byte 0
crn_14: .text "Huge Brown Bat" ; .byte 0
crn_15: .text "Creeping Copper Coins" ; .byte 0
crn_16: .text "Grey Mold" ; .byte 0
crn_17: .text "Metallic Green Centipede" ; .byte 0
crn_18: .text "Yellow Mold" ; .byte 0
crn_19: .text "Giant Black Ant" ; .byte 0
crn_20: .text "Kobold Shaman" ; .byte 0
crn_21: .text "Giant White Ant Lion" ; .byte 0
crn_22: .text "Novice Mage" ; .byte 0
crn_23: .text "Novice Priest" ; .byte 0
crn_24: .text "Giant Salamander" ; .byte 0
crn_25: .text "Orc Shaman" ; .byte 0
#endif
// Town creatures (referenced from indices 57-64)
crn_t0: .text "Filthy Street Urchin" ; .byte 0
crn_t1: .text "Blubbering Idiot" ; .byte 0
crn_t2: .text "Pitiful-Looking Beggar" ; .byte 0
crn_t3: .text "Mangy-Looking Leper" ; .byte 0
crn_t4: .text "Squint-Eyed Rogue" ; .byte 0
crn_t5: .text "Singing, Happy Drunk" ; .byte 0
crn_t6: .text "Mean-Looking Mercenary" ; .byte 0
crn_t7: .text "Battle-Scarred Veteran" ; .byte 0

// ============================================================
// Active monster table — 32 slots x 12 bytes
// ============================================================
monster_table:
    .fill MAX_MONSTERS * MONSTER_ENTRY_SIZE, EMPTY_SLOT

// Pre-computed offset tables for fast entry access
monster_offset_lo:
    .fill MAX_MONSTERS, <(i * MONSTER_ENTRY_SIZE)
monster_offset_hi:
    .fill MAX_MONSTERS, >(i * MONSTER_ENTRY_SIZE)

// ============================================================
// Scratch variables
// ============================================================
ms_spawn_x: .byte 0            // Spawn position for monster_spawn_one
ms_spawn_y: .byte 0
ms_type:    .byte 0             // Creature type for spawn
ms_count:   .byte 0             // Loop counter for monster_spawn_level
mfa_x:      .byte 0             // monster_find_at scratch
mfa_y:      .byte 0

// ============================================================
// Subroutines
// ============================================================

// monster_get_ptr — Set zp_ptr0 to monster_table entry X
// Input:  X = monster index (0-31)
// Output: zp_ptr0/hi = pointer to entry
// Preserves: X, Y
monster_get_ptr:
    lda monster_offset_lo,x
    clc
    adc #<monster_table
    sta zp_ptr0
    lda monster_offset_hi,x
    adc #>monster_table
    sta zp_ptr0_hi
    rts

// monster_wake — Clear sleep and set MF_AWAKE on a monster
// Input: X = monster slot index
// Clobbers: A, Y, zp_ptr0/hi
monster_wake:
    jsr monster_get_ptr
    ldy #MX_SLEEP_CUR
    lda #0
    sta (zp_ptr0),y
    ldy #MX_FLAGS
    lda (zp_ptr0),y
    ora #MF_AWAKE
    sta (zp_ptr0),y
    rts

// monster_apply_sleep — Clear awake state and set the live sleep counter
// Input: A = sleep duration, X = monster slot index
// Clobbers: A, Y, zp_ptr0/hi
monster_apply_sleep:
    pha
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda (zp_ptr0),y
    and #<~MF_AWAKE
    sta (zp_ptr0),y
    ldy #MX_SLEEP_CUR
    pla
    sta (zp_ptr0),y
    rts

#if HAL_PLATFORM_MONSTER_SPLIT_RESIDENT_SEGMENTS && !C128_UNIT_TEST
.segment RuntimeLowData
#endif

// monster_distance_to_player — VMS/Umoria distance from zp_mon_x/y to player:
// max(dx, dy) + floor(min(dx, dy) / 2), saturated to $ff (0..255).
// Output: A = distance. Preserves Y. Clobbers X, zp_mon_scratch0.
monster_distance_to_player:
    lda zp_player_x
    sec
    sbc zp_mon_x
    bcs !mdtp_dx+
    eor #$ff
    adc #1
!mdtp_dx:
    sta zp_mon_scratch0
    lda zp_player_y
    sec
    sbc zp_mon_y
    bcs !mdtp_dy+
    eor #$ff
    adc #1
!mdtp_dy:
    cmp zp_mon_scratch0
    bcc !mdtp_add+              // dy < dx: A = min = dy, zp_mon_scratch0 = max = dx
    ldx zp_mon_scratch0
    sta zp_mon_scratch0         // zp_mon_scratch0 = max = dy
    txa                         // A = min = dx
!mdtp_add:
    lsr                         // A = floor(min / 2)
    clc
    adc zp_mon_scratch0         // A = max + floor(min / 2)
    bcc !mdtp_done+
    lda #$ff
!mdtp_done:
    rts

// monster_initial_sleep — Compact one-byte initial sleep with saturation.
// Input: A = creature sleep value. Output: A = randomized live counter.
monster_initial_sleep:
    beq !mis_done+
    sta zp_temp0
    jsr rng_range
    clc
    adc #1
    sta zp_temp1
    lda zp_temp0
    lsr
    lsr
    clc
    adc zp_temp1
    bcc !mis_done+
    lda #$ff
!mis_done:
    rts

#if HAL_PLATFORM_MONSTER_SPLIT_RESIDENT_SEGMENTS && !C128_UNIT_TEST
:ResidentWorldSegment()
#endif

// Monster-attack aggravation shares the explicit wake transition.
mon_atk_effect_aggravate:
// monster_aggravate_all — Wake every live monster.
monster_aggravate_all:
    ldx #0
!maa_loop:
    cpx #MAX_MONSTERS
    bcs !maa_done+
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda (zp_ptr0),y
    cmp #EMPTY_SLOT
    beq !maa_next+
    jsr monster_wake
!maa_next:
    inx
    bne !maa_loop-
!maa_done:
    rts

// monster_init_table — Mark all 32 slots empty, reset count
// Clears 384 bytes (32 slots × 12 bytes). Two-pass loop because
// cpx #384 truncates to cpx #128 on 6502 (8-bit immediate).
// Preserves: nothing
monster_init_table:
    ldx #0
    lda #EMPTY_SLOT
!loop1:
    sta monster_table,x
    inx
    bne !loop1-                 // Clear bytes 0-255
.if (MONSTER_TABLE_BYTES >= 512) {
!loop2:
    sta monster_table + 256,x
    inx
    bne !loop2-                 // Clear bytes 256-511
}
.if (MONSTER_TABLE_BYTES > 512) {
!loop3:
    sta monster_table + 512,x
    inx
    cpx #(MONSTER_TABLE_BYTES - 512)
    bne !loop3-                 // Clear bytes 512..MONSTER_TABLE_BYTES-1
}
.if (MONSTER_TABLE_BYTES < 512) {
!loop2:
    sta monster_table + 256,x
    inx
    cpx #(MONSTER_TABLE_BYTES - 256)
    bne !loop2-                 // Clear bytes 256..MONSTER_TABLE_BYTES-1
}
    lda #0
    sta zp_mon_count
    sta md_count                // no drop staged on the cleared level survives
    rts

// monster_find_free_slot — Find first empty slot
// Output: carry set = found, X = index
//         carry clear = table full
// Preserves: Y
monster_find_free_slot:
    ldx #0
!loop:
    cpx #MAX_MONSTERS
    bcs !full+
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda (zp_ptr0),y
    cmp #EMPTY_SLOT
    beq !found+
    inx
    bne !loop-
!found:
    sec
    rts
!full:
    clc
    rts

// find_monster_floor — Find a random floor tile suitable for monster placement
// Requirements: TILE_FLOOR, no FLAG_OCCUPIED, not player position
// Output: ms_spawn_x, ms_spawn_y = position
//         carry set = found, carry clear = failed (200 tries)
// Clobbers: A, X, Y, zp_ptr0, zp_temp3, zp_temp4
find_monster_floor:
    ldx #200                    // Max attempts
!fmf_loop:
    stx ms_count                // Save attempt counter (safe — not clobbered by rng_range)

    // Random x in [1, MAP_COLS-2]
    lda #MAP_COLS - 2           // 78
    jsr rng_range               // [0, 77]
    clc
    adc #1                      // [1, 78]
    sta ms_spawn_x

    // Random y in [1, MAP_ROWS-2]
    lda #MAP_ROWS - 2           // 46
    jsr rng_range               // [0, 45]
    clc
    adc #1                      // [1, 46]
    sta ms_spawn_y

    // Check tile type = TILE_FLOOR
    tax                         // X = y
    jsr map_row_ptr0_x
    ldy ms_spawn_x
    :MapRead_ptr0_y()

    // Must be floor tile (upper nibble = $00) with no FLAG_OCCUPIED
    and #TILE_TYPE_MASK | FLAG_OCCUPIED
    bne !fmf_next+              // Not a clean floor tile

    // Must not be player position
    lda ms_spawn_x
    cmp zp_player_x
    bne !fmf_ok+
    lda ms_spawn_y
    cmp zp_player_y
    beq !fmf_next+              // Same as player
!fmf_ok:
    sec                         // Found
    rts

!fmf_next:
    ldx ms_count
    dex
    bne !fmf_loop-
    clc                         // Failed
    rts

#if !HAL_PLATFORM_MONSTER_CATALOG
// pick_creature_type — Pick random creature type for current dungeon level
// Uses the loaded dungeon roster and chooses uniformly from all creatures with
// cr_level <= current dungeon depth. Unlike the old narrow-band picker, this
// cannot collapse deep floors to a single monster just because the tier has
// sparse high-end entries.
// pick_summon_creature_type — The same up to dlvl + 2 (VMS summon_monster's
// mon$summon_adj), for the summoners.
// Output: A = creature type index within [0, active_dungeon_count)
// Clobbers: X, Y, zp_temp3
// pick_any_creature_type — Any level (VMS poly_monster / mass_poly).
pick_any_creature_type:
    lda #$ff
    .byte $2c                   // BIT abs: skip lda #2
pick_summon_creature_type:
    lda #2
    .byte $2c                   // BIT abs: skip lda #0
pick_creature_type:
    lda #0
    clc
    adc zp_player_dlvl
    bcc !pct_limit+
    lda #$ff                    // Any level
!pct_limit:
    sta pct_level
    lda zp_player_dlvl
    beq !pct_fallback+
    lda active_dungeon_count
    beq !pct_fallback+
    ldx #0
    ldy #0
!pct_count_loop:
    cpx active_dungeon_count
    bcs !pct_count_done+
    lda cr_level,x
    cmp pct_level
    bcc !pct_count_hit+
    bne !pct_count_next+
!pct_count_hit:
    iny
!pct_count_next:
    inx
    jmp !pct_count_loop-
!pct_count_done:
    tya
    beq !pct_fallback+
    jsr rng_range
    sta zp_temp3
    ldx #0
!pct_pick_loop:
    cpx active_dungeon_count
    bcs !pct_fallback+
    lda cr_level,x
    cmp pct_level
    bcc !pct_pick_hit+
    bne !pct_pick_next+
!pct_pick_hit:
    lda zp_temp3
    beq !pct_found+
    dec zp_temp3
!pct_pick_next:
    inx
    jmp !pct_pick_loop-
!pct_fallback:
    lda #0
    rts
!pct_found:
    txa
    rts
pct_level: .byte 0
#endif

// monster_spawn_one — Create one monster at ms_spawn_x/y
// Input:  A = creature type index
//         ms_spawn_x, ms_spawn_y = position
// Output: carry set = success, X = slot index
//         carry clear = table full
// Clobbers: A, X, Y, zp_ptr0, zp_math_a/b, zp_math_tmp0/1, zp_temp3, zp_temp4
// Preserves zp_mon_idx: a monster's own turn spawns (summons) and then writes
// that monster back through it; the new slot is kept on the stack instead
// (M7 queue, 2026-10-31: a summoned record was moved onto its caster).
monster_spawn_one:
    sta ms_type

    // Find free slot
    jsr monster_find_free_slot
    bcc !mso_fail+              // Table full

    // X = slot index, zp_ptr0 = entry pointer (from find_free_slot)
    // Set position and type
    ldy #MX_X
    lda ms_spawn_x
    sta (zp_ptr0),y
    iny                         // MX_Y
    lda ms_spawn_y
    sta (zp_ptr0),y
    iny                         // MX_TYPE
    lda ms_type
    sta (zp_ptr0),y
.assert "monster_spawn_one: MX_X, MX_Y, MX_TYPE are consecutive", MX_TYPE, MX_X + 2
.assert "monster_spawn_one: MX_Y follows MX_X", MX_Y, MX_X + 1

    // HP: cr_hd_num[type] d cr_hd_sides[type], or the full N * S for a
    // CR_MAX_HP creature (VMS misc.inc place_monster: cdefense $4000 takes
    // max_hp; Umoria monster_manager.cpp maxDiceRoll). N * S <= 255 * 255
    // fits the 16-bit HP (Balrog 75d40 = 3000).
    txa                         // Save slot index
    pha
    ldy ms_type
    ldx cr_hd_sides,y           // X = S sides
    lda cr_speed,y
    asl                         // Carry = CR_MAX_HP (bit 7)
    lda cr_hd_num,y             // A = N dice
    bcs !mso_max_hp+
    ldy #0                      // No bonus
    jsr math_dice               // Result in zp_math_a (lo), zp_math_b (hi)
    jmp !mso_have_hp+
!mso_max_hp:
    jsr math_multiply           // zp_math_a/b = N * S
!mso_have_hp:
.assert "monster_spawn_one: CR_MAX_HP is cr_speed bit 7 (asl into carry)", CR_MAX_HP, $80

    // zp_ptr0 still names the slot: math_dice, math_multiply, rng_range and
    // monster_initial_sleep never write it.
    ldy #MX_HP_LO
    lda zp_math_a
    sta (zp_ptr0),y
    iny                         // MX_HP_HI
    lda zp_math_b
    sta (zp_ptr0),y

    // Clear flags (start asleep), speed counter, sleep, stun, confuse,
    // and reserved bytes 10-11; initial sleep is written over its zero.
    lda #0
    ldy #MONSTER_ENTRY_SIZE - 1
!mso_clear:
    sta (zp_ptr0),y
    dey
    cpy #MX_HP_HI
    bne !mso_clear-
.assert "monster_spawn_one: MX_HP_HI follows MX_HP_LO", MX_HP_HI, MX_HP_LO + 1
.assert "monster_spawn_one: MX_FLAGS..MX_CONFUSE follow MX_HP_HI", MX_FLAGS == MX_HP_HI + 1 && MX_SPEED_CNT == MX_FLAGS + 1 && MX_SLEEP_CUR == MX_SPEED_CNT + 1 && MX_STUN == MX_SLEEP_CUR + 1 && MX_CONFUSE == MX_STUN + 1, true
.assert "monster_spawn_one: MX_RESERVED_0..1 complete 12-byte record", MX_RESERVED_0 == MX_CONFUSE + 1 && MX_RESERVED_1 == MX_RESERVED_0 + 1 && MONSTER_ENTRY_SIZE == 12, true

    // Set initial sleep from creature sleep value. Upstream randomizes
    // starting sleep; approximate VMS sleep/5 + randint(sleep) as
    // randint(sleep) + sleep/4 without a resident-size div helper.
    ldx ms_type
    lda cr_sleep,x
    jsr monster_initial_sleep
    ldy #MX_SLEEP_CUR
    sta (zp_ptr0),y

    // Set FLAG_OCCUPIED on map tile
    ldx ms_spawn_y
    jsr map_row_ptr0_x
    ldy ms_spawn_x
    :MapRead_ptr0_y()
    ora #FLAG_OCCUPIED
    :MapWrite_ptr0_y()

    // Increment monster count
    inc zp_mon_count

    pla                         // Return slot index in X
    tax
    sec                         // Success
!mso_fail:                      // Reached by bcc: carry already clear
    rts

// monster_spawn_awake — monster_spawn_one, the creature awake: VMS
// place_monster with slp = false (csleep 0) for summons, breeding, clones,
// polymorph and the turn's wanderer. Output: X = slot when placed (carry
// then undefined); carry clear = table full.
monster_spawn_awake:
    jsr monster_spawn_one
    bcc !mso_fail-
    jmp monster_wake

// find_adjacent_empty — Find adjacent empty floor tile
// Input: fae_cx, fae_cy = center position
// Output: carry set = found (ms_spawn_x/y set), carry clear = none
// Tries 8 adjacent tiles starting at random direction
// Clobbers: A, X, Y, zp_ptr0, zp_temp3, zp_temp4
// find_adjacent_empty_mon — The same around the current monster (zp_mon_x/y):
// a breeder's clone, a Teleport To landing square.
// find_adjacent_empty_player — Around the player: a monster's summons (VMS
// summon_monster/summon_undead at char_row/char_col).
find_adjacent_empty_player:
    lda zp_player_x
    ldy zp_player_y
    bne !fae_center+            // Always: row 0 is the map's edge wall
find_adjacent_empty_mon:
    lda zp_mon_x
    ldy zp_mon_y
!fae_center:
    sta fae_cx
    sty fae_cy
find_adjacent_empty:
    lda #8
    jsr rng_range               // Random start [0,7]
    sta fae_dir
    lda #8
    sta fae_tries
!fae_loop:
    ldx fae_dir
    lda fae_cx
    clc
    adc dir_dx,x
    sta ms_spawn_x
    lda fae_cy
    clc
    adc dir_dy,x
    sta ms_spawn_y
    // Check tile: floor + unoccupied
    ldx ms_spawn_y
    jsr map_row_ptr0_x
    ldy ms_spawn_x
    :MapRead_ptr0_y()
    and #TILE_TYPE_MASK | FLAG_OCCUPIED
    bne !fae_next+
    // Not player pos
    lda ms_spawn_x
    cmp zp_player_x
    bne !fae_found+
    lda ms_spawn_y
    cmp zp_player_y
    beq !fae_next+
!fae_found:
    sec
    rts
!fae_next:
    inc fae_dir
    lda fae_dir
    and #$07
    sta fae_dir
    dec fae_tries
    bne !fae_loop-
    clc
    rts
fae_cx:    .byte 0
fae_cy:    .byte 0
fae_dir:   .byte 0
fae_tries: .byte 0

// spawn_group_extras — Spawn 1-3 extra same-type monsters adjacent
// Input: ms_type = creature type, ms_spawn_x/y = center position
// Clobbers: everything
spawn_group_extras:
    lda ms_spawn_x
    sta fae_cx
    lda ms_spawn_y
    sta fae_cy
    lda #3
    jsr rng_range               // [0,2]
    clc
    adc #1                      // [1,3]
    sta sge_count
!sge_loop:
    jsr find_adjacent_empty
    bcc !sge_done+
    lda ms_type
    jsr monster_spawn_one
    bcc !sge_done+              // Table full
    dec sge_count
    bne !sge_loop-
!sge_done:
    rts
sge_count: .byte 0

// monster_spawn_level — Spawn monsters for current dungeon level
// Dungeon: count = 2 + rng(4) + dlvl/3, capped at 14.
// Town (dlvl=0): 4 + rng(4) townspeople.
// Clobbers: everything
monster_spawn_level:
    // Initialize table
    jsr monster_init_table

    // Town = townspeople
    lda zp_player_dlvl
    bne !msl_dungeon+
    jmp monster_spawn_town

!msl_dungeon:
#if HAL_PLATFORM_MONSTER_SPAWN_IN_AUX
    jsr monster_spawn_dungeon_aux
    jmp tramp_spawn_special_room_monsters
monster_spawn_dungeon_aux:
    :BankedBlk3Call(monster_spawn_dungeon_body)
monster_spawn_dungeon_body:
#endif
#if HAL_PLATFORM_MONSTER_CATALOG
    jsr catalog_reset_slots
    jsr catalog_population
    sta msl_target
#if HAL_PLATFORM_CATALOG_WIN_TRAMPOLINE
    jsr tramp_catalog_place_win
#else
    jsr catalog_place_win_creature
    // A direct call reaches it only where it is resident: from the C64's
    // $F000 runtime it ran KERNAL bytes instead (2026-11-07).
    .assert "catalog_place_win_creature is called directly only below $E000", catalog_place_win_creature < $E000, true
#endif
#else
    // Base count = 2
    lda #2
    sta msl_target

    // + rng(4) → [0,3]
    lda #4
    jsr rng_range
    clc
    adc msl_target
    sta msl_target

    // + dlvl / 3
    lda zp_player_dlvl
    sta zp_math_a
    lda #0
    sta zp_math_b
    ldx #3
    jsr math_div_16x8           // zp_math_a = quotient lo
    lda zp_math_a
    clc
    adc msl_target
    sta msl_target

    // Cap at 14
    cmp #15
    bcc !msl_capped+
    lda #14
    sta msl_target
!msl_capped:
#endif

    lda #0
    sta msl_idx

!msl_loop:
    lda msl_idx
    cmp msl_target
    bcs !msl_done+
#if HAL_PLATFORM_MONSTER_CATALOG
    lda zp_mon_count
    cmp #MAX_MONSTERS - 6       // Generation leaves 6 rows for breeders and summons
    bcs !msl_done+
#endif

    // Find floor tile
    jsr find_monster_floor
    bcc !msl_skip+              // No tile found, skip

    // Pick creature type
    jsr pick_creature_type

    // Spawn it
    jsr monster_spawn_one
    bcc !msl_skip+              // Spawn failed
    // Group spawn check
    ldx ms_type
    lda cr_mflags,x
    and #CF_GROUP
    beq !msl_skip+
    jsr spawn_group_extras

!msl_skip:
    jsr generation_busy_tick_api
    inc msl_idx
    bne !msl_loop-

!msl_done:
#if HAL_PLATFORM_MONSTER_SPAWN_IN_AUX
    rts
#else
    jmp tramp_spawn_special_room_monsters
#endif

msl_target: .byte 0
msl_idx:    .byte 0

// monster_spawn_town — Spawn 4-7 townspeople for dlvl=0
// Clobbers: everything
monster_spawn_town:
    // Count = 4 + rng(4) = [4, 7]
    lda #4
    jsr rng_range               // [0, 3]
    clc
    adc #4                      // [4, 7]
    sta msl_target

    lda #0
    sta msl_idx

!mst_loop:
    lda msl_idx
    cmp msl_target
    bcs !mst_done+

    // Find a floor tile
    jsr find_monster_floor
    bcc !mst_skip+

    // Pick random town creature [TOWN_CREATURE_BASE, TOWN_CREATURE_BASE+7]
    lda #TOWN_CREATURE_COUNT    // 8
    jsr rng_range               // [0, 7]
    clc
    adc #TOWN_CREATURE_BASE     // [57, 64]

    jsr monster_spawn_one

!mst_skip:
    jsr generation_busy_tick_api
    inc msl_idx
    bne !mst_loop-

!mst_done:
    rts

// monster_find_at — Find monster at map position
// Input:  A = x, Y = y
// Output: carry set = found, X = slot index
//         carry clear = not found
// Clobbers: zp_ptr0, mfa_x, mfa_y
monster_find_at:
    sta mfa_x
    sty mfa_y
    ldx #0
!mfa_loop:
    cpx #MAX_MONSTERS
    bcs !mfa_miss+

    jsr monster_get_ptr
    ldy #MX_TYPE
    lda (zp_ptr0),y
    cmp #EMPTY_SLOT
    beq !mfa_next+

    // Check x
    ldy #MX_X
    lda (zp_ptr0),y
    cmp mfa_x
    bne !mfa_next+

    // Check y
    ldy #MX_Y
    lda (zp_ptr0),y
    cmp mfa_y
    bne !mfa_next+

    // Found
    sec
    rts

!mfa_next:
    inx
    bne !mfa_loop-

!mfa_miss:
    clc
    rts

#if HAL_PLATFORM_MONSTER_SPLIT_RESIDENT_SEGMENTS && !C128_UNIT_TEST
.segment RuntimeLowData
#elif !HAL_PLATFORM_MONSTER_VISIBILITY_DIRECT && !C64_UNIT_TEST && !C128_UNIT_TEST
monster_update_visibility_all:
#if HAL_PLATFORM_MONSTER_CPU_PORT_BANK
    // Save/restore the caller's CPU-port banking instead of forcing
    // BANK_NO_BASIC on exit: overlay callers (Wizard restore path) return
    // into the $E000 window and would execute KERNAL ROM if it were mapped.
    php
    sei
    lda hal_memory_cpu_port
    pha
    lda #BANK_NO_ROMS
    sta hal_memory_cpu_port
    jsr monster_update_visibility_all_impl
    pla
    sta hal_memory_cpu_port
    plp
    rts
#else
    sei
    jsr plus4_bank_ram
    jsr monster_update_visibility_all_impl
    pha
    cli
    pla
    rts
#endif

#if !PLUS4_INLINE_RUNTIME_BANKED_TEST && !HAL_PLATFORM_MONSTER_VISIBILITY_DIRECT
.segment RuntimeBanked
#endif
#endif

// monster_update_visibility_all_impl — Recompute renderable monster flags.
// Returns: A = 1 if any monster renderability changed, A = 0 otherwise.
// Clobbers: A, X, Y, zp_ptr0/hi, zp_ptr1/hi, zp_temp0-4, zp_los_*
#if HAL_PLATFORM_MONSTER_VISIBILITY_DIRECT || C64_UNIT_TEST || C128_UNIT_TEST
monster_update_visibility_all:
#else
monster_update_visibility_all_impl:
#endif
    lda #0
    sta muv_changed
    ldx #MAX_MONSTERS - 1
!muva_loop:
    jsr monster_update_visibility_one
    bcc !muva_next+
    lda #1
    sta muv_changed
!muva_next:
    dex
    bpl !muva_loop-
    lda #0
    sta muv_clear_detected
    lda muv_changed
    rts

// monster_update_visibility_one — Recompute MF_VISIBLE/MF_DETECTED for slot X.
// Returns: carry set if renderability bits changed.
monster_update_visibility_one:
    stx muv_slot
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda (zp_ptr0),y
    cmp #EMPTY_SLOT
    bne !muvo_active+
    ldx muv_slot
    clc
    rts
!muvo_active:
    sta muv_type

    ldy #MX_FLAGS
    lda (zp_ptr0),y
    sta muv_old_flags
    and #~MF_VISIBLE & $ff
    sta muv_new_flags
    lda muv_clear_detected
    beq !muvo_detect_clear_done+
    lda muv_new_flags
    and #~MF_DETECTED & $ff
    sta muv_new_flags
!muvo_detect_clear_done:

    // Timed Detect Monsters owns MF_DETECTED while active.
    lda eff_detect_timer
    beq !muvo_detect_done+
    lda muv_new_flags
    ora #MF_DETECTED
    sta muv_new_flags
!muvo_detect_done:

    lda zp_eff_blind
    beq !muvo_not_blind+
    jmp !muvo_store+
!muvo_not_blind:

    ldx muv_slot
    jsr monster_get_ptr
    ldy #MX_X
    lda (zp_ptr0),y
    sta zp_los_dx
    ldy #MX_Y
    lda (zp_ptr0),y
    sta zp_los_dy

    // Town is an open, fully-lit panel.
    lda zp_player_dlvl
    bne !muvo_dungeon+
    jmp !muvo_visible+
!muvo_dungeon:

    // Chebyshev distance to monster.
    lda zp_los_dx
    sec
    sbc zp_player_x
    bcs !muvo_dx_pos+
    eor #$ff
    clc
    adc #1
!muvo_dx_pos:
    sta zp_temp4

    lda zp_los_dy
    sec
    sbc zp_player_y
    bcs !muvo_dy_pos+
    eor #$ff
    clc
    adc #1
!muvo_dy_pos:
    cmp zp_temp4
    bcs !muvo_dist+
    lda zp_temp4
!muvo_dist:
    sta muv_dist
    tax
    sta zp_los_step
    bne !+
    jmp !muvo_visible+
!:
    cmp #21                     // Moria max_sight is 20
    bcs !muvo_store_far2+

    // Cheap candidate tests first; LOS is the expensive final gate.
    ldx zp_los_dy
    lda map_row_lo,x
    sta zp_ptr1
    lda map_row_hi,x
    sta zp_ptr1_hi
    ldy zp_los_dx
    :MapRead_ptr1_y()
    and #(FLAG_LIT | FLAG_VISITED)
    cmp #(FLAG_LIT | FLAG_VISITED)
    beq !muvo_check_los+

!muvo_check_radius:
    lda zp_light_radius
    cmp muv_dist
    bcs !muvo_check_los+

    ldx muv_type
    lda cr_mflags,x
    and #CF_INFRA
    beq !muvo_store+
!muvo_check_infra_range:
    jsr player_get_infra_range
    cmp muv_dist
    bcc !muvo_store+

!muvo_check_los:
    // Any square within one step is in line of sight (VMS Moria los only
    // tests the player's own square at distance 1; Umoria los() returns
    // true for adjacency). Light/infravision range was checked above, so
    // an adjacent monster across a wall corner is seen, as it can attack.
    lda muv_dist                // 1..20 here (distance 0 returned visible above)
    lsr
    beq !muvo_visible+          // distance 1
    // Closed doors/walls block normal sight and infravision.
    lda zp_player_x
    sta zp_temp0                // mm_los_cx
    lda zp_player_y
    sta zp_temp1                // mm_los_cy
    jsr mm_los_clear_to_target
    bcc !muvo_store+
    jmp !muvo_visible+

!muvo_store_far2:
    jmp !muvo_store+

!muvo_visible:
    jsr muvo_apply_visible

!muvo_store:
    ldx muv_slot
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda muv_new_flags
    sta (zp_ptr0),y
    lda muv_old_flags
    and #(MF_VISIBLE | MF_DETECTED)
    sta zp_temp4
    lda muv_new_flags
    and #(MF_VISIBLE | MF_DETECTED)
    cmp zp_temp4
    bne !muvo_changed+
    clc
    rts
!muvo_changed:
    sec
    rts

#if HAL_PLATFORM_MONSTER_VISIBILITY_SCRATCH_RESIDENT && !C64_UNIT_TEST && !C128_UNIT_TEST
.segment Default
#endif
muv_slot:      .byte 0
muv_type:      .byte 0
muv_dist:      .byte 0
muv_old_flags: .byte 0
muv_new_flags: .byte 0
muv_changed:   .byte 0
muv_clear_detected: .byte 0

#if HAL_PLATFORM_MONSTER_SPLIT_RESIDENT_SEGMENTS && !C128_UNIT_TEST
:ResidentWorldSegment()
#elif !C64_UNIT_TEST
.segment Default
#endif

// muvo_apply_visible — Grant MF_VISIBLE in muv_new_flags unless blocked by
// CD_INVISIBLE ($80 in cr_cdefense) without PFLAG_SEE_INVIS or temporary
// see/detect-invisible sight (VMS creature.inc update_mon %X'10000').
// Lives in Default alongside player_search_mode_off so C128 RuntimeLowData
// ($1000-$19FF) stays below FLOOR_ITEM_BASE ($1A00).
.assert "muvo_apply_visible: CD_INVISIBLE is cr_cdefense bit 7", CD_INVISIBLE, $80
muvo_apply_visible:
    ldy muv_type
    lda cr_cdefense,y
    bpl !muvo_can_see+
#if ITEM_DEFS_CONSTS_INCLUDED && !PLUS4_INLINE_RUNTIME_BANKED_TEST
    lda player_pflags
    and #PFLAG_SEE_INVIS
    ora zp_eff_see_inv
#else
    lda zp_eff_see_inv
#endif
    ora zp_eff_invis
    beq !muvo_vis_done+
!muvo_can_see:
    // A monster coming into sight ends search mode and disturbs repeat
    // commands (VMS creature.inc update_mon search_off; Umoria updateMon
    // playerDisturb(1, 0)).
    lda muv_old_flags
    and #MF_VISIBLE
    bne !muvo_seen_before+
    inc zp_disturb
    jsr player_search_mode_off
!muvo_seen_before:
    lda muv_new_flags
    ora #MF_VISIBLE
    sta muv_new_flags
!muvo_vis_done:
    rts

// monster_remove — Remove monster at slot X
// Clears FLAG_OCCUPIED on map, marks slot empty, decrements count.
// Input:  X = slot index
// Clobbers: A, Y, zp_ptr0
monster_remove:
    jsr monster_get_ptr

    // Get position for clearing flag
    ldy #MX_X
    lda (zp_ptr0),y
    sta mfa_x                   // Reuse scratch
    ldy #MX_Y
    lda (zp_ptr0),y
    sta mfa_y

    // Mark slot empty (fill with $ff)
    lda #EMPTY_SLOT
    ldy #MONSTER_ENTRY_SIZE - 1
!mr_clear:
    sta (zp_ptr0),y
    dey
    bpl !mr_clear-

    // Clear FLAG_OCCUPIED on map tile
    ldx mfa_y
    jsr map_row_ptr0_x
    ldy mfa_x
    :MapRead_ptr0_y()
    and #~FLAG_OCCUPIED & $ff   // Clear bit 0
    :MapWrite_ptr0_y()

    // Decrement count
    dec zp_mon_count
    rts

// ============================================================
// Compile-time validation
// ============================================================
.assert "Monster table matches MAX_MONSTERS", (MAX_MONSTERS == 32 && MAX_MONSTERS * MONSTER_ENTRY_SIZE == 384) || (MAX_MONSTERS == 48 && MAX_MONSTERS * MONSTER_ENTRY_SIZE == 576), true
.assert "Monster table >256 bytes", MAX_MONSTERS * MONSTER_ENTRY_SIZE > 256, true
#if HAL_PLATFORM_MONSTER_CATALOG || COMPILE_EMBEDDED_DUNGEON_TEST_ROSTER
.assert "Catalog dungeon rows fit live monster slots", CATALOG_DUNGEON_CREATURES <= MAX_MONSTERS, true
.assert "Max creatures", MAX_CREATURES, 40
.assert "Town creature base", TOWN_CREATURE_BASE, 32
#else
.assert "Max creatures", MAX_CREATURES, 65
.assert "Town creature base", TOWN_CREATURE_BASE, 57
#endif
.assert "Town creature base follows dungeon rows", TOWN_CREATURE_BASE, MAX_DUNGEON_CREATURES
.assert "Town creature count", MAX_TOWN_CREATURES, TOWN_CREATURE_COUNT
.assert "cr_display size", cr_color - cr_display, MAX_CREATURES
.assert "cr_color size", cr_speed - cr_color, MAX_CREATURES
.assert "cr_speed size", cr_mflags - cr_speed, MAX_CREATURES
.assert "cr_mflags size", cr_level - cr_mflags, MAX_CREATURES
.assert "cr_level size", cr_hd_num - cr_level, MAX_CREATURES
.assert "cr_hd_num size", cr_hd_sides - cr_hd_num, MAX_CREATURES
.assert "cr_hd_sides size", cr_ac - cr_hd_sides, MAX_CREATURES
.assert "cr_ac size", cr_sleep - cr_ac, MAX_CREATURES
.assert "cr_sleep size", cr_aaf - cr_sleep, MAX_CREATURES
.assert "cr_aaf size", cr_xp_lo - cr_aaf, MAX_CREATURES
.assert "cr_xp_lo size", cr_xp_hi - cr_xp_lo, MAX_CREATURES
.assert "cr_xp_hi size", cr_atk0_dice - cr_xp_hi, MAX_CREATURES
.assert "cr_atk0_dice size", cr_atk0_sides - cr_atk0_dice, MAX_CREATURES
.assert "cr_atk0_sides size", cr_atk0_type - cr_atk0_sides, MAX_CREATURES
.assert "cr_atk0_type size", cr_atk1_type - cr_atk0_type, MAX_CREATURES
.assert "cr_atk1_type size", cr_atk1_dice - cr_atk1_type, MAX_CREATURES
.assert "cr_atk1_dice size", cr_atk1_sides - cr_atk1_dice, MAX_CREATURES
.assert "cr_atk1_sides size", cr_spell_chance - cr_atk1_sides, MAX_CREATURES
.assert "cr_spell_chance size", cr_spell_flags - cr_spell_chance, MAX_CREATURES
.assert "cr_spell_flags size", cr_name_lo - cr_spell_flags, MAX_CREATURES
.assert "cr_name_lo size", cr_name_hi - cr_name_lo, MAX_CREATURES
.assert "cr_name_hi size", cr_name_tables_end - cr_name_hi, MAX_CREATURES
.assert "cr_atk2_type size", cr_atk2_dice - cr_atk2_type, MAX_CREATURES
.assert "cr_atk2_dice size", cr_atk2_sides - cr_atk2_dice, MAX_CREATURES
.assert "cr_atk2_sides size", cr_atk3_type - cr_atk2_sides, MAX_CREATURES
.assert "cr_atk3_type size", cr_atk3_dice - cr_atk3_type, MAX_CREATURES
.assert "cr_atk3_dice size", cr_atk3_sides - cr_atk3_dice, MAX_CREATURES
.assert "cr_atk3_sides size", cr_spell_flags2 - cr_atk3_sides, MAX_CREATURES
.assert "cr_spell_flags2 size", cr_cdefense - cr_spell_flags2, MAX_CREATURES
.assert "cr_cdefense size", cr_ext_tables_end - cr_cdefense, MAX_CREATURES
.assert "Extended creature SoA block is contiguous", cr_ext_tables_end - cr_atk2_type, CATALOG_EXT_FIELDS * MAX_CREATURES

// ============================================================
// load_tier_to_buffer — Copy tier SoA data into active creature buffers
// ============================================================
// Input: zp_ptr0 = pointer to tier data start
//        A = creature count for this tier
// The tier data is sequential SoA arrays in this order:
//   display, color, speed, mflags, level, hd_num, hd_sides, ac, sleep, aaf,
//   xp_lo, xp_hi, atk0_type, atk0_dice, atk0_sides,
//   atk1_type, atk1_dice, atk1_sides, spell_chance, spell_flags, treasure,
//   name_lo, name_hi
// Each array is `count` bytes long.
// Clobbers: A, X, Y, zp_ptr0, zp_ptr1
#if !HAL_PLATFORM_MONSTER_CATALOG
load_tier_to_buffer:
    sta active_dungeon_count
    sta ltb_count

    ldx #0                      // Array index
!ltb_array:
    // Get destination base from table
    lda ltb_dst_lo,x
    sta zp_ptr1
    lda ltb_dst_hi,x
    sta zp_ptr1_hi

    // Copy ltb_count bytes from (zp_ptr0) to (zp_ptr1)
    stx ltb_array_idx           // Save array counter
    ldy #0
!ltb_byte:
    lda (zp_ptr0),y
    sta (zp_ptr1),y
    iny
    cpy ltb_count
    bne !ltb_byte-

    // Advance source pointer by count
    clc
    lda zp_ptr0
    adc ltb_count
    sta zp_ptr0
    lda zp_ptr0_hi
    adc #0
    sta zp_ptr0_hi

    ldx ltb_array_idx           // Restore array counter
    inx
    cpx #NUM_SOA_FIELDS         // 23 arrays
    bne !ltb_array-

    rts
#endif

#if PLATFORM_SCRATCH_BUFS_IN_PAGE2
.label ltb_count     = PLATFORM_LTB_SCRATCH_BASE   // set on every call
.label ltb_array_idx = ltb_count + 1
#else
ltb_count:     .byte 0
ltb_array_idx: .byte 0
#endif

// Destination pointer table — maps field index to active buffer base address
ltb_dst_lo:
    .byte <cr_display, <cr_color, <cr_speed, <cr_mflags, <cr_level
    .byte <cr_hd_num, <cr_hd_sides, <cr_ac, <cr_sleep, <cr_aaf
    .byte <cr_xp_lo, <cr_xp_hi
    .byte <cr_atk0_type, <cr_atk0_dice, <cr_atk0_sides
    .byte <cr_atk1_type, <cr_atk1_dice, <cr_atk1_sides
    .byte <cr_spell_chance, <cr_spell_flags, <cr_treasure
    .byte <cr_name_lo, <cr_name_hi
ltb_dst_hi:
    .byte >cr_display, >cr_color, >cr_speed, >cr_mflags, >cr_level
    .byte >cr_hd_num, >cr_hd_sides, >cr_ac, >cr_sleep, >cr_aaf
    .byte >cr_xp_lo, >cr_xp_hi
    .byte >cr_atk0_type, >cr_atk0_dice, >cr_atk0_sides
    .byte >cr_atk1_type, >cr_atk1_dice, >cr_atk1_sides
    .byte >cr_spell_chance, >cr_spell_flags, >cr_treasure
    .byte >cr_name_lo, >cr_name_hi
ltb_dst_end:

.assert "tier loader dst lo count", ltb_dst_hi - ltb_dst_lo, NUM_SOA_FIELDS
.assert "tier loader dst hi count", ltb_dst_end - ltb_dst_hi, NUM_SOA_FIELDS


// ============================================================
// creature_get_name — Get creature name with KERNAL ROM banking
// ============================================================
// Input: X = creature type index
// Output: A = name string ptr lo, Y = name string ptr hi
// For tier-loaded creatures: reads name pointers from the tier
// overlay at $E000 and copies name to creature_name_buf.
// For resident/town creatures: returns pointer directly if in
// normal RAM, or copies via banking if under KERNAL ROM.
// Clobbers: A, Y, zp_ptr1
creature_get_name:
#if HAL_PLATFORM_MONSTER_BANK1_TIER_NAMES
    lda #0
    sta cgn_src_banked
#endif

#if !HAL_PLATFORM_MONSTER_CATALOG    // Catalog: current_tier stays 0
    lda current_tier
    bne !cgn_has_tier+
    jmp !cgn_no_tier+           // No tier → use cr_name tables (no banking)
!cgn_has_tier:
    cpx active_dungeon_count
    bcc !cgn_tier_indexed+      // X < count → read via tier name arrays

    // Tier loaded but X >= active_dungeon_count.
    // Creature may have a valid $E0xx name pointer from current tier.
    lda cr_name_hi,x
    bne !+
    jmp !cgn_stale+             // Null pointer → "?"
!:  cmp #$e0
    bcs !+
    jmp !cgn_setup_normal+      // Normal RAM pointer
 !:  // $E0xx pointer, tier still at $E000 — bank out KERNAL and read
    sta zp_ptr1_hi
    lda cr_name_lo,x
    sta zp_ptr1
#if HAL_PLATFORM_MONSTER_BANK1_TIER_NAMES
    jmp !cgn_do_bank_c128+
#else
    jmp !cgn_do_bank_c64+
#endif
#if HAL_PLATFORM_MONSTER_BANK1_TIER_NAMES
!cgn_do_bank_c128:
    lda #1
    sta cgn_src_banked
    jmp !cgn_translate_b1_ptr+
#endif

!cgn_tier_indexed:
    // --- Tier creature: read ptr from active tier name tables ---
    // C128: read from the active Bank 1 tier cache slot via helper wrappers.
    // C64: existing $E000 banked read path.
#if HAL_PLATFORM_MONSTER_BANK1_TIER_NAMES
    php
    sei
    txa
    tay
    lda tier_name_lo_addr
    sta zp_ptr1
    lda tier_name_lo_addr+1
    sta zp_ptr1_hi
    jsr mmu_safe_db_read_ptr1
    pha
    lda tier_name_hi_addr
    sta zp_ptr1
    lda tier_name_hi_addr+1
    sta zp_ptr1_hi
    jsr mmu_safe_db_read_ptr1
    sta zp_ptr1_hi
    pla
    sta zp_ptr1
    plp
    lda #1
    sta cgn_src_banked
    jmp !cgn_translate_b1_ptr+
#else
    jmp !cgn_tier_c64+
#endif

!cgn_translate_b1_ptr:
#if HAL_PLATFORM_MONSTER_BANK1_TIER_NAMES
    // C128 tier name pointers are typically encoded as historical $E0xx
    // payload addresses; convert those to the active Bank 1 tier cache slot.
    // Do not assume every cached tier lives at $8000. Tier 2/3/4 occupy later
    // Bank 1 slots, so translate by offset-from-$E000 plus the current tier's
    // actual cache base. If pointers are already inside the reclaimed Bank 1
    // cache window, keep them. Any other range is invalid for banked fetch.
    lda zp_ptr1_hi
    cmp #$e0
    bcc !cgn_ptr_maybe_b1+
    sec
    lda zp_ptr1
    sbc #<BANKED_DATA_BASE
    sta cgn_saved_x
    lda zp_ptr1_hi
    sbc #>BANKED_DATA_BASE
    sta cgn_saved_p01
    ldx current_tier
    lda c128_tier_cache_slot_lo,x
    clc
    adc cgn_saved_x
    sta zp_ptr1
    lda c128_tier_cache_slot_hi,x
    adc cgn_saved_p01
    sta zp_ptr1_hi
    jmp !cgn_copy+
!cgn_ptr_maybe_b1:
    cmp #>BANK1_FREE_HIGH_BASE
    bcs !cgn_ptr_check_hi+
    jmp !cgn_stale+
!cgn_ptr_check_hi:
    cmp #>(BANK1_FREE_HIGH_END + 1)
    bcc !cgn_copy+
    jmp !cgn_stale+
#endif
    jmp !cgn_copy+

#if HAL_PLATFORM_MONSTER_HIDDEN_NAME_POOL
!cgn_tier_c64:
    // C64 active tier names are copied to hidden RAM under I/O during tier
    // activation. Use the resident cr_name pointer; do not depend on the
    // transient $E000 tier staging image.
    lda cr_name_hi,x
    bne !cgn_setup_normal+
    jmp !cgn_stale+
#endif

!cgn_do_bank_c64:
#if HAL_PLATFORM_MONSTER_HIDDEN_NAME_POOL
    // C64/Plus4: bank out KERNAL for $E0xx pointer reads.
    php
    sei
#if HAL_PLATFORM_MONSTER_CPU_PORT_BANK
    lda hal_memory_cpu_port
    sta cgn_saved_p01
#endif
    :BankOutKernal()
    jmp !cgn_copy+
#endif
#endif

!cgn_no_tier:
#if HAL_PLATFORM_MONSTER_CATALOG && HAL_PLATFORM_MONSTER_BANK1_TIER_NAMES
    // Catalog species slots (0..TOWN_CREATURE_BASE-1): their names are in the
    // Bank 1 name pool.
    cpx #TOWN_CREATURE_BASE
    bcs !cgn_not_slot+
    lda cr_name_hi,x
    bne !+
    jmp !cgn_stale+
!:  sta zp_ptr1_hi
    lda cr_name_lo,x
    sta zp_ptr1
    lda #1
    sta cgn_src_banked
    jmp !cgn_copy+
!cgn_not_slot:
#endif
    // No tier loaded — cr_name tables only (can't resolve $E0xx)
    lda cr_name_hi,x
    bne !cgn_hi_ok+
    jmp !cgn_stale+             // Null pointer → "?"
!cgn_hi_ok:
    cmp #$e0
    bcs !+
    jmp !cgn_setup_normal+      // Normal RAM pointer — use directly
!:  // Stale $E0xx pointer: tier was previously loaded but current_tier was reset.
#if HAL_PLATFORM_MONSTER_OVERLAY_STALE_NAME
    // If an overlay is currently executing from $E000, reloading tier names
    // would overwrite the running overlay before the caller returns. Use a
    // generic monster name for overlay-local combat messages instead.
    lda current_overlay
    beq !cgn_reload_allowed+
    jmp !cgn_overlay_name+
!cgn_reload_allowed:
#endif
#if !HAL_PLATFORM_MONSTER_STALE_TIER_RELOAD || HAL_PLATFORM_MONSTER_CATALOG
    // C64 active tier names are no longer owned by $E000. A stale $E0xx
    // pointer means old state, not a recoverable gameplay owner.
    jmp !cgn_stale+
#else
    // Reload the smallest tier that covers creature index X (e.g. recall in town).
    stx cgn_saved_x
    lda #1
    sta current_tier
!cgn_find_tier:
    ldx current_tier
    cpx #5
    bcc !cgn_tier_idx_ok+
    jmp !cgn_reload_fail+       // Beyond tier 4 → give up
!cgn_tier_idx_ok:
    lda tier_count_table,x      // Creature count for this tier
    cmp cgn_saved_x             // compare count vs creature index
    bcc !cgn_next_tier+         // count < index → not in this tier
    beq !cgn_next_tier+         // count == index → index out of [0..count-1]
    // count > index → this tier covers creature X
    lda #1
    sta tier_silent_restore
    jsr tier_load               // Internal stale-name recovery; no visible load msg
    lda #0
    sta tier_silent_restore
    ldx current_tier
    bne !cgn_reload_ok+
    jmp !cgn_reload_fail+       // Load failed (disk error) → "?"
!cgn_reload_ok:
    ldx cgn_saved_x
    jmp !cgn_tier_indexed-      // Use tier-indexed path to read name
!cgn_next_tier:
    inc current_tier
    jmp !cgn_find_tier-
!cgn_reload_fail:
    ldx cgn_saved_x
    jmp !cgn_stale+
#endif

!cgn_setup_normal:
#if HAL_PLATFORM_MONSTER_HIDDEN_NAME_POOL
    cmp #>PLATFORM_TIER_NAME_POOL_BASE
    bcc !cgn_setup_linear_c64+
    cmp #>(PLATFORM_TIER_NAME_POOL_END + 1)
    bcc !cgn_setup_hidden_c64+
!cgn_setup_linear_c64:
#endif
    // Valid pointer in normal RAM — set up and share copy loop
    sta zp_ptr1_hi
    lda cr_name_lo,x
    sta zp_ptr1
#if HAL_PLATFORM_MONSTER_HIDDEN_NAME_POOL
    php
    sei
#if HAL_PLATFORM_MONSTER_CPU_PORT_BANK
    lda hal_memory_cpu_port
    sta cgn_saved_p01           // Save bank config without using stack
#endif
    jmp !cgn_copy+
#endif
    // C128 falls through to shared copy loop.

#if HAL_PLATFORM_MONSTER_HIDDEN_NAME_POOL
!cgn_setup_hidden_c64:
    // Hidden $D000-$D7FF RAM is only visible with I/O banked out.
    sta zp_ptr1_hi
    lda cr_name_lo,x
    sta zp_ptr1
    php
    sei
#if HAL_PLATFORM_MONSTER_CPU_PORT_BANK
    lda hal_memory_cpu_port
    sta cgn_saved_p01
    lda #BANK_ALL_RAM
    sta hal_memory_cpu_port
#endif
    jmp !cgn_copy+
#endif

!cgn_copy:
#if HAL_PLATFORM_MONSTER_BANK1_TIER_NAMES
    // C128 Bank 1 cache copy path (no $01 banking required).
    lda cgn_src_banked
    beq !cgn_copy_linear+
    php
    sei
    ldx #0
!cgn_copy_bank_lp:
    ldy #0
    jsr mmu_safe_db_read_ptr1
    sta creature_name_buf,x
    beq !cgn_copy_bank_done+
    inc zp_ptr1
    bne !cgn_copy_bank_ptr_ok+
    inc zp_ptr1_hi
!cgn_copy_bank_ptr_ok:
    inx
    cpx #31
    bne !cgn_copy_bank_lp-
    lda #0
    sta creature_name_buf,x
!cgn_copy_bank_done:
    plp
    lda #<creature_name_buf
    ldy #>creature_name_buf
    rts
#endif

!cgn_copy_linear:
    ldy #0
!cgn_copy_lp:
    lda (zp_ptr1),y
    sta creature_name_buf,y
    beq !cgn_done+
    iny
    cpy #31
    bne !cgn_copy_lp-
    lda #0
    sta creature_name_buf,y
!cgn_done:
#if HAL_PLATFORM_MONSTER_HIDDEN_NAME_POOL
#if HAL_PLATFORM_MONSTER_CPU_PORT_BANK
    lda cgn_saved_p01
    sta hal_memory_cpu_port
#endif
    plp
#endif
    lda #<creature_name_buf
    ldy #>creature_name_buf
    rts

!cgn_stale:
    // No valid name pointer — return "?" as safety fallback
    lda #$3f                    // '?'
    sta creature_name_buf
    lda #0
    sta creature_name_buf+1
    lda #<creature_name_buf
    ldy #>creature_name_buf
    rts

#if HAL_PLATFORM_MONSTER_OVERLAY_STALE_NAME
!cgn_overlay_name:
    lda #<cgn_monster_str
    ldy #>cgn_monster_str
    rts
#endif

#if HAL_PLATFORM_MONSTER_BANK1_TIER_NAMES
tier_name_lo_addr: .word 0
tier_name_hi_addr: .word 0
#endif
#if PLATFORM_SCRATCH_BUFS_IN_PAGE2
.label creature_name_buf = PLATFORM_CREATURE_NAME_BUF_BASE
#else
creature_name_buf: .fill 32, 0
#endif
cgn_saved_x: .byte 0           // scratch: saved creature index for tier reload
#if HAL_PLATFORM_MONSTER_BANK1_TIER_NAMES
cgn_src_banked: .byte 0        // 1 = copy name via C128 Bank 1 DB helper
#endif
cgn_saved_p01: .byte 0         // saved $01 for linear copy restore (stack-free)
#if HAL_PLATFORM_MONSTER_OVERLAY_STALE_NAME
cgn_monster_str: .text "monster" ; .byte 0
#endif
