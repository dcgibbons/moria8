// test_effects.s — Runtime tests for Phase 5.5: Player Status Effects
//
// Tests: turn_tick_regen (1-5, 32-38), poison damage by CON (39-46),
//        confused movement, starvation damage,
//        poison expiration, blindness visibility skip.
//
// Results at $0400+$: $01 = pass, $00 = fail per test
// NOTE: msg_print writes to screen row 0 ($0400+), so we store results
// in tc_results[] and copy to $0400 at the very end.

.pc = $0801 "BASIC Stub"
:BasicUpstart2(test_bootstrap)

.pc = $E000 "Result Buffer"
tc_results: .fill 46, $ff      // Result buffer (copied to $0400 at the end)

.pc = $080E "Test Code"

.encoding "screencode_mixed"

// Bootstrap + exit trampoline must stay in "Test Code" so run_tests.sh
// breaks at the BRK below rather than at the end of the imported body.
test_bootstrap:
    :BankOutBasic()
    jmp test_start

// test_finish — Copy results to $0400 and halt.
test_finish:
    sei
    :BankOutBasic()
    :BankOutKernal()
    ldx #45
!copy:
    lda tc_results,x
    sta $0400,x
    dex
    bpl !copy-
    :BankInKernal()
    brk

.pc = $0840 "Main"

.segmentdef TestCreateOverlay [start=$D000, min=$D000, max=$DFFF]
.segmentdef TestMonsterMagic [start=$E100, min=$E100, max=$FFF9]
.segmentdef TestUnused [start=$E100, min=$E100, max=$FFF9]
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
.segment TestCreateOverlay
.segment Default
#import "../../../../core/6502/ui_status.s"
.segment TestCreateOverlay
.segment Default
#import "../../../../core/6502/ui_help_clear.s"
.segment Default
.segment TestCreateOverlay
.segment Default
#import "../../../../core/6502/stat_display.s"
.segment TestCreateOverlay
.segment Default
.segment TestCreateOverlay
player_create:
    brk
.segment Default
#import "../../../../core/6502/sound.s"
#import "../../../../core/6502/dungeon_data.s"
// dungeon_gen removed for MAP_BASE headroom
#import "../../../../core/6502/huffman.s"
#import "../../../../core/6502/dungeon_features.s"
#import "chest_summons_stubs.s"
#import "../../../../core/6502/monster.s"
#import "../../../../core/6502/tier_manager.s"
#import "../../common/overlay.s"
.segment TestCreateOverlay
#import "../../../../core/6502/monster_ai.s"
.segment Default
#import "../../../../core/6502/recall.s"
// Monster spells are not exercised here (no monster turn runs): out of the
// way above the I/O hole, as player_create is (the faithful dragon breath of
// 2026-11-08 took the body past MAP_BASE). Their imports, the shared saving
// throw and line of sight, which the effects do run, stay below.
#import "../../../../core/6502/los_trace.s"
#import "../../../../core/6502/player_save.s"
#import "../../../../core/6502/element_resist.s"
.segment TestCreateOverlay
monster_can_cast:
monster_pick_spell:
    brk
.segment TestUnused
// No item here rolls an ego (look test 31's gold is placed by hand): the ego
// tables and rolls sit in TestUnused so TestCreateOverlay stays <= $DFFF.
#import "../../../../core/6502/ego_items.s"
.segment Default
#define HAL_PLATFORM_ITEM_CAT_CUSTOM
#import "../../../../core/6502/item.s"
#import "item_cat_resident_helper.s"
.segment TestCreateOverlay
#import "../../../../core/6502/special_rooms.s"
.segment Default
#import "../../../../core/6502/special_rooms_stubs.s"
#import "../../../../core/6502/player_items.s"
.segment TestCreateOverlay
#import "../../../../core/6502/projectile.s"
.segment Default
#import "../../../../core/6502/spell_effects.s"
.segment TestCreateOverlay
.segment Default
#import "../../../../core/6502/spell_data.s"
#import "../../../../core/6502/player_move.s"
.segment TestCreateOverlay
.segment Default
#define TURN_PRODUCTION_PFLAGS2
#import "../../../../core/6502/turn.s"
.segment TestCreateOverlay
.segment Default
.segment TestCreateOverlay
.segment Default
#import "../dungeon_render.s"
.segment TestCreateOverlay
.segment Default
#import "../../../../core/6502/dungeon_los.s"
#import "../../../../core/6502/combat.s"
.segment TestCreateOverlay
#import "../../../../core/6502/scene_mat_tile.s"
.segment TestUnused
#import "../../../../core/6502/trap_trigger_cold.s"
#import "../../../../core/6502/player_chargen_cold.s"
#import "../../../../core/6502/item_spawn_cold.s"
#import "../../../../core/6502/pick_item_type_cold.s"
.segment Default
#import "../../../../core/6502/monster_attack.s"
magic_recalc_mana:
    rts

magic_check_new_spells:
    rts

store_init_all:
    rts

// Local fill_map_rock (avoids importing all of dungeon_gen.s for map setup).
fill_map_rock:
    ldx #0
!fmr_row:
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #0
!fmr_col:
    lda #TILE_WALL_H
    :MapWrite_ptr0_y()
    iny
    cpy #MAP_COLS
    bne !fmr_col-
    inx
    cpx #MAP_ROWS
    bne !fmr_row-
    rts

// Linker stub — special-room generation is not exercised by this suite.
random_floor_in_room:
    lda #10
    ldy #10
    rts

// Local room-drawing helpers copied from dungeon_gen.s (generator itself is
// not imported, to keep the test below MAP_BASE).
dg_set_row_ptr:
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    rts

dg_room_x:   .byte 0
dg_room_y:   .byte 0
dg_room_w:   .byte 0
dg_room_h:   .byte 0

draw_dungeon_room:
    lda dg_room_x
    sec
    sbc #1
    sta zp_temp1
    lda dg_room_y
    sec
    sbc #1
    sta zp_temp2
    lda dg_room_x
    clc
    adc dg_room_w
    sta zp_temp3
    lda dg_room_y
    clc
    adc dg_room_h
    sta zp_temp4

    ldx zp_temp2
    jsr dg_set_row_ptr
    ldy zp_temp1
    lda #TILE_CORNER_TL | DUNGEON_FLAGS
    :MapWrite_ptr0_y()
    ldy zp_temp3
    lda #TILE_CORNER_TR | DUNGEON_FLAGS
    :MapWrite_ptr0_y()
    ldy zp_temp1
    iny
    lda #TILE_WALL_H | DUNGEON_FLAGS
!dr_top_h:
    :MapWrite_ptr0_y()
    iny
    cpy zp_temp3
    bne !dr_top_h-

    ldx zp_temp4
    jsr dg_set_row_ptr
    ldy zp_temp1
    lda #TILE_CORNER_BL | DUNGEON_FLAGS
    :MapWrite_ptr0_y()
    ldy zp_temp3
    lda #TILE_CORNER_BR | DUNGEON_FLAGS
    :MapWrite_ptr0_y()
    ldy zp_temp1
    iny
    lda #TILE_WALL_H | DUNGEON_FLAGS
!dr_bot_h:
    :MapWrite_ptr0_y()
    iny
    cpy zp_temp3
    bne !dr_bot_h-

    lda zp_temp2
    clc
    adc #1
    tax
!dr_sides:
    jsr dg_set_row_ptr
    ldy zp_temp1
    lda #TILE_WALL_V | DUNGEON_FLAGS
    :MapWrite_ptr0_y()
    ldy zp_temp3
    :MapWrite_ptr0_y()
    ldy zp_temp1
    iny
    lda #TILE_FLOOR | DUNGEON_FLAGS
!dr_interior:
    :MapWrite_ptr0_y()
    iny
    cpy zp_temp3
    bne !dr_interior-
    inx
    cpx zp_temp4
    bne !dr_sides-
    rts

darken_rooms:
    lda #0
    sta dr_idx
!dr_loop:
    lda dr_idx
    cmp room_count
    bcs !dr_done+
    tax
    lda room_lit,x
    bne !dr_next+
    lda room_y,x
    sec
    sbc #1
    sta dg_scan_row_start
    lda room_y,x
    clc
    adc room_h,x
    sta dg_scan_row_end
    lda room_x,x
    sec
    sbc #1
    sta dr_start_col
    lda room_x,x
    clc
    adc room_w,x
    sta dr_end_col
!dr_row_loop:
    ldx dg_scan_row_start
    jsr dg_set_row_ptr
    ldy dr_start_col
!dr_col_loop:
    :MapRead_ptr0_y()
    and #~FLAG_LIT
    :MapWrite_ptr0_y()
    cpy dr_end_col
    beq !dr_row_done+
    iny
    jmp !dr_col_loop-
!dr_row_done:
    inc dg_scan_row_start
    lda dg_scan_row_start
    cmp dg_scan_row_end
    beq !dr_row_loop-
    bcc !dr_row_loop-
!dr_next:
    inc dr_idx
    jmp !dr_loop-
!dr_done:
    rts

dr_idx:            .byte 0
dg_scan_row_start: .byte 0
dg_scan_row_end:   .byte 0
dr_start_col:      .byte 0
dr_end_col:        .byte 0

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
count_spells_known:
    jmp spell_mask_count_ptr
#import "../../../../core/6502/ui_trampoline_stubs.s"

// Strings referenced by imported modules but defined in main.s
press_key_str:
    .text "PRESS ANY KEY" ; .byte 0

// RegenCase — set up one turn_tick_regen case and record pass/fail in
// tc_results[idx]: HP (ZP and player_data) and the 16-bit fraction.
.macro RegenCase(idx, hp, mhp, frac, food, hunger, poison, resting, extra, exp_hp, exp_frac) {
    lda #<hp
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    lda #>hp
    sta zp_player_hp_hi
    sta player_data + PL_HP_HI
    lda #<mhp
    sta zp_player_mhp_lo
    lda #>mhp
    sta zp_player_mhp_hi
    lda #<frac
    sta regen_frac_lo
    lda #>frac
    sta zp_regen_frac
    lda #<food
    sta zp_player_food
    lda #>food
    sta zp_player_food_hi
    lda #hunger
    sta zp_hunger_state
    lda #poison
    sta zp_eff_poison
    lda #resting
    sta turn_resting
    lda #extra
    sta zp_eff_slow
    jsr turn_tick_regen
    lda #$00
    sta tc_results + idx
    lda zp_player_hp_lo
    cmp #<exp_hp
    bne !fail+
    lda zp_player_hp_hi
    cmp #>exp_hp
    bne !fail+
    lda player_data + PL_HP_LO
    cmp #<exp_hp
    bne !fail+
    lda player_data + PL_HP_HI
    cmp #>exp_hp
    bne !fail+
    lda regen_frac_lo
    cmp #<exp_frac
    bne !fail+
    lda zp_regen_frac
    cmp #>exp_frac
    bne !fail+
    lda #$01
    sta tc_results + idx
!fail:
}

// PoisonCase — one poison tick through production turn_tick_effects at the
// given CON and 16-bit turn counter: HP 20 and poison 5 before; records
// pass when HP is exp_hp and the poison timer is 4.
.macro PoisonCase(idx, con, turn, exp_hp) {
    lda #con
    sta player_data + PL_CON_CUR
    lda #<turn
    sta zp_turn_lo
    lda #>turn
    sta zp_turn_hi
    lda #0
    sta zp_eff_blind
    sta zp_eff_confuse
    sta zp_eff_paralyze
    sta zp_eff_speed
    sta zp_eff_bless
    sta zp_eff_hero
    sta zp_eff_word_recall
    sta eff_fear_timer
    sta zp_player_hp_hi
    sta player_data + PL_HP_HI
    lda #20
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    lda #5
    sta zp_eff_poison
    jsr turn_tick_effects
    lda #$00
    sta tc_results + idx
    lda zp_eff_poison
    cmp #4
    bne !fail+
    lda zp_player_hp_hi
    bne !fail+
    lda zp_player_hp_lo
    cmp #exp_hp
    bne !fail+
    lda player_data + PL_HP_LO
    cmp #exp_hp
    bne !fail+
    lda #$01
    sta tc_results + idx
!fail:
}

// Test scratch
tc_loop:    .byte 0
tc_ok:      .byte 0
tv_step_idx: .byte 0
tv_prev_x:  .byte 0
tv_prev_y:  .byte 0
tv_snapshot_lo: .byte 0
tv_snapshot_hi: .byte 0
tlk_flash_calls: .byte 0
tlk_flash_row:   .byte 0
tlk_flash_col:   .byte 0
tpm_huff_calls:   .byte 0
tpm_last_huff_id: .byte 0

.macro PatchJump(target, replacement) {
    lda #$4c
    sta target
    lda #<replacement
    sta target + 1
    lda #>replacement
    sta target + 2
}

test_get_direction_target_east:
    lda zp_player_x
    clc
    adc #1
    sta df_target_x
    lda zp_player_y
    sta df_target_y
    sec
    rts

test_get_direction_target_north:
    lda zp_player_x
    sta df_target_x
    lda zp_player_y
    sec
    sbc #1
    sta df_target_y
    sec
    rts

test_get_direction_target_ne:
    lda zp_player_x
    clc
    adc #1
    sta df_target_x
    lda zp_player_y
    sec
    sbc #1
    sta df_target_y
    sec
    rts

test_screen_flash_at:
    stx tlk_flash_row
    sty tlk_flash_col
    inc tlk_flash_calls
    rts

test_huff_print_msg:
    stx tpm_last_huff_id
    inc tpm_huff_calls
    rts

test_start:
    :PatchJump(input_wait_release, store_enter)

    // Seed RNG deterministically
    lda #$42
    sta zp_rng_0
    lda #$13
    sta zp_rng_1
    lda #$7a
    sta zp_rng_2
    lda #$f1
    sta zp_rng_3

    // Initialize message system
    jsr msg_init

    // Initialize sound (needed to avoid crash on sound_play)
    jsr hal_sound_init

    // Pre-stuff keyboard buffer for -more- prompts
    lda #8
    sta $c6
    ldx #7
    lda #$20
!seed_keys:
    sta $0277,x
    dex
    bpl !seed_keys-

    // Clear all effect timers
    lda #0
    sta zp_eff_poison
    sta zp_eff_blind
    sta zp_eff_confuse
    sta zp_eff_paralyze
    sta zp_eff_slow
    sta player_pflags2
    sta zp_game_flags

    // Set reasonable player stats for testing
    lda #10
    sta player_data + PL_CON_CUR    // CON 10
    sta zp_player_con

    // ==========================================
    // Tests 1-5, 32-38: HP regeneration (turn_tick_regen), TRN-009.
    // Expected values: VMS Moria regenhp with Umoria's 16.16 constants
    // (rate 197 full/hungry, 98 weak, 33 faint, 0 starving; x2 resting;
    // + 1442 per turn), computed by hand: max HP 20 at the full rate adds
    // 20 x 197 + 1442 = 5382 = $1506 to HP.fraction.
    // ==========================================
    // 1: full, from no fraction
    :RegenCase(0, 10, 20, $0000, 1000, HUNGER_FULL, 0, 0, 0, 10, $1506)
    // 2: the fraction carries into HP: $F000 + $1506 = $1.0506
    :RegenCase(1, 10, 20, $f000, 1000, HUNGER_FULL, 0, 0, 0, 11, $0506)
    // 3: at max HP nothing changes, the fraction included
    :RegenCase(2, 20, 20, $1234, 1000, HUNGER_FULL, 0, 0, 0, 20, $1234)
    // 4: poison suppresses regeneration
    :RegenCase(3, 10, 20, $1234, 1000, HUNGER_FULL, 5, 0, 0, 10, $1234)
    // 5: zp_eff_slow does not change HP regen; PFLAG2_REGEN scales rate x1.5
    :RegenCase(4, 10, 20, $0000, 1000, HUNGER_FULL, 0, 0, 10, 10, $1506)
    lda tc_results + 4
    bne !+
    jmp !t5_done+
!:
    // PFLAG2_REGEN x1.5 (16-bit): 20 x 197 = 3940 -> x1.5 = 5910 + 1442 = 7352 = $1CB8
    lda #PFLAG2_REGEN
    sta player_pflags2
    :RegenCase(4, 10, 20, $0000, 1000, HUNGER_FULL, 0, 0, 0, 10, $1cb8)
    lda tc_results + 4
    bne !+
    jmp !t5_done+
!:
    // PFLAG2_REGEN x1.5 (24-bit carry): 500 x 197 = 98500 ($0180C4) -> x1.5 = 147750 ($024126) + 1442 = 149192 ($0246C8) -> +2 HP
    :RegenCase(4, 255, 500, $0000, 1000, HUNGER_FULL, 0, 0, 0, 257, $46c8)
    lda tc_results + 4
    bne !+
    jmp !t5_done+
!:
    // PFLAG2_REGEN x1.5 + resting x2 (24-bit): 500 x 197 x 2 = 197000 ($030188) -> x1.5 = 295500 ($04824C) + 1442 = 296942 ($0487EE) -> +4 HP
    :RegenCase(4, 255, 500, $0000, 1000, HUNGER_FULL, 0, 1, 0, 259, $87ee)
!t5_done:
    lda #0
    sta player_pflags2
    // 32: auto-resting doubles the rate, not the base: 3940 x 2 + 1442 = $246A
    :RegenCase(31, 10, 20, $0000, 1000, HUNGER_FULL, 0, 1, 0, 10, $246a)
    // 33: hungry keeps the full rate
    :RegenCase(32, 10, 20, $0000, 100, HUNGER_HUNGRY, 0, 0, 0, 10, $1506)
    // 34: weak: 20 x 98 + 1442 = 3402 = $0D4A
    :RegenCase(33, 10, 20, $0000, 30, HUNGER_WEAK, 0, 0, 0, 10, $0d4a)
    // 35: faint: 20 x 33 + 1442 = 2102 = $0836
    :RegenCase(34, 10, 20, $0000, 5, HUNGER_FAINT, 0, 0, 0, 10, $0836)
    // 36: starving (food counter 0): the base only, 1442 = $05A2
    :RegenCase(35, 10, 20, $0000, 0, HUNGER_FAINT, 0, 0, 0, 10, $05a2)
    // 37: reaching max HP clears the fraction: $FF00 + $1506 = $1.1406
    :RegenCase(36, 19, 20, $ff00, 1000, HUNGER_FULL, 0, 0, 0, 20, $0000)
    // 38: 16-bit HP and a 24-bit product, resting: 500 x 197 x 2 + 1442 =
    // 198442 = $3.072A, so HP 255 -> 258
    :RegenCase(37, 255, 500, $0000, 1000, HUNGER_FULL, 0, 1, 0, 258, $072a)

    // ==========================================
    // Tests 39-46: poison damage by VMS con_adj (moria.inc), TRN-010:
    // con_adj -4: 4 HP, -3/-2: 3, -1: 2, 0: 1 a turn; 1-3: 1 HP when
    // turn mod 2 = 0; 4: 1 HP when turn mod 3 = 0. CON 18/xx is 18 + xx.
    // ==========================================
    :PoisonCase(38, 10, 0, 19)          // 39: CON 10, con_adj 0
    :PoisonCase(39, 3, 0, 16)           // 40: CON 3, con_adj -4
    :PoisonCase(40, 4, 0, 17)           // 41: CON 4, con_adj -3
    :PoisonCase(41, 6, 0, 18)           // 42: CON 6, con_adj -1
    :PoisonCase(42, 18, 4, 19)          // 43: CON 18, con_adj 2, even turn
    :PoisonCase(43, 18, 5, 20)          // 44: CON 18, odd turn: no damage
    :PoisonCase(44, 118, $0102, 19)     // 45: CON 18/100, con_adj 4, turn 258 = 0 mod 3
    :PoisonCase(45, 118, $0100, 20)     // 46: turn 256 = 1 mod 3 (16-bit counter)

    // ==========================================
    // Test 6: Confusion randomizes direction
    // Set confuse>0, call player_try_move 20x with CMD_MOVE_N,
    // count how many times player actually went north.
    // If confused, should NOT always go north (statistically).
    // ==========================================
!t6:
    // Set up a walkable area around the player
    // Player at (20, 20), fill surrounding 5x5 with floor
    lda #20
    sta zp_player_x
    sta zp_player_y
    sta player_data + PL_MAP_X
    sta player_data + PL_MAP_Y

    // Fill a 7x7 block around (20,20) with floor tiles (+ FLAG_LIT)
    ldx #17
!t6_fill_y:
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #17
!t6_fill_x:
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    iny
    cpy #24
    bcc !t6_fill_x-
    inx
    cpx #24
    bcc !t6_fill_y-

    lda #10
    sta zp_eff_confuse         // Confused!
    lda #$ff
    sta zp_run_dir             // Not running

    // Player HP high so death check doesn't trigger
    lda #200
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    lda #0
    sta zp_player_hp_hi
    sta player_data + PL_HP_HI

    // Count moves that result in position change
    lda #0
    sta tc_ok                  // Count of moves that didn't go north

    lda #20
    sta tc_loop                // 20 iterations
!t6_loop:
    // Reset player to center
    lda #20
    sta zp_player_x
    sta zp_player_y
    sta player_data + PL_MAP_X
    sta player_data + PL_MAP_Y

    // Try to move north (CMD_MOVE_N = $01)
    lda #CMD_MOVE_N
    jsr player_try_move

    // Check if player actually went north (y would be 19)
    lda zp_player_y
    cmp #19
    beq !t6_went_north+
    // Didn't go north — confusion worked!
    inc tc_ok
!t6_went_north:

    dec tc_loop
    bne !t6_loop-

    // If confused, at least some moves should NOT have been north
    // With 20 tries and 8 possible directions, probability of all north = (1/8)^20 ≈ 0
    lda tc_ok
    beq !t6_fail+              // All went north → confusion didn't work
    lda #$01
    sta tc_results + 5
    jmp !t7+
!t6_fail:
    lda #$00
    sta tc_results + 5

    // ==========================================
    // Test 7: Starvation deals damage + PFLAG2_REGEN +3 food drain & 0-clamp
    // ==========================================
!t7:
    lda #0
    sta zp_eff_confuse         // Clear confusion
    sta player_pflags2
    lda #50
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    lda #0
    sta zp_player_hp_hi
    sta player_data + PL_HP_HI
    sta zp_player_food
    sta zp_player_food_hi
    sta zp_game_flags

    jsr turn_tick_hunger

    lda zp_player_hp_lo
    cmp #49
    bne !t7_fail_early+

    // PFLAG2_REGEN adds +3 digestion/turn (total -4)
    lda #PFLAG2_REGEN
    sta player_pflags2
    lda #20
    sta zp_player_food
    lda #0
    sta zp_player_food_hi
    jsr turn_tick_hunger
    lda zp_player_food
    cmp #16
    bne !t7_fail_early+
    lda zp_player_food_hi
    bne !t7_fail_early+

    // 16-bit borrow across 256 boundary: 258 ($0102) -> 254 ($00FE)
    lda #$02
    sta zp_player_food
    lda #$01
    sta zp_player_food_hi
    jsr turn_tick_hunger
    lda zp_player_food
    cmp #$fe
    bne !t7_fail_early+
    lda zp_player_food_hi
    beq !t7_part2+
!t7_fail_early:
    jmp !t7_fail+
!t7_part2:

    // Clamp at 0 without underflowing to $FFFF or dealing starvation damage on drop
    lda #2
    sta zp_player_food
    lda #0
    sta zp_player_food_hi
    lda #49
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    jsr turn_tick_hunger
    lda zp_player_food
    ora zp_player_food_hi
    bne !t7_fail+
    lda zp_player_hp_lo
    cmp #49
    bne !t7_fail+

    // Already starving at food == 0 with PFLAG2_REGEN still deals 1 HP and stays 0
    jsr turn_tick_hunger
    lda zp_player_food
    ora zp_player_food_hi
    bne !t7_fail+
    lda zp_player_hp_lo
    cmp #48
    bne !t7_fail+

    // PFLAG2_REGEN | PFLAG2_SLOW_DIGEST: odd turn -3 (20->17), even turn -4 (17->13)
    lda #PFLAG2_REGEN | PFLAG2_SLOW_DIGEST
    sta player_pflags2
    lda #20
    sta zp_player_food
    lda #1
    sta zp_turn_lo
    jsr turn_tick_hunger
    lda zp_player_food
    cmp #17
    bne !t7_fail+
    lda #0
    sta zp_turn_lo
    jsr turn_tick_hunger
    lda zp_player_food
    cmp #13
    bne !t7_fail+

    lda #0
    sta player_pflags2
    lda #$01
    sta tc_results + 6
    jmp !t8+
!t7_fail:
    lda #0
    sta player_pflags2
    lda #$00
    sta tc_results + 6

    // ==========================================
    // Test 8: Starvation can kill
    // Set food=0, HP=1, call turn_tick_hunger, verify GF_DEAD
    // ==========================================
!t8:
    lda #1
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    lda #0
    sta zp_player_hp_hi
    sta player_data + PL_HP_HI
    sta zp_player_food
    sta zp_player_food_hi
    sta zp_game_flags

    jsr turn_tick_hunger

    lda zp_game_flags
    and #$01                   // GF_DEAD bit
    beq !t8_fail+
    lda #$01
    sta tc_results + 7
    jmp !t9+
!t8_fail:
    lda #$00
    sta tc_results + 7

    // ==========================================
    // Test 9: Poison expiration resets timer and prints message
    // Set poison=1, tick → poison=0
    // ==========================================
!t9:
    // Clear death flag
    lda #0
    sta zp_game_flags

    // Refill keyboard buffer for -more- prompts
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

    lda #200
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    lda #0
    sta zp_player_hp_hi
    sta player_data + PL_HP_HI
    lda #1
    sta zp_eff_poison

    jsr turn_tick_effects

    // Poison should now be 0 (expired)
    lda zp_eff_poison
    bne !t9_fail+
    // HP should NOT have decreased (damage only when timer > 0 after dec)
    lda zp_player_hp_lo
    cmp #200
    bne !t9_fail+
    lda #$01
    sta tc_results + 8
    jmp !t10+
!t9_fail:
    lda #$00
    sta tc_results + 8

    // ==========================================
    // Test 10: Blindness skips visibility
    // Set blind>0, call update_visibility, verify no new FLAG_VISITED
    // ==========================================
!t10:
    // Set up: player at (20,20), dlvl=1 (dungeon)
    lda #1
    sta zp_player_dlvl
    lda #20
    sta zp_player_x
    sta zp_player_y
    lda #1
    sta zp_light_radius

    // Clear FLAG_VISITED from player tile
    ldx zp_player_y
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy zp_player_x
    lda (zp_ptr0),y
    and #~FLAG_VISITED
    sta (zp_ptr0),y

    // Set blindness
    lda #5
    sta zp_eff_blind

    jsr update_visibility

    // Check that player tile still does NOT have FLAG_VISITED
    ldx zp_player_y
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy zp_player_x
    lda (zp_ptr0),y
    and #FLAG_VISITED
    bne !t10_fail+             // FLAG_VISITED set → blindness didn't block
    lda #$01
    sta tc_results + 9
    jmp !t11+
!t10_fail:
    lda #$00
    sta tc_results + 9

    // ==========================================
    // Test 11: Mage mana regen — MP increases after even turn
    // Set PL_SPELL_TYPE=1 (mage), MP=5, MMP=20, even turn, no extra regen
    // ==========================================
!t11:
    // Clear all effects so other timers don't fire
    lda #0
    sta zp_eff_poison
    sta zp_eff_blind
    sta zp_eff_confuse
    sta zp_eff_paralyze
    sta zp_eff_speed
    sta zp_eff_protect
    sta zp_eff_invis
    sta zp_eff_infra
    sta zp_eff_bless
    sta zp_eff_hero
    sta zp_eff_slow
    sta zp_eff_word_recall

    lda #1
    sta player_data + PL_SPELL_TYPE  // Mage
    lda #5
    sta zp_player_mp
    sta player_data + PL_MANA
    lda #20
    sta zp_player_mmp
    lda #0
    sta zp_turn_lo                   // Even turn
    sta zp_eff_slow                  // Not slowed

    jsr turn_tick_effects

    lda zp_player_mp
    cmp #6
    bne !t11_fail+
    lda #$01
    sta tc_results + 10
    jmp !t12+
!t11_fail:
    lda #$00
    sta tc_results + 10

    // ==========================================
    // Test 12: Warrior no mana regen
    // Set PL_SPELL_TYPE=0, MP=5, MMP=20, even turn
    // ==========================================
!t12:
    // Clear all effects
    lda #0
    sta zp_eff_poison
    sta zp_eff_blind
    sta zp_eff_confuse
    sta zp_eff_paralyze
    sta zp_eff_speed
    sta zp_eff_protect
    sta zp_eff_invis
    sta zp_eff_infra
    sta zp_eff_bless
    sta zp_eff_hero
    sta zp_eff_slow
    sta zp_eff_word_recall

    lda #0
    sta player_data + PL_SPELL_TYPE  // Warrior (no magic)
    lda #5
    sta zp_player_mp
    sta player_data + PL_MANA
    lda #20
    sta zp_player_mmp
    lda #0
    sta zp_turn_lo                   // Even turn

    jsr turn_tick_effects

    lda zp_player_mp
    cmp #5
    bne !t12_fail+
    lda #$01
    sta tc_results + 11
    jmp !t13+
!t12_fail:
    lda #$00
    sta tc_results + 11

    // ==========================================
    // Test 13: Recall from dungeon to town
    // Set dlvl=3, PL_MAX_DLVL=3, recall timer=1 → fires, dlvl becomes 0
    // ==========================================
!t13:
    // Refill keyboard buffer for -more- prompts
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

    // Set player in dungeon at dlvl 3
    lda #3
    sta zp_player_dlvl
    sta player_data + PL_DLEVEL
    sta player_data + PL_MAX_DLVL

    // Place player at (10,10) with floor tile
    lda #10
    sta zp_player_x
    sta zp_player_y
    sta player_data + PL_MAP_X
    sta player_data + PL_MAP_Y
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #10
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y

    // Clear all effects except recall
    lda #0
    sta zp_eff_poison
    sta zp_eff_blind
    sta zp_eff_confuse
    sta zp_eff_paralyze
    sta zp_eff_speed
    sta zp_eff_protect
    sta zp_eff_invis
    sta zp_eff_infra
    sta zp_eff_bless
    sta zp_eff_hero
    sta zp_eff_slow
    sta zp_game_flags

    // Set recall timer to 1 (will fire this tick)
    lda #1
    sta zp_eff_word_recall

    // Set spell type so mana regen doesn't crash
    lda #0
    sta player_data + PL_SPELL_TYPE

    // HP high so death check doesn't trigger
    lda #200
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    lda #0
    sta zp_player_hp_hi
    sta player_data + PL_HP_HI

    jsr turn_tick_effects

    // Verify we're now at town (dlvl 0)
    lda zp_player_dlvl
    cmp #0
    bne !t13_fail+
    lda #$01
    sta tc_results + 12
    jmp !t14+
!t13_fail:
    lda #$00
    sta tc_results + 12

    // ==========================================
    // Test 14: Recall from town to dungeon
    // Set dlvl=0, PL_MAX_DLVL=5, recall timer=1 → fires, dlvl becomes 5
    // ==========================================
!t14:
    // Refill keyboard buffer for -more- prompts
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

    // Set player in town at dlvl 0
    lda #0
    sta zp_player_dlvl
    sta player_data + PL_DLEVEL
    lda #5
    sta player_data + PL_MAX_DLVL

    // Place player at (10,10) with floor tile
    lda #10
    sta zp_player_x
    sta zp_player_y
    sta player_data + PL_MAP_X
    sta player_data + PL_MAP_Y
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #10
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y

    // Clear all effects except recall
    lda #0
    sta zp_eff_poison
    sta zp_eff_blind
    sta zp_eff_confuse
    sta zp_eff_paralyze
    sta zp_eff_speed
    sta zp_eff_protect
    sta zp_eff_invis
    sta zp_eff_infra
    sta zp_eff_bless
    sta zp_eff_hero
    sta zp_eff_slow
    sta zp_game_flags

    // Set recall timer to 1 (will fire this tick)
    lda #1
    sta zp_eff_word_recall

    // Set spell type so mana regen doesn't crash
    lda #0
    sta player_data + PL_SPELL_TYPE

    // HP high so death check doesn't trigger
    lda #200
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    lda #0
    sta zp_player_hp_hi
    sta player_data + PL_HP_HI

    jsr turn_tick_effects

    // Verify we're now at dlvl 5
    lda zp_player_dlvl
    cmp #5
    bne !t14_fail+
    lda #$01
    sta tc_results + 13
    jmp !t20+
!t14_fail:
    lda #$00
    sta tc_results + 13

    // ==========================================
    // Test 20: Retired $5B (now zp_eff_slow) is ignored for MP regen while
    // decrementing normally as slow timer; PFLAG2_REGEN regens MP 3 of 4 turns.
    // ==========================================
!t20:
    // Clear all effects
    lda #0
    sta zp_eff_poison
    sta zp_eff_blind
    sta zp_eff_confuse
    sta zp_eff_paralyze
    sta zp_eff_speed
    sta zp_eff_protect
    sta zp_eff_invis
    sta zp_eff_infra
    sta zp_eff_bless
    sta zp_eff_hero
    sta zp_eff_word_recall
    sta zp_game_flags
    sta player_pflags2

    lda #SPELL_MAGE
    sta player_data + PL_SPELL_TYPE
    lda #5
    sta zp_player_mp
    sta player_data + PL_MANA
    sta zp_eff_slow                  // Active slow must not grant MP regen
    lda #20
    sta zp_player_mmp
    lda #1
    sta zp_turn_lo                   // Odd turn without PFLAG2_REGEN -> no MP regen

    jsr turn_tick_effects

    lda zp_player_mp
    cmp #5
    bne !t20_fail+
    lda zp_eff_slow
    cmp #4                           // Slow timer ticked cleanly
    bne !t20_fail+

    // With PFLAG2_REGEN: turns 0, 1, 2 of 4 regen; turn 3 skips
    lda #0
    sta zp_eff_slow
    lda #PFLAG2_REGEN
    sta player_pflags2
    lda #0
    sta zp_turn_lo
    jsr turn_tick_effects
    lda zp_player_mp
    cmp #6
    bne !t20_fail+
    lda #1
    sta zp_turn_lo
    jsr turn_tick_effects
    lda zp_player_mp
    cmp #7
    bne !t20_fail+
    lda #2
    sta zp_turn_lo
    jsr turn_tick_effects
    lda zp_player_mp
    cmp #8
    bne !t20_fail+
    lda #3
    sta zp_turn_lo
    jsr turn_tick_effects
    lda zp_player_mp
    cmp #8
    bne !t20_fail+

    lda #0
    sta player_pflags2
    lda #$01
    sta tc_results + 14
    jmp !t21+
!t20_fail:
    lda #0
    sta player_pflags2
    lda #$00
    sta tc_results + 14

    // ==========================================
    // Test 21: Word of Recall fizzle (town, never visited dungeon)
    // Set dlvl=0, PL_MAX_DLVL=0, recall timer=1 → fizzle, dlvl stays 0
    // ==========================================
!t21:
    // Refill keyboard buffer for -more- prompts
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

    // Clear all effects except recall
    lda #0
    sta zp_eff_poison
    sta zp_eff_blind
    sta zp_eff_confuse
    sta zp_eff_paralyze
    sta zp_eff_speed
    sta zp_eff_protect
    sta zp_eff_invis
    sta zp_eff_infra
    sta zp_eff_bless
    sta zp_eff_hero
    sta zp_eff_slow
    sta zp_game_flags

    // Set player in town, never been to dungeon
    lda #0
    sta zp_player_dlvl
    sta player_data + PL_DLEVEL
    sta player_data + PL_MAX_DLVL    // Never visited dungeon

    // Set recall timer to 1 (will fire this tick)
    lda #1
    sta zp_eff_word_recall

    // Warrior so mana regen doesn't interfere
    lda #0
    sta player_data + PL_SPELL_TYPE

    // HP high so death check doesn't trigger
    lda #200
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    lda #0
    sta zp_player_hp_hi
    sta player_data + PL_HP_HI

    // Place player at (10,10) with floor tile
    lda #10
    sta zp_player_x
    sta zp_player_y
    sta player_data + PL_MAP_X
    sta player_data + PL_MAP_Y

    jsr turn_tick_effects

    // dlvl should still be 0 (recall fizzled)
    lda zp_player_dlvl
    bne !t21_fail+
    lda #$01
    sta tc_results + 15
    jmp !t22+
!t21_fail:
    lda #$00
    sta tc_results + 15

    // ==========================================
    // Test 22: Visibility room cache sets in lit room and clears in corridor
    // ==========================================
!t22:
    jsr fill_map_rock

    lda #1
    sta zp_player_dlvl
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
    lda #0
    sta room_lit
    lda #0
    sta zp_eff_blind
    lda #1
    sta zp_light_radius
    lda #$ff
    sta vis_cached_room_idx
    jsr draw_dungeon_room
    ldx #0
    jsr light_room_x

    lda #21
    sta zp_player_x
    lda #11
    sta zp_player_y
    jsr update_visibility
    lda vis_cached_room_idx
    cmp #0
    bne !t22_fail+

    lda #30
    sta zp_player_x
    lda #10
    sta zp_player_y
    ldx #10
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #30
    lda #TILE_FLOOR
    sta (zp_ptr0),y
    jsr update_visibility
    lda vis_cached_room_idx
    cmp #$ff
    bne !t22_fail+

    lda #$01
    sta tc_results + 16
    jmp !t23+
!t22_fail:
    lda #$00
    sta tc_results + 16

    // ==========================================
    // Test 23: Room membership is interior-only
    // ==========================================
!t23:
    lda #20
    sta room_x
    lda #10
    sta room_y
    lda #5
    sta room_w
    lda #3
    sta room_h

    lda #19                     // Left perimeter wall: outside
    sta zp_player_x
    lda #10
    sta zp_player_y
    ldx #0
    jsr uv_player_in_room_x
    bcs !t23_fail+

    lda #20                     // Top perimeter wall: outside
    sta zp_player_x
    lda #9
    sta zp_player_y
    ldx #0
    jsr uv_player_in_room_x
    bcs !t23_fail+

    lda #20                     // Interior floor: inside
    sta zp_player_x
    lda #10
    sta zp_player_y
    ldx #0
    jsr uv_player_in_room_x
    bcc !t23_fail+

    lda #18                     // Two tiles left: outside
    sta zp_player_x
    lda #10
    sta zp_player_y
    ldx #0
    jsr uv_player_in_room_x
    bcs !t23_fail+

    lda #20                     // Two tiles above: outside
    sta zp_player_x
    lda #8
    sta zp_player_y
    ldx #0
    jsr uv_player_in_room_x
    bcs !t23_fail+

    lda #$01
    sta tc_results + 17
    jmp !t24+
!t23_fail:
    lda #$00
    sta tc_results + 17

    // ==========================================
    // Test 24: Dark-room pickup redraw must not change unrelated viewport tiles
    // Walk inside a dark room using local redraws, then pick up an item hidden
    // under the player and force a full redraw. The viewport image should stay
    // identical because the player already masked the item.
    // ==========================================
!t24:
    jsr tv_setup_dark_room

    lda #5
    sta tv_step_idx
!t24_walk:
    lda zp_player_x
    sta tv_prev_x
    lda zp_player_y
    sta tv_prev_y
    sta old_player_y
    lda tv_prev_x
    sta old_player_x

    inc zp_player_x
    lda zp_player_x
    sta player_data + PL_MAP_X
    lda zp_player_y
    sta player_data + PL_MAP_Y

    jsr update_visibility
    jsr viewport_update
    jsr render_local_area

    dec tv_step_idx
    bne !t24_walk-

    lda zp_player_x
    sta fi_add_x
    lda zp_player_y
    sta fi_add_y
    lda #ITEM_SLOT_POTION_OF_CURE_LIGHT_WOUNDS                     // Cure Light Wounds potion
    sta fi_add_id
    lda #1
    sta fi_add_qty
    lda #0
    sta fi_add_qty_hi
    sta fi_add_p1
    sta fi_add_flags
    sta fi_add_ego
    jsr floor_item_add
    bcs !t24_item_ok+
    jmp !t24_fail+
!t24_item_ok:
    lda #0
    sta zp_temp0
    lda zp_player_x
    sta zp_temp0
    lda zp_player_y
    sta zp_temp1
    jsr render_single_tile

    // Normalize the viewport before snapshot so the comparison isolates
    // the pickup/full-redraw behavior rather than prior local-redraw drift.
    // Two fixed sentinel tiles are enough here because the player already
    // masked the picked-up item; unrelated viewport corners must stay stable.
    jsr render_viewport
    lda $0451
    sta tv_snapshot_lo
    lda $0746
    sta tv_snapshot_hi
    // Strength to carry it: the zeroed fixture's STR 0 has a weight limit
    // of 0 (VMS weight_limit, inv_add_carried) and refuses the potion.
    lda #10
    sta player_data + PL_STR_CUR
    jsr item_pickup
    bcs !t24_pickup_ok+
    jmp !t24_fail+
!t24_pickup_ok:
    jsr render_viewport
    lda $0451
    cmp tv_snapshot_lo
    bne !t24_fail+
    lda $0746
    cmp tv_snapshot_hi
    bne !t24_fail+

    lda #$01
    sta tc_results + 18
    jmp !t25+
!t24_fail:
    lda #$00
    sta tc_results + 18

    // ==========================================
    // Test 25: eff_light_room must synchronize room_lit and tile FLAG_LIT
    // ==========================================
!t25:
    jsr tv_setup_dark_room
    jsr eff_light_room

    lda vis_room_revealed
    cmp #1
    bne !t25_fail+

    lda room_lit
    cmp #1
    bne !t25_fail+

    ldx #12
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #24
    lda (zp_ptr0),y
    and #FLAG_LIT
    beq !t25_fail+

    ldy #19                     // Left wall of the room rectangle
    lda (zp_ptr0),y
    and #FLAG_LIT
    beq !t25_fail+

    lda #$01
    sta tc_results + 19
    jmp !t26+
!t25_fail:
    lda #$00
    sta tc_results + 19

    // ==========================================
    // Test 26: look should flash the found visible target cell once
    // ==========================================
!t26:
    jsr tv_setup_dark_room
    :PatchJump(get_direction_target, test_get_direction_target_east)
    :PatchJump(screen_flash_at, test_screen_flash_at)

    lda #0
    sta tlk_flash_calls

    // Place a visible item one tile east of the player.
    lda #23
    sta fi_add_x
    lda #12
    sta fi_add_y
    lda #ITEM_SLOT_POTION_OF_CURE_LIGHT_WOUNDS                     // Cure Light Wounds potion
    sta fi_add_id
    lda #1
    sta fi_add_qty
    lda #0
    sta fi_add_qty_hi
    sta fi_add_p1
    sta fi_add_flags
    sta fi_add_ego
    jsr floor_item_add
    bcc !t26_fail+

    jsr msg_clear
    jsr do_look

    lda tlk_flash_calls
    cmp #1
    bne !t26_fail+
    lda tlk_flash_row
    cmp #11
    bne !t26_fail+
    lda tlk_flash_col
    cmp #21
    bne !t26_fail+

    lda #$01
    sta tc_results + 20
    jmp !t27+
!t26_fail:
    lda #$00
    sta tc_results + 20

    // ==========================================
    // Test 27: look must not reveal monsters on remembered dark tiles
    // ==========================================
!t27:
    jsr tv_setup_dark_room
    lda #0
    sta tlk_flash_calls

    // Mark the second tile east as remembered but still dark.
    ldx #12
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #24
    :MapRead_ptr0_y()
    ora #FLAG_VISITED
    :MapWrite_ptr0_y()

    // Spawn a monster on that remembered tile.
    lda #24
    sta ms_spawn_x
    lda #12
    sta ms_spawn_y
    lda #1
    jsr monster_spawn_one
    bcc !t27_fail+

    jsr msg_clear
    jsr do_look

    lda $0408                   // "You see n..." vs "You see a..."
    cmp #'n'
    bne !t27_fail+
    lda tlk_flash_calls
    bne !t27_fail+

    lda #$01
    sta tc_results + 21
    jmp !t28+
!t27_fail:
    lda #$00
    sta tc_results + 21
    jmp !t28+

    // ==========================================
    // Test 28: look should preserve closed-door terrain messaging across flash
    // ==========================================
!t28:
    jsr tv_setup_dark_room
    lda #0
    sta tlk_flash_calls

    ldx #12
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #23
    lda #TILE_DOOR_CLOSED | FLAG_VISITED | FLAG_LIT
    :MapWrite_ptr0_y()

    jsr msg_clear
    jsr do_look

    lda $040a                   // "You see a c..."
    cmp #'c'
    bne !t28_fail+

    :PatchJump(get_direction_target, test_get_direction_target_ne)
    lda #0
    sta tlk_flash_calls

    ldx #11
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #22
    lda #TILE_WALL_H | FLAG_VISITED | FLAG_LIT
    :MapWrite_ptr0_y()
    ldy #23
    lda #TILE_WALL_H | FLAG_VISITED | FLAG_LIT
    :MapWrite_ptr0_y()

    ldx #12
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #23
    lda #TILE_WALL_H | FLAG_VISITED | FLAG_LIT
    :MapWrite_ptr0_y()

    jsr msg_clear
    jsr do_look

    lda $0408                   // "You see n..." instead of blocked lit wall
    cmp #'n'
    bne !t28_fail+
    lda tlk_flash_calls
    bne !t28_fail+

    :PatchJump(get_direction_target, test_get_direction_target_east)

    lda #$01
    sta tc_results + 22
    jmp !t29+
!t28_fail:
    :PatchJump(get_direction_target, test_get_direction_target_east)
    lda #$00
    sta tc_results + 22

    // ==========================================
    // Test 29: look should preserve trap terrain messaging across flash
    // ==========================================
!t29:
    jsr tv_setup_dark_room
    lda #0
    sta tlk_flash_calls

    ldx #12
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #23
    lda #TILE_TRAP | FLAG_VISITED | FLAG_LIT
    :MapWrite_ptr0_y()

    jsr msg_clear
    jsr do_look

    lda $040a                   // "You see a t..."
    cmp #'t'
    bne !t29_fail+

    lda #$01
    sta tc_results + 23
    jmp !t30+
!t29_fail:
    lda #$00
    sta tc_results + 23

    // ==========================================
    // Test 30: look should prefer wall terrain over stale wall occupants/items
    // ==========================================
!t30:
    jsr tv_setup_dark_room
    lda #0
    sta tlk_flash_calls

    lda #23
    sta ms_spawn_x
    lda #12
    sta ms_spawn_y
    lda #57                     // Mean-Looking Mercenary
    jsr monster_spawn_one
    bcc !t30_fail+

    ldx #12
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #23
    lda #TILE_WALL_H | FLAG_VISITED | FLAG_LIT
    :MapWrite_ptr0_y()

    lda #23
    sta fi_add_x
    lda #12
    sta fi_add_y
    lda #ITEM_SLOT_GOLD_SMALL                      // Gold (small)
    sta fi_add_id
    lda #1
    sta fi_add_qty
    lda #0
    sta fi_add_qty_hi
    sta fi_add_p1
    sta fi_add_flags
    sta fi_add_ego
    jsr floor_item_add
    bcc !t30_fail+

    jsr msg_clear
    jsr do_look

    lda $040a                   // "You see a w..."
    cmp #'w'
    bne !t30_fail+

    lda #$01
    sta tc_results + 24
    jmp !t31+
!t30_fail:
    lda #$00
    sta tc_results + 24

    // ==========================================
    // Test 31: look should still report floor gold as an item
    // ==========================================
!t31:
    jsr tv_setup_dark_room
    lda #0
    sta tlk_flash_calls

    lda #23
    sta fi_add_x
    lda #12
    sta fi_add_y
    lda #ITEM_SLOT_GOLD_SMALL                      // Gold (small)
    sta fi_add_id
    lda #1
    sta fi_add_qty
    lda #0
    sta fi_add_qty_hi
    sta fi_add_p1
    sta fi_add_flags
    sta fi_add_ego
    jsr floor_item_add
    bcc !t31_fail+

    jsr msg_clear
    jsr do_look

    lda $040a                   // "You see a G..."
    cmp #'G'
    bne !t31_fail+

    lda #$01
    sta tc_results + 25
    jmp !t32+
!t31_fail:
    lda #$00
    sta tc_results + 25

    // ==========================================
    // Test 32: Non-confused movement obeys the command direction
    // Regresses player_try_move entry bookkeeping.
    // ==========================================
!t32:
    lda #20
    sta zp_player_x
    sta player_data + PL_MAP_X
    sta zp_player_y
    sta player_data + PL_MAP_Y

    ldx #17
!t32_fill_y:
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #17
!t32_fill_x:
    lda #TILE_FLOOR | FLAG_LIT
    sta (zp_ptr0),y
    iny
    cpy #24
    bcc !t32_fill_x-
    inx
    cpx #24
    bcc !t32_fill_y-

    lda #0
    sta zp_eff_confuse
    lda #$ff
    sta zp_run_dir

    lda #CMD_MOVE_E
    jsr player_try_move
    bcc !t32_fail+
    lda zp_player_x
    cmp #21
    bne !t32_fail+
    lda zp_player_y
    cmp #20
    bne !t32_fail+
    lda player_move_relocated
    cmp #1
    bne !t32_fail+
    lda #$01
    sta tc_results + 26
    jmp !t33+
!t32_fail:
    lda #$00
    sta tc_results + 26

    // ==========================================
    // Test 33: Closed doorway blocks lit-room monster sight
    // Regresses diagonal LOS leaking around a closed door near the player.
    // ==========================================
!t33:
    jsr fill_map_rock
    jsr monster_init_table
    lda #0
    sta eff_detect_timer
    sta zp_eff_blind
    sta zp_eff_infra
    sta zp_player_race
    lda #1
    sta zp_player_dlvl
    lda #5
    sta zp_light_radius
    sta player_data + PL_LIGHT_RAD
    lda #20
    sta zp_player_x
    sta player_data + PL_MAP_X
    lda #12
    sta zp_player_y
    sta player_data + PL_MAP_Y

    ldx #11
!t33_rows:
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #11
!t33_cols:
    lda #TILE_FLOOR | FLAG_VISITED | FLAG_LIT
    sta (zp_ptr0),y
    iny
    cpy #18
    bcc !t33_cols-
    inx
    cpx #15
    bcc !t33_rows-

    ldx #12
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #18
    lda #TILE_DOOR_CLOSED | FLAG_VISITED | FLAG_LIT
    sta (zp_ptr0),y
    ldy #19
    lda #TILE_FLOOR | FLAG_VISITED | FLAG_LIT
    sta (zp_ptr0),y
    ldy #20
    sta (zp_ptr0),y

    ldx #13
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #17
    lda #TILE_FLOOR | FLAG_VISITED | FLAG_LIT | FLAG_OCCUPIED
    sta (zp_ptr0),y

    lda #17
    sta monster_table + MX_X
    lda #13
    sta monster_table + MX_Y
    lda #1
    sta monster_table + MX_TYPE
    lda #MF_AWAKE
    sta monster_table + MX_FLAGS
    lda #CF_INFRA
    sta cr_mflags + 1

    jsr update_visibility
    lda monster_table + MX_FLAGS
    and #MF_VISIBLE
    bne !t33_fail+
    lda #$01
    sta tc_results + 27
    jmp !t34+
!t33_fail:
    lda #$00
    sta tc_results + 27

    // ==========================================
    // Test 34: Look reports an infravision-visible monster past dark floor
    // Regresses look stopping before MF_VISIBLE monsters on non-lit tiles.
    // ==========================================
!t34:
    jsr tv_setup_dark_room
    :PatchJump(get_direction_target, test_get_direction_target_north)
    :PatchJump(screen_flash_at, test_screen_flash_at)

    lda #0
    sta tlk_flash_calls

    lda #22
    sta zp_player_x
    sta player_data + PL_MAP_X
    lda #14
    sta zp_player_y
    sta player_data + PL_MAP_Y

    lda #22
    sta ms_spawn_x
    lda #10
    sta ms_spawn_y
    lda #24                     // Ogre
    jsr monster_spawn_one
    bcc !t34_fail+

    lda monster_table + MX_FLAGS
    ora #MF_VISIBLE
    sta monster_table + MX_FLAGS

    jsr msg_clear
    jsr do_look

    lda $0408                   // "You see n..." vs "You see a..."
    cmp #'n'
    beq !t34_fail+
    lda tlk_flash_calls
    cmp #1
    bne !t34_fail+
    lda tlk_flash_row
    cmp #9
    bne !t34_fail+
    lda tlk_flash_col
    cmp #20
    bne !t34_fail+

    lda #$01
    sta tc_results + 28
    jmp !t35+
!t34_fail:
    lda #$00
    sta tc_results + 28

    // ==========================================
    // Test 35: Adjacent diagonal monster across a wall corner is visible
    // VMS Moria los and Umoria los() treat any square within one step as
    // in line of sight, so a monster that can attack across the corner is
    // seen (MON-010; supersedes the PR #46 corner-hidden expectation).
    // ==========================================
!t35:
    jsr fill_map_rock
    jsr monster_init_table
    lda #0
    sta eff_detect_timer
    sta zp_eff_blind
    sta zp_eff_infra
    sta zp_player_race
    lda #1
    sta zp_player_dlvl
    lda #5
    sta zp_light_radius
    sta player_data + PL_LIGHT_RAD
    lda #20
    sta zp_player_x
    sta player_data + PL_MAP_X
    lda #12
    sta zp_player_y
    sta player_data + PL_MAP_Y

    ldx #12
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda #TILE_FLOOR | FLAG_VISITED | FLAG_LIT
    sta (zp_ptr0),y
    ldy #21
    lda #TILE_WALL_H | FLAG_VISITED | FLAG_LIT
    sta (zp_ptr0),y

    ldx #11
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda #TILE_WALL_H | FLAG_VISITED | FLAG_LIT
    sta (zp_ptr0),y
    ldy #21
    lda #TILE_FLOOR | FLAG_VISITED | FLAG_LIT
    sta (zp_ptr0),y

    lda #21
    sta ms_spawn_x
    lda #11
    sta ms_spawn_y

    lda #1
    jsr monster_spawn_one
    bcc !t35_fail+
    jsr update_visibility
    lda monster_table + MX_FLAGS
    and #MF_VISIBLE
    beq !t35_fail+
    lda #$01
    sta tc_results + 29
    jmp !t36+
!t35_fail:
    lda #$00
    sta tc_results + 29

    // ==========================================
    // Test 36: Final diagonal open doorway target remains visible
    // The corner blocker test above has both orthogonal side cells closed;
    // an open doorway edge with one open side must not be over-blocked.
    // ==========================================
!t36:
    jsr fill_map_rock
    jsr monster_init_table
    lda #0
    sta eff_detect_timer
    sta zp_eff_blind
    sta zp_eff_infra
    sta zp_player_race
    lda #1
    sta zp_player_dlvl
    lda #5
    sta zp_light_radius
    sta player_data + PL_LIGHT_RAD
    lda #20
    sta zp_player_x
    sta player_data + PL_MAP_X
    lda #12
    sta zp_player_y
    sta player_data + PL_MAP_Y

    ldx #12
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda #TILE_FLOOR | FLAG_VISITED | FLAG_LIT
    sta (zp_ptr0),y
    ldy #21
    lda #TILE_FLOOR | FLAG_VISITED | FLAG_LIT
    sta (zp_ptr0),y

    ldx #11
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #20
    lda #TILE_WALL_H | FLAG_VISITED | FLAG_LIT
    sta (zp_ptr0),y
    ldy #21
    lda #TILE_DOOR_OPEN | FLAG_VISITED | FLAG_LIT
    sta (zp_ptr0),y

    lda #21
    sta ms_spawn_x
    lda #11
    sta ms_spawn_y

    lda #1
    jsr monster_spawn_one
    bcc !t36_fail+
    jsr update_visibility
    lda monster_table + MX_FLAGS
    and #MF_VISIBLE
    beq !t36_fail+
    lda #$01
    sta tc_results + 30
    jmp !tests_done+
!t36_fail:
    lda #$00
    sta tc_results + 30
!tests_done:
    jmp test_finish

tv_setup_dark_room:
    jsr fill_map_rock
    jsr item_init_floor
    jsr monster_init_table
    lda #0
    sta vis_room_revealed
    lda #$ff
    sta vis_cached_room_idx
    lda #0
    sta room_count

    lda #1
    sta room_count
    lda #20
    sta room_x
    sta dg_room_x
    lda #10
    sta room_y
    sta dg_room_y
    lda #10
    sta room_w
    sta dg_room_w
    lda #6
    sta room_h
    sta dg_room_h
    lda #0
    sta room_lit
    jsr draw_dungeon_room
    jsr darken_rooms

    lda #22
    sta zp_player_x
    sta player_data + PL_MAP_X
    lda #12
    sta zp_player_y
    sta player_data + PL_MAP_Y
    lda #1
    sta zp_player_dlvl
    lda #0
    sta zp_eff_blind
    lda #1
    sta zp_light_radius
    sta player_data + PL_LIGHT_RAD
    lda #COL_BLACK
    sta zp_text_color
    jsr screen_clear
    jsr update_visibility
    jsr viewport_update
    jsr render_viewport
    rts

effects_test_body_end:

.assert "Effects test stays below MAP_BASE", effects_test_body_end <= MAP_BASE, true
.assert "Effects result buffer stays under KERNAL ROM", tc_results + 31 <= $10000, true
