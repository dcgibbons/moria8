// test_monster_ai.s — Runtime tests for monster_ai.s
//
// Tests: monster_ai_tick, wake check, movement, speed, FLAG_OCCUPIED,
//        confused movement, a never-moving creature, Teleport To.
//
// Results at $0400-$0447: $01 = pass, $00 = fail per test (72 tests)
// NOTE: msg_print writes to screen row 0 ($0400+), so we store results
// in tc_results[] and copy to $0400 at the very end.

.pc = $0801 "BASIC Stub"
:BasicUpstart2(bootstrap)

.pc = $0810 "Test Code"

.encoding "screencode_mixed"

#define COMPILE_EMBEDDED_DUNGEON_TEST_ROSTER
#define MONSTER_AI_PRODUCTION_REST_STATE

// Bootstrap — must be before imports so it's in RAM below $A000.
bootstrap:
    lda $01
    and #%11111110          // Clear bit 0 -> bank out BASIC ROM
    sta $01
    jmp test_start

// test_finish — Copy results to $0400 and halt.
test_finish:
    ldx #71
!copy:
    lda tc_results,x
    sta $0400,x
    dex
    bpl !copy-
    brk

.pc = * "Test Body"

.segmentdef TestCreateOverlay [start=$D000, min=$D000, max=$FFF9]
.segmentdef TestUnusedEgoArmour [start=$E100, min=$E100, max=$FFF9]
#define PLAYER_CHARGEN_EXTERNAL
#define TRAP_TRIGGER_EXTERNAL
#define ITEM_SPAWN_EXTERNAL
#define PICK_ITEM_TYPE_EXTERNAL
#import "../../../../core/6502/zeropage.s"
#import "../memory.s"
#define REU_DETECT_EXTERNAL              // not exercised here; frees room below MAP_BASE
#define ITEM_ACTIONS_OVERLAY_EXTERNAL   // player item commands never run here
#import "../../common/reu.s"
#import "../screen.s"
#import "../../../../core/6502/color.s"
#import "../config.s"
#import "../input.s"
#import "../../../../core/6502/rng.s"
#import "../../../../core/6502/math.s"
#import "../../../../core/6502/tables.s"
#import "../../../../core/6502/item_defs.s"
#import "../../../../core/6502/player.s"
#import "../../../../core/6502/ui_messages.s"
// ui_status.s is not imported: these tests never render the status line and
// its ~1 KB would push the test body past MAP_BASE (assert at the end).
// status_draw is its only referenced entry point.
status_mark_dirty:
status_draw:
    rts
#import "../../../../core/6502/ui_help_clear.s"
.segment TestCreateOverlay
// stat_display.s: its callers (status line, character sheet, creation) never
// run here, and the second ring hand (2026-11-08) left the body 7 bytes over.
#import "../../../../core/6502/stat_display.s"
player_create:
    brk
.segment Default
#import "../../../../core/6502/sound.s"
#import "../../../../core/6502/dungeon_data.s"
#import "dungeon_gen_stubs.s"
#import "../../../../core/6502/huffman.s"
// Park the jam handler (player command; never called by monster tests) in
// the $D000 test overlay so the body stays below MAP_BASE.
#define CMD_JAM_SEGMENT_CUSTOM
.macro CmdJamSegment() {
    .segment TestCreateOverlay
}
.macro CmdJamRestoreSegment() {
    .segment Default
}
#import "../../../../core/6502/dungeon_features.s"
#import "chest_summons_stubs.s"
#import "../../../../core/6502/monster.s"
#import "../../../../core/6502/tier_manager.s"
#import "../../common/overlay.s"
#import "../../../../core/6502/monster_ai.s"
#import "../../../../core/6502/recall.s"
#import "../../../../core/6502/monster_magic.s"
#define HAL_PLATFORM_ITEM_CAT_CUSTOM
#import "../../../../core/6502/item.s"
hal_item_cat_read_byte:
    brk
#import "../../../../core/6502/special_rooms.s"
// The resistance armour roll and its suffixes are not exercised here (no
// item spawns): parked in the $D000 I/O hole so no symbol shares an address
// with KERNAL ROM.
#define EGO_ARMOUR_SEGMENT_CUSTOM
.macro EgoArmourSegment() {
    .segment TestCreateOverlay
}
.macro EgoArmourRestoreSegment() {
    .segment Default
}
#define EGO_ARMOUR_DATA_SEGMENT_CUSTOM
.macro EgoArmourDataSegment() {
    .segment TestCreateOverlay
}
.macro EgoArmourDataRestoreSegment() {
    .segment Default
}
#import "../../../../core/6502/ego_items.s"
#import "../../../../core/6502/special_rooms_stubs.s"
.segment TestCreateOverlay
#import "../../../../core/6502/player_items.s"
.segment Default
#import "../../../../core/6502/spell_data.s"
#import "../../../../core/6502/projectile.s"
#import "../../../../core/6502/spell_effects.s"
#import "../../../../core/6502/player_magic_state.s"
#import "../../../../core/6502/player_magic_state_ops.s"
#import "../../../../core/6502/player_magic.s"
.segment TestUnusedEgoArmour
#import "../../../../core/6502/trap_trigger_cold.s"
#import "../../../../core/6502/player_chargen_cold.s"
#import "../../../../core/6502/item_spawn_cold.s"
#import "../../../../core/6502/pick_item_type_cold.s"
#import "../../../../core/6502/item_actions_overlay.s"
.segment Default
#import "../dungeon_render.s"
#import "../../../../core/6502/dungeon_los.s"
#import "../../../../core/6502/player_move.s"
#import "../../../../core/6502/combat.s"
#import "../../../../core/6502/scene_mat_tile.s"
eff_fear_timer: .byte 0
monster_attack_player:
    sec
    rts
    nop                         // Pad to 3 bytes so :PatchJump never clobbers player_update_hunger_state
player_update_hunger_state:
    sec
    rts
// The production damage entries' shape (monster_attack.s): 8-bit, or 16-bit
// with the high byte in mad_dmg_hi (breath); acid breath's armour damage
// finds no armour here.
mad_dmg_hi: .byte 0
mon_atk_acid_armour:
    clc
    rts
mon_atk_apply_damage:
    lda #0
    sta mad_dmg_hi
mon_atk_apply_damage_16:
    lda zp_player_hp_lo
    sec
    sbc zp_combat_dmg
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    lda zp_player_hp_hi
    sbc mad_dmg_hi
    sta zp_player_hp_hi
    sta player_data + PL_HP_HI
    bmi !mad_dead+
    ora zp_player_hp_lo
    beq !mad_dead+
    clc
    rts
!mad_dead:
    sec
    rts
player_death_check:
    lda zp_player_hp_hi
    bmi !pdc_dead+
    ora zp_player_hp_lo
    beq !pdc_dead+
    rts
!pdc_dead:
    lda zp_game_flags
    ora #$01
    sta zp_game_flags
    rts
store_init_all:
    rts

store_restock_all:
    rts

store_enter:
    rts

ui_help_show_paged:
ui_help_display:
help_draw_line:
help_draw_hborder:
ui_inv_display:
ui_inv_select_display:
ui_equip_display:
ui_char_display:
    rts
#import "../../../../core/6502/ui_trampoline_stubs.s"

// Strings referenced by imported modules but defined in main.s
press_key_str:
    .text "PRESS ANY KEY" ; .byte 0

// Test scratch
tai_save_x: .byte 0
tai_save_y: .byte 0
tai_ok:     .byte 0
tai_count:  .byte 0
tai_attack_calls: .byte 0
tai_huff_calls:  .byte 0
tai_door_tile:   .byte 0
tai_door_type:   .byte 0
tai_fixed_lo:    .byte 0
tai_fixed_hi:    .byte 0
tai_rng_values:   .fill 4, 0
tai_rng_idx:      .byte 0
tai_distance:     .byte 0
auto_rest_active: .byte 0
tc_results: .fill 72, $ff      // Result buffer (copied to $0400 at end)
t59_toward: .byte 0
t59_left:   .byte 0
t60_n:      .byte 0             // neighbours around the breeder (MON-016)
t60_asleep: .byte 0             // clones born asleep (VMS multiply_monster: awake)
t60_i:      .byte 0
t60_left:   .byte 0
t60_before: .byte 0
t60_births: .byte 0
tai_rng_orig: .fill 3, 0     // rng_range before any PatchJump
tai_rng_word_orig: .fill 3, 0 // rng_range_word before any PatchJump
t60_nx:     .byte 24, 26, 25    // west, east, north of (25,15)
t60_ny:     .byte 15, 15, 14

.macro PatchJump(target, replacement) {
    lda #$4c
    sta target
    lda #<replacement
    sta target + 1
    lda #>replacement
    sta target + 2
}

test_monster_attack_player:
    inc tai_attack_calls
    rts

test_huff_print_msg:
    inc tai_huff_calls
    rts

// test_rng_word_fixed — Position-independent scripted roll for the door
// bash tests: always returns tai_fixed_lo/hi (earlier suites consume the
// shared tai_rng_values sequence a boot-dependent number of times).
test_rng_word_fixed:
    lda tai_fixed_lo
    sta zp_temp2
    lda tai_fixed_hi
    sta zp_temp3
    rts

// tai_door_prep — Common door test setup.
// Input: A = tile byte for (20,15), X = creature type
// Sets: player (5,5), monster at (19,15), target (20,15), clears flags.
tai_door_prep:
    sta tai_door_tile
    stx tai_door_type
    jsr glyph_clear_all
    lda #0
    sta door_state_count
    sta mat_action_dirty
    sta zp_mon_flags
    sta zp_view_x
    sta zp_view_y
    lda #1
    sta zp_light_radius
    lda #5
    sta zp_player_x
    sta zp_player_y
    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda tai_door_tile
    sta (zp_ptr0),y
    lda tai_door_type
    sta zp_mon_type
    lda #19
    sta zp_mon_x
    lda #15
    sta zp_mon_y
    sta mat_target_y
    lda #20
    sta mat_target_x
    rts

// tai_read_door — A = current tile byte at (20,15)
tai_read_door:
    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda (zp_ptr0),y
    rts

// tai_attack_once — Open lit floor around (25,15), one awake normal-speed
// Kobold (type 4) there, player at (26, A), one AI tick through production
// monster_ai_tick. Z set if exactly one attack happened and the monster
// stayed at (25,15).
tai_attack_once:
    sta zp_player_y
    lda #26
    sta zp_player_x
    jsr monster_init_table
    lda #0
    sta zp_game_flags
    sta zp_eff_speed
    sta player_pflags
    sta tai_attack_calls
    lda #200
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    lda #0
    sta zp_player_hp_hi
    sta player_data + PL_HP_HI
    lda #8                      // Pre-fill the keyboard buffer for any -more- (as Test 7)
    sta $c6
    ldx #12
!tas_row:
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #22
!tas_col:
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    iny
    cpy #29
    bne !tas_col-
    inx
    cpx #19
    bne !tas_row-
    lda #1
    sta cr_speed + 4            // Normal speed: exactly one process per tick
    lda #25
    sta ms_spawn_x
    lda #15
    sta ms_spawn_y
    lda #4                      // Kobold
    jsr monster_spawn_one
    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda #MF_AWAKE
    sta (zp_ptr0),y
    jsr monster_ai_tick
    lda tai_attack_calls
    cmp #1
    bne !tma_done+
    ldx #0
    jsr monster_get_ptr
    ldy #MX_X
    lda (zp_ptr0),y
    cmp #25
    bne !tma_done+
    ldy #MX_Y
    lda (zp_ptr0),y
    cmp #15
!tma_done:
    rts

// tai_set_hp — Set monster slot 0 HP to A (hi = 0), select slot 0,
// reset the scripted RNG index.
tai_set_hp:
    pha
    jsr monster_init_table
    ldx #0
    jsr monster_get_ptr
    pla
    ldy #MX_HP_LO
    sta (zp_ptr0),y
    lda #0
    ldy #MX_HP_HI
    sta (zp_ptr0),y
    sta zp_mon_idx
    sta tai_rng_idx
    rts

test_rng_range:
    ldx tai_rng_idx
    lda tai_rng_values,x
    inc tai_rng_idx
    ora #0
    rts

test_rng_range_nine:
    lda #9
    rts

test_rng_range_word:
    ldx tai_rng_idx
    lda tai_rng_values,x
    sta zp_temp2
    inx
    lda tai_rng_values,x
    sta zp_temp3
    inx
    stx tai_rng_idx
    rts

// Spawn type 0 with live sleep 10, then process one normal-speed AI turn.
// Input: tai_distance. Output: carry set and zp_ptr0 -> slot 0 on success.
test_spawn_wake_case:
    jsr monster_init_table
    lda #0
    sta zp_game_flags
    sta auto_rest_active
    sta player_data + PL_RACE       // Human warrior: stealth 1
    sta player_data + PL_CLASS
    sta tai_rng_idx
    sta tai_rng_values              // HP die 1
    sta tai_rng_values + 1          // HP die 2
    lda #7
    sta tai_rng_values + 2          // sleep = 10/4 + 7 + 1 = 10
    lda #9
    sta tai_rng_values + 3          // qualifying stealth roll

    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y

    lda #20
    sta ms_spawn_x
    lda #15
    sta ms_spawn_y
    lda #0
    jsr monster_spawn_one
    bcc !tswc_fail+

    ldx #0
    jsr monster_get_ptr
    ldy #MX_SLEEP_CUR
    lda (zp_ptr0),y
    cmp #10
    bne !tswc_fail+

    lda #20
    clc
    adc tai_distance
    sta zp_player_x
    lda #15
    sta zp_player_y
    jsr monster_ai_tick

    ldx #0
    jsr monster_get_ptr
    sec
    rts
!tswc_fail:
    clc
    rts

tai_wake_distances:
    .byte 0, 1, 2, 3, 4, 5, 6, 8, 20
tai_wake_remaining:
    .byte 92, 92, 96, 97, 98, 98, 99, 99, 99

test_start:
    // Keep the generators' first bytes: the door tests (41-56) patch them to
    // scripted stubs, and tai_restore_rng puts them back for the later tests.
    ldx #2
!save_rng:
    lda rng_range,x
    sta tai_rng_orig,x
    lda rng_range_word,x
    sta tai_rng_word_orig,x
    dex
    bpl !save_rng-

    // Seed RNG deterministically
    lda #$42
    sta zp_rng_0
    lda #$13
    sta zp_rng_1
    lda #$7a
    sta zp_rng_2
    lda #$f1
    sta zp_rng_3

    // Initialize message system and sound
    jsr msg_init
    jsr hal_sound_init

    // Pre-stuff keyboard buffer for -more- prompts
    lda #8
    sta $c6
    lda #$20
    sta $0277
    sta $0278
    sta $0279
    sta $027a
    sta $027b
    sta $027c
    sta $027d
    sta $027e

    // Set player dungeon level to 1 and mark tier 1 active (embedded roster;
    // leaving current_tier=0 makes Test 22's summon call tier_load_disk against
    // an unattached drive, whose serial timeout is cycle-phase sensitive — see
    // test_monster_magic.s:179-184).
    lda #1
    sta zp_player_dlvl
    sta current_tier

    // Clear player speed state read by the AI tick's player-speed fold:
    // haste/slow timer (signed, 0 = inactive) and equipment pflags.
    lda #0
    sta zp_eff_speed
    sta player_pflags

    // Set light radius
    lda #1
    sta zp_light_radius

    // Set player HP high to survive monster attacks during tests
    lda #200
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    lda #4
    sta zp_player_hp_hi
    sta player_data + PL_HP_HI

    // Set player AC to 0 (default)
    lda #4
    sta zp_player_ac
    sta player_data + PL_AC
    sta zp_game_flags

    // Set warrior class for saving throw calculations
    lda #CLASS_WARRIOR
    sta player_data + PL_CLASS
    lda #1
    sta zp_player_lvl
    sta player_data + PL_LEVEL

    // Generate a dungeon level for all tests
    lda #4
    sta level_entry_dir
    jsr level_generate

    // ==========================================
    // Test 1: monster_ai_tick with empty table — no crash
    // ==========================================
    jsr monster_init_table
    lda #0
    sta zp_game_flags

    // Put player somewhere
    lda #20
    sta zp_player_x
    lda #20
    sta zp_player_y

    jsr monster_ai_tick

    // If we got here without crashing, it's a pass
    // Also check count is still 0
    lda zp_mon_count
    bne !t1_fail+
    lda #$01
    sta tc_results + 0
    jmp !t2+
!t1_fail:
    lda #$00
    sta tc_results + 0

    // ==========================================
    // Test 2: Attack-only monster (CF_ATTACK_ONLY) doesn't move
    // Type 6 (Shrieker mushroom) — speed=1, CF_ATTACK_ONLY
    // ==========================================
!t2:
    jsr monster_init_table
    lda #0
    sta zp_game_flags

    // Restore keyboard buffer
    lda #8
    sta $c6

    // Place a floor tile at (30, 20) and spawn mushroom there
    ldx #20
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #30
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y

    lda #30
    sta ms_spawn_x
    lda #20
    sta ms_spawn_y
    lda #6                      // Shrieker mushroom (speed=1, CF_ATTACK_ONLY)
    jsr monster_spawn_one

    // Save position
    ldx #0
    jsr monster_get_ptr
    ldy #MX_X
    lda (zp_ptr0),y
    sta tai_save_x
    ldy #MX_Y
    lda (zp_ptr0),y
    sta tai_save_y

    // Put player nearby to potentially trigger wake
    lda #31
    sta zp_player_x
    lda #20
    sta zp_player_y

    // Run AI tick
    jsr monster_ai_tick

    // Check position unchanged
    ldx #0
    jsr monster_get_ptr
    ldy #MX_X
    lda (zp_ptr0),y
    cmp tai_save_x
    bne !t2_fail+
    ldy #MX_Y
    lda (zp_ptr0),y
    cmp tai_save_y
    bne !t2_fail+

    lda #$01
    sta tc_results + 1
    jmp !t3+
!t2_fail:
    lda #$00
    sta tc_results + 1

    // ==========================================
    // Test 3: Wake check — monster within AAF range eventually wakes
    // Type 0 (White harpy) — sleep=10, aaf=16
    // Run up to 30 AI ticks; with sleep=10, P(wake per tick)~10%,
    // so P(still asleep after 30) = 0.9^30 ~ 4%
    // ==========================================
!t3:
    jsr monster_init_table
    lda #0
    sta zp_game_flags

    // Restore keyboard buffer
    lda #8
    sta $c6

    // Place floor at (25, 20) and surrounding tiles for movement
    ldx #20
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #24
!t3_fill:
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    iny
    cpy #32
    bne !t3_fill-

    lda #25
    sta ms_spawn_x
    lda #20
    sta ms_spawn_y
    lda #0                      // White harpy (sleep=10, aaf=16)
    jsr monster_spawn_one

    // Place player within AAF range (distance=5)
    lda #24
    sta zp_player_x
    lda #20
    sta zp_player_y

    // Reset HP before combat
    lda #200
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    lda #0
    sta zp_player_hp_hi
    sta player_data + PL_HP_HI

    // Run up to 30 AI ticks checking for wake
    lda #30
    sta tai_count
!t3_loop:
    // Restore keyboard buffer for -more- prompts
    lda #8
    sta $c6

    jsr monster_ai_tick

    // Check MF_AWAKE
    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda (zp_ptr0),y
    and #MF_AWAKE
    bne !t3_pass+

    dec tai_count
    bne !t3_loop-

    // 30 ticks and still asleep — fail
    lda #$00
    sta tc_results + 2
    jmp !t4+
!t3_pass:
    lda #$01
    sta tc_results + 2

    // ==========================================
    // Test 4: Wake check — monster outside AAF range stays asleep
    // Type 9 (Jackal) — aaf=12
    // ==========================================
!t4:
    jsr monster_init_table
    lda #0
    sta zp_game_flags

    // Place floor at (10, 10)
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #10
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y

    lda #10
    sta ms_spawn_x
    lda #10
    sta ms_spawn_y
    lda #9                      // Jackal (aaf=12)
    jsr monster_spawn_one

    // Place player far away (distance > 12)
    lda #40
    sta zp_player_x
    lda #40
    sta zp_player_y

    // Run AI tick
    jsr monster_ai_tick

    // Check MF_AWAKE is NOT set
    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda (zp_ptr0),y
    and #MF_AWAKE
    beq !t4_pass+
    lda #$00
    sta tc_results + 3
    jmp !t5+
!t4_pass:
    lda #$01
    sta tc_results + 3

    // ==========================================
    // Test 5: Awake monster moves toward player
    // Place monster, set awake, verify distance decreases
    // ==========================================
!t5:
    jsr monster_init_table
    lda #0
    sta zp_game_flags

    // Create a clear corridor: floor tiles from (20,15) to (30,15)
    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
!t5_fill:
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    iny
    cpy #31
    bne !t5_fill-

    // Spawn type 4 (Kobold, speed=1) at (20,15)
    lda #20
    sta ms_spawn_x
    lda #15
    sta ms_spawn_y
    lda #0
    jsr monster_spawn_one

    // Manually set MF_AWAKE
    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda #MF_AWAKE
    sta (zp_ptr0),y

    // Player at (30, 15) — distance=10
    lda #30
    sta zp_player_x
    lda #15
    sta zp_player_y

    // Run AI tick
    jsr monster_ai_tick

    // Check monster moved closer to player (x increased from 20)
    ldx #0
    jsr monster_get_ptr
    ldy #MX_X
    lda (zp_ptr0),y
    cmp #21                     // Should have moved from 20 to 21
    bne !t5_fail+
    lda #$01
    sta tc_results + 4
    jmp !t6+
!t5_fail:
    lda #$00
    sta tc_results + 4

    // ==========================================
    // Test 6: Monster blocked by wall finds alternate path
    // Wall in diagonal, should try horizontal or vertical
    // ==========================================
!t6:
    jsr monster_init_table
    lda #0
    sta zp_game_flags

    // Set up: monster at (20,15), player at (22,14)
    // Block diagonal (21,14) with a wall, leave (21,15) and (20,14) as floor

    // Floor at (20,15)
    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    // Floor at (21,15)
    ldy #21
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    // Floor at (22,15)
    ldy #22
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y

    // Row 14: wall at (21,14), floor at (20,14), floor at (22,14)
    ldx #14
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    ldy #21
    lda #TILE_WALL_H | FLAG_LIT // Wall blocks diagonal
    sta (zp_ptr0),y
    ldy #22
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y

    // Spawn monster at (20,15)
    lda #20
    sta ms_spawn_x
    lda #15
    sta ms_spawn_y
    lda #4                      // Kobold
    jsr monster_spawn_one

    // Set awake
    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda #MF_AWAKE
    sta (zp_ptr0),y

    // Player at (22,14)
    lda #22
    sta zp_player_x
    lda #14
    sta zp_player_y

    // Run AI tick — diagonal (21,14) is wall, should try horizontal (21,15)
    jsr monster_ai_tick

    // Monster should have moved — either (21,15) horizontal or (20,14) vertical
    // Both are valid due to random horizontal/vertical swap in unstick heuristic
    ldx #0
    jsr monster_get_ptr
    ldy #MX_X
    lda (zp_ptr0),y
    sta tai_save_x
    ldy #MX_Y
    lda (zp_ptr0),y
    sta tai_save_y
    // Accept (21,15)
    lda tai_save_x
    cmp #21
    bne !t6_try_vert+
    lda tai_save_y
    cmp #15
    beq !t6_pass+
!t6_try_vert:
    // Accept (20,14)
    lda tai_save_x
    cmp #20
    bne !t6_fail+
    lda tai_save_y
    cmp #14
    bne !t6_fail+
!t6_pass:
    lda #$01
    sta tc_results + 5
    jmp !t7+
!t6_fail:
    lda #$00
    sta tc_results + 5

    // ==========================================
    // Test 7: Monster stays in place when adjacent to player
    // (now it attacks instead of just blocking, but still stays put)
    // ==========================================
!t7:
    jsr monster_init_table
    lda #0
    sta zp_game_flags

    // Restore keyboard buffer
    lda #8
    sta $c6

    // Reset HP before combat
    lda #200
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    lda #0
    sta zp_player_hp_hi
    sta player_data + PL_HP_HI

    // Floor at (25,15) and (26,15)
    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #25
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    ldy #26
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y

    // Spawn monster at (25,15)
    lda #25
    sta ms_spawn_x
    lda #15
    sta ms_spawn_y
    lda #4                      // Kobold
    jsr monster_spawn_one

    // Set awake
    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda #MF_AWAKE
    sta (zp_ptr0),y

    // Player at (26,15) — adjacent!
    lda #26
    sta zp_player_x
    lda #15
    sta zp_player_y

    // Run AI tick — monster attacks but stays in place
    jsr monster_ai_tick

    // Monster should stay at (25,15)
    ldx #0
    jsr monster_get_ptr
    ldy #MX_X
    lda (zp_ptr0),y
    cmp #25
    bne !t7_fail+
    ldy #MX_Y
    lda (zp_ptr0),y
    cmp #15
    bne !t7_fail+

    lda #$01
    sta tc_results + 6
    jmp !t8+
!t7_fail:
    lda #$00
    sta tc_results + 6

    // ==========================================
    // Test 8: Speed 2 monster moves twice per tick
    // Type 14 (Huge brown bat) — speed=2
    // ==========================================
!t8:
    jsr monster_init_table
    lda #0
    sta zp_game_flags

    // Create floor corridor from (20,15) to (30,15)
    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
!t8_fill:
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    iny
    cpy #31
    bne !t8_fill-

    // Spawn huge brown bat at (20,15)
    lda #20
    sta ms_spawn_x
    lda #15
    sta ms_spawn_y
    lda #14                     // Huge brown bat (speed=2)
    jsr monster_spawn_one

    // Set awake
    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda #MF_AWAKE
    sta (zp_ptr0),y

    // Player at (30,15) — distance=10
    lda #28                     // within the bat's alert radius 8 (MON-017)
    sta zp_player_x
    lda #15
    sta zp_player_y

    // Run AI tick
    jsr monster_ai_tick

    // Monster should be at (22,15) — moved 2 tiles (speed=2)
    ldx #0
    jsr monster_get_ptr
    ldy #MX_X
    lda (zp_ptr0),y
    cmp #22
    bne !t8_fail+

    lda #$01
    sta tc_results + 7
    jmp !t9+
!t8_fail:
    lda #$00
    sta tc_results + 7

    // ==========================================
    // Test 9: FLAG_OCCUPIED updated correctly on move
    // Old tile should have flag cleared, new tile should have it set
    // ==========================================
!t9:
    jsr monster_init_table
    lda #0
    sta zp_game_flags

    // Floor at (20,20) and (21,20)
    ldx #20
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    ldy #21
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y

    // Spawn Kobold at (20,20)
    lda #20
    sta ms_spawn_x
    lda #20
    sta ms_spawn_y
    lda #3
    jsr monster_spawn_one

    // Set awake
    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda #MF_AWAKE
    sta (zp_ptr0),y

    // Player at (30,20)
    lda #24                     // within type 3's alert radius 4 (MON-017)
    sta zp_player_x
    lda #20
    sta zp_player_y

    // Run AI tick — monster should move from (20,20) to (21,20)
    jsr monster_ai_tick

    // Check old tile (20,20) — FLAG_OCCUPIED should be CLEAR
    ldx #20
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda (zp_ptr0),y
    and #FLAG_OCCUPIED
    bne !t9_fail+

    // Check new tile (21,20) — FLAG_OCCUPIED should be SET
    ldy #21
    lda (zp_ptr0),y
    and #FLAG_OCCUPIED
    beq !t9_fail+

    lda #$01
    sta tc_results + 8
    jmp !t10+
!t9_fail:
    lda #$00
    sta tc_results + 8

    // ==========================================
    // Test 10: Confused monster moves randomly
    // Run several times, check that position changes at least once
    // ==========================================
!t10:
    lda #0
    sta tai_ok                  // Track if any movement happened
    sta zp_game_flags

    lda #5
    sta tai_count               // Try up to 5 iterations

!t10_retry:
    jsr monster_init_table

    // Create a 5x5 floor area around (25,25) for random movement
    ldx #23
!t10_row:
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #23
!t10_col:
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    iny
    cpy #28
    bne !t10_col-
    inx
    cpx #28
    bne !t10_row-

    // Spawn Kobold at (25,25)
    lda #25
    sta ms_spawn_x
    lda #25
    sta ms_spawn_y
    lda #4
    jsr monster_spawn_one

    // Set awake, then set MX_CONFUSE timer
    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda #MF_AWAKE
    sta (zp_ptr0),y
    ldy #MX_CONFUSE
    lda #5
    sta (zp_ptr0),y

    // Player far away (10+5=15 <= cr_aaf=20 in VMS distance, won't affect direction)
    lda #15
    sta zp_player_x
    lda #15
    sta zp_player_y

    // Run AI tick
    jsr monster_ai_tick

    // Check if monster moved from (25,25)
    ldx #0
    jsr monster_get_ptr
    ldy #MX_X
    lda (zp_ptr0),y
    cmp #25
    bne !t10_moved+
    ldy #MX_Y
    lda (zp_ptr0),y
    cmp #25
    beq !t10_nomove+

!t10_moved:
    lda #1
    sta tai_ok

!t10_nomove:
    dec tai_count
    bne !t10_retry-

    // After 5 tries, check if at least one moved
    lda tai_ok
    beq !t10_fail+
    lda #$01
    sta tc_results + 9
    jmp !t11+
!t10_fail:
    lda #$00
    sta tc_results + 9

    // ==========================================
    // Test 11: monster_can_cast with spell_chance=0 → carry clear
    // All tier 0 creatures have spell_chance=0
    // ==========================================
!t11:
    jsr monster_init_table
    lda #0
    sta zp_game_flags

    // Set up a monster (type 0, spell_chance=0)
    lda #0
    sta zp_mon_type
    lda #20
    sta zp_mon_x
    lda #20
    sta zp_mon_y

    // Player nearby
    lda #21
    sta zp_player_x
    lda #20
    sta zp_player_y

    jsr monster_can_cast
    bcs !t11_fail+

    lda #$01
    sta tc_results + 10
    jmp !t12+
!t11_fail:
    lda #$00
    sta tc_results + 10

    // ==========================================
    // Test 12: monster_can_cast with spell_chance=100 and in range/LOS
    // → carry set
    // ==========================================
!t12:
    jsr monster_init_table
    lda #0
    sta zp_game_flags

    // Restore keyboard buffer
    lda #8
    sta $c6

    // Temporarily set spell_chance[0] = 100, spell_flags[0] = 1
    lda #1
    sta cr_spell_chance
    lda #MSF_WOUND_LIGHT
    sta cr_spell_flags

    // Create floor tiles between monster and player for LOS
    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #10
!t12_fill:
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    iny
    cpy #20
    bne !t12_fill-

    // Set up monster at (10, 15)
    lda #0
    sta zp_mon_type
    lda #10
    sta zp_mon_x
    lda #15
    sta zp_mon_y

    // Player at (15, 15) — distance 5, within MAX_CAST_RANGE
    lda #15
    sta zp_player_x
    lda #15
    sta zp_player_y

    jsr monster_can_cast
    bcc !t12_fail+

    lda #$01
    sta tc_results + 11
    jmp !t12_cleanup+
!t12_fail:
    lda #$00
    sta tc_results + 11

!t12_cleanup:
    // Restore spell_chance and flags
    lda #0
    sta cr_spell_chance
    sta cr_spell_flags

    // ==========================================
    // Test 13: monster_can_cast with LOS blocked by wall → carry clear
    // ==========================================
!t13:
    jsr monster_init_table
    lda #0
    sta zp_game_flags

    // Set spell_chance[0] = 100
    lda #1
    sta cr_spell_chance
    lda #MSF_WOUND_LIGHT
    sta cr_spell_flags

    // Create floor at (10,15) and (12,15), wall at (11,15)
    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #10
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    ldy #11
    lda #TILE_WALL_H | FLAG_LIT   // Wall blocks LOS
    sta (zp_ptr0),y
    ldy #12
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y

    // Monster at (10, 15)
    lda #0
    sta zp_mon_type
    lda #10
    sta zp_mon_x
    lda #15
    sta zp_mon_y

    // Player at (12, 15) — wall at (11,15) blocks LOS
    lda #12
    sta zp_player_x
    lda #15
    sta zp_player_y

    jsr monster_can_cast
    bcs !t13_fail+

    lda #$01
    sta tc_results + 12
    jmp !t13_cleanup+
!t13_fail:
    lda #$00
    sta tc_results + 12

!t13_cleanup:
    lda #0
    sta cr_spell_chance
    sta cr_spell_flags

    // ==========================================
    // Test 14: Breath weapon damage = HP/3
    // Set monster HP to 30, breath should do 10 damage
    // ==========================================
!t14:
    jsr monster_init_table
    lda #0
    sta zp_game_flags

    // Restore keyboard buffer
    lda #8
    sta $c6

    // Reset player HP
    lda #200
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    lda #0
    sta zp_player_hp_hi
    sta player_data + PL_HP_HI

    // Set spell data for creature type 0: always casts (1 in 1), breathes fire
    lda #1 | MS_BREATH_FIRE << MS_BREATH_SHIFT
    sta cr_spell_chance
    lda #MSF_BREATH
    sta cr_spell_flags

    // Create floor at spawn position
    ldx #18
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #10
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y

    // Spawn monster type 0 at (10, 18)
    lda #10
    sta ms_spawn_x
    lda #18
    sta ms_spawn_y
    lda #0
    jsr monster_spawn_one

    // Set monster HP to 30 (known value)
    ldx #0
    jsr monster_get_ptr
    ldy #MX_HP_LO
    lda #30
    sta (zp_ptr0),y
    ldy #MX_HP_HI
    lda #0
    sta (zp_ptr0),y

    // Set up ZP scratch for monster_pick_spell
    lda #0
    sta zp_mon_type
    sta zp_mon_idx

    // Call monster_pick_spell directly (breath handler)
    jsr monster_pick_spell

    // Player HP should be 200 - 10 = 190
    lda zp_player_hp_lo
    cmp #190
    bne !t14_fail+
    lda zp_player_hp_hi
    cmp #0
    bne !t14_fail+

    lda #$01
    sta tc_results + 13
    jmp !t14_cleanup+
!t14_fail:
    lda #$00
    sta tc_results + 13

!t14_cleanup:
    lda #0
    sta cr_spell_chance
    sta cr_spell_flags

    // ==========================================
    // Test 15: spell bit 6 is Cause Serious Wounds, not a monster heal
    // (VMS Moria has no monster heal spell; MON-011): the caster's HP stays 1
    // whether or not the player saves.
    // ==========================================
!t15:
    jsr monster_init_table
    lda #0
    sta zp_game_flags

    // Restore keyboard buffer
    lda #8
    sta $c6

    // Set spell data for creature type 0 — spell bit 6 only
    lda #1
    sta cr_spell_chance
    lda #MSF_WOUND_SERIOUS
    sta cr_spell_flags

    // Create floor at spawn position
    ldx #19
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #10
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y

    // Spawn monster type 0 at (10, 19)
    lda #10
    sta ms_spawn_x
    lda #19
    sta ms_spawn_y
    lda #0
    jsr monster_spawn_one

    // Set monster HP to 1 (reduced HP)
    ldx #0
    jsr monster_get_ptr
    ldy #MX_HP_LO
    lda #1
    sta (zp_ptr0),y
    ldy #MX_HP_HI
    lda #0
    sta (zp_ptr0),y

    // Set up ZP scratch for monster_pick_spell
    lda #0
    sta zp_mon_type
    sta zp_mon_idx

    // Call monster_pick_spell (bit 6 is the only spell)
    jsr monster_pick_spell

    // Monster HP must still be exactly 1
    ldx #0
    jsr monster_get_ptr
    ldy #MX_HP_LO
    lda (zp_ptr0),y
    cmp #1
    bne !t15_fail+
    ldy #MX_HP_HI
    lda (zp_ptr0),y
    bne !t15_fail+

    lda #$01
    sta tc_results + 14
    jmp !t16+
!t15_fail:
    lda #$00
    sta tc_results + 14

    // ==========================================
    // Test 16: Full HP monster moves TOWARD player (regression guard)
    // ==========================================
!t16:
    jsr monster_init_table
    lda #0
    sta zp_game_flags

    // Restore keyboard buffer
    lda #8
    sta $c6

    // Create floor corridor from (20,15) to (30,15)
    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
!t16_fill:
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    iny
    cpy #31
    bne !t16_fill-

    // Spawn Kobold at (20,15) — full HP
    lda #20
    sta ms_spawn_x
    lda #15
    sta ms_spawn_y
    lda #4                      // Kobold (speed=1, mobile)
    jsr monster_spawn_one

    // Set awake
    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda #MF_AWAKE
    sta (zp_ptr0),y

    // Player at (30, 15) — monster should move toward
    lda #30
    sta zp_player_x
    lda #15
    sta zp_player_y

    // Run AI tick
    jsr monster_ai_tick

    // Monster should have moved from x=20 to x=21 (toward player)
    ldx #0
    jsr monster_get_ptr
    ldy #MX_X
    lda (zp_ptr0),y
    cmp #21
    bne !t16_fail+

    lda #$01
    sta tc_results + 15
    jmp !t17+
!t16_fail:
    lda #$00
    sta tc_results + 15

    // ==========================================
    // Test 17: Low HP (< 1/4 spawn HP) monster still moves TOWARD player
    // (MON-043: VMS creature.inc mon_move has no low-HP fleeing)
    // ==========================================
!t17:
    lda cr_hd_num + 4
    pha
    lda cr_hd_sides + 4
    pha
    lda cr_speed + 4
    pha
    lda #75
    sta cr_hd_num + 4
    lda #40
    sta cr_hd_sides + 4
    lda #(CR_MAX_HP | 1)        // Balrog-scale 3000 HP, normal speed 1
    sta cr_speed + 4

    jsr monster_init_table
    lda #0
    sta zp_game_flags
    sta zp_eff_speed
    sta zp_turn_lo

    // Restore keyboard buffer
    lda #8
    sta $c6

    // Create floor corridor from (15,15) to (34,15)
    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #15
!t17_fill:
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    iny
    cpy #35
    bne !t17_fill-

    // Spawn at (25,15) via production monster_spawn_one (3000 = $0BB8 HP)
    lda #25
    sta ms_spawn_x
    lda #15
    sta ms_spawn_y
    lda #4
    jsr monster_spawn_one

    ldx #0
    jsr monster_get_ptr
    ldy #MX_HP_LO
    lda (zp_ptr0),y
    cmp #$b8
    bne !t17_fail+
    ldy #MX_HP_HI
    lda (zp_ptr0),y
    cmp #$0b
    bne !t17_fail+
    ldy #MX_RESERVED_0
    lda (zp_ptr0),y
    bne !t17_fail+
    ldy #MX_RESERVED_1
    lda (zp_ptr0),y
    bne !t17_fail+

    // Set awake and drop HP to 700 ($02BC < 750 = 3000 / 4)
    ldy #MX_FLAGS
    lda #MF_AWAKE
    sta (zp_ptr0),y
    ldy #MX_HP_LO
    lda #$bc
    sta (zp_ptr0),y
    ldy #MX_HP_HI
    lda #$02
    sta (zp_ptr0),y

    // Player at (30, 15) — monster must step TOWARD player (x=25 -> 26)
    lda #30
    sta zp_player_x
    lda #15
    sta zp_player_y

    jsr monster_ai_tick

    ldx #0
    jsr monster_get_ptr
    ldy #MX_X
    lda (zp_ptr0),y
    cmp #26
    bne !t17_fail+

    // Stale saved threshold (750 = $02EE) in bytes 10-11 must also be ignored
    ldy #MX_RESERVED_0
    lda #$ee
    sta (zp_ptr0),y
    ldy #MX_RESERVED_1
    lda #$02
    sta (zp_ptr0),y

    jsr monster_ai_tick

    ldx #0
    jsr monster_get_ptr
    ldy #MX_X
    lda (zp_ptr0),y
    cmp #27
    bne !t17_fail+

    lda #$01
    sta tc_results + 16
    jmp !t17_cleanup+
!t17_fail:
    lda #$00
    sta tc_results + 16
!t17_cleanup:
    pla
    sta cr_speed + 4
    pla
    sta cr_hd_sides + 4
    pla
    sta cr_hd_num + 4

    // ==========================================
    // Test 18: Adjacent low-HP monster still attacks (MON-043)
    // Part A: mobile monster with open retreat behind it attacks at 700/3000 HP
    // Part B: CF_ATTACK_ONLY monster (Shrieker) at 1 HP attacks when adjacent
    // ==========================================
!t18:
    :PatchJump(monster_attack_player, test_monster_attack_player)
    lda #0
    sta tai_attack_calls

    lda cr_hd_num + 4
    pha
    lda cr_hd_sides + 4
    pha
    lda cr_speed + 4
    pha
    lda #75
    sta cr_hd_num + 4
    lda #40
    sta cr_hd_sides + 4
    lda #(CR_MAX_HP | 1)
    sta cr_speed + 4

    jsr monster_init_table
    lda #0
    sta zp_game_flags
    sta zp_eff_speed
    sta zp_turn_lo
    lda #8
    sta $c6

    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #23
!t18_fill_a:
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    iny
    cpy #29
    bne !t18_fill_a-

    lda #25
    sta ms_spawn_x
    lda #15
    sta ms_spawn_y
    lda #4
    jsr monster_spawn_one

    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda #MF_AWAKE
    sta (zp_ptr0),y
    ldy #MX_HP_LO
    lda #$bc
    sta (zp_ptr0),y
    ldy #MX_HP_HI
    lda #$02
    sta (zp_ptr0),y

    lda #26
    sta zp_player_x
    lda #15
    sta zp_player_y

    jsr monster_ai_tick
    lda tai_attack_calls
    cmp #1
    bne !t18_parta_fail+
    ldx #0
    jsr monster_get_ptr
    ldy #MX_X
    lda (zp_ptr0),y
    cmp #25
    bne !t18_parta_fail+
    ldy #MX_Y
    lda (zp_ptr0),y
    cmp #15
    bne !t18_parta_fail+

    ldy #MX_RESERVED_0
    lda #$ee
    sta (zp_ptr0),y
    ldy #MX_RESERVED_1
    lda #$02
    sta (zp_ptr0),y

    jsr monster_ai_tick
    lda tai_attack_calls
    cmp #2
    bne !t18_parta_fail+
    ldx #0
    jsr monster_get_ptr
    ldy #MX_X
    lda (zp_ptr0),y
    cmp #25
    bne !t18_parta_fail+
    ldy #MX_Y
    lda (zp_ptr0),y
    cmp #15
    beq !t18_parta_ok+
!t18_parta_fail:
    pla
    sta cr_speed + 4
    pla
    sta cr_hd_sides + 4
    pla
    sta cr_hd_num + 4
    jmp !t18_fail+
!t18_parta_ok:
    pla
    sta cr_speed + 4
    pla
    sta cr_hd_sides + 4
    pla
    sta cr_hd_num + 4

    jsr monster_init_table
    lda #0
    sta zp_game_flags
    lda #8
    sta $c6

    // Place floor at (29, 20) and (30, 20)
    ldx #20
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #29
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    ldy #30
    sta (zp_ptr0),y

    // Spawn Shrieker at (30, 20)
    lda #30
    sta ms_spawn_x
    lda #20
    sta ms_spawn_y
    lda #6                      // Shrieker mushroom (CF_ATTACK_ONLY)
    jsr monster_spawn_one

    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda #MF_AWAKE
    sta (zp_ptr0),y
    ldy #MX_HP_LO
    lda #1
    sta (zp_ptr0),y
    ldy #MX_HP_HI
    lda #0
    sta (zp_ptr0),y
    ldy #MX_RESERVED_0
    lda #50
    sta (zp_ptr0),y
    ldy #MX_RESERVED_1
    lda #0
    sta (zp_ptr0),y

    // Player adjacent at (31, 20)
    lda #31
    sta zp_player_x
    lda #20
    sta zp_player_y

    jsr monster_ai_tick

    lda tai_attack_calls
    cmp #3
    bne !t18_fail+
    ldx #0
    jsr monster_get_ptr
    ldy #MX_X
    lda (zp_ptr0),y
    cmp #30
    bne !t18_fail+
    ldy #MX_Y
    lda (zp_ptr0),y
    cmp #20
    bne !t18_fail+

    lda #$01
    sta tc_results + 17
    jmp !t19+
!t18_fail:
    lda #$00
    sta tc_results + 17

    // ==========================================
    // Test 19: Confused + low HP -> moves randomly
    // ==========================================
!t19:
    lda #0
    sta tai_ok
    sta zp_game_flags

    lda #5
    sta tai_count

!t19_retry:
    jsr monster_init_table

    // Create a 5x5 floor area around (25,25)
    ldx #23
!t19_row:
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #23
!t19_col:
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    iny
    cpy #28
    bne !t19_col-
    inx
    cpx #28
    bne !t19_row-

    // Spawn Kobold at (25,25)
    lda #25
    sta ms_spawn_x
    lda #25
    sta ms_spawn_y
    lda #4
    jsr monster_spawn_one

    // Set awake, low HP, MX_CONFUSE timer
    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda #MF_AWAKE
    sta (zp_ptr0),y
    ldy #MX_CONFUSE
    lda #5
    sta (zp_ptr0),y
    ldy #MX_HP_LO
    lda #1
    sta (zp_ptr0),y
    ldy #MX_HP_HI
    lda #0
    sta (zp_ptr0),y

    // Player at (24, 25)
    lda #24
    sta zp_player_x
    lda #25
    sta zp_player_y

    // Run AI tick
    jsr monster_ai_tick

    // Check if monster moved at all (confused might fail to move)
    ldx #0
    jsr monster_get_ptr
    ldy #MX_X
    lda (zp_ptr0),y
    cmp #25
    bne !t19_moved+
    ldy #MX_Y
    lda (zp_ptr0),y
    cmp #25
    beq !t19_nomove+

!t19_moved:
    lda #1
    sta tai_ok

!t19_nomove:
    dec tai_count
    beq !t19_done+
    jmp !t19_retry-
!t19_done:

    // After 5 tries, check if at least one moved (proves confusion path taken)
    lda tai_ok
    beq !t19_fail+
    lda #$01
    sta tc_results + 18
    jmp !t20+
!t19_fail:
    lda #$00
    sta tc_results + 18

    // ==========================================
    // Test 20: Confusion timer expires — monster acts normally after
    // Set MX_CONFUSE=1, run tick (confused, decrements to 0),
    // run again (timer=0, monster moves toward player)
    // ==========================================
!t20:
    jsr monster_init_table
    lda #0
    sta zp_game_flags

    // Create floor corridor from (20,15) to (30,15)
    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
!t20_fill:
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    iny
    cpy #31
    bne !t20_fill-

    // Spawn Kobold at (20,15)
    lda #20
    sta ms_spawn_x
    lda #15
    sta ms_spawn_y
    lda #4
    jsr monster_spawn_one

    // Set awake, MX_CONFUSE=1
    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda #MF_AWAKE
    sta (zp_ptr0),y
    ldy #MX_CONFUSE
    lda #1
    sta (zp_ptr0),y

    // Player at (30,15)
    lda #30
    sta zp_player_x
    lda #15
    sta zp_player_y

    // Tick 1: confused (timer=1 → decremented to 0, random move)
    jsr monster_ai_tick

    // Read monster position after first tick (could be anywhere nearby)
    ldx #0
    jsr monster_get_ptr
    ldy #MX_X
    lda (zp_ptr0),y
    sta tai_save_x
    ldy #MX_Y
    lda (zp_ptr0),y
    sta tai_save_y

    // Verify confuse timer is now 0
    ldy #MX_CONFUSE
    lda (zp_ptr0),y
    bne !t20_fail+

    // Clear occupied flag at the actual first-tick destination before
    // teleporting the monster back for the deterministic second tick.
    ldx tai_save_y
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy tai_save_x
    lda (zp_ptr0),y
    and #($ff - FLAG_OCCUPIED)
    sta (zp_ptr0),y

    // Re-place monster at (20,15) for clean second tick
    ldx #0
    jsr monster_get_ptr
    ldy #MX_X
    lda #20
    sta (zp_ptr0),y
    ldy #MX_Y
    lda #15
    sta (zp_ptr0),y
    // Clear FLAG_OCCUPIED on old tile, set on (20,15)
    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda (zp_ptr0),y
    ora #FLAG_OCCUPIED
    sta (zp_ptr0),y

    // Tick 2: timer=0, should move toward player (x=20 → x=21)
    jsr monster_ai_tick

    ldx #0
    jsr monster_get_ptr
    ldy #MX_X
    lda (zp_ptr0),y
    cmp #21                     // Should have moved toward player
    bne !t20_fail+

    lda #$01
    sta tc_results + 19
    jmp !t21+
!t20_fail:
    lda #$00
    sta tc_results + 19

    // ==========================================
    // Test 21: Stun skips monster turn entirely
    // Set MX_STUN=1, run tick (stunned, decrements to 0, no move),
    // run again (timer=0, monster moves normally)
    // ==========================================
!t21:
    jsr monster_init_table
    lda #0
    sta zp_game_flags

    // Create floor corridor from (20,15) to (30,15)
    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
!t21_fill:
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    iny
    cpy #31
    bne !t21_fill-

    // Spawn Kobold at (25,15)
    lda #25
    sta ms_spawn_x
    lda #15
    sta ms_spawn_y
    lda #4
    jsr monster_spawn_one

    // Set awake, MX_STUN=1
    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda #MF_AWAKE
    sta (zp_ptr0),y
    ldy #MX_STUN
    lda #1
    sta (zp_ptr0),y

    // Player at (30,15)
    lda #30
    sta zp_player_x
    lda #15
    sta zp_player_y

    // Tick 1: stunned — monster should stay at (25,15)
    jsr monster_ai_tick

    ldx #0
    jsr monster_get_ptr
    ldy #MX_X
    lda (zp_ptr0),y
    cmp #25
    bne !t21_fail+
    ldy #MX_Y
    lda (zp_ptr0),y
    cmp #15
    bne !t21_fail+

    // Verify stun timer is now 0
    ldy #MX_STUN
    lda (zp_ptr0),y
    bne !t21_fail+

    // Tick 2: timer=0, should move toward player (x=25 → x=26)
    jsr monster_ai_tick

    ldx #0
    jsr monster_get_ptr
    ldy #MX_X
    lda (zp_ptr0),y
    cmp #26                     // Should have moved toward player
    bne !t21_fail+

    lda #$01
    sta tc_results + 20
    jmp !t22+
!t21_fail:
    lda #$00
    sta tc_results + 20

    // ==========================================
    // Test 22: summon spell marks scene dirty through monster_ai_tick
    // Spellcasts that change visible state must force the shared full-render path.
    // ==========================================
!t22:
    jsr monster_init_table
    lda #0
    sta zp_game_flags

    // Clear a 5x5 floor area around the caster so summon cannot fail on adjacency.
    ldx #13
!t22_row:
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #23
!t22_col:
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    iny
    cpy #28
    bne !t22_col-
    inx
    cpx #18
    bne !t22_row-

    // Spawn caster at (25,15) and force summon-only casting.
    lda #25
    sta ms_spawn_x
    lda #15
    sta ms_spawn_y
    lda #0
    jsr monster_spawn_one

    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda #MF_AWAKE
    sta (zp_ptr0),y

    lda #1
    sta cr_spell_chance
    lda #MSF_SUMMON
    sta cr_spell_flags

    lda #27
    sta zp_player_x
    lda #15
    sta zp_player_y

    jsr monster_ai_tick
    bcc !t22_fail+

    lda zp_mon_count
    cmp #2
    bcc !t22_fail+

    lda #$01
    sta tc_results + 21
    jmp !t22_cleanup+
!t22_fail:
    lda #$00
    sta tc_results + 21
!t22_cleanup:
    lda #0
    sta cr_spell_chance
    sta cr_spell_flags
    jmp !t23+

    // ==========================================
    // Test 23: rest suppresses ordinary pressure; distances 5 and 8 use
    // compact VMS-scaled steps 2 and 1; expiration clears sleep before wake.
    // ==========================================
!t23:
    jsr monster_init_table
    lda #0
    sta zp_game_flags

    lda #8
    sta $c6

    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
!t23_fill:
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    iny
    cpy #31
    bne !t23_fill-

    lda #20
    sta ms_spawn_x
    lda #15
    sta ms_spawn_y
    lda #4
    jsr monster_spawn_one

    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda #0
    sta (zp_ptr0),y
    ldy #MX_SLEEP_CUR
    lda #20
    sta (zp_ptr0),y

    lda #25
    sta zp_player_x
    lda #15
    sta zp_player_y

    ldx #0
    stx zp_mon_idx
    jsr monster_get_ptr
    ldy #MX_X
    lda (zp_ptr0),y
    sta zp_mon_x
    ldy #MX_Y
    lda (zp_ptr0),y
    sta zp_mon_y
    ldy #MX_TYPE
    lda (zp_ptr0),y
    sta zp_mon_type
    ldy #MX_FLAGS
    lda (zp_ptr0),y
    sta zp_mon_flags

    :PatchJump(rng_range, test_rng_range_nine)
    jsr player_get_stealth
    sta mat_player_stealth

    lda #1
    sta auto_rest_active
    jsr monster_wake_check
    ldy #MX_SLEEP_CUR
    lda (zp_ptr0),y
    cmp #20
    bne !t23_fail+
    lda #0
    sta auto_rest_active

    jsr monster_wake_check

    ldy #MX_SLEEP_CUR
    lda (zp_ptr0),y
    cmp #18
    bne !t23_fail+
    lda zp_mon_flags
    and #MF_AWAKE
    bne !t23_fail+

    ldy #MX_SLEEP_CUR
    lda #20
    sta (zp_ptr0),y
    ldy #MX_FLAGS
    lda #0
    sta (zp_ptr0),y
    sta zp_mon_flags
    lda #28
    sta zp_player_x

    jsr monster_wake_check

    ldy #MX_SLEEP_CUR
    lda (zp_ptr0),y
    cmp #19
    bne !t23_fail+
    lda zp_mon_flags
    and #MF_AWAKE
    bne !t23_fail+

    lda #2
    sta (zp_ptr0),y
    lda #25
    sta zp_player_x
    jsr monster_wake_check

    ldx #0
    jsr monster_get_ptr
    ldy #MX_SLEEP_CUR
    lda (zp_ptr0),y
    bne !t23_fail+
    lda zp_mon_flags
    and #MF_AWAKE
    beq !t23_fail+

    lda #$01
    sta tc_results + 22
    jmp !t24+
!t23_fail:
    lda #$00
    sta tc_results + 22

    // ==========================================
    // Test 24: nearby monster movement should not
    // promote the non-local redraw latch.
    // ==========================================
!t24:
    lda #0
    sta mat_scene_dirty
    sta eff_detect_timer

    lda #20
    sta zp_player_x
    sta old_player_x
    lda #15
    sta zp_player_y
    sta old_player_y
    lda #0
    sta zp_view_x
    sta old_view_x
    sta zp_view_y
    sta old_view_y
    lda #1
    sta zp_light_radius

    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
!t24_fill:
    lda #TILE_FLOOR | FLAG_VISITED
    sta (zp_ptr0),y
    iny
    cpy #24
    bne !t24_fill-

    lda #4
    sta zp_mon_type
    lda #22
    ldy #15
    jsr mat_mark_tile_dirty_if_nonlocal
    lda mat_scene_dirty
    bne !t24_fail+

    lda #$01
    sta tc_results + 23
    jmp !t25+
!t24_fail:
    lda #$00
    sta tc_results + 23

    // ==========================================
    // Test 25: remote lit-room movement still
    // promotes the non-local redraw latch.
    // ==========================================
!t25:
    lda #0
    sta mat_scene_dirty
    sta eff_detect_timer

    lda #20
    sta zp_player_x
    sta old_player_x
    lda #15
    sta zp_player_y
    sta old_player_y
    lda #0
    sta zp_view_x
    sta old_view_x
    sta zp_view_y
    sta old_view_y
    lda #1
    sta zp_light_radius

    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
!t25_fill:
    lda #TILE_FLOOR | FLAG_VISITED | FLAG_LIT
    sta (zp_ptr0),y
    iny
    cpy #30
    bne !t25_fill-

    lda #4
    sta zp_mon_type
    lda #MF_VISIBLE
    sta zp_mon_flags
    lda #28
    ldy #15
    jsr mat_mark_tile_dirty_if_nonlocal
    lda mat_scene_dirty
    cmp #1
    bne !t25_fail+

    lda #$01
    sta tc_results + 24
    jmp !t26+
!t25_fail:
    lda #$00
    sta tc_results + 24

    // ==========================================
    // Test 26: glyphs use umoria break odds and
    // a broken glyph stops blocking the player tile.
    // ==========================================
!t26:
    :PatchJump(rng_range_word, test_rng_range_word)
    lda #4
    sta zp_mon_type
    lda #20
    sta cr_level + 4

    :PatchJump(monster_attack_player, test_monster_attack_player)
    jsr glyph_clear_all
    lda #20
    sta zp_player_x
    lda #15
    sta zp_player_y
    lda zp_player_x
    ldy zp_player_y
    jsr glyph_add_at
    bcs !t26_add_ok+
    jmp !t26_fail+
!t26_add_ok:
    lda #0
    sta tai_rng_idx
    lda #19                     // 19 is not < level-1 (19): glyph holds
    sta tai_rng_values + 0
    lda #0
    sta tai_rng_values + 1
    lda #0
    sta tai_attack_calls
    sta mat_action_dirty
    lda zp_player_x
    sta mat_target_x
    lda zp_player_y
    sta mat_target_y
    jsr monster_try_step
    lda glyph_active + 0
    beq !t26_fail+
    lda tai_attack_calls
    bne !t26_fail+

    jsr glyph_clear_all
    lda zp_player_x
    ldy zp_player_y
    jsr glyph_add_at
    bcc !t26_fail+
    lda #0
    sta tai_rng_idx
    lda #4
    sta zp_mon_type
    lda #18                     // 18 is < level-1 (19): glyph breaks
    sta tai_rng_values + 0
    lda #0
    sta tai_rng_values + 1
    sta tai_attack_calls
    sta mat_action_dirty
    lda zp_player_x
    sta mat_target_x
    lda zp_player_y
    sta mat_target_y
    jsr monster_try_step
    lda glyph_active + 0
    bne !t26_fail+
    lda tai_attack_calls
    cmp #1
    beq !t26_attack_ok+
    jmp !t26_fail+
!t26_attack_ok:
    lda #$01
    sta tc_results + 25
    jmp !t27+
!t26_fail:
    lda #$00
    sta tc_results + 25

    // ==========================================
    // Test 27: moved visible monsters keep old
    // renderability long enough to dirty old tile.
    // ==========================================
!t27:
    jsr glyph_clear_all
    lda #0
    sta mat_scene_dirty
    sta mat_action_dirty
    sta eff_detect_timer
    lda #20
    sta zp_player_x
    lda #15
    sta zp_player_y
    lda #0
    sta zp_view_x
    sta zp_view_y
    lda #1
    sta zp_light_radius

    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #28
    lda #TILE_FLOOR | FLAG_VISITED | FLAG_LIT | FLAG_OCCUPIED
    sta (zp_ptr0),y
    iny
    lda #TILE_FLOOR | FLAG_VISITED | FLAG_LIT
    sta (zp_ptr0),y

    lda #4
    sta zp_mon_type
    lda #28
    sta zp_mon_x
    lda #15
    sta zp_mon_y
    lda #(MF_AWAKE | MF_VISIBLE)
    sta zp_mon_flags
    lda #29
    sta mat_target_x
    lda #15
    sta mat_target_y
    jsr monster_try_step
    bcc !t27_fail+
    jsr mat_mark_move_dirty
    // Both old and new tiles are non-local visible, so each gets an
    // immediate render and the aggregate bumps twice.
    lda mat_scene_dirty
    cmp #2
    bne !t27_fail+
    lda #$01
    sta tc_results + 26
    jmp !t28+
!t27_fail:
    lda #$00
    sta tc_results + 26

    // Test 28: group wake normalizes the live sleep counter.
!t28:
    jsr monster_init_table
    lda #10
    sta zp_mon_x
    sta zp_mon_y
    lda #4
    sta zp_mon_type
    lda #0
    sta zp_mon_idx
    ldx #1
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda #4
    sta (zp_ptr0),y
    ldy #MX_X
    lda #11
    sta (zp_ptr0),y
    ldy #MX_Y
    lda #10
    sta (zp_ptr0),y
    ldy #MX_FLAGS
    lda #0
    sta (zp_ptr0),y
    ldy #MX_SLEEP_CUR
    lda #25
    sta (zp_ptr0),y
    jsr wake_group_nearby
    ldx #1
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda (zp_ptr0),y
    and #MF_AWAKE
    beq !t28_fail+
    ldy #MX_SLEEP_CUR
    lda (zp_ptr0),y
    bne !t28_fail+
    lda #$01
    sta tc_results + 27
    jmp !t29+
!t28_fail:
    lda #$00
    sta tc_results + 27

    // Test 29: high stealth can suppress in-range wake pressure.
!t29:
    :PatchJump(rng_range, test_rng_range)
    lda #0
    sta tai_rng_idx
    sta tai_rng_values
    lda #3                      // Halfling (+4 stealth)
    sta player_data + PL_RACE
    lda #3                      // Rogue (+5 stealth)
    sta player_data + PL_CLASS
    jsr player_get_stealth
    sta mat_player_stealth
    jsr player_search_get_base_chance
    cmp #44                     // Rogue 32 + Halfling 12
    bne !t29_fail+
    jsr player_search_get_fos
    cmp #11                     // Rogue 16 + Halfling -5
    bne !t29_fail+
    jsr monster_init_table
    ldx #0
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda #0
    sta (zp_ptr0),y
    ldy #MX_SLEEP_CUR
    lda #50
    sta (zp_ptr0),y
    lda #10
    sta zp_mon_x
    sta zp_mon_y
    lda #9
    sta zp_player_x
    lda #10
    sta zp_player_y
    lda #0
    sta zp_mon_type
    sta zp_mon_flags
    sta auto_rest_active
    jsr monster_wake_check
    ldx #0
    jsr monster_get_ptr
    ldy #MX_SLEEP_CUR
    lda (zp_ptr0),y
    cmp #50
    bne !t29_fail+
    lda zp_mon_flags
    and #MF_AWAKE
    bne !t29_fail+
    lda #$01
    sta tc_results + 28
    jmp !t30+
!t29_fail:
    lda #$00
    sta tc_results + 28

    // Test 30: a wake roll meeting stealth applies ordinary pressure.
!t30:
    lda #0
    sta tai_rng_idx
    lda #9
    sta tai_rng_values
    lda #0                      // Human (0) + warrior (1)
    sta player_data + PL_RACE
    sta player_data + PL_CLASS
    jsr player_get_stealth
    sta mat_player_stealth
    ldx #0
    jsr monster_get_ptr
    ldy #MX_SLEEP_CUR
    lda #50
    sta (zp_ptr0),y
    lda #0
    sta zp_mon_flags
    jsr monster_wake_check
    ldx #0
    jsr monster_get_ptr
    ldy #MX_SLEEP_CUR
    lda (zp_ptr0),y
    cmp #42
    bne !t30_fail+
    lda #$01
    sta tc_results + 29
    jmp !t31+
!t30_fail:
    lda #$00
    sta tc_results + 29

    // Test 31: every reachable pressure bucket uses the reviewed compact
    // VMS scale. MF_VISIBLE keeps the distance-20 case wake-eligible.
!t31:
    :PatchJump(rng_range, test_rng_range_nine)
    jsr monster_init_table
    lda #5                      // Dwarf + warrior => stealth 0
    sta player_data + PL_RACE
    lda #0
    sta player_data + PL_CLASS
    sta auto_rest_active
    jsr player_get_stealth
    sta mat_player_stealth
    lda #20
    sta zp_mon_x
    lda #15
    sta zp_mon_y
    lda #0
    sta zp_mon_type
    lda #MF_VISIBLE
    sta zp_mon_flags
    sta tai_count
    ldx #0
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda #0
    sta (zp_ptr0),y
    ldy #MX_FLAGS
    lda #MF_VISIBLE
    sta (zp_ptr0),y
    lda #0
    sta tai_count
!t31_loop:
    ldx #0
    jsr monster_get_ptr
    ldy #MX_SLEEP_CUR
    lda #100
    sta (zp_ptr0),y
    ldx tai_count
    lda tai_wake_distances,x
    clc
    adc #20
    sta zp_player_x
    lda #15
    sta zp_player_y
    jsr monster_wake_check
    ldx #0
    jsr monster_get_ptr
    ldy #MX_SLEEP_CUR
    lda (zp_ptr0),y
    ldx tai_count
    cmp tai_wake_remaining,x
    bne !t31_fail+
    inc tai_count
    lda tai_count
    cmp #9
    bne !t31_loop-
    lda #$01
    sta tc_results + 30
    jmp !t32+
!t31_fail:
    lda #$00
    sta tc_results + 30

    // Test 32: an eligible zero-sleep monster wakes during auto-rest without
    // consuming the stealth RNG roll.
!t32:
    :PatchJump(rng_range, test_rng_range)
    lda #0
    sta tai_rng_idx
    lda #1
    sta auto_rest_active
    ldx #0
    jsr monster_get_ptr
    ldy #MX_SLEEP_CUR
    lda #0
    sta (zp_ptr0),y
    ldy #MX_FLAGS
    sta (zp_ptr0),y
    sta zp_mon_flags
    lda #21
    sta zp_player_x
    lda #15
    sta zp_player_y
    jsr monster_wake_check
    lda zp_mon_flags
    and #MF_AWAKE
    beq !t32_fail+
    lda tai_rng_idx
    bne !t32_fail+
    lda #0
    sta auto_rest_active
    lda #$01
    sta tc_results + 31
    jmp !t33+
!t32_fail:
    lda #0
    sta auto_rest_active
    sta tc_results + 31

    // Tests 33-35: production spawn-to-AI flow at distance 1, 6, and 8.
!t33:
    :PatchJump(rng_range, test_rng_range)
    lda #1
    sta tai_distance
    jsr test_spawn_wake_case
    bcc !t33_fail+
    ldy #MX_SLEEP_CUR
    lda (zp_ptr0),y
    cmp #2
    bne !t33_fail+
    ldy #MX_FLAGS
    lda (zp_ptr0),y
    and #MF_AWAKE
    bne !t33_fail+
    lda tai_rng_idx
    cmp #4
    bne !t33_fail+
    lda #$01
    sta tc_results + 32
    jmp !t34+
!t33_fail:
    lda #$00
    sta tc_results + 32

!t34:
    lda #6
    sta tai_distance
    jsr test_spawn_wake_case
    bcc !t34_fail+
    ldy #MX_SLEEP_CUR
    lda (zp_ptr0),y
    cmp #9
    bne !t34_fail+
    ldy #MX_FLAGS
    lda (zp_ptr0),y
    and #MF_AWAKE
    bne !t34_fail+
    lda tai_rng_idx
    cmp #4
    bne !t34_fail+
    lda #$01
    sta tc_results + 33
    jmp !t35+
!t34_fail:
    lda #$00
    sta tc_results + 33

!t35:
    lda #8
    sta tai_distance
    jsr test_spawn_wake_case
    bcc !t35_fail+
    ldy #MX_SLEEP_CUR
    lda (zp_ptr0),y
    cmp #9
    bne !t35_fail+
    ldy #MX_FLAGS
    lda (zp_ptr0),y
    and #MF_AWAKE
    bne !t35_fail+
    lda tai_rng_idx
    cmp #4
    bne !t35_fail+
    lda #$01
    sta tc_results + 34
    jmp !t36+
!t35_fail:
    lda #$00
    sta tc_results + 34

    // ==========================================
    // Test 36: hasted player (zp_eff_speed > 0) slows a speed-1 monster to
    // every-other-turn cadence; an odd turn skips the move entirely.
    // ==========================================
!t36:
    lda #0
    sta player_pflags
    lda #10
    sta zp_eff_speed            // hasted
    lda #1                      // odd turn
    jsr t69_kobold_turn
    cmp #20                     // skipped: still at (20,15)
    bne !t36_fail+
    lda #$01
    .byte $2c
!t36_fail:
    lda #$00
    sta tc_results + 35

    // ==========================================
    // Test 37: same haste state, even turn — the monster acts once.
    // ==========================================
    lda #2                      // even turn
    jsr t69_kobold_turn
    cmp #21                     // acted once: (20,15) -> (21,15)
    bne !t37_fail+
    lda #$01
    .byte $2c
!t37_fail:
    lda #$00
    sta tc_results + 36

    // ==========================================
    // Test 38: a Ring of Speed has the same every-other-turn effect as an
    // active haste timer; odd turn skips.
    // ==========================================
    lda #0
    sta zp_eff_speed            // no timer — ring only
    lda #PFLAG_SPEED
    sta player_pflags
    lda #ITEM_SLOT_RING_OF_SPEED   // the ring worn: the speed step counts rings (MON-026)
    sta inv_item_id + EQUIP_RING
    .if (ITEM_PAGE_RING_OF_SPEED != 0) {
        lda #ITEM_PAGE_RING_OF_SPEED
        sta inv_ego + EQUIP_RING
    }
    lda #1                      // odd turn
    jsr t69_kobold_turn
    cmp #20                     // skipped: still at (20,15)
    bne !t38_fail+
    lda #$01
    .byte $2c
!t38_fail:
    lda #$00
    sta tc_results + 37
    lda #FI_EMPTY
    sta inv_item_id + EQUIP_RING
    .if (ITEM_PAGE_RING_OF_SPEED != 0) {
        lda #0
        sta inv_ego + EQUIP_RING
    }

    // ==========================================
    // Test 39: slowed player (zp_eff_slow > 0) hastens a speed-1 monster
    // to a double move, and concurrent haste + slow net to normal (1 move).
    // ==========================================
    lda #0
    sta player_pflags           // no ring
    sta zp_eff_speed
    lda #10                     // slowed
    sta zp_eff_slow
    lda #1
    jsr t69_kobold_turn
    cmp #22                     // double move: (20,15) -> (22,15)
    bne !t39_fail+
    lda #10                     // concurrent haste + slow nets to 0
    sta zp_eff_speed
    lda #1
    jsr t69_kobold_turn
    cmp #21                     // normal single move: (20,15) -> (21,15)
    bne !t39_fail+
    lda #0
    sta zp_eff_slow
    lda #$01
    .byte $2c
!t39_fail:
    lda #$00
    sta tc_results + 38

    // ==========================================
    // Test 40: hasted player clamps a speed-2 monster down to a single
    // move (cadence cap, not negative speed).
    // ==========================================
!t40:
    jsr monster_init_table
    lda #0
    sta zp_game_flags
    sta player_pflags
    lda #10
    sta zp_eff_speed            // hasted

    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
!t40_fill:
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    iny
    cpy #31
    bne !t40_fill-

    lda #20
    sta ms_spawn_x
    lda #15
    sta ms_spawn_y
    lda #14                     // Huge brown bat (speed=2)
    jsr monster_spawn_one

    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda #MF_AWAKE
    sta (zp_ptr0),y

    lda #28                     // within the bat's alert radius 8 (MON-017)
    sta zp_player_x
    lda #15
    sta zp_player_y

    jsr monster_ai_tick

    ldx #0
    jsr monster_get_ptr
    ldy #MX_X
    lda (zp_ptr0),y
    cmp #21                     // single move: (20,15) -> (21,15)
    bne !t40_fail+
    lda #$01
    sta tc_results + 39
    jmp !t41+
!t40_fail:
    lda #$00
    sta tc_results + 39

    // ==========================================
    // Test 41: door-capable monster opens a closed door
    // (tile becomes open, monster stays put, action dirty).
    // ==========================================
!t41:
    lda #TILE_DOOR_CLOSED
    ldx #4                      // Kobold: CD_OPEN_DOOR
    jsr tai_door_prep
    jsr monster_try_step
    bcs !t41_fail+              // opening consumes the move
    lda mat_action_dirty
    beq !t41_fail+
    jsr tai_read_door
    cmp #TILE_DOOR_OPEN
    bne !t41_fail+
    lda #$01
    sta tc_results + 40
    jmp !t42+
!t41_fail:
    lda #$00
    sta tc_results + 40

    // ==========================================
    // Test 42: non-capable monster fails a bash roll —
    // blocked, door stays closed (hp 100, roll 4000 >= K 3199).
    // ==========================================
!t42:
    :PatchJump(rng_range_word, test_rng_word_fixed)
    lda #100
    jsr tai_set_hp
    lda #$a0                    // roll = 4000
    sta tai_fixed_lo
    lda #$0f
    sta tai_fixed_hi
    lda #TILE_DOOR_CLOSED
    ldx #0                      // White Harpy: not door-capable
    jsr tai_door_prep
    jsr monster_try_step
    bcc !t42_notmoved+
    lda #$e1
    jmp !t42_fail+
!t42_notmoved:
    lda mat_action_dirty
    beq !t42_notdirty+
    lda #$e2
    jmp !t42_fail+
!t42_notdirty:
    jsr tai_read_door
    cmp #TILE_DOOR_CLOSED
    beq !t42_pass+
    lda #$e3
    jmp !t42_fail+
!t42_pass:
    lda #$01
    sta tc_results + 41
    jmp !t43+
!t42_fail:
    sta tc_results + 41

    // ==========================================
    // Test 43: hp <= 20 can never bash, even with a
    // winning roll (roll 0 would pass any threshold).
    // ==========================================
!t43:
    lda #10
    jsr tai_set_hp
    lda #0
    sta tai_fixed_lo            // roll = 0
    sta tai_fixed_hi
    lda #TILE_DOOR_CLOSED
    ldx #0
    jsr tai_door_prep
    jsr monster_try_step
    bcs !t43_fail+
    jsr tai_read_door
    cmp #TILE_DOOR_CLOSED
    bne !t43_fail+
    lda #$01
    sta tc_results + 42
    jmp !t44+
!t43_fail:
    lda #$00
    sta tc_results + 42

    // ==========================================
    // Test 44: successful bash opens the door and prints
    // "You hear a door burst open!" (hp 100, roll 0 < K 3199).
    // ==========================================
!t44:
    :PatchJump(huff_print_msg, test_huff_print_msg)
    lda #100
    jsr tai_set_hp
    lda #0
    sta tai_fixed_lo            // roll = 0
    sta tai_fixed_hi
    sta tai_huff_calls
    lda #TILE_DOOR_CLOSED
    ldx #0
    jsr tai_door_prep
    jsr monster_try_step
    bcs !t44_fail+
    jsr tai_read_door
    cmp #TILE_DOOR_OPEN
    bne !t44_fail+
    lda tai_huff_calls
    cmp #1
    bne !t44_fail+
    lda #$01
    sta tc_results + 43
    jmp !t45+
!t44_fail:
    lda #$00
    sta tc_results + 43

    // ==========================================
    // Test 45: secret doors — door-capable monsters pass
    // through (door stays secret); others are blocked.
    // ==========================================
!t45:
    lda #TILE_SECRET
    ldx #4                      // Kobold: door-capable
    jsr tai_door_prep
    jsr tai_read_door           // monster's origin tile becomes occupied floor
    lda #TILE_FLOOR | FLAG_OCCUPIED
    ldy #19
    sta (zp_ptr0),y
    jsr monster_try_step
    bcc !t45_fail+              // capable monster passes
    lda zp_mon_x
    cmp #20
    bne !t45_fail+
    jsr tai_read_door
    and #TILE_TYPE_MASK
    cmp #TILE_SECRET            // door stays secret
    bne !t45_fail+
    // Non-capable monster is blocked by a secret door
    lda #TILE_SECRET
    ldx #0                      // White Harpy
    jsr tai_door_prep
    jsr monster_try_step
    bcs !t45_fail+
    lda zp_mon_x
    cmp #19
    bne !t45_fail+
    lda #$01
    sta tc_results + 44
    jmp !t46+
!t45_fail:
    lda #$00
    sta tc_results + 44

    // ==========================================
    // Test 46: occupied closed doors cannot be opened
    // (FLAG_OCCUPIED guard) — tile unchanged.
    // ==========================================
!t46:
    lda #TILE_DOOR_CLOSED | FLAG_OCCUPIED
    ldx #4                      // Kobold: door-capable
    jsr tai_door_prep
    jsr monster_try_step
    bcs !t46_fail+
    lda mat_action_dirty
    bne !t46_fail+
    jsr tai_read_door
    cmp #TILE_DOOR_CLOSED | FLAG_OCCUPIED
    bne !t46_fail+
    lda #$01
    sta tc_results + 45
    jmp !t47+
!t46_fail:
    lda #$00
    sta tc_results + 45

    // ==========================================
    // Test 47: door-capable monster picks a locked door —
    // unlocks without opening or moving (hp 100, lock 12:
    // N=(101)*62=6262, K=40*88-1=3119; roll 0 succeeds).
    // ==========================================
!t47:
    :PatchJump(rng_range_word, test_rng_word_fixed)
    lda #100
    jsr tai_set_hp
    lda #0
    sta tai_fixed_lo
    sta tai_fixed_hi
    lda #TILE_DOOR_CLOSED
    ldx #4                      // Kobold: door-capable
    jsr tai_door_prep
    lda #1
    sta door_state_count
    lda #20
    sta door_state_x
    lda #15
    sta door_state_y
    lda #12
    sta door_state_val
    jsr monster_try_step
    bcs !t47_fail+              // No move
    jsr tai_read_door
    cmp #TILE_DOOR_CLOSED       // Unlocked but NOT opened this turn
    bne !t47_fail+
    lda door_state_count        // Lock state cleared
    bne !t47_fail+
    lda #$01
    sta tc_results + 46
    jmp !t48+
!t47_fail:
    lda #$00
    sta tc_results + 46

    // ==========================================
    // Test 48: failed pick (roll 3119 >= K 3119) leaves the
    // door closed and locked.
    // ==========================================
!t48:
    lda #100
    jsr tai_set_hp
    lda #$2f
    sta tai_fixed_lo            // roll = 3119
    lda #$0c
    sta tai_fixed_hi
    lda #TILE_DOOR_CLOSED
    ldx #4
    jsr tai_door_prep
    lda #1
    sta door_state_count
    lda #20
    sta door_state_x
    lda #15
    sta door_state_y
    lda #12
    sta door_state_val
    jsr monster_try_step
    bcs !t48_fail+
    jsr tai_read_door
    cmp #TILE_DOOR_CLOSED
    bne !t48_fail+
    lda door_state_count
    cmp #1
    bne !t48_fail+
    lda door_state_val
    cmp #12
    bne !t48_fail+
    lda #$01
    sta tc_results + 47
    jmp !t49+
!t48_fail:
    lda #$00
    sta tc_results + 47

    // ==========================================
    // Test 49: door-capable monster bursts a stuck door —
    // opens it; no-break roll (1) clears the state.
    // ==========================================
!t49:
    :PatchJump(rng_range, test_rng_range)
    lda #100
    jsr tai_set_hp
    lda #0
    sta tai_fixed_lo            // burst roll 0 < K 2999
    sta tai_fixed_hi
    lda #1
    sta tai_rng_values          // break roll: 1 = no break
    lda #TILE_DOOR_CLOSED
    ldx #4
    jsr tai_door_prep
    lda #1
    sta door_state_count
    lda #20
    sta door_state_x
    lda #15
    sta door_state_y
    lda #$80 | 15
    sta door_state_val          // Stuck, magnitude 15
    jsr monster_try_step
    bcs !t49_fail+
    jsr tai_read_door
    cmp #TILE_DOOR_OPEN
    bne !t49_fail+
    lda door_state_count
    bne !t49_fail+
    lda #$01
    sta tc_results + 48
    jmp !t50+
!t49_fail:
    lda #$00
    sta tc_results + 48

    // ==========================================
    // Test 50: failed burst (roll 2999 >= K 2999) leaves the
    // stuck door closed and its state intact.
    // ==========================================
!t50:
    lda #100
    jsr tai_set_hp
    lda #$b7
    sta tai_fixed_lo            // roll = 2999
    lda #$0b
    sta tai_fixed_hi
    lda #TILE_DOOR_CLOSED
    ldx #4
    jsr tai_door_prep
    lda #1
    sta door_state_count
    lda #20
    sta door_state_x
    lda #15
    sta door_state_y
    lda #$80 | 15
    sta door_state_val
    jsr monster_try_step
    bcs !t50_fail+
    jsr tai_read_door
    cmp #TILE_DOOR_CLOSED
    bne !t50_fail+
    lda door_state_count
    cmp #1
    bne !t50_fail+
    lda door_state_val
    cmp #$80 | 15
    bne !t50_fail+
    lda #$01
    sta tc_results + 49
    jmp !t51+
!t50_fail:
    lda #$00
    sta tc_results + 49

    // ==========================================
    // Test 51: non-capable monster bashes a locked door with
    // the |s|-adjusted roll (hp 100, |s| 15: N=9595,
    // K=40*65-1=2599; roll 2598 succeeds) — door opens,
    // no-break roll clears state.
    // ==========================================
!t51:
    lda #100
    jsr tai_set_hp
    lda #$26
    sta tai_fixed_lo            // roll = 2598
    lda #$0a
    sta tai_fixed_hi
    lda #1
    sta tai_rng_values          // break roll: 1 = no break
    lda #TILE_DOOR_CLOSED
    ldx #0                      // White Harpy: not door-capable
    jsr tai_door_prep
    lda #1
    sta door_state_count
    lda #20
    sta door_state_x
    lda #15
    sta door_state_y
    lda #15
    sta door_state_val
    jsr monster_try_step
    bcs !t51_fail+
    jsr tai_read_door
    cmp #TILE_DOOR_OPEN
    bne !t51_fail+
    lda door_state_count
    bne !t51_fail+
    lda #$01
    sta tc_results + 50
    jmp !t52+
!t51_fail:
    lda #$00
    sta tc_results + 50

    // ==========================================
    // Test 52: burst break path — break roll 0 marks the
    // opened door broken (state 1).
    // ==========================================
!t52:
    lda #100
    jsr tai_set_hp
    lda #0
    sta tai_fixed_lo            // burst roll 0
    sta tai_fixed_hi
    sta tai_rng_values          // break roll: 0 = break
    lda #TILE_DOOR_CLOSED
    ldx #4
    jsr tai_door_prep
    lda #1
    sta door_state_count
    lda #20
    sta door_state_x
    lda #15
    sta door_state_y
    lda #$80 | 15
    sta door_state_val
    jsr monster_try_step
    bcs !t52_fail+
    jsr tai_read_door
    cmp #TILE_DOOR_OPEN
    bne !t52_fail+
    lda door_state_count
    cmp #1
    bne !t52_fail+
    lda door_state_val
    cmp #1                      // Broken
    bne !t52_fail+
    lda #$01
    sta tc_results + 51
    jmp !t53+
!t52_fail:
    lda #$00
    sta tc_results + 51

    // ==========================================
    // Test 53: pick boundary — hp == B (10 + lock difficulty)
    // must never pick (hp 22, lock 12). Regression guard:
    // cmp/beq used to exit with carry set = success.
    // ==========================================
!t53:
    lda #22
    jsr tai_set_hp
    lda #TILE_DOOR_CLOSED
    ldx #4                      // Kobold: door-capable
    jsr tai_door_prep
    lda #1
    sta door_state_count
    lda #20
    sta door_state_x
    lda #15
    sta door_state_y
    lda #12
    sta door_state_val
    jsr monster_try_step
    bcs !t53_fail+
    jsr tai_read_door
    cmp #TILE_DOOR_CLOSED
    bne !t53_fail+
    lda door_state_count
    cmp #1
    bne !t53_fail+
    lda door_state_val
    cmp #12
    bne !t53_fail+
    lda #$01
    sta tc_results + 52
    jmp !t54+
!t53_fail:
    lda #$00
    sta tc_results + 52

    // ==========================================
    // Test 54: burst boundary — hp == B (10 + |s|) must
    // never burst (hp 25, stuck 15).
    // ==========================================
!t54:
    lda #25
    jsr tai_set_hp
    lda #1
    sta tai_rng_values          // break roll: 1 = no break (bug path only)
    lda #TILE_DOOR_CLOSED
    ldx #4
    jsr tai_door_prep
    lda #1
    sta door_state_count
    lda #20
    sta door_state_x
    lda #15
    sta door_state_y
    lda #$80 | 15
    sta door_state_val
    jsr monster_try_step
    bcs !t54_fail+
    jsr tai_read_door
    cmp #TILE_DOOR_CLOSED
    bne !t54_fail+
    lda door_state_count
    cmp #1
    bne !t54_fail+
    lda door_state_val
    cmp #$80 | 15
    bne !t54_fail+
    lda #$01
    sta tc_results + 53
    jmp !t55+
!t54_fail:
    lda #$00
    sta tc_results + 53

    // ==========================================
    // Test 55: bash boundary — non-capable monster vs a plain
    // door with hp == B (20) must never burst it open.
    // ==========================================
!t55:
    lda #20
    jsr tai_set_hp
    lda #0
    sta tai_rng_values          // break roll: 0 = break (bug path only)
    lda #TILE_DOOR_CLOSED
    ldx #0                      // White Harpy: not door-capable
    jsr tai_door_prep
    // Plain door: no state entry (count stays 0)
    jsr monster_try_step
    bcs !t55_fail+
    jsr tai_read_door
    cmp #TILE_DOOR_CLOSED
    bne !t55_fail+
    lda door_state_count
    bne !t55_fail+
    lda #$01
    sta tc_results + 54
    jmp !t56+
!t55_fail:
    lda #$00
    sta tc_results + 54

    // ==========================================
    // Test 56: non-opener bash of an untracked plain door with a full
    // state table opens it unbroken even when break roll 0 is selected.
    // ==========================================
!t56:
    lda #100
    jsr tai_set_hp
    lda #0
    sta tai_fixed_lo            // Bash roll 0 succeeds
    sta tai_fixed_hi
    sta tai_rng_values          // Break roll 0 requests broken
    lda #TILE_DOOR_CLOSED
    ldx #0                      // White Harpy: not door-capable
    jsr tai_door_prep
    ldx #MAX_DOOR_STATES - 1
    lda #63
!t56_x:
    sta door_state_x,x
    dex
    bpl !t56_x-
    ldx #MAX_DOOR_STATES - 1
    lda #21
!t56_y:
    sta door_state_y,x
    dex
    bpl !t56_y-
    lda #MAX_DOOR_STATES
    sta door_state_count
    jsr monster_try_step
    bcs !t56_fail+
    jsr tai_read_door
    cmp #TILE_DOOR_OPEN
    bne !t56_fail+
    lda door_state_count
    cmp #MAX_DOOR_STATES       // No unrepresentable broken entry added
    bne !t56_fail+
    lda #$01
    sta tc_results + 55
    jmp !t57+
!t56_fail:
    lda #$00
    sta tc_results + 55

    // ==========================================
    // Test 57: an orthogonally adjacent normal-speed monster attacks exactly
    // once per AI tick and stays put. VMS Moria make_move ends the monster's
    // turn after make_attack (flag := true); trying the next direction must
    // not reach the player a second time.
    // ==========================================
!t57:
    jsr tai_restore_rng         // real generators from here on (tests 59-63 roll)
    lda #15                     // Player at (26,15): east of the monster
    jsr tai_attack_once
    bne !t57_fail+
    lda #$01
    sta tc_results + 56
    jmp !t58+
!t57_fail:
    lda #$00
    sta tc_results + 56

    // ==========================================
    // Test 58: a diagonally adjacent monster attacks exactly once and does
    // not also step to an orthogonal square in the same tick (open floor all
    // around, so a follow-on move would succeed).
    // ==========================================
!t58:
    lda #14                     // Player at (26,14): north-east of the monster
    jsr tai_attack_once
    bne !t58_fail+
    lda #$01
    sta tc_results + 57
    jmp !t59+
!t58_fail:
    lda #$00
    sta tc_results + 57

    // ==========================================
    // Test 59: random movement (MON-013, Umoria monsterMove). A Kobold given
    // CM_75_RANDOM (cr_speed $21) in test 16's corridor: 40 single-tick
    // trials from 10 squares away. Without the flag every trial steps
    // toward the player (test 16); with it about 74% of moves are random,
    // and in the one-row corridor only an east step of the eight random
    // ones lands on (21,15): about 34%, 14 of 40, step toward (band 4-32;
    // 40 with the roll removed). Before tai_restore_rng (2026-10-25) this ran
    // on the door tests' scripted stub, not real random numbers.
    // ==========================================
!t59:
    lda #$21
    sta cr_speed + 4
    lda #0
    sta t59_toward
    lda #40
    sta t59_left
!t59_trial:
    jsr monster_init_table
    lda #0
    sta zp_game_flags
    sta zp_eff_speed            // tests 36-40 leave haste/slow state behind
    sta player_pflags
    sta zp_turn_lo
    lda #8
    sta $c6
    ldx #15                     // test 16's corridor, (20,15)-(30,15)
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
!t59_fill:
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    iny
    cpy #31
    bne !t59_fill-
    lda #20
    sta ms_spawn_x
    lda #15
    sta ms_spawn_y
    lda #4
    jsr monster_spawn_one
    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda #MF_AWAKE
    sta (zp_ptr0),y
    lda #30
    sta zp_player_x
    lda #15
    sta zp_player_y
    jsr monster_ai_tick
    ldx #0
    jsr monster_get_ptr
    ldy #MX_X
    lda (zp_ptr0),y
    cmp #21
    bne !t59_next+
    inc t59_toward
!t59_next:
    dec t59_left
    bne !t59_trial-
    lda #1
    sta cr_speed + 4
    lda t59_toward
    cmp #33                     // random: ~55% (22 measured); none: 40 of 40
    bcs !t59_fail+
    cmp #4                      // and it does still move
    bcc !t59_fail+
    lda #$01
    sta tc_results + 58
    jmp !t60+
!t59_fail:
    lda #$00
    sta tc_results + 58

    // ==========================================
    // Tests 60-63: breeding (MON-016; VMS creature.inc mon_move, Umoria
    // monsterMultiplyCritter). An attack-only breeder (type 16, never moves)
    // with n creatures in its 3x3 square, itself included, multiplies when
    // n < 4 and randint(7n) = 1; while the player rests, a further 1 in 7.
    // Each trial is one production monster_ai_tick; a trial breeds or not.
    // ==========================================
!t60:
    // Test 60: three neighbours (n = 4): never, in 60 trials (the old flat
    // 1-in-12 roll bred about 5 times)
    lda #0
    sta auto_rest_active
    lda #3
    ldx #60
    jsr t60_run
    lda t60_births
    bne !t60_fail+
    lda #$01
    .byte $2c
!t60_fail:
    lda #$00
    sta tc_results + 59

    // Test 61: alone (n = 1): 1 in 7, about 36 of 250 (band 22-52), and
    // every clone awake (VMS creature.inc multiply_monster(.., false))
    lda #0
    ldx #250
    jsr t60_run
    lda t60_asleep
    bne !t61_fail+
    lda t60_births
    cmp #22
    bcc !t61_fail+
    cmp #53
    bcs !t61_fail+
    lda #$01
    .byte $2c
!t61_fail:
    lda #$00
    sta tc_results + 60

    // Test 62: two neighbours (n = 3): 1 in 21, about 12 of 250 (band 3-21)
    lda #2
    ldx #250
    jsr t60_run
    lda t60_births
    cmp #3
    bcc !t62_fail+
    cmp #22
    bcs !t62_fail+
    lda #$01
    .byte $2c
!t62_fail:
    lda #$00
    sta tc_results + 61

    // Test 63: alone while resting: 1 in 49, about 5 of 250 (at most 13;
    // the old roll ignored rest and bred about 21)
    lda #1
    sta auto_rest_active
    lda #0
    ldx #250
    jsr t60_run
    lda #0
    sta auto_rest_active
    lda t60_births
    cmp #14
    bcs !t63_fail+
    lda #$01
    .byte $2c
!t63_fail:
    lda #$00
    sta tc_results + 62

    // ==========================================
    // Tests 64-65: a creature acts only within its alert radius or in view
    // (MON-017; VMS creature.inc creatures `(cdis <= aaf) or (ml)`, Umoria
    // monsterAttackingUpdate). An awake Kobold (aaf 20) 25 squares down a
    // corridor: unseen it stays put; seen (MF_VISIBLE) it steps toward the
    // player. (Test 59 covers a Kobold inside its radius.)
    // ==========================================
    lda #0
    jsr t64_case
    cmp #20
    bne !t64_fail+
    lda #$01
    .byte $2c
!t64_fail:
    lda #$00
    sta tc_results + 63

    lda #MF_VISIBLE
    jsr t64_case
    cmp #21
    bne !t65_fail+
    lda #$01
    .byte $2c
!t65_fail:
    lda #$00
    sta tc_results + 64

    // ==========================================
    // Test 66: the Quylthulg never moves (Umoria monster.cpp monsterMove: no
    // CM_MOVE_NORMAL or random bit, CMOVE $00010004). Test 65's case with
    // the shipped Quylthulg cr_mflags ($01 = CF_ATTACK_ONLY; tier3.s/tier4.s,
    // checked by test_monster_attack.s t42): the seen, awake creature stays
    // at x 20. Its pre-2026-11-01 flags ($00) behave as test 65 (x 21).
    // ==========================================
    lda cr_mflags + 4
    pha
    lda #CF_ATTACK_ONLY
    sta cr_mflags + 4
    lda #MF_VISIBLE
    jsr t64_case
    tax
    pla
    sta cr_mflags + 4
    cpx #20
    bne !t66_fail+
    lda #$01
    .byte $2c
!t66_fail:
    lda #$00
    sta tc_results + 65

    // ==========================================
    // Tests 67-68: Teleport To (VMS creature.inc cast_spell 7 ->
    // spells.inc teleport_to; Umoria spellTeleportPlayerTo) through
    // production monster_pick_spell: the player lands on a free floor square
    // next to the caster, 8 casts from 25 squares away (before 2026-11-01
    // a random square anywhere). With all 8 neighbours walled the player
    // stays put (Moria8 tries only the neighbours; upstream widens the ring).
    // ==========================================
    lda #8
    sta t60_left
!t67_loop:
    lda #TILE_FLOOR | FLAG_LIT
    jsr t67_cast
    lda vis_room_revealed       // the teleport's redraw request
    beq !t67_fail+
    lda zp_player_x
    sec
    sbc #19
    cmp #3
    bcs !t67_fail+              // x outside 19-21
    lda zp_player_y
    sec
    sbc #14
    cmp #3
    bcs !t67_fail+              // y outside 14-16
    lda zp_player_x
    cmp #20
    bne !t67_next+
    lda zp_player_y
    cmp #15
    beq !t67_fail+              // the caster's own square
!t67_next:
    dec t60_left
    bne !t67_loop-
    lda #$01
    .byte $2c
!t67_fail:
    lda #$00
    sta tc_results + 66

    lda #TILE_WALL_V | FLAG_LIT
    jsr t67_cast
    lda zp_player_x
    cmp #45
    bne !t68_fail+
    lda zp_player_y
    cmp #15
    bne !t68_fail+
    lda #$01
    .byte $2c
!t68_fail:
    lda #$00
    sta tc_results + 67

    // Test 69: two Rings of Speed stack (MON-026; VMS and Umoria add every
    // speed bonus): a Kobold (speed 1) is at -1 and acts on turns divisible
    // by 3 only (Umoria monsterMovementRate: 2 - s), the turn's high byte
    // counted ($0100 = 256: 1 mod 3, skipped; $0102 = 258: 0 mod 3). Until
    // 2026-11-10 the second ring did nothing: every other turn.
    lda #ITEM_SLOT_RING_OF_SPEED
    sta inv_item_id + EQUIP_RING
    sta inv_item_id + EQUIP_RING2
    .if (ITEM_PAGE_RING_OF_SPEED != 0) {
        lda #ITEM_PAGE_RING_OF_SPEED
        sta inv_ego + EQUIP_RING
        sta inv_ego + EQUIP_RING2
    }
    lda #0
    sta zp_eff_speed
    lda #1
    sta zp_turn_hi
    lda #0                      // 256
    jsr t69_kobold_turn
    cmp #20
    bne !t69_fail+
    lda #2                      // 258
    jsr t69_kobold_turn
    cmp #21
    bne !t69_fail+
    lda #$01
    .byte $2c
!t69_fail:
    lda #$00
    sta tc_results + 68
    lda #0
    sta zp_turn_hi

    // Test 70: haste and two rings stack too: at -2 the Kobold acts on
    // turns divisible by 4 (6: skipped, though divisible by 3; 8: one move).
    lda #10
    sta zp_eff_speed            // hasted
    lda #6
    jsr t69_kobold_turn
    cmp #20
    bne !t70_fail+
    lda #8
    jsr t69_kobold_turn
    cmp #21
    bne !t70_fail+
    lda #$01
    .byte $2c
!t70_fail:
    lda #$00
    sta tc_results + 69
    lda #0
    sta zp_eff_speed
    lda #FI_EMPTY
    sta inv_item_id + EQUIP_RING
    sta inv_item_id + EQUIP_RING2

    // Test 71: player +4 speed (2 Rings of Speed + Boots of Speed + Haste) vs
    // speed-0 monster (s = -4) clamps s + 3 to 0 (mod 5 cadence, no OOB read);
    // plus MON-045 speed code 3 (3 moves normal, 2 vs +1 haste, hasted
    // speed-2 -> 3, triple-move cap) and resident town cr_speed parity.
    lda #ITEM_SLOT_RING_OF_SPEED
    sta inv_item_id + EQUIP_RING
    sta inv_item_id + EQUIP_RING2
    .if (ITEM_PAGE_RING_OF_SPEED != 0) {
        lda #ITEM_PAGE_RING_OF_SPEED
        sta inv_ego + EQUIP_RING
        sta inv_ego + EQUIP_RING2
    }
    lda #ITEM_SLOT_SOFT_LEATHER_BOOTS
    sta inv_item_id + EQUIP_FEET
    lda #(ITEM_PAGE_SOFT_LEATHER_BOOTS | EGO_SPEED)
    sta inv_ego + EQUIP_FEET
    lda #10
    sta zp_eff_speed
    lda cr_speed + 4
    pha
    lda #0
    sta cr_speed + 4
    sta zp_turn_hi
    lda #4                      // 4 mod 5 != 0 -> skipped
    jsr t69_kobold_turn
    cmp #20
    bne !t71_fail_a+
    lda mat_fast
    cmp #4
    bne !t71_fail_a+
    lda #5                      // 5 mod 5 == 0 -> acts once
    jsr t69_kobold_turn
    cmp #21
    bne !t71_fail_a+
    lda #1
    sta zp_turn_hi
    lda #3                      // 259 mod 5 == 4 -> skipped
    jsr t69_kobold_turn
    cmp #20
    bne !t71_fail_a+
    lda #4                      // 260 mod 5 == 0 -> acts once
    jsr t69_kobold_turn
    cmp #21
    beq !t71_spd3+
!t71_fail_a:
    jmp !t71_fail+

!t71_spd3:
    // Clear player speed items/timer before speed-3 checks
    lda #0
    sta zp_turn_hi
    sta zp_eff_speed
    .if (ITEM_PAGE_RING_OF_SPEED != 0) {
        sta inv_ego + EQUIP_RING
        sta inv_ego + EQUIP_RING2
    }
    sta inv_ego + EQUIP_FEET
    lda #FI_EMPTY
    sta inv_item_id + EQUIP_RING
    sta inv_item_id + EQUIP_RING2
    sta inv_item_id + EQUIP_FEET

    // Speed code 3 at normal player speed -> 3 moves/turn (x: 20 -> 23)
    lda #3
    sta cr_speed + 4
    lda #0
    jsr t71_speed_turn
    cmp #23
    bne !t71_fail+

    // Speed code 3 vs +1 player haste -> 2 moves/turn (x: 20 -> 22)
    lda #10
    sta zp_eff_speed
    lda #0
    jsr t71_speed_turn
    cmp #22
    bne !t71_fail+

    // Hasted speed-2 monster (MX_SPEED_CNT = 1) at normal player speed -> 3 moves/turn
    lda #0
    sta zp_eff_speed
    lda #2
    sta cr_speed + 4
    lda #1
    jsr t71_speed_turn
    cmp #23
    bne !t71_fail+

    // Triple-move cap: hasted speed-3 monster (MX_SPEED_CNT = 1) -> 3 moves/turn
    lda #3
    sta cr_speed + 4
    lda #1
    jsr t71_speed_turn
    cmp #23
    bne !t71_fail+

    // Triple-move cap: speed-3 monster vs slowed player (s = 4) -> 3 moves/turn
    lda #0
    sta zp_eff_speed
    lda #10                     // slowed
    sta zp_eff_slow
    lda #0
    jsr t71_speed_turn
    cmp #23
    bne !t71_fail+
    lda #0
    sta zp_eff_slow

    // Town cr_speed parity: all 8 resident bytes match tier0_cr_speed
    ldx #TOWN_CREATURE_COUNT - 1
!t71_town_chk:
    lda cr_speed + TOWN_CREATURE_BASE,x
    cmp t71_town_speeds,x
    bne !t71_fail+
    dex
    bpl !t71_town_chk-

    // Provoked townie with random-move bits ($39) takes at most 1 move (CR_SPEED_MASK)
    lda #0
    sta zp_eff_speed
    lda #TOWN_CREATURE_BASE + 5
    jsr t71_town_provoked_turn
    cmp #22
    bcs !t71_fail+
    cmp #19
    bcc !t71_fail+

    // Provoked Squint-Eyed Rogue ($01) moves deterministically 1 tile (20 -> 21)
    lda #TOWN_CREATURE_BASE + 4
    jsr t71_town_provoked_turn
    cmp #21
    bne !t71_fail+

    lda #$01
    .byte $2c
!t71_fail:
    lda #$00
    sta tc_results + 70
    pla
    sta cr_speed + 4
    lda #0
    sta zp_turn_hi
    sta zp_eff_speed
    .if (ITEM_PAGE_RING_OF_SPEED != 0) {
        sta inv_ego + EQUIP_RING
        sta inv_ego + EQUIP_RING2
    }
    sta inv_ego + EQUIP_FEET
    lda #FI_EMPTY
    sta inv_item_id + EQUIP_RING
    sta inv_item_id + EQUIP_RING2
    sta inv_item_id + EQUIP_FEET

    // Test 72: non-wall-passing monster (Kobold, CM2_PHASE == 0) is blocked by TILE_RUBBLE.
    jsr monster_init_table
    lda #0
    sta zp_game_flags
    sta zp_eff_speed
    sta zp_turn_hi
    lda #1
    sta zp_turn_lo
    ldx #14
!t72_wall_row:
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #19
    lda #TILE_WALL_H | FLAG_LIT
!t72_wall_col:
    sta (zp_ptr0),y
    iny
    cpy #26
    bne !t72_wall_col-
    inx
    cpx #17
    bne !t72_wall_row-
    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    ldy #21
    lda #TILE_RUBBLE | FLAG_LIT
    sta (zp_ptr0),y
    ldy #22
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    ldy #23
    sta (zp_ptr0),y
    ldy #24
    sta (zp_ptr0),y
    lda #20
    sta ms_spawn_x
    lda #15
    sta ms_spawn_y
    lda #4                      // Kobold (CM2_PHASE == 0)
    jsr monster_spawn_one
    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda #MF_AWAKE
    sta (zp_ptr0),y
    lda #24
    sta zp_player_x
    lda #15
    sta zp_player_y
    jsr monster_ai_tick
    ldx #0
    jsr monster_get_ptr
    ldy #MX_X
    lda (zp_ptr0),y
    cmp #20
    bne !t72_fail+
    lda #$01
    .byte $2c
!t72_fail:
    lda #$00
    sta tc_results + 71

!tests_done:
    jmp test_finish

t71_town_speeds:
    .byte $09, $09, $09, $09, $01, $39, $09, $09

// t71_speed_turn — Awake Kobold (cr_speed + 4 as set) at (20,15) with
// MX_SPEED_CNT = A, player at (30,15), one monster_ai_tick on turn 1.
// Output: A = slot 0 MX_X.
t71_speed_turn:
    pha
    lda #1
    sta zp_turn_lo
    jsr monster_init_table
    lda #0
    sta zp_game_flags
    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
!t71s_fill:
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    iny
    cpy #31
    bne !t71s_fill-
    lda #20
    sta ms_spawn_x
    lda #15
    sta ms_spawn_y
    lda #4
    jsr monster_spawn_one
    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda #MF_AWAKE
    sta (zp_ptr0),y
    pla
    ldy #MX_SPEED_CNT
    sta (zp_ptr0),y
    lda #30
    sta zp_player_x
    lda #15
    sta zp_player_y
    jsr monster_ai_tick
    ldx #0
    jsr monster_get_ptr
    ldy #MX_X
    lda (zp_ptr0),y
    rts

// t71_town_provoked_turn — Provoked town creature A at (20,15), player at
// (24,15), one monster_ai_tick on turn 1. Output: A = slot 0 MX_X.
t71_town_provoked_turn:
    pha
    lda #1
    sta zp_turn_lo
    jsr monster_init_table
    lda #0
    sta zp_game_flags
    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #19
!t71t_fill:
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    iny
    cpy #26
    bne !t71t_fill-
    lda #20
    sta ms_spawn_x
    lda #15
    sta ms_spawn_y
    pla
    jsr monster_spawn_one
    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda #(MF_AWAKE | MF_PROVOKED | MF_VISIBLE)
    sta (zp_ptr0),y
    lda #24
    sta zp_player_x
    lda #15
    sta zp_player_y
    jsr monster_ai_tick
    ldx #0
    jsr monster_get_ptr
    ldy #MX_X
    lda (zp_ptr0),y
    rts

// t69_kobold_turn — An awake Kobold (speed 1) at (20,15) on a lit floor
// row, the player at (30,15), one production monster_ai_tick on turn A
// (zp_turn_hi as set). Output: A = the Kobold's x.
t69_kobold_turn:
    sta zp_turn_lo
    jsr monster_init_table
    lda #0
    sta zp_game_flags
    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
!t69_fill:
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    iny
    cpy #31
    bne !t69_fill-
    lda #20
    sta ms_spawn_x
    lda #15
    sta ms_spawn_y
    lda #4                      // Kobold (speed=1)
    jsr monster_spawn_one
    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda #MF_AWAKE
    sta (zp_ptr0),y
    lda #30
    sta zp_player_x
    lda #15
    sta zp_player_y
    jsr monster_ai_tick
    ldx #0
    jsr monster_get_ptr
    ldy #MX_X
    lda (zp_ptr0),y
    rts

// t67_cast — Tile A on the 8 squares around (20,15), floor under an awake
// Kobold there that casts Teleport To (MSF_TELEPORT through production
// monster_pick_spell) at the player on (45,15). Output: zp_player_x/y.
t67_cast:
    sta t60_i
    ldx #14
!t67c_row:
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #19
    lda t60_i
!t67c_col:
    sta (zp_ptr0),y
    iny
    cpy #22
    bne !t67c_col-
    inx
    cpx #17
    bne !t67c_row-
    ldy #20                     // the caster's square (20,15) stays floor
    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    jsr monster_init_table
    lda #20
    sta ms_spawn_x
    sta zp_mon_x
    lda #15
    sta ms_spawn_y
    sta zp_mon_y
    sta zp_player_y
    lda #4                      // Kobold
    sta zp_mon_type
    jsr monster_spawn_one
    lda #45
    sta zp_player_x
    lda #0
    sta zp_mon_idx
    sta zp_msg_flags
    sta vis_room_revealed
    lda cr_spell_flags + 4
    pha
    lda #MSF_TELEPORT
    sta cr_spell_flags + 4
    jsr monster_pick_spell
    pla
    sta cr_spell_flags + 4
    rts

// tai_restore_rng — Undo the door tests' PatchJump on both generators.
tai_restore_rng:
    ldx #2
!trr_loop:
    lda tai_rng_orig,x
    sta rng_range,x
    lda tai_rng_word_orig,x
    sta rng_range_word,x
    dex
    bpl !trr_loop-
    rts

// t64_case — A = extra monster flags (0 or MF_VISIBLE): an awake Kobold at
// (20,15), the player at (45,15), one monster_ai_tick; A = the Kobold's x.
t64_case:
    sta t60_i
    jsr monster_init_table
    lda #0
    sta zp_game_flags
    sta zp_eff_speed
    sta player_pflags
    sta zp_turn_lo
    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda #TILE_FLOOR | FLAG_LIT
!t64_fill:
    sta (zp_ptr0),y
    iny
    cpy #47
    bne !t64_fill-
    lda #20
    sta ms_spawn_x
    lda #15
    sta ms_spawn_y
    lda #4                      // Kobold, aaf 20
    jsr monster_spawn_one
    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda t60_i
    ora #MF_AWAKE
    sta (zp_ptr0),y
    lda #45
    sta zp_player_x
    lda #15
    sta zp_player_y
    jsr monster_ai_tick
    ldx #0
    jsr monster_get_ptr
    ldy #MX_X
    lda (zp_ptr0),y
    rts

// t60_run — A = neighbours (0-3), X = trials: t60_births = trials in which
// a lone attack-only breeder at (25,15) multiplied in one monster_ai_tick.
t60_run:
    sta t60_n
    stx t60_left
    lda #0
    sta t60_births
    sta t60_asleep
!t60r_trial:
    jsr monster_init_table
    lda #0
    sta zp_game_flags
    sta zp_eff_speed
    sta player_pflags
    sta zp_turn_lo
    ldx #14                     // floor at (20-34, 14-16)
!t60r_row:
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda #TILE_FLOOR | FLAG_LIT
!t60r_fill:
    sta (zp_ptr0),y
    iny
    cpy #35
    bne !t60r_fill-
    inx
    cpx #17
    bne !t60r_row-
    lda #25
    sta ms_spawn_x
    lda #15
    sta ms_spawn_y
    lda #16                     // CF_ATTACK_ONLY | CF_BREEDER
    jsr monster_spawn_one
    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda #MF_AWAKE
    sta (zp_ptr0),y
    ldx #0
!t60r_nb:
    cpx t60_n
    beq !t60r_nb_done+
    stx t60_i
    lda t60_nx,x
    sta ms_spawn_x
    lda t60_ny,x
    sta ms_spawn_y
    lda #6                      // CF_ATTACK_ONLY, not a breeder
    jsr monster_spawn_one
    ldx t60_i
    inx
    jmp !t60r_nb-
!t60r_nb_done:
    lda #27                     // within the breeder's alert radius 2 (MON-017)
    sta zp_player_x
    lda #15
    sta zp_player_y
    lda zp_mon_count
    sta t60_before
    jsr monster_ai_tick
    lda zp_mon_count
    cmp t60_before
    beq !t60r_next+
    inc t60_births
    ldx t60_before              // the clone: the first free row
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda (zp_ptr0),y
    and #MF_AWAKE
    bne !t60r_next+
    inc t60_asleep
!t60r_next:
    dec t60_left
    beq !t60r_done+
    jmp !t60r_trial-
!t60r_done:
    rts

test_end:

.assert "Monster AI test body must stay below MAP_BASE", test_end < MAP_BASE, true
