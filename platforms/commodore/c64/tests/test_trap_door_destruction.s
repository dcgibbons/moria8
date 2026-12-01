// test_trap_door_destruction.s — Focused runtime tests for the Trap/Door Destruction spell row

.pc = $0801 "BASIC Stub"
:BasicUpstart2(test_bootstrap)

.pc = $E000 "Result Buffer"
tc_results: .fill 6, $ff

.pc = $080E "Test Code"

.encoding "screencode_mixed"

test_bootstrap:
    :BankOutBasic()
    jmp test_start

test_finish:
    sei
    :BankOutBasic()
    :BankOutKernal()
    ldx #5
!copy:
    lda tc_results,x
    sta $0400,x
    dex
    bpl !copy-
    :BankInKernal()
    brk

.pc = $0840 "Main"

.segmentdef TestCreateOverlay [start=$D000, min=$D000, max=$DFFF]
.segmentdef TestUnusedMonsterMagic [start=$E100, min=$E100, max=$FFF9]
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
.segment TestUnusedMonsterMagic
#import "../../../../core/6502/monster_ai.s"
.segment Default
#import "../../../../core/6502/recall.s"
// Monster spells and breath are not exercised here: out of the way above
// the I/O hole (the element touches, 2026-11-11, took the body past MAP_BASE).
.segment TestUnusedMonsterMagic
#import "../../../../core/6502/monster_magic.s"
.segment Default
#define HAL_PLATFORM_ITEM_CAT_CUSTOM
#import "../../../../core/6502/item.s"
hal_item_cat_read_byte:
    brk
#import "../../../../core/6502/special_rooms.s"
.segment TestCreateOverlay
#import "../../../../core/6502/ego_items.s"
.segment Default
#import "../../../../core/6502/special_rooms_stubs.s"
#import "../../../../core/6502/player_items.s"
// spell_effects.s owns df_target_from_dir and adj_dir_idx, which
// eff_destroy_traps_doors runs and writes: resident RAM, not parked.
#import "../../../../core/6502/projectile.s"
#import "../../../../core/6502/spell_effects.s"
#import "../../../../core/6502/spell_effects_overlay.s"
#import "../../../../core/6502/spell_data.s"
#import "../../../../core/6502/player_magic_state.s"
#import "../../../../core/6502/player_magic_state_ops.s"
#import "../../../../core/6502/player_magic.s"
.segment TestCreateOverlay
#import "../dungeon_render.s"
.segment Default
#import "../../../../core/6502/dungeon_los.s"
#import "../../../../core/6502/player_move.s"
// combat.s runs: trap_apply_damage builds "You take N damage." with its
// message helpers (huff_append_combat, combat_append_decimal,
// cmb_term_and_print; 2026-11-16), so it is resident, not parked.
#import "../../../../core/6502/combat.s"
.segment TestUnusedMonsterMagic
#import "../../../../core/6502/scene_mat_tile.s"
.segment Default
.segment TestCreateOverlay
mad_dmg_hi: .byte 0
mon_atk_acid_armour:
mon_atk_apply_damage_16:
monster_attack_player:
    brk
#import "../../../../core/6502/turn.s"
.segment Default
td_death_calls: .byte 0
player_death_check:
    inc td_death_calls
    rts
#import "../../../../core/6502/ui_trampoline_stubs.s"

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

press_key_str:
    .text "PRESS ANY KEY" ; .byte 0

ttdd_spell_exec_calls: .byte 0
ttdd_huff_calls: .byte 0
ttdd_last_huff_id: .byte 0
ttdd_last_spell_idx: .byte $ff

.macro PatchJump(target, replacement) {
    lda #$4c
    sta target
    lda #<replacement
    sta target + 1
    lda #>replacement
    sta target + 2
}

test_huff_print_msg:
    stx ttdd_last_huff_id
    inc ttdd_huff_calls
    rts

test_tramp_trap_door_destruction_execute:
    inc ttdd_spell_exec_calls
    lda pm_spell_idx
    sta ttdd_last_spell_idx
    jsr eff_destroy_traps_doors
    rts

td_seq:        .byte 0
td_more_calls: .byte 0
td_key_calls:  .byte 0
td_tele_calls: .byte 0
td_more_seq:   .byte 0
td_key_seq:    .byte 0
td_tele_seq:   .byte 0
td_tele_msg:   .byte 0

test_td_msg_show_more:
    inc td_more_calls
    inc td_seq
    lda td_seq
    sta td_more_seq
    rts

test_td_input_get_key:
    inc td_key_calls
    inc td_seq
    lda td_seq
    sta td_key_seq
    lda #$20
    rts

test_td_scroll_teleport_level_exec:
    inc td_tele_calls
    inc td_seq
    lda td_seq
    sta td_tele_seq
    lda zp_msg_flags
    sta td_tele_msg
    rts

test_td_reset_case:
    jsr test_reset_trap_door_destruction_state
    jsr msg_init
    lda #COL_LGREY
    sta zp_text_color
    lda #0
    sta player_pflags
    sta zp_game_flags
    sta zp_player_hp_hi
    sta zp_player_mhp_hi
    sta zp_death_source
    sta td_seq
    sta td_more_calls
    sta td_key_calls
    sta td_tele_calls
    sta td_death_calls
    sta td_more_seq
    sta td_key_seq
    sta td_tele_seq
    sta td_tele_msg
    lda #200
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    sta zp_player_mhp_lo
    sta player_data + PL_MHP_LO
    lda #1
    sta zp_player_dlvl
    sta player_data + PL_DLEVEL
    sta player_data + PL_MAX_DLVL
    sta trap_count
    lda #22
    sta trap_x
    lda #12
    sta trap_y
    lda #TRAP_TRAP_DOOR
    sta trap_type
    rts

// Verify common surviving trap-door invariants: msg_show_more -> input_get_key
// -> scroll_teleport_level_exec (1 -> 2 -> 3), no death, dlvl advanced to 2.
// Output: carry set on pass, carry clear on fail.
test_td_check_survive_order:
    lda td_more_calls
    cmp #1
    bne !cso_fail+
    lda td_key_calls
    cmp #1
    bne !cso_fail+
    lda td_tele_calls
    cmp #1
    bne !cso_fail+
    lda td_death_calls
    bne !cso_fail+
    lda td_more_seq
    cmp #1
    bne !cso_fail+
    lda td_key_seq
    cmp #2
    bne !cso_fail+
    lda td_tele_seq
    cmp #3
    bne !cso_fail+
    lda zp_player_dlvl
    cmp #2
    bne !cso_fail+
    sec
    rts
!cso_fail:
    clc
    rts

test_pm_select_book:
    lda #1
    sta pm_book_idx
    lda #<book_mask_1
    sta pm_book_mask_lo
    lda #>book_mask_1
    sta pm_book_mask_hi
    sec
    rts

test_pm_prompt_visible_spell_choice:
    lda #9
    sta pm_spell_idx
    sec
    rts

test_pm_validate_selected_spell:
    lda #5
    sta pm_cost_tmp
    sec
    rts

test_calc_spell_failure_success:
    clc
    rts

test_calc_spell_failure_fail:
    sec
    rts

test_write_tile:
    stx zp_ptr1
    sty zp_ptr1_hi
    pha
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy zp_ptr1_hi
    pla
    sta (zp_ptr0),y
    rts

test_read_tile:
    stx zp_ptr1
    sty zp_ptr1_hi
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy zp_ptr1_hi
    lda (zp_ptr0),y
    rts

test_reset_trap_door_destruction_state:
    jsr player_init
    lda #0
    sta ttdd_spell_exec_calls
    sta ttdd_huff_calls
    sta ttdd_last_huff_id
    sta vis_room_revealed
    lda #$ff
    sta ttdd_last_spell_idx
    sta vis_cached_room_idx

    lda #CLASS_MAGE
    sta player_data + PL_CLASS
    lda #SPELL_MAGE
    sta pm_spell_type
    sta player_data + PL_SPELL_TYPE
    lda #50
    sta zp_player_lvl
    sta player_data + PL_LEVEL
    lda #18
    sta player_data + PL_INT_CUR
    lda #20
    sta zp_player_mp
    sta player_data + PL_MANA
    sta zp_player_mmp
    sta player_data + PL_MAX_MANA

    lda #0
    sta player_data + PL_SPELLS_LEARNT_0
    lda #$02
    sta player_data + PL_SPELLS_LEARNT_1
    lda #0
    sta player_data + PL_SPELLS_LEARNT_2
    sta player_data + PL_SPELLS_LEARNT_3
    sta player_data + PL_SPELLS_WORKED_0
    sta player_data + PL_SPELLS_WORKED_1
    sta player_data + PL_SPELLS_WORKED_2
    sta player_data + PL_SPELLS_WORKED_3

    lda #22
    sta zp_player_x
    sta player_data + PL_MAP_X
    lda #12
    sta zp_player_y
    sta player_data + PL_MAP_Y
    lda #1
    sta zp_player_dlvl
    lda #0
    sta trap_count
    rts

test_setup_adjacent_destruction_map:
    jsr fill_map_rock
    lda #0
    sta vis_room_revealed

    lda #TILE_FLOOR
    ldx #11
!rows:
    cpx #14
    bcs !room_done+
    ldy #21
!cols:
    jsr test_write_tile
    iny
    cpy #24
    bcc !cols-
    inx
    jmp !rows-
!room_done:

    lda #TILE_SECRET
    ldx #11
    ldy #22
    jsr test_write_tile

    lda #TILE_DOOR_CLOSED
    ldx #12
    ldy #23
    jsr test_write_tile

    lda #TILE_TRAP
    ldx #13
    ldy #22
    jsr test_write_tile

    lda #2
    sta trap_count
    lda #22
    sta trap_x
    lda #13
    sta trap_y
    lda #0
    sta trap_type
    lda #30
    sta trap_x + 1
    lda #13
    sta trap_y + 1
    lda #1
    sta trap_type + 1
    rts

test_setup_no_effect_map:
    jsr fill_map_rock
    lda #0
    sta vis_room_revealed

    lda #TILE_FLOOR
    ldx #11
!rows:
    cpx #14
    bcs !room_done+
    ldy #21
!cols:
    jsr test_write_tile
    iny
    cpy #24
    bcc !cols-
    inx
    jmp !rows-
!room_done:

    lda #TILE_DOOR_OPEN
    ldx #11
    ldy #22
    jsr test_write_tile

    lda #TILE_FLOOR
    ldx #13
    ldy #22
    jsr test_write_tile

    lda #TILE_DOOR_CLOSED
    ldx #12
    ldy #30
    jsr test_write_tile

    lda #1
    sta trap_count
    lda #30
    sta trap_x
    lda #13
    sta trap_y
    lda #0
    sta trap_type
    rts

// stubs after dropping ui imports (map-overlap boundary)
put_stat_val:
    rts

// stubs after dropping ui imports (map-overlap boundary)
ui_clear_full_screen_safe:
    rts
ui_help_clear_all:
    rts

// stubs after dropping ui imports (map-overlap boundary)
status_draw:
    rts
status_mark_dirty:
    rts

// ============================================================
// test_vms_traps — tests 4-5: trap count and pit damage follow VMS.
// ============================================================
tvt_trials:   .byte 0
tvt_max:      .byte 0
tvt_min:      .byte 0
tvt_idx:      .byte 0
// Test 5 depths and their VMS alloc_level = clamp(dlvl/3, 2, 10).
tvt_dlvls:  .byte 1, 5, 8, 9, 15, 30, 50
tvt_allocs: .byte 2, 2, 2, 3, 5, 10, 10

test_vms_traps:
    jsr test_reset_trap_door_destruction_state
    // Test 4: an open pit rolls 2d6, as VMS open and covered pits
    // (values.inc trap_lista '2d6'): forty pits from 200 HP each take
    // 2-12, and some take more than 4 (forty rolls all at most 4 under
    // 2d6 has odds ~1 in 10^37; the old 1d4 never exceeds 4).
    lda #40
    sta tvt_trials
    lda #0
    sta tvt_max
!t4_loop:
    lda #200
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    sta zp_player_mhp_lo
    sta player_data + PL_MHP_LO
    lda #0
    sta zp_player_hp_hi
    sta player_data + PL_HP_HI
    sta zp_player_mhp_hi
    sta player_data + PL_MHP_LO + 1
    sta zp_game_flags
    sta zp_msg_flags
    lda #4
    sta $c6
    lda #$20
    sta $0277
    sta $0278
    sta $0279
    sta $027a
    lda #1
    sta trap_count
    lda #TRAP_OPEN_PIT
    sta trap_type
    // The damage number prints at the cursor huff_print_msg (stubbed
    // here) would have placed: put it on the message row.
    lda #0
    sta zp_cursor_row
    sta zp_cursor_col
    jsr screen_set_cursor
    ldx #0
    jsr trap_trigger
    lda zp_player_hp_hi
    bne !t4_fail+
    lda #200
    sec
    sbc zp_player_hp_lo          // damage taken
    cmp #2
    bcc !t4_fail+
    cmp #13
    bcs !t4_fail+
    cmp tvt_max
    bcc !t4_next+
    sta tvt_max
!t4_next:
    dec tvt_trials
    bne !t4_loop-
    lda tvt_max
    cmp #5
    bcc !t4_fail+
    lda #$01
    .byte $2c                    // bit abs: skip the fail value
!t4_fail:
    lda #$00
    sta tc_results + 3

    // Test 5: place_traps places VMS randint(alloc_level) traps,
    // alloc_level = clamp(dlvl/3, 2, 10) (generate.inc:854-866): over 60
    // levels at each depth every count is 1..alloc_level and both ends
    // occur. The old 2..dlvl+2 fails at DL1 (3 > 2) and never places 1.
    lda #TILE_FLOOR
    jsr map_bulk_fill_all            // every tile a free floor
    lda #0
    sta tvt_idx
!t5_depth:
    ldx tvt_idx
    lda tvt_dlvls,x
    sta zp_player_dlvl
    lda #60
    sta tvt_trials
    lda #$ff
    sta tvt_min
    lda #0
    sta tvt_max
!t5_trial:
    jsr place_traps
    lda trap_count
    beq !t5_fail+
    ldx tvt_idx
    cmp tvt_allocs,x
    beq !t5_in_range+
    bcs !t5_fail+
!t5_in_range:
    cmp tvt_min
    bcs !t5_not_min+
    sta tvt_min
!t5_not_min:
    cmp tvt_max
    bcc !t5_not_max+
    sta tvt_max
!t5_not_max:
    dec tvt_trials
    bne !t5_trial-
    lda tvt_min
    cmp #1
    bne !t5_fail+
    ldx tvt_idx
    lda tvt_max
    cmp tvt_allocs,x
    bne !t5_fail+
    inc tvt_idx
    lda tvt_idx
    cmp #tvt_allocs - tvt_dlvls
    bne !t5_depth-
    lda #$01
    .byte $2c                    // bit abs: skip the fail value
!t5_fail:
    lda #$00
    sta tc_results + 4
    lda #0
    sta trap_count
    rts

test_start:
    :PatchJump(huff_print_msg, test_huff_print_msg)
    :PatchJump(test_spell_execute_selected, test_tramp_trap_door_destruction_execute)
    :PatchJump(pm_select_book, test_pm_select_book)
    :PatchJump(pm_prompt_visible_spell_choice, test_pm_prompt_visible_spell_choice)
    :PatchJump(pm_validate_selected_spell, test_pm_validate_selected_spell)
    jsr test_vms_traps

    // Test 1: successful cast opens adjacent secret/closed doors, removes the
    // adjacent trap from map+table, stays message-light, spends 5 mana, and
    // marks spell slot 9 worked in byte 1.
    :PatchJump(calc_spell_failure, test_calc_spell_failure_success)
    jsr test_reset_trap_door_destruction_state
    jsr test_setup_adjacent_destruction_map
    jsr player_cast_spell
    bcs !t1_ok0+
    lda #$00
    sta tc_results + 0
    jmp !t2+
!t1_ok0:
    lda ttdd_spell_exec_calls
    cmp #1
    beq !t1_ok1+
    lda #$00
    sta tc_results + 0
    jmp !t2+
!t1_ok1:
    lda ttdd_last_spell_idx
    cmp #9
    beq !t1_ok2+
    lda #$00
    sta tc_results + 0
    jmp !t2+
!t1_ok2:
    lda ttdd_huff_calls
    beq !t1_ok3+
    lda #$00
    sta tc_results + 0
    jmp !t2+
!t1_ok3:
    lda zp_player_mp
    cmp #15
    beq !t1_ok4+
    lda #$00
    sta tc_results + 0
    jmp !t2+
!t1_ok4:
    lda player_data + PL_MANA
    cmp #15
    beq !t1_ok5+
    lda #$00
    sta tc_results + 0
    jmp !t2+
!t1_ok5:
    lda player_data + PL_SPELLS_WORKED_1
    and #$02
    bne !t1_ok6+
    lda #$00
    sta tc_results + 0
    jmp !t2+
!t1_ok6:
    lda vis_room_revealed
    cmp #1
    beq !t1_ok7+
    lda #$00
    sta tc_results + 0
    jmp !t2+
!t1_ok7:

    ldx #11
    ldy #22
    jsr test_read_tile
    and #TILE_TYPE_MASK
    cmp #TILE_DOOR_OPEN
    beq !t1_ok8+
    lda #$00
    sta tc_results + 0
    jmp !t2+
!t1_ok8:
    ldx #11
    ldy #22
    jsr test_read_tile
    and #FLAG_VISITED
    bne !t1_ok9+
    lda #$00
    sta tc_results + 0
    jmp !t2+
!t1_ok9:

    ldx #12
    ldy #23
    jsr test_read_tile
    and #TILE_TYPE_MASK
    cmp #TILE_DOOR_OPEN
    beq !t1_ok10+
    lda #$00
    sta tc_results + 0
    jmp !t2+
!t1_ok10:
    ldx #12
    ldy #23
    jsr test_read_tile
    and #FLAG_VISITED
    bne !t1_ok11+
    lda #$00
    sta tc_results + 0
    jmp !t2+
!t1_ok11:

    ldx #13
    ldy #22
    jsr test_read_tile
    and #TILE_TYPE_MASK
    cmp #TILE_FLOOR
    beq !t1_ok12+
    lda #$00
    sta tc_results + 0
    jmp !t2+
!t1_ok12:
    lda trap_count
    cmp #1
    beq !t1_ok13+
    lda #$00
    sta tc_results + 0
    jmp !t2+
!t1_ok13:
    lda trap_x
    cmp #30
    beq !t1_ok14+
    lda #$00
    sta tc_results + 0
    jmp !t2+
!t1_ok14:
    lda trap_y
    cmp #13
    beq !t1_ok15+
    lda #$00
    sta tc_results + 0
    jmp !t2+
!t1_ok15:
    lda #$01
    sta tc_results + 0
    jmp !t2+

    // Test 2: no adjacent eligible traps/doors is a silent no-effect success
    // that still consumes mana and marks the spell worked.
!t2:
    :PatchJump(calc_spell_failure, test_calc_spell_failure_success)
    jsr test_reset_trap_door_destruction_state
    jsr test_setup_no_effect_map
    jsr player_cast_spell
    bcs !t2_ok0+
    lda #$00
    sta tc_results + 1
    jmp !t3+
!t2_ok0:
    lda ttdd_spell_exec_calls
    cmp #1
    beq !t2_ok1+
    lda #$00
    sta tc_results + 1
    jmp !t3+
!t2_ok1:
    lda ttdd_last_spell_idx
    cmp #9
    beq !t2_ok2+
    lda #$00
    sta tc_results + 1
    jmp !t3+
!t2_ok2:
    lda ttdd_huff_calls
    beq !t2_ok3+
    lda #$00
    sta tc_results + 1
    jmp !t3+
!t2_ok3:
    lda zp_player_mp
    cmp #15
    beq !t2_ok4+
    lda #$00
    sta tc_results + 1
    jmp !t3+
!t2_ok4:
    lda player_data + PL_MANA
    cmp #15
    beq !t2_ok5+
    lda #$00
    sta tc_results + 1
    jmp !t3+
!t2_ok5:
    lda player_data + PL_SPELLS_WORKED_1
    and #$02
    bne !t2_ok6+
    lda #$00
    sta tc_results + 1
    jmp !t3+
!t2_ok6:
    lda vis_room_revealed
    cmp #1
    beq !t2_ok7+
    lda #$00
    sta tc_results + 1
    jmp !t3+
!t2_ok7:
    lda trap_count
    cmp #1
    beq !t2_ok8+
    lda #$00
    sta tc_results + 1
    jmp !t3+
!t2_ok8:
    lda trap_x
    cmp #30
    beq !t2_ok9+
    lda #$00
    sta tc_results + 1
    jmp !t3+
!t2_ok9:
    lda trap_y
    cmp #13
    beq !t2_ok10+
    lda #$00
    sta tc_results + 1
    jmp !t3+
!t2_ok10:
    ldx #11
    ldy #22
    jsr test_read_tile
    and #TILE_TYPE_MASK
    cmp #TILE_DOOR_OPEN
    beq !t2_ok11+
    lda #$00
    sta tc_results + 1
    jmp !t3+
!t2_ok11:
    ldx #12
    ldy #30
    jsr test_read_tile
    and #TILE_TYPE_MASK
    cmp #TILE_DOOR_CLOSED
    beq !t2_ok12+
    lda #$00
    sta tc_results + 1
    jmp !t3+
!t2_ok12:
    lda #$01
    sta tc_results + 1
    jmp !t3+

    // Test 3: cast failure spends mana, prints HSTR_PM_FAIL, leaves adjacent
    // traps/doors untouched, and does not mark the spell worked.
!t3:
    :PatchJump(calc_spell_failure, test_calc_spell_failure_fail)
    jsr test_reset_trap_door_destruction_state
    jsr test_setup_adjacent_destruction_map
    jsr player_cast_spell
    bcs !t3_ok0+
    jmp !t3_fail+
!t3_ok0:
    lda ttdd_spell_exec_calls
    beq !t3_ok1+
    jmp !t3_fail+
!t3_ok1:
    lda ttdd_huff_calls
    cmp #1
    beq !t3_ok2+
    jmp !t3_fail+
!t3_ok2:
    lda ttdd_last_huff_id
    cmp #HSTR_PM_FAIL
    beq !t3_ok3+
    jmp !t3_fail+
!t3_ok3:
    lda zp_player_mp
    cmp #15
    beq !t3_ok4+
    jmp !t3_fail+
!t3_ok4:
    lda player_data + PL_MANA
    cmp #15
    beq !t3_ok5+
    jmp !t3_fail+
!t3_ok5:
    lda player_data + PL_SPELLS_WORKED_1
    and #$02
    beq !t3_ok6+
    jmp !t3_fail+
!t3_ok6:
    lda vis_room_revealed
    beq !t3_ok7+
    jmp !t3_fail+
!t3_ok7:
    ldx #11
    ldy #22
    jsr test_read_tile
    and #TILE_TYPE_MASK
    cmp #TILE_SECRET
    beq !t3_ok8+
    jmp !t3_fail+
!t3_ok8:
    ldx #12
    ldy #23
    jsr test_read_tile
    and #TILE_TYPE_MASK
    cmp #TILE_DOOR_CLOSED
    beq !t3_ok9+
    jmp !t3_fail+
!t3_ok9:
    ldx #13
    ldy #22
    jsr test_read_tile
    and #TILE_TYPE_MASK
    cmp #TILE_TRAP
    beq !t3_ok10+
    jmp !t3_fail+
!t3_ok10:
    lda trap_count
    cmp #2
    beq !t3_ok11+
!t3_fail:
    lda #$00
    sta tc_results + 2
    jmp !t6+
!t3_ok11:
    lda #$01
    sta tc_results + 2

    // Test 6 (TRN-019): TRAP_TRAP_DOOR pauses with -more- BEFORE
    // scroll_teleport_level_exec clears/regenerates the level on surviving falls
    // (6a normal, 6b Feather Falling) and skips -more-/teleport on lethal falls (6c).
!t6:
    :PatchJump(msg_show_more, test_td_msg_show_more)
    :PatchJump(input_get_key, test_td_input_get_key)
    :PatchJump(scroll_teleport_level_exec, test_td_scroll_teleport_level_exec)

    // 6a: Surviving normal fall (PFLAG_FFALL = 0, HP = 200 -> damaged & pause before teleport)
    jsr test_td_reset_case
    ldx #0
    jsr trap_trigger
    jsr test_td_check_survive_order
    bcc !t6_fail+
    lda td_tele_msg
    cmp #MSG_PENDING | MSG_FULL
    bne !t6_fail+
    lda zp_player_hp_lo
    cmp #200
    bcs !t6_fail+

    // 6b: Feather Falling fall (PFLAG_FFALL = $80, HP = 200 -> unaffected & pause before teleport)
    jsr test_td_reset_case
    lda #$80
    sta player_pflags
    ldx #0
    jsr trap_trigger
    jsr test_td_check_survive_order
    bcc !t6_fail+
    lda zp_player_hp_lo
    cmp #200
    bne !t6_fail+

    // 6c: Lethal fall (PFLAG_FFALL = 0, HP = 1 -> dies via player_death_check; no -more-/teleport)
    jsr test_td_reset_case
    lda #1
    sta zp_player_hp_lo
    sta player_data + PL_HP_LO
    ldx #0
    jsr trap_trigger
    lda zp_player_hp_lo
    ora zp_player_hp_hi
    bne !t6_fail+
    lda td_death_calls
    cmp #1
    bne !t6_fail+
    lda td_more_calls
    ora td_key_calls
    ora td_tele_calls
    bne !t6_fail+
    lda zp_player_dlvl
    cmp #1
    bne !t6_fail+

    lda #$01
    .byte $2c
!t6_fail:
    lda #$00
    sta tc_results + 5
    jmp test_finish
