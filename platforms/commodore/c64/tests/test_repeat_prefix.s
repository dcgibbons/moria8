// test_repeat_prefix.s — C64 TRN-020 numeric repeat prefix ('0') regression suite.
// Drives real input_get_command -> repeat_parse_prefix -> main_loop ->
// repeat_continue_check -> player_try_move / do_search / cmd_autorest / cmd_open.
// Results at $0400..$0408 (9 cases): $01 = PASS, $00 = FAIL.

#define REPEAT_PREFIX_INLINE

.pc = $0801 "BASIC Stub"
    .byte $0b, $08, $0a, $00, $9e, $32, $30, $36, $31, $00, $00, $00

.pc = $080d "Test Code"
bootstrap:
    sei
    cld
    lda #$35
    sta $01
    jmp test_start

test_finish:
    ldx #8
!copy:
    lda tc_results,x
    sta $0400,x
    dex
    bpl !copy-
    brk

.pc = $0830 "Main"

// Minimal external symbols required by imported core modules
c128_select_tier_cache_slot:
    clc
    rts
entry_main:
exit_trampoline:
game_over_prompt:
tramp_level_generate:
tramp_game_over_disk_setup:
tramp_game_over_disk_setup_failed:
tramp_game_over_prepare:
tramp_game_over_run:
tramp_game_over:
tramp_winner_royal:
winner_apply_retirement_bonus:
wizard_reset_session_state:
scroll_teleport_level_exec:
cmd_wizard_entry:
save_game:
disk_prompt_save:
disk_prompt_game:
tramp_disk_setup:
delete_savefile:
tramp_player_create:
tramp_ui_char_display:
tramp_ui_inv_select_display:
tramp_ui_help_display:
tramp_ui_equip_display:
tramp_ui_equip_select_display:
tramp_store_init_all:
tramp_store_restock_all:
tramp_store_enter:
tramp_item_exchange:
tramp_throw_item:
tramp_bash_command:
tramp_player_tunnel:
tramp_chest_open:
test_spell_list_display:
test_spell_execute_selected:
test_item_gain_spell:
player_cast_spell:
player_pray:
player_gain_spells:
item_fire_missile:
tramp_ui_identify:
tramp_ui_recall:
tramp_dig_ability:
tramp_inventory_ui:
ui_look_screen:
tramp_item_read_scroll:
tramp_item_aim_wand:
tramp_item_use_staff:
tramp_item_gain_spell:
tramp_ranged_fire:
tramp_item_refuel:
tramp_disarm_command:
tramp_cmd_jam:
tramp_do_look:
    rts

tramp_ui_inv_display:
    inc test_inv_calls
    rts

wizard_level_jump_active:
wizard_wall_walk_active:
    lda #0
    rts
disk_setup_done:          .byte 0
save_slot_index:          .byte $ff
save_quick_flags:         .byte 0
ds_game_str:              .byte 0
tun_dig_ability:          .byte 0

magic_recalc_mana:
magic_check_new_spells:
    rts

check_player_on_store_door:
    clc
    nop
    rts

.segmentdef TestCreateOverlay [start=$D000, min=$D000, max=$DFFF]
#define PLAYER_CHARGEN_EXTERNAL
#import "../../../../core/6502/zeropage.s"
#import "../memory.s"
#define REU_DETECT_EXTERNAL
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
status_draw:
    nop
    nop
    rts
status_mark_dirty:
    rts
#import "../../../../core/6502/ui_help_clear.s"
.segment TestCreateOverlay
#import "../../../../core/6502/player_chargen_cold.s"
.segment Default
#import "../../../../core/6502/sound.s"
#import "../../../../core/6502/dungeon_data.s"
#import "../../../../core/6502/store_door_lookup.s"
dg_idx: .byte 0
#import "../../../../core/6502/huffman.s"
#import "../../../../core/6502/dungeon_features.s"
#import "../../../../core/6502/monster.s"
#import "../../../../core/6502/tier_manager.s"
#import "../../common/overlay.s"
mat_scene_dirty: .byte 0
monster_ai_tick:
    jmp test_finish
#import "../../../../core/6502/recall.s"
.segment TestCreateOverlay
#import "../../../../core/6502/player_save.s"
#import "../../../../core/6502/element_resist.s"
monster_can_cast:
monster_pick_spell:
    brk
.segment Default
.macro ChestSummonsSegment() {
    .segment Default
}
.macro ChestSummonsRestoreSegment() {
    .segment Default
}
#define HAL_PLATFORM_ITEM_CAT_CUSTOM
#import "../../../../core/6502/item.s"
hal_item_cat_read_byte:
    lda #0
    rts
#import "../../../../core/6502/chest_summons.s"
.macro ChestLootSegment() {
}
.macro ChestLootRestoreSegment() {
}
#import "../../../../core/6502/chest_loot.s"
random_floor_in_room:
    lda #0
    tay
    rts
.segment TestCreateOverlay
#import "../../../../core/6502/special_rooms.s"
.segment Default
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
#import "../../../../core/6502/player_items.s"
#import "../../../../core/6502/spell_data.s"
.segment TestCreateOverlay
#import "../../../../core/6502/projectile.s"
.segment Default
#import "../../../../core/6502/spell_effects.s"
#import "../dungeon_render.s"
#import "../../../../core/6502/dungeon_los.s"
#import "../../../../core/6502/player_move.s"
#import "../../../../core/6502/player_run.s"
#import "../../../../core/6502/combat.s"
#import "../../../../core/6502/scene_mat_tile.s"
#import "../../../../core/6502/scene_force.s"
#import "../../../../core/6502/scene_dirty.s"
.segment TestCreateOverlay
monster_attack_player:
mon_atk_acid_armour:
mon_atk_apply_damage:
mon_atk_apply_damage_16:
player_death_check:
    brk
mad_dmg_hi: .byte 0
.segment Default
.macro ChestRouteSegment() {
}
.macro ChestRouteRestoreSegment() {
}
#define LOAD_RESUME_RESET_EXTERNAL
#define GAME_LOOP_HAS_LOAD_RESUME_GAME
tramp_load_resume_reset:
    jmp load_resume_reset
#import "../../../../core/6502/load_resume_reset_cold.s"
#import "../../../../core/6502/turn.s"
#import "../../../../core/6502/generation_busy.s"
#define GAME_LOOP_RETAIN_DEAD_TEST_HELPERS
#import "../../../../core/6502/game_loop.s"

// Test state & spies
tc_results:             .fill 9, $ff
test_case_idx:          .byte 0
test_key_idx:           .byte 0
test_key_len:           .byte 0
test_key_budget:        .byte 0
test_key_script:        .fill 16, 0
test_turn_calls:        .byte 0
test_inv_calls:         .byte 0
test_search_scan_calls: .byte 0
test_run_init_calls:    .byte 0
test_door_open_calls:   .byte 0
test_open_key_idx:      .byte 0
test_quit_step:         .byte 0

.macro PatchJump(target, replacement) {
    lda #$4c
    sta target
    lda #<replacement
    sta target + 1
    lda #>replacement
    sta target + 2
}

install_patches:
    :PatchJump(generation_busy_begin_api, test_rts)
    :PatchJump(generation_busy_tick_api, test_rts)
    :PatchJump(generation_busy_end_api, test_rts)
    :PatchJump(input_get_key, test_input_get_key)
    :PatchJump(input_wait_release, test_rts)
    :PatchJump(input_run_key_held, test_ret_zero)
    :PatchJump(input_run_cancel_check, test_ret_zero)
    :PatchJump(turn_post_action, test_turn_post_action)
    :PatchJump(status_draw, test_rts)
    :PatchJump(viewport_update, test_rts)
    :PatchJump(update_visibility, test_rts)
    :PatchJump(render_local_area, test_rts)
    :PatchJump(render_viewport, test_rts)
    :PatchJump(screen_blank, test_rts)
    :PatchJump(screen_clear, test_rts)
    :PatchJump(screen_clear_row, test_rts)
    :PatchJump(screen_unblank, test_rts)
    :PatchJump(screen_put_string, test_rts)
    :PatchJump(screen_put_char, test_rts)
    :PatchJump(ui_clear_full_screen_safe, test_rts)
    :PatchJump(overlay_load, test_overlay_load)
    :PatchJump(tier_check_transition, test_rts)
    :PatchJump(creature_get_name, test_rts)
    :PatchJump(monster_spawn_level, test_rts)
    :PatchJump(item_spawn_level, test_rts)
    :PatchJump(trap_check_at_player, test_clc)
    :PatchJump(check_player_on_store_door, test_clc)
    :PatchJump(run_initialize, test_run_initialize)
    :PatchJump(run_continue, test_run_continue)
    :PatchJump(run_area_affect, test_clc)
    :PatchJump(search_scan_effective_silent, test_search_scan_effective_silent)
    :PatchJump(door_try_open, test_door_try_open)
    rts

test_rts:
    rts
test_ret_zero:
    lda #0
    rts
test_clc:
test_overlay_load:
    clc
    rts

test_input_get_key:
    dec test_key_budget
    bne !budget_ok+
    ldx test_case_idx
    lda #0
    sta tc_results,x
    jmp test_finish
!budget_ok:
    ldx test_key_idx
    cpx test_key_len
    bcc !script_ok+
    lda test_quit_step
    bne !quit_y+
    lda test_key_idx
    sta test_open_key_idx
    lda #1
    sta test_quit_step
    lda #$d1                // Shift+Q (CMD_QUIT PETSCII)
    rts
!quit_y:
    lda #$59                // 'y' (PETSCII confirm)
    rts
!script_ok:
    lda test_key_script,x
    inx
    stx test_key_idx
    rts

test_turn_post_action:
    inc test_turn_calls
    rts

test_run_initialize:
    inc test_run_init_calls
    sec
    rts

test_run_continue:
    sec                     // Stop auto-run immediately in test harness
    rts

test_search_scan_effective_silent:
    inc test_search_scan_calls
    clc
    rts

// Fail first 2 open attempts on closed door, open on 3rd attempt (write TILE_DOOR_OPEN).
test_door_try_open:
    inc test_door_open_calls
    lda test_door_open_calls
    cmp #3
    bcc !stay_closed+
    jsr df_target_row_ptr
    lda #TILE_DOOR_OPEN
    :MapWrite_ptr0_y()
!stay_closed:
    sec
    rts

// Reset map row 10 [8..20] to explored lit floor, clear repeat/player state.
reset_case:
    lda #0
    sta test_key_idx
    sta test_key_len
    sta test_turn_calls
    sta test_inv_calls
    sta test_search_scan_calls
    sta test_run_init_calls
    sta test_door_open_calls
    sta test_open_key_idx
    sta test_quit_step
    sta zp_input_cmd
    sta zp_disturb
    sta zp_msg_flags
    sta msg_row1_col
    sta zp_eff_confuse
    sta zp_eff_paralyze
    sta auto_rest_active
    sta auto_rest_turns
    sta repeat_cmd
    sta repeat_flags
    sta player_move_relocated
    sta player_data + PL_FLAGS
    sta zp_game_flags
    sta zp_search_count
    sta vis_room_revealed
    lda #1
    sta zp_input_count
    sta zp_player_dlvl
    lda #$ff
    sta zp_run_dir
    sta repeat_dir_idx
    lda #10
    sta zp_player_x
    sta zp_player_y
    sta zp_view_x
    sta zp_view_y
    lda #20
    sta zp_player_hp_lo
    sta zp_player_mhp_lo
    lda #0
    sta zp_player_hp_hi
    sta zp_player_mhp_hi
    sta zp_player_mp
    sta zp_player_mmp

    // Clear map row 10 cols 0..31 to lit floor
    lda map_row_lo + 10
    sta zp_ptr0
    lda map_row_hi + 10
    sta zp_ptr0_hi
    ldy #31
    lda #(TILE_FLOOR | FLAG_LIT | FLAG_VISITED)
!clr_row:
    :MapWrite_ptr0_y()
    dey
    bpl !clr_row-
    rts

run_case:
    lda #64
    sta test_key_budget
    lda #$36
    sta $01
    cli
    jsr main_loop
    sei
    lda #$35
    sta $01
    rts

main_default_end:
.assert "repeat_prefix Default stays below MAP_BASE", main_default_end <= MAP_BASE, true

.pc = $E700 "Test Bodies"
test_start:
    sei
    cld
    ldx #$ff
    txs
    jsr install_patches

    // Case 0: '0' '4' 'l' ($4c) -> 4 steps East -> x=14, 4 turns
    jsr reset_case
    lda #0
    sta test_case_idx
    ldx #0
    lda #$30                // '0'
    sta test_key_script,x
    inx
    lda #$34                // '4'
    sta test_key_script,x
    inx
    lda #$4c                // 'l'
    sta test_key_script,x
    inx
    stx test_key_len
    jsr run_case
    lda zp_player_x
    cmp #14
    bne !c0_fail+
    lda test_turn_calls
    cmp #4
    bne !c0_fail+
    lda repeat_cmd
    bne !c0_fail+
    lda #1
    .byte $2c
!c0_fail:
    lda #0
    sta tc_results + 0

    // Case 1: '0' '9' '9' 'l' stops at wall (13,10) -> x=12, 2 turns
    jsr reset_case
    lda #1
    sta test_case_idx
    lda map_row_lo + 10
    sta zp_ptr0
    lda map_row_hi + 10
    sta zp_ptr0_hi
    ldy #13
    lda #TILE_WALL_H
    :MapWrite_ptr0_y()
    ldx #0
    lda #$30                // '0'
    sta test_key_script,x
    inx
    lda #$39                // '9'
    sta test_key_script,x
    inx
    sta test_key_script,x
    inx
    lda #$4c                // 'l'
    sta test_key_script,x
    inx
    stx test_key_len
    jsr run_case
    lda zp_player_x
    cmp #12
    bne !c1_fail+
    lda test_turn_calls
    cmp #2
    bne !c1_fail+
    lda repeat_cmd
    bne !c1_fail+
    lda zp_input_count
    cmp #1
    bne !c1_fail+
    lda #1
    .byte $2c
!c1_fail:
    lda #0
    sta tc_results + 1

    // Case 2: '0' '5' ' ' '5' -> 5 rest turns at full HP/MP
    jsr reset_case
    lda #2
    sta test_case_idx
    ldx #0
    lda #$30                // '0'
    sta test_key_script,x
    inx
    lda #$35                // '5'
    sta test_key_script,x
    inx
    lda #$20                // SPACE
    sta test_key_script,x
    inx
    lda #$35                // '5'
    sta test_key_script,x
    inx
    stx test_key_len
    jsr run_case
    lda test_turn_calls
    cmp #5
    bne !c2_fail+
    lda repeat_cmd
    bne !c2_fail+
    lda zp_input_count
    cmp #1
    bne !c2_fail+
    lda #1
    .byte $2c
!c2_fail:
    lda #0
    sta tc_results + 2

    // Case 3: '0' '5' ^R ($12) -> 5 timed auto-rest turns at full HP/MP
    jsr reset_case
    lda #3
    sta test_case_idx
    ldx #0
    lda #$30                // '0'
    sta test_key_script,x
    inx
    lda #$35                // '5'
    sta test_key_script,x
    inx
    lda #$12
    sta test_key_script,x
    inx
    stx test_key_len
    jsr run_case
    lda test_turn_calls
    cmp #5
    bne !c3_fail+
    lda auto_rest_active
    bne !c3_fail+
    lda auto_rest_turns
    bne !c3_fail+
    lda player_data + PL_FLAGS
    and #PLF_RESTING
    bne !c3_fail+
    lda #1
    .byte $2c
!c3_fail:
    lda #0
    sta tc_results + 3

    // Case 4: '0' '1' '2' DEL($14) '3' 's'($53) (13 search turns) + '0' STOP($03) (0 turns)
    jsr reset_case
    lda #4
    sta test_case_idx
    ldx #0
    lda #$30                // '0'
    sta test_key_script,x
    inx
    lda #$31                // '1'
    sta test_key_script,x
    inx
    lda #$32                // '2'
    sta test_key_script,x
    inx
    lda #$14                // DEL
    sta test_key_script,x
    inx
    lda #$33                // '3'
    sta test_key_script,x
    inx
    lda #$53                // 's'
    sta test_key_script,x
    inx
    lda #$30                // '0'
    sta test_key_script,x
    inx
    lda #$03                // STOP
    sta test_key_script,x
    inx
    stx test_key_len
    jsr run_case
    lda test_turn_calls
    cmp #13
    bne !c4_fail+
    lda test_search_scan_calls
    cmp #13
    bne !c4_fail+
    lda repeat_cmd
    bne !c4_fail+
    lda #1
    .byte $2c
!c4_fail:
    lda #0
    sta tc_results + 4

    // Case 5: '0' '5' '.' 'l' -> cancels repeat and triggers run_initialize with count=1
    jsr reset_case
    lda #5
    sta test_case_idx
    ldx #0
    lda #$30                // '0'
    sta test_key_script,x
    inx
    lda #$35                // '5'
    sta test_key_script,x
    inx
    lda #$2e                // '.'
    sta test_key_script,x
    inx
    lda #$4c                // 'l'
    sta test_key_script,x
    inx
    stx test_key_len
    jsr run_case
    lda test_run_init_calls
    cmp #1
    bne !c5_fail+
    lda zp_input_count
    cmp #1
    bne !c5_fail+
    lda repeat_cmd
    bne !c5_fail+
    lda #1
    .byte $2c
!c5_fail:
    lda #0
    sta tc_results + 5

    // Case 6: '0' '5' 'i'($49) SPACE($20) -> non-repeatable command executes ONCE, discards count
    jsr reset_case
    lda #6
    sta test_case_idx
    ldx #0
    lda #$30                // '0'
    sta test_key_script,x
    inx
    lda #$35                // '5'
    sta test_key_script,x
    inx
    lda #$49                // 'i'
    sta test_key_script,x
    inx
    lda #$20                // dismiss inventory modal
    sta test_key_script,x
    inx
    stx test_key_len
    jsr run_case
    lda test_inv_calls
    cmp #1
    bne !c6_fail+
    lda test_turn_calls
    bne !c6_fail+
    lda repeat_cmd
    bne !c6_fail+
    lda zp_input_count
    cmp #1
    bne !c6_fail+
    lda #1
    .byte $2c
!c6_fail:
    lda #0
    sta tc_results + 6

    // Case 7: '0' '5' 'o'($4f) 'l'($4c) -> prompt-once directional open repeats 3x until tile opens
    jsr reset_case
    lda #7
    sta test_case_idx
    lda map_row_lo + 10
    sta zp_ptr0
    lda map_row_hi + 10
    sta zp_ptr0_hi
    ldy #11
    lda #TILE_DOOR_CLOSED
    :MapWrite_ptr0_y()
    ldx #0
    lda #$30                // '0'
    sta test_key_script,x
    inx
    lda #$35                // '5'
    sta test_key_script,x
    inx
    lda #$4f                // 'o'
    sta test_key_script,x
    inx
    lda #$4c                // 'l'
    sta test_key_script,x
    inx
    stx test_key_len
    jsr run_case
    lda test_door_open_calls
    cmp #3
    bne !c7_fail+
    lda test_turn_calls
    cmp #3
    bne !c7_fail+
    lda test_open_key_idx
    cmp #4                  // Only '0','5','o','l' read; zero re-prompts
    bne !c7_fail+
    lda repeat_cmd
    bne !c7_fail+
    lda #1
    .byte $2c
!c7_fail:
    lda #0
    sta tc_results + 7

    // Case 8: load_resume_reset clears transient latches without A=#1 clobber from repeat_stop
    jsr reset_case
    lda #$55
    sta regen_frac_lo
    lda #3
    sta md_count
    lda #1
#if HAL_PLATFORM_LEVELUP_MAGIC_USES_TRAMPOLINE
    sta levelup_magic_pending
#endif
    sta auto_rest_active
    sta zp_disturb
    lda #7
    sta auto_rest_turns
    lda #2
    sta zp_run_dir
    lda #CMD_SEARCH
    sta repeat_cmd
    lda #$80
    sta repeat_flags
    lda #3
    sta repeat_dir_idx
    lda #9
    sta zp_input_count
    jsr load_resume_reset
    lda regen_frac_lo
    ora md_count
#if HAL_PLATFORM_LEVELUP_MAGIC_USES_TRAMPOLINE
    ora levelup_magic_pending
#endif
    ora auto_rest_active
    ora auto_rest_turns
    ora zp_disturb
    ora repeat_cmd
    ora repeat_flags
    bne !c8_fail+
    lda zp_run_dir
    and repeat_dir_idx
    cmp #$ff
    bne !c8_fail+
    lda zp_input_count
    cmp #1
    bne !c8_fail+
    lda #1
    .byte $2c
!c8_fail:
    lda #0
    sta tc_results + 8

    jmp test_finish

test_bodies_end:
.assert "repeat_prefix test bodies stay below CPU vectors", test_bodies_end <= $FFFA, true
