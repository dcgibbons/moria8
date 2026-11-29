// test_monster.s — Runtime tests for monster.s
//
// Tests: monster_init_table, monster_spawn_one, monster_find_at,
//        monster_remove, pick_creature_type, monster_spawn_level.
//
// Results at $0400-$0411: $01 = pass, $00 = fail per test

// The item-name streams sit above the I/O hole, out of the body's way: no
// item is named here (2026-11-11, when player_calc_stats's ZP stat mirrors
// took the body 8 bytes past MAP_BASE, where the test map overwrote it).
#define C64_TEST_NAME_STREAMS_A000
.pc = $0801 "BASIC Stub"
:BasicUpstart2(test_bootstrap)

// Exit trampoline at $080E — banks out BASIC, copies results, breaks.
// MUST be in "Test Code" segment so run_tests.sh sets breakpoint here (below $A000).
.pc = $080E "Test Code"
test_bootstrap:
    :BankOutBasic()
    jmp test_start
test_exit_trampoline:
    ldx #28
!tc_copy:
    lda tc_results,x
    sta $0400,x
    dex
    bpl !tc_copy-
    brk

.pc = $0828 "Main"

.encoding "screencode_mixed"

player_cast_spell:
    rts

player_pray:
    rts

magic_recalc_mana:
    rts

magic_check_new_spells:
    rts

.segmentdef TestNameStreams [start=$E100]
.segmentdef TestUnused [start=$E100, min=$E100, max=$FFF9]
.segmentdef TestCreateOverlay [start=$D000, min=$D000, max=$DFFF]
#define PLAYER_CHARGEN_EXTERNAL
#define TRAP_TRIGGER_EXTERNAL
#define ITEM_SPAWN_EXTERNAL
#define PICK_ITEM_TYPE_EXTERNAL
#import "../../../../core/6502/zeropage.s"
#import "../memory.s"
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
#import "../../../../core/6502/ui_status.s"
#import "../../../../core/6502/ui_help_clear.s"
#import "../../../../core/6502/stat_display.s"
.segment TestCreateOverlay
player_create:
    brk
.segment Default
#import "../../../../core/6502/sound.s"
#import "../../../../core/6502/dungeon_data.s"
#import "../../../../core/6502/dungeon_gen.s"
#import "../../../../core/6502/huffman.s"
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
#import "../../../../core/6502/ego_items.s"
#import "../../../../core/6502/special_rooms_stubs.s"
.segment TestUnused
#import "../../../../core/6502/trap_trigger_cold.s"
#import "../../../../core/6502/player_chargen_cold.s"
#import "../../../../core/6502/item_spawn_cold.s"
#import "../../../../core/6502/pick_item_type_cold.s"
#import "../../../../core/6502/player_items.s"
.segment Default
#import "../../../../core/6502/spell_data.s"
#import "../../../../core/6502/projectile.s"
#import "../../../../core/6502/spell_effects.s"
#import "../dungeon_render.s"
#import "../../../../core/6502/dungeon_los.s"
#import "../../../../core/6502/player_move.s"
#import "../../../../core/6502/combat.s"
#import "../../../../core/6502/scene_mat_tile.s"
#import "../../../../core/6502/monster_attack.s"
#import "../../../../core/6502/turn.s"
ui_help_display:
store_init_all:
store_restock_all:
store_enter:
    rts
bit_mask_table:
    .byte $01, $02, $04, $08, $10, $20, $40, $80
#import "../../../../core/6502/ui_trampoline_stubs.s"

// Strings referenced by imported modules but defined in main.s
press_key_str:
    .text "PRESS ANY KEY" ; .byte 0

// Test scratch
t7_count:  .byte 0
t7_ok:     .byte 0
t9_count:  .byte 0
t9_mask:   .byte 0
tc_results: .fill 29, $ff       // Test results buffer (copied to $0400 by trampoline)
test_force_deep_tier_spawn: .byte 0

.macro PatchJump(target, replacement) {
    lda #$4c
    sta target
    lda #<replacement
    sta target + 1
    lda #>replacement
    sta target + 2
}

test_tier_check_transition:
    lda test_force_deep_tier_spawn
    beq !done+
    lda #4
    sta current_tier
    lda #1
    sta tier_loaded
    lda #2
    sta active_dungeon_count
    lda #49
    sta cr_level+0
    lda #60
    sta cr_level+1
!done:
    rts

// Dropped ui_* imports to stay under the map-overlap boundary.
ui_char_display:
ui_inv_display:
ui_inv_select_display:
ui_equip_display:
    rts
count_spells_known:
    rts

test_start:
    // Initialize result area to $ff (untested)
    ldx #15
    lda #$ff
!clr:
    sta tc_results,x
    dex
    bpl !clr-

    :PatchJump(tier_check_transition, test_tier_check_transition)

    // Seed RNG deterministically
    lda #$42
    sta zp_rng_0
    lda #$13
    sta zp_rng_1
    lda #$7a
    sta zp_rng_2
    lda #$f1
    sta zp_rng_3

    // Set player dungeon level to 1
    lda #1
    sta zp_player_dlvl

    // Set light radius for rendering tests
    lda #1
    sta zp_light_radius
    lda #0
    sta test_force_deep_tier_spawn

    // ==========================================
    // Test 1: monster_init_table clears all slots
    // ==========================================
    jsr monster_init_table

    // Check slot 0 type = $ff
    ldx #0
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda (zp_ptr0),y
    cmp #EMPTY_SLOT
    bne !t1_fail+

    // Check slot 31 type = $ff
    ldx #31
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda (zp_ptr0),y
    cmp #EMPTY_SLOT
    bne !t1_fail+

    // Check count = 0
    lda zp_mon_count
    bne !t1_fail+

    lda #$01
    sta tc_results+0
    jmp !t2+
!t1_fail:
    lda #$00
    sta tc_results+0

    // ==========================================
    // Test 2: monster_spawn_one places monster correctly
    // ==========================================
!t2:
    jsr monster_init_table

    // First we need a floor tile. Generate a dungeon level.
    lda #1
    sta zp_player_dlvl
    lda #0
    sta level_entry_dir
    jsr level_generate

    // Put player somewhere safe
    lda #10
    sta zp_player_x
    sta zp_player_y

    // Set spawn position
    lda #20
    sta ms_spawn_x
    lda #15
    sta ms_spawn_y

    // Write a floor tile at (20,15) for the test
    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y

    // Spawn type 4 (Kobold)
    lda #4
    jsr monster_spawn_one
    bcc !t2_fail+

    // X should be slot index 0
    cpx #0
    bne !t2_fail+

    // Check stored position
    jsr monster_get_ptr
    ldy #MX_X
    lda (zp_ptr0),y
    cmp #20
    bne !t2_fail+
    ldy #MX_Y
    lda (zp_ptr0),y
    cmp #15
    bne !t2_fail+

    // Check type
    ldy #MX_TYPE
    lda (zp_ptr0),y
    cmp #4
    bne !t2_fail+

    // Check HP > 0
    ldy #MX_HP_LO
    lda (zp_ptr0),y
    bne !t2_pass+
    ldy #MX_HP_HI
    lda (zp_ptr0),y
    beq !t2_fail+

!t2_pass:
    lda #$01
    sta tc_results+1
    jmp !t3+
!t2_fail:
    lda #$00
    sta tc_results+1

    // ==========================================
    // Test 3: monster_spawn_one sets FLAG_OCCUPIED
    // ==========================================
!t3:
    // Check the map tile at (20,15) has FLAG_OCCUPIED set
    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda (zp_ptr0),y
    and #FLAG_OCCUPIED
    bne !t3_pass+
    lda #$00
    sta tc_results+2
    jmp !t4+
!t3_pass:
    lda #$01
    sta tc_results+2

    // ==========================================
    // Test 4: monster_find_at returns correct index
    // ==========================================
!t4:
    lda #20                     // x
    ldy #15                     // y
    jsr monster_find_at
    bcc !t4_fail+
    cpx #0                      // Should be slot 0
    bne !t4_fail+
    lda #$01
    sta tc_results+3
    jmp !t5+
!t4_fail:
    lda #$00
    sta tc_results+3

    // ==========================================
    // Test 5: monster_find_at miss returns carry clear
    // ==========================================
!t5:
    lda #30                     // x (no monster here)
    ldy #30                     // y
    jsr monster_find_at
    bcs !t5_fail+
    lda #$01
    sta tc_results+4
    jmp !t6+
!t5_fail:
    lda #$00
    sta tc_results+4

    // ==========================================
    // Test 6: monster_remove clears slot, flag, and count
    // ==========================================
!t6:
    // Count should be 1 (from test 2 spawn)
    lda zp_mon_count
    cmp #1
    bne !t6_fail+

    ldx #0
    jsr monster_remove

    // Check slot is empty
    ldx #0
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda (zp_ptr0),y
    cmp #EMPTY_SLOT
    bne !t6_fail+

    // Check FLAG_OCCUPIED cleared on map
    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda (zp_ptr0),y
    and #FLAG_OCCUPIED
    bne !t6_fail+

    // Check count decremented to 0
    lda zp_mon_count
    bne !t6_fail+

    lda #$01
    sta tc_results+5
    jmp !t7+
!t6_fail:
    lda #$00
    sta tc_results+5

    // ==========================================
    // Test 7: pick_creature_type respects the cumulative depth cap (dlvl=1).
    // ==========================================
!t7:
    lda #1
    sta zp_player_dlvl
    lda #10
    sta t7_count
    lda #1
    sta t7_ok                   // Assume pass

!t7_loop:
    jsr pick_creature_type
    tax
    lda cr_level,x
    cmp #2
    bcs !t7_bad+
    jmp !t7_next+
!t7_bad:
    lda #0
    sta t7_ok
!t7_next:
    dec t7_count
    bne !t7_loop-

    lda t7_ok
    sta tc_results+6

    // ==========================================
    // Test 8: pick_creature_type returns the only eligible creature when a
    //         loaded deep roster has a single entry at or below dlvl.
    // ==========================================
    lda cr_level+0
    pha
    lda cr_level+1
    pha
    lda active_dungeon_count
    pha
    lda #49
    sta zp_player_dlvl
    lda #2
    sta active_dungeon_count
    lda #49
    sta cr_level+0
    lda #60
    sta cr_level+1
    jsr pick_creature_type
    cmp #0
    bne !t8_fail+
!t8_pass:
    lda #$01
    sta tc_results+7
    jmp !t8_restore+
!t8_fail:
    lda #$00
    sta tc_results+7
!t8_restore:
    pla
    sta active_dungeon_count
    pla
    sta cr_level+1
    pla
    sta cr_level+0
    jmp !t9+

    // ==========================================
    // Test 9: pick_creature_type uses every loaded creature at or below the
    // current depth instead of collapsing to a narrow high-end band.
    // ==========================================
!t9:
    lda cr_level+0
    pha
    lda cr_level+1
    pha
    lda cr_level+2
    pha
    lda cr_level+3
    pha
    lda active_dungeon_count
    pha

    lda #4
    sta active_dungeon_count
    lda #1
    sta cr_level+0
    lda #20
    sta cr_level+1
    lda #25
    sta cr_level+2
    lda #30
    sta cr_level+3

    lda #35
    sta zp_player_dlvl
    lda #16
    sta t9_count
    lda #0
    sta t9_mask
!t9_loop:
    jsr pick_creature_type
    cmp #4
    bcs !t9_fail+
    tax
    lda t9_mask
    ora bit_mask_table,x
    sta t9_mask
    jmp !t9_next+
!t9_fail:
    lda #$00
    sta tc_results+8
    jmp !t9_restore+
!t9_next:
    dec t9_count
    bne !t9_loop-
    lda t9_mask
    and #%00000111
    beq !t9_fail+
!t9_pass:
    lda #$01
    sta tc_results+8
    jmp !t9_restore+
!t9_fail:
    lda #$00
    sta tc_results+8
!t9_restore:
    pla
    sta active_dungeon_count
    pla
    sta cr_level+3
    pla
    sta cr_level+2
    pla
    sta cr_level+1
    pla
    sta cr_level+0

    // ==========================================
    // Test 10: monster_spawn_level correct count (dlvl=1)
    // Count = 2 + rng(4) + 1/3 = 2 + [0,3] + 0 = [2,5], cap 14
    // ==========================================
    lda #1
    sta zp_player_dlvl
    lda #0
    sta level_entry_dir
    jsr level_generate          // Need a fresh map

    // Set player position
    lda #10
    sta zp_player_x
    sta zp_player_y

    jsr monster_spawn_level

    lda zp_mon_count
    cmp #2
    bcc !t9_fail+
    cmp #MAX_MONSTERS+1
    bcs !t9_fail+               // Must be <= MAX_MONSTERS (group spawn adds extras)
    lda #$01
    sta tc_results+9
    jmp !t10+
!t9_fail:
    lda #$00
    sta tc_results+9

    // ==========================================
    // Test 11: monster_spawn_level spawns townspeople (dlvl=0)
    // Count should be 4-7 (4 + rng(4))
    // ==========================================
!t10:
    lda #0
    sta zp_player_dlvl
    lda #0
    sta level_entry_dir
    jsr level_generate          // Need a town map for floor tiles
    lda #10
    sta zp_player_x
    sta zp_player_y
    jsr monster_spawn_level

    // Count should be >= 4 and <= 7
    lda zp_mon_count
    cmp #4
    bcc !t10_fail+
    cmp #8
    bcs !t10_fail+
    lda #$01
    sta tc_results+10
    jmp !t11+
!t10_fail:
    lda #$00
    sta tc_results+10

    // ==========================================
    // Test 12: monster_spawn_level uses the active deep roster when it is
    // already valid, rather than collapsing to a single fallback monster.
    // ==========================================
!t11:
    lda cr_level+0
    pha
    lda cr_level+1
    pha
    lda active_dungeon_count
    pha
    lda #49
    sta zp_player_dlvl
    lda #0
    sta level_entry_dir
    jsr level_generate
    lda #10
    sta zp_player_x
    sta zp_player_y
    lda #2
    sta active_dungeon_count
    lda #49
    sta cr_level+0
    lda #60
    sta cr_level+1
    jsr monster_spawn_level

    lda zp_mon_count
    beq !t11_fail+
    ldx #0
!t11_loop:
    cpx zp_mon_count
    bcs !t11_pass+
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda (zp_ptr0),y
    cmp #0
    bne !t11_fail+
    inx
    jmp !t11_loop-
!t11_pass:
    lda #$01
    sta tc_results+11
    jmp !t11_restore+
!t11_fail:
    lda #$00
    sta tc_results+11
!t11_restore:
    pla
    sta active_dungeon_count
    pla
    sta cr_level+1
    pla
    sta cr_level+0
    jmp !t12+

    // ==========================================
    // Test 13: eff_kill_monster marks a pending redraw when it removes a monster.
    // ==========================================
!t12:
    jsr monster_init_table
    lda #0
    sta turn_scene_dirty
    sta turn_action_redraw_pending
    lda #$60
    sta combat_award_xp
    sta combat_check_levelup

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
    lda #TOWN_CREATURE_BASE
    jsr monster_spawn_one
    bcc !t12_fail+

    jsr eff_kill_monster

    lda turn_action_redraw_pending
    cmp #1
    bne !t12_fail+
    lda turn_scene_dirty
    bne !t12_fail+

    ldx #0
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda (zp_ptr0),y
    cmp #EMPTY_SLOT
    bne !t12_fail+

    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda (zp_ptr0),y
    and #FLAG_OCCUPIED
    bne !t12_fail+

    lda #$01
    sta tc_results+12
    jmp !t13+
!t12_fail:
    lda #$00
    sta tc_results+12

    // ==========================================
    // Test 14: E/W movement out of range clears MF_VISIBLE.
    // ==========================================
!t13:
    jsr setup_visibility_axis_test
    lda #19
    sta zp_player_x
    jsr monster_update_visibility_all
    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda (zp_ptr0),y
    and #MF_VISIBLE
    beq !t13_pass+
    lda #$00
    sta tc_results+13
    jmp !t14+
!t13_pass:
    lda #$01
    sta tc_results+13

    // ==========================================
    // Test 15: N/S movement out of range clears MF_VISIBLE.
    // ==========================================
!t14:
    jsr setup_visibility_axis_test
    lda #15
    sta zp_player_y
    jsr monster_update_visibility_all
    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda (zp_ptr0),y
    and #MF_VISIBLE
    beq !t14_pass+
    lda #$00
    sta tc_results+14
    jmp !t15+
!t14_pass:
    lda #$01
    sta tc_results+14

    // ==========================================
    // Test 16: Unrevealed lit-room metadata alone does not grant MF_VISIBLE.
    // ==========================================
!t15:
    jsr setup_visibility_axis_test
    lda #0
    sta zp_light_radius
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #10
    lda #TILE_FLOOR | FLAG_LIT | FLAG_VISITED
    sta (zp_ptr0),y
    ldy #11
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    ldy #12
    sta (zp_ptr0),y
    ldy #13
    sta (zp_ptr0),y
    ldy #14
    lda #TILE_FLOOR | FLAG_LIT | FLAG_OCCUPIED
    sta (zp_ptr0),y
    jsr monster_update_visibility_all
    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda (zp_ptr0),y
    and #MF_VISIBLE
    beq !t15_pass+
    lda #$00
    sta tc_results+15
    jmp !t16+
!t15_pass:
    lda #$01
    sta tc_results+15

    // ==========================================
    // Test 17: Revealed lit-room terrain grants normal MF_VISIBLE through LOS.
    // ==========================================
!t16:
    jsr setup_visibility_axis_test
    lda #0
    sta zp_light_radius
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #10
    lda #TILE_FLOOR | FLAG_LIT | FLAG_VISITED
    sta (zp_ptr0),y
    ldy #11
    sta (zp_ptr0),y
    ldy #12
    sta (zp_ptr0),y
    ldy #13
    sta (zp_ptr0),y
    ldy #14
    lda #TILE_FLOOR | FLAG_LIT | FLAG_VISITED | FLAG_OCCUPIED
    sta (zp_ptr0),y
    jsr monster_update_visibility_all
    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda (zp_ptr0),y
    and #MF_VISIBLE
    bne !t16_pass+
    lda #$00
    sta tc_results+16
    jmp !t17+
!t16_pass:
    lda #$01
    sta tc_results+16

    // ==========================================
    // Test 18: Detect Monsters preserves real MF_VISIBLE while adding MF_DETECTED.
    // ==========================================
!t17:
    jsr setup_visibility_axis_test
    lda #0
    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    sta (zp_ptr0),y
    lda #1
    sta eff_detect_timer
    jsr monster_update_visibility_all
    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda (zp_ptr0),y
    and #(MF_VISIBLE | MF_DETECTED)
    cmp #(MF_VISIBLE | MF_DETECTED)
    beq !t17_pass+
    lda #$00
    sta tc_results+17
    jmp !tests_done+
!t17_pass:
    lda #$01
    sta tc_results+17

    // Test 19: maximum creature sleep saturates instead of wrapping.
    ldx #2
!t18_save_rr:
    lda rng_range,x
    sta t18_rr_orig,x
    dex
    bpl !t18_save_rr-
    lda #$4c
    sta rng_range
    lda #<test_rng_max_sleep
    sta rng_range + 1
    lda #>test_rng_max_sleep
    sta rng_range + 2
    lda #250
    jsr monster_initial_sleep
    pha
    ldx #2
!t18_rest_rr:
    lda t18_rr_orig,x
    sta rng_range,x
    dex
    bpl !t18_rest_rr-
    pla
    cmp #$ff
    bne !t18_fail+
    lda #$01
    sta tc_results+18
    jmp !t19+
!t18_fail:
    lda #$00
    sta tc_results+18

    // ==========================================
    // Test 20: an adjacent monster diagonally across a wall corner is
    // visible. VMS Moria los and Umoria los() treat any square within one
    // step as in line of sight; light radius 1 covers it.
    // ==========================================
!t19:
    lda #9                      // Monster at (9,9): walls at (9,10) and (10,9)
    ldy #9
    jsr setup_corner_visibility
    jsr monster_update_visibility_all
    jsr corner_monster_visible
    beq !t19_fail+
    lda #$01
    sta tc_results+19
    jmp !t20+
!t19_fail:
    lda #$00
    sta tc_results+19

    // ==========================================
    // Test 21: blindness still hides that adjacent monster.
    // ==========================================
!t20:
    lda #9
    ldy #9
    jsr setup_corner_visibility
    lda #10
    sta zp_eff_blind
    jsr monster_update_visibility_all
    lda #0
    sta zp_eff_blind
    jsr corner_monster_visible
    bne !t20_fail+
    lda #$01
    sta tc_results+20
    jmp !t21+
!t20_fail:
    lda #$00
    sta tc_results+20

    // ==========================================
    // Test 22: two squares away behind the wall stays hidden (LOS still
    // blocks beyond adjacency; light radius 4 for this case).
    // ==========================================
!t21:
    lda #8                      // Monster at (8,10), wall at (9,10)
    ldy #10
    jsr setup_corner_visibility
    lda #4
    sta zp_light_radius
    jsr monster_update_visibility_all
    jsr corner_monster_visible
    bne !t21_fail+
    lda #$01
    sta tc_results+21
    jmp !t22+
!t21_fail:
    lda #$00
    sta tc_results+21

    // ==========================================
    // Test 23: a monster coming into sight ends search mode (VMS creature.inc
    // update_mon search_off; Umoria updateMon playerDisturb(1, 0)).
    // ==========================================
!t22:
    lda #9
    ldy #9
    jsr setup_corner_visibility
    jsr player_search_mode_on
    jsr monster_update_visibility_all
    jsr corner_monster_visible
    beq !t22_fail+
    lda player_data + PL_FLAGS
    and #PLF_SEARCHING
    bne !t22_fail+
    lda #$01
    sta tc_results+22
    jmp !t23+
!t22_fail:
    lda #$00
    sta tc_results+22

    // ==========================================
    // Test 24: search mode stays on for a monster already in sight, and for
    // one that stays hidden behind the wall.
    // ==========================================
!t23:
    jsr player_search_mode_on
    jsr monster_update_visibility_all   // the (9,9) monster stays visible
    lda player_data + PL_FLAGS
    and #PLF_SEARCHING
    beq !t23_fail+
    lda #8
    ldy #10
    jsr setup_corner_visibility
    lda #4
    sta zp_light_radius
    jsr player_search_mode_on
    jsr monster_update_visibility_all   // hidden behind the wall
    lda player_data + PL_FLAGS
    and #PLF_SEARCHING
    beq !t23_fail+
    lda #$01
    sta tc_results+23
    jmp !t24+
!t23_fail:
    lda #$00
    sta tc_results+23

    // ==========================================
    // Test 25 (MON-048): monster_distance_to_player VMS/Umoria metric
    // max(dx,dy) + floor(min(dx,dy)/2), saturated to $FF, preserving Y.
    // Covers horizontal, vertical, diagonal <= 15, diagonal > 15, and $FF saturation.
    // ==========================================
!t24:
    ldx #0
!t24_loop:
    lda t24_cases,x
    cmp #$ff
    bne !t24_run+
    lda t24_cases + 1,x
    cmp #$ff
    beq !t24_pass+
!t24_run:
    lda t24_cases,x
    sta zp_player_x
    lda t24_cases + 1,x
    sta zp_player_y
    lda t24_cases + 2,x
    sta zp_mon_x
    lda t24_cases + 3,x
    sta zp_mon_y
    stx t24_idx
    ldy #$5a
    jsr monster_distance_to_player
    cpy #$5a
    bne !t24_fail+
    ldx t24_idx
    cmp t24_cases + 4,x
    bne !t24_fail+
    txa
    clc
    adc #5
    tax
    bne !t24_loop-
!t24_pass:
    lda #$01
    sta tc_results+24
    jmp !t25+
!t24_fail:
    lda #$00
    sta tc_results+24

    // ==========================================
    // Test 26 (MON-048): monster_in_awareness uses VMS distance across cr_aaf=15.
    // Diagonal (10,10)->15 is inside (carry set); (11,10)->16 is outside (carry clear).
    // ==========================================
!t25:
    lda #0
    sta zp_mon_type
    sta zp_mon_flags
    lda cr_aaf + 0
    pha
    lda #15
    sta cr_aaf + 0
    lda #50
    sta zp_player_x
    sta zp_player_y
    lda #60
    sta zp_mon_x
    sta zp_mon_y
    jsr monster_in_awareness
    bcc !t25_fail+
    lda zp_mon_scratch0
    cmp #15
    bne !t25_fail+
    lda #61
    sta zp_mon_x
    jsr monster_in_awareness
    bcs !t25_fail+
    lda zp_mon_scratch0
    cmp #16
    bne !t25_fail+
    pla
    sta cr_aaf + 0
    lda #$01
    sta tc_results+25
    jmp !t26+
!t25_fail:
    pla
    sta cr_aaf + 0
    lda #$00
    sta tc_results+25

    // ==========================================
    // Test 27 (MON-048): monster_can_cast uses VMS distance (MAX_CAST_RANGE=8).
    // (dx=5,dy=6)->8 casts (carry set); (dx=6,dy=6)->9 does not (carry clear).
    // ==========================================
!t26:
    lda #20
    sta zp_mon_type
    lda cr_spell_chance + 20
    pha
    lda cr_spell_flags + 20
    pha
    lda #1
    sta cr_spell_chance + 20
    sta cr_spell_flags + 20
    jsr fill_map_rock
    ldx #18
!t26_r2:
    stx t24_idx
    jsr map_row_ptr0_x
    ldy #18
    lda #TILE_FLOOR | FLAG_LIT
!t26_c2:
    sta (zp_ptr0),y
    iny
    cpy #28
    bne !t26_c2-
    ldx t24_idx
    inx
    cpx #28
    bne !t26_r2-
    lda #20
    sta zp_player_x
    sta zp_player_y
    lda #25
    sta zp_mon_x
    lda #26
    sta zp_mon_y
    jsr monster_can_cast
    bcs !t26_ok1+
    jsr monster_distance_to_player
    ora #$80
    bne !t26_fail_code+
!t26_ok1:
    lda #26
    sta zp_mon_x
    jsr monster_can_cast
    bcc !t26_ok2+
    lda #$e2
    bne !t26_fail_code+
!t26_ok2:
    pla
    sta cr_spell_flags + 20
    pla
    sta cr_spell_chance + 20
    lda #$01
    sta tc_results+26
    jmp !t27+
!t26_fail_code:
    sta tc_results+26
    pla
    sta cr_spell_flags + 20
    pla
    sta cr_spell_chance + 20

    // ==========================================
    // Test 28: tunnel_spawn_gold 16-bit range (dlvl=50 base=155, dlvl=85 base=260)
    // and 16-bit odd quantity without 8-bit asl/adc wrap.
    // ==========================================
!t27:
    ldx #2
!t27_save_rrw:
    lda rng_range_word,x
    sta t27_rrw_orig,x
    dex
    bpl !t27_save_rrw-
    :PatchJump(rng_range_word, t27_mock_rrw)
    jsr fill_map_rock
    jsr item_init_floor
    lda #10
    sta df_target_x
    sta df_target_y
    lda #50
    sta zp_player_dlvl
    lda #<200
    sta t27_ret_lo
    lda #>200
    sta t27_ret_hi
    jsr tunnel_spawn_gold
    lda t27_seen_lo
    cmp #155
    beq !t27_c1+
    lda #$f1
    bne !t27_fail_code+
!t27_c1:
    lda t27_seen_hi
    beq !t27_c2+
    lda #$f2
    bne !t27_fail_code+
!t27_c2:
    lda fi_qty + 0
    cmp #<401
    beq !t27_c3+
    lda #$f3
    bne !t27_fail_code+
!t27_c3:
    lda fi_p1 + 0
    cmp #>401
    beq !t27_c4+
    // Non-zero high byte mismatch; encode non-zero failure in tc_results
    ora #$80
    bne !t27_fail_code+
!t27_c4:

    jsr item_init_floor
    lda #85
    sta zp_player_dlvl
    lda #<259
    sta t27_ret_lo
    lda #>259
    sta t27_ret_hi
    jsr tunnel_spawn_gold
    lda t27_seen_lo
    cmp #<260
    beq !t27_c5+
    lda #$f5
    bne !t27_fail_code+
!t27_c5:
    lda t27_seen_hi
    cmp #>260
    beq !t27_c6+
    lda #$f6
    bne !t27_fail_code+
!t27_c6:
    lda fi_qty + 0
    cmp #<519
    beq !t27_c7+
    lda #$f7
    bne !t27_fail_code+
!t27_c7:
    lda fi_p1 + 0
    cmp #>519
    beq !t27_c8+
    lda #$f8
    bne !t27_fail_code+
!t27_c8:
    ldx #2
!t27_rest_ok:
    lda t27_rrw_orig,x
    sta rng_range_word,x
    dex
    bpl !t27_rest_ok-
    lda #$01
    sta tc_results+27
    jmp !t28+
!t27_fail_code:
    sta tc_results+27
    ldx #2
!t27_rest_fail:
    lda t27_rrw_orig,x
    sta rng_range_word,x
    dex
    bpl !t27_rest_fail-

    // ==========================================
    // Test 29: spawn_nest_gold 16-bit range at dlvl=50 (N=500=$01F4, qty=499+5=504)
    // ==========================================
!t28:
    ldx #2
!t28_save_rrw:
    lda rng_range_word,x
    sta t27_rrw_orig,x
    dex
    bpl !t28_save_rrw-
    :PatchJump(rng_range_word, t27_mock_rrw)
    jsr fill_map_rock
    jsr item_init_floor
    lda #2
    sta room_count
    lda #RT_NORMAL
    sta room_type + 0
    lda #RT_NEST
    sta room_type + 1
    lda #10
    sta room_x + 1
    sta room_y + 1
    lda #5
    sta room_w + 1
    sta room_h + 1
    // Carve room 1 floor so floor_item_add succeeds cleanly
    ldx #10
!t28_r:
    stx t24_idx
    jsr map_row_ptr0_x
    ldy #10
    lda #TILE_FLOOR | FLAG_LIT
!t28_c:
    sta (zp_ptr0),y
    iny
    cpy #15
    bne !t28_c-
    ldx t24_idx
    inx
    cpx #15
    bne !t28_r-
    lda #50
    sta zp_player_dlvl
    lda #<499
    sta t27_ret_lo
    lda #>499
    sta t27_ret_hi
    jsr spawn_nest_gold
    lda t27_seen_lo
    cmp #<500
    bne !t28_fail+
    lda t27_seen_hi
    cmp #>500
    bne !t28_fail+
    lda zp_item_count
    cmp #2
    bcc !t28_fail+
    lda fi_qty + 0
    cmp #<504
    bne !t28_fail+
    lda fi_p1 + 0
    cmp #>504
    bne !t28_fail+
    ldx #2
!t28_rest_ok:
    lda t27_rrw_orig,x
    sta rng_range_word,x
    dex
    bpl !t28_rest_ok-
    lda #$01
    sta tc_results+28
    jmp !tests_done+
!t28_fail:
    ldx #2
!t28_rest_fail:
    lda t27_rrw_orig,x
    sta rng_range_word,x
    dex
    bpl !t28_rest_fail-
    lda #$00
    sta tc_results+28

!tests_done:
    jmp test_exit_trampoline

t24_idx: .byte 0
// (px, py, mx, my, expected)
t24_cases:
    .byte 100, 100, 100, 100, 0     // zero
    .byte 100, 100, 115, 100, 15    // horizontal +15
    .byte 100, 100,  85, 100, 15    // horizontal -15
    .byte 100, 100, 120, 100, 20    // horizontal +20
    .byte 100, 100, 100, 115, 15    // vertical +15
    .byte 100, 100, 100,  85, 15    // vertical -15
    .byte 100, 100, 100, 120, 20    // vertical +20
    .byte 100, 100, 110, 110, 15    // diagonal <=15 (10,10)
    .byte 100, 100,  90,  90, 15    // diagonal <=15 (-10,-10)
    .byte 100, 100, 111, 108, 15    // diagonal <=15 (11,8)
    .byte 100, 100, 108, 111, 15    // diagonal <=15 (8,11)
    .byte 100, 100, 111, 110, 16    // diagonal >15 (11,10)
    .byte 100, 100, 110, 111, 16    // diagonal >15 (10,11)
    .byte 100, 100, 111, 111, 16    // diagonal >15 (11,11)
    .byte 100, 100, 114, 114, 21    // diagonal >15 (14,14)
    .byte   0,   0, 170, 170, 255   // exact $FF
    .byte   0,   0, 171, 170, 255   // $FF carry saturation (dx>dy)
    .byte   0,   0, 170, 171, 255   // $FF carry saturation (dy>dx)
    .byte   0,   0, 255, 255, 255   // $FF max saturation
    .byte $ff, $ff

t27_mock_rrw:
    lda zp_temp0
    sta t27_seen_lo
    lda zp_temp1
    sta t27_seen_hi
    lda t27_ret_lo
    sta zp_temp2
    lda t27_ret_hi
    sta zp_temp3
    rts
t27_rrw_orig: .fill 3, 0
t18_rr_orig:  .fill 3, 0
t27_seen_lo:  .byte 0
t27_seen_hi:  .byte 0
t27_ret_lo:   .byte 0
t27_ret_hi:   .byte 0

test_rng_max_sleep:
    lda #249
    rts

// setup_corner_visibility — player at (10,10), light radius 1, unlit visited
// floor on (8..11, 8..11) with walls at (9,10) and (10,9), and one monster
// (type 1, not yet visible) at (A, Y).
setup_corner_visibility:
    pha
    tya
    pha
    jsr monster_init_table
    lda #0
    sta eff_detect_timer
    sta muv_clear_detected
    sta zp_eff_blind
    sta cr_mflags + 1           // No infravision shortcut
    lda #1
    sta zp_player_dlvl
    sta zp_light_radius
    lda #10
    sta zp_player_x
    sta zp_player_y
    ldx #8
!scv_row:
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #8
!scv_col:
    lda #TILE_FLOOR | FLAG_VISITED
    sta (zp_ptr0),y
    iny
    cpy #12
    bne !scv_col-
    inx
    cpx #12
    bne !scv_row-
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #9
    lda #TILE_WALL_V | FLAG_VISITED
    sta (zp_ptr0),y
    ldx #9
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #10
    lda #TILE_WALL_H | FLAG_VISITED
    sta (zp_ptr0),y
    ldx #0
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda #1
    sta (zp_ptr0),y
    ldy #MX_FLAGS
    lda #MF_AWAKE
    sta (zp_ptr0),y
    pla
    ldy #MX_Y
    sta (zp_ptr0),y
    pla
    ldy #MX_X
    sta (zp_ptr0),y
    rts

// corner_monster_visible — A = MF_VISIBLE bit of slot 0 (Z set if hidden).
corner_monster_visible:
    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda (zp_ptr0),y
    and #MF_VISIBLE
    rts

setup_visibility_axis_test:
    jsr monster_init_table
    lda #0
    sta eff_detect_timer
    sta muv_clear_detected
    sta zp_eff_blind
    sta cr_mflags + 1
    lda #1
    sta zp_player_dlvl
    lda #10
    sta zp_player_x
    sta zp_player_y
    lda #4
    sta zp_light_radius

    ldx #0
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda #1
    sta (zp_ptr0),y
    ldy #MX_X
    lda #14
    sta (zp_ptr0),y
    ldy #MX_Y
    lda #10
    sta (zp_ptr0),y
    ldy #MX_FLAGS
    lda #MF_VISIBLE
    sta (zp_ptr0),y

    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #10
    lda #TILE_FLOOR
    sta (zp_ptr0),y
    ldy #11
    sta (zp_ptr0),y
    ldy #12
    sta (zp_ptr0),y
    ldy #13
    sta (zp_ptr0),y
    ldy #14
    lda #((TILE_FLOOR << 4) | FLAG_OCCUPIED)
    sta (zp_ptr0),y
    rts

tm_body_end:
.assert "Monster test body stays below MAP_BASE", tm_body_end <= MAP_BASE, true
