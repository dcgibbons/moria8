// test_dungeon.s — Runtime tests for dungeon_gen.s
//
// Tests: fill_map_rock, draw_dungeon_room, check_room_overlap,
//        corridor carving, shuffle_rooms, verify_connectivity,
//        and full dungeon_generate integration.
//
// Results at $0400: $01 = pass, $00 = fail per test

#define DUNGEON_TEST_OVERLAP_HELPERS
// Match the shipping C64 owner so generation tests exercise place_secrets
// from dungeon_gen.s rather than the resident duplicate in dungeon_features.s.
#define PLACE_SECRETS_EXTERNAL

.pc = $0801 "BASIC Stub"
:BasicUpstart2(test_bootstrap)

// Exit trampoline at $080E (right after BASIC stub).
// MUST be in "Test Code" segment so run_tests.sh sets breakpoint here (below $A000).
// This avoids BASIC ROM breakpoint conflict when main code extends above $A000.
.pc = $080E "Test Code"
test_bootstrap:
    :BankOutBasic()
    jmp test_start
test_exit_trampoline:
    ldx #72                     // tc_results' 73 bytes
!tc_copy:
    lda tc_results,x
    sta $0400,x
    dex
    bpl !tc_copy-
    brk

.pc = $0828 "Main"

.encoding "screencode_mixed"
.const T38_TRAP_X = 10        // test 38's rockfall trap, at (10, 10)
.const T38_TRAP_Y = T38_TRAP_X

.segmentdef TestUnusedEgoArmour [start=$E100, min=$E100, max=$FFF9]
.segmentdef TestNameStreams [start=$E300, min=$E300, max=$FFF9]
.segmentdef TestCreateOverlay [start=$D000, min=$D000, max=$DFFF]
#define PLAYER_CHARGEN_EXTERNAL
#define ITEM_SPAWN_EXTERNAL
#define PICK_ITEM_TYPE_EXTERNAL
#import "../../../../core/6502/zeropage.s"
#import "../memory.s"
#define REU_DETECT_EXTERNAL      // not exercised here; frees room below MAP_BASE
#import "../../common/reu.s"
#import "../screen.s"
#import "../../../../core/6502/color.s"
#import "../config.s"
// Product layout: scratch buffers in free page-2 RAM, keeping the test body
// below MAP_BASE now that the acid attack's helpers are in item.s.
#define PLATFORM_SCRATCH_BUFS_IN_PAGE2
#import "../input.s"
#import "../../../../core/6502/rng.s"
#import "../../../../core/6502/math.s"
#import "../../../../core/6502/tables.s"
#import "../../../../core/6502/item_defs.s"
// The resistance armour roll, its suffixes and the equipment flags are not
// exercised here (no item spawns, no equipping): out of the way above the
// I/O hole (2026-11-11, which took the body past MAP_BASE).
// No item is named here either: the item-name streams go above it
// (2026-11-11, when the four VMS wands took the body 36 bytes past MAP_BASE).
#define C64_TEST_NAME_STREAMS_A000
#define PFLAGS_SEGMENT_CUSTOM
.macro PflagsSegment() {
    .segment Default
}
.macro PflagsRestoreSegment() {
    .segment Default
}
// player_calc_stats ends in the flags routine, parked above: a stray call
// stops here at a BRK (no results written) instead of running junk at $E1xx.
#define PLAYER_RECALC_PFLAGS_EXTERNAL
#import "../../../../core/6502/player.s"
hal_player_recalc_pflags:
    brk
#import "../../../../core/6502/ui_messages.s"
.segment TestCreateOverlay
player_create:
    brk
.segment Default
#import "../../../../core/6502/sound.s"
#import "../../../../core/6502/dungeon_data.s"
#import "../../../../core/6502/store_door_lookup.s"
#import "../../../../core/6502/huffman.s"
#import "../../../../core/6502/dungeon_features.s"
#import "chest_summons_stubs.s"
#define DUNGEON_TEST_TUNNEL_HOOK
#import "../../../../core/6502/dungeon_gen.s"
#undef DUNGEON_TEST_TUNNEL_HOOK
#import "../../../../core/6502/monster.s"
#import "../../../../core/6502/tier_manager.s"
#import "../../common/overlay.s"
.segment TestCreateOverlay
#import "../../../../core/6502/monster_ai.s"
.segment Default
// Recall stubs — minimal footprint to keep test below MAP_BASE ($C000).
// Full recall.s adds 267 bytes; stubs save ~260 bytes.
// Safe: dungeon tests never exercise recall code paths.
.const RECALL_DATA_SIZE = MAX_CREATURES * 4
recall_data_start:
recall_kills:   .byte 0
recall_deaths:  .byte 0
recall_attacks: .byte 0
recall_spells:  .byte 0
recall_data_end:
recall_spell_bit: .byte 1, 2, 4, 8, 16, 32, 64, 128
recall_clear: rts
// Spell/monster-magic stubs — saves ~1.4 KB; dungeon tests never cast spells,
// run monster AI turns, create characters, or draw the character screen.
// monster_can_cast carry-clear keeps monster_ai on its non-casting path.
monster_can_cast:
    clc
    rts
monster_pick_spell:
    rts
eff_detect_timer: .byte 0
class_spell_min_level: .byte 0, 1, 1, 5, 3, 1
class_spell_total:     .byte 0, 31, 31, 12, 30, 31
spell_mask_count_ptr:
    lda #0
    rts
// eff_kill_monster stub — dungeon tests never kill a monster (visible monsters
// block movement; the unseen-collision case uses fear, which forbids attacks).
eff_kill_monster:
    rts
mon_atk_acid_armour:
    clc
    rts
mm_divisor:
    .byte 0
mm_element_divisor_entry:
    sta mm_divisor
    rts
#define HAL_PLATFORM_ITEM_CAT_CUSTOM
#import "../../../../core/6502/item.s"
#import "item_cat_resident_helper.s"
.segment TestUnusedEgoArmour
#import "../../../../core/6502/player_chargen_cold.s"
#import "../../../../core/6502/item_spawn_cold.s"
#import "../../../../core/6502/pick_item_type_cold.s"
.segment Default
.segment TestCreateOverlay
.segment Default
#import "../../../../core/6502/special_rooms.s"
.segment TestCreateOverlay
.segment Default
#define EGO_ARMOUR_SEGMENT_CUSTOM
.macro EgoArmourSegment() {
    .segment Default
}
.macro EgoArmourRestoreSegment() {
    .segment Default
}
#define EGO_ARMOUR_DATA_SEGMENT_CUSTOM
.macro EgoArmourDataSegment() {
    .segment Default
}
.macro EgoArmourDataRestoreSegment() {
    .segment Default
}
#import "../../../../core/6502/ego_items.s"
#import "../../../../core/6502/special_rooms_stubs.s"
.segment TestCreateOverlay
#import "../dungeon_render.s"
.segment Default
#import "../../../../core/6502/dungeon_los.s"
#import "../../../../core/6502/player_move.s"
#import "../../../../core/6502/player_run.s"
#import "../../../../core/6502/combat.s"
// Exercise the production tunnel transition; deterministic digging ability
// defaults to $ff for door-state tests and can be set to STR>>2 for rubble.
td_dig_ability: .byte $ff
tramp_dig_ability:
    lda td_dig_ability
    sta tun_dig_ability
    rts
#import "../../../../core/6502/tunnel.s"
.segment TestCreateOverlay
#import "../../../../core/6502/scene_mat_tile.s"
.segment Default
eff_fear_timer: .byte 0
monster_attack_player:
player_update_hunger_state:
    sec
    rts
mon_atk_apply_damage:
    lda zp_player_hp_lo
    sec
    sbc zp_combat_dmg
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    lda zp_player_hp_hi
    sbc #0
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
piw_prompt_filtered_inv:
show_inv_and_select:
magic_recalc_mana:
magic_check_new_spells:
ui_inv_display:
ui_inv_select_display:
ui_equip_display:
ui_equipment_display:
    rts
// ui_help stubs — saves ~900 bytes; these are never called during dungeon tests.
// Full ui_help.s + ui_help_data.s adds ~900 bytes of help screen strings/code.
ui_clear_full_screen_safe:
ui_help_clear_all:
put_stat_val:
status_draw:
status_mark_dirty:
    rts

ui_help_show_paged:
ui_help_display:
help_draw_line:
help_draw_hborder:
    rts
#import "../../../../core/6502/ui_trampoline_stubs.s"

audit_coord_passable:
    ldx audit_check_y
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy audit_check_x
    :MapRead_ptr0_y()
    jmp vc_tile_is_passable

audit_final_door_chokepoints:
    lda #~FLAG_OCCUPIED & $ff
    jsr map_bulk_and_all
    lda #1
    sta bfs_cur_y
!afd_row:
    ldx bfs_cur_y
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    lda #1
    sta bfs_cur_x
!afd_col:
    ldy bfs_cur_x
    :MapRead_ptr0_y()
    and #TILE_TYPE_MASK
    cmp #TILE_DOOR_OPEN
    beq !afd_check+
    cmp #TILE_DOOR_CLOSED
    beq !afd_check+
    cmp #TILE_SECRET
    bne !afd_next+
!afd_check:
    jsr audit_one_door_chokepoint
    bcs !afd_fail+
!afd_next:
    inc bfs_cur_x
    lda bfs_cur_x
    cmp #MAP_COLS - 1
    bne !afd_col-
    inc bfs_cur_y
    lda bfs_cur_y
    cmp #MAP_ROWS - 1
    bne !afd_row-
    jsr vc_cleanup
    clc
    rts
!afd_fail:
    jsr vc_cleanup
    sec
    rts

audit_one_door_chokepoint:
    lda bfs_cur_x
    sta audit_door_x
    sta dg_cx1
    lda bfs_cur_y
    sta audit_door_y
    sta dg_cy1
    // A valid door has exactly one straight passable axis and wall jambs on
    // the perpendicular axis. One-sided and T-shaped doors are bypassable.
    lda audit_door_x
    sec
    sbc #1
    sta audit_check_x
    lda audit_door_y
    sta audit_check_y
        jsr audit_coord_passable
        bcc !aod_try_vertical+
        lda audit_door_x
        clc
        adc #1
    sta audit_check_x
    lda audit_door_y
    sta audit_check_y
        jsr audit_coord_passable
        bcc !aod_try_vertical+
    lda audit_door_x
    sta dg_room_x
    lda audit_door_y
    sta dg_room_y
    jsr jdg_opposing_vertical
    bcs !aod_pass+
    jmp !aod_fail+

    !aod_try_vertical:
    lda audit_door_x
    sta audit_check_x
    lda audit_door_y
    sec
    sbc #1
    sta audit_check_y
    jsr audit_coord_passable
    bcc !aod_fail+
    lda audit_door_x
    sta audit_check_x
    lda audit_door_y
    clc
    adc #1
    sta audit_check_y
        jsr audit_coord_passable
        bcc !aod_fail+
        lda audit_door_x
        sta dg_room_x
        lda audit_door_y
        sta dg_room_y
        jsr jdg_opposing_horizontal
        bcc !aod_fail+
!aod_pass:
	        ldx audit_door_y
	        lda map_row_lo,x
	        sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    lda audit_door_x
    sta bfs_cur_x
    lda audit_door_y
    sta bfs_cur_y
    clc
    rts
!aod_fail:
    lda audit_door_x
    sta bfs_cur_x
    lda audit_door_y
    sta bfs_cur_y
    sec
    rts

// Strings referenced by imported modules but defined in main.s
press_key_str:
    .text "PRESS ANY KEY" ; .byte 0

// Test scratch variables
t9_sum_before: .byte 0
t9_sig_before: .byte 0
t14_magma:     .byte 0
t14_quartz:    .byte 0
t13_room:      .byte 0
t13_in_room:   .byte 0
t13_x:         .byte 0
t13_y:         .byte 0
t13_x_end:     .byte 0
t13_y_end:     .byte 0
t68_trials:    .byte 0
t16_counter:   .byte 0
t19_found:     .byte 0
t19_save_row:  .byte 0
t19_tile:      .byte 0
t24_carry_result: .byte 0               // Carry result for test 24 (survives subroutine calls)
t29_retry:     .byte 0                   // Retry counter for test 29
t32_pre_count: .byte 0                   // Pre-spawn monster count for test 32
t32_post_count:.byte 0                   // Post-spawn monster count for test 32
t32_check_type:.byte 0                   // Saved creature type for test 32
audit_door_x:  .byte 0
audit_door_y:  .byte 0
audit_check_x: .byte 0
audit_check_y: .byte 0
audit_pair_count: .byte 0
tc_results: .fill 73, $ff              // Test results buffer (copied to $0400 before brk)
t38_rockfall_name: .text "falling rock." ; .byte 0
t67_trials: .byte 0
run_cycle_expected:
    .byte 7,3,5,0,4,2,6,1,7,3,5,0
run_home_expected:
    .byte 3,7,5,9,4,2,6,8

test_set_materialize_row_bounds:
    lda dg_cy1
    sec
    sbc #1
    sta dg_scan_row_start
    lda dg_cy1
    clc
    adc #1
    sta dg_scan_row_end
    rts

// Dropped ui_* imports to stay under the map-overlap boundary.
ui_char_display:
    rts
count_spells_known:
    rts

test_start:
    // Initialize result area to $ff (untested)
    ldx #72
    lda #$ff
!clr:
    sta tc_results,x
    dex
    bpl !clr-

    // Seed RNG deterministically for reproducible tests
    lda #$42
    sta zp_rng_0
    lda #$13
    sta zp_rng_1
    lda #$7a
    sta zp_rng_2
    lda #$f1
    sta zp_rng_3

    // Set player dungeon level to 1 (needed by place_traps)
    lda #1
    sta zp_player_dlvl

    // ==========================================
    // Test 1: fill_map_rock fills with $10
    // Spot-check several map locations
    // ==========================================
    jsr fill_map_rock

    // Check (0,0)
    lda MAP_BASE
    cmp #TILE_WALL_H
    bne !t1_fail+
    // Check (40,24) = MAP_BASE + 24*80 + 40 = $C000 + 1960 = $C7A8
    lda MAP_BASE + 1960
    cmp #TILE_WALL_H
    bne !t1_fail+
    // Check last byte: (79,47) = MAP_BASE + 47*80 + 79 = $C000 + 3839 = $CEDF
    lda MAP_BASE + 3839
    cmp #TILE_WALL_H
    bne !t1_fail+
    lda #$01
    sta tc_results
    jmp !t1_done+
!t1_fail:
    lda #$00
    sta tc_results
!t1_done:

    // ==========================================
    // Test 2: draw_dungeon_room produces correct tiles
    // Place room at x=10, y=10, w=5, h=3
    // ==========================================
    jsr fill_map_rock           // Reset map

    lda #10
    sta dg_room_x
    lda #10
    sta dg_room_y
    lda #5
    sta dg_room_w
    lda #3
    sta dg_room_h

    jsr draw_dungeon_room

    // Check top-left corner at (9,9) — should be TILE_CORNER_TL | DUNGEON_FLAGS
    ldx #9
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #9
    lda (zp_ptr0),y
    cmp #TILE_CORNER_TL | DUNGEON_FLAGS
    bne !t2_fail+

    // Check floor at (10,10) — should be TILE_FLOOR | DUNGEON_FLAGS
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #10
    lda (zp_ptr0),y
    cmp #TILE_FLOOR | DUNGEON_FLAGS
    bne !t2_fail+

    // Check right vertical wall at (15,10) — TILE_WALL_V | DUNGEON_FLAGS
    // wall right = room_x + room_w = 10 + 5 = 15
    ldy #15
    lda (zp_ptr0),y
    cmp #TILE_WALL_V | DUNGEON_FLAGS
    bne !t2_fail+

    lda #$01
    sta tc_results+1
    jmp !t2_done+
!t2_fail:
    lda #$00
    sta tc_results+1
!t2_done:

    // ==========================================
    // Test 3: check_room_overlap returns clear for non-overlapping
    // Room 0 at (10,10,5,3), check candidate at (30,30,5,3)
    // ==========================================
    lda #1
    sta dg_idx                  // 1 room placed
    lda #10
    sta room_x
    sta room_y
    lda #5
    sta room_w
    lda #3
    sta room_h

    lda #30
    sta dg_room_x
    sta dg_room_y
    lda #5
    sta dg_room_w
    lda #3
    sta dg_room_h

    jsr check_room_overlap
    bcs !t3_fail+               // Carry set = overlap (bad)

    lda #$01
    sta tc_results+2
    jmp !t3_done+
!t3_fail:
    lda #$00
    sta tc_results+2
!t3_done:

    // ==========================================
    // Test 4: check_room_overlap returns set for overlapping
    // Room 0 at (10,10,5,3), check candidate at (12,11,5,3) — overlaps
    // ==========================================
    lda #12
    sta dg_room_x
    lda #11
    sta dg_room_y
    lda #5
    sta dg_room_w
    lda #3
    sta dg_room_h

    jsr check_room_overlap
    bcc !t4_fail+               // Carry clear = no overlap (bad)

    lda #$01
    sta tc_results+3
    jmp !t4_done+
!t4_fail:
    lda #$00
    sta tc_results+3
!t4_done:

    // ==========================================
    // Test 5: carve_h_corridor creates floor tiles
    // Carve horizontal corridor from x=10 to x=20 at y=5
    // ==========================================
    jsr fill_map_rock

    lda #10
    sta dg_cx1
    lda #20
    sta dg_cx2
    lda #5
    sta dg_cy1

    jsr carve_h_corridor

    // Check tile at (15, 5) — should be floor
    ldx #5
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #15
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    cmp #TILE_FLOOR
    bne !t5_fail+

    lda #$01
    sta tc_results+4
    jmp !t5_done+
!t5_fail:
    lda #$00
    sta tc_results+4
!t5_done:

    // ==========================================
    // Test 6: carve_v_corridor creates floor tiles
    // Carve vertical corridor from y=10 to y=20 at x=5
    // ==========================================
    jsr fill_map_rock

    lda #5
    sta dg_cx1
    lda #10
    sta dg_cy1
    lda #20
    sta dg_cy2

    jsr carve_v_corridor

    // Check tile at (5, 15) — should be floor
    ldx #15
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #5
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    cmp #TILE_FLOOR
    bne !t6_fail+

    lda #$01
    sta tc_results+5
    jmp !t6_done+
!t6_fail:
    lda #$00
    sta tc_results+5
!t6_done:

    // ==========================================
    // Test 7: Corridor through lit vertical wall produces door
    // Draw a room, then carve a horizontal corridor through its wall
    // ==========================================
    jsr fill_map_rock

    // Place room at x=20, y=10, w=5, h=3
    lda #20
    sta dg_room_x
    lda #10
    sta dg_room_y
    lda #5
    sta dg_room_w
    lda #3
    sta dg_room_h
    jsr draw_dungeon_room

    // Carve h corridor from x=15 to x=22 at y=11 (through left wall at x=19)
    lda #15
    sta dg_cx1
    lda #22
    sta dg_cx2
    lda #11
    sta dg_cy1
    jsr carve_h_corridor

    // Check tile at (19, 11) — left vertical wall → should be door type
    ldx #11
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #19
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    // Should be a supported door type; secret is a valid upstream-style door.
    cmp #TILE_DOOR_OPEN
    beq !t7_pass+
    cmp #TILE_DOOR_CLOSED
    beq !t7_pass+
    cmp #TILE_SECRET
    beq !t7_pass+
    jmp !t7_fail+
!t7_pass:
    lda #$01
    sta tc_results+6
    jmp !t7_done+
!t7_fail:
    lda #$00
    sta tc_results+6
!t7_done:

    // ==========================================
    // Test 8: Corridor through unlit wall tile produces floor
    // Unlit wall = rock fill (no FLAG_LIT set)
    // ==========================================
    jsr fill_map_rock

    // Carve corridor from x=10 to x=20 at y=5 (all rock)
    lda #10
    sta dg_cx1
    lda #20
    sta dg_cx2
    lda #5
    sta dg_cy1
    jsr carve_h_corridor

    // Every tile from x=10 to x=20 at y=5 should be floor (rock has no LIT)
    ldx #5
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #10
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    cmp #TILE_FLOOR
    bne !t8_fail+

    lda #$01
    sta tc_results+7
    jmp !t8_done+
!t8_fail:
    lda #$00
    sta tc_results+7
!t8_done:

    // ==========================================
    // Test 9: shuffle_rooms preserves room geometry and metadata alignment
    // Set up 4 rooms with known values, shuffle, verify both geometry and
    // parallel metadata survive together.
    // ==========================================
    lda #4
    sta room_count

    // Room 0: x=10,y=10,w=5,h=3
    lda #10
    sta room_x + 0
    sta room_y + 0
    lda #5
    sta room_w + 0
    lda #3
    sta room_h + 0
    lda #1
    sta room_lit + 0
    lda #2
    sta room_type + 0

    // Room 1: x=30,y=10,w=6,h=4
    lda #30
    sta room_x + 1
    lda #10
    sta room_y + 1
    lda #6
    sta room_w + 1
    lda #4
    sta room_h + 1
    lda #0
    sta room_lit + 1
    lda #3
    sta room_type + 1

    // Room 2: x=50,y=20,w=7,h=5
    lda #50
    sta room_x + 2
    lda #20
    sta room_y + 2
    lda #7
    sta room_w + 2
    lda #5
    sta room_h + 2
    lda #1
    sta room_lit + 2
    lda #1
    sta room_type + 2

    // Room 3: x=10,y=30,w=4,h=3
    lda #10
    sta room_x + 3
    lda #30
    sta room_y + 3
    lda #4
    sta room_w + 3
    lda #3
    sta room_h + 3
    lda #0
    sta room_lit + 3
    lda #0
    sta room_type + 3

    // Compute sum of all room_x values before shuffle
    lda room_x + 0
    clc
    adc room_x + 1
    clc
    adc room_x + 2
    clc
    adc room_x + 3
    sta t9_sum_before              // Sum should be 10+30+50+10 = 100

    // Compute an order-independent signature that still couples geometry and
    // metadata, so mis-shuffling room_lit/room_type changes the result.
    // signature += (x + y + w + h) * (1 + room_lit + 2*room_type)
    lda #0
    sta t9_sig_before
    ldx #0
!t9_sig_pre_loop:
    lda room_type,x
    asl                         // 2 * room_type
    clc
    adc room_lit,x
    clc
    adc #1
    sta zp_temp0                // weight

    lda room_x,x
    clc
    adc room_y,x
    clc
    adc room_w,x
    clc
    adc room_h,x
    sta zp_temp1                // key

    lda #0
    sta zp_temp2
!t9_sig_pre_mul:
    lda t9_sig_before
    clc
    adc zp_temp1
    sta t9_sig_before
    inc zp_temp2
    lda zp_temp2
    cmp zp_temp0
    bcc !t9_sig_pre_mul-

    inx
    cpx #4
    bcc !t9_sig_pre_loop-

    jsr shuffle_rooms

    // room_count should be unchanged
    lda room_count
    cmp #4
    beq !t9_count_ok+
    jmp !t9_fail+
!t9_count_ok:

    // Compute sum after shuffle — should still be 100
    lda room_x + 0
    clc
    adc room_x + 1
    clc
    adc room_x + 2
    clc
    adc room_x + 3
    cmp t9_sum_before
    beq !t9_sum_ok+
    jmp !t9_fail+
!t9_sum_ok:

    // Recompute the geometry+metadata signature after shuffle.
    lda #0
    sta zp_temp3
    ldx #0
!t9_sig_post_loop:
    lda room_type,x
    asl
    clc
    adc room_lit,x
    clc
    adc #1
    sta zp_temp0

    lda room_x,x
    clc
    adc room_y,x
    clc
    adc room_w,x
    clc
    adc room_h,x
    sta zp_temp1

    lda #0
    sta zp_temp2
!t9_sig_post_mul:
    lda zp_temp3
    clc
    adc zp_temp1
    sta zp_temp3
    inc zp_temp2
    lda zp_temp2
    cmp zp_temp0
    bcc !t9_sig_post_mul-

    inx
    cpx #4
    bcc !t9_sig_post_loop-

    lda zp_temp3
    cmp t9_sig_before
    beq !t9_signature_ok+
    jmp !t9_fail+
!t9_signature_ok:

    // Slot metadata must remain attached after shuffle, and connectors must
    // use the upstream slot center rather than the rectangle midpoint.
    ldx #0
!t9_find_slot3:
    lda room_type,x
    cmp #3
    beq !t9_slot3_found+
    inx
    cpx #4
    bcc !t9_find_slot3-
    jmp !t9_fail+
!t9_slot3_found:
    jsr conn_room_center_to_start
    lda dg_cx1
    cmp room_slot_center_x + 3
    bne !t9_fail+
    lda dg_cy1
    cmp room_slot_center_y + 3
    bne !t9_fail+

!t9_pass:
    lda #$01
    sta tc_results+8
    jmp !t9_done+
!t9_fail:
    lda #$00
    sta tc_results+8
!t9_done:
    // ==========================================
    // Test 10: verify_connectivity returns clear for connected layout
    // Set up 2 rooms connected by a corridor, place stairs
    // ==========================================
!t10_start:
    jsr fill_map_rock

    lda #2
    sta room_count

    // Room 0: x=10, y=10, w=5, h=3
    lda #10
    sta room_x + 0
    sta room_y + 0
    sta dg_room_x
    sta dg_room_y
    lda #5
    sta room_w + 0
    sta dg_room_w
    lda #3
    sta room_h + 0
    sta dg_room_h
    jsr draw_dungeon_room

    // Room 1: x=30, y=10, w=5, h=3
    lda #30
    sta room_x + 1
    sta dg_room_x
    lda #10
    sta room_y + 1
    sta dg_room_y
    lda #5
    sta room_w + 1
    sta dg_room_w
    lda #3
    sta room_h + 1
    sta dg_room_h
    jsr draw_dungeon_room

    // Connect with a horizontal corridor at y=11 from x=12 to x=32
    lda #12
    sta dg_cx1
    lda #32
    sta dg_cx2
    lda #11
    sta dg_cy1
    jsr carve_h_corridor

    // Place stairs_up in room 0
    lda #12
    sta stairs_up_x
    lda #11
    sta stairs_up_y

    jsr verify_connectivity
    bcs !t10_fail+

    lda #$01
    sta tc_results+9
    jmp !t10_done+
!t10_fail:
    lda #$00
    sta tc_results+9
!t10_done:

    // ==========================================
    // Test 11: verify_connectivity returns set for isolated room
    // Two rooms, no corridor between them
    // ==========================================
    jsr fill_map_rock

    lda #2
    sta room_count

    // Room 0 at (10,10,5,3)
    lda #10
    sta room_x + 0
    sta room_y + 0
    sta dg_room_x
    sta dg_room_y
    lda #5
    sta room_w + 0
    sta dg_room_w
    lda #3
    sta room_h + 0
    sta dg_room_h
    jsr draw_dungeon_room

    // Room 1 at (50,30,5,3) — completely isolated
    lda #50
    sta room_x + 1
    sta dg_room_x
    lda #30
    sta room_y + 1
    sta dg_room_y
    lda #5
    sta room_w + 1
    sta dg_room_w
    lda #3
    sta room_h + 1
    sta dg_room_h
    jsr draw_dungeon_room

    // Stairs up in room 0
    lda #12
    sta stairs_up_x
    lda #11
    sta stairs_up_y

    jsr verify_connectivity
    bcc !t11_fail+               // Should be carry SET (unreachable)

    lda #$01
    sta tc_results+10
    jmp !t11_done+
!t11_fail:
    lda #$00
    sta tc_results+10
!t11_done:

    // ==========================================
    // Test 12: Full dungeon_generate produces >= 2 rooms
    // ==========================================
    lda #1
    sta zp_player_dlvl
    lda #0
    sta level_entry_dir

    jsr dungeon_generate

    lda room_count
    cmp #2
    bcs !t12_pass+
    jmp !t12_fail+
!t12_pass:
    jsr verify_connectivity
    bcc !t12_connected+
    jmp !t12_fail+
!t12_connected:
    // Upstream independent extents permit every width 3..23 and height 3..8,
    // including even sizes. The fixed production seed must exercise at least
    // one even dimension so mirrored odd-only generation cannot regress.
    lda #0
    sta zp_temp0
    ldx #0
!t12_extent_loop:
    lda room_w,x
    cmp #3
    bcc !t12_fail+
    cmp #24
    bcs !t12_fail+
    and #1
    bne !t12_width_checked+
    inc zp_temp0
!t12_width_checked:
    lda room_h,x
    cmp #3
    bcc !t12_fail+
    cmp #9
    bcs !t12_fail+
    and #1
    bne !t12_height_checked+
    inc zp_temp0
!t12_height_checked:
    inx
    cpx room_count
    bcc !t12_extent_loop-
    lda zp_temp0
    beq !t12_fail+

    lda #$01
    sta tc_results+11
    jmp !t12_done+
!t12_fail:
    lda tc_results+11
    bmi !t12_done+
    and #$40
    bne !t12_done+
    lda #$00
    sta tc_results+11
!t12_done:

    // ==========================================
    // Test 13: Stairs tiles exist on map after generation
    // Check that stairs_up tile is correct on map
    // ==========================================
    lda stairs_up_x
    ldy stairs_up_y
    jsr write_tile_at_xy
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    cmp #TILE_STAIRS_UP
    bne !t13_fail_near+

    // Check stairs_dn1 tile
    lda stairs_dn1_x
    ldy stairs_dn1_y
    jsr write_tile_at_xy
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    cmp #TILE_STAIRS_DN
    bne !t13_fail_near+

    // Check stairs_dn2 tile
    lda stairs_dn2_x
    ldy stairs_dn2_y
    jsr write_tile_at_xy
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    cmp #TILE_STAIRS_DN
    bne !t13_fail_near+

    // Upstream counts: randint(2) up and randint(2)+2 down (DGN-016).
    lda #0
    sta t14_magma                 // Reused here as up-stair count
    sta t14_quartz                // Reused here as down-stair count
    lda #<MAP_BASE
    sta zp_ptr0
    lda #>MAP_BASE
    sta zp_ptr0_hi
    ldy #0
!t13_scan:
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    cmp #TILE_STAIRS_UP
    bne !t13_not_up+
    inc t14_magma
!t13_not_up:
    cmp #TILE_STAIRS_DN
    bne !t13_not_dn+
    inc t14_quartz
!t13_not_dn:
    iny
    bne !t13_scan-
    inc zp_ptr0_hi
    lda zp_ptr0_hi
    cmp #$cf
    bne !t13_scan-

    lda t14_magma
    sec
    sbc #1
    cmp #2                        // up 1..2
    bcs !t13_fail_near+
    lda t14_quartz
    sec
    sbc #3
    cmp #2                        // down 3..4
    bcs !t13_fail_near+

    jmp !t13_rooms_check+
!t13_fail_near:
    jmp !t13_fail+                // The room check below puts !t13_fail out of branch range
!t13_rooms_check:
    // One stair to a room while there are rooms enough (maintainer,
    // 2026-11-05: two down staircases shared a C64 room).
    lda t14_magma
    clc
    adc t14_quartz
    cmp room_count
    beq !t13_rooms+
    bcs !t13_rooms_ok+            // More stairs than rooms: they must share
!t13_rooms:
    jsr td_one_stair_per_room
    bcc !t13_rooms_ok+
    jmp !t13_fail+
!t13_rooms_ok:

    lda #$01
    sta tc_results+12
    jmp !t13_done+
!t13_fail:
    lda #$00
    sta tc_results+12
!t13_done:

    // ==========================================
    // Test 14: Map has both magma and quartz tiles after generation,
    // mineral streamers are not pre-lit/revealed, and generation scratch
    // flags are fully cleaned up.
    // ==========================================
    lda #0
    sta t14_magma
    sta t14_quartz
    sta t16_counter

    lda #<MAP_BASE
    sta zp_ptr0
    lda #>MAP_BASE
    sta zp_ptr0_hi

    ldy #0
!t14_scan:
    lda (zp_ptr0),y
    sta t19_tile
    and #TILE_TYPE_MASK
    cmp #TILE_MAGMA
    bne !t14_not_m+
    inc t14_magma
    lda t19_tile
    and #FLAG_LIT
    beq !t14_not_m+
    inc t16_counter
!t14_not_m:
    lda t19_tile
    and #TILE_TYPE_MASK
    cmp #TILE_QUARTZ
    bne !t14_not_q+
    inc t14_quartz
    lda t19_tile
    and #FLAG_LIT
    beq !t14_not_q+
    inc t16_counter
!t14_not_q:
    lda t19_tile
    and #FLAG_OCCUPIED
    beq !t14_not_occ+
    inc t16_counter
!t14_not_occ:
    iny
    bne !t14_scan-

    inc zp_ptr0_hi
    lda zp_ptr0_hi
    cmp #$cf                // Pages $C0-$CE = 15 pages = 3840 bytes
    bne !t14_scan-

    // Need both types present
    lda t14_magma
    beq !t14_fail+
    lda t14_quartz
    beq !t14_fail+
    lda t16_counter
    bne !t14_fail+

    // Streamers must match upstream's rock_wall1-only rule. A map made of
    // vertical wall bytes is structural wall in this port, not granite.
    lda #TILE_WALL_V
    jsr map_bulk_fill_all
    jsr place_streamers

    lda #<MAP_BASE
    sta zp_ptr0
    lda #>MAP_BASE
    sta zp_ptr0_hi

    ldy #0
!t14_non_granite_scan:
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    cmp #TILE_MAGMA
    beq !t14_fail+
    cmp #TILE_QUARTZ
    beq !t14_fail+
    iny
    bne !t14_non_granite_scan-

    inc zp_ptr0_hi
    lda zp_ptr0_hi
    cmp #$cf
    bne !t14_non_granite_scan-

    lda #$01
    sta tc_results+13
    jmp !t14_done+
!t14_fail:
    lda #$00
    sta tc_results+13
!t14_done:

    // ==========================================
    // Test 15: Single-tile corridor (cx1 == cx2) handled correctly
    // ==========================================
    jsr fill_map_rock

    lda #15
    sta dg_cx1
    sta dg_cx2              // Same start and end
    lda #10
    sta dg_cy1

    jsr carve_h_corridor

    // Tile at (15, 10) should be floor
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #15
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    cmp #TILE_FLOOR
    bne !t15_fail+

    lda #$01
    sta tc_results+14
    jmp !t15_done+
!t15_fail:
    lda #$00
    sta tc_results+14
!t15_done:

    // ==========================================
    // Test 16: Corridor wall candidates resolve to supported mouth features.
    // Secret is allowed again as an upstream-supported door variant; the
    // invariant is that the junction does not remain a wall.
    // ==========================================
    lda #10
    sta t16_counter
!t16_loop:
    jsr fill_map_rock

    // Place room at x=20, y=10, w=5, h=3
    lda #20
    sta dg_room_x
    lda #10
    sta dg_room_y
    lda #5
    sta dg_room_w
    lda #3
    sta dg_room_h
    jsr draw_dungeon_room

	    // Stage a production tunnel step through the left wall at x=19.
	    lda #19
	    sta dg_cx1
	    lda #11
	    sta dg_cy1
	    lda #1
	    sta dg_tun_dir
	    jsr tunnel_stage_current
	    jsr test_set_materialize_row_bounds
	    jsr materialize_staged_tunnel

    // Check tile at (19, 11) is floor or a supported door.
    ldx #11
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #19
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    cmp #TILE_FLOOR
    beq !t16_ok_iter+
    cmp #TILE_DOOR_OPEN
    beq !t16_ok_iter+
    cmp #TILE_DOOR_CLOSED
    beq !t16_ok_iter+
    cmp #TILE_SECRET
    bne !t16_fail+

!t16_ok_iter:
    dec t16_counter
    bne !t16_loop-

	    // All 10 iterations passed: wall mouths resolved to floor or doors.
    lda #$01
    sta tc_results+15
    jmp !t16_done+
!t16_fail:
    lda #$00
    sta tc_results+15
!t16_done:

    // ==========================================
    // Test 17: wandering tunnel does not place bypassable room-mouth doors
    // Vertical travel through a horizontal wall needs room wall on both sides.
    // If one side is unlit rock/corridor wall, the door is on a wall end.
    // Diagonal openings alone are not a cardinal bypass. Corners and existing
    // same-wall openings are not door jambs.
    // ==========================================
    lda #1
    sta zp_player_dlvl
    lda #0
    sta level_entry_dir
    jsr dungeon_generate
	    jsr audit_final_door_chokepoints
	    bcc !t17_generated_ok+
	    jmp !t17_fail+
!t17_generated_ok:
	    jsr fill_map_rock

    lda #19
    ldy #20
    jsr write_tile_at_xy
    lda #TILE_WALL_H
    sta (zp_ptr0),y
    lda #20
    ldy #20
    jsr write_tile_at_xy
    lda #TILE_WALL_H | FLAG_LIT
    sta (zp_ptr0),y
    lda #21
    ldy #20
    jsr write_tile_at_xy
    lda #TILE_WALL_H | FLAG_LIT
    sta (zp_ptr0),y

    lda #20
    sta dg_cx1
    sta dg_cy1
    lda #2
    sta dg_tun_dir
    jsr tunnel_stage_current
    jsr test_set_materialize_row_bounds
    jsr materialize_staged_tunnel

    lda #20
    ldy #20
    jsr write_tile_at_xy
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    cmp #TILE_FLOOR
    beq !t17_pass+
    cmp #TILE_DOOR_OPEN
    beq !t17_pass+
    cmp #TILE_DOOR_CLOSED
    beq !t17_pass+
	    cmp #TILE_SECRET
	    beq !t17_pass+
	    jmp !t17_fail+

!t17_pass:
    jsr fill_map_rock

    lda #19
    ldy #20
    jsr write_tile_at_xy
    lda #TILE_WALL_H | FLAG_LIT
    sta (zp_ptr0),y
    lda #20
    ldy #20
    jsr write_tile_at_xy
    lda #TILE_WALL_H | FLAG_LIT
    sta (zp_ptr0),y
    lda #21
    ldy #20
    jsr write_tile_at_xy
    lda #TILE_WALL_H | FLAG_LIT
    sta (zp_ptr0),y
    lda #21
    ldy #19
    jsr write_tile_at_xy
    lda #TILE_DOOR_OPEN | FLAG_LIT
    sta (zp_ptr0),y
    lda #21
    ldy #21
    jsr write_tile_at_xy
    lda #TILE_FLOOR
    sta (zp_ptr0),y

    lda #20
    sta dg_cx1
    sta dg_cy1
    lda #2
    sta dg_tun_dir
    jsr tunnel_stage_current
    jsr test_set_materialize_row_bounds
    jsr materialize_staged_tunnel

    lda #20
    ldy #20
    jsr write_tile_at_xy
    lda (zp_ptr0),y
	    and #TILE_TYPE_MASK
	    cmp #TILE_FLOOR
	    beq !t17_pass2+
    cmp #TILE_DOOR_OPEN
    beq !t17_pass2+
    cmp #TILE_DOOR_CLOSED
    beq !t17_pass2+
	    cmp #TILE_SECRET
	    beq !t17_pass2+
	    jmp !t17_fail+

!t17_pass2:
    jsr fill_map_rock

    // Adjacent same-wall opening: the candidate is redundant, not a choke.
    lda #19
    ldy #20
    jsr write_tile_at_xy
    lda #TILE_WALL_H | FLAG_LIT
    sta (zp_ptr0),y
    lda #20
    ldy #20
    jsr write_tile_at_xy
    lda #TILE_WALL_H | FLAG_LIT
    sta (zp_ptr0),y
    lda #21
    ldy #20
    jsr write_tile_at_xy
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    lda #20
    ldy #21
    jsr write_tile_at_xy
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y

    lda #20
    sta dg_cx1
    sta dg_cy1
    lda #2
    sta dg_tun_dir
    jsr tunnel_stage_current
    jsr test_set_materialize_row_bounds
    jsr materialize_staged_tunnel

    lda #20
    ldy #20
    jsr write_tile_at_xy
    lda (zp_ptr0),y
	    and #TILE_TYPE_MASK
	    cmp #TILE_FLOOR
	    beq !t17_pass3+
	    jmp !t17_fail+

!t17_pass3:
    jsr fill_map_rock

    // Corner tile beside the candidate is not a straight horizontal jamb.
    lda #19
    ldy #20
    jsr write_tile_at_xy
    lda #TILE_CORNER_TR | FLAG_LIT
    sta (zp_ptr0),y
    lda #20
    ldy #20
    jsr write_tile_at_xy
    lda #TILE_WALL_H | FLAG_LIT
    sta (zp_ptr0),y
    lda #21
    ldy #20
    jsr write_tile_at_xy
    lda #TILE_WALL_H | FLAG_LIT
    sta (zp_ptr0),y

    lda #20
    sta dg_cx1
    sta dg_cy1
    lda #2
    sta dg_tun_dir
    jsr tunnel_stage_current
    jsr test_set_materialize_row_bounds
    jsr materialize_staged_tunnel

    lda #20
    ldy #20
    jsr write_tile_at_xy
    lda (zp_ptr0),y
	    and #TILE_TYPE_MASK
	    cmp #TILE_FLOOR
	    beq !t17_pass4+
	    jmp !t17_fail+

!t17_pass4:
    jsr fill_map_rock

    // Mirror case: corner tile is not a straight vertical jamb either.
    lda #20
    ldy #19
    jsr write_tile_at_xy
    lda #TILE_CORNER_BL | FLAG_LIT
    sta (zp_ptr0),y
    lda #20
    ldy #20
    jsr write_tile_at_xy
    lda #TILE_WALL_V | FLAG_LIT
    sta (zp_ptr0),y
    lda #20
    ldy #21
    jsr write_tile_at_xy
    lda #TILE_WALL_V | FLAG_LIT
    sta (zp_ptr0),y

    lda #20
    sta dg_cx1
    sta dg_cy1
    lda #1
    sta dg_tun_dir
    jsr tunnel_stage_current
    jsr test_set_materialize_row_bounds
    jsr materialize_staged_tunnel

    lda #20
    ldy #20
    jsr write_tile_at_xy
    lda (zp_ptr0),y
	    and #TILE_TYPE_MASK
	    cmp #TILE_FLOOR
	    beq !t17_pass5+
	    jmp !t17_fail+

!t17_pass5:
    // A one-sided door is not a chokepoint. This is the generated corner
    // regression: three cardinal walls plus one open side previously passed
    // the audit and left a door the player could walk around.
    jsr fill_map_rock
    lda #20
    ldy #20
    jsr write_tile_at_xy
    lda #TILE_DOOR_CLOSED | DUNGEON_FLAGS
    sta (zp_ptr0),y
    lda #21
    ldy #20
    jsr write_tile_at_xy
    lda #TILE_FLOOR
    sta (zp_ptr0),y
    jsr audit_final_door_chokepoints
    bcs !t17_one_sided_rejected+
    jmp !t17_fail+
!t17_one_sided_rejected:

    // A valid straight junction must materialize one of the supported door
    // types. The production writer previously lost A while rebuilding ptr0
    // and stored the map-row high byte as terrain instead.
    jsr fill_map_rock
    lda #19
    ldy #20
    jsr write_tile_at_xy
    lda #TILE_FLOOR
    sta (zp_ptr0),y
    lda #20
    ldy #20
    jsr write_tile_at_xy
    lda #TILE_FLOOR
    sta (zp_ptr0),y
    lda #21
    ldy #20
    jsr write_tile_at_xy
    lda #TILE_FLOOR
    sta (zp_ptr0),y
    lda #20
    sta dg_room_x
    sta dg_room_y
    lda #0
    sta dg_door_flag
    lda #16
    sta t16_counter
!t17_junction_try:
    jsr try_junction_door
    lda #20
    ldy #20
    jsr write_tile_at_xy
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    cmp #TILE_FLOOR
    bne !t17_junction_written+
    dec t16_counter
    bne !t17_junction_try-
    jmp !t17_fail+
!t17_junction_written:
    cmp #TILE_DOOR_OPEN
    beq !t17_junction_ok+
    cmp #TILE_DOOR_CLOSED
    beq !t17_junction_ok+
    cmp #TILE_SECRET
    beq !t17_junction_ok+
    jmp !t17_fail+
!t17_junction_ok:

    // Room-wall guards must survive per-tunnel materialization, reject a
    // later adjacent penetration, then be consumed by fill_cave_granite.
    jsr fill_map_rock
    lda #19
    ldy #20
    jsr write_tile_at_xy
    lda #TILE_WALL_H | FLAG_LIT
    sta (zp_ptr0),y
    lda #20
    ldy #20
    jsr write_tile_at_xy
    lda #TILE_WALL_H | FLAG_LIT
    sta (zp_ptr0),y
    lda #21
    ldy #20
    jsr write_tile_at_xy
    lda #TILE_WALL_H | FLAG_LIT
    sta (zp_ptr0),y
    lda #20
    sta dg_cx1
    sta dg_cy1
    lda #20
    sta dg_room_x
    lda #19
    sta dg_room_y
    jsr tunnel_stage_current
    jsr test_set_materialize_row_bounds
    jsr materialize_staged_tunnel

    lda #21
    ldy #20
    jsr write_tile_at_xy
    lda (zp_ptr0),y
    and #FLAG_OCCUPIED
    bne !t17_guard_preserved+
    jmp !t17_fail+
!t17_guard_preserved:

    lda #21
    sta dg_cx1
    sta dg_room_x
    lda #20
    sta dg_cy1
    lda #19
    sta dg_room_y
    jsr tunnel_stage_current
    lda dg_cx1
    cmp #21
    beq !t17_guard_x_ok+
    jmp !t17_fail+
!t17_guard_x_ok:
    lda dg_cy1
    cmp #19
    beq !t17_guard_y_ok+
    jmp !t17_fail+
!t17_guard_y_ok:

    jsr fill_cave_granite
    lda #21
    ldy #20
    jsr write_tile_at_xy
    lda (zp_ptr0),y
    and #FLAG_OCCUPIED
    beq !t17_guard_cleared+
    jmp !t17_fail+
!t17_guard_cleared:
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    cmp #TILE_WALL_H
    beq !t17_guard_tile_ok+
    jmp !t17_fail+
!t17_guard_tile_ok:

    lda #$01
    sta tc_results+16
    jmp !t17_done+
!t17_fail:
    lda #$00
    sta tc_results+16
!t17_done:

    // ==========================================
    // Test 18: add_corridor_doors leaves production corridor mouths alone.
    // Upstream room mouths become doors probabilistically; otherwise they
    // become corridor floor.
    // ==========================================
    jsr fill_map_rock

    // Explicit real room-mouth fixture: horizontal tunnel through a vertical
    // room wall, with straight vertical jambs and no local bypass.
    lda #20
    ldy #19
    jsr write_tile_at_xy
    lda #TILE_WALL_V | FLAG_LIT
    sta (zp_ptr0),y
    lda #20
    ldy #20
    jsr write_tile_at_xy
    lda #TILE_WALL_V | FLAG_LIT
    sta (zp_ptr0),y
    lda #20
    ldy #21
    jsr write_tile_at_xy
    lda #TILE_WALL_V | FLAG_LIT
    sta (zp_ptr0),y
    lda #19
    ldy #20
    jsr write_tile_at_xy
    lda #TILE_FLOOR
    sta (zp_ptr0),y
    lda #21
    ldy #20
    jsr write_tile_at_xy
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y

    // Carve the production-path tunnel step through the wall-mouth.
    lda #20
    sta dg_cx1
    lda #20
    sta dg_cy1
    lda #1
    sta dg_tun_dir
    jsr tunnel_stage_current

	    // Materialize the production-staged mouth; it must resolve to floor or
	    // a supported door, not remain a wall.
	    jsr test_set_materialize_row_bounds
	    jsr materialize_staged_tunnel

    // Mouth at (20, 20) must be floor or a supported door.
    ldx #20
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    cmp #TILE_FLOOR
    beq !t18_pass+
    cmp #TILE_DOOR_OPEN
    beq !t18_pass+
    cmp #TILE_DOOR_CLOSED
    beq !t18_pass+
    cmp #TILE_SECRET
    beq !t18_pass+
    jmp !t18_fail+

!t18_pass:
    lda #$01
    sta tc_results+17
    jmp !t18_done+
!t18_fail:
    lda #$00
    sta tc_results+17
!t18_done:

    // ==========================================
    // Test 19: Corridor floor has no FLAG_VISITED after generation
    // After dungeon_generate, corridor floor tiles should have no flags.
    // ==========================================
    // Generate a fresh dungeon
    lda #1
    sta zp_player_dlvl
    lda #0
    sta level_entry_dir
    jsr dungeon_generate
	jsr audit_final_door_chokepoints
	bcs !t19_fail+

    // Find a corridor floor tile: scan for TILE_FLOOR without FLAG_LIT
    // (Room floors have FLAG_LIT; corridor floors do not)
    lda #0
    sta t19_found
    ldx #1
!t19_row:
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    stx t19_save_row

    ldy #1
!t19_col:
    lda (zp_ptr0),y
    sta t19_tile
    and #TILE_TYPE_MASK
    bne !t19_next_col+          // Not floor → skip
    // It's a floor tile — check if it has FLAG_LIT
    lda t19_tile
    and #FLAG_LIT
    bne !t19_next_col+          // Has FLAG_LIT → room floor, skip
    // Corridor floor found — check FLAG_VISITED is NOT set
    lda t19_tile
    and #FLAG_VISITED
    bne !t19_fail+              // FLAG_VISITED set → FAIL
    lda #1
    sta t19_found
    jmp !t19_check+             // Found one good tile, that's enough
!t19_next_col:
    iny
    cpy #MAP_COLS - 1
    bne !t19_col-

    ldx t19_save_row
    inx
    cpx #MAP_ROWS - 1
    bne !t19_row-

!t19_check:
    lda t19_found
    beq !t19_fail+              // Didn't find any corridor floor (unlikely)

    lda #$01
    sta tc_results+18
    jmp !t19_done+
!t19_fail:
    lda #$00
    sta tc_results+18
!t19_done:

    // ==========================================
    // Test 20: Lit room floor has FLAG_LIT but no FLAG_VISITED
    // After generation, room floors with FLAG_LIT should NOT have FLAG_VISITED.
    // ==========================================
    // Use the dungeon from test 19 (still valid)
    lda #0
    sta t19_found               // Reuse as found flag
    ldx #0
!t20_room_loop:
    cpx room_count
    bcs !t20_check+

    // Only check lit rooms
    lda room_lit,x
    beq !t20_next_room+

    // Check floor tile at (room_x[i], room_y[i])
    stx t19_save_row            // Save room index
    ldy room_y,x
    lda map_row_lo,y
    sta zp_ptr0
    lda map_row_hi,y
    sta zp_ptr0_hi
    ldy room_x,x
    lda (zp_ptr0),y
    sta t19_tile

    // Should have FLAG_LIT
    and #FLAG_LIT
    beq !t20_fail+

    // Should NOT have FLAG_VISITED
    lda t19_tile
    and #FLAG_VISITED
    bne !t20_fail+

    lda #1
    sta t19_found
    ldx t19_save_row
    jmp !t20_next_room+

!t20_next_room:
    inx
    jmp !t20_room_loop-

!t20_check:
    lda t19_found
    beq !t20_fail+

    lda #$01
    sta tc_results+19
    jmp !t20_done+
!t20_fail:
    lda #$00
    sta tc_results+19
!t20_done:

    // ==========================================
    // Test 21: update_visibility sets FLAG_VISITED within torch radius
    // Set player at known position, call update_visibility, verify tiles.
    // ==========================================
    // Generate fresh dungeon to have clean flags
    lda #1
    sta zp_player_dlvl
    lda #0
    sta level_entry_dir
    jsr dungeon_generate

    // Player is positioned by dungeon_generate
    // Set light radius to 1
    lda #1
    sta zp_light_radius

    // Ensure player tile does NOT have FLAG_VISITED before update
    // (It shouldn't, since we removed FLAG_VISITED from generation)
    // Call update_visibility
    jsr update_visibility

    // Check that tile at player position now has FLAG_VISITED
    ldx zp_player_y
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy zp_player_x
    lda (zp_ptr0),y
    and #FLAG_VISITED
    beq !t21_fail+

    // Check an adjacent tile (player_x+1, player_y) — within radius 1
    ldy zp_player_x
    iny
    lda (zp_ptr0),y
    and #FLAG_VISITED
    beq !t21_fail+

    lda #$01
    sta tc_results+20
    jmp !t21_done+
!t21_fail:
    lda #$00
    sta tc_results+20
!t21_done:

    // ==========================================
    // Test 22: reveal_room sets FLAG_VISITED on all room tiles
    // Set up a room, call reveal_room, check corner and floor tiles.
    // ==========================================
    jsr fill_map_rock

    // Place room at x=20, y=10, w=5, h=3
    lda #1
    sta room_count
    lda #20
    sta room_x
    sta dg_room_x
    lda #10
    sta room_y
    sta dg_room_y
    lda #5
    sta room_w
    sta dg_room_w
    lda #3
    sta room_h
    sta dg_room_h
    lda #1
    sta room_lit                // Mark as lit

    jsr draw_dungeon_room

    // Verify tiles DON'T have FLAG_VISITED yet (DUNGEON_FLAGS = FLAG_LIT only)
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda (zp_ptr0),y
    and #FLAG_VISITED
    bne !t22_fail+              // Should NOT be visited yet

    // Now reveal the room
    ldx #0
    jsr reveal_room

    // Check floor at (20, 10) — should now have FLAG_VISITED
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda (zp_ptr0),y
    and #FLAG_VISITED
    beq !t22_fail+

    // Check top-left corner at (19, 9) — should also have FLAG_VISITED
    ldx #9
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #19
    lda (zp_ptr0),y
    and #FLAG_VISITED
    beq !t22_fail+

    // Check bottom-right corner at (25, 13)
    ldx #13
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #25
    lda (zp_ptr0),y
    and #FLAG_VISITED
    beq !t22_fail+

    lda #$01
    sta tc_results+21
    jmp !t22_done+
!t22_fail:
    lda #$00
    sta tc_results+21
!t22_done:

    // ==========================================
    // Test 23: darken_rooms clears dark rooms and lights lit room openings
    // ==========================================
    jsr fill_map_rock

    lda #2
    sta room_count

    // Room 0: x=10, y=10, w=5, h=3 — dark
    lda #10
    sta room_x
    sta room_y
    sta dg_room_x
    sta dg_room_y
    lda #5
    sta room_w
    sta dg_room_w
    lda #3
    sta room_h
    sta dg_room_h
    lda #0
    sta room_lit                // Dark room
    jsr draw_dungeon_room

    // Room 1: x=30, y=10, w=5, h=3 — lit
    lda #30
    sta room_x + 1
    sta dg_room_x
    lda #10
    sta room_y + 1
    sta dg_room_y
    lda #5
    sta room_w + 1
    sta dg_room_w
    lda #3
    sta room_h + 1
    sta dg_room_h
    lda #1
    sta room_lit + 1            // Lit room
    jsr draw_dungeon_room

    // Simulate a dark-room opening with FLAG_LIT and a lit-room doorless
    // opening (29,10) written unlit by corridor carving next to corridor (28,10).
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #9
    lda #TILE_DOOR_OPEN | FLAG_LIT
    sta (zp_ptr0),y
    ldy #28
    lda #TILE_FLOOR
    sta (zp_ptr0),y
    iny                         // Y = 29: lit room left wall opening
    sta (zp_ptr0),y

    // Before darken_rooms, dark room floor at (10,10) should have FLAG_LIT
    ldy #10
    lda (zp_ptr0),y
    and #FLAG_LIT
    beq !t23_fail+              // Should be lit before darken

    // Call darken_rooms
    jsr darken_rooms

    // Dark room floor at (10,10) and opening at (9,10) should NOT have FLAG_LIT
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #10
    lda (zp_ptr0),y
    and #FLAG_LIT
    bne !t23_fail+              // Should be dark now
    ldy #9
    lda (zp_ptr0),y
    and #FLAG_LIT
    bne !t23_fail+              // Dark room opening should be dark now

    // Dark room wall at (9,9) should also NOT have FLAG_LIT
    ldx #9
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #9
    lda (zp_ptr0),y
    and #FLAG_LIT
    bne !t23_fail+              // Wall should be dark too

    // Lit room floor at (30,10) and doorless opening at (29,10) should have FLAG_LIT;
    // adjacent corridor at (28,10) outside the room must stay unlit.
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #30
    lda (zp_ptr0),y
    and #FLAG_LIT
    beq !t23_fail+              // Lit room interior remains lit
    ldy #29
    lda (zp_ptr0),y
    cmp #TILE_FLOOR | FLAG_LIT
    bne !t23_fail+              // Lit room doorless opening must gain FLAG_LIT
    ldy #28
    lda (zp_ptr0),y
    and #FLAG_LIT
    bne !t23_fail+              // Corridor tile outside lit room must stay dark

    lda #$01
    sta tc_results+22
    jmp !t23_done+
!t23_fail:
    lda #$00
    sta tc_results+22
!t23_done:

    // ==========================================
    // Test 24: search reveals a trap without disarming it; stepping on that
    // revealed trap sets carry and leaves it live for later disarm.
    // ==========================================

    jsr fill_map_rock

    // Set up the player adjacent to a hidden trap.
    lda #20
    sta zp_player_x
    lda #19
    sta zp_player_y

    // Write floor tile at trap position
    ldx #20
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda #TILE_FLOOR
    sta (zp_ptr0),y

    // Place trap in the trap table.
    lda #1
    sta trap_count
    lda #20
    sta trap_x
    sta trap_y
    lda #TRAP_OPEN_PIT
    sta trap_type

    lda #0
    sta zp_msg_flags
    lda #100
    jsr search_scan_adjacent_silent
    bcc !t24_fail+
    lda trap_count
    cmp #1
    bne !t24_fail+
    ldx #20
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    cmp #TILE_TRAP
    bne !t24_fail+

    lda #20
    sta zp_player_y

    // Set up enough player state so trap_apply_damage won't crash
    lda #50
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    lda #0
    sta zp_player_hp_hi
    sta player_data + PL_HP_HI

    // Clear message state so -more- prompt doesn't wait for keypress.
    // msg_print sets MSG_PENDING, so the second msg_print in trap handler
    // will trigger -more- and call input_get_key. Pre-stuff keyboard buffer.
    lda #0
    sta zp_msg_flags
    lda #4
    sta $c6                     // Keyboard buffer count (enough for multiple -more-)
    lda #$20                    // Space key
    sta $0277
    sta $0278
    sta $0279
    sta $027a

    jsr trap_check_at_player
    // Save carry result immediately (screen may be clobbered)
    lda #$00
    bcc !t24_no_carry+
    lda #$01
!t24_no_carry:
    sta t24_carry_result

    lda t24_carry_result
    beq !t24_fail+
    lda trap_count
    cmp #1
    bne !t24_fail+
    lda #$01
    jmp !t24_store+
!t24_fail:
    lda #$00
!t24_store:
    sta tc_results+23

    // ==========================================
    // Test 25: trap_check_at_player clears carry on no trap
    // No traps in table → carry should be clear.
    // ==========================================
    lda #0
    sta trap_count              // Empty trap table

    jsr trap_check_at_player
    bcc !t25_pass+
    jmp !t25_fail+

!t25_pass:
    lda #$01
    sta tc_results+24
    jmp !t25_done+
!t25_fail:
    lda #$00
    sta tc_results+24
!t25_done:

    // ==========================================
    // Test 26: place_secrets creates TILE_SECRET tiles.
    // Keep this deterministic: generation RNG shifts whenever generation
    // internals change, but a single closed door must always be converted.
    // ==========================================

    jsr fill_map_rock
    lda #3
    sta zp_player_dlvl
    ldx #20
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda #TILE_DOOR_CLOSED
    sta (zp_ptr0),y

    jsr place_secrets

    ldx #20
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    cmp #TILE_SECRET
    beq !t26_pass+
    jmp !t26_fail+

!t26_pass:
    lda #$01
    sta tc_results+25
    jmp !t26_done+
!t26_fail:
    lda #$00
    sta tc_results+25
!t26_done:

    // ==========================================
    // Test 27: UMoria leading-edge scan stops before stairs.
    // ==========================================
    jsr fill_map_rock

    // Create a small corridor with stairs
    lda #20
    sta zp_player_x
    lda #20
    sta zp_player_y

    // Place floor under the player and stairs two steps east. After the
    // simulated first move, the stairs enter the newly-adjacent scan edge.
    ldx #20
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda #TILE_FLOOR
    sta (zp_ptr0),y
    iny
    lda #TILE_FLOOR
    sta (zp_ptr0),y
    iny
    lda #TILE_STAIRS_DN | FLAG_VISITED
    sta (zp_ptr0),y

    // Set up running direction (east)
    lda #3                      // DIR_E
    sta zp_run_dir
    lda #5
    sta zp_light_radius
    lda #0
    sta zp_eff_blind

    jsr run_initialize
    bcc !t27_fail+
    inc zp_player_x
    jsr run_area_affect
    bcs !t27_pass+
    jmp !t27_fail+

!t27_pass:
    lda #$01
    sta tc_results+26
    jmp !t27_done+
!t27_fail:
    lda #$00
    sta tc_results+26
!t27_done:

    // ==========================================
    // Test 28: UMoria runner continues on a straight corridor.
    // ==========================================
    jsr fill_map_rock

    // Create a straight horizontal corridor at y=20, x=18..22
    ldx #20
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #18
!t28_carve:
    lda #TILE_FLOOR             // No flags (corridor)
    sta (zp_ptr0),y
    iny
    cpy #24
    bne !t28_carve-

    // Player at (20, 20), running east
    lda #20
    sta zp_player_x
    sta zp_player_y
    lda #3                      // DIR_E
    sta zp_run_dir
    lda #5
    sta zp_light_radius
    lda #0
    sta zp_eff_blind
    jsr run_initialize
    bcc !t28_fail+
    inc zp_player_x
    jsr run_area_affect
    bcc !t28_pass+
    jmp !t28_fail+

!t28_pass:
    lda #$01
    sta tc_results+27
    jmp !t28_done+
!t28_fail:
    lda #$00
    sta tc_results+27
!t28_done:

    // ============================================================
    // Test 29: assign_special_room on dlvl=8 sets at least one
    //          room_type != RT_NORMAL (100 fast iterations,
    //          RNG evolves naturally from previous tests)
    // ============================================================
    lda #0
    sta t29_retry
!t29_loop:
    // Set up conditions for assign_special_room (no reseed)
    lda #8
    sta zp_player_dlvl
    lda #5
    sta room_count

    jsr assign_special_room

    // Check if any room_type != RT_NORMAL
    ldx room_count
    dex
!t29_scan:
    lda room_type,x
    bne !t29_found+             // Non-zero = special
    dex
    bpl !t29_scan-
    // Not found this iteration — try again
    inc t29_retry
    lda t29_retry
    cmp #100
    bne !t29_loop-
    // Failed all 100 attempts
    lda #$00
    sta tc_results+28
    jmp !t29_done+
!t29_found:
    lda #$01
    sta tc_results+28
!t29_done:

    // ============================================================
    // Test 30: assign_special_room on dlvl=1 leaves all RT_NORMAL
    //          (dlvl < 3 → early exit, 10 fast iterations)
    // ============================================================
    lda #10
    sta t29_retry
!t30_loop:
    lda #1
    sta zp_player_dlvl
    lda #5
    sta room_count

    jsr assign_special_room

    // All room_type should be RT_NORMAL
    ldx room_count
    dex
!t30_scan:
    lda room_type,x
    bne !t30_fail+              // Non-zero = unexpected special
    dex
    bpl !t30_scan-
    dec t29_retry
    bne !t30_loop-
    // All 10 passes were normal
    lda #$01
    sta tc_results+29
    jmp !t30_done+
!t30_fail:
    lda #$00
    sta tc_results+29
!t30_done:

    // ============================================================
    // Test 31: vault_seal_entrance converts a door to TILE_SECRET
    //          on vault room perimeter
    // ============================================================
    jsr fill_map_rock
    lda #1
    sta room_count
    lda #RT_VAULT
    sta room_type
    lda #20
    sta room_x
    sta dg_room_x
    lda #14
    sta room_y
    sta dg_room_y
    lda #8
    sta room_w
    sta dg_room_w
    lda #5
    sta room_h
    sta dg_room_h
    jsr draw_dungeon_room

    // Place a door on the top wall of the synthetic vault room.
    lda room_y
    sec
    sbc #1
    tax                         // X = wall row
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy room_x                 // First column of room
    lda #TILE_DOOR_CLOSED
    sta (zp_ptr0),y

    // Call vault_seal_entrance
    jsr vault_seal_entrance

	    // Verify tile is now TILE_SECRET ($F0)
	    lda room_y
	    sec
	    sbc #1
    tax
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy room_x
    lda (zp_ptr0),y
	    and #TILE_TYPE_MASK
	    cmp #TILE_SECRET
	    bne !t31_skip+

	    // Doorless generated vault mouth must also be sealable. This is the
	    // production case when room-mouth door placement resolved to floor.
	    jsr draw_dungeon_room
	    lda room_y
	    clc
	    adc room_h
	    tax
	    lda map_row_lo,x
	    sta zp_ptr0
	    lda map_row_hi,x
	    sta zp_ptr0_hi
	    ldy room_x
	    iny
	    lda #TILE_FLOOR
	    sta (zp_ptr0),y

	    jsr vault_seal_entrance

	    lda room_y
	    clc
	    adc room_h
	    tax
	    lda map_row_lo,x
	    sta zp_ptr0
	    lda map_row_hi,x
	    sta zp_ptr0_hi
	    ldy room_x
	    iny
	    lda (zp_ptr0),y
	    and #TILE_TYPE_MASK
	    cmp #TILE_SECRET
	    bne !t31_skip+

!t31_pass:
    lda #$01
    sta tc_results+30
    jmp !t31_done+
!t31_skip:
    lda #$00
    sta tc_results+30
!t31_done:

    // ============================================================
    // Test 32: spawn_special_room_monsters with RT_PIT creates
    //          monsters (verify count increased, all same type)
    // ============================================================
    // Generate at dlvl=4 (embedded creatures go to level ~5,
    // pick_creature_type needs cr_level in [max(1,dlvl-2), dlvl+3])
    lda #4
    sta zp_player_dlvl
    jsr dungeon_generate

    // Force room 1 as pit
    lda room_count
    cmp #2
    bcs !t32_has_rooms+
    jmp !t32_skip+
!t32_has_rooms:
    ldx room_count
    dex
    lda #RT_NORMAL
!t32_clear:
    sta room_type,x
    dex
    bpl !t32_clear-
    lda #RT_PIT
    sta room_type + 1

    // Clear monster table
    jsr monster_init_table
    lda #0
    sta zp_mon_count

    // Place player away from room 1 (at 1,1)
    lda #1
    sta zp_player_x
    sta zp_player_y

    // Save pre-spawn count
    lda zp_mon_count
    sta t32_pre_count

    // Spawn special room monsters
    jsr spawn_special_room_monsters

    // Recount monsters (inline — save.s not imported)
    lda #0
    sta zp_mon_count
    ldx #0
!t32_recount:
    cpx #MAX_MONSTERS
    bcs !t32_rc_done+
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda (zp_ptr0),y
    cmp #EMPTY_SLOT
    beq !t32_rc_next+
    inc zp_mon_count
!t32_rc_next:
    inx
    jmp !t32_recount-
!t32_rc_done:
    lda zp_mon_count
    sta t32_post_count

    // Must have spawned at least 1 (pit spawns 4-8)
    lda t32_post_count
    cmp t32_pre_count
    beq !t32_skip+              // No new monsters = fail
    bcc !t32_skip+              // Somehow fewer = fail

    // Verify all spawned monsters are the same type (pit property)
    // Read first monster's type
    ldx #0
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda (zp_ptr0),y
    cmp #EMPTY_SLOT
    beq !t32_skip+              // No monster in slot 0
    sta t32_check_type

    // Check remaining slots
    ldx #1
!t32_type_loop:
    cpx #MAX_MONSTERS
    bcs !t32_type_ok+
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda (zp_ptr0),y
    cmp #EMPTY_SLOT
    beq !t32_next+
    cmp t32_check_type
    bne !t32_skip+              // Different type = not a proper pit
!t32_next:
    inx
    jmp !t32_type_loop-
!t32_type_ok:
    lda #$01
    sta tc_results+31
    jmp !t32_done+
!t32_skip:
    lda #$00
    sta tc_results+31
!t32_done:

    // ============================================================
    // Test 33: verify_connectivity preserves I flag (sei context, connected)
    // If verify_connectivity called cli unconditionally, the I flag would be
    // cleared on return even though the caller held sei.  With php/plp this
    // can't happen.  Layout: 2 rooms + corridor, connected.
    // ============================================================
    jsr fill_map_rock
    lda #2
    sta room_count
    // Room 0 at (10,10,5,3)
    lda #10
    sta dg_room_x
    sta dg_room_y
    sta room_x
    sta room_y
    lda #5
    sta dg_room_w
    sta room_w
    lda #3
    sta dg_room_h
    sta room_h
    jsr draw_dungeon_room
    // Room 1 at (30,10,5,3)
    lda #30
    sta dg_room_x
    sta room_x + 1
    lda #10
    sta dg_room_y
    sta room_y + 1
    lda #5
    sta dg_room_w
    sta room_w + 1
    lda #3
    sta dg_room_h
    sta room_h + 1
    jsr draw_dungeon_room
    // Connect rooms
    lda #12
    sta dg_cx1
    lda #32
    sta dg_cx2
    lda #11
    sta dg_cy1
    jsr carve_h_corridor
    lda #12
    sta stairs_up_x
    lda #11
    sta stairs_up_y
    // Call with sei active; I flag must still be set on return
    sei
    jsr verify_connectivity     // Connected → carry clear; I flag must stay set
    php                         // Capture processor status
    pla                         // Into A
    and #$04                    // Bit 2 = I flag
    beq !t33_fail+              // I=0 means cli was called — FAIL
    lda #$01
    sta tc_results + 32
    jmp !t33_done+
!t33_fail:
    lda #$00
    sta tc_results + 32
!t33_done:
    cli                         // Restore normal interrupt state

    // ============================================================
    // Test 34: verify_connectivity preserves I flag (sei context, disconnected)
    // Same check on the failure/carry-set path (unreachable room).
    // ============================================================
    jsr fill_map_rock
    lda #2
    sta room_count
    // Room 0 at (10,10,5,3)
    lda #10
    sta dg_room_x
    sta dg_room_y
    sta room_x
    sta room_y
    lda #5
    sta dg_room_w
    sta room_w
    lda #3
    sta dg_room_h
    sta room_h
    jsr draw_dungeon_room
    // Room 1 at (50,30,5,3) — isolated (no corridor)
    lda #50
    sta dg_room_x
    sta room_x + 1
    lda #30
    sta dg_room_y
    sta room_y + 1
    lda #5
    sta dg_room_w
    sta room_w + 1
    lda #3
    sta dg_room_h
    sta room_h + 1
    jsr draw_dungeon_room
    lda #12
    sta stairs_up_x
    lda #11
    sta stairs_up_y
    // Call with sei; carry set expected (unreachable); I flag must stay set
    sei
    jsr verify_connectivity     // Disconnected → carry set; I flag must stay set
    php
    pla
    and #$04
    beq !t34_fail+
    lda #$01
    sta tc_results + 33
    jmp !t34_done+
!t34_fail:
    lda #$00
    sta tc_results + 33
!t34_done:
    cli

    // ============================================================
    // Test 35: verify_connectivity preserves I=0 in normal (cli) context
    // Ensures php/plp doesn't accidentally leave IRQs disabled after a
    // call made without sei.  Layout: connected (success path).
    // ============================================================
    jsr fill_map_rock
    lda #2
    sta room_count
    // Room 0 at (10,10,5,3)
    lda #10
    sta dg_room_x
    sta dg_room_y
    sta room_x
    sta room_y
    lda #5
    sta dg_room_w
    sta room_w
    lda #3
    sta dg_room_h
    sta room_h
    jsr draw_dungeon_room
    // Room 1 at (30,10,5,3)
    lda #30
    sta dg_room_x
    sta room_x + 1
    lda #10
    sta dg_room_y
    sta room_y + 1
    lda #5
    sta dg_room_w
    sta room_w + 1
    lda #3
    sta dg_room_h
    sta room_h + 1
    jsr draw_dungeon_room
    lda #12
    sta dg_cx1
    lda #32
    sta dg_cx2
    lda #11
    sta dg_cy1
    jsr carve_h_corridor
    lda #12
    sta stairs_up_x
    lda #11
    sta stairs_up_y
    // Call without sei (I=0); I flag must still be clear on return
    cli
    jsr verify_connectivity     // Connected → carry clear; I must stay clear
    php
    pla
    and #$04                    // I flag
    bne !t35_fail+              // I=1 means sei leaked — FAIL
    lda #$01
    sta tc_results + 34
    jmp !t35_done+
!t35_fail:
    lda #$00
    sta tc_results + 34
!t35_done:

    // ============================================================
    // Test 36: UMoria leading-edge scan stops before floor items.
    // ============================================================
    jsr fill_map_rock

    lda #20
    sta zp_player_x
    lda #20
    sta zp_player_y

    ldx #20
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda #TILE_FLOOR
    sta (zp_ptr0),y
    iny
    lda #TILE_FLOOR
    sta (zp_ptr0),y
    iny
    lda #TILE_FLOOR | FLAG_HAS_ITEM | FLAG_VISITED
    sta (zp_ptr0),y

    lda #3                      // DIR_E
    sta zp_run_dir
    jsr run_initialize
    bcc !t36_fail+
    inc zp_player_x
    jsr run_area_affect
    bcs !t36_pass+
    jmp !t36_fail+
!t36_pass:
    lda #$01
    sta tc_results + 35
    jmp !t36_done+
!t36_fail:
    lda #$00
    sta tc_results + 35
!t36_done:

    // ============================================================
    // Test 37: production runner matches UMoria's default CJS behavior.
    // ============================================================
    // Edge queries must return a boundary wall instead of wrapping coordinates.
    lda #0
    sta df_target_x
    sta df_target_y
    ldx #2                      // DIR_W
    jsr run_get_tile
    cmp #TILE_WALL_H | FLAG_VISITED
    beq !t37_edge_x_ok+
    jmp !t37_fail+
!t37_edge_x_ok:
    ldx #0                      // DIR_N
    jsr run_get_tile
    cmp #TILE_WALL_H | FLAG_VISITED
    beq !t37_edges_ok+
    jmp !t37_fail+
!t37_edges_ok:

    // Pin the translated cycle/chome tables used by every directional scan.
    ldx #11
!t37_cycle_table:
    lda run_cycle,x
    cmp run_cycle_expected,x
    beq !t37_cycle_next+
    jmp !t37_fail+
!t37_cycle_next:
    dex
    bpl !t37_cycle_table-
    ldx #7
!t37_home_table:
    lda run_home,x
    cmp run_home_expected,x
    beq !t37_home_next+
    jmp !t37_fail+
!t37_home_next:
    dex
    bpl !t37_home_table-

    // Straight east-west corridor. A doorless opening is ordinary floor in
    // UMoria and does not stop merely because it enters the leading edge.
    jsr fill_map_rock
    lda #0
    sta room_count
    sta zp_eff_blind
    lda #5
    sta zp_light_radius
    lda #20
    sta zp_player_x
    sta zp_player_y
    lda #3                      // DIR_E
    sta zp_run_dir
    ldx #20
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #18
!t37_corridor:
    lda #TILE_FLOOR
    :MapWrite_ptr0_y()
    iny
    cpy #25
    bne !t37_corridor-
    ldy #22
    lda #TILE_FLOOR
    :MapWrite_ptr0_y()
    jsr run_initialize
    bcs !t37_initialized+
    jmp !t37_fail+
!t37_initialized:
    inc zp_player_x
    jsr run_area_affect
    bcc !t37_doorway_open+
    jmp !t37_fail+
!t37_doorway_open:

    // Town entrances are production coordinate metadata over floor, but still
    // stop as visible leading-edge objects.
    lda #0
    sta zp_player_dlvl
    lda #14
    sta df_target_x
    lda #6
    sta df_target_y
    ldx #6
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #15
    lda #TILE_FLOOR | FLAG_VISITED
    :MapWrite_ptr0_y()
    ldx #3
    jsr run_classify
    bcs !t37_store_seen+
    jmp !t37_fail+
!t37_store_seen:
    lda #1
    sta zp_player_dlvl

    // Visible open-door objects stop with UMoria's run_ignore_doors=false.
    lda #20
    sta zp_player_x
    ldx #20
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #22
    lda #TILE_DOOR_OPEN | FLAG_VISITED
    :MapWrite_ptr0_y()
    lda #3
    sta zp_run_dir
    jsr run_initialize
    bcs !t37_door_initialized+
    jmp !t37_fail+
!t37_door_initialized:
    inc zp_player_x
    jsr run_area_affect
    bcs !t37_open_door_seen+
    jmp !t37_fail+
!t37_open_door_seen:

    // A live but invisible monster on displayed terrain does not stop the
    // leading-edge scan. Visibility must come from the production producer.
    jsr monster_init_table
    ldx #0
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda #1
    sta (zp_ptr0),y
    ldy #MX_X
    lda #31
    sta (zp_ptr0),y
    ldy #MX_Y
    lda #30
    sta (zp_ptr0),y
    ldy #MX_FLAGS
    lda #0
    sta (zp_ptr0),y
    ldx #30
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #31
    lda #TILE_FLOOR | FLAG_VISITED | FLAG_OCCUPIED
    :MapWrite_ptr0_y()
    lda #10
    sta zp_player_x
    sta zp_player_y
    lda #30
    sta df_target_x
    sta df_target_y
    ldx #3
    jsr run_classify
    bcc !t37_invisible_open+
    jmp !t37_fail+
!t37_invisible_open:
    cmp #1
    beq !t37_invisible_ok+
    jmp !t37_fail+
!t37_invisible_ok:

    // A newly visible live monster stops the run through the production
    // visibility refresh without corrupting the directional scan state.
    jsr monster_init_table
    ldx #0
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda #1
    sta (zp_ptr0),y
    ldy #MX_X
    lda #22
    sta (zp_ptr0),y
    ldy #MX_Y
    lda #20
    sta (zp_ptr0),y
    ldy #MX_FLAGS
    lda #0
    sta (zp_ptr0),y
    ldx #20
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #22
    lda #TILE_FLOOR | FLAG_VISITED | FLAG_OCCUPIED
    :MapWrite_ptr0_y()
    lda #20
    sta zp_player_x
    sta zp_player_y
    lda #1
    sta zp_player_dlvl
    lda #3
    sta zp_run_dir
    jsr run_initialize
    bcs !t37_monster_initialized+
    jmp !t37_fail+
!t37_monster_initialized:
    inc zp_player_x
    jsr run_area_affect
    bcs !t37_monster_seen+
    jmp !t37_fail+
!t37_monster_seen:

    // A visible monster blocks a running collision without consuming a turn.
    lda #21
    sta zp_player_x
    lda #3
    sta zp_run_dir
    lda #CMD_MOVE_E
    jsr player_try_move
    bcc !t37_visible_collision_ok+
    jmp !t37_fail+
!t37_visible_collision_ok:
    lda zp_player_x
    cmp #21
    beq !t37_visible_position_ok+
    jmp !t37_fail+
!t37_visible_position_ok:

    // The same collision while unseen ends running and consumes the action.
    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda (zp_ptr0),y
    and #~MF_VISIBLE & $ff
    sta (zp_ptr0),y
    lda #1
    sta eff_fear_timer          // Avoid combat RNG; fear still consumes a turn.
    lda #3
    sta zp_run_dir
    lda #CMD_MOVE_E
    jsr player_try_move
    bcs !t37_unseen_consumed+
    jmp !t37_fail+
!t37_unseen_consumed:
    lda player_move_relocated
    beq !t37_unseen_not_relocated+
    jmp !t37_fail+
!t37_unseen_not_relocated:
    lda zp_run_dir
    cmp #$ff
    beq !t37_unseen_run_stopped+
    jmp !t37_fail+
!t37_unseen_run_stopped:
    lda zp_player_x
    cmp #21
    beq !t37_unseen_position_ok+
    jmp !t37_fail+
!t37_unseen_position_ok:
    lda #0
    sta eff_fear_timer

    // Blind running skips the area-affect scan, including visible objects.
    lda #1
    sta zp_eff_blind
    jsr run_area_affect
    bcc !t37_blind_ignored+
    jmp !t37_fail+
!t37_blind_ignored:
    lda #0
    sta zp_eff_blind

    // An open-area run continues while its wall/open topology is unchanged.
    jsr fill_map_rock
    lda #1
    sta room_count
    lda #18
    sta room_x
    sta room_y
    sta dg_room_x
    sta dg_room_y
    lda #5
    sta room_w
    sta room_h
    sta dg_room_w
    sta dg_room_h
    jsr draw_dungeon_room
    lda #20
    sta zp_player_x
    sta zp_player_y
    lda #3
    sta zp_run_dir
    jsr run_initialize
    bcs !t37_room_initialized+
    jmp !t37_fail+
!t37_room_initialized:
    inc zp_player_x
    jsr run_area_affect
    bcc !t37_room_ok+
    jmp !t37_fail+
!t37_room_ok:

    // In open-area mode, a newly-open square on a previously closed side is
    // the doorway boundary and stops the run.
    lda #(RUNF_OPEN | RUNF_BREAK_LEFT)
    sta run_flags
    lda #3
    sta run_prev_dir
    lda #21
    sta zp_player_x
    lda #20
    sta zp_player_y
    ldx #19
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #22
    lda #TILE_FLOOR
    :MapWrite_ptr0_y()
    jsr run_area_affect
    bcs !t37_open_break_stops+
    jmp !t37_fail+
!t37_open_break_stops:

    // End-to-end doorway regression: running east along a room's north wall
    // continues beside solid wall, then stops when its doorless opening first
    // enters the newly-adjacent left-side scan.
    jsr fill_map_rock
    lda #0
    sta room_count
    sta zp_eff_blind
    lda #5
    sta zp_light_radius
    ldx #11
!t37_mouth_row:
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #9
!t37_mouth_col:
    lda #TILE_FLOOR
    :MapWrite_ptr0_y()
    iny
    cpy #20
    bne !t37_mouth_col-
    inx
    cpx #14
    bne !t37_mouth_row-
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #14
    lda #TILE_FLOOR
    :MapWrite_ptr0_y()
    lda #10
    sta zp_player_x
    lda #11
    sta zp_player_y
    lda #3
    sta zp_run_dir
    jsr run_initialize
    bcs !t37_mouth_initialized+
    jmp !t37_fail+
!t37_mouth_initialized:
    inc zp_player_x
    jsr run_area_affect
    bcc !t37_mouth_step2+
    jmp !t37_fail+
!t37_mouth_step2:
    inc zp_player_x
    jsr run_area_affect
    bcc !t37_mouth_step3+
    jmp !t37_fail+
!t37_mouth_step3:
    inc zp_player_x
    jsr run_area_affect
    bcs !t37_mouth_stopped+
    jmp !t37_fail+
!t37_mouth_stopped:
    lda zp_player_x
    cmp #13
    beq !t37_mouth_ok+
    jmp !t37_fail+
!t37_mouth_ok:

    // Direction zero is a valid corridor choice, not the old zero sentinel.
    jsr fill_map_rock
    lda #5
    sta zp_light_radius
    lda #0
    sta run_flags
    sta zp_eff_blind
    sta run_prev_dir             // Previous direction north.
    lda #20
    sta zp_player_x
    sta zp_player_y
    ldx #19
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda #TILE_FLOOR
    :MapWrite_ptr0_y()
    jsr run_area_affect
    bcc !t37_north_found+
    jmp !t37_fail+
!t37_north_found:
    lda zp_run_dir
    beq !t37_north_ok+           // Must turn DIR_N.
    jmp !t37_fail+
!t37_north_ok:

    // UMoria default run_cut_corners=true: two adjacent choices whose two
    // far squares are known walls take the diagonal choice.
    jsr fill_map_rock
    lda #5
    sta zp_light_radius
    lda #0
    sta run_flags
    lda #3
    sta run_prev_dir
    lda #20
    sta zp_player_x
    sta zp_player_y
    ldx #20
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #21
    lda #TILE_FLOOR
    :MapWrite_ptr0_y()
    ldx #19
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #21
    lda #TILE_FLOOR
    :MapWrite_ptr0_y()
    jsr run_area_affect
    bcc !t37_known_corner_continues+
    jmp !t37_fail+
!t37_known_corner_continues:
    lda zp_run_dir
    cmp #5                      // DIR_NE
    beq !t37_known_corner_dir+
    jmp !t37_fail+
!t37_known_corner_dir:
    lda run_prev_dir
    cmp #5
    beq !t37_known_corner_ok+
    jmp !t37_fail+
!t37_known_corner_ok:

    // UMoria default run_examine_corners=true: when the two far squares are
    // unseen, enter the straight option and retain the diagonal previous dir.
    lda #1
    sta zp_light_radius
    lda #0
    sta run_flags
    lda #3
    sta run_prev_dir
    jsr run_area_affect
    bcc !t37_potential_continues+
    jmp !t37_fail+
!t37_potential_continues:
    lda zp_run_dir
    cmp #3                      // DIR_E
    beq !t37_potential_dir+
    jmp !t37_fail+
!t37_potential_dir:
    lda run_prev_dir
    cmp #5                      // Pretend the diagonal was taken.
    beq !t37_potential_ok+
    jmp !t37_fail+
!t37_potential_ok:

    lda #$01
    sta tc_results + 36
    jmp !t37_done+
!t37_fail:
    lda #$00
    sta tc_results + 36
!t37_done:

    // ============================================================
    // Test 38: lethal rockfall trap clamps HP and records source; the
    // trap becomes rubble (VMS place_rubble, Umoria trapRockfall)
    // ============================================================
    lda #1
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    lda #0
    sta zp_player_hp_hi
    sta player_data + PL_HP_HI
    sta zp_game_flags
    sta zp_msg_flags
    sta zp_death_source
    lda #4
    sta $c6
    lda #$20
    sta $0277
    sta $0278
    sta $0279
    sta $027a

    ldx #1
    stx trap_count
    lda #T38_TRAP_X             // T38_TRAP_Y is the same square's row
    sta trap_x
    sta trap_y
    dex
    jsr trap_do_rockfall

    lda zp_player_hp_lo
    bne !t38_fail+
    lda zp_player_hp_hi
    bne !t38_fail+
    lda player_data + PL_HP_LO
    bne !t38_fail+
    lda player_data + PL_HP_HI
    bne !t38_fail+
    lda zp_game_flags
    and #$01
    beq !t38_fail+
    lda zp_death_source
    cmp #DEATH_TRAP_ROCKFALL
    bne !t38_fail+
    ldy #0
!t38_name_loop:
    lda creature_name_buf,y
    cmp t38_rockfall_name,y
    bne !t38_fail+
    lda t38_rockfall_name,y
    beq !t38_name_done+
    iny
    jmp !t38_name_loop-
!t38_name_done:
    lda trap_count
    bne !t38_fail+
    ldx #T38_TRAP_X
    ldy #T38_TRAP_Y
    jsr map_get_tile
    and #TILE_TYPE_MASK
    cmp #TILE_RUBBLE
    bne !t38_fail+
    lda #$01
    sta tc_results + 37
    jmp !t38_done+
!t38_fail:
    lda #$00
    sta tc_results + 37
!t38_done:

    // ============================================================
    // Test 39: non-lethal trap damage does not overwrite death source
    // ============================================================
    lda #50
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    lda #0
    sta zp_player_hp_hi
    sta player_data + PL_HP_HI
    sta zp_game_flags
    sta zp_msg_flags
    lda #$33
    sta zp_death_source
    lda #4
    sta $c6
    lda #$20
    sta $0277
    sta $0278
    sta $0279
    sta $027a

    jsr trap_do_arrow

    lda zp_game_flags
    and #$01
    bne !t39_fail+
    lda zp_player_hp_hi
    bne !t39_fail+
    lda zp_player_hp_lo
    beq !t39_fail+
    lda zp_death_source
    cmp #$33
    bne !t39_fail+
    lda #$01
    sta tc_results + 38
    jmp !t39_done+
!t39_fail:
    lda #$00
    sta tc_results + 38
!t39_done:

    // ============================================================
    // Test 40: the initial running step enters a known trap tile
    // ============================================================
    jsr fill_map_rock

    // Straight north-south corridor at x=27, y=29..31.
    ldx #29
!t40_corridor_rows:
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #27
    lda #TILE_FLOOR
    sta (zp_ptr0),y
    inx
    cpx #32
    bne !t40_corridor_rows-

    // Revealed trap directly south at (27,31), matching SHIFT+J running.
    ldx #31
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #27
    lda #TILE_TRAP | FLAG_VISITED
    sta (zp_ptr0),y

    lda #27
    sta zp_player_x
    lda #30
    sta zp_player_y
    lda #1                      // DIR_S
    sta zp_run_dir

    lda #CMD_MOVE_S
    jsr player_try_move
    bcc !t40_fail+
    lda zp_player_x
    cmp #27
    bne !t40_fail+
    lda zp_player_y
    cmp #31
    bne !t40_fail+
!t40_pass:
    lda #$01
    sta tc_results + 39
    jmp !t40_done+
!t40_fail:
    lda #$00
    sta tc_results + 39
!t40_done:

    // ============================================================
    // Test 41: disarm ability uses Umoria trap-command formula
    // Human warrior, DEX 18, INT 18, level 1:
    // (class 25 + race 0 + dex_adj 4 + 2) * dex_adj 4 + int_adj 3 = 127.
    // ============================================================
    lda #0
    sta player_data + PL_RACE
    sta player_data + PL_CLASS
    sta zp_eff_confuse
    sta zp_eff_blind
    lda #1
    sta player_data + PL_LEVEL
    sta zp_player_lvl
    sta zp_light_radius
    lda #18
    sta player_data + PL_DEX_CUR
    sta player_data + PL_INT_CUR

    jsr player_disarm_get_effective_chance
    cmp #127
    bne !t41_fail+
    lda #$01
    sta tc_results + 40
    jmp !t41_done+
!t41_fail:
    lda #$00
    sta tc_results + 40
!t41_done:

    // ============================================================
    // Test 42: Umoria floor-trap threshold conversion is not off by one.
    // total 5 vs open-pit difficulty 5 gives threshold 99, not 100.
    // ============================================================
    lda #5
    ldx #TRAP_OPEN_PIT
    jsr disarm_calc_success_threshold
    cmp #99
    bne !t42_fail+
    lda #$01
    sta tc_results + 41
    jmp !t42_done+
!t42_fail:
    lda #$00
    sta tc_results + 41
!t42_done:

    // ============================================================
    // Test 43: Umoria bad-fail rule always sets off the trap at total <= 5.
    // ============================================================
    lda #5
    jsr disarm_roll_bad_fail
    bcc !t43_fail+
    lda #$01
    sta tc_results + 42
    jmp !t43_done+
!t43_fail:
    lda #$00
    sta tc_results + 42
!t43_done:

    // ==========================================
    // Test 44: room-chain tunnel may stop at an existing connected corridor.
    // The corrected upstream direction starts at the new room and targets the
    // previous connected room, so an early stop still attaches the new room.
    // ==========================================
    jsr fill_map_rock

    lda #2
    sta room_count

    // Room 0 at (10,10), center (12,11)
    lda #10
    sta room_x
    sta room_y
    sta dg_room_x
    sta dg_room_y
    lda #5
    sta room_w
    sta dg_room_w
    lda #3
    sta room_h
    sta dg_room_h
    jsr draw_dungeon_room

    // Room 1 at (50,10), center (52,11)
    lda #50
    sta room_x + 1
    sta dg_room_x
    lda #10
    sta room_y + 1
    sta dg_room_y
    lda #5
    sta room_w + 1
    sta dg_room_w
    lda #3
    sta room_h + 1
    sta dg_room_h
    jsr draw_dungeon_room

    // Existing connected corridor from room 0 toward the new room.
    ldx #11
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #13
    lda #DGEN_CORR
!t44_seed_corr:
    sta (zp_ptr0),y
    iny
    cpy #23
    bne !t44_seed_corr-

    lda #52
    sta dg_cx1
    lda #11
    sta dg_cy1
    lda #12
    sta dg_cx2
    lda #11
    sta dg_cy2
    jsr carve_staged_tunnel
    jsr materialize_staged_tunnel

    lda #12
    sta stairs_up_x
    lda #11
    sta stairs_up_y
    jsr verify_connectivity
    bcs !t44_fail+

    lda #$01
    sta tc_results + 43
    jmp !t44_done+
!t44_fail:
    lda #$00
    sta tc_results + 43
!t44_done:

    // ==========================================
    // Test 45: adversarial east/west tunnel steps terminate at UMoria's
    // 2,000-iteration guard instead of wrapping forever.
    // ==========================================
    ldx #20
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda #DGEN_TUNNEL
    sta (zp_ptr0),y
    iny
    sta (zp_ptr0),y
    lda #20
    sta dg_cx1
    sta dg_cy1
    lda #30
    sta dg_cx2
    lda #20
    sta dg_cy2
    lda #1
    sta dg_test_tunnel_oscillate
    jsr carve_staged_tunnel
    lda #0
    sta dg_test_tunnel_oscillate
    lda dg_tun_count_hi
    cmp #>(DUN_TUNNEL_MAX_STEPS + 1)
    bne !t45_fail+
    lda dg_tun_count_lo
    cmp #<(DUN_TUNNEL_MAX_STEPS + 1)
    bne !t45_fail+
    lda dg_scan_row_start
    cmp #19
    bne !t45_fail+
    lda dg_scan_row_end
    cmp #21
    bne !t45_fail+

    lda #$01
    sta tc_results + 44
    jmp !t45_done+
!t45_fail:
    lda #$00
    sta tc_results + 44
!t45_done:

    // ============================================================
    // Test 46: door_try_close closes an unoccupied open door
    // (baseline regression for the occupied-check change)
    // ============================================================
    jsr fill_map_rock
    ldx #20
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #30
    lda #TILE_DOOR_OPEN
    sta (zp_ptr0),y
    lda #30
    sta df_target_x
    lda #20
    sta df_target_y

    jsr door_try_close
    bcc !t46_fail+
    ldx #20
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #30
    lda (zp_ptr0),y
    cmp #TILE_DOOR_CLOSED
    bne !t46_fail+
    lda #$01
    sta tc_results + 45
    jmp !t46_done+
!t46_fail:
    lda #$00
    sta tc_results + 45
!t46_done:

    // ============================================================
    // Test 47: door_try_close refuses on a live-occupied open door
    // (VMS closeobject / Umoria playerCloseDoor: monster blocks, turn
    // still consumed, tile unchanged)
    // ============================================================
    ldx #21
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #30
    lda #TILE_DOOR_OPEN | FLAG_OCCUPIED
    sta (zp_ptr0),y
    lda #30
    sta df_target_x
    lda #21
    sta df_target_y
    lda #30
    ldy #21
    jsr td_spawn0

    // Pin the refusal message content: seed cmb_type with a different
    // creature (stale-combat-type regression — the refusal must name the
    // monster in the doorway, not the last creature fought). Capture
    // creature 1's name first; message composition may reuse the shared
    // creature_name_buf.
    ldx #1
    jsr creature_get_name
    sta zp_ptr1
    sty zp_ptr1_hi
    ldy #0
!t47_name_copy:
    lda (zp_ptr1),y
    sta td_name_buf,y
    beq !t47_name_copied+
    iny
    jmp !t47_name_copy-
!t47_name_copied:
    lda #2
    sta cmb_type

    jsr door_try_close
    bcc !t47_fail+           // Refusal still consumes the turn
    ldx #21
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #30
    lda (zp_ptr0),y
    cmp #TILE_DOOR_OPEN | FLAG_OCCUPIED
    bne !t47_fail+
    lda cmb_type
    cmp #1                   // Type re-resolved from the blocking slot
    bne !t47_fail+
    lda #<td_name_buf
    sta zp_ptr1
    lda #>td_name_buf
    sta zp_ptr1_hi
    jsr td_buf_contains      // combat_msg_buf must name creature 1
    bcc !t47_fail+
    lda #$01
    sta tc_results + 46
    jmp !t47_done+
!t47_fail:
    lda #$00
    sta tc_results + 46
!t47_done:
    jsr td_clear0

    // ============================================================
    // Test 48: door_try_close repairs a stale FLAG_OCCUPIED and closes
    // ============================================================
    ldx #22
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #30
    lda #TILE_DOOR_OPEN | FLAG_OCCUPIED
    sta (zp_ptr0),y
    lda #30
    sta df_target_x
    lda #22
    sta df_target_y

    jsr door_try_close
    bcc !t48_fail+
    ldx #22
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #30
    lda (zp_ptr0),y
    cmp #TILE_DOOR_CLOSED
    bne !t48_fail+
    lda #$01
    sta tc_results + 47
    jmp !t48_done+
!t48_fail:
    lda #$00
    sta tc_results + 47
!t48_done:

    // ============================================================
    // Test 49: bump into a closed door holding a live monster routes
    // to player_attack_monster (VMS move_char: creature check precedes
    // door handling)
    // ============================================================
    jsr fill_map_rock
    ldx #25
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #40
    lda #TILE_FLOOR
    sta (zp_ptr0),y
    ldx #24
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #40
    lda #TILE_DOOR_CLOSED | FLAG_OCCUPIED
    sta (zp_ptr0),y
    lda #40
    sta zp_player_x
    lda #25
    sta zp_player_y
    lda #$ff
    sta zp_run_dir
    lda #0
    sta zp_eff_confuse
    sta eff_fear_timer
    sta test_pam_calls
    lda #40
    ldy #24
    jsr td_spawn0
    jsr td_patch_pam

    lda #CMD_MOVE_N
    jsr player_try_move
    php
    pla
    sta test_t49_flags
    jsr td_restore_pam
    jsr td_clear0

    lda test_t49_flags
    and #$01                // Carry: turn consumed
    beq !t49_fail+
    lda test_pam_calls
    cmp #1
    bne !t49_fail+
    lda test_pam_x
    cmp #40
    bne !t49_fail+
    lda test_pam_y
    cmp #24
    bne !t49_fail+
    lda #$01
    sta tc_results + 48
    jmp !t49_done+
!t49_fail:
    lda #$00
    sta tc_results + 48
!t49_done:

    // ============================================================
    // Test 50: bump into an unoccupied closed door stays blocked
    // ============================================================
    lda #0
    sta test_pam_calls
    jsr td_patch_pam

    lda #CMD_MOVE_N
    jsr player_try_move
    php
    pla
    sta test_t49_flags
    jsr td_restore_pam

    lda test_t49_flags
    and #$01
    bne !t50_fail+          // Blocked: carry must be clear
    lda test_pam_calls
    bne !t50_fail+          // No attack routed
    lda zp_player_x
    cmp #40
    bne !t50_fail+
    lda zp_player_y
    cmp #25
    bne !t50_fail+
    lda #$01
    sta tc_results + 49
    jmp !t50_done+
!t50_fail:
    lda #$00
    sta tc_results + 49
!t50_done:

    // ============================================================
    // Test 51: bump onto occupied ordinary floor still attacks
    // (regression for the occupied-before-walkability reorder)
    // ============================================================
    ldx #24
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #40
    lda #TILE_FLOOR | FLAG_OCCUPIED
    sta (zp_ptr0),y
    lda #0
    sta test_pam_calls
    lda #40
    ldy #24
    jsr td_spawn0
    jsr td_patch_pam

    lda #CMD_MOVE_N
    jsr player_try_move
    php
    pla
    sta test_t49_flags
    jsr td_restore_pam
    jsr td_clear0

    lda test_t49_flags
    and #$01
    beq !t51_fail+
    lda test_pam_calls
    cmp #1
    bne !t51_fail+
    lda test_pam_x
    cmp #40
    bne !t51_fail+
    lda test_pam_y
    cmp #24
    bne !t51_fail+
    lda #$01
    sta tc_results + 50
    jmp !t51_done+
!t51_fail:
    lda #$00
    sta tc_results + 50
!t51_done:

    // ============================================================
    // Test 52: place_secrets' door-state tail rolls upstream
    // locked/stuck classes for leftover closed doors; converted secret
    // doors carry no state.
    // Full-map order after conversion: (10,10) locked 11; (20,10)
    // converted to secret; (30,10) stuck mag 13 ($8d); (40,10) plain.
    // ============================================================
    jsr fill_map_rock
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #10
    lda #TILE_DOOR_CLOSED
    sta (zp_ptr0),y
    ldy #20
    sta (zp_ptr0),y
    ldy #30
    sta (zp_ptr0),y
    ldy #40
    sta (zp_ptr0),y
    lda #3
    sta zp_player_dlvl
    lda #0
    sta door_state_count
    sta test_rng_idx
    // Script: secrets pick 1 conversion of door idx 1; state rolls produce
    // locked(0) = 11, stuck(62) = $8d, and plain(80).
    lda #0
    sta test_rng_script
    lda #1
    sta test_rng_script + 1
    lda #0
    sta test_rng_script + 2
    lda #62
    sta test_rng_script + 3
    lda #80
    sta test_rng_script + 4
    jsr td_patch_rng
    jsr place_secrets
    jsr td_restore_rng

    lda door_state_count
    cmp #2
    bne !t52_fail+
    lda door_state_x
    cmp #10
    bne !t52_fail+
    lda door_state_val
    cmp #11
    bne !t52_fail+
    lda door_state_x + 1
    cmp #30
    bne !t52_fail+
    lda door_state_val + 1
    cmp #$8d
    bne !t52_fail+
    // Converted door became secret and carries no state
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    cmp #TILE_SECRET
    bne !t52_fail+
    // Plain door stayed closed with no entry
    ldy #40
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    cmp #TILE_DOOR_CLOSED
    bne !t52_fail+
    lda #$01
    sta tc_results + 51
    jmp !t52_done+
!t52_fail:
    lda #$00
    sta tc_results + 51
!t52_done:

    // ============================================================
    // Test 53: generated door-state entries point at closed-door tiles
    // with upstream value ranges (locked 11..20, stuck $8b..$94).
    // ============================================================
    lda #2
    sta zp_player_dlvl
    lda #0
    sta level_entry_dir
    jsr dungeon_generate

    ldx #0
!t53_loop:
    cpx door_state_count
    bcs !t53_pass+
    stx td_t53_idx
    lda door_state_y,x
    tax
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldx td_t53_idx
    ldy door_state_x,x
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    cmp #TILE_DOOR_CLOSED
    bne !t53_fail+
    lda door_state_val,x
    beq !t53_fail+              // plain doors have no entry
    bmi !t53_neg+
    cmp #11
    bcc !t53_fail+
    cmp #21
    bcs !t53_fail+
    jmp !t53_next+
!t53_neg:
    and #$7f                    // stuck magnitude
    cmp #11
    bcc !t53_fail+
    cmp #21
    bcs !t53_fail+
!t53_next:
    inx
    jmp !t53_loop-
!t53_pass:
    lda #$01
    sta tc_results + 52
    jmp !t53_done+
!t53_fail:
    lda #$00
    sta tc_results + 52
!t53_done:

    // ============================================================
    // Test 54: opening a locked door picks the lock (skill - lock >
    // randint(100)), opens in the same turn, clears state, +1 XP.
    // Human warrior DEX/INT 18 level 1: disarm skill = 127 (t41).
    // ============================================================
    jsr fill_map_rock
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #10
    lda #TILE_DOOR_CLOSED
    sta (zp_ptr0),y
    lda #10
    sta df_target_x
    lda #10
    sta df_target_y
    // Locked, difficulty 12
    lda #1
    sta door_state_count
    lda #10
    sta door_state_x
    sta door_state_y
    lda #12
    sta door_state_val
    // Disarm-capable stats (skill 127)
    lda #0
    sta player_data + PL_RACE
    sta player_data + PL_CLASS
    sta zp_eff_confuse
    sta player_data + PL_XP_0
    sta player_data + PL_XP_1
    sta player_data + PL_XP_2
    lda #1
    sta player_data + PL_LEVEL
    sta zp_player_lvl
    lda #18
    sta player_data + PL_DEX_CUR
    sta player_data + PL_INT_CUR
    // rng: pick roll 5 → 6 < 127-12 → success
    lda #0
    sta test_rng_idx
    lda #5
    sta test_rng_script
    // Two messages print (picked + opened); stuff keys for the -more- prompt
    lda #2
    sta $c6
    lda #$20
    sta $0277
    sta $0278
    jsr td_patch_rng
    jsr door_try_open
    jsr td_restore_rng
    bcc !t54_fail+
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #10
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    cmp #TILE_DOOR_OPEN
    bne !t54_fail+
    lda door_state_count
    bne !t54_fail+              // Entry removed
    lda player_data + PL_XP_0
    cmp #1
    bne !t54_fail+
    lda player_data + PL_XP_1
    ora player_data + PL_XP_2
    bne !t54_fail+
    lda #$01
    sta tc_results + 53
    jmp !t54_done+
!t54_fail:
    lda #$00
    sta tc_results + 53
!t54_done:

    // ============================================================
    // Test 55: failed pick leaves the door closed and locked
    // (roll 114 → 115 >= 127-12 fails by one), turn consumed.
    // ============================================================
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #10
    lda #TILE_DOOR_CLOSED
    sta (zp_ptr0),y
    lda #1
    sta door_state_count
    lda #10
    sta door_state_x
    sta door_state_y
    lda #12
    sta door_state_val
    lda #0
    sta test_rng_idx
    lda #114
    sta test_rng_script
    lda #2
    sta $c6
    lda #$20
    sta $0277
    sta $0278
    jsr td_patch_rng
    jsr door_try_open
    jsr td_restore_rng
    bcc !t55_fail+              // Refusal still consumes the turn
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #10
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    cmp #TILE_DOOR_CLOSED
    bne !t55_fail+
    lda door_state_count
    cmp #1
    bne !t55_fail+
    lda door_state_val
    cmp #12
    bne !t55_fail+
    lda #$01
    sta tc_results + 54
    jmp !t55_done+
!t55_fail:
    lda #$00
    sta tc_results + 54
!t55_done:

    // ============================================================
    // Test 56: confused players cannot pick locks (turn consumed,
    // door and state unchanged)
    // ============================================================
    lda #1
    sta zp_eff_confuse
    lda #2
    sta $c6
    lda #$20
    sta $0277
    sta $0278
    jsr door_try_open
    bcc !t56_fail+
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #10
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    cmp #TILE_DOOR_CLOSED
    bne !t56_fail+
    lda door_state_count
    cmp #1
    bne !t56_fail+
    lda #$01
    sta tc_results + 55
    jmp !t56_done+
!t56_fail:
    lda #$00
    sta tc_results + 55
!t56_done:
    lda #0
    sta zp_eff_confuse


    // ============================================================
    // Test 57: stuck door cannot be opened (message, turn consumed,
    // tile and state unchanged)
    // ============================================================
    lda #1
    sta door_state_count
    lda #10
    sta door_state_x
    sta door_state_y
    lda #$80 | 15
    sta door_state_val          // Stuck, magnitude 15
    lda #2
    sta $c6
    lda #$20
    sta $0277
    sta $0278
    jsr door_try_open
    bcc !t57_fail+
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #10
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    cmp #TILE_DOOR_CLOSED
    bne !t57_fail+
    lda door_state_val
    cmp #$80 | 15
    bne !t57_fail+
    lda #$01
    sta tc_results + 56
    jmp !t57_done+
!t57_fail:
    lda #$00
    sta tc_results + 56
!t57_done:

    // ============================================================
    // Test 58: closing a broken door (state 1 on an open tile) is
    // refused, turn consumed, tile and state unchanged
    // ============================================================
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #10
    lda #TILE_DOOR_OPEN
    sta (zp_ptr0),y
    lda #1
    sta door_state_count
    lda #10
    sta door_state_x
    sta door_state_y
    lda #1
    sta door_state_val
    lda #2
    sta $c6
    lda #$20
    sta $0277
    sta $0278
    jsr door_try_close
    bcc !t58_fail+              // Refusal still consumes the turn
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #10
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    cmp #TILE_DOOR_OPEN
    bne !t58_fail+
    lda door_state_val
    cmp #1
    bne !t58_fail+
    lda #$01
    sta tc_results + 57
    jmp !t58_done+
!t58_fail:
    lda #$00
    sta tc_results + 57
!t58_done:
    lda #0
    sta door_state_count

    // ============================================================
    // Test 59: jam a plain closed door with spikes -> stuck mag 20,
    // spike qty decremented, turn consumed, tile unchanged.
    // ============================================================
    jsr fill_map_rock
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #10
    lda #TILE_DOOR_CLOSED
    sta (zp_ptr0),y
    lda #10
    sta df_target_x
    sta df_target_y
    lda #0
    sta door_state_count
    // Two spikes in carried slot 0
    lda #ITEM_SLOT_IRON_SPIKE
    sta inv_item_id
    lda #2
    sta inv_qty
    lda #2
    sta $c6
    lda #$20
    sta $0277
    sta $0278
    jsr door_jam_at_target
    bcc !t59_fail+              // Jam consumes the turn
    lda door_state_count
    cmp #1
    bne !t59_fail+
    lda door_state_val
    cmp #$80 | 20
    bne !t59_fail+
    lda inv_qty
    cmp #1
    bne !t59_fail+
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #10
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    cmp #TILE_DOOR_CLOSED
    bne !t59_fail+
    lda #$01
    sta tc_results + 58
    jmp !t59_done+
!t59_fail:
    lda #$00
    sta tc_results + 58
!t59_done:

    // ============================================================
    // Test 60: jam a locked door (difficulty 15) -> stuck mag 35;
    // the last spike's slot is removed (compacts to empty).
    // ============================================================
    lda #1
    sta door_state_count
    lda #10
    sta door_state_x
    sta door_state_y
    lda #15
    sta door_state_val          // Locked 15
    lda #ITEM_SLOT_IRON_SPIKE
    sta inv_item_id
    lda #1
    sta inv_qty                 // Last spike
    lda #FI_EMPTY
    sta inv_item_id + 1
    lda #2
    sta $c6
    lda #$20
    sta $0277
    sta $0278
    jsr door_jam_at_target
    bcc !t60_fail+
    lda door_state_val
    cmp #$80 | 35
    bne !t60_fail+
    lda inv_item_id
    cmp #FI_EMPTY
    bne !t60_fail+
    lda #$01
    sta tc_results + 59
    jmp !t60_done+
!t60_fail:
    lda #$00
    sta tc_results + 59
!t60_done:

    // ============================================================
    // Test 61: jam with no spikes -> turn consumed, no state change
    // ============================================================
    lda #0
    sta door_state_count
    lda #FI_EMPTY
    sta inv_item_id
    lda #2
    sta $c6
    lda #$20
    sta $0277
    sta $0278
    jsr door_jam_at_target
    bcc !t61_fail+              // No-spike refusal consumes the turn
    lda door_state_count
    bne !t61_fail+
    lda #$01
    sta tc_results + 60
    jmp !t61_done+
!t61_fail:
    lda #$00
    sta tc_results + 60
!t61_done:

    // ============================================================
    // Test 62: jam an open door -> free turn, nothing changes
    // ============================================================
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #10
    lda #TILE_DOOR_OPEN
    sta (zp_ptr0),y
    lda #0
    sta door_state_count
    lda #2
    sta $c6
    lda #$20
    sta $0277
    sta $0278
    jsr door_jam_at_target
    bcs !t62_fail+              // Must-close-first is a free turn
    lda door_state_count
    bne !t62_fail+
    lda #$01
    sta tc_results + 61
    jmp !t62_done+
!t62_fail:
    lda #$00
    sta tc_results + 61
!t62_done:
    lda #0
    sta door_state_count

    // ============================================================
    // Test 63: lock pick with hopeless skill (skill <= lock) fails
    // without consuming the RNG roll. Regression: the pick check used
    // an unsigned compare after skill - lock, so a borrow wrapped to a
    // large unsigned threshold and weak characters ALWAYS picked hard
    // locks (inverted odds + repeatable +1 XP).
    // ============================================================
    // Half-Troll mage, DEX 3 / INT 3, level 1: disarm skill saturates
    // negative (dex bonus -8 x base), hopelessly below any lock (11-20).
    lda #7                  // Half-Troll
    sta player_data + PL_RACE
    lda #1                  // Mage
    sta player_data + PL_CLASS
    lda #3
    sta player_data + PL_DEX_CUR
    sta player_data + PL_INT_CUR
    lda #1
    sta player_data + PL_LEVEL
    sta zp_player_lvl
    sta zp_light_radius
    lda #0
    sta zp_eff_confuse
    sta zp_eff_blind
    jsr player_disarm_get_effective_chance
    bmi !t63_premise_ok+        // Negative skill: hopeless as required
    cmp #15
    bcc !t63_premise_ok+        // Below the lock: hopeless as required
    jmp !t63_fail+              // Premise broken; adjust the fixture
!t63_premise_ok:
    lda #15
    sta df_found                // Lock difficulty 15
    lda #0
    sta test_rng_idx
    lda #50
    sta test_rng_script         // Would succeed vs a wrapped threshold
    jsr td_patch_rng
    jsr door_pick_roll
    jsr td_restore_rng
    bcs !t63_fail+              // Hopeless pick must fail
    lda test_rng_idx
    bne !t63_fail+              // Guard must fail before spending the roll
    lda #$01
    sta tc_results + 62
    jmp !t63_done+
!t63_fail:
    lda #$00
    sta tc_results + 62
!t63_done:

    // ============================================================
    // Test 64: jam a plain door with a FULL state table (16 entries)
    // -> turn consumed, spike PRESERVED, no state written.
    // Regression: door_state_set_at drops new entries when the table
    // is full; the jam path used to consume the spike and print
    // "You jam the door with a spike." regardless.
    // ============================================================
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #10
    lda #TILE_DOOR_CLOSED
    sta (zp_ptr0),y
    // Fill all 16 entries with a far coordinate so no stale entry from
    // earlier tests aliases the target (10,10).
    ldx #MAX_DOOR_STATES - 1
    lda #63
!t64_fx:
    sta door_state_x,x
    dex
    bpl !t64_fx-
    ldx #MAX_DOOR_STATES - 1
    lda #21
!t64_fy:
    sta door_state_y,x
    dex
    bpl !t64_fy-
    lda #MAX_DOOR_STATES
    sta door_state_count
    lda #10
    sta df_target_x
    sta df_target_y
    lda #ITEM_SLOT_IRON_SPIKE
    sta inv_item_id
    lda #1
    sta inv_qty
    lda #2
    sta $c6
    lda #$20
    sta $0277
    sta $0278
    jsr door_jam_at_target
    bcc !t64_fail+              // Attempt consumes the turn
    lda door_state_count
    cmp #MAX_DOOR_STATES
    bne !t64_fail+
    lda inv_qty                 // Spike preserved
    cmp #1
    bne !t64_fail+
    lda inv_item_id
    cmp #ITEM_SLOT_IRON_SPIKE
    bne !t64_fail+
    lda #$01
    sta tc_results + 63
    jmp !t64_done+
!t64_fail:
    lda #$00
    sta tc_results + 63
!t64_done:

    // ============================================================
    // Test 65: place_secrets rolls EVERY leftover closed door, not
    // just the bounded secret-selection list (DGN-015). 36 doors, 1
    // secret conversion, 32 plain rolls then 3 locked rolls scripted:
    // the old MAX_DOOR_SCAN path would never see the last 4 doors;
    // the accepted full-map pass lands 3 locked entries.
    // ============================================================
    jsr fill_map_rock
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    lda #TILE_DOOR_CLOSED
    ldy #2
!t65_place:
    sta (zp_ptr0),y           // 36 doors: (2..37, 10)
    iny
    cpy #38
    bcc !t65_place-
    lda #3
    sta zp_player_dlvl
    lda #0
    sta door_state_count
    sta test_rng_idx
    sta test_rng_script       // 1 secret conversion
    sta test_rng_script + 1   // convert door idx 0 -> (2,10)
    ldx #31
    lda #30
!t65_script_plain:
    sta test_rng_script + 2,x // script[2..33]: plain rolls
    dex
    bpl !t65_script_plain-
    lda #0
    sta test_rng_script + 34  // script[34..36]: locked, mag 11
    sta test_rng_script + 35
    sta test_rng_script + 36
    jsr td_patch_rng
    jsr place_secrets
    jsr td_restore_rng

    lda door_state_count
    cmp #3
    bne !t65_fail+
    lda door_state_val
    cmp #11
    bne !t65_fail+
    lda door_state_val + 1
    cmp #11
    bne !t65_fail+
    lda door_state_val + 2
    cmp #11
    bne !t65_fail+
    // Full-map order after converting (2,10): the 3 locked rolls land
    // on the last three remaining doors, (35..37,10).
    lda door_state_x
    cmp #35
    bne !t65_fail+
    lda test_rng_idx
    cmp #37                     // 2 selection + all 35 door rolls
    bne !t65_fail+
    lda #$01
    sta tc_results + 64
    jmp !t65_done+
!t65_fail:
    lda #$00
    sta tc_results + 64
!t65_done:

    // ============================================================
    // Test 66: successfully tunneling a tracked closed door removes
    // its state entry when the tile becomes floor.
    // ============================================================
    jsr monster_init_table
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #10
    lda #TILE_DOOR_CLOSED
    sta (zp_ptr0),y
    lda #1
    sta door_state_count
    lda #10
    sta door_state_x
    sta door_state_y
    lda #15
    sta door_state_val
    lda #10
    sta df_target_x
    sta df_target_y
    lda #0
    sta vis_room_revealed
    sta test_rng_idx
    sta test_rng_script          // resistance roll 0 -> granite resistance 16
    jsr td_patch_rng
    jsr player_tunnel_resolved_target
    php
    jsr td_restore_rng
    plp
    bcc !t66_fail+               // Successful tunneling consumes the turn
    lda door_state_count
    bne !t66_fail+
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #10
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    bne !t66_fail+               // TILE_FLOOR
    lda vis_room_revealed
    cmp #1
    bne !t66_fail+
    lda #$01
    sta tc_results + 65
    jmp !t66_done+
!t66_fail:
    lda #$00
    sta tc_results + 65
!t66_done:

    // ============================================================
    // Test 67: rockfall rolls 2d6, as VMS ('2d6', values.inc "some loose
    // rock") and Umoria ({2, 6}): forty traps from 200 HP each take 2-12.
    // Under the old 2d8, forty rolls all at most 12 has odds ~1 in 40,000.
    // ============================================================
    lda #40
    sta t67_trials
!t67_loop:
    lda #200
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    lda #0
    sta zp_player_hp_hi
    sta player_data + PL_HP_HI
    sta zp_game_flags
    sta zp_msg_flags
    lda #4
    sta $c6
    lda #$20
    sta $0277
    sta $0278
    sta $0279
    sta $027a
    // A real trap each trial, as test 38's: trap_do_rockfall takes trap
    // index X and turns that square to rubble. With X and the table left as
    // they were, it read a stale entry and wrote rubble through an
    // out-of-range map row, over this test's exit code once the layout moved
    // (2026-11-08).
    ldx #1
    stx trap_count
    lda #T38_TRAP_X
    sta trap_x
    sta trap_y
    dex
    jsr trap_do_rockfall
    lda zp_player_hp_hi
    bne !t67_fail+
    lda #200
    sec
    sbc zp_player_hp_lo          // damage taken
    cmp #2
    bcc !t67_fail+
    cmp #13
    bcs !t67_fail+
    dec t67_trials
    bne !t67_loop-
    lda #$01
    sta tc_results + 66
    jmp !t67_done+
!t67_fail:
    lda #$00
    sta tc_results + 66
!t67_done:

    // ==========================================
    // Test 68: one staircase to a room (maintainer, 2026-11-05: two down
    // staircases shared a C64 room). Six rooms, the stairs placed 20 times
    // with the RNG running on: the extras take rooms 3-5, after the tracked
    // three's 0-2. A random room each, as before, shares one about half the
    // time.
    // ==========================================
    lda #20
    sta t68_trials
!t68_loop:
    jsr fill_map_rock
    lda #6
    sta room_count
    ldx #0
!t68_room:
    stx t13_room
    lda t68_room_x,x
    sta room_x,x
    sta dg_room_x
    lda #10
    sta room_y,x
    sta dg_room_y
    lda #5
    sta room_w,x
    sta dg_room_w
    lda #3
    sta room_h,x
    sta dg_room_h
    jsr draw_dungeon_room
    ldx t13_room
    inx
    cpx #6
    bne !t68_room-
    jsr place_stairs_dungeon
    jsr td_one_stair_per_room
    bcs !t68_fail+
    dec t68_trials
    bne !t68_loop-
    lda #$01
    sta tc_results + 67
    jmp !t68_done+
!t68_fail:
    lda #$00
    sta tc_results + 67
!t68_done:

    // ==========================================
    // Test 69: "You take N damage." is one message (build queue, 2026-11-16).
    // trap_apply_damage printed "You take " as the message and the number and
    // " damage." past it, so the message row's length ended at column 9 and
    // a following -more- covered the number: "You take  -more-ge." on every
    // port, one trap hit in four. With row 0 in use, 1d1 lands on row 1, and
    // its length must reach the end of "You take 1 damage." (18 columns).
    // ==========================================
    lda #50
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    lda #0
    sta zp_player_hp_hi
    sta player_data + PL_HP_HI
    lda #MSG_PENDING            // row 0 holds a message: the damage goes to row 1
    sta zp_msg_flags
    lda #1
    ldx #1
    jsr trap_apply_damage       // 1d1: "You take 1 damage."
    lda msg_row1_col
    cmp #18
    bne !t69_fail+
    lda zp_player_hp_lo
    cmp #49
    bne !t69_fail+
    lda #$01
    sta tc_results + 68
    jmp !t69_done+
!t69_fail:
    lda #$00
    sta tc_results + 68
!t69_done:

    // ============================================================
    // Test 70: Rubble blocks player movement and prints
    // "There is rubble blocking your way." when walking (silent when running).
    // ============================================================
    jsr fill_map_rock
    ldx #20
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda #TILE_FLOOR | FLAG_VISITED
    sta (zp_ptr0),y
    ldy #21
    lda #TILE_RUBBLE | FLAG_VISITED
    sta (zp_ptr0),y
    lda #20
    sta zp_player_x
    sta zp_player_y
    lda #0
    sta zp_eff_confuse
    sta zp_msg_flags
    lda #$ff
    sta zp_run_dir

    lda #CMD_MOVE_E
    jsr player_try_move
    bcs !t70_fail+              // Blocked: carry must be clear
    lda zp_player_x
    cmp #20
    bne !t70_fail+
    lda zp_player_y
    cmp #20
    bne !t70_fail+
    lda zp_msg_flags
    beq !t70_fail+
    ldy #0
!t70_cmp:
    lda hd_decode_buf,y
    cmp t70_rubble_msg,y
    bne !t70_fail+
    lda t70_rubble_msg,y
    beq !t70_run_silent+
    iny
    bne !t70_cmp-
!t70_run_silent:
    lda #0
    sta zp_msg_flags
    lda #3                      // DIR_E
    sta zp_run_dir
    lda #CMD_MOVE_E
    jsr player_try_move
    bcs !t70_fail+
    lda zp_msg_flags
    bne !t70_fail+
    lda #$01
    .byte $2c
!t70_fail:
    lda #$00
    sta tc_results + 69
    lda #$ff
    sta zp_run_dir

    // ============================================================
    // Test 71: Line-of-sight is clear across TILE_RUBBLE (blocked by wall).
    // ============================================================
    ldx #20
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda #TILE_FLOOR | FLAG_VISITED
    sta (zp_ptr0),y
    iny
    sta (zp_ptr0),y             // (21,20) floor
    ldy #22
    lda #TILE_RUBBLE | FLAG_VISITED
    sta (zp_ptr0),y             // (22,20) rubble
    ldy #23
    lda #TILE_FLOOR | FLAG_VISITED
    sta (zp_ptr0),y             // (23,20) floor
    iny
    sta (zp_ptr0),y             // (24,20) floor

    lda #20
    sta mm_los_cx
    sta mm_los_cy
    lda #24
    sta zp_los_dx
    lda #20
    sta zp_los_dy
    jsr mm_los_clear_to_target
    bcc !t71_fail+              // Rubble must be LOS-transparent

    ldx #20
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #22
    lda #TILE_WALL_H | FLAG_VISITED
    sta (zp_ptr0),y
    lda #20
    sta mm_los_cx
    sta mm_los_cy
    jsr mm_los_clear_to_target
    bcs !t71_fail+              // Wall must block LOS
    lda #$01
    .byte $2c
!t71_fail:
    lda #$00
    sta tc_results + 70

    // ============================================================
    // Test 72: Bare-handed tunneling clears rubble with STR >> 2
    // and never refuses with a no-tool message (even at ability=0).
    // ============================================================
    ldx #20
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #22
    lda #TILE_RUBBLE | FLAG_VISITED
    sta (zp_ptr0),y
    lda #22
    sta df_target_x
    lda #20
    sta df_target_y
    lda #4                      // STR=18 >> 2
    sta td_dig_ability
    lda #0
    sta vis_room_revealed
    sta zp_msg_flags
    sta test_rng_idx
    lda #3                      // resistance 3 < ability 4 -> clear
    sta test_rng_script
    jsr td_patch_rng
    jsr player_tunnel_resolved_target
    php
    jsr td_restore_rng
    plp
    bcc !t72_fail+
    ldx #20
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #22
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    bne !t72_fail+              // Must become TILE_FLOOR (0)
    lda vis_room_revealed
    cmp #1
    bne !t72_fail+

    // With ability=0 (e.g. STR=3) and resistance=10, turn is consumed and
    // tile stays rubble without printing HSTR_RUBBLE_BLOCKS.
    ldy #22
    lda #TILE_RUBBLE | FLAG_VISITED
    sta (zp_ptr0),y
    lda #0
    sta td_dig_ability
    sta test_rng_idx
    sta zp_msg_flags
    lda #10
    sta test_rng_script
    jsr td_patch_rng
    jsr player_tunnel_resolved_target
    php
    jsr td_restore_rng
    plp
    bcc !t72_fail+
    ldx #20
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #22
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    cmp #TILE_RUBBLE
    bne !t72_fail+
    lda hd_decode_buf
    cmp t70_rubble_msg          // Failed dig must not print rubble-blocks string
    beq !t72_fail+
    lda #$01
    .byte $2c
!t72_fail:
    lda #$00
    sta tc_results + 71
    lda #$ff
    sta td_dig_ability

    // ============================================================
    // Test 73: Corridor junction doors never carry FLAG_LIT ($08)
    // ============================================================
    // Part A: try_junction_door produces TILE_SECRET, TILE_DOOR_OPEN, and
    // TILE_DOOR_CLOSED with FLAG_LIT clear (exact byte checks).
    jsr fill_map_rock
    lda #19
    ldy #20
    jsr write_tile_at_xy
    lda #TILE_FLOOR
    sta (zp_ptr0),y
    ldy #21
    sta (zp_ptr0),y
    lda #0
    sta t16_counter
!t73_unit_loop:
    lda #20
    ldy #20
    jsr write_tile_at_xy
    lda #TILE_FLOOR
    sta (zp_ptr0),y
    lda #20
    sta dg_room_x
    sta dg_room_y
    lda #0
    sta dg_door_flag
    sta test_rng_idx
    lda #DUN_TUNNEL_DOORS
    sta test_rng_script
    lda t16_counter
    sta test_rng_script + 1
    jsr td_patch_rng
    jsr try_junction_door
    jsr td_restore_rng
    lda #20
    ldy #20
    jsr write_tile_at_xy
    lda (zp_ptr0),y
    ldx t16_counter
    cmp t73_expected_doors,x
    beq !t73_unit_ok+
    jmp !t73_fail+
!t73_unit_ok:
    inc t16_counter
    lda t16_counter
    cmp #3
    bne !t73_unit_loop-

    // Part B: Full dungeon_generate pipeline (including place_secrets and
    // darken_rooms) across 6 deterministic seeds leaves zero FLAG_LIT bits on
    // any door tile outside room perimeter rectangles.
    lda #0
    sta t19_found
    sta t68_trials
!t73_seed_loop:
    lda t68_trials
    asl
    asl
    tax
    ldy #0
!t73_seed_copy:
    lda t73_seeds,x
    sta zp_rng_0,y
    inx
    iny
    cpy #4
    bne !t73_seed_copy-

    lda #1
    sta zp_player_dlvl
    lda #0
    sta level_entry_dir
    jsr dungeon_generate

    lda #1
    sta audit_door_y
!t73_row:
    ldx audit_door_y
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    lda #1
    sta audit_door_x
!t73_col:
    ldy audit_door_x
    :MapRead_ptr0_y()
    sta t19_tile
    and #TILE_TYPE_MASK
    cmp #TILE_DOOR_OPEN
    beq !t73_chk_door+
    cmp #TILE_DOOR_CLOSED
    beq !t73_chk_door+
    cmp #TILE_SECRET
    bne !t73_next_col+
!t73_chk_door:
    ldx #0
!t73_room_chk:
    cpx room_count
    bcs !t73_corridor_door+
    lda room_x,x
    sec
    sbc #1
    cmp audit_door_x
    beq !t73_rx_lo_ok+
    bcs !t73_next_room+
!t73_rx_lo_ok:
    lda room_x,x
    clc
    adc room_w,x
    cmp audit_door_x
    bcc !t73_next_room+
    lda room_y,x
    sec
    sbc #1
    cmp audit_door_y
    beq !t73_ry_lo_ok+
    bcs !t73_next_room+
!t73_ry_lo_ok:
    lda room_y,x
    clc
    adc room_h,x
    cmp audit_door_y
    bcs !t73_next_col+          // Inside room rectangle -> room door
!t73_next_room:
    inx
    jmp !t73_room_chk-
!t73_corridor_door:
    lda #1
    sta t19_found
    lda t19_tile
    and #FLAG_LIT
    bne !t73_fail+
!t73_next_col:
    inc audit_door_x
    lda audit_door_x
    cmp #MAP_COLS - 1
    beq !t73_col_done+
    jmp !t73_col-
!t73_col_done:
    inc audit_door_y
    lda audit_door_y
    cmp #MAP_ROWS - 1
    beq !t73_row_done+
    jmp !t73_row-
!t73_row_done:

    inc t68_trials
    lda t68_trials
    cmp #6
    beq !t73_seeds_done+
    jmp !t73_seed_loop-
!t73_seeds_done:
    lda t19_found
    beq !t73_fail+
    lda #$01
    .byte $2c
!t73_fail:
    lda #$00
    sta tc_results + 72

    // Done — jump to exit trampoline (copies tc_results to $0400, then brk)
    jmp test_exit_trampoline

t73_expected_doors:
    .byte TILE_SECRET, TILE_DOOR_OPEN, TILE_DOOR_CLOSED
t73_seeds:
    .byte $11, $22, $33, $44
    .byte $55, $66, $77, $88
    .byte $aa, $bb, $cc, $dd
    .byte $de, $ad, $be, $ef
    .byte $ca, $fe, $ba, $be
    .byte $13, $37, $42, $99

t70_rubble_msg: .text "There is rubble blocking your way." ; .byte 0

// td_one_stair_per_room — C = 0 when no room's interior holds two stairs.
// t68_room_x: test 68's six rooms, 5 wide and apart.
t68_room_x: .byte 4, 13, 22, 31, 40, 49
td_one_stair_per_room:
    ldx #0
!tos_room:
    stx t13_room
    lda #0
    sta t13_in_room
    lda room_y,x
    sta t13_y
    clc
    adc room_h,x
    sta t13_y_end
!tos_row:
    ldx t13_room
    lda room_x,x
    sta t13_x
    clc
    adc room_w,x
    sta t13_x_end
!tos_col:
    lda t13_x
    ldy t13_y
    jsr write_tile_at_xy
    lda (zp_ptr0),y
    and #TILE_TYPE_MASK
    cmp #TILE_STAIRS_UP
    beq !tos_in+
    cmp #TILE_STAIRS_DN
    bne !tos_not+
!tos_in:
    inc t13_in_room
!tos_not:
    inc t13_x
    lda t13_x
    cmp t13_x_end
    bne !tos_col-
    inc t13_y
    lda t13_y
    cmp t13_y_end
    bne !tos_row-
    lda t13_in_room
    cmp #2
    bcs !tos_done+              // C = 1: two in one room
    ldx t13_room
    inx
    cpx room_count
    bne !tos_room-
    clc
!tos_done:
    rts

// td_spawn0 — Place a live type-1 monster in slot 0 at (A=x, Y=y)
td_spawn0:
    sta test_spawn_x
    sty test_spawn_y
    ldx #0
    jsr monster_get_ptr         // zp_ptr0 = slot 0
    ldy #MX_X
    lda test_spawn_x
    sta (zp_ptr0),y
    iny                         // MX_Y
    lda test_spawn_y
    sta (zp_ptr0),y
    ldy #MX_TYPE
    lda #1
    sta (zp_ptr0),y
    ldy #MX_FLAGS
    lda #0
    sta (zp_ptr0),y
    rts

// td_clear0 — Free monster slot 0
td_clear0:
    ldx #0
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda #EMPTY_SLOT
    sta (zp_ptr0),y
    rts

// td_patch_pam / td_restore_pam — Redirect player_attack_monster to a
// recording stub (routing assertion only; combat itself covered elsewhere).
td_patch_pam:
    lda player_attack_monster
    sta test_pam_saved
    lda player_attack_monster + 1
    sta test_pam_saved + 1
    lda player_attack_monster + 2
    sta test_pam_saved + 2
    lda #$4c
    sta player_attack_monster
    lda #<test_pam_stub
    sta player_attack_monster + 1
    lda #>test_pam_stub
    sta player_attack_monster + 2
    rts

td_restore_pam:
    lda test_pam_saved
    sta player_attack_monster
    lda test_pam_saved + 1
    sta player_attack_monster + 1
    lda test_pam_saved + 2
    sta player_attack_monster + 2
    rts

test_pam_stub:
    sta test_pam_x
    sty test_pam_y
    inc test_pam_calls
    rts

// td_buf_contains — Carry set if combat_msg_buf contains the null-terminated
// needle at zp_ptr1.
td_buf_contains:
    lda #0
    sta td_outer
!tbc_outer:
    ldx td_outer
    lda combat_msg_buf,x
    beq !tbc_fail+
    ldy #0
!tbc_inner:
    lda (zp_ptr1),y
    beq !tbc_found+          // Needle exhausted — match
    sta td_ch
    tya
    clc
    adc td_outer
    tax
    lda combat_msg_buf,x
    beq !tbc_fail+           // Haystack exhausted mid-needle
    cmp td_ch
    bne !tbc_next+
    iny
    jmp !tbc_inner-
!tbc_next:
    inc td_outer
    jmp !tbc_outer-
!tbc_found:
    sec
    rts
!tbc_fail:
    clc
    rts

td_outer:         .byte 0
td_ch:            .byte 0
td_name_buf:      .fill 32, 0

// Scripted rng_range for place_door_states tests: returns test_rng_script
// bytes in order, ignoring the range argument.
test_rng_range_scripted:
    ldx test_rng_idx
    inc test_rng_idx
    lda test_rng_script,x
    rts

td_patch_rng:
    lda rng_range
    sta test_rng_saved
    lda rng_range + 1
    sta test_rng_saved + 1
    lda rng_range + 2
    sta test_rng_saved + 2
    lda #$4c
    sta rng_range
    lda #<test_rng_range_scripted
    sta rng_range + 1
    lda #>test_rng_range_scripted
    sta rng_range + 2
    rts

td_restore_rng:
    lda test_rng_saved
    sta rng_range
    lda test_rng_saved + 1
    sta rng_range + 1
    lda test_rng_saved + 2
    sta rng_range + 2
    rts

test_rng_script:  .fill 40, 0
test_rng_idx:     .byte 0
test_rng_saved:   .byte 0, 0, 0
td_t53_idx:       .byte 0

test_spawn_x:     .byte 0
test_spawn_y:     .byte 0
test_pam_saved:   .byte 0, 0, 0
test_pam_x:       .byte 0
test_pam_y:       .byte 0
test_pam_calls:   .byte 0
test_t49_flags:   .byte 0

test_end:

.assert "Dungeon test main must stay below MAP_BASE", test_end < MAP_BASE, true
