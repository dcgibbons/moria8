#importonce
// test_monster128.s — C128-specific regression test for monster kill memory preservation
//
// Tests: monster_remove regression (Bug R4) where FLAG_OCCUPIED clear
// clobbered map bytes by directly reading from Bank 0.

#import "../../../../core/6502/zeropage.s"
#import "../config128.s"
#import "test_helpers128.s"
#import "../memory128.s"
#import "../../common/mmu_macros.s"
#import "../../../../core/6502/dungeon_data.s"

#define COMPILE_EMBEDDED_DUNGEON_TEST_ROSTER
#define C128_UNIT_TEST

.const VIEWPORT_W = 78
.const VIEWPORT_H = 19

.pc = $0801 "BASIC Stub"
:BasicUpstart2(test_start)

// Put the dummy map row somewhere safe
test_map_row:
    .fill 80, 0

// Above the map's Bank 0 shadow (MAP_BASE..MAP_END): the test poisons a
// Bank 0 map address to prove reads come from Bank 1, so its own code must
// not sit there (asserted at the end).
.pc = $7400 "Test Code"
monster128_code_begin:
.const TEST_NAME_LO_TABLE  = $8100
.const TEST_NAME_HI_TABLE  = $8120
.const TEST_NAME_PTR       = $e200
// Where creature_get_name finds the name: the tier 1 cache slot plus the
// pointer's offset into the $E000 payload.
.label TEST_NAME_STR       = BANK1_TIER_CACHE_BASE + (TEST_NAME_PTR - $e000)
.const TEST_TIER2_BASE     = $8400
.const TEST2_NAME_LO_TABLE = TEST_TIER2_BASE + $0100
.const TEST2_NAME_HI_TABLE = TEST_TIER2_BASE + $0120
.const TEST2_NAME_STR      = TEST_TIER2_BASE + $0200
.const TEST2_NAME_PTR      = $e200

c128_restore_runtime_state:
    rts

tier_check_transition:
    rts

eff_detect_timer: .byte 0
eff_detect_evil_mode: .byte 0
vis_room_revealed: .byte 0
vis_force_redraw_pending: .byte 0

player_get_infra_range:
    lda test_infra_range
    rts

// A monster coming into sight ends search mode (core/6502/monster.s); this unit
// test does not import core/6502/player.s.
player_search_mode_off:
    rts

mm_los_clear_to_target:
    inc test_los_calls
    lda test_los_clear
    beq !blocked+
    sec
    rts
!blocked:
    clc
    rts

#import "../../../../core/6502/monster.s"
#import "../../../../core/6502/player_magic_detect_evil_effect.s"
// Write one byte into Bank 1 through the common-RAM thunk: this code is not
// in common RAM, so it cannot map Bank 1 and keep running.
.macro Bank1Poke(addr, value) {
    lda #<addr
    sta zp_ptr0
    lda #>addr
    sta zp_ptr0_hi
    ldy #0
    lda #value
    jsr mmu_safe_map_write_ptr0
}

test_start:
    jsr init_common_mmu_helpers   // MapRead/MapWrite go through common RAM ($0C00)
    sei
    cld
    ldx #$ff
    txs

    // Set MMU to Bank 1 context
    lda #MMU_ALL_RAM
    sta $ff00

    // Initialize result to fail
    lda #$00
    sta $0400

    // ==========================================
    // Setup test state
    // ==========================================
    jsr monster_init_table

    lda map_row_lo+5
    sta zp_ptr0
    lda map_row_hi+5
    sta zp_ptr0_hi
    ldy #10
    
    // Poison bank 0 
    lda #$FF                // Poison byte
    sta (zp_ptr0),y

    // Write correct byte to Bank 1 map
    lda #($08 | $01)        // FLAG_LIT | FLAG_OCCUPIED
    :MapWrite_ptr0_y()      // Properly writes to Bank 1 map array

    // Create a dummy monster in slot 0 to remove
    ldx #0                  // monster_init_table left X at its loop end
    jsr monster_get_ptr     // Gets ptr for X=0
    ldy #MX_TYPE
    lda #1                  // Not empty
    sta (zp_ptr0),y
    ldy #MX_X
    lda #10
    sta (zp_ptr0),y
    ldy #MX_Y
    lda #5
    sta (zp_ptr0),y
    inc zp_mon_count

    // ==========================================
    // Run the routine
    // ==========================================
    ldx #0
    jsr monster_remove

    // ==========================================
    // Verify monster_remove results
    // ==========================================
    // The monster count should decrease
    lda zp_mon_count
    beq *+5
    jmp !fail+

    lda map_row_lo+5
    sta zp_ptr0
    lda map_row_hi+5
    sta zp_ptr0_hi
    ldy #10
    :MapRead_ptr0_y()
    
    cmp #$08
    beq *+5
    jmp !fail+

    // ==========================================
    // C128 creature_get_name Bank1 tier path
    // ==========================================
    // Stage tier name pointer tables and target string in Bank 1.
    // Tier cache encodes historical $E0xx payload pointers; C128 runtime
    // must translate these to the reclaimed high Bank 1 cache window before copy.
    :Bank1Poke(TEST_NAME_LO_TABLE, <TEST_NAME_PTR)
    :Bank1Poke(TEST_NAME_HI_TABLE, >TEST_NAME_PTR)
    :Bank1Poke(TEST_NAME_STR + 0, 18)   // 'R' screen code
    :Bank1Poke(TEST_NAME_STR + 1, 15)   // 'o' screen code
    :Bank1Poke(TEST_NAME_STR + 2, 7)    // 'g' screen code
    :Bank1Poke(TEST_NAME_STR + 3, 21)   // 'u' screen code
    :Bank1Poke(TEST_NAME_STR + 4, 5)    // 'e' screen code
    :Bank1Poke(TEST_NAME_STR + 5, 0)
    lda #1
    sta current_tier
    lda #1
    sta active_dungeon_count
    lda #<TEST_NAME_LO_TABLE
    sta tier_name_lo_addr
    lda #>TEST_NAME_LO_TABLE
    sta tier_name_lo_addr+1
    lda #<TEST_NAME_HI_TABLE
    sta tier_name_hi_addr
    lda #>TEST_NAME_HI_TABLE
    sta tier_name_hi_addr+1

    ldx #0
    jsr creature_get_name
    cmp #<creature_name_buf
    bne !fail+
    cpy #>creature_name_buf
    bne !fail+

    ldx #0
!name_cmp:
    lda creature_name_buf,x
    cmp test_expected_name,x
    bne !fail+
    cmp #0
    beq !name_ok+
    inx
    cpx #16
    bne !name_cmp-
!fail:
    jmp test_fail
!name_ok:

    // ==========================================
    // C128 creature_get_name Tier-2 cache-slot translation
    // ==========================================
    :Bank1Poke(TEST2_NAME_LO_TABLE, <TEST2_NAME_PTR)
    :Bank1Poke(TEST2_NAME_HI_TABLE, >TEST2_NAME_PTR)
    :Bank1Poke(TEST2_NAME_STR + 0, 4)    // 'd'
    :Bank1Poke(TEST2_NAME_STR + 1, 18)   // 'r'
    :Bank1Poke(TEST2_NAME_STR + 2, 1)    // 'a'
    :Bank1Poke(TEST2_NAME_STR + 3, 7)    // 'g'
    :Bank1Poke(TEST2_NAME_STR + 4, 15)   // 'o'
    :Bank1Poke(TEST2_NAME_STR + 5, 14)   // 'n'
    :Bank1Poke(TEST2_NAME_STR + 6, 0)
    lda #2
    sta current_tier
    lda #1
    sta active_dungeon_count
    lda #<TEST2_NAME_LO_TABLE
    sta tier_name_lo_addr
    lda #>TEST2_NAME_LO_TABLE
    sta tier_name_lo_addr+1
    lda #<TEST2_NAME_HI_TABLE
    sta tier_name_hi_addr
    lda #>TEST2_NAME_HI_TABLE
    sta tier_name_hi_addr+1

    ldx #0
    jsr creature_get_name
    cmp #<creature_name_buf
    beq !name2_lo_ok+
    jmp test_fail
!name2_lo_ok:
    cpy #>creature_name_buf
    beq !name2_hi_ok+
    jmp test_fail
!name2_hi_ok:

    ldx #0
!name2_cmp:
    lda creature_name_buf,x
    cmp test_expected_name2,x
    beq !name2_char_ok+
    jmp test_fail
!name2_char_ok:
    cmp #0
    beq !name2_ok+
    inx
    cpx #16
    bne !name2_cmp-
!name2_ok:

    jsr test_visibility_paths
    bcc !visibility_ok+
    jmp test_fail
!visibility_ok:

    jmp test_pass

test_visibility_paths:
    jsr test_visibility_reset
    lda #CF_INFRA
    sta cr_mflags + 1
    lda #5
    sta test_infra_range
    lda #1
    sta test_los_clear
    jsr monster_update_visibility_all
    lda monster_table + MX_FLAGS
    and #MF_VISIBLE
    bne !warm_visible_ok+
    sec
    rts
!warm_visible_ok:

    jsr test_visibility_reset
    lda #CF_INFRA
    sta cr_mflags + 1
    lda #5
    sta test_infra_range
    lda #0
    sta test_los_clear
    jsr monster_update_visibility_all
    lda monster_table + MX_FLAGS
    and #MF_VISIBLE
    beq !closed_door_ok+
    sec
    rts
!closed_door_ok:

    jsr test_visibility_reset
    lda #0
    sta cr_mflags + 1
    lda #1
    sta test_los_clear
    jsr monster_update_visibility_all
    lda monster_table + MX_FLAGS
    and #MF_VISIBLE
    beq !cold_dark_ok+
    sec
    rts
!cold_dark_ok:

    jsr test_visibility_reset
    lda #0
    sta cr_mflags + 1
    sta zp_light_radius
    lda #1
    sta test_los_clear
    lda map_row_lo + 10
    sta zp_ptr0
    lda map_row_hi + 10
    sta zp_ptr0_hi
    ldy #14
    lda #TILE_FLOOR | FLAG_LIT | FLAG_OCCUPIED
    :MapWrite_ptr0_y()
    jsr monster_update_visibility_all
    lda monster_table + MX_FLAGS
    and #MF_VISIBLE
    beq !lit_unvisited_hidden_ok+
    sec
    rts
!lit_unvisited_hidden_ok:

    jsr test_visibility_reset
    lda #0
    sta cr_mflags + 1
    sta zp_light_radius
    lda #1
    sta test_los_clear
    lda map_row_lo + 10
    sta zp_ptr0
    lda map_row_hi + 10
    sta zp_ptr0_hi
    ldy #14
    lda #TILE_FLOOR | FLAG_LIT | FLAG_VISITED | FLAG_OCCUPIED
    :MapWrite_ptr0_y()
    jsr monster_update_visibility_all
    lda monster_table + MX_FLAGS
    and #MF_VISIBLE
    bne !lit_visited_visible_ok+
    sec
    rts
!lit_visited_visible_ok:

    jsr test_visibility_reset
    lda #0
    sta cr_mflags + 1
    lda #4
    sta zp_light_radius
    lda #1
    sta test_los_clear
    jsr monster_update_visibility_all
    lda monster_table + MX_FLAGS
    and #MF_VISIBLE
    bne !light_visible_ok+
    sec
    rts
!light_visible_ok:

    jsr test_visibility_reset
    lda #MF_VISIBLE
    sta monster_table + MX_FLAGS
    lda #4
    sta zp_light_radius
    lda #1
    sta test_los_clear
    lda #19
    sta zp_player_x
    jsr monster_update_visibility_all
    lda monster_table + MX_FLAGS
    and #MF_VISIBLE
    beq !horizontal_clear_ok+
    sec
    rts
!horizontal_clear_ok:

    jsr test_visibility_reset
    lda #MF_VISIBLE
    sta monster_table + MX_FLAGS
    lda #4
    sta zp_light_radius
    lda #1
    sta test_los_clear
    lda #15
    sta zp_player_y
    jsr monster_update_visibility_all
    lda monster_table + MX_FLAGS
    and #MF_VISIBLE
    beq !vertical_clear_ok+
    sec
    rts
!vertical_clear_ok:

    jsr test_visibility_reset
    lda #0
    sta cr_mflags + 1
    lda #4
    sta zp_light_radius
    lda #1
    sta zp_eff_blind
    sta test_los_clear
    jsr monster_update_visibility_all
    lda monster_table + MX_FLAGS
    and #MF_VISIBLE
    beq !blind_hidden_ok+
    sec
    rts
!blind_hidden_ok:

    jsr test_visibility_reset
    lda #1
    sta eff_detect_timer
    lda #4
    sta zp_light_radius
    lda #1
    sta test_los_clear
    lda #0
    sta eff_detect_evil_mode
    sta test_los_calls
    jsr monster_update_visibility_all
    lda monster_table + MX_FLAGS
    and #MF_DETECTED
    bne !detect_ok+
    sec
    rts
!detect_ok:
    lda test_los_calls
    bne !detect_los_recomputed+
    sec
    rts
!detect_los_recomputed:
    lda monster_table + MX_FLAGS
    and #MF_VISIBLE
    bne !detect_visible_preserved+
    sec
    rts
!detect_visible_preserved:

    jsr test_visibility_reset
    lda #CF_EVIL
    sta cr_mflags + 1
    lda #0
    sta zp_view_x
    sta zp_view_y
    sta test_los_clear
    jsr eff_detect_evil_only
    lda monster_table + MX_FLAGS
    and #MF_DETECTED
    bne !detect_evil_marked_ok+
    sec
    rts
!detect_evil_marked_ok:
    lda eff_detect_evil_mode
    cmp #1
    beq !detect_evil_mode_ok+
    sec
    rts
!detect_evil_mode_ok:
    lda vis_room_revealed
    cmp #1
    beq !detect_evil_reveal_ok+
    sec
    rts
!detect_evil_reveal_ok:
    jsr detect_evil_clear_reveal
    lda eff_detect_evil_mode
    beq !detect_evil_mode_clear_ok+
    sec
    rts
!detect_evil_mode_clear_ok:
    lda muv_clear_detected
    beq !detect_evil_latch_clear_ok+
    sec
    rts
!detect_evil_latch_clear_ok:
    lda monster_table + MX_FLAGS
    and #MF_DETECTED
    beq !detect_evil_cleared_ok+
    sec
    rts
!detect_evil_cleared_ok:
    lda vis_force_redraw_pending
    cmp #1
    beq !detect_evil_redraw_ok+
    sec
    rts
!detect_evil_redraw_ok:

    jsr test_visibility_reset
    lda #MF_DETECTED
    sta monster_table + MX_FLAGS
    lda #1
    sta eff_detect_timer
    sta eff_detect_evil_mode
    lda #0
    sta test_los_clear
    jsr detect_evil_clear_reveal
    lda monster_table + MX_FLAGS
    and #MF_DETECTED
    bne !detect_evil_preserves_timed_ok+
    sec
    rts
!detect_evil_preserves_timed_ok:
    clc
    rts

test_visibility_reset:
    jsr monster_init_table
    lda #0
    sta eff_detect_timer
    sta eff_detect_evil_mode
    sta vis_room_revealed
    sta vis_force_redraw_pending
    sta muv_clear_detected
    sta zp_eff_blind
    sta zp_light_radius
    sta cr_mflags + 1
    sta test_infra_range
    sta test_los_clear
    lda #1
    sta zp_player_dlvl
    lda #10
    sta zp_player_x
    sta zp_player_y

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
    lda #0
    sta (zp_ptr0),y

    lda map_row_lo + 10
    sta zp_ptr0
    lda map_row_hi + 10
    sta zp_ptr0_hi
    ldy #14
    lda #((TILE_FLOOR << 4) | FLAG_OCCUPIED)
    :MapWrite_ptr0_y()
    rts

    // ==========================================
    // Backlog #2: MAX_MONSTERS = 48 checks on C128
    // ==========================================
    .assert "C128 MAX_MONSTERS is 48", MAX_MONSTERS, 48
    // 1. Pre-poison all 576 B (48 x 12) of monster_table and verify
    // monster_init_table clears bytes 0..575 without 8-bit/512B wrap.
    lda #$aa
    ldx #0
!fill_576:
    sta monster_table,x
    sta monster_table + 256,x
    cpx #64
    bcs !+
    sta monster_table + 512,x
!:  inx
    bne !fill_576-
    lda #48
    sta zp_mon_count
    jsr monster_init_table
    lda zp_mon_count
    beq !+
    jmp test_fail
!:  ldx #0
!chk_576:
    lda monster_table,x
    cmp #EMPTY_SLOT
    bne !fail48+
    lda monster_table + 256,x
    cmp #EMPTY_SLOT
    bne !fail48+
    cpx #64
    bcs !+
    lda monster_table + 512,x
    cmp #EMPTY_SLOT
    bne !fail48+
!:  inx
    bne !chk_576-

    // 2. Live slots >= 32 (slots 32 and 47) pointer math & removal
    ldx #32
    jsr monster_get_ptr
    lda zp_ptr0
    cmp #<(monster_table + 32 * MONSTER_ENTRY_SIZE)
    bne !fail48+
    lda zp_ptr0_hi
    cmp #>(monster_table + 32 * MONSTER_ENTRY_SIZE)
    bne !fail48+
    ldx #47
    jsr monster_get_ptr
    lda zp_ptr0
    cmp #<(monster_table + 47 * MONSTER_ENTRY_SIZE)
    bne !fail48+
    lda zp_ptr0_hi
    cmp #>(monster_table + 47 * MONSTER_ENTRY_SIZE)
    bne !fail48+
    ldy #MX_TYPE
    lda #1
    sta (zp_ptr0),y
    ldy #MX_X
    lda #10
    sta (zp_ptr0),y
    ldy #MX_Y
    lda #5
    sta (zp_ptr0),y
    inc zp_mon_count
    ldx #47
    jsr monster_remove
    lda zp_mon_count
    bne !fail48+
    lda monster_table + 47 * MONSTER_ENTRY_SIZE + MX_TYPE
    cmp #EMPTY_SLOT
    beq !ok48+
!fail48:
    jmp test_fail
!ok48:

test_fail:
    lda #$00
    sta $0400
    jmp test_fail

test_pass:
    lda #$01
    sta $0400
    jmp test_pass

test_expected_name:
    .byte 18, 15, 7, 21, 5, 0

test_expected_name2:
    .byte 4, 18, 1, 7, 15, 14, 0

monster128_test_code_end:
.assert "monster128 test code ends before its stubs", monster128_test_code_end <= $9400, true

// Dummy stubs needed by monster.s that aren't imported
.pc = $9400 "Stubs"
rng_range: rts
rng_range_word: rts
math_dice: rts
math_multiply: rts
math_div_16x8: rts
ccl_div_24x8: rts
tramp_spawn_special_room_monsters: rts
tramp_ego_apply_damage: rts
tier_load: rts
item_get_missile: rts
floor_item_find_at: rts
hal_sound_play: rts
msg_build_action: rts
cmb_print_buf: rts

// Required variables
current_tier: .byte 0
tier_silent_restore: .byte 0
test_infra_range: .byte 0
test_los_clear: .byte 0
test_los_calls: .byte 0
tier_count_table: .fill 5, 0
c128_tier_cache_slot_lo:
    .byte 0, <BANK1_TIER_CACHE_BASE, <TEST_TIER2_BASE, 0, 0
c128_tier_cache_slot_hi:
    .byte 0, >BANK1_TIER_CACHE_BASE, >TEST_TIER2_BASE, 0, 0
dir_dx: .fill 8, 0
dir_dy: .fill 8, 0
monster128_code_end:
.assert "monster128 code stays out of the map's Bank 0 shadow", monster128_code_begin > MAP_END, true
.assert "monster128 stubs stay below $9800", monster128_code_end <= $9800, true
