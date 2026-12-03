#importonce
// test_genocide128.s — Focused C128 coverage for the Genocide row

#define PMX_EARTHQUAKE_EXTERNAL
#define PMX_DESTROY_AREA_EXTERNAL
#define PMX_MAP_AREA_EXTERNAL
#define PMX_MAP_AREA_TRAMPOLINE
// The C128 lifecycle policy's prompt-time overlay hint
// (hal/lifecycle_policy.s), so Test 7 runs the recharge picker as the product
// does; the overlay IDs as platforms/commodore/common/overlay.s numbers them.
#define HAL_PLATFORM_PLAYER_MAGIC_RESTORE_BEFORE_RETURN
.const OVL_NONE = 0
.const MONS_LEVEL_MAX = 40       // core/6502/monster.s (Polymorph Other's roll)
.const OVL_DEATH = 3
.const OVL_UI = 6
.const OVL_SPELL = 8

.const KEY_ESC = $ae
.const SFX_HIT = $01
.const SFX_PICKUP = $03
.const SFX_SPELL = $06
.const SFX_SPELL_FAIL = $07
.const VIEWPORT_X = 1
.const VIEWPORT_Y = 2
.const VIEWPORT_W = 78
.const VIEWPORT_H = 19
.const MONSTER_ENTRY_SIZE = 12
.const MX_X = 0
.const MX_Y = 1
.const MX_TYPE = 2
.const MX_HP_LO = 3
.const MX_HP_HI = 4
.const MX_FLAGS = 5
.const MX_SPEED_CNT = 6
.const MX_SLEEP_CUR = 7
.const MX_CONFUSE = 9
.const MAX_MONSTERS = 32
.const EMPTY_SLOT = $ff
.const MF_AWAKE = $01
.const MF_VISIBLE = $08
.const CF_UNDEAD = $02
.const CF_EVIL = $04
.const CF_ATTACK_ONLY = $80
.const PIW_FILTER_RECHARGE = $fa
.const PIW_FILTER_PRAYER_BOOK = $fb
.const PIW_FILTER_MAGE_BOOK = $fc

.const PL_CLASS = 18
.const PL_LEVEL = 19
.const PL_INT_CUR = 28
.const PL_WIS_CUR = 29
.const PL_CON_CUR = 31
.const PL_HP_LO = 33
.const PL_HP_HI = 34
.const PL_MANA = 37
.const PL_MAX_MANA = 38
.const PL_LIGHT_RAD = 47
.const PL_MAP_X = 49
.const PL_MAP_Y = 50
.const PL_SPELL_TYPE = 60
.const PL_SPELLS_LEARNT_0 = 61
.const PL_SPELLS_LEARNT_1 = 62
.const PL_SPELLS_LEARNT_2 = 63
.const PL_SPELLS_LEARNT_3 = 64
.const PL_SPELLS_WORKED_0 = 65
.const PL_SPELLS_WORKED_1 = 66
.const PL_SPELLS_WORKED_2 = 67
.const PL_SPELLS_WORKED_3 = 68
.const PL_NEW_SPELLS = 73
.const PL_STRUCT_SIZE = 111

player_data:
    .fill PL_STRUCT_SIZE, 0

itn_17:
    .text "Cure Light Wounds" ; .byte 0
itok_detect_monsters:
    .text "Detect Monsters" ; .byte 0

#import "../../../../core/6502/huffman_data.s"
#import "../../../../core/6502/input_contract.s"
#import "../../../../core/6502/zeropage.s"
#import "test_helpers128.s"
#import "../memory128.s"
#import "../config128.s"
#import "../../../../core/6502/color.s"
#import "../../../../core/6502/item_defs.s"
#import "../../../../core/6502/rng.s"
#import "../../../../core/6502/math.s"
#import "../../../../core/6502/tables.s"
#import "../../../../core/6502/dungeon_data.s"
#import "../../../../core/6502/spell_data.s"
#import "../../../../core/6502/spell_names.s"
#import "../../../../core/6502/player_magic_state.s"
#import "../../../../core/6502/player_magic_state_ops.s"
#import "../../../../core/6502/projectile.s"
#import "../../../../core/6502/spell_effects.s"
#import "../../../../core/6502/spell_effects_overlay.s"
#import "../../../../core/6502/player_magic.s"
#import "../../../../core/6502/player_magic_slow_runtime.s"
#define PMX_DETECT_EFFECTS_EXTERNAL
#import "../../../../core/6502/player_magic_execute_overlay.s"
#undef PMX_DETECT_EFFECTS_EXTERNAL

.pc = $0801 "BASIC Stub"
:BasicUpstart2(test_start)

.pc = $6000 "Test Code"

msg_row1_col: .byte 0
cmb_slot: .byte 0
cmb_type: .byte 0
cmb_buf_idx: .byte 0
df_target_x: .byte 0
df_target_y: .byte 0
piw_filter: .byte 0
piw_visible_count: .byte 0
piw_visible_slots: .fill 30, 0
id_known: .fill 64, 0
inv_item_id: .fill 30, 0
inv_flags: .fill 30, 0
inv_ego: .fill 30, 0
inv_p1: .byte 0
it_category: .fill 64, 0
it_name_lo: .fill 64, 0
it_name_hi: .fill 64, 0
fi_add_ego: .byte 0
fi_add_x: .byte 0
fi_add_y: .byte 0
fi_add_id: .byte 0
fi_add_qty: .byte 0
recall_query_sc: .byte 0
cmb_period:
    .text "." ; .byte 0
cmb_kill_str:
    .text "have slain" ; .byte 0
trap_count: .byte 0
trap_x: .fill 16, 0
trap_y: .fill 16, 0
trap_type: .fill 16, 0
ms_spawn_x: .byte 0
ms_spawn_y: .byte 0
cr_display: .fill 65, 0
cr_mflags: .fill 65, 0
cr_level: .fill 65, 0
eff_fear_timer: .byte 0
vis_room_revealed: .byte 0
turn_scene_dirty: .byte 0

test_huff_calls: .byte 0
test_last_huff: .byte 0
test_spell_exec_calls: .byte 0
test_last_spell_idx: .byte $ff
test_map_area_tramp_calls: .byte 0
test_progress: .byte 0
test_rng_result: .byte 0
test_rng_calls: .byte 0
piw_return_overlay: .byte 0
current_overlay: .byte 0
test_restore_overlay: .byte $ff

test_mon_table:
    .fill MAX_MONSTERS * MONSTER_ENTRY_SIZE, 0

test_mon_ptr_lo:
    .fill MAX_MONSTERS, <(test_mon_table + i * MONSTER_ENTRY_SIZE)
test_mon_ptr_hi:
    .fill MAX_MONSTERS, >(test_mon_table + i * MONSTER_ENTRY_SIZE)

eff_detect_evil_only:
    lda #0
    rts

test_two_choices:
    lda #2
    rts

test_key_question:
    lda #$3f
    rts

test_select_records_overlay:
    lda piw_return_overlay
    sta test_restore_overlay
    clc
    rts

walkable_table:
    .byte 1, 0, 0, 0, 0, 0, 0, 1
    .byte 0, 1, 1, 1, 0, 0, 1, 0

screen_clear:
.label hal_screen_clear = screen_clear
ui_help_clear_all:
viewport_update:
render_viewport:
status_draw:
msg_clear:
msg_print_ay:                       // as core/6502/ui_messages.s: A/Y = pointer
    sta zp_ptr0
    sty zp_ptr0_hi
msg_print:
input_wait_release:
.label hal_input_wait_release = input_wait_release
.label hal_input_modal_prepare = input_wait_release
input_get_key_fast:
show_inv_and_select:
tramp_spell_list_display:
monster_wake:
projectile_msg_suffix:
player_calc_hp:
light_room_x:
player_search_mode_off:
huff_append_combat:
combat_append_str:
cmb_term_and_print:
tunnel_spawn_gold:
combat_award_xp:
combat_check_levelup:
combat_note_kill:
find_random_floor:
find_random_floor_near:
piw_build_visible_inv_cache:
piw_prompt_filtered_inv:
piw_pick_filtered_inv_key:
piw_print_prompt_with_count:
screen_flash_set_color:
screen_flash_reset_color:
screen_flash_at:
floor_item_find_at:
floor_item_remove:
fi_add_clear_plain_meta:
glyph_add_at:
msg_build_action:
cmb_print_buf:
player_calc_stats:
player_sync_to_zp:
item_append_name:
tramp_eff_earthquake:
    clc
    rts

tramp_eff_destroy_area:
    clc
    rts

tramp_eff_map_area:
    inc test_map_area_tramp_calls
    sec
    rts

floor_item_add:
    sec
    rts

hal_sound_play:
    rts

input_get_key:
.label hal_input_get_key = input_get_key
.label hal_input_get_text_char = input_get_key
    lda #$57
    rts

get_direction_target:
    lda zp_player_x
    clc
    adc #1
    sta df_target_x
    lda zp_player_y
    sta df_target_y
    sec
    rts

calc_spell_failure:
    jmp test_calc_spell_failure_success

tramp_spell_execute_selected:
    rts
    :PatchRoom(tramp_spell_execute_selected)

tier_restore_after_overlay:
    rts

stat_bonus_index:
    lda #0
    rts

combat_msg_monster_shudders:
combat_msg_monster_dissolves:
combat_msg_monster_runs_frantically:
combat_msg_monster_unaffected:
los_is_visible:
    sec
    rts

inv_remove_item:
    rts

// Polymorph Other (core/6502/monster_polymorph.s) links these; genocide never runs it.
pick_any_creature_type:
pick_creature_type:
    lda #1
    rts

monster_spawn_awake:
monster_spawn_one:
    sec
    rts

monster_get_ptr:
    lda test_mon_ptr_lo,x
    sta zp_ptr0
    lda test_mon_ptr_hi,x
    sta zp_ptr0_hi
    rts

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

test_rng_range:
    inc test_rng_calls
    lda test_rng_result
    rts

monster_find_at:
    sta zp_temp0                // A = x, Y = y, as core/6502/monster.s monster_find_at
    sty zp_temp1
    ldx #0
!mfa_loop:
    cpx #MAX_MONSTERS
    bcs !mfa_none+
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda (zp_ptr0),y
    cmp #EMPTY_SLOT
    beq !mfa_next+
    ldy #MX_X
    lda (zp_ptr0),y
    cmp zp_temp0
    bne !mfa_next+
    ldy #MX_Y
    lda (zp_ptr0),y
    cmp zp_temp1
    bne !mfa_next+
    sec
    rts
!mfa_next:
    inx
    jmp !mfa_loop-
!mfa_none:
    clc
    rts

monster_remove:
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda #EMPTY_SLOT
    sta (zp_ptr0),y
    rts

combat_apply_damage_16:
    jsr monster_get_ptr
    ldy #MX_HP_LO
    lda (zp_ptr0),y
    sec
    sbc zp_math_a
    sta zp_temp0
    iny
    lda (zp_ptr0),y
    sbc zp_math_b
    bcc !cad_kill+
    pha
    ldy #MX_HP_LO
    lda zp_temp0
    sta (zp_ptr0),y
    iny
    pla
    sta (zp_ptr0),y
    clc
    rts
!cad_kill:
    ldy #MX_HP_LO
    lda #0
    sta (zp_ptr0),y
    iny
    sta (zp_ptr0),y
    sec
    rts

combat_kill_message:
combat_print_winner_message:
    jsr monster_remove
    rts

huff_print_msg:
    stx test_last_huff
    inc test_huff_calls
    rts

// The dispatch table imported by this focused test references every spell
// target. Genocide coverage does not execute this product-resident target.
pmx_cure_poison_msg:
    rts

recall_key_to_screen_code:
    cmp #$41
    bcc !try_shifted+
    cmp #$5b
    bcs !try_shifted+
    sec
    sbc #$40
    sta recall_query_sc
    sec
    rts
!try_shifted:
    cmp #$c1
    bcc !invalid+
    cmp #$db
    bcs !invalid+
    and #$3f
    clc
    adc #$40
    sta recall_query_sc
    sec
    rts
!invalid:
    clc
    rts

test_tramp_spell_execute_selected:
    inc test_spell_exec_calls
    lda pm_spell_idx
    sta test_last_spell_idx
    jsr eff_genocide
    rts

test_pm_select_book:
    lda #3
    sta pm_book_idx
    lda #<book_mask_3
    sta pm_book_mask_lo
    lda #>book_mask_3
    sta pm_book_mask_hi
    sec
    rts

test_pm_prompt_visible_spell_choice:
    lda #30
    sta pm_spell_idx
    sec
    rts

test_pm_validate_selected_spell:
    lda #25
    sta pm_cost_tmp
    sec
    rts

test_calc_spell_failure_success:
    clc
    rts

test_calc_spell_failure_fail:
    sec
    rts

fill_map_rock_test:
    ldx #0
!row_loop:
    cpx #MAP_ROWS
    bcs !done+
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    ldy #0
    lda #TILE_WALL_H
!col_loop:
    :MapWrite_ptr0_y()
    iny
    cpy #MAP_COLS
    bcc !col_loop-
    inx
    jmp !row_loop-
!done:
    rts

test_setup_dark_room:
    jsr fill_map_rock_test
    jsr test_clear_monsters
    lda #0
    sta vis_room_revealed
    sta zp_dirty_count

    ldx #10
!room_rows:
    cpx #16
    bcs !room_done+
    ldy #20
!room_cols:
    lda #TILE_FLOOR
    sta zp_temp0
    lda map_row_lo,x
    sta zp_ptr0
    lda map_row_hi,x
    sta zp_ptr0_hi
    lda zp_temp0
    :MapWrite_ptr0_y()
    iny
    cpy #30
    bcc !room_cols-
    inx
    jmp !room_rows-
!room_done:
    lda #22
    sta zp_player_x
    sta player_data + PL_MAP_X
    lda #12
    sta zp_player_y
    sta player_data + PL_MAP_Y
    lda #0
    sta zp_view_x
    sta zp_view_y
    lda #1
    sta zp_player_dlvl
    sta player_data + PL_LIGHT_RAD
    rts

test_clear_monsters:
    // The table is 384 bytes: "ldx #MAX_MONSTERS * MONSTER_ENTRY_SIZE - 1"
    // assembled as ldx #$7f and cleared 128 of them. Two passes cover it.
    ldx #0
    lda #0
!clear_loop:
    sta test_mon_table,x
    sta test_mon_table + MAX_MONSTERS * MONSTER_ENTRY_SIZE - $100,x
    inx
    bne !clear_loop-
.assert "test_clear_monsters covers the table in two 256-byte passes", MAX_MONSTERS * MONSTER_ENTRY_SIZE >= $100 && MAX_MONSTERS * MONSTER_ENTRY_SIZE <= $200, true
    ldx #0
!mark_empty:
    cpx #MAX_MONSTERS
    bcs !done+
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda #EMPTY_SLOT
    sta (zp_ptr0),y
    inx
    jmp !mark_empty-
!done:
    rts

test_place_genocide_targets:
    ldx #0
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda #2
    sta (zp_ptr0),y
    iny
    lda #23
    sta (zp_ptr0),y
    iny
    lda #12
    sta (zp_ptr0),y

    ldx #1
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda #10
    sta (zp_ptr0),y
    iny
    lda #24
    sta (zp_ptr0),y
    iny
    lda #12
    sta (zp_ptr0),y

    ldx #2
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda #1
    sta (zp_ptr0),y
    iny
    lda #25
    sta (zp_ptr0),y
    iny
    lda #12
    sta (zp_ptr0),y
    rts

test_place_sleep_target:
    ldx #0
    jsr monster_get_ptr
    ldy #MX_X
    lda #23
    sta (zp_ptr0),y
    iny
    lda #12
    sta (zp_ptr0),y
    iny
    lda #1
    sta (zp_ptr0),y
    ldy #MX_FLAGS
    lda #MF_AWAKE
    sta (zp_ptr0),y
    ldy #MX_SLEEP_CUR
    lda #0
    sta (zp_ptr0),y
    rts

test_reset_sleep_overlay_state:
    jsr test_setup_dark_room
    lda #0
    sta test_rng_result
    sta test_rng_calls
    sta cr_level + 1
    lda #SPELL_MAGE
    sta pm_spell_type
    jmp test_place_sleep_target

test_reset_genocide_state:
    lda #0
    sta test_huff_calls
    sta test_last_huff
    sta test_spell_exec_calls
    sta vis_room_revealed
    sta zp_dirty_count
    lda #$ff
    sta test_last_spell_idx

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
    sta player_data + PL_CON_CUR
    lda #30
    sta zp_player_mp
    sta player_data + PL_MANA
    sta zp_player_mmp
    sta player_data + PL_MAX_MANA

    lda #0
    sta player_data + PL_SPELLS_LEARNT_0
    sta player_data + PL_SPELLS_LEARNT_1
    sta player_data + PL_SPELLS_LEARNT_2
    lda #$40
    sta player_data + PL_SPELLS_LEARNT_3
    lda #0
    sta player_data + PL_SPELLS_WORKED_0
    sta player_data + PL_SPELLS_WORKED_1
    sta player_data + PL_SPELLS_WORKED_2
    sta player_data + PL_SPELLS_WORKED_3
    sta cr_display
    sta cr_display + 1
    sta cr_display + 2
    sta cr_display + 10
    lda #$17
    sta cr_display + 2
    sta cr_display + 10
    lda #$01
    sta cr_display + 1
    rts

test_fail:
!fail_loop:
    jmp !fail_loop-

test_pass:
!pass_loop:
    jmp !pass_loop-

test_start:
    jsr init_common_mmu_helpers   // MapRead/MapWrite go through common RAM ($0C00)
    sei
    cld
    ldx #$ff
    txs

    lda #MMU_ALL_RAM
    sta $ff00
    lda #0
    sta test_progress

    :PatchJump(pm_select_book, test_pm_select_book)
    :PatchJump(pm_prompt_visible_spell_choice, test_pm_prompt_visible_spell_choice)
    :PatchJump(pm_validate_selected_spell, test_pm_validate_selected_spell)
    :PatchJump(tramp_spell_execute_selected, test_tramp_spell_execute_selected)
    :PatchJump(rng_range, test_rng_range)

    // Test 1: successful cast reaches spell slot 30, prompts for a glyph,
    // removes all matching monsters, leaves nonmatches alive, spends 25 mana,
    // and marks Genocide worked.
    :PatchJump(calc_spell_failure, test_calc_spell_failure_success)
    jsr test_reset_genocide_state
    jsr test_setup_dark_room
    jsr test_place_genocide_targets
    jsr player_cast_spell
    bcc !t1_fail+
    lda test_spell_exec_calls
    cmp #1
    bne !t1_fail+
    lda test_last_spell_idx
    cmp #30
    bne !t1_fail+
    lda test_huff_calls
    cmp #1
    bne !t1_fail+
    lda test_last_huff
    cmp #HSTR_PM_TITLE_PRAY
    bne !t1_fail+
    lda vis_room_revealed
    cmp #1
    bne !t1_fail+
    ldx #0
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda (zp_ptr0),y
    cmp #EMPTY_SLOT
    bne !t1_fail+
    ldx #1
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda (zp_ptr0),y
    cmp #EMPTY_SLOT
    bne !t1_fail+
    ldx #2
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda (zp_ptr0),y
    cmp #1
    bne !t1_fail+
    lda zp_player_mp
    cmp #5
    bne !t1_fail+
    lda player_data + PL_MANA
    cmp #5
    bne !t1_fail+
    lda player_data + PL_SPELLS_WORKED_3
    and #$40
    beq !t1_fail+
    lda #1
    sta test_progress
    jmp test_after_success
!t1_fail:
    jmp test_fail

    // Test 2: cast failure spends mana, prints HSTR_PM_FAIL, does not prompt
    // or execute, leaves monsters unchanged, and does not mark worked.
test_after_success:
    :PatchJump(calc_spell_failure, test_calc_spell_failure_fail)
    jsr test_reset_genocide_state
    jsr test_setup_dark_room
    jsr test_place_genocide_targets
    jsr player_cast_spell
    bcc !t2_fail+
    lda test_spell_exec_calls
    bne !t2_fail+
    lda test_huff_calls
    cmp #1
    bne !t2_fail+
    lda test_last_huff
    cmp #HSTR_PM_FAIL
    bne !t2_fail+
    lda vis_room_revealed
    bne !t2_fail+
    ldx #0
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda (zp_ptr0),y
    cmp #2
    bne !t2_fail+
    ldx #1
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda (zp_ptr0),y
    cmp #10
    bne !t2_fail+
    ldx #2
    jsr monster_get_ptr
    ldy #MX_TYPE
    lda (zp_ptr0),y
    cmp #1
    bne !t2_fail+
    lda zp_player_mp
    cmp #5
    bne !t2_fail+
    lda player_data + PL_MANA
    cmp #5
    bne !t2_fail+
    lda player_data + PL_SPELLS_WORKED_3
    and #$40
    bne !t2_fail+
    jmp test_sleep_i_success
!t2_fail:
    jmp test_fail

    // Test 3: real mage dispatch reaches Sleep I. The lowest upstream roll is
    // one, so a level-1 monster must not resist it.
test_sleep_i_success:
    jsr test_reset_sleep_overlay_state
    lda #1
    sta cr_level + 1
    lda #10
    sta pm_spell_idx
    jsr spell_execute_selected
    lda test_rng_calls
    cmp #1
    bne !t3_fail+
    ldx #0
    jsr monster_get_ptr
    ldy #MX_SLEEP_CUR
    lda (zp_ptr0),y
    cmp #$ff
    bne !t3_fail+
    ldy #MX_FLAGS
    lda (zp_ptr0),y
    and #MF_AWAKE
    bne !t3_fail+
    lda #3
    sta test_progress
    jmp test_sleep_ii_resist
!t3_fail:
    jmp test_fail

    // Test 4: real mage dispatch reaches Sleep II. Roll 39 versus level 40
    // resists under VMS Moria's 1..40 comparison.
test_sleep_ii_resist:
    jsr test_reset_sleep_overlay_state
    lda #38                    // rng_range 38 becomes upstream roll 39.
    sta test_rng_result
    lda #40
    sta cr_level + 1
    lda #18
    sta pm_spell_idx
    jsr spell_execute_selected
    lda test_rng_calls
    cmp #1
    bne !t4_fail+
    ldx #0
    jsr monster_get_ptr
    ldy #MX_SLEEP_CUR
    lda (zp_ptr0),y
    bne !t4_fail+
    ldy #MX_FLAGS
    lda (zp_ptr0),y
    and #MF_AWAKE
    beq !t4_fail+
    lda #4
    sta test_progress
    jmp test_sleep_ii_level40_success
!t4_fail:
    jmp test_fail

    // Test 5: the maximum upstream roll of 40 still sleeps a level-40 monster.
test_sleep_ii_level40_success:
    jsr test_reset_sleep_overlay_state
    lda #39                    // rng_range 39 becomes upstream roll 40.
    sta test_rng_result
    lda #40
    sta cr_level + 1
    lda #18
    sta pm_spell_idx
    jsr spell_execute_selected
    lda test_rng_calls
    cmp #1
    bne !t5_fail+
    ldx #0
    jsr monster_get_ptr
    ldy #MX_SLEEP_CUR
    lda (zp_ptr0),y
    cmp #$ff
    bne !t5_fail+
    ldy #MX_FLAGS
    lda (zp_ptr0),y
    and #MF_AWAKE
    bne !t5_fail+
    lda #5
    sta test_progress
    jmp test_sleep_iii_hidden
!t5_fail:
    jmp test_fail

    // Test 6: real mage dispatch reaches Sleep III and ignores a monster that
    // is not currently visible, without consuming a resistance roll.
test_sleep_iii_hidden:
    jsr test_reset_sleep_overlay_state
    ldx #0
    jsr monster_get_ptr
    ldy #MX_FLAGS
    lda #MF_AWAKE
    sta (zp_ptr0),y
    lda #21
    sta pm_spell_idx
    jsr spell_execute_selected
    lda test_rng_calls
    bne !t6_fail+
    ldx #0
    jsr monster_get_ptr
    ldy #MX_SLEEP_CUR
    lda (zp_ptr0),y
    bne !t6_fail+
    ldy #MX_FLAGS
    lda (zp_ptr0),y
    and #MF_AWAKE
    beq !t6_fail+
    lda #6
    sta test_progress

    // Test 7 (C128 build queue, 2026-11-12): the recharge picker's '?' list
    // restores the overlay the picker runs in. A Scroll of Recharging runs it
    // in OVL_DEATH on the C128 (the Phase 3 death-overlay table); the list
    // came back to OVL_SPELL and jammed the CPU. The last test: the patches
    // stay (piw_build_visible_inv_cache shares its stub with other labels).
    :PatchJump(piw_build_visible_inv_cache, test_two_choices)
    :PatchJump(input_get_key, test_key_question)
    :PatchJump(piw_select_filtered_inv_key, test_select_records_overlay)
    lda #OVL_DEATH
    sta current_overlay
    lda #OVL_NONE
    sta piw_return_overlay
    jsr pmx_pick_recharge_item
    lda test_restore_overlay
    cmp #OVL_DEATH
    bne !t7_fail+
    lda #7
    sta test_progress

    // Test 8 (C128 Sense Surroundings cross-overlay regression): ped_s22 in
    // player_magic_execute_overlay.s must dispatch via tramp_eff_map_area
    // rather than jumping raw to eff_map_area inside another overlay.
    .assert "C128 priest Sense Surroundings dispatches via tramp_eff_map_area", PMX_MAP_AREA_TARGET == tramp_eff_map_area, true
    lda #0
    sta test_map_area_tramp_calls
    lda #SPELL_PRIEST
    sta pm_spell_type
    lda #22
    sta pm_spell_idx
    jsr spell_execute_selected
    lda test_map_area_tramp_calls
    cmp #1
    bne !t8_fail+
    lda #8
    sta test_progress
    jmp test_pass
!t6_fail:
!t7_fail:
!t8_fail:
    jmp test_fail

// door_state purge call in spell_effects_overlay.s; no doors here.
door_state_clear_at:
    rts
